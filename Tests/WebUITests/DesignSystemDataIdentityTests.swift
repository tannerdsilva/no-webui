import Testing
import WebUI
import WebUIDesignSystem

// the data components' identity contract: every child id is a token derived from
// the component's own identity (`root.child("calendar.day").child(index)`), the
// drag vocabulary is the minted `DragGroup`, and the tag strip is the generated
// `SheetClass` token. a string folded from another string cannot pass here, and
// neither can an id two children share.

/// every value the markup carries for one attribute.
///
/// the preceding-whitespace group keeps `data-component-id="…"` and
/// `data-virtual-index="…"` out of an `id=` read: an id attribute starts a
/// token, so no other attribute's name can end in it.
private func values(of attribute: String, in html: String) -> [String] {
	guard let regex = try? Regex(#"(?:^|\s)\#(attribute)="([^"]*)""#) else { return [] }
	return html.matches(of: regex).map { String($0.output[1].substring ?? "") }
}

/// a handler the routed cases pass, so the routing anchor is exercised.
private let handler: EventHandler = { _ in [] }

/// whether `id` is the minted `i-<8 base36>` spelling.
private func isMinted(_ id: String) -> Bool {
	id.wholeMatch(of: /i-[0-9a-z]{8}/) != nil
}

@Suite("design-system data identity")
struct DesignSystemDataIdentityTests {

	// MARK: - calendar

	@Test("calendar: the day ids are structural, distinct and stable")
	func calendarDayIDs() {
		let days = (1...5).map { WebUICalendar.Day($0) }
		let first = WebUICalendar(month: "December", days: days, id: "cal", onChange: handler).markup.html
		let second = WebUICalendar(month: "December", days: days, id: "cal", onChange: handler).markup.html
		let ids = values(of: "id", in: first)

		#expect(ids.count == 5, "one id per day: \(first)")
		#expect(ids.allSatisfy(isMinted), "every day id is the minted spelling: \(ids)")
		#expect(Set(ids).count == 5, "no two days share an id: \(ids)")
		#expect(ids == values(of: "id", in: second), "a re-render mints the same five ids")
		#expect(!first.contains("cal-day"), "the interpolated spelling is gone: \(first)")
		#expect(first.contains("data-component-id=\"cal\""), "the routing anchor is untouched: \(first)")
	}

	@Test("calendar: the caller's id seeds the day tokens")
	func calendarInstancesDiffer() {
		let one = values(of: "id", in: WebUICalendar(month: "A", days: [.init(1)], id: "one").markup.html)
		let two = values(of: "id", in: WebUICalendar(month: "A", days: [.init(1)], id: "two").markup.html)

		#expect(one.count == 1 && two.count == 1, "one day id each: \(one) / \(two)")
		#expect(one != two, "two named calendars cannot share a day id: \(one) vs \(two)")
	}

	@Test("calendar: an unnamed grid mints a root and its day ids")
	func calendarUnnamed() {
		let html = WebUICalendar(month: "A", days: [.init(1), .init(2)]).markup.html
		let ids = values(of: "id", in: html)

		#expect(ids.count == 3, "the root plus one per day: \(html)")
		#expect(ids.allSatisfy(isMinted), "\(ids)")
		#expect(Set(ids).count == 3, "\(ids)")
	}

	@Test("calendar: the day ids derive from the grid, not from the day number")
	func calendarDayIDsAreStructural() {
		let html = WebUICalendar(month: "A", days: [.init(31), .init(31)], id: "cal").markup.html
		let ids = values(of: "id", in: html)

		#expect(ids.count == 2)
		#expect(Set(ids).count == 2, "two equal day numbers still get two ids: \(ids)")
	}

	// MARK: - timezone and country lists

	@Test("timezone picker: the entry ids are structural")
	func timeZoneEntryIDs() {
		let html = WebUITimeZonePicker(
			entries: [.init("Oslo", offset: "+01:00"), .init("Lima", offset: "-05:00")],
			id: "tz"
		).markup.html
		let ids = values(of: "id", in: html)

		#expect(ids.count == 2, "\(html)")
		#expect(ids.allSatisfy(isMinted), "\(ids)")
		#expect(Set(ids).count == 2, "\(ids)")
		#expect(!html.contains("tz-tz-"), "the interpolated spelling is gone: \(html)")
	}

	@Test("country picker: the row ids are structural")
	func countryRowIDs() {
		let html = WebUICountryPicker(
			entries: [.init(flag: "NO", name: "Norway", code: "NO", offset: "+01:00")],
			id: "cp"
		).markup.html
		let ids = values(of: "id", in: html)

		#expect(ids.count == 1, "\(html)")
		#expect(ids.allSatisfy(isMinted), "\(ids)")
		#expect(!html.contains("cp-row-"), "the interpolated spelling is gone: \(html)")
	}

	// MARK: - data sheet

	@Test("data sheet: the root and every preview cell mint an id")
	func dataSheetIDs() {
		let html = WebUIDataSheet(cells: [.init("A1", "1", num: true)]).markup.html
		let ids = values(of: "id", in: html)
		let refs = values(of: "data-ref", in: html)

		#expect(!refs.isEmpty, "the preview renders cells: \(html)")
		#expect(ids.count == refs.count + 1, "one id per cell plus the grid root: \(ids.count) ids for \(refs.count) cells")
		#expect(ids.allSatisfy(isMinted), "\(ids.prefix(4))…")
		#expect(Set(ids).count == ids.count, "no two cells share an id")
	}

	// MARK: - kanban

	@Test("kanban: the board names a minted drag group and scoped inputs")
	func kanbanIdentity() {
		let html = WebUIKanban(columns: [
			.init("Todo", cards: [.init("A"), .init("B")]),
			.init("Done", cards: []),
		], id: "board").markup.html

		let group = DragGroupName("board").groupName
		#expect(group.hasPrefix("dg-"), "the group is the minted spelling: \(group)")
		#expect(values(of: "data-drag-source", in: html) == [group, group], "both bodies name the minted group: \(html)")
		#expect(values(of: "data-drop-target", in: html) == [group, group], "and accept it: \(html)")

		let order = values(of: "data-reorder", in: html)
		let drops = values(of: "data-drop-input", in: html)
		let ids = values(of: "id", in: html)

		#expect(order.count == 1, "\(html)")
		#expect(drops == [drops[0], drops[0]], "one cards input for both bodies: \(drops)")
		#expect(order.allSatisfy(isMinted), "the order target is a scoped element id, not a string: \(order)")
		#expect(ids.contains(order[0]), "the input renders the id the order is written into: \(ids)")
		#expect(ids.contains(drops[0]), "the cards input renders the id the arrangement is written into: \(ids)")
		#expect(ids.filter(isMinted).count == 8, "two inputs, two columns, two bodies, two cards: \(ids)")
		#expect(ids.contains("board"), "the caller's id stays the board's readable id: \(ids)")
		for folded in ["board-order", "board-cards", "board-col-", "board-body-", "board-card-"] {
			#expect(!html.contains(folded), "no string-folded id survives (`\(folded)`): \(html)")
		}
	}

	@Test("kanban: the card tag strip renders the generated token")
	func kanbanTagStrip() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("A", tags: ["ui"])])], id: "board").markup.html

		#expect(SheetClass.kanbanCardTags.css == "kanban__card-tags")
		#expect(html.contains("class=\"kanban__card-tags\""), "the tag strip is the sheet's token: \(html)")
	}

	@Test("kanban: a caller's reorder input keeps its spelling")
	func kanbanExplicitInput() {
		let html = WebUIKanban(
			columns: [.init("Todo", cards: [.init("A")])],
			id: "board",
			reorderInputID: "order-field"
		).markup.html

		#expect(values(of: "data-reorder", in: html) == ["order-field"], "the caller's input is the target: \(html)")
		#expect(values(of: "id", in: html).contains("order-field"), "and it renders: \(html)")
		#expect(!html.contains("order-field-col-"), "the column ids derive from the board, not from the input: \(html)")
	}

	@Test("kanban: a caller's input id alone still reorders")
	func kanbanReorderWithoutBoardID() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("A")])], reorderInputID: "order-field").markup.html
		let ids = values(of: "id", in: html)

		#expect(values(of: "data-reorder", in: html) == ["order-field"], "the caller's input is the target: \(html)")
		#expect(ids.contains("order-field"), "and it renders: \(ids)")
		#expect(ids.contains(where: isMinted), "the column is an id-bearing reorder item: \(html)")
		#expect(Set(ids).count == ids.count, "the root, the input and the column are three ids: \(ids)")
		#expect(!html.contains("data-drag-source"), "no drag without a board id: \(html)")
	}

	@Test("kanban: an unnamed board stays inert")
	func kanbanInert() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("A")])]).markup.html
		let ids = values(of: "id", in: html)

		#expect(!html.contains("data-reorder"), "\(html)")
		#expect(!html.contains("type=\"hidden\""), "\(html)")
		#expect(!html.contains("data-drag-source"), "\(html)")
		#expect(ids.count == 1, "only the minted root: \(html)")
		#expect(ids.allSatisfy(isMinted), "\(ids)")
	}

	// MARK: - carousel

	@Test("carousel: the slides and their dots address one minted set")
	func carouselIDs() {
		let html = WebUICarousel(id: "car", label: "Slides", slides: [Text("one"), Text("two")]).markup.html
		let ids = values(of: "id", in: html)
		let slides = ids.filter(isMinted)

		#expect(slides.count == 2, "one id per slide: \(html)")
		#expect(Set(slides).count == 2, "\(slides)")
		#expect(values(of: "href", in: html) == slides.map { "#" + $0 }, "every dot points at its own slide: \(html)")
		#expect(ids.contains("car"), "the caller's id stays the track's root: \(ids)")
		#expect(!html.contains("car-0") && !html.contains("car-1"), "the interpolated slide ids are gone: \(html)")
	}

	// MARK: - menubar

	@Test("menubar: each trigger controls its own minted panel")
	func menubarIDs() {
		let html = WebUIMenubar(items: [
			.init("File", entries: [.init("Open", href: "/open")]),
			.init("Edit", entries: []),
		], id: "mb").markup.html
		let controls = values(of: "aria-controls", in: html)
		let ids = values(of: "id", in: html)

		#expect(controls.count == 2, "\(html)")
		#expect(controls.allSatisfy(isMinted), "\(controls)")
		#expect(Set(controls).count == 2, "no two panels share an id: \(controls)")
		#expect(controls.allSatisfy { ids.contains($0) }, "every aria-controls names a rendered panel: \(controls) vs \(ids)")
		#expect(ids.contains("mb"), "the caller's id stays the bar's root: \(ids)")
		#expect(!html.contains("mb-panel-"), "the interpolated panel ids are gone: \(html)")
	}

	@Test("menubar: an unnamed bar mints its root too")
	func menubarUnnamed() {
		let html = WebUIMenubar(items: [.init("File", entries: [])]).markup.html
		let ids = values(of: "id", in: html)

		#expect(ids.count == 2, "the root plus one panel: \(html)")
		#expect(ids.allSatisfy(isMinted), "\(ids)")
		#expect(Set(ids).count == 2, "\(ids)")
	}

	// MARK: - virtual list

	@Test("virtual list: the row window carries no ids")
	func virtualListHasNoIDs() {
		// the binder recycles a row by `data-virtual-row` and renumbers
		// `data-virtual-index` in place; an id would be a second, stale key.
		let html = WebUIVirtualList(itemCount: 50, itemHeight: 10, overscan: 1, viewportHeight: 40) { index in
			Text(String(index)).viewNode
		}.markup.html

		#expect(values(of: "id", in: html).isEmpty, "no id is minted where the binder addresses rows by data attribute: \(html)")
		#expect(html.contains("data-virtual-row"), "\(html)")
	}
}
