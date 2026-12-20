import Foundation
import Logging
import Testing
import WebUI
import WebUIWire
import WebUIServer

// MARK: - offline shell precache manifest
//
// `GET /ui/webui-shell.js` is the service worker body with a content-hashed
// precache manifest substituted for the template's `__WEBUI_PRECACHE__` marker.
// this suite drives the served route over a real socket and pins the v3
// contract: the cache name is `webui-shell-v3-*`, the retired flat
// `webui-engine-ext.js` URL is absent from the manifest, the canonical kernel
// and its zero-duplication `/ui/webui-engine.js` alias are both precached with
// the same served-bytes hash, and every manifest hash matches the bytes the
// server actually answers for that URL.

@Suite("shell precache", .serialized)
struct ShellPrecacheTests {

	@Test("the served shell carries the v3 cache name, the v3 marker header and stale-v* cleanup")
	func servedShellV3() async throws {
		try await withShellServer { port in
			let shell = try await shellFetch(port: port, path: "/ui/webui-shell.js")
			#expect(shell.status == 200)
			#expect(shell.header("Content-Type") == "text/javascript; charset=utf-8")
			#expect(shell.header("Cache-Control") == "no-cache")
			let body = String(decoding: shell.body, as: UTF8.self)
			#expect(body.contains("webui-shell-v3-"))
			#expect(!body.contains("webui-shell-v2-"))
			#expect(body.contains("webui-sw-v3"))
			#expect(!body.contains("webui-sw-v2"))
			#expect(body.contains("indexOf('webui-shell-')"))
			#expect(!body.contains("__WEBUI_PRECACHE__"))
		}
	}

	@Test("the precache manifest names the kernel, its engine alias and anchor fallback, never the retired ext url")
	func manifestUrls() async throws {
		try await withShellServer { port in
			let entries = try await shellManifest(port: port)
			let urls = entries.map(\.url)
			#expect(urls.contains("/ui/webui-kernel.js"))
			#expect(urls.contains("/ui/webui-engine.js"))
			#expect(urls.contains("/ui/webui-anchor-fallback.js"))
			#expect(urls.contains("/ui/webui-abi-surface.js"))
			#expect(urls.contains("/ui/webui-abi-link.js"))
			#expect(urls.contains("/ui/webui-worker.js"))
			#expect(urls.contains("/__assets/css"))
			#expect(!urls.contains("/ui/webui-engine-ext.js"))
			#expect(!urls.contains("/ui/webui-abi-sync.js"))
			// the alias is a zero-duplication row: same bytes, same hash.
			let kernel = try #require(entries.first { $0.url == "/ui/webui-kernel.js" })
			let alias = try #require(entries.first { $0.url == "/ui/webui-engine.js" })
			#expect(kernel.hash == alias.hash)
			#expect(Set(urls).count == urls.count)
		}
	}

	@Test("every precache entry fetches 200 with a hash equal to the served bytes")
	func manifestHashesMatchServedBytes() async throws {
		try await withShellServer { port in
			let entries = try await shellManifest(port: port)
			#expect(!entries.isEmpty)
			for entry in entries {
				let reply = try await shellFetch(port: port, path: entry.url)
				#expect(reply.status == 200, "precache url must answer 200: \(entry.url)")
				let digest = SHA256Digest.hex(Array(reply.body))
				#expect(digest == entry.hash, "precache hash mismatch for \(entry.url)")
			}
			// the retired flat route is a 404, not a precache entry.
			let ext = try await shellFetch(port: port, path: "/ui/webui-engine-ext.js")
			#expect(ext.status == 404)
		}
	}
}

// MARK: - harness

private struct PrecacheEntry {
	let url: String
	let hash: String
}

private struct ShellReply {
	let status: Int
	let headers: [String: String]
	let body: Data

	func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// decode `var PRECACHE = [...];` out of the served shell body.
private func shellManifest(port: Int) async throws -> [PrecacheEntry] {
	let reply = try await shellFetch(port: port, path: "/ui/webui-shell.js")
	#expect(reply.status == 200)
	let body = String(decoding: reply.body, as: UTF8.self)
	let marker = "var PRECACHE="
	let start = try #require(body.range(of: marker)?.upperBound)
	let end = try #require(body[start...].firstIndex(of: ";"))
	let json = String(body[start..<end])
	let decoded = try JSONDecoder().decode([RawPrecache].self, from: Data(json.utf8))
	return decoded.map { PrecacheEntry(url: $0.u, hash: $0.h) }
}

private struct RawPrecache: Decodable {
	let u: String
	let h: String
}

private func withShellServer<T: Sendable>(
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: 60_200)
	var config = WebUIServerConfig(host: "127.0.0.1", port: port)
	config.host = "127.0.0.1"
	config.port = port
	let router = Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
	}
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "shell.precache") { _ in SwiftLogNoOpLogHandler() }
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

private func shellFetch(port: Int, path: String) async throws -> ShellReply {
	let reply = try await RawWireClient.send(
		port: port,
		path: path,
		headers: [("Accept-Encoding", "identity")]
	)
	return ShellReply(status: reply.status, headers: reply.fields, body: Data(reply.body))
}
