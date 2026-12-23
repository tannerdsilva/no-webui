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
// the floor is the smallest island (the width probe, 310,568 B stripped at HEAD
// 45e3b31), pinned by the gate's own rule — the smallest hundred strictly above the
// measurement. every allowance is a non-shared closure module's measured delta over
// the floor, pinned the same way.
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
		/// the pinned allowance: the smallest hundred strictly above `measuredDelta`.
		package let pin: Int
		/// the measurement the delta was derived from.
		package let derivedFrom: String
	}

	// MARK: the floor

	/// the measured stripped size of the smallest island at HEAD 45e3b31
	/// (`WebUIWidthProbeIsland.wasm`, 310,568 B).
	package static let floorMeasured = 310_568

	/// the floor ceiling: the smallest hundred strictly above `floorMeasured`.
	package static let floorCeiling = 310_600

	/// the stripped sizes measured at HEAD 45e3b31 for the eight shipped islands —
	/// the measurements the floor and every allowance derive from.
	package static let measuredIslandsAtHead: [String: Int] = [
		"WebUICanvaWorkspaceIsland.wasm": 513_750,
		"WebUIChartIsland.wasm": 649_196,
		"WebUICounterIsland.wasm": 354_419,
		"WebUIEditorIsland.wasm": 650_449,
		"WebUISignatureIsland.wasm": 393_617,
		"WebUIValidateIsland.wasm": 353_140,
		"WebUIWidthProbeIsland.wasm": 310_568,
		"WebUIWorkspacesIsland.wasm": 614_579,
	]

	// MARK: the per-module allowance table

	/// the non-shared closure modules of the eight shipped islands, each with its
	/// measured delta over the floor and the pin (smallest hundred strictly above).
	///
	/// a module with a measured delta of 0 still carries a row: the table is
	/// fail-closed — an artifact whose closure names a module with no row and no
	/// `artifactOverrides` entry fails the gate naming the module.
	///
	///   `WebUIChartSpec`          chart 649,196 − floor 310,568 = 338,628
	///   `WebUIWorkspaces`         workspaces 614,579 − floor 310,568 = 304,011
	///   `WebUICanvaWorkspace`     canva 513,750 − floor 310,568 = 203,182
	///   `WebUISignaturePad`       signature 393,617 − floor 310,568 = 83,049
	///   `WebUICounterIsland`      counter 354,419 − floor 310,568 = 43,851
	///   `WebUIValidateIsland`     validate 353,140 − floor 310,568 = 42,572
	///   `WebUIEditorIsland`       editor 650,449 − workspaces 614,579 = 35,870
	///   `WebUIIslandFixtures`     0 — the width-probe body is the floor itself; the
	///                             counter/validate fixture bodies dead-strip per product
	///                             and their deltas ride the product executable modules
	///   `WebUIWidthProbeIsland`   0 — the floor (310,568)
	///   `WebUIChartIsland`        0 — chart's entry code is inside the chart artifact
	///   `WebUICanvaWorkspaceIsland` 0 — the workspace capability carries it
	///   `WebUISignatureIsland`    0 — the pad capability carries it
	///   `WebUIWorkspacesIsland`   0 — the workspaces capability carries it
	package static let allowances: [Allowance] = [
		Allowance(
			module: "WebUIChartSpec",
			measuredDelta: 338_628,
			pin: 338_700,
			derivedFrom: "WebUIChartIsland 649,196 − floor 310,568"
		),
		Allowance(
			module: "WebUIWorkspaces",
			measuredDelta: 304_011,
			pin: 304_100,
			derivedFrom: "WebUIWorkspacesIsland 614,579 − floor 310,568"
		),
		Allowance(
			module: "WebUICanvaWorkspace",
			measuredDelta: 203_182,
			pin: 203_200,
			derivedFrom: "WebUICanvaWorkspaceIsland 513,750 − floor 310,568"
		),
		Allowance(
			module: "WebUISignaturePad",
			measuredDelta: 83_049,
			pin: 83_100,
			derivedFrom: "WebUISignatureIsland 393,617 − floor 310,568"
		),
		Allowance(
			module: "WebUICounterIsland",
			measuredDelta: 43_851,
			pin: 43_900,
			derivedFrom: "WebUICounterIsland 354,419 − floor 310,568"
		),
		Allowance(
			module: "WebUIValidateIsland",
			measuredDelta: 42_572,
			pin: 42_600,
			derivedFrom: "WebUIValidateIsland 353,140 − floor 310,568"
		),
		Allowance(
			module: "WebUIEditorIsland",
			measuredDelta: 35_870,
			pin: 35_900,
			derivedFrom: "WebUIEditorIsland 650,449 − WebUIWorkspacesIsland 614,579 (editor links the workspaces capability)"
		),
		Allowance(
			module: "WebUIIslandFixtures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,568 − floor 310,568; the counter/validate fixture bodies dead-strip per product and ride the product modules"
		),
		Allowance(
			module: "WebUIWidthProbeIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,568 − floor 310,568 (the floor itself)"
		),
		Allowance(
			module: "WebUIChartIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "chart 649,196: the chart artifact's own entry code rides the WebUIChartSpec measurement"
		),
		Allowance(
			module: "WebUICanvaWorkspaceIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "canva 513,750: the workspace capability carries the measurement"
		),
		Allowance(
			module: "WebUISignatureIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "signature 393,617: the pad capability carries the measurement"
		),
		Allowance(
			module: "WebUIWorkspacesIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "workspaces 614,579: the workspaces capability carries the measurement"
		),
	]

	/// the allowance table keyed by module name.
	package static let allowancePins: [String: Int] = Dictionary(
		uniqueKeysWithValues: allowances.map { ($0.module, $0.pin) }
	)

	/// the transitional per-artifact overrides, kept verbatim from the flat-ceiling
	/// gate (re-pinned once at C6-B). each entry was verified at HEAD 45e3b31 to be at
	/// or above the measured artifact, so none moved:
	///
	///   `WebUIChartIsland.wasm`          707,000 ≥ 649,196
	///   `WebUICounterIsland.wasm`        414,300 ≥ 354,419
	///   `WebUICanvaWorkspaceIsland.wasm` 563,700 ≥ 513,750
	///   `WebUIWorkspacesIsland.wasm`     674,600 ≥ 614,579
	///   `WebUIEditorIsland.wasm`         702,700 ≥ 650,449
	///   `WebUISignatureIsland.wasm`      454,900 ≥ 393,617
	///
	/// plus the smoke bundle: `WebUISmokeBundle.wasm` 472,200 ≥ 472,180 (smallest
	/// hundred strictly above the measured 472,180 B artifact, re-pinned by
	/// C4-K-fix when the smoke DOM-action feature joined the bundle). the
	/// bundle's closure (WebUIIslandFixtures: 0 plus the feature module
	/// WebUISmokeFeatures, which carries no allowance row) computes to the
	/// floor-only 310,600, so the override is what the gate judges it by.
	package static let artifactOverrides: [String: Int] = [
		"WebUIChartIsland.wasm": 707_000,
		"WebUICounterIsland.wasm": 414_300,
		"WebUICanvaWorkspaceIsland.wasm": 563_700,
		"WebUIWorkspacesIsland.wasm": 674_600,
		"WebUIEditorIsland.wasm": 702_700,
		"WebUISignatureIsland.wasm": 454_900,
		"WebUISmokeBundle.wasm": 472_200,
	]

	/// the bundle artifacts measured at HEAD (C4-K-fix: the smoke bundle
	/// carrying the smoke DOM-action feature): the smoke bundle is not an
	/// island, so it never enters the floor or the allowance table — its
	/// closure module (`WebUIIslandFixtures`) carries a 0 allowance, and this
	/// measurement is the one its `artifactOverrides` row derives from
	/// (smallest hundred strictly above).
	package static let measuredBundlesAtHead: [String: Int] = [
		"WebUISmokeBundle.wasm": 472_180,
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
	/// explicit pin by a person, and the transitional entry is re-pinned at C6-B.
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
