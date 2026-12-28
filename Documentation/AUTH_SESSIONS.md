# Authentication & Sessions

_Status: design decision record, augmented against an adversarial software-skeptic
review (2026-08-26) and verified against the source tree at `70052d3`. Decisions in
this document override the earlier exploratory analysis wherever they conflict._

_Implementation status (current tree):_ AD-1 (native form-POST login) and the
M0 foundation (identity, sessions, cookies, stores, Argon2id, `AuthContext`)
are delivered and exerciseable via `swift run WebUIExample --auth` on :9091
(`WebUIAuthExample` / `AuthDemo`). the hardening deltas are shipped across the
host and server targets: the `WebUIServerConfig` seams (`requireRenderToken`
defaults to **`true`**; `requireSessionAtUpgrade` defaults to `false` and the
primary `AuthenticatedHostService` init sets it `true`; `authorizer:
(any RequestAuthorizer)?`; `socketObserver: (any SocketLifecycleObserver)?`),
the `/ws` accept-time session gate (a sessionless upgrade declines with `403`
before the `101`), per-render render tokens minted by the server and attached
by the engine to every `event`/`ping` frame (unknown or missing tokens are
answered with `{type:"error",code:"token"}` and the socket closes; no
`hello` auth handshake), per-session state via `SessionPages` / `SessionStores`
with `IdleSessionReaper` (60 s tick), the `AuthenticatedHost` composition and
the composable `AuthenticatedHostService` (`broadcast(_:)`, `refresh(session:)`,
`extraRoutes:`, `unauthenticated:` / `forbidden:` / `notFound:` policies), the
`SessionRouterTable` (`RouterTable`) with an LRU window per session and
forwarding on token eviction, the `RevocationBus` (`SocketRevocationBus`) with
logout teardown, `SingleUseTokenStore` with a per-key outstanding budget, an
idle read timeout (`readIdleSeconds` default 120 s), a global Argon2
concurrency cap (`BoundedPasswordVerifier`, `permits: 4` in the example),
`LoginThrottle` budgets, `Cache-Control: no-store` + `X-Content-Type-Options:
nosniff` + `X-Frame-Options: SAMEORIGIN` on responses, and a client-side
fragment sanitizer that parses each patch into a detached DOM subtree before
insertion.

still designed but **not yet implemented**: session-bound CSRF
(`AuthenticatedSession.csrfSeed` is stored but unused), AD-4 (secret
persistence + rotation), a durable audit trail, password reset/recovery, and a
dedicated `auth-smoke` gate. a login redirect's `?next=` is preserved now, but
as a **same-origin validated** path (`SameOriginPath`), not a host allowlist.
the earlier
framework-manager / LMDB-store sketch is superseded by the shipped
`AuthenticatedHost` + `RevocationBus` + `SessionRevocation` +
`SessionRouterTable` composition and a backend-provided `AuthSessionStore`
(the core package ships no database dependency). the plan's `hello` handshake
and runtime reconnect-cap/queue-scrub were **deliberately superseded**: the
render token rides every message instead (no handshake ordering, no queue
scrub — a stale queue's frames carry a token the current server rejects).

## Purpose

Give WebUI backends a first-class way to issue login pages and authenticated
sessions for real users in browsers. This replaces a prior deployment model
where identity was guaranteed by the network layer (a private tunnel, one
cryptographic key per device → source IP → user). That guarantee held no
credential database, no public login surface, and no session state — and it
required distributing a key per user, which is unacceptable for consumer apps
such as a country-club reservation system.

The core question this document answers is not "can sessions be added" but
"what changes about the guarantee, and what therefore must the framework own."
Each fork in the design is resolved here with a decision and a rationale.

## Trust model: what changes and what does not

| Property | Tunnel guarantee (prior) | Session design (this document) |
|---|---|---|
| Identity established before app logic | kernel authenticates every packet | session cookie resolved at the HTTP request before page selection; a `/ws` upgrade is resolved once by the `authorizer` and may be declined at accept time (`requireSessionAtUpgrade`, 403) or its frames refused per token (`requireRenderToken`, default true) before event dispatch |
| Publicly reachable auth surface | none | login page + POST endpoint — new abuse surface, explicitly mitigated (§hardening) |
| Revocation latency | kernel-instant (peer dropped) | next-interaction, bounded by active teardown fan-out — not kernel-instant, enforced at every interaction and by connection close on invalidate |
| Secrets at rest | none (private keys in config) | session tokens are stored only as their SHA-256 hash; HMAC secret persistence + rotation is designed but not shipped (Decision 4) |
| Password database | none | appears — Argon2id via rawdog, no password stored in plaintext |
| Phishing-resistant device binding | by construction | via WebAuthn/passkeys (`WebUIAuth`, see `Documentation/PASSKEYS.md`); the password form remains v1 and the default |
| Multi-identity per network endpoint | one device → one user per IP | per-browser identity — a strict improvement for "whose reservation is this" |

**What does not change:** the rendering core. `View` stays pure — a view writes
its bytes through `render(into buffer: inout HTMLBuffer)`, and
`BufferRendering.markup` materializes them as an `UnsafeMarkup` (the 1.x
String-returning `View.render` spelling is **deleted**; use `markup.html` or
`render(into:)`). views stay `Sendable` value types, one router per render pass
stays the house rule, CSP nonces, the sanitizer stack, `CSRFProtection`'s
mechanism, and the absence of a `script` WS message all survive verbatim. Auth
is a new layer, not a restructuring of the render model.

## Design constraints (invariants this design must honor)

- protocols first; structs around protocols; macros deferred
- value types by default; `actor` only for shared mutable state
- no ad-hoc cleanup — cleanup lives at the end of `Service.run()`; long-lived
  processes launch only through `ServiceGroup` (swift-service-lifecycle)
- `View` purity — authorization is server-side by construction, never client-side
- one `EventRouter` per render pass; positional component IDs
- comment-free shipped web assets (html/css/js); comments welcome in Swift
- Swift Testing; Swift Regex (macOS 13+); `Int` over `size_t`
- no database dependency in the core package (`AuthSessionStore` is the
  contract; `InMemoryAuthSessionStore` is the bundled implementation);
  zero external JS/CSS frameworks; cross-platform macOS + Linux

## Resolved decisions (the forks)

### Decision 1 — Login transport: native HTTP form POST

The framework hijacks a `submit` event from a
`[data-component-id]` element into a WebSocket event (except a POST form
carrying a file input, which submits natively; `webui-kernel.js`, the submit
branch of the event delegator). Verified: the delegator early-returns for
events with no component element (`handleEvent`), so a login form rendered
**without** an event-handler modifier submits natively.

**Decision:** the login page is a static document built with
`includeRuntime: false` — no WebSocket, no delegation. In the example
`loginScreen` renders username/password + a pre-auth CSRF token
(formID-scoped, the existing mechanism) inside a `WebUIDocument(includeRuntime:
false)` carrying the form CSP (`form-action 'self'`, `base-uri 'self'`). The
server decodes `application/x-www-form-urlencoded` bodies for native form POSTs
(`/login` and `/logout` in the example). Success responds `303 See Other` +
`Set-Cookie` to the post-login URL; failure re-renders the static login page
with an error and a fresh CSRF token.

**Rationale:** this is the smallest possible server surface (one parser, one
route) and eliminates any need for guest sessions, post-auth ticket relay, and
the reload/rotation race that a WebSocket-ride login would force. It also means
a host may require a real user session at the WebSocket upgrade
unconditionally (`requireSessionAtUpgrade = true`, which the primary
`AuthenticatedHostService` init sets) — the login page never connects, so the
gate can never strand the login form. A host that leaves `requireSessionAtUpgrade`
`false` (the default; the `--auth` example builds its own server through the
secondary init and leaves it off) still refuses tokenless frames on the open
socket via `requireRenderToken`. Alternative (WS-ride login with a guest
session) rejected: it drags in session rotation across a live connection,
cookie issuance on a 101 handshake (unreliable across browsers), and a reload
race.

### Decision 2 — Per-render identity: a render token on every ws frame

Two tabs in one browser share one session cookie but render two independent
pages with independent component ID sets. A reconnecting socket is
indistinguishable from a second tab (worse: after logout, another user's login
reuses the same cookie jar, and a stale page's queued events would replay
against the *new* session's router). The server therefore cannot map a
connection to the correct router without per-render identity on the wire.

**Decision:** every page render mints a per-render token
(`WebUIServer.routePage` calls `RenderToken.mint()` — 16 random bytes,
base64url, no padding; an entropy failure logs an error and ships an empty
token, which `requireRenderToken` refuses on the socket). The token is stamped
on `HTTPRequest.renderToken`, exposed to the old string-render door as
`WebUIServerRequest.renderToken` and to typed pages as `PageRequest.renderToken`,
and echoed into the bootstrap by the page as `RuntimeConfig(renderToken:)`. The
engine attaches it as `token` to every `event` frame (via `sendFrame`), to every
`ping`, and to `navigate` (`WSIncoming.navigate(url:token:)`).
On the server `WebUIServer.boundSession(_:)` resolves a token only if
`router.contains(RenderSessionID(token))`; under `requireRenderToken` (default
**`true`**) a missing or unknown token is refused — the server writes
`{type:"error",code:"token",message:"unknown or missing render token"}` and the
socket closes (the browser observes close 1006; there is no `redirect:/login`
frame). Under `requireRenderToken: false` (the 1.x opt-out) a missing or
unknown token routes to `RenderSessionID.default`.

On the host side `SessionRouterTable` (`RouterTable`) keys a session by its
token hash (`SessionKey(hash: session.tokenHash)`) and keeps an LRU window of
recent render tokens per session (`maxRendersPerSession`, default 8), each
bound to the `EventRouter` its render registered into. An evicted token is not
forgotten: it forwards to the token that replaced it, and
`AuthenticatedHost.dispatch(_:session:renderToken:)` returns the `liveToken`
with `needsRefresh: true` so the transport sends `{type:"token",token:…}` and
the engine adopts the refreshing token in place (never a reload, never a
logout). A token this session never minted resolves to nothing and answers
`.fail(code: "token", …)` (`EventDispatch.tokenRefusalCode`); logout drops the
session's table entry so a stale page cannot present a valid token again.

**Rationale:** a one-shot `hello` handshake (the earlier plan) leaves the
offline-queue flush racing the handshake and requires new message types and
queue-gating in the runtime. A per-message token is stateless on the
connection, needs no handshake ordering, closes the stale-queue replay for
reconnects *and* long-lived stale pages alike, and keeps the wire additive
(an optional `token` field on `event`/`ping`/`navigate`; a server with
`requireRenderToken: false` ignores missing tokens).

### Decision 3 — Session write policy: absolute expiry, touch, bounded store

**Decision (shipped):** `AuthenticatedSession` carries `createdAt` + `expiresAt`
under an absolute max-age policy (the example mints 8 hours) plus `lastSeenAt`.
`CookieSessionResolver.principal(for:)` resolves the cookie value to the raw
32-byte token (base64url), hashes it with `SessionToken.hash`, looks it up by
`tokenHash`, treats an expired row (`isExpired(at:)`) as absent and invalidates
it on the way out, then updates `lastSeenAt` and calls `store.touch`. A `find`
failure throws so the caller can answer 500 rather than pretend the user is
anonymous; a `touch` failure (session invalidated between `find` and `touch`)
resolves to `nil`. `InMemoryAuthSessionStore` is actor-backed, bounded at
`maxSessions` (default 10_000), evicts rows the new row's `createdAt` has
already outlived, and fails closed with `AuthStoreError.capacityExceeded` when
still full. `AuthenticatedSession.id` is 16 random bytes; `csrfSeed` is 16
random bytes (stored, unused). Persistent storage is backend-provided through
`AuthSessionStore` (`create`, `find(tokenHash:)`, `touch`, `invalidate(id:)`,
`invalidateAll(for:)`, `listSessions(for:)`, `purgeExpired(before:) ->
Int`); `AuthStoreError` names `duplicateSession`, `notFound`,
`malformedRecord`, `capacityExceeded`.

**Recorded design (not shipped):** throttling `touch` to at most once per 60 s
per session, an in-memory validation cache beside a persistent store, and a
per-user session cap with oldest-eviction are recommendations for a backend
store. The core ships neither, and no LMDB-backed store ships in the package.

**Rationale:** per-event store reads on the event loop stall every connection on
that loop; a persistent writer would serialize on the store. Primary revocation
enforcement is **teardown** — `RevocationBus.revoke(session:)` closes the
session's sockets and `SessionRouterTable.drop(session:)` ends its routers —
with per-request expiry/lookup as the backstop.

### Decision 4 — Secret persistence: LMDB metadata env + env-var override (design record)

**Decision (recorded, not shipped):** the auth HMAC secret (CSRF signing) is
generated on first boot and persisted in a `webui_auth_meta` LMDB env; an
environment variable `WEBUI_AUTH_SECRET` overrides it (for proxy-fronted or
ephemeral deployments). Explicit rotation regenerates; all outstanding signed
tokens (CSRF max-age 1800 s) are invalidated on rotation — documented, accepted
behavior. **Current tree:** `CSRFProtection.generateSecret()` mints a secret
from rawdog entropy per process; no persistence or `WEBUI_AUTH_SECRET` seam
exists.

**Rationale:** an in-memory-only secret silently invalidates every outstanding
token on process restart; a persisted secret needs a storage location anyway.
Session tokens never use a `SystemRandomNumberGenerator` fallback — and no path
in the framework does: `CSRFProtection` secret/token minting throws
(`CSRFError.entropyUnavailable` on entropy failure, `CSRFError.signingFailed`
on an hmac failure); `SessionToken.generate()` throws
`SessionToken.TokenError.entropyUnavailable`; `RenderToken.mint()` returns
`nil` and the caller degrades explicitly (`routePage` logs and ships an empty
token; `CatalogPageResponder` throws `WebUIFailure.entropyUnavailable`). all
token material comes from rawdog's `generateSecureRandomBytes` exclusively.

## Core protocols

```swift,illustrative="type declarations with doc comments, not a compilable file"
public struct Credential: Sendable, Equatable {       // opaque to the framework
    public let username: String
    public let secret: [UInt8]                        // raw password bytes, single use
}
public protocol AuthSessionStore: Sendable {
    func create(_ session: AuthenticatedSession) async throws
    func find(tokenHash: [UInt8]) async throws -> AuthenticatedSession?
    func touch(_ session: AuthenticatedSession) async throws
    func invalidate(id: [UInt8]) async throws
    func invalidateAll(for identityID: String) async throws   // logout-everywhere
    func listSessions(for identityID: String) async throws -> [AuthenticatedSession]
    @discardableResult
    func purgeExpired(before date: Date) async throws -> Int
}
public struct Identity: Sendable, Codable, Hashable {
    public let id: String
    public let roles: Set<String>                  // "member", "admin", ...
    public var subjectID: SubjectID { get }        // typed door to `id`
}
public struct AuthenticatedSession: Sendable, Codable, Equatable, Hashable {
    public let id: [UInt8]                            // 16 random bytes
    public let tokenHash: [UInt8]                     // SHA-256 of the 32-byte token
    public let identityID: String
    public let csrfSeed: [UInt8]                      // per-session seed (stored, unused)
    public let createdAt: Date
    public let expiresAt: Date
    public var lastSeenAt: Date
}
```

- `AuthenticatedSession` stores the **hash** of the token, never the token. A
  database dump is not a session-theft kit. `SessionToken.byteCount` is 32;
  `SessionToken.hash(_:)` rejects a wrong-length token with
  `SessionToken.TokenError.invalidLength`.
- `AuthContext` is a value (`session: AuthenticatedSession`, `identity:
  Identity?`) with `hasRole(_ role: String) -> Bool`. `AuthContext.current` is a
  `@TaskLocal` a **host may bind** around its own render/dispatch; the server
  and `WebUIHost` do **not** install it — the principal is passed explicitly as
  `PageRequest.principal` (and `AuthenticatedHost`'s render), deliberately so a
  page body cannot read the wrong identity after an `await`. Event handlers
  need no signature change: an `OutcomeHandler` receives `EventData`, and a
  page's role guard is `Page.requiresRole` checked against `PageRequest.principal`.
- `constantTimeEquals(_:_:)` lives in `Sources/WebUI/ConstantTime.swift` (public,
  generic over `Sequence`). All token and MAC comparisons use it, including
  `CSRFProtection.validate`, which compares the hex-encoded HMAC in constant
  time.
- **no identity-resolution seam is shipped.** an earlier draft of this section
  sketched `UserStore` / `Authenticator` protocols; they were never implemented
  and no shipped API accepted them, so they are not public surface. `Credential`
  and `Identity` remain the data vocabulary, a host wires its own verifier
  directly (as the example's `--auth` mode does), and `IdentityDirectory`
  (`DictionaryIdentityDirectory`) resolves a session's `identityID` to a
  role-carrying `Identity` for `CookieSessionResolver`.

## The `/ws` upgrade and render-token gate

`WebUIServer` owns the websocket transport; identity enters through two
protocols in `WebUIServer` (`Sources/WebUIServer/Hosting.swift`): `RequestAuthorizer`
(`authorize(_ request: HTTPRequest) async -> SessionKey?`) and
`SocketLifecycleObserver` (`socketOpened(session:connection:close:)`,
`socketClosed(session:connection:)`). `WebUIServer` never imports `WebUIAuth`.

- **path/method:** only `GET /ws` upgrades; anything else falls through to the
  HTTP path.
- **typed upgrade request:** for `GET /ws` the upgrader builds
  `upgradeRequest(_:)` (internal `Runner.upgradeRequest(_:)`) always: method
  `.get`, path, decoded query, headers, and `cookies` parsed from the `cookie`
  header with `CookieParser.requestCookies`. `HTTPRequest.header(_ name:)`
  reads the first case-insensitive header (`nil` when absent);
  `HTTPRequest.cookieValue(named name:)` reads the parsed `cookies` map first
  and falls back to parsing `header("cookie")`. a hand-built request therefore
  resolves the same way.
- **one authorizer call per upgrade:** when `config.authorizer` is set,
  `shouldUpgrade` calls `authorizer.authorize(request)` once, stamps the result
  on `request.principal` (`SessionKey?`), carries the request in a `Mutex`
  box into `ServerUpgradeResult.websocket`, and `handleWebsocket` reads
  `request.principal` (it does not re-authorize). a host resolves a user once
  and its pages and sockets agree by construction.
- **accept-time gate (`requireSessionAtUpgrade`):** default **`false`**.
  `true` makes `shouldUpgrade` return `nil` (decline) when the authorizer
  answers `nil`, when no authorizer is configured (fail closed), or on a
  sessionless `GET /ws`. A declined upgrade never receives `101` and never
  reaches `handleHTTP`; `ServerDeclinedUpgradeResponder` turns NIO's
  `unsupportedWebSocketTarget` error into `403 text/plain; charset=utf-8`,
  body `403 — websocket upgrade requires an authenticated session`,
  `Connection: close`, with `Cache-Control: no-store`, `X-Frame-Options:
  SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `Service-Worker-Allowed: /`.
  `handleHTTP` writes the identical `403` for a `GET /ws` that reaches it.
  boot logs a warning when `requireSessionAtUpgrade` is on with no authorizer
  (`every /ws upgrade will be refused with 403`). an accepted upgrade never
  reaches the HTTP path.
- **the default posture:** with `requireSessionAtUpgrade == false`, a `GET /ws`
  upgrades `101` even without a session (and with `authorizer` set but
  returning `nil`), then the per-frame gate below refuses tokenless or
  unknown-token frames. `WebUIServerConfig` defaults are `requireRenderToken:
  true`, `requireSessionAtUpgrade: false`; `WebUIServerConfig.pi5_2GB` pins the
  same two values. `AuthenticatedHostService`'s primary init sets
  `serverConfig.authorizer = HostAuthorizer(resolver:)`,
  `serverConfig.socketObserver = SessionLivenessObserver(stores:revocation:)`,
  `serverConfig.renderTokenAuthorizer = HostRenderTokenAuthorizer(routers:)`
  and `serverConfig.requireSessionAtUpgrade = true`; its secondary init hosts a
  config as supplied. `AuthDemo` (the `--auth` example) rides the primary init
  with `extraRoutes:` for its ceremony routes, so it carries all four seams
  too; `WebUISmokeTest` sets `requireRenderToken: true` with no authorizer.
  **no `Origin`/`Host` comparison is performed by `WebUIServer`** — the shipped
  cross-site defense is the `SameSite=Lax` session cookie plus the render-token
  binding; an operator that wants an origin gate can supply an authorizer that
  inspects `request.header("origin")` and `request.header("host")`.
- **render-token routing (per frame):** `requireRenderToken` defaults to
  **`true`**. each page render mints a token (`RenderToken.mint()`, 16 random
  bytes, base64url, no padding); the page publishes it as
  `RuntimeConfig.renderToken`; the engine attaches it as `token` to every
  `event` frame (via `sendFrame`), to every `ping`, and to `navigate`.
  `WebUIServer.boundSession(_:)`
  resolves a token to `RenderSessionID(token)` only when the router contains
  that session; a missing/empty token or one this process never minted is
  refused under `requireRenderToken` (the server writes `{type:"error",code:
  "token",message:"unknown or missing render token"}` and `dispatch` returns
  `false`, which ends the socket's read loop and closes the connection; the
  browser reports close 1006, engine logs the server error; **no
  `redirect:/login` frame is sent**). under `requireRenderToken: false` a
  missing/unknown token routes to `RenderSessionID.default`.
- **navigate:** `WSIncoming.navigate(url:token:)` carries an optional token.
  `navigableSession(token:connection:)` gives an explicit token priority
  (`boundSession(token)`; an unknown token is refused, never silently re-bound),
  else the session the socket's last token-bearing frame bound
  (`session(ofConnection:)`), else `RenderSessionID.default` only when tokens
  are not required; when none resolves the server answers the same `token`
  error frame and closes. a `navigate` on an unbound socket under
  `requireRenderToken` is therefore refused with `token`.
- **per-frame dispatch:** every accepted `event`/`ping` calls
  `bind(connection, to: session)` so a later tokenless navigate (when
  `requireRenderToken` is off) or the socket's bound session has an answer. the
  render router is the `EventRouter` the page registered into; sessions are
  LRU-bounded (`WebUIServerConfig.maxSessions` default 1 024,
  `maxHandlers` default 10 000); an unknown token resolves to nothing.
- **host-side dispatch:** `AuthenticatedHost.dispatch(_:session:renderToken:)`
  resolves through `SessionRouterTable.router(for:renderToken:)` (host
  session key + render token) and returns `EventDispatch(outcome:refreshedToken:)`.
  an unknown token answers `.fail(code: "token", message: "no live render for
  this session")`; `EventDispatch.isRefused` is true; the transport closes the
  socket. a token found through the forward chain returns the `liveToken` with
  `needsRefresh: true` and the engine adopts it from `{type:"token",token:…}`.
- **socket lifecycle:** when `config.socketObserver` and a resolved principal
  exist, `socketOpened(session:connection:close:)` is called once before the
  first frame and `socketClosed` once on every exit path; a connection that
  fails before upgrading announces nothing. `HostAuthorizer` answers the
  authorizer seam from `PrincipalResolver`; `SessionLivenessObserver` calls
  `SessionStores.markLive`/`markClosed` and tracks the socket with the
  `RevocationBus` so a logout closes it immediately. `IdleStateHandler(readTimeout:
  .seconds(readIdleSeconds))` (default 120 s) plus `ServerIdleCloseHandler` reap
  a silent socket; the ping path runs the same per-frame token gate as events.
- **per-event:** `dispatch` enforces the session/token resolution before every
  event, ping and navigate; `AuthContext` is a value the host passes, not a
  server-installed task-local. handler authors should keep heavy work off the
  event loop (handlers are `@Sendable async` and may hop — the argon2 pool is
  the canonical example).
- **server-initiated invalidation:** `AuthenticatedHost.signOut(_ principal:)`
  is ordered: (1) `revocation.revoke(session:)` closes every tracked socket,
  (2) `routers.drop(session:)` ends every render session and drops its handler
  tables, (3) `pages.forget(key)` drops the session's render loops, (4)
  `stores.remove(key)` drops page state, (5) `sessions.endSession(tokenHash:)`
  removes the session record, then a `303` to `loginPath` with a clearing
  cookie. closing sockets first means nothing can dispatch once revocation
  starts; a frame in flight resolves to nothing. `signOut(for request:)` is
  idempotent (an anonymous request still gets the redirect and clearing
  cookie). the runtime follows a `redirect` frame; it does **not** need to
  interpret close codes (the browser reports 1006 and cannot distinguish a 403
  handshake).
- **server pushes:** `WebUIServer.broadcast(_ updates:)` pushes typed
  `FragmentUpdate`s through the connection sinks; `WebUIServer.broadcast(_
  patches: [FragmentPatch])` maps patches to updates (an empty list is a
  no-op). any server-initiated push must check session liveness and happen
  strictly **after** teardown ordering — never push to a socket whose session
  was invalidated in the same logical step.
- **terminal failure path (runtime):** reconnect retries indefinitely with
  exponential backoff capped at `wsMaxReconnectDelay` (default 30 s; no terminal
  `location.replace('/login')` step) and the offline queue is **not** scrubbed
  on redirect — by design. cross-session replay of queued events is impossible
  server-side: every queued `event`/`ping` carries the render token of the page
  that created it (the engine attaches it to each frame), and the current
  session rejects tokens it never minted.

## Host composition: `SessionPages`, `AuthenticatedHost`, `AuthenticatedHostService`

`WebUIHost` is the target that joins server transport with session identity
and per-session state (`Sources/WebUIHost/`).

**Ports (`Ports.swift`, `CookieSessionResolver.swift`, `SessionRouterTable.swift`,
`RevocationBus.swift`):**

- `PrincipalResolver.principal(for:) async throws -> AuthContext?` — an absent,
  malformed, expired, or revoked credential is `nil`; only an undeterminable
  answer (store failure) throws.
- `PageCatalog.responder(for:principal:) async throws -> Responder?` (nil means
  "no page here or not admitted" — deliberately not distinguished) and an
  anonymous `responder(for:)` door (default `nil`). `AuthenticatedCatalog`
  resolves the most specific matching `Page` whose `admits(principal)` passes,
  answers the catalog's `unauthenticated: UnauthenticatedPolicy`
  (`.redirect(to:)`, `.redirectPreservingNext(to:)` or `.custom(...)`; default
  `.redirect(to: loginPath)`) for a known path when anonymous, answers its
  `forbidden: ForbiddenPolicy` (default `.notFound`; `.respond(...)` is the
  app's own 403 page) when an authenticated principal fails the role guard, and
  `nil` otherwise; `StaticCatalog` is a path → responder table that ignores the
  principal.
- `Page` (`pattern: PathPattern`, `requiresRole: String?`, `render:
  @Sendable (PageRequest) async throws -> RenderedPage`, `admits(_
  principal:)` via `hasRole`). `PageRequest` carries `path`, `query`,
  `principal: AuthContext`, `renderToken: RenderToken`, derived `renderSession`
  (`RenderSessionID(renderToken.value)`), `subjectID`, and `render(on:_:)`
  which uses the ambient `RenderContext` when it names this pass and otherwise
  opens one on the supplied `EventRouter`. `RenderedPage` carries `html:
  UnsafeMarkup`, `router: EventRouter`, `renderToken: RenderToken`.
  `CatalogPageResponder` reuses `request.renderToken` when present, mints one
  when absent (throwing `WebUIFailure.entropyUnavailable` on entropy failure),
  renders, then binds the router into the `SessionRouterTable` under
  `SessionKey(hash: principal.session.tokenHash)` + `RenderKey`.
- `SessionRouterTable`: `router(for:renderToken:) async -> (router:liveToken:
  needsRefresh:)?`, `bind(_:session:renderToken:) async`, `drop(session:) async`.
  `RouterTable` is the shipped implementation (`final class` + `Mutex`,
  `maxRendersPerSession` default 8); `drop(session:)` ends every bound render
  session via `EventRouter.end(RenderSessionID(token))`. `liveSessions()` and
  `renderTokens(for:)` are inspection doors.
- `RevocationBus`: `track(_ connection: ConnectionToken, session:)`,
  `untrack(_ connection:)`, `revoke(session:)`. `ConnectionToken` carries a
  process-unique `id` (`ConnectionToken.next(close:)`) and a `@Sendable close`
  closure. `SocketRevocationBus` is the actor implementation.
- `SessionRevocation.endSession(tokenHash:) async throws`; `CookieSessionResolver`
  conforms to both `PrincipalResolver` and `SessionRevocation`. its default
  cookie name is **`auth`** (`CookieSessionResolver.defaultCookieName`) —
  deliberately not `__Host-`; pass `__Host-auth` when the deployment owns TLS.
  `identities: (any IdentityDirectory)?` resolves roles (`DictionaryIdentityDirectory`);
  nil yields `Identity(id: identityID)` with no roles. `now` is injectable.
  `principal(for:)` resolves a presented cookie first; a request that presents
  **no** cookie of its name falls back to `HTTPRequest.principal` (the session
  key the server already authorized on a synthetic refresh), and the store
  lookup still decides whether that session is live. a request that does
  present a cookie — valid or not — never falls back, so a stale cookie still
  fails closed.
- `SameOriginPath`: `validate(_ raw: String) -> String?` (the safe same-origin
  path, else `nil` — one leading slash, no `//` / `/\`, no backslash, no ASCII
  control byte) and `loginRedirect(loginPath:path:query:) -> String` (the login
  path alone for an invalid or self target, else `?next=<percent-encoded
  path+query>`). the one gate an app's login redirect should call when it echoes
  where a visitor was going (`UnauthenticatedPolicy.redirectPreservingNext`
  already does).
- `IdentityDirectory.identity(for:) async throws -> Identity?` plus a typed
  `identity(for: SubjectID)` door.

**`SessionPages` (`SessionPages.swift`):**

- `public final class SessionPages: Sendable`; `init(stores: SessionStores =
  SessionStores(), events: EventRouter, routers: any SessionRouterTable)`;
  exposes `stores: SessionStores` and `events: EventRouter`.
- `page<P: StatefulPage>(_:at:title:requiresRole:document:) -> Page` declares a
  route that renders the session's own store.
- `render<P: StatefulPage>(_:for:document:) async throws -> RenderedPage`
  resolves the session's store by `SessionKey(hash: request.principal.session.tokenHash)`,
  takes that session's render loop (`HostedPage`), installs `PageActions`
  inside the pass (`PageScope.$current`), renders/diffs, and wraps the result
  in the document builder. the pass also **binds its render token into the
  router table itself** (`routers.bind(context.router, session: key,
  renderToken:)`) — `RouterTable.bind` is idempotent for the same triple, so a
  caller that bypasses `AuthenticatedCatalog` still lands a live entry in the
  table the socket dispatches through and an unbound render is impossible. a
  reaped store's loop and router table entry are dropped
  (`routers.drop(session:)`). errors: `SessionPageError.stateTypeConflict`
  (session already holds another state type), `.renderBusy` (a pass coalesced
  into one in flight). the hosted loop swaps the page value a later request
  rebuilds with `StatefulPageSession.updatePage(_:)` — the session's `Store`
  state and its `RenderBaseline` stay, so a per-request page value never resets
  the diff baseline.
- `public typealias DocumentBuilder = @Sendable (HostedDocument) -> String`.
  `HostedDocument` carries `body: String`, `renderToken: RenderToken`,
  `manifest: DocumentManifest` (the style catalogs, islands and framework
  markup the render walk harvested) and `localized: WebUILocalization?` (the
  catalog the page named for the state it rendered; the builder runs under
  `RenderContext.$documentLocalized` with it). `SessionPages.plainDocument(title:styleSharding:)`
  is the default builder: a `WebUIDocument(rendered:)` over `doc.renderedBody`
  wrapped with `inPageRegion()`, the manifest's compiled styles folded through
  the rendered init (no `rawStyles`), `.locale(...)` from `doc.localized`, and
  `RuntimeConfig(renderToken: doc.renderToken.value)`; `styleSharding: StyleSharding = .full`
  is defaulted, so an existing caller's bytes do not move and `.automatic` opts
  the hosted page into the render-time pruned shard. a custom builder that
  wants the design system sheet uses `WebUIDocument(hosted:title:includeRuntime:)`
  — the manifest-safe door: it keeps `doc.renderedBody`'s manifest, the render
  token and `doc.localized` — or re-emits `doc.manifest.compiledStyles.css` by
  hand; otherwise page-declared styles are dropped.
- `store<State>(for:initial:) async throws -> Store<State>` reaches a session's
  state without rendering; `SessionStores` (`maxSessions` default 1 024) is
  **idle-only** eviction — `markLive`/`markClosed` track open sockets, a live
  session is never reaped to honour the cap, and `reapIdle()` drops every idle
  store (and its returned keys let the caller end the router sessions).
- `PageActions<State>` is the control door: `revision: UInt64` and
  `handler(_:)` overloads returning an `OutcomeHandler` that commits an `inout
  State` mutation and returns `.fragments(patch())` in one call;
  `PageScope.current` / `actions(of:)` and `StatefulPage.actions` expose the
  pass's actions (nil outside a hosted pass, so a standalone render degrades
  visibly).

**`AuthenticatedHost` (`AuthenticatedHost.swift`):**

- a `struct` value façade conforming to `Responder`; owns no mutable state,
  every shared piece is an injected reference: `resolver: any PrincipalResolver`,
  `catalog: any PageCatalog`, `routers: any SessionRouterTable`,
  `revocation: any RevocationBus`, `sessions: any SessionRevocation`, `pages:
  SessionPages`, `loginPath` (default `/login`), `cookieName` (default
  `CookieSessionResolver.defaultCookieName` = `auth`), `secureCookies` (default
  `true`), and `stores: SessionStores` (`pages.stores`).
- doors: `respond(to:)` (resolve principal → catalog with principal; anonymous
  → catalog's anonymous answer; unknown path → `AuthenticatedHost.notFound`,
  404 `not found`), `dispatch(_:session:renderToken:) -> EventDispatch`
  (`outcome`, `refreshedToken`, `tokenRefusalCode = "token"`, `isRefused`),
  `store(for:initial:)`, `sessionCookie(token:maxAge:)`,
  `signOut(_ principal:)`, `signOut(for:)`, `activeSessions: [SessionKey]`
  (`stores.sessions` — sorted lexicographically by key hash, **not** insertion
  order), `stores`.
- `EventDispatch` is the host's event answer: `HandlerOutcome` cannot carry an
  in-place token refresh, so `refreshedToken: RenderKey?` rides beside it and
  the transport writes both.

**`AuthenticatedHostService` (`AuthenticatedHostService.swift`):**

- a `Service` composing the whole product. primary init:
  `init(resolver:routers:revocation:sessions:stores:loginPath:cookieName:
  secureCookies:config:shutdownGrace:logger:extraRoutes:unauthenticated:forbidden:notFound:routes:)`
  (`stores: SessionStores = SessionStores()`, `loginPath: String = "/login"`,
  `cookieName: String = CookieSessionResolver.defaultCookieName`,
  `secureCookies: Bool = true`, `config: WebUIServerConfig = WebUIServerConfig()`,
  `shutdownGrace: Duration = .seconds(5)`,
  `logger: Logger = Logger(label: "webui.host")`, `extraRoutes: [Route] = []`,
  `unauthenticated: UnauthenticatedPolicy? = nil`,
  `forbidden: ForbiddenPolicy = .notFound`,
  `notFound: (@Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse)? = nil`,
  `routes: @Sendable (SessionPages) -> [Page]`). it builds `SessionPages`
  with `EventRouter(maxHandlers: config.maxHandlers, maxSessions:
  config.maxSessions)`, calls `routes(pages)`, builds `AuthenticatedCatalog`
  (with `unauthenticated` and `forbidden`) and `AuthenticatedHost`, then a
  `WebUIServer(router: routeTable, eventRouter: pages.events, config:
  serverConfig)` where `serverConfig.authorizer = HostAuthorizer(resolver:)`,
  `serverConfig.socketObserver = SessionLivenessObserver(stores:revocation:)`,
  `serverConfig.renderTokenAuthorizer = HostRenderTokenAuthorizer(routers:)`,
  and `serverConfig.requireSessionAtUpgrade = true`. the convenience init
  installs all four security seams unconditionally; `requireRenderToken` stays
  the config's value (default `true`).
- `extraRoutes:` ride **alongside** the page routes, after them — so a wildcard
  catch-all an app passes never shadows a declared page. it is the door an app
  uses to serve its login form, logout route and any other route in the same
  table as the host's pages. `notFound:` adds the friendly-404 catch-all pair
  (`/*rest` and `/`, matched after the extra routes) with the request's
  optional `AuthContext`.
- the two policy doors: `unauthenticated: UnauthenticatedPolicy?` — `nil`
  defaults to `.redirect(to: loginPath)`; `.redirectPreservingNext(to:)` answers
  `303` to the login path with a same-origin `?next=` built by
  `SameOriginPath.loginRedirect`; `.custom(...)` lets the app answer; and
  `forbidden: ForbiddenPolicy` — `.notFound` (default) or `.respond(...)`.
- secondary init `init(host:server:config:shutdownGrace:logger:extras:)` hosts
  a composition assembled elsewhere (a host with its own catalog); it does not
  alter `requireSessionAtUpgrade`. `extras: [any Service]` are composed into the
  same group.
- public properties `host: AuthenticatedHost`, `server: WebUIServer`, `config:
  WebUIServerConfig`, `shutdownGrace: Duration`, `extras: [any Service]`.
- `broadcast(_ patches: [FragmentPatch]) async` forwards to
  `server.broadcast(patches)`; `refresh(session: RenderSessionID) async`
  forwards to `server.refresh(session:)` (re-render the remembered page and
  fan the diff out; an unknown session answers the refresh error frame on its
  sockets).
- `run()` builds a `ServiceGroup` of `IdleSessionReaper(stores: host.stores,
  routers: host.routers, logger:)` + `extras` + `WebUIServerService(server:
  server)` with `maximumGracefulShutdownDuration = shutdownGrace`, and after it
  returns runs `endEverySession()` (for each `host.stores.sessions`: drop
  routers, forget page loops, remove stores). there is no `shutdown()` door.

```swift
struct AuthSessionsSnippetPage: StatefulPage {
	func initialState() -> Int { 0 }
	func body(_ state: Int) -> Text { Text("count: \(state)") }
}

func authSessionsSnippetService() -> AuthenticatedHostService {
	let resolver = CookieSessionResolver(store: InMemoryAuthSessionStore())
	let routers = RouterTable()
	return AuthenticatedHostService(
		resolver: resolver,
		routers: routers,
		revocation: SocketRevocationBus(),
		sessions: resolver,
		config: WebUIServerConfig(port: 9091),
		routes: { pages in
			[pages.page(AuthSessionsSnippetPage(), at: "/", title: "Member")]
		}
	)
}
```

## Session store & LMDB layout

The core package ships **no database dependency**: `AuthSessionStore` is the
contract, `InMemoryAuthSessionStore` is the bundled implementation, and a
persistent store is backend-provided. this layout is a design record of the
recommended persistent shape a backend store should implement; no LMDB-backed
store ships in the package (it was removed to keep the LMDB dependency out of
the core graph).

Single `webui_sessions` env, one persistent environment, one writer:

| Key | Value | Purpose |
|---|---|---|
| `tok:<sha256(token)>` | `AuthenticatedSession` JSON | primary lookup by presented token |
| `user:<identityID>` | DupSort of `<sessionID>` | logout-everywhere + per-user session caps (design: default max 10; oldest evicted on create) |
| `audit:<seq>` | auth event record | optional audit trail (append-only; not shipped) |

- expiry is computed from `createdAt`/`expiresAt`; `CookieSessionResolver`
  checks `isExpired(at:)` on every lookup and invalidates an expired row on the
  way out. `IdleSessionReaper` (60 s tick by default) calls
  `SessionStores.reapIdle()` and hands every reaped key to
  `SessionRouterTable.drop(session:)`; it does **not** purge expired session
  rows (the bundled in-memory store has no background expiry sweep). a
  persistent backend store should schedule `purgeExpired(before:)` itself.
- `SingleUseTokenStore` prunes itself on every `reserve`/`consume`;
  `LoginThrottle` self-caps (see §hardening), so no host-facing surface grows
  without bound.

## Cookie layer

- default session cookie name: `auth` (`CookieSessionResolver.defaultCookieName`),
  deliberately not `__Host-` because a `__Host-` cookie requires `Secure` and
  therefore TLS, and a deployment that terminates TLS in front of the host may
  still be http-only on the loopback hop; a deployment that owns its TLS should
  pass `__Host-auth`.
- `CookieSessionResolver.sessionCookie(name:token:secure:maxAge:)` emits the
  cookie with `HttpOnly`, `SameSite=Lax`, `Path=/`, and caller-decided `Secure`
  (`AuthenticatedHost.secureCookies` defaults to `true`; the `--auth` example
  passes `false` over its plain-HTTP localhost demo), value =
  `Base64.encodeURL(token)`. `clearingCookie(name:secure:)` clears with
  `Max-Age=0`. `AuthenticatedHost.sessionCookie(token:maxAge:)` and
  `signOut` use these helpers.
- `HTTPCookie` and `CookieParser` live in `WebUIWire` (shared by server and
  auth). `WebUIServer` re-exports `WebUIWire` (`@_exported import`), so
  `HTTPCookie`/`CookieParser` stay visible to its importers; `WebUIHost` spells
  the alias `SessionCookie = HTTPCookie`, and `WebUIAuth` declares no alias (its
  `Cookie.swift` is comments only). `CookieParser.requestCookies` parses the
  raw `Cookie` header; the server populates `HTTPRequest.cookies`.
- development exception: the resolver's `sessionCookie(name:token:secure:maxAge:)`
  takes `secure:` explicitly rather than guessing from the request scheme (the
  host's `secureCookies` defaults `true`); production requires TLS
  (§operational surface).

## Login ceremony (normative sequence)

1. `GET /login` → `200` static page (`WebUIDocument(includeRuntime: false)`).
   `loginScreen` renders the username/password form, a passkey block when
   available, and a pre-auth CSRF token (single-use — see step 4), under the
   form CSP (`form-action 'self'`, `base-uri 'self'`). in the example the mint
   is throttled (`pageThrottle`: `LoginThrottle(windowSeconds: 60,
   maxAttempts: 60)`), the token is reserved in `SingleUseTokenStore` under the
   caller's budget key (the example uses the constant `"anonymous"` bucket
   because `HTTPRequest` carries no transport peer; a refused throttle/reserve
   answers `429`), and a `next` allowlist (open-redirect defense) is still
   future work.
2. `POST /login` (urlencoded, decoded by the server's generic
   `BodyReader.urlencoded(_:)` form reader) → CSRF
   validation (`CSRFProtection.validate`) → **single-use check**: the token is
   recorded as consumed with `SingleUseTokenStore.consume` **before any KDF
   work** (a replayed/scraped/already-consumed token is rejected here) →
   per-account throttle (`LoginThrottle(windowSeconds: 60, maxAttempts: 20)`
   keyed `user:<lowercased username>`; `429` + `Retry-After: 60` when exceeded)
   → password verification with Argon2id (`PasswordVerifier` via
   `BoundedPasswordVerifier(permits: 4)` on `PasswordThreadPoolService`'s
   thread pool; the example compares the username in constant time and runs
   the same KDF even for an unknown username, so timing does not reveal
   existence).
3. success → create the session row (`AuthenticatedSession` with 32-byte token
   hash, 16-byte id and `csrfSeed`, `expiresAt` +8 h in the example),
   `303 See Other` + `Set-Cookie: …` → `/`. fresh session token and id on
   every login (session-fixation defense).
4. failure → `200` re-render of the static login page with a generic error and
   a fresh CSRF token (minted but not reserved, so a wrong guess spends no
   outstanding budget). pre-auth tokens are formID-scoped and **single-use**:
   the login page mints a new token every GET, and each token may be submitted
   exactly once.
5. `POST /logout` → CSRF validation → `AuthenticatedHost.signOut(for:)`
   (sockets revoked, router table entry dropped, page loops forgotten, page
   stores removed, session record ended) → `303` to `/login` with a clearing
   cookie. invalid/missing CSRF answers `403`; a `GET /logout` does not match
   the POST route and the router answers `405` (matched path, unmatched
   method).

## PasswordLoginCeremony (the framework door)

`WebUIHost.PasswordLoginCeremony` is the login ceremony above as one value:
`GET login` (mint throttle → mint → reserve → render), `POST login` (validate
the `Scope.login` csrf → consume the single-use token **before** the KDF →
per-account throttle → dummy verify for an unknown username → verify → mint
the session → `303` + httpOnly cookie), `POST logout` (validate `Scope.logout`
→ `host.signOut(for:)`).

```swift,illustrative="type-signature excerpt — PasswordLoginCeremony"
public struct PasswordLoginCeremony: Sendable {
    public struct Account: Sendable { public let identityID: String; public let username: String; public let roles: Set<String>; public let record: PasswordRecord }
    public enum Scope: String, CSRFScope { case login, logout }
    public init(accounts: [Account], verifier: BoundedPasswordVerifier, store: InMemoryAuthSessionStore, resolver: CookieSessionResolver, host: AuthenticatedHost, csrfSecret: String, loginPath: String = "/login", logoutPath: String = "/logout", sessionLifetime: TimeInterval = 8 * 3600)
    public func routes<Login: BufferRendering>(@ViewBuilder login: @escaping @Sendable (_ error: String?, _ csrfToken: String) -> Login) -> [Route]
    public func logoutToken() -> String
    public static func logoutToken(secret: String, lifetime: TimeInterval) throws -> String
}
```

- the ordering is the security property and is not weakened: a replayed token is
  consumed-refused **before any argon2 work**, an unknown username still runs one
  verify against a fixed dummy record at the strongest parameters any account
  declares (so an unknown user never costs less than a wrong password, same
  `invalid credentials` message), and both throttles keep the demo's numbers
  (`LoginThrottle(windowSeconds: 60, maxAttempts: 60)` on the mint,
  `LoginThrottle(windowSeconds: 60, maxAttempts: 20)` per
  `user:<lowercased username>`, `429` + `Retry-After: 60` when spent).
- a failure re-renders the login view with a fresh token; that token is minted
  under the same 60/min mint throttle a page load draws from, and every token
  (page load or failure page) is reserved under its own per-render key
  (`"render:" + random`, like the demo's passkey challenge) — the store's
  outstanding budget is a per-principal anti-stockpile cap, never a shared
  page-render budget, so unsubmitted forms or garbage POSTs cannot lock the
  login page out for other visitors. the store's global `maxEntries` still
  bounds memory.
- the cookie is the host's: `host.sessionCookie(token:maxAge:)` carries the
  host's `cookieName` and `secureCookies` with `HttpOnly`, `SameSite=Lax`,
  path `/`.
- `Scope` is its own `CSRFScope` with raw values `"login"` / `"logout"`; a scope's
  wire identity is its raw value, so a token the app minted for its own
  `AuthCSRF.login` validates here byte for byte.
- the sign-out form token has two doors: `logoutToken()` (the compatibility
  door — the ceremony's own `Scope.logout` scope and secret, swallowing a mint
  failure to `""`) and the static `logoutToken(secret:lifetime:) throws` — the
  door a page renderer calls before any ceremony exists, with no silent swallow.
- the login view's form posts `_csrf`, `username` (`PasswordLoginCeremony.usernameField`)
  and `password` (`PasswordLoginCeremony.passwordField`).

## CSRF

- token format: base64(`formID:expiration:nonce:signature`) — HMAC-SHA256 hex
  over `formID:expiration:nonce` with the shared server secret; `expiration`
  is `Epoch` seconds (default max-age 1800 s). the **per-token random nonce**
  (16 bytes hex, 32 characters) makes every freshly-minted token unique even
  within the same wall-clock second (the embedded expiry is second-truncated,
  so without it a single-use store would reject the second of two same-second
  tokens as already consumed). validated with `constantTimeEquals`.
  `CSRFProtection.token(for: some CSRFScope, secret:maxAge:now:)` accepts only a
  typed `CSRFScope` and binds the payload to `scopeName` (the example's
  `AuthCSRF` enum); it throws `CSRFError.entropyUnavailable` or
  `CSRFError.signingFailed`. `String` deliberately does not conform to
  `CSRFScope`; the string-form `validate(_:for: String, secret:now:)` door
  remains for callers that have not moved.
- pre-auth login form: formID-scoped stateless tokens (correct — no session
  exists yet, and `SameSite=Lax` is the second layer). in the example these are
  additionally **single-use** via the `SingleUseTokenStore` actor: recorded as
  consumed before any KDF work, so a replayed or scraped token is rejected
  once. issuance is **budgeted**: `reserve(_ token: String, expiresAt:
  TimeInterval, key: String) -> Bool` records each minted token under the
  caller's key, capped at `maxOutstandingPerKey` (default **5**) unsubmitted
  tokens per key, and `consume(_ token: String, expiresAt: TimeInterval, key:
  String? = nil) -> Bool` releases a `.pending` slot (`key` is kept for source
  compatibility and is not consulted for the budget). `reserve` and `consume`
  both call `prune(now:)` first, which sweeps every entry whose expiry `<= now`
  unconditionally (no entry-count threshold) and releases pending budgets; both
  refuse (`false`) at capacity `maxEntries` (default 10 000 — fail closed) and
  `reserve` refuses when the token is already present or the key is at its
  budget; `consume` refuses an already-consumed token. a single caller cannot
  stockpile login tokens and flood the store past capacity (availability DoS).
- authenticated forms: session-bound tokens — HMAC payload becomes
  `sessionID:formID:expiration` so a token minted for one session cannot be
  replayed against another. **not yet implemented** — `AuthenticatedSession.csrfSeed`
  is stored but unused; the example's logout token is still the global stateless
  formID token.
- logout is CSRF-protected (POST only; `GET` → 405).

## Hardening deltas (extends the ARCHITECTURE.md security table)

| Threat | Mitigation |
|---|---|
| Clickjacking | `X-Frame-Options: SAMEORIGIN` on every response (the `frame-ancestors` CSP directive is inert in a `<meta>` element). implemented. `form-action 'self'` + `base-uri 'self'` on the login page CSP |
| Timing side channels | `constantTimeEquals` on all MAC/token compares; the example compares the username in constant time |
| Token theft at rest | sessions are stored as their token's SHA-256 hash only — the raw token never reaches the store or the logs (the in-memory store follows this; a persistent backend store must too) |
| Entropy weakness | rawdog's `generateSecureRandomBytes` only, everywhere — no path in the framework falls back to a PRNG: `CSRFProtection` secret/token minting throws (`CSRFError.entropyUnavailable` / `.signingFailed`), `SessionToken.generate()` throws `TokenError.entropyUnavailable`, `RenderToken.mint()` returns `nil` (the render path degrades explicitly) instead |
| Open redirect | server-fixed redirect targets in the example (login → `/`, logout → `/login`); runtime redirect blocks `javascript:`/`data:` via `isSafeUrl` |
| Brute force / stuffing | per-account fixed-window throttle (`LoginThrottle`, `429` + `Retry-After: 60`; the example uses 60 s / 20 attempts on login and 60 s / 60 attempts on the login-page mint; keys are caller-supplied and the example's page bucket is the constant `"anonymous"` because `HTTPRequest` carries no transport peer) + global Argon2 concurrency cap (`BoundedPasswordVerifier(permits: 4)` over `PasswordThreadPoolService`, default 2 threads) + single-use login CSRF (`SingleUseTokenStore`: `maxEntries` 10 000, `maxOutstandingPerKey` 5) — all implemented in the example. durable attempt log is still future |
| Account enumeration | the example verifies the supplied password against the single fixed record and compares the username in constant time, so an unknown username costs the same KDF |
| Proxy spoofing | no `X-Forwarded-For` handling or trusted-proxy configuration ships; a host that terminates a proxy must derive its throttle key from its own trusted input (`HTTPRequest` carries no transport peer address) |
| Session fixation | fresh session token + id on every login; `AuthSessionStore` exposes `invalidateAll(for:)` (logout-everywhere) |
| Cross-site WS hijacking | `SameSite=Lax` session cookie + render-token binding (`requireRenderToken` default true; every `event`/`ping`/`navigate` is resolved against a render this process minted and an unknown/missing token is answered `{type:"error",code:"token"}` and the socket closes). `requireSessionAtUpgrade` (default false; primary `AuthenticatedHostService` init sets true) declines a sessionless `GET /ws` with `403` + `Connection: close` before the `101`. **no `Origin`/`Host` comparison is performed by `WebUIServer`**; supply an authorizer inspecting `request.header("origin")`/`header("host")` if an origin gate is required |
| Revoked-session push | **implemented**: `RevocationBus` (`SocketRevocationBus`) tracked by `SessionLivenessObserver`; `AuthenticatedHost.signOut` closes every live socket, drops router entries, forgets page loops, removes page stores, then ends the session record |
| Stale client replay | **implemented**: every `event`/`ping` carries a per-render token minted into the page (`RuntimeConfig.renderToken`); the server resolves each message against the renders it minted and answers an unknown/missing token with `{type:"error",code:"token"}` + socket close (the browser reports 1006; no `redirect` frame). a stale page from a former — or a different — session, including its offline queue rebinding after a new user logs in, can never drive the new session's router |
| Large-response truncation | http responses await the **terminal write's promise** before the connection closes — the `NIOAsyncChannel` outbound writer does not await write promises, so a response larger than the socket send buffer silently lost its tail at close. exact bytes are delivered for any size, no send-buffer tuning needed |
| Expired-session reaping | `IdleSessionReaper` (60 s tick) drops an idle session's per-session state store + its router entries; `SingleUseTokenStore` prunes itself on every `reserve`/`consume`; `LoginThrottle` self-caps (`maxWindows`, default 4 096 — rolled-over windows self-prune on record, a cap full of live windows fails closed for new keys), so no host-facing surface grows without bound |
| Demo-server parity | `WebUIExample --auth` (`AuthDemo`) sets `requireRenderToken: true`, `authorizer` + `socketObserver` on the server it builds and leaves `requireSessionAtUpgrade` off (`101` then per-frame token refusal); `WebUISmokeTest` sets `requireRenderToken: true` with no authorizer; both carry the 120 s read-idle reaper, and no reference server compares `Origin` |
| KDF off the event loop | Argon2id verification runs on a bounded `NIOThreadPool` (`PasswordThreadPoolService`, `--argon2-workers`, default 2) behind `BoundedPasswordVerifier`'s permit cap — a ~100-300 ms hash no longer stalls the event loop every other connection shares |
| Tiny-host resource budget | `--argon2-workers` (default 2) and `--max-connections` (default 256) tune a 2 gb / 4-core box; `ConnectionGate` admission bounds concurrent sockets, `IdleStateHandler` (120 s read-idle default) covers plain http and websockets alike, and `WebUIServerConfig.pi5_2GB` pins the documented Pi 5 budgets |
| Page render cost | `WebUIDocument` embeds the shipped minified design sheet through `preMinifiedStyles` (`DesignSystemAssets.minifiedCss`) instead of re-minifying the working css on every render |
| Shipped css asset | `/__assets/css` serves the minified sheet (comment-free, whitespace-collapsed); the raw working file with designer notes never goes over the wire |
| Cache / bfcache leak | `Cache-Control: no-store` default + `X-Content-Type-Options: nosniff` on responses (keeps the authenticated dashboard out of the http cache and out of the back-forward cache after logout; asset responses carry their asset cache policy) |
| Client fragment XSS | the fragment sanitizer parses each patch into a detached DOM subtree (target element as context) and strips `<script>` elements, `on*` handlers, and unsafe `href`/`src`/`action`/`formaction`/`xlink:href` values on the real nodes — the parser resolves character references and quoting, so entity- and whitespace-obfuscated schemes are neutralized client-side mirroring the server sanitizer |
| Secret loss on restart | persisted HMAC secret + documented rotation (Decision 4) — **not yet implemented**; the example mints an in-memory secret per boot |
| Credential database loss | the backend-provided store owns backup/restore; the demo keeps sessions in memory (lost on restart by design) |

## JS runtime changes (comment-free, string-pinned)

- when the page is served with a `renderToken`, the engine attaches `token` to
  every `event` frame through the single `sendFrame` funnel, to every `ping`,
  and to `navigate`; nothing else: no auth `hello` message, no reconnect cap,
  no queue scrub — the server-side render-token gate is the cross-session
  replay defense. a server-sent `{type:"token",token:…}` refreshes
  `config.renderToken` in place.
- no new server→client message types for the session lifecycle; `redirect`/
  `reload`/`error`/`token` already cover it. byte-exact for pages served
  without a render token.

## Authorization

- `Page.requiresRole: String?` is the render-time role guard: `Page.admits(_
  principal:)` returns `principal.hasRole(requiresRole)` (nil means "any
  principal" — never "anyone": a page in `AuthenticatedCatalog` always needs a
  session). `AuthenticatedCatalog.responder(for:principal:)` returns `nil` for
  a non-admitted page, so an unauthorised principal cannot tell whether the
  page exists; `AuthenticatedHost.respond(to:)` answers 404 for `nil`.
- anonymous requests: `AuthenticatedCatalog.responder(for:)` answers a known
  path with `303` to `loginPath` (`LoginRedirect`), unknown paths with 404.
  `StaticCatalog` serves public pages with the same `PageCatalog` port.
- because every render happens server-side after principal resolution, and the
  page body receives `PageRequest.principal` (not an ambient task-local), there
  is no client-side authorization path to bypass. `AuthContext.hasRole(_:)`
  reads `identity?.roles`; `IdentityDirectory` supplies the current roles.
- per-user state is app-owned (the backend's member/reservation state). the
  framework supplies per-session stores and render loops (`SessionPages`,
  `SessionStores`), the router table (`SessionRouterTable`) and the connection
  registry (`RevocationBus`); it does not store domain state.

## Operational surface (recorded, not deferred)

- TLS + HSTS in front of cookie issuance (no HSTS header exists anywhere in the
  stack today).
- password reset/recovery is a required P2 subsystem: single-use HMAC reset
  ticket (like CSRF), short expiry, consumed on use, an out-of-band mailer
  seam — SMTP implementation is a named, isolated dependency decision (no SMTP
  code in the framework core; no mailer protocol is shipped yet).
- audit: login success/failure, logout, revocation, reset issuance/consumption
  are to be logged via swift-log in the host; no audit type ships and durable
  audit rows are a backend-store concern.
- backups: member hashes and session state are catastrophic-loss data — the
  backend-provided store owns backup/restore.
- concurrent-session cap (design: default 10/user, oldest evicted) and
  per-user logout-everywhere via the `user:` secondary index; the store
  protocol exposes `invalidateAll(for:)` and `listSessions(for:)`, and
  `InMemoryAuthSessionStore` bounds its table at `maxSessions` (default
  10 000).

## WebAuthn roadmap (v2, framed honestly)

- passkeys replace the **password**, never the session — revocation semantics
  stay identical, riding the session store row. The "heir" claim is scoped to
  authentication with no shared secret (no password DB, phishing-resistant
  device binding). passkey ceremonies ship in `WebUIAuth`
  (`PasskeyRelyingParty`, `PasskeyCeremony`, `PasskeyButton`/`PasskeyAutofill`,
  see `Documentation/PASSKEYS.md`); `AuthDemo` wires a passkey block beside the
  password form.
- real constraints recorded: RP ID is the hostname (proxy host changes and LAN
  IPs silently invalidate credentials), secure context required (HTTPS or
  localhost only), and the ceremony is a subsystem — `navigator.credentials`
  calls, CBOR/COSE key parsing, `clientDataHash`/`authData` verification, origin
  checks, counter checks — in a comment-free embedded runtime.
- a future authenticator would implement the same credential-verification
  shape (username/secret in, `Identity?` out — no protocol seam is shipped yet,
  see §core protocols). the login UX forks (password form vs. passkey button/
  conditional mediation) — an accepted fork, not an extension of `loginScreen`.

## Phases

### Phase 0 — Foundation (pure, no server changes)
- `Identity`, `Credential`, `AuthenticatedSession`, protocol set
- `constantTimeEquals` + `CSRFProtection.validate` switch
- `HTTPCookie` parse/build with full flag surface (now in `WebUIWire`)
- `InMemoryAuthSessionStore` (+ `AuthSessionStore` protocol; persistent
  stores are backend-provided — no database dependency in the core)
- rawdog Argon2id wrapper (`PasswordVerifier`, `PasswordRecord`, `Argon2Parameters`,
  dummy-record support)
- Swift Testing: cookie round-trips, session lifecycle, constant-time compare,
  Argon2 verify vectors

### Phase 1 — Server + wire (shipped)
- `swift run WebUIExample --auth` demonstrating login → dashboard → logout
- per-message render token on every `event`/`ping` (no `hello` auth message;
  the original one-shot handshake was superseded — see Decision 2); runtime +
  string pins updated; `navigate` carries the token too
- `requireRenderToken` default flipped to `true`; `requireSessionAtUpgrade`
  accept-time 403 gate added (default `false`, set `true` by the primary
  `AuthenticatedHostService` init); `RequestAuthorizer` /
  `SocketLifecycleObserver` seams wired by `HostAuthorizer` /
  `SessionLivenessObserver`; `HTTPRequest.header(_:)` / `cookieValue(named:)`
- connection gate at accept time, awaited-write responses, argon2 on a
  dedicated thread pool, `IdleSessionReaper` (60 s) and a 120 s read idle
- no `Origin`/`Host` comparison is shipped; the hand-rolled listener that once
  compared it was deleted, and the accept-time session gate returned later as
  the opt-in `requireSessionAtUpgrade` seam
- CSP delta: `form-action` on auth pages (`base-uri` on the login page)
- runtime: token-on-every-message; no queue scrub / reconnect cap
  (superseded — the server-side render-token gate is the replay defense)

### Phase 2 — UX + hardening
- shipped: `AuthDemo` login screen (`WebUIDocument(includeRuntime: false)`),
  `AuthenticatedCatalog` role guards (`Page.requiresRole`), `SessionPages` /
  `AuthenticatedHost` / `AuthenticatedHostService`, single-use pre-auth login
  CSRF (`SingleUseTokenStore` with per-key budget), `BoundedPasswordVerifier` +
  `PasswordThreadPoolService`, `LoginThrottle`, `RouterTable` +
  `SocketRevocationBus` teardown, passkey login/enrollment
- still planned: `next` allowlist, session-bound CSRF, reset/recovery, audit
  trail, secret persistence + rotation (Decision 4), backend-store sweep

### Phase 3 — Gates + operations
- new `auth-smoke` gate (separate from the untouched existing gates): seeded
  test user, login POST, authenticated WS round-trip, logout teardown, expiry
  redirect; fullstack + browser drivers gain a login step. today the example's
  ceremony is exercised by `Tests/WebUIAuthTests` and
  `designer/passkey-smoke.mjs`
- TLS/HSTS runbook, backup/restore, rotation runbook
- load test: Argon2 cap behavior under flooding

## Gate strategy (iterate, not extend)

The existing `smoke` gate pins **exactly 16** `data-component-id` attributes on
its page (`Plugins/WebUIGatePlugin/WebUIGatePlugin.swift`) and the
`fullstack-smoke`/`browser-smoke` drivers assert its document structure and
selectors. Those gates stay untouched — they are the framework gate. Auth gets
**its own** server and gate (`swift run WebUIExample --auth` +
`designer/passkey-smoke.mjs`) with a seeded credential, so the pinned count and
content signatures of the framework gate never move. The only shared assets the
auth gate reuses are the design system and the runtime pins.

## Risk register / explicitly open

- SMTP provider for reset email: named decision, isolated behind a mailer
  seam (v1 may ship a no-op/test double); not shipped.
- self-service registration: explicitly out of scope; members provisioned
  by staff in v1 (matches "issuing" framing).
- horizontal scale: the bundled store is in-memory and single-node; a
  multi-replica deployment requires sticky sessions or a shared session
  backend — out of scope, recorded.
- rate-limit tuning: defaults chosen conservatively; observable via audit.
- password reset/recovery, durable audit, and secret persistence/rotation:
  designed in this record, not implemented in the tree.
- passkey enrollment UX: v2, after the protocol surface proves out.
