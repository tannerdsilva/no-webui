import Testing
import WebUI

// the edge-spacing contract.
//
// a single-edge padding has its own typed spelling (`.padding(.top, .three)`),
// and the spacing tokens reach a margin declaration through the `Style` door
// (`Style([.margin(.top, .three)])`). these tests pin two things: the token
// spelling (`var(--space-N)`, never px) and the fold — a chain of style doors
// lands as declarations in ONE harvested rule, in call order.
//
// the retired `margin(_: Int)` and `margin(horizontal:vertical:)` shims had no
// canonical twin, so their cases are gone rather than rewritten against a door
// that cannot spell them (recorded in the R15 commit body).

extension WebUITestRoot {
	@Suite("edge spacing", .serialized)
	struct EdgeSpacingTests {

		// MARK: - one token, one property

		@Test("a token margin is one declaration in token spelling")
		func tokenMargin() {
			let style = Style([.margin(.three)])
			let html = Div { Text("x") }.styled(style).markup.html
			#expect(html == "<div class=\"\(style.token.cssClass)\">x</div>", "got: \(html)")
			#expect(
				StyleCompiler.compile([style]).css.contains(".\(style.token.cssClass){margin:var(--space-3);}"),
				"got: \(StyleCompiler.compile([style]).css)"
			)
		}

		@Test("a single-edge margin names the side")
		func edgeMargin() {
			let style = Style([.margin(.top, .three)])
			let html = Div { Text("x") }.styled(style).markup.html
			#expect(html == "<div class=\"\(style.token.cssClass)\">x</div>", "got: \(html)")
			#expect(
				StyleCompiler.compile([style]).css.contains(".\(style.token.cssClass){margin-top:var(--space-3);}"),
				"got: \(StyleCompiler.compile([style]).css)"
			)
		}

		@Test("a single-edge padding names the side")
		func edgePadding() {
			let html = Div { Text("x") }.padding(.left, .two).markup.html
			#expect(html == "<div style=\"padding-left: var(--space-2);\">x</div>", "got: \(html)")
		}

		// MARK: - the fold

		@Test("a chain folds into one rule, in call order")
		func chainFoldsIntoOneStyle() {
			let merged = Style([.margin(.top, .three), .margin(.bottom, .one)])
			let html = Div { Text("x") }
				.styled(Style([.margin(.top, .three)]))
				.styled(Style([.margin(.bottom, .one)]))
				.markup.html
			// a chain that stacked rules would leave both class tokens on the
			// element; the merged token is the proof that one rule carries both
			// declarations.
			#expect(html == "<div class=\"\(merged.token.cssClass)\">x</div>", "got: \(html)")
			#expect(
				StyleCompiler.compile([merged]).css
					.contains(".\(merged.token.cssClass){margin-top:var(--space-3);margin-bottom:var(--space-1);}"),
				"got: \(StyleCompiler.compile([merged]).css)"
			)
		}

		@Test("the axis overload composes two declarations on that axis")
		func axisComposesTwoDeclarations() {
			let horizontal = Style([.margin(.left, .two), .margin(.right, .two)])
			let horizontalHTML = Div { Text("x") }.styled(horizontal).markup.html
			#expect(horizontalHTML == "<div class=\"\(horizontal.token.cssClass)\">x</div>", "got: \(horizontalHTML)")
			#expect(
				StyleCompiler.compile([horizontal]).css
					.contains(".\(horizontal.token.cssClass){margin-left:var(--space-2);margin-right:var(--space-2);}"),
				"got: \(StyleCompiler.compile([horizontal]).css)"
			)
			let vertical = Style([.margin(.top, .two), .margin(.bottom, .two)])
			let verticalHTML = Div { Text("x") }.styled(vertical).markup.html
			#expect(verticalHTML == "<div class=\"\(vertical.token.cssClass)\">x</div>", "got: \(verticalHTML)")
			#expect(
				StyleCompiler.compile([vertical]).css
					.contains(".\(vertical.token.cssClass){margin-top:var(--space-2);margin-bottom:var(--space-2);}"),
				"got: \(StyleCompiler.compile([vertical]).css)"
			)
		}

		// MARK: - coexistence

		@Test("a class the element already emits survives the added style")
		func classSurvives() {
			// `Div(class:)` emits its own attribute, the shape a component's class
			// has: the contributed style must join that element, not replace it or
			// arrive as a second style.
			let style = Style([.margin(.two)])
			let html = Div(class: "card") { Text("x") }.styled(style).markup.html
			#expect(html == "<div class=\"card \(style.token.cssClass)\">x</div>", "class lost: \(html)")
			#expect(styleAttributeCount(html) == 0, "an inline style survived: \(html)")
			#expect(
				StyleCompiler.compile([style]).css.contains(".\(style.token.cssClass){margin:var(--space-2);}"),
				"the rule is not in the compiled sheet: \(StyleCompiler.compile([style]).css)"
			)
		}
	}

}

// how many `style="` occurrences the markup carries. the count is the assertion:
// a style folded into the sheet carries none, and a second one is the defect
// these tests exist for, whatever their bytes.
private func styleAttributeCount(_ html: String) -> Int {
	html.components(separatedBy: "style=\"").count - 1
}