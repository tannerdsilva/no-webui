import WebUIClientRuntime
import WebUIWorkspaces

// the sheetslite wasm entry (d14, n3b).
//
// one line, exactly as every other island product's entry is: the shared
// `IslandEntry` harness owns the wasi plumbing (the input/frame buffers, the
// wire exports, the per-region state table, the client ABI's binary event and
// frame doors, and the generic worker entry), and the product owns only its
// `InteractiveIsland` + `WorkerCompute` conformance in `SheetsIsland.swift`.
//
// the old bespoke entry — `ClientABI.install()`, a hand-written `eventHook`
// over `CanvaInputFrame`, `webui_sheet_call`, `webui_worker_result`, the
// pump export, a json mount decode and a static response buffer — is gone.
// nothing in this product names a hostcall or an `@_expose` anymore.
@main
struct WebUIWorkspacesIsland {
	static func main() {
		IslandEntry.run(SheetsLite.self)
	}
}
