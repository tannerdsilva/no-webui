import Foundation

// MARK: - the island budget model: floor + allowance
//
// the flat 400,000 per-file ceiling could not express "the floor got leaner, the
// capability got bigger": it judged the chart engine and the width probe by the same
// number. the model here is the floor + allowance one:
//
//   artifact ceiling = islandFloorCeiling + Σ allowances of the closure's capability
//                      modules (deduped, sorted)
//
// the floor is the smallest island (the width probe, 310,602 B stripped at the
// WA-HR2-fix rebuild), its ceiling the `headroomPin` of that measurement
// (313,800 B: the smallest hundred at or above max(measured + 100, ceil(1%))).
// every allowance is a non-shared closure module's measured delta over the
// floor, pinned to the `headroomPin` of the delta (WA-HR3 L1).
//
// `Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift` is a separate executable that
// cannot import this library, so it carries its own copy of the numbers; the pins in
// `Tests/WebUIBuildTests/IslandBudgetPluginPinsTests.swift` compare the plugin's
// tables against the constants here entry for entry.
//
// `package` access: the model is not public API, so it does not enter the frozen
// surface (`Documentation/frozen-surface.symbols` lists public symbols only).

package enum IslandBudgetModel {

	/// one module's measured delta over the floor and its pinned allowance.
	package struct Allowance: Sendable, Equatable {
		/// the non-shared closure module the allowance covers.
		package let module: String
		/// the module's measured delta over the floor (bytes).
		package let measuredDelta: Int
		/// the pinned allowance: `headroomPin(measuredDelta)` — the smallest hundred at or
		/// above max(measured + 100, ceil(1% of measured)).
		package let pin: Int
		/// the measurement the delta was derived from.
		package let derivedFrom: String
	}

	// MARK: the floor

	/// the measured stripped size of the smallest island at the WA-HR2-fix
	/// rebuild (`WebUIWidthProbeIsland.wasm`, 310,602 B).
	package static let floorMeasured = 310_602

	/// the floor ceiling: `headroomPin(310_602)` = 313,800 B (3,198 B over the
	/// measurement, 1.03%). the width probe's computed ceiling therefore equals
	/// the floor — the same headroom policy every other ceiling uses.
	package static let floorCeiling = 313_800

	/// the stripped sizes measured at the WA-HR2-fix rebuild for the eight
	/// shipped islands — the measurements the floor and every allowance derive
	/// from.
	package static let measuredIslandsAtHead: [String: Int] = [
		"WebUICanvaWorkspaceIsland.wasm": 513_861,
		"WebUIChartIsland.wasm": 649_217,
		"WebUICounterIsland.wasm": 354_503,
		"WebUIEditorIsland.wasm": 650_560,
		"WebUISignatureIsland.wasm": 393_728,
		"WebUIValidateIsland.wasm": 353_174,
		"WebUIWidthProbeIsland.wasm": 310_602,
		"WebUIWorkspacesIsland.wasm": 614_690,
	]

	// MARK: the per-module allowance table

	/// the non-shared closure modules of the eight shipped islands and the smoke
	/// bundle, each with its measured delta over the floor and the pin
	/// (`headroomPin` of the delta: the smallest hundred at or above
	/// max(delta + 100, ceil(1% of delta)), WA-HR3 L1).
	///
	/// a module with a measured delta of 0 still carries a row: the table is
	/// fail-closed — an artifact whose closure names a module with no row and no
	/// `artifactOverrides` entry fails the gate naming the module.
	///
	/// re-pinned 2026-12-23 (WA-25, WA-HR3 L1 headroom policy): the pins are
	/// `headroomPin` of the measured deltas (the WA-HR2-fix rebuild):
	///
	///   module                    delta       pin      headroom
	///   `WebUIChartSpec`          338,615     342,100  +3,485
	///   `WebUIWorkspaces`         304,088     307,200  +3,112
	///   `WebUICanvaWorkspace`     203,259     205,300  +2,041
	///   `WebUISignaturePad`       83,126      84,000   +874
	///   `WebUICounterIsland`      43,901      44,400   +499
	///   `WebUIValidateIsland`     42,572      43,000   +428
	///   `WebUIEditorIsland`       35,870      36,300   +430
	///
	///   `WebUIChartSpec`          chart 649,217 − floor 310,602 = 338,615
	///   `WebUIWorkspaces`         workspaces 614,690 − floor 310,602 = 304,088
	///   `WebUICanvaWorkspace`     canva 513,861 − floor 310,602 = 203,259
	///   `WebUISignaturePad`       signature 393,728 − floor 310,602 = 83,126
	///   `WebUICounterIsland`      counter 354,503 − floor 310,602 = 43,901
	///   `WebUIValidateIsland`     validate 353,174 − floor 310,602 = 42,572
	///   `WebUIEditorIsland`       editor 650,560 − workspaces 614,690 = 35,870
	///   `WebUIIslandFixtures`     0 — the width-probe body is the floor itself; the
	///                             counter/validate fixture bodies dead-strip per product
	///                             and their deltas ride the product executable modules
	///   `WebUISmokeFeatures`      0 — a bundle's closure module; its bytes are not
	///                             separable from the one smoke bundle artifact (a
	///                             stripped bundle carries no per-module attribution),
	///                             so the row is 0 and the override is the ceiling
	///   `WebUIWidthProbeIsland`   0 — the floor (310,602)
	///   `WebUIChartIsland`        0 — chart's entry code is inside the chart artifact
	///   `WebUICanvaWorkspaceIsland` 0 — the workspace capability carries it
	///   `WebUISignatureIsland`    0 — the pad capability carries it
	///   `WebUIWorkspacesIsland`   0 — the workspaces capability carries it
	package static let allowances: [Allowance] = [
		Allowance(
			module: "WebUIChartSpec",
			measuredDelta: 338_615,
			pin: 342_100,
			derivedFrom: "WebUIChartIsland 649,217 − floor 310,602"
		),
		Allowance(
			module: "WebUIWorkspaces",
			measuredDelta: 304_088,
			pin: 307_200,
			derivedFrom: "WebUIWorkspacesIsland 614,690 − floor 310,602"
		),
		Allowance(
			module: "WebUICanvaWorkspace",
			measuredDelta: 203_259,
			pin: 205_300,
			derivedFrom: "WebUICanvaWorkspaceIsland 513,861 − floor 310,602"
		),
		Allowance(
			module: "WebUISignaturePad",
			measuredDelta: 83_126,
			pin: 84_000,
			derivedFrom: "WebUISignatureIsland 393,728 − floor 310,602"
		),
		Allowance(
			module: "WebUICounterIsland",
			measuredDelta: 43_901,
			pin: 44_400,
			derivedFrom: "WebUICounterIsland 354,503 − floor 310,602"
		),
		Allowance(
			module: "WebUIValidateIsland",
			measuredDelta: 42_572,
			pin: 43_000,
			derivedFrom: "WebUIValidateIsland 353,174 − floor 310,602"
		),
		Allowance(
			module: "WebUIEditorIsland",
			measuredDelta: 35_870,
			pin: 36_300,
			derivedFrom: "WebUIEditorIsland 650,560 − WebUIWorkspacesIsland 614,690 (editor links the workspaces capability)"
		),
		Allowance(
			module: "WebUIIslandFixtures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,602 − floor 310,602; the counter/validate fixture bodies dead-strip per product and ride the product modules"
		),
		Allowance(
			module: "WebUISmokeFeatures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "smoke bundle 474,041: the feature module's bytes are not separable from the one bundle artifact (no per-module attribution in a stripped bundle); the 478,800 override is the ceiling, and the 0 row keeps the table fail-closed"
		),
		Allowance(
			module: "WebUIWidthProbeIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,602 − floor 310,602 (the floor itself)"
		),
		Allowance(
			module: "WebUIChartIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "chart 649,217: the chart artifact's own entry code rides the WebUIChartSpec measurement"
		),
		Allowance(
			module: "WebUICanvaWorkspaceIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "canva 513,861: the workspace capability carries the measurement"
		),
		Allowance(
			module: "WebUISignatureIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "signature 393,728: the pad capability carries the measurement"
		),
		Allowance(
			module: "WebUIWorkspacesIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "workspaces 614,690: the workspaces capability carries the measurement"
		),
	]

	/// the allowance table keyed by module name.
	package static let allowancePins: [String: Int] = Dictionary(
		uniqueKeysWithValues: allowances.map { ($0.module, $0.pin) }
	)

	/// the per-artifact overrides, re-pinned 2026-12-23 (WA-25, WA-HR3 L1) to
	/// `headroomPin` of each rebuilt measurement — the smallest hundred at or above
	/// max(measured + 100, ceil(1% of measured)). every island override stays the
	/// tighter pin (one hundred below the computed floor + allowance ceiling, which
	/// rounds each allowance up independently) and the smoke bundle's override is the
	/// effective pin (its computed ceiling is floor-only 313,800):
	///
	///   `WebUIChartIsland.wasm`          655,800 = headroomPin(649,217) (+6,583)
	///   `WebUICounterIsland.wasm`        358,100 = headroomPin(354,503) (+3,597)
	///   `WebUICanvaWorkspaceIsland.wasm` 519,000 = headroomPin(513,861) (+5,139)
	///   `WebUIWorkspacesIsland.wasm`     620,900 = headroomPin(614,690) (+6,210)
	///   `WebUIEditorIsland.wasm`         657,100 = headroomPin(650,560) (+6,540)
	///   `WebUISignatureIsland.wasm`      397,700 = headroomPin(393,728) (+3,972)
	///
	/// plus the smoke bundle: `WebUISmokeBundle.wasm` 478,800 = headroomPin(474,041)
	/// (+4,759).
	package static let artifactOverrides: [String: Int] = [
		"WebUIChartIsland.wasm": 655_800,
		"WebUICounterIsland.wasm": 358_100,
		"WebUICanvaWorkspaceIsland.wasm": 519_000,
		"WebUIWorkspacesIsland.wasm": 620_900,
		"WebUIEditorIsland.wasm": 657_100,
		"WebUISignatureIsland.wasm": 397_700,
		"WebUISmokeBundle.wasm": 478_800,
	]

	/// the bundle artifacts measured at the WA-HR2-fix rebuild: the smoke bundle
	/// is not an island, so it never enters the floor or the allowance table — its
	/// closure modules (`WebUIIslandFixtures` 0 and `WebUISmokeFeatures` 0) carry 0
	/// allowances, and this measurement is the one its `artifactOverrides` row
	/// derives from (`headroomPin`).
	package static let measuredBundlesAtHead: [String: Int] = [
		"WebUISmokeBundle.wasm": 474_041,
	]

	// MARK: the shared layer and closure classification (budget side)

	/// the built-in shared layer every island and bundle links — the same set the
	/// island plugin's graph audit subtracts. nothing here is ever a capability
	/// module, so nothing here needs an allowance row.
	package static let builtInSharedModules: Set<String> = [
		"WebUIWire",
		"WebUIClientRuntime",
		"WebUICanvas",
		"WebUISync",
		"WebUIDesignSystemMacros",
	]

	/// the package-root declaration file a consumer package may add (`sharedModules`).
	package static let sharedModuleDeclarationFile = "webui-islands.json"

	/// a product target is either an island or a bundle: an owner, never a capability
	/// module. mirrors `WebUIIslandPlugin.isProductTargetName`.
	package static func isProductTargetName(_ name: String) -> Bool {
		name.hasSuffix("Island") || name.hasSuffix("Bundle")
	}

	/// the budgeted modules of one product: every module reachable from `product`
	/// through `edges` (a module's direct dependency module names), kept to this
	/// package's targets and with the shared layer removed.
	///
	///   - an **island** keeps its own executable module: its own island code is real
	///     bytes (counter, validate and editor carry measurable deltas over the floor)
	///   - a **bundle** drops every product module: its own module is the bundle glue,
	///     not a capability, and no other product module can be linked into it
	///
	/// the result is deduped and sorted, so a bundle whose member paths share a module
	/// counts that module's allowance once.
	package static func closureModules(
		product: String,
		edges: [String: [String]],
		packageTargets: Set<String>,
		shared: Set<String>
	) -> [String] {
		guard packageTargets.contains(product) else { return [] }
		var seen: Set<String> = []
		var stack: [String] = [product]
		while let current = stack.popLast() {
			guard seen.insert(current).inserted else { continue }
			stack.append(contentsOf: edges[current] ?? [])
		}
		let productNames = Set(packageTargets.filter(isProductTargetName))
		var modules = seen.intersection(packageTargets).subtracting(shared)
		if product.hasSuffix("Bundle") {
			modules.subtract(productNames)
		} else {
			modules.subtract(productNames.subtracting([product]))
		}
		return modules.sorted()
	}

	// MARK: the computed ceiling

	/// one artifact's budget: the deduped closure modules, the ones with no allowance
	/// row, the computed ceiling, the override (if any) and the effective ceiling.
	///
	/// `ceiling` is nil — fail-closed — when a closure module has no allowance entry
	/// and no override covers the artifact: the report names the module and the gate
	/// breaches. an override wins when present, even over an unknown module: it is an
	/// explicit pin by a person.
	package struct ArtifactBudget: Sendable, Equatable {
		/// the closure modules the ceiling was computed over (deduped, sorted).
		package let modules: [String]
		/// closure modules with no allowance row (empty when every module is pinned).
		package let unknownModules: [String]
		/// `floor <floorCeiling> + <module> <pin> …` — the report's components.
		package let components: String
		/// the computed ceiling: floor ceiling + Σ allowances of the known modules.
		package let computedCeiling: Int
		/// the per-artifact override, when one is pinned for this artifact name.
		package let override: Int?
		/// the ceiling that applies: the override, else the computed ceiling; nil when
		/// the artifact is unpinned (unknown module, no override).
		package let ceiling: Int?

		/// the report's pinned column: the effective ceiling and its components.
		package var pinned: String {
			if let override {
				return "≤ \(override) override (computed \(computedCeiling) = \(components))"
			}
			if let ceiling {
				return "≤ \(ceiling) = \(components)"
			}
			return "UNPINNED — no allowance: \(unknownModules.joined(separator: ", ")) (\(components))"
		}
	}

	/// the budget of one artifact over an explicit closure and tables.
	///
	/// `closure` need not be deduped: the module set is deduped before summing, which
	/// is what makes a bundle's member set count a shared capability module once.
	package static func budget(
		artifact: String,
		closure: [String],
		overrides: [String: Int],
		allowances: [String: Int]
	) -> ArtifactBudget {
		let modules = Array(Set(closure)).sorted()
		var unknown: [String] = []
		var components = "floor \(floorCeiling)"
		var total = floorCeiling
		for module in modules {
			if let pin = allowances[module] {
				total += pin
				components += " + \(module) \(pin)"
			} else {
				unknown.append(module)
				components += " + \(module) unknown"
			}
		}
		let override = overrides[artifact]
		let ceiling: Int?
		if let override {
			ceiling = override
		} else if unknown.isEmpty {
			ceiling = total
		} else {
			ceiling = nil
		}
		return ArtifactBudget(
			modules: modules,
			unknownModules: unknown,
			components: components,
			computedCeiling: total,
			override: override,
			ceiling: ceiling
		)
	}

	/// the budget of one artifact against the tables pinned at HEAD.
	package static func budget(artifact: String, closure: [String]) -> ArtifactBudget {
		budget(
			artifact: artifact,
			closure: closure,
			overrides: artifactOverrides,
			allowances: allowancePins
		)
	}
}
