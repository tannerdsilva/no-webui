import Testing
import WebUI

// byte parity for the text primitives: `Heading`, `Paragraph`, `Label` and
// `Link` frame through the element layer without moving a byte. every case
// here passed against the hand-written framing before the rebase, so it is a
// pin, not a new contract. `Link`'s unsafe-href fallback is pinned too: a
// rejected href renders the text alone, never an empty `<a>`.

@Suite("text primitive element parity")
struct TextPrimitiveElementParityTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	@Test("heading defaults to h1 and frames bare")
	func headingBare() {
		let html = markup(Heading("t"))
		#expect(html == "<h1>t</h1>", "got: \(html)")
	}

	@Test("heading keeps class only, after the tag")
	func headingLevelAndClass() {
		let html = markup(Heading("t", level: .h3, class: "c"))
		#expect(html == "<h3 class=\"c\">t</h3>", "got: \(html)")
	}

	@Test("every heading level maps to its tag")
	func headingLevels() {
		let cases: [(HeadingLevel, String)] = [
			(.h1, "<h1>t</h1>"), (.h2, "<h2>t</h2>"), (.h3, "<h3>t</h3>"),
			(.h4, "<h4>t</h4>"), (.h5, "<h5>t</h5>"), (.h6, "<h6>t</h6>"),
		]
		for (level, expected) in cases {
			let html = markup(Heading("t", level: level))
			#expect(html == expected, "level \(level): got: \(html)")
		}
	}

	@Test("heading escapes its text")
	func headingEscapesText() {
		let html = markup(Heading("<b>"))
		#expect(html == "<h1>&lt;b&gt;</h1>", "got: \(html)")
	}

	@Test("paragraph frames bare")
	func paragraphBare() {
		let html = markup(Paragraph("t"))
		#expect(html == "<p>t</p>", "got: \(html)")
	}

	@Test("paragraph keeps class only")
	func paragraphClass() {
		let html = markup(Paragraph("t", class: "c"))
		#expect(html == "<p class=\"c\">t</p>", "got: \(html)")
	}

	@Test("paragraph escapes its text")
	func paragraphEscapesText() {
		let html = markup(Paragraph("a<b"))
		#expect(html == "<p>a&lt;b</p>", "got: \(html)")
	}

	// the two cases below have no `for` target, and `Label` declares no
	// non-deprecated initializer for that shape: `init(_:for:class:)` is the one
	// with a defaulted `for`, so the bare spelling binds to it. marked rather
	// than dropped — the bytes are still the contract. the missing door is
	// reported as a product defect, not worked around here.
	@Test("label frames bare")
	@available(*, deprecated, message: "the only no-target Label door is the deprecated one")
	func labelBare() {
		let html = markup(Label("t"))
		#expect(html == "<label>t</label>", "got: \(html)")
	}

	@Test("label keeps for then text")
	func labelFor() {
		let html = markup(Label("t", for: FieldID(String("x"))))
		#expect(html == "<label for=\"x\">t</label>", "got: \(html)")
	}

	@Test("label keeps for then class")
	func labelForClass() {
		let html = markup(Label("t", for: FieldID(String("x")), class: "c"))
		#expect(html == "<label for=\"x\" class=\"c\">t</label>", "got: \(html)")
	}

	@Test("label keeps class only when for is absent")
	@available(*, deprecated, message: "the only no-target Label door is the deprecated one")
	func labelClassOnly() {
		let html = markup(Label("t", class: "c"))
		#expect(html == "<label class=\"c\">t</label>", "got: \(html)")
	}

	@Test("link frames href only")
	func linkHref() {
		let html = markup(Link("t", href: "/x"))
		#expect(html == "<a href=\"/x\">t</a>", "got: \(html)")
	}

	@Test("link keeps href, class, target, rel in that order")
	func linkFull() {
		let html = markup(Link("t", href: "/x", class: "c", target: .blank, rel: [.noopener, .noreferrer]))
		#expect(html == "<a href=\"/x\" class=\"c\" target=\"_blank\" rel=\"noopener noreferrer\">t</a>", "got: \(html)")
	}

	@Test("an unsafe href renders the text alone, never an empty anchor")
	func linkUnsafeHref() {
		let html = markup(Link("t", href: "javascript:alert(1)"))
		#expect(html == "t", "got: \(html)")
	}

	@Test("link escapes the href value")
	func linkEscapesHref() {
		let html = markup(Link("t", href: "/x?a=1&b=2"))
		#expect(html == "<a href=\"/x?a=1&amp;b=2\">t</a>", "got: \(html)")
	}

	@Test("link escapes its text")
	func linkEscapesText() {
		let html = markup(Link("a<b", href: "/x"))
		#expect(html == "<a href=\"/x\">a&lt;b</a>", "got: \(html)")
	}

	@Test("a modifier appends after the heading's base bag")
	func headingModifierAppends() {
		let html = markup(Heading("t", class: "c").attribute("data-z", "1"))
		#expect(html == "<h1 class=\"c\" data-z=\"1\">t</h1>", "got: \(html)")
	}

	@Test("a modifier appends after the link's base bag")
	func linkModifierAppends() {
		let html = markup(Link("t", href: "/x", class: "c").attribute("data-z", "1"))
		#expect(html == "<a href=\"/x\" class=\"c\" data-z=\"1\">t</a>", "got: \(html)")
	}
}
