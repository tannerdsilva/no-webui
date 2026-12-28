import Foundation
import Logging
import Synchronization
import Testing
import WebUI
import WebUIServer

// MARK: - G2-STATE-DIAG: the unchanged-after-mutate diagnostic
//
// the decision (§8 D-1 option A): a handler that commits session state and still
// answers `.unchanged` gets one warning naming the component and the revision
// span it moved — `rev X → Y` — while `.unchanged`'s wire semantics stay exact
// (zero frames sent; the wrapper's post-actions stay suppressed). the outcome is
// never promoted to `.refresh`.
//
// every page here is a real `.stateful` scene over a real listener, every socket
// a real upgrade, and every assertion reads the frames off the wire or the
// server's own log lines:
//   (a) a mutating handler that returns `.unchanged` logs the warning once,
//       ships no frame, and the mutation really committed
//   (b) a handler that returns `.unchanged` without mutating logs nothing
//   (c) `.refresh` still ships the diff and logs no diagnostic

#if !os(Linux)

// MARK: - instruments

/// one captured log line.
private struct DiagnosticLogLine: Sendable, Equatable {
	let level: Logger.Level
	let message: String
}

/// a `LogHandler` that keeps every line it is handed, so "logged once" is an
/// assertion rather than a claim about stdout.
private final class DiagnosticLogCapture: LogHandler, Sendable {
	private struct Store: Sendable {
		var metadata: Logger.Metadata = [:]
		var lines: [DiagnosticLogLine] = []
	}

	private let store = Mutex(Store())
	private let level = Mutex(Logger.Level.trace)

	init() {}

	var metadata: Logger.Metadata {
		get { store.withLock { $0.metadata } }
		set { store.withLock { $0.metadata = newValue } }
	}

	var logLevel: Logger.Level {
		get { level.withLock { $0 } }
		set { level.withLock { $0 = newValue } }
	}

	subscript(metadataKey key: String) -> Logger.Metadata.Value? {
		get { store.withLock { $0.metadata[key] } }
		set { store.withLock { $0.metadata[key] = newValue } }
	}

	func log(event: LogEvent) {
		store.withLock { $0.lines.append(DiagnosticLogLine(level: event.level, message: event.message.description)) }
	}

	var lines: [DiagnosticLogLine] { store.withLock { $0.lines } }

	/// the warning lines that name an unchanged-after-mutate answer.
	var unchangedDiagnostics: [DiagnosticLogLine] {
		lines.filter { $0.message.contains("mutated session state") && $0.message.contains("returned .unchanged") }
	}
}

// MARK: - the page

/// the region the page patches under the default `.elementID` policy: a minted
/// `id` token, the spelling the diff tracks.
@IDScope
private enum DiagnosticRegion {
	case count
}

/// the route the scene answers.
private struct DiagnosticPath: StaticRoutePath { static let pattern: PathPattern = "/" }

/// one stateful page with four controls: a mutating handler answering
/// `.unchanged`, a mutating handler answering `.refresh`, a non-mutating
/// `.unchanged`, and a read that ships the live count.
private struct UnchangedPage: SceneStatefulPage {
	struct State: Sendable {
		var count = 0
	}

	func initialState() -> State { State() }

	func body(_ state: Binding<State>) -> some View {
		let mutateSilent: OutcomeHandler = { _ in
			state.wrappedValue.count += 1
			return .unchanged
		}
		let mutateRefresh: OutcomeHandler = { _ in
			state.wrappedValue.count += 1
			return .refresh
		}
		let silent: OutcomeHandler = { _ in .unchanged }
		let read: OutcomeHandler = { _ in
			let id = DiagnosticRegion.count.idToken
			return .fragments([
				FragmentUpdate(id: id, html: "<span id=\"\(id)\">count: \(state.wrappedValue.count)</span>")
			])
		}
		return VStack(alignment: .leading, spacing: 2) {
			Div(id: DiagnosticRegion.count) {
				Span { Text("count: \(state.wrappedValue.count)") }
			}
			Button("mutate silent", type: .button)
				.on(.click, id: "diag-mutate-silent", outcome: mutateSilent)
			Button("mutate refresh", type: .button)
				.on(.click, id: "diag-mutate-refresh", outcome: mutateRefresh)
			Button("silent", type: .button)
				.on(.click, id: "diag-silent", outcome: silent)
			Button("read", type: .button)
				.on(.click, id: "diag-read", outcome: read)
		}
	}

	static func document(_ body: String, _ runtime: RuntimeConfig) -> String {
		HTMLDocument(title: "unchanged", body: { Raw(.trusted(body)) }, runtimeConfig: runtime).markup.html
	}
}

/// a `WebApp` whose body is the one `.stateful` scene.
private struct UnchangedApp: WebApp {
	let port: Int

	init() { self.init(port: 0) }

	init(port: Int) { self.port = port }

	var configuration: WebUIServerConfig {
		WebUIServerConfig(host: "127.0.0.1", port: port)
	}

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			DiagnosticPath.self,
			UnchangedPage.self,
			store: nil,
			document: UnchangedPage.document
		)
	}
}

// MARK: - the harness

/// boot a real listener over the app's own plan, run `body` against it, and
/// always stop it.
private func withDiagnosticServer<T: Sendable>(
	_ capture: DiagnosticLogCapture,
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort()
	let plan = UnchangedApp.plan(
		app: UnchangedApp(port: port),
		buildStamp: "0123456789ab",
		roomStorageRoot: FileManager.default.temporaryDirectory
	)
	var config = plan.configuration
	config.host = "127.0.0.1"
	config.port = port
	let server = WebUIServer(
		router: plan.router,
		eventRouter: plan.events,
		config: config,
		buildStamp: plan.buildStamp,
		logger: Logger(label: "test.unchanged-mutation") { _ in capture }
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

private func pingFrame(token: String) -> String {
	"{\"type\":\"ping\",\"token\":\"\(token)\"}"
}

/// the render token a served page published, read out of the `<meta
/// name="webui-config">` the document emits — where the engine reads it.
private func renderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

/// a frame that did not arrive inside the deadline.
private struct FrameDeadline: Error, CustomStringConvertible {
	let what: String
	var description: String { "no frame within the deadline: \(what)" }
}

/// resume a continuation exactly once, from whichever of the two racing tasks
/// gets there first.
private final class ResumeOnce: Sendable {
	private let slot: Mutex<CheckedContinuation<String, any Error>?>

	init(_ continuation: CheckedContinuation<String, any Error>) {
		self.slot = Mutex(continuation)
	}

	func resume(_ result: Result<String, any Error>) {
		let pending = slot.withLock { slot -> CheckedContinuation<String, any Error>? in
			defer { slot = nil }
			return slot
		}
		pending?.resume(with: result)
	}
}

/// the next frame, or a recorded failure after `seconds`.
///
/// `URLSessionWebSocketTask.receive` does not observe task cancellation, so the
/// race is two UNSTRUCTURED tasks and a continuation resumed once: the loser is
/// abandoned, and the test always finishes.
private func nextFrame(
	_ socket: HostSocket,
	within seconds: Double = 5,
	_ what: String
) async throws -> String {
	try await withCheckedThrowingContinuation { continuation in
		let once = ResumeOnce(continuation)
		Task {
			do {
				once.resume(.success(try await socket.receiveText(bounded: .seconds(3_600))))
			} catch {
				once.resume(.failure(error))
			}
		}
		Task {
			try? await Task.sleep(for: .seconds(seconds))
			once.resume(.failure(FrameDeadline(what: what)))
		}
	}
}

/// consume the pong a ping is answered with — the proof a socket is bound and
/// alive, and (sent after a click) that nothing else was written ahead of it.
private func expectPong(_ socket: HostSocket, _ what: String) async throws {
	let frame = try await nextFrame(socket, within: 5, "\(what) never answered the ping")
	#expect(frame.contains("pong"), "\(what): expected a pong, got \(frame.prefix(120))")
}

/// the next frame, decoded as an update.
private func expectUpdate(_ socket: HostSocket, _ what: String) async throws -> WireUpdate {
	let frame = try await nextFrame(socket, within: 5, "\(what) received no update")
	return try #require(
		try wireUpdate(frame),
		"\(what): expected an update frame, got \(frame.prefix(200))"
	)
}

// MARK: - the tests

@Suite("unchanged mutation diagnostic", .serialized)
struct UnchangedMutationDiagnosticTests {

	@Test("a state-mutating handler that answers .unchanged logs one diagnostic and ships no frame")
	func mutatingUnchangedLogsOnce() async throws {
		let capture = DiagnosticLogCapture()
		let mutateID = ComponentID(seed: "diag-mutate-silent").value
		let readID = ComponentID(seed: "diag-read").value

		try await withDiagnosticServer(capture) { port in
			let served = try await hostGet("/", port: port, cookie: nil)
			#expect(served.status == 200)
			#expect(served.body.contains("count: 0"), "the first render is the page's initial state")
			let token = try renderToken(of: served.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "the diagnostic page")

			// click 1: mutates state, answers `.unchanged`. if a frame had been
			// shipped it would be written ahead of the pong for the ping sent
			// next (one connection's frames are handled in order).
			try await socket.send(hostEventFrame(component: mutateID, token: token))
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "after an unchanged mutation")

			let diagnostics = capture.unchangedDiagnostics
			#expect(diagnostics.count == 1, "expected one diagnostic, got \(diagnostics)")
			let line = try #require(diagnostics.first)
			#expect(line.level == .warning, "the diagnostic must be a warning")
			#expect(
				line.message.contains(
					"handler for \(mutateID) mutated session state (rev 0 → 1) but returned .unchanged — mutations will not render until the next refresh; return .refresh to ship the diff"
				),
				"got \(line.message)"
			)

			// click 2: mutates again, answers `.unchanged` again. the latch is
			// per (session, component), so the line does not repeat.
			try await socket.send(hostEventFrame(component: mutateID, token: token))
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "after the second unchanged mutation")
			#expect(
				capture.unchangedDiagnostics.count == 1,
				"a repeating handler must not repeat the diagnostic: \(capture.unchangedDiagnostics)"
			)

			// both mutations committed even though `.unchanged` shipped nothing:
			// a read handler renders the live count.
			try await socket.send(hostEventFrame(component: readID, token: token))
			let update = try await expectUpdate(socket, "the read handler")
			let html = update.fragments.first?.html ?? ""
			#expect(html.contains("count: 2"), "the mutations must have committed; got \(html)")
		}
	}

	@Test("a handler that answers .unchanged without mutating logs nothing")
	func unchangedWithoutMutationIsSilent() async throws {
		let capture = DiagnosticLogCapture()
		let silentID = ComponentID(seed: "diag-silent").value
		let readID = ComponentID(seed: "diag-read").value

		try await withDiagnosticServer(capture) { port in
			let served = try await hostGet("/", port: port, cookie: nil)
			#expect(served.status == 200)
			let token = try renderToken(of: served.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "the silent page")

			try await socket.send(hostEventFrame(component: silentID, token: token))
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "after a non-mutating .unchanged")

			#expect(
				capture.unchangedDiagnostics.isEmpty,
				"a handler that changed nothing must not warn: \(capture.unchangedDiagnostics)"
			)

			// and the count really did not move.
			try await socket.send(hostEventFrame(component: readID, token: token))
			let update = try await expectUpdate(socket, "the read handler")
			#expect(update.fragments.first?.html.contains("count: 0") == true)
		}
	}

	@Test(".refresh semantics are unchanged: the diff ships and no diagnostic is logged")
	func refreshSemanticsUnchanged() async throws {
		let capture = DiagnosticLogCapture()
		let refreshID = ComponentID(seed: "diag-mutate-refresh").value

		try await withDiagnosticServer(capture) { port in
			let served = try await hostGet("/", port: port, cookie: nil)
			#expect(served.status == 200)
			#expect(served.body.contains("count: 0"))
			let token = try renderToken(of: served.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send(pingFrame(token: token))
			try await expectPong(socket, "the refresh page")

			try await socket.send(hostEventFrame(component: refreshID, token: token))
			let update = try await expectUpdate(socket, "the mutating refresh")
			let shipped = update.fragments.map(\.html).joined(separator: "\n")
			#expect(shipped.contains("count: 1"), "the refresh must ship the post-mutation diff; got \(shipped)")
			#expect(!shipped.contains("<html"), "a refresh ships a patch, not a whole document")
			#expect(
				capture.unchangedDiagnostics.isEmpty,
				".refresh must never log the unchanged diagnostic: \(capture.unchangedDiagnostics)"
			)
		}
	}
}

#endif
