import Foundation
import PackagePlugin
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@main
struct WebUIBudgetPlugin: CommandPlugin {
	func performCommand(context: PluginContext, arguments: [String]) async throws {
		let packageDir = context.package.directoryURL
		let assets = packageDir
			.appendingPathComponent("designer")
			.appendingPathComponent("assets")

		// the build root (WA-HR3 HIGH 2 / L10): `--build-root` /
		// `WEBUI_BUDGET_BUILD_ROOT` name the swiftpm scratch the build wrote its plugin
		// outputs under; the release gate passes the scratch it built with and `--strict`.
		// `--scratch-path` is swiftpm's own option, not this plugin's: it is not accepted
		// here (a forwarded one throws as an unknown argument rather than silently
		// grading `<pkg>/.build`).
		var scratchArgument: String?
		var strict = ProcessInfo.processInfo.environment["WEBUI_BUDGET_STRICT"] == "1"
		var argumentIndex = 0
		while argumentIndex < arguments.count {
			let argument = arguments[argumentIndex]
			switch argument {
			case "--build-root":
				argumentIndex += 1
				guard argumentIndex < arguments.count, !arguments[argumentIndex].isEmpty else {
					throw BudgetError("\(argument) needs a directory")
				}
				scratchArgument = arguments[argumentIndex]
			case "--strict":
				strict = true
			default:
				throw BudgetError("unknown budget argument '\(argument)' — usage: plugin budget [--build-root <dir>] [--strict]")
			}
			argumentIndex += 1
		}
		if let fromEnvironment = ProcessInfo.processInfo.environment["WEBUI_BUDGET_BUILD_ROOT"],
		   !fromEnvironment.isEmpty, scratchArgument == nil {
			scratchArgument = fromEnvironment
		}
		let scratch: URL
		if let scratchArgument {
			scratch = scratchArgument.hasPrefix("/")
				? URL(fileURLWithPath: scratchArgument).standardizedFileURL
				: packageDir.appendingPathComponent(scratchArgument).standardizedFileURL
		} else {
			scratch = packageDir.appendingPathComponent(".build").standardizedFileURL
		}
		let roots = Roots(packageDir: packageDir, scratch: scratch)

		let manifest = Self.servedManifest(roots: roots)
		var breaches: [String] = []
		breaches.append(contentsOf: Self.rowPolicyBreaches())
		if manifest == nil && strict {
			breaches.append("strict: no AssetsManifest.json under \(roots.outputs.path) — refusing to grade a build with no served manifest (check the build root: --build-root / WEBUI_BUDGET_BUILD_ROOT)")
		}
		var rows: [(String, String, Int, String, String, String, String)] = []
		var fold = JsFold()

		for ceiling in Self.ceilings {
			var raw: Int
			var gz: Int?
			var br: Int?
			var source: String

			if let served = manifest?.surfaces[ceiling.surface] {
				guard let servedRaw = served["raw"] else {
					breaches.append("\(ceiling.surface): served row in AssetsManifest.json carries no raw byte count")
					continue
				}
				raw = servedRaw
				gz = (served["gz"] ?? 0) > 0 ? served["gz"] : nil
				br = (served["br"] ?? 0) > 0 ? served["br"] : nil
				source = "served"
			} else {
				// no manifest yet (nothing built, or the tool predates it): measure the
				// working file. it is LARGER than what ships, so this is conservative —
				// and the row says so, because a proxy silently mistaken for the real
				// number is how the first pin went wrong.
				let url = assets.appendingPathComponent(ceiling.label)
				guard let data = FileManager.default.contents(atPath: url.path) else {
					breaches.append("\(ceiling.label): missing at \(url.path)")
					continue
				}
				raw = data.count
				gz = gzipSize(of: url)
				br = brotliSize(of: url)
				source = "working*"
			}
			// WA-HR3 M5: a pinned row with no compressed measurement must not silently
			// disable the compressed columns — strict mode breaches.
			if gz == nil || br == nil {
				let missing = [gz == nil ? "gz" : nil, br == nil ? "br" : nil].compactMap { $0 }
				if strict {
					breaches.append("\(ceiling.surface): no \(missing.joined(separator: "/")) measurement — every pinned row carries gz and br in strict mode (M5)")
				}
			}

			if raw > ceiling.raw {
				breaches.append("\(ceiling.surface): \(raw) raw bytes > \(ceiling.raw) pinned")
			}
			var gzVerdict = "—"
			if let gz, let limit = ceiling.gz {
				gzVerdict = gz <= limit ? "ok" : "OVER"
				if gzVerdict == "OVER" {
					breaches.append("\(ceiling.surface): \(gz) gzip bytes > \(limit) pinned")
				}
			}
			var brVerdict = "—"
			if let br, let limit = ceiling.br {
				brVerdict = br <= limit ? "ok" : "OVER"
				if brVerdict == "OVER" {
					breaches.append("\(ceiling.surface): \(br) brotli bytes > \(limit) pinned")
				}
			}
			// the whole-js fold counts the seven JS surfaces, whether the row came
			// from the manifest or from the working file.
			if Self.jsAggregateSurfaces.contains(ceiling.surface) {
				fold.add(raw: raw, gz: gz, br: br)
			}
			let rawVerdict = raw <= ceiling.raw ? "ok" : "OVER"
			rows.append((
				ceiling.surface,
				"\(rawVerdict)/\(gzVerdict)/\(brVerdict)",
				raw,
				gz.map(String.init) ?? "n/a",
				br.map(String.init) ?? "n/a",
				source,
				"raw≤\(ceiling.raw) gz≤\(ceiling.gz.map(String.init) ?? "-") br≤\(ceiling.br.map(String.init) ?? "-")"
			))
		}

		// per-client-module rows (C2 G7): the generated client fragments the server
		// serves as content-addressed shards. each carries its own ceiling so one heavy
		// module cannot hide inside a family average. the pinned table is the ceiling
		// vocabulary; the manifest's `clientModules` keys are the shipped set — a key
		// with no pinned row breaches (WA-HR3 L2) and a live pinned module missing from
		// the manifest breaches (M2).
		var clientRows: [(String, String, Int, String, String, String, String)] = []
		if let manifest {
			let recorded = Set(manifest.clientModules.keys)
			for name in recorded.sorted() where !Self.clientModuleCeilings.contains(where: { $0.name == name }) {
				breaches.append("client module \(name): in AssetsManifest.json clientModules with no pinned ceiling row")
			}
			for ceiling in Self.clientModuleCeilings where ceiling.raw > 0 && !recorded.contains(ceiling.name) {
				breaches.append("client module \(ceiling.name): live module missing from AssetsManifest.json clientModules")
			}
			for name in manifest.retiredModules where !name.isEmpty {
				breaches.append("client module \(name): reported retired but the build still emitted it")
			}
		}
		for ceiling in Self.clientModuleCeilings {
			var raw: Int
			var gz: Int?
			var br: Int?
			var source: String
			if let served = manifest?.clientModules[ceiling.name] {
				guard let servedRaw = served["raw"] else {
					breaches.append("client module \(ceiling.name): served row carries no raw byte count")
					continue
				}
				raw = servedRaw
				gz = (served["gz"] ?? 0) > 0 ? served["gz"] : nil
				br = (served["br"] ?? 0) > 0 ? served["br"] : nil
				source = "served"
				if gz == nil || br == nil {
					let missing = [gz == nil ? "gz" : nil, br == nil ? "br" : nil].compactMap { $0 }
					if strict {
						breaches.append("client module \(ceiling.name): no \(missing.joined(separator: "/")) measurement (M5)")
					}
				}
			} else if ceiling.raw == 0 {
				// a retired module row (zero ceiling): the fragment file is gone
				// and the manifest omits it — zero bytes is the pinned state
				// (WA-12 retired the anchor shard this way).
				raw = 0
				gz = nil
				br = nil
				source = "retired"
			} else if let wrapped = Self.wrappedClientFragment(name: ceiling.name, assets: assets) {
				// the manifest is absent: measure the wrapped fragment the tool
				// would generate (strip the `// attrs:` line, apply the envelope).
				raw = wrapped.utf8.count
				gz = compressedSize(of: wrapped, kind: .gzip)
				br = compressedSize(of: wrapped, kind: .brotli)
				source = "wrapped*"
			} else {
				breaches.append("client module \(ceiling.name): missing at \(assets.appendingPathComponent("engine/features/\(ceiling.name).js").path)")
				continue
			}
			let rawVerdict = raw <= ceiling.raw ? "ok" : "OVER"
			if rawVerdict == "OVER" {
				breaches.append("client module \(ceiling.name): \(raw) raw bytes > \(ceiling.raw) pinned")
			}
			var gzVerdict = "—"
			if let gz, let limit = ceiling.gz {
				gzVerdict = gz <= limit ? "ok" : "OVER"
				if gzVerdict == "OVER" {
					breaches.append("client module \(ceiling.name): \(gz) gzip bytes > \(limit) pinned")
				}
			}
			var brVerdict = "—"
			if let br, let limit = ceiling.br {
				brVerdict = br <= limit ? "ok" : "OVER"
				if brVerdict == "OVER" {
					breaches.append("client module \(ceiling.name): \(br) brotli bytes > \(limit) pinned")
				}
			}
			// the whole-js fold counts the non-retired modules (a retired zero row
			// carries no bytes and is not a member).
			if ceiling.raw > 0 {
				fold.add(raw: raw, gz: gz, br: br)
			}
			clientRows.append((
				"client:\(ceiling.name)",
				"\(rawVerdict)/\(gzVerdict)/\(brVerdict)",
				raw,
				gz.map(String.init) ?? "n/a",
				br.map(String.init) ?? "n/a",
				source,
				"raw≤\(ceiling.raw) gz≤\(ceiling.gz.map(String.init) ?? "-") br≤\(ceiling.br.map(String.init) ?? "-")"
			))
		}

		// the passkeys asset (WA-HR3 M4): its embed manifest carries no `minify` flag, so
		// the served bytes ARE its source bytes. the budget measures the source and holds
		// the embed receipt to it — a receipt whose raw/gz disagree means the
		// served-vs-source contract moved and the fold (and KernelFreeze) must re-pin.
		var passkeys: (raw: Int, gz: Int?, br: Int?)? = nil
		let passkeysURL = packageDir.appendingPathComponent(Self.passkeysSource)
		if let data = FileManager.default.contents(atPath: passkeysURL.path) {
			passkeys = (raw: data.count, gz: gzipSize(of: passkeysURL), br: brotliSize(of: passkeysURL))
			fold.add(raw: data.count, gz: passkeys?.gz, br: passkeys?.br)
		} else {
			breaches.append("\(Self.passkeysSource): missing at \(passkeysURL.path)")
		}

		// the whole-js aggregate: the Hard JS Boundary's whole-surface ratchet. a file
		// inside its own row still trips this one, which is the point. the fold is the 7
		// surfaces + the non-retired client modules + passkeys + the shard installer
		// overhead (WA-HR3 M1); a missing member or a member without a compressed
		// measurement is a breach in strict mode rather than a quietly smaller fold or a
		// `n/a` verdict (M5).
		//
		// WA-HR3 L11: the non-strict quick path never stays silent about what it skipped —
		// each skipped check appends a loud STALE/N-A note the report prints.
		var nonStrictNotes: [String] = []
		if !strict {
			nonStrictNotes.append("STALE-NOT-CHECKED: staleness (a manifest input newer than AssetsManifest.json, a deleted source, a shard-set mismatch) is only checked in strict mode — pass --strict")
		}
		var installer = Self.jsInstallerOverhead
		if let recorded = manifest?.installer {
			if recorded["raw"] != Self.jsInstallerOverhead.raw
				|| recorded["gz"] != Self.jsInstallerOverhead.gz
				|| recorded["br"] != Self.jsInstallerOverhead.br {
				breaches.append(
					"js aggregate: AssetsManifest.json shardInstaller \(recorded["raw"] ?? 0)/\(recorded["gz"] ?? 0)/\(recorded["br"] ?? 0) != pinned \(Self.jsInstallerOverhead.raw)/\(Self.jsInstallerOverhead.gz)/\(Self.jsInstallerOverhead.br) — re-pin the fold"
				)
			}
			installer = (
				raw: recorded["raw"] ?? Self.jsInstallerOverhead.raw,
				gz: recorded["gz"] ?? Self.jsInstallerOverhead.gz,
				br: recorded["br"] ?? Self.jsInstallerOverhead.br
			)
		} else if strict {
			breaches.append("js aggregate: AssetsManifest.json carries no shardInstaller row — the installer overhead cannot be folded (rebuild)")
		} else {
			nonStrictNotes.append("N-A: AssetsManifest.json carries no shardInstaller row — folding the pinned \(Self.jsInstallerOverhead.raw)/\(Self.jsInstallerOverhead.gz)/\(Self.jsInstallerOverhead.br) instead (rebuild or run --strict)")
		}
		let aggregateRaw = fold.raw + installer.raw
		let aggregateGzip = fold.gz + installer.gz
		let aggregateBrotli = fold.br + installer.br
		if fold.members != Self.jsAggregateMembers {
			breaches.append(
				"js aggregate: \(fold.members) member(s) folded, expected \(Self.jsAggregateMembers) (7 surfaces + 7 client modules + passkeys)"
			)
		}
		if fold.gzMissing > 0 && strict {
			breaches.append("js aggregate: \(fold.gzMissing) member(s) carry no gzip measurement")
		} else if fold.gzMissing > 0 {
			nonStrictNotes.append("N-A: \(fold.gzMissing) member(s) carry no gzip measurement — the aggregate gzip column reads n/a (install gzip/brotli, rebuild or run --strict)")
		}
		if fold.brMissing > 0 && strict {
			breaches.append("js aggregate: \(fold.brMissing) member(s) carry no brotli measurement")
		} else if fold.brMissing > 0 {
			nonStrictNotes.append("N-A: \(fold.brMissing) member(s) carry no brotli measurement — the aggregate brotli column reads n/a (install gzip/brotli, rebuild or run --strict)")
		}
		let aggregateRawVerdict = aggregateRaw <= Self.jsAggregateRaw ? "ok" : "OVER"
		if aggregateRaw > Self.jsAggregateRaw {
			breaches.append(
				"js aggregate: \(fold.members) members + installer, \(aggregateRaw) raw bytes > \(Self.jsAggregateRaw) pinned"
			)
		}
		let aggregateGzipVerdict: String
		if fold.gzMissing > 0 {
			aggregateGzipVerdict = "n/a"
		} else if aggregateGzip <= Self.jsAggregateGzip {
			aggregateGzipVerdict = "ok"
		} else {
			aggregateGzipVerdict = "OVER"
			breaches.append(
				"js aggregate: \(fold.members) members + installer, \(aggregateGzip) gzip bytes > \(Self.jsAggregateGzip) pinned"
			)
		}
		let aggregateBrotliVerdict: String
		if fold.brMissing > 0 {
			aggregateBrotliVerdict = "n/a"
		} else if aggregateBrotli <= Self.jsAggregateBrotli {
			aggregateBrotliVerdict = "ok"
		} else {
			aggregateBrotliVerdict = "OVER"
			breaches.append(
				"js aggregate: \(aggregateBrotli) brotli bytes > \(Self.jsAggregateBrotli) pinned"
			)
		}
		rows.append((
			"js total",
			"\(aggregateRawVerdict)/\(aggregateGzipVerdict)/\(aggregateBrotliVerdict)",
			aggregateRaw,
			fold.gzMissing == 0 ? String(aggregateGzip) : "n/a",
			fold.brMissing == 0 ? String(aggregateBrotli) : "n/a",
			"whole-js",
			"\(fold.members) members + installer \(installer.raw) · raw≤\(Self.jsAggregateRaw) gz≤\(Self.jsAggregateGzip) br≤\(Self.jsAggregateBrotli)"
		))

		// consumer manifests: one row per entry the embed plugin declared, with the manifest's
		// own pins. a breach here is defense in depth — the build that produced the receipt
		// would already have failed — but the row is what makes a consumer's bytes visible
		// next to the framework's own. an unreadable/malformed receipt is a breach (M2),
		// not a silently dropped row.
		var consumerRows: [(String, String, Int, String, String, String, String)] = []
		var passkeysReceipt: (raw: Int, gz: Int)?
		let receiptFiles = Self.embedReceipts(roots: roots)
		if receiptFiles.isEmpty {
			breaches.append("no EmbedReceipt.json under \(roots.outputs.path) — expected at least the WebUIAuth passkeys receipt (build first, or pass --build-root <the scratch the build used>)")
		}
		for receiptFile in receiptFiles {
			guard
				let data = FileManager.default.contents(atPath: receiptFile.path),
				let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
				let embedded = root["embedded"] as? [[String: Any]]
			else {
				breaches.append("\(receiptFile.path): unreadable or malformed EmbedReceipt.json")
				continue
			}
			let manifestPath = root["manifest"] as? String ?? ""
			let label = manifestPath.isEmpty
				? "webui-assets.json"
				: URL(fileURLWithPath: manifestPath).lastPathComponent
			for entry in embedded {
				guard let type = entry["type"] as? String, let raw = entry["raw"] as? Int else {
					breaches.append("\(receiptFile.path): an embedded entry carries no type/raw")
					continue
				}
				let gz = entry["gz"] as? Int ?? 0
				if type == Self.passkeysType { passkeysReceipt = (raw: raw, gz: gz) }
				var verdict = "ok"
				let rawCeiling = entry["ceilingBytes"] as? Int
				let gzipCeiling = entry["ceilingGzipBytes"] as? Int
				// D-B5-7: a receipt entry with no ceiling is fail-closed — every
				// embedded (receipt-emitting) asset must carry its raw pin; an
				// entry with a measured compressed twin must carry its gzip pin too.
				if let ceiling = rawCeiling {
					if raw > ceiling {
						verdict = "OVER"
						breaches.append("\(label)/\(type): \(raw) raw bytes > \(ceiling) pinned")
					}
				} else {
					verdict = "OVER"
					breaches.append("\(label)/\(type): embed receipt carries no ceilingBytes — every embedded asset must pin a raw ceiling (D-B5-7)")
				}
				if let ceiling = gzipCeiling {
					if gz > ceiling {
						verdict = "OVER"
						breaches.append("\(label)/\(type): \(gz) gzip bytes > \(ceiling) pinned")
					}
				} else if gz > 0 {
					verdict = "OVER"
					breaches.append("\(label)/\(type): embed receipt carries no ceilingGzipBytes — a compressed asset must pin a gzip ceiling (D-B5-7)")
				}
				let pinned = [
					rawCeiling.map { "raw≤\($0)" },
					gzipCeiling.map { "gz≤\($0)" },
				].compactMap { $0 }.joined(separator: " ")
				consumerRows.append((
					"\(label)/\(type)",
					verdict,
					raw,
					gz > 0 ? String(gz) : "n/a",
					"—",
					"manifest",
					pinned.isEmpty ? "unpinned" : pinned
				))
			}
		}
		// the passkeys receipt must exist and agree with the measured source (M4).
		if let receipt = passkeysReceipt {
			if let passkeys {
				if receipt.raw != passkeys.raw {
					breaches.append("\(Self.passkeysType): EmbedReceipt raw \(receipt.raw) != source \(passkeys.raw) — passkeys ships as its source bytes (M4); the embed minify contract moved and KernelFreeze/the fold must re-pin")
				}
				if receipt.gz > 0, let gz = passkeys.gz, receipt.gz != gz {
					breaches.append("\(Self.passkeysType): EmbedReceipt gz \(receipt.gz) != source gz \(gz) — passkeys ships as its source bytes (M4)")
				}
			}
		} else if !receiptFiles.isEmpty {
			breaches.append("\(Self.passkeysType): no embed receipt carries it (expected the WebUIAuth EmbedReceipt.json from Sources/WebUIAuth/Assets/webui-assets.json)")
		}

		// islands and bundles (WA-HR3 M2/M3): the expected set is one artifact per
		// Island/Bundle target in the package manifest (9 at HEAD: 8 islands + the smoke
		// bundle). a missing manifest entry, a missing artifact, a missing manifest
		// record or an unbudgeted artifact is a breach, and a manifest artifact must
		// resolve to the budgeted out dir (the resolved path, not the basename).
		let islandDir = roots.islandDir
		let shared = Self.builtInSharedModules.union(Self.declaredSharedModules(in: packageDir))
		// the built-in allowance table plus any consumer `webui-islands.json`
		// `allowances` rows (a built-in pin wins — the file cannot weaken a repo pin).
		let allowances = Self.islandModuleAllowances.merging(
			Self.declaredAllowances(in: packageDir),
			uniquingKeysWith: { builtIn, _ in builtIn }
		)
		let artifacts = Self.islandsManifest(at: roots.islandsManifest)
		if let error = artifacts.error {
			breaches.append(error)
		}
		let islandProducts = context.package.targets.filter { $0.name.hasSuffix("Island") }.map(\.name).sorted()
		let bundleProducts = context.package.targets.filter { $0.name.hasSuffix("Bundle") }.map(\.name).sorted()
		if (!islandProducts.isEmpty || !bundleProducts.isEmpty)
			&& artifacts.islands.isEmpty && artifacts.bundles.isEmpty && artifacts.error == nil {
			breaches.append("IslandsManifest.json: no manifest at \(roots.islandsManifest.path) — run `swift package --disable-sandbox plugin wasm-island --all`")
		}
		// a standalone island entry is shadowed (dropped from islands[]) when a bundle
		// member owns its capability name — the bundle's member row answers that name.
		// its artifact stays on disk and is budgeted per island, so the manifest may omit
		// the islands[] entry; anything else without an islands[] entry is a breach.
		let bundleMembers = Set(artifacts.bundles.flatMap(\.members))
		for product in islandProducts {
			guard !artifacts.islands.contains(where: { $0.product == product }) else { continue }
			let name = Self.capabilityName(for: product)
			if bundleMembers.contains(name) { continue }
			breaches.append("island \(product): no islands[] entry in IslandsManifest.json (and no bundle member shadows '\(name)')")
		}
		for product in bundleProducts where !artifacts.bundles.contains(where: { $0.product == product }) {
			breaches.append("bundle \(product): no bundles[] entry in IslandsManifest.json")
		}
		for entry in artifacts.islands where !islandProducts.contains(entry.product) {
			breaches.append("island \(entry.product): named by IslandsManifest.json but no Island target in the package")
		}
		for entry in artifacts.bundles where !bundleProducts.contains(entry.product) {
			breaches.append("bundle \(entry.product): named by IslandsManifest.json but no Bundle target in the package")
		}
		// the manifest record held to disk: the artifact's resolved path must be exactly
		// `<islandDir>/<product>.wasm` and its recorded byte count must match the file.
		for entry in artifacts.islands + artifacts.bundles {
			let expectedName = "\(entry.product).wasm"
			let expectedURL = islandDir.appendingPathComponent(expectedName).standardizedFileURL
			let resolved: URL
			if entry.artifact.hasPrefix("/") {
				resolved = URL(fileURLWithPath: entry.artifact).standardizedFileURL
			} else {
				resolved = packageDir.appendingPathComponent(entry.artifact).standardizedFileURL
			}
			guard resolved.path == expectedURL.path else {
				breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): artifact '\(entry.artifact)' resolves to \(resolved.path), not the budgeted \(expectedURL.path)")
				continue
			}
			guard let size = posixFileSize(expectedURL.path) else {
				breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): artifact \(expectedName) is not on disk at \(expectedURL.path)")
				continue
			}
			if size != entry.bytes {
				breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): record says \(entry.bytes) bytes, \(expectedName) is \(size) — stale manifest record")
			}
		}
		let entriesOnDisk = directoryEntryNames(islandDir.path)
		var onDiskByName: [String: URL] = [:]
		for name in entriesOnDisk where name.hasSuffix(".wasm") {
			onDiskByName[name] = islandDir.appendingPathComponent(name)
		}
		let bundleByProduct = Dictionary(uniqueKeysWithValues: artifacts.bundles.map { ($0.product, $0) })
		var expectedNames: Set<String> = []
		for product in islandProducts { expectedNames.insert("\(product).wasm") }
		for product in bundleProducts { expectedNames.insert("\(product).wasm") }
		var islandRows: [(String, Int, String, String)] = []
		var bundleRows: [(String, Int, String, String)] = []
		for name in expectedNames.sorted() {
			let product = String(name.dropLast(".wasm".count))
			let isBundle = product.hasSuffix("Bundle")
			guard let url = onDiskByName[name],
				  let size = posixFileSize(url.path) else {
				breaches.append("\(isBundle ? "bundle" : "island") \(product): expected artifact \(name) missing from \(islandDir.path) — run `swift package --disable-sandbox plugin wasm-island --all`")
				if isBundle {
					bundleRows.append((name, 0, "MISSING", "expected Bundle target artifact \(name)"))
				} else {
					islandRows.append((name, 0, "MISSING", "expected Island target artifact \(name)"))
				}
				continue
			}
			let budget = Self.islandBudget(
				product: product,
				artifact: name,
				package: context.package,
				shared: shared,
				allowances: allowances
			)
			// the single-bundle ceiling: every Bundle artifact is held to it beside its
			// per-artifact pin — the tighter of the two applies (mirrors
			// IslandBudgetModel.bundleCeiling). an island never takes the cap.
			let singleBundleCap: Int? = isBundle ? Self.singleBundleCeiling : nil
			let verdict: String
			if let ceiling = budget.ceiling {
				let applies = min(ceiling, singleBundleCap ?? ceiling)
				if size <= applies {
					verdict = "ok"
				} else {
					verdict = "OVER"
					if size > ceiling {
						breaches.append("\(name): \(size) > \(ceiling) pinned (\(budget.pinned))")
					}
					if let singleBundleCap, size > singleBundleCap {
						breaches.append("\(name): \(size) > \(singleBundleCap) single-bundle ceiling (wave-c ratified; ISLANDS §12.7)")
					}
				}
			} else {
				verdict = "UNPINNED"
				breaches.append(
					"\(name): closure module(s) \(budget.unknownModules.joined(separator: ", ")) have no allowance entry and no islandCeilings override"
				)
			}
			if isBundle {
				let entry = bundleByProduct[product]
				let members = entry?.members ?? []
				let memberText = members.isEmpty ? "" : " · members: \(members.joined(separator: ", "))"
				let bundleName = entry?.name ?? product
				bundleRows.append((name, size, verdict, budget.pinned + " · bundle \(bundleName)" + memberText + " · single-bundle ≤ \(Self.singleBundleCeiling)"))
			} else {
				islandRows.append((name, size, verdict, budget.pinned))
			}
		}
		// artifacts in the out dir the package does not declare: a retired build product
		// is reported (stale), anything else is an unbudgeted artifact — a breach.
		for name in onDiskByName.keys.sorted() where !expectedNames.contains(name) {
			let size = onDiskByName[name].flatMap { posixFileSize($0.path) } ?? 0
			if Self.retiredArtifacts.contains(name) {
				islandRows.append((name, size, "stale", "retired monolith artifact"))
			} else {
				breaches.append("\(name): artifact in \(islandDir.path) has no Island/Bundle target in the package — unbudgeted artifact (delete it or add its product)")
				islandRows.append((name, size, "UNBUDGETED", "no product target"))
			}
		}

		// the vended framework island manifest (`designer/assets/islands/`): the
		// checked-in chart artifact every host build embeds with no wasm sdk — the same
		// bytes `plugin wasm-island` vendors from a fresh `WebUIChartIsland` build. the
		// record is held to the files on disk (size + sha-256 for the gzip twin and the
		// gunzipped raw artifact), to schema 2, and to the island ceiling.
		let vended = Self.vendedIslandBreaches(packageDir: packageDir)
		breaches.append(contentsOf: vended.breaches)
		if let row = vended.row {
			islandRows.append(row)
		}

		// page shards (D19): the pruned sheets, each held to its own ceiling.
		// a page that grew a component shows up as its own row and its own
		// breach — never as a bump in a family average. the expected set is the scope
		// list `designer/assets/page-scopes.txt` declares (WA-HR3 M2): a manifest that
		// lost a shard, or carries one the scope file does not declare, is a breach.
		var shardRows: [(String, String, Int, String, String, Int, String)] = []
		let engineRaw = manifest?.surfaces["kernel"]?["raw"] ?? 0
		let engineExtRaw = manifest?.surfaces["anchorFallback"]?["raw"] ?? 0
		let expectedScopes = Self.pageScopeNames(in: assets)
		if expectedScopes.isEmpty {
			breaches.append("designer/assets/page-scopes.txt: missing or declares no scopes — the page-shard set cannot be asserted")
		}
		if let manifest {
			let recordedScopes = manifest.shards.map(\.name)
			for name in expectedScopes where !recordedScopes.contains(name) {
				breaches.append("page shard \(name): declared by page-scopes.txt but missing from AssetsManifest.json shards[]")
			}
			for name in recordedScopes where !expectedScopes.contains(name) {
				breaches.append("page shard \(name): in AssetsManifest.json shards[] but not declared by page-scopes.txt")
			}
		}
		for shard in manifest?.shards ?? [] {
			let ceiling = Self.shardCeiling(for: shard.name)
			var verdicts: [String] = []
			if shard.gz == 0 || shard.br == 0 {
				let missing = [shard.gz == 0 ? "gz" : nil, shard.br == 0 ? "br" : nil].compactMap { $0 }
				if strict {
					breaches.append("page shard \(shard.name): no \(missing.joined(separator: "/")) measurement (M5)")
				}
			}
			if shard.raw > ceiling.raw {
				verdicts.append("raw")
				breaches.append("shard \(shard.name): \(shard.raw) raw bytes > \(ceiling.raw) pinned")
			}
			if shard.gz > 0, shard.gz > ceiling.gz {
				verdicts.append("gzip")
				breaches.append("shard \(shard.name): \(shard.gz) gzip bytes > \(ceiling.gz) pinned")
			}
			if shard.br > 0, shard.br > ceiling.br {
				verdicts.append("br")
				breaches.append("shard \(shard.name): \(shard.br) brotli bytes > \(ceiling.br) pinned")
			}
			let verdict = verdicts.isEmpty ? "ok" : "OVER(\(verdicts.joined(separator: ",")))"
			shardRows.append((
				shard.name,
				verdict,
				shard.raw,
				shard.gz > 0 ? String(shard.gz) : "n/a",
				shard.br > 0 ? String(shard.br) : "n/a",
				// what a page's FIRST load costs: its own sheet plus the boot
				// engine and the extension asset. the three are already pinned
				// separately, so this column is the per-page total the plan asks
				// for, not a second ceiling on the same bytes.
				shard.raw + engineRaw + engineExtRaw,
				"raw≤\(ceiling.raw) gz≤\(ceiling.gz) br≤\(ceiling.br) (\(shard.classes) classes)"
			))
		}

		// the consumer shard row (D-C6): the render-time `.styleSharding(.automatic)`
		// sheet. raw only — a declared sheet serves identity (gzip/brotli nil), so
		// both compressed columns read `n/a` and no compressed ceiling is pinned.
		// the row is appended whatever the manifest state: its measured value is a
		// pinned constant re-derived by StyleShardingTests, not a manifest row.
		let consumerBreaches = Self.consumerShardBreaches(
			raw: Self.consumerShardMeasured,
			ceiling: Self.consumerShardCeiling
		)
		breaches.append(contentsOf: consumerBreaches)
		let consumerVerdict: String
		if Self.consumerShardMeasured > Self.consumerShardCeiling {
			consumerVerdict = "OVER(raw)"
		} else if consumerBreaches.isEmpty {
			consumerVerdict = "ok"
		} else {
			consumerVerdict = "PIN"
		}
		shardRows.append((
			Self.consumerShardName,
			consumerVerdict,
			Self.consumerShardMeasured,
			"n/a",
			"n/a",
			Self.consumerShardMeasured + engineRaw + engineExtRaw,
			"raw≤\(Self.consumerShardCeiling) gz n/a br n/a (render-time .automatic, blocks-dashboard)"
		))

		// staleness (WA-HR3 M2): AssetsManifest.json records the package-relative inputs
		// it was built from. in strict/release mode a missing input, a source newer than
		// the manifest, or a feature shard the manifest does not record is a breach — a
		// deleted or edited source must not grade against an old record.
		if strict, let manifest {
			if manifest.inputs.isEmpty {
				breaches.append("\(manifest.path): carries no inputs[] — the manifest predates the staleness record (rebuild)")
			}
			let expectedInputs = Self.ceilings.map { "designer/assets/\($0.label)" }
				+ [
					"designer/assets/design-system.css",
					"designer/assets/client-features.txt",
					"designer/assets/page-scopes.txt",
				]
			for path in expectedInputs where !manifest.inputs.contains(path) {
				breaches.append("\(manifest.path): inputs[] omits \(path) — the staleness record does not cover every build input")
			}
			let manifestDate = manifest.modified ?? .distantPast
			for path in manifest.inputs {
				let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : packageDir.appendingPathComponent(path)
				guard let modified = posixModificationDate(url.path) else {
					breaches.append("manifest input \(path): missing on disk — the served manifest is stale (rebuild)")
					continue
				}
				if modified > manifestDate {
					breaches.append("manifest input \(path): newer than AssetsManifest.json — stale manifest (rebuild)")
				}
			}
			let featureDir = assets.appendingPathComponent("engine/features")
			let onDiskFeatures = directoryEntryNames(featureDir.path)
				.filter { $0.hasSuffix(".js") }
				.map { String($0.dropLast(3)) }
				.sorted()
			let recordedFeatures = manifest.clientModules.keys.sorted()
			if onDiskFeatures != recordedFeatures {
				breaches.append("designer/assets/engine/features: shards on disk \(onDiskFeatures) != AssetsManifest.json clientModules \(recordedFeatures) — stale manifest (rebuild)")
			}
		}

		// report. plain concatenation — never `String(format:)` with `%s`, because a
		// Swift String is not a C string and passing one is undefined behaviour (it
		// segfaulted this plugin on its first run).
		func pad(_ text: String, _ width: Int) -> String {
			text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
		}
		func padLeft(_ text: String, _ width: Int) -> String {
			text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
		}

		print("── webui shipped-surface budget ─────────────────────────────────")
		print("  build root: \(roots.scratch.path) · islands: \(roots.islandDir.path)\(strict ? " · strict" : "")")
		for note in nonStrictNotes {
			print("  note: " + note)
		}
		print("  " + pad("surface", 10) + padLeft("raw", 10) + padLeft("gzip", 10)
			  + padLeft("brotli", 10) + "  " + pad("verdict", 14) + pad("source", 18) + "pinned")
		for (surface, verdict, raw, gz, br, source, pinned) in rows {
			print("  " + pad(surface, 10) + padLeft(String(raw), 10) + padLeft(gz, 10)
				  + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
		}
		if !clientRows.isEmpty {
			print("── client modules (feature-sharded scripts, per-module ceilings) ─")
			for (surface, verdict, raw, gz, br, source, pinned) in clientRows {
				print("  " + pad(surface, 10) + padLeft(String(raw), 10) + padLeft(gz, 10)
					  + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
			}
		}
		for (surface, verdict, raw, gz, br, source, pinned) in consumerRows {
			print("  " + pad(surface, 28) + padLeft(String(raw), 10) + padLeft(gz, 10)
				  + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
		}
		if islandRows.isEmpty {
			print("  islands: none expected (no Island target in the package manifest)")
		} else {
			for (name, size, verdict, pinned) in islandRows {
				print("  " + pad(name, 10) + padLeft(String(size), 10) + padLeft("—", 10)
					  + padLeft("—", 10) + "  " + pad(verdict, 14) + pad("", 18)
					  + "per-file " + pinned)
			}
		}
		if bundleRows.isEmpty {
			print("  bundles: none expected (no Bundle target in the package manifest)")
		} else {
			print("── bundles (one artifact, several capability members; deduped allowances) ─")
			for (name, size, verdict, pinned) in bundleRows {
				print("  " + pad(name, 10) + padLeft(String(size), 10) + padLeft("—", 10)
					  + padLeft("—", 10) + "  " + pad(verdict, 14) + pad("", 18)
					  + "per-bundle " + pinned)
			}
		}
		// the single-bundle ceiling row (wave-c ratified): printed on every run beside
		// the island/bundle rows so the app-bundle budget is always visible. the
		// slot-09 SpecAppBundle reproof is a pinned constant with provenance (the
		// reproof lives in the run dir, not this package); the row self-checks the
		// pin against the ceiling and the ceiling against the plan's round bound.
		var singleBundleVerdict = "ok"
		if Self.singleBundleReproofMeasured > Self.singleBundleCeiling {
			singleBundleVerdict = "OVER"
			breaches.append("\(Self.singleBundleReproofArtifact): pinned reproof \(Self.singleBundleReproofMeasured) > \(Self.singleBundleCeiling) single-bundle ceiling")
		} else if Self.singleBundleCeiling > Self.singleBundleRoundBound {
			singleBundleVerdict = "PIN"
			breaches.append("single-bundle ceiling \(Self.singleBundleCeiling) > \(Self.singleBundleRoundBound) round bound (wave-c journal §DX-2 ~1.35 MB)")
		}
		print("── single-bundle ceiling (wave-c ratified; one artifact per app bundle) ─")
		let singleBundlePinned = "app-bundle ≤ \(Self.singleBundleCeiling) (round bound \(Self.singleBundleRoundBound))"
			+ " · \(Self.singleBundleReproofFetches) fetch"
			+ " · \(Self.singleBundleReproofMembers) members"
		let singleBundleDeltas = " · \(Self.singleBundleReproofDeltaPercent)% vs \(Self.singleBundleReproofBefore)"
			+ " · \(Self.singleBundleReproofBaselineDeltaPercent)% vs \(Self.singleBundleBaseline)"
			+ " · pinned constant (run-dir reproof C5-C-fix d63cb23; not re-buildable in-repo)"
		let singleBundleRow = "  " + pad(Self.singleBundleReproofArtifact, 10)
			+ padLeft(String(Self.singleBundleReproofMeasured), 10)
			+ padLeft(String(Self.singleBundleReproofGzip), 10)
			+ padLeft("—", 10)
			+ "  " + pad(singleBundleVerdict, 14) + pad("slot-09 reproof", 18)
			+ singleBundlePinned + singleBundleDeltas
		print(singleBundleRow)
		if !shardRows.isEmpty {
			print("── page shards (css pruned to each page's declared classes) ────")
			print("  " + pad("page", 24) + padLeft("raw", 10) + padLeft("gzip", 10)
				  + padLeft("brotli", 10) + padLeft("page+js", 10) + "  " + pad("verdict", 8) + "pinned")
			for (name, verdict, raw, gz, br, total, pinned) in shardRows {
				print("  " + pad(name, 24) + padLeft(String(raw), 10) + padLeft(gz, 10)
					  + padLeft(br, 10) + padLeft(String(total), 10) + "  " + pad(verdict, 8) + pinned)
			}
			print("  page+js = the page's own sheet + the shared engine + the extension asset,")
			print("  i.e. what a first load of that page transfers before compression.")
			print("  consumer-shard = the render-time .styleSharding(.automatic) page shard")
			print("  (blocks-dashboard); served identity, so gzip/brotli read n/a.")
		}
		print("─────────────────────────────────────────────────────────────────")
		if manifest == nil {
			print("source `working*` = measured from the working file because no")
			print("  AssetsManifest.json was found; those numbers are LARGER than what ships.")
			print("  run `swift build` to produce it and re-run this gate.")
		}
		if clientRows.contains(where: { $0.5 == "wrapped*" }) {
			print("source `wrapped*` = the wrapped feature module fragment measured from")
			print("  the working file because no AssetsManifest.json was found.")
		}
		if islandRows.contains(where: { $0.2 == "stale" }) {
			let names = islandRows.filter { $0.2 == "stale" }.map(\.0).joined(separator: ", ")
			print("stale: \(names) — retired monolith artifact. not shipped (.build/out is")
			print("       gitignored); delete .build/out/Products/Release-webassembly-wasm32/ to clear.")
		}

		guard breaches.isEmpty else {
			throw BudgetError("budget breached:\n" + breaches.map { "  • \($0)" }.joined(separator: "\n"))
		}
		print("budget: PASS — every shipped surface is within its pinned ceiling.")
	}
}

// MARK: - the vended framework island manifest

extension WebUIBudgetPlugin {

	/// the vended-island check: `designer/assets/islands/manifest.json` held to the
	/// bytes on disk (gzip size + sha-256, gunzipped raw size + sha-256), to the v2
	/// schema, and to `islandCeilings[product + ".wasm"]`. a missing manifest is a
	/// breach — the host build embeds it, so a build without it ships no vended island.
	static func vendedIslandBreaches(
		packageDir: URL
	) -> (breaches: [String], row: (String, Int, String, String)?) {
		let dir = packageDir.appendingPathComponent("designer/assets/islands")
		let manifestURL = dir.appendingPathComponent("manifest.json")
		guard posixFileExists(manifestURL.path) else {
			return (["designer/assets/islands/manifest.json: missing at \(manifestURL.path) — the framework-vended island record is required"], nil)
		}
		guard let data = FileManager.default.contents(atPath: manifestURL.path),
			  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let schema = root["schema"] as? Int, schema == 1,
			  let rawIslands = root["islands"] as? [[String: Any]]
		else {
			return (["\(manifestURL.path): unreadable or not a schema-1 vended manifest"], nil)
		}
		var breaches: [String] = []
		var row: (String, Int, String, String)? = nil
		for entry in rawIslands {
			guard let name = entry["name"] as? String, !name.isEmpty,
				  let product = entry["product"] as? String, !product.isEmpty,
				  let schemaVersion = entry["schemaVersion"] as? Int,
				  let rawBytes = entry["rawBytes"] as? Int,
				  let rawSha = entry["rawSha256"] as? String,
				  let gzipBytes = entry["gzipBytes"] as? Int,
				  let gzipSha = entry["gzipSha256"] as? String
			else {
				breaches.append("vended island: a manifest entry names no name/product/schemaVersion/rawBytes/rawSha256/gzipBytes/gzipSha256")
				continue
			}
			if schemaVersion != 2 {
				breaches.append("vended island \(name): schemaVersion \(schemaVersion) != 2 — the vended chart artifact is the v2 contract")
			}
			let gzURL = dir.appendingPathComponent("webui-\(name).wasm.gz")
			guard let gzData = FileManager.default.contents(atPath: gzURL.path) else {
				breaches.append("vended island \(name): no gzip artifact at \(gzURL.path)")
				continue
			}
			if gzData.count != gzipBytes {
				breaches.append("vended island \(name): gzip size is \(gzData.count) bytes, the manifest declares \(gzipBytes) bytes")
			}
			guard let gzDigest = sha256Hex(Array(gzData)) else {
				breaches.append("vended island \(name): could not hash \(gzURL.path) (no shasum/sha256sum on the host)")
				continue
			}
			if gzDigest != gzipSha {
				breaches.append("vended island \(name): gzip sha-256 is \(gzDigest), the manifest declares \(gzipSha)")
			}
			guard let rawData = gunzipBytes(gzData) else {
				breaches.append("vended island \(name): \(gzURL.path) does not gunzip (gzip -d -c failed)")
				continue
			}
			let raw = Array(rawData)
			if raw.count != rawBytes {
				breaches.append("vended island \(name): raw size is \(raw.count) bytes, the manifest declares \(rawBytes) bytes")
			}
			if let rawDigest = sha256Hex(raw), rawDigest != rawSha {
				breaches.append("vended island \(name): raw sha-256 is \(rawDigest), the manifest declares \(rawSha)")
			}
			let ceilingKey = "\(product).wasm"
			let ceiling = islandCeilings[ceilingKey]
			var verdict = "ok"
			if let ceiling {
				if raw.count > ceiling {
					verdict = "OVER"
					breaches.append("vended island \(name): \(raw.count) raw bytes > \(ceiling) pinned (\(ceilingKey) override)")
				}
			} else {
				verdict = "UNPINNED"
				breaches.append("vended island \(name): no islandCeilings entry for \(ceilingKey)")
			}
			row = (
				"webui-\(name).wasm.gz",
				raw.count,
				verdict,
				"vended framework island ≤ \(ceiling.map(String.init) ?? "unpinned") (gunzipped \(gzURL.lastPathComponent))"
			)
		}
		return (breaches, row)
	}

	/// the lowercase hex sha-256 of `bytes`, through the host's `shasum -a 256` (or
	/// `sha256sum` on linux), or nil when neither tool is installed. the budget plugin
	/// is a separate executable with no package dependencies, so it cannot import the
	/// build library's hasher.
	static func sha256Hex(_ bytes: [UInt8]) -> String? {
		let tmp = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-budget-sha-\(UUID().uuidString)")
		guard (try? Data(bytes).write(to: tmp, options: .atomic)) != nil else { return nil }
		defer { try? FileManager.default.removeItem(at: tmp) }
		for tool in [["shasum", "-a", "256"], ["sha256sum"]] {
			let process = Process()
			process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
			process.arguments = tool + [tmp.path]
			let pipe = Pipe()
			process.standardOutput = pipe
			process.standardError = Pipe()
			do {
				try process.run()
			} catch {
				continue
			}
			let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
			process.waitUntilExit()
			guard process.terminationStatus == 0 else { continue }
			let digest = output.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
			if digest.count == 64, digest.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) {
				return digest
			}
		}
		return nil
	}

	/// the inflated bytes of a gzip payload, through the host `gzip -d -c`, or nil when
	/// the payload is not a gzip stream or `gzip` is unavailable.
	static func gunzipBytes(_ data: Data) -> Data? {
		let tmp = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-budget-gunzip-\(UUID().uuidString)")
		guard (try? data.write(to: tmp, options: .atomic)) != nil else { return nil }
		defer { try? FileManager.default.removeItem(at: tmp) }
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		process.arguments = ["gzip", "-d", "-c", tmp.path]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = Pipe()
		do {
			try process.run()
		} catch {
			return nil
		}
		let out = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0, !out.isEmpty else { return nil }
		return out
	}
}
