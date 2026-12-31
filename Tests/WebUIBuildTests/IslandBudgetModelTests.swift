import Foundation
import Testing
import WebUIBuild

/// unit tests for the floor + allowance island budget model (C4-E):
/// floor + Σ closure allowances, bundle dedupe, fail-closed unknown modules,
/// override precedence, and the width-probe shared-only closure = the floor ceiling.
@Suite("island budget model")
struct IslandBudgetModelTests {

	/// the eight shipped islands' closure modules at HEAD 45e3b31, as the budget
	/// plugin derives them from the package graph (island products keep their own
	/// module; the shared layer and other products are subtracted).
	private static let shippedClosures: [(artifact: String, closure: [String])] = [
		("WebUICanvaWorkspaceIsland.wasm", ["WebUICanvaWorkspaceIsland", "WebUICanvaWorkspace"]),
		("WebUIChartIsland.wasm", ["WebUIChartIsland", "WebUIChartSpec"]),
		("WebUICounterIsland.wasm", ["WebUICounterIsland", "WebUIIslandFixtures"]),
		("WebUIEditorIsland.wasm", ["WebUIEditorIsland", "WebUIWorkspaces"]),
		("WebUISignatureIsland.wasm", ["WebUISignatureIsland", "WebUISignaturePad"]),
		("WebUIValidateIsland.wasm", ["WebUIValidateIsland", "WebUIIslandFixtures"]),
		("WebUIWidthProbeIsland.wasm", ["WebUIWidthProbeIsland", "WebUIIslandFixtures"]),
		("WebUIWorkspacesIsland.wasm", ["WebUIWorkspacesIsland", "WebUIWorkspaces"]),
	]

	// MARK: - floor

	/// the mirror of the plugin's `headroomPin` (WA-HR3 L1): the smallest hundred at or
	/// above max(measured + 100, ceil(1% of measured)).
	private static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	@Test("the floor ceiling is headroomPin of the measured smallest island")
	func floorCeilingPin() {
		#expect(IslandBudgetModel.floorMeasured == 310_891)
		#expect(IslandBudgetModel.floorCeiling == 314_000)
		// the floor is the measured smallest island; its ceiling is the headroom
		// policy's pin of that measurement (WA-HR3 L1).
		#expect(IslandBudgetModel.floorCeiling == Self.headroomPin(IslandBudgetModel.floorMeasured))
		#expect(IslandBudgetModel.floorCeiling == 314_000)
		#expect(IslandBudgetModel.floorCeiling > IslandBudgetModel.floorMeasured)
		#expect(IslandBudgetModel.floorCeiling % 100 == 0)
		#expect(IslandBudgetModel.measuredIslandsAtHead.count == 8)
		#expect(IslandBudgetModel.measuredIslandsAtHead.values.min() == IslandBudgetModel.floorMeasured)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIWidthProbeIsland.wasm"] == IslandBudgetModel.floorMeasured)
		// the measured table is the WA-HR2-fix rebuilt measurement.
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUICanvaWorkspaceIsland.wasm"] == 517_630)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIChartIsland.wasm"] == 663_773)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUICounterIsland.wasm"] == 352_879)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIEditorIsland.wasm"] == 653_757)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUISignatureIsland.wasm"] == 400_134)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIValidateIsland.wasm"] == 353_480)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIWorkspacesIsland.wasm"] == 618_080)
	}

	// MARK: - allowance table

	@Test("every allowance pin is headroomPin of its measured delta (WA-HR3 L1)")
	func allowancePinsDeriveFromMeasurement() {
		#expect(IslandBudgetModel.allowances.count == IslandBudgetModel.allowancePins.count)
		#expect(IslandBudgetModel.allowances.count == 14)
		for allowance in IslandBudgetModel.allowances {
			if allowance.measuredDelta == 0 {
				#expect(allowance.pin == 0, "\(allowance.module)")
			} else {
				#expect(allowance.pin == Self.headroomPin(allowance.measuredDelta), "\(allowance.module)")
				#expect(allowance.pin > allowance.measuredDelta, "\(allowance.module)")
				#expect(allowance.pin - allowance.measuredDelta >= 100, "\(allowance.module)")
			}
			#expect(allowance.pin >= 0, "\(allowance.module)")
			#expect(!allowance.derivedFrom.isEmpty, "\(allowance.module)")
			#expect(IslandBudgetModel.allowancePins[allowance.module] == allowance.pin, "\(allowance.module)")
			#expect(!IslandBudgetModel.builtInSharedModules.contains(allowance.module), "\(allowance.module)")
		}
		// the nonzero deltas are measured island sizes minus the floor 310,602.
		let deltas = Dictionary(uniqueKeysWithValues: IslandBudgetModel.allowances.map { ($0.module, $0.measuredDelta) })
		#expect(deltas["WebUIChartSpec"] == 352_882)
		#expect(deltas["WebUIWorkspaces"] == 307_189)
		#expect(deltas["WebUICanvaWorkspace"] == 206_739)
		#expect(deltas["WebUISignaturePad"] == 89_243)
		#expect(deltas["WebUICounterIsland"] == 41_988)
		#expect(deltas["WebUIValidateIsland"] == 42_589)
		#expect(deltas["WebUIEditorIsland"] == 35_677)
		#expect(deltas["WebUIIslandFixtures"] == 0)
		// C6-B: the smoke bundle's feature module carries a 0 row so its closure
		// reports no unknown module (the 478,800 override stays the ceiling).
		#expect(deltas["WebUISmokeFeatures"] == 0)
		#expect(IslandBudgetModel.allowancePins["WebUISmokeFeatures"] == 0)
		// the re-pinned WA-HR3 L1 allowance rows: headroomPin of each delta.
		#expect(IslandBudgetModel.allowancePins["WebUIChartSpec"] == 356_500)
		#expect(IslandBudgetModel.allowancePins["WebUIWorkspaces"] == 310_300)
		#expect(IslandBudgetModel.allowancePins["WebUICanvaWorkspace"] == 208_900)
		#expect(IslandBudgetModel.allowancePins["WebUISignaturePad"] == 90_200)
		#expect(IslandBudgetModel.allowancePins["WebUICounterIsland"] == 42_500)
		#expect(IslandBudgetModel.allowancePins["WebUIValidateIsland"] == 43_100)
		#expect(IslandBudgetModel.allowancePins["WebUIEditorIsland"] == 36_100)
		// every delta is the measured island minus the measured floor (or, for the
		// editor, minus the workspaces island whose allowance carries the rest).
		let islands = IslandBudgetModel.measuredIslandsAtHead
		#expect(deltas["WebUIChartSpec"] == (islands["WebUIChartIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUIWorkspaces"] == (islands["WebUIWorkspacesIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUICanvaWorkspace"] == (islands["WebUICanvaWorkspaceIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUISignaturePad"] == (islands["WebUISignatureIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUICounterIsland"] == (islands["WebUICounterIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUIValidateIsland"] == (islands["WebUIValidateIsland.wasm"] ?? 0) - IslandBudgetModel.floorMeasured)
		#expect(deltas["WebUIEditorIsland"] == (islands["WebUIEditorIsland.wasm"] ?? 0) - (islands["WebUIWorkspacesIsland.wasm"] ?? 0))
	}

	@Test("every override is headroomPin of the measured artifact (WA-HR3 L1)")
	func overridesHoldTheirMeasurement() {
		#expect(IslandBudgetModel.artifactOverrides.count == 7)
		for (artifact, pin) in IslandBudgetModel.artifactOverrides {
			let measured = IslandBudgetModel.measuredIslandsAtHead[artifact]
				?? IslandBudgetModel.measuredBundlesAtHead[artifact]
			guard let measured else {
				Issue.record("override names an artifact with no measurement: \(artifact)")
				continue
			}
			#expect(pin > measured, "\(artifact): override \(pin) is not strictly above measured \(measured)")
			// WA-25 (WA-HR3 L1): every override is headroomPin of the measured
			// artifact — never a one-token window.
			#expect(pin == Self.headroomPin(measured), "\(artifact): override \(pin) != headroomPin \(Self.headroomPin(measured))")
			#expect(pin - measured >= 100, "\(artifact): override \(pin) leaves under 100 B over \(measured)")
			#expect(pin % 100 == 0, "\(artifact): override \(pin)")
		}
		#expect(IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"] == 480_300)
		// the re-pinned island rows (old -> measured -> headroomPin).
		#expect(IslandBudgetModel.artifactOverrides["WebUIChartIsland.wasm"] == 670_500)
		#expect(IslandBudgetModel.artifactOverrides["WebUICounterIsland.wasm"] == 356_500)
		#expect(IslandBudgetModel.artifactOverrides["WebUICanvaWorkspaceIsland.wasm"] == 522_900)
		#expect(IslandBudgetModel.artifactOverrides["WebUIWorkspacesIsland.wasm"] == 624_300)
		#expect(IslandBudgetModel.artifactOverrides["WebUIEditorIsland.wasm"] == 660_300)
		#expect(IslandBudgetModel.artifactOverrides["WebUISignatureIsland.wasm"] == 404_200)
		// validate and width-probe carry no override: computed only.
		#expect(IslandBudgetModel.artifactOverrides["WebUIValidateIsland.wasm"] == nil)
		#expect(IslandBudgetModel.artifactOverrides["WebUIWidthProbeIsland.wasm"] == nil)
	}

	@Test("the smoke bundle override is headroomPin of its measurement and wins over the floor-only closure")
	func smokeBundleOverride() {
		// the smoke bundle's closure is the shared layer plus the fixtures module
		// (allowance 0) and the feature module (allowance 0, added at C6-B), so the
		// computed ceiling is the floor-only 313,800 while the artifact is larger —
		// the override is what the gate judges it by.
		let measured = IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"]
		#expect(measured == 475_485)
		let override = IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"]
		#expect(override == 480_300)
		#expect(override == Self.headroomPin(measured ?? 0))
		#expect((override ?? 0) > (measured ?? 0))
		// the bundle is not an island: it never enters the floor or the island table.
		#expect(IslandBudgetModel.measuredIslandsAtHead.count == 8)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUISmokeBundle.wasm"] == nil)
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: ["WebUIIslandFixtures", "WebUISmokeFeatures"]
		)
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling)
		#expect(budget.computedCeiling == 314_000)
		// both closure modules carry a 0 allowance row (C6-B closed the
		// `WebUISmokeFeatures unknown` wording): nothing is unknown, the override
		// still wins, and the report names both components.
		#expect(budget.unknownModules.isEmpty)
		#expect(budget.override == 480_300)
		#expect(budget.ceiling == 480_300)
		#expect(budget.pinned == "≤ 480300 override (computed 314000 = floor 314000 + WebUIIslandFixtures 0 + WebUISmokeFeatures 0)")
	}

	// MARK: - the single-bundle ceiling

	@Test("the single-bundle ceiling is the wave-c ratified number and the slot-09 reproof sits under it")
	func singleBundleCeilingPins() {
		// the wave-c journal §1.10/§4.2 measured-union ceiling for the 4-member
		// slot-09 bundle (2,085,829 → 1,346,331, −35.5%) — the number the wave-d
		// journal ("consuming wave c" 2) calls the ratified single-bundle ceiling.
		#expect(IslandBudgetModel.singleBundleCeiling == 1_346_331)
		#expect(IslandBudgetModel.singleBundleRoundBound == 1_350_000)
		// the exact pin sits at or below the ~1.35 MB the plan/journal quotes.
		#expect(IslandBudgetModel.singleBundleCeiling <= IslandBudgetModel.singleBundleRoundBound)
		#expect(IslandBudgetModel.singleBundleCeilingSource.contains("wave-c journal"))
		// the slot-09 SpecAppBundle reproof (C5-C-fix d63cb23) is pinned as constants
		// with provenance: the reproof lives in the run dir
		// (scratch/C5-C/reproof, replies/C5-C-fix.json) and is NOT re-buildable
		// in-repo — this test re-derives nothing, it asserts the pinned row sits
		// under the ceiling and carries the recorded shape.
		#expect(IslandBudgetModel.singleBundleReproofArtifact == "SpecAppBundle.wasm")
		#expect(IslandBudgetModel.singleBundleReproofMeasured == 818_277)
		#expect(IslandBudgetModel.singleBundleReproofGzip == 300_257)
		#expect(IslandBudgetModel.singleBundleReproofMembers == 4)
		#expect(IslandBudgetModel.singleBundleReproofFetches == 1)
		#expect(IslandBudgetModel.singleBundleReproofMemberNames == ["beam-curve", "chart", "load-step", "section-spec"])
		#expect(IslandBudgetModel.singleBundleReproofBefore == 1_792_232)
		#expect(IslandBudgetModel.singleBundleBaseline == 2_085_829)
		#expect(IslandBudgetModel.singleBundleReproofDeltaPercent == -54.3)
		#expect(IslandBudgetModel.singleBundleReproofBaselineDeltaPercent == -60.8)
		#expect(IslandBudgetModel.singleBundleReproofMeasured <= IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.singleBundleReproofMeasured < IslandBudgetModel.singleBundleReproofBefore)
		#expect(IslandBudgetModel.singleBundleReproofMeasured < IslandBudgetModel.singleBundleBaseline)
		// the in-repo bundle row sits under the ceiling too: measured 474,041 →
		// override 478,800 (headroomPin) ≤ 1,346,331.
		let smokeOverride = IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"] ?? 0
		#expect(smokeOverride == 480_300)
		#expect(smokeOverride <= IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: smokeOverride) == smokeOverride)
		// the tighter of the two applies: an artifact pin above the single-bundle
		// ceiling is capped by it, and a per-artifact pin below stays the ceiling.
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: 2_000_000) == IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: 818_277) == 818_277)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: 1_346_331) == 1_346_331)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: 1_346_332) == 1_346_331)
		// every shipped island override stays under the single-bundle ceiling (the
		// cap is a bundle rule; nothing in the per-island table crosses it).
		for (artifact, pin) in IslandBudgetModel.artifactOverrides {
			#expect(pin <= IslandBudgetModel.singleBundleCeiling, "\(artifact): \(pin)")
		}
	}

	@Test("declared consumer allowances fill only modules the built-in table does not name")
	func declaredAllowancesMerge() {
		// a consumer's own capability module gets a row from webui-islands.json
		// `allowances`; the built-in pins keep their values.
		let merged = IslandBudgetModel.effectiveAllowances(declared: ["SpecCapabilities": 12_300])
		#expect(merged["SpecCapabilities"] == 12_300)
		#expect(merged["WebUIChartSpec"] == 356_500)
		#expect(merged.count == IslandBudgetModel.allowancePins.count + 1)
		// a declared row for a built-in module is ignored — the file cannot weaken a
		// repo pin (nor tighten one out from under the measurement).
		let weakened = IslandBudgetModel.effectiveAllowances(declared: ["WebUIChartSpec": 1_000])
		#expect(weakened["WebUIChartSpec"] == 356_500)
		#expect(weakened == IslandBudgetModel.allowancePins)
		// negative or empty-name rows are dropped, so the module stays unknown and the
		// closure fails closed.
		let invalid = IslandBudgetModel.effectiveAllowances(declared: ["Bad": -5, "": 100])
		#expect(invalid["Bad"] == nil)
		#expect(invalid[""] == nil)
		#expect(invalid == IslandBudgetModel.allowancePins)
		// the merged table is what a bundle closure budget sums: a bundle linking a
		// consumer module computes floor + the declared pin.
		let budget = IslandBudgetModel.budget(
			artifact: "SpecAppBundle.wasm",
			closure: ["SpecCapabilities"],
			overrides: [:],
			allowances: merged
		)
		#expect(budget.unknownModules.isEmpty)
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling + 12_300)
		#expect(budget.ceiling == IslandBudgetModel.floorCeiling + 12_300)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: budget.ceiling ?? 0) == IslandBudgetModel.floorCeiling + 12_300)
		// without the declared row the same closure is UNPINNED.
		let unknown = IslandBudgetModel.budget(
			artifact: "SpecAppBundle.wasm",
			closure: ["SpecCapabilities"],
			overrides: [:],
			allowances: IslandBudgetModel.allowancePins
		)
		#expect(unknown.unknownModules == ["SpecCapabilities"])
		#expect(unknown.ceiling == nil)
	}

	// MARK: - floor + allowance arithmetic

	@Test("computed ceiling = floor ceiling + the sum of the closure modules' allowances")
	func floorPlusAllowanceArithmetic() {
		let allowances = ["A": 1_200, "B": 3_400]
		let budget = IslandBudgetModel.budget(
			artifact: "X.wasm",
			closure: ["A", "B"],
			overrides: [:],
			allowances: allowances
		)
		#expect(budget.modules == ["A", "B"])
		#expect(budget.unknownModules.isEmpty)
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling + 1_200 + 3_400)
		#expect(budget.computedCeiling == 318_600)
		#expect(budget.components == "floor 314000 + A 1200 + B 3400")
		#expect(budget.override == nil)
		#expect(budget.ceiling == 318_600)
		#expect(budget.pinned == "≤ 318600 = floor 314000 + A 1200 + B 3400")
	}

	@Test("the eight shipped islands compute ceilings at or above their measured sizes")
	func shippedIslandsCeilings() {
		let expected: [String: Int] = [
			"WebUICanvaWorkspaceIsland.wasm": 522_900,
			"WebUIChartIsland.wasm": 670_500,
			"WebUICounterIsland.wasm": 356_500,
			"WebUIEditorIsland.wasm": 660_400,
			"WebUISignatureIsland.wasm": 404_200,
			"WebUIValidateIsland.wasm": 357_100,
			"WebUIWidthProbeIsland.wasm": 314_000,
			"WebUIWorkspacesIsland.wasm": 624_300,
		]
		#expect(Self.shippedClosures.count == 8)
		for (artifact, closure) in Self.shippedClosures {
			let budget = IslandBudgetModel.budget(artifact: artifact, closure: closure)
			let measured = IslandBudgetModel.measuredIslandsAtHead[artifact] ?? 0
			#expect(budget.unknownModules.isEmpty, "\(artifact): \(budget.unknownModules)")
			#expect(budget.computedCeiling == expected[artifact], "\(artifact): \(budget.computedCeiling)")
			#expect(budget.computedCeiling >= measured, "\(artifact): \(budget.computedCeiling) < \(measured)")
			#expect(budget.computedCeiling % 100 == 0, "\(artifact): \(budget.computedCeiling)")
			#expect(budget.ceiling != nil, "\(artifact)")
			#expect((budget.ceiling ?? 0) >= measured, "\(artifact)")
			// WA-HR3 L1: the computed ceiling carries at least the floor allowance and
			// the headroom policy's headroom (100 B over the measurement).
			#expect(budget.computedCeiling - measured >= 100, "\(artifact): \(budget.computedCeiling - measured)")
			if artifact == "WebUIWidthProbeIsland.wasm" {
				#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling)
			}
			// every override is headroomPin of the measurement and stays the tighter
			// pin (at or below the computed floor + allowance ceiling).
			if let override = IslandBudgetModel.artifactOverrides[artifact] {
				#expect(override == Self.headroomPin(measured), "\(artifact): override \(override)")
				#expect(override <= budget.computedCeiling, "\(artifact): override \(override) > computed \(budget.computedCeiling)")
			}
		}
	}

	// MARK: - bundle dedupe

	@Test("a bundle's member set dedupes shared closure modules before summing allowances")
	func bundleMemberSetDedupes() {
		let allowances = ["A": 1_000, "B": 2_000, "Shared": 300]
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: ["B", "A", "B", "Shared", "A", "Shared"],
			overrides: [:],
			allowances: allowances
		)
		#expect(budget.modules == ["A", "B", "Shared"])
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling + 1_000 + 2_000 + 300)
		#expect(budget.computedCeiling == 317_300)
		// the duplicated modules are counted once, not once per member path.
		#expect(budget.components == "floor 314000 + A 1000 + B 2000 + Shared 300")
	}

	@Test("a bundle closure drops product modules and dedupes modules two members reach")
	func bundleClosureClassification() {
		let targets: Set<String> = [
			"WebUISmokeBundle", "WebUICapA", "WebUICapB", "WebUIShared",
			"WebUIClientRuntime", "WebUIWire",
		]
		let edges: [String: [String]] = [
			"WebUISmokeBundle": ["WebUIClientRuntime", "WebUICapA", "WebUICapB"],
			"WebUICapA": ["WebUIShared", "WebUIWire"],
			"WebUICapB": ["WebUIShared", "WebUIWire"],
			"WebUIShared": ["WebUIWire"],
			"WebUIClientRuntime": ["WebUIWire"],
			"WebUIWire": [],
		]
		let modules = IslandBudgetModel.closureModules(
			product: "WebUISmokeBundle",
			edges: edges,
			packageTargets: targets,
			shared: IslandBudgetModel.builtInSharedModules
		)
		#expect(modules == ["WebUICapA", "WebUICapB", "WebUIShared"])
		#expect(!modules.contains("WebUISmokeBundle"), "the bundle's own module is glue, not a capability")
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: modules,
			overrides: [:],
			allowances: ["WebUICapA": 10_000, "WebUICapB": 20_000, "WebUIShared": 5_000]
		)
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling + 35_000)
	}

	@Test("an island keeps its own executable module and never another product's")
	func islandClosureClassification() {
		let targets: Set<String> = [
			"WebUICounterIsland", "WebUIChartIsland", "WebUIIslandFixtures",
			"WebUIClientRuntime", "WebUIWire",
		]
		let edges: [String: [String]] = [
			"WebUICounterIsland": ["WebUIClientRuntime", "WebUIIslandFixtures", "WebUIChartIsland"],
			"WebUIIslandFixtures": ["WebUIWire"],
			"WebUIClientRuntime": ["WebUIWire"],
			"WebUIWire": [],
		]
		let modules = IslandBudgetModel.closureModules(
			product: "WebUICounterIsland",
			edges: edges,
			packageTargets: targets,
			shared: IslandBudgetModel.builtInSharedModules
		)
		#expect(modules == ["WebUICounterIsland", "WebUIIslandFixtures"])
		#expect(!modules.contains("WebUIChartIsland"))
		#expect(!modules.contains("WebUIWire"))
		#expect(!modules.contains("WebUIClientRuntime"))
	}

	@Test("the real counter/validate/width-probe closures share WebUIIslandFixtures and stay distinct")
	func smokeIslandClosures() {
		let targets: Set<String> = [
			"WebUICounterIsland", "WebUIValidateIsland", "WebUIWidthProbeIsland",
			"WebUIIslandFixtures", "WebUIClientRuntime", "WebUIWire",
		]
		let edges: [String: [String]] = [
			"WebUICounterIsland": ["WebUIClientRuntime", "WebUIIslandFixtures"],
			"WebUIValidateIsland": ["WebUIClientRuntime", "WebUIIslandFixtures", "WebUIWire"],
			"WebUIWidthProbeIsland": ["WebUIClientRuntime", "WebUIIslandFixtures"],
			"WebUIIslandFixtures": ["WebUIWire"],
			"WebUIClientRuntime": ["WebUIWire"],
			"WebUIWire": [],
		]
		#expect(IslandBudgetModel.closureModules(
			product: "WebUICounterIsland", edges: edges,
			packageTargets: targets, shared: IslandBudgetModel.builtInSharedModules
		) == ["WebUICounterIsland", "WebUIIslandFixtures"])
		#expect(IslandBudgetModel.closureModules(
			product: "WebUIValidateIsland", edges: edges,
			packageTargets: targets, shared: IslandBudgetModel.builtInSharedModules
		) == ["WebUIValidateIsland", "WebUIIslandFixtures"].sorted())
		#expect(IslandBudgetModel.closureModules(
			product: "WebUIWidthProbeIsland", edges: edges,
			packageTargets: targets, shared: IslandBudgetModel.builtInSharedModules
		) == ["WebUIWidthProbeIsland", "WebUIIslandFixtures"].sorted())
	}

	// MARK: - unknown module fail-closed

	@Test("a closure module with no allowance and no override fails closed naming the module")
	func unknownModuleFailsClosed() {
		let budget = IslandBudgetModel.budget(
			artifact: "WebUIMysteryIsland.wasm",
			closure: ["A", "WebUINewCapability"],
			overrides: [:],
			allowances: ["A": 1_000]
		)
		#expect(budget.unknownModules == ["WebUINewCapability"])
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling + 1_000)
		#expect(budget.override == nil)
		#expect(budget.ceiling == nil)
		#expect(budget.pinned.contains("UNPINNED"))
		#expect(budget.pinned.contains("WebUINewCapability"))
		#expect(budget.components.contains("WebUINewCapability unknown"))
	}

	@Test("an override covers an unknown closure module but still reports it")
	func overrideCoversUnknownModule() {
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: ["WebUIIslandFixtures", "WebUIBundleGlue"],
			overrides: ["WebUISmokeBundle.wasm": 500_000],
			allowances: ["WebUIIslandFixtures": 0]
		)
		#expect(budget.unknownModules == ["WebUIBundleGlue"])
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling)
		#expect(budget.override == 500_000)
		#expect(budget.ceiling == 500_000)
		#expect(budget.pinned.contains("override"))
		#expect(budget.components.contains("WebUIBundleGlue unknown"))
	}

	// MARK: - override precedence

	@Test("an artifact override wins over the computed ceiling")
	func overridePrecedence() {
		let chart = IslandBudgetModel.budget(
			artifact: "WebUIChartIsland.wasm",
			closure: ["WebUIChartIsland", "WebUIChartSpec"]
		)
		#expect(chart.computedCeiling == 670_500)
		// the override equals headroomPin of the measurement and the computed
		// floor + allowance ceiling after the v2 chart re-pin.
		#expect(chart.override == 670_500)
		#expect(chart.ceiling == 670_500)
		#expect(chart.pinned == "≤ 670500 override (computed 670500 = floor 314000 + WebUIChartIsland 0 + WebUIChartSpec 356500)")

		// no override: validate takes the computed ceiling.
		let validate = IslandBudgetModel.budget(
			artifact: "WebUIValidateIsland.wasm",
			closure: ["WebUIValidateIsland", "WebUIIslandFixtures"]
		)
		#expect(validate.computedCeiling == 357_100)
		#expect(validate.override == nil)
		#expect(validate.ceiling == 357_100)
		#expect(validate.pinned == "≤ 357100 = floor 314000 + WebUIIslandFixtures 0 + WebUIValidateIsland 43100")

		// precedence over a lower computed ceiling (the shipped overrides now sit one
		// hundred below their computed values, so the property is pinned on a
		// synthetic table).
		let synthetic = IslandBudgetModel.budget(
			artifact: "WebUIChartIsland.wasm",
			closure: ["WebUIChartIsland", "WebUIChartSpec"],
			overrides: ["WebUIChartIsland.wasm": 700_000],
			allowances: IslandBudgetModel.allowancePins
		)
		#expect(synthetic.computedCeiling == 670_500)
		#expect(synthetic.override == 700_000)
		#expect(synthetic.ceiling == 700_000)
		#expect(synthetic.pinned == "≤ 700000 override (computed 670500 = floor 314000 + WebUIChartIsland 0 + WebUIChartSpec 356500)")
	}

	// MARK: - width probe = floor

	@Test("the width probe's shared-only closure computes to the floor ceiling")
	func widthProbeSharedOnlyClosure() {
		// a closure with no allowance-bearing module at all: the floor ceiling exactly.
		let empty = IslandBudgetModel.budget(
			artifact: "WebUIWidthProbeIsland.wasm",
			closure: [],
			overrides: [:],
			allowances: IslandBudgetModel.allowancePins
		)
		#expect(empty.modules.isEmpty)
		#expect(empty.computedCeiling == IslandBudgetModel.floorCeiling)
		#expect(empty.ceiling == IslandBudgetModel.floorCeiling)
		#expect(empty.pinned == "≤ 314000 = floor 314000")

		// the closure rule over a shared-only graph leaves nothing to allow.
		let targets: Set<String> = ["WebUIWidthProbeIsland", "WebUIClientRuntime", "WebUIWire"]
		let edges: [String: [String]] = [
			"WebUIWidthProbeIsland": ["WebUIClientRuntime", "WebUIWire"],
			"WebUIClientRuntime": ["WebUIWire"],
			"WebUIWire": [],
		]
		let closure = IslandBudgetModel.closureModules(
			product: "WebUIWidthProbeIsland",
			edges: edges,
			packageTargets: targets,
			shared: IslandBudgetModel.builtInSharedModules
		)
		#expect(closure == ["WebUIWidthProbeIsland"])
		let sharedOnly = IslandBudgetModel.budget(
			artifact: "WebUIWidthProbeIsland.wasm",
			closure: closure
		)
		#expect(sharedOnly.computedCeiling == IslandBudgetModel.floorCeiling)

		// the shipped closure (its own module + the fixtures module, both pinned 0).
		let shipped = IslandBudgetModel.budget(
			artifact: "WebUIWidthProbeIsland.wasm",
			closure: ["WebUIWidthProbeIsland", "WebUIIslandFixtures"]
		)
		#expect(shipped.computedCeiling == IslandBudgetModel.floorCeiling)
		#expect(shipped.ceiling == IslandBudgetModel.floorCeiling)
		#expect(shipped.override == nil)
	}
}
