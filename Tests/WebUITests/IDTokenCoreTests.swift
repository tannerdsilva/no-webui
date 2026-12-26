import Testing
import WebUI
import WebUIWire

// the 8-byte identity substrate `U01` lands: `IDToken`, `ElementID`, `TestHook`,
// the evolved `DOMTarget`/`AnchorScope`/`Identified` vocabulary and the fifteen
// `StyleDecl` factories. every claim here is a compile probe or an exact value:
// the sizes are the compile-time budget, and the mint is a wire contract.

/// a typed dom-id scope the way a page declares one.
@IDScope
private enum CardRegion {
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

/// read a dom target's id spelling through the protocol.
private func targetIDToken(_ target: some DOMTarget) -> String { target.idToken }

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

	@Test("a literal target keeps its readable slug and validates the id grammar")
	func literalDOMTarget() {
		// accepted: the readable id grammar, `[A-Za-z][A-Za-z0-9_:-]*`.
		let notes = LiteralDOMTarget("notes")
		#expect(notes?.slug == "notes")
		#expect(notes?.idToken == "notes", "the slug is the id it renders")
		#expect(notes.map { targetIDToken($0) } == "notes", "the protocol dispatches the readable spelling")
		#expect(notes?.token == MintedDOMTarget("notes").token, "the handle is the same mint; the spelling is what differs")
		#expect(notes?.token.domID != notes?.idToken, "the opaque handle stays opaque")
		#expect(notes == LiteralDOMTarget("notes"))
		#expect(notes != LiteralDOMTarget("footer"))
		#expect(LiteralDOMTarget("order_row:2-a")?.idToken == "order_row:2-a", "underscore, colon and dash are in the grammar")
		#expect(LiteralDOMTarget("A")?.idToken == "A")

		// rejected: `init?` is the validation door (the `ComponentID(domID:)`
		// idiom) — the empty string, a leading digit or punctuation, whitespace,
		// a quote, markup, and every non-ascii scalar answer nil, so no
		// `LiteralDOMTarget` can ever hold an id that needs escaping.
		for bad in ["", "1notes", "-notes", "_notes", ":notes", "no tes", "notes\"x", "<b>x</b>", "naïve", "notes.x", "notes#", "notes/1"] {
			#expect(LiteralDOMTarget(bad) == nil, "\(bad.debugDescription) is not a readable dom id")
		}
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

	// MARK: - the public IDToken doors

	@Test("the seed door folds utf8 plus a 0xff terminator like the minted target and a field id")
	func seedDoorFoldMatchesTheMint() {
		let seed = "body"
		#expect(IDToken(seed: seed).domID == MintedDOMTarget(seed).token.domID)
		#expect(IDToken(seed: seed).hash == MintedDOMTarget(seed).token.hash)
		#expect(IDToken(seed: seed).domID == FieldID(seed).token.domID)
		#expect(IDToken(seed: seed).hash == FieldID(seed).token.hash)
		#expect(IDToken(seed: "a").hash != IDToken(seed: "b").hash)

		var expected = StyleHash()
		for byte in seed.utf8 { expected.combine(byte) }
		expected.combine(0xff as UInt8)
		#expect(IDToken(seed: seed).hash == expected.state)

		// without the terminator the fold would be a different word: two seeds
		// could concatenate into a third seed's byte stream.
		var unterminated = StyleHash()
		for byte in seed.utf8 { unterminated.combine(byte) }
		#expect(IDToken(seed: seed).hash != unterminated.state)
	}

	@Test("the dom id decoder accepts exactly the minted ten-byte spelling")
	func domIDDecoderShape() {
		let token = CardRegion.card.token
		let decoded = IDToken(domID: token.domID)
		#expect(decoded != nil)
		#expect(decoded?.domID == token.domID)
		#expect(decoded?.hash == token.domIdentity)

		// a 41-bit token round-trips through its spelling with the same hash.
		let low = IDToken(rawHash: 0x0000_01ab_cdef_1234)
		#expect(IDToken(domID: low.domID)?.hash == low.hash)
		#expect(IDToken(domID: low.domID)?.domID == low.domID)

		// the boundary: 2^41 - 1 is minted, 2^41 is not.
		#expect(IDToken(domID: "i-00000000")?.hash == 0)
		#expect(IDToken(domID: "i-s27to3cv")?.hash == 0x0000_01ff_ffff_ffff)
		#expect(IDToken(domID: "i-s27to3cw") == nil)
		#expect(IDToken(domID: "i-zzzzzzzz") == nil)

		// wrong length.
		#expect(IDToken(domID: "") == nil)
		#expect(IDToken(domID: "i-") == nil)
		#expect(IDToken(domID: "i-0000000") == nil)
		#expect(IDToken(domID: "i-000000000") == nil)
		#expect(IDToken(domID: "0000000000") == nil)

		// wrong prefix.
		#expect(IDToken(domID: "x-00000000") == nil)
		#expect(IDToken(domID: "I-00000000") == nil)
		#expect(IDToken(domID: "i_00000000") == nil)

		// non-base36 characters, including uppercase digits and punctuation.
		#expect(IDToken(domID: "i-0000000!") == nil)
		#expect(IDToken(domID: "i-0000 000") == nil)
		#expect(IDToken(domID: "i-0000000A") == nil)
		#expect(IDToken(domID: "i-+0000000") == nil)
	}

	@Test("the dom identity masks the hash to the 41 bits the spelling carries")
	func domIdentityMasksToFortyOneBits() {
		#expect(IDToken(rawHash: 0).domIdentity == 0)
		#expect(IDToken(rawHash: 0x0000_01ff_ffff_ffff).domIdentity == 0x0000_01ff_ffff_ffff)
		#expect(IDToken(rawHash: 0x0000_0200_0000_0000).domIdentity == 0)
		#expect(IDToken(rawHash: UInt64.max).domIdentity == 0x0000_01ff_ffff_ffff)
		#expect(IDToken(rawHash: 0xabcd_ef01_2345_6789).domIdentity == 0x0000_0101_2345_6789)
	}

	@Test("the root token is the offset basis and is not a zero salt")
	func rootTokenIsOffsetBasis() {
		#expect(IDToken.root == IDToken(rawHash: StyleHash.offsetBasis))
		#expect(IDToken.root.hash == StyleHash.offsetBasis)
		#expect(IDToken.root.child(0) != IDToken.root)
	}

	@Test("the child words, slot and label doors are stable and separate equal salts")
	func childDoorsStableAndSeparate() {
		let root = IDToken(rawHash: 0x1234_5678_9abc_def0)
		let other = IDToken(rawHash: 0x1234_5678_9abc_def1)

		let word = root.child(UInt64(7))
		#expect(word == root.child(UInt64(7)))
		#expect(word != root.child(UInt64(8)))
		#expect(word != other.child(UInt64(7)))
		#expect(word == root.child(7), "a positive slot folds the same word as its UInt64 salt")

		let slot = root.child(Int(7))
		#expect(slot == root.child(Int(7)))
		#expect(slot != root.child(Int(8)))
		#expect(slot != other.child(Int(7)))

		let label = root.child("region")
		#expect(label == root.child("region"))
		#expect(label != root.child("header"))
		#expect(label != other.child("region"))
		#expect(label != word, "a label folds a byte stream, not a word")

		var expected = StyleHash(seed: root.hash)
		for byte in "region".utf8 { expected.combine(byte) }
		expected.combine(0xff as UInt8)
		#expect(label.hash == expected.state)
	}

	// MARK: - ComponentID and RegionID public doors

	@Test("ComponentID's public doors agree on one token and render its dom id")
	func componentIDPublicDoors() {
		let raw = IDToken(rawHash: 0x1234_5678_9abc_def0)
		#expect(ComponentID(raw).token == raw)
		#expect(ComponentID(raw).value == raw.domID)

		let seeded = ComponentID(seed: "hero")
		#expect(seeded.token == IDToken(seed: "hero"))
		#expect(seeded.value == IDToken(seed: "hero").domID)
		#expect(seeded == ComponentID(MintedDOMTarget("hero")))
		#expect(ComponentID(CardRegion.card).value == CardRegion.card.token.domID)
		#expect(ComponentID(CardRegion.card).token == CardRegion.card.token)

		#expect(ComponentID(domID: seeded.value) == seeded)
		#expect(ComponentID(domID: seeded.value)?.token.domID == seeded.value)
		#expect(ComponentID(domID: "i-00000000")?.token.hash == 0)
		#expect(ComponentID(domID: "hero") == nil)
		#expect(ComponentID(domID: "c0") == nil)
		#expect(ComponentID(domID: "i-s27to3cw") == nil)
		#expect(ComponentID(domID: "i-zzzzzzzz") == nil)

		let mirror = Mirror(reflecting: seeded)
		#expect(mirror.children.count == 1, "ComponentID stores one token, got \(mirror.children.count) children")
		#expect(mirror.children.compactMap(\.label) == ["token"])
	}

	@Test("ComponentID equality and hashing read the 41-bit dom identity")
	func componentIDEqualityUsesDomIdentity() {
		let low = IDToken(rawHash: 0x0000_0123_4567_89ab)
		let high = IDToken(rawHash: low.hash | 0x0000_0200_0000_0000)
		#expect(low != high)
		#expect(low.domIdentity == high.domIdentity)

		let lowComponent = ComponentID(low)
		let highComponent = ComponentID(high)
		#expect(lowComponent == highComponent)
		var first = Hasher()
		lowComponent.hash(into: &first)
		var second = Hasher()
		highComponent.hash(into: &second)
		#expect(first.finalize() == second.finalize(), "ComponentID hashing used more than domIdentity")
		#expect(Set([lowComponent, highComponent]).count == 1)

		#expect(ComponentID(seed: "left") != ComponentID(seed: "right"))
	}

	@Test("RegionID's public doors agree on one token and render its dom id")
	func regionIDPublicDoors() {
		let raw = IDToken(rawHash: 0x1234_5678_9abc_def0)
		#expect(RegionID(raw).token == raw)
		#expect(RegionID(raw).rawValue == raw.domID)

		let seeded = RegionID(seed: "body")
		#expect(seeded.token == IDToken(seed: "body"))
		#expect(seeded.rawValue == IDToken(seed: "body").domID)
		#expect(seeded == RegionID(MintedDOMTarget("body")))
		#expect(RegionID(CardRegion.panel).rawValue == CardRegion.panel.token.domID)
		#expect(RegionID(CardRegion.panel).token == CardRegion.panel.token)

		#expect(RegionID(domID: seeded.rawValue) == seeded)
		#expect(RegionID(domID: seeded.rawValue)?.token.domID == seeded.rawValue)
		#expect(RegionID(domID: "i-00000000")?.token.hash == 0)
		#expect(RegionID(domID: "body") == nil)
		#expect(RegionID(domID: "c0") == nil)
		#expect(RegionID(domID: "i-s27to3cw") == nil)
		#expect(RegionID(domID: "i-zzzzzzzz") == nil)

		let mirror = Mirror(reflecting: seeded)
		#expect(mirror.children.count == 1, "RegionID stores one token, got \(mirror.children.count) children")
		#expect(mirror.children.compactMap(\.label) == ["token"])
	}

	@Test("RegionID equality and hashing read the 41-bit dom identity")
	func regionIDEqualityUsesDomIdentity() {
		let low = IDToken(rawHash: 0x0000_0123_4567_89ab)
		let high = IDToken(rawHash: low.hash | 0x0000_0200_0000_0000)
		#expect(low != high)
		#expect(low.domIdentity == high.domIdentity)

		let lowRegion = RegionID(low)
		let highRegion = RegionID(high)
		#expect(lowRegion == highRegion)
		var first = Hasher()
		lowRegion.hash(into: &first)
		var second = Hasher()
		highRegion.hash(into: &second)
		#expect(first.finalize() == second.finalize(), "RegionID hashing used more than domIdentity")
		#expect(Set([lowRegion, highRegion]).count == 1)

		#expect(RegionID(seed: "left") != RegionID(seed: "right"))
	}

	@Test("the retired string-literal and storage doors are gone")
	func retiredIdentityDoorsAreAbsent() {
		#expect(!(ComponentID.self is any ExpressibleByStringLiteral.Type))
		#expect(!(RegionID.self is any ExpressibleByStringLiteral.Type))
		// the surviving seeded door renders the minted spelling, never the seed.
		#expect(ComponentID(seed: "ctrl-1").value != "ctrl-1")
		#expect(RegionID(seed: "body").rawValue != "body")
		#expect(ComponentID(seed: "ctrl-1").value == IDToken(seed: "ctrl-1").domID)
		#expect(RegionID(seed: "body").rawValue == IDToken(seed: "body").domID)
	}

	// MARK: - StyleDecl factories

	@Test("the fifteen new factories emit their declarations")
	func styleDeclFactories() {
		#expect(StyleDecl.background(.backgroundRaised).property == "background")
		#expect(StyleDecl.background(.backgroundRaised).value == "var(--color-bg-raised)")
		#expect(StyleDecl.backgroundColor(.primary).property == "background-color")
		#expect(StyleDecl.gap(2).property == "gap")
		#expect(StyleDecl.gap(2).value == "var(--space-2)")
		#expect(StyleDecl.padding(vertical: 2, horizontal: 4).value == "var(--space-2) var(--space-4)")
		#expect(StyleDecl.flexDirection(.column).property == "flex-direction")
		#expect(StyleDecl.flexDirection(.columnReverse).value == "column-reverse")
		#expect(StyleDecl.flexWrap(.wrapReverse).property == "flex-wrap")
		#expect(StyleDecl.flexWrap(.wrap).value == "wrap")
		#expect(StyleDecl.borderBottom(.hairline, color: .border).value == "var(--border-width) solid var(--color-border)")
		#expect(StyleDecl.borderTop(.thick, color: .borderStrong).value == "var(--border-width-2) solid var(--color-border-strong)")
		#expect(StyleDecl.borderInlineStart(.px(2), color: .primary).value == "2px solid var(--color-primary-500)")
		#expect(StyleDecl.marginInlineEnd(2).value == "var(--space-2)")
		#expect(StyleDecl.marginInlineStart(3).property == "margin-inline-start")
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

	// MARK: - Select.noRestore

	@Test("Select(noRestore: true) emits data-no-restore between name and class")
	func selectInitNoRestoreOrder() {
		let html = Select(
			id: "status",
			name: "n",
			options: [SelectOption(value: "a", label: "A")],
			class: "c",
			noRestore: true
		).markup.html
		#expect(
			html == "<select id=\"status\" name=\"n\" data-no-restore class=\"c\"><option value=\"a\">A</option></select>",
			"got: \(html)"
		)
	}

	@Test("Select.noRestore() produces the same bytes as the init flag")
	func selectNoRestoreMethodMatchesInit() {
		let options = [SelectOption(value: "a", label: "A")]
		let viaMethod = Select(id: "status", name: "n", options: options, class: "c").noRestore()
		let viaInit = Select(id: "status", name: "n", options: options, class: "c", noRestore: true)
		#expect(type(of: viaMethod) == Select.self)
		#expect(viaMethod.markup.html == viaInit.markup.html, "the two doors disagree: \(viaMethod.markup.html) vs \(viaInit.markup.html)")
		#expect(viaMethod.markup.html.contains(" data-no-restore "), "the marker is missing: \(viaMethod.markup.html)")
	}

	@Test("a default Select and noRestore(false) emit no data-no-restore")
	func selectNoRestoreDefaultAndFalse() {
		let options = [SelectOption(value: "a", label: "A")]
		let plain = Select(options: options).markup.html
		#expect(plain == "<select><option value=\"a\">A</option></select>", "got: \(plain)")
		#expect(!plain.contains("data-no-restore"))
		let guarded = Select(id: "status", name: "n", options: options, class: "c").noRestore(false).markup.html
		let reference = Select(id: "status", name: "n", options: options, class: "c").markup.html
		#expect(guarded == reference, "noRestore(false) changed the bytes: \(guarded) vs \(reference)")
		#expect(!guarded.contains("data-no-restore"))
	}

	@Test("Select's dom-target and element-id inits forward noRestore")
	func selectTypedIDInitsForwardNoRestore() {
		let options = [SelectOption(value: "a", label: "A")]
		let local = ElementID()
		let byTarget = Select(id: CardRegion.card, options: options, noRestore: true).markup.html
		let byLocal = Select(id: local, options: options, noRestore: true).markup.html
		#expect(
			byTarget == "<select id=\"\(CardRegion.card.idToken)\" data-no-restore><option value=\"a\">A</option></select>",
			"got: \(byTarget)"
		)
		#expect(
			byLocal == "<select id=\"\(local.domID)\" data-no-restore><option value=\"a\">A</option></select>",
			"got: \(byLocal)"
		)
	}

	@Test("Select's onChange binding id is seeded from the declared id")
	func selectChangeBindingIDIsSeeded() {
		let html = Select(
			id: "status",
			name: "n",
			options: [SelectOption(value: "a", label: "A")],
			class: "c",
			noRestore: true,
			onChange: { _ in }
		).markup.html
		#expect(
			html == "<select id=\"status\" name=\"n\" data-no-restore class=\"c\" data-component-id=\"\(ComponentID(seed: "status").value)\" data-event=\"change\"><option value=\"a\">A</option></select>",
			"got: \(html)"
		)
	}
}
