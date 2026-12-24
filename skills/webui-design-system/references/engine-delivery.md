# Engine-first delivery — documents, routes, islands

the default client runtime is the framework-owned **engine**: one kernel source
file, `designer/assets/webui-kernel.js` (the eight core blocks the engine was
built from — boot-config, theme, ws transport, event delegator, fragment
patcher, router/state, a11y core, core behaviors — now live in this single
file), served as `/ui/webui-engine.js` and `/ui/webui-kernel.js`
(`WebUIAssets.kernel`; no consumer-facing JS). the interaction consequences are
client feature modules in `designer/assets/engine/features/` — seven live
modules (`islands`, `extensions`, `upload`, plus the four deferred live shards
`a11y-ext`, `dnd`, `selection`, `split`) — selected per page from the
`ClientFeatures` bit set (`designer/assets/client-features.txt`, generated into
`WebUIWire/ClientFeatures+Generated.swift`) and served as a content-addressed
shard `/__assets/client.<tag>.js`. the `anchor`, `filter`, `forms` and `table`
rows keep their bits and ship zero bytes (their shards were deleted; the work
is the native anchor rules + frozen fallback and the server behaviour). the
flat `webui-engine.js` and `webui-engine-ext.js` assets are deleted: there is
no `/ui/webui-engine-ext.js` route, and the probes assert it answers 404. run
`swift package plugin budget` for the current served sizes/ceilings.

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
  `stylesheetURL(declaring:)` names one. a rebuilt sheet is a new url, so the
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
  gotcha: the engine's boot glue reads it during head parse, so the meta must
  precede the script tag), then `<script src="/ui/webui-engine.js">`.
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
- `/__assets/css.<tag>` → the full sheet or a per-`PageScope` pruned shard,
  content-addressed, served `public, max-age=31536000, immutable`; this is
  what `WebUIDocument` links by default. serve both; gzip/brotli
  (`Content-Encoding` + `Vary: Accept-Encoding`). `WebUIServer` does all of
  this out of the box
- `/__assets/client.<tag>.js` → the content-addressed client feature shard,
  `public, max-age=31536000, immutable`; an unknown tag is a 404 (no fallback)
- `/ui/webui-engine.js` → the engine (`WebUIAssets.engine`), `public, max-age=3600`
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

## Capability islands

- the engine lazily fetches the artifact only for capabilities declared in
  `webui-config.capabilities`: the content-addressed
  `/__assets/webui-<name>.<sha8>.wasm` when the page publishes
  `webui-config.islandURLs`, otherwise the stable alias
  `/__assets/webui-<name>.wasm`. an absent artifact degrades to
  `data-webui-island-state="unmapped"` with a console warning, and the page
  stays fully server-rendered + engine-driven.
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
  protocol; the engine observes `[data-webui-island-resize="true"]` and
  re-renders at the measured container width (the server passes `nil`).
- **interactive** is `InteractiveIsland`: `State` + `initialState(from:)` +
  `reduce(_:action:)` + `body(_ state:width:)`, and a control tagged
  `.islandAction(_:)`. `Action` defaults to `Never` (an island steered only by
  binary host events writes no reducer), and `schemaVersion` defaults to `1`.
  the engine calls the artifact's `webui_dispatch_event`, which reduces that
  region and re-paints it — no websocket frame.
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

`swift build` → `swift test --no-parallel` → `swift package --disable-sandbox
plugin gate smoke` → `swift package --disable-sandbox plugin gate
fullstack-smoke`. browser-smoke drives engine mode by default with
`node designer/browser-smoke.mjs`; it also proves the shell, view transitions,
and the island mount/degrade/re-validate probes. the `emulateMedia({ colorScheme
… })` theme audit lives in `designer/engine-contract-probe.mjs` (browser-smoke
itself drives both themes through the theme controls).
