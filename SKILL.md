---
name: no-webui
description: Work on the no-webui framework itself (maintainer) — repo layout, the WebApp serving door, swift build/test, the command-plugin verbs (dev/gate/showcase/budget/wasm-island), asset embedding + icon pipeline, generated files, security invariants, house style, and maintainer pitfalls. For building an APP that uses the public API, load webui-design-system instead.
version: 1.8.0
author: Tanner D'silva, Hermes Agent
license: MIT
platforms: [macos]
metadata:
  hermes:
    tags: [no-webui, swiftui-for-web, webui, swift, design-system, maintainer, internal]
    related_skills: [webui-design-system, agent-chat-ui]
---

# no-webui — developing the framework (maintainer)

this skill is for **working on the no-webui Swift package itself**: building it,
running its gates, editing its designer assets/icons, and fixing the framework.
if you are building an **app** that composes no-webui's public API (an agent
host, a dashboard, a demo), load **`webui-design-system`** — this is the
internal skill, and the consumer-facing guidance lives there (plus the repo's
`AGENTS.md` and `Documentation/*`, which are canonical).

## Current release — 16.0.0 (chart islands as presumed default)

16.0.0 is the breaking major that makes the `chart` capability island the only
chart backend and vends its artifact in the framework; the full entry is
`CHANGELOG.md`. the short list a maintainer needs:

- **chart is island-by-default:** `Chart` mounts `IslandView<ChartIsland>`
  (resizable at every measured container width, client-local mark selection
  on); `.chartStatic(_:)` renders only the inline-SVG figure;
  `.chartInteractive(_:)` toggles selection on the resizable mount;
  `.chartMarkHook(_:)` names marks (`data-testid="<hook>-<label>"`, carried in
  the WUI1 v2 frame). the server-routed chart selection doors and the dual
  backend were retired; `Sources/WebUIChart/Chart.swift` drops 380 → 188 LOC.
  `Documentation/MIGRATION_NEXT.md` §16.0 is the old → new index.
- **chart grammar (WUI1 v2):** `ChartMarkHit.axis`, `ChartConfig.markHook`,
  `enablesIslandSelection` defaulting `true`, `ChartIsland.schemaVersion == 2`,
  `ChartIslandState.selection`, two-part `ChartIslandAction(axis:category:)`
  (`chart-select~<x|y>~<category>`), `chart__mark--selected` across every mark
  family, axis-aware `chart__selection` band, dynamic banded-y label gutter
  (capped at 42% of width), anonymous hits (`markID == ""`).
- **vended artifact:** `designer/assets/islands/webui-chart.wasm.gz` +
  `manifest.json` are checked in; `WebUIBuildPlugin` → `WebUITool assets
  --framework-islands-dir` emits `FrameworkIslands+Generated.swift` in `WebUI`;
  `WebUIDocument.folding` resolves hashed urls through `FrameworkIslands.urls`;
  `WebUIServerConfig.includeFrameworkIslands` (default `true`) serves
  `devIslandDirectory > hostAssets > frameworkIslands` and precaches the hashed
  route; `plugin wasm-island` syncs the checked-in `.gz`/manifest inside
  `no-webui`. chart 663,773 B stripped / 254,268 gz / ceiling 670,500.
- **CSP + manifest:** `CSPSource.wasmUnsafeEval` + `render(nonce:wasm:)` (typed
  HTMLDocument auto-folds `'wasm-unsafe-eval'` when the body declares wasm);
  `DocumentManifest.withoutStyles()`; `WebUIDocument.themeStylesheet(_:includesAppStyles:)`
  + `.inlineHarvestedStyles(_:)`; `HostedDocument` warns on a hosted island body
  with an empty manifest.
- **WS navigate guard:** `DocumentHeadEnvelope` per session; a `navigate` across
  a capability / `.islands` shard / wasm-CSP boundary answers
  `.redirect(url:, replace: false)`.
- **css:** `[data-webui-island] { min-width: 0; max-width: 100% }` and
  `.island-chart { width: 100%; min-width: 0 }` inside `@layer webui`
  (`SheetClass.islandChart`; 1,505 tokens / 1,517 classes).
- **budgets:** sheet 255,749 / 38,388 / 30,716 ≤ 258,400 / 38,800 / 31,100;
  island floor 310,907 ≤ 314,100; page shard maxima 38,718 / 7,719 / 6,786;
  showcase shard ceiling 100,000; consumer shard 40,458 ≤ 40,900; all nine
  island/bundle artifacts re-pinned (workspaces 624,400, editor 660,400, smoke
  bundle 475,501 → 480,300).
- **smoke/showcase:** smoke interactive count 45 (17 routed + 28 day buttons;
  inline `<svg>` control replaced the 6 routed chart bars); `showcaseBytePin`
  187,888.

## Previous release — 15.2.0 (board & schedule primitives)

15.2.0 is an additive minor in four slices — wire/date, calendar, gantt and
kanban; the full entry is `CHANGELOG.md`. the short list a maintainer needs:

- **wire/date:** `CalendarDate` (`Sources/WebUIWire/CalendarDate.swift`) — the
  Foundation-free, wasm-clean proleptic-gregorian civil date stored as
  `daysSinceEpoch` (1970-01-01 = 0; band 0000...9999). Failable
  `init?(year:month:day:)`, `init?(isoString:)` (strict `YYYY-MM-DD`),
  `init?(daysSinceEpoch:)`; `.epoch`, `year`/`month`/`day`, `weekday`
  (`0` = Sunday), `isLeapYear(_:)`, `daysInMonth(_:year:)`, `days(to:)`,
  `addingDays(_:)`, `isoString`/`description`, `Comparable`.
  `WebUIExtrasData.swift` splits mechanically into `WebUICalendar.swift`,
  `WebUIGantt.swift` and `WebUIKanban.swift` (no API change; the hidden
  `ElementID` salts for kanban's `order`/`cards` inputs are pinned to the old
  `WebUIExtrasData.swift` lines so the split does not drift pinned bytes).
- **calendar:** `WebUICalendar.MonthAnchor` (`init?(date:)`,
  `init?(year:month:)`; `firstDay`, `year`, `month`, `dayCount`, `isoString`,
  `date(_:)`, `contains(_:)`, `addingMonths(_:)`, `previous`/`next`, `dates`,
  `leadingBlankDays`), `Day.date: CalendarDate?` (renders
  `data-date="YYYY-MM-DD"`), the `(Day, Int)` `onSelectDay:` door and
  `WebUICalendar(anchor:month:weekdays:days:id:onChange:showNavigation:onNavigate:onSelectDay:)`.
  the original `(Int, Day)` door and `init(month:…)` are preserved.
- **gantt:** `WebUIGantt.Range(start:end:)` (`days`, `dayCount`, `isoString`,
  `contains(_:)`, `clamped(_:)`, `percent(of:)`), date-bearing
  `Bar(_:start:end:state:)` (`dates`, `percents(in:)`, `plannedPace(on:)`),
  `WebUIGantt(rows:range:today:)`, `todayPercent`, `plannedPace(of:)` and the
  `gantt__today` marker row (rendered when `range` and `today` are set). the
  `0...100` percent `Bar(_:start:span:state:)` init and bytes are preserved.
- **kanban:** `WebUIKanban.MoveIntent` (`cardID`, `fromColumnID`,
  `toColumnID`, `reason` defaulting to `"move-menu"`), `MoveHandler` and
  `onMove(_:)` — each card renders a built-in keyboard Move menu (native
  `<details>` over the sheet's `menu`/`menu__panel`/`menu__item`/`button`/
  `button--ghost` classes, one wired entry per other column, 44 px targets, no
  new JS/CSS) while `onReorder` drag-and-drop keeps working.

## Previous release — 15.1.0 (additive core + design-system ergonomics)

15.1.0 is an additive minor in four slices — wire/state, theme/styles, nav/toc
and components; the full entry is `CHANGELOG.md`. the short list a maintainer
needs:

- **wire/state:** `FieldScope` (UTF-8 byte-loop prefix match) with
  `FieldValues.clear(scope:)`, `FieldValues[bool:]` and `FieldValues[raw:]`;
  `RouteValue: RoutePath` (`init?(params:)`, `match(path:)` with the traversal
  guard); `Button` `outcome:` inits; `Input`/`TextArea`/`Select` draft-binding
  and `outcome:` doors plus `Input` `class:`/`ariaLabel:`/`style:` slots;
  `Select.noRestore()`; `StateBinding.fieldBinding(_:)`.
- **theme/styles:** `ThemeSheetCompression` (`.none`/`.minified`/`.lightDark`),
  `WebUITheme.stylesheet(scope:compression:)`, `ThemeSheet` `compression:`;
  `Style.merged(with:)`, `Style.shrinkSafe`; `StyleDecl` `.order`,
  `.appearance`, `.gridColumn`, `.gridRow`, `.columns`, `.colorScheme` with
  `AppearanceValue`/`ColorSchemeValue`/`GridLineValue`.
- **nav/toc:** `WebUISidebarSection` + grouped sidebar with
  `aria-current="page"`; `WebUIBottomNav.Landmark` (`.nav`/`.group`),
  `Item.href`, `aria-current`; `WebUIEmptyState(linkAction:)`;
  `ScrollspyAnchor`, `WebUIToc(title:anchors:active:)`, `View.scrollSection(_:)`.
- **components:** `WebUICard` `headingLevel:`/`lead:`; `DisclosureGroup`
  `summaryClass:`/`contentClass:`/`.onToggle(_:)`; `TextEditor` `name`,
  `ariaLabel`, `class`, `autogrow`; `WebUIStatCard` `selected:`/typed `Trend`/
  single-target door and `WebUIStatStrip`; new `WebUIFacetFilterBar.swift`
  (`FilterFacet`, `FacetFilterBar`) and `WebUISectionList.swift`
  (`WebUISectionList`).

## Earlier release — 15.0.0 (three-lens hardening, surface slimming, decomposition)

15.0.0 is the breaking major of the three-lens program; the full entry is
`CHANGELOG.md` and the run record is `.hermes/runs/20261229-three-lens-hardening/`.
the short list a maintainer needs:

- **breaking — seven dead public doors removed:** `HTMLDocument.scripts` /
  `WebUIDocument.scripts(_:)`, `devMode` / `.devMode(_:)`, `HMACSHA256`,
  `TypedIslandEntry`, the `WebUIServer.Render` typealias,
  `WebUIServerConfig.maxRoomCacheBytes`, and `WebUIAuth/Cookie.swift`
  (`HTTPCookie` lives in `WebUIWire/HTTPCookie.swift`).
- **breaking — 37 `Behavior *Attribute` twin structs folded onto the `Behavior`
  types**, which now conform to `AttributeRepresentable` directly
  (`extension Behavior where Self: AttributeRepresentable { public func attribute() -> Self { self } }`).
  one type per behavior; `Behavior.serializedAttribute` is `@_disfavoredOverload`
  so a self-conforming behavior's attribute door wins the tie. 8 non-register
  `AttributeRepresentable` twins outside `BehaviorPrimitives.swift` remain.
- **breaking — internal-only seams demoted** to `package` / `internal`: 6 in
  `WebUIBlocks`, 11 in `WebUIProbe`, 9 in `WebUIBuild`, `BundleRegistry`'s
  String-keyed overloads, `ChartSpec(title:values:)`, `IslandEntry`'s WASI
  hooks, 9 server seams (`ArenaDiffer`, `MarkupScanProbe`, `PageDiffer`,
  `PageSubscription`, `AcceptEncoding`, `ContentEncoding`,
  `BuildStampHandshake`, `ShardGuard`, `RouteBuilder`), and
  `WebUIWorkspaces.MarkKey`. six `WebUIWorkspaces` helpers stayed public because
  surviving public signatures name them: `ResolvedComment`, `CommentStatus`,
  `DocSelectionState`, `SheetStats`, `UnaryOperator`, `BinaryOperator`.
- **frozen surface 12,257 symbols across 13 modules** (was 12,542; −285,
  −2.3%; `Documentation/frozen-surface.symbols`, re-measured 2026-12-29).
  `Documentation/promised-surface.txt` names the 247 semver-promised top-level
  types asserted by `PromisedSurfaceTests`; compile-time API pins now cover all
  13 pinned modules (`APISurfaceTests`, `ExpandedAPISurfacePinTests`,
  `HostAPISurfacePinTests`, `CanvasSyncAPISurfacePinTests`), and
  `FrozenSurfaceTests` rejects duplicate lines and header/count drift.
- **hardening —** formula parser/evaluator depth cap 128
  (`FormulaSyntax.maxDepth`) plus an `LWWMap` tombstone tie-break; `WebUIServer`
  is a `Service` (a `ServiceGroup` can host it directly; `WebUIServerService`
  remains); island math deduped onto `WebUIMath.arcTangent2` and `.trap` sites
  gated behind `#if DEBUG || WEBUI_FAULT_INJECTION`; `StyleDecl` Decl/embedded
  parity pins; JSONValue serialization depth bound; Argon2id PHC bounds,
  `PasskeyCredentialStore.insertIfAbsent` (closes the passkey TOCTOU) and logout
  token consume; HTML escaping for `<html lang>`, markdown URLs, `attrIf` and
  `inlineSVG`; `ResolvedChart.droppedMarkCount`; the strict-mode test switch
  (`WEBUI_STRICT_TESTS=1`) turns every availability skip guard into a failing
  test.
- **decomposition — 947 Swift files** (441 Sources / 490 Tests / 16 Plugins; was
  882). the 16 monoliths split at `// MARK:` boundaries:
  `WebUIServer.swift` → `WebUIServer+{CachedAssets,OutboundRing,ConnectedPages,InboundParts,Runner}.swift`;
  `StyleDecl.swift` → `+Vocabularies/+Composites/+Factories/+Embedded.swift`;
  `RenderArena.swift` → `+Construction/+Rendering/+ScopesAndWiring.swift`;
  `BehaviorPrimitives.swift` → `+FocusDismiss/+Interactive.swift`;
  `StyleScopeMacro.swift` → `+Sheet/+DeclFold/+Tables.swift`;
  `WebUIComponents.swift` → `+CardBadge/+StatPagination/+Table/+ToastOverlay.swift`;
  `Modifiers.swift` → `+Events/+Controls.swift`;
  `Primitives.swift` → `+InputsMedia/+StructureForms.swift`;
  `ShowcasePage.swift` → `+Navigation/+Sections.swift`;
  `ChartLayout.swift` → `+AxesTicks/+Cartesian/+PolarRadarRadial.swift`;
  `CanvaWorkspace.swift` → `+Interaction/+RenderExport.swift`;
  `Editing.swift` → `+Operations/+SelectionAndUndo.swift`; the plugins, the
  asset tool and the kernel-freeze files split too. largest Swift file: 1,797
  lines (`Tests/WebUITests/SmokeTests.swift`); the largest production `Sources/`
  file is 1,420 (`WebUIDesignSystem/SwiftUIControlsBridge.swift`) — the 1,789-line
  `Sources/WebUISmokeTest/BehaviourFixturePage.swift` is a fixture.
- **budgets —** whole-JS aggregate 303,623 / 84,677 / 74,435 B ≤ 306,700 / 85,600
  / 75,200 (15 members + a 508 B installer); kernel-freeze fold 302,791 / 84,412
  / 74,199 ≤ 305,900 / 85,300 / 75,000 (15 roles); sheet 255,749 / 38,388 /
  30,716 ≤ 258,400 / 38,800 / 31,100; kernel 116,505 / 30,059 / 26,107 ≤ 117,700
  / 30,400 / 26,400; island floor 310,907 ≤ 314,100; `budget --strict` PASS.
- **verification —** 5,977 executed tests / 6 target runs / 0 failures under
  `WEBUI_STRICT_TESTS=1` (5,978 `@Test` lines); known-red release-ladder gates
  2 → 0 (browser-smoke 116/0, engine-contract 96/0); the 62 `designer/*.mjs`
  scripts are catalogued in `designer/README.md` in four tiers (15 release-gate
  probes, 24 domain/phase gates, 19 targeted feature probes, 4 preview/capture
  utilities), and the probe rung inside `gate release` runs the release-gate tier.
  new pin and coverage suites: `APISurfaceTests`, `ExpandedAPISurfacePinTests`,
  `PromisedSurfaceTests`, `EscapingAndMarkdownHardeningTests`, `SheetTableTests`.

## Repo layout (one Package.swift)

one manifest, **46 targets / 23 products** (18 `.target`, 14
`.executableTarget`, 6 `.testTarget`, 1 `.macro`, 7 `.plugin`; 23 products
including 15 libraries, 6 executables and 2 plugins). re-measure rather than
trust; the authoritative numbers come from the tool itself:

```bash
swift package describe --type json | python3 -c \
  'import json,sys,collections as c; d=json.load(sys.stdin); print(len(d["targets"]), "targets", len(d["products"]), "products"); print(c.Counter(t["type"] for t in d["targets"]))'
```

- **Library products (15):** `WebUI` (the core: view protocol, primitives,
  layouts, modifiers), `WebUIDesignSystem` (the nexus design system: 176
  `DesignToken` tokens and 98 public `WebUI*` structs), `WebUIChart`,
  `WebUIAuth`, `WebUIServer` (also hosts `WebApp` / `@WebSceneBuilder`),
  `WebUIHost` (the auth + server composition: `AuthenticatedHost`,
  `SessionPages`, `HostedDocument`), `WebUIBuild`, `WebUIBlocks`, `WebUIWire`
  (the foundation-free wire leaf — the shared core, the markup DSL, the
  attribute model, the island contract), `WebUICanvas`, `WebUICanvaWorkspace`,
  `WebUIWorkspaces`, `WebUISync`, `WebUIClientRuntime` (the wasi entry
  harness: island artifacts' shared `webui_*` export surface, not a monolith
  client), and `WebUIChartSpec` (the typed chart spec + `ChartIsland` shared by
  host and wasm artifact).
- **Executables (6 products):** `WebUIExample` (:9090 demo, `--auth` demo on
  :9091), `WebUIProbe` (`--styled` / `--cascade` / `--event-deck` / `bench`),
  `WebUIShowcase` (the static generator, `--serve` for the live server on
  :9092, `--block <name>` for one standalone block), `WebUISmokeTest` (the
  interactive page the smoke gates drive), `WebUISignatureIsland`, and
  `WebUISmokeBundle` (the in-repo `IslandBundle` fixture). the target
  list also carries the other island executables the `wasm-island` verb
  discovers by their `*Island` suffix (`WebUIChartIsland`, `WebUICounterIsland`,
  `WebUIEditorIsland`, `WebUICanvaWorkspaceIsland`, `WebUIValidateIsland`,
  `WebUIWidthProbeIsland`, `WebUIWorkspacesIsland`) plus `WebUITool` (the
  asset/icon/wasm tool the build plugins invoke).
- **Plugins (7 targets, 2 shipped as products):** build tools
  `WebUIBuildPlugin`, `WebUIEmbedPlugin`; command plugins `WebUIDevPlugin`,
  `WebUIGatePlugin`, `WebUIShowcasePlugin`, `WebUIBudgetPlugin`,
  `WebUIIslandPlugin`.
- **`designer/`** — the design system's working dir: `assets/design-system.css`
  + `assets/webui-kernel.js` (the single kernel source) and
  `assets/engine/features/*.js` (the client feature shards — three active, four
  deferred-live), `assets/engine/kernel-freeze.json` (the measured kernel-freeze
  manifest), `assets/client-features.txt` (client feature bits → `ClientFeatures`
  / `ClientAttribute`), `assets/page-scopes.txt` (per-page css scope pruning),
  `icons/icon-manifest.json`, `previews/` (regenerated artifacts), and the `*.mjs`
  node gates.

## Serve your page — WebApp and @WebSceneBuilder

`WebApp` is the declarative server door (`Sources/WebUIServer/WebApp.swift`,
`import WebUIServer`): a whole server as one value — a typed route table built
by the `@WebSceneBuilder` result builder — and `WebApp.main()` / `run()` hosts
it in one `ServiceGroup`. do not hand-roll a NIO pipeline; the framework wires
the listener, render tokens, build stamp and island capabilities for you.

```swift
import WebUI
import WebUIServer

private struct RootPath: StaticRoutePath { static let pattern: PathPattern = "/" }

private struct RootHomePage: WebPage {
    static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
        HTMLDocument(title: "home", body: { Raw(.trusted("<h1>home</h1>")) }, runtimeConfig: runtime)
    }
}

@main struct MyApp: WebApp {
    @WebSceneBuilder var body: [WebSceneItem] {
        WebSceneItem.page(RootPath.self, RootHomePage.self)
    }
}
```

- `WebSceneItem` is the route-table row: `.page(_:_:)`, `.stateful(_:_:store:document:)`
  / the node-preserving `.stateful` overload (`ViewSceneDocument`), `.island(_:_:page:)`,
  `.post(_:_:)`, `.upload(_:_:)`, `.sse(_:_:)`, `.responder(_:_:_:)`, `.routes(_:)`,
  and `.durable` (mounts the room services: WAL store, presence beacon, binary
  ingress). a stateful scene uses `SceneStatefulPage` (it has `init()`) and
  keeps one store + render loop per render session; pass `store: nil` for
  per-session state or a shared `Store` for a single-room demo.
- `WebApp` requirements: `configuration: WebUIServerConfig` (defaults to
  `WebUIServerConfig()`), `extraServices: [any Service]` (started before the
  listener and stopped after it), `maximumGracefulShutdownDuration` (default
  5 s), `configure(server:)` (wires the built server before it binds), and
  `body: [WebSceneItem]`; the protocol extension also carries `durableRoomID`
  (static, default `"app"`) and `roomStorageRoot` (default `.webui-rooms` in
  the working directory). a simple periodic task is
  `PeriodicService(every:clock:logger:_:)` rather than a hand-rolled loop; the
  dynamic door `PeriodicService(interval: { … })` asks the closure for the next
  interval before every sleep.
- `WebApp.main()` builds the plan, calls `configure(server:)`, then runs one
  `ServiceGroup` with SIGTERM/SIGINT graceful shutdown. cleanup belongs at the
  end of a service's `run()`, not in an ad-hoc `shutdown()`.

## Build & test

```bash
swift build                  # build-tool plugins regenerate the generated sources
swift test                   # the unit/contract gate (parallel is the default)
swift run WebUIExample       # example server on :9090
```

`swift test` runs in parallel by default and needs no serial flag (`--no-parallel`
is gone): the round-2 flake fix took the suite to 5/5 consecutive green runs under
plain parallel `swift test` (see `Documentation/MIGRATION_NEXT.md` §12). the one
residual is load-dependent — a timing-ratio assertion in `ArenaDepthTests` and an
occasional `WireSeamTests` failure under extreme parallel load; both re-run green
and neither is a suite dependency. put `PATH=$HOME/.swiftly/bin:$PATH` first: a
mismatched `swift-symbolgraph-extract` fails `FrozenSurfaceTests`.

**the test count is measured, never asserted.** re-count instead of trusting a
number in this file:

```bash
grep -rnE '@Test[[:space:]]*(\(|[A-Za-z_])' Tests/ | wc -l   # @Test DECLARATIONS
swift test 2>&1 | grep -oE 'Test run with [0-9]+ tests' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s"s executed"}'
```

the tree carried **5,978** `@Test` lines (`grep -rc '@Test' Tests/ |
awk -F: '{s+=$2} END {print s}'`) and **5,977** executed tests across six
test-target runs (316 + 4,206 + 640 + 139 + 321 + 355; `WEBUI_STRICT_TESTS=1`,
0 failures) when last counted (2026-12-31, 16.0.0) — the raw grep also matches one
prose comment (`CeremonyParityTests.swift`), so the recipe above excludes it
(5,977 declarations). the suite runs across six bundles; Swift Testing prints
one summary line per test target, so the second command sums six of them, and
the executed count is not 1:1 with the raw line count. quote either only with
the recipe, because it rots.

the wasm products need the official swift 6.4 wasm SDK via the **swiftly shim**
(the Xcode frontend cannot read the sdk's prebuilt modules and lacks
`swift-autolink-extract`). do *not* `source ~/.swiftly/env.sh` in a spawn
context — that is PATH-order-dependent; the `wasm-island` verb resolves the
toolchain itself. full stage map: `Documentation/ASSEMBLY.md`.

## Plugin verbs (command plugins)

there are **five custom verbs**, and the rest are *subcommands* of two of them.
SwiftPM's command capability carries exactly one verb per plugin and
`performCommand` never receives the invoking verb, so `dev` and `gate`
dispatch from their first argument.

| verb | run | what it does |
|---|---|---|
| `dev serve` | `swift package --disable-sandbox plugin dev serve [--port 9123]` | hosts the `WebUISmokeTest` server (Ctrl+C stops it) |
| `dev showcase-serve` | `swift package --disable-sandbox plugin dev showcase-serve [--port 9092]` | hosts the live swift-generated showcase |
| `dev probe` | `swift package plugin dev probe [port]` | connect-based port check (no sandbox flag) |
| `dev watch` | `swift package --disable-sandbox plugin dev watch [--port N] [--product P] [--scratch DIR] [--cycles N] [--interval-ms N] [--timeout S] [--islands none\|all\|Product,…] [--dry-run]` | rebuild-and-reload loop that keeps a server up across edits |
| `gate smoke` | `swift package --disable-sandbox plugin gate smoke` | self-contained gate: spawns the server, checks served-asset byte integrity + page signatures + CSP + the pinned interactive-component count, tears down |
| `gate fullstack-smoke` | `swift package --disable-sandbox plugin gate fullstack-smoke` | live WS round-trips (click/echo/redirect/optimistic) via a node driver |
| `gate release` | `swift package --disable-sandbox plugin gate release [--scratch .build/release-gate] [--dry-run]` | the whole release rung list (wasm-island --all → release build → budget → kernel freeze → probes → smoke → fullstack-smoke) in its own scratch root; the budget rung passes `--build-root <scratch> --strict` |
| `showcase` | `swift package plugin showcase --allow-writing-to-package-directory [--output <path>]` | regenerates `designer/previews/showcase.html` |
| `budget` | `swift package plugin budget [--build-root <dir>] [--strict]` | fails when any shipped surface (kernel, anchor fallback, design-system sheet, shell, worker, island/bundle artifact) or the whole-js aggregate (15 members + a 508 B installer, measured 303,623 raw / 84,677 gz / 74,435 br, pinned 306,700 raw / 85,600 gz / 75,200 br) exceeds its pinned size ceiling; `--build-root`/`WEBUI_BUDGET_BUILD_ROOT` name the scratch the build used, `--strict`/`WEBUI_BUDGET_STRICT=1` breaches on a missing or stale manifest. read-only, no sandbox flag; every pinned row follows the headroom policy `smallest hundred at or above max(measured+100, ceil(1%))` (the single-bundle union ceiling is the one waived row, bounded by its round bound) and the plugin enforces the equality on every measured row |
| `wasm-island` | `swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--bundle \| --no-bundles] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]... [--unicode-free <Product>]... [--no-unicode-free]` | cross-builds island products with the wasm SDK into `.build/wasm-island-scratch/<sdk>/<shape>`, pre-gzips each, audits the dependency graph / symbols / imports / exports, strips custom sections unless `--no-strip`, and writes `.build/out/Products/Release-webassembly-wasm32/<product>.wasm` (+ `.gz`) and `.build/wasm-islands/IslandsManifest.json` |

- **`--disable-sandbox` is mandatory for anything that binds**
  (`dev serve`, `dev showcase-serve`, `dev watch`, `gate …`, `wasm-island`).
  the command-plugin sandbox forbids `listen()` — `bind()` fails with `EPERM`
  even with the local-network permission (which is outbound-only).
  `dev probe` and `budget` need no flag; `showcase` needs the
  `--allow-writing-to-package-directory` approval flag instead.
- `serve`, `smoke`, `fullstack-smoke`, `probe`, `showcase-serve` are **not**
  top-level verbs — they are `dev`/`gate` subcommands. confirm the live list
  with `swift package plugin --list` before writing a command down.
- **`wasm-island` details:** `--all` is the default (every target ending in
  `Island`, sorted); `--product` narrows to one (and `=<name>` overrides the
  manifest name); `--sdk` overrides the auto-detected highest `*_wasm-embedded`
  sdk. `--shared-module <Module>` (repeatable) and/or a package-root
  `webui-islands.json` (`{"schema": 1, "sharedModules": ["Module"]}`) declare a
  consumer package's own shared modules for the dependency-graph gate; naming a
  built-in is a no-op. `--output` writes one artifact and skips the manifest.
  a capability island with a non-empty grant builds in `<sdk>/abi` (or
  `<sdk>/abi-worker` with `.worker`), not `<sdk>/plain`.
- **The `.build` lock:** a running plugin invocation holds the package `.build`
  lock for its whole run, so never run a gate while `dev serve` (or any plugin)
  is up, and never expect a client-style plugin to query a server owned by
  another invocation.

## Asset embedding

- edit `designer/assets/design-system.css`, the kernel inputs
  (`designer/assets/webui-kernel.js`, `engine/features/*.js`), the shell/link/
  worker/surface js, or `client-features.txt`, then `swift build` —
  `WebUIBuildPlugin` (a build tool plugin, runs automatically) regenerates the
  generated sources. into the `WebUI` target: `Assets+Generated.swift`,
  `ClientFeatureNames+Generated.swift`, `ClientAssets+Generated.swift`,
  `IconLibrary.swift`; into `WebUIDesignSystem`: `DesignTokens+Generated.swift`,
  `SheetClass+Generated.swift`, `PageScope+Generated.swift`. the committed
  `Sources/WebUIWire/ClientFeatures+Generated.swift` and
  `ClientAttribute+Generated.swift` are generated from `client-features.txt` too
  — never hand-edit them.
- `swift build` prints the measured asset facts every run — the CSS byte count,
  every JS payload's byte count, the token count (`(176 tokens)`), the sheet
  class census and the page scope count. **read them there; never copy a
  number into prose.** a mismatch between the printed size and
  `designer/assets/*` is the fastest way to spot a stale generated source.
- `designer/previews/designer-preview.html` links the sheet directly (live
  preview, no build step).
- `designer/previews/showcase.html` is a **generated** artifact — regenerate it
  (`showcase` verb), never hand-edit. its live equivalent is
  `WebUIShowcase --serve` (renders the same page from Swift per request).

## Icon pipeline

- `designer/icons/icon-manifest.json` (name, category, title, tags, viewBox,
  inner svg geometry) → the build-tool plugin regenerates `IconLibrary.swift` →
  `IconName` cases. `swift build` prints the icon count (`generated 618 icons`).
- `WebUITool` is the catalog tool — note the `icons` subcommand:

  ```bash
  swift run WebUITool icons lint           --manifest designer/icons/icon-manifest.json
  swift run WebUITool icons list           --manifest designer/icons/icon-manifest.json --category actions
  swift run WebUITool icons stats          --manifest designer/icons/icon-manifest.json
  swift run WebUITool icons render-preview --manifest designer/icons/icon-manifest.json --output designer/previews/icons-preview.html
  ```

  its other subcommands are `assets` and `wasm`. see `Documentation/ICONS.md`.
- `IconSanitizer.sanitize()` is a parse-and-reemit allowlist for custom icons
  (only geometry elements + presentation attributes re-emit).

## Generated files (never hand-edited)

`Assets+Generated.swift`, `ClientFeatureNames+Generated.swift`,
`ClientAssets+Generated.swift`, `IconLibrary.swift`,
`DesignTokens+Generated.swift`, `SheetClass+Generated.swift`,
`PageScope+Generated.swift` live under `.build/plugins/outputs/…` (gitignored)
and are regenerated by `swift build`. `ClientFeatures+Generated.swift` and
`ClientAttribute+Generated.swift` are checked in under `Sources/WebUIWire/`
(generated from `designer/assets/client-features.txt`) and must stay in sync
with that file. if a build fails on a plugin error, check `designer/assets/`
still contains the required css/js files.

## The runtime, the kernel freeze and the stylesheet shard

- **the client runtime is the kernel.** one source file,
  `designer/assets/webui-kernel.js`, is the single kernel — the old
  partial-directory assembly is gone. it is served at `/ui/webui-kernel.js`
  (`WebUIAssets.kernel`),
  with `/ui/webui-engine.js` a zero-duplication compatibility alias (same cached
  buffer and etags — the url the emitted page boot script still uses). the
  feature shards live in `designer/assets/engine/features/*.js`: seven files —
  `islands`, `extensions`, `upload` active; `a11y-ext`, `dnd`, `selection`,
  `split` deferred-live; the `anchor`, `filter`, `table` and `forms` shards are
  deleted and ship zero bytes (the native anchor rules + frozen
  `webui-anchor-fallback.js` and the server behaviour own them).
- **the kernel freeze** is the second size gate and the hard gate on every
  shipped js surface. `designer/assets/engine/kernel-freeze.json` is a *measured*
  manifest (state `measured`, schema 2, **15 roles**, aggregate 302,791 served /
  84,412 gzip / 74,199 brotli against ceilings 305,900 / 85,300 / 75,000,
  minifier `jsmin/1` + `minifierSha256`, and the complete **9**-route `/ui/*.js`
  table). the five frozen drivers (`kernel`, `anchor-fallback`, `surface`,
  `link`, `worker`) must verify against disk; the four deferred feature shards
  are ratcheted rows (hashed and counted, ceiling-bounded, no route of their own
  — they ship inside the content-addressed `/__assets/client.<tag>.js`).
  `KernelFreezeTests` refuses every drift (hash, bytes, compressed recompute,
  unknown file, route, exports, ceiling, minifier hash); the
  re-measure/re-freeze ceremony is `Documentation/KERNEL.md`. the release ladder
  is `swift package --disable-sandbox plugin gate release [--scratch .build/release-gate]`:
  **7 rungs** — `wasm-island --all` → release build → budget
  (`--build-root <scratch> --strict`) → kernel freeze (`KernelFreezeTests`) →
  the tree-only probe suite → smoke → fullstack-smoke; rungs 6-7 grade the
  invoking debug `.build`, rungs 2-4 the release scratch.
- **stylesheet sharding.** `WebUIDocument.styleSharding(_:declaring:)` takes
  `StyleSharding` — `.full` (the default on every init: the document is
  byte-identical to a full-sheet page) or `.automatic` (prune the sheet to the
  classes the rendered body declares, the engine vocabulary, the flat
  runtime-state classes and the keyed runtime families whose witness the body
  declared — register the shard and link it alone; the prune is class-exact, no
  BEM stem closure, memoised one prune per declared class set). `declaring:`
  names design-system classes a fragment branch renders without a first paint (a
  dialog pane, a drawer, a command palette, an accordion body); defaulted `[]`,
  existing call sites compile unchanged. the typed overload takes any `Sequence`
  of `SheetClassToken` (`[SheetClass.modal, SheetClass.modalHeader]`,
  `Set<SheetClass>`) beside the `Set<String>` form and forwards to the same
  prune, so a misspelt class is a compile error instead of a silent full-sheet
  fallback. the record behind it is `DesignSystemAssets.Sheet` — `tag`, `name`,
  `css`, `gzip`, `brotli`, `url`, `classes: Set<String>` (derived at construction
  from the bytes) and `fallbackURL` (the full sheet's url) — and
  `DesignSystemAssets.sheet(tag:)` answers a `/__assets/css.<tag>` request (nil →
  the full sheet). `.automatic` suits a page whose declared-class shard stays at
  or under 45,000 raw bytes: the representative dashboard page prunes to 40,458
  raw of 255,749 (84.2%); the runtime table carries the flat set (31 tokens) and
  43 keyed witnesses. an explicit `.stylesheetURL(nil)` still inlines the full
  sheet. the server-side shard guard (`Sources/WebUIServer/ShardGuard.swift`)
  records the shard a session's served document linked and, on the first fragment
  whose classes the shard cannot style but the full sheet can, puts the
  full-sheet fallback `<link>` (carrying `data-webui-shard-fallback`) inside that
  fragment's root once for that session — every later fragment passes through
  unchanged, and a re-rendered document clears the flag. a full-sheet page is
  never guarded.
- **the css pass (Wave D).** `minifyCSS` is a whitespace-collapsing scanner
  (strings, `url(…)`, custom-property token spacing, `calc()` spaces and the
  `@layer` comma list preserved); the dark pass is authored once under
  `[data-theme="dark"]` and the `@media (prefers-color-scheme: dark)` block is
  derived with the token rule only (`expandDarkThemeRules`). `Documentation/MIGRATION_NEXT.md`
  §15 has the exact semantics.

## Interaction and client surface (the current doors)

- **one handler type.** `OutcomeHandler` is
  `@Sendable (EventData) async throws -> HandlerOutcome`
  (`Sources/WebUIWire/HandlerOutcome.swift`). `HandlerOutcome` carries
  `.fragments([FragmentUpdate])`, `.refresh` (re-render the session's page and
  ship the diff to every socket it holds), `.redirect(to:replace:)` /
  `.navigate(to:replace:)` (plus the push-default `.redirect(to:)` /
  `.navigate(to:)`), `.state(path:value:)`, `.reload`, `.unchanged` (handled and
  silent — the answer that keeps a draft, because a wrapper's post-action such as
  the composer's clear-on-submit is suppressed), `.response(HTTPResponse)`,
  and `.fail(code:message:fallback:)` / `.fail(code:message:)`.
- **the post-r2 typed doors.** `HTMLEvent.keymap` is the engine's keymap frame
  (`keydown` matched against `RuntimeConfig.keymap` and dispatched under the
  binding's component), declared with `Keymap([KeyBinding(...)])` —
  `KeyBinding(KeyChord(key:mods:), action:, component:, ignoresEditable:)`,
  `KeyChord(key:mods:)`/`(code:mods:)`, `Mod.primary`. `MediaQuery`
  (`maxWidth`/`minWidth`/`.prefersColorSchemeDark`/`.prefersReducedMotion`/`and`)
  with `StyleRuleBranch.media(_ query: MediaQuery)`; `LiteralDOMTarget("notes")!`
  for a readable `id="notes"` region; `Select(ariaLabel:)`;
  `LabeledField(…, class:)`; the lean
  `WebUIDocument(title:runtimeConfig:includeRuntime:body: ViewNode)`;
  `WebUIServerConfig.renderFailure { … }` used as `onRenderFailure:`;
  `WebUIServer.broadcast(patches:)` beside `broadcast(_:)`;
  `UploadPolicy.allows(contentType:)` / `allows(_: MIMEType)`;
  `UploadedFile.sha256`; `PasswordLoginCeremony.logoutToken(secret:lifetime:)`;
  and the embedded-visible `EmbeddedStyleDecl.padding(_:)` +
  `ElementAttribute.inlineStyle(_:_:)` / `inlineStyle(_:)`. `.ariaLabel(_:)` is
  the canonical `aria-label` modifier (`.role(_:)`/`.aria(_:)` attach the rest).
- **typed wiring doors:** `.on(_:id:outcome:)` and `.on([HTMLEvent], id:outcome:)`
  over `HTMLEvent` / `HTMLEvent.custom(_:)`, the `.onClick` / `.onChange` /
  `.onInput` / `.onSubmit` pairs (`perform:` for a refresh, `outcome:` for a
  `HandlerOutcome`), `.onAction(_:id:on:outcome:)`, `.control(id:on:perform:)`
  (or `target:`/`token:`/`elementID:` spellings), and `Element(_:control:)` /
  `VoidElement` carrying a `ControlBinding`. there are no per-event typed `.onX`
  modifier families — use `.on(HTMLEvent…)`.
- **`ClientFeatures`** (`WebUIWire`) is the client shard vocabulary — one bit
  per module cluster, driven by `designer/assets/client-features.txt`;
  `HTMLDocument` takes `clientFeatures: ClientFeatures?` and the render walk
  combines the declared set with the `data-*` attributes the body declares (and
  `ClientAssets.resolved` folds in a pre-rendered body's tokens). `ClientAttribute`
  is the generated typed door (`.client(.action)`, `.client(.dropTarget)` …),
  and `ClientFeatureTable` maps attribute tokens for host-only pruning.
- **server behaviour doors:** `TableFilterBehaviour.swift` (`TableBehaviour`,
  `TableSort`, `TableSortState`, `TableSortDirection`, `TableFilter`,
  `FilterPanel`, `BehaviourPatch`) and `FormsBehaviour.swift` (`FormSubmission`,
  `InlineEditBehaviour`, `InlineEditPhase`, `AutogrowContract`,
  `DrawerToggleInvoker`, `DrawerBehaviour`, `SubmitGate`) are the public
  `WebUIServer` replacements for the deleted `table.js`/`filter.js`/`forms.js`
  shards — the server owns sort/filter, clear-on-submit, the inline-edit phases,
  the autogrow rows fallback and the native drawer invoker.
- **form controls:** `Select(noRestore: true)` (or the `.noRestore()` view
  modifier on any element) emits `data-no-restore` — the clean morph's
  form-restore opt-out; `Select(ariaLabel:)` emits `aria-label` on the `<select>`;
  `LabeledField(_:field:)` pairs a typed `FormField` with `Input(field:)` /
  `Select(field:options:selected:)`, and `LabeledField(…, class:)` names the
  wrapper's own class list (after the literal `.field`, `class="field row"`);
  `Route.dropZone(_:into:policy:)`
  streams an upload under an `UploadPolicy` and answers an `UploadReceipt` JSON.
- **hosted pages:** `WebUIHost` supplies `SessionPages` (per-session store +
  render loop + router), `HostedDocument` / `SessionPages.DocumentBuilder` (the
  rendered body + render token + harvested manifest a host document builder
  receives), `AuthenticatedHost` (a `Responder` composition point) and
  `AuthenticatedHostService`; `WebUIServer` supplies `PeriodicService`.
  `PageActions<State>.handler(_:)` returns an `OutcomeHandler`.
- **sheet table:** `WebUISheetTable` (`WebUIDesignSystem`, over
  `WebUIWorkspaces.SheetSession`) roots one region id and one `ControlBinding`
  that decodes a clicked cell's target id into a `CellAddress`; its
  `onSelect(_:)` handler is `SheetCellSelectHandler = @Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome`.
- **server policy defaults:** `WebUIServerConfig.requireRenderToken` defaults
  `true`; `requireSessionAtUpgrade` defaults `false` (`AuthenticatedHostService`
  sets it `true` beside its `authorizer` to decline an unauthenticated upgrade
  with `403` before the `101`); `refreshPolicy` defaults to `RegionPolicy.default`
  (`.elementID` identity, `.coarse` coverage, `.nearestTrackedAncestor`
  escalation); `.finest` opts into per-region patches.
- **the 14.1.0 doors.** `AuthenticatedHostService`'s primary init is composable
  — `extraRoutes:` (after the page routes), `unauthenticated:`
  (`UnauthenticatedPolicy?`, default `.redirect(to: loginPath)`), `forbidden:`
  (`ForbiddenPolicy`, default `.notFound`), `notFound:` (a friendly-404 pair) —
  and installs all four seams (`authorizer`, `socketObserver`,
  `renderTokenAuthorizer`, `requireSessionAtUpgrade = true`) unconditionally;
  `AuthDemo` rides it with `extraRoutes:`. `WebUIDocument(hosted:title:includeRuntime:)`
  is the manifest-safe hosted document (a `Raw(.trusted(…))` body that names
  `w-*` classes with an empty manifest earns a once-per-process warning).
  `.control(id:on:perform:)` folds onto the node's render arena (no raw-render
  hop, so a `.styled(…)` chain stays harvestable); `StateBinding.mutate` has a
  value-returning overload and `currentRevision`; `StateMutationTally` (the
  `StateMutationScope` task-local) lets `WebUIServer` warn once per component
  when a handler mutates state and still returns `.unchanged`.
  `@StyleScope` folds closed `branches:` (`.state`, `.media`, `.container`,
  `.scoped`) per member. `WebUIAppShell(sidebar:)` adds the rail
  (`.app-shell--sidebar` / `.app-shell__body` / `.app-shell__sidebar`).
  `SameOriginPath.validate(_:)` / `.loginRedirect(loginPath:path:query:)`;
  `SessionPages.render` binds its render token itself;
  `StatefulPageSession.updatePage(_:)` swaps the page value and keeps the state
  and baseline; `CookieSessionResolver.principal(for:)` falls back to
  `HTTPRequest.principal` only when no cookie of its name is presented. the
  interactive doors (`WebUISearchField` `inputID`/default aria-label,
  `PasskeyAutofill` labelled doors, `WebUIStatCard(onTap:)` → `<button>`,
  `WebUICalendar(onNavigate:)` + `CalendarNav`, `WebUIKanban.Card(href:onSelect:)`)
  and the upload headers (`WebUIDropZone` / `UploadZone` `headers:` →
  `data-upload-headers`, hidden input default `[.flag(.hidden)]`, JSON `413`
  for XHR over-limit) are `Documentation/MIGRATION_14_1.md`.
- **the 14.2.0 doors (touch ergonomics + host origin guard).**
  `WebUICalendar(onSelectDay:)` wires every day button (muted adjacent-month
  cells included) with `type="button"`, `aria-pressed` and `aria-current="date"`;
  `WebUIKanban.Card(onSelect:)` renders a button role when there is no `href`;
  `WebUIAppShell(sidebarOrder:)` (`.sidebarFirst` default or `.contentFirst`)
  puts `<main>` before `<aside>` in the DOM for `.contentFirst`;
  `WebUIStatCard(ariaLabel:)`; `HostAuthorizer(resolver:allowedOrigins:guardedPath:)`
  adds the `/ws` `Origin` allowlist (normalized; an absent origin is refused)
  beside `normalizeOrigin(_:)`, and `AuthenticatedHostService.init` preserves a
  caller-supplied `config.authorizer`; `SameOriginPath.percentEncode(_:)` is
  public. the sheet's touch rules (`@media (pointer: coarse)`, `touch-action`,
  `:active` feedback, hover rules moved into `@media (hover: hover) and
  (pointer: fine)`) and the kernel's iOS recovery (`visibilitychange`/`pageshow`
  fast reconnect, `reloadWhenServerReachable`) are design/kernel work, not new
  Swift API.

## Security invariants (never weaken)

CSP with per-document nonce; `sanitizeURL()` blocks `javascript:`/`data:`/
`vbscript:`; runtime HTML sanitization (strips `<script>`, `on*`, unsafe
`href`/`src`/`action`/`xlink:href` on real parsed nodes); prototype-pollution
guard in `State.set()`; `htmlEscape` on all emitted attributes (including the
`<html lang>` attribute, markdown URLs, `attrIf` and `inlineSVG` — the 15.0.0
escaping pass); stateless
HMAC-SHA256 CSRF tokens (single-use pre-auth via `SingleUseTokenStore` with
`maxOutstandingPerKey`; a logout CSRF token is consumed); `Mutex`-backed state; growth caps (`EventRouter`
`maxHandlers` 10,000, `ObserverList.maxObservers`); SVG icon sanitization
allowlist; bounded wire parsing (`JSONValue.parse` caps nesting at 128 via
`JSONParser.maxNestingDepth`; `JSONValue` serialization is depth-bounded too;
the formula parser/evaluator caps recursion at 128 via `FormulaSyntax.maxDepth`);
Argon2id PHC bounds, `PasskeyCredentialStore.insertIfAbsent` (atomic passkey
registration); websocket
render binding (per-render token, `requireRenderToken` true by default); the
accept-time upgrade gate (`requireSessionAtUpgrade`); `ProseGuard` fails the
build on prose in served payloads. the detailed table is in
`Documentation/ARCHITECTURE.md`.

## House style for contributions

- **No-prefix BEM classes** (`.button`, `.button--primary`, `.card`,
  `.list__item`); `br-` appears only in keyframe names.
- **Token-only values** in component CSS; tokens single-sourced in the CSS
  (`design-system.css` is the vocabulary's source of truth — the Swift
  `WebUITheme`/`@Theme` surface is the *typed* way to restate them, not a second
  palette to keep in sync).
- **Cascade layers.** the sheet ships in `@layer webui, webui.utilities`, so
  *unlayered* css always wins: an app's own sheet, `rawStyles`, and the theme sheet
  outrank the framework by origin. restyling a component needs no `!important` and
  no matching specificity.
- **Comments**: `design-system.css` may carry designer notes (the build minifies
  them away); the served payloads — the minified sheet, the kernel
  (`webui-kernel.js`), the feature shards, the shell — are comment-free, and
  `ProseGuard` fails the build if one appears.
  comments otherwise live in Swift and `Documentation/*.md`.
- **Dark mode**: one authored dark pass. the working sheet authors the
  `[data-theme="dark"]` rules once (the token block plus every component
  override) beside a stub `@media (prefers-color-scheme: dark)` block; the build
  derives the media block's one rule (`:root:not([data-theme="light"])` —
  `color-scheme: dark` plus the dark token declarations) with the package
  `WebUIWire.expandDarkThemeRules` and ships no component mirrors in it. the
  kernel resolves the mode (`light` / `dark` / `system`, from
  `localStorage["webui-theme"]` or the server's `data-theme-mode` / legacy
  `data-theme`) and reflects it onto `data-theme` at boot, so a runtime page
  gets the whole dark pass; a page with no runtime (`includeRuntime: false`)
  under OS dark gets the dark tokens alone — token-driven colours resolve
  dark-correct, the non-token component tweaks are absent. a pre-paint prelude
  applies the stored choice before first paint (the prelude is inline and
  carries the render nonce — the page's CSP names it). design and verify both
  themes.
- **Icons, never emoji**; each icon slot needs an explicit CSS box.

## Maintainer pitfalls

- **The `:not()` form-control reset out-specifies un-guarded component classes.**
  the reset `input:not(.input):not(…)…` (specificity 0,12,1) would out-specify a
  component class not named in its `:not()` chain — `.input`,
  `.search-field__input` and `.table__select` are already guarded; keep any new
  component class in the chain and verify the computed style.
- **`.fill()` vs `.stretch()`**: `fill()` = `flex: 1 1 0%` (grows on the main
  axis, stretches across the cross axis, drops min-size floors);
  `stretch()` = full cross-axis without growing, for fixed-width sidebars/rails.
  use `stretch()` for the rail, `fill()` for the region that consumes the rest.
- **Stale binaries:** `swift build --target` refreshes
  `.build/<triple>/debug/<Name>-tool`, not `.build/debug/<Name>`; a running
  server keeps serving the old page until restarted after a full `swift build`.
- **`Logger` methods take `Logger.Message`**, not `String`; prefer unconditional
  `Logger.warning()` over `#if DEBUG` for security-relevant warnings.
- **the smoke gate pins the interactive count with `==`.** `WebUIGatePlugin`
  asserts exactly **50** `data-component-id` attributes on the smoke page
  (22 routed components — 3 counter + 2 progress + 1 echo + the column menu +
  **1** table root binding, since the table dispatches its sorted/selected/expanded
  controls through the root binding, + 6 chart bars + the upload form + the
  island re-render control + 3 glove calendar header nav buttons + the tappable
  stat card + the glove reset control + the header-bearing drop zone — plus 28
  wired calendar day buttons (4 weeks × 7) = 50). add or remove
  an interactive component there and you must update
  the pin in `Plugins/WebUIGatePlugin/WebUIGatePlugin.swift` (and the same
  count in `skills/webui-design-system/references/interactive-table-recipe.md`).
  count it off the
  served page rather than trusting this sentence:
  `curl -s http://127.0.0.1:9123/ | grep -o 'data-component-id=' | wc -l`.
  the fullstack driver checks named test hooks and `data-component-id` presence,
  not the count — only the strict pin bites.
- **A rendered artifact showing something the source lacks = stale artifact** —
  regenerate the showcase, don't hand-edit; don't treat it as a framework bug.
- **A kernel or feature-shard edit needs the freeze ceremony.** `swift build`
  verifies `designer/assets/engine/kernel-freeze.json` and refuses any drift;
  after an intended change, re-emit it with
  `env WEBUI_KERNEL_FREEZE_EMIT=1 swift run WebUITool assets --write-kernel-manifest designer/assets/engine/kernel-freeze.json`
  (and bump `KernelFreeze.kernelVersion` / `JSMinify.version` when the contract
  moved), then run `KernelFreezeTests`. see `Documentation/KERNEL.md`.
- **The `swift test` suite runs in parallel by default** — do not pass a serial
  flag; the round-2 flake fix holds 5/5 green under plain `swift test` (a
  load-dependent `ArenaDepthTests`/`WireSeamTests` flake re-runs green).

## Verification — the gate ladder plus the byte pin

every change ships on all the rungs, run in order. each gate hosts its own
server and tears it down — never run one while `dev serve` or another gate is up
(the `.build` lock forbids concurrency). **every rung prints its own count; this
file deliberately quotes none of them except the two source pins below, because
a copied number is a number that rots.** read the count off the run. the whole
ladder also ships as `swift package --disable-sandbox plugin gate release`
(7 rungs — wasm-island → release build → budget → kernel freeze → probes →
smoke → fullstack-smoke — in one `.build/release-gate` scratch; see the plugin
verbs table).

1. `swift build` — the build-tool plugins regenerate the generated sources
   (`Assets+Generated.swift`, `ClientFeatureNames+Generated.swift`,
   `ClientAssets+Generated.swift`, `IconLibrary.swift`,
   `DesignTokens+Generated.swift`, `SheetClass+Generated.swift`,
   `PageScope+Generated.swift`).
2. `swift test` — the unit/contract gate (see *Build & test* for the re-count).
3. `swift package --disable-sandbox plugin gate smoke` — served bytes, page
   signatures, CSP, and the **50** pinned interactive components.
4. `swift package --disable-sandbox plugin gate fullstack-smoke` — live WS
   round-trips (click/echo/redirect/optimistic).
5. `node designer/browser-smoke.mjs` — real-DOM layout gate, headless
   Chromium.
6. `node designer/showcase-ws-smoke.mjs` — stable-id dispatch gate against
   the showcase server (a raw client, never patches the runtime).
7. `node designer/blocks-sweep.mjs` — every standalone block at
   320/768/1440, both themes, no overflow.
8. `node designer/chart-mobile-audit.mjs` — chart text ≥ 11px and fully
   visible plots across six viewports × both themes.
9. `node designer/rtl-audit.mjs` — both directions × both themes × three
   widths, mirrored-order assertions against an ltr control.
10. `node designer/acceptance-demo.mjs` — the four acceptance routes (dashboard,
    click round-trip, form POST, file upload) end to end.
11. `node designer/event-deck-probe.mjs` — every deck event through a real
    browser (layer A) and the probe's own socket (layer B).
12. `node designer/a11y-audit.mjs` — the six-rule accessibility gate over raw
    http (with a self-test that the rules fire).
13. `node designer/cascade-probe.mjs` — a host `StyleSheet` wins the cascade
    by origin with zero `!important`.
14. `node designer/theme-default-probe.mjs` + `engine-theme-default-probe.mjs`
    — the typed-theme and engine theme-default contracts on computed style.
15. the client-runtime probes — `kernel-freeze-probe` (the served kernel equals
    the recomputed minified kernel, the retired partial route answers 404, boot at
    375/1280 both engines), `morph-probe` (the clean-morph matrix),
    `fragment-restore-probe` (scroll/focus/form state across a patch),
    `overlay-positioning-probe` (native anchor + forced fallback),
    `behaviour-probe`, `dialog-probe`, `keyboard-toast-probe`,
    `engine-contract-probe`, `sanitizer-probe`, `runtime-bounds-probe`,
    `dom-apply-scope-probe`, `opfs-trim-probe`, `bundle-probe`,
    `shell-offline-probe`, and the `engine-shard-smoke` / `engine-load-smoke`
    node smokes.
16. `swift package --disable-sandbox plugin wasm-island --all` when a wasm
    artifact can move (the smoke/browser probes read the artifacts).

plus the **byte pin**: the showcase byte-pin suite
(`Tests/WebUITests/ShowcaseWiringTests.swift`) asserts its in-process
`WebUIDocument(title:body:includeRuntime:false)` render is **172,736 bytes**; a
docs-only change must not move that pin. the committed
`designer/previews/showcase.html` is a separate, regenerated artifact — the
`showcase` verb renders it through `ShowcaseGenerate.renderShowcase()` with
`rawStyles`/`styleSheets`/`stylesheetURL` the pin test omits (181,995 bytes at
HEAD), so its byte count is not the pin. re-measure that file separately with
`wc -c < designer/previews/showcase.html` after a `showcase` regeneration.

- after a CSS/component change, regenerate the showcase and confirm it shows
  the change in **both** light and dark.
- `swift package plugin budget` before shipping any asset or JS edit.

## Canonical docs

`AGENTS.md` is authoritative for build/test/verbs/pitfalls; `Documentation/*`
covers `ASSEMBLY.md` (stage map), `API.md`, `DESIGN_SYSTEM.md`, `CHARTS.md`,
`ICONS.md`, `ISLANDS.md`, `KERNEL.md` (the kernel-freeze ceremony),
`WORKSPACES.md`, `ARCHITECTURE.md`, `AUTH_SESSIONS.md`, `BEHAVIOUR.md`,
`GETTING_STARTED.md`, `UPLOAD.md`, `PASSKEYS.md`, `OFFLINE_SYNC.md`,
`MIGRATION_NEXT.md` (Wave A–D cuts and new doors) and `MIGRATION_14_1.md`
(before → after for the 14.1.0 doors); `Documentation/README.md` carries the
lifecycle status (`contract` | `guide` | `historical` | `superseded`) of every
article. **Consumers**
of the public API → `webui-design-system`.
