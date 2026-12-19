# capability islands — running your Swift in the browser

an island is **your Swift logic, compiled to a small standalone wasm module, running
client-side**. the same source also runs on the server as the region's first-render
fallback, so a page is never broken when the artifact is missing.

use an island when the work is a **pure function of client-local facts** — input
validation, formatting, measured-width layout, a counter a visitor steps, filtering a
snapshot the page already carries. use an ordinary component (the websocket event path)
when the work needs server state or persistence: the server stays authoritative, and a
round trip is the correct price.

this guide is the end-user contract, both for islands authored in this package and for a
**consumer package outside no-webui** that depends on its published products and ships
its own island (§3). the machinery lives in `Sources/WebUIWire/` (the shared leaf both
sides build against), `Sources/WebUIWire/Island.swift` (the protocols and the wire
contract), `Sources/WebUI/Island.swift` (the mount view and the region emitter),
`Sources/WebUIClientRuntime/` (the wasi entry harness), one target per capability, and
the engine's island block in `designer/assets/webui-engine.js`.

---

## 1. the surfaces — one leaf, two protocols, one mount view

an island is four declarations, and nothing else:

| declaration | lives in | what it is |
|---|---|---|
| `WebUIWire` | `Sources/WebUIWire/` | the shared leaf: `ViewNode`, `ViewBuilder`, the primitive views, `ActionKey`/`ActionPart`/`DecodableAction`, `ClassName`, `ClientCapabilities`, `WebUIAsset`, the payload codecs. both the host (`import WebUI`) and an island artifact build against it, so the island's markup and the page's markup are one DSL |
| `Island` | `WebUIWire` | a region's output as a pure function of its input |
| `InteractiveIsland` | `WebUIWire` | a region that holds client-side state and steps it locally, with no websocket frame |
| `IslandView<I>` | `WebUI` | the one mount view; the initializer selects static/typed/interactive |

`WebUI` re-exports `WebUIWire` (`@_exported`), and `WebUIServer` does too, so `import
WebUI` names all four without a second import, and a file that imports only the leaf
still compiles the island's `body`. the protocol lives in the wire rather than in
`WebUI` because an artifact links only the shared layer — `WebUI` links swift-log and
cannot join an embedded wasm build.

### `Island`

```swift,illustrative="type-signature excerpt — Island protocol requirements"
public protocol Island: Sendable {
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
	associatedtype Styles: StyleScope = EmptyStyleScope
	static var name: String { get }
	static var resizes: Bool { get }
	static var capabilities: ClientCapabilities { get }
	static var schemaVersion: UInt16 { get }
	static var handle: IslandHandle { get }
	static func body(_ input: Input, width: Int?) -> ViewNode
}
```

- `Input` defaults to `String`, and the default is the engine's json `{"input": …}`
  mount envelope — the wire every 4.x string island already ships. a typed payload
  rides a versioned binary frame instead (§5).
- `Styles` defaults to `EmptyStyleScope`: the closed catalog of styles `body` can
  render. naming a scope is what lets the host document ship every rule the island
  might address, including a branch the server's first render did not take.
- `name` is the **capability grant**. the engine fetches `/__assets/webui-<name>.wasm`
  only for a name the page's emitted config grants, so a declaration is also a
  permission. an empty name is never granted.
- `resizes` is the **client re-render loop**. `false` (the protocol default) renders
  once at mount. `true` emits `data-webui-island-resize="true"`, which the engine
  watches with a `ResizeObserver` and re-renders at the measured container width — on
  mount and on every resize.
- `capabilities` is the **hostcall grant**, `[]` by default: an ordinary island reaches
  no host door and exports only the five-export wire. declaring one makes
  `IslandEntry.run` install the client ABI and is what the island plugin audits the
  artifact's `webui_*` imports against. the vocabulary is six options —
  `.domOps`, `.graphics`, `.sync`, `.storage`, `.input`, `.worker` (`ClientCapabilities`,
  `Sources/WebUIWire/ClientCapabilities.swift`).
- `schemaVersion` is the payload schema written into the typed frame header: `0` by
  default (the legacy wire) on `Island`, `1` on `InteractiveIsland`.
- `handle` is the island's identity as a value (`IslandHandle(name:capabilities:resizes:)`):
  the grant, the artifact url and the flags, derived from `name`/`capabilities`/`resizes`
  by default.
- `body(_:width:)` returns a `ViewNode`. `width` is the measured container width in css
  pixels, or `nil` when unknown — always `nil` on the server, where no layout has
  happened. a resizable conformer must render a legible default layout without one; a
  static conformer ignores the argument.

### `InteractiveIsland`

```swift,illustrative="type-signature excerpt — InteractiveIsland protocol requirements"
public protocol InteractiveIsland: Sendable {
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
	associatedtype Styles: StyleScope = EmptyStyleScope
	associatedtype State: Sendable
	associatedtype Action: DecodableAction = Never
	static var name: String { get }
	static var resizes: Bool { get }
	static var capabilities: ClientCapabilities { get }
	static var schemaVersion: UInt16 { get }
	static var handle: IslandHandle { get }
	static var syncRoom: String? { get }
	static var syncPeer: UInt32 { get }
	static func initialState(from input: Input) -> State
	static func reduce(_ state: inout State, action: Action)
	static func body(_ state: State, width: Int?) -> ViewNode
	static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink)
	static func render(_ state: State, host: inout some HostSink)
}
```

a static island renders once and is done. an interactive one keeps a value of `State`
per **region**, on the client, and steps it with actions the page tags. `reduce` is the
only mutation door — there is no settable state and no callback — so the client's
transitions are exactly the function a test drives, and a reducer that ignores an action
leaves the region's bytes unchanged. `Action` defaults to `Never`: an island that steps
state only from binary host events (`handle(_:state:host:)`, called by the client ABI's
event/frame hooks) names no action type and writes no reducer. `render(_:host:)` paints
the host's side of the region for a canvas flush or an accessibility mirror; both
defaults are empty. `syncRoom`/`syncPeer` name the WUI2 collaboration room a
collaborative island joins when its grant includes `.sync` (`nil` by default).

the action vocabulary is the one the router already speaks: `ActionPart` / `ActionKey` /
`DecodableAction` live in `WebUIWire`, so an island's control and a server-routed
control spell their payload the same way. `.islandAction(_:)` writes
`data-island-action="<family>~<slot>…"`, the engine resolves the nearest
`[data-island-action]` inside a mounted region, calls the artifact's
`webui_dispatch_event` export, and patches **that one region** — zero websocket frames,
zero server round trips, zero javascript authored by the page.

state is per *region*, not per artifact: two mounts of the same island on one page hold
two states, and a region's state is seeded from the input its own mount envelope carried.

### `IslandView`

one mount view for every island. the type parameter is unconstrained and each
initializer carries the protocol it needs, because a static and an interactive island
share the mount view without sharing a protocol:

```swift,illustrative="type-signature excerpt — initializer declarations without bodies"
public struct IslandView<I>: ArenaBackedView {
	public init(_ type: I.Type, input: String) where I: Island, I.Input == String
	public init(_ type: I.Type, input: I.Input) where I: Island
	public init(_ type: I.Type, input: String) where I: InteractiveIsland, I.Input == String
	public init(_ type: I.Type, input: I.Input) where I: InteractiveIsland
}
```

the `String` initializers emit the engine's `{"input": …}` envelope; the typed ones emit
the base64 frame in `{"frame": …}`. an interactive mount's server-side first paint is
`body(initialState(from: input), width: nil)` — the same bytes the artifact produces for
the same region before anyone clicks, which is what makes the fallback and the mount
interchangeable.

declaring the view **is the whole wiring**. `WebUIDocument` harvests every mounted
region from the render walk and folds each island's name into the emitted
`RuntimeConfig.capabilities` (and its `entryURL` into `islandURLs`, a caller-published
url winning), merging with any explicit `runtimeConfig:`/`clientMode:` list
(deduplicated, caller order preserved); a body that mounts no island leaves the emitted
config byte-identical. a pre-rendered body carries an empty manifest and folds nothing.
the region emits:

```html
<div data-webui-island="my-island"
     data-webui-island-resize="true"            <!-- resizable islands only -->
     data-webui-args='{"input":"input text"}'>…fallback markup…</div>
```

`data-webui-island-state` is engine-owned: absent until mount, then `mounted` or
`unmapped` (absent/failed artifact — the fallback stays). the args attribute is
single-quoted and double-escaped (the json first, then the attribute value), so a
hostile input cannot break out of it.

## 2. worked example — a string island, end to end

four files plus one page line. the reference implementation is
`Sources/WebUIIslandFixtures/WidthProbeIsland.swift` (capability) +
`Sources/WebUIWidthProbeIsland/main.swift` (product).

### step 1 — the capability module (a leaf)

put the logic in its own target so both sides reach it and nothing else does. it must
stay **Foundation-free** (it builds for wasm32-wasi) and it may import only the shared
layer.

```swift
// Sources/MyCapability/GreetingIsland.swift
import WebUIWire

public enum GreetingIsland: Island {
	/// the capability grant: the engine fetches
	/// `/__assets/webui-greeting.<sha8>.wasm` only for a page that declares it.
	public static let name = "greeting"

	/// the region: the input, escaped, in the page's own component vocabulary.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		Span { Text("hello, \(input)") }.viewNode
	}
}
```

a resizable one says so and renders a default layout for `nil`:

```swift
public enum ProbeIsland: Island {
	public static let name = "probe"
	public static var resizes: Bool { true }

	public static func body(_ input: String, width: Int?) -> ViewNode {
		let canvas = max(160, min(width ?? 320, 4096))
		return Div(class: "island") {
			Span { Text(input) }
			Span { Text("\(canvas)px") }
		}.viewNode
	}
}
```

### step 2 — the product entry (one line)

```swift,illustrative="product entry imports consumer and runtime modules; not host library-compilable"
// Sources/WebUIGreetingIsland/Main.swift
import MyCapability
import WebUIClientRuntime

@main
struct WebUIGreetingIsland {
	static func main() {
		IslandEntry.run(GreetingIsland.self)
	}
}
```

`IslandEntry` (in `WebUIClientRuntime`) owns the wasi plumbing — the input and frame
buffers, utf-8 decode, the five standard exports (§6), and the mount-envelope decode —
so a product's `main` is one unconditional line with no `#if os(WASI)` at the call site:
the conditional lives inside `run`, which compiles to a no-op on a host build. a
*capability* product adds no export of its own — its surface is exactly the wire ∪ ABI
set — while a static island (an empty grant) is permitted to keep one `@_expose(wasm, …)`
function of its own (no island product currently declares one).

### step 3 — the manifest

```swift,illustrative="Package.swift target manifest fragment"
.target(name: "MyCapability", dependencies: ["WebUIWire"]),
.executableTarget(
	name: "WebUIGreetingIsland",
	dependencies: ["WebUIClientRuntime", "MyCapability"]
),
```

the target's name is what the plugin discovers (every executable target whose name ends
in `Island`) and what it derives the capability name from — `WebUIGreetingIsland` becomes
`greeting` (§6). in a package outside no-webui the dependencies are product edges
(`.product(name: "WebUIClientRuntime", package: "no-webui")`) and the shared module is
declared in `webui-islands.json` — see §3.

### step 4 — the page

```swift,body
IslandView(GreetingIsland.self, input: "world")
```

that one expression emits the mount point, the escaped args envelope and the
server-rendered fallback, and grants the capability in the emitted config. there is no
second registration step, on either side.

### step 5 — build, embed, serve

```bash
swift package --disable-sandbox plugin wasm-island --all
# -> .build/out/Products/Release-webassembly-wasm32/WebUIGreetingIsland.wasm
# -> .build/wasm-islands/IslandsManifest.json
```

then rebuild the host once (`swift build`): the embed plugin reads the manifest and
generates `WebUIIslandAssets` into every target in the package graph that depends on
`WebUIServer` and has `WebUIEmbedPlugin` attached, so serving is two lines.

```swift,illustrative="abridged snippet — placeholder arguments"
let assets = WebUIIslandAssets.all          // both routes per island
WebUIDocument(
	…,
	runtimeConfig: RuntimeConfig(islandURLs: WebUIIslandAssets.urls),
	…
)
```

## 3. consuming from a package outside no-webui

a consumer package — an external package, or any downstream package with a dependency
on `no-webui` — builds, embeds and serves its own islands through the same products and
plugin. nothing in the flow requires the source to live inside this repo. the tested
reference is the external canary fixture in the hardening run (`.hermes/hardening-runs/…/external-canary`):
it resolved `no-webui` as a path dependency, cross-built two islands, embedded them and
built with `WEBUI_REQUIRE_ISLANDS=1`.

### the consumer's manifest

the package depends on `no-webui` and names the **products** it consumes — never the
internal targets — for each layer it touches: `WebUIWire` for a capability module and a
shared module, `WebUIClientRuntime` for an island product, `WebUIChartSpec` for the
chart capability, `WebUI`/`WebUIServer` for the host. the host target attaches the
build-tool plugin `.plugin(name: "WebUIEmbedPlugin", package: "no-webui")`; the command
plugin (`wasm-island`) needs no attachment — it is invoked from the consumer's root
through the dependency graph.

```swift,illustrative="Package.swift manifest — the consumer package"
// Package.swift in the consumer package (outside no-webui)
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "my-app",
	platforms: [.macOS(.v15)],
	dependencies: [
		.package(path: "../no-webui"),               // or .package(url: …, from: …)
	],
	targets: [
		// the consumer's own shared layer, declared in webui-islands.json
		.target(
			name: "MyShared",
			dependencies: [
				.product(name: "WebUIWire", package: "no-webui"),
			]
		),
		// the capability module: a leaf over the shared layer
		.target(
			name: "MyCapability",
			dependencies: [
				.product(name: "WebUIWire", package: "no-webui"),
				"MyShared",
			]
		),
		// the island product: one IslandEntry.run over the capability
		.executableTarget(
			name: "MyGreetingIsland",
			dependencies: [
				.product(name: "WebUIClientRuntime", package: "no-webui"),
				"MyCapability",
			]
		),
		// the host: products + the embed build-tool plugin
		.executableTarget(
			name: "MyHost",
			dependencies: [
				.product(name: "WebUI", package: "no-webui"),
				.product(name: "WebUIServer", package: "no-webui"),
				.product(name: "WebUIHost", package: "no-webui"),
				.product(name: "WebUIWire", package: "no-webui"),
				"MyShared",
			],
			exclude: ["Assets"],
			plugins: [
				.plugin(name: "WebUIEmbedPlugin", package: "no-webui"),
			]
		),
	]
)
```

### the shared-module door — `webui-islands.json` and `--shared-module`

the dependency graph audit treats a capability module as a leaf over the shared layer
(§6). the built-in shared layer is fixed — `WebUIWire`, `WebUIClientRuntime`,
`WebUICanvas`, `WebUISync`, `WebUIDesignSystemMacros` — so a consumer whose capability
module imports its **own** shared module (`MyCapability` → `MyShared`) must declare that
module as shared or the graph audit refuses the edge. there are two doors, unioned with
the built-in set:

1. the committed declaration file `<packageRoot>/webui-islands.json`, schema 1:

```json
{
  "schema": 1,
  "sharedModules": ["MyShared"]
}
```

2. the per-invocation flag `--shared-module <Module>`, repeatable:

```bash
swift package --disable-sandbox plugin wasm-island --all --shared-module MyShared
```

the effective shared set is the built-in layer ∪ the declaration file ∪ every
`--shared-module` flag. validation is strict and names the origin: an absent file
yields `[]`; an unreadable file, a decode failure (`expected {"schema": 1,
"sharedModules": ["Module"]}`) or an unknown schema is a usage error naming the file; a
built-in named again is a no-op; a name ending in `Island` is refused as "an island
product, not a shared module"; and any other name must be a target of this package, or
the error says it "is not a target of this package" and lists the targets. a typo
therefore cannot silently re-enable the leaf rule it was declared to satisfy.

`WebUISync`'s and `WebUICanvas`'s place in the built-in set, and the consumer's
declared module, are what let a capability module depend on shared code without the
edge reading as capability-to-capability. the canary proves both directions: without
`webui-islands.json` (and no flag) the verb exits 1 with
`capability module CanaryCapabilities depends on capability module CanaryShared —
capability modules are leaves`; with the file — or with
`--shared-module CanaryShared` — the same build exits 0.

### the chart island from an exported product

`WebUIChartSpec` is an **exported library product** of `no-webui`
(`.library(name: "WebUIChartSpec", targets: ["WebUIChartSpec"])` in `Package.swift`),
so a consumer builds the chart island without naming any internal target. the
consumer's package declares:

```swift,illustrative="Package.swift target manifest fragment"
.executableTarget(
	name: "WebUIChartIsland",
	dependencies: [
		.product(name: "WebUIClientRuntime", package: "no-webui"),
		.product(name: "WebUIChartSpec", package: "no-webui"),
	]
),
```

and its one-line entry imports the product directly:

```swift,illustrative="product entry imports runtime and chart-spec modules; not host library-compilable"
// Sources/WebUIChartIsland/main.swift
import WebUIClientRuntime
import WebUIChartSpec

IslandEntry.run(ChartIsland.self)   // derives name "chart" == ChartIsland.name
```

`ChartIsland` is public in `WebUIChartSpec` (`Sources/WebUIChartSpec/ChartIsland.swift`)
and conforms to `InteractiveIsland` with `Input = ChartSpec`; `IslandEntry.run` resolves
the typed interactive overload on that conformance. on the host side `import WebUIChart`
re-exports `WebUIChartSpec` (`@_exported`), so `Chart(spec).island(interactive:)` needs
only the `WebUIChart` product — but `IslandView` itself is not re-exported through
`WebUIChart`; import `WebUI` when a file spells the view type.

### build, embed, serve in the consumer

```bash
# in the consumer package root (outside no-webui)
swift package --disable-sandbox plugin wasm-island --all
# -> the consumer's own .build/out/…/<Product>.wasm and .build/wasm-islands/IslandsManifest.json

swift package --disable-sandbox plugin wasm-island --all --shared-module MyShared   # per-invocation shared module

WEBUI_REQUIRE_ISLANDS=1 swift build   # release build: fails if the manifest is missing
```

the command plugin is reached through the dependency graph, with the consumer's package
root as `<packageRoot>` for both `webui-islands.json` and the manifest. `WebUIEmbedPlugin`
attached to the host target generates `WebUIIslandAssets` from the consumer's manifest
(typed on the unified `WebUIAsset`), and the host serves it exactly as an in-package host
does:

```swift,illustrative="abridged snippet — placeholder document arguments"
import WebUIServer

let _: [WebUIAsset] = WebUIIslandAssets.all
let config = WebUIServerConfig(assets: WebUIIslandAssets.all)
let page = WebUIDocument(
	…,
	runtimeConfig: RuntimeConfig(islandURLs: WebUIIslandAssets.urls),
	…
)
```

`WEBUI_REQUIRE_ISLANDS=1` turns a missing manifest into a build failure naming the
`wasm-island` command, which is what the canary's release build asserted.

## 4. worked example — an interactive island, end to end

the reference implementation is `Sources/WebUIIslandFixtures/CounterIsland.swift` +
`Sources/WebUICounterIsland/main.swift`; the page mounts it with
`IslandView(CounterIsland.self, input: "0")`.

### the island

```swift
import WebUIWire

public enum CounterIsland: InteractiveIsland {
	public typealias Input = String
	public typealias State = Int
	public typealias Action = CounterIslandAction

	public static let name = "counter"
	public static let handle = IslandHandle(name: name)

	/// the region starts at the input's count, or 0 when it is not a number.
	public static func initialState(from input: String) -> Int {
		Int(input) ?? 0
	}

	/// the one transition: one increment per click.
	public static func reduce(_ state: inout Int, action: CounterIslandAction) {
		switch action {
		case .increment:
			state += 1
		}
	}

	/// the region. the button carries `data-island-action` and nothing else.
	public static func body(_ state: Int, width: Int?) -> ViewNode {
		Div(class: "island") {
			Span { Text("count \(state)") }
			Button("+1", class: "button", type: .button)
				.islandAction(CounterIslandAction.increment)
		}.viewNode
	}
}

/// the counter's one action: a payload-free `+1` verb.
public enum CounterIslandAction: DecodableAction {
	public static let family = "counter"

	case increment

	/// the encoder half: what `.islandAction` writes into the attribute
	/// (`counter~increment`).
	public var parts: [ActionPart] { [ActionPart("increment")] }

	/// the decoder half: any other frame in this family is not modelled, and a
	/// frame that does not decode leaves the region's bytes alone.
	public init?(parts: [ActionPart]) {
		guard parts.count == 1, parts[0].decoded == "increment" else { return nil }
		self = .increment
	}
}
```

### the product

```swift,illustrative="product entry imports fixture and runtime modules; not host library-compilable"
import WebUIIslandFixtures
import WebUIClientRuntime

@main
struct WebUICounterIsland {
	static func main() {
		IslandEntry.run(CounterIsland.self)     // `run` picks the interactive overload
	}
}
```

`run` resolves on the conformance: an `InteractiveIsland` gets the renderer **and** the
dispatch installed; a plain `Island` gets the renderer alone and
`webui_dispatch_event` returns `0`.

### what happens on a click

1. the engine's click handler resolves `t.closest('[data-island-action]')` inside the
   mounted region and reads `counter~increment`;
2. it writes `{"region":"r7","action":"counter~increment"}` into the module's input
   buffer and calls `webui_dispatch_event`;
3. the artifact's dispatch decodes the frame, `ActionKey(wireID:)` re-splits it into the
   family and slots, `I.Action(key:event:)` produces `.increment`,
   `InteractiveRegionTable.dispatch` reduces that region's state and returns the new
   html;
4. the engine sanitizes the fragment and swaps it into the region, and re-renders
   nothing else. no websocket frame is sent.

## 5. typed payloads — `@IslandPayload`, `IslandWriter`, `IslandReader`

a string island parses its input out of a json args object. a **typed** island ships the
input as a versioned binary frame instead: encoded once on the server, carried through
the engine untouched, decoded in the module with no json parse. use it when the payload
is structured data — a chart series, a page of rows — and the parse/allocation cost or
the wire size matters.

write the type and its stored properties; the codec is generated:

```swift
import WebUIWire

@IslandPayload
public struct SeriesPage: Sendable, Equatable {
	public var title: String
	public var values: [Double]

	public init(title: String, values: [Double]) {
		self.title = title
		self.values = values
	}
}
```

the expansion adds four conformances and their five members — the buffer-level pair the
envelope reads and writes (`IslandPayloadEncodable`, `IslandPayloadDecodable`) and the
cursor-level pair a nested payload composes through (`IslandPayloadWritable`,
`IslandPayloadReadable`). zero reflection, zero `Codable`, zero Foundation: the generated
body is straight-line cursor calls, so it compiles for the embedded wasm stdlib
unchanged.

supported stored-property types: `Bool`, `Int`, `UInt`, `Int32`, `Int64`, `UInt8`,
`UInt16`, `UInt32`, `UInt64`, `Double`, `String`, `Optional<T>`, `[T]`, a nested
`@IslandPayload` struct, and an integer raw-value enum. any other shape is refused at
the declaration with a diagnostic, never with code that fails to compile elsewhere.

### the wire layout

every type is written at a *fixed* width, never at the platform's width, so a 64-bit host
build and a 32-bit wasm island agree about the same value. big-endian throughout.

| type | bytes | encoding |
|---|---|---|
| `Bool` | 1 | `0x00` false, `0x01` true — any other byte is a decode error |
| `UInt8` | 1 | |
| `UInt16` | 2 | big-endian |
| `UInt32` | 4 | big-endian |
| `UInt64` | 8 | big-endian |
| `Int32` | 4 | two's complement, big-endian |
| `Int64` | 8 | two's complement, big-endian |
| `Int` | 8 | sign-extended from the platform width |
| `UInt` | 8 | zero-extended from the platform width |
| `Double` | 8 | the ieee-754 bit pattern (nan payloads survive) |
| `String` | 2 + n | u16 big-endian utf-8 byte count, clamped at `UInt16.max`, then the bytes |
| `[T]` | 2 + … | u16 big-endian element count, clamped at `UInt16.max`, then the elements |
| `T?` | 1 + … | presence tag: `0x00` absent, `0x01` present, then the payload |
| nested `@IslandPayload` | n | the nested payload's own bytes, in place (no length prefix) |
| integer raw-value enum | as its raw type | the raw value |

`Int`/`UInt` are the one platform-width trap: `Int` is 64 bits on the host and 32 on
wasm32, so the wire width is pinned at 8 and the reader refuses a value the decoding
platform cannot hold (`Int(exactly:)`) instead of truncating it.

the cursors are public, and a hand-written codec is still allowed where the macro does
not fit: `IslandWriter` is a bounds-checked big-endian writer that also *measures*
(`IslandWriter()` with no destination runs the same code and reports `count` — the exact
byte length), and `IslandReader` is a bounds-checked reader that throws a typed
`IslandCodecError` (`truncated`, `invalidBool`, `invalidPresence`, `invalidUTF8`,
`lengthExceedsRemaining`, `valueOutOfRange`, `invalidEnumCase`, `invalidRange`,
`trailingBytes`) with the byte offset the failure is anchored at. typed throws on both
(`throws(IslandCodecError)`) keep the embedded build free of `any Error`, which that
runtime does not carry.

decoding is **all-or-nothing**: a short buffer, a length that exceeds the bytes left, a
malformed bool, an invalid utf-8 run, an inverted or non-finite closed range, or an enum
raw value with no case throws, and the buffer-level door turns that into `nil` — the
region then keeps its server-rendered fallback. trailing bytes are rejected by
`finish()`, never ignored.

### the envelope

```
frame   := magic "WUI1" | u16be version | u16be schema | u32be payload length | payload
payload := the value's IslandPayloadEncodable bytes, exactly payload length
```

base64-armored inside the args object as `{"frame":"…"}`. the engine parses that
object, adds the measured width for a resize-flagged region, and hands the module its
mount envelope exactly as it does for a string island. **no javascript knows what a
frame is**, which is why the typed door cost zero engine bytes. the header exists so a
stale cached artifact and a fresh page cannot disagree about the payload layout: a
version mismatch is a clean fallback (`IslandEnvelope.decodeMount` → `nil` → empty
frame → the engine keeps the fallback), not a decoder reading garbage. the second word
is the frame format's version (`1`); the third is the island's payload `schemaVersion`
(`0` legacy by default on `Island`, `1` on `InteractiveIsland`) — a decoder expecting a
schema refuses a frame that carries another.

### the chart island — `ChartIsland`

the chart is the tree's reference *typed interactive* capability.
`WebUIChartSpec.ChartIsland` (`Sources/WebUIChartSpec/ChartIsland.swift`) is an
`InteractiveIsland` whose input is the whole chart declaration, and `WebUIChartSpec` is
an exported library product (`import WebUIChartSpec`,
`.product(name: "WebUIChartSpec", package: "no-webui")`, §3):

```swift,illustrative="abridged declaration — initialState/reduce/body omitted"
public enum ChartIsland: InteractiveIsland {
	public typealias Input = ChartSpec          // marks + config + id + aria label
	public typealias State = ChartIslandState   // the spec, plus the selected category
	public typealias Action = ChartIslandAction // data-island-action="chart-select~<category>"

	public static let name = "chart"
	public static var resizes: Bool { true }    // re-layout at every measured width

	// initialState / reduce / body are the real implementation; the reducer
	// toggles `selectedCategory` and `body` resolves the spec at `width`.
}
```

- **the frame.** `ChartSpec` travels as a `WUI1` frame — the same envelope and
  cursors every typed payload uses, with the payload written by
  `Sources/WebUIChartSpec/ChartWire.swift`. the codec is **hand-written, not
  `@IslandPayload`-generated**: the declaration carries a discriminated nine-case
  mark union, which the macro's stored-property grammar does not model. the wire
  rules are the macro's, spelled explicitly — fixed-width big-endian scalars, a tag
  byte per enum case, a presence tag per optional, a u16 element count per array, and
  a key-sorted dictionary. every unknown tag, bad presence byte, truncated buffer, and
  trailing byte throws `IslandCodecError`; the buffer-level door turns that into `nil`,
  so a stale artifact degrades to the server-rendered fallback instead of reading
  garbage.
- **the loop.** `resizes == true` emits `data-webui-island-resize="true"`, so the
  engine's `ResizeObserver` re-invokes the region renderer at each measured
  container width. `body(_:width:)` calls `ChartSpec.resolve(widthOverride:)` at
  that width, so the plot *re-lays out* (labels keep their size) instead of
  scaling a fixed svg. the server's first paint is the same call with `width ==
  nil`.
- **selection.** `ChartIslandAction` is the `chart-select` family: a mark click
  writes `data-island-action="chart-select~<category>"`, the reducer toggles
  `selectedCategory` (a new category replaces the selection, the same one clears
  it), and the region re-paints with **zero websocket frames**. a spec whose
  `ChartConfig/enablesIslandSelection` is `true` (set by
  `Chart.island(interactive: true)`) emits those actions; otherwise the region is
  a static resizable mount.
- **the mount.** `Chart.island(interactive:)` returns
  `IslandView<ChartIsland>`; the declaration is the view's `input`, so mounting a
  chart is one modifier and no payload plumbing.

## 6. the artifact contract

### the five exports

every island artifact exports the same five symbols, unconditionally:

| export | signature | what it is |
|---|---|---|
| `webui_input_ptr` | `() -> Int` | the writable input buffer's base pointer (64 KB) |
| `webui_frame_ptr` | `() -> Int` | the writable output frame's base pointer (256 KB) |
| `webui_frame_len` | `() -> Int` | the frame's current length in bytes |
| `webui_render_region` | `(ptr, len) -> Int` | decode the mount envelope, render, write the frame, return its pointer |
| `webui_dispatch_event` | `(ptr, len) -> Int` | decode `{region, action, value}`, reduce, write the new region html, return its pointer |

plus `_start` (the module's `main`, which installs the hooks) and `memory`. one wire
set, zero per-product branching: a static island installs no dispatch, and
`webui_dispatch_event` then returns `0` — which the engine reads exactly as it reads a
missing export, i.e. leave the region alone.

a product whose grant is non-empty additionally links the **client ABI**: eight
declarations in `WebUIWire` (`ClientABI`), compiled only behind `-DWEBUI_CLIENT_ABI`
and exported only for that product —

`webui_alloc`, `webui_free`, `webui_boot`, `webui_frame`, `webui_event`, `webui_pump`,
`webui_alloc_table`, `webui_worker_exec`.

`abiSurface(for:)` is the required ABI surface for a grant: the eight above minus
`webui_worker_exec` unless the grant contains `.worker` (the plugin defines
`WEBUI_CLIENT_WORKER` only then).

### the export audit

the export audit runs on the artifact that ships and pins two legal shapes:

- an **island artifact** (its dependency closure links `WebUIClientRuntime`) exports the
  five-export wire when its grant is empty, or wire ∪ `abiSurface(for:)` when the grant
  is non-empty;
- a **kernel artifact** (leaf-only, no island runtime) exports `abiSurface(for:)` and
  nothing else, and must declare **at least one capability** — a kernel with an empty
  grant fails the cross-build.

`memory` and `_start` are the wasm/wasi baseline and are expected but not declared in
source. the runtime's `@_expose` names are cross-checked against the wire set and the
leaf's against the ABI set, so those two can never drift silently. a **capability
island may not add a per-app `@_expose`**: the expected surface is exactly wire (5) or
wire ∪ `abiSurface(for:)` (12, or 13 with `webui_worker_exec` when `.worker` is
granted), so an extra symbol (`webui_editor_call`, `webui_sheet_call`, the
`webui_worker_pump`/`webui_worker_result` pair, …) fails the cross-build naming the extra
symbol — the grant audit could not cover such a door. a **static island** (an empty
grant) is exempt because it names no host door: the plugin's `customExports` check only
runs when the grant is non-empty, and no island product declares a bespoke export today.
a capability product is covered automatically — the export set is derived from its
grant, with no per-product exception list.

the **import audit** is the other half of the grant: every `webui_*` import in the
built artifact must be in a declared namespace, declared in
`Sources/WebUIWire/HostCalls.swift`, and covered by a capability the product declares;
an uncovered import fails the build that produced it.

### building — `wasm-island`

```bash
swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]]
  [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]...
```

```bash
swift package --disable-sandbox plugin wasm-island --all
# narrow to one product while developing:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland
# override the manifest name when the derivation is not what you want:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland=hello
# declare a consumer shared module for this invocation (repeatable):
swift package --disable-sandbox plugin wasm-island --all --shared-module MyShared
```

`--all` is the default: every executable target whose name ends in `Island` is
discovered and built in sorted order, into one `.build/wasm-islands/IslandsManifest.json`.
`--no-strip` keeps the name table and DWARF for readable devtools stack traces (custom
sections are stripped by default). `--sdk` overrides sdk detection; otherwise the highest
`*_wasm-embedded` id in `swift sdk list` wins. `--output` names a single artifact (refused with several
products). `--shared-module <Module>` adds to the shared layer for this run; the
committed form is `<packageRoot>/webui-islands.json` (§3).

before it spends a cross-build the verb audits the dependency graph; after it audits
symbols, imports and exports. every violation fails the build that produced it:

- **graph shape.** three rules over the package's own targets, with `shared` = the
  built-in layer ∪ `webui-islands.json` ∪ `--shared-module` flags, and `capability` =
  the union of every island product's closure intersected with the package's target
  names, minus `shared`, minus the island products themselves:
  - **r1 — a capability module is a leaf**: it may depend only on the shared layer; a
    capability module depending on another capability module fails
    (`capability module X depends on capability module Y — capability modules are leaves`).
  - **r2 — a product owns at most one capability module, or at most as many as it
    grants**: the check is `owned.count <= 1 || owned.count <= grant.count`, so a
    single-feature island owns at most one capability module while an app-scoped
    multi-feature workspace product may own several — never more than the capabilities
    it declares (`owned.count <= 1 || owned.count <= grant.count`; a workspace product
    links only what it grants).
  - **r3 — a shared module never depends on a capability module**: the shared layer is
    capability-free, built-in and consumer-declared alike.

  without these the symbol audit's "foreign" set is self-referential: an accidental edge
  would fold the leaked module into the product's own closure and the gate would call
  the leak legitimate. the closure walk follows both `.target` and `.product` edges
  (resolving a product through its targets), so a consumer island that reaches
  `WebUIClientRuntime` through `.product(name: "WebUIClientRuntime", package:
  "no-webui")` is classified as an island artifact, not a kernel.
- **symbol audit** (on the unstripped artifact, where the name section still exists).
  every defined symbol's module must be shared or in this product's own closure; a
  foreign module fails the build. reads `llvm-nm`, resolved from `WEBUI_LLVM_NM`, the
  active toolchain, `xcrun`, or the installed toolchains.
- **export audit** (on the artifact that ships). the surface must equal the shape its
  grant and closure require, exactly (see "the export audit" above).
- **import audit**. every `webui_*` import must be declared and covered by the
  product's grant.

two build-hygiene rules are enforced by the verb's structure: each sdk builds in its own
scratch root (`.build/wasm-island-scratch/<sdk>/plain`, `/abi`, or `/abi-worker` — the
client-ABI and `.worker` defines flip per product), because the plugin invocation holds
the package `.build` lock and building into it would deadlock; and the cross-build goes
through the swiftly shim, because the Xcode frontend cannot read the wasm sdk's prebuilt
modules and lacks `swift-autolink-extract`.

### the manifest

`.build/wasm-islands/IslandsManifest.json`, schema 1, one entry per island: `name`,
`product`, `artifact`, `bytes`, `sha256`, `gzip`, `gzipBytes`, `gzipSha256`, `exports`,
`sdk`, `stripped`. entries are sorted by name then product, paths are package-relative,
and there are no timestamps and no absolute paths — the artifact is content-addressed,
so two runs over unchanged sources produce byte-identical json. an `--all` run replaces
the manifest; a single-product run merges into it and keeps the entries it did not
rebuild.

### embedding and the two routes

no host build cross-builds anything. the `WebUIEmbedPlugin` build-tool plugin reads the
manifest and generates `WebUIIslandAssets` into the build's plugin work directory, for
every target in the package graph that depends on `WebUIServer` (the table is typed on
the unified `WebUIAsset` — one type for every served asset, defined in the shared leaf
`Sources/WebUIWire/WebUIAsset.swift` and re-exported by `WebUI` and `WebUIServer` — so
the declared dependency is the only honest gate).

```swift,illustrative="generated accessors summary — WebUIIslandAssets is generated into a host target"
WebUIIslandAssets.islands   // [Island] — name, asset, hashedPath, aliasPath, hashed, alias
WebUIIslandAssets.all       // [WebUIAsset] — both routes per island; register on the server config
WebUIIslandAssets.urls      // [String: String] — name → hashed route, for RuntimeConfig
```

`WebUIIslandAssets.all` is `islands.flatMap { [$0.hashed, $0.alias] }`: the hashed
registration (`immutable`, one year) and the alias (`no-store`) for each island. each
island answers **twice**:

| route | cache | who asks for it |
|---|---|---|
| `/__assets/webui-<name>.<sha8>.wasm` | `immutable`, one year | the engine, for a page that publishes `islandURLs` |
| `/__assets/webui-<name>.wasm` | `no-store` | a page rendered by an older build, which knows only the stable spelling |

the content-addressed path is the point: the url *is* the digest, so the browser never
revalidates it. the alias exists so an older page does not 404; `no-store` means the
staleness is bounded by the page's own lifetime.

the embed is *verified*, not trusted: every artifact's size **and** sha-256 (raw and
gzip) are re-checked against the record before any byte is emitted, so an embed cannot
hand the browser a module at a url that lies about it. a manifest that names a missing
artifact, or a digest that disagrees, fails the host build with the command that
rebuilds it.

### `RuntimeConfig.islandURLs`

`islandURLs` is `[String: String]?` — island name → the hashed path this host serves it
at. the engine fetches the hashed url when the name is in the table and falls back to
`/__assets/webui-<name>.wasm` when it is not, so a page from an older build still
resolves and a page that publishes the table never pays for a revalidation. `nil` (the
default) leaves the alias as the only path, so an older page's bytes are unchanged.

### the derived capability name

the wire is a fixed five-export contract, so the plugin cannot read `Island.name` out of
a binary — the product name is the only stable input. the derivation strips a `WebUI`
prefix and an `Island` suffix, then camelCase → kebab-case:

| product | capability |
|---|---|
| `WebUIChartIsland` | `chart` |
| `WebUICounterIsland` | `counter` |
| `WebUIValidateIsland` | `validate` |
| `WebUIWidthProbeIsland` | `width-probe` |
| `WebUICanvaWorkspaceIsland` | `canva-workspace` |
| `WebUISignatureIsland` | `signature` |
| `WebUIWorkspacesIsland` | `workspaces` |
| `WebUIEditorIsland` | `editor` |

**the two must agree**: `Island.name` and the derived capability are the same string, or
the region names a grant nobody fetches and stays `unmapped`. when the derivation is not
what you want, either rename the product or pass `--product <Product>=<name>`.

### the release gate

`WEBUI_REQUIRE_ISLANDS=1` turns a missing manifest from a quiet empty table into a build
failure naming the command that fills it. a fresh clone must still build (nothing
cross-built yet, every island url is the router's 404, the engine's documented degrade
path), which is why the empty table is the default and the gate is opt-in:

```bash
WEBUI_REQUIRE_ISLANDS=1 swift build   # release build: a host that mounts no island fails
```

## 7. what the engine does at mount time

for each `[data-webui-island]` region the page's config grants:

1. fetch the artifact once; compile-stream, instantiate with stubbed `wasi_snapshot_preview1`
   / `env` imports;
2. call `_start` (your `main` — installs the render and dispatch hooks);
3. write `{name, args, region}` (≤ 64 KB) into the module's input buffer;
4. call `webui_render_region`, read the frame, **sanitize** the returned html through
   the same fragment sanitizer the websocket patch path uses, and swap it into the
   region;
5. set `data-webui-island-state="mounted"`; on any failure `"unmapped"` and the
   server-rendered fallback stays.

**resizable regions additionally:** a `ResizeObserver` watches the region; entries skip
unmounted nodes, zero widths (hidden/collapsed), and unchanged rounded widths; changes
coalesce to one re-render per region after 120 ms, measured fresh at fire time. a
fragment patch that replaces island content re-mounts it from the cached module and
re-observes the replacement (the old node is unobserved — no leak). an interactive
region's state survives a re-render, so a resize re-paints at the new width without
losing what the user did.

**island markup is behavior-free.** the engine's behaviour dispatch never runs inside a
`[data-webui-island]` region: a `data-follow`/`data-copy`/`data-dismiss`/… attribute in
mounted island html is inert, at boot and after a patch alike. `data-island-action` is
the island's own door and is the one exception. (`Documentation/BEHAVIOUR.md`.)

## 8. cost — the per-file ceiling and what the arena walk costs

`swift package plugin budget` fails when any artifact exceeds its pinned ceiling (the
ceiling is per file; absence is reported, never failed — islands are opt-in). the
default is **400,000 bytes**; each artifact whose legitimate size exceeds it carries a
per-artifact pin in `Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift`, set to the
smallest hundred strictly above the measured value. the pins are regression tripwires,
not size targets.

measured on this tree (`wasm-island --all`, stripped, with the full `WebUIWire` DSL
linked; the barrier run at the wave-3 freeze):

| island | product | raw | gzip | ceiling |
|---|---|---|---|---|
| `width-probe` | `WebUIWidthProbeIsland` | 376,998 | 158,525 | 400,000 |
| `validate` | `WebUIValidateIsland` | 384,028 | 161,210 | 400,000 |
| `counter` | `WebUICounterIsland` | 411,088 | 170,797 | 414,300 |
| `chart` | `WebUIChartIsland` | 700,840 | 267,590 | 707,000 |
| `canva-workspace` | `WebUICanvaWorkspaceIsland` | 563,602 | 229,923 | 563,700 |
| `signature` | `WebUISignatureIsland` | 454,349 | 190,248 | 454,900 |
| `workspaces` | `WebUIWorkspacesIsland` | 669,802 | 264,410 | 674,600 |
| `editor` | `WebUIEditorIsland` | 698,819 | 271,675 | 702,700 |

**the `ViewNode` walk is the floor, not an accident.** 5.0's unified `Island.body ->
ViewNode` replaced hand-built strings, and a rendered island now links the flat arena
plus the shared attribute model. a probe that rendered *one* `Raw` node still stripped
to 322,243 bytes at that surface's landing, so the arena walk — not any one capability
— is most of a lean artifact; the 4.x string islands were ~164 KB because they never
linked the DSL at all. the 5.0 surface trades ~180 KB of artifact for markup that
cannot drift from the page's.

gzip runs 38–42% of raw and is what the host serves to a browser that accepts it.

## 9. embedded Swift — what the compiler refuses

an island compiles with the **embedded** stdlib, which is a different, smaller language
subset. these are the signatures the compiler actually emits, and each one has one fix:

| diagnostic | why | fix |
|---|---|---|
| dynamic cast | `as?`/`as!` needs runtime casting metadata embedded Swift does not ship | dispatch statically (a protocol requirement), or keep the cast host-only behind `#if hasFeature(Embedded)` |
| key path | key path literals are unavailable | write the closure: `map(\.field)` → `map { $0.field }` |
| a generic cannot be specialized through an existential | no runtime generic metadata | take the concrete type, or keep the `[any …]` overload host-only |
| `String` has no member `firstRange` | the embedded stdlib omits `firstRange(of:)` | scan `utf8` (or compare scalars) |
| `String` has no member `contains` | no `contains(_: String)` | search `utf8` for the byte sequence, or `contains(where:)` over elements |
| expected argument type `String.Element` | `contains(_:)` takes one `Character` here | pass a `Character`, or scan `utf8` for a multi-byte needle |
| unavailable in embedded Swift | `@_unavailableInEmbedded` symbols: `Codable`/`Decodable`/`Encodable`, `String(describing:)`, reflection | `@IslandPayload` for payloads, hand-written formatting for strings, `#if !hasFeature(Embedded)` around host-only conformances |
| untyped throws performs heap allocation | untyped `throws` boxes `any Error` on every throw | typed throws (`throws(MyError)`), or return a result value |

`WebUIWire` is the reference for what compiles there — it is scalar-clean by
construction (`Sources/WebUIWire/Attributes.swift` documents the two
substitutions). when a cross-build fails, the verb prints the compiler's own
errors and then one hint per matched signature, each quoting the
`file:line:col` the compiler named.

a `@RAW_staticbuff` payload from rawdog uses `RAWIslandPayload` from `WebUIWire`;
the old `WebUIIslandWireRAW` product is gone. a fixed-layout `@RAW_staticbuff` value
conforms to `RAWIslandPayload` and rides rawdog's `RAW_encode`/`RAW_decode` (its
`Codable` conformance is gated on `!hasFeature(Embedded)`, so it builds for wasm32);
a variable-length payload writes its own layout through `@IslandPayload` or the cursor
pair.

## 10. gotchas

- **capability modules are leaves; a product links only what it grants.** a product
  owns one capability module, or several when it is a multi-feature workspace product
  that declares at least that many capabilities (`owned.count <= 1 || owned.count <=
  grant.count`, §6). two capabilities wanting the same logic share the *code* through a
  shared module (declared in `webui-islands.json` or `--shared-module`), not the
  artifact. the build gate enforces the graph shape.
- **`Island.name` must equal the derived capability.** `name = "width-probe"` fetches
  `/__assets/webui-width-probe.<sha8>.wasm`. a mismatch is a silent `unmapped`, and the
  console warning names the fetch that failed, not the mismatch.
- **the island targets stay Foundation-free.** a `Foundation` import in any capability
  target breaks the wasm build; `WebUIWire` and `WebUIClientRuntime` never import it.
- **a consumer's shared module must be declared.** a capability module importing a
  consumer target needs that target in `webui-islands.json` (`{"schema": 1,
  "sharedModules": ["MyShared"]}`) or `--shared-module MyShared`; without it the leaf
  rule fails the cross-build. only targets of the declaring package qualify — the file
  and flag name the consumer's own modules, not built-ins (a built-in named again is a
  no-op).
- **width is a client fact.** never trust a width for anything but layout; the server
  render has none, and `nil` must render a legible default.
- **an interactive island's state is client-only and per region.** a reload re-seeds from
  the mount input. if a step must survive a reload or reach other viewers, it belongs on
  the websocket path.
- **re-render replaces the region's children**, so a CSS transition on them restarts.
  acceptable for width-driven re-layout; don't rely on animation continuity inside a
  resizable region.
- **`'wasm-unsafe-eval'` rides the default CSP only for a page that declares a wasm
  capability island** (a page that mounts none ships `ClientBoot.defaultCSPNoWasm`,
  without `'wasm-unsafe-eval'`). narrowing it further, per individual capability, is a
  known follow-up.
- **degrade is by design.** no artifact → fallback markup, page fully functional, logged
  once. gates report a skip, not a failure, when the artifact is absent.
- **rebuild after `--all`.** the host embeds whatever the manifest said at *its* last
  build. `plugin wasm-island --all` writes the manifest; the next `swift build` picks it
  up. a host built before the cross-build serves the alias route to nothing.

## 11. verification

| gate | asserts |
|---|---|
| `swift test --filter UnifiedIslandTests` | the `Island` contract: `Input` default, `resizes` default, `body` output, the mount markup and its escaping |
| `swift test --filter InteractiveIslandTests` | `initialState`/`reduce`, per-region state, `.islandAction`'s wire id, local dispatch, zero ws frames |
| `swift test --filter IslandCodecTests` | the cursor pair and the `@IslandPayload` layout (a known value's exact bytes, pinned independently of the macro) |
| `swift test --filter IslandEnvelopeTests` | the frame header, version refusal, all-or-nothing decode, `decodeMount`'s width rule |
| `swift test --filter IslandAssetEmbeddingTests` | manifest verification, and the empty-table degrade |
| `swift test --filter ResizeContractTests` | region markup, byte-identity of the mount view, `width == nil` server-side |
| `swift test --filter IslandPluginConsumerTests` | the plugin's consumer door: `--shared-module`, `webui-islands.json`, the product-dependency graph walk, and the frozen audit pins |
| `swift package plugin budget` | every shipped surface within its pinned ceiling (islands: default 400,000 per file, plus the per-artifact pins in §8) |
| `swift package --disable-sandbox plugin gate smoke` | the artifacts serve as `application/wasm`; the page pins its interactive count |
| `swift package --disable-sandbox plugin gate fullstack-smoke` | live websocket round-trips beside the island regions |
| `node designer/browser-smoke.mjs` | real-browser mount at measured width, resize re-render, a zero-WS interactive click, non-flagged isolation, patch re-mount |
| `plugin wasm-island --all` | the artifacts build, the graph holds the island shape, no foreign capability symbols survive, the export surface equals its declarations, and the manifest is byte-identical across runs |

the smoke page's `#island-width` / `#island-chart` / `#island-counter` regions are the
live examples; "Re-render island" exercises the patch path.
