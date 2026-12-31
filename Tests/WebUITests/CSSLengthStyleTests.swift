import Testing
@testable import WebUI

// `CSSLength` and its modifier family.
//
// the value type is the contract: one emitter (`cssText`), and every modifier
// writes through it. these tests pin the text a designer would write — `42%`,
// not `42.0%` — because the decimal trim is the whole reason the type exists.

@Suite("CSSLength and typed styles")
struct CSSLengthStyleTests {

	@Test("integer px is exact")
	func integerPixels() {
		#expect(CSSLength.px(14).cssText == "14px")
		#expect(CSSLength.px(0).cssText == "0px")
	}

	@Test("a fractional px keeps its decimal and drops a trailing .0")
	func fractionalPixels() {
		#expect(CSSLength.pxDouble(1.5).cssText == "1.5px")
		#expect(CSSLength.pxDouble(14).cssText == "14px")
	}

	@Test("percentages drop a trailing .0 and keep a real fraction")
	func percentages() {
		#expect(CSSLength.percent(42).cssText == "42%")
		#expect(CSSLength.percent(33.5).cssText == "33.5%")
		#expect(CSSLength.percent(100).cssText == "100%")
	}

	@Test("relative lengths carry their unit")
	func relativeLengths() {
		#expect(CSSLength.rem(1.5).cssText == "1.5rem")
		#expect(CSSLength.rem(2).cssText == "2rem")
		#expect(CSSLength.em(2).cssText == "2em")
		#expect(CSSLength.em(0.875).cssText == "0.875em")
	}

	@Test("zero and auto are the two unitless keywords")
	func keywords() {
		#expect(CSSLength.zero.cssText == "0")
		#expect(CSSLength.auto.cssText == "auto")
	}

	@Test("a token reference is a var() call")
	func tokenReference() {
		#expect(CSSLength.var("--ws-depth").cssText == "var(--ws-depth)")
		#expect(CSSLength.var(CSSVariable("--space-4")).cssText == "var(--space-4)")
	}

	@Test("custom passes its text through verbatim")
	func customVerbatim() {
		#expect(CSSLength.custom("calc(100% - 2px)").cssText == "calc(100% - 2px)")
		#expect(CSSLength.custom("clamp(1rem, 2vw, 3rem)").cssText == "clamp(1rem, 2vw, 3rem)")
	}

	@Test("width and height emit the declaration")
	func dimensions() {
		let html = Div { Text("x") }.width(.percent(42)).height(.rem(3)).markup.html
		#expect(html.contains("width: 42%"), "got: \(html)")
		#expect(html.contains("height: 3rem"), "got: \(html)")
	}

	@Test("an edge margin names its side")
	func edgeMargin() {
		let html = Div { Text("x") }.margin(.top, .px(8)).markup.html
		#expect(html.contains("margin-top: 8px"), "got: \(html)")
	}

	@Test("an edge padding names its side")
	func edgePadding() {
		let html = Div { Text("x") }.padding(.left, .rem(1.5)).markup.html
		#expect(html.contains("padding-left: 1.5rem"), "got: \(html)")
	}

	@Test("the two-value padding shorthand is one declaration")
	func paddingShorthand() {
		let html = Div { Text("x") }.padding(vertical: .px(4), horizontal: .pxDouble(8.5)).markup.html
		#expect(html.contains("padding: 4px 8.5px"), "got: \(html)")
	}

	@Test("a token reference reaches the declaration intact")
	func tokenInDeclaration() {
		let html = Div { Text("x") }.style(.width, .var("--ws-depth")).markup.html
		#expect(html.contains("width: var(--ws-depth)"), "got: \(html)")
	}

	@Test("two typed declarations both survive on one element")
	func declarationsMerge() {
		let html = Div { Text("x") }.width(.px(10)).height(.px(20)).markup.html
		#expect(html.contains("width: 10px"), "got: \(html)")
		#expect(html.contains("height: 20px"), "got: \(html)")
	}

	// MARK: - typed runtime lengths

	@Test("length emits any property with a typed length")
	func typedLengthProperty() {
		let html = Div { Text("x") }.length(.minWidth, .px(12)).length(.letterSpacing, .em(0.05)).markup.html
		#expect(html.contains("min-width: 12px"), "got: \(html)")
		#expect(html.contains("letter-spacing: 0.05em"), "got: \(html)")
		// the primitive is unchanged: style(_:_:) writes the same declaration.
		let primitive = Div { Text("y") }.style(.minWidth, .px(12)).markup.html
		#expect(primitive.contains("min-width: 12px"), "got: \(primitive)")
	}

	@Test("a node length writes the declaration on a bare node")
	func viewNodeLength() {
		let html = Div { Text("x") }.width(.px(10)).length(.minHeight, .percent(50)).markup.html
		#expect(html.contains("min-height: 50%"), "got: \(html)")
	}

	@Test("typed edge margins and paddings emit the same bytes as the space path")
	func typedEdgeLengths() {
		let margin = Div { Text("x") }.margin(.top, .px(8)).markup.html
		#expect(margin.contains("margin-top: 8px"), "got: \(margin)")
		let bottom = Div { Text("x") }.margin(.bottom, .rem(1.5)).markup.html
		#expect(bottom.contains("margin-bottom: 1.5rem"), "got: \(bottom)")
		let padding = Div { Text("x") }.padding(.left, .rem(1.5)).markup.html
		#expect(padding.contains("padding-left: 1.5rem"), "got: \(padding)")
		let right = Div { Text("x") }.padding(.right, .pxDouble(2.5)).markup.html
		#expect(right.contains("padding-right: 2.5px"), "got: \(right)")
		// the space form keeps its own bytes.
		let spaced = Div { Text("x") }.padding(.right, Space(2)).markup.html
		#expect(spaced.contains("padding-right: var(--space-2)"), "got: \(spaced)")
	}

	@Test("typed edge margins and paddings write every edge's exact declaration bytes")
	func typedEdgeLengthEveryEdge() {
		let edges: [(Edge, String)] = [(.top, "top"), (.right, "right"), (.bottom, "bottom"), (.left, "left")]
		for (edge, name) in edges {
			let margin = Div { Text("x") }.margin(edge, .px(8)).markup.html
			#expect(margin == "<div style=\"margin-\(name): 8px;\">x</div>", "got: \(margin)")
			let padding = Div { Text("x") }.padding(edge, .rem(1.5)).markup.html
			#expect(padding == "<div style=\"padding-\(name): 1.5rem;\">x</div>", "got: \(padding)")
		}
	}

	// MARK: - layout factories

	@Test("layout factories emit their typed declarations")
	func layoutFactories() {
		let cases: [(declaration: StyleDecl, property: String, value: String)] = [
			(.order(-1), "order", "-1"),
			(.appearance(.none), "appearance", "none"),
			(.appearance(.menulistButton), "appearance", "menulist-button"),
			(.gridColumn(.auto), "grid-column", "auto"),
			(.gridColumn(.line(2)), "grid-column", "2"),
			(.gridRow(.span(3)), "grid-row", "span 3"),
			(.gridColumn(.lines(start: 1, end: -1)), "grid-column", "1 / -1"),
			(.columns(2), "columns", "2"),
			(.colorScheme(.lightDark), "color-scheme", "light dark"),
			(.colorScheme(.dark), "color-scheme", "dark"),
		]
		for testCase in cases {
			#expect(testCase.declaration.property == testCase.property, "got \(testCase.declaration.property)")
			#expect(testCase.declaration.value == testCase.value, "got \(testCase.declaration.value)")
		}
	}

	// MARK: - merged(with:) and shrinkSafe

	@Test("merged(with:) replaces same-property declarations in place and folds a deterministic token")
	func mergedStyle() {
		let base = Style([.display(.flex), .gap(2)])
		let overlay = Style([.gap(4), .color(.text)])
		let merged = base.merged(with: overlay)
		#expect(merged.declarations.map(\.property) == ["display", "gap", "color"])
		#expect(merged.declarations[1].value == "var(--space-4)")
		#expect(merged.token == Style([.display(.flex), .gap(4), .color(.text)]).token)
		#expect(base.merged(with: overlay).token == merged.token, "the same merge must fold the same token")
		#expect(base.merged(with: Style([])).token == base.token)

		let branched = Style(
			[.color(.text)],
			branches: [.state(.hover), .media(.prefersColorSchemeDark)]
		)
		let combined = base.merged(with: branched)
		#expect(combined.branches == [.state(.hover), .media(.prefersColorSchemeDark)])
		#expect(combined.merged(with: branched).token == combined.token, "a repeated branch must not double-fold")
	}

	@Test("shrinkSafe drops only declarations shadowed by a later same-property declaration")
	func shrinkSafeStyle() {
		let shadowed = Style([.color(.text), .gap(2), .color(.primary)])
		let shrunk = shadowed.shrinkSafe
		#expect(shrunk.declarations.map(\.property) == ["gap", "color"])
		#expect(shrunk.declarations[1].value == "var(--color-primary-500)")
		#expect(shrunk.token == Style([.gap(2), .color(.primary)]).token)
		#expect(shrunk.shrinkSafe.token == shrunk.token, "shrinkSafe must be deterministic and idempotent")

		// a shorthand followed by its longhand names two properties: both stay.
		let shorthand = Style([.padding(2), .padding(.left, Space(1))])
		#expect(shorthand.shrinkSafe.token == shorthand.token)
		#expect(Style([.gap(2)]).shrinkSafe.token == Style([.gap(2)]).token)
	}
}
