import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// the byte contract: `DisclosureGroup` renders the headless `Details` as the
// whole document Nexus shipped before the layering. the three forms below are
// the snapshot, written out in full — a `contains` check would let the root
// attribute order (`class`, `id`, `data-preserve-open`, `open`) drift without
// naming it, and that order is the one thing the layering's `attributes` door
// has to reproduce.

@Suite("disclosure layering")
struct DisclosureLayeringTests {

	@Test("a bare disclosure is exactly the Nexus details, summary and body wrapper")
	func bareDisclosureIsByteIdentical() {
		#expect(DisclosureGroup("Summary") { Text("body") }.markup.html
			== "<details class=\"disclosure\"><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("an id-bearing disclosure carries the id before the preservation marker")
	func identifiedDisclosureIsByteIdentical() {
		#expect(DisclosureGroup("Summary", id: "d1") { Text("body") }.markup.html
			== "<details class=\"disclosure\" id=\"d1\" data-preserve-open><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("an open, id-bearing disclosure spells open after the preservation marker")
	func openDisclosureIsByteIdentical() {
		#expect(DisclosureGroup("Summary", isExpanded: true, id: "d1") { Text("body") }.markup.html
			== "<details class=\"disclosure\" id=\"d1\" data-preserve-open open><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("the summary still escapes: layering through Details must not open a text door")
	func hostileSummaryStillEscapes() {
		let hostile = "a&<>\"'</summary>"
		let out = DisclosureGroup(hostile) { Text("body") }.markup.html
		#expect(out.hasPrefix("<details class=\"disclosure\"><summary class=\"disclosure__summary\">a&amp;&lt;&gt;&quot;&#39;&lt;/summary&gt;</summary>"),
			"the hostile summary is escaped at the text door: \(out)")
	}

	@Test("the content still escapes, and an id containing markup is attribute-escaped")
	func contentAndIDStillEscape() {
		let out = DisclosureGroup("Summary", id: "a\"<b>") { Text("<script>") }.markup.html
		#expect(out.contains("id=\"a&quot;&lt;b&gt;\""), "the id is attribute-escaped: \(out)")
		#expect(out.contains("<div class=\"disclosure__body\">&lt;script&gt;</div>"), "the body is escaped: \(out)")
		#expect(!out.contains("<script>"), "no raw markup survives the layering: \(out)")
	}

	@Test("a custom summary and content class compose after the sheet's own classes")
	func customClassesCompose() {
		let html = DisclosureGroup(
			"Summary",
			summaryClass: ClassName("tap-target"),
			contentClass: ClassName("stack"),
			content: { Text("body") }
		).markup.html
		#expect(html
			== "<details class=\"disclosure\"><summary class=\"disclosure__summary tap-target\">Summary</summary><div class=\"disclosure__body stack\">body</div></details>",
			"got: \(html)")
	}

	@Test("a custom class does not disturb the default bytes")
	func customClassIsAdditiveOnly() {
		#expect(DisclosureGroup("Summary", summaryClass: nil, contentClass: nil) { Text("body") }.markup.html
			== "<details class=\"disclosure\"><summary class=\"disclosure__summary\">Summary</summary><div class=\"disclosure__body\">body</div></details>")
	}

	@Test("an onToggle handler wires the details under its own identity")
	func onToggleWiresTheDetails() async {
		let router = EventRouter()
		let seen = Mutex<Int>(0)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			DisclosureGroup("Summary", id: "d1") { Text("body") }
				.onToggle { _ in
					seen.withLock { $0 += 1 }
					return .refresh
				}
				.markup.html
		}
		let cid = ComponentID(seed: "d1").value
		#expect(html.contains("id=\"d1\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(cid)\" data-event=\"toggle\""), "got: \(html)")
		#expect(html.contains("data-preserve-open"), "got: \(html)")
		#expect(router.handlerCount == 1)
		let outcome = await router.dispatch(EventData(component: ComponentID(seed: "d1"), event: .custom("toggle")))
		#expect(seen.withLock { $0 } == 1)
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
	}

	@Test("an onToggle handler without an id mints a structural identity")
	func onToggleWithoutIDMintsIdentity() {
		let html = DisclosureGroup("Summary") { Text("body") }
			.onToggle { _ in .refresh }
			.markup.html
		#expect(html.contains("id=\"i-"), "got: \(html)")
		#expect(html.contains("data-event=\"toggle\""), "got: \(html)")
		#expect(html.contains("data-preserve-open"), "got: \(html)")
	}
}
