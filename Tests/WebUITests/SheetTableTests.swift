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
		#expect(html.contains("<table class=\"table table--hoverable\" role=\"grid\">"))
		#expect(html.contains("<thead><tr><th>#</th><th scope=\"col\">A</th><th scope=\"col\">B</th><th scope=\"col\">C</th></tr></thead>"))
		#expect(html.contains("<tbody>"))
		#expect(!html.contains("data-component-id"))
		#expect(!html.contains("data-event"))
		#expect(!html.contains("grid-cell-"))
		#expect(!html.contains("id=\"i-"), "a static render mints no token ids: \(html)")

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

		// grid roles: every body row carries its one-based aria-rowindex and
		// every td is a gridcell with an explicit aria-selected state
		#expect(occurrences(of: "role=\"gridcell\"", in: html) == 9)
		#expect(occurrences(of: "aria-rowindex=\"1\"", in: html) == 1)
		#expect(occurrences(of: "aria-rowindex=\"2\"", in: html) == 1)
		#expect(occurrences(of: "aria-rowindex=\"3\"", in: html) == 1)
		#expect(html.contains("<tr aria-rowindex=\"1\"><th scope=\"row\">1</th>"))
		#expect(occurrences(of: "aria-selected=\"true\"", in: html) == 1)
		#expect(occurrences(of: "aria-selected=\"false\"", in: html) == 8)

		// values and cell shapes
		#expect(html.contains("<td data-ref=\"A1\" role=\"gridcell\" aria-selected=\"false\">hello</td>"))
		#expect(html.contains("<td data-ref=\"B1\" class=\"num\" role=\"gridcell\" aria-selected=\"false\">42</td>"))
		#expect(html.contains("<td data-ref=\"B2\" class=\"sheet__cell--selected\" role=\"gridcell\" aria-selected=\"true\"></td>"))
		#expect(html.contains("<td data-ref=\"C1\" role=\"gridcell\" aria-selected=\"false\"></td>"))
		#expect(occurrences(of: "class=\"num\"", in: html) == 1)
		#expect(occurrences(of: "sheet__cell--selected", in: html) == 1)
	}

	@Test("static rendering keeps the pinned bytes: roles, no per-cell ids")
	func staticBytes() {
		var session = SheetSession(rows: 1, columns: 2)
		session.model.engine.setValue(.text("hello"), at: CellAddress(row: 0, column: 0))
		session.model.engine.setValue(.number(42), at: CellAddress(row: 0, column: 1))
		session.model.selection.select(CellAddress(row: 0, column: 0))
		let html = WebUISheetTable(id: "grid", session: session, rows: 0..<1, columns: 0..<2).markup.html

		#expect(html == "<div class=\"table-wrap\" id=\"grid\"><table class=\"table table--hoverable\" role=\"grid\"><thead><tr><th>#</th><th scope=\"col\">A</th><th scope=\"col\">B</th></tr></thead><tbody><tr aria-rowindex=\"1\"><th scope=\"row\">1</th><td data-ref=\"A1\" class=\"sheet__cell--selected\" role=\"gridcell\" aria-selected=\"true\">hello</td><td data-ref=\"B1\" class=\"num\" role=\"gridcell\" aria-selected=\"false\">42</td></tr></tbody></table></div>")
	}

	@Test("static rendering marks only the active cell selected")
	func staticSelection() {
		let session = makeSession()
		let html = WebUISheetTable(id: "grid", session: session, rows: 0..<3, columns: 0..<3).markup.html

		// the anchor is B2: B2 is the only aria-selected="true" and the only
		// cell carrying the selected class; no row moves a class.
		#expect(!html.contains("tr--selected"))
		#expect(html.contains("<tr aria-rowindex=\"2\"><th scope=\"row\">2</th>"))
		#expect(occurrences(of: "aria-selected=\"true\"", in: html) == 1)
		#expect(html.contains("<td data-ref=\"B2\" class=\"sheet__cell--selected\" role=\"gridcell\" aria-selected=\"true\"></td>"))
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

		#expect(html.contains("<tr aria-rowindex=\"1\"><th scope=\"row\">1</th>"))
		#expect(occurrences(of: "aria-selected=\"true\"", in: html) == 1)
		#expect(html.contains("<td data-ref=\"A1\" class=\"sheet__cell--selected\" role=\"gridcell\" aria-selected=\"true\">hello</td>"))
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

	@Test("wired rendering emits the root routing pair and token ids on every td")
	func wiredRender() {
		let box = Box()
		let (html, _) = renderWired(box: box)

		let rootOpen = String(html.prefix(while: { $0 != ">" }))
		#expect(rootOpen.contains("class=\"table-wrap\""))
		#expect(rootOpen.contains("id=\"grid\""))
		#expect(rootOpen.contains("data-component-id=\"\(ComponentID(seed: "grid").value)\""))
		#expect(rootOpen.contains("data-event=\"click\""))

		let root = IDToken(seed: "grid")
		#expect(occurrences(of: "data-component-id=", in: html) == 1)
		#expect(occurrences(of: "id=\"grid-cell-", in: html) == 0, "the readable cell id spelling is gone")
		#expect(occurrences(of: "<td", in: html) == 9)
		// 9 cell regions, no row regions
		#expect(occurrences(of: " id=\"i-", in: html) == 9)
		for row in 0..<3 {
			for column in 0..<3 {
				let token = root.child("cell").child(row).child(column)
				#expect(html.contains("id=\"\(token.domID)\""))
				let a1 = CellAddress(row: row, column: column).a1
				#expect(html.contains("data-ref=\"\(a1)\""))
				#expect(html.contains("data-ref=\"\(a1)\" "))
				#expect(html.contains("role=\"gridcell\" aria-selected="))
			}
		}
	}

	@Test("a click on a cell routes (ref, cell address) to the typed handler")
	func clickDispatch() async {
		let box = Box()
		let (_, router) = renderWired(box: box)
		let root = ComponentID(seed: "grid")
		let cellToken = IDToken(seed: "grid").child("cell").child(1).child(1).domID

		_ = await router.handle(EventData(component: root, event: .click, data: ["targetId": .string(cellToken)]))

		#expect(box.calls.count == 1)
		#expect(box.calls.first?.ref == ElementRef.stable("grid"))
		#expect(box.calls.first?.address == CellAddress(row: 1, column: 1))
		#expect(box.calls.first?.address == CellAddress(a1: "B2"))
	}

	@Test("a malformed, foreign or non-cell targetId never calls the handler")
	func badTargets() async {
		let box = Box()
		let (_, router) = renderWired(box: box)
		let root = ComponentID(seed: "grid")
		let foreignCell = IDToken(seed: "other").child("cell").child(0).child(0).domID

		// the old readable spellings, the root's readable id, a row token and
		// another table's cell token all name nothing in the target map.
		for target in ["grid-cell-ZZZ", "grid-cell-A99", "grid-cell-A0", "grid-cell-A1junk",
			"grid-cell-B2", "grid-cell", "grid-cell-", "other-cell-A1", "nonsense", "grid",
			foreignCell, "i-00000000"] {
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

	@Test("label: names the role=grid table with aria-label")
	func labelNamesTheGrid() {
		let session = makeSession()
		let named = WebUISheetTable(id: "grid", session: session, rows: 0..<2, columns: 0..<2, label: "Ledger grid").markup.html
		#expect(named.contains(#"<table class="table table--hoverable" role="grid" aria-label="Ledger grid">"#), "label on the table: \(named)")
		#expect(!named.contains("aria-label=\"Ledger grid\"><div"), "aria-label belongs to the table")
		let unnamed = WebUISheetTable(id: "grid", session: session, rows: 0..<2, columns: 0..<2).markup.html
		#expect(!unnamed.contains("aria-label"), "no label: no attribute: \(unnamed)")
		let empty = WebUISheetTable(id: "grid", session: session, rows: 0..<2, columns: 0..<2, label: "").markup.html
		#expect(!empty.contains("aria-label"), "empty label: no attribute: \(empty)")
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
