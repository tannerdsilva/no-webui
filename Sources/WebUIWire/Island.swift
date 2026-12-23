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

/// how a bundle member's `data-webui-args` object maps onto a string island's
/// `body` input.
///
/// a single-island product picks the door by calling `IslandEntry.run` or
/// `IslandEntry.runArgs`; a bundle member has no per-product `main`, so the
/// island type declares the choice through ``Island/argsStyle``.
public enum IslandArgsStyle: Sendable {
	/// the engine's `{input, width, region}` mount envelope — the `run` door and
	/// the default; `body` receives the envelope's `input` string.
	case envelope
	/// the args object itself is the payload — the `runArgs` door; `body`
	/// receives the args JSON verbatim (a structured payload such as the
	/// validate region's `{value, rules}` cannot ride the envelope).
	case wholeArgs
}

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

	/// the closed catalog of styles this island can render, across every branch
	/// of ``body(_:width:)``.
	///
	/// ``EmptyStyleScope`` by default: an island that renders only the sheet's
	/// own classes declares no scope, so "no styles" is a spelling rather than
	/// an absence. naming a scope is what lets the host document ship every rule
	/// the island might address — including the branch the server's first render
	/// did not take and only the hydrated artifact reaches.
	associatedtype Styles: StyleScope = EmptyStyleScope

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

	/// the payload schema this island writes into its mount frame's header.
	///
	/// `0` by default, and `0` is the legacy wire: the frame's schema word is
	/// zero, exactly the reserved word every 6.x frame already carries, so a
	/// static island's bytes do not move. an island whose payload layout
	/// changes raises this, the frame carries the number, and a decoder that
	/// expects a schema refuses a frame that does not match — a stale cached
	/// artifact and a fresh page then disagree about the layout instead of
	/// decoding garbage.
	static var schemaVersion: UInt16 { get }

	/// how a bundle member's `data-webui-args` object maps onto a string
	/// island's `body` input.
	///
	/// a single-island product picks the door by calling `IslandEntry.run`
	/// (`{input, width}` envelope) or `IslandEntry.runArgs` (the whole args
	/// object is the payload); a bundle member has no per-product `main`, so
	/// the choice lives on the type. `.envelope` is the default — an island
	/// that rides `run` declares nothing new; a structured-payload island such
	/// as validate declares `.wholeArgs`.
	static var argsStyle: IslandArgsStyle { get }

	/// this island's identity as a value: the capability grant, the artifact
	/// url the engine fetches, the hostcall capabilities and the resize flag.
	///
	/// derived from ``name``, ``capabilities`` and ``resizes`` by default, so a
	/// conformer that declares those three already has a handle and a page can
	/// carry the identity without naming the island type. a conformer whose
	/// artifact is served from a different path, or whose grant is wider than
	/// its own body implies, declares the handle instead.
	static var handle: IslandHandle { get }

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

	/// the legacy wire by default: the frame's schema word stays zero, which is
	/// what every 6.x typed frame already carried in its reserved bytes.
	public static var schemaVersion: UInt16 { 0 }

	/// the `{input, width}` mount envelope by default — the string door a
	/// bundle member uses when the island type declares nothing.
	public static var argsStyle: IslandArgsStyle { .envelope }

	/// the identity a conformer that declares only `name`/`capabilities`/
	/// `resizes` already has: the grant, the engine's lazy-fetch url for it,
	/// and the two flags.
	public static var handle: IslandHandle {
		IslandHandle(name: name, capabilities: capabilities, resizes: resizes)
	}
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

// MARK: - the empty action
//
// `Never` is the default `InteractiveIsland.Action`, so an island whose regions
// step no action at all — a canvas that only paints from its input, a probe
// with a host-door render — conforms without naming an action type and without
// writing a reducer. the conformance is deliberately *uninhabited*: no frame
// can ever decode into it, so the action door stays inert by construction
// rather than by a flag.

extension Never: Action {
	/// a family no wire id can spell as this type's own: `never`.
	public static let family = "never"

	/// no slots — there is no instance to carry any.
	public var parts: [ActionPart] { [] }
}

extension Never: DecodableAction {
	/// nothing decodes: an empty action type models no frame.
	public init?(parts: [ActionPart]) { return nil }

	/// nothing decodes: the derived door would say the same, spelled here so
	/// the empty action's inertness is visible at the declaration.
	public init?(key: ActionKey, event: EventData) { return nil }
}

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

	/// the closed catalog of styles this island can render, across every branch
	/// of ``body(_:width:)`` — ``Island/Styles`` for the interactive door.
	///
	/// ``EmptyStyleScope`` by default, for the reason a static island's is: a
	/// region that renders only the sheet's own classes declares no scope.
	associatedtype Styles: StyleScope = EmptyStyleScope

	/// the per-region value the reducer steps. `Sendable` because the artifact
	/// keeps one table of these behind a lock and reads it from two exports.
	associatedtype State: Sendable

	/// the actions this island models. the wire frame names the family and its
	/// slots; a frame this type does not model is dropped, leaving the region
	/// as it was.
	///
	/// `Never` by default: an island that steps state from binary host events
	/// (`handle(_:state:host:)`) rather than from action frames names no action
	/// type and writes no reducer, and the action door stays inert because no
	/// frame can decode into an uninhabited type.
	associatedtype Action: DecodableAction = Never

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

	/// the payload schema this island writes into its mount frame's header, as
	/// ``Island/schemaVersion`` does.
	///
	/// `1` by default: an interactive island's artifact reads binary host
	/// events and its state survives across renders, so its frame is versioned
	/// from the start. `0` is the legacy wire and stays readable by a decoder
	/// that expects either `0` or nothing.
	static var schemaVersion: UInt16 { get }

	/// this island's identity as a value, as ``Island/handle`` is: the grant,
	/// the artifact url, the hostcall capabilities and the resize flag.
	static var handle: IslandHandle { get }

	/// the WUI2 room this island's pose writes ride, or `nil` for an island
	/// that speaks no collaborative transport.
	///
	/// `nil` by default. a conformer that names a room has its artifact join it
	/// once, at start-up, through `webui_link.link_join`; the peer id it binds as
	/// is ``syncPeer``. an island whose grant omits `.sync` joins nothing, so a
	/// room name alone ships no bytes and no connection.
	static var syncRoom: String? { get }

	/// the peer id this replica binds and stamps its writes with.
	///
	/// a small stable integer derived from ``syncRoom`` — every tab of one
	/// product derives the same number, and the stamp's epoch/counter is what
	/// separates their writes. a product that needs one id per tab overrides it.
	static var syncPeer: UInt32 { get }

	/// the state a region starts in, derived from its mount input.
	static func initialState(from input: Input) -> State

	/// step `state` by one action. the one place a client-side transition is
	/// written, and therefore the one place a test has to drive.
	static func reduce(_ state: inout State, action: Action)

	/// the region's output for a given state. `width` is the measured container
	/// width in css pixels, or `nil` on the server and for a static island.
	static func body(_ state: State, width: Int?) -> ViewNode

	/// step `state` by one binary host event — a pointer sample, a key, a
	/// timer, a blob reply.
	///
	/// the door the client ABI's event/frame hooks call: the engine hands the
	/// artifact one `webui_event(channel, ptr, len)` frame, the region decodes
	/// it into a ``HostEvent``, and this is where the island's state steps. the
	/// `host` sink is how the handler answers the host — arm a timer, request a
	/// frame, decode an image — without naming a wasm import.
	///
	/// empty by default: an island that models no host event keeps its state
	/// exactly as it was.
	static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink)

	/// paint the host's side of the region for `state` — the display list a
	/// canvas flush carries, the accessibility mirror, an exported surface.
	///
	/// called for every live region after ``handle(_:state:host:)`` and on
	/// every `webui_frame(now_ms)`, so a render loop is state → `render` →
	/// host. empty by default: an island that draws no canvas has nothing to
	/// paint.
	static func render(_ state: State, host: inout some HostSink)
}

extension InteractiveIsland {
	/// static by default, for the same reason ``Island/resizes`` is.
	public static var resizes: Bool { false }

	/// no host door by default, for the same reason ``Island/capabilities`` is.
	public static var capabilities: ClientCapabilities { [] }

	/// versioned from the start: an interactive island's frame carries schema
	/// `1`, and the legacy `0` stays readable.
	public static var schemaVersion: UInt16 { 1 }

	/// the identity a conformer that declares only `name`/`capabilities`/
	/// `resizes` already has, as ``Island/handle`` is.
	public static var handle: IslandHandle {
		IslandHandle(name: name, capabilities: capabilities, resizes: resizes)
	}

	/// no collaborative transport by default.
	public static var syncRoom: String? { nil }

	/// a stable, small peer id derived from ``syncRoom``.
	///
	/// fnv-1a 32 over the room name, folded to 16 bits and never zero (zero is
	/// the "no author" stamp the room refuses). both the browser and the host
	/// derive the same number from the same string, so a peer id is a property of
	/// the product, not of a build.
	public static var syncPeer: UInt32 {
		var hash: UInt32 = 2_166_136_261
		for byte in (syncRoom ?? "").utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16_777_619
		}
		let folded = hash & 0x0000_FFFF
		return folded == 0 ? 1 : folded
	}

	/// no reducer by default: an island that steps only binary host events
	/// leaves every action frame alone.
	public static func reduce(_ state: inout State, action: Action) {}

	/// no event handling by default.
	public static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {}

	/// nothing to paint by default.
	public static func render(_ state: State, host: inout some HostSink) {}
}

// MARK: - the compute contract
//
// the fourth island door: `webui_worker_exec(ptr, len)` — one opaque request
// in, one opaque answer out, no json and no region. an island that conforms
// answers the host's generic compute request; `IslandEntry.run` installs the
// worker hook for exactly those conformers, and the artifact compiles the
// export only when its grant names `.worker`.

/// an island (or kernel) that answers one opaque binary compute request.
public protocol WorkerCompute: Sendable {
	/// the request's answer: one byte array in, one byte array out.
	static func compute(_ request: [UInt8]) -> [UInt8]
}

// MARK: - the descriptor and the seeded region identity
//
// the handle is the island's identity as a value; these two doors are what a
// mount and an artifact do with it. a document records the descriptor the
// handle names (so a page's grant and its region cannot drift), and an island
// artifact seeds the identity of the events it decodes from the handle and the
// engine's region key (so the identity is a property of the declaration rather
// than of the moment the region mounted).

#if !hasFeature(Embedded)
extension IslandDescriptor {
	/// the descriptor a handle names: the grant, the artifact url, the hostcall
	/// capabilities and the resize flag, straight off the island's identity.
	public init(handle: IslandHandle) {
		self.init(
			name: handle.name,
			entryURL: handle.assetURL,
			capabilities: handle.capabilities,
			resizes: handle.resizes
		)
	}
}
#endif

extension IslandHandle {
	/// the `island` domain salt: those six ascii bytes as a seed word.
	///
	/// `DOMTarget` mints over the bare seed, so the salt is what keeps an
	/// island's region identity from ever colliding with an element's id.
	private static let domainSalt: UInt64 = 0x6973_6c61_6e64

	/// the deterministic root identity of this island's region `key`.
	///
	/// the engine keys a region by the id it minted (`r1`, `r2`, …) and hands
	/// it to the artifact in the mount envelope; the artifact needs one
	/// `ComponentID` for the events it decodes. seeding it from the handle and
	/// that key makes the identity a property of the declaration: two mounts of
	/// one island are two identities, a re-mount of one region is the same one,
	/// and no process-wide counter is involved.
	///
	/// the fold is ``StyleHash``'s under ``domainSalt``, so the token is
	/// identical on the host, in an embedded wasm island and in a test.
	public func componentToken(region key: String = "") -> IDToken {
		var hash = StyleHash(seed: IslandHandle.domainSalt)
		hash.combine(name)
		hash.combine(key)
		return IDToken(rawHash: hash.state)
	}

	/// the `ComponentID` an event fired in `region` names: the 8-byte token, so
	/// the wire id is derived on demand and never chosen by a call site.
	public func componentID(region key: String = "") -> ComponentID {
		ComponentID(componentToken(region: key))
	}
}

