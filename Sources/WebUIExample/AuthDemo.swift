import Foundation
import ServiceLifecycle
import Synchronization
import WebUI
import WebUIDesignSystem
import WebUIAuth
import WebUIHost
import WebUIServer

// MARK: - the login screen's layout
//
// the design sheet ships in every page and has no rule for `.login*`, so this
// screen scopes its own vocabulary — as `Style` values, so the class token on
// each element and the rule in the document's `@layer host` block arrive
// together. comment-free on purpose — these rules ship.

/// the sign-in screen's layout: five rules, shared by the login card and the
/// passkey enrollment page.
@StyleScope
enum LoginLayout {
	/// the centred page frame.
	static let page = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.center),
		.minHeight(.custom("100vh")),
		.padding(4),
	].compactMap { $0 })

	/// the card: a bounded panel on the raised surface.
	static let card = Style([
		.width(.percent(100)),
		.maxWidth(.rem(24)),
		.raw(.custom("background"), "var(--color-bg-raised)"),
		.raw(.border, "var(--border-width) solid var(--color-border)"),
		.cornerRadius(.card),
		.shadow(.lg),
		.padding(8),
	].compactMap { $0 })

	/// the card's title.
	static let cardHeading = Style([
		.margin(.bottom, 6),
	].compactMap { $0 })

	/// the form: one column of fields.
	static let form = Style([
		.display(.flex),
		.raw(.flexDirection, "column"),
		.raw(.gap, "var(--space-4)"),
	].compactMap { $0 })

	/// the failure banner above the form.
	static let error = Style([
		.raw(.custom("background"), "var(--color-danger-soft)"),
		.raw(.border, "var(--border-width) solid var(--color-danger)"),
		.cornerRadius(.md),
		.raw(.padding, "var(--space-3) var(--space-4)"),
		.margin(.bottom, 5),
		.fontSize(.sm),
		.color(.danger),
	].compactMap { $0 })
}

// MARK: - the login form's markup hook

/// the login form's class token.
///
/// the shipped sheet declares no rule for it — the form's look is
/// ``LoginLayout/form`` — but `designer/passkey-smoke.mjs` clicks
/// `form.login__form button`, so the class stays as a typed hook rather than a
/// string, and it is written through the sheet-token door the typed form has
/// room for.
enum LoginClass: String, Sendable, CSSClass, SheetClassToken {
	/// the sign-in form.
	case form = "login__form"

	/// the same token through the sheet-token door.
	var cssClass: String { rawValue }
}

// MARK: - the screens' identity vocabulary

/// the csrf scopes this app's forms mint and validate.
///
/// a scope's wire identity is its raw value, so adopting it moves no byte: a
/// token minted for `.login` carries the payload the string `"login"` carried.
enum AuthCSRF: String, CSRFScope {
	/// the login form's token.
	case login
	/// the sign-out form's token.
	case logout
	/// the assertion ceremony's token, minted on the login card.
	case passkeyLogin = "passkey-login"
	/// the registration ceremony's token, minted on the enrollment page.
	case passkeyEnroll = "passkey-enroll"
}

/// every dom region the two authenticated screens render, one declaration per
/// element a patch, a handler or a gate addresses.
@IDScope
enum AuthRegion {
	/// the dashboard's root.
	case app
	/// the counter's patchable value.
	case counterValue
	/// the counter's decrement button.
	case btnDec
	/// the counter's increment button.
	case btnInc
	/// the counter's reset button.
	case btnReset
	/// the login card's sign-in button.
	case loginSubmit
}

/// the readable `data-testid` names the passkey gate addresses.
///
/// a dom id is obfuscated so it cannot drift into a selector; these are the
/// deliberate exception, so the gate's spelling stays readable while the id
/// stays minted.
enum AuthHook: String, TestHook {
	/// the session identity line.
	case session = "app-session"
	/// the sign-out button.
	case logout = "logout-submit"
	/// the login card's sign-in button.
	case loginSubmit = "login-submit"
	/// the login form's username input.
	case loginUsername = "login-username"
	/// the login form's password input.
	case loginPassword = "login-password"
}

// MARK: - the routes the screens post to

/// the login POST: the form's `action` and the router's pattern are one
/// declaration, so a form cannot post to a route the app never registered.
struct AuthLoginPath: StaticRoutePath { static let pattern: PathPattern = "/login" }

/// the sign-out POST.
struct AuthLogoutPath: StaticRoutePath { static let pattern: PathPattern = "/logout" }

// MARK: - the screens' policy

/// the login and passkey screens' content-security policy.
///
/// one policy for both: no inline script and no third-party origin — the form
/// posts to this origin and the passkey bridge is a same-origin script.
/// `form-action` and `base-uri` are meta-valid; clickjacking control
/// (`frame-ancestors`) is header-only and the server sends it.
enum AuthPagePolicy {
	static let form = ContentSecurityPolicy([
		.defaultSrc: [.selfSource],
		.scriptSrc: [.selfSource],
		.styleSrc: [.selfSource, .unsafeInline],
		.imgSrc: [.selfSource, .scheme("data:")],
		.formAction: [.selfSource],
		.baseURI: [.selfSource],
	])
}

// MARK: - the form's fields

/// the login form's two fields: the controls the page renders and the text the
/// handler decodes read one declaration each, so the input's `name` and the
/// parse cannot drift — and a field mints its id from its declaration line, so
/// these two declarations keep the lines they hold: a line added or removed
/// above them moves the login page's `for`/`id` pairs.
private let usernameField = FormField<String>("username")
private let passwordField = FormField<Password>("password")

/// one `class` attribute from control tokens, in emit order.
///
/// a `ClassName` names one token by construction and a button carries several
/// (`button button--ghost button--sm`); this joins the declared tokens with the
/// space the element merge uses, so no call site spells a class list by hand.
private func controlClasses(_ tokens: ControlClass...) -> ClassName {
	ClassName(tokens.map(\.rawValue).joined(separator: " "))
}

/// the sign-in screen: public, anonymous, no runtime and no session — so it is a
/// pure function, not a `StatefulPage`. `SessionPages` has no door for a page no
/// principal reaches, which is the one screen an authenticated app always has.
///
/// the passkey block is optional: a challenge budget that is spent (or an
/// entropy failure while minting its csrf token) drops the controls and leaves
/// the password form, which never depends on either.
func loginScreen(error: String?, csrfToken: String, passkeys: PasskeyLoginControls?) -> String {
	let body = Div {
		Div {
			Heading("Sign in", level: .h1)
				.styled(LoginLayout.cardHeading)
			if let error { Div { Text(error) }.styled(LoginLayout.error) }
			Form(to: AuthLoginPath(), csrfToken: csrfToken) {
				LabeledField("Username", field: usernameField) {
					Input(usernameField, placeholder: "admin", required: true)
						.testHook(AuthHook.loginUsername)
				}
				LabeledField("Password", field: passwordField) {
					Input(passwordField, placeholder: "password", required: true)
						.testHook(AuthHook.loginPassword)
				}
				Button("Sign in", id: AuthRegion.loginSubmit, class: controlClasses(.button, .buttonPrimary), type: .submit)
					.sheetClass(SheetClass.buttonMd)
					.testHook(AuthHook.loginSubmit)
			}
			.styled(LoginLayout.form)
			.sheetClass(LoginClass.form)
			if let passkeys { passkeys.testHook(PasskeyHook.loginBlock) }
		}
		.styled(LoginLayout.card)
	}
	.styled(LoginLayout.page)
	.styleScope(LoginLayout.self)
	return WebUIDocument(
		body: body,
		title: "Sign in",
		contentSecurityPolicy: AuthPagePolicy.form,
		includeRuntime: false
	).markup.html
}

// MARK: - the dashboard's class vocabulary

/// the dashboard's own class tokens.
///
/// the design sheet declares none of them, so the generated `SheetClass`
/// catalog has no member and a `SheetClass` reference cannot spell them. naming
/// them once keeps every class in this file typed and lists the whole
/// unstyleable vocabulary in one place.
///
/// the tokens ride both doors: `CSSClass` for a `class:` parameter, and
/// `SheetClassToken` for ``View/sheetClass(_:)`` — which is how the sign-out
/// form keeps its hook, because the typed form door takes no class.
enum DashboardClass: String, Sendable, CSSClass, SheetClassToken {
	case app
	case header = "app__header"
	case session = "app__session"
	case logout = "app__logout"
	case content = "app__content"
	case counterValue = "counter-value"
	case actions = "app__actions"

	/// the same token through the sheet-token door.
	var cssClass: String { rawValue }
}

/// the demo's one authenticated screen: a pure function of the session's state.
/// a control mutates through `PageActions`, so a click ships the bytes the differ
/// produced and nothing an author wrote by hand.
struct Dashboard: StatefulPage {
	struct State: Sendable {
		/// the subject this session authenticates, under its typed name.
		var identity = SubjectID("")
		var roles = ""
		/// the session's logout form token, minted once with the store, so a tab
		/// left open keeps a working sign-out button.
		var logoutToken = ""
		var count = 0
	}

	/// the demo's signing secret: the logout token is minted once, when the
	/// session's store is seeded.
	let secret: String

	/// the handler a render outside a hosted pass gets: the same bytes, and
	/// nothing to route to.
	static let inert: OutcomeHandler = { _ in .fragments([]) }

	func initialState() -> State { State() }

	/// the state a fresh session starts from: the seeded principal and a logout
	/// token minted once per session.
	func initialState(for seed: PageSeed) -> State {
		State(
			identity: SubjectID(seed.identityID ?? ""),
			roles: seed.identityID.map { _ in seed.roles.sorted().joined(separator: ", ") } ?? "none",
			logoutToken: (try? CSRFProtection.token(for: AuthCSRF.logout, secret: secret, maxAge: 8 * 3600)) ?? ""
		)
	}

	func body(_ state: State) -> some View {
		let actions = self.actions
		let bump = actions?.handler { $0.count += 1 } ?? Self.inert
		return Div(id: AuthRegion.app, class: ClassName(DashboardClass.app)) {
			Header(class: ClassName(DashboardClass.header)) {
				Heading("Member Dashboard", level: .h1)
				Div(class: ClassName(DashboardClass.session)) {
					Text("signed in as \(state.identity) · roles: \(state.roles)")
					// a native post form: no event handler, so the runtime does not
					// hijack the submit. the token is the session's.
					Form(to: AuthLogoutPath(), csrfToken: state.logoutToken) {
						Button("sign out", class: controlClasses(.button, .buttonGhost, .buttonSmall), type: .submit)
							.testHook(AuthHook.logout)
					}
					.sheetClass(DashboardClass.logout)
				}
				.testHook(AuthHook.session)
			}
			Main(class: ClassName(DashboardClass.content)) {
				WebUICard(elevation: .elevated) {
					Heading("Counter", level: .h3)
					// the value is the control, not beside it: a bound value outside
					// every patchable region id is residue, and the differ answers
					// that honestly with the whole page.
					Div(id: AuthRegion.counterValue, class: ClassName(DashboardClass.counterValue)) {
						Span { Text("\(state.count)") }
					}
					.control(target: AuthRegion.counterValue, perform: bump)
					Div(class: ClassName(DashboardClass.actions)) {
						Button("−1", id: AuthRegion.btnDec, type: .button)
							.buttonStyle(.secondary)
							.controlSize(.sm)
							.on(.click, id: AuthRegion.btnDec.idToken,
								outcome: actions?.handler { $0.count -= 1 } ?? Self.inert)
						Button("+1", id: AuthRegion.btnInc, type: .button)
							.buttonStyle(.primary)
							.controlSize(.sm)
							.on(.click, id: AuthRegion.btnInc.idToken,
								outcome: actions?.handler { $0.count += 1 } ?? Self.inert)
						Button("reset", id: AuthRegion.btnReset, type: .button)
							.buttonStyle(.ghost)
							.controlSize(.sm)
							.on(.click, id: AuthRegion.btnReset.idToken,
								outcome: actions?.handler { $0.count = 0 } ?? Self.inert)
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
	let secret: String
	/// the relying party id this demo's passkey ceremonies name; also the host
	/// half of the origin the ws upgrade check admits.
	let passkeyRPID: String
	/// whether the session cookie carries `Secure`. off by default because the
	/// demo serves plain http on localhost; opt in with `--secure-cookies` when
	/// a TLS terminator fronts the host.
	let secureCookies: Bool
	let passwordRecord: PasswordRecord
	/// the thread pool's lifetime: the service starts and stops it inside
	/// `run()`, so this type never calls start or shutdown itself.
	let passwordService: PasswordThreadPoolService
	/// the demo's passkey half: the relying party that owns both ceremonies
	/// over its in-memory stores (a restart forgets every credential).
	let passkeys: PasskeyRelyingParty
	/// the argon2 seam: one global permit cap in front of the service's pool.
	let passwordVerifier: BoundedPasswordVerifier
	/// a page's mint refreshes must not burn submit attempts, so the page and the
	/// submit keep separate budgets.
	let pageThrottle = LoginThrottle(windowSeconds: 60, maxAttempts: 60)
	let throttle = LoginThrottle(windowSeconds: 60, maxAttempts: 20)
	let tokens = SingleUseTokenStore()
	/// the built host, late-bound: the routes are handed to the service's
	/// initializer before the host they route to exists.
	let host = HostLink()

	init(
		passwordService: PasswordThreadPoolService,
		port: Int,
		passkeyRPID: String,
		secureCookies: Bool = false
	) throws {
		let salt = try PasswordVerifier.makeSalt()
		let store = InMemoryAuthSessionStore()
		let resolver = CookieSessionResolver(store: store, identities: DictionaryIdentityDirectory([
			Identity(subject: SubjectID(Self.username), roles: [Role.member, Role.admin])
		]))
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
		self.secret = secret
		self.passkeyRPID = passkeyRPID
		self.secureCookies = secureCookies
		self.passwordService = passwordService
		self.passwordVerifier = BoundedPasswordVerifier(permits: 4, executor: passwordService.executor)
		self.passwordRecord = PasswordRecord(salt: salt, hash: hash, parameters: .interactive)
		self.passkeys = passkeys
	}

	/// the composed service: ceremony routes beside the host's page route, the
	/// four security seams installed by the composable initializer, and a
	/// dashboard document built by `WebUIDocument(hosted:title:)`.
	func makeService(port: Int, maxConnections: Int) -> AuthenticatedHostService {
		// `--host` picks the bind address (default `0.0.0.0`; `::` binds both
		// address families on linux where net.ipv6.bindv6only is off).
		let bindHost = stringFlag("--host", fallback: "0.0.0.0")
		// a non-loopback bind without `Secure` cookies sends the session cookie
		// in cleartext: say so at startup, unconditionally.
		if !secureCookies, !isLoopbackHost(bindHost) {
			FileHandle.standardError.write(Data(
				"warning: AuthDemo is serving http on \(bindHost) with secure cookies disabled — session cookies travel in cleartext; pass --secure-cookies behind a TLS terminator\n".utf8
			))
		}
		var config = WebUIServerConfig(
			host: bindHost,
			port: port,
			maxConnections: maxConnections,
			requireRenderToken: true
		)
		// the browser half of both ceremonies. the views emit the tag; this is
		// the one place the bytes are served from.
		config.assets.append(WebUIAsset(PasskeysJS.self, path: PasskeyRuntime.scriptPath).registration)
		// the ws upgrade carries the page's origin; admit the one this process
		// serves, plus the loopback spellings of the same port.
		config.authorizer = HostAuthorizer(
			resolver: resolver,
			allowedOrigins: [
				"http://\(passkeyRPID):\(port)",
				"http://localhost:\(port)",
				"http://127.0.0.1:\(port)",
			]
		)
		let table = RouterTable()
		let service = AuthenticatedHostService(
			resolver: resolver,
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: resolver,
			loginPath: "/login",
			secureCookies: secureCookies,
			config: config,
			extraRoutes: routes,
			unauthenticated: .redirectPreservingNext(to: "/login")
		) { pages in
			[pages.page(Dashboard(secret: secret), at: "/", title: "Member Dashboard") { doc in
				WebUIDocument(hosted: doc, title: "Member Dashboard").markup.html
			}]
		}
		host.set(service.host)
		return service
	}

	/// the composition, as one `ServiceGroup`: the password pool and the
	/// service the composable initializer builds — the server, the host's four
	/// ports, the per-session state layer and the reaper. the group owns every
	/// lifetime — the pool's start and stop included.
	func run(port: Int, maxConnections: Int) async throws {
		try await ServiceGroup(
			services: [passwordService, makeService(port: port, maxConnections: maxConnections)],
			gracefulShutdownSignals: [.sigterm, .sigint]
		).run()
	}
}

/// the built host behind a late-bound handle, for the one ceremony route that
/// has to sign a session out.
final class HostLink: Sendable {
	private let value = Mutex<AuthenticatedHost?>(nil)

	func set(_ host: AuthenticatedHost) { value.withLock { $0 = host } }

	var host: AuthenticatedHost? { value.withLock { $0 } }
}

// MARK: - ceremony

extension AuthDemo {
	/// this app's ceremony routes, riding alongside the host's page route.
	var routes: [Route] {
		[
			Route.get("/login") { request in await loginPage(request) },
			Route.post("/login") { request in await login(request) },
			Route.post("/auth/passkey/finish") { request in await passkeySignIn(request) },
			Route.get("/settings/passkeys") { request in await passkeySettings(request) },
			Route.post("/me/passkeys/finish") { request in await passkeyEnroll(request) },
			Route.post("/logout") { request in await logout(request) },
		]
	}

	static var tooMany: HTTPResponse {
		HTTPResponse(status: 429, headers: ["Retry-After": "60"], body: .text("too many requests — try again later"))
	}

	/// a token's embedded expiry on the store's clock.
	static func expiry(_ token: String) -> TimeInterval {
		CSRFProtection.expiry(of: token).map { TimeInterval($0) } ?? 0
	}

	/// a fresh login-form token, or nil when os entropy fails.
	func mint() -> String? { try? CSRFProtection.token(for: AuthCSRF.login, secret: secret) }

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
		guard let csrf = try? CSRFProtection.token(for: AuthCSRF.passkeyLogin, secret: secret),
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
	func mintSession(identityID: SubjectID) async -> SessionCookie? {
		guard let token = try? SessionToken.generate(),
		      let id = try? generateSecureRandomBytes(count: 16),
		      let seed = try? generateSecureRandomBytes(count: 16),
		      let hash = try? SessionToken.hash(token)
		else { return nil }
		try? await store.create(AuthenticatedSession(
			id: id, tokenHash: hash, identityID: identityID.rawValue, csrfSeed: seed,
			createdAt: Date(), expiresAt: Date().addingTimeInterval(8 * 3600), lastSeenAt: Date()
		))
		return CookieSessionResolver.sessionCookie(token: token, secure: secureCookies, maxAge: 8 * 3600)
	}

	func login(_ request: HTTPRequest) async -> HTTPResponse {
		guard case .form(let fields) = request.body,
		      let csrf = fields["_csrf"],
		      CSRFProtection.validate(csrf, for: AuthCSRF.login, secret: secret)
		else { return await failure("invalid or expired form token — try again") }
		guard await tokens.consume(csrf, expiresAt: Self.expiry(csrf), key: Self.bucket) else {
			return await failure("invalid or expired form token — try again")
		}
		let username = usernameField.decode(fields) ?? ""
		let userKey = "user:\(username.lowercased())"
		guard throttle.record(userKey) else { return Self.tooMany }

		// constant-time username compare, then argon2 behind the global permit cap
		// and the service's thread pool: an unknown user burns the same verify, so
		// "no such user" costs what "wrong password" costs.
		let matches = constantTimeEquals([UInt8](username.utf8), [UInt8](Self.username.utf8))
		let valid = (try? await passwordVerifier.verify(
			password: [UInt8](passwordField.decode(fields)?.secret.utf8 ?? "".utf8),
			record: passwordRecord
		)) ?? false
		guard matches, valid else { return await failure("invalid credentials") }
		throttle.reset(userKey)

		guard let cookie = await mintSession(identityID: SubjectID(Self.username)) else {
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
			let target = request.query.isEmpty
				? request.path
				: request.path + "?" + request.query.keys.sorted().map { "\($0)=\(request.query[$0] ?? "")" }.joined(separator: "&")
			return HTTPResponse(
				status: .redirect,
				body: .redirect(to: "/login?next=" + SameOriginPath.percentEncode(target))
			)
		}
		let identityID = auth.identity?.subjectID ?? SubjectID(auth.session.identityID)
		guard let user = try? PasskeyUser(
			id: PasskeyUser.handle(for: identityID.rawValue), name: identityID.rawValue, displayName: identityID.rawValue
		), let csrf = try? CSRFProtection.token(for: AuthCSRF.passkeyEnroll, secret: secret)
		else { return Self.passkeyUnavailable }
		let ceremony: RegistrationCeremony
		do {
			ceremony = try await passkeys.beginRegistration(
				for: user,
				identityID: identityID.rawValue,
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
		guard let csrf = request.header("x-csrf-token"),
		      CSRFProtection.validate(csrf, for: AuthCSRF.passkeyEnroll, secret: secret)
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
		guard let csrf = request.header("x-csrf-token"),
		      CSRFProtection.validate(csrf, for: AuthCSRF.passkeyLogin, secret: secret)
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
		guard let cookie = await mintSession(identityID: SubjectID(assertion.identityID)) else {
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
		      CSRFProtection.validate(csrf, for: AuthCSRF.logout, secret: secret)
		else { return HTTPResponse(status: 403, body: .text("invalid or expired form token")) }
		guard let built = host.host else { return Self.tooMany }
		return (try? await built.signOut(for: request)) ?? Self.tooMany
	}
}

// MARK: - entry point

struct WebUIAuthExample {
	static func run(port: Int) async throws {
		// the port the relying party's origin names and the port the server
		// binds must be the same number, or every ceremony fails on the
		// browser's origin check — the dispatcher resolves it once.
		// the pool's lifetime is the group's: `PasswordThreadPoolService.run()`
		// starts it and stops it, so this entry point owns neither call.
		let passwordService = PasswordThreadPoolService(
			numberOfThreads: intFlag("--argon2-workers", fallback: 2)
		)
		let demo = try AuthDemo(
			passwordService: passwordService,
			port: port,
			passkeyRPID: stringFlag("--passkey-rp-id", fallback: "localhost"),
			secureCookies: boolFlag("--secure-cookies", fallback: false)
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

/// a valueless switch: present anywhere in argv turns it on.
func boolFlag(_ name: String, fallback: Bool) -> Bool {
	CommandLine.arguments.contains(name) || fallback
}

/// the addresses that stay on the machine: a bind there never leaves the host.
func isLoopbackHost(_ host: String) -> Bool {
	let bare = host.hasPrefix("[") && host.hasSuffix("]")
		? String(host.dropFirst().dropLast())
		: host
	return bare == "127.0.0.1" || bare == "::1" || bare == "localhost"
}
