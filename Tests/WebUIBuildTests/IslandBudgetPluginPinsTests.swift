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
		#expect(plugin.contains("static let islandFloorMeasured = 310_907"))
		#expect(plugin.contains("static let islandFloorCeiling = 314_100"))
		#expect(IslandBudgetModel.floorMeasured == 310_907)
		#expect(IslandBudgetModel.floorCeiling == 314_100)
		// the floor ceiling is headroomPin of the measured floor (WA-HR3 L1).
		#expect(IslandBudgetModel.floorCeiling == Self.headroomPin(IslandBudgetModel.floorMeasured))
		#expect(IslandBudgetModel.floorCeiling == 314_100)
		// the flat 400,000 default is gone; overrides are the only per-artifact pins.
		#expect(!plugin.contains("private static let islandCeiling = "))
		#expect(!plugin.contains("islandCeiling(for:"))
	}

	@Test("the plugin's allowance table equals IslandBudgetModel's, entry for entry")
	func allowanceTableMatchesModel() throws {
		let plugin = try Self.source(Self.pluginPath)
		let block = Self.block(after: "static let islandModuleAllowances: [String: Int] = [", in: plugin)
		#expect(!block.isEmpty)
		let entries = Self.dictionaryEntries(inBlock: block)
		#expect(entries == IslandBudgetModel.allowancePins)
		#expect(entries.count == 14)
		#expect(IslandBudgetModel.allowances.count == 14)
		// the plugin carries the measured deltas/overrides beside the pins for its
		// rows-policy check (D-B5-5); they mirror the model entry for entry.
		let measuredDeltas = Self.dictionaryEntries(
			inBlock: Self.block(after: "private static let islandModuleMeasuredDeltas: [String: Int] = [", in: plugin)
		)
		#expect(measuredDeltas.count == 7)
		for allowance in IslandBudgetModel.allowances where allowance.measuredDelta > 0 {
			#expect(measuredDeltas[allowance.module] == allowance.measuredDelta, "measured delta \(allowance.module)")
		}
		let measuredOverrides = Self.dictionaryEntries(
			inBlock: Self.block(after: "private static let islandMeasuredOverrides: [String: Int] = [", in: plugin)
		)
		#expect(measuredOverrides.count == 7)
		let modelMeasured = measuredOverrides.keys.reduce(into: [String: Int]()) { result, artifact in
			result[artifact] = IslandBudgetModel.measuredIslandsAtHead[artifact]
				?? IslandBudgetModel.measuredBundlesAtHead[artifact]
		}
		#expect(measuredOverrides.keys.allSatisfy { $0 == "WebUISmokeBundle.wasm" || IslandBudgetModel.artifactOverrides[$0] != nil })
		#expect(measuredOverrides == modelMeasured)
		#expect(entries["WebUIChartSpec"] == 356_400)
		#expect(entries["WebUIWorkspaces"] == 310_400)
		#expect(entries["WebUICanvaWorkspace"] == 208_900)
		#expect(entries["WebUISignaturePad"] == 90_200)
		#expect(entries["WebUICounterIsland"] == 42_500)
		#expect(entries["WebUIValidateIsland"] == 43_100)
		#expect(entries["WebUIEditorIsland"] == 36_100)
		#expect(entries["WebUIIslandFixtures"] == 0)
		#expect(entries["WebUIWidthProbeIsland"] == 0)
		// C6-B: the smoke bundle's feature module gets a 0 row (measured module
		// bytes are not separable from the one bundle artifact).
		#expect(entries["WebUISmokeFeatures"] == 0)
		// every nonzero pin is headroomPin of its delta (WA-HR3 L1).
		for allowance in IslandBudgetModel.allowances where allowance.measuredDelta > 0 {
			#expect(entries[allowance.module] == Self.headroomPin(allowance.measuredDelta), "\(allowance.module)")
		}
		// the comments carry the measured deltas the pins derive from (re-derived
		// at WA-HR2-fix from the rebuilt measurements, re-pinned at WA-25).
		#expect(plugin.contains("// chart 663,773 − floor 310,907 = 352,866 -> headroomPin"))
		#expect(plugin.contains("// workspaces 618,135 − floor 310,907 = 307,228 -> headroomPin"))
		#expect(plugin.contains("// canva 517,683 − floor 310,907 = 206,776 -> headroomPin"))
		#expect(plugin.contains("// signature 400,150 − floor 310,907 = 89,243 -> headroomPin"))
		#expect(plugin.contains("// counter 352,895 − floor 310,907 = 41,988 -> headroomPin"))
		#expect(plugin.contains("// validate 353,496 − floor 310,907 = 42,589 -> headroomPin"))
		#expect(plugin.contains("// editor 653,794 − workspaces 618,135 = 35,659"))
		#expect(plugin.contains("// the smoke bundle's feature module (C6-B): not separable from the one"))
	}

	@Test("the plugin keeps the overrides and they equal the model's")
	func overridesMatchModel() throws {
		let plugin = try Self.source(Self.pluginPath)
		let block = Self.block(after: "static let islandCeilings: [String: Int] = [", in: plugin)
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
			// WA-25 (WA-HR3 L1): every override is headroomPin of the measured artifact.
			#expect(pin == Self.headroomPin(measured), "\(artifact): override \(pin) != headroomPin \(Self.headroomPin(measured))")
			#expect(pin - measured >= 100, "\(artifact): override \(pin) leaves under 100 B over \(measured)")
		}
		// the re-pinned island row comments name their measurements.
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 649,305 -> headroomPin 655,800 (+6,495)."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 354,565 -> headroomPin 358,200 (+3,635)."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 513,923 -> headroomPin 519,100 (+5,177)."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 614,740 -> headroomPin 620,900 (+6,160)."))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 650,610 -> headroomPin"))
		#expect(plugin.contains("// 657,200 (+6,590; the computed floor + allowance ceiling is 657,300 — floor"))
		#expect(plugin.contains("// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 393,790 -> headroomPin 397,800 (+4,010)."))
		// the smoke bundle override: headroomPin of the measured 474,041 B artifact;
		// its row comment names the floor-only computed ceiling (the closure reports
		// no unknown module).
		#expect(entries["WebUISmokeBundle.wasm"] == 480_300)
		#expect(IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"] == 475_501)
		#expect(plugin.contains("\"WebUISmokeBundle.wasm\": 480_300,"))
		#expect(plugin.contains("measured 475,501 B stripped /"))
		#expect(plugin.contains("195,324 B gz"))
		#expect(plugin.contains("computed ceiling is floor-only"))
		#expect(plugin.contains("WebUIIslandFixtures 0 + WebUISmokeFeatures 0"))
		#expect(plugin.contains("static let retiredArtifacts: Set<String> = [\"WebUIClient.wasm\"]"))
	}

	@Test("the client:islands ceilings are headroomPin of the measured fragment (WA-HR3 L1)")
	func clientIslandsCeilingsRePinned() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("ClientModuleCeiling(name: \"islands\", raw: 41_800, gz: 9_600, br: 8_600, measuredRaw: 41_361, measuredGz: 9_440, measuredBr: 8_496),"))
		#expect(plugin.contains("re-pinned 2026-12-23 (WA-HR2-r-fix): `islandLinkSink` caps channel 9 at"))
		#expect(plugin.contains("re-pinned 2026-12-23 (WA-21, WA-HR3 L1 headroom policy): 41,400 left 39 B raw"))
		// measured 41,361 raw / 9,440 gz / 8,496 br -> headroomPin = the smallest hundred at
		// or above max(measured + 100, ceil(1% of measured)).
		let raw = 41_361
		let gz = 9_440
		let br = 8_496
		#expect(Self.headroomPin(raw) == 41_800)
		#expect(Self.headroomPin(gz) == 9_600)
		#expect(Self.headroomPin(br) == 8_600)
		#expect(41_800 - raw >= 100 && 8_600 - br >= 100)
	}

	/// the mirror of the plugin's `headroomPin`: smallest hundred at or above
	/// max(measured + 100, ceil(1% of measured)).
	private static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	// MARK: - the computed ceiling machinery

	@Test("the plugin computes floor + deduped closure allowances with override precedence")
	func computedCeilingMachinery() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("struct ArtifactBudget"))
		#expect(plugin.contains("static func islandBudget("))
		#expect(plugin.contains("let modules = budgetClosureModules(product: product, package: package, shared: shared)"))
		#expect(plugin.contains("var components = \"floor \\(islandFloorCeiling)\""))
		#expect(plugin.contains("if let pin = allowances[module] {"))
		#expect(plugin.contains("components += \" + \\(module) \\(pin)\""))
		// the allowance table is the built-in one merged with a consumer package's
		// `webui-islands.json` `allowances` (a built-in pin wins).
		#expect(plugin.contains("let allowances = Self.islandModuleAllowances.merging("))
		#expect(plugin.contains("Self.declaredAllowances(in: packageDir),"))
		#expect(plugin.contains("uniquingKeysWith: { builtIn, _ in builtIn }"))
		#expect(plugin.contains("allowances: allowances"))
		// override wins when present; unknown module with no override is fail-closed.
		#expect(plugin.contains("let override = islandCeilings[artifact]"))
		#expect(plugin.contains("if let override {"))
		#expect(plugin.contains("} else if unknown.isEmpty {"))
		#expect(plugin.contains("ceiling = override"))
		#expect(plugin.contains("ceiling = nil"))
		// the report names the components and the unpinned fail-closed row.
		#expect(plugin.contains("\"UNPINNED — no allowance: \\(unknownModules.joined(separator: \", \")) (\\(components))\""))
		#expect(plugin.contains("static func budgetClosureModules("))
		#expect(plugin.contains("static func moduleClosure(of root: Target) -> Set<String>"))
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
		#expect(plugin.contains("static func declaredSharedModules(in packageDir: URL) -> [String]"))
		#expect(plugin.contains("let url = packageDir.appendingPathComponent(\"webui-islands.json\")"))
	}

	@Test("the plugin's shared module list equals the model's and the island plugin's")
	func sharedModuleListParity() throws {
		let plugin = try Self.source(Self.pluginPath)
		let islandPlugin = try Self.source(Self.islandPluginPath)
		let pluginBlock = Self.block(
			after: "static let builtInSharedModules: Set<String> = [",
			in: plugin,
			closer: "\n\t]"
		)
		let islandBlock = Self.block(
			after: "static let builtInSharedModules: Set<String> = [",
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
		// the manifest read: both arrays, schema-gated, with the recorded bytes.
		#expect(plugin.contains("struct ManifestArtifact"))
		#expect(plugin.contains("static func islandsManifest(at url: URL) -> (islands: [ManifestArtifact], bundles: [ManifestArtifact], error: String?)"))
		#expect(plugin.contains(".appendingPathComponent(\"wasm-islands\")"))
		#expect(plugin.contains(".appendingPathComponent(\"IslandsManifest.json\")"))
		#expect(plugin.contains("guard let rawBundles = root[\"bundles\"] as? [[String: Any]] else {"))
		#expect(plugin.contains("let rawIslands = root[\"islands\"] as? [[String: Any]]"))
		// a present-but-unreadable manifest is a breach, not a silent skip
		#expect(plugin.contains("IslandsManifest.json: unreadable or not a schema-1/2 manifest at"))
		#expect(plugin.contains("IslandsManifest.json: schema \\(schema) carries no bundles[] array at"))
		// the island/bundle rows are the package's Island/Bundle targets (9 at HEAD), not a
		// directory scan; a missing artifact or manifest entry is a breach (M2).
		#expect(plugin.contains("let islandProducts = context.package.targets.filter { $0.name.hasSuffix(\"Island\") }.map(\\.name).sorted()"))
		#expect(plugin.contains("let bundleProducts = context.package.targets.filter { $0.name.hasSuffix(\"Bundle\") }.map(\\.name).sorted()"))
		#expect(plugin.contains("expected artifact \\(name) missing from \\(islandDir.path)"))
		#expect(plugin.contains("has no Island/Bundle target in the package — unbudgeted artifact"))
		// the bundle section: verdict + components, none expected when the package ships no Bundle target
		#expect(plugin.contains("bundleRows.append((name, size, verdict, budget.pinned + \" · bundle \\(bundleName)\" + memberText + \" · single-bundle ≤ \\(Self.singleBundleCeiling)\"))"))
		#expect(plugin.contains("print(\"  bundles: none expected (no Bundle target in the package manifest)\")"))
		#expect(plugin.contains("\"per-bundle \""))
		#expect(plugin.contains("\"per-file \""))
		// the bundle verdict is the tighter of the per-artifact ceiling and the
		// single-bundle ceiling; a bundle over the single-bundle ceiling breaches.
		#expect(plugin.contains("let singleBundleCap: Int? = isBundle ? Self.singleBundleCeiling : nil"))
		#expect(plugin.contains("let applies = min(ceiling, singleBundleCap ?? ceiling)"))
		#expect(plugin.contains("single-bundle ceiling (wave-c ratified; ISLANDS §12.7)"))
	}

	// MARK: - the single-bundle ceiling

	@Test("the plugin pins the single-bundle ceiling and the slot-09 SpecAppBundle reproof row")
	func singleBundleCeilingPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the wave-c ratified single-bundle ceiling and the ~1.35 MB round bound —
		// the plugin's copy equals IslandBudgetModel's.
		#expect(plugin.contains("static let singleBundleCeiling = 1_346_331"))
		#expect(plugin.contains("static let singleBundleRoundBound = 1_350_000"))
		#expect(IslandBudgetModel.singleBundleCeiling == 1_346_331)
		#expect(IslandBudgetModel.singleBundleRoundBound == 1_350_000)
		#expect(IslandBudgetModel.singleBundleCeiling <= IslandBudgetModel.singleBundleRoundBound)
		// the slot-09 SpecAppBundle reproof constants (pinned constant with
		// provenance — the reproof lives in the run dir, not this package).
		#expect(plugin.contains("static let singleBundleReproofArtifact = \"SpecAppBundle.wasm\""))
		#expect(plugin.contains("static let singleBundleReproofMeasured = 818_277"))
		#expect(plugin.contains("static let singleBundleReproofGzip = 300_257"))
		#expect(plugin.contains("static let singleBundleReproofMembers = 4"))
		#expect(plugin.contains("static let singleBundleReproofFetches = 1"))
		#expect(plugin.contains("static let singleBundleReproofBefore = 1_792_232"))
		#expect(plugin.contains("static let singleBundleBaseline = 2_085_829"))
		#expect(plugin.contains("static let singleBundleReproofDeltaPercent = -54.3"))
		#expect(plugin.contains("static let singleBundleReproofBaselineDeltaPercent = -60.8"))
		#expect(IslandBudgetModel.singleBundleReproofMeasured == 818_277)
		#expect(IslandBudgetModel.singleBundleReproofGzip == 300_257)
		#expect(IslandBudgetModel.singleBundleReproofMembers == 4)
		#expect(IslandBudgetModel.singleBundleReproofFetches == 1)
		#expect(IslandBudgetModel.singleBundleReproofBefore == 1_792_232)
		#expect(IslandBudgetModel.singleBundleBaseline == 2_085_829)
		#expect(IslandBudgetModel.singleBundleReproofDeltaPercent == -54.3)
		#expect(IslandBudgetModel.singleBundleReproofBaselineDeltaPercent == -60.8)
		// the reproof sits under the ceiling and the ceiling under the round bound.
		#expect(818_277 <= IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.singleBundleCeiling <= IslandBudgetModel.singleBundleRoundBound)
		// the row is enforced: the pin self-checks (OVER/PIN breach) and prints.
		#expect(plugin.contains("if Self.singleBundleReproofMeasured > Self.singleBundleCeiling {"))
		#expect(plugin.contains("pinned reproof \\(Self.singleBundleReproofMeasured) > \\(Self.singleBundleCeiling) single-bundle ceiling"))
		#expect(plugin.contains("} else if Self.singleBundleCeiling > Self.singleBundleRoundBound {"))
		#expect(plugin.contains("> \\(Self.singleBundleRoundBound) round bound (wave-c journal §DX-2 ~1.35 MB)"))
		// the row prints beside the island/bundle rows on every run.
		#expect(plugin.contains("print(\"── single-bundle ceiling (wave-c ratified; one artifact per app bundle) ─\")"))
		#expect(plugin.contains("app-bundle ≤ \\(Self.singleBundleCeiling) (round bound \\(Self.singleBundleRoundBound))"))
		#expect(plugin.contains("pinned constant (run-dir reproof C5-C-fix d63cb23; not re-buildable in-repo)"))
		#expect(plugin.contains("pad(\"slot-09 reproof\", 18)"))
		// the in-repo bundle row (measured 474,041 → override 478,800) is under the
		// ceiling, so the shipped build passes the cap.
		#expect(IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"] == 475_501)
		#expect(IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"] == 480_300)
		#expect(480_300 <= IslandBudgetModel.singleBundleCeiling)
	}

	@Test("webui-islands.json allowances: the plugin parses the additive key and a built-in pin wins")
	func declaredAllowancesParsingPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("static func declaredAllowances(in packageDir: URL) -> [String: Int]"))
		#expect(plugin.contains("let url = packageDir.appendingPathComponent(\"webui-islands.json\")"))
		#expect(plugin.contains("let raw = root[\"allowances\"] as? [String: Any]"))
		#expect(plugin.contains("guard !module.isEmpty, let pin = value as? Int, pin >= 0 else { continue }"))
		// the file keeps schema 1; the island plugin's decoder ignores the additive key.
		let islandPlugin = try Self.source(Self.islandPluginPath)
		#expect(islandPlugin.contains("private struct SharedModuleDeclaration: Decodable {"))
		#expect(islandPlugin.contains("let sharedModules: [String]?"))
		// the merge semantics live in IslandBudgetModel and are pinned by
		// IslandBudgetModelTests.declaredAllowancesMerge: a declared row fills only a
		// module the built-in table does not name.
		#expect(IslandBudgetModel.effectiveAllowances(declared: ["SpecCapabilities": 12_300])["SpecCapabilities"] == 12_300)
		#expect(IslandBudgetModel.effectiveAllowances(declared: ["WebUIChartSpec": 1])["WebUIChartSpec"] == 356_400)
		// the merge is threaded into every per-artifact budget (island and bundle).
		#expect(plugin.contains("let allowances = Self.islandModuleAllowances.merging("))
		#expect(plugin.contains("if let pin = allowances[module] {"))
	}

	// MARK: - WA-HR3 budget-side fixes (WA-21)

	@Test("the build root is threaded through the manifest, receipts and islands (WA-HR3 HIGH 2)")
	func buildRootThreading() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the CLI/env root, resolved against the package dir.
		#expect(plugin.contains("case \"--build-root\":"))
		#expect(!plugin.contains("case \"--build-root\", \"--scratch-path\":"))
		// WA-HR3 L10: `--scratch-path` belongs to swiftpm, not this plugin — it is
		// refused as an unknown argument instead of grading `<pkg>/.build` silently.
		#expect(plugin.contains("unknown budget argument '\\(argument)' — usage: plugin budget [--build-root <dir>] [--strict]"))
		#expect(plugin.contains("ProcessInfo.processInfo.environment[\"WEBUI_BUDGET_BUILD_ROOT\"]"))
		#expect(plugin.contains("ProcessInfo.processInfo.environment[\"WEBUI_BUDGET_STRICT\"] == \"1\""))
		#expect(plugin.contains("case \"--strict\":"))
		#expect(plugin.contains("struct Roots"))
		#expect(plugin.contains("var outputs: URL { scratch.appendingPathComponent(\"plugins\").appendingPathComponent(\"outputs\") }"))
		#expect(plugin.contains("static func servedManifest(roots: Roots) -> ServedManifest?"))
		#expect(plugin.contains("static func embedReceipts(roots: Roots) -> [URL]"))
		#expect(plugin.contains("let roots = Roots(packageDir: packageDir, scratch: scratch)"))
		// no hardcoded `.build` manifest lookup remains.
		#expect(!plugin.contains("Self.servedManifest(in: packageDir)"))
		#expect(!plugin.contains("Self.embedReceipts(in: packageDir)"))
		// strict mode refuses a nil served manifest instead of falling back to working*.
		#expect(plugin.contains("if manifest == nil && strict {"))
		#expect(plugin.contains("refusing to grade a build with no served manifest"))
		// the release gate passes the scratch it built with (the freeze rung is WA-22's).
		let gate = try Self.source("Plugins/WebUIGatePlugin/WebUIGatePlugin.swift")
		#expect(gate.contains("\"plugin\", \"budget\", \"--build-root\", scratchPath, \"--strict\","))
		#expect(gate.contains("label: \"kernel freeze\""))
		#expect(!gate.contains("WA-22 adds the freeze rung beside"))
	}

	@Test("non-strict runs print a loud STALE/N-A note for every skipped check (WA-HR3 L11)")
	func nonStrictNotes() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("var nonStrictNotes: [String] = []"))
		#expect(plugin.contains("STALE-NOT-CHECKED: staleness (a manifest input newer than AssetsManifest.json, a deleted source, a shard-set mismatch) is only checked in strict mode — pass --strict"))
		#expect(plugin.contains("N-A: AssetsManifest.json carries no shardInstaller row — folding the pinned"))
		#expect(plugin.contains("N-A: \\(fold.gzMissing) member(s) carry no gzip measurement — the aggregate gzip column reads n/a"))
		#expect(plugin.contains("N-A: \\(fold.brMissing) member(s) carry no brotli measurement — the aggregate brotli column reads n/a"))
		#expect(plugin.contains("for note in nonStrictNotes {"))
		#expect(plugin.contains("print(\"  note: \" + note)"))
		// strict still breaches on the same conditions.
		#expect(plugin.contains("if fold.gzMissing > 0 && strict {"))
		#expect(plugin.contains("if fold.brMissing > 0 && strict {"))
	}

	@Test("expected sets per section and strict staleness breach (WA-HR3 M2)")
	func expectedSetsAndStaleness() throws {
		let plugin = try Self.source(Self.pluginPath)
		// islands + bundles: the package's Island/Bundle targets, the manifest's entries,
		// the recorded bytes and the on-disk size.
		#expect(plugin.contains("no islands[] entry in IslandsManifest.json (and no bundle member shadows '\\(name)')"))
		#expect(plugin.contains("no bundles[] entry in IslandsManifest.json"))
		#expect(plugin.contains("named by IslandsManifest.json but no Island target in the package"))
		#expect(plugin.contains("named by IslandsManifest.json but no Bundle target in the package"))
		#expect(plugin.contains("record says \\(entry.bytes) bytes, \\(expectedName) is \\(size) — stale manifest record"))
		// page shards: the scope list page-scopes.txt declares.
		#expect(plugin.contains("static func pageScopeNames(in assets: URL) -> [String]"))
		#expect(plugin.contains("declared by page-scopes.txt but missing from AssetsManifest.json shards[]"))
		#expect(plugin.contains("in AssetsManifest.json shards[] but not declared by page-scopes.txt"))
		#expect(plugin.contains("designer/assets/page-scopes.txt: missing or declares no scopes"))
		// embed receipts: at least one, every one readable, passkeys carried.
		#expect(plugin.contains("no EmbedReceipt.json under \\(roots.outputs.path) — expected at least the WebUIAuth passkeys receipt"))
		#expect(plugin.contains("unreadable or malformed EmbedReceipt.json"))
		#expect(plugin.contains("no embed receipt carries it"))
		// staleness: the manifest records its inputs; strict breaches when a source is newer.
		#expect(plugin.contains("var inputs: [String]"))
		#expect(plugin.contains("if strict, let manifest {"))
		#expect(plugin.contains("carries no inputs[] — the manifest predates the staleness record (rebuild)"))
		#expect(plugin.contains("newer than AssetsManifest.json — stale manifest (rebuild)"))
		#expect(plugin.contains("missing on disk — the served manifest is stale (rebuild)"))
		#expect(plugin.contains("shards on disk \\(onDiskFeatures) != AssetsManifest.json clientModules \\(recordedFeatures) — stale manifest (rebuild)"))
		// the writer records the inputs it read.
		let writer = try Self.source("Sources/WebUITool/Assets.swift")
		#expect(writer.contains("let payload: [String: Any] = [\"served\": served, \"inputs\": inputs]"))
		#expect(writer.contains("static func packageRelative(_ path: String, root: URL) -> String"))
	}

	@Test("bundle/artifact paths resolve under the budgeted out dir (WA-HR3 M3)")
	func manifestPathValidationPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the budget compares the resolved path, not the basename.
		#expect(plugin.contains("guard resolved.path == expectedURL.path else {"))
		#expect(plugin.contains("resolves to \\(resolved.path), not the budgeted \\(expectedURL.path)"))
		#expect(!plugin.contains("URL(fileURLWithPath: artifact).lastPathComponent"))
		// the reader (Islands.swift) refuses absolute/empty/'..'/backslash paths and
		// anything outside `.build/out/Products/Release-webassembly-wasm32/`.
		let islands = try Self.source("Sources/WebUIBuild/Islands.swift")
		#expect(islands.contains("static let artifactDirectory = \".build/out/Products/Release-webassembly-wasm32\""))
		#expect(islands.contains("static func resolve(_ path: String, against packageRoot: URL) throws -> URL"))
		#expect(islands.contains("artifact path '\\(path)' is absolute — manifest paths are package-relative"))
		#expect(islands.contains("artifact path '\\(path)' has an unsafe component '\\(component)'"))
		#expect(islands.contains("is not under \\(artifactDirectory)/ — the embed reads only the cross-build out dir"))
		// the owner map registers the bundle name (a bundle cannot shadow an island alias).
		#expect(islands.contains("var bundleNames: Set<String> = []"))
		#expect(islands.contains("bundle name '\\(bundle.name)' repeats an island name — every name owns one route"))
	}

	@Test("passkeys served == source (WA-HR3 M4) and the whole-js fold")
	func passkeysServedAsSourcePins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("static let passkeysSource = \"Sources/WebUIAuth/Assets/passkeys.js\""))
		#expect(plugin.contains("EmbedReceipt raw \\(receipt.raw) != source \\(passkeys.raw) — passkeys ships as its source bytes (M4)"))
		#expect(plugin.contains("EmbedReceipt gz \\(receipt.gz) != source gz \\(gz) — passkeys ships as its source bytes (M4)"))
		#expect(plugin.contains("fold.add(raw: data.count, gz: passkeys?.gz, br: passkeys?.br)"))
		// the freeze records passkeys served == source (no minify) on both doors.
		let freeze = try Self.source("Sources/WebUIBuild/KernelFreeze.swift")
		#expect(freeze.contains("if row.role == Role.passkeys.rawValue {"))
		#expect(freeze.contains("served = source"))
		#expect(freeze.contains("if role == .passkeys {"))
		// the embed manifest keeps no minify flag on PasskeysJS (served === source).
		let manifest = try Self.source("Sources/WebUIAuth/Assets/webui-assets.json")
		#expect(!manifest.contains("\"minify\""))
	}

	@Test("M5: a missing compressed measurement breaches in strict mode; the writer refuses it")
	func missingCompressedMeasurementPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("every pinned row carries gz and br in strict mode (M5)"))
		#expect(plugin.contains("if fold.gzMissing > 0 && strict {"))
		#expect(plugin.contains("if fold.brMissing > 0 && strict {"))
		#expect(plugin.contains("no \\(missing.joined(separator: \"/\")) measurement (M5)"))
		let writer = try Self.source("Sources/WebUITool/Assets.swift")
		#expect(writer.contains("if present && (gz == nil || br == nil) { uncompressed.append(name) }"))
		#expect(writer.contains("guard uncompressed.isEmpty else {"))
	}

	@Test("client module rows iterate the manifest's keys and the pinned table (WA-HR3 L2)")
	func clientModuleRowsFromManifestPins() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("in AssetsManifest.json clientModules with no pinned ceiling row"))
		#expect(plugin.contains("live module missing from AssetsManifest.json clientModules"))
		#expect(plugin.contains("reported retired but the build still emitted it"))
		#expect(plugin.contains("var retiredModules: [String]"))
		#expect(plugin.contains("var installer: [String: Int]?"))
		#expect(plugin.contains("shardInstaller \\(recorded[\"raw\"] ?? 0)/\\(recorded[\"gz\"] ?? 0)/\\(recorded[\"br\"] ?? 0) != pinned"))
		// the whole-js fold: 7 surfaces + 7 live modules + passkeys + installer, 15 members.
		#expect(plugin.contains("static let jsAggregateRaw = 306_700"))
		#expect(plugin.contains("static let jsAggregateGzip = 85_600"))
		#expect(plugin.contains("static let jsAggregateBrotli = 75_200"))
		#expect(plugin.contains("static let jsAggregateMembers = 15"))
		#expect(plugin.contains("if fold.members != Self.jsAggregateMembers {"))
		#expect(plugin.contains("static func headroomPin(_ measured: Int) -> Int {"))
		// D-B5-7: the receipt rows are fail-closed on a missing ceiling, and the
		// passkeys manifest pins its gzip ceiling (2,000 = headroomPin(1,862)).
		#expect(plugin.contains("embed receipt carries no ceilingBytes — every embedded asset must pin a raw ceiling (D-B5-7)"))
		#expect(plugin.contains("embed receipt carries no ceilingGzipBytes — a compressed asset must pin a gzip ceiling (D-B5-7)"))
		let authManifest = try Self.source("Sources/WebUIAuth/Assets/webui-assets.json")
		#expect(authManifest.contains("\"ceilingGzipBytes\": 2000"))
		let smokeManifest = try Self.source("Sources/WebUISmokeTest/Assets/webui-assets.json")
		#expect(smokeManifest.contains("\"ceilingBytes\": 200"))
		#expect(smokeManifest.contains("\"ceilingGzipBytes\": 200"))
	}

	// MARK: - source access

	/// the plugin's source: `WebUIBudgetPlugin.swift` split into tab-indented sibling
	/// `WebUIBudgetPlugin+*.swift` files, so a monolith path reads its whole group,
	/// filenames sorted and joined with a newline. every other path reads one file.
	private static func source(_ path: String) throws -> String {
		let url = packageRoot.appendingPathComponent(path)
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

	/// the text between a marker and the first line that is exactly `closer` (the
	/// closing bracket of a multi-line Swift array/dictionary literal).
	private static func block(after marker: String, in source: String, closer: String = "\n\t]") -> String {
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
