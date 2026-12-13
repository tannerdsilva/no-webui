import Testing
import WebUI
import WebUIWire

// the class token a stack's gap rule is addressed by: step `2` is
// `var(--space-2)`, the `8px` the pre-B14 `spacing: Int` default spelled inline.
private let stackGapToken = Style([.gap(2)]).token.cssClass

// the typed doors on the form, link and table primitives, plus the layout
// class pins.
//
// every typed door is additive: the string spelling keeps rendering the bytes
// it always rendered, and these cases prove the typed spelling reaches the same
// bytes for the same input. the layout pins at the bottom record the class
// string each layout emits today, so a later slice cannot move them silently.

// MARK: - fixtures

/// a route with one capture: a form's `action` and a link's `href` both come
/// from `href`, never from a second spelling of the same path.
private struct PostPath: RoutePath {
	static let pattern = PathPattern("/posts/:id")
	let id: String
	var href: String { "/posts/\(id)" }
}

/// a route whose href is a script url — the sanitizer's own fixture.
private struct ScriptPath: RoutePath {
	static let pattern = PathPattern("/script")
	var href: String { "javascript:alert(1)" }
}

/// a composed view — the cell shape a caller hands the erased table door.
private struct ComposedCell: View {
	var body: some View { Emphasis("c") }
}

@Suite("typed primitives")
struct TypedPrimitivesTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	// MARK: - Form

	@Test("a typed form renders action, method and enctype from its values")
	func formTypedAttributes() {
		let html = markup(Form(to: PostPath(id: "7")) { Text("x") })
		#expect(
			html == "<form action=\"/posts/7\" method=\"post\" enctype=\"application/x-www-form-urlencoded\">x</form>",
			"got: \(html)"
		)
	}

	@Test("a typed form is byte-identical to the string form given the same enctype")
	func formTypedMatchesStringForm() {
		let typed = markup(Form(to: PostPath(id: "7"), method: .post, encoding: .multipart) { Text("x") })
		let string = markup(
			Form(action: "/posts/7", method: .post, enctype: FormEncoding.multipart.rawValue) { Text("x") }
		)
		#expect(typed == string, "typed: \(typed) string: \(string)")
		#expect(
			typed == "<form action=\"/posts/7\" method=\"post\" enctype=\"multipart/form-data\">x</form>",
			"got: \(typed)"
		)
	}

	@Test("the typed form's enctype is the only delta from a bare string form")
	func formTypedEnctypeDelta() {
		let bare = markup(Form(action: "/posts/7") { Text("x") })
		#expect(bare == "<form action=\"/posts/7\" method=\"post\">x</form>", "got: \(bare)")

		let typed = markup(Form(to: PostPath(id: "7")) { Text("x") })
		#expect(typed.contains(" enctype=\"application/x-www-form-urlencoded\""), "got: \(typed)")
		#expect(typed.replacingOccurrences(of: " enctype=\"application/x-www-form-urlencoded\"", with: "") == bare, "got: \(typed)")
	}

	@Test("a typed form keeps the csrf field ahead of its content")
	func formTypedCSRF() {
		let html = markup(
			Form(to: PostPath(id: "7"), method: .get, encoding: .plainText, csrfToken: "tok") { Text("x") }
		)
		#expect(
			html == "<form action=\"/posts/7\" method=\"get\" enctype=\"text/plain\"><input type=\"hidden\" name=\"_csrf\" value=\"tok\">x</form>",
			"got: \(html)"
		)
	}

	@Test("a script: route's action is neutralized")
	func formTypedSanitizesAction() {
		let html = markup(Form(to: ScriptPath()) { Text("x") })
		#expect(
			html == "<form method=\"post\" enctype=\"application/x-www-form-urlencoded\">x</form>",
			"got: \(html)"
		)
		#expect(!html.contains("javascript"), "got: \(html)")
	}

	// MARK: - Input

	@Test("an Int field's control is a number entry named by the field")
	func inputIntField() {
		let field = FormField<Int>("age")
		#expect(markup(Input(field)) == "<input id=\"\(field.idToken)\" name=\"age\" type=\"number\">")
	}

	@Test("a Password field's control is masked")
	func inputPasswordField() {
		let field = FormField<Password>("secret")
		#expect(markup(Input(field)) == "<input id=\"\(field.idToken)\" name=\"secret\" type=\"password\">")
	}

	@Test("a String field's control is a text entry")
	func inputStringField() {
		let field = FormField<String>("name")
		#expect(markup(Input(field)) == "<input id=\"\(field.idToken)\" name=\"name\" type=\"text\">")
	}

	@Test("a Bool field's control is a checkbox")
	func inputBoolField() {
		let field = FormField<Bool>("agree")
		#expect(markup(Input(field)) == "<input id=\"\(field.idToken)\" name=\"agree\" type=\"checkbox\">")
	}

	@Test("the typed control carries placeholder, value, required and accept")
	func inputTypedAttributes() {
		let field = FormField<String>("doc")
		let html = markup(
			Input(
				field,
				placeholder: "p",
				value: "v",
				required: true,
				accept: [.pdf, .png]
			)
		)
		#expect(
			html == "<input id=\"\(field.idToken)\" name=\"doc\" type=\"text\" placeholder=\"p\" value=\"v\" required accept=\"application/pdf,image/png\">",
			"got: \(html)"
		)
	}

	@Test("an explicit InputType overrides the field's kind")
	func inputTypeOverride() {
		let field = FormField<String>("phone")
		#expect(markup(Input(field, type: .tel)) == "<input id=\"\(field.idToken)\" name=\"phone\" type=\"tel\">")
	}

	@Test("a typed field decodes what its own control posts")
	func inputFieldRoundTrip() {
		let age = FormField<Int>("age")
		#expect(age.decode("42") == 42)
		#expect(age.decode("nope") == nil)
	}

	// MARK: - Label

	@Test("a label names its field")
	func labelForField() {
		let field = FormField<Int>("age")
		#expect(markup(Label("Age", for: field)) == "<label for=\"\(field.idToken)\">Age</label>")
	}

	@Test("a label for a field keeps the string door's class order")
	func labelForFieldClass() {
		let field = FormField<Int>("age")
		#expect(
			markup(Label("Age", for: field, class: "lbl"))
				== "<label for=\"\(field.idToken)\" class=\"lbl\">Age</label>"
		)
	}

	// MARK: - Link

	@Test("a link to an anchor renders its fragment")
	func linkToAnchor() {
		#expect(markup(Link("Intro", to: AnchorTarget("intro"))) == "<a href=\"#intro\">Intro</a>")
	}

	@Test("a link to a route renders its href")
	func linkToRoute() {
		#expect(markup(Link("Post", to: PostPath(id: "7"))) == "<a href=\"/posts/7\">Post</a>")
	}

	@Test("a javascript: route is refused and the text renders alone")
	func linkToScriptRoute() {
		let html = markup(Link("x", to: ScriptPath()))
		#expect(html == "x", "got: \(html)")
		#expect(!html.contains("<a"), "got: \(html)")
	}

	@Test("a javascript: slug stays a fragment and the sanitizer strips control characters")
	func linkSlugNeutralized() {
		// the slug is spelled `#` + slug, so it can only ever be a fragment of this
		// page — and the `href` door still normalizes it exactly as it does every
		// other destination, here dropping the tab a browser would ignore.
		let html = markup(Link("x", to: AnchorTarget("java\tscript:alert(1)")))
		#expect(html == "<a href=\"#javascript:alert(1)\">x</a>", "got: \(html)")
		#expect(html.contains("href=\"#"), "got: \(html)")
	}

	@Test("a slug cannot break out of the href attribute")
	func linkSlugEscaped() {
		// the slug's own quotes are escaped, so the whole slug stays one attribute
		// value: the emitted tag has exactly the two quotes that delimit `href`.
		let html = markup(Link("x", to: AnchorTarget("\" onclick=\"alert(1)")))
		#expect(html == "<a href=\"#&quot; onclick=&quot;alert(1)\">x</a>", "got: \(html)")
		#expect(html.filter { $0 == "\"" }.count == 2, "got: \(html)")
	}

	// MARK: - Table

	@Test("a [ViewNode] table renders the bytes the erased table rendered")
	func tableNodeRowsParity() {
		let erased = Table(headers: ["k", "v"], rows: [[Text("a"), Text("1")], [Text("b"), Text("2")]])
		let nodes = Table(
			headers: ["k", "v"],
			rows: [[Text("a").viewNode, Text("1").viewNode], [Text("b").viewNode, Text("2").viewNode]]
		)
		#expect(erased.markup.html == nodes.markup.html, "erased: \(erased.markup.html) nodes: \(nodes.markup.html)")
		#expect(
			nodes.markup.html == "<table><thead><tr><th>k</th><th>v</th></tr></thead><tbody><tr><td>a</td><td>1</td></tr><tr><td>b</td><td>2</td></tr></tbody></table>",
			"got: \(nodes.markup.html)"
		)
	}

	@Test("a [ViewNode] table keeps the class and the empty-header shape")
	func tableNodeRowsShapes() {
		let bare = Table(headers: [], rows: [[Text("x").viewNode]])
		#expect(bare.markup.html == "<table><tbody><tr><td>x</td></tr></tbody></table>", "got: \(bare.markup.html)")

		let classed = Table(headers: ["h"], rows: [[Text("x").viewNode]], class: "t")
		#expect(
			classed.markup.html == "<table class=\"t\"><thead><tr><th>h</th></tr></thead><tbody><tr><td>x</td></tr></tbody></table>",
			"got: \(classed.markup.html)"
		)
	}

	@Test("an arena-backed cell renders the same bytes through either table door")
	func tableNodeRowsArenaCell() {
		let erased = Table(
			headers: ["h"],
			rows: [[Text("t") as any View, Div(class: "c") { Text("d") } as any View]]
		)
		let nodes = Table(headers: ["h"], rows: [[Text("t").viewNode, Div(class: "c") { Text("d") }.viewNode]])
		#expect(erased.markup.html == nodes.markup.html, "erased: \(erased.markup.html) nodes: \(nodes.markup.html)")
		#expect(
			nodes.markup.html == "<table><thead><tr><th>h</th></tr></thead><tbody><tr><td>t</td><td><div class=\"c\">d</div></td></tr></tbody></table>",
			"got: \(nodes.markup.html)"
		)
	}

	@Test("a composed cell renders the same bytes through either table door")
	func tableNodeRowsComposedCell() {
		let erased = Table(headers: [], rows: [[ComposedCell() as any View]])
		let nodes = Table(headers: [], rows: [[ComposedCell().viewNode]])
		#expect(erased.markup.html == nodes.markup.html, "erased: \(erased.markup.html) nodes: \(nodes.markup.html)")
		#expect(
			erased.markup.html == "<table><tbody><tr><td><em>c</em></td></tr></tbody></table>",
			"got: \(erased.markup.html)"
		)
	}

	// MARK: - layout class pins

	// the layout primitives emit their class string as a compile-time literal and,
	// for the stacks, one `w-…` token naming the gap rule. these pins record the
	// exact string each one emits, so a later slice that moves them onto a
	// declared token proves the bytes did not move with it.

	@Test("vstack pins its class and its gap token")
	func vstackClassPin() {
		#expect(markup(VStack { Text("x") }) == "<div class=\"vstack align-flex-start \(stackGapToken)\">\nx\n</div>")
		#expect(markup(VStack(alignment: .trailing) { Text("x") })
			== "<div class=\"vstack align-flex-end \(stackGapToken)\">\nx\n</div>")
	}

	@Test("hstack pins its class and its gap token")
	func hstackClassPin() {
		#expect(markup(HStack { Text("x") }) == "<div class=\"hstack align-center \(stackGapToken)\">\nx\n</div>")
	}

	@Test("zstack pins its class and placement")
	func zstackClassPin() {
		#expect(
			markup(ZStack { Text("x") })
				== "<div class=\"zstack\" style=\"display:grid;place-items:center center;\">\nx\n</div>"
		)
	}

	@Test("scrollview pins its class")
	func scrollViewClassPin() {
		#expect(markup(ScrollView { Text("x") }) == "<div class=\"scrollview\">\nx\n</div>")
	}

	@Test("grid pins its class and track template")
	func gridClassPin() {
		#expect(
			markup(Grid { Text("x") })
				== "<div class=\"grid\" style=\"display:grid;grid-template-columns:repeat(2, 1fr);gap:16px;\">\nx\n</div>"
		)
	}

	@Test("each pinned layout class is the rule LayoutStyles declares")
	func layoutClassTokens() {
		#expect(LayoutStyles.vstack.selector == ".vstack")
		#expect(LayoutStyles.hstack.selector == ".hstack")
		#expect(LayoutStyles.zstack.selector == ".zstack")
		#expect(LayoutStyles.scrollview.selector == ".scrollview")
		#expect(LayoutStyles.grid.selector == ".grid")
	}
}
