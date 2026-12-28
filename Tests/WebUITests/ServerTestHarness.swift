import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(FoundationNetworking)
// swift-corelibs-foundation keeps URLSession/URLRequest/HTTPURLResponse in a
// separate module; without this the test target does not compile on linux.
import FoundationNetworking
#endif
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
@testable import WebUIServer
import WebUIWire

// MARK: - shared wiring fixtures

// the server-booting harness, hoisted out of `WebUIServerSeamsTests` so every suite that
// asserts the wire drives the same helpers (the protocol suite's shipped-asset test is the
// second caller). file-scope internal: visible across the test target by construction.

/// a fixed payload/gzip pair (`.probe{color:teal}`, 38 compressed bytes) shared by the
/// host-asset negotiation tests. the server never compresses, so every variant asserted
/// against it is bytes a build produced — embedded rather than compressed at test time.
/// the vector is `gzip -n -9` output (no timestamp, no name, level 9), i.e. exactly what
/// `WebUIBuild.gzip` produces for the same payload.
let probePlain = ".probe{color:teal}"
// `printf '.probe{color:teal}' | gzip -n -9 -c`
let probeGzip: [UInt8] = [
	0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x03,
	0xd3, 0x2b, 0x28, 0xca, 0x4f, 0x4a, 0xad, 0x4e, 0xce, 0xcf,
	0xc9, 0x2f, 0xb2, 0x2a, 0x49, 0x4d, 0xcc, 0xa9, 0x05, 0x00,
	0x19, 0xff, 0x10, 0x08, 0x12, 0x00, 0x00, 0x00,
]

// MARK: - harness

/// a raw HTTP GET through `curl`, returning `(headers, body)`.
///
/// `URLSession` decompresses a `Content-Encoding: gzip` response transparently and hides
/// the header, so it cannot observe the wire bytes this test is about. curl is the
/// instrument that does not lie about what arrived.
func rawGET(_ url: String, acceptEncoding: String) async throws -> (String, Data) {
	guard FileManager.default.isExecutableFile(atPath: "/usr/bin/curl") else {
		Issue.record("curl is not available — the wire bytes cannot be observed")
		throw SeamTestError.notReady
	}
	let headerFile = FileManager.default.temporaryDirectory
		.appendingPathComponent("seam-headers-\(UUID().uuidString)")
	defer { try? FileManager.default.removeItem(at: headerFile) }

	let result = try await runProcess(
		executable: URL(fileURLWithPath: "/usr/bin/curl"),
		arguments: [
			"-s", "-D", headerFile.path, "-o", "-",
			"-H", "Accept-Encoding: \(acceptEncoding)", url,
		]
	)
	let headers = (try? String(contentsOf: headerFile, encoding: .utf8)) ?? ""
	return (headers, result.out)
}

/// adapt the harness's request-aware render closure to a route responder.
///
/// the retired server inits performed exactly this adaption internally; the
/// harness builds the same single-route table so its tests keep driving a
/// render closure rather than a typed `Responder`.
private struct HarnessPageResponder: Responder {
	let render: WebUIServer.RequestRender

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let pageRequest = WebUIServerRequest(
			path: request.path,
			query: request.query,
			renderToken: request.renderToken
		)
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(try await render(pageRequest))))
	}
}

/// the page route table: `config.pagePath` plus the `/index.html` alias, which
/// resolved the page before the router existed.
func pageRouter(config: WebUIServerConfig, render: @escaping WebUIServer.RequestRender) -> Router {
	Router {
		Route(method: .get, pattern: PathPattern(config.pagePath), responder: HarnessPageResponder(render: render))
		if config.pagePath != "/index.html" {
			Route(method: .get, pattern: PathPattern("/index.html"), responder: HarnessPageResponder(render: render))
		}
	}
}

/// start a server on a free port, run `body`, then stop it.
///
/// `portBase` exists because swift-testing runs suites concurrently: two suites that both
/// boot servers must probe disjoint port bands or they can pick the same "free" port in the
/// window before either binds.
func withServer(
	requestRender: @escaping WebUIServer.RequestRender,
	router: EventRouter,
	assets: [WebUIAsset],
	themeSheet: ThemeSheet? = nil,
	requireRenderToken: Bool = false,
	handlerFailurePolicy: HandlerFailurePolicy = .notifyClient,
	portBase: Int = 21000,
	_ body: (Int) async throws -> Void
) async throws {
	let port = try await freePort(base: portBase)
	let config = WebUIServerConfig(
		host: "127.0.0.1", port: port, themeSheet: themeSheet, assets: assets,
		requireRenderToken: requireRenderToken,
		handlerFailurePolicy: handlerFailurePolicy
	)
	let server = WebUIServer(
		router: pageRouter(config: config, render: requestRender),
		eventRouter: router,
		config: config
	)
	let task = Task { try await server.start() }
	_ = try await waitForServe(port: port)
	do {
		try await body(port)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
	// prove the listener is gone from the outside. awaiting the start task
	// instead would block the suite whenever the accept loop outlives the
	// close, so the socket is the observable — not the task handle.
	try await assertClosed(port: port)
}

/// start a server on a free port and hand `body` the live ``WebUIServer``
/// instance beside the port, then stop it.
///
/// the same boot `withServer` performs, with the instance exposed: some calls
/// a page's socket cannot make name a `RenderSessionID` instead — a producer
/// refresh (`WebUIServer.refresh(session:)`) is one — and the token a render
/// mints is only knowable from the server's own render. `withServer` keeps its
/// signature and behaviour; this is the second door onto the same harness.
///
/// `maxSessions` is forwarded to the config so a test can drive the eviction
/// case with a table of one.
func withServerHandle(
	requestRender: @escaping WebUIServer.RequestRender,
	router: EventRouter,
	assets: [WebUIAsset],
	themeSheet: ThemeSheet? = nil,
	requireRenderToken: Bool = false,
	handlerFailurePolicy: HandlerFailurePolicy = .notifyClient,
	maxSessions: Int = 1_024,
	portBase: Int = 21000,
	_ body: (WebUIServer, Int) async throws -> Void
) async throws {
	let port = try await freePort(base: portBase)
	let config = WebUIServerConfig(
		host: "127.0.0.1", port: port,
		maxSessions: maxSessions,
		themeSheet: themeSheet, assets: assets,
		requireRenderToken: requireRenderToken,
		handlerFailurePolicy: handlerFailurePolicy
	)
	let server = WebUIServer(
		router: pageRouter(config: config, render: requestRender),
		eventRouter: router,
		config: config
	)
	let task = Task { try await server.start() }
	_ = try await waitForServe(port: port)
	do {
		try await body(server, port)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
	try await assertClosed(port: port)
}

/// start a router-driven server (plan w3.2's `init(router:config:logger:)`)
/// on a free port, run `body`, then stop it. same shape as `withServer`, so
/// the wire-asserting suites drive both with the same helpers.
func withRouterServer(
	_ router: Router,
	portBase: Int = 30000,
	config: WebUIServerConfig? = nil,
	_ body: (Int) async throws -> Void
) async throws {
	let port = try await freePort(base: portBase)
	var serverConfig = config ?? WebUIServerConfig()
	serverConfig.host = "127.0.0.1"
	serverConfig.port = port
	let server = WebUIServer(router: router, config: serverConfig)
	let task = Task { try await server.start() }
	_ = try await waitForServe(port: port)
	do {
		try await body(port)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
	try await assertClosed(port: port)
}

/// start a server whose page comes from a typed route table but whose events
/// route through an `EventRouter` the *host* owns
/// (`init(router:eventRouter:config:logger:)`), run `body`, then stop it.
///
/// this is the seam a host with hand-wired `register(_:for:)` handlers needs.
/// those registrations land in the router's default session, and the typed
/// `init(router:config:logger:)` mints a router of its own — so without this
/// init the host's router is one nothing consults, and every interaction goes
/// silently dead. same shape as `withRouterServer`, so the wire-asserting
/// suites drive all three boots with the same helpers.
func withHostRouterServer(
	_ router: Router,
	eventRouter: EventRouter,
	portBase: Int = 31000,
	config: WebUIServerConfig? = nil,
	_ body: (Int) async throws -> Void
) async throws {
	let port = try await freePort(base: portBase)
	var serverConfig = config ?? WebUIServerConfig()
	serverConfig.host = "127.0.0.1"
	serverConfig.port = port
	let server = WebUIServer(router: router, eventRouter: eventRouter, config: serverConfig)
	let task = Task { try await server.start() }
	_ = try await waitForServe(port: port)
	do {
		try await body(port)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
	try await assertClosed(port: port)
}

// MARK: - port allocator

/// the next port this test process will hand out.
///
/// one process-wide monotonic counter, not a per-suite base: swift-testing runs
/// suites concurrently in one process, and a probe alone cannot keep them apart —
/// both ask "is anything listening?", both are told no in the window before
/// either binds, and both servers then ask for the same port. the counter is the
/// reservation the probe cannot make: taking the next candidate and advancing the
/// counter are one critical section, so a port handed out once is never handed
/// out again and no caller can re-introduce a duplicated band by passing a base.
///
/// the band 46 000 ..< 49 000 is disjoint from every base the suite historically
/// passed, from the host suite's 52 000 ..< 64 000 allocator, and from the
/// system ephemeral range's low edge.
private let webUITestPortCounter = Mutex<Int>(46_000)

/// the first port the allocator will not hand out.
private let webUITestPortCeiling = 49_000

/// the next candidate port, or nil when the allocator has run to its ceiling.
/// the lock is taken for the read-and-increment and released before any probe
/// runs: a `Mutex` is never held across an `await`.
private func claimNextTestPort() -> Int? {
	webUITestPortCounter.withLock { next in
		guard next < webUITestPortCeiling else { return nil }
		defer { next += 1 }
		return next
	}
}

/// true when a socket can bind `127.0.0.1:port` right now.
///
/// the GET probe only notices a listener that speaks http; a foreign process
/// holding the port with anything else answers nothing and would read as free.
/// a candidate bind settles it. the descriptor is closed on every path — a
/// leaked socket would itself be the next run's occupied port.
private func testPortIsBindable(_ port: Int) -> Bool {
	#if os(Linux)
	// glibc imports `SOCK_STREAM` as the `__socket_type` enum (rawValue UInt32)
	let descriptor = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
	#else
	let descriptor = socket(AF_INET, SOCK_STREAM, 0)
	#endif
	guard descriptor >= 0 else { return false }
	defer { _ = close(descriptor) }

	var reuse: Int32 = 1
	guard setsockopt(
		descriptor,
		SOL_SOCKET,
		SO_REUSEADDR,
		&reuse,
		socklen_t(MemoryLayout<Int32>.size)
	) == 0 else { return false }

	var address = sockaddr_in()
	#if canImport(Darwin)
	address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
	#endif
	address.sin_family = sa_family_t(AF_INET)
	address.sin_port = in_port_t(UInt16(port).bigEndian)
	address.sin_addr.s_addr = inet_addr("127.0.0.1")
	return withUnsafePointer(to: &address) { pointer in
		pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
			bind(descriptor, raw, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
		}
	}
}

/// a port this process has not handed out yet and nothing is listening on.
///
/// candidates come from the monotonic allocator above, so every caller gets a
/// fresh number with no `base:` to collide on. the bind and GET probes stay as
/// skip-if-foreign-bound advances: they notice a foreign listener the counter
/// cannot know about, and they never hand out the same number twice.
func freePort() async throws -> Int {
	var lastCandidate = 46_000
	while let port = claimNextTestPort() {
		lastCandidate = port
		guard testPortIsBindable(port) else { continue }
		if (try? await get("http://127.0.0.1:\(port)/")) == nil {
			return port
		}
	}
	Issue.record("no free test port found above \(lastCandidate)")
	throw SeamTestError.notReady
}

/// legacy spelling kept for call sites this slice may not edit. `base` is
/// ignored: the port still comes from the monotonic allocator above, so a
/// duplicated base cannot hand out the same port twice. new call sites use
/// `freePort()`.
func freePort(base: Int) async throws -> Int {
	_ = base
	return try await freePort()
}

func waitForServe(port: Int) async throws -> (String, Int) {
	for _ in 0..<80 {
		if let result = try? await get("http://127.0.0.1:\(port)/"), result.1 == 200 {
			return result
		}
		try await Task.sleep(for: .milliseconds(50))
	}
	throw SeamTestError.notReady
}

/// shutdown proof: the listener must refuse connections.
func assertClosed(port: Int) async throws {
	for _ in 0..<40 {
		if (try? await get("http://127.0.0.1:\(port)/")) == nil { return }
		try await Task.sleep(for: .milliseconds(50))
	}
	Issue.record("server still answering on :\(port) after shutdown")
	throw SeamTestError.stillServing
}

func get(_ url: String) async throws -> (String, Int) {
	let (data, status) = try await getData(url)
	return (String(decoding: data, as: UTF8.self), status)
}

// MARK: - shared transport

/// one cookie-free ephemeral configuration for every session this harness uses.
///
/// the timeouts are generous on purpose: a localhost answer under parallel test
/// load has been observed to stall past five seconds, and a five-second request
/// timeout turned that stall into a spurious `NSURLErrorDomain -1001` failure.
private func webUITestSessionConfiguration() -> URLSessionConfiguration {
	let configuration = URLSessionConfiguration.ephemeral
	configuration.httpShouldSetCookies = false
	configuration.httpCookieStorage = nil
	configuration.timeoutIntervalForRequest = 15
	configuration.timeoutIntervalForResource = 30
	return configuration
}

/// the one HTTP session every `getData`/`post` shares. building a fresh
/// `URLSession` per call put session churn on the same localhost path the suite
/// measures; one shared session keeps connection handling in one place.
let webUITestSession = URLSession(configuration: webUITestSessionConfiguration())

/// the one session every websocket task shares. `socket.cancel()` ends the task,
/// not the session, so no per-socket session is created or invalidated.
let webUITestWebSocketSession = URLSession(configuration: webUITestSessionConfiguration())

func getData(_ url: String) async throws -> (Data, Int) {
	guard let urlValue = URL(string: url) else {
		Issue.record("bad url in getData: \(url)")
		return (Data(), 0)
	}
	var request = URLRequest(url: urlValue)
	request.timeoutInterval = 15
	let (data, response) = try await webUITestSession.data(for: request)
	return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

func post(_ url: String) async throws -> (Data, Int) {
	var request = URLRequest(url: URL(string: url)!)
	request.httpMethod = "POST"
	request.timeoutInterval = 15
	let (data, response) = try await webUITestSession.data(for: request)
	return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

#if !os(Linux)
/// open a websocket task on the shared websocket session. callers cancel it
/// with `socket.cancel(...)` when done; the session itself stays alive.
func openTestSocket(port: Int, path: String = "/ws", cookie: String? = nil) -> URLSessionWebSocketTask {
	var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)\(path)")!)
	if let cookie {
		request.setValue(cookie, forHTTPHeaderField: "Cookie")
	}
	let socket = webUITestWebSocketSession.webSocketTask(with: request)
	socket.resume()
	return socket
}

/// receive one text frame, or throw `SeamTestError.timedOut` after `timeout`.
///
/// `URLSessionWebSocketTask.receive()` does not time out on a connected socket and
/// is not cancellation-aware — an unbounded await on a socket that never answers
/// hangs the whole bundle until the run's wall clock kills it. the completion
/// handler + one-shot gate resumes the continuation exactly once from whichever
/// finishes first, and the losing side is never awaited. the deadline rides a
/// libdispatch timer, not a cooperative task, so a busy cooperative pool cannot
/// delay the bound.
func receiveText(_ socket: URLSessionWebSocketTask, timeout: Duration = .seconds(10)) async throws -> String {
	try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, any Error>) in
		let pending = Mutex(true)
		socket.receive { result in
			let claim = pending.withLock { held -> Bool in
				defer { held = false }
				return held
			}
			guard claim else { return }
			switch result {
			case .success(let message):
				switch message {
				case .data(let data): continuation.resume(returning: String(decoding: data, as: UTF8.self))
				case .string(let string): continuation.resume(returning: string)
				@unknown default: continuation.resume(returning: "")
				}
			case .failure(let error):
				continuation.resume(throwing: error)
			}
		}
		let components = timeout.components
		let seconds = Double(components.seconds)
			+ Double(components.attoseconds) / 1_000_000_000_000_000_000
		harnessDeadlineQueue.asyncAfter(deadline: .now() + seconds) {
			let claim = pending.withLock { held -> Bool in
				defer { held = false }
				return held
			}
			guard claim else { return }
			continuation.resume(throwing: SeamTestError.timedOut)
		}
	}
}
#endif

// MARK: - async process helper

/// dedicated queues for the harness's blocking and deadline work. parking
/// threads in `Process.waitUntilExit()` on the libdispatch global pool can
/// starve that pool's timers under a full parallel test run, so blocking
/// children run on their own concurrent queue and the bounded-read deadline
/// fires on a private serial queue.
private let harnessProcessQueue = DispatchQueue(label: "webui.test.process", attributes: .concurrent)
private let harnessDeadlineQueue = DispatchQueue(label: "webui.test.deadline")

/// a mutable byte buffer shared between the pipe readers and the awaiting task.
private final class ProcessOutputBuffer: Sendable {
	private let storage = Mutex(Data())
	func store(_ data: Data) { storage.withLock { $0 = data } }
	func value() -> Data { storage.withLock { $0 } }
}

/// run a child process off the cooperative executor, draining stdout and stderr
/// concurrently so a full pipe buffer can never deadlock the wait.
///
/// every blocking call (`readDataToEndOfFile`, `waitUntilExit`) runs on the
/// harness process queue — never on a cooperative thread. a task that blocks a
/// cooperative thread starves every other task that could run on it, and enough
/// of them deadlock the whole test process.
func runProcess(
	executable: URL,
	arguments: [String],
	environment: [String: String]? = nil
) async throws -> (code: Int32, out: Data, err: Data) {
	try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(code: Int32, out: Data, err: Data), any Error>) in
		harnessProcessQueue.async {
			let process = Process()
			process.executableURL = executable
			process.arguments = arguments
			if let environment {
				process.environment = environment
			}
			let outPipe = Pipe()
			let errPipe = Pipe()
			process.standardOutput = outPipe
			process.standardError = errPipe
			do {
				try process.run()
			} catch {
				continuation.resume(throwing: error)
				return
			}
			// drain both pipes concurrently: a child writing more than the pipe
			// buffer blocks until a reader drains it, so waiting for exit first
			// would deadlock.
			let outBuffer = ProcessOutputBuffer()
			let errBuffer = ProcessOutputBuffer()
			let drain = DispatchGroup()
			drain.enter()
			harnessProcessQueue.async {
				outBuffer.store(outPipe.fileHandleForReading.readDataToEndOfFile())
				drain.leave()
			}
			drain.enter()
			harnessProcessQueue.async {
				errBuffer.store(errPipe.fileHandleForReading.readDataToEndOfFile())
				drain.leave()
			}
			process.waitUntilExit()
			let status = process.terminationStatus
			drain.wait()
			continuation.resume(returning: (status, outBuffer.value(), errBuffer.value()))
		}
	}
}

/// a child process the test keeps open across an async pause: spawned on the
/// libdispatch global pool, then terminated and joined there too.
///
/// `runProcess` is the wait-for-exit form; this is the handle for a test that
/// kills the child itself (a streaming client whose disconnect is the claim).
/// the blocking calls — `run`, `terminate`, `waitUntilExit`, the pipe read —
/// never touch a cooperative thread.
final class BackgroundProcess: Sendable {
	private let process = Process()
	private let pipe = Pipe()

	init(executable: URL, arguments: [String]) {
		process.executableURL = executable
		process.arguments = arguments
		process.standardOutput = pipe
		process.standardError = pipe
	}

	/// spawn the child off the cooperative pool; returns once it has launched.
	func start() async throws {
		let process = self.process
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
			harnessProcessQueue.async {
				do {
					try process.run()
					continuation.resume()
				} catch {
					continuation.resume(throwing: error)
				}
			}
		}
	}

	/// terminate the child, wait for it to exit and return every byte it wrote
	/// to stdout or stderr — all on the libdispatch global pool.
	func terminateAndCollect() async -> Data {
		let process = self.process
		let pipe = self.pipe
		return await withCheckedContinuation { (continuation: CheckedContinuation<Data, Never>) in
			harnessProcessQueue.async {
				process.terminate()
				process.waitUntilExit()
				let collected = pipe.fileHandleForReading.readDataToEndOfFile()
				continuation.resume(returning: collected)
			}
		}
	}
}

enum SeamTestError: Error {
	case notReady
	case stillServing
	/// a bounded wait (a frame or a response) did not answer in time.
	case timedOut
}