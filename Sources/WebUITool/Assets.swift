import Foundation
import WebUIBuild
import WebUIWire

enum WebUIAssetTool {

	/// the `assets` subcommand's entry point: the arguments after the subcommand
	/// word, parsed exactly as the standalone `WebUIAssetTool` binary parsed its
	/// own argv.
	static func run(_ args: [String]) throws {

		var cssInput: String?
		var jsInput: String?
		var engineInput: String?
		var anchorFallbackInput: String?
		var engineFeaturesDir: String?
		var featuresInput: String?
		var shellInput: String?
		var surfaceInput: String?
		var linkInput: String?
		var workerInput: String?
		var devHUDInput: String?
		var outputPath: String?
		var tokensOutputPath: String?
		var sheetClassOutputPath: String?
		var pageScopeOutputPath: String?
		var featuresOutputPath: String?
		var clientAttributesOutputPath: String?
		var featureNamesOutputPath: String?
		var clientAssetsOutputPath: String?
		var manifestOutputPath: String?
		var writeKernelManifestPath: String?
		var usedTokensPath: String?
		var cssScopesPath: String?
		var guardCSSPaths: [String] = []
		var embedManifestPath: String?
		var islandsManifestPath: String?
		var islandsOutputPath: String?
		var frameworkIslandsDir: String?
		var frameworkIslandsOutputPath: String?

		var iterator = args.makeIterator()
		while let flag = iterator.next() {
			switch flag {
			case "--css-input":
				cssInput = iterator.next()
			case "--js-input":
				jsInput = iterator.next()
			case "--engine-input":
				engineInput = iterator.next()
			case "--anchor-fallback-input":
				anchorFallbackInput = iterator.next()
			case "--engine-features-dir":
				engineFeaturesDir = iterator.next()
			case "--features-input":
				featuresInput = iterator.next()
			case "--shell-input":
				shellInput = iterator.next()
			case "--surface-input":
				surfaceInput = iterator.next()
			case "--link-input":
				linkInput = iterator.next()
			case "--worker-input":
				workerInput = iterator.next()
			case "--devhud-input":
				devHUDInput = iterator.next()
			case "--output":
				outputPath = iterator.next()
			case "--tokens-output":
				tokensOutputPath = iterator.next()
			case "--sheet-class-output":
				sheetClassOutputPath = iterator.next()
			case "--page-scope-output":
				pageScopeOutputPath = iterator.next()
			case "--features-output":
				featuresOutputPath = iterator.next()
			case "--client-attributes-output":
				clientAttributesOutputPath = iterator.next()
			case "--feature-names-output":
				featureNamesOutputPath = iterator.next()
			case "--client-assets-output":
				clientAssetsOutputPath = iterator.next()
			case "--manifest-output":
				manifestOutputPath = iterator.next()
			case "--write-kernel-manifest":
				writeKernelManifestPath = iterator.next()
			case "--used-tokens":
				usedTokensPath = iterator.next()
			case "--css-scopes":
				cssScopesPath = iterator.next()
			case "--guard-css":
				if let path = iterator.next() { guardCSSPaths.append(path) }
			case "--embed-manifest":
				embedManifestPath = iterator.next()
			case "--islands-manifest":
				islandsManifestPath = iterator.next()
			case "--islands-output":
				islandsOutputPath = iterator.next()
			case "--framework-islands-dir":
				frameworkIslandsDir = iterator.next()
			case "--framework-islands-output":
				frameworkIslandsOutputPath = iterator.next()
			default:
				break
			}
		}

		guard outputPath != nil || writeKernelManifestPath != nil || tokensOutputPath != nil || sheetClassOutputPath != nil || pageScopeOutputPath != nil || featuresOutputPath != nil || clientAttributesOutputPath != nil || featureNamesOutputPath != nil || clientAssetsOutputPath != nil || islandsOutputPath != nil || frameworkIslandsOutputPath != nil else {
			print("usage: WebUIAssetTool --css-input <path> --js-input <path> --engine-input <path> --anchor-fallback-input <path> | --engine-features-dir <dir> --shell-input <path> --output <path> [--tokens-output <path>] [--sheet-class-output <path>] [--page-scope-output <path>] [--features-input <path> --features-output <path> --client-attributes-output <path> --feature-names-output <path> --client-assets-output <path>] [--manifest-output <path>] [--write-kernel-manifest <path>] [--used-tokens <path>] [--css-scopes <path>] [--guard-css <path>]… | --embed-manifest <json> --output <path> [--manifest-output <path>] | --islands-manifest <json> --islands-output <path> | --framework-islands-dir <dir> --framework-islands-output <path>")
			exit(1)
		}

		// the framework-island mode: the checked-in `designer/assets/islands/` table every
		// host embeds with no wasm sdk and no cross-build. the builder reads the manifest,
		// holds the vended bytes to its record (a size or digest that disagrees fails here,
		// naming the island and the field), and emits `FrameworkIslands+Generated.swift`.
		if let frameworkIslandsDir {
			guard let frameworkIslandsOutputPath else {
				print("usage: --framework-islands-dir requires --framework-islands-output <path>")
				exit(1)
			}
			do {
				let vended = try FrameworkIslandsBuilder.embed(
					directory: URL(fileURLWithPath: frameworkIslandsDir),
					to: URL(fileURLWithPath: frameworkIslandsOutputPath)
				)
				print("framework islands: embedded \(vended.count) island(s) into \(frameworkIslandsOutputPath)")
				for island in vended {
					print("  \(island.name): \(island.bytes.count) bytes, \(island.gzip.count) gz, \(island.brotli?.count ?? 0) br, sha8 \(island.sha8) → /__assets/webui-\(island.name).\(island.sha8).wasm")
				}
			} catch {
				print("error: \(error)")
				exit(1)
			}
			// a standalone invocation (`--framework-islands-dir` alone) stops here; the
			// build plugin passes `--output` in the same run, so the asset generation
			// below still has to run.
			let standalone = outputPath == nil && manifestOutputPath == nil && writeKernelManifestPath == nil
				&& tokensOutputPath == nil && sheetClassOutputPath == nil && pageScopeOutputPath == nil
				&& featuresOutputPath == nil && clientAttributesOutputPath == nil
				&& featureNamesOutputPath == nil && clientAssetsOutputPath == nil
			if standalone { exit(0) }
		}

		// the islands mode: consume what `plugin wasm-island` already cross-built — no
		// cross-build, no framework inputs, and nothing that runs at host-build time but a
		// file read. a missing manifest emits the *empty* table rather than failing: a
		// fresh clone has not built an island yet and must still compile its host. the
		// release gate is `WEBUI_REQUIRE_ISLANDS=1`, which the embed plugin enforces where
		// it can fail the build. a *present* manifest is held to its own record — a digest
		// or size that disagrees fails here, naming the island and the command.
		if let islandsManifestPath {
			guard let islandsOutputPath else {
				print("usage: --islands-manifest requires --islands-output <path>")
				exit(1)
			}
			let manifestURL = URL(fileURLWithPath: islandsManifestPath)
			let outputURL = URL(fileURLWithPath: islandsOutputPath)
			guard FileManager.default.fileExists(atPath: manifestURL.path) else {
				do {
					try WebUIIslandAssetsBuilder.embedNone(to: outputURL)
					print("islands: no manifest at \(islandsManifestPath) — embedded 0 islands (run `swift package --disable-sandbox plugin wasm-island --all` to embed the prebuilt ones)")
				} catch {
					print("error: \(error)")
					exit(1)
				}
				exit(0)
			}
			do {
				let manifest = try IslandsManifest.load(from: manifestURL)
				let receipts = try WebUIIslandAssetsBuilder.embed(
					manifest: manifest,
					packageRoot: packageRoot(forManifest: manifestURL),
					to: outputURL
				)
				let sdk = manifest.sdk.isEmpty ? "" : " [\(manifest.sdk)]"
				print("islands: embedded \(receipts.count) island(s) into \(islandsOutputPath)\(sdk)")
				for receipt in receipts {
					print("  \(receipt.name): \(receipt.bytes) bytes, \(receipt.gzipBytes) gz, sha8 \(receipt.sha8) → \(receipt.path)")
				}
			} catch {
				print("error: \(error)")
				exit(1)
			}
			exit(0)
		}

		// the consumer-manifest mode: one command, no framework inputs — this is what a
		// consumer's build plugin invokes over an `Assets/webui-assets.json`.
		if let embedManifestPath {
			guard let outputPath else {
				print("usage: --embed-manifest requires --output <path>")
				exit(1)
			}
			do {
				let manifest = try WebUIAssetManifest.load(from: URL(fileURLWithPath: embedManifestPath))
				let receipts = try WebUIAssetBuilder.embed(
					manifest: manifest, to: URL(fileURLWithPath: outputPath)
				)
				let total = receipts.reduce(0) { $0 + $1.bytes }
				print("embedded \(receipts.count) asset(s) into \(outputPath) (\(total) bytes)")
				for receipt in receipts {
					let gz = receipt.gzipBytes.map { ", \($0) gz" } ?? ""
					print("  \(receipt.typeName): \(receipt.bytes) bytes\(gz), sha \(receipt.stamp)")
				}
				// an optional entry whose file is absent ships nothing on purpose — say
				// so, so a cold build's quiet skip is a named condition, not a mystery.
				let receiptNames = Set(receipts.map(\.typeName))
				for entry in manifest.entries
				where entry.optional && entry.kind == .file && !receiptNames.contains(entry.name) {
					print("  \(entry.name): skipped (optional, \(entry.path ?? "?") not built yet)")
				}
				// the receipt a budget gate reads: what shipped, per type, plus the
				// manifest's own pins — the gate never has to re-parse the manifest.
				if let manifestOutputPath {
					let embedded: [[String: Any]] = zip(manifest.entries, receipts).map { pair -> [String: Any] in
						let (entry, receipt) = pair
						var row: [String: Any] = [
							"type": receipt.typeName,
							"raw": receipt.bytes,
							"gz": receipt.gzipBytes ?? 0,
						]
						if let ceiling = entry.ceilingBytes { row["ceilingBytes"] = ceiling }
						if let ceiling = entry.ceilingGzipBytes { row["ceilingGzipBytes"] = ceiling }
						return row
					}
					let payload: [String: Any] = [
						"manifest": embedManifestPath,
						"embedded": embedded,
					]
					if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
						try? data.write(to: URL(fileURLWithPath: manifestOutputPath))
					}
				}
			} catch {
				print("error: \(error)")
				exit(1)
			}
			exit(0)
		}

		var cssContent = ""
		if let cssInput {
			cssContent = try String(contentsOfFile: cssInput, encoding: .utf8)
		}

		var jsContent = ""
		if let jsInput {
			jsContent = try String(contentsOfFile: jsInput, encoding: .utf8)
		}

		var anchorFallbackContent = ""
		if let anchorFallbackInput {
			anchorFallbackContent = try String(contentsOfFile: anchorFallbackInput, encoding: .utf8)
		}

		var engineContent = ""
		if let engineInput {
			engineContent = try String(contentsOfFile: engineInput, encoding: .utf8)
		}

		var featureFragments: [(name: String, text: String)] = []
		if let engineFeaturesDir {
			do {
				featureFragments = try assembleEngineFeatures(directory: engineFeaturesDir)
			} catch {
				print("error: \(error)")
				exit(1)
			}
		}

		var shellContent = ""
		if let shellInput {
			shellContent = try String(contentsOfFile: shellInput, encoding: .utf8)
		}

		var surfaceContent = ""
		if let surfaceInput {
			surfaceContent = try String(contentsOfFile: surfaceInput, encoding: .utf8)
		}

		var linkContent = ""
		if let linkInput {
			linkContent = try String(contentsOfFile: linkInput, encoding: .utf8)
		}

		var workerContent = ""
		if let workerInput {
			workerContent = try String(contentsOfFile: workerInput, encoding: .utf8)
		}

		var devHUDContent = ""
		if let devHUDInput {
			devHUDContent = try String(contentsOfFile: devHUDInput, encoding: .utf8)
		}

		// the token vocabulary is written to its own output so the wasm-clean
		// design-system core can embed it without the server-bound WebUI target
		// (p5-t7: `DesignToken` is a client-reachable core surface).
		if let tokensOutputPath {
			guard cssInput != nil else {
				print("usage: --tokens-output requires --css-input")
				exit(1)
			}
			let tokenCount = try rootTokens(in: cssContent).count
			let tokensSource = try designTokenSource(from: cssContent)
			try tokensSource.write(toFile: tokensOutputPath, atomically: true, encoding: .utf8)
			print("generated \(tokensOutputPath) (\(tokenCount) tokens)")
		}

		// the typed class catalog: one `@inlinable static var` per class
		// selector the working sheet declares. it is generated into
		// `WebUIDesignSystem` alone — a second copy in `WebUI` would be a
		// distinct type with the same name.
		if let sheetClassOutputPath {
			guard cssInput != nil else {
				print("usage: --sheet-class-output requires --css-input")
				exit(1)
			}
			let members = sheetClassMembers(in: cssContent)
			let source = sheetClassSource(from: cssContent)
			do {
				try source.write(toFile: sheetClassOutputPath, atomically: true, encoding: .utf8)
			} catch {
				print("error: \(error)")
				exit(1)
			}
			print("generated \(sheetClassOutputPath) (\(members.count) sheet classes)")
		}

		// the typed page-scope catalog: one `@inlinable static var` per scope
		// in `designer/assets/page-scopes.txt`, generated into
		// `WebUIDesignSystem` alone. the scope file is the same build input the
		// shard pass prunes against (`--css-scopes`), so one read names both
		// the shards and the members.
		if let pageScopeOutputPath {
			guard let cssScopesPath else {
				print("usage: --page-scope-output requires --css-scopes <path>")
				exit(1)
			}
			do {
				let scopes = try CSSScopeFile.load(from: cssScopesPath)
				let source = PageScopeCodegen.source(for: scopes)
				try source.write(toFile: pageScopeOutputPath, atomically: true, encoding: .utf8)
				print("generated \(pageScopeOutputPath) (\(scopes.count) page scopes)")
			} catch {
				print("error: \(error)")
				exit(1)
			}
		}

		if featuresOutputPath != nil || clientAttributesOutputPath != nil || featureNamesOutputPath != nil || clientAssetsOutputPath != nil {
			guard let featuresInput else {
				print("usage: --features-output/--client-attributes-output/--feature-names-output/--client-assets-output require --features-input <path>")
				exit(1)
			}
			do {
				let entries = try ScopeFile.load(from: featuresInput, label: "client-features")
				if let featuresOutputPath {
					try ClientFeaturesCodegen.bitsSource(for: entries)
						.write(toFile: featuresOutputPath, atomically: true, encoding: .utf8)
					print("generated \(featuresOutputPath) (\(entries.count) client features)")
				}
				if let clientAttributesOutputPath {
					try ClientFeaturesCodegen.attributeSource(for: entries)
						.write(toFile: clientAttributesOutputPath, atomically: true, encoding: .utf8)
					print("generated \(clientAttributesOutputPath) (\(entries.count) client features)")
				}
				if let featureNamesOutputPath {
					try ClientFeaturesCodegen.namesSource(for: entries)
						.write(toFile: featureNamesOutputPath, atomically: true, encoding: .utf8)
					print("generated \(featureNamesOutputPath) (\(entries.count) client features)")
				}
				if let clientAssetsOutputPath {
					var fragments: [String: String] = [:]
					for fragment in featureFragments {
						fragments[fragment.name] = minifyJS(
							fragment.text, label: "client module \(fragment.name)"
						)
					}
					try ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries)
						.write(toFile: clientAssetsOutputPath, atomically: true, encoding: .utf8)
					print("generated \(clientAssetsOutputPath) (\(fragments.count) client fragments)")
				}
			} catch {
				print("error: \(error)")
				exit(1)
			}
		}

		if let outputPath {
			// T9: prune the `:root` token surface to the reachable set *before* anything is
			// minified, compressed or embedded — see TokenPruning. With no `--used-tokens`
			// there is no oracle to prune against and the sheet ships whole, byte-identical
			// to every build before this step existed.
			var pruning: TokenPruning.Outcome?
			if let usedTokensPath {
				guard cssInput != nil else {
					print("usage: --used-tokens requires --css-input")
					exit(1)
				}
				do {
					let outcome = try TokenPruning.performing(
						css: cssContent,
						usedTokensPath: usedTokensPath,
						guardPaths: guardCSSPaths
					)
					cssContent = outcome.css
					pruning = outcome
					print("pruned \(outcome.dropped.count) of \(outcome.dropped.count + outcome.kept.count) distinct tokens (\(outcome.emittedTokens) kept, \(outcome.declarations) :root declarations)")
				} catch {
					print("error: \(error)")
					exit(1)
				}
			}

			// the layout primitives are the framework's utility layer: above the
			// sheet's component rules, below anything unlayered. the order
			// statement is repeated here because layer order is set by first
			// mention and this block is prepended to the sheet (which declares the
			// same order — a repeat is a no-op).
			// one source for dark: the working sheet authors the `[data-theme="dark"]`
			// rules (token block + component overrides), and the `@media
			// (prefers-color-scheme: dark)` block's token rule is derived from them
			// (`WebUIWire.expandDarkThemeRules`) before the sheet is minified — the
			// derived bytes are what ships.
			let composedSheet = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
				+ CSSStylesheet(LayoutStyles.complete).markup.html
				+ "\n}\n\n" + cssContent
			let cssMinified = minifyCSS(expandDarkThemeRules(composedSheet))
			// page shards (D19): one pruned sheet per declared page scope. the
			// full sheet above stays the fallback — a page that declares no
			// classes links it unchanged. pruning happens here, at build time,
			// so the served shard is byte-known and compressible at build time.
			var shards: [CSSShard] = []
			if let cssScopesPath {
				do {
					let scopes = try CSSScopeFile.load(from: cssScopesPath)
					for scope in scopes {
						// the page shards carry the same runtime family table a
						// render-time declaration does (the wire leaf's flat set
						// plus the keyed families whose witness the scope declares),
						// so a page that links its build-time shard styles the
						// states and variants a fragment applies later.
						let used = CSSRulePruner.runtimeUsedClasses(declaring: Set(scope.classes))
						let outcome = CSSRulePruner.pruning(cssMinified, usedClasses: used)
						let shard = CSSShard(
							name: scope.name,
							classes: scope.classes,
							css: outcome.css,
							gzip: WebUIBuild.gzip(outcome.css),
							brotli: WebUIBuild.brotli(outcome.css)
						)
						shards.append(shard)
						let percent = outcome.inputBytes == 0
							? 0
							: Int((1 - Double(outcome.outputBytes) / Double(outcome.inputBytes)) * 100)
						print("shard \(scope.name): \(outcome.keptRules) rules kept, "
							+ "\(outcome.droppedRules) dropped, \(outcome.retainedForTokens) kept for tokens — "
							+ "\(outcome.inputBytes) → \(outcome.outputBytes) bytes (\(percent)% pruned), "
							+ "\(shard.gzip?.count ?? 0) gz, \(shard.brotli?.count ?? 0) br")
					}
				} catch {
					print("error: \(error)")
					exit(1)
				}
			}
			// the compression helpers live in WebUIBuild now: the tool is a CLI over the
			// same library a consumer's tool calls, so the bytes come from one implementation.
			let cssGz = WebUIBuild.gzip(cssMinified)
			let cssBr = WebUIBuild.brotli(cssMinified)

			// the first law, enforced where the payloads are fixed: prose never
			// reaches a client. the working sheet may carry designer notes —
			// `minifyCSS` strips them before embedding — and the js payloads are
			// minified too, but a comment in any *source* payload fails the build
			// here, naming file, line and text, rather than shipping (a prose-filled
			// release is exactly what nobody notices).
			var payloads: [(label: String, text: String, language: ProseGuard.Language)] = []
			if let jsInput {
				payloads.append((jsInput, jsContent, .javaScript))
			}
			payloads.append((engineInput ?? "webui-kernel.js", engineContent, .javaScript))
			payloads.append((anchorFallbackInput ?? "webui-anchor-fallback.js", anchorFallbackContent, .javaScript))
			payloads.append((shellInput ?? "webui-shell.js", shellContent, .javaScript))
			for fragment in featureFragments {
				payloads.append(("client module \(fragment.name)", fragment.text, .javaScript))
			}
			payloads.append((surfaceInput ?? "webui-abi-surface.js", surfaceContent, .javaScript))
			payloads.append((linkInput ?? "webui-abi-link.js", linkContent, .javaScript))
			payloads.append((workerInput ?? "webui-worker.js", workerContent, .javaScript))
			payloads.append((devHUDInput ?? "webui-dev-hud.js", devHUDContent, .javaScript))
			payloads.append(("design-system.css (minified)", cssMinified, .css))
			for shard in shards {
				payloads.append(("css shard \(shard.name)", shard.css, .css))
			}
			var proseFound = false
			for payload in payloads {
				let findings = ProseGuard.findings(in: payload.text, language: payload.language)
				guard !findings.isEmpty else { continue }
				proseFound = true
				print("error: \(payload.label) would ship \(findings.count) comment(s) to clients:")
				for finding in findings.prefix(12) {
					print("  \(payload.label):\(finding.line): \(finding.text)")
				}
			}
			if proseFound {
				print("  the shipped bytes are the client's — keep the note in Documentation/*.md, or in the css working file, which is minified before embedding.")
				exit(1)
			}

			// the minify hook (WA-04 §3.1): every js payload a client receives is
			// minified once, here. `WebUIAssets` stores the minified strings and
			// gzip/brotli are computed over those bytes. the minifier strips source
			// comments as defense in depth — the source guard above already refused
			// them — so the guard also runs over the minified bytes below.
			let jsServed = minifyJS(jsContent, label: jsInput ?? "js")
			let kernelServed = minifyJS(engineContent, label: engineInput ?? "webui-kernel.js")
			let anchorFallbackServed = minifyJS(
				anchorFallbackContent, label: anchorFallbackInput ?? "webui-anchor-fallback.js"
			)
			let shellServed = minifyJS(shellContent, label: shellInput ?? "webui-shell.js")
			let surfaceServed = minifyJS(surfaceContent, label: surfaceInput ?? "webui-abi-surface.js")
			let linkServed = minifyJS(linkContent, label: linkInput ?? "webui-abi-link.js")
			let workerServed = minifyJS(workerContent, label: workerInput ?? "webui-worker.js")
			let devHUDServed = minifyJS(devHUDContent, label: devHUDInput ?? "webui-dev-hud.js")
			var servedFragments: [(name: String, text: String, sourceBytes: Int)] = []
			for fragment in featureFragments {
				servedFragments.append((
					fragment.name,
					minifyJS(fragment.text, label: "client module \(fragment.name)"),
					fragment.text.utf8.count
				))
			}

			var servedPayloads: [(label: String, text: String)] = []
			if jsInput != nil {
				servedPayloads.append((jsInput ?? "js", jsServed))
			}
			servedPayloads.append((engineInput ?? "webui-kernel.js", kernelServed))
			servedPayloads.append((anchorFallbackInput ?? "webui-anchor-fallback.js", anchorFallbackServed))
			servedPayloads.append((shellInput ?? "webui-shell.js", shellServed))
			for fragment in servedFragments {
				servedPayloads.append(("client module \(fragment.name)", fragment.text))
			}
			servedPayloads.append((surfaceInput ?? "webui-abi-surface.js", surfaceServed))
			servedPayloads.append((linkInput ?? "webui-abi-link.js", linkServed))
			servedPayloads.append((workerInput ?? "webui-worker.js", workerServed))
			servedPayloads.append((devHUDInput ?? "webui-dev-hud.js", devHUDServed))
			var minifiedProseFound = false
			for payload in servedPayloads {
				let findings = ProseGuard.findings(in: payload.text, language: .javaScript)
				guard !findings.isEmpty else { continue }
				minifiedProseFound = true
				print("error: \(payload.label) (minified) would ship \(findings.count) comment(s) to clients:")
				for finding in findings.prefix(12) {
					print("  \(payload.label):\(finding.line): \(finding.text)")
				}
			}
			if minifiedProseFound {
				print("  the shipped bytes are the client's — keep the note in Documentation/*.md, or in the css working file, which is minified before embedding.")
				exit(1)
			}

			let jsGz = jsInput.flatMap { _ in WebUIBuild.gzip(jsServed) }
			let jsBr = jsInput.flatMap { _ in WebUIBuild.brotli(jsServed) }
			let kernelGz = engineInput.flatMap { _ in WebUIBuild.gzip(kernelServed) }
			let kernelBr = engineInput.flatMap { _ in WebUIBuild.brotli(kernelServed) }
			let anchorFallbackGz = anchorFallbackInput.flatMap { _ in WebUIBuild.gzip(anchorFallbackServed) }
			let anchorFallbackBr = anchorFallbackInput.flatMap { _ in WebUIBuild.brotli(anchorFallbackServed) }
			let shellGz = shellInput.flatMap { _ in WebUIBuild.gzip(shellServed) }
			let shellBr = shellInput.flatMap { _ in WebUIBuild.brotli(shellServed) }
			let surfaceGz = surfaceInput.flatMap { _ in WebUIBuild.gzip(surfaceServed) }
			let surfaceBr = surfaceInput.flatMap { _ in WebUIBuild.brotli(surfaceServed) }
			let linkGz = linkInput.flatMap { _ in WebUIBuild.gzip(linkServed) }
			let linkBr = linkInput.flatMap { _ in WebUIBuild.brotli(linkServed) }
			let workerGz = workerInput.flatMap { _ in WebUIBuild.gzip(workerServed) }
			let workerBr = workerInput.flatMap { _ in WebUIBuild.brotli(workerServed) }
			let devHUDGz = devHUDInput.flatMap { _ in WebUIBuild.gzip(devHUDServed) }
			let devHUDBr = devHUDInput.flatMap { _ in WebUIBuild.brotli(devHUDServed) }

			let generated = try generateAssetsSource(
				css: cssContent, js: jsServed, kernel: kernelServed, anchorFallback: anchorFallbackServed,
				shell: shellServed, surface: surfaceServed, link: linkServed,
				worker: workerServed, devHUD: devHUDServed,
				cssMinified: cssMinified,
				cssGzip: cssGz?.base64EncodedString() ?? "",
				jsGzip: jsGz?.base64EncodedString() ?? "",
				kernelGzip: kernelGz?.base64EncodedString() ?? "",
				anchorFallbackGzip: anchorFallbackGz?.base64EncodedString() ?? "",
				shellGzip: shellGz?.base64EncodedString() ?? "",
				surfaceGzip: surfaceGz?.base64EncodedString() ?? "",
				linkGzip: linkGz?.base64EncodedString() ?? "",
				workerGzip: workerGz?.base64EncodedString() ?? "",
				devHUDGzip: devHUDGz?.base64EncodedString() ?? "",
				brotli: [
					"css": cssBr?.base64EncodedString() ?? "",
					"js": jsBr?.base64EncodedString() ?? "",
					"kernel": kernelBr?.base64EncodedString() ?? "",
					"anchorFallback": anchorFallbackBr?.base64EncodedString() ?? "",
					"shell": shellBr?.base64EncodedString() ?? "",
					"surface": surfaceBr?.base64EncodedString() ?? "",
					"link": linkBr?.base64EncodedString() ?? "",
					"worker": workerBr?.base64EncodedString() ?? "",
					"devHUD": devHUDBr?.base64EncodedString() ?? "",
				],
				shards: shards
			)

			try generated.write(toFile: outputPath, atomically: true, encoding: .utf8)

			let cssBytes = cssContent.utf8.count
			let jsBytes = jsContent.utf8.count
			let kernelSourceBytes = engineContent.utf8.count
			let anchorFallbackSourceBytes = anchorFallbackContent.utf8.count
			let shellBytes = shellContent.utf8.count
			let surfaceBytes = surfaceContent.utf8.count
			let linkBytes = linkContent.utf8.count
			let workerBytes = workerContent.utf8.count
			let devHUDBytes = devHUDContent.utf8.count
			print("generated \(outputPath) (\(cssBytes) bytes CSS, \(jsBytes) bytes JS, \(kernelServed.utf8.count) bytes kernel (\(kernelSourceBytes) source), \(anchorFallbackServed.utf8.count) bytes anchor-fallback (\(anchorFallbackSourceBytes) source), \(shellServed.utf8.count) bytes shell, \(surfaceServed.utf8.count) bytes surface, \(linkServed.utf8.count) bytes link, \(workerServed.utf8.count) bytes worker, \(devHUDServed.utf8.count) bytes dev-hud)")

			// the SERVED numbers, for the budget gate. `plugin budget` otherwise has to
			// measure the working files, and the sheet differs from what ships by ~15%
			// (it is minified) — a budget on the wrong number is a false sense of safety.
			if let manifestOutputPath {
				// WA-HR3 M5: a missing compressed measurement on a PRESENT input is an
				// explicit failure, not a 0 — the budget turns 0 into nil and would
				// silently drop the column. an input the invocation did not pass (a
				// minimal `--css-input` CLI run) emits no row to check.
				var uncompressed: [String] = []
				func surface(_ name: String, _ raw: Int, _ gz: Int?, _ br: Int?, working: Int, present: Bool = true) -> [String: Any] {
					if present && (gz == nil || br == nil) { uncompressed.append(name) }
					return ["raw": raw, "gz": gz ?? 0, "br": br ?? 0, "workingRaw": working]
				}
				var served: [String: Any] = [
					"sheet": surface("sheet", cssMinified.utf8.count, cssGz?.count, cssBr?.count, working: cssBytes),
					"kernel": surface("kernel", kernelServed.utf8.count, kernelGz?.count, kernelBr?.count, working: kernelSourceBytes, present: engineInput != nil),
					"anchorFallback": surface("anchorFallback", anchorFallbackServed.utf8.count, anchorFallbackGz?.count, anchorFallbackBr?.count, working: anchorFallbackSourceBytes, present: anchorFallbackInput != nil),
					"shell": surface("shell", shellServed.utf8.count, shellGz?.count, shellBr?.count, working: shellBytes, present: shellInput != nil),
					"surface": surface("surface", surfaceServed.utf8.count, surfaceGz?.count, surfaceBr?.count, working: surfaceBytes, present: surfaceInput != nil),
					"link": surface("link", linkServed.utf8.count, linkGz?.count, linkBr?.count, working: linkBytes, present: linkInput != nil),
					"worker": surface("worker", workerServed.utf8.count, workerGz?.count, workerBr?.count, working: workerBytes, present: workerInput != nil),
					"devHUD": surface("devHUD", devHUDServed.utf8.count, devHUDGz?.count, devHUDBr?.count, working: devHUDBytes, present: devHUDInput != nil),
				]
				// the js asset is optional: a target that ships no separate js
				// (the framework itself, since the engine replaced the runtime)
				// records no entry rather than a zero.
				if jsInput != nil {
					served["js"] = surface("js", jsServed.utf8.count, jsGz?.count, jsBr?.count, working: jsBytes)
				}
				if !servedFragments.isEmpty {
					var modules: [String: Any] = [:]
					for fragment in servedFragments {
						let gz = WebUIBuild.gzip(fragment.text)
						let br = WebUIBuild.brotli(fragment.text)
						modules[fragment.name] = surface(
							"client:\(fragment.name)",
							fragment.text.utf8.count, gz?.count, br?.count, working: fragment.sourceBytes
						)
					}
					served["clientModules"] = modules
				}
				// retired modules are listed explicitly so a deleted shard cannot
				// reappear silently (empty at WA-04; WA-05/06 retire the eight).
				served["retiredModules"] = [String]()
				// the shard installer's share of the js aggregate: the fixed overhead
				// `ClientAssets.assemble` adds around the selected fragments (pinned in
				// KernelFreeze until the budget fold measures it directly).
				served["shardInstaller"] = [
					"raw": KernelFreeze.installerOverheadBytes,
					"gz": KernelFreeze.installerOverheadGzipBytes,
					"br": KernelFreeze.installerOverheadBrotliBytes,
				]
				// the pruned sheets, one row per declared page scope. the budget
				// plugin reports each separately — an aggregate css number is
				// exactly how one heavy page hides inside an average.
				if !shards.isEmpty {
					for shard in shards where shard.gzip == nil || shard.brotli == nil {
						uncompressed.append("shard \(shard.name)")
					}
					served["shards"] = shards.map { shard -> [String: Any] in
						[
							"name": shard.name,
							"classes": shard.classes.count,
							"raw": shard.css.utf8.count,
							"workingRaw": shard.css.utf8.count,
							"gz": shard.gzip?.count ?? 0,
							"br": shard.brotli?.count ?? 0,
						]
					}
				}
				// pruning is a build-time decision, so its effect belongs in the build-time
				// record: a sheet that quietly stopped declaring 134 tokens should be
				// visible in the manifest a budget gate reads, not inferred from byte counts.
				if let pruning {
					served["tokens"] = [
						"emitted": pruning.emittedTokens,
						"pruned": pruning.dropped.count,
						"declarations": pruning.declarations,
					]
				}
				guard uncompressed.isEmpty else {
					print("error: AssetsManifest.json: no compressed measurement for \(uncompressed.sorted().joined(separator: ", ")) — the budget gate requires every pinned row's gz and br columns (install gzip/brotli and rebuild)")
					exit(1)
				}
				// WA-HR3 M2: the manifest names the inputs it was built from so the
				// budget gate can refuse a stale record (a source newer than the
				// manifest). paths are package-relative; the budget re-resolves them.
				let buildRoot = packageRoot(forManifest: URL(fileURLWithPath: manifestOutputPath))
				var inputPaths: [String] = []
				for path in [cssInput, jsInput, engineInput, anchorFallbackInput, shellInput,
							 surfaceInput, linkInput, workerInput, devHUDInput,
							 cssScopesPath, featuresInput] {
					if let path { inputPaths.append(path) }
				}
				if let engineFeaturesDir {
					let names = ((try? FileManager.default.contentsOfDirectory(atPath: engineFeaturesDir)) ?? [])
						.filter { $0.hasSuffix(".js") }
						.sorted()
					for name in names {
						inputPaths.append(URL(fileURLWithPath: engineFeaturesDir).appendingPathComponent(name).path)
					}
				}
				let inputs = Array(Set(inputPaths.map { packageRelative($0, root: buildRoot) })).sorted()
				let payload: [String: Any] = ["served": served, "inputs": inputs]
				if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
					try? data.write(to: URL(fileURLWithPath: manifestOutputPath))
				}
			}
		}

		// the kernel freeze hook (WA-04 §3.4 / WA-03): emit only through the
		// ceremony (`WEBUI_KERNEL_FREEZE_EMIT=1`), then verify the checked-in
		// manifest against the tree. a placeholder manifest is skip-verify-with-note
		// (KernelFreeze.verify returns early), so a normal build stays green until
		// WA-20/22 measure it. `--write-kernel-manifest` also works standalone
		// (the ceremony invocation passes no inputs/outputs).
		if outputPath != nil || writeKernelManifestPath != nil {
			let anchor = manifestOutputPath ?? outputPath ?? FileManager.default.currentDirectoryPath
			let freezeRoot = packageRoot(forManifest: URL(fileURLWithPath: anchor))
			if let writeKernelManifestPath {
				do {
					let wrote = try KernelFreeze.emitIfRequested(
						root: freezeRoot,
						to: URL(fileURLWithPath: writeKernelManifestPath)
					)
					if wrote {
						print("kernel freeze: emitted \(writeKernelManifestPath)")
					} else {
						print("kernel freeze: \(KernelFreeze.emitEnvironmentKey) != 1 — manifest not written (\(writeKernelManifestPath))")
					}
				} catch {
					print("error: \(error)")
					exit(1)
				}
			}
			do {
				let verification = try KernelFreeze.verify(root: freezeRoot)
				for note in verification.notes {
					print("kernel freeze: \(note)")
				}
			} catch {
				print("error: \(error)")
				exit(1)
			}
		}
	}
}

enum AssetAssemblyError: Error, CustomStringConvertible {
	case missingAttributesLine(name: String)

	var description: String {
		switch self {
		case .missingAttributesLine(let name):
			return "client module '\(name)' must start with a single `// attrs:` line"
		}
	}
}

enum TokenGenerationError: Error, CustomStringConvertible {
	case camelCaseCollision(String)

	var description: String {
		switch self {
		case .camelCaseCollision(let name):
			return "camelCased token name collides for '\(name)' — two css custom properties map to the same swift identifier"
		}
	}
}
