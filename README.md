# no-webui

A SwiftUI-for-web framework: server-rendered HTML with a SwiftUI-like declarative
API, a design system with 176 CSS custom properties and 98 public component
types, and a JS runtime for live UI updates.

## Modules

the package ships **46 targets** — 18 regular, 14 executables, 1 macro,
7 plugins and 6 test targets — and **23 products** (15 libraries, 6 executables,
2 plugins), with **13 pinned public modules**: thirteen of the fifteen `.library`
products — every one except `WebUICanvaWorkspace` and `WebUIWorkspaces`, the two
embedded-clean workspace leaves **outside** the frozen pin (`WebUIClientRuntime`,
the wasi harness an island links, is pinned). the consumer-facing ones:

| Module (import) | what it is | depends on |
|---|---|---|
| `WebUI` | the framework: view protocol, primitives, layouts, modifiers, CSS system, `HTMLDocument`/`WebUIDocument` assembly, WebSocket protocol, and the embedded css/js assets; re-exports `WebUIWire` | `WebUIWire`, swift-log, rawdog |
| `WebUIWire` | the foundation-free leaf: `ViewNode`/`Element`/`HTMLBuffer`, `WSOutgoing`/`FragmentOp`, `Island`/`InteractiveIsland`/`@IslandPayload`, the WUI2 header, the `ClientCapabilities`/`BrowserHandle` ABI, `CSSRulePruner`/`minifyCSS`/`ProseGuard`, SHA-256 | rawdog (opt-in) |
| `WebUIDesignSystem` | the design system: 176 CSS custom properties, 98 public component types, `WebUITheme`/`ThemePalette`, the `@Theme` macro, `DesignSystemAssets` | `WebUI`, `WebUIWorkspaces`, `WebUIDesignSystemMacros` |
| `WebUICanvas` | canvas/GPU leaf: geometry, `SpatialIndex`, `DisplayListEncoder`, `CanvasCamera`, `BitmapLRU`, `TilePool`, `WebGL2Encoder`, `CanvasA11yMirror` | `WebUIWire` |
| `WebUISync` | CRDT leaf: `HLC`, `FractionalKey`, `LWWMap`, `FugueSequence`, `CycleFreeTree`, `StateVector`, `EditHistory` | `WebUIWire` |
| `WebUIWorkspaces` | grid + document engines: `SparseCellStore`/`FormulaEngine`/`GridA11yMirror`, `Schema`/`DocStep`/`PasteNormalizer`/`AnchorPos`/`DocA11yMirror` | `WebUIWire`, `WebUICanvas`, `WebUISync` |
| `WebUIChart` | declarative server-rendered inline-SVG charts: 9 mark types, scales, axes, selection, palette tokens | `WebUIChartSpec`, `WebUI` |
| `WebUIServer` | the NIO server hosting a page, its assets, the `/ws` socket, rooms/WAL/presence, chunked uploads and the extension host | `WebUI`, `WebUIDesignSystem`, swift-nio, swift-service-lifecycle |
| `WebUIAuth` | authentication + sessions + WebAuthn passkeys: identity model, session tokens, cookies, `AuthSessionStore` protocol + in-memory store, Argon2id verification, `AuthContext` | `WebUI`, swift-log, rawdog |
| `WebUIBuild` | host-side asset toolkit: gzip, brotli, CSS rule pruning, emitter, manifest, cache headers | rawdog |
| `WebUIBlocks` | standalone page scaffolds — dashboard, login, signup, four sidebar variants, patterns — served one per process by `WebUIShowcase --block` | `WebUI`, `WebUIDesignSystem`, `WebUIChart` |

`WebUICanvaWorkspace` is the CanvaLite workspace and `WebUIWorkspaces` the grid
and document engines; both sit outside the frozen-surface pin.
`WebUIClientRuntime` is the wasi entry harness an island artifact links and is
pinned with the other twelve modules.

the remaining targets are the demo/gate hosts (`WebUIShowcase`, `WebUISmokeTest`,
`WebUIProbe`), the eight `*Island` artifacts, and `WebUITool` (the merged
`assets`/`icons`/`wasm` CLI). `WebUIHost` composes auth and the server for a
multi-tenant app (`WebUIHost.PageScope` is the task-local a hosted render
installs; the state layer is `WebUIServer`'s).

the 7 plugins split into 2 **build tools** — `WebUIBuildPlugin` (embeds
`designer/assets` into the `WebUI` target, generates the design-token vocabulary
and the icon catalog) and `WebUIEmbedPlugin` (embeds a *consumer's* own
`Assets/webui-assets.json`) — and 5 **command verbs**, exactly as
`swift package plugin --list` reports them:

```bash
swift package plugin --list
# ‘budget’  ‘dev’  ‘gate’  ‘showcase’  ‘wasm-island’
```

`dev` dispatches `serve` / `showcase-serve` / `probe` / `watch`; `gate`
dispatches `smoke` / `fullstack-smoke`. the verbs that bind (`dev serve`,
`dev showcase-serve`, `gate`, `wasm-island`) need `--disable-sandbox`, because
the command-plugin sandbox denies `bind()`.

## Quick start

```swift
import WebUI
import WebUIDesignSystem

let page = WebUIDocument(title: "My App") {
    VStack(spacing: 4) {                     // 4 steps of 4px = 16px
        Button("Click me", type: .button).buttonStyle(.primary).controlSize(.lg)
        WebUICard(elevation: .elevated) {
            Text("Hello, world!")
        }
    }
}

print(page.markup.html)
```

See `Sources/WebUIExample/main.swift` and `Documentation/GETTING_STARTED.md`.

## Build and test

```bash
swift build          # WebUIBuildPlugin auto-generates Assets+Generated.swift + DesignTokens+Generated.swift + IconLibrary.swift
swift test           # 5,602 tests across 6 test target runs (5,604 @Test lines / 5,602 declarations)
```

all project tooling is command plugins — no shell scripts. see
`Documentation/ASSEMBLY.md` for the full stage map.

```bash
swift package plugin --list                     # the 5 command verbs
swift package --disable-sandbox plugin dev serve    # host the smoke/demo server on :9123 (Ctrl+C stops)
swift package --disable-sandbox plugin gate smoke   # self-contained smoke gate (server + checks + teardown)
swift package --disable-sandbox plugin gate fullstack-smoke  # self-contained full-stack gate (live WS round-trips)
node designer/browser-smoke.mjs                 # browser layout gate (playwright, self-contained)
swift package plugin dev probe 9123             # is a port in use?
swift package plugin showcase --allow-writing-to-package-directory  # refresh designer/previews/showcase.html
```

## what this is — and what it deliberately is not

**this is** a security-hardened, server-authoritative swift web framework:

- the page is a swift `View` tree, rendered **on the server** into html; the
  shipped client is one framework-owned js kernel — the engine
  (`designer/assets/webui-kernel.js`, served at `/ui/webui-engine.js`) plus its
  client feature shards — which delegates DOM events back over
  a websocket and patches the fragments the server sends. live updates are a
  round trip to the server's `EventRouter`, never a client-side re-render;
- real http on the wire: `HTTPMethod`/`HTTPStatus`, a typed `Router`
  (`Route.get`/`Route.post`/`Route.page`), forms (`FormMethod`, multipart
  uploads via `UploadedFile`), streaming and server-sent events, and
  status/headers/cookies (`HTTPResponse`, `HTTPCookie`);
- a typed design system (176 css custom properties + 98 public component types)
  that ships as css compiled into the binary, plus a wasm **capability
  island** path for pure-swift client-side logic;
- zero npm, zero node_modules, zero client-side frameworks: the whole
  client surface is the engine plus the host's own css/script assets.

**this is not** a client-side SPA framework:

- there is no browser `fetch()` API by design. the only `fetch(` in the
  shipped kernel (`designer/assets/webui-kernel.js`) and its feature shards is the lazy
  capability-island loader — it fetches `webui-<name>.wasm` for a granted
  capability, and nothing else;
- client state is server-owned. the page is a snapshot of server state; the
  client holds a small optimistic mirror that the next authoritative
  `update` replaces and that rolls back on timeout;
- a trapping handler is not contained. `ErrorBoundary` catches *failures*
  (thrown errors, answered as the host's error page or fallback markup); it
  cannot catch a swift *trap* — a `precondition` or force-unwrap takes the
  process down, and process isolation for a trapping handler is explicitly
  not offered (`Documentation/STABILITY.md`).

## Project structure

```
no-webui/
├── Package.swift                  # one manifest: 46 targets, 23 products, 7 plugins, 6 test targets
├── Sources/                       # 33 target directories
│   ├── WebUI/                     # framework entry: re-exports WebUIWire + embedded assets
│   ├── WebUIWire/                 # the foundation-free leaf (markup, wire, island ABI, CSS pruner)
│   ├── WebUIDesignSystem/         # components, themes, @Theme macro, documents, tokens
│   ├── WebUIDesignSystemMacros/   # the macro implementations (@Theme, @IDScope, @IslandPayload, …)
│   ├── WebUICanvas/               # DisplayList/SpatialIndex/WebGL2Encoder/a11y mirror
│   ├── WebUISync/                 # HLC, CRDTs, EditHistory
│   ├── WebUIWorkspaces/           # Grid + Document engines
│   ├── WebUICanvaWorkspace/       # the CanvaLite workspace library
│   ├── WebUIClientRuntime/        # the wasi entry harness
│   ├── WebUIChartSpec/            # chart grammar + solver + SVG emitter
│   ├── WebUIChart/                # the Chart host view + .island()
│   ├── WebUIServer/               # NIO server, rooms/WAL/presence, uploads, extensions
│   ├── WebUIAuth/                 # authentication + sessions + passkeys
│   ├── WebUIHost/                 # multi-tenant composition
│   ├── WebUIBuild/                # host-side asset toolkit (gzip, brotli, pruning)
│   ├── WebUIBlocks/               # page scaffolds — also the block-sweep harness
│   ├── WebUIExample/              # `--basic` (:9090) and `--auth` (:9091) demos
│   ├── WebUIProbe/                # `--styled`/`--cascade`/`--event-deck`/`bench`
│   ├── WebUIShowcase/             # showcase server + static generator + `--block`
│   ├── WebUISmokeTest/            # smoke/demo server (hosted by the plugins)
│   ├── WebUITool/                 # merged assets/icons/wasm CLI
│   ├── WebUIValidateIsland/       # reference island
│   ├── WebUIWidthProbeIsland/     # measured-width island
│   ├── WebUIChartIsland/          # chart island
│   ├── WebUICounterIsland/        # interactive counter island
│   ├── WebUIEditorIsland/         # DocsLite editor island
│   ├── WebUIWorkspacesIsland/     # SheetsLite grid island
│   ├── WebUISignatureIsland/      # signature pad island
│   └── WebUICanvaWorkspaceIsland/ # CanvaLite workspace island
├── Plugins/                       # 7 plugin targets
│   ├── WebUIBuildPlugin/          # build tool: assets + tokens + icons
│   ├── WebUIEmbedPlugin/          # build tool: a consumer's asset manifest
│   └── WebUIBudgetPlugin/ · WebUIDevPlugin/ · WebUIGatePlugin/
│       WebUIIslandPlugin/ · WebUIShowcasePlugin/      # the 5 command verbs
├── Tests/                         # 6 test targets
│   ├── WebUITests/                # the bulk of the suite
│   ├── WebUIServerTests/          # server, uploads, extensions, auth ceremonies
│   ├── WebUIAuthTests/            # KDF, sessions, passkeys
│   ├── WebUIWorkspaceTests/       # canvas, sync, grid, document, a11y
│   ├── WebUIBuildTests/           # rule pruning, content encoding
│   └── WebUIDesignSystemMacroTests/
├── Documentation/                 # 35 documentation files (see below)
├── designer/                      # designer sandbox: css/js, icon manifest, node gates, previews
├── CHANGELOG.md
└── AGENTS.md
```

## Designer workflow

The `designer/` directory is a CSS/JS-only sandbox for UI design work:

```bash
# Edit assets:
designer/assets/design-system.css
designer/assets/webui-kernel.js

# Preview in browser (instant, no build step):
open designer/previews/designer-preview.html

# See your work in the real framework:
swift package --disable-sandbox plugin dev serve    # live server on :9123
swift package --disable-sandbox plugin gate smoke    # asset + page-integrity gate
swift package --disable-sandbox plugin gate fullstack-smoke  # live WS gate
node designer/browser-smoke.mjs                 # browser layout gate
```

See `designer/README.md` for the full designer guide.

## Documentation

every `Documentation/*.md` (35 files), indexed:

- `Documentation/README.md` — the docs index and module overview
- `Documentation/ARCHITECTURE.md` — framework architecture and design decisions
- `Documentation/STABILITY.md` — versioning policy, the frozen surface, the deprecation rule
- `Documentation/API.md` — full API reference
- `Documentation/DESIGN_SYSTEM.md` — design system component reference
- `Documentation/LAYOUTS.md` — layout primitives reference
- `Documentation/CHARTS.md` — charting guide (marks, scales, axes, the responsive width contract)
- `Documentation/BEHAVIOUR.md` — the behaviour vocabulary every `data-*` the client engine reads or writes
- `Documentation/ISLANDS.md` — capability islands: the authoring contract, ABI, bundles and size pins
- `Documentation/KERNEL.md` — the kernel freeze: roles, routes and the re-freeze ceremony
- `Documentation/OFFLINE_SYNC.md` — the offline/sync authoring and room-transport contract
- `Documentation/WORKSPACES.md` — the workspace island family (grid, canvas, document) and `WebUISheetTable`
- `Documentation/UPLOAD.md` — the upload contract (buffered + chunked, policy, receipts)
- `Documentation/PASSKEYS.md` — WebAuthn passkey ceremonies in `WebUIAuth`
- `Documentation/AUTH_SESSIONS.md` — authentication + sessions design and decisions
- `Documentation/ICONS.md` — icon catalog, tooling and SVG sanitization
- `Documentation/SHEETS_CLASS.md` — the emitted class vocabulary
- `Documentation/ASSETS.md` — shipping assets from a consumer package (`WebUIBuild`, embed plugin, budgets)
- `Documentation/ASSEMBLY.md` — project tooling and the build/verification stage map
- `Documentation/DESIGN_NOTES.md` — decisions made on the strength of a measurement, with the measurement written down
- `Documentation/GETTING_STARTED.md` — getting started guide
- `Documentation/NEXT_ARCHITECTURE.md` — the engine + capability-island target architecture
- `Documentation/DEPLOYMENT_PI5.md` — the 2 GB Raspberry Pi 5 deployment guide
- `Documentation/PI5_2GB_BUDGETS.md` — the 2 GB Raspberry Pi 5 budget rows, enforcement and measurements
- `Documentation/MIGRATION_2_0.md` — the 2.0 migration guide: every 1.x spelling that changed, wave by wave
- `Documentation/MIGRATION_4_0.md` — the 4.0 element-layer migration guide
- `Documentation/MIGRATION_5_0.md` — the 5.0 flat render arena (LP1) guide
- `Documentation/MIGRATION_6_0.md` — the 6.0 retirement guide
- `Documentation/MIGRATION_7_0.md` — the 7.0 unified chart engine guide
- `Documentation/MIGRATION_8_0.md` — the 7.x → 8.0 migration checklist
- `Documentation/MIGRATION_10_0.md` — the 9.x → 10.0 compile-time-surface guide
- `Documentation/MIGRATION_11_0.md` — the 10.x → 11.0 identity guide
- `Documentation/MIGRATION_12_0.md` — the 12.0 retirement guide: every removed declaration and its replacement
- `Documentation/MIGRATION_13_0.md` — the 13.0 guide: numeric `Space` (`px / 4`), the stacks' typed gap, typed `StyleDecl` declarations, `RawCSSValue`, `@StyleScope`, and the measured bench
- `Documentation/MIGRATION_NEXT.md` — the 14.0 hardening-release guide: every breaking cut and its old → new spelling
- `CHANGELOG.md` (repo root) — all notable changes

## Requirements

- swift-tools-version 6.0; verified on Swift 6.4 (macOS) and the 6.x Linux toolchains
- macOS 15+ **and** Linux — cross-platform from day one
- Dependencies: swift-log (1.x), swift-nio (2.x), swift-service-lifecycle (2.6.x),
  swift-syntax (603.x, for the macros), and rawdog
  (`22.2.0..<23.0.0` — the official sha-256 / hmac / argon2 suite).
  session storage is protocol-driven (`AuthSessionStore`); the core ships an
  in-memory store and no database dependency.
- node + playwright only for the browser layout gate (`designer/browser-smoke.mjs`)
- the wasm island build additionally needs the officially hosted Swift 6.4 wasm
  SDK (the Xcode frontend cannot read its prebuilt modules)
