import Foundation
import Logging
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire
import WebUIServer

// MARK: - the broadcast doors
//
// the `WebUIServer+Broadcast.swift` doors as bytes on real sockets:
// `push(_ updates:to:)` reaches the bound session's sockets only,
// `push(_ patches:to:)` materializes each `FragmentPatch` through
// `FragmentUpdate.init(_:)` into one update frame, `broadcast(_ patches:)`
// and its labelled twin `broadcast(patches:)` reach every connected page, and
// `send(_ frame:to:)` sends a raw frame to one session. empty inputs, an
// unbound session and a server that has not started are all no-ops.

#if !os(Linux)

// MARK: - fixtures

/// the page every test loads: a document that publishes the render token its
/// session was minted with, so a ping can bind a socket to it.
private func broadcastPage(token: String) -> String {
	WebUIDocument(
		title: "broadcast",
		body: { Raw(.trusted("<p>broadcast fixture</p>")) },
		clientMode: ClientBoot(config: RuntimeConfig(renderToken: token))
	).markup.html
}

private func broadcastPageRouter() -> Router {
	Router {
		Route.get("/") { request in
			HTTPResponse(body: .html(UnsafeMarkup.trusted(broadcastPage(token: request.renderToken.value))))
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

/// boot a real listener whose page publishes a render token, run `body` with
/// the live server and its port, and always stop it.
private func withBroadcastServer<T: Sendable>(
	_ label: String,
	_ body: @Sendable (WebUIServer, Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort()
	var cfg = WebUIServerConfig(requireRenderToken: true)
	cfg.host = "127.0.0.1"
	cfg.port = port
	let server = WebUIServer(
		router: broadcastPageRouter(),
		eventRouter: EventRouter(),
		config: cfg,
		logger: Logger(label: label) { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(server, port)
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

/// load the page once and return the token its session was minted with.
private func loadToken(port: Int) async throws -> String {
	let served = try await hostGet("/", port: port, cookie: nil)
	#expect(served.status == 200)
	return try renderToken(of: served.body)
}

/// open a socket and bind it to `token` with a ping; the pong proves the
/// binding is in the session index before anything else is asserted.
private func bindSocket(port: Int, token: String) async throws -> HostSocket {
	let socket = try HostSocket(port: port, cookie: "")
	try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
	let pong = try await socket.receiveText(bounded: .seconds(5))
	#expect(frameType(pong) == "pong", "a bound ping must answer a pong; got \(pong.prefix(120))")
	return socket
}

// MARK: - frame decoding

private func frameObject(_ frame: String) -> [String: Any]? {
	guard let data = frame.data(using: .utf8),
		let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
	else { return nil }
	return object
}

private func frameType(_ frame: String) -> String? {
	frameObject(frame)?["type"] as? String
}

private func fragments(in frame: String) -> [[String: Any]] {
	frameObject(frame)?["fragments"] as? [[String: Any]] ?? []
}

// MARK: - the suite

@Suite("broadcast patch doors — SessionPatchSink on WebUIServer")
struct BroadcastPatchTests {

	@Test("all four doors are no-ops before start()")
	func doorsAreNoOpsBeforeStart() async throws {
		let server = WebUIServer(
			router: broadcastPageRouter(),
			eventRouter: EventRouter(),
			config: WebUIServerConfig(requireRenderToken: true),
			logger: Logger(label: "test.broadcast.before-start") { _ in SwiftLogNoOpLogHandler() }
		)
		let session = RenderSessionID("unbound")
		await server.push([FragmentUpdate(id: "x", html: "<p>x</p>")], to: session)
		await server.push([FragmentPatch.text(targetToken: "x", value: "x")], to: session)
		await server.broadcast([FragmentPatch.text(targetToken: "x", value: "x")])
		await server.broadcast(patches: [FragmentPatch.text(targetToken: "x", value: "x")])
		await server.send(.error(code: "probe", message: "before start"), to: session)
		#expect(await server.connectedPages == 0, "no runner exists before start, so nothing is connected")
	}

	@Test("empty inputs after start() put no frame on a bound socket")
	func emptyInputsPutNoTrafficOnTheWire() async throws {
		try await withBroadcastServer("broadcast.empty") { server, port in
			let token = try await loadToken(port: port)
			let socket = try await bindSocket(port: port, token: token)
			defer { socket.cancel() }
			let session = RenderSessionID(token)

			await server.push([FragmentUpdate](), to: session)
			await server.push([FragmentPatch](), to: session)
			await server.broadcast([FragmentPatch]())
			await server.broadcast(patches: [FragmentPatch]())

			// frame ORDER: the next frame is the pong to our own ping, so no
			// empty call queued an update ahead of it.
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
			let frame = try await socket.receiveText(bounded: .seconds(5))
			#expect(
				frameType(frame) == "pong",
				"an empty door must send nothing; got \(frame.prefix(120))"
			)
		}
	}

	@Test("push(_ updates:to:) sends one update frame to the bound session only")
	func pushUpdatesReachesItsSessionOnly() async throws {
		try await withBroadcastServer("broadcast.push.updates") { server, port in
			let tokenA = try await loadToken(port: port)
			let tokenB = try await loadToken(port: port)
			#expect(tokenA != tokenB, "two loads must mint two sessions")

			let socketA = try await bindSocket(port: port, token: tokenA)
			defer { socketA.cancel() }
			let socketB = try await bindSocket(port: port, token: tokenB)
			defer { socketB.cancel() }

			let updates = [FragmentUpdate(id: "region-a", html: "<p>a</p>")]
			await server.push(updates, to: RenderSessionID(tokenA))

			let frameA = try await socketA.receiveText(bounded: .seconds(5))
			#expect(frameType(frameA) == "update", "got \(frameA.prefix(120))")
			let shipped = fragments(in: frameA)
			#expect(shipped.count == 1, "one update is one fragment; got \(shipped)")
			#expect(shipped.first?["id"] as? String == "region-a")
			#expect(shipped.first?["html"] as? String == "<p>a</p>")

			// an unbound session is a no-op.
			await server.push([FragmentUpdate(id: "ghost", html: "<p>ghost</p>")], to: RenderSessionID("ghost-session"))

			// session B receives nothing: its next frame is our own pong.
			try await socketB.send("{\"type\":\"ping\",\"token\":\"\(tokenB)\"}")
			let frameB = try await socketB.receiveText(bounded: .seconds(5))
			#expect(
				frameType(frameB) == "pong",
				"a second session must receive nothing from A's push; got \(frameB.prefix(120))"
			)

			// and session A received exactly the one update, no second frame.
			try await socketA.send("{\"type\":\"ping\",\"token\":\"\(tokenA)\"}")
			let nextA = try await socketA.receiveText(bounded: .seconds(5))
			#expect(frameType(nextA) == "pong", "got \(nextA.prefix(120))")
		}
	}

	@Test("push(_ patches:to:) materializes a FragmentPatch through FragmentUpdate.init(_:)")
	func pushPatchesMaterializesThroughTheBridge() async throws {
		try await withBroadcastServer("broadcast.push.patches") { server, port in
			let token = try await loadToken(port: port)
			let socket = try await bindSocket(port: port, token: token)
			defer { socket.cancel() }

			let target = RegionID(seed: "target").rawValue
			let patch = FragmentPatch.replace(
				targetToken: target,
				content: Span { Text("patched") }.viewNode
			)
			let expected = FragmentUpdate(patch)

			await server.push([patch], to: RenderSessionID(token))

			let frame = try await socket.receiveText(bounded: .seconds(5))
			#expect(frameType(frame) == "update", "got \(frame.prefix(120))")
			let shipped = fragments(in: frame)
			#expect(shipped.count == 1, "one patch is one fragment; got \(shipped)")
			#expect(shipped.first?["id"] as? String == expected.id)
			#expect(shipped.first?["html"] as? String == expected.html)
			let html = shipped.first?["html"] as? String ?? ""
			#expect(html.contains("patched"))
		}
	}

	@Test("broadcast(_ patches:) reaches every connected page across two sessions")
	func broadcastPatchesReachesEveryPage() async throws {
		try await withBroadcastServer("broadcast.patches") { server, port in
			let tokenA = try await loadToken(port: port)
			let tokenB = try await loadToken(port: port)
			#expect(tokenA != tokenB, "two loads must mint two sessions")

			let socketA = try await bindSocket(port: port, token: tokenA)
			defer { socketA.cancel() }
			let socketB = try await bindSocket(port: port, token: tokenB)
			defer { socketB.cancel() }

			let target = RegionID(seed: "tick").rawValue
			await server.broadcast([FragmentPatch.text(targetToken: target, value: "both")])

			for (label, socket) in [("A", socketA), ("B", socketB)] {
				let frame = try await socket.receiveText(bounded: .seconds(5))
				#expect(frameType(frame) == "update", "\(label): got \(frame.prefix(120))")
				let shipped = fragments(in: frame)
				#expect(shipped.count == 1, "\(label): got \(shipped)")
				#expect(shipped.first?["id"] as? String == target)
				#expect(shipped.first?["op"] as? String == "text", "\(label): the text patch keeps its op; got \(shipped)")
				#expect(shipped.first?["text"] as? String == "both", "\(label): got \(shipped)")
			}
		}
	}

	@Test("labelled broadcast(patches:) reaches every connected page across two sessions")
	func labelledBroadcastPatchesReachesEveryPage() async throws {
		try await withBroadcastServer("broadcast.patches.labelled") { server, port in
			let tokenA = try await loadToken(port: port)
			let tokenB = try await loadToken(port: port)
			#expect(tokenA != tokenB, "two loads must mint two sessions")

			let socketA = try await bindSocket(port: port, token: tokenA)
			defer { socketA.cancel() }
			let socketB = try await bindSocket(port: port, token: tokenB)
			defer { socketB.cancel() }

			let target = RegionID(seed: "tick-labelled").rawValue
			// the labelled door exists so the array literal needs no
			// `let patches: [FragmentPatch]` binding to pick a door.
			await server.broadcast(patches: [FragmentPatch.text(targetToken: target, value: "both")])

			for (label, socket) in [("A", socketA), ("B", socketB)] {
				let frame = try await socket.receiveText(bounded: .seconds(5))
				#expect(frameType(frame) == "update", "\(label): got \(frame.prefix(120))")
				let shipped = fragments(in: frame)
				#expect(shipped.count == 1, "\(label): got \(shipped)")
				#expect(shipped.first?["id"] as? String == target)
				#expect(shipped.first?["op"] as? String == "text", "\(label): the text patch keeps its op; got \(shipped)")
				#expect(shipped.first?["text"] as? String == "both", "\(label): got \(shipped)")
			}
		}
	}

	@Test("send(_ frame:to:) sends a raw frame only to the target session")
	func sendReachesOnlyItsSession() async throws {
		try await withBroadcastServer("broadcast.send") { server, port in
			let tokenA = try await loadToken(port: port)
			let tokenB = try await loadToken(port: port)
			#expect(tokenA != tokenB, "two loads must mint two sessions")

			let socketA = try await bindSocket(port: port, token: tokenA)
			defer { socketA.cancel() }
			let socketB = try await bindSocket(port: port, token: tokenB)
			defer { socketB.cancel() }

			await server.send(
				.error(code: "probe", message: "only session A"),
				to: RenderSessionID(tokenA)
			)

			let frameA = try await socketA.receiveText(bounded: .seconds(5))
			let object = try #require(frameObject(frameA), "got \(frameA.prefix(120))")
			#expect(object["type"] as? String == "error", "got \(frameA.prefix(120))")
			#expect(object["code"] as? String == "probe")
			#expect(object["message"] as? String == "only session A")

			// an unbound session is a no-op.
			await server.send(.reload, to: RenderSessionID("unbound-session"))

			// session B receives nothing: its next frame is our own pong.
			try await socketB.send("{\"type\":\"ping\",\"token\":\"\(tokenB)\"}")
			let frameB = try await socketB.receiveText(bounded: .seconds(5))
			#expect(
				frameType(frameB) == "pong",
				"a second session must receive nothing from A's send; got \(frameB.prefix(120))"
			)
		}
	}
}

#endif
