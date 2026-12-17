import Testing
import WebUI
import WebUIWire

// the typed attribute bag's contract.
//
// `ElementAttribute` is the closed vocabulary that replaces the untyped
// `.attribute(String, String)` fallback. every case renders through
// `parsed()` -> `serializeAttr`, and `parsed()` is the door where escaping
// happens: `serializeAttr` re-emits a value verbatim, so a value that reaches
// it unescaped would ship as raw markup.

@Suite("element attribute")
struct ElementAttributeTests {

	// MARK: - helpers

	/// the complete attribute text for one attribute: `serializeAttr` emits the
	/// leading space, so the joined form splices straight into an opening tag.
	private func text(_ attribute: ElementAttribute) -> String {
		attribute.parsed().map(serializeAttr).joined()
	}

	// MARK: - the string-valued cases

	@Test func stringCasesSerialize() {
		#expect(text(.id("main")) == " id=\"main\"")
		#expect(text(.class(ClassName("a b"))) == " class=\"a b\"")
		#expect(text(.title("hello")) == " title=\"hello\"")
		#expect(text(.alt("a picture")) == " alt=\"a picture\"")
		#expect(text(.type("text")) == " type=\"text\"")
		#expect(text(.name("email")) == " name=\"email\"")
		#expect(text(.value("v")) == " value=\"v\"")
		#expect(text(.placeholder("type here")) == " placeholder=\"type here\"")
		#expect(text(.min("0")) == " min=\"0\"")
		#expect(text(.max("10")) == " max=\"10\"")
		#expect(text(.step("0.5")) == " step=\"0.5\"")
		#expect(text(.inputmode("numeric")) == " inputmode=\"numeric\"")
		#expect(text(.autocomplete("off")) == " autocomplete=\"off\"")
		#expect(text(.for("email")) == " for=\"email\"")
		#expect(text(.rel("noopener noreferrer")) == " rel=\"noopener noreferrer\"")
		#expect(text(.target("_blank")) == " target=\"_blank\"")
		#expect(text(.loading("lazy")) == " loading=\"lazy\"")
		#expect(text(.lang("en")) == " lang=\"en\"")
	}

	// MARK: - the numeric cases

	@Test func integerCasesSerialize() {
		#expect(text(.rows(4)) == " rows=\"4\"")
		#expect(text(.maxlength(120)) == " maxlength=\"120\"")
		#expect(text(.tabindex(0)) == " tabindex=\"0\"")
		#expect(text(.tabindex(-1)) == " tabindex=\"-1\"")
		#expect(text(.colspan(5)) == " colspan=\"5\"")
		#expect(text(.rowspan(2)) == " rowspan=\"2\"")
	}

	// MARK: - the boolean cases

	@Test func booleanCasesSerialize() {
		#expect(text(.spellcheck(true)) == " spellcheck=\"true\"")
		#expect(text(.spellcheck(false)) == " spellcheck=\"false\"")
		#expect(text(.draggable(true)) == " draggable=\"true\"")
		#expect(text(.draggable(false)) == " draggable=\"false\"")
	}

	// MARK: - the enum-valued cases

	@Test func enumCasesSerialize() {
		#expect(text(.role(.button)) == " role=\"button\"")
		#expect(text(.role(.navigation)) == " role=\"navigation\"")
		#expect(text(.scope(.col)) == " scope=\"col\"")
		#expect(text(.scope(.row)) == " scope=\"row\"")
		#expect(text(.scope(.colgroup)) == " scope=\"colgroup\"")
		#expect(text(.scope(.rowgroup)) == " scope=\"rowgroup\"")
		#expect(text(.dir(.ltr)) == " dir=\"ltr\"")
		#expect(text(.dir(.rtl)) == " dir=\"rtl\"")
	}

	// MARK: - presence flags

	@Test func presenceFlagsSerializeBare() {
		// a presence attribute has no `=`: `open=""` and `open` are different
		// intents, and the bare spelling is the one html defines.
		#expect(text(.flag(.open)) == " open")
		#expect(text(.flag(.disabled)) == " disabled")
		#expect(text(.flag(.checked)) == " checked")
	}

	// MARK: - escaping

	@Test func valuesEscapeAtTheDoor() {
		// `serializeAttr` re-emits a value verbatim, so the escaping has to
		// happen in `parsed()`. `<`, `&` and `"` are the three that would
		// otherwise break the attribute or the document.
		#expect(text(.title("<b>&\"x\"")) == " title=\"&lt;b&gt;&amp;&quot;x&quot;\"")
		#expect(text(.value("a&b")) == " value=\"a&amp;b\"")
		#expect(text(.placeholder("<script>")) == " placeholder=\"&lt;script&gt;\"")
	}

	@Test func parsedCarriesOnePair() {
		// `ParsedAttr`'s fields are internal to `WebUISharedCore`, so the
		// observable shape is the serialized text: one attribute, quoted, with
		// the leading space `serializeAttr` emits.
		#expect(ElementAttribute.title("t").parsed().count == 1)
		#expect(ElementAttribute.title("t").parsed().map(serializeAttr).joined() == " title=\"t\"")
	}

	// MARK: - url sanitization

	@Test func hrefAndSrcSanitize() {
		// a rejected url contributes NO attribute — not an empty one.
		#expect(ElementAttribute.href("javascript:alert(1)").parsed().isEmpty)
		#expect(text(.href("javascript:alert(1)")) == "")
		#expect(ElementAttribute.src("javascript:alert(1)").parsed().isEmpty)
		#expect(text(.src("javascript:alert(1)")) == "")
		#expect(ElementAttribute.href("data:text/html,<script>").parsed().isEmpty)
		#expect(ElementAttribute.src("vbscript:msgbox(1)").parsed().isEmpty)

		// a relative path and an absolute url both survive.
		#expect(text(.href("/x")) == " href=\"/x\"")
		#expect(text(.src("/assets/a.png")) == " src=\"/assets/a.png\"")
		#expect(text(.href("https://example.com/a?b=1")) == " href=\"https://example.com/a?b=1\"")
	}

	@Test func hrefEscapesAfterSanitizing() {
		#expect(text(.href("/x?a=1&b=2")) == " href=\"/x?a=1&amp;b=2\"")
	}

	// MARK: - aria and wire expansion

	@Test func ariaExpands() {
		#expect(text(.aria([.label("Close")])) == " aria-label=\"Close\"")
		#expect(text(.aria([.label("Close"), .hidden(.yes)])) == " aria-label=\"Close\" aria-hidden=\"true\"")
		#expect(text(.aria([.disabled(true), .level(2)])) == " aria-disabled=\"true\" aria-level=\"2\"")
		// the aria surface escapes its own values; `parsed()` parses the pair
		// back verbatim, so the escaping is not doubled.
		#expect(text(.aria([.label("a\"b&c")])) == " aria-label=\"a&quot;b&amp;c\"")
	}

	@Test func wireExpands() {
		let wire = Wire(ComponentID(seed: "counter"), on: .click)
		#expect(text(.wire(wire)) == " data-component-id=\"\(ComponentID(seed: "counter").value)\" data-event=\"click\"")

		let submit = Wire(ComponentID(seed: "form-1"), on: .submit)
		#expect(text(.wire(submit)) == " data-component-id=\"\(ComponentID(seed: "form-1").value)\" data-event=\"submit\"")
	}

	// MARK: - class and style fold

	@Test func classFoldsAcrossDuplicates() {
		let folded = mergeAttributes(
			base: [ElementAttribute.class(ClassName("a")), ElementAttribute.class(ClassName("b"))].flatMap { $0.parsed() },
			incoming: []
		)
		#expect(folded.map(serializeAttr).joined() == " class=\"a b\"")
	}

	@Test func styleFoldsAcrossDuplicates() {
		let folded = mergeAttributes(
			base: [ElementAttribute.style(.margin, "0"), ElementAttribute.style(.padding, "1px")].flatMap { $0.parsed() },
			incoming: []
		)
		#expect(folded.map(serializeAttr).joined() == " style=\"margin: 0; padding: 1px;\"")
	}

	@Test func duplicateKeyKeepsFirstValue() {
		// any duplicated key other than class/style keeps its first value: the
		// browser drops the rest, so shipping them would be a dead attribute.
		let folded = mergeAttributes(
			base: [ElementAttribute.id("a"), ElementAttribute.id("b")].flatMap { $0.parsed() },
			incoming: []
		)
		#expect(folded.map(serializeAttr).joined() == " id=\"a\"")
	}

	@Test func styleCanonicalizes() {
		// one declaration per attribute, spelled `prop: value;` — the fold's
		// separator assumes the trailing semicolon.
		#expect(text(.style(.margin, "0")) == " style=\"margin: 0;\"")
		#expect(text(.style(.custom("--gap"), "1rem")) == " style=\"--gap: 1rem;\"")
	}

	// MARK: - the audited `.custom` door

	@Test func customNameValidation() {
		#expect(ElementAttribute.isValidAttributeName("data-x"))
		#expect(ElementAttribute.isValidAttributeName("aria-label"))
		#expect(ElementAttribute.isValidAttributeName("x:y.z"))
		#expect(ElementAttribute.isValidAttributeName("_private"))
		#expect(ElementAttribute.isValidAttributeName(":colon"))
		#expect(ElementAttribute.isValidAttributeName("DATA-X"))

		#expect(!ElementAttribute.isValidAttributeName("1bad"))
		#expect(!ElementAttribute.isValidAttributeName("bad name"))
		#expect(!ElementAttribute.isValidAttributeName(""))
		#expect(!ElementAttribute.isValidAttributeName("bad!"))
		#expect(!ElementAttribute.isValidAttributeName("bad="))
	}

	@Test func customSerializesEscapedValue() {
		#expect(text(.custom(name: "data-x", value: "v")) == " data-x=\"v\"")
		#expect(text(.custom(name: "aria-label", value: "a&b")) == " aria-label=\"a&amp;b\"")
		#expect(text(.custom(name: "data-x", value: "a\"b<c")) == " data-x=\"a&quot;b&lt;c\"")

		// the name is validated, then escaped (a no-op for a valid name); a
		// mixed-case name keeps its case in the served key.
		#expect(text(.custom(name: "DATA-X", value: "v")) == " DATA-X=\"v\"")
	}

	// MARK: - data-*

	@Test func dataComposesKeyAndEscapesValue() {
		#expect(text(.data(name: "user-id", value: "42")) == " data-user-id=\"42\"")
		#expect(text(.data(name: "payload", value: "a&b")) == " data-payload=\"a&amp;b\"")
		#expect(text(.data(name: "payload", value: "<x>")) == " data-payload=\"&lt;x&gt;\"")
		#expect(text(.data(name: "userId", value: "1")) == " data-userId=\"1\"")
	}

	// MARK: - value semantics

	@Test func hashableValueSemantics() {
		let a: ElementAttribute = .id("main")
		let b: ElementAttribute = .id("main")
		let c: ElementAttribute = .id("other")
		#expect(a == b)
		#expect(a != c)
		#expect(Set([a, b, c]).count == 2)

		let style: ElementAttribute = .style(.margin, "0")
		#expect(style == .style(.margin, "0"))
		#expect(style != .style(.margin, "1px"))
	}
}
