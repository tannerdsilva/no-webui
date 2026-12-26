# Engine-first delivery — documents, routes, islands

the default client runtime is the framework-owned **kernel**: one source file,
`designer/assets/webui-kernel.js` (the old partial-directory assembly is gone),
served at
`/ui/webui-kernel.js` (`WebUIAssets.kernel`) with `/ui/webui-engine.js` a
zero-duplication compatibility alias (same cached buffer and etags — the url the
emitted page boot script uses; no consumer-facing JS). the interaction
consequences are client feature modules in `designer/assets/engine/features/` —
seven live files: three active modules (`islands`, `extensions`, `upload`) plus
the four deferred-live shards (`a11y-ext`, `dnd`, `selection`, `split`) —
selected per page from the `ClientFeatures` bit set
(`designer/assets/client-features.txt`, generated into
`WebUIWire/ClientFeatures+Generated.swift`) and served as a content-addressed
shard `/__assets/client.<tag>.js`. the `anchor`, `filter`, `forms` and `table`
rows keep their bits and ship zero bytes (their shards were deleted; the work is
the native anchor rules + frozen fallback and the server behaviour —
`Sources/WebUIServer/TableFilterBehaviour.swift` / `FormsBehaviour.swift`). the
flat `webui-engine*.js` assets are deleted: there is
no `/ui/webui-engine-ext.js` route, and the probes assert it answers 404. the
shipped runtime's sizes, hashes and `/ui/*.js` route table are pinned by the
kernel freeze and the budget — run `swift package plugin budget` (see
`Documentation/KERNEL.md`) for the current served sizes/ceilings.

the retired wasm-only monolith client is gone; the wasm path is a set of
per-page **capability islands** (section *Capability islands* below).

```swift,body
let document = WebUIDocument(title: "engine-first") {
    Text("hello")
}
```

## Document contract (what every default page emits)

- `WebUIDocument` default boot is engine flavor and **links the design sheet**:
  `<link rel="stylesheet" href="<content-addressed>">` — the default
  `stylesheetURL` is `DesignSystemAssets.stylesheetURL`
  (`/__assets/css.<sha256>` of the minified sheet), or a pruned shard
  `/__assets/css.<tag>` when `pageScope:`/`stylesheetURL(for:)`/
  `stylesheetURL(declaring:)` names one, or (`.styleSharding(.automatic)`) the
  rendered body's declared-class shard — see *Stylesheet sharding* below. a
  rebuilt sheet is a new url, so the
  route is served `public, max-age=31536000, immutable` and never needs
  revalidation or invalidation. the legacy `/__assets/css` path (same bytes —
  `DesignSystemAssets.minifiedCss`) is still served with a short cache for old
  pages. `WebUIDocument(stylesheetURL: nil)` inlines like before, and
  `HTMLDocument` stays inline by default (`stylesheetURL` defaults to `nil`
  there).
- a page whose resolved feature set is above `.core` links one client shard
  `<script src="/__assets/client.<tag>.js" data-webui-client></script>` ahead
  of the engine; a `.core`-only page links none. the feature set is resolved
  from the walk's manifest, the caller's declared `ClientFeatures`, and the
  `data-*` tokens the body carries (`ClientAssets.resolved`).
- `<meta name="webui-config" content="{…}">` ahead of the engine script (the
  client shard, when present, is emitted before both; config-meta ordering
  gotcha: the kernel's boot glue reads it during head parse, so the meta must
  precede the script tag), then `<script src="/ui/webui-engine.js">` (the
  kernel's compatibility alias — `/ui/webui-kernel.js` serves the same bytes).
- `RuntimeConfig` rides the `webui-config` meta. keys are camelCase
  (`wsUrl`, `wsReconnect`, `wsMaxReconnectDelayMs`, `wsPingIntervalMs`,
  `wsPongTimeoutMs`, `maxQueueSize`, `debounceInputMs`, `debounceMaxWaitMs`,
  `optimisticSettleMs`, `logLevel`, `renderToken`, `capabilities`,
  `persistence`, `maxFrameBytes`, `islandURLs`, `platform`, `keymap`, `devHUD`,
  `buildStamp`). `WebUIDocument` folds declared island names into
  `capabilities` and their urls into `islandURLs`. tests that read config must
  decode the entity-escaped meta (`&quot;` → `"`), not search for an inline
  bootstrap script.
- CSP is the nonce-aware client policy (`ClientBoot.csp(nonce:wasm:)`):
  `default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'nonce-…';
  style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'
  ws: wss:;` — `'wasm-unsafe-eval'` only when the page declares a wasm
  capability, and the nonce rides the inline theme prelude and typed head
  scripts. extend via `contentSecurityPolicyExtras:` instead of restating the
  policy (restating drops the nonce).

## The server must serve

- `/__assets/css` → the design sheet (`DesignSystemAssets.minifiedCss`), with
  `public, max-age=3600` (cacheable — this is the whole point of the link)
- `/__assets/css.<tag>` → the full sheet, a per-`PageScope` build shard, or a
  render-time declared shard (`StyleSharding.automatic`), content-addressed,
  served `public, max-age=31536000, immutable`; this is what `WebUIDocument`
  links by default. an unknown tag serves the full sheet, so an old url keeps
  working. serve both; gzip/brotli (`Content-Encoding` + `Vary: Accept-Encoding`).
  `WebUIServer` does all of this out of the box
- `/__assets/client.<tag>.js` → the content-addressed client feature shard,
  `public, max-age=31536000, immutable`; an unknown tag is a 404 (no fallback)
- `/ui/webui-kernel.js` → the kernel (`WebUIAssets.kernel`), `public, max-age=3600`;
  `/ui/webui-engine.js` is an exact alias answering the same cached bytes and
  etags (the url the page boot script emits)
- `/ui/webui-shell.js` → the offline service worker (`WebUIAssets.shell`,
  `no-cache`, body carries the per-server precache manifest) — register it
  only when `webui-config.capabilities` names `offline`, with `{ scope: '/' }`;
  the server sends `Service-Worker-Allowed: /` (the default max scope is the
  script's directory, and a missing header makes browser registration reject
  with a SecurityError)
- `/ui/webui-abi-surface.js`, `/ui/webui-abi-link.js`, `/ui/webui-worker.js`,
  `/ui/webui-dev-hud.js` → the lazy shims the engine fetches on demand (graphics
  surface, sync/storage link, compute worker, dev HUD), `public, max-age=3600`
  (the HUD is `no-cache`)
- `/__assets/webui-<capability>.wasm` → island artifacts, `application/wasm`
  (content-addressed `<name>.<sha8>.wasm` plus the `no-store` alias)
- `/ws` is the authority channel (same envelope as ever: `event`/`ping` →
  `pong`/`update` fragments).

## Stylesheet sharding (`StyleSharding`)

`WebUIDocument.styleSharding(_:declaring:)` takes `StyleSharding`:

- **`.full` (the default on every init)** — the document links the full
  content-addressed sheet; byte-identical to a page that names nothing.
- **`.automatic`** — the document prunes the sheet to the classes the rendered
  body declares, plus the engine vocabulary, the flat runtime-state classes and
  the keyed runtime families whose witness the body declared (table
  selection/expansion, the empty state and its icon slot, the typing indicator,
  the validation verdict, an initially empty avatar stack)
  (`DesignSystemAssets.stylesheetURL(declaring:)`),
  registers that shard under its content address, and links that shard alone:
  one `<link rel="stylesheet" href="/__assets/css.<tag>">`, the full-sheet url
  absent. the prune is class-exact (no BEM stem closure) and memoised per
  declared class set, so a steady page pays one prune for the life of the
  process. use it when the page's declared shard stays at or under 45,000 raw
  bytes — a representative dashboard page prunes to 39,263 raw of the full
  252,767 (84.5%). the runtime table carries the flat set (31 tokens) plus 43
  keyed literal families, so a conditional state/variant class is reachable when
  its component's resting class is declared while an unemitted child
  (`.card__title`) stays class-exact. pass `declaring:` for design-system classes a fragment branch
  renders without a first paint (a dialog pane, a drawer, a command palette, an
  accordion body) — the typed overload takes any `Sequence` of `SheetClassToken`
  (`[SheetClass.modal, SheetClass.modalHeader]`), so a misspelt class is a
  compile error; the `Set<String>` form stays for runtime names. an explicit `.stylesheetURL(nil)`
  combined with `.automatic` still inlines the full sheet (the documented
  opt-out, not on the clean path).

the sheet record behind the link is `DesignSystemAssets.Sheet`: `tag` (the
content address that rides the url), `name`, `css`, `gzip`, `brotli` (build-time
variants; `nil` for a render-time shard — the runtime compresses nothing), `url`
(`/__assets/css.<tag>`), `classes: Set<String>` (the class vocabulary the
sheet's rules style, derived from the bytes at construction) and `fallbackURL`
(the full sheet's content-addressed url). `DesignSystemAssets.sheet(tag:)`
answers the registry for a `/__assets/css.<tag>` request (`nil` for an unknown
tag — the server falls back to the full sheet); `DesignSystemAssets.fullSheet`
and `.shards` are the build-time records, and `DesignSystemAssets.prewarm()`
warms the full sheet and the build shards. the server-side shard guard
(`Sources/WebUIServer/ShardGuard.swift`, `WebUIServer` Runner) remembers the
shard a session's served document linked and, on the first fragment whose classes
the shard cannot style but the full sheet can, puts the full-sheet fallback
`<link href="<fallbackURL>" data-webui-shard-fallback>` into that fragment's
root — once per session (the flag clears when the session's document is rendered
again), so later fragments pass through byte-identical; a page that links the
full sheet is never guarded, and the full sheet loads asynchronously (the missing
class is unstyled for a frame). the guard's inputs are `Sheet.classes` and
`Sheet.fallbackURL`.

two css facts ride along with the sheet: the minifier (`minifyCSS`) collapses
whitespace and drops what the grammar makes insignificant (keeping strings,
`url(…)`, custom-property token spacing, `calc()` spaces and the `@layer` comma
list); and the `@media (prefers-color-scheme: dark)` block carries the dark
**token** rule only (the component dark overrides ship once under
`[data-theme="dark"]`), so an `includeRuntime: false` page under OS dark gets
dark tokens without the component tweaks.

## Capability islands

- the kernel lazily fetches the artifact only for capabilities declared in
  `webui-config.capabilities`: the content-addressed
  `/__assets/webui-<name>.<sha8>.wasm` when the page publishes
  `webui-config.islandURLs`, otherwise the stable alias
  `/__assets/webui-<name>.wasm`. an absent artifact degrades to
  `data-webui-island-state="unmapped"` with a console warning, and the page
  stays fully server-rendered + kernel-driven.
- a region is `<div data-webui-island="validate" data-webui-args='{…}'>`; the
  module composes it via the export contract (`webui_input_ptr` /
  `webui_render_region` / `webui_frame_ptr|len`, plus `webui_dispatch_event` for
  an interactive island), sanitized before mount.
- **declare, don't hand-wire**: a page declares an island with
  `IslandView(MyIsland.self, input: value)` (conformer: `static var name` — the
  grant — `static func body(_ input: Input, width: Int?) -> ViewNode`
  (`Island` in `Sources/WebUIWire/Island.swift`), the same Swift and the same
  `WebUIWire` markup DSL both sides). `WebUIDocument` collects every mounted
  island descriptor out of the walk and folds its name into the emitted
  `capabilities` (and its url into `islandURLs`), so **declaring the view
  replaces the manual `capabilities:` entry**. the region's server-rendered
  fallback is `MyIsland.body(input, width: nil)`, so an absent artifact still
  shows the island's own output (just static). inputs ride `data-webui-args` as
  a JSON `{"input": …}` envelope; a typed island (`typealias Input = MyPayload`,
  the payload marked `@IslandPayload`) rides a base64 `{"frame": …}` instead.
  `Island` defaults `resizes = false`, `capabilities = []`, `schemaVersion = 0`.
- **resizable** is `static var resizes: Bool { true }` — there is no separate
  protocol; the kernel observes `[data-webui-island-resize="true"]` and
  re-renders at the measured container width (the server passes `nil`).
- **interactive** is `InteractiveIsland`: `State` + `initialState(from:)` +
  `reduce(_:action:)` + `body(_ state:width:)`, and a control tagged
  `.islandAction(_:)`. `Action` defaults to `Never` (an island steered only by
  binary host events writes no reducer), and `schemaVersion` defaults to `1`.
  the kernel calls the artifact's `webui_dispatch_event`, which reduces that
  region and re-paints it — no websocket frame.
- **`IslandMount`** (`Sources/WebUI/Island.swift`) is the handle-backed page
  door for an island whose conformance lives in a wasm-only target:
  `IslandMount(handle, argsJSON:fallback:)` emits the same region bytes as
  `IslandView<I>` (one shared emitter) without naming the conformance type.
- **app bundles (`IslandBundle` + `ClientFeature`, `WebUIClientRuntime`)** — one
  artifact registering several members: `@IslandBundleBuilder static var islands: IslandList`
  (Island / typed Island / InteractiveIsland / ClientFeature arms) plus the
  extension `static func main()`; `capabilities` defaults to the union of every
  member's grant. `ClientFeature` is a local client behaviour delivered with the
  bundle: `static var name: String`, `static var capabilities` (default `[]`),
  `static var channels: [FeatureChannel]` (empty → bound to `.domAction` 16),
  `static func handle(_:sink:) -> FeatureOutcome?` (`.ops([DOMApplyOp…])` is
  v1-only; `.handled` / `.reply` are the other outcomes), `frame(_:sink:)`
  defaulting to `nil`. the page mounts the member with `IslandView<MyIsland>`
  and never references the bundle.
- build islands with
  `swift package --disable-sandbox plugin wasm-island --all` (the default; also
  `--product <Product>[=<name>]`, `--sdk <id>`, `--output <path>`,
  `--no-strip`, `--shared-module <Module>`; one scratch root per sdk; it gzips
  each artifact, audits graph/symbols/exports and writes
  `.build/wasm-islands/IslandsManifest.json`). the build tool then generates
  `WebUIIslandAssets` for any target depending on `WebUIServer`:
  `WebUIIslandAssets.all` for the server config and `WebUIIslandAssets.urls` for
  `RuntimeConfig(islandURLs:)`. `WEBUI_REQUIRE_ISLANDS=1` makes a missing
  manifest a build failure.
- island logic must stay **scalar-clean** (no `Character(...)`, no
  `String(decoding:as:)`, no `firstRange(of:)`, no `String.contains(String)`, no
  dynamic casts, no key paths, no `Codable`) and dependency-free of swift-log —
  see `WebUIWire` (`Markup.swift`, `Primitives.swift`) for the pattern. each
  artifact is gated by `swift package plugin budget` against a per-file ceiling
  (400,000 default, with per-artifact overrides for the larger capability
  islands); run it for the current numbers.

## Verify (per change)

`swift build` → `swift test` → `swift package --disable-sandbox
plugin gate smoke` → `swift package --disable-sandbox plugin gate
fullstack-smoke`. plain `swift test` runs in parallel by default (no serial
flag). browser-smoke drives engine mode by default with
`node designer/browser-smoke.mjs`; it also proves the shell, view transitions,
and the island mount/degrade/re-validate probes. the `emulateMedia({ colorScheme
… })` theme audit lives in `designer/engine-contract-probe.mjs` (browser-smoke
itself drives both themes through the theme controls).
