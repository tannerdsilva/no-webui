# changelog

all notable changes to this project are documented here.

## [16.0.0] — 2026-12-31 — chart islands as presumed default

the breaking major that makes the `chart` capability island the only chart
backend and vends its artifact in the framework. consumers need no wasm SDK:
`designer/assets/islands/webui-chart.wasm.gz` (+ `manifest.json`) is embedded
into `WebUI` as `FrameworkIslands` at host build time, auto-folded into
`webui-config.islandURLs` as the content-addressed `/__assets/webui-chart.<sha8>.wasm`,
and served by `WebUIServer` by default.

- **breaking — `Chart` is island-by-default (`Sources/WebUIChart/Chart.swift`):**
  a plain `Chart` mounts `IslandView<ChartIsland>` (resizable at every measured
  container width, client-local mark selection on). new opt-outs:
  `.chartStatic(_: Bool = true)` renders only the inline-SVG figure;
  `.chartInteractive(_ enabled: Bool)` toggles selection on the resizable mount;
  `.chartMarkHook(_ hook: some TestHook)` names marks (`data-testid="<hook>-<label>"`,
  carried in the WUI1 v2 frame). retired: `.onSelectMark(_:)`,
  `.onSelectMarkHit(_:)`, `ChartSelectHandler`, `ChartMarkSelectHandler`,
  `.island(interactive:)`, `ServerChartWiring`. `Chart.swift` drops 380 → 188 LOC
  and has one backend.
- **chart grammar — axis-aware full-family selection, dynamic y-gutter, anonymous
  hits, WUI1 v2 (`Sources/WebUIChartSpec`):** `ChartMarkHit.axis: ChartAxis = .x`;
  `ChartConfig.markHook: String?` and `enablesIslandSelection` defaulting `true`;
  `ChartIsland.schemaVersion == 2`; `ChartIslandState.selection` (with
  `selectedCategory` projection and an `init(spec:selectedCategory:)` overload);
  two-part `ChartIslandAction(axis:category:)` (`chart-select~<x|y>~<category>`,
  one-part legacy frames decode as `.x`); every mark family (vertical/horizontal
  bars, line/area points, points, heatmap cells/rows, rules, sectors, radar
  vertices, radial rings) gains `chart__mark--selected`; the selection band is
  axis-aware (a horizontal row on a banded y axis); banded y labels widen the left
  gutter dynamically to the widest measured label (capped at 42% of the width);
  anonymous charts (`markID == ""`) carry island actions without element ids;
  `IslandChartWiring` writes the axis-aware action on both doors.
- **vendored chart artifact (`designer/assets/islands/`, `Sources/WebUIBuild/Islands.swift`):**
  `WebUIBuild` gains `gunzip` and `FrameworkIslandsBuilder` (manifest schema/sha
  verification, optional brotli, generated `FrameworkIslands+Generated.swift`);
  `WebUIBuildPlugin` passes `--framework-islands-dir/--framework-islands-output`
  for the `WebUI` target; `plugin wasm-island` syncs the checked-in `.gz` +
  `manifest.json` when run inside `no-webui`; `IslandAnatomyPinsTests` and
  `plugin budget` lock source↔vended drift (chart artifact 663,773 B stripped /
  254,268 gz, `schemaVersion == 2`, ceiling `headroomPin(663,773) = 670,500`).
  `IslandBudgetModel` / `WebUIBudgetPlugin` re-pinned after the 9/9 rebuild
  (floor 310,907 → 314,100; chart 670,500; workspaces 624,400; editor 660,400;
  smoke bundle 475,501 → 480,300).
- **framework islands serving (`WebUI`, `WebUIServer`):** generated
  `FrameworkIslands` (`FrameworkIslandAsset`: `name`, `sha8`, `hashedPath`,
  `aliasPath`, lazy `bytes`/`gzip`/`brotli` via `Mutex`) and `FrameworkIslands`
  (`chart`, `all`, `urls`); `WebUIDocument.folding` resolves island urls through
  `FrameworkIslands.urls` before the alias; `WebUIServerConfig.includeFrameworkIslands`
  (default `true`) serves the hashed (immutable, gzip/brotli negotiated, strong
  ETag, per-representation cached) and alias (`no-store`) routes behind
  `devIslandDirectory > hostAssets > frameworkIslands`; the shell precache manifest
  appends the hashed route.
- **CSP + manifest seams (`WebUIWire`, `WebUI`, `WebUIDesignSystem`):**
  `CSPSource.wasmUnsafeEval` (`'wasm-unsafe-eval'`) and
  `ContentSecurityPolicy.render(nonce:wasm:)`; the typed `HTMLDocument` path
  auto-folds the wasm source when the rendered body declares wasm;
  `DocumentManifest.withoutStyles()`; `WebUIDocument.themeStylesheet(_:includesAppStyles:)`
  (0-inline host styles while keeping islands/features/CSP) and
  `.inlineHarvestedStyles(_:)`; `HostedDocument` / `WebUIDocument(hosted:)` warn
  through `Logger` when a hosted body carries `data-webui-island` with an empty
  manifest.
- **WS navigate capability guard (`WebUIServer`):** per-session
  `DocumentHeadEnvelope` (capabilities, client shard, wasm CSP grant); a
  `navigate` across a capability/shard/CSP boundary the booted page does not hold
  answers `.redirect(url:, replace: false)` instead of a region morph.
- **island css (`designer/assets/design-system.css`):**
  `[data-webui-island] { min-width: 0; max-width: 100% }` and
  `.island-chart { width: 100%; min-width: 0 }` inside `@layer webui`; the
  generated `SheetClass` catalog gains `.islandChart` (1,505 tokens / 1,517
  classes).
- **smoke + showcase + gates:** the smoke page's chart mounts as a default island
  (its 6 routed bars replaced by 1 inline `<svg>` control; gate interactive count
  50 → 45); the showcase's 12 charts mount as islands (`showcaseBytePin`
  172,736 → 187,888; `page-scopes.txt` gains `island-chart` in the showcase and
  blocks-dashboard scopes; consumer shard 40,458, showcase shard 98,915 / 16,429
  / 13,992); `browser-smoke` and `chart-mobile-audit` updated for the island
  contract.
- **budget re-pins:** design-system sheet 255,749 raw / 38,388 gz / 30,716 br ≤
  258,400 / 38,800 / 31,100; page shard maxima 38,718 / 7,719 / 6,786 ≤ 39,200 /
  7,900 / 6,900; showcase shard ceiling 100,000; consumer shard 40,458 ≤ 40,900.
- **docs + frozen surface:** `Documentation/frozen-surface.symbols` (12,478 →
  re-measured), `Documentation/promised-surface.txt` (retires
  `ChartSelectHandler`/`ChartMarkSelectHandler`, adds `FrameworkIslands`/
  `FrameworkIslandAsset`), CHARTS/ISLANDS/API/GETTING_STARTED/DESIGN_SYSTEM/
  MIGRATION_NEXT §16.0, `AGENTS.md`, both shipped skills.

## [15.2.0] — 2026-12-31 — board & schedule primitives

the additive minor after the 15.1.0 cut: four landed slices — wire/date, the
calendar, the gantt and the kanban — with no breaking changes.

- **wire/date —** `CalendarDate` (`Sources/WebUIWire/CalendarDate.swift`,
  Foundation-free and wasm-clean): a proleptic-gregorian civil date stored as
  `daysSinceEpoch` (1970-01-01 = 0), with failable `init?(year:month:day:)`
  (rejects a year outside 0000...9999, a month outside 1...12 and a day past
  the month's own length — `2025-02-29` and `1900-02-29` are nil, `2000-02-29`
  and `2024-02-29` are not), `init?(isoString:)` (strict `YYYY-MM-DD`: ten
  ascii scalars, no timestamp, no whitespace) and `init?(daysSinceEpoch:)`;
  the civil `year`/`month`/`day`, `weekday` (`0` = Sunday through `6` =
  Saturday), `isLeapYear(_:)`, `daysInMonth(_:year:)`, `days(to:)`,
  `addingDays(_:) -> CalendarDate?`, `isoString` (`description`), `.epoch`,
  `minimumYear`/`maximumYear` and `Comparable`. `WebUIExtrasData.swift` is
  split mechanically into `WebUICalendar.swift`, `WebUIGantt.swift` and
  `WebUIKanban.swift` (no API change; the public types are unchanged).
- **calendar —** `WebUICalendar.MonthAnchor` (stored as the month's `firstDay`;
  `init?(date:)`, `init?(year:month:)`, `year`/`month`/`dayCount`/`isoString`/
  `description`, `date(_:)`, `contains(_:)`, `addingMonths(_:)`,
  `previous`/`next`, `dates`, `leadingBlankDays`; Comparable/Hashable) and the
  date-carrying
  `WebUICalendar.init(anchor:month:weekdays:days:id:onChange:showNavigation:onNavigate:onSelectDay:)`
  (`month` defaults to the anchor's `YYYY-MM`). `Day` gains
  `date: CalendarDate?` — a dated cell renders `data-date="YYYY-MM-DD"` — and
  `onSelectDay:` gains the date-carrying `(Day, Int)` door; the original
  `(Int, Day)` index-only initializer is preserved.
- **gantt —** `WebUIGantt.Range(start:end:)` (normalized so `start <= end`;
  `days`, `dayCount`, `isoString` (`YYYY-MM-DD/YYYY-MM-DD`), `description`,
  `contains(_:)`, `clamped(_:)`, `percent(of:)`; Comparable/Hashable) and the
  date-bearing `WebUIGantt.Bar(_:start:end:state:)` (`dates`, `percents(in:)`,
  `plannedPace(on:)`). `WebUIGantt(rows:range:today:)` resolves dated bars
  against `range` to the same `margin-left`/`width` percents, adds
  `todayPercent` and `plannedPace(of:)`, and renders the `gantt__today` marker
  row (`aria-hidden`, `left:<percent>%`) when `range` and `today` are set; the
  existing `0...100` percent `Bar(_:start:span:state:)` init and its bytes are
  preserved.
- **kanban —** `WebUIKanban.MoveIntent` (`cardID`, `fromColumnID`,
  `toColumnID`, `reason` defaulting to `"move-menu"`; `menuReason`,
  `description`) and `MoveHandler = @Sendable (_ intent: MoveIntent) async throws -> HandlerOutcome`.
  `WebUIKanban.onMove(_:)` renders a built-in keyboard Move menu on every card
  — a collapsed native `<details>` disclosure using the sheet's `menu` /
  `menu__panel` / `menu__item` / `button` / `button--ghost` classes, one wired
  entry per other column (`role="menuitem"`, 44 px touch targets, no new JS or
  CSS) — preserving the drag-and-drop `onReorder`.

## [15.1.0] — 2026-12-30 — additive core + design-system ergonomics

the additive minor after the 15.0.0 cut: four landed slices — wire/state,
theme/styles, nav/toc and components — with no breaking changes.

- **wire/state —** `FieldScope` (a literal prefix match over the id's utf-8
  bytes, no Foundation or locale, empty scope matches every field) with
  `FieldValues.clear(scope:)`, `FieldValues[bool:]` (reads the browser
  checkbox spellings and writes `"true"`/`"false"`) and `FieldValues[raw:]`
  for a `RawRepresentable where RawValue == String`. `RouteValue: RoutePath`
  (`init?(params:)`) adds `match(path:)`, which percent-decodes captures and
  rejects `.`/`..`, decoded `/`, `\` and NUL. `Button` gains builder-label and
  title inits with `outcome: OutcomeHandler`; `Input` gains
  `class:`/`ariaLabel:`/`style:` slots, `FormField<V> + Binding<V>` and
  `FieldID + Binding<String>` draft doors, and `FormField<V>`/`FieldID`
  `outcome:` doors; `TextArea` gains the draft and `outcome:` doors plus a
  stateless `FormField<V>` init; `Select` gains `selection:` draft doors,
  `outcome:` doors and `noRestore()` that preserves a settled control;
  `StateBinding.fieldBinding(_:)` projects a two-way `Binding<Subject>?`.
- **theme/styles —** `ThemeSheetCompression` (`.none` byte-identical,
  `.minified`, `.lightDark` folding light/dark token pairs into `light-dark()`
  and minifying), `WebUITheme.stylesheet(scope:compression:)`, `compression:`
  on the `ThemeSheet` `DesignTheme` init and a `WebUITheme` value init;
  `Style.merged(with:)` (in-place per-property merge, branches appended once)
  and `Style.shrinkSafe` (drops declarations shadowed by a later same-property
  one); `StyleDecl` factories `.order`, `.appearance`, `.gridColumn`,
  `.gridRow`, `.columns`, `.colorScheme` with the `AppearanceValue`,
  `ColorSchemeValue` and `GridLineValue` vocabularies.
- **nav/toc —** `WebUISidebarSection<ItemID>` and grouped
  `WebUISidebar(sections:activeID:id:style:itemClass:onSelect:)` with
  `aria-current="page"` on the active row, plus `itemClass:` on the flat init;
  `WebUIBottomNav.Landmark` (`.nav` default / `.group` →
  `<div class="bottom-nav" role="group">`), `Item.href` (sanitized) and
  `aria-current="page"` on the active item; `WebUIEmptyState(linkAction:)`
  rendering a sanitized `<a class="button button--primary" href="…">`; the
  `ScrollspyAnchor` protocol (refines `AnchorScope`, adds `anchorLabel`),
  `WebUIToc(title:anchors:active:)` and `View.scrollSection(_:)`.
- **components —** `WebUICard` gains `headingLevel: HeadingLevel?` (real
  `<h2>`/`<h3>` carrying `card__title`) and `lead: String?`
  (`<p class="card__desc">`); `DisclosureGroup` gains
  `summaryClass:`/`contentClass:` and a fluent `.onToggle(_:)`; `TextEditor`
  gains `name`, `ariaLabel`, `class` and `autogrow` (`data-autogrow` plus a
  line-count `rows` fallback); `WebUIStatCard` gains `selected:`
  (`aria-pressed` + accent ring), a typed `trend: Trend?` (including
  `delta--flat`), a single-`DOMTarget`/`ElementID` door and `WebUIStatStrip`;
  `Sources/WebUIDesignSystem/WebUIFacetFilterBar.swift` adds `FilterFacet`
  (options, single/multi selection, `activeChips`) and `FacetFilterBar`;
  `Sources/WebUIDesignSystem/WebUISectionList.swift` adds `WebUISectionList`.

## [15.0.0] — 2026-12-29 — three-lens hardening, surface slimming and decomposition

the breaking major of the three-lens program (Wave 1 architecture, Wave 2 surface
cut, Wave 3 docs and verification). measured on the post-cleanup tree at
`2beb5cdb`.

- **breaking — seven dead public doors removed:** `HTMLDocument.scripts` /
  `WebUIDocument.scripts(_:)`, `devMode` / `.devMode(_:)`, `HMACSHA256`,
  `TypedIslandEntry`, the `WebUIServer.Render` typealias,
  `WebUIServerConfig.maxRoomCacheBytes`, and `WebUIAuth/Cookie.swift`.
- **breaking — 37 `Behavior *Attribute` twin structs folded** onto the `Behavior`
  types, which now conform to `AttributeRepresentable` — one type per behavior
  instead of the duplicate struct (~700 lines retired).
- **breaking — internal-only seams demoted** to `package` / `internal`: 6 in
  `WebUIBlocks`, 11 in `WebUIProbe`, 9 in `WebUIBuild`, `BundleRegistry`'s
  String-keyed overloads, `ChartSpec(title:values:)`, `IslandEntry`'s WASI hooks,
  the server seams, and `WebUIWorkspaces`'s `MarkKey`. six `WebUIWorkspaces`
  helpers stayed public because surviving public signatures name them:
  `ResolvedComment`, `CommentStatus`, `DocSelectionState`, `SheetStats`,
  `UnaryOperator`, `BinaryOperator`.
- **frozen surface: 12,542 → 12,257 symbols (−285, −2.3%) across 13 modules**
  (`Documentation/frozen-surface.symbols`, re-measured 2026-12-29). compile-time
  API surface pins now cover all 13 pinned modules (was 6 of 13), and
  `Documentation/promised-surface.txt` names the 247 semver-promised top-level
  types asserted by `PromisedSurfaceTests`; `FrozenSurfaceTests` hardened.
- **hardening —** formula parser/evaluator depth cap 128 (`FormulaSyntax.maxDepth`)
  plus an `LWWMap` tombstone tie-break; `WebUIServer` is a `Service` (the ad-hoc
  stop tasks are gone); island math deduped onto `WebUIMath.arcTangent2` and the
  `.trap` sites gated behind `#if DEBUG || WEBUI_FAULT_INJECTION`; `StyleDecl`
  Decl/embedded parity pins; Argon2id PHC bounds, `PasskeyCredentialStore.insertIfAbsent`
  (closes the passkey TOCTOU) and logout token consume; HTML escaping for the
  `<html lang>` attribute, markdown URLs, `attrIf` and `inlineSVG`; chart
  dropped-mark diagnostics (`ResolvedChart.droppedMarkCount`); the strict-mode
  test switch (`WEBUI_STRICT_TESTS=1`).
- **decomposition —** the 16 monoliths (>1,200 lines, 33,805 LOC at baseline)
  split into cohesive files across the plugin/tool/build layer, `WebUIServer`,
  the wire and macro layer, UI/design-system/blocks and charts/workspaces —
  `StyleDecl`, `RenderArena`, `BehaviorPrimitives` and `StyleScopeMacro` among
  them — plus tab-normalization and doc-comment scrubbing. new pin and coverage
  suites (`APISurfaceTests`, `ExpandedAPISurfacePinTests`, `PromisedSurfaceTests`,
  `EscapingAndMarkdownHardeningTests`, `SheetTableTests`).
- **code shape: 882 → 947 Swift files** (Sources 403 → 441, Tests 472 → 490,
  Plugins 7 → 16); **LOC Sources 140,918 → 141,442 (+524), Tests 134,194 →
  140,027 (+5,833), Plugins 8,572 → 8,703 (+131), total 283,684 → 290,172
  (+6,488)**. largest Swift file 3,643 → 1,797 lines
  (`Tests/WebUITests/SmokeTests.swift`); the largest `Sources/` file is the
  1,789-line fixture `Sources/WebUISmokeTest/BehaviourFixturePage.swift` (largest
  production `Sources/` file 1,420, `WebUIDesignSystem/SwiftUIControlsBridge.swift`);
  largest Plugins file 904 (`Plugins/WebUIDevPlugin/WebUIDevPlugin.swift`).
- **budgets —** whole-JS aggregate 303,623 / 84,677 / 74,435 B ≤ 306,700 / 85,600
  / 75,200 (15 members + 508 B installer); kernel-freeze fold 302,791 / 84,412 /
  74,199 ≤ 305,900 / 85,300 / 75,000 (15 roles); sheet 255,713 / 38,384 / 30,699
  → 255,665 / 38,368 / 30,717 ≤ 258,300 / 38,800 / 31,100; kernel 116,505 /
  30,059 / 26,107 ≤ 117,700 / 30,400 / 26,400. the working sheet lost the dead
  duplicate `@keyframes br-spin` (318,371 → 318,314 B) and its
  `prefers-color-scheme: dark` block now sits at
  `designer/assets/design-system.css:7873`. islands: floor 310,891 → ceiling
  314,000, 9 artifacts measured (chart 653,387 ≤ 660,000, canva 517,630 ≤ 522,900,
  signature 400,134 ≤ 404,200, workspaces 618,080 ≤ 624,300, editor 653,757 ≤
  660,300, counter 352,879 ≤ 356,500, validate 353,480 ≤ 357,100, width-probe
  310,891 ≤ 314,000, smoke bundle 475,485 ≤ 480,300); `budget --strict` PASS.
- **verification —** 5,817 executed tests across 6 target runs / 0 failures
  (baseline 5,705) under `WEBUI_STRICT_TESTS=1`, 5,818 `@Test` lines (baseline
  5,706); known-red release-ladder gates 2 → 0 (baseline `browser-smoke` 112
  passed / 3 failed, `engine-contract-probe` 95 passed / 1 failed); the smoke
  page's interactive-component count is 50; every one of the 62
  `designer/*.mjs` scripts is catalogued in `designer/README.md` in four tiers
  (15 release-gate probes, 24 domain/phase gates, 19 targeted feature probes,
  4 preview/capture utilities), with the probe rung inside `gate release`.
  `Documentation/ASSEMBLY.md` gains the `Hardening/Red_R*` crosswalk (22
  red-first reproducer files across 5 test targets).

## [14.2.0] — 2026-12-29 — mobile/iOS touch ergonomics, interactive calendar, composable host origin guard

- **`WebUICalendar(onSelectDay:)`** — every day button (muted adjacent-month cells
  included) now carries its own click routing pair plus `type="button"`,
  `aria-pressed` and `aria-current="date"` when the handler is supplied; `nil`
  keeps the 14.1 bytes. `onNavigate` buttons also gain `type="button"`.
- **`WebUIKanban.Card(onSelect:)`** — a selectable card with no `href` is a
  button (`role="button"`, `tabindex="0"`).
- **`WebUIAppShell(sidebarOrder:)`** — `.sidebarFirst` (default, byte-identical)
  or `.contentFirst`: `<main>` precedes `<aside>` in the DOM and
  `.app-shell--content-first` paints the rail on the left grid track.
- **`WebUIStatCard(ariaLabel:)`** — an explicit accessible name for the
  interactive card; inert renders ignore it.
- **`HostAuthorizer(resolver:allowedOrigins:guardedPath:)`** — optional `/ws`
  `Origin` allowlist (normalized, absent origin refused), plus
  `normalizeOrigin(_:)`. `AuthenticatedHostService.init` now preserves a
  caller-supplied `config.authorizer`. `SameOriginPath.percentEncode(_:)` is
  public.
- **design sheet touch rules** — `.calendar__nav` is a flex strip (the 2rem grid
  box that crushed its three buttons is gone), global `touch-action: manipulation`
  and `-webkit-tap-highlight-color: transparent`, bare `<select>` min-height,
  `@media (pointer: coarse)` 16 px fields / 44 px targets / 22 px checkboxes,
  `:active` press feedback, and touch-sticky `:hover` rules moved inside
  `@media (hover: hover) and (pointer: fine)`. `SheetClass` gains
  `appShellContentFirst` (1503 → 1504 tokens).
- **kernel iOS recovery** — `visibilitychange` / `pageshow` fast reconnect
  (dead socket redials at once; an open one is pinged with a 4 s pong deadline),
  and `reloadWhenServerReachable` (two refused opens while
  `HEAD /ui/webui-kernel.js` is below 500 reload once, on a 15 s `sessionStorage`
  cooldown).
- **budgets re-pinned** — kernel `117,700/30,400/26,400`, sheet
  `258,300/38,800/31,100`, whole-JS aggregate `306,700/85,600/75,200`, page
  shard `39,200/7,800/6,900`, showcase shard `99,900/16,600/14,200`.

## [14.1.3] — 2026-12-29 — the idle-session grace window

- **idle grace in `SessionStores`:** `markClosed` no longer makes a store
  immediately reapable on the next tick. the registry now counts reaper ticks
  since the last socket closed and only drops a store that has outlived
  `idleGraceTicks` (new public property, default 15 → ~15 minutes at the 60 s
  reaper cadence; `0` restores the old immediate reap). pressure eviction on
  `resolve` is unchanged and still bounds idle stores at `maxSessions`.
  why: on iOS Safari a suspended tab closes its WebSocket, the reaper dropped the
  session store and its router entry within a minute, and the returning tab's
  reconnect was refused with the stale render token — the page stayed visible
  with green hover rings and every control dead (a toggle showed "Waiting on
  info: off" and never moved). keeping the store and router entry through the
  grace lets the client reconnect and flush its queued events. live sessions are
  still never reaped.

## [14.1.2] — 2026-12-28 — the passkey sign-count update door

- **`PasskeyCredential.updating(signCount:lastUsedAt:)` is public:** a persistent
  `PasskeyCredentialStore` implemented outside `WebUIAuth` (an lmdb-backed host store,
  for example) can now implement the `recordAssertion` compare-and-set by rebuilding the
  stored credential through this door — every other member carried over verbatim —
  instead of round-tripping the credential through its `Codable` representation. no
  behavior change to the in-memory store or any ceremony.

## [14.1.1] — 2026-12-28 — the https default-socket fix

- **kernel https default socket:** `createWSClient.connect` derives the scheme from
  `location.protocol` — `wss://` on an https page, `ws://` otherwise — instead of
  always defaulting to `ws://` + `location.host` + `/ws`. a page served over https
  without an explicit `wsUrl` in its `webui-config` meta (pmsys.escalante.golf) threw
  the browser's mixed-content error synchronously at boot, so the link router changed
  the URL and no frame ever reached the server. `new WebSocket(wsUrl)` is now wrapped
  in try/catch (`log.warn('WebSocket unavailable: ' + err); return;`) so one bad URL
  can never abort `init()`.
- **freeze and budget pins:** kernel row 155,116 → 155,298 source / 114,222 → 114,343
  served / 29,422 → 29,461 gzip / 25,578 → 25,601 brotli; kernel-freeze aggregate
  300,508 → 300,629 / 83,775 → 83,814 / 73,670 → 73,693 (ceilings 303,600 → 303,700,
  84,700 and 74,500 held); whole-js budget fold 301,340 → 301,461 / 84,040 → 84,079 /
  73,906 → 73,929 (ceilings 304,400 → 304,500 / 84,900 → 85,000 / 74,700 held); kernel
  row ceiling 115,400 → 115,500.
- **probe:** `designer/https-default-ws-probe.mjs` boots the smoke server behind an
  HTTPS proxy on the non-loopback host `webui.test`, loads the default config (no
  `wsUrl`) over https and requires a `wss://` upgrade answered 101 plus a connected
  engine; a second fixture whose config names an insecure `ws://` URL on the same
  origin proves a throwing `new WebSocket` never aborts `init`.

## [14.0.0] — 2026-12-27 — the hardening release

14.0.0 is the release the hardening program lands in: `hardening-r1`,
`hardening-r2` (tag `ddd0408e`) and the post-r2 Pi 5 efficiency and DX
remediation (18 commits) since 13.0.0. 13.0.0 was the last changelog release —
tags 7.0.0–13.0.0 were never cut. the guide is
`Documentation/MIGRATION_NEXT.md` (Wave A–D cuts and new doors, §13–§15).

- **round-2 hardening (`hardening-r2`, tag `ddd0408e`):** Wave A folds the
  client engine into one kernel source (`designer/assets/webui-kernel.js`) plus
  seven feature modules and deletes the `anchor.js`/`table.js`/`filter.js`/
  `forms.js` shards; Wave B is the SwiftUI-grade core API (typed `StyleDecl`
  vocabulary, lean `WebUIDocument` + fluent modifiers, native `<dialog>`
  lightbox, `Route.dropZone`/`UploadPolicy`, `PasswordLoginCeremony`,
  `WebUISheetTable` cell regions, seeded pages + `@Environment(\.principal)`);
  Wave C is the single `IslandBundle` artifact and `ClientFeature` protocol;
  Wave D is the whitespace-collapsing `minifyCSS` pass and the one-authored dark
  pass with a derived token-only `@media` rule. the breaking cuts that rode with
  it — `WebUIGantt.Bar(start:span:)` in percent of the track, `VStack`'s
  `.stretch` default, `WebUIToast.milliseconds` now package, `WebUIToastStack`'s
  `.topTrailing` default, `FormValues` moved to `WebUIWire`, and the
  `data-theme`/`data-theme-mode` split — are indexed in
  `Documentation/MIGRATION_NEXT.md`.
- **Pi 5 efficiency (post-r2 remediation):** `DesignSystemAssets`'s
  declared-sheet cache is an LRU capped at 64 entries (1,000 distinct 8-class
  sets: 53.8 MB → 3.2 MB RSS delta); `ShardGuard`'s scan moves off the diff lock
  and `broadcast` is grouped by shard; `WebUIServerConfig.pi5_2GB().maxBodyBytes`
  is 256 KiB (262,144); `TableSort` keys are pre-extracted and `TableFilter` /
  `FilterPanel` scans are hoisted and linearized (table ordering ~4.5–5× faster,
  filter input 2.4× faster); `@StyleScope` compile-time folding covers the
  round-2 `StyleDecl`/`ColorToken` tables (closed branch-free literals fold;
  composed or branched scopes degrade to `StyleCompiler.write` with a note); the
  constrained tier skips view transitions; `upload.js` forwards the file's
  `sha256` on completion.
- **typed doors (24 additive symbols):** `HandlerOutcome.unchanged`,
  `HTMLEvent.keymap`, `MediaQuery`, `LiteralDOMTarget` (failable `init?(_:)`),
  `Select(ariaLabel:)`, `LabeledField(class:)`, the lean
  `WebUIDocument(title:runtimeConfig:includeRuntime:body: ViewNode)`,
  `WebUIServerConfig.renderFailure(_:)` (used as
  `onRenderFailure: WebUIServerConfig.renderFailure { … }`),
  `WebUIServer.broadcast(patches:)`, `UploadPolicy.allows(contentType:)` /
  `allows(_:)`, `UploadedFile.sha256`,
  `PasswordLoginCeremony.logoutToken(secret:lifetime:)`,
  `ElementAttribute.inlineStyle(_:_:)` / `inlineStyle(_:)`,
  `EmbeddedStyleDecl.padding(_:)`, and the `PasskeyAutofill` input testHook.
  **no source-breaking change in the post-r2 remediation; the frozen surface
  grows by 24 additive symbols** (`12,456 → 12,480` across 13 modules).
- **contrast and layout:** four WCAG AA contrast groups fixed (every audited
  light and dark pair ≥ 4.5:1), plus the narrow-card inline-edit fix, the
  vertical-wizard connector, the `.chart__svg` 92 % width floor kept as
  `calc(var(--chart-w, 0px) * 0.92)` (no narrow shrink), and
  `::view-transition { pointer-events: none }`.
- **kernel freeze, budget and plugin:** the kernel freeze and budget rows are
  re-pinned to the post-r2 measurements — kernel 155,116 → 114,222 / 29,422 /
  25,578 (pin 115,400 / 29,800 / 25,900); `upload.js` 21,650 → 15,269 / 5,206 /
  4,561 (pin 15,600 / 5,400 / 4,800); served sheet 253,515 / 37,855 / 30,351
  (ceilings 256,100 / 38,300 / 30,700); consumer shard 39,376 (84.5 % prune,
  ceiling 39,800); whole-JS aggregate 301,037 / 83,936 / 73,830 ≤ 304,100 /
  84,800 / 74,600; kernel-freeze aggregate 300,205 / 83,671 / 73,589 ≤ 303,300 /
  84,600 / 74,400. `WebUIBudgetPlugin` enumerates with POSIX calls and runs
  unsandboxed since R1-D1; `@StyleScope` diagnostics name the scope, member and
  sub-expression that failed to fold.
- **measured:** **5,602 tests** across 6 target runs (5,604 `@Test`
  lines / 5,602 declarations) / 0 failures; frozen surface **12,480 symbols across 13
  modules** (`12,456 → 12,480`, +24; `11,278 → 12,480`, +1,202 since 13.0);
  WASM islands — canva 513,923 · chart 649,305 · counter 354,565 · editor
  650,610 · signature 393,790 · validate 353,145 · width-probe 310,652 (floor)
  · workspaces 614,740 · smoke bundle 474,024; showcase page shard 97,833,
  heaviest page shard `blocks-sidebar-*` 37,674; showcase artifact 181,995 bytes
  (the in-process pin stays 172,736).
- **docs:** `Documentation/API.md`, `MIGRATION_NEXT.md`, `DESIGN_SYSTEM.md`,
  `ISLANDS.md`, `ARCHITECTURE.md`, `KERNEL.md`, `PI5_2GB_BUDGETS.md`,
  `GETTING_STARTED.md`, `STABILITY.md`, `CHARTS.md`, `DEPLOYMENT_PI5.md`,
  `README.md`, `SKILL.md`, `AGENTS.md` and the `webui-design-system` skill are
  synced to the measured state; the doc-snippet gate compiles 72 snippets across
  22 documents with 0 diagnostics.

## [13.0.0] — 2026-12-13 — the string-free release

13.0 takes the strings out of the render path. a style declaration is a closed
sum that stores no `String`, a spacing step is a number instead of a named case,
a stack's gap is a typed rule instead of an inline `style=` declaration, and a
host's style catalog can be folded to bytes at compile time. one type is
deleted — `SpaceToken` — and one is demoted to a bridge — `CSSDeclaration`. the
migration guide is `Documentation/MIGRATION_13_0.md`, and its `px / 4` table is
the one mechanical step a call site needs.

- **breaking (`SpaceToken` deleted):** the 12-case spacing enum and its
  `cssVariable` are gone. `Space` is a `UInt16` step count with the same
  literal door: `4` is `var(--space-4)`, `7` is
  `calc(var(--space-1) * 7)`, and a step is 4px (`--space-1` is `0.25rem`). the
  token-named doors move with it — `.padding(.four)` → `.padding(4)`,
  `.padding(.top, .four)` → `.padding(.top, 4)`, `StyleVar<SpaceToken>` →
  `StyleVar<Space>`. `Space` conforms to `StyleValue` and `CSSWritable`.
- **breaking (`VStack`/`HStack(spacing:)`):** `spacing: Int = 8` (px, written
  inline as `gap:<n>px;`) is now `spacing: Space = 2` (8px) with a
  `spacing: CSSLength` overload; the stored property is `gap: StyleDecl` and the
  gap is a harvested rule — `class="vstack align-flex-start w-hzggehd5"` plus
  `.w-hzggehd5{gap:var(--space-2);}` in `@layer host`, nothing inline. the
  alignment class is a compile-time `StaticString` per case. **`Grid(spacing:)`
  is unchanged** (`Int`, px, inline), so a converted stack and an unconverted
  grid read differently — convert per site.
- **breaking (`StyleDecl` is a closed sum):** the factories keep their names and
  signatures but carry typed values instead of a `(property, value)` string pair
  (17 bytes of payload in a 24-byte stride). `CSSRule`, `CSSKeyframes` and
  `CSSFontFace` take `[StyleDecl]`. `property` and `value` remain as projections
  of the byte pass.
- **deprecated-in-fact (`CSSDeclaration`):** the pair door survives only as a
  `@_disfavoredOverload` bridge on `CSSRule` that lowers each pair to
  `.custom(property, RawCSSValue.authored(value))`. nothing in the framework
  builds one, and it retires with the type; `TokenOverrides.declarations()` is
  the last internal site on it.
- **new:** `RawCSSValue` — the one raw escape hatch, with an `authored(_:)` door
  that works in an embedded build, an `init?(validating:)` door that refuses
  `;`, `{`, `}`, `/*` and `</style`, an `isValid` verdict, and an
  `ExpressibleByStringLiteral` conformance that is **host-only**.
- **new:** the two byte sinks — `CSSWritable.writeCSS(into:)` (with
  `foldCSSHash(into:)` as the default token fold) and
  `HTMLAttributeWritable.writeAttribute(into:)`, which `AttributeRepresentable`
  now refines so a custom attribute writes into the caller's buffer instead of
  returning a `String`.
- **new:** the `@StyleScope` macro (declared in `WebUIWire`, implemented in the
  `WebUIDesignSystemMacros` target). it synthesizes
  `allStyles` and a byte-sink `writeStyles(into:)` for an enum of `static let`
  styles and, when every member is a closed `Style([...])` literal, folds the
  `@layer host` sheet to a byte literal at compile time. a composed member (a
  variadic helper, a computed `static var`, a style with branches) degrades the
  scope to `StyleCompiler.write` — the same bytes — and reports one compile-time
  `note`. the host enum must be `internal` or wider: a `private` scope cannot
  satisfy `StyleScope`'s witnesses.
- **new:** `Style.overriding(_:)` replaces the declaration that names the same
  property **in place**; `Style[property: CSSProperty]` reads a declaration back
  by the css property it names.
- **measured:** frozen surface **11,278 symbols across 12 modules**
  (`11,059 → 11,278`, +219); 174 `DesignToken` cases; 96 public `WebUI*` structs
  in `WebUIDesignSystem`; 4,231 `@Test` declarations across 6 test targets;
  `StyleDecl` at 67 factories across 58 names; the showcase artifact **172,029
  bytes** (the `markup` door, −3,074 from 175,103); `WebUIProbe bench` on a
  release build — **32,872 allocations** and ~5.1–5.5 ms per showcase render
  (173,574 bytes through the typed document door).
- **unchanged on purpose:** `Grid`, `Spacer` and `ZStack` keep their `Int`/inline
  emission; a grid's gap shares one declaration with its track list, `Spacer`'s
  `minSize` is a floor, and a stack's gap is the only one with a step scale.

## [12.0.0] — 2026-12-12 — the retirement release

the declarations the `5.0`–`11.0` cycles carried as `@available(*, deprecated, …)`
let a consumer migrate screen by screen. `12.0.0` removes them: every one
is **deleted**, not flipped to a tombstone, and three files go with them —
`Sources/WebUI/Switch.swift`, `Sources/WebUIDesignSystem/WebUIVirtualList.swift`
and the `@StyledElement` macro's implementation. the migration guide is
`Documentation/MIGRATION_12_0.md`; there is no compile-error shim this time.

- **breaking (design system, 47):** the deprecated component twins are gone —
  `WebUIButton`, `WebUIInput`, `WebUIAlert`, `WebUITabs`, `WebUIProgress`,
  `WebUIModal`, `WebUICircularProgress`, `WebUINavbar`, `WebUIButtonGroup`,
  `WebUIDisclosure`, `WebUICollapse`, `WebUIBottomSheet`, `WebUIDrawer`,
  `WebUIPopover`, `WebUIMenu`, `WebUIContextMenu`, `WebUISeparator`,
  `WebUISlider`, `WebUIToggle`, `WebUIStepper`, `WebUIField`, `WebUIToggleGroup`,
  `WebUIDatePicker`, `WebUIListView`, `WebUITabBar`, `WebUIVirtualList` — plus
  the typed-door extensions that went with them, the nine legacy slot
  conformances, the four `@StyledElement`-family declarations (`ClassAxis`,
  `@Axis`, `@Part`, `@StyledElement`), `DesignSystemAssets.stylesheetURL(for:
  String)` and the `WebUIDocument` `UnsafeMarkup` body initializer. the
  canonical controls are `Button`, `TextField`/`SecureField`,
  `Slider`, `Toggle`, `Stepper`, `ProgressView`, `TabView`, `Dialog`, `Drawer`,
  `Popover`, `Menu(items:)`/`MenuItem`, `DisclosureGroup`, `ControlGroup`,
  `NavigationStack`, `LabeledContent`, `List`, `DatePicker`, `Divider` and
  `Label`.
- **breaking (core, 29):** the 26 string/int style modifiers
  (`font(size:weight:)`, `foregroundColor`, `backgroundColor`, `padding(_: Int)`,
  `margin`, `maxWidth`/`minWidth`/`minHeight`, `display`, `flex`,
  `style(String, String)`, `border(String)`, `cornerRadius(String)`, `classes`,
  `addClass`), `CSRFProtection.token(for: String)`, the `HTMLDocument`
  `UnsafeMarkup` body initializer, and `Switch`.
  the replacements are the typed tokens, `.frame`, `.styled(_:)`, a
  `CSRFScope`, a `@ViewBuilder` document body and `Toggle.toggleStyle(.switch)`.
- **breaking (wire, 11):** the `DOMTarget` raw-value token bridge, the six
  `DragDrop` string doors, `ElementBuilder`, `FieldID.init(stringLiteral:)`,
  `RegionID.init(stringLiteral:)` and `Label(_:for: String?)` are gone; a
  `DragGroup`, `@IDScope`/`MintedDOMTarget`/`ElementID`, `ViewBuilder`, the
  `FieldID`/`RegionID` initializers and the typed `for:` doors (plus the new
  `Label(_:class:)`) replace them.
- **breaking (server, 1):** `ExtensionManifest.init?(id: String, …)`; the
  identity is an `ExtensionID`.
- **new (landed before the deletion, so the fold had a target):** the core
  `Drawer` + `DrawerStyle`, `MenuItem`/`Menu(items:target:onSelect:)` +
  `MenuStyle`, the stateless `TextField`/`SecureField`/`Slider` doors,
  `Toggle.toggleStyle(.button)`, `TabView.Tab.closable` +
  `TabViewStyle.windowStrip`, `Label(_:class:)`, and `SheetClassText` in
  `WebUIWire`.
- **measured:** 14 library products across 44 targets (17 regular, 13
  executable, 1 macro, 7 plugin, 6 test); frozen surface **11,059 symbols across
  12 modules** (`11,407 → 11,059`, −348); 96 public `WebUI*` structs; 174
  `DesignToken` cases; 4,075 tests executed / 4,078 `@Test` declarations across
  6 test targets; 7 shipped js files at 360,307 bytes (`plugin budget` PASS);
  the showcase artifact 176,238 bytes (the in-process render pin 175,103).
- **known debt:** `button--md`, `input-wrapper`, `input__help` and `modal` are
  still declared by the sheet and emitted by no rendered page; they stay in
  scope for a later pruning pass and are recorded in
  `Tests/WebUITests/orphan-class-baseline.txt`.

## [11.0.0] — 2026-12-12 — the identity release (untagged)

every string that named something — a dom id, a label reference, an island
grant, a room, a session, an upload, a storage key, a drag board, a page scope —
became a typed value whose rendered spelling is derived, not chosen. the guide
is `Documentation/MIGRATION_11_0.md`; the two source breaks are the dom-target
id spelling (`id-h7xtx83y` → `i-2osqbuby`, prefix *and* digits) and the
`@IDScope` limit.

- `DOMTarget`'s identity is the 8-byte `IDToken`; `@IDScope`/`@AnchorScope` and
  `ElementID` are the authoring doors, and `Label(_:for:)`/`Input(_:)` take them.
- `FormField` carries a minted `id`/`for` token beside its readable `wireName`;
  `FormField.obfuscated(_:)` and the typed multipart subscript land.
- `SurfacePalette` gives the canvas the dom sheet's colours; `StyleDecl` reaches
  64 typed factories.
- four types are renamed (`WebUIHostInput`, `CanvasTextAlignment`,
  `SelectionAnchor`, `ToneEmphasis`).

## [10.0.0] — 2026-12-12 — the compile-time surface (untagged)

styles, sheet class names, dom identity, form fields, csp directives and
fragment patches became Swift value types, and the design system's class
vocabulary is generated from the shipped sheet. additive: a 9.x page compiles
until it takes a new door. the guide is `Documentation/MIGRATION_10_0.md`.

- `Style`/`StyleScope` fold a page-scoped rule onto the element; the
  `SheetClass` catalog (1,828 selectors today) is generated from
  `design-system.css`; `PageScope` makes the shard a typed name.
- `FormField`/`Label(_:for:)`, `ContentSecurityPolicy`, `FragmentPatch` and
  `HandlerOutcome` are the typed doors for forms, headers, patches and answers.
- the document body gains its `@ViewBuilder` door; the `UnsafeMarkup` body is
  deprecated.

## 9.0.0

no `9.0.0` release is recorded in this repository — no tag, no changelog entry,
no guide. `Documentation/MIGRATION_10_0.md` is titled *from 9.x* because the
surface it retires was designed under that number; the release it actually
documents is `10.0.0`.

## [8.0.0] — 2026-12-12 — the desktop-ecosystem release (untagged)

the package collapsed from **60 targets to 43** (as measured then), the
render/target graph was re-layered, the plugin verbs were consolidated, and
fifteen duplicate or decorative components were deleted. most consumer code
compiles unchanged; the work is imports and CI commands. the guide is
`Documentation/MIGRATION_8_0.md`.

- one wire leaf: `WebUISharedCore`, `WebUIMarkup`, `WebUIIslandWire` and
  `WebUICore` fold into `WebUIWire`/`WebUI`; `WebUIState` → `WebUIServer`,
  `WebUIPasskey` → `WebUIAuth`, `WebUIDesignSystemCore` → `WebUIDesignSystem`.
- islands move to `WebUIWire` + `WebUIClientRuntime`; 8 MiB pre-grow becomes a
  2 MiB start / 64 MiB ceiling with a capability grant.
- command verbs consolidate to `dev`, `gate`, `showcase`, `wasm-island` and
  `budget`; `WebUIChip`, `WebUISelect`, `WebUISpinner` and 12 decorative shells
  are deleted.

## [7.0.0] — 2026-12-12 — the unified chart engine (untagged)

`WebUIChart`'s builder-and-wrapper grammar is replaced by one value-driven
engine shared by the server view and the wasm capability island: a chart is a
`ChartSpec` (an array of `ChartMark` values plus one config), and marks are
static factories (`.bar`, `.line`, `.sector`, …) rather than nine `*Mark: View`
structs. the guide is `Documentation/MIGRATION_7_0.md`.

- `ChartColor` becomes `.automatic`/`.slot(_:)`/`.token(_:)`; timestamps are
  `UInt64` epoch through `Plottable.timestamp(_:)`.
- `Chart.island(interactive:)` / `ChartIsland` land; `WebUIBarChart`,
  `WebUILineChart` and `WebUIDonut` are retired in favour of `Chart`.

## [6.0.0] — 2026-12-02 — the 1.x–4.x surface is retired

the 136 declarations the `4.0`–`5.0` cycle carried as `@available(*,
deprecated)` became `@available(*, unavailable)` tombstones whose message names
the replacement, and the `SelectionQuote` behaviour (reply-with-section) landed
beside it. the guide is `Documentation/MIGRATION_6_0.md`.

- the shims are not deleted, they are unusable: the compiler names the
  replacement at the call site.
- because symbolgraph-extract excludes unavailable declarations, the frozen
  surface reads the flip as a removal: 6,316 → 6,173 symbols (143 lines).

## [5.0.0] — 2026-12-02 — the flat arena, render-time wiring, and capability islands

one major release carrying six program slices (`LP1` arena, `LP3` typed behaviour
attributes, `LP5` `ForEach`/`ClassName`/`CSSLength`, `LP2` render-time control closures,
`LP4` the naming/absorption pass, `LP6` capability islands). the migration guide is
`Documentation/MIGRATION_5_0.md`; the island authoring contract is
`Documentation/ISLANDS.md`.

- **breaking (LP1):** the generic view tree is gone. one flat arena: every block builds
  a `ViewNode`, every modifier returns a `ViewNode`, and the containers
  (`Element`, the 14 primitives, 11 layouts, `ErrorBoundary`, media, all 17
  design-system containers) are non-generic on `ViewNode`. `TupleView`,
  `OptionalView`, `EitherView`, `RepeatedView`, `ErasedViews`, `ElementGroup`,
  `blockIsEmpty`, `ModifiedView` and `AnyViewModifier` are **removed** (not
  deprecated) — a stored builder product becomes `ViewNode`, and a modifier chain's
  type is `ViewNode`. `View.render(into:)` is unchanged, so a view that wrote only
  that needs no edit.
- **breaking (LP2/LP3/LP5):** controls carry one render-time `ControlBinding`
  (`.onClick(id:perform:)`, `.onChange`/`.onInput`/`.onSubmit`, `.onAction(_:id:on:)`)
  instead of returning `[FragmentUpdate]`; behaviour attributes have a typed
  `ElementAttribute` spelling (`.behavior(_:)` / `.attribute(_:)`); `ForEach` is
  non-generic over any `Sequence` with a non-escaping body; `ClassName` composes and
  `CSSLength` types the style door. `@Wired`/`@WireGroup`, `attributeText`,
  `controlAttributes(...) -> String`, the 1.x `EventHandler` overloads and the
  `String` `width`/`height` doors are **deprecated in 5.0.0, removed in 6.0.0** —
  they still compile and render the same bytes.
- **breaking (LP6, ratified as a break at 5.0.0):** capability islands collapse to one
  protocol and one mount view. `Island` now takes an `Input` (defaulting to `String`),
  a `resizes` flag and `body(_:width:) -> ViewNode`; `ResizableIsland`,
  `TypedIsland`, `TypedResizableIsland`, `IslandRegion`, `ResizableIslandRegion`,
  `TypedIslandRegion`, `TypedResizableIslandRegion` and `TypedIslandEntry` are
  **removed, not deprecated** — there are no `@available` stubs. the replacements are
  `Island` + `IslandView` + `IslandEntry.run`, `resizes` instead of the refinement,
  and `Input` instead of `TypedIsland`. zero external conformers existed.
- **new:** `InteractiveIsland` — one `State` per region, `reduce` as the only mutation
  door, and `.islandAction(_:)` on a control. the engine calls the artifact's
  `webui_dispatch_event`, so a click reduces that region and patches it with **zero
  websocket frames**. the five-export wire is uniform (`webui_input_ptr`,
  `webui_frame_ptr`, `webui_frame_len`, `webui_render_region`,
  `webui_dispatch_event`); a static island's dispatch returns `0`.
- **new:** `@IslandPayload` generates a typed payload's codec from its stored
  properties (`IslandWriter`/`IslandReader` are the public cursors) — fixed-width
  big-endian, u16 string/array counts, a one-byte presence tag for optionals — where
  5.0's first cut hand-rolled ~65 lines of `UnsafeMutableRawPointer` per payload.
- **new:** `plugin wasm-island --all` cross-builds every `*Island` product, gzips each,
  audits the dependency graph, symbols and exports, and writes a deterministic
  `.build/wasm-islands/IslandsManifest.json`. the `WebUIEmbedPlugin` build tool consumes
  that record into `WebUIIslandAssets`, so a host serves each artifact at a
  content-addressed `immutable` `/__assets/webui-<name>.<sha8>.wasm` **and** a
  `no-store` alias, and a page publishes `RuntimeConfig(islandURLs:)` to prefetch the
  hashed url. `WEBUI_REQUIRE_ISLANDS=1` makes a missing manifest a build failure.
- **measured:** `swift test` **2,654 / 0 across ten executables** (306 suites); frozen
  surface **6,186 symbols across 15 modules** (+105: `WebUIIslandWire` 91,
  `WebUIChartSpec` 14 — both were previously unpinned while `WebUIIslandWireRAW`
  depended on the wire); engine 82,603 raw / 18,900 gz against its 82,700 / 19,300 pin;
  four island artifacts at 345,807–378,452 raw / 144,529–155,891 gz against a
  400,000-per-file ceiling. the arena walk is the floor: a probe rendering one `Raw`
  node still strips to 322,243 bytes, so the DSL costs ~24 KB over a bare embedded
  module and 4.x's ~164 KB string islands are not reachable without a different
  embedded renderer.
- the release gate (build, test, arena depth, budget, smoke, fullstack-smoke,
  browser-smoke, bench, frozen surface, `wasm-island --all`) is recorded in the release
  commit body.

## [4.0.0] — 2026-11-22 — the element layer

the typed element is the general authoring path. `Tag` is an open, validated
struct (97 content tokens, 9 void names, custom-element grammar), `Element`
carries a typed `[ElementAttribute]` bag (37 cases plus the audited `.custom`
door), and `VoidElement` is the explicit void path. the primitives and the
design-system pilot/sweep render through the same `parsed()` ->
`mergeAttributes` -> `serializeAttr` serializer; every rebased primitive is
byte-identical. `StyledElement` refuses a void tag with a compile-time
`Diagnostic` (never a `fatalError`). docs: `API.md` -> **Element authoring**,
`DESIGN_NOTES.md`, `ARCHITECTURE.md`, `MIGRATION_4_0.md`, `STABILITY.md`, and
the consumer skill.

- **breaking:** `Tag` enum -> struct; an exhaustive switch or a
  `Tag(rawValue:)`-returns-nil probe must migrate. `Element.className` and
  `Element.id` are gone, replaced by `Element.attributes`; `Element(.img)`
  traps (use `VoidElement(.img)`); an invalid `.custom` name traps; duplicate
  arbitrary `Input` keys fold first-wins; `WebUIAvatar` drops an unsafe `src`.
- **byte parity:** `Div`, `Span`, `Heading`, `Paragraph`, `Label`, `Link`,
  `Button`, `Input`, `Select`, `TextArea`, `WebUIBadge`, `WebUIStat`,
  `WebUIChip`, `WebUISpinner`, `WebUIDescriptionList`, `WebUIAvatar` and
  `WebUIAspectRatio` keep their pre-4.0 bytes (the avatar unsafe-src case is
  the one declared delta). `.style` canonicalizes to `prop: value;`.
- **measured:** `swift test` 2,099 / 0 across nine executables; frozen surface
  5,693 symbols (+126 net: +128 added, 2 removed); bench showcase 6,693 µs
  (+5.1% vs 3.2.0), smoke 91.3 µs (+7.9%), bytes identical. the release gate
  (budget, smoke, fullstack, browser) is recorded in the release commit body.
- the migration guide is `Documentation/MIGRATION_4_0.md`.

## [3.2.0] — 2026-11-15 — the four framework requests a consumer deferred

the four affordances `arc-agent` named during its deferral-remediation program,
each one landed as a measured contract with a probe row that failed first. they
remove four consumer workarounds: a re-spelled wire constant, two dead css
rules, a `<head>` strip, and a popover a second click could not close. `swift
test` 1,957 / 0 across nine executables, `budget` PASS (the extension's ceiling
moved — see below), `behaviour-probe` 180/180, frozen surface 5,567 symbols
across 11 modules (+1).

- **`WebUIServer.pageRegionID` is public** — the element id a document's page
  region carries (`"webui-page"`) was internal, so a consumer that needed to
  target the patchable root re-spelled the literal. the constant is now part of
  the frozen surface. no bytes move: a `public` adds no shipped markup.
- **a drag over an upload zone paints `data-upload-active`** — the upload
  binder already prevented `dragover` but exposed no state, so a consumer's
  drag affordances had no producer. the binder now marks the zone while a drag
  is over it, with a related-target-aware depth so crossing the zone's own
  children never flickers; `dragleave` clears only when the pointer truly
  leaves, and `drop` plus a document-level `dragend` (a real `dragend` fires on
  the drag source, not the zone) clear it unconditionally. `dragover` stays
  prevented — the affordance is additive. the sheet styles
  `[data-upload-active]` with the same tokens as `.dropzone--hover`, and
  `Documentation/BEHAVIOUR.md` names the attribute.
- **the whole-page refresh fragment carries no `<head>`** — a `.refresh` whose
  changed bytes sit outside every region ships the document as the
  `#webui-page` replacement; a document-shaped fragment is parsed in the
  replaced element's context, so the head's nodes arrived as body siblings (the
  csp meta outside a head is not a policy). the fragment now drops the `<head>`
  element; the marker guard still tests the unstripped document, the HTTP
  whole-document render still carries its head, and the render snapshot/baseline
  input is unchanged. a consumer's guarded strip finds no head and passes the
  payload through.
- **a second click on a server-armed trigger closes its popover** — the panel's
  `data-open` is a one-render server latch, so the engine's outside-click
  removed the attribute and the same click's server event re-armed it (serial
  `15→16`). the extension now records the control that opened a
  `[data-open][data-dismiss]` layer and, on a click from that control, removes
  `data-open` and suppresses the component event before the delegator sees it.
  `Escape`, outside-click and mutual exclusion keep their existing paths; a
  non-matching click is never swallowed.

the extension was the only shipped surface to move, and its ceiling was
re-pinned to the smallest hundred strictly above the measurement (never
padded): engine 80,200 raw / 18,600 gz, extension 38,700 / 9,000, sheet and
shell unchanged.

## [3.1.1] — 2026-11-15 — the five contracts a consumer measured

a patch release with no new public surface: five defects in emissions that were
already shipping, each one measured in a consumer before it was fixed here, each
one now pinned by a probe row that failed first. `swift test` 1,956 / 0, `budget`
PASS (both the engine's and the extension's ceilings moved — see below),
`behaviour-probe` 166/166, frozen surface unchanged at 5,566 symbols.

- **a roving group counts only the kids it can render** — `data-roving` bound
  every `button`/`[href]`/input in the group, rendered or not. collapsing a
  bucket that held the active row and re-binding left the group's one
  `tabindex="0"` on a row inside the collapsed `<details>`: zero tabbable rows,
  and Tab left the list entirely. the binder now drops candidates that are not
  rendered — `checkVisibility` where the engine has it (`visibilityProperty` +
  `contentVisibilityAuto`, which is what catches a closed `<details>`: its
  content keeps a full-size box under `content-visibility:hidden`), else
  `display:none` / `visibility:hidden` / zero client rects. excluded kids still
  carry `tabindex="-1"` so re-opening the bucket cannot add a second tab stop,
  and a group with nothing rendered (a combo panel before its first open) keeps
  the full set so the mount-time tab stop exists.
- **`FocusInto` no longer stamps a natively focusable target** — `data-focus-into`
  and `data-skip-to` added `tabindex="-1"` to any target without the attribute,
  including a `button` or an `a[href]`, quietly taking it out of the tab order it
  already belonged to (consumers compensated with `tabindex="0"`). both sites now
  stamp only when the target has no intrinsic focusability (`a[href]`, `button`,
  `input`, `select`, `textarea`, `[tabindex]` are left alone); the `div`/region
  case still gets `-1`, which is what makes the move land.
- **the token palette answers Enter from the source field** — the gated
  `FilterList(token:)` form selected on Enter only when a `[role=option]` was the
  active element, so with the caret in the composer Enter fell through to
  `data-submit-on-enter` and sent the half-typed command. the panel now carries a
  highlight (`data-highlight` on the lit row, `aria-activedescendant` on the
  field), established on the first visible row when the panel opens or the query
  changes; `ArrowDown`/`ArrowUp` in the field walk the visible rows and Enter
  selects the lit one and stops the event before the submit handler sees it. the
  whole-field form is untouched — it is a filter, not a menu.
- **a modal's declared return beats the pre-dialog memory** — `restoreModalFocus`
  restored only the control that held focus before the dialog, and dropped that
  memory on its first call even while the overlay was still up, so an Escape that
  closed the dialog by a server patch restored nothing. the engine now reads the
  `data-focus-return` declaration on the close control when focus enters the
  overlay and restores in precedence order: the declared id while it resolves,
  the memory as the fallback. the memory is cleared only once the overlay is gone.
- **a refused copy toasts the failure** — a rejecting
  `navigator.clipboard.writeText` fell through to the legacy `copyText` and its
  `done()` ran unconditionally, so the toast said `Copied` whether or not
  anything reached the clipboard. a rejection is now an answer (`Copy failed`, no
  legacy retry), and the legacy path reports what `execCommand('copy')` actually
  returned. 3.1.0 declined this row as unprovokable; it is provokable by
  injecting a rejecting `navigator.clipboard` into the probe page before the
  click.

the shipped bytes moved, so both moving ceilings were re-pinned to the smallest
hundred strictly above the measurement (never padded): engine 80,200 raw /
18,600 gz, extension 34,600 / 8,100, sheet and shell unchanged.

## [3.1.0] — 2026-11-14 — the four behaviors a consumer's last overlay needed

measured gaps, not conveniences: each of these was blocking one of a consumer's
last hand-written client lines. four additive behaviors, one fix, one guard.

- **`FilterList(token:)`** — the prefix-gated form a composer's slash menu
  needs. `FilterList(source:token:)` emits one attribute value,
  `prefix|source`; with no prefix the value is the source alone, byte-identical
  to 2.17.0. with one, the query is the last whitespace-delimited token **before
  the field's caret** with the prefix stripped, the panel carries `data-open`
  only while that token starts with the prefix, and `FilterInsert` replaces that
  whole token — prefix included — with the template's output (the
  `data-filter-clear` stripping is implied, so a gated region needs no second
  marker). an empty/whitespace token, or one without the prefix, closes the
  panel and leaves every item visible. the gate reconciles on input, focus, a
  click inside the region and `selectionchange`, so a caret moved by the mouse,
  by arrow keys or programmatically is the token's own truth.
- **`FocusInto(id:)`** — focus an id inside a region a patch has just inserted
  or replaced (`data-focus-into`), with the empty value meaning the region
  itself. the binder takes focus only while the live one is vacant
  (`body`/null) or sits **outside** the region, so a field the reader is using
  inside it is never yanked; a target with no `tabindex` gets `tabindex="-1"`
  (the `data-skip-to` door).
- **`FocusOnAppear()`** — focus an element when it appears
  (`data-focus-on-appear`): on boot when it is already rendered, and after a
  patch that inserts or replaces it, with the caret at the end. the guard is
  narrower than `FocusInto`'s — focus is taken only when **nothing** holds it —
  and `preventScroll` keeps a boot-time bind from moving the document.
  precedence, documented on both: `FocusInto` wins when both sit on one element,
  and `data-focus-return` (which restores after the bind pass) wins over both.
- **the draft store clears with the control** — a control carrying both
  `data-clear-on-submit` and `data-draft-id` had its control cleared but its
  store entry (`webui-draft:<identity>`) kept, so the replacing patch that
  answered the submit refilled the field through `syncDrafts()`. `onDocSubmit`
  now removes the entry in the same pass, guarded like every other
  `sessionStorage` touch. one line, in the function that already owned the
  clear.
- **`data-copy` inside a `<summary>`** — the activation copies and no longer
  also toggles the disclosure: the binder `preventDefault`s when a `summary`
  is an ancestor (never when the copy control *is* the summary).

not taken: reporting a failed `navigator.clipboard.writeText` in the toast. the
fallback (`execCommand('copy')`) is what a failure lands on, and the probe has
no way to force both paths to fail without patching the runtime in-page — an
unprovable claim, so the untested branch was not added.

measured at the tag: 1,956 tests / 0 failures; frozen surface 5,566 symbols
(5,546 + 20: `FilterList.init(source:token:)`, `FilterList.token`,
`FilterListAttribute.init(source:token:)`, `FilterListAttribute.token`,
`FocusInto`/`FocusOnAppear` and their attributes); budget PASS (engine
79,587/18,446, ext 31,027/7,362, sheet 325,766/45,622, shell 1,514/539);
`behaviour-probe` 149/149 (128 before, +21 rows).

## [3.0.0] — 2026-11-13 — the overlay-elimination close

the ten-capability program that lets a consumer delete its last client overlay
JavaScript. annotated minors, one per capability:

- **2.11.0** — the upload wire: `UploadDestination.folder(path:)` is a relative
  directory, the engine sends the composed `<dir>/<name>` as `X-Upload-Path`,
  the route's `{path}` answer is authoritative, and `UploadNameTemplate`
  composes collision-free names (`{name}`, `{ext}`, `{ts}`, `{seq}`).
- **2.12.0** — `@Wired` accepts `HandlerOutcome` as well as `[FragmentUpdate]`
  (the return type picks the registration), and `WebUIServer.refresh(session:)`
  is the producer's door to the same refresh pass.
- **2.13.0** — follow across appended and streamed-text deltas, and
  `data-reading-keys` (layer-aware Escape).
- **2.14.0** — focus return by opener id across a server round-trip (including
  empty-fragment removals) and T26 (a replaced button keeps focus by id).
- **2.15.0** — `FilterList(source:)`, `FilterInsert`/`FilterTemplate`/
  `FilterClear` write-back, combo/drawer `data-open` state with the 860px
  drawer breakpoint and scrim, and the general `data-dismiss` arming rule.
- **2.16.0** — `DraftSeed` (`data-draft-value`): an identity change takes the
  server's seed, the same identity keeps the reader's keystrokes.
- **2.17.0** — `SubmitOnEnterMode` (bare legacy / plain / meta, IME-safe) and
  the normative `aria-pressed` theme-selected contract.
- **3.0.0** — `DrawerToggle` (the missing typed door for `data-drawer-toggle`),
  the measured closeout in `Documentation/STABILITY.md`, and the program's
  frozen-surface/budget baseline.

measured at the tag: 1,950 tests / 0 failures; frozen surface 5,546 symbols;
budget PASS (engine 79,587/18,446, ext 28,558/6,935, sheet 325,766/45,622);
behaviour-probe 128/128, browser-smoke 84/84, smoke 22/22, fullstack 24/24,
showcase-ws 10/10.

## [unreleased] — application state and the multi-tenant host

### added

- **submit-on-enter modes** — `SubmitOnEnter(mode:)` gains `SubmitOnEnterMode`
  with three values. `legacy` (the `SubmitOnEnter()` default) emits the **bare**
  `data-submit-on-enter` byte-identically to before: `Enter` without `Shift`
  submits a single-line control, and a `textarea` stays exempt. `plain` emits
  `data-submit-on-enter="plain"` — `Enter` submits, `Shift+Enter` inserts a
  newline — so a textarea opts in by value, never by presence. `meta` emits
  `="meta"` — `Meta`/`Ctrl`+`Enter` submits, plain `Enter` inserts a newline.
  the binder returns early on an IME composition (`isComposing`, or
  `keyCode === 229`), so a confirming `Enter` never submits mid-composition,
  and `data-prevent-enter="false"` opts out in every mode. this is the one
  attribute where value and presence do different jobs. no new attribute and no
  vocabulary-set change.

- **the theme selected-state contract** — `aria-pressed` is normative for
  `[data-theme-choice]`: exactly one button of the toggle carries
  `aria-pressed="true"`, it tracks `<html data-theme>`, and the engine
  reconciles it on boot and on every press. hosts key their sheets on
  `[aria-pressed="true"]` (or the root `data-theme`), never on a server-only
  class. documented limitation: without JavaScript the first paint keeps the
  server's all-`false` rendering until the boot press runs. no code, markup or
  golden changed.

- **a draft seeded from the server** — `DraftSeed(text:)` emits
  `data-draft-value`, the text the server rendered into a field that also
  carries `DraftIdentity`. the pair is one consequence with one precedence
  rule: the engine memoises each `[data-draft-id]` element's identity at
  capture (before the patch), and a restore-time pass runs **after**
  `applyAll`/`syncFollow`/the removal pass — i.e. after `replaceElement`'s own
  `saveInputState` → `replaceChild` → `restoreInputState` has written the old
  fragment's value over the new render. on an identity change the seed wins
  (it replaces the value and rewrites `webui-draft:<identity>`, because the
  reader's text belonged to the old draft); on the same identity the reader's
  keystrokes survive, and an empty field still restores from the store. a seed
  with no identity is inert — the engine iterates `[data-draft-id]` only.

- **the drawer's open state** — `WebUIDrawer(title:id:)` now emits `id="<id>"`
  on its root and, inside it, a `div.drawer__scrim[data-drawer-toggle="<id>"]`,
  with the same `data-drawer-toggle` on the drawer's own close control and
  `tabindex="-1"` on `.drawer__panel`. a click on any of them flips the root's
  `data-open` with no round-trip: opening moves focus into the panel (first
  focusable, else the panel), closing returns focus to the toggle that opened
  it. `preventDefault()` always, so an anchor toggle never navigates. the sheet
  splits the surface at the same 860px the navbar collapses at: wider keeps the
  static rail and ignores `data-open`; at 860px and narrower the closed root is
  `display: none` and `[data-open]` is a full-viewport layer with the scrim
  shown only while open. a drawer with no id renders byte-identically to before.

- **`data-dismiss` arms on open** — a layer whose open state lives on itself
  (`data-open`) or on a drawer root that names it is registered only while that
  holder is open: it registers when the holder opens and unregisters when it
  closes, through one `MutationObserver` on `data-open`. this fixes the drawer
  panel (state on the root) and the always-rendered combo/palette panels (state
  on themselves, off screen until opened). without any holder — a toast, a
  permanently visible dismissible — the bind-time registration is unchanged.
  `closeLayer` also climbs to the nearest `[data-open]` ancestor, so Escape on
  a drawer panel closes the drawer.

- **the filter write-back** — `FilterList(source:)` names the field that
  carries the query when it lives outside the filtered region (a selector or a
  bare id). the bare `FilterList()` still emits `data-filter-list` with no
  value, so every existing region renders byte-identically. three new
  behaviors complete the pair: `FilterInsert(target:)` names the field a
  selection is written into, `FilterTemplate(text:)` carries the text with
  `{value}` standing for the item's trimmed label, and `FilterClear()` strips
  the token the reader was typing before the insert. a click on an item, or
  `Enter` on a focused one, writes it back at the target's caret and dispatches
  an `input` event; a template with no insert (or an insert with no template)
  is inert. `.combo__panel` is now open-stateful: hidden unless it carries
  `data-open`, which the field's focus writes and a selection, `Escape` or an
  outside click clears — the last two through the dismiss stack's layer path.

- **`data-upload-name-template`** — `UploadNameTemplate(template:)` on
  `WebUIDropZone` (`nameTemplate:`), resolved by the engine's upload transport
  **before** the file path is composed. tokens: `{name}` (filename, final
  extension stripped), `{ext}` (final extension, no dot, empty when none),
  `{ts}` (`Date.now()`), `{seq}` (per-page counter from 1). an unknown token
  stays literal; an empty resolution falls back to the original filename. the
  attribute is emitted only when a zone sets one, so every existing zone renders
  byte-identically.
- **`WebUIState`** — a page as a pure function of state. `Store<State>`
  (`final class` + `Mutex`, synchronously readable because render cannot
  `await`), `StatefulPage` (`initialState()` + `body(_:)`),
  `StatefulPageSession` (`patch(in:)` → `PagePatch`), `SessionStores` (one
  store per session, idle-only eviction), `PageSubscription`, and the
  store-aware handler sugars `.onClick(binding)` / `.onSubmit(binding)` — a
  handler mutates and returns nothing, so application code authors no html.
- **`WebUIHost`** — the multi-tenant composition point, and the only target
  that knows `WebUIServer` + `WebUIAuth` + `WebUIState` together (the absent
  `WebUIServer` → `WebUIAuth` edge is the compile-time proof identity is not
  the transport's job). `PrincipalResolver` / `CookieSessionResolver`,
  `PageCatalog` (`StaticCatalog`, `AuthenticatedCatalog`), `SessionRouterTable`
  (`RouterTable`: per-session render window + forward chain, so an evicted page
  refreshes in place), `RevocationBus` (`SocketRevocationBus`: logout closes
  the live socket), `IdentityDirectory`, `SessionRevocation`, and the
  `AuthenticatedHost` façade (`Responder` + `dispatch` + `signOut`).
- **the hosting `Service`, and the last seams between the halves.** the
  composition is one type now, so an app hosts it instead of rebuilding it:
  `AuthenticatedHostService` (a `Service` owning `WebUIServer` + the four ports
  + the state layer + an `IdleSessionReaper` in one `ServiceGroup`),
  `HostAuthorizer` and `SessionLivenessObserver` (the two server seams),
  `SessionPages` (one `Store`, one render loop and therefore one
  `RenderBaseline` per session — a loop rebuilt per pass can never patch),
  `PageActions` / `PageScope` (a control's handler commits *and* returns the
  bytes the mutation moved), `PagePatch.fragments` (per-`data-component-id`
  wire fragments, so a mutation ships the control and not the page), and
  `IdleSessionReaper` / `LifecycleClock` (a clock-injected reap on the store
  registry). `WebUIServer` grows `RequestAuthorizer` and
  `SocketLifecycleObserver` and consults both.

- **`@Wired` handlers may return `HandlerOutcome`, not only `[FragmentUpdate]`** —
  the handler's own return type is the decision (no flag, no bool):
  `@WireGroup` emits the existing fragment registration for `[FragmentUpdate]`
  and `router.register(outcome:for:)` for `HandlerOutcome` (identifier or
  `WebUI.`-qualified), both into the HOST table. a non-listed event answers
  `.fragments([])` on the outcome path — the same wire shape the fragment path's
  `[]` sends. `@Wired`'s diagnostic now reads "must return '[FragmentUpdate]' or
  'HandlerOutcome'".
- **`WebUIServer.refresh(session:)`** — the producer's door to the refresh a
  `HandlerOutcome.refresh` performs, for a host that has no client event to
  answer: re-renders the page that session last rendered and fans the diff out to
  that session's sockets only. it is the same pass (same `lastRender`/`diffFrame`/
  `fanOut`, same `begin(preservingRegistrations:)`, same baseline — no second
  baseline owner and no second differ), and the remembered render's principal
  wins, so a page re-renders as the identity that rendered it. a session with no
  remembered page (unknown, or evicted at `maxSessions`) answers its sockets with
  the existing `refresh` error frame instead of silence. binding is lazy: a socket
  reaches the fan-out only after its first token-bearing frame.
- **`data-reading-keys`** — `ReadingKeys()` on a focusable (`tabindex="0"`)
  scrolling region makes the keyboard a reader: `ArrowUp`/`PageUp` scroll it by
  a line/a page, `Home`/`End` jump to the top/the bottom, and `Escape` returns to
  the live tail **only while no layer is open** — an open layer's `Escape` wins,
  so the key closes what is on top first. it is its own dispatch key in the main
  asset (Escape and `topLayer()` are main-owned), and deliberately not a plural
  of `data-scroll-key`: that spelling remembers an offset across a patch, this
  one moves the offset from the keyboard.

### changed

- **scroll follow runs on every patch kind.** `capture()` records each
  `[data-follow]` region's at-the-bottom state before *any* patch — including
  all-`append` and `text` batches, where nothing is replaced — and a new
  `syncFollow()` pass applies that memory after the ops land: a reader who was at
  the bottom stays pinned through an appended row or a streamed-text delta, and
  one who was not gets `data-follow-state="away"` without being yanked. first
  bind now evaluates the mount position instead of waiting for the first patch.
  `data-follow="off"` stays inert, and the per-region scroll listener is
  unchanged.
- **the upload wire: `data-upload-into` is a relative directory, and the engine
  sends the composed file path.** `UploadDestination.folder(path:)` no longer
  serializes a `folder:` scheme — `.folder(path: "docs")` is `docs`, normalized
  at emission (split on `/`, drop empty/`.`/`..` segments, rejoin; `..` is
  dropped, not resolved). the transport composes `<directory>/<name>` and sends
  that as `X-Upload-Path` (`attachments/note.txt`, `docs/docs.txt`), with
  `X-Upload-Name` the bare filename. the route's `200 {path}` answer is
  authoritative: the tray and the `upload-complete` payload carry it, and the
  engine never re-derives the path from its own request. a click on a control
  inside a zone no longer opens the picker (`[data-no-upload-pick]` opts a
  subtree out), and a paste carrying both `text/plain` and an image uploads the
  image without swallowing the text. hosts that read `data-upload-into` as a
  destination token must switch to the relative-directory reading; the smoke
  contract route validates `X-Upload-Path` fail-closed and echoes what arrived.
- **`WebUIAuthExample` is the composition, not the plumbing: 1,183 → 741 → 315
  lines.** the last 309 lines of hand-rolled NIO transport are gone — no
  `ServerBootstrap`, no upgrade pipeline, no hand-parsed `Cookie` header, no
  hand-written `Set-Cookie`. the app is one `StatefulPage` (the dashboard) plus
  a runtime-free login screen, an `AuthenticatedHostService`, and its own login
  ceremony: 40 lines login screen, 60 dashboard, 105 composition, 77 ceremony,
  22 entry point. a click on the dashboard's counter ships `counter-value`'s own
  bytes rather than the page, and the value lives inside the
  `data-component-id` element precisely so the differ has a control to ship.
  still application code, and named as such in `Documentation/API.md` and
  `ARCHITECTURE.md`: the login flow (no auth flow in `WebUIHost`), the extra
  route table (no extra-route door on `AuthenticatedHostService`), the
  principal-derived initial state (a store is seeded from `initialState()`,
  which sees no request), and the throttle key (`HTTPRequest` carries no
  transport peer). the ceremony suite follows the framework's documented wire
  vocabulary where the old transport's is gone — a `token` error frame instead
  of a redirect, a refused first frame instead of a `403` handshake, a refused
  *next* frame instead of a synchronous logout close, a `503` capacity answer
  instead of a silent accept-time close — and names each at its assertion.
- `swift test`: **1,795 tests in 9 runs** (was 1,774 in this entry, 1,702 the
  entry before it, 1,571 in `AGENTS.md`); frozen surface re-measured at **5,118
  symbols across 11 modules**. the showcase byte pin is unchanged at 168,671
  bytes.

### fixed

- **a connected page no longer keeps the server alive past shutdown.** `stop()`
  closed the listener and returned, but the accept loop's task group still
  awaited its connection handlers — and a handler parked on an idle websocket has
  no reason to leave. the process therefore lived on until the browser
  disconnected: `swift package serve` outlived Ctrl-C, and every gate that spawns
  a server per block leaked an orphan holding its port, which is what made
  `rtl-audit` blame a different block on each run. `stop()` now fires a
  one-shot `ShutdownSignal` that the accept loop races: on the signal the loop is
  cancelled, cancellation propagates to the connection handlers, and the group
  drains. `sinks.closeAll()` also ends live sockets instead of leaving them for
  the event loop to reap. the signal's `wait()` is cancellation-aware as well: a
  `CheckedContinuation` cancelled while suspended would never resume, and a task
  group cannot leave its scope while a child hangs, so a cancellation counts as a
  shutdown request. measured with `designer/shutdown-gate.mjs`: a server with an
  open websocket now exits ~2 ms after SIGTERM, where before it never exited at
  all.
- **`sanitizeURL` no longer deletes spaces from the middle of a url.** the
  sanitizer stripped every ASCII space before testing the scheme, so an ordinary
  link lost its content: `/search?q=hello world` was served as
  `/search?q=helloworld` — a silently wrong destination. a space is url content
  the browser percent-encodes; only the ends are trimmed now. the
  control-character filter still drops tabs, newlines and C0 controls anywhere in
  the string, so a whitespace-split or whitespace-padded `javascript:` scheme is
  still refused. the js mirror in `webui-engine.js` (pinned verbatim against the
  swift authority by `URLPolicyFixtureTests`) carried the same defect, and the
  shared `designer/url-payloads.json` grew an optional `resolved` field so the
  fixture pins the value the sanitizer returns, not just the accept/reject bit.
- **`designer/rtl-audit.mjs` and `designer/blocks-sweep.mjs` no longer race on
  their own port.** both spawn a server per block on one fixed port, kill it, and
  sleep a fixed 250 ms before binding the same port again. under load the old
  listener outlived that sleep, the next bind failed with `EADDRINUSE`, and the
  readiness probe answered from the *previous* server — auditing the wrong block
  or direction under the new label. that surfaced as `served html does not carry
  <html lang="en" dir="ltr">` on a different block each run, and could equally
  have passed on a page it never loaded. both now wait for the child process to
  actually exit, and fail fast when it dies instead of probing the port.
  `blocks-sweep`'s identity precondition was also too weak to catch it on its
  own: it accepted any title starting `<title>WebUI block`, which every
  non-index block satisfies, so it now requires that block's exact document
  title (`Block.title`).
- **`designer/browser-smoke.mjs` stopped reporting the documented degrade path as
  a resize bug.** the non-flagged-region probe required
  `data-webui-island-state="mounted"` and announced "resize loop touched a
  non-flagged region" whenever the region was merely `unmapped` because its wasm
  artifact was absent — while the same reading's `sameNode: true` proved the node
  had not been touched, and every neighbouring probe already tolerated that
  state. the assertion now separates "the node was replaced" (the bug it exists
  to catch) from "the artifact is absent" (the documented degrade).
- **`AGENTS.md` names the files that exist.** the prose-guard payload list and the
  plugin-failure checklist still required `webui-runtime.js`, which went away
  with the engine retirement; both now name `webui-engine.js`. the test count is
  re-measured rather than carried: `1,795`.

## [2.0.0] — the typed web (2026-10-10)

### breaking changes

a 1.x host migrating to 2.0 breaks in four places, and every one of them is
spelled row by row in `Documentation/MIGRATION_2_0.md` (five wave tables, 58
rows, every symbol grep-verified against the tree):

- **`View.render()` is no longer the protocol requirement.** since the wave-2
  flip, a `View` declares `func render(into buffer: inout HTMLBuffer)` and
  nothing else; `render() -> String` survives only as a deprecated *default* —
  it is `BufferRendering.markup.html`. the two string materializers the 1.x
  buffer path once offered were **deleted**, not deprecated (see the typed
  markup section below). a 1.x view
  that implements only `render()` does **not** satisfy the protocol — it does
  not compile against 2.0. keep the body, change the shape: `return X` becomes
  `buffer.append(X)`. `HTMLBuffer` itself is a public type; `init`, `append`,
  `appendEscaped`, `appendBytes`, `beginElement`, `endOpenTag`,
  `endElement`, `voidElement`, `addAttribute`, `addAttributeValue`,
  `byteCount`, `hasPendingAttributes` and `bytes` are the public members, and
  the modifier plumbing (`mark`, `takePendingAttributes`, `wrapSpan`,
  `settlePendingAttributes`, `finish`) stays package.
- **`.class(_:)` merges; it no longer replaces.** in 1.x a `.class("mine")`
  wiped the element's own classes; in 2.0 the content's classes survive, in
  call order, duplicates folded — `appendClassList` in `WebUISharedCore` is
  the one merge, and both merge passes route through it. a page that relied
  on replacement to *remove* a framework class loses that ability, and there
  is no replace escape: the plan's replace-classes escape was never
  implemented — no such modifier exists anywhere in the tree (0 hits).
  removing a framework class is now done
  host-side through the cascade — unlayered host css outranks the layered
  framework sheet (wave 5, below). the byte gate did not move because no
  in-repo page chained `.class()` onto a classed element; the merge is proven
  by `AttributeMergeTests` (37 green).
- **the slot vocabulary moved out of the components.** the 15 nested `Size`
  enums became one `ControlSize`; `Variant` became `Appearance` on
  `WebUIButton`/`WebUITag`/`WebUIAccordion` (renamed, not split: their
  classes conflict, so a two-axis API would type-check and lie) and `tone:
  Tone` on the seven tone components; `WebUICard`'s fused `Variant` genuinely
  split into `elevation: Elevation?` plus the typed flags `interactive:`,
  `horizontal:`, `hover:`, `compact:`, `disabled:`; the state families became
  `ValidationState`/`LoadState`/`EditState`/`StepStatus`; and the stringly
  slots — `WebUIGantt.Bar.state`, `WebUIJsonTree.Node.type`,
  `WebUIDiff.Line.kind`, `WebUITerminal.Line.kind`, `WebUIDonut.Slice.color`
  — became typed enums (`GanttBarState`, `JsonNodeType`, `DiffLineKind`,
  `TerminalLineKind`, `ChartColorSlot`). every 1.x spelling survives as a
  deprecated alias or forwarding initializer that emits its old bytes
  (`DeprecatedVocabularyTests` calls all 56 of them), so a 1.x host migrates
  on the deprecation schedule below, not all at once.
- **the server's render-closure inits are deprecated.** the 2.0 way to stand
  up a server is `WebUIServer(router:config:logger:)` with a typed `Router`.
  the deprecated pair — each marked `build a Router and use
  init(router:config:logger:)` — is `init(render:router:config:logger:)` and
  `init(requestRender:router:config:logger:)`. the direction is load-bearing:
  the router init is the *new* one (the plan's sketch once described it as
  deprecated — that falsehood is corrected, with the other two, in
  `Documentation/MIGRATION_2_0.md`). a path-dependent page is a
  `Route.page` that reads `request.path`.

### the semantic vocabulary (w1)

- `Sources/WebUIDesignSystemCore/Vocabulary.swift` declares all 18 semantic
  slots as top-level types, and the rule is now *the raw value is the
  semantic token* — each component builds its own class name from the shared
  type at render, so the emitted bytes for `sm`/`md`/`lg` are exactly what
  1.x emitted. the wave-start measurement is why this existed at all: 15
  nested `Size`, 13 nested `Variant`, 5 `State`, 3 `Status`, 2 `Side`, 2
  `Edge`, and `Brand` declared twice with different raw value sets — no
  generic bearer could name a concept with 15 spellings.
  `SlotBearing.swift` provides the bearer protocols
  (`SizeBearing`/`ToneBearing`/`ElevationBearing`), one conformance line per
  measured bearer.
- **the migration was byte-gated at every step.** `plugin smoke` (19/0)
  pinned the served bytes throughout; the per-component `classFor(_:)` maps
  were audited by a generator that refuses to write unless every mapping
  equals the original raw value; and `SizeConsolidationTests`/
  `VariantSplitTests`/`StateFamilyTests`/`DuplicateTypeTests`/
  `TypedSlotTests`/`SlotInvariantTests` assert old → new → bytes for every
  case. the discipline surfaced the shapes that made this a migration and not
  a rename: `WebUIKbd` and `WebUICircularProgress` named their cases
  `small`/`medium`/`large` (kept as deprecated static aliases on
  `ControlSize`); `WebUIStat`'s `md` is the bare `stat` class; eight
  components use an empty-string `md` with a leading-space `sm`/`lg`; and
  `WebUIBanner.danger` has always emitted `banner--error` — the mapping is
  built from each enum's own raw values, never from case names. the suites
  also caught two real bugs the byte gate could not see: a name-keyed map
  that silently gave the circular progress its `xl` class for all four sizes,
  and the legitimate `md = ""` case read as falsy and substituted `xl`.
- the seven tone components take `tone: Tone` (the vocabulary gained
  `secondary` as the brand position the sheet already treated as a peer), the
  exact-match shapes took `shape: SkeletonShape` and
  `position: SlidePosition`, the duplicates merged (`Side` →
  `BubbleSide`/`Placement`, `Edge` → `DrawerEdge`/`PanelEdge`, two `Brand`s →
  one), and the stringly slots were typed **from the sheet, not from the
  plan's case lists** — their cases are the rules the sheet actually ships.
  the donut is the wave's one intended byte change: `WebUIDonut.Slice.color`
  took raw css (`#6366f1`) and now names the sheet's own palette
  (`ChartColorSlot` → `--color-chart-1…8`).
- wave-1 gate: **1172 tests / 0 issues, exit 0** (1125 at wave start, +47);
  smoke 19/0; blocks-sweep 107/0; rtl-audit 54/0.

### the protocol stack and typed escape hatches (w2)

- `View` keeps carrying only what every view must meet, and the wave made
  that a compile-time invariant: the capability protocols `Interactive`,
  `Identified`, `StreamingContent`, `AsyncContent`, `Recoverable`
  (`Capabilities.swift`) all live in `WebUICore` with defaults, so conforming
  is a one-word change — `CapabilityProtocolTests` stops compiling the day a
  requirement lands on `View`. the real conformers arrived with the
  capabilities themselves (streaming, the event deck, error boundaries).
- **`.class(_:)` merges** — the semantic change is in the breaking list
  above; its typed spellings are `ClassName`, `classes(_:)`, `addClass(_:)`.
- the escape hatches are typed and explicit. `UnsafeMarkup` has **no public
  initializer** — `.trusted(_:)` is the only way in, one grep-able act that
  names the exact line that took responsibility for unverified bytes — and
  `Raw` takes it as its primary initializer, with the `String` initializer
  deprecated as a one-word-fix path. the `<head>` got the same treatment:
  `HeadContent`/`HeadContentBuilder`/`LinkRelation` are typed nodes (meta,
  og, jsonld, link, script), urls sanitized (an unusable `og:image` or
  `href` is dropped rather than emitted empty), and scripts stay typed until
  render so the document's **nonce cannot be forgotten** — including on
  inline JSON-LD, which escapes `</` to `<\/` so a payload containing
  `</script>` cannot close the element it lives in.
- `Directionality` lives in `WebUICore` beside `Raw` (the design system
  re-exports it as a typealias) so the document can name it without importing
  the design system.
- `HTMLBuffer` opened as a consumer type and the `render()` →
  `render(into:)` flip landed (breaking list above): every `View` in the tree
  declares `render(into:)` now, and the only `render() -> String`
  declarations left are the deprecated default plus the two attribute-render
  helpers on `AriaRole`/`Aria` — neither of those is a `View` renderer.
- wave-2 gate: **1195 tests / 0 issues, exit 0**; smoke 19/0; browser-smoke
  46/0; blocks-sweep 107/0; rtl-audit 54/0. the typed view-tree spike (w2.5)
  was measured and decided — recorded in `Documentation/DESIGN_NOTES.md`, not
  shipped: containers migrate one per task, each behind the byte gate.

### typed markup — markup, not render() (w6/w7)

- **`BufferRendering` is the one materializer.** a public protocol with
  `public var markup: UnsafeMarkup` (`Sources/WebUICore/BufferRendering.swift`),
  and `View` **refines** it — so `.markup` works on any view *and* on
  `HTMLDocument`, `WebUIDocument` and `CSSStylesheet` (a document is not a view,
  but it sings the same door). `markup` became public so a host has a non-deprecated
  way to materialize rendered bytes; before it, every host hand-rolled
  `String(decoding: buffer.bytes…)`.
- **the two string materializers (renderThroughBuffer, renderedString) are
  deleted** — not deprecated, so a 1.x host that calls either fails to compile.
  neither exists at HEAD. `render() -> String` survives only as a deprecated 1.x
  spelling (`markup.html`), kept so 1.x call sites compile.
- **`HTTPResponse.Body.html` now carries `UnsafeMarkup`, not `String`** — a bare
  `String` can no longer become a page; the compiler rejects it. the convenience
  `HTTPResponse(_ markup:status:headers:cookies:)` answers from a rendered value,
  and `HTMLDocument.body` / `WebUIDocument.body` carry `UnsafeMarkup`.
  `HTMLDocument.diagnostics(body:)` and `WebUIDocument.declaredIslandNames(in:)`
  deliberately stay `String` — both are pure scans that render nothing.
- **`Route.page` widened to `Route.page<D: BufferRendering>`** in both sync and
  async form with the **same `content:` label** — the compiler disambiguates on the
  closure's async-ness, so a trailing closure keeps working — and `PageResponder`
  is typed on `BufferRendering`, so a document (not a view) serves as a page.
- **`UnsafeMarkup.trusted(_:)` is the one escape hatch** for genuinely hand-written
  markup, and it is greppable by design.
- the arc closed the `String`-to-page seam from outside: the real consumer
  (`~/workspace/no-webui-migrate-test`) reaches served bytes four ways with zero
  `String`s materialized and zero calls to `UnsafeMarkup.trusted(_:)`. the naive
  (1.x) first build surfaces four error classes — document body, route content,
  response body, stylesheet-served-as-page — each answered `String` is not
  `UnsafeMarkup`/`BufferRendering`; the typed doors (`markup`, `HTTPResponse(_:)`,
  `Route.page`, `CSSStylesheet.markup`) close each. recorded in that repo's
  `naive-diagnostics.md` and the migration guide's typed-markup section.

### the web's actual HTTP surface (w3)

- **a typed request/response model.** `HTTPMethod`, `HTTPStatus`,
  `HTTPRequest` (method/path/query/headers/cookies/body/`renderToken`/
  `isSecure`/`params`) and `HTTPResponse` (`Body`: `.html(_:)`, `.text(_:)`,
  `.bytes(_:contentType:)`, `.stream(_:contentType:)`) are the server's
  vocabulary. `WebUISharedCore` gained a **Foundation-free** `HTTPCookie`/
  `CookieParser` (self-contained `HTTPDate`), and `WebUIAuth` re-exports both
  through deprecated renamed typealiases. a render answer keeps the guides
  the server already enforced: the `.html` body still carries auto-CSP and a
  **fresh nonce per render**, and `Set-Cookie` survives the response path.
- **a typed router.** `Router(_ routes:)` with
  `Route.get(_:_:)`/`Route.post(_:_:)`/`Route.page(_:content:)` and
  `PathPattern` (`"/users/:id"`, trailing `*rest`), matched
  most-specific-first by a computed `specificity` score so declaration order
  cannot matter (a test pins it), and the `/..%2f` traversal guard splits on
  `/` **before** percent-decoding. a page's `renderToken` flows into
  `RuntimeConfig(renderToken:)`, so `navigate` and events are answered — the
  gate that had been silently red since the runtime gained per-render tokens.
- **request bodies, forms and uploads.** `FormBody` with `FormValues`,
  `MultipartForm`, `UploadedFile`, and `BodyReader(maxBodyBytes: 1 MiB,
  maxMultipartParts: 64)`. `Form(enctype:)` and `Input(accept:multiple:)`
  ship real file inputs, and the engine's progressive enhancement submits a
  native multipart POST when a form has an explicit `action`, `method=post`
  and a file input — proven live in headless Chromium with JavaScript
  disabled, the uploaded bytes compared via the `X-Upload-Sha256` header.
- **renders return a typed response.** `HandlerOutcome` gains
  `.response(HTTPResponse)` — the case that retired the auth example's
  hand-rolled NIO — and a websocket handler's `.response` drives a redirect
  frame.
- **chunked streaming and SSE.** `HTTPStream` +
  `HTTPResponse.Body.stream(AsyncStream<[UInt8]>, contentType:)` for
  mid-stream cancellable chunks, and `SSEEvent`/`SSE` for server-sent
  events: every field value is split on line boundaries and re-emitted one
  `name: value` line each, so a payload containing a raw newline stays data
  and cannot manufacture a frame boundary.
- typed capability islands closed the wave and are covered in their own
  section below. the acceptance demo — `WebUIExample`, driven by
  `designer/acceptance-demo.mjs` (8/0) — exercises the surface in a real
  browser: a click over the websocket, a native form POST → 303, a real file
  upload persisted with a byte + sha-256 proof, three SSE events on an
  `EventSource`.
- wave-3 lines, every gate green at each step: 1206 → 1225 → 1254 → 1258 →
  1273 → 1284 tests, the byte pin **exactly 167300** throughout.

### breadth — the event deck, typed media, the typed aria surface (w4)

- **the full event deck.** seven families of events now round-trip typed
  payloads over the wire — pointer, touch, drag & drop, clipboard,
  wheel/scroll (rAF-throttled), misc, media — across `EventHandling.swift`,
  `Modifiers.swift` and `webui-engine.js`, and `View.on(_:perform:)`
  attaches any `HTMLEvent`, including the previously unreachable
  `.custom("dragstart")`. the gate is `designer/event-deck-probe.mjs`:
  33/33 browser, 32/32 socket, 35 other, 0 fail.
- **typed media.** `Video`, `Audio`, `Picture`, `Source`, `Track`, `Iframe`,
  `Canvas` with `TrackKind`, `IframeSandbox`, `LoadingStrategy`. `sanitizeURL`
  guards all six src-bearing paths **including `Video.poster`**, and a
  hostile src drops the element rather than emitting an empty attribute;
  `IframeSandbox.strict` is the **empty** set — no permissions at all — with
  `allow-scripts` an explicit opt-in. the framework's default CSP has no
  `media-src`, so `data:`/`blob:` media is browser-blocked unless a host adds
  a directive — recorded in the Video/Audio doc comments (w4.3).
- **the typed aria surface and its audit.** `Aria` (one case per attribute)
  and `AriaRole`, plus the typed states `AriaChecked`/`AriaExpanded`/
  `AriaPressed`/`AriaSelected`/`AriaModal`/`AriaHidden`/`AriaBusy`/`AriaLive`/
  `AriaCurrent`/`AriaSort`/`AriaHasPopup`/`AriaOrientation` — the case names
  are mnemonics and the raw values are the served bytes
  (`.expanded(.yes)` ships `aria-expanded="true"`).
  `A11yAudit.audit(_:)` answers `[A11yFinding]` with six named rules
  (`buttonNoName`, `imageNoAlt`, `controlNoLabel`, `interactiveNoName`,
  `headingSkip`, `roleMissingAria`), and the framework's own markup is clean:
  `designer/a11y-audit.mjs` (26/0) proves its own rules fire by feeding a
  synthetic `<img src="x.png">` to `imageNoAlt` before asserting zero
  findings. **this is the wave's one authorised byte-pin move, 167300 →
  168671 (+1371), proven fragment-by-fragment to be a11y-only**: 62 added
  fragments, 43 carrying `aria-`/`for=`/`<label`/`role=`, the removed side
  exactly the 8 old unassociated `<label class="demo-label">` tags — nothing
  deleted, nothing cosmetic.
- error boundaries (w4.2) and localization + typed direction (w4.5) have
  their own sections below. wave 4 closes at **1355 tests / 0 issues, exit
  0**, twelve gates.

### aesthetics — typed theming and public stylesheets (w5)

- `DesignTheme` is the typed theming protocol: five **mandatory** static axes
  (`palette`, `spacing`, `radii`, `typography`, `motion`) with no defaults,
  so a conformer that omits one cannot compile — the completeness promise is
  structural, not documented. `DefaultDesignTheme`,
  `DerivedTheme<Base: DesignTheme>` (a value that statically inherits the
  base and applies overrides at render time), `TokenOverrides`
  (`ExpressibleByDictionaryLiteral`, so `.overriding([.colorPrimary500:
  "…"])` is a bare dictionary literal), `resolvedPalette`, `.webUITheme(mode:)`
  and the `@Theme` conformance macro complete the surface. the demo —
  `WebUIExample`, driven by `designer/theme-default-probe.mjs` (40/0) —
  overrides exactly three tokens for both themes through the typed path
  (`.overriding([.colorPrimarySolid, .colorBg, .colorBorder], mode:)`) and
  renders them from one host at `/theme-light`, `/theme-dark` and
  `/theme-default`, the last a control page proving the unoverridden values
  are the framework's (and that the dark page needs no OS media query to
  prove it).
- token completeness is machine-checked **in both directions**: the
  generated `DesignToken.verify(_ theme: any DesignTheme.Type) ->
  [MissingToken]` (with `.notInStylesheet`/`.misplacedAxis` kinds)
  re-implements the stylesheet scan independently of the generator, and two
  negative tests assert a `MissingToken` that *names* the token.
- **a public `StyleSheet` with typed cascade layers.** `StyleSheet(name:
  layer:rules:)` with `CascadeLayer` (`.webui`, `.utilities`, `.host` —
  declared last so it wins by origin), the `CSSRuleBuilder`, and
  `StyleSheet.css` emitting the canonical `@layer webui, webui.utilities,
  host;` statement — a host rule beats the framework at equal **and** lower
  specificity with zero `!important` in host bytes, proven in
  `designer/cascade-probe.mjs` (12/0) on computed style against a control.
  `WebUIDocument.styleSheets` and `stylesheetURL` ship it as a cacheable
  `<link>` instead of inline bytes.
- additive throughout: wave 5 closes at **1396 tests / 0 issues, exit 0**,
  fourteen gates, the **byte pin unmoved at 168671** — the wave that proved
  theming and stylesheets cost the served page nothing.

### deprecation and removal schedule

- per `Documentation/STABILITY.md` ("deprecation"), a frozen-surface member
  ships its deprecation across **one full minor release** and removal lands
  in the **next major**. `Documentation/MIGRATION_2_0.md` carries the
  schedule row by row, and its removal column says **2.0.0** for every row:
  the slot spellings (the nested `Size`/`Variant`/`State`/`Status` enums and
  the 56 surviving aliases and forwarding inits), the case-name aliases on
  `ControlSize` and the state enums, `Raw(_ content: String)` (and
  `Raw.content`), the `head:`/`dir:` string parameters, `WebUIAuth.Cookie`/
  `CookieParser`, and the two render-closure server inits (`init(render:…)`/
  `init(requestRender:…)`). the `render()` default is a deprecated
  requirement-replacement, removed with the rest.
- `WebUIMenu.Item.destructive` rode the w0.8 read-through into `danger`
  (deprecated property + deprecated initializer); `WebUICard`'s deprecated
  `Variant` enum and `init(variant:)` forward to `elevation:` + flags byte
  for byte; the inert chart scroll api listed in the charts entry below was
  removed without a cycle because it had no reader anywhere — recorded in
  `STABILITY.md` as "removals that were never
  functional", the corrective precedent rather than a deprecation.
- **a schedule note the cut must decide.** `MIGRATION_2_0.md` frames the
  deprecation carrier as "the minor shipping right now is 1.1.0", but the
  1.1.0 tag (`94301a1`, 2026-09-23) predates every deprecation this arc
  introduced (wave 1 opened 2026-10-08) — none of them has shipped in a
  public release. STABILITY's "one full minor" therefore does not hold
  automatically if 2.0.0 is cut directly from this tree: the deprecations
  would have lived **zero** minors in the wild. the consistent reading is
  that a 1.x minor carrying the deprecations ships first (the schedule the
  migration guide assumes), or the owner records an explicit waiver in the
  cut record. this changelog names the rule and the fact; the cut is the
  owner's call.

### security invariants preserved

- the release keeps every security invariant the 1.x epoch documented, and
  the new surface is held to the same bar: server-authoritative rendering
  with a per-render CSP nonce; escaping that cannot be accidentally skipped
  (`UnsafeMarkup.trusted(_:)` is the only way in, and the typed head keeps
  scripts' nonce until render); typed slots that make old injection payloads
  inexpressible (the wave-1 hardening test that used a `status:` string as an
  injection vector now asserts the structural property instead); the router's
  split-before-decode traversal guard; body caps defaulted-on and refused
  **before buffering** (a declared `Content-Length` over the cap, a lying
  `Content-Length` answered 400, an overloaded body a 413 naming its limit);
  SSE fields that cannot manufacture frame boundaries; media urls sanitized
  on every src-bearing path with a hostile src dropping the element; and an
  iframe sandbox that defaults to zero permissions.
- the shipped bytes stay prose-free (build-time `ProseGuard`), the pre-paint
  theme prelude carries the render nonce, and the framework's own pages are
  a11y-clean — the audits each prove their rules fire before asserting zero
  findings.

### verification

- `swift test` **1398 passed / 0 issues, exit 0**; `swift build` clean.
- the fourteen-gate ladder, one consecutive run at this head:
  plugin `smoke` **19/0**; plugin `fullstack-smoke` **24/0**;
  `designer/browser-smoke.mjs` **50/0**; `designer/showcase-ws-smoke.mjs`
  **9/0**; `designer/blocks-sweep.mjs` **107/0**;
  `designer/chart-mobile-audit.mjs` **77/0**; `designer/rtl-audit.mjs`
  **54/0**; `designer/acceptance-demo.mjs` **8/0**;
  `designer/event-deck-probe.mjs` 33/33 browser · 32/32 socket · 35 other,
  0 fail; `designer/a11y-audit.mjs` **26/0**; `designer/cascade-probe.mjs`
  **12/0**; `designer/theme-default-probe.mjs` **40/0**;
  `designer/engine-theme-default-probe.mjs` **5/0**.
- **the showcase byte pin: exactly 168671 bytes** at this epoch. the number
  is enforced in-repo — `showcaseBytePin` in `ShowcaseWiringTests.swift`,
  the single occurrence tree-wide — and re-rendered by `swift run
  WebUIShowcase --generate`. per `Documentation/STABILITY.md` ("the showcase
  byte pin"), what the gate asserts is the byte **count**, never a hash of
  the raw bytes: `JSONValue.serialize()` iterates a `Dictionary`, so byte
  *order* is nondeterministic across processes while the count is stable.
  "byte-identical" is therefore only ever true in the weak sense — identical
  count and identical markup under a stable process — never as a
  hash-verifiable promise. a drift fails the suite naming measured vs pinned.
- STABILITY's coverage number, stated per the cut criterion: the generated
  `Documentation/frozen-surface.symbols` enumerates **4561 member-level
  symbols** across the eight modules a consumer reaches, re-extracted
  in-process on every `swift test` and failing by name on any added or
  removed symbol. the migration contract is `Documentation/MIGRATION_2_0.md`:
  five wave tables (w1 = 26, w2 = 7, w3 = 12, w4 = 9, w5 = 4 data rows,
  58 in all — measured), appendix a the re-measured 79-line deprecated
  inventory, appendix b how the document verifies itself.

### localization and direction (w4.5)

- the framework's own rendered strings — labels, aria names, default
  placeholders, toolbar chrome — now live in one catalog (`WebUIStrings`,
  `Sources/WebUICore/Localization.swift`) and resolve through the render
  context: a page sets strings/locale/direction once and every component in
  the pass reads the same catalog. `WebUIDocument` declares `locale` (feeds
  `<html lang>`) and `direction` (feeds `<html dir>`); the english defaults
  are byte-identical to the pre-i18n output (showcase byte pin unchanged),
  and a host overrides any subset. numeric/date formatting stays host-side —
  recorded as a limit in `STABILITY.md`.
- `LocalizedEnvironment` is read through `RenderContext`; `WebUILocalization`
  is the default (english/en/ltr). ships an arabic example catalog
  (`WebUIStrings.arabic`).
- tests: `LocalizationTests` (defaults pinned, english render outside a
  context, context threading, subset override, arabic render, and
  locale/direction on the document).

### error boundaries (w4.2)

- `ErrorBoundary<Content, Fallback>` answers a failing handler in its subtree
  with rendered fallback markup: while its content renders, every component
  id the subtree registers is recorded, and the boundary registers a fallback
  for exactly those ids. when one of those handlers later throws, the
  `HandlerOutcome.fail` path patches the boundary's wrapper element (a
  `div` with a per-render stable id, replaced by id on the client) with the
  rendered fallback. a failing handler outside any boundary keeps the
  pre-w4.2 behaviour: the error frame fires and the page keeps what it
  had. `.errorBoundary { ... }` wraps any view, and `ErrorBoundary` is the
  first real conformer of the `Recoverable` capability.
- the responder chain can now fail: `Route.page` content and the render
  closures may throw, and a throw is answered as a 500 carrying the host's
  error page (`WebUIServerConfig.onRenderFailure`) instead of dropping the
  connection. default (no host page): a plain-text 500 naming the failure.
- boundaries catch *failures*, not swift *traps* — process isolation stays
  explicitly out of scope, recorded as a limit in `STABILITY.md`.
- tests: `Tests/WebUITests/ErrorBoundaryTests.swift` (fallback in / out of
  the boundary, the modifier, inertness without a context, the 500 path with
  and without a host error page). `Responder`/`Router.respond` became
  `async throws`; the route-tests now `try`.

### capability islands are typed (w3.6)

- `Island` (`static let name` + `static func render(_:)`, same swift both
  sides) and `IslandRegion<I: Island>` make declaring an island the whole
  wiring: the view renders the engine's mount point
  (`data-webui-island="<name>"` + a json `data-webui-args` envelope carrying
  the input), and `WebUIDocument` collects every declared capability out of
  the rendered body and folds it into the emitted `RuntimeConfig.capabilities`
  (merging with an explicit `runtimeConfig:`/`clientMode:` list, deduplicated,
  caller order preserved). the engine's existing lazy fetch does the rest —
  no new client runtime, no manual `capabilities:` entry.
- the region carries its own server-rendered fallback (`I.render(input)`), so
  an absent artifact degrades to static markup with the page fully
  server-rendered. a body with no islands leaves the emitted config
  byte-identical (the showcase pin holds).
- the smoke page declares two typed regions — one sharing the existing
  `validate` artifact (two regions, one fetch — the browser gate counts it),
  one with no artifact (degrades to the fallback) — and `browser-smoke.mjs`
  asserts the artifact is fetched exactly once and the regions render.
- tests: `Tests/WebUITests/IslandTests.swift` (mount contract, escaping,
  config collection, merge, dedupe).

### docs — the high-level docs now match the shipped surface

every claim below was measured against the tree, not restated. the five defects
D1–D9 were all drift of the same kind: a document describing a different
package than the one that builds.

- **README**: test count 903 → **1095**; doc-file count 11 → **16**; rawdog pin
  "v21+" → **`22.0.0..<23.0.0`**; the module table listed 11 entries against
  **24 targets** and omitted every target added since — it now names the 24
  (13 libraries, 10 executables, 1 macro), the 11 plugins split into 3 build
  tools vs **8 command verbs as `swift package plugin --list` actually reports
  them** (`budget` had been misfiled as a build tool), and the real dependency
  set (swift-log 1.x, swift-nio 2.x, swift-service-lifecycle 2.6.x,
  swift-syntax 603.x, rawdog 22.x — the list had omitted two of the five).
  the project tree, the doc index and the requirements were re-derived the same way.
- **API.md**: `EventData.data` documented as `[String: String]` — it is
  `[String: JSONValue]`, and the accessors are `string(_:)` / `number(_:)`
  (**no** `bool(_:)`; the wrong accessor would have been easy to write here and
  impossible to compile). the `WebUITable` parameter list was paraphrased and
  three parameters short — it now names `sortableColumns`, `hiddenColumns`,
  `sort`, `selectable`, `selectedRows`, `expandedRows` exactly. `OutcomeHandler`
  (added in W0.2) is now documented too.
- **ARCHITECTURE.md**: the wasm monolith client was described as live — "the
  **wasm client** (`WebUIClient`) remains available via an explicit
  `ClientBoot(flavor: .wasm, …)`" — in a file that notes its deletion fifty lines
  later. `flavor:` does not exist anywhere in `Sources/`, and
  `designer/assets/webui-client.js` does not exist either. Layer 5 is now the
  capability-island model (`wasm-island`, `WebUIIslandCore`, the artifact path),
  and the three security-table rows describing the deleted chamber as a current
  mitigation were corrected or dropped.
- **STABILITY.md**: the post-deletion note disclaimed "any reference to the
  client boot **below**" while sitting *below* the stale references — the file's
  own contradiction. the note now heads the section it governs, and items 2/3/5/7
  state the deletion instead of describing the deleted path as available.
- **CHANGELOG.md** is at the repo root, not `Documentation/` as the plan had it.

evidence: `swift test` → 1095 tests / 113 suites pass, exit 0 (docs-only change;
the suite is run because the claims above are about the code).

### stability — the frozen list now matches its own evidence

- **seven unproven types left the frozen surface.** `WebUISelect`,
  `WebUISpinner`, `WebUITooltip`, `WebUIChip`, `WebUIReasoningBlock`,
  `WebUIToolStep` and `WebUITurnSummary` have no renderer in any library target
  or demo page — their only exerciser is the `APISurfaceTests` pin. they are now
  documented as *shipped but unproven — review on first use*, so a shape nothing
  has validated is no longer bound to a release promise. **this is a promise
  being narrowed, not code being removed**: every one of them still compiles,
  renders and is pinned; the change is that fixing their shape no longer needs a
  deprecation cycle.
- **sixteen exercised types joined the frozen surface.** `WebUIMenu`,
  `WebUIActivityFeed`, `WebUIAspectRatio`, `WebUICircularProgress`,
  `WebUIBanner`, `WebUIToggleGroup`, `WebUISeparator`, `WebUIKbd`,
  `WebUIInputGroup`, `WebUIMarker`, `WebUIAttachment`, `WebUINavbar`,
  `WebUIItem`, `WebUISidebarItem`, `WebUIField` and `WebUIMenubar` are rendered
  by shipped pages, so their shape was already a de-facto contract while the
  list said it was free to change in a minor. `WebUISidebarItem` is named in the
  frozen `WebUISidebar`'s own signature, which made the mismatch a contradiction
  rather than an omission. the criterion is now stated: coverage, not file
  membership — which is why two types living in the `WebUIExtras*` long tail
  (92 components, measured) are frozen while the other 90 of that tail stay
  outside.
- `Documentation/STABILITY.md` re-measured rather than asserted: mention counts
  are recorded per type.
- **no dead API was removed.** the plan's T11 read `Sources/WebUIChart/ChartP5Marks.swift`
  as a `ChartP5*` public surface with no reader. no such type exists — the file
  declares `RadarMark`, `RadialMark` and `ChartGradient`, all of which render on
  the smoke page, in the showcase and in two test suites. the *filename* was the
  defect: it named the plan phase that produced it. the file is now
  `ChartRadialMarks.swift` (suite: `ChartRadialMarkTests`) so the trap is gone.

### runtime — streaming patch ops and calm patches

- **`FragmentUpdate` gains ops.** `append` inserts one subtree as a child of the
  target (anchored via `before`, idempotent by the child's own id, never coalesced);
  `text` writes the target's text content — in steady state the text node's data is
  mutated, so a token stream costs characterData writes and zero element churn.
  Absent op = `replace` (unchanged; emits no `op` on the wire). Unknown ops warn and
  skip rather than guess.
- **transition policy.** A patch animates only when the consumer allows it: no
  per-fragment `transition:false`, no `data-webui-transition="off"` ancestor region,
  no transition already in flight, no `prefers-reduced-motion`. `append`/`text` never
  animate; refused transitions still apply synchronously. Measured pre-change: one
  view transition per push on a token stream (108–368 per turn).
- **`details[open]` survives a patch.** The engine's save/restore captures and
  re-applies `details` open state per stable key (`data-webui-key` / id / structural
  index); a captured-open row the replacement drops warns once per key. Measured
  pre-change: a reasoning row opened mid-stream was re-emitted collapsed by the next
  push.
- **queued application, last-write-wins.** Patches apply in order; same-target
  `replace`/`text` updates collapse to the newest, and applications serialize behind
  an in-flight transition — an older deferred animation callback can no longer clobber
  a newer update. Also: the engine's reduced-motion guard now reads
  `window.matchMedia` (`document.matchMedia` does not exist in current Chromium, so
  the guard had been dead code).

### assets (additive)

- **the asset toolkit ships** — the machinery no-webui already runs for its own sheet,
  engine and shell, as three host-facing products: `WebUIShippedAsset` (the protocol
  generated code conforms to, in `WebUICore`), `WebUIBuild` (host-side gzip, emitter and
  manifest), `WebUIEmbedPlugin` (embeds a target's `Assets/webui-assets.json` on every
  build) and `WebUIAsset` (server-side url + registration + cache from one value). a
  consumer stops hand-rolling hashing, compression, embedding, address/registration pairing
  and cache headers. see `Documentation/ASSETS.md`.
- `WebUIServerAsset` gains `immutable:`; `WebUIAssetTool` gains
  `--embed-manifest <json> --output <swift>`; manifest entries may pin
  `ceilingBytes`/`ceilingGzipBytes`, enforced at embed time (the build refuses before
  anything ships), and `plugin budget` reports one row per consumer entry.
- `ThemeSheet` gains an optional pre-compressed variant and its route negotiates
  (`Content-Encoding` + `Vary`) — the url is unchanged (`/__assets/theme.<sha256>`).

### theming (breaking)

- **`ColorScheme` is now `ThemeMode`**, `WebUITheme` carries a **light/dark pair** instead of
  one `scheme:`, and `stylesheet()` takes a **`ThemeScope`**. in-place breaks — no alongside
  type, no deprecation window, no shim. `ColorScheme` is the name consumers give their *own*
  scheme type (arc's 27-scheme enum is exactly that), and a theme that means different things
  in two modes cannot be one palette. every in-tree call site moved in the same commits.
- `@Theme(base: Base.self)` — themes **inherit**. `static let` members are overrides layered
  per palette over the base's, so a scheme states the tokens it changes (11) instead of all of
  them (35). `light`/`dark` members replace the reserved `scheme`; a theme naming itself as its
  own base is an expansion error.
- `WebUIThemeProvider` gains `themeID`/`themeLabel`/`themeSwatch` (defaulted, so an existing
  conformer still compiles) and `ThemeCatalog` collects providers into `all`/`defaultTheme`, so
  a picker renders from the catalog rather than a hand-written list. catalog integrity — unique
  ids, a default that is a member, every `base` resolving — is tested.
- **one sheet carries every scheme.** `ThemeScope.attribute` emits
  `:root[data-scheme="…"][data-theme="light|dark"]` plus a `prefers-color-scheme` pass, so a
  scheme switch costs no round trip and no server render; the `.root` default keeps a
  single-theme page byte-identical.
- **the engine owns switching**: scheme + mode, persisted in `localStorage`, `system` following
  `prefers-color-scheme`, and a `webui:theme` event. a stored choice is applied by a
  **pre-paint prelude** — a comment-free inline script carrying the render nonce, so the stored
  palette is never flashed over — and the prelude's storage keys are asserted against the
  engine's.
- `ThemeSheet` serves the rendered catalog from a **content-addressed url**
  (`/__assets/theme.<sha256>`), so the theme no longer rides `rawStyles` and a second
  navigation transfers zero theme bytes. the address is computed from the bytes, so the url a
  page links and the url a server serves cannot disagree.
- `WebUITheme`/`ThemePalette`/`ThemeEntry` are **`Codable`**, keyed by css token name, which is
  what lets the catalog ship to the client as data (encode → decode → identical css).
- `TokenAlias("--bg", .colorBg)` declares an app's own property vocabulary **in Swift** against
  `DesignToken` and emits the indirection `--bg: var(--color-bg)`, so a mistyped token is a
  missing enum case instead of a missing colour.
- contrast is swept for **every theme × mode** from the typed catalog
  (`DeploymentIntegrityTests`) rather than 50-odd hand-written pairs that rot.

### css delivery — the cascade is now explicit

- **the sheet ships in cascade layers.** `@layer webui, webui.utilities;` wraps the
  framework's rules — components in `webui`, the layout primitives the asset tool
  prepends in `webui.utilities` — so **unlayered css outranks the framework by cascade
  origin, not by specificity**: an app's own stylesheet, `rawStyles`, and the theme
  sheet win outright, and restyling a component never needs `!important` or matching
  selector weight. measured before the change: 704 of the sheet's 2,511 rules sat above
  single-class specificity, so an override like `.button--icon.button--sm` could only be
  beaten by escalating to the same weight. the browser gate now proves the consequence
  on the deployed page (a single-class consumer rule beats a two-class framework rule),
  and `CascadeLayerTests` scans the served bytes, failing if any rule escapes the layers.
  theme sheets stay *unlayered* by design, so a theme outranks the base sheet's tokens.
  this is a consumer-visible change by intent: css that used to tie or lose to the
  framework now wins.

### engine & assets

- assets are compressed at **build** time (the tool runs the host `gzip`) and `WebUIServer`
  negotiates `Accept-Encoding`, sending `Vary` whenever a variant exists — so the sheet leaves
  the server at its compressed size (321,262 → 44,991 gz) while a client that asks for nothing
  still gets the bytes it always did. no runtime compressor is linked.
- `plugin budget` gates the shipped surface against a pinned table (engine, sheet raw+gz,
  shell, per-island) and reports retired artifacts; every ceiling carries 5-15% headroom and
  names the measurement it came from. the served numbers come from the build manifest, not the
  working files — a budget on the wrong number is a false sense of safety.
- `WebUIEngine.on.afterPatch(fn)` / `on.ready(fn)` — the post-patch seam a consumer needs to
  re-run enhancement work (math, table tooling) against the mutated subtree instead of
  rescanning the whole DOM on every mutation.
- `HTMLDocument.contentSecurityPolicyExtras` (and `WebUIDocument`'s forwarding parameter) lets a
  host add directives — `img-src … https:`, a `font-src`, a `form-action` — without restating the
  policy. extras **merge per directive name** into the effective policy (the nonce-aware default,
  or an explicit `contentSecurityPolicy`), so a repeated name replaces the base's directive and
  every name the host did not mention, including the render nonce, is carried over. the case that
  motivated it: a host that restated the policy to add two directives lost the nonce, and
  `HTMLDocument` then suppressed the pre-paint theme prelude rather than ship an inline script the
  browser refuses — a stored scheme flashed on every load, with only a log line to say why.
- `WebUIAssetTool --used-tokens <path> [--guard-css <path>]` prunes the sheet's `:root` token
  surface to the reachable set (T9): a catalog resolving 40 of the 174 tokens emits a 40-token
  sheet, `--guard-css` keeps anything a consumer's own stylesheet still resolves, the counts
  land in the build manifest, and a name the sheet does not declare fails the build. omitted,
  the sheet ships whole — byte-identical to before.
- `WebUIServerAsset.gzip` — a host may register a **pre-compressed** variant of any asset, and
  the server negotiates it exactly like the framework's own sheet and engine: `Content-Encoding:
  gzip` for a client whose `Accept-Encoding` allows it, `Vary: Accept-Encoding` whenever a
  variant exists (including on the plain response — or a shared cache would hand the compressed
  bytes to a client that never asked). the server still compresses nothing at runtime; a host
  builds both forms in its own tooling and passes both.
- the engine's mode fallback no longer discards a **server-rendered** default: with no stored
  choice it keeps the `data-theme` the server rendered, a stored choice still wins, and only a
  page rendering neither falls back to `system`. `data-scheme` already behaved this way — not
  storing a choice is not the same as choosing nothing — and the pre-paint prelude always had
  this shape; the engine was the odd one out, and a host's server-side default mode was
  silently replaced on every fresh client. `designer/engine-theme-default-probe.mjs` is the gate
  (it drives a synthesised page whose only theme code is the engine), and it refuses to run
  against a port that is already serving: an earlier revision of it passed while measuring a
  **stale** server left over from the previous run.
- **the shipped payloads are prose-free, checked at build time.** `WebUICore.ProseGuard` reads
  comments only where each language says one can start — a `//` inside a string literal is not a
  comment — and the asset tool runs it over every payload a client can receive: the runtime, the
  engine, the shell, and the minified sheet. a comment fails the build naming file, line and text.
  the runtime had been shipping a seven-line "Host extension points" note plus a `///` line
  verbatim (11 comment lines, −698 bytes); the engine's and shell's comment-free pins never
  covered it, and the plan's `grep -c '//'` lint was never built. the note now lives in
  `Documentation/JS_RUNTIME.md`, where prose belongs.

### fixed

- **the orphan-class ratchet no longer hears prose.** `orphanBaselineIsTight` measured
  "reachable" as "mentioned anywhere in swift", so the english word `comment` — in a prose note,
  or in a message string such as `"would ship N comment(s) to clients"` — declared the sheet's
  genuinely orphaned `.comment` class reachable and demanded its deletion from the baseline: the
  ratchet would have rotted a real orphan on the strength of a mention. tightness now measures
  **emissions** (a rendered page, plus the engine's own js-only class names), while the mention
  scan stays what it was written to be — the *growth* direction's lenient floor.
- **a generated csp authorizes the inline theme prelude.** `ClientBoot.csp(nonce:)`
  splices the render's nonce into the default policy. before this, the served default
  policy named no nonce source, so the pre-paint prelude was **blocked by the browser**
  on every reference page — measured: the browser smoke gate and the block sweeps both
  reported `script-src 'self' 'wasm-unsafe-eval'` violations and a stored theme never
  applied before paint. a host policy that names no nonce source now *suppresses* the
  prelude (with a warning naming the fix) instead of shipping a script the browser will
  refuse. `preludeTag` is emitted only when the effective policy can run it.

### developer experience

- `WebUIServerService` — hosts a `WebUIServer` as a `Service`, so a long-lived
  page server starts and stops inside a `ServiceGroup` (ordered startup,
  graceful shutdown) instead of owning its own process lifecycle. a bind
  failure propagates out of `run()`, so a server that cannot listen fails
  startup rather than reporting itself ready. `swift-service-lifecycle` is a
  new dependency of the `WebUIServer` target.
- `WebUIServer` now injects its router as the render context around `render()`
  (`RenderContext.$current.withValue`): handlers a page wires through
  `.onX`/`controlAttributes` register into the server's router directly, so
  hosts no longer juggle a page-local `EventRouter` alongside the server's (the
  classic two-router mismatch). a page that wraps its own context still wins
  (inner `withValue` takes precedence), so existing hosts are unaffected.
- engine: a click on an unwired interactive control (a `button`/`role=button`
  with no `data-component-id` in the path, outside a native `form[action]`)
  now logs a one-time console warning naming the element — the silent
  "nothing happens" failure gets a pointer at the cause.

### consumer experience

- `WebUIServer.broadcast(_:)` — server-initiated fragment pushes, with no
  inbound event to answer. the server tracks its connected pages and writes an
  `update` to each, which is what streaming a turn, reporting background
  progress, or refreshing a panel that changed on disk needs.
  `connectedPages` exposes the live count. a socket whose render token the
  server rejects is already closed, so a push cannot reach a stale page from a
  former session.
- `WebUIServerConfig.assets` — a host can now serve its own assets (vendor
  css/js, woff2 fonts, app scripts) through the same server that serves the
  framework's, via `WebUIServerAsset.text(_:_:contentType:cacheSeconds:)` and
  `.bytes(_:_:contentType:cacheSeconds:)` (the `bytes` case keeps binary
  payloads off the `String` path). no second http server for asset paths. the
  framework routes (`/__assets/css*`, the engine, the shell) are matched first,
  so a host asset can neither shadow nor disable them.
- `WebUIServer` request-aware render —
  `init(requestRender:router:config:logger:)` hands the page closure a
  `WebUIServerRequest` (path + decoded query), so a host can render
  `/index.html?s=<id>` deep links. the zero-argument `init(render:...)` is
  unchanged and now simply ignores the request.
- `WebUIServer` strips the query string before routing. previously the whole
  `uri` was matched, so `/__assets/css?v=9` — and any query-bearing page url —
  404'd. cache-busting query strings and deep links now resolve. `+` decodes to
  a space and `%XX` to its byte; a malformed escape is preserved verbatim
  rather than dropped.
- showcase is now a **live** page: `WebUIShowcaseServer` wires a shared
  `ShowcaseState` through the server's router and the interactive demos
  round-trip for real — click counter (−/+/Reset with optimistic reset), form
  echo (submit → server echo), live preview (`onInput`), tab content switching
  (`WebUITabs.onSelect`), sortable/selectable/expandable table, pagination
  (page + rows-per-page), server-driven tree open/selection, and the
  dismissible alert/toast/modal close buttons (`me.remove()`). the static
  `designer/previews/showcase.html` artifact stays a compiled snapshot (no
  runtime).
- `WebUITabs` gains `onSelect: (me, tabID)` — a typed self-wiring tab-switch
  handler (additive parameter, `nil` default keeps the static render
  byte-identical; each tab emits `data-component-id="<id>-<tabID>"`).
- engine: when a page already carries a `WebUIEngineStatus` mirror
  (`data-webui-status`), the engine no longer injects its own duplicated
  `reconnecting…` chip — one truthful indicator instead of two.
- `Tests/WebUITests/ShowcaseWiringTests.swift` pins the showcase's wired
  surface (routing ids + exact handler count) so a wiring migration can never
  silently leave the showcase static again.
- `HTMLDocument.includeRuntime: false` now genuinely suppresses the client
  boot (no `webui-config` meta, no engine/chamber script tag) and switches
  the csp to the no-runtime shape (no `wasm-unsafe-eval`, no `ws:` in
  connect-src); an explicit `clientMode` still wins. the parameter had drifted
  inert during the engine-first flip and a loose `<script>` pin masked it —
  the pins are hardened and the static showcase artifact is script-free again.

### charts

- `RadarMark` and `RadialMark`: a closed polygon per series over shared axes, and
  a *stroked* gauge arc (track + value arc + centered percentage, clamped
  0...100). `chartAspectRatio` makes the square viewBox a gauge wants expressible.
- `AreaMark(...).areaGradient(_:)`: an area fill from a `<linearGradient>` whose id
  is derived from the gradient's own contents, so it is stable across renders and
  collision-free between charts sharing a page.
- css-only hover tips on bars, points, sectors and radar vertices (revealed by
  `:hover + .chart__tip` - no javascript, no new event), with the divergences
  documented in `Documentation/CHARTS.md`.
- **negative values render correctly**: bar edges are normalized (a negative datum
  used to collapse to a zero-height rect) and the bar domain always spans zero.
  charts also carry intrinsic `width`/`height` now - without them a `viewBox`-only
  svg fell back to the 300x150 replaced-element default and every chart rendered at
  ~0.47 scale, axis labels included.

- **chart text keeps its size**: the figure publishes the width it was laid out
  for (`--chart-w`), renders at it, may compress to 92% — 12px labels still paint
  11.04px — and pans below that. before this, in-svg text multiplied by the
  container's scale, so a 390px viewport painted 10px axis labels at **3.6px**.
  the plot is inline-size-contained (so the pan works in any container) and the
  figure declares its own width (a chart contributes no intrinsic width, so a
  content-sized container collapses to its text). chart text moves onto
  `--font-size-xs`.
- the figure's **accessible name is the chart's title** when one is set
  (`.chartAccessibilityLabel(_:)` still wins), instead of `Chart with N marks` —
  and the singular case reads `Chart with 1 mark`.
- the **inert scroll API is removed**: `ChartScrollAxes`,
  `ChartConfig.scrollAxes`, `ChartConfig.visibleDomain`, `.chartScrollableAxes(_:)`
  and `.chartXVisibleDomain(_:)` shipped with no reader anywhere (no renderer, no
  runtime, no css), so every call was already a no-op — see the note in
  `Documentation/STABILITY.md`. the replacement for the intent is the plot's pan
  behaviour or a declared design width via `.chartHeight` / `.chartAspectRatio`.
- `designer/chart-mobile-audit.mjs`: a gate over six viewports × two themes that
  asserts painted text ≥ 11px, the **visible fraction** of every plot, label
  collisions, tip reachability and page overflow (five assertions per slide,
  six from 390px up).
- the showcase charts section is a responsive gallery — `chartHeight(150)` plots
  in `Grid(columns: .custom("repeat(auto-fit, minmax(min(100%, 344px), 1fr))"))`
  tracks — so every chart is fully visible from a 390px viewport up, 1-up on a
  phone and 3-up at 1440px.

### data table

- `WebUITable.hiddenColumns` (server-owned column visibility), plus the client fix
  that made composite controls work at all: a click's `targetId` now resolves to
  the nearest id-bearing element *inside* the component, so a menu item reports
  itself instead of omitting the id - which had made the server answer nothing.

### blocks

- `WebUIBlocks` (library) and `WebUIBlocksServer`: seven standalone page scaffolds
  - dashboard, login, signup, four sidebar variants - plus a patterns block
  (carousel, menubar, questionnaire), served one per process with no showcase
  dependency. composition only: every class a block emits already exists in the
  sheet, and a pin proves it.

### direction

- `HTMLDocument`/`WebUIDocument` gain `dir:` (emitted on `<html>`, omitted when
  unset, invalid values dropped). the sheet's flow-relative rules are logical now
  (`margin-inline-*`, `padding-inline-*`, `border-inline-*`,
  `text-align: start|end`); what stays physical is the arrow/chevron geometry,
  documented and pinned by a ratchet.

### long tail

- `WebUICarousel` (css scroll-snap on a focusable track, so the arrow keys scroll
  it) and `WebUIMenubar` (panels open on hover and on `:focus-within`, so it is
  keyboard reachable) - both zero-js, divergences documented. a css-only
  split-pane was **scrapped**, with the probe recorded: a `flex: 1` pane cannot be
  resized by `resize`, and css cannot let a handle move a sibling.

### verification

- new gates: `designer/blocks-sweep.mjs` (every block, 320/768/1440, both themes,
  no-overflow and parts assertions) and `designer/rtl-audit.mjs` (both directions,
  both themes, with an ltr control). the pin that enumerates every class a block
  emits has now caught three pre-existing orphan classes - css emitted by shipped
  components with no rules in the sheet.

### the wasm monolith client is deleted

- `WebUIClientRuntime`, `WebUIClient` (and their test target), the `WebUIWasmPlugin`
  artifact carrier, the `wasm-client` plugin verb, the chamber/boot/worker assets and
  `WebUIBoot` are gone. **the engine is the client runtime**; wasm survives only as
  capability islands (`WebUIIslandCore`, `WebUIValidateIsland`, the `wasm-island`
  verb, `WebUIWasmTool`), which share the same toolchain and `WebUISharedCore` leaf.
- why: the chamber fetched and instantiated a 55 mb module (~12 mb brotli) on every
  app-mode page for work the ~37 kb engine does, and it could not render server
  views. `NEXT_ARCHITECTURE.md` records the measurement.
- `ClientBoot` survives, describing the engine boot only; the smoke preview's
  `WEBUI_BOOT=wasm` mode, its client routes and the demo pages are gone with the
  path. the six `WASM_*.md` design documents were deleted outright (git history
  keeps them). the consumer skill no longer promises a link-able client product.

### public surface

- **three dead public symbols removed** (measured: no non-comment reference
  outside their own declaration, no conformer, no renderer):
  - `AnyView` (`WebUICore`) — the framework's erasure idiom is `[any View]`, so
    the wrapper was both unused and misleading about the intended shape.
  - `UserStore` and `Authenticator` (`WebUIAuth`) — a never-implemented identity
    seam: nothing in the repo conformed to either, and no shipped API accepted
    them. `Credential` and `Identity` stay as the data vocabulary, and a host
    wires its own verifier directly (as `WebUIAuthExample` does).
  `Documentation/API.md` (three table rows) and `AUTH_SESSIONS.md` (the protocol
  sketch, plus a note on why no seam is shipped) were updated in the same
  commit. the frozen surface is untouched — none of the three was listed.
- `Documentation/STABILITY.md` now records **measured consumption** of the
  frozen surface: 9 frozen names have no library and no demo consumer (the
  `APISurfaceTests` pin is their only exerciser), and 16 showcase-rendered
  components sit *outside* the promise. the promise itself is unchanged; the
  mismatch is documented rather than implied, and every name is listed as a
  candidate for review at the next major.
- **`CSRFProtection.token(for:…)` no longer leaks the crypto dependency's error
  type.** it is public and `throws`, but an hmac failure propagated `RAW_hmac`'s
  error — a caller could not catch it without importing rawdog. the failure is
  now caught and rethrown as `CSRFError.signingFailed`, a case that was declared
  and documented but never actually thrown. a caller that previously matched the
  hmac error must match `CSRFError` instead; the success path is byte-identical.
  the cause is collapsed on purpose — no caller can act differently on which
  internal step failed.
- doc truth: `AUTH_SESSIONS.md`'s login flow named `PasswordAuthenticator` (no
  such type — now `PasswordVerifier`), and its entropy note described the
  `.signingFailed` throw before the code produced one. both corrected (the
  second by fixing the code, above).
- `Documentation/IMPLEMENTATION_PLAN.md` (688 lines; self-declared "historical
  plan") removed, matching the wasm-design-doc precedent — git history keeps it.
  its four inbound references (`Documentation/API.md`, `Documentation/README.md`,
  `README.md`, `Sources/WebUIAuth/WebUIAuth.swift`) were updated in the same
  commit.
- `CHANGELOG.md` itself carried a stray generator placeholder token in the
  wasm-deletion section (it had swallowed a word); removed.
- **the render path's additive surface** (the render-buffer arc: `S0`–`S4a`):
  `View` gains `render(into buffer: inout HTMLBuffer)` and `ViewModifier` gains
  `decorate(_:into:)`, both *defaulted* requirements — a conformer that
  implements only `render()` / `apply(to:)` keeps rendering byte-identically,
  which is what keeps this a minor. `HTMLBuffer` is a `public` **type** (a
  protocol requirement is implicitly as visible as its protocol, and the
  requirements name it) while **every member stays `package`**: this is the
  framework's own render path, and the members open with the 2.0 flip, when
  `render(into:)` becomes the requirement and `render()` a deprecated
  convenience. pinned by `APISurfaceTests.renderBufferAdditionsPin` and
  documented in `Documentation/API.md`'s View Protocol table. measured on the
  reference box (Debug, interleaved passes): page render ≈ -11% against the
  pre-arc tree, with byte-identity held on every page, every gate, and both
  platforms. the rest of the design-system migration was scoped, measured
  neutral, and deliberately deferred to the flip.

### server: linux + speed

- **the server runs on linux.** three apple-only dependencies were removed, each
  verified on a linux box rather than reasoned about: `CryptoKit` (the stylesheet
  content hash — now the framework's own `SHA256` over rawdog, digest
  byte-identical, so the content-addressed css url did not move), the
  `WebUICompression` C target (`compression.h` is apple's libcompression — and it
  backed `GzipEncoder`, which **no call site ever invoked**: `respond(gzip:)`
  accepted the flag and ignored it, so every page and asset shipped uncompressed
  while claiming gzip), and a missing `libm` link for the zero-dep leaf
  (`Double.rounded()` lowers to a `round` call, which no island product otherwise
  pulls in). the test target also needed `FoundationNetworking` and a guard for
  `URLSessionWebSocketTask`, neither of which exists in swift-corelibs-foundation.
- **class validation is 7.8× faster.** `HTMLClassValidator.classTokens` ran a
  swift regex over the whole rendered document — 30.7 ms of every 166 KB page.
  it is now a single-pass byte scanner at 3.9 ms, measured A/B on identical
  input. the orphan ratchet's guarantees are unchanged (all 816 tests, including
  the ratchet, still pass).
- **page latency on the reference box fell 40%** (p50 66.08 → 39.68 ms) and
  throughput rose 73% (15 → 26 req/s) — the render is the whole cost, and both
  figures track the validator's speedup. the page is byte-identical (166,167 B).
- transport: **keep-alive** replaces `Connection: close` (200/200 requests now
  reuse one socket instead of none), **tcp_nodelay** is set on accepted children
  (nio sets it for client channels only), `respond` writes the body into the
  channel's buffer in one copy instead of two, and the framework's own assets
  (320 KB css, engine, shell) are pre-encoded once at startup instead of per
  request. the read-idle reaper and the 256-connection admission gate are
  unchanged, so the bound on live connections still holds.
- `WebUIShowcaseServer` gains `--render-bench N` (an instrumented render profile:
  page with/without validation, a synthetic node tree, the id/escape/growth
  micro-paths, and a scanner A/B) and `--no-class-check`.
- profiles disproved three plausible micro-optimizations and one attempt:
  `nextComponentID` (mutex + string alloc) is under 0.5 µs, the `htmlEscape`
  guard under 3 µs, and `reserveCapacity` changes nothing for 2,850 appends. a
  utf-8 byte-scan rewrite of `htmlEscape` measured *slower* (4.15% of render cpu
  against 2.05%) and was reverted, with the result recorded in the code. the
  render is flat and arc/string-bound: no symbol exceeds 4.5%, and the remaining
  cost is ~5.7 µs per node — the case for the buffer-based v2 render path.

## [1.0.0] — stability epoch (2026-09-20)

### stability epoch

- `Documentation/STABILITY.md` — semantic-versioning policy, the frozen
  consumer surface (enforced by `Tests/WebUITests/APISurfaceTests.swift`:
  compile-time initializer pins + render-contract assertions), deprecation
  rule (one full minor), and the honest known limitations (session caps are
  deployment policy; the wasm client runtime does not mirror the JS
  runtime's keyboard affordances; modal focus trapping pending; charts
  youngest).
- `WebUIAuthExample`: per-session interactive state containers (`SessionStates`
  — bounded, purged on logout/expiry by the sweep); ceremony test proving two
  authenticated sessions get independent state.
- modal `Escape`-to-dismiss in `webui-runtime.js` — the dismiss control is
  activated through the normal routed-click path (verified against a live
  server; no console errors).
- wasm trajectory status corrected: phases 0–6 executed in `dev` (P3/P4/P5
  landed), phase 6 (size diet + per-SKU distribution) declared post-1.0.
- docs made application-type agnostic and the webui-design-system skill
  dropped its chat-streaming knowledge at the owner's request.

### added

- icon catalog tripled: **618 glyphs** (was 206). the 64 remaining
  non-brand Feather icons plus a curated 348 from Lucide (ISC — Feather's
  successor, same 24-grid / 2-stroke line language; 19 further brand
  logos and 3 icons whose compact arc data trips the bounds tokenizer are
  excluded). manifest `_meta`
  records both licenses; titles follow the existing `Name Title` convention
  and tags combine name words with the upstream tag list. the full preview
  was vision-passed in both themes across all 10 categories.
- interactive `WebUITable` — server-driven sort / select / expand: clickable
  headers with `aria-sort` + `.sort` affordance, select-all / per-row
  checkboxes (`aria-checked="mixed"` for partial selection), per-row detail
  expansion with `.table__detail-row`. stable control ids
  (`{id}-sort-{col}`, `{id}-select-{rowId}`, `{id}-expand-{rowId}`); the smoke
  server's table card is the reference implementation.
- companion primitives: `WebUIStat` (KPI card with trend + normalized inline-svg
  sparkline), `WebUIPagination` (windowed list with `…` ellipsis, stable
  control ids, `aria-current`), `WebUITimeline` (vertical/horizontal, four
  statuses), `WebUITree` (recursive nodes, CSS open/close, server-driven
  selection, stable row ids), `WebUIBreadcrumb` (ellipsis collapse, sanitized
  hrefs), `WebUIDescriptionList` (`<dl class="list--desc">`).
- table feature set: `.table-wrap` scroll container (sticky thead), per-column
  `alignments` (`.num` numeric-column class), `footer` (`<tfoot>`),
  `emptyState` (colspan row), and `striped` / `hoverable` / `compact` /
  `responsive` variants.
- `WebUIAuth` foundation (M0): identity model, `SessionToken`
  (SecureRandom-only, SHA-256 hashed at rest), `HTTPCookie` parse/build with
  the full flag surface and `__Host-` rules, `InMemoryAuthSessionStore` and
  the `AuthSessionStore` protocol, Argon2id password verification with
  dummy-hash equalization, `AuthContext` `@TaskLocal`.
- `WebUIAuthExample` — login-gated interactive demo on :9091 (`admin` /
  `password`): runtime-free native-POST login page, CSRF-protected POST
  logout, origin-checked WebSocket upgrade, per-event session-liveness
  enforcement (post-logout sockets are redirected and closed).
- `constantTimeEquals` in the core (`Sources/WebUI/ConstantTime.swift`);
  `CSRFProtection.validate` switched to it.

### removed

- the QuickLMDB-backed `LMDBAuthSessionStore` and its tests. `WebUIAuth`
  session storage is protocol-driven (`AuthSessionStore` + in-memory store);
  a persistent store is backend-provided — no database dependency remains in
  the package.

### fixed

- gate integrity: `browser-smoke` self-resolves the swiftly-hosted wasm toolchain
  (invoking `~/.swiftly/bin/swift` directly — order-independent, unlike
  `source env.sh`) so its client-mode probes run instead of silently
  self-skipping; a registered sdk whose build fails is now a gate failure, and
  sdk-less runs label their skips in the summary instead of claiming a full pass.
- gate identity: the smoke/fullstack/browser gates mint a per-run nonce
  (`WEBUI_SMOKE_NONCE`) that the server reflects on every response
  (`X-WebUI-Smoke-Nonce`); the readiness probe requires it, so a stale or
  foreign process holding the port fails the gate loudly instead of
  false-passing. the browser gate also hard-kills its spawned server on every
  exit path so a failed or truncated run cannot orphan it on :9123.
- asset plugin now fails the build when `designer/assets/` is missing or empty
  instead of warning and letting a stale/empty embed ship.
- render-token replay gate: a token this session minted but LRU-evicted now
  resolves through a bounded forward chain and the page is handed the live
  token as an in-place `token` refresh over its existing socket — no reload,
  no logout. a genuinely foreign/forged token still fails resolution (the
  cross-session gate stays intact); a reload is now only the fallback for a
  valid session whose router entries have all been swept.
- the wasm chamber now runs the same parse-and-strip fragment sanitizer as the
  server runtime on every fragment write (`applyUpdates`/`setInnerHTML`),
  closing the client-path sanitization gap.
- dark-theme accent-text contrast and the designer-preview layout.
- page shell + form-control theming across the design system (polish pass).
- the default `title` was `"WebUI UI"` (a stutter) in both `HTMLDocument` and
  `WebUIDocument`; it is now `"WebUI"`, so a document that omits `title` no
  longer ships a doubled brand in the tab. the showcase's own title/heading
  ("WebUI UI Showcase") is corrected to "WebUI Showcase".
- documents now emit a branded tab icon: a 32 px accent-tile/window glyph
  inlined as a `data:` uri in the head (the framework csp already permits
  `img-src data:`), so a host that serves no `/favicon.ico` still gets a
  branded tab and the browser no longer logs a favicon 404 on page load.
  `HTMLDocument(icon:)` accepts a custom `<link>` or an empty string to
  suppress.
- `WebUIDocument` gains `rawStyles:` — page-scoped styles appended after the
  design sheet, used by the login page, whose `.login`/`.login__card`/
  `.login__form` classes had no rules and rendered as an ungrouped form row
  at the top-left of the page. the login screen is now a centered raised card
  with a full-width form column.
- the auth example's throttled (`429`) and not-found (`404`) text responses
  now send `Content-Type: text/plain; charset=utf-8`; without it the browser
  mis-decoded the em dash and painted a bare mojibake page.
- `respond404` in the example and smoke servers returned http 200 with a
  "not found" body; it now returns `404`.

### changed

- `WebUIComposer` sends on **Enter** (Shift+Enter for a newline): a plain
  Enter inside a `form.composer` textarea now submits the composer (via
  `form.requestSubmit()`, the same path as the send button) instead of
  inserting a newline. runtime behavior only — no markup/CSS change; pinned
  by `runtimeComposerEnterSubmits`.
- client transport wiring: the chamber opens a WebSocket when the boot config
  declares a `wsUrl`, forwards events through it (echoing the render token),
  and routes inbound server `update`/`redirect`/`reload` frames — `update`
  frames advance the sync ledger via the new `webui_apply_seq` export before
  applying their (sanitized) fragments. `wsSend` with no open transport
  now warns once instead of silently dropping. the local demos stay silent
  (`wsSent === 0`): they ship no `wsUrl`.

- icon stroke style tightened: `WebUIIcon` / `WebUIIconCustom` / the preview
  generator now emit `stroke-linecap="butt"` + `stroke-linejoin="miter"`
  (flat stroke ends, crisp corners) instead of the Feather round
  treatment — geometry untouched. zero-length dot markers (`alert-circle`,
  `info`, `list`, the faces, …) carry an explicit per-element
  `stroke-linecap="round"` in the manifest so they survive the butt cap.
  component glyphs (table sort/expand arrows, stat trend arrows) and the
  select caret match the new style; data-ink strokes (chart lines) stay
  round.
- 398 tests / 35 suites (was 320 / 22) once the interactive table, companion
  primitives, and auth suites landed.

### changed

- `CommonCrypto` and `SecRandomCopyBytes` are replaced by the official rawdog
  crypto suite (`RAW_sha256` + `RAW_hmac`, v21+) plus a thin `/dev/urandom`
  reader on linux and `SecRandomCopyBytes` on apple for entropy. the rfc 4231
  hmac-sha256 vectors are pinned in `CryptoTests` and pass byte-identically on
  both platforms.
- linux support: the framework and its plugins build and pass the full suite
  on ubuntu 24.04 (swift 6.3.3). the plugins gained conditional
  `FoundationNetworking` (linux) imports for `URLSession`, a `Glibc`/`Darwin`
  guard for the socket-based probe, and dropped the
  `HTTPURLResponse.statusCode` readiness cast in favor of an any-body GET
  probe; `WebUIProbePlugin` shims glibc's typed `SOCK_STREAM` enum.
- the crypto suites added test coverage on top of the earlier 307 / 20 total
  (the current unreleased totals are 398 tests / 35 suites — see above).


### docs

- `DESIGN_SYSTEM.md` component reference rebuilt against the shipped css and
  `WebUIComponents` sources: removed the fictional `WebUIToggle`,
  `WebUIDropdown`, `WebUISelect`, and `WebUITextArea` sections, corrected every
  initializer signature and BEM class (`.button--full`, not
  `.button--full-width`; `modal__title`, `chip__remove`, `empty-state__icon`,
  `spinner__ring`, `tooltip__arrow`, …), and added the previously undocumented
  `WebUISkeleton`, `WebUIChip`, `WebUIEmptyState`, and `WebUISpinner` sections.

### changed

- `WebUIAssetPlugin` migrated to the URL-based PackagePlugin API
  (`directoryURL`, `pluginWorkDirectoryURL`, `URL` input/output files) — the
  package now compiles warning-free end to end.
- two test-target warnings fixed (`String(describing:)` for the optional
  `Mirror` label comparison; `var` → `let` for unmutated `RenderContext`
  locals).
- docc: confirmed deliberately out of scope — the package ships no `.docc`
  catalog and no docc plugin (`swift package generate-documentation` is not a
  configured subcommand); documentation lives in `Documentation/*.md`. the
  swift-audit docc check reports a clean package (no catalog, no warnings).


### added

- `RuntimeConfig` — the js runtime tuning knobs (debounce, reconnect, settle,
  log level, `wsUrl`) are now reachable from swift via `HTMLDocument` /
  `WebUIDocument`'s new `runtimeConfig:` parameter. a non-empty config emits
  `WebUIRuntime.init({...})` with only set keys; the default bootstrap stays
  byte-identical.
- `onFocusIn` / `onFocusOut` modifiers, matching the `HTMLEvent` cases that
  already existed without a delivery path.
- `.attribute(_ key:, _ value:)` — generic attribute modifier (and the
  `data-prevent-enter="false"` escape hatch).
- `FontWeight` and `TextAlignment` typed enums with `.custom(_:)` escape
  hatches, added as overloads — string call sites still compile.
- `minifyCSS(_:)` — render-time css minification for shipped pages.
- the core `LayoutStyles` now ships the `.zstack > *` overlap rule, making
  `ZStack` self-sufficient without the design-system stylesheet.
- `data-dismiss` / `data-remove` markers on dismissible alert/toast/modal and
  removable chip close buttons.

### changed

- `sanitizeURL()` (and the js router's `isSafeUrl`) strip c0 controls and
  ascii whitespace before the scheme check, matching the browser's URL parser
  — padded and obfuscated `javascript:` URLs are now blocked on both sides.
- every `id` / `class` / `name` / `for` / `data-status` / `method` / icon
  emission site across the core primitives, semantic containers, and
  design-system components is now html-escaped.
- the fragment sanitizer now parses each patch into a detached DOM subtree
  and strips scripts, `on*` handlers, and unsafe URL attributes on the real
  nodes — the parser itself resolves character references and quoting, so
  entity-obfuscated, unquoted, and whitespace-obfuscated `javascript:` URLs
  are all neutralized (the previously-bypassing `&Tab;`/`&NewLine;`/unquoted/
  space-less-handler payloads are now blocked).
- focus/blur events are delivered via the bubbling `focusin` / `focusout` and
  normalized to the declared event name — `.onFocus` and `.onBlur` now
  actually fire.
- click events carry the clicked element's `targetId` and `targetClass`, so a
  container handler can disambiguate without per-button wiring.
- `keydown` Enter no longer preventDefaults inside `TEXTAREA` /
  `contentEditable`.
- `GridColumns.fixed(n)` emits grid-safe `repeat(n, minmax(0, 1fr))` and is
  distinct from `.fraction(n)`; `.autoFill(n)` / `.autoFit(n)` treat n as the
  minimum track size in px.
- `markdownToHTML(_:)` is a real minimal safe subset (atx headings, lists,
  bold/emphasis/code/links, escaped input) instead of a `<p>` stub.
- `highlightCode(_:language:)` remains escape-only and is now documented
  honestly as such.
- shipped pages minify the embedded css at render time (no comments, no blank
  lines) — smaller payloads, and the no-comments-in-shipped-assets law holds
  for css on the wire while the designer file keeps its notes.
- 307 tests / 20 suites (was 264 / 11).

### fixed

- `javascript:` URL execution via control-character obfuscation (leading
  whitespace and embedded tab/newline) in `sanitizeURL` and the js router —
  verified in a live browser.
- attribute injection via `id` / `class` / `name` / `data-status` / `method`
  on primitives and components.
- `.onFocus` / `.onBlur` never firing, because the runtime listened for
  non-bubbling events on `document`.
- entity-encoded `javascript:` fragments slipping past the client sanitizer.
- `Enter` in `TEXTAREA` being swallowed when a keydown handler was present.
- unpaired markdown delimiters emitting unbalanced tags (now render literal).

### added

- command plugins for the whole project tooling: `serve` (hosts the
  WebUISmokeTest server on :9123, run with `--disable-sandbox`), `smoke`
  (self-contained asset-integrity + page-structure gate), `fullstack-smoke`
  (self-contained live-WebSocket gate), `probe` (connect-based port check).
- `Documentation/ASSEMBLY.md` — the build/verification stage map.
- `.onOptimisticClick(predict:perform:)` — the optimistic/pending path. the
  client applies a render-time prediction to the DOM in the same turn as the
  click, auto-confirms when the authoritative update lands, and rolls back to
  last-known-good after `optimisticSettleMs` (default 5s) if nothing confirms.
  scoped to value-independent/idempotent transitions (e.g. reset); predictions
  are a render-time snapshot, so stateful increments are not optimistic yet.
- token-backed modifiers: `SpaceToken`/`ColorToken` enums plus
  `.padding(.four)` and `.foregroundColor(.primary)` that emit
  `var(--space-4)` / `var(--color-primary-500)` instead of raw px/hex.
- fluent event modifiers for the full delivered event set:
  `onKeyDown`/`onKeyUp`/`onKeyPress`/`onMouseDown`/`onMouseUp`/`onMouseOver`/
  `onMouseOut`; runtime `EVENT_TYPES` extended to match (keydown/keyup/keypress
  share key data; mouse events send `{}`).
- `EventRouter.handlerCount`.
- live interactive `WebUIExample` on :9090 — the example now upgrades `/ws`
  and round-trips counter + echo end to end (previously static-only).

### changed

- `WebUITheme` mirror retired: `design-system.css` is the single token source
  of truth. `WebUIDocument` ships layout styles + the nexus css only; the
  stale teal block is gone (~4KB/page). tests that pinned the mirror now pin
  the shipped css (nexus values, z-index scale, dark theme).
- `EventRouter.handle` logs a missing handler at `.warning` (was `.debug`).
- runtime `saveInputState`/`restoreInputState` now also capture/restore scroll
  position for scrollable fragment elements and re-focus non-form
  `[tabindex]`-focused elements across a patch.
- runtime filters delegated events by the element's declared `data-event` —
  a click-only component no longer receives `mouseover`/`mousedown`/
  `mouseup` (previously a real click fired all four and dispatched the same
  handler 4x).
- runtime `Router` no longer references an out-of-scope `log` — navigation
  and redirect are wired through a `createRouter(log)` factory so a server
  `{type:"redirect"}` actually redirects. smoke server gained a reserved
  `redirect-test` component path; `fullstack-smoke` asserts the redirect frame.
- `Documentation/GETTING_STARTED.md` rewritten — §6 decodes `WSIncoming` and
  wraps `WSOutgoing.update`, §7 shows only the auto-generated
  `data-component-id` pattern, plus a three-id concepts table; the manual
  `context.register` path is documented as an escape hatch.
- `Documentation/DESIGN_SYSTEM.md` token reference rewritten from the shipped
  css with correct nexus names/values, dark theme, and z-index scale.
- designer gate workflow is now single plugin commands; the designer shell
  scripts (`sync.sh`, `demo.sh`, `smoke.sh`, `fullstack-smoke.sh`,
  `browser-smoke.sh`) were removed.
- `showcase` now declares `writeToPackageDirectory` and writes
  `designer/previews/showcase.html` directly
  (`swift package plugin showcase --allow-writing-to-package-directory`).
- the browser layout gate runs as a self-contained node command
  (`node designer/browser-smoke.mjs`) — headless Chromium cannot run inside
  the plugin sandbox.

### fixed

- `Router` out-of-scope `log` made server-sent redirects silently no-op.
- optimistically-patched fragments that the server never confirms now roll
  back to last-known-good instead of sticking.
- scroll position lost when a fragment patch replaced a scrollable element.

- removed the stale `WebUIDesignerSync` plugin reference from the README.

- build tool plugin (`WebUIAssetPlugin`) that auto-generates `Assets+Generated.swift`
  from CSS and JS assets during `swift build`. no more manual `swift run WebUIAssetTool`.
- `CSRFProtection` — stateless HMAC-SHA256 token generation and validation.
  `Form` accepts optional `csrfToken:` parameter.
- `ObserverList.maxObservers` cap (default 100) to prevent unbounded growth.
- `EventRouter.maxHandlers` cap (default 10,000) to prevent unbounded growth.
- `sanitizeURL()` — blocks `javascript:`, `data:`, `vbscript:` protocols.
  applied to `Link`, `Image`, `Form`.
- fragment sanitizer (`sanitizeFragment`) — parses each patch into a detached
  DOM subtree and strips `<script>` tags, event handler attributes, and
  unsafe URL attributes before insertion.
- auto-generated CSP with per-document nonces. all inline `<script>` tags
  include `nonce="..."`.
- prototype pollution protection — `State.set()` rejects `__proto__`,
  `constructor`, `prototype` keys.
- `EventHandlerModifier` now uses unconditional `Logger.warning()` instead of
  `#if DEBUG` print for missing RenderContext.
- `injectAttributes` now passes closing tags through unchanged instead of
  wrapping in `<span>`.
- JS runtime now preserves keyboard focus (and caret) when a re-rendered
  fragment contains the control the user is editing.
- comprehensive `Documentation/` directory with 7 markdown files covering
  architecture, getting started, API reference, JS runtime, design system,
  and layouts.
- `AGENTS.md` and `CONTRIBUTING.md` for project guidance.

### changed

- JS runtime input debouncing now uses trailing + max-wait semantics: a burst
  of keystrokes on a field coalesces into a single well-timed send instead of
  firing a leading event per keystroke. `change`, `blur`, and `submit` send
  immediately so no input is lost.
- JS runtime reconnect now applies 0.5–1.5× jitter to the exponential backoff
  delay so clients do not reconnect in lockstep.
- full visual redesign of the design system to the "nexus" language:
  indigo primary (`#6366f1` family, replaces the teal accent), cool
  neutrals, soft 6px radii (`--radius-button`/`--radius-input` no longer
  square), quieter shadows, and an all-sans type treatment (display serif
  retired — `--font-display` now mirrors `--font-sans`).
  dark mode is near-black-first: `--color-bg` `#060910`, raised surfaces
  `#0c111c`, solid primary button on `#4f46e5` with white ink.
  all control types unchanged; `designer/previews/designer-preview.html`
  palette swatches now read live tokens in both themes.
- `design-system.css` moved from `WebUIDesignSystem/Assets/` to
  `WebUI/Assets/` (co-located with JS runtime for plugin access).
- `Assets+Generated.swift` removed from source tree — now generated by plugin
  and gitignored.
- `EventRouter.State` thread safety — replaced `@unchecked Sendable` with
  `NSLock`-guarded access.
- `htmlEscape()` applied to event names and attribute keys/values in modifiers.
- `swift-docc-plugin` dependency removed (no DocC catalog exists).
- comment policy: inline `///` doc comments and `//` line comments are allowed
  in swift source again (the earlier strip within this cycle is superseded).
  the no-comment rule now applies only to the distributed web assets — the
  html, css, and js shipped to clients, which embed verbatim — those stay
  comment-free. framework prose documentation still lives in
  `Documentation/*.md`.

### fixed

- JS runtime keepalive: a pong no longer leaves a pending reconnect timer
  armed, which could have triggered a spurious reconnect on a healthy
  connection.
- JS runtime multi-select form fields now send a comma-joined string instead
  of an array (the server's `EventData.data` is `[String: String]`, so an
  array would have failed to decode).
- JS runtime `destroy()` now removes the `popstate` listener it registered.
- prototype pollution via `State.set("__proto__.polluted", value)`.
- XSS via WebSocket fragment injection — the string-regex sanitizer passes
  were replaced by a DOM-based sanitizer that also blocks
  `&Tab;`/`&NewLine;`-entity-obfuscated schemes, unquoted URL values, and
  space-less `on*` attributes.
- `javascript:` URL execution in `Link.href`, `Image.src`, `Form.action`.
- attribute injection via `EventHandlerModifier` and `HTMLAttribute`.
- CSP bypass — no default CSP and `'unsafe-inline'` required.
- silent handler dropping — `EventHandlerModifier` now warns in all build
  configurations.
- malformed HTML from `injectAttributes` on closing tags.

## [7.1.0] — 2025

### added

- `no-webui_pthread` made public.
- revised rawdog requirements.

### changed

- general improvements to `no-webui_ip` and other tooling.
- better support for Swift 6.2.
- `size_t` changed to `Int` throughout.

## [7.0.0] — 2025

### added

- `WebUI` — SwiftUI-for-web framework.
- `WebUIDesignSystem` — WebUI design system with 110 CSS tokens and 16 components.
- `WebUIExample` — HTTP/WebSocket example server.
- comprehensive smoke test suite (216+ tests).

### changed

- `no-webui_ip` revisions for better access to system address translation functions.
- `no-webui_fifo` fixes and cleanup.

## [6.x] — 2024-2025

earlier versions — core library development. IP addressing, futures, FIFO,
pthread wrappers, async streams, scheduling service.