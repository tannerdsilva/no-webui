import Testing
import WebUICore

// the form primitives' contract: each one renders through the element layer
// (`Element` / `VoidElement`) and the bytes do not move. the expectations
// below were pinned against the pre-4.0 hand-built path first, then re-run
// after the rebase — a green run on both trees is the byte-parity proof.
//
// one declared delta is pinned here: a duplicate arbitrary `Input` key folds
// first-wins under `mergeAttributes`; the old string path emitted both pairs.

@Suite("form primitive element parity")
struct FormPrimitiveElementParityTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	// MARK: - Button

	@Test("button defaults emit type=submit")
	func buttonDefaults() {
		let html = markup(Button("Go"))
		#expect(html == "<button type=\"submit\">Go</button>", "got: \(html)")
	}

	@Test("button emits id, class, name, type, disabled in that order")
	func buttonFull() {
		let html = markup(
			Button("Go", id: "i", class: "c", type: .button, disabled: true, name: "n")
		)
		#expect(
			html == "<button id=\"i\" class=\"c\" name=\"n\" type=\"button\" disabled>Go</button>",
			"got: \(html)"
		)
	}

	// MARK: - TextArea

	@Test("textarea defaults emit rows=3")
	func textAreaDefaults() {
		let html = markup(TextArea())
		#expect(html == "<textarea rows=\"3\"></textarea>", "got: \(html)")
	}

	@Test("textarea emits id, name, rows, placeholder, class, then the value as text")
	func textAreaFull() {
		let html = markup(
			TextArea(id: "i", name: "n", placeholder: "p", value: "v", rows: 4, class: "c")
		)
		#expect(
			html == "<textarea id=\"i\" name=\"n\" rows=\"4\" placeholder=\"p\" class=\"c\">v</textarea>",
			"got: \(html)"
		)
	}

	@Test("textarea escapes its value and placeholder")
	func textAreaEscaping() {
		let html = markup(TextArea(placeholder: "a\"b", value: "<b>&'"))
		#expect(
			html == "<textarea rows=\"3\" placeholder=\"a&quot;b\">&lt;b&gt;&amp;&#39;</textarea>",
			"got: \(html)"
		)
	}

	// MARK: - Input

	@Test("input defaults emit type=text")
	func inputDefaults() {
		let html = markup(Input())
		#expect(html == "<input type=\"text\">", "got: \(html)")
	}

	@Test("input emits its attributes in the declared order")
	func inputFull() {
		let html = markup(
			Input(
				id: "i",
				name: "n",
				placeholder: "p",
				type: .text,
				value: "v",
				disabled: true,
				required: true,
				accept: "image/*",
				multiple: true
			)
		)
		#expect(
			html == "<input id=\"i\" name=\"n\" type=\"text\" placeholder=\"p\" value=\"v\" disabled required accept=\"image/*\" multiple>",
			"got: \(html)"
		)
	}

	@Test("an arbitrary attribute appends after the typed bag")
	func inputArbitraryAttribute() {
		let html = markup(Input(attributes: [("data-x", "1")]))
		#expect(html == "<input type=\"text\" data-x=\"1\">", "got: \(html)")
	}

	@Test("a duplicate arbitrary key folds first-wins")
	func inputDuplicateKeyFoldsFirstWins() {
		let html = markup(Input(attributes: [("data-x", "1"), ("data-x", "2")]))
		#expect(html == "<input type=\"text\" data-x=\"1\">", "got: \(html)")
		#expect(!html.contains("data-x=\"2\""), "the later duplicate must not ship: \(html)")
	}

	@Test("input is a void element with no closing tag")
	func inputIsVoid() {
		let html = markup(Input(id: "i"))
		#expect(html == "<input id=\"i\" type=\"text\">", "got: \(html)")
		#expect(!html.contains("</input>"), "no closing tag: \(html)")
	}

	@Test("input escapes its attribute values")
	func inputEscaping() {
		let html = markup(Input(placeholder: "a\"b", value: "<x>", accept: "a&b"))
		#expect(
			html == "<input type=\"text\" placeholder=\"a&quot;b\" value=\"&lt;x&gt;\" accept=\"a&amp;b\">",
			"got: \(html)"
		)
	}

	// MARK: - Select

	@Test("select emits options with value and selected")
	func selectSelected() {
		let html = markup(
			Select(
				options: [SelectOption(value: "a", label: "A"), SelectOption(value: "b", label: "B")],
				selected: "b"
			)
		)
		#expect(
			html == "<select><option value=\"a\">A</option><option value=\"b\" selected>B</option></select>",
			"got: \(html)"
		)
	}

	@Test("select emits id, name, class before its options")
	func selectWithAttributes() {
		let html = markup(
			Select(
				id: "i",
				name: "n",
				options: [SelectOption(value: "a", label: "A")],
				class: "c"
			)
		)
		#expect(
			html == "<select id=\"i\" name=\"n\" class=\"c\"><option value=\"a\">A</option></select>",
			"got: \(html)"
		)
	}

	// MARK: - modifier contributions append after the base bag

	@Test("a modifier attribute appends after the primitive's own attributes")
	func modifierAppend() {
		let button = markup(Button("Go").attribute("data-z", "1"))
		#expect(button == "<button type=\"submit\" data-z=\"1\">Go</button>", "got: \(button)")

		let input = markup(Input().attribute("data-z", "1"))
		#expect(input == "<input type=\"text\" data-z=\"1\">", "got: \(input)")
	}

	// MARK: - the form's csrf field keeps its bytes on the explicit void path

	@Test("a form's csrf hidden input keeps its bytes")
	func formCSRFBytes() {
		let html = markup(Form(csrfToken: "tok") { Text("x") })
		#expect(
			html == "<form method=\"post\"><input type=\"hidden\" name=\"_csrf\" value=\"tok\">x</form>",
			"got: \(html)"
		)
	}

	@Test("input omits the type attribute when type is nil")
	func inputNoType() {
		let html = markup(Input(type: nil))
		#expect(html == "<input>", "got: \(html)")
	}
}
