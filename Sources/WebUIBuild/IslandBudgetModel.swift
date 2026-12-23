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
// the floor is the smallest island (the width probe, 310,600 B stripped at HEAD
// d63cb23), and the floor ceiling is that measurement by definition — the floor
// *is* the definition, so the width probe's computed ceiling equals the floor by
// design (0 B of headroom; the model does not invent headroom for it). every
// allowance is a non-shared closure module's measured delta over the floor,
// pinned to the smallest hundred strictly above the delta.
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

	/// the measured stripped size of the smallest island at HEAD d63cb23
	/// (`WebUIWidthProbeIsland.wasm`, 310,600 B).
	package static let floorMeasured = 310_600

	/// the floor ceiling: the floor *is* the definition — the smallest island's
	/// measured size, 310,600 B. the width probe's computed ceiling therefore
	/// equals the floor (0 B headroom by design).
	package static let floorCeiling = 310_600

	/// the stripped sizes measured at HEAD d63cb23 for the eight shipped islands —
	/// the measurements the floor and every allowance derive from.
	package static let measuredIslandsAtHead: [String: Int] = [
		"WebUICanvaWorkspaceIsland.wasm": 513_782,
		"WebUIChartIsland.wasm": 649_228,
		"WebUICounterIsland.wasm": 354_451,
		"WebUIEditorIsland.wasm": 650_481,
		"WebUISignatureIsland.wasm": 393_649,
		"WebUIValidateIsland.wasm": 353_172,
		"WebUIWidthProbeIsland.wasm": 310_600,
		"WebUIWorkspacesIsland.wasm": 614_611,
	]

	// MARK: the per-module allowance table

	/// the non-shared closure modules of the eight shipped islands and the smoke
	/// bundle, each with its measured delta over the floor and the pin (smallest
	/// hundred strictly above the delta).
	///
	/// a module with a measured delta of 0 still carries a row: the table is
	/// fail-closed — an artifact whose closure names a module with no row and no
	/// `artifactOverrides` entry fails the gate naming the module.
	///
	/// re-derived at C6-B from the HEAD d63cb23 measurements (every island moved
	/// +32 B over 45e3b31 together with the floor, so every delta is unchanged
	/// and every pin is already the smallest hundred strictly above it):
	///
	///   `WebUIChartSpec`          chart 649,228 − floor 310,600 = 338,628
	///   `WebUIWorkspaces`         workspaces 614,611 − floor 310,600 = 304,011
	///   `WebUICanvaWorkspace`     canva 513,782 − floor 310,600 = 203,182
	///   `WebUISignaturePad`       signature 393,649 − floor 310,600 = 83,049
	///   `WebUICounterIsland`      counter 354,451 − floor 310,600 = 43,851
	///   `WebUIValidateIsland`     validate 353,172 − floor 310,600 = 42,572
	///   `WebUIEditorIsland`       editor 650,481 − workspaces 614,611 = 35,870
	///   `WebUIIslandFixtures`     0 — the width-probe body is the floor itself; the
	///                             counter/validate fixture bodies dead-strip per product
	///                             and their deltas ride the product executable modules
	///   `WebUISmokeFeatures`      0 — a bundle's closure module; its bytes are not
	///                             separable from the one smoke bundle artifact (a
	///                             stripped bundle carries no per-module attribution),
	///                             so the row is 0 and the 472,200 override is the
	///                             ceiling
	///   `WebUIWidthProbeIsland`   0 — the floor (310,600)
	///   `WebUIChartIsland`        0 — chart's entry code is inside the chart artifact
	///   `WebUICanvaWorkspaceIsland` 0 — the workspace capability carries it
	///   `WebUISignatureIsland`    0 — the pad capability carries it
	///   `WebUIWorkspacesIsland`   0 — the workspaces capability carries it
	package static let allowances: [Allowance] = [
		Allowance(
			module: "WebUIChartSpec",
			measuredDelta: 338_628,
			pin: 338_700,
			derivedFrom: "WebUIChartIsland 649,228 − floor 310,600"
		),
		Allowance(
			module: "WebUIWorkspaces",
			measuredDelta: 304_011,
			pin: 304_100,
			derivedFrom: "WebUIWorkspacesIsland 614,611 − floor 310,600"
		),
		Allowance(
			module: "WebUICanvaWorkspace",
			measuredDelta: 203_182,
			pin: 203_200,
			derivedFrom: "WebUICanvaWorkspaceIsland 513,782 − floor 310,600"
		),
		Allowance(
			module: "WebUISignaturePad",
			measuredDelta: 83_049,
			pin: 83_100,
			derivedFrom: "WebUISignatureIsland 393,649 − floor 310,600"
		),
		Allowance(
			module: "WebUICounterIsland",
			measuredDelta: 43_851,
			pin: 43_900,
			derivedFrom: "WebUICounterIsland 354,451 − floor 310,600"
		),
		Allowance(
			module: "WebUIValidateIsland",
			measuredDelta: 42_572,
			pin: 42_600,
			derivedFrom: "WebUIValidateIsland 353,172 − floor 310,600"
		),
		Allowance(
			module: "WebUIEditorIsland",
			measuredDelta: 35_870,
			pin: 35_900,
			derivedFrom: "WebUIEditorIsland 650,481 − WebUIWorkspacesIsland 614,611 (editor links the workspaces capability)"
		),
		Allowance(
			module: "WebUIIslandFixtures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,600 − floor 310,600; the counter/validate fixture bodies dead-strip per product and ride the product modules"
		),
		Allowance(
			module: "WebUISmokeFeatures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "smoke bundle 472,180: the feature module's bytes are not separable from the one bundle artifact (no per-module attribution in a stripped bundle); the 472,200 override is the ceiling, and the 0 row keeps the table fail-closed"
		),
		Allowance(
			module: "WebUIWidthProbeIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,600 − floor 310,600 (the floor itself)"
		),
		Allowance(
			module: "WebUIChartIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "chart 649,228: the chart artifact's own entry code rides the WebUIChartSpec measurement"
		),
		Allowance(
			module: "WebUICanvaWorkspaceIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "canva 513,782: the workspace capability carries the measurement"
		),
		Allowance(
			module: "WebUISignatureIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "signature 393,649: the pad capability carries the measurement"
		),
		Allowance(
			module: "WebUIWorkspacesIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "workspaces 614,611: the workspaces capability carries the measurement"
		),
	]

	/// the allowance table keyed by module name.
	package static let allowancePins: [String: Int] = Dictionary(
		uniqueKeysWithValues: allowances.map { ($0.module, $0.pin) }
	)

	/// the per-artifact overrides, re-pinned at C6-B to the smallest hundred
	/// strictly above the HEAD d63cb23 measurement. five island overrides equal
	/// the computed floor + allowance ceiling; the editor's is 100 B tighter
	/// (its two allowances round up to a computed 650,600, the smallest hundred
	/// above its 650,481 measurement is 650,500). the smoke bundle's override is
	/// still the effective pin (its computed ceiling is floor-only 310,600):
	///
	///   `WebUIChartIsland.wasm`          649,300 = 649,228 + next hundred (computed 649,300)
	///   `WebUICounterIsland.wasm`        354,500 = 354,451 + next hundred (computed 354,500)
	///   `WebUICanvaWorkspaceIsland.wasm` 513,800 = 513,782 + next hundred (computed 513,800)
	///   `WebUIWorkspacesIsland.wasm`     614,700 = 614,611 + next hundred (computed 614,700)
	///   `WebUIEditorIsland.wasm`         650,500 = 650,481 + next hundred (computed 650,600)
	///   `WebUISignatureIsland.wasm`      393,700 = 393,649 + next hundred (computed 393,700)
	///
	/// plus the smoke bundle: `WebUISmokeBundle.wasm` 472,200 ≥ 472,180 (smallest
	/// hundred strictly above the measured 472,180 B artifact, re-pinned by
	/// C4-K-fix when the smoke DOM-action feature joined the bundle). the
	/// bundle's closure is `WebUIIslandFixtures` 0 plus the feature module
	/// `WebUISmokeFeatures` 0 (C6-B added its allowance row), which computes to
	/// the floor-only 310,600, so the override is what the gate judges it by.
	package static let artifactOverrides: [String: Int] = [
		"WebUIChartIsland.wasm": 649_300,
		"WebUICounterIsland.wasm": 354_500,
		"WebUICanvaWorkspaceIsland.wasm": 513_800,
		"WebUIWorkspacesIsland.wasm": 614_700,
		"WebUIEditorIsland.wasm": 650_500,
		"WebUISignatureIsland.wasm": 393_700,
		"WebUISmokeBundle.wasm": 472_200,
	]

	/// the bundle artifacts measured at HEAD (C4-K-fix: the smoke bundle
	/// carrying the smoke DOM-action feature): the smoke bundle is not an
	/// island, so it never enters the floor or the allowance table — its
	/// closure modules (`WebUIIslandFixtures` 0 and `WebUISmokeFeatures` 0)
	/// carry 0 allowances, and this measurement is the one its
	/// `artifactOverrides` row derives from (smallest hundred strictly above).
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
