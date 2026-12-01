// server-layer seam: everything in the foundation-free leaf is visible to
// `import WebUICore` consumers, so the split is invisible to call sites.
@_exported import WebUISharedCore

// markup seam: the flat arena and the markup DSL are re-exported from the leaf
// the islands also build against, so `import WebUICore` (and therefore
// `import WebUI`) keeps naming `View`, `ViewNode`, `Div`, `ElementAttribute`
// and their siblings without a second import at any call site.
@_exported import WebUIMarkup
