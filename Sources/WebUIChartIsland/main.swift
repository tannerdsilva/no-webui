import WebUIChartSpec
import WebUIIslandRuntime

// arc b's proof product: a typed chart spec arrives as a versioned binary frame
// inside the mount envelope, decodes without a json parse, and renders at the
// engine-measured container width. the shared harness owns the wasi plumbing
// and the mount decode; this product owns its body.
@main
struct WebUIChartIsland {
	static func main() {
		IslandEntry.run(ChartSpecIsland.self)
	}
}
