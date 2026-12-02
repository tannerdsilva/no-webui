import Foundation
#if canImport(FoundationNetworking)
// swift-corelibs-foundation keeps URLSession/URLRequest/HTTPURLResponse in a
// separate module; without this the test target does not compile on linux.
import FoundationNetworking
#endif
import Testing
import WebUI
import WebUIDesignSystem
@testable import WebUIServer
import WebUISharedCore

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

	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
	process.arguments = [
		"-s", "-D", headerFile.path, "-o", "-",
		"-H", "Accept-Encoding: \(acceptEncoding)", url,
	]
	let pipe = Pipe()
	process.standardOutput = pipe
	try process.run()
	// drain before waiting, or a body larger than the pipe buffer deadlocks.
	let body = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	let headers = (try? String(contentsOf: headerFile, encoding: .utf8)) ?? ""
	return (headers, body)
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
	assets: [WebUIServerAsset],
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
	assets: [WebUIServerAsset],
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

/// probe upward for a port nothing is listening on.
func freePort(base: Int = 21000) async throws -> Int {
	for offset in 0..<20 {
		let port = base + offset * 11
		if (try? await get("http://127.0.0.1:\(port)/")) == nil {
			return port
		}
	}
	Issue.record("no free test port found")
	throw SeamTestError.notReady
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

func getData(_ url: String) async throws -> (Data, Int) {
	guard let urlValue = URL(string: url) else {
		Issue.record("bad url in getData: \(url)")
		return (Data(), 0)
	}
	var request = URLRequest(url: urlValue)
	request.timeoutInterval = 5
	let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
	return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

func post(_ url: String) async throws -> (Data, Int) {
	var request = URLRequest(url: URL(string: url)!)
	request.httpMethod = "POST"
	request.timeoutInterval = 5
	let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
	return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

enum SeamTestError: Error {
	case notReady
	case stillServing
}