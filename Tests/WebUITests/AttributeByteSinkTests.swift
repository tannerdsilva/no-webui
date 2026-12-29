import Testing
import WebUIWire

// the B07 slice's contract: the buffer's `StaticString` and escaped-byte
// writers, and the two attribute doors that write straight into it.
//
// every claim is an exact byte string. the string door (`render()` /
// `serializedAttribute`) and the byte door (`writeAttribute(into:)`) are
// compared byte for byte over every aria case, every aria role and every
// attribute conformer, so a conformance that drifts from its string spelling
// fails here rather than in a served page.
//
// the conformer list below is the census the slice was written against: every
// `AttributeRepresentable` in `BehaviorPrimitives.swift` and
// `AnchorPlacement.swift`, plus a test-local conformance that overrides
// nothing, which is what pins the protocol's default door.

// MARK: - doors

/// read an attribute value through the byte door.
private func attributeBytes(_ value: any HTMLAttributeWritable) -> [UInt8] {
	var bytes: [UInt8] = []
	value.writeAttribute(into: &bytes)
	return bytes
}

/// the byte door as text.
private func attributeText(_ value: any HTMLAttributeWritable) -> String {
	String(decoding: attributeBytes(value), as: UTF8.self)
}

/// the string door as bytes.
private func serializedBytes(_ value: any AttributeRepresentable) -> [UInt8] {
	Array(value.serializedAttribute.utf8)
}

/// a payload carrying all five bytes `htmlEscape` rewrites, in one string.
private let hostile = "a\"b<c>&d'e"

/// the five bytes `htmlEscape` rewrites, and nothing else.
private let escapable = "&\"<>'"

/// a value with nothing to rewrite, multi-byte scalars included.
private let plain = "padding card__body flex-start café ✓"

/// a conformance that overrides nothing: the protocol default is what writes it,
/// which is the shape a downstream behavior gets for free.
private struct PlainAttribute: AttributeRepresentable {
	static let name = "data-plain"
	static let clientFeature: ClientFeatures = .core

	let value: String
}

// MARK: - the census

/// every `Aria` case, carrying `payload` wherever the case holds caller text.
///
/// the list is exhaustive by hand because `Aria` is not `CaseIterable` — an
/// associated value is a payload, not a case index. the compiler still catches a
/// new case here: `Aria`'s byte door switches over `self` with no `default`.
private func everyAriaCase(payload: String, payloadDouble: Double) -> [Aria] {
	[
		.label(payload),
		.labelledby(payload),
		.describedby(payload),
		.hidden(.yes), .hidden(.no),
		.busy(.yes), .busy(.no),
		.modal(.yes), .modal(.no),
		.checked(.yes), .checked(.no), .checked(.mixed),
		.pressed(.yes), .pressed(.no), .pressed(.mixed),
		.expanded(.yes), .expanded(.no),
		.selected(.yes), .selected(.no),
		.current(.page), .current(.step), .current(.location), .current(.date),
		.current(.time), .current(.yes),
		.live(.off), .live(.polite), .live(.assertive),
		.sort(.none), .sort(.ascending), .sort(.descending), .sort(.other),
		.hasPopup(.menu), .hasPopup(.listbox), .hasPopup(.tree), .hasPopup(.grid),
		.hasPopup(.dialog), .hasPopup(.yes),
		.orientation(.horizontal), .orientation(.vertical),
		.disabled(true), .disabled(false),
		.invalid(true), .invalid(false),
		.controls(payload),
		.labelledbyToken(IDToken(rawHash: 0)),
		.labelledbyScoped(ElementID()),
		.describedbyToken(IDToken(rawHash: 1)),
		.describedbyScoped(ElementID()),
		.controlsToken(IDToken(rawHash: 2)),
		.controlsScoped(ElementID()),
		.level(0), .level(-3), .level(1_000_000), .level(.min), .level(.max),
		.valuemin(.min), .valuemax(.max), .valuenow(-7),
		.rowindex(1), .rowindex(.max), .colindex(2),
		.valuenowDouble(payloadDouble),
	]
}

/// every attribute conformer the slice migrated, in three shapes: a hostile
/// payload, an empty payload where the type has one, and the values that change
/// a branch (`SubmitOnEnter`'s legacy mode, `FilterList`'s two forms, the
/// numeric extremes).
private let everyBehaviorAttribute: [(String, any AttributeRepresentable)] = [
	// MARK: the primitive register
	("ScrollFollow", ScrollFollow(mode: .bottom)),
	("ScrollFollow off", ScrollFollow(mode: .off)),
	("ScrollKey", ScrollKey(key: hostile)),
	("ScrollKey empty", ScrollKey(key: "")),
	("ScrollTo", ScrollTo(id: hostile)),
	("ScrollTo empty", ScrollTo(id: "")),
	("DraftIdentity", DraftIdentity(key: hostile)),
	("DraftIdentity empty", DraftIdentity(key: "")),
	("DraftSeed", DraftSeed(text: hostile)),
	("DraftSeed empty", DraftSeed(text: "")),
	("FocusReturn", FocusReturn(id: hostile)),
	("FocusReturn empty", FocusReturn(id: "")),
	("FocusInto", FocusInto(id: hostile)),
	("FocusInto empty", FocusInto(id: "")),
	("FocusOnAppear", FocusOnAppear()),
	("DismissStack", DismissStack(layer: hostile)),
	("DismissStack bare", DismissStack()),
	("DrawerToggle", DrawerToggle(drawerID: hostile)),
	("DrawerToggle empty", DrawerToggle(drawerID: "")),
	("Reorder", Reorder(inputID: hostile)),
	("Reorder empty", Reorder(inputID: "")),
	("Clipboard", Clipboard(text: hostile)),
	("Clipboard bare", Clipboard()),
	("ClipboardRich", ClipboardRich(payload: hostile, mime: "text/html")),
	("ClipboardRich markdown", ClipboardRich(payload: hostile, mime: "text/markdown")),
	("ClipboardRich other mime", ClipboardRich(payload: hostile, mime: "application/json")),
	("ClipboardRich empty payload", ClipboardRich(payload: "", mime: "text/html")),
	("TableEnhance sort", TableEnhance(mode: .sort)),
	("TableEnhance filter", TableEnhance(mode: .filter)),
	("TableEnhance both", TableEnhance(mode: .sortAndFilter)),
	("SkipTarget", SkipTarget(id: hostile)),
	("SkipTarget empty", SkipTarget(id: "")),
	("TickingLabel", TickingLabel(epochMilliseconds: 1_577_880_000_000)),
	("TickingLabel zero", TickingLabel(epochMilliseconds: 0)),
	("TickingLabel max", TickingLabel(epochMilliseconds: .max)),
	("ElapsedClock", ElapsedClock(startedMilliseconds: 1_577_880_000_000)),
	("ElapsedClock zero", ElapsedClock(startedMilliseconds: 0)),
	("ElapsedClock max", ElapsedClock(startedMilliseconds: .max)),
	("Disclosure", Disclosure()),
	("InlineEdit", InlineEdit()),
	("Roving", Roving()),
	("Scrollspy", Scrollspy()),
	("ThemeChoice light", ThemeChoice(mode: .light)),
	("ThemeChoice dark", ThemeChoice(mode: .dark)),
	("ThemeChoice system", ThemeChoice(mode: .system)),
	("Autogrow", Autogrow()),
	("SubmitOnEnter legacy", SubmitOnEnter()),
	("SubmitOnEnter plain", SubmitOnEnter(mode: .plain)),
	("SubmitOnEnter meta", SubmitOnEnter(mode: .meta)),
	("ClearOnSubmit", ClearOnSubmit()),
	("NoRestore", NoRestore()),
	("NumberClamp", NumberClamp(min: 1, max: 10)),
	("NumberClamp inverted", NumberClamp(min: 10, max: 1)),
	("NumberClamp extremes", NumberClamp(min: .min, max: .max)),
	("FilterList contained", FilterList()),
	("FilterList source", FilterList(source: hostile)),
	("FilterList source empty", FilterList(source: "")),
	("FilterList gated", FilterList(source: hostile, token: "/")),
	("FilterList gated empty source", FilterList(source: "", token: "/")),
	("FilterInsert", FilterInsert(target: hostile)),
	("FilterInsert empty", FilterInsert(target: "")),
	("FilterTemplate", FilterTemplate(text: hostile)),
	("FilterTemplate empty", FilterTemplate(text: "")),
	("FilterClear", FilterClear()),
	("UploadDestination attachments", UploadDestination.attachments),
	("UploadDestination folder", UploadDestination.folder(path: hostile)),
	("UploadDestination normalized", UploadDestination.folder(path: "a/../b//c/./d")),
	("UploadDestination empty", UploadDestination.folder(path: "..")),
	("UploadNameTemplate", UploadNameTemplate(template: "{name}-{seq}.{ext}")),
	("UploadNameTemplate hostile", UploadNameTemplate(template: hostile)),
	("ReadingKeys", ReadingKeys()),
	("SelectionQuote", SelectionQuote(component: ComponentID(seed: hostile), label: hostile)),
	("SelectionQuote default label", SelectionQuote(component: ComponentID(seed: "fx-sq"))),
	("BindText", BindText(path: hostile)),
	("BindText empty", BindText(path: "")),
	("BindAttr", BindAttr(attribute: hostile, path: hostile)),
	("BindAttr empty", BindAttr(attribute: "", path: "")),
	("BindStyle", BindStyle(property: hostile, path: hostile)),
	("BindStyle empty", BindStyle(property: "", path: "")),
	("BindClass", BindClass(className: hostile, path: hostile)),
	("BindClass empty", BindClass(className: "", path: "")),
	// MARK: the anchor surface
	("AnchorPlacementAttribute", AnchorPlacementAttribute(placement: AnchorPlacement())),
	("AnchorPlacementAttribute top end", AnchorPlacementAttribute(
		placement: AnchorPlacement(side: .top, align: .end, offset: -2, flip: false, collisionPadding: 0)
	)),
	("OverlayTriggerAttribute", OverlayTriggerAttribute(panelID: hostile)),
	("OverlayTriggerAttribute empty", OverlayTriggerAttribute(panelID: "")),
	("OverlayHoverAttribute", OverlayHoverAttribute(panelID: hostile)),
	("OverlayHoverAttribute empty", OverlayHoverAttribute(panelID: "")),
	("OverlayContextAttribute", OverlayContextAttribute(panelID: hostile)),
	("OverlayContextAttribute empty", OverlayContextAttribute(panelID: "")),
	// MARK: the default door
	("PlainAttribute", PlainAttribute(value: hostile)),
	("PlainAttribute empty", PlainAttribute(value: "")),
]

@Suite("Attribute byte sink")
struct AttributeByteSinkTests {

	// MARK: - the buffer's writers

	@Test("a static string appends its bytes")
	func staticStringAppend() {
		var buffer = HTMLBuffer()
		let open: StaticString = "<div"
		let attributes: StaticString = " class=\"card\">"
		buffer.append(open)
		buffer.append(attributes)
		#expect(buffer.finish() == "<div class=\"card\">")
		#expect(buffer.bytes == Array("<div class=\"card\">".utf8))
		// a literal still takes the `String` door, and the bytes are the same.
		var literal = HTMLBuffer()
		literal.append("<div class=\"card\">")
		#expect(literal.bytes == buffer.bytes)
	}

	@Test("the escaped-byte door is htmlEscape byte for byte")
	func escapedBytesAreHTMLEscape() {
		var buffer = HTMLBuffer()
		buffer.appendEscapedBytes(escapable.utf8)
		#expect(buffer.finish() == "&amp;&quot;&lt;&gt;&#39;")
		#expect(buffer.finish() == htmlEscape(escapable))

		var hostileBuffer = HTMLBuffer()
		hostileBuffer.appendEscapedBytes(hostile.utf8)
		#expect(hostileBuffer.finish() == htmlEscape(hostile))

		// nothing to rewrite is copied unchanged: every escapable byte is ascii,
		// so a byte scan and a scalar scan agree even across multi-byte scalars.
		var plainBuffer = HTMLBuffer()
		plainBuffer.appendEscapedBytes(plain.utf8)
		#expect(plainBuffer.finish() == plain)
		#expect(plainBuffer.finish() == htmlEscape(plain))

		var emptyBuffer = HTMLBuffer()
		emptyBuffer.appendEscapedBytes([UInt8]())
		#expect(emptyBuffer.finish() == "")
	}

	@Test("the fast escaped door keeps the string door's bytes")
	func escapedFastMatchesEscaped() {
		for text in ["", "card__body", hostile, escapable, plain] {
			var fast = HTMLBuffer()
			fast.appendEscapedFast(text)
			var slow = HTMLBuffer()
			slow.appendEscaped(text)
			#expect(fast.bytes == slow.bytes, "\(text)")
			#expect(fast.finish() == htmlEscape(text), "\(text)")
		}
	}

	@Test("the attribute door writes a conformer straight into the buffer")
	func attributeDoor() {
		let attribute = ScrollKey(key: hostile)
		var direct = HTMLBuffer()
		direct.appendAttribute(attribute)

		var expected = HTMLBuffer()
		expected.appendBytes(serializedBytes(attribute))
		#expect(direct.bytes == expected.bytes)
		#expect(direct.finish() == " data-scroll-key=\"a&quot;b&lt;c&gt;&amp;d&#39;e\"")
	}

	@Test("the css door writes a value straight into the buffer")
	func writableDoor() {
		var buffer = HTMLBuffer()
		buffer.appendWritable(Space(24))
		buffer.appendWritable(Space(7))
		#expect(buffer.finish() == "var(--space-24)calc(var(--space-1) * 7)")
	}

	// MARK: - aria

	@Test("every role writes its render() bytes")
	func roleParity() {
		#expect(AriaRole.allCases.count == 35)
		for role in AriaRole.allCases {
			#expect(attributeText(role) == role.render(), "\(role)")
			#expect(attributeText(role) == " role=\"\(role.rawValue)\"", "\(role)")
		}
	}

	@Test("every aria case writes its render() bytes")
	func ariaParity() {
		for payload in ["", "x", hostile, plain] {
			for attribute in everyAriaCase(payload: payload, payloadDouble: 0.5) {
				#expect(attributeBytes(attribute) == Array(attribute.render().utf8), "\(attribute)")
			}
		}
		// the double door carries the stdlib's own spelling: the value and the
		// bytes have to agree at the edges too, not only at 0.5.
		for value in [0.0, -0.0, 1.5, -1.25, 1e300, 1e-300, .nan, .infinity, -.infinity] {
			for attribute in everyAriaCase(payload: hostile, payloadDouble: value) {
				#expect(attributeBytes(attribute) == Array(attribute.render().utf8), "\(attribute)")
			}
		}
	}

	@Test("an aria pair always carries its value")
	func ariaIsAlwaysQuoted() {
		// unlike a `data-*` behavior, an aria pair never takes the bare form:
		// `aria-hidden="false"` and `aria-label=""` are declarations.
		#expect(attributeText(Aria.label("")) == " aria-label=\"\"")
		#expect(attributeText(Aria.hidden(.yes)) == " aria-hidden=\"true\"")
		#expect(attributeText(Aria.hidden(.no)) == " aria-hidden=\"false\"")
		#expect(attributeText(Aria.disabled(false)) == " aria-disabled=\"false\"")
		#expect(attributeText(Aria.label(hostile)) == " aria-label=\"a&quot;b&lt;c&gt;&amp;d&#39;e\"")
		#expect(attributeText(Aria.level(4)) == " aria-level=\"4\"")
		#expect(attributeText(Aria.level(-4)) == " aria-level=\"-4\"")
		#expect(attributeText(Aria.valuenowDouble(1.5)) == " aria-valuenow=\"1.5\"")
		#expect(attributeText(Aria.current(.page)) == " aria-current=\"page\"")
	}

	@Test("the composed aria run equals the byte doors in order")
	func ariaCompositionParity() {
		let attributes: [Aria] = [.label(hostile), .hidden(.yes), .level(2)]
		var bytes: [UInt8] = []
		AriaRole.status.writeAttribute(into: &bytes)
		for attribute in attributes { attribute.writeAttribute(into: &bytes) }
		#expect(String(decoding: bytes, as: UTF8.self) == Aria.attributes(attributes, role: .status))
	}

	// MARK: - the conformer census

	@Test("every conformer writes its serializedAttribute bytes")
	func conformerParity() {
		for (name, attribute) in everyBehaviorAttribute {
			#expect(attributeBytes(attribute) == serializedBytes(attribute), "\(name)")
		}
	}

	@Test("the census names ninety-one attribute rows, one label each")
	func censusShape() {
		// the count is the pin: a row deleted from the list above is a
		// conformance that stops being compared against its string door.
		#expect(everyBehaviorAttribute.count == 91)
		let labels = everyBehaviorAttribute.map(\.0)
		#expect(Set(labels).count == labels.count, "a row label repeats")
	}

	@Test("the attribute doors emit the documented spellings")
	func documentedSpellings() {
		#expect(attributeText(DismissStack()) == " data-dismiss")
		#expect(attributeText(DismissStack(layer: "a")) == " data-dismiss=\"a\"")
		#expect(attributeText(SubmitOnEnter()) == " data-submit-on-enter")
		#expect(attributeText(SubmitOnEnter(mode: .plain)) == " data-submit-on-enter=\"plain\"")
		#expect(attributeText(FilterList()) == " data-filter-list")
		#expect(attributeText(FilterList(source: "x")) == " data-filter-list=\"x\"")
		#expect(attributeText(FilterList(source: "x", token: "/")) == " data-filter-list=\"/|x\"")
		#expect(attributeText(ClipboardRich(payload: "hi", mime: "text/markdown")) == " data-copy-rich=\"text/markdown|hi\"")
		#expect(attributeText(ClipboardRich(payload: "hi", mime: "image/png")) == " data-copy-rich=\"text/html|hi\"")
		#expect(attributeText(BindClass(className: "on", path: "a.b")) == " data-bind-class=\"on:a.b\"")
		#expect(attributeText(NumberClamp(min: -1, max: 2)) == " data-clamp=\"-1,2\"")
		#expect(attributeText(TickingLabel(epochMilliseconds: 0)) == " data-reltime=\"0\"")
		#expect(attributeText(AnchorPlacementAttribute(placement: AnchorPlacement())) == " data-anchor=\"bottom start 4 flip 8\"")
		#expect(attributeText(PlainAttribute(value: "v")) == " data-plain=\"v\"")
	}

	@Test("the test-local fixture states the core client feature")
	func fixtureStatesCoreFeature() {
		#expect(PlainAttribute.name == "data-plain")
		#expect(PlainAttribute.clientFeature == .core)
	}
}
