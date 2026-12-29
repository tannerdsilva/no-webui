import Foundation
import WebUI
import WebUIServer
import WebUIAuth

// MARK: - PasswordLoginCeremony
//
// the framework's password sign-in ceremony: three routes — `GET login`,
// `POST login`, `POST logout` — that carry every security property the auth demo
// hand-wrote, so a deployment wires the door instead of copy-pasting it.
//
// the ordering is the guarantee, exactly as the demo kept it:
//
//   csrf validated (stateless hmac) → single-use token consumed BEFORE the KDF
//   → per-account throttle → dummy verify when the username is unknown →
//   verify → mint session → 303 + httpOnly cookie
//
// consuming before the KDF is what makes a replayed token cost nothing: a
// replay never reaches argon2, so a captured form cannot be used to burn the
// server's KDF budget or to probe password guesses against a spent token.
//
// a failure re-renders the login view with a *fresh* token (the presented one
// is spent). that token is minted under the same 60/min mint throttle a page
// load draws from and reserved under its own per-render key, so a failure loop
// cannot stockpile tokens or spend another visitor's outstanding budget.
//
// the ceremony owns its CSRF scope: a scope's wire identity is its raw value, so
// `PasswordLoginCeremony.Scope.login` mints and validates the payload the string
// `"login"` carried, and an app that still spells its own `AuthCSRF.login` form
// token interoperates byte for byte.

/// the password login ceremony: the login form's routes, its csrf scope, its
/// throttle and its session mint.
public struct PasswordLoginCeremony: Sendable {

	/// one account the ceremony can sign in: who the session names, the username
	/// the form is compared against, the roles the account carries and the
	/// stored password record the KDF verifies against.
	public struct Account: Sendable {
		public let identityID: String
		public let username: String
		public let roles: Set<String>
		public let record: PasswordRecord

		public init(identityID: String, username: String, roles: Set<String> = [], record: PasswordRecord) {
			self.identityID = identityID
			self.username = username
			self.roles = roles
			self.record = record
		}
	}

	/// the csrf scopes the ceremony's forms mint and validate.
	///
	/// the wire identity is the raw value, so adopting this scope moves no byte:
	/// a token minted for `.login` carries the payload the string `"login"`
	/// carried, and a token a host minted for the same scope validates here.
	public enum Scope: String, CSRFScope {
		/// the login form's token.
		case login
		/// the sign-out form's token.
		case logout
	}

	/// the login form's two field names. the ceremony's view and its decoder
	/// read one declaration each, so the input's `name` and the parse cannot
	/// drift.
	public static let usernameField = FormField<String>("username")
	public static let passwordField = FormField<Password>("password")

	/// the mint's throttle bucket. `HTTPRequest` carries no transport peer, so
	/// the ceremony cannot key on the caller's address.
	private static let mintBucket = "anonymous"

	/// the accounts a sign-in may match, in declaration order.
	public let accounts: [Account]
	/// the argon2 seam: every verify runs behind its global permit cap and the
	/// injected executor.
	public let verifier: BoundedPasswordVerifier
	/// the session store a successful sign-in writes to.
	public let store: InMemoryAuthSessionStore
	/// the resolver a sign-out reads — the same store the cookie is keyed into.
	public let resolver: CookieSessionResolver
	/// the host whose cookie attributes (`cookieName`, `secureCookies`) and
	/// `signOut(for:)` teardown the ceremony uses.
	public let host: AuthenticatedHost
	/// the hmac secret the form tokens are signed with.
	private let csrfSecret: String
	/// where a signed-out or unauthenticated visitor is sent.
	public let loginPath: String
	/// the path the sign-out form posts to.
	public let logoutPath: String
	/// how long a minted session lives, in seconds.
	public let sessionLifetime: TimeInterval

	/// a page's mint refreshes must not burn submit attempts, so the page and the
	/// submit keep separate budgets: 60 mints a minute, 20 submits a minute.
	/// the mint throttle also covers a failure page's fresh token, so no path
	/// mints faster than a page load.
	private let pageThrottle = LoginThrottle(windowSeconds: 60, maxAttempts: 60)
	private let throttle = LoginThrottle(windowSeconds: 60, maxAttempts: 20)
	private let tokens = SingleUseTokenStore()
	/// the record an unknown username verifies against, so "no such user" costs
	/// the same argon2 pass "wrong password" costs. a fixed zero salt and hash
	/// at the strongest parameters any account declares (most memory, then
	/// time, then parallelism): nothing can ever match it, and the cost is the
	/// parameters', never the bytes — and never less than an account's own.
	private let dummyRecord: PasswordRecord

	public init(
		accounts: [Account],
		verifier: BoundedPasswordVerifier,
		store: InMemoryAuthSessionStore,
		resolver: CookieSessionResolver,
		host: AuthenticatedHost,
		csrfSecret: String,
		loginPath: String = "/login",
		logoutPath: String = "/logout",
		sessionLifetime: TimeInterval = 8 * 3600
	) {
		self.accounts = accounts
		self.verifier = verifier
		self.store = store
		self.resolver = resolver
		self.host = host
		self.csrfSecret = csrfSecret
		self.loginPath = loginPath
		self.logoutPath = logoutPath
		self.sessionLifetime = sessionLifetime
		let strongest = accounts.map(\.record.parameters).max { lhs, rhs in
			(lhs.memoryCostKiB, lhs.timeCost, lhs.parallelism) < (rhs.memoryCostKiB, rhs.timeCost, rhs.parallelism)
		} ?? .interactive
		self.dummyRecord = PasswordRecord(
			salt: [UInt8](repeating: 0, count: 16),
			hash: [UInt8](repeating: 0, count: 32),
			parameters: strongest
		)
	}

	// MARK: - the routes

	/// the ceremony's three routes: `GET login` (mint, reserve, render), `POST
	/// login` (validate, consume, throttle, verify, mint session) and `POST
	/// logout` (validate, tear down through the host).
	///
	/// the login view receives the failure message (`nil` on a clean render) and
	/// the csrf token its form must carry in `_csrf`.
	public func routes<Login: BufferRendering>(
		@ViewBuilder login: @escaping @Sendable (_ error: String?, _ csrfToken: String) -> Login
	) -> [Route] {
		[
			Route.get(PathPattern(loginPath)) { request in await loginPage(request, login: login) },
			Route.post(PathPattern(loginPath)) { request in await submit(request, login: login) },
			Route.post(PathPattern(logoutPath)) { request in await logout(request) },
		]
	}

	/// a page's sign-out form token, same scope and secret. a page mints it once
	/// with the store so a tab left open keeps a working sign-out button.
	///
	/// forwards to ``logoutToken(secret:lifetime:)`` so the one minting door is
	/// the static one; the legacy `try? … ?? ""` swallow stays only on this
	/// compatibility surface.
	public func logoutToken() -> String {
		(try? Self.logoutToken(secret: csrfSecret, lifetime: sessionLifetime)) ?? ""
	}

	/// a sign-out form token minted before any ceremony exists — the static
	/// door a page renderer can call without holding the ceremony instance,
	/// with no init-order cycle and no silent `?? ""` swallow.
	public static func logoutToken(secret: String, lifetime: TimeInterval) throws -> String {
		try CSRFProtection.token(
			for: Scope.logout,
			secret: secret,
			maxAge: Epoch(lifetime)
		)
	}

	/// the parameters an unknown username's dummy verify runs at — the strongest
	/// any account declares (`.interactive` when there are none). package so a
	/// test can pin it without exposing the record.
	package var dummyVerifyParameters: Argon2Parameters { dummyRecord.parameters }

	// MARK: - the handlers

	/// GET login: throttle the mint, reserve the single-use token under its own
	/// per-render key, then render the login view.
	private func loginPage<Login: BufferRendering>(
		_ request: HTTPRequest,
		login: @Sendable (String?, String) -> Login
	) async -> HTTPResponse {
		guard pageThrottle.record(Self.mintBucket), let token = mint(), let key = Self.renderKey() else {
			return Self.tooMany
		}
		guard await tokens.reserve(token, expiresAt: expiry(token), key: key) else {
			return Self.tooMany
		}
		return HTTPResponse(login(nil, token).markup)
	}

	/// POST login: the security ordering, in order.
	///
	/// 1. the form's csrf token is validated statelessly (hmac + embedded expiry)
	///    and then consumed from the single-use store — BEFORE any KDF runs, so a
	///    replayed token is refused without an argon2 pass.
	/// 2. the per-account throttle records the attempt and answers 429 when the
	///    budget is spent.
	/// 3. an unknown username still verifies against a dummy record: "no such
	///    user" costs the same KDF and answers the same message as "wrong
	///    password".
	/// 4. a valid sign-in mints an `AuthenticatedSession` in the store and
	///    answers 303 with the host's httpOnly session cookie.
	private func submit<Login: BufferRendering>(
		_ request: HTTPRequest,
		login: @Sendable (String?, String) -> Login
	) async -> HTTPResponse {
		guard case .form(let fields) = request.body,
			let csrf = fields["_csrf"],
			CSRFProtection.validate(csrf, for: Scope.login, secret: csrfSecret)
		else { return await failure("invalid or expired form token — try again", login: login) }
		// consume before the KDF: a replay never runs a hash.
		guard await tokens.consume(csrf, expiresAt: expiry(csrf)) else {
			return await failure("invalid or expired form token — try again", login: login)
		}

		let username = Self.usernameField.decode(fields) ?? ""
		let password = Self.passwordField.decode(fields)?.secret ?? ""
		let userKey = "user:\(username.lowercased())"
		guard throttle.record(userKey) else { return Self.tooMany }

		// constant-time username compare across every account, then argon2 behind
		// the global permit cap and the injected executor: an unknown user burns
		// the same verify against the dummy record, so "no such user" costs what
		// "wrong password" costs.
		let candidate = Self.match(username, in: accounts)
		let record = candidate?.record ?? dummyRecord
		let valid = (try? await verifier.verify(password: [UInt8](password.utf8), record: record)) ?? false
		guard let account = candidate, valid else {
			return await failure("invalid credentials", login: login)
		}
		throttle.reset(userKey)

		guard let cookie = await mintSession(identityID: account.identityID) else {
			return HTTPResponse(status: 500, body: .text("500 — entropy unavailable"))
		}
		return HTTPResponse(status: .redirect, cookies: [cookie], body: .redirect(to: "/"))
	}

	/// POST logout: the form token, then the host's one-call teardown (sockets,
	/// router table, page state, store record), answering its 303 + clearing
	/// cookie.
	///
	/// the token is consumed after it validates, so a replay of the same
	/// sign-out form is refused with 403 instead of running the teardown again.
	private func logout(_ request: HTTPRequest) async -> HTTPResponse {
		guard case .form(let fields) = request.body,
			let csrf = fields["_csrf"],
			CSRFProtection.validate(csrf, for: Scope.logout, secret: csrfSecret)
		else { return HTTPResponse(status: 403, body: .text("invalid or expired form token")) }
		guard await tokens.consume(csrf, expiresAt: expiry(csrf)) else {
			return HTTPResponse(status: 403, body: .text("invalid or expired form token"))
		}
		do {
			return try await host.signOut(for: request)
		} catch {
			return HTTPResponse(status: 500, body: .text("500 — sign-out failed"))
		}
	}

	// MARK: - helpers

	/// the account whose username equals `username`, compared in constant time
	/// against every account so a miss costs what a hit costs.
	static func match(_ username: String, in accounts: [Account]) -> Account? {
		let submitted = [UInt8](username.utf8)
		var found: Account?
		for account in accounts {
			if constantTimeEquals(submitted, [UInt8](account.username.utf8)), found == nil {
				found = account
			}
		}
		return found
	}

	/// the 429 a throttled request earns: the same body and `Retry-After` window
	/// whatever the budget that refused it.
	static var tooMany: HTTPResponse {
		HTTPResponse(status: 429, headers: ["Retry-After": "60"], body: .text("too many requests — try again later"))
	}

	/// a token's embedded expiry on the store's clock.
	private func expiry(_ token: String) -> TimeInterval {
		CSRFProtection.expiry(of: token).map { TimeInterval($0) } ?? 0
	}

	/// a fresh login-form token, or nil when os entropy fails.
	private func mint() -> String? {
		try? CSRFProtection.token(for: Scope.login, secret: csrfSecret)
	}

	/// a failure page's token: fresh (the presented one is spent), minted under
	/// the page's mint throttle and reserved under its own render key, so a
	/// failure loop cannot stockpile tokens or spend any other visitor's
	/// budget. an exhausted budget or an entropy failure answers 429.
	private func failure<Login: BufferRendering>(
		_ message: String,
		login: @Sendable (String?, String) -> Login
	) async -> HTTPResponse {
		guard pageThrottle.record(Self.mintBucket), let token = mint(), let key = Self.renderKey() else {
			return Self.tooMany
		}
		guard await tokens.reserve(token, expiresAt: expiry(token), key: key) else {
			return Self.tooMany
		}
		return HTTPResponse(login(message, token).markup)
	}

	/// a per-render reserve key: the store's outstanding budget is a
	/// per-principal anti-stockpile cap, not a page-render budget — one shared
	/// key would let five unsubmitted forms lock every visitor out of the login
	/// page. the store's global `maxEntries` and the mint throttle still bound
	/// memory and rate.
	private static func renderKey() -> String? {
		(try? SessionToken.generate()).map { "render:" + Base64.encodeURL($0) }
	}

	/// mint one session: a `sessionLifetime` row keyed by the token's hash, a
	/// csrf seed, and the host's httpOnly cookie carrying the raw token. nil when
	/// os entropy is unavailable, so the caller answers its own failure.
	private func mintSession(identityID: String) async -> SessionCookie? {
		guard let token = try? SessionToken.generate(),
			let id = try? SessionToken.generate(),
			let seed = try? SessionToken.generate(),
			let hash = try? SessionToken.hash(token)
		else { return nil }
		let now = Date()
		let session = AuthenticatedSession(
			id: id,
			tokenHash: hash,
			identityID: identityID,
			csrfSeed: seed,
			createdAt: now,
			expiresAt: now.addingTimeInterval(sessionLifetime),
			lastSeenAt: now
		)
		do {
			try await store.create(session)
		} catch {
			return nil
		}
		return host.sessionCookie(token: token, maxAge: Int(sessionLifetime))
	}
}
