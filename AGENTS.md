# AGENTS.md — no-webui

operational guidance for autonomous agents working on this project.

## project overview

one Package.swift, one family — the swiftui-for-web stack:

1. **WebUI** — the swiftui-for-web core: view protocol, primitives, layouts,
   modifiers, css system, html document assembly, websocket protocol, js
   runtime. the host of the design-system assets (embedded at build time).
   actively developed — this is where most work happens.
2. **WebUIDesignSystem** — the nexus design system: 176 css custom properties
   (the `:root` token vocabulary) and 98 component types. mature, stable. the
   counts are measured, not asserted — re-measure rather than trust them:
   the authoritative token count is `DesignToken.tokenCount` in the generated
   `DesignTokens+Generated.swift` (every `swift build` prints it: "generated … (176
   tokens)"), and
   `grep -rhoE '^public struct WebUI[A-Za-z]+' Sources/WebUIDesignSystem/*.swift | sort -u | wc -l`.
3. **WebUIAuth** — authentication + sessions: identity model, session tokens,
   cookies, in-memory session store behind an `AuthSessionStore` protocol,
   argon2id password verification,
   constant-time compare, `AuthContext`.

4. **WebUIChart / WebUIServer / WebUIBlocks** — the surface around the core: a
   declarative chart library (`Documentation/CHARTS.md`), the NIO server that
   hosts a page plus its assets and websocket, and the standalone page
   scaffolds (dashboard, login, signup, four sidebar variants, patterns),
   served one per process by `WebUIBlocksServer`.

the low-level core libraries (ip, futures, fifo, pthread) were removed from
the manifest — the package is web-ui only now.

the manifest declares 46 targets (18 regular targets, 14 executable targets,
6 test targets, 1 macro target, 7 plugin targets) and 23 products (15 library,
6 executable, 2 plugin) — count the declaration lines in the `targets:` and
`products:` arrays, not a bare grep for `.target(` (dependency entries match).

## first law — comments allowed in swift, none in shipped bytes

comments are welcome in swift source. `///` doc comments and `//` line comments
are fine anywhere a comment helps — libraries, executables, plugins, tests.
`// MARK:` remains the convention for structural navigation.

the one place comments stay forbidden is the bytes a client receives: the served
html, css, and js. `WebUITool assets` enforces it — `WebUIWire.ProseGuard` scans
the payloads it embeds (the kernel `webui-kernel.js`, the feature shards,
`webui-shell.js`, and the minified
sheet) on every build and fails naming file, line and text. the
css working file is the one place prose may *live*: `design-system.css` carries
the designer's notes and the build minifies them away, so the file the designer
edits and the bytes the client receives differ by exactly that one transform —
and nothing else.

framework-level prose documentation still belongs in `Documentation/*.md`;
inline comments explain code, markdown files explain architecture and APIs.
every `Documentation/*.md` carries a lifecycle status — `contract` | `guide` |
`historical` | `superseded` — in the index at `Documentation/README.md`.

## build and test

```bash
swift build             # includes WebUIBuildPlugin (auto-generates Assets+Generated.swift, FrameworkIslands+Generated.swift in WebUI, DesignTokens+Generated.swift, SheetClass+Generated.swift, PageScope+Generated.swift and IconLibrary.swift; WebUIEmbedPlugin for a target shipping its own Assets/webui-assets.json)
swift test              # 5,978 @Test lines / 5,977 executed tests (six test-target runs, WEBUI_STRICT_TESTS=1, 0 failures) — re-count rather than trust: grep -rc '@Test' Tests/ | awk -F: '{s+=$2} END {print s}'
swift run WebUIExample  # example server on :9090
```

the wasm client is a separate product built with the official swift 6.4 wasm sdk
(the swiftly-hosted `swift-6.4-RELEASE` toolchain — the Xcode frontend cannot
read the sdk's prebuilt modules and lacks `swift-autolink-extract`; wasm commands
need the swiftly shim, not `source ~/.swiftly/env.sh`, which is
PATH-order-dependent in spawn contexts). invoking `swift package` *through*
`~/.swiftly/bin/swift` makes the shim export `SWIFTLY_PROXY_IN_PROGRESS`, and
the `wasm-island` plugin's own `swift` spawn then fails with
`Circular swiftly proxy invocation`; set
`SWIFT_BIN=$HOME/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin/swift`
(the plugin's documented override — `swiftBinary(environment:)` in
`Plugins/WebUIIslandPlugin/WebUIIslandPlugin+BuildAndSDK.swift`) and the verb
resolves that toolchain for both the cross-build and `swift sdk list`. the
*native* way to produce an
island artifact is the `wasm-island` plugin verb (see below) — it wraps the raw
invocation in an isolated scratch build root:

```bash
swift package --disable-sandbox plugin wasm-island [--product TheirIsland] [--no-strip]
# verify modes (an island is browser-hosted once its env imports are linked)
node designer/browser-smoke.mjs
```

the `wasm-island` verb cross-builds into `.build/wasm-island-scratch` (an
isolated build root — the plugin invocation holds the package `.build` lock,
so building into the package's own `.build` deadlocks), strips custom sections
(name table + DWARF) by default (`--no-strip` keeps readable devtools stack
traces), and copies the artifact to
`.build/out/Products/Release-webassembly-wasm32/<product>.wasm`. the smoke server
and the browser gate read the artifact from exactly that path — absent = `404` =
the engine's documented degrade path, so a fresh clone runs `plugin wasm-island`
before those probes are meaningful. `WebUITool wasm` — the executable the
`wasm-island` verb invokes — strips custom sections and emits the `WebUIWasmInfo`
carrier enum over it. there is no build-tool wasm plugin, and nothing
wasm-related runs during a normal host build.

pages are engine-first: the default client runtime is the kernel
`webui-kernel.js` (served at `/ui/webui-kernel.js` and the `/ui/webui-engine.js`
alias; `HTMLDocument`/`WebUIDocument` emit the `webui-config` meta + engine script
automatically; `includeRuntime: false` ships no client at all — no script, no
config meta). the wasm monolith client was deleted — the engine is the client runtime, and
wasm survives as capability islands declared per page (see `Documentation/ISLANDS.md`).

capability islands mount with `IslandView<I>` (a typed `IslandMount` in front of
it; the old `Island`/`ResizableIsland`/`TypedIsland` doors are gone since 5.0.0).
a mount may carry a versioned binary `data-webui-args` frame, decoded without a
json parse. the island side is four
narrow groups — `WebUIWire` (the foundation-free wire leaf both sides implement),
`WebUIClientRuntime` (the wasi harness), one target per capability, and
`WebUIIslandFixtures` — with library products `WebUIWire` + `WebUIClientRuntime`
(there is no `WebUIIslandCore`; the old `WebUIIslandWire`/`WebUIIslandRuntime` names
are gone from the manifest). the authoring contract is `Documentation/ISLANDS.md`.

all project tooling is command plugins — there are no shell scripts. see
`Documentation/ASSEMBLY.md` for the full stage map and `designer/README.md`
for the designer workflow.

the chart artifact is vended (16.0.0): `designer/assets/islands/webui-chart.wasm.gz`
+ `manifest.json` are checked in and embedded into `WebUI` as `FrameworkIslands`
at host build time (`WebUIBuildPlugin` → `WebUITool assets --framework-islands-dir`),
auto-folded into `webui-config.islandURLs` as the content-addressed
`/__assets/webui-chart.<sha8>.wasm` and auto-served by `WebUIServerConfig`
(`includeFrameworkIslands: true` default, `devIslandDirectory > hostAssets >
frameworkIslands`). `Chart` mounts `IslandView<ChartIsland>` by default
(`.chartStatic()` opts out to the figure; `.chartInteractive(false)` disables
selection; `.chartMarkHook(_:)` names marks). the retired chart doors
(`onSelectMark*`, `ChartSelectHandler`, `ChartMarkSelectHandler`,
`ServerChartWiring`, `.island(interactive:)`) are gone — see
`Documentation/MIGRATION_NEXT.md` §16.0. typed CSPs fold `'wasm-unsafe-eval'`
automatically when the body declares wasm (`CSPSource.wasmUnsafeEval` /
`render(nonce:wasm:)`); `WebUIDocument.themeStylesheet(_:includesAppStyles: true)`
and `.inlineHarvestedStyles(_:)` drop harvested inline styles while keeping the
island manifest; the server's `DocumentHeadEnvelope` guard turns a cross-boundary
WS `navigate` into a `.redirect`.

## plugin verbs

| verb | how to run | what it does |
|---|---|---|
| `dev serve` | `swift package --disable-sandbox plugin dev serve [--port 9123]` | hosts the WebUISmokeTest server on :9123 (long-running; Ctrl+C stops, no orphans). binds require the sandbox to be disabled. |
| `gate smoke` | `swift package --disable-sandbox plugin gate smoke` | self-contained gate: spawns the server, checks served-asset byte integrity + page signatures + CSP + interactive-component count, tears down. |
| `gate fullstack-smoke` | `swift package --disable-sandbox plugin gate fullstack-smoke` | self-contained gate: spawns the server, drives live WebSocket round-trips (click/echo/redirect/optimistic) via node, tears down. |
| `gate release` | `swift package --disable-sandbox plugin gate release` | the whole release rung list (wasm-island --all → release build → budget → kernel freeze → probes → smoke → fullstack-smoke) in its own `.build/release-gate` build root; the budget rung passes `--build-root <scratch> --strict`. |
| `dev probe` | `swift package plugin dev probe [port]` | connect-based port check (bind-probe is sandbox-denied). |
| `dev watch` | `swift package --disable-sandbox plugin dev watch [--port N] [--product P] [--dry-run]` | rebuild-and-reload loop that keeps a server up across edits. |
| `showcase` | `swift package plugin showcase --allow-writing-to-package-directory` | regenerates `designer/previews/showcase.html` directly (declared `writeToPackageDirectory`). add `--output <path>` for ad-hoc targets. |
| `dev showcase-serve` | `swift package --disable-sandbox plugin dev showcase-serve [--port 9092]` | hosts the live swift-generated showcase server on :9092. binds require the sandbox to be disabled. |
| `wasm-island` | `swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]...` | cross-builds capability island products with the wasm SDK's embedded variant (`--all` is the default; `--product X` narrows to one), each sdk in its own scratch root `.build/wasm-island-scratch/<sdk>`, gates the artifact (dependency-graph shape, symbol provenance, export surface — any violation fails the build), strips custom sections (unless `--no-strip`), pre-gzips it and records every product in `.build/wasm-islands/IslandsManifest.json`; copies the artifact to `.build/out/Products/Release-webassembly-wasm32/<product>.wasm`. `--shared-module <Module>` (or a package-root `webui-islands.json` `{"schema": 1, "sharedModules": [...]}`) declares a consumer module shared with every island — see `Documentation/ISLANDS.md`. binds require the sandbox to be disabled. |
| `budget` | `swift package plugin budget [--build-root <dir>] [--strict]` | fails when any shipped surface (kernel, anchor fallback, design-system sheet, shell, worker, island/bundle artifact) or the whole-js aggregate (the 15 members + a 508 B installer, measured 303,623 raw / 84,677 gz / 74,435 br, pinned 306,700 raw / 85,600 gz / 75,200 — a different fold from the kernel-freeze roles below, which carry no installer overhead) exceeds its pinned size ceiling. runs unsandboxed since R1-D1 (POSIX directory enumeration); `--disable-sandbox` is still accepted. `--build-root`/`WEBUI_BUDGET_BUILD_ROOT` name the scratch the build used, `--strict`/`WEBUI_BUDGET_STRICT=1` breaches on a missing or stale manifest; ceilings follow the headroom policy `smallest hundred at or above max(measured+100, ceil(1%))`. read-only. |

the **kernel freeze** is the second size gate: `designer/assets/engine/kernel-freeze.json`
(state `measured`, schema 2) records 15 roles — kernel, anchor-fallback, surface,
link, worker, shell, dev-hud, the 7 feature shards (islands, extensions, upload,
plus the deferred-live `feature-a11y-ext`/`feature-dnd`/`feature-selection`/
`feature-split`) and passkeys — with served/source hashes, the aggregate
(302,791 served / 84,412 gzip / 74,199 brotli ≤ 305,900 / 85,300 / 75,000), the
minifier (`jsmin/1` + `minifierSha256`) and 9 `/ui/*.js` routes; the five frozen
surfaces (kernel, anchor-fallback, surface, link, worker) must verify against
disk. the freeze's fold is those 15 roles alone; the `budget` verb's whole-js
aggregate is the same 15 members plus the 508 B installer (303,623 raw / 84,677
gz / 74,435 br ≤ 306,700 / 85,600 / 75,200) — the two triples differ by that
installer and are never interchangeable. `swift test --filter KernelFreezeTests`
refuses every drift (hash, bytes, compressed recompute, unknown file, route,
export, ceiling, minifier); the re-measure/re-freeze ceremony is
`Documentation/KERNEL.md`.

svg icon toolset (an executable target, not a plugin — the plugin
`WebUIBuildPlugin` runs `generate` automatically during every build):

```bash
swift run WebUITool icons lint --manifest designer/icons/icon-manifest.json
swift run WebUITool icons list --manifest designer/icons/icon-manifest.json --category actions
swift run WebUITool icons stats --manifest designer/icons/icon-manifest.json
swift run WebUITool icons render-preview --manifest designer/icons/icon-manifest.json --output designer/previews/icons-preview.html
```

see `Documentation/ICONS.md` for the full icon guide (catalog, api,
tooling, security).

browser layout gate (not a plugin — headless Chromium cannot run inside the
plugin sandbox):

```bash
node designer/browser-smoke.mjs   # self-contained: builds, serves, drives real DOM (counter/echo, optimistic patch+rollback, scroll survival), screenshots to .smoke/, tears down
```

the `WebUIBuildPlugin` build tool plugin runs automatically during `swift build`.
it reads `designer/assets/*.css` and `*.js` and generates two files: the
`Assets+Generated.swift` embedded-assets enum for the `WebUI` target, and the
`DesignTokens+Generated.swift` token vocabulary for the wasm-clean
`WebUIDesignSystem` target (the two outputs are what keep `DesignToken`
reachable from the client build without rawdog). no manual
`swift run WebUITool assets` needed. these assets power every served page; at
render time the css is minified (comments + blank lines stripped) so the client
never receives the designer notes kept in the working file (see the first law).

`designer/assets/webui-abi-link.js` is the domain-agnostic collaboration
transport (leader election, WUI2 `/ws`, `BroadcastChannel`, the coalesced
IndexedDB byte log) and `webui-worker.js` is the one lazy worker its OPFS blob
door relays to; both are embedded and served at `/ui/…` like the graphics shim.
the engine fetches the link shim lazily — only for a runtime that names
`.sync`/`.storage` — and the island joins the room itself through
`webui_link.link_join`. `webui-abi-sync.js` and `webui-abi-sync-opfs.js` are
gone (N3a): the pose codec lives in `WebUICanvaWorkspace` and the stamp lives on
the shape record. the room transport itself is a host seam:
`WebUIServerConfig.binaryIngress` hands decoded WUI2 frames to a
`BinaryFrameIngress`, and `WebUIProbe --canva-sync` mounts the D12 room on it.
`Documentation/OFFLINE_SYNC.md` is the authoring/architecture contract.

### why serve/smoke/fullstack-smoke need `--disable-sandbox`

the command-plugin sandbox forbids listening: `bind()` fails with `EPERM` even
when `allowNetworkConnections(scope: .local(ports:))` is granted (that
permission is outbound-only). `--disable-sandbox` (a global flag, placed before
`plugin`) lifts the sandbox for the invocation, letting the plugin spawn the
server child that binds. `gate` and `wasm-island` declare no permission at all;
`dev` declares only `.allowNetworkConnections(scope: .local(ports: [9123]),
reason: "connect-probe port 9123")` in `Package.swift`, which covers the
connect-only `dev probe` subcommand and cannot bind — so the flag remains the
only gate for `dev serve`, `dev showcase-serve`, `dev watch`, `gate` and
`wasm-island`. a forgotten `--disable-sandbox` surfaces as
`server did not become ready on :9123 — run with --disable-sandbox`.

### the lock

a running plugin invocation holds the package `.build` lock for its whole run —
any concurrent `swift package` command waits ("Another instance of SwiftPM is
already running using '.build'"). therefore: never run a gate while `serve` is
up, and never expect a client-style plugin to query a server hosted by another
invocation. gates host their own server, check, and tear down in one call.

## project conventions

### code

- **lowercase comments** in `Documentation/*.md` prose and in `//` line
  comments. sentences start lowercase (no sentence capitalization). preserve
  backticked identifiers, quoted string literals, CLI flags, and acronyms.
- **prefer tabs for indentation** in new Swift source. the tree is roughly 50/50
  tab- vs space-indented today; `.spacesToTabs(4)` converts a file. enforcing one
  indentation orthography tree-wide would be a deliberate decision (a mechanical
  lint plus a large no-op diff), not a stated fact.
- **value types first** — default to struct. only use class for identity (===),
  reference semantics, or ObjC interop. only use actor for shared mutable state
  accessed from multiple tasks.
- **protocols first** — every abstraction starts as a protocol. multiple
  conformances encouraged. protocols never depend on concrete types.
- **no ad-hoc cleanup** — no `shutdown()` methods on non-Service types.
  cleanup belongs at the end of `Service.run()`.
- **no fatalError() in macro implementations** — always emit a Diagnostic.
- **no defer { await ... }** — `await` is forbidden in `defer` in Swift 6.
- **Swift Testing** (`import Testing`, `@Test`, `#expect`) for all new tests.
- **Swift Regex** over `NSRegularExpression` when targeting macOS 13+.
- **Int over size_t** everywhere.

### web UI framework conventions

- **View protocol** — `func render(into buffer: inout HTMLBuffer)` is the sole
  requirement of `BufferRendering`; `View` refines it and adds `body` and
  `viewNode`, and `viewNode` is a protocol requirement, **not** an extension
  default: an extension-only `viewNode` dispatched to the default and recursed
  into `body` (measured: SIGTRAP), so an opaque `some View` forwards it to the
  underlying view's witness. a primitive (`Body == Never`) has no body and
  bridges its subtree as ONE node (its arena node when it is `ArenaBackedView`,
  else one `ViewNode.rawRender` bridge), which is why a `@ViewBuilder` block's
  product is always a flat `ViewNode`. pure function, no side effects.
  the materializer is `BufferRendering.markup: UnsafeMarkup` — `View` refines
  `BufferRendering`, as do `HTMLDocument`/`WebUIDocument`/`CSSStylesheet` (a
  document is not a view). `render()` is deleted — use `render(into:)` or the
  materialized `.markup.html`; `renderThroughBuffer()`/`renderedString()` are
  deleted too.
- **ViewModifier protocol** — ONE requirement,
  `decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer)`: a modifier
  writes into the buffer. `apply(to html: String) -> String` still exists, but it
  is derived through `Raw` in a protocol extension — the compatibility door for a
  caller that already holds a String, never the path a render takes. wraps
  rendered HTML with attributes or styles.
- **`CSSWritable` is the css twin of `render(into:)`** — a css value appends its
  own utf8 bytes: `func writeCSS(into buffer: inout [UInt8])`, one requirement,
  no `String` on the emit path. `StyleDecl` is the typed declaration enum
  (`.padding(4)`, `.gap(2)`, `.color(.primary)`, `.display(.flex)`), `Style` is a
  declaration list plus scoped branches whose token is a content hash of those
  bytes, and `CSSRule`/`CSSStylesheet`/`StyleSheet` compose them.
  `RawCSSValue` is the one audited escape hatch: `init(stringLiteral:)` for
  authored text (**host builds only** — embedded swift has no
  `ExpressibleByStringLiteral`), `authored(_:)` for authored text on both, and
  `init(validating:)` for runtime text, which refuses `;`, `{`, `}`, `</style`.
  the string pair `CSSDeclaration` is **deleted**; `CSSRule` takes `[StyleDecl]`.
- **`@StyleScope` is the closed style catalog.** a plain enum marked
  `@StyleScope` emits `static allStyles` and a pre-folded `writeStyles(into:)`,
  and attaches the `StyleScope` conformance. every `Style` the type can render
  across *every* branch belongs in the catalog, because the first response has to
  carry a rule for a branch the server did not take. a scope whose members are all
  closed `Style([...])` literals folds its sheet at compile time; one built through
  a helper or carrying a `@media` branch falls back to `StyleCompiler` with a note
  (same bytes, one run-time compile). the attribute cannot be applied to a
  `private` enum: the conformance is as visible as the type.
- **EventRouter** — routes WebSocket events to registered handlers. thread-safe
  via `Synchronization.Mutex`. max 10,000 handlers by default. missing-handler
  events log at `.debug` (via the unified `logger.emit` funnel) and `handlerCount` is public.
  a re-render preserves registrations made outside a render pass:
  `begin(_:preservingRegistrations:)` keeps the session's handlers and fallbacks
  and restarts only the mint counters, which is the shape the `navigate` answer
  uses (see `Documentation/ARCHITECTURE.md`).
- **event modifiers** — `.onClick`/`.onSubmit`/`.onInput`/`.onChange` plus
  keyboard, mouse, and focus variants (`.onKeyUp`, `.onMouseDown`,
  `.onFocus`/`.onBlur`, `.onFocusIn`/`.onFocusOut`, ...) emit
  `data-component-id` + `data-event` and register the handler in one step. the
  runtime only delivers the event a component declares — a click-only
  component never receives hover/press noise — and every click carries
  `targetId`/`targetClass` so a container handler can tell what was clicked — `targetId` resolves to the
  nearest id-bearing element *inside* the component boundary (a click usually
  lands on a label or icon child, not the item); clicking the component itself
  reports none.
  `focus`/`blur` are delivered via the bubbling `focusin`/`focusout` and
  normalized to the declared event name.
- **typed component handlers** — `ElementRef` + the in-package
  `wiredControlAttributes(id:event:outcome:)` / `wiredControlAttributeList`
  (`Sources/WebUI/EventHandling.swift`) give components self-wiring interactive
  controls: `WebUITable`
  (`.onSort`/`.onSelectAll`/`.onSelect`/`.onToggleExpand`), `WebUIPagination`
  (`.onPageChange`/`.onRowsPerPageChange`),
  and dismissibles (`.onDismiss`) each register their controls under stable ids
  at page build and hand the handler an `ElementRef` + typed payload — no
  `targetId`/`targetClass` string matching, no container handler. `me.remove()`
  relies on the pinned empty-fragment-removes-element runtime branch.
  the public doors are `.control(id:on:perform:)` (plus the typed `target:`/
  `token:`/`elementID:` overloads) and `.wire(_:)` on `View`; the free
  `controlAttributes(id:event:handler:)` is gone. the wiring helpers re-emit the
  stable id on context-free fragment re-renders without re-registering, which is
  what keeps routing alive across patches.
- **`RuntimeConfig`** — passed to `HTMLDocument`/`WebUIDocument` to tune the
  js runtime (debounce, reconnect, settle, log level, `wsUrl`). a non-empty
  config turns the bootstrap into `WebUIRuntime.init({...})`; the default
  `WebUIRuntime.init();` is byte-identical.
- **`.onOptimisticClick(predict:perform:)`** — applies a render-time prediction
  to the DOM in the same turn as the click, auto-confirms on the authoritative
  update, and rolls back to last-known-good after `optimisticSettleMs` (5s) if
  the server never confirms. predictions are render-time snapshots — use for
  value-independent transitions (reset, toggle-on, set).
- **`WebUIIcon` / `IconName`** — native svg iconography. `IconName` is a
  generated `CaseIterable` enum (618 glyphs from
  `designer/icons/icon-manifest.json`); `WebUIIcon` renders inline
  `<svg stroke="currentColor">` so coloring rides `ColorToken` via
  `.foregroundColor(_:)`. `IconSize` is `.small/.medium/.large/.extraLarge`
  (em multiples) or `.slot` (sized by the container's icon-slot css — used by
  alert/empty-state/tree/table). `WebUIIconCustom` sanitizes caller-supplied
  geometry. the emoji-based `icon: String` parameters are gone — the four
  migrated components take `IconName` (`IconName(emoji:)` bridges ~30 legacy
  glyphs). see `Documentation/ICONS.md`.
- **`Space`/`ColorToken`** — back `.padding(4)` and
  `.foregroundColor(.primary)` with `var(--space-4)` / `var(--color-primary-500)`
  references. `Space` is an integer step count (`ExpressibleByIntegerLiteral`),
  never a named case: `1` is `--space-1` = 4px, so `4` is 16px and `6` is 24px.
  the sheet declares thirteen steps (`0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20,
  24`); any other step renders as `calc(var(--space-1) * N)`. the same value types
  the layout doors — `VStack`/`HStack(spacing:)` and every padding modifier.
  every case resolves to a token in `design-system.css` (deployment-guarded).
- **fragment save/restore** — scroll position and non-form `[tabindex]` focus
  survive a patch alongside value/checked/caret for form controls.
- **`RegionPolicy`** — the differ's default is `.default` = `.elementID`
  identity, `.coarse` coverage, `.nearestTrackedAncestor` escalation
  (`Sources/WebUIServer/Patch.swift:725`); `.excludedFromDiff()` is a
  `View`/`ViewNode` modifier, not a policy method.
- **cascade layers** — the sheet ships inside `@layer webui, webui.utilities;`
  (declared in `design-system.css`), and the asset tool wraps the prepended
  `LayoutStyles` rules in `webui.utilities`. unlayered css outranks the framework
  by cascade origin, so an app overrides without specificity games and without
  `!important`; the theme sheet stays *unlayered* for the same reason (a scheme
  must outrank the base sheet's tokens). pinned structurally by
  `Tests/WebUITests/CascadeLayerTests.swift` and in a real browser by
  `designer/browser-smoke.mjs`.
- **dark selector is dual** — the sheet carries `[data-theme="dark"]` rules and
  the system-scheme block `@media (prefers-color-scheme: dark)` on
  `:root:not([data-theme="light"])` (`designer/assets/design-system.css:7873`);
  both paths must stay in sync.
- **inline scripts need their nonce in the csp** — `HTMLDocument` emits the
  pre-paint theme prelude inline, so the served default policy carries the render
  nonce (`ClientBoot.csp(nonce:)`); a host policy that names no `'nonce-…'` source
  suppresses the prelude with a warning instead of shipping a script the browser
  refuses.
- **RenderContext** — `@TaskLocal` context for component ID generation and
  handler registration. must be set before rendering.
- **HTMLDocument** — assembles complete HTML with auto-generated CSP and nonce.
- **ObserverList** — thread-safe collection of Observable conformers. max 100
  observers by default.
- **CSRFProtection** — stateless HMAC-SHA256 tokens. no server-side storage.

### asset embedding

CSS and JS assets live in `designer/assets/` (the design system's working
directory). the `WebUIBuildPlugin` build tool plugin reads them and generates
`Assets+Generated.swift` during every build (embedded into the `WebUI`
target), plus `DesignTokens+Generated.swift` (the generated `DesignToken`
vocabulary, embedded into `WebUIDesignSystem`). the generated files land
under `.build/` (gitignored).

to update assets:
1. edit the `.css` or `.js` file in `designer/assets/`
2. run `swift build` — the plugin regenerates the Swift file automatically

the designer's live preview is `designer/previews/designer-preview.html`, which
links `designer/assets/design-system.css` directly, so it reflects edits
instantly in the browser with no build step.

`designer/previews/showcase.html` is a generated artifact — a compiled snapshot
of the showcase page (Swift sources + embedded assets). it is not hand-edited.
regenerate it with `swift package plugin showcase --allow-writing-to-package-directory`.

### security invariants

these must never be weakened:

1. **CSP with nonces** — every HTML document gets a unique nonce. all inline
   `<script>` tags include `nonce="..."`. default CSP covers script-src,
   style-src, img-src, connect-src.
2. **URL sanitization** — `sanitizeURL()` blocks `javascript:`, `data:`,
   `vbscript:` protocols. applied to Link, Image, Form, Router.
3. **HTML sanitization** — the runtime parses each fragment into a detached
   DOM subtree (the target element as parse context, so table fragments
   survive), then strips `<script>` elements, `on*` event-handler attributes,
   and unsafe `href`/`src`/`action`/`formaction`/`xlink:href` values on the
   real nodes — the parser itself resolves character references and attribute
   quoting, so entity- and whitespace-obfuscated `javascript:` schemes cannot
   ride into the DOM.
4. **Prototype pollution protection** — `State.set()` rejects `__proto__`,
   `constructor`, `prototype` keys.
5. **Attribute escaping** — `htmlEscape()` on all attribute keys and values
   the framework emits: modifier attributes and primitive `id`/`class`/`name`/
   `for`/`data-status`/`method` parameters and every `aria-*`/`role` emission
   (the chart empty-state figure included) alike. icon `aria-label`/`class`/
   `data-icon` included.
6. **CSRF tokens** — `CSRFProtection` with HMAC-SHA256 stateless tokens. secret
   and token minting fail loudly (`throws`) on entropy or hmac failure — no prng
   fallback, and `validate` returns `false` on signing failure (never co-signs an
   empty signature). pre-auth login tokens are single-use via `SingleUseTokenStore`,
   which budgets unsubmitted tokens per issuer key (`maxOutstandingPerKey`,
   default 5) so one caller cannot stockpile tokens and flood the store.
7. **Thread safety** — `Mutex` (Swift `Synchronization`) on all EventRouter.State
   and ObserverList mutations.
8. **Growth caps** — EventRouter.maxHandlers (10K) and ObserverList.maxObservers
   (100).
9. **SVG icon sanitization** — `IconSanitizer.sanitize()` is a parse-and-reemit
   allowlist, not a regex denylist: only geometry elements (`path`/`line`/
   `circle`/`rect`/`polyline`/`polygon`/`ellipse`) and geometry/stroke/fill
   presentation attributes re-emit, self-closing and html-escaped — `script`,
   `foreignObject`, url-bearing attributes, and `on*` handlers are absent from
   the allowlist by construction, so whitespace- and entity-obfuscated
   `javascript:`/`data:` schemes cannot ride into any `WebUIIconCustom` body.
10. **Bounded wire parsing** — `JSONValue.parse` caps container nesting at 128
    (`JSONError.nestingTooDeep`). an adversarial websocket frame — probe-verified
    to stack-overflow the parser at ~5k depth inside NIO's 16 kb frame budget —
    throws, never crashes.
11. **Websocket render binding** — pages mint a per-render token
    (`RuntimeConfig.renderToken`) and every `event`/`ping` echoes it; a server
    that mints tokens routes each message against the session's current render
    tokens and closes the socket on unknown/missing ones. a stale page from a
    different (or former) session can never drive another user's router.
    `WebUIServerConfig.requireRenderToken` defaults `true`; a 1.x host opts out
    with `false`.
12. **Upgrade session gate** — `WebUIServerConfig.requireSessionAtUpgrade`
    defaults `false` in raw config; `AuthenticatedHostService` sets it `true`
    beside its authorizer, declining an unauthenticated `GET /ws` at accept time
    with `403 text/plain; charset=utf-8` and `Connection: close`.

## common workflows

### adding a new primitive view

1. add the struct conforming to `View` in `Sources/WebUIWire/Primitives.swift`
   (or its `Primitives+InputsMedia.swift` / `Primitives+StructureForms.swift` siblings)
2. add any modifier methods in `Sources/WebUI/Modifiers.swift` (or its
   `Modifiers+Events.swift` / `Modifiers+Controls.swift` siblings)
3. add tests in `Tests/WebUITests/`
4. update `Documentation/API.md` with the new type and parameters
5. run `swift test` to verify

### adding a new design system component

1. add the component struct in `Sources/WebUIDesignSystem/WebUIComponents.swift`
   (or its `+CardBadge` / `+StatPagination` / `+Table` / `+ToastOverlay` siblings)
2. add CSS classes in `designer/assets/design-system.css`
3. add tests in `Tests/WebUITests/`
4. update `Documentation/DESIGN_SYSTEM.md` with the new component
5. run `swift build` (plugin regenerates assets) then `swift test`
6. run `swift package --disable-sandbox plugin gate fullstack-smoke` to prove the
   component deploys and interacts live

### regenerating the showcase artifact

1. run `swift package plugin showcase --allow-writing-to-package-directory`
2. review `designer/previews/showcase.html` in a browser

`ShowcaseWiringTests` pins the runtime-less `ShowcasePage` snapshot at 172,736
bytes (`showcaseBytePin`, not the styled artifact): a page change updates the
pin, a style-only change moves only `designer/previews/showcase.html`.

### adding a new icon

1. add the icon object to `designer/icons/icon-manifest.json` (name, category,
   title, tags, viewBox, and the inner svg elements — real 24-grid geometry
   from a licensed stroke set)
2. `swift run WebUITool icons lint --manifest designer/icons/icon-manifest.json`
   (validates the element whitelist, self-closing tags, and on-grid bounds)
3. `swift build` — `WebUIBuildPlugin` regenerates `IconLibrary.swift`; the new
   case is on `IconName`
4. add/extend tests in `Tests/WebUITests/IconTests.swift` (the catalog-integrity
   suite asserts case count == manifest icon count)
5. `swift run WebUITool icons render-preview --manifest designer/icons/icon-manifest.json --output designer/previews/icons-preview.html`
   and review in a browser (light + dark)

see `Documentation/ICONS.md` for the full guide.

### verifying a change end-to-end

```bash
swift build
swift test                                  # 5,978 @Test lines / 5,977 executed tests (six test-target runs) — read the run's own summary
swift package plugin budget                 # shipped-surface ceilings: kernel/sheet/shell/islands + whole-js aggregate
swift package --disable-sandbox plugin gate smoke
swift package --disable-sandbox plugin gate fullstack-smoke
# the other island artifacts for the gates that read them (the chart artifact is vended
# and served through FrameworkIslands — no wasm build needed for chart probes):
#   swift package --disable-sandbox plugin wasm-island --product WebUIValidateIsland
#   swift package --disable-sandbox plugin wasm-island --product WebUIWidthProbeIsland
#   swift package --disable-sandbox plugin wasm-island --all
node designer/browser-smoke.mjs             # requires node + playwright (chromium); the island probes read the prebuilt .wasm
node designer/showcase-ws-smoke.mjs         # stable-id dispatch gate (raw client)
node designer/blocks-sweep.mjs              # every block at 320/768/1440, both themes, no overflow
node designer/chart-mobile-audit.mjs        # chart text >= 11px, six viewports x both themes
node designer/rtl-audit.mjs                 # both directions x both themes x three widths
node designer/shutdown-gate.mjs             # a server with a page connected exits on SIGTERM (no orphans)
node designer/acceptance-demo.mjs           # dashboard + click round-trip + form POST + file upload
node designer/event-deck-probe.mjs          # every deck event, real browser + own socket
node designer/a11y-audit.mjs                # the six-rule accessibility gate (raw http)
node designer/cascade-probe.mjs             # host StyleSheet wins by cascade origin
node designer/theme-default-probe.mjs       # typed-theme contract on computed style
node designer/engine-theme-default-probe.mjs # engine theme-default contract
node designer/kernel-freeze-probe.mjs       # served kernel == recomputed minified kernel; retired partial route 404s
node designer/https-default-ws-probe.mjs    # default config (no wsUrl) over https://webui.test: wss upgrade 101 + connected engine; throwing WebSocket does not abort init
node designer/morph-probe.mjs               # clean-morph matrix, controlKey ladder, sanitizer strip during morph
node designer/fragment-restore-probe.mjs    # scroll/focus/form state across a patch; dialog/popover Escape; forced fallbacks
node designer/overlay-positioning-probe.mjs # native CSS anchor + frozen fallback driver, 375/1280
node designer/behaviour-probe.mjs           # the served-page behaviour matrix
node designer/dialog-probe.mjs              # native <dialog> bridge
node designer/keyboard-toast-probe.mjs      # keyboard + toast contracts
node designer/engine-contract-probe.mjs     # the engine theme/contract probe (1 known dark-mode red)
node designer/sanitizer-probe.mjs           # fragment sanitizer hostile corpus, chromium+webkit
node designer/runtime-bounds-probe.mjs      # decoder bounds, worker OPFS error replies
node designer/dom-apply-scope-probe.mjs     # dom_apply region scope, foreign nested region refusal
node designer/opfs-trim-probe.mjs           # worker trim/LRU/rebuild, put temp+rename, IDB byte log
node designer/bundle-probe.mjs              # island bundle loader + shadow resolution, chromium+webkit
node designer/shell-offline-probe.mjs       # offline shell/cache/stamp
node designer/engine-shard-smoke.mjs        # core-only + core+shards install
node designer/engine-load-smoke.mjs         # kernel evaluates, init + destroy
swift run WebUIShowcase --generate /tmp/showcase.html && wc -c < /tmp/showcase.html   # 181995
```

the dispatch gate exists because the other gates cannot see this failure: `smoke`
checks served bytes, `fullstack-smoke` drives the *smoke* page, and the unit pins count
handler registrations without ever dispatching one. `showcase-ws-smoke` spawns
`WebUIShowcaseServer`, clicks a stable-id control (e.g. a table sort header wired through
`WebUITable`'s typed `.onSort` door) in a real browser, captures the websocket frames and requires both the outbound
`event` and an inbound `update`. a click that sends but never receives is exactly the
class of break that shipped invisibly on :9092.

**this gate is GREEN, and it is the honest observer the earlier revision lacked.** it is
a *raw* client: it fetches the page over HTTP, reads the stable control ids out of the
served markup, connects its own socket and asserts a non-empty `update` reply — no browser,
no page patching, nothing inferred. first green run: 27 stable-id controls, all three probed
sort headers answered with one fragment each.

**what it corrected:** an earlier browser-based revision of this gate, which captured frames
by patching `WebSocket` *inside the page*, reported "sent but never answered" for every
probe. that was an instrument artifact (the engine assigns `onmessage` on the instance at
connect time, so a post-load hook is blind; a pre-boot hook perturbs the page). the server
had been answering correctly the whole time. lesson recorded in
`.hermes/plans/2026-09-26_094442-verification-rearchitecture.md`: never patch the runtime you
are measuring, and make every probe assert its own preconditions.

### fixing a security issue

1. fix in the appropriate source file
2. add a test that proves the fix (e.g., XSS payload that now produces safe output)
3. run `swift test` to verify
4. update `Documentation/ARCHITECTURE.md` security table if adding a new mitigation
5. explain the fix inline with a `//` comment where it helps, and update the
   appropriate `Documentation/*.md` file when the change affects documented
   behavior

## pitfalls

- **new files inside a target's source dir warn on every build.** swiftpm reports
  `found 1 file(s) which are unhandled; explicitly declare them as resources or exclude
  from the target`. for a test fixture (e.g. `Tests/WebUITests/orphan-class-baseline.txt`)
  declare it in the target's `resources: [.copy("…")]` and read it via `Bundle.module`
  (keep a package-root-relative fallback for runners that don't vend the bundle). a file
  placed *outside* every target dir — like `designer/url-payloads.json` — needs neither.
- **generated files** are auto-generated and live under `.build/` (gitignored):
  `Assets+Generated.swift` (the `WebUI` target's embedded assets), `IconLibrary.swift`
  (the `WebUI` target's icon catalog), and `DesignTokens+Generated.swift`
  (the `WebUIDesignSystem` target's token vocabulary). to inspect one, run
  `swift build` first then look in
  `.build/plugins/outputs/no-webui/<Target>/destination/<Plugin>/<file>`.
  none is hand-edited.
- **Plugin failures** — if `swift build` fails with a plugin error, check that
  `designer/assets/` exists and contains both `design-system.css`
  and `webui-kernel.js`. if those files are deleted/renamed the build still
  succeeds (the plugin warns and returns no commands) — the server then embeds
  empty assets.
- **bind() is sandbox-denied** — `serve`/`smoke`/`fullstack-smoke` must run with
  `--disable-sandbox`. without it the child server fails to bind and the plugin
  reports `server did not become ready — run with --disable-sandbox`.
- **the `.build` lock** — a running plugin (e.g. `serve`) blocks every other
  `swift package` command until it exits. never launch a gate while `serve` is up.
- **island code is foundation-free; rawdog is opt-in.** `WebUIWire`,
  `WebUIClientRuntime`, and every capability target build for wasm32-wasi: no
  Foundation, and no swift-log (the host modules `WebUI`/`WebUIServer` link it).
  rawdog 22.1 builds for embedded wasm, so a fixed-layout `@RAW_staticbuff` type
  satisfies the payload pair through `RAWIslandPayload` in `WebUIWire` (string
  islands link no rawdog code); variable-length payloads still hand-roll the pair.
- **the embedded unicode tables are a target linker setting, not a global flag.**
  `WebUIClientRuntime` declares `swiftUnicodeDataTables` `.when(platforms: [.wasi])`.
  never move that back into the plugin's `-Xswiftc` arguments: a global flag also lands
  on the host link of any macro target in the graph (rawdog's `RAW_macros`), where ld
  rejects the wasm archive with `not a mach-o file`.
- **the island gate is `plugin wasm-island`, and it fails the build.** before the
  cross-build it checks the dependency graph (capability targets are leaves, a product
  owns at most one capability, shared targets never depend on a capability); after it,
  the unstripped artifact's symbols must be shared or in the product's own closure, and
  the shipped artifact's exports must equal the canonical wire set plus the product's
  own `@_expose` names. a new capability target is covered automatically — do not add
  exceptions. a consumer package invokes the verb through the dependency graph;
  attaching a command plugin to a target via `plugins:` is planned as a build tool and
  fails.
- **smoke pins the interactive count** — the smoke gate asserts exactly 45
  `data-component-id` attributes on the smoke page
  (`WebUIGatePlugin.swift`: `interactiveCount == 45`): 3 counter + 2 progress +
  1 echo, 1 column menu, 1 table root binding (the table dispatches its
  sorted/selected/expanded controls through the root), 1 inline `<svg>` control
  (`smoke-svg-control`, the WS SVG click-routing witness — the chart itself is a
  default island and no longer routes bars), 1 upload form, 1 island re-render
  control, plus the glove-API section's 3 calendar header nav buttons
  (prev/next/today), 1 tappable stat card, 1 styled `.control` reset and 1
  header-bearing drop zone = 17 routed components, plus 28 wired calendar day
  buttons (4 weeks × 7) = 45. that breakdown is a sentence
  and sentences rot — count them off the served page before changing anything:
  `curl -s http://127.0.0.1:9123/ | grep -o 'data-component-id=' | wc -l`.
  adding or removing
  an interactive component there means updating the expected count in
  `WebUIGatePlugin.swift` (the fullstack driver's `>=6` check is tolerant).
  the same page is what `browser-smoke` drives for optimistic + scroll
  survival, so keep those probes' target ids consistent with the page.
- **`SWIFT_BIN` for `plugin wasm-island` through the swiftly shim** — when
  `swift package` runs via `~/.swiftly/bin/swift`, the shim exports
  `SWIFTLY_PROXY_IN_PROGRESS` and the plugin's own `swift` spawn fails with
  `Circular swiftly proxy invocation`; set
  `SWIFT_BIN=$HOME/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin/swift`
  (the plugin's documented override) so the verb resolves that toolchain for
  the build and `swift sdk list`.
- **showcase permission** — the `showcase` verb declares
  `writeToPackageDirectory`; every invocation needs the approval flag
  (`--allow-writing-to-package-directory`), even with `--output /tmp/...`.
- **stale `-tool` binaries** — when an executable target is also a plugin tool
  dependency, `swift build --target` refreshes
  `.build/<triple>/debug/<Name>-tool`, not `.build/debug/<Name>`. a fresh clone
  (no `.build`) has no staleness: the first plugin invocation cold-builds and
  serves byte-fresh sources.
- **`Logger.Message` type** — swift-log's `Logger` methods take `Logger.Message`,
  not `String`. string concatenation with `+` doesn't produce `Logger.Message`.
  use string interpolation or a single string literal.
- **`@unchecked Sendable`** — retired for the lock layer: `EventRouter.State`,
  `ObserverList`, `AsyncSemaphore`, `LoginThrottle`, and the example state
  classes are Mutex-backed and now declare plain `Sendable`. `@unchecked` should
  still be avoided unless the class genuinely cannot prove Sendability; prefer
  `Synchronization.Mutex` with a `Sendable` payload so the lock is the
  synchronization mechanism and the type system sees real Sendability.
- **`#if DEBUG`** — avoid for security-relevant warnings. use unconditional
  `Logger.warning()` instead so production builds also see the warning.
- **`defer { txnAbort }` after `txnCommit`** — aborting a committed LMDB
  transaction crashes with SIGTRAP. not applicable here (no LMDB), but worth
  noting for future database work.

## related projects

- `swift-mcp` — MCP server framework for Swift (macros, Service Lifecycle)
- `rawdog` — lean binary encode/decode (alignment, endianness)

## shipped agent skills (deliverable)

This repo ships two Hermes agent skills and a `Makefile` installer that deploys
them into an active Hermes profile's skill library:

- `no-webui` (`./SKILL.md`) — the public-API consumer skill for composing web
  UIs in Swift with this framework.
- `webui-design-system` (`skills/webui-design-system/`) — the consumer-facing
  companion (design-system components, tokens/theming, interactivity, serving,
  verification, gotchas). Maintainer-only framework work is deliberately
  excluded and lives in this file + `Documentation/*`.

Install / remove both into the browser-dev profile (or `PROFILE=<name>`):

```bash
make install-skill                 # validate + install both (non-interactive)
make install-skill INTERACTIVE=1   # prompt for root/profile/category
make uninstall-skill               # remove both
make skill-info                    # show defaults / targets
```

overrides: `PROFILE`, `HERMES_ROOT`, `FORCE=1` (overwrite existing installs).
Skills are discovered at a fresh agent session, so a newly installed skill
appears in a new session, not the running one.
