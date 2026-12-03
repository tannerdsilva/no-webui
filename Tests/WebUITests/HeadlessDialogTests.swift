import Testing
import WebUICore

// `Dialog` is the headless modal shell: an overlay element that carries only
// the id, and a card that carries every aria attribute and the focus marker.
// zero css opinion: the caller names the two class slots or nothing at all.
//
// the emit order is the contract a class-based modal layers on: the overlay is
// `class` then `id`; the card is `class`, `role`, the aria bag, then
// `data-focus-into`. every test compares whole documents, so a wrapper, a
// stray class or a reordered attribute is a failure rather than a detail.

@Suite("headless dialog")
struct HeadlessDialogTests {

	// MARK: - byte identity

	@Test("a bare dialog renders the overlay, the card and nothing else")
	func bareDialog() {
		let html = Dialog(titleID: "t1") { Text("body") }.markup.html
		#expect(
			html == "<div id=\"modal-overlay\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\">body</div></div>",
			"the default bytes moved: \(html)"
		)
	}

	@Test("classes and a focus target land in the documented order")
	func classesAndFocus() {
		let html = Dialog(
			titleID: "t1",
			overlayClass: ClassName("ov"),
			cardClass: ClassName("card"),
			initialFocusID: "first"
		) { Text("body") }.markup.html
		#expect(
			html == "<div class=\"ov\" id=\"modal-overlay\"><div class=\"card\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\" data-focus-into=\"first\">body</div></div>",
			"the layered bytes moved: \(html)"
		)
	}

	@Test("a custom id replaces the default overlay id")
	func customID() {
		let html = Dialog(id: "rename-dialog", titleID: "t1") { Text("body") }.markup.html
		#expect(
			html == "<div id=\"rename-dialog\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\">body</div></div>",
			"the id did not land on the overlay: \(html)"
		)
	}

	// MARK: - zero css opinion

	@Test("the default emits no class attribute at all")
	func defaultHasNoClassAttribute() {
		let html = Dialog(titleID: "t1") { Text("body") }.markup.html
		#expect(!html.contains("class=\"\""), "an empty class attribute shipped: \(html)")
		#expect(!html.contains("class="), "a class attribute shipped by default: \(html)")
	}

	// MARK: - escaping

	@Test("a hostile title id is escaped inside aria-labelledby")
	func hostileTitleID() {
		let html = Dialog(titleID: "t\"1") { Text("body") }.markup.html
		#expect(
			html == "<div id=\"modal-overlay\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t&quot;1\">body</div></div>",
			"the title id did not escape: \(html)"
		)
	}

	// MARK: - focus marker

	@Test("no initial focus id emits no marker")
	func noInitialFocus() {
		let html = Dialog(titleID: "t1") { Text("body") }.markup.html
		#expect(!html.contains("data-focus-into"), "a focus marker shipped without an id: \(html)")
	}

	// `FocusInto`'s empty id means "the region itself": the marker ships bare and
	// the engine focuses the card instead of resolving an id. nil (no move at all)
	// and "" (move into the region) are different statements, so both are pinned.

	@Test("an empty initial focus id ships the bare region-self marker")
	func emptyInitialFocus() {
		let html = Dialog(titleID: "t1", initialFocusID: "") { Text("body") }.markup.html
		#expect(
			html == "<div id=\"modal-overlay\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\" data-focus-into>body</div></div>",
			"the empty-id marker is not the bare form: \(html)"
		)
	}

	// MARK: - content placement

	@Test("content renders inside the card, not the overlay")
	func contentInsideCard() {
		let html = Dialog(titleID: "t1") { Div { Text("body") } }.markup.html
		#expect(
			html == "<div id=\"modal-overlay\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\"><div>body</div></div></div>",
			"the content is not a child of the card: \(html)"
		)
	}
}
