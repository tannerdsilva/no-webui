import Testing
import WebUICore

// the void path: no closing tag, no children, the same typed attribute bag.

@Suite("void element")
struct VoidElementTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	@Test("an img emits its attributes and no closing tag")
	func img() {
		let html = markup(VoidElement(.img, [.src("/a.png"), .alt("a")]))
		#expect(html == "<img src=\"/a.png\" alt=\"a\">", "got: \(html)")
		#expect(!html.contains("</img>"), "no closing tag: \(html)")
	}

	@Test("a checked input emits a bare flag")
	func input() {
		let html = markup(VoidElement(.input, [.type("checkbox"), .flag(.checked)]))
		#expect(html == "<input type=\"checkbox\" checked>", "got: \(html)")
		#expect(!html.contains("</input>"), "no closing tag: \(html)")
	}

	@Test("br is a bare void element")
	func br() {
		let html = markup(VoidElement(.br))
		#expect(html == "<br>", "got: \(html)")
	}

	@Test("hr carries a class")
	func hr() {
		let html = markup(VoidElement(.hr, [.class("x")]))
		#expect(html == "<hr class=\"x\">", "got: \(html)")
	}

	@Test("a modifier appends after the base bag")
	func modifierAppends() {
		let html = markup(VoidElement(.img, [.alt("a")]).attribute("data-z", "1"))
		#expect(html == "<img alt=\"a\" data-z=\"1\">", "got: \(html)")
	}

	@Test("an unsafe src contributes nothing")
	func unsafeSrc() {
		let html = markup(VoidElement(.img, [.src("javascript:alert(1)"), .alt("a")]))
		#expect(html == "<img alt=\"a\">", "got: \(html)")
		#expect(!html.contains("src"), "no src attribute: \(html)")
	}

	@Test("the tag vocabulary names the void split")
	func voidSplit() {
		#expect(Tag.img.isVoid)
		#expect(!Tag.div.isVoid)
	}
}
