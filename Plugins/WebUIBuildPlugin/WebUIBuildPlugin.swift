import Foundation
import PackagePlugin

/// a missing asset file is a build failure, never a silent degrade — the
/// generated embed is load-bearing (a stale or empty Assets+Generated.swift
/// would ship wrong bytes or none at all).
struct BuildError: Error, CustomStringConvertible {
	let description: String
	init(_ description: String) { self.description = description }
}

/// the framework's generated sources, from one build-tool plugin: the designer
/// assets (`Assets+Generated.swift`, `DesignTokens+Generated.swift`,
/// `SheetClass+Generated.swift`, `PageScope+Generated.swift`) and the icon
/// catalog (`IconLibrary.swift`). they were two plugins until the
/// tooling consolidation; one target can host both commands, and a target that
/// wants both no longer has to name two plugins.
///
/// the halves are target-sensitive in different ways:
///   - `WebUIDesignSystem` gets the generated catalogs — the token vocabulary,
///     the class catalog and the page-scope catalog. the wasm-clean core embeds
///     the vocabulary so `DesignToken` stays reachable from the client build
///     without rawdog, while the server-bound `WebUI` embeds the assets
///     themselves;
///   - `WebUI` gets the assets and the icon catalog;
///   - any other target gets the assets, read from this package's `designer/`.
///
/// the icon catalog is generated into the module that declares `IconName`, so it
/// runs for `WebUI` alone: running it for another target would compile a second
/// copy of the catalog into that module.
@main
struct WebUIBuildPlugin: BuildToolPlugin {

	func createBuildCommands(
		context: PluginContext,
		target: Target
	) throws -> [Command] {
		var commands = try assetCommands(context: context, target: target)
		if target.name == "WebUI" {
			commands.append(contentsOf: try iconCommands(context: context))
		}
		return commands
	}

	// MARK: - assets and tokens

	private func assetCommands(
		context: PluginContext,
		target: Target
	) throws -> [Command] {
		// assets live in designer/assets/ at the package root
		let assetsDir = context.package.directoryURL
			.appendingPathComponent("designer")
			.appendingPathComponent("assets")
		guard FileManager.default.fileExists(atPath: assetsDir.path) else {
			throw BuildError("designer/assets/ directory not found at \(assetsDir.path) — required to embed the shipped css/js assets")
		}

		let cssFile = assetsDir.appendingPathComponent("design-system.css")
		let kernelFile = assetsDir.appendingPathComponent("webui-kernel.js")
		let anchorFallbackFile = assetsDir.appendingPathComponent("webui-anchor-fallback.js")
		let engineFeaturesDir = assetsDir.appendingPathComponent("engine/features")
		let featuresFile = assetsDir.appendingPathComponent("client-features.txt")
		let shellFile = assetsDir.appendingPathComponent("webui-shell.js")
		let surfaceFile = assetsDir.appendingPathComponent("webui-abi-surface.js")
		let cssExists = FileManager.default.fileExists(atPath: cssFile.path)
		let shellExists = FileManager.default.fileExists(atPath: shellFile.path)

		guard cssExists else {
			throw BuildError("no css file found in designer/assets/ at \(assetsDir.path) — required to embed the shipped sheet")
		}
		// the single kernel input: `webui-kernel.js` is the whole engine
		// source (the core partials were joined into it and deleted at WA-20).
		// the pipeline reads only this file.
		guard FileManager.default.fileExists(atPath: kernelFile.path) else {
			throw BuildError("designer/assets/webui-kernel.js not found at \(assetsDir.path) — the kernel input is required")
		}
		// the anchor fallback is the capability-miss driver: a page on a browser
		// without css anchor support lazy-loads it, so the asset must ship.
		guard FileManager.default.fileExists(atPath: anchorFallbackFile.path) else {
			throw BuildError("designer/assets/webui-anchor-fallback.js not found at \(assetsDir.path) — the anchor fallback asset is required")
		}
		guard FileManager.default.fileExists(atPath: engineFeaturesDir.path) else {
			throw BuildError("designer/assets/engine/features not found at \(assetsDir.path) — the client feature module inputs are required")
		}
		guard FileManager.default.fileExists(atPath: featuresFile.path) else {
			throw BuildError("designer/assets/client-features.txt not found at \(assetsDir.path) — the client feature scope file is required")
		}
		// the domain-agnostic surface shim is the one graphics/input asset now
		// (N3c deleted `webui-abi-gfx.js` and `webui-abi-editor.js`). it is
		// required: a page whose engine routes the webui_gfx / webui_input doors
		// to a global that was never shipped answers 0 forever, so a missing file
		// fails the build rather than degrading silently.
		guard FileManager.default.fileExists(atPath: surfaceFile.path) else {
			throw BuildError("designer/assets/webui-abi-surface.js not found at \(assetsDir.path) — the domain-agnostic surface shim is required")
		}

		let assetTool = try context.tool(named: "WebUITool")

		// the wasm-clean design-system core embeds the generated token
		// vocabulary (`DesignTokens+Generated.swift`); the server-bound WebUI
		// target embeds the assets (`Assets+Generated.swift`). the split (p5-t7)
		// keeps `DesignToken` reachable from the client build without rawdog.
		if target.name == "WebUIDesignSystem" {
			let tokensOutputURL = context.pluginWorkDirectoryURL
				.appendingPathComponent("DesignTokens+Generated.swift")
			// the typed class catalog lands beside the token vocabulary: the
			// design system is the only target that may carry `SheetClass` — a
			// second copy in `WebUI` would be a distinct type under one name.
			let sheetClassOutputURL = context.pluginWorkDirectoryURL
				.appendingPathComponent("SheetClass+Generated.swift")
			// the typed page-scope catalog: the same `page-scopes.txt` the shard
			// pass prunes against, turned into compile-time members so a page
			// never spells a scope string. required — `WebUIDocument` carries the
			// typed door, so a build without the catalog would not compile.
			let scopesFile = assetsDir.appendingPathComponent("page-scopes.txt")
			guard FileManager.default.fileExists(atPath: scopesFile.path) else {
				throw BuildError("designer/assets/page-scopes.txt not found at \(assetsDir.path) — the generated PageScope catalog is required")
			}
			let pageScopeOutputURL = context.pluginWorkDirectoryURL
				.appendingPathComponent("PageScope+Generated.swift")
			return [
				.buildCommand(
					displayName: "Generating DesignToken, SheetClass and PageScope from designer/assets/",
					executable: assetTool.url,
					arguments: [
						"assets",
						"--css-input", cssFile.path,
						"--tokens-output", tokensOutputURL.path,
						"--sheet-class-output", sheetClassOutputURL.path,
						"--css-scopes", scopesFile.path,
						"--page-scope-output", pageScopeOutputURL.path,
					],
					inputFiles: [cssFile, scopesFile],
					outputFiles: [tokensOutputURL, sheetClassOutputURL, pageScopeOutputURL]
				)
			]
		}

		let outputURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("Assets+Generated.swift")
		let featureNamesURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("ClientFeatureNames+Generated.swift")
		let clientAssetsURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("ClientAssets+Generated.swift")

		var args: [String] = ["assets"]
		var inputs: [URL] = []
		if cssExists {
			args += ["--css-input", cssFile.path]
			inputs.append(cssFile)
		}
		args += ["--engine-input", kernelFile.path]
		inputs.append(kernelFile)
		args += ["--anchor-fallback-input", anchorFallbackFile.path]
		inputs.append(anchorFallbackFile)
		let featureFiles = try FileManager.default.contentsOfDirectory(atPath: engineFeaturesDir.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
			.map { engineFeaturesDir.appendingPathComponent($0) }
		args += ["--engine-features-dir", engineFeaturesDir.path]
		inputs.append(contentsOf: featureFiles)
		args += ["--features-input", featuresFile.path]
		inputs.append(featuresFile)
		if shellExists {
			args += ["--shell-input", shellFile.path]
			inputs.append(shellFile)
		}
		args += ["--surface-input", surfaceFile.path]
		inputs.append(surfaceFile)
		// the domain-agnostic link transport (N2b-1): leader election, WUI2 `/ws`
		// framing and a `BroadcastChannel` relay. it is required now: the engine's
		// `webui_link` doors answer 0 forever when `window.WebUIABILink` was never
		// shipped, so a missing file fails the build rather than degrading silently.
		let linkFile = assetsDir.appendingPathComponent("webui-abi-link.js")
		guard FileManager.default.fileExists(atPath: linkFile.path) else {
			throw BuildError("designer/assets/webui-abi-link.js not found at \(assetsDir.path) — the leader-elected link transport is required")
		}
		args += ["--link-input", linkFile.path]
		inputs.append(linkFile)
		let workerFile = assetsDir.appendingPathComponent("webui-worker.js")
		guard FileManager.default.fileExists(atPath: workerFile.path) else {
			throw BuildError("designer/assets/webui-worker.js not found at \(assetsDir.path) — the compute-worker asset is required")
		}
		args += ["--worker-input", workerFile.path]
		inputs.append(workerFile)
		// the development hud is lazy-loaded: only an engine whose runtime config
		// sets `devHUD` fetches it, so a production page carries neither the
		// bytes nor the request.
		let devHUDFile = assetsDir.appendingPathComponent("webui-dev-hud.js")
		guard FileManager.default.fileExists(atPath: devHUDFile.path) else {
			throw BuildError("designer/assets/webui-dev-hud.js not found at \(assetsDir.path) — the development hud asset is required")
		}
		args += ["--devhud-input", devHUDFile.path]
		inputs.append(devHUDFile)
		let manifestURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("AssetsManifest.json")
		// the page scopes are the build's declaration of which design-system
		// classes each shipped page uses (D19). they are optional on purpose: a
		// tree without the file builds the full sheet, which is exactly the
		// fallback a page that declares nothing links.
		let scopesFile = assetsDir.appendingPathComponent("page-scopes.txt")
		if FileManager.default.fileExists(atPath: scopesFile.path) {
			args += ["--css-scopes", scopesFile.path]
			inputs.append(scopesFile)
		}
		args += [
			"--feature-names-output", featureNamesURL.path,
			"--client-assets-output", clientAssetsURL.path,
			"--output", outputURL.path,
			"--manifest-output", manifestURL.path,
		]
		var outputs: [URL] = [outputURL, manifestURL, featureNamesURL, clientAssetsURL]
		// the framework-vended islands (`designer/assets/islands/`): the stripped
		// chart artifact ships in the package, so a host build embeds the table with
		// no wasm sdk and no cross-build. emitted into `WebUI` alone — a second copy
		// in another target would compile a distinct `FrameworkIslands` type.
		if target.name == "WebUI" {
			let islandsDir = assetsDir.appendingPathComponent("islands")
			let islandsManifest = islandsDir.appendingPathComponent("manifest.json")
			guard FileManager.default.fileExists(atPath: islandsManifest.path) else {
				throw BuildError("designer/assets/islands/manifest.json not found at \(islandsManifest.path) — the framework-vended island vocabulary is required")
			}
			let chartGzip = islandsDir.appendingPathComponent("webui-chart.wasm.gz")
			guard FileManager.default.fileExists(atPath: chartGzip.path) else {
				throw BuildError("designer/assets/islands/webui-chart.wasm.gz not found at \(chartGzip.path) — the vended chart island artifact is required")
			}
			let frameworkOutputURL = context.pluginWorkDirectoryURL
				.appendingPathComponent("FrameworkIslands+Generated.swift")
			args += [
				"--framework-islands-dir", islandsDir.path,
				"--framework-islands-output", frameworkOutputURL.path,
			]
			inputs.append(contentsOf: [islandsManifest, chartGzip])
			outputs.append(frameworkOutputURL)
		}

		return [
			.buildCommand(
				displayName: "Embedding WebUI assets from designer/assets/",
				executable: assetTool.url,
				arguments: args,
				inputFiles: inputs,
				outputFiles: outputs
			)
		]
	}

	// MARK: - icons

	private func iconCommands(context: PluginContext) throws -> [Command] {
		// the icon catalog lives in designer/icons/icon-manifest.json at the package root.
		let manifest = context.package.directoryURL
			.appendingPathComponent("designer")
			.appendingPathComponent("icons")
			.appendingPathComponent("icon-manifest.json")
		guard FileManager.default.fileExists(atPath: manifest.path) else {
			Diagnostics.warning("icon manifest not found at \(manifest.path) — skipping icon generation")
			return []
		}

		let outputURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("IconLibrary.swift")

		let iconTool = try context.tool(named: "WebUITool")

		let args: [String] = [
			"icons",
			"generate",
			"--manifest", manifest.path,
			"--swift-output", outputURL.path,
		]

		return [
			.buildCommand(
				displayName: "Generating WebUI icon catalog from designer/icons/icon-manifest.json",
				executable: iconTool.url,
				arguments: args,
				inputFiles: [manifest],
				outputFiles: [outputURL]
			)
		]
	}
}
