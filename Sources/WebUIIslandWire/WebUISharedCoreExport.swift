// island-authoring seam: everything in the foundation-free leaf is visible to
// `import WebUIIslandWire` consumers. an island author works in `htmlEscape`,
// `JSONValue` and the render primitives without also naming the leaf — and,
// critically, without depending on `WebUICore`, which links swift-log and
// cannot join an embedded wasm build.
@_exported import WebUISharedCore

// markup seam: the island's body is a `ViewNode` built by the same
// `ElementBuilder` the host renders with, so the DSL is re-exported here and a
// page compiles identically on both sides of the wire.
@_exported import WebUIMarkup
