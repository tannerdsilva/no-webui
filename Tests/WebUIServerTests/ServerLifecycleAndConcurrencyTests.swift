import Foundation
import Logging
import ServiceLifecycle
import Testing
import WebUI
@testable import WebUIServer

// MARK: - fixtures

private let lifecycleLogger = Logger(label: "test.server.lifecycle") { _ in SwiftLogNoOpLogHandler() }

/// one page route that answers a fixed document, so a server booted for the
/// lifecycle suite has something to serve.
private struct LifecycleProbePage: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		HTTPResponse(
			body: .html(UnsafeMarkup.trusted("<!doctype html><html><body><p>lifecycle-probe</p></body></html>"))
		)
	}
}

/// a page that echoes the transport security the server decided for it.
private struct SecureEchoPage: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		HTTPResponse(body: .text(request.isSecure ? "secure" : "plain"))
	}
}

/// one server on `port` answering the probe page.
private func lifecycleServer(port: Int) -> WebUIServer {
	var config = WebUIServerConfig()
	config.host = "127.0.0.1"
	config.port = port
	return WebUIServer(
		router: Router { Route(method: .get, pattern: PathPattern("/"), responder: LifecycleProbePage()) },
		config: config,
		logger: lifecycleLogger
	)
}

/// poll `condition` until it holds or the bound elapses. every wait in this
/// suite is bounded: a parked task that never clears is a failure, not a hang.
private func lifecycleWaitUntil(
	_ what: String,
	bounded seconds: Duration = .seconds(5),
	_ condition: @escaping @Sendable () async -> Bool
) async throws -> Bool {
	let clock = ContinuousClock()
	let deadline = clock.now.advanced(by: seconds)
	while clock.now < deadline {
		if await condition() { return true }
		try? await Task.sleep(for: .milliseconds(10))
	}
	Issue.record("timed out waiting for \(what)")
	return false
}

/// the page source, so the trap-free value door can be pinned by its bytes: a
/// conformer implementing neither door cannot be exercised in-process (it traps
/// the test runner), so the shape is read off the source instead.
private func pageSource() throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(
				contentsOf: url.appendingPathComponent("Sources/WebUIServer/Page.swift"),
				encoding: .utf8
			)
		}
	}
	throw LifecycleProbeError.sourceNotFound
}

private enum LifecycleProbeError: Error {
	case sourceNotFound
}

// MARK: - pages

/// a page that implements ONLY the binding door: rendered outside a state-bound
/// pass it has no live store binding to hand over, and the value door must
/// still answer from the state the call carried instead of trapping.
private struct BindingOnlyPage: StatefulPage {
	struct State: Sendable {
		var name = "ada"
	}

	func initialState() -> State { State() }

	func body(_ state: Binding<State>) -> some View {
		Text("hello \(state.wrappedValue.name)")
	}
}

/// a page that implements ONLY the value door — the shape every pre-binding
/// page keeps, so it must still render through both doors.
private struct ValueOnlyPage: StatefulPage {
	struct State: Sendable {
		var count = 7
	}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		Text("count \(state.count)")
	}
}

@Suite("server lifecycle and concurrency")
struct ServerLifecycleAndConcurrencyTests {

	// MARK: (a) the Service conformance

	@Test("WebUIServer conforms to ServiceLifecycle.Service")
	func serverConformsToService() {
		let server = lifecycleServer(port: 0)
		// the conformance is the compile-time fact: a `WebUIServer` is a
		// `Service`, so a host can hand it to a group without the wrapper.
		let service: any Service = server
		_ = service
	}

	// MARK: (b) the group, the probe, the connected socket

	@Test("a ServiceGroup hosting the server answers a probe and exits under graceful shutdown with a connected websocket")
	func serviceGroupAnswersAndStopsWithConnectedSocket() async throws {
		#if os(Linux)
		// `URLSessionWebSocketTask` does not exist in swift-corelibs-foundation, so
		// the connected-socket leg is apple-only here.
		return
		#else
		let port = try await hostFreePort()
		let server = lifecycleServer(port: port)
		let group = ServiceGroup(
			services: [WebUIServerService(server: server)],
			gracefulShutdownSignals: [],
			cancellationSignals: [],
			logger: lifecycleLogger
		)
		let running = Task { try await group.run() }
		do {
			try await hostWaitForListening(port: port)
			let (page, status, _) = try await hostGet("/", port: port, cookie: nil)
			#expect(status == 200)
			#expect(page.contains("lifecycle-probe"))

			// a page holding /ws open must not hold the group open: the socket is
			// connected and idle when the graceful signal lands.
			let socket = try HostSocket(port: port, cookie: "")
			let connected = try await lifecycleWaitUntil("a connected page") {
				await server.connectedPages == 1
			}
			#expect(connected, "the websocket never reached the server")

			let clock = ContinuousClock()
			let start = clock.now
			await group.triggerGracefulShutdown()
			let stopped = try await hostRun(bounded: .seconds(10), "the service group to exit") {
				_ = try? await running.value
				return true
			}
			let elapsed = clock.now - start
			#expect(stopped, "the group did not exit under graceful shutdown")
			#expect(elapsed < .seconds(8), "shutdown took \(elapsed) with one idle socket connected")
			socket.cancel()
			try await hostAssertClosed(port: port)
		} catch {
			await group.triggerGracefulShutdown()
			running.cancel()
			_ = try? await running.value
			throw error
		}
		#endif
	}

	// MARK: (c) the parked enqueue's timer

	@Test("a closed ring resumes a parked enqueue and cancels its parking timer")
	func closeCancelsParkTimer() async throws {
		let ring = OutboundRing(maxBytes: 8, maxFrames: 1, budget: .seconds(30))
		let first = OutboundFrame(kind: .text, bytes: [1], presence: nil)
		let second = OutboundFrame(kind: .text, bytes: [2], presence: nil)
		#expect(ring.enqueue(first) == .enqueued)

		let parked = Task { await ring.enqueue(second, within: .seconds(30)) }
		#expect(try await lifecycleWaitUntil("the enqueue to park") { ring.parkedWaiters == 1 })
		#expect(ring.armedParkTimers == 1)

		ring.close()
		let outcome = await parked.value
		#expect(outcome == .closed)
		// the 30 s sleep is cancelled, not slept out: the armed count drops at once.
		#expect(
			try await lifecycleWaitUntil("the parking timer to be cancelled") { ring.armedParkTimers == 0 },
			"a resumed waiter left its timer sleeping"
		)
	}

	@Test("progress that frees room resumes a parked enqueue and cancels its parking timer")
	func progressCancelsParkTimer() async throws {
		let ring = OutboundRing(maxBytes: 8, maxFrames: 1, budget: .seconds(30))
		let first = OutboundFrame(kind: .text, bytes: [1], presence: nil)
		let second = OutboundFrame(kind: .text, bytes: [2], presence: nil)
		#expect(ring.enqueue(first) == .enqueued)

		let parked = Task { await ring.enqueue(second, within: .seconds(30)) }
		#expect(try await lifecycleWaitUntil("the enqueue to park") { ring.parkedWaiters == 1 })
		#expect(ring.armedParkTimers == 1)

		let drained = Task { await ring.drain { _ in } }
		let outcome = await parked.value
		#expect(outcome == .enqueued)
		#expect(
			try await lifecycleWaitUntil("the parking timer to be cancelled") { ring.armedParkTimers == 0 },
			"a resumed waiter left its timer sleeping"
		)
		ring.close()
		_ = await drained.value
	}

	// MARK: (d) the binding-only page

	@Test("a binding-only StatefulPage renders from its state value outside a state-bound pass")
	func bindingOnlyPageRendersOutsideSession() {
		let page = BindingOnlyPage()
		// outside StatefulPageSession: no live binding, so the value door answers
		// from the state it was handed instead of trapping.
		let view = page.body(page.initialState())
		var buffer = HTMLBuffer()
		view.viewNode.render(into: &buffer)
		let html = buffer.finish()
		#expect(html.contains("hello ada"), "got \(html)")
	}

	@Test("a value-only StatefulPage still renders through both doors")
	func valueOnlyPageRendersBothDoors() {
		let page = ValueOnlyPage()
		var valueBuffer = HTMLBuffer()
		page.body(page.initialState()).viewNode.render(into: &valueBuffer)
		#expect(valueBuffer.finish().contains("count 7"))

		var bindingBuffer = HTMLBuffer()
		page.body(Binding.constant(page.initialState())).viewNode.render(into: &bindingBuffer)
		#expect(bindingBuffer.finish().contains("count 7"))
	}

	@Test("the value door fails fast without fatalError, behind a task-local re-entrancy guard")
	func valueDoorSourcePin() throws {
		let source = try pageSource()
		#expect(!source.contains("fatalError("), "the value door must not trap through fatalError")
		#expect(source.contains("@TaskLocal"), "the value door lost its re-entrancy sentinel")
		#expect(source.contains("preconditionFailure("), "a conformer implementing neither door must still fail fast")
	}

	// MARK: (e) isSecure is never taken from a header

	@Test("isSecure is not taken from an X-Forwarded-Proto header")
	func forwardedProtoIsNotTrusted() async throws {
		#if os(Linux)
		return
		#else
		let port = try await hostFreePort()
		var config = WebUIServerConfig()
		config.host = "127.0.0.1"
		config.port = port
		let server = WebUIServer(
			router: Router { Route(method: .get, pattern: PathPattern("/"), responder: SecureEchoPage()) },
			config: config,
			logger: lifecycleLogger
		)
		let task = Task { try await server.start() }
		do {
			try await hostWaitForListening(port: port)
			let configuration = URLSessionConfiguration.ephemeral
			configuration.httpShouldSetCookies = false
			let session = URLSession(configuration: configuration)
			defer { session.finishTasksAndInvalidate() }
			var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/")))
			request.timeoutInterval = 15
			request.setValue("https", forHTTPHeaderField: "X-Forwarded-Proto")
			let (data, _) = try await session.data(for: request)
			#expect(String(decoding: data, as: UTF8.self) == "plain")
			await server.stop()
			task.cancel()
			_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}
		#endif
	}

	// MARK: the observation table's teardown

	@Test("scene observation teardown drops its subscriptions and refuses further tokens")
	func sceneObservationTeardown() {
		let observation = SceneObservation<BindingOnlyPage>(capacity: 4)
		let loop = StatefulPageSession(BindingOnlyPage())
		let document: SceneDocument = { body, _ in "<!doctype html><html><body>\(body)</body></html>" }
		observation.register(
			token: "tok-a",
			loop: loop,
			store: loop.store,
			context: RenderContext(router: EventRouter(), session: RenderSessionID("tok-a")),
			runtime: RuntimeConfig(),
			document: document
		)
		#expect(loop.store.observedSessions.count == 1)

		observation.teardown()
		#expect(loop.store.observedSessions.isEmpty, "teardown disconnects every subscription")

		// a torn-down table takes no new token: the scene host it belonged to is gone.
		let other = StatefulPageSession(BindingOnlyPage())
		observation.register(
			token: "tok-b",
			loop: other,
			store: other.store,
			context: RenderContext(router: EventRouter(), session: RenderSessionID("tok-b")),
			runtime: RuntimeConfig(),
			document: document
		)
		#expect(other.store.observedSessions.isEmpty, "a torn-down table must not subscribe a new token")
	}

	// MARK: the bounded oldest-first table

	@Test("BoundedOrderTable evicts oldest-first and honours the reinsert policy")
	func boundedOrderTableSemantics() {
		var fifo = BoundedOrderTable<String, Int>(capacity: 2, reinsert: .keepPlace)
		var evicted = fifo.insert(1, for: "a")
		#expect(evicted == nil)
		evicted = fifo.insert(2, for: "b")
		#expect(evicted == nil)
		// a re-insert keeps its place in the eviction order: "a" is still the oldest.
		evicted = fifo.insert(10, for: "a")
		#expect(evicted == nil)
		#expect(fifo["a"] == 10)
		evicted = fifo.insert(3, for: "c")
		#expect(evicted?.key == "a")
		#expect(evicted?.value == 10)
		#expect(fifo["a"] == nil)
		#expect(fifo.count == 2)
		#expect(fifo.remove("b") == 2)
		#expect(fifo["b"] == nil)

		var newest = BoundedOrderTable<String, Int>(capacity: 2, reinsert: .moveToNewest)
		#expect(newest.insert(1, for: "a") == nil)
		#expect(newest.insert(2, for: "b") == nil)
		// a re-insert moves to the newest position, so "b" becomes the oldest.
		#expect(newest.insert(10, for: "a") == nil)
		let dropped = newest.insert(3, for: "c")
		#expect(dropped?.key == "b")
		#expect(newest["a"] == 10)
		#expect(newest["c"] == 3)
	}
}
