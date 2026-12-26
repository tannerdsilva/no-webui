// MARK: - WebUIServerTests
//
// host-facing C7 semantics: a host authorizer reads identity through the
// `HTTPRequest.header(_:)` / `cookieValue(named:)` doors (no `import NIOHTTP1`
// needed by a consumer), and the same identity is seen on the `/ws` upgrade
// request as on the page request. the accept-time session gate refuses an
// upgrade the authorizer resolves to no session.

import Testing
import Logging
import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOWebSocket
import Synchronization
import WebUI
@testable import WebUIServer
@testable import WebUIHost
@testable import WebUIAuth

/// the error a throwing page route raises so the host's error page is reached.
private enum HostRenderBoom: Error {
	case exploded
}

/// a fixed `BufferRendering` error page, so the lowered string is compared
/// byte for byte against `.markup.html` with no per-render nonce in it.
private struct HostErrorPage: BufferRendering {
	let message: String

	func render(into buffer: inout HTMLBuffer) {
		buffer.append("<p>\(message)</p>")
	}
}

private final class HostAuthorizerLog: Sendable {
	private let requests = Mutex<[HTTPRequest]>([])

	func record(_ request: HTTPRequest) {
		requests.withLock { $0.append(request) }
	}

	var all: [HTTPRequest] { requests.withLock { $0 } }
}

/// the shape an authenticated host uses: read the session cookie through the
/// request door and hash it into a ``SessionKey``.
private struct CookieDoorAuthorizer: RequestAuthorizer {
	let log: HostAuthorizerLog
	let cookieName: String = "auth"

	func authorize(_ request: HTTPRequest) async -> SessionKey? {
		log.record(request)
		guard let value = request.cookieValue(named: cookieName), !value.isEmpty else {
			return nil
		}
		return SessionKey(hash: Array(value.utf8))
	}
}

private final class CompletionBox<T: Sendable>: Sendable {
	private let state = Mutex<T?>(nil)

	func set(_ value: T) { state.withLock { $0 = value } }
	var value: T? { state.withLock { $0 } }
}

private enum UpgradeDecision: Sendable {
	case accepted(HTTPHeaders)
	case declined
	case failed(String)
}

private enum PipelineOutcome: Sendable {
	case websocket(HTTPRequest?)
	case http
	case failed(String)
}

private func waitFor<T: Sendable>(
	_ box: CompletionBox<T>,
	on loop: NIOAsyncTestingEventLoop
) async -> T? {
	let deadline = ContinuousClock.now + .seconds(5)
	while box.value == nil, ContinuousClock.now < deadline {
		await loop.run()
		try? await Task.sleep(for: .milliseconds(2))
	}
	await loop.run()
	return box.value
}

private func hostUpgradeHead(
	_ uri: String,
	cookie: String? = nil
) -> HTTPRequestHead {
	var headers = HTTPHeaders()
	headers.add(name: "Sec-WebSocket-Key", value: "dGhlIHNhbXBsZSBub25jZQ==")
	headers.add(name: "Sec-WebSocket-Version", value: "13")
	if let cookie {
		headers.add(name: "Cookie", value: cookie)
	}
	return HTTPRequestHead(version: .http1_1, method: .GET, uri: uri, headers: headers)
}

private func hostShouldUpgrade(
	_ upgrader: NIOTypedWebSocketServerUpgrader<ServerUpgradeResult>,
	head: HTTPRequestHead
) async -> UpgradeDecision {
	let loop = NIOAsyncTestingEventLoop()
	let channel = NIOAsyncTestingChannel(loop: loop)
	let outcome = CompletionBox<UpgradeDecision>()
	let future: EventLoopFuture<HTTPHeaders>
	do {
		future = try await loop.executeInContext {
			upgrader.buildUpgradeResponse(
				channel: channel,
				upgradeRequest: head,
				initialResponseHeaders: HTTPHeaders()
			)
		}
	} catch {
		return .failed("\(error)")
	}
	future.whenComplete { result in
		switch result {
		case .success(let headers):
			outcome.set(.accepted(headers))
		case .failure(let error):
			if let wsError = error as? NIOWebSocketUpgradeError,
				wsError == .unsupportedWebSocketTarget
			{
				outcome.set(.declined)
			} else {
				outcome.set(.failed("\(error)"))
			}
		}
	}
	guard let decision = await waitFor(outcome, on: loop) else {
		return .failed("timed out waiting for buildUpgradeResponse")
	}
	return decision
}

/// the request the upgrader's pipeline handler carries: the boxed upgrade
/// request when one was accepted, else the head built on the spot.
private func hostUpgradedRequest(
	_ upgrader: NIOTypedWebSocketServerUpgrader<ServerUpgradeResult>,
	head: HTTPRequestHead
) async -> HTTPRequest? {
	let loop = NIOAsyncTestingEventLoop()
	let channel = NIOAsyncTestingChannel(loop: loop)
	let outcome = CompletionBox<PipelineOutcome>()
	let future: EventLoopFuture<ServerUpgradeResult>
	do {
		future = try await loop.executeInContext {
			upgrader.upgrade(channel: channel, upgradeRequest: head)
		}
	} catch {
		Issue.record("upgrade() threw: \(error)")
		return nil
	}
	future.whenComplete { result in
		switch result {
		case .success(let upgradeResult):
			switch upgradeResult {
			case .websocket(_, let request):
				outcome.set(.websocket(request))
			case .http:
				outcome.set(.http)
			}
		case .failure(let error):
			outcome.set(.failed("\(error)"))
		}
	}
	guard let settled = await waitFor(outcome, on: loop) else {
		Issue.record("timed out waiting for upgrade()")
		return nil
	}
	switch settled {
	case .websocket(let request):
		return request
	case .http:
		Issue.record("expected a websocket upgrade result")
		return nil
	case .failed(let message):
		Issue.record("upgrade() failed: \(message)")
		return nil
	}
}

@Suite("host contract — request doors and upgrade identity")
struct HostTests {

	@Test("a host reads identity off a hand-built request through header and cookieValue")
	func authorizerReadsCookieDoor() async {
		var headers = HTTPHeaders()
		headers.add(name: "Cookie", value: "auth=token-1; theme=dark")
		let request = HTTPRequest(method: .get, path: "/dashboard", headers: headers)
		#expect(request.cookies.isEmpty)

		let log = HostAuthorizerLog()
		let authorizer = CookieDoorAuthorizer(log: log)

		let resolved = await authorizer.authorize(request)
		#expect(resolved == SessionKey(hash: Array("token-1".utf8)))
		#expect(request.cookieValue(named: "auth") == "token-1")
		#expect(request.header("cookie") == "auth=token-1; theme=dark")
		#expect(request.header("COOKIE") == "auth=token-1; theme=dark")
	}

	@Test("the cookie door prefers the populated map over the raw header")
	func cookieDoorPrefersMap() async {
		var headers = HTTPHeaders()
		headers.add(name: "Cookie", value: "auth=stale")
		let request = HTTPRequest(
			method: .get,
			path: "/",
			headers: headers,
			cookies: ["auth": "fresh"]
		)
		#expect(request.cookieValue(named: "auth") == "fresh")
	}

	@Test("a host authorizer sees the socket cookie on the /ws upgrade request")
	func upgradeRequestCarriesHostSession() async throws {
		let log = HostAuthorizerLog()
		let config = WebUIServerConfig(authorizer: CookieDoorAuthorizer(log: log))
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let decision = await hostShouldUpgrade(
			upgrader,
			head: hostUpgradeHead("/ws", cookie: "auth=token-1")
		)
		if case .accepted = decision {} else { Issue.record("expected an accepted upgrade") }

		let seen = try #require(log.all.first)
		#expect(seen.cookies["auth"] == "token-1")
		#expect(seen.cookieValue(named: "auth") == "token-1")
		#expect(seen.header("cookie") == "auth=token-1")
		// the boxed request the pipeline hands the socket carries the principal.
		let boxed = try #require(
			await hostUpgradedRequest(upgrader, head: hostUpgradeHead("/ws?probe=1"))
		)
		#expect(boxed.principal == SessionKey(hash: Array("token-1".utf8)))
		#expect(boxed.cookies["auth"] == "token-1")
	}

	@Test("the accept-time gate refuses a host upgrade with no session and admits one with a cookie")
	func acceptTimeGateRefusesAnonymousHostUpgrade() async throws {
		let log = HostAuthorizerLog()
		let config = WebUIServerConfig(
			requireSessionAtUpgrade: true,
			authorizer: CookieDoorAuthorizer(log: log)
		)

		let anonymousBox = Mutex<HTTPRequest?>(nil)
		let anonymousUpgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: anonymousBox,
			onRefusedFrame: {}
		)
		let anonymousDecision = await hostShouldUpgrade(
			anonymousUpgrader,
			head: hostUpgradeHead("/ws")
		)
		if case .declined = anonymousDecision {} else {
			Issue.record("expected a declined anonymous upgrade")
		}
		// nothing was boxed for the declined upgrade: the pipeline fallback wins.
		let fallback = try #require(
			await hostUpgradedRequest(anonymousUpgrader, head: hostUpgradeHead("/ws?probe=1"))
		)
		#expect(fallback.principal == nil)
		#expect(fallback.cookies.isEmpty)
		#expect(fallback.query["probe"] == "1")

		let sessionBox = Mutex<HTTPRequest?>(nil)
		let sessionUpgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: sessionBox,
			onRefusedFrame: {}
		)
		let sessionDecision = await hostShouldUpgrade(
			sessionUpgrader,
			head: hostUpgradeHead("/ws", cookie: "auth=token-1")
		)
		if case .accepted = sessionDecision {} else {
			Issue.record("expected the cookie upgrade to be accepted")
		}
		let boxed = try #require(
			await hostUpgradedRequest(sessionUpgrader, head: hostUpgradeHead("/ws?probe=1"))
		)
		#expect(boxed.principal == SessionKey(hash: Array("token-1".utf8)))
		#expect(boxed.cookies["auth"] == "token-1")
	}

	// MARK: - renderFailure: the BufferRendering error-page helper

	@Test("WebUIServerConfig.renderFailure lowers a BufferRendering through .markup.html")
	func renderFailureLowersBufferRendering() {
		let lowered = WebUIServerConfig.renderFailure { error in
			HostErrorPage(message: "the page broke: \(error)")
		}
		let expected = HostErrorPage(message: "the page broke: \(HostRenderBoom.exploded)").markup.html
		#expect(lowered(HostRenderBoom.exploded) == expected)
		#expect(lowered(HostRenderBoom.exploded) == "<p>the page broke: exploded</p>")
	}

	#if !os(Linux)
	@Test("a server configured with renderFailure answers 500 carrying the rendered page")
	func serverRenderFailureAnswersWithRenderedPage() async throws {
		let router = Router {
			Route.get("/") { _ in HTTPResponse(body: .html(.trusted("ok"))) }
			Route.page("/boom") { (_: HTTPRequest) -> Text in
				throw HostRenderBoom.exploded
			}
		}
		let port = try await hostFreePort()
		var config = WebUIServerConfig(
			onRenderFailure: WebUIServerConfig.renderFailure { error in
				HostErrorPage(message: "the page broke: \(error)")
			}
		)
		config.host = "127.0.0.1"
		config.port = port
		let server = WebUIServer(
			router: router,
			eventRouter: EventRouter(),
			config: config,
			logger: Logger(label: "test.host.render-failure") { _ in SwiftLogNoOpLogHandler() }
		)
		let task = Task { try await server.start() }
		do {
			try await hostWaitForListening(port: port)
			let ok = try await hostGet("/", port: port, cookie: nil)
			#expect(ok.status == 200)

			let failed = try await hostGet("/boom", port: port, cookie: nil)
			#expect(failed.status == 500, "got \(failed.status)")
			#expect(failed.body == "<p>the page broke: exploded</p>", "got \(failed.body)")

			await server.stop()
			task.cancel()
			_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
			try await hostAssertClosed(port: port)
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}
	}
	#endif
}
