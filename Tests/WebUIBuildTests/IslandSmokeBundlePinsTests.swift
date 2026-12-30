import Foundation
import Testing
import WebUIBuild

/// pins for the in-repo bundle fixture (C4-G): `WebUISmokeBundle` is the executable
/// target whose whole entry is one `@main IslandBundle` over the three smoke fixtures,
/// the manifest writer shadows those three standalone rows into its one bundle entry
/// (5 islands + 1 bundle), and the shadow rule's outcomes are specified over dictionary
/// entries — the writer's implementation is pinned in `IslandBundlePluginPinsTests`
/// because a command plugin target cannot be imported by a test target.
@Suite("smoke bundle fixture")
struct IslandSmokeBundlePinsTests {

	// MARK: - package + source shape

	@Test("Package.swift ships the WebUISmokeBundle executable target over the runtime and fixtures")
	func packageDeclaresSmokeBundle() throws {
		let manifest = try Self.source(Self.packagePath)
		// the product the `wasm-island` plugin builds with `--product WebUISmokeBundle`.
		#expect(manifest.contains(
			".executable(\n            name: \"WebUISmokeBundle\",\n            targets: [\"WebUISmokeBundle\"]\n        ),"
		))
		let target = try #require(Self.targetBlock(in: manifest))
		#expect(target.contains("\"WebUIClientRuntime\","))
		#expect(target.contains("\"WebUIIslandFixtures\","))
		#expect(target.contains("\"WebUISmokeFeatures\","))
		// the feature module is a target of its own (runtime + wire; no product).
		#expect(manifest.contains(".target(\n            name: \"WebUISmokeFeatures\",\n            dependencies: [\n                \"WebUIClientRuntime\",\n                \"WebUIWire\",\n            ]\n        ),"))
		// the target is an executable target whose name ends in Bundle (the plugin's
		// discovery predicate and the budget model's product predicate).
		#expect(IslandBudgetModel.isProductTargetName("WebUISmokeBundle"))
	}

	@Test("@main struct WebUISmokeBundle: IslandBundle lists counter, width-probe, validate and the smoke feature")
	func smokeBundleDeclaration() throws {
		let source = try Self.source(Self.sourcePath)
		#expect(source.contains("import WebUIClientRuntime"))
		#expect(source.contains("import WebUIIslandFixtures"))
		#expect(source.contains("import WebUISmokeFeatures"))
		#expect(source.contains("@main"))
		#expect(source.contains("struct WebUISmokeBundle: IslandBundle {"))
		#expect(source.contains("static var islands: IslandList {"))
		// declaration order is the builder order: counter, width-probe, validate, then
		// the smoke DOM-action feature (C4-K-fix).
		let counter = try #require(source.range(of: "CounterIsland.self"))
		let width = try #require(source.range(of: "WidthProbeIsland.self"))
		let validate = try #require(source.range(of: "ValidateIsland.self"))
		let feature = try #require(source.range(of: "SmokeDomActionFeature.self"))
		#expect(counter.lowerBound < width.lowerBound)
		#expect(width.lowerBound < validate.lowerBound)
		#expect(validate.lowerBound < feature.lowerBound)
		// the `IslandBundle` extension owns main(); the fixture carries no wasi plumbing,
		// no bespoke export and no separate main.swift beside the @main type.
		#expect(!source.contains("static func main"))
		#expect(!source.contains("@_expose"))
		let mainSwift = Self.packageRoot.appendingPathComponent("Sources/WebUISmokeBundle/main.swift")
		#expect(!FileManager.default.fileExists(atPath: mainSwift.path))
	}

	@Test("the smoke feature declares name + .domOps and NO channels (the builder binds .domAction)")
	func smokeFeatureDeclaration() throws {
		let source = try Self.source("Sources/WebUISmokeFeatures/SmokeDomActionFeature.swift")
		#expect(source.contains("public enum SmokeDomActionFeature: ClientFeature {"))
		#expect(source.contains("public static let name = \"smoke-dom-action\""))
		#expect(source.contains("public static var capabilities: ClientCapabilities { [.domOps] }"))
		#expect(!source.contains("static let channels"), "the feature must take the builder's .domAction default")
		#expect(source.contains("public static func handle("))
		#expect(source.contains("public static func frame("))
		#expect(source.contains(".setAttr(id: request.region, name: \"data-feature-action\", value: request.action)"))
		#expect(source.contains("AnchorTarget(\"island-counter-msg\")"))
		#expect(source.contains(".setAttr(id: frameTarget.idToken, name: \"data-feature-frame\", value: \"1\")"))
	}

	// MARK: - the shadow rule

	@Test("the shadow rule omits a standalone island a bundle member owns, keeps the rest, and survives a merge")
	func shadowRuleSpecification() {
		// the rule `WebUIIslandPlugin.shadowedIslands` implements: a standalone
		// `islands[]` entry is dropped when its `name` is a member name of any
		// `bundles[]` entry — the bundle member wins the name and the route.
		let islands: [[String: Any]] = [
			["name": "chart", "product": "WebUIChartIsland"],
			["name": "counter", "product": "WebUICounterIsland"],
			["name": "validate", "product": "WebUIValidateIsland"],
			["name": "width-probe", "product": "WebUIWidthProbeIsland"],
		]
		let bundles: [[String: Any]] = [
			["name": "smoke", "members": ["counter", "validate", "width-probe"]]
		]
		let shadowed = Self.shadowedIslands(islands, bundles: bundles)
		// the shadowed entries are omitted; the non-overlapping island is kept.
		#expect(shadowed.map { $0["name"] as? String ?? "" } == ["chart"])
		// single-product merge: the existing rows plus a just-built `counter` row (the
		// `--product WebUICounterIsland` merge) still cannot re-add the shadowed name
		// while the bundle entry exists.
		let merged = islands + [["name": "counter", "product": "WebUICounterIsland"]]
		#expect(Self.shadowedIslands(merged, bundles: bundles).map { $0["name"] as? String ?? "" } == ["chart"])
		// a bundle whose members overlap nothing leaves every island row alone.
		#expect(Self.shadowedIslands(islands, bundles: [["name": "smoke", "members": ["other"]]]).count == 4)
		// no bundles at all: no filtering (the pre-C4-G manifest path).
		#expect(Self.shadowedIslands(islands, bundles: []).count == 4)
	}

	// MARK: - the shipped manifest

	@Test("the shipped manifest shadows counter/width-probe/validate while their artifacts stay on disk",
	      .enabled(if: strictTestGuard(FileManager.default.fileExists(atPath: Self.shippedManifestURL.path))))
	func shippedShadowKeepsArtifactsOnDisk() throws {
		let manifest = try IslandsManifest.load(from: Self.shippedManifestURL)
		#expect(manifest.islands.count == 5)
		#expect(manifest.bundles.count == 1)
		let bundle = try #require(manifest.bundles.first)
		#expect(bundle.name == "smoke")
		#expect(bundle.product == "WebUISmokeBundle")
		#expect(bundle.members == ["counter", "smoke-dom-action", "validate", "width-probe"])
		// no agreement rule: the bundle's route name matches no member name
		#expect(!bundle.members.contains(bundle.name))
		let owners = manifest.islands.map(\.name) + bundle.members
		#expect(owners.count == 9)
		#expect(Set(owners).count == 9)
		// the shadowed standalone artifacts remain in the out dir — the per-island
		// regression surface (anatomy pins) is unchanged; only the manifest row is gone.
		let artifacts = Self.packageRoot
			.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
		for product in ["WebUICounterIsland", "WebUIValidateIsland", "WebUIWidthProbeIsland"] {
			let path = artifacts.appendingPathComponent(product + ".wasm")
			#expect(
				FileManager.default.fileExists(atPath: path.path),
				"\(product).wasm must stay on disk as the per-island regression artifact"
			)
		}
	}

	@Test("no member of the smoke bundle declares the bundle's route name (no agreement rule)")
	func bundleRouteNameMatchesNoMemberName() throws {
		// the bundle's manifest name is the product-derived route name (`smoke`); the
		// members are their own `static let name` literals. no agreement is required
		// between the two, and `smoke` is not any member's name.
		let memberFiles = [
			"Sources/WebUIIslandFixtures/CounterIsland.swift",
			"Sources/WebUIIslandFixtures/ValidateIsland.swift",
			"Sources/WebUIIslandFixtures/WidthProbeIsland.swift",
			"Sources/WebUISmokeFeatures/SmokeDomActionFeature.swift",
		]
		for file in memberFiles {
			let text = try Self.source(file)
			#expect(
				!text.contains("static let name = \"smoke\""),
				"\(file) declares the bundle's route name; the bundle name is not an Island.name"
			)
		}
		let bundleSource = try Self.source(Self.sourcePath)
		#expect(!bundleSource.contains("static let name"))
		#expect(bundleSource.contains("struct WebUISmokeBundle: IslandBundle {"))
	}

	@Test("the in-repo bundle row sits under the single-bundle ceiling beside the slot-09 reproof")
	func smokeBundleUnderSingleBundleCeiling() {
		// the in-repo bundle's measured stripped size (475,485 B at the 2026-12-29
		// B3A post-cleanup rebuild) and its headroomPin override (480,300) both sit
		// under the wave-c ratified single-bundle ceiling; the model's bundle ceiling
		// is the tighter of the per-artifact pin and the single-bundle cap.
		let measured = IslandBudgetModel.measuredBundlesAtHead["WebUISmokeBundle.wasm"] ?? 0
		let override = IslandBudgetModel.artifactOverrides["WebUISmokeBundle.wasm"] ?? 0
		#expect(measured == 475_485)
		#expect(override == 480_300)
		#expect(measured <= override)
		#expect(override <= IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: override) == override)
		// the per-artifact budget computed from the smoke closure (floor + 0 + 0) is
		// below the single-bundle cap, so the cap never binds the smoke bundle.
		let budget = IslandBudgetModel.budget(
			artifact: "WebUISmokeBundle.wasm",
			closure: ["WebUIIslandFixtures", "WebUISmokeFeatures"]
		)
		#expect(IslandBudgetModel.bundleCeiling(perArtifact: budget.computedCeiling) == budget.computedCeiling)
		#expect(budget.ceiling == override)
		// the slot-09 SpecAppBundle reproof (818,277 B, 4 members, 1 fetch) is the
		// app-bundle path's measured row and sits under the same ceiling; it is a
		// pinned constant with run-dir provenance, not a repo artifact.
		#expect(IslandBudgetModel.singleBundleReproofMeasured == 818_277)
		#expect(IslandBudgetModel.singleBundleReproofMeasured <= IslandBudgetModel.singleBundleCeiling)
		#expect(IslandBudgetModel.singleBundleCeiling == 1_346_331)
		#expect(IslandBudgetModel.singleBundleCeiling <= IslandBudgetModel.singleBundleRoundBound)
		#expect(IslandBudgetModel.singleBundleReproofMembers == 4)
		#expect(IslandBudgetModel.singleBundleReproofFetches == 1)
		// the 4-member reproof names the bundle's two capability shapes: typed members
		// (beam-curve, load-step, section-spec) plus the chart member.
		#expect(IslandBudgetModel.singleBundleReproofMemberNames == ["beam-curve", "chart", "load-step", "section-spec"])
		// the in-repo smoke bundle is the one repo artifact with a Bundle suffix: the
		// only bundle product in the package manifest.
		#expect(IslandBudgetModel.isProductTargetName("WebUISmokeBundle"))
	}

	// MARK: - helpers

	/// the writer's shadow rule over raw manifest entries: drop any standalone entry
	/// whose name a bundle's `members` owns; keep everything else.
	private static func shadowedIslands(
		_ islands: [[String: Any]],
		bundles: [[String: Any]]
	) -> [[String: Any]] {
		var memberNames: Set<String> = []
		for bundle in bundles {
			for member in bundle["members"] as? [String] ?? [] {
				memberNames.insert(member)
			}
		}
		guard !memberNames.isEmpty else { return islands }
		return islands.filter { entry in
			guard let name = entry["name"] as? String else { return true }
			return !memberNames.contains(name)
		}
	}

	private static let packagePath = "Package.swift"
	private static let sourcePath = "Sources/WebUISmokeBundle/WebUISmokeBundle.swift"

	private static var shippedManifestURL: URL {
		packageRoot.appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
	}

	/// the `.executableTarget(` block declaring `WebUISmokeBundle`, up to its closing `),`.
	private static func targetBlock(in manifest: String) -> String? {
		guard let start = manifest.range(of: ".executableTarget(\n            name: \"WebUISmokeBundle\",") else {
			return nil
		}
		guard let end = manifest.range(of: "\n        ),", range: start.upperBound..<manifest.endIndex) else {
			return nil
		}
		return String(manifest[start.lowerBound..<end.upperBound])
	}

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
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
