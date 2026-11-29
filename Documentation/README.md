# WebUI Web UI Framework

no-webui is a SwiftUI-for-web framework that renders HTML on the server side and
updates the DOM over WebSocket. zero client-side state management, zero npm,
zero external CSS/JS frameworks — the entire UI compiles into the binary.

## Modules

| Module | Path | Purpose |
|---|---|---|
| `WebUI` | `Sources/WebUI/` | Core: View protocol, ViewBuilder, primitives, layouts, modifiers, CSS system, HTML document assembly, WebSocket protocol, JS runtime, native svg iconography (`WebUIIcon`, `IconName`) |
| `WebUIDesignSystem` | `Sources/WebUIDesignSystem/` | Design system: 205 CSS custom properties (tokens), 133 component types (Button, Card, Input, Modal, …) |
| `WebUIAuth` | `Sources/WebUIAuth/` | Authentication + sessions: identity model, session tokens, cookies, the `AuthSessionStore` protocol + in-memory store, Argon2id password verification (thread-pool offloaded in the reference server), constant-time compare, `AuthContext` — a persistent store is backend-provided (the LMDB store was removed from the package 2026-09); the passkey path signs in through `WebUIPasskey` and mints the same session cookie |
| `WebUIPasskey` | `Sources/WebUIPasskey/` | WebAuthn passkeys: strict CBOR + COSE parsing, authenticator data, the two ceremonies (`PasskeyRelyingParty`), a rawdog ES256 verifier (`RawP256Verifier`), credential/challenge store protocols + in-memory stores, and the `PasskeyButton`/`PasskeyAutofill` views with their JS bridge (see `Documentation/PASSKEYS.md`) |
| `WebUIAssetTool` | `Sources/WebUIAssetTool/` | Build-time executable that embeds CSS + JS as Swift string constants |
| `WebUIIconTool` | `Sources/WebUIIconTool/` | Build-time + standalone svg icon toolset (`generate`/`lint`/`list`/`stats`/`render-preview`) that turns `designer/icons/icon-manifest.json` into the `IconName` catalog (see `Documentation/ICONS.md`) |
| `WebUIExample` | `Sources/WebUIExample/` | HTTP/WebSocket example server (SwiftNIO-based counter app; awaited-write responses, accept-time `ConnectionGate`, 120 s idle reaper, security headers) |
| `WebUIAuthExample` | `Sources/WebUIAuthExample/` | Login-gated interactive demo: native-POST login page + authenticated dashboard (admin / password), plus the passkey path — enrollment at `/settings/passkeys` and sign-in with a passkey |
| `WebUIShowcase` | `Sources/WebUIShowcase/` | Showcase server + static HTML generator (`showcase` plugin) |
| `WebUISmokeTest` | `Sources/WebUISmokeTest/` | Smoke/demo server hosted by the `serve`/`smoke`/`fullstack-smoke` plugins |

## Quick Start

```swift
import WebUI
import WebUIDesignSystem

// Build a view tree
let page = WebUIDocument(
    title: "Hello",
    body: VStack {
        WebUIButton("Click me", appearance: .primary)
        Text("Hello, world!")
    }.markup
)

// Render to HTML
let html = page.markup.html
// → "<!DOCTYPE html><html lang=\"en\">..."
```

For the full pipeline (HTTP server + WebSocket event handling), see
`Sources/WebUIExample/main.swift` and `Documentation/GETTING_STARTED.md`.

## Rendering Pipeline

```
View tree → render(into:) → HTML string → HTMLDocument → HTTP response
                                              ↓ (WebSocket)
Client event → EventRouter.handle() → [FragmentUpdate] → WS send → DOM patch
```

See `Documentation/ARCHITECTURE.md` for the complete flow. For the login page +
session authentication design (protocols, cookie layer, WebSocket binding,
hardening deltas), see `Documentation/AUTH_SESSIONS.md`.

## Tooling

every developer action is a single command — there are no shell scripts. see
`Documentation/ASSEMBLY.md` for the stage map (`swift build`, `swift test`,
`serve`, `smoke`, `fullstack-smoke`, `probe`, `showcase`, and the node browser
gate).

## Design Principles

1. **Server-side rendering** — all HTML is produced on the server. the browser
   receives pre-rendered HTML, not a JS shell.
2. **No client-side state** — the server is the single source of truth. the JS
   runtime only patches DOM fragments and sends events back.
3. **Value types everywhere** — views are structs, rendered and discarded per
   request. no mutable shared state.
4. **Zero JS framework** — the JS runtime is ~900 lines of vanilla JS. no React,
   no Vue, no build step.
5. **Dependency-light** — swift-log + rawdog (official sha-256 / hmac / argon2
   crypto) for the core framework. SwiftNIO for the example server (not
   required by the library). session storage is protocol-driven
   (`AuthSessionStore`); the core ships an in-memory store and no database
   dependency.