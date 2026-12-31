import Foundation
import Logging
import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem
import WebUIServer

// MARK: - the vended framework islands (designer/assets/islands/)
//
// the framework ships the stripped chart island inside the package
// (`designer/assets/islands/webui-chart.wasm.gz`, embedded into `FrameworkIslands`
// at host build time — no wasm sdk). these tests drive the served routes over a
// real socket: a default `WebUIServerConfig` (zero `assets:` registered) answers
// the content-addressed hashed path and the stable alias, a host asset wins over
// the vended copy, `includeFrameworkIslands: false` turns the table off, and a
// `WebUIDocument` that mounts the chart folds the hashed path into `webui-config`.

@Suite("framework islands", .serialized)
struct FrameworkIslandsServingTests {

	private static let immutable = "public, max-age=31536000, immutable"

	// MARK: - the embedded table

	@Test("the vended chart island is the 663,773 B v2 artifact under its 670,500 B ceiling")
	func vendedChartAssetShape() {
		let chart = FrameworkIslands.chart
		#expect(chart.name == "chart")
		#expect(chart.sha8 == "b104b549")
		#expect(chart.schemaVersion == 2)
		#expect(chart.hashedPath == "/__assets/webui-chart.b104b549.wasm")
		#expect(chart.aliasPath == "/__assets/webui-chart.wasm")
		#expect(chart.bytes.count == 663_773)
		#expect(chart.bytes.count <= 670_500)
		#expect(
			SHA256Digest.hex(chart.bytes)
				== "b104b549309869950a6da33e944947cddf82854935ce379feb46e40062054166"
		)
		// the gzip twin is the deterministic `gzip -n -9` output recorded in the manifest.
		#expect(chart.gzip?.count == 254_268)
		#expect(
			SHA256Digest.hex(chart.gzip ?? [])
				== "7f136bdb2824d3a5e69fbe811e7fd6edef2c93df9e04c8583996c388c0abdcbf"
		)
		#expect(FrameworkIslands.urls["chart"] == chart.hashedPath)
		#expect(FrameworkIslands.all.map(\.name) == ["chart"])
	}

	// MARK: - served routes

	@Test("a default config serves the hashed path: immutable, negotiated, strong ETag")
	func hashedPathServesImmutableWasm() async throws {
		try await withFrameworkServer { port in
			let chart = FrameworkIslands.chart
			let identity = try await fetch(port: port, path: chart.hashedPath)
			#expect(identity.status == 200)
			#expect(identity.header("Content-Type") == "application/wasm")
			#expect(identity.header("Cache-Control") == Self.immutable)
			#expect(identity.header("Content-Encoding") == nil)
			#expect(identity.body == chart.bytes)
			let etag = try #require(identity.header("ETag"))
			#expect(etag.hasPrefix("\"") && etag.hasSuffix("\""), "a strong ETag: \(etag)")
			#expect(!etag.hasPrefix("W/"), "a strong ETag, never weak: \(etag)")
			#expect(identity.header("Vary") == "Accept-Encoding")

			// gzip negotiated when the client asks for it: the vended twin, its own tag.
			if let gzip = chart.gzip {
				let compressed = try await fetch(port: port, path: chart.hashedPath, acceptEncoding: "gzip")
				#expect(compressed.status == 200)
				#expect(compressed.header("Content-Encoding") == "gzip")
				#expect(compressed.header("Vary") == "Accept-Encoding")
				#expect(compressed.body == gzip)
				let gzipTag = try #require(compressed.header("ETag"))
				#expect(gzipTag != etag, "one strong validator per representation")
			}

			// brotli wins over gzip when the client accepts both.
			if let brotli = chart.brotli {
				let preferred = try await fetch(port: port, path: chart.hashedPath, acceptEncoding: "gzip, br")
				#expect(preferred.status == 200)
				#expect(preferred.header("Content-Encoding") == "br")
				#expect(preferred.body == brotli)
			}

			// a conditional request validates the chosen representation.
			let revalidated = try await RawWireClient.send(
				port: port,
				path: chart.hashedPath,
				headers: [("Accept-Encoding", "identity"), ("If-None-Match", etag)]
			)
			#expect(revalidated.status == 304)
		}
	}

	@Test("the stable alias answers 200 application/wasm with no-store")
	func aliasPathServesNoStoreWasm() async throws {
		try await withFrameworkServer { port in
			let chart = FrameworkIslands.chart
			let alias = try await fetch(port: port, path: chart.aliasPath)
			#expect(alias.status == 200)
			#expect(alias.header("Content-Type") == "application/wasm")
			#expect(alias.header("Cache-Control") == "no-store")
			#expect(alias.body == chart.bytes)
			#expect(chart.aliasPath == "/__assets/webui-chart.wasm")
		}
	}

	@Test("a host asset for the alias path overrides the framework-vended copy")
	func hostAssetOverridesVendedCopy() async throws {
		let hostBytes = Array("host-owned-chart-wasm".utf8)
		try await withFrameworkServer(assets: [
			WebUIAsset(
				path: "/__assets/webui-chart.wasm",
				bytes: hostBytes,
				contentType: "application/wasm"
			)
		]) { port in
			let alias = try await fetch(port: port, path: "/__assets/webui-chart.wasm")
			#expect(alias.status == 200)
			#expect(alias.body == hostBytes, "hostAssets must win over frameworkIslands")
			// the host registered only the alias: the content-addressed row is still vended.
			let hashed = try await fetch(port: port, path: FrameworkIslands.chart.hashedPath)
			#expect(hashed.status == 200)
			#expect(hashed.body == FrameworkIslands.chart.bytes)
		}
	}

	@Test("includeFrameworkIslands false leaves both vended paths at 404")
	func includeFrameworkIslandsFalseReturns404() async throws {
		try await withFrameworkServer(includeFrameworkIslands: false) { port in
			let hashed = try await fetch(port: port, path: FrameworkIslands.chart.hashedPath)
			#expect(hashed.status == 404)
			let alias = try await fetch(port: port, path: FrameworkIslands.chart.aliasPath)
			#expect(alias.status == 404)
		}
	}

	// MARK: - the document fold

	@Test("a document mounting the chart island folds the hashed path into webui-config")
	func documentMountFoldsHashedPath() throws {
		let html = WebUIDocument(title: "chart", body: {
			IslandView(ChartIslandStandIn.self, input: "{}")
		}).markup.html
		let config = try #require(Self.webUIConfig(from: html))
		#expect(config.contains("\"capabilities\":[\"chart\"]"))
		#expect(
			config.contains("\"islandURLs\":{\"chart\":\"\(FrameworkIslands.chart.hashedPath)\"}"),
			"the vended hashed path folds into webui-config: \(config)"
		)
		#expect(!config.contains("\"islandURLs\":{\"chart\":\"/__assets/webui-chart.wasm\"}"))
	}

	@Test("an explicit islandURLs table wins over the vended fold")
	func explicitIslandURLsWin() throws {
		let explicit = "/cdn/webui-chart.wasm"
		let html = WebUIDocument(
			title: "chart",
			runtimeConfig: RuntimeConfig(islandURLs: ["chart": explicit]),
			body: { IslandView(ChartIslandStandIn.self, input: "{}") }
		).markup.html
		let config = try #require(Self.webUIConfig(from: html))
		#expect(config.contains("\"islandURLs\":{\"chart\":\"\(explicit)\"}"))
		#expect(!config.contains(FrameworkIslands.chart.hashedPath))
	}

	// MARK: - helpers

	/// the `webui-config` meta content — what the engine reads.
	private static func webUIConfig(from html: String) -> String? {
		guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
		      let end = html[start...].range(of: #"">"#) else { return nil }
		return String(html[start..<end.lowerBound])
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "&lt;", with: "<")
			.replacingOccurrences(of: "&gt;", with: ">")
			.replacingOccurrences(of: "&amp;", with: "&")
	}

	private func fetch(
		port: Int,
		path: String,
		acceptEncoding: String? = nil
	) async throws -> RawWireReply {
		var headers: [(String, String)] = []
		if let acceptEncoding {
			headers.append(("Accept-Encoding", acceptEncoding))
		} else {
			headers.append(("Accept-Encoding", "identity"))
		}
		return try await RawWireClient.send(port: port, path: path, headers: headers)
	}

	private func withFrameworkServer(
		assets: [WebUIAsset] = [],
		includeFrameworkIslands: Bool = true,
		_ body: @Sendable (Int) async throws -> Void
	) async throws {
		let port = try await hostFreePort()
		let config = WebUIServerConfig(
			host: "127.0.0.1",
			port: port,
			assets: assets,
			includeFrameworkIslands: includeFrameworkIslands
		)
		let router = Router {
			Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
		}
		let server = WebUIServer(
			router: router,
			config: config,
			logger: Logger(label: "framework.islands") { _ in SwiftLogNoOpLogHandler() }
		)
		let task = Task { try await server.start() }
		do {
			try await hostWaitForListening(port: port)
			try await body(port)
			await server.stop()
			task.cancel()
			_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}
	}
}

// MARK: - the chart stand-in

/// a stand-in for `ChartIsland`: the chart capability's grant name is `chart`, and
/// this target does not link `WebUIChartSpec`. mounting any island named `chart`
/// through `IslandView` folds the vended chart url the same way the real island does.
private enum ChartIslandStandIn: Island {
	static let name = "chart"

	static var resizes: Bool { true }

	static func body(_ input: String, width: Int?) -> ViewNode {
		Text("chart").viewNode
	}
}
