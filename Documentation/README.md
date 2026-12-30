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
| `WebUI` | `Sources/WebUI/` | Core: View protocol (declared in `WebUIWire`, re-exported), `@ViewBuilder` (`ViewBuilder` in `Sources/WebUIWire/ElementBuilder.swift`; the file kept its name when 12.0 retired the `@ElementBuilder` alias), primitives, layouts, modifiers, CSS system, HTML document assembly, WebSocket protocol, JS runtime, native svg iconography (`WebUIIcon`, `IconName`); re-exports `WebUIWire` |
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

## Documentation index (lifecycle)

every file in `Documentation/` (35 `.md` files, this index included) with its
lifecycle. the classification rule:

- **contract** — a normative contract the tree enforces: a test or gate fails
  when the code drifts from the doc (`BEHAVIOUR.md`, `ISLANDS.md`, `KERNEL.md`,
  `OFFLINE_SYNC.md`, `STABILITY.md`, `UPLOAD.md`, `ASSEMBLY.md`).
- **guide** — live reference or how-to for the current surface; kept current,
  but no test reads it as a contract.
- **historical** — frozen in time: a version-scoped migration guide, or a dated
  decision / measurement record kept for the reasoning, not as current api.
- **superseded** — kept for the record only; a live doc now owns the subject.

| doc | lifecycle | what it is |
|---|---|---|
| `README.md` | guide | this index and the module overview |
| `API.md` | guide | full API reference |
| `ARCHITECTURE.md` | guide | framework architecture and design decisions |
| `ASSEMBLY.md` | contract | project tooling and the build/verification stage map (source of truth) |
| `ASSETS.md` | guide | shipping assets from a consumer package (`WebUIBuild`, embed plugin, budgets) |
| `AUTH_SESSIONS.md` | historical | design decision record for authentication + sessions, verified against the tree at `70052d3` |
| `BEHAVIOUR.md` | contract | the behaviour vocabulary: every `data-*` the client engine reads or writes |
| `CHARTS.md` | guide | charting guide (marks, scales, axes, the responsive width contract) |
| `DEPLOYMENT_PI5.md` | guide | the 2 GB Raspberry Pi 5 deployment guide |
| `DESIGN_NOTES.md` | historical | dated measurement-backed decision records (one note marked superseded by 5.0) |
| `DESIGN_SYSTEM.md` | guide | design system component reference |
| `GETTING_STARTED.md` | guide | getting started guide |
| `ICONS.md` | guide | icon catalog, tooling and SVG sanitization |
| `ISLANDS.md` | contract | capability islands: the authoring contract, ABI, bundles and size pins |
| `KERNEL.md` | contract | the kernel freeze: roles, routes and the re-freeze ceremony |
| `LAYOUTS.md` | guide | layout primitives reference |
| `MIGRATION_10_0.md` | historical | the 9.x → 10.0 compile-time-surface guide |
| `MIGRATION_11_0.md` | historical | the 10.x → 11.0 identity guide |
| `MIGRATION_12_0.md` | historical | the 12.0 retirement guide: every removed declaration and its replacement |
| `MIGRATION_13_0.md` | historical | the 13.0 string-free guide (`Space`, typed `StyleDecl`, `RawCSSValue`, `@StyleScope`) |
| `MIGRATION_14_1.md` | historical | the 14.1 paved-road guide: the shorter doors for an authenticated app |
| `MIGRATION_2_0.md` | historical | the 2.0 migration guide: every 1.x spelling that changed, wave by wave |
| `MIGRATION_4_0.md` | historical | the 4.0 element-layer migration guide |
| `MIGRATION_5_0.md` | historical | the 5.0 flat render arena (LP1) guide |
| `MIGRATION_6_0.md` | historical | the 6.0 retirement guide |
| `MIGRATION_7_0.md` | historical | the 7.0 unified chart engine guide |
| `MIGRATION_8_0.md` | historical | the 7.x → 8.0 migration checklist |
| `MIGRATION_NEXT.md` | historical | the 14.0 hardening-release guide: every breaking cut and its old → new spelling |
| `OFFLINE_SYNC.md` | contract | the offline/sync authoring and room-transport contract |
| `PASSKEYS.md` | guide | WebAuthn passkey ceremonies in `WebUIAuth` |
| `PI5_2GB_BUDGETS.md` | guide | the 2 GB Raspberry Pi 5 budget rows, enforcement and measurements |
| `SHEETS_CLASS.md` | superseded | the 2026-10-02 sheets-class gap analysis (proposal, not executed); the live path is `WebUISheetTable` in `WORKSPACES.md` |
| `STABILITY.md` | contract | versioning policy, the frozen surface, the deprecation rule |
| `UPLOAD.md` | contract | the upload contract (buffered + chunked, policy, receipts) |
| `WORKSPACES.md` | guide | the workspace island family (grid, canvas, document) and `WebUISheetTable` |
