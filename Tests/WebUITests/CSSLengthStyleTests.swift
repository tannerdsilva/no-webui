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

	@Test("the string door still compiles beside the typed one")
	@available(*, deprecated, message: "proves the deprecated string door still renders")
	func stringDoorUnaffected() {
		let html = Div { Text("x") }.width("100%").markup.html
		#expect(html.contains("width: 100%"), "got: \(html)")
	}
}
