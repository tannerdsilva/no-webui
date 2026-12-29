import WebUISync
import WebUIWire

// MARK: - document schema
//
// the rich-text document model (D15): blocks with stable ids, inline text as a
// replicated character sequence, and marks as per-character last-writer-wins
// registers. it is a decision-side type — no foundation, no i/o, no async — so
// the embedded wasm sdk builds the same code the server and the tests run.
//
// three inherited crdts do the convergence, each for the reason it exists:
//
//   block order    ``LWWMap`` of ``FractionalKey``. inserting between two
//                  blocks mints one key strictly between theirs, so a move is
//                  one register write, not a rewrite of the tail. a concurrent
//                  move is a concurrent write to one key, and the greater
//                  ``HLC`` stamp wins.
//   block metadata ``LWWMap`` of ``BlockKind``/indent. separate from order so a
//                  move and a kind change never clobber each other.
//   text           ``FugueSequence`` of characters, one sequence per block. the
//                  atom id is the stamp of the insert that created it, so a
//                  delete names the character, not the offset, and a character
//                  inserted concurrently in the same gap has the same meaning
//                  on every replica.
//   marks          ``LWWMap`` keyed by (atom, mark). a format is a register
//                  write per character of the range, so two peers formatting
//                  the same character resolve without a range-merge rule.
//
// the split that matters for an editor: a *position* is (block id, atom id),
// never an integer offset. ``AnchorPos`` names an atom; offsets are derived by
// counting live atoms before it, so they survive every concurrent edit that
// does not delete the characters themselves.

// MARK: - BlockKind

/// the block kinds the schema admits. the raw value is the wire byte, so the
/// order is part of the encoding.
public enum BlockKind: UInt8, Sendable, Hashable, CaseIterable {

	/// a plain paragraph.
	case paragraph = 0
	/// a level-1 heading.
	case heading1 = 1
	/// a level-2 heading.
	case heading2 = 2
	/// a level-3 heading.
	case heading3 = 3
	/// a level-4 heading.
	case heading4 = 4
	/// a level-5 heading.
	case heading5 = 5
	/// a level-6 heading.
	case heading6 = 6
	/// a bullet or ordered list item.
	case listItem = 7
	/// a block quote.
	case quote = 8
	/// a preformatted code block.
	case code = 9

	/// the heading level, or `nil` for a non-heading block.
	public var headingLevel: UInt8? {
		switch self {
		case .heading1: return 1
		case .heading2: return 2
		case .heading3: return 3
		case .heading4: return 4
		case .heading5: return 5
		case .heading6: return 6
		default: return nil
		}
	}

	/// whether the kind carries a heading level.
	public var isHeading: Bool { headingLevel != nil }

	/// whether the kind is prose the editor treats as flowing text.
	///
	/// a paste that lands in a flowing block of the same kind merges into it;
	/// a heading, quote, code block or list item starts its own block.
	public var isFlowing: Bool {
		switch self {
		case .paragraph, .quote: return true
		default: return false
		}
	}
}

// MARK: - BlockID

/// a block's stable identity: the stamp of the step that created it.
///
/// a block keeps this id when it moves, so an anchor or a comment that names a
/// block survives a reorder. it is distinct from the atom ids inside the
/// block's text.
public struct BlockID: Sendable, Hashable, Comparable, CustomStringConvertible {

	/// the creation stamp.
	public let raw: HLC

	public init(_ raw: HLC) {
		self.raw = raw
	}

	public static func < (lhs: BlockID, rhs: BlockID) -> Bool { lhs.raw < rhs.raw }

	public var description: String { "block(\(raw.peerID):\(raw.counter))" }

	/// the id's 16 wire bytes.
	public var encoded: [UInt8] { raw.encoded }
}

// MARK: - Mark

/// an inline mark the schema admits. the raw value is the bit index, so the
/// set's byte and the wire byte are the same vocabulary.
public enum Mark: UInt8, Sendable, Hashable, CaseIterable {

	case bold = 0
	case italic = 1
	case underline = 2
	case strike = 3
	case code = 4
	case highlight = 5

	/// the bit this mark occupies in a ``MarkSet``.
	public var bit: UInt8 { 1 << rawValue }
}

/// a set of inline marks, as one byte.
///
/// unknown bits are masked off, so a hostile payload cannot smuggle a bit the
/// schema does not define.
public struct MarkSet: OptionSet, Sendable, Hashable {

	/// the schema's bits: six marks.
	public static let allBits: UInt8 = 0x3f

	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue & MarkSet.allBits
	}

	public static let bold = MarkSet(rawValue: Mark.bold.bit)
	public static let italic = MarkSet(rawValue: Mark.italic.bit)
	public static let underline = MarkSet(rawValue: Mark.underline.bit)
	public static let strike = MarkSet(rawValue: Mark.strike.bit)
	public static let code = MarkSet(rawValue: Mark.code.bit)
	public static let highlight = MarkSet(rawValue: Mark.highlight.bit)

	/// a set holding exactly `mark`.
	public init(_ mark: Mark) {
		self.init(rawValue: mark.bit)
	}

	/// whether the set holds `mark`.
	public func contains(_ mark: Mark) -> Bool { rawValue & mark.bit != 0 }

	/// the marks in the set, in schema order.
	public var marks: [Mark] {
		var out: [Mark] = []
		for mark in Mark.allCases where contains(mark) { out.append(mark) }
		return out
	}
}

// MARK: - MarkKey

/// the key of one mark register: one mark on one character.
package struct MarkKey: Sendable, Hashable, Comparable {

	/// the character the mark applies to.
	package let atom: HLC

	/// the mark kind.
	package let mark: Mark

	package init(atom: HLC, mark: Mark) {
		self.atom = atom
		self.mark = mark
	}

	package static func < (lhs: MarkKey, rhs: MarkKey) -> Bool {
		if lhs.atom != rhs.atom { return lhs.atom < rhs.atom }
		return lhs.mark.rawValue < rhs.mark.rawValue
	}
}

// MARK: - BlockMeta

/// the register payload for one block: what it is, not where it is.
public struct BlockMeta: Sendable, Equatable, Hashable {

	/// the block's kind.
	public var kind: BlockKind

	/// list nesting depth, capped at ``BlockMeta/indentLimit``.
	public var indent: UInt8

	/// the deepest list nesting the schema admits.
	public static let indentLimit: UInt8 = 3

	public init(kind: BlockKind = .paragraph, indent: UInt8 = 0) {
		self.kind = kind
		self.indent = min(indent, BlockMeta.indentLimit)
	}
}

// MARK: - DocumentSnapshot

/// the document's observable state, in a canonical form.
///
/// two replicas that applied the same steps in any order produce equal
/// snapshots — that equality is the convergence property, and it is what the
/// fuzz suite compares. adjacent characters with equal marks collapse into one
/// run, so the value is compact and its `==` is structural.
public struct DocumentSnapshot: Sendable, Equatable {

	/// a run of adjacent characters sharing one mark set.
	public struct Run: Sendable, Equatable {
		/// the run's text.
		public let text: String
		/// the runs marks, as the schema byte.
		public let marks: UInt8

		public init(text: String, marks: UInt8) {
			self.text = text
			self.marks = marks
		}
	}

	/// one visible block.
	public struct Block: Sendable, Equatable {
		/// the block's stable id.
		public let id: BlockID
		/// the block's kind.
		public let kind: BlockKind
		/// the block's list nesting.
		public let indent: UInt8
		/// the block's text, as mark runs.
		public let runs: [Run]

		public init(id: BlockID, kind: BlockKind, indent: UInt8, runs: [Run]) {
			self.id = id
			self.kind = kind
			self.indent = indent
			self.runs = runs
		}

		/// the block's plain text.
		public var text: String {
			var out = ""
			for run in runs { out += run.text }
			return out
		}
	}

	/// the visible blocks in document order.
	public let blocks: [Block]

	/// the number of tombstoned characters across every block.
	public let tombstoneCount: Int

	/// the number of mark registers (live and tombstoned).
	public let markRegisterCount: Int

	/// the number of live characters held by blocks that are not visible.
	///
	/// a deleted block keeps its text for undo, and that text is still
	/// replicated state: two replicas that applied the same steps must agree
	/// on it, so the snapshot counts it even though no renderer reads it.
	public let hiddenCharacterCount: Int
}

// MARK: - RichTextDocument

/// a replicated rich-text document: ordered blocks, each a character sequence,
/// with per-character marks.
///
/// the type is a pure value. ``apply(_:)`` is idempotent and order-independent;
/// ``stateVector`` records which stamps have been observed. the authoring
/// methods in `Transaction.swift` mint steps against the current state and
/// apply them locally, the same shape ``FugueSequence/insert(_:at:id:)`` uses.
public struct RichTextDocument: Sendable {

	/// block id → its order key.
	private var order: LWWMap<BlockID, FractionalKey>

	/// block id → what the block is.
	private var meta: LWWMap<BlockID, BlockMeta>

	/// block id → its character sequence. a block with no text has no entry.
	/// internal so the authoring extension in `Transaction.swift` can build a
	/// scratch placement without a second copy of the sequence.
	var text: [BlockID: FugueSequence<Character>]

	/// (character, mark) → whether the mark is on.
	private var marks: LWWMap<MarkKey, Bool>

	/// the stamps observed so far.
	private var vector: StateVector

	public init() {
		order = LWWMap()
		meta = LWWMap()
		text = [:]
		marks = LWWMap()
		vector = StateVector()
	}

	// MARK: - observation

	/// the stamps this replica has observed.
	public var stateVector: StateVector { vector }

	/// the number of visible blocks.
	public var blockCount: Int { order.liveCount }

	/// the visible block ids, in document order.
	///
	/// a block's position is its fractional key; equal keys (two peers minting
	/// the same slot) are broken by block id, so the order is total and every
	/// replica computes it identically.
	public var blockIDs: [BlockID] {
		var live: [(key: FractionalKey, id: BlockID)] = []
		live.reserveCapacity(order.liveCount)
		for id in order.keys {
			guard let key = order.value(for: id) else { continue }
			live.append((key, id))
		}
		live.sort { lhs, rhs in
			if lhs.key != rhs.key { return lhs.key < rhs.key }
			return lhs.id < rhs.id
		}
		return live.map { $0.id }
	}

	/// whether `block` is visible.
	public func contains(_ block: BlockID) -> Bool { order.value(for: block) != nil }

	/// the block's order key, or `nil` when it is not visible.
	public func key(of block: BlockID) -> FractionalKey? { order.value(for: block) }

	/// what the block is; a block whose metadata never arrived reads as a
	/// paragraph, so a text-first delivery still renders.
	public func meta(of block: BlockID) -> BlockMeta { meta.value(for: block) ?? BlockMeta() }

	/// the block's live characters in sequence order.
	public func characters(in block: BlockID) -> [Character] {
		text[block]?.values ?? []
	}

	/// the block's live text.
	public func string(in block: BlockID) -> String {
		var out = ""
		for character in characters(in: block) { out.append(character) }
		return out
	}

	/// the block's live atom ids in sequence order.
	public func atomIDs(in block: BlockID) -> [HLC] {
		text[block]?.visibleIDs ?? []
	}

	/// every atom id in the block, tombstones included, in traversal order.
	public func allAtomIDs(in block: BlockID) -> [HLC] {
		text[block]?.allIDs ?? []
	}

	/// whether the block holds an atom with this id (live or tombstoned).
	public func contains(atom: HLC, in block: BlockID) -> Bool {
		text[block]?.contains(atom) ?? false
	}

	/// the marks on one character.
	public func markSet(of atom: HLC) -> MarkSet {
		var set: MarkSet = []
		for mark in Mark.allCases where marks.value(for: MarkKey(atom: atom, mark: mark)) == true {
			set.formUnion(MarkSet(mark))
		}
		return set
	}

	/// the number of live characters in the document.
	public var characterCount: Int {
		var total = 0
		for id in order.keys { total += text[id]?.visibleCount ?? 0 }
		return total
	}

	/// the number of tombstoned characters (every block, visible or not).
	public var tombstoneCount: Int {
		var total = 0
		for sequence in text.values { total += sequence.tombstoneCount }
		return total
	}

	/// the number of mark registers held.
	public var markRegisterCount: Int { marks.count }

	/// the document's observable state, canonicalized.
	public func snapshot() -> DocumentSnapshot {
		var blocks: [DocumentSnapshot.Block] = []
		for id in blockIDs {
			let info = meta(of: id)
			var runs: [DocumentSnapshot.Run] = []
			var current = ""
			var currentMarks: MarkSet = []
			var started = false
			// build runs from the atom ids, so marks are read per atom: two
			// atoms can hold the same character with different marks.
			for atom in atomIDs(in: id) {
				guard let character = text[id]?.node(atom)?.value else { continue }
				let set = markSet(of: atom)
				if !started {
					current = String(character)
					currentMarks = set
					started = true
				} else if set == currentMarks {
					current.append(character)
				} else {
					runs.append(DocumentSnapshot.Run(text: current, marks: currentMarks.rawValue))
					current = String(character)
					currentMarks = set
				}
			}
			if started {
				runs.append(DocumentSnapshot.Run(text: current, marks: currentMarks.rawValue))
			}
			blocks.append(.init(id: id, kind: info.kind, indent: info.indent, runs: runs))
		}
		var hidden = 0
		for (id, sequence) in text where !contains(id) { hidden += sequence.visibleCount }
		return DocumentSnapshot(
			blocks: blocks,
			tombstoneCount: tombstoneCount,
			markRegisterCount: marks.count,
			hiddenCharacterCount: hidden
		)
	}

	// MARK: - replication

	/// apply a step. idempotent and order-independent: a duplicate step, or a
	/// step whose dependencies have not arrived, leaves the state consistent
	/// with every other replica that saw the same steps in another order.
	///
	/// returns whether the step changed anything.
	@discardableResult
	public mutating func apply(_ step: DocStep) -> Bool {
		let changed: Bool
		switch step.kind {
		case .insertBlock(let payload):
			var didChange = order.set(payload.key, for: payload.id, at: step.stamp)
			if meta.set(payload.meta, for: payload.id, at: step.stamp) { didChange = true }
			changed = didChange

		case .insertText(let payload):
			var didChange = false
			var sequence = text[payload.block] ?? FugueSequence<Character>()
			for atom in payload.atoms {
				let node = FugueSequence<Character>.Node(
					id: atom.id,
					parent: atom.parent,
					side: atom.side,
					value: atom.character
				)
				if sequence.apply(.insert(node)) { didChange = true }
				for mark in atom.marks.marks {
					if marks.set(true, for: MarkKey(atom: atom.id, mark: mark), at: atom.id) {
						didChange = true
					}
				}
			}
			text[payload.block] = sequence
			changed = didChange

		case .delete(let payload):
			var didChange = false
			if payload.target != .text {
				if order.remove(for: payload.block, at: step.stamp) { didChange = true }
			}
			// the sequence is materialized even when its insert has not arrived
			// yet: a delete names atom ids, so it must record tombstones before
			// the nodes land or the outcome depends on delivery order.
			if !payload.atoms.isEmpty {
				var sequence = text[payload.block] ?? FugueSequence<Character>()
				for atom in payload.atoms where sequence.delete(atom) { didChange = true }
				text[payload.block] = sequence
			}
			changed = didChange

		case .format(let payload):
			var didChange = false
			for atom in payload.atoms {
				let key = MarkKey(atom: atom, mark: payload.mark)
				if marks.set(payload.value, for: key, at: step.stamp) { didChange = true }
			}
			changed = didChange

		case .move(let payload):
			changed = order.set(payload.key, for: payload.block, at: step.stamp)
		}
		vector.observe(step.stamp)
		return changed
	}

	/// merge another replica's state by union.
	///
	/// this is the catch-up path a snapshot join uses; a step log replay uses
	/// ``apply(_:)`` instead. returns the number of registers that moved.
	@discardableResult
	public mutating func merge(_ other: RichTextDocument) -> Int {
		var changed = order.merge(other.order)
		changed += meta.merge(other.meta)
		changed += marks.merge(other.marks)
		for (block, sequence) in other.text {
			if var mine = text[block] {
				changed += mine.merge(sequence)
				text[block] = mine
			} else {
				text[block] = sequence
				changed += sequence.nodeCount
			}
		}
		changed += vector.merge(other.vector)
		return changed
	}

	// MARK: - authoring state

	/// the current atom id of the character at `offset` in a block's live text.
	func visibleAtom(in block: BlockID, at offset: Int) -> HLC? {
		let ids = atomIDs(in: block)
		guard offset >= 0, offset < ids.count else { return nil }
		return ids[offset]
	}

	/// the atom ids covering `range` in one block, clamped to the live text.
	func atomIDs(in block: BlockID, range: Range<Int>) -> [HLC] {
		let ids = atomIDs(in: block)
		let lower = max(0, min(range.lowerBound, ids.count))
		let upper = max(lower, min(range.upperBound, ids.count))
		return Array(ids[lower..<upper])
	}
}
