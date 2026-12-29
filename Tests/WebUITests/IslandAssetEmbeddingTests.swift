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
	let bundleBytes: [UInt8]
	let bundleGzipBytes: [UInt8]

	init(
		bytes: [UInt8] = Array("wasm-bytes".utf8),
		gzipBytes: [UInt8] = Array("gzip-bytes".utf8),
		bundleBytes: [UInt8] = Array("bundle-wasm-bytes".utf8),
		bundleGzipBytes: [UInt8] = Array("bundle-gzip-bytes".utf8)
	) throws {
		self.bytes = bytes
		self.gzipBytes = gzipBytes
		self.bundleBytes = bundleBytes
		self.bundleGzipBytes = bundleGzipBytes
		root = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-islands-\(UUID().uuidString)")
		let artifacts = root.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
		try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
		try Data(bytes).write(to: artifacts.appendingPathComponent("WebUIChartIsland.wasm"))
		try Data(gzipBytes).write(to: artifacts.appendingPathComponent("WebUIChartIsland.wasm.gz"))
		try Data(bundleBytes).write(to: artifacts.appendingPathComponent("WebUISmokeBundle.wasm"))
		try Data(bundleGzipBytes).write(to: artifacts.appendingPathComponent("WebUISmokeBundle.wasm.gz"))
	}

	static let artifact = ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm"
	static let gzip = artifact + ".gz"
	static let bundleArtifact = ".build/out/Products/Release-webassembly-wasm32/WebUISmokeBundle.wasm"
	static let bundleGzip = bundleArtifact + ".gz"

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

	/// a schema-2 bundle entry in the shape `plugin wasm-island` writes. the digests
	/// default to the bundle bytes on disk; passing one overrides it to prove the
	/// builder holds the bundle artifact to its record.
	func bundleEntry(
		name: String = "smoke",
		members: [String] = ["counter", "width-probe"],
		artifact: String = IslandFixture.bundleArtifact,
		bytes: Int? = nil,
		sha256: String? = nil,
		gzip: String = IslandFixture.bundleGzip,
		gzipBytes: Int? = nil,
		gzipSha256: String? = nil
	) -> [String: Any] {
		[
			"name": name,
			"product": "WebUISmokeBundle",
			"artifact": artifact,
			"bytes": bytes ?? bundleBytes.count,
			"sha256": sha256 ?? hexSHA256(bundleBytes),
			"gzip": gzip,
			"gzipBytes": gzipBytes ?? bundleGzipBytes.count,
			"gzipSha256": gzipSha256 ?? hexSHA256(bundleGzipBytes),
			"exports": ["_start", "memory", "webui_bundle_info", "webui_render_region"],
			"sdk": "swift-6.4.0-RELEASE_wasm-embedded",
			"stripped": true,
			"members": members,
		]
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
		try fixture.writeManifest(artifact: ".build/out/Products/Release-webassembly-wasm32/sub/WebUIChartIsland.wasm")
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

	@Test("an absolute artifact path is refused (WA-HR3 M3: manifest paths are package-relative)")
	func absoluteArtifactPathRefused() throws {
		let fixture = try IslandFixture()
		let outside = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-islands-outside-\(UUID().uuidString).wasm")
		try Data(fixture.bytes).write(to: outside)
		defer { try? FileManager.default.removeItem(at: outside) }
		try fixture.writeManifest(artifact: outside.path)
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL)
			Issue.record("an absolute artifact path embedded anyway")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("is absolute — manifest paths are package-relative"))
		}
	}

	@Test("a '..' or empty or backslash path component is refused (WA-HR3 M3)")
	func traversalArtifactPathsRefused() throws {
		let fixture = try IslandFixture()
		let unsafe = [
			".build/out/Products/Release-webassembly-wasm32/../../secret.wasm",
			".build/out/Products/Release-webassembly-wasm32//WebUIChartIsland.wasm",
			".build/out/Products/Release-webassembly-wasm32/..\\WebUIChartIsland.wasm",
		]
		for artifact in unsafe {
			try fixture.writeManifest(artifact: artifact)
			let manifest = try IslandsManifest.load(from: fixture.manifestURL)
			do {
				_ = try WebUIIslandAssetsBuilder.embed(manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL)
				Issue.record("artifact path \(artifact) embedded anyway")
			} catch let error as WebUIIslandsError {
				#expect(error.description.contains("unsafe component"), "\(artifact): \(error)")
			}
		}
	}

	@Test("an artifact outside the cross-build out dir is refused even when it exists (WA-HR3 M3)")
	func outOfDirArtifactRefused() throws {
		let fixture = try IslandFixture()
		let stray = fixture.root.appendingPathComponent(".build/out/other/WebUIChartIsland.wasm")
		try FileManager.default.createDirectory(at: stray.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data(fixture.bytes).write(to: stray)
		try fixture.writeManifest(artifact: ".build/out/other/WebUIChartIsland.wasm")
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL)
			Issue.record("an out-of-dir artifact embedded anyway")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("is not under .build/out/Products/Release-webassembly-wasm32/"))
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

	@Test("the manifest the plugin wrote loads through the reader (schema 2, 5 islands + 1 smoke bundle)",
	      .enabled(if: strictTestGuard(FileManager.default.fileExists(atPath: shippedManifestURL.path))))
	func shippedManifestLoads() throws {
		let manifest = try IslandsManifest.load(from: shippedManifestURL)
		#expect(manifest.schema == IslandsManifest.supportedSchema)
		#expect(
			manifest.schema == 2,
			"the manifest is schema \(manifest.schema) — re-run `swift package --disable-sandbox plugin wasm-island --all`"
		)
		// the shadow resolution (C4-G): the smoke bundle owns `counter`, `width-probe`
		// and `validate`, so those three standalone rows are omitted from islands[]
		// while their artifacts stay on disk and pinned as the per-island regression
		// surface. the reader stays strict — one name owns one route.
		#expect(manifest.islands.count == 5)
		#expect(
			manifest.islands.map(\.name).sorted()
				== ["canva-workspace", "chart", "editor", "signature", "workspaces"]
		)
		#expect(manifest.bundles.count == 1)
		let bundle = try #require(manifest.bundles.first)
		#expect(bundle.name == "smoke")
		#expect(bundle.product == "WebUISmokeBundle")
		#expect(bundle.members == ["counter", "smoke-dom-action", "validate", "width-probe"])
		#expect(bundle.members == bundle.members.sorted())
		#expect(bundle.artifact.hasSuffix("WebUISmokeBundle.wasm"))
		#expect(
			bundle.exports.sorted()
				== [
					"_start", "memory", "webui_alloc", "webui_alloc_table", "webui_boot",
					"webui_bundle_info", "webui_dispatch_event", "webui_event", "webui_frame",
					"webui_frame_len", "webui_frame_ptr", "webui_free", "webui_input_ptr",
					"webui_pump", "webui_render_region",
				]
		)
		for shadowed in ["counter", "validate", "width-probe"] {
			#expect(
				!manifest.islands.contains { $0.name == shadowed },
				"\(shadowed) must be shadowed by the smoke bundle, not listed as an island"
			)
		}
	}

	// MARK: - bundles

	@Test("a bundle emits one row per member sharing the bundle asset and the bundle alias")
	func bundleEmitsMemberRowsSharingTheBundleAsset() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 2, bundles: [fixture.bundleEntry()])
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.bundles.count == 1)
		let (source, receipts) = try fixture.emit()
		let sha8 = String(hexSHA256(fixture.bundleBytes).prefix(8))
		let bundleRoute = "/__assets/webui-smoke.\(sha8).wasm"

		// standalone row first, then one row per member (sorted by name).
		#expect(receipts.map(\.name) == ["chart", "counter", "width-probe"])
		for receipt in receipts.dropFirst() {
			#expect(receipt.path == bundleRoute)
			#expect(receipt.sha8 == sha8)
			#expect(receipt.bytes == fixture.bundleBytes.count)
			#expect(receipt.gzipBytes == fixture.bundleGzipBytes.count)
		}

		// the member rows share the one bundle asset and alias at the bundle's name.
		#expect(source.contains("asset: bundleSmokeAsset,"))
		#expect(source.components(separatedBy: "asset: bundleSmokeAsset,").count - 1 == 2)
		#expect(source.contains("aliasRouteName: \"smoke\""))
		#expect(source.components(separatedBy: "aliasRouteName: \"smoke\"").count - 1 == 2)
		#expect(!source.contains("aliasRouteName: \"counter\""))
		#expect(!source.contains("aliasRouteName: \"width-probe\""))
		#expect(source.contains("public var aliasPath: String { \"/__assets/webui-\" + aliasRouteName + \".wasm\" }"))

		// one payload constant per artifact: the bundle bytes live under bundleSmoke,
		// never duplicated under a member identifier.
		#expect(!source.contains("counterBytesBase64"))
		#expect(!source.contains("widthProbeBytesBase64"))
		#expect(try base64Literal(named: "bundleSmokeBytesBase64", in: source) == fixture.bundleBytes)
		#expect(try base64Literal(named: "bundleSmokeGzipBase64", in: source) == fixture.bundleGzipBytes)
		#expect(try base64Literal(named: "chartBytesBase64", in: source) == fixture.bytes)
	}

	@Test("all lists the bundle's two routes once and urls maps every member to the bundle route")
	func bundleDedupesAllAndMapsURLs() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 2, bundles: [fixture.bundleEntry()])
		let (source, _) = try fixture.emit()
		let sha8 = String(hexSHA256(fixture.bundleBytes).prefix(8))
		let bundleRoute = "/__assets/webui-smoke.\(sha8).wasm"
		let chartSha8 = String(hexSHA256(fixture.bytes).prefix(8))
		let chartRoute = "/__assets/webui-chart.\(chartSha8).wasm"

		// the all list carries each asset pair exactly once — the bundle pair is not
		// repeated per member.
		let allStart = try #require(source.range(of: "public static let all: [WebUIAsset] = ["))
		let allEnd = try #require(source.range(of: "]", range: allStart.upperBound..<source.endIndex))
		let allBlock = String(source[allStart.lowerBound..<allEnd.upperBound])
		#expect(allBlock.components(separatedBy: "chartAsset.registration,").count - 1 == 1)
		#expect(allBlock.components(separatedBy: "aliasAsset(chartAsset, routeName: \"chart\"),").count - 1 == 1)
		#expect(allBlock.components(separatedBy: "bundleSmokeAsset.registration,").count - 1 == 1)
		#expect(allBlock.components(separatedBy: "aliasAsset(bundleSmokeAsset, routeName: \"smoke\"),").count - 1 == 1)

		// urls maps both members to the bundle's hashed route; the standalone island
		// keeps its own.
		#expect(source.contains("\"counter\": \"\(bundleRoute)\""))
		#expect(source.contains("\"width-probe\": \"\(bundleRoute)\""))
		#expect(source.contains("\"chart\": \"\(chartRoute)\""))
		#expect(!source.contains("\"counter\": \"/__assets/webui-counter"))
	}

	@Test("a bundle artifact whose digest or size left the record is refused naming the bundle")
	func bundleDigestMismatchFailsNamingTheBundle() throws {
		let digestFixture = try IslandFixture()
		try digestFixture.writeManifest(
			schema: 2,
			bundles: [digestFixture.bundleEntry(sha256: String(repeating: "0", count: 64))]
		)
		let digestManifest = try IslandsManifest.load(from: digestFixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(
				manifest: digestManifest, packageRoot: digestFixture.root, to: digestFixture.outputURL
			)
			Issue.record("a bundle artifact that no longer matches its digest embedded anyway")
		} catch let error as WebUIIslandsError {
			let text = error.description
			#expect(text.contains("bundle smoke"))
			#expect(text.contains("artifact sha-256"))
			#expect(text.contains("plugin wasm-island --all"))
		}

		let sizeFixture = try IslandFixture()
		try sizeFixture.writeManifest(
			schema: 2,
			bundles: [sizeFixture.bundleEntry(bytes: sizeFixture.bundleBytes.count + 1)]
		)
		let sizeManifest = try IslandsManifest.load(from: sizeFixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(
				manifest: sizeManifest, packageRoot: sizeFixture.root, to: sizeFixture.outputURL
			)
			Issue.record("a bundle artifact whose size disagrees with the record embedded anyway")
		} catch let error as WebUIIslandsError {
			let text = error.description
			#expect(text.contains("bundle smoke"))
			#expect(text.contains("artifact size"))
			#expect(text.contains("plugin wasm-island --all"))
		}
	}

	@Test("a bundle naming an absent artifact fails naming the bundle")
	func bundleMissingArtifactFails() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(
			schema: 2,
			bundles: [fixture.bundleEntry(artifact: ".build/out/Products/Release-webassembly-wasm32/sub/WebUISmokeBundle.wasm")]
		)
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		do {
			_ = try WebUIIslandAssetsBuilder.embed(
				manifest: manifest, packageRoot: fixture.root, to: fixture.outputURL
			)
			Issue.record("a bundle naming an absent artifact embedded anyway")
		} catch let error as WebUIIslandsError {
			let text = error.description
			#expect(text.contains("bundle smoke"))
			#expect(text.contains("WebUISmokeBundle.wasm"))
			#expect(text.contains("plugin wasm-island --all"))
		}
	}

	@Test("a bundle member colliding with an island name is refused at load")
	func bundleMemberCollidesWithIslandName() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(
			schema: 2,
			bundles: [fixture.bundleEntry(members: ["chart", "width-probe"])]
		)
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a bundle member named after an island loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle member 'chart'"))
			#expect(error.description.contains("already declared by island chart"))
		}
	}

	@Test("a schema-2 manifest with bundles: [] emits byte-identically to a schema-1 manifest")
	func emptyBundlesEmitByteIdentically() throws {
		let fixture = try IslandFixture()
		try fixture.writeManifest(schema: 1)
		let legacy = try fixture.emit().source
		try fixture.writeManifest(schema: 2)
		let schemaTwo = try fixture.emit().source
		#expect(schemaTwo == legacy)
		// the legacy emission keeps the derived alias and the flatMap all.
		#expect(schemaTwo.contains("public var aliasPath: String { \"/__assets/webui-\" + name + \".wasm\" }"))
		#expect(schemaTwo.contains("public static let all: [WebUIAsset] = islands.flatMap { [$0.hashed, $0.alias] }"))
		#expect(!schemaTwo.contains("aliasRouteName"))
	}

	@Test("the shipped manifest (5 islands + 1 bundle) emits the bundle table with a deduped all list",
	      .enabled(if: strictTestGuard(FileManager.default.fileExists(atPath: shippedManifestURL.path))))
	func shippedManifestEmitsTheBundleTable() throws {
		let manifest = try IslandsManifest.load(from: shippedManifestURL)
		let output = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-islands-shipped-\(UUID().uuidString)/IslandAssets+Generated.swift")
		let receipts = try WebUIIslandAssetsBuilder.embed(
			manifest: manifest,
			packageRoot: packageRootURL(),
			to: output
		)
		let source = try String(contentsOf: output, encoding: .utf8)
		#expect(manifest.bundles.count == 1)
		let bundle = try #require(manifest.bundles.first)
		let bundleRoute = "/__assets/webui-smoke.\(String(bundle.sha256.prefix(8))).wasm"

		// one row per capability name: 5 standalone islands + the 4 bundle members.
		#expect(receipts.count == 9)
		#expect(
			receipts.map(\.name).sorted()
				== ["canva-workspace", "chart", "counter", "editor", "signature", "smoke-dom-action", "validate", "width-probe", "workspaces"]
		)
		for member in ["counter", "smoke-dom-action", "validate", "width-probe"] {
			let receipt = try #require(receipts.first { $0.name == member })
			#expect(receipt.path == bundleRoute, "\(member) must answer at the bundle's hashed route")
			#expect(receipt.sha8 == String(bundle.sha256.prefix(8)))
			#expect(receipt.bytes == bundle.bytes)
			#expect(receipt.gzipBytes == bundle.gzipBytes)
		}

		// member rows share the one bundle asset and alias at the bundle's name.
		#expect(source.contains("asset: bundleSmokeAsset,"))
		#expect(source.components(separatedBy: "asset: bundleSmokeAsset,").count - 1 == 4)
		#expect(source.contains("aliasRouteName: \"smoke\""))
		#expect(source.components(separatedBy: "aliasRouteName: \"smoke\"").count - 1 == 4)
		for member in ["counter", "smoke-dom-action", "validate", "width-probe"] {
			#expect(!source.contains("aliasRouteName: \"\(member)\""))
			#expect(source.contains("\"\(member)\": \"\(bundleRoute)\""))
		}

		// `all` is deduplicated: 5 standalone pairs + the bundle pair once (never per member).
		let allStart = try #require(source.range(of: "public static let all: [WebUIAsset] = ["))
		let allEnd = try #require(source.range(of: "]", range: allStart.upperBound..<source.endIndex))
		let allBlock = String(source[allStart.lowerBound..<allEnd.upperBound])
		#expect(allBlock.components(separatedBy: ".registration,").count - 1 == 6)
		#expect(allBlock.components(separatedBy: "aliasAsset(").count - 1 == 6)
		#expect(allBlock.components(separatedBy: "bundleSmokeAsset.registration,").count - 1 == 1)
		#expect(allBlock.components(separatedBy: "routeName: \"smoke\"").count - 1 == 1)

		// one payload constant for the bundle; the shadowed names carry none.
		#expect(source.contains("bundleSmokeBytesBase64"))
		for shadowed in ["counterBytesBase64", "widthProbeBytesBase64", "validateBytesBase64", "smokeDomActionBytesBase64"] {
			#expect(!source.contains(shadowed), "\(shadowed) must not be emitted for a bundle member")
		}
	}

	@Test("the embed plugin declares bundle artifacts as build inputs too")
	func embedPluginTracksBundleArtifacts() throws {
		let plugin = try packageSource("Plugins/WebUIEmbedPlugin/WebUIEmbedPlugin.swift")
		#expect(plugin.contains("root[\"bundles\"] as? [[String: Any]]"))
		#expect(plugin.contains("(root[\"islands\"] as? [[String: Any]] ?? [])"))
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

	@Test("the smoke host mounts the generated table's deduped all list instead of hand-registered routes")
	func smokeHostMountsTheTable() throws {
		let host = try packageSource("Sources/WebUISmokeTest/SmokeHost.swift")
		// C4-G: the host serves the table's deduplicated `all` (each asset's hashed +
		// alias pair once). looping `islands` × 2 would register the bundle asset once
		// per member row.
		#expect(host.contains("assets.append(contentsOf: WebUIIslandAssets.all)"))
		#expect(!host.contains("for island in WebUIIslandAssets.islands"))
		#expect(!host.contains("island.hashed"))
		#expect(!host.contains("island.alias"))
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
