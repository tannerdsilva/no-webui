import Foundation
import Logging
import NIOHTTP1
import RAW
import ServiceLifecycle
import WebUI
import WebUIDesignSystem
import WebUIAuth
import WebUIHost
import WebUIPasskey
import WebUIServer
import WebUIState

// MARK: - the login screen's layout
//
// the design sheet ships in every page and has no rule for `.login*`, so this
// screen scopes its own vocabulary. comment-free on purpose — these bytes ship.
let loginLayoutStyles = """
.login { display: flex; align-items: center; justify-content: center; min-height: 100vh; padding: var(--space-4); }
.login__card { width: 100%; max-width: 24rem; background: var(--color-bg-raised); border: var(--border-width) solid var(--color-border); border-radius: var(--radius-card); box-shadow: var(--shadow-lg); padding: var(--space-8); }
.login__card h1 { margin-bottom: var(--space-6); }
.login__form { display: flex; flex-direction: column; gap: var(--space-4); }
.login__error { background: var(--color-danger-soft); border: var(--border-width) solid var(--color-danger); border-radius: var(--radius-md); padding: var(--space-3) var(--space-4); margin-bottom: var(--space-5); font-size: var(--font-size-sm); color: var(--color-danger); }
"""

/// the sign-in screen: public, anonymous, no runtime and no session — so it is a
/// pure function, not a `StatefulPage`. `SessionPages` has no door for a page no
/// principal reaches, which is the one screen an authenticated app always has.
///
/// the passkey block is optional: a challenge budget that is spent (or an
/// entropy failure while minting its csrf token) drops the controls and leaves
/// the password form, which never depends on either.
func loginScreen(error: String?, csrfToken: String, passkeys: PasskeyLoginControls?) -> String {
	let body = Div(class: "login") {
		Div(class: "login__card") {
			Heading("Sign in", level: .h1)
			if let error { Div(class: "login__error") { Text(error) } }
			Form(action: "/login", method: "post", class: "login__form", csrfToken: csrfToken) {
				Label("Username", for: "username")
				Input(id: "username", name: "username", placeholder: "admin", type: .text, required: true)
				Label("Password", for: "password")
				Input(id: "password", name: "password", placeholder: "password", type: .password, required: true)
				Button("Sign in", class: "button button--primary button--md", type: .submit)
			}
			if let passkeys { passkeys }
		}
	}
	return WebUIDocument(
		title: "Sign in",
		body: body.markup,
		includeRuntime: false,
		// form-action + base-uri are meta-valid; clickjacking control is
		// header-only and the server sends it.
		contentSecurityPolicy: "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; form-action 'self'; base-uri 'self'",
		rawStyles: [loginLayoutStyles]
	).markup.html
}

// MARK: - the dashboard

/// the demo's one authenticated screen: a pure function of the session's state.
/// a control mutates through `PageActions`, so a click ships the bytes the differ
/// produced and nothing an author wrote by hand.
struct Dashboard: StatefulPage {
	struct State: Sendable {
		var identity = ""
		var roles = ""
		/// the session's logout form token, minted once with the store, so a tab
		/// left open keeps a working sign-out button.
		var logoutToken = ""
		var count = 0
	}

	/// the handler a render outside a hosted pass gets: the same bytes, and
	/// nothing to route to.
	static let inert: EventHandler = { _ in [] }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		let actions = self.actions
		let bump = actions?.handler { $0.count += 1 } ?? Self.inert
		return Div(id: "app", class: "app") {
			Header(class: "app__header") {
				Heading("Member Dashboard", level: .h1)
				Div(class: "app__session") {
					Text("signed in as \(state.identity) · roles: \(state.roles)")
					// a native post form: no event handler, so the runtime does not
					// hijack the submit. the token is the session's.
					Form(action: "/logout", method: "post", class: "app__logout", csrfToken: state.logoutToken) {
						Button("sign out", class: "button button--ghost button--sm", type: .submit)
					}
				}
			}
			Main(class: "app__content") {
				WebUICard(elevation: .elevated) {
					Heading("Counter", level: .h3)
					// the value is the control, not beside it: a bound value outside
					// every `data-component-id` is residue, and the differ answers
					// that honestly with the whole page.
					Div(id: "counter-value", class: "counter-value") {
						Span { Text("\(state.count)") }
					}
					.onFragments(.click, id: "counter-value", bump)
					Div(class: "app__actions") {
						WebUIButton("−1", appearance: .secondary, size: .sm, id: "btn-dec",
							onTap: actions?.handler { $0.count -= 1 } ?? Self.inert)
						WebUIButton("+1", appearance: .primary, size: .sm, id: "btn-inc",
							onTap: actions?.handler { $0.count += 1 } ?? Self.inert)
						WebUIButton("reset", appearance: .ghost, size: .sm, id: "btn-reset",
							onTap: actions?.handler { $0.count = 0 } ?? Self.inert)
					}
				}
			}
		}
	}
}

// MARK: - the app

/// the ceremony: a login form, a throttle and one argon2 verify. everything below
/// it — the accept loop, the websocket, the cookie, the router table, the
/// per-session stores, the idle reaper — is the framework's.
struct AuthDemo: Sendable {
	static let username = "admin"
	static let password = "password"
	/// the mint's throttle bucket. `HTTPRequest` carries no transport peer, so this
	/// app cannot key on the caller's address.
	static let bucket = "anonymous"

	let store: InMemoryAuthSessionStore
	let resolver: CookieSessionResolver
	let pages: SessionPages
	let host: AuthenticatedHost
	let secret: String
	let passwordRecord: PasswordRecord
	/// the thread pool's lifetime: the service starts and stops it inside
	/// `run()`, so this type never calls start or shutdown itself.
	let passwordService: PasswordThreadPoolService
	/// the demo's passkey half: in-memory stores (a restart forgets every
	/// credential) and the relying party that owns both ceremonies.
	let passkeyCredentials: InMemoryPasskeyCredentialStore
	let passkeyChallenges: InMemoryPasskeyChallengeStore
	let passkeys: PasskeyRelyingParty
	/// the argon2 seam: one global permit cap in front of the service's pool.
	let passwordVerifier: BoundedPasswordVerifier
	/// a page's mint refreshes must not burn submit attempts, so the page and the
	/// submit keep separate budgets.
	let pageThrottle = LoginThrottle(windowSeconds: 60, maxAttempts: 60)
	let throttle = LoginThrottle(windowSeconds: 60, maxAttempts: 20)
	let tokens = SingleUseTokenStore()

	init(passwordService: PasswordThreadPoolService, port: Int, passkeyRPID: String) throws {
		let salt = try PasswordVerifier.makeSalt()
		let store = InMemoryAuthSessionStore()
		let resolver = CookieSessionResolver(store: store, identities: DictionaryIdentityDirectory([
			Identity(id: Self.username, roles: [Role.member, Role.admin])
		]))
		let table = RouterTable()
		// one router for the demo: the pages render into it and the server
		// dispatches through it, both taken from `pages.events`.
		let events = EventRouter()
		let pages = SessionPages(events: events, routers: table)
		// one bus for the demo: the host revokes with it and the observer
		// registers each socket with it, so a logout closes the live socket.
		let bus = SocketRevocationBus()
		let secret = try CSRFProtection.generateSecret()
		let hash = try PasswordVerifier.hash(
			password: [UInt8](Self.password.utf8), salt: salt, parameters: .interactive
		)
		// the rp is built once, at construction: a host mismatch is a startup
		// error, never a surprise the first browser to enroll discovers. the
		// origin is the exact string the browser serializes, so it is derived
		// from the same host and port this process serves on.
		let passkeyCredentials = InMemoryPasskeyCredentialStore()
		let passkeyChallenges = InMemoryPasskeyChallengeStore(now: { Epoch(Date().timeIntervalSince1970) })
		let passkeys = try PasskeyRelyingParty(
			rpID: passkeyRPID,
			rpName: "WebUI Auth Demo",
			origin: "http://\(passkeyRPID):\(port)",
			credentials: passkeyCredentials,
			challenges: passkeyChallenges,
			verifier: RawP256Verifier(),
			userVerification: .required,
			now: { Epoch(Date().timeIntervalSince1970) }
		)
		self.store = store
		self.resolver = resolver
		self.pages = pages
		self.secret = secret
		self.passwordService = passwordService
		self.passwordVerifier = BoundedPasswordVerifier(permits: 4, executor: passwordService.executor)
		self.passwordRecord = PasswordRecord(salt: salt, hash: hash, parameters: .interactive)
		self.passkeyCredentials = passkeyCredentials
		self.passkeyChallenges = passkeyChallenges
		self.passkeys = passkeys
		self.host = AuthenticatedHost(
			resolver: resolver,
			catalog: AuthenticatedCatalog(pages: [Self.dashboard(pages, secret: secret)], loginPath: "/login", table: table),
			routers: table,
			revocation: bus,
			sessions: resolver,
			secureCookies: false,
			pages: pages
		)
	}

	/// the dashboard's declaration. the framework seeds a session's store from
	/// `initialState()`, which cannot see the principal — so this seeds it from the
	/// request first, then lets the framework's own loop render it.
	static func dashboard(_ pages: SessionPages, secret: String) -> Page {
		Page(pattern: "/") { request in
			let principal = request.principal
			_ = try await pages.store(for: SessionKey(hash: principal.session.tokenHash)) {
				Dashboard.State(
					identity: principal.identity?.id ?? principal.session.identityID,
					roles: principal.identity?.roles.sorted().joined(separator: ", ") ?? "none",
					logoutToken: (try? CSRFProtection.token(for: "logout", secret: secret, maxAge: 8 * 3600)) ?? ""
				)
			}
			return try await pages.render(Dashboard(), for: request, document: document)
		}
	}

	/// the dashboard's document: the design sheet, and this pass's render token.
	static func document(_ body: String, _ token: RenderToken) -> String {
		WebUIDocument(title: "Member Dashboard", body: .trusted(body),
			runtimeConfig: RuntimeConfig(renderToken: token.value)).markup.html
	}

	/// this app's ceremony in front of the host's page.
	var routes: Router {
		Router {
			Route.get("/login") { request in await loginPage(request) }
			Route.post("/login") { request in await login(request) }
			Route.post("/auth/passkey/finish") { request in await passkeySignIn(request) }
			Route.get("/settings/passkeys") { request in await passkeySettings(request) }
			Route.post("/me/passkeys/finish") { request in await passkeyEnroll(request) }
			Route.post("/logout") { request in await logout(request) }
			Route(method: .get, pattern: "/", responder: host)
		}
	}

	/// the composition, as one `ServiceGroup`: the password pool, the server, the
	/// host's four ports, the per-session state layer and the reaper. the group
	/// owns every lifetime — the pool's start and stop included.
	func run(port: Int, maxConnections: Int) async throws {
		var config = WebUIServerConfig(port: port, maxConnections: maxConnections, requireRenderToken: true)
		config.authorizer = HostAuthorizer(resolver: resolver)
		config.socketObserver = SessionLivenessObserver(stores: pages.stores, revocation: host.revocation)
		// the browser half of both ceremonies. the views emit the tag; this is
		// the one place the bytes are served from.
		config.assets.append(WebUIAsset(PasskeysJS.self, path: PasskeyRuntime.scriptPath).registration)
		let service = AuthenticatedHostService(
			host: host,
			// the host's own event router: a page rendered into a fresh one ships
			// controls the server can never dispatch.
			server: WebUIServer(router: routes, eventRouter: pages.events, config: config),
			config: config
		)
		try await ServiceGroup(
			services: [passwordService, service],
			gracefulShutdownSignals: [.sigterm, .sigint]
		).run()
	}
}

// MARK: - ceremony

extension AuthDemo {
	static var tooMany: HTTPResponse {
		HTTPResponse(status: 429, headers: ["Retry-After": "60"], body: .text("too many requests — try again later"))
	}

	/// a token's embedded expiry on the store's clock.
	static func expiry(_ token: String) -> TimeInterval {
		CSRFProtection.expiry(of: token).map { TimeInterval($0) } ?? 0
	}

	/// a fresh login-form token, or nil when os entropy fails.
	func mint() -> String? { try? CSRFProtection.token(for: "login", secret: secret) }

	/// a compact json answer. `content-type` rides the body and the header (the
	/// header is what a proxy reads), and `no-store` keeps a ceremony answer out
	/// of every cache. the body is `JSONValue.serialize`, never a literal.
	static func json(
		_ fields: [String: JSONValue],
		status: HTTPStatus = .ok,
		cookies: [SessionCookie] = []
	) -> HTTPResponse {
		HTTPResponse(
			status: status,
			headers: ["content-type": "application/json", "cache-control": "no-store"],
			cookies: cookies,
			body: .bytes(Array(JSONValue.object(fields).serialize().utf8), contentType: "application/json")
		)
	}

	/// the one refusal a passkey answer ever carries: which check failed stays
	/// in this process, because a body that names it is an oracle for anyone
	/// probing the ceremonies.
	static func passkeyRefused(_ status: HTTPStatus) -> HTTPResponse {
		json(["ok": .bool(false), "error": .string("passkey not accepted")], status: status)
	}

	/// the login card's passkey controls, or nil when entropy or its csrf mint
	/// failed — the password form still renders, so a passkey outage never takes
	/// the password path with it.
	///
	/// the assertion challenge is keyed per render rather than by the shared
	/// anonymous bucket: a shared key would cap every visitor at the store's
	/// `maxOutstandingPerKey`, which is a per-principal anti-stockpile budget and
	/// not a page-render budget. the store's global `maxEntries` still bounds
	/// memory.
	func passkeyLogin() async -> PasskeyLoginControls? {
		guard let csrf = try? CSRFProtection.token(for: "passkey-login", secret: secret),
		      let renderKey = try? generateSecureRandomBytes(count: 16),
		      let ceremony = try? await passkeys.beginAuthentication(
			      budgetKey: "render:" + Base64.encodeURL(renderKey)
		      )
		else { return nil }
		return PasskeyLoginControls(ceremony: ceremony, csrfToken: csrf)
	}

	/// GET /login: throttle the mint, reserve the single-use token under the
	/// caller's outstanding budget, then render the static page.
	func loginPage(_ request: HTTPRequest) async -> HTTPResponse {
		guard pageThrottle.record(Self.bucket), let token = mint() else { return Self.tooMany }
		guard await tokens.reserve(token, expiresAt: Self.expiry(token), key: Self.bucket) else { return Self.tooMany }
		return HTTPResponse(.trusted(loginScreen(error: nil, csrfToken: token, passkeys: await passkeyLogin())))
	}

	/// mint the demo's one session shape: an 8 hour row, a csrf seed, and the
	/// cookie that carries the token. nil when os entropy is unavailable, so
	/// each caller answers its own failure — the password form says so, the
	/// passkey answer never does.
	func mintSession(identityID: String) async -> SessionCookie? {
		guard let token = try? SessionToken.generate(),
		      let id = try? generateSecureRandomBytes(count: 16),
		      let seed = try? generateSecureRandomBytes(count: 16),
		      let hash = try? SessionToken.hash(token)
		else { return nil }
		try? await store.create(AuthenticatedSession(
			id: id, tokenHash: hash, identityID: identityID, csrfSeed: seed,
			createdAt: Date(), expiresAt: Date().addingTimeInterval(8 * 3600), lastSeenAt: Date()
		))
		return CookieSessionResolver.sessionCookie(token: token, secure: false, maxAge: 8 * 3600)
	}

	func login(_ request: HTTPRequest) async -> HTTPResponse {
		guard case .form(let fields) = request.body,
		      let csrf = fields["_csrf"],
		      CSRFProtection.validate(csrf, for: "login", secret: secret)
		else { return await failure("invalid or expired form token — try again") }
		guard await tokens.consume(csrf, expiresAt: Self.expiry(csrf), key: Self.bucket) else {
			return await failure("invalid or expired form token — try again")
		}
		let username = fields["username"] ?? ""
		let userKey = "user:\(username.lowercased())"
		guard throttle.record(userKey) else { return Self.tooMany }

		// constant-time username compare, then argon2 behind the global permit cap
		// and the service's thread pool: an unknown user burns the same verify, so
		// "no such user" costs what "wrong password" costs.
		let matches = constantTimeEquals([UInt8](username.utf8), [UInt8](Self.username.utf8))
		let valid = (try? await passwordVerifier.verify(
			password: [UInt8](fields["password"]?.utf8 ?? "".utf8),
			record: passwordRecord
		)) ?? false
		guard matches, valid else { return await failure("invalid credentials") }
		throttle.reset(userKey)

		guard let cookie = await mintSession(identityID: Self.username) else {
			return HTTPResponse(status: 500, body: .text("500 — entropy unavailable"))
		}
		return HTTPResponse(status: .redirect, cookies: [cookie], body: .redirect(to: "/"))
	}

	/// the failure page's token is minted but not reserved: reserving it would spend
	/// the caller's outstanding budget on every wrong guess.
	func failure(_ message: String) async -> HTTPResponse {
		guard let token = mint() else { return Self.tooMany }
		return HTTPResponse(.trusted(loginScreen(error: message, csrfToken: token, passkeys: await passkeyLogin())))
	}

	// MARK: - passkey ceremonies

	/// GET /settings/passkeys: the authenticated enrollment page. the session is
	/// the challenge's binding *and* its budget key, so a registration minted for
	/// one session cannot be finished from another.
	func passkeySettings(_ request: HTTPRequest) async -> HTTPResponse {
		guard let auth = try? await resolver.principal(for: request) else {
			return HTTPResponse(status: .redirect, body: .redirect(to: "/login"))
		}
		let identityID = auth.identity?.id ?? auth.session.identityID
		guard let user = try? PasskeyUser(
			id: PasskeyUser.handle(for: identityID), name: identityID, displayName: identityID
		), let csrf = try? CSRFProtection.token(for: "passkey-enroll", secret: secret)
		else { return Self.passkeyUnavailable }
		let ceremony: RegistrationCeremony
		do {
			ceremony = try await passkeys.beginRegistration(
				for: user,
				identityID: identityID,
				budgetKey: Base64.encodeURL(auth.session.id),
				binding: .session(auth.session.id)
			)
		} catch PasskeyStoreError.outstandingBudgetExceeded {
			return Self.tooMany
		} catch {
			return Self.passkeyUnavailable
		}
		return HTTPResponse(.trusted(passkeySettingsScreen(
			identityID: identityID, ceremony: ceremony, csrfToken: csrf
		)))
	}

	/// POST /me/passkeys/finish: the enrollment answer. csrf first (after the
	/// body's shape, which costs nothing to check), then the ceremony; every
	/// refusal is the same body, whatever the ceremony threw.
	func passkeyEnroll(_ request: HTTPRequest) async -> HTTPResponse {
		guard let auth = try? await resolver.principal(for: request) else {
			return HTTPResponse(status: .redirect, body: .redirect(to: "/login"))
		}
		guard case .bytes(let body) = request.body else { return Self.passkeyRefused(400) }
		guard let csrf = request.headers.first(name: "x-csrf-token"),
		      CSRFProtection.validate(csrf, for: "passkey-enroll", secret: secret)
		else { return Self.passkeyRefused(403) }
		guard let response = try? RegistrationResponse(json: body) else { return Self.passkeyRefused(400) }
		do {
			_ = try await passkeys.finishRegistration(response, binding: .session(auth.session.id))
		} catch {
			return Self.passkeyRefused(400)
		}
		return Self.json(["ok": .bool(true), "redirect": .string("/settings/passkeys")])
	}

	/// POST /auth/passkey/finish: the assertion answer. the csrf token is the
	/// login page's, not the session's — no principal exists yet — and the
	/// session is minted by the same helper the password form uses, so the
	/// cookie's shape cannot drift between the two doors.
	func passkeySignIn(_ request: HTTPRequest) async -> HTTPResponse {
		guard let csrf = request.headers.first(name: "x-csrf-token"),
		      CSRFProtection.validate(csrf, for: "passkey-login", secret: secret)
		else { return Self.passkeyRefused(403) }
		guard case .bytes(let body) = request.body,
		      let response = try? AssertionResponse(json: body)
		else { return Self.passkeyRefused(400) }
		let assertion: PasskeyAssertion
		do {
			assertion = try await passkeys.finishAuthentication(response)
		} catch {
			return Self.passkeyRefused(400)
		}
		guard let cookie = await mintSession(identityID: assertion.identityID) else {
			return Self.passkeyRefused(400)
		}
		return Self.json(["ok": .bool(true), "redirect": .string("/")], cookies: [cookie])
	}

	/// the ceremony cannot be offered at all (an unusable identity bound, or a
	/// store that refused for a reason other than its budget).
	static var passkeyUnavailable: HTTPResponse {
		HTTPResponse(status: 500, body: .text("500 — passkey ceremony unavailable"))
	}

	/// POST /logout: the form token, then the host's one-call teardown.
	func logout(_ request: HTTPRequest) async -> HTTPResponse {
		guard case .form(let fields) = request.body,
		      let csrf = fields["_csrf"],
		      CSRFProtection.validate(csrf, for: "logout", secret: secret)
		else { return HTTPResponse(status: 403, body: .text("invalid or expired form token")) }
		return (try? await host.signOut(for: request)) ?? Self.tooMany
	}
}

// MARK: - entry point

@main
struct WebUIAuthExample {
	static func main() async throws {
		// one read: the port the relying party's origin names and the port the
		// server binds must be the same number, or every ceremony fails on the
		// browser's origin check.
		let port = intFlag("--port", fallback: 9091)
		// the pool's lifetime is the group's: `PasswordThreadPoolService.run()`
		// starts it and stops it, so this entry point owns neither call.
		let passwordService = PasswordThreadPoolService(
			numberOfThreads: intFlag("--argon2-workers", fallback: 2)
		)
		let demo = try AuthDemo(
			passwordService: passwordService,
			port: port,
			passkeyRPID: stringFlag("--passkey-rp-id", fallback: "localhost")
		)
		try await demo.run(
			port: port,
			maxConnections: intFlag("--max-connections", fallback: 256)
		)
	}
}

func intFlag(_ name: String, fallback: Int) -> Int {
	guard let index = CommandLine.arguments.firstIndex(of: name),
	      index + 1 < CommandLine.arguments.count,
	      let value = Int(CommandLine.arguments[index + 1]), value > 0 else { return fallback }
	return value
}

func stringFlag(_ name: String, fallback: String) -> String {
	guard let index = CommandLine.arguments.firstIndex(of: name),
	      index + 1 < CommandLine.arguments.count else { return fallback }
	let value = CommandLine.arguments[index + 1]
	return value.isEmpty ? fallback : value
}
