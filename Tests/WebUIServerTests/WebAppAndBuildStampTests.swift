import Foundation
import ServiceLifecycle
import Testing
import WebUI
import WebUIServer

// MARK: - N3d: WebApp, RoutePath, and the build-stamp handshake
//
// the slice's three claims, each driven for real:
//
// - a `WebApp`'s plan wires what the brief says it wires: every page carries the
//   render token minted for that request, the island capabilities the app
//   declares, and the build stamp; a stateful scene renders through its own loop.
// - a typed `RoutePath` round-trips: the pattern parses the href the value emits.
// - the handshake is one frame in each direction: a matching hello is answered
//   with nothing, a stale one with exactly one upgrade frame, and the engine
//   drains its outbox before it reloads.
// - `main()`'s service group starts and stops cleanly under cancellation.
// - `RuntimeConfig(buildStamp: nil)` emits the bytes it always did.

// MARK: - fixtures

/// an island the app declares, so the plan has a capability to grant.
private struct ProbeIsland: Island {
	static let name = "probe-capability"
	static func body(_ input: String, width: Int?) -> ViewNode { Text("probe").viewNode }
}

/// the app's routes, as typed paths: one type per destination.
private struct RootPath: StaticRoutePath { static let pattern: PathPattern = "/" }

private struct ProbePath: StaticRoutePath { static let pattern: PathPattern = "/probe" }

/// a typed path with one capture: the round-trip fixture.
private struct ItemPath: RoutePath {
	static let pattern: PathPattern = "/item/:id"
	let id: String
	var href: String { "/item/\(id)" }
}

/// a plain page: its own document, the app's config verbatim.
private struct HomePage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		HTMLDocument(title: "home", body: { Raw(.trusted("<h1>home</h1>")) }, runtimeConfig: runtime)
	}
}

/// a stateful page with one bound control: the binding door, driven by the app.
private struct CounterPage: SceneStatefulPage {
	typealias State = Int

	func initialState() -> Int { 0 }

	func body(_ state: Binding<Int>) -> some View {
		Div {
			Button("+", id: "inc", class: ClassName("button button--primary"), action: {
				state.wrappedValue += 1
			})
			Span { Text("count: \(state.wrappedValue)") }
				.id("count")
				.attribute("data-component-id", "count")
		}
	}

	static func document(_ body: String, _ runtime: RuntimeConfig) -> String {
		HTMLDocument(title: "counter", body: { Raw(.trusted(body)) }, runtimeConfig: runtime).markup.html
	}
}

/// one app with a page, a stateful scene and an island: enough to prove the
/// plan's wiring without a socket.
private struct ProbeApp: WebApp {
	let port: Int

	init() { self.init(port: 0) }
	init(port: Int) { self.port = port }

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.page(RootPath.self, HomePage.self)
		WebSceneItem.stateful(
			ItemPath.self,
			CounterPage.self,
			store: nil,
			document: CounterPage.document
		)
		WebSceneItem.island(ProbePath.self, ProbeIsland.self, page: HomePage.self)
	}
}

/// the stamp every plan-level test folds in — 12 hex characters, like a mint.
private let probeStamp = "0123456789ab"

// MARK: - the plan

@Suite("webapp plan")
struct WebAppPlanTests {

	@Test("a page carries the render token, the island capabilities and the build stamp")
	func pageCarriesThePlanWiring() async throws {
		let plan = ProbeApp.plan(
			app: ProbeApp(),
			buildStamp: probeStamp,
			roomStorageRoot: FileManager.default.temporaryDirectory
		)
		#expect(plan.buildStamp == probeStamp)
		#expect(plan.capabilities == [ProbeIsland.name])
		#expect(plan.roomServices.isEmpty, "no scene asked for .durable, so no room service mounts")

		let token = RenderToken("tok-abc")
		let request = HTTPRequest(method: .get, path: "/", renderToken: token)
		let response = try await plan.router.respond(to: request)
		guard case .html(let markup) = response.body else {
			Issue.record("the page route did not answer html")
			return
		}
		let html = markup.html
		#expect(html.contains(token.value), "the page must publish the token its socket will present")
		#expect(html.contains(probeStamp), "the page must publish the build stamp its socket presents")
		#expect(html.contains(ProbeIsland.name), "an island scene grants its capability to every page")
		#expect(html.contains("buildStamp"), "the config's key must be the one the engine reads")
	}

	@Test("a stateful scene renders through its own loop and carries the token")
	func statefulSceneRenders() async throws {
		let plan = ProbeApp.plan(
			app: ProbeApp(),
			buildStamp: probeStamp,
			roomStorageRoot: FileManager.default.temporaryDirectory
		)
		let token = RenderToken("tok-stateful")
		let request = HTTPRequest(method: .get, path: "/item/42", renderToken: token)
		let response = try await RenderContext.$current.withValue(
			RenderContext(router: plan.events, session: token.session)
		) {
			try await plan.router.respond(to: request)
		}
		guard case .html(let markup) = response.body else {
			Issue.record("the stateful route did not answer html")
			return
		}
		#expect(markup.html.contains("count: 0"), "the first render is the page's initial state")
		#expect(markup.html.contains(token.value), "a stateful page publishes its render token too")
		#expect(markup.html.contains(probeStamp))
	}

	@Test("a stateful scene refuses to render outside a render pass")
	func statefulSceneNeedsARenderPass() async throws {
		let plan = ProbeApp.plan(
			app: ProbeApp(),
			buildStamp: probeStamp,
			roomStorageRoot: FileManager.default.temporaryDirectory
		)
		let request = HTTPRequest(method: .get, path: "/item/1", renderToken: RenderToken("tok-bare"))
		await #expect(throws: WebSceneError.self) {
			// no `RenderContext` is installed on this task, which is exactly the
			// mistake a host makes when it serves a scene through its own router.
			_ = try await plan.router.respond(to: request)
		}
	}

	@Test("a durable scene mounts the room services")
	func durableSceneMountsRooms() async throws {
		struct DurableApp: WebApp {
			var body: [WebSceneItem] {
				WebSceneItem.page(RootPath.self, HomePage.self)
				WebSceneItem.durable
			}
		}
		let plan = DurableApp.plan(
			app: DurableApp(),
			buildStamp: probeStamp,
			roomStorageRoot: FileManager.default.temporaryDirectory
				.appendingPathComponent("n3d-rooms", isDirectory: true)
		)
		#expect(plan.roomServices.count == 4, "the WAL pool, the WAL, the presence beacon and the room directory")
		#expect(plan.configuration.binaryIngress != nil, "the durable room's ingress rides the server configuration")
	}
}

// MARK: - RoutePath

@Suite("route path")
struct RoutePathTests {

	@Test("a typed path's pattern parses the href the value emits")
	func patternParsesTheEmittedHref() {
		let path = ItemPath(id: "42")
		#expect(path.href == "/item/42")
		let params = ItemPath.pattern.match(path.href)
		#expect(params == ["id": "42"], "the pattern must capture what the href wrote")
	}

	@Test("a parameterless path's href is its pattern")
	func staticPathHrefIsItsPattern() {
		struct HealthPath: StaticRoutePath { static let pattern: PathPattern = "/health" }
		#expect(HealthPath().href == "/health")
		#expect(HealthPath.pattern.match(HealthPath().href) == [:])
	}

	@Test("a pattern's own text is what a scene registers")
	func patternTextMatches() {
		#expect(ItemPath.pattern.pattern == "/item/:id")
		#expect(ItemPath.pattern.match("/item") == nil)
	}
}

// MARK: - RuntimeConfig

@Suite("runtime config build stamp")
struct RuntimeConfigBuildStampTests {

	@Test("a nil stamp emits exactly the bytes the meta carried before it existed")
	func nilStampIsByteIdentical() {
		#expect(RuntimeConfig().encodedJSON() == "{}")
		// an ordered pair from the pre-existing field set: the bytes a page
		// rendered before this knob existed still render them in this order.
		#expect(
			RuntimeConfig(renderToken: "r", maxFrameBytes: 7).encodedJSON()
				== "{\"renderToken\":\"r\",\"maxFrameBytes\":7}"
		)
		let withoutStamp = RuntimeConfig(renderToken: "r", maxFrameBytes: 7)
		#expect(!withoutStamp.encodedJSON().contains("buildStamp"))
		#expect(withoutStamp.isEmpty == false)
	}

	@Test("a stamp is appended after every existing key, never interleaved")
	func stampIsAppendedLast() {
		let base = RuntimeConfig(renderToken: "r", maxFrameBytes: 7, islandURLs: ["a": "/a.wasm"])
		let stamped = RuntimeConfig(
			renderToken: "r",
			maxFrameBytes: 7,
			islandURLs: ["a": "/a.wasm"],
			buildStamp: "0123456789ab"
		)
		let expected = String(base.encodedJSON().dropLast()) + ",\"buildStamp\":\"0123456789ab\"}"
		#expect(stamped.encodedJSON() == expected)
		#expect(stamped.buildStamp == "0123456789ab")
	}

	@Test("a config whose only field is the stamp is not empty")
	func stampCountsAsContent() {
		let config = RuntimeConfig(buildStamp: "0123456789ab")
		#expect(config.isEmpty == false)
		#expect(config.encodedJSON() == "{\"buildStamp\":\"0123456789ab\"}")
	}
}

// MARK: - the stamp itself

@Suite("build stamp derivation")
struct BuildStampDerivationTests {

	@Test("the stamp is 12 lowercase hex characters and stable within one build")
	func stampShapeAndStability() {
		let first = BuildStamp.mint()
		let second = BuildStamp.mint()
		#expect(first == second, "two mints of one process must agree (a restart is not an upgrade)")
		#expect(first.count == 12, "12 hex characters, the length a page publishes")
		#expect(first.allSatisfy { $0.isHexDigit && !$0.isUppercase })
	}
}

// MARK: - the handshake's wire frames

@Suite("build stamp handshake")
struct BuildStampHandshakeTests {

	@Test("the hello parser reads the stamp and ignores everything else")
	func helloParser() {
		#expect(BuildStampHandshake.helloStamp(in: "{\"type\":\"hello\",\"buildStamp\":\"abc\"}") == "abc")
		#expect(BuildStampHandshake.helloStamp(in: "{\"type\":\"hello\"}") == nil)
		#expect(BuildStampHandshake.helloStamp(in: "{\"type\":\"ping\",\"buildStamp\":\"abc\"}") == nil)
		#expect(BuildStampHandshake.helloStamp(in: "{\"type\":\"event\",\"component\":\"c1\",\"event\":\"click\"}") == nil)
		#expect(BuildStampHandshake.helloStamp(in: "not json") == nil)
	}

	@Test("the upgrade frame is exactly one object with the running build's stamp")
	func upgradeFrameShape() throws {
		let text = BuildStampHandshake.upgradeFrame(buildStamp: "0123456789ab")
		guard case .object(let object) = try JSONValue.parse(text) else {
			Issue.record("the upgrade frame is not a json object")
			return
		}
		#expect(object.count == 2, "the frame carries the type and the stamp and nothing else")
		#expect(object["type"] == .string("upgrade"))
		#expect(object["buildStamp"] == .string("0123456789ab"))
	}

	/// the engine's ordering claim, read off the bytes it ships: the upgrade
	/// handler drains its outbound queues *before* it reloads, so a frame the page
	/// produced during a reconnect is not dropped by the reload that follows.
	@Test("the engine drains the outbox before it reloads")
	func engineDrainsBeforeReloading() throws {
		let engine = WebUIAssets.engine
		guard let upgrade = engine.range(of: "msg.type === 'upgrade'") else {
			Issue.record("the engine has no upgrade handler")
			return
		}
		guard let reload = engine.range(of: "location.reload()", range: upgrade.upperBound..<engine.endIndex) else {
			Issue.record("the upgrade handler never reloads")
			return
		}
		let handler = engine[upgrade.lowerBound..<reload.upperBound]
		let flush = try #require(handler.range(of: "flush(messageQueue)"))
		let flushBinary = try #require(handler.range(of: "flush(binaryQueue, 1)"))
		#expect(flush.upperBound < flushBinary.lowerBound, "the text queue drains before the binary queue")
		#expect(flushBinary.upperBound < handler.range(of: "location.reload()")!.lowerBound)
	}

	/// the hello is the connection's first frame, and it is omitted entirely for
	/// a page with no stamp — the engine's own bytes say so.
	@Test("the engine sends the stamp in the connection hello")
	func engineSendsTheHello() throws {
		let engine = WebUIAssets.engine
		let open = try #require(engine.range(of: "ws.onopen = function ()"))
		let ping = try #require(engine.range(of: "startPing();", range: open.upperBound..<engine.endIndex))
		let hello = try #require(engine.range(of: "type: 'hello', buildStamp: config.buildStamp"))
		#expect(open.upperBound < hello.lowerBound, "the hello is sent from the socket's open handler")
		#expect(hello.upperBound < ping.lowerBound, "and before the ping timer is armed")
		let line = engine[engine.lineRange(for: hello).lowerBound..<engine.lineRange(for: hello).upperBound]
		#expect(line.contains("if (config.buildStamp)"), "the frame is gated on the stamp: a page without one sends no hello")
	}

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: Self.packageRoot.appendingPathComponent(path), encoding: .utf8)
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}
}

// MARK: - the handshake over a real socket

#if !os(Linux)
@Suite("build stamp socket", .serialized)
struct BuildStampSocketTests {

	/// one listener with a stamp, and the port it bound.
	private static func serving(stamp: String) async throws -> (group: ServiceGroup, task: Task<Void, Error>, port: Int) {
		let port = try await hostFreePort(base: 53_000)
		let server = WebUIServer(
			router: Router { },
			// the socket probes a tokenless 1.x page (hello + ping); this suite
			// is about the build stamp, so token enforcement is opted out.
			config: WebUIServerConfig(port: port, requireRenderToken: false),
			buildStamp: stamp
		)
		let group = ServiceGroup(services: [WebUIServerService(server: server)])
		let task = Task { try await group.run() }
		try await hostWaitForListening(port: port)
		return (group, task, port)
	}

	@Test("a matching hello is answered with nothing at all")
	func matchingHelloIsSilent() async throws {
		let stamp = "aaaaaaaaaaaa"
		let (group, task, port) = try await Self.serving(stamp: stamp)
		let socket = try HostSocket(port: port, cookie: "")
		defer { socket.cancel() }
		try await socket.send("{\"type\":\"hello\",\"buildStamp\":\"\(stamp)\"}")
		// the ping is the probe: if an upgrade frame had been sent, it would be
		// the next frame instead of the pong.
		try await socket.send("{\"type\":\"ping\"}")
		let first = try await socket.receiveText()
		#expect(first.contains("\"pong\""), "a current tab receives the pong and no upgrade, got \(first)")

		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the group to stop") { try await task.value }
	}

	@Test("a stale hello gets exactly one upgrade frame")
	func staleHelloGetsOneUpgrade() async throws {
		let stamp = "bbbbbbbbbbbb"
		let (group, task, port) = try await Self.serving(stamp: stamp)
		let socket = try HostSocket(port: port, cookie: "")
		defer { socket.cancel() }
		try await socket.send("{\"type\":\"hello\",\"buildStamp\":\"ffffffffffff\"}")
		let first = try await socket.receiveText()
		#expect(first.contains("\"upgrade\""), "a stale tab is told to upgrade, got \(first)")
		#expect(first.contains(stamp), "and told which build is live, got \(first)")
		// exactly one: the next frame the socket draws is the ping's pong.
		try await socket.send("{\"type\":\"ping\"}")
		let second = try await socket.receiveText()
		#expect(second.contains("\"pong\""), "only one upgrade frame is sent, got \(second)")

		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the group to stop") { try await task.value }
	}

	@Test("a server without a stamp answers no hello")
	func noStampMeansNoHandshake() async throws {
		let port = try await hostFreePort(base: 53_200)
		// tokenless ping probe: this suite is about the missing build stamp, so
		// token enforcement is opted out explicitly.
		let server = WebUIServer(
			router: Router { },
			config: WebUIServerConfig(port: port, requireRenderToken: false)
		)
		let group = ServiceGroup(services: [WebUIServerService(server: server)])
		let task = Task { try await group.run() }
		try await hostWaitForListening(port: port)
		let socket = try HostSocket(port: port, cookie: "")
		defer { socket.cancel() }
		try await socket.send("{\"type\":\"hello\",\"buildStamp\":\"ffffffffffff\"}")
		try await socket.send("{\"type\":\"ping\"}")
		let first = try await socket.receiveText()
		#expect(first.contains("\"pong\""), "a 1.x host keeps serving byte-identical behaviour, got \(first)")

		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the group to stop") { try await task.value }
	}
}
#endif

// MARK: - the service group lifecycle

@Suite("webapp lifecycle", .serialized)
struct WebAppLifecycleTests {

	@Test("main()'s service group starts and stops cleanly under cancellation")
	func groupStopsUnderCancellation() async throws {
		let port = try await hostFreePort(base: 53_400)
		let app = ProbeApp(port: port)
		let running = Task { try await app.run() }
		try await hostWaitForListening(port: port)

		// a page, so the stop has a served render behind it.
		let page = try await hostGet("/", port: port, cookie: nil)
		#expect(page.status == 200)

		running.cancel()
		try await hostRun(bounded: .seconds(15), "the app's group to finish shutting down") {
			try await running.value
		}
		// no orphan: the listener is gone from the outside.
		try await hostAssertClosed(port: port)
	}
}
