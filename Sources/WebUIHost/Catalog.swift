import WebUI
import WebUIServer
import WebUIAuth

// MARK: - PageRequest

/// one page render's inputs: which path was asked for, by whom, under which
/// render token.
///
/// value type, and it carries the principal rather than reaching for
/// `AuthContext.current`: a page body that could read an ambient identity could
/// also read the *wrong* one after an await, and the type system would not
/// object.
public struct PageRequest: Sendable {
	public let path: String
	public let query: [String: String]
	/// the principal this render is for. never nil — the catalog could not have
	/// chosen a page without one.
	public let principal: AuthContext
	/// the token this render mints into the page. the client echoes it back, and
	/// the router table is keyed by it.
	public let renderToken: RenderToken

	public init(
		path: String,
		query: [String: String] = [:],
		principal: AuthContext,
		renderToken: RenderToken
	) {
		self.path = path
		self.query = query
		self.principal = principal
		self.renderToken = renderToken
	}
}

// MARK: - RenderedPage

/// one finished render pass: the bytes, the router the pass registered into,
/// and the token the page must be bound under.
///
/// §5.3 also carries `regions: RenderDigest` here. design E's region accounting
/// exists in `HTMLBuffer` but `RenderDigest` is stage 2's (agent D), so this
/// value does not name it yet — a field added when the type exists beats a
/// placeholder that pretends.
public struct RenderedPage: Sendable {
	public let html: UnsafeMarkup
	/// the router this pass registered handlers on. bound by the catalog
	/// responder; never by the page.
	public let router: EventRouter
	public let renderToken: RenderToken

	public init(html: UnsafeMarkup, router: EventRouter, renderToken: RenderToken) {
		self.html = html
		self.router = router
		self.renderToken = renderToken
	}
}

// MARK: - PageRequest + render

extension PageRequest {
	/// the render session this request's handlers must register into — exactly
	/// the render token, which is the binding contract ``SessionRouterTable``
	/// relies on so that `drop(session:)` ends every handler the page made.
	public var renderSession: RenderSessionID {
		RenderSessionID(renderToken.value)
	}

	/// the subject this pass renders for, when the session carries one.
	///
	/// the typed door to `principal.identity?.id`: a page body that keys
	/// per-user data names a ``SubjectID`` rather than passing one more
	/// interchangeable string around.
	public var subjectID: SubjectID? {
		principal.identity?.subjectID
	}

	/// render one page body into a ``RenderedPage``.
	///
	/// this is the whole of a page's plumbing: start the pass (mint counters
	/// restart, so ids are stable), render under the render context that carries
	/// this pass's router and session, and hand back the router so the catalog
	/// can bind it. a page author writes the body and nothing else.
	///
	/// **the ambient pass wins.** a server that already opened `renderSession` on
	/// its own router established a ``RenderContext`` for the request, and that
	/// router is the ONE table the socket dispatches through. installing
	/// `router` here would register this page's controls in a second table the
	/// transport never consults — the classic "page-local vs server-router"
	/// mismatch, where the page looks right and every control is dead. so the
	/// caller-supplied router is the fallback for a render that has no pass
	/// around it (a test, an embedded channel, a background job), and the
	/// ambient context is used verbatim — locale, boundary and all — when it
	/// names this pass.
	public func render<D: BufferRendering>(
		on router: EventRouter,
		_ body: () throws -> D
	) rethrows -> RenderedPage {
		let context: RenderContext
		if let ambient = RenderContext.current, ambient.session == renderSession {
			context = ambient
		} else {
			router.begin(renderSession)
			context = RenderContext(router: router, session: renderSession)
		}
		let html = try RenderContext.$current.withValue(context) {
			try body().markup
		}
		return RenderedPage(html: html, router: context.router, renderToken: renderToken)
	}
}

// MARK: - Page

/// a route, an optional role guard, and the body that renders it.
///
/// the *declared* half of §5.3's split: sendable, no router, no token, no
/// identity — everything a render adds arrives in the ``PageRequest``. so a page
/// value is comparable across requests and safe to hold for the process's life.
public struct Page: Sendable {
	/// the path this page answers. pattern matching is `WebUIServer`'s
	/// (`PathPattern`), so `/users/:id` works and a `%2f` cannot forge a
	/// segment boundary.
	public let pattern: PathPattern
	/// the role a principal must hold. nil means "any principal" — never
	/// "anyone": a page in an authenticated catalog always needs a session.
	public let requiresRole: String?
	public let render: @Sendable (PageRequest) async throws -> RenderedPage

	public init(
		pattern: PathPattern,
		requiresRole: String? = nil,
		render: @escaping @Sendable (PageRequest) async throws -> RenderedPage
	) {
		self.pattern = pattern
		self.requiresRole = requiresRole
		self.render = render
	}

	/// whether `principal` may see this page.
	public func admits(_ principal: AuthContext) -> Bool {
		guard let requiresRole else { return true }
		return principal.hasRole(requiresRole)
	}
}

// MARK: - Catalog policies

/// the same-origin path gate and the `?next=` redirect builder.
///
/// a login redirect echoes where the visitor was going, which makes the
/// requested path attacker-controlled. validating it here — one leading
/// slash, no protocol-relative `//`, no backslash, no control byte — keeps the
/// answer on the same origin; the builder percent-encodes the whole target so
/// the `next` value is one opaque token.
public enum SameOriginPath: Sendable {
	/// `raw` when it is a safe same-origin path, `nil` otherwise.
	///
	/// rejects anything that is not rooted at `/`, `//` and `/\` (browsers
	/// normalize the backslash to a second slash, turning them into a host),
	/// backslashes anywhere, and ASCII control bytes (which could split the
	/// `Location` header).
	public static func validate(_ raw: String) -> String? {
		guard raw.hasPrefix("/") else { return nil }
		guard !raw.hasPrefix("//") else { return nil }
		guard !raw.hasPrefix("/\\") else { return nil }
		guard !raw.contains("\\") else { return nil }
		for byte in raw.utf8 where byte < 0x20 || byte == 0x7f {
			return nil
		}
		return raw
	}

	/// the login redirect for an anonymous request to `path`+`query`.
	///
	/// returns `loginPath` alone when the target is invalid or already the
	/// login page (a self-redirect would loop); otherwise appends
	/// `?next=<percent-encoded target>`.
	public static func loginRedirect(
		loginPath: String,
		path: String,
		query: [String: String] = [:]
	) -> String {
		let base = validate(loginPath) ?? "/login"
		guard let safePath = validate(path), safePath != base else { return base }
		var target = safePath
		if !query.isEmpty {
			let pairs = query.keys.sorted().map { key in
				"\(encode(key))=\(encode(query[key] ?? ""))"
			}
			target += "?" + pairs.joined(separator: "&")
		}
		return base + "?next=" + encode(target)
	}

	/// percent-encode `text` with only the unreserved characters left literal.
	///
	/// the same door ``loginRedirect`` builds its `next` value with, public so
	/// a host composing its own redirect does not carry a second copy.
	public static func percentEncode(_ text: String) -> String {
		encode(text)
	}

	/// percent-encode `text` with only the unreserved characters left literal.
	private static func encode(_ text: String) -> String {
		var out = ""
		out.reserveCapacity(text.utf8.count * 3)
		for byte in text.utf8 {
			if isUnreserved(byte) {
				out.append(Character(UnicodeScalar(byte)))
			} else {
				out.append("%")
				out.append(hex(byte >> 4))
				out.append(hex(byte & 0x0f))
			}
		}
		return out
	}

	private static func isUnreserved(_ byte: UInt8) -> Bool {
		(byte >= 0x41 && byte <= 0x5a)
			|| (byte >= 0x61 && byte <= 0x7a)
			|| (byte >= 0x30 && byte <= 0x39)
			|| byte == 0x2d || byte == 0x2e || byte == 0x5f || byte == 0x7e
	}

	private static func hex(_ nibble: UInt8) -> Character {
		Character(UnicodeScalar(nibble < 10 ? 0x30 + nibble : 0x41 + nibble - 10))
	}
}

/// what an anonymous request to a known guarded path gets.
public enum UnauthenticatedPolicy: Sendable {
	/// 303 to a fixed destination.
	case redirect(to: String)
	/// 303 to `to` with a same-origin `?next=` carrying the requested
	/// path+query.
	case redirectPreservingNext(to: String)
	/// the app answers the request itself.
	case custom(@Sendable (HTTPRequest) async throws -> HTTPResponse)
}

/// what an authenticated principal the page's role guard refuses gets.
public enum ForbiddenPolicy: Sendable {
	/// 404, so an unauthorised principal is not told the page exists.
	case notFound
	/// the app answers with its own response (a 403 page, for example).
	case respond(@Sendable (HTTPRequest, AuthContext) async throws -> HTTPResponse)
}

// MARK: - AuthenticatedCatalog

/// the multi-tenant page table: every page requires a principal, and every
/// match binds the render it serves back into the session that asked.
///
/// makes unrepresentable: "a page is served to whoever arrives" — there is no
/// entry point that takes a path without a principal, and the anonymous door
/// answers a redirect rather than a page.
public struct AuthenticatedCatalog: PageCatalog {
	public let pages: [Page]
	/// where an anonymous visitor is sent when the path exists. a plain path,
	/// never a `?next=` — a login page that echoes a request parameter into a
	/// redirect is an open-redirect waiting to happen, and the host does not
	/// need the parameter to serve the flow.
	public let loginPath: String
	/// the table every rendered page is bound into. binding lives here because
	/// "resolve this page for this principal" and "this render is now live" are
	/// one step: a resolved page that was never bound would serve a page whose
	/// controls are all dead.
	public let table: any SessionRouterTable
	/// the answer an anonymous request to a known guarded path gets.
	public let unauthenticated: UnauthenticatedPolicy
	/// the answer an authenticated principal the page's role guard refuses gets.
	public let forbidden: ForbiddenPolicy

	public init(
		pages: [Page],
		loginPath: String = "/login",
		table: any SessionRouterTable,
		unauthenticated: UnauthenticatedPolicy? = nil,
		forbidden: ForbiddenPolicy = .notFound
	) {
		self.pages = pages
		self.loginPath = loginPath
		self.table = table
		self.unauthenticated = unauthenticated ?? .redirect(to: loginPath)
		self.forbidden = forbidden
	}

	// MARK: matching

	/// the most specific page matching `path`.
	///
	/// specificity is the router's own rule — literal segments, then captures,
	/// then wildcards, declaration order breaking ties — so a catalog and a
	/// `Router` never disagree about which of two matching routes wins.
	public func page(for path: String) -> Page? {
		let matches = pages.enumerated().filter { $0.element.pattern.match(path) != nil }
		guard !matches.isEmpty else { return nil }
		return matches.sorted { lhs, rhs in
			if lhs.element.pattern.specificity != rhs.element.pattern.specificity {
				return lhs.element.pattern.specificity > rhs.element.pattern.specificity
			}
			return lhs.offset < rhs.offset
		}.first?.element
	}

	// MARK: PageCatalog

	public func responder(for path: String, principal: AuthContext) async throws -> Responder? {
		guard let page = page(for: path) else { return nil }
		guard page.admits(principal) else {
			switch forbidden {
			case .notFound:
				return nil
			case .respond(let respond):
				return PolicyResponder { request in
					try await respond(request, principal)
				}
			}
		}
		return CatalogPageResponder(page: page, principal: principal, table: table)
	}

	public func responder(for path: String) async throws -> Responder? {
		guard page(for: path) != nil else { return nil }
		let policy = unauthenticated
		return PolicyResponder { request in
			switch policy {
			case .redirect(let to):
				return HTTPResponse(status: .redirect, body: .redirect(to: to))
			case .redirectPreservingNext(let to):
				let target = SameOriginPath.loginRedirect(
					loginPath: to,
					path: request.path,
					query: request.query
				)
				return HTTPResponse(status: .redirect, body: .redirect(to: target))
			case .custom(let respond):
				return try await respond(request)
			}
		}
	}
}

// MARK: - PolicyResponder

/// adapts a policy closure to the ``Responder`` port.
private struct PolicyResponder: Responder {
	let run: @Sendable (HTTPRequest) async throws -> HTTPResponse

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		try await run(request)
	}
}

// MARK: - CatalogPageResponder

/// renders one page for one principal and binds the result.
///
/// the ordering is the security property: the token is settled *here*, the page
/// is rendered against it, and only then is the router bound. a render that
/// throws leaves nothing bound, so a failed render cannot leave a live entry
/// pointing at a half-registered router.
public struct CatalogPageResponder: Responder {
	public let page: Page
	public let principal: AuthContext
	public let table: any SessionRouterTable

	public init(page: Page, principal: AuthContext, table: any SessionRouterTable) {
		self.page = page
		self.principal = principal
		self.table = table
	}

	public func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let token = try Self.renderToken(for: request)
		let rendered = try await page.render(
			PageRequest(
				path: request.path,
				query: request.query,
				principal: principal,
				renderToken: token
			)
		)
		await table.bind(
			rendered.router,
			session: SessionKey(hash: principal.session.tokenHash),
			renderToken: RenderKey(value: rendered.renderToken.value)
		)
		return HTTPResponse(rendered.html)
	}

	/// the render token this pass runs under.
	///
	/// **one token per pass.** a server mints a token per page request and
	/// stamps it on the request; that token names the render session the server
	/// opened, so it is also the token the page must publish and the socket will
	/// echo. minting a second one here would open a second render session on the
	/// same router — a page whose controls register under a token the server
	/// never minted, and a dispatch table that keeps one dead entry per page
	/// load (exactly the leak `RouterTable`'s LRU exists to bound).
	///
	/// a request assembled by hand (a test, an embedded channel) carries no
	/// token, and that is the only case this mints one.
	static func renderToken(for request: HTTPRequest) throws -> RenderToken {
		guard request.renderToken.value.isEmpty else { return request.renderToken }
		// §7.2 rule 4: entropy failure fails the render. a tokenless page would
		// ship every control inert — worse than an error, because it looks fine.
		guard let minted = RenderToken.mint() else {
			throw WebUIFailure.entropyUnavailable
		}
		return minted
	}
}

// MARK: - StaticCatalog

/// a path → responder table that ignores the principal.
///
/// the single-page server path: a deployment with no identities at all (a
/// status page, an asset host, a demo) still wants the framework's routing and
/// still benefits from answering through the same ``PageCatalog`` port, so the
/// host does not grow an `if multiTenant` branch. a public login page and its
/// assets belong here too, with the authenticated pages in an
/// ``AuthenticatedCatalog`` beside it.
public struct StaticCatalog: PageCatalog {
	/// exact-path entries. no patterns: a static catalog exists to say "this
	/// path, always this responder", and a pattern table is what
	/// ``AuthenticatedCatalog`` is for.
	public let pages: [String: any Responder]
	/// the answer for a path with no entry. nil answers 404 through the host.
	public let fallback: (any Responder)?

	public init(pages: [String: any Responder], fallback: (any Responder)? = nil) {
		self.pages = pages
		self.fallback = fallback
	}

	public func responder(for path: String, principal: AuthContext) async throws -> Responder? {
		pages[path] ?? fallback
	}

	public func responder(for path: String) async throws -> Responder? {
		pages[path] ?? fallback
	}
}
