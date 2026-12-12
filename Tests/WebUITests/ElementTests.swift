import Testing
import WebUI

// the element layer's contract: the convenience door keeps the pre-4.0 bytes,
// the bag door emits in the caller's order, and modifier contributions append
// after the base bag (merging into the first `class`/`style`).

@Suite("element")
struct ElementTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	@Test("the convenience door keeps the pre-4.0 byte order")
	func convenienceBytes() {
		let html = markup(Element(.section, class: "card", id: "s1") { Text("hi") })
		#expect(html == "<section id=\"s1\" class=\"card\">hi</section>", "got: \(html)")
	}

	@Test("an element nests its children in order")
	func nesting() {
		let html = markup(Element(.ul) { Element(.li) { Text("a") }; Element(.li) { Text("b") } })
		#expect(html == "<ul><li>a</li><li>b</li></ul>", "got: \(html)")
	}

	@Test("the bag door emits colspan")
	func colspan() {
		let html = markup(Element(.td, [.colspan(5)]) { Text("x") })
		#expect(html == "<td colspan=\"5\">x</td>", "got: \(html)")
	}

	@Test("a style attribute is canonicalized")
	func styleCanonical() {
		let html = markup(Element(.div, [.style(.margin, "0 0 12px")]) { Text("x") })
		#expect(html == "<div style=\"margin: 0 0 12px;\">x</div>", "got: \(html)")
	}

	@Test("role is a typed attribute")
	func role() {
		let html = markup(Element(.div, [.role(.button)]) { Text("x") })
		#expect(html == "<div role=\"button\">x</div>", "got: \(html)")
	}

	@Test("a safe href is emitted")
	func safeHref() {
		let html = markup(Element(.a, [.href("/docs")]) { Text("x") })
		#expect(html == "<a href=\"/docs\">x</a>", "got: \(html)")
	}

	@Test("an unsafe href contributes nothing")
	func unsafeHref() {
		let html = markup(Element(.a, [.href("javascript:alert(1)")]) { Text("x") })
		#expect(html == "<a>x</a>", "got: \(html)")
		#expect(!html.contains("href"), "no href attribute: \(html)")
	}

	@Test("the bag preserves the caller's order")
	func bagOrder() {
		let html = markup(Element(.div, [.class("b"), .id("i")]) { Text("x") })
		#expect(html == "<div class=\"b\" id=\"i\">x</div>", "got: \(html)")
	}

	@Test("a duplicate id keeps the first value")
	func duplicateId() {
		let html = markup(Element(.div, [.id("a"), .id("b")]) { Text("x") })
		#expect(html == "<div id=\"a\">x</div>", "got: \(html)")
	}

	@Test("two classes append and dedupe")
	func twoClasses() {
		let html = markup(Element(.div, [.class("a"), .class("b")]) { Text("x") })
		#expect(html == "<div class=\"a b\">x</div>", "got: \(html)")
	}

	@Test("two styles append their declarations")
	func twoStyles() {
		let html = markup(Element(.div, [.style(.margin, "0"), .style(.padding, "1px")]) { Text("x") })
		#expect(html == "<div style=\"margin: 0; padding: 1px;\">x</div>", "got: \(html)")
	}

	@Test("a modifier appends after the base bag")
	func modifierAppends() {
		let html = markup(Element(.section, class: "card", id: "s1") { Text("hi") }.attribute("data-z", "1"))
		#expect(html == "<section id=\"s1\" class=\"card\" data-z=\"1\">hi</section>", "got: \(html)")
	}

	@Test("a class modifier merges into the base class")
	func classModifierMerges() {
		let html = markup(Element(.div, [.class("a")]) { Text("x") }.class("b"))
		#expect(html == "<div class=\"a b\">x</div>", "got: \(html)")
	}

	@Test("a style modifier merges into the base style")
	func styleModifierMerges() {
		let html = markup(Element(.div, [.style(.margin, "0")]) { Text("x") }.dynamicStyle(.padding, "1px"))
		#expect(html == "<div style=\"margin: 0; padding: 1px;\">x</div>", "got: \(html)")
	}

	@Test("a custom attribute passes the audited door")
	func customAttribute() {
		let html = markup(Element(.div, [.custom(name: "data-testid", value: "x")]) { Text("y") })
		#expect(html == "<div data-testid=\"x\">y</div>", "got: \(html)")
	}

	@Test("attribute values escape quotes, ampersands and angle brackets")
	func escaping() {
		let html = markup(Element(.div, [.title("a\"b&c<d")]) { Text("x") })
		#expect(html == "<div title=\"a&quot;b&amp;c&lt;d\">x</div>", "got: \(html)")
	}

	@Test("a presence flag is emitted bare")
	func openFlag() {
		let html = markup(Element(.details, [.flag(.open)]) { Element(.summary) { Text("s") } })
		#expect(html == "<details open><summary>s</summary></details>", "got: \(html)")
	}

	@Test("an erased child array reaches the builder")
	func erasedRows() {
		let rows: [any View] = [Element(.tr) { Text("a") }, Element(.tr) { Text("b") }]
		let html = markup(Element(.tbody) { rows })
		#expect(html == "<tbody><tr>a</tr><tr>b</tr></tbody>", "got: \(html)")
	}
}
