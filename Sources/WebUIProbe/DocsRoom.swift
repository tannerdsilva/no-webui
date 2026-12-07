import Synchronization
import WebUIServer
import WebUISync
import WebUIWire
import WebUIWorkspaces

// the phase-5 room transport (d16).
//
// unlike the phase-3 hub this room has no leader: every tab owns one socket,
// because the editor shim opens its own. the laws are the same ones the server
// enforces for every host — a durable frame is applied once and fanned out, a
// presence frame is ephemeral and relayed, a catch-up answer is written to the
// asking socket only.
//
// the room holds the document, in Swift, with the same deterministic seed the
// pages seed from. that is what makes "the tabs converged" a server fact as
// well as a two-browser one: the room's digest is computed from the steps it
// accepted, by the same `RichTextDocument` the islands run.

// MARK: - DocsRoom

/// the docs room: one document, one durable log, presence per peer.
actor DocsRoom: BinaryFrameIngress {

	/// the numbers the gate reads.
	struct Stats: Sendable {
		var peers = 0
		var boundPeers = 0
		var batches = 0
		var steps = 0
		var refused = 0
		var presenceFrames = 0
		var presencePeers = 0
		var digest = ""
		var logCount = 0
		var blocks = 0
		var characters = 0
	}

	/// the room's name; the shim hashes this exact string.
	static let roomID = "docs"

	/// fnv-1a 32 over the room name — the number a WUI2 header carries.
	static func roomHash(_ room: String) -> UInt32 {
		var hash: UInt32 = 2_166_136_261
		for byte in room.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16_777_619
		}
		return hash
	}

	private let hash: UInt32
	private var peers: [Int: UInt32] = [:]
	private var document = DocsLite.seedDocument()
	private var log: [[UInt8]] = []
	private var batches = 0
	private var steps = 0
	private var refused = 0
	private var presenceFrames = 0
	private var presence: [UInt32: [UInt8]] = [:]
	private var publish: (@Sendable (WSBinaryFrame, [Int]) async -> Void)?

	init() {
		self.hash = Self.roomHash(Self.roomID)
	}

	/// hand the room the server's per-connection write.
	func attach(_ publish: @escaping @Sendable (WSBinaryFrame, [Int]) async -> Void) {
		self.publish = publish
	}

	// MARK: - ingress

	func receive(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		guard frame.header.roomID == hash else {
			refused += 1
			return [Self.refusal(1)]
		}
		switch frame.header.laneKind {
		case .control:
			guard frame.header.msgKind == 4 else { return [] }
			return bind(frame, connection: connection)
		case .durableOp:
			await commit(frame)
			return []
		case .ephemeralPresence:
			await relayPresence(frame, from: connection)
			return []
		case .syncCatchup:
			return catchup()
		case nil:
			refused += 1
			return [Self.refusal(3)]
		}
	}

	func disconnected(connection: Int) async {
		guard let peer = peers.removeValue(forKey: connection) else { return }
		presence.removeValue(forKey: peer)
	}

	private func bind(_ frame: WSBinaryFrame, connection: Int) -> [WSBinaryFrame] {
		guard let peer = Self.readUInt32(frame.payload, 0), peer != 0 else {
			refused += 1
			return [Self.refusal(3)]
		}
		peers[connection] = peer
		var replies: [WSBinaryFrame] = [
			WSBinaryFrame(
				header: WSBinaryHeader(lane: .control, msgKind: 5, roomID: hash),
				payload: Self.encodeUInt32(peer)
			),
		]
		replies.append(contentsOf: catchup())
		return replies
	}

	/// apply a batch of `DocStep`s, append them to the log, and hand the frame
	/// to every other bound socket.
	private func commit(_ frame: WSBinaryFrame) async {
		guard let batch = Self.decodeBatch(frame.payload), !batch.isEmpty else {
			refused += 1
			return
		}
		var accepted: [DocStep] = []
		for bytes in batch {
			guard let step = DocStep(decoding: bytes) else { continue }
			if document.apply(step) { accepted.append(step) }
			// a duplicate is still logged: the log is the frame history the
			// late joiner replays, and replay is idempotent.
			log.append(bytes)
			steps += 1
		}
		batches += 1
		guard !accepted.isEmpty else { return }
		let forwarded = WSBinaryFrame(
			header: WSBinaryHeader(lane: .durableOp, msgKind: 1, roomID: hash),
			payload: frame.payload
		)
		await fanOut(forwarded, excluding: nil)
	}

	private func relayPresence(_ frame: WSBinaryFrame, from connection: Int) async {
		guard let peer = Self.readUInt32(frame.payload, 0), peer != 0 else {
			refused += 1
			return
		}
		presence[peer] = frame.payload
		presenceFrames += 1
		let forwarded = WSBinaryFrame(
			header: WSBinaryHeader(lane: .ephemeralPresence, msgKind: 1, roomID: hash),
			payload: frame.payload
		)
		await fanOut(forwarded, excluding: connection)
	}

	private func fanOut(_ frame: WSBinaryFrame, excluding: Int?) async {
		guard let publish else { return }
		let targets = peers.keys.filter { $0 != excluding }
		guard !targets.isEmpty else { return }
		await publish(frame, targets)
	}

	/// every accepted step, as one batch — the answer a late joiner applies.
	private func catchup() -> [WSBinaryFrame] {
		guard !log.isEmpty else { return [] }
		var payload: [UInt8] = []
		payload.append(contentsOf: Self.encodeUInt32(UInt32(log.count)))
		for bytes in log {
			payload.append(contentsOf: Self.encodeUInt32(UInt32(bytes.count)))
			payload.append(contentsOf: bytes)
		}
		return [WSBinaryFrame(
			header: WSBinaryHeader(lane: .durableOp, msgKind: 1, roomID: hash),
			payload: payload
		)]
	}

	// MARK: - diagnostics

	func stats() -> Stats {
		var stats = Stats()
		stats.peers = peers.count
		stats.boundPeers = Set(peers.values).count
		stats.batches = batches
		stats.steps = steps
		stats.refused = refused
		stats.presenceFrames = presenceFrames
		stats.presencePeers = presence.count
		stats.digest = document.snapshot().digest()
		stats.logCount = log.count
		stats.blocks = document.blockCount
		stats.characters = document.characterCount
		return stats
	}

	/// the room document's digest: the truth a tab's digest must equal.
	func digest() -> String { document.snapshot().digest() }

	// MARK: - wire primitives

	private static func refusal(_ reason: UInt8) -> WSBinaryFrame {
		WSBinaryFrame(
			header: WSBinaryHeader(lane: .control, msgKind: 6, roomID: 0),
			payload: [reason]
		)
	}

	/// decode `u32 count` + `count × (u32 length + bytes)`.
	static func decodeBatch(_ payload: [UInt8]) -> [[UInt8]]? {
		guard payload.count >= 4, let count = readUInt32(payload, 0) else { return nil }
		var offset = 4
		var out: [[UInt8]] = []
		out.reserveCapacity(Int(count))
		for _ in 0..<count {
			guard let length = readUInt32(payload, offset) else { return nil }
			offset += 4
			let end = offset + Int(length)
			guard end <= payload.count else { return nil }
			out.append(Array(payload[offset..<end]))
			offset = end
		}
		return out
	}

	static func encodeUInt32(_ value: UInt32) -> [UInt8] {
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
}
