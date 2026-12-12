import Testing
import WebUI
import WebUIWire

// the typed identity doors `U14` lands on the html primitives.
//
// five promises, pinned here:
//
// 1. every primitive keeps its string `id:` door and gains an `ElementID` and a
//    `some DOMTarget` door beside it — same bytes, one identity named at the
//    call site instead of spelled.
// 2. `Input(field)` writes the field's minted `idToken` as the `id`, keeps the
//    readable `wireName` as the `name`, and `Label(for: field)` names that same
//    id — the pair cannot drift.
// 3. `LabeledField` mints one id for both halves (and pairs a typed field's own
//    identity) so a caller spells no id at all.
// 4. `Link(to:)` takes any ``AnchorScope``, not only ``AnchorTarget``.
// 5. `.region` / `.anchor` / `.elementID` / `.testHook` settle the identity on
//    the element the view renders, and static content still ships no id.

// MARK: - fixtures

/// a typed dom-id scope of the shape a page declares.
@IDScope
private enum PanelTarget {
	case panel
	case rows
}

/// a declaration-site id, minted once for the suite.
private let localID = ElementID()

/// a second declaration-site id, so a test can prove two mints differ.
private let otherID = ElementID()

/// an anchor scope that is not a dom target, so the protocol doors are exercised
/// through the protocol rather than through `AnchorTarget`'s double conformance.
private struct SectionScope: AnchorScope {
	let fragmentSlug: String
}

/// a raw-value test hook, the shape a smoke gate addresses.
private enum GateHook: String, TestHook {
	case increment = "btn-inc"
}

// MARK: - helpers

/// one view's served html, through the arena the server uses.
private func markup(_ view: some View) -> String { view.markup.html }

/// the complete attribute text one attribute ships.
private func text(_ attribute: ElementAttribute) -> String {
	attribute.parsed().map(serializeAttr).joined()
}

/// the value of the `name="…"` attribute in `html`, or nil when it carries none.
private func attributeValue(_ name: String, in html: String) -> String? {
	let open = "\(name)=\""
	guard let start = html.range(of: open) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

@Suite("typed primitives identity")
struct TypedPrimitivesIdentityTests {

	// MARK: - Div / Span / Section

	@Test("a div takes a dom target or an element id for its id attribute")
	func divIDDoors() {
		let target = MintedDOMTarget("panel")
		#expect(markup(Div(id: target) { Text("x") }) == "<div id=\"\(target.idToken)\">x</div>")
		#expect(markup(Div(id: localID) { Text("x") }) == "<div id=\"\(localID.domID)\">x</div>")

		// the class follows the id, exactly as the string door emits it.
		#expect(
			markup(Div(id: PanelTarget.rows, class: "card") { Text("x") })
				== "<div id=\"\(PanelTarget.rows.idToken)\" class=\"card\">x</div>"
		)

		// the string door is unchanged: a named div still renders the literal.
		#expect(markup(Div(id: "legacy") { Text("x") }) == "<div id=\"legacy\">x</div>")
	}

	@Test("a span takes a dom target or an element id for its id attribute")
	func spanIDDoors() {
		#expect(
			markup(Span(id: PanelTarget.panel) { Text("x") })
				== "<span id=\"\(PanelTarget.panel.idToken)\">x</span>"
		)
		#expect(
			markup(Span(id: localID) { Text("x") })
				== "<span id=\"\(localID.domID)\">x</span>"
		)
	}

	@Test("a section takes a dom target or an element id for its id attribute")
	func sectionIDDoors() {
		#expect(
			markup(Section(id: PanelTarget.panel) { Text("x") })
				== "<section id=\"\(PanelTarget.panel.idToken)\">x</section>"
		)
		#expect(
			markup(Section(id: localID) { Text("x") })
				== "<section id=\"\(localID.domID)\">x</section>"
		)
	}

	// MARK: - Input / TextArea / Select

	@Test("an input takes a dom target or an element id beside its name")
	func inputIDDoors() {
		#expect(
			markup(Input(id: PanelTarget.panel, name: "q", type: .search))
				== "<input id=\"\(PanelTarget.panel.idToken)\" name=\"q\" type=\"search\">"
		)
		#expect(
			markup(Input(id: localID, name: "q", required: true))
				== "<input id=\"\(localID.domID)\" name=\"q\" type=\"text\" required>"
		)
	}

	@Test("a textarea and a select take a dom target for their id")
	func textAreaAndSelectIDDoors() {
		#expect(
			markup(TextArea(id: PanelTarget.panel, name: "note"))
				== "<textarea id=\"\(PanelTarget.panel.idToken)\" name=\"note\" rows=\"3\"></textarea>"
		)
		#expect(
			markup(Select(id: localID, name: "k", options: [SelectOption(value: "a", label: "A")]))
				== "<select id=\"\(localID.domID)\" name=\"k\"><option value=\"a\">A</option></select>"
		)
	}

	// MARK: - Label

	@Test("a label takes a dom target or an element id for its for attribute")
	func labelIDDoors() {
		#expect(
			markup(Label("Age", for: PanelTarget.rows))
				== "<label for=\"\(PanelTarget.rows.idToken)\">Age</label>"
		)
		#expect(markup(Label("Age", for: localID)) == "<label for=\"\(localID.domID)\">Age</label>")
	}

	/// the 10.x string door still renders its readable id, unabridged — kept
	/// apart from the typed doors above so this file needs no suppressed body.
	@Test("a label still takes a raw string for its for attribute")
	@available(*, deprecated, message: "string-door ping: the 10.x spelling renders as it always did")
	func labelRawStringDoor() {
		#expect(markup(Label("Age", for: "legacy")) == "<label for=\"legacy\">Age</label>")
	}

	// MARK: - Button / Form

	@Test("a button takes a dom target or an element id for its id attribute")
	func buttonIDDoors() {
		#expect(
			markup(Button("Save", id: PanelTarget.panel))
				== "<button id=\"\(PanelTarget.panel.idToken)\" type=\"submit\">Save</button>"
		)
		// an action-bearing button routes under the id its declaration minted.
		#expect(
			markup(Button("Go", id: localID, action: {}))
				== "<button id=\"\(localID.domID)\" type=\"button\""
				+ " data-component-id=\"\(localID.domID)\" data-event=\"click\">Go</button>"
		)

		// an unnamed action routes under the typed id, the one the markup ships.
		let wired = markup(Button("Go", id: PanelTarget.rows, action: {}))
		#expect(wired.contains("data-component-id=\"\(PanelTarget.rows.idToken)\""), "got: \(wired)")
	}

	@Test("a form takes a dom target or an element id for its id attribute")
	func formIDDoors() {
		#expect(
			markup(Form(action: "/x", id: PanelTarget.panel) { Text("x") })
				== "<form id=\"\(PanelTarget.panel.idToken)\" action=\"/x\" method=\"post\">x</form>"
		)
		#expect(
			markup(Form(action: "/x", method: .get, id: localID) { Text("x") })
				== "<form id=\"\(localID.domID)\" action=\"/x\" method=\"get\">x</form>"
		)
	}

	// MARK: - the field pair

	@Test("a field's control carries the minted id beside the readable name")
	func typedFieldControl() {
		let field = FormField<String>("email")
		let html = markup(Input(field))
		#expect(html == "<input id=\"\(field.idToken)\" name=\"email\" type=\"text\">", "got: \(html)")
		#expect(html.contains("id=\"i-"), "the dom id is obfuscated: \(html)")
		#expect(html.contains("name=\"email\""), "the posted name stays readable: \(html)")
	}

	@Test("a label for a field names the id its control carries")
	func typedFieldLabelPair() {
		let field = FormField<Int>("age")
		let label = markup(Label("Age", for: field))
		let control = markup(Input(field))

		#expect(label == "<label for=\"\(field.idToken)\">Age</label>", "got: \(label)")
		#expect(
			attributeValue("for", in: label) == attributeValue("id", in: control),
			"label: \(label) control: \(control)"
		)
		// the wire name is not the reference any more: the id is.
		#expect(attributeValue("for", in: label) != field.wireName, "got: \(label)")
	}

	@Test("the attribute for-door names the field's minted id")
	func forAttributeDoor() {
		let field = FormField<Password>("secret")
		#expect(text(.for(field)) == " for=\"\(field.idToken)\"")
		#expect(text(.for(field)) != " for=\"secret\"")
	}

	// MARK: - LabeledField

	@Test("a labeled field mints one id for the label and the control")
	func labeledFieldMintsOneID() {
		let html = markup(LabeledField("Email") { Input(id: $0, name: "email") })
		let reference = attributeValue("for", in: html)
		#expect(reference != nil, "the label carries no for=: \(html)")
		#expect(attributeValue("id", in: html) == reference, "got: \(html)")
		#expect(reference?.hasPrefix("i-") == true, "the mint is the opaque dom id: \(html)")
		#expect(
			html == "<label for=\"\(reference ?? "")\">Email</label>"
				+ "<input id=\"\(reference ?? "")\" name=\"email\" type=\"text\">",
			"got: \(html)"
		)
	}

	@Test("two labeled fields in one file mint two ids")
	func labeledFieldCallSitesDiffer() {
		let first = markup(LabeledField("One") { Input(id: $0, name: "one") })
		let second = markup(LabeledField("Two") { Input(id: $0, name: "two") })
		#expect(
			attributeValue("for", in: first) != attributeValue("for", in: second),
			"first: \(first) second: \(second)"
		)
	}

	@Test("a labeled field pairs a typed field's own identity")
	func labeledFieldFromAField() {
		let field = FormField<EmailAddress>("contact")
		let html = markup(LabeledField("Contact", field: field) { Input(field) })
		#expect(
			html == "<label for=\"\(field.idToken)\">Contact</label><input id=\"\(field.idToken)\" name=\"contact\" type=\"email\">",
			"got: \(html)"
		)
	}

	@Test("a labeled field carries the label class and nothing else")
	func labeledFieldClass() {
		let html = markup(LabeledField("Email", labelClass: "lbl") { Input(id: $0, name: "email") })
		#expect(html.hasPrefix("<label for=\""), "got: \(html)")
		#expect(html.contains("\" class=\"lbl\">Email</label>"), "got: \(html)")
		#expect(attributeValue("id", in: html) == attributeValue("for", in: html), "got: \(html)")
	}

	// MARK: - the identity modifiers

	@Test("region and elementID settle the id on the rendered element")
	func regionAndElementIDModifiers() {
		let region = Div { Text("x") }.region(PanelTarget.panel).markup.html
		#expect(region == "<div id=\"\(PanelTarget.panel.idToken)\">x</div>", "got: \(region)")

		let local = Div { Text("x") }.elementID(localID).markup.html
		#expect(local == "<div id=\"\(localID.domID)\">x</div>", "got: \(local)")

		// the settled id is the node's stable identity, so a patch can target it.
		#expect(Div { Text("x") }.region(PanelTarget.rows).stableID == PanelTarget.rows.idToken)
		#expect(Div { Text("x") }.elementID(otherID).stableID == otherID.domID)
	}

	@Test("anchor takes any scope, not only a dom target")
	func anchorModifierScope() {
		let scope = SectionScope(fragmentSlug: "section-two")
		let html = Div { Text("x") }.anchor(scope).markup.html
		#expect(html == "<div id=\"section-two\">x</div>", "got: \(html)")

		// an anchor target still renders its readable slug, not its token.
		let anchor = Div { Text("x") }.anchor(AnchorTarget("typography")).markup.html
		#expect(anchor == "<div id=\"typography\">x</div>", "got: \(anchor)")
	}

	@Test("a test hook ships data-testid beside the opaque id")
	func testHookModifier() {
		let html = Div { Text("x") }.region(PanelTarget.panel).testHook(GateHook.increment).markup.html
		#expect(
			html == "<div id=\"\(PanelTarget.panel.idToken)\" data-testid=\"btn-inc\">x</div>",
			"got: \(html)"
		)
	}

	// MARK: - Link

	@Test("a link to an anchor scope renders the scope's fragment")
	func linkToScope() {
		let scope = SectionScope(fragmentSlug: "section-two")
		#expect(markup(Link("Two", to: scope)) == "<a href=\"#section-two\">Two</a>")
		#expect(markup(Link("Intro", to: AnchorTarget("intro"))) == "<a href=\"#intro\">Intro</a>")
	}

	// MARK: - the zero-cost pin

	@Test("static content still ships no id")
	func staticContentShipsNoID() {
		let html = markup(Div { Span { Text("x") } })
		#expect(html == "<div><span>x</span></div>", "got: \(html)")
		#expect(!html.contains("id="), "an unaddressed node grew an id: \(html)")
	}
}
