import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization
import Testing
import WebUI
@testable import WebUIServer

// MARK: - dev watch + release gate (N4b)
//
// the four contracts this slice adds, each proven at the layer that ships it:
//
// 1. the dev reload door: no route for a production config, a loopback-only
//    `POST` with the watcher's header for a dev one, answered `204` and
//    broadcast to every connected page;
// 2. the dev island directory: a rebuilt artifact is served under both the
//    alias and the content-addressed island URL;
// 3. the dev HUD handles `dev-reload` on the engine's existing message channel
//    and fits its pin (a production page still ships `0 B` of it);
// 4. the two `dev`/`gate` subcommand contracts — the island selection and the
//    release ladder — as pins on the shipped plugin text.
//
// why (4) is a text pin and not a unit test: a command plugin's module cannot
// be imported by a test target (SwiftPM refuses a plugin → library dependency,
// so a test could only ever compile a *copy* of the plugin's parser). the
// executable check for both is the verb itself, which the slice's gate runs:
// `plugin dev watch --dry-run --islands …` prints the resolved selection (and
// exits non-zero on an unknown product), and `plugin gate release --dry-run`
// prints the ladder. these pins catch the drift a dry run cannot: a reordered
// rung or a softened rejection message in the file that ships.

// MARK: - probes

enum DevxProbeError: Error, CustomStringConvertible {
	case timedOut(String)
	case noFreePort(Int)

	var description: String {
		switch self {
		case .timedOut(let step): return "timed out waiting for \(step)"
		case .noFreePort(let base): return "no free port in the \(base) band"
		}
	}
}

/// poll `condition` until it holds, or fail the step by name.
func devxPoll(
	_ step: String,
	seconds: Int = 5,
	_ condition: () async throws -> Bool
) async throws {
	let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
	while ContinuousClock.now < deadline {
		if try await condition() { return }
		try await Task.sleep(for: .milliseconds(10))
	}
	throw DevxProbeError.timedOut(step)
}

/// a port nothing answers on, in this suite's own band (56 000 + offset).
///
/// the bands are partitioned across suites (52 000 host table, 53 100 host,
/// 53 400 cross-origin, 54 000 refresh, 55 000 binary) precisely because two
/// suites that pick the same "free" port race before either binds.
func devxFreePort(base: Int = 56_000) async throws -> Int {
	func inUse(_ port: Int) async -> Bool {
		guard let url = URL(string: "http://127.0.0.1:\(port)/") else { return false }
		var request = URLRequest(url: url)
		request.timeoutInterval = 0.25
		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }
		return (try? await session.data(for: request)) != nil
	}
	for offset in 0..<24 {
		let port = base + offset * 7
		if await inUse(port) == false { return port }
	}
	throw DevxProbeError.noFreePort(base)
}

/// the frames a probe socket received, shared with the channel handler.
final class DevxInbox: Sendable {
	private let bytes = Mutex<[UInt8]>([])
	func append(_ chunk: [UInt8]) { bytes.withLock { $0.append(contentsOf: chunk) } }
	var snapshot: [UInt8] { bytes.withLock { $0 } }
}

final class DevxSink: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = ByteBuffer
	let inbox: DevxInbox

	init(inbox: DevxInbox) { self.inbox = inbox }

	func channelRead(context: ChannelHandlerContext, data: NIOAny) {
		let buffer = Self.unwrapInboundIn(data)
		inbox.append(Array(buffer.readableBytesView))
	}
}

/// a raw websocket client: it writes the upgrade the way a browser does and
/// reads the frames the server writes back. `URLSessionWebSocketTask` cannot
/// say what one frame is, which is exactly what these tests assert.
final class DevxProbe: Sendable {
	private let group: MultiThreadedEventLoopGroup
	private let channel: any Channel
	private let inbox = DevxInbox()

	private init(group: MultiThreadedEventLoopGroup, channel: any Channel) {
		self.group = group
		self.channel = channel
	}

	static func connect(port: Int) async throws -> DevxProbe {
		let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
		let channel: any Channel
		do {
			channel = try await ClientBootstrap(group: group)
				.channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
				.connect(host: "127.0.0.1", port: port)
				.get()
		} catch {
			try await group.shutdownGracefully()
			throw error
		}
		let probe = DevxProbe(group: group, channel: channel)
		try await channel.pipeline.addHandler(DevxSink(inbox: probe.inbox)).get()
		return probe
	}

	func write(_ bytes: [UInt8]) async throws {
		var buffer = channel.allocator.buffer(capacity: bytes.count)
		buffer.writeBytes(bytes)
		try await channel.writeAndFlush(buffer).get()
	}

	/// send the upgrade request and wait for its response head.
	func upgrade(port: Int) async throws -> String {
		let request = [
			"GET /ws HTTP/1.1",
			"Host: 127.0.0.1:\(port)",
			"Upgrade: websocket",
			"Connection: Upgrade",
			"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
			"Sec-WebSocket-Version: 13",
			"",
			"",
		].joined(separator: "\r\n")
		try await write(Array(request.utf8))
		var end = -1
		try await devxPoll("the upgrade response") {
			end = Self.headEnd(in: self.inbox.snapshot)
			return end >= 0
		}
		return String(decoding: inbox.snapshot[..<end], as: UTF8.self)
	}

	/// the first text frame the server wrote after the upgrade head, or nil.
	func firstTextFrame(seconds: Int = 5) async throws -> String? {
		var text: String?
		do {
			try await devxPoll("a text frame", seconds: seconds) {
				guard let frame = Self.serverFrame(in: self.inbox.snapshot) else { return false }
				guard frame.opcode == 0x1 else { return false }
				text = String(decoding: frame.payload, as: UTF8.self)
				return true
			}
		} catch {
			return nil
		}
		return text
	}

	func shut() async {
		try? await channel.close().get()
		try? await group.shutdownGracefully()
	}

	static func headEnd(in bytes: [UInt8]) -> Int {
		let delimiter: [UInt8] = [0x0d, 0x0a, 0x0d, 0x0a]
		guard bytes.count >= delimiter.count else { return -1 }
		let last = bytes.count - delimiter.count
		for index in 0...last where Array(bytes[index..<(index + delimiter.count)]) == delimiter {
			return index + delimiter.count
		}
		return -1
	}

	static func serverFrame(in bytes: [UInt8]) -> (opcode: UInt8, payload: [UInt8])? {
		let end = headEnd(in: bytes)
		guard end >= 0, bytes.count >= end + 2 else { return nil }
		let opcode = bytes[end] & 0x0f
		let masked = (bytes[end + 1] & 0x80) != 0
		var length = Int(bytes[end + 1] & 0x7f)
		var cursor = end + 2
		if length == 126 {
			guard bytes.count >= cursor + 2 else { return nil }
			length = Int(bytes[cursor]) << 8 | Int(bytes[cursor + 1])
			cursor += 2
		} else if length == 127 {
			guard bytes.count >= cursor + 8 else { return nil }
			length = 0
			for index in cursor..<(cursor + 8) { length = length << 8 | Int(bytes[index]) }
			cursor += 8
		}
		if masked {
			guard bytes.count >= cursor + 4 else { return nil }
			cursor += 4
		}
		guard bytes.count >= cursor + length else { return nil }
		return (opcode, Array(bytes[cursor..<(cursor + length)]))
	}
}

// MARK: - server harness

/// boot a real server on a free port in this suite's band, hand it the port,
/// then stop it and prove the listener is gone.
func withDevxServer(
	devReload: Bool,
	_ body: (Int, WebUIServer) async throws -> Void
) async throws {
	let port = try await devxFreePort()
	let logger = Logger(label: "webui.devx.tests")
	let config = WebUIServerConfig(host: "127.0.0.1", port: port, devReload: devReload)
	let server = WebUIServer(
		router: Router { Route.get("/") { _ in HTTPResponse(body: .text("ok")) } },
		config: config,
		logger: logger
	)
	let task = Task { try await server.start() }
	// wait until the listener answers: a 404 from the router is still an answer.
	try await devxPoll("the server to start", seconds: 10) {
		guard let url = URL(string: "http://127.0.0.1:\(port)/") else { return false }
		var request = URLRequest(url: url)
		request.timeoutInterval = 0.5
		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }
		return (try? await session.data(for: request)) != nil
	}
	do {
		try await body(port, server)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
}

/// POST the dev reload door, with the header the watcher sends (or without it,
/// for the refusal case). returns the status and body text.
func devxPostReload(port: Int, header: Bool) async -> (status: Int, body: String) {
	guard let url = URL(string: "http://127.0.0.1:\(port)\(DevReloadDoor.path)") else { return (0, "") }
	var request = URLRequest(url: url)
	request.httpMethod = "POST"
	request.timeoutInterval = 5
	if header { request.setValue("1", forHTTPHeaderField: DevReloadDoor.header) }
	request.setValue("0", forHTTPHeaderField: "Content-Length")
	request.httpBody = Data()
	let session = URLSession(configuration: .ephemeral)
	defer { session.invalidateAndCancel() }
	guard let (data, response) = try? await session.data(for: request),
		let http = response as? HTTPURLResponse
	else { return (0, "") }
	return (http.statusCode, String(decoding: data, as: UTF8.self))
}

// MARK: - the suite

@Suite("dev watch and release gate", .serialized)
struct DevWatchAndReleaseGateTests {

	// MARK: the reload door's guard

	@Test("the door is absent for a production config, refused without the header or off loopback, accepted when both hold")
	func doorVerdicts() {
		// a production config: every request is the router's, whatever it carries.
		#expect(
			DevReloadDoor.verdict(
				devReload: false, method: .post, path: DevReloadDoor.path, header: "1", isLoopback: true
			) == .absent
		)
		// a different method or path is not the door either.
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .get, path: DevReloadDoor.path, header: "1", isLoopback: true
			) == .absent
		)
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .post, path: "/elsewhere", header: "1", isLoopback: true
			) == .absent
		)
		// the door, with the guard missing on either side: refused.
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .post, path: DevReloadDoor.path, header: nil, isLoopback: true
			) == .refused
		)
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .post, path: DevReloadDoor.path, header: "0", isLoopback: true
			) == .refused
		)
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .post, path: DevReloadDoor.path, header: "1", isLoopback: false
			) == .refused
		)
		// and admitted only with both.
		#expect(
			DevReloadDoor.verdict(
				devReload: true, method: .post, path: DevReloadDoor.path, header: "1", isLoopback: true
			) == .accepted
		)
		// the frame is the shape the engine's dispatcher parses.
		#expect(DevReloadDoor.frame == "{\"type\":\"dev-reload\"}")
	}

	// MARK: the route, on a real socket

	@Test("a production server has no route: the door's POST is the router's 404")
	func productionServerHasNoDoor() async throws {
		try await withDevxServer(devReload: false) { port, _ in
			let (status, _) = await devxPostReload(port: port, header: true)
			#expect(status == 404)
		}
	}

	@Test("a dev server answers 204 and broadcasts the reload frame to a connected socket")
	func acceptedPostBroadcasts() async throws {
		try await withDevxServer(devReload: true) { port, _ in
			try await withDevxProbe(port: port) { probe in
				let head = try await probe.upgrade(port: port)
				#expect(head.contains("101"))

				let (status, _) = await devxPostReload(port: port, header: true)
				#expect(status == 204)

				let frame = try await probe.firstTextFrame()
				#expect(frame == DevReloadDoor.frame)
			}
		}
	}

	@Test("a dev server refuses the POST without the watcher's header, and broadcasts nothing")
	func postWithoutHeaderIsRefused() async throws {
		try await withDevxServer(devReload: true) { port, _ in
			try await withDevxProbe(port: port) { probe in
				_ = try await probe.upgrade(port: port)
				let (status, _) = await devxPostReload(port: port, header: false)
				#expect(status == 403)
				let frame = try await probe.firstTextFrame(seconds: 1)
				#expect(frame == nil)
			}
		}
	}

	// MARK: the island artifact door

	@Test("the island door resolves the alias and the hashed route to one rebuilt file, and refuses anything else")
	func devIslandDirectory() throws {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("devx-islands-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let bytes: [UInt8] = [0x00, 0x61, 0x73, 0x6d, 0xff, 0x10]
		try Data(bytes).write(to: directory.appendingPathComponent("webui-chart.wasm"))

		let alias = DevIslandDirectory.assetName(path: "/__assets/webui-chart.wasm")
		let hashed = DevIslandDirectory.assetName(path: "/__assets/webui-chart.0a1b2c3d.wasm")
		#expect(alias == "webui-chart")
		#expect(hashed == "webui-chart")
		#expect(DevIslandDirectory.artifact(directory: directory.path, path: "/__assets/webui-chart.wasm") == bytes)
		#expect(DevIslandDirectory.artifact(directory: directory.path, path: "/__assets/webui-chart.0a1b2c3d.wasm") == bytes)

		// not the door's to answer: other paths, other extensions, traversal,
		// and a name the page could not have asked for.
		#expect(DevIslandDirectory.assetName(path: "/__assets/css") == nil)
		#expect(DevIslandDirectory.assetName(path: "/__assets/webui-chart.css") == nil)
		#expect(DevIslandDirectory.assetName(path: "/__assets/../secret.wasm") == nil)
		#expect(DevIslandDirectory.assetName(path: "/__assets/WebUI-Chart.wasm") == nil)
		#expect(DevIslandDirectory.assetName(path: "/ui/webui-chart.wasm") == nil)
		// an absent artifact is nil, so the embedded table answers unchanged.
		#expect(DevIslandDirectory.artifact(directory: directory.path, path: "/__assets/webui-canva-workspace.wasm") == nil)
		#expect(DevIslandDirectory.artifact(directory: directory.path, path: "/__assets/css") == nil)
	}

	// MARK: the shipped JS

	@Test("the dev hud handles dev-reload on the engine's forwarded message event, inside its pin")
	func hudReloadHandler() throws {
		let hud = try String(contentsOf: devxAsset("webui-dev-hud.js"), encoding: .utf8)
		#expect(hud.contains("addEventListener('dev-reload'"))
		#expect(hud.contains("location.reload()"))
		// the HUD ships only to a page whose runtime config set `devHUD`; the pin
		// is the ceiling the aggregate's 360,900 leaves it (see the budget gate).
		#expect(hud.utf8.count <= DevxPins.devHUD)
		#expect(!hud.contains("/*"))
		#expect(!hud.contains("//"))
	}

	@Test("the kernel re-emits an unknown message type on document under its own type, comment-free")
	func engineForwardsUnknown() throws {
		// the minified single kernel input is the served engine; the flat
		// legacy file is not read here.
		let engine = WebUIAssets.kernel
		// the default arm of the dispatcher is what carries `dev-reload`: the
		// frame's `type` becomes the DOM event name, on the engine's existing
		// document channel — no second socket, and no per-type engine case.
		#expect(engine.contains("dispatchEvent(msg.type,msg)"))
		#expect(engine.contains("default:"))
		#expect(engine.utf8.count <= DevxPins.engine)
		#expect(!engine.contains("/*"))
	}

	@Test("the seven JS surfaces stay inside the whole-js aggregate the charter pins")
	func aggregateStaysInsideItsRatchet() throws {
		// the seven surfaces are the minified kernel input, the anchor fallback,
		// shell, worker, surface, link and dev-hud. WA-21 (WA-HR3 M1) made the aggregate
		// the whole-js fold — surfaces + live client modules + passkeys + installer —
		// so the seven surfaces are a strict subset of the ceiling.
		let surfaces = [
			WebUIAssets.kernel, WebUIAssets.anchorFallback, WebUIAssets.shell, WebUIAssets.worker,
			WebUIAssets.surface, WebUIAssets.link, WebUIAssets.devHUD,
		]
		let total = surfaces.reduce(0) { $0 + $1.utf8.count }
		#expect(total <= DevxPins.jsAggregate, "the seven JS surfaces measured \(total) raw bytes")
		#expect(DevxPins.jsAggregate == 304_500)
		#expect(DevxPins.jsAggregateGzip == 85_600)
		let plugin = try devxPluginGroup("WebUIBudgetPlugin/WebUIBudgetPlugin.swift")
		#expect(plugin.contains("static let jsAggregateRaw = 306_700"))
		#expect(plugin.contains("static let jsAggregateGzip = 85_600"))
	}

	// MARK: the plugin contracts (pins — see the file header)

	@Test("contract pin: dev watch --islands accepts none/all/list and rejects a product the package does not ship")
	func islandSelectionContract() throws {
		let source = try String(contentsOf: devxPlugin("WebUIDevPlugin/WebUIDevPlugin.swift"), encoding: .utf8)
		#expect(source.contains("extractOption(named: \"islands\")"))
		#expect(source.contains("text == \"none\""))
		#expect(source.contains("text == \"all\""))
		#expect(source.contains("unknown island product"))
		#expect(source.contains("filter { $0.hasSuffix(\"Island\") }"))
		// the nested build the selection drives: its own scratch, the wasm-island
		// verb, and `--no-strip` so a dev trap still symbolizes.
		#expect(source.contains("--scratch-path"))
		#expect(source.contains("\"plugin\", \"wasm-island\""))
		#expect(source.contains("\"--no-strip\""))
	}

	@Test("contract pin: the release ladder runs its seven steps in order and ends with both smoke gates")
	func releaseLadderContract() throws {
		let source = try String(contentsOf: devxPlugin("WebUIGatePlugin/WebUIGatePlugin.swift"), encoding: .utf8)
		let wasm = try #require(source.range(of: "plugin\", \"wasm-island\", \"--all\""))
		let build = try #require(source.range(of: "\"build\", \"-c\", \"release\""))
		let budget = try #require(source.range(of: "\"plugin\", \"budget\""))
		let freeze = try #require(source.range(of: "\"--filter\", \"KernelFreezeTests\""))
		let probes = try #require(source.range(of: "check: \"probes\""))
		let smoke = try #require(source.range(of: "check: \"smoke\""))
		let fullstack = try #require(source.range(of: "check: \"fullstack-smoke\""))
		#expect(wasm.lowerBound < build.lowerBound)
		#expect(build.lowerBound < budget.lowerBound)
		#expect(budget.lowerBound < freeze.lowerBound)
		#expect(freeze.lowerBound < probes.lowerBound)
		#expect(probes.lowerBound < smoke.lowerBound)
		#expect(smoke.lowerBound < fullstack.lowerBound)
		// every command rung names its own scratch, and the runner stops on the
		// first non-zero status rather than continuing down the ladder.
		#expect(source.contains("release-gate"))
		#expect(source.contains("if status != 0 { break }"))
		#expect(source.contains("runner: (ReleaseStep) async -> Int32"))
		// WA-HR3 HIGH 2: the budget rung grades the scratch the ladder built with, and
		// runs strict; WA-22's freeze rung runs KernelFreezeTests in the same scratch.
		#expect(source.contains("\"plugin\", \"budget\", \"--build-root\", scratchPath, \"--strict\","))
		#expect(source.contains("\"test\", \"--package-path\", root.path, \"--scratch-path\", scratchPath,"))
		#expect(source.contains("\"--filter\", \"KernelFreezeTests\","))
		#expect(source.contains("label: \"kernel freeze\""))
		// the probe rung is in-process and runs the tree-only node probes; the debug-
		// binary probes stay outside the ladder (they would wait on the `.build` lock).
		#expect(source.contains("case \"probes\":"))
		#expect(source.contains("private func probeSuite(context: PluginContext) async -> Int32"))
		for probe in ["engine-load-smoke", "engine-shard-smoke", "morph-probe", "fragment-restore-probe",
		              "dialog-probe", "sanitizer-probe", "dom-apply-scope-probe", "keyboard-toast-probe",
		              "opfs-trim-probe", "shell-offline-probe", "runtime-bounds-probe"] {
			#expect(source.contains("\"\(probe)\""), "probe rung missing \(probe)")
		}
		#expect(!source.contains("WA-22 adds the freeze rung beside this one (a"))
		// WA-25: the WA-21 hook sentence is gone from the budget rung; the freeze rung
		// stands beside it as its own step and `IslandBudgetPluginPinsTests` pins that
		// step (no prose pin remains).
		#expect(!source.contains("WA-22 adds the freeze rung beside"))
	}
}

// MARK: - fixtures

enum DevxPins {
	/// the HUD's ceiling (`WebUIBudgetPlugin`'s `devHUD` row).
	static let devHUD = 11_500
	/// the kernel's ceiling (`WebUIBudgetPlugin`'s `kernel` row, once re-pinned).
	static let engine = 145_000
	/// the whole-js aggregate ratchet (`WebUIBudgetPlugin.jsAggregateRaw`): seven
	/// surfaces + seven live client modules + passkeys + the 508 B installer (WA-21),
	/// headroomPin 304,500 raw / 85,000 gzip / 74,700 brotli (WA-25 mirrors
	/// the plugin's constants).
	static let jsAggregate = 304_500
	/// the whole-js aggregate gzip ceiling (`WebUIBudgetPlugin.jsAggregateGzip`),
	/// added by D-B5-6: headroomPin(84,079) = 85,000.
	static let jsAggregateGzip = 85_600
}

/// a `designer/assets` file, resolved from the package root the test runner
/// starts in (`swift test` runs with the package directory as its cwd — the
/// same convention `AssetToolHarness` uses for `.build/out/Products`).
func devxAsset(_ name: String) -> URL {
	URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
		.appendingPathComponent("designer/assets")
		.appendingPathComponent(name)
}

/// a plugin source file, resolved the same way.
func devxPlugin(_ path: String) -> URL {
	URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
		.appendingPathComponent("Plugins")
		.appendingPathComponent(path)
}

/// a plugin module's whole source: the split monoliths are `Name.swift` plus `Name+*.swift`
/// siblings, so a monolith path reads its group in sorted filename order joined with a
/// newline; every other path reads one file.
func devxPluginGroup(_ path: String) throws -> String {
	let url = devxPlugin(path)
	let dir = url.deletingLastPathComponent()
	let base = url.deletingPathExtension().lastPathComponent
	let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
	let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
	if group.count > 1 {
		return try group
			.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
			.joined(separator: "\n")
	}
	return try String(contentsOf: url, encoding: .utf8)
}

/// run `body` with a probe socket connected to `port`, always shutting it down.
func withDevxProbe<T>(port: Int, _ body: (DevxProbe) async throws -> T) async throws -> T {
	let probe = try await DevxProbe.connect(port: port)
	do {
		let value = try await body(probe)
		await probe.shut()
		return value
	} catch {
		await probe.shut()
		throw error
	}
}
