// MARK: - WUI2 binary websocket framing

/// the lane a WUI2 binary frame belongs to.
///
/// the lane is the first routing decision both sides make: the server reads it
/// to decide whether a frame is durable work (journaled, ordered), ephemeral
/// presence (coalesced per peer), a sync catch-up, or a control message. a
/// frame whose lane byte names none of these is still a valid WUI2 header — the
/// lane is data, and a later capability may claim a new value.
public enum WSBinaryLane: UInt8, Sendable, Equatable, Hashable, CaseIterable {
	/// a durable operation — a CRDT mutation or edit step. ordered by ``seq``
	/// and never coalesced (D10/D11).
	case durableOp = 0
	/// ephemeral presence: a peer's cursor, selection or viewport. one slot per
	/// `(roomID, peerID)` in the outbound ring; a newer frame replaces the
	/// pending one.
	case ephemeralPresence = 1
	/// a state-vector catch-up request or answer (D10).
	case syncCatchup = 2
	/// a control frame: ping, pong, or a reason for a close. never coalesced.
	case control = 3
}

/// the message kinds the control lane carries.
public enum WSBinaryControlKind: UInt8, Sendable, Equatable, Hashable, CaseIterable {
	/// a liveness probe; the server answers with ``pong``.
	case ping = 0
	/// the answer to ``ping``.
	case pong = 1
}

/// the fixed 16-byte header every WUI2 binary frame opens with.
///
/// layout, big-endian, time-first house style:
///
/// ```text
/// offset  size  field
/// 0       1     version     2 ("WUI2")
/// 1       1     lane        0 durableOp, 1 presence, 2 sync, 3 control
/// 2       1     msgKind     lane-defined (control: 0 ping, 1 pong)
/// 3       1     flags       lane-defined bits
/// 4       4     roomID      UInt32
/// 8       8     seq         UInt64
/// ```
///
/// every multi-byte field is big-endian, so a wasm kernel reads the header
/// with `DataView`'s default (network order) and no byte swap. the wire layout
/// is explicit — it is the bytes ``encode(into:)`` writes, not
/// `MemoryLayout` — so a field reorder or an added byte is a compile-time
/// change here and a failing layout pin, never a silent wire change.
public struct WSBinaryHeader: Sendable, Equatable, Hashable {
	/// the header's wire size.
	public static let byteCount = 16
	/// the only version this build speaks.
	public static let currentVersion: UInt8 = 2

	public var version: UInt8
	public var lane: UInt8
	public var msgKind: UInt8
	public var flags: UInt8
	public var roomID: UInt32
	public var seq: UInt64

	public init(
		version: UInt8 = WSBinaryHeader.currentVersion,
		lane: UInt8,
		msgKind: UInt8 = 0,
		flags: UInt8 = 0,
		roomID: UInt32 = 0,
		seq: UInt64 = 0
	) {
		self.version = version
		self.lane = lane
		self.msgKind = msgKind
		self.flags = flags
		self.roomID = roomID
		self.seq = seq
	}

	public init(
		lane: WSBinaryLane,
		msgKind: UInt8 = 0,
		flags: UInt8 = 0,
		roomID: UInt32 = 0,
		seq: UInt64 = 0
	) {
		self.init(
			version: WSBinaryHeader.currentVersion,
			lane: lane.rawValue,
			msgKind: msgKind,
			flags: flags,
			roomID: roomID,
			seq: seq
		)
	}

	/// the lane as a typed case, or `nil` for a lane byte this build does not name.
	public var laneKind: WSBinaryLane? {
		WSBinaryLane(rawValue: lane)
	}

	/// the header's 16 wire bytes.
	public var encoded: [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(WSBinaryHeader.byteCount)
		encode(into: &out)
		return out
	}

	/// append the header's 16 wire bytes to `bytes`.
	public func encode(into bytes: inout [UInt8]) {
		bytes.append(version)
		bytes.append(lane)
		bytes.append(msgKind)
		bytes.append(flags)
		appendUInt32(roomID, into: &bytes)
		appendUInt64(seq, into: &bytes)
	}

	/// decode a header from the start of `bytes`, or `nil` when fewer than 16
	/// bytes are present.
	public static func decode(_ bytes: [UInt8]) -> WSBinaryHeader? {
		decode(bytes, at: 0)
	}

	/// decode a header at `offset`, or `nil` when the bytes do not reach
	/// `offset + 16`.
	public static func decode(_ bytes: [UInt8], at offset: Int) -> WSBinaryHeader? {
		guard offset >= 0, bytes.count >= offset + WSBinaryHeader.byteCount else { return nil }
		return WSBinaryHeader(
			version: bytes[offset],
			lane: bytes[offset + 1],
			msgKind: bytes[offset + 2],
			flags: bytes[offset + 3],
			roomID: readUInt32(bytes, at: offset + 4),
			seq: readUInt64(bytes, at: offset + 8)
		)
	}

	/// decode a header from a slice, or `nil` when it holds fewer than 16 bytes.
	public static func decode(_ bytes: ArraySlice<UInt8>) -> WSBinaryHeader? {
		guard bytes.count >= WSBinaryHeader.byteCount else { return nil }
		var head: [UInt8] = []
		head.reserveCapacity(WSBinaryHeader.byteCount)
		head.append(contentsOf: bytes.prefix(WSBinaryHeader.byteCount))
		return decode(head)
	}
}

/// one WUI2 frame: a 16-byte header and an opaque payload.
///
/// the payload is the lane's own encoding — this layer never inspects it. a
/// presence payload begins with the peer's `UInt32` big-endian id, which is
/// what the outbound ring keys its one-slot-per-peer coalescing on; every
/// other lane is free to define its own bytes.
public struct WSBinaryFrame: Sendable, Equatable, Hashable {
	public var header: WSBinaryHeader
	public var payload: [UInt8]

	public init(header: WSBinaryHeader, payload: [UInt8] = []) {
		self.header = header
		self.payload = payload
	}

	/// the frame's wire bytes: header then payload.
	public var encoded: [UInt8] {
		var out = header.encoded
		out.append(contentsOf: payload)
		return out
	}

	/// the whole frame's wire size.
	public var byteCount: Int {
		WSBinaryHeader.byteCount + payload.count
	}

	/// decode a frame from its wire bytes, or `nil` when the header is truncated.
	public static func decode(_ bytes: [UInt8]) -> WSBinaryFrame? {
		guard let header = WSBinaryHeader.decode(bytes) else { return nil }
		return WSBinaryFrame(header: header, payload: Array(bytes.dropFirst(WSBinaryHeader.byteCount)))
	}

	/// decode a frame from a slice, or `nil` when the header is truncated.
	public static func decode(_ bytes: ArraySlice<UInt8>) -> WSBinaryFrame? {
		guard let header = WSBinaryHeader.decode(bytes) else { return nil }
		return WSBinaryFrame(header: header, payload: Array(bytes.dropFirst(WSBinaryHeader.byteCount)))
	}

	/// the peer a presence frame names: the payload's first four bytes,
	/// big-endian. `nil` for a non-presence lane or a payload shorter than four
	/// bytes.
	public var presencePeerID: UInt32? {
		guard header.laneKind == .ephemeralPresence, payload.count >= 4 else { return nil }
		return readUInt32(payload, at: 0)
	}

	/// build a presence frame: the peer id is the payload's first four bytes,
	/// `body` follows it.
	public static func presence(
		roomID: UInt32,
		peerID: UInt32,
		seq: UInt64,
		msgKind: UInt8 = 0,
		flags: UInt8 = 0,
		body: [UInt8] = []
	) -> WSBinaryFrame {
		var payload: [UInt8] = []
		payload.reserveCapacity(4 + body.count)
		appendUInt32(peerID, into: &payload)
		payload.append(contentsOf: body)
		return WSBinaryFrame(
			header: WSBinaryHeader(lane: .ephemeralPresence, msgKind: msgKind, flags: flags, roomID: roomID, seq: seq),
			payload: payload
		)
	}
}

// MARK: - big-endian primitives
//
// hand-written rather than `withUnsafeBytes(of:)` / `UInt32(bigEndian:)`: the
// bytes are the contract, and an explicit shift is the only spelling that
// cannot pick up a host-endianness assumption on the way to wasm32.

@inline(__always)
private func appendUInt32(_ value: UInt32, into bytes: inout [UInt8]) {
	bytes.append(UInt8((value >> 24) & 0xff))
	bytes.append(UInt8((value >> 16) & 0xff))
	bytes.append(UInt8((value >> 8) & 0xff))
	bytes.append(UInt8(value & 0xff))
}

@inline(__always)
private func appendUInt64(_ value: UInt64, into bytes: inout [UInt8]) {
	for shift in stride(from: 56, through: 0, by: -8) {
		bytes.append(UInt8((value >> UInt64(shift)) & 0xff))
	}
}

@inline(__always)
private func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
	(UInt32(bytes[offset]) << 24)
		| (UInt32(bytes[offset + 1]) << 16)
		| (UInt32(bytes[offset + 2]) << 8)
		| UInt32(bytes[offset + 3])
}

@inline(__always)
private func readUInt64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
	var value: UInt64 = 0
	for index in offset..<(offset + 8) {
		value = (value << 8) | UInt64(bytes[index])
	}
	return value
}
