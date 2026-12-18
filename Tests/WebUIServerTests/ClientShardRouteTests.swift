import Foundation
import Logging
import Testing
import WebUI
import WebUIServer

// MARK: - the additive client-shard route
//
// `ClientAssets` mints a content-addressed per-page shard and `HTMLDocument`
// emits `<script src="/__assets/client.<tag>.js" data-webui-client></script>`
// ahead of the engine. this suite drives the served route over a real socket:
// a minted tag answers the shard bytes with the immutable policy, an unknown
// tag or a malformed path falls through to the router's 404, and the flat
// `/ui/webui-engine.js` row is unchanged.

@Suite("client shard route", .serialized)
struct ClientShardRouteTests {

	@Test("a minted shard tag answers the shard bytes, immutably, as javascript")
	func uploadShardServed() async throws {
		let shard = ClientAssets.shard(for: .upload)
		#expect(!shard.js.isEmpty)
		try await withShardServer { port in
			let reply = try clientFetch(port: port, path: shard.url)
			#expect(reply.status == 200)
			#expect(reply.header("Content-Type") == "text/javascript; charset=utf-8")
			#expect(reply.header("Cache-Control") == "public, max-age=31536000, immutable")
			#expect(reply.body == Data(shard.js.utf8))
		}
	}

	@Test("an unknown shard tag is a 404, never a fallback shard")
	func unknownTagIs404() async throws {
		try await withShardServer { port in
			let reply = try clientFetch(port: port, path: "/__assets/client.deadbeef.js")
			#expect(reply.status == 404)
		}
	}

	@Test("a prefix path without .js or with an empty tag is a 404")
	func malformedPathsAre404() async throws {
		let shard = ClientAssets.shard(for: .upload)
		try await withShardServer { port in
			let noExtension = try clientFetch(port: port, path: "/__assets/client.\(shard.tag)")
			#expect(noExtension.status == 404)
			let emptyTag = try clientFetch(port: port, path: "/__assets/client..js")
			#expect(emptyTag.status == 404)
		}
	}

	@Test("the flat /ui/webui-engine.js row still serves the embedded engine")
	func flatEngineRouteUnchanged() async throws {
		try await withShardServer { port in
			let reply = try clientFetch(port: port, path: "/ui/webui-engine.js")
			#expect(reply.status == 200)
			#expect(reply.header("Content-Type") == "text/javascript; charset=utf-8")
			#expect(reply.body == Data(WebUIAssets.engine.utf8))
		}
	}

	@Test("a multi-feature shard carries both module envelopes and is served byte-identically")
	func unionShardServed() async throws {
		let shard = ClientAssets.shard(for: [.upload, .anchor])
		#expect(shard.js.contains("window.WebUIEngineExtModules[\"upload\"]"))
		#expect(shard.js.contains("window.WebUIEngineExtModules[\"anchor\"]"))
		try await withShardServer { port in
			let reply = try clientFetch(port: port, path: shard.url)
			#expect(reply.status == 200)
			#expect(reply.header("Content-Type") == "text/javascript; charset=utf-8")
			#expect(reply.header("Cache-Control") == "public, max-age=31536000, immutable")
			#expect(reply.body == Data(shard.js.utf8))
		}
	}
}

// MARK: - harness

private struct ClientReply {
	let status: Int
	let headers: [String: String]
	let body: Data

	func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// a server hosting only the framework's asset chain, on a free port.
private func withShardServer<T: Sendable>(
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: 60_100)
	var config = WebUIServerConfig(host: "127.0.0.1", port: port)
	config.host = "127.0.0.1"
	config.port = port
	let router = Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
	}
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "client.shard.route") { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(port)
		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		return value
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
}

/// one GET through `/usr/bin/curl`, identity encoding.
private func clientFetch(port: Int, path: String) throws -> ClientReply {
	let directory = FileManager.default.temporaryDirectory
	let headerFile = directory.appendingPathComponent("shard-headers-\(UUID().uuidString)")
	let bodyFile = directory.appendingPathComponent("shard-body-\(UUID().uuidString)")
	defer {
		try? FileManager.default.removeItem(at: headerFile)
		try? FileManager.default.removeItem(at: bodyFile)
	}
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
	process.arguments = [
		"curl", "-s", "--max-time", "20",
		"-D", headerFile.path, "-o", bodyFile.path,
		"-w", "%{http_code}",
		"-H", "Accept-Encoding: identity",
		"http://127.0.0.1:\(port)\(path)",
	]
	process.standardOutput = Pipe()
	process.standardError = Pipe()
	try process.run()
	let statusText = String(
		decoding: (process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data(),
		as: UTF8.self
	)
	process.waitUntilExit()
	let status = Int(statusText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
	let headerText = (try? String(contentsOf: headerFile, encoding: .utf8)) ?? ""
	var headers: [String: String] = [:]
	for line in headerText.split(separator: "\r\n") {
		guard let colon = line.firstIndex(of: ":") else { continue }
		let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
		let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
		if name.hasPrefix("http/") { continue }
		headers[name] = value
	}
	return ClientReply(status: status, headers: headers, body: (try? Data(contentsOf: bodyFile)) ?? Data())
}
