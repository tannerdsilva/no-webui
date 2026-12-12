import Testing
import WebUI
import WebUIWire

// the closed `ElementAttribute` vocabulary.
//
// the three pre-existing suites (`ElementAttributeTests`, `AttributeVocabularyTests`,
// `AttributeMergeTests`) pin the string cases and the merge rules; this file pins
// the typed doors `T06` adds and the bytes they ship. every new door renders
// through the same `parsed()` -> `serializeAttr` path as the string cases, which
// is what makes the escaping assertions below a claim about shipped markup and
// not about a parallel emitter.

@Suite("closed element attribute")
struct ClosedElementAttributeTests {

	// MARK: - helpers

	/// the complete attribute text for one attribute: `serializeAttr` emits the
	/// leading space, so the joined form splices straight into an opening tag.
	private func text(_ attribute: ElementAttribute) -> String {
		attribute.parsed().map(serializeAttr).joined()
	}

	/// one view's served html, through the arena the server uses.
	private func markup(_ view: some View) -> String { view.markup.html }

	/// a style with one declaration: the token is derived, so the assertions
	/// below read it off the value instead of hard-coding a hash.
	private var style: Style { Style([.margin(CSSLength.px(4))]) }

	/// a sheet token declared by this test: `SheetClassToken` is the seam, so a
	/// token the design system does not own still proves the door.
	private struct TestSheetClass: SheetClassToken, Hashable {
		let cssClass: String
	}

	/// a style value whose css text is whatever the test says, including the
	/// three characters that would break an attribute.
	private struct PayloadValue: StyleValue, Hashable {
		let cssText: String
	}

	// MARK: - .styled

	@Test func styledEmitsTheClassAndNothingInline() {
		// the class is the whole attribute: a style's declarations live in the
		// sheet, addressed by the token, so `style=` must never appear.
		let html = markup(Element(.div, [.styled(style)]) { Text("x") })
		#expect(html == "<div class=\"\(style.token.cssClass)\">x</div>", "got: \(html)")
		#expect(!html.contains("style="), "no inline style attribute: \(html)")
		#expect(style.token.cssClass.hasPrefix("w-"), "the `w-` prefix is part of the token")
		#expect(style.token.cssClass.count == 10, "`w-` plus eight base36 digits")
	}

	@Test func styledSurvivesACompanionClass() {
		// the merge path folds two `class` entries by joining, which is the
		// reason `.styled` does not replace a caller's own classes.
		let forward = markup(Element(.div, [.class(ClassName("card")), .styled(style)]) { Text("x") })
		#expect(forward == "<div class=\"card \(style.token.cssClass)\">x</div>", "got: \(forward)")

		let reversed = markup(Element(.div, [.styled(style), .class(ClassName("card"))]) { Text("x") })
		#expect(reversed == "<div class=\"\(style.token.cssClass) card\">x</div>", "got: \(reversed)")

		// and with a sheet class in the bag too: three `class` entries, one
		// attribute, every token present once.
		let triple = markup(Element(.div, [
			.class(ClassName("card")),
			.styled(style),
			.sheetClass(TestSheetClass(cssClass: "stack")),
		]) { Text("x") })
		#expect(triple == "<div class=\"card \(style.token.cssClass) stack\">x</div>", "got: \(triple)")
	}

	@Test func styledIsAValue() {
		#expect(ElementAttribute.styled(style) == ElementAttribute.styled(style))
		#expect(ElementAttribute.styled(style) != ElementAttribute.styled(Style([.padding(CSSLength.px(4))])))
		#expect(Set([ElementAttribute.styled(style), .styled(style)]).count == 1)
	}

	// MARK: - .sheetClass

	@Test func sheetClassStoresTheResolvedToken() {
		#expect(text(.sheetClass(TestSheetClass(cssClass: "card"))) == " class=\"card\"")
		// the factory resolves `cssClass` and the case stores the `String`, so a
		// token carrying characters that must escape escapes at the render door.
		#expect(text(.sheetClass(TestSheetClass(cssClass: "a\"b<c&d"))) == " class=\"a&quot;b&lt;c&amp;d\"")
	}

	// MARK: - .id(DOMTarget)

	@Test func idMintsFromADOMTarget() {
		let minted = MintedDOMTarget("x")
		#expect(text(.id(minted)) == " id=\"\(minted.idToken)\"")
		#expect(minted.idToken.hasPrefix("i-"), "the default mint: `i-` plus base36")
		#expect(minted.idToken.count == 10, "`i-` plus eight base36 digits")
		#expect(minted.idToken == MintedDOMTarget("x").idToken, "deterministic across values")

		// a readable anchor renders its slug verbatim — it is the one dom id a
		// url fragment may name without decoding.
		#expect(text(.id(AnchorTarget("y"))) == " id=\"y\"")
		#expect(text(.id(AnchorTarget("typography"))) == " id=\"typography\"")
	}

	@Test func idFromADOMTargetStillEscapes() {
		#expect(text(.id(AnchorTarget("a&b"))) == " id=\"a&amp;b\"")
		#expect(text(.id(AnchorTarget("a\"b"))) == " id=\"a&quot;b\"")
	}

	// MARK: - .for(FormField)

	@Test func forNamesAFormField() {
		let password = FormField<Password>("password")
		// the label's reference is the field's minted id, so a label and the
		// control `Input(field)` renders name one identity.
		#expect(text(.for(password)) == " for=\"\(password.idToken)\"")

		let email = FormField<String>(wireName: "email")
		// the posted name stays readable: that is the one spelling autofill reads.
		#expect(text(.for(email)) == " for=\"\(email.idToken)\"")
		#expect(text(.name(email.wireName)) == " name=\"email\"")
	}

	@Test func forALabelPointsAtAField() {
		let field = FormField<String>("email")
		let html = markup(Element(.label, [.for(field)]) { Text("Email") })
		#expect(html == "<label for=\"\(field.idToken)\">Email</label>", "got: \(html)")
	}

	// MARK: - .inputType / .buttonType

	@Test func inputTypeIsTheClosedInputKind() {
		#expect(text(.inputType(.password)) == " type=\"password\"")
		#expect(text(.inputType(.text)) == " type=\"text\"")
		#expect(text(.inputType(.checkbox)) == " type=\"checkbox\"")
		#expect(text(.inputType(.number)) == " type=\"number\"")

		// every kind that IS a type token round-trips its raw value; `.textarea`
		// is the one that is an element, and the door traps on it by design.
		for kind in InputKind.allCases where kind != .textarea {
			#expect(text(.inputType(kind)) == " type=\"\(kind.rawValue)\"", "kind: \(kind)")
		}
	}

	@Test func buttonTypeIsTheButtonVocabulary() {
		#expect(text(.buttonType(.submit)) == " type=\"submit\"")
		#expect(text(.buttonType(.button)) == " type=\"button\"")
		#expect(text(.buttonType(.reset)) == " type=\"reset\"")
	}

	// MARK: - .inputmode / .autocomplete

	@Test func inputmodeIsTheClosedKeyboardVocabulary() {
		for mode in InputMode.allCases {
			#expect(text(.inputmode(mode)) == " inputmode=\"\(mode.rawValue)\"", "mode: \(mode)")
		}
		#expect(InputMode.allCases.count == 8)
	}

	@Test func autocompleteIsTheClosedAutofillVocabulary() {
		for token in Autocomplete.allCases {
			#expect(text(.autocomplete(token)) == " autocomplete=\"\(token.rawValue)\"", "token: \(token)")
		}
		#expect(text(.autocomplete(.email)) == " autocomplete=\"email\"")
		#expect(text(.autocomplete(.oneTimeCode)) == " autocomplete=\"one-time-code\"")
		#expect(text(.autocomplete(.currentPassword)) == " autocomplete=\"current-password\"")

		// the raw values are html tokens: lowercase, and hyphenated rather than
		// camel-cased — a browser matches them exactly.
		for token in Autocomplete.allCases {
			#expect(token.rawValue == token.rawValue.lowercased(), "token: \(token.rawValue)")
			#expect(!token.rawValue.contains("_"), "token: \(token.rawValue)")
		}
	}

	// MARK: - .rel / .target

	@Test func relPreservesTheGivenOrder() {
		#expect(text(.rel([.noopener, .noreferrer])) == " rel=\"noopener noreferrer\"")
		#expect(text(.rel([.noreferrer, .noopener])) == " rel=\"noreferrer noopener\"")
		#expect(text(.rel([.external, .nofollow, .tag])) == " rel=\"external nofollow tag\"")

		// one token, no separators; and an option set's own order is not the
		// order the caller named.
		#expect(text(.rel([.next])) == " rel=\"next\"")
		#expect(text(.rel([.search, .prev])) == " rel=\"search prev\"")

		// a combined option-set member resolves to its contained tokens in the
		// set's canonical order, inside the caller's position.
		#expect(text(.rel([.noopener.union(.noreferrer), .next])) == " rel=\"noopener noreferrer next\"")
	}

	@Test func targetIsTheClosedLinkTargetVocabulary() {
		#expect(text(.target(.blank)) == " target=\"_blank\"")
		#expect(text(.target(.parent)) == " target=\"_parent\"")
		#expect(text(.target(.top)) == " target=\"_top\"")
	}

	// MARK: - .data(DataKey, value)

	@Test func typedDataKeyComposesTheAttribute() {
		#expect(text(.data(DataKey<CSSLength>("depth"), CSSLength.px(4))) == " data-depth=\"4px\"")
		#expect(text(.data(DataKey<CSSLength>("depth"), .zero)) == " data-depth=\"0\"")
		#expect(text(.data(DataKey<SpaceToken>("gap"), SpaceToken.four)) == " data-gap=\"\(SpaceToken.four.cssText)\"")

		// the prefix is composed once, exactly as `View.data(_:_:)` treats it.
		#expect(text(.data(DataKey<CSSLength>("data-depth"), CSSLength.px(4))) == " data-depth=\"4px\"")
		#expect(DataKey<CSSLength>("depth").attributeName == "data-depth")
		#expect(DataKey<CSSLength>("data-depth").name == "depth")
	}

	@Test func typedDataKeyEscapesTheValue() {
		// a `StyleValue` is trusted to spell itself, not to be safe: the value
		// still escapes at the render door like every other value.
		#expect(text(.data(DataKey<PayloadValue>("payload"), PayloadValue(cssText: "a&b\"<c")))
			== " data-payload=\"a&amp;b&quot;&lt;c\"")
	}

	// MARK: - .unsafeCustom

	@Test func unsafeCustomEscapesItsValueAndRefusesAnUnrepresentableName() {
		#expect(text(.unsafeCustom(name: "x-foo", value: "a&b<c\"d")) == " x-foo=\"a&amp;b&lt;c&quot;d\"")

		// the name is held to the attribute-name grammar: a name carrying `&`,
		// `<`, a space or `=` would split or corrupt the tag, and escaping the
		// value cannot save it. such a name is refused (renders nothing).
		#expect(text(.unsafeCustom(name: "bad name", value: "v")) == "")
		#expect(text(.unsafeCustom(name: "x&y", value: "v")) == "")
		#expect(text(.unsafeCustom(name: "x<y", value: "v")) == "")
	}

	@Test func unsafeCustomCannotBreakOutOfTheAttribute() {
		let hostile = "\" onload=\"alert(1)"
		let rendered = text(.unsafeCustom(name: "x", value: hostile))

		#expect(rendered == " x=\"&quot; onload=&quot;alert(1)\"", "got: \(rendered)")
		// the payload cannot open a second attribute: the only two plain quotes
		// in the output are the ones the serializer wrote.
		#expect(!rendered.contains(" onload=\""), "no injected attribute: \(rendered)")
		#expect(rendered.components(separatedBy: "\"").count == 3, "one quoted pair: \(rendered)")

		// the same pair through the whole element path, so the claim is about
		// shipped markup and not only about the pair.
		let html = markup(Element(.div, [.unsafeCustom(name: "x", value: hostile)]) { Text("c") })
		#expect(html == "<div x=\"&quot; onload=&quot;alert(1)\">c</div>", "got: \(html)")
		#expect(!html.contains("onload=\"alert"), "no injected attribute: \(html)")

		// a tag-closing payload cannot leave the tag either.
		let closing = markup(Element(.div, [.unsafeCustom(name: "x", value: "><script>alert(1)</script>")]) { Text("c") })
		#expect(closing == "<div x=\"&gt;&lt;script&gt;alert(1)&lt;/script&gt;\">c</div>", "got: \(closing)")
		#expect(!closing.contains("<script>"), "no injected element: \(closing)")
	}

	@Test func unsafeCustomRefusesANameThatWouldSplitTheAttribute() {
		// a name carrying a space or `=` cannot be saved by escaping its value:
		// the space splits the tag into a second attribute, so
		// `.unsafeCustom(name: "x onmouseover=alert(1)", value: "y")` would ship
		// an executable handler. the door enforces the name grammar and refuses
		// rather than shipping it — and refuses rather than trapping, because a
		// server must not crash on a caller-derived key.
		for name in ["bad name", "x onmouseover=alert(1)", "x=y", "x>y", "1bad", ""] {
			let rendered = text(.unsafeCustom(name: name, value: "v"))
			#expect(rendered == "", "name \(name.debugDescription) must be refused, got: \(rendered)")
		}

		let html = markup(Element(.div, [.unsafeCustom(name: "x onmouseover=alert(1)", value: "y")]) { Text("c") })
		#expect(html == "<div>c</div>", "no injected handler: \(html)")
		#expect(!html.contains("onmouseover"), "no injected handler: \(html)")

		// a valid name still renders, escaped, exactly as before.
		#expect(text(.unsafeCustom(name: "x-foo", value: "a&b")) == " x-foo=\"a&amp;b\"")
	}

	// MARK: - the string cases still spell what they always spelled

	@Test func theStringDoorsAreUntouched() {
		// the typed doors are additive: a caller that has not migrated keeps the
		// exact bytes it had before this slice.
		#expect(text(.id("main")) == " id=\"main\"")
		#expect(text(.inputmode("numeric")) == " inputmode=\"numeric\"")
		#expect(text(.autocomplete("off")) == " autocomplete=\"off\"")
		#expect(text(.rel("noopener noreferrer")) == " rel=\"noopener noreferrer\"")
		#expect(text(.target("_blank")) == " target=\"_blank\"")
		#expect(text(.type("text")) == " type=\"text\"")
		#expect(text(.for("email")) == " for=\"email\"")
		#expect(text(.loading("lazy")) == " loading=\"lazy\"")
		#expect(text(.custom(name: "data-x", value: "v")) == " data-x=\"v\"")
	}
}
