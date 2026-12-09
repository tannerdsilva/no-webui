import WebUIClientRuntime
import WebUISignaturePad
import WebUIWire

// the signature pad's wasm entry (n3c-fix).
//
// one line, exactly as every other island product's entry is: the shared
// `IslandEntry` harness owns the wasi plumbing (the input/frame buffers, the
// five-export wire, the per-region state table, the client ABI's binary event
// and frame doors), and the product owns only its `InteractiveIsland`
// conformance in `SignatureIsland.swift`.
//
// the pad reaches the host through `HostSink` — `flushSurface` for the sheet and
// `exportSurface` for the png — so nothing in this product names a hostcall,
// and the same pair drives a `HostTestRig` in `swift test`.
@main
struct WebUISignatureIsland {
	static func main() {
		IslandEntry.run(SignaturePad.self)
	}
}
