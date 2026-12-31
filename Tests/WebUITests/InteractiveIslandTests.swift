import Foundation
import Testing
import WebUI
import WebUIClientRuntime
import WebUIWire
import WebUIChartSpec

// W4: the interactive island. a region holds a value of `State` on the client,
// `[data-island-action]` controls step it through `reduce` with no websocket
// frame, and `webui_dispatch_event` is the one wire between the two. these
// tests drive the reducer, the state table and the attribute the engine reads;
// the artifact's export surface itself is gated by `wasm-island`'s audit.

// MARK: - conformers

/// one verb plus a payload slot: the two-slot frame an `ActionKey` spells.
struct CounterAction: DecodableAction {
	static let family = "counter"

	let verb: String
	let amount: Int

	init(verb: String, amount: Int) {
		self.verb = verb
		self.amount = amount
	}

	/// the encoder half: `init?(parts:)` reads this, so the attribute an
	/// island writes and the frame its reducer decodes cannot disagree.
	var parts: [ActionPart] {
		switch verb {
		case "inc": [ActionPart("inc")]
		case "add": [ActionPart("add"), ActionPart(String(amount))]
		default: [ActionPart(verb)]
		}
	}

	init?(parts: [ActionPart]) {
		guard let verb = parts.first?.decoded else { return nil }
		switch verb {
		case "inc":
			self.init(verb: verb, amount: 1)
		case "add":
			guard parts.count == 2, let slot = parts[1].decoded, let amount = Int(slot) else { return nil }
			self.init(verb: verb, amount: amount)
		default:
			return nil
		}
	}
}

/// a reducer island whose body carries its state into the markup, so a test
/// reads the transition off the bytes the engine would patch in.
struct CounterIsland: InteractiveIsland {
	static let name = "counter"
	static var resizes: Bool { true }

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func reduce(_ state: inout State, action: CounterAction) {
		state.count += action.amount
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		let measured = width.map(String.init) ?? "nil"
		return Raw(UnsafeMarkup.trusted(
			"<b data-count=\"\(state.count)\" data-width=\"\(measured)\">\(state.count)</b>"
		)).viewNode
	}
}

/// an action that carries the control's text: the `init?(key:event:)` door,
/// which is how a reducer reads a value the slots do not spell.
struct TextAction: DecodableAction {
	static let family = "text"

	let text: String

	init(text: String) {
		self.text = text
	}

	init?(parts: [ActionPart]) {
		self.init(text: "")
	}

	init?(key: ActionKey, event: EventData) {
		guard key.family == Self.family, let text = event.value else { return nil }
		self.init(text: text)
	}
}

/// a value-reading island, mounted from a string input.
struct TextIsland: InteractiveIsland {
	static let name = "text-box"

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func reduce(_ state: inout State, action: TextAction) {
		state.count = Int(action.text) ?? state.count
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<i data-count=\"\(state.count)\">\(state.count)</i>")).viewNode
	}
}

/// a typed interactive island: the input rides the versioned binary frame, the
/// same as a typed static island's.
struct TypedCounterIsland: InteractiveIsland {
	static let name = "typed-counter"

	static func initialState(from input: ChartSpec) -> State {
		State(count: input.values.count)
	}

	static func reduce(_ state: inout State, action: CounterAction) {
		state.count += action.amount
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<u data-count=\"\(state.count)\">\(state.count)</u>")).viewNode
	}

	struct State: Sendable, Equatable {
		var count: Int
	}
}

// MARK: - the reducer

@Suite("interactive island")
struct InteractiveIslandTests {
	private let spec = ChartSpec(title: "series", values: [3, 5])

	// MARK: the state transition

	@Test("initial state is derived from the region's mount input")
	func initialStateSeedsFromInput() {
		#expect(CounterIsland.initialState(from: "7") == CounterIsland.State(count: 7))
		#expect(CounterIsland.initialState(from: "not a number") == CounterIsland.State(count: 0))
	}

	@Test("reduce steps the state and the body renders it")
	func reduceStepsTheState() {
		var state = CounterIsland.initialState(from: "1")
		CounterIsland.reduce(&state, action: CounterAction(verb: "inc", amount: 1))
		CounterIsland.reduce(&state, action: CounterAction(verb: "add", amount: 4))
		#expect(state.count == 6)
		#expect(CounterIsland.body(state, width: nil).markup.html == "<b data-count=\"6\" data-width=\"nil\">6</b>")
	}

	// MARK: the dispatch frame

	@Test("the engine's dispatch frame decodes into its three fields")
	func dispatchRequestDecodes() throws {
		let request = try #require(IslandDispatchRequest(
			json: "{\"region\":\"r1\",\"action\":\"counter~add~5\",\"value\":\"text\"}"
		))
		#expect(request.region == "r1")
		#expect(request.action == "counter~add~5")
		#expect(request.value == "text")

		// a click carries no value, and no region key means the single-region
		// artifact both sides already agree on
		let click = try #require(IslandDispatchRequest(json: "{\"action\":\"counter~inc\"}"))
		#expect(click.region == "")
		#expect(click.value == nil)
	}

	@Test("a malformed dispatch frame is refused, never half-read")
	func dispatchRequestRejectsMalformed() {
		#expect(IslandDispatchRequest(json: "not json") == nil)
		#expect(IslandDispatchRequest(json: "{}") == nil)                                    // no action
		#expect(IslandDispatchRequest(json: "{\"action\":\"\"}") == nil)                     // empty action
		#expect(IslandDispatchRequest(json: "{\"action\":5}") == nil)                        // not a string
		#expect(IslandDispatchRequest(json: "{\"action\":\"a\",\"value\":3}") == nil)        // value must be a string
		#expect(IslandDispatchRequest(json: "{\"action\":\"a\"} trailing") == nil)           // trailing bytes
	}

	@Test("the frame's json omits an absent value and is stable")
	func dispatchRequestSpellsItsFrame() {
		#expect(IslandDispatchRequest(region: "r1", action: "counter~inc", value: nil).json
			== "{\"action\":\"counter~inc\",\"region\":\"r1\"}")
		#expect(IslandDispatchRequest(region: "", action: "counter~inc", value: "").json
			== "{\"action\":\"counter~inc\",\"value\":\"\"}")
	}

	// MARK: the per-region state table

	@Test("the table seeds a region and steps it on every dispatch")
	func tableStepsRegionState() throws {
		let table = InteractiveRegionTable<CounterIsland>()
		#expect(table.render(region: "a", input: "1", width: nil).contains("data-count=\"1\""))
		let next = try #require(table.dispatch(region: "a", wireAction: "counter~inc", value: nil))
		#expect(next.contains("data-count=\"2\""))
		let third = try #require(table.dispatch(region: "a", wireAction: "counter~add~5", value: nil))
		#expect(third.contains("data-count=\"7\""))
	}

	@Test("a region's state survives a re-render at a new width")
	func tableKeepsStateAcrossResize() throws {
		let table = InteractiveRegionTable<CounterIsland>()
		#expect(table.render(region: "a", input: "1", width: nil).contains("data-width=\"nil\""))
		_ = table.dispatch(region: "a", wireAction: "counter~inc", value: nil)
		let resized = table.render(region: "a", input: "1", width: 640)
		#expect(resized.contains("data-count=\"2\""), "a resize must not reset what the user did")
		#expect(resized.contains("data-width=\"640\""))
	}

	@Test("two regions of one island hold separate states")
	func tableIsolatesRegions() throws {
		let table = InteractiveRegionTable<CounterIsland>()
		#expect(table.render(region: "a", input: "1", width: nil).contains("data-count=\"1\""))
		#expect(table.render(region: "b", input: "10", width: nil).contains("data-count=\"10\""))
		_ = table.dispatch(region: "a", wireAction: "counter~inc", value: nil)
		let b = try #require(table.dispatch(region: "b", wireAction: "counter~add~2", value: nil))
		#expect(b.contains("data-count=\"12\""))
		#expect(table.render(region: "a", input: "1", width: nil).contains("data-count=\"2\""))
	}

	@Test("an unmodelled action, a malformed id and an unmounted region all return nil")
	func tableDegradesToNoOp() throws {
		let table = InteractiveRegionTable<CounterIsland>()
		_ = table.render(region: "a", input: "1", width: nil)

		// a family this island does not model, a verb it does not model, a
		// wire id that never round-trips, and a region that never rendered
		#expect(table.dispatch(region: "a", wireAction: "nope~inc", value: nil) == nil)
		#expect(table.dispatch(region: "a", wireAction: "counter~nope", value: nil) == nil)
		#expect(table.dispatch(region: "a", wireAction: "", value: nil) == nil)
		#expect(table.dispatch(region: "a", wireAction: "counter~", value: nil) == nil)
		#expect(table.dispatch(region: "zzz", wireAction: "counter~inc", value: nil) == nil)

		// every one of those left the state alone
		let next = try #require(table.dispatch(region: "a", wireAction: "counter~inc", value: nil))
		#expect(next.contains("data-count=\"2\""))
	}

	@Test("an input's value reaches the reducer through the event door")
	func tableCarriesTheValue() throws {
		let table = InteractiveRegionTable<TextIsland>()
		#expect(table.render(region: "t", input: "1", width: nil).contains("data-count=\"1\""))
		let typed = try #require(table.dispatch(region: "t", wireAction: "text~set", value: "41"))
		#expect(typed.contains("data-count=\"41\""))
		// an input with an empty value is still a value, not a click
		let cleared = try #require(table.dispatch(region: "t", wireAction: "text~set", value: ""))
		#expect(cleared.contains("data-count=\"41\""), "an empty value is not a number, so the state stays")
	}

	// MARK: the mount view

	@Test("IslandView mounts an interactive region from its initial state")
	func islandViewMountsInteractiveRegion() {
		let html = IslandView(CounterIsland.self, input: "3").markup.html
		#expect(html.hasPrefix("<div data-webui-island=\"counter\" data-webui-island-resize=\"true\""))
		#expect(html.contains("data-webui-args='{&quot;input&quot;:&quot;3&quot;}'"))
		#expect(html.contains("<b data-count=\"3\" data-width=\"nil\">3</b></div>"))
	}

	@Test("a typed interactive island mounts from the versioned frame")
	func islandViewMountsTypedInteractiveRegion() throws {
		let html = IslandView(TypedCounterIsland.self, input: spec).markup.html
		#expect(html.contains("data-webui-island=\"typed-counter\""))
		#expect(html.contains("data-webui-args='{&quot;frame&quot;:&quot;"))
		#expect(html.contains("<u data-count=\"2\">2</u>"), "the first paint is the initial state's body")
	}

	@Test("IslandEntry.run is one unconditional call for an interactive island")
	func entryRunIsUnconditional() {
		// no `#if os(WASI)` at the call site: the host build compiles it to a
		// no-op, exactly as a product's `main` needs.
		IslandEntry.run(CounterIsland.self)
		IslandEntry.run(TextIsland.self)
		#expect(IslandView(CounterIsland.self, input: "1").markup.html.contains("counter"))
	}

	// MARK: the chart island

	@Test("the chart island declares the capability and watches its container")
	func chartIslandContract() {
		#expect(ChartIsland.name == "chart")
		#expect(ChartIsland.resizes)
		let html = IslandView(ChartIsland.self, input: .bars(title: "q", values: [1, 2], interactive: true)).markup.html
		#expect(html.hasPrefix("<div data-webui-island=\"chart\" data-webui-island-resize=\"true\""))
		#expect(html.contains("data-webui-args='{&quot;frame&quot;:&quot;"))
		#expect(html.contains("data-chart-width=\"640\""), "the first paint is the nil-width render")
		#expect(!html.contains("data-component-id"), "an island region mints no routed component (the 27-component pin)")
	}

	@Test("the initial state seeds a category selection and ignores a numeric one")
	func chartIslandSeedsSelection() {
		var spec = ChartSpec.bars(title: "q", values: [1, 2])
		spec.config.selection = SelectionConfig(axis: .x, value: .category("1"))
		#expect(ChartIsland.initialState(from: spec).selectedCategory == "1")

		spec.config.selection = SelectionConfig(axis: .y, value: .number(4))
		#expect(ChartIsland.initialState(from: spec).selectedCategory == nil)
	}

	@Test("reduce toggles a category on, moves it, and off")
	func chartIslandReduceToggles() {
		var state = ChartIsland.initialState(from: ChartSpec.bars(title: "q", values: [1, 2, 3]))
		#expect(state.selectedCategory == nil)
		ChartIsland.reduce(&state, action: ChartIslandAction(category: "0"))
		#expect(state.selectedCategory == "0")
		ChartIsland.reduce(&state, action: ChartIslandAction(category: "2"))
		#expect(state.selectedCategory == "2")
		ChartIsland.reduce(&state, action: ChartIslandAction(category: "2"))
		#expect(state.selectedCategory == nil)
	}

	@Test("a selected category paints .chart__selection and a repeat click removes it")
	func chartIslandBodySelection() {
		let spec = ChartSpec.bars(title: "q", values: [3, 7, 2])
		var state = ChartIsland.initialState(from: spec)
		let initial = ChartIsland.body(state, width: 480).markup.html
		#expect(initial.contains("data-chart-width=\"480\""))
		#expect(!initial.contains("class=\"chart__selection\""))

		ChartIsland.reduce(&state, action: ChartIslandAction(category: "1"))
		let selected = ChartIsland.body(state, width: 480).markup.html
		#expect(selected.contains("class=\"chart__selection\""))

		ChartIsland.reduce(&state, action: ChartIslandAction(category: "1"))
		let cleared = ChartIsland.body(state, width: 480).markup.html
		#expect(!cleared.contains("class=\"chart__selection\""))
	}

	@Test("a resize re-lays the plot and keeps the selected category")
	func chartIslandResizeKeepsSelection() {
		let spec = ChartSpec.bars(title: "q", values: [3, 7, 2])
		var state = ChartIsland.initialState(from: spec)
		ChartIsland.reduce(&state, action: ChartIslandAction(category: "0"))
		let narrow = ChartIsland.body(state, width: 480).markup.html
		let wide = ChartIsland.body(state, width: 720).markup.html
		#expect(narrow.contains("data-chart-width=\"480\""))
		#expect(wide.contains("data-chart-width=\"720\""))
		#expect(narrow.contains("class=\"chart__selection\""))
		#expect(wide.contains("class=\"chart__selection\""))
		#expect(wide.contains("viewBox=\"0 0 720 320\""))
	}

	@Test("a deselect clears a selection the declaration shipped with")
	func chartIslandClearsSeededSelection() {
		var spec = ChartSpec.bars(title: "q", values: [3, 7, 2])
		spec.config.selection = SelectionConfig(axis: .x, value: .category("1"))
		var state = ChartIsland.initialState(from: spec)
		#expect(ChartIsland.body(state, width: 480).markup.html.contains("class=\"chart__selection\""))
		ChartIsland.reduce(&state, action: ChartIslandAction(category: "1"))
		#expect(!ChartIsland.body(state, width: 480).markup.html.contains("class=\"chart__selection\""))
	}

	@Test("a non-interactive spec paints the static wiring")
	func chartIslandStaticWiring() {
		let spec = ChartSpec.bars(title: "q", values: [1, 2])
		let html = ChartIsland.body(ChartIsland.initialState(from: spec), width: 480).markup.html
		#expect(!html.contains("data-island-action"))
	}

	@Test("the chart island is schema version 2")
	func chartIslandSchemaVersion() {
		#expect(ChartIsland.schemaVersion == 2)
	}

	@Test("a schema-1 chart frame falls back instead of decoding")
	func chartIslandRejectsStaleSchema() {
		let spec = ChartSpec.bars(title: "q", values: [1, 2], interactive: true)
		let stale = "{\"frame\":\"\(IslandEnvelope.encode(spec, schemaVersion: 1))\"}"
		let rejected: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(stale, expecting: ChartIsland.schemaVersion)
		#expect(rejected == nil)
		let fresh = "{\"frame\":\"\(IslandEnvelope.encode(spec, schemaVersion: ChartIsland.schemaVersion))\"}"
		let accepted: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(fresh, expecting: ChartIsland.schemaVersion)
		#expect(accepted?.payload == spec)
	}

	@Test("a horizontal bar click carries the y axis into the island selection")
	func chartIslandHorizontalBarClick() {
		let spec = ChartSpec(
			[
				.bar(x: .value("Sales", 40.0), y: .value("Region", "eu")),
				.bar(x: .value("Sales", 25.0), y: .value("Region", "us")),
			],
			config: ChartConfig(enablesIslandSelection: true),
			id: "hb"
		)
		var state = ChartIsland.initialState(from: spec)
		#expect(state.selectedCategory == nil)
		ChartIsland.reduce(&state, action: ChartIslandAction(axis: .y, category: "us"))
		#expect(state.selectedCategory == "us")
		let html = ChartIsland.body(state, width: 480).markup.html
		#expect(html.contains("data-island-action=\"chart-select~y~us\""))
		#expect(html.contains("data-island-action=\"chart-select~y~eu\""))
		#expect(html.contains("class=\"chart__selection\""))
		#expect(html.contains("chart__mark--selected"))
		let line = Self.selectionLine(in: html)
		#expect(line?["x1"] == "44")
		#expect(line?["x2"] == "464")
		#expect(line?["y1"] != nil && line?["y1"] == line?["y2"], "a y-band selection is a horizontal line")

		ChartIsland.reduce(&state, action: ChartIslandAction(axis: .y, category: "us"))
		#expect(state.selectedCategory == nil)
		let cleared = ChartIsland.body(state, width: 480).markup.html
		#expect(!cleared.contains("class=\"chart__selection\""))
		#expect(!cleared.contains("chart__mark--selected"))
	}

	@Test("a seeded y-axis selection on a horizontal bar paints a horizontal band and a selected bar")
	func chartIslandHorizontalSelectionPaints() {
		let spec = ChartSpec(
			[
				.bar(x: .value("Sales", 40.0), y: .value("Region", "eu")),
				.bar(x: .value("Sales", 25.0), y: .value("Region", "us")),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .y, value: .category("us"))),
			id: "hb"
		)
		let state = ChartIsland.initialState(from: spec)
		#expect(state.selectedCategory == "us")
		let html = ChartIsland.body(state, width: 480).markup.html
		#expect(html.contains("data-island-action=\"chart-select~y~us\""))
		#expect(html.contains("class=\"chart__selection\""))
		let line = Self.selectionLine(in: html)
		#expect(line?["x1"] == "44")
		#expect(line?["x2"] == "464")
		#expect(line?["y1"] != nil && line?["y1"] == line?["y2"], "a y-band selection is a horizontal line")
		#expect(html.contains("chart__mark--selected"))
	}

	@Test("the mark attribute is the frame the chart reducer decodes")
	func chartIslandActionRoundTrips() throws {
		let action = ChartIslandAction(category: "q1")
		#expect(action.key.wireID == "chart-select~x~q1")
		let key = try #require(ActionKey(wireID: action.key.wireID))
		let decoded = try #require(ChartIslandAction(key: key, event: EventData(component: ComponentID(seed: "island"), event: .click)))
		#expect(decoded == action)
		#expect(ChartIslandAction(parts: []) == nil)
		#expect(ChartIslandAction(parts: [ActionPart("a"), ActionPart("b")]) == nil)
	}

	@Test("an interactive bar carries the category its reducer toggles")
	func chartIslandMarkAttribute() {
		let spec = ChartSpec.bars(title: "q", values: [3, 7], interactive: true)
		let html = ChartIsland.body(ChartIsland.initialState(from: spec), width: 480).markup.html
		#expect(html.contains("data-island-action=\"chart-select~x~0\""))
		#expect(html.contains("data-island-action=\"chart-select~x~1\""))
	}

	@Test("the selection preserves its axis and the action frame names it")
	func chartIslandSelectionAxis() throws {
		var state = ChartIslandState(
			spec: ChartSpec.bars(title: "q", values: [1, 2], interactive: true),
			selection: SelectionConfig(axis: .y, value: .category("eu"))
		)
		#expect(state.selection == SelectionConfig(axis: .y, value: .category("eu")))
		#expect(state.selectedCategory == "eu")

		// a same-axis repeat click clears it
		ChartIsland.reduce(&state, action: ChartIslandAction(axis: .y, category: "eu"))
		#expect(state.selection == nil)
		#expect(state.selectedCategory == nil)

		// a different category replaces it on the clicked axis
		ChartIsland.reduce(&state, action: ChartIslandAction(axis: .y, category: "us"))
		#expect(state.selection == SelectionConfig(axis: .y, value: .category("us")))

		// a different axis replaces both the axis and the category
		ChartIsland.reduce(&state, action: ChartIslandAction(axis: .x, category: "us"))
		#expect(state.selection == SelectionConfig(axis: .x, value: .category("us")))

		// the two-part frame round-trips through the wire
		let yAction = ChartIslandAction(axis: .y, category: "eu")
		#expect(yAction.key.wireID == "chart-select~y~eu")
		let key = try #require(ActionKey(wireID: yAction.key.wireID))
		let decoded = try #require(ChartIslandAction(key: key, event: EventData(component: ComponentID(seed: "island"), event: .click)))
		#expect(decoded == yAction)

		// a legacy one-part frame decodes as an x-axis selection
		let legacy = try #require(ChartIslandAction(parts: [ActionPart("q1")]))
		#expect(legacy == ChartIslandAction(axis: .x, category: "q1"))
		#expect(ChartIslandAction(parts: [ActionPart("z"), ActionPart("q1")]) == nil)

		// the category-only state door keeps its x-axis default
		#expect(ChartIslandState(spec: ChartSpec(), selectedCategory: "feb").selection == SelectionConfig(axis: .x, value: .category("feb")))
		#expect(ChartIslandState(spec: ChartSpec(), selectedCategory: nil).selection == nil)
	}

	/// the attributes of the rendered `<line class="chart__selection">`, when one is painted.
	private static func selectionLine(in html: String) -> [String: String]? {
		guard let start = html.range(of: "<line class=\"chart__selection\" "),
			let end = html.range(of: "/>", range: start.upperBound..<html.endIndex)
		else { return nil }
		var attributes: [String: String] = [:]
		for pair in html[start.upperBound..<end.lowerBound].split(separator: " ") {
			let parts = pair.split(separator: "=", maxSplits: 1)
			guard parts.count == 2 else { continue }
			var value = String(parts[1])
			if value.hasPrefix("\"") { value.removeFirst() }
			if value.hasSuffix("\"") { value.removeLast() }
			attributes[String(parts[0])] = value
		}
		return attributes
	}

	// MARK: the attribute

	@Test("islandAction writes the action's wire id as the engine's attribute")
	func islandActionEmitsTheWireAttribute() {
		let html = Span { Text("+") }.islandAction(CounterAction(verb: "add", amount: 5)).markup.html
		#expect(html == "<span data-island-action=\"counter~add~5\">+</span>")
	}

	@Test("the attribute an island writes is the frame its reducer decodes")
	func islandActionRoundTripsThroughTheReducer() throws {
		// one ActionKey spelling serves both sides: the attribute's value is
		// what `webui_dispatch_event` hands back to `init?(parts:)`
		for action in [CounterAction(verb: "inc", amount: 1), CounterAction(verb: "add", amount: 5)] {
			let wireID = action.key.wireID
			let key = try #require(ActionKey(wireID: wireID))
			let decoded = try #require(CounterAction(key: key, event: EventData(component: ComponentID(seed: "island"), event: .click)))
			#expect(decoded == action)
		}
		#expect(CounterAction(verb: "add", amount: 5).key.wireID == "counter~add~5")
	}

	@Test("islandAction escapes a payload-free action the same way")
	func islandActionCarriesPayloadFreeIDs() {
		struct Bump: DecodableAction {
			static let family = "bump"
			init?(parts: [ActionPart]) { self.init() }
			init() {}
		}
		let html = Span { Text("+") }.islandAction(Bump()).markup.html
		#expect(html == "<span data-island-action=\"bump\">+</span>")
	}

	// MARK: the wire the engine speaks

	@Test("the plugin's export set and the engine's handler agree on the symbol")
	func theWireAndTheEngineAgree() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		let engine = WebUIClientModules.fragments["islands"] ?? ""

		#expect(!engine.isEmpty, "the islands client module is not generated")
		#expect(plugin.contains("\"webui_dispatch_event\""), "the plugin's canonical export set does not name the dispatch export")
		#expect(engine.contains("'[data-island-action]'"), "the engine never resolves the action attribute")

		// the handler patches the region locally: no websocket anywhere in it
		let start = try #require(engine.range(of: "function dispatchIslandAction"))
		let end = try #require(engine.range(of: "function wireIslandActions"))
		let handler = String(engine[start.lowerBound..<end.lowerBound])
		#expect(handler.contains("webui_dispatch_event"), "the extracted handler does not look like dispatchIslandAction — the pin would pass vacuously")
		#expect(!handler.contains("wsClient"))
		#expect(!handler.contains("send("))
		// a dispatch that decodes to nothing must leave the region mounted and
		// untouched: `unmapped` belongs to the render path, and reusing it here
		// would disable the region after one unknown action
		#expect(!handler.contains("unmapped"))
	}

	// MARK: - source access

	/// a source read: the split monoliths (`WebUIIslandPlugin.swift`, `WebUIBudgetPlugin.swift`,
	/// `Assets.swift`, `KernelFreeze.swift`) are now `Name.swift` plus `Name+*.swift` siblings,
	/// so a monolith path returns its whole group in sorted filename order joined with a
	/// newline. every other path reads one file.
	private static func source(_ path: String) throws -> String {
		let url = packageRoot.appendingPathComponent(path)
		let dir = url.deletingLastPathComponent()
		let base = url.deletingPathExtension().lastPathComponent
		let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
		let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
		if group.count > 1 {
			return try group
				.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
				.joined(separator: "\n")
		}
		return try String(contentsOf: url, encoding: .utf8)
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
	}
}
