import Testing
import WebUISync
import WebUIWire
import WebUIWorkspaces

// D16's editing layer: the content-edit vocabulary, the undo/redo history, the
// deterministic layout and the DocsLite seed.
//
// the gate this suite backs is `designer/phase5-editor-gate.mjs`; these tests
// are the model half of it — the browser half proves the input shim never
// mutates the model mid-composition.

// MARK: - helpers

private func editorClock(_ peer: UInt32 = 7, _ counter: UInt32 = 0) -> HLC {
	HLC(epochSeconds: 1_780_000_500, counter: counter, peerID: peer)
}

/// a small two-block document: "Hello" then "World".
private func editorSample() -> RichTextDocument {
	var document = RichTextDocument()
	var clock = editorClock(1)
	_ = document.insertBlock(kind: .paragraph, at: 0, clock: &clock)
	guard let first = document.blockIDs.first else { return document }
	_ = document.insertText("Hello", into: first, at: 0, clock: &clock)
	_ = document.insertBlock(kind: .paragraph, at: 1, clock: &clock)
	guard let second = document.blockIDs.last else { return document }
	_ = document.insertText("World", into: second, at: 0, clock: &clock)
	return document
}

/// the document's text, block by block.
private func editorText(_ document: RichTextDocument) -> [String] {
	document.blockIDs.map { document.string(in: $0) }
}

/// every visible character's mark bits, block by block.
private func editorMarks(_ document: RichTextDocument) -> [UInt8] {
	var out: [UInt8] = []
	for block in document.blockIDs {
		for atom in document.atomIDs(in: block) {
			out.append(document.markSet(of: atom).rawValue)
		}
	}
	return out
}

// MARK: - the seed

@Test func docsLiteSeedIsDeterministic() {
	let first = DocsLite.seedDocument()
	let second = DocsLite.seedDocument()
	#expect(first.snapshot().canonicalBytes() == second.snapshot().canonicalBytes())
	#expect(first.blockCount == DocsLite.seedBlocks.count)
	#expect(first.snapshot().digest() == second.snapshot().digest())
	#expect(first.snapshot().digest().count == 64)
}

@Test func docsLiteSeedCarriesTheMarks() {
	let document = DocsLite.seedDocument()
	let runs = document.snapshot().blocks.flatMap(\.runs)
	#expect(runs.contains { $0.marks & MarkSet.bold.rawValue != 0 })
	#expect(runs.contains { $0.marks & MarkSet.italic.rawValue != 0 })
	#expect(runs.contains { $0.marks == 0 })
}

@Test func docsLiteConfigDecodes() {
	let config = DocsLiteConfig.decode("{\"title\":\"Notes\",\"room\":\"r1\"}")
	#expect(config.title == "Notes")
	#expect(config.room == "r1")
	let fallback = DocsLiteConfig.decode("not json")
	#expect(fallback.title == "DocsLite")
	#expect(fallback.room == "docs")
}

// MARK: - editing

@Test func insertAdvancesTheCaret() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 5))
	let steps = editor.insert("!")
	#expect(steps.count == 1)
	#expect(editor.caret.offset == 6)
	#expect(editor.document.string(in: editor.blockIDs[0]) == "Hello!")
}

@Test func newlineSplitsAtTheCaret() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 2))
	let steps = editor.insertNewline()
	#expect(!steps.isEmpty)
	#expect(editorText(editor.document) == ["He", "llo", "World"])
	#expect(editor.caret.offset == 0)
	#expect(editor.caret.block == editor.blockIDs[1])
}

@Test func backspaceAtBlockStartMergesAndUndoRestores() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	let before = editor.document.snapshot().canonicalBytes()
	editor.setCaret(DocPosition(block: editor.blockIDs[1], offset: 0))
	_ = editor.backspace()
	#expect(editorText(editor.document) == ["HelloWorld"], "backspace merge")
	#expect(editor.caret.offset == 5)
	_ = editor.undo()
	#expect(editorText(editor.document) == ["Hello", "World"])
	#expect(editor.document.snapshot().canonicalBytes() == before)
}

@Test func deleteForwardJoinsTheNextBlock() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 5))
	_ = editor.deleteForward()
	#expect(editorText(editor.document) == ["HelloWorld"], "forward merge")
}

@Test func wordMotionWalksAndStops() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 0))
	editor.moveWord(forward: true)
	#expect(editor.caret.offset == 5)
	editor.moveWord(forward: false)
	#expect(editor.caret.offset == 0)
	editor.moveToBlockEdge(forward: true)
	#expect(editor.caret.offset == 5)
	editor.move(by: 1)
	#expect(editor.caret.block == editor.blockIDs[1])
	#expect(editor.caret.offset == 0)
}

@Test func shiftSelectionExtendsAndReplaces() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 1))
	editor.extend(by: 3)
	#expect(editor.range.start.offset == 1)
	#expect(editor.range.end.offset == 4)
	_ = editor.insert("ipp")
	#expect(editor.document.string(in: editor.blockIDs[0]) == "Hippo")
	#expect(editor.caret.offset == 4)
}

@Test func marksToggleOverARangeAndUndoRestoresTheMix() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	let block = editor.blockIDs[0]
	// "Hell" bold, "o" plain.
	editor.select(DocPosition(block: block, offset: 0), DocPosition(block: block, offset: 4))
	_ = editor.toggle(.bold)
	#expect(editorMarks(editor.document) == [1, 1, 1, 1, 0, 0, 0, 0, 0, 0], "toggle1")
	// the selection is now mixed ("Hell" and "o"): a toggle sets the whole
	// range on, and the undo restores the mix exactly.
	editor.select(DocPosition(block: block, offset: 0), DocPosition(block: block, offset: 5))
	_ = editor.toggle(.bold)
	#expect(editorMarks(editor.document) == [1, 1, 1, 1, 1, 0, 0, 0, 0, 0])
	_ = editor.undo()
	#expect(editorMarks(editor.document) == [1, 1, 1, 1, 0, 0, 0, 0, 0, 0])
	_ = editor.undo()
	#expect(editorMarks(editor.document) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
}

@Test func collapsedToggleArmsTheNextCharacter() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 5))
	#expect(editor.toggle(.italic).isEmpty)
	_ = editor.insert("!")
	let atoms = editor.document.atomIDs(in: editor.blockIDs[0])
	#expect(editor.document.markSet(of: atoms[5]).contains(.italic))
}

// MARK: - undo / redo

@Test func undoRedoRestoresByteIdenticalState() {
	var editor = DocsEditor(document: DocsLite.seedDocument(), peerID: 7)
	let start = editor.document.snapshot().canonicalBytes()

	// a mixed script: insert, split, bold, delete, paste.
	editor.setCaret(DocPosition(block: editor.blockIDs[1], offset: 12))
	_ = editor.insert(" edited")
	_ = editor.insertNewline()
	editor.setCaret(DocPosition(block: editor.blockIDs[1], offset: 0))
	editor.extend(by: 6)
	_ = editor.toggle(.bold)
	editor.setCaret(DocPosition(block: editor.blockIDs[5], offset: 4))
	_ = editor.backspace()
	_ = editor.insert("X")
	let edited = editor.document.snapshot().canonicalBytes()
	#expect(edited != start)

	var undos = 0
	while editor.canUndo {
		_ = editor.undo()
		undos += 1
		if undos > 64 { break }
	}
	#expect(undos > 4)
	#expect(editor.document.snapshot().canonicalBytes() == start)

	var redos = 0
	while editor.canRedo {
		_ = editor.redo()
		redos += 1
		if redos > 64 { break }
	}
	#expect(redos == undos)
	#expect(editor.document.snapshot().canonicalBytes() == edited)
}

@Test func undoStepsAreBounded() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 5))
	for index in 0..<240 {
		_ = editor.insert(index % 10 == 0 ? " " : "a")
	}
	#expect(editor.undoDepth == 200)
}

// MARK: - paste

@Test func pasteIsNormalizedAndSanitized() {
	var editor = DocsEditor(document: DocsLine.empty(), peerID: 7)
	let messy = """
	<p style="color:red" onclick="steal()">Hello <b>bold</b> <i>it</i></p>\
	<script>alert(1)</script><p><a href="javascript:1">link</a></p>
	"""
	let paste = PasteNormalizer.normalize(html: messy)
	#expect(!paste.isEmpty)
	_ = editor.paste(paste)
	let text = editorText(editor.document).joined(separator: "\n")
	#expect(!text.contains("<"))
	#expect(!text.contains(">"))
	#expect(!text.contains("script"))
	#expect(text.contains("Hello bold it"))
	#expect(text.contains("link"))
	let runs = editor.document.snapshot().blocks.flatMap(\.runs)
	#expect(runs.contains { $0.marks & MarkSet.bold.rawValue != 0 })
}

@Test func pasteReplacesASelection() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	let block = editor.blockIDs[0]
	editor.select(DocPosition(block: block, offset: 0), DocPosition(block: block, offset: 5))
	_ = editor.paste(PasteNormalizer.normalize(text: "Bye"))
	#expect(editor.document.string(in: block).hasPrefix("Bye"))
	#expect(!editor.document.string(in: block).contains("Hello"))
}

// MARK: - layout

@Test func caretIsLinearInTheOffset() {
	let document = DocsLine.single("abcdefghij")
	let layout = DocLayout.compute(document, width: 800)
	let block = document.blockIDs[0]
	let first = layout.caret(at: DocPosition(block: block, offset: 0))
	let fifth = layout.caret(at: DocPosition(block: block, offset: 5))
	#expect(abs((fifth.x - first.x) - 5 * layout.advance) < 0.001)
	#expect(fifth.y == first.y)
}

@Test func wrappedLinesKeepTheCaretOnItsLine() {
	let long = String(repeating: "word ", count: 200)
	let document = DocsLine.single(long)
	let layout = DocLayout.compute(document, width: 320)
	#expect(layout.lines.count > 3)
	let block = document.blockIDs[0]
	let secondLine = layout.lines[1]
	let caret = layout.caret(at: DocPosition(block: block, offset: secondLine.start))
	#expect(caret.line == 1)
	#expect(abs(caret.x - layout.originX) < 0.001)
}

@Test func hitTestRoundTripsThroughTheLayout() {
	let document = DocsLine.single("the quick brown fox jumps over the lazy dog")
	let layout = DocLayout.compute(document, width: 640)
	let block = document.blockIDs[0]
	for offset in [0, 4, 9, 15, 30] {
		let caret = layout.caret(at: DocPosition(block: block, offset: offset))
		let hit = layout.position(atX: caret.x + 1, y: caret.y + caret.height / 2)
		#expect(hit.block == block)
		#expect(abs(hit.offset - offset) <= 1)
	}
}

@Test func selectionRectsCoverEveryLineOfARange() {
	let long = String(repeating: "abcdefghij ", count: 60)
	let document = DocsLine.single(long)
	let layout = DocLayout.compute(document, width: 300)
	let block = document.blockIDs[0]
	let range = DocRange(
		start: DocPosition(block: block, offset: 2),
		end: DocPosition(block: block, offset: 240)
	)
	let rects = layout.rects(for: range)
	#expect(rects.count >= 3)
	#expect(rects.allSatisfy { $0.width > 0 && $0.height > 0 })
}

// MARK: - two replicas

@Test func remoteStepsConvergeOnTheSameDigest() {
	var left = DocsEditor(document: DocsLite.seedDocument(), peerID: 7)
	var right = DocsEditor(document: DocsLite.seedDocument(), peerID: 9)
	#expect(left.document.snapshot().digest() == right.document.snapshot().digest())

	left.setCaret(DocPosition(block: left.blockIDs[1], offset: 3))
	let leftSteps = left.insert("one ")
	right.applyRemote(leftSteps)
	#expect(right.document.snapshot().digest() == left.document.snapshot().digest())

	right.setCaret(DocPosition(block: right.blockIDs[2], offset: 0))
	let rightSteps = right.insert("two ")
	left.applyRemote(rightSteps)
	#expect(left.document.snapshot().digest() == right.document.snapshot().digest())

	// an undo on one side replicates as ordinary steps.
	let undoSteps = left.undo()
	right.applyRemote(undoSteps)
	#expect(left.document.snapshot().digest() == right.document.snapshot().digest())
}

@Test func remoteStepsAdvanceTheLocalClock() {
	var left = DocsEditor(document: editorSample(), peerID: 7)
	var right = DocsEditor(document: editorSample(), peerID: 9)
	right.setCaret(DocPosition(block: right.blockIDs[0], offset: 0))
	let steps = right.insert("abc")
	let applied = left.applyRemote(steps)
	#expect(applied)
	left.setCaret(DocPosition(block: left.blockIDs[0], offset: 0))
	let mine = left.insert("Z")
	#expect(mine.count == 1)
	#expect(mine[0].stamp > steps[0].stamp)
}

// MARK: - wire

@Test func stepsEncodeAndDecodeThroughTheEditor() {
	var editor = DocsEditor(document: editorSample(), peerID: 7)
	editor.setCaret(DocPosition(block: editor.blockIDs[0], offset: 0))
	let steps = editor.insert("Hey ")
	#expect(!steps.isEmpty)
	for step in steps {
		let bytes = step.encoded
		guard let decoded = DocStep(decoding: bytes) else {
			Issue.record("a step the editor minted did not decode")
			continue
		}
		#expect(decoded == step)
	}
}

// MARK: - a tiny document builder

/// builders used by the layout tests: a one-block and an empty document.
enum DocsLine {

	static func empty() -> RichTextDocument {
		var document = RichTextDocument()
		var clock = editorClock(3)
		_ = document.insertBlock(kind: .paragraph, at: 0, clock: &clock)
		return document
	}

	static func single(_ text: String) -> RichTextDocument {
		var document = RichTextDocument()
		var clock = editorClock(3)
		_ = document.insertBlock(kind: .paragraph, at: 0, clock: &clock)
		if let block = document.blockIDs.first, !text.isEmpty {
			_ = document.insertText(text, into: block, at: 0, clock: &clock)
		}
		return document
	}
}
