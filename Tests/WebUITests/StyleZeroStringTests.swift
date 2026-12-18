import Testing
import WebUIWire

// B06: the declaration type is a closed sum, not a `(String, String)` pair.
//
// the slice's risk is the token: `Style`'s class name is a content hash, and the
// convention it was minted under is four *terminated* segments per declaration
// (`property`, `:`, `value`, `;`, each closed by one `0xff`). a byte fold that
// drifts by one byte changes every `w-…` class in every served document, so the
// values below were recorded from the string-backed implementation before the
// rewrite and are pinned here: they are the parity proof, not a snapshot of the
// new code.
//
// (recorded pre-change, 2026-12: `.padding(4)` w-pinq9752, `.color(.primary)`
// w-2bc5aof9, `.background(.backgroundRaised)` w-knaxeh9u, `[.display(.flex),
// .gap(2)]` w-auamsxwp, the scoped-branch style w-254ioi5t.)

/// render a declaration through the byte sink.
private func bytes(_ declaration: StyleDecl) -> [UInt8] {
	var bytes: [UInt8] = []
	declaration.writeCSS(into: &bytes)
	return bytes
}

/// the declaration's css text, through the byte sink.
private func text(_ declaration: StyleDecl) -> String {
	String(decoding: bytes(declaration), as: UTF8.self)
}

/// the css text of a whole sheet, through the compiler's byte sink.
private func sheet(_ styles: [Style]) -> String {
	var bytes: [UInt8] = []
	_ = StyleCompiler.write(styles, into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

@Suite("style zero string")
struct StyleZeroStringTests {

	// MARK: - the layout budget

	@Test("a declaration is one word: the payload, the tag, nothing else")
	func declarationFitsTheStride() {
		#expect(MemoryLayout<StyleDecl>.stride <= 24, "stride was \(MemoryLayout<StyleDecl>.stride)")
		// the payload is one machine word (a length, an array reference, a token)
		// plus the case tag: a stored `String` needs sixteen bytes of payload, and
		// no case has that much room at this size.
		#expect(MemoryLayout<StyleDecl>.size <= 17, "size was \(MemoryLayout<StyleDecl>.size)")
		// the two text-carrying length cases are indirect, which is what keeps a
		// length one word wide and therefore a declaration one word wide.
		#expect(MemoryLayout<CSSLength>.stride == 16)
		#expect(MemoryLayout<CSSLength>.size == 9)
	}

	// MARK: - the recorded class tokens

	@Test("the recorded class tokens are unchanged")
	func recordedTokens() {
		#expect(Style([.padding(4)]).token.cssClass == "w-pinq9752")
		#expect(Style([.color(.primary)]).token.cssClass == "w-2bc5aof9")
		#expect(Style([.background(.backgroundRaised)]).token.cssClass == "w-knaxeh9u")
		#expect(Style([.display(.flex), .gap(2)]).token.cssClass == "w-auamsxwp")

		// a sample across the value kinds, recorded the same way.
		#expect(Style([.border(.hairline, color: .border)]).token.cssClass == "w-1lrw5dva")
		#expect(Style([.flex(.fill)]).token.cssClass == "w-kr9p54h6")
		#expect(Style([.shadow()]).token.cssClass == "w-r3huzk9a")
		// the two text-carrying length cases: a token reference and a custom text.
		#expect(Style([.width(.var(CSSVariable("--ws-depth")))]).token.cssClass == "w-0gqnftiu")
		#expect(
			Style([.width(.custom("40vh")), .blur(.custom("blur(2px)"))]).token.cssClass == "w-cx5jxqep"
		)
	}

	@Test("the scoped branch style's token and sheet are unchanged")
	func recordedBranchedStyle() {
		let style = Style(
			[.color(.text), .padding(4)],
			branches: [
				.state(.hover),
				.media("(max-width: 600px)"),
				.scoped(.child(.tag("span")), declarations: [.display(.block), .margin(1)]),
			]
		)
		#expect(style.token.cssClass == "w-254ioi5t")
		#expect(
			sheet([style])
				== "@layer webui, webui.utilities, host;@layer host{.w-254ioi5t{color:var(--color-text);padding:var(--space-4);}"
					+ ".w-254ioi5t:hover{color:var(--color-text);padding:var(--space-4);}"
					+ "@media (max-width: 600px){.w-254ioi5t{color:var(--color-text);padding:var(--space-4);}}"
					+ ".w-254ioi5t>span{display:block;margin:var(--space-1);}}"
		)
	}

	@Test("the runtime-minted custom property keeps its recorded token")
	func recordedStyleVar() {
		// the declaration site is spelled explicitly, so the minted name is the
		// same in every process and this pin means what it says.
		let variable = StyleVar<Space>("gutter", file: "b06", line: 7)
		let declaration = StyleDecl.set(variable, 4)
		#expect(declaration.property == variable.cssName)
		#expect(declaration.value == "var(--space-4)")
		#expect(Style([declaration]).token.cssClass == "w-gyseukc1")
	}

	@Test("a raw declaration keeps its recorded token")
	func recordedRawDoor() {
		let declaration = StyleDecl.raw(.custom("margin-inline-end"), "auto")
		#expect(declaration.property == "margin-inline-end")
		#expect(declaration.value == "auto")
		#expect(Style([declaration]).token.cssClass == "w-jaor2b7v")

		let mixed = StyleDecl.raw(.backgroundColor, "color-mix(in srgb, red 40%, blue)")
		#expect(Style([mixed]).token.cssClass == "w-fqq2g2ku")
	}

	// MARK: - the two hash doors agree

	@Test("the byte fold is the four terminated segments the string fold used")
	func writeHashMatchesTheStringFold() {
		let samples: [StyleDecl] = [
			.padding(4),
			.color(.primary),
			.border(.hairline, color: .border),
			.shadow(x: 0, y: 2, blur: 8, color: .danger),
			.transform(.translate(.percent(-50), .percent(-50))),
			.opacity(2),
			.width(.custom("calc(100% - var(--space-4))")),
			.fontSize(.xxl),
			.set(StyleVar<Space>("gutter", file: "b06", line: 7), 4),
		]
		for declaration in samples {
			var typed = StyleHash()
			declaration.writeHash(into: &typed)

			var stringDoor = StyleHash()
			stringDoor.combine(declaration.property)
			stringDoor.combine(":")
			stringDoor.combine(declaration.value)
			stringDoor.combine(";")

			#expect(typed.state == stringDoor.state, "the fold diverged for \(declaration.property)")
		}
	}

	// MARK: - the byte sink and the projections

	@Test("writeCSS is the canonical property:value; text")
	func cssBytesAreCanonical() {
		let pairs: [(StyleDecl, String)] = [
			(.padding(4), "padding:var(--space-4);"),
			(.margin(.top, 2), "margin-top:var(--space-2);"),
			(.display(.flex), "display:flex;"),
			(.gap(7), "gap:calc(var(--space-1) * 7);"),
			(.width(.percent(100)), "width:100%;"),
			(.border(.hairline, color: .border), "border:var(--border-width) solid var(--color-border);"),
			(.shadow(x: 0, y: 1, blur: 2, color: .borderStrong), "box-shadow:0px 1px 2px var(--color-border-strong);"),
			(.transform(.translate(.percent(-50), .percent(-50))), "transform:translate(-50%, -50%);"),
			(.clipPath(.inset(round: .full)), "clip-path:inset(0 round var(--radius-full));"),
			(.blur(.rem(1)), "filter:blur(1rem);"),
			(.opacity(4), "opacity:1;"),
			(.rotate(90), "rotate:90deg;"),
			(.scale(1.5), "scale:1.5;"),
			(.flex(.fill), "flex:1 1 0%;"),
			(.flexShrink(2), "flex-shrink:2;"),
			(.outline(.solid(.hairline, .primary)), "outline:var(--border-width) solid var(--color-primary-500);"),
			(.lineClamp(3), "-webkit-line-clamp:3;"),
			(.fontSize(.xs), "font-size:var(--font-size-xs);"),
			(.cornerRadius(.md), "border-radius:var(--radius-md);"),
			(.lineHeight(1.5), "line-height:1.5;"),
			(.borderColor(.border), "border-color:var(--color-border);"),
			(.textTransform(.uppercase), "text-transform:uppercase;"),
			(.letterSpacing(.em(0.05)), "letter-spacing:0.05em;"),
			(.boxSizing(.contentBox), "box-sizing:content-box;"),
			(
				.gridTemplateColumns(GridTemplate([.auto, .minmax(.px(120), .fr(1)), .repeatCount(2, .percent(25))])),
				"grid-template-columns:auto minmax(120px,1fr) repeat(2,25%);"
			),
			(.margin(.top, CSSLength.px(8)), "margin-top:8px;"),
			(.padding(.bottom, CSSLength.rem(1.5)), "padding-bottom:1.5rem;"),
		]
		for (declaration, expected) in pairs {
			#expect(text(declaration) == expected)
			// the projection is the sink's own bytes, so the two doors cannot drift.
			#expect(declaration.property + ":" + declaration.value + ";" == expected)
		}
	}

	@Test("the audited doors write the property their value names")
	func auditedDoors() {
		let custom = StyleDecl.raw(.custom("--brand"), "var(--color-primary-500)")
		#expect(text(custom) == "--brand:var(--color-primary-500);")

		let variable = StyleVar<Space>("gutter", file: "b06", line: 11)
		#expect(text(.set(variable, 4)) == "\(variable.cssName):var(--space-4);")
	}

	// MARK: - overriding

	@Test("an override replaces in place and appends what the style lacks")
	func overridingKeepsOrder() {
		let base = Style([.display(.flex), .gap(2), .padding(4)])
		let replaced = base.overriding(.gap(6))
		#expect(replaced.declarations.map { $0.property } == ["display", "gap", "padding"], "the slot moved")
		#expect(replaced.declarations[1].value == "var(--space-6)")
		#expect(replaced.token != base.token, "the override is content, so the token moves")

		let appended = base.overriding(.color(.primary))
		#expect(appended.declarations.map { $0.property } == ["display", "gap", "padding", "color"])
		#expect(appended.declarations.count == 4)

		// branches ride along untouched.
		let branched = Style([.display(.flex), .gap(2)], branches: [.state(.hover)])
		let overriddenBranch = branched.overriding(.gap(6))
		#expect(overriddenBranch.branches == branched.branches)
		#expect(overriddenBranch.declarations.map { $0.property } == ["display", "gap"])

		// the same override twice is the same style, so two elements still share
		// one rule.
		#expect(base.overriding(.gap(6)).token == replaced.token)
	}

	@Test("an override matches by css property, not by case identity")
	func overridingMatchesByName() {
		let base = Style([.display(.flex), .gap(2)])
		// a raw declaration names the same property, so it replaces it in place
		// rather than stacking a second `gap` after the first.
		let raw = StyleDecl.raw(.gap, "var(--space-6)")
		let overridden = base.overriding(raw)
		#expect(overridden.declarations.count == 2)
		#expect(overridden.declarations[1].property == "gap")
		#expect(overridden.declarations[1].value == "var(--space-6)")
		#expect(overridden.token == Style([.display(.flex), raw]).token)
	}

	// MARK: - the property subscript

	@Test("the property subscript answers the typed declaration")
	func subscriptByProperty() {
		let style = Style([.display(.flex), .padding(4), .border(.hairline, color: .border)])
		#expect(style[property: .display]?.value == "flex")
		#expect(style[property: .padding]?.value == "var(--space-4)")
		#expect(style[property: .border]?.value == "var(--border-width) solid var(--color-border)")
		#expect(style[property: .color] == nil)
		// name identity: the closed case and a custom spelling of the same css
		// name are one property.
		#expect(style[property: .custom("border")]?.value == "var(--border-width) solid var(--color-border)")
		// and the typed projection agrees with the name.
		#expect(style[property: .display]?.cssProperty == .display)
	}

	// MARK: - the compiler and the manifest stream

	@Test("write and compile are one buffer, so their bytes agree")
	func compilerDoorsAgree() {
		let first = Style([.padding(4)])
		let second = Style([.display(.flex), .gap(2)])
		let styles = [first, second, first]

		var bytes: [UInt8] = []
		let ruleCount = StyleCompiler.write(styles, into: &bytes)
		#expect(ruleCount == 2, "one rule per distinct token")
		#expect(String(decoding: bytes, as: UTF8.self) == StyleCompiler.compile(styles).css)
		#expect(StyleCompiler.compile(styles).ruleCount == ruleCount)

		// an empty input appends nothing at all: no layer statement, no block.
		var empty: [UInt8] = []
		#expect(StyleCompiler.write([], into: &empty) == 0)
		#expect(empty.isEmpty)
		#expect(StyleCompiler.compile([]).css.isEmpty)
		#expect(StyleCompiler.compile([]).ruleCount == 0)

		// write appends rather than replacing.
		var appended: [UInt8] = Array("<before>".utf8)
		#expect(StyleCompiler.write([first], into: &appended) == 1)
		#expect(String(decoding: appended, as: UTF8.self) == "<before>" + StyleCompiler.compile([first]).css)
	}

	@Test("the manifest's compiled styles stream the same bytes it projects")
	func manifestStreamsItsSheet() {
		let styles = [Style([.padding(4)]), Style([.color(.primary)])]
		var manifest = DocumentManifest()
		manifest.record(styles: styles)
		manifest.compileStyles()

		var bytes: [UInt8] = []
		manifest.writeCompiledStyles(into: &bytes)
		#expect(String(decoding: bytes, as: UTF8.self) == manifest.compiledStyles.css)
		#expect(manifest.compiledStyles.css == StyleCompiler.compile(styles).css)
		#expect(manifest.compiledStyles.ruleCount == 2)

		// an empty manifest streams no bytes and reports no rules.
		let empty = DocumentManifest()
		var none: [UInt8] = []
		empty.writeCompiledStyles(into: &none)
		#expect(none.isEmpty)
		#expect(empty.compiledStyles.ruleCount == 0)
	}

	// MARK: - the scope byte door

	@Test("a scope's writeStyles is the compiler's bytes")
	func scopeWritesTheSameSheet() {
		var bytes: [UInt8] = []
		EmptyStyleScope.writeStyles(into: &bytes)
		#expect(bytes.isEmpty, "an empty scope ships no css")
	}
}
