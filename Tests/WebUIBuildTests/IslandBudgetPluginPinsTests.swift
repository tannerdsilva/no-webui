import Foundation
import Testing
import WebUIBuild

/// static pins on the budget plugin's floor + allowance model (C4-E): the plugin is a
/// separate executable that cannot import `WebUIBuild`, so its tables must match
/// `IslandBudgetModel` entry for entry, and its closure/bundle machinery must mirror
/// the island plugin's shared layer and product predicate.
@Suite("island budget plugin pins")
struct IslandBudgetPluginPinsTests {
	private static let pluginPath = "Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift"
	private static let islandPluginPath = "Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift"

	// MARK: - floor + allowance tables

	@Test("the plugin pins the floor ceiling and derives it from the measured floor")
	func floorPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("private static let islandFloorMeasured = 310_602"))
		#expect(plugin.contains("private static let islandFloorCeiling = 310_700"))
		#expect(IslandBudgetModel.floorMeasured == 310_602)
		#expect(IslandBudgetModel.floorCeiling == 310_700)
		// the floor ceiling is the smallest hundred above the measured floor.
		#expect(IslandBudgetModel.floorCeiling == (IslandBudgetModel.floorMeasured / 100 + 1) * 100)
		// the flat 400,000 default is gone; overrides are the only per-artifact pins.
		#expect(!plugin.contains("private static let islandCeiling = "))
		#expect(!plugin.contains("islandCeiling(for:"))
	}

	@Test("the plugin's allowance table equals IslandBudgetModel's, entry for entry")
	func allowanceTableMatchesModel() throws {
		let plugin = try Self.source(Self.pluginPath)
		let block = Self.block(after: "private static let islandModuleAllowances: [String: Int] = [", in: plugin)
		#expect(!block.isEmpty)
		let entries = Self.dictionaryEntries(inBlock: block)
		#expect(entries == IslandBudgetModel.allowancePins)
		#expect(entries.count == 14)
		#expect(entries["WebUIChartSpec"] == 338_700)
		#expect(entries["WebUIWorkspaces"] == 304_100)
		#expect(entries["WebUICanvaWorkspace"] == 203_300)
		#expect(entries["WebUISignaturePad"] == 83_200)
		#expect(entries["WebUICounterIsland"] == 44_000)
		#expect(entries["WebUIValidateIsland"] == 42_600)
		#expect(entries["WebUIEditorIsland"] == 35_900)
		#expect(entries["WebUIIslandFixtures"] == 0)
		#expect(entries["WebUIWidthProbeIsland"] == 0)
		// C6-B: the smoke bundle's feature module gets a 0 row (measured module
		// bytes are not separable from the one bundle artifact).
		#expect(entries["WebUISmokeFeatures"] == 0)
		// the comments carry the measured deltas the pins derive from (re-derived
		// at WA-HR2-fix from the rebuilt measurements).
		#expect(plugin.contains("// chart 649,217 − floor 310,602 = 338,615 -> smallest hundred above"))
		#expect(plugin.contains("// workspaces 614,690 − floor 310,602 = 304,088 -> smallest hundred above"))
		#expect(plugin.contains("// canva 513,861 − floor 310,602 = 203,259 -> smallest hundred above"))
		#expect(plugin.contains("// signature 393,728 − floor 310,602 = 83,126 -> smallest hundred above"))
		#expect(plugin.contains("// counter 354,503 − floor 310,602 = 43,901 -> smallest hundred above"))
		#expect(plugin.contains("// validate 353,174 − floor 310,602 = 42,572 -> smallest hundred above"))
		#expect(plugin.contains("// editor 650,560 − workspaces 614,690 = 35,870"))
		#expect(plugin.contains("// the smoke bundle's feature module (C6-B): not separable from the one"))
	}

	@Test("the plugin keeps the overrides and they equal the model's")
	func overridesMatchModel() throws {
		let plugin = try Self.source(Self.pluginPath)
		let block = Self.block(after: "private static let islandCeilings: [String: Int] = [", in: plugin)
		#expect(!block.isEmpty)
		let entries = Self.dictionaryEntries(inBlock: block)
		#expect(entries == IslandBudgetModel.artifactOverrides)
		#expect(entries.count == 7)
		for (artifact, pin) in entries {
			let measured = IslandBudgetModel.measuredIslandsAtHead[artifact]
				?? IslandBudgetModel.measuredBundlesAtHead[artifact]
			guard let measured else {
				Issue.record("override names an artifact with no measurement: \(artifact)")
				continue
			}
			#expect(pin > measured, "\(artifact): override \(pin) below measured \(measured)")
			// C6-B re-pin: every override is the smallest hundred strictly above the
			// measured artifact.
			#expect(pin == (measured / 100 + 1) * 100, "\(artifact): override \(pin) != next hundred above \(measured)")
		}
		// the re-pinned island row comments name their measurements.
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 649,217 -> smallest hundred above."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 354,503 -> smallest hundred above."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 513,861 -> smallest hundred above."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 614,690 -> smallest hundred above."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 650,560 -> smallest hundred above"))
		#expect(plugin.contains("// (650,600; the computed floor + allowance ceiling is 650,700 because the"))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-HR2-fix): measured 393,728 -> smallest hundred above."))
		// the smoke bundle override: smallest hundred strictly above the measured
		// 473,961 B artifact; its row comment names the floor-only computed
		// ceiling (the closure reports no unknown module).
		#expect(entries["WebUISmokeBundle.wasm"] == 474_100)
		#expect(IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"] == 474_041)
		#expect(plugin.contains("\"WebUISmokeBundle.wasm\": 474_100,"))
		#expect(plugin.contains("measured 474,041 B stripped /"))
		#expect(plugin.contains("195,254 B gz"))
		#expect(plugin.contains("computed ceiling is floor-only"))
		#expect(plugin.contains("WebUIIslandFixtures 0 + WebUISmokeFeatures 0"))
		#expect(plugin.contains("private static let retiredArtifacts: Set<String> = [\"WebUIClient.wasm\"]"))
	}

	@Test("the client:islands ceilings are the smallest hundred above the measured fragment")
	func clientIslandsCeilingsRePinned() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("ClientModuleCeiling(name: \"islands\", raw: 41_400, gz: 9_500, br: 8_500),"))
		#expect(plugin.contains("re-pinned 2026-12-23 (WA-HR2-r-fix): `islandLinkSink` caps channel 9 at"))
		#expect(plugin.contains("strictly above its measurement — 41,400; gz 9,500 and br 8,500 hold."))
		// measured 41,361 raw / 9,440 gz / 8,496 br -> smallest hundred strictly above.
		let raw = 41_361
		let gz = 9_440
		let br = 8_496
		let rawCeiling = (raw / 100 + 1) * 100
		let gzCeiling = (gz / 100 + 1) * 100
		let brCeiling = (br / 100 + 1) * 100
		#expect(rawCeiling == 41_400)
		#expect(gzCeiling == 9_500)
		#expect(brCeiling == 8_500)
	}

	// MARK: - the computed ceiling machinery

	@Test("the plugin computes floor + deduped closure allowances with override precedence")
	func computedCeilingMachinery() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("private struct ArtifactBudget"))
		#expect(plugin.contains("private static func islandBudget("))
		#expect(plugin.contains("let modules = budgetClosureModules(product: product, package: package, shared: shared)"))
		#expect(plugin.contains("var components = \"floor \\(islandFloorCeiling)\""))
		#expect(plugin.contains("if let pin = islandModuleAllowances[module] {"))
		#expect(plugin.contains("components += \" + \\(module) \\(pin)\""))
		// override wins when present; unknown module with no override is fail-closed.
		#expect(plugin.contains("let override = islandCeilings[artifact]"))
		#expect(plugin.contains("if let override {"))
		#expect(plugin.contains("} else if unknown.isEmpty {"))
		#expect(plugin.contains("ceiling = override"))
		#expect(plugin.contains("ceiling = nil"))
		// the report names the components and the unpinned fail-closed row.
		#expect(plugin.contains("\"UNPINNED — no allowance: \\(unknownModules.joined(separator: \", \")) (\\(components))\""))
		#expect(plugin.contains("private static func budgetClosureModules("))
		#expect(plugin.contains("private static func moduleClosure(of root: Target) -> Set<String>"))
		#expect(plugin.contains("name.hasSuffix(\"Island\") || name.hasSuffix(\"Bundle\")"))
	}

	@Test("the plugin drops bundle product modules and keeps an island's own module")
	func closureClassificationPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("if product.hasSuffix(\"Bundle\") {"))
		#expect(plugin.contains("modules.subtract(productNames)"))
		#expect(plugin.contains("modules.subtract(productNames.subtracting([product]))"))
		#expect(plugin.contains("let productNames = Set(package.targets.filter { isProductTargetName($0.name) }.map(\\.name))"))
		#expect(plugin.contains("var modules = moduleClosure(of: target).intersection(rootNames).subtracting(shared)"))
		// the shared layer is the island plugin's built-in set plus webui-islands.json.
		#expect(plugin.contains("let shared = Self.builtInSharedModules.union(Self.declaredSharedModules(in: packageDir))"))
		#expect(plugin.contains("private static func declaredSharedModules(in packageDir: URL) -> [String]"))
		#expect(plugin.contains("let url = packageDir.appendingPathComponent(\"webui-islands.json\")"))
	}

	@Test("the plugin's shared module list equals the model's and the island plugin's")
	func sharedModuleListParity() throws {
		let plugin = try Self.source(Self.pluginPath)
		let islandPlugin = try Self.source(Self.islandPluginPath)
		let pluginBlock = Self.block(
			after: "private static let builtInSharedModules: Set<String> = [",
			in: plugin,
			closer: "\n    ]"
		)
		let islandBlock = Self.block(
			after: "private static let builtInSharedModules: Set<String> = [",
			in: islandPlugin,
			closer: "\n\t]"
		)
		let pluginShared = Self.quotedNames(inBlock: pluginBlock)
		let islandShared = Self.quotedNames(inBlock: islandBlock)
		#expect(pluginShared == IslandBudgetModel.builtInSharedModules)
		#expect(islandShared == IslandBudgetModel.builtInSharedModules)
		#expect(pluginShared == islandShared)
	}

	// MARK: - bundles

	@Test("bundle artifacts are classified from the manifest's bundles[] and reported in their own section")
	func bundleRowsPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the manifest read
		#expect(plugin.contains("private struct ManifestBundle"))
		#expect(plugin.contains("private static func manifestBundles(in packageDir: URL)"))
		#expect(plugin.contains(".appendingPathComponent(\"wasm-islands\")"))
		#expect(plugin.contains(".appendingPathComponent(\"IslandsManifest.json\")"))
		#expect(plugin.contains("let entries = root[\"bundles\"] as? [[String: Any]]"))
		#expect(plugin.contains("artifact: URL(fileURLWithPath: artifact).lastPathComponent"))
		// a present-but-unreadable manifest is a breach, not a silent skip
		#expect(plugin.contains("IslandsManifest.json: unreadable or carries no bundles[] array"))
		// the island scan skips a bundle artifact basename
		#expect(plugin.contains("guard bundleByArtifact[name] == nil else { continue }"))
		// the bundle section: verdict + components, none built when empty
		#expect(plugin.contains("for bundle in manifestBundles.bundles.sorted(by: { $0.artifact < $1.artifact }) {"))
		#expect(plugin.contains("bundleRows.append((bundle.artifact, size, verdict, budget.pinned + \" · bundle \\(bundle.name)\" + members))"))
		#expect(plugin.contains("print(\"  bundles: none built (no bundles[] entry in .build/wasm-islands/IslandsManifest.json)\")"))
		#expect(plugin.contains("\"per-bundle \""))
		#expect(plugin.contains("\"per-file \""))
	}

	// MARK: - source access

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
	}

	/// the text between a marker and the first line that is exactly `closer` (the
	/// closing bracket of a multi-line Swift array/dictionary literal).
	private static func block(after marker: String, in source: String, closer: String = "\n    ]") -> String {
		guard let start = source.range(of: marker) else { return "" }
		let remainder = source[start.upperBound...]
		guard let end = remainder.range(of: closer) else { return "" }
		return String(remainder[..<end.lowerBound])
	}

	/// `"Module": 123_456` entries of a dictionary-literal block.
	private static func dictionaryEntries(inBlock block: String) -> [String: Int] {
		var entries: [String: Int] = [:]
		for match in block.matches(of: /"([A-Za-z0-9_.]+)"\s*:\s*([0-9][0-9_]*)/) {
			let module = String(match.output.1)
			let digits = String(match.output.2).replacingOccurrences(of: "_", with: "")
			guard let pin = Int(digits) else { continue }
			entries[module] = pin
		}
		return entries
	}

	/// every double-quoted identifier in a set-literal block.
	private static func quotedNames(inBlock block: String) -> Set<String> {
		var names: Set<String> = []
		for match in block.matches(of: /"([A-Za-z][A-Za-z0-9]*)"/) {
			names.insert(String(match.output.1))
		}
		return names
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
