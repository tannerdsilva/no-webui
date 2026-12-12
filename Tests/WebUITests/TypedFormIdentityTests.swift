import Testing
import WebUI
import WebUIWire

// the hybrid form-field identity.
//
// `FormField<Value>` is a `DOMTarget` whose token is its declaration site: the
// posted `name=` stays readable — it is the one spelling a password manager and
// a browser's autofill heuristics read — while the `id=` / `for=` pair is an
// obfuscated `i-<8 base36>` folded from `(#fileID, #line, wireName)`.
// `.obfuscated(_:)` is the opt-in second half: an `f-<8 base36>` wire name for
// a form the framework composes itself, where there is no autofill to serve.
//
// the pinned literals below are the contract. the mint is `StyleHash` (fnv-1a,
// `0xff`-terminated, no per-process seed), which is what lets a host server and
// an embedded wasm island agree on a field's id, so a change to any byte here
// is a change to the wire.

@Suite("typed form identity")
struct TypedFormIdentityTests {

	// MARK: - helpers

	/// one view's served html, through the arena the server uses.
	private func markup(_ view: some View) -> String { view.markup.html }

	/// one declaration site, called twice: the identity comes from this body,
	/// so both calls mint the same field.
	private func declaredEmail() -> FormField<String> { FormField("email") }

	/// one obfuscated declaration site, called twice.
	private func declaredNote() -> FormField<String> { FormField<String>.obfuscated("internal-note") }

	// MARK: - the hybrid contract

	@Test("a field's identity is its declaration site, not its text")
	func identityIsTheDeclarationSite() {
		let first = declaredEmail()
		let second = declaredEmail()
		#expect(first == second, "one declaration site mints one field")
		#expect(first.token == second.token)
		#expect(first.wireName == "email")

		// two adjacent declarations of the same text are two controls: the
		// `#line` default is what tells them apart, and both still post `email`.
		let one = FormField<String>("email")
		let two = FormField<String>("email")
		#expect(one.idToken != two.idToken)
		#expect(one.wireName == two.wireName)
	}

	@Test("two files that post the same name mint distinct dom ids")
	func twoFilesSeparateTheDOMID() {
		let alpha = FormField<String>("email", file: "Alpha/Form.swift", line: 12)
		let beta = FormField<String>("email", file: "Beta/Form.swift", line: 12)
		#expect(alpha.wireName == beta.wireName, "the posted name is the same field name")
		#expect(alpha.wireName == "email")
		#expect(alpha.token != beta.token)
		#expect(alpha.idToken != beta.idToken, "the dom ids cannot collide")
	}

	@Test("one file separates two lines")
	func oneFileSeparatesByLine() {
		let first = FormField<String>("email", file: "Alpha/Form.swift", line: 12)
		let second = FormField<String>("email", file: "Alpha/Form.swift", line: 13)
		#expect(first.wireName == second.wireName)
		#expect(first.idToken != second.idToken)
	}

	@Test("the dom id is the pinned i- plus eight base36 spelling")
	func theDOMIDIsAPinnedIBase36() {
		let field = FormField<String>("email", file: "WebUIWire/Form.swift", line: 12)
		#expect(field.idToken == "i-1p47dmyk")
		#expect(field.idToken.count == 10)
		let suffix = String(field.idToken.dropFirst(2))
		#expect(suffix.count == 8)
		#expect(suffix.allSatisfy { "0123456789abcdefghijklmnopqrstuvwxyz".contains($0) })
	}

	@Test("the obfuscated id pairs an input with its label while the name stays readable")
	func theHybridPairRenders() {
		let field = FormField<EmailAddress>("email", file: "WebUIWire/Form.swift", line: 12)
		let input = markup(Input(id: field.idToken, name: field.wireName, type: .email))
		let label = markup(Label("Email", for: field))
		#expect(input.contains("id=\"i-1p47dmyk\""), "got: \(input)")
		#expect(input.contains("name=\"email\""), "got: \(input)")
		#expect(label == "<label for=\"i-1p47dmyk\">Email</label>", "got: \(label)")
	}

	@Test("a field reaches the attribute door as a dom target")
	func aFieldRendersThroughTheDOMTargetDoor() {
		let field = FormField<Int>("age")
		let html = markup(Element(.div, [.id(field), .name(field.wireName)]))
		#expect(html == "<div id=\"\(field.idToken)\" name=\"age\"></div>", "got: \(html)")
		#expect(html.contains("id=\"i-"), "the dom id is obfuscated")
		#expect(html.contains("name=\"age\""), "the posted name is readable")
	}

	// MARK: - the obfuscated door

	@Test("an obfuscated field posts f- plus eight base36, never its key")
	func obfuscatedWireName() {
		let field = FormField<String>.obfuscated("internal-note", file: "WebUIWire/Form.swift", line: 12)
		#expect(field.wireName == "f-05uvjpzo")
		#expect(field.wireName.count == 10)
		#expect(!field.wireName.contains("internal"), "the key never reaches the wire")
		#expect(field.idToken.hasPrefix("i-"), "the dom id is still the i- mint")
		#expect(field.token.domID == field.idToken)

		// the same key one line down is a different field, and posting a
		// different key on the same line is too.
		let nextLine = FormField<String>.obfuscated("internal-note", file: "WebUIWire/Form.swift", line: 13)
		#expect(nextLine.wireName != field.wireName)
		#expect(nextLine.idToken != field.idToken)
		let otherKey = FormField<String>.obfuscated("internal-other", file: "WebUIWire/Form.swift", line: 12)
		#expect(otherKey.wireName != field.wireName)
	}

	@Test("an obfuscated field is stable, decodes, and renders its minted name")
	func obfuscatedFieldRoundTrip() {
		let first = declaredNote()
		let second = declaredNote()
		#expect(first == second, "one declaration site mints one field")
		#expect(first.wireName.hasPrefix("f-"))

		let field = FormField<Int>.obfuscated("row-count", file: "WebUIWire/Form.swift", line: 40)
		#expect(field.inputKind == .number)
		#expect(field.decode("7") == 7)
		#expect(field.decode(FormValues([field.wireName: ["7"]])) == 7)
		let html = markup(Input(field))
		#expect(html.contains("name=\"\(field.wireName)\""), "got: \(html)")
		#expect(!html.contains("row-count"), "got: \(html)")
	}

	// MARK: - the FieldID bridge

	@Test("FieldID is a dom target that still renders its readable id")
	func fieldIDBridgesToDOMTarget() {
		let field = FieldID(String("cat-name-input"))
		#expect(field.idToken == "cat-name-input", "every existing door renders this id")
		#expect(field.token.domID.hasPrefix("i-"))
		#expect(field.token == MintedDOMTarget("cat-name-input").token, "one mint for one string")
		#expect(markup(Element(.div, [.id(field)])) == "<div id=\"cat-name-input\"></div>")
		#expect(markup(Input(field: field)).contains("id=\"cat-name-input\""))
	}

	@Test("a field token is domain-separated from a bare mint of its text")
	func fieldTokenIsDomainSeparated() {
		#expect(FormField<String>("email", file: "x", line: 0).token != MintedDOMTarget("email").token)
	}
}
