#if !os(Linux)
import Synchronization
import Testing
import WebUI
import WebUIServer

// hardening red R04 — fragment-handler-registration
//
// at bb63333 a control that exists only in a handler's fragment (a conditional
// mount) ships its routing pair with no registered handler and no warning: the
// server dispatches an event without a session `RenderContext`, so control
// routing emits `data-component-id` for the explicit id and registers nothing.
// the first click a browser sends on that emitted id is dropped silently.
//
// this file pins the plan's own gate — "a component mounted by a patch routes
// its first click" — over the real server seam (listener + websocket), because
// that is where the fix lands (`WebUIServer.dispatch` installing
// `RenderContext.resuming(router, session:)`). it fails at base on the second
// click: the fragment-mounted control's handler is never reachable.

/// the order handler bodies actually ran in, so "did the fragment control
/// route" is read off a value rather than inferred from a frame.
private final class HitLog: Sendable {
	private let entries = Mutex<[String]>([])

	func record(_ tag: String) { entries.withLock { $0.append(tag) } }
	var all: [String] { entries.withLock { $0 } }
}

/// the page-build control's minted identity: the `data-component-id` the page
/// ships and the router registration read the same `i-…` spelling.
private let r04Open = IDToken(seed: "open-panel")

/// the fragment-mounted control's minted identity.
private let r04Late = IDToken(seed: "late-panel-open")

@Suite("hardening red R04 — fragment handler registration", .serialized)
struct HardeningRedR04Tests {

	/// one page: a single boot-wired control the test can click over the wire.
	private static func pageRouter() -> Router {
		Router {
			Route.get("/") { _ in
				HTTPResponse(
					UnsafeMarkup.trusted(
						"""
						<!doctype html><html><body><div id="\(r04Open.domID)" data-component-id="\(r04Open.domID)" data-event="click">open</div></body></html>
						"""
					)
				)
			}
		}
	}

	@Test("a control mounted by a handler's fragment routes its first click")
	func fragmentMountedControlRoutes() async throws {
		let router = EventRouter()
		let hits = HitLog()

		// the page-build control: clicking it answers with a fragment whose
		// only control exists inside the emitted markup (the conditional mount).
		let landed = router.register(outcome: { _ in
			hits.record("open-panel")
			let panel = Div {
				Text("open")
			}.on(.click, token: r04Late, outcome: { _ in
				hits.record("late-panel-open")
				return .fragments([FragmentUpdate(id: "panel", html: "<p id=\"panel\">opened</p>")])
			})
			return .fragments([FragmentUpdate(id: "panel", html: panel.markup.html)])
		}, for: ComponentID(r04Open))
		#expect(landed, "the page handler must land in the host table before start()")

		let port = try await hostFreePort(base: 56_000)
		var config = WebUIServerConfig(host: "127.0.0.1", port: port)
		config.requireRenderToken = false
		let server = WebUIServer(router: Self.pageRouter(), eventRouter: router, config: config)
		let task = Task { try await server.start() }

		do {
			try await hostWaitForListening(port: port)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }

			// 1. the page-build control routes and answers with the fragment
			//    carrying the late control's routing id.
			try await socket.send(hostEventFrame(component: r04Open.domID, token: ""))
			let first = try await socket.receiveText(bounded: .seconds(10))
			let update = try #require(try wireUpdate(first), "expected an update frame, got \(first.prefix(200))")
			#expect(
				update.fragments.contains { $0.html.contains("data-component-id=\"\(r04Late.domID)\"") },
				"the fragment must emit the late control's routing id; got \(update.fragments.map(\.html))"
			)

			// 2. the click a browser sends on that emitted id: it must reach the
			//    handler the fragment was built with, not vanish. the wait is a
			//    bounded poll on the handler's own record — a frame that never
			//    arrives would otherwise stall the receive until the socket's
			//    timeout.
			try await socket.send(hostEventFrame(component: r04Late.domID, token: ""))
			for _ in 0..<40 where !hits.all.contains("late-panel-open") {
				try await Task.sleep(for: .milliseconds(50))
			}

			#expect(
				hits.all.contains("late-panel-open"),
				"a click on the fragment-mounted control was dropped: the server emitted data-component-id=\"late-panel-open\" with no registered handler and no warning; handlers seen: \(hits.all)"
			)
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}

		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
	}
}
#endif
