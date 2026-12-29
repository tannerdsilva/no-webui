// the selection and history doors: selection placement and motion, and the
// undo/redo pair.

import WebUISync
import WebUIWire

extension DocsEditor {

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

	// MARK: - undo and redo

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
}
