import WebUIChartSpec
import WebUIClientRuntime

// arc b's product: a chart spec arrives as a versioned binary frame inside the
// mount envelope, decodes without a json parse, and renders at the
// engine-measured container width. the island is *interactive*: a mark click
// reduces the region's selected category locally, with no websocket frame. the
// shared harness owns the wasi plumbing, the mount decode, and the per-region
// state table; this product owns its body and its reducer.
@main
struct WebUIChartIsland {
	static func main() {
		IslandEntry.run(ChartIsland.self)
	}
}
