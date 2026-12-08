import WebUICanvaWorkspace
import WebUIClientRuntime

// the canvalite wasm entry (d8, n3a).
//
// one line, exactly as every other island product's entry is: the shared
// `IslandEntry` harness owns the wasi plumbing (the input/frame buffers, the
// five-export wire, the per-region state table, the client ABI's binary event
// and frame doors, and the WUI2 link join), and the product owns only its
// `InteractiveIsland` conformance in `CanvaIsland.swift`.
//
// the old bespoke entry — `ClientABI.install()`, a hand-written `eventHook`, a
// json mount decode and its own `@_expose` set — is gone. nothing in this
// product names a hostcall anymore: `handle` and `render` reach the host
// through `HostSink`, which is what makes the same pair drive a `HostTestRig`
// in `swift test`.
@main
struct WebUICanvaWorkspaceIsland {
	static func main() {
		IslandEntry.run(CanvaWorkspace.self)
	}
}
