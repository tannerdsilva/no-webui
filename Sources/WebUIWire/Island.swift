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

	/// the hostcall capabilities this island's artifact declares.
	///
	/// `[]` by default — an ordinary island reaches no host door, exports only
	/// the five-export island wire, and keeps its bytes. declaring a capability
	/// is what makes `IslandEntry.run` install the allocator/pump ABI, and what
	/// the island plugin audits the artifact's `webui_*` imports against: an
	/// import the grant does not cover fails the build that produced it.
	static var capabilities: ClientCapabilities { get }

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

	/// no host door by default: the artifact exports only the five-export
	/// island wire and imports nothing beyond wasi.
	public static var capabilities: ClientCapabilities { [] }
}

// MARK: - the interactive island contract
//
// a static island renders once and is done. an interactive one keeps a value
// of `State` per region, on the client, and steps it with actions the page
// tags: a click or input carrying `data-island-action="<wire id>"` reduces the
// state and re-renders that one region, with no websocket frame and no server
// round-trip (the engine's local dispatch, `webui_dispatch_event`).
//
// the action is the same `ActionKey` vocabulary the router already speaks —
// `ActionPart`/`ActionKey`/`DecodableAction` live in `WebUIMarkup`, the leaf —
// so an island's control and a server-routed control spell their payload the
// same way, and `.islandAction(_:)` writes the frame an `ActionKey` already
// knows how to read.
//
// the state is per *region*, not per artifact: two mounts of the same island
// on one page hold two states, and a region's state is seeded from the input
// its own mount envelope carried.

/// an island whose regions hold client-side state and step it locally.
///
/// conforming is the whole wiring: ``WebUICore/IslandView`` mounts the region
/// (server-rendering `body(initialState(from:), width: nil)` as the first
/// paint), the engine mounts the artifact, and every `[data-island-action]`
/// inside the region reduces that region's state and patches it.
///
/// `reduce` is the only mutation door — there is no settable state and no
/// callback — so the client's transitions are exactly the function a test
/// drives, and a reducer that ignores an action leaves the region's bytes
/// unchanged.
public protocol InteractiveIsland: Sendable {
	/// the payload the region carries in `data-webui-args` and the artifact
	/// decodes before seeding state. `String` keeps the engine's json envelope,
	/// exactly as a static island's does; a typed payload rides the versioned
	/// binary frame.
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String

	/// the per-region value the reducer steps. `Sendable` because the artifact
	/// keeps one table of these behind a lock and reads it from two exports.
	associatedtype State: Sendable

	/// the actions this island models. the wire frame names the family and its
	/// slots; a frame this type does not model is dropped, leaving the region
	/// as it was.
	associatedtype Action: DecodableAction

	/// the capability grant — the engine fetches `/__assets/webui-<name>.wasm`
	/// only for a name the page's emitted config grants.
	static var name: String { get }

	/// whether the engine re-renders the region at the measured container
	/// width (on mount and on every resize), as ``Island/resizes`` does.
	static var resizes: Bool { get }

	/// the hostcall capabilities this island's artifact declares, as
	/// ``Island/capabilities`` does.
	///
	/// the reducer and the mount path are local; the capabilities are what an
	/// interactive island additionally asks the host for — a canvas to draw
	/// into, storage to keep a draft, a keymap. `[]` by default.
	static var capabilities: ClientCapabilities { get }

	/// the state a region starts in, derived from its mount input.
	static func initialState(from input: Input) -> State

	/// step `state` by one action. the one place a client-side transition is
	/// written, and therefore the one place a test has to drive.
	static func reduce(_ state: inout State, action: Action)

	/// the region's output for a given state. `width` is the measured container
	/// width in css pixels, or `nil` on the server and for a static island.
	static func body(_ state: State, width: Int?) -> ViewNode
}

extension InteractiveIsland {
	/// static by default, for the same reason ``Island/resizes`` is.
	public static var resizes: Bool { false }

	/// no host door by default, for the same reason ``Island/capabilities`` is.
	public static var capabilities: ClientCapabilities { [] }
}
