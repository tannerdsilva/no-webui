# Live server + component internals (no-webui)

Session-derived detail: the "serve a page live from Swift" recipe (as done for
`WebUIShowcaseServer`) and the `*__body` padding convention that explains a
whole family of "content flush against the container edge" bugs.

## Container components pad via `*__body`, not the container

Panel/container design-system components carry their interior padding on a
`__body` *child* element, never on the container itself. Examples in
`design-system.css` / the components:

- `.card` carries no padding; `.card__body { padding: var(--space-4); }`
- `.panel__body`, `.modal__body` — same idea (`.alert` pads its container).

Consequence: if a `WebUI*` container renders its content flush against a
rounded/edged box (e.g. the `WebUICard` bug where `Counter`/buttons sat at the
card's edge), the fix is to **wrap the children in the `__body` element**, not
to add padding to the container. `WebUICard` used to emit
`<div class="card …">…children…</div>` with no `.card__body`; the fix wraps the
children so the stylesheet's `--space-4` default actually applies.

The padding is a **CSS token default, overridable** via the normal cascade:
a host can override it with a page-scoped style, a modifier, or a more-specific
rule. Verify it's a real default (not baked inline) by injecting a competing
rule and re-reading `getComputedStyle(...).padding`:
`default 16px → inject .card__body { padding: var(--space-1); } → 4px`.

When auditing a new container component for this class of bug, read the CSS
rule for the element you see flush, then check whether the component emits the
`__body` wrapper that carries the padding.

## Serving a no-webui page from a live Swift NIO server

The always-on server pattern (as in `WebUIExample`, `WebUISmokeTest`, and
`WebUIShowcaseServer`): one `WebApp` value — a route table built with
`@WebSceneBuilder` — launched through `WebApp.run()`.

```swift
import WebUI
import WebUIDesignSystem
import WebUIServer

private struct LiveShowcasePath: StaticRoutePath {
    static let pattern: PathPattern = "/"
}

private struct LiveShowcasePage: SceneStatefulPage {
    typealias State = Int

    func initialState() -> Int { 0 }

    static func document(_ body: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
        WebUIDocument(body: body, title: "Showcase", runtimeConfig: runtime)
    }

    func body(_ state: Binding<Int>) -> some View {
        Text("Live showcase")
    }
}

struct LiveShowcaseApp: WebApp {
    var configuration: WebUIServerConfig { WebUIServerConfig(port: 9092) }

    @WebSceneBuilder var body: [WebSceneItem] {
        WebSceneItem.stateful(
            LiveShowcasePath.self,
            LiveShowcasePage.self,
            store: nil,
            document: LiveShowcasePage.document
        )
    }
}
```

- **Executable targets can't be imported by other targets.** If a page
  composition (e.g. `ShowcasePage`) must be shared between an executable and a
  library target, move it into a **library target** (that is how
  `Sources/WebUIBlocks/ShowcasePage.swift` is shared by `WebUIShowcase`),
  make the type `package`/`public`, and have both depend on that library.
- **Model the server on `Sources/WebUIExample/BasicDemo.swift` (a `WebApp`):**
  declare routes with `@WebSceneBuilder` (`WebSceneItem.page`, `.stateful`,
  `.post`, `.sse`, `.upload`, `.responder`, …), put the shared state in a
  `Store` and render pages from a `WebPage`/`SceneStatefulPage` (a
  `WebUIDocument` body). `WebApp.run()` builds the plan (render token, build
  stamp, island capabilities), binds `WebUIServer` and stops it on a signal.
  The raw `NIOTypedWebSocketServerUpgrader` /
  `NIOUpgradableHTTPServerPipelineConfiguration` pipeline, the typed
  `NIOAsyncChannel<HTTPServerRequestPart, HTTPPart<…>>` and
  `ServerHTTPResponsePartHandler` are internal to `WebUIServer`
  (`Sources/WebUIServer/WebUIServer+Upgrade.swift`, `WebUIServer.swift`) — do
  not hand-wire them in a host.
- **`includeRuntime: true` requires a working `/ws`.** Setting it makes the
  page's JS runtime open a `/ws` socket at load. The server MUST upgrade
  `/ws` and at least answer `.ping` frames with `.pong` (and echo a close),
  or the client logs a failed-handshake console error on every load. A purely
  static reference page uses `includeRuntime: false` for exactly this reason
  (`WebUIShowcase --generate` does) — and an `includeRuntime: false` page under
  OS dark gets the dark **tokens** only (the `@media` block carries the token
  rule, not the component dark overrides).
- **route doors on the host:** both `Route.page` overloads take
  `headers: [String: String]` and `cookies: @Sendable (HTTPRequest) -> [HTTPCookie]`;
  `Route.dropZone(_:into:policy:)` streams one uploaded file under an
  `UploadPolicy` (`maxBytes`, `allowedContentTypes`, `pathRule`) and answers an
  `UploadReceipt` JSON — `Route.upload(path) { head, body in … }` is the
  chunked/streamed door. a dynamic cadence task is
  `PeriodicService(interval: { … }) { … }` (asked for the next interval before
  every sleep).
- **the sheet link.** `WebUIDocument` links `DesignSystemAssets.stylesheetURL`
  by default; `.styleSharding(.automatic)` links the rendered body's
  content-addressed pruned shard instead (`/__assets/css.<tag>`, memoised per
  declared class set, `.full` stays the default). the server answers
  `/__assets/css.<tag>` through `DesignSystemAssets.sheet(tag:)` (an unknown tag
  serves the full sheet) and `/__assets/client.<tag>.js` from `ClientAssets`.
  the kernel is served at `/ui/webui-kernel.js` with `/ui/webui-engine.js` an
  exact alias — `WebUIServer` answers both (plus the shell, link, surface,
  worker and dev-hud shims) out of the box; the sizes/hashes/routes are pinned
  by the kernel freeze (`Documentation/KERNEL.md`).
- **Render the page per request** to reflect current Swift source (each render
  mints a fresh CSP nonce). Prewarm `DesignSystemAssets.prewarm()` before the
  first request so the one-time sheet/asset work never lands in a handler.
- **Plugin verb (optional)**: mirror the `dev serve` verb — `context.tool(named:)`
  spawns the built server as a child, forwards SIGTERM/SIGINT, polls
  `httpOK(base/)` until ready, and prints a `Ctrl+C to stop` banner. Requires
  `--disable-sandbox` (the command-plugin sandbox forbids `bind()`). Confirm the
  verb registered via `swift package plugin --list`.
- **Run it directly** — a plain `swift run` isn't sandboxed, so unlike a plugin
  invocation no `--disable-sandbox` is needed:
  `swift run WebUIShowcase --serve 9092`, or via the plugin
  `swift package --disable-sandbox plugin dev showcase-serve` (default :9092).
  `WebUIShowcase` has three doors: bare / `--generate [path]` (static artifact,
  default `designer/previews/showcase.html`), `--serve [port]` (live showcase,
  default :9092), `--block <name> [--port N]` (one standalone block, default
  :9093; `WebUIBlocksServer`). The shared page is `ShowcasePage`
  (`package`-scoped, in `Sources/WebUIBlocks/ShowcasePage.swift`), used by both
  the static generate path and the live serve mode.
