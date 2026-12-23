import Foundation
import PackagePlugin

/// the file half of the asset toolkit, framework-owned: a target that ships
/// `Assets/webui-assets.json` gets its declared files embedded on every build. the plugin
/// discovers the manifest, declares it and every file it references as inputs (so editing a
/// payload re-runs the command), and invokes the framework's own tool in its
/// `--embed-manifest` mode — a plugin cannot import a library, which is why the logic lives
/// in `WebUIBuild` and this is a thin, portable wrapper over it.
///
/// attaching this to a target that carries files the framework should embed is the whole
/// contract; the target should also `exclude: ["Assets"]` so swiftpm stops warning about
/// files it does not know how to handle (the plugin reads them through its own context,
/// which exclusion does not affect).
///
/// a target with no manifest is untouched: nothing generated, nothing warned.
///
/// the plugin also owns the *island* embed: `.build/wasm-islands/IslandsManifest.json` (what
/// `plugin wasm-island --all` leaves behind) is consumed into `WebUIIslandAssets`, independent
/// of the target's own `Assets/`. `WEBUI_REQUIRE_ISLANDS=1` makes a missing manifest a build
/// failure, so a release build cannot silently ship a host that mounts no island.
///
/// (`target.directory` rather than `directoryURL`: this package's manifest is tools 6.0, and
/// the URL spelling arrived in the 6.1 plugin api.)

/// a plan-time failure. swiftpm prints `description` as the `error:` line, so the text names
/// the command that clears the condition.
struct WebUIEmbedError: Error, CustomStringConvertible {
	let description: String
	init(_ description: String) { self.description = description }
}

@main
struct WebUIEmbedPlugin: BuildToolPlugin {

	func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
		guard let target = target as? SourceModuleTarget else { return [] }
		var commands: [Command] = []
		if let assets = try Self.assetsCommand(context: context, target: target) {
			commands.append(assets)
		}
		if let islands = try Self.islandsCommand(context: context, target: target) {
			commands.append(islands)
		}
		return commands
	}

	// MARK: - the target's own assets

	/// the target's `Assets/webui-assets.json`, when it has one.
	static func assetsCommand(context: PluginContext, target: SourceModuleTarget) throws -> Command? {
		let assets = target.directory.appending("Assets")
		let manifest = assets.appending("webui-assets.json")
		guard FileManager.default.fileExists(atPath: manifest.string) else { return nil }

		let tool = try context.tool(named: "WebUITool")
		let output = context.pluginWorkDirectoryURL.appendingPathComponent("EmbeddedAssets.swift")
		// the receipt the budget gate reads: per-type raw/gz sizes plus the manifest's pins.
		let receipt = context.pluginWorkDirectoryURL.appendingPathComponent("EmbedReceipt.json")

		return .buildCommand(
			displayName: "embedding \(target.name) assets",
			executable: tool.url,
			arguments: [
				"assets",
				"--embed-manifest", manifest.string,
				"--output", output.path,
				"--manifest-output", receipt.path,
			],
			inputFiles: Self.referencedInputs(manifest: manifest, assets: assets),
			outputFiles: [output, receipt]
		)
	}

	// MARK: - the prebuilt islands

	/// `.build/wasm-islands/IslandsManifest.json`, consumed — never produced — here.
	///
	/// the command is independent of the target's `Assets/`: a target can ship islands and no
	/// asset manifest at all. when the manifest is absent the command still runs and the tool
	/// emits an *empty* table, so a fresh clone (nothing cross-built yet) compiles the host
	/// that mounts the table and every island url is the router's 404 — the engine's
	/// documented degrade path. `WEBUI_REQUIRE_ISLANDS=1` turns that quiet empty table into a
	/// build failure naming the command that fills it.
	static func islandsCommand(context: PluginContext, target: SourceModuleTarget) throws -> Command? {
		// the table is typed on `WebUIAsset`, which lives in the shared leaf (`WebUIWire`,
		// re-exported by `WebUI` and `WebUIServer`) — but the table is mounted through
		// `WebUIServerConfig.assets`, so the gate stays on the declared `WebUIServer`
		// dependency. swiftpm shares one modules directory across a build, so a target that
		// does not *depend* on `WebUIServer` could still import the leaf and then link
		// undefined symbols — the declared dependency is the only reliable gate, and it is
		// also the honest one: an island table in a target that cannot mount it is a
		// megabyte of dead source.
		guard dependsOnWebUIServer(target) else { return nil }

		let manifest = context.package.directoryURL
			.appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
		let exists = FileManager.default.fileExists(atPath: manifest.path)
		if !exists, Self.requiresIslands {
			throw WebUIEmbedError(
				"WEBUI_REQUIRE_ISLANDS=1 but there is no islands manifest at " + manifest.path
					+ " — run `swift package --disable-sandbox plugin wasm-island --all` (it cross-builds"
					+ " every island product, gzips it and writes the manifest), then rebuild"
			)
		}

		let tool = try context.tool(named: "WebUITool")
		let output = context.pluginWorkDirectoryURL.appendingPathComponent("IslandAssets+Generated.swift")
		var inputs: [URL] = []
		if exists {
			inputs.append(manifest)
			inputs.append(contentsOf: Self.islandArtifacts(manifest: manifest, packageRoot: context.package.directoryURL))
		}
		return .buildCommand(
			displayName: "embedding \(target.name) islands",
			executable: tool.url,
			arguments: ["assets", "--islands-manifest", manifest.path, "--islands-output", output.path],
			inputFiles: inputs,
			outputFiles: [output]
		)
	}

	/// the release gate: an unset, or any value but `1`, is the ordinary build.
	static var requiresIslands: Bool {
		(ProcessInfo.processInfo.environment["WEBUI_REQUIRE_ISLANDS"] ?? "") == "1"
	}

	/// whether the target declares the module the generated table is typed on.
	static func dependsOnWebUIServer(_ target: SourceModuleTarget) -> Bool {
		for dependency in target.dependencies {
			switch dependency {
			case .target(let dependency) where dependency.name == "WebUIServer":
				return true
			case .product(let product) where product.name == "WebUIServer":
				return true
			default:
				continue
			}
		}
		return false
	}

	/// every artifact and gzip twin the manifest names — standalone islands and bundles
	/// alike — so a rebuilt island or bundle re-runs the command. `plugin wasm-island`
	/// writes package-relative paths; a path that no longer exists is skipped rather than
	/// declared — the tool reports it by name.
	static func islandArtifacts(manifest: URL, packageRoot: URL) -> [URL] {
		guard
			let data = try? Data(contentsOf: manifest),
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
		else { return [] }
		let entries = (root["islands"] as? [[String: Any]] ?? [])
			+ (root["bundles"] as? [[String: Any]] ?? [])
		var inputs: [URL] = []
		for entry in entries {
			for key in ["artifact", "gzip"] {
				guard let path = entry[key] as? String else { continue }
				let url = path.hasPrefix("/")
					? URL(fileURLWithPath: path)
					: packageRoot.appendingPathComponent(path)
				guard FileManager.default.fileExists(atPath: url.path) else { continue }
				inputs.append(url)
			}
		}
		return inputs
	}

	/// every file the manifest references, so a payload edit re-runs the command. the
	/// manifest's *shape* is not validated here — an unreadable or malformed manifest is
	/// still an input, and the tool reports exactly what is wrong with it.
	static func referencedInputs(manifest: Path, assets: Path) -> [URL] {
		let manifestURL = URL(fileURLWithPath: manifest.string)
		var inputs = [manifestURL]
		guard
			let data = try? Data(contentsOf: manifestURL),
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
			let entries = root["types"] as? [[String: Any]]
		else { return inputs }

		for entry in entries {
			guard let path = entry["path"] as? String else { continue }
			let target = assets.appending(path).string
			if (entry["kind"] as? String) == "directory" {
				let extensions = (entry["extensions"] as? [String]) ?? []
				let names = (try? FileManager.default.contentsOfDirectory(atPath: target)) ?? []
				inputs.append(contentsOf: names
					.filter { name in extensions.contains { name.hasSuffix($0) } }
					.map { URL(fileURLWithPath: target + "/" + $0) })
			} else {
				inputs.append(URL(fileURLWithPath: target))
			}
		}
		return inputs
	}
}