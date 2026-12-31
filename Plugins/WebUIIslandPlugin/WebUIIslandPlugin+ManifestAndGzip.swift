import Foundation
import PackagePlugin

extension WebUIIslandPlugin {
	// MARK: - manifest

	private static let manifestSchema = 2

	struct ManifestEntry {
		let name: String
		let product: String
		let artifact: String
		let bytes: Int
		let sha256: String
		let gzip: String
		let gzipBytes: Int
		let gzipSha256: String
		let exports: [String]
		let sdk: String
		let stripped: Bool

		var json: [String: Any] {
			[
				"name": name,
				"product": product,
				"artifact": artifact,
				"bytes": bytes,
				"sha256": sha256,
				"gzip": gzip,
				"gzipBytes": gzipBytes,
				"gzipSha256": gzipSha256,
				"exports": exports,
				"sdk": sdk,
				"stripped": stripped,
			]
		}
	}

	/// one bundle product's record: the island entry's fields plus the member names
	/// the bundle's declared islands list names (the runtime `webui_bundle_info` is
	/// emitted from the same list, so it equals them).
	struct BundleEntry {
		let name: String
		let product: String
		let artifact: String
		let bytes: Int
		let sha256: String
		let gzip: String
		let gzipBytes: Int
		let gzipSha256: String
		let exports: [String]
		let sdk: String
		let stripped: Bool
		let members: [String]

		var json: [String: Any] {
			[
				"name": name,
				"product": product,
				"artifact": artifact,
				"bytes": bytes,
				"sha256": sha256,
				"gzip": gzip,
				"gzipBytes": gzipBytes,
				"gzipSha256": gzipSha256,
				"exports": exports,
				"sdk": sdk,
				"stripped": stripped,
				"members": members,
			]
		}
	}

	/// `.build/wasm-islands/IslandsManifest.json`. `merge` keeps the entries of products
	/// this run did not build (a single-product dev loop); an `--all` run replaces the
	/// set, so a removed island or bundle leaves no stale entry. both kinds sort by
	/// `name`, then `product`, so the same inputs produce the same bytes.
	static func writeManifest(
		_ builtIslands: [ManifestEntry],
		bundles builtBundles: [BundleEntry],
		merge: Bool,
		packageDir: String,
		sdk: String
	) throws -> String {
		let path = packageDir + "/.build/wasm-islands/IslandsManifest.json"
		var islands: [[String: Any]] = []
		var bundles: [[String: Any]] = []
		if merge, let data = FileManager.default.contents(atPath: path) {
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
			let existingIslands = root?["islands"] as? [[String: Any]] ?? []
			let existingBundles = root?["bundles"] as? [[String: Any]] ?? []
			let replacedIslands = Set(builtIslands.map(\.product))
			let replacedBundles = Set(builtBundles.map(\.product))
			islands = existingIslands.filter { entry in
				guard let product = entry["product"] as? String else { return false }
				return !replacedIslands.contains(product)
			}
			bundles = existingBundles.filter { entry in
				guard let product = entry["product"] as? String else { return false }
				return !replacedBundles.contains(product)
			}
		}
		islands.append(contentsOf: builtIslands.map(\.json))
		bundles.append(contentsOf: builtBundles.map(\.json))
		// the shadow filter (C4-G): a standalone `islands[]` entry whose `name` a
		// bundle member owns is dropped — the bundle member wins the name and the
		// route. the reader enforces one name → one route across
		// `islands ∪ bundles[].members`, so a bundle whose members reuse an
		// island's name (the smoke bundle's counter/width-probe/validate) shadows
		// those standalone rows. the filter runs on the assembled arrays — after a
		// single-product merge as well — so `--product WebUICounterIsland` cannot
		// re-add a shadowed name while the bundle entry exists. `--all` still
		// builds and audits every island product (the artifact stays on disk and
		// the anatomy pins hold); only the manifest row is omitted. the reader
		// stays strict: a hand-written manifest carrying both still refuses.
		islands = Self.shadowedIslands(islands, bundles: bundles)
		// WA-HR3 L2: refuse an island/bundle name collision at write time rather than
		// writing a manifest the reader's one-name-one-route rule refuses at load (a
		// single-product merge can reintroduce a colliding name).
		try Self.rejectNameCollisions(islands: islands, bundles: bundles, path: path)
		func sortKey(_ entry: [String: Any]) -> (String, String) {
			(entry["name"] as? String ?? "", entry["product"] as? String ?? "")
		}
		islands.sort { sortKey($0) < sortKey($1) }
		bundles.sort { sortKey($0) < sortKey($1) }
		let root: [String: Any] = [
			"schema": manifestSchema,
			"sdk": sdk,
			"islands": islands,
			"bundles": bundles,
		]
		guard JSONSerialization.isValidJSONObject(root),
		      let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
		      var text = String(data: data, encoding: .utf8)
		else {
			throw WebUIIslandError.manifestFailed("could not encode \(path)")
		}
		// Foundation escapes `/` as `\/`; every path here is package-relative, and
		// the escaping only makes the file harder to read. no string value in the
		// manifest can contain a literal backslash, so the rewrite is lossless.
		text = text.replacingOccurrences(of: "\\/", with: "/")
		// json has no trailing newline; a file that ends with one diffs cleanly.
		if !text.hasSuffix("\n") { text.append("\n") }
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: path).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		try text.write(toFile: path, atomically: true, encoding: .utf8)
		return path
	}

	/// the shadow resolution's writer half (C4-G): drop every standalone `islands[]`
	/// entry whose `name` is a member name of any `bundles[]` entry. the bundle member
	/// owns the name and the route; the reader `IslandsManifest.load` stays strict (a
	/// hand-written manifest carrying both still refuses). an entry with no readable
	/// `name` is kept — it cannot shadow and the reader refuses it by its own rules.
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

	/// the reader's owner map (`IslandsManifest.load`) applied on the write side: a
	/// repeated island name, a bundle name repeating an island or another bundle, and a
	/// member name repeating another owner's name (a member may equal its own bundle's
	/// name) are all refused before the manifest is written (WA-HR3 L2).
	private static func rejectNameCollisions(
		islands: [[String: Any]],
		bundles: [[String: Any]],
		path: String
	) throws {
		var owner: [String: String] = [:]
		for entry in islands {
			guard let name = entry["name"] as? String, !name.isEmpty else { continue }
			if let previous = owner[name] {
				throw WebUIIslandError.manifestFailed(
					"island name '\(name)' repeats — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
				)
			}
			owner[name] = "island \(name)"
		}
		var bundleNames: Set<String> = []
		for entry in bundles {
			guard let name = entry["name"] as? String, !name.isEmpty else { continue }
			let bundleOwner = "bundle \(name)"
			guard bundleNames.insert(name).inserted else {
				throw WebUIIslandError.manifestFailed(
					"bundle name '\(name)' repeats — every name owns one route — manifest not written to \(path)"
				)
			}
			if let previous = owner[name], previous != bundleOwner {
				throw WebUIIslandError.manifestFailed(
					"bundle name '\(name)' repeats an island name — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
				)
			}
			owner[name] = bundleOwner
			for member in entry["members"] as? [String] ?? [] {
				if let previous = owner[member], previous != bundleOwner {
					throw WebUIIslandError.manifestFailed(
						"bundle member '\(member)' in bundle \(name) repeats a name — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
					)
				}
				owner[member] = bundleOwner
			}
		}
	}

	static func packageRelative(_ path: String, packageDir: String) -> String {
		let root = packageDir.hasSuffix("/") ? packageDir : packageDir + "/"
		return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
	}

	/// `WebUIWidthProbeIsland` → `width-probe`, `WebUISmokeBundle` → `smoke`. the wire
	/// is locked at 5 exports, so the plugin cannot read `Island.name` out of a binary;
	/// the product name is the only stable input. `--product X=name` overrides it.
	static func derivedName(for product: String, suffix: String) -> String {
		var base = product
		if base.hasPrefix("WebUI") { base.removeFirst("WebUI".count) }
		if base.hasSuffix(suffix) { base.removeLast(suffix.count) }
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

	static func capabilityName(for product: String) -> String {
		derivedName(for: product, suffix: "Island")
	}

	static func bundleName(for product: String) -> String {
		derivedName(for: product, suffix: "Bundle")
	}

	/// a name the embedded table can address as one route segment — the reader's
	/// `WebUIIslandAssetsBuilder.isRouteSegment` rule (`[a-z0-9-]+`, non-empty). the
	/// writer refuses an override the reader would refuse at load (WA-HR3 L2).
	static func isRouteSegment(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		return name.allSatisfy { character in
			character.isLowercase || character.isNumber || character == "-"
		}
	}

	// MARK: - gzip

	/// run the tool's gzip mode and read back the digests it printed. the tool owns the
	/// hasher (`RAW_sha256`) and the compressor (`WebUIBuild.gzip`), so the plugin never
	/// grows a second implementation of either.
	static func gzip(
		tool: URL,
		source: String,
		destination: String
	) throws -> (bytes: Int, sha256: String, gzipBytes: Int, gzipSha256: String) {
		let process = Process()
		process.executableURL = tool
		process.arguments = ["wasm", "--gzip-input", source, "--gzip-output", destination]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		// drain before waiting: the same inverted-pipe pattern as the
		// cross-build and the symbol audit — reading first is correct for any
		// child output size, and is what keeps a large one from deadlocking.
		let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
		process.waitUntilExit()
		guard process.terminationStatus == 0 else {
			print(output)
			throw WebUIIslandError.gzipFailed(destination)
		}
		var fields: [String: String] = [:]
		for token in output.split(whereSeparator: { $0.isWhitespace }) {
			guard let separator = token.firstIndex(of: "=") else { continue }
			fields[String(token[token.startIndex..<separator])] = String(token[token.index(after: separator)...])
		}
		guard let bytes = fields["bytes"].flatMap(Int.init),
		      let gzipBytes = fields["gzipBytes"].flatMap(Int.init),
		      let sha256 = fields["sha256"], sha256.count == 64,
		      let gzipSha256 = fields["gzipSha256"], gzipSha256.count == 64
		else {
			print(output)
			throw WebUIIslandError.gzipFailed(destination)
		}
		return (bytes, sha256, gzipBytes, gzipSha256)
	}

	// MARK: - the vended framework island (`designer/assets/islands/`)

	/// the capability schema the chart island's wire contract is at. the plugin cannot
	/// read it out of a binary (the wasm wire is a fixed export surface), so it is the
	/// v2 contract's own number, pinned by `IslandAnatomyPinsTests`' vended-manifest test.
	private static let chartIslandSchemaVersion = 2

	/// when this package vendors the framework island (`designer/assets/islands/`
	/// carries a `manifest.json`), a fresh `WebUIChartIsland` build refreshes the
	/// checked-in copy: the deterministic `.wasm.gz` is copied to
	/// `webui-chart.wasm.gz` and the manifest is rewritten with this build's sizes,
	/// digests and sdk. only `WebUIChartIsland` is vended; a package without the
	/// directory (a consumer) and every other product are left untouched.
	static func syncVendedIslands(builtIslands: [ManifestEntry], packageDir: String) {
		guard !builtIslands.isEmpty else { return }
		let dir = packageDir + "/designer/assets/islands"
		let manifestPath = dir + "/manifest.json"
		guard FileManager.default.fileExists(atPath: manifestPath) else { return }
		var entries: [[String: Any]] = []
		if let data = FileManager.default.contents(atPath: manifestPath),
		   let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
		   let existing = root["islands"] as? [[String: Any]] {
			entries = existing
		}
		var changed = false
		for island in builtIslands where island.product == "WebUIChartIsland" {
			let source = packageDir + "/" + island.gzip
			guard let gz = FileManager.default.contents(atPath: source) else {
				print("WebUIIsland: vended sync skipped — \(source) is not on disk")
				continue
			}
			let destination = dir + "/webui-\(island.name).wasm.gz"
			do {
				try gz.write(to: URL(fileURLWithPath: destination), options: .atomic)
			} catch {
				print("WebUIIsland: vended sync failed — \(error)")
				continue
			}
			let entry: [String: Any] = [
				"name": island.name,
				"product": island.product,
				"schemaVersion": chartIslandSchemaVersion,
				"rawBytes": island.bytes,
				"rawSha256": island.sha256,
				"gzipBytes": island.gzipBytes,
				"gzipSha256": island.gzipSha256,
				"sdk": island.sdk,
			]
			entries.removeAll { ($0["product"] as? String) == island.product }
			entries.append(entry)
			changed = true
			print("WebUIIsland: vended designer/assets/islands/webui-\(island.name).wasm.gz (\(island.bytes) B raw, \(island.gzipBytes) B gz)")
		}
		guard changed else { return }
		entries.sort { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
		let root: [String: Any] = ["schema": 1, "islands": entries]
		guard JSONSerialization.isValidJSONObject(root),
		      let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
		      var text = String(data: data, encoding: .utf8)
		else {
			print("WebUIIsland: vended manifest encode failed")
			return
		}
		// json has no trailing newline; a file that ends with one diffs cleanly.
		let newline = String(UnicodeScalar(UInt8(10)))
		if !text.hasSuffix(newline) { text.append(newline) }
		do {
			try text.write(toFile: manifestPath, atomically: true, encoding: .utf8)
		} catch {
			print("WebUIIsland: vended manifest write failed — \(error)")
		}
	}
}
