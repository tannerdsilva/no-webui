// server-layer seam: the whole wire leaf is visible to `import WebUICore`
// consumers, so the split between the shared core, the markup DSL and the
// island contract is invisible to call sites. `import WebUICore` (and therefore
// `import WebUI`) keeps naming `View`, `ViewNode`, `Div`, `ElementAttribute`,
// `Island`, `IslandWriter`, `IslandEnvelope` and `@IslandPayload` without a
// second import at any call site.
//
// the island seam is the same story the 5.0 islands tell: the host and the
// artifact are one family, and `String`'s payload conformances live in the same
// module, so `struct MyIsland: Island` compiles warning-free in a file that
// imports only `WebUI`.
@_exported import WebUIWire
