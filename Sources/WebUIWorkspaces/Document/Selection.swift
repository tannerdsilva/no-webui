import WebUISync
import WebUIWire

// MARK: - positions & anchors
//
// a document *position* is (block id, character offset). an *anchor* is not:
// it names a character id and the side it sticks to, so a remote insert or
// delete between the anchor and its neighbours moves the anchor with the text
// instead of shifting it by a stale count.
//
// the gravity vocabulary, stated once:
//
//   .left   the anchor sticks to the character on its left  — the gap *after*
//           the named atom. text typed at the gap lands after the anchor.
//   .right  the anchor sticks to the character on its right — the gap *before*
//           the named atom. text typed at the gap lands before the anchor.
//
// a `nil` atom is the block's boundary on the gravity side: `.right` is the
// block start (offset 0), `.left` is the block end (offset = live count).
//
// a comment range is a start anchor with `.right` gravity and an end anchor
// with `.left` gravity, so text typed at either end lands outside the comment
// and text typed inside it stays inside.

// MARK: - DocPosition

/// a resolved location: a block and a character offset into its live text.
public struct DocPosition: Sendable, Hashable {

	/// the block.
	public let block: BlockID

	/// the character offset, zero-based.
	public let offset: Int

	public init(block: BlockID, offset: Int) {
		self.block = block
		self.offset = max(0, offset)
	}
}

// MARK: - DocRange

/// an ordered range between two resolved positions.
///
/// the range is normalised by its creator: `start` is the earlier position in
/// document order. a range whose ends live in different blocks covers the tail
/// of the start block, every block between them, and the head of the end block.
public struct DocRange: Sendable, Hashable {

	/// the range's start.
	public let start: DocPosition

	/// the range's end.
	public let end: DocPosition

	public init(start: DocPosition, end: DocPosition) {
		self.start = start
		self.end = end
	}

	/// whether the range selects nothing.
	public var isCollapsed: Bool { start == end }

	/// the number of characters the range covers inside one block; for a
	/// multi-block range the caller walks the blocks.
	public var lengthInBlock: Int {
		start.block == end.block ? max(0, end.offset - start.offset) : 0
	}
}

// MARK: - AnchorPos

/// a position that survives concurrent edits: a character id plus the side the
/// anchor sticks to.
public struct AnchorPos: Sendable, Hashable {

	/// which side of the named atom the anchor sticks to.
	public enum Gravity: UInt8, Sendable, Hashable {
		/// stick to the character on the left — the gap after the atom.
		case left = 0
		/// stick to the character on the right — the gap before the atom.
		case right = 1
	}

	/// the block the anchor lives in. a block id is stable across moves.
	public let block: BlockID

	/// the character the anchor names, or `nil` for the block boundary on the
	/// gravity side.
	public let atom: HLC?

	/// the side the anchor sticks to.
	public let gravity: Gravity

	public init(block: BlockID, atom: HLC?, gravity: Gravity) {
		self.block = block
		self.atom = atom
		self.gravity = gravity
	}

	/// the anchor at the start of a block.
	public static func start(of block: BlockID) -> AnchorPos {
		AnchorPos(block: block, atom: nil, gravity: .right)
	}

	/// the anchor at the end of a block.
	public static func end(of block: BlockID) -> AnchorPos {
		AnchorPos(block: block, atom: nil, gravity: .left)
	}

	// MARK: - wire bytes

	/// the anchor's wire bytes: 17 without an atom, 33 with one.
	public var encoded: [UInt8] {
		var out = DocByteWriter()
		encode(into: &out)
		return out.bytes
	}

	/// append the anchor's wire bytes.
	func encode(into out: inout DocByteWriter) {
		out.hlc(block.raw)
		var flags: UInt8 = gravity == .left ? 2 : 0
		if atom != nil { flags |= 1 }
		out.u8(flags)
		if let atom { out.hlc(atom) }
	}

	/// decode an anchor from its wire bytes, or `nil` when they are truncated
	/// or carry trailing bytes.
	public init?(decoding bytes: [UInt8]) {
		var reader = DocByteReader(bytes)
		guard let anchor = AnchorPos.read(from: &reader), reader.offset == bytes.count else { return nil }
		self = anchor
	}

	/// read one anchor from `reader`, advancing it.
	static func read(from reader: inout DocByteReader) -> AnchorPos? {
		guard let block = reader.hlc(), let flags = reader.u8() else { return nil }
		var atom: HLC?
		if flags & 1 != 0 {
			guard let read = reader.hlc() else { return nil }
			atom = read
		}
		return AnchorPos(block: BlockID(block), atom: atom, gravity: flags & 2 != 0 ? .left : .right)
	}
}

// MARK: - SelectionAnchor

/// where an anchor resolved, and how much of its identity survived.
///
/// `SelectionAnchor` rather than `AnchorTarget`: `WebUIWire.AnchorTarget` is
/// the readable `#fragment` link target, an unrelated identity, and a file
/// that imports both modules would otherwise have to qualify every use.
public enum SelectionAnchor: Sendable, Equatable {

	/// the named character is live; the position is exact.
	case exact(DocPosition)

	/// the named character is a tombstone. the gap between its neighbours is
	/// still meaningful, and text inserted there still lands on the correct
	/// side of the anchor — the position is degraded, not lost.
	case degraded(DocPosition)

	/// the block is gone (deleted, or never delivered), so the anchor has no
	/// position. the block id is retained so a caller can reactivate the
	/// anchor if the block is restored.
	case orphaned(BlockID)

	/// the resolved position, unless the anchor is orphaned.
	public var position: DocPosition? {
		switch self {
		case .exact(let position), .degraded(let position): return position
		case .orphaned: return nil
		}
	}

	/// whether the anchor resolved to a position.
	public var isPlaced: Bool { position != nil }

	/// whether the anchor's character was deleted but its gap survived.
	public var isDegraded: Bool {
		if case .degraded = self { return true }
		return false
	}
}

// MARK: - AnchoredRange

/// a comment or comment-like range: two anchors that move with the text.
public struct AnchoredRange: Sendable, Hashable {

	/// the range's start (`.right` gravity keeps typed text outside).
	public let start: AnchorPos

	/// the range's end (`.left` gravity keeps typed text outside).
	public let end: AnchorPos

	public init(start: AnchorPos, end: AnchorPos) {
		self.start = start
		self.end = end
	}

	/// build an anchored range from two resolved positions, in either order.
	public static func between(_ first: DocPosition, _ second: DocPosition, in document: RichTextDocument) -> AnchoredRange? {
		guard let start = document.anchor(at: first, gravity: .right),
			let end = document.anchor(at: second, gravity: .left)
		else { return nil }
		return AnchoredRange(start: start, end: end)
	}

	/// the range's wire bytes: the start anchor then the end anchor.
	public var encoded: [UInt8] {
		var out = DocByteWriter()
		start.encode(into: &out)
		end.encode(into: &out)
		return out.bytes
	}

	/// decode a range, or `nil` when the bytes are truncated or carry trailing
	/// bytes.
	public init?(decoding bytes: [UInt8]) {
		var reader = DocByteReader(bytes)
		guard let start = AnchorPos.read(from: &reader), let end = AnchorPos.read(from: &reader),
			reader.offset == bytes.count
		else { return nil }
		self.init(start: start, end: end)
	}
}

// MARK: - DocSelection

/// a selection: two anchors, an active end and an extensible end.
public struct DocSelection: Sendable, Hashable {

	/// where the selection began.
	public var anchor: AnchorPos

	/// where it currently ends.
	public var focus: AnchorPos

	public init(anchor: AnchorPos, focus: AnchorPos) {
		self.anchor = anchor
		self.focus = focus
	}

	/// whether the selection selects nothing.
	public var isCollapsed: Bool { anchor == focus }
}

// MARK: - ResolvedDocSelection

/// a selection resolved against one document state.
public struct ResolvedDocSelection: Sendable, Equatable {

	/// where the selection's anchor resolved.
	public let anchor: SelectionAnchor

	/// where the selection's focus resolved.
	public let focus: SelectionAnchor

	/// the selected range, ordered by document order; `nil` when either end is
	/// orphaned.
	public func range(in document: RichTextDocument) -> DocRange? {
		guard let first = anchor.position, let second = focus.position else { return nil }
		let ids = document.blockIDs
		let firstIndex = ids.firstIndex(of: first.block) ?? Int.max
		let secondIndex = ids.firstIndex(of: second.block) ?? Int.max
		if firstIndex < secondIndex { return DocRange(start: first, end: second) }
		if firstIndex > secondIndex { return DocRange(start: second, end: first) }
		if first.offset <= second.offset { return DocRange(start: first, end: second) }
		return DocRange(start: second, end: first)
	}
}

// MARK: - resolution

extension RichTextDocument {

	/// the position of a live character in a block, or `nil` when it is absent
	/// or tombstoned.
	public func position(of atom: HLC, in block: BlockID) -> DocPosition? {
		guard let ids = text[block]?.visibleIDs, let index = ids.firstIndex(of: atom) else { return nil }
		return DocPosition(block: block, offset: index)
	}

	/// an anchor for a resolved position.
	///
	/// `.left` gravity names the character before the gap; `.right` names the
	/// character after it. the block edges degrade to a `nil` atom — `.right`
	/// at offset 0 is the block start, and `.right` at the end falls back to
	/// `.left` at the last character (there is no character on the right).
	/// `nil` when the block is not visible.
	public func anchor(at position: DocPosition, gravity: AnchorPos.Gravity) -> AnchorPos? {
		guard contains(position.block) else { return nil }
		let ids = atomIDs(in: position.block)
		let offset = max(0, min(position.offset, ids.count))
		switch gravity {
		case .left:
			guard offset > 0 else { return AnchorPos.start(of: position.block) }
			return AnchorPos(block: position.block, atom: ids[offset - 1], gravity: .left)
		case .right:
			guard offset < ids.count else {
				guard let last = ids.last else { return AnchorPos.start(of: position.block) }
				return AnchorPos(block: position.block, atom: last, gravity: .left)
			}
			guard offset > 0 else { return AnchorPos.start(of: position.block) }
			return AnchorPos(block: position.block, atom: ids[offset], gravity: .right)
		}
	}

	/// resolve an anchor against the current document.
	///
	/// the offset is the number of live characters in the traversal prefix the
	/// anchor defines, so it is derived, never stored: a deletion between the
	/// anchor and its neighbours cannot shift it, and characters inserted
	/// concurrently at the same gap land on the side the gravity promises.
	public func resolve(_ anchor: AnchorPos) -> SelectionAnchor {
		guard contains(anchor.block) else { return .orphaned(anchor.block) }
		guard let atom = anchor.atom else {
			let count = text[anchor.block]?.visibleCount ?? 0
			let offset = anchor.gravity == .left ? count : 0
			return .exact(DocPosition(block: anchor.block, offset: offset))
		}
		guard let sequence = text[anchor.block] else { return .orphaned(anchor.block) }
		let live = Set(sequence.visibleIDs)
		let all = sequence.allIDs
		guard let index = all.firstIndex(of: atom) else { return .orphaned(anchor.block) }
		let end = anchor.gravity == .left ? index + 1 : index
		var offset = 0
		if end > 0 {
			for id in all[0..<end] where live.contains(id) { offset += 1 }
		}
		let position = DocPosition(block: anchor.block, offset: offset)
		return live.contains(atom) ? .exact(position) : .degraded(position)
	}

	/// resolve a selection against the current document.
	public func resolve(_ selection: DocSelection) -> ResolvedDocSelection {
		ResolvedDocSelection(anchor: resolve(selection.anchor), focus: resolve(selection.focus))
	}

	/// resolve an anchored range into two targets.
	public func resolve(_ range: AnchoredRange) -> (start: SelectionAnchor, end: SelectionAnchor) {
		(resolve(range.start), resolve(range.end))
	}
}
