import Testing
import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOWebSocket
import Synchronization
import WebUI
@testable import WebUIServer

// MARK: - C7 upgrade identity and accept-time gate
//
// the /ws upgrade request must carry everything an authorizer reads — method,
// path, decoded query, headers and the parsed `cookies` map — and the upgrader
// factory must consult the authorizer exactly once, stamp the resolved
// principal on the boxed request, and fail closed when the accept-time session
// gate is on without a session.

private final class AuthorizerLog: Sendable {
	private let requests = Mutex<[HTTPRequest]>([])
	private let calls = Mutex(Int(0))

	func record(_ request: HTTPRequest) {
		calls.withLock { $0 += 1 }
		requests.withLock { $0.append(request) }
	}

	var all: [HTTPRequest] { requests.withLock { $0 } }
	var count: Int { calls.withLock { $0 } }
}

private struct MockAuthorizer: RequestAuthorizer {
	let log: AuthorizerLog
	let resolved: SessionKey?

	func authorize(_ request: HTTPRequest) async -> SessionKey? {
		log.record(request)
		return resolved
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

private func makeHead(
	_ uri: String,
	method: NIOHTTP1.HTTPMethod = .GET,
	extraHeaders: [(String, String)] = []
) -> HTTPRequestHead {
	var headers = HTTPHeaders()
	headers.add(name: "Sec-WebSocket-Key", value: "dGhlIHNhbXBsZSBub25jZQ==")
	headers.add(name: "Sec-WebSocket-Version", value: "13")
	for (name, value) in extraHeaders {
		headers.add(name: name, value: value)
	}
	return HTTPRequestHead(version: .http1_1, method: method, uri: uri, headers: headers)
}

/// drive the upgrader's public `buildUpgradeResponse` over a thread-safe async
/// testing channel, pumping its loop for the async authorizer path.
private func shouldUpgradeResult(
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

private func acceptedHeaders(_ decision: UpgradeDecision) -> HTTPHeaders? {
	switch decision {
	case .accepted(let headers):
		return headers
	case .declined:
		return nil
	case .failed(let message):
		Issue.record("unexpected upgrade failure: \(message)")
		return nil
	}
}

/// run the upgrader's pipeline handler on a scratch async testing channel and
/// return the request the `.websocket` result carries — the boxed request when
/// `shouldUpgrade` stored one, else the head fallback.
private func upgradedRequest(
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

@Suite("upgrade identity and accept-time gate")
struct UpgradeIdentityTests {

	private static let principal = SessionKey(hash: [0x11, 0x22, 0x33])
	private static let fallbackHead = makeHead("/ws?probe=fallback")

	@Test("the typed upgrade request builder parses query, headers and cookies")
	func upgradeRequestBuilderParsesEverything() throws {
		let request = Runner.buildUpgradeRequest(
			makeHead(
				"/ws?room=7&theme=dark",
				extraHeaders: [("Cookie", "auth=secret; theme=dark")]
			)
		)
		#expect(request.method == .get)
		#expect(request.path == "/ws")
		#expect(request.query["room"] == "7")
		#expect(request.query["theme"] == "dark")
		#expect(request.cookies["auth"] == "secret")
		#expect(request.cookies["theme"] == "dark")
		#expect(request.cookieValue(named: "auth") == "secret")
		#expect(request.header("cookie") == "auth=secret; theme=dark")
		#expect(request.principal == nil)
	}

	@Test("the /ws upgrade handed to the authorizer carries cookies, header and the stamped box")
	func upgradeRequestCarriesCookies() async throws {
		let log = AuthorizerLog()
		let config = WebUIServerConfig(
			authorizer: MockAuthorizer(log: log, resolved: Self.principal)
		)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let accepted = try #require(
			acceptedHeaders(
				await shouldUpgradeResult(
					upgrader,
					head: makeHead("/ws", extraHeaders: [("Cookie", "auth=secret")])
				)
			)
		)
		#expect(accepted.first(name: "Upgrade") == "websocket")
		#expect(log.count == 1, "the authorizer is consulted exactly once per upgrade")

		let seen = try #require(log.all.first)
		#expect(seen.method == .get)
		#expect(seen.path == "/ws")
		#expect(seen.cookies["auth"] == "secret")
		#expect(seen.cookieValue(named: "auth") == "secret")
		#expect(seen.header("cookie") == "auth=secret")
		#expect(seen.header("Cookie") == "auth=secret")

		// the box holds the accepted request with the principal stamped: the
		// pipeline handler prefers the box over its own head argument.
		let boxed = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(boxed.path == "/ws")
		#expect(boxed.query["probe"] == nil)
		#expect(boxed.cookies["auth"] == "secret")
		#expect(boxed.cookieValue(named: "auth") == "secret")
		#expect(boxed.principal == Self.principal)
	}

	@Test("a non-GET or non-/ws head falls through without consulting the authorizer")
	func methodAndPathGateFallsThrough() async throws {
		let log = AuthorizerLog()
		let config = WebUIServerConfig(
			authorizer: MockAuthorizer(log: log, resolved: Self.principal)
		)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let post = await shouldUpgradeResult(
			upgrader, head: makeHead("/ws", method: .POST)
		)
		let otherPath = await shouldUpgradeResult(
			upgrader, head: makeHead("/other")
		)

		if case .declined = post {} else { Issue.record("expected a declined POST /ws") }
		if case .declined = otherPath {} else { Issue.record("expected a declined GET /other") }
		#expect(log.count == 0)
		// nothing was boxed: the pipeline falls back to its own head.
		let fallback = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(fallback.query["probe"] == "fallback")
		#expect(fallback.cookies.isEmpty)
	}

	@Test("the accept-time gate declines when the authorizer resolves no session")
	func gateDeclinesNilPrincipal() async throws {
		let log = AuthorizerLog()
		let config = WebUIServerConfig(
			requireSessionAtUpgrade: true,
			authorizer: MockAuthorizer(log: log, resolved: nil)
		)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let decision = await shouldUpgradeResult(upgrader, head: makeHead("/ws"))

		if case .declined = decision {} else { Issue.record("expected a declined upgrade") }
		#expect(log.count == 1)
		// the declined request was never boxed, so the pipeline fallback wins.
		let fallback = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(fallback.query["probe"] == "fallback")
	}

	@Test("with the gate off a nil principal is accepted with the principal stamped nil")
	func gateOffAcceptsNilPrincipal() async throws {
		let log = AuthorizerLog()
		let config = WebUIServerConfig(
			authorizer: MockAuthorizer(log: log, resolved: nil)
		)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let accepted = try #require(
			acceptedHeaders(
				await shouldUpgradeResult(
					upgrader,
					head: makeHead("/ws", extraHeaders: [("Cookie", "auth=secret")])
				)
			)
		)
		#expect(accepted.first(name: "Upgrade") == "websocket")
		#expect(log.count == 1)
		let boxed = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(boxed.path == "/ws")
		#expect(boxed.query["probe"] == nil)
		#expect(boxed.principal == nil)
		#expect(boxed.cookies["auth"] == "secret")
	}

	@Test("no authorizer with the gate on fails closed")
	func noAuthorizerGateOnFailsClosed() async throws {
		let config = WebUIServerConfig(requireSessionAtUpgrade: true)
		#expect(config.authorizer == nil)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let decision = await shouldUpgradeResult(
			upgrader,
			head: makeHead("/ws", extraHeaders: [("Cookie", "auth=secret")])
		)

		#expect(acceptedHeaders(decision) == nil)
		if case .declined = decision {} else { Issue.record("expected a fail-closed decline") }
		// the typed request is still built and boxed for GET /ws even when refused.
		let boxed = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(boxed.path == "/ws")
		#expect(boxed.query["probe"] == nil)
		#expect(boxed.cookies["auth"] == "secret")
	}

	@Test("no authorizer with the gate off accepts and stores the typed request")
	func noAuthorizerGateOffAccepts() async throws {
		let config = WebUIServerConfig()
		#expect(config.authorizer == nil)
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)

		let accepted = try #require(
			acceptedHeaders(
				await shouldUpgradeResult(
					upgrader,
					head: makeHead("/ws", extraHeaders: [("Cookie", "auth=secret")])
				)
			)
		)
		#expect(accepted.first(name: "Upgrade") == "websocket")
		let boxed = try #require(await upgradedRequest(upgrader, head: Self.fallbackHead))
		#expect(boxed.path == "/ws")
		#expect(boxed.query["probe"] == nil)
		#expect(boxed.cookies["auth"] == "secret")
		#expect(boxed.cookieValue(named: "auth") == "secret")
		#expect(boxed.header("cookie") == "auth=secret")
		#expect(boxed.principal == nil)
	}

	@Test("the pipeline handler wraps the socket with the boxed request and observes refused frames")
	func pipelineHandlerCarriesRequestAndObserver() async throws {
		let log = AuthorizerLog()
		let config = WebUIServerConfig(
			authorizer: MockAuthorizer(log: log, resolved: Self.principal)
		)
		let box = Mutex<HTTPRequest?>(nil)
		let refused = Mutex(Int(0))
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: { refused.withLock { $0 += 1 } }
		)
		let head = makeHead("/ws", extraHeaders: [("Cookie", "auth=secret")])

		let decision = await shouldUpgradeResult(upgrader, head: head)
		if case .accepted = decision {} else { Issue.record("expected an accepted upgrade") }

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
			return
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
		let settled = try #require(await waitFor(outcome, on: loop))
		guard case .websocket(let request) = settled else {
			Issue.record("expected a websocket upgrade result")
			return
		}
		let upgraded = try #require(request)
		#expect(upgraded.principal == Self.principal)
		#expect(upgraded.cookies["auth"] == "secret")

		try await loop.executeInContext {
			channel.pipeline.fireErrorCaught(NIOWebSocketError.invalidFrameLength)
		}
		await loop.run()
		#expect(refused.withLock { $0 } == 1)
	}

	@Test("the pipeline handler builds a non-nil request when nothing was boxed")
	func pipelineHandlerFallbackRequest() async throws {
		let config = WebUIServerConfig()
		let box = Mutex<HTTPRequest?>(nil)
		let upgrader = Runner.makeWebSocketUpgrader(
			config: config,
			upgradeRequest: box,
			onRefusedFrame: {}
		)
		let head = makeHead("/ws?k=v", extraHeaders: [("Cookie", "auth=secret")])

		let upgraded = try #require(await upgradedRequest(upgrader, head: head))
		#expect(upgraded.path == "/ws")
		#expect(upgraded.query["k"] == "v")
		#expect(upgraded.cookies["auth"] == "secret")
	}

	@Test("HTTPRequest.header is case-insensitive and nil for an absent header")
	func headerDoorCaseInsensitivity() {
		var headers = HTTPHeaders()
		headers.add(name: "X-Test-Header", value: "Yes")
		headers.add(name: "Content-Type", value: "text/plain")
		let request = HTTPRequest(method: .get, path: "/", headers: headers)

		#expect(request.header("X-Test-Header") == "Yes")
		#expect(request.header("x-test-header") == "Yes")
		#expect(request.header("X-TEST-HEADER") == "Yes")
		#expect(request.header("Content-Type") == "text/plain")
		#expect(request.header("content-type") == "text/plain")
		#expect(request.header("x-missing") == nil)
	}

	@Test("cookieValue reads the cookies map first, then parses the raw cookie header")
	func cookieValueDoor() {
		var headers = HTTPHeaders()
		headers.add(name: "Cookie", value: "auth=from-header; theme=dark")
		let mapped = HTTPRequest(
			method: .get,
			path: "/",
			headers: headers,
			cookies: ["auth": "from-map"]
		)
		#expect(mapped.cookieValue(named: "auth") == "from-map")
		#expect(mapped.cookieValue(named: "theme") == "dark")
		#expect(mapped.cookieValue(named: "absent") == nil)

		let raw = HTTPRequest(method: .get, path: "/", headers: headers)
		#expect(raw.cookieValue(named: "auth") == "from-header")
		#expect(raw.cookieValue(named: "theme") == "dark")
		#expect(raw.cookieValue(named: "absent") == nil)

		let empty = HTTPRequest(method: .get, path: "/", cookies: ["auth": ""])
		#expect(empty.cookieValue(named: "auth") == nil)

		var emptyHeader = HTTPHeaders()
		emptyHeader.add(name: "Cookie", value: "auth=")
		let emptyWire = HTTPRequest(method: .get, path: "/", headers: emptyHeader)
		#expect(emptyWire.cookieValue(named: "auth") == nil)

		let none = HTTPRequest(method: .get, path: "/")
		#expect(none.cookieValue(named: "auth") == nil)
	}
}
