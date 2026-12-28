import Foundation
import NIOHTTP1
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - G1-HOST-AUTH magnet
//
// the paved road for a multi-route authenticated app: `SessionPages.render`
// binds its own render token, a second render for the same session can swap
// the page value without losing state or baseline, a cookie-less synthetic
// refresh authenticates from `request.principal`, and the catalog's policies
// let an app answer anonymous/forbidden/custom-not-found requests without
// hand-wiring the host.

@Suite("composable host magnet")
struct ComposableHostMagnetTests {

	@Test("SessionPages.render binds its render token even without the catalog")
	func directRenderBindsRenderToken() async throws {
		let store = InMemoryAuthSessionStore()
		let login = try await Fixture.logIn(store: store)
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let resolver = CookieSessionResolver(store: store)
		let host = AuthenticatedHost(
			resolver: resolver,
			catalog: StaticCatalog(pages: [:]),
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: resolver,
			secureCookies: false,
			pages: pages
		)
		let token = RenderToken("direct-token")
		let tokenKey = RenderKey(value: token.value)
		let event = EventData(component: ComponentID(seed: "press"), event: .click)

		// prove-it-red: with nothing bound, a frame is a token refusal.
		let before = await host.dispatch(event, session: login.sessionKey, renderToken: tokenKey)
		#expect(before.isRefused)

		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: token
		)
		let rendered = try await pages.render(ClickPage(), for: request)
		#expect(rendered.html.html.contains("count 0"))

		let after = await host.dispatch(event, session: login.sessionKey, renderToken: tokenKey)
		#expect(!after.isRefused, "a direct render binds its token into the router table")
	}

	@Test("a second render swaps the page value while keeping store and baseline")
	func secondRenderSwapsPageValue() async throws {
		let store = InMemoryAuthSessionStore()
		let login = try await Fixture.logIn(store: store)
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let principal = AuthContext(session: login.session, identity: Identity(id: "alice"))

		let firstPage = pages.page(PayloadPage(label: "first-payload"), at: "/", title: "First")
		let secondPage = pages.page(PayloadPage(label: "second-payload"), at: "/", title: "Second")

		let firstRequest = PageRequest(
			path: "/",
			principal: principal,
			renderToken: RenderToken("first-token")
		)
		let firstRender = try await firstPage.render(firstRequest)
		#expect(firstRender.html.html.contains("first-payload"))

		let stateStore = try await pages.store(for: login.sessionKey) { PayloadPage.State() }
		stateStore.commit { $0.count = 7 }

		let secondRequest = PageRequest(
			path: "/",
			principal: principal,
			renderToken: RenderToken("second-token")
		)
		let secondRender = try await secondPage.render(secondRequest)
		#expect(secondRender.html.html.contains("second-payload"))
		#expect(!secondRender.html.html.contains("first-payload"))
		#expect(secondRender.html.html.contains("count 7"), "the session's store survived the page swap")

		// the render baseline survived too: after another commit the refresh is
		// a control fragment, not the whole page region a fresh loop answers.
		stateStore.commit { $0.count = 8 }
		let refreshed = await pages.refreshAll()
		let entry = try #require(refreshed.first { $0.0 == login.sessionKey })
		let ids = entry.1.map(\.id)
		#expect(!ids.isEmpty)
		#expect(!ids.contains(WebUIServer.pageRegion.idToken))
		#expect(entry.1.contains { $0.html.contains("count 8") })
	}

	@Test("a cookie-less principal authenticates an active session and fails closed otherwise")
	func syntheticRefreshPrincipal() async throws {
		let store = InMemoryAuthSessionStore()
		let login = try await Fixture.logIn(store: store, identityID: "alice")
		let resolver = CookieSessionResolver(
			store: store,
			identities: Fixture.directory([("alice", [Role.member])])
		)

		let synthetic = HTTPRequest(method: .get, path: "/", principal: login.sessionKey)
		let resolved = try #require(try await resolver.principal(for: synthetic))
		#expect(resolved.session.identityID == "alice")
		#expect(resolved.session.tokenHash == login.session.tokenHash)
		#expect(resolved.identity?.roles == [Role.member])

		// an expired session is rejected and cleaned up through the same path.
		let expiredStore = InMemoryAuthSessionStore()
		let expired = try await Fixture.logIn(store: expiredStore, expiresAt: Date().addingTimeInterval(-1))
		let expiredResolver = CookieSessionResolver(store: expiredStore)
		let expiredRequest = HTTPRequest(method: .get, path: "/", principal: expired.sessionKey)
		#expect(try await expiredResolver.principal(for: expiredRequest) == nil)
		#expect(try await expiredStore.find(tokenHash: expired.session.tokenHash) == nil)

		// an invalidated session is rejected.
		let revoked = try await Fixture.logIn(store: store, identityID: "bob")
		try await resolver.endSession(tokenHash: revoked.session.tokenHash)
		let revokedRequest = HTTPRequest(method: .get, path: "/", principal: revoked.sessionKey)
		#expect(try await resolver.principal(for: revokedRequest) == nil)

		// a cookie that is present but invalid must not fall back to principal.
		let stale = HTTPRequest(
			method: .get,
			path: "/",
			cookies: [Fixture.cookieName: "not a token!"],
			principal: login.sessionKey
		)
		#expect(try await resolver.principal(for: stale) == nil)
		var headers = HTTPHeaders()
		headers.add(name: "cookie", value: "\(Fixture.cookieName)=invalid")
		let staleHeader = HTTPRequest(
			method: .get,
			path: "/",
			headers: headers,
			principal: login.sessionKey
		)
		#expect(try await resolver.principal(for: staleHeader) == nil)

		// a valid cookie still wins over a conflicting principal.
		let bob = try await Fixture.logIn(store: store, identityID: "bob")
		let mismatched = HTTPRequest(
			method: .get,
			path: "/",
			cookies: [Fixture.cookieName: bob.cookie],
			principal: login.sessionKey
		)
		#expect(try await resolver.principal(for: mismatched)?.session.identityID == "bob")
	}

	@Test("SameOriginPath refuses open-redirect shapes and preserves a safe next")
	func sameOriginAndPreservingPolicy() async throws {
		#expect(SameOriginPath.validate("/requests/1042?tab=1") == "/requests/1042?tab=1")
		#expect(SameOriginPath.validate("//evil.com") == nil)
		#expect(SameOriginPath.validate("/\\evil.com") == nil)
		#expect(SameOriginPath.validate("https://evil.com") == nil)
		#expect(SameOriginPath.validate("/path\r\nSet-Cookie: a=b") == nil)
		#expect(SameOriginPath.validate("/path\u{7f}") == nil)
		#expect(
			SameOriginPath.loginRedirect(loginPath: "/login", path: "/login", query: [:])
				== "/login"
		)
		#expect(
			SameOriginPath.loginRedirect(
				loginPath: "/login",
				path: "/requests/1042",
				query: ["tab": "1"]
			) == "/login?next=%2Frequests%2F1042%3Ftab%3D1"
		)

		let fixture = HostFixture.make(
			pages: [Fixture.page("/requests/:id")],
			unauthenticated: .redirectPreservingNext(to: "/login")
		)
		let response = try await fixture.host.respond(
			to: Fixture.request("/requests/1042", query: ["tab": "1"])
		)
		#expect(response.status.code == 303)
		#expect(location(of: response) == "/login?next=%2Frequests%2F1042%3Ftab%3D1")
		#expect(bodyText(response).isEmpty)
	}

	@Test("ForbiddenPolicy.respond returns custom 403 HTML instead of a 404")
	func forbiddenPolicyRespondsCustom() async throws {
		let fixture = HostFixture.make(
			pages: [Fixture.page("/admin", requiresRole: Role.admin)],
			identities: Fixture.directory([("member", [Role.member]), ("root", [Role.admin])]),
			forbidden: .respond { _, principal in
				HTTPResponse(
					status: 403,
					body: .html(.trusted("<h1>403 for \(principal.session.identityID)</h1>"))
				)
			}
		)
		let member = try await Fixture.logIn(store: fixture.store, identityID: "member")
		let response = try await fixture.host.respond(
			to: Fixture.request("/admin", cookie: member.cookie)
		)
		#expect(response.status.code == 403)
		#expect(bodyText(response).contains("<h1>403 for member</h1>"))

		let hidden = HostFixture.make(
			pages: [Fixture.page("/admin", requiresRole: Role.admin)],
			identities: Fixture.directory([("member", [Role.member])])
		)
		let deniedLogin = try await Fixture.logIn(store: hidden.store, identityID: "member")
		let denied = try await hidden.host.respond(
			to: Fixture.request("/admin", cookie: deniedLogin.cookie)
		)
		#expect(denied.status.code == 404)
		#expect(!bodyText(denied).contains("403"))
	}

	@Test("AuthenticatedHostService composes extra routes, policies and a friendly 404")
	func composableServiceComposesEverything() async throws {
		let port = try await hostFreePort()
		let store = InMemoryAuthSessionStore()
		let table = RouterTable()
		let bus = SocketRevocationBus()
		let resolver = CookieSessionResolver(store: store)
		let login = try await Fixture.logIn(store: store, identityID: "alice")

		let loginRoute = Route.get("/login") { _ in
			HTTPResponse(.trusted("<h1>login route</h1>"))
		}
		let uploadRoute = Route.get("/upload") { _ in
			HTTPResponse(.trusted("<h1>upload route</h1>"))
		}

		let service = AuthenticatedHostService(
			resolver: resolver,
			routers: table,
			revocation: bus,
			sessions: resolver,
			loginPath: "/login",
			secureCookies: false,
			config: WebUIServerConfig(
				host: "127.0.0.1",
				port: port,
				requireRenderToken: true
			),
			logger: hostedTestLogger,
			extraRoutes: [loginRoute, uploadRoute],
			unauthenticated: .redirectPreservingNext(to: "/login"),
			notFound: { request, principal in
				let who = principal?.session.identityID ?? "anonymous"
				return HTTPResponse(
					status: .notFound,
					body: .html(.trusted("<h1>friendly404 \(who) \(request.path)</h1>"))
				)
			}
		) { pages in
			[pages.page(ClickPage(), at: "/dashboard", title: "Dashboard")]
		}

		// all four security seams are installed unconditionally.
		#expect(service.config.authorizer != nil)
		#expect(service.config.socketObserver != nil)
		#expect(service.config.renderTokenAuthorizer != nil)
		#expect(service.config.requireSessionAtUpgrade)

		let task = Task { try await service.run() }
		do {
			try await hostWaitForListening(port: port, cookie: login.cookie)

			let loginPage = try await hostGet("/login", port: port, cookie: nil)
			#expect(loginPage.status == 200)
			#expect(loginPage.body.contains("<h1>login route</h1>"))

			let uploadPage = try await hostGet("/upload", port: port, cookie: nil)
			#expect(uploadPage.status == 200)
			#expect(uploadPage.body.contains("<h1>upload route</h1>"))

			let missing = try await hostGet("/missing", port: port, cookie: nil)
			#expect(missing.status == 404)
			#expect(missing.body.contains("friendly404 anonymous /missing"))

			let missingAuthenticated = try await hostGet("/missing", port: port, cookie: login.cookie)
			#expect(missingAuthenticated.status == 404)
			#expect(missingAuthenticated.body.contains("friendly404 alice /missing"))

			// a declared page route still wins over the catch-all, and the
			// anonymous policy preserves the requested target.
			let guarded = try await hostGet("/dashboard?tab=1", port: port, cookie: nil)
			#expect(guarded.status == 303)
			#expect(guarded.location == "/login?next=%2Fdashboard%3Ftab%3D1")

			task.cancel()
			try await hostRun(bounded: .seconds(10), "the composable service to stop") {
				try await task.value
			}
		} catch {
			task.cancel()
			_ = try? await task.value
			throw error
		}
		try await hostAssertClosed(port: port)
	}
}

// MARK: - ClickPage

/// one stateful page with one clickable control, for the direct-render bind
/// check and as a declared page for the service test.
private struct ClickPage: StatefulPage {
	struct State: Sendable {
		var count = 0
	}

	static let inertOutcome: OutcomeHandler = { _ in .fragments([]) }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		let actions = self.actions
		return Div {
			Span { Text("count \(state.count)") }
		}
		.on(.click, id: "press", outcome: actions?.handler { $0.count += 1 } ?? Self.inertOutcome)
		.region(MintedDOMTarget("press"))
	}
}

// MARK: - PayloadPage

/// one stateful page whose captured payload differs between two `Page` values.
private struct PayloadPage: StatefulPage {
	struct State: Sendable {
		var count = 0
	}

	static let inertOutcome: OutcomeHandler = { _ in .fragments([]) }

	let label: String

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		let actions = self.actions
		return Div {
			Heading(label, level: .h2)
			Div(id: "counter-value", class: "counter") {
				Div {
					Span { Text("count \(state.count)") }
				}
				.on(.click, id: "counter-value", outcome: actions?.handler { $0.count += 1 } ?? Self.inertOutcome)
				.region(MintedDOMTarget("counter-value"))
			}
		}
	}
}

// MARK: - HostFixture

/// an `AuthenticatedHost` built from the catalog policies, for the suites that
/// are about what a host answers before any server is involved.
private struct HostFixture {
	let host: AuthenticatedHost
	let store: InMemoryAuthSessionStore
	let resolver: CookieSessionResolver

	static func make(
		pages: [Page],
		identities: DictionaryIdentityDirectory? = nil,
		unauthenticated: UnauthenticatedPolicy? = nil,
		forbidden: ForbiddenPolicy = .notFound
	) -> HostFixture {
		let store = InMemoryAuthSessionStore()
		let resolver = CookieSessionResolver(store: store, identities: identities)
		let table = RouterTable()
		let catalog = AuthenticatedCatalog(
			pages: pages,
			table: table,
			unauthenticated: unauthenticated,
			forbidden: forbidden
		)
		let host = AuthenticatedHost(
			resolver: resolver,
			catalog: catalog,
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: resolver,
			secureCookies: false,
			pages: SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		)
		return HostFixture(host: host, store: store, resolver: resolver)
	}
}
