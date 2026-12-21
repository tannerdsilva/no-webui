import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem

// the stack gap contract.
//
// `VStack`/`HStack` used to carry `class="vstack spacing-N align-…"`, where the
// gap came from `.spacing-N` rules generated for exactly nine values; then an
// inline `style="gap:<n>px;"`, which was total over `Int` but untyped. both are
// gone: `spacing:` is `Space` (a step of the design system's `--space-*` scale)
// with a `CSSLength` door for the one value the scale cannot name, and the gap
// is a typed `Style` rule addressed by the style's own token. the element names
// `w-…` and nothing inline, so a step outside the sheet's own scale still
// resolves (`calc(var(--space-1) * N)`) and still has a rule behind it.

extension WebUITestRoot {
	@Suite("Layout gap emission", .serialized)
	struct LayoutGapEmissionTests {

		@Test("a stack's gap is a typed rule, addressed by its own token")
		func vstackGapIsAStructuredRule() {
			let html = VStack(spacing: 3) { Text("a") }.markup.html
			let token = Style([.gap(3)]).token.cssClass
			#expect(html.contains(token), "expected \(token) in: \(html)")
			#expect(!html.contains("gap:"), "an inline gap survived: \(html)")
			#expect(!html.contains("spacing-"), "a spacing class survived: \(html)")
			#expect(html.contains("vstack align-stretch"), "got: \(html)")
		}

		@Test("the step is the declaration's value: 3 is --space-3, not 12px")
		func stepIsTheDeclaredValue() {
			#expect(StyleDecl.gap(3).value == "var(--space-3)")
			#expect(StyleDecl.gap(0).value == "var(--space-0)")
			#expect(StyleDecl.gap(7).value == "calc(var(--space-1) * 7)")
		}

		@Test("the length door carries a gap the step scale cannot name")
		func lengthDoorIsTotal() {
			let html = VStack(spacing: .px(10)) { Text("a") }.markup.html
			let token = Style([.gap(.px(10))]).token.cssClass
			#expect(html.contains(token), "expected \(token) in: \(html)")
			#expect(!html.contains("gap:"), "an inline gap survived: \(html)")
			#expect(StyleDecl.gap(.px(10)).value == "10px")
		}

		@Test("a step outside the old generated set still resolves")
		func gapOutsideTheGeneratedSet() {
			// 20px never had a `.spacing-20` rule under the class-based emission;
			// 5 steps is `--space-5`, which the sheet declares, and 7 is off-scale
			// and renders through `calc`.
			#expect(StyleDecl.gap(5).value == "var(--space-5)")
			#expect(StyleDecl.gap(7).value == "calc(var(--space-1) * 7)")
			let html = HStack(spacing: 7) { Text("a") }.markup.html
			#expect(html.contains(Style([.gap(7)]).token.cssClass), "got: \(html)")
		}

		@Test("the alignment class the stack still emits has a rule behind it")
		func alignmentClassSurvives() {
			// the gap moved to a typed rule; the alignment class did not, and must
			// not: its rules are `.align-flex-start|center|flex-end` from
			// `LayoutStyles.complete`, and it is a compile-time literal now. the
			// S-B09 default is `.stretch` (`align-stretch`), so every default
			// `VStack` fills its column instead of shrink-wrapping a grid child.
			#expect(VStack { Text("a") }.markup.html.contains("vstack align-stretch"),
				"the default VStack fills its column")
			let html = VStack(alignment: .trailing, spacing: 1) { Text("a") }.markup.html
			#expect(html.contains("align-flex-end"), "expected align-flex-end, got: \(html)")
			let leading = VStack(alignment: .leading, spacing: 1) { Text("a") }.markup.html
			#expect(leading.contains("vstack align-flex-start"), "explicit .leading is the opt-in: \(leading)")
			let row = HStack(alignment: .top) { Text("a") }.markup.html
			#expect(row.contains("hstack align-flex-start"), "got: \(row)")
		}

		@Test("HStack wraps only when asked, through both inits")
		func hstackWraps() {
			let plain = HStack { Text("a") }.markup.html
			#expect(plain.contains("hstack align-center"), "got: \(plain)")
			#expect(!plain.contains("flex-wrap"), "no wrap by default: \(plain)")
			let wrapped = HStack(wraps: true) { Text("a") }.markup.html
			#expect(wrapped.contains("hstack align-center flex-wrap"), "got: \(wrapped)")
			let topWrapped = HStack(alignment: .top, wraps: true) { Text("a") }.markup.html
			#expect(topWrapped.contains("hstack align-flex-start flex-wrap"), "got: \(topWrapped)")
			let lengthDoor = HStack(spacing: .px(10), wraps: true) { Text("a") }.markup.html
			#expect(lengthDoor.contains("hstack align-center flex-wrap"), "got: \(lengthDoor)")
			let lengthDoorPlain = HStack(spacing: .px(10)) { Text("a") }.markup.html
			#expect(!lengthDoorPlain.contains("flex-wrap"), "got: \(lengthDoorPlain)")
		}

		@Test("the page's harvested sheet carries the rule the element names")
		func ruleIsHarvested() {
			let page = WebUIDocument(
				body: VStack(spacing: 3) { Text("a") }.viewNode,
				title: "gap",
				includeRuntime: false,
				stylesheetURL: nil
			)
			let css = page.harvestedManifest.compiledStyles.css
			let token = Style([.gap(3)]).token.cssClass
			#expect(css.contains(".\(token){gap:var(--space-3);}"), "got: \(css)")
		}
	}
}
