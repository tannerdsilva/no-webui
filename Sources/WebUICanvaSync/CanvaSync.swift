import WebUI
import WebUISync
import WebUIWire

// the canvalite collaboration document (d12).
//
// the artboard is the wasm island; this is the editing layer over it: a small
// set of cards, each one a last-writer-wins register over its pose. a peer
// drags a card, the shim mints a `canva-pose` op stamped by a hybrid logical
// clock, and every replica that applies the same op set reaches the same
// document — whatever order the ops arrived in.
//
// convergence argument: the document is `LWWMap<UInt32, CanvaPose>`, a map of
// per-key maxima under `HLC`'s total order. `max` is commutative, associative
// and idempotent, so the merge is order-free and duplicate-tolerant. the digest
// is sha-256 over the live entries sorted by shape id, each entry carrying its
// winning stamp — so "the tabs converged" is one byte string to compare, not a
// claim about intent.
//
// the op is the wire unit: 38 payload bytes, big-endian, the stamp inline. the
// server re-authors the frame into the room's canonical log; the browser shim
// and the server decode the same 38 bytes.

// MARK: - CanvaPose

/// one card's pose: position in stage pixels, rotation in radians, scale.
public struct CanvaPose: Sendable, Equatable {
	/// the stage-space x.
	public var x: Float
	/// the stage-space y.
	public var y: Float
	/// rotation about the card's centre, radians.
	public var rotation: Float
	/// uniform scale.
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
		/// write a card's pose.
		case setPose = 1
	}

	/// the kind byte.
	public var kind: Kind
	/// the card id.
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
		appendUInt32(op.shapeID, into: &out)
		appendUInt32(op.pose.x.bitPattern, into: &out)
		appendUInt32(op.pose.y.bitPattern, into: &out)
		appendUInt32(op.pose.rotation.bitPattern, into: &out)
		appendUInt32(op.pose.scale.bitPattern, into: &out)
		stamp.encode(into: &out)
		return out
	}

	/// decode 38 payload bytes, or `nil` when the bytes are short or the kind is
	/// not one this build speaks.
	public init?(payload: [UInt8]) {
		guard payload.count == Self.payloadByteCount else { return nil }
		guard let kind = CanvaSyncOp.Kind(rawValue: payload[0]) else { return nil }
		guard let shapeID = readUInt32(payload, 2),
			let x = readUInt32(payload, 6),
			let y = readUInt32(payload, 10),
			let rotation = readUInt32(payload, 14),
			let scale = readUInt32(payload, 18),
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

// MARK: - CanvaSyncDocument

/// the replicated collaboration document: one LWW register per card.
public struct CanvaSyncDocument: Sendable {
	private var poses: LWWMap<UInt32, CanvaPose>

	public init() {
		poses = LWWMap()
	}

	/// the number of live cards.
	public var liveCount: Int { poses.liveCount }

	/// the card ids, ascending.
	public var shapeIDs: [UInt32] { poses.keys }

	/// one card's winning pose, or `nil`.
	public func pose(of shapeID: UInt32) -> CanvaPose? {
		poses.value(for: shapeID)
	}

	/// one card's winning stamp, or `nil`.
	public func stamp(of shapeID: UInt32) -> HLC? {
		poses.stamp(for: shapeID)
	}

	/// apply one record; `true` when the winning entry changed.
	///
	/// a stale or duplicate record changes nothing — that idempotence is what
	/// lets the server echo an op back to its author and lets a reconnect replay
	/// the outbox without a second application.
	@discardableResult
	public mutating func apply(_ record: CanvaSyncRecord) -> Bool {
		guard record.op.kind == .setPose else { return false }
		return poses.set(record.op.pose, for: record.op.shapeID, at: record.stamp)
	}

	/// the canonical bytes every replica hashes: live entries by ascending shape
	/// id, each one `id | x | y | rotation | scale | stamp` in big-endian.
	public func canonicalBytes() -> [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(poses.liveCount * 32)
		for shapeID in poses.keys {
			guard let entry = poses.entry(for: shapeID), let value = entry.value else { continue }
			appendUInt32(shapeID, into: &out)
			appendUInt32(value.x.bitPattern, into: &out)
			appendUInt32(value.y.bitPattern, into: &out)
			appendUInt32(value.rotation.bitPattern, into: &out)
			appendUInt32(value.scale.bitPattern, into: &out)
			entry.stamp.encode(into: &out)
		}
		return out
	}

	/// lowercase hex of sha-256 over ``canonicalBytes()``.
	public func digest() -> String {
		SHA256Digest.hex(canonicalBytes())
	}
}

// MARK: - UndoableDocument

extension CanvaSyncDocument: UndoableDocument {
	/// apply `edit` at `stamp`, returning the inverse derived from the state
	/// before the write.
	///
	/// the write always lands when the stamp wins, even when the pose is
	/// unchanged: the stamp is part of the digest, so skipping an equal-value
	/// write would let two replicas that saw the same ops keep different
	/// stamps. the inverse is returned only for a visible change, which keeps a
	/// no-op out of the undo stack.
	public mutating func apply(_ edit: CanvaSyncOp, at stamp: HLC) -> CanvaSyncOp? {
		guard edit.kind == .setPose else { return nil }
		let previous = poses.value(for: edit.shapeID)
		let changed = poses.set(edit.pose, for: edit.shapeID, at: stamp)
		guard changed, let previous, previous != edit.pose else { return nil }
		return CanvaSyncOp(shapeID: edit.shapeID, pose: previous)
	}

	/// re-derive `edit` against the current state; `nil` when it is already
	/// satisfied.
	public func transform(_ edit: CanvaSyncOp, at stamp: HLC) -> CanvaSyncOp? {
		guard edit.kind == .setPose else { return nil }
		if let current = poses.value(for: edit.shapeID), current == edit.pose { return nil }
		return edit
	}
}

// MARK: - CanvaSyncWorkspace

/// the collaboration layer's markup and its card layout.
public enum CanvaSyncWorkspace: Sendable {
	/// how many cards the proof document carries.
	public static let cardCount = 12

	/// one card's initial pose — deterministic, so every tab renders the same
	/// board before a single op arrives.
	public static func initialPose(_ index: Int) -> CanvaPose {
		CanvaPose(
			x: Float(56 + (index % 4) * 104),
			y: Float(72 + (index / 4) * 88),
			rotation: index % 3 == 0 ? 0.06 : 0,
			scale: 1
		)
	}

	/// the `data-pose` attribute value: `x,y,rotation,scale`.
	public static func poseAttribute(_ pose: CanvaPose) -> String {
		"\(pose.x),\(pose.y),\(pose.rotation),\(pose.scale)"
	}

	/// the collaboration layer: cards over the artboard, a cursor layer and the
	/// status line the gate reads.
	public static func body(peer: UInt32, room: String = "canva") -> ViewNode {
		Div(class: "canva-collab") {
			// the attributes the shim reads: one region, one room, one peer.
			Element(.div, [
				.custom(name: "data-webui-sync", value: ""),
				.custom(name: "data-sync-room", value: room),
				.custom(name: "data-sync-peer", value: String(peer)),
				.custom(name: "data-sync-shapes", value: String(cardCount)),
			]) {
				Element(.div, [
					.class(ClassName("canva-collab__cursors")),
					.custom(name: "data-canva-cursors", value: ""),
				])
				Div(class: "canva-collab__cards") {
					for index in 0..<cardCount {
						Element(.div, [
							.class(ClassName("canva-collab__card")),
							.custom(name: "data-canva-card", value: String(index)),
							.custom(name: "data-pose", value: poseAttribute(initialPose(index))),
						]) { Text(String(index + 1)) }
					}
				}
				Div(class: "canva-collab__status") {
					Element(.span, [
						.custom(name: "data-canva-role", value: ""),
					]) { Text("connecting") }
					Element(.span, [
						.custom(name: "data-canva-doc", value: ""),
					]) { Text("1 doc") }
					Element(.span, [
						.custom(name: "data-canva-digest", value: ""),
					]) { Text("—") }
				}
			}
		}.viewNode
	}

	/// the page-scoped rules: the layer is transparent to the pointer except for
	/// the cards, which are the draggable surface.
	public static let styles: [String] = [
		".canva-collab { position: absolute; inset: 0; pointer-events: none; overflow: hidden; }",
		".canva-collab__cards { position: absolute; inset: 0; }",
		".canva-collab__card { position: absolute; left: 0; top: 0; width: 76px; height: 58px; border-radius: var(--radius-md, 8px); border: var(--border-width, 1px) solid var(--color-border-strong, #6d7280); background: color-mix(in srgb, var(--color-bg-raised, #ffffff) 88%, transparent); box-shadow: var(--shadow-sm, 0 1px 2px rgba(0,0,0,.18)); color: var(--color-text, #111827); font-family: var(--font-mono, ui-monospace); font-size: var(--font-size-xs, 12px); display: grid; place-items: center; pointer-events: auto; touch-action: none; cursor: grab; will-change: transform; transform-origin: center; }",
		".canva-collab__card[data-active] { border-color: var(--color-accent, #2563eb); cursor: grabbing; }",
		".canva-collab__cursors { position: absolute; inset: 0; }",
		".canva-collab__cursor { position: absolute; left: 0; top: 0; display: flex; align-items: center; gap: 4px; pointer-events: none; transition: transform 33ms linear; }",
		".canva-collab__cursor::before { content: ''; width: 10px; height: 10px; border-radius: 50% 50% 50% 0; transform: rotate(-45deg); background: var(--color-accent, #2563eb); }",
		".canva-collab__cursor-label { font-family: var(--font-mono, ui-monospace); font-size: 11px; padding: 1px 4px; border-radius: 3px; color: var(--color-bg, #ffffff); background: var(--color-accent, #2563eb); }",
		".canva-collab__status { position: absolute; left: var(--space-3, 12px); bottom: var(--space-3, 12px); display: flex; gap: var(--space-3, 12px); font-family: var(--font-mono, ui-monospace); font-size: var(--font-size-xs, 12px); color: var(--color-text-muted, #6b7280); background: color-mix(in srgb, var(--color-bg-raised, #ffffff) 82%, transparent); padding: 2px 8px; border-radius: var(--radius-sm, 4px); pointer-events: none; }",
	]

	/// the card layer needs a positioned stage; the page adds this beside the
	/// island so the cards sit over the canvas rather than in its flex flow.
	public static let stageStyle = ".canva-collab-stage { position: relative; flex: 1 1 auto; min-width: 0; min-height: 0; display: flex; }"
}

// MARK: - big-endian primitives

func appendUInt32(_ value: UInt32, into bytes: inout [UInt8]) {
	bytes.append(UInt8((value >> 24) & 0xff))
	bytes.append(UInt8((value >> 16) & 0xff))
	bytes.append(UInt8((value >> 8) & 0xff))
	bytes.append(UInt8(value & 0xff))
}

func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
	guard offset >= 0, offset + 4 <= bytes.count else { return nil }
	return UInt32(bytes[offset]) << 24
		| UInt32(bytes[offset + 1]) << 16
		| UInt32(bytes[offset + 2]) << 8
		| UInt32(bytes[offset + 3])
}
