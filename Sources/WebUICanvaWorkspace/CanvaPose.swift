import WebUICanvas
import WebUIWire

// the canvalite pose codec and its per-shape last-writer-wins rule (n3a).
//
// this file used to be `WebUICanvaSync`: a `LWWMap<UInt32, CanvaPose>` document
// beside the workspace. the s5 spike measured that document's `Dictionary` at
// 8,061 B of stdlib machinery inside the artifact, which put the unified-door
// island 3,260 B over its gate. the pose state therefore lives on the shape
// record the canvas already owns (`CanvaShape.poseStamp`), and this file keeps
// only the wire unit and the merge rule:
//
//   * `CanvaPose`      the pose itself, in stage/world pixels.
//   * `CanvaSyncOp`    one write: the kind byte, the shape id, the pose.
//   * `CanvaSyncRecord` the op plus the `HLC` stamp it was written at — the
//                       38-byte durable wire unit the room re-authors.
//   * `CanvaPoseDocument` a compact per-shape register for the *server* side
//                       (the probe's room), sorted by shape id so its digest
//                       and the scene's are the same byte string.
//
// the merge rule is one comparison: a record applies exactly when its stamp is
// strictly greater than the stamp already resident on the shape. `HLC`'s total
// order (epoch, counter, peer) makes that commutative, associative and
// idempotent, so a replayed log, a duplicated relay frame and a reconnect all
// converge without a second mechanism.

// MARK: - CanvaPose

/// one shape's pose: position in world pixels, rotation in radians, scale.
public struct CanvaPose: Sendable, Equatable {
	/// the world-space x of the shape's centre.
	public var x: Float
	/// the world-space y of the shape's centre.
	public var y: Float
	/// rotation about the centre, radians.
	public var rotation: Float
	/// uniform scale over the shape's seeded size.
	public var scale: Float

	public init(x: Float = 0, y: Float = 0, rotation: Float = 0, scale: Float = 1) {
		self.x = x
		self.y = y
		self.rotation = rotation
		self.scale = scale
	}
}

// MARK: - CanvaSyncOp

/// one pose write. the stamp is carried by ``CanvaSyncRecord``.
public struct CanvaSyncOp: Sendable, Equatable {
	/// the op kinds this build speaks.
	public enum Kind: UInt8, Sendable, Equatable {
		/// write a shape's pose.
		case setPose = 1
	}

	/// the kind byte.
	public var kind: Kind
	/// the shape id.
	public var shapeID: UInt32
	/// the pose to write.
	public var pose: CanvaPose

	public init(kind: Kind = .setPose, shapeID: UInt32, pose: CanvaPose) {
		self.kind = kind
		self.shapeID = shapeID
		self.pose = pose
	}
}

// MARK: - CanvaSyncRecord

/// one op and the stamp it was applied at — the durable wire unit.
///
/// layout, big-endian, 38 payload bytes:
///
/// ```text
/// offset  size  field
/// 0       1     kind
/// 1       1     flags
/// 2       4     shapeID   UInt32
/// 6       4     x         Float bit pattern
/// 10      4     y         Float bit pattern
/// 14      4     rotation  Float bit pattern
/// 18      4     scale     Float bit pattern
/// 22      8     stamp.epochSeconds
/// 30      4     stamp.counter
/// 34      4     stamp.peerID
/// ```
public struct CanvaSyncRecord: Sendable, Equatable {
	/// the payload size in bytes.
	public static let payloadByteCount = 38

	/// the op.
	public var op: CanvaSyncOp
	/// the stamp the op was written at.
	public var stamp: HLC

	public init(op: CanvaSyncOp, stamp: HLC) {
		self.op = op
		self.stamp = stamp
	}

	/// the 38 wire bytes.
	public var encoded: [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(Self.payloadByteCount)
		out.append(op.kind.rawValue)
		out.append(0)
		canvaAppendUInt32(op.shapeID, into: &out)
		canvaAppendUInt32(op.pose.x.bitPattern, into: &out)
		canvaAppendUInt32(op.pose.y.bitPattern, into: &out)
		canvaAppendUInt32(op.pose.rotation.bitPattern, into: &out)
		canvaAppendUInt32(op.pose.scale.bitPattern, into: &out)
		stamp.encode(into: &out)
		return out
	}

	/// decode 38 payload bytes, or `nil` when the bytes are short or the kind is
	/// not one this build speaks.
	public init?(payload: [UInt8]) {
		guard payload.count == Self.payloadByteCount else { return nil }
		guard let kind = CanvaSyncOp.Kind(rawValue: payload[0]) else { return nil }
		guard let shapeID = canvaReadUInt32(payload, 2),
			let x = canvaReadUInt32(payload, 6),
			let y = canvaReadUInt32(payload, 10),
			let rotation = canvaReadUInt32(payload, 14),
			let scale = canvaReadUInt32(payload, 18),
			let stamp = HLC.decode(Array(payload[22..<38]))
		else { return nil }
		self.op = CanvaSyncOp(
			kind: kind,
			shapeID: shapeID,
			pose: CanvaPose(
				x: Float(bitPattern: x),
				y: Float(bitPattern: y),
				rotation: Float(bitPattern: rotation),
				scale: Float(bitPattern: scale)
			)
		)
		self.stamp = stamp
	}
}

// MARK: - CanvaPoseDocument

/// the server's per-shape register: one pose and its winning stamp per shape.
///
/// sorted by shape id and kept as an array rather than a dictionary — the room
/// holds one entry per touched shape (dozens, not thousands), and the array's
/// linear insert keeps the artifact's stdlib surface at zero. the browser side
/// does not use this type at all: its poses live on `CanvaShape`.
public struct CanvaPoseDocument: Sendable {
	/// one shape's winning pose and the stamp that won it.
	public struct Entry: Sendable, Equatable {
		public var shapeID: UInt32
		public var pose: CanvaPose
		public var stamp: HLC

		public init(shapeID: UInt32, pose: CanvaPose, stamp: HLC) {
			self.shapeID = shapeID
			self.pose = pose
			self.stamp = stamp
		}
	}

	private var entries: [Entry] = []

	public init() {}

	/// the number of live shapes.
	public var liveCount: Int { entries.count }

	/// the shape ids, ascending.
	public var shapeIDs: [UInt32] { entries.map { $0.shapeID } }

	/// the live entries, ascending by shape id.
	public var allEntries: [Entry] { entries }

	/// one shape's winning pose, or `nil`.
	public func pose(of shapeID: UInt32) -> CanvaPose? {
		position(of: shapeID).map { entries[$0].pose }
	}

	/// one shape's winning stamp, or `nil`.
	public func stamp(of shapeID: UInt32) -> HLC? {
		position(of: shapeID).map { entries[$0].stamp }
	}

	/// apply one record; `true` when the winning entry changed.
	///
	/// a stale or duplicate record changes nothing — that idempotence is what
	/// lets the server echo an op back to its author and lets a reconnect replay
	/// the outbox without a second application.
	@discardableResult
	public mutating func apply(_ record: CanvaSyncRecord) -> Bool {
		guard record.op.kind == .setPose else { return false }
		if let index = position(of: record.op.shapeID) {
			guard record.stamp > entries[index].stamp else { return false }
			entries[index] = Entry(shapeID: record.op.shapeID, pose: record.op.pose, stamp: record.stamp)
			return true
		}
		let entry = Entry(shapeID: record.op.shapeID, pose: record.op.pose, stamp: record.stamp)
		var insert = 0
		while insert < entries.count, entries[insert].shapeID < entry.shapeID { insert += 1 }
		entries.insert(entry, at: insert)
		return true
	}

	/// the canonical bytes every replica hashes: live entries by ascending shape
	/// id, each one `id | x | y | rotation | scale | stamp` in big-endian.
	public func canonicalBytes() -> [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(entries.count * 36)
		for entry in entries {
			CanvaPoseHash.append(
				shapeID: entry.shapeID,
				x: entry.pose.x,
				y: entry.pose.y,
				rotation: entry.pose.rotation,
				scale: entry.pose.scale,
				stamp: entry.stamp,
				into: &out
			)
		}
		return out
	}

	/// lowercase hex of the fnv-1a 64 over ``canonicalBytes()``.
	public func digest() -> String {
		CanvaPoseHash.hex(canonicalBytes())
	}

	/// the binary search behind `position(of:)`; `nil` when absent.
	private func position(of shapeID: UInt32) -> Int? {
		var low = 0
		var high = entries.count - 1
		while low <= high {
			let middle = (low + high) / 2
			let value = entries[middle].shapeID
			if value == shapeID { return middle }
			if value < shapeID { low = middle + 1 } else { high = middle - 1 }
		}
		return nil
	}
}

// MARK: - big-endian primitives

/// append one big-endian `UInt32`.
func canvaAppendUInt32(_ value: UInt32, into bytes: inout [UInt8]) {
	bytes.append(UInt8((value >> 24) & 0xff))
	bytes.append(UInt8((value >> 16) & 0xff))
	bytes.append(UInt8((value >> 8) & 0xff))
	bytes.append(UInt8(value & 0xff))
}

/// read one big-endian `UInt32`, or `nil` when the bytes are short.
func canvaReadUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
	guard offset >= 0, offset + 4 <= bytes.count else { return nil }
	return UInt32(bytes[offset]) << 24
		| UInt32(bytes[offset + 1]) << 16
		| UInt32(bytes[offset + 2]) << 8
		| UInt32(bytes[offset + 3])
}
