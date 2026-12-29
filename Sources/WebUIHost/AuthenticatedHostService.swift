import Logging
import ServiceLifecycle
import WebUI
import WebUIServer
import WebUIAuth
import Synchronization

// MARK: - the hosting service
//
// the composition point, as a `Service`. before this file, `WebUIHost` could
// answer http as a `Responder` and nothing could host it: the websocket
// upgrade, the accept loop and the process lifecycle belonged to `WebUIServer`,
// and the example carried 309 lines of transport to bridge the two. this is
// that bridge, and it owns nothing the server already owns — the server keeps
// its accept loop, the reaper keeps its clock, and this type says which of them
// runs and in what order.
//
// third law: the loop lives inside `run()`, cleanup is the last thing `run()`
// does, cancellation is the shutdown door, and there is no `shutdown()`, no
// `atexit`, no `DispatchMain`, and no unstructured task that outlives the run.
// the two children are ordinary `Service`s in one `ServiceGroup`; the group's
// own shutdown cascade is what stops them, and the final sweep is the three
// lines after it returns.
//
// what makes it a *product* rather than a pair of loops: the authorizer hands
// the server the session the cookie resolves to (so a page's socket and its
// page agree by construction), the observer keeps the store registry's
// liveness table honest, and the reaper drops an idle session's store once its
// last socket is gone.
//
// MARK: - why this is not a `WebApp` yet
//
// `WebSceneItem` is a compile-time scene list: `.page(route, page.Type)` names a
// TYPE and calls its `static document(for:runtime:)`, and the other cases are
// equally type- or declaration-shaped. a host's route table is a *value* — one
// entry per `Page` a caller declared at run time, each answered by the host
// responder because only it can resolve the cookie, pick the session's store
// and render for that principal. `WebSceneItem` has no case for "GET this path,
// answered by this responder instance": `.post`/`.upload` pin a non-GET method,
// and `.sse` — the one instance-closure case that does answer a GET — hard-wires
// its body to `SSE.response`, so an html page cannot ride it.
//
// the narrowest seam that would close it is one enum case and one switch arm:
//
//     case responder(any RoutePath.Type, any Responder)          // WebSceneItem
//     // in WebApp.routes(for:):
//     case .responder(let path, let responder):
//         routes.append(Route(method: .get, pattern: path.pattern, responder: responder))
//
// with that, this type's `run()` becomes `try await app.run()` (the app's body
// is `[.responder("/", host), …]`, one per declaration, with `configuration`
// carrying `HostAuthorizer`/`SessionLivenessObserver`), and the server
// construction and the group below move into `WebApp` where every other product
// keeps them. it is not done here because `Sources/WebUIServer/` is a
// different slice's file set; until then the pieces this type owns are the
// host's own — its ports, its state layer, its reaper, its sweep — and the
// server and its group are the two lines the framework already owns everywhere
// else.

// MARK: - the two server seams, answered by the host

/// answers the server's ``RequestAuthorizer`` from the host's resolver.
///
/// the server asks this about two requests: the page route (stamped onto
/// `HTTPRequest.principal`) and the websocket upgrade. both are bare requests
/// whose identity is in the headers — `routePage` never parses a cookie map —
/// so the answer comes from the resolver, which reads the `cookie` header. a
/// resolver that throws answers "no session" here: the server's seam is
/// non-throwing by design, and a store failure must not become a socket the
/// page cannot open.
public struct HostAuthorizer: RequestAuthorizer {
	private let resolver: any PrincipalResolver

	/// the origins admitted on ``guardedPath``, normalized. nil disables the
	/// origin rule entirely, which is the 14.1 behaviour.
	public let allowedOrigins: Set<String>?

	/// the one path the origin rule applies to. a page request on any other
	/// path is answered from the resolver alone.
	public let guardedPath: String

	public init(
		resolver: any PrincipalResolver,
		allowedOrigins: Set<String>? = nil,
		guardedPath: String = "/ws"
	) {
		self.resolver = resolver
		self.allowedOrigins = allowedOrigins.map { Set($0.map(Self.normalizeOrigin)) }
		self.guardedPath = guardedPath
	}

	public func authorize(_ request: HTTPRequest) async -> SessionKey? {
		if let allowedOrigins, request.path == guardedPath {
			// a cross-site page cannot open a socket that speaks for the
			// visitor: neither an absent `Origin` nor one off the allowlist is
			// admitted. the server turns this nil into a 403 before the 101.
			let presented = Self.normalizeOrigin(request.header("origin") ?? "")
			guard !presented.isEmpty, allowedOrigins.contains(presented) else { return nil }
		}
		guard let principal = try? await resolver.principal(for: request) else { return nil }
		return SessionKey(hash: principal.session.tokenHash)
	}

	/// the canonical spelling an origin comparison runs on: trimmed,
	/// lowercased, with every trailing slash removed.
	public static func normalizeOrigin(_ origin: String) -> String {
		var value = origin.lowercased()
		while let first = value.first, first.isWhitespace { value.removeFirst() }
		while let last = value.last, last.isWhitespace || last == "/" { value.removeLast() }
		return value
	}
}

/// answers the server's ``RenderTokenAuthorizer`` from the host's router table,
/// ensuring a websocket frame's render token belongs to the session authenticated
/// at upgrade time.
public struct HostRenderTokenAuthorizer: RenderTokenAuthorizer {
	private let routers: any SessionRouterTable

	public init(routers: any SessionRouterTable) {
		self.routers = routers
	}

	public func owns(renderToken: String, session: SessionKey) async -> Bool {
		await routers.router(for: session, renderToken: RenderKey(value: renderToken)) != nil
	}
}

/// keeps the store registry's liveness table in step with the sockets the
/// server opened and closed.
///
/// the registry's eviction rule is "a live session is never reaped", and only
/// the transport knows when a page is on screen. this is the one writer of that
/// fact: `markLive` before a frame is read, `markClosed` after the last one.
/// a reference type on purpose: the connection map must be one map, and a
/// struct copy would fork it — the copy would hold no tokens and a revocation
/// could never close a socket the original tracked.
public final class SessionLivenessObserver: SocketLifecycleObserver, Sendable {
	private let stores: SessionStores
	/// when present, every open socket is registered under its session so a
	/// revocation can close it now instead of waiting for its next frame.
	private let revocation: (any RevocationBus)?
	/// connection id → the token the bus owns, so close untracks exactly one.
	private let connections = Mutex<[UInt64: ConnectionToken]>([:])

	public init(stores: SessionStores, revocation: (any RevocationBus)? = nil) {
		self.stores = stores
		self.revocation = revocation
	}

	public func socketOpened(
		session: SessionKey,
		connection: UInt64,
		close: @escaping @Sendable () -> Void
	) async {
		stores.markLive(session)
		guard let revocation else { return }
		let token = ConnectionToken(id: connection, close: close)
		connections.withLock { $0[connection] = token }
		await revocation.track(token, session: session)
	}

	public func socketClosed(session: SessionKey, connection: UInt64) async {
		let token = connections.withLock { $0.removeValue(forKey: connection) }
		if let token { await revocation?.untrack(token) }
		stores.markClosed(session)
	}
}

// MARK: - AuthenticatedHostService

/// a hosted authenticated app: the server, the host's four ports and the
/// per-session state layer, started and stopped as one `Service`.
///
/// ```swift
/// let service = AuthenticatedHostService(
///     resolver: CookieSessionResolver(store: sessions),
///     routers: RouterTable(),
///     revocation: SocketRevocationBus(),
///     sessions: resolver,
///     config: WebUIServerConfig(port: 9091)
/// ) { pages in
///     [pages.page(Dashboard(), at: "/", title: "Member Dashboard")]
/// }
/// try await ServiceGroup(
///     services: [service],
///     gracefulShutdownSignals: [.sigterm, .sigint]
/// ).run()
/// ```
///
/// the page declarations are a closure over the session layer rather than a
/// list, because a page that renders a session's own store has to be built
/// *from* that layer — passing `[Page]` in would mean the caller had already
/// resolved the store it cannot yet see.
public struct AuthenticatedHostService: Service, Sendable {
	/// the composition the service runs: resolver, catalog, router table,
	/// revocation and the state layer.
	public let host: AuthenticatedHost

	/// the server. exposed so a host can read `connectedPages`, stop it
	/// directly, or hand it a route of its own — the service does not hide the
	/// transport it owns.
	public let server: WebUIServer

	/// the config the server was built with, authorizer and observer included.
	public let config: WebUIServerConfig

	/// how long one graceful shutdown may take before the group escalates to
	/// cancellation. a bound is a safety net, not a shutdown strategy: the
	/// server closes its listener and the reaper returns on its own.
	public let shutdownGrace: Duration

	/// additional services composed into the same `ServiceGroup` — room
	/// storage, the room directory, the presence beacon. one group, because a
	/// second group would be a second lifecycle to stop.
	public let extras: [any Service]

	private let logger: Logger

	/// build the whole product from its ports.
	///
	/// `routes` declares the pages: it receives the session layer and returns
	/// the catalog's declarations, so a page value never has to be built before
	/// the store it renders is reachable.
	///
	/// `requireRenderToken` defaults to `true`; an authenticated host gates
	/// `/ws` at accept time via `requireSessionAtUpgrade = true`, so an
	/// anonymous upgrade is refused with 403 before a socket is ever opened.
	public init(
		resolver: any PrincipalResolver,
		routers: any SessionRouterTable,
		revocation: any RevocationBus,
		sessions: any SessionRevocation,
		stores: SessionStores = SessionStores(),
		loginPath: String = "/login",
		cookieName: String = CookieSessionResolver.defaultCookieName,
		secureCookies: Bool = true,
		config: WebUIServerConfig = WebUIServerConfig(),
		shutdownGrace: Duration = .seconds(5),
		logger: Logger = Logger(label: "webui.host"),
		extraRoutes: [Route] = [],
		unauthenticated: UnauthenticatedPolicy? = nil,
		forbidden: ForbiddenPolicy = .notFound,
		notFound: (@Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse)? = nil,
		routes: @Sendable (SessionPages) -> [Page]
	) {
		let pages = SessionPages(
			stores: stores,
			// the caps the config names are the numbers the table enforces, so
			// the router the server dispatches through is built from them.
			events: EventRouter(maxHandlers: config.maxHandlers, maxSessions: config.maxSessions),
			routers: routers
		)
		let declarations = routes(pages)
		let catalog = AuthenticatedCatalog(
			pages: declarations,
			loginPath: loginPath,
			table: routers,
			unauthenticated: unauthenticated,
			forbidden: forbidden
		)
		let host = AuthenticatedHost(
			resolver: resolver,
			catalog: catalog,
			routers: routers,
			revocation: revocation,
			sessions: sessions,
			loginPath: loginPath,
			cookieName: cookieName,
			secureCookies: secureCookies,
			pages: pages
		)
		var serverConfig = config
		// a caller that built its own authorizer keeps it: the origin guard is
		// a composition the app may need to widen or narrow, and overwriting it
		// forces that consumer back onto a hand-rolled host.
		serverConfig.authorizer = config.authorizer ?? HostAuthorizer(resolver: resolver)
		serverConfig.socketObserver = SessionLivenessObserver(stores: stores, revocation: revocation)
		serverConfig.renderTokenAuthorizer = HostRenderTokenAuthorizer(routers: routers)
		serverConfig.requireSessionAtUpgrade = true
		self.init(
			host: host,
			// one dispatch table: the server routes events through `pages.events`,
			// and every render pass registers into the `RenderContext` the server
			// established for the request — which names that same router. handing
			// the router over keeps a deployment's host-table registrations
			// reachable, and the pass keeps the render and the socket on one
			// table even when a page wraps a context of its own.
			server: WebUIServer(
				router: Self.routeTable(
					declarations,
					host: host,
					extraRoutes: extraRoutes,
					notFound: notFound,
					resolver: resolver
				),
				eventRouter: pages.events,
				config: serverConfig,
				logger: logger
			),
			config: serverConfig,
			shutdownGrace: shutdownGrace,
			logger: logger
		)
	}

	/// host a composition that was assembled elsewhere — the seam a test uses
	/// to inspect the ports the service runs, and a deployment uses when its
	/// catalog is not `AuthenticatedCatalog`.
	public init(
		host: AuthenticatedHost,
		server: WebUIServer,
		config: WebUIServerConfig = WebUIServerConfig(),
		shutdownGrace: Duration = .seconds(5),
		logger: Logger = Logger(label: "webui.host"),
		extras: [any Service] = []
	) {
		self.host = host
		self.server = server
		self.config = config
		self.shutdownGrace = shutdownGrace
		self.logger = logger
		self.extras = extras
	}

	// MARK: the route table

	/// one route per declared page, all of them answered by the host.
	///
	/// the table exists so the server's own router knows which paths are its
	/// business; the host re-decides, against the *same* path, who may see them.
	/// a path the table does not carry is the server's 404 before a principal is
	/// ever resolved — the cheapest refusal there is.
	///
	/// `extraRoutes` ride alongside the page routes (after them, so a wildcard
	/// catch-all never shadows a declared page), and `notFound` adds a
	/// catch-all pair covering every non-root path and the root itself.
	private static func routeTable(
		_ declarations: [Page],
		host: AuthenticatedHost,
		extraRoutes: [Route],
		notFound: (@Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse)?,
		resolver: any PrincipalResolver
	) -> Router {
		var routes: [Route] = []
		for declaration in declarations {
			routes.append(Route(method: .get, pattern: declaration.pattern, responder: host))
		}
		routes.append(contentsOf: extraRoutes)
		if let notFound {
			let responder = NotFoundResponder(resolver: resolver, handler: notFound)
			routes.append(Route(method: .get, pattern: "/*rest", responder: responder))
			routes.append(Route(method: .get, pattern: "/", responder: responder))
		}
		return Router(routes)
	}

	// MARK: broadcast / refresh

	/// push typed patches to every socket the host's server holds.
	public func broadcast(_ patches: [FragmentPatch]) async {
		await server.broadcast(patches)
	}

	/// re-render one render session's remembered page and fan the diff out.
	public func refresh(session: RenderSessionID) async {
		await server.refresh(session: session)
	}

	/// re-render every live session's page and push each session's diff to that
	/// session's own sockets — one loop per session, so no session's bytes can
	/// reach another session's socket.
	///
	/// the diff is computed by ``SessionPages/refreshAll()`` (each loop rendered
	/// against its own store and baseline) and pushed through
	/// ``WebUIServer/push(_:to:)-(updates:session:)`` once per render session the
	/// loop has rendered under: a session with two tabs open updates both, and a
	/// session with no socket bound to it reaches nobody.
	public func refreshAllSessions() async {
		for (key, fragments) in await host.pages.refreshAll() {
			for renderSession in host.pages.renderSessions(for: key) {
				await server.push(fragments, to: renderSession)
			}
		}
	}

	// MARK: run

	/// run the server and the reaper until the enclosing group shuts down.
	///
	/// the group handles both doors: the enclosing group's graceful shutdown
	/// cascades into this one (a nested `ServiceGroup` sees the parent's
	/// manager), and a cancelled run cancels the children. either way `run()`
	/// returns, and the sweep below is the cleanup the third law asks for.
	public func run() async throws {
		logger.info("webui host: starting")

		// the listener is declared last: the group stops services in reverse
		// declaration order, so the listener is down before the reaper or an
		// app service a request might still use stops.
		var configuration = ServiceGroupConfiguration(
			services: [
				IdleSessionReaper(stores: host.stores, routers: host.routers, logger: logger),
			] + extras + [
				WebUIServerService(server: server, logger: logger),
			],
			logger: logger
		)
		configuration.maximumGracefulShutdownDuration = shutdownGrace
		let group = ServiceGroup(configuration: configuration)

		var failure: (any Error)?
		do {
			try await group.run()
		} catch is CancellationError {
			// the enclosing group asked for exactly this: the listener is down
			// and the reaper has swept.
		} catch {
			failure = error
		}

		await endEverySession()
		if let failure { throw failure }
		logger.info("webui host: stopped")
	}

	/// the cleanup at the end of `run()`.
	///
	/// a stopped server leaves no socket, but the handler tables and the store
	/// registry outlive it as ordinary values: a control's closure holds its
	/// store's binding, and a process that keeps running would keep every
	/// session's state alive for nobody. one sweep ends both.
	private func endEverySession() async {
		for key in host.stores.sessions {
			await host.routers.drop(session: key)
			host.pages.forget(key)
			host.stores.remove(key)
		}
	}
}

// MARK: - NotFoundResponder

/// the catch-all route's responder: resolve the optional principal through the
/// service's resolver, then hand the app's `notFound` closure the request.
private struct NotFoundResponder: Responder {
	let resolver: any PrincipalResolver
	let handler: @Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let principal = try? await resolver.principal(for: request)
		return try await handler(request, principal)
	}
}
