# Getting Started

This guide builds a complete server-rendered page with live WebSocket
updates — a click counter — through the `WebApp` serving door, then explains
the pieces you will reach for next: state, event handlers, routing, the
server's policy defaults, and the design system.

the runtime is engine-first: `WebUIDocument` / `HTMLDocument` emit the engine
script and a `webui-config` meta automatically, the engine opens `/ws` and
patches the DOM in place from the server's updates, and the server dispatches
each event to the Swift handler the page registered.

## 1. Add the dependency

no-webui is consumed as a path dependency (or a git url + version tag). add the
library products your server needs — `WebUI` (views and primitives),
`WebUIDesignSystem` (`WebUIDocument` and the component/token sheet), and
`WebUIServer` (`WebApp`, `@WebSceneBuilder`, `WebSceneItem`, `WebUIServerConfig`,
`WebUIServerService`):

```swift,illustrative="package-manifest-sketch"
// Package.swift
.package(path: "../no-webui"),   // or a git url + version tag
// ...
.executableTarget(
    name: "CounterServer",
    dependencies: [
        .product(name: "WebUI", package: "no-webui"),
        .product(name: "WebUIDesignSystem", package: "no-webui"),
        .product(name: "WebUIServer", package: "no-webui"),
    ]
)
```

`WebUIHost` is the separate product for an authenticated multi-session host
(`AuthenticatedHost`, `SessionPages`, `HostedDocument`); `WebUIAuth` carries
identity, sessions and argon2id password verification. neither is needed for
this page.

## 2. The starter — a WebApp, one page, one outcome

this is a complete server in about forty lines: a stateful page whose counter
is its own patchable region, and one click handler that answers with a
`HandlerOutcome`.

```swift
import WebUI
import WebUIDesignSystem
import WebUIServer

@IDScope
private enum GettingStartedRegion {
    case count
}

private struct GettingStartedRootPath: StaticRoutePath {
    static let pattern: PathPattern = "/"
}

private struct GettingStartedCounterPage: SceneStatefulPage {
    typealias State = Int

    func initialState() -> Int { 0 }

    static func document(_ body: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
        WebUIDocument(body: body, title: "Counter", runtimeConfig: runtime)
    }

    func body(_ state: Binding<Int>) -> some View {
        VStack(spacing: 4) {
            Span(id: GettingStartedRegion.count) {
                Text("Count: \(state.wrappedValue)")
            }
            Button("Increment", id: "increment", type: .button)
                .on(.click, id: "increment") { _ in
                    state.wrappedValue += 1
                    return .refresh
                }
        }
        .padding(6)
    }
}

struct GettingStartedCounterApp: WebApp {
    var configuration: WebUIServerConfig { WebUIServerConfig(port: 9090) }
    // 5 s default: an escalation bound on graceful shutdown, not a hard kill
    var maximumGracefulShutdownDuration: Duration { .seconds(5) }

    @WebSceneBuilder var body: [WebSceneItem] {
        WebSceneItem.stateful(
            GettingStartedRootPath.self,
            GettingStartedCounterPage.self,
            store: nil,
            document: GettingStartedCounterPage.document
        )
    }
}
```

mark the app `@main` to make it the process entry point — the protocol
extension supplies `static func main()`, which calls `run()` — or launch it
yourself:

```swift,body
try await GettingStartedCounterApp().run()
```

run it with `swift run CounterServer` and open http://localhost:9090. a click
mutates the page's state, the handler answers `.refresh`, and the server
re-renders the session's page and ships only the changed region (the `count`
span).

### what the starter wires

- **`WebApp`** (`Sources/WebUIServer/WebApp.swift`) is a whole server as one
  value: the route table, the client config every page carries, and one
  `ServiceGroup` that runs it. `WebApp.main()` builds the plan (one
  `EventRouter`, a `Router`, a per-render `renderToken`, the build stamp, the
  island capabilities a scene grants), calls `configure(server:)`, then runs
  the group.
- **`@WebSceneBuilder`** builds `[WebSceneItem]`, the route table. every row
  names its typed path (`StaticRoutePath` / `RoutePath`): `.page(path,
  WebPage.self)`, `.stateful(path, SceneStatefulPage.self, store:document:)`,
  the node-preserving `.stateful` overload (`ViewSceneDocument`), `.island(path,
  Island.self, page:)`, `.post(path) { request in … }`, `.upload(path) { head,
  body in … }`, `.sse(path) { request in … }`, `.responder(method, path, …)`,
  `.routes([Route])`, and `.durable` (mounts the WAL room services and the
  default room transport). a plain page conforms to `WebPage`:
  `static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws
  -> any BufferRendering`.
- **`SceneStatefulPage`** is `StatefulPage` plus `init()`. `initialState()`
  seeds the state; `body(_ state: Binding<State>)` renders it. the server hosts
  one `Store` and one `StatefulPageSession` render loop per render session.
  `store: nil` is per-session state; pass a shared `Store` for the demo shape
  where two tabs are two views of one model.
- **`document(_:_:)`** turns the rendered body node into the document. the
  node-preserving overload hands `ViewSceneDocument` — `(ViewNode, RuntimeConfig)
  -> any BufferRendering` — the body's `ViewNode`; the string overload
  (`SceneDocument`) hands it the body bytes. `WebUIDocument(body:title:runtimeConfig:)`
  wraps it in the full document: the design-system sheet link, the engine
  script + `webui-config` meta, an auto-generated CSP with a unique nonce, and
  the theme. pass `runtimeConfig: runtime` verbatim — it carries the render
  token the socket binds to; a page without it cannot route.
- **regions are typed ids.** the diff addresses elements whose `id` is a minted
  token (`@IDScope` case, `IDToken`, `ElementID`); a readable `id` string is not
  a region, so a change to it rolls up to the nearest tracked ancestor or the
  whole page. `Span(id: GettingStartedRegion.count)` is why the counter ships
  as one span.

### shutdown and long-lived services

`WebApp.run()` puts `roomServices` (only for `.durable`), your `extraServices`,
and `WebUIServerService` (the listener) in one `ServiceGroup`, in that order:
services start in declaration order and stop in reverse, so the listener binds
after everything it depends on and is down before any of them stop. the group
runs with `gracefulShutdownSignals: [.sigterm, .sigint]`.

`maximumGracefulShutdownDuration` (default `.seconds(5)`, must be `> .zero`) is
written onto the `ServiceGroupConfiguration` as an **escalation bound, not a
hard kill**: when the duration elapses, ServiceLifecycle escalates graceful
shutdown to task cancellation rather than killing the process. a service that
registers no graceful-shutdown handler leaves the group waiting for a
completion that never arrives until that bound fires — register one with
`withGracefulShutdownHandler`, or use `PeriodicService(every:clock:logger:_:)`
for a periodic task. cleanup belongs at the end of a `Service`'s `run()`; there
is no `shutdown()` to call.

### serving without WebApp (manual ServiceGroup)

a host that builds `WebUIServer` itself composes the same service into its own
group (a `ServiceGroupConfiguration` in that path can set
`maximumGracefulShutdownDuration` the same way; `WebApp` does it from the
property above):

```swift
import ServiceLifecycle

enum GettingStartedManualServe {
    static func run(router: Router, events: EventRouter, config: WebUIServerConfig) async throws {
        let server = WebUIServer(router: router, eventRouter: events, config: config)
        let group = ServiceGroup(
            services: [WebUIServerService(server: server)],
            gracefulShutdownSignals: [.sigterm, .sigint]
        )
        try await group.run()
    }
}
```

for custom HTTP methods or headers, `WebSceneItem.responder(_:_:_:)` inside a
`WebApp` is the typed door; there is no hand-rolled NIO pipeline to copy.

## 3. Event handlers: `.on(_:outcome:)` and `HandlerOutcome`

every interactive control settles one `ControlBinding` on its own node during
the render walk (`controlRouting` in `Sources/WebUI/ControlWiring.swift`) —
the binding carries the routing id, the `HTMLEvent`, and an `OutcomeHandler`:

```swift,illustrative="type-signature-excerpt"
public typealias OutcomeHandler = @Sendable (EventData) async throws -> HandlerOutcome
```

the doors:

- `.on(_ event: HTMLEvent, id: String? = nil, outcome:)` — any event
  (`HTMLEvent` covers `.click`, `.submit`, `.input`, `.change`, the pointer,
  touch, drag, clipboard, keyboard, focus, wheel/scroll and media families, plus
  `.custom("name")`). `.on([HTMLEvent], id:outcome:)` binds several events at
  once (the tag ships `data-events`).
- typed identity doors: `.on(_:target:outcome:)`, `.on(_:token:outcome:)`,
  `.on(_:elementID:outcome:)` address the binding by a `DOMTarget`, `IDToken`,
  or declaration-site `ElementID` instead of a string.
- shorthand: `.onClick(id:perform:)` / `.onClick(id:outcome:)`, `.onChange`,
  `.onInput`, `.onSubmit`, and `Button(action:)` (which settles a `.refresh`
  outcome). `.control(id:on:perform:)` / `.control(target:on:perform:)` wire a
  `ViewNode` by id or target.
- typed component handlers: `WebUITable` (`.onSort`, `.onSelectAll`,
  `.onSelect`, `.onToggleExpand`), `WebUIPagination` (`.onPageChange`,
  `.onRowsPerPageChange`), `WebUIChart` (`.onSelectMark`), and `Dismissible`
  views (`.onDismiss`) self-wire their controls and hand the handler an
  `ElementRef` plus the typed payload.

`HandlerOutcome` (`Sources/WebUIWire/HandlerOutcome.swift`) is what a handler
answers with:

| outcome | effect |
|---|---|
| `.fragments([FragmentUpdate])` | patch the named fragments in place; an empty `html` removes the element |
| `.refresh` | re-render the dispatch session's page and ship what changed, diffed under `refreshPolicy` |
| `.redirect(to:replace:)` / `.redirect(to: url)` | full document navigation (history push, or replace) |
| `.navigate(to:replace:)` / `.navigate(to: url)` | in-place navigation re-render; the websocket stays open and handler registrations survive |
| `.state(path:value:)` | write one client-state entry |
| `.reload` | reload the page |
| `.response(HTTPResponse)` | answer with a typed HTTP response (headers/cookies travel on the http request/response pair) |
| `.fail(code:message:fallback:)` | handler failure; `fallback` fragments keep the page usable |

a handler that throws is caught by the router and becomes `.fail`; the
server's `handlerFailurePolicy` defaults to `.notifyClient` (the page is told
and gets the registered fallback). `EventData` carries the routing `component`,
the `event`, and the payload — read named fields through `string(_:)`,
`int(_:)`, `bool(_:)`, `value`, `checked`, `key`, `targetID`, or the typed
payload structs.

### the render session, ids and the router

- the server installs a `RenderContext` for every render pass and begins the
  session on the router; you never wrap a render by hand under `WebApp`. each
  render session (keyed by the render token the document carries) has its own
  mint namespace, so `nextComponentID()` / `nextElementID()` restart per
  re-render and the ids a page emits stay the ones its handlers registered
  under. the same session re-rendering is idempotent — registration is an
  assignment onto the same key.
- `data-component-id` is the routing id the client echoes back as `component`;
  the HTML `id` (or a token's `i-<8 base36>` spelling) is what a
  `FragmentUpdate` / `ElementRef` patches. an unnamed binding mints a component
  id in the render pass; an explicit one (string, `@IDScope` case, `IDToken`,
  `ElementID`) routes under that identity on every render, including fragment
  re-renders.
- escape hatches for the cases a modifier cannot express:
  `context.register(outcome:for:)` and `context.register(fallback:for:)` on a
  `RenderContext`, and `context.nextComponentID()` for the next auto id.

### server policy defaults

`WebUIServerConfig()` is safe by default:

- `requireRenderToken` is `true` — an event/ping whose render token is absent or
  unknown is answered with a `token` error frame and the socket is closed.
- `requireSessionAtUpgrade` is `false` on `WebUIServerConfig` — the `/ws`
  upgrade answers `101` and a tokenless frame is refused on the open socket.
  set it `true` (with an `authorizer`) to decline an unauthenticated upgrade at
  accept time with `403`; the authenticated host (`AuthenticatedHostService`)
  sets it `true` beside its resolver.
- `refreshPolicy` is `RegionPolicy.default`: `.elementID` identity, `.coarse`
  coverage, `.nearestTrackedAncestor` escalation (nothing excluded). pass a
  `RegionPolicy` to opt into `.finest` coverage or an `excluding:` set; the same
  policy governs the baseline as well as the diff.

### what the wire looks like

the engine opens `/ws` and sends `{type:"event", component, event, data}` (plus
`token` — the per-render binding id), `ping`, `navigate`, and a `hello` frame
carrying the build stamp. the server upgrades `/ws`, answers `ping` with
`pong`, routes each event to its `OutcomeHandler`, and turns the resulting
`HandlerOutcome` into the engine's frames (fragment updates, redirect,
navigate, state, reload, error). `WebApp` wires all of this — the render
token, the build-stamp handshake, the asset routes, and the listener — and the
engine script is emitted by the document; there is no client runtime to build
or serve by hand.

## 4. Using the design system

`WebUIDocument` links the design-system sheet and carries the engine runtime.
the un-prefixed control family is `Button`, `TextField`, `Toggle`, `Select`,
`Slider`, `Picker`, … and the composite family keeps the `WebUI` prefix
(`WebUICard`, `WebUITable`, `WebUIToast`, `WebUIBadge`, `WebUITag`, …). style a
control through a typed modifier — `.buttonStyle(.primary)`,
`.controlSize(.md)`, `.toggleStyle(.switch)` — never an `appearance:`/`size:`
initializer argument:

```swift
import WebUI
import WebUIDesignSystem

private struct GettingStartedStyledPage {
    static func document() -> WebUIDocument {
        WebUIDocument(title: "Styled Page") {
            VStack(spacing: 4) {
                WebUICard(elevation: .elevated) {
                    Heading("Styled card", level: .h3)
                    TextField("Email", text: .constant(""))
                    Select(
                        options: [
                            SelectOption(value: "light", label: "Light"),
                            SelectOption(value: "dark", label: "Dark"),
                        ],
                        selected: "light"
                    )
                }
                Button("Primary Action", action: {})
                    .buttonStyle(.primary)
                    .controlSize(.md)
                WebUIToast(message: "Saved", id: "toast-saved")
            }
            .padding(6)
        }
    }
}
```

the sheet declares **176** css custom properties on `:root` (plus the dark
re-keying rules) and the module declares **98** public `WebUI*` structs
(measured: `grep -rhoE '^public struct WebUI[A-Za-z]+' Sources/WebUIDesignSystem/*.swift
| sort -u | wc -l`). the working sheet `designer/assets/design-system.css` is
313,678 bytes; the build derives the dark `@media` token rule and minifies it once
(whitespace-collapsing `minifyCSS`) into `DesignSystemAssets.minifiedCss` (252,661
bytes served), and a shipped page links that pre-minified sheet — or a pruned shard
in place of the full sheet: a build-time `PageScope` shard, or a render-time shard
under `.styleSharding(.automatic)`. see
`Documentation/DESIGN_SYSTEM.md` for the complete component catalog.

### dismissible components

`WebUIToast`, `WebUIBanner`, and `WebUIAttachment` conform to `Dismissible`.
attach a handler with `.onDismiss { me, _ in … }` and the close/remove button
becomes a routed component — the framework allocates its component id,
registers the handler, and hands you an `ElementRef` (`me`) to the component's
own root element:

```swift
import WebUI
import WebUIDesignSystem

private struct GettingStartedToastList: View {
    func render(into buffer: inout HTMLBuffer) {
        WebUIToast(message: "Saved", id: "toast-saved")
            .onDismiss { me, _ in
                [me.remove()]
            }
            .render(into: &buffer)
    }
}
```

`me.remove()` emits `FragmentUpdate(id:, html: "")`; the engine treats an
empty fragment as element removal. the handler receives `me` even when the
component carries no `id:` — the framework mints an element id (`e0`, `e1`, …)
for the render pass. `me` also supports `replace(with:)` and `update(view)`
for swapping the element's contents (and, for a `FragmentPatch`, `replace`).

without an `.onDismiss` handler the close button renders the static
`data-dismiss`/`data-remove` marker; a container handler can still match
`event.targetClass` / `event.targetID` to decide what dismissal means. prefer
`.onDismiss` — it removes the class-string matching entirely.

### typed component handlers

the same typed-handle pattern extends to the interactive data components:
`WebUITable` (`.onSort { me, column in }`, `.onSelectAll`, `.onSelect`,
`.onToggleExpand`), `WebUIPagination` (`.onPageChange { me, page in }`,
`.onRowsPerPageChange`), `WebUIChart` (`.onSelectMark { me, category in }`), and
`WebUISheetTable` (`.onSelect { me, address in }` over a `SheetSession`). each
self-wires its controls as routed components and hands the handler an
`ElementRef` + typed payload — no `targetId`/`targetClass` string matching
anywhere. `WebUITable`, `WebUIPagination`, and `WebUISheetTable` answer
`HandlerOutcome`; `WebUIChart.onSelectMark` keeps its `[FragmentUpdate]` answer.
see `Documentation/DESIGN_SYSTEM.md`, `Documentation/CHARTS.md`, and
`Documentation/API.md` for the full contracts.

## 5. Complete example

`Sources/WebUIExample/BasicDemo.swift` is the working `WebApp` behind
`swift run WebUIExample`: one shared `Store`, a stateful dashboard, a native
form POST (`/login`), a multipart upload (`/upload`), a server-sent-event feed
(`/events`), and the theming routes — the same shape as the starter above. run
`swift run WebUIExample` and open http://localhost:9090 (or
`swift run WebUIExample --auth` for the login-gated demo on :9091).
