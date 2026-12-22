import Foundation
import Testing
import WebUI
import WebUIBuild
import WebUIServer
import RAW_sha256

// MARK: - fixtures

/// a throwaway package root holding one cross-built island, in exactly the shape
/// `plugin wasm-island` leaves behind: `<root>/.build/out/…/<Product>.wasm`, its gzip twin,
/// and `<root>/.build/wasm-islands/IslandsManifest.json`.
private struct IslandFixture {
	let root: URL
	let bytes: [UInt8]
	let gzipBytes: [UInt8]

	init(
		bytes: [UInt8] = Array("wasm-bytes".utf8),
		gzipBytes: [UInt8] = Array("gzip-bytes".utf8)
	) throws {
		self.bytes = bytes
		self.gzipBytes = gzipBytes
		root = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-islands-\(UUID().uuidString)")
		let artifacts = root.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
		try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
		try Data(bytes).write(to: artifacts.appendingPathComponent("WebUIChartIsland.wasm"))
		try Data(gzipBytes).write(to: artifacts.appendingPathComponent("WebUIChartIsland.wasm.gz"))
	}

	static let artifact = ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm"
	static let gzip = artifact + ".gz"

	var manifestURL: URL { root.appendingPathComponent(".build/wasm-islands/IslandsManifest.json") }
	var outputURL: URL { root.appendingPathComponent(".build/embedded/IslandAssets+Generated.swift") }

	/// write the manifest `plugin wasm-island` would have written for this fixture. the
	/// digests default to the bytes on disk; passing one overrides it (to prove the builder
	/// holds the artifact to the record). a schema-2 manifest always carries a `bundles`
	/// array (empty unless the test passes entries); a schema-1 manifest refuses one.
	func writeManifest(
		sha256: String? = nil,
		gzipSha256: String? = nil,
		artifact: String = IslandFixture.artifact,
		schema: Int = 1,
		declareBytes: Int? = nil,
		bundles: [[String: Any]]? = nil
	) throws {
		let entry: [String: Any] = [
			"name": "chart",
			"product": "WebUIChartIsland",
			"artifact": artifact,
			"bytes": declareBytes ?? bytes.count,
			"sha256": sha256 ?? hexSHA256(bytes),
			"gzip": IslandFixture.gzip,
			"gzipBytes": gzipBytes.count,
			"gzipSha256": gzipSha256 ?? hexSHA256(gzipBytes),
			"exports": ["_start", "memory", "webui_render_region"],
			"sdk": "swift-6.4.0-RELEASE_wasm-embedded",
			"stripped": true,
		]
		var root: [String: Any] = [
			"schema": schema,
			"sdk": "swift-6.4.0-RELEASE_wasm-embedded",
			"islands": [entry],
		]
		if schema >= 2 {
			root["bundles"] = bundles ?? []
		} else if let bundles {
			root["bundles"] = bundles
		}
		try FileManager.default.createDirectory(
			at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true
		)
		let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
		try data.write(to: manifestURL)
	}

	/// emit the table for this fixture and hand back the source plus the receipts.
	func emit() throws -> (source: String, receipts: [WebUIIslandAssetsBuilder.Emitted]) {
		let manifest = try IslandsManifest.load(from: manifestURL)
		let receipts = try WebUIIslandAssetsBuilder.embed(
			manifest: manifest, packageRoot: root, to: outputURL
		)
		let source = try String(contentsOf: outputURL, encoding: .utf8)
		return (source, receipts)
	}
}

/// lowercase hex sha-256, computed independently of the builder's own digest so the fixture
/// is not validated against itself.
private func hexSHA256(_ bytes: [UInt8]) -> String {
	var hasher = RAW_sha256.Hasher()
	bytes.withUnsafeBytes { buffer in
		hasher.update(buffer)
	}
	var digest = [UInt8](repeating: 0, count: 32)
	digest.withUnsafeMutableBytes { buffer in
		guard let base = buffer.baseAddress else { return }
		try? hasher.finish(into: base)
	}
	return digest.map { byte in
		let hex = String(byte, radix: 16)
		return hex.count == 1 ? "0" + hex : hex
	}.joined()
}

private func packageSource(_ path: String) throws -> String {
	try String(contentsOf: packageRootURL().appendingPathComponent(path), encoding: .utf8)
}

/// the manifest `plugin wasm-island --all` leaves in this checkout, when it has been run.
private var shippedManifestURL: URL {
	packageRootURL().appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
}

// MARK: - the generated table

@Suite("island asset embedding")
struct IslandAssetEmbeddingTests {

	@Test("the table mounts a content-addressed path per island and publishes it as the url map")
	func generatedTableNamesBothRoutes() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest()
		let (source, receipts) = try fixture.emit()
		let receipt = try #require(receipts.first)

		#expect(receipt.name == "chart")
		#expect(receipt.sha8 == String(hexSHA256(fixture.bytes).prefix(8)))
		#expect(receipt.sha8.count == 8)
		#expect(receipt.path == "/__assets/webui-chart.\(receipt.sha8).wasm")
		#expect(receipt.bytes == fixture.bytes.count)
		#expect(receipt.gzipBytes == fixture.gzipBytes.count)

		// the emitted source names the same route in the table and in the url map, so the
		// page and the server cannot disagree about the address.
		#expect(source.contains("path: \"\(receipt.path)\""))
		#expect(source.contains("\"chart\": \"\(receipt.path)\""))
		#expect(source.contains("public static let urls: [String: String]"))
		#expect(source.contains("public static let all: [WebUIAsset] = islands.flatMap { [$0.hashed, $0.alias] }"))
		// the alias is derived, not stored: one spelling, `/__assets/webui-<name>.wasm`.
		#expect(source.contains("public var aliasPath: String"))
	}

	@Test("the embedded payload and its gzip twin decode to the artifact's exact bytes")
	func embeddedPayloadRoundTrips() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest()
		let (source, _) = try fixture.emit()

		#expect(try base64Literal(named: "chartBytesBase64", in: source) == fixture.bytes)
		#expect(try base64Literal(named: "chartGzipBase64", in: source) == fixture.gzipBytes)
	}

	@Test("the hashed registration is immutable with the gzip twin; the alias is no-store")
	func cachePoliciesSplit() throws {
		let path = "/__assets/webui-chart.163e74dc.wasm"
		let asset = WebUIAsset(
			path: path, bytes: [1, 2, 3], gzip: [4, 5], contentType: "application/wasm"
		)
		let hashed = asset.registration
		#expect(hashed.path == path)
		#expect(hashed.cacheSeconds == 31536000)
		#expect(hashed.immutable)
		#expect(hashed.gzip?.count == 2)

		let alias = WebUIAsset(
			path: "/__assets/webui-chart.wasm", bytes: [1, 2, 3],
			gzip: [4, 5], contentType: "application/wasm"
		)
		#expect(alias.cacheSeconds == nil, "a nil cacheSeconds is the server's `no-store` answer")
		#expect(alias.immutable == false)

		// and the generated code takes exactly these two doors: `.registration` for the hashed
		// path, a bare `WebUIAsset(...)` (no cacheSeconds) for the alias.
		let fixture = try IslandFixture()
		try fixture.writeManifest()
		let (source, _) = try fixture.emit()
		#expect(source.contains("public var hashed: WebUIAsset { asset.registration }"))
		#expect(!source.contains("cacheSeconds:"), "the generated alias must not pass a cache policy")
	}

	@Test("no manifest still emits the table — empty — so a fresh clone compiles its host")
	func missingManifestEmitsEmptyTable() throws {
		let output = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-islands-empty-\(UUID().uuidString)/IslandAssets+Generated.swift")
		try WebUIIslandAssetsBuilder.embedNone(to: output)
		let source = try String(contentsOf: output, encoding: .utf8)
		#expect(source.contains("public enum WebUIIslandAssets"))
		#expect(source.contains("public static let islands: [Island] = []"))
		#expect(source.contains("public static let all: [WebUIAsset] = []"))
		#expect(source.contains("public static let urls: [String: String] = [:]"))
	}

	@Test("a manifest naming an absent artifact fails, naming the command that rebuilds it")
	func missingArtifactFails() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(artifact: ".build/out/missing/WebUIChartIsland.wasm")
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(
				manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL
			)
			Issue.record("a manifest naming an absent artifact embedded anyway")
		} catch let error as WebUIIslandsError {
			let text = error.description
			#expect(text.contains("WebUIChartIsland.wasm"))
			#expect(text.contains("plugin wasm-island --all"))
		}
	}

	@Test("an artifact whose bytes left the record fails the digest check")
	func digestMismatchFails() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(sha256: String(repeating: "0", count: 64))
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(
				manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL
			)
			Issue.record("an artifact that no longer matches its digest embedded anyway")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("artifact sha-256"))
			#expect(error.description.contains("plugin wasm-island --all"))
		}
	}

	@Test("a newer manifest schema is refused by number")
	func newerSchemaIsRefused() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 3)
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("schema 3 loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("schema 3"))
		}
	}

	@Test("a schema-2 manifest with an empty bundles list loads and emits the same table")
	func schemaTwoEmptyBundlesLoads() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 2)
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.schema == 2)
		#expect(manifest.bundles.isEmpty)
		#expect(manifest.islands.count == 1)
		let (_, receipts) = try fixture.emit()
		#expect(receipts.map(\.name) == ["chart"])
	}

	@Test("a schema-1 manifest carrying a bundles key is refused, not half-read")
	func schemaOneRefusesBundlesKey() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 1, bundles: [])
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a schema-1 manifest with a bundles key loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("unknown key 'bundles'"))
		}
	}

	@Test("the manifest the plugin wrote loads through the reader (schema 2, bundles present)",
	      .enabled(if: FileManager.default.fileExists(atPath: shippedManifestURL.path)))
	func shippedManifestLoads() throws {
		let manifest = try IslandsManifest.load(from: shippedManifestURL)
		#expect(manifest.schema == IslandsManifest.supportedSchema)
		#expect(
			manifest.schema == 2,
			"the manifest is schema \(manifest.schema) — re-run `swift package --disable-sandbox plugin wasm-island --all`"
		)
		#expect(manifest.islands.count == 8)
		// no *Bundle product exists yet in this package: the schema-2 list is present
		// and empty, and every island entry still loads.
		#expect(manifest.bundles.isEmpty)
	}

	// MARK: - the engine

	@Test("the engine fetches the published hashed url and keeps the alias as a fallback")
	func enginePrefersHashedURL() throws {
		let core = WebUIAssets.kernel
		let engine = WebUIClientModules.fragments["islands"] ?? ""
		#expect(!engine.isEmpty, "the islands client module is not generated")
		// `init` copies only the keys DEFAULTS names, so the table must be one of them.
		#expect(core.contains("islandURLs:null,"), "DEFAULTS would drop the published table")

		let start = try #require(engine.range(of: "function loadIsland"))
		let end = try #require(engine.range(of: "function mountAllIslands"))
		let load = String(engine[start.lowerBound..<end.lowerBound])
		#expect(load.contains("fetch(url)"), "the extracted region does not look like loadIsland")

		let published = try #require(load.range(of: "_islandConfig.islandURLs[name]"))
		let fallback = try #require(load.range(of: "'/__assets/webui-'+name+'.wasm'"))
		#expect(published.lowerBound < fallback.lowerBound, "the alias must be the fallback, never the first choice")
	}

	@Test("RuntimeConfig publishes islandURLs deterministically and is unchanged when unset")
	func runtimeConfigPublishesIslandURLs() throws {
		let config = RuntimeConfig(
			islandURLs: ["width-probe": "/__assets/webui-width-probe.aa.wasm", "chart": "/__assets/webui-chart.bb.wasm"]
		)
		#expect(
			config.encodedJSON()
				== "{\"islandURLs\":{\"chart\":\"/__assets/webui-chart.bb.wasm\",\"width-probe\":\"/__assets/webui-width-probe.aa.wasm\"}}"
		)
		#expect(!config.isEmpty)
		// the default stays byte-identical: a page that never publishes the table emits `{}`.
		#expect(RuntimeConfig().encodedJSON() == "{}")
		#expect(RuntimeConfig().isEmpty)
	}

	// MARK: - the host

	@Test("the smoke host mounts the generated table instead of hand-registered routes")
	func smokeHostMountsTheTable() throws {
		let host = try packageSource("Sources/WebUISmokeTest/SmokeHost.swift")
		#expect(host.contains("for island in WebUIIslandAssets.islands"))
		#expect(host.contains("island.hashed"))
		#expect(host.contains("island.alias"))
		#expect(!host.contains("readWasmArtifact"), "the hand-registered wasm routes are gone")
		#expect(!host.contains("webui-chart-probe.wasm"))

		let page = try packageSource("Sources/WebUISmokeTest/SmokePage.swift")
		// the page mounts the fixture the `chart` artifact is built from, so the
		// capability name and the manifest's derived name are the same value by
		// construction (the smoke-local conformer is gone).
		#expect(page.contains("ChartIsland.self"), "the chart region must mount the artifact's own type")
		#expect(!page.contains("static let name = \"chart\""), "the chart capability name lives in the fixture")
		#expect(page.contains("islandURLs: WebUIIslandAssets.urls"))
	}

	@Test("the require-islands gate names the command that fills the manifest")
	func requireIslandsGateNamesTheCommand() throws {
		let plugin = try packageSource("Plugins/WebUIEmbedPlugin/WebUIEmbedPlugin.swift")
		#expect(plugin.contains("WEBUI_REQUIRE_ISLANDS"))
		#expect(plugin.contains("plugin wasm-island --all"))
		#expect(plugin.contains("IslandAssets+Generated.swift"))
		#expect(plugin.contains("islandsCommand"))
	}
}

// MARK: - helpers

/// decode one `private static let <name> = "<base64>"` emitted literal.
private func base64Literal(named name: String, in source: String) throws -> [UInt8] {
	let marker = "\(name) = \""
	let start = try #require(source.range(of: marker), "no emitted literal named \(name)")
	let rest = source[start.upperBound...]
	let end = try #require(rest.firstIndex(of: "\""), "the \(name) literal is unterminated")
	let encoded = String(rest[..<end])
	let data = try #require(Data(base64Encoded: encoded), "\(name) is not base64")
	return [UInt8](data)
}
