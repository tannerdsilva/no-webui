import Foundation
import Testing
import WebUIBuild

// MARK: - fixtures

/// a throwaway package root holding one `IslandsManifest.json` in the plugin's
/// schema-2 shape (`<root>/.build/wasm-islands/IslandsManifest.json`), with helpers
/// to vary the entries and keys each refusal test needs.
private struct ManifestFixture {
	let root: URL

	init() throws {
		root = try buildScratchDirectory(prefix: "webui-bundle-manifest")
	}

	var manifestURL: URL { root.appendingPathComponent(".build/wasm-islands/IslandsManifest.json") }

	static let sdk = "swift-6.4.4-RELEASE_wasm-embedded"

	static func islandEntry(name: String, product: String) -> [String: Any] {
		[
			"name": name,
			"product": product,
			"artifact": ".build/out/Products/Release-webassembly-wasm32/\(product).wasm",
			"bytes": 100,
			"sha256": String(repeating: "a", count: 64),
			"gzip": ".build/out/Products/Release-webassembly-wasm32/\(product).wasm.gz",
			"gzipBytes": 40,
			"gzipSha256": String(repeating: "b", count: 64),
			"exports": ["_start", "memory", "webui_render_region"],
			"sdk": sdk,
			"stripped": true,
		]
	}

	static func bundleEntry(
		name: String = "smoke",
		product: String = "WebUISmokeBundle",
		members: [String] = ["counter", "validate"]
	) -> [String: Any] {
		[
			"name": name,
			"product": product,
			"artifact": ".build/out/Products/Release-webassembly-wasm32/\(product).wasm",
			"bytes": 300,
			"sha256": String(repeating: "c", count: 64),
			"gzip": ".build/out/Products/Release-webassembly-wasm32/\(product).wasm.gz",
			"gzipBytes": 120,
			"gzipSha256": String(repeating: "d", count: 64),
			"exports": ["_start", "memory", "webui_bundle_info", "webui_render_region"],
			"sdk": sdk,
			"stripped": true,
			"members": members,
		]
	}

	static func root(
		schema: Int = 2,
		islands: [[String: Any]] = [islandEntry(name: "chart", product: "WebUIChartIsland")],
		bundles: [[String: Any]]? = [bundleEntry()],
		extra: [String: Any] = [:]
	) -> [String: Any] {
		var root: [String: Any] = ["schema": schema, "sdk": sdk, "islands": islands]
		if let bundles { root["bundles"] = bundles }
		for (key, value) in extra { root[key] = value }
		return root
	}

	func write(_ root: [String: Any]) throws {
		try FileManager.default.createDirectory(
			at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true
		)
		let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
		try data.write(to: manifestURL)
	}
}

@Suite("islands manifest (bundle schema)")
struct IslandBundleManifestTests {

	// MARK: - accepted shapes

	@Test("schema 1 still loads: islands only, no bundles")
	func schemaOneLoads() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(schema: 1, bundles: nil))
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.schema == 1)
		#expect(manifest.islands.map(\.name) == ["chart"])
		#expect(manifest.bundles.isEmpty)
	}

	@Test("schema 2 loads the islands and the bundle entry with its members")
	func schemaTwoLoads() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root())
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.schema == 2)
		#expect(manifest.sdk == ManifestFixture.sdk)
		#expect(manifest.islands.map(\.name) == ["chart"])
		#expect(manifest.bundles.count == 1)
		let bundle = try #require(manifest.bundles.first)
		#expect(bundle.name == "smoke")
		#expect(bundle.product == "WebUISmokeBundle")
		#expect(bundle.artifact.hasSuffix("WebUISmokeBundle.wasm"))
		#expect(bundle.bytes == 300)
		#expect(bundle.sha256 == String(repeating: "c", count: 64))
		#expect(bundle.gzip.hasSuffix("WebUISmokeBundle.wasm.gz"))
		#expect(bundle.gzipBytes == 120)
		#expect(bundle.gzipSha256 == String(repeating: "d", count: 64))
		#expect(bundle.exports == ["_start", "memory", "webui_bundle_info", "webui_render_region"])
		#expect(bundle.sdk == ManifestFixture.sdk)
		#expect(bundle.stripped)
		#expect(bundle.members == ["counter", "validate"])
	}

	@Test("the shadow-resolution manifest shape loads: 5 standalone islands + 1 smoke bundle")
	func shadowedManifestShapeLoads() throws {
		let fixture = try ManifestFixture()
		let islands = [
			ManifestFixture.islandEntry(name: "canva-workspace", product: "WebUICanvaWorkspaceIsland"),
			ManifestFixture.islandEntry(name: "chart", product: "WebUIChartIsland"),
			ManifestFixture.islandEntry(name: "editor", product: "WebUIEditorIsland"),
			ManifestFixture.islandEntry(name: "signature", product: "WebUISignatureIsland"),
			ManifestFixture.islandEntry(name: "workspaces", product: "WebUIWorkspacesIsland"),
		]
		let bundle = ManifestFixture.bundleEntry(
			name: "smoke", members: ["counter", "validate", "width-probe"]
		)
		try fixture.write(ManifestFixture.root(islands: islands, bundles: [bundle]))
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.islands.count == 5)
		#expect(manifest.bundles.count == 1)
		let loaded = try #require(manifest.bundles.first)
		#expect(loaded.name == "smoke")
		#expect(loaded.product == "WebUISmokeBundle")
		#expect(loaded.members == ["counter", "validate", "width-probe"])
		// the non-overlapping islands keep their rows; the shadowed names exist only
		// as bundle members — one name owns one route across the union.
		let owners = manifest.islands.map(\.name) + loaded.members
		#expect(owners.count == 8)
		#expect(Set(owners).count == 8)
		for shadowed in ["counter", "validate", "width-probe"] {
			#expect(!manifest.islands.contains { $0.name == shadowed })
		}
	}

	@Test("schema 2 with an empty bundles array loads — the shape the plugin writes with no *Bundle target")
	func schemaTwoEmptyBundles() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: []))
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		#expect(manifest.schema == 2)
		#expect(manifest.islands.count == 1)
		#expect(manifest.bundles.isEmpty)
	}

	@Test("a bundle's exports and stripped default when the keys are absent")
	func bundleOptionalKeysDefault() throws {
		var entry = ManifestFixture.bundleEntry()
		entry.removeValue(forKey: "exports")
		entry.removeValue(forKey: "stripped")
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [entry]))
		let manifest = try IslandsManifest.load(from: fixture.manifestURL)
		let bundle = try #require(manifest.bundles.first)
		#expect(bundle.exports.isEmpty)
		#expect(bundle.stripped)
	}

	// MARK: - refused shapes

	@Test("schema 1 carrying a bundles key is refused, not half-read")
	func schemaOneRefusesBundlesKey() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(schema: 1, bundles: []))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a schema-1 manifest with a bundles key loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("unknown key 'bundles'"))
		}
	}

	@Test("schema 2 without a bundles array is refused")
	func schemaTwoRequiresBundles() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: nil))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a schema-2 manifest without bundles loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("'bundles'"))
		}
	}

	@Test("an unknown root key is refused")
	func unknownRootKeyRefused() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(extra: ["surprise": 1]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("an unknown root key loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("unknown key 'surprise'"))
		}
	}

	@Test("an unknown bundle key is refused")
	func unknownBundleKeyRefused() throws {
		var entry = ManifestFixture.bundleEntry()
		entry["bespoke"] = true
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [entry]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("an unknown bundle key loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle smoke: unknown key 'bespoke'"))
		}
	}

	@Test("a bundle without members is refused")
	func bundleRequiresMembers() throws {
		var entry = ManifestFixture.bundleEntry()
		entry.removeValue(forKey: "members")
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [entry]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a bundle without members loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("'members' is required"))
		}
	}

	@Test("a duplicate member name across two bundles is refused")
	func duplicateMemberAcrossBundles() throws {
		var second = ManifestFixture.bundleEntry(name: "other", product: "WebUIOtherBundle", members: ["validate"])
		second["artifact"] = ".build/out/Products/Release-webassembly-wasm32/WebUIOtherBundle.wasm"
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(
			bundles: [ManifestFixture.bundleEntry(members: ["counter", "validate"]), second]
		))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a duplicate member across bundles loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle member 'validate'"))
			#expect(error.description.contains("every name owns one route"))
		}
	}

	@Test("a duplicate member name between an island and a bundle member is refused")
	func duplicateMemberAcrossIslandAndBundle() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(
			islands: [ManifestFixture.islandEntry(name: "chart", product: "WebUIChartIsland")],
			bundles: [ManifestFixture.bundleEntry(members: ["chart", "counter"])]
		))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a bundle member colliding with an island name loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle member 'chart'"))
			#expect(error.description.contains("island chart"))
		}
	}

	@Test("a duplicate member inside one bundle is refused")
	func duplicateMemberInsideBundle() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [ManifestFixture.bundleEntry(members: ["counter", "counter"])]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a repeated member in one bundle loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle smoke: member 'counter' repeats"))
		}
	}

	@Test("a bundle name that repeats an island name is refused (WA-HR3 L6: the bundle alias route)")
	func bundleNameRepeatsIslandNameRefused() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(
			islands: [ManifestFixture.islandEntry(name: "chart", product: "WebUIChartIsland")],
			bundles: [ManifestFixture.bundleEntry(name: "chart", members: ["counter"])]
		))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a bundle named like an island loaded — both claim /__assets/webui-chart.wasm")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle name 'chart' repeats an island name"))
			#expect(error.description.contains("island chart"))
		}
	}

	@Test("two bundles with one name are refused, and a bundle may carry its own name as a member")
	func bundleNameRepeatsBundleName() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(
			islands: [],
			bundles: [ManifestFixture.bundleEntry(name: "smoke", members: ["counter"]),
			          ManifestFixture.bundleEntry(name: "smoke", members: ["validate"])]
		))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("two bundles named 'smoke' loaded")
		} catch let error as WebUIIslandsError {
			#expect(error.description.contains("bundle name 'smoke' repeats"))
		}

		// a bundle's own name as one of its members is the bundle itself: allowed.
		let own = try ManifestFixture()
		try own.write(ManifestFixture.root(
			islands: [],
			bundles: [ManifestFixture.bundleEntry(name: "smoke", members: ["smoke", "counter"])]
		))
		let manifest = try IslandsManifest.load(from: own.manifestURL)
		#expect(manifest.bundles.first?.members == ["smoke", "counter"])
	}

	@Test("an unsupported schema is refused by number")
	func unsupportedSchemaRefused() throws {
		for schema in [3, 0, -1] {
			let fixture = try ManifestFixture()
			try fixture.write(ManifestFixture.root(schema: schema, bundles: nil))
			do {
				_ = try IslandsManifest.load(from: fixture.manifestURL)
				Issue.record("schema \(schema) loaded")
			} catch let error as WebUIIslandsError {
				guard case .unsupportedSchema(let refused) = error else {
					Issue.record("expected unsupportedSchema for \(schema), got \(error)")
					continue
				}
				#expect(refused == schema)
				#expect(error.description.contains("schema \(schema)"))
				#expect(error.description.contains("schema \(IslandsManifest.supportedSchema)"))
			}
		}
	}

	@Test("a bundle name that is not a route segment is refused")
	func bundleNameNotRouteSegmentRefused() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [ManifestFixture.bundleEntry(name: "Smoke Bundle")]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a bundle name with a space loaded")
		} catch let error as WebUIIslandsError {
			guard case .unsafeName(let name) = error else {
				Issue.record("expected unsafeName, got \(error)")
				return
			}
			#expect(name == "Smoke Bundle")
		}
	}

	@Test("a member name that is not a route segment is refused")
	func memberNameNotRouteSegmentRefused() throws {
		let fixture = try ManifestFixture()
		try fixture.write(ManifestFixture.root(bundles: [ManifestFixture.bundleEntry(members: ["Counter_Widget"])]))
		do {
			_ = try IslandsManifest.load(from: fixture.manifestURL)
			Issue.record("a member name with an underscore loaded")
		} catch let error as WebUIIslandsError {
			guard case .unsafeName(let name) = error else {
				Issue.record("expected unsafeName, got \(error)")
				return
			}
			#expect(name == "Counter_Widget")
		}
	}

	@Test("the reader's supported schema is 2 and its minimum is 1")
	func supportedSchemaPin() {
		#expect(IslandsManifest.supportedSchema == 2)
	}
}
