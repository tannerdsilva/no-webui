import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem

// `R03` closes the last core control gaps: the stateless `TextField`,
// `SecureField` and `Slider` doors, the pressed-button toggle shape, and the
// window-strip surface of `TabView`.
//
// five promises, pinned here:
//
// 1. every stateless field door spells the id its symbol renders — a string, a
//    `DOMTarget`'s `idToken`, a declaration-site `ElementID`'s `domID` — and the
//    binding doors keep the bytes they shipped before the door existed.
// 2. a stateless control's handler is the caller's: `control` / `onChange`
//    settles the routing pair the arena emits, and nothing else is invented.
// 3. `Toggle.toggleStyle(.button)` draws the sheet's chip row — `chip
//    chip--filter`, plus `chip--filter-active` and `aria-pressed` while it is
//    on — from classes the design system supplies, never a literal in `WebUI`.
// 4. `TabView.tabViewStyle(.windowStrip)` is the window-strip surface: one
//    structural token per tab, the close affordance included. 12.0 deleted the
//    ``WebUITabBar`` this used to be pinned byte-for-byte against, so the strip
//    tests below pin the folded door directly; the content surface is unchanged.
// 5. the two toggle styles that shipped before this door keep their shapes.

@Suite("core controls fold")
struct CoreControlsFoldTests {

	/// the dom targets a page declares: one per control under test.
	@IDScope
	enum Field {
		case name
		case secret
		case volume
	}

	// MARK: - ButtonStyle spellings

	@Test("both button style spellings resolve: .primary and .primary.when(_:else:)")
	func buttonStyleSpellings() {
		// `.primary` at a `some ButtonStyle` door still resolves to the built-in conformer.
		let direct: PrimaryButtonStyle = .primary
		let directHTML = Button("Go") {}.buttonStyle(.primary).markup.html
		#expect(directHTML.contains("class=\"button button--primary\""), "got: \(directHTML)")
		#expect(joinedClasses(direct.controlClasses) == "button button--primary")

		// `.primary.when(cond, else: .secondary)` resolves `.primary` through
		// `ButtonStyle where Self == PrimaryButtonStyle`, then `.when` returns a token.
		let onHTML = Button("Go") {}.buttonStyle(.primary.when(true, else: .secondary)).markup.html
		let offHTML = Button("Go") {}.buttonStyle(.primary.when(false, else: .secondary)).markup.html
		#expect(onHTML.contains("class=\"button button--primary\""), "got: \(onHTML)")
		#expect(offHTML.contains("class=\"button button--secondary\""), "got: \(offHTML)")
		let conditional: ButtonStyleToken = .primary.when(true, else: .secondary)
		#expect(conditional == ButtonStyleToken.primary)
	}

	// MARK: - helpers

	private func joinedClasses(_ tokens: [ControlClass]) -> String {
		tokens.map(\.cssClass).joined(separator: " ")
	}

	/// every value one attribute name carries in a document, in document order.
	///
	/// the needle is ` name="`, so `aria-labelledby=` never answers for `id=`.
	private func attributeValues(of name: String, in html: String) -> [String] {
		let needle = Array(" \(name)=\"".utf8)
		let bytes = Array(html.utf8)
		guard !needle.isEmpty, bytes.count >= needle.count else { return [] }
		var values: [String] = []
		var index = 0
		while index <= bytes.count - needle.count {
			var matched = true
			for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
				matched = false
				break
			}
			guard matched else {
				index += 1
				continue
			}
			let start = index + needle.count
			var end = start
			while end < bytes.count, bytes[end] != UInt8(ascii: "\"") { end += 1 }
			values.append(String(decoding: bytes[start..<end], as: UTF8.self))
			index = end + 1
		}
		return values
	}

	/// the minted spelling every element id, control id and data payload shares.
	private func isMintedID(_ value: String?) -> Bool {
		guard let value, value.hasPrefix("i-"), value.count == 10 else { return false }
		return value.dropFirst(2).allSatisfy { ("0"..."9").contains($0) || ("a"..."z").contains($0) }
	}

	// MARK: - TextField

	@Test("the stateless text field spells the string id it was given")
	func textFieldStringDoor() {
		let html = TextField("Name", value: "Ada", id: "field-name").markup.html
		#expect(
			html == "<input class=\"input\" id=\"field-name\" type=\"text\" placeholder=\"Name\" value=\"Ada\">",
			"the stateless string door's bytes moved: \(html)"
		)
	}

	@Test("a text field target names the id and the routing pair from one symbol")
	func textFieldTargetDoor() {
		let html = TextField(
			"Name",
			value: "Ada",
			id: Field.name,
			control: ControlBinding(id: Field.name.token, event: .input) { _ in .refresh }
		).markup.html

		#expect(
			html == "<input class=\"input\" id=\"\(Field.name.idToken)\" type=\"text\" placeholder=\"Name\" value=\"Ada\" data-component-id=\"\(Field.name.idToken)\" data-event=\"input\">",
			"the stateless target door's bytes moved: \(html)"
		)
		#expect(attributeValues(of: "id", in: html) == attributeValues(of: "data-component-id", in: html))
	}

	@Test("a text field named by a declaration site folds with its scope")
	func textFieldElementIDDoor() {
		let field = ElementID()
		let html = TextField("Name", id: field).markup.html
		#expect(attributeValues(of: "id", in: html) == [field.domID], "got: \(html)")

		// inside a scope the id folds with the scope, and the field still names
		// the one declaration it was given
		let scoped = TextField("Name", id: field).viewNode.idScope(9).markup.html
		let folded = IDToken.root.child(9).scoped(field).domID
		#expect(folded != field.domID, "the scope did not fold the declaration: \(folded)")
		#expect(attributeValues(of: "id", in: scoped) == [folded], "got: \(scoped)")
	}

	@Test("the stateless field carries its type, disabled flag and own class")
	func textFieldFormSlots() {
		let html = TextField(
			"Name",
			value: "Ada",
			id: "f",
			type: .email,
			disabled: true,
			class: ClassName("input input--error")
		).markup.html
		#expect(
			html == "<input class=\"input input--error\" id=\"f\" type=\"email\" placeholder=\"Name\" value=\"Ada\" disabled>",
			"got: \(html)"
		)
	}

	@Test("an empty placeholder and value ship no attribute")
	func textFieldOmitsEmptySlots() {
		let html = TextField("", id: "f").markup.html
		#expect(html == "<input class=\"input\" id=\"f\" type=\"text\">", "got: \(html)")
	}

	@Test("the text field binding door keeps the bytes it shipped")
	func textFieldBindingDoor() {
		let html = TextField("Name", text: .constant("Ada")).markup.html
		#expect(
			html == "<input type=\"text\" placeholder=\"Name\" value=\"Ada\" class=\"input\">",
			"the binding door's bytes moved: \(html)"
		)
	}

	// MARK: - SecureField

	@Test("a secure field defaults to a password input on both doors")
	func secureFieldDoors() {
		let bound = SecureField("Pass", text: .constant("s3cret")).markup.html
		#expect(
			bound == "<input type=\"password\" placeholder=\"Pass\" value=\"s3cret\" class=\"input\">",
			"the binding door's bytes moved: \(bound)"
		)
		let stateless = SecureField("Pass", value: "s3cret", id: Field.secret).markup.html
		#expect(
			stateless == "<input class=\"input\" id=\"\(Field.secret.idToken)\" type=\"password\" placeholder=\"Pass\" value=\"s3cret\">",
			"the stateless door did not default to a password input: \(stateless)"
		)
	}

	@Test("a secure field takes an explicit type when a caller names one")
	func secureFieldExplicitType() {
		let html = SecureField("Secret", id: "s", type: .email).markup.html
		#expect(attributeValues(of: "type", in: html) == ["email"], "got: \(html)")
	}

	// MARK: - Slider

	@Test("the stateless slider spells its bounds, step, value and identity")
	func sliderStatelessDoor() {
		let html = Slider(value: 5, in: 0...10, step: 0.5, id: Field.volume, disabled: true).markup.html
		#expect(
			html == "<input type=\"range\" min=\"0\" max=\"10\" step=\"0.5\" value=\"5\" id=\"\(Field.volume.idToken)\" disabled>",
			"the stateless slider's bytes moved: \(html)"
		)
	}

	@Test("a stateless slider routes its own handler")
	func sliderHandlerDoor() {
		let html = Slider(value: 5, in: 0...10, id: "vol", onChange: { _ in .fragments([]) }).markup.html
		#expect(
			html == "<input type=\"range\" min=\"0\" max=\"10\" step=\"1\" value=\"5\" id=\"vol\" data-component-id=\"\(ComponentID(seed: "vol").value)\" data-event=\"input\">",
			"got: \(html)"
		)
	}

	@Test("a slider with no handler ships no routing pair")
	func sliderWithoutHandler() {
		let html = Slider(value: 5, in: 0...10, id: "vol").markup.html
		#expect(attributeValues(of: "data-component-id", in: html).isEmpty, "got: \(html)")
	}

	@Test("the slider binding door keeps the bytes it shipped")
	func sliderBindingDoor() {
		let html = Slider(value: .constant(7), in: 0...10).markup.html
		#expect(
			html == "<input type=\"range\" min=\"0\" max=\"10\" step=\"1\" value=\"7\">",
			"the binding door's bytes moved: \(html)"
		)
	}

	// MARK: - Toggle.button

	@Test("an on button toggle draws the sheet's chip row")
	func buttonToggleOn() {
		let html = Toggle("Bold", isOn: .constant(true)).toggleStyle(.button).markup.html
		#expect(
			html == "<div style=\"display: flex; flex-wrap: wrap; gap: var(--space-2);\" role=\"group\"><button type=\"button\" class=\"chip chip--filter chip--filter-active\" aria-pressed=\"true\">Bold</button></div>",
			"the chip row's bytes moved: \(html)"
		)
	}

	@Test("an off button toggle drops the active class and the pressed state")
	func buttonToggleOff() {
		let html = Toggle("Bold", isOn: .constant(false)).toggleStyle(.button).markup.html
		#expect(
			html == "<div style=\"display: flex; flex-wrap: wrap; gap: var(--space-2);\" role=\"group\"><button type=\"button\" class=\"chip chip--filter\">Bold</button></div>",
			"got: \(html)"
		)
		#expect(!html.contains("aria-pressed"), "an off chip claims a pressed state: \(html)")
	}

	@Test("a button toggle routes under the identity it was given")
	func buttonToggleIdentity() {
		let html = Toggle(id: Field.name, isOn: false, onChange: { _ in }).toggleStyle(.button).markup.html
		#expect(attributeValues(of: "id", in: html) == [Field.name.idToken], "got: \(html)")
		#expect(attributeValues(of: "data-component-id", in: html) == [Field.name.idToken], "got: \(html)")
		#expect(attributeValues(of: "data-event", in: html) == ["click"], "got: \(html)")
		#expect(!html.contains("aria-pressed"), "got: \(html)")
	}

	@Test("a style with no vocabulary omits the class attributes")
	func buttonToggleWithoutVocabulary() {
		let html = Toggle("Bold", isOn: .constant(true)).toggleStyle(Toggle.ButtonToggleStyle()).markup.html
		#expect(
			html == "<div style=\"display: flex; flex-wrap: wrap; gap: var(--space-2);\" role=\"group\"><button type=\"button\" aria-pressed=\"true\">Bold</button></div>",
			"a style with nil classes invented one: \(html)"
		)
	}

	@Test("the control group call site renders one chip per toggle")
	func controlGroupRow() {
		let html = ControlGroup {
			Toggle("A", isOn: .constant(true)).toggleStyle(.button)
			Toggle("B", isOn: .constant(false)).toggleStyle(.button)
		}.markup.html
		#expect(html.hasPrefix("<div class=\"button-group\" role=\"group\">"), "got: \(html)")
		#expect(attributeValues(of: "aria-pressed", in: html) == ["true"], "got: \(html)")
		#expect(attributeValues(of: "class", in: html).filter { $0.contains("chip--filter") }.count == 2, "got: \(html)")
	}

	@Test("the two toggle styles that shipped before this door keep their shapes")
	func existingToggleStyles() {
		let check = Toggle("A", isOn: .constant(true)).toggleStyle(.checkbox).markup.html
		#expect(check == "<label class=\"checkbox\"><input type=\"checkbox\" checked class=\"checkbox__input\"><span class=\"checkbox__box\"></span><span>A</span></label>", "got: \(check)")
		let slide = Toggle("A", isOn: .constant(true)).toggleStyle(.switch).markup.html
		#expect(slide.hasPrefix("<label class=\"toggle\">"), "got: \(slide)")
		#expect(slide.contains("toggle__track") && slide.contains("toggle__thumb"), "got: \(slide)")
	}

	// MARK: - TabView

	@Test("the content surface keeps the bytes it shipped")
	func contentTabsUnchanged() {
		let plain = TabView(
			tabs: [.init(id: "a", label: "One"), .init(id: "b", label: "Two")],
			activeTab: "a"
		).markup.html
		#expect(
			plain == "<nav class=\"tabs\" role=\"tablist\"><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"a\">One</button><button class=\"tabs__tab\" role=\"tab\" aria-selected=\"false\" data-tab=\"b\">Two</button></nav>",
			"the content surface's bytes moved: \(plain)"
		)
		let named = TabView(tabs: [.init(id: "a", label: "One")], activeTab: "a", id: "tabs").markup.html
		#expect(
			named == "<nav class=\"tabs\" id=\"tabs\" role=\"tablist\"><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"a\" id=\"tabs-a\">One</button></nav>",
			"got: \(named)"
		)
	}

	@Test("the window strip is a tab bar with one structural token per tab")
	func windowStrip() {
		let html = TabView(
			tabs: [.init(id: "a", label: "One", closable: true), .init(id: "b", label: "Two")],
			activeTab: "a",
			id: "strip"
		).tabViewStyle(.windowStrip).markup.html

		let strip = MintedDOMTarget("strip").token
		let first = strip.child("tab").child(0).domID
		let second = strip.child("tab").child(1).domID

		#expect(html.hasPrefix("<nav class=\"tab-bar\" id=\"strip\" role=\"tablist\" aria-label=\"Open tabs\">"), "got: \(html)")
		#expect(attributeValues(of: "role", in: html) == ["tablist", "tab", "tab"], "got: \(html)")
		#expect(attributeValues(of: "data-tab", in: html) == [first, second], "got: \(html)")
		#expect(attributeValues(of: "id", in: html) == ["strip", first, second], "got: \(html)")
		#expect(isMintedID(first) && isMintedID(second), "a tab token is not an i- spelling: \(first), \(second)")
		#expect(html.contains("class=\"tab-bar__tab tab-bar__tab--active\""), "got: \(html)")
		#expect(html.contains("class=\"tab-bar__title\">One</span>"), "got: \(html)")
		// the close affordance rides the closable tab and nothing else
		#expect(attributeValues(of: "class", in: html).filter { $0 == "tab-bar__close" }.count == 1, "got: \(html)")
	}

	@Test("an identity-less strip mints its tokens and ships no element ids")
	func windowStripWithoutBase() {
		let html = TabView(
			tabs: [.init(id: "a", label: "One", closable: true)],
			activeTab: "a"
		).tabViewStyle(.windowStrip).markup.html

		#expect(html.hasPrefix("<nav class=\"tab-bar\" role=\"tablist\" aria-label=\"Open tabs\">"), "got: \(html)")
		#expect(attributeValues(of: "id", in: html).isEmpty, "an id-less strip shipped an element id: \(html)")
		let minted = MintedDOMTarget("webui-tab-bar").token.child("tab").child(0).domID
		#expect(attributeValues(of: "data-tab", in: html) == [minted], "got: \(html)")
	}

	@Test("a wired strip routes each tab under its own token")
	func windowStripWiring() {
		let html = TabView(
			tabs: [.init(id: "a", label: "One", closable: true)],
			activeTab: "a",
			id: "strip",
			onSelect: { @Sendable _, _ in [] }
		).tabViewStyle(.windowStrip).markup.html

		let token = MintedDOMTarget("strip").token.child("tab").child(0).domID
		#expect(attributeValues(of: "data-component-id", in: html) == [token], "got: \(html)")
		#expect(attributeValues(of: "data-event", in: html) == ["click"], "got: \(html)")
	}

	@Test("an unwired strip ships no routing pair")
	func windowStripWithoutHandler() {
		let html = TabView(
			tabs: [.init(id: "a", label: "One")],
			activeTab: "a",
			id: "strip"
		).tabViewStyle(.windowStrip).markup.html
		#expect(attributeValues(of: "data-component-id", in: html).isEmpty, "got: \(html)")
	}

}
