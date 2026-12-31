# Migrating to 14.0 — the hardening release

14.0 closes the breaking cuts of the hardening program: the 1.x rendering and
handler spellings are gone, component and region identity is a minted `i-…`
token everywhere, patch and security defaults flipped, the client runtime is a
partitioned engine plus feature shards, and the package and plugin surfaces
were reshaped. nothing here is a new dialect — this guide is the index of
old → new, with the reason each cut exists.

| fact | 14.0 |
|---|---|
| library products | **15** (includes `WebUIChartSpec`) |
| products | **23** — 15 library, 6 executable, 2 plugin |
| targets | **46** — 18 regular, 14 executable, 6 test, 1 macro, 7 plugin |
| client runtime | one kernel source (`designer/assets/webui-kernel.js`) + 7 feature modules under `designer/assets/engine/features/` (4 of them deferred live: `a11y-ext`, `dnd`, `selection`, `split`), selected by `client-features.txt` (attribute token → feature bit) |
| flat engine files | deleted: the flat `webui-engine.js` and `webui-engine-ext.js` are gone, `/ui/webui-engine.js` is a zero-duplication alias of `/ui/webui-kernel.js` (same cached bytes), and `/ui/webui-engine-ext.js` answers 404; the client feature shards are served at `/__assets/client.<tag>.js` |
| kernel source | one file: the eight `designer/assets/engine/core/*` partials were joined into `designer/assets/webui-kernel.js` and the partial directory is deleted (§6.1) |
| feature shards | 7 live modules (`islands`, `extensions`, `upload` + the 4 deferred `a11y-ext`, `dnd`, `selection`, `split`); the `anchor.js`, `table.js`, `filter.js` and `forms.js` shards are deleted (§6.1) |
| doc gate | every owned doc's `swift` fences compile outside the package; `MIGRATION_NEXT.md` is the one owned doc allowed to name retired doors |

## how to read this guide

every **before** block is a 13.0-or-earlier spelling and sits in a `text`
fence: it is history, not a suggestion, and most of it does not compile at
14.0. every **after** block is a 14.0 spelling in a `swift` fence and compiles
against this tree through the external doc-snippet canary. every symbol named
as live was checked against `Sources/`; a retired spelling appears only as the
left-hand side of a mapping or in a **before** block.

## upgrade checklist

- rendering: `render() -> String` → `render(into:)` or `.markup.html`.
- handlers: `EventHandler`, `EventHandlerModifier`, `onFragments(_:_:)`, `register(handler:)`, `.control(... fragments:)` → `OutcomeHandler` + `.on(_:id:outcome:)` / `.control(id:on:perform:)` / `.wire(_:)` / `Element(_:control:)`.
- tokens: thread the page's `renderToken:` into the document (`requireRenderToken` now defaults to `true`); an authenticated host uses `requireSessionAtUpgrade` (already `true` in `AuthenticatedHostService`).
- identity: `ComponentID("x")` → `ComponentID(seed: "x")`; `RegionID(rawValue:)` → `RegionID(seed:)` or `RegionID?(domID:)`; readable ids are not regions.
- patches: the default `RegionPolicy` is `.elementID` + `.coarse` + `.nearestTrackedAncestor`; opt into per-region patches with `coverage: .finest`; a control or root that should be a region must emit a token `id` (`.region(...)` / `id:` as a target), not only `data-component-id`.
- assets: `WebUIServerAsset` → `WebUIAsset`; `WebUIIslandAssets.all` now carries both `hashed` and `alias` routes.
- modules: `WebUIPasskey` → `WebUIAuth`, `WebUIIslandWire` → `WebUIWire`, `WebUIIslandRuntime` → `WebUIClientRuntime`.
- components: `WebUINotificationBell` → `WebUIBell`; `WebUISheetTable` is new; erased-view `WebUICarousel`/`WebUIMessageScroller` inits are `[ViewNode]` only.
- tooling: `swift run WebUITool <assets|icons|wasm>` (not `WebUIIconTool`); the grouped plugin verbs are `dev …` and `gate …` (`showcase`, `budget`, `wasm-island` keep their names).
- if you contribute docs: run the doc-snippet gate (`WEBUI_DOC_SNIPPET_GATE=1` + `WEBUI_EXTERNAL_CANARY`).
- hardening round 2 (Wave B): see §13 — typed style vocabulary, rendered-body
  document seam, lean `WebUIDocument` + fluent modifiers, native `<dialog>`
  lightbox, upload policy, seeded pages + `@Environment(\.principal)`,
  `PasswordLoginCeremony`, sheet-table regions — and the **breaking** changes:
  `WebUIGantt` percent units, `VStack` `.stretch` default, `WebUIToast.milliseconds`
  now package. (`PasswordLoginCeremony` is new in this round, so its private
  `csrfSecret` breaks no baseline call site.)
- hardening round 2 (Wave A engine cuts): see §6.1 — the kernel is one file, the
  `anchor.js`/`table.js`/`filter.js`/`forms.js` shards are deleted (4 shards
  deferred, not retired), and the retired `data-open`/`data-dismiss`/`data-table-*`/
  `data-filter-*`/`data-drawer-toggle`/`data-autogrow`/`data-clear-on-submit`/
  `data-inline-edit`/draft tokens are listed beside their replacements.
- hardening round 2 (Wave C app bundles): see §14 — one `IslandBundle` artifact
  hosts several members; per-island mode is unchanged.
- hardening round 2 (Wave D css pass): see §15 — `minifyCSS` collapses whitespace
  (custom-property / `@layer` / string / `url` / `calc` exceptions) and the
  `@media` dark block carries the derived token rule only.

## 1. rendering & handlers

### 1.1 `render() -> String` is deleted

`View` requires `render(into buffer: inout HTMLBuffer)`; the materialized form
is the `markup: UnsafeMarkup` property. the 1.x extension default is gone, not
deprecated. `renderThroughBuffer()` and `renderedString()` do not exist either.
unrelated type methods that happen to be named `render()` remain
(`SheetSession.render()` returns `Void`; `AriaRole.render()` returns an
attribute fragment); none of them satisfies `View`.

```text
// before — does not compile at 14.0
let html = card.render()
```

```swift
struct MigrationNextCard: View {
    var body: some View {
        Text("card")
    }
}

enum MigrationNextHtml {
    static let html = MigrationNextCard().markup.html
}
```

why: one render pass writes into the caller's buffer; a second string-returning
path was a hidden allocation and a second implementation to keep byte-identical.

### 1.2 `EventHandler` and its shims are deleted

`EventHandler` (`@Sendable (EventData) async -> [FragmentUpdate]`) is gone, and
so are the modifiers and registration doors built on it: `EventHandlerModifier`,
`StableIDEventHandlerModifier`, `onFragments(_:_:)`, `onFragments(_:id:_:)`,
`register(handler:)`, the `fragments:` overloads of `.control(id:on:fragments:)`
and the `EventHandler` overloads of `.onOptimisticClick(... perform:)`.

the handler type is `OutcomeHandler`:

```text
public typealias OutcomeHandler = @Sendable (EventData) async throws -> HandlerOutcome
public typealias FragmentHandler = @Sendable (EventData) async -> [FragmentUpdate]
```

`FragmentHandler` survives only for fallback storage and fallback registration;
no control or component callback takes it.

`HandlerOutcome` carries the answer (the cases are `.fragments`, `.refresh`,
`.redirect(to:replace:)`, `.navigate(to:replace:)`, `.state(path:value:)`,
`.reload`, `.response(HTTPResponse)`, `.fail(code:message:fallback:)`; the
factories `.redirect(to:)`, `.navigate(to:)` and `.fail(code:message:)` fill
the defaults). a throwing handler becomes `.fail` through the router.

```text
// before — does not compile at 14.0
struct SaveHandler: EventHandler {
    func handle(_ event: EventData) async -> [FragmentUpdate] {
        [FragmentUpdate(id: "out", html: "<p>saved</p>")]
    }
}
Button("Save").onFragments(id: "save") { event in
    await SaveHandler().handle(event)
}
```

```swift
struct MigrationNextAddButton: View {
    var body: some View {
        Button("Add", id: "add", type: .button)
            .on(.click, id: "add") { _ in
                .refresh
            }
    }
}
```

why: a handler that could only return fragments could not fail visibly, could
not navigate, and forced a parallel registration door (`register(handler:)`)
that disagreed with the typed one.

### 1.3 the typed event deck

the public event door is `.on(_ event: HTMLEvent, id: String? = nil, outcome:)`
plus a multi-event overload `.on(_ events: [HTMLEvent], id: String? = nil,
outcome:)` (`data-events` on the element when more than one event is bound),
and typed-identity overloads that take `target: some DOMTarget`, `token: IDToken`
or `elementID: ElementID`. `HTMLEvent.custom("…")` is the escape for a browser
event name the vocabulary does not name.

the removed nonexistent typed event modifiers are `.onPointerDown`,
`.onDragStart`, `.onDrop`, `.onCopy`, `.onCut`, `.onPaste`, `.onWheel`,
`.onScroll`, `.onPlay`, `.onPause`, `.onEnded`, `.onTimeUpdate`,
`.onLoadedMetadata` and `.onError`. none ever existed in `Sources/`; write the
event by its `HTMLEvent` case or `HTMLEvent.custom("…")` with `.on(...)`.

```text
// before — all of these are gone
view.onClick { event in ... }             // 1.x zero/one-arg sugar shapes
view.onDrop { ... }
view.onScroll { ... }
```

```swift
struct MigrationNextDeck: View {
    var body: some View {
        Text("deck")
            .on([.click, .keydown], id: "deck") { _ in
                .navigate(to: "/next")
            }
    }
}
```

### 1.4 `.control(id:on:perform:)`, `.wire(_:)` and `ControlBinding`

the public `controlAttributes(id:event:handler:)` free function is removed (it
retired in an earlier major). the public wiring doors are:

- `ControlBinding` (`WebUIWire`): the data an element carries into the render
  pass — `id: ComponentID?`, `events: [HTMLEvent]` (never empty; the computed
  `event` is `events[0]`), `handler: OutcomeHandler`. inits take `outcome:` for
  a handler that answers its own `HandlerOutcome`, or `perform:` for a body
  whose implied answer is `.refresh`. `Element(_:_:control:content:)` attaches
  one directly.
- `.control(id: String, on: HTMLEvent = .click, perform: OutcomeHandler)` and
  its typed twins `target:`, `token:`, `elementID:` — the `.control(...)`
  overloads are outcome-only; the `fragments:` overloads are deleted.
- `.wire(_ component: ComponentID, on event: HTMLEvent = .click)` and
  `.wire(_ wire: Wire)` on `View` (`WebUIWire`), plus `.wire(on:)` on
  `View where Self: Identified` for a self-wired declaration.
- `onClick(id:perform:)` / `onClick(id:outcome:)`, `onSubmit(id:perform:)` /
  `onSubmit(id:outcome:)`, `onOptimisticClick(predict:perform:)` (the `perform:`
  is now an `OutcomeHandler`), and `Element(_:control:)` for hand-built tags.

`controlRouting` is the internal (`package`) hook that settles a `ControlBinding`
into the `data-component-id`/`data-event` pair and registers the handler when a
`RenderContext` is in force. `RenderContext.register(outcome:for:)` and
`register(fallback:for:)` are the context doors; `register(handler:for:)` is
deleted.

```swift
struct MigrationNextRefreshControl: View {
    var body: some View {
        Button("Refresh", type: .button)
            .control(id: "refresh", on: .click) { _ in
                .refresh
            }
    }
}
```

why: a stable-id control needs the routing pair even when it is re-rendered
outside a render pass (a fragment re-render from a handler), which the old
context-only registration lost; splitting the pair from the registration makes
that unrepresentable.

### 1.5 `FormValues`, `TextArea`, controls

`FormValues.init(event:)` is public (it was package), so a handler parses the
form payload the engine sent with `FormValues(event: event)`.
`TextArea` has an `event:` door; `TextField`'s binding door takes
`id:`/`name:`/`event:` (its stateless doors take `control: ControlBinding?`);
`Slider` takes `id:`/`name:`/`event:` on both doors and `onChange: OutcomeHandler?`
on the stateless ones; `Toggle` reads `EventData.checked` (not a value string),
and `Select.noRestore(_:)` is the select door that emits `data-no-restore`.

## 2. identity & styling kernel

### 2.1 every `data-component-id` is a minted `i-…` token

`ComponentID` and `RegionID` hold one 8-byte `IDToken` (`public let token:
IDToken`). the rendered `data-component-id` is `ComponentID.value` =
`IDToken.domID`, spelled `i-` plus eight base36 digits. the old
`ComponentID.Storage` enum and its `legacy(String)` case, the
`ComponentID(_ value: String)` initializer, `ExpressibleByStringLiteral`
conformance, and `RegionID(rawValue:)` / `RegionID.Storage` are all deleted.

| before | 14.0 |
|---|---|
| `ComponentID("panel")` | `ComponentID(seed: "panel")` |
| `ComponentID(stringLiteral:)` | `ComponentID(seed: "…")` |
| `ComponentID(component)` from a wire string | `ComponentID(domID: component)` (failable; non-minted drops the frame with one warning) |
| `ComponentID(target)` | `ComponentID(target)` — stores `target.token` (no legacy case) |
| `RegionID(rawValue: "body")` | `RegionID(seed: "body")` |
| `RegionID(rawValue: id)` on a patch id | `RegionID(domID: id)` — a readable id is not a region |
| `IDToken(rawHash:)` (package) | `IDToken(rawHash:)` is public |
| — | `IDToken(seed:)`, `IDToken?(domID:)`, `IDToken.domIdentity` |

`ComponentID`'s Codable decoding rejects a non-minted string with
`dataCorruptedError`; equality and hashing are over the 41-bit `domIdentity`.
`HTMLBuffer.finish()` is public. `@IDScope` enums (`WebUIServer.pageRegion` is
one: `ServerRegion.page`) mint their tokens at compile time.

```swift
enum MigrationNextIdentities {
    static let component = ComponentID(seed: "panel")
    static let region = RegionID(seed: "body")
    static let token = IDToken(seed: "body")
    static let decodedComponent = ComponentID(domID: MigrationNextIdentities.token.domID)
    static let decodedRegion = RegionID(domID: MigrationNextIdentities.token.domID)
}
```

why: a readable id is not addressable by the engine's `getElementById` token
path and not unique across two renders of the same component; minting from a
seed makes the wire spelling, the patch target and the routing key one value.

### 2.2 readable ids are not regions

`RegionPolicy.identity` defaults to `.elementID`, which means the DOM `id` — and
only a token `id` decodable by `RegionID(domID:)` is a region. an element whose
only identity is `data-component-id` (a framework control) is **not** a region:
its bytes roll into the nearest tracked ancestor. to make a control granular,
emit a region target (`Div(id: WebUIServer.pageRegion)`, `.region(target)`,
`.id(ElementID)` with a token spelling) or wrap it in a tracked region.

`View.region(_ target:)` emits the token `id`, not a readable string.
`RegionID` equality is over the rendered identity, so two spellings of the same
seed are the same region.

### 2.3 `StyleDecl.raw` traps, `rawIfValid` is the failable door

`StyleDecl.raw(_:_:)` now returns `StyleDecl` (non-optional) and traps on an
invalid property name, an empty value, or a value carrying `{`, `}`, `;`, `/*`
or `</style` — mirroring `ElementAttribute.custom`'s precondition. the
returning-nil door is `StyleDecl.rawIfValid(_:_:) -> StyleDecl?`: it returns
`nil` rather than a sanitized value, so a dropped declaration is visible to the
caller.

`CSSProperty` grew from 22 to 40 cases (`cssProperty` is total and truthful) and from 40 to 60 in hardening round 2 (§13.1);
`.margin`/`.padding` edge shorthands emit the typed `margin<Edge>`/`padding<Edge>`
cases; `View.length(_:_:)` / `ViewNode.length(_:_:)` are the typed length door.
the composite `.styled`∘`.styled` fold is deleted — two `.styled` modifiers
ship two rules. `ButtonStyleToken` (10 statics) and `ButtonStyle.when(_:else:)`
replace raw class-string button styling.

```text
// before — does not compile at 14.0
let declared: StyleDecl? = StyleDecl.raw(.color, "rebeccapurple")
```

```swift
enum MigrationNextRawStyle {
    static let declared = StyleDecl.rawIfValid(.color, "rebeccapurple")
}
```

### 2.4 `@IDScope` and the host string-id doors

the `@IDScope` macro (`WebUIDesignSystemMacros`) synthesizes the token
declarations for an enum's cases. host string-id control doors emit
`ComponentID(seed: id).value` and register under the same `ComponentID(seed: id)`
— never `htmlEscape(id)`. a typed action whose payload is a string routes by
the minted id now, not by a readable `data-component-id`.

## 3. patches, regions & refresh defaults

the `RegionPolicy` default changed from `.componentAttribute` / `.coarse` /
`.fullPage` to `.elementID` / `.coarse` / `.nearestTrackedAncestor`:

- `identity` default `.elementID` — a region is a token DOM `id`, not a
  `data-component-id`.
- `coverage` default `.coarse` — the outermost moved region ships whole,
  children included. `coverage: .finest` opts into per-region patches (a
  region ships only when its own bytes moved).
- `escalation` default `.nearestTrackedAncestor` — an appeared region escalates
  to the nearest ancestor tracked in both renders instead of forcing a full
  page; a vanished region ships its nearest tracked ancestor update.

both public `RegionPolicy` inits (`identity:coverage:escalation:excluded:transition:`
and `…excluding tokens: [IDToken]…`) default to `.default`, and
`RegionPolicy.excluding(_ targets: any DOMTarget...)` excludes typed targets.
`.excludedFromDiff()` is a `View`/`ViewNode` **modifier** emitting
`data-webui-diff="exclude"`, not a policy method; an excluded root skips its
whole subtree in both coverage modes.

`WebUIServerConfig.refreshPolicy` defaults to `.default`. the consequence a
host should test: `diffFrame` returns `[]` when only `<html lang/dir>` changed,
because the document-attribute prefix rides a region update — if no region
changed, no `.document` frame ships. `WSOutgoing.document(lang:dir:)` exists for
the case where a region did change alongside `<html lang/dir>`.

```swift
enum MigrationNextServerDefaults {
    static let policy = RegionPolicy(coverage: .finest)
    static let asset = WebUIAsset(
        path: "/media/logo.svg",
        text: "<svg xmlns=\"http://www.w3.org/2000/svg\"/>",
        contentType: "image/svg+xml"
    )
    static let config = WebUIServerConfig(
        assets: [MigrationNextServerDefaults.asset],
        requireRenderToken: true
    )
}
```

```swift
struct MigrationNextPageRegion: View {
    var body: some View {
        Div(id: WebUIServer.pageRegion) {
            Text("body")
        }
    }
}
```

the typed page region is `WebUIServer.pageRegion` (`ServerRegion.page`); the
string `pageRegionID` spelling is deleted.

`StatefulPageSession` carries `public let policy` (`policy: RegionPolicy = .default`
on both inits). `PageSubscription.init` gains `onBusy: (@Sendable () -> Void)? = nil`
(a busy loop drops silently when nil). `Store.maxObservers` is a computed
getter; `Store.ensureObserverCapacity(atLeast:)` is new. the scene observation
and broadcast seams are `SessionPatchSink` (`push(_:to:)`, `send(_:to:)`),
`WebUIServer.push(_:to:)` / `push(_ patches:to:)`, `broadcast(_ patches:)`,
`send(_:to:)`, `StateObservation`, `StateObserver`, and the server's typed-patch
push doors (`WebUIServer.push(_ patches:to:)` / `broadcast(_ patches:)`): a CRDT
producer pushes typed `FragmentPatch` values to a session or to every page.
`WebUIServerConfig.binaryIngress`
remains the WUI2 room seam (`RoomIngress`, `RoomDirectory`, `PresenceBeacon`).

## 4. security defaults & auth doors

### 4.1 `requireRenderToken` now defaults to `true`

`WebUIServerConfig.init(… requireRenderToken: Bool = true …)` and the
`pi5_2GB` preset pass `true`. a websocket `event`/`ping` whose render token is
absent or unknown is answered with a `token` error frame and the socket is
closed. a 1.x host that never threaded a token must either pass
`renderToken:` into its document/runtime config or opt out explicitly with
`requireRenderToken: false`.

### 4.2 `requireSessionAtUpgrade`

`WebUIServerConfig.requireSessionAtUpgrade: Bool` defaults to **`false`** on the
raw config (and in `pi5_2GB`). when `true`, a `GET /ws` upgrade that resolves no
session is declined **before** the `101`: `403 text/plain; charset=utf-8`,
body `403 — websocket upgrade requires an authenticated session`,
`Connection: close`. with no authorizer it fails closed and logs a warning.

`AuthenticatedHostService` sets `serverConfig.requireSessionAtUpgrade = true`
beside its `HostAuthorizer`, so an authenticated host refuses anonymous upgrades
at accept time without extra wiring. if you build a server by hand with an
authorizer, set the flag yourself.

### 4.3 `SingleUseTokenStore` budget

`SingleUseTokenStore.init(maxEntries: Int = 10_000, maxOutstandingPerKey: Int = 5)`;
`maxOutstandingPerKey` is a per-principal anti-stockpile budget (at most five
unsubmitted challenges per key). the dead prune guard was removed; `consume`
still refuses an already-consumed token or one over capacity.

### 4.4 `AuthenticatedHost` doors

- `AuthenticatedHost.activeSessions: [SessionKey]` (`stores.sessions`).
- `AuthenticatedHostService.broadcast(_ patches: [FragmentPatch]) async`.
- `AuthenticatedHostService.refresh(session: RenderSessionID) async`.

### 4.5 `HandlerOutcome.navigate`, `SSEEvent`, `PasskeyButton`

- `HandlerOutcome.navigate(to:replace:)` and `HandlerOutcome.navigate(to:)`;
  `WSOutgoing.navigate(url:replace:)` encodes
  `{"replace":…,"type":"navigate","url":"…"}`; `WSIncoming.navigate(url:token:)`
  carries the optional token (it was `navigate(url:)`).
- `SSEEvent.id: String?` is now `SSEEvent.eventID: SSEEventID?`, and
  `SSEEvent.init(event:data:id:retryMs:)` is `init(event:data:eventID:retryMs:)`.
- `PasskeyButton` is one `<div class="webui-passkey">` root (it was four
  sibling roots) and its error id is minted (`i-<8 base36>`); both inits gain
  trailing `class: ClassName? = nil`, `variant: PasskeyButtonVariant = .primary`,
  `testHook: (any TestHook)? = nil`, and the typed-csrf door is
  `PasskeyButton(csrf: PasskeyCSRF)`. `PasskeyErrorIdentity` is deleted.

```swift
enum MigrationNextOutcomes {
    static func next() -> HandlerOutcome { .navigate(to: "/next") }
    static func reload() -> HandlerOutcome { .refresh }
    static func failure() -> HandlerOutcome { .fail(code: "busy", message: "retry") }
}
```

### 4.6 request, response & transport doors

- `HTTPRequest.cookies: [String: String]` is populated by the server's route
  path; `request.header(_ name:)` and `request.cookieValue(named:)` are the
  header/cookie doors. consumer code that read `request.headers.first(name:)`
  with `import NIOHTTP1` should drop the import and use `request.header(_:)`.
- the server echoes a document's CSP meta as a `Content-Security-Policy`
  response header when the caller set none.
- `HEAD` on an asset route enters the asset table and answers the GET head with
  zero body.
- `WebUIServer+Upgrade` owns `upgradeRequest`, `makeWebSocketUpgrader` and the
  accept-time gate; these are internal seams, not consumer doors.

## 5. assets, islands & package

### 5.1 `WebUIServerAsset` → `WebUIAsset`

`WebUIServerAsset` (and its `Body` enum / static factories) is deleted. one
`WebUIAsset: Sendable` lives in `WebUIWire` with `path`, `bytes`, `gzip`,
`contentType`, `cacheSeconds`, `immutable` and a derived `stamp`/`url`:

- `WebUIServerAsset(path:body:contentType:cacheSeconds:immutable:gzip:)` →
  `WebUIAsset(path:bytes:gzip:contentType:cacheSeconds:immutable:)` or
  `WebUIAsset(path:text:gzip:contentType:cacheSeconds:immutable:)`.
- the `.text(...)` / `.bytes(...)` factories are deleted; use the matching init.
- `WebUIServerConfig.assets: [WebUIAsset]`.
- `WebUIAsset.registration` returns `WebUIAsset` (the year-long immutable row);
  `WebUIAsset(_ shipped: any WebUIShippedAsset.Type, path: String)` stays in
  `WebUIServer` (`WebUIAsset+Shipped.swift`).
- generated `WebUIIslandAssets.all` is now
  `islands.flatMap { [$0.hashed, $0.alias] }` — it carries both the hashed and
  the `/__assets/webui-<name>.wasm` alias route.

### 5.2 `linksFrameworkSheet` on `HTMLDocument`

`HTMLDocument` inits gain `linksFrameworkSheet: Bool = true` (after
`clientFeatures`, `scheme`, `themeMode`); pass `false` to suppress the framework
sheet link. the sheet-suppression diagnostic respects it.

### 5.3 the exported `WebUIChartSpec` product

`WebUIChartSpec` is a `.library` product now (a consumer can depend on it
directly; `WebUIChart` re-exports it). `WebUIChart` stays the chart surface.

### 5.4 `wasm-island --shared-module` and `webui-islands.json`

the island plugin accepts `--shared-module <Module>` (repeatable) and reads
`<packageRoot>/webui-islands.json`:

```json
{"schema": 1, "sharedModules": ["MyShared"]}
```

the built-in shared modules are always shared; a declared or flagged module joins
them, and a capability module may not depend on another capability module.
`--all` is the default build (every executable target ending in `Island` or `Bundle`,
sorted — §14); `--product <Product>[=<name>]` narrows and can override the manifest
name; `--sdk <id>`, `--output <path>` and `--no-strip` are unchanged. a consumer
package declares its extra shared modules in `webui-islands.json` or passes the
flag.

## 6. client features & the partitioned engine

the engine is one kernel source (`designer/assets/webui-kernel.js`), served at
`/ui/webui-kernel.js` and the `/ui/webui-engine.js` alias; the flat
`webui-engine.js` and `webui-engine-ext.js` assets are deleted (the extension
route answers 404). the feature modules live in
`designer/assets/engine/features/` (7 live modules — `islands`, `extensions`,
`upload` plus the four deferred live shards `a11y-ext`, `dnd`, `selection`,
`split` — wrapped
in one module envelope), and the runtime shards are served as content-addressed
`GET /__assets/client.<tag>.js` from `ClientAssets.shard(tag:)`.

`designer/assets/client-features.txt` is the single source of truth for which
attribute token belongs to which feature bit. the generated bits live on
`ClientFeatures` (`public struct ClientFeatures: OptionSet, Sendable, Hashable`,
`UInt16`), and `ClientAttribute` exposes one generated value per attribute token
(`ClientAttribute.dropPassthrough`, …) usable through
`.client(_:value:when:)`.

- `AttributeRepresentable.clientFeature: ClientFeatures` is a requirement with
  **no default** — every conformer declares it (a default `.core` would ship a
  page whose module is absent). `Behavior.clientFeature` projects it.
- `DocumentManifest.features` records the harvested feature set
  (`record(feature:)`).
- `ClientBoot.headMarkup(features: ClientFeatures = .core)` writes the feature
  shard before the engine script only when the set carries a bit above `.core`.
- `HTMLDocument` inits take `clientFeatures: ClientFeatures? = nil`.
- `KeyBinding` gains `ignoresEditable: Bool = false`; `Keymap.match(…, editable:)`
  skips an editable target unless the binding opts in, and `Codable` carries it.

behaviour tokens that moved or vanished in the engine split:

- `data-virtual-list` has no engine behaviour and no Swift emitter; the token is still generated in `ClientAttribute`/`client-features.txt` under `a11yExt`.
- `data-webui-save` / `data-webui-open` are evicted from the shipped engine to
  `Sources/WebUIProbe/ProbeAssets.swift` (probe-only assets); nothing in the
  client modules implements them, though both tokens are still classified
  `upload` in `client-features.txt`.
- the no-op `BEHAVIORS` stubs for `data-drop-target`, `data-focus-return` and
  `data-clear-on-submit` are deleted while the attributes remain live in their
  owning modules (`features/dnd.js`, the kernel `designer/assets/webui-kernel.js`
  — `data-clear-on-submit` is server behaviour now, `FormSubmission`).
- `form.composer` Enter-submit is deleted → `data-submit-on-enter`;
  `.tree--interactive [role=treeitem]` is deleted and has no engine replacement;
  the duplicate `data-theme-choice` bridge is deleted (`designer/assets/webui-kernel.js` owns
  it); `workerArmIdle()` → `workerIdle(true)`; the core loads the extension with
  `window.WebUIEngineExt.install()` (no argument — the shard reads
  `window.WebUIEngineHost`) instead of the flat engine's `loadExt`.
- every send goes through one `sendFrame`/`sendMessage` funnel; navigation goes
  through `sendNavigate`; the event delegator carries the multi-event filter and
  `data-drop-passthrough` opt-in.

```swift
enum MigrationNextClientBits {
    static let features: ClientFeatures = [.core, .forms]
    static let attribute: ClientAttribute = .dropPassthrough
}
```

why: a page pays only for the modules its attributes need, and a token's owner
is one declaration instead of a hand list in the engine and the tests.

### 6.1 hardening round 2 (Wave A): the engine cuts

wave A deleted the client machinery the native primitives and the typed server
behaviour replaced. every cut below is gone from the shipped bytes. a
`WebUIWire` behaviour, conformer or attribute named here still exists as
vocabulary (frozen) and still serializes, but no component emits it and no client
JS binds it.

**the kernel is one file.** `designer/assets/webui-kernel.js` is the single
kernel source — the eight `designer/assets/engine/core/*` partials were joined
into it and the partial directory is deleted (WA-20). the generated
`WebUIAssets` enum names the embedded bytes `WebUIAssets.kernel` (with
`kernelGzip` / `kernelBrotli`), replacing `WebUIAssets.engine`. the
`engine` / `engineGzip` / `engineBrotli` statics survive as
`@available(*, deprecated, renamed: …)` aliases for one release; the
`WebUIAssets.engineExt` / `engineExtGzip` / `engineExtBrotli` statics are deleted
with the flat extension asset.

| deleted shard | cut | what replaced it |
|---|---|---|
| `designer/assets/engine/features/anchor.js` | WA-12 | the native css anchor rules in `designer/assets/design-system.css` + the frozen `designer/assets/webui-anchor-fallback.js` driver (`window.WebUIAnchorFallback`) |
| `table.js` + `filter.js` | WA-15 | the typed server behaviour `TableBehaviour` / `FilterPanel` / `BehaviourPatch` (`WebUIServer`) |
| `forms.js` | WA-16 | the typed server behaviour `FormSubmission` / `InlineEditBehaviour` / `AutogrowContract` / `DrawerToggleInvoker` / `DrawerBehaviour` / `SubmitGate` (`WebUIServer`) and native markup |

the four **deferred** live shards (`a11y-ext`, `dnd`, `selection`, `split`) are
not retired: they still ship their fragment (`client-features.txt` annotates them
`# deferred:`) and the wasm `dom_apply` contract is to own their behaviour; the
wasm side is blocked in this release, so the shards still own it. the deleted
rows (`anchor`, `table`, `filter`, `forms`) keep their bit and ship zero bytes.

| retired token | was | now |
|---|---|---|
| `data-open` | the client-owned layer-open marker (`forms.js` flipped it on a drawer, `filter.js` on the combo panel) | no core JS reads it; the frozen anchor fallback is its one remaining writer (`NativePrimitiveAttributes.layerOpen`, fallback-only). a layer's open state is native: `popover` + the `data-popover` server-open marker (`:popover-open` when open) for a popover, `[open]`/`:modal` for a `<dialog data-dialog>` |
| `data-dismiss` | the hand-rolled dismiss stack's affordance marker | retired with the stack (WA-11); the components moved to native `popover`/`<dialog>` (WA-11b). the toast's close control is the one remaining emitter (`data-toast-expire` fires it when the toast declares no close event); elsewhere inert; `.dismissible(layer:focusReturn:)` and the `DismissStack` behaviour stay for a caller's own layer |
| `data-filter-list`, `data-filter-panel`, `data-filter-insert`, `data-filter-template`, `data-filter-clear`, `data-highlight` | the deleted `filter.js` shard's panel vocabulary | the server `FilterPanel` (query, token gate, `highlight`, `insertion`, `openMarker` = `"data-popover"`); `data-highlight` is server-rendered by the page's filter-panel render |
| `data-table-enhance`, `data-table-filter` | the deleted `table.js` shard's enhanced-table markers | the server `TableBehaviour` (a wired `th` click + a wired `input`) |
| `data-drawer-toggle` | the `forms.js` toggle that flipped `data-open` on the drawer root | `DrawerToggleButton` is a native invoker (`commandfor` / `command="show-modal"`), or a wired click with `onOpen:`; `DrawerScrim` carries no marker; `.drawerToggle(_:)` and the `DrawerToggle` behaviour stay as vocabulary |
| `data-autogrow` | the client autogrow binder | the native css hook (`textarea[data-autogrow] { field-sizing: content }`) + the `AutogrowContract.rows(for:minimum:maximum:)` server fallback; no client JS reads it |
| `data-clear-on-submit` | the client clear-on-submit binder | the server `FormSubmission` (`renderedID(_:field:)`, `refocuses(_:)`); `WebUIComposer(clearOnSubmit:)` is the typed door |
| `data-inline-edit` / `data-editing` | the client click-to-edit toggle and its phase marker | the server `InlineEditBehaviour` (`beginEdit()` → `commit(_:)` → `cancel()`, `editingMarker`); `data-editing` is server-rendered and keys the sheet's editing chrome |
| `data-overlay-hover`, `data-overlay-trigger`, `data-overlay-open-class`, `data-submenu-for`, `data-active` | the deleted `anchor.js` overlay binders | stay in the frozen vocabulary and no component emits them: the tooltip is the css `:hover`/`:focus-within` door, a dropdown is the combo's native popover contract (`popovertarget` + a `popover` panel), a `Menu` submenu is fail-closed with one `Logger("webui.menu").warning`. `data-anchor-cursor` (the menu cursor marker) was dropped outright — it was never a `client-features.txt` token and `cursor: true` now emits nothing |
| `data-draft-id`, `data-draft-value` (`DraftIdentity`, `DraftSeed`, `.draft(id:seed:)`) | the deleted draft binder | no-ops: the draft store and the `webui-draft:` key are deleted (WA-13) and the kernel reads neither attribute; the clean morph owns form-state preservation and `.noRestore()` is the opt-out |
| `Island`, `ResizableIsland`, `TypedIsland` (page doors) | the pre-5.0 island mounts | `IslandView<I>` (typed) or `IslandMount` (handle-backed, for a conformance that is wasm-only); both emit the same region markup. the old doors are gone from `Sources/` |

the native primitives that replaced the retired layers: the `data-dialog` bridge
(`WebUILightbox(…, modal: true)`, `Drawer`), the `data-popover` bridge (`Popover`,
an open `Menu`, `WebUICommandPalette`, the `WebUIComboBox` panel, the
`.popover(isPresented:)` modifier), and the anchor capability check plus frozen
fallback. a component call site usually needs no change — only hand-written
`data-*` markup does.

## 7. theming, localization & CSS

### 7.1 `WebUITheme` dual dark selector

`WebUITheme.writeStylesheet(scope: .root, into:)` (and the
`WebUITheme.stylesheet(scope:)` string door, default `scope: .root`) emits both
`:root[data-theme="dark"] { … }` and
`@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { … } }`,
so the framework dark palette applies from the OS preference without an explicit
theme attribute, and an explicit light choice still wins. the `.attribute(id:)`
scope is unchanged (`:root[data-scheme="…"][data-theme="…"]`).

### 7.2 `WebUIDocument(strings:)` binding, scheme, themeMode

`HTMLDocument` gains typed document doors `scheme: String?` (`data-scheme` on
`<html>`), `themeMode: DocumentThemeMode?` (`data-theme`), and the same doors on
`WebUIDocument` (`scheme:`, plus `locale:`/`strings:`/`direction:`). the
`WebUIDocument(strings:locale:direction:)` values are no longer inert: they bind
through `RenderContext.documentLocalized` and `RenderContext.current?.adopt(_:)`,
and `currentStrings` reads that binding first. `WebUIStrings` adds the four
`WebUIThemeToggle` strings (`theme`, `themeSystem`, `themeLight`, `themeDark`).

### 7.3 CSS and shell cleanup

the bottom-sheet `.sheet`/`.sheet-stage` family and the old `SheetClass`
members (`sheetStage`, `sheetPeek`, `sheetHalf`, `sheetFull`, `sheetHandle`,
`sheetTitle`, `sheetContent`, `sheetClose`) are removed; the data-sheet `.sheet`
is the only `.sheet`. the dead legacy `SheetClass` selectors — `avatarBadge`,
`inputClear`, `lightboxCount`, `lightboxImage`, `lightboxNav`, `lightboxNavNext`,
`lightboxNavPrev`, `scrollAreaRow`, `sidebarBadge`, `swatchCheck`,
`swatchSelected`, `timelineContent`, `timelineItem`, `timelineItemCurrent`,
`timelineItemInfo`, `timelineItemSuccess`, `timelineMarker`, `timelineText`,
`toastTimer`, `treeBranch`, `treeChevron`, `treeChevronClosed`, `treeRowDir`,
`treeRowFile`, `treeRowOpen`, `treeSpacer`, `typingDots` — are removed from the
frozen surface (all 0 hits in `designer/assets/design-system.css`). legacy `.kanban__col`/`.kanban__head`/`.kanban__card--active`
duplicates are gone; lightbox `.lightbox__prev`/`__next` are deleted and
`.lightbox__close` is a standalone toolbar tool. the shipped sheet carries a
single authored dark pass (`[data-theme="dark"]` rules) plus a derived
`@media (prefers-color-scheme: dark)` token rule — see §15. showcase/demo chrome
moved to `ShowcaseStyles.sheet` (`@layer host`).

`WebUILightbox` gains `modal: Bool = false` (all three inits) emitting
`.lightbox--modal`; `modal: true` renders a native `<dialog data-dialog>` (§13.3).

## 8. canvas, workspaces & sheet table

- `CanvaRenderer.svg(scene:camera:chrome:palette:accessibilityLabel:) -> UnsafeMarkup`
  is the host SVG sink over the new `SVGContext` (`GraphicsContext`); the
  `accessibilityLabel` defaults to `nil` and adds `role="img" aria-label="…"`.
- `GridClipboard.value(for:)` returns `(.empty, nil)` for an empty field (it was
  `.text("")`), and a blank `SheetSession.pasteTSV(_:)` cell clears the cell
  (the signatures of `pasteTSV(_:)` and `paste(_:format:at:recordingUndo:)` are
  unchanged).
- `FormulaEngine.round(_:digits:)` rounds on the decimal spelling, half away
  from zero, with digits clamped `-12…12`.
- `SheetSession.diagnostics(at: CellAddress? = nil) -> SheetDiagnostics` is the
  read-only diagnostics door (formulas, dirty, populated, chunks, accounted
  bytes, evaluated totals, cycles, frames, error/cyclic cells, dependencies,
  dependents).
- `WebUISheetTable` is the first-party interactive grid over `SheetSession`:
  `init(id:session:rows:columns:selected:)` plus
  `.onSelect(_ handler: SheetCellSelectHandler)`; one root
  `ControlBinding` keyed by `id` decodes a clicked cell's `targetId` into a
  `CellAddress` — no per-cell registration.
- `WebUIPagination`'s root emits `.id(id)` when `id != nil`.
- `WebUICarousel.init(… slides: [any View])` and
  `WebUIMessageScroller.init(… content: [any View])` are deleted; both take
  `[ViewNode]` only. (`WebUITable` keeps erased `rows: [[any View]]` /
  `footer: [any View]?` / `rowDetails`.)
- banded chart x labels are thinned by `ChartSpec`'s `bandedLabelStride` (`Sources/WebUIChartSpec/ChartLayout.swift`) on
  `.x` only.

## 9. new doors to adopt

- **`WebApp` / `@WebSceneBuilder` / `ServiceGroup`.** `public protocol WebApp:
  Sendable` with `init()`, `configuration: WebUIServerConfig`,
  `extraServices: [any Service]`, `maximumGracefulShutdownDuration: Duration`
  (default `.seconds(5)`, must be > `.zero`), `configure(server:) async` and
  `@WebSceneBuilder var body: [WebSceneItem]`. `WebApp.run()` /
  `WebApp.main()` build one `ServiceGroup` with the finite graceful-shutdown
  bound; `WebSceneItem.page(_, _)`, `.stateful(_, _, store:document:)`,
  `.durable` and the rest are the scene cases. `WebApp` replaces a hand-rolled
  NIO pipeline and any `shutdown()` bookkeeping.

```swift,illustrative="a WebApp needs app-specific route/page types; the starter shape is Documentation/GETTING_STARTED.md"
struct MyApp: WebApp {
    var body: [WebSceneItem] {
        WebSceneItem.page(HomePath.self, HomePage.self)
        WebSceneItem.durable
    }
    func configure(server: WebUIServer) async {
        await MyWiring.attach(server)
    }
}
```

- **`HostedDocument` / `SessionPages`.** `SessionPages` owns one store/loop per
  session; `page(_:at:title:requiresRole:document:)` takes a
  `DocumentBuilder? = nil` (`@Sendable (HostedDocument) -> String`; `nil` falls
  back to `plainDocument(title:styleSharding:)`, whose `styleSharding` defaults
  to `.full`). `HostedDocument`
  carries `body`, `renderToken` and `manifest` (no `attributes` field); a
  custom builder reads `doc.manifest.compiledStyles.css` and its islands or the
  page ships without them. `PageActions<State>.handler(_:)` returns an
  `OutcomeHandler` (`.fragments(patch())`).
- **`PeriodicService`.** `public struct PeriodicService: Service, Sendable`,
  `init(every:clock:logger:_:)` with an injectable `PeriodicClock`
  (`ContinuousPeriodicClock` by default) and a precondition `interval > .zero`.

```swift
enum MigrationNextPeriodic {
    static func service() -> PeriodicService {
        PeriodicService(every: .seconds(5)) {
        }
    }
}
```

- **`WebUIJsonTree` per-node toggle.** `init(nodes:id:)` plus
  `.onToggle(_ handler: JsonTreeToggleHandler)` where
  `JsonTreeToggleHandler = @Sendable (ElementRef, String) async throws -> HandlerOutcome`
  (`me` is the tree root, the string the clicked node's derived identity).
  `id:` is required for routing; without it the tree renders statically with
  one warning.
- **`WebUIDropZone.onComplete`.** `onComplete: OutcomeHandler? = nil` (the
  `upload-complete` outcome) and `inputAttributes: [ElementAttribute]`
  (default `[.custom(name: "style", value: "display:none")]`); `UploadZone`
  gains `onCompleteOutcome` on all three inits.
- **`WebUIComposer.clearOnSubmit`.** `clearOnSubmit: Bool = false` on all three
  inits is the server-side clear (WA-16): the submit handler is wrapped, and only a
  `.fragments(...)` answer gets the clear patch appended — a re-render of the form
  with a fresh box identity (`IDToken(seed: "webui-composer-cleared-<base>-<generation>")`,
  a new token per submit) plus `data-focus-on-appear`, so the emptied box is never
  restored and takes focus back. a handler that answers `HandlerOutcome.unchanged`
  keeps the draft (`.unchanged` suppresses the wrapper's post-action); no
  `data-clear-on-submit` marker ships and no client JS clears the box.
- **`WebUIPanel`/`WebUIItem` actions, `WebUIInlineEdit`.** actions are
  `[ViewNode]`; `InlineEditSaveHandler = @Sendable (String) async throws -> HandlerOutcome`.
  `TableSortHandler`, select-all/row/expand handlers, `WebUITree.onToggle` and
  `WebUIPagination.onPageChange`/`onRowsPerPageChange` all return
  `HandlerOutcome`, and a table wires one root `ControlBinding` keyed by `id`
  (the per-row/per-control registrations are gone).

## 10. type & module renames and removals

| retired spelling | 14.0 replacement | why |
|---|---|---|
| `WebUIButton` | `Button` + `.buttonStyle(_:)` + `.controlSize(_:)` | retired component; canonical control is in `WebUI` |
| `WebUIInput` | `TextField` / `SecureField` (stateless or `Binding`) | retired component; the `WebUIHostInput` enum is the unrelated host-call facade |
| `WebUISelect` | `Select` (with `.noRestore(_:)`) | retired component |
| `AppShell` | `WebApp` + `WebUIDocument`/`HTMLDocument` | deleted shell wrapper |
| `WebUIServerAsset` | `WebUIAsset` (`WebUIWire`) | one asset value shared by server, build and document |
| `WebUIPasskey` (module) | `WebUIAuth` (`Sources/WebUIAuth`, `Tests/WebUIAuthTests`, `Sources/WebUIAuth/Assets/passkeys.js`) | the passkey code lives in the auth module; no `WebUIPasskey` product exists |
| `WebUINotificationBell` | `WebUIBell` | the shipped comms type is `WebUIBell` |
| `PasskeyErrorIdentity` | (deleted) `IDToken` passed directly | internal type with no public role |
| `WebUIIslandWire` (module) | `WebUIWire` | the shared wire leaf |
| `WebUIIslandRuntime` (module) | `WebUIClientRuntime` | the WASI harness target |
| `WebUICanvaSync` (module) | `WebUICanvaWorkspace` | the pose codec lives on the workspace's shape record (`CanvaPose`/`CanvaSyncOp`) |
| `WebUIIconTool` (tool) | `WebUITool icons …` | one tool executable owns assets, icons and wasm |
| `WebUISelect`/`AppShell`/`WebUIButton`/`WebUIInput` in prose | the 14.0 spelling above | the doc gate rejects the retired names in living docs |

the retired spellings above are kept out of living documents by the doc gate;
this file is the one owned document allowed to name them.

## 11. tooling, plugins & package shape

`WebUITool` is the one tool executable (`swift run WebUITool assets | icons | wasm`;
the icon subcommands keep generate/lint/list/stats/render-preview under
`icons`). `WebUIIconTool` is gone.

plugin verbs (all command plugins):

| verb | command | what it does |
|---|---|---|
| `dev serve` | `swift package --disable-sandbox plugin dev serve [--port 9123]` | hosts the smoke server on :9123 |
| `dev showcase-serve` | `swift package --disable-sandbox plugin dev showcase-serve [--port 9092]` | hosts the live showcase server on :9092 |
| `dev probe` | `swift package plugin dev probe [port]` | connect-based port check |
| `dev watch` | `swift package --disable-sandbox plugin dev watch [--port N] [--product P] [--dry-run]` | rebuild-and-reload loop |
| `gate smoke` | `swift package --disable-sandbox plugin gate smoke` | served-asset byte integrity + page/CSP/component checks |
| `gate fullstack-smoke` | `swift package --disable-sandbox plugin gate fullstack-smoke` | live WebSocket round-trips via node |
| `gate release` | `swift package --disable-sandbox plugin gate release` | the full release rung list in `.build/release-gate` |
| `showcase` | `swift package plugin showcase --allow-writing-to-package-directory` | regenerates `designer/previews/showcase.html` |
| `budget` | `swift package plugin budget` | fails when a shipped surface exceeds its ceiling |
| `wasm-island` | `swift package --disable-sandbox plugin wasm-island [--all] [--product P[=name]] [--sdk id] [--output path] [--no-strip] [--shared-module M]...` | cross-builds capability islands into `.build/wasm-island-scratch`, gates their shape and copies to `.build/out/...` |

the old flat verbs (`plugin serve`, `plugin smoke`, `plugin fullstack-smoke`,
`plugin probe`) are gone; binds need `--disable-sandbox` because the plugin
sandbox forbids `bind()`.

package shape at this cut: **23 products** (15 library — including
`WebUIChartSpec` — 6 executable, 2 plugin) over **46 targets** (18 regular, 14
executable, 6 test, 1 macro, 7 plugin). the build-tool plugins (`WebUIBuildPlugin`,
`WebUIEmbedPlugin`) run during `swift build`; the generated token/class/scope/
asset files are emitted by the build plugin, so no manual `WebUITool assets`
step is needed.

## 12. the documentation gate

a doc-snippet gate keeps this guide honest: every owned doc's `swift` fences
are extracted by `DocSnippetExtractor` and compiled in an external canary
package, while `DocTruthTests` scans the owned documents for retired spellings
and checks every `/Documentation/*.md` link resolves. `MIGRATION_NEXT.md` is the
only owned doc excluded from the retired-symbol scan, because a migration guide
must name old → new. run the opt-in compile arm with:

```bash
WEBUI_DOC_SNIPPET_GATE=1 WEBUI_EXTERNAL_CANARY=<path-to-external-canary> \
  swift test --filter "DocTruthTests|DocSnippetCompileTests"
```

`swift test` runs in parallel by default and needs no serial flag: the suite is
green under plain parallel `swift test` (the round-2 flake fix — async NIO wire
clients, a monotonic port allocator, bounded socket receives, background process
helpers and thread-cpu-time scaling samples — took it to 5/5 green runs). the one
residual is load-dependent: a timing-ratio assertion in `ArenaDepthTests` and an
occasional `WireSeamTests` failure under extreme parallel load (both re-run
green; neither is a suite dependency).

fence grammar for owned docs: at column 0 only ```` ```swift ```` (a complete
`defaultImports`-prefixed file body that must compile), ```` ```swift,body ````
(a statement list wrapped in a generated enum), or
```` ```swift,illustrative="<reason>" ```` (not compiled, reason mandatory).
any other `swift` info string is a diagnostic; non-`swift` fences are ignored by
the extractor.

## 13. hardening round 2 (Wave B): the SwiftUI-grade core API

round 2 (the 14.0 hardening release, Wave B) closed the remaining ergonomics
gaps on top of the 14.0 cut: a typed style vocabulary, a rendered-body
document seam with a lean `WebUIDocument` and fluent modifiers, native
`<dialog>` modals, layout/component fixes, a composed password ceremony,
sync/realtime seams, and sheet/table/a11y/chart fixes. everything below is
additive unless marked **breaking**. new vocabulary that is host-only sits
behind `#if !hasFeature(Embedded)`, so the wasm island artifacts stay at 0 B
delta.

### 13.1 typed style vocabulary

`StyleDecl` stays a closed sum with no `String` in it (106 cases, 109 public
`static func` factories over 85 names; `MemoryLayout` stride pinned at 24 bytes)
and `CSSProperty` grew from 40 to 60 cases (`cssProperty` stays total).

| door | replaces |
|---|---|
| `CSSColor` (`.token(_:)`, `.hex(_:)`, `.rgba(r:g:b:a:)`, `.mix(space:color:percent:with:)`, `.transparent`, `.inherit`, `.current`) and `HexColor` | `.raw(.color, "var(--…)" / "#…")` strings |
| `GridTemplate.adaptive(minimum:maximum:fill:)` + the `.gridColumns(_:)` alias, `GridTrack`/`GridRepeat` | hand-written `repeat(auto-fit, minmax(…))` strings |
| 13 host-only `ColorToken` roles (`primarySoft`/`primaryStrong`, `successSoft`/`successStrong`, `warningSoft`/`warningStrong`, `dangerSoft`/`dangerStrong`, `infoSoft`/`infoStrong`, `textSecondary`, `white`, `surface`) | hand-built `color-mix()` strings |
| `CSSLength.dvh/.svh/.lvh`, `fontWeight(Int)` (clamped 1…1000), `margin(vertical:horizontal:)`/`padding(vertical:horizontal:)` | `100dvh`, numeric weights, paired shorthands |
| text flow: `wordBreak`, `overflowWrap`, `textOverflow`, `textDecoration`, `whiteSpace`, `lineHeight`, `letterSpacing`, `textTransform` | `.raw(.custom("word-break"), …)` and friends |
| geometry: `aspectRatio(_:)` / `aspectRatio(width:height:)`, `objectFit`, `pointerEvents`, `placeItems`, `resize`, `borderCollapse`, `overflowX`/`overflowY`, `position(.static)` | matching raw declarations |
| borders/outline/effects: `border(_:_:_:)` + the edge form, `borderNone()`, `outline(_:)`, `outlineOffset(_:)`, `shadow(x:y:blur:spread:color:inset:)`, `filter([FilterValue])` / `filter(_:)`, `transition([Transition])`, `backgroundImage(CSSImage)` | raw `border` / `box-shadow` / `filter` / `transition` / `background-image` |
| `.monospacedDigit()` (`View`/`ViewNode`) | `font-variant-numeric: tabular-nums` raw |

```text
// before — nine raw declarations
.styled(Style([
    .raw(.backgroundColor, "var(--color-primary-soft)"),
    .raw(.gridTemplateColumns, "repeat(auto-fit, minmax(260px, 1fr))"),
    .raw(.gap, "var(--space-4)"),
    .raw(.color, "#a5b4fc"),
    .raw(.border, "1px dashed #cbd5e1"),
    .raw(.boxShadow, "0 0 0 1px #000000 inset"),
    .raw(.fontWeight, "600"),
    .raw(.transition, "background-color 200ms ease-in-out"),
    .raw(.filter, "brightness(1.06)"),
]))
```

```swift
struct MigrationNextR2Style: View {
    var body: some View {
        Div { Text("cards") }
            .styled(Style([
                .background(.primarySoft),
                .gridColumns(.adaptive(minimum: 260)),
                .gap(4),
                .color(.hex("#a5b4fc")),
                .border(.px(1), .dashed, .hex("#cbd5e1")),
                .shadow(x: 0, y: 0, blur: 0, spread: 1, color: .hex("#000000"), inset: true),
                .fontWeight(600),
                .transition([Transition(property: .backgroundColor, durationMs: 200, easing: .easeInOut)]),
                .filter(.brightness(1.06)),
            ]))
    }
}
```

`HexColor` is `ExpressibleByStringLiteral` (an invalid *authored* literal traps
when constructed); a runtime string goes through `HexColor(validating:)` and
`.hex(HexColor(validating: text))`. the `shadow(... color: CSSColor)` door
keeps `color:` required and `spread:` defaulted to `0`, so the shorter
`shadow()` overloads stay unambiguous. out-of-range values clamp at the byte
sink (`rgba` channels `0...255`, alpha `0...1`, `color-mix` weight `0...100`, a
negative transition duration `0`), and `aspectRatio` / `adaptive` reject
non-positive inputs. the new `CSSProperty` cases (`transform`, `opacity`,
`background`, plus the text/geometry/border/effect vocabulary) make a
`Transition(property:)` nameable without `.custom`.

### 13.2 document & page authoring

- **lean `WebUIDocument` + fluent modifiers.** the designated init is
  `init(title:runtimeConfig:includeRuntime:body:)`; every other document field
  is a copy-returning modifier: `.theme(_:)`, `.locale(_:strings:direction:)`,
  `.clientFeatures(_:)`, `.stylesheets(_:)`, `.pageScope(_:)`, `.head(_:)`,
  `.head(raw:)`, `.scripts(_:)`, `.contentSecurityPolicy(_:)` (typed) /
  `.contentSecurityPolicy(raw:)`, `.bodyAttributes(_:)`, `.checkClasses(_:)`,
  `.scheme(_:)`, `.themeStylesheet(_:)`, `.devMode(_:)`, `.rawStyles(_:)`,
  `.lang(_:)`, `.dir(_:)`, `.stylesheetURL(_:)`, `.clientMode(_:)`,
  `.contentSecurityPolicyExtras(_:)`, `.contentSecurityPolicyCapabilities(_:)`.
  a second call replaces the first (lists included); `.locale` sets locale,
  strings and direction together. the 26-parameter and `body:` inits remain
  documented forwarding overloads.
- **rendered body.** `WebUIDocument(title:runtimeConfig:includeRuntime:rendered:)`
  takes a `RenderedBody` (bytes plus the `DocumentManifest` the same render
  walk harvested), so a pre-rendered page folds its compiled styles, island
  grants and the `'wasm-unsafe-eval'` policy without a `Raw` seam.
  `RenderedBody` is not a `View`; the scene door is `RenderedSceneDocument` +
  `WebSceneItem.rendered(_:_:store:document:)`. a canvas frame in a body is `CanvaSVG(scene:camera:)`
  (a `View` over `CanvaRenderer.svg`), the typed replacement for
  `Raw(.trusted(board()))`.
- **`clientFeatures`.** `WebUIDocument.clientFeatures(_:)` (and
  `HTMLDocument(clientFeatures:)`) declares the client shard bits explicitly;
  the declared set unions with the features the body walk harvests.
- **seeded pages and the principal.** `StatefulPage.initialState(for: PageSeed)`
  receives `sessionKey`, `identityID` and `roles` (the host seeds from
  `PageSeed(from: AuthContext)`); `StatefulPage.localization(for:)` returns the
  `WebUILocalization?` the loop installs **before** the body renders, so the
  first render already speaks the locale. a view reads
  `@Environment(\.principal)` (`PagePrincipal`, anonymous outside a pass); the
  same value rides `RenderContext.principal` for code that renders outside a
  view.
- **the page region wraps every stateful body.** the loop wraps each stateful
  body in `Div(id: WebUIServer.pageRegion)` unless the page already renders the
  region, so a `.refresh` becomes a page-region patch; a custom document
  builder must not wrap the body a second time
  (`strippingDuplicatePageRegion` collapses a direct duplicate).
- **the theme attributes split.** `data-theme` on `<html>` is now the
  *resolved* theme (`light` or `dark`), while `data-theme-mode` carries the
  stored preference (`light`, `dark` or `system`). the core theme driver reads
  the `webui-theme` local-storage preference first, then a server-rendered
  `data-theme-mode` (falling back to the legacy `data-theme`), resolves
  `system` against `prefers-color-scheme`, and reflects both attributes; a
  server-rendered `data-theme="dark"`/`"light"` still resolves as that mode.
  `[data-theme-choice]` controls (`WebUIThemeToggle`) drive the preference, and
  the sheet's dark component rules are keyed on `[data-theme="dark"]` only — the
  `@media (prefers-color-scheme: dark)` block carries the derived token rule
  alone (§15).

```text
// before — 26-parameter document + a Raw seam over a finished body
WebUIDocument(
    title: "Runbooks",
    body: { Raw(.trusted(hosted.body)) },
    rawStyles: [hosted.manifest.compiledStyles.css],
    contentSecurityPolicyCapabilities: [.wasm],
    includeRuntime: true,
    runtimeConfig: runtime
)
```

```swift
struct MigrationNextR2DocumentBody: View {
    var body: some View {
        VStack(spacing: 4) {
            Heading("Runbooks", level: .h1)
            Text("hello")
        }
    }
}

enum MigrationNextR2Document {
    static func lean(runtime: RuntimeConfig) -> WebUIDocument {
        WebUIDocument(title: "Runbooks", runtimeConfig: runtime) {
            MigrationNextR2DocumentBody()
        }
        .clientFeatures([.forms, .upload])
        .locale("fr", direction: .ltr)
        .theme(.standard)
        .contentSecurityPolicyCapabilities([.wasm])
    }

    static func rendered(_ body: RenderedBody) -> WebUIDocument {
        WebUIDocument(title: "Runbooks", rendered: body)
    }
}
```

```swift
struct MigrationNextR2PrincipalBadge: View {
    @Environment(\.principal) var principal

    var body: some View {
        Text(principal.identityID ?? "guest")
    }
}

struct MigrationNextR2SeededPage: StatefulPage {
    struct State: Sendable {
        var identityID: String?
        var isAdmin: Bool
    }

    typealias Body = MigrationNextR2PrincipalBadge

    func initialState() -> State { State(identityID: nil, isAdmin: false) }

    func initialState(for seed: PageSeed) -> State {
        State(identityID: seed.identityID, isAdmin: seed.roles.contains("admin"))
    }

    func localization(for state: State) -> WebUILocalization? {
        WebUILocalization(locale: state.isAdmin ? "en" : "fr")
    }

    func body(_ state: State) -> MigrationNextR2PrincipalBadge {
        MigrationNextR2PrincipalBadge()
    }
}
```

### 13.3 components, forms & realtime

- **native `<dialog>` lightbox.** `WebUILightbox(..., modal: true)` renders
  `<dialog class="lightbox lightbox--modal" data-dialog aria-label="…">`: the
  browser supplies the dialog role, aria-modal, Escape, focus containment,
  inert background and `::backdrop`, and the core `data-dialog` driver calls
  `showModal()`, closes on a backdrop click and dispatches the declared event
  (`targetId = "<id>-close"`). the accessible name resolves `label` →
  `caption` → `WebUIStrings.imageViewer`. `modal: false` keeps the
  `<div role="dialog" aria-modal="true">` bytes.
- **composer enter-sends.** `WebUIComposer(..., submitOnEnter:)` takes a
  `SubmitOnEnterMode?`: `.legacy` (bare `data-submit-on-enter`), `.plain`
  (`data-submit-on-enter="plain"`: Enter sends, Shift+Enter newlines), `.meta`
  (Meta/Ctrl+Enter sends); `nil` ships nothing.
- **toast ttl and placement.** `WebUIToast(..., expiresAfter: Duration? = nil)`
  emits `data-toast-expire="<ms>"` on the root; `WebUIToastStack(placement: ToastPlacement = .topTrailing)`
  pins the stack to a corner above the page (`.topLeading` / `.topTrailing` /
  `.bottomLeading` / `.bottomTrailing` / `.inline`) and the sheet makes the
  stack click-through (`pointer-events: none`). **breaking:** the default
  placement is `.topTrailing`, so a pre-existing `WebUIToastStack { }` call site
  now renders fixed to the top-right corner instead of in flow; pass
  `placement: .inline` to keep the in-flow layout. `WebUIToast.milliseconds` is
  now package (it was never public) — the public door is the `Duration?` parameter.
- **command palette.** palette rows carry `role="option"` +
  `data-key-activate`, the results list `role="listbox" data-roving` (WA-15
  retired the filter shard and its `data-filter-list`/`data-filter-panel`
  markers), the input `aria-label` + `data-focus-on-appear`; Enter now selects the
  focused (or first visible) row in both engines.
- **layout.** `VStack`'s `alignment` **defaults to `.stretch`**
  (`HorizontalAlignment.stretch` is new), so a grid placed in a `VStack` fills
  the column; pass `alignment: .leading` for a text column that used to
  shrink-wrap. `HStack(wraps: true)` adds `flex-wrap`.
  `WebUISplitView(presentation:)` takes `SplitPresentation` (`.card` default,
  `.workspace` = no border/radius, flex fill, stacks below `48rem`).
  `WebUIKanban` is an auto-fit grid whose columns and cards take ids and whose
  `.onReorder(_:)` (`ReorderHandler = @Sendable (ElementRef, WebUIKanban.Order) async throws -> HandlerOutcome`)
  receives the new `Order { columns, cards }` (decoded from the `reorder`
  event or built directly). **breaking:** `WebUIGantt.Bar(start:span:)` is now
  percent of the track (`0...100`), not arbitrary units.
- **drop-zone intake.** `WebUIDropZone(id:)` now always reaches the zone (root
  `id="<id>"` and the component id), with `onComplete:` routing
  `upload-complete` under it; `onComplete: OutcomeHandler?` and
  `inputAttributes:` are new doors. `Route.dropZone(_:into:policy:)` is the
  streaming intake behind it: `UploadPolicy` (`maxBytes`,
  `allowedContentTypes` / typed `allowedMIMETypes`, `requireSameOrigin`,
  `pathRule: .relativeFilename` /
  `.under(prefix:)`) validates origin and path, streams the body while hashing
  SHA-256, and answers an `UploadReceipt { ok, path, name, bytes, sha256 }`
  JSON (or a refusal JSON with `400`/`403`/`413`/`415`/`500`).
- **labeled fields and selects.** `LabeledField` wraps its label + control in
  the sheet's `div class="field"` column (`stacked: Bool = true`;
  `stacked: false` keeps the flat siblings), and `LabeledField(_:field:)` takes
  the field's identity. `Select(field:options:selected:)` and `Input(field)`
  pair with a `FormField`'s minted `idToken` and wire `name`; `Select` gains
  `noRestore: Bool = false` and `.noRestore(_ active: Bool = true)`.
  `WebUIInlineEdit`'s editing input carries the derived `name` (and id).
- **passkey autofill.** `PasskeyAutofill` is one `<div class="passkey-autofill">`
  root (it was four sibling roots), with `class:` and `testHook:` (an
  `any TestHook`); the label/input pair still shares a declaration-site id.
- **composed login ceremony.** `PasswordLoginCeremony` (`WebUIHost`) owns the
  three routes: `routes(login:)` returns `GET login` (60/min mint throttle →
  reserve a single-use token under a per-render key → render), `POST login`
  (validate CSRF → consume before the KDF → 20/min per-account throttle → dummy
  verify on an unknown user at the strongest account parameters → verify → mint
  session → `303` + httpOnly cookie; a failure re-renders with a fresh reserved
  token; `429` + `Retry-After`), and `POST logout` (validate CSRF →
  `host.signOut`). `init(accounts:verifier:store:resolver:host:csrfSecret:loginPath:logoutPath:sessionLifetime:)`
  defaults `loginPath` `/login`, `logoutPath` `/logout` and the lifetime to
  8 hours; `logoutToken()` mints a page's sign-out token. `csrfSecret` is
  `private` — pass it to the init, do not read it back.
- **per-session fan-out.** `SessionPages.refreshAll() async -> [(SessionKey, [FragmentUpdate])]`
  re-renders every live loop against its own store/router/baseline;
  `AuthenticatedHostService.refreshAllSessions()` pushes each session's diff
  only to that session's sockets.
- **page routes set headers and cookies.** both `Route.page` overloads take
  `headers: [String: String] = [:]` and
  `cookies: @Sendable (HTTPRequest) -> [HTTPCookie] = { _ in [] }`.
- **dynamic cadence.** `PeriodicService(interval next: @escaping @Sendable () async -> Duration, _ body:)`
  asks `next()` before every sleep (a non-positive answer floors to `1 ms`);
  `interval` reads `.zero` on that door. the fixed `every:` init is unchanged.
- **idle patching.** `StatefulPageSession.patchWhenIdle(in:) async -> PagePatch?`
  suspends on a waiter until the in-flight render releases; the 8×
  `Task.yield()` retry loop, the `.retry` case and the retry-exhausted warning
  are deleted.
- **stamps, forms, bindings, buttons.** `HLC.next(peer:now:) -> HLC` steps a
  stamp against wall-clock seconds (`epoch = max(now, epoch)`; counter bumped
  on the same epoch, else `0`; peer set). `FormValues` moved to `WebUIWire`
  (with its typed `FormField` subscript) — `import WebUI` suffices, no
  `import WebUIServer`. `Binding.mutate(_:)` mutates in place.
  `buttonStyle(_: ButtonStyleToken)` on `View`/`ViewNode` makes a ternary infer
  (`active ? .primary : .secondary`), and `ButtonStyleToken.when(_:else:)`
  spells the conditional.
- **core kernel hooks.** `data-dialog`, `data-dialog-close`,
  `data-key-activate`, `data-toast-expire`, `data-reorder`,
  `data-focus-on-appear` and `data-submit-on-enter` are classified `core` in
  `client-features.txt` — the frozen kernel carries them, so a page using them
  needs no feature bit. `data-no-restore` remains the form-restore opt-out.

```text
// before — a non-modal div dialog, a lightbox__counter override, dead palette
// Enter, a toast with no ttl, a composer with no enter-sends param
WebUILightbox(image: shot, caption: "Shot", count: "1 / 9", id: "lightbox")
WebUIToast(tone: .success, message: "Saved")
```

```swift,body
let lightbox = WebUILightbox(
    image: "/media/shot.png",
    caption: "Shot",
    count: "1 / 9",
    modal: true,
    id: "lightbox"
)
let composer = WebUIComposer(
    placeholder: "Message",
    inputID: "chat-input",
    id: "chat-bar",
    onSubmit: { _ in .refresh },
    submitOnEnter: .plain
)
let toasts = WebUIToastStack(placement: .bottomTrailing) {
    WebUIToast(tone: .success, message: "Saved", expiresAfter: .seconds(4))
}
```

```text
// before — VStack shrink-wrapped grids, SplitView needed CSS overrides, the app
// converted Gantt days to px, kanban reorder was hand-wired
```

```swift,body
let column = VStack(alignment: .leading, spacing: 2) {
    Heading("Runbooks", level: .h2)
    Text("line one")
}
let grid = VStack(spacing: 3) {
    Div { Text("cards") }
        .styled(Style([.display(.grid), .gridColumns(.adaptive(minimum: 260)), .gap(4)]))
}
let row = HStack(spacing: 2, wraps: true) {
    Text("a")
    Text("b")
}
let split = WebUISplitView(presentation: .workspace) {
    Text("list")
} trailing: {
    Text("detail")
}
let gantt = WebUIGantt(rows: [
    WebUIGantt.Row("Design", bars: [WebUIGantt.Bar("wireframes", start: 10, span: 25)]),
])
let board = WebUIKanban(columns: [
    WebUIKanban.Column("Todo", cards: [WebUIKanban.Card("Wireframes", id: "t1")]),
    WebUIKanban.Column("Done", cards: []),
], id: "sprint-board")
    .onReorder { _, order in
        _ = order.columns
        return .refresh
    }
```

```swift,body
let email = FormField<String>("email")
let role = FormField<String>("role")
let fields = VStack(spacing: 3) {
    LabeledField("Email", field: email) {
        Input(email)
    }
    LabeledField("Role", field: role) {
        Select(field: role, options: [
            SelectOption(value: "member", label: "Member"),
            SelectOption(value: "admin", label: "Admin"),
        ], selected: "member")
            .noRestore()
    }
}
```

```swift
import Foundation

enum MigrationNextR2Upload {
    static let policy = UploadPolicy(
        maxBytes: 8 << 20,
        allowedMIMETypes: [.pdf, .png],
        requireSameOrigin: true,
        pathRule: .under(prefix: "compliance/")
    )

    static func route(root: URL) -> Route {
        Route.dropZone(PathPattern("/upload"), into: root, policy: policy)
    }

    static func zone() -> WebUIDropZone {
        WebUIDropZone(
            "Upload evidence",
            hint: "PDF or PNG",
            route: "/upload",
            id: "compliance-upload",
            onComplete: { _ in .refresh }
        )
    }
}
```

```swift
struct MigrationNextR2LoginView: View {
    let error: String?
    let csrfToken: String

    var body: some View {
        VStack(spacing: 3) {
            if let error { Text(error) }
            Form(action: "/login", method: .post) {
                Input(name: "_csrf", type: .hidden, value: csrfToken)
                Input(name: "username")
                Input(name: "password", type: .password)
                Button("Sign in", type: .submit)
            }
        }
    }
}

enum MigrationNextR2Ceremony {
    static func routes(ceremony: PasswordLoginCeremony) -> [Route] {
        ceremony.routes { error, csrfToken in
            MigrationNextR2LoginView(error: error, csrfToken: csrfToken)
        }
    }
}
```

```swift,body
let active = true
let save = Button("Save", id: "save", type: .button)
    .buttonStyle(active ? .primary : .secondary)
let style = ButtonStyleToken.primary.when(active, else: .secondary)

let stamp = HLC(epochSeconds: 1_000, counter: 0, peerID: 1).next(peer: 1, now: 1_000)
let counter = Binding(get: { 1 }, set: { _ in })
counter.mutate { $0 += 1 }

let periodic = PeriodicService(interval: { .milliseconds(250) }) {
    // poll a source whose cadence changes at runtime
}
_ = (style, stamp, periodic, save)
```

### 13.4 data, a11y, charts & warnings

- **`WebUISheetTable` cell regions + accessible name.** the table is a typed
  `role="grid"` (`.role(.grid)`), rows carry `aria-rowindex`
  (`.aria([.rowindex(row + 1)])`), cells `role="gridcell"` with
  `aria-selected`; when an `onSelect` handler is attached every `<td>` is a
  token region (`IDToken(seed: id).child("cell").child(row).child(column)`) and
  the closure decodes `event.targetID` through a render-time
  `[String: CellAddress]` map — a selection move patches two cells (~205 B on a
  14×6 sheet vs ~8.5 KB for the whole table). `label: String? = nil` adds an
  `aria-label` to the `<table>`. `WebUIDataSheet` keeps `data-ref` and the
  single root region only (no per-cell token ids).
- **`WebUITable` keyboard + label + intersection.** sortable header spans and
  checkbox spans add `data-key-activate` (Enter/Space takes the click path),
  the select-all `aria-checked` is the **intersection** of `selectedRows` with
  `rowIds` (`true` / `false` / `mixed`; an empty `rowIds` reads `false`), and
  `label: String? = nil` adds `aria-label` to the `<table>`.
- **typed aria additions (host-only).** `AriaRole` gains `columnheader`,
  `grid`, `gridcell`, `row`, `rowheader`; `Aria` gains `.rowindex(Int)` and
  `.colindex(Int)`. `AttributeByteSinkTests` pins `AriaRole.allCases.count == 35`.
- **audit a view.** `A11yAudit.audit(_ view: some View)` renders the view
  through the arena walk with a fresh manifest and runs the six rules (no
  `.markup.html` needed, no lost-styled-class report for arena-backed
  content); `A11yAudit.audit(_ node: ViewNode)` does the same for a
  materialized node; `View.a11yAudit()` is the convenience.
- **named landmarks by default.** `WebUIPanel` emits `<section aria-label="…">`
  from a non-empty title; `WebUICard` is a `<section>` when titled and a `<div>`
  otherwise; `WebUISidebar` is a `<nav>`.
- **`WebUIAppShell`.** `WebUIAppShell(_ brand:navigation:header:footer:content:)`
  renders `<div class="app-shell">` > `<a class="skip-link" href="#main">`
  (first focusable, hidden until `:focus`) > `<header class="app-shell__header">`
  with brand, the `header:` slot (tagline, theme toggle, locale switch), and
  `<nav class="app-shell__nav" aria-label="…">` only when non-empty >
  `<main id="main" class="app-shell__main" tabindex="-1">` >
  `<footer class="app-shell__footer">` only when non-empty. localized strings:
  `WebUIStrings.skipToContent`, `.primaryNavigation`.
- **charts.** `ChartSpec`'s `bandedLabelStride` (`ChartLayout.swift`) takes
  `max(requestedStride, collisionStride)` — a `tickCount` thins further but
  never bypasses collision thinning. `ChartValueFormat.automatic` compacts
  above `9,999` (`10k`, `124.8k`, `1M`, `1B`) while keeping exact integers
  below. new tokens `--color-success-on-accent` / `--color-danger-on-accent`
  and `.stat-card--accent .delta--up/.delta--down` keep the accent-card delta
  readable (measured on the indigo gradient: 8.91:1 / 6.16:1 for up and
  7.90:1 / 5.46:1 for down; every stop clears AA, the 900 stop clears 7:1).
- **warnings.** the lost-styled-class report is manifest-aware — a token the
  same render pass harvested (or a declared sheet class) never warns; a raw
  render naming an undeclared `w-…` still warns once.

```text
// before — one whole-table region per selection move, no grid roles or
// accessible name, no keyboard path on a sortable header, select-all counted
// every selected id, the audit took rendered html, landmarks hand-built
WebUISheetTable(id: "ledger", session: session, rows: 0..<10, columns: 0..<6)
    .onSelect { _, address in … }
WebUITable<String>(headers: ["Name", "Status"], rows: [[Text("run-17"), Text("green")]])
let report = A11yAudit.audit(page.markup.html)
```

```swift
enum MigrationNextR2Grid {
    static func sheet(_ session: SheetSession) -> some View {
        WebUISheetTable(
            id: "ledger",
            session: session,
            rows: 0..<10,
            columns: 0..<6,
            label: "Ledger grid"
        )
        .onSelect { _, address in
            _ = address
            return .refresh
        }
    }
}

struct MigrationNextR2Table: View {
    var body: some View {
        WebUITable<String>(
            headers: ["Name", "Status"],
            rows: [[Text("run-17"), Text("green")]],
            label: "Runs"
        )
    }
}
```

```swift,body
let findings = A11yAudit.audit(Text("hello"))
let clean = A11yAudit.audit(Text("hello")).isEmpty
let named = Div { Text("content") }
    .role(.grid)
    .aria([.rowindex(1)])
_ = (findings, clean, named)
```

```swift
struct MigrationNextR2Shell: View {
    var body: some View {
        WebUIAppShell("Acme", navigation: {
            Link("Home", href: "/")
            Link("Docs", href: "/docs")
        }, header: {
            WebUIThemeToggle()
        }) {
            VStack(spacing: 3) {
                Heading("Runbooks", level: .h1)
                Text("hello")
            }
        }
    }
}
```

## 14. hardening round 2 (Wave C): per-island → app bundle

round 2's wave C adds **app bundles**: one executable product, one `.wasm`, one fetch,
one instantiation, one linear memory, N capability members. per-island mode is
unchanged and stays valid — no existing island target, `IslandView`, `WebUIIslandAssets`
or `RuntimeConfig.islandURLs` call site changes — so this section is a migration an
app with several islands *may* take, not a break. the full contract is
`Documentation/ISLANDS.md` §12.

### 14.1 four products + four entry files → one `@main` bundle

before — one product and one `Main.swift` per island, one artifact each, and the
product-name ↔ `Island.name` agreement rule:

```swift,illustrative="before — one product and Main.swift per island; the package manifest is not shown"
// Sources/SpecBeamCurveIsland/Main.swift
import WebUIClientRuntime
import SpecCapabilities

@main
struct SpecBeamCurveIsland {
	static func main() { IslandEntry.run(BeamCurveIsland.self) }
}
// … three more targets: SpecLoadStepIsland, SpecSectionSpecIsland, SpecChartIsland
```

```swift,illustrative="before — Package.swift target manifest fragment: one executable target per island"
.executableTarget(
	name: "SpecBeamCurveIsland",
	dependencies: [
		.product(name: "WebUIClientRuntime", package: "no-webui"),
		"SpecCapabilities",
	]
),
// … plus SpecLoadStepIsland, SpecSectionSpecIsland, SpecChartIsland
```

after — one type in one file, no per-island `Main.swift` and no `main.swift` at all:

```swift,illustrative="after — one @main IslandBundle lists the island types; no main.swift"
// Sources/SpecAppBundle/SpecAppBundle.swift — the whole client side
import WebUIClientRuntime
import SpecCapabilities
import WebUIChartSpec

@main
struct SpecAppBundle: IslandBundle {
	static var islands: IslandList {
		BeamCurveIsland.self
		LoadStepIsland.self
		SectionSpecIsland.self
		ChartIsland.self
	}
}
```

```swift,illustrative="after — Package.swift target manifest fragment: one bundle executable target"
.executableTarget(
	name: "SpecAppBundle",
	dependencies: [
		.product(name: "WebUIClientRuntime", package: "no-webui"),
		"SpecCapabilities",
		.product(name: "WebUIChartSpec", package: "no-webui"),
	]
),
```

- the bundle target's name ends in `Bundle`, so `wasm-island` discovers it beside the
  `*Island` targets; `@main` works with no `main.swift` because the `IslandBundle`
  extension supplies `static func main()` (`IslandEntry.run(Self.self)`).
- a bundle may list `Island` and `InteractiveIsland` members (both the `Input ==
  String` doors) and `ClientFeature` members (§14.3). the page mount
  (`IslandView(Type.self, input:)`), the emitted region markup, `WebUIIslandAssets.all`
  / `.urls` and `RuntimeConfig.islandURLs` are unchanged — the host keeps its two
  lines.
- the name agreement rule moves: the plugin derives the **bundle** name from the product
  (`SpecAppBundle` → `spec-app`, or `--product SpecAppBundle=<name>`), and each
  member's name is its own `static let name = "…"` literal — the build-time name audit
  refuses a computed `static var name`, a non-literal expression or a duplicate. a
  single-island product keeps the product-name derivation it had.
- **`Island.argsStyle`:** a member whose `data-webui-args` object is the payload itself
  (the validate-style structured payload) adds `static let argsStyle: IslandArgsStyle =
  .wholeArgs` beside `static let name`; `.envelope` is the default and needs nothing. a
  single-island product keeps `IslandEntry.runArgs`.
- an `InteractiveIsland` keeps its `State`/`reduce` and its own per-region table;
  nothing about interactive authoring moves.

### 14.2 manifest and build changes

- `wasm-island --all` now discovers `*Bundle` targets too and builds one artifact per
  bundle (`-DWEBUI_BUNDLE`, plus `-DWEBUI_CLIENT_ABI` when the union grant is non-empty
  and `-DWEBUI_CLIENT_WORKER` when any member grants `.worker`), in its own scratch
  shape `.build/wasm-island-scratch/<sdk>/bundle`.
- `IslandsManifest.json` is **schema 2**: `bundles: [{name, product, artifact, bytes,
  sha256, gzip, gzipBytes, gzipSha256, exports, sdk, stripped, members}]` beside
  `islands`. the reader accepts schema 1 and 2; the writer always writes `bundles` (`[]`
  when there is no bundle target). one name owns one route across `islands ∪ members`.
- `--bundle` runs only the bundles, `--no-bundles` runs only the islands; `--product
  <Product>` accepts either kind; `--product <Product>=<name>` overrides the manifest
  name.
- the audits follow the bundle: graph r2′ requires every module in the bundle's closure
  to declare an `Island`/`InteractiveIsland`/`ClientFeature` (else declare it shared via
  `webui-islands.json` / `--shared-module`), the symbol audit's owner set is the bundle
  closure, the export audit requires `wire (5) ∪ abiSurface(union grant) ∪
  {webui_bundle_info}` exactly (no custom `@_expose`), the import audit checks every
  `webui_*` import against the union grant, and the name audit records `members`.
- the generated `WebUIIslandAssets` gains one row per bundle member: the member name
  maps to the bundle's hashed route (`urls`), its `asset` is the bundle's shared
  `WebUIAsset`, and `aliasPath` is the bundle's alias. `all` lists each artifact's
  hashed+alias pair once. a manifest with `bundles: []` emits the legacy table.
- `swift package plugin budget` judges a bundle by floor + allowance over its deduped
  member capability modules (the bundle's own glue module is excluded); a fixture bundle
  whose members dedupe to the fixtures module carries an `islandCeilings` override. the
  single-bundle ceiling caps every Bundle artifact at 1,346,331 B beside its per-artifact
  pin, and a consumer bundle whose closure links a module the built-in allowance table
  does not name declares that module's allowance under `webui-islands.json` `allowances`
  (`{"schema": 1, "allowances": {"SpecCapabilities": <pin>}}`) — see `Documentation/ISLANDS.md` §12.7.
  `swift package --disable-sandbox plugin gate smoke` now checks the smoke bundle's
  alias and hashed route, and `node designer/bundle-probe.mjs` is the dual-engine gate
  (one fetch/one instance, memory ceiling, N regions, dispatch, missing-capability
  unmapped, trap recovery/quarantine, per-island preserved).
- **the shadow rule.** a repo may keep the standalone islands beside the bundle: the
  writer omits a standalone `islands[]` entry whose name a bundle member owns (the
  bundle member wins the name and the route), while `--all` still builds and audits
  every island product. the reader stays strict — a hand-written manifest carrying both
  is refused.
- **the proof in this repo.** `WebUISmokeBundle` (one file, no `main.swift`) hosts
  `CounterIsland`, `WidthProbeIsland`, `ValidateIsland` and `SmokeDomActionFeature`:
  its island members shadow those three standalone names, leaving 5 islands + 1
  bundle (`smoke`) in the shipped manifest while all 8 island products still build
  as the per-island regression surface.

### 14.3 client features (new) — `ClientFeature` and `dom_apply`

a bundle may also list a `ClientFeature` — a member with no region, addressed by
`webui_event(channel, ptr, len)` / `webui_frame(now)` and returning a `FeatureOutcome`
(`.handled`, `.ops([DOMApplyOp])`, or `.reply([UInt8])`); a feature's `render` is never
called. it is additive — no island declaration changes. channels are a typed
vocabulary: `static var channels: [FeatureChannel]` defaults to `[]`, and the builder
binds a `.domOps` feature with no channels to `FeatureChannel.domAction` (16) — the
channel the engine delivers every `data-island-action` dispatch on to the region's
module after the island dispatch (the `{region, action, value}` request json;
`event.text` decodes it, `event.featureChannel` types the channel). a feature that
needs another channel declares it explicitly (`static let channels: [FeatureChannel] =
[.custom(40)]` or `.domAction`); the engine produces `.domAction` and the link-sink
channels (9/10/11/12), while a `custom` channel must be driven through the client ABI.
the loader also fires one `webui_frame(now)` tick at mount for a bundle with feature
channels; further ticks call `WebUICore.requestFrame()` / `HostSink.requestFrame()`.
declare `capabilities: [.domOps]` if it emits `dom_apply` (`.ops` stays version-1: a v2
opcode answers `0`), and keep `static let name = "…"` literal for the name audit. a new
client behaviour inside a bundle costs its own code only. see `Documentation/ISLANDS.md`
§12.6.

## 15. hardening round 2 (Wave D): the css pass

wave D changed how the shipped sheet's bytes are produced; no Swift API was
removed and the cascade is the same. three cuts matter to a caller who read the
sheet or called `minifyCSS`:

- **`minifyCSS` is a real minifier now (D-C2).** it was a comment stripper that
  trimmed lines; it is a single-pass byte scanner that drops `/* */` comments,
  collapses every whitespace run to one space, drops the whitespace the grammar
  makes insignificant (around `{ } ; , > + ~`, before `)` / after `(`, after a
  declaration's `:` inside a declaration block only — a descendant-combinator
  space before a pseudo-class survives — and around `!` of `!important`), and
  strips a declaration block's final `;`. the exceptions it preserves (token
  boundaries — a prelude's internal spacing collapses): quoted
  strings and unquoted `url(…)` bytes, a custom property's value token spacing
  (`--foo: 1px 2px`), the spaces `calc()`/`min()`/`max()`/`clamp()` require around
  `+`/`-`, `var(--x)`, attribute selectors, `@supports` and `@keyframes` preludes,
  escapes, and the `@layer` comma list (the cascade probes read it literally). it
  is pure, deterministic and idempotent, and a page's inline `<style>` writer
  shares the same `package` byte door (`minifyCSSBytes`). code that parsed the old
  output expecting one declaration per line or a trailing `;` must not. the served
  sheet is 253,515 raw bytes after the pass.
- **one authored dark pass; the `@media` block carries the token rule only
  (D-C3, D-C3-fix).** the working sheet authors the explicit `[data-theme="dark"]`
  rules once — the `:root[data-theme="dark"]` token block and every component
  override re-keyed under `[data-theme="dark"]` — plus a stub
  `@media (prefers-color-scheme: dark)` block. the build derives the media
  block's one rule (`:root:not([data-theme="light"])` = the dark token
  declarations plus `color-scheme: dark`) from the authored token block with the
  package `WebUIWire.expandDarkThemeRules`. the 56 media component mirrors are not
  shipped: a page with the runtime resolves dark through the explicit attribute
  (its pre-paint prelude sets `data-theme`) and gets the whole dark pass, while an
  `includeRuntime: false` page under OS dark gets the dark tokens alone —
  token-driven colours resolve dark-correct, the non-token component tweaks are
  absent. a rule added inside the stub media block is not derived and ships as
  written.
- **sheet sharding (`StyleSharding`, D-C4) and the server-side guard (D-C5).**
  `WebUIDocument.styleSharding(_:declaring:)`
  takes `.full` (the default on every init) or `.automatic`; `.automatic` prunes
  the sheet to the classes the rendered body declares, the engine vocabulary, the
  flat runtime-state classes and the keyed runtime families whose witness the body
  declared, and links that content-addressed shard alone
  (`DesignSystemAssets.stylesheetURL(declaring:)`, memoised per declared class
  set; an empty declaration still prunes to the structural + engine + flat
  runtime-state rules rather than the full sheet). `declaring:` (defaulted `[]`)
  names design-system classes a fragment branch can put on screen without them
  appearing in the first paint — a dialog pane (`modal`, `modal__header`,
  `modal__body`), a drawer, a command palette, an accordion body; existing
  `.styleSharding(.automatic)` call sites compile unchanged. the typed
  `declaring:` overload takes any `Sequence` of `SheetClassToken` (the generated
  `SheetClass` vocabulary, e.g. `[SheetClass.modal, SheetClass.modalHeader]`) and
  forwards to the same prune, so a misspelt class is a compile error.
  `DesignSystemAssets.Sheet` carries the shard
  record (`tag`, `name`, `css`, `gzip`, `brotli`, `url`, `classes: Set<String>`,
  `fallbackURL`), and `DesignSystemAssets.sheet(tag:)` answers the registry for a
  `/__assets/css.<tag>` request (`nil` → the full sheet). the server records the
  shard a render session's document linked; on the first fragment naming a class
  the shard cannot style that the full sheet can, it inserts one
  `<link rel="stylesheet" href="<Sheet.fallbackURL>" data-webui-shard-fallback>`
  as the first child of the fragment's root, once per session (a clean journey
  ships zero fallbacks; a full-sheet page is never guarded). the kernel's
  fragment sanitizer admits the guard's link: a `<link>` passes only with
  `rel="stylesheet"` and a content-addressed `/__assets/css.<sha256>` href, and
  every other `<link>` stays refused. the hosted-page default builder
  `SessionPages.plainDocument(title:styleSharding:)` takes `styleSharding: StyleSharding = .full`,
  so a hosted page can opt into `.automatic` without an app-written builder.
- **class-exact reachability and the explicit runtime-state table (D-FIX-H2).**
  `CSSRulePruner`'s `Reachability` stops closing over the BEM family stem: a
  declared class reaches the rules that name it and nothing else (no `__` or `--`
  closure), so a shard is class-exact — `.card` used keeps the `.card` rules,
  `.card__title` only when declared or in the runtime-state table. the classes
  the framework applies after the first paint are now listed explicitly:
  `DesignSystemAssets.runtimeStateClasses` (17 flat tokens — `tr--selected`,
  `tr--expanded`, the `empty-state` family `empty-state`/`__icon`/`__title`/
  `__message`, `fill-slot`, `icon`, the `typing` family `typing`/`typing--inline`/
  `typing__dot`, the `validation` family `validation`/`--success`/`--warning`/
  `--error`/`__icon`/`__text`) and `runtimeFamilyClasses` (keyed on the declared
  witness: `table`/`table__row` → the table's row state, detail, expand/select
  siblings and empty-row family; `avatar-stack` → the overlapping avatar roster).
  one internal derivation (`usedClasses(declaring:)`) feeds the memo key and the
  prune. the representative blocks-dashboard `.automatic` shard drops from 43,338
  to 34,647 raw (86.3% pruned, pin 35,000) and the build-time page shards shrink
  too: showcase 93,107 (pin 94,100), the heaviest page shard `blocks-patterns`
  28,879 raw (pin 29,200; gz/br ceilings 6,100 / 5,400). a host `StyleSheet`
  part of an inline `<style>` block ships minified even on a pre-minified
  document (`StyleSheet.writeCSS` keeps writing the readable form; the document
  minifies its part), and `WebUIInlineEdit` gains a defaulted `ariaLabel:` that
  lands on its editing `<input>`.
- **literal family table: every framework literal-emitted class is reachable
  (D-FIX-H3).** the census's 141 literal class tokens from
  `Sources/WebUIDesignSystem/*.swift` are now classified in the runtime table
  (canonical copy in the wire leaf: `CSSRulePruner.runtimeFlatClasses` /
  `runtimeFamilies`, aliased by `DesignSystemAssets.runtimeStateClasses` /
  `runtimeFamilyClasses`): 31 flat tokens (the H2 flat 17 plus the accordion
  appearances and the whole `inline-edit` cycle) and 43 keyed witness families
  (`button`, `badge`, `chart`, `stat`, `wizard`, `card`, `datePicker`, … and the
  H2 `table`/`table__row` and `avatar-stack` entries) whose literal-emitted
  variants/state classes join only when the page declares the resting witness.
  the pull is not the old stem closure: a class the framework does not
  literal-emit and the page does not declare (`.card__title`, `table__avatar`)
  stays pruned. the build-time page shards use the same derivation
  (`CSSRulePruner.runtimeUsedClasses(declaring:)`), so a shard carries the
  families its scope's witnesses name. re-pinned to measured truth: the
  representative blocks-dashboard `.automatic` shard is 39,376 raw (84.5%
  pruned; pin 39,800, +424; +4,729 over H2 — the H3 step added flat +2,004,
  keyed families +1,749 and table family growth +863, and the later sheet pass
  accounts for the remaining +113); build-time page shards 37,674 raw max
  (`blocks-sidebar-*`; pin 38,100) / 7,398 gz / 6,499 br (`blocks-dashboard`;
  pins 7,500 / 6,600) and showcase 97,833 / 16,069 / 13,741 (pins 98,900 /
  16,300 / 13,900). tests: the census asserts reachability of every literal
  token, `ShardGuardTests.runtimeFamiliesAreZeroMiss` covers the re-probe misses
  (`button--success`, `stat__spark*`, `chart__area*`/`chart__line`,
  `badge--*`/`badge__dot`, `chart--empty*`, `wizard__step--completed`,
  `inline-edit*`), and a size guard keeps `.card__title` out of a `card` shard.

## 16. the 16.0.0 cut — chart islands as presumed default

16.0.0 makes the `chart` capability island the only chart backend: a plain
`Chart` mounts `IslandView<ChartIsland>` with client-local mark selection on, the
v2 `WUI1` frame (`ChartIsland.schemaVersion == 2`) carries axis-aware actions and
the mark hook, and the chart artifact ships in the framework. the retired doors
and their replacements:

| before (≤ 15.2.0) | 16.0.0 |
|---|---|
| `Chart(...).onSelectMark { me, category in … }` (`ChartSelectHandler`, `[FragmentUpdate]`) | retired — mark clicks select client-locally inside the island; read the selection from `ChartIslandState.selection` (or seed it with `.chartSelection(...)` / `.chartXSelection(...)`); server-routed clicks on an SVG control stay available through `.control(id:on:perform:)` |
| `Chart(...).onSelectMarkHit { me, hit in … }` (`ChartMarkSelectHandler`, `HandlerOutcome`) | retired — same; `ChartMarkHit` still describes a mark (`hit.axis` is new) |
| `Chart(...).island()` | the default — no modifier; `Chart(...).chartStatic()` renders only the server-side figure |
| `Chart(...).island(interactive: true)` | the default — selection is on (`enablesIslandSelection == true`); `Chart(...).chartInteractive(false)` disables selection on the resizable mount |
| `ServerChartWiring` | retired — `StaticChartWiring` (static figure) and `IslandChartWiring` (island mount) remain |
| `data-island-action="chart-select~<category>"` | `"chart-select~<axis>~<category>"` (one-part frames still decode as `.x`) |
| `ChartMarkHit(markID:wireSlot:category:series:value:)` | `ChartMarkHit(markID:wireSlot:category:axis:series:value:)`; anonymous hits have `markID == ""` |
| `Chart` with no client runtime | `.chartStatic()` (or `includeRuntime: false` renders the island region's fallback figure) |

additive in 16.0.0 (no migration needed):

- `Chart` is island-by-default; `.chartStatic(_:)`, `.chartInteractive(_:)`,
  `.chartMarkHook(_:)`; `ChartConfig.markHook`; `ChartIslandState.selection` (plus
  `init(spec:selection:)`); `ChartMarkHit.axis`; `ChartIslandAction.axis`.
- `FrameworkIslands` / `FrameworkIslandAsset` (vended `designer/assets/islands/webui-chart.wasm.gz`
  + `manifest.json`), `WebUIServerConfig.includeFrameworkIslands` (default `true`).
- `CSPSource.wasmUnsafeEval`, `ContentSecurityPolicy.render(nonce:wasm:)`.
- `DocumentManifest.withoutStyles()`, `WebUIDocument.themeStylesheet(_:includesAppStyles:)`,
  `WebUIDocument.inlineHarvestedStyles(_:)`, and the `HostedDocument` warning when a
  hosted body carries `data-webui-island` with an empty manifest.
- the server's `DocumentHeadEnvelope` navigate guard: a websocket `navigate` across a
  capability / `.islands` shard / wasm-CSP boundary answers `.redirect(url:, replace: false)`
  instead of a region morph.

## provenance

the cut inventory and default values were checked against `Sources/` at the
release base and reconciled in `metrics/wave3-report.md`; the ratified contracts
and the doc audit are the source for the per-symbol old → new pairs. see also
`Documentation/MIGRATION_13_0.md`, `Documentation/MIGRATION_12_0.md` and
`Documentation/STABILITY.md` for the earlier major lines.
