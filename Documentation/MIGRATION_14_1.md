# Migrating to 14.1 — the paved-road release

14.1 adds the doors an authenticated app used to assemble by hand. every
section below is a before → after recipe: the **before** block is a 14.0
spelling (history — it may not compile at 14.1), the **after** block is the
14.1 door. nothing here is a breaking cut: every 14.0 call site keeps its
bytes, and these are the shorter ways to say the same thing.

| move | what disappears |
|---|---|
| manual host + server assembly → `AuthenticatedHostService(extraRoutes:…)` | the hand-built `Router`, `EventRouter`, `AuthenticatedCatalog` and `AuthenticatedHost`, and the four `WebUIServerConfig` seam assignments |
| `Raw(.trusted(doc.body))` → `WebUIDocument(hosted:title:)` | the unstyled-body bug: the harvested manifest, the render token and the page's `WebUILocalization` travel with the document |
| `.control(id:)` raw-render hop + void `mutate` | the raw-render closure around a styled control; the `var flag = false; binding.mutate { flag = true }` dance |
| run-time compiled branched catalogs | the per-render `StyleCompiler` walk for closed `.state` / `.media` / `.container` / `.scoped` branches |
| hand-written sidebar grid → `WebUIAppShell(sidebar:)` | the custom `.app-shell__body` / `.app-shell__sidebar` markup and its css |

## how to read this guide

every **before** block is a 14.0 spelling in a `text` fence: it is history, not
a suggestion. every **after** block is a 14.1 spelling in a `swift` fence,
marked illustrative because the surrounding page types are elided — the blocks
are recipes, not whole files. every symbol named as live is in the generated
`Documentation/frozen-surface.symbols`.

## 1. the host: one composable initializer

14.0 built the composition by hand: a `SessionPages` over an `EventRouter` you
made yourself, an `AuthenticatedCatalog`, an `AuthenticatedHost`, a `Router`
whose routes you enumerated, a `WebUIServer` you handed `pages.events`, and four
seam assignments on a `WebUIServerConfig` — then a `AuthenticatedHostService`
over the pair. a host with its own login form had no other door.

**before** — the manual assembly:

```text
let table = RouterTable()
let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
let catalog = AuthenticatedCatalog(pages: [pages.page(Dashboard(), at: "/", title: "Member")], table: table)
let host = AuthenticatedHost(
    resolver: resolver, catalog: catalog, routers: table,
    revocation: SocketRevocationBus(), sessions: resolver, pages: pages
)
var config = WebUIServerConfig(port: 9091, requireRenderToken: true)
config.authorizer = HostAuthorizer(resolver: resolver)
config.socketObserver = SessionLivenessObserver(stores: pages.stores)
config.requireSessionAtUpgrade = true
let server = WebUIServer(
    router: Router([
        Route(method: .get, pattern: "/login", responder: loginPageResponder),
        Route(method: .post, pattern: "/login", responder: loginPostResponder),
        Route(method: .get, pattern: "/", responder: host),
    ]),
    eventRouter: pages.events,
    config: config
)
let service = AuthenticatedHostService(host: host, server: server, config: config)
```

**after** — the primary init builds all of it:

```swift,illustrative="before → after — a composable AuthenticatedHostService"
let resolver = CookieSessionResolver(store: InMemoryAuthSessionStore())
let service = AuthenticatedHostService(
    resolver: resolver,
    routers: RouterTable(),
    revocation: SocketRevocationBus(),
    sessions: resolver,
    config: WebUIServerConfig(port: 9091, requireRenderToken: true),
    extraRoutes: [loginPageRoute, loginPostRoute, logoutPostRoute],
    unauthenticated: .redirectPreservingNext(to: "/login")
) { pages in
    [pages.page(Dashboard(), at: "/", title: "Member")]
}
```

what the one init gives you:

- **`extraRoutes: [Route]`** ride beside the page routes, **after** them, so a
  wildcard catch-all an app passes never shadows a declared page. this is the
  door a host with its own login form / logout / passkey routes uses.
- **all four security seams, unconditionally:** `authorizer`
  (`HostAuthorizer`), `socketObserver` (`SessionLivenessObserver`),
  `renderTokenAuthorizer` (`HostRenderTokenAuthorizer`) and
  `requireSessionAtUpgrade = true` — an anonymous `/ws` upgrade is refused `403`
  before the `101`.
- **the event router** is `pages.events` on the server — a page rendered into a
  fresh `EventRouter` ships controls the server can never dispatch, and there
  is no longer a way to make that mistake.
- **`unauthenticated: UnauthenticatedPolicy?`** — `.redirect(to:)`,
  `.redirectPreservingNext(to:)` (a same-origin `?next=` through
  `SameOriginPath.loginRedirect(loginPath:path:query:)`) or `.custom(...)`. the
  `nil` default is `.redirect(to: loginPath)`.
- **`forbidden: ForbiddenPolicy`** — `.notFound` (the default: an unauthorised
  principal is not told the page exists) or `.respond(...)` for your own 403
  page.
- **`notFound:`** — a `@Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse`
  closure mounted as a friendly-404 catch-all (`/*rest` and `/`, matched after
  the extra routes).

the secondary `init(host:server:config:shutdownGrace:logger:extras:)` stays for
a composition assembled elsewhere; it does not alter the seams.

if your login page echoes where a visitor was going, gate it with the same
helper the policy uses: `SameOriginPath.validate(_:)` answers the safe
same-origin path (or `nil` — one leading slash, no `//` or `/\`, no backslash,
no control byte), and `SameOriginPath.loginRedirect(loginPath:path:query:)`
builds `loginPath?next=<percent-encoded>` and never redirects to itself.

two things the host now does for you in the render path:

- `SessionPages.render` **binds its render token into the router table
  itself** (`RouterTable.bind(_:session:renderToken:)` is idempotent for the
  same triple) — a render that bypasses `AuthenticatedCatalog` still lands in
  the table the socket dispatches through, so an unbound render is impossible.
- `StatefulPageSession.updatePage(_:)` swaps a page value a later request
  rebuilds while keeping the session's `Store` state and its `RenderBaseline`,
  so a per-request page value no longer resets the diff baseline.
- `CookieSessionResolver.principal(for:)` falls back to `HTTPRequest.principal`
  when the request presents **no** cookie of its name (a synthetic refresh
  carries the session key the server already authorized); a request that does
  present a cookie — valid or not — never falls back, so a stale cookie still
  fails closed.

## 2. the hosted document: `WebUIDocument(hosted:title:)`

14.0's custom `DocumentBuilder` handed `doc.renderedBody` to
`WebUIDocument(rendered:)` — or worse, passed the rendered bytes through
`Raw(.trusted(doc.body))`, which loses the `DocumentManifest` the render walk
harvested and ships a body whose `w-*` style classes have no rule.

**before** — the bytes seam (manifest lost):

```text
pages.page(Dashboard(), at: "/", title: "Member") { doc in
    WebUIDocument(title: "Member") { Raw(.trusted(doc.body)) }.markup.html
}
```

**after** — the manifest-safe hosted door:

```swift,illustrative="before → after — a hosted document that keeps its manifest"
pages.page(Dashboard(), at: "/", title: "Member") { doc in
    WebUIDocument(hosted: doc, title: "Member").markup.html
}
```

`WebUIDocument(hosted:title:includeRuntime:)` (`WebUIHost`) keeps what the pass
harvested:

- the `DocumentManifest` (`doc.renderedBody` — the typed `RenderedBody`, no
  `Raw` seam, so the style catalogs, islands and framework markup fold exactly
  as a typed body does);
- the render token, as `RuntimeConfig(renderToken:)`;
- the page's `WebUILocalization`, emitted as `<html lang dir>` plus the catalog;
- `includeRuntime: false` ships neither the client runtime nor a runtime config.

the usual modifiers compose on top, e.g.
`WebUIDocument(hosted: doc, title: "Member").theme(MyTheme.theme).styleSharding(.automatic).markup.html`.

`WebUIDocument` now also warns — **once per process** — when a pre-rendered
body names a `w-<8 base36>` style class while its manifest records no styles:
that is the signature of a body that lost its harvest through
`Raw(.trusted(…))`. a typed body or the hosted door never triggers it.

## 3. controls and state: the arena fold, and a `mutate` that answers

`.control(id:on:perform:)` (and its `target:` / `token:` / `elementID:` twins)
used to wrap the content in a raw-render closure, so a `.styled(…)` chain that
ended in `.control(id:)` opened a raw-render site and its rule stopped being
harvestable. it now folds one `ControlBinding` onto the view node's own
render-arena element.

**before** — a styled control that lost its harvest, and a void mutation with a
capture to read a verdict:

```text
Text("Refresh")
    .styled(GloveStyle.control)
    .control(id: "glove-reset") { _ in .refresh }

var accepted = false
binding.mutate { state in
    accepted = state.items.insert(item).inserted
}
return accepted ? .refresh : .unchanged
```

**after** — the rule stays harvestable; `mutate` returns the value:

```swift,illustrative="before → after — an arena-folded control and a value-returning mutate"
Text("Refresh")
    .styled(GloveStyle.control)
    .control(id: "glove-reset") { _ in .refresh }

let accepted = binding.mutate { state in
    state.items.insert(item).inserted
}
return accepted ? .refresh : .unchanged
```

what changed:

- **no raw-render hop.** the routed element is the element the view rendered;
  the routing pair ships on every render and the handler registers when a
  `RenderContext` is in force.
- **`StateBinding.mutate<R: Sendable>(_:) -> R`** carries the body's result out
  through the same single commit door (and the tally records it exactly as the
  `Void` overload does).
- **`StateBinding.currentRevision`** reads the store's live revision (wired by
  `Store.binding`), so a handler can compare what its mutation reached against
  the `revision` snapshot the render saw.
- **the `.unchanged` diagnostic.** a dispatch installs a `StateMutationTally`
  (`StateMutationScope.tally`, a `@TaskLocal`); when a handler mutates state and
  still answers `.unchanged`, `WebUIServer` logs a once-per-component warning —
  `handler for <id> mutated session state (rev X → Y) but returned .unchanged …`
  — because the mutation will not render until the next refresh. `.unchanged`
  still ships 0 frames; the warning is the tell that a `.refresh` was meant.

## 4. branched `@StyleScope`: closed branches fold at compile time

a `Style(…, branches: […])` member of a `@StyleScope` catalog used to send the
whole scope to the runtime compiler. a closed member now folds — its
declarations **and** its closed `branches:` — to the same bytes and the same
`w-<8 base36>` class token `StyleCompiler.write(_:layer:into:)` would emit.

**before** — a branched style in a scope (runtime compile for the sheet):

```text
@StyleScope
public enum GloveStyle {
    public static let control = Style(
        [.display(.inlineFlex)],
        branches: [
            .scoped(.state(.hover), declarations: [.raw(.custom("text-decoration"), "underline")]),
            .scoped(.media("(max-width: 720px)"), declarations: [.raw(.custom("font-size"), "0.9em")]),
        ]
    )
}
```

**after** — the same declaration, folded (nothing to change at the call site;
the fold is the macro's):

```swift,illustrative="before → after — a closed branched @StyleScope member folds"
@StyleScope
public enum GloveStyle {
    public static let control = Style(
        [.display(.inlineFlex)],
        branches: [
            .scoped(.state(.hover), declarations: [.raw(.custom("text-decoration"), "underline")]),
            .scoped(.media(MediaQuery.maxWidth(.rem(45))), declarations: [.raw(.custom("font-size"), "0.9em")]),
        ]
    )
}
```

which branch shapes fold:

| branch | folds |
|---|---|
| `.state(<StyleState>)` — `.hover`, `.focusVisible`, any case | yes |
| `.media(MediaQuery.maxWidth(_:))` / `.minWidth(_:)` / `.prefersColorSchemeDark` / `.prefersReducedMotion` / `.and(_:_:)` | yes |
| `.media("…")` / `.container("…")` raw strings (a safe query: non-empty, no `{`, `}`, `;`, `/*`, `</style`) | yes |
| `.scoped(scope, declarations:)`, nested to any depth | yes |
| `.child(_:)` / `.descendant(_:)` | no — that member takes the runtime compiler |

the partition is **per member**: a scope of ten closed literals and one helper
call still folds ten and compiles one. a scope whose members are all closed
emits no runtime `StyleCompiler.write` call and **zero** compile-time notes;
each dynamic member earns one note naming the exact sub-expression that stopped
its fold (a note, never an error — the runtime door ships the same rules, only
slower). the full table is `Documentation/API.md` § the `@StyleScope` fold.

## 5. the shell: `WebUIAppShell(sidebar:)`

14.0's `WebUIAppShell` had no rail: a page with a sidebar wrote its own
`<div class="app-shell__body">` grid beside the shell. `sidebar:` is now a
defaulted slot on `WebUIAppShell.init(_:navigation:header:footer:sidebar:content:)`.

**before** — hand-written grid markup beside the shell:

```text
WebUIAppShell("Acme", navigation: { nav }, header: { header }) {
    Div(class: "app-shell__body") {
        Element(.aside, [.class("app-shell__sidebar"), .aria([.label("Sidebar")])]) { rail }
        main
    }
}
```

**after** — the slot:

```swift,illustrative="before → after — the sidebar slot on WebUIAppShell"
WebUIAppShell(
    "Acme",
    navigation: { nav },
    header: { header },
    sidebar: { rail }
) {
    main
}
```

- **empty `sidebar:`** (the default) renders the 14.0.0 bytes — no grid, no
  `<aside>`. an existing four-slot call compiles unchanged.
- **non-empty `sidebar:`** adds `.app-shell--sidebar` to the root and renders
  `<aside class="app-shell__sidebar" aria-label="Sidebar">` beside `<main>`
  inside `<div class="app-shell__body">` — a two-column css grid
  (`minmax(14rem, 16rem) minmax(0, 1fr)`), collapsing to one column below 768px
  (the rail stacks on top).
- the generated `SheetClass` ids are `SheetClass.appShellSidebar`
  (`app-shell--sidebar`), `SheetClass.appShellBody` (`app-shell__body`) and
  `SheetClass.appShellSidebar2` (`app-shell__sidebar`).

the layout contract is `Documentation/LAYOUTS.md` § App shell — the sidebar
layout; the component is `Documentation/DESIGN_SYSTEM.md` § Landmarks.

## 6. optional doors that landed in the same wave

none of these is a migration — they are additive — but each replaces a
workaround a consumer was carrying.

- **upload headers.** `WebUIDropZone` and `UploadZone` take
  `headers: [String: String] = [:]` and emit `data-upload-headers="<json>"`
  (sorted keys; nothing when empty). the engine forwards each entry on the
  single-shot `POST` and merges them into the chunked path's `init`/`complete`
  calls — no client-side `setRequestHeader` patch needed.
- **the drop zone's hidden input** defaults to `[.flag(.hidden)]` (no inline
  `style="display:none"`); pass `inputAttributes: []` for a bare
  `<input type="file">`.
- **an over-limit upload answers JSON** — `{"ok":false,"error":"File exceeds the
  <limit> byte limit."}` with status `413` — when the request carries
  `Accept: application/json` or `X-Upload-Name` (every xhr from `upload.js`
  does); a raw http caller keeps the plain-text line.
- **`WebUICalendar(…:showNavigation:onNavigate:)`** — the header's previous /
  next / today buttons hand `onNavigate` a `WebUICalendar.CalendarNav`
  (`.previous`, `.next`, `.today`).
- **`WebUIStatCard(…:id:onTap:)`** — with `onTap` set the card renders an
  interactive `<button type="button">` instead of a `<div>`.
- **`WebUIKanban.Card(…:href:onSelect:)`** — `href` renders the title as
  `<a href>`; `onSelect` wires the card root's click.
- **`WebUISearchField(placeholder:inputID:id:value:ariaLabel:onInput:)`** —
  `inputID` sets the `<input id>` (the routing pair stays on `id:` / `target:`);
  `aria-label` defaults to `ariaLabel ?? placeholder`.
- **`PasskeyAutofill`** — the labelled doors take `label:` (a `PasskeyCSRF?` or
  a required raw `csrfToken: String?` twin), and the bare door now always names
  its input (`aria-label` defaults to `placeholder`).
