import Testing
import WebUI
import WebUIServer
import WebUIWire

// MARK: - the server table/filter behaviour (WA-15)
//
// the retired `designer/assets/engine/features/table.js` and `filter.js` shards
// owned the table sort/filter and the filter-panel (combo/palette) consequences
// client-side. `Sources/WebUIServer/TableFilterBehaviour.swift` is the typed
// server replacement: `TableBehaviour` (sort + query), `FilterPanel` (token
// gate, template write-back, highlight, open state) and `BehaviourPatch` (the
// fragment answer).
//
// what these tests pin, in order: the sort toggle + `aria-sort`, the numeric vs
// text compare, the filter, the template insert and its clear, the token gate
// and its whole-token replacement, the arrow/Enter highlight, the native
// popover open marker, and a real router round-trip for sort, filter and
// insert whose fragment carries the focused field's stable id — the clean
// morph's control key, which is how focus survives the patch.

// MARK: - fixtures

private struct Row: Sendable, Equatable {
	let id: String
	let cells: [String]
}

private let rows: [Row] = [
	Row(id: "row-b", cells: ["beta", "20"]),
	Row(id: "row-a", cells: ["alpha", "3"]),
	Row(id: "row-c", cells: ["gamma", "100"]),
]

private let labels = ["hello", "help", "world"]

/// the table region's markup: the server's order, the active column's
/// `aria-sort`, and the filter field (which keeps its id across patches).
private func tableRegionHTML(_ table: TableBehaviour) -> String {
	var out = "<div id=\"table-region\">"
	out += "<input id=\"table-filter\" data-component-id=\"\(ComponentID(seed: "table-filter").value)\" data-event=\"input\" value=\"\(table.query)\">"
	out += "<table><thead><tr>"
	for (column, title) in ["Name", "Size"].enumerated() {
		var attrs = " data-component-id=\"\(ComponentID(seed: "table-sort-\(column)").value)\" data-event=\"click\""
		if let aria = table.ariaSort(column: column) { attrs += " aria-sort=\"\(aria)\"" }
		out += "<th scope=\"col\"\(attrs)>\(title)</th>"
	}
	out += "</tr></thead><tbody>"
	for index in table.order(rowCells: rows.map(\.cells)) {
		out += "<tr data-testid=\"\(rows[index].id)\"><td>\(rows[index].cells[0])</td><td>\(rows[index].cells[1])</td></tr>"
	}
	out += "</tbody></table></div>"
	return out
}

/// the source-field region's markup for one filter panel.
private func fieldHTML(_ panel: FilterPanel) -> String {
	var out = "<div id=\"filter-region\">"
	out += "<textarea id=\"composer\" data-component-id=\"\(ComponentID(seed: "composer").value)\" data-event=\"input\">\(panel.value)</textarea>"
	for index in panel.visible(labels: labels) {
		var attrs = " data-component-id=\"\(ComponentID(seed: "pick-\(labels[index])").value)\" data-event=\"click\""
		if panel.highlight == index, panel.isOpen { attrs += " data-highlight" }
		out += "<button id=\"item-\(index)\" type=\"button\" role=\"menuitem\" tabindex=\"-1\"\(attrs)>\(labels[index])</button>"
	}
	if let marker = panel.openMarker {
		out += "<div id=\"panel\" popover \(marker)></div>"
	}
	out += "</div>"
	return out
}

// MARK: - tables

@Suite("table and filter server behaviour")
struct TableFilterBehaviourTests {

	// MARK: sort toggle + aria-sort

	@Test("a header click toggles ascending to descending on the same column and ascends on a new one")
	func sortToggleFlipsAndMovesAriaSort() {
		var table = TableBehaviour()
		#expect(table.ariaSort(column: 1) == nil, "an unsorted table marks no header")

		let first = table.sortClick(column: 1)
		#expect(first == TableSortState(column: 1, direction: .ascending))
		#expect(table.ariaSort(column: 1) == "ascending")
		#expect(table.ariaSort(column: 0) == nil, "only the active header carries aria-sort")

		let second = table.sortClick(column: 1)
		#expect(second == TableSortState(column: 1, direction: .descending))
		#expect(table.ariaSort(column: 1) == "descending")

		let third = table.sortClick(column: 1)
		#expect(third == TableSortState(column: 1, direction: .ascending), "the descending click toggles back up")

		let moved = table.sortClick(column: 0)
		#expect(moved == TableSortState(column: 0, direction: .ascending), "a new column starts ascending")
		#expect(table.ariaSort(column: 1) == nil, "the old column loses its aria-sort")
		#expect(table.ariaSort(column: 0) == "ascending")
	}

	@Test("numeric cells sort numerically, text cells case-insensitively, and ties keep their order")
	func sortComparesNumericallyThenTextually() {
		#expect(TableSort.numeric("100") == 100)
		#expect(TableSort.numeric(" 1,200 ") == 1200, "commas and whitespace are stripped like the host's num")
		#expect(TableSort.numeric("12px") == nil)
		#expect(TableSort.numeric("") == nil)

		let bySize = TableSort.ordered(rows, cells: \.cells, column: 1, direction: .ascending).map(\.id)
		#expect(bySize == ["row-a", "row-b", "row-c"], "3 < 20 < 100 — numeric, not lexical")
		let bySizeDesc = TableSort.ordered(rows, cells: \.cells, column: 1, direction: .descending).map(\.id)
		#expect(bySizeDesc == ["row-c", "row-b", "row-a"])

		let byName = TableSort.ordered(rows, cells: \.cells, column: 0, direction: .ascending).map(\.id)
		#expect(byName == ["row-a", "row-b", "row-c"], "alpha < beta < gamma")

		// a case-only difference compares by the lowercased bytes and a tie is
		// stable: the incoming order survives.
		#expect(TableSort.compare("Beta", "beta") == 0)
		let tied = [Row(id: "first", cells: ["x", "1"]), Row(id: "second", cells: ["x", "2"]), Row(id: "third", cells: ["x", "10"])]
		#expect(TableSort.ordered(tied, cells: \.cells, column: 0, direction: .ascending).map(\.id) == ["first", "second", "third"])
		#expect(TableSort.ordered(tied, cells: \.cells, column: 1, direction: .ascending).map(\.id) == ["first", "second", "third"])

		// a missing cell reads as the empty string: text compare puts it first,
		// numeric compare treats it as text (the pair is not both numeric).
		#expect(TableSort.cell(["a"], 3) == "")
		#expect(TableSort.compare(TableSort.cell(["a"], 3), "b") < 0)
	}

	// MARK: filter -> rows

	@Test("a query keeps the rows whose text contains it case-insensitively; an empty query keeps all")
	func filterKeepsMatchingRows() {
		#expect(TableFilter.matches(rowText: "beta 20", query: ""))
		#expect(TableFilter.matches(rowText: "beta 20", query: "BET"))
		#expect(TableFilter.matches(rowText: "beta 20", query: "20"))
		#expect(!TableFilter.matches(rowText: "beta 20", query: "gamma"))
		#expect(TableFilter.rowText(["beta", "20"]) == "beta 20")

		var table = TableBehaviour()
		table.filter("bet")
		#expect(table.order(rowCells: rows.map(\.cells)) == [0], "only row-b (beta) stays")
		#expect(table.isHidden(rowCells: rows[0].cells) == false)
		#expect(table.isHidden(rowCells: rows[1].cells))
		#expect(table.isHidden(rowCells: rows[2].cells))

		table.filter("")
		#expect(table.order(rowCells: rows.map(\.cells)) == [0, 1, 2], "clearing the query restores every row")
		#expect(table.renderedCells(rows.map(\.cells)).allSatisfy { !$0.hidden })
	}

	@Test("the filter and the sort compose: the visible rows are sorted by the active column")
	func filterAndSortCompose() {
		var table = TableBehaviour()
		table.filter("a")           // beta, alpha, gamma all contain an "a"
		table.sortClick(column: 1)  // numeric ascending: 3, 20, 100
		#expect(table.order(rowCells: rows.map(\.cells)) == [1, 0, 2])

		table.filter("al")          // alpha only
		#expect(table.order(rowCells: rows.map(\.cells)) == [1])
		table.sortClick(column: 1)  // descending, same one row
		#expect(table.order(rowCells: rows.map(\.cells)) == [1])

		table.filter("")
		table.sortClick(column: 1)  // ascending again
		#expect(table.order(rowCells: rows.map(\.cells)) == [1, 0, 2])
	}

	// MARK: insert template + clear

	@Test("the template write-back strips the typed run and lands the caret after the insert")
	func templateInsertStripsTheTypedRun() {
		let panel = FilterPanel(template: "{value} ", clearsQuery: true, value: "hel")
		let inserted = panel.insertion(item: "help")
		#expect(inserted.value == "help ", "the typed run is stripped, the template inserted: \(inserted.value)")
		#expect(inserted.caret == 5)

		// the item's trimmed text replaces every `{value}` occurrence.
		let doubled = FilterPanel(template: "[{value}] {value}", clearsQuery: true, value: "wor")
		#expect(doubled.insertion(item: " world ").value == "[world] world")

		// no clear and no token prefix: the insert lands at the caret, the value
		// before it untouched.
		let atCaret = FilterPanel(template: "{value} ", value: "hel").insertion(item: "hello", in: "hel", caret: 0)
		#expect(atCaret.value == "hello hel")
		#expect(atCaret.caret == 6, "the caret follows the inserted text")
		let mid = FilterPanel(template: "{value} ", clearsQuery: true).insertion(item: "hello", in: "hello world", caret: 6)
		#expect(mid.value == "hello hello world", "a caret after a space strips nothing, the tail stays: \(mid.value)")
		let midRun = FilterPanel(template: "{value} ", clearsQuery: true).insertion(item: "hello", in: "hello world", caret: 5)
		#expect(midRun.value == "hello  world", "the run before the caret is stripped, the tail keeps its leading space: \(midRun.value)")

		// a read-only list (no template) writes nothing back.
		let readOnly = FilterPanel(value: "hel")
		#expect(readOnly.insertion(item: "help").value == "hel")
	}

	@Test("selecting an item writes the template back, closes the panel and drops the highlight")
	func selectWritesBackAndCloses() {
		var panel = FilterPanel(template: "{value} ", clearsQuery: true, value: "hel", highlight: 0, isOpen: true)
		_ = panel.input("hel", labels: labels)
		let picked = panel.select(item: "help", labels: labels)
		#expect(picked.value == "help ")
		#expect(panel.value == "help ")
		#expect(panel.isOpen == false)
		#expect(panel.highlight == nil)
		#expect(panel.openMarker == nil)
	}

	// MARK: token form

	@Test("the token form gates on the prefix and scopes the query to the last token")
	func tokenFormGatesAndScopes() {
		#expect(FilterPanel.split("/|#composer").prefix == "/")
		#expect(FilterPanel.split("/|#composer").source == "#composer")
		#expect(FilterPanel.split("#composer").prefix == "")
		#expect(FilterPanel.split("#composer").source == "#composer")

		let plain = FilterPanel(prefix: "/", value: "hel")
		#expect(plain.gated == false, "a token without the prefix is not a query")
		#expect(plain.query == "")

		let gated = FilterPanel(prefix: "/", value: "/hel")
		#expect(gated.gated)
		#expect(gated.query == "hel")
		#expect(gated.token == "/hel")

		let last = FilterPanel(prefix: "/", value: "hello /wor")
		#expect(last.token == "/wor", "the last token, not the whole field")
		#expect(last.query == "wor")

		let bare = FilterPanel(prefix: "/", value: "/")
		#expect(bare.gated)
		#expect(bare.query == "", "a bare prefix is an empty query")
		#expect(bare.visible(labels: labels) == [0, 1, 2])

		let later = FilterPanel(prefix: "/", value: "/hel x")
		#expect(later.gated == false, "the token at the caret is `x`, which has no prefix")
		#expect(later.query == "")

		// an explicit caret scopes the token: caret 4 of "/hel x" is the "/hel" token.
		let atCaret = FilterPanel(prefix: "/", value: "/hel x", caret: 4)
		#expect(atCaret.token == "/hel")
		#expect(atCaret.query == "hel")
		#expect(atCaret.resolvedCaret == 4)

		// the whole-value form queries the whole field.
		let whole = FilterPanel(value: "BET")
		#expect(whole.gated)
		#expect(whole.query == "bet")
		#expect(whole.visible(labels: labels).isEmpty)
	}

	@Test("a token-form selection replaces the whole token — prefix included — and keeps the tail")
	func tokenFormSelectionReplacesTheToken() {
		var slash = FilterPanel(prefix: "/", template: "{value} ", value: "hello /wor")
		_ = slash.input("hello /wor", labels: labels)
		#expect(slash.isOpen)
		let picked = slash.select(item: "world", labels: labels)
		#expect(picked.value == "hello world ", "the prefix went with the token: \(picked.value)")

		var leading = FilterPanel(prefix: "/", template: "{value} ", value: "/hel")
		_ = leading.input("/hel", labels: labels)
		#expect(leading.select(item: "hello", labels: labels).value == "hello ")

		// the caret in the middle of "/hel x" replaces only the token before it.
		let mid = FilterPanel(prefix: "/", template: "{value} ").insertion(item: "hello", in: "/hel x", caret: 4)
		#expect(mid.value == "hello  x", "the tail after the caret keeps its own leading space: \(mid.value)")
	}

	// MARK: keyboard

	@Test("the highlight steps over the visible rows and wraps; Enter selects the highlighted row")
	func keyboardStepsAndSelects() {
		var panel = FilterPanel(prefix: "/", template: "{value} ")
		panel.input("/hel", labels: labels)
		#expect(panel.isOpen, "a gated token opens the panel")
		#expect(panel.highlight == 0, "the first visible row starts highlighted")
		#expect(panel.visible(labels: labels) == [0, 1])

		panel.step(1, labels: labels)
		#expect(panel.highlight == 1)
		panel.step(1, labels: labels)
		#expect(panel.highlight == 0, "ArrowDown wraps to the first visible row")
		panel.step(-1, labels: labels)
		#expect(panel.highlight == 1, "ArrowUp wraps to the last visible row")

		#expect(panel.highlightedSelection == 1, "Enter owns the highlighted row")
		let picked = panel.select(item: labels[panel.highlightedSelection!], labels: labels)
		#expect(picked.value == "help ")
		#expect(panel.isOpen == false)
		#expect(panel.highlightedSelection == nil, "a closed panel owns no Enter")

		// the whole-value form keeps the panel open and steps from the first row.
		var whole = FilterPanel(template: "{value} ", clearsQuery: true)
		whole.input("", labels: labels)
		#expect(whole.isOpen)
		#expect(whole.highlight == nil, "the whole-value form starts with no highlight")
		whole.step(1, labels: labels)
		#expect(whole.highlight == 0, "ArrowDown with no highlight lands on the first visible row")
		whole.step(-1, labels: labels)
		#expect(whole.highlight == 2, "ArrowUp with no highlight lands on the last visible row")

		// Escape closes and drops the highlight.
		whole.dismiss()
		#expect(whole.isOpen == false)
		#expect(whole.highlight == nil)
	}

	@Test("the panel's open state is the native popover's data-popover server-open marker")
	func openStateIsTheNativePopoverMarker() {
		var panel = FilterPanel(prefix: "/", template: "{value} ")
		#expect(panel.openMarker == nil, "a closed panel renders no marker")
		panel.input("/hel", labels: labels)
		#expect(panel.openMarker == "data-popover", "the open panel renders the boot bridge's marker")
		#expect(panel.isOpen)
		panel.input("hel", labels: labels)
		#expect(panel.isOpen == false)
		#expect(panel.openMarker == nil)
		#expect(panel.highlight == nil)
		#expect(!panel.isOpen)
	}

	// MARK: the router round-trip: a sort, a filter and an insert; focus survives

	@Test("a header click through the router answers a fragment with aria-sort and the new row order")
	func routerSortRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(TableBehaviour())
		let session = RenderSessionID("table-page")
		router.begin(session)
		for column in 0..<2 {
			router.register(outcome: { _ in
				store.commit { _ = $0.sortClick(column: column) }
				return BehaviourPatch.replace("table-region") {
					Raw(.trusted(tableRegionHTML(store.read())))
				}
			}, for: ComponentID(seed: "table-sort-\(column)"), in: session)
		}

		let ascending = await router.dispatch(click("table-sort-1"), in: session)
		let ascHTML = try #require(ascending.fragments.first).html
		#expect(ascHTML.contains("aria-sort=\"ascending\""), "the active header is marked: \(ascHTML)")
		#expect(ascHTML.contains("row-a") && ascHTML.contains("row-b") && ascHTML.contains("row-c"))
		let ascOrder = ["row-a", "row-b", "row-c"].map { ascHTML.range(of: $0)!.lowerBound }
		#expect(ascOrder == ascOrder.sorted(), "3 < 20 < 100 renders in order: \(ascHTML)")

		let descending = await router.dispatch(click("table-sort-1"), in: session)
		let descHTML = try #require(descending.fragments.first).html
		#expect(descHTML.contains("aria-sort=\"descending\""))
		let descOrder = ["row-c", "row-b", "row-a"].map { descHTML.range(of: $0)!.lowerBound }
		#expect(descOrder == descOrder.sorted(), "one click toggles down: \(descHTML)")
	}

	@Test("a filter input through the router answers filtered rows and keeps the field's stable id")
	func routerFilterRoundTripKeepsTheFieldIdentity() async throws {
		let router = EventRouter()
		let store = Store(TableBehaviour())
		let session = RenderSessionID("filter-page")
		router.begin(session)
		router.register(outcome: { event in
			store.commit { $0.filter(event.value ?? "") }
			return BehaviourPatch.replace("table-region") {
				Raw(.trusted(tableRegionHTML(store.read())))
			}
		}, for: ComponentID(seed: "table-filter"), in: session)

		let before = tableRegionHTML(store.read())
		let fieldID = "<input id=\"table-filter\""
		#expect(before.contains(fieldID), "the fixture render carries the stable field id")

		let outcome = await router.dispatch(
			EventData(
				component: ComponentID(seed: "table-filter"),
				event: .input,
				data: ["value": .string("bet")]
			),
			in: session
		)
		let fragments = outcome.fragments
		#expect(fragments.count == 1)
		#expect(fragments.first?.id == "table-region")
		let html = try #require(fragments.first).html
		#expect(html.contains("row-b") && !html.contains("row-a") && !html.contains("row-c"),
			"only the matching row survives: \(html)")
		#expect(html.contains(" value=\"bet\""), "the patch echoes the query in the field: \(html)")
		#expect(html.contains(fieldID), "the patch keeps the filter field's stable id — the clean morph's control key, so focus survives: \(html)")
		#expect(store.read().query == "bet")
	}

	@Test("an item click through the router writes the template back and keeps the composer's id")
	func routerInsertRoundTripKeepsTheFieldIdentity() async throws {
		let router = EventRouter()
		let store = Store(FilterPanel(template: "{value} ", clearsQuery: true))
		let session = RenderSessionID("panel-page")
		router.begin(session)
		router.register(outcome: { event in
			store.commit { _ = $0.input(event.value ?? "", labels: labels) }
			return BehaviourPatch.replace("filter-region") {
				Raw(.trusted(fieldHTML(store.read())))
			}
		}, for: ComponentID(seed: "composer"), in: session)
		for label in labels {
			router.register(outcome: { _ in
				store.commit { _ = $0.select(item: label, labels: labels) }
				return BehaviourPatch.replace("filter-region") {
					Raw(.trusted(fieldHTML(store.read())))
				}
			}, for: ComponentID(seed: "pick-\(label)"), in: session)
		}

		let typed = await router.dispatch(
			EventData(component: ComponentID(seed: "composer"), event: .input, data: ["value": .string("hel")]),
			in: session
		)
		let filtered = try #require(typed.fragments.first).html
		#expect(filtered.contains(">hello<") && filtered.contains(">help<") && !filtered.contains(">world<"),
			"typing filters the palette server-side: \(filtered)")

		let picked = await router.dispatch(click("pick-help"), in: session)
		let inserted = try #require(picked.fragments.first).html
		#expect(inserted.contains("<textarea id=\"composer\""), "the patch keeps the composer's stable id: \(inserted)")
		#expect(inserted.contains(">help </textarea>"), "the template replaced the typed run: \(inserted)")
		#expect(store.read().value == "help ")
	}

	@Test("a keydown through the router steps the highlight and Enter selects inside the token form")
	func routerKeyboardRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(FilterPanel(prefix: "/", template: "{value} "))
		let session = RenderSessionID("slash-page")
		router.begin(session)
		router.register(outcome: { event in
			if event.event == .keydown {
				switch event.key {
					case "ArrowDown": store.commit { $0.step(1, labels: labels) }
					case "ArrowUp": store.commit { $0.step(-1, labels: labels) }
					case "Enter":
						store.commit { state in
							guard let highlight = state.highlightedSelection, highlight < labels.count else { return }
							_ = state.select(item: labels[highlight], labels: labels)
						}
					default: break
				}
			} else {
				store.commit { _ = $0.input(event.value ?? "", labels: labels) }
			}
			return BehaviourPatch.replace("filter-region") {
				Raw(.trusted(fieldHTML(store.read())))
			}
		}, for: ComponentID(seed: "composer"), in: session)

		let typed = await router.dispatch(
			EventData(component: ComponentID(seed: "composer"), event: .input, data: ["value": .string("/hel")]),
			in: session
		)
		let opened = try #require(typed.fragments.first).html
		#expect(opened.contains("popover data-popover"), "the gated token opens the native popover panel: \(opened)")
		#expect(opened.contains("data-highlight"), "the first visible row is highlighted: \(opened)")

		let down = await router.dispatch(
			EventData(component: ComponentID(seed: "composer"), event: .keydown, data: ["key": .string("ArrowDown")]),
			in: session
		)
		let stepped = try #require(down.fragments.first).html
		let lit = stepped.components(separatedBy: "data-highlight").count - 1
		#expect(lit == 1, "exactly one row is highlighted: \(stepped)")
		#expect(stepped.contains(">help</button>"), "the second visible row is in the markup")
		#expect(store.read().highlight == 1)

		let enter = await router.dispatch(
			EventData(component: ComponentID(seed: "composer"), event: .keydown, data: ["key": .string("Enter")]),
			in: session
		)
		let selected = try #require(enter.fragments.first).html
		#expect(store.read().value == "help ", "Enter selected the highlighted row: \(store.read().value)")
		#expect(store.read().isOpen == false)
		#expect(!selected.contains("data-popover"), "the panel closed after the selection: \(selected)")
	}

	// MARK: zero-waste transform parity

	@Test("pre-extracted sort keys match the reference comparator across mixed cells")
	func sortKeysMatchTheReferenceComparator() {
		var mismatched: [String] = []
		for left in parityCells {
			for right in parityCells {
				if TableSort.compare(left, right) != referenceCompare(left, right) {
					mismatched.append("\(left.debugDescription) vs \(right.debugDescription)")
				}
			}
		}
		#expect(mismatched.isEmpty, "compare disagrees with the reference: \(mismatched.prefix(5))")

		let numericInputs = parityCells + ["1 2", ",", ", ,", "-\u{09}1 ", "0x10", "١٢٣"]
		for text in numericInputs {
			let actual = TableSort.numeric(text)
			let expected = referenceNumeric(text)
			if let actual, let expected {
				#expect(actual == expected, "numeric(\(text.debugDescription)): \(actual) != \(expected)")
			} else {
				#expect(actual == nil && expected == nil, "numeric(\(text.debugDescription)) nil mismatch")
			}
		}

		let cells = parityRows()
		for column in [-1, 0, 1, 2, 5] {
			for direction in [TableSortDirection.ascending, .descending] {
				let actual = TableSort.orderedIndices(rowCells: cells, column: column, direction: direction)
				let expected = referenceOrderedIndices(rowCells: cells, column: column, direction: direction)
				#expect(actual == expected, "orderedIndices column \(column) \(direction)")
			}
		}
	}

	@Test("TableBehaviour.order matches the reference filter-then-sort for empty and matching queries")
	func behaviourOrderMatchesReference() {
		let cells = parityRows()
		let sorts: [TableSortState?] = [
			nil,
			TableSortState(column: 0, direction: .ascending),
			TableSortState(column: 1, direction: .descending),
			TableSortState(column: 2, direction: .ascending),
			TableSortState(column: 9, direction: .descending),
		]
		for query in ["", "a", "ALPHA", "é", "1", ",", "🙂", "zzz"] {
			for sort in sorts {
				let behaviour = TableBehaviour(sort: sort, query: query)
				let actual = behaviour.order(rowCells: cells)
				let expected = referenceOrder(rowCells: cells, query: query, sort: sort)
				#expect(actual == expected, "order for query \(query.debugDescription) sort \(String(describing: sort))")
			}
		}
	}

	@Test("renderedCells keeps the filtered rows in rendered order and never marks a kept row hidden")
	func renderedCellsMatchesOrderAndVisibility() {
		let cells = parityRows()
		let sorts: [TableSortState?] = [
			nil,
			TableSortState(column: 1, direction: .ascending),
			TableSortState(column: 2, direction: .descending),
		]
		for query in ["", "a", "BETA", "é", "zzz"] {
			for sort in sorts {
				let behaviour = TableBehaviour(sort: sort, query: query)
				let order = behaviour.order(rowCells: cells)
				let rendered = behaviour.renderedCells(cells)
				#expect(rendered.map { $0.cells } == order.map { cells[$0] })
				#expect(rendered.allSatisfy { !$0.hidden }, "every kept row is visible")
				for (index, row) in cells.enumerated() where behaviour.isHidden(rowCells: row) {
					#expect(!order.contains(index), "a hidden row \(index) is not rendered")
				}
			}
		}
	}

	@Test("visibleIndices keeps every row for an empty query and matches case-insensitively otherwise")
	func visibleIndicesHoistsEmptyQueryAndCase() {
		let texts = ["beta 20", "Alpha 3", "GAMMA 100", "", "éclair"]
		#expect(TableFilter.visibleIndices(rowTexts: texts, query: "") == [0, 1, 2, 3, 4])
		#expect(TableFilter.visibleIndices(rowTexts: texts, query: "BET") == [0])
		#expect(TableFilter.visibleIndices(rowTexts: texts, query: "gamma") == [2])
		#expect(TableFilter.visibleIndices(rowTexts: texts, query: "ÉCLAIR") == [4])
		#expect(TableFilter.visibleIndices(rowTexts: texts, query: "missing") == [])
		#expect(TableFilter.visibleIndices(rowTexts: [], query: "x") == [])
		#expect(TableFilter.visibleIndices(rowTexts: [], query: "") == [])
	}

	@Test("FilterPanel.token slices the run before the caret like the reference and gates the query")
	func filterPanelTokenMatchesTheReferenceSlice() {
		let values = [
			"", "hel", "/hel", "hello /wor", "/hel x", "  /wor  ",
			"a\u{09}b", "a\nb", "a\rb", "é /ü", "/héllo wörld", "   ", "/",
		]
		let carets: [Int?] = [nil, 0, 1, 2, 3, 4, 5, 7, 100, -3]
		for value in values {
			for caret in carets {
				let panel = FilterPanel(prefix: "/", value: value, caret: caret)
				let expectedToken = referenceToken(value, caret: caret)
				let label = "value \(value.debugDescription) caret \(String(describing: caret))"
				#expect(panel.token == expectedToken, "token for \(label): \(panel.token.debugDescription)")
				let expectedResolved = caret.map { max(0, min($0, value.count)) } ?? value.count
				#expect(panel.resolvedCaret == expectedResolved, "resolvedCaret for \(label)")
				let gated = expectedToken.hasPrefix("/")
				#expect(panel.gated == gated, "gated for \(label)")
				#expect(
					panel.query == (gated ? String(expectedToken.dropFirst(1)).lowercased() : ""),
					"query for \(label)"
				)
			}
		}
	}

	@Test("input derives the highlight from the visible set it answers")
	func inputDerivesHighlightFromItsVisibleSet() {
		var panel = FilterPanel(prefix: "/", template: "{value} ")
		let first = panel.input("/h", labels: labels)
		#expect(first == [0, 1])
		#expect(panel.highlight == 0)

		panel.step(1, labels: labels)
		#expect(panel.highlight == 1)
		let narrowed = panel.input("/hel", labels: labels)
		#expect(narrowed == [0, 1])
		#expect(panel.highlight == 1, "a still-visible highlight is kept")

		let dropped = panel.input("/wo", labels: labels)
		#expect(dropped == [2])
		#expect(panel.highlight == 2, "a dropped highlight moves to the first visible row")

		var whole = FilterPanel(template: "{value} ", value: "x", highlight: 2, isOpen: false)
		let all = whole.input("HEL", labels: labels)
		#expect(all == [0, 1])
		#expect(whole.isOpen)
		#expect(whole.highlight == nil, "the whole-value form keeps no highlight")

		var closing = FilterPanel(prefix: "/", value: "/hel", highlight: 1, isOpen: true)
		let none = closing.input("hel", labels: labels)
		#expect(none == [0, 1, 2], "a closed token panel queries nothing")
		#expect(!closing.isOpen)
		#expect(closing.highlight == nil)

		var empty = FilterPanel(prefix: "/", value: "/zzz", highlight: 0, isOpen: true)
		let noMatches = empty.input("/zzz", labels: labels)
		#expect(noMatches.isEmpty)
		#expect(empty.highlight == nil)
	}
}

// MARK: - parity oracles (the pre-R1-P2c reference transforms)

/// the sort-compare corpus: numerics, separators, case variants and non-ascii text.
private let parityCells: [String] = [
	"", " ", " 0 ", "-1", "+2.5", "1e3", "1,200", " 1,200 ", "12px", "NaN", "Infinity",
	"alpha", "Alpha", "ALPHA", "beta", "Beta", "gamma", "a", "aa", "ab",
	"é", "É", "ß", "SS", "Ω", "ω", "🙂", "x\u{09} y", "\n", "z",
]

private func parityRows() -> [[String]] {
	var rows = [[String]]()
	for round in 0..<4 {
		for (offset, value) in parityCells.enumerated() {
			let second = parityCells[(offset + round * 7) % parityCells.count]
			let third = offset % 2 == 0 ? "\(offset)" : "\(parityCells.count - offset)"
			rows.append([value, second, third])
		}
	}
	rows.append([])
	rows.append(["only"])
	return rows
}

private func referenceNumeric(_ text: String) -> Double? {
	var compact = ""
	for scalar in text.unicodeScalars {
		if scalar == "," || scalar == " " || scalar.value == 0x09 || scalar == "\n" || scalar == "\r" { continue }
		compact.unicodeScalars.append(scalar)
	}
	guard !compact.isEmpty, let value = Double(compact), value.isFinite else { return nil }
	return value
}

private func referenceTrimmed(_ text: String) -> String {
	func isSpace(_ scalar: Unicode.Scalar) -> Bool {
		scalar == " " || scalar.value == 0x09 || scalar == "\n" || scalar == "\r"
	}
	let scalars = text.unicodeScalars
	var start = scalars.startIndex
	var end = scalars.endIndex
	while start < end, isSpace(scalars[start]) { start = scalars.index(after: start) }
	while end > start {
		let before = scalars.index(before: end)
		guard isSpace(scalars[before]) else { break }
		end = before
	}
	return String(scalars[start..<end])
}

private func referenceCell(_ cells: [String], _ column: Int) -> String {
	guard column >= 0, column < cells.count else { return "" }
	return referenceTrimmed(cells[column])
}

private func referenceCompare(_ left: String, _ right: String) -> Int {
	if let l = referenceNumeric(left), let r = referenceNumeric(right) {
		if l < r { return -1 }
		if l > r { return 1 }
		return 0
	}
	let a = Array(left.lowercased().utf8)
	let b = Array(right.lowercased().utf8)
	let shared = min(a.count, b.count)
	for index in 0..<shared where a[index] != b[index] {
		return a[index] < b[index] ? -1 : 1
	}
	if a.count == b.count { return 0 }
	return a.count < b.count ? -1 : 1
}

private func referenceOrderedIndices(rowCells: [[String]], column: Int, direction: TableSortDirection) -> [Int] {
	rowCells.indices.sorted { left, right in
		let result = referenceCompare(referenceCell(rowCells[left], column), referenceCell(rowCells[right], column))
		if result == 0 { return left < right }
		return direction == .ascending ? result < 0 : result > 0
	}
}

private func referenceOrder(rowCells: [[String]], query: String, sort: TableSortState?) -> [Int] {
	let texts = rowCells.map { $0.map(referenceTrimmed).joined(separator: " ") }
	let needle = query.lowercased()
	let visible = rowCells.indices.filter { needle.isEmpty || texts[$0].lowercased().contains(needle) }
	guard let sort else { return visible }
	return visible.sorted { left, right in
		let result = referenceCompare(
			referenceCell(rowCells[left], sort.column),
			referenceCell(rowCells[right], sort.column)
		)
		if result == 0 { return left < right }
		return sort.direction == .ascending ? result < 0 : result > 0
	}
}

private func referenceToken(_ value: String, caret: Int?) -> String {
	let resolved = caret.map { max(0, min($0, value.count)) } ?? value.count
	let head = String(value.prefix(resolved))
	var run = ""
	for character in head.reversed() {
		if character == " " || character == "\u{09}" || character == "\n" || character == "\r" { break }
		run = String(character) + run
	}
	return run
}

private func click(_ id: String) -> EventData {
	EventData(component: ComponentID(seed: id), event: .click)
}
