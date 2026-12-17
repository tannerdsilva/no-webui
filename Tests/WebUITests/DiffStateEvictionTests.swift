import Foundation
#if canImport(FoundationNetworking)
// swift-corelibs-foundation keeps URLSession/URLRequest/HTTPURLResponse in a
// separate module; without this the test target does not compile on linux.
import FoundationNetworking
#endif
import Synchronization
import Testing
import WebUI
@testable import WebUIServer

// the diff state's cap (`plan §2.4 F8`).
//
// `DiffState` remembers one baseline and one page per render session, bounded by
// `WebUIServerConfig.maxSessions`. the eviction that keeps it bounded used to be
// a dictionary sort under the same `Mutex` every render takes, so at the cap
// each render paid O(S log S) while holding the lock every other render wanted.
// the table that replaced it evicts oldest-first from an append-only order queue
// in amortised O(1) — which is only worth anything if it evicts the same
// entries, so this suite drives the real server through 2,000 sessions at a cap
// of four and asks the two questions that matter: the state stays at four, and
// the four it keeps are the newest.
//
// the observable for "newest survives" is the refresh door, not an internal
// map: a session whose page was evicted answers its socket with the `refresh`
// error frame, and one that survives re-renders and ships the changed region.
//
// the websocket leg is apple-only: `URLSessionWebSocketTask` does not exist in
// swift-corelibs-foundation.

#if !os(Linux)

@Suite("diff state — cap eviction", .serialized)
struct DiffStateEvictionTests {

	// MARK: - the page

	/// the value the page reads — `Mutex`-backed because the render closure is
	/// `@Sendable` and the test mutates it from its own task.
	private final class Counter: Sendable {
		private let value = Mutex(0)

		func read() -> Int { value.withLock { $0 } }

		func bump() { value.withLock { $0 += 1 } }
	}

	/// every render token this server minted, in render order.
	///
	/// the harness's own readiness probe renders once before the test body, so
	/// the first in-test render is addressed by the count taken at the top of
	/// the body — offsets, never absolute indices.
	private final class TokenJournal: Sendable {
		private let tokens = Mutex<[String]>([])

		func record(_ token: String) {
			tokens.withLock { $0.append(token) }
		}

		func count() -> Int { tokens.withLock { $0.count } }

		func token(at index: Int, timeout: Duration = .seconds(5)) async -> String? {
			let deadline = ContinuousClock.now + timeout
			while ContinuousClock.now < deadline {
				if let token = tokens.withLock({ $0.indices.contains(index) ? $0[index] : nil }) {
					return token
				}
				try? await Task.sleep(for: .milliseconds(20))
			}
			return tokens.withLock { $0.indices.contains(index) ? $0[index] : nil }
		}
	}

	/// one addressable region, keyed by both `id` and `data-component-id` — the
	/// default policy keys by the component attribute and the client patches by
	/// the DOM id, exactly as `controlAttributes` emits.
	///
	/// the token is not echoed into the markup: the diff root is the whole
	/// render here, and a page whose only variable is the counter is the
	/// cheapest page that can still move one region.
	private func page(
		_ request: WebUIServerRequest,
		counter: Counter,
		journal: TokenJournal
	) -> String {
		journal.record(request.renderToken.value)
		return "<div id=\"webui-page\"><p id=\"counter\" data-component-id=\"\(ComponentID(seed: "counter").value)\">\(counter.read())</p></div>"
	}

	// MARK: - the wire

	private func openSocket(port: Int) -> URLSessionWebSocketTask {
		let socket = URLSession(configuration: .ephemeral)
			.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/ws")!)
		socket.resume()
		return socket
	}

	private func receiveText(_ socket: URLSessionWebSocketTask) async throws -> String {
		let message = try await socket.receive()
		switch message {
		case .data(let data): return String(decoding: data, as: UTF8.self)
		case .string(let string): return string
		@unknown default: return ""
		}
	}

	/// a frame await that cannot hang the suite — the same shape the producer
	/// refresh suite drives, because `URLSessionWebSocketTask.receive()` does
	/// not return when its task is cancelled.
	private func nextFrame(
		_ socket: URLSessionWebSocketTask,
		timeout: Duration = .seconds(5)
	) async throws -> String {
		let gate = ResumeGate()
		return try await withCheckedThrowingContinuation { continuation in
			gate.install(continuation)
			Task {
				do { gate.resume(.success(try await receiveText(socket))) }
				catch { gate.resume(.failure(error)) }
			}
			Task {
				try? await Task.sleep(for: timeout)
				gate.resume(.failure(FrameDeadlineExceeded()))
			}
		}
	}

	private final class ResumeGate: Sendable {
		private struct State: Sendable {
			var continuation: CheckedContinuation<String, any Error>?
			var resumed = false
		}

		private let state = Mutex(State())

		func install(_ continuation: CheckedContinuation<String, any Error>) {
			let alreadyResumed = state.withLock { state -> Bool in
				guard !state.resumed else { return true }
				state.continuation = continuation
				return false
			}
			if alreadyResumed { continuation.resume(throwing: FrameDeadlineExceeded()) }
		}

		func resume(_ result: Result<String, any Error>) {
			let continuation = state.withLock { state -> CheckedContinuation<String, any Error>? in
				guard !state.resumed else { return nil }
				state.resumed = true
				let pending = state.continuation
				state.continuation = nil
				return pending
			}
			guard let continuation else { return }
			continuation.resume(with: result)
		}
	}

	struct FrameDeadlineExceeded: Error, CustomStringConvertible {
		var description: String { "no frame arrived within the deadline" }
	}

	private func frameType(_ frame: String) -> String? {
		guard let data = frame.data(using: .utf8),
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
		else { return nil }
		return object["type"] as? String
	}

	private func errorCode(in frame: String) -> String? {
		guard let data = frame.data(using: .utf8),
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
		else { return nil }
		return object["code"] as? String
	}

	private func fragments(in frame: String) -> [[String: Any]] {
		guard let data = frame.data(using: .utf8),
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let fragments = object["fragments"] as? [[String: Any]]
		else { return [] }
		return fragments
	}

	private func pingFrame(_ token: String) -> String {
		"{\"type\":\"ping\",\"token\":\"\(token)\"}"
	}

	// MARK: - the gate

	@Test("2,000 sessions at a cap of 4 keep four baselines, oldest evicted, newest still refreshing")
	func capEvictsOldestAndKeepsTheNewest() async throws {
		let counter = Counter()
		let journal = TokenJournal()
		let router = EventRouter()

		try await withServerHandle(
			requestRender: { page($0, counter: counter, journal: journal) },
			router: router,
			assets: [],
			requireRenderToken: true,
			maxSessions: 4,
			portBase: 56_000
		) { server, port in
			let oldestIndex = journal.count()
			let url = URL(string: "http://127.0.0.1:\(port)/")!
			let client = URLSession(configuration: .ephemeral)
			var request = URLRequest(url: url)
			request.timeoutInterval = 10

			func render() async throws -> Bool {
				let (_, response) = try await client.data(for: request)
				return (response as? HTTPURLResponse)?.statusCode == 200
			}

			// render A, and bind a socket to it while the router still holds it:
			// after the churn evicts the session the ping would be refused (an
			// unknown token ends the socket), and the socket's binding is the
			// only observable an evicted session leaves behind.
			guard try await render() else {
				Issue.record("the first render answered a non-200")
				return
			}
			guard let oldestToken = await journal.token(at: oldestIndex) else {
				Issue.record("the journal lost the first token")
				return
			}
			let oldestSocket = openSocket(port: port)
			defer { oldestSocket.cancel(with: .normalClosure, reason: nil) }
			try await oldestSocket.send(.string(pingFrame(oldestToken)))
			#expect(try await frameType(nextFrame(oldestSocket)) == "pong")

			// 2,000 more renders, one session each: every one of them pushes the
			// table past its cap of four.
			for index in 0..<2_000 {
				guard try await render() else {
					Issue.record("render \(index) answered a non-200")
					return
				}
			}
			let newestIndex = journal.count() - 1
			#expect(
				newestIndex - oldestIndex == 2_000,
				"one session per render; got \(newestIndex - oldestIndex)"
			)

			let counts = await server.refreshStateCounts
			#expect(counts.baselines <= 4, "baselines must stay at the cap; got \(counts.baselines)")
			#expect(counts.renders <= 4, "remembered pages must stay at the cap; got \(counts.renders)")
			// and the cap is reached, not merely respected by dropping everything.
			#expect(counts.baselines == 4, "the table must hold four baselines; got \(counts.baselines)")
			#expect(counts.renders == 4, "the table must hold four pages; got \(counts.renders)")

			guard let newestToken = await journal.token(at: newestIndex) else {
				Issue.record("the journal lost the newest token")
				return
			}
			#expect(oldestToken != newestToken)

			let newestSocket = openSocket(port: port)
			defer { newestSocket.cancel(with: .normalClosure, reason: nil) }
			try await newestSocket.send(.string(pingFrame(newestToken)))
			#expect(try await frameType(nextFrame(newestSocket)) == "pong")

			// the newest session's baseline still resolves: a refresh re-renders
			// its page and ships the one region that moved.
			counter.bump()
			await server.refresh(session: RenderSessionID(newestToken))
			let newestFrame = try await nextFrame(newestSocket)
			#expect(
				frameType(newestFrame) == "update",
				"the newest session must still refresh; got \(newestFrame.prefix(200))"
			)
			let updates = fragments(in: newestFrame)
			#expect(updates.count == 1, "one region moved; got \(updates)")
			#expect(updates.first?["id"] as? String == ComponentID(seed: "counter").value)
			#expect((updates.first?["html"] as? String)?.contains(">1<") == true)

			// the oldest was evicted with its baseline: its refresh has no page
			// to re-render and says so, rather than falling silent.
			await server.refresh(session: RenderSessionID(oldestToken))
			let oldestFrame = try await nextFrame(oldestSocket)
			#expect(
				frameType(oldestFrame) == "error",
				"an evicted session must answer its socket; got \(oldestFrame.prefix(200))"
			)
			#expect(errorCode(in: oldestFrame) == "refresh")

			// the refresh itself re-recorded the newest session; still bounded.
			let after = await server.refreshStateCounts
			#expect(after.baselines <= 4)
			#expect(after.renders <= 4)
		}
	}
}

#endif
