import Testing
import WebUI
import WebUIWire
import WebUIChartSpec

// the typed region's job: declare the capability, encode the input as a
// frame inside the args attribute, and render the same swift the island will
// run as the server-side fallback. the conformers here live *outside* the
// framework — the same shape a consumer package writes — and delegate their
// body to the public `ChartIsland`, which is what the artifact runs.

private struct TypedChartIsland: Island {
	static let name = "typed-chart"
	static func body(_ input: ChartSpec, width: Int?) -> ViewNode {
		ChartIsland.body(ChartIsland.initialState(from: input), width: width)
	}
}

private struct TypedResizableChartIsland: Island {
	static let name = "typed-resizable-chart"
	static var resizes: Bool { true }
	static func body(_ input: ChartSpec, width: Int?) -> ViewNode {
		ChartIsland.body(ChartIsland.initialState(from: input), width: width)
	}
}

@Suite("typed island region")
struct TypedIslandRegionTests {
	private let spec = ChartSpec(title: "series", values: [3, 5])

	@Test("a typed region declares the capability and carries the frame")
	func regionMarkup() {
		let html = IslandView(TypedChartIsland.self, input: spec).markup.html
		#expect(html.contains("data-webui-island=\"typed-chart\""))
		// the args object is html-escaped, so its quotes arrive as entities
		#expect(html.contains("data-webui-args='{&quot;frame&quot;:&quot;"))
		#expect(!html.contains("data-webui-island-resize"))
		#expect(html.contains(IslandEnvelope.encode(spec)))
		// the fallback is the nil-width render: the declaration's own aspect
		// ratio (320 × 2) decides the first-paint canvas.
		#expect(html.contains("data-chart-width=\"640\""))
	}

	@Test("a typed resizable region carries the watch flag and the nil-width fallback")
	func resizableRegionMarkup() {
		let html = IslandView(TypedResizableChartIsland.self, input: spec).markup.html
		#expect(html.contains("data-webui-island=\"typed-resizable-chart\""))
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(html.contains("data-chart-width=\"640\""))
	}

	@Test("the frame embedded in the region decodes back to the input")
	func regionFrameDecodes() {
		let armored = IslandEnvelope.encode(spec)
		let mount: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount("{\"frame\":\"\(armored)\",\"width\":774}")
		#expect(mount?.payload == spec)
		#expect(mount?.width == 774)
	}

	@Test("the fallback escapes a hostile title")
	func fallbackEscapesTitle() {
		let hostile = ChartSpec(title: "<script>alert(1)</script>", values: [1])
		let html = IslandView(TypedChartIsland.self, input: hostile).markup.html
		#expect(!html.contains("<script>"))
		#expect(html.contains("&lt;script&gt;"))
	}

	@Test("the renderer honors a measured width")
	func measuredWidth() {
		let html = ChartIsland.body(ChartIsland.initialState(from: spec), width: 774).markup.html
		#expect(html.contains("data-chart-width=\"774\""))
		#expect(html.contains("viewBox=\"0 0 774 320\""))
	}

	@Test("the renderer keeps a sane canvas for absent or absurd widths")
	func widthBounds() {
		let render = { (width: Int?) in
			ChartIsland.body(ChartIsland.initialState(from: self.spec), width: width).markup.html
		}
		#expect(render(nil).contains("data-chart-width=\"640\""))
		#expect(render(0).contains("data-chart-width=\"160\""))
		#expect(render(99_999).contains("data-chart-width=\"4096\""))
	}

	@Test("a horizontal-bar chart region paints its y-band selection in the fallback")
	func horizontalSelectionFallback() {
		let horizontal = ChartSpec(
			[
				.bar(x: .value("Sales", 4.0), y: .value("Region", "eu")),
				.bar(x: .value("Sales", 7.0), y: .value("Region", "us")),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .y, value: .category("us"))),
			id: "hb"
		)
		let html = IslandView(ChartIsland.self, input: horizontal).markup.html
		#expect(html.contains("class=\"chart__selection\""))
		#expect(html.contains("chart__mark--selected"))
		#expect(html.contains("data-island-action=\"chart-select~y~us\""))
	}

	@Test("the chart island forwards its mark hook into the mounted frame and the fallback")
	func markHookForwarded() throws {
		let hooked = ChartSpec(
			[.bar(x: .value("M", "Jan"), y: .value("V", 3.0))],
			config: ChartConfig(markHook: "smoke-chart-mark"),
			id: "hooked"
		)
		#expect(hooked.config.markHook == "smoke-chart-mark")
		let html = IslandView(ChartIsland.self, input: hooked).markup.html
		#expect(html.contains("data-testid=\"smoke-chart-mark-Jan\""))
		#expect(html.contains("data-island-action=\"chart-select~x~@SmFu\""))
		let args = try #require(IslandTests.decodedArgs(from: html))
		let mount: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(args, expecting: ChartIsland.schemaVersion)
		#expect(mount?.payload.config.markHook == "smoke-chart-mark")
		#expect(mount?.payload == hooked)
	}
}
