import Foundation
import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - the ceremony suite
//
// every security property the demo hand-wrote is pinned here, by behaviour:
// csrf missing/invalid is refused, a replayed token is refused *before* the KDF
// runs (a counting executor proves the argon2 door was never reached), an
// unknown user costs a dummy verify and answers the same message, the
// per-account throttle answers 429 after its budget, a valid sign-in sets the
// httpOnly cookie and answers 303, a wrong password re-renders with a fresh
// token (the old one is dead), and logout validates its csrf and tears the
// session down through the host.

/// counts KDF dispatches: the door a consume-before-KDF test asserts on.
private final class CountingExecutor: PasswordWorkExecutor, Sendable {
	private let runs = Mutex(0)

	func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		runs.withLock { $0 += 1 }
		return try work()
	}

	var count: Int { runs.withLock { $0 } }
}

/// the login view the ceremony renders in these tests: the csrf token and the
/// failure message, as attributes a test reads off the html.
private struct LoginProbe: View {
	let error: String?
	let csrfToken: String

	func render(into buffer: inout HTMLBuffer) {
		buffer.beginElement("span")
		buffer.addAttributeValue("data-csrf", csrfToken)
		buffer.endOpenTag()
		buffer.endElement()
		buffer.beginElement("span")
		buffer.addAttributeValue("data-error", error ?? "")
		buffer.endOpenTag()
		buffer.endElement()
	}
}

/// one ceremony wired over a real store, a real resolver and a counting KDF.
private struct CeremonyFixture: Sendable {
	let host: AuthenticatedHost
	let store: InMemoryAuthSessionStore
	let resolver: CookieSessionResolver
	let ceremony: PasswordLoginCeremony
	let verifier: BoundedPasswordVerifier
	let executor: CountingExecutor
	let router: Router
	let csrfSecret: String

	static let username = "admin"
	static let password = "correct horse battery staple"

	init() async throws {
		let store = InMemoryAuthSessionStore()
		let resolver = CookieSessionResolver(store: store)
		let table = RouterTable()
		let events = EventRouter()
		let pages = SessionPages(events: events, routers: table)
		let host = AuthenticatedHost(
			resolver: resolver,
			catalog: StaticCatalog(pages: [:]),
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: resolver,
			secureCookies: false,
			pages: pages
		)
		let executor = CountingExecutor()
		let verifier = BoundedPasswordVerifier(permits: 4, executor: executor)
		// a cheap record: the test is about the ceremony's ordering, not about
		// argon2's cost. the dummy record follows the strongest account
		// parameters, so it is these (cheap) parameters here.
		let parameters = Argon2Parameters(timeCost: 1, memoryCostKiB: 64, parallelism: 1)
		let salt = try PasswordVerifier.makeSalt()
		let hash = try PasswordVerifier.hash(
			password: [UInt8](Self.password.utf8),
			salt: salt,
			parameters: parameters
		)
		let record = PasswordRecord(salt: salt, hash: hash, parameters: parameters)
		let secret = try CSRFProtection.generateSecret()
		let ceremony = PasswordLoginCeremony(
			accounts: [
				PasswordLoginCeremony.Account(
					identityID: "alice",
					username: Self.username,
					roles: [Role.member],
					record: record
				),
			],
			verifier: verifier,
			store: store,
			resolver: resolver,
			host: host,
			csrfSecret: secret
		)
		let router = Router(ceremony.routes { error, token in
			LoginProbe(error: error, csrfToken: token)
		})
		self.host = host
		self.store = store
		self.resolver = resolver
		self.ceremony = ceremony
		self.verifier = verifier
		self.executor = executor
		self.router = router
		self.csrfSecret = secret
	}

	/// GET /login and read the csrf token off the page.
	func mintToken() async throws -> String {
		let response = try await router.respond(to: HTTPRequest(method: .get, path: "/login"))
		#expect(response.status.code == 200)
		return try #require(csrfToken(in: bodyText(response)))
	}

	/// one login POST with `token` as the form's `_csrf`.
	func submit(
		username: String,
		password: String,
		csrf: String?
	) async throws -> HTTPResponse {
		var fields: [String: [String]] = ["username": [username], "password": [password]]
		if let csrf { fields["_csrf"] = [csrf] }
		return try await router.respond(to: HTTPRequest(
			method: .post,
			path: "/login",
			body: .form(FormValues(fields))
		))
	}
}

private func csrfToken(in html: String) -> String? {
	let marker = "data-csrf=\""
	guard let start = html.range(of: marker) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

private func errorMessage(in html: String) -> String? {
	let marker = "data-error=\""
	guard let start = html.range(of: marker) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

@Suite("password login ceremony")
struct PasswordLoginCeremonyTests {

	// MARK: - csrf

	@Test("a missing or invalid csrf token is refused and no KDF runs")
	func missingOrInvalidCSRFIsRefused() async throws {
		let fixture = try await CeremonyFixture()
		let before = fixture.executor.count

		let missing = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: nil
		)
		#expect(missing.status.code == 200)
		#expect(errorMessage(in: bodyText(missing)) == "invalid or expired form token — try again")
		#expect(csrfToken(in: bodyText(missing)) != nil, "a failure page carries a fresh token")

		let invalid = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: "not-a-token"
		)
		#expect(errorMessage(in: bodyText(invalid)) == "invalid or expired form token — try again")

		// neither refusal reached the argon2 door
		#expect(fixture.executor.count == before)
		// and no session was minted
		#expect(try await fixture.store.listSessions(for: "alice").isEmpty)
	}

	@Test("a replayed token is refused before the KDF runs")
	func replayIsRefusedBeforeKDF() async throws {
		let fixture = try await CeremonyFixture()
		let token = try await fixture.mintToken()

		let first = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: token
		)
		#expect(first.status.code == 303)
		#expect(fixture.executor.count == 1, "the first submit ran one KDF")

		// the same token again: consumed, so refused — and the KDF never runs.
		let replay = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: token
		)
		#expect(replay.status.code == 200)
		#expect(errorMessage(in: bodyText(replay)) == "invalid or expired form token — try again")
		#expect(fixture.executor.count == 1, "a replayed token must never reach the KDF")
		#expect(try await fixture.store.listSessions(for: "alice").count == 1)
	}

	// MARK: - dummy verify

	@Test("an unknown user costs a dummy verify and answers the same error as a wrong password")
	func unknownUserCostsADummyVerify() async throws {
		let fixture = try await CeremonyFixture()
		let before = fixture.executor.count

		let unknown = try await fixture.submit(
			username: "nobody",
			password: "whatever",
			csrf: try await fixture.mintToken()
		)
		#expect(unknown.status.code == 200)
		let unknownMessage = errorMessage(in: bodyText(unknown))
		let afterUnknown = fixture.executor.count
		#expect(afterUnknown - before == 1, "an unknown user must still burn one verify (the dummy record)")

		let wrong = try await fixture.submit(
			username: CeremonyFixture.username,
			password: "wrong password",
			csrf: try await fixture.mintToken()
		)
		#expect(wrong.status.code == 200)
		let wrongMessage = errorMessage(in: bodyText(wrong))
		#expect(fixture.executor.count - afterUnknown == 1, "a wrong password runs one verify")

		// the same answer: neither message names which half failed
		#expect(unknownMessage == "invalid credentials")
		#expect(wrongMessage == unknownMessage)
		#expect(try await fixture.store.listSessions(for: "alice").isEmpty)
		#expect(try await fixture.store.listSessions(for: "nobody").isEmpty)
	}

	// MARK: - throttle

	@Test("the per-account throttle answers 429 with Retry-After after its budget")
	func throttleAnswersAfterBudget() async throws {
		let fixture = try await CeremonyFixture()
		// the failure page's token is reserved, so each attempt spends the
		// previous token and adopts the fresh one — the outstanding budget stays
		// at one and the per-account throttle (20/min) is what trips.
		var token = try await fixture.mintToken()
		for attempt in 1...20 {
			let response = try await fixture.submit(
				username: CeremonyFixture.username,
				password: "wrong password",
				csrf: token
			)
			#expect(response.status.code == 200, "attempt \(attempt) must be a re-rendered form")
			token = try #require(csrfToken(in: bodyText(response)))
		}
		let throttled = try await fixture.submit(
			username: CeremonyFixture.username,
			password: "wrong password",
			csrf: token
		)
		#expect(throttled.status.code == 429)
		#expect(throttled.headers["Retry-After"] == "60")
		// the correct password is refused too while the budget is spent
		let blocked = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: try await fixture.mintToken()
		)
		#expect(blocked.status.code == 429)
	}

	// MARK: - success

	@Test("a valid sign-in answers 303 with an httpOnly session cookie and stores the session")
	func successSetsHttpOnlyCookie() async throws {
		let fixture = try await CeremonyFixture()
		let before = Date()
		let response = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: try await fixture.mintToken()
		)
		#expect(response.status.code == 303)
		#expect(location(of: response) == "/")
		#expect(response.cookies.count == 1)
		let cookie = try #require(response.cookies.first)
		#expect(cookie.name == CookieSessionResolver.defaultCookieName)
		#expect(cookie.attributes.httpOnly, "the session cookie must be httpOnly")
		#expect(cookie.attributes.secure == false, "secureCookies comes from the host")
		#expect(cookie.attributes.sameSite == .lax)
		#expect(cookie.attributes.maxAge == 8 * 3600)

		// the store holds the session the cookie names, keyed by the token hash
		let tokenBytes = try #require(Base64.decodeURL(cookie.value))
		let hash = try SessionToken.hash(tokenBytes)
		let stored = try #require(try await fixture.store.find(tokenHash: hash))
		#expect(stored.identityID == "alice")
		#expect(stored.expiresAt.timeIntervalSince(before) > 8 * 3600 - 5)
		#expect(stored.expiresAt.timeIntervalSince(before) < 8 * 3600 + 5)

		// and the resolver reads the cookie back as that principal
		let request = HTTPRequest(
			method: .get,
			path: "/",
			cookies: [CookieSessionResolver.defaultCookieName: cookie.value]
		)
		let principal = try #require(try await fixture.resolver.principal(for: request))
		#expect(principal.session.identityID == "alice")
	}

	@Test("a wrong password re-renders with a fresh token and the old token is dead")
	func wrongPasswordMintsFreshToken() async throws {
		let fixture = try await CeremonyFixture()
		let first = try await fixture.mintToken()
		let failed = try await fixture.submit(
			username: CeremonyFixture.username,
			password: "wrong password",
			csrf: first
		)
		#expect(failed.status.code == 200)
		#expect(errorMessage(in: bodyText(failed)) == "invalid credentials")
		let fresh = try #require(csrfToken(in: bodyText(failed)))
		#expect(fresh != first, "the failure page must carry a fresh token")

		// the presented token is consumed: a retry with it is refused without a KDF
		let before = fixture.executor.count
		let replay = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: first
		)
		#expect(errorMessage(in: bodyText(replay)) == "invalid or expired form token — try again")
		#expect(fixture.executor.count == before)

		// the fresh token, however, signs in
		let ok = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: fresh
		)
		#expect(ok.status.code == 303)
	}

	// MARK: - logout

	@Test("logout validates its csrf scope and revokes the session through the host")
	func logoutValidatesCSRFAndRevokes() async throws {
		let fixture = try await CeremonyFixture()
		let ok = try await fixture.submit(
			username: CeremonyFixture.username,
			password: CeremonyFixture.password,
			csrf: try await fixture.mintToken()
		)
		let cookie = try #require(ok.cookies.first)
		let cookieRequest = HTTPRequest(
			method: .post,
			path: "/logout",
			cookies: [CookieSessionResolver.defaultCookieName: cookie.value]
		)

		// no csrf: 403 and the session survives
		let refused = try await fixture.router.respond(to: HTTPRequest(
			method: .post,
			path: "/logout",
			cookies: [CookieSessionResolver.defaultCookieName: cookie.value],
			body: .form(FormValues([:]))
		))
		#expect(refused.status.code == 403)
		let tokenBytes = try #require(Base64.decodeURL(cookie.value))
		let hash = try SessionToken.hash(tokenBytes)
		#expect(try await fixture.store.find(tokenHash: hash) != nil)

		// a login-scoped token is not a logout token
		let loginToken = try await fixture.mintToken()
		let wrongScope = try await fixture.router.respond(to: HTTPRequest(
			method: .post,
			path: "/logout",
			cookies: [CookieSessionResolver.defaultCookieName: cookie.value],
			body: .form(FormValues(["_csrf": [loginToken]]))
		))
		#expect(wrongScope.status.code == 403)

		// the logout scope's token tears the session down
		let logoutToken = fixture.ceremony.logoutToken()
		#expect(!logoutToken.isEmpty)
		var logoutRequest = cookieRequest
		logoutRequest.body = .form(FormValues(["_csrf": [logoutToken]]))
		let out = try await fixture.router.respond(to: logoutRequest)
		#expect(out.status.code == 303)
		#expect(location(of: out) == "/login")
		#expect(try await fixture.store.find(tokenHash: hash) == nil)
	}

	// MARK: - scope identity

	@Test("the static logoutToken mints before any ceremony exists and binds the logout scope")
	func staticLogoutTokenMintsWithoutACeremony() throws {
		let secret = try CSRFProtection.generateSecret()
		let token = try PasswordLoginCeremony.logoutToken(secret: secret, lifetime: 60)
		#expect(!token.isEmpty)
		#expect(CSRFProtection.validate(token, for: PasswordLoginCeremony.Scope.logout, secret: secret))
		#expect(!CSRFProtection.validate(token, for: PasswordLoginCeremony.Scope.login, secret: secret))
		let other = try CSRFProtection.generateSecret()
		#expect(!CSRFProtection.validate(token, for: PasswordLoginCeremony.Scope.logout, secret: other))
		// the instance door forwards to the same static door.
		let second = try PasswordLoginCeremony.logoutToken(secret: secret, lifetime: 60)
		#expect(CSRFProtection.validate(second, for: PasswordLoginCeremony.Scope.logout, secret: secret))
	}

	@Test("the instance logoutToken validates under the ceremony's secret and logout scope")
	func instanceLogoutTokenValidates() async throws {
		let fixture = try await CeremonyFixture()
		let token = fixture.ceremony.logoutToken()
		#expect(!token.isEmpty)
		#expect(CSRFProtection.validate(token, for: PasswordLoginCeremony.Scope.logout, secret: fixture.csrfSecret))
		#expect(!CSRFProtection.validate(token, for: PasswordLoginCeremony.Scope.login, secret: fixture.csrfSecret))
	}

	@Test("the ceremony's csrf scope is the wire name the demo used")
	func csrfScopeIsTheWireName() {
		#expect(PasswordLoginCeremony.Scope.login.scopeName == "login")
		#expect(PasswordLoginCeremony.Scope.logout.scopeName == "logout")
	}

	// MARK: - availability under abuse (G-B03 veto F1)

	@Test("garbage POSTs and unsubmitted page loads never lock the login page out")
	func unsubmittedAndGarbageFormsDoNotLockOutThePage() async throws {
		let fixture = try await CeremonyFixture()
		// six garbage token POSTs: each answers its own failure page, no 429
		for _ in 0..<6 {
			let refused = try await fixture.submit(username: CeremonyFixture.username, password: "x", csrf: "garbage")
			#expect(refused.status.code == 200)
			#expect(errorMessage(in: bodyText(refused)) == "invalid or expired form token — try again")
		}
		// a fresh page load afterwards still answers 200 with a working token
		let page = try await fixture.router.respond(to: HTTPRequest(method: .get, path: "/login"))
		#expect(page.status.code == 200)
		// and several page loads nobody submits do not exhaust a shared budget
		for _ in 0..<8 {
			let another = try await fixture.router.respond(to: HTTPRequest(method: .get, path: "/login"))
			#expect(another.status.code == 200)
		}
	}

	@Test("the mint throttle covers page loads and failure tokens alike")
	func mintThrottleCoversFailures() async throws {
		let fixture = try await CeremonyFixture()
		// the page's mint budget is 60 a minute, shared with failure pages
		var last: HTTPResponse = try await fixture.router.respond(to: HTTPRequest(method: .get, path: "/login"))
		for _ in 0..<59 { last = try await fixture.router.respond(to: HTTPRequest(method: .get, path: "/login")) }
		#expect(last.status.code == 200, "60 mints inside the window all answer")
		let over = try await fixture.submit(username: CeremonyFixture.username, password: "x", csrf: "garbage")
		#expect(over.status.code == 429, "a failure page's fresh token draws from the same mint budget")
		#expect(over.headers["Retry-After"] == "60")
	}

	@Test("the dummy verify runs at the strongest account parameters")
	func dummyVerifyRunsAtTheStrongestParameters() async throws {
		let fixture = try await CeremonyFixture()
		// the fixture's one account uses cheap custom parameters; the dummy
		// follows the account rather than a fixed `.interactive`
		#expect(fixture.ceremony.dummyVerifyParameters == Argon2Parameters(timeCost: 1, memoryCostKiB: 64, parallelism: 1))
		// an explicit strongest account wins
		let strong = Argon2Parameters(timeCost: 3, memoryCostKiB: 65_536, parallelism: 4)
		let record = PasswordRecord(salt: [UInt8](repeating: 1, count: 16), hash: [UInt8](repeating: 2, count: 32), parameters: strong)
		let cheap = PasswordRecord(salt: [UInt8](repeating: 1, count: 16), hash: [UInt8](repeating: 2, count: 32), parameters: .interactive)
		let secret = try CSRFProtection.generateSecret()
		let ceremony = PasswordLoginCeremony(
			accounts: [
				PasswordLoginCeremony.Account(identityID: "a", username: "a", record: cheap),
				PasswordLoginCeremony.Account(identityID: "b", username: "b", record: record),
			],
			verifier: fixture.verifier,
			store: fixture.store,
			resolver: fixture.resolver,
			host: fixture.host,
			csrfSecret: secret
		)
		#expect(ceremony.dummyVerifyParameters == strong)
		// and no accounts falls back to the interactive parameters
		let empty = PasswordLoginCeremony(
			accounts: [],
			verifier: fixture.verifier,
			store: fixture.store,
			resolver: fixture.resolver,
			host: fixture.host,
			csrfSecret: secret
		)
		#expect(empty.dummyVerifyParameters == .interactive)
	}
}
