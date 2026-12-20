import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire
@testable import WebUIServer

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - C7 security and navigation
//
// the three doors this suite pins:
//   * the csp echo — an html response carries the policy its own `<meta>`
//     advertises, a caller-set header wins, and text/asset/redirect responses
//     carry none;
//   * `HEAD` on an asset — the GET head (validators, length, vary) and zero
//     body bytes, including the 304 conditional path;
//   * `navigate` session resolution — an explicit token wins, an unknown token
//     is refused under `requireRenderToken` (never silently re-bound), the
//     bound session is the fallback, and `.default` is reached only when
//     tokens are not required.

// MARK: - fixtures

private struct FixedAuthorizer: RequestAuthorizer {
	let session: SessionKey?

	func authorize(_ request: HTTPRequest) async -> SessionKey? {
		session
	}
}

private final class SocketObserverLog: SocketLifecycleObserver, Sendable {
	private struct State: Sendable {
		var opened: [(session: SessionKey, connection: UInt64)] = []
		var closed: [UInt64] = []
	}

	private let state = Mutex(State())

	func socketOpened(session: SessionKey, connection: UInt64, close: @escaping @Sendable () -> Void) async {
		state.withLock { $0.opened.append((session, connection)) }
	}

	func socketClosed(session: SessionKey, connection: UInt64) async {
		state.withLock { $0.closed.append(connection) }
	}

	var openedCount: Int { state.withLock { $0.opened.count } }
	var openedSessions: [SessionKey] { state.withLock { $0.opened.map(\.session) } }
}

private struct ObservedRender: Sendable, Equatable {
	let session: RenderSessionID
	let intent: RenderIntent
	let path: String
}

private final class RenderLog: Sendable {
	private let entries = Mutex<[ObservedRender]>([])

	func record(_ entry: ObservedRender) {
		entries.withLock { $0.append(entry) }
	}

	var all: [ObservedRender] { entries.withLock { $0 } }

	func clear() {
		entries.withLock { $0.removeAll() }
	}

	/// wait until the log holds at least `count` entries, then answer it.
	func waitForCount(atLeast count: Int, timeout: Duration = .seconds(3)) async -> [ObservedRender] {
		let deadline = ContinuousClock.now + timeout
		while ContinuousClock.now < deadline {
			let entries = all
			if entries.count >= count { return entries }
			try? await Task.sleep(for: .milliseconds(20))
		}
		return all
	}
}

/// the page the navigate routes render: a typed page region, a heading that
/// moves between routes, and a control that answers a fragment.
private func navigatePage(token: String, title: String) -> String {
	let body = "<div id=\"\(WebUIServer.pageRegion.idToken)\">"
		+ "<h1>\(title)</h1>"
		+ "<button id=\"bump\" data-component-id=\"\(ComponentID(seed: "bump").value)\" data-event=\"click\">bump</button>"
		+ "</div>"
	return WebUIDocument(
		title: title,
		body: { Raw(.trusted(body)) },
		clientMode: ClientBoot(config: RuntimeConfig(renderToken: token))
	).markup.html
}

/// register the `bump` control in the render pass the server established.
private func registerBumpForNavigate() {
	guard let context = RenderContext.current else { return }
	context.router.register(outcome: { _ in
		.fragments([FragmentUpdate(id: "hit", html: "<p>hit</p>")])
	}, for: ComponentID(seed: "bump"), in: context.session)
}

private func recordNavigateRender(
	log: RenderLog,
	intent: RenderIntent,
	path: String,
	register: Bool
) {
	if let context = RenderContext.current {
		log.record(ObservedRender(session: context.session, intent: intent, path: path))
	}
	if register { registerBumpForNavigate() }
}

private func navigateRouter(log: RenderLog) -> Router {
	Router {
		Route.render("/") { request in
			recordNavigateRender(log: log, intent: request.intent, path: "/", register: true)
			return HTTPResponse(
				body: .html(UnsafeMarkup.trusted(navigatePage(token: request.renderToken.value, title: "home")))
			)
		}
		Route.render("/other") { request in
			recordNavigateRender(log: log, intent: request.intent, path: "/other", register: true)
			return HTTPResponse(
				body: .html(UnsafeMarkup.trusted(navigatePage(token: request.renderToken.value, title: "other")))
			)
		}
	}
}

private func simpleRouter() -> Router {
	Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
	}
}

private func cspRouter() -> Router {
	Router {
		Route.page("/") { _ in
			WebUIDocument(
				title: "csp echo",
				body: { Raw(.trusted("<p>csp echo page</p>")) }
			)
		}
		Route.get("/text") { _ in HTTPResponse(body: .text("plain text")) }
		Route.get("/go") { _ in HTTPResponse(body: .redirect(to: "/")) }
		Route.get("/caller-csp") { _ in
			HTTPResponse(
				headers: ["content-security-policy": "default-src 'none'"],
				body: .html(UnsafeMarkup.trusted(
					#"<meta http-equiv="Content-Security-Policy" content="default-src 'self'">"#
				))
			)
		}
	}
}

/// the render token a served page published in its `webui-config` meta.
private func renderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

// MARK: - unit cases (no socket)

@Suite("security and nav")
struct SecurityAndNavTests {

	// MARK: csp extraction

	@Test("ContentSecurityPolicyEcho reads both attribute orders and unescapes the five entities")
	func cspExtraction() {
		typealias Echo = Runner.ContentSecurityPolicyEcho
		#expect(Echo.headerName == "Content-Security-Policy")

		let canonical = #"<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'nonce-abc'">"#
		#expect(Echo.headerValue(inHTML: canonical) == "default-src 'self'; script-src 'nonce-abc'")

		let reversed = #"<meta content="default-src 'none'" http-equiv="Content-Security-Policy">"#
		#expect(Echo.headerValue(inHTML: reversed) == "default-src 'none'")

		// a meta with another http-equiv is not the policy.
		#expect(Echo.headerValue(inHTML: #"<meta name="description" content="x">"#) == nil)
		#expect(Echo.headerValue(inHTML: #"<meta http-equiv="Content-Type" content="text/html">"#) == nil)
		#expect(Echo.headerValue(inHTML: "<head></head><body><p>no meta</p></body>") == nil)

		// an empty content is not a policy; the first non-empty meta wins.
		#expect(Echo.headerValue(inHTML: #"<meta http-equiv="Content-Security-Policy" content="">"#) == nil)
		let twoMetas = #"<meta http-equiv="Content-Security-Policy" content=""><meta http-equiv="Content-Security-Policy" content="second">"#
		#expect(Echo.headerValue(inHTML: twoMetas) == "second")

		// the five html entities unescape once each.
		let escaped = #"<meta http-equiv="Content-Security-Policy" content="default-src &quot;self&quot; &amp; script-src &#39;a&#39; &lt;x&gt;">"#
		#expect(Echo.headerValue(inHTML: escaped) == "default-src \"self\" & script-src 'a' <x>")
		let once = #"<meta http-equiv="Content-Security-Policy" content="a &amp;lt; b">"#
		#expect(Echo.headerValue(inHTML: once) == "a &lt; b")

		// a quoted `>` inside the content is not the end of the tag.
		let withGT = #"<meta http-equiv="Content-Security-Policy" content="a > b">"#
		#expect(Echo.headerValue(inHTML: withGT) == "a > b")
	}

	// MARK: navigableSession

	private func makeRunner(config: WebUIServerConfig, router: EventRouter) -> Runner {
		let log = Logger(label: "security-and-nav.unit") { _ in SwiftLogNoOpLogHandler() }
		return Runner(
			router: router,
			pageRouter: Router([]),
			config: config,
			buildStamp: nil,
			logger: log,
			sinks: ConnectionSinks(logger: log)
		)
	}

	@Test("navigableSession: explicit token wins, unknown token is refused, unbound falls back only without token enforcement")
	func navigableSessionUnit() async {
		let router = EventRouter(maxHandlers: 100, maxSessions: 100)
		let known = RenderSessionID("tok-a")
		router.begin(known)

		let strict = makeRunner(config: WebUIServerConfig(requireRenderToken: true), router: router)
		#expect(await strict.navigableSession(token: "tok-a", connection: 1) == known)
		#expect(await strict.navigableSession(token: "tok-unknown", connection: 1) == nil)
		#expect(await strict.navigableSession(token: "", connection: 1) == nil)
		#expect(await strict.navigableSession(token: nil, connection: 99) == nil)

		let lax = makeRunner(config: WebUIServerConfig(requireRenderToken: false), router: router)
		#expect(await lax.navigableSession(token: "tok-a", connection: 1) == known)
		// `boundSession` maps an unknown token to the shared default only
		// when tokens are not enforced.
		#expect(await lax.navigableSession(token: "tok-unknown", connection: 1) == .default)
		#expect(await lax.navigableSession(token: nil, connection: 99) == .default)
	}

	// MARK: the wire frame

	@Test("WSOutgoing.navigate frames the engine's navigate order")
	func navigateFrameBytes() {
		let expected = "{\"replace\":false,\"type\":\"navigate\",\"url\":\"/next\"}"
		#expect(WSOutgoing.navigate(url: "/next", replace: false).jsonText == expected)
		#expect(WSOutgoing.navigate(url: "/next", replace: true).jsonText
			== "{\"replace\":true,\"type\":\"navigate\",\"url\":\"/next\"}")

		let outcome = HandlerOutcome.navigate(to: "/next")
		#expect(outcome.wireMessages.map(\.jsonText) == [expected])
	}
}

// MARK: - live server cases

#if !os(Linux)

private struct RawReply: Sendable {
	let status: Int
	let head: String
	let body: [UInt8]
	private let fields: [String: String]

	init(status: Int, head: String, body: [UInt8], fields: [String: String]) {
		self.status = status
		self.head = head
		self.body = body
		self.fields = fields
	}

	/// the first value for `name`, case-insensitive.
	func header(_ name: String) -> String? { fields[name.lowercased()] }

	var bodyText: String { String(decoding: body, as: UTF8.self) }
}

private func headBodySeparator(in bytes: [UInt8]) -> Int? {
	guard bytes.count >= 4 else { return nil }
	var index = 0
	while index + 3 < bytes.count {
		if bytes[index] == 0x0D, bytes[index + 1] == 0x0A,
			bytes[index + 2] == 0x0D, bytes[index + 3] == 0x0A
		{
			return index
		}
		index += 1
	}
	return nil
}

/// one raw HTTP/1.1 exchange over a loopback socket. `Connection: close` is
/// sent unless the caller brought its own `Connection` header, and a receive
/// timeout ends the read whether the peer closes or keeps the socket open —
/// so the body length is measured, never assumed.
private func rawHTTP(
	port: Int,
	method: String = "GET",
	path: String,
	headers: [(String, String)] = []
) -> RawReply? {
	let fd = socket(AF_INET, SOCK_STREAM, 0)
	guard fd >= 0 else { return nil }
	defer { _ = close(fd) }

	var timeout = timeval(tv_sec: 0, tv_usec: 400_000)
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

	var address = sockaddr_in()
	#if canImport(Darwin)
	address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
	#endif
	address.sin_family = sa_family_t(AF_INET)
	address.sin_port = in_port_t(UInt16(port).bigEndian)
	address.sin_addr.s_addr = inet_addr("127.0.0.1")
	let connected = withUnsafePointer(to: &address) { pointer in
		pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
			connect(fd, raw, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
		}
	}
	guard connected else { return nil }

	var request = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n"
	let hasConnection = headers.contains { $0.0.lowercased() == "connection" }
	if !hasConnection { request += "Connection: close\r\n" }
	for (name, value) in headers { request += "\(name): \(value)\r\n" }
	request += "\r\n"

	let out = Array(request.utf8)
	var written = 0
	while written < out.count {
		let count = out.withUnsafeBytes { raw in
			send(fd, raw.baseAddress!.advanced(by: written), out.count - written, 0)
		}
		guard count > 0 else { return nil }
		written += count
	}

	var received: [UInt8] = []
	var chunk = [UInt8](repeating: 0, count: 8192)
	let chunkCapacity = chunk.count
	// a full-suite run boots dozens of servers in one process; under that load
	// the first response byte can miss one 400 ms recv window. retry the empty
	// window until a 5 s ceiling — once bytes arrive the read is unchanged.
	let firstByteDeadline = ContinuousClock.now + .seconds(5)
	while true {
		let count = chunk.withUnsafeMutableBytes { raw in
			recv(fd, raw.baseAddress, chunkCapacity, 0)
		}
		if count > 0 {
			received.append(contentsOf: chunk[0..<count])
		} else if count < 0, received.isEmpty,
			(errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR),
			ContinuousClock.now < firstByteDeadline {
			continue
		} else {
			break
		}
	}
	guard let separator = headBodySeparator(in: received) else { return nil }
	let headText = String(decoding: received[0..<separator], as: UTF8.self)
	let body = Array(received[(separator + 4)...])

	var status = 0
	var fields: [String: String] = [:]
	let lines = headText.components(separatedBy: "\r\n")
	if let first = lines.first {
		let parts = first.split(separator: " ")
		if parts.count > 1 { status = Int(parts[1]) ?? 0 }
	}
	for line in lines.dropFirst() {
		guard let colon = line.firstIndex(of: ":") else { continue }
		let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
		let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
		if fields[name] == nil { fields[name] = value }
	}
	return RawReply(status: status, head: headText, body: body, fields: fields)
}

private func webSocketHandshakeHeaders(cookie: String = "auth=secret") -> [(String, String)] {
	[
		("Upgrade", "websocket"),
		("Connection", "Upgrade"),
		("Sec-WebSocket-Version", "13"),
		("Sec-WebSocket-Key", "dGhlIHNhbXBsZSBub25jZQ=="),
		("Cookie", cookie),
	]
}

private func withSecNavServer<T: Sendable>(
	_ label: String,
	basePort: Int,
	pageRouter: Router,
	eventRouter: EventRouter = EventRouter(),
	config: WebUIServerConfig = WebUIServerConfig(),
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: basePort)
	var cfg = config
	cfg.host = "127.0.0.1"
	cfg.port = port
	let server = WebUIServer(
		router: pageRouter,
		eventRouter: eventRouter,
		config: cfg,
		logger: Logger(label: label) { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(port)
		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
		return value
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
}

private func waitForOpened(_ observer: SocketObserverLog, count: Int) async -> Int {
	let deadline = ContinuousClock.now + .seconds(5)
	while ContinuousClock.now < deadline {
		let opened = observer.openedCount
		if opened >= count { return opened }
		try? await Task.sleep(for: .milliseconds(20))
	}
	return observer.openedCount
}

private func waitForClosed(_ observer: SocketObserverLog, count: Int) async -> Int {
	let deadline = ContinuousClock.now + .seconds(5)
	while ContinuousClock.now < deadline {
		let closed = observer.closedCount
		if closed >= count { return closed }
		try? await Task.sleep(for: .milliseconds(20))
	}
	return observer.closedCount
}

extension SocketObserverLog {
	var closedCount: Int { state.withLock { $0.closed.count } }
}

// MARK: - csp echo and HEAD

extension SecurityAndNavTests {
	@Test("an html response echoes its csp meta as a header; assets, text, redirects and a caller header keep their own")
	func cspEchoHeaderRules() async throws {
		try await withSecNavServer("security.csp.echo", basePort: 58_000, pageRouter: cspRouter()) { port in
			let page = try #require(rawHTTP(port: port, path: "/"))
			#expect(page.status == 200)
			let meta = try #require(
				Runner.ContentSecurityPolicyEcho.headerValue(inHTML: page.bodyText),
				"the rendered page carried no csp meta"
			)
			#expect(!meta.isEmpty)
			#expect(
				page.header("content-security-policy") == meta,
				"the echoed header must equal the rendered meta; got \(String(describing: page.header("content-security-policy")))"
			)

			let text = try #require(rawHTTP(port: port, path: "/text"))
			#expect(text.status == 200)
			#expect(text.header("content-security-policy") == nil, "a text response carries no csp")

			let redirect = try #require(rawHTTP(port: port, path: "/go"))
			#expect(redirect.status == 303)
			#expect(redirect.header("content-security-policy") == nil, "a redirect carries no csp")

			let asset = try #require(rawHTTP(port: port, path: "/ui/webui-engine.js"))
			#expect(asset.status == 200)
			#expect(asset.header("content-security-policy") == nil, "an asset carries no csp")

			let caller = try #require(rawHTTP(port: port, path: "/caller-csp"))
			#expect(caller.status == 200)
			#expect(
				caller.header("content-security-policy") == "default-src 'none'",
				"a caller-set header wins over the meta; got \(String(describing: caller.header("content-security-policy")))"
			)
			#expect(caller.header("content-security-policy") != "default-src 'self'")
		}
	}

	@Test("HEAD on an asset returns the GET head with zero body bytes")
	func headOnAssetMatchesGetHead() async throws {
		try await withSecNavServer("security.head.engine", basePort: 58_800, pageRouter: simpleRouter()) { port in
			let get = try #require(rawHTTP(port: port, path: "/ui/webui-engine.js"))
			#expect(get.status == 200)
			#expect(!get.body.isEmpty)

			let head = try #require(rawHTTP(port: port, method: "HEAD", path: "/ui/webui-engine.js"))
			#expect(head.status == 200)
			for name in ["content-type", "content-length", "etag", "cache-control", "vary"] {
				#expect(get.header(name) != nil, "GET must carry \(name)")
				#expect(
					head.header(name) == get.header(name),
					"HEAD \(name) must equal GET's; got \(String(describing: head.header(name)))"
				)
			}
			#expect(head.body.isEmpty, "HEAD carries zero body bytes; got \(head.body.count)")
		}
	}

	@Test("HEAD on the sheet with If-None-Match answers 304 with no body")
	func headConditionalSheetIs304() async throws {
		try await withSecNavServer("security.head.sheet", basePort: 58_900, pageRouter: simpleRouter()) { port in
			let path = DesignSystemAssets.stylesheetURL
			let get = try #require(rawHTTP(port: port, path: path))
			#expect(get.status == 200)
			let etag = try #require(get.header("etag"), "the stylesheet response carried no etag")

			let head = try #require(rawHTTP(
				port: port,
				method: "HEAD",
				path: path,
				headers: [("If-None-Match", etag)]
			))
			#expect(head.status == 304, "a matched validator answers 304; got \(head.status)")
			#expect(head.body.isEmpty, "a 304 carries no body; got \(head.body.count)")
		}
	}

	@Test("HEAD on an unknown path still routes to the router's 404/405")
	func headUnknownPathRoutes() async throws {
		try await withSecNavServer("security.head.unknown", basePort: 59_000, pageRouter: simpleRouter()) { port in
			let reply = try #require(rawHTTP(port: port, method: "HEAD", path: "/nope"))
			#expect(reply.status == 404 || reply.status == 405, "got \(reply.status)")
		}
	}

	// MARK: upgrades

	@Test("an accepted upgrade answers 101 and announces one socketOpened")
	func acceptedUpgradeAnnouncesOnce() async throws {
		let observer = SocketObserverLog()
		let principal = SessionKey(hash: [0x44, 0x55, 0x66])
		let config = WebUIServerConfig(
			authorizer: FixedAuthorizer(session: principal),
			socketObserver: observer
		)
		try await withSecNavServer(
			"security.upgrade.accept",
			basePort: 58_600,
			pageRouter: simpleRouter(),
			config: config
		) { port in
			let reply = try #require(rawHTTP(port: port, path: "/ws", headers: webSocketHandshakeHeaders()))
			#expect(reply.status == 101, "an accepted upgrade switches protocols; got \(reply.status)")
			#expect(reply.status != 403)
			let opened = await waitForOpened(observer, count: 1)
			#expect(opened == 1, "one accepted upgrade announces socketOpened exactly once; got \(opened)")
			#expect(observer.openedSessions.first == principal)
		}
	}

	@Test("a refused upgrade under requireSessionAtUpgrade answers 403, never 101, and never announces a socket")
	func refusedUpgradeAnswers403() async throws {
		let observer = SocketObserverLog()
		let config = WebUIServerConfig(
			requireSessionAtUpgrade: true,
			authorizer: FixedAuthorizer(session: nil),
			socketObserver: observer
		)
		try await withSecNavServer(
			"security.upgrade.refuse",
			basePort: 58_700,
			pageRouter: simpleRouter(),
			config: config
		) { port in
			// a tokenless GET /ws with no upgrade header reaches handleHTTP.
			let plain = try #require(rawHTTP(port: port, path: "/ws"))
			#expect(plain.status == 403)
			#expect(plain.header("content-type") == "text/plain; charset=utf-8")
			#expect(plain.header("connection") == "close")
			#expect(plain.bodyText.contains("403"))

			// a real upgrade request declined in shouldUpgrade gets the same 403.
			let reply = try #require(rawHTTP(port: port, path: "/ws", headers: webSocketHandshakeHeaders()))
			#expect(reply.status == 403, "a refused upgrade answers 403; got \(reply.status)")
			#expect(reply.status != 101)
			#expect(reply.header("content-type") == "text/plain; charset=utf-8")
			#expect(reply.header("connection") == "close")
			#expect(reply.bodyText.contains("403"))
			try? await Task.sleep(for: .milliseconds(200))
			#expect(observer.openedCount == 0, "a refused upgrade must not announce socketOpened")
		}
	}

	// MARK: navigate session resolution

	@Test("navigate: an explicit token wins over the session the socket is bound to")
	func navigateExplicitTokenWins() async throws {
		let log = RenderLog()
		try await withSecNavServer(
			"security.nav.explicit",
			basePort: 58_200,
			pageRouter: navigateRouter(log: log)
		) { port in
			let pageA = try #require(rawHTTP(port: port, path: "/"))
			let tokenA = try renderToken(of: pageA.bodyText)
			let pageB = try #require(rawHTTP(port: port, path: "/"))
			let tokenB = try renderToken(of: pageB.bodyText)
			#expect(tokenA != tokenB, "two loads must mint two sessions")

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			// bind to A first.
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(tokenA)\"}")
			#expect(try await socket.receiveText(bounded: .seconds(3)).contains("pong"))

			log.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\",\"token\":\"\(tokenB)\"}")
			_ = try await socket.receiveText(bounded: .seconds(3))
			let entries = await log.waitForCount(atLeast: 1)
			#expect(entries.last?.session == RenderSessionID(tokenB), "the explicit token wins; got \(String(describing: entries.last?.session))")
			#expect(entries.last?.intent == .navigate)
			#expect(entries.last?.path == "/other")
		}
	}

	@Test("navigate: an unknown token under requireRenderToken answers a token error and closes the socket")
	func navigateUnknownTokenRefused() async throws {
		let log = RenderLog()
		try await withSecNavServer(
			"security.nav.unknown",
			basePort: 58_300,
			pageRouter: navigateRouter(log: log)
		) { port in
			let pageA = try #require(rawHTTP(port: port, path: "/"))
			let tokenA = try renderToken(of: pageA.bodyText)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(tokenA)\"}")
			#expect(try await socket.receiveText(bounded: .seconds(3)).contains("pong"))

			log.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\",\"token\":\"not-a-minted-token\"}")
			let errorFrame = try await socket.receiveText(bounded: .seconds(3))
			#expect(wireErrorCode(errorFrame) == "token", "got \(errorFrame.prefix(120))")
			#expect(try await socket.awaitClose(bounded: .seconds(3)), "a refused navigate ends the socket")
			#expect(log.all.isEmpty, "an unknown token must never silently re-render another session")
		}
	}

	@Test("navigate: a tokenless frame answers in the session the socket is bound to")
	func navigateBoundSessionFallback() async throws {
		let log = RenderLog()
		try await withSecNavServer(
			"security.nav.bound",
			basePort: 58_350,
			pageRouter: navigateRouter(log: log)
		) { port in
			let pageA = try #require(rawHTTP(port: port, path: "/"))
			let tokenA = try renderToken(of: pageA.bodyText)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(tokenA)\"}")
			#expect(try await socket.receiveText(bounded: .seconds(3)).contains("pong"))

			log.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\"}")
			_ = try await socket.receiveText(bounded: .seconds(3))
			let entries = await log.waitForCount(atLeast: 1)
			#expect(entries.last?.session == RenderSessionID(tokenA), "the bound session is the fallback; got \(String(describing: entries.last?.session))")
			#expect(entries.last?.intent == .navigate)
		}
	}

	@Test("navigate: a valid token binds, re-renders with RenderIntent.navigate and preserves registrations")
	func navigateBindsRerendersAndPreservesRegistrations() async throws {
		let log = RenderLog()
		try await withSecNavServer(
			"security.nav.bind",
			basePort: 58_100,
			pageRouter: navigateRouter(log: log)
		) { port in
			let page = try #require(rawHTTP(port: port, path: "/"))
			let token = try renderToken(of: page.bodyText)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			// precondition: the render-registered control routes before the navigate.
			try await socket.send(hostEventFrame(component: ComponentID(seed: "bump").value, token: token))
			let before = try await socket.receiveText(bounded: .seconds(3))
			#expect(before.contains("hit"), "precondition: the render control must route; got \(before.prefix(120))")

			log.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\",\"token\":\"\(token)\"}")
			let answer = try await socket.receiveText(bounded: .seconds(3))
			#expect(!answer.isEmpty, "a navigate is always answered")
			let entries = await log.waitForCount(atLeast: 1)
			#expect(entries.last?.intent == .navigate, "got \(String(describing: entries.last?.intent))")
			#expect(entries.last?.session == RenderSessionID(token))
			#expect(entries.last?.path == "/other")

			// the click after the navigate still answers: registrations survive.
			try await socket.send(hostEventFrame(component: ComponentID(seed: "bump").value, token: token))
			let after = try await socket.receiveText(bounded: .seconds(3))
			#expect(after.contains("hit"), "a navigate must not drop the session's registrations; got \(after.prefix(120))")
		}
	}

	@Test("navigate: the shared default session is used only when tokens are not required")
	func navigateDefaultOnlyWhenTokensUnrequired() async throws {
		// without token enforcement an unbound socket's navigate falls to .default.
		let laxLog = RenderLog()
		try await withSecNavServer(
			"security.nav.default.lax",
			basePort: 58_400,
			pageRouter: navigateRouter(log: laxLog),
			config: WebUIServerConfig(requireRenderToken: false)
		) { port in
			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			laxLog.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\"}")
			_ = try await socket.receiveText(bounded: .seconds(3))
			let entries = await laxLog.waitForCount(atLeast: 1)
			#expect(entries.last?.session == .default, "got \(String(describing: entries.last?.session))")
			#expect(entries.last?.intent == .navigate)
		}

		// with tokens required the same unbound navigate is refused.
		let strictLog = RenderLog()
		try await withSecNavServer(
			"security.nav.default.strict",
			basePort: 58_500,
			pageRouter: navigateRouter(log: strictLog)
		) { port in
			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			strictLog.clear()
			try await socket.send("{\"type\":\"navigate\",\"url\":\"/other\"}")
			let frame = try await socket.receiveText(bounded: .seconds(3))
			#expect(wireErrorCode(frame) == "token", "got \(frame.prefix(120))")
			#expect(strictLog.all.isEmpty)
		}
	}
}

#endif
