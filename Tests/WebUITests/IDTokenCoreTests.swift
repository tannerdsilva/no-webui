import Testing
import WebUI
import WebUIWire

// the 8-byte identity substrate `U01` lands: `IDToken`, `ElementID`, `TestHook`,
// the evolved `DOMTarget`/`AnchorScope`/`Identified` vocabulary and the fifteen
// `StyleDecl` factories. every claim here is a compile probe or an exact value:
// the sizes are the compile-time budget, and the mint is a wire contract.

/// a raw-value dom target the way a page declares one.
private enum CardRegion: String, DOMTarget {
	case card
	case panel
}

/// a raw-value test hook: the raw value is the `data-testid` a gate addresses.
private enum SmokeFixtureHook: String, TestHook {
	case counterValue = "counter-value"
	case increment = "btn-inc"
}

/// `Identified` conformance is one word because both requirements default.
private struct BareIdentified: View, Identified {
	func render(into buffer: inout HTMLBuffer) { buffer.append("bare") }
}

/// read a slug through the protocol, so the conformance is what compiles.
private func anchorSlug(_ scope: some AnchorScope) -> String { scope.fragmentSlug }

/// read a hook through the protocol, so the conformance is what compiles.
private func hookTestID(_ hook: some TestHook) -> String { hook.testID }

@Suite("IDToken core")
struct IDTokenCoreTests {

	// MARK: - layout

	@Test("an id token is one 64-bit word")
	func idTokenSize() {
		#expect(MemoryLayout<IDToken>.size == 8)
		#expect(MemoryLayout<IDToken>.stride == 8)
	}

	@Test("an element id is one 64-bit word")
	func elementIDSize() {
		#expect(MemoryLayout<ElementID>.size == 8)
		#expect(MemoryLayout<ElementID>.stride == 8)
	}

	// MARK: - the spelling

	@Test("the dom id spelling is i- plus eight base36 digits")
	func domIDShape() {
		let token = CardRegion.card.token
		#expect(token.domID == CardRegion.card.idToken)
		#expect(token.domID == token.domID)
		#expect(token.domID.hasPrefix("i-"))
		#expect(token.domID.count == 10)
		let suffix = String(token.domID.dropFirst(2))
		let alphabet = "0123456789abcdefghijklmnopqrstuvwxyz"
		#expect(suffix.count == 8)
		#expect(suffix.allSatisfy { alphabet.contains($0) })
	}

	@Test("a zero token spells eight zero digits")
	func zeroTokenShape() {
		#expect(IDToken(rawHash: 0).domID == "i-00000000")
	}

	@Test("the mint is deterministic and pinned")
	func mintPinned() {
		#expect(MintedDOMTarget("hero").idToken == "i-3u9q06ya")
		#expect(MintedDOMTarget("hero").token == MintedDOMTarget("hero").token)
		#expect(MintedDOMTarget("hero").idToken != MintedDOMTarget("footer").idToken)
		#expect(CardRegion.card.idToken == CardRegion.card.token.domID)
		#expect(CardRegion.card.idToken != CardRegion.panel.idToken)
	}

	// MARK: - derivation

	@Test("the seed initializer folds eight little-endian bytes")
	func seedFoldsLittleEndian() {
		var bytes = StyleHash()
		for byte: UInt8 in [0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01] {
			bytes.combine(byte)
		}
		#expect(StyleHash(seed: 0x0102_0304_0506_0708).state == bytes.state)
	}

	@Test("ten thousand derived children are ten thousand distinct tokens")
	func childCollisions() {
		let root = IDToken(rawHash: 0x1234_5678_9abc_def0)
		var tokens = Set<IDToken>()
		tokens.reserveCapacity(10_000)
		for slot in 0..<10_000 {
			tokens.insert(root.child(slot))
		}
		#expect(tokens.count == 10_000, "\(10_000 - tokens.count) derived-token collisions")
	}

	@Test("child derivation is deterministic and separates parents, slots and labels")
	func childDerivation() {
		let root = IDToken(rawHash: 0xfeed_face_cafe_beef)
		let other = IDToken(rawHash: 0xfeed_face_cafe_bef0)
		#expect(root.child(7) == root.child(7))
		#expect(root.child(7) != root.child(8))
		#expect(root.child(7) != other.child(7))
		#expect(root.child("region") == root.child("region"))
		#expect(root.child("header") != root.child("footer"))
		#expect(root.child("7") != root.child(7), "a label does not fold like a slot")
	}

	// MARK: - ElementID

	@Test("element ids separate two call sites and repeat for one site")
	func elementIDReuseSeparation() {
		let first = ElementID()
		let second = ElementID()
		#expect(first != second, "two declarations are two ids")
		#expect(first == first)

		let explicit = ElementID(file: "Fixture.swift", line: 10, column: 5)
		let same = ElementID(file: "Fixture.swift", line: 10, column: 5)
		let otherLine = ElementID(file: "Fixture.swift", line: 11, column: 5)
		let otherColumn = ElementID(file: "Fixture.swift", line: 10, column: 6)
		#expect(explicit == same)
		#expect(explicit != otherLine)
		#expect(explicit != otherColumn)
		#expect(explicit.domID == explicit.token.domID)
		#expect(explicit.domID.hasPrefix("i-"))
	}

	// MARK: - DOMTarget and AnchorScope

	@Test("an anchor keeps a readable slug and still mints a token")
	func anchorScope() {
		let anchor = AnchorTarget("typography")
		#expect(anchorSlug(anchor) == "typography")
		#expect(anchor.fragmentSlug == "typography")
		#expect(anchor.idToken == "typography")
		#expect(anchor.token.domID.hasPrefix("i-"))
		#expect(anchor.token != MintedDOMTarget("typography").token, "the anchor salt separates the domains")
		#expect(anchor == AnchorTarget("typography"))
		#expect(anchor != AnchorTarget("footer"))
	}

	// MARK: - Identified and TestHook

	@Test("identified keeps its defaulted token promise")
	func identifiedDefaults() {
		let view = BareIdentified()
		#expect(view.stableID == nil)
		#expect(view.stableToken == nil)
		#expect(view.markup.html == "bare")
	}

	@Test("a string raw-value enum is its own test hook")
	func testHookRawValue() {
		#expect(SmokeFixtureHook.counterValue.testID == "counter-value")
		#expect(hookTestID(SmokeFixtureHook.increment) == "btn-inc")
		#expect(SmokeFixtureHook.counterValue == SmokeFixtureHook.counterValue)
		#expect(SmokeFixtureHook.counterValue != SmokeFixtureHook.increment)
	}

	// MARK: - the byte writers

	@Test("the byte writer emits exactly the dom id")
	func writeBytesMatchesDomID() {
		let token = MintedDOMTarget("hero").token
		var bytes: [UInt8] = []
		token.writeBytes(into: &bytes)
		#expect(bytes.count == 10)
		#expect(bytes == Array(token.domID.utf8))
	}

	@Test("the buffer writer appends through a reused scratch buffer")
	func appendIDBytes() {
		let token = MintedDOMTarget("hero").token
		var buffer = HTMLBuffer()
		var scratch: [UInt8] = []
		token.appendIDBytes(to: &buffer, scratch: &scratch)
		token.appendIDBytes(to: &buffer, scratch: &scratch)
		#expect(buffer.finish() == token.domID + token.domID)
		#expect(scratch.count == 10, "the scratch buffer is reused, not grown per call")
	}

	// MARK: - StyleDecl factories

	@Test("the fifteen new factories emit their declarations")
	func styleDeclFactories() {
		#expect(StyleDecl.background(.backgroundRaised).property == "background")
		#expect(StyleDecl.background(.backgroundRaised).value == "var(--color-bg-raised)")
		#expect(StyleDecl.backgroundColor(.primary).property == "background-color")
		#expect(StyleDecl.gap(.two).property == "gap")
		#expect(StyleDecl.gap(.two).value == "var(--space-2)")
		#expect(StyleDecl.padding(vertical: .two, horizontal: .four).value == "var(--space-2) var(--space-4)")
		#expect(StyleDecl.flexDirection(.column).property == "flex-direction")
		#expect(StyleDecl.flexDirection(.columnReverse).value == "column-reverse")
		#expect(StyleDecl.flexWrap(.wrapReverse).property == "flex-wrap")
		#expect(StyleDecl.flexWrap(.wrap).value == "wrap")
		#expect(StyleDecl.borderBottom(.hairline, color: .border).value == "var(--border-width) solid var(--color-border)")
		#expect(StyleDecl.borderTop(.thick, color: .borderStrong).value == "var(--border-width-2) solid var(--color-border-strong)")
		#expect(StyleDecl.borderInlineStart(.px(2), color: .primary).value == "2px solid var(--color-primary-500)")
		#expect(StyleDecl.marginInlineEnd(.two).value == "var(--space-2)")
		#expect(StyleDecl.marginInlineStart(.three).property == "margin-inline-start")
		#expect(StyleDecl.cursor(.crosshair).value == "crosshair")
		#expect(StyleDecl.cursor(.notAllowed).value == "not-allowed")
		#expect(StyleDecl.touchAction(.none).value == "none")
		#expect(StyleDecl.touchAction(.panX).value == "pan-x")
		#expect(StyleDecl.outline(.none).value == "none")
		#expect(StyleDecl.outline(.solid(.hairline, .border)).value == "var(--border-width) solid var(--color-border)")
		#expect(StyleDecl.lineHeight(1.5).value == "1.5")
		#expect(StyleDecl.lineHeight(2.0).value == "2")
		#expect(StyleDecl.whiteSpace(.preWrap).value == "pre-wrap")
	}
}
