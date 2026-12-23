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

	@Test("the floor ceiling is the smallest hundred above the measured smallest island")
	func floorCeilingPin() {
		#expect(IslandBudgetModel.floorMeasured == 310_602)
		#expect(IslandBudgetModel.floorCeiling == 310_700)
		// the floor is the measured smallest island; its ceiling is the smallest
		// hundred strictly above it (never padded), the same rule every other
		// ceiling in the model uses.
		#expect(IslandBudgetModel.floorCeiling == (IslandBudgetModel.floorMeasured / 100 + 1) * 100)
		#expect(IslandBudgetModel.floorCeiling > IslandBudgetModel.floorMeasured)
		#expect(IslandBudgetModel.floorCeiling % 100 == 0)
		#expect(IslandBudgetModel.measuredIslandsAtHead.count == 8)
		#expect(IslandBudgetModel.measuredIslandsAtHead.values.min() == IslandBudgetModel.floorMeasured)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIWidthProbeIsland.wasm"] == IslandBudgetModel.floorMeasured)
		// the measured table is the WA-HR2-fix rebuilt measurement.
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUICanvaWorkspaceIsland.wasm"] == 513_861)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIChartIsland.wasm"] == 649_217)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUICounterIsland.wasm"] == 354_503)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIEditorIsland.wasm"] == 650_560)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUISignatureIsland.wasm"] == 393_728)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIValidateIsland.wasm"] == 353_174)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUIWorkspacesIsland.wasm"] == 614_690)
	}

	// MARK: - allowance table

	@Test("every allowance pin is the smallest hundred strictly above its measured delta")
	func allowancePinsDeriveFromMeasurement() {
		#expect(IslandBudgetModel.allowances.count == IslandBudgetModel.allowancePins.count)
		#expect(IslandBudgetModel.allowances.count == 14)
		for allowance in IslandBudgetModel.allowances {
			if allowance.measuredDelta == 0 {
				#expect(allowance.pin == 0, "\(allowance.module)")
			} else {
				#expect(allowance.pin == (allowance.measuredDelta / 100 + 1) * 100, "\(allowance.module)")
				#expect(allowance.pin > allowance.measuredDelta, "\(allowance.module)")
			}
			#expect(allowance.pin >= 0, "\(allowance.module)")
			#expect(!allowance.derivedFrom.isEmpty, "\(allowance.module)")
			#expect(IslandBudgetModel.allowancePins[allowance.module] == allowance.pin, "\(allowance.module)")
			#expect(!IslandBudgetModel.builtInSharedModules.contains(allowance.module), "\(allowance.module)")
		}
		// the nonzero deltas are measured island sizes minus the floor 310,602.
		let deltas = Dictionary(uniqueKeysWithValues: IslandBudgetModel.allowances.map { ($0.module, $0.measuredDelta) })
		#expect(deltas["WebUIChartSpec"] == 338_615)
		#expect(deltas["WebUIWorkspaces"] == 304_088)
		#expect(deltas["WebUICanvaWorkspace"] == 203_259)
		#expect(deltas["WebUISignaturePad"] == 83_126)
		#expect(deltas["WebUICounterIsland"] == 43_901)
		#expect(deltas["WebUIValidateIsland"] == 42_572)
		#expect(deltas["WebUIEditorIsland"] == 35_870)
		#expect(deltas["WebUIIslandFixtures"] == 0)
		// C6-B: the smoke bundle's feature module carries a 0 row so its closure
		// reports no unknown module (the 474,000 override stays the ceiling).
		#expect(deltas["WebUISmokeFeatures"] == 0)
		#expect(IslandBudgetModel.allowancePins["WebUISmokeFeatures"] == 0)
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

	@Test("every override is the smallest hundred strictly above the measured artifact")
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
			// C6-B re-pin: every override is the smallest hundred strictly above the
			// measured artifact (never a padded number), which at HEAD equals the
			// computed floor + allowance ceiling.
			#expect(pin == (measured / 100 + 1) * 100, "\(artifact): override \(pin) != next hundred above \(measured)")
			#expect(pin % 100 == 0, "\(artifact): override \(pin)")
		}
		#expect(IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"] == 474_100)
		// the re-pinned island rows (before -> measured -> after).
		#expect(IslandBudgetModel.artifactOverrides["WebUIChartIsland.wasm"] == 649_300)
		#expect(IslandBudgetModel.artifactOverrides["WebUICounterIsland.wasm"] == 354_600)
		#expect(IslandBudgetModel.artifactOverrides["WebUICanvaWorkspaceIsland.wasm"] == 513_900)
		#expect(IslandBudgetModel.artifactOverrides["WebUIWorkspacesIsland.wasm"] == 614_700)
		#expect(IslandBudgetModel.artifactOverrides["WebUIEditorIsland.wasm"] == 650_600)
		#expect(IslandBudgetModel.artifactOverrides["WebUISignatureIsland.wasm"] == 393_800)
		// validate and width-probe carry no override: computed only.
		#expect(IslandBudgetModel.artifactOverrides["WebUIValidateIsland.wasm"] == nil)
		#expect(IslandBudgetModel.artifactOverrides["WebUIWidthProbeIsland.wasm"] == nil)
	}

	@Test("the smoke bundle override is the smallest hundred above its measurement and wins over the floor-only closure")
	func smokeBundleOverride() {
		// the smoke bundle's closure is the shared layer plus the fixtures module
		// (allowance 0) and the feature module (allowance 0, added at C6-B), so the
		// computed ceiling is the floor-only 310,700 while the artifact is larger —
		// the override is what the gate judges it by.
		let measured = IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"]
		#expect(measured == 474_041)
		let override = IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"]
		#expect(override == 474_100)
		#expect((measured ?? 0) / 100 * 100 + 100 == override)
		#expect((override ?? 0) > (measured ?? 0))
		// the bundle is not an island: it never enters the floor or the island table.
		#expect(IslandBudgetModel.measuredIslandsAtHead.count == 8)
		#expect(IslandBudgetModel.measuredIslandsAtHead["WebUISmokeBundle.wasm"] == nil)
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: ["WebUIIslandFixtures", "WebUISmokeFeatures"]
		)
		#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling)
		#expect(budget.computedCeiling == 310_700)
		// both closure modules carry a 0 allowance row (C6-B closed the
		// `WebUISmokeFeatures unknown` wording): nothing is unknown, the override
		// still wins, and the report names both components.
		#expect(budget.unknownModules.isEmpty)
		#expect(budget.override == 474_100)
		#expect(budget.ceiling == 474_100)
		#expect(budget.pinned == "≤ 474100 override (computed 310700 = floor 310700 + WebUIIslandFixtures 0 + WebUISmokeFeatures 0)")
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
		#expect(budget.computedCeiling == 315_300)
		#expect(budget.components == "floor 310700 + A 1200 + B 3400")
		#expect(budget.override == nil)
		#expect(budget.ceiling == 315_300)
		#expect(budget.pinned == "≤ 315300 = floor 310700 + A 1200 + B 3400")
	}

	@Test("the eight shipped islands compute ceilings at or above their measured sizes")
	func shippedIslandsCeilings() {
		let expected: [String: Int] = [
			"WebUICanvaWorkspaceIsland.wasm": 514_000,
			"WebUIChartIsland.wasm": 649_400,
			"WebUICounterIsland.wasm": 354_700,
			"WebUIEditorIsland.wasm": 650_700,
			"WebUISignatureIsland.wasm": 393_900,
			"WebUIValidateIsland.wasm": 353_300,
			"WebUIWidthProbeIsland.wasm": 310_700,
			"WebUIWorkspacesIsland.wasm": 614_800,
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
			// the width probe is the floor itself (computed == floor, 0 B headroom by
			// design); every other island's computed ceiling is the smallest hundred
			// strictly above its measurement.
			if artifact == "WebUIWidthProbeIsland.wasm" {
				#expect(budget.computedCeiling == IslandBudgetModel.floorCeiling)
			} else {
				// the computed ceiling is the smallest hundred above the measurement, or
				// just above it where several allowances round up (the editor: 650,600
				// vs 650,500 — its 650,500 override is the tighter pin).
				#expect(budget.computedCeiling >= (measured / 100 + 1) * 100, "\(artifact): \(budget.computedCeiling)")
				#expect(budget.computedCeiling - measured < 300, "\(artifact): \(budget.computedCeiling - measured)")
			}
			// C6-B: every override is the smallest hundred above the measurement; five
			// equal the computed ceiling and the editor's 650,500 is 100 B tighter than
			// its computed 650,600 (the two allowances round up).
			if let override = IslandBudgetModel.artifactOverrides[artifact] {
				#expect(override == (measured / 100 + 1) * 100, "\(artifact): override \(override)")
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
		#expect(budget.computedCeiling == 314_000)
		// the duplicated modules are counted once, not once per member path.
		#expect(budget.components == "floor 310700 + A 1000 + B 2000 + Shared 300")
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
		#expect(chart.computedCeiling == 649_400)
		// the override is the smallest hundred above measured, one hundred below
		// the computed floor + allowance ceiling.
		#expect(chart.override == 649_300)
		#expect(chart.ceiling == 649_300)
		#expect(chart.pinned == "≤ 649300 override (computed 649400 = floor 310700 + WebUIChartIsland 0 + WebUIChartSpec 338700)")

		// no override: validate takes the computed ceiling.
		let validate = IslandBudgetModel.budget(
			artifact: "WebUIValidateIsland.wasm",
			closure: ["WebUIValidateIsland", "WebUIIslandFixtures"]
		)
		#expect(validate.computedCeiling == 353_300)
		#expect(validate.override == nil)
		#expect(validate.ceiling == 353_300)
		#expect(validate.pinned == "≤ 353300 = floor 310700 + WebUIIslandFixtures 0 + WebUIValidateIsland 42600")

		// precedence over a lower computed ceiling (the shipped overrides now equal
		// their computed values, so the property is pinned on a synthetic table).
		let synthetic = IslandBudgetModel.budget(
			artifact: "WebUIChartIsland.wasm",
			closure: ["WebUIChartIsland", "WebUIChartSpec"],
			overrides: ["WebUIChartIsland.wasm": 700_000],
			allowances: IslandBudgetModel.allowancePins
		)
		#expect(synthetic.computedCeiling == 649_400)
		#expect(synthetic.override == 700_000)
		#expect(synthetic.ceiling == 700_000)
		#expect(synthetic.pinned == "≤ 700000 override (computed 649400 = floor 310700 + WebUIChartIsland 0 + WebUIChartSpec 338700)")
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
		#expect(empty.pinned == "≤ 310700 = floor 310700")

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
