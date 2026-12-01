// server-layer seam: everything in the foundation-free leaf is visible to
// `import WebUICore` consumers, so the split is invisible to call sites.
@_exported import WebUISharedCore

// markup seam: the flat arena and the markup DSL are re-exported from the leaf
// the islands also build against, so `import WebUICore` (and therefore
// `import WebUI`) keeps naming `View`, `ViewNode`, `Div`, `ElementAttribute`
// and their siblings without a second import at any call site.
@_exported import WebUIMarkup

// island seam: the `Island` contract's `Input` is bound to the payload
// protocols `WebUIIslandWire` declares, and `String`'s conformance to them
// lives there too — a conformance a conforming file cannot use unless the
// module that declares it is visible. re-exporting is what makes
// `struct MyIsland: Island` compile (warning-free) in a file that imports only
// `WebUI`, and it is the same story the 5.0 islands tell: the host and the
// artifact are one family, so `IslandWriter`, `IslandReader`, `IslandEnvelope`
// and `@IslandPayload` are part of the host API too.
@_exported import WebUIIslandWire
