import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem

private func rendered(_ view: some View) -> String {
	view.markup.html
}

private func renderedWired(_ view: @autoclosure () -> some View) -> String {
	let router = EventRouter()
	let context = RenderContext(router: router)
	return RenderContext.$current.withValue(context) { view().markup.html }
}

/// every `name="…"` value in `html`, in document order.
///
/// the needle carries the leading space so `id` never matches the tail of
/// `data-component-id`.
private func attributes(_ name: String, in html: String) -> [String] {
	var values: [String] = []
	var rest = Substring(html)
	let needle = " " + name + "=\""
	while let start = rest.range(of: needle) {
		let tail = rest[start.upperBound...]
		guard let end = tail.firstIndex(of: "\"") else { break }
		values.append(String(tail[..<end]))
		rest = tail[end...]
	}
	return values
}

@Suite struct FacetFilterBarTests {

	// MARK: - FilterFacet

	@Test func activeChipsDeriveFromTheSelectedOptions() {
		let status = FilterFacet(
			"status",
			label: "Status",
			options: [.init("open", label: "Open"), .init("closed", label: "Closed")],
			selected: "open"
		)
		#expect(status.isActive)
		#expect(status.activeChips == ["Status: Open"], "got: \(status.activeChips)")

		let multi = FilterFacet(
			"tag",
			label: "Tag",
			options: [.init("a", label: "Alpha"), .init("b", label: "Beta")],
			selected: ["a", "b"]
		)
		#expect(multi.activeChips == ["Tag: Alpha", "Tag: Beta"], "got: \(multi.activeChips)")
	}

	@Test func anUnselectedFacetDerivesNoChipsAndAnUnknownValueFallsBackToItsSpelling() {
		let inactive = FilterFacet("priority", label: "Priority", options: [.init("high", label: "High")])
		#expect(!inactive.isActive)
		#expect(inactive.activeChips.isEmpty)

		let unknown = FilterFacet("owner", label: "Owner", selected: "dana")
		#expect(unknown.activeChips == ["Owner: dana"], "got: \(unknown.activeChips)")
		#expect(unknown.anyLabel == "Any")
	}

	// MARK: - FacetFilterBar

	@Test func theBarRendersOneSelectPerFacetAndAnActiveChipStrip() {
		let facets = [
			FilterFacet(
				"status",
				label: "Status",
				options: [.init("open", label: "Open"), .init("closed", label: "Closed")],
				selected: "open"
			),
			FilterFacet("priority", label: "Priority", options: [.init("high", label: "High")], selected: nil),
		]
		let html = rendered(FacetFilterBar(facets: facets))
		#expect(html.hasPrefix("<div class=\"stack stack--2\" role=\"group\" aria-label=\"Filters\">"), "got: \(html)")
		#expect(html.contains("<label class=\"field\"><span class=\"field__label\">Status</span>"), "got: \(html)")
		#expect(html.contains("<select class=\"select\" name=\"status\"><option value=\"\">Any</option><option value=\"open\" selected>Open</option><option value=\"closed\">Closed</option></select>"), "got: \(html)")
		#expect(html.contains("<select class=\"select\" name=\"priority\"><option value=\"\" selected>Any</option><option value=\"high\">High</option></select>"), "got: \(html)")
		#expect(html.contains("<div class=\"row row--wrap\" role=\"group\" aria-label=\"Active filters\">"), "got: \(html)")
		#expect(html.contains("<span class=\"chip chip--sm chip--filter chip--filter-active\"><span class=\"chip__label\">Status: Open</span></span>"), "got: \(html)")
		#expect(html.contains("<button type=\"button\" class=\"button button--ghost button--sm\" aria-label=\"Clear filters\">Clear filters</button>"), "got: \(html)")
		#expect(!html.contains("Priority:"), "the unfiltered facet derives no chip: \(html)")
	}

	@Test func noActiveFacetRendersNoChipStripAndNoClearButton() {
		let html = rendered(FacetFilterBar(facets: [
			FilterFacet("status", label: "Status", options: [.init("open", label: "Open")]),
		]))
		#expect(!html.contains("chip--filter-active"), "got: \(html)")
		#expect(!html.contains("Clear filters"), "got: \(html)")
		#expect(!html.contains("<button"), "got: \(html)")
		#expect(!html.contains("Active filters"), "got: \(html)")
	}

	/// the bar roots under its id, folds every facet select and the clear
	/// button under that identity, and routes each change to the handler with
	/// its facet key.
	@Test func theBarDerivesChildIdentitiesFromItsRoot() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let changed = Mutex<String>("")
		let cleared = Mutex<Bool>(false)
		let facets = [
			FilterFacet("status", label: "Status", options: [.init("open", label: "Open"), .init("closed", label: "Closed")], selected: "open"),
			FilterFacet("priority", label: "Priority", options: [.init("high", label: "High")]),
		]
		let html = RenderContext.$current.withValue(context) {
			FacetFilterBar(
				facets: facets,
				id: "q",
				onChange: { _, key, value in
					changed.withLock { $0 = key + "=" + value }
					return .refresh
				},
				onClear: { _ in
					cleared.withLock { $0 = true }
					return .refresh
				}
			).markup.html
		}
		#expect(attributes("id", in: html) == ["q", "q-status", "q-priority", "q-clear"], "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "q-status").value)\" data-event=\"change\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "q-clear").value)\" data-event=\"click\""), "got: \(html)")
		#expect(router.handlerCount == 3)

		let changeOutcome = await router.dispatch(EventData(
			component: ComponentID(seed: "q-status"),
			event: .change,
			data: ["value": .string("closed")]
		))
		#expect(changed.withLock { $0 } == "status=closed")
		if case .refresh = changeOutcome {} else {
			Issue.record("expected .refresh, got \(changeOutcome)")
		}

		let clearOutcome = await router.dispatch(EventData(component: ComponentID(seed: "q-clear"), event: .click))
		#expect(cleared.withLock { $0 })
		if case .refresh = clearOutcome {} else {
			Issue.record("expected .refresh, got \(clearOutcome)")
		}
	}

	@Test func theTypedDoorSpellsTheDeclaredToken() {
		let site = ElementID()
		let html = rendered(FacetFilterBar(
			facets: [FilterFacet("status", label: "Status", options: [.init("open", label: "Open")], selected: "open")],
			id: site
		))
		#expect(attributes("id", in: html) == [site.domID, site.domID + "-status", site.domID + "-clear"], "got: \(html)")
	}

	// MARK: - WebUISectionList

	@Test func sectionListRendersItsRowsAndNeverTheEmptySentenceWhenItHasItems() {
		let html = rendered(WebUISectionList("Upcoming", items: ["a & b", "c"], empty: "Nothing upcoming.") { item in
			Text(item)
		})
		#expect(html == "<section class=\"stack\"><h2 class=\"card__title\">Upcoming</h2><ul class=\"list\"><li class=\"list__item\">a &amp; b</li><li class=\"list__item\">c</li></ul></section>", "got: \(html)")
		#expect(!html.contains("Nothing upcoming."), "got: \(html)")
		#expect(!html.contains("empty-state"), "got: \(html)")
	}

	@Test func sectionListRendersTheEmptySentenceIffItemsIsEmpty() {
		let html = rendered(WebUISectionList("Upcoming", items: [String](), empty: "Nothing upcoming.") { item in
			Text(item)
		})
		#expect(html == "<section class=\"stack\"><h2 class=\"card__title\">Upcoming</h2><p class=\"empty-state__message\">Nothing upcoming.</p></section>", "got: \(html)")
		#expect(!html.contains("<ul"), "got: \(html)")
		#expect(!html.contains("<li"), "got: \(html)")
	}

	@Test func sectionListHeadingLevelAndIdentityAreSlots() {
		let html = rendered(WebUISectionList("Upcoming", headingLevel: .h3, items: ["a"], empty: "none", id: "s1") { item in
			Text(item)
		})
		#expect(html.hasPrefix("<section class=\"stack\" id=\"s1\"><h3 class=\"card__title\">Upcoming</h3>"), "got: \(html)")
		let untitled = rendered(WebUISectionList(items: ["a"], empty: "none") { item in Text(item) })
		#expect(untitled.hasPrefix("<section class=\"stack\"><ul class=\"list\">"), "got: \(untitled)")
	}
}
