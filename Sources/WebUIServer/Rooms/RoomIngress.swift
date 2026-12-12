import Logging
import WebUIWire

// MARK: - the reusable room transport
//
// d12's host half, promoted out of the probe. one ingress serves one named
// room: it binds a socket to a peer through `RoomDirectory` (which owns the
// ACL at join and again on every durable commit), coalesces presence through
// `PresenceBeacon`, answers a reconnect with the room's canonical log, and
// writes the room's fan-out back to the one socket the room's leader holds.
//
// what the ingress does NOT own is the domain: what a durable frame *means* is
// the app's step (a Canva pose, a Docs step batch). that is the `commit`
// closure — it runs after the frame is durable and before the fan-out, so a
// peer that hears the frame can rely on it being on disk and in the room's log.
//
// the fan-out law is the probe's own, unchanged: only the leader's socket is
// written. the other tabs mirror through their own channel, so the room has
// exactly one websocket and the server can say so as a number (`leaderBound`).
//
// second law: a `BinaryFrameIngress`, not a `Service`. the long-lived services
// it is built over (`RoomDirectory`, `PresenceBeacon`, the WAL) keep their own
// `run()`; the ingress is a value the server configuration carries, so it has
// nothing to start and nothing to stop.

/// the room's transport: bind, ACL, presence, catch-up, durable commit and
/// fan-out, for one named room.
public actor RoomIngress: BinaryFrameIngress {
	// MARK: vocabulary

	/// why the ingress refused a frame.
	///
	/// the raw values are the wire: a refusal is a control-lane frame (lane 3,
	/// `msgKind` 6) whose one-byte payload is this value.
	public enum Refusal: UInt8, Sendable, Equatable, CaseIterable {
		/// the socket is not bound to a peer (or is not the room's leader).
		case notBound = 1
		/// `RoomDirectory` refused the join or the durable commit.
		case notAuthorized = 2
		/// the frame's payload could not be decoded.
		case malformed = 3
		/// the frame names another room.
		case wrongRoom = 4
	}

	/// the numbers a host's diagnostics route reads.
	public struct Stats: Sendable {
		/// durable frames that reached the room's log.
		public var commits = 0
		/// frames refused, by any reason.
		public var refusals = 0
		/// refusals the ACL caused (join, durable commit, self-check).
		public var aclRefusals = 0
		/// whether the last self-check saw the ACL refuse an unadmitted session.
		public var aclSelfCheck = false
		/// presence frames that updated a beacon slot.
		public var presenceUpdates = 0
		/// presence frames relayed to the room's leader.
		public var presenceFrames = 0
		/// sockets currently bound to a peer.
		public var boundPeers = 0
		/// whether a leader socket is bound.
		public var leaderBound = false
		/// the leader's connection id, or 0.
		public var leaderConnection = 0
		/// the room's canonical log length, in frames.
		public var logCount = 0
		/// the room's last accepted sequence.
		public var lastSequence: UInt64 = 0
		/// the server's http request count, when the host supplied a counter.
		public var requests = 0
	}

	// MARK: identity

	/// the room's name; the client hashes this exact string into its WUI2
	/// header, so the two sides agree on the number without a handshake.
	public let roomID: String

	/// the room's identity as the typed door spells it.
	public var room: RoomID { RoomID(roomID) }

	/// fnv-1a 32 over a room name — the number a WUI2 header carries.
	public static func roomHash(_ room: String) -> UInt32 {
		var hash: UInt32 = 2_166_136_261
		for byte in room.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16_777_619
		}
		return hash
	}

	/// fnv-1a 32 over a typed room id — the same number the string door folds.
	public static func roomHash(_ room: RoomID) -> UInt32 {
		roomHash(room.rawValue)
	}

	/// the session-name prefix a peer id is spelled with on the room wire.
	///
	/// the link shim binds with the replica's peer id; the ingress spells that
	/// as `peer-<n>` and hands it to `RoomDirectory`. one spelling, so a
	/// ``RoomAuthorizer`` that admits `peer-` prefixed sessions is admitting
	/// exactly the sockets the ingress binds.
	public static let sessionPrefix = "peer-"

	/// the session name a peer id is spelled as on the room wire.
	public static func sessionID(_ peer: UInt32) -> String {
		sessionPrefix + String(peer)
	}

	// MARK: state

	private let roomHash: UInt32
	private let rooms: RoomDirectory
	private let presence: PresenceBeacon
	private let authorizer: any RoomAuthorizer
	private let commit: @Sendable (WSBinaryFrame, Int) async -> [WSBinaryFrame]
	private let logger: Logger

	/// connection → the peer its bind named.
	private var peers: [Int: UInt32] = [:]
	/// the one connection the room's fan-out is written to.
	private var leader: Int?
	private var publish: (@Sendable (WSBinaryFrame, [Int]) async -> Void)?
	private var requestCounter: (@Sendable () async -> Int)?

	private var commits = 0
	private var refusals = 0
	private var aclRefusals = 0
	private var aclSelfCheck = false
	private var presenceUpdates = 0
	private var presenceFrames = 0

	/// build one room's transport.
	///
	/// - parameters:
	///   - roomID: the room's name (the client hashes it into every frame).
	///   - rooms: the resident room set; it owns the ACL, the canonical log and
	///     the WAL behind both.
	///   - presence: the ephemeral peer slots this ingress updates.
	///   - authorizer: the ACL the ingress consults before a durable commit and
	///     for ``runACLSelfCheck()``; it should be the same policy `rooms` was
	///     built with.
	///   - commit: the app's durable step. it runs once per accepted durable
	///     frame, after the frame is in the room's log and before the fan-out.
	///     the frames it returns are what the room fans out; an empty return
	///     fans the committed frame out unchanged.
	public init(
		roomID: String,
		rooms: RoomDirectory,
		presence: PresenceBeacon,
		authorizer: any RoomAuthorizer,
		commit: @escaping @Sendable (WSBinaryFrame, Int) async -> [WSBinaryFrame],
		logger: Logger = Logger(label: "webui.rooms.ingress")
	) {
		self.roomID = roomID
		self.roomHash = Self.roomHash(roomID)
		self.rooms = rooms
		self.presence = presence
		self.authorizer = authorizer
		self.commit = commit
		self.logger = logger
	}

	/// the typed door: the room is its 8-byte identity.
	public init(
		roomID: RoomID,
		rooms: RoomDirectory,
		presence: PresenceBeacon,
		authorizer: any RoomAuthorizer,
		commit: @escaping @Sendable (WSBinaryFrame, Int) async -> [WSBinaryFrame],
		logger: Logger = Logger(label: "webui.rooms.ingress")
	) {
		self.init(
			roomID: roomID.rawValue,
			rooms: rooms,
			presence: presence,
			authorizer: authorizer,
			commit: commit,
			logger: logger
		)
	}

	/// the scope door: the room id is derived from the workspace's vocabulary.
	public init(
		room: some RoomScope,
		rooms: RoomDirectory,
		presence: PresenceBeacon,
		authorizer: any RoomAuthorizer,
		commit: @escaping @Sendable (WSBinaryFrame, Int) async -> [WSBinaryFrame],
		logger: Logger = Logger(label: "webui.rooms.ingress")
	) {
		self.init(
			roomID: room.roomID,
			rooms: rooms,
			presence: presence,
			authorizer: authorizer,
			commit: commit,
			logger: logger
		)
	}

	// MARK: hosting

	/// hand the ingress the server's per-connection write: every fan-out frame
	/// (a committed durable op, a relayed presence frame) leaves through here.
	public func attach(_ publish: @escaping @Sendable (WSBinaryFrame, [Int]) async -> Void) {
		self.publish = publish
	}

	/// the server's http request count, read through a closure so a stats
	/// route can report it without the room importing the server's identity.
	public func setRequestCounter(_ counter: @escaping @Sendable () async -> Int) {
		requestCounter = counter
	}

	// MARK: - ingress

	public func receive(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard frame.header.roomID == roomHash else {
			refusals += 1
			return [refusal(.wrongRoom)]
		}
		switch frame.header.laneKind {
		case .control:
			guard frame.header.msgKind == 4 else { return [] }
			return await bind(frame, connection: connection)
		case .durableOp:
			return await durable(frame, connection: connection)
		case .ephemeralPresence:
			return await updatePresence(frame, connection: connection)
		case .syncCatchup:
			return await catchup()
		case nil:
			refusals += 1
			return [refusal(.malformed)]
		}
	}

	public func disconnected(connection: Int) async {
		guard let peer = peers.removeValue(forKey: connection) else { return }
		await presence.removePeer(roomID: roomID, peerID: peer)
		await rooms.leave(roomID: roomID, sessionID: Self.sessionID(peer))
		if leader == connection { leader = nil }
	}

	// MARK: the lanes

	private func bind(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard let peer = Self.readUInt32(frame.payload, 0) else {
			refusals += 1
			return [refusal(.malformed)]
		}
		do {
			_ = try await rooms.join(roomID: roomID, sessionID: Self.sessionID(peer))
		} catch {
			refusals += 1
			aclRefusals += 1
			logger.warning("webui rooms: \(roomID) refused a join for peer \(peer): \(error)")
			return [refusal(.notAuthorized)]
		}
		peers[connection] = peer
		leader = connection
		var replies: [WSBinaryFrame] = [
			WSBinaryFrame(
				header: WSBinaryHeader(lane: .control, msgKind: 5, roomID: roomHash),
				payload: Self.encodeUInt32(peer)
			),
		]
		replies.append(contentsOf: await catchup())
		return replies
	}

	/// one durable op: the room's log first, the app's step second, the
	/// fan-out last.
	///
	/// the order is the contract. a peer that receives the frame can rely on it
	/// being in the room's canonical log (so a reconnect's catch-up carries it)
	/// and on the app having applied it (so the room's digest already includes
	/// it). the author itself is answered `[]`: durable frames are not replies.
	private func durable(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard let peer = peers[connection], leader == connection else {
			refusals += 1
			return [refusal(.notBound)]
		}
		guard let role = await authorizer.role(for: Self.sessionID(peer), roomID: roomID),
			role.canCommitDurableOps
		else {
			refusals += 1
			aclRefusals += 1
			return [refusal(.notAuthorized)]
		}
		do {
			try await rooms.commit(roomID: roomID, sessionID: Self.sessionID(peer), frame: frame.encoded)
		} catch {
			refusals += 1
			aclRefusals += 1
			logger.warning("webui rooms: \(roomID) refused a commit from peer \(peer): \(error)")
			return [refusal(.notAuthorized)]
		}
		// the app's step: what the frame means, applied once to the room's
		// domain document. it may name the frames to fan out instead.
		let projected = await commit(frame, connection)
		commits += 1
		if projected.isEmpty {
			await fanOut(frame)
		} else {
			for outbound in projected {
				await fanOut(outbound)
			}
		}
		return []
	}

	private func updatePresence(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		// presence is ephemeral and relayed for a mirror by the room's leader:
		// the socket must be bound, and the subject is the payload's peer id.
		// a durable commit is the lane where the author is re-authorized.
		guard peers[connection] != nil,
			let peer = Self.readUInt32(frame.payload, 0),
			peer != 0
		else {
			refusals += 1
			return [refusal(.notBound)]
		}
		guard let x = Self.readFloat(frame.payload, 4),
			let y = Self.readFloat(frame.payload, 8),
			let count = Self.readUInt32(frame.payload, 12)
		else {
			refusals += 1
			return [refusal(.malformed)]
		}
		let maximum = max(0, min(Int(count), (frame.payload.count - 16) / 4))
		var selection: [UInt32] = []
		selection.reserveCapacity(maximum)
		for index in 0..<maximum {
			if let id = Self.readUInt32(frame.payload, 16 + index * 4) { selection.append(id) }
		}
		let stamp = Self.readUInt32(frame.payload, 16 + maximum * 4) ?? 0
		await presence.update(roomID: roomID, peerID: peer, x: x, y: y, selection: selection, stamp: stamp)
		presenceUpdates += 1
		// the beacon coalesces for a host that wants 30 Hz; the relay itself is
		// immediate, because a mirror's cursor must not wait for a tick and the
		// payload layout the beacon emits is this frame's layout for one peer.
		await fanOut(frame)
		presenceFrames += 1
		return []
	}

	/// the room's canonical log, as the catch-up answer a rejoining peer
	/// applies: one `syncCatchup` frame per accepted record, payload intact.
	private func catchup() async -> [WSBinaryFrame] {
		await rooms.history(roomID: roomID).compactMap { encoded in
			guard let record = WSBinaryFrame.decode(encoded) else { return nil }
			return WSBinaryFrame(
				header: WSBinaryHeader(lane: .syncCatchup, msgKind: 1, roomID: roomHash),
				payload: record.payload
			)
		}
	}

	private func fanOut(_ frame: WSBinaryFrame) async {
		guard let leader, let publish else { return }
		await publish(frame, [leader])
	}

	// MARK: - the ACL self-check

	/// prove the ACL door is not a claim: an unadmitted session must be refused
	/// a durable commit even though the frame is well-formed.
	///
	/// this is a door a host calls (once, at startup), not an init side effect:
	/// the check is evidence for a diagnostics route, and a constructor that
	/// wrote to the room would make every test that builds an ingress do work it
	/// did not ask for.
	@discardableResult
	public func runACLSelfCheck() async -> Bool {
		do {
			try await rooms.commit(roomID: roomID, sessionID: "intruder", frame: [])
			aclSelfCheck = false
			logger.warning("webui rooms: the ACL admitted an unadmitted session in \(roomID)")
		} catch {
			aclRefusals += 1
			aclSelfCheck = true
		}
		return aclSelfCheck
	}

	// MARK: - diagnostics

	public func stats() async -> Stats {
		var stats = Stats()
		stats.commits = commits
		stats.refusals = refusals
		stats.aclRefusals = aclRefusals
		stats.aclSelfCheck = aclSelfCheck
		stats.presenceUpdates = presenceUpdates
		stats.presenceFrames = presenceFrames
		stats.boundPeers = peers.count
		stats.leaderBound = leader != nil
		stats.leaderConnection = leader ?? 0
		stats.logCount = await rooms.history(roomID: roomID).count
		stats.lastSequence = await rooms.lastSequence(roomID: roomID) ?? 0
		if let requestCounter { stats.requests = await requestCounter() }
		return stats
	}

	// MARK: - wire primitives

	private func refusal(_ reason: Refusal) -> WSBinaryFrame {
		WSBinaryFrame(
			header: WSBinaryHeader(lane: .control, msgKind: 6, roomID: roomHash),
			payload: [reason.rawValue]
		)
	}

	private static func encodeUInt32(_ value: UInt32) -> [UInt8] {
		[
			UInt8((value >> 24) & 0xff),
			UInt8((value >> 16) & 0xff),
			UInt8((value >> 8) & 0xff),
			UInt8(value & 0xff),
		]
	}

	static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
		guard offset >= 0, offset + 4 <= bytes.count else { return nil }
		return UInt32(bytes[offset]) << 24
			| UInt32(bytes[offset + 1]) << 16
			| UInt32(bytes[offset + 2]) << 8
			| UInt32(bytes[offset + 3])
	}

	static func readFloat(_ bytes: [UInt8], _ offset: Int) -> Float? {
		guard let bits = readUInt32(bytes, offset) else { return nil }
		return Float(bitPattern: bits)
	}
}
