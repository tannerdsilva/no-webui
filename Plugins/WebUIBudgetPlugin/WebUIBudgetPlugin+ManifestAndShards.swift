import Foundation
import PackagePlugin
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension WebUIBudgetPlugin {
	// MARK: - the build root and the islands manifest (WA-HR3 HIGH 2 / M2 / M3)

	/// where the budget reads what it grades.
	///
	/// `scratch` is the swiftpm scratch root (`--build-root` /
	/// `WEBUI_BUDGET_BUILD_ROOT`, default `<packageDir>/.build`; `--scratch-path` is
	/// swiftpm's own option and is not a budget-plugin flag, WA-HR3 L10): the build-tool
	/// plugin outputs (`AssetsManifest.json`, `EmbedReceipt.json`) live under its
	/// `plugins/outputs` tree, so a release gate that builds with
	/// `--scratch-path .build/release-gate` must pass that root or the budget grades a
	/// different build's numbers. the wasm-island plugin writes its record and artifacts
	/// to the canonical `<packageDir>/.build` regardless of the scratch path
	/// (`plugin wasm-island` ignores `--scratch-path` for its own outputs), so the island
	/// root is the package's own `.build`.
	struct Roots {
		let packageDir: URL
		let scratch: URL
		var outputs: URL { scratch.appendingPathComponent("plugins").appendingPathComponent("outputs") }
		var islandRoot: URL { packageDir.appendingPathComponent(".build") }
		var islandDir: URL {
			islandRoot
				.appendingPathComponent("out")
				.appendingPathComponent("Products")
				.appendingPathComponent("Release-webassembly-wasm32")
		}
		var islandsManifest: URL {
			islandRoot.appendingPathComponent("wasm-islands").appendingPathComponent("IslandsManifest.json")
		}
	}

	/// one `islands[]`/`bundles[]` entry from `.build/wasm-islands/IslandsManifest.json`.
	struct ManifestArtifact {
		let kind: String
		let name: String
		let product: String
		/// the recorded package-relative artifact path (held to the out dir, M3).
		let artifact: String
		let bytes: Int
		let members: [String]
	}

	/// the islands manifest's `islands[]` and `bundles[]`, read in full. an absent
	/// manifest yields empty lists and no error (the caller turns the absence into a
	/// breach when the package has Island/Bundle targets); a present-but-unreadable or
	/// malformed one yields an error string (fail-closed: its entries must not be
	/// silently dropped and the artifacts judged as islands).
	static func islandsManifest(at url: URL) -> (islands: [ManifestArtifact], bundles: [ManifestArtifact], error: String?) {
		guard posixFileExists(url.path) else { return ([], [], nil) }
		guard let data = FileManager.default.contents(atPath: url.path),
			  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let schema = root["schema"] as? Int, schema >= 1, schema <= 2,
			  let rawIslands = root["islands"] as? [[String: Any]]
		else {
			return ([], [], "IslandsManifest.json: unreadable or not a schema-1/2 manifest at \(url.path)")
		}
		func entries(_ raw: [[String: Any]], kind: String) -> (values: [ManifestArtifact], error: String?) {
			var values: [ManifestArtifact] = []
			for entry in raw {
				guard let product = entry["product"] as? String, !product.isEmpty,
					  let artifact = entry["artifact"] as? String, !artifact.isEmpty,
					  let bytes = entry["bytes"] as? Int
				else {
					return ([], "IslandsManifest.json: a \(kind)s[] entry names no product/artifact/bytes")
				}
				values.append(ManifestArtifact(
					kind: kind,
					name: entry["name"] as? String ?? product,
					product: product,
					artifact: artifact,
					bytes: bytes,
					members: entry["members"] as? [String] ?? []
				))
			}
			return (values, nil)
		}
		let islands = entries(rawIslands, kind: "island")
		if let error = islands.error { return ([], [], error) }
		guard schema >= 2 else { return (islands.values, [], nil) }
		guard let rawBundles = root["bundles"] as? [[String: Any]] else {
			return ([], [], "IslandsManifest.json: schema \(schema) carries no bundles[] array at \(url.path)")
		}
		let bundles = entries(rawBundles, kind: "bundle")
		if let error = bundles.error { return ([], [], error) }
		return (islands.values, bundles.values, nil)
	}

	/// the scope names `designer/assets/page-scopes.txt` declares — the build's shard
	/// vocabulary. the budget cannot import `WebUIBuild`'s `CSSScopeFile`, so it reads
	/// the same `name: class …` grammar: a top-level line that is neither blank nor a
	/// comment, split at its first colon.
	static func pageScopeNames(in assets: URL) -> [String] {
		let url = assets.appendingPathComponent("page-scopes.txt")
		guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
		var names: [String] = []
		for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
			guard let first = line.first, first != "#", first != " ", first != "\t" else { continue }
			guard let colon = line.firstIndex(of: ":") else { continue }
			let name = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
			guard !name.isEmpty else { continue }
			names.append(name)
		}
		return names
	}

	/// the capability name an island product derives (`WebUICanvaWorkspaceIsland` →
	/// `canva-workspace`) — mirrors `WebUIIslandPlugin.derivedName(for:suffix:)`, which
	/// the budget plugin cannot import (a separate executable target).
	static func capabilityName(for product: String) -> String {
		var base = product
		if base.hasPrefix("WebUI") { base.removeFirst("WebUI".count) }
		if base.hasSuffix("Island") { base.removeLast("Island".count) }
		guard !base.isEmpty else { return product.lowercased() }
		let characters = Array(base)
		var output = ""
		for (index, character) in characters.enumerated() {
			if character.isUppercase, index > 0 {
				let previous = characters[index - 1]
				let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
				if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
					output.append("-")
				}
			}
			output.append(character.lowercased())
		}
		return output
	}

	/// artifacts the architecture has retired. if one is still on disk it is a stale
	/// build product, not a shipped surface — reported so nobody ships it by accident,
	/// but not a breach (it cannot ship: `.build/out` is gitignored).
	/// the monolith is dropped from the default path;
	/// this list is where that decision becomes operational.
	static let retiredArtifacts: Set<String> = ["WebUIClient.wasm"]

	/// per-scope ceilings for the pruned sheets (D19). every shipped page scope
	/// gets its own row AND its own ceiling: an average over the blocks family
	/// would let one heavy page hide, which is the exact failure this section is
	/// for.
	///
	/// measured 2026-12-07 on this tree, from the asset tool's manifest:
	/// the numbers include the BEM *family* closure: declaring `button` keeps
	/// `button--danger` and `button__icon`, because a mounted component (and a
	/// client-toggled state token) emits those without the page's markup naming
	/// them.
	///
	///   showcase            127,269 raw / 20,262 gz / 16,844 br  (453 classes)
	///   blocks-index         26,925 / 6,019 / 5,210   (10 classes)
	///   blocks-dashboard     36,815 / 7,542 / 6,532   (48)
	///   blocks-login         27,908 / 6,174 / 5,346   (14)
	///   blocks-signup        27,908 / 6,174 / 5,346   (20)
	///   blocks-sidebar-*     34,560 / 7,077 / 6,165   (44)
	///   blocks-patterns      33,813 / 7,019 / 6,095   (35)
	///
	/// the showcase demos a third of the sheet, so it carries its own pin; every
	/// other page is pinned at the blocks family's largest measurement + ~8%.
	/// re-pinned 2026-12-18 (wave 2, W2-I24): the W2 dark/responsive and
	/// extraction churn moved the heaviest non-showcase shard (`blocks-dashboard`,
	/// 48 classes) to 39,450 raw / 7,604 gz / 6,586 br (base 1aade53, from the
	/// asset tool's manifest). the shared page pin moves to the smallest hundred
	/// strictly above the heaviest measurement.
	/// re-pinned 2026-12-21 (round 2, S-B15): the accent delta tokens + rules
	/// (`--color-success-on-accent` / `--color-danger-on-accent`,
	/// `.stat-card--accent .delta--up/down`) land in `blocks-dashboard` through
	/// the `stat` BEM family closure: measured 39,477 raw / 7,611 gz / 6,612 br.
	/// raw and gz stay under their pins; br moves to the next hundred (6,700,
	/// +1.5% headroom).
	/// re-pinned 2026-12-23 (round 2, WA-11b): the native popover/dialog rules
	/// (`[popover]` reset + `:popover-open` + `::backdrop`, the drawer's modal
	/// dialog rules) land in `blocks-dashboard` through its 48-class closure:
	/// measured 39,900 raw / 7,708 gz / 6,684 br. the shared page pin moves to
	/// the smallest hundred strictly above each heaviest measurement (raw
	/// 40,000, gz 7,800; br stays 6,700).
	/// re-pinned 2026-12-23 (round 2, WA-12): the css anchor positioning block
	/// (30 attribute-gated rules, kept by every shard because a class-less
	/// selector is always reachable) lands in every page shard; the heaviest
	/// (`blocks-dashboard`, 48 classes) measures 43,268 raw / 8,196 gz / 7,031
	/// br. the shared page pin moves to the smallest hundred strictly above each
	/// measurement — raw 43,300, gz 8,200, br 7,100.
	/// re-pinned 2026-12-23 (round 2, WA-16): the native autogrow css hook
	/// (`textarea[data-autogrow] { field-sizing: content }`) lands in the
	/// `blocks-dashboard` shard (it renders a textarea); measured 43,316 raw /
	/// 8,219 gz / 7,066 br. the shared page pin moves to the smallest hundred
	/// strictly above each measurement — raw 43,400, gz 8,300; br holds 7,100.
	/// re-pinned 2026-12-23 (round 2, WA-21, WA-HR3 L1 headroom policy): measured
	/// 43,213 raw / 8,193 gz / 7,014 br (blocks-dashboard) -> headroomPin 43,700
	/// (+487) / 8,300 (+107) / 7,200 (+186).
	/// re-pinned 2026-12-24 (round 2, D-C2): the whitespace-collapsing minifier
	/// shrinks every shard with the sheet. measured on this tree, from the asset
	/// tool's manifest: showcase 117,799 raw / 18,625 gz / 15,783 br; the heaviest
	/// non-showcase shard (`blocks-dashboard`, 48 classes) 40,184 raw / 7,838 gz /
	/// 6,795 br -> headroomPin (showcase) 119,000 / 18,900 / 16,000, headroomPin
	/// (page) 40,600 / 8,000 / 6,900.
	/// re-measured 2026-12-24 (round 2, D-C3): the dark-pass derivation and the
	/// duplicate-selector merge move no shard — `.tooltip-container` is in no
	/// scope's class closure, and the derived media pass is pruned by the same
	/// reachability test as its `[data-theme="dark"]` source. every row is the D-C2
	/// measurement unchanged; the pins hold.
	/// re-measured 2026-12-24 (round 2, D-C3-fix): the media block no longer ships
	/// the 56 component mirrors, so every shard that reaches a dark component rule
	/// shrinks: showcase 113,866 raw / 18,362 gz / 15,534 br; the heaviest
	/// non-showcase shard (`blocks-dashboard`, 48 classes) 39,543 raw / 7,787 gz /
	/// 6,726 br -> headroomPin (showcase) 115,100 / 18,600 / 15,700, headroomPin
	/// (page) 40,000 / 7,900 / 6,900. the measurements are carried beside the pins
	/// (D-B5-5) for the row-policy check and re-derived by
	/// `BudgetAggregateTests.servedSheetAndPageShardsReproduceThePins`.
	/// re-measured 2026-12-25 (round 2, D-FIX-H2 — the pruner's class-exact
	/// reachability, no BEM stem closure): every build-time page shard shrinks
	/// 17–25% because the prune keeps only the rules the scope's own classes
	/// name. showcase 93,107 raw / 15,422 gz / 13,235 br -> headroomPin 94,100 /
	/// 15,600 / 13,400. the heaviest non-showcase shard is now `blocks-patterns`
	/// by raw (28,879) and `blocks-sidebar-*` by gz/br (5,965 / 5,245): the
	/// carried measurement is the per-column maximum (28,879 raw / 5,965 gz /
	/// 5,245 br) -> headroomPin 29,200 / 6,100 / 5,400, and every page row stays
	/// under each column ceiling (blocks-dashboard 27,281 / 5,842 / 5,143).
	/// re-measured 2026-12-25 (round 2, D-FIX-H3 — the literal family table on
	/// the build-time page shards too): every page shard now carries the flat
	/// runtime classes and the keyed families whose witness its scope declares,
	/// so the page shards grow 4–10 KB. showcase 97,720 raw / 16,054 gz / 13,779
	/// br -> headroomPin 98,700 / 16,300 / 14,000. the heaviest non-showcase
	/// shard by raw is `blocks-sidebar-*` (37,561) and by gz/br `blocks-dashboard`
	/// (7,383 / 6,489): the carried measurement is the per-column maximum
	/// (37,561 raw / 7,383 gz / 6,489 br) -> headroomPin 38,000 / 7,500 / 6,600,
	/// and every page row stays under each column ceiling.
	/// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN): the app-shell sidebar
	/// classes moved showcase to 97,862 / 16,076 / 13,768 -> headroomPin 98,900 /
	/// 16,300 / 14,000, and the page maxima (blocks-sidebar-* raw,
	/// blocks-dashboard gz/br) to 37,703 / 7,404 / 6,509 -> 38,100 / 7,600 /
	/// 6,700.
	/// re-measured 2026-12-29 (B3A post-cleanup — the dead duplicate `@keyframes br-spin`
	/// left the sheet, so every pruned shard drops ~49 raw): showcase 98,829 / 16,405 /
	/// 14,031 -> headroomPin 99,900 / 16,600 / 14,200; the page maxima (blocks-sidebar-*
	/// raw, blocks-dashboard gz/br) are 38,670 / 7,698 / 6,766 -> 39,100 / 7,800 / 6,900.
	/// re-measured 2026-12-31 (W1-3 `[data-webui-island]` rule, +48 B in every shard):
	/// showcase 98,877 / 16,417 / 14,002 -> 99,900 / 16,600 / 14,200; page maxima
	/// 38,718 / 7,710 / 6,795 -> 39,200 / 7,900 / 6,900.
	/// re-measured 2026-12-31 (W2-2 island-by-default charts: `island-chart` joins the
	/// showcase and blocks-dashboard scopes): showcase 98,915 / 16,429 / 13,992 ->
	/// 100,000 / 16,600 / 14,200; page maxima 38,718 / 7,719 / 6,786 -> 39,200 / 7,900 / 6,900.
	static let showcaseShardMeasured = (raw: 98_915, gz: 16_429, br: 13_992)
	static let pageShardMeasured = (raw: 38_718, gz: 7_719, br: 6_786)
	static let showcaseShardCeiling = (raw: 100_000, gz: 16_600, br: 14_200)
	static let pageShardCeiling = (raw: 39_200, gz: 7_900, br: 6_900)

	/// the ceiling that applies to one page shard, by scope name.
	static func shardCeiling(for scope: String) -> (raw: Int, gz: Int, br: Int) {
		scope == "showcase" ? showcaseShardCeiling : pageShardCeiling
	}

	/// the consumer / declared shard row (D-C4/D-C6): the sheet a page that opted
	/// into `.styleSharding(.automatic)` links at render time.
	///
	/// `WebUIAssetTool` prunes the build-time page shards that `AssetsManifest.json`
	/// records (`served.shards`). a render-time declaration is pruned in the process,
	/// memoised per class set and registered under its content address — it never
	/// reaches the manifest, so this row cannot be read from the manifest the way the
	/// page-shard rows are. its measured value is the representative blocks-dashboard
	/// measurement that `Tests/WebUITests/StyleShardingTests.swift` re-derives from
	/// the live render on every run (the render-time prune unions
	/// `HTMLClassValidator.engineClasses`, which is why it is heavier than the
	/// build-time `blocks-dashboard` row); a growth trips that test pin first and
	/// leaves this row breaching until the constant and its ceiling are re-pinned.
	///
	/// the runtime ships no compressed twin — the framework compresses at build time
	/// by design, and a declared sheet has no build pass — so the row is raw-only and
	/// reports gzip/brotli `n/a` rather than inventing a compressed number.
	///
	/// measured 2026-12-24 (round 2, D-C4 via StyleShardingTests, this tree):
	/// blocks-dashboard `.styleSharding(.automatic)` = 41,771 raw of the 252,661 full
	/// sheet (83.5% pruned, one `/__assets/css.<tag>` link, 0 fallbacks) -> headroomPin
	/// 42,200 (+429).
	/// re-pinned 2026-12-25 (round 2, D-FIX-G1 — the runtime-state class union):
	/// `DesignSystemAssets.runtimeStateClasses` (tr--selected, tr--expanded,
	/// empty-state, fill-slot, icon) joins every declared-sheet prune, so the
	/// representative shard carries the table's state rules and the zero-row
	/// empty state (the guard no longer ships the full-sheet fallback on the
	/// first select / expand / zero-row search). measured = 43,338 raw of the
	/// 252,661 full sheet (82.8% pruned, +1,567) -> headroomPin 43,800 (+462;
	/// the 1% term, 434 B, dominates the +100 B floor).
	/// re-measured 2026-12-25 (round 2, D-FIX-H2 — the class-exact pruner, the
	/// flat runtime-state table and the keyed `table`/`avatar-stack` families):
	/// the stem closure is gone, so the representative dashboard shard drops the
	/// whole BEM families its declaration cannot name and keeps only the classes
	/// it declares plus the explicit runtime-state table (the dashboard declares
	/// `table`, so it carries the keyed table family too).
	/// measured = 34,647 raw of the 252,661 full sheet (86.3% pruned) ->
	/// headroomPin 35,000 (+353; the 1% term, 347 B, dominates the +100 floor).
	/// re-measured 2026-12-25 (round 2, D-FIX-H3 — the literal family table):
	/// the flat set grows to 31 tokens (the inline-edit cycle and the accordion's
	/// appearances) and the dashboard's resting witnesses (card, chart, grid,
	/// num, stat, table) carry their keyed families, while the table family adds
	/// its literal prop variants. measured = 39,263 raw of the 252,661 full sheet
	/// (84.5% pruned) -> headroomPin 39,700 (+437; the 1% term, 393 B, dominates
	/// the +100 floor). the +4,616 delta over H2 is flat +2,004, keyed families
	/// +1,749 and table family growth +863.
	/// re-measured 2026-12-25 (round 2, D-FIX-H4 — the `.modal` native-dialog css
	/// rules): the consumer shard is unchanged at 39,263 raw (the dashboard
	/// declares no `.modal`), against the 252,767 full sheet (84.5% pruned).
	static let consumerShardName = "consumer-shard"
	/// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN): the sheet growth moved
	/// the representative dashboard shard 39,376 -> 39,405 -> headroomPin 39,800.
	/// re-measured 2026-12-29 (B3A post-cleanup): the shrunk sheet moved the
	/// representative blocks-dashboard render-time shard 40,421 -> 40,372 -> headroomPin 40,800.
	/// re-measured 2026-12-31 (W1-3 `[data-webui-island]` rule, +48 B): 40,420 -> headroomPin 40,900.
	/// re-measured 2026-12-31 (W2-2 island-by-default blocks dashboard: `.island-chart` rule,
	/// +38 B): 40,458 -> headroomPin 40,900.
	static let consumerShardMeasured = 40_458
	static let consumerShardCeiling = 40_900

	// MARK: - the served manifest

	/// one pruned page sheet as the build recorded it.
	struct ServedShard {
		let name: String
		let classes: Int
		let raw: Int
		let gz: Int
		let br: Int
	}

	/// the `served` block `WebUIAssetTool` wrote: per-surface byte rows plus the
	/// page shards. split out because `shards` is an array, and a naive
	/// `[String: [String: Int]]` cast over the whole block silently fails — which
	/// would drop the gate back to measuring working files without saying so.
	struct ServedManifest {
		/// the manifest file the numbers came from (named in breaches).
		var path: String
		/// the manifest's modification date — the build stamp the staleness check reads.
		var modified: Date?
		var surfaces: [String: [String: Int]]
		/// the generated client fragments (`served.clientModules`),
		/// keyed by feature-module name (`a11y-ext`, `islands`, …).
		var clientModules: [String: [String: Int]]
		/// `served.retiredModules` — a retired module must ship no bytes.
		var retiredModules: [String]
		/// `served.shardInstaller` — the installer overhead the whole-js fold adds.
		var installer: [String: Int]?
		var shards: [ServedShard]
		/// the package-relative inputs the build read (`inputs`), for the staleness check.
		var inputs: [String]
	}

	/// `WebUIAssetTool` writes the served byte counts next to the generated assets, which
	/// live in a plugin-work path whose hash SwiftPM owns. found by walking the known
	/// shape under the build root's `plugins/outputs` rather than guessing the hash.
	static func servedManifest(roots: Roots) -> ServedManifest? {
		let outputs = roots.outputs
		for packageName in directoryEntryNames(outputs.path) {
			let package = outputs.appendingPathComponent(packageName)
			for targetName in directoryEntryNames(package.path) {
				let target = package.appendingPathComponent(targetName)
				let manifest = target
					.appendingPathComponent("destination")
					.appendingPathComponent("WebUIBuildPlugin")
					.appendingPathComponent("AssetsManifest.json")
				guard let data = FileManager.default.contents(atPath: manifest.path),
					  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
					  let served = root["served"] as? [String: Any]
				else { continue }
				var surfaces: [String: [String: Int]] = [:]
				for (key, value) in served {
					// `clientModules` is a nested map and `shards` an array — neither is a
					// single surface row.
					guard key != "clientModules", key != "shards", key != "retiredModules",
						  key != "shardInstaller", key != "tokens" else { continue }
					guard let row = value as? [String: Any] else { continue }
					var numbers: [String: Int] = [:]
					for (field, raw) in row {
						if let number = raw as? Int { numbers[field] = number }
					}
					surfaces[key] = numbers
				}
				var clientModules: [String: [String: Int]] = [:]
				if let modules = served["clientModules"] as? [String: Any] {
					for (name, value) in modules {
						guard let row = value as? [String: Any] else { continue }
						var numbers: [String: Int] = [:]
						for (field, raw) in row {
							if let number = raw as? Int { numbers[field] = number }
						}
						clientModules[name] = numbers
					}
				}
				var installer: [String: Int]?
				if let row = served["shardInstaller"] as? [String: Any] {
					var numbers: [String: Int] = [:]
					for (field, raw) in row {
						if let number = raw as? Int { numbers[field] = number }
					}
					installer = numbers
				}
				var shards: [ServedShard] = []
				for entry in (served["shards"] as? [[String: Any]]) ?? [] {
					shards.append(ServedShard(
						name: entry["name"] as? String ?? "?",
						classes: entry["classes"] as? Int ?? 0,
						raw: entry["raw"] as? Int ?? 0,
						gz: entry["gz"] as? Int ?? 0,
						br: entry["br"] as? Int ?? 0
					))
				}
				let modified = posixModificationDate(manifest.path)
				return ServedManifest(
					path: manifest.path,
					modified: modified,
					surfaces: surfaces,
					clientModules: clientModules,
					retiredModules: served["retiredModules"] as? [String] ?? [],
					installer: installer,
					shards: shards,
					inputs: (root["inputs"] as? [String]) ?? []
				)
			}
		}
		return nil
	}

	/// brotli byte count for a file — the `working*` fallback's third column.
	/// `nil` when the host has no `brotli`; the raw ceilings still enforce.
	func brotliSize(of url: URL) -> Int? {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		process.arguments = ["brotli", "-q", "11", "-c", url.path]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = Pipe()
		do {
			try process.run()
		} catch {
			return nil
		}
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0, !data.isEmpty else { return nil }
		return data.count
	}

	/// every `EmbedReceipt.json` the embed plugin wrote — found by walking the known
	/// plugin-output shape under the build root rather than guessing the package hash
	/// swiftpm owns.
	static func embedReceipts(roots: Roots) -> [URL] {
		let outputs = roots.outputs
		var found: [URL] = []
		for packageName in directoryEntryNames(outputs.path) {
			let package = outputs.appendingPathComponent(packageName)
			for targetName in directoryEntryNames(package.path) {
				let target = package.appendingPathComponent(targetName)
				let receipt = target
					.appendingPathComponent("destination")
					.appendingPathComponent("WebUIEmbedPlugin")
					.appendingPathComponent("EmbedReceipt.json")
				if posixFileExists(receipt.path) {
					found.append(receipt)
				}
			}
		}
		return found
	}

	/// gzip byte count for a file, or nil when `gzip` is unavailable. the plugin sandbox
	/// permits spawning; if it does not, the compressed column degrades to `n/a` and only
	/// the raw ceilings are enforced rather than the gate lying.
	func gzipSize(of url: URL) -> Int? {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		process.arguments = ["gzip", "-n", "-9", "-c", url.path]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = Pipe()
		do {
			try process.run()
		} catch {
			return nil
		}
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0 else { return nil }
		return data.count
	}
}
