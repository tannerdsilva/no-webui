import WebUISync
import WebUIWire

// MARK: - document steps
//
// the wire form of a document edit (D15). a step is self-contained: it carries
// the stamp that authored it and every id it names, so a replica applies it
// without knowing what the author's local state was. that is the property the
// whole model rests on — a step that needed the *receiver's* state to be
// resolved (an offset, say) could apply differently on two replicas.
//
// four opcodes, the four edit families:
//
//   insert   a block (kind, indent, slot key) or characters (id, tree
//            placement, marks per character)
//   delete   a block's order register and/or a run of character ids
//   format   one mark on a run of characters, on or off
//   move     a block's order key
//
// every payload is length-prefixed by the header, every count is a varint
// bounded by the bytes that remain, and every decoder failure returns `nil`
// rather than trapping. nothing here imports foundation.

// MARK: - TextAtom

/// one character as a CRDT node: its id, the placement its author chose, its
/// text, and the marks that were on when it was inserted.
///
/// the placement travels in the step because ``FugueSequence`` stores the
/// author's tree position. a receiver that re-derived it could pick a
/// different parent after a concurrent insert, and the two replicas would then
/// disagree on the order.
public struct TextAtom: Sendable, Equatable {

	/// the character's identity: the stamp of the insert that created it.
	public let id: HLC

	/// the node it hangs from, or `nil` for a child of the virtual root.
	public let parent: HLC?

	/// which side of the parent it hangs on.
	public let side: FugueSequence<Character>.Side

	/// the character itself.
	public let character: Character

	/// the marks that were on when it was inserted.
	public let marks: MarkSet

	public init(
		id: HLC,
		parent: HLC?,
		side: FugueSequence<Character>.Side,
		character: Character,
		marks: MarkSet = []
	) {
		self.id = id
		self.parent = parent
		self.side = side
		self.character = character
		self.marks = marks
	}
}

// MARK: - DocStep

/// one schema-validated, self-contained document operation.
///
/// a step's stamp is its identity and the register stamp of every write it
/// makes. applying the same step twice is a no-op; applying steps in any order
/// yields the same document, because each one names ids and placements rather
/// than offsets.
///
/// layout, big-endian throughout:
///
/// ```text
/// offset  size  field
/// 0       1     version (1)
/// 1       1     opcode (1 insertBlock, 2 insertText, 3 delete, 4 format, 5 move)
/// 2       1     subkind (insert/delete: block=0, text=1, blockAndText=2)
/// 3       1     reserved (0)
/// 4       16    stamp HLC
/// 20      4     payload byte count
/// 24      n     payload
/// ```
///
/// payloads:
///
/// ```text
/// insertBlock  u16 keyLen | key | u8 kind | u8 indent | 16 blockID
/// insertText   16 blockID | varint atomCount
///              per atom: 16 id | u8 flags | [16 parent] | varint utf8Len |
///                        utf8 | u8 marks
///              flags: 1 explicit parent, 2 left side, 4 parent is the
///                     previous atom of this step
/// delete       16 blockID | varint atomCount | 16 atomID × count
/// format       16 blockID | u8 mark | u8 value | varint atomCount | 16 × count
/// move         16 blockID | u16 keyLen | key
/// ```
public struct DocStep: Sendable, Equatable {

	/// the wire version byte.
	public static let version: UInt8 = 1

	/// the fixed header size: version, opcode, subkind, reserved, stamp, length.
	public static let headerByteCount = 24

	/// a block insertion: create the block and give it a slot.
	public struct InsertBlock: Sendable, Equatable {
		/// the new block's stable id.
		public let id: BlockID
		/// the block's kind and list nesting.
		public let meta: BlockMeta
		/// the block's order key, minted between its neighbours.
		public let key: FractionalKey

		public init(id: BlockID, meta: BlockMeta, key: FractionalKey) {
			self.id = id
			self.meta = meta
			self.key = key
		}
	}

	/// a character insertion, all atoms into one block.
	public struct InsertText: Sendable, Equatable {
		/// the block the characters join.
		public let block: BlockID
		/// the characters, in insertion order.
		public let atoms: [TextAtom]

		public init(block: BlockID, atoms: [TextAtom]) {
			self.block = block
			self.atoms = atoms
		}
	}

	/// what a delete buries.
	public enum DeleteTarget: UInt8, Sendable {
		/// the block's order register only.
		case block = 0
		/// characters in the block.
		case text = 1
		/// the block register and characters in it.
		case blockAndText = 2
	}

	/// a deletion: a block, a run of characters, or both.
	public struct Delete: Sendable, Equatable {
		/// the block the step is scoped to.
		public let block: BlockID
		/// what the step buries.
		public let target: DeleteTarget
		/// the character ids to tombstone.
		public let atoms: [HLC]

		public init(block: BlockID, target: DeleteTarget, atoms: [HLC] = []) {
			self.block = block
			self.target = target
			self.atoms = atoms
		}
	}

	/// a mark change on a run of characters.
	public struct Format: Sendable, Equatable {
		/// the block the characters live in.
		public let block: BlockID
		/// the mark being set or cleared.
		public let mark: Mark
		/// whether the mark is on.
		public let value: Bool
		/// the character ids the mark applies to.
		public let atoms: [HLC]

		public init(block: BlockID, mark: Mark, value: Bool, atoms: [HLC]) {
			self.block = block
			self.mark = mark
			self.value = value
			self.atoms = atoms
		}
	}

	/// a block reorder: one new order key.
	public struct Move: Sendable, Equatable {
		/// the block being moved.
		public let block: BlockID
		/// the block's new order key.
		public let key: FractionalKey

		public init(block: BlockID, key: FractionalKey) {
			self.block = block
			self.key = key
		}
	}

	/// the step's payload.
	public enum Kind: Sendable, Equatable {
		case insertBlock(InsertBlock)
		case insertText(InsertText)
		case delete(Delete)
		case format(Format)
		case move(Move)

		/// the wire opcode.
		public var opcode: UInt8 {
			switch self {
			case .insertBlock: return 1
			case .insertText: return 2
			case .delete: return 3
			case .format: return 4
			case .move: return 5
			}
		}

		/// the insert/delete sub-kind byte; 0 for the other families.
		public var subkind: UInt8 {
			switch self {
			case .insertBlock: return 0
			case .insertText: return 1
			case .delete(let delete): return delete.target.rawValue
			default: return 0
			}
		}
	}

	/// the step's stamp: its identity and the register stamp of its writes.
	public let stamp: HLC

	/// the step's payload.
	public let kind: Kind

	public init(stamp: HLC, kind: Kind) {
		self.stamp = stamp
		self.kind = kind
	}

	// MARK: - wire bytes

	/// the step's wire bytes: a 24-byte header and the payload.
	public var encoded: [UInt8] {
		var payload = DocByteWriter()
		switch kind {
		case .insertBlock(let insert):
			payload.u16(UInt16(min(insert.key.bytes.count, 0xffff)))
			payload.raw(Array(insert.key.bytes.prefix(0xffff)))
			payload.u8(insert.meta.kind.rawValue)
			payload.u8(insert.meta.indent)
			payload.hlc(insert.id.raw)

		case .insertText(let insert):
			payload.hlc(insert.block.raw)
			payload.varint(insert.atoms.count)
			for (index, atom) in insert.atoms.enumerated() {
				payload.hlc(atom.id)
				// bit 0: an explicit parent follows; bit 1: left side;
				// bit 2: the parent is the previous atom of this step. typing
				// appends a chain, so the back-reference is the common case and
				// saves 16 bytes per character.
				var flags: UInt8 = atom.side == .left ? 2 : 0
				if let parent = atom.parent {
					if index > 0, insert.atoms[index - 1].id == parent {
						flags |= 4
					} else {
						flags |= 1
					}
				}
				payload.u8(flags)
				if flags & 1 != 0, let parent = atom.parent { payload.hlc(parent) }
				let bytes = Array(String(atom.character).utf8)
				payload.varint(bytes.count)
				payload.raw(bytes)
				payload.u8(atom.marks.rawValue)
			}

		case .delete(let delete):
			payload.hlc(delete.block.raw)
			payload.varint(delete.atoms.count)
			for atom in delete.atoms { payload.hlc(atom) }

		case .format(let format):
			payload.hlc(format.block.raw)
			payload.u8(format.mark.rawValue)
			payload.u8(format.value ? 1 : 0)
			payload.varint(format.atoms.count)
			for atom in format.atoms { payload.hlc(atom) }

		case .move(let move):
			payload.hlc(move.block.raw)
			payload.u16(UInt16(min(move.key.bytes.count, 0xffff)))
			payload.raw(Array(move.key.bytes.prefix(0xffff)))
		}

		var out = DocByteWriter()
		out.u8(DocStep.version)
		out.u8(kind.opcode)
		out.u8(kind.subkind)
		out.u8(0)
		out.hlc(stamp)
		// `UInt32(clamping:)`, not `UInt32(min(_, Int(UInt32.max)))`: on a
		// 32-bit target (wasm32) `Int(UInt32.max)` itself overflows and traps,
		// so the old clamp trapped on the one platform this wire exists for.
		out.u32(UInt32(clamping: payload.bytes.count))
		out.raw(payload.bytes)
		return out.bytes
	}

	/// decode one step from the start of `bytes`, or `nil` when the bytes are
	/// truncated, mis-versioned, or a count does not fit.
	public init?(decoding bytes: [UInt8]) {
		var reader = DocByteReader(bytes)
		guard let step = DocStep.read(from: &reader) else { return nil }
		guard reader.offset == bytes.count else { return nil }
		self = step
	}

	/// read one step from `reader`, advancing it past the step.
	static func read(from reader: inout DocByteReader) -> DocStep? {
		guard let version = reader.u8(), version == DocStep.version,
			let opcode = reader.u8(),
			let subkind = reader.u8(),
			reader.u8() != nil,
			let stamp = reader.hlc(),
			let length = reader.u32()
		else { return nil }
		guard let body = reader.slice(Int(clamping: length)) else { return nil }

		var payload = DocByteReader(body)
		let kind: Kind
		switch opcode {
		case 1:
			guard let keyLength = payload.u16(), let keyBytes = payload.slice(Int(keyLength)),
				let kindByte = payload.u8(), let rawKind = BlockKind(rawValue: kindByte),
				let indent = payload.u8(), let block = payload.hlc(),
				payload.offset == body.count
			else { return nil }
			kind = .insertBlock(InsertBlock(
				id: BlockID(block),
				meta: BlockMeta(kind: rawKind, indent: indent),
				key: FractionalKey(bytes: keyBytes)
			))

		case 2:
			guard let block = payload.hlc(), let count = payload.varint(), count >= 0,
				count <= payload.remaining / 19
			else { return nil }
			var atoms: [TextAtom] = []
			atoms.reserveCapacity(count)
			for _ in 0..<count {
				guard let id = payload.hlc(), let flags = payload.u8() else { return nil }
				var parent: HLC?
				if flags & 4 != 0 {
					guard let previous = atoms.last?.id else { return nil }
					parent = previous
				} else if flags & 1 != 0 {
					guard let read = payload.hlc() else { return nil }
					parent = read
				}
				guard let textLength = payload.varint(), textLength >= 0,
					let textBytes = payload.slice(textLength),
					let markByte = payload.u8()
				else { return nil }
				let text = String(decoding: textBytes, as: UTF8.self)
				// one grapheme per atom: a payload carrying more (or invalid
				// utf-8, which decodes to replacement characters) is refused
				// rather than silently losing the tail
				guard text.count == 1, let character = text.first else { return nil }
				atoms.append(TextAtom(
					id: id,
					parent: parent,
					side: flags & 2 != 0 ? .left : .right,
					character: character,
					marks: MarkSet(rawValue: markByte)
				))
			}
			guard payload.offset == body.count else { return nil }
			kind = .insertText(InsertText(block: BlockID(block), atoms: atoms))

		case 3:
			guard let block = payload.hlc(),
				let target = DeleteTarget(rawValue: subkind),
				let count = payload.varint(), count >= 0, count <= payload.remaining / 16
			else { return nil }
			var atoms: [HLC] = []
			atoms.reserveCapacity(count)
			for _ in 0..<count {
				guard let atom = payload.hlc() else { return nil }
				atoms.append(atom)
			}
			guard payload.offset == body.count else { return nil }
			kind = .delete(Delete(block: BlockID(block), target: target, atoms: atoms))

		case 4:
			guard let block = payload.hlc(), let markByte = payload.u8(),
				let rawMark = Mark(rawValue: markByte), let value = payload.u8(),
				let count = payload.varint(), count >= 0, count <= payload.remaining / 16
			else { return nil }
			var atoms: [HLC] = []
			atoms.reserveCapacity(count)
			for _ in 0..<count {
				guard let atom = payload.hlc() else { return nil }
				atoms.append(atom)
			}
			guard payload.offset == body.count else { return nil }
			kind = .format(Format(block: BlockID(block), mark: rawMark, value: value != 0, atoms: atoms))

		case 5:
			guard let block = payload.hlc(), let keyLength = payload.u16(),
				let keyBytes = payload.slice(Int(keyLength)), payload.offset == body.count
			else { return nil }
			kind = .move(Move(block: BlockID(block), key: FractionalKey(bytes: keyBytes)))

		default:
			return nil
		}
		return DocStep(stamp: stamp, kind: kind)
	}

	// MARK: - inversion

	/// the step that reverses this one, when the step alone carries enough to
	/// derive it.
	///
	/// insert and format invert exactly (delete the atoms that were created,
	/// flip the mark). a text delete does not: restoring it mints fresh ids and
	/// must carry the deleted characters and their marks, which the delete
	/// step deliberately does not retain. a move does not either, for the same
	/// reason (the previous key). the caller's edit history owns those two
	/// pre-states — this type stays the compact wire op.
	public func inverted(at stamp: HLC) -> DocStep? {
		switch kind {
		case .insertBlock(let insert):
			return DocStep(stamp: stamp, kind: .delete(Delete(
				block: insert.id,
				target: .block
			)))
		case .insertText(let insert):
			return DocStep(stamp: stamp, kind: .delete(Delete(
				block: insert.block,
				target: .text,
				atoms: insert.atoms.map { $0.id }
			)))
		case .format(let format):
			return DocStep(stamp: stamp, kind: .format(Format(
				block: format.block,
				mark: format.mark,
				value: !format.value,
				atoms: format.atoms
			)))
		case .delete, .move:
			return nil
		}
	}
}

// MARK: - DocTransaction

/// a group of steps from one user gesture.
///
/// the wire form is a version byte, a varint step count, then the steps; each
/// step's own header length lets a decoder walk the frame without a second
/// index.
public struct DocTransaction: Sendable, Equatable {

	/// the wire version byte.
	public static let version: UInt8 = 1

	/// the steps, in the order the author applied them.
	public let steps: [DocStep]

	public init(steps: [DocStep]) {
		self.steps = steps
	}

	/// the transaction's wire bytes.
	public var encoded: [UInt8] {
		var out = DocByteWriter()
		out.u8(DocTransaction.version)
		out.varint(steps.count)
		for step in steps { out.raw(step.encoded) }
		return out.bytes
	}

	/// decode a transaction, or `nil` when the bytes are truncated or any step
	/// is malformed.
	public init?(decoding bytes: [UInt8]) {
		var reader = DocByteReader(bytes)
		guard let version = reader.u8(), version == DocTransaction.version,
			let count = reader.varint(), count >= 0, count <= reader.remaining / DocStep.headerByteCount
		else { return nil }
		var steps: [DocStep] = []
		steps.reserveCapacity(count)
		for _ in 0..<count {
			guard let step = DocStep.read(from: &reader) else { return nil }
			steps.append(step)
		}
		guard reader.offset == bytes.count else { return nil }
		self.init(steps: steps)
	}
}

// MARK: - byte codec

/// a big-endian writer for the document wire format.
struct DocByteWriter {

	var bytes: [UInt8] = []

	mutating func u8(_ value: UInt8) { bytes.append(value) }

	mutating func u16(_ value: UInt16) {
		bytes.append(UInt8((value >> 8) & 0xff))
		bytes.append(UInt8(value & 0xff))
	}

	mutating func u32(_ value: UInt32) {
		bytes.append(UInt8((value >> 24) & 0xff))
		bytes.append(UInt8((value >> 16) & 0xff))
		bytes.append(UInt8((value >> 8) & 0xff))
		bytes.append(UInt8(value & 0xff))
	}

	/// an unsigned LEB128 varint.
	mutating func varint(_ value: Int) {
		var remaining = UInt64(max(0, value))
		repeat {
			var byte = UInt8(remaining & 0x7f)
			remaining >>= 7
			if remaining != 0 { byte |= 0x80 }
			bytes.append(byte)
		} while remaining != 0
	}

	mutating func hlc(_ value: HLC) { value.encode(into: &bytes) }

	mutating func raw(_ value: [UInt8]) { bytes.append(contentsOf: value) }
}

/// a bounds-checked reader for the document wire format. every accessor
/// returns `nil` rather than trapping on a short buffer.
struct DocByteReader {

	let bytes: [UInt8]
	var offset: Int = 0

	init(_ bytes: [UInt8]) {
		self.bytes = bytes
	}

	var remaining: Int { bytes.count - offset }

	mutating func slice(_ count: Int) -> [UInt8]? {
		guard count >= 0, count <= remaining else { return nil }
		let out = Array(bytes[offset..<(offset + count)])
		offset += count
		return out
	}

	mutating func u8() -> UInt8? {
		guard remaining >= 1 else { return nil }
		let value = bytes[offset]
		offset += 1
		return value
	}

	mutating func u16() -> UInt16? {
		guard remaining >= 2 else { return nil }
		let value = (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
		offset += 2
		return value
	}

	mutating func u32() -> UInt32? {
		guard remaining >= 4 else { return nil }
		var value: UInt32 = 0
		for index in offset..<(offset + 4) { value = (value << 8) | UInt32(bytes[index]) }
		offset += 4
		return value
	}

	/// an unsigned LEB128 varint, capped at five bytes so a hostile payload
	/// cannot spin.
	mutating func varint() -> Int? {
		var value: UInt64 = 0
		var shift: UInt64 = 0
		for _ in 0..<5 {
			guard let byte = u8() else { return nil }
			value |= UInt64(byte & 0x7f) << shift
			if byte & 0x80 == 0 {
				guard value <= UInt64(Int.max) else { return nil }
				return Int(value)
			}
			shift += 7
		}
		return nil
	}

	mutating func hlc() -> HLC? {
		guard let slice = slice(HLC.byteCount) else { return nil }
		return HLC.decode(slice)
	}
}

// MARK: - authoring
//
// every method below mints stamps from the caller's clock, applies the step to
// this replica, and returns it for broadcast. the clock contract is the same
// one ``FugueSequence`` and ``EditHistory`` use: the caller's clock must be
// ahead of every stamp this replica has observed (merge a received step's
// stamp with ``HLC/merged(with:)`` before authoring), or an LWW register write
// with a stale stamp is dropped — locally and remotely, consistently, but
// silently.

/// advance a peer's clock past `count` stamps minted at `clock`.
func docAdvanceClock(_ clock: inout HLC, by count: Int) {
	guard count > 0 else { return }
	clock = HLC(epochSeconds: clock.epochSeconds, counter: clock.counter &+ UInt32(count), peerID: clock.peerID)
}

extension RichTextDocument {

	/// a key strictly between two neighbouring blocks.
	///
	/// `between` returns nil for a degenerate interval (two equal keys, or an
	/// insert before the minimum key); the fallbacks keep the placement
	/// deterministic rather than dropping the edit.
	public static func slotKey(lower: FractionalKey?, upper: FractionalKey?) -> FractionalKey {
		if let key = FractionalKey.between(lower, upper) { return key }
		if let lower { return lower.successor() }
		return FractionalKey(bytes: [128])
	}

	/// the slot key for an insertion at `index` in the visible block list.
	public func slotKey(at index: Int) -> FractionalKey {
		let ids = blockIDs
		let lower = index > 0 && index - 1 < ids.count ? key(of: ids[index - 1]) : nil
		let upper = index >= 0 && index < ids.count ? key(of: ids[index]) : nil
		return RichTextDocument.slotKey(lower: lower, upper: upper)
	}

	/// insert a block at `index` and return the step to broadcast.
	///
	/// the step is applied locally first; the caller advances its clock past
	/// it and broadcasts it like any other op.
	@discardableResult
	public mutating func insertBlock(
		kind: BlockKind,
		indent: UInt8 = 0,
		at index: Int,
		clock: inout HLC
	) -> DocStep? {
		let stamp = clock
		guard !contains(BlockID(stamp)) else { return nil }
		let step = DocStep(stamp: stamp, kind: .insertBlock(DocStep.InsertBlock(
			id: BlockID(stamp),
			meta: BlockMeta(kind: kind, indent: indent),
			key: slotKey(at: index)
		)))
		docAdvanceClock(&clock, by: 1)
		apply(step)
		return step
	}

	/// delete a block (its order register) and return the step to broadcast.
	@discardableResult
	public mutating func deleteBlock(_ block: BlockID, clock: inout HLC) -> DocStep? {
		guard contains(block) else { return nil }
		let stamp = clock
		let step = DocStep(stamp: stamp, kind: .delete(DocStep.Delete(block: block, target: .block)))
		docAdvanceClock(&clock, by: 1)
		apply(step)
		return step
	}

	/// move a block to `index` in the visible list (counted without the block
	/// itself) and return the step to broadcast.
	@discardableResult
	public mutating func moveBlock(_ block: BlockID, to index: Int, clock: inout HLC) -> DocStep? {
		guard contains(block) else { return nil }
		var rest = blockIDs
		guard let current = rest.firstIndex(of: block) else { return nil }
		rest.remove(at: current)
		let target = max(0, min(index, rest.count))
		let lower = target > 0 ? key(of: rest[target - 1]) : nil
		let upper = target < rest.count ? key(of: rest[target]) : nil
		let stamp = clock
		let step = DocStep(stamp: stamp, kind: .move(DocStep.Move(
			block: block,
			key: RichTextDocument.slotKey(lower: lower, upper: upper)
		)))
		docAdvanceClock(&clock, by: 1)
		apply(step)
		return step
	}

	/// insert `text` into a block at a character `offset` and return the step
	/// to broadcast.
	///
	/// the caller's clock must be ahead of every stamp the replica has seen;
	/// the minted atoms take consecutive counters from it. returns nil when the
	/// block is invisible, the text is empty, or the clock is stale.
	@discardableResult
	public mutating func insertText(
		_ text: String,
		into block: BlockID,
		at offset: Int,
		marks: MarkSet = [],
		clock: inout HLC
	) -> DocStep? {
		guard contains(block), !text.isEmpty else { return nil }
		let live = atomIDs(in: block)
		let position = max(0, min(offset, live.count))
		var left: HLC? = position > 0 ? live[position - 1] : nil

		// build against a scratch copy, then apply the step once so the local
		// document and a remote replica run the same code path. the right
		// origin is the *tombstone-inclusive* successor: inserting at the end
		// of a block whose last character was deleted must find the tombstone,
		// not `nil`, or the placement rule has no right child to hang from.
		var scratch = sequenceOrEmpty(block)
		var right = scratch.successor(of: left)
		var atoms: [TextAtom] = []
		var cursor = clock
		for character in text {
			guard let node = scratch.node(for: character, after: left, before: right, id: cursor) else { break }
			scratch.apply(.insert(node))
			atoms.append(TextAtom(
				id: cursor,
				parent: node.parent,
				side: node.side,
				character: character,
				marks: marks
			))
			left = cursor
			right = scratch.successor(of: left)
			cursor = cursor.tick()
		}
		guard !atoms.isEmpty else { return nil }
		let step = DocStep(stamp: atoms[0].id, kind: .insertText(DocStep.InsertText(block: block, atoms: atoms)))
		clock = cursor
		apply(step)
		return step
	}

	/// delete the characters in `range` of one block.
	@discardableResult
	public mutating func deleteText(
		in block: BlockID,
		range: Range<Int>,
		clock: inout HLC
	) -> DocStep? {
		guard contains(block) else { return nil }
		let atoms = atomIDs(in: block, range: range)
		guard !atoms.isEmpty else { return nil }
		let stamp = clock
		let step = DocStep(stamp: stamp, kind: .delete(DocStep.Delete(
			block: block,
			target: .text,
			atoms: atoms
		)))
		docAdvanceClock(&clock, by: 1)
		apply(step)
		return step
	}

	/// set or clear one mark over a character range, one step per block.
	@discardableResult
	public mutating func format(
		_ range: DocRange,
		mark: Mark,
		value: Bool,
		clock: inout HLC
	) -> [DocStep] {
		let ids = blockIDs
		guard let first = ids.firstIndex(of: range.start.block) else { return [] }
		let last = ids.firstIndex(of: range.end.block) ?? first
		guard first <= last else { return [] }
		var steps: [DocStep] = []
		for block in ids[first...last] {
			let atoms = atoms(in: block, covering: range)
			guard !atoms.isEmpty else { continue }
			let stamp = clock
			let step = DocStep(stamp: stamp, kind: .format(DocStep.Format(
				block: block,
				mark: mark,
				value: value,
				atoms: atoms
			)))
			docAdvanceClock(&clock, by: 1)
			apply(step)
			steps.append(step)
		}
		return steps
	}

	/// insert a normalized paste at a caret position, returning the steps to
	/// broadcast.
	///
	/// a flowing paste block of the same kind as the caret block merges into it
	/// at the caret; every other block lands as a new block after it. the caret
	/// block is never split, so a paste into the middle of a paragraph leaves
	/// the tail where it was — the editor that wants a split issues one
	/// explicitly.
	@discardableResult
	public mutating func insertPaste(
		_ paste: PasteResult,
		at position: DocPosition,
		clock: inout HLC
	) -> [DocStep] {
		guard !paste.blocks.isEmpty else { return [] }
		var steps: [DocStep] = []
		let caret = contains(position.block) ? position.block : blockIDs.last
		var firstIndex = 0

		if let block = caret, paste.blocks[0].kind == meta(of: block).kind {
			var offset = max(0, min(position.offset, atomIDs(in: block).count))
			for run in paste.blocks[0].runs {
				guard let step = insertText(run.text, into: block, at: offset, marks: run.marks, clock: &clock) else {
					continue
				}
				offset += run.text.count
				steps.append(step)
			}
			firstIndex = 1
		}

		let inserted = paste.blocks.count - firstIndex
		guard inserted > 0 else { return steps }
		var cursor = caret.flatMap { blockIDs.firstIndex(of: $0) }
		for offset in 0..<inserted {
			let index = cursor.map { $0 + 1 } ?? blockIDs.count
			guard let step = insertBlock(
				kind: paste.blocks[firstIndex + offset].kind,
				indent: paste.blocks[firstIndex + offset].indent,
				at: index,
				clock: &clock
			) else { continue }
			steps.append(step)
			cursor = index
			if case .insertBlock(let insert) = step.kind {
				var textOffset = 0
				for run in paste.blocks[firstIndex + offset].runs {
					if let textStep = insertText(
						run.text,
						into: insert.id,
						at: textOffset,
						marks: run.marks,
						clock: &clock
					) {
						steps.append(textStep)
					}
					textOffset += run.text.count
				}
			}
		}
		return steps
	}

	// MARK: - private helpers

	/// the block's sequence, or an empty one.
	private func sequenceOrEmpty(_ block: BlockID) -> FugueSequence<Character> {
		text[block] ?? FugueSequence<Character>()
	}

	/// the atom ids in `block` covered by `range` for any part of the range
	/// that falls inside it.
	private func atoms(in block: BlockID, covering range: DocRange) -> [HLC] {
		let lower: Int
		let upper: Int
		if block == range.start.block {
			lower = range.start.offset
		} else {
			lower = 0
		}
		if block == range.end.block {
			upper = range.end.offset
		} else {
			upper = atomIDs(in: block).count
		}
		guard lower < upper else { return [] }
		return atomIDs(in: block, range: lower..<upper)
	}
}
