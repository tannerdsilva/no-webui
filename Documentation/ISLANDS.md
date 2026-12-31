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
the engine's island driver `designer/assets/engine/features/islands.js`. an app bundle
(§12) hosts several islands behind one artifact: its surface is `IslandBundle` plus the
`IslandBundleBuilder` result builder.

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
	static var argsStyle: IslandArgsStyle { get }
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
re-exports `WebUIChartSpec` (`@_exported`), and `Chart` mounts `IslandView<ChartIsland>`
by default (`.chartStatic()` opts out; `.chartInteractive(false)` keeps the resizable
mount with static wiring) — `IslandView` itself is not re-exported through `WebUIChart`;
import `WebUI` when a file spells the view type.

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
- **selection.** `ChartIslandAction` is the two-part `chart-select` family: a mark
  click writes `data-island-action="chart-select~<axis>~<category>"` (axis `x` or `y`
  plus the encoded category; the one-part legacy spelling decodes as `.x`), the
  reducer toggles `ChartIslandState.selection` (a new category replaces the
  selection, the same one clears it), and the region re-paints with **zero websocket
  frames**. `ChartConfig.enablesIslandSelection` defaults `true`
  (`.chartInteractive(false)` disables it), every mark family offers a hit
  (`ChartMarkHit.axis` names the selection axis; an anonymous chart's hit reports an
  empty `markID`), the selected mark carries `chart__mark--selected`, and the
  axis-aware `chart__selection` band paints on the active axis (a horizontal row on
  a banded y axis). `ChartIsland.schemaVersion == 2` — a stale v1 frame is rejected
  and the region keeps its server-rendered fallback. `ChartConfig.markHook` travels
  in the frame and names marks (`data-testid="<hook>-<label>"`) in both the
  fallback and the mounted region. horizontal-bar banded-y labels widen the left
  gutter dynamically (measured widest label, capped at 42% of the width).
- **the mount.** `Chart` renders `IslandView<ChartIsland>` by default — the
  declaration is the view's `input`, no payload plumbing. `.chartStatic()` renders
  only the inline-SVG figure (no island region, no frame); `.chartInteractive(_:)`
  and `.chartMarkHook(_:)` tune the mount.

### the vended chart artifact and the host seams (16.0.0)

the `chart` capability no longer needs a consumer-run wasm cross-build:

- **checked-in artifact.** `designer/assets/islands/webui-chart.wasm.gz` (the
  deterministic gzip of the stripped artifact) + `designer/assets/islands/manifest.json`
  (schema 1: name, product, `schemaVersion: 2`, raw/gzip sizes + sha256, sdk) are the
  source of truth in `no-webui`. `plugin wasm-island --product WebUIChartIsland` (or
  `--all`) rewrites both when run inside `no-webui`; `IslandAnatomyPinsTests` and
  `plugin budget` fail on any drift.
- **`FrameworkIslands`.** `WebUIBuildPlugin` → `WebUITool assets --framework-islands-dir`
  gunzips + verifies the manifest and emits `FrameworkIslands+Generated.swift` into
  `WebUI` (zero wasm SDK at host build time). the public surface:
  `FrameworkIslandAsset` (`name`, `sha8`, `hashedPath` = `/__assets/webui-<name>.<sha8>.wasm`,
  `aliasPath` = `/__assets/webui-<name>.wasm`, lazy `bytes`/`gzip`/`brotli` decoded
  once through a `Mutex`) and `FrameworkIslands` (`chart`, `all`, `urls`).
- **auto-fold.** `WebUIDocument.folding(_:into:)` resolves an island's url through
  `FrameworkIslands.urls` (the content-addressed hashed path) before the descriptor's
  alias url, so every chart page links the immutable route with no call-site edits.
- **auto-serve.** `WebUIServerConfig.includeFrameworkIslands` (default `true`) adds
  the hashed (immutable, gzip/brotli negotiated, strong ETag, cached per
  representation) and alias (`no-store`) routes after `devIslandDirectory` and the
  host's `assets` — precedence `devIslandDirectory > hostAssets > frameworkIslands` —
  and appends the hashed route to the offline shell precache manifest. `false` builds
  the table without those rows (404 unless a host asset supplies them).
- **typed CSP wasm grant.** `CSPSource.wasmUnsafeEval` (`'wasm-unsafe-eval'`) and
  `ContentSecurityPolicy.render(nonce:wasm:)`: the typed `HTMLDocument` path
  (`typedContentSecurityPolicy` / `WebUIDocument`) passes `wasm:` automatically when
  a client runtime is present and the rendered body declares wasm (an island mount
  or a `data-webui-client` shard), so an island page's typed policy needs no manual
  source. a string policy is unchanged — add `'wasm-unsafe-eval'` to `script-src`
  yourself.
- **0-inline host styles without losing islands.** `DocumentManifest.withoutStyles()`
  drops the style half of a harvested manifest (styles, compiled sheet, tokens) while
  keeping islands/features/flags; `WebUIDocument.themeStylesheet(_:includesAppStyles: true)`
  omits the harvested inline styles (0 B inline) and still folds the island manifest,
  capability grant, `.islands` client shard and wasm CSP; `.inlineHarvestedStyles(false)`
  suppresses inline harvest unconditionally. `HostedDocument` / `WebUIDocument(hosted:)`
  warn through `Logger` when a hosted body carries `data-webui-island` alongside an
  empty `DocumentManifest()` — pass the harvested manifest instead.
- **navigate capability guard.** the server records a session's boot envelope
  (`DocumentHeadEnvelope`: capabilities, client shard, wasm CSP grant) on the initial
  HTML render; a websocket `navigate` to a page needing a capability, the `.islands`
  shard or `'wasm-unsafe-eval'` the booted page does not hold answers
  `.redirect(url:, replace: false)` (a full page load) instead of a region morph.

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

the export audit covers three legal shapes:

- an **island artifact** (its dependency closure links `WebUIClientRuntime`) exports the
  five-export wire when its grant is empty, or wire ∪ `abiSurface(for:)` when the grant
  is non-empty;
- a **bundle artifact** (a `*Bundle` product) exports wire ∪ `abiSurface(union grant)` ∪
  `{webui_bundle_info}` exactly (the wire set when the union grant is empty), and may
  not add a per-app `@_expose` (§12.3);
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
  [--bundle | --no-bundles] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]...
  [--unicode-free <Product>]... [--no-unicode-free]
```

```bash
swift package --disable-sandbox plugin wasm-island --all
# narrow to one product while developing:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland
# override the manifest name when the derivation is not what you want:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland=hello
# declare a consumer shared module for this invocation (repeatable):
swift package --disable-sandbox plugin wasm-island --all --shared-module MyShared
# bundles only, or islands only (§12.3):
swift package --disable-sandbox plugin wasm-island --bundle
swift package --disable-sandbox plugin wasm-island --no-bundles
# opt one product into the unicode-free contract for this run (§6, unicode-free opt-in):
swift package --disable-sandbox plugin wasm-island --product WebUIWidthProbeIsland --unicode-free
```

`--all` is the default: every executable target whose name ends in `Island` or `Bundle`
is discovered and built in sorted order, into one `.build/wasm-islands/IslandsManifest.json`.
a `*Bundle` executable target is an app bundle (§12) and is built with `-DWEBUI_BUNDLE`;
`--bundle` / `--no-bundles` filter the run to one kind, and `--product <Product>` accepts
an island or a bundle. `--product <Product>=<name>` sets the effective manifest name for
that product (see "the derived capability name" below). `--no-strip` keeps the name table and DWARF for readable devtools stack traces (custom
sections are stripped by default). `--sdk` overrides sdk detection; otherwise the highest
`*_wasm-embedded` id in `swift sdk list` wins. `--output` names a single artifact (refused with several
products). `--shared-module <Module>` adds to the shared layer for this run; the
committed form is `<packageRoot>/webui-islands.json` (§3).

before it spends a cross-build the verb audits the dependency graph **and**, for a
non-bundle product, the per-island name agreement (`Island.name` against the effective
manifest name — see "the derived capability name"); after it audits symbols, imports and
exports. every violation fails the build that produced it:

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
    multi-feature workspace product may own several — a workspace product links
    only what it grants.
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
- **lean-symbol audit** (on the unstripped artifact, beside the symbol audit). the rule
  table lives in `Sources/WebUIBuild/LeanSymbolAudit.swift`
  (`LeanSymbolAuditReport.rules`) and has **26 rows**: 25 host-only mangled-type prefixes
  (`DiffExclusion`, `StyleCompiler`, `ProseGuard`, `DocumentAttributes`, the `WS*` codecs,
  `Keymap`, `CSSRule`/`CSSRuleBuilder`, `StyleDecl`/`CSSProperty`,
  `DocumentManifest`/`IslandDescriptor`, the C2-C html-string helpers `parseOpeningTag`/
  `parseAttributeString`/`serializeAttr`/`mergedAttributeText`/
  `trimmingHTMLWhitespace`/`writeMergedAttributes`, and the C6-B table-gap rows
  `CascadeLayer` and `ClassNameAudit`), each applied to every island and
  bundle artifact, plus one **conditional** row, `unicode-table` (scope
  `.unicodeFree`), applied only to a product that opted into the unicode-free contract —
  see "the unicode-free opt-in" below. an enforced hit prints `lean-symbol violation:
  <symbol> (module <module>) in <product>` — or `(rule unicode-table)` for the
  conditional row — and fails the build; the summary line ends with the rule count and
  whether the conditional row ran (`(26 rules: 25 host-only + 1 unicode-free
  skipped|enforced)`). deferred rows print pending and name the child that clears them;
  the deferred tier is empty. the mangled lengths are part of the token — `CascadeLayer`
  is 12 characters and `ClassNameAudit` is 14 (`$e9WebUIWire12CascadeLayer`,
  `$e9WebUIWire14ClassNameAudit`); a wrong length matches nothing. the match is the
  mangled token as a **substring** plus the same-module `AA<len><name>` abbreviation,
  never a bare keyword (`appendStyleDeclaration` contains `StyleDecl` and must not trip;
  a merged or specialized symbol spelling the type mid-name must). `ProseGuard`'s row is
  the tripwire for exactly that: the type is compile-time protected by its
  `#if !hasFeature(Embedded)` fence, so the only way it reaches an artifact is a merged
  name (C1-B found `WebUIWire.ProseGuard.Finding` emitted that way); `minifyCSS` is
  compile-time protected the same way and is not a table row (a free function with no
  nominal type to match), and `JSONValue`/`JSONParser` are capability-owned (validate
  keeps them). the island plugin mirrors the 25 host-only rows and the unicode-table
  oracle and fails a symbol the invoked `WebUITool` skipped (the mirror is pinned
  byte-for-byte by `IslandUnicodeOptInTests`).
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

### the unicode-free opt-in

a product can opt into the **unicode-free contract**: it compiles with
`-Xswiftc -DWEBUI_UNICODE_FREE` and its artifact must link zero unicode-data-table
symbols. the opt-in is build config only — there is no declaration to add to an island
(the authoring surface does not change). two doors, both package-level:

- **`webui-islands.json`** (package root, §3): `"unicodeFree": ["<Product>", …]` — an
  array of product names that opt in (schema 1 additive). an absent key opts none in; a
  wrong shape (not an array of non-empty strings) or a name that is not an island or
  bundle product fails the verb with an error naming the key and the entry.
- **verb flags**: `--unicode-free <Product>` (repeatable) opts a named product in for
  this run; a bare `--unicode-free` (no value, or followed by another flag) opts in the
  products the invocation selects (`--product` selections, or every discovered product
  on `--all`); `--no-unicode-free` ignores the `webui-islands.json` entries for this
  run. precedence: effective = `(json entries unless --no-unicode-free) ∪ every
  --unicode-free flag/selection`; an explicit flag still opts its product in beside
  `--no-unicode-free`.

an opted-in product builds in its own scratch shape (`plain-unicode-free`,
`abi-unicode-free`, `abi-worker-unicode-free`, `bundle-unicode-free`) because a `-D`
define that flips per product would invalidate every other product's incremental state.
the `swiftUnicodeDataTables` linked-library setting stays on `WebUIWire`: the linker
extracts only the archive members the closure references, so the setting is inert when
nothing reachable names a table. no source keys on `WEBUI_UNICODE_FREE` today — it is a
hook for future `#if` fences.

before stripping, the verb audits the artifact's unstripped name section
(`llvm-nm --defined-only`) against the unicode-table symbol families — `IslandUnicodeAudit`
in `Sources/WebUIBuild` is the pure oracle. the lean-symbol audit's conditional
`unicode-table` rule (the 26th and last row of the 26-row table — 25 host-only rows + this
one — §6, "building — `wasm-island`") carries its two lists verbatim
(`IslandUnicodeAudit.forbiddenPrefixes` + `forbiddenSubstrings`) and is applied only for
an opted-in product (`WebUITool wasm --lean-audit --unicode-free`); the plugin mirrors the
same two arrays as a fail-closed cross-check, pinned byte-for-byte in sync by
`IslandUnicodeOptInTests`. **zero** matching symbols are allowed:

- prefixes: `_swift_stdlib_` (the normalization, scalar-props, grapheme and emoji table
  accessors — e.g. `_swift_stdlib_getNormData`,
  `_swift_stdlib_getScalarBitArrayIdx`, `_swift_stdlib_nfd_decompositions`) and
  `$es32_swift_stdlib_` (the stdlib hashing parameters compiled beside them);
- substrings: `stringCompareSlow`, `normalizedHash`, `hasNormalizationBoundary` (the
  normalization-aware String compare/hash path).

any match fails the build through the lean-symbol audit:
`lean-symbol violation: <symbol> (rule unicode-table) in <Product>` (one per symbol), the
summary line, `lean-symbol audit FAILED — '<Product>' carries host-only or unicode-table
symbols`, up to eight offending symbol names (`  unicode-table: <symbol>`) and the remedy
line (make the graph byte-clean per §9). the rule is symbol-based, not block-sha: a
partial-table artifact (only `String ==` / hash, or only `String.count`) references one
table family and the full four-family data-block digest does not match it. fail-closed:
an opted-in product whose `llvm-nm` is missing or whose name listing is empty fails naming
the product (`lean-symbol audit FAILED for <Product>: no llvm-nm …` / `…: llvm-nm reported
no symbols`) instead of taking the audit's SKIPPED path — SKIPPED is reserved for a product
that did not opt in. a `WebUITool` built before `--unicode-free` existed would ignore the
flag, so the plugin's pinned mirror also fails a symbol the tool skipped
(`… (the audit tool skipped the unicode-table rule)`).

**the current state:** no shipped product is eligible yet — all eight islands and
`WebUISmokeBundle` still link the tables because the island-reachable closure references
String comparison/hashing/`Dictionary<String, _>` (the envelope JSON and the wire
attribute/style tables), `switch` on String, `Character`/scalar properties, or
`String.count`. making a product eligible is wire-leaf work (byte-keyed tables, the ascii
envelope scanner, §9), not a flag.

### the manifest

`.build/wasm-islands/IslandsManifest.json`, schema 2, one entry per island plus one per
bundle (schema 1 — islands only — is still read so a checkout that has not re-run
`plugin wasm-island --all` builds):

```json
{
  "schema": 2,
  "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
  "islands": [
    {
      "name": "chart",
      "product": "WebUIChartIsland",
      "artifact": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm",
      "bytes": 649212,
      "sha256": "<64 lowercase hex>",
      "gzip": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm.gz",
      "gzipBytes": 247991,
      "gzipSha256": "<64 lowercase hex>",
      "exports": ["_start", "memory", "webui_dispatch_event", "webui_frame_len",
                  "webui_frame_ptr", "webui_input_ptr", "webui_render_region"],
      "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
      "stripped": true
    }
  ],
  "bundles": [
    {
      "name": "smoke",
      "product": "WebUISmokeBundle",
      "artifact": ".build/out/Products/Release-webassembly-wasm32/WebUISmokeBundle.wasm",
      "bytes": 474041,
      "sha256": "<64 lowercase hex>",
      "gzip": ".build/out/Products/Release-webassembly-wasm32/WebUISmokeBundle.wasm.gz",
      "gzipBytes": 195254,
      "gzipSha256": "<64 lowercase hex>",
      "exports": ["_start", "memory", "webui_alloc", "webui_alloc_table", "webui_boot",
                  "webui_bundle_info", "webui_dispatch_event", "webui_event",
                  "webui_frame", "webui_frame_len", "webui_frame_ptr", "webui_free",
                  "webui_input_ptr", "webui_pump", "webui_render_region"],
      "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
      "stripped": true,
      "members": ["counter", "smoke-dom-action", "validate", "width-probe"]
    }
  ]
}
```

(the byte counts are this tree's measurement at the schema-2 cut; the writer records
whatever the artifact is — the digests are abbreviated here.) `islands` and `bundles` are each sorted by `name` then
`product`, paths are package-relative, and there are no timestamps and no absolute
paths — the artifact is content-addressed, so two runs over unchanged sources produce
byte-identical json. an `--all` run replaces both arrays; a single-product run merges
into its own kind and keeps the entries it did not rebuild. `bundles` is always
written (`[]` when the package has no `*Bundle` target). one name owns one route across
`islands` ∪ every bundle's `members`, and a standalone entry whose name a bundle member
owns is omitted by the writer (§12.3 — the shadow rule). `IslandsManifest.Bundle`
(12 fields: `name`, `product`, `artifact`, `bytes`, `sha256`, `gzip`, `gzipBytes`,
`gzipSha256`, `exports`, `sdk`, `stripped`, `members`) and `IslandsManifest.bundles` are
the public reader surface.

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

**the two must agree, and the plugin checks it early.** for a non-bundle product the
*effective manifest name* — the `--product <Product>=<name>` override when given, else
the derived capability name — must equal an `Island.name` declared in the product's
dependency closure; a mismatch is the same failure as a wrong capability: the region
names a grant nobody fetches and stays `unmapped`. the check runs **before** the
cross-build (the conformer scan is source-only) and fails the product with a message
naming the product, the effective manifest name and whether it came from the derivation
or the `--product` override, the declared `Island.name` literal(s) with `type (path:line)`,
and the remedy: rename the product, rename the island's `static let name`, or pass
`--product <Product>=<declared name>`. the closure may declare several conformers (the
counter/validate/width-probe products share `WebUIIslandFixtures`), so the rule is "some
`Island`/`InteractiveIsland` conformer in the closure declares the effective name".

the declared name is read from a `static let name = "…"` literal, or — for the
`IslandHandle` single-declaration shape the four interactive islands use — from
`static var name: String { X.handle.name }` through `static let handle =
IslandHandle(name: islandName, …)` to `static let islandName = "…"` (e.g. `CanvaWorkspace`
→ `"canva-workspace"`). any other computed or missing `name` is refused the same way
(naming `type (path:line)`) rather than guessed. an override must agree too:
`--product WebUIAlphaIsland=beta` passes only when the island declares `beta`, and an
override matching no declared name fails like a mismatch (the agreement is about the
effective manifest name, not the derivation).

a **bundle** product (`*Bundle`, §12) has **no** agreement rule: its members are each
member's own `static let name` literal (`WebUISmokeBundle` → `counter`,
`smoke-dom-action`, `validate`, `width-probe`) and the bundle's manifest name is the
product-derived route name (`smoke`), which matches no member name.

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
ceiling is per file; absence is reported, never failed — islands are opt-in). the flat
400,000 ceiling this section used to describe could not express "the floor got leaner,
the capability got bigger" — it judged the chart engine and the width probe by the same
number — so the model is now **floor + allowance** (§12.7 is the bundle-facing
reference; `Sources/WebUIBuild/IslandBudgetModel.swift` is the arithmetic):

- the **floor** is the smallest shipped island — `WebUIWidthProbeIsland` at 310,652 B
  stripped at the WA-HR2-fix rebuild — and the floor *is* the definition: its ceiling is
  `headroomPin(310,652)` = **313,800** (the smallest hundred at or above
  max(measured + 100, ceil(1% of measured))), so the width probe's computed ceiling
  equals the floor.
- each non-shared capability module carries a pinned **allowance**: its measured delta
  over the floor, pinned with the same headroom rule (`WebUIChartSpec` 342,100,
  `WebUIWorkspaces` 307,200, `WebUICanvaWorkspace` 205,400, `WebUISignaturePad` 84,000,
  `WebUICounterIsland` 44,400, `WebUIValidateIsland` 43,000, `WebUIEditorIsland` 36,300,
  plus zero rows for `WebUIIslandFixtures`, `WebUISmokeFeatures` and the product
  modules so the table is fail-closed).
- an artifact's **computed ceiling** is `floor ceiling + Σ allowances` of the deduped
  closure modules (plus any `webui-islands.json` `allowances` rows for modules the
  built-in table does not name, §12.7); a bundle's closure drops every product module
  and sums its member capability modules once. an unlisted closure module with no
  override is an `UNPINNED` breach naming the module.
- the per-artifact **overrides** (`islandCeilings`, including `WebUISmokeBundle.wasm`)
  are `headroomPin` of each measured artifact (WA-25, WA-HR3 L1): chart 655,800 ·
  counter 358,200 · canva 519,100 · workspaces 620,900 · editor 657,200 · signature
  397,800 · smoke bundle 478,800. each island override sits at or below its computed
  floor + allowance ceiling (which rounds each allowance up independently): chart,
  canva, workspaces and editor sit one hundred below (655,800 vs 655,900; 519,100 vs
  519,200; 620,900 vs 621,000; 657,200 vs 657,300) and counter and signature sit
  exactly at theirs (358,200; 397,800). an
  override wins over the computed ceiling. the pins are regression tripwires, not size
  targets.
- every **Bundle** artifact is also capped by the **single-bundle ceiling** 1,346,331 B
  (the Wave C ratified ceiling; round bound 1,350,000) — the tighter of its per-artifact
  pin and that cap applies (§12.7).

**the `ViewNode` walk is the floor, not an accident.** 5.0's unified `Island.body ->
ViewNode` replaced hand-built strings, and a rendered island now links the flat arena
plus the shared attribute model. a probe that rendered *one* `Raw` node still stripped
to 322,243 bytes at that surface's landing, so the arena walk — not any one capability
— is most of a lean artifact; the 4.x string islands were ~164 KB because they never
linked the DSL at all. the 5.0 surface trades ~180 KB of artifact for markup that
cannot drift from the page's.

a capability's bytes are what is left after the floor: a bundle of N capabilities pays
the floor once plus each capability's own code and specializations, which is the whole
saving (one fetch, one instance, one linear memory) over N artifacts. gzip runs 38–42%
of raw and is what the host serves to a browser that accepts it.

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

### the embedded-visible surface — what narrows

the compiler diagnostics above are the language; a second subset is the **library**
surface. `WebUIWire`'s public API is narrowed in the embedded build so an island
artifact does not carry host build tooling or the host style enum (the lean-symbol
gate fails an artifact that names a host-only type). an island compiles unchanged
because none of the eight shipped islands uses a dropped member.

| API | host build | embedded build (`#if hasFeature(Embedded)`) |
|---|---|---|
| `StyleDecl` | `public enum StyleDecl` — 106 cases and 109 public factories | `public struct EmbeddedStyleDecl` behind `typealias StyleDecl`: a `property:value;` byte pair with **32** public factories — `background`, `color`, `fontSize`, `fontWeight`, `fontFamily`, `gap(_: Space)`, `gap(_: CSSLength)`, `padding(_: Space)`, `padding(vertical:horizontal:)`, `marginInlineEnd`, `marginInlineStart`, `width`, `height`, `minWidth`, `minHeight`, `display`, `flex`, `flexDirection`, `flexWrap`, `alignItems`, `justifyContent`, `overflow`, `position`, `border`, `borderTop`, `borderBottom`, `cornerRadius`, `cursor`, `touchAction`, `outline`, `raw(.custom(…))`, `rawIfValid` — plus `names`/`namesSameProperty`/`writeHash`/`writeCSS` (the file's 142 `public static func` declarations are 109 on the host enum plus `GridTemplate.adaptive`, and 32 embedded) |
| `CSSProperty` | `public enum CSSProperty` (60 cases) | `public struct EmbeddedCSSProperty` behind `typealias CSSProperty`: `rawValue: String` and `static func custom(_:)` only |
| `ElementAttribute.style` | `.style(CSSProperty, String)` — the inline single-declaration case | absent (a compile error in the wasm cross-build) |
| `View.style(_:CSSLength)`, `.dynamicStyle(_:_:)`, `ViewNode.dynamicStyle` | present | absent |
| `minifyCSS(_:)` | host build tooling (`WebUITool`, `WebUIBuild`, the asset emitter) | absent |
| `DocumentManifest`, `IslandDescriptor`, the harvesting overloads (`render(into:harvesting:)`, `render(into:seedScope:harvesting:)`, `renderChunk(harvesting:)`) | present | absent — the embedded walk takes **no manifest at all** (the non-harvesting `render(into:)` / `renderChunk` doors) |
| `HTMLBuffer.beginRegion` / `endRegion(_:from:)` / `renderDigest` | records region hashes for a differ | signatures kept; records **no regions**: `endRegion` keeps only the mark precondition (`precondition(mark >= 0 && mark <= storage.count)`), and `renderDigest` is `RenderDigest(regions: [:])` |
| `CSSRule`/`CSSRuleBuilder`, `StyleCompiler`, `CSSColor`, `HexColor`, `GridTrack`'s `rem`/`em`/`length`/`repeated`, `Transition`/`FilterValue`/`CSSImage`, the `RawCSSValue` string literal, the `WS*` codecs, `ProseGuard`, `DiffExclusion` | present | host-gated (compile error in an island that names one) |
| `Keymap` / `KeyBinding` / `KeyChord` / `Mod` / `KeymapPlatform` | present | **embedded-clean** (the leaf is Foundation-free and compiles into an island build), but the lean-symbol audit's enforced `$e9WebUIWire6Keymap` row fails an island artifact that links it, so an island may not name one |

the consequence for an island author: a style factory outside the 32 compiles in a
host build of the island target but fails the wasm32 cross-build. the fix is to use
one of the 32, or `StyleDecl.raw(.custom(…))` / `rawIfValid` (whose value the island
already ships) — never to add a declaration to author an island. a typed style
catalog built from `Style([...])` therefore stays inside the embedded vocabulary.
the island's inline-style spelling is the audited `ElementAttribute` door
`.custom(name: "style", value: "…")` (the `.custom(name:value:)` row in `API.md`) —
the typed `ElementAttribute.style(CSSProperty, String)` case above is host-only — and
its typed door is `ElementAttribute.inlineStyle(_ property: CSSProperty, _ length: CSSLength)`
for one declaration, or `inlineStyle(_ pairs: [(CSSProperty, CSSLength)])` for several
in one space-separated `style` attribute; both route through `.custom` and are the
embedded-visible twin of the host-only `.style` case. the typed spacing alternatives
are `padding(_: Space)`, `padding(vertical:horizontal:)`, `gap(_:)`,
`marginInlineStart`/`marginInlineEnd` and `StyleDecl.raw(.custom(…))`; the
embedded-visible subset table above is the complete list of what an island may name.

### the unicode-free opt-in

the embedded stdlib's normalization-aware String machinery is the one library
dependency an island cannot drop with a language fence: `String ==`/`hashValue`,
`switch` on a String, `Dictionary<String, _>`, `Character`/scalar properties and
`String.count` each pull one of the four unicode-data-table families (74,628 B of
`.rodata` in a grant-less island). a closure that avoids all of them can opt into
the contract (§6): the verb defines `WEBUI_UNICODE_FREE` and fails the build on a
remaining table symbol (`_swift_stdlib_*`, `$es32_swift_stdlib_*`,
`stringCompareSlow`, `normalizedHash`, `hasNormalizationBoundary`). no shipped
product is eligible today (§6). allowed and table-free: String literals,
`String.utf8` iteration, `utf8.count` and byte spans.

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
| `swift test --filter IslandBundleTests` | the bundle contract/runtime: builder members, `capabilities` union/override, `BundleRegistry` name/region/channel tables, `infoJSON` bytes, envelope routing, the `run(Island)` / `run(Bundle)` overloads, the guarded `webui_bundle_info` export |
| `swift test --filter ClientFeatureTests` | `ClientFeature`/`FeatureEvent`/`FeatureOutcome`, channel routing before the island walk, the 11 v1 `dom_apply` opcodes through `HostSink.applyDOMOps`, feature frame hooks, and `renderHost` |
| `swift test --filter "IslandBundleManifestTests\|IslandBundlePluginPinsTests"` | manifest schema 1+2, one name → one route across `islands ∪ members`, the bundle key set, the plugin's bundle door (discovery, defines, r2′, symbol/export/import/name audits, shadow filter) |
| `swift test --filter "IslandBudgetModelTests\|IslandBudgetPluginPinsTests"` | the floor + allowance + override arithmetic and the plugin/model table parity, bundle closure dedupe, `UNPINNED` breaches |
| `swift package plugin budget` | every shipped surface within its pinned ceiling (islands: floor 313,800 + deduped module allowances, or an `islandCeilings` override; bundles from manifest `bundles[]` — §12.7) |
| `swift package --disable-sandbox plugin gate smoke` | the artifacts serve as `application/wasm` (the smoke bundle at its alias and manifest hashed route, the three bundle-backed regions resolved through the bundle url), the page pins its interactive count |
| `swift package --disable-sandbox plugin gate fullstack-smoke` | live websocket round-trips beside the island regions |
| `node designer/browser-smoke.mjs` | real-browser mount at measured width, resize re-render, a zero-WS interactive click, non-flagged isolation, patch re-mount |
| `node designer/bundle-probe.mjs` | the dual-engine bundle gate: one fetch/one instance, memory ceiling, N regions, local dispatch, missing-capability unmapped, trap recovery/quarantine, per-island chart preserved (§12.8) |
| `plugin wasm-island --all` | the artifacts build (islands + bundles), the graph holds the island/bundle shape, no foreign capability symbols survive, the export surface equals its declarations, schema-2 manifest with the shadow rule, and the manifest is byte-identical across runs |

the smoke page's `#island-width` / `#island-chart` / `#island-counter` regions are the
live examples; "Re-render island" exercises the patch path.

## 12. app bundles — one artifact for many capabilities

an island artifact carries one capability. an **app bundle** carries several behind the
same five wire exports: one executable product, one `.wasm`, one fetch, one
instantiation, one linear memory, one runtime floor, N capability members. per-island
mode (§§1–11) is unchanged and stays valid — a single-capability product ships exactly
what it shipped before — and the two modes coexist in one package (this repo's eight
islands stay per-island as the regression surface beside one smoke bundle).

the bundle keeps five contracts in order: authoring is one type in one file; the page
mount (`IslandView(Type.self, input:)`) is unchanged; host wiring
(`WebUIIslandAssets.all` + `.urls`) is unchanged; the wire is unchanged except one
additive introspection export (`webui_bundle_info`); and the graph/symbol/export/import
audits stay as strict as the per-island ones.

### 12.1 authoring — `IslandBundle`, the builder and `@main`

`IslandBundle` lives in `Sources/WebUIClientRuntime/IslandBundle.swift` (`WebUI` does
not re-export `WebUIClientRuntime`; a bundle product imports it directly). the whole
client side is one `@main` type listing the island *types*:

```swift,illustrative="bundle product imports the runtime and capability modules; not host library-compilable"
// Sources/SpecAppBundle/SpecAppBundle.swift — the whole client side
import WebUIClientRuntime
import SpecCapabilities

@main
struct SpecAppBundle: IslandBundle {
	static var islands: IslandList {
		BeamCurveIsland.self
		LoadStepIsland.self
		ChartIsland.self
	}
}
```

| type | shape |
|---|---|
| `IslandBundle` | `@IslandBundleBuilder static var islands: IslandList { get }`, `static var capabilities: ClientCapabilities { get }`. extension defaults: `capabilities` is the union of every member's grant; `static func main()` is `IslandEntry.run(Self.self)` |
| `IslandList` | `members: [IslandMember]`, `static let empty`; the builder is its only constructor |
| `IslandMember` | public metadata `name`, `resizes`, `isInteractive`, `grant`, `channels: [FeatureChannel]`, `isFeature: Bool`; the render/dispatch/handleEvent/renderHost closures are `package` |
| `IslandBundleBuilder` | `@resultBuilder`: `buildExpression<I: Island>(_) where I.Input == String`, `buildExpression<I: Island, P: IslandPayloadEncodable & IslandPayloadDecodable>(_) where I.Input == P`, `buildExpression<I: InteractiveIsland>(_) where I.Input == String`, `buildExpression<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(_) where I.Input == P`, `buildExpression<F: ClientFeature>(_)`, `buildBlock(_: IslandList...)`, `buildOptional`, `buildEither(first:)`, `buildEither(second:)`, `buildLimitedAvailability`. each island door has a string arm (`Input == String`, the `{input, width}` mount envelope) and a typed arm (the versioned `WUI1` frame is the whole input); `String` satisfies the payload bound, so the more constrained `== String` arm wins for a string island, and a typed island only matches the typed arm |
| `BundleRegistry` | `install(_:)`, `member(named:)`, `register(region:member:)` / `member(forRegion:)`, `register(channel: String, member:)` / `member(forChannel: String)` (string seam), `register(channel: FeatureChannel, member:)` / `member(forChannel: FeatureChannel)` (typed feature table), `register(channel: Int32, member:)` / `member(forChannel: Int32)` (the `Int32` seam beside it), `infoJSON` |
| `IslandEntry.run<B: IslandBundle>(_:)` | installs every member as the artifact's capability table (and, when the union grant is non-empty, installs the client ABI once with event/frame hooks walking the registry) |

notes:

- **`@main` needs no `main.swift`.** the protocol extension provides `static func
  main()`, so `@main struct SpecAppBundle: IslandBundle { … }` is the whole product
  entry (the `ParsableCommand` shape). `Island`, `InteractiveIsland` and `IslandBundle`
  are disjoint protocols, so `IslandEntry.run(MyIsland.self)` and
  `IslandEntry.run(MyBundle.self)` stay unambiguous; on a host build `main()` is a
  no-op, as the single-island `run` overloads are.
- **the builder arms are the string doors and the typed doors**: a string island
  (`Input == String`) renders `body(input, width:)` from the engine's `{input, width}`
  mount envelope; a typed island (`Input: IslandPayloadEncodable & IslandPayloadDecodable`,
  `@IslandPayload`) decodes the mount args' versioned `WUI1` frame with
  `IslandEnvelope.decodeMount` — the frame is the whole input, as in §5 — and renders
  `body(payload, width: I.resizes ? mount.width : nil)`; a frame that does not decode
  renders the empty html (the engine keeps the server-rendered fallback). an interactive
  island (either door) gets its own `InteractiveRegionTable` and answers render,
  dispatch, binary host-event and frame doors from it, with the typed member reading its
  region id from the same mount args. `WorkerCompute` / the sync-room join are not wired
  for bundle members — render/dispatch plus the ABI event/frame hooks only (a reported
  gap).
- **`Island.argsStyle`** picks the mount door (below): `.envelope` by default, or
  `.wholeArgs` for an island whose `data-webui-args` object is the payload itself.
- **a feature's channels are typed and defaulted.** `ClientFeature.channels` is
  `[FeatureChannel]` (default `[]`); the builder binds a `.domOps` feature that
  declares no channels to `FeatureChannel.domAction` (16), the channel the engine
  delivers every `data-island-action` dispatch on. a feature with an explicit
  `channels` list gets exactly those. `FeatureChannel` is a `RawRepresentable`
  `Int32` vocabulary in `WebUIWire`: `.domAction` is 16 (the first value past the
  engine's `EventChannel` 1…15) and `.custom(_:)` is the escape hatch.
- **the name audit is a build-time rule** and its member set is the bundle's declared
  islands list: the `Type.self` expressions in the `IslandBundle` conformer's
  `static var islands: IslandList { … }` body (read from the product target's source)
  are the members. each declared type must resolve to exactly one
  `Island`/`InteractiveIsland`/`ClientFeature` conformer in the bundle's dependency
  closure (dependency-target modules resolve too, so a framework-declared island like
  `WebUIChartSpec`'s `ChartIsland` works) and carry a top-level
  `static let name = "…"` **literal** — or the `IslandHandle` indirection
  (`static var name: String { X.handle.name }`) the interactive islands use. a computed
  name, a non-literal expression or a missing/unreadable name is refused naming
  type/file:line; a declared type that is not a conformer is refused naming it;
  duplicate names fail naming both declarations. a closure conformer the islands list
  omits is **not** a member (no over-report) — the manifest `members` are the declared
  list (sorted), and the runtime `webui_bundle_info` is emitted from the same builder
  list so it equals them. a bundle whose `islands` body is not a flat list of `Type.self`
  expressions (an `if`, a helper call, no `islands` property) falls back to the closure
  scan — every conformer in the closure is then a member — and the audit prints that it
  did.
- at runtime a duplicate member name keeps the first declaration (the registry refuses
  to let a later one hijack a route) and an empty name is never registered; `install`
  clears the region and channel tables first.

#### `Island.argsStyle` — the door lives on the type

a single-island product picks the mount door with `IslandEntry.run` (`{input, width}`
envelope) or `IslandEntry.runArgs` (the whole args object is the payload). a bundle
member has no per-product `main`, so the choice moves onto the type:

```swift,illustrative="type-signature excerpt — IslandArgsStyle and the Island requirement"
public enum IslandArgsStyle: Sendable {
	case envelope   // the engine's {input, width, region} mount envelope (default)
	case wholeArgs  // the args object itself is the payload (the runArgs door)
}

public protocol Island: Sendable {
	// …
	static var argsStyle: IslandArgsStyle { get }
}
```

- `.envelope` (the default) — `body` receives the envelope's `input` string and, when
  `resizes`, the envelope's width; the same door `IslandEntry.run` installs.
- `.wholeArgs` — the args object is handed to `body` verbatim and the measured width
  is read out of the same object; the same door `IslandEntry.runArgs` installs.
  `ValidateIsland` declares `static let argsStyle: IslandArgsStyle = .wholeArgs` for its
  `{value, rules}` payload — a bundle linking it renders the structured payload instead
  of the `{input}` envelope. nothing changes for a single-island product.

### 12.2 the wire — multiplexing on the existing envelope

the engine already sends `{name, args, region}` to `webui_render_region` and
`{region, action, value}` to `webui_dispatch_event`, so the bundle multiplexes on data
the wire already carries — no protocol change, one additive export:

| export | single-island behavior (unchanged) | bundle behavior |
|---|---|---|
| `webui_render_region(ptr, len)` | `IslandEntry.render(argsJSON)` | under `WEBUI_BUNDLE` the raw envelope reaches `BundleRegistry.render(envelope:)` → `member(named:)` → the member's `render(argsJSON)` (the interactive region spliced as before); an unknown name answers `0` (the engine leaves the region server-rendered = `unmapped`) |
| `webui_dispatch_event(ptr, len)` | `IslandEntry.dispatch(region, action, value)` | `BundleRegistry.dispatch(region:action:value:)` — `region → member` filled by the last render of that region (region ids are the region element's DOM id — its `id` when it carries one, else the engine mints `rN` and stamps it on the element, so the key is page-unique); an unknown region, or a member with no dispatch, answers `0` |
| `webui_input_ptr` / `webui_frame_ptr` / `webui_frame_len` | unchanged | unchanged — one shared 64 KB input buffer and one 256 KB frame buffer for the whole bundle (the frame is written and consumed synchronously per call) |
| `webui_bundle_info() -> Int` *(new, `#if WEBUI_BUNDLE`)* | not compiled | writes the registry's json into the frame buffer and returns its pointer (`webui_frame_len` gives the length) |
| client ABI 8 (`webui_alloc` … `webui_worker_exec`) | as today when the grant is non-empty | installed **once** when the union grant is non-empty; the event/frame hooks walk the registry; a bundle installs no worker hook |

- the `webui_bundle_info` payload is `{"schema":1,"islands":[{"name":…,"resizes":…,"grants":[…],"channels":[…]},…]}`:
  compact json, `JSONString.quote` escaping, no trailing newline, members sorted by
  name (deterministic, independent of declaration order), `grants` the canonical
  capability names in bit order, `channels` each member's feature-channel wire numbers
  (empty `[]` for an island or a channel-less feature); the empty table is
  `{"schema":1,"islands":[]}`. the schema stays `1`: `channels` is an additive field,
  and the loader reads it into `mod.featureChannels`.
- the export is declared in `Sources/WebUIClientRuntime/IslandEntry.swift` beside the
  five wire exports, inside `#if os(WASI)` + `#if WEBUI_BUNDLE`. the plugin defines
  `WEBUI_BUNDLE` for every bundle product and the export audit requires
  `webui_bundle_info` exactly for a bundle artifact — a single-island artifact never
  exports it.
- `handleEvent` consults the `Int32` feature channel table first, then every
  non-feature member in name order (each member's own region table answers only for the
  regions it rendered; results OR'd so every live member sees a broadcast channel).
  `renderHost` walks every member's render host door (islands repaint live regions,
  features run their frame hook), OR'd.
- region routing: an interactive member records its region only on its own render; a
  feature member never owns a region and an envelope naming a feature answers `nil`
  (export `0`). the region key is the region element's DOM id when it carries one
  (its `id` attribute) and an engine-minted `rN` that the engine stamps onto the
  element when it does not, so a feature's `dom_apply` op can address the region by
  the `region` its action request carries.

### 12.3 building — plugin discovery, defines, audits, manifest schema 2

`swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--bundle | --no-bundles] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]...`

- **discovery**: the verb discovers executable targets whose name ends in `Island` **or**
  `Bundle` in the same sorted pass. `--all` (default) builds both; `--product <Product>`
  narrows to one island or one bundle; `--bundle` builds only bundles; `--no-bundles`
  skips them (the two are mutually exclusive). an unknown `--product` errors naming
  both kinds; a filtered-out product errors naming its kind and the filter. the
  manifest name for a bundle is derived like an island's, stripping the `Bundle` suffix
  (`WebUISmokeBundle` → `smoke`); `--product X=name` overrides it. `--output` stays
  single-product (no manifest written).
- **defines**: a bundle builds with `-Xswiftc -DWEBUI_BUNDLE`, plus
  `-Xswiftc -DWEBUI_CLIENT_ABI` when its union grant is non-empty and
  `-Xswiftc -DWEBUI_CLIENT_WORKER` when the union grant contains `.worker`. islands keep
  their own flags (`-Osize` + ABI/worker per declared grant).
- **scratch shape**: a bundle builds in `.build/wasm-island-scratch/<sdk>/bundle` — a
  shape of its own beside `plain`/`abi`/`abi-worker`, so a bundle define can never
  invalidate an island's incremental state.
- **union grant**: the union of every module's declared `static var capabilities:
  ClientCapabilities { […] }` literal over the bundle's dependency closure **minus** the
  effective shared set (built-in + `webui-islands.json` + `--shared-module`). it feeds
  the ABI/worker defines, the import audit's coverage set and the export audit's
  `abiSurface`; shared-layer declarations are excluded by construction.

bundle audits (the per-island audits are unchanged; there is no per-app allowlist):

| gate | bundle rule |
|---|---|
| graph r1 / r3 | the capability-leaf rule and shared-never-depends-on-capability hold over the capability set of all island and bundle products; r2 stays island-only (`owned <= 1 \|\| owned <= grant.count`) |
| graph r2′ | a bundle owns exactly the capability modules of its closure: every owned module must be a Swift source module declaring at least one `Island`/`InteractiveIsland`/`ClientFeature`; a closure module with none must be declared shared (`webui-islands.json` / `--shared-module`) or the build fails naming it. a shared module name ending `Bundle` is refused as "a bundle product, not a shared module" |
| symbol audit | every defined symbol's module ∈ shared ∪ the bundle's closure; foreign is any other island/bundle product's closure minus the bundle's own |
| export audit | `wire (5) ∪ abiSurface(union grant) ∪ {webui_bundle_info}` exactly; missing/extra fails; a bundle may not add a per-app `@_expose`; the closure must link `WebUIClientRuntime` (island-shaped) |
| import audit | every `webui_*` import covered by the union grant (or `.any`); a feature importing `webui_core.dom_apply` therefore requires `.domOps` in the union |
| name audit | the members are the types the bundle's `IslandBundle` conformer's `static var islands: IslandList { … }` list declares (`Type.self` expressions). each declared type must resolve to one `Island`/`InteractiveIsland`/`ClientFeature` conformer in the closure (dependency-target modules included) and carry a unique readable `static let name = "…"` literal (or the `IslandHandle` indirection); a computed/missing/duplicate name is refused naming type/file:line (or both declarations), and a declared type that is not a conformer fails naming it. the sorted declared member names become the manifest `members`, and the runtime `webui_bundle_info` is emitted from the same builder list so it equals them. a closure conformer the list omits is NOT a member (no over-report); a non-flat `islands` body falls back to the closure scan and says so |

**manifest schema 2** — `.build/wasm-islands/IslandsManifest.json` is
`{schema: 2, sdk, islands: […], bundles: [{name, product, artifact, bytes, sha256,
gzip, gzipBytes, gzipSha256, exports, sdk, stripped, members}]}`. `islands` and
`bundles` are each sorted by `(name, product)`; `bundles` is always written (`[]` when
the package has no `*Bundle` target). `IslandsManifest.load` accepts **schema 1** (root
keys `schema, sdk, islands` only — a `bundles` key is refused as unknown) and **schema
2** (root keys `schema, sdk, islands, bundles` with `bundles` required; bundle keys are
the island keys plus the required `members`; unknown keys refused; `exports` defaults
`[]`, `stripped` defaults `true`); any other schema is refused by number
(`unsupportedSchema`). one name owns one route across `islands ∪ every bundle's
members` — an island-vs-island, member-vs-anything or in-bundle duplicate is
`malformed` naming the name and its previous owner; bundle and member names are
route-segment validated (`unsafeName`). `--all` replaces both arrays; a single-product
run merges into its own kind only. public reader API: `IslandsManifest.Bundle` (12
fields) and `IslandsManifest.bundles`.

**the shadow rule.** a repo can host a bundle beside the standalone islands whose names
it owns. `wasm-island --all` still builds and audits **every** island product, but the
manifest **writer omits** a standalone `islands[]` entry whose name any bundle member
owns — the bundle member wins the name and the route. the filter runs after the merge
on both `--all` and single-product runs, so `--product WebUICounterIsland` cannot
re-add a shadowed name while the bundle entry exists. the reader stays strict (a
hand-written manifest carrying both is refused). the repo ships `WebUISmokeBundle`
(members `counter`, `smoke-dom-action`, `validate`, `width-probe`), so its manifest is **5 islands + 1
bundle** — `canva-workspace`, `chart`, `editor`, `signature`, `workspaces` plus `smoke`
— while all eight island products are still built and pinned as the per-island
regression surface.

### 12.4 embedding — `WebUIIslandAssets`, zero host change

`WebUIEmbedPlugin` reads the manifest and generates `WebUIIslandAssets` as before (it
now also declares every `bundles[]` artifact and gzip twin as a build input). the table
learns bundles in `Sources/WebUIBuild/Islands.swift`:

- `WebUIIslandAssets.islands` — one row per capability name: the standalone rows plus
  **one row per bundle member**. a member row's `name` is the member capability name,
  its `asset` is the bundle's shared `WebUIAsset` (the bundle hashed route
  `/__assets/webui-<bundle>.<sha8>.wasm`), `hashedPath` is that hashed route, and
  `aliasPath` is the **bundle's** alias (`/__assets/webui-<bundle>.wasm`). rows are
  ordered standalone sorted by name, then bundles sorted by name with members sorted by
  name; one payload constant pair per artifact (never per member).
- `WebUIIslandAssets.all` — the **deduplicated** asset list: each artifact's hashed
  registration + alias registration appears once, however many member rows share the
  bundle asset.
- `WebUIIslandAssets.urls` — `name → hashed route`; a bundle member maps to the
  bundle's hashed route. `RuntimeConfig.islandURLs` is produced from it unchanged.
- host code is unchanged: `assets: WebUIIslandAssets.all`, `islandURLs:
  WebUIIslandAssets.urls`. a manifest with `bundles: []` takes the legacy emission path
  byte-for-byte (no stored `aliasRouteName`, `all` flat-mapped per island).
- a bundle is verified like an island: route-segment name and members, hex digests, raw
  and gzip size/sha are re-checked before a byte is emitted; a refusal names the bundle
  (`islands manifest: bundle smoke …`) — a bundle naming an absent artifact fails
  naming the bundle.

### 12.5 the loader — one fetch, one compile, one instance

`designer/assets/engine/features/islands.js` (the islands driver) keeps the per-island
path and adds:

1. **URL-keyed cache.** `islandByURL[url]` holds the compile/instantiate promise;
   `loadIsland(name)` resolves the url exactly as before (`islandURLs[name]` first,
   `/__assets/webui-<name>.wasm` fallback) and reuses the shared promise, so N
   capability names on one URL share one fetch, one compile and one instance.
   `islandModules[name]` is assigned the shared record once the promise resolves; a
   failed fetch/compile/instantiate/validation clears the entries so a retry re-fetches.
2. **introspection read.** after instantiate + `_start`, when the module exports
   `webui_bundle_info` (and is not a kernel), the loader calls it, reads
   `webui_frame_len`, bounds-checks the pointer + length against
   `memory.buffer.byteLength`, decodes and parses `{schema, islands:[{name, resizes,
   grants, channels}]}`. `mod.members = {name: {resizes, grants, channels}}` (first
   declaration wins on a duplicate), `mod.capabilities = [member names]`,
   `mod.names = capabilities` (the set the record serves), and `mod.featureChannels`
   is the set of every member's channel wire numbers (`{rawValue: true}`, empty when
   no member declares one). a non-bundle island skips this: `mod.capabilities = [name]`,
   `mod.members = null`.
3. **fail-closed validation.** a non-object payload, `schema != 1`, a non-array
   `islands`, or an entry with a missing/empty/non-string name — and any
   `webui_bundle_info` / `webui_frame_len` trap, missing export or unreadable frame —
   rejects the shared promise and clears the cache, so every waiting name resolves
   `null` and its region stays `unmapped` (the server-rendered fallback stays). a valid
   bundle that does not list the requested name leaves that name unregistered
   (`unmapped`) without invalidating the record for the real members, and logs
   `island <name> is not a member of the bundle at <url>`.
4. **state and per-name sweeps.** `islandStateAll(name, state)` takes the capability
   name (it queries `[data-webui-island="<name>"]`); `islandStateModule(mod, state)`
   iterates `mod.names` (falling back to `[mod.name]`), so a module-level sweep covers
   every member. `mod.name` stays the first requested name (log text, worker/timer key);
   `mod.names` is the set the record serves.
5. **bundle-wide quarantine — one linear memory is one quarantine unit.** a bundle's
   trap handling is at bundle granularity: `recoverIsland` re-instantiates the module
   and re-runs `_start`; when the re-instantiation is refused (or a budget check fails)
   it sets `mod.dead = true` and calls `islandStateModule(mod, 'unmapped')` — **every
   member region** goes `unmapped`, while a standalone island on the same page is
   untouched. a reload recovers (fresh module + fresh state).
   - the nuance (pre-existing engine behavior, documented rather than loosened): the
     `trapsSinceSuccess > 5` branch that would mark a module dead on a trap count is
     **unreachable while recovery succeeds** — `recoverIsland` resets
     `trapsSinceSuccess = 0` after every successful re-instantiation and every
     dispatch/render trap calls the recovery path immediately, so persistent traps
     accumulate only as trap/recovery pairs. the **observable** quarantine is the
     recovery-failure branch above (`dead = true` → every member region `unmapped`).
     `designer/bundle-probe.mjs` asserts both facts: persistent traps (> 5) recover and
     stay mounted; a persistent trap with a refused re-instantiation marks the whole
     bundle dead and every member region unmapped; a reload recovers.
6. the render/dispatch/mount shapes are unchanged (`islandRender` still sends
   `{name, args, region}`; `dispatchIslandAction` and `islandMount` look up
   `islandModules[name]`); the Swift side routes by member name and region. the
   region key is the region element's DOM id when it carries one, else an engine-minted
   `rN` that the engine stamps onto the element (so the region key always resolves as
   a DOM id for a feature's `dom_apply` op).
7. **feature delivery and the boot frame tick (C4-K-fix).** when `mod.featureChannels`
   holds channel `16` (`.domAction`) and the module exports `webui_event`,
   `dispatchIslandAction` delivers the action request to the module after the island's
   `webui_dispatch_event` result is patched: the same `{region, action, value}` json
   bytes are rewritten into the shared input buffer (`webui_input_ptr`, bounds-checked)
   and `webui_event(16, ptr, len)` is invoked; the reply is ignored (the feature's
   `.ops` outcome reaches the DOM through the feature's `dom_apply` sink, and
   `kernelStats().domApply` climbs). a trap takes the usual `recoverThen` path; a
   kernel module keeps its own `kernelDispatch` path. after reading bundle info for a
   module with any feature channel, the loader schedules one `webui_frame(now)` tick
   (`requestAnimationFrame`, so a feature's `frame(_:sink:)` runs once at mount);
   further ticks are the feature's own to request through `webui_core.request_frame`,
   whose Swift wrappers are `WebUICore.requestFrame()` and
   `HostSink.requestFrame()` (the production `WasmHostSink` forwards to it). the
   link-sink channels (9/10/11/12) keep reaching the module's `webui_event` as before.

### 12.6 client features — `ClientFeature` and `dom_apply`

a `ClientFeature` is a bundle member **without a region**: where an island owns a
rendered region and answers `webui_render_region` / `webui_dispatch_event`, a feature
owns binary event channels and answers `webui_event(channel, ptr, len)` and
`webui_frame(now)`. it never renders markup — the builder registers a member whose
`render` is the empty string, `isFeature = true`, `resizes = false`, `isInteractive =
false`. the protocol lives in `Sources/WebUIClientRuntime/ClientFeature.swift`:

```swift,illustrative="compiles on the host as a consumer module (imports WebUIClientRuntime + WebUIWire); the doc-gate canary target does not depend on WebUIClientRuntime, so this fence stays illustrative rather than a compiled snippet"
import WebUIClientRuntime
import WebUIWire

struct TableSortFeature: ClientFeature {
	static let name = "table-sort"
	static var capabilities: ClientCapabilities { [.domOps] }
	// no channel declaration: a .domOps feature defaults to FeatureChannel.domAction

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		return .ops([.reorder(id: event.text, childIDs: ["row-2", "row-1"])])
	}
}
```

| type | shape |
|---|---|
| `ClientFeature` | `static var name: String` (a `static let name = "…"` literal — the name audit reads it), `static var capabilities: ClientCapabilities` (default `[]`), `static var channels: [FeatureChannel]` (default `[]`), `static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome?`, `static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome?` (default `nil`) |
| `FeatureChannel` | (`WebUIWire`) `RawRepresentable` over `Int32`, `Hashable`, `Sendable`: `rawValue`, `init(rawValue:)`, `static let domAction` (16), `static func custom(_ rawValue: Int32)` |
| `FeatureEvent` | `channel: Int32`, `featureChannel: FeatureChannel`, `payload: [UInt8]` (an owned copy — no pointer escapes the call), `text: String` (lenient utf-8 decoded through `IslandUTF8.decodeReplacingInvalid`), `isEmpty`; `init(channel:payload:)`, `init(channel:pointer:length:)` (nil pointer or non-positive length → empty) |
| `FeatureOutcome` | `.handled`, `.ops([DOMApplyOp])`, `.reply([UInt8])`, `encodedOps: [UInt8]?` (the version-1 frame for `.ops`) |

- **channels are typed, and the common case declares none.** `FeatureChannel` is the
  vocabulary: `.domAction` is 16 (the first value past the engine's `EventChannel`
  1…15) and `.custom(_:)` is the escape hatch for an advanced channel. the builder
  binds a `.domOps` feature whose `channels` is empty to `[.domAction]`; a feature
  that declares `static let channels: [FeatureChannel] = [.custom(40)]` gets exactly
  that list (an explicit list is never widened). `FeatureEvent.channel` stays the wire
  `Int32`; `event.featureChannel` is the typed spelling.
- **the engine produces `.domAction`.** `webui_bundle_info` carries each member's
  `channels`, the loader builds `mod.featureChannels`, and `dispatchIslandAction`
  delivers every `data-island-action` dispatch on channel 16 to the region's module
  after the island's own dispatch and patch: the `{region, action, value}` request json
  is rewritten into the shared input buffer and handed to `webui_event(16, ptr, len)`.
  `region` is the region element's DOM id (the engine stamps its minted `rN` onto an
  element with no id), so the feature can address the region with a `dom_apply` op.
  the `action` string is the framework's own `ActionKey` wire id: decode it with
  `ActionKey(wireID: request.action)` (`Sources/WebUIWire/Action.swift`) instead of
  splitting on `~` by hand — `family` and the ordered `parts` come back typed, and nil
  means a frame the client could not have minted.
  a link-sink event still reaches the module on its own channel (9/10/11/12); a
  channel the engine does not produce is driven only through the client ABI.
- a feature rides a sibling island member's mount: the engine fetches a bundle by a
  region member's name (`[data-webui-island]`), so a bundle whose members are all
  features is never fetched on its own. give the bundle at least one island member
  (the smoke bundle's `smoke-dom-action` rides `counter`/`validate`/`width-probe`); the
  `wasm-island` plugin prints a `WARNING <product>: all N member(s) are ClientFeature`
  line for a feature-only bundle so the shape is never silent.
- **routing by channel, not region.** the registry keeps an `Int32` feature channel
  table behind the typed `register(channel: FeatureChannel, member:)` /
  `member(forChannel: FeatureChannel)` doors (and the `Int32` and `String` seams),
  filled on install from every member's `channels`, first declaration wins.
  `handleEvent` resolves that table first, then walks the non-feature members (so the
  island channels 8/9/13 keep reaching islands); an unknown channel answers `0`.
  region dispatch (`webui_dispatch_event`) never consults channels.
- **the frame tick.** `frame(_:sink:)` runs on `webui_frame(now)` through
  `renderHost`; the loader fires one tick at mount for a bundle with feature channels,
  and further ticks come from the feature calling `webui_core.request_frame`
  (`WebUICore.requestFrame()` / `HostSink.requestFrame()`). the default returns `nil`,
  so a feature with no per-frame work pays nothing.
- **outcomes**: `nil` and `.handled` both answer `0` (the no-reply case is spelled
  `.handled`, not `.none`, so the optional does not warn). `.ops` is encoded as a
  **version-1** `dom_apply` frame and applied through `sink.applyDOMOps`; `.reply`
  writes raw bytes into the module frame buffer on wasm (the door answers the frame
  pointer; on a host build there is no frame buffer, so the byte count answers). a
  feature may also call `sink.applyDOMOps` directly.
- **`dom_apply` codec** (`Sources/WebUIWire/DOMApply.swift`): `DOMApplyOp` has 14 cases
  — v1 opcodes 1–11 (`replace`, `append`, `text`, `morph`, `setAttr`, `removeAttr`,
  `setStyle`, `toggleClass`, `setProp`, `reorder`, `remove`) and v2 opcodes 12–14
  (`focus`, `scroll`, `dispatch`). `DOMApply.encode(_:version:)` (default `.v1`) and
  `DOMApply.decode(_:)`; a version-1 frame refuses a version-2 opcode. the feature
  runtime always encodes `.ops` as v1 — the engine's binary decoder reads version 1
  only — and the layout matches the js `decodeBinaryOps` reader. **`.ops` is v1-only**:
  a v2 opcode (12–14) is refused by the encoder, so a v2 op answers `0` through `.ops`
  (nothing applies, the sink is never called) until the engine decoder reads v2.
- the import audit covers a feature like any member: `webui_core.dom_apply` requires
  `.domOps` in the bundle's union grant. declare the grant in a non-shared capability
  module in the canonical `static var capabilities: ClientCapabilities { [.domOps] }`
  spelling, beside the `static let name` literal.

### 12.7 cost — floor + allowance budget model

`swift package plugin budget` judges an island or bundle artifact by **floor +
allowance** (§8 is the author-facing summary; `Plugins/WebUIBudgetPlugin` is the gate,
`Sources/WebUIBuild/IslandBudgetModel.swift` the arithmetic and the pin test asserts
the two tables match entry for entry):

- `islandFloorMeasured = 310_652` (the smallest island, `WebUIWidthProbeIsland`, at the
  WA-HR2-fix rebuild), `islandFloorCeiling = 313_800` = `headroomPin(310_652)` — the
  smallest hundred at or above max(measured + 100, ceil(1% of measured)), so the width
  probe's computed ceiling equals the floor.
- `islandModuleAllowances` — 14 rows, each a non-shared closure module's measured delta
  over the floor pinned with the same headroom rule: `WebUIChartSpec` 342,100 ·
  `WebUIWorkspaces` 307,200 · `WebUICanvaWorkspace` 205,400 · `WebUISignaturePad` 84,000
  · `WebUICounterIsland` 44,400 · `WebUIValidateIsland` 43,000 · `WebUIEditorIsland`
  36,300 · zero rows for `WebUIIslandFixtures`, `WebUISmokeFeatures`,
  `WebUIWidthProbeIsland`, `WebUIChartIsland`, `WebUICanvaWorkspaceIsland`,
  `WebUISignatureIsland`, `WebUIWorkspacesIsland`.
  `WebUISmokeFeatures` is the C6-B row: a bundle's feature module cannot be measured
  apart from the one bundle artifact (a stripped bundle has no per-module attribution),
  so its row is 0 and the closure reports no `unknown` module. an unlisted closure
  module with no override is an **UNPINNED** breach naming the module (fail-closed).
- `islandCeilings` — the per-artifact overrides (7 rows: the six heavy islands plus
  `WebUISmokeBundle.wasm`), each `headroomPin` of its measured artifact (WA-25, WA-HR3
  L1): chart 655,800 · counter 358,200 · canva 519,100 · workspaces 620,900 · editor
  657,200 · signature 397,800 — each at or below its computed floor + allowance ceiling,
  which rounds both allowances up: chart, canva, workspaces and editor are one hundred
  below (655,800 vs 655,900; 519,100 vs 519,200; 620,900 vs 621,000; 657,200 vs 657,300)
  and counter and signature are exactly at theirs (358,200; 397,800) ·
  `WebUISmokeBundle.wasm` 478,800 (the
  in-repo bundle row: measured 474,024 B stripped / 195,116 B gz, `headroomPin(474,024)`
  = 478,800, +4,776). validate 356,800 and width-probe 313,800 carry no override. an
  override wins over the computed ceiling.
- **single-bundle ceiling** — `singleBundleCeiling = 1_346_331` B, the Wave C ratified
  single-bundle ceiling: wave-c journal §1.10/§4.2's measured-union ceiling for the
  4-member slot-09 app bundle (2,085,829 B separate → 1,346,331 B in one artifact,
  −35.5% raw), named "Wave C's ratified single-bundle ceiling" by the wave-d handoff
  ("consuming wave C" 2). `singleBundleRoundBound = 1_350_000` is the ~1.35 MB round
  figure the same plan/journal quotes; the exact pin sits at or below it. every Bundle
  artifact is judged by the tighter of its per-artifact ceiling and this cap
  (`min(per-artifact, singleBundleCeiling)`, `IslandBudgetModel.bundleCeiling`), so an
  app bundle cannot buy room past it with allowances; an island never takes the cap.
  a bundle measured above 1,346,331 B **breaches** naming the single-bundle ceiling.
- **slot-09 `SpecAppBundle` reproof row** (pinned constant, not a repo artifact): the
  app-bundle path's measured proof is the slot-09 4-member bundle from the C5-C-fix
  reproof (`d63cb23`, run dir `scratch/C5-C/reproof`, `replies/C5-C-fix.json`):
  **818,277 B** stripped / **300,257 B** gz (`sha8 156163df`), 8 exports, **1** wasm
  fetch on first load, **4** members (`beam-curve`, `chart`, `load-step`,
  `section-spec`), **−54.3% raw** vs the 4 standalone artifacts at the current lib
  (1,792,232 B) and **−60.8%** vs the frozen `7e6f1fb` old-lib baseline (2,085,829 B);
  the 1,346,331 B estimate was 39.2% high (it predates the lean leaf and the manifest/
  html-merge splits). the reproof is **not re-buildable in-repo** — there is no
  `SpecAppBundle` target in this package — so the number is pinned as constants in
  `IslandBudgetModel` (`singleBundleReproof*`) / the budget plugin with the run-dir
  provenance and the test asserts the pinned row sits under the ceiling (it re-derives
  nothing). the budget report prints the row on every run beside the island/bundle rows
  (the report bullet below names the exact line).
- **generic consumer bundles** — the floor + allowance computation already covers any
  Bundle target: a consumer bundle's closure modules are summed (deduped) against the
  floor ceiling, and the single-bundle ceiling caps it. a consumer bundle whose closure
  links a capability module the built-in allowance table does not name (the consumer's
  own `SpecCapabilities`, say) computes **UNPINNED** unless the package declares that
  module's closure allowance in the package-root `webui-islands.json` — schema 1,
  additive key `allowances` (`{"Module": <pin>}` beside `sharedModules` / `unicodeFree`):
  a declared row fills only a module the built-in table does not name (a built-in pin
  wins, so the file cannot weaken a repo pin; a negative or non-integer row is ignored
  and the module stays UNPINNED). the island plugin's decoder ignores unknown keys, so
  the same file stays valid for `wasm-island` and `budget`.
- **computed ceiling** = `islandCeilings[artifact] ?? islandFloorCeiling + Σ
  islandModuleAllowances[m]` over the deduped sorted closure modules. an island's
  closure keeps its own executable module and drops other products and shared modules;
  a bundle's closure drops **every** product module (bundle glue is not a capability
  module) and sums its member capability modules once. `WebUISmokeBundle.wasm`'s
  closure dedupes to `{WebUIIslandFixtures: 0, WebUISmokeFeatures: 0}` → computed
  313,800 = floor 313,800 + WebUIIslandFixtures 0 + WebUISmokeFeatures 0 (no `unknown`
  module, C6-B), so its override (478,800) is the effective pin.
- **client modules** — the eleven generated client fragments carry their own raw/gz/br
  ceilings (`clientModuleCeilings`); `client:islands` is re-pinned with the headroom
  policy from the measured 41,361 raw / 9,440 gz / 8,496 br to 41,800 / 9,600 / 8,600.
- the report's island row pins `per-file ≤ <pin> = floor <floor> + <module> <pin> …` or
  `per-file ≤ <override> override (computed <n> = floor …)`; a new **bundles** section
  lists each manifest `bundles[]` artifact with its verdict, the pinned components,
  `· bundle <name> · members: <m1, m2, …>` and `· single-bundle ≤ 1346331`, and prints
  `bundles: none expected (no Bundle target in the package manifest)` when empty. the
  **single-bundle ceiling** row prints on every run right after the bundles section
  (`── single-bundle ceiling (wave-c ratified; one artifact per app bundle) ─`), with
  the pinned `SpecAppBundle.wasm` reproof (`818277` raw, `300257` gz, ok, source
  `slot-09 reproof`, `app-bundle ≤ 1346331 (round bound 1350000) · 1 fetch · 4 members ·
  -54.3% vs 1792232 · -60.8% vs 2085829 · pinned constant (run-dir reproof C5-C-fix
  d63cb23; not re-buildable in-repo)`). the row self-checks: a pinned reproof above the
  ceiling is OVER and a ceiling above the round bound is PIN; absence is reported, not
  failed; a breach exits non-zero.

### 12.8 the in-repo fixture and the probe

- `Sources/WebUISmokeBundle/WebUISmokeBundle.swift` is the in-repo bundle: `@main
  struct WebUISmokeBundle: IslandBundle` listing `CounterIsland.self`,
  `WidthProbeIsland.self`, `ValidateIsland.self` and `SmokeDomActionFeature.self` in
  one file with no `main.swift`. the feature (`Sources/WebUISmokeFeatures/
  SmokeDomActionFeature.swift`) is a `.domOps` feature that declares **no** channels
  (the builder binds it to `FeatureChannel.domAction`, 16), so the union grant is
  `[domOps]`: the artifact builds with `-DWEBUI_CLIENT_ABI`, exports the five wire
  doors + the seven ABI doors + `webui_bundle_info` + `_start`/`memory` (15 exports),
  and its members are `counter`, `smoke-dom-action`, `validate`, `width-probe` (4) —
  exactly the types the `islands` body lists (the name audit reads the declared list, not
  every conformer in the closure). its
  derived manifest name is `smoke`. the shadow rule leaves 5 islands + 1 bundle in the
  shipped manifest while all eight island products still build.
- `SmokeHost` serves `WebUIIslandAssets.all` (the deduped list: five standalone pairs
  + the bundle hashed+alias pair once, beside `/ui/probe.css`). `gate smoke` checks the
  bundle alias `/__assets/webui-smoke.wasm` (served as `application/wasm`), its
  manifest hashed route byte-identically, and that the three page regions resolve
  through the bundle url with no shadowed standalone route named (23 checks).
- `designer/bundle-probe.mjs` is the dual-engine (chromium + webkit) bundle gate. it
  builds/spawns `WebUISmokeTest` on a free port with a nonce and checks, per engine:
  - **one-fetch** — the hashed bundle route is fetched exactly once (`200`,
    `cache-control: immutable`; the alias is never requested), one loader-boundary
    instantiate, and one shared module record for the three names;
  - **memory-ceiling** — every bundle-backed region reports the same
    `data-webui-island-memory` (one linear memory / one instance), within 1 MiB…64 MiB,
    bounded `memoryGrows`, no dead member;
  - **n-regions** — the four bundle-backed regions render the bundle's own text (raw
    validate, typed validate, width-probe with `data-probe-width`, counter);
  - **dispatch** — counter click, validate input and width-probe resize reduce locally
    with 0 websocket frames; the typed region stays mounted;
  - **missing-capability** — unbuilt names stay `unmapped` with their fallback; only
    the documented 404 lazy fetches fail;
  - **per-island** — the standalone chart still mounts from its own hashed artifact
    and selects a bar locally;
  - **trap-recovery** — a one-shot trap re-instantiates the module and remounts every
    region; persistent traps (> 5) recover; a persistent trap with a refused
    re-instantiation marks the whole bundle dead and every member region unmapped; a
    reload recovers;
  - **feature** — the smoke feature ran at boot (`data-feature-frame="1"` on
    `#smoke-chart`, the loader's one `webui_frame` tick) and the counter click reached
    it on channel 16 (`mod.featureChannels` carries `16`, the region element gains
    `data-feature-action="counter~increment"`, `kernelStats().domApply` climbs by ≥ 1,
    0 websocket frames).
  run it with `node designer/bundle-probe.mjs` (§11).

### 12.9 migrating a per-island package

one product + `Main.swift` per island becomes one `@main struct …: IslandBundle`. the
before/after pair, the manifest and build changes, the `Island.argsStyle` note and the
shadow rule are in `Documentation/MIGRATION_NEXT.md` §14.

### 12.10 embedded-build note

a bundle is a wasm artifact like an island, so §9's embedded Swift rules and the
embedded-visible surface table apply to every member module it links. the member types
compile against the narrowed `StyleDecl`/`CSSProperty` twins, and no member can use
`ElementAttribute.style`, `View.style(_:CSSLength)`, `dynamicStyle`, `minifyCSS`,
`DocumentManifest` or `IslandDescriptor` — see §9 for the exact subset.
