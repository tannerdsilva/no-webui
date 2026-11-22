import Testing
import WebUICore

// byte parity for the simplest primitives: `Div` and `Span` frame through the
// element layer without moving a byte. every case here passed against the
// hand-written framing before the rebase, so it is a pin, not a new contract.

@Suite("primitive element parity")
struct PrimitiveElementParityTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	@Test("div keeps id then class")
	func divIdClass() {
		let html = markup(Div(id: "d", class: "c") { Text("x") })
		#expect(html == "<div id=\"d\" class=\"c\">x</div>", "got: \(html)")
	}

	@Test("span keeps id then class")
	func spanIdClass() {
		let html = markup(Span(id: "s", class: "c") { Text("x") })
		#expect(html == "<span id=\"s\" class=\"c\">x</span>", "got: \(html)")
	}

	@Test("div with no attributes frames bare")
	func divBare() {
		let html = markup(Div { Text("x") })
		#expect(html == "<div>x</div>", "got: \(html)")
	}

	@Test("span with no attributes frames bare")
	func spanBare() {
		let html = markup(Span { Text("x") })
		#expect(html == "<span>x</span>", "got: \(html)")
	}

	@Test("primitives nest in order")
	func nested() {
		let html = markup(Div { Span { Text("x") } })
		#expect(html == "<div><span>x</span></div>", "got: \(html)")
	}

	@Test("a modifier appends after the div's base bag")
	func divModifierAppends() {
		let html = markup(Div(id: "d", class: "c") { Text("x") }.attribute("data-z", "1"))
		#expect(html == "<div id=\"d\" class=\"c\" data-z=\"1\">x</div>", "got: \(html)")
	}

	@Test("a modifier appends after the span's base bag")
	func spanModifierAppends() {
		let html = markup(Span(id: "s", class: "c") { Text("x") }.attribute("data-z", "1"))
		#expect(html == "<span id=\"s\" class=\"c\" data-z=\"1\">x</span>", "got: \(html)")
	}

	@Test("a class modifier merges into the base class")
	func classMerge() {
		let html = markup(Div(class: "a") { Text("x") }.class("b"))
		#expect(html == "<div class=\"a b\">x</div>", "got: \(html)")
	}
}
