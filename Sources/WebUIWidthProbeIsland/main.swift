import WebUIIslandFixtures
import WebUIIslandRuntime

// the width-probe capability island: the reference product for the resizable
// contract. three lines — the shared `IslandEntry` harness owns the wasi
// plumbing (and decodes the mount envelope's input + measured width), and this
// product owns only its body.
@main
struct WebUIWidthProbeIsland {
	static func main() {
		IslandEntry.run(WidthProbeIsland.self)
	}
}
