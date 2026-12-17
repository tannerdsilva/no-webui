import Foundation
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - F6: the host renders inside the server's pass
//
// the one property this slice adds to `WebUIHost` is a *count*: a hosted page
// load opens exactly ONE render session — the one the server opened for the
// request — and the page's controls register in the router that session belongs
// to. before this slice the host minted a second token of its own and began a
// second session on the same router, so every page load left a dead entry
// behind and `requireRenderToken` accepted a token the transport never minted.
//
// the tests below are the three halves of that claim, and each one fails if the
// preference is removed:
//
//   1. hosted: the page's token is the bound token, one render session exists
//      per bound token (not two), and a dispatch through the host reaches the
//      control the page wired.
//   2. standalone: a render with no pass around it (the embedded-channel and
//      background-job shape) still works, and still binds the router the page
//      named.
//   3. the preference's boundary: a render under a pass that names a DIFFERENT
//      session must not adopt it — a fragment re-render stays out of the page's
//      table.

@Suite("host webapp unification", .serialized)
struct HostWebAppUnificationTests {

	// MARK: 1. the hosted pass

	@Test("a hosted page load opens one render session, in the server's router")
	func hostedLoadOpensOneRenderSession() async throws {
		let fixture = try await HostedFixture.make(portBase: 52_600)
		let task = try await fixture.start()

		let page = try await fixture.page()
		#expect(page.status == 200)

		// one token: the one the host bound for this session is the one the page
		// publishes (the document carries it in its runtime config), and it is
		// the newest bind — a second, host-minted token would be the newest.
		let token = try await fixture.renderToken()
		#expect(page.body.contains(token), "the page must publish the token its socket presents")
		let tokens = fixture.table.renderTokens(for: fixture.login.sessionKey)
		#expect(tokens.last?.value == token)

		// and one render session per bound token: the router the server
		// dispatches through is the router the pass registered into, so a page
		// load leaves exactly the token it bound. before the pass was adopted
		// this read the token count twice over — the server's session plus a
		// second one the host opened for its own token.
		#expect(
			fixture.service.host.pages.events.sessionCount == tokens.count,
			"one render session per bound token: no second session per page load"
		)

		// and the binding points at a table that really holds the control: the
		// host's dispatch door resolves the token and answers fragments.
		let dispatch = await fixture.host.dispatch(
			counterClick(),
			session: fixture.login.sessionKey,
			renderToken: RenderKey(value: token)
		)
		#expect(!dispatch.isRefused, "the page's token must resolve a live render")
		guard case .fragments(let updates) = dispatch.outcome else {
			Issue.record("expected the click to answer fragments, got \(dispatch.outcome)")
			return
		}
		#expect(updates.map(\.id) == [ComponentID(seed: "counter-value").value], "the handler must be the one the pass registered")

		try await fixture.stop(task)
	}

	// MARK: 2. the standalone fallback

	@Test("a render outside a pass still registers and binds, and leaves the fallback router alone")
	func standaloneRenderKeepsWorking() async throws {
		let fixture = TestHost(pages: [Fixture.page("/")])
		let login = try await fixture.logIn()

		let html = bodyText(try await fixture.host.respond(to: Fixture.request("/", cookie: login.cookie)))
		let token = try #require(renderToken(in: html))

		// the page named its own router (a one-shot page's shape), and that is
		// the one bound: the host does not substitute its fallback behind a
		// caller's back.
		#expect(fixture.host.pages.events.sessionCount == 0)
		#expect(fixture.table.renderTokens(for: login.sessionKey).map(\.value) == [token])

		let dispatch = await fixture.host.dispatch(
			click(),
			session: login.sessionKey,
			renderToken: RenderKey(value: token)
		)
		#expect(!dispatch.isRefused)
	}

	@Test("SessionPages.render uses its own router when no pass is in force")
	func sessionPagesFallbackRouter() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("standalone-pass")
		)

		let rendered = try await pages.render(MemberDashboard(), for: request)

		#expect(rendered.router === pages.events, "with no pass around it, the host's own router is the table")
		#expect(pages.events.sessionCount == 1)
		#expect(pages.events.handlerCount(in: RenderSessionID("standalone-pass")) > 0)
	}

	// MARK: 3. the preference's boundary

	@Test("SessionPages.render adopts the pass only when it names this render")
	func sessionPagesAdoptsThePassForItsOwnSession() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("pass-token")
		)

		let ambient = EventRouter()
		let rendered = try await RenderContext.$current.withValue(
			RenderContext(router: ambient, session: RenderSessionID("pass-token"))
		) {
			try await pages.render(MemberDashboard(), for: request)
		}

		#expect(rendered.router === ambient, "the pass's router is the table the socket dispatches through")
		#expect(ambient.handlerCount(in: RenderSessionID("pass-token")) > 0)
		#expect(pages.events.sessionCount == 0, "the fallback router must stay empty when a pass exists")
	}

	@Test("PageRequest.render refuses a pass that names another session")
	func pageRenderStaysOutOfAnotherPass() throws {
		let ambient = EventRouter()
		let named = EventRouter()
		let login = try TestSession.make()
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("this-pass")
		)

		let rendered = RenderContext.$current.withValue(
			RenderContext(router: ambient, session: RenderSessionID("another-pass"))
		) {
			request.render(on: named) { Text("ok") }
		}

		#expect(rendered.router === named, "a pass for a different render is not this render's table")
		#expect(named.sessionCount == 1)
		#expect(ambient.sessionCount == 0)
		#expect(rendered.renderToken.value == "this-pass")
		#expect(rendered.html.html == "ok")
	}
}

// MARK: - a synchronous principal
//
// `Fixture.logIn` is async because it writes the store; this suite's one
// non-async case needs a session value and nothing else.

/// the click the dashboard's counter control answers.
///
/// the shared `click()` helper addresses `c0`; this page's control is
/// `counter-value`, and a dispatch must name the id the pass registered.
private func counterClick() -> EventData {
	EventData(component: ComponentID(seed: "counter-value"), event: .click)
}

private enum TestSession {
	static func make() throws -> Fixture.Login {
		let token = try SessionToken.generate()
		let hash = try SessionToken.hash(token)
		let session = AuthenticatedSession(
			id: Array(hash.prefix(16)),
			tokenHash: hash,
			identityID: "alice",
			csrfSeed: Array(hash.suffix(16)),
			createdAt: Date(),
			expiresAt: Date().addingTimeInterval(3600),
			lastSeenAt: Date()
		)
		return Fixture.Login(token: token, session: session, cookie: Base64.encodeURL(token))
	}
}
