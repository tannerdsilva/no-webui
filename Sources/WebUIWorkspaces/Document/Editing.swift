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
	public private(set) var model: DocEditModel

	/// the local peer's identity (the HLC peer id).
	public let peerID: UInt32

	/// the selection.
	public private(set) var selection: DocSelectionState

	/// marks a collapsed caret carries into the next inserted character.
	///
	/// set by a format toggle with no selection (the classic
	/// hold-bold-then-type flow) and cleared by any motion.
	private var pendingMarks: MarkSet?

	private var history: EditHistory<DocEditModel>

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

	// MARK: - observation

	/// the document.
	public var document: RichTextDocument { model.document }

	/// the authoring clock.
	public var clock: HLC { model.clock }

	/// take the steps minted since the last drain.
	public mutating func drain() -> [DocStep] {
		model.drain()
	}

	/// whether an undo is available.
	public var canUndo: Bool { history.canUndo }
	/// whether a redo is available.
	public var canRedo: Bool { history.canRedo }
	/// how many undo steps are held.
	public var undoDepth: Int { history.undoCount }

	/// the visible block ids.
	public var blockIDs: [BlockID] { document.blockIDs }

	/// the selected range, normalized.
	public var range: DocRange { selection.range }

	/// the caret position, clamped to a live block.
	public var caret: DocPosition { clamped(selection.focus) }

	/// the number of characters in the document.
	public var characterCount: Int { document.characterCount }

	/// the number of words (whitespace-separated runs) in the document.
	public var wordCount: Int {
		var count = 0
		for block in document.blockIDs {
			var inWord = false
			for character in document.characters(in: block) {
				let space = isWhitespace(character)
				if !space && !inWord { count += 1 }
				inWord = !space
			}
		}
		return count
	}

	// MARK: - selection

	/// clamp `position` to a live block and its live text.
	public func clamped(_ position: DocPosition) -> DocPosition {
		let ids = document.blockIDs
		guard !ids.isEmpty else { return position }
		if ids.firstIndex(of: position.block) != nil {
			let count = document.atomIDs(in: position.block).count
			return DocPosition(block: position.block, offset: max(0, min(position.offset, count)))
		}
		let index = max(0, min(blockIndex(of: position.block) ?? 0, ids.count - 1))
		return DocPosition(block: ids[index], offset: 0)
	}

	/// the visible index of `block`, or `nil`.
	public func blockIndex(of block: BlockID) -> Int? {
		document.blockIDs.firstIndex(of: block)
	}

	/// place the caret, clearing any selection and pending marks.
	public mutating func setCaret(_ position: DocPosition) {
		selection = DocSelectionState(caret: clamped(position))
		pendingMarks = nil
	}

	/// extend the selection to `position` from the current anchor.
	public mutating func extend(to position: DocPosition) {
		selection = DocSelectionState(anchor: selection.anchor, focus: clamped(position))
		pendingMarks = nil
	}

	/// select from `start` to `end`.
	public mutating func select(_ start: DocPosition, _ end: DocPosition) {
		selection = DocSelectionState(anchor: clamped(start), focus: clamped(end))
		pendingMarks = nil
	}

	/// the marks a character typed at the caret would carry.
	public func effectiveMarks(at position: DocPosition) -> MarkSet {
		if let pendingMarks { return pendingMarks }
		let position = clamped(position)
		let ids = document.atomIDs(in: position.block)
		guard position.offset > 0, position.offset - 1 < ids.count else { return [] }
		return document.markSet(of: ids[position.offset - 1])
	}

	// MARK: - motion

	/// the caret's block index and offset.
	private var caretIndex: (index: Int, offset: Int) {
		let ids = document.blockIDs
		let position = clamped(selection.focus)
		let index = ids.firstIndex(of: position.block) ?? 0
		return (index, position.offset)
	}

	/// move by `delta` characters across block boundaries, or extend.
	public mutating func move(by delta: Int) {
		var position = clamped(selection.focus)
		var remaining = delta
		while remaining != 0 {
			let ids = document.blockIDs
			guard let index = ids.firstIndex(of: position.block) else { break }
			let count = document.atomIDs(in: position.block).count
			if remaining > 0 {
				if position.offset < count {
					position = DocPosition(block: position.block, offset: position.offset + 1)
					remaining -= 1
				} else if index + 1 < ids.count {
					position = DocPosition(block: ids[index + 1], offset: 0)
					remaining -= 1
				} else {
					break
				}
			} else {
				if position.offset > 0 {
					position = DocPosition(block: position.block, offset: position.offset - 1)
					remaining += 1
				} else if index > 0 {
					let previous = ids[index - 1]
					position = DocPosition(block: previous, offset: document.atomIDs(in: previous).count)
					remaining += 1
				} else {
					break
				}
			}
		}
		selection = DocSelectionState(anchor: position, focus: position)
		pendingMarks = nil
	}

	/// move to the start (`delta < 0`) or end of the caret's block.
	public mutating func moveToBlockEdge(forward: Bool) {
		let position = clamped(selection.focus)
		let count = document.atomIDs(in: position.block).count
		let target = DocPosition(block: position.block, offset: forward ? count : 0)
		selection = DocSelectionState(anchor: target, focus: target)
		pendingMarks = nil
	}

	/// move to the document's first or last position.
	public mutating func moveToDocumentEdge(forward: Bool) {
		let ids = document.blockIDs
		guard let first = ids.first, let last = ids.last else { return }
		let target = forward
			? DocPosition(block: last, offset: document.atomIDs(in: last).count)
			: DocPosition(block: first, offset: 0)
		selection = DocSelectionState(anchor: target, focus: target)
		pendingMarks = nil
	}

	/// move one word forward (`delta > 0`) or backward.
	public mutating func moveWord(forward: Bool) {
		let position = clamped(selection.focus)
		let ids = document.blockIDs
		guard let index = ids.firstIndex(of: position.block) else { return }
		let characters = document.characters(in: position.block)
		let offset = min(position.offset, characters.count)
		var target = position
		if forward {
			var cursor = offset
			while cursor < characters.count, !isWordCharacter(characters[cursor]) { cursor += 1 }
			while cursor < characters.count, isWordCharacter(characters[cursor]) { cursor += 1 }
			if cursor == offset, cursor == characters.count, index + 1 < ids.count {
				target = DocPosition(block: ids[index + 1], offset: 0)
			} else {
				target = DocPosition(block: position.block, offset: cursor)
			}
		} else {
			var cursor = offset
			while cursor > 0, !isWordCharacter(characters[cursor - 1]) { cursor -= 1 }
			while cursor > 0, isWordCharacter(characters[cursor - 1]) { cursor -= 1 }
			if cursor == offset, cursor == 0, index > 0 {
				let previous = ids[index - 1]
				target = DocPosition(block: previous, offset: document.atomIDs(in: previous).count)
			} else {
				target = DocPosition(block: position.block, offset: cursor)
			}
		}
		selection = DocSelectionState(anchor: target, focus: target)
		pendingMarks = nil
	}

	/// extend the selection by `delta` characters (shift-arrow).
	public mutating func extend(by delta: Int) {
		let anchor = selection.anchor
		move(by: delta)
		selection = DocSelectionState(anchor: anchor, focus: selection.focus)
	}

	/// extend the selection one word.
	public mutating func extendWord(forward: Bool) {
		let anchor = selection.anchor
		moveWord(forward: forward)
		selection = DocSelectionState(anchor: anchor, focus: selection.focus)
	}

	/// extend the selection to a block edge or the document edge.
	public mutating func extendToBlockEdge(forward: Bool) {
		let anchor = selection.anchor
		moveToBlockEdge(forward: forward)
		selection = DocSelectionState(anchor: anchor, focus: selection.focus)
	}

	/// extend the selection to the document edge.
	public mutating func extendToDocumentEdge(forward: Bool) {
		let anchor = selection.anchor
		moveToDocumentEdge(forward: forward)
		selection = DocSelectionState(anchor: anchor, focus: selection.focus)
	}

	// MARK: - commands

	/// insert `text` at the caret, replacing a selection.
	@discardableResult
	public mutating func insert(_ text: String) -> [DocStep] {
		guard !text.isEmpty else { return [] }
		let marks = effectiveMarks(at: selection.focus)
		let target = selection.isCollapsed ? caret : clamped(range.start)
		let edits = replacementEdits() + [
			DocEdit.insertText(block: target.block, at: target.offset, runs: [PasteRun(text: text, marks: marks)]),
		]
		pendingMarks = marks
		guard record(edits) else { return [] }
		selection = DocSelectionState(caret: DocPosition(block: target.block, offset: target.offset + text.count))
		return drain()
	}

	/// split the caret's block at the caret, leaving the caret in the new block.
	@discardableResult
	public mutating func insertNewline() -> [DocStep] {
		let position = clamped(selection.focus)
		let ids = document.blockIDs
		guard let index = ids.firstIndex(of: position.block) else { return [] }
		let count = document.atomIDs(in: position.block).count
		let tail = model.runs(in: position.block, range: position.offset..<count)
		let tailCount = tail.reduce(0) { $0 + $1.text.count }
		let info = document.meta(of: position.block)
		let id = model.reserveBlockID()
		var edits = replacementEdits()
		if !selection.isCollapsed {
			// a split with a selection deletes it first; the caret block is
			// the start block, so the split runs there.
			edits.append(.insertBlock(
				index: index + 1, id: id, key: nil, kind: info.kind, indent: info.indent, runs: []
			))
			guard record(edits) else { return [] }
			selection = DocSelectionState(caret: DocPosition(block: id, offset: 0))
			return drain()
		}
		if tailCount > 0 {
			edits.append(.deleteText(block: position.block, at: position.offset, count: tailCount))
		}
		edits.append(.insertBlock(
			index: index + 1, id: id, key: nil, kind: info.kind, indent: info.indent, runs: tail
		))
		guard record(edits) else { return [] }
		selection = DocSelectionState(caret: DocPosition(block: id, offset: 0))
		pendingMarks = nil
		return drain()
	}

	/// delete backward: a character, or the block boundary at offset 0.
	@discardableResult
	public mutating func backspace() -> [DocStep] {
		if !selection.isCollapsed {
			let edits = replacementEdits()
			guard record(edits) else { return [] }
			selection = DocSelectionState(caret: caret)
			return drain()
		}
		let position = clamped(selection.focus)
		let ids = document.blockIDs
		guard let index = ids.firstIndex(of: position.block) else { return [] }
		if position.offset > 0 {
			guard record([.deleteText(block: position.block, at: position.offset - 1, count: 1)]) else {
				return []
			}
			selection = DocSelectionState(caret: DocPosition(block: position.block, offset: position.offset - 1))
			return drain()
		}
		guard index > 0 else { return [] }
		let previous = ids[index - 1]
		let previousCount = document.atomIDs(in: previous).count
		let mine = model.runs(in: position.block, range: 0..<document.atomIDs(in: position.block).count)
		let edits: [DocEdit] = [
			.insertText(block: previous, at: previousCount, runs: mine),
			.deleteBlock(
				id: position.block, index: index, key: document.key(of: position.block) ?? FractionalKey(bytes: [128]),
				kind: document.meta(of: position.block).kind,
				indent: document.meta(of: position.block).indent,
				runs: mine
			),
		]
		guard record(edits) else { return [] }
		selection = DocSelectionState(caret: DocPosition(block: previous, offset: previousCount))
		return drain()
	}

	/// delete forward: a character, or join the next block at the block end.
	@discardableResult
	public mutating func deleteForward() -> [DocStep] {
		if !selection.isCollapsed {
			let edits = replacementEdits()
			guard record(edits) else { return [] }
			selection = DocSelectionState(caret: caret)
			return drain()
		}
		let position = clamped(selection.focus)
		let ids = document.blockIDs
		guard let index = ids.firstIndex(of: position.block) else { return [] }
		let count = document.atomIDs(in: position.block).count
		if position.offset < count {
			guard record([.deleteText(block: position.block, at: position.offset, count: 1)]) else {
				return []
			}
			return drain()
		}
		guard index + 1 < ids.count else { return [] }
		let next = ids[index + 1]
		let runs = model.runs(in: next, range: 0..<document.atomIDs(in: next).count)
		let edits: [DocEdit] = [
			.insertText(block: position.block, at: count, runs: runs),
			.deleteBlock(
				id: next, index: index + 1, key: document.key(of: next) ?? FractionalKey(bytes: [128]),
				kind: document.meta(of: next).kind, indent: document.meta(of: next).indent, runs: runs
			),
		]
		guard record(edits) else { return [] }
		return drain()
	}

	/// toggle one mark over the selection, or arm it for the next character.
	@discardableResult
	public mutating func toggle(_ mark: Mark) -> [DocStep] {
		if selection.isCollapsed {
			var marks = effectiveMarks(at: selection.focus)
			if marks.contains(mark) { marks.remove(MarkSet(mark)) } else { marks.formUnion(MarkSet(mark)) }
			pendingMarks = marks
			return []
		}
		let range = selection.range
		let ids = document.blockIDs
		guard let first = ids.firstIndex(of: range.start.block) else { return [] }
		let last = ids.firstIndex(of: range.end.block) ?? first
		var edits: [DocEdit] = []
		var allSet = true
		for block in ids[first...max(first, last)] {
			let atoms = document.atomIDs(in: block)
			let lower = block == range.start.block ? range.start.offset : 0
			let upper = block == range.end.block ? range.end.offset : atoms.count
			guard lower < upper else { continue }
			var values: [UInt8] = []
			values.reserveCapacity(upper - lower)
			for offset in lower..<upper {
				let set = document.markSet(of: atoms[offset])
				if !set.contains(mark) { allSet = false }
				values.append(set.rawValue)
			}
			let wanted: UInt8 = allSet ? 0 : mark.bit
			for index in values.indices {
				values[index] = wanted == 0 ? values[index] & ~mark.bit : values[index] | mark.bit
			}
			edits.append(.marks(block: block, at: lower, values: values))
		}
		guard !edits.isEmpty, record(edits) else { return [] }
		pendingMarks = nil
		return drain()
	}

	/// insert a normalized paste, replacing a selection.
	@discardableResult
	public mutating func paste(_ result: PasteResult) -> [DocStep] {
		guard !result.blocks.isEmpty else { return [] }
		var edits = replacementEdits()
		let position = caret
		let ids = document.blockIDs
		let index = ids.firstIndex(of: position.block) ?? 0
		let kind = document.meta(of: position.block).kind
		let firstBlock = result.blocks[0]
		var landing = position
		if firstBlock.kind == kind || (kind == .paragraph && firstBlock.kind.isFlowing) {
			edits.append(.insertText(block: position.block, at: position.offset, runs: firstBlock.runs))
			let advance = firstBlock.runs.reduce(0) { $0 + $1.text.count }
			landing = DocPosition(block: position.block, offset: position.offset + advance)
			for offset in 1..<result.blocks.count {
				let block = result.blocks[offset]
				let id = model.reserveBlockID()
				edits.append(.insertBlock(
					index: index + offset, id: id, key: nil,
					kind: block.kind, indent: block.indent, runs: block.runs
				))
				landing = DocPosition(block: id, offset: block.runs.reduce(0) { $0 + $1.text.count })
			}
		} else {
			for offset in 0..<result.blocks.count {
				let block = result.blocks[offset]
				let id = model.reserveBlockID()
				edits.append(.insertBlock(
					index: index + offset, id: id, key: nil,
					kind: block.kind, indent: block.indent, runs: block.runs
				))
				landing = DocPosition(block: id, offset: block.runs.reduce(0) { $0 + $1.text.count })
			}
		}
		guard record(edits) else { return [] }
		selection = DocSelectionState(caret: clamped(landing))
		return drain()
	}

	/// undo the last local step.
	@discardableResult
	public mutating func undo() -> [DocStep] {
		let stamp = model.clock.tick()
		let applied = history.undo(in: &model, at: stamp)
		guard !applied.isEmpty else { return [] }
		pendingMarks = nil
		selection = DocSelectionState(caret: clamped(selection.focus))
		return drain()
	}

	/// redo the last undone local step.
	@discardableResult
	public mutating func redo() -> [DocStep] {
		let stamp = model.clock.tick()
		let applied = history.redo(in: &model, at: stamp)
		guard !applied.isEmpty else { return [] }
		pendingMarks = nil
		selection = DocSelectionState(caret: clamped(selection.focus))
		return drain()
	}

	// MARK: - remote

	/// apply steps another replica authored.
	///
	/// the clock merges every stamp it sees, so the next local edit is stamped
	/// after the newest remote op.
	@discardableResult
	public mutating func applyRemote(_ steps: [DocStep]) -> Bool {
		var changed = false
		for step in steps where model.applyRemote(step) { changed = true }
		selection = DocSelectionState(caret: clamped(selection.focus))
		return changed
	}

	// MARK: - private

	/// the edits that remove the current selection, if it is not collapsed.
	private func replacementEdits() -> [DocEdit] {
		guard !selection.isCollapsed else { return [] }
		let range = selection.range
		let ids = document.blockIDs
		guard let first = ids.firstIndex(of: range.start.block) else { return [] }
		let last = ids.firstIndex(of: range.end.block) ?? first
		if first == last {
			let count = range.end.offset - range.start.offset
			guard count > 0 else { return [] }
			return [.deleteText(block: range.start.block, at: range.start.offset, count: count)]
		}
		let startCount = document.atomIDs(in: range.start.block).count
		let endTail = model.runs(in: range.end.block, range: range.end.offset..<document.atomIDs(in: range.end.block).count)
		var edits: [DocEdit] = [
			.deleteText(block: range.start.block, at: range.start.offset, count: max(0, startCount - range.start.offset)),
			.insertText(block: range.start.block, at: range.start.offset, runs: endTail),
		]
		for index in stride(from: last, through: first + 1, by: -1) {
			let block = ids[index]
			edits.append(.deleteBlock(
				id: block, index: index, key: document.key(of: block) ?? FractionalKey(bytes: [128]),
				kind: document.meta(of: block).kind, indent: document.meta(of: block).indent,
				runs: model.runs(in: block, range: 0..<document.atomIDs(in: block).count)
			))
		}
		return edits
	}

	/// record one or more edits as a single undo step and apply them.
	private mutating func record(_ edits: [DocEdit]) -> Bool {
		guard !edits.isEmpty else { return false }
		let edit: DocEdit = edits.count == 1 ? edits[0] : .group(edits)
		let stamp = model.clock
		return history.record(edit, origin: peerID, in: &model, at: stamp)
	}

	// MARK: - character classes

	func isWhitespace(_ character: Character) -> Bool {
		guard let scalar = character.unicodeScalars.first else { return true }
		switch scalar {
		case " ", "\t", "\n", "\r", "\u{00A0}", "\u{3000}", "\u{000B}", "\u{000C}":
			return true
		default:
			return false
		}
	}

	func isWordCharacter(_ character: Character) -> Bool {
		guard let scalar = character.unicodeScalars.first else { return false }
		if scalar == "_" { return true }
		if scalar >= "a", scalar <= "z" { return true }
		if scalar >= "A", scalar <= "Z" { return true }
		if scalar >= "0", scalar <= "9" { return true }
		return scalar.value > 0x7F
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
