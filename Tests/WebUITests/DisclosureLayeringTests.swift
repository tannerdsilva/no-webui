import Testing
import WebUI
import WebUIDesignSystem
import WebUISharedCore

// H7's byte contract: `WebUIDisclosure` is a thin layer over the headless
// `Details` now, so the whole document it renders has to stay the bytes Nexus
// shipped before the layering. the three forms below are the H0 snapshot,
// written out in full — a `contains` check would let the root attribute order
// (`class`, `id`, `data-preserve-open`, `open`) drift without naming it, and
// that order is the one thing the layering's `attributes` door had to
// reproduce.

@Suite("disclosure layering")
struct DisclosureLayeringTests {

	@Test("a bare disclosure is exactly the Nexus details, summary and body wrapper")
	func bareDisclosureIsByteIdentical() {
		#expect(WebUIDisclosure("Summary") { Text("body") }.markup.html
			== "<details class=\"disclosure\"><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("an id-bearing disclosure carries the id before the preservation marker")
	func identifiedDisclosureIsByteIdentical() {
		#expect(WebUIDisclosure("Summary", id: "d1") { Text("body") }.markup.html
			== "<details class=\"disclosure\" id=\"d1\" data-preserve-open><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("an open, id-bearing disclosure spells open after the preservation marker")
	func openDisclosureIsByteIdentical() {
		#expect(WebUIDisclosure("Summary", open: true, id: "d1") { Text("body") }.markup.html
			== "<details class=\"disclosure\" id=\"d1\" data-preserve-open open><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("the summary still escapes: layering through Details must not open a text door")
	func hostileSummaryStillEscapes() {
		let hostile = "a&<>\"'</summary>"
		let out = WebUIDisclosure(hostile) { Text("body") }.markup.html
		#expect(out.hasPrefix("<details class=\"disclosure\"><summary class=\"disclosure__summary\">a&amp;&lt;&gt;&quot;&#39;&lt;/summary&gt;</summary>"),
			"the hostile summary is escaped at the text door: \(out)")
	}

	@Test("the content still escapes, and an id containing markup is attribute-escaped")
	func contentAndIDStillEscape() {
		let out = WebUIDisclosure("Summary", id: "a\"<b>") { Text("<script>") }.markup.html
		#expect(out.contains("id=\"a&quot;&lt;b&gt;\""), "the id is attribute-escaped: \(out)")
		#expect(out.contains("<div class=\"disclosure__body\">&lt;script&gt;</div>"), "the body is escaped: \(out)")
		#expect(!out.contains("<script>"), "no raw markup survives the layering: \(out)")
	}
}
