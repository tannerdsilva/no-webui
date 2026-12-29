import Foundation
import Testing
import NIOCore
import NIOEmbedded
import NIOHTTP1
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - C5 gate: the facade, end to end
//
// the gate, verbatim: "the full flow end to end over a real embedded channel".
// the channel here is a real `EmbeddedChannel` carrying nio's real http codecs,
// so a request enters as wire bytes and a response leaves as wire bytes — status
// line, headers and body. the flow driven over it is the whole ceremony: an
// anonymous visitor is redirected, a signed-in one gets their own page, the
// page's control is dispatched into the session that minted it, logout ends the
// session on every side, and the old cookie is worth nothing afterwards.

@Suite("authenticated host")
struct AuthenticatedHostTests {

	@Test("the full flow runs over one embedded channel")
	func fullFlowOverEmbeddedChannel() async throws {
		let fixture = TestHost(pages: [Fixture.page("/dashboard")])
		let login = try await fixture.logIn(identityID: "alice")
		let lab = HTTPLab()
		defer { lab.finish() }

		// 1. anonymous: a 303 on the wire, `Location: /login`
		let anonymous = try await lab.exchange("/dashboard", through: fixture.host)
		#expect(anonymous.status == 303)
		#expect(anonymous.header("Location") == "/login")

		// 2. signed in: the page, with the token its render minted
		let page = try await lab.exchange("/dashboard", cookie: login.cookie, through: fixture.host)
		#expect(page.status == 200)
		#expect(page.body.contains("page for alice"))
		let token = try #require(renderToken(in: page.body))

		// ... and that token routes a frame into this session's handlers
		let dispatch = await fixture.host.dispatch(
			click(),
			session: login.sessionKey,
			renderToken: RenderKey(value: token)
		)
		#expect(!dispatch.isRefused)

		// 3. logout: 303, and the cookie is cleared on the wire
		let out = try await lab.exchange("/logout", cookie: login.cookie, through: SignOutRoute(host: fixture.host))
		#expect(out.status == 303)
		#expect(out.header("Location") == "/login")
		let cleared = try #require(out.header("Set-Cookie"))
		#expect(cleared.hasPrefix("auth="))
		#expect(cleared.contains("Max-Age=0"))

		// 4. the old cookie is worth nothing now
		let after = try await lab.exchange("/dashboard", cookie: login.cookie, through: fixture.host)
		#expect(after.status == 303)
		#expect(after.header("Location") == "/login")
		// and the render that the page held is gone with the session
		#expect(await fixture.table.router(for: login.sessionKey, renderToken: RenderKey(value: token)) == nil)
	}

	@Test("logout runs the tracked connection's close action")
	func logoutClosesTrackedChannel() async throws {
		let fixture = TestHost(pages: [Fixture.page("/")])
		let login = try await fixture.logIn()
		let closes = CountingCloses()
		let socket = EmbeddedChannel()
		await fixture.bus.track(
			ConnectionToken.next {
				closes.record("closed")
				socket.close(promise: nil)
			},
			session: login.sessionKey
		)

		_ = try await fixture.host.signOut(for: Fixture.request("/", cookie: login.cookie))

		// the action ran, and the bus kept nothing afterwards. that a real peer
		// observes the close is C4's socket test; this is the composition.
		#expect(closes.values == ["closed"])
		#expect(await fixture.bus.trackedCount == 0)
		_ = try? socket.finish()
	}

	@Test("an event routes to the handler the page registered")
	func eventReachesHandler() async throws {
		let hit = MutexList()
		let page = Fixture.page("/", handler: { _ in
			hit.append("clicked")
			return .fragments([FragmentUpdate(id: "out", html: "clicked")])
		})
		let fixture = TestHost(pages: [page])
		let login = try await fixture.logIn()
		let html = bodyText(try await fixture.host.respond(to: Fixture.request("/", cookie: login.cookie)))
		let token = RenderKey(value: try #require(renderToken(in: html)))

		let dispatch = await fixture.host.dispatch(click(), session: login.sessionKey, renderToken: token)

		#expect(hit.values == ["clicked"])
		if case .fragments(let updates) = dispatch.outcome {
			#expect(updates.map(\.id) == ["out"])
			#expect(updates.first?.html == "clicked")
		} else {
			Issue.record("expected fragments, got \(dispatch.outcome)")
		}
	}

	@Test("the host is a responder, so it drops into a Router")
	func hostDropsIntoRouter() async throws {
		let fixture = TestHost(pages: [Fixture.page("/")])
		let login = try await fixture.logIn()
		let router = Router {
			Route(method: .get, pattern: "/", responder: fixture.host)
		}

		let anonymous = try await router.respond(to: Fixture.request("/"))
		let authenticated = try await router.respond(to: Fixture.request("/", cookie: login.cookie))

		#expect(anonymous.status.code == 303)
		#expect(authenticated.status.code == 200)
	}

	@Test("signing out twice is not an error")
	func signOutIsIdempotent() async throws {
		let fixture = TestHost(pages: [Fixture.page("/")])
		let login = try await fixture.logIn()
		let request = Fixture.request("/", cookie: login.cookie)

		let first = try await fixture.host.signOut(for: request)
		let second = try await fixture.host.signOut(for: request)

		#expect(first.status.code == 303)
		#expect(second.status.code == 303)
		#expect(location(of: second) == "/login")
		#expect(second.cookies.count == 1)
	}

	@Test("a resolver that cannot answer throws instead of redirecting")
	func brokenResolverThrows() async throws {
		// the page layer is required, so a host cannot stand on a router
		// the server never dispatches through: name it here too.
		let table = RouterTable()
		let host = AuthenticatedHost(
			resolver: BrokenResolver(),
			catalog: StaticCatalog(pages: [:]),
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: NoopRevocation(),
			pages: SessionPages(
				stores: SessionStores(),
				events: EventRouter(),
				routers: table
			)
		)

		await #expect(throws: BrokenResolver.Failure.self) {
			_ = try await host.respond(to: Fixture.request("/"))
		}
	}

	@Test("a role-guarded page is a 404 for a principal without the role")
	func roleGuardHidesThePage() async throws {
		let fixture = TestHost(
			pages: [Fixture.page("/admin", requiresRole: Role.admin)],
			identities: Fixture.directory([("alice", [Role.member]), ("root", [Role.admin])])
		)
		let alice = try await fixture.logIn(identityID: "alice")
		let root = try await fixture.logIn(identityID: "root")

		let refused = try await fixture.host.respond(to: Fixture.request("/admin", cookie: alice.cookie))
		let allowed = try await fixture.host.respond(to: Fixture.request("/admin", cookie: root.cookie))

		// 404, not 403: a catalog must not tell an unauthorised principal that
		// the page exists.
		#expect(refused.status.code == 404)
		#expect(allowed.status.code == 200)
	}

#if !os(Linux)
	@Test("the primary init gates /ws at accept time: anonymous 403, cookie 101")
	func primaryInitGatesUpgradeAtAcceptTime() async throws {
		let fixture = try await HostedFixture.make()
		#expect(fixture.service.config.requireSessionAtUpgrade, "the primary init sets requireSessionAtUpgrade")

		let task = try await fixture.start()
		do {
			let anonymous = try await hostRawUpgradeHead(port: fixture.port, cookie: nil)
			#expect(
				anonymous.hasPrefix("HTTP/1.1 403"),
				"an anonymous upgrade is refused at accept time; got: \(anonymous)"
			)

			let authenticated = try await hostRawUpgradeHead(port: fixture.port, cookie: fixture.cookie)
			#expect(
				authenticated.hasPrefix("HTTP/1.1 101"),
				"a cookie-authenticated upgrade opens the socket; got: \(authenticated)"
			)

			try await fixture.stop(task)
		} catch {
			try? await fixture.stop(task)
			throw error
		}
	}
#endif

	@Test("the host authorizer guards the upgrade path's origin")
	func hostAuthorizerGuardsOrigin() async throws {
		let fixture = TestHost(pages: [Fixture.page("/")])
		let login = try await fixture.logIn()
		let authorizer = HostAuthorizer(
			resolver: fixture.resolver,
			allowedOrigins: [" https://PMSys.Escalante.Golf/ "]
		)
		// the allowlist is normalized at construction, never at compare time
		#expect(authorizer.allowedOrigins == ["https://pmsys.escalante.golf"])
		#expect(authorizer.guardedPath == "/ws")

		let same = request("/ws", origin: "https://pmsys.escalante.golf", cookie: login.cookie)
		#expect(await authorizer.authorize(same) == login.sessionKey)

		let foreign = request("/ws", origin: "https://evil.example", cookie: login.cookie)
		#expect(await authorizer.authorize(foreign) == nil)

		let absent = request("/ws", origin: nil, cookie: login.cookie)
		#expect(await authorizer.authorize(absent) == nil)

		// a page request on any other path is answered from the resolver alone
		let page = request("/", origin: nil, cookie: login.cookie)
		#expect(await authorizer.authorize(page) == login.sessionKey)

		// an authorizer built with no allowlist is the 14.1 behaviour
		let open = HostAuthorizer(resolver: fixture.resolver)
		#expect(open.allowedOrigins == nil)
		#expect(await open.authorize(foreign) == login.sessionKey)
	}

	@Test("the primary init keeps a caller-supplied authorizer")
	func primaryInitPreservesCallerAuthorizer() async throws {
		var config = WebUIServerConfig(port: 0)
		let custom = HostAuthorizer(
			resolver: FixedResolver(fixed: nil),
			allowedOrigins: ["https://pmsys.escalante.golf"]
		)
		config.authorizer = custom
		let service = AuthenticatedHostService(
			resolver: FixedResolver(fixed: nil),
			routers: RouterTable(),
			revocation: SocketRevocationBus(),
			sessions: NoopRevocation(),
			config: config
		) { _ in [] }

		let kept = try #require(service.config.authorizer as? HostAuthorizer)
		#expect(kept.allowedOrigins == ["https://pmsys.escalante.golf"])

		// and with no authorizer supplied the default guard is installed
		let defaulted = AuthenticatedHostService(
			resolver: FixedResolver(fixed: nil),
			routers: RouterTable(),
			revocation: SocketRevocationBus(),
			sessions: NoopRevocation(),
			config: WebUIServerConfig(port: 0)
		) { _ in [] }
		let installed = try #require(defaulted.config.authorizer as? HostAuthorizer)
		#expect(installed.allowedOrigins == nil)
		#expect(installed.guardedPath == "/ws")
	}

	@Test("SameOriginPath.percentEncode is the public encoding door")
	func sameOriginPathPercentEncode() {
		#expect(SameOriginPath.percentEncode("/requests/1042?tab=a") == "%2Frequests%2F1042%3Ftab%3Da")
		#expect(SameOriginPath.percentEncode("a-b._~") == "a-b._~")
		#expect(SameOriginPath.percentEncode("") == "")
	}
}

/// a request carrying an optional `Origin` header, for the origin-guard suite.
private func request(_ path: String, origin: String?, cookie: String) -> HTTPRequest {
	var headers = HTTPHeaders([("cookie", "\(Fixture.cookieName)=\(cookie)")])
	if let origin {
		headers.add(name: "origin", value: origin)
	}
	return HTTPRequest(method: .get, path: path, headers: headers)
}

// MARK: - SignOutRoute

/// the app-side logout route: one line, which is the point of the facade.
struct SignOutRoute: Responder {
	let host: AuthenticatedHost

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		try await host.signOut(for: request)
	}
}
