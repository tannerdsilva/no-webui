import WebUISync
import WebUIWire

// MARK: - the editor's edit vocabulary
//
// a ``DocStep`` is the wire op: compact, self-contained, idempotent. it is not
// enough to undo an edit, because a delete names atom ids and does not retain
// the characters or the marks it removed (D15's `inverted(at:)` says exactly
// this). the editor's history therefore works in a *content* vocabulary:
// ``DocEdit`` names characters and offsets, and the document derives its
// inverse from the state the apply observed.
//
// that is the shape an undo needs — "put these characters back at this offset"
// rather than "re-create atom 7" — and it composes with remote edits the way a
// local editing command should: the inverse is re-derived against the document
// as it stands when the undo runs.

/// one undoable primitive in the editor's content vocabulary.
///
/// a group is one undo step (a split, a merge, a paste that replaces a
/// selection). the inverse of a group reverses its members, so replaying the
/// inverse in order restores the pre-state.
public indirect enum DocEdit: Sendable, Equatable {

	/// insert `runs` into `block` at `offset`.
	case insertText(block: BlockID, at: Int, runs: [PasteRun])

	/// remove `count` characters of `block` starting at `offset`.
	case deleteText(block: BlockID, at: Int, count: Int)

	/// insert a block at `index` with these runs, then fill it.
	///
	/// `id` and `key` are carried so an undo of a block delete restores the
	/// same identity and order slot: the order register is last-writer-wins
	/// with tombstones, so a re-set at a newer stamp revives the block under
	/// its own id. a fresh split passes `nil`/`nil` and mints.
	case insertBlock(index: Int, id: BlockID?, key: FractionalKey?, kind: BlockKind, indent: UInt8, runs: [PasteRun])

	/// delete a block, keeping what an undo needs to restore it.
	case deleteBlock(id: BlockID, index: Int, key: FractionalKey, kind: BlockKind, indent: UInt8, runs: [PasteRun])

	/// write the mark bits `values` over `count` characters of `block`,
	/// one byte per character (a ``MarkSet`` raw value).
	///
	/// the pre-state bytes travel back in the inverse, so undoing a
	/// format over a mixed range restores the exact mix.
	case marks(block: BlockID, at: Int, values: [UInt8])

	/// a composite edit: applied in order, undone in reverse order.
	case group([DocEdit])
}

// MARK: - DocEditModel

/// a ``RichTextDocument`` plus the clock and outbox an editor's history needs.
///
/// every apply mints real ``DocStep``s through the document's authoring API and
/// appends them to ``outbox``. the editor drains that outbox and batches it to
/// the server — typing never round-trips, and the durable lane carries whole
/// gestures rather than keystrokes.
///
/// `transform(_:at:)` re-derives an edit against the current state: a text
/// insert whose characters are already at the offset is satisfied, and a delete
/// of an empty range is satisfied. anything else applies as written, at a fresh
/// stamp, which is what makes an undo a normal CRDT op rather than a replay.
public struct DocEditModel: Sendable, UndoableDocument {

	public typealias Edit = DocEdit

	/// the document.
	public private(set) var document: RichTextDocument

	/// the authoring clock: always ahead of every stamp observed locally.
	public var clock: HLC

	/// the steps minted since the last ``drain()``.
	public private(set) var outbox: [DocStep]

	public init(document: RichTextDocument = RichTextDocument(), clock: HLC) {
		self.document = document
		self.clock = clock
		self.outbox = []
	}

	/// take the minted steps and clear the outbox.
	public mutating func drain() -> [DocStep] {
		let steps = outbox
		outbox.removeAll(keepingCapacity: true)
		return steps
	}

	/// mint a block id and advance the clock past it, so a caller can name a
	/// block it is about to insert (a split needs the id up front).
	public mutating func reserveBlockID() -> BlockID {
		let id = BlockID(clock)
		docAdvanceClock(&clock, by: 1)
		return id
	}

	/// apply one step another replica authored: the clock absorbs its stamp, so
	/// the next local edit is minted after it.
	///
	/// no step is queued for broadcast — a remote op is never echoed.
	@discardableResult
	public mutating func applyRemote(_ step: DocStep) -> Bool {
		clock = clock.merged(with: step.stamp)
		return document.apply(step)
	}

	/// apply one edit at `stamp`, returning what reverses it.
	@discardableResult
	public mutating func apply(_ edit: DocEdit, at stamp: HLC) -> DocEdit? {
		clock = clock.merged(with: stamp)
		return applyPrimitive(edit)
	}

	/// re-derive `edit` against the current state; `nil` when it is already
	/// satisfied.
	public func transform(_ edit: DocEdit, at stamp: HLC) -> DocEdit? {
		switch edit {
		case .insertText(let block, let at, let runs):
			guard document.contains(block) else { return nil }
			let text = runs.map { $0.text }.joined()
			guard !text.isEmpty else { return nil }
			let existing = Array(document.characters(in: block))
			let lower = max(0, min(at, existing.count))
			let upper = min(existing.count, lower + text.count)
			guard lower < upper else { return edit }
			let window = String(existing[lower..<upper])
			return window == text ? nil : edit
		case .deleteText(let block, let at, let count):
			guard document.contains(block) else { return nil }
			guard at < document.atomIDs(in: block).count, count > 0 else { return nil }
			return edit
		case .marks(let block, let at, let values):
			guard document.contains(block) else { return nil }
			guard at < document.atomIDs(in: block).count, !values.isEmpty else { return nil }
			return edit
		case .insertBlock, .deleteBlock, .group:
			return edit
		}
	}
}

// MARK: - primitives

extension DocEditModel {

	/// apply one primitive, minting steps and returning its inverse.
	mutating func applyPrimitive(_ edit: DocEdit) -> DocEdit? {
		switch edit {
		case .insertText(let block, let at, let runs):
			guard document.contains(block) else { return nil }
			var offset = max(0, min(at, document.atomIDs(in: block).count))
			var inserted = 0
			for run in runs where !run.text.isEmpty {
				guard let step = document.insertText(
					run.text, into: block, at: offset, marks: run.marks, clock: &clock
				) else { continue }
				outbox.append(step)
				offset += run.text.count
				inserted += run.text.count
			}
			guard inserted > 0 else { return nil }
			return .deleteText(block: block, at: at, count: inserted)

		case .deleteText(let block, let at, let count):
			guard document.contains(block) else { return nil }
			let ids = document.atomIDs(in: block)
			let lower = max(0, min(at, ids.count))
			let upper = max(lower, min(at + count, ids.count))
			guard lower < upper else { return nil }
			let runs = runs(in: block, range: lower..<upper)
			guard let step = document.deleteText(in: block, range: lower..<upper, clock: &clock) else {
				return nil
			}
			outbox.append(step)
			return .insertText(block: block, at: lower, runs: runs)

		case .insertBlock(let index, let id, let key, let kind, let indent, let runs):
			let stamp = clock
			let resolvedID = id ?? BlockID(stamp)
			if document.contains(resolvedID) { return nil }
			let resolvedKey = key ?? document.slotKey(at: index)
			let step = DocStep(stamp: stamp, kind: .insertBlock(DocStep.InsertBlock(
				id: resolvedID,
				meta: BlockMeta(kind: kind, indent: indent),
				key: resolvedKey
			)))
			docAdvanceClock(&clock, by: 1)
			outbox.append(step)
			document.apply(step)
			// a block restored under its own id still owns its character
			// sequence: `deleteBlock` buries the order register, it does not
			// drop the text. filling it again would duplicate every character,
			// so the runs are written only into a block that has no atoms.
			guard document.allAtomIDs(in: resolvedID).isEmpty else {
				return .deleteBlock(
					id: resolvedID,
					index: index,
					key: resolvedKey,
					kind: kind,
					indent: indent,
					runs: runs
				)
			}
			var offset = 0
			for run in runs where !run.text.isEmpty {
				guard let textStep = document.insertText(
					run.text, into: resolvedID, at: offset, marks: run.marks, clock: &clock
				) else { continue }
				outbox.append(textStep)
				offset += run.text.count
			}
			return .deleteBlock(
				id: resolvedID,
				index: index,
				key: resolvedKey,
				kind: kind,
				indent: indent,
				runs: runs
			)

		case .deleteBlock(let id, let index, let key, _, _, let runs):
			guard document.contains(id) else { return nil }
			let info = document.meta(of: id)
			let resolvedKey = document.key(of: id) ?? key
			let captured = runs.isEmpty ? self.runs(in: id, range: 0..<document.atomIDs(in: id).count) : runs
			guard let step = document.deleteBlock(id, clock: &clock) else { return nil }
			outbox.append(step)
			return .insertBlock(
				index: index,
				id: id,
				key: resolvedKey,
				kind: info.kind,
				indent: info.indent,
				runs: captured
			)

		case .marks(let block, let at, let values):
			guard document.contains(block) else { return nil }
			let ids = document.atomIDs(in: block)
			let lower = max(0, min(at, ids.count))
			let upper = min(ids.count, lower + values.count)
			guard lower < upper, !values.isEmpty else { return nil }
			var previous: [UInt8] = []
			previous.reserveCapacity(upper - lower)
			for offset in lower..<upper {
				previous.append(document.markSet(of: ids[offset]).rawValue)
			}
			for mark in Mark.allCases {
				var on: [HLC] = []
				var off: [HLC] = []
				for (index, offset) in (lower..<upper).enumerated() {
					let wanted = values[index] & mark.bit != 0
					let held = document.markSet(of: ids[offset]).contains(mark)
					if wanted && !held { on.append(ids[offset]) }
					if !wanted && held { off.append(ids[offset]) }
				}
				if !on.isEmpty {
					outbox.append(makeFormatStep(block: block, mark: mark, value: true, atoms: on))
				}
				if !off.isEmpty {
					outbox.append(makeFormatStep(block: block, mark: mark, value: false, atoms: off))
				}
			}
			guard !outbox.isEmpty else { return nil }
			return .marks(block: block, at: lower, values: previous)

		case .group(let edits):
			var inverses: [DocEdit] = []
			inverses.reserveCapacity(edits.count)
			for member in edits {
				guard let inverse = applyPrimitive(member) else { continue }
				inverses.append(inverse)
			}
			guard !inverses.isEmpty else { return nil }
			return .group(inverses.reversed())
		}
	}

	/// build and apply one format step over explicit atoms.
	private mutating func makeFormatStep(
		block: BlockID, mark: Mark, value: Bool, atoms: [HLC]
	) -> DocStep {
		let step = DocStep(stamp: clock, kind: .format(DocStep.Format(
			block: block, mark: mark, value: value, atoms: atoms
		)))
		docAdvanceClock(&clock, by: 1)
		document.apply(step)
		return step
	}

	/// the characters and marks of `range` as runs.
	func runs(in block: BlockID, range: Range<Int>) -> [PasteRun] {
		let ids = document.atomIDs(in: block)
		let lower = max(0, min(range.lowerBound, ids.count))
		let upper = max(lower, min(range.upperBound, ids.count))
		var runs: [PasteRun] = []
		var text = ""
		var marks: MarkSet = []
		var started = false
		for atom in ids[lower..<upper] {
			guard let character = document.text[block]?.node(atom)?.value else { continue }
			let set = document.markSet(of: atom)
			if !started {
				text = String(character)
				marks = set
				started = true
			} else if set == marks {
				text.append(character)
			} else {
				runs.append(PasteRun(text: text, marks: marks))
				text = String(character)
				marks = set
			}
		}
		if started { runs.append(PasteRun(text: text, marks: marks)) }
		return runs
	}
}

// MARK: - DocSelectionState

/// the editor's selection: an anchor and a focus, either may lead.
public struct DocSelectionState: Sendable, Hashable {

	/// where the selection began.
	public var anchor: DocPosition
	/// where the caret currently is.
	public var focus: DocPosition

	public init(anchor: DocPosition, focus: DocPosition) {
		self.anchor = anchor
		self.focus = focus
	}

	/// a collapsed selection at `position`.
	public init(caret: DocPosition) {
		self.anchor = caret
		self.focus = caret
	}

	/// whether the selection is a caret.
	public var isCollapsed: Bool { anchor == focus }

	/// the selected range, normalized.
	public var range: DocRange {
		if focus == anchor { return DocRange(start: anchor, end: focus) }
		return isBefore(focus, anchor)
			? DocRange(start: focus, end: anchor)
			: DocRange(start: anchor, end: focus)
	}

	/// document order for two positions.
	private func isBefore(_ lhs: DocPosition, _ rhs: DocPosition) -> Bool {
		if lhs.block == rhs.block { return lhs.offset < rhs.offset }
		return lhs.block < rhs.block
	}
}

// MARK: - DocsEditor

/// the editing session over one document: selection, history, clock and the
/// commands a text editor needs.
///
/// every command applies locally and returns the ``DocStep``s it minted. the
/// caller batches them; nothing here knows about a socket.
public struct DocsEditor: Sendable {

	/// the document, clock and outbox.
	public internal(set) var model: DocEditModel

	/// the local peer's identity (the HLC peer id).
	public let peerID: UInt32

	/// the selection.
	public internal(set) var selection: DocSelectionState

	/// marks a collapsed caret carries into the next inserted character.
	///
	/// set by a format toggle with no selection (the classic
	/// hold-bold-then-type flow) and cleared by any motion.
	var pendingMarks: MarkSet?

	var history: EditHistory<DocEditModel>

	public init(document: RichTextDocument = RichTextDocument(), peerID: UInt32, clock: HLC? = nil) {
		let stamp: HLC
		if let clock {
			stamp = clock
		} else if let greatest = document.maxStamp() {
			// the caller's clock must be ahead of every stamp the replica has
			// observed, or a last-writer-wins register write with a stale stamp
			// is dropped. a fresh editor derives that from the document's own
			// identities instead of trusting a wall clock the seed never saw.
			stamp = HLC(
				epochSeconds: greatest.epochSeconds,
				counter: greatest.counter &+ 1,
				peerID: peerID
			)
		} else {
			stamp = HLC(epochSeconds: 1, counter: 0, peerID: peerID)
		}
		self.model = DocEditModel(document: document, clock: stamp)
		self.peerID = peerID
		self.history = EditHistory(origin: peerID)
		let first = document.blockIDs.first
		self.selection = DocSelectionState(caret: DocPosition(block: first ?? BlockID(stamp), offset: 0))
	}
}

// MARK: - canonical snapshot bytes
//
// the observable document, in one deterministic byte string: block ids in
// order, each block's kind/indent, and its runs' marks and text. two replicas
// that converged produce the same bytes, and an undo that restored the
// pre-state produces the bytes it started from. the digest is sha-256 over
// those bytes — what the gate compares across tabs, and what the server
// reports as the room's document.

extension DocumentSnapshot {

	/// the snapshot's canonical bytes.
	///
	/// the *observable* document: block ids in order, each block's kind and
	/// indent, its runs' marks and text. tombstone and mark-register counts are
	/// deliberately excluded — they are bookkeeping, not the document, and an
	/// undo is a normal CRDT op (an undo of an insert tombstones the atoms it
	/// removes), so a converged document legitimately carries more tombstones
	/// than the state it was restored from.
	public func canonicalBytes() -> [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(64 + blocks.count * 32)
		out.append(contentsOf: [0x44, 0x4F, 0x43, 0x31]) // "DOC1"
		appendVarint(UInt64(blocks.count), into: &out)
		for block in blocks {
			out.append(contentsOf: block.id.raw.encoded)
			out.append(block.kind.rawValue)
			out.append(block.indent)
			appendVarint(UInt64(block.runs.count), into: &out)
			for run in block.runs {
				out.append(run.marks)
				let utf8 = Array(run.text.utf8)
				appendVarint(UInt64(utf8.count), into: &out)
				out.append(contentsOf: utf8)
			}
		}
		return out
	}

	/// lowercase hex sha-256 over ``canonicalBytes()``.
	public func digest() -> String {
		SHA256Digest.hex(canonicalBytes())
	}

	private func appendVarint(_ value: UInt64, into out: inout [UInt8]) {
		var remaining = value
		repeat {
			var byte = UInt8(remaining & 0x7F)
			remaining >>= 7
			if remaining != 0 { byte |= 0x80 }
			out.append(byte)
		} while remaining != 0
	}
}

// MARK: - the greatest stamp a document carries

extension RichTextDocument {

	/// the greatest stamp any block or character identity carries.
	///
	/// an editor derives its starting clock from this: a last-writer-wins
	/// register write with a stamp at or below the state it names is dropped
	/// silently, so the first local edit must be minted after every identity
	/// the document already holds. deletions are not identities (a tombstone
	/// keeps no value) — a replica that received one has observed its stamp and
	/// merged it into its clock, which is the case ``DocsEditor/applyRemote(_:)``
	/// handles.
	public func maxStamp() -> HLC? {
		var best: HLC?
		for block in blockIDs {
			if let current = best {
				if block.raw > current { best = block.raw }
			} else {
				best = block.raw
			}
			for atom in allAtomIDs(in: block) {
				if let current = best {
					if atom > current { best = atom }
				} else {
					best = atom
				}
			}
		}
		return best
	}
}

// MARK: - DocLayout
/// a deterministic text layout: the model's characters wrapped into lines, and
/// the pixel geometry a caret, a selection or a hit test needs.
///
/// the metrics are fixed rather than measured. the canvas has no font metrics
/// without a DOM measurement round-trip per run, and an editor's caret must be
/// exact, so the layout owns the advance (a monospace-ish `0.55 × size`) and
/// every consumer — the painter, the caret, the hit test — reads the same one.
/// that is what makes "the caret is positioned from the model, not the DOM"
/// literally true: no DOM read is on the path.
public struct DocLayout: Sendable {

	/// one laid-out line.
	public struct Line: Sendable, Equatable {
		/// the visible block index.
		public let blockIndex: Int
		/// the block.
		public let block: BlockID
		/// the block's kind.
		public let kind: BlockKind
		/// the block's indent.
		public let indent: UInt8
		/// the first character offset of the line inside the block.
		public let start: Int
		/// the character offset one past the line's last character.
		public let end: Int
		/// the line box's top edge, css pixels.
		public let y: Float
		/// the line's runs, marks preserved.
		public let runs: [PasteRun]
	}

	/// a caret box in css pixels.
	public struct Caret: Sendable, Equatable {
		public let x: Float
		public let y: Float
		public let height: Float
		public let line: Int

		public init(x: Float, y: Float, height: Float, line: Int) {
			self.x = x
			self.y = y
			self.height = height
			self.line = line
		}
	}

	/// a filled rectangle in css pixels.
	public struct Rect: Sendable, Equatable {
		public let x: Float
		public let y: Float
		public let width: Float
		public let height: Float

		public init(x: Float, y: Float, width: Float, height: Float) {
			self.x = x
			self.y = y
			self.width = width
			self.height = height
		}
	}

	/// the layout's lines, in document order.
	public let lines: [Line]
	/// the character advance, css pixels.
	public let advance: Float
	/// the line box height, css pixels.
	public let lineHeight: Float
	/// the left margin the text starts at.
	public let originX: Float
	/// the top of the first line.
	public let originY: Float
	/// the width the layout wrapped at.
	public let width: Float
	/// the visible height the layout was computed for.
	public let height: Float
	/// the y one past the last line.
	public let contentHeight: Float

	/// the layout's fixed metrics.
	public static let fontSize: Float = 15
	public static let defaultLineHeight: Float = 24
	public static let defaultOriginX: Float = 24
	public static let defaultOriginY: Float = 24
	public static let gutter: Float = 22

	/// compute the layout of `document` at `width`.
	public static func compute(
		_ document: RichTextDocument,
		width: Float,
		height: Float = 520,
		originX: Float = defaultOriginX,
		originY: Float = defaultOriginY,
		lineHeight: Float = defaultLineHeight
	) -> DocLayout {
		let usable = max(80, width - originX - gutter)
		let advance = fontSize * 0.55
		let maxCharacters = max(8, Int(usable / advance))
		var lines: [Line] = []
		var y = originY
		for (index, block) in document.blockIDs.enumerated() {
			let kind = document.meta(of: block).kind
			let indent = document.meta(of: block).indent
			let characters = document.characters(in: block)
			let atoms = document.atomIDs(in: block)
			var marks: [MarkSet] = []
			marks.reserveCapacity(atoms.count)
			for atom in atoms { marks.append(document.markSet(of: atom)) }
			let inset = Int(indent) * 2
			let lineWidth = max(8, maxCharacters - inset)
			if characters.isEmpty {
				lines.append(Line(
					blockIndex: index, block: block, kind: kind, indent: indent,
					start: 0, end: 0, y: y, runs: []
				))
				y += lineHeight
				continue
			}
			var start = 0
			while start < characters.count {
				var end = min(characters.count, start + lineWidth)
				if end < characters.count {
					// prefer the last space in the window when it is not
					// pathologically early, so words stay whole.
					var space = end
					while space > start + lineWidth / 2, !Self.isSpace(characters[space - 1]) { space -= 1 }
					if space > start + lineWidth / 2 { end = space }
				}
				let runs = runsOf(characters, marks: marks, range: start..<end)
				lines.append(Line(
					blockIndex: index, block: block, kind: kind, indent: indent,
					start: start, end: end, y: y, runs: runs
				))
				y += lineHeight
				start = end
				// a line that is only a break at the very end still occupies
				// one line; an empty tail is not a second line.
			}
		}
		return DocLayout(
			lines: lines, advance: advance, lineHeight: lineHeight,
			originX: originX, originY: originY, width: width, height: height,
			contentHeight: y
		)
	}

	/// the caret box for `position`.
	public func caret(at position: DocPosition) -> Caret {
		guard !lines.isEmpty else {
			return Caret(x: originX, y: originY, height: lineHeight * 0.8, line: 0)
		}
		let index = lineIndex(of: position)
		let line = lines[index]
		let column = max(0, min(position.offset - line.start, max(0, line.end - line.start)))
		return Caret(
			x: originX + Float(line.indent) * 16 + Float(column) * advance,
			y: line.y + lineHeight * 0.14,
			height: lineHeight * 0.72,
			line: index
		)
	}

	/// the line index a position lands on.
	public func lineIndex(of position: DocPosition) -> Int {
		guard !lines.isEmpty else { return 0 }
		let blockIndex = lines.firstIndex { $0.block == position.block } ?? 0
		var last = blockIndex
		for index in blockIndex..<lines.count {
			guard lines[index].block == position.block else { break }
			last = index
			if position.offset < lines[index].end { return index }
			if position.offset == lines[index].end {
				// an offset at a line's end belongs to the next line of the
				// same block when one exists (a wrapped line), else this one.
				if index + 1 < lines.count, lines[index + 1].block == position.block {
					return index + 1
				}
				return index
			}
		}
		return last
	}

	/// the filled rectangles covering `range`.
	public func rects(for range: DocRange) -> [Rect] {
		guard !lines.isEmpty else { return [] }
		let first = lineIndex(of: range.start)
		let last = lineIndex(of: range.end)
		var rects: [Rect] = []
		for index in first...max(first, last) {
			let line = lines[index]
			let lower = line.block == range.start.block ? max(line.start, range.start.offset) : line.start
			let upper = line.block == range.end.block ? min(line.end, range.end.offset) : line.end
			guard upper > lower else { continue }
			let x = originX + Float(line.indent) * 16 + Float(lower - line.start) * advance
			rects.append(Rect(
				x: x,
				y: line.y + lineHeight * 0.14,
				width: Float(upper - lower) * advance,
				height: lineHeight * 0.72
			))
		}
		return rects
	}

	/// the position nearest a point.
	public func position(atX x: Float, y: Float) -> DocPosition {
		guard !lines.isEmpty else { return DocPosition(block: BlockID(HLC(epochSeconds: 0, counter: 0, peerID: 0)), offset: 0) }
		var index = 0
		for candidate in lines.indices where lines[candidate].y <= y {
			index = candidate
		}
		let line = lines[index]
		let column = Int(((x - originX - Float(line.indent) * 16) / advance).rounded())
		let offset = max(line.start, min(line.start + max(0, column), line.end))
		return DocPosition(block: line.block, offset: offset)
	}

	/// the y a block starts at, for a scroll anchor.
	public func y(ofBlock block: BlockID) -> Float? {
		lines.first { $0.block == block }?.y
	}

	private static func isSpace(_ character: Character) -> Bool {
		guard let scalar = character.unicodeScalars.first else { return true }
		return scalar == " " || scalar == "\t" || scalar == "\u{3000}" || scalar == "\u{00A0}"
	}

	private static func runsOf(
		_ characters: [Character], marks: [MarkSet], range: Range<Int>
	) -> [PasteRun] {
		var runs: [PasteRun] = []
		var text = ""
		var current: MarkSet = []
		var started = false
		for offset in range {
			guard offset < characters.count else { break }
			let set = offset < marks.count ? marks[offset] : MarkSet()
			let character = characters[offset]
			if !started {
				text = String(character)
				current = set
				started = true
			} else if set == current {
				text.append(character)
			} else {
				runs.append(PasteRun(text: text, marks: current))
				text = String(character)
				current = set
			}
		}
		if started { runs.append(PasteRun(text: text, marks: current)) }
		return runs
	}
}
