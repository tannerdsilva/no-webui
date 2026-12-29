// the editing commands: typing, splitting, deleting, marks and paste, plus
// the observation, remote and character-class doors they share.

import WebUISync
import WebUIWire

extension DocsEditor {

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
