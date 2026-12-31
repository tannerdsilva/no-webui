---
name: webui-design-system
description: "Use when BUILDING a frontend in your own Swift project with the no-webui public API: add the dependency, author views/components in Swift, wire live server round-trips, apply design tokens/theming, and serve + verify the page. For any kind of app UI — a shell, a dashboard, a chat-style page, a tool — see the 'Build your UI in Swift' section and the references index. (Maintaining the no-webui package itself — its designer assets, icon pipeline, showcase generation, smoke gates — is repo work documented in the repo's README/AGENTS.md, not this skill.)"
version: 3.3.0
author: Hermes Agent
license: MIT
platforms: [macos]
metadata:
  hermes:
    tags: [no-webui, swiftui-for-web, webui, design-system, public-api, frontend]
    related_skills: [no-webui, agent-chat-ui]
---

# WebUI Design System — build web UIs in your own Swift app

This skill is for **consumers** of the no-webui **public API**. You have your
own Swift executable/server (a dashboard, a console, a demo app) that
depends on no-webui as a package, and you want to author its frontend in Swift.
You do **not** edit the no-webui package — you compose its public views and
components.

Core idea: **your UI is written in Swift.** Views compose like SwiftUI,
`render(into:)` writes each view's bytes into a shared `HTMLBuffer` that
becomes semantic HTML, and the kernel JS runtime (`webui-kernel.js`, served at
`/ui/webui-kernel.js` and as the `/ui/webui-engine.js` alias the boot script
uses) patches the DOM over a WebSocket. The web is only the delivery surface.
`render(into:)` is the sole
`View` requirement; materialize any `BufferRendering` value with `.markup.html`.

## When to use

- You are building or restyling a page of your own no-webui app in Swift.
- You want server-rendered HTML with live round-trips
  (click/input/submit → Swift handler → DOM patch).
- You want to reuse the design system: buttons, cards, inputs, tables, tabs,
  trees, badges, empty states, and the app-frame shell components.
- You are debugging a rendered page — content flush against a container edge,
  wrong theme, poor contrast, or a `/ws` console error.

Don't use for: hand-written static HTML/CSS/JS landing pages, client-only SPAs,
or maintaining the no-webui package itself (that's the repo's `README`/`AGENTS.md`).

## Add the dependency

Consume no-webui as a **path dependency** from your host Package.swift:

```swift,illustrative="Package.swift dependency manifest fragment"
.package(path: "../no-webui")   // or a git url + version tag
```

and link the library products you need:

```swift,illustrative="Package.swift product manifest fragment"
.product(name: "WebUI", package: "no-webui"),
.product(name: "WebUIDesignSystem", package: "no-webui"),
.product(name: "WebUIServer", package: "no-webui"),  // WebApp + @WebSceneBuilder
.product(name: "WebUIChart", package: "no-webui"),   // charts
.product(name: "WebUIAuth", package: "no-webui"),    // login/sessions
.product(name: "WebUIHost", package: "no-webui"),    // authenticated multi-session host
```

Then `import WebUI` and `import WebUIDesignSystem` in your Swift files (`import
WebUIServer` for `WebApp`). No external JS/CSS/npm — the design system and
runtime are embedded at build time. `WebUIChartSpec` is the pure chart grammar
(`WebUIChart` re-exports it); `WebUIWorkspaces` carries the `SheetSession` /
`CellAddress` types `WebUISheetTable` is built over — add that product and
`import WebUIWorkspaces` when you name them.

## Build your UI in Swift (the guiding principle)

- **Express every region as a `View`.** Compose `VStack`/`HStack`/`ZStack`,
  `ScrollView`, `Button`, `WebUICard`, `WebUITable`, … then
  `render(into:)` them (see *Compose and render a page*).
- **Prefer an existing component over any markup.** The design system covers
  buttons, inputs, cards, badges, tabs, trees, tables, lists, segmented
  controls, sidebars, panels, composers, empty states. Reach for one first.
- **Add a NEW Swift component before ever reaching for markup.** If no existing
  component fits, add a `struct …: View` (conforming to `View`, in your own app
  or, if it's generic enough, upstream in no-webui) so the next UI reuses it.
- **The smell to avoid:** raw `<div>`/`<button>` strings, `class="…"` literals,
  inline `style=` attributes, or `Raw(...)`/`Div` blobs building markup in your
  host. That's the anti-pattern. Keep the host declarative.
- **Interactivity is Swift too.** An `OutcomeHandler` is
  `@Sendable (EventData) async throws -> HandlerOutcome`; wire it with
  `.on(_:id:outcome:)`, `.control(id:on:perform:)`, `.onClick(id:outcome:)` or
  `Element(_:control:)` — never hand-inject JS.

## The design system you compose

**Two naming families, and the prefix tells you which.** The SwiftUI-aligned
*control* family is **un-prefixed**: `Button`, `TextField`, `SecureField`,
`Toggle`, `Slider`, `Stepper`, `Picker`, `Select`, `Menu`, `Drawer`, `Popover`,
`Dialog`, `ProgressView`, `TabView`, `List`, `Gauge`, `DatePicker`,
`ColorPicker`, `TextEditor`, `AsyncImage`, `VideoPlayer`, `NavigationStack` /
`NavigationLink`, `DisclosureGroup`, `LabeledContent`, `ControlGroup`,
`ToolbarItem`, the `LazyVGrid`/`LazyHGrid`/`LazyVStack`/`LazyHStack` grids, the
element primitives (`Div`, `Span`, `Text`, `Heading`, `Link`, `Image`, `Form`,
`Table`, `Grid`, `Section`, `Divider`, `Spacer`, …) and the layouts
(`VStack`/`HStack`/`ZStack`/`ScrollView`/`Group`). The **composite / specialty**
family keeps the `WebUI` prefix (`WebUICard`, `WebUITable`, `WebUIAccordion`,
`WebUISidebar`, …).

Style a control through the SwiftUI door, never an `appearance:`/`size:`
argument: `.buttonStyle(.primary|.secondary|.outline|.ghost|.danger|.success|.warning|.borderedProminent|.bordered|.plain)`,
`.controlSize(.sm|.md|.lg|.xl)`,
`.toggleStyle(.switch|.checkbox|.button)`,
`.pickerStyle(.menu|.segmented|.inline|.radioGroup)`,
`.progressViewStyle(.linear|.circular)`. The `ControlClass` vocabulary behind
those styles is declared once in `WebUIWire`, so the host and an island agree on
what a button looks like.

**Do not trust a hardcoded component count — re-measure it.** The catalog below
is grouped by the source file each type is declared in, which is the only
grouping that cannot drift:

```bash
grep -rhoE '^public struct WebUI[A-Za-z]+' Sources/WebUIDesignSystem/*.swift | sort -u | wc -l
```

**Core set** (`WebUIComponents.swift`): `WebUICard`, `WebUIBadge`,
`WebUIAvatar`, `WebUISkeleton`, `WebUIToast`, `WebUITable`, `WebUIEmptyState`,
`WebUITooltip`, `WebUIStat`, `WebUIPagination`, `WebUITimeline`, `WebUITree`,
`WebUIBreadcrumb`, `WebUIDescriptionList`, `WebUIAspectRatio`.

**Shell / app frame** (`WebUIShell.swift`, `WebUISplitView.swift`, `WebUIAppShell.swift`):
`WebUIAppShell` (the page-level landmark frame: skip link, `header` with an
optional `header:` slot and primary `nav`, `main#main`, optional `footer`, and
an optional `sidebar:` rail that turns the body into a two-column grid and
collapses below 768px),
`WebUISidebar` (`WebUISidebarItem`), `WebUISegmentedControl`
(`WebUISegmentedItem`), `WebUISearchField`, `WebUIListItem`, `WebUIComposer`,
`WebUIPanel`, `WebUIEngineStatus`, `WebUIThemeToggle`, `WebUIItem`,
`WebUISplitView`, `WebUIDockLayout`, `WebUIStatusBar`. The flat
`List`/`LazyVStack`/`LazyHStack` doors live with the SwiftUI bridge.

**Turn transparency** (`WebUITurn.swift`): `WebUIReasoningBlock`,
`WebUIToolStep`, `WebUITurnSummary` — all fields are HTML-escaped and the
`.turn-*` styling ships with the design system.

**Navigation / chrome** (`WebUIExtrasNavOverlay.swift`): `WebUIBottomNav`,
`WebUIFab`, `WebUIWizard`, `WebUITransfer`, `WebUISplitButton`, `WebUIToc`,
`WebUIAccordion`, `WebUIActionSheet`, `WebUIHoverCard`, `WebUILightbox`,
`WebUIDropdown`, `WebUIComboBox`, `WebUICommandPalette`, `WebUIKbd`,
`WebUIScrollTop`.

**Data / rich display** (`WebUIExtrasData.swift`, plus `WebUICalendar.swift`,
`WebUIGantt.swift` and `WebUIKanban.swift`, split out in 15.2.0):
`WebUICalendar`, `WebUITimeZonePicker`, `WebUICountryPicker`, `WebUIGantt`,
`WebUIKanban`, `WebUIDataSheet`, `WebUIJsonTree`, `WebUIDiff`, `WebUITerminal`,
`WebUICodeBlock`, `WebUIMasonry`. Charts are a **separate product** — see
*Charts* below; there are no chart components in the design system.

**Forms** (`WebUIExtrasForm.swift`, `SwiftUIControlsBridge.swift`): `WebUIOTP`,
`WebUIMFA`, `WebUIMultiSelect`, `WebUIValidation`, `WebUIDropZone`,
`WebUISignature`, `WebUIInlineEdit`, `WebUIMasked`, `WebUIRating`, `WebUITag`,
`WebUIChipInput`, `WebUICardInput`, `WebUIInputGroup`, plus the bridged
controls `Stepper`, `DatePicker`, `ColorPicker`, `TextEditor`, `Gauge`,
`ProgressView`.

**Comms / state** (`WebUIExtrasCommsState.swift`): `WebUIMention`,
`WebUIReactions`, `WebUITypingIndicator`, `WebUINotification`,
`WebUIToastStack`, `WebUIBell`, `WebUIStatCard`, `WebUIDelta`,
`WebUISkeletonCard`, `WebUIAvatarStack`, `WebUIBadgeStatus`, `WebUIBadgeCount`,
`WebUIRadioGroup`, `WebUICheckboxGroup`, `WebUIBanner`, `WebUIActivityFeed`,
`WebUIMessageScroller`, `WebUIMarker`, `WebUIAttachment`, `WebUIChatBubble`,
`WebUIMessage`.

**Long tail** (`WebUIExtrasLongTail.swift`): `WebUICarousel`, `WebUIMenubar`.

**Sheet table** (`WebUISheetTable.swift`): `WebUISheetTable` — a
server-rendered interactive grid over a `SheetSession` from `WebUIWorkspaces`
(`import WebUIWorkspaces` to name the session and `CellAddress`). the API is
`init(id:session:rows:columns:selected:label:)` plus
`.onSelect { me, address in … }`, where
`SheetCellSelectHandler = @Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome`
and `label:` sets the grid's `aria-label`. the table emits typed `role="grid"`
(rows carry `aria-rowindex`, cells `role="gridcell"` + `aria-selected`). a
static render ships one root region and no per-cell ids; when `onSelect` is
wired every `<td>` is its own token region (`IDToken(seed: id).child("cell").child(row).child(column)`)
and the closure decodes `event.targetID` through a render-time
`[String: CellAddress]` map — a selection move patches the two moved cells
(~205 B on a 14×6 sheet) instead of the whole table.

Most of these are **presentational** display components; the **interactive
subset** self-wires through typed handlers (see the gotcha below). Pass a stable
`id` alongside a handler (`onToggle`/`onDismiss`/`onSelect`/`onChange`) and the
control routes to your Swift handler. Pick them over raw markup for any region
they express. The authoritative list + file groupings live in
`Documentation/DESIGN_SYSTEM.md`; when this section and the measured `grep`
disagree, the `grep` is right.

If a region needs markup no component expresses, add a Swift component (see
`references/high-level-shell-components.md` for the composition conventions and
the escaping/quoting pitfalls).

## Compose and render a page (all Swift)

```swift,illustrative="page example — bindings and sidebar items supplied by the page"
import WebUI
import WebUIDesignSystem

enum Action: Hashable, Sendable { case open, rename }

// the door every in-tree page uses: a typed `@ViewBuilder` body, not a
// pre-rendered `String`. `WebUIDocument` assembles the whole document — the
// design-system sheet link, the kernel script + `webui-config` meta, the
// auto-generated CSP + nonce, and the theme.
let doc = WebUIDocument(title: "Page") {
    // spacing is a step count on the sheet's scale: 1 == 4px, so 4 == 16px.
    VStack(spacing: 4) {
        Heading("Hi", level: .h2)

        Button("Go", action: {
            // a routed server round-trip; the body returns Void here
        })
        .buttonStyle(.primary)
        .controlSize(.md)

        TextField("Email", text: $email)          // Binding<String>
        Toggle("Notify me", isOn: $notify)        // Binding<Bool>
            .toggleStyle(.switch)

        Drawer(id: "nav", title: "Navigation") {
            WebUISidebar(items: sidebarItems, id: "nav-sidebar")
        }

        Menu(
            items: [MenuItem("Open", shortcut: "⌘O", action: Action.open)],
            id: "actions",
            onSelect: { ref, action in [] }        // @Sendable (ElementRef, Action) async -> [FragmentUpdate]
        )
    }
    .padding(6)                                    // 24px — six steps, never raw px
}

let html = doc.markup.html
```

- **`@ViewBuilder` is the body door.** the public `WebUIDocument` and
  `HTMLDocument` initializers take `@ViewBuilder body: () -> some View` (the
  spelling every in-tree page uses); the designated `WebUIDocument` init is the
  lean four-parameter
  `init(title:runtimeConfig:includeRuntime:@ViewBuilder body:)`, and every
  other field is a copy-returning modifier (`.theme(_:)`,
  `.locale(_:strings:direction:)`, `.clientFeatures(_:)`, `.stylesheets(_:)`,
  `.pageScope(_:)`, `.head(_:)` / `.head(raw:)`,
  `.contentSecurityPolicy(_:)` (typed) / `.contentSecurityPolicy(raw:)`,
  `.bodyAttributes(_:)`, `.checkClasses(_:)`, `.scheme(_:)`,
  `.themeStylesheet(_:)`, `.rawStyles(_:)`, `.lang(_:)`,
  `.dir(_:)`, `.stylesheetURL(_:)`, `.styleSharding(_:declaring:)`, `.clientMode(_:)`,
  `.contentSecurityPolicyExtras(_:)`, `.contentSecurityPolicyCapabilities(_:)`).
  the 14.x `.scripts(_:)` and `.devMode(_:)` modifier doors are **removed in
  15.0.0** (see *Release 15.0.0* below); the other 15.0.0 removals are
  `HTMLDocument.scripts`, `devMode`, `HMACSHA256`, `TypedIslandEntry`,
  `WebUIServer.Render`, `WebUIServerConfig.maxRoomCacheBytes` and
  `WebUIAuth/Cookie.swift`.
  a pre-rendered page takes a `RenderedBody` through
  `WebUIDocument(title:runtimeConfig:includeRuntime:rendered:)` — the bytes a
  render walk produced plus the manifest it harvested — so its compiled styles,
  island grants and CSP fold without a `Raw` seam; `RenderedBody` is not a
  `View`, and a page region around it is `doc.renderedBody.inPageRegion()`.
  `WebUIDocument` also has a `body: ViewNode` door for an already-built node;
  a page holding arbitrary markup wraps it in `Raw(.trusted(...))`. the builder
  harvests the document's facts (islands, styles, framework markup) from the
  same walk that renders, so nothing can drift.
- **`.markup` is the materializer** — the `BufferRendering` door that yields the
  bytes. `render(into:)` is the sole `View` requirement; there is no
  hand-materialized `String` step and the `HTMLBuffer` → `String(decoding:)` shim
  is gone.
- **Styling is a modifier, not an init argument.** `.buttonStyle(…)`,
  `.controlSize(…)`, `.toggleStyle(…)`, `.pickerStyle(…)`,
  `.progressViewStyle(…)` — the 1.x `appearance:`/`size:`/`variant:`
  initializer slots are retired.
- **Spacing is a step count, never a pixel count (13.0).** `VStack`/`HStack`
  take `spacing:` and the padding modifiers take a `Space` — an integer literal
  of steps on the sheet's scale, where `1` is `--space-1` = 4px. `spacing: 4` is
  16px; `spacing: 16` is 64px. write the number (`Space` is
  `ExpressibleByIntegerLiteral`): there is no named case to learn and no raw px
  to reach for.

`WebUIDocument` assembles the full HTML document: the design-system sheet link
(`DesignSystemAssets.stylesheetURL`, or an inline sheet when `stylesheetURL:
nil`), the kernel script + `webui-config` meta, an auto-generated CSP + nonce,
and the theme.

### Stylesheet sharding (`StyleSharding`)

`WebUIDocument.styleSharding(_:declaring:)` chooses how the page links the
design-system sheet:

- **`.full` (the default on every init)** — the page links the full
  content-addressed sheet (`DesignSystemAssets.stylesheetURL`); byte-identical
  to what an unmodified document emits.
- **`.automatic`** — prune the sheet to the classes the rendered body declares
  plus the engine vocabulary, the flat runtime-state classes (31 tokens) and the
  keyed runtime families (43, paid only when the body declared the witness
  class) through `DesignSystemAssets.stylesheetURL(declaring:)`, register that
  shard under its content address and link it alone: one
  `<link rel="stylesheet" href="/__assets/css.<tag>">`, memoised so a steady page
  pays one prune for the life of the process. the prune is class-exact (no BEM
  stem closure: `.card` keeps the `.card` rules, `.card__title` only when
  declared or in the runtime table). use it when the page's declared
  shard fits the budget (≤ 45,000 raw bytes) — a representative dashboard page
  prunes to 40,458 raw of the full 255,749 (84.2%). pass
  `declaring: [SheetClass.modal, SheetClass.modalHeader, …]` (typed `SheetClass`
  tokens; the `Set<String>` form stays for runtime names) for design-system
  classes a fragment branch renders without a first paint. an explicit
  `.stylesheetURL(nil)` still inlines the full sheet (the documented opt-out).

```swift,body
let page = WebUIDocument(title: "dashboard") {
    VStack(spacing: 3) { Text("hello") }
}
.styleSharding(.automatic)
```

the sheet record behind the link is `DesignSystemAssets.Sheet` — `tag`, `name`,
`css`, `gzip`, `brotli`, `url`, `classes: Set<String>` (derived from the bytes)
and `fallbackURL` (the full sheet's url). `DesignSystemAssets.sheet(tag:)`
answers a `/__assets/css.<tag>` request (`nil` → the full sheet); `WebUIServer`
serves that prefix route out of the box, and `DesignSystemAssets.prewarm()`
warms the full sheet and the build shards. the server-side shard guard
(`Sources/WebUIServer/ShardGuard.swift`) remembers the shard a session's served
document linked and, on the first fragment naming a class the shard cannot style
but the full sheet can, puts `<link href="<fallbackURL>"
data-webui-shard-fallback>` into that fragment — once per session. a full-sheet
page is never guarded; the fallback loads asynchronously, so the missing class is
unstyled for a frame. one consequence: the sheet's
`@media (prefers-color-scheme: dark)` block carries the dark token rule only, so
an `includeRuntime: false` page under OS dark gets the dark tokens without the
component tweaks (see *Tokens & theming*).

## The element layer (4.0): typed elements beyond the primitives

When a region needs an html element no primitive or component covers, compose
`Element` (a content element with children) or `VoidElement` (one of the nine
void tags) — never a raw `<tag>` string:

```swift,body
// a table cell with a span
Element(.td, [.colspan(5)]) { Text("x") }

// a disclosure
Element(.details, [.flag(.open)]) {
    Element(.summary) { Text("s") }
}

// a void element — no closing tag, no children
VoidElement(.img, [.src("/a.png"), .alt("a")])

// a label bound to a control
Element(.label, [.for("x")]) { Text("Name") }

// a link wrapping a span
Element(.a, [.href("/x"), .class("y")]) {
    Element(.span) { Text("x") }
}

// a button with builder content and routing
Element(.button, [.type("button"), .wire(Wire(ComponentID(seed: "save"), on: .click))]) {
    Text("Save")
}
```

- **`Tag`** — `Tag.td`, `Tag.details`, … are static tokens (one per html
  content element the framework frames; re-count with
  `grep -c 'public static let .* = Tag(' Sources/WebUIWire/Tag.swift` — the
  answer at 13.0 is 97); `Tag("details")` validates the name
  and traps on an invalid one; `Tag.custom("my-widget")` is the audited door
  for a custom element name. leading-dot inference works at the call site
  (`Element(.td)`). document-level tags (`html`, `head`, `body`, …),
  `iframe`/`object`/`embed`/`param`/`template`/`slot`, and `svg` stay out —
  `HTMLDocument`, `TrustedMarkup`, and the icon path own them.
- **`ElementAttribute`** — the closed, typed bag (re-count with
  `grep -cE '^\tcase ' Sources/WebUIWire/ElementAttribute.swift` — 54 at
  13.0): `.colspan(5)`,
  `.rowspan(2)`, `.scope(.col)`, `.flag(.open)`, `.href`, `.src`, `.alt`,
  `.for`, `.style(.margin, "0")`, `.aria([.label("Close")])`, `.wire(wire)`,
  `.data(name:value:)`, …. every value is escaped at one door; a rejected
  `href`/`src` contributes no attribute at all.
- **`.custom(name:value:)` is the one audited door** — for an attribute the
  vocabulary does not name:

  ```swift
  Element(.div, [.custom(name: "data-x", value: "1")]) { Text("x") }
  ```

  the name must match `[a-zA-Z_:][-a-zA-Z0-9_:.]*` (an invalid name traps) and
  is escaped too. prefer `.data(name:value:)` for a data attribute — it
  composes the `data-` prefix itself.
- **attribute order** — the convenience door (`class:`/`id:`) builds `id` then
  `class`, keeping the pre-4.0 bytes; the bag door keeps your order; modifiers
  append after the base bag. duplicate `class` names append (deduped) and
  duplicate `style` declarations append; any other duplicate key keeps its
  first value. `.style` canonicalizes to `prop: value;` — `margin: 0;`, not
  `margin:0`.
- **`Element` refuses a void tag** (and `VoidElement` refuses a content tag):
  that is a precondition, not a compile error, so use `VoidElement(.img, …)`
  for `img`/`input`/`br`/`hr`/`area`/`col`/`source`/`track`/`wbr`.

`Link` keeps its unsafe-href fallback: a rejected href renders the text alone,
never an `<a>` with no href.

## Client mode (islands in wasm)

The `View`/`ViewModifier` core can also run **inside the browser** as a wasm
capability island.
- **the client runtime is the kernel** — one source file,
  `designer/assets/webui-kernel.js`, shipped by the framework and served at
  `/ui/webui-kernel.js` (the boot script uses the compat alias
  `/ui/webui-engine.js`, the same cached bytes; older docs say "the engine" for
  this same runtime): a consumer app links `WebUI` and nothing else. the
  published monolith `.wasm` **client application** was deleted — the kernel plus
  per-page wasm capability islands is the client architecture now.
  `WebUIClientRuntime` still ships as a product, but it is the island-side wasi
  entry harness (the shared `webui_*` export surface every artifact implements),
  not a client app; you do not link it from a host.
- **capability islands are the wasm path**: cross-build every `*Island` product with
  `swift package --disable-sandbox plugin wasm-island --all` (isolated scratch root,
  one per sdk and per configuration; custom sections stripped by default; needs
  `--disable-sandbox`). the
  verb gzips each artifact, audits its graph/symbols/exports and writes
  `.build/wasm-islands/IslandsManifest.json`; the build-tool plugin then embeds it as
  `WebUIIslandAssets` (`all` for the server config, `urls` for
  `RuntimeConfig(islandURLs:)`), so the engine fetches a content-addressed
  `immutable` url and degrades to the base path when the artifact is absent. the
  repo's `WebUIValidateIsland` is the reference island: one Foundation-free core,
  compiled to wasm and exercised natively by the same tests.
- **declare an island, don't wire it**: `IslandView(MyIsland.self, input: value)`
  (`MyIsland: Island` with `static var name: String` and
  `static func body(_ input: Input, width: Int?) -> ViewNode`, the same Swift and
  the same markup DSL both sides) renders the engine's mount point, and
  `WebUIDocument` collects the name out of the body into the emitted config —
  declaring the view is the whole wiring, no manual `capabilities:` entry. an
  absent artifact degrades to the server-rendered fallback. `Input` defaults to
  `String` (a typed payload sets `typealias Input` and rides the versioned
  frame), a resizable island says `static var resizes: Bool { true }`, and
  `capabilities` declares any host door the artifact needs (`ClientCapabilities`).
- **local interaction needs no server**: an `InteractiveIsland` keeps a `State`
  per region (seeded by `initialState(from:)`), steps it in
  `reduce(_:action:)`, and a control tagged `.islandAction(_:)` re-renders just
  that region through the artifact — zero websocket frames. `handle(_:state:host:)`
  and `render(_:host:)` are the binary-event / canvas doors.
- **`IslandMount`** is the handle-backed page door for an island whose
  conformance lives in a wasm-only target (or that hands you a handle):
  `IslandMount(MyIsland.handle, argsJSON: args, fallback: fallback)` emits the
  same region bytes as `IslandView<I>` (`Sources/WebUI/Island.swift`) without
  naming the conformance type at the call site.
- **app bundles (`IslandBundle` + `ClientFeature`, `WebUIClientRuntime`).** one
  artifact can register several members: a type with
  `@IslandBundleBuilder static var islands: IslandList` (accepting `Island`,
  typed `Island`, `InteractiveIsland` and `ClientFeature` members) plus the
  extension `static func main()`; `capabilities` defaults to the union of every
  member's grant. a `ClientFeature` is a local client behaviour delivered with
  the bundle — `static var name: String`, `static var capabilities`
  (default `[]`), `static var channels: [FeatureChannel]` (a feature with no
  declared channels is bound to the `.domAction` channel 16), and
  `static func handle(_:sink:) -> FeatureOutcome?` (returning `.ops([DOMApplyOp…])`
  — v1 opcodes only — or `.handled` / `.reply`); `frame(_:sink:)` defaults to
  `nil`. a page mounts a bundle member with `IslandView<MyIsland>` — no
  bundle reference appears in the host page.
- **if you came here for a wasm *client* app: that path is gone.** migrate to the
  kernel, or to an island for the specific local behaviour you needed.

the authoring contract, with both worked examples, is `Documentation/ISLANDS.md` in
the framework repo.

## Client features (modular shards)

The kernel's client modules are modular: every module cluster is one bit of a
`ClientFeatures` bitmask, and a page's bit set selects the content-addressed
shard script its document links. the `anchor`, `filter`, `table` and `forms`
rows are **retired** — their bit is kept, their shard file is deleted and ships
zero bytes (the native anchor rules + frozen `webui-anchor-fallback.js` and the
server behaviour own them); the `a11y-ext`, `dnd`, `selection` and `split` rows
are **deferred-live** — their shards still ship.

- **`ClientFeatures`** is an `OptionSet` over `UInt16` (`WebUIWire`), generated
  from `designer/assets/client-features.txt`: `.core`, `.islands`,
  `.extensions`, `.upload`, `.anchor`, `.dnd`, `.split`, `.filter`,
  `.selection`, `.table`, `.forms`, `.a11yExt` (`ClientFeatures.all` lists every
  bit; the bit assignment is the wire and a retired feature keeps its bit).
- **`ClientAttribute`** is the typed `data-*` vocabulary — one generated static
  per token (`.action`, `.componentId`, `.theme`, `.islandAction`,
  `.dropTarget`, …), each carrying its `name: StaticString` and its owning
  `feature: ClientFeatures`. attach one with `.client(_:value:when:)`, which
  settles the same `.behavior(name:value:)` attribute the engine reads.
- **resolution:** `ClientAssets.resolved(manifest:declared:bodyMarkup:)` unions
  the manifest's features, an explicit `clientFeatures:` set
  (`HTMLDocument(clientFeatures:)`), the features implied by every `data-*`
  token in the rendered body, and `.core`; an island mount implies `.islands`.
  `.core` alone selects the empty shard, which is never registered or emitted.
- **serving:** `ClientAssets.shard(for:)` assembles the shard (selected module
  fragments + installer) and content-addresses it by `tag` (the first 8 hex of
  SHA-256); `scriptTag(for:)` emits
  `<script src="/__assets/client.<tag>.js" data-webui-client></script>` ahead of
  the engine. `WebUIServer` answers those urls from the same in-process cache
  (an unknown tag is a 404, no fallback shard). `ClientAssets.prewarm()` warms
  the empty shard at startup.

## Tokens & theming

- **`Space`**: the spacing step count → `var(--space-N)` (`1` = 4px, `4` =
  16px, `6` = 24px; steps outside the sheet's thirteen render as
  `calc(var(--space-1) * N)`). write the integer — `.padding(4)`,
  `VStack(spacing: 2)`. the 12.x named-case spelling of the scale is retired
  with the type it belonged to. never raw px.
- **ColorToken**: `.primary`, `.text`, `.textMuted`, `.textFaint`, `.border`,
  `.background`, `.backgroundRaised`, `.success`, `.warning`, `.danger`, …
  → `var(--color-*)`. the CSS file is the vocabulary's source of truth; the Swift
  `WebUITheme`/`@Theme` surface (`DesignToken` keys) is the typed way to restate
  them — a token override there is compiler-checked.
- **Semantic tokens** (in `design-system.css`): light bg `#f4f6f8`, raised
  `#ffffff`; dark bg `#060910`, raised `#0c111c`; primary indigo `#6366f1`
  (light action fill `#4f46e5`; dark link `#818cf8`); radii `--radius-md` 6px
  (buttons/inputs), `--radius-xl` 12px (cards).
- **Dark mode is one authored dark pass plus a `data-theme` attribute.** the
  sheet authors its dark rules once on `:root[data-theme="dark"]` (the token
  block and every component override); the `@media (prefers-color-scheme: dark)`
  block is derived at build time and carries the **token rule only** — one
  `:root:not([data-theme="light"])` rule with `color-scheme: dark` and the dark
  token declarations, no component mirrors. a page with the kernel resolves
  `system` to `data-theme="dark"` before paint and gets the whole dark pass
  (tokens + component overrides); a page with no runtime
  (`includeRuntime: false`) under OS dark gets the dark tokens alone —
  token-driven colours are dark-correct, the non-token component tweaks keep
  their base declarations. `data-theme` on `<html>` is the **resolved** theme
  (`light` / `dark`) and `data-theme-mode` is the stored **preference**
  (`light` / `dark` / `system`). the kernel reads the `localStorage` preference
  (`webui-theme`) first, else a server-rendered `data-theme-mode` (falling back
  to a legacy server `data-theme`), else `system`; it resolves `system` against
  `prefers-color-scheme` and reflects both attributes. a server-rendered
  `data-theme="dark"` / `"light"` resolves as that mode. the inline pre-paint
  prelude (`HTMLDocument.themePrelude`, a nonce-carrying script in `<head>`, on
  by default) applies the stored choice before first paint. `WebUIThemeToggle`
  (System/Light/Dark, in `WebUIShell.swift`) drives `[data-theme-choice]`
  buttons client-side and persists `webui-theme`, no round trip. Design and
  verify **both** themes; never hardcode a theme. On a page-scoped tweak, put
  it in `WebUIDocument.rawStyles` — and note that **unlayered css always wins**:
  the sheet ships in `@layer webui, webui.utilities`, so rawStyles, an app
  stylesheet, and the theme sheet outrank the framework by cascade origin.
  no `!important`, no matching specificity. the shipped sheet's minifier
  (`minifyCSS`) collapses whitespace and drops the whitespace the grammar makes
  insignificant, but keeps `calc()`/`min()`/`max()`/`clamp()` spaces,
  custom-property value spacing and the `@layer` comma list.
- **The theme surface** is `WebUITheme` (a base `ThemePalette` + optional
  `dark` palette + `defaultMode: ThemeMode` + `rules: [CSSRule]` +
  `aliases: [TokenAlias]`), `ThemeMode` (`.automatic` | `.light` | `.dark`),
  `ThemePalette` / `ThemeScope` (`.root` | `.attribute(id:)`),
  `WebUIThemeProvider` + `@Theme`, `TokenOverrides`, and the generated
  `DesignToken` enum (176 cases; `DesignToken.tokenCount`). `WebUIDocument`
  takes `theme: WebUITheme = .standard` and a catalog `scheme:` string
  (`data-scheme` on `<html>`), and forwards `theme.defaultMode` to
  `HTMLDocument(themeMode: DocumentThemeMode?)`: `.light` / `.dark` render
  `data-theme="light|dark"` on `<html>`, while `.automatic` emits nothing
  unless a catalog scheme is pinned (then `data-theme="system"`). `ThemeSheet`
  is the content-addressed catalog sheet a document links
  (`themeStylesheetURL:`, served through `WebUIServerConfig.themeSheet`).
  `Documentation/DESIGN_SYSTEM.md` is the authority for the token table and
  component inventory.

### The typed theme stack (2.0)

`WebUITheme`/`@Theme` is the *typed* restatement of the vocabulary — a token
override there is compiler-checked against the generated `DesignToken` enum:

- **`DesignTheme`** — a complete five-axis theme (`palette`, `spacing`,
  `radii`, `typography`, `motion`), every axis **mandatory** (a conformer that
  omits one does not compile); `DefaultDesignTheme` changes nothing,
  `DerivedTheme<Base>` + `.overriding([.colorPrimary500: "#6c8cff"])` moves a
  few tokens on top of a base theme.
- **`@Theme`** — the conformance macro: flat token members synthesize a full
  five-axis conformance (`static let colorPrimarySolid = "#6c8cff"`), and
  `@Theme(base: SomeTheme.self)` layers them on another provider — the shape a
  many-scheme app wants. a mistyped token name is a compile error.
- **`StyleSheet`** — host css with framework guarantees: `StyleSheet(name:layer:) { … }`
  (a `@CSSRuleBuilder` closure of `CSSRule`s) emits a placement-independent
  layered artifact (`CascadeLayer.host` beats the
  framework by cascade origin — equal *or* lower specificity, zero
  `!important`; `cascade-probe` proves it on computed style). wire it with
  `WebUIDocument.styleSheets` / `stylesheetURL` (a cacheable `<link>`).
- **`StyleDecl` / `CSSWritable`** — a declaration is a typed case, not a string
  pair: `.padding(4)`, `.gap(2)`, `.color(.primary)`, `.display(.flex)` (the
  factories forward the `.paddingSpace`/`.gapSpace`/`.colorToken`/`.displayValue`
  cases). the hardening round-2 vocabulary covers the old raw escape hatches:
  `.color(.hex("#a5b4fc"))` / `.rgba(r:g:b:a:)` /
  `.mix(space:color:percent:with:)`, `.gridColumns(.adaptive(minimum: 260))`,
  `.border(_:_:_:)` / `.shadow(x:y:blur:spread:color:inset:)` /
  `.filter(...)` / `.transition([...])`, the text-flow doors (`.wordBreak`,
  `.overflowWrap`, `.textOverflow`, `.lineHeight`, `.letterSpacing`, …), the
  geometry doors (`.aspectRatio`, `.objectFit`, `.overflowX`/`.overflowY`,
  `.placeItems`, `.resize`, `.borderCollapse`), and `.monospacedDigit()` on a
  view. every css value implements `CSSWritable` — it appends its own utf8
  bytes through `writeCSS(into:)` — so a rule renders with no `String` and no
  intermediate allocation on the emit path. `CSSRule` takes `[StyleDecl]` (an
  untyped escape is `StyleDecl.rawIfValid(.margin, "0")`, which returns `nil`
  for an unsafe property name or value; `StyleDecl.raw` preconditions instead).
- **`@StyleScope`** — a plain enum marked `@StyleScope` becomes the **closed**
  catalog of every `Style` a page, component or island can render across all its
  branches: the macro emits `static allStyles` plus a `writeStyles(into:)` byte
  door, and pre-folds the sheet at compile time when every member is a closed
  `Style` literal (otherwise it falls back to the same compiler at run time —
  same bytes). closed is the point: a branch the server did not take still ships
  its rule in the first response, which is what a hydrated island addresses.
- **`TokenOverrides`** — the axis value type (a `[DesignToken: String]` in
  dictionary-literal form), shared by spacing/radii/typography/motion.

### The `*__body` padding convention (key gotcha)

Container components carry their interior padding on a `__body` **child**, not
on the container:

```css
.card { padding: 0; … }                    /* the container has no padding */
.card__body { padding: var(--space-4); }   /* the interior pads */
```

`.card__body` and `.panel__body` are the same shape (the padding value is per
component: `.card__body` is `--space-4`, `.panel__body` is `--space-2`).
`.modal__body` pads inline only (`0 var(--space-5)`), while `.alert` and
`.list__item` pad the container/row rather than a `__body` child.
If a container renders its content **flush against a rounded/edged box**, the
fix is to wrap the children in the `__body` element — **not** to pad the
container. The padding is a CSS token **default**, overridable via the normal
cascade (a page-scoped style, a modifier, or a more-specific rule). Verify it's
a real default (not baked inline) by injecting a competing rule and reading
`getComputedStyle(...).padding`: `default 16px → .card__body { padding: var(--space-1) } → 4px`.

## Interactivity (Swift handlers, server round-trips)

The live layer: the engine opens `/ws` and forwards DOM events as
`{"type":"event","component":"i-…","event":"click","data":{…}}` (the component
id is the minted `i-<8 base36>` token `data-component-id` spells, plus the
render `token` when the page carries one); the server's `EventRouter` dispatches to the
**Swift** `OutcomeHandler` registered for that component and applies the
returned `HandlerOutcome` — fragment updates replace target elements, `.refresh`
re-renders the dispatch session's page and ships the diff.

- **Wire a handler with a modifier, not a registration call.** During a render
  pass the modifier settles one `ControlBinding` on the element: an explicit
  `id:` (or the view's own `id=`, a typed `target: some DOMTarget`,
  `token: IDToken`, or `elementID: ElementID`) ships the routing pair
  (`data-component-id` / `data-event`) on every render and registers the handler
  in the session router; an unnamed binding mints a component id through the
  render pass. Serving through `WebUIServer` / `WebApp` establishes the
  `RenderContext` for you; only a hand-rolled host wraps its render in
  `RenderContext.$current.withValue(RenderContext(router: router)) { … }`.
- **The doors:** `.on(_:id:outcome:)` (and the `target:` / `token:` /
  `elementID:` twins) attaches any `HTMLEvent` — a `[HTMLEvent]` list adds
  `data-events`; `.onClick(id:outcome:)` / `.onClick(id:perform:)` (a zero-arg
  `RefreshAction`); `.onChange` / `.onInput` / `.onSubmit` (their `perform:`
  forms receive `String` / `FormValues` and return `.refresh`);
  `.onAction(_:id:on:outcome:)` for typed `DecodableAction` dispatch;
  `.control(id:on:perform:)` (and its typed-identity twins) for an explicit
  binding; `Element(_:control:)` for a binding built by hand. Every handler is
  an `OutcomeHandler = @Sendable (EventData) async throws -> HandlerOutcome`.
- **Round-2 component doors (14.0 hardening).** `WebUITable` takes `label:`
  (`aria-label` on the `<table>`), its sortable header spans and checkbox spans
  carry `data-key-activate` (Enter/Space takes the click path), and its
  select-all `aria-checked` is the **intersection** of `selectedRows` with
  `rowIds` (`true` / `false` / `mixed`; an empty `rowIds` reads `false`).
  `LabeledField` wraps the label + control in the sheet's `<div class="field">`
  column (`stacked: Bool = true`; `stacked: false` keeps the flat siblings) and
  `LabeledField(_:field:)` takes a typed form field; `Input(field:)` and
  `Select(field:options:selected:)` pair with the field's minted id and wire
  name; `Select` takes `noRestore: Bool = false` (or `.noRestore()`) to emit
  `data-no-restore`, the form-restore opt-out. `WebUIDropZone(id:)` now always
  reaches the zone root (id honored, `onComplete:` routes `upload-complete`
  under it); `Route.dropZone(_:into:policy:)` streams an upload under an
  `UploadPolicy` (origin, path rule, content types — typed `allowedMIMETypes:` or
  raw `allowedContentTypes:` — `maxBytes`) and answers an
  `UploadReceipt` JSON. `WebUILightbox(..., modal: true)` renders a native
  `<dialog>` (`.lightbox--modal` + `data-dialog`: the core driver calls
  `showModal()`, closes on a backdrop click and dispatches the declared close
  event; the name resolves `label` → `caption` → localized image-viewer string;
  with no `onNavigate` the close control is a zero-js `<form method="dialog">`).
  `WebUIComposer(..., submitOnEnter: .plain | .meta | .legacy)` adds
  enter-sends; `WebUIToast(..., expiresAfter: .seconds(4))` expires client-side
  and `WebUIToastStack(placement:)` pins a corner (`.topTrailing` default);
  `WebUISplitView(presentation: .workspace)` is the borderless fill layout that
  stacks below 48rem; `WebUIKanban` is an auto-fit grid with ids and
  `.onReorder { _, order in … }` (a `ReorderHandler` receiving
  `WebUIKanban.Order { columns, cards }`); `WebUIGantt.Bar(start:span:)` is
  **percent of the track (`0...100`)** — not arbitrary units;
  `Button("Save").buttonStyle(active ? .primary : .secondary)` now infers via
  `ButtonStyleToken` (`.when(_:else:)` spells the conditional);
  `Binding.mutate { $0.count += 1 }` mutates in place.
- **Post-remediation typed doors (round 2 / r3).** `HTMLEvent.keymap` is the
  engine's keymap frame, declared with `Keymap([KeyBinding(...)])` —
  `KeyBinding(KeyChord(key:mods:), action:, component:, ignoresEditable:)`,
  `KeyChord(key:mods:)`/`(code:mods:)`, `Mod.primary` — in `RuntimeConfig.keymap`.
  `MediaQuery` (`maxWidth`/`minWidth`/`.prefersColorSchemeDark`/
  `.prefersReducedMotion`/`and`) with `StyleRuleBranch.media(_ query: MediaQuery)`;
  `LiteralDOMTarget("notes")!` for a readable `id="notes"` region;
  `Select(ariaLabel:)` emits `aria-label` on the `<select>`;
  `LabeledField(_:labelClass:class:stacked:content:)` (and the `field:` door) names
  the wrapper's own class list with `class:` — it lands after the literal `.field`
  (`class="field row"`), and a flat pair (`stacked: false`) has no `.field`
  wrapper so `class:` wraps the siblings in a bare `div` carrying only that class;
  the lean `WebUIDocument(title:runtimeConfig:includeRuntime:body: ViewNode)`;
  `WebUIServerConfig.renderFailure { … }` used as `onRenderFailure:`;
  `WebUIServer.broadcast(patches:)` beside `broadcast(_:)`;
  `UploadPolicy.allows(contentType:)` / `allows(_: MIMEType)`;
  `UploadedFile.sha256`; `PasswordLoginCeremony.logoutToken(secret:lifetime:)`;
  the declared-sheet memo's LRU cap of 64 entries (an evicted tag answers `nil`
  from `sheet(tag:)`, so a stale link falls back to the full sheet); and for
  islands `EmbeddedStyleDecl.padding(_:)` +
  `ElementAttribute.inlineStyle(_:_:)` / `inlineStyle(_:)` (the embedded-visible
  typed inline-style door, routing through `.custom(name: "style", value:)`).
- **What a handler can answer** (`HandlerOutcome`): `.fragments([FragmentUpdate])`,
  `.refresh`, `.redirect(to:replace:)` (static `.redirect(to:)`),
  `.navigate(to:replace:)` (static `.navigate(to:)`: in-place navigation that
  updates history and keeps the socket and the session's registrations),
  `.state(path:value:)`, `.reload`, `.unchanged` (handled and silent — nothing
  ships, and a wrapper's post-action such as the composer's clear-on-submit is
  suppressed, so the draft stays), `.response(HTTPResponse)`, and
  `.fail(code:message:fallback:)` (static `.fail(code:message:)`). a thrown
  error is caught by the router and becomes `.fail`, shaped by
  `WebUIServerConfig.handlerFailurePolicy`.
- **Read typed payload fields off `EventData`:** `event.value`,
  `event.targetID` (`targetId`), `event.targetClass`, `event.key`, `event.code`,
  `event.modifiers` (`Mod`), `event.checked`, `event.isRepeat`,
  `event.isComposing`, `event.formValues`; the generic doors
  `event.string("…")` / `event.number("…")` / `event.int("…")` remain for a
  field the framework does not name.
- **`.refresh` requires moved state.** the server re-renders the dispatch
  session's remembered page with `RenderIntent.refresh`, diffs it against the
  session's baseline, and fans the update out to every socket the session holds
  (two tabs agree; another session receives nothing). a handler that returns
  `.refresh` without changing what the page reads ships an empty diff.
- **`FragmentUpdate(id: "…", html: "…")`** replaces the element whose `id`
  matches, so a re-rendered region must re-carry its routing anchor.
  `ElementRef` (`me` in a typed component handler) offers `me.replace(with:)`
  and `me.remove()` for the element it references.
- **Stable-id discipline:** an explicit id ships its routing pair on every
  render (the page-build registration persists in the router); an unnamed
  binding mints through the render pass, so it must render through a pass every
  time. Typed component handlers (`WebUITable.onSort` / `.onSelectAll` /
  `.onSelect` / `.onToggleExpand`, `WebUIPagination.onPageChange` /
  `.onRowsPerPageChange`, `WebUISheetTable.onSelect`, `WebUIJsonTree.onToggle`,
  `.onDismiss`, and the extras' `onSelect` / `onChange` / `onTap` / `onToggle` /
  `onNavigate` / `onSave` / `onRemove` / `onComplete`) self-wire their controls
  under stable ids and hand you an `ElementRef` plus a typed payload.
- For a list/segmented/sidebar, put **one** handler on the container and
  dispatch on `event.targetID`; give each row a DOM `id`, and the sheet sets
  `pointer-events: none` on row children so the click resolves to the row.
- **Render token binding** (on by default): `WebUIServerConfig.requireRenderToken`
  defaults to `true`; mint a per-render token in `RuntimeConfig.renderToken`
  (a `WebApp` page receives it as `runtime` and must fold it into its document)
  and the server answers a tokenless/unknown-token `event` with a `token`
  error frame and closes the socket.

### The event deck

`HTMLEvent` is one vocabulary (plus `.custom(String)` for a name it does not
model): base (`click`, `submit`, `input`, `change`), mouse (`mouseover` /
`mouseout` / `mousedown` / `mouseup`), keyboard (`keydown` / `keyup` /
`keypress`), `.keymap` (the engine's keymap frame: a `keydown` matched against the
session's `Keymap` and dispatched under the binding's component — not a DOM
event; `HTMLEvent(rawValue:)` is total, an unknown name decodes as `.custom`),
focus (`focus` / `blur` / `focusin` / `focusout`), pointer
(`pointerdown` / `pointermove` / `pointerup` / `pointercancel` / `pointerenter`
/ `pointerleave`), touch (`touchstart` / `touchmove` / `touchend`), drag & drop
(`dragstart` / `drag` / `dragend` / `dragenter` / `dragover` / `dragleave` /
`drop`), clipboard (`copy` / `cut` / `paste`), wheel/scroll (`wheel` /
`scroll`), misc (`dblclick` / `contextmenu` / `animationend` /
`transitionend`), and media (`play` / `pause` / `ended` / `timeupdate` /
`loadedmetadata` / `error`). there is no per-event typed modifier: every event
(including `.custom("…")`) attaches through `.on(_:id:outcome:)` or one of its
typed-identity doors — for example `.on(.pointerdown, id: "pad") { event in … }`.

- **Typed payloads:** read the deck payload through an accessor on `EventData`
  instead of `event.string("x")` magic keys: `event.pointer()` →
  `PointerPayload` (`x`, `y`, `button`, `buttons`), `event.touch()` →
  `TouchPayload` (`x`, `y`, `identifier`, `touches`), `event.keyboard()` →
  `KeyPayload` (`key`, `code`, `modifiers`, `isRepeat`, `isComposing`),
  `event.drag()` → `DragPayload` (`data`, `files` of `DroppedFile`),
  `event.paste()` → `PastePayload` (`text`, `html`, `data`), `event.wheel()` →
  `WheelPayload` (`deltaX`, `deltaY`), `event.scroll()` → `ScrollPayload`
  (`scrollTop`, `scrollLeft`), `event.animation()` → `AnimationPayload`
  (`animationName`), `event.transition()` → `TransitionPayload` (`propertyName`,
  `elapsedTime`), `event.media()` → `MediaPayload` (`currentTime`, `duration`,
  `readyState`, `code`).
- **focus/blur bubble in:** the engine delivers `focusin`/`focusout` as
  `.focus`/`.blur` too, so `.on(.focus, …)` works when the actual event fires
  on a descendant.
- **`targetId` (`event.targetID`) resolves to the nearest id-bearing element
  *inside* the component boundary** — a click usually lands on a label or icon
  child, and clicking the component's own root reports `nil`.

### Form state restore and `Select.noRestore` (14.0)

the engine's clean morph (`designer/assets/webui-kernel.js`) keeps a form control's
live value across a patch that replaces the element. a control is matched by
its control key — the element `id`, else `form scope + name`, else
`data-webui-key`, else a keyed ancestor + `name` — so an unnamed control with
no key cannot be matched (a debug line names it: `clean morph: control without
a stable controlKey`). the decision table: a focused control keeps its live
value (the server value is remembered and adopted on blur when the reader has
not touched it since — IME composition is respected), an untouched control
adopts the server value, and a dirty unfocused control keeps its live value
unless the server value itself changed. `<input type="file">` is never
restored.

two doors opt out or stabilize:

- `.noRestore()` (or `Select(..., noRestore: true)` / the `.noRestore(_:)` view
  modifier on any element) emits `data-no-restore`, which the morph skips
  wholesale. it is an **opt-out, not a requirement:** under the decision table
  above an unfocused control already adopts a changed server value and a focused
  control keeps its typing, so a server-owned field needs no marker. use it only
  for a field the server must not touch (a value the page wants left out of the
  morph's restore pass entirely). `<input type="file">` is already skipped and
  never needs it. `Toggle` defaults to `noRestore: true`; `WebUIInlineEdit`
  gives its editing input a stable derived `name` (and id) so it restores by key
  instead of by position.
- `Select(field:options:selected:)` and `Input(field:)` pair a control with a
  typed `FormField`'s minted `id` and wire `name`, so a
  `LabeledField(_:field:)` wraps it without a dangling `for=` and the control
  key is stable (the readable `name` is what the browser posts).
- `Select(…, ariaLabel:)` (the string, `field:` and target doors all take it)
  emits `aria-label="…"` on the `<select>`; `LabeledField(…, class:)` names the
  wrapper's own class list — after the literal `.field` (`class="field row"`),
  or around the siblings in a bare `div` when `stacked: false`.

```swift,body
let material = FormField<String>("material")
let region = FormField<String>("region")
let form = VStack(spacing: 3) {
    LabeledField("Material", field: material) {
        Select(field: material, options: [
            SelectOption(value: "steel", label: "Steel"),
            SelectOption(value: "oak", label: "Oak"),
        ], selected: "steel")
    }
    LabeledField("Region", field: region) {
        Select(field: region, options: [
            SelectOption(value: "eu", label: "EU"),
            SelectOption(value: "us", label: "US"),
        ], selected: "eu")
    }
}
```

## Filling the space

- **`VStack` stretches its children by default.** `VStack`'s `alignment`
  defaults to `.stretch` (`HorizontalAlignment.stretch`), so a grid, chart
  container, panel or page content placed in a plain `VStack` fills the column.
  An explicit `VStack(alignment: .leading)` emits `.vstack.align-flex-start`
  and **shrink-wraps** its children — there, add `align-self: stretch`
  (`.stretch()`) to panels/lists/grids/page content so they fill the width, and
  `.fill()` panel bodies so content uses the full height. `HStack(wraps: true)`
  adds `flex-wrap` to a row.
- **`.fill()` vs `.stretch()`**: `fill()` = `flex: 1 1 0%` + `align-self:
  stretch` + zero min-size floors (grows on the main axis and stretches across
  the cross axis); `stretch()` = `align-self: stretch` + zero min-size floors
  without growing (the fixed-size counterpart — a 220px sidebar that still spans
  the row's full height, a header bar that spans the width). Use `stretch()` on
  fixed-width sidebars/rails, `fill()` on the region that should consume the
  rest. See `references/css-layout-shrink-stretch.md`.

## Charts (`WebUIChart`)

`WebUIChart` is a separate product — add it beside `WebUI` in your dependencies.
It renders inline SVG inside a `<figure class="chart">`, styled entirely by the
design-system tokens, with no client charting library. A chart is a **value**:
marks are `ChartMark` static factories (no result builder, no `*Mark` view types),
grouped into a `ChartSpec`.

```swift,illustrative="abridged chart excerpt — data model not shown"
import WebUIChart

Chart(sales) { d in
    .bar(x: .value("Month", d.month), y: .value("Sales", d.amount))
        .foregroundStyle(by: d.product)     // series → palette slot + legend
}
.chartTitle("Quarterly sales")
.chartHeight(150)                            // a 300-unit plot: fits a phone card
.chartID("sales")
```

- **nine mark factories:** `.bar` (vertical, floating, horizontal-floating),
  `.line`, `.area` (baseline, stacked, ranged), `.point`, `.rect` (heatmap cell),
  `.rule` (reference line or bounded segment), `.sector` (pie/donut), `.radar`,
  `.radial` (gauge). Geometry options are **factory arguments** —
  `stacking: .normalized`, `interpolation: .monotone`, `symbol: .circle`,
  `cornerRadius:`, `gradient: .fade(.c3)` — while `.foregroundStyle`, `.opacity`,
  `.annotation`, `.tooltip` chain onto any mark.
- **typed colors:** `.foregroundStyle(.c2)` or `.foregroundStyle(.token(.danger))`
  — a `ChartColor` palette slot or semantic token, never a raw CSS string.
- **typed data:** `.value("Month", 42)` / `.value("Month", "Q1")` /
  `.epoch("Day", unixSeconds)` (`UInt64` Unix seconds, with
  `.chartXScale(.timestamp)`); `.chartYScale(.logarithmic)` is available.
- **declare the width you designed for.** A chart lays out for
  `height × aspectRatio` (default `320 × 2 = 640`) and renders at that width: it
  does not scale up, may compress to 92%, and **pans** below that, so labels
  never paint under 11px at any container width. Choose the design width from the
  placement — `chartHeight(150)` = a 300-unit plot that fits a phone card, while
  the 640-unit default inside a 228px card showed only 39% of the plot.
- **a chart contributes no intrinsic width** (its plot owns its inline size), so
  a container that sizes to its content — a `VStack(alignment: .leading)`, a content-sized
  grid track — collapses to the width of its own text. Give chart containers a
  declared width or an explicit grid track: the same trap as *Filling the space*,
  with a bigger blast radius.
- **island-by-default (16.0.0):** a plain `Chart` mounts the shipped
  `chart` capability island (`WebUIChartIsland.wasm`, vended through
  `FrameworkIslands` — nothing to build or serve yourself): the plot re-lays at
  every measured container width and mark clicks select **client-locally with no
  websocket frame**. selection is on by default — every mark family
  (vertical/horizontal bars, points, heatmap cells, sectors, radar vertices,
  radial rings) toggles its category, the selected mark gains
  `chart__mark--selected` and the axis-aware `chart__selection` band paints.
  `.chartInteractive(false)` keeps the resizable island with selection off;
  `.chartStatic()` opts out entirely and renders only the server-side SVG figure
  (use when no client runtime ships, e.g. `includeRuntime: false`);
  `.chartMarkHook(_:)` names marks as `data-testid="<hook>-<label>"` for a gate
  (the hook travels in the WUI1 v2 frame).
- **0-inline host styles keep the island:** if you link your own stylesheet and
  want no harvested inline `<style>` block, use
  `WebUIDocument(...).themeStylesheet("/__assets/theme.css", includesAppStyles: true)`
  (or `.inlineHarvestedStyles(false)`). the island manifest, capability grant,
  `.islands` client shard and `'wasm-unsafe-eval'` CSP still fold; do not pass an
  empty `DocumentManifest()` to a hosted body that mounts islands.
- **chart island artifact:** the `FrameworkIslands` vended artifact is served
  automatically by `WebUIServerConfig` (`includeFrameworkIslands: true` by
  default) at `/__assets/webui-chart.<sha8>.wasm`, and `WebUIDocument` folds that
  content-addressed url into `webui-config.islandURLs` for you.
- deep guide (all marks, scales, axes, selection, gradients, islands, the full
  width contract): `Documentation/CHARTS.md` in the package checkout; the
  chart-island cut is in `Documentation/MIGRATION_NEXT.md` §16.0.

## Serve your page (`WebApp` + `@WebSceneBuilder`)

`WebApp` (in `WebUIServer`) is a whole server as one value: the route table,
the client config every page carries, and one `ServiceGroup` that runs it.

```swift
import WebUI
import WebUIDesignSystem
import WebUIServer

struct HomePath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct PostPath: StaticRoutePath { static let pattern: PathPattern = "/post" }

struct HomePage: WebPage {
    static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
        WebUIDocument(
            title: "Home",
            body: {
                VStack(spacing: 4) {
                    Heading("Hi", level: .h2)
                    Button("Go").onClick(id: "go") { _ in .refresh }
                }
                .padding(6)
            },
            runtimeConfig: runtime          // the render token + island grants
        )
    }
}

struct SkillApp: WebApp {
    var configuration: WebUIServerConfig { WebUIServerConfig(port: 9090) }

    @WebSceneBuilder var body: [WebSceneItem] {
        WebSceneItem.page(HomePath.self, HomePage.self)
        WebSceneItem.post(PostPath.self) { _ in HTTPResponse() }
    }
}
```

- **a `WebPage` renders one document per request.** `document(for:runtime:)`
  receives the render `RuntimeConfig` (the render token, build stamp and island
  capabilities the app grants) and must fold it into the document — pass
  `runtimeConfig: runtime` to `WebUIDocument`/`HTMLDocument` (or merge its
  fields, never drop it): a page without the render token is a page whose
  socket cannot route.
- **`@WebSceneBuilder` builds the `[WebSceneItem]` route table:** `.page(path,
  WebPage.self)`, `.stateful(path, SceneStatefulPage.self, store: SceneStore?,
  document: SceneDocument)`, `.viewStateful(…, document: ViewSceneDocument)`
  (the document receives the rendered `ViewNode`), `.island(path, Island.self,
  page: WebPage.self)`, `.post(path) { request in … }`, `.upload(path) { head,
  body in … }` (streamed), `.sse(path) { request in … }` (server-sent-event
  stream), `.responder(method, path, Responder)` (any method/headers — the host door),
  `.routes([Route])`, `.durable` (mount the WAL room services + default room
  transport). a path is a typed `RoutePath`/`StaticRoutePath` value
  (`static let pattern: PathPattern`), the same value a `Link(_:to:)` href
  derives from.
- **`WebApp.run()` is the launch door** (the protocol's default `static func
  main()` calls it): it builds the plan (router, one `EventRouter`, build stamp,
  per-render token, island capabilities), mounts the room services only when a
  `.durable` scene is declared, calls `configure(server:)`, then runs one
  `ServiceGroup` over `roomServices` + `extraServices` + `WebUIServerService`
  (the listener is declared last), with `gracefulShutdownSignals: [.sigterm,
  .sigint]` and `maximumGracefulShutdownDuration` (default 5 s; an escalation
  bound, not a hard kill). cleanup lives at the end of the group's `run()` —
  there is no `shutdown()` to call.
- **manual `ServiceGroup` starter** — a host that builds `WebUIServer` itself
  composes the same service into its own group. `WebUIServer` is itself a
  `Service` (15.0.0), so it can go straight into the list; `WebUIServerService`
  stays as the named wrapper with the framework logger:

  ```swift
  let server = WebUIServer(
      router: router,
      eventRouter: events,
      config: WebUIServerConfig(port: 9090)
  )
  let group = ServiceGroup(
      configuration: ServiceGroupConfiguration(
          services: [WebUIServerService(server: server)],   // or `server` directly
          gracefulShutdownSignals: [.sigterm, .sigint]
      )
  )
  try await group.run()
  ```

- **serving details:** `WebUIServer` serves the framework's asset routes (the
  sheet at `DesignSystemAssets.stylesheetURL`, the kernel
  `WebUIAssets.kernel` at `/ui/webui-kernel.js` with the `/ui/webui-engine.js`
  alias, the modular client shards from `ClientAssets`, the theme
  sheet, island artifacts), upgrades `/ws`, answers ping with pong, and binds
  each frame to its render token (`requireRenderToken` defaults to `true`).
  `WebUIDocument` already links the sheet and emits the kernel script +
  `webui-config` meta, so commonly only the document + `/ws` are needed.
  prewarm `DesignSystemAssets.prewarm()` (and `ClientAssets.prewarm()`) before
  the first request; custom assets go in `WebUIServerConfig.assets:
  [WebUIAsset]`.
- **`includeRuntime: true` requires a working `/ws`.** the engine opens a `/ws`
  socket at load. the framework server upgrades it and answers `.ping` frames
  with `.pong` (and echoes the close frame) for you; a hand-rolled server must
  do the same, or every load logs a failed-handshake console error. (A purely
  static/offline reference page can use `includeRuntime: false`.)
- **Reuse the page composition across executables:** executable targets aren't
  importable by other targets, so if a page is shared between a generator and a
  server, move it into a **library target** (make the struct `public`). model
  your server on `WebApp` — `Sources/WebUISmokeTest/main.swift` is a complete
  app — rather than hand-wiring NIO. For an authenticated multi-session host
  (`WebUIAuth` + `WebUIHost`), `AuthenticatedHostService` composes the server,
  resolver, per-session state layer and idle-session reaper as one `Service`
  in a `ServiceGroup` — the primary init takes the ports plus `extraRoutes:`,
  `unauthenticated:`, `forbidden:` and `notFound:` and installs the four
  security seams itself (see *The 14.1.0 doors* below).
- Render the page per request to reflect current Swift source (each render
  mints a fresh CSP nonce). see `references/live-server-and-showcase.md`.

### Authenticated host, seeded pages & realtime (14.0 hardening)

- **`PasswordLoginCeremony`** (`WebUIHost`) owns the three auth routes:
  `routes(login:)` returns `GET login` (60/min mint throttle → reserve a
  single-use token under a per-render key → render), `POST login` (validate
  CSRF → consume before the KDF → 20/min per-account throttle → dummy verify on
  an unknown user at the strongest account parameters → verify → mint session →
  `303` + httpOnly cookie; a failure re-renders with a fresh reserved token;
  `429` + `Retry-After`) and `POST logout` (validate CSRF → `host.signOut`).
  `logoutToken()` mints a page's sign-out token; `logoutPath:` defaults
  `/logout`; `csrfSecret` is `private` (pass it in, do not read it back).
- **`PasskeyAutofill`** (`WebUIAuth`) is the conditional-UI passkey input: one
  `<div class="passkey-autofill">` root around the inert options block, the
  `autocomplete="username webauthn"` control and the runtime script. the bare
  door is `PasskeyAutofill(ceremony:endpoint:placeholder:csrfToken:class:testHook:)`
  and now always names its input (`aria-label` defaults to `placeholder`); the
  labelled doors take `label:` (the input's post name): `csrf: PasskeyCSRF?`
  (`init(ceremony:endpoint:placeholder:label:csrf:class:testHook:)`) or the
  raw-string twin `csrfToken: String?` (required, non-defaulted). the ceremony
  type parameter is `PasskeyCeremonyKind`; the flow is `Documentation/PASSKEYS.md`.
- **seeded pages + the principal.** `StatefulPage.initialState(for: PageSeed)`
  receives `sessionKey`, `identityID` and `roles`; `localization(for:)` returns
  the `WebUILocalization?` the loop installs **before** the body renders; a
  view reads `@Environment(\.principal)` (`PagePrincipal`, anonymous outside a
  pass). the loop wraps every stateful body in
  `Div(id: WebUIServer.pageRegion)` unless the page already renders the region,
  so `.refresh` is a page-region patch. a pre-rendered body that already carries
  the region is collapsed by `WebUIServer.strippingDuplicatePageRegion(in:)`, so
  a delivered page ships exactly one page region.
- **per-session fan-out.** `SessionPages.refreshAll() async -> [(SessionKey, [FragmentUpdate])]`
  re-renders every live loop against its own store/router/baseline;
  `AuthenticatedHostService.refreshAllSessions()` pushes each session's diff
  only to that session's sockets.
- **route doors.** both `Route.page` overloads take
  `headers: [String: String] = [:]` and
  `cookies: @Sendable (HTTPRequest) -> [HTTPCookie] = { _ in [] }`;
  `Route.dropZone(_:into:policy:)` is the upload intake. `FormValues` lives in
  `WebUIWire` (with its typed `FormField` subscript) — `import WebUI` suffices.
- **cadence and idle work.** `PeriodicService(interval: { .milliseconds(250) }) { … }`
  asks the closure for the next interval before every sleep (a non-positive
  answer floors to 1 ms); `StatefulPageSession.patchWhenIdle(in:)` suspends
  until the in-flight render releases and returns its `PagePatch?`;
  `HLC.next(peer:now:)` steps a hybrid-logical-clock stamp against wall-clock
  seconds.

## The 14.1.0 doors — composable host, hosted document, arena controls, sidebar shell

`Documentation/MIGRATION_14_1.md` in the package checkout is the before → after
guide; the short list:

- **composable `AuthenticatedHostService`** (`WebUIHost`). the primary init
  now takes the whole composition:
  `init(resolver:routers:revocation:sessions:stores:loginPath:cookieName:secureCookies:config:shutdownGrace:logger:extraRoutes:unauthenticated:forbidden:notFound:routes:)`.
  `extraRoutes: [Route]` ride beside the page routes (after them) — pass your
  login/logout/passkey routes there instead of assembling a `WebUIServer`
  yourself; `unauthenticated: UnauthenticatedPolicy?` (`.redirect(to:)`,
  `.redirectPreservingNext(to:)`, `.custom(...)`; `nil` = `.redirect(to: loginPath)`);
  `forbidden: ForbiddenPolicy` (`.notFound` or `.respond(...)`); `notFound:`
  mounts a friendly-404 catch-all. the convenience init installs all four
  security seams unconditionally (`authorizer`, `socketObserver`,
  `renderTokenAuthorizer`, `requireSessionAtUpgrade = true`).
- **same-origin `?next=` helpers.** `SameOriginPath.validate(_:)` answers the
  safe same-origin path (or `nil`); `SameOriginPath.loginRedirect(loginPath:path:query:)`
  builds `loginPath?next=<percent-encoded>` and never redirects to itself.
- **render binding is automatic.** `SessionPages.render` binds its render token
  into the router table itself (an unbound render is impossible);
  `StatefulPageSession.updatePage(_:)` swaps a rebuilt page value while keeping
  the session's `Store` and `RenderBaseline`; `CookieSessionResolver.principal(for:)`
  falls back to `HTTPRequest.principal` only when no cookie of its name is
  presented (a stale cookie still fails closed).
- **`WebUIDocument(hosted:title:includeRuntime:)`** (`WebUIHost`) is the
  manifest-safe document for a hosted page: it keeps the harvested manifest,
  the render token and the page's `WebUILocalization`. a pre-rendered body that
  names `w-*` classes with an empty manifest earns a once-per-process warning
  (the `Raw(.trusted(…))` seam) — prefer the typed body or the hosted door.
- **`.control(id:on:perform:)` folds onto the render arena** — no raw-render
  hop, so a `.styled(…)` chain ending in `.control(id:)` keeps its rule
  harvestable. **`StateBinding.mutate<R: Sendable>(_:) -> R`** returns a value
  (the acceptance-flag shape) beside the `Void` overload; `StateBinding.currentRevision`
  reads the live store revision (`Store.binding` wires it). the server's
  `StateMutationTally` warns once per component when a handler mutates state
  and still answers `.unchanged` (`.unchanged` still ships 0 frames).
- **branched `@StyleScope`.** closed `branches:` fold at compile time —
  `.state(<StyleState>)`, `.media(<MediaQuery>)` (or a raw query string),
  `.container(<query>)`, `.scoped(<scope>, declarations:)` — byte-identical to
  the runtime `StyleCompiler`. the partition is per member: a dynamic member
  (a helper call, a `.child`/`.descendant` branch) takes the runtime compiler
  with one compile-time note, and the rest of the scope still folds; a fully
  closed scope emits zero notes.
- **`WebUIAppShell(sidebar:)`** — a defaulted slot; empty renders the 14.0.0
  bytes, non-empty renders `.app-shell--sidebar` on the root with
  `<aside class="app-shell__sidebar" aria-label="Sidebar">` beside `<main>`
  inside `<div class="app-shell__body">` (two-column grid, collapses below
  768px).
- **interactive components.** `WebUISearchField(placeholder:inputID:id:value:ariaLabel:onInput:)`
  (`inputID` names the `<input id>`, `aria-label` defaults to `placeholder`),
  `PasskeyAutofill` labelled doors, `WebUIStatCard(…:id:onTap:)` renders a
  `<button type="button">` when `onTap` is set,
  `WebUICalendar(…:showNavigation:onNavigate:)` with `WebUICalendar.CalendarNav`
  (`.previous`/`.next`/`.today`), `WebUIKanban.Card(…:href:onSelect:)` (`href`
  renders the title as `<a href>`, `onSelect` wires the card click).
- **upload.** `WebUIDropZone` / `UploadZone` take `headers: [String: String] = [:]`
  → `data-upload-headers="<json>"` (sorted keys; forwarded on the single-shot
  XHR and the chunked init/complete calls); the drop zone's hidden input
  defaults to `[.flag(.hidden)]` (no inline `style="display:none"`); an
  over-limit upload answers a JSON `413` when the request carries
  `Accept: application/json` or `X-Upload-Name` (plain text otherwise).

```swift,illustrative="abridged-example — a composable auth host, 14.1.0"
import WebUI
import WebUIHost
import WebUIServer

func makeService(port: Int) -> AuthenticatedHostService {
    let resolver = CookieSessionResolver(store: InMemoryAuthSessionStore())
    let config = WebUIServerConfig(port: port, requireRenderToken: true)
    return AuthenticatedHostService(
        resolver: resolver,
        routers: RouterTable(),
        revocation: SocketRevocationBus(),
        sessions: resolver,
        secureCookies: false,
        config: config,
        extraRoutes: loginRoutes,                      // GET /login, POST /login, POST /logout
        unauthenticated: .redirectPreservingNext(to: "/login")
    ) { pages in
        [pages.page(Dashboard(), at: "/", title: "Member") { doc in
            WebUIDocument(hosted: doc, title: "Member").markup.html
        }]
    }
}
```

## The 14.2.0 doors — touch ergonomics, interactive calendar, host origin guard

- **`WebUICalendar(onSelectDay:)`** — every day button (muted adjacent-month
  cells included) carries its own click routing pair plus `type="button"`,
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
- **design sheet touch rules** — global `touch-action: manipulation` and
  `-webkit-tap-highlight-color: transparent`, `@media (pointer: coarse)` 16 px
  fields / 44 px targets / 22 px checkboxes, `:active` press feedback, and
  touch-sticky `:hover` rules moved inside `@media (hover: hover) and
  (pointer: fine)`; `SheetClass.appShellContentFirst` joins the token vocabulary.
- **kernel iOS recovery** — `visibilitychange` / `pageshow` fast reconnect
  (dead socket redials at once; an open one is pinged with a 4 s pong deadline),
  and `reloadWhenServerReachable` (two refused opens while
  `HEAD /ui/webui-kernel.js` is below 500 reload once, on a 15 s
  `sessionStorage` cooldown).

## Sync & collaboration (offline)

three layers share the word "sync"; keep them apart:

- **`WebUISync`** — a pure-value CRDT leaf (library product `WebUISync`,
  embedded-wasm clean): `LWWMap` (last-writer-wins map with tombstones),
  `FugueSequence` (ordered sequence CRDT), `CycleFreeTree`, `StateVector`,
  `FractionalKey` (orderable keys between neighbours), and the collaborative
  undo manager `EditHistory<Document: UndoableDocument>` (`EditRecord`,
  bounded at 200 steps, grouped by transaction, undo re-derives an inverse at
  a fresh stamp through `UndoableDocument.transform(_:at:)`). it backs the
  `WebUIWorkspaces` document engine (`SheetSession`, `CellAddress`, the docs
  surface); `HLC` itself lives in `WebUIWire`.
- **stamps** — every mergeable op carries a `WebUIWire.HLC`
  (`epochSeconds`, `counter`, `peerID`, 16 bytes): `HLC.next(peer:now:)` mints
  the next local stamp (the epoch never moves backwards; the counter increments
  within a second and resets on a new epoch), `merged(with:)` folds a received
  stamp in so a local edit stays causally after it, and `LWWMap.set(_:for:at:)`
  / `merge(_:)` apply under that total order.
- **the room transport** — `WebUIServerConfig.binaryIngress` hands decoded
  binary frames to a `BinaryFrameIngress`; `RoomIngress` (actor) owns bind,
  ACL, presence, catch-up, the canonical log and fan-out for one named room,
  and `RoomDirectory` (+ `PresenceBeacon`, `RoomAuthorizer`,
  `DocumentPersistence`) is the `Service` that keeps the resident rooms and
  their WAL. the browser side is the engine's lazy link shim
  (`webui-abi-link.js` — leader election, BroadcastChannel relay, IndexedDB
  outbox), the OPFS worker (`webui-worker.js`) and the service-worker shell
  (`webui-shell.js`, precache + zero-request offline reload).

```swift,body
var presence = LWWMap<String, String>()
let first = HLC.zero.next(peer: 1, now: 1_700_000_000)
let second = first.merged(with: HLC.zero.next(peer: 2, now: 1_700_000_001))
_ = presence.set("online", for: "alice", at: first)
_ = presence.set("editing", for: "alice", at: second)
let current = presence.value(for: "alice")
_ = (current, presence.liveCount, StateVector())
```

the architecture and wire format (the 38-byte canva pose op, the link/room
lanes, the offline limits) live in `Documentation/OFFLINE_SYNC.md` in the
package checkout; the island authoring side is `Documentation/ISLANDS.md`.

## Verify (both themes)

Serve the page and check it in a browser before shipping:

- It renders correctly in **both light and dark** (see *Tokens & theming*);
  confirm the background actually flips — dark `rgb(6,9,16)` / light
  `rgb(244,246,248)` — not a white page, and that `WebUIThemeToggle` (or
  `data-theme`) overrides the OS either way.
- **No console errors at load** (a websocket failed-handshake is the classic one).
- **Populate a "used" state** before judging fullness — a live thread/panel
  after a few turns reads taller than an empty one.
- Use a **WCAG contrast** check on text/background pairs rather than eyeballing.
  See `references/contrast-audit.md`.

## House rules (consumer)

- Build the UI in Swift — never raw markup, `class="…"` literals, or inline
  `style=` in your host.
- If no primitive or component expresses an element, use `Element`/`VoidElement`
  with a typed `ElementAttribute` bag (see *The element layer* above) — `.custom`
  is the audited door, not a general escape hatch.
- **Token-only values** — use `Space`/`ColorToken`/CSS vars, never raw px/hex.
- Prefer an existing component; add a Swift component before reaching for markup.

## Reference index (read the deep guide only where relevant)

| Area | Reference |
|---|---|
| Shell / app-frame components + composition recipe | `references/high-level-shell-components.md` |
| Engine-first delivery (document contract, routes, islands) | `references/engine-delivery.md` |
| CSS layout gotchas (shrink-to-content, stretch, center, full-height) | `references/css-layout-shrink-stretch.md` |
| Serve your page live (shared library + server + `/ws`) & the `*__body` convention | `references/live-server-and-showcase.md` |
| Top-bar provider + thinking-effort (RuntimeSettings, `reasoning_effort`, `Select`) | `references/runtime-provider-effort-settings.md` |
| Interactive server-re-rendered regions (table sort/select/expand) | `references/interactive-table-recipe.md` |
| WCAG contrast audit + guardrail tests | `references/contrast-audit.md` |
| Pitfalls & debugging (CSS cascade, Swift escape/arg-order) | `references/pitfalls-and-debugging.md` |
| Sync, rooms & offline collaboration | this file's *Sync & collaboration (offline)* section + `Documentation/OFFLINE_SYNC.md` |
| 14.1.0 before → after (composable host, hosted document, arena controls, sidebar shell) | `Documentation/MIGRATION_14_1.md` |

Everything else — **maintaining the no-webui package itself**: the designer
assets, the icon pipeline, class-namespace/type-scale/design-consistency
audits, showcase regeneration, and the serve/smoke/fullstack-smoke deployment
gates — is not this skill's audience. It belongs to the no-webui repo and lives
in its `README.md`, `AGENTS.md`, and `Documentation/*`; reach for those (or the
`no-webui` skill) when you're working *on* the package.

## Hardening round 2 (14.0): what changed for a consumer

the full old → new inventory is `Documentation/MIGRATION_NEXT.md` §13 in the
package checkout. the short list:

- **breaking:** `WebUIGantt.Bar(start:span:)` is percent of the track
  (`0...100`, out-of-range clamps); `VStack`'s `alignment` defaults to `.stretch`;
  `WebUIToast.milliseconds` is package (never public — use `expiresAfter: Duration?`);
  `WebUIToastStack`'s default `placement` is `.topTrailing` (pass `.inline` to
  keep the in-flow layout); `FormValues` moved to
  `WebUIWire` (`import WebUI`); the theme attribute split (`data-theme` is the
  resolved `light`/`dark`, `data-theme-mode` is the `light`/`dark`/`system`
  preference). `PasswordLoginCeremony` is new in this round (its `csrfSecret`
  is private by design, not a breaking change).
- **additive:** the typed `StyleDecl` vocabulary (colors, adaptive grid —
  `GridTrack`/`GridTemplate.adaptive(minimum:)`, `CSSColor`/`HexColor`,
  text-flow/geometry/borders/effects, `.monospacedDigit()`, the `CSSProperty`
  vocabulary), the lean
  `WebUIDocument` + fluent modifiers + `(rendered:)` + `.clientFeatures`,
  `StatefulPage.initialState(for:)/localization(for:)` + `@Environment(\.principal)`,
  native `<dialog>` `WebUILightbox`, `WebUICommandPalette` Enter,
  `WebUIComposer(submitOnEnter:)`, `WebUIToast(expiresAfter:)`/placement,
  `WebUISplitView(presentation: .workspace)`, `HStack(wraps:)`,
  `WebUIKanban.onReorder`, `WebUIAppShell`, `Route.dropZone`/`UploadPolicy`,
  `LabeledField` `.field` + `Select(field:)`/`Input(field:)` + `Select.noRestore`,
  `WebUIDropZone(id:)` (the id always reaches the zone root),
  `WebUIInlineEdit` (its editing input carries a stable derived `name`/`id`),
  `PasswordLoginCeremony`, `PasskeyAutofill`, `SessionPages.refreshAll`/`refreshAllSessions`,
  `Route.page` headers/cookies, dynamic `PeriodicService`, `patchWhenIdle`,
  `HLC.next(peer:now:)`, `Binding.mutate`, `ButtonStyleToken`,
  `WebUISheetTable` cell regions + `label:`, `WebUITable` `label:` + keyboard
  + intersection `aria-checked`, `A11yAudit.audit(_ view:)`, the typed grid
  `AriaRole`/`Aria.rowindex`/`.colindex` additions.
- **new island / client doors:** `IslandMount(handle, argsJSON:fallback:)` (the
  handle-backed page door), `IslandBundle` (`@IslandBundleBuilder` — one artifact
  registering several members) and the `ClientFeature` protocol
  (`name`/`capabilities`/`channels`/`handle`, `.ops` v1-only) for a local client
  behaviour delivered with a bundle.
- **server behaviour doors (`WebUIServer`):** `TableBehaviour` / `TableSort` /
  `TableFilter` / `FilterPanel` / `BehaviourPatch` replace the deleted
  `table.js`/`filter.js` shards (server-owned sort, filter, panel open state),
  and `FormSubmission` / `InlineEditBehaviour` / `AutogrowContract` /
  `DrawerToggleInvoker` / `DrawerBehaviour` / `SubmitGate` replace `forms.js`
  (clear-on-submit, inline-edit phases, the autogrow rows fallback, the native
  drawer invoker, enter-send gating).
- **kernel hooks now core:** `data-dialog`, `data-dialog-close`,
  `data-key-activate`, `data-toast-expire`, `data-reorder`,
  `data-focus-on-appear`, `data-submit-on-enter` are classified `core` in
  `client-features.txt`; a page using them needs no feature bit.

## Hardening round 2 (Wave D): the css pass, sheet sharding and the kernel freeze

the full inventory and old → new pairs are `Documentation/MIGRATION_NEXT.md`
§15; the short consumer list:

- **`minifyCSS` is a real minifier now.** the shipped sheet's bytes are produced
  by a single-pass whitespace-collapsing scanner: `/* */` comments dropped,
  whitespace runs collapsed, the whitespace the grammar makes insignificant
  removed (around `{ } ; , > + ~`, a declaration's `:` inside a declaration
  block only, `!`) and a block-final `;` stripped. it preserves quoted strings,
  quoted or unquoted `url(…)`, a custom property's value spacing, the
  `calc()`/`min()`/`max()`/`clamp()` spaces, `var(--x)`, attribute selectors,
  `@supports`/`@keyframes` preludes, escapes and the `@layer` comma list (token
  boundaries — a prelude's internal spacing collapses). a page's
  inline `<style>` writer shares the same grammar. if you parsed the served sheet
  expecting one declaration per line or a trailing `;`, don't.
- **one authored dark pass; the `@media` block is tokens only.** the working
  sheet authors its `[data-theme="dark"]` rules once; the build derives the
  `@media (prefers-color-scheme: dark)` block's single
  `:root:not([data-theme="light"])` token rule and ships no component mirrors
  (see *Tokens & theming*).
- **sheet sharding (`StyleSharding`).** `.styleSharding(.automatic)` is the
  zero-ceremony door for a pruned, content-addressed stylesheet link; `.full`
  stays the default and byte-identical. `DesignSystemAssets.Sheet` carries
  `classes` and `fallbackURL` for the server-side shard guard; a steady page pays
  one prune per declared class set (see *Stylesheet sharding* above).
- **the kernel freeze + budget.** the client runtime is `webui-kernel.js`
  (served at `/ui/webui-kernel.js`, with `/ui/webui-engine.js` the compatibility
  alias the boot script uses); every shipped js surface is pinned by a measured
  freeze manifest (15 roles, 9 `/ui/*.js` routes) and by the budget plugin — a
  page never has to size them, and `Documentation/KERNEL.md` is the ceremony
  when you do. `swift package --disable-sandbox plugin gate release` runs the
  7-rung ladder (wasm-island → release build → budget → kernel freeze → probes →
  smoke → fullstack-smoke); the budget takes `--build-root <scratch>` and
  `--strict`.

## The 15.1.0 doors — draft controls, themed sheets, grouped navigation, filters

15.1.0 is additive: every door below defaults to the 15.0.0 bytes when unused.
the short list for a consumer app:

- **draft-bound controls.** `Input(_ field: FormField<V>, value: Binding<V>)`,
  `Input(field: FieldID, value: Binding<String>)`, the same `value:`/`selection:`
  doors on `TextArea` and `Select`, and the matching `outcome:` doors (on
  `Button`, `Input`, `TextArea`, `Select`, `FormField<V>` and `FieldID`) let a
  control write its decoded value back through a `Binding` (answering
  `.refresh`) or hand the change to an `OutcomeHandler` that returns its own
  `HandlerOutcome`. `StateBinding.fieldBinding(_ keyPath:)` projects one state
  field to a `Binding<Subject>?`; `Select.noRestore()` preserves a settled
  control across patch re-renders. `Input` also takes `class:`, `ariaLabel:`
  and `style:`.
- **field batches and typed routes.** `FieldScope("billing-")` with
  `values.clear(scope:)` clears a prefix group; `values[bool: field]` reads
  browser checkbox spellings and writes `"true"`/`"false"`; `values[raw: field]`
  round-trips a `RawRepresentable where RawValue == String`. A
  `RouteValue: RoutePath` type adds `init?(params:)` and `match(path:)` to
  parse a path back into the route value (percent-decodes captures; rejects
  `.`/`..`, decoded `/`, `\` and NUL).
- **theme sheet compression.** `WebUITheme.stylesheet(scope:compression:)` and
  `ThemeSheet(theme:mode:compression:)` take `ThemeSheetCompression`: `.none`
  (default, byte-identical), `.minified`, or `.lightDark` (folds light/dark
  token pairs into `light-dark()` and minifies; comma-bearing pairs fall back
  to the media pass). `ThemeSheet(theme:compression:)` is the value-init twin.
- **style composition.** `Style.merged(with:)` merges another style in place
  per property and appends unseen branches once; `Style.shrinkSafe` drops
  declarations shadowed by a later same-property declaration. `StyleDecl`
  gains `.order`, `.appearance`, `.gridColumn`, `.gridRow`, `.columns` and
  `.colorScheme` with `AppearanceValue`, `ColorSchemeValue` and
  `GridLineValue`.
- **navigation.** `WebUISidebar(sections:activeID:id:style:itemClass:onSelect:)`
  with `WebUISidebarSection(title:items:)` renders grouped sections and marks
  the active row `aria-current="page"`; the flat sidebar takes `itemClass:`.
  `WebUIBottomNav(items:landmark:...)` takes `Landmark.nav` (default) or
  `.group` (`<div role="group">`, active item `aria-current="page"`), and
  `Item` takes a real (sanitized) `href`. `WebUIEmptyState(linkAction:)` renders
  a real `<a class="button button--primary" href="…">`. A `ScrollspyAnchor`
  type (refines `AnchorScope`, adds `anchorLabel`) feeds both
  `WebUIToc(title:anchors:active:)` and `.scrollSection(_:)`, so TOC hrefs and
  section ids cannot drift.
- **components.** `WebUICard` takes `headingLevel:` (a real `<h2>`/`<h3>` for
  the title with `card__title`) and `lead:` (`<p class="card__desc">`);
  `DisclosureGroup` takes `summaryClass:`/`contentClass:` and a fluent
  `.onToggle(_:)`; `TextEditor` takes `name`, `ariaLabel`, `class` and
  `autogrow:` (native `data-autogrow`, with the text's line count as the
  `rows` fallback); `WebUIStatCard` takes `selected:` (`aria-pressed` + accent
  ring), a typed `trend: Trend?` (`.up`/`.down`/`.flat`), and a single
  `target: some DOMTarget` / `ElementID` door, with `WebUIStatStrip` wrapping
  a row of cards. New `FilterFacet` / `FacetFilterBar` render one labelled
  select per facet, derive their active chips (`activeChips`) and a one-tap
  clear; new `WebUISectionList` renders a titled row section with an empty
  sentence when `items` is empty.

## The 15.2.0 doors — dated calendar, ranged gantt, keyboard kanban moves

15.2.0 is additive: every door below defaults to the 15.1.0 bytes when unused,
and the date arithmetic comes from one wire-leaf value, `CalendarDate`
(`Sources/WebUIWire/CalendarDate.swift`) — a Foundation-free proleptic-gregorian
date stored as `daysSinceEpoch` (1970-01-01 = 0), so a wasm island and the
server derive the same day from the same integers. `CalendarDate(year:month:day:)`,
`CalendarDate(isoString: "2026-12-31")` and `CalendarDate(daysSinceEpoch:)` are
all failable (`nil` for a day that does not exist, a year outside 0000...9999,
or an iso string that is not exactly ten ascii scalars `YYYY-MM-DD`); read the
civil parts back with `year`/`month`/`day`, `weekday` (`0` = Sunday),
`isoString`, `days(to:)`, `addingDays(_:)` and `isLeapYear(_:)`/`daysInMonth(_:year:)`.

- **calendar — a real month, not a string.** `WebUICalendar.MonthAnchor`
  (`init?(year:month:)` or `init?(date:)`) names one gregorian month and hands
  you its `firstDay: CalendarDate`, `year`, `month`, `dayCount`, `isoString`
  (`YYYY-MM`), `date(_:)`, `contains(_:)`, `addingMonths(_:)`,
  `previous`/`next`, `dates` and `leadingBlankDays` (the first day's weekday —
  how many blanks to emit before day 1 in a sunday-first grid). Feed it to
  `WebUICalendar(anchor:month:weekdays:days:id:onChange:showNavigation:onNavigate:onSelectDay:)`:
  `month` defaults to the anchor's `YYYY-MM`, and the date-carrying
  `onSelectDay` receives `(Day, Int)` — the day (whose `date: CalendarDate?`
  you set on each `Day`) and its index in `days`. Set `Day.date` and that cell
  renders `data-date="YYYY-MM-DD"`, so a handler reads the date rather than
  counting offsets. The original `(Int, Day)` door and `init(month:…)` are
  unchanged.
- **gantt — a date range instead of hand-computed percents.** `WebUIGantt.Range(start:end:)`
  (a reversed pair normalizes so `start <= end`) maps dates onto the track:
  `percent(of:)` answers an `Int` `0…100` (clamped outside, floored inside),
  with `days`, `dayCount`, `isoString` (`YYYY-MM-DD/YYYY-MM-DD`), `contains(_:)`
  and `clamped(_:)`. Give the view `WebUIGantt(rows:range:today:)` and build
  dated bars with `WebUIGantt.Bar(_ label: String, start: CalendarDate, end: CalendarDate, state: GanttBarState? = nil)`:
  `percents(in:)` resolves the bar to `margin-left`/`width` percents clipped to
  the range (no range → `(0, 0)`), `plannedPace(on:)` says how much of the
  bar's own span should be done by a day, `todayPercent` is today's track
  position and `plannedPace(of:)` the per-bar pace. With both `range` and
  `today` set, the view renders the `.gantt__today` marker row. The percent
  `Bar(_:start:span:state:)` door is unchanged.
- **kanban — keyboard moves beside drag-and-drop.** `WebUIKanban.onMove { intent in … }`
  takes a `MoveHandler` (`@Sendable (WebUIKanban.MoveIntent) async throws -> HandlerOutcome`).
  With one attached, every card renders a built-in Move menu: a collapsed
  native `<details>` disclosure reusing the sheet's `menu` / `menu__panel` /
  `menu__item` / `button` / `button--ghost` classes — one wired
  `<button role="menuitem">` per *other* column (`Move <card> to <column>`),
  44 px targets, no new JS or CSS, nothing on a one-column board — so a
  keyboard or switch user can move a card without dragging. Choosing an entry
  hands the handler a `MoveIntent` with `cardID`, `fromColumnID`, `toColumnID`
  (the rendered ids the board reports in `Order`) and `reason`
  (`MoveIntent.menuReason == "move-menu"` for the built-in menu). Drag-and-drop
  `onReorder` keeps working beside the menu.

```swift,illustrative="abridged-example — a dated board and schedule, 15.2.0"
import WebUI
import WebUIDesignSystem

let month = WebUICalendar.MonthAnchor(year: 2026, month: 12)!
let days = (0..<month.leadingBlankDays).map { WebUICalendar.Day($0, muted: true) }
    + month.dates.map { date in
        WebUICalendar.Day(date.day, selected: date.isoString == "2026-12-31", date: date)
    }

let calendar = WebUICalendar(anchor: month, days: days) { day, _ in
    // day.date is the CalendarDate the cell stands for
    print(day.date?.isoString ?? "blank")
}

let range = WebUIGantt.Range(
    start: CalendarDate(isoString: "2026-12-01")!,
    end: CalendarDate(isoString: "2026-12-31")!
)
let gantt = WebUIGantt(
    rows: [WebUIGantt.Row("Launch", bars: [
        WebUIGantt.Bar("Docs", start: CalendarDate(isoString: "2026-12-05")!,
                       end: CalendarDate(isoString: "2026-12-20")!, state: .active)
    ])],
    range: range,
    today: CalendarDate(isoString: "2026-12-31")!
)

let board = WebUIKanban(columns: [
    WebUIKanban.Column("Todo", id: "todo", cards: [WebUIKanban.Card("Ship 15.2.0", id: "ship")]),
    WebUIKanban.Column("Doing", id: "doing", cards: []),
]).onMove { intent in
    // intent.cardID, intent.fromColumnID, intent.toColumnID, intent.reason
    print("\(intent.cardID): \(intent.fromColumnID) -> \(intent.toColumnID)")
    return .refresh
}
```

## Release 15.0.0 — surface slimming, hardening, decomposition (consumer notes)

15.0.0 is the breaking major of the three-lens program; the full entry is
`CHANGELOG.md` in the package checkout. what a consumer sees:

- **breaking — seven dead public doors removed:** `HTMLDocument.scripts` /
  `WebUIDocument.scripts(_:)`, `devMode` / `.devMode(_:)`, `HMACSHA256`,
  `TypedIslandEntry`, the `WebUIServer.Render` typealias,
  `WebUIServerConfig.maxRoomCacheBytes`, and `WebUIAuth/Cookie.swift`
  (`HTTPCookie` lives in `WebUIWire` — `import WebUI`). every one of them was
  dead or empty, so normal app code is unaffected.
- **breaking — 37 `Behavior *Attribute` twin structs folded onto the `Behavior`
  types**, which now conform to `AttributeRepresentable` directly
  (`extension Behavior where Self: AttributeRepresentable { public func attribute() -> Self { self } }`).
  a behavior is its own attribute now (`ScrollFollow`, `DismissStack`,
  `FocusReturn`, `SubmitOnEnter`, `NoRestore`, …): keep using
  `.behavior(ScrollFollow(mode: .bottom))` and `.attribute(_:)`; only code that
  named a `*Attribute` serializer struct directly (a rare internal pattern)
  renames `XAttribute` → `X`. 8 non-register `AttributeRepresentable` twins
  outside `BehaviorPrimitives.swift` remain.
- **breaking — internal-only seams demoted to `package` / `internal`:** 6
  `WebUIBlocks` types, 11 `WebUIProbe` types, 9 `WebUIBuild` codegen types,
  `BundleRegistry`'s String-keyed overloads, `ChartSpec(title:values:)`,
  `IslandEntry`'s WASI hooks, 9 `WebUIServer` seams (`ArenaDiffer`,
  `MarkupScanProbe`, `PageDiffer`, `PageSubscription`, `AcceptEncoding`,
  `ContentEncoding`, `BuildStampHandshake`, `ShardGuard`, `RouteBuilder`) and
  `WebUIWorkspaces.MarkKey`. a consumer that reached into those names moves
  onto the public door; the `WebUIServer` seams were never part of an app's
  contract. six `WebUIWorkspaces` helpers stayed public because surviving
  signatures name them: `ResolvedComment`, `CommentStatus`, `DocSelectionState`,
  `SheetStats`, `UnaryOperator`, `BinaryOperator`.
- **hardening you get for free:** `WebUIServer` is a `Service` (drop it straight
  into a `ServiceGroup`); formula parser/evaluator recursion cap 128
  (`FormulaSyntax.maxDepth`) and the `LWWMap` tombstone tie-break; Argon2id PHC
  bounds, `PasskeyCredentialStore.insertIfAbsent` (atomic passkey registration),
  single-use logout CSRF; HTML escaping for the `<html lang>` attribute, markdown
  URLs, `attrIf` and `inlineSVG`; `ResolvedChart.droppedMarkCount` on a mixed
  chart family drop; JSONValue serialization depth bound. a mixed chart family
  now reports the marks it could not place via `droppedMarkCount` — check it
  when a chart renders fewer marks than expected.
- **frozen surface:** 12,257 symbols across 13 modules (was 12,542; −285).
  `Documentation/promised-surface.txt` (247 promised top-level types) is the
  semver-promised subset, asserted by `PromisedSurfaceTests`.
- **unchanged:** `WebUIDocument` / `HTMLDocument` lean inits, `WebApp` /
  `@WebSceneBuilder`, the design-system components, `StyleDecl` / `Style` /
  `@StyleScope`, islands / `IslandBundle`, `WebUIAuth` / `WebUIHost` ceremonies.

## The 2.0 contract (what changed)

the full old→new mapping, one table per wave, lives in
`Documentation/MIGRATION_2_0.md` in the package checkout — read it before
migrating a 1.x host. the short version a 2.0 host writes against:

- **`render(into:)` is the sole `View` requirement.** `render() -> String` is
  deleted (no extension default exists); materialize with `.markup.html`.
  `ViewModifier` likewise requires only `decorate(_:into:)`; `apply(to:)` is
  derived from it, so a modifier that implements only `apply(to:)` does not
  satisfy `ViewModifier`.
- **`class:` merges now.** `.class("x")` — a `ClassName`, including its
  variadic/conditional form — and the `class:` parameters keep the content's own
  classes — call order, duplicates folded. the 1.x replace semantics are gone, and there is **no
  replace escape**: a host that must take a framework class off an element
  does it through the cascade (unlayered host css / a `StyleSheet` outranks
  the layered sheet).
- **the retired slot vocabulary.** 15 nested `Size` enums → `ControlSize`
  (`sm`/`md`/`lg`/`xl`); `WebUIAccordion.Variant` → `Appearance` +
  `appearance:`; the seven
  tone components' `Variant` → `tone: Tone`; `WebUICard.Variant` — the fused
  elevation/flag enum — split into `elevation: Elevation?` plus the typed
  flags `interactive:`/`horizontal:`/`hover:`/`compact:`/`disabled:` (and the
  nested `State`/`Status`/`Trend`/`Side`/`Edge`/`Brand` slots → the shared
  top-level vocabulary). every 1.x spelling keeps a deprecated shim through
  the one minor; removal lands in 2.0.0.
  **12.0 then retired `appearance:`/`size:` themselves** for the control
  family: the SwiftUI styles are the only door now (`.buttonStyle(.primary)`,
  `.controlSize(.md)`), and the control types lost the `WebUI` prefix
  (`Button`, `TextField`, `Toggle`, `Select`, `Slider`, `Menu`, `Drawer`,
  `Popover`, `Dialog`, `TabView`, `ProgressView`, …).
- **capability protocols** — conformance is a one-word change and no capability
  adds a `View` requirement: `Identified` (`stableID`), `Recoverable`.
  `ErrorBoundary` is the shipped `Recoverable` conformer.
- **typed aria.** `Aria` (one case per attribute: `.label`, `.expanded(.yes)`,
  `.checked(.mixed)`, `.live(.polite)`, `.sort(.ascending)`, `.rowindex(1)`,
  `.colindex(2)`, …) and `AriaRole` (including the grid family `grid`,
  `gridcell`, `row`, `columnheader`, `rowheader`) replace hand-written
  `aria-*`/`role=` strings; `.role(_:)`/`.aria(_:)`/`.ariaLabel(_:)`/
  `.ariaLive(_:)`/`.focusable()` attach them to any view (`ariaLabel(_:)` is the
  canonical `aria-label` spelling — the same bytes as `.aria(.label(…))`). `A11yAudit.audit(_:)`
  applies the same six rules the browser gate runs — the view door
  `A11yAudit.audit(someView)` renders through the arena walk (no `.markup.html`
  step) and `A11yAudit.audit(node)` takes a materialized `ViewNode`;
  `WebUIPanel`/`WebUICard` emit named `<section>` landmarks from a title and
  `WebUISidebar` is a `<nav>`.
- **`ErrorBoundary`** + `.errorBoundary { … }` answer a *failing handler*
  inside the guarded subtree with a rendered fallback — and the honest
  boundary: a swift **trap** (`precondition`, a force unwrap, an out-of-bounds
  index) cannot be caught in-process, and no boundary here pretends otherwise
  (`Documentation/STABILITY.md` item 8). `ErrorBoundary.init` takes
  `@ViewBuilder content:` and `@ViewBuilder fallback:`; the `.errorBoundary`
  modifier takes one fallback view.
- **typed media primitives** — `Video`, `Audio`, `Picture`, `Source`, `Track`
  (`TrackKind`), `Iframe` (`IframeSandbox`, `.strict` is the **empty** set),
  `Canvas`, `LoadingStrategy`; `sanitizeURL` guards every src-bearing path.
- **localisation** — `WebUIStrings` is the catalog of the framework's own
  strings (72 properties, English default; override any subset), resolved
  through the render context; `WebUIDocument` takes `locale:` (feeds `<html lang>`)
  and typed `direction: Directionality` (`ltr`/`rtl`, wins over the `dir:`
  string when both are set). the Arabic catalog ships as the reference
  override (`WebUIStrings.arabic`).

## Consumer gotchas

- **Content flush against a container edge** → missing `__body` wrapper (pad via
  `__body`, not the container). See the `*__body` section above.
- **`/ws` console error at load** → the runtime is on but your server doesn't
  upgrade `/ws` / answer pings.
- **A chart collapses to the width of its own text** → charts contribute no
  intrinsic width; give the container a declared width or a grid track, and pick
  the design width (`chartHeight`) for the smallest placement (see *Charts*).
- **`class("x")` on a component *merges* with its own classes (2.0)** — the old
  replace semantics are gone, so
  `Button("Go", action: { … }).buttonStyle(.primary).class("mine")` keeps
  `button button--primary` (the style's own tokens) and adds `mine`. there is
  **no** replace-escape modifier. to override a framework class, scope a rule (a
  `StyleSheet`, or `.parent > .vstack { … }`) — unlayered host css outranks
  the framework by cascade origin.
- **String escaping in Swift HTML literals** — a doubled backslash (`\\`) renders
  a literal `\`; write single `\(…)`. Prefer multiline string literals.
- **Nested ternary inside interpolation** breaks the parser — compute the
  fragment into a `let` first.
- **Swift labeled-argument order = declaration order** — calling a component
  init with args out of order fails; read the init first.
- **The `:not()` form-control reset out-specifies component classes** — exclude
  the component class from the reset chain and verify the computed style.
- **Two host servers can share one port** (IPv4 vs IPv6 `localhost`); a browser
  can hit a stale instance. Diagnose with `lsof` + `pgrep`, md5 the served bytes.
- **Interactive components self-wire; display-only extras are presentational.**
  a component with a typed handler takes an `OutcomeHandler?` (or a typed
  component handler such as `TableSortHandler` / `SheetCellSelectHandler`) and
  wires its own controls under stable ids derived from `id:` — pass a stable
  `id` plus the handler (`onSelect`, `onChange`, `onTap`, `onToggle`,
  `onNavigate`, `onDismiss`, `onSave`, `onRemove`, `onComplete`, `onInput`,
  `onSubmit`, `onAttach`); dispatch on `event.targetID` and remember each
  interactive child carries a derived `id` (e.g. `"<id>-item-0"` /
  `"<id>-inc"`). `WebUITable` (`onSort`/`onSelectAll`/`onSelect`/
  `onToggleExpand`), `WebUIPagination` (`onPageChange`/`onRowsPerPageChange`),
  `WebUISheetTable` (`onSelect`) and `WebUIJsonTree` (`onToggle`) hand you an
  `ElementRef` plus a typed payload. the rest are pure display (badges, tags,
  avatars, skeletons, celebrate/countdown, …) or drag/edit widgets whose
  interaction contract is not wired yet (transfer, datasheet, signature,
  kanban *reorder* — a `WebUIKanban.Card` now takes `onSelect:`/`href:` and the
  board keeps `.onReorder`; `WebUIStatCard(onTap:)` and
  `WebUICalendar(onNavigate:)` are wired too) — the rest stay modifier-drivable
  via `.on(_:id:outcome:)`.
- **`Text` emits a bare text node, not an element.** it frames no element at
  all, so a grid/flex container that renders texts directly has no items to
  lay out (shared by the chart-width trap above). wrap text content in
  `Span`/`Div` whenever CSS layout depends on it.
- **The flat `ViewBuilder` cannot infer a single-view generic.** this
  package's `ViewBuilder` turns a block into one `ViewNode` (a group of nodes),
  so a `@ViewBuilder` closure cannot infer a generic `Content: View` from a
  single view expression. any API wanting exactly ONE view takes a plain
  closure (`.errorBoundary { … }`, `Route.page { _ in … }`) — follow that model
  in your own components, and compose a multi-view subtree as one view
  (`VStack { … }`).

## Committing (in your own app)

Conventional lowercase scope, sentence-case subject, dash-led bullets, closing
line with gate/test results (e.g. `test(webui):` / `fix(app):`). When you change
a component's look, verify it reaches the browser in both themes and that the
round-trip updates the DOM node (read the server-patched element, not the input
value).
