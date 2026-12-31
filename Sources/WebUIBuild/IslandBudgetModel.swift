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
// the floor is the smallest island (the width probe, 310,891 B stripped at the
// 2026-12-29 B3A post-cleanup rebuild), its ceiling the `headroomPin` of that
// measurement (314,000 B: the smallest hundred at or above max(measured + 100,
// ceil(1%))).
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

	/// the measured stripped size of the smallest island at the 2026-12-29 (B3A
	/// post-cleanup) rebuild (`WebUIWidthProbeIsland.wasm`, 310,891 B); re-measured
	/// 2026-12-31 (W1-2 wire additions, +16 B per artifact): 310,907 B.
	package static let floorMeasured = 310_907

	/// the floor ceiling: `headroomPin(310_907)` = 314,100 B (3,193 B over the
	/// measurement, 1.00%). the width probe's computed ceiling therefore equals
	/// the floor — the same headroom policy every other ceiling uses.
	package static let floorCeiling = 314_100

	/// the stripped sizes measured at the 2026-12-29 (B3A post-cleanup) rebuild
	/// for the eight shipped islands — the measurements the floor and every
	/// allowance derive from. re-measured 2026-12-31 (W1-1/W1-2 v2 chart island:
	/// axis-aware selection + dynamic y-gutter + markHook): chart 653,387 -> 663,773.
	package static let measuredIslandsAtHead: [String: Int] = [
		"WebUICanvaWorkspaceIsland.wasm": 517_683,
		"WebUIChartIsland.wasm": 663_773,
		"WebUICounterIsland.wasm": 352_895,
		"WebUIEditorIsland.wasm": 653_794,
		"WebUISignatureIsland.wasm": 400_150,
		"WebUIValidateIsland.wasm": 353_496,
		"WebUIWidthProbeIsland.wasm": 310_907,
		"WebUIWorkspacesIsland.wasm": 618_135,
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
	///   `WebUIChartSpec`          342,496     346,000  +3,504
	///   (re-measured 2026-12-31: chart 663,773 − floor 310,891 = 352,882 -> 356,500, +3,618)
	///   `WebUIWorkspaces`         307,189     310,300  +3,111
	///   `WebUICanvaWorkspace`     206,739     208,900  +2,161
	///   `WebUISignaturePad`       89,243      90,200   +957
	///   `WebUICounterIsland`      41,988      42,500   +512
	///   `WebUIValidateIsland`     42,589      43,100   +511
	///   `WebUIEditorIsland`       35,677      36,100   +423
	///
	///   `WebUIChartSpec`          chart 663,773 − floor 310,891 = 352,882
	///   `WebUIWorkspaces`         workspaces 618,080 − floor 310,891 = 307,189
	///   `WebUICanvaWorkspace`     canva 517,630 − floor 310,891 = 206,739
	///   `WebUISignaturePad`       signature 400,134 − floor 310,891 = 89,243
	///   `WebUICounterIsland`      counter 352,879 − floor 310,891 = 41,988
	///   `WebUIValidateIsland`     validate 353,480 − floor 310,891 = 42,589
	///   `WebUIEditorIsland`       editor 653,757 − workspaces 618,080 = 35,677
	///   `WebUIIslandFixtures`     0 — the width-probe body is the floor itself; the
	///                             counter/validate fixture bodies dead-strip per product
	///                             and their deltas ride the product executable modules
	///   `WebUISmokeFeatures`      0 — a bundle's closure module; its bytes are not
	///                             separable from the one smoke bundle artifact (a
	///                             stripped bundle carries no per-module attribution),
	///                             so the row is 0 and the override is the ceiling
	///   `WebUIWidthProbeIsland`   0 — the floor (310,891)
	///   `WebUIChartIsland`        0 — chart's entry code is inside the chart artifact
	///   `WebUICanvaWorkspaceIsland` 0 — the workspace capability carries it
	///   `WebUISignatureIsland`    0 — the pad capability carries it
	///   `WebUIWorkspacesIsland`   0 — the workspaces capability carries it
	package static let allowances: [Allowance] = [
		Allowance(
			module: "WebUIChartSpec",
			measuredDelta: 352_866,
			pin: 356_400,
			derivedFrom: "WebUIChartIsland 663,773 − floor 310,907"
		),
		Allowance(
			module: "WebUIWorkspaces",
			measuredDelta: 307_228,
			pin: 310_400,
			derivedFrom: "WebUIWorkspacesIsland 618,135 − floor 310,907"
		),
		Allowance(
			module: "WebUICanvaWorkspace",
			measuredDelta: 206_776,
			pin: 208_900,
			derivedFrom: "WebUICanvaWorkspaceIsland 517,683 − floor 310,907"
		),
		Allowance(
			module: "WebUISignaturePad",
			measuredDelta: 89_243,
			pin: 90_200,
			derivedFrom: "WebUISignatureIsland 400,150 − floor 310,907"
		),
		Allowance(
			module: "WebUICounterIsland",
			measuredDelta: 41_988,
			pin: 42_500,
			derivedFrom: "WebUICounterIsland 352,895 − floor 310,907"
		),
		Allowance(
			module: "WebUIValidateIsland",
			measuredDelta: 42_589,
			pin: 43_100,
			derivedFrom: "WebUIValidateIsland 353,496 − floor 310,907"
		),
		Allowance(
			module: "WebUIEditorIsland",
			measuredDelta: 35_659,
			pin: 36_100,
			derivedFrom: "WebUIEditorIsland 653,794 − WebUIWorkspacesIsland 618,135 (editor links the workspaces capability)"
		),
		Allowance(
			module: "WebUIIslandFixtures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,891 − floor 310,891; the counter/validate fixture bodies dead-strip per product and ride the product modules"
		),
		Allowance(
			module: "WebUISmokeFeatures",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "smoke bundle 475,485: the feature module's bytes are not separable from the one bundle artifact (no per-module attribution in a stripped bundle); the 480,300 override is the ceiling, and the 0 row keeps the table fail-closed"
		),
		Allowance(
			module: "WebUIWidthProbeIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "width-probe 310,891 − floor 310,891 (the floor itself)"
		),
		Allowance(
			module: "WebUIChartIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "chart 653,387: the chart artifact's own entry code rides the WebUIChartSpec measurement"
		),
		Allowance(
			module: "WebUICanvaWorkspaceIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "canva 517,630: the workspace capability carries the measurement"
		),
		Allowance(
			module: "WebUISignatureIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "signature 400,134: the pad capability carries the measurement"
		),
		Allowance(
			module: "WebUIWorkspacesIsland",
			measuredDelta: 0,
			pin: 0,
			derivedFrom: "workspaces 618,080: the workspaces capability carries the measurement"
		),
	]

	/// the allowance table keyed by module name.
	package static let allowancePins: [String: Int] = Dictionary(
		uniqueKeysWithValues: allowances.map { ($0.module, $0.pin) }
	)

	/// the per-artifact overrides, re-pinned 2026-12-29 (B3A post-cleanup rebuild)
	/// to `headroomPin` of each rebuilt measurement — the smallest hundred at or
	/// above max(measured + 100, ceil(1% of measured)). every island override stays
	/// at or below the computed floor + allowance ceiling (which rounds each
	/// allowance up independently): chart, counter, canva, workspaces and signature
	/// equal their computed ceilings (670,500 / 356,500 / 522,900 / 624,300 /
	/// 404,200), the editor one hundred below (660,300 vs computed 660,400). the
	/// smoke bundle's override is the effective pin (its computed ceiling is
	/// floor-only 314,000):
	///
	///   `WebUIChartIsland.wasm`          670,500 = headroomPin(663,773) (+6,727)
	///   `WebUICounterIsland.wasm`        356,500 = headroomPin(352,879) (+3,621)
	///   `WebUICanvaWorkspaceIsland.wasm` 522,900 = headroomPin(517,630) (+5,270)
	///   `WebUIWorkspacesIsland.wasm`     624,300 = headroomPin(618,080) (+6,220)
	///   `WebUIEditorIsland.wasm`         660,300 = headroomPin(653,757) (+6,543)
	///   `WebUISignatureIsland.wasm`      404,200 = headroomPin(400,134) (+4,066)
	///
	/// plus the smoke bundle: `WebUISmokeBundle.wasm` 480,300 = headroomPin(475,485)
	/// (+4,815).
	package static let artifactOverrides: [String: Int] = [
		"WebUIChartIsland.wasm": 670_500,
		"WebUICounterIsland.wasm": 356_500,
		"WebUICanvaWorkspaceIsland.wasm": 522_900,
		"WebUIWorkspacesIsland.wasm": 624_400,
		"WebUIEditorIsland.wasm": 660_400,
		"WebUISignatureIsland.wasm": 404_200,
		"WebUISmokeBundle.wasm": 480_300,
	]

	/// the bundle artifacts measured at the WA-HR2-fix rebuild: the smoke bundle
	/// is not an island, so it never enters the floor or the allowance table — its
	/// closure modules (`WebUIIslandFixtures` 0 and `WebUISmokeFeatures` 0) carry 0
	/// allowances, and this measurement is the one its `artifactOverrides` row
	/// derives from (`headroomPin`): 475,485 measured → override 480,300. this is
	/// the in-repo bundle row; the consumer app-bundle path is pinned by the
	/// single-bundle ceiling below.
	package static let measuredBundlesAtHead: [String: Int] = [
		"WebUISmokeBundle.wasm": 475_501,
	]

	// MARK: the vended framework island (designer/assets/islands/)

	/// the package-relative directory the framework vends its prebuilt island
	/// artifacts from (`manifest.json` + `webui-<name>.wasm.gz`), embedded into
	/// `WebUI` at host build time — no wasm sdk, no cross-build on a consumer.
	package static let vendedIslandsDirectory = "designer/assets/islands"

	/// the raw-byte ceiling the vended chart island artifact is held to: the same
	/// `headroomPin(663,773)` = 670,500 B pin as `WebUIChartIsland.wasm` in
	/// ``artifactOverrides``, so the checked-in copy and a fresh cross-build are
	/// judged by one number.
	package static let vendedChartCeiling = 670_500

	/// the vended artifact name → the `artifactOverrides` key whose pin holds it.
	package static let vendedIslands: [String: String] = [
		"webui-chart.wasm.gz": "WebUIChartIsland.wasm",
	]

	// MARK: the single-bundle (app bundle) ceiling

	/// the **single-bundle ceiling** — the wave-c ratified single-bundle ceiling
	/// (wave-d journal, "consuming wave c" 2: "Wave C's ratified single-bundle
	/// ceiling"; wave-c journal §1.10/§4.2): the measured-union ceiling for the
	/// 4-member slot-09 app bundle, 2,085,829 B separate → 1,346,331 B in one
	/// artifact (−35.5% raw). every Bundle artifact the budget plugin grades is
	/// held to this ceiling in addition to its per-artifact pin (`bundleCeiling`
	/// takes the tighter of the two), so an app bundle cannot buy room past it
	/// with allowances.
	package static let singleBundleCeiling = 1_346_331

	/// the round bound the plan/journal quotes for the same ceiling (`~1.35 MB
	/// measured union`, wave-c journal §DX-2); the exact pin sits at or below it.
	package static let singleBundleRoundBound = 1_350_000

	/// the pin's own provenance: the wave-c journal §1.10/§4.2 row is the only
	/// ratified statement of the ceiling. wave-d journal E12 phrases the exit as
	/// "raw ≤ Wave C ceiling"; 1,350,000 is the rounded figure the same plan quotes.
	package static let singleBundleCeilingSource = "wave-c journal §1.10/§4.2 (slot 09 measured union 1,346,331), ratified by wave-d journal 'consuming wave c' 2"

	/// the slot-09 `SpecAppBundle` reproof artifact name (the app-bundle path's
	/// measured row beside the in-repo `WebUISmokeBundle.wasm` row).
	package static let singleBundleReproofArtifact = "SpecAppBundle.wasm"

	/// the slot-09 `SpecAppBundle` reproof (C5-C-fix, `d63cb23`): measured stripped
	/// bytes, gzip, member count, first-load wasm fetches, and the two baselines.
	/// the reproof lives in the run dir (`scratch/C5-C/reproof`, `scratch/C5-C/
	/// report-fix.md`, `replies/C5-C-fix.json`) and is NOT re-buildable in-repo —
	/// there is no `SpecAppBundle` target in this package — so the row is pinned as
	/// constants with provenance; a test asserts it sits under the ceiling.
	package static let singleBundleReproofMeasured = 818_277
	package static let singleBundleReproofGzip = 300_257
	package static let singleBundleReproofMembers = 4
	package static let singleBundleReproofFetches = 1
	/// the 4 standalone slot-09 artifacts at the current lib (before the bundle).
	package static let singleBundleReproofBefore = 1_792_232
	/// the frozen `7e6f1fb` old-lib 4-artifact baseline.
	package static let singleBundleBaseline = 2_085_829
	/// raw delta vs `singleBundleReproofBefore` (818,277 vs 1,792,232).
	package static let singleBundleReproofDeltaPercent = -54.3
	/// raw delta vs the old-lib baseline (818,277 vs 2,085,829).
	package static let singleBundleReproofBaselineDeltaPercent = -60.8
	/// the members the 4-member reproof bundle declared.
	package static let singleBundleReproofMemberNames = ["beam-curve", "chart", "load-step", "section-spec"]

	/// the ceiling a bundle artifact is actually judged by: the tighter of its
	/// per-artifact ceiling (the override or the computed floor + allowance
	/// ceiling) and the single-bundle ceiling. an island never takes this cap.
	package static func bundleCeiling(perArtifact: Int) -> Int {
		min(perArtifact, singleBundleCeiling)
	}

	/// merge a consumer package's declared closure allowances (`webui-islands.json`,
	/// schema 1, additive key `allowances`) over the built-in table: a declared row
	/// only fills a module the built-in table does not name — a built-in pin always
	/// wins, so the declaration file cannot weaken a repo pin — and a negative pin
	/// is ignored (the module stays unknown and fails closed). a closure module in
	/// neither table still computes UNPINNED.
	package static func effectiveAllowances(declared: [String: Int]) -> [String: Int] {
		let valid = declared.filter { !$0.key.isEmpty && $0.value >= 0 }
		return allowancePins.merging(valid, uniquingKeysWith: { builtIn, _ in builtIn })
	}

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
