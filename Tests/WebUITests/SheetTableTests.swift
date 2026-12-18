import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWorkspaces

@Suite struct SheetTableTests {

	/// the handler recorder, mutex-backed: every capture happens on the
	/// router's task, every read here.
	private final class Box: Sendable {
		private struct State: Sendable {
			var calls: [(ref: ElementRef, address: CellAddress)] = []
		}

		private let state = Mutex(State())

		var calls: [(ref: ElementRef, address: CellAddress)] { state.withLock { $0.calls } }

		func record(_ ref: ElementRef, _ address: CellAddress) {
			state.withLock { $0.calls.append((ref: ref, address: address)) }
		}
	}

	/// a 3 × 3 session: A1 text, B1 numeric, C1 empty, anchor on the empty B2.
	private func makeSession() -> SheetSession {
		var session = SheetSession(rows: 3, columns: 3)
		session.model.engine.setValue(.text("hello"), at: CellAddress(row: 0, column: 0))
		session.model.engine.setValue(.number(42), at: CellAddress(row: 0, column: 1))
		session.model.selection.select(CellAddress(row: 1, column: 1))
		return session
	}

	private func occurrences(of needle: String, in haystack: String) -> Int {
		haystack.components(separatedBy: needle).count - 1
	}

	@Test("static rendering emits no routing pair and no per-cell ids")
	func staticRender() {
		let session = makeSession()
		let html = WebUISheetTable(id: "grid", session: session, rows: 0..<3, columns: 0..<3).markup.html

		#expect(html.hasPrefix("<div class=\"table-wrap\" id=\"grid\">"))
		#expect(html.contains("<table class=\"table table--hoverable\">"))
		#expect(html.contains("<thead><tr><th>#</th><th scope=\"col\">A</th><th scope=\"col\">B</th><th scope=\"col\">C</th></tr></thead>"))
		#expect(html.contains("<tbody>"))
		#expect(!html.contains("data-component-id"))
		#expect(!html.contains("data-event"))
		#expect(!html.contains("grid-cell-"))

		// every td carries its a1 ref; the row header is the 1-based row number
		#expect(occurrences(of: "<td", in: html) == 9)
		#expect(occurrences(of: "data-ref=", in: html) == 9)
		for row in 0..<3 {
			for column in 0..<3 {
				let a1 = CellAddress(row: row, column: column).a1
				#expect(html.contains("data-ref=\"\(a1)\""))
			}
		}
		#expect(html.contains("<th scope=\"row\">1</th>"))
		#expect(html.contains("<th scope=\"row\">3</th>"))

		// values and cell shapes
		#expect(html.contains("<td data-ref=\"A1\">hello</td>"))
		#expect(html.contains("<td data-ref=\"B1\" class=\"num\">42</td>"))
		#expect(html.contains("<td data-ref=\"C1\"></td>"))
		#expect(occurrences(of: "class=\"num\"", in: html) == 1)
	}

	@Test("static rendering marks the active row and only the active cell selected")
	func staticSelection() {
		let session = makeSession()
		let html = WebUISheetTable(id: "grid", session: session, rows: 0..<3, columns: 0..<3).markup.html

		// the anchor is B2: row 2 is tr--selected, B2 is the only aria-selected
		#expect(occurrences(of: "tr--selected", in: html) == 1)
		#expect(html.contains("<tr class=\"tr--selected\"><th scope=\"row\">2</th>"))
		#expect(occurrences(of: "aria-selected=\"true\"", in: html) == 1)
		#expect(html.contains("<td data-ref=\"B2\" aria-selected=\"true\"></td>"))
	}

	@Test("the selected override wins over the session anchor")
	func selectedOverride() {
		let session = makeSession()
		let html = WebUISheetTable(
			id: "grid",
			session: session,
			rows: 0..<3,
			columns: 0..<3,
			selected: CellAddress(row: 0, column: 0)
		).markup.html

		#expect(html.contains("<tr class=\"tr--selected\"><th scope=\"row\">1</th>"))
		#expect(occurrences(of: "aria-selected=\"true\"", in: html) == 1)
		#expect(html.contains("<td data-ref=\"A1\" aria-selected=\"true\">hello</td>"))
	}

	private func renderWired(box: Box, id: String = "grid") -> (html: String, router: EventRouter) {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let session = makeSession()
		let html = RenderContext.$current.withValue(context) {
			WebUISheetTable(id: id, session: session, rows: 0..<3, columns: 0..<3)
				.onSelect { ref, address in
					box.record(ref, address)
					return .fragments([])
				}
				.markup.html
		}
		return (html, router)
	}

	@Test("wired rendering emits the root routing pair and a per-cell id on every td")
	func wiredRender() {
		let box = Box()
		let (html, _) = renderWired(box: box)

		let rootOpen = String(html.prefix(while: { $0 != ">" }))
		#expect(rootOpen.contains("class=\"table-wrap\""))
		#expect(rootOpen.contains("id=\"grid\""))
		#expect(rootOpen.contains("data-component-id=\"\(ComponentID(seed: "grid").value)\""))
		#expect(rootOpen.contains("data-event=\"click\""))

		#expect(occurrences(of: "data-component-id=", in: html) == 1)
		#expect(occurrences(of: "id=\"grid-cell-", in: html) == 9)
		#expect(occurrences(of: "<td", in: html) == 9)
		for row in 0..<3 {
			for column in 0..<3 {
				let a1 = CellAddress(row: row, column: column).a1
				#expect(html.contains("id=\"grid-cell-\(a1)\""))
			}
		}
	}

	@Test("a click on a cell routes (ref, cell address) to the typed handler")
	func clickDispatch() async {
		let box = Box()
		let (_, router) = renderWired(box: box)
		let root = ComponentID(seed: "grid")

		_ = await router.handle(EventData(component: root, event: .click, data: ["targetId": "grid-cell-B2"]))

		#expect(box.calls.count == 1)
		#expect(box.calls.first?.ref == ElementRef.stable("grid"))
		#expect(box.calls.first?.address == CellAddress(row: 1, column: 1))
		#expect(box.calls.first?.address == CellAddress(a1: "B2"))
	}

	@Test("a malformed, out-of-bounds or non-cell targetId never calls the handler")
	func badTargets() async {
		let box = Box()
		let (_, router) = renderWired(box: box)
		let root = ComponentID(seed: "grid")

		for target in ["grid-cell-ZZZ", "grid-cell-A99", "grid-cell-A0", "grid-cell-A1junk",
			"grid-cell", "grid-cell-", "other-cell-A1", "nonsense", "grid"] {
			_ = await router.handle(EventData(component: root, event: .click, data: ["targetId": .string(target)]))
		}
		_ = await router.handle(EventData(component: root, event: .click, data: [:]))

		#expect(box.calls.isEmpty)
	}

	@Test("windows clamp to the sheet geometry and an empty window renders header only")
	func clampedWindows() {
		let session = makeSession()

		// rows and columns past the 3 × 3 geometry clamp to the addressable range
		let clamped = WebUISheetTable(id: "grid", session: session, rows: 1..<10, columns: 0..<9).markup.html
		#expect(occurrences(of: "<td", in: clamped) == 6)
		#expect(htmlHeaderLabels(clamped) == ["A", "B", "C"])
		#expect(clamped.contains("<th scope=\"row\">2</th>"))
		#expect(clamped.contains("<th scope=\"row\">3</th>"))
		#expect(!clamped.contains("<th scope=\"row\">1</th>"))
		#expect(!clamped.contains("data-ref=\"A4\""))
		#expect(!clamped.contains("<th scope=\"col\">D</th>"))

		// an empty range renders the header with no rows and no cells
		let empty = WebUISheetTable(id: "grid", session: session, rows: 2..<2, columns: 0..<3).markup.html
		#expect(htmlHeaderLabels(empty) == ["A", "B", "C"])
		#expect(occurrences(of: "<tr", in: empty) == 1)
		#expect(occurrences(of: "<td", in: empty) == 0)
		#expect(empty.contains("<tbody></tbody>"))
	}

	@Test("column labels follow the bijective base-26 spelling through AA")
	func columnLabels() {
		let session = SheetSession(rows: 1, columns: 28)
		let html = WebUISheetTable(id: "grid", session: session, rows: 0..<1, columns: 0..<28).markup.html

		#expect(CellAddress.columnLabel(25) == "Z")
		#expect(CellAddress.columnLabel(26) == "AA")
		#expect(CellAddress.columnLabel(27) == "AB")
		let labels = htmlHeaderLabels(html)
		#expect(labels.count == 28)
		#expect(labels.first == "A")
		#expect(labels[25] == CellAddress.columnLabel(25))
		#expect(labels[26] == CellAddress.columnLabel(26))
		#expect(labels[27] == CellAddress.columnLabel(27))
		#expect(html.contains("<th scope=\"col\">AA</th>"))
		#expect(html.contains("data-ref=\"AA1\""))
		#expect(html.contains("data-ref=\"AB1\""))
	}

	/// the `<th scope="col">…</th>` labels in document order.
	private func htmlHeaderLabels(_ html: String) -> [String] {
		let marker = "<th scope=\"col\">"
		var labels: [String] = []
		var remainder = Substring(html)
		while let start = remainder.range(of: marker) {
			let rest = remainder[start.upperBound...]
			guard let end = rest.range(of: "</th>") else { break }
			labels.append(String(rest[..<end.lowerBound]))
			remainder = rest[end.upperBound...]
		}
		return labels
	}
}
