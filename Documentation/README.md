# WebUI Web UI Framework

no-webui is a SwiftUI-for-web framework that renders HTML on the server side and
updates the DOM over WebSocket. zero client-side state management, zero npm,
zero external CSS/JS frameworks — the entire UI compiles into the binary.

## Modules

the package ships **46 targets** (18 regular, 14 executables, 7 plugins,
6 test targets, 1 macro) and **23 products** (15 libraries, 6 executables,
2 plugins). **thirteen modules** are pinned by the frozen surface (`WebUI`,
`WebUIDesignSystem`, `WebUIChart`, `WebUIAuth`, `WebUIServer`, `WebUIHost`,
`WebUIBuild`, `WebUIBlocks`, `WebUIWire`, `WebUICanvas`, `WebUISync`,
`WebUIChartSpec`, `WebUIClientRuntime`); `WebUICanvaWorkspace` and
`WebUIWorkspaces` are library products outside the pin — see
`Documentation/STABILITY.md`.

| Module | Path | Purpose |
|---|---|---|
| `WebUI` | `Sources/WebUI/` | Core: View protocol, ViewBuilder (`@ViewBuilder`, `ElementBuilder.swift`), primitives, layouts, modifiers, CSS system, HTML document assembly, WebSocket protocol, JS runtime, native svg iconography (`WebUIIcon`, `IconName`); re-exports `WebUIWire` |
| `WebUIWire` | `Sources/WebUIWire/` | the foundation-free leaf: render record, markup DSL, HTTP model, WUI2 header, island contract + ABI, CSS rule pruner / minifier / prose guard, SHA-256, `SpatialIndex`, `HLC` |
| `WebUIDesignSystem` | `Sources/WebUIDesignSystem/` | Design system: 176 CSS custom properties (tokens), 98 public component types, `WebUITheme`/`ThemePalette`, `@Theme`, `WebUIDocument`, `DesignSystemAssets` |
| `WebUICanvas` | `Sources/WebUICanvas/` | DisplayListEncoder, CanvasCamera, BitmapLRU, TilePool, WebGL2Encoder, CanvasA11yMirror |
| `WebUISync` | `Sources/WebUISync/` | FractionalKey, LWWMap, FugueSequence, CycleFreeTree, StateVector, EditHistory |
| `WebUIWorkspaces` | `Sources/WebUIWorkspaces/` | Grid (`SparseCellStore`, `FormulaEngine`, `GridA11yMirror`) and Document (`BlockKind`/`BlockID`/`Mark`/`MarkSet` (`Schema.swift`), `DocStep`, `PasteNormalizer`, `AnchorPos`, `DocA11yMirror`) engines |
| `WebUICanvaWorkspace` | `Sources/WebUICanvaWorkspace/` | the CanvaLite workspace: pose, scene, input and display-list rendering |
| `WebUIClientRuntime` | `Sources/WebUIClientRuntime/` | the wasi entry harness an island artifact links |
| `WebUIChart` / `WebUIChartSpec` | `Sources/…` | declarative server-rendered inline-SVG charts |
| `WebUIServer` | `Sources/WebUIServer/` | NIO server: page/assets/websocket, rooms + WAL + presence, chunked uploads, extension host |
| `WebUIAuth` | `Sources/WebUIAuth/` | authentication, sessions, Argon2id, WebAuthn passkeys |
| `WebUIHost` | `Sources/WebUIHost/` | multi-tenant composition of auth, state and the server |
| `WebUIBuild` | `Sources/WebUIBuild/` | host-side asset toolkit: gzip, brotli, CSS pruning, emitter, manifest |
| `WebUIBlocks` | `Sources/WebUIBlocks/` | standalone page scaffolds (dashboard, login, signup, sidebars, patterns) |
| `WebUIShowcase` / `WebUISmokeTest` / `WebUIProbe` / `WebUIExample` | `Sources/…` | demo and gate hosts; `--block` serves one scaffold per process |
| `WebUITool` | `Sources/WebUITool/` | merged `assets` / `icons` / `wasm` CLI |

## Quick Start

```swift
import WebUI
import WebUIDesignSystem

// Build a view tree
let page = WebUIDocument(title: "Hello") {
    VStack {
        Button("Click me")
        Text("Hello, world!")
    }
}

// Render to HTML
let html = page.markup.html
// → "<!DOCTYPE html><html lang=\"en\">..."
```

For the full pipeline (HTTP server + WebSocket event handling), see
`Sources/WebUIExample/main.swift` and `Documentation/GETTING_STARTED.md`.

## Rendering Pipeline

```
View tree → render(into:) → HTML string → HTMLDocument → HTTP response
                                              ↓ (WebSocket)
Client event → EventRouter.handle() → [FragmentUpdate] → WS send → DOM patch
```

See `Documentation/ARCHITECTURE.md` for the complete flow. For the login page +
session authentication design (protocols, cookie layer, WebSocket binding,
hardening deltas), see `Documentation/AUTH_SESSIONS.md`. For the 2 GB Pi 5
deployment floor, see `Documentation/DEPLOYMENT_PI5.md`; for the 7.x → 8.0
changes, `Documentation/MIGRATION_8_0.md`; for the 14.0 hardening release,
`Documentation/MIGRATION_NEXT.md`.

## Tooling

every developer action is a single command — there are no shell scripts. see
`Documentation/ASSEMBLY.md` for the stage map (`swift build`, `swift test`,
`dev serve`, `gate smoke`, `gate fullstack-smoke`, `showcase`, `wasm-island`,
`budget`, and the node browser gates).

## Design Principles

1. **Server-side rendering** — all HTML is produced on the server. the browser
   receives pre-rendered HTML, not a JS shell.
2. **No client-side state** — the server is the single source of truth. the JS
   runtime only patches DOM fragments and sends events back.
3. **Value types everywhere** — views are structs, rendered and discarded per
   request. no mutable shared state.
4. **Zero JS framework** — the JS runtime is vanilla JS. no React, no Vue, no
   build step.
5. **Dependency-light** — swift-log + rawdog for the core framework; SwiftNIO
   for the server. session storage is protocol-driven (`AuthSessionStore`); the
   core ships an in-memory store and no database dependency.
