import Testing
import WebUICore

// `Details` is the headless native disclosure. zero css opinion: the caller
// supplies the root attribute bag and the `<summary>`'s bag, and asks for the
// engine's open-state preservation only when it wants it.
//
// the root emit order is the contract a class-based disclosure layers on:
// `attributes` in caller order → `data-preserve-open` → `open`. the order is
// visible in the bytes, so every test here compares whole documents rather
// than searching for a substring: a wrapper, a stray class or a reordered
// attribute is a failure, not a detail.
//
// prove-it-fails: settling the root bag with `.attributes(...)` instead of
// emitting it in place turns the order tests red (`data-preserve-open` lands
// after `open`); passing `summaryAttributes` to the root turns the summary
// test red (`class` on `<details>`); emitting the behavior unconditionally
// turns the closed-preserve test red.

@Suite("headless details")
struct HeadlessDetailsTests {

	// MARK: - byte identity

	@Test("a bare closed details renders exactly as it did before the upgrade")
	func bareClosed() {
		let html = Details(summary: { Text("S") }, content: { Text("C") }).markup.html
		#expect(html == "<details><summary>S</summary>C</details>", "the closed bytes moved: \(html)")
	}

	@Test("a bare open details emits the open flag and nothing else")
	func bareOpen() {
		let html = Details(open: true, summary: { Text("S") }, content: { Text("C") }).markup.html
		#expect(html == "<details open><summary>S</summary>C</details>", "the open bytes moved: \(html)")
	}

	// MARK: - summary bag

	@Test("summary attributes land on the summary element and nowhere else")
	func summaryAttributesStayOnSummary() {
		let html = Details(
			summaryAttributes: [.class(ClassName("disclosure__summary")), .id("s1")],
			summary: { Text("S") },
			content: { Text("C") }
		).markup.html
		#expect(
			html == "<details><summary class=\"disclosure__summary\" id=\"s1\">S</summary>C</details>",
			"the summary bag did not settle on `<summary>` alone: \(html)"
		)
	}

	// MARK: - root bag

	@Test("root attributes keep the caller's order and precede the open flag")
	func rootAttributesPrecedeOpen() {
		let html = Details(
			open: true,
			attributes: [.class(ClassName("x")), .id("d1")],
			summary: { Text("S") },
			content: { Text("C") }
		).markup.html
		#expect(
			html == "<details class=\"x\" id=\"d1\" open><summary>S</summary>C</details>",
			"the root bag did not precede `open` in caller order: \(html)"
		)
	}

	// MARK: - preserve open

	@Test("preserveOpen emits the bare data-preserve-open attribute")
	func preserveOpenEmitsTheBareAttribute() {
		let html = Details(preserveOpen: true, summary: { Text("S") }, content: { Text("C") }).markup.html
		#expect(html == "<details data-preserve-open><summary>S</summary>C</details>", "the bare marker is wrong: \(html)")
	}

	@Test("preserveOpen false emits nothing for it")
	func preserveOpenFalseIsSilent() {
		let html = Details(preserveOpen: false, summary: { Text("S") }, content: { Text("C") }).markup.html
		#expect(!html.contains("data-preserve-open"), "the marker shipped for a false flag: \(html)")
		#expect(html == "<details><summary>S</summary>C</details>", "the silent path is not byte-identical: \(html)")
	}

	// MARK: - the shape H7 layers

	@Test("the open disclosure shape orders class, id, data-preserve-open, open")
	func disclosureOpenShape() {
		let html = Details(
			open: true,
			preserveOpen: true,
			attributes: [.class(ClassName("disclosure")), .id("d1")],
			summaryAttributes: [.class(ClassName("disclosure__summary"))],
			summary: { Text("Summary") },
			content: { Div(class: ClassName("disclosure__body")) { Text("body") } }
		).markup.html
		#expect(
			html ==
				"<details class=\"disclosure\" id=\"d1\" data-preserve-open open>"
				+ "<summary class=\"disclosure__summary\">Summary</summary>"
				+ "<div class=\"disclosure__body\">body</div></details>",
			"the layered open shape drifted: \(html)"
		)
	}

	@Test("the closed disclosure shape stops at data-preserve-open")
	func disclosureClosedShape() {
		let html = Details(
			preserveOpen: true,
			attributes: [.class(ClassName("disclosure")), .id("d1")],
			summaryAttributes: [.class(ClassName("disclosure__summary"))],
			summary: { Text("Summary") },
			content: { Div(class: ClassName("disclosure__body")) { Text("body") } }
		).markup.html
		#expect(
			html ==
				"<details class=\"disclosure\" id=\"d1\" data-preserve-open>"
				+ "<summary class=\"disclosure__summary\">Summary</summary>"
				+ "<div class=\"disclosure__body\">body</div></details>",
			"the layered closed shape drifted: \(html)"
		)
	}
}
