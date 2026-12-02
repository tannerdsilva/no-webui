import WebUIIslandFixtures
import WebUIIslandRuntime

// the interactive counter product: the first artifact whose entry is the
// one-line `IslandEntry.run`. the shared harness installs both exports (the
// region renderer and the local action dispatch), so this product owns no wasi
// plumbing at all — no `#if os(WASI)` at the call site either: `run` compiles
// to a no-op on a host build.
@main
struct WebUICounterIsland {
	static func main() {
		IslandEntry.run(CounterIsland.self)
	}
}
