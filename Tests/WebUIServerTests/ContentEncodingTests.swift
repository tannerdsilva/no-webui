import Foundation
import Logging
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer

// MARK: - content-coding negotiation over the wire
//
// D19 added a second pre-compressed variant to every shipped asset. two things
// are easy to get wrong and both are asserted here against a real server:
//
//   1. the *choice* — `br` before `gzip`, `q=0` as a refusal, an absent header
//      as identity — because a substring test (`contains("gzip")`) misreads
//      `gzip;q=0`;
//   2. the *bytes* — the served body is the precomputed variant, byte for byte,
//      not the source compressed at request time (the runtime has no compressor).
//
// the browser gate decodes the brotli stream (`designer/browser-smoke.mjs`); a
// swift test can only compare the octets, which is what it does.

@Suite("content-coding negotiation", .serialized)
struct ContentEncodingTests {

	// MARK: - the pure decision

	@Test("brotli wins a tie against gzip")
	func brotliPreferred() {
		let chosen = AcceptEncoding.preferred(from: "gzip, deflate, br", available: [.identity, .gzip, .brotli])
		#expect(chosen == .brotli)
	}

	@Test("an explicit q-value beats the server's preference")
	func qualityWins() {
		let chosen = AcceptEncoding.preferred(from: "br;q=0.5, gzip;q=1.0", available: [.identity, .gzip, .brotli])
		#expect(chosen == .gzip)
	}

	@Test("q=0 is a refusal, not a match")
	func zeroQualityRefused() {
		#expect(AcceptEncoding.preferred(from: "gzip;q=0", available: [.identity, .gzip, .brotli]) == .identity)
		#expect(AcceptEncoding.preferred(from: "br;q=0, gzip", available: [.identity, .gzip, .brotli]) == .gzip)
	}

	@Test("an absent or unparseable header means identity")
	func identityWithoutHeader() {
		#expect(AcceptEncoding.preferred(from: nil, available: [.identity, .gzip, .brotli]) == .identity)
		#expect(AcceptEncoding.preferred(from: "", available: [.identity, .gzip, .brotli]) == .identity)
	}

	@Test("the wildcard covers codings the client did not name")
	func wildcard() {
		#expect(AcceptEncoding.preferred(from: "*", available: [.identity, .gzip, .brotli]) == .brotli)
		#expect(AcceptEncoding.preferred(from: "identity", available: [.identity, .gzip, .brotli]) == .identity)
	}

	@Test("a coding the server does not hold is never chosen")
	func unavailableNeverChosen() {
		#expect(AcceptEncoding.preferred(from: "br, gzip", available: [.identity, .gzip]) == .gzip)
		#expect(AcceptEncoding.preferred(from: "br", available: [.identity]) == .identity)
	}

	// MARK: - the bytes on the wire

	@Test("the engine serves br, then gzip, then identity — each the precomputed bytes")
	func engineVariants() async throws {
		try await withAssetServer { port in
			let plain = try await fetch(port: port, path: "/ui/webui-engine.js", acceptEncoding: "identity")
			#expect(plain.status == 200)
			#expect(plain.header("Content-Encoding") == nil)
			#expect(plain.body == Data(WebUIAssets.kernel.utf8))

			let gz = try await fetch(port: port, path: "/ui/webui-engine.js", acceptEncoding: "gzip")
			#expect(gz.header("Content-Encoding") == "gzip")
			#expect(gz.body == Data(WebUIAssets.kernelGzip ?? []))
			#expect(gz.body.count < plain.body.count)

			let br = try await fetch(port: port, path: "/ui/webui-engine.js", acceptEncoding: "br, gzip")
			#expect(br.header("Content-Encoding") == "br")
			#expect(br.body == Data(WebUIAssets.kernelBrotli ?? []))
			#expect(br.body.count < gz.body.count)
			#expect(br.header("Vary")?.contains("Accept-Encoding") == true)

			// the variants are distinct representations, so they must not share a tag
			#expect(plain.header("ETag") != gz.header("ETag"))
			#expect(gz.header("ETag") != br.header("ETag"))
		}
	}

	@Test("the sheet and its pruned shards each negotiate br")
	func sheetVariants() async throws {
		let shard = try #require(DesignSystemAssets.shards.first { $0.name == "showcase" })
		try await withAssetServer { port in
			let full = try await fetch(port: port, path: DesignSystemAssets.fullSheet.url, acceptEncoding: "br")
			#expect(full.status == 200)
			#expect(full.header("Content-Encoding") == "br")
			#expect(full.body == Data(WebUIAssets.cssBrotli ?? []))

			let pruned = try await fetch(port: port, path: shard.url, acceptEncoding: "br")
			#expect(pruned.status == 200)
			#expect(pruned.header("Content-Encoding") == "br")
			#expect(pruned.body == (shard.brotli.map(Data.init) ?? Data()))
			#expect(pruned.body.count < full.body.count, "the pruned shard must be smaller than the full sheet")
			#expect(pruned.header("Cache-Control")?.contains("immutable") == true)
			#expect(pruned.header("Content-Type") == "text/css; charset=utf-8")

			// gzip still works on both
			let gz = try await fetch(port: port, path: shard.url, acceptEncoding: "gzip")
			#expect(gz.header("Content-Encoding") == "gzip")
			#expect(gz.body == (shard.gzip.map(Data.init) ?? Data()))
		}
	}

	@Test("an unknown sheet tag still serves the full sheet")
	func unknownTagFallsBack() async throws {
		// a url minted before the pruned shards existed must not 404: the fallback
		// is the full sheet.
		try await withAssetServer { port in
			let reply = try await fetch(port: port, path: "/__assets/css.deadbeef", acceptEncoding: "identity")
			#expect(reply.status == 200)
			#expect(reply.body == Data(WebUIAssets.cssMinified.utf8))
		}
	}

	@Test("a render-time declared shard is served on its content address")
	func declaredShardServes() async throws {
		// `.styleSharding(.automatic)` registers its shard under the content
		// address it links; the `/__assets/css.<tag>` route answers it.
		let url = DesignSystemAssets.stylesheetURL(declaring: ["card", "button", "route-probe-class"])
		let tag = String(url.dropFirst("/__assets/css.".count))
		let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
		#expect(sheet.url == url)
		try await withAssetServer { port in
			let reply = try await fetch(port: port, path: url, acceptEncoding: "identity")
			#expect(reply.status == 200)
			#expect(reply.body == Data(sheet.css.utf8))
			#expect(reply.header("Content-Type") == "text/css; charset=utf-8")
			#expect(reply.header("Cache-Control")?.contains("immutable") == true)
		}
	}
}

// MARK: - harness

private struct Reply {
	let status: Int
	let headers: [String: String]
	let body: Data

	func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// a server hosting only the framework's asset chain, on a free port.
private func withAssetServer<T: Sendable>(
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: 59_700)
	var config = WebUIServerConfig(host: "127.0.0.1", port: port)
	config.host = "127.0.0.1"
	config.port = port
	let router = Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
	}
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "d19.encoding") { _ in SwiftLogNoOpLogHandler() }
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

/// one request through ``RawWireClient``: the body is read off the socket
/// undecompressed and the header says which variant it is — the octets are
/// compared byte for byte against the precomputed variant, never a decoded body.
private func fetch(port: Int, path: String, acceptEncoding: String) async throws -> Reply {
	let reply = try await RawWireClient.send(
		port: port,
		path: path,
		headers: [("Accept-Encoding", acceptEncoding)]
	)
	return Reply(status: reply.status, headers: reply.fields, body: Data(reply.body))
}
