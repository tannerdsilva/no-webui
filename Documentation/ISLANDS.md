# capability islands — running your Swift in the browser

an island is **your Swift logic, compiled to a small standalone wasm module, running
client-side**. the same source also runs on the server as the region's first-render
fallback, so a page is never broken when the artifact is missing.

use an island when the work is a **pure function of client-local facts** — input
validation, formatting, measured-width layout, a counter a visitor steps, filtering a
snapshot the page already carries. use an ordinary component (the websocket event path)
when the work needs server state or persistence: the server stays authoritative, and a
round trip is the correct price.

this guide is the end-user contract. the machinery lives in
`Sources/WebUIWire/` (the shared leaf both sides build against),
`Sources/WebUIWire/Island.swift` (the protocols and the wire contract),
`Sources/WebUI/Island.swift` (the mount view and the region emitter),
`Sources/WebUIClientRuntime/` (the wasi entry harness), one target per capability, and
the engine's island block in `designer/assets/webui-engine.js`.

---

## 1. the surfaces — one leaf, two protocols, one mount view

an island is four declarations, and nothing else:

| declaration | lives in | what it is |
|---|---|---|
| `WebUIWire` | `Sources/WebUIWire/` | the shared leaf: `ViewNode`, `ElementBuilder`, the primitive views, `ActionKey`/`ActionPart`/`DecodableAction`, `ClassName`. both the host (`import WebUI`) and an island artifact build against it, so the island's markup and the page's markup are one DSL |
| `Island` | `WebUIWire` | a region's output as a pure function of its input |
| `InteractiveIsland` | `WebUIWire` | a region that holds client-side state and steps it locally, with no websocket frame |
| `IslandView<I>` | `WebUI` | the one mount view; the initializer selects static/typed/interactive |

`WebUI` re-exports `WebUIWire` (`@_exported`), so `import WebUI` names all four
without a second import, and a file that imports only the leaf still compiles the
island's `body`. the protocol lives in the wire rather than in `WebUI` because an
artifact links only the shared layer — `WebUI` links swift-log and cannot join an
embedded wasm build.

### `Island`

```swift
public protocol Island: Sendable {
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
	static var name: String { get }
	static var resizes: Bool { get }
	static func body(_ input: Input, width: Int?) -> ViewNode
}
```

- `Input` defaults to `String`, and the default is the engine's json `{"input": …}`
  mount envelope — the wire every 4.x string island already ships. a typed payload
  rides a versioned binary frame instead (§4).
- `name` is the **capability grant**. the engine fetches `/__assets/webui-<name>.wasm`
  only for a name the page's emitted config grants, so a declaration is also a
  permission. an empty name is never granted.
- `resizes` is the **client re-render loop**. `false` (the extension default) renders
  once at mount. `true` emits `data-webui-island-resize="true"`, which the engine
  watches with a `ResizeObserver` and re-renders at the measured container width — on
  mount and on every resize.
- `body(_:width:)` returns a `ViewNode`. `width` is the measured container width in css
  pixels, or `nil` when unknown — always `nil` on the server, where no layout has
  happened. a resizable conformer must render a legible default layout without one; a
  static conformer ignores the argument.

### `InteractiveIsland`

```swift
public protocol InteractiveIsland: Sendable {
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
	associatedtype State: Sendable
	associatedtype Action: DecodableAction
	static var name: String { get }
	static var resizes: Bool { get }
	static func initialState(from input: Input) -> State
	static func reduce(_ state: inout State, action: Action)
	static func body(_ state: State, width: Int?) -> ViewNode
}
```

a static island renders once and is done. an interactive one keeps a value of `State`
per **region**, on the client, and steps it with actions the page tags. `reduce` is the
only mutation door — there is no settable state and no callback — so the client's
transitions are exactly the function a test drives, and a reducer that ignores an action
leaves the region's bytes unchanged.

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

```swift
public struct IslandView<I>: View {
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

declaring the view **is the whole wiring**. `WebUIDocument` scans the rendered body for
`data-webui-island="…"` and folds every name into the emitted
`RuntimeConfig.capabilities`, merging with any explicit `runtimeConfig:`/`clientMode:`
list (deduplicated, caller order preserved); a body with no islands leaves the emitted
config byte-identical. the region emits:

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
		Span(class: "island__msg") { Text("hello, \(input)") }.viewNode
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
		return Div(class: "island island--probe") {
			Span(class: "island__msg") { Text(input) }
			Span(class: "island__width") { Text("\(canvas)px") }
		}.viewNode
	}
}
```

### step 2 — the product entry (one line)

```swift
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
buffers, utf-8 decode, the five standard exports (§5), and the mount-envelope decode —
so a product's `main` is one unconditional line with no `#if os(WASI)` at the call site:
the conditional lives inside `run`, which compiles to a no-op on a host build. a
*capability* product adds no export of its own — its surface is exactly the wire ∪ ABI
set — while a static island may keep one (the grant-less validate island's
`webui_validate`), declared as a single `@_expose(wasm, …)` function.

### step 3 — the manifest

```swift
.target(name: "MyCapability", dependencies: ["WebUIWire"]),
.executableTarget(
	name: "WebUIGreetingIsland",
	dependencies: ["WebUIClientRuntime", "MyCapability"]
),
```

the target's name is what the plugin discovers (every target whose name ends in
`Island`) and what it derives the capability name from — `WebUIGreetingIsland` becomes
`greeting` (§5).

### step 4 — the page

```swift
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
generates `WebUIIslandAssets` into every target that depends on `WebUIServer`, so
serving is two lines.

```swift
let assets = WebUIIslandAssets.all          // both routes per island
WebUIDocument(
	…,
	runtimeConfig: RuntimeConfig(islandURLs: WebUIIslandAssets.urls),
	…
)
```

## 3. worked example — an interactive island, end to end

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
		Div(class: "island island--counter") {
			Span(class: "island__msg") { Text("count \(state)") }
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

```swift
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

## 4. typed payloads — `@IslandPayload`, `IslandWriter`, `IslandReader`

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
(`IslandWriter()` with no destination runs the same code and reports the exact byte
length), and `IslandReader` is a bounds-checked reader that throws a typed
`IslandCodecError` (`truncated`, `invalidBool`, `invalidPresence`, `invalidUTF8`,
`lengthExceedsRemaining`, `valueOutOfRange`, `invalidEnumCase`, `trailingBytes`). typed
throws on both (`throws(IslandCodecError)`) keep the embedded build free of `any Error`,
which that runtime does not carry.

decoding is **all-or-nothing**: a short buffer, a length that exceeds the bytes left, a
malformed bool, an invalid utf-8 run, or an enum raw value with no case throws, and the
buffer-level door turns that into `nil` — the region then keeps its server-rendered
fallback. trailing bytes are rejected by `finish()`, never ignored.

### the envelope

```
frame   := magic "WUI1" | u16be version | u16be reserved | u32be payload length | payload
payload := the value's IslandPayloadEncodable bytes, exactly payload length
```

base64-armored inside the args object as `{"frame":"…"}`. the engine parses that
object, adds the measured width for a resize-flagged region, and hands the module its
mount envelope exactly as it does for a string island. **no javascript knows what a
frame is**, which is why the typed door cost zero engine bytes. the header exists so a
stale cached artifact and a fresh page cannot disagree about the payload layout: a
version mismatch is a clean fallback (`IslandEnvelope.decodeMount` → `nil` → empty
frame → the engine keeps the fallback), not a decoder reading garbage.

### the chart island — `ChartIsland`

the chart is the tree's reference *typed interactive* capability.
`WebUIChartSpec.ChartIsland` (`Sources/WebUIChartSpec/ChartIsland.swift`) is an
`InteractiveIsland` whose input is the whole chart declaration:

```swift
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
  rules are the macro's, spelled explicitly — fixed-width big-endian scalars, one
  tag byte per enum case (eighteen tag tables), a presence tag per optional, a u16
  element count per array, and a key-sorted dictionary. every unknown tag, bad
  presence byte, truncated buffer, and trailing byte throws `IslandCodecError`;
  the buffer-level door turns that into `nil`, so a stale artifact degrades to the
  server-rendered fallback instead of reading garbage.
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

## 5. the artifact contract

### the five exports

every artifact exports the same five symbols, unconditionally:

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

a *capability* island's export set is exactly the wire set or the wire ∪ ABI set: the
export audit parses the product's own sources and fails the cross-build with a named
error when a per-app `@_expose` (`webui_editor_call`, `webui_sheet_call`, …) rides beside
them. a static island (an empty grant) may keep one export of its own — the reference
product's `webui_validate` — because it names no host door for the grant audit to
cover. a fifth *wire* export nobody declared is still a wire change that belongs in
source, and a new capability is covered automatically.

### building — `wasm-island --all`

```bash
swift package --disable-sandbox plugin wasm-island --all
# narrow to one product while developing:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland
# override the manifest name when the derivation is not what you want:
swift package --disable-sandbox plugin wasm-island --product WebUIGreetingIsland=hello
```

`--all` is the default: every target whose name ends in `Island` is discovered and built
in sorted order, into one `.build/wasm-islands/IslandsManifest.json`. `--no-strip` keeps
the name table and DWARF for readable devtools stack traces (custom sections are stripped
by default). `--sdk` overrides sdk detection; otherwise the highest `*_wasm-embedded` id
in `swift sdk list` wins.

before it spends a cross-build the verb audits the dependency graph, and after it audits
symbols and exports. all three fail the build that produced the violation:

- **graph shape.** a capability module is a leaf — it may depend only on the shared
  layer; a product owns at most one capability module; a shared module never depends on a
  capability module. without these the symbol audit's "foreign" set is
  self-referential: an accidental edge would fold the leaked module into the product's
  own closure and the gate would call the leak legitimate.
- **symbol audit** (on the unstripped artifact, where the name section still exists).
  every defined symbol's module must be shared or in this product's own closure; a
  foreign module fails the build. reads `llvm-nm`, resolved from `WEBUI_LLVM_NM`, the
  active toolchain, `xcrun`, or the installed toolchains.
- **export audit** (on the artifact that ships). the exports must equal the canonical
  five plus the product's own `@_expose` names.

two build-hygiene rules are enforced by the verb's structure: each sdk builds in its own
scratch root (`.build/wasm-island-scratch/<sdk>`), because the plugin invocation holds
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
`WebUIServer.WebUIAsset`, so the declared dependency is the only honest gate).

```swift
WebUIIslandAssets.islands   // [Island] — name, asset, hashedPath, aliasPath, hashed, alias
WebUIIslandAssets.all       // [WebUIAsset] — register these on the server config
WebUIIslandAssets.urls      // [String: String] — name → hashed route, for RuntimeConfig
```

each island answers **twice**:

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

## 6. what the engine does at mount time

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

## 7. cost — the per-file ceiling and what the arena walk costs

`swift package plugin budget` fails when any artifact exceeds its pinned ceiling (the
ceiling is per file; absence is reported, never failed — islands are opt-in). the
default is **400,000 bytes**; `WebUIChartIsland.wasm` carries its own pin of
**700,000 bytes**. the pins are not size targets: they are regression tripwires a few
percent above the measured artifact.

measured on this tree (`plugin wasm-island --all`, stripped, with the full `WebUIWire`
DSL linked):

| island | product | raw | gzip | ceiling |
|---|---|---|---|---|
| `width-probe` | `WebUIWidthProbeIsland` | 350,753 | 147,922 | 400,000 |
| `validate` | `WebUIValidateIsland` | 358,202 | 150,988 | 400,000 |
| `counter` | `WebUICounterIsland` | 382,307 | 158,868 | 400,000 |
| `chart` | `WebUIChartIsland` | 674,290 | 254,656 | 700,000 |
| `canva-workspace` | `WebUICanvaWorkspaceIsland` | 442,599 | 185,038 | 450,000 |
| `editor` | `WebUIEditorIsland` | 631,866 | 247,973 | 632,100 |
| `workspaces` | `WebUIWorkspacesIsland` | 591,810 | 237,169 | 592,400 |

**why the chart pin moved.** the chart artifact was pinned at 400,000 while it was a
toy bar-loop. unifying it onto the real engine — the layout solver plus the full `WUI1`
codec — put it at 675,862 bytes, 68.9% over that pin. stripping capability was not the
answer, so the budget gate became per-artifact: the default stays 400,000 for the three
lean islands and the chart is pinned at 700,000, ~3.6% above its measured size. the
decomposition and the argument are recorded in
`.hermes/plans/2026-12-04_130000-no-webui-chart-architecture-journal.md` §11.1; the
number that justifies it is `WebUICounterIsland` at 383,978 — an island whose entire
application is one counter already consumes 96% of the old pin, so the 400,000 figure
described the toy renderer's world, not the engine's.

**the `ViewNode` walk is the floor, not an accident.** 5.0's unified `Island.body ->
ViewNode` replaced hand-built strings, and a rendered island now links the flat arena
plus the shared attribute model. when the 5.0 surface landed, a probe that rendered
*one* `Raw` node still stripped to **322,243 bytes**, so the arena walk — not any one
capability — is most of a lean artifact, and no amount of trimming the attribute path
gets an island back under 200,000: that would need a different embedded renderer, not a
tweak. the 4.x string islands were ~164 KB because they never linked the DSL at all; the
5.0 surface trades ~180 KB of artifact for markup that cannot drift from the page's.

gzip runs 38–42% of raw and is what the host serves to a browser that accepts it.

## 8. embedded Swift — what the compiler refuses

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
the old `WebUIIslandWireRAW` product is gone. `RAW` uses `Codable`, which is
unavailable in embedded Swift, so a *fixed-layout* payload can cross the boundary
through rawdog's encode/decode while a variable-length one uses `@IslandPayload`.

## 9. gotchas

- **one capability per artifact.** a product owns one capability module; extra exports
  (`webui_validate`) belong to that product. two capabilities wanting the same logic
  share the *code*, not the artifact. the build gate enforces the graph shape.
- **`Island.name` must equal the derived capability.** `name = "width-probe"` fetches
  `/__assets/webui-width-probe.<sha8>.wasm`. a mismatch is a silent `unmapped`, and the
  console warning names the fetch that failed, not the mismatch.
- **the island targets stay Foundation-free.** a `Foundation` import in any capability
  target breaks the wasm build; `WebUIWire` and `WebUIClientRuntime` never import it.
- **width is a client fact.** never trust a width for anything but layout; the server
  render has none, and `nil` must render a legible default.
- **an interactive island's state is client-only and per region.** a reload re-seeds from
  the mount input. if a step must survive a reload or reach other viewers, it belongs on
  the websocket path.
- **re-render replaces the region's children**, so a CSS transition on them restarts.
  acceptable for width-driven re-layout; don't rely on animation continuity inside a
  resizable region.
- **`'wasm-unsafe-eval'` is in the default CSP** for every engine page (needed to
  instantiate islands). scoping it per declared capability is a known follow-up.
- **degrade is by design.** no artifact → fallback markup, page fully functional, logged
  once. gates report a skip, not a failure, when the artifact is absent.
- **rebuild after `--all`.** the host embeds whatever the manifest said at *its* last
  build. `plugin wasm-island --all` writes the manifest; the next `swift build` picks it
  up. a host built before the cross-build serves the alias route to nothing.

## 10. verification

| gate | asserts |
|---|---|
| `swift test --filter UnifiedIslandTests` | the `Island` contract: `Input` default, `resizes` default, `body` output, the mount markup and its escaping |
| `swift test --filter InteractiveIslandTests` | `initialState`/`reduce`, per-region state, `.islandAction`'s wire id, local dispatch, zero ws frames |
| `swift test --filter IslandCodecTests` | the cursor pair and the `@IslandPayload` layout (a known value's exact bytes, pinned independently of the macro) |
| `swift test --filter IslandEnvelopeTests` | the frame header, version refusal, all-or-nothing decode, `decodeMount`'s width rule |
| `swift test --filter IslandAssetEmbeddingTests` | manifest verification, and the empty-table degrade |
| `swift test --filter ResizeContractTests` | region markup, byte-identity of the mount view, `width == nil` server-side |
| `swift package plugin budget` | every shipped surface within its pinned ceiling (islands: 400,000 per file, `WebUIChartIsland.wasm` 700,000) |
| `swift package --disable-sandbox plugin gate smoke` | the artifacts serve as `application/wasm`; the page pins its interactive count |
| `swift package --disable-sandbox plugin gate fullstack-smoke` | live websocket round-trips beside the island regions |
| `node designer/browser-smoke.mjs` | real-browser mount at measured width, resize re-render, a zero-WS interactive click, non-flagged isolation, patch re-mount |
| `plugin wasm-island --all` | the artifacts build, the graph holds the island shape, no foreign capability symbols survive, the export surface equals its declarations, and the manifest is byte-identical across runs |

the smoke page's `#island-width` / `#island-chart` / `#island-counter` regions are the
live examples; "Re-render island" exercises the patch path.
