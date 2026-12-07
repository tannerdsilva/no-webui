import Foundation
import Logging
import Synchronization
import WebUICanvaSync
import WebUIServer
import WebUISync
import WebUIWire

// the phase-3 room transport (d12).
//
// this is the host half of the offline-sync proof: a WUI2 binary ingress that
// speaks the room vocabulary — a `hello` binds a connection to a peer and joins
// it through `RoomDirectory`, a durable frame is re-authorized and committed
// before it reaches the document, a presence frame is coalesced by
// `PresenceBeacon`, and a reconnect is answered with the room's canonical log.
//
// the fan-out law: only the leader's socket is written. the other tabs mirror
// through their own channel, so the room has exactly one websocket and the
// server can say so as a number (`leaderBound`).

/// the room's ACL: every `peer-<n>` session is an editor, anything else is
/// not admitted. `RoomDirectory` re-checks it on every commit, which is what
/// the refusal counter measures.
struct PeerRoomAuthorizer: RoomAuthorizer {
	func role(for sessionID: String, roomID: String) async -> RoomRole? {
		sessionID.hasPrefix("peer-") ? .editor : nil
	}
}

/// why the hub refused a frame.
enum RoomRefusal: UInt8 {
	case notBound = 1
	case notAuthorized = 2
	case malformed = 3
	case wrongRoom = 4
}

/// one room: the directory, the presence beacon, the document and the leader.
actor RoomHub: BinaryFrameIngress {
	/// the numbers the gate reads.
	struct Stats: Sendable {
		var commits = 0
		var refusals = 0
		var aclRefusals = 0
		var aclSelfCheck = false
		var presenceUpdates = 0
		var presenceFrames = 0
		var boundPeers = 0
		var leaderBound = false
		var leaderConnection = 0
		var documentEntries = 0
		var documentDigest = ""
		var logCount = 0
		var lastSequence: UInt64 = 0
		var requests = 0
	}

	static let roomID = "canva"

	/// fnv-1a 32 over the room name — the same number the shim writes into a
	/// WUI2 header, so a frame for another room is refused rather than folded
	/// into this one.
	static func roomHash(_ room: String) -> UInt32 {
		var hash: UInt32 = 2_166_136_261
		for byte in room.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16_777_619
		}
		return hash
	}

	let directory: RoomDirectory
	let presence: PresenceBeacon
	private let backplane: InMemoryPubSubBackplane
	private let roomHash: UInt32
	private let logger: Logger

	private var peers: [Int: UInt32] = [:]
	private var leader: Int?
	private var document = CanvaSyncDocument()
	private var histories: [UInt32: EditHistory<CanvaSyncDocument>] = [:]
	private var committed: [CanvaSyncRecord] = []
	private var seen: Set<String> = []
	private var commits = 0
	private var refusals = 0
	private var aclRefusals = 0
	private var aclSelfCheck = false
	private var presenceUpdates = 0
	private var presenceFrames = 0
	private var publish: (@Sendable (WSBinaryFrame, [Int]) async -> Void)?
	private var requestCounter: (@Sendable () async -> Int)?
	private var pump: Task<Void, Never>?

	init(logger: Logger = Logger(label: "webui.probe.room")) {
		let backplane = InMemoryPubSubBackplane()
		self.backplane = backplane
		self.roomHash = Self.roomHash(Self.roomID)
		self.logger = logger
		self.directory = RoomDirectory(
			authorizer: PeerRoomAuthorizer(),
			persistence: InMemoryDocumentStore(),
			backplane: backplane
		)
		self.presence = PresenceBeacon(backplane: backplane)
	}

	/// the server's http request count, read through a closure so the stats
	/// route can report it without the hub importing the server's identity.
	func setRequestCounter(_ counter: @escaping @Sendable () async -> Int) {
		requestCounter = counter
	}

	/// hand the hub the server's per-connection write, then start the backplane
	/// pump: every committed frame and every coalesced presence tick reaches
	/// the leader socket through this one path.
	func attach(_ publish: @escaping @Sendable (WSBinaryFrame, [Int]) async -> Void) {
		self.publish = publish
		guard pump == nil else { return }
		let backplane = self.backplane
		let roomID = Self.roomID
		pump = Task { [weak self] in
			let stream = await backplane.subscribe(roomID: roomID)
			for await frame in stream {
				guard let decoded = WSBinaryFrame.decode(frame) else { continue }
				guard let self else { return }
				await self.forward(decoded)
			}
		}
	}

	private func forward(_ frame: WSBinaryFrame) async {
		guard let leader, let publish else { return }
		if frame.header.laneKind == .ephemeralPresence { presenceFrames += 1 }
		await publish(frame, [leader])
	}

	// MARK: - ingress

	func receive(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard frame.header.roomID == roomHash else {
			refusals += 1
			return [Self.refusal(.wrongRoom, roomID: roomHash)]
		}
		switch frame.header.laneKind {
		case .control:
			guard frame.header.msgKind == 4 else { return [] }
			return await bind(frame, connection: connection)
		case .durableOp:
			return await commit(frame, connection: connection)
		case .ephemeralPresence:
			return await updatePresence(frame, connection: connection)
		case .syncCatchup:
			return catchup()
		case nil:
			refusals += 1
			return [Self.refusal(.malformed, roomID: roomHash)]
		}
	}

	func disconnected(connection: Int) async {
		guard let peer = peers.removeValue(forKey: connection) else { return }
		await presence.removePeer(roomID: Self.roomID, peerID: peer)
		if leader == connection { leader = nil }
	}

	private func bind(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard let peer = Self.readUInt32(frame.payload, 0) else {
			refusals += 1
			return [Self.refusal(.malformed, roomID: roomHash)]
		}
		do {
			_ = try await directory.join(roomID: Self.roomID, sessionID: "peer-\(peer)")
		} catch {
			refusals += 1
			aclRefusals += 1
			logger.warning("room refused a join for peer \(peer): \(error)")
			return [Self.refusal(.notAuthorized, roomID: roomHash)]
		}
		peers[connection] = peer
		leader = connection
		if !aclSelfCheck {
			await runACLSelfCheck()
		}
		var replies: [WSBinaryFrame] = [
			WSBinaryFrame(
				header: WSBinaryHeader(lane: .control, msgKind: 5, roomID: roomHash),
				payload: Self.encodeUInt32(peer)
			),
		]
		replies.append(contentsOf: catchup())
		return replies
	}

	private func commit(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard peers[connection] != nil, leader == connection else {
			refusals += 1
			return [Self.refusal(.notBound, roomID: roomHash)]
		}
		guard let record = CanvaSyncRecord(payload: frame.payload) else {
			refusals += 1
			return [Self.refusal(.malformed, roomID: roomHash)]
		}
		let key = Self.stampKey(record.stamp)
		guard !seen.contains(key) else { return [] }
		// the author, not the socket: a mirror's op is relayed through the
		// leader, and the directory must re-authorize the peer that wrote it.
		let author = record.stamp.peerID
		guard author != 0 else {
			refusals += 1
			return [Self.refusal(.notAuthorized, roomID: roomHash)]
		}
		do {
			try await directory.commit(
				roomID: Self.roomID,
				sessionID: "peer-\(author)",
				frame: frame.encoded
			)
		} catch {
			refusals += 1
			aclRefusals += 1
			logger.warning("room refused a commit from peer \(author): \(error)")
			return [Self.refusal(.notAuthorized, roomID: roomHash)]
		}
		seen.insert(key)
		var history = histories[author] ?? EditHistory(origin: author)
		_ = history.record(record.op, origin: author, in: &document, at: record.stamp)
		histories[author] = history
		committed.append(record)
		if committed.count > 4_096 { committed.removeFirst(committed.count - 4_096) }
		commits += 1
		return []
	}

	private func updatePresence(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		// presence is ephemeral and relayed for a mirror by the room's leader:
		// the socket must be bound, and the subject is the payload's peer id.
		// a durable commit is the lane where the author is re-authorized.
		guard peers[connection] != nil, let peer = Self.readUInt32(frame.payload, 0), peer != 0 else {
			refusals += 1
			return [Self.refusal(.notBound, roomID: roomHash)]
		}
		guard let x = Self.readFloat(frame.payload, 4),
			let y = Self.readFloat(frame.payload, 8),
			let count = Self.readUInt32(frame.payload, 12)
		else {
			refusals += 1
			return [Self.refusal(.malformed, roomID: roomHash)]
		}
		let maximum = max(0, min(Int(count), (frame.payload.count - 16) / 4))
		var selection: [UInt32] = []
		selection.reserveCapacity(maximum)
		for index in 0..<maximum {
			if let id = Self.readUInt32(frame.payload, 16 + index * 4) { selection.append(id) }
		}
		let stamp = Self.readUInt32(frame.payload, 16 + maximum * 4) ?? 0
		await presence.update(roomID: Self.roomID, peerID: peer, x: x, y: y, selection: selection, stamp: stamp)
		presenceUpdates += 1
		return []
	}

	private func catchup() -> [WSBinaryFrame] {
		committed.map { record in
			WSBinaryFrame(
				header: WSBinaryHeader(lane: .syncCatchup, msgKind: 1, roomID: roomHash),
				payload: record.encoded
			)
		}
	}

	/// the ACL door is not a claim: an unadmitted session is refused a durable
	/// commit even though the frame is well-formed. the gate reads the result.
	private func runACLSelfCheck() async {
		do {
			try await directory.commit(roomID: Self.roomID, sessionID: "intruder", frame: [])
			aclSelfCheck = false
		} catch {
			aclRefusals += 1
			aclSelfCheck = true
		}
	}

	// MARK: - diagnostics

	func stats() async -> Stats {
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
		stats.documentEntries = document.liveCount
		stats.documentDigest = document.digest()
		stats.logCount = committed.count
		stats.lastSequence = await directory.lastSequence(roomID: Self.roomID) ?? 0
		if let requestCounter { stats.requests = await requestCounter() }
		return stats
	}

	/// the digest the room's document currently hashes to.
	func digest() -> String { document.digest() }

	// MARK: - wire primitives

	private static func refusal(_ reason: RoomRefusal, roomID: UInt32) -> WSBinaryFrame {
		WSBinaryFrame(
			header: WSBinaryHeader(lane: .control, msgKind: 6, roomID: roomID),
			payload: [reason.rawValue]
		)
	}

	private static func stampKey(_ stamp: HLC) -> String {
		"\(stamp.epochSeconds):\(stamp.counter):\(stamp.peerID)"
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
