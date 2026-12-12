import Testing
import WebUI

// the seam, from outside the module.
//
// this file imports `WebUI` and nothing else — no testable import, no second
// module — and spells the modifier and the wrapper a consumer would write, so
// the seam has to exist in the shipped API rather than behind a bridge the
// framework forgot to publish. (the access level itself is pinned by
// `Documentation/frozen-surface.symbols`, which lists public symbols only:
// a same-package test target also sees `package` members, so this file alone
// cannot tell `public` from `package`.)

/// a highlight layer written the way a consumer would write one: mark the
/// byte offset, contribute, render, settle.
struct OutOfModuleHighlightModifier: ViewModifier {
	func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
		let mark = buffer.mark
		buffer.addAttributeValue("data-highlight", "on")
		content.render(into: &buffer)
		buffer.settlePendingAttributes(from: mark)
	}
}

/// the door a host itself has to write: the framework's `decorating` bridge is
/// internal, so a consumer composes a modifier by wrapping the content in a
/// view whose body is the modifier's `decorate`.
struct Highlighted<Content: View>: View {
	let content: Content

	func render(into buffer: inout HTMLBuffer) {
		OutOfModuleHighlightModifier().decorate(content, into: &buffer)
	}
}

@Suite("out-of-module HTMLBuffer seam")
struct ExternalSeamTests {

	// MARK: - the modifier protocol, from outside

	@Test("a modifier wraps bare text in a span carrying its attribute")
	func modifierWrapsBareText() {
		#expect(Highlighted(content: Text("hello")).markup.html == "<span data-highlight=\"on\">hello</span>")
	}

	@Test("a modifier merges its attribute onto the content's first element")
	func modifierMergesIntoElement() {
		#expect(Highlighted(content: Div { Text("hello") }).markup.html == "<div data-highlight=\"on\">hello</div>")
	}

	@Test("a direct decorate call writes the same bytes as the composed view")
	func directDecorateMatchesComposedView() {
		var buffer = HTMLBuffer()
		OutOfModuleHighlightModifier().decorate(Text("hello"), into: &buffer)
		#expect(String(decoding: buffer.bytes, as: UTF8.self) == "<span data-highlight=\"on\">hello</span>")
	}

	// MARK: - typed modifier symmetry

	@Test("a color token becomes a var() reference")
	func backgroundColorToken() {
		#expect(
			Div { Text("x") }.backgroundColor(.primary).markup.html
				== "<div style=\"background-color: var(--color-primary-500);\">x</div>"
		)
	}

	@Test("a typed length reaches max-width, min-width and min-height")
	func typedDimensionModifiers() {
		// the token-free typed door folds into a rule: the element names the
		// style's class and the compiler this module re-exports carries the
		// declaration the page's document would ship.
		let maxWidthStyle = Style([.maxWidth(.rem(48))])
		let maxWidth = Div { Text("x") }.maxWidth(.rem(48)).markup.html
		#expect(maxWidth == "<div class=\"\(maxWidthStyle.token.cssClass)\">x</div>", "got: \(maxWidth)")
		#expect(
			StyleCompiler.compile([maxWidthStyle]).css
				.contains(".\(maxWidthStyle.token.cssClass){max-width:48rem;}"),
			"the rule is not in the compiled sheet"
		)
		#expect(Div { Text("x") }.minWidth(.px(200)).markup.html == "<div style=\"min-width: 200px;\">x</div>")
		#expect(
			Div { Text("x") }.minHeight(.custom("100vh")).markup.html
				== "<div style=\"min-height: 100vh;\">x</div>"
		)
	}

	// MARK: - the region door, from outside

	/// the region the page below records: named by the id it renders, because
	/// there is no declared target for a token to be checked against.
	private let rowRegion = RegionID(rawValue: "row")

	private func digest(of content: String) -> RenderDigest {
		var buffer = HTMLBuffer()
		let mark = buffer.beginRegion(rowRegion)
		Text(content).render(into: &buffer)
		buffer.endRegion(rowRegion, from: mark)
		return buffer.renderDigest
	}

	@Test("a region recorded from outside produces a stable, non-zero digest")
	func regionDigest() {
		let first = digest(of: "hello")
		let second = digest(of: "hello")
		let changed = digest(of: "goodbye")
		#expect(first.regions[rowRegion] != nil)
		#expect(first.regions[rowRegion] != 0)
		#expect(first.regions[rowRegion] == second.regions[rowRegion])
		#expect(first.regions[rowRegion] != changed.regions[rowRegion])
	}
}
