# Engine-first delivery — documents, routes, islands

the default client runtime is the framework-owned **engine** (`webui-engine.js`,
~145 kb raw / ~31 kb gz, shipped asset, no consumer-facing JS). the retired
wasm-only monolith client is gone; the wasm path is a set of per-page
**capability islands** (section *Capability islands* below).

## Document contract (what every default page emits)

- `WebUIDocument` default boot is engine flavor and **links the design sheet**:
  `<link rel="stylesheet" href="<content-addressed>">` — the default
  `stylesheetURL` is `DesignSystemAssets.stylesheetURL`
  (`/__assets/css.<sha256>` of the minified sheet). a rebuilt sheet is a new
  url, so the route is served `public, max-age=31536000, immutable` and never
  needs revalidation or invalidation. the legacy `/__assets/css` path (same
  bytes — `DesignSystemAssets.minifiedCss`) is still served with a short cache
  for old pages. `WebUIDocument(stylesheetURL: nil)` inlines like before, and
  `HTMLDocument` stays inline by default. the document itself is ~2.6 kb.
- `<meta name="webui-config" content="{…}">` first (config-meta ordering
  gotcha: the engine's boot glue reads it during head parse, so the meta must
  precede the script tag), then `<script src="/ui/webui-engine.js">`.
- `RuntimeConfig` rides the `webui-config` meta. keys are camelCase
  (`wsUrl`, `debounceInputMs`, `optimisticSettleMs`, `logLevel`,
  `renderToken`, `capabilities: ["validate", "offline", …]`, `persistence`).
  tests that read config must decode the entity-escaped meta
  (`&quot;` → `"`), not search for an inline bootstrap script.
- CSP is the client csp (no nonce, `script-src 'self' …`); the engine adds no
  inline scripts, so it needs nothing beyond 'self'.

## The server must serve

- `/__assets/css` → the design sheet (`DesignSystemAssets.minifiedCss`), with
  `public, max-age=3600` (cacheable — this is the whole point of the link)
- `/__assets/css.<sha256>` → the same sheet, content-addressed, served
  `public, max-age=31536000, immutable`; this is what `WebUIDocument` links
  by default. serve both; gzip (`Content-Encoding: gzip` + `Vary:
  Accept-Encoding`) — the ~310 kb sheet is ~46 kb on the wire. `WebUIServer`
  does all of this out of the box
- `/ui/webui-engine.js` → the engine (`WebUIAssets.engine`), `public, max-age=3600`
- `/ui/webui-shell.js` → the offline service worker (`WebUIAssets.shell`) —
  register it only when the page declares the `offline` capability, with
  `{ scope: '/' }`; the server must send `Service-Worker-Allowed: /` (the
  default max scope is the script's directory, and a missing header makes
  browser registration reject with a SecurityError).
- `/__assets/webui-<capability>.wasm` → island artifacts, `application/wasm`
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
  `IslandView(MyIsland.self, input: value)` (conformer: `static let name` — the
  grant — and `static func body(_ input: Input, width: Int?) -> ViewNode`, the
  same Swift and the same `WebUIWire` markup DSL both sides). `WebUIDocument` collects
  every `data-webui-island` name out of the rendered body and folds it into the
  emitted config, so **declaring the view replaces the manual `capabilities:`
  entry**. the region's server-rendered fallback is
  `MyIsland.body(input, width: nil)`, so an absent artifact still shows the
  island's own output (just static). inputs ride `data-webui-args` as a JSON
  `{"input": …}` envelope; a typed island (`typealias Input = MyPayload`, the
  payload marked `@IslandPayload`) rides a base64 `{"frame": …}` instead.
- **resizable** is `static var resizes: Bool { true }` — there is no separate
  protocol; the engine observes `[data-webui-island-resize="true"]` and
  re-renders at the measured container width (the server passes `nil`).
- **interactive** is `InteractiveIsland`: `State` + `reduce` + `body(_ state:)`,
  and a control tagged `.islandAction(_:)`. the engine calls the artifact's
  `webui_dispatch_event`, which reduces that region and re-paints it — no
  websocket frame.
- build islands with
  `swift package --disable-sandbox plugin wasm-island --all` (one scratch root per
  sdk; it gzips each artifact, audits graph/symbols/exports and writes
  `.build/wasm-islands/IslandsManifest.json`). the build tool then generates
  `WebUIIslandAssets` for any target depending on `WebUIServer`:
  `WebUIIslandAssets.all` for the server config and `WebUIIslandAssets.urls` for
  `RuntimeConfig(islandURLs:)`. `WEBUI_REQUIRE_ISLANDS=1` makes a missing
  manifest a build failure.
- island logic must stay **scalar-clean** (no `Character(...)`, no
  `String(decoding:as:)`, no `firstRange(of:)`, no `String.contains(String)`, no
  dynamic casts, no key paths, no `Codable`) and dependency-free of swift-log —
  see `WebUIWire` (`Markup.swift`, `Primitives.swift`) for the pattern. a 5.0-era
  artifact measures 345–378 KB raw / 144–156 KB gz against a per-file 400,000
  ceiling; run `swift package plugin budget` for the current numbers.

## Verify (per change)

`swift build` → `swift test --no-parallel` → `swift package --disable-sandbox
plugin gate smoke` → `swift package --disable-sandbox plugin gate
fullstack-smoke`. browser-smoke drives engine mode by default with
`node designer/browser-smoke.mjs`; it also proves the shell, view transitions,
and the island mount/degrade/re-validate probes. both themes are audited with
`emulateMedia({ colorScheme: 'dark' })`.
