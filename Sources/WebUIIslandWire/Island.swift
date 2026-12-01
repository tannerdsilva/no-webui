// MARK: - the island contract
//
// one protocol for both sides of the wire. a conformer is the *whole* island:
// `body` runs on the server for the region's first-render fallback and, built
// by the `wasm-island` verb, inside the artifact's `webui_render_region`
// export. it returns a `ViewNode` — the same flat-arena DSL a page uses — so
// the island's markup and the host's markup cannot drift apart.
//
// the protocol lives here, in the wire, rather than in `WebUICore`: an island
// artifact links only the shared layer (`WebUIIslandWire` and below), and a
// product's `main` calls `IslandEntry.run(MyIsland.self)`, so the type has to
// be reachable without `WebUICore` (which links swift-log and cannot join an
// embedded wasm build). `WebUICore` re-exports this module, so `import WebUI`
// names `Island` (and the payload protocols its `Input` is bound to) exactly
// the way an island product does.
//
// the 4.x quartet (`Island`/`ResizableIsland`/`TypedIsland`/
// `TypedResizableIsland`) returned raw `String`s and is gone at 5.0.0 — one
// protocol, one mount view, one entry call.

import WebUIMarkup

/// same-Swift logic that compiles into a standalone wasm module and is fetched
/// lazily by a page that declares the capability.
///
/// declaring an island is the whole wiring: ``WebUICore/IslandView`` mounts the
/// region, `WebUIDocument` folds `name` into the emitted `RuntimeConfig`, and
/// the engine fetches `/__assets/webui-<name>.wasm` only for a granted name.
public protocol Island: Sendable {
	/// the payload the region carries in `data-webui-args` and the artifact
	/// decodes before rendering.
	///
	/// `String` (the default) keeps the engine's json envelope (`{"input": …}`)
	/// — the wire every 4.x string island already ships; a typed payload rides
	/// a versioned binary frame (`{"frame": …}`) instead, so both sides agree
	/// on a layout without a json parse. the bound is what the frame's encoder
	/// and decoder need: a witness must be able to cross the wire both ways.
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String

	/// the capability grant — the engine mounts every region carrying
	/// `data-webui-island="<name>"` only when the page's emitted config grants
	/// it. an empty name is never granted.
	static var name: String { get }

	/// whether the engine re-renders the region at the measured container
	/// width (on mount and on every resize).
	///
	/// `false` by default: a static island renders once. a resizable one
	/// carries `data-webui-island-resize="true"`, which is what the engine
	/// watches.
	static var resizes: Bool { get }

	/// the region's output for a given input.
	///
	/// `width` is the measured container width in css pixels, or `nil` when
	/// unknown — always `nil` on the server, where no layout has happened. a
	/// resizable conformer must render a legible default layout without one;
	/// a static conformer ignores the argument.
	static func body(_ input: Input, width: Int?) -> ViewNode
}

extension Island {
	/// static by default: the engine renders the region once and never watches
	/// its container.
	public static var resizes: Bool { false }
}
