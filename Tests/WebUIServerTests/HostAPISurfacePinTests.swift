import Foundation
import Testing
import Synchronization
import NIOHTTP1
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - WebUIHost public API surface pins
//
// `APISurfaceTests` pins the core's surface; the `WebUIHost` target — the one
// module that knows `WebUIServer` and `WebUIAuth` together — had no pin suite.
// this file is its compile-time caret set: every port protocol, its concrete
// conformer, the catalog/redirect policies and the host composition are
// referenced with their real labels, so a parameter or label change stops the
// build. `StorageError` (`WebUIServer`, `DocumentWALStore.swift`) lives here
// too because this target is the one that links both modules.

// MARK: - conformers and helpers

/// a resolver that answers a fixed principal: the `PrincipalResolver` witness.
private struct PinHostResolver: PrincipalResolver {
	let answer: AuthContext?

	init(_ answer: AuthContext? = nil) {
		self.answer = answer
	}

	func principal(for request: HTTPRequest) async throws -> AuthContext? {
		answer
	}
}

/// a catalog with no page: the `PageCatalog` witness, anonymous door included.
private struct PinHostCatalog: PageCatalog {
	func responder(for path: String, principal: AuthContext) async throws -> Responder? {
		nil
	}
}

/// a persistence conformer that accepts everything.
private struct PinMemoryPersistence: DocumentPersistence {
	func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		(nil, [])
	}

	func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError) {}

	func compact(roomID: String, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError) {}
}

/// a persistence conformer that reports one failure per door.
private struct PinFailingPersistence: DocumentPersistence {
	func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		throw .quotaExceeded
	}

	func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError) {
		throw .lockContention
	}

	func compact(roomID: String, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError) {
		throw .ioFailed
	}
}

/// the three `StorageError` cases, exhaustively: a fourth case fails to compile.
private func storageErrorRank(_ error: StorageError) -> Int {
	switch error {
	case .quotaExceeded: return 0
	case .lockContention: return 1
	case .ioFailed: return 2
	}
}

/// the two `SessionPageError` cases, exhaustively.
private func sessionPageErrorRank(_ error: SessionPageError) -> Int {
	switch error {
	case .stateTypeConflict: return 0
	case .renderBusy: return 1
	}
}

/// the three `UnauthenticatedPolicy` cases, exhaustively.
private func unauthenticatedRank(_ policy: UnauthenticatedPolicy) -> Int {
	switch policy {
	case .redirect: return 0
	case .redirectPreservingNext: return 1
	case .custom: return 2
	}
}

/// the two `ForbiddenPolicy` cases, exhaustively.
private func forbiddenRank(_ policy: ForbiddenPolicy) -> Int {
	switch policy {
	case .notFound: return 0
	case .respond: return 1
	}
}

private func pinPrincipal(roles: Set<String> = [Role.member]) -> AuthContext {
	let now = Date(timeIntervalSince1970: 1_700_000_000)
	let session = AuthenticatedSession(
		id: [1], tokenHash: [2], identityID: "u1", csrfSeed: [3],
		createdAt: now, expiresAt: now.addingTimeInterval(3_600), lastSeenAt: now
	)
	return AuthContext(session: session, identity: Identity(id: "u1", roles: roles))
}

// MARK: - the ports

@Test("WebUIHost pins the port protocols and their concrete conformers")
func hostPortPins() async throws {
	let principal = pinPrincipal()
	let request = HTTPRequest(path: "/dashboard")

	// PrincipalResolver / PageCatalog: the two read ports.
	let resolver: any PrincipalResolver = PinHostResolver(principal)
	let resolved = try await resolver.principal(for: request)
	#expect(resolved?.session.identityID == "u1")
	let anonymous: any PrincipalResolver = PinHostResolver(nil)
	let unresolved = try await anonymous.principal(for: request)
	#expect(unresolved == nil)
	let catalog: any PageCatalog = PinHostCatalog()
	let guardedAnswer = try await catalog.responder(for: "/dashboard", principal: principal)
	#expect(guardedAnswer == nil)
	let anonymousAnswer = try await catalog.responder(for: "/public")
	#expect(anonymousAnswer == nil, "the anonymous door defaults to nil")

	// SessionRouterTable / RouterTable: bind, resolve, drop.
	let table = RouterTable(maxRendersPerSession: 4)
	#expect(table.maxRendersPerSession == 4)
	let key = SessionKey(hash: [1, 2, 3])
	let renderKey = RenderKey(value: "rt-1")
	#expect(await table.router(for: key, renderToken: renderKey) == nil)
	let router = EventRouter(maxHandlers: 64, maxSessions: 8)
	await table.bind(router, session: key, renderToken: renderKey)
	let bound = try #require(await table.router(for: key, renderToken: renderKey))
	#expect(bound.liveToken == renderKey)
	#expect(bound.needsRefresh == false)
	#expect(bound.router === router)
	await table.drop(session: key)
	#expect(await table.router(for: key, renderToken: renderKey) == nil)
	let sessionTable: any SessionRouterTable = table
	#expect(await sessionTable.router(for: key, renderToken: renderKey) == nil)

	// RevocationBus / SocketRevocationBus: track, revoke, count.
	let bus = SocketRevocationBus()
	let closed = Mutex(0)
	let token = ConnectionToken.next { closed.withLock { $0 += 1 } }
	await bus.track(token, session: key)
	#expect(await bus.connectionCount(for: key) == 1)
	#expect(await bus.trackedCount == 1)
	await bus.untrack(ConnectionToken.next {})
	#expect(await bus.trackedCount == 1, "an untracked connection closes nothing")
	await bus.revoke(session: key)
	#expect(closed.withLock { $0 } == 1)
	#expect(await bus.trackedCount == 0)
	let revocationBus: any RevocationBus = bus
	await revocationBus.revoke(session: key)
	#expect(closed.withLock { $0 } == 1, "a second revoke closes nothing twice")
	#expect(ConnectionToken(id: 9, close: {}) == ConnectionToken(id: 9, close: {}))
	#expect(ConnectionToken(id: 9, close: {}) != ConnectionToken(id: 10, close: {}))

	// SessionRevocation / CookieSessionResolver: the cookie → principal join.
	let store = InMemoryAuthSessionStore()
	let cookieResolver = CookieSessionResolver(store: store)
	#expect(CookieSessionResolver.defaultCookieName == "auth")
	#expect(cookieResolver.cookieName == "auth")
	#expect(cookieResolver.identities == nil)
	let noCookie = try await cookieResolver.principal(for: HTTPRequest(path: "/"))
	#expect(noCookie == nil)
	let badCookie = try await cookieResolver.principal(for: HTTPRequest(path: "/", headers: HTTPHeaders([("cookie", "auth=not-a-token")])))
	#expect(badCookie == nil)
	let sessionRevocation: any SessionRevocation = cookieResolver
	try await sessionRevocation.endSession(tokenHash: [UInt8](repeating: 3, count: 32))
	try await cookieResolver.endSession(tokenHash: [UInt8](repeating: 3, count: 32))

	// IdentityDirectory / DictionaryIdentityDirectory: both identity doors.
	let directory: any IdentityDirectory = DictionaryIdentityDirectory([
		Identity(subject: SubjectID("acct-1"), roles: ["admin"]),
	])
	let foundById = try await directory.identity(for: "acct-1")
	let foundBySubject = try await directory.identity(for: SubjectID("acct-1"))
	let missing = try await directory.identity(for: "missing")
	#expect(foundById?.roles == ["admin"])
	#expect(foundBySubject?.id == "acct-1")
	#expect(missing == nil)
	#expect(SubjectID("acct-1").rawValue == "acct-1")
	#expect(Identity(subject: SubjectID("acct-1")).subjectID == SubjectID("acct-1"))

	// LifecycleClock / IdleSessionReaper: the injected cadence.
	let clock: any LifecycleClock = ContinuousLifecycleClock()
	let stores = SessionStores()
	let reaper = IdleSessionReaper(stores: stores, interval: .seconds(30), clock: clock)
	#expect(reaper.interval == .seconds(30))
	#expect(reaper.stores.sessions.isEmpty)
}

// MARK: - catalog, redirects and dispatch

@Test("WebUIHost pins the catalog, redirect and dispatch doors")
func hostCatalogAndDispatchPins() async throws {
	let principal = pinPrincipal()
	let renderToken = RenderToken("rt-1")

	// SameOriginPath: the login redirect's validation and encoding.
	#expect(SameOriginPath.validate("/dashboard") == "/dashboard")
	#expect(SameOriginPath.validate("//evil.example") == nil)
	#expect(SameOriginPath.validate("https://evil.example") == nil)
	#expect(SameOriginPath.validate("/a\\b") == nil)
	#expect(SameOriginPath.percentEncode("a b") == "a%20b")
	#expect(SameOriginPath.percentEncode("/") == "%2F")
	#expect(SameOriginPath.loginRedirect(loginPath: "/login", path: "/dash", query: ["a": "1"]) == "/login?next=%2Fdash%3Fa%3D1")
	#expect(SameOriginPath.loginRedirect(loginPath: "/login", path: "/login") == "/login")
	#expect(SameOriginPath.loginRedirect(loginPath: "//evil", path: "/dash") == "/login?next=%2Fdash")

	// the two policies: exhaustive switches pin their cases.
	#expect(unauthenticatedRank(.redirect(to: "/login")) == 0)
	#expect(unauthenticatedRank(.redirectPreservingNext(to: "/login")) == 1)
	#expect(unauthenticatedRank(.custom { _ in HTTPResponse(status: .ok) }) == 2)
	#expect(forbiddenRank(.notFound) == 0)
	#expect(forbiddenRank(.respond { _, _ in HTTPResponse(status: .ok) }) == 1)

	// Page / AuthenticatedCatalog / StaticCatalog.
	let guarded = Page(pattern: PathPattern("/dashboard"), requiresRole: "admin") { request in
		request.render(on: EventRouter()) { Text("guarded") }
	}
	#expect(guarded.admits(pinPrincipal(roles: ["admin"])))
	#expect(!guarded.admits(principal))
	#expect(Page(pattern: "/open") { request in
		request.render(on: EventRouter()) { Text("open") }
	}.admits(principal))
	let pages = AuthenticatedCatalog(
		pages: [guarded],
		loginPath: "/login",
		table: RouterTable(),
		unauthenticated: nil,
		forbidden: .notFound
	)
	#expect(pages.loginPath == "/login")
	#expect(pages.page(for: "/dashboard")?.pattern.pattern == "/dashboard")
	#expect(pages.page(for: "/missing") == nil)
	#expect(pages.pages.count == 1)
	let staticPages = StaticCatalog(pages: [:], fallback: nil)
	let knownAnswer = try await staticPages.responder(for: "/x", principal: principal)
	let anonymousStatic = try await staticPages.responder(for: "/x")
	#expect(knownAnswer == nil)
	#expect(anonymousStatic == nil)

	// PageRequest / RenderedPage: the render plumbing.
	let pageRequest = PageRequest(path: "/dashboard", query: ["a": "1"], principal: principal, renderToken: renderToken)
	#expect(pageRequest.path == "/dashboard")
	#expect(pageRequest.query == ["a": "1"])
	#expect(pageRequest.renderSession == RenderSessionID("rt-1"))
	#expect(pageRequest.subjectID == SubjectID("u1"))
	let rendered = pageRequest.render(on: EventRouter()) { Text("body") }
	#expect(rendered.html.html == "body")
	#expect(rendered.renderToken == renderToken)
	#expect(rendered.router.maxHandlers > 0)
	let explicitRendered = RenderedPage(html: UnsafeMarkup.trusted("<p>x</p>"), router: EventRouter(), renderToken: renderToken)
	#expect(explicitRendered.html.html == "<p>x</p>")

	// HostAuthorizer / HostRenderTokenAuthorizer.
	#expect(HostAuthorizer.normalizeOrigin("  HTTPS://Example.COM/ ") == "https://example.com")
	let authorizer = HostAuthorizer(
		resolver: PinHostResolver(principal),
		allowedOrigins: ["https://app.example/"],
		guardedPath: "/ws"
	)
	#expect(authorizer.allowedOrigins == ["https://app.example"])
	#expect(authorizer.guardedPath == "/ws")
	let admitted = await authorizer.authorize(HTTPRequest(path: "/ws", headers: HTTPHeaders([("origin", "https://app.example")])))
	#expect(admitted?.hash == [2], "the server's session key is the resolver's token hash")
	let crossSite = await authorizer.authorize(HTTPRequest(path: "/ws", headers: HTTPHeaders([("origin", "https://evil.example")])))
	#expect(crossSite == nil, "a cross-site origin is refused before the resolver is consulted")
	let tokenAuthorizer = HostRenderTokenAuthorizer(routers: RouterTable())
	#expect(await tokenAuthorizer.owns(renderToken: "rt-1", session: SessionKey(hash: [1])) == false)

	// EventDispatch / HostedDocument / PageSeed.
	let dispatch = EventDispatch(outcome: .fragments([]), refreshedToken: nil)
	#expect(dispatch.isRefused == false)
	#expect(dispatch.refreshedToken == nil)
	#expect(EventDispatch.tokenRefusalCode == "token")
	#expect(EventDispatch(outcome: .fail(code: EventDispatch.tokenRefusalCode, message: "gone")).isRefused)
	#expect(!EventDispatch(outcome: .unchanged).isRefused)
	#expect(EventDispatch(outcome: .unchanged, refreshedToken: RenderKey(value: "rt-2")).refreshedToken == RenderKey(value: "rt-2"))
	let hosted = HostedDocument(body: "<p>x</p>", renderToken: renderToken)
	#expect(hosted.body == "<p>x</p>")
	#expect(hosted.renderToken == renderToken)
	let seed = PageSeed(from: principal)
	#expect(seed.identityID == "u1")
	#expect(seed.roles == ["member"])
	#expect(seed.sessionKey.hash == [2])
	#expect(seed.principal.identityID == "u1")
	#expect(PageSeed(sessionKey: SessionKey(hash: [9]), identityID: "u1", roles: ["admin"]).roles == ["admin"])
}

// MARK: - the host composition

@Test("WebUIHost pins the host composition and the service doors")
func hostCompositionPins() async throws {
	let principal = pinPrincipal()
	let stores = SessionStores()
	let router = RouterTable()
	let events = EventRouter()
	let pages = SessionPages(stores: stores, events: events, routers: router)
	#expect(pages.stores.sessions.isEmpty)
	#expect(pages.events === events)

	let resolver = CookieSessionResolver(store: InMemoryAuthSessionStore())
	let catalog = StaticCatalog(pages: [:])
	let bus = SocketRevocationBus()
	let host = AuthenticatedHost(
		resolver: resolver,
		catalog: catalog,
		routers: router,
		revocation: bus,
		sessions: resolver,
		loginPath: "/sign-in",
		cookieName: "sid",
		secureCookies: false,
		pages: pages
	)
	#expect(host.loginPath == "/sign-in")
	#expect(host.cookieName == "sid")
	#expect(host.secureCookies == false)
	#expect(host.activeSessions.isEmpty)
	#expect(host.stores.sessions.isEmpty)
	#expect(host.pages === pages)
	let defaults = AuthenticatedHost(
		resolver: resolver,
		catalog: catalog,
		routers: router,
		revocation: bus,
		sessions: resolver,
		pages: pages
	)
	#expect(defaults.loginPath == "/login")
	#expect(defaults.cookieName == CookieSessionResolver.defaultCookieName)
	#expect(defaults.secureCookies == true)

	// PageActions / PageScope: the mutate-and-ship door.
	let actions = PageActions<Int>(revision: 7, commit: { _ in }, patch: { [] })
	#expect(actions.revision == 7)
	let click = EventData(component: ComponentID(seed: "pin"), event: .click, data: [:])
	let handler: OutcomeHandler = actions.handler { state in state += 1 }
	let outcome = try await handler(click)
	if case .fragments(let updates) = outcome {
		#expect(updates.isEmpty)
	} else {
		#expect(Bool(false), "a page action answers its patch as fragments")
	}
	let eventHandler: OutcomeHandler = actions.handler { _, state in state += 1 }
	let eventOutcome = try await eventHandler(click)
	if case .fragments = eventOutcome {
		#expect(true)
	} else {
		#expect(Bool(false), "the event-reading handler answers fragments too")
	}
	#expect(PageScope.current == nil)
	#expect(PageScope.actions(of: Int.self) == nil)
	let anyActions: any AnyPageActions = actions
	#expect(anyActions.revision == 7)

	// PasswordLoginCeremony: the scope, the fields and the account value.
	#expect(PasswordLoginCeremony.Scope.login.rawValue == "login")
	#expect(PasswordLoginCeremony.Scope.logout.rawValue == "logout")
	#expect(PasswordLoginCeremony.usernameField.wireName == "username")
	#expect(PasswordLoginCeremony.passwordField.wireName == "password")
	#expect(PasswordLoginCeremony.passwordField.inputKind == .password)
	let record = PasswordRecord(salt: try PasswordVerifier.makeSalt(), hash: [UInt8]("pw".utf8), parameters: .interactive)
	let account = PasswordLoginCeremony.Account(identityID: "u1", username: "ada", roles: ["admin"], record: record)
	#expect(account.identityID == "u1")
	#expect(account.username == "ada")
	#expect(account.roles == ["admin"])
	#expect(account.record.parameters == .interactive)

	// PasswordThreadPoolService: the pool and its executor door.
	let service = PasswordThreadPoolService(numberOfThreads: 1)
	let executor: NIOPasswordWorkExecutor = service.executor
	_ = service.pool
	_ = executor

	// HostRoomAuthorizer: the room policy seam, string and typed doors.
	#expect(await HostRoomAuthorizer.denyAll.role(for: "session", roomID: RoomID("docs:main")) == nil)
	let roomPolicy = HostRoomAuthorizer { sessionID, roomID in
		(sessionID == "sess" && roomID == RoomID(namespace: "docs", name: "main")) ? .editor : nil
	}
	#expect(await roomPolicy.role(for: "sess", roomID: "docs:main") == .editor)
	#expect(await roomPolicy.role(for: "other", roomID: RoomID("docs:main")) == nil)
	#expect(RoomRole.editor.canCommitDurableOps)
	#expect(!RoomRole.viewer.canCommitDurableOps)

	// SessionLivenessObserver: the registry's liveness writer.
	let observer = SessionLivenessObserver(stores: stores, revocation: bus)
	let plainObserver = SessionLivenessObserver(stores: stores)
	_ = observer
	_ = plainObserver

	// WebUIServerConfig: the preset the host ships.
	let pi5 = WebUIServerConfig.pi5_2GB()
	#expect(pi5.port == 9090)
	#expect(WebUIServerConfig().port == 9090)
	_ = principal
}

// MARK: - StorageError and SessionPageError

@Test("WebUIServer pins StorageError and the persistence port's typed throws")
func storageErrorPins() async throws {
	#expect(storageErrorRank(.quotaExceeded) == 0)
	#expect(storageErrorRank(.lockContention) == 1)
	#expect(storageErrorRank(.ioFailed) == 2)
	#expect(StorageError.quotaExceeded != StorageError.lockContention)
	#expect(StorageError.ioFailed == .ioFailed)

	// the port's typed-throws witnesses accept every door.
	let persistence: any DocumentPersistence = PinMemoryPersistence()
	let loaded = try await persistence.load(roomID: "room")
	#expect(loaded.snapshot == nil)
	#expect(loaded.walOps.isEmpty)
	try await persistence.appendWAL(roomID: "room", frame: [1, 2, 3])
	try await persistence.compact(roomID: "room", snapshot: [4], throughSeq: 9)
	// the RoomID door forwards to the string witness.
	let scoped = try await persistence.load(roomID: RoomID("docs:main"))
	#expect(scoped.snapshot == nil)
	try await persistence.appendWAL(roomID: RoomID(namespace: "docs", name: "main"), frame: [5])
	try await persistence.compact(roomID: RoomID("docs:main"), snapshot: [6], throughSeq: 10)

	// every door carries its own failure through the typed throws.
	do {
		_ = try await PinFailingPersistence().load(roomID: "room")
		#expect(Bool(false), "a quota refusal must throw")
	} catch {
		#expect(String(describing: error) == "quotaExceeded")
	}
	do {
		try await PinFailingPersistence().appendWAL(roomID: "room", frame: [1])
		#expect(Bool(false), "a lock refusal must throw")
	} catch {
		#expect(String(describing: error) == "lockContention")
	}
	do {
		try await PinFailingPersistence().compact(roomID: "room", snapshot: [1], throughSeq: 1)
		#expect(Bool(false), "an io refusal must throw")
	} catch {
		#expect(String(describing: error) == "ioFailed")
	}
}

@Test("WebUIHost pins SessionPageError's cases")
func sessionPageErrorPins() {
	let errors: [SessionPageError] = [.stateTypeConflict, .renderBusy]
	#expect(errors.map(sessionPageErrorRank) == [0, 1])
	#expect(String(describing: SessionPageError.stateTypeConflict) == "stateTypeConflict")
	#expect(String(describing: SessionPageError.renderBusy) == "renderBusy")
	let anyError: any Error = SessionPageError.renderBusy
	#expect(String(describing: anyError) == "renderBusy")
	let pageScopeAction = PageActions<String>(revision: 0, commit: { _ in }, patch: { [] })
	#expect(pageScopeAction.revision == 0)
}
