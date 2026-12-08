import Foundation
import PackagePlugin

/// a missing asset file is a build failure, never a silent degrade — the
/// generated embed is load-bearing (a stale or empty Assets+Generated.swift
/// would ship wrong bytes or none at all).
struct BuildError: Error, CustomStringConvertible {
	let description: String
	init(_ description: String) { self.description = description }
}

/// the framework's generated sources, both of them, from one build-tool plugin:
/// the designer assets (`Assets+Generated.swift`, `DesignTokens+Generated.swift`)
/// and the icon catalog (`IconLibrary.swift`). they were two plugins until the
/// tooling consolidation; one target can host both commands, and a target that
/// wants both no longer has to name two plugins.
///
/// the halves are target-sensitive in different ways:
///   - `WebUIDesignSystem` gets the token vocabulary only — the wasm-clean core
///     embeds it so `DesignToken` stays reachable from the client build without
///     rawdog, while the server-bound `WebUI` embeds the assets themselves;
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
		let engineFile = assetsDir.appendingPathComponent("webui-engine.js")
		let shellFile = assetsDir.appendingPathComponent("webui-shell.js")
		let extFile = assetsDir.appendingPathComponent("webui-engine-ext.js")
		let gfxFile = assetsDir.appendingPathComponent("webui-abi-gfx.js")
		let surfaceFile = assetsDir.appendingPathComponent("webui-abi-surface.js")
		let cssExists = FileManager.default.fileExists(atPath: cssFile.path)
		let engineExists = FileManager.default.fileExists(atPath: engineFile.path)
		let shellExists = FileManager.default.fileExists(atPath: shellFile.path)
		let extExists = FileManager.default.fileExists(atPath: extFile.path)
		let gfxExists = FileManager.default.fileExists(atPath: gfxFile.path)

		guard cssExists else {
			throw BuildError("no css file found in designer/assets/ at \(assetsDir.path) — required to embed the shipped sheet")
		}
		// the extension is load-bearing: the engine fetches it at boot for the
		// interaction consequences. an absent file would ship a page that logs a
		// degrade warning forever, so it fails the build instead.
		guard extExists else {
			throw BuildError("designer/assets/webui-engine-ext.js not found at \(assetsDir.path) — the engine's extension asset is required")
		}
		// the canvas interpreter is lazy-loaded by the engine for a page with a
		// `canvas[data-webui-gfx]`; an absent file would ship a page that logs the
		// degrade forever, so it fails the build instead.
		guard gfxExists else {
			throw BuildError("designer/assets/webui-abi-gfx.js not found at \(assetsDir.path) — the canvas interpreter asset is required")
		}
		// the domain-agnostic surface shim (N2a-2) replaces the gfx + editor pair
		// in N3c. it is required now: a page whose engine routes the webui_gfx /
		// webui_input doors to a global that was never shipped answers 0 forever,
		// so a missing file fails the build rather than degrading silently.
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
			return [
				.buildCommand(
					displayName: "Generating DesignToken from designer/assets/",
					executable: assetTool.url,
					arguments: ["assets", "--css-input", cssFile.path, "--tokens-output", tokensOutputURL.path],
					inputFiles: [cssFile],
					outputFiles: [tokensOutputURL]
				)
			]
		}

		let outputURL = context.pluginWorkDirectoryURL
			.appendingPathComponent("Assets+Generated.swift")

		var args: [String] = ["assets"]
		var inputs: [URL] = []
		if cssExists {
			args += ["--css-input", cssFile.path]
			inputs.append(cssFile)
		}
		if engineExists {
			args += ["--engine-input", engineFile.path]
			inputs.append(engineFile)
		}
		if shellExists {
			args += ["--shell-input", shellFile.path]
			inputs.append(shellFile)
		}
		if extExists {
			args += ["--ext-input", extFile.path]
			inputs.append(extFile)
		}
		if gfxExists {
			args += ["--gfx-input", gfxFile.path]
			inputs.append(gfxFile)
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
		let syncFile = assetsDir.appendingPathComponent("webui-abi-sync.js")
		let syncOPFSFile = assetsDir.appendingPathComponent("webui-abi-sync-opfs.js")
		if FileManager.default.fileExists(atPath: syncFile.path) {
			args += ["--sync-input", syncFile.path]
			inputs.append(syncFile)
		}
		if FileManager.default.fileExists(atPath: syncOPFSFile.path) {
			args += ["--sync-opfs-input", syncOPFSFile.path]
			inputs.append(syncOPFSFile)
		}
		// the editor shim is lazy-loaded (a page with a `[data-webui-editor]`
		// surface fetches it); a missing file would ship an editing surface that
		// silently stays read-only, so the build fails instead.
		let editorFile = assetsDir.appendingPathComponent("webui-abi-editor.js")
		guard FileManager.default.fileExists(atPath: editorFile.path) else {
			throw BuildError("designer/assets/webui-abi-editor.js not found at \(assetsDir.path) — the editor shim is required")
		}
		args += ["--editor-input", editorFile.path]
		inputs.append(editorFile)
		// the development hud is lazy-loaded exactly like the editor shim: only
		// an engine whose runtime config sets `devHUD` fetches it, so a
		// production page carries neither the bytes nor the request.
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
		args += ["--output", outputURL.path, "--manifest-output", manifestURL.path]

		return [
			.buildCommand(
				displayName: "Embedding WebUI assets from designer/assets/",
				executable: assetTool.url,
				arguments: args,
				inputFiles: inputs,
				outputFiles: [outputURL, manifestURL]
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
