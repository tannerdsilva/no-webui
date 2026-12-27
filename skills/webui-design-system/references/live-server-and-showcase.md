# Live server + component internals (no-webui)

Session-derived detail: the "serve a page live from Swift" recipe (as done for
`WebUIShowcaseServer`) and the `*__body` padding convention that explains a
whole family of "content flush against the container edge" bugs.

## Container components pad via `*__body`, not the container

the convention and the fix are in the skill's *The `*__body` padding convention*
section: container components (`WebUICard`, panels, modals) carry their interior
padding on a `__body` child, so content flush against a rounded box is fixed by
wrapping the children in `__body`, not by padding the container (`.card` has no
padding; `.card__body { padding: var(--space-4); }`). the history: a `WebUICard`
that emitted `<div class="card …">…children…</div>` with no `.card__body` never
applied `--space-4`; wrapping the children fixed it. when auditing a new
container, read the CSS rule for the element you see flush, then check whether
the component emits the `__body` wrapper; verify the padding is a token default
with a computed-style re-measure, as the skill says.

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

- **Executable targets can't be imported by other targets.** A page composition
  shared between an executable and a library target (that is how
  `Sources/WebUIBlocks/ShowcasePage.swift` is shared by `WebUIShowcase`) lives in
  a **library target** the two depend on.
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
- **`includeRuntime: true` requires a working `/ws`** (see the skill's *Serve your
  page*): a purely static reference page uses `includeRuntime: false`
  (`WebUIShowcase --generate` does) and under OS dark gets the dark **tokens**
  only (the `@media` block carries the token rule, not the component dark
  overrides).
- **route doors on the host:** `Route.page`'s `headers:`/`cookies:` parameters,
  `Route.dropZone(_:into:policy:)` (an `UploadPolicy` + `UploadReceipt` JSON),
  `Route.upload(path)` (streamed) and `PeriodicService(interval:)` are in the
  skill's *Authenticated host, seeded pages & realtime* and *Serve your page*
  sections.
- **the sheet link.** `WebUIDocument` links `DesignSystemAssets.stylesheetURL` by
  default; `.styleSharding(.automatic)` links the rendered body's pruned shard
  (`/__assets/css.<tag>`, `.full` stays the default). the server answers
  `/__assets/css.<tag>` through `DesignSystemAssets.sheet(tag:)` and
  `/__assets/client.<tag>.js` from `ClientAssets`; the kernel is served at
  `/ui/webui-kernel.js` with `/ui/webui-engine.js` an exact alias — `WebUIServer`
  answers both (plus the shell, link, surface, worker and dev-hud shims) out of
  the box; the sizes/hashes/routes are pinned by the kernel freeze
  (`Documentation/KERNEL.md`).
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
