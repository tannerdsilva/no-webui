# Migrating from 7.x to 8.0

8.0 is the desktop-ecosystem release: the package collapses from **60 targets to
43**, the render/target graph is re-layered, the plugin verbs are consolidated,
and fifteen duplicate or decorative components are gone. most consumer code
compiles unchanged; the work is concentrated in imports, a handful of deleted
types, and CI commands.

this guide is the consumer contract. the framework's own closeout evidence is in
`Documentation/ARCHITECTURE.md`, `Documentation/ISLANDS.md`, and the desktop
journal; this file names only what a 7.x caller must change.

## 1. the short version

| area | 7.x | 8.0 |
|---|---|---|
| modules | 17 public modules (`WebUICore`, `WebUISharedCore`, `WebUIMarkup`, `WebUIIslandWire`, `WebUIState`, `WebUIPasskey`, `WebUIDesignSystemCore`, …) | 12 (`WebUI`, `WebUIWire`, `WebUIDesignSystem`, `WebUIChart`, `WebUIServer`, `WebUIAuth`, `WebUIHost`, `WebUIBuild`, `WebUIBlocks`, `WebUICanvas`, `WebUISync`, `WebUIWorkspaces`) |
| materializing a view | `view.render()` (deprecated) or `.markup.html` | `.markup` / `.markup.html`; `render()` is deleted |
| command verbs | `serve`, `smoke`, `fullstack-smoke`, `probe`, `showcase`, `showcase-serve`, `wasm-island`, `budget` | `dev` (`serve`/`showcase-serve`/`probe`/`watch`), `gate` (`smoke`/`fullstack-smoke`), `showcase`, `wasm-island`, `budget` |
| deleted components | `WebUIChip`, `WebUISelect`, `WebUISpinner` + 12 decorative shells | compose from primitives or use the replacements below |
| islands | `WebUIIslandWire` + `WebUIIslandRuntime`; 8 MiB pre-grow | `WebUIWire` + `WebUIClientRuntime`; 2 MiB start, 64 MiB ceiling, capability grant required |
| wire types | exported through `WebUIMarkup`/`WebUISharedCore` | live in the `WebUIWire` leaf; import it directly |
| desktop layers | none | `WebUICanvas`, `WebUISync`, `WebUIWorkspaces`, `WebUICanvaWorkspace`, `WebUICanvaSync` |

## 2. imports and module moves

the package now has one wire leaf. the old split re-exported each layer upward,
which meant an island artifact linked a product boundary it did not use; the
merge removes four library products and the rawdog product.

| 7.x module | 8.0 home |
|---|---|
| `WebUISharedCore` | `WebUIWire` |
| `WebUIMarkup` | `WebUIWire` |
| `WebUIIslandWire` | `WebUIWire` |
| `WebUIIslandWireRAW` (product) | gone; the rawdog bridge is `WebUIWire.RAWIslandPayload` |
| `WebUICore` | `WebUI` |
| `WebUIState` | `WebUIServer` |
| `WebUIPasskey` | `WebUIAuth` |
| `WebUIDesignSystemCore` | `WebUIDesignSystem` |
| `WebUIIslandRuntime` | `WebUIClientRuntime` |

what this means at a call site:

```swift
// 7.x
import WebUICore
import WebUIMarkup
import WebUIIslandWire

// 8.0 — WebUI re-exports the wire, so one import still names View/ViewNode/Island.
import WebUI
```

an island target is the exception: it must **not** import `WebUI` (that links
swift-log and the host). an artifact imports `WebUIWire` for the DSL and wire
contract, and `WebUIClientRuntime` for the wasi entry harness:

```swift
// 7.x
import WebUIIslandWire
import WebUIMarkup
import WebUIIslandRuntime

// 8.0
import WebUIWire
import WebUIClientRuntime
```

`WebUIWire` is the one leaf both a host and an embedded artifact build against.
the types that moved there — the render record and its vocabulary — are
`ViewNode`, `Element`, `HTMLBuffer`, `WSOutgoing`, `FragmentOp`, `Island`,
`InteractiveIsland`, `SpaceToken`, `ColorToken`, `ChartColorSlot`, and the
`@IslandPayload` codec. a 7.x file that named any of those through
`WebUIMarkup`/`WebUISharedCore`/`WebUIIslandWire` should change the import to
`WebUIWire` (or `WebUI`, which re-exports it).

`WebUIIslandRuntime` also stopped re-exporting the wire. a file that imported
only the runtime and then named `Island`/`ViewNode` must add `import WebUIWire`.

## 3. `render()` is gone — use `markup`

the 1.x spelling returned a `String` and carried no provenance. the typed-markup
arc moved the materializer onto `BufferRendering`:

```swift
// 7.x
let html: String = page.render()

// 8.0
let html: String = page.markup.html
// or pass the typed value straight to a route / response:
Route.page("/") { _ in page.markup }
```

`render(into buffer:)` is still the one `View` requirement; it is what a custom
view implements. `render()` (no arguments), `renderThroughBuffer()` and
`renderedString()` are deleted, not deprecated. `HTMLDocument`,
`WebUIDocument`, and `CSSStylesheet` are `BufferRendering`, not `View`, so they
also answer `.markup`, not `render()`.

## 4. the fifteen deleted components

`T4a` deleted three duplicates and twelve decorative static shells. they had no
behaviour to preserve; each was a styled wrapper over markup a caller can write
from primitives.

| deleted type | replacement |
|---|---|
| `WebUIChip` | `WebUIBadge` for status, `WebUITag` for a removable tag, `WebUIChipInput` for entry |
| `WebUISelect` | the headless `Select` primitive (`SelectOption`), styled with `WebUIInput` |
| `WebUISpinner` | `WebUICircularProgress(indeterminate: true)`; `WebUISkeleton` for a layout placeholder |
| `WebUIConfetti` | none — static markup; compose `Element`/`Div` |
| `WebUICelebrate` | none |
| `WebUIPayCard` | none |
| `WebUIMap` | none (embed a map provider in an `IframeSandbox`/iframe) |
| `WebUIQr` | none (render an SVG/image yourself) |
| `WebUIAppletCard` | `WebUICard` |
| `WebUICookieConsent` | `WebUIBanner` + `WebUIButton` |
| `WebUIPullRefresh` | none |
| `WebUILinkPreview` | `WebUICard` + `Link` |
| `WebUISpeedDial` | `Menu`/`WebUIDropdown` |
| `WebUICountdown` | none (server state or an island) |
| `WebUIRecurrence` | none (model it in app state) |

`WebUIChip`/`WebUISpinner`/`WebUISelect` were also referenced by the old
`WebUIExtras*` surface; `WebUIRecurrence` was removed from `WebUIExtrasForm`.
the remaining extras are listed in `Documentation/DESIGN_SYSTEM.md`.

## 5. plugins and verbs

`swift package plugin --list` now reports five command plugins, not eight:

```text
budget  dev  gate  showcase  wasm-island
```

the old invocations map one-for-one:

| 7.x | 8.0 |
|---|---|
| `plugin serve` | `plugin dev serve` |
| `plugin showcase-serve` | `plugin dev showcase-serve` |
| `plugin probe [port]` | `plugin dev probe [port]` |
| `plugin smoke` | `plugin gate smoke` |
| `plugin fullstack-smoke` | `plugin gate fullstack-smoke` |
| `plugin showcase …` | unchanged |
| `plugin wasm-island …` | unchanged |
| `plugin budget` | unchanged |

sandbox rules are unchanged in substance: `dev serve`, `dev showcase-serve`,
`gate`, and `wasm-island` need `--disable-sandbox` because they bind or spawn a
binding child; `dev probe` only connects and uses its declared local-network
permission; `showcase` still needs `--allow-writing-to-package-directory`; and
`budget` is read-only.

`dev watch` is new: it rebuilds and restarts a server on a source change, keeps
its build root outside the package `.build` (the plugin invocation holds that
lock), and exits cleanly on `SIGTERM`/`SIGINT` without orphaning the child.

## 6. islands: the capability is now required

7.x mounted an island with a name and an artifact. 8.0 keeps the same two
protocols (`Island`, `InteractiveIsland`) and the same `resizes`/typed-`Input`
doors, but makes the grant explicit and the memory envelope real:

- **the name is the grant.** the engine fetches
  `/__assets/webui-<name>.wasm` only for a name in the page's emitted
  `capabilities` list. `WebUIDocument` folds every rendered
  `data-webui-island` name into that list automatically; a page that renders its
  own document through `HTMLDocument` must pass it explicitly:

  ```swift
  HTMLDocument(
      title: "…",
      body: body.markup,
      clientMode: ClientBoot(config: RuntimeConfig(capabilities: ["canva-workspace"]))
  )
  ```

- **the artifact must exist before the gate runs.** `plugin wasm-island --all`
  produces `.build/out/Products/Release-webassembly-wasm32/<Product>.wasm` and
  `.build/wasm-islands/IslandsManifest.json`. an absent artifact is a documented
  `404` degrade (the server-rendered fallback stays), not a build error — so a
  fresh CI checkout that skips the verb will pass smoke while every island is
  unmapped.
- **the envelope changed.** a 7.x string island still rides `{"input": …}` and
  is unchanged. a typed island rides the versioned `WUI1` frame in
  `data-webui-args`; `@IslandPayload` and `IslandEnvelope` moved to `WebUIWire`.
- **memory.** the old 8 MiB per-island pre-grow is gone. an artifact starts at
  2 MiB (1 MiB on the constrained tier), grows in 256 KiB steps, and is
  quarantined above the 64 MiB ceiling. `BrowserHandle` is `~Copyable` and needs
  both `@frozen` and `deinit` for `discard self`; see `Documentation/ISLANDS.md`.
- **exports.** an ordinary island still exports the canonical five wire entry
  points plus wasm's `memory`/`_start`; a capability kernel adds the seven ABI
  doors only when the plugin sets `WEBUI_CLIENT_ABI`. the plugin's export audit
  fails a build that drifts.

## 7. what 8.0 adds that a host may want to adopt

these are not required for a 7.x page to compile, but they are the reasons the
release exists:

| layer | entry point | what it gives you |
|---|---|---|
| GPU | `WebGL2Encoder`, `GraphicsCapabilityProfile.videoCoreVII` | a GLES3-safe tier-2 sink; Canvas 2D stays tier-1 and text-capable |
| uploads | `ChunkedUploadConfig`, `ChunkedUploadStore`, `ChunkedUploadRoutes` | 64 KiB resumable `PATCH` uploads with a server-verified digest; `pi5_2GB` config |
| HTTP range | `HTTPByteRange`, `AssetConditions` | `206`/`416` over a compressed variant, `Accept-Ranges: bytes` |
| CSP | `ClientBoot.CSPCapability` | per-page `media-src`, `worker-src`, `frame-src` grants instead of a loosened global policy |
| delivery | `CSSRulePruner`, `PageScopeCensusTests`, Brotli variants | a per-page pruned stylesheet shard and `br` before `gzip` |
| extensions | `ExtensionManifest`, `ExtensionHostView`, `ExtensionCapability` | a sandboxed `<iframe sandbox="allow-scripts">` + `MessageChannel` RPC, opaque-origin hello only |
| a11y | `CanvasA11yMirror`, `GridA11yMirror`, `DocA11yMirror` | a non-visual mirror of a canvas surface, bounded to the visible window |
| dev | `RuntimeConfig.devHUD`, `dev watch` | a lazily fetched HUD with frame/wasm/trap telemetry; off by default |
| performance tier | automatic `data-perf-tier="constrained"` | `deviceMemory <= 2` or `hardwareConcurrency <= 4` disables blur/elevation and caps caches |

a production page that sets none of these is byte-identical to a 7.x page
except for the deleted-type and import changes above.

## 8. checklist

- [ ] toolchain is Swift 6.4; the wasm artifact build uses the swiftly-hosted
      `swift-6.4-RELEASE` toolchain, not the Xcode frontend.
- [ ] every `import WebUICore` / `WebUISharedCore` / `WebUIMarkup` /
      `WebUIIslandWire` / `WebUIState` / `WebUIPasskey` /
      `WebUIDesignSystemCore` / `WebUIIslandRuntime` is repointed (table in §2).
- [ ] every `render()` call is `.markup` or `.markup.html`; no
      `renderThroughBuffer()`/`renderedString()` remains.
- [ ] no reference to the fifteen deleted types remains (table in §4).
- [ ] CI calls `plugin dev serve` / `plugin gate smoke` /
      `plugin gate fullstack-smoke`, not the old top-level verbs.
- [ ] `plugin wasm-island --all` runs before `gate`/browser gates in a fresh
      checkout.
- [ ] every island's `name` matches its manifest capability and its page grants
      it (`WebUIDocument` does this automatically; `HTMLDocument` needs
      `RuntimeConfig(capabilities:)`).
- [ ] a page that needs `SharedArrayBuffer` sets
      `WebUIServerConfig.crossOriginIsolation = true` and every subresource is
      same-origin or CORP/CORS-granted.
- [ ] files over 1 MiB use `ChunkedUploadRoutes`, not a buffered POST.
- [ ] `swift test` is green at the release's count; `FrozenSurfaceTests` has no
      drift; `swift package plugin budget` passes.
- [ ] a browser smoke run (`node designer/browser-smoke.mjs`) passes against the
      rebuilt artifact set.
