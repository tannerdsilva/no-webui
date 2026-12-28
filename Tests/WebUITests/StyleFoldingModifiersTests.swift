import Testing
import WebUI
import WebUIDesignSystem

// the style modifiers.
//
// one declaration has two halves — the class token on the element, the rule in
// the sheet — and every test here pins both, because either half alone is a
// defect that renders: a class with no rule is an unstyled element, a rule no
// class names is dead bytes. the composition order in `ViewNode.styled(_:)` is
// what makes them arrive together, and the stacked-chain test is the one that
// proves a chain leaves both `w-…` classes standing, each with its own
// single-member rule: the composite `.styled` fold is deleted.

@Suite("style-folding modifiers")
struct StyleFoldingModifiersTests {

	// MARK: - helpers

	/// the page a body renders into, with the sheet its walk compiled.
	private static func page(_ body: ViewNode) -> (html: String, sheet: CompiledStyleSheet) {
		let document = WebUIDocument(
			body: body,
			title: "folding",
			includeRuntime: false,
			stylesheetURL: nil
		)
		return (document.markup.html, document.harvestedManifest.compiledStyles)
	}

	/// how many times `needle` occurs in `haystack`.
	private static func count(_ needle: String, in haystack: String) -> Int {
		haystack.components(separatedBy: needle).count - 1
	}

	/// the one class rule the compiler emits for `style`.
	private static func rule(_ style: Style) -> String {
		StyleCompiler.compile([style]).css
	}

	// MARK: - the composition rule

	@Test("a styled modifier puts the class on the element and the rule in the sheet")
	func paddingShips() {
		let style = Style([.padding(4)])
		let html = Div { Text("x") }.padding(4).markup.html

		// the attribute half: exactly the token, and nothing inline
		#expect(html == "<div class=\"\(style.token.cssClass)\">x</div>", "got: \(html)")
		#expect(!html.contains("style="), "an inline style survived: \(html)")
		#expect(!html.contains("padding"), "the declaration is still inline: \(html)")

		// the rule half: the document's walk harvested it into the host layer
		let page = Self.page(Div { Text("x") }.padding(4))
		#expect(Self.count("@layer host{", in: page.html) == 1, "expected one host block, got: \(page.html)")
		#expect(page.sheet.ruleCount == 1)
		#expect(page.sheet.css == Self.rule(style), "the sheet is not the compiled style: \(page.sheet.css)")
		#expect(page.sheet.css.contains(".\(style.token.cssClass){padding:var(--space-4);}"), "got: \(page.sheet.css)")
	}

	@Test("the catalog is second: it writes no bytes of its own")
	func catalogRendersNoBytes() {
		// the composition order is the whole contract. a catalog first would have
		// put the class on the scope node — which writes no bytes — and the element
		// would have rendered bare. a text node is the same question asked where the
		// answer is visible: content with no element keeps the settle path's bytes
		// (a span carrying the token), and the style still reaches the sheet.
		let style = Style([.padding(4)])
		let node = ViewNode.text("plain").styled(style)
		#expect(node.markup.html == "<span class=\"\(style.token.cssClass)\">plain</span>", "got: \(node.markup.html)")

		let page = Self.page(node)
		#expect(page.sheet.ruleCount == 1, "the rule was not harvested: \(page.sheet.css)")
		#expect(page.sheet.css.contains(style.token.cssClass))
		// the catalog itself is one node and zero bytes: the page carries the span
		// once, and nothing else was emitted for the rule
		#expect(Self.count("<span", in: page.html) == 1)
	}

	@Test("a styled modifier keeps the identity a control routes under")
	func styledKeepsStableID() {
		// the style attribute renders no wrapper of its own, so the stable id
		// has to travel past it: a control that settled a binding under `btn`
		// must still name `btn`.
		let styled = Div(id: "btn") { Text("x") }.padding(4)
		#expect(styled.stableID == "btn", "the styled attribute dropped the stable id")
		#expect(styled.markup.html.hasPrefix("<div id=\"btn\" class=\"w-"), "got: \(styled.markup.html)")
	}

	@Test("an attribute added after the styled modifier still ships the rule")
	func attributeAfterStyledKeepsRule() {
		// `styled` attaches the catalog as a SIBLING of the element, so a later
		// attribute settles into the element root rather than being wrapped
		// around the catalog. if it were wrapped, the closure would re-render
		// with no manifest and the class would ship with no rule behind it.
		let style = Style([.padding(4)])
		let node = Div { Text("x") }.styled(style).onClick { _ in .refresh }
		let page = Self.page(node)

		#expect(page.html.contains("class=\"\(style.token.cssClass)"), "class missing: \(page.html)")
		#expect(page.sheet.ruleCount == 1, "rule lost when an attribute followed the styled modifier: \(page.sheet.css)")
		#expect(page.sheet.css.contains(".\(style.token.cssClass){padding:var(--space-4);}"), "got: \(page.sheet.css)")
	}

	@Test("a catalog behind the raw-render wrapper still ships its rule")
	func rawRenderWrapperHarvests() {
		// the settle path wraps content whose root carries no element in a
		// `.rawRender` node. its closure used to render through the
		// non-harvesting door, so a catalog the wrapper hid reached no sheet:
		// the class shipped and the rule did not.
		let style = Style([.padding(4)])
		let target = ProbeTarget.section
		let body = ViewNode.styleScope([style], children: .element(tag: .div, children: .text("x")))
			.region(target)

		#expect(body.markup.html == "<div id=\"\(target.idToken)\">x</div>", "got: \(body.markup.html)")

		let page = Self.page(body)
		#expect(page.sheet.ruleCount == 1, "the wrapper lost the rule: \(page.sheet.css)")
		#expect(
			page.sheet.css.contains(".\(style.token.cssClass){padding:var(--space-4);}"),
			"got: \(page.sheet.css)"
		)
	}

	@Test("a bare styleScope root as the page body still harvests")
	func scopeRootHarvests() {
		// the documented `styleScope` door, used as the body root rather than as
		// a modifier: its rules must reach the sheet even though the node writes
		// no bytes of its own.
		let style = Style([.margin(CSSLength.px(4))])
		let body = ViewNode.styleScope([style], children: .element(tag: .div, attributes: [], children: .text("x")))
		let page = Self.page(body)

		#expect(page.sheet.ruleCount == 1, "a scope root lost its rule: \(page.sheet.css)")
		#expect(page.html.contains("<div>x</div>"), "got: \(page.html)")
	}

	// MARK: - dedupe

	@Test("a thousand identical styled elements emit exactly one rule")
	func identicalStylesEmitOneRule() {
		var rows: [ViewNode] = []
		rows.reserveCapacity(1_000)
		for index in 0..<1_000 {
			rows.append(Div { Text("row \(index)") }.padding(4))
		}
		let page = Self.page(ViewNode.group(rows))

		#expect(page.sheet.ruleCount == 1, "expected one rule for one style, got \(page.sheet.ruleCount)")
		#expect(Self.count("@layer host{", in: page.html) == 1)
		let token = Style([.padding(4)]).token.cssClass
		#expect(Self.count(".\(token){padding:var(--space-4);}", in: page.html) == 1, "the declaration shipped more than once")
		// every row still names the class: the dedupe is in the sheet, not in the markup
		#expect(Self.count("class=\"w-", in: page.html) == 1_000)
	}

	@Test("two different styles emit two rules")
	func differentStylesEmitTwoRules() {
		let padding = Style([.padding(4)])
		let color = Style([.backgroundColor(.primary)])
		let page = Self.page(ViewNode.group([
			Div { Text("one") }.padding(4),
			Div { Text("two") }.background(.primary),
		]))

		#expect(page.sheet.ruleCount == 2)
		#expect(page.html.contains(".\(padding.token.cssClass){"))
		#expect(page.html.contains(".\(color.token.cssClass){"))
	}

	// MARK: - the stacked chain

	@Test("a stacked chain is two single-member rules, and both ship")
	func stackedChainShipsTwoRules() {
		let padding = Style([.padding(4)])
		let color = Style([.backgroundColor(.primary)])
		let html = Div { Text("x") }.padding(4).background(.primary).markup.html

		// the fold is gone: both `w-…` classes stand, each with its own
		// single-member rule, and neither names a rule the sheet does not carry.
		#expect(
			html == "<div class=\"\(padding.token.cssClass) \(color.token.cssClass)\">x</div>",
			"got: \(html)"
		)

		let page = Self.page(Div { Text("x") }.padding(4).background(.primary))
		#expect(page.sheet.ruleCount == 2, "expected two rules: \(page.sheet.css)")
		#expect(
			page.sheet.css.contains(".\(padding.token.cssClass){padding:var(--space-4);}"),
			"got: \(page.sheet.css)"
		)
		#expect(
			page.sheet.css.contains(".\(color.token.cssClass){background-color:var(--color-primary-500);}"),
			"got: \(page.sheet.css)"
		)
	}

	@Test("a branch carries its own declarations: one style ships a media-only override")
	func scopedBranchCarriesItsOwnDeclarations() {
		let base = Style(
			[.padding(4)],
			branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])]
		)
		let sheet = StyleCompiler.compile([base])
		#expect(sheet.ruleCount == 1)
		#expect(sheet.css.contains(".\(base.token.cssClass){padding:var(--space-4);}"), "got: \(sheet.css)")
		// the branch ships its own declaration, not a restatement of the base
		#expect(
			sheet.css.contains("@media (max-width: 720px){.\(base.token.cssClass){padding:var(--space-2);}}"),
			"the branch did not carry its own declarations: \(sheet.css)"
		)
		#expect(Self.count("padding:var(--space-4)", in: sheet.css) == 1, "the base was restated: \(sheet.css)")

		// an override-only style (no base declarations) ships the query and no
		// empty `.<token>{}` rule
		let override = Style([], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])])
		let only = StyleCompiler.compile([override])
		#expect(only.ruleCount == 1, "the override shipped no rule: \(only.css)")
		#expect(!only.css.contains(".\(override.token.cssClass){}"), "an empty base rule shipped: \(only.css)")
		#expect(
			only.css.contains("@media (max-width: 720px){.\(override.token.cssClass){padding:var(--space-2);}}"),
			"got: \(only.css)"
		)

		// the declarations fold into the token: two deltas are two rules, so one
		// override can never be deduped into another
		let other = Style([], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(3)])])
		#expect(other.token != override.token)
		#expect(StyleCompiler.compile([override, other]).ruleCount == 2)
	}

	@Test("a branched style stacks: each style keeps its own rule")
	func branchedStyleStacks() {
		// a `:hover` branch applies to the declarations beside it, so the two
		// styles stand as two attributes and two rules; neither can absorb the
		// other's declarations without putting them under the branch.
		let hovered = Style([.backgroundColor(.primary)], branches: [.state(.hover)])
		let page = Self.page(Div { Text("x") }.styled(hovered).padding(4))
		#expect(page.sheet.ruleCount == 2, "expected two rules, got \(page.sheet.ruleCount)")
	}

	// MARK: - the escape hatch

	@Test("dynamicStyle still writes the inline attribute")
	func dynamicStyleStaysInline() {
		let html = Div { Text("x") }.dynamicStyle(.width, "37%").markup.html
		#expect(html == "<div style=\"width: 37%;\">x</div>", "got: \(html)")

		let page = Self.page(Div { Text("x") }.dynamicStyle(.width, "37%"))
		#expect(page.sheet.ruleCount == 0, "a per-instance value became a class: \(page.sheet.css)")
		#expect(!page.html.contains("@layer host"))
	}

	// MARK: - sheet classes

	@Test("sheetClass names a class the sheet already declares and harvests no rule")
	func sheetClassEmitsNoRule() {
		let html = Div { Text("x") }.sheetClass(ControlClass.button).markup.html
		#expect(html == "<div class=\"button\">x</div>", "got: \(html)")

		let page = Self.page(Div { Text("x") }.sheetClass(ControlClass.button))
		#expect(page.sheet.ruleCount == 0)
		#expect(!page.html.contains("@layer host"))
	}

	@Test("buttonStyle and controlSize contribute the sheet's own tokens")
	func controlDoors() {
		let button = Div { Text("x") }.buttonStyle(.primary).markup.html
		#expect(button == "<div class=\"button button--primary\">x</div>", "got: \(button)")

		let small = Div { Text("x") }.controlSize(.sm).markup.html
		#expect(small == "<div class=\"button--sm\">x</div>", "got: \(small)")

		// `.md` is the sheet's default and `.xl` declares no control rule: a class
		// no rule styles is the defect this vocabulary removed, so both emit none.
		#expect(Div { Text("x") }.controlSize(.md).markup.html == "<div>x</div>")
		#expect(Div { Text("x") }.controlSize(.xl).markup.html == "<div>x</div>")
	}

	// MARK: - catalogs

	@Test("styleScope emits every style the scope declares")
	func styleScopeEmitsEveryDeclaredStyle() {
		let page = Self.page(Div { Text("x") }.styleScope(ProbeScope.self))
		#expect(page.sheet.ruleCount == ProbeScope.allStyles.count, "got: \(page.sheet.css)")
		for style in ProbeScope.allStyles {
			#expect(page.html.contains(".\(style.token.cssClass){"), "a declared style is missing: \(page.sheet.css)")
		}
		// a catalog is the rules a subtree *might* address; it names no element
		#expect(page.html.contains("<div>x</div>"), "the catalog wrote a class: \(page.html)")
	}

	@Test("a list of styles is the same catalog door")
	func styleScopeList() {
		let styles = ProbeScope.allStyles
		let page = Self.page(Div { Text("x") }.styleScope(styles))
		#expect(page.sheet.ruleCount == styles.count)
	}

	@Test("region and anchor name the element the declaration minted")
	func identityDoors() {
		let region = Div { Text("x") }.region(ProbeTarget.section).markup.html
		#expect(region == "<div id=\"\(ProbeTarget.section.idToken)\">x</div>", "got: \(region)")

		let anchor = Div { Text("x") }.anchor(AnchorTarget("typography")).markup.html
		#expect(anchor == "<div id=\"typography\">x</div>", "got: \(anchor)")
	}

	// MARK: - the round-2 fold parity

	/// the sheet the scope's synthesized `writeStyles(into:)` writes.
	private static func foldedSheet() -> [UInt8] {
		var bytes: [UInt8] = []
		Round2Scope.writeStyles(into: &bytes)
		return bytes
	}

	/// the same sheet the runtime compiler writes.
	private static func runtimeSheet() -> [UInt8] {
		var bytes: [UInt8] = []
		StyleCompiler.write(Round2Scope.allStyles, into: &bytes)
		return bytes
	}

	@Test("the round-2 catalog's pre-folded bytes are StyleCompiler's bytes, byte for byte")
	func roundTwoCatalogBytesMatchTheRuntimeCompiler() {
		let folded = Self.foldedSheet()
		let runtime = Self.runtimeSheet()
		#expect(!folded.isEmpty, "the catalog shipped no bytes")
		#expect(folded == runtime, "the macro-folded sheet diverged from StyleCompiler.write")
		#expect(
			String(decoding: folded, as: UTF8.self) == StyleCompiler.compile(Round2Scope.allStyles).css,
			"the macro-folded sheet diverged from StyleCompiler.compile"
		)
		#expect(Round2Scope.allStyles.count == 12)
	}

	@Test("every round-2 factory's folded declaration is the declaration the real factory emits")
	func roundTwoFactoriesMatchTheRuntimeDeclarations() {
		// one member per round-2 vocabulary; the sheet carries its rule, so a
		// fold that dropped or mangled a declaration diverges here.
		let sheet = String(decoding: Self.foldedSheet(), as: UTF8.self)
		let expected = [
			"text-transform:uppercase;",
			"letter-spacing:0.05em;",
			"font-variant-numeric:tabular-nums;",
			"font:inherit;",
			"font-family:inherit;",
			"word-break:break-all;",
			"overflow-wrap:anywhere;",
			"text-overflow:ellipsis;",
			"text-decoration:underline;",
			"object-fit:cover;",
			"pointer-events:none;",
			"aspect-ratio:1.5;",
			"aspect-ratio:4/3;",
			"box-sizing:border-box;",
			"place-items:center;",
			"overflow-x:auto;",
			"overflow-y:hidden;",
			"overflow:hidden auto;",
			"grid-template-columns:repeat(auto-fit,minmax(min(220px, 100%),1fr));",
			"grid-template-columns:8px 1fr minmax(40px,2fr);",
			"gap:calc(var(--space-1) * 7);",
			"gap:var(--space-4);",
			"background-image:radial-gradient(120px 120px at 50% 0%, var(--color-primary-500) 100%, transparent);",
			"background-image:linear-gradient(135deg, var(--color-primary-500), #ffffff 100%);",
			"border:1px dashed var(--color-danger);",
			"border-top:var(--border-width) solid rgba(0, 0, 0, 0.1);",
			"box-shadow:0px 2px 8px var(--color-danger);",
			"box-shadow:inset 0px 2px 8px 2px rgba(0, 0, 0, 0.2);",
			"color:var(--color-primary-strong);",
		]
		for declaration in expected {
			#expect(sheet.contains(declaration), "the folded sheet is missing \(declaration): \(sheet)")
		}
	}

	@Test("every ColorToken role is in the macro's colour table")
	func colorTokenAllCasesAreFolded() {
		// the catalog names every `ColorToken.allCases` role; a role added to the
		// enum without a macro table row cannot reach the sheet, so this fails
		// until the table and this catalog are updated together.
		let sheet = String(decoding: Self.foldedSheet(), as: UTF8.self)
		for token in ColorToken.allCases {
			#expect(
				sheet.contains("var(\(token.cssVariable))"),
				"ColorToken.\(token.rawValue) fell out of the @StyleScope colour table"
			)
		}
		#expect(ColorToken.allCases.count == 30, "a ColorToken case was added or removed: update the macro's colour table")
	}

	// MARK: - the branch fold parity

	@Test("a branched catalog's pre-folded bytes are StyleCompiler's bytes, byte for byte")
	func branchCatalogBytesMatchTheRuntimeCompiler() {
		var folded: [UInt8] = []
		BranchScope.writeStyles(into: &folded)
		var runtime: [UInt8] = []
		StyleCompiler.write(BranchScope.allStyles, layer: .host, into: &runtime)
		#expect(!folded.isEmpty, "the branched catalog shipped no bytes")
		#expect(folded == runtime, "the macro-folded branched sheet diverged from StyleCompiler.write")
		#expect(
			String(decoding: folded, as: UTF8.self) == StyleCompiler.compile(BranchScope.allStyles).css,
			"the macro-folded branched sheet diverged from StyleCompiler.compile"
		)
		#expect(BranchScope.allStyles.count == 7)
		let css = String(decoding: folded, as: UTF8.self)
		for style in BranchScope.allStyles {
			#expect(css.contains("." + style.token.cssClass), "a declared style is missing: \(css)")
		}
	}

	@Test("a mixed scope folds its closed members and compiles only the runtime one")
	func mixedBranchScopePartitionsPerMember() {
		var bytes: [UInt8] = []
		MixedBranchScope.writeStyles(into: &bytes)
		var expected: [UInt8] = []
		StyleCompiler.write([MixedBranchScope.base, MixedBranchScope.hover], into: &expected)
		StyleCompiler.write([MixedBranchScope.runtime], into: &expected)
		#expect(!bytes.isEmpty, "the mixed scope shipped no bytes")
		#expect(bytes == expected, "the partitioned sheet is not the folded sheet plus the runtime sheet")
		let css = String(decoding: bytes, as: UTF8.self)
		for style in MixedBranchScope.allStyles {
			#expect(css.contains("." + style.token.cssClass), "a member's rule is missing: \(css)")
		}
		// a single `StyleCompiler.write(allStyles)` wraps every rule in one
		// `@layer host` block under one order statement; the partitioned sheet
		// is two complete sheets, so the wrapper repeats while the rules agree.
		#expect(Self.count("@layer host{", in: css) == 2, "expected one block per partition: \(css)")
		#expect(css.contains(":hover{"), "the folded branch rule is missing: \(css)")
	}
}

// MARK: - the round-2 catalog

/// a `@StyleScope` catalog that spells every round-2 `StyleDecl` factory and
/// every `ColorToken` role, so the compile-time fold is compared against
/// `StyleCompiler.write` over the whole vocabulary rather than a sample.
@StyleScope
enum Round2Scope {
	/// every role `ColorToken.allCases` names, plus the typed `CSSColor` door.
	static let colors = Style([
		.color(.primary), .color(.primarySoft), .color(.primaryStrong),
		.color(.primarySolid), .color(.onPrimarySolid), .color(.text),
		.color(.textMuted), .color(.textFaint), .color(.textSecondary),
		.color(.onColor), .color(.border), .color(.borderStrong),
		.color(.background), .color(.backgroundRaised), .color(.backgroundInset),
		.color(.backgroundSubtle), .color(.success), .color(.successSoft),
		.color(.successStrong), .color(.warning), .color(.warningSoft),
		.color(.warningStrong), .color(.danger), .color(.dangerSoft),
		.color(.dangerStrong), .color(.info), .color(.infoSoft),
		.color(.infoStrong), .color(.white), .color(.surface),
		.background(.token(.primary)),
		.backgroundColor(.hex("#a5b4fc")),
		.borderColor(.rgba(r: 16, g: 24, b: 40, a: 0.5)),
		.accentColor(.primaryStrong),
	])

	/// the round-2 typography and text-flow factories.
	static let typography = Style([
		.fontSize(.xs), .fontWeight(.semibold), .fontWeight(650), .fontFamily(.mono),
		.fontStyle(.italic), .textAlign(.center),
		.textTransform(.uppercase), .letterSpacing(.em(0.05)), .fontVariantNumeric(.tabularNums),
		.fontInherit(), .fontFamilyInherit(), .wordBreak(.breakAll),
		.overflowWrap(.anywhere), .textOverflow(.ellipsis), .textDecoration(.underline),
		.lineHeight(1.4), .whiteSpace(.nowrap),
	])

	/// the round-2 layout factories: grids, place-items, the explicit space step.
	static let layout = Style([
		.display(.grid), .gridColumns(.adaptive(minimum: 220)), .placeItems(.center),
		.gap(Space(7)), .overflowX(.auto), .overflowY(.hidden), .overflow(x: .hidden, y: .auto),
	])

	/// the adaptive fill tile and a track list.
	static let tracks = Style([
		.gridColumns(.adaptive(minimum: 180, maximum: 1.5, fill: true)), .gap(Space(4)),
	])
	static let trackList = Style([
		.gridTemplateColumns(GridTemplate([.px(8), .fr(1), .minmax(.px(40), .fr(2))])),
	])

	/// the round-2 box and media factories.
	static let box = Style([
		.boxSizing(.borderBox), .aspectRatio(1.5), .objectFit(.cover), .pointerEvents(.none),
		.outlineOffset(.px(2)),
	])
	static let frame = Style([.aspectRatio(width: 4, height: 3), .overflowWrap(.breakWord)])

	/// the round-2 borders, elevation and images.
	static let surfaces = Style([
		.border(.px(1), .dashed, .token(.danger)),
		.border(.top, .hairline, .solid, .rgba(r: 0, g: 0, b: 0, a: 0.1)),
		.border(.hairline, color: .border),
		.borderNone(),
		.outline(.dashed(.hairline, .token(.primary))),
		.outline(.solid(.hairline, .primary)),
		.shadow(x: 0, y: 2, blur: 8, color: .danger),
		.shadow(x: 0, y: 2, blur: 8, spread: 2, color: .rgba(r: 0, g: 0, b: 0, a: 0.2), inset: true),
		.shadow(),
		.backgroundImage(.none),
		.backgroundImage(.linear(
			angle: 135,
			stops: [
				CSSColorStop(color: .token(.primary)),
				CSSColorStop(color: .hex("#ffffff"), position: .percent(100)),
			]
		)),
		.backgroundImage(.radial(
			radiusX: .px(120),
			radiusY: .px(120),
			centerX: .percent(50),
			centerY: .percent(0),
			stops: [
				CSSColorStop(color: .token(.primary), position: .percent(100)),
				CSSColorStop(color: .transparent),
			]
		)),
	])

	/// the raw door over a round-2 property name.
	static let rawDoor = Style([.color(.text), StyleDecl.raw(.textDecoration, "underline")])

	/// `.overriding(_:)` over a sibling literal and over an inline one.
	static let base = Style([.display(.flex), .gap(2)])
	static let overridden = base.overriding(.gap(4))
	static let inlineOverridden = Style([.padding(4), .gap(2)]).overriding(.color(.primaryStrong))
}

// MARK: - the branch catalog

/// a `@StyleScope` catalog whose members ride every branch shape the fold
/// mirrors: pseudo-class states, typed and raw media queries, and
/// scope-carrying overrides.
@StyleScope
enum BranchScope {
	static let hover = Style([.color(.text)], branches: [.state(.hover)])
	static let focusVisible = Style([.outline(.solid(.hairline, .primary))], branches: [.state(.focusVisible)])
	static let active = Style([.opacity(0.8)], branches: [.state(.active)])
	static let responsive = Style([.padding(4)], branches: [.media(.maxWidth(.px(720)))])
	static let printed = Style([.color(.text)], branches: [.media("print")])
	static let override = Style([.padding(4)], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])])
	static let combined = Style([.display(.flex), .gap(2)], branches: [
		.state(.hover),
		.media(.prefersColorSchemeDark),
		.media(.and(.minWidth(.rem(30)), .maxWidth(.rem(48)))),
		.scoped(.state(.focusVisible), declarations: [.outline(.none)]),
	])
}

/// a `@StyleScope` that mixes two closed members with one the fold cannot
/// read, so the static bytes and the runtime bytes are proven to partition.
@StyleScope
enum MixedBranchScope {
	static let base = Style([.padding(4)])
	static let hover = Style([.color(.text)], branches: [.state(.hover)])
	static let runtime = Style([.filter(.blur(.px(2)))])
}

// MARK: - fixtures

/// a catalog whose rules exist even for branches no page takes — the shape a
/// component's `allStyles` has.
private enum ProbeScope: StyleScope {
	static let padding = Style([.padding(2)])
	static let layout = Style([.display(.flex), .alignItems(.center)])

	static var allStyles: [Style] { [padding, layout] }
}

/// a minted dom target, so the test names an identity rather than a string.
@IDScope
private enum ProbeTarget {
	case section
}
