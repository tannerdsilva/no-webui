import Testing
import WebUICore
import WebUIIslandFixtures
import WebUIIslandWire
import WebUIMarkup

// the counter is the first interactive *product*: the same `CounterIsland.body`
// the host mounts on the smoke page is the body its artifact's render export
// calls. these tests drive the three things that can drift — the capability name
// the route derives from, the exact bytes of the region (the browser gate's
// selectors read them), and the action frame the click carries.

@Suite("counter island")
struct CounterIslandTests {
	/// the region's bytes for a count. `data-island-action` is the only
	/// interactive attribute: no `data-component-id`, so mounting the region
	/// cannot move the smoke page's 27-component pin.
	private func expected(_ count: Int) -> String {
		"<div class=\"island island--counter\"><span class=\"island__msg\">count \(count)</span>"
			+ "<button class=\"button\" type=\"button\" data-island-action=\"counter~increment\">+1</button></div>"
	}

	@Test("the capability name is the derived route and the region is static")
	func capabilityName() {
		#expect(CounterIsland.name == "counter")
		#expect(CounterIsland.resizes == false)
	}

	@Test("the mount input seeds the count, and a non-number starts at zero")
	func initialStateSeedsFromInput() {
		#expect(CounterIsland.initialState(from: "7") == 7)
		#expect(CounterIsland.initialState(from: "not a number") == 0)
	}

	@Test("the first paint is the seeded count in the region's exact bytes")
	func firstPaintMarkup() {
		#expect(IslandTestHarness.markup(CounterIsland.self, input: "7") == expected(7))
	}

	@Test("the reducer steps one increment per action")
	func reducerIncrements() {
		let outcome = IslandTestHarness.reduce(CounterIsland.self, input: "0", .increment, .increment)
		#expect(outcome.state == 2)
		#expect(outcome.markup == expected(2))
	}

	@Test("the control's attribute is the frame the reducer decodes")
	func actionWireRoundTrip() throws {
		#expect(CounterIslandAction.increment.key.wireID == "counter~increment")
		let key = try #require(ActionKey(wireID: "counter~increment"))
		#expect(CounterIslandAction(key: key, event: EventData(
			component: ComponentID("island"), event: .click, data: [:]
		)) == .increment)
	}

	@Test("a frame this island does not model decodes to nothing")
	func unmodelledActionDrops() {
		#expect(CounterIslandAction(parts: [ActionPart("decrement")]) == nil)
		#expect(CounterIslandAction(parts: []) == nil)
		#expect(CounterIslandAction(parts: [ActionPart("increment"), ActionPart("2")]) == nil)
	}
}
