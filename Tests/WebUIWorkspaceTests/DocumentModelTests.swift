import Testing
import WebUISync
import WebUIWire
import WebUIWorkspaces

// D15's gate: the document model, its binary steps, the paste normalizer and
// the anchor positions.
//
// the suite has four parts:
//
//   schema      blocks, text, marks, order — the plain behaviour
//   wire        step encoding, decoding, truncation, header layout
//   paste       word/docs-shaped html: stripping, whitespace, nesting caps,
//               determinism
//   anchors     resolution, gravity, deleted atoms and blocks, 1,000-edit
//               comment survival
//   fuzz        10,000 seeded trials over paste + concurrent steps + anchors
//
// the fuzz is the gate: every trial normalizes a random messy html paste twice
// (determinism), builds a three-peer document from it, runs concurrent steps
// through partitions, duplicates and shuffles, and checks that every peer and
// a fresh any-order replay agree — then that the anchors placed before the
// edits still name the same characters.

// MARK: - deterministic rng

/// splitmix64 — integer-only, so a seed produces the same trial everywhere.
struct DocRNG {

	var state: UInt64

	init(seed: UInt64) {
		state = seed
	}

	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return z ^ (z >> 31)
	}

	mutating func int(_ bound: Int) -> Int {
		guard bound > 0 else { return 0 }
		return Int(next() % UInt64(bound))
	}

	mutating func chance(_ numerator: Int, outOf denominator: Int) -> Bool {
		int(denominator) < numerator
	}

	mutating func pick<T>(_ values: [T]) -> T {
		values[int(values.count)]
	}
}

// MARK: - helpers

private let docEpoch: UInt64 = 1_700_000_000

private func docClock(_ peer: UInt32, _ counter: UInt32 = 0) -> HLC {
	HLC(epochSeconds: docEpoch, counter: counter, peerID: peer)
}

@discardableResult
private func docInsertBlock(
	_ document: inout RichTextDocument,
	_ kind: BlockKind,
	at index: Int,
	clock: inout HLC
) -> BlockID {
	guard let step = document.insertBlock(kind: kind, at: index, clock: &clock),
		case .insertBlock(let payload) = step.kind
	else {
		Issue.record("block insert returned no step")
		return BlockID(.zero)
	}
	return payload.id
}

@discardableResult
private func docInsertText(
	_ document: inout RichTextDocument,
	_ text: String,
	into block: BlockID,
	at offset: Int,
	marks: MarkSet = [],
	clock: inout HLC
) -> DocStep {
	guard let step = document.insertText(text, into: block, at: offset, marks: marks, clock: &clock) else {
		Issue.record("text insert returned no step")
		return DocStep(stamp: .zero, kind: .delete(.init(block: block, target: .text)))
	}
	return step
}

// MARK: - schema

/// the plan's gate names this suite: `swift test --filter DocumentModelTests`.
@Suite struct DocumentModelTests {

	@Test func blocksKeepStableIDsAndOrder() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let first = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		let second = docInsertBlock(&document, .heading2, at: 1, clock: &clock)
		let third = docInsertBlock(&document, .listItem, at: 1, clock: &clock)

		#expect(document.blockIDs == [first, third, second])
		#expect(document.blockCount == 3)
		#expect(document.meta(of: second).kind == .heading2)
		#expect(document.meta(of: second).kind.headingLevel == 2)
		#expect(document.meta(of: third).kind == .listItem)
	}

	@Test func textInsertsAtOffsets() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "hello", into: block, at: 0, clock: &clock)
		#expect(document.string(in: block) == "hello")

		docInsertText(&document, " world", into: block, at: 5, clock: &clock)
		#expect(document.string(in: block) == "hello world")

		docInsertText(&document, ">", into: block, at: 0, clock: &clock)
		#expect(document.string(in: block) == ">hello world")

		docInsertText(&document, "!", into: block, at: document.atomIDs(in: block).count, clock: &clock)
		#expect(document.string(in: block) == ">hello world!")
	}

	@Test func appendAfterDeleteFindsTheTombstoneSuccessor() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "abc", into: block, at: 0, clock: &clock)
		document.deleteText(in: block, range: 2..<3, clock: &clock)
		#expect(document.string(in: block) == "ab")
		// the last live atom has a tombstoned right child; the insert must
		// still place after it rather than fail
		docInsertText(&document, "d", into: block, at: 2, clock: &clock)
		#expect(document.string(in: block) == "abd")
	}

	@Test func marksArePerCharacterRegisters() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "abcdef", into: block, at: 0, clock: &clock)
		document.format(DocRange(start: DocPosition(block: block, offset: 1), end: DocPosition(block: block, offset: 4)),
			mark: .bold, value: true, clock: &clock)

		let ids = document.atomIDs(in: block)
		#expect(document.markSet(of: ids[0]).rawValue == 0)
		#expect(document.markSet(of: ids[1]).contains(.bold))
		#expect(document.markSet(of: ids[2]).contains(.bold))
		#expect(document.markSet(of: ids[3]).contains(.bold))
		#expect(!document.markSet(of: ids[4]).contains(.bold))

		document.format(DocRange(start: DocPosition(block: block, offset: 2), end: DocPosition(block: block, offset: 3)),
			mark: .italic, value: true, clock: &clock)
		#expect(document.markSet(of: ids[2]) == [.bold, .italic])
		#expect(document.markSet(of: ids[1]) == [.bold])

		document.format(DocRange(start: DocPosition(block: block, offset: 1), end: DocPosition(block: block, offset: 3)),
			mark: .bold, value: false, clock: &clock)
		#expect(document.markSet(of: ids[1]).rawValue == 0)
		#expect(document.markSet(of: ids[2]) == [.italic])
		#expect(document.markSet(of: ids[3]) == [.bold])
	}

	@Test func insertedAtomsCarryTheMarksTheyWereTypedWith() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "ab", into: block, at: 0, marks: [.bold], clock: &clock)
		for atom in document.atomIDs(in: block) {
			#expect(document.markSet(of: atom) == [.bold])
		}
	}

	@Test func blockMoveRewritesOneKey() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let a = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		let b = docInsertBlock(&document, .paragraph, at: 1, clock: &clock)
		let c = docInsertBlock(&document, .paragraph, at: 2, clock: &clock)
		#expect(document.blockIDs == [a, b, c])

		document.moveBlock(c, to: 0, clock: &clock)
		#expect(document.blockIDs == [c, a, b])

		document.moveBlock(c, to: 2, clock: &clock)
		#expect(document.blockIDs == [a, b, c])

		document.moveBlock(a, to: 2, clock: &clock)
		#expect(document.blockIDs == [b, c, a])
	}

	@Test func blockDeleteHidesItAndKeepsItsText() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let a = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		let b = docInsertBlock(&document, .paragraph, at: 1, clock: &clock)
		docInsertText(&document, "keep", into: a, at: 0, clock: &clock)
		document.deleteBlock(a, clock: &clock)
		#expect(document.blockIDs == [b])
		#expect(document.characterCount == 0)
		// authoring refuses an invisible block, but a concrete step still
		// applies: that is the path an undo takes when it restores text
		let atoms = document.atomIDs(in: a)
		let step = DocStep(stamp: docClock(1, 500), kind: .insertText(.init(
			block: a,
			atoms: [TextAtom(id: docClock(1, 500), parent: atoms.last, side: .right, character: "x")]
		)))
		let changed = document.apply(step)
		#expect(changed)
		#expect(document.blockIDs == [b])
		#expect(document.string(in: a) == "keepx")
	}

	@Test func stepsAreIdempotent() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		let step = docInsertText(&document, "abc", into: block, at: 0, clock: &clock)
		let before = document.snapshot()
		#expect(document.apply(step) == false)
		#expect(document.snapshot() == before)
	}

	@Test func textFirstDeliveryStillConverges() {
		var authored = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&authored, .paragraph, at: 0, clock: &clock)
		let text = docInsertText(&authored, "out of order", into: block, at: 0, clock: &clock)

		var early = RichTextDocument()
		early.apply(text)
		#expect(early.blockCount == 0)
		// the block insert arrives later and the characters are already there
		let blockStep = DocStep(stamp: block.raw, kind: .insertBlock(.init(
			id: block,
			meta: BlockMeta(kind: .paragraph),
			key: FractionalKey(bytes: [128])
		)))
		early.apply(blockStep)
		#expect(early.blockCount == 1)
		#expect(early.string(in: block) == "out of order")
	}

	@Test func snapshotCoalescesRuns() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "aa", into: block, at: 0, clock: &clock)
		docInsertText(&document, "bb", into: block, at: 2, marks: [.bold], clock: &clock)
		let snapshot = document.snapshot()
		#expect(snapshot.blocks.count == 1)
		#expect(snapshot.blocks[0].runs.count == 2)
		#expect(snapshot.blocks[0].runs[0].text == "aa")
		#expect(snapshot.blocks[0].runs[1].text == "bb")
		#expect(snapshot.blocks[0].runs[1].marks == MarkSet.bold.rawValue)
	}
}

// MARK: - wire

@Suite struct DocumentStepWireTests {

	private func sampleSteps() -> [DocStep] {
		var document = RichTextDocument()
		var clock = docClock(7)
		let block = docInsertBlock(&document, .heading3, at: 0, clock: &clock)
		let text = docInsertText(&document, "héllo", into: block, at: 0, marks: [.italic], clock: &clock)
		var steps: [DocStep] = []
		steps.append(DocStep(stamp: docClock(7, 100), kind: .insertBlock(.init(
			id: block,
			meta: BlockMeta(kind: .heading3, indent: 2),
			key: FractionalKey(bytes: [1, 128, 7])
		))))
		steps.append(text)
		steps.append(DocStep(stamp: docClock(7, 101), kind: .delete(.init(
			block: block,
			target: .text,
			atoms: document.atomIDs(in: block).prefix(2).map { $0 }
		))))
		steps.append(DocStep(stamp: docClock(7, 104), kind: .delete(.init(
			block: block,
			target: .blockAndText,
			atoms: document.atomIDs(in: block)
		))))
		steps.append(DocStep(stamp: docClock(7, 102), kind: .format(.init(
			block: block,
			mark: .strike,
			value: true,
			atoms: document.atomIDs(in: block)
		))))
		steps.append(DocStep(stamp: docClock(7, 103), kind: .move(.init(
			block: block,
			key: FractionalKey(bytes: [200])
		))))
		return steps
	}

	@Test func everyStepRoundTripsByteForByte() {
		for step in sampleSteps() {
			let bytes = step.encoded
			guard let decoded = DocStep(decoding: bytes) else {
				Issue.record("decode failed for \(step.kind)")
				continue
			}
			#expect(decoded == step)
			#expect(decoded.encoded == bytes)
		}
	}

	@Test func headerIsTwentyFourBytesAndPinsTheStamp() {
		let step = sampleSteps()[1]
		let bytes = step.encoded
		#expect(bytes[0] == DocStep.version)
		#expect(bytes[1] == 2) // insertText
		#expect(bytes[2] == 1) // subkind: text
		#expect(bytes[3] == 0)
		#expect(Array(bytes[4..<20]) == step.stamp.encoded)
		let declared = (UInt32(bytes[20]) << 24) | (UInt32(bytes[21]) << 16) | (UInt32(bytes[22]) << 8) | UInt32(bytes[23])
		#expect(Int(declared) == bytes.count - DocStep.headerByteCount)
	}

	@Test func aCompactStepIsCompact() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		let step = docInsertText(&document, "hello", into: block, at: 0, marks: [.bold], clock: &clock)
		// 24-byte header + 16-byte block id + 1-byte count + 5 atoms: the
		// first is 16 id + 1 flags + 1 length + 5 text + 1 marks, and each
		// continuation adds the same 20 because its parent is a back-reference
		#expect(step.encoded.count == 24 + 16 + 1 + 5 * 20)
		let single = docInsertText(&document, "x", into: block, at: 5, clock: &clock)
		// a lone atom names its parent explicitly: 16 more bytes
		#expect(single.encoded.count == 24 + 16 + 1 + 36)
	}

	@Test func truncationNeverDecodes() {
		for step in sampleSteps() {
			let bytes = step.encoded
			for length in 0..<bytes.count {
				#expect(DocStep(decoding: Array(bytes.prefix(length))) == nil, "prefix \(length) decoded")
			}
		}
	}

	@Test func hostileBytesNeverDecode() {
		var rng = DocRNG(seed: 0xBAD_5EED)
		for _ in 0..<2_000 {
			let length = rng.int(96)
			var bytes: [UInt8] = []
			for _ in 0..<length { bytes.append(UInt8(rng.int(256))) }
			// a valid version makes the fuzz reach the payload parsers
			if length > 0 { bytes[0] = DocStep.version }
			if let step = DocStep(decoding: bytes) {
				// anything that decodes must re-encode to a decodable step
				#expect(DocStep(decoding: step.encoded) == step)
			}
		}
	}

	@Test func transactionRoundTrips() {
		let steps = sampleSteps()
		let transaction = DocTransaction(steps: steps)
		let bytes = transaction.encoded
		#expect(DocTransaction(decoding: bytes) == transaction)
		#expect(DocTransaction(decoding: Array(bytes.prefix(bytes.count - 1))) == nil)
	}

	@Test func invertedStepsAreDerivableForInsertAndFormat() {
		for step in sampleSteps() {
			let inverse = step.inverted(at: docClock(9, 500))
			switch step.kind {
			case .insertBlock(let insert):
				guard case .delete(let delete)? = inverse?.kind else {
					Issue.record("insertBlock did not invert to a delete")
					continue
				}
				#expect(delete.block == insert.id)
				#expect(delete.target == .block)
			case .insertText(let insert):
				guard case .delete(let delete)? = inverse?.kind else {
					Issue.record("insertText did not invert to a delete")
					continue
				}
				#expect(delete.atoms == insert.atoms.map { $0.id })
			case .format(let format):
				guard case .format(let flipped)? = inverse?.kind else {
					Issue.record("format did not invert")
					continue
				}
				#expect(flipped.value == !format.value)
				#expect(flipped.atoms == format.atoms)
			case .delete, .move:
				#expect(inverse == nil)
			}
		}
	}
}

// MARK: - paste

@Suite struct PasteNormalizerTests {

	@Test func wordStylePasteKeepsStructureAndDropsNoise() {
		let html = """
		<!--StartFragment-->
		<p class=MsoNormal style='margin:0in'><o:p>&nbsp;</o:p>Intro <b>bold</b> and <i>italic</i></p>
		<h2 style='mso-outline-level:2'>Heading</h2>
		<ul><li><span style='font-family:Calibri'>first</span></li><li>second</li></ul>
		<p><span style='mso-spacerun:yes'>  </span>tail</p>
		<!--EndFragment-->
		"""
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 5)
		#expect(paste.blocks[0].kind == .paragraph)
		#expect(paste.blocks[0].text == "Intro bold and italic")
		#expect(paste.blocks[0].runs.contains(PasteRun(text: "bold", marks: [.bold])))
		#expect(paste.blocks[0].runs.contains(PasteRun(text: "italic", marks: [.italic])))
		#expect(paste.blocks[1].kind == .heading2)
		#expect(paste.blocks[2].kind == .listItem)
		#expect(paste.blocks[2].text == "first")
		#expect(paste.blocks[2].indent == 0)
		#expect(paste.blocks[3].kind == .listItem)
		#expect(paste.blocks[3].text == "second")
		#expect(paste.blocks[4].text == "tail")
	}

	@Test func scriptsStylesAndHandlersAreGone() {
		let html = """
		<html><head><title>no</title><style>p{color:red}</style></head>
		<body onload="steal()">
		<script>alert('x')</script>
		<p onclick="steal()" style="color:red">safe</p>
		<iframe src="https://evil"></iframe>
		<svg><text>vector</text></svg>
		<object data="x"></object>
		</body></html>
		"""
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 1)
		#expect(paste.blocks[0].text == "safe")
		let text = paste.text
		for needle in ["alert", "steal", "vector", "color", "no"] {
			#expect(!text.contains(needle), "paste leaked \(needle)")
		}
	}

	@Test func whitespaceCollapsesAndEntitiesDecode() {
		let html = "<p>a &amp; b&nbsp;&nbsp; c&mdash;d</p><p>&lt;tag&gt; &#65;&#x42;</p>"
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 2)
		#expect(paste.blocks[0].text == "a & b c—d")
		#expect(paste.blocks[1].text == "<tag> AB")
	}

	@Test func preformattedKeepsWhitespaceAndNewlines() {
		let html = "<pre>line one\n  indented</pre>"
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 1)
		#expect(paste.blocks[0].kind == .code)
		#expect(paste.blocks[0].text == "line one\n  indented")
	}

	@Test func brSplitsLinesWithinABlock() {
		let paste = PasteNormalizer.normalize(html: "<p>one<br>two</p>")
		#expect(paste.blocks.count == 1)
		#expect(paste.blocks[0].text == "one\ntwo")
	}

	@Test func nestedListsCapTheirIndent() {
		var html = "<ul>"
		for _ in 0..<8 { html += "<ul><li>deep" }
		for _ in 0..<8 { html += "</li></ul>" }
		html += "</ul>"
		let paste = PasteNormalizer.normalize(html: html)
		#expect(!paste.blocks.isEmpty)
		for block in paste.blocks {
			#expect(block.kind == .listItem)
			#expect(block.indent <= BlockMeta.indentLimit)
		}
		#expect(paste.blocks.last?.indent == BlockMeta.indentLimit)
	}

	@Test func deepNestingIsFlattenedWithoutCrashing() {
		var html = ""
		for _ in 0..<5_000 { html += "<div><span><b>" }
		html += "deep"
		for _ in 0..<5_000 { html += "</b></span></div>" }
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 1)
		#expect(paste.blocks[0].text == "deep")
		#expect(paste.blocks[0].runs.first?.marks == [.bold])
	}

	@Test func malformedMarkupDegradesToText() {
		let paste = PasteNormalizer.normalize(html: "<p>a < b</p><p>unclosed <b>bold")
		#expect(paste.blocks.count == 2)
		#expect(paste.blocks[0].text == "a < b")
		#expect(paste.blocks[1].text == "unclosed bold")
	}

	@Test func tableRowsBecomeParagraphs() {
		let html = "<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>"
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 2)
		#expect(paste.blocks[0].text == "a | b")
		#expect(paste.blocks[1].text == "c | d")
	}

	@Test func plainTextSplitsOnLines() {
		let paste = PasteNormalizer.normalize(text: "one\n\ntwo   three\nfour")
		#expect(paste.blocks.count == 3)
		#expect(paste.blocks[0].text == "one")
		#expect(paste.blocks[1].text == "two three")
		#expect(paste.blocks[2].text == "four")
		#expect(PasteNormalizer.normalize(text: "   ").isEmpty)
	}

	@Test func pasteIsBounded() {
		let html = "<p>" + String(repeating: "a", count: PasteNormalizer.maxCharacters + 1_000) + "</p>"
		let paste = PasteNormalizer.normalize(html: html)
		#expect(paste.blocks.count == 1)
		#expect(paste.blocks[0].text.count <= PasteNormalizer.maxCharacters)

		var many = ""
		for _ in 0..<(PasteNormalizer.maxBlocks + 50) { many += "<p>x</p>" }
		let bounded = PasteNormalizer.normalize(html: many)
		#expect(bounded.blocks.count == PasteNormalizer.maxBlocks)
	}

	@Test func sameInputSameResult() {
		var rng = DocRNG(seed: 0xD15_0000_0000_0001)
		for trial in 0..<500 {
			let html = docRandomHTML(&rng)
			let first = PasteNormalizer.normalize(html: html)
			let second = PasteNormalizer.normalize(html: html)
			#expect(first == second, "trial \(trial) not deterministic")
		}
	}

	@Test func pasteInsertsIntoADocument() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "start ", into: block, at: 0, clock: &clock)

		let paste = PasteNormalizer.normalize(html: "<p>mid <b>bold</b></p><p>next</p>")
		let steps = document.insertPaste(paste, at: DocPosition(block: block, offset: 6), clock: &clock)
		#expect(steps.count > 0)

		let ids = document.blockIDs
		#expect(ids.count == 2)
		#expect(document.string(in: block) == "start mid bold")
		#expect(document.string(in: ids[1]) == "next")
	}
}

// MARK: - anchors

@Suite struct DocumentAnchorTests {

	private func sampleDocument() -> (RichTextDocument, BlockID, HLC) {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, "abcdef", into: block, at: 0, clock: &clock)
		return (document, block, clock)
	}

	@Test func anchorsRoundTripEveryOffset() {
		var (document, block, clock) = sampleDocument()
		docInsertText(&document, "XY", into: block, at: 3, clock: &clock)
		let count = document.atomIDs(in: block).count
		for offset in 0...count {
			for gravity in [AnchorPos.Gravity.left, .right] {
				guard let anchor = document.anchor(at: DocPosition(block: block, offset: offset), gravity: gravity) else {
					Issue.record("no anchor at \(offset)")
					continue
				}
				guard let target = document.resolve(anchor).position else {
					Issue.record("anchor at \(offset) orphaned")
					continue
				}
				#expect(target == DocPosition(block: block, offset: offset), "offset \(offset) \(gravity)")
			}
		}
	}

	@Test func anchorFollowsTheCharacterAcrossInsertsBeforeIt() {
		var (document, block, clock) = sampleDocument()
		let anchor = document.anchor(at: DocPosition(block: block, offset: 4), gravity: .right)!
		let atom = anchor.atom
		#expect(document.resolve(anchor).position == DocPosition(block: block, offset: 4))

		docInsertText(&document, "12", into: block, at: 1, clock: &clock)
		let resolved = document.resolve(anchor).position
		#expect(resolved == DocPosition(block: block, offset: 6))
		#expect(document.position(of: atom!, in: block) == resolved)
	}

	@Test func gravityDecidesWhichSideTypedTextLandsOn() {
		var (document, block, clock) = sampleDocument()
		let gap = 3
		let left = document.anchor(at: DocPosition(block: block, offset: gap), gravity: .left)!
		let right = document.anchor(at: DocPosition(block: block, offset: gap), gravity: .right)!
		#expect(left.atom == document.atomIDs(in: block)[gap - 1])
		#expect(right.atom == document.atomIDs(in: block)[gap])

		docInsertText(&document, "Z", into: block, at: gap, clock: &clock)
		// .left sticks to the character before the gap: the typed Z is after it
		#expect(document.resolve(left).position == DocPosition(block: block, offset: 3))
		// .right sticks to the character after the gap: the typed Z is before it
		#expect(document.resolve(right).position == DocPosition(block: block, offset: 4))
		#expect(document.string(in: block) == "abcZdef")
	}

	@Test func deletingTheAnchorAtomDegradesButKeepsTheGap() {
		var (document, block, clock) = sampleDocument()
		let anchor = document.anchor(at: DocPosition(block: block, offset: 3), gravity: .left)!
		// delete the named character (index 2, "c")
		document.deleteText(in: block, range: 2..<3, clock: &clock)
		let target = document.resolve(anchor)
		#expect(target.isDegraded)
		#expect(target.position == DocPosition(block: block, offset: 2))
		#expect(document.string(in: block) == "abdef")

		// the anchor still sticks to the deleted character's left side: text
		// typed before the tombstone stays before the anchor
		docInsertText(&document, "Q", into: block, at: 2, clock: &clock)
		#expect(document.string(in: block) == "abQdef")
		#expect(document.resolve(anchor).position == DocPosition(block: block, offset: 3))
	}

	@Test func deletingTheBlockOrphansTheAnchor() {
		var (document, block, _) = sampleDocument()
		let anchor = document.anchor(at: DocPosition(block: block, offset: 2), gravity: .left)!
		var clock = docClock(1, 100)
		document.deleteBlock(block, clock: &clock)
		guard case .orphaned(let orphaned) = document.resolve(anchor) else {
			Issue.record("a deleted block did not orphan the anchor")
			return
		}
		#expect(orphaned == block)
		#expect(document.resolve(anchor).position == nil)
	}

	@Test func anchorsRoundTripTheirWireBytes() {
		let (document, block, _) = sampleDocument()
		for offset in [0, 3, 6] {
			for gravity in [AnchorPos.Gravity.left, .right] {
				let anchor = document.anchor(at: DocPosition(block: block, offset: offset), gravity: gravity)!
				let bytes = anchor.encoded
				#expect(AnchorPos(decoding: bytes) == anchor)
				#expect(AnchorPos(decoding: Array(bytes.dropLast())) == nil)
				#expect(bytes.count == (anchor.atom == nil ? 17 : 33))
			}
		}
		let range = AnchoredRange(
			start: document.anchor(at: DocPosition(block: block, offset: 1), gravity: .right)!,
			end: document.anchor(at: DocPosition(block: block, offset: 4), gravity: .left)!
		)
		#expect(AnchoredRange(decoding: range.encoded) == range)
		#expect(AnchoredRange(decoding: Array(range.encoded.dropLast())) == nil)
	}

	@Test func blockBoundaryAnchorsResolve() {
		let (document, block, _) = sampleDocument()
		#expect(document.resolve(.start(of: block)).position == DocPosition(block: block, offset: 0))
		#expect(document.resolve(.end(of: block)).position == DocPosition(block: block, offset: 6))

		var empty = RichTextDocument()
		var clock = docClock(2)
		let block2 = docInsertBlock(&empty, .paragraph, at: 0, clock: &clock)
		#expect(empty.resolve(.start(of: block2)).position == DocPosition(block: block2, offset: 0))
		#expect(empty.resolve(.end(of: block2)).position == DocPosition(block: block2, offset: 0))
	}

	@Test func selectionResolvesAndOrders() {
		var (document, block, clock) = sampleDocument()
		let second = docInsertBlock(&document, .paragraph, at: 1, clock: &clock)
		docInsertText(&document, "xyz", into: second, at: 0, clock: &clock)

		let start = document.anchor(at: DocPosition(block: block, offset: 2), gravity: .right)!
		let end = document.anchor(at: DocPosition(block: second, offset: 1), gravity: .left)!
		let selection = DocSelection(anchor: end, focus: start)
		let resolved = document.resolve(selection)
		let range = resolved.range(in: document)
		#expect(range?.start == DocPosition(block: block, offset: 2))
		#expect(range?.end == DocPosition(block: second, offset: 1))
	}

	@Test func commentSurvivesAThousandEdits() {
		var document = RichTextDocument()
		var clock = docClock(1)
		let block = docInsertBlock(&document, .paragraph, at: 0, clock: &clock)
		docInsertText(&document, String(repeating: "abcdefghij", count: 20), into: block, at: 0, clock: &clock)

		let commentStart = document.anchor(at: DocPosition(block: block, offset: 40), gravity: .right)!
		let commentEnd = document.anchor(at: DocPosition(block: block, offset: 60), gravity: .left)!
		let startAtom = commentStart.atom!
		let endAtom = commentEnd.atom!
		let range = AnchoredRange(start: commentStart, end: commentEnd)
		let thread = CommentThread(id: HLC(epochSeconds: docEpoch, counter: 1, peerID: 9), comments: [
			Comment(
				id: HLC(epochSeconds: docEpoch, counter: 1, peerID: 9),
				thread: HLC(epochSeconds: docEpoch, counter: 1, peerID: 9),
				range: range,
				author: 9,
				body: "check this",
				stamp: docClock(9, 1)
			)
		])

		var rng = DocRNG(seed: 0xC0FFEE_0000_0001)
		var edits = 0
		for _ in 0..<1_000 {
			let ids = document.atomIDs(in: block)
			guard !ids.isEmpty else { break }
			switch rng.int(4) {
			case 0:
				let offset = rng.int(ids.count + 1)
				docInsertText(&document, String(rng.pick(Array("abcdefgh"))), into: block, at: offset, clock: &clock)
			case 1:
				let offset = rng.int(ids.count)
				let length = 1 + rng.int(min(3, ids.count - offset))
				document.deleteText(in: block, range: offset..<(offset + length), clock: &clock)
			case 2:
				let lower = rng.int(ids.count)
				let upper = min(ids.count, lower + 1 + rng.int(4))
				document.format(
					DocRange(start: DocPosition(block: block, offset: lower), end: DocPosition(block: block, offset: upper)),
					mark: rng.pick([Mark.bold, .italic, .code]),
					value: rng.chance(1, outOf: 2),
					clock: &clock
				)
			default:
				let offset = rng.int(ids.count + 1)
				docInsertText(&document, "xy", into: block, at: offset, marks: [.bold], clock: &clock)
			}
			edits += 1
		}
		#expect(edits == 1_000)

		let resolved = document.resolve(range)
		let live = Set(document.atomIDs(in: block))
		if live.contains(startAtom) {
			let position = document.position(of: startAtom, in: block)!
			#expect(resolved.start.position == position)
		}
		if live.contains(endAtom) {
			let position = document.position(of: endAtom, in: block)!
			#expect(resolved.end.position == DocPosition(block: block, offset: position.offset + 1))
		}
		if let start = resolved.start.position, let end = resolved.end.position {
			#expect(start.offset <= end.offset, "the comment range inverted")
		}
		#expect(thread.isResolved == false)
		let comments = thread.resolve(in: document)
		#expect(comments.count == 1)
		#expect(comments[0].status != .detached)
	}
}

// MARK: - random html

/// a small messy-html generator: the shapes word and docs emit, plus the
/// malformed bits a clipboard can carry.
func docRandomHTML(_ rng: inout DocRNG) -> String {
	let words = ["alpha", "beta", "gamma", "delta", "x", "&amp;", "&lt;", "é", "  ", "&#65;"]
	var html = ""
	let parts = 1 + rng.int(6)
	for _ in 0..<parts {
		switch rng.int(14) {
		case 0:
			html += "<p>" + rng.pick(words) + " " + rng.pick(words) + "</p>"
		case 1:
			html += "<h\(1 + rng.int(6))>" + rng.pick(words) + "</h\(1 + rng.int(6))>"
		case 2:
			html += "<ul><li>" + rng.pick(words) + "</li><li>" + rng.pick(words) + "</li></ul>"
		case 3:
			html += "<p><b>" + rng.pick(words) + "</b><i>" + rng.pick(words) + "</i></p>"
		case 4:
			html += "<div><span style='mso-x:1'>" + rng.pick(words) + "</span></div>"
		case 5:
			html += "<script>alert('" + rng.pick(words) + "')</script><p>after</p>"
		case 6:
			html += "<!-- c --><p class=MsoNormal>" + rng.pick(words) + "</p>"
		case 7:
			html += "<table><tr><td>" + rng.pick(words) + "</td><td>" + rng.pick(words) + "</td></tr></table>"
		case 8:
			html += "<blockquote><p>" + rng.pick(words) + "</p></blockquote>"
		case 9:
			html += "<pre>" + rng.pick(words) + "\n  " + rng.pick(words) + "</pre>"
		case 10:
			html += "<p>" + rng.pick(words) + "<br>" + rng.pick(words) + "</p>"
		case 11:
			var nested = "<div>"
			for _ in 0..<(1 + rng.int(40)) { nested += "<b><span>" }
			nested += rng.pick(words)
			for _ in 0..<(1 + rng.int(40)) { nested += "</span></b>" }
			html += nested + "</div>"
		case 12:
			html += "<svg><text>" + rng.pick(words) + "</text></svg><p>" + rng.pick(words) + "</p>"
		default:
			html += rng.pick(words)
		}
	}
	return html
}

// MARK: - the fuzz gate

/// one trial, returning nil on success or a failure description naming the
/// seed. three peers, a partition, duplicates, and a final any-order replay.
func docRunTrial(seed: UInt64) -> String? {
	var rng = DocRNG(seed: seed)

	// 1. paste determinism: the same bytes normalize to the same value, twice
	let html = docRandomHTML(&rng)
	let paste = PasteNormalizer.normalize(html: html)
	if paste != PasteNormalizer.normalize(html: html) {
		return "seed \(seed): paste normalization is not deterministic"
	}

	// 2. a base document authored by peer 0, replayed into every peer
	var document = RichTextDocument()
	var clock = docClock(0)
	var base: [DocStep] = []
	if paste.isEmpty {
		guard let blockStep = document.insertBlock(kind: .paragraph, at: 0, clock: &clock),
			case .insertBlock(let inserted) = blockStep.kind
		else {
			return "seed \(seed): could not insert the base block"
		}
		guard let text = document.insertText("seed", into: inserted.id, at: 0, clock: &clock) else {
			return "seed \(seed): could not insert base text"
		}
		base = [blockStep, text]
	} else {
		base = document.insertPaste(paste, at: DocPosition(block: BlockID(.zero), offset: 0), clock: &clock)
		if base.isEmpty {
			return "seed \(seed): paste produced no steps"
		}
	}
	if document.blockCount == 0 {
		return "seed \(seed): base document has no blocks"
	}

	// 3. anchors placed before the concurrent phase
	var probes: [DocAnchorProbe] = []
	let anchorCount = 1 + rng.int(4)
	for _ in 0..<anchorCount {
		let blocks = document.blockIDs
		let block = blocks[rng.int(blocks.count)]
		let count = document.atomIDs(in: block).count
		let offset = count == 0 ? 0 : rng.int(count + 1)
		let gravity: AnchorPos.Gravity = rng.chance(1, outOf: 2) ? .left : .right
		guard let anchor = document.anchor(at: DocPosition(block: block, offset: offset), gravity: gravity) else {
			return "seed \(seed): could not place an anchor"
		}
		probes.append(DocAnchorProbe(anchor: anchor, block: block, blockIndex: blocks.firstIndex(of: block) ?? 0, offset: offset))
	}

	var peers: [RichTextDocument] = [document, document, document]
	// counters are separated per peer, so a concurrent edit is never mistaken
	// for a stale one and every peer's local clock is causally plausible
	var clocks = [clock, docClock(1, 10_000), docClock(2, 20_000)]
	var log: [DocStep] = []
	var inboxes: [[DocStep]] = [[], [], []]
	var held: [[DocStep]] = [[], [], []]

	// 4. the concurrent phase: each peer edits its own replica and its steps
	//    are delivered through a partition, with duplicates
	let rounds = 6 + rng.int(6)
	for _ in 0..<rounds {
		let peerIndex = rng.int(3)
		let produced = docRandomStep(&peers[peerIndex], clock: &clocks[peerIndex], rng: &rng)
		for step in produced {
			log.append(step)
			for target in 0..<3 {
				let choice = rng.int(10)
				if choice < 2 {
					held[target].append(step)
				} else if choice < 4 {
					inboxes[target].append(step)
					inboxes[target].append(step)
				} else {
					inboxes[target].append(step)
				}
			}
			// the author observes its own stamp
			clocks[peerIndex] = clocks[peerIndex].merged(with: step.stamp)
		}
	}

	// 5. heal: deliver the held steps shuffled together with the inboxes, and
	//    merge each remote stamp into the receiver's clock
	for target in 0..<3 {
		var deliveries = inboxes[target] + held[target]
		for index in stride(from: deliveries.count - 1, through: 1, by: -1) {
			deliveries.swapAt(index, rng.int(index + 1))
		}
		for step in deliveries {
			peers[target].apply(step)
			clocks[target] = clocks[target].merged(with: step.stamp)
		}
	}

	// 6. convergence: every peer holds the same observable state
	let reference = peers[0].snapshot()
	for peer in 1..<3 {
		if peers[peer].snapshot() != reference {
			return "seed \(seed): peer \(peer) diverged\n  got  \(peers[peer].snapshot())\n  want \(reference)"
		}
		if peers[peer].stateVector != peers[0].stateVector {
			return "seed \(seed): peer \(peer) state vector differs"
		}
	}

	// 7. any-order replay from empty: a fresh replica reaches the same state
	//    when it receives the base steps and the log in a different order
	var fresh = RichTextDocument()
	var replay = base + log
	for index in stride(from: replay.count - 1, through: 1, by: -1) {
		replay.swapAt(index, rng.int(index + 1))
	}
	for step in replay { fresh.apply(step) }
	if fresh.snapshot() != reference {
		return "seed \(seed): any-order replay diverged\n  got  \(fresh.snapshot())\n  want \(reference)"
	}

	// 8. anchors: every peer resolves every probe identically, the block still
	//    places it when the block survived, and the range never inverts
	for probe in probes {
		let resolved = peers[0].resolve(probe.anchor)
		for peer in 1..<3 {
			if peers[peer].resolve(probe.anchor) != resolved {
				return "seed \(seed): anchor resolved differently on peer \(peer)"
			}
		}
		if fresh.resolve(probe.anchor) != resolved {
			return "seed \(seed): anchor resolved differently on the any-order replay"
		}
		if peers[0].contains(probe.block) {
			guard let position = resolved.position else {
				return "seed \(seed): anchor orphaned although its block \(probe.block) is live"
			}
			if let atom = probe.anchor.atom {
				if let liveOffset = peers[0].position(of: atom, in: probe.block)?.offset {
					if resolved.isDegraded {
						return "seed \(seed): a live character's anchor resolved degraded"
					}
					// exact: the offset is the atom's live position, or one past
					// it for a left-gravity (end) anchor
					let expected = probe.anchor.gravity == .left ? liveOffset + 1 : liveOffset
					if position.offset != expected {
						return "seed \(seed): live anchor resolved to \(position.offset), want \(expected)"
					}
				} else if !resolved.isDegraded {
					return "seed \(seed): an anchor on a deleted character resolved exact"
				}
			}
		}
		_ = probe.blockIndex
	}

	// 9. idempotence: replaying every step changes nothing
	var replayLog = log
	for index in stride(from: replayLog.count - 1, through: 1, by: -1) {
		replayLog.swapAt(index, rng.int(index + 1))
	}
	let before = peers[0].snapshot()
	for step in replayLog { peers[0].apply(step) }
	if peers[0].snapshot() != before {
		return "seed \(seed): duplicate delivery changed the document"
	}

	return nil
}

/// the anchor probes a trial keeps across its edits.
struct DocAnchorProbe {
	let anchor: AnchorPos
	let block: BlockID
	let blockIndex: Int
	let offset: Int
}

/// one peer's next edit: authoring against its own replica, returning the steps
/// to broadcast (already applied locally).
func docRandomStep(_ document: inout RichTextDocument, clock: inout HLC, rng: inout DocRNG) -> [DocStep] {
	let blocks = document.blockIDs
	guard !blocks.isEmpty else {
		guard let step = document.insertBlock(kind: .paragraph, at: 0, clock: &clock) else { return [] }
		return [step]
	}
	let block = blocks[rng.int(blocks.count)]
	let count = document.atomIDs(in: block).count

	switch rng.int(100) {
	case 0..<34:
		let offset = rng.int(count + 1)
		let text = rng.pick(["a", "bc", "def", " ", "é", "&", "xyz"])
		let markSet: MarkSet = rng.chance(1, outOf: 3) ? MarkSet(rng.pick([Mark.bold, .italic, .code])) : []
		let marks = markSet
		guard let step = document.insertText(text, into: block, at: offset, marks: marks, clock: &clock) else { return [] }
		return [step]

	case 34..<54:
		guard count > 0 else { return [] }
		let offset = rng.int(count)
		let length = 1 + rng.int(min(4, count - offset))
		guard let step = document.deleteText(in: block, range: offset..<(offset + length), clock: &clock) else { return [] }
		return [step]

	case 54..<70:
		guard count > 0 else { return [] }
		let lower = rng.int(count)
		let upper = min(count, lower + 1 + rng.int(5))
		return document.format(
			DocRange(start: DocPosition(block: block, offset: lower), end: DocPosition(block: block, offset: upper)),
			mark: rng.pick([Mark.bold, .italic, .underline, .strike, .code, .highlight]),
			value: rng.chance(1, outOf: 2),
			clock: &clock
		)

	case 70..<84:
		let index = rng.int(blocks.count + 1)
		let kind = rng.pick([BlockKind.paragraph, .heading1, .listItem, .quote, .code])
		guard let step = document.insertBlock(kind: kind, indent: UInt8(rng.int(4)), at: index, clock: &clock) else { return [] }
		return [step]

	case 84..<92:
		guard blocks.count > 1 else { return [] }
		let moved = blocks[rng.int(blocks.count)]
		guard let step = document.moveBlock(moved, to: rng.int(blocks.count), clock: &clock) else { return [] }
		return [step]

	case 92..<96:
		guard blocks.count > 1 else { return [] }
		let victim = blocks[rng.int(blocks.count)]
		guard let step = document.deleteBlock(victim, clock: &clock) else { return [] }
		return [step]

	default:
		let html = docRandomHTML(&rng)
		let paste = PasteNormalizer.normalize(html: html)
		guard !paste.isEmpty else { return [] }
		return document.insertPaste(
			paste,
			at: DocPosition(block: block, offset: rng.int(count + 1)),
			clock: &clock
		)
	}
}

@Suite struct DocumentFuzzTests {

	/// the slice's gate: 10,000 seeded trials over paste, concurrent steps and
	/// anchors. the executed count is printed so the gate's arithmetic is
	/// visible in the log.
	@Test func tenThousandTrials() {
		let trialCount = 10_000
		let baseSeed: UInt64 = 0xD15_5EED_0000_0001
		var executed = 0
		var failures = 0
		for trial in 0..<trialCount {
			let seed = baseSeed &+ UInt64(trial) &* 0x9E37_79B9_7F4A_7C15
			executed += 1
			if let failure = docRunTrial(seed: seed) {
				failures += 1
				Issue.record("trial \(trial): \(failure)")
				if failures >= 3 { break }
			}
		}
		print("DocumentFuzzTests: executed \(executed) of \(trialCount) trials, 3 peers each, base seed \(baseSeed)")
		#expect(executed == trialCount)
		#expect(failures == 0)
	}
}
