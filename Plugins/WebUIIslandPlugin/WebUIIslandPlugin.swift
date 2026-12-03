import Foundation
import PackagePlugin

/// `swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--sdk <id>] [--output <path>] [--no-strip]`
///
/// cross-builds capability island products with the official wasm sdk's **embedded**
/// variant, strips custom sections, pre-gzips each artifact, audits symbols and exports,
/// and records every product in `.build/wasm-islands/IslandsManifest.json` — the file
/// `WebUIEmbedPlugin` reads, so a normal host build needs no cross-build at all.
///
/// `--all` is the default: every target whose name ends in `Island` is discovered and
/// built in sorted order. `--product X` narrows the run to one product (the pre-`--all`
/// invocation shape, unchanged). `--product <Product>=<name>` also overrides the manifest
/// `name`: the plugin cannot read `Island.name` out of a binary and the wire is a fixed
/// 5-export contract, so the name is derived from the product name — `WebUI` prefix and
/// `Island` suffix stripped, camelCase → kebab-case (`WebUIWidthProbeIsland` →
/// `width-probe`).
///
/// the sdk is auto-detected from `swift sdk list` (the highest `*_wasm-embedded` id), and
/// every sdk builds in its own scratch root, `.build/wasm-island-scratch/<sdk>`, so two
/// sdks never share an incremental build. `--sdk` overrides the detection; when no
/// embedded sdk is listed the verb warns and falls back to the id below rather than
/// silently building against something that is not installed.
///
/// manifest schema, version 1:
///
/// ```json
/// {
///   "schema": 1,
///   "sdk": "swift-6.4.0-RELEASE_wasm-embedded",
///   "islands": [
///     {
///       "name": "chart",
///       "product": "WebUIChartIsland",
///       "artifact": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm",
///       "bytes": 167818,
///       "sha256": "<64 lowercase hex>",
///       "gzip": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm.gz",
///       "gzipBytes": 41234,
///       "gzipSha256": "<64 lowercase hex>",
///       "exports": ["_start", "memory", "webui_dispatch_event", "webui_frame_len",
///                   "webui_frame_ptr", "webui_input_ptr", "webui_render_region"],
///       "sdk": "swift-6.4.0-RELEASE_wasm-embedded",
///       "stripped": true
///     }
///   ]
/// }
/// ```
///
/// `islands` is sorted by `name`, then `product`; `artifact`/`gzip` are package-relative;
/// there are no timestamps and no absolute paths — the artifact is content-addressed, so
/// two runs over unchanged sources produce byte-identical json.
///
/// same constraints as the other cross-build verbs: `--disable-sandbox` (the nested swift
/// build re-enters its own sandbox), an isolated scratch root per sdk (the plugin
/// invocation holds the package `.build` lock, so it must never build into the package's
/// own `.build` root), and the swiftly shim (the Xcode frontend cannot read the wasm sdk's
/// modules). the embedded variant is what keeps an island kb-scale — the full-sdk link of
/// the same sources is ~40× larger — and the leaf the island builds against is
/// deliberately scalar-clean for that stdlib.
@main
struct WebUIIslandPlugin: CommandPlugin {
	func performCommand(
		context: PluginContext,
		arguments: [String]
	) throws {
		var explicitAll = false
		var selections: [(product: String, name: String?)] = []
		var sdkOverride: String?
		var outputOverride: String?
		var noStrip = false
		var iterator = arguments.makeIterator()
		while let flag = iterator.next() {
			switch flag {
			case "--all":
				explicitAll = true
			case "--product":
				guard let value = iterator.next(), !value.isEmpty else {
					throw WebUIIslandError.usage("--product needs a product name")
				}
				let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
				guard !parts[0].isEmpty else {
					throw WebUIIslandError.usage("--product needs a product name, not just '=<name>'")
				}
				selections.append((String(parts[0]), parts.count == 2 ? String(parts[1]) : nil))
			case "--sdk":
				sdkOverride = iterator.next()
			case "--output":
				outputOverride = iterator.next()
			case "--no-strip":
				noStrip = true
			default:
				break
			}
		}

		// artifact contract, part 0 — the graph shape the artifact audits rely on.
		// a deny-list derived from the manifest is worthless if an accidental
		// dependency edge can legitimise the leak, so pin the shape first: shared
		// modules depend only on each other, capability modules are leaves, and a
		// product owns at most one capability. fail before spending a cross-build.
		try auditDependencyGraph(package: context.package)

		let env = ProcessInfo.processInfo.environment
		let swiftBin = Self.swiftBinary(environment: env)
		let sdk = try Self.resolveSDK(sdkOverride, swiftBin: swiftBin)
		let packageDir = context.package.directoryURL.path
		let scratch = packageDir + "/.build/wasm-island-scratch/" + Self.pathComponent(sdk)

		let discovered = Self.islandProducts(in: context.package)
		let runAll = explicitAll || selections.isEmpty
		let products: [String]
		var overrides: [String: String] = [:]
		if runAll {
			products = discovered
			for selection in selections {
				guard discovered.contains(selection.product) else {
					throw WebUIIslandError.usage(
						"--product \(selection.product) is not an island target (found: \(discovered.joined(separator: ", ")))"
					)
				}
				if let name = selection.name { overrides[selection.product] = name }
			}
		} else {
			guard selections.count == 1, let selection = selections.first else {
				throw WebUIIslandError.usage("--product takes exactly one product; pass --all (or no --product) to build every island")
			}
			guard discovered.contains(selection.product) else {
				throw WebUIIslandError.usage(
					"--product \(selection.product) is not an island target (found: \(discovered.joined(separator: ", ")))"
				)
			}
			products = [selection.product]
			if let name = selection.name { overrides[selection.product] = name }
		}
		guard !(products.count > 1 && outputOverride != nil) else {
			throw WebUIIslandError.usage("--output names a single artifact; drop it (or pass one --product) to build several islands")
		}

		guard !products.isEmpty else {
			print("WebUIIsland: no target ends in 'Island' — nothing to build")
			return
		}

		var built: [ManifestEntry] = []
		var failed: [String] = []
		for (index, product) in products.enumerated() {
			let name = overrides[product] ?? Self.capabilityName(for: product)
			print("WebUIIsland: [\(index + 1)/\(products.count)] \(product) (name '\(name)')")
			do {
				built.append(
					try buildOne(
						product: product,
						name: name,
						sdk: sdk,
						swiftBin: swiftBin,
						packageDir: packageDir,
						scratch: scratch,
						context: context,
						noStrip: noStrip,
						destinationOverride: outputOverride
					)
				)
			} catch {
				print("WebUIIsland: \(product) FAILED — \(error)")
				failed.append(product)
			}
		}

		guard failed.isEmpty else {
			print("WebUIIsland: \(failed.count)/\(products.count) island(s) failed (\(failed.sorted().joined(separator: ", "))) — manifest not written")
			throw WebUIIslandError.productsFailed(failed.sorted())
		}

		// an `--all` run is authoritative: it replaces the manifest. a single-product
		// run patches its own entry, so a dev loop on one island never erases the rest.
		guard outputOverride == nil else {
			print("WebUIIsland: --output given — manifest not written (it tracks the canonical .build/out/… artifacts)")
			return
		}
		let manifest = try Self.writeManifest(
			built,
			merge: !runAll,
			packageDir: packageDir,
			sdk: sdk
		)
		let tally = built.map { "\($0.name)=\($0.bytes)B/\($0.gzipBytes)B gz" }.joined(separator: ", ")
		print("WebUIIsland: \(built.count)/\(products.count) island(s) ready with \(sdk) [\(tally)] — manifest \(Self.packageRelative(manifest, packageDir: packageDir))")
	}

	// MARK: - build

	/// one product: cross-build → symbol audit (unstripped) → strip → export audit → gzip.
	/// returns the manifest entry for the artifact that actually ships.
	private func buildOne(
		product: String,
		name: String,
		sdk: String,
		swiftBin: String,
		packageDir: String,
		scratch: String,
		context: PluginContext,
		noStrip: Bool,
		destinationOverride: String?
	) throws -> ManifestEntry {
		let env = ProcessInfo.processInfo.environment

		// the embedded unicode tables are declared as a wasi-scoped linker
		// setting on `WebUIIslandRuntime` (see Package.swift), not passed here:
		// a global `-Xswiftc -lswiftUnicodeDataTables` also lands on the host
		// link of any macro target in the graph (rawdog's RAW_macros), where ld
		// rejects the wasm archive ("not a mach-o file").

		print("WebUIIsland: cross-building '\(product)' with \(sdk) (via \(swiftBin))")
		let build = Process()
		build.executableURL = URL(fileURLWithPath: swiftBin)
		build.arguments = [
			"build",
			"-c", "release",
			"--swift-sdk", sdk,
			"--build-path", scratch,
			"--package-path", packageDir,
			"--product", product,
			"-Xswiftc", "-Osize",
		]
		let pipe = Pipe()
		build.standardOutput = pipe
		build.standardError = pipe
		build.environment = env
		try build.run()
		// drain before waiting: a cold cross-build prints far more than a pipe
		// buffer holds, and `waitUntilExit()` first deadlocks the moment the
		// buffer fills (the child blocks writing, the parent blocks waiting).
		let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
		build.waitUntilExit()
		guard build.terminationStatus == 0 else {
			print(out)
			print("WebUIIsland: cross-build failed (\(build.terminationStatus))")
			Self.printEmbeddedHints(in: out)
			throw WebUIIslandError.buildFailed(build.terminationStatus)
		}

		let builtArtifact = scratch + "/out/Products/Release-webassembly-wasm32/" + product + ".wasm"
		guard FileManager.default.fileExists(atPath: builtArtifact) else {
			print(out)
			print("WebUIIsland: artifact not found at \(builtArtifact)")
			throw WebUIIslandError.artifactMissing(builtArtifact)
		}
		// artifact contract, part 1 — the unstripped artifact still carries its
		// name section, so this is the only moment foreign capability symbols are
		// visible. an island that carries another capability's code is not an
		// island; fail the build rather than ship it.
		try auditSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context)

		let destination = destinationOverride
			?? packageDir + "/.build/out/Products/Release-webassembly-wasm32/" + product + ".wasm"

		// the strip path below hands `WebUIWasmTool` an output beside `destination`, and the
		// tool does not create directories — on a checkout where
		// `.build/out/Products/Release-webassembly-wasm32/` does not exist yet (no artifact
		// has been produced), the write fails and the plugin reports "custom-section strip …
		// failed". `copyFile` creates the directory for the no-strip path; create it here for
		// both, before anything writes.
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: destination).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)

		let tool = try context.tool(named: "WebUIWasmTool")
		if noStrip {
			try Self.copyFile(from: builtArtifact, to: destination)
		} else {
			let stripped = destination + ".stripped"
			let strip = Process()
			strip.executableURL = tool.url
			strip.arguments = ["--strip-input", builtArtifact, "--strip-output", stripped]
			let spipe = Pipe()
			strip.standardOutput = spipe
			strip.standardError = spipe
			try strip.run()
			// drain before waiting — same reason as the cross-build above.
			let sout = String(data: spipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
			strip.waitUntilExit()
			guard strip.terminationStatus == 0, FileManager.default.fileExists(atPath: stripped) else {
				print(sout)
				throw WebUIIslandError.stripFailed
			}
			try Self.copyFile(from: stripped, to: destination)
			if let _ = try? FileManager.default.removeItem(atPath: stripped) {}
		}

		// artifact contract, part 2 — the export surface is the wire contract,
		// checked on the artifact that actually ships (stripping removes the name
		// section, never the export section).
		let exports = try auditExports(artifact: destination, product: product, context: context)

		// pre-gzip: the serving seam (and the embed plugin after it) ships the
		// compressed bytes, so the manifest pins both forms and the digests the
		// content-addressed routes use. one implementation (`WebUIBuild.gzip`),
		// reached through the tool the plugin already runs.
		let gzipPath = destination + ".gz"
		let digest = try Self.gzip(tool: tool.url, source: destination, destination: gzipPath)
		print("WebUIIsland: ready \(product) (name '\(name)') — \(digest.bytes) B\(noStrip ? "" : " stripped") → \(digest.gzipBytes) B gz, sha \(digest.sha256.prefix(12))…, \(exports.count) exports")

		return ManifestEntry(
			name: name,
			product: product,
			artifact: Self.packageRelative(destination, packageDir: packageDir),
			bytes: digest.bytes,
			sha256: digest.sha256,
			gzip: Self.packageRelative(gzipPath, packageDir: packageDir),
			gzipBytes: digest.gzipBytes,
			gzipSha256: digest.gzipSha256,
			exports: exports,
			sdk: sdk,
			stripped: !noStrip
		)
	}

	// MARK: - sdk

	/// the id used when `swift sdk list` reports no embedded sdk. never trusted
	/// blindly: the caller warns, and refuses when the list is readable but lacks it.
	private static let fallbackSDK = "swift-6.4.0-RELEASE_wasm-embedded"

	/// `SWIFT_BIN`, then the swiftly shim, then whatever `swift` resolves to. the same
	/// binary runs the build *and* `sdk list`, so both see one toolchain.
	private static func swiftBinary(environment: [String: String]) -> String {
		if let override = environment["SWIFT_BIN"], !override.isEmpty {
			return override
		}
		let shim = NSString(string: "~/.swiftly/bin/swift").expandingTildeInPath
		if FileManager.default.fileExists(atPath: shim) { return shim }
		return "swift"
	}

	/// highest `*_wasm-embedded` id listed by `swift sdk list`, or the fallback id with a
	/// visible warning. `--sdk` overrides detection entirely (a product may deliberately
	/// build against the full sdk).
	private static func resolveSDK(_ override: String?, swiftBin: String) throws -> String {
		if let override, !override.isEmpty { return override }
		let listed = installedSDKs(swiftBin: swiftBin)
		if let newest = listed.filter({ $0.hasSuffix("_wasm-embedded") }).max(by: { isNewer($1, than: $0) }) {
			return newest
		}
		// a readable list without the fallback is a hard stop: building against an id
		// the toolchain does not have produces a confusing frontend error instead of
		// naming the missing sdk.
		guard listed.isEmpty || listed.contains(fallbackSDK) else {
			throw WebUIIslandError.usage(
				"'\(swiftBin) sdk list' lists no '*_wasm-embedded' sdk (listed: \(listed.joined(separator: ", "))) — install one with 'swift sdk install <artifactbundle>', or pass --sdk <id>"
			)
		}
		print("WebUIIsland: WARNING: no '*_wasm-embedded' sdk in '\(swiftBin) sdk list' (or the listing failed) — falling back to \(fallbackSDK)")
		print("WebUIIsland: WARNING: install the embedded sdk ('swift sdk install <artifact>.artifactbundle') or pass --sdk <id>")
		return fallbackSDK
	}

	/// every id `swift sdk list` printed. a failing invocation yields none, which the
	/// caller treats as "cannot tell" rather than "nothing installed".
	private static func installedSDKs(swiftBin: String) -> [String] {
		guard let listing = try? run(swiftBin, ["sdk", "list"]) else { return [] }
		return listing
			.split(whereSeparator: { $0.isNewline })
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty && !$0.contains(" ") }
	}

	/// version-aware comparison of sdk ids (`swift-6.10…` beats `swift-6.4…`).
	private static func isNewer(_ lhs: String, than rhs: String) -> Bool {
		let left = versionComponents(of: lhs)
		let right = versionComponents(of: rhs)
		for index in 0..<max(left.count, right.count) {
			let l = index < left.count ? left[index] : 0
			let r = index < right.count ? right[index] : 0
			if l != r { return l > r }
		}
		return lhs > rhs
	}

	private static func versionComponents(of sdkID: String) -> [Int] {
		var components: [Int] = []
		var current = ""
		for character in sdkID {
			if character.isNumber {
				current.append(character)
			} else if !current.isEmpty {
				components.append(Int(current) ?? 0)
				current = ""
			}
		}
		if !current.isEmpty { components.append(Int(current) ?? 0) }
		return components
	}

	private static func pathComponent(_ sdk: String) -> String {
		sdk.map { $0 == "/" || $0 == " " ? "_" : String($0) }.joined()
	}

	// MARK: - manifest

	private static let manifestSchema = 1

	private struct ManifestEntry {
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

	/// `.build/wasm-islands/IslandsManifest.json`. `merge` keeps the entries of products
	/// this run did not build (a single-product dev loop); an `--all` run replaces the
	/// set, so a removed island leaves no stale entry. both shapes sort by `name`, so
	/// the same inputs produce the same bytes.
	private static func writeManifest(
		_ entries: [ManifestEntry],
		merge: Bool,
		packageDir: String,
		sdk: String
	) throws -> String {
		let path = packageDir + "/.build/wasm-islands/IslandsManifest.json"
		var islands: [[String: Any]] = []
		if merge, let data = FileManager.default.contents(atPath: path) {
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
			let existing = root?["islands"] as? [[String: Any]] ?? []
			let replaced = Set(entries.map(\.product))
			islands = existing.filter { entry in
				guard let product = entry["product"] as? String else { return false }
				return !replaced.contains(product)
			}
		}
		islands.append(contentsOf: entries.map(\.json))
		islands.sort { left, right in
			let leftName = left["name"] as? String ?? ""
			let rightName = right["name"] as? String ?? ""
			if leftName != rightName { return leftName < rightName }
			return (left["product"] as? String ?? "") < (right["product"] as? String ?? "")
		}
		let root: [String: Any] = [
			"schema": manifestSchema,
			"sdk": sdk,
			"islands": islands,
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

	private static func packageRelative(_ path: String, packageDir: String) -> String {
		let root = packageDir.hasSuffix("/") ? packageDir : packageDir + "/"
		return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
	}

	/// `WebUIWidthProbeIsland` → `width-probe`. the wire is locked at 5 exports, so the
	/// plugin cannot read `Island.name` out of a binary; the product name is the only
	/// stable input. `--product X=name` overrides it.
	private static func capabilityName(for product: String) -> String {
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

	// MARK: - gzip

	/// run the tool's gzip mode and read back the digests it printed. the tool owns the
	/// hasher (`RAW_sha256`) and the compressor (`WebUIBuild.gzip`), so the plugin never
	/// grows a second implementation of either.
	private static func gzip(
		tool: URL,
		source: String,
		destination: String
	) throws -> (bytes: Int, sha256: String, gzipBytes: Int, gzipSha256: String) {
		let process = Process()
		process.executableURL = tool
		process.arguments = ["--gzip-input", source, "--gzip-output", destination]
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

	// MARK: - embedded diagnostics
	//
	// a failed cross-build prints the compiler's own errors, then a hint for every
	// embedded-sdk signature that actually matched — never a generic "not
	// embedded-clean" line. the patterns are the compiler's diagnostic text
	// (`swift-frontend`'s own strings for the semantic ones, measured output for the
	// stdlib ones), so a hint fires only when its cause is present.

	private struct EmbeddedHint {
		let needs: [String]
		let fix: String
	}

	private static let embeddedHints: [EmbeddedHint] = [
		EmbeddedHint(
			needs: ["dynamic cast"],
			fix: "`as?`/`as!` needs runtime casting metadata embedded Swift does not ship — dispatch statically (a protocol requirement, or a `#if hasFeature(Embedded)` fallback) instead of casting."
		),
		EmbeddedHint(
			needs: ["key path"],
			fix: "key path literals are unavailable — write the closure: `map(\\.field)` → `map { $0.field }`, `sorted(by: \\.x)` → `sorted { $0.x < $1.x }`."
		),
		EmbeddedHint(
			needs: ["cannot use generic", "Embedded Swift"],
			fix: "a generic cannot be specialized through an existential here — take the concrete type, or keep the `[any …]` overload host-only behind `#if !hasFeature(Embedded)`."
		),
		EmbeddedHint(
			needs: ["has no member 'firstRange'"],
			fix: "embedded `String` has no `firstRange(of:)` — scan `utf8` (or compare scalars) instead; the island leaf is scalar-clean on purpose."
		),
		EmbeddedHint(
			needs: ["has no member 'contains'"],
			fix: "embedded `String` has no `contains(_:)` taking a string — search `utf8` for the byte sequence, or use `contains(where:)` over elements."
		),
		EmbeddedHint(
			needs: ["expected argument type 'String.Element'"],
			fix: "`String.contains(_:)` only takes a `Character` here, not a `String` — pass `\"x\"` as a `Character` or scan `utf8` for a multi-byte needle."
		),
		EmbeddedHint(
			needs: ["unavailable in embedded Swift"],
			fix: "that stdlib symbol is marked `@_unavailableInEmbedded` (`Codable`/`Decodable`/`Encodable`, `String(describing:)`, reflection) — use `@IslandPayload` with `IslandWriter`/`IslandReader` for payloads, hand-written formatting for strings, and `#if !hasFeature(Embedded)` around host-only conformances."
		),
		EmbeddedHint(
			needs: ["untyped throws performs heap allocation"],
			fix: "untyped `throws` boxes `any Error` on every throw — use typed throws (`throws(MyError)`) or return a result value across the island boundary."
		),
	]

	/// print one hint per matched signature, quoting the compiler's own `file:line:col`
	/// line so the fix points at the code the compiler named.
	private static func printEmbeddedHints(in output: String) {
		let lines = output.split(whereSeparator: { $0.isNewline }).map(String.init)
		let errors = lines.filter { $0.contains("error:") }
		var printed = 0
		for hint in embeddedHints {
			guard let line = errors.first(where: { candidate in
				hint.needs.allSatisfy { candidate.contains($0) }
			}) else { continue }
			print("WebUIIsland: hint — \(line.trimmingCharacters(in: .whitespaces))")
			print("WebUIIsland:   fix: \(hint.fix)")
			printed += 1
		}
		if printed > 0 {
			print("WebUIIsland: \(printed) embedded-swift hint(s); the island leaf (`WebUIMarkup`/`WebUIIslandWire`) is the reference for what compiles there")
		}
	}

	// MARK: - artifact contract
	//
	// "island" is a build property, not a naming convention. the artifact may
	// define only its own capability's code plus the shared wire/runtime/leaf,
	// and it may export only the wire's entry points plus what its own sources
	// declare. both expectations are derived from the manifest and the sources —
	// no per-product allowlist to maintain — so a new capability is covered the
	// moment it exists, and a leaked one fails the build that produced it.

	/// every target whose name ends in `Island` and that builds an executable —
	/// the same filter the graph audit uses, plus the kind a buildable product needs.
	private static func islandProducts(in package: Package) -> [String] {
		package.targets
			.filter { $0.name.hasSuffix("Island") }
			.filter { target in
				guard let source = target as? SwiftSourceModuleTarget else { return false }
				return source.kind == .executable
			}
			.map(\.name)
			.sorted()
	}

	private func auditSymbols(
		artifact: String,
		product: String,
		swiftBin: String,
		context: PluginContext
	) throws {
		let forbidden = Self.foreignCapabilityModules(product: product, package: context.package)
		guard !forbidden.isEmpty else {
			print("WebUIIsland: symbol audit: single island product, nothing foreign to check")
			return
		}
		guard let nm = Self.llvmNM(swiftBin: swiftBin) else {
			print("WebUIIsland: symbol audit SKIPPED (no llvm-nm; set WEBUI_LLVM_NM)")
			return
		}
		let listing = try Self.run(nm, ["--defined-only", artifact])
		var defined = 0
		var foreign: [(module: String, symbol: String)] = []
		for line in listing.split(separator: "\n") {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			defined += 1
			let symbol = String(parts[2])
			guard let module = Self.moduleName(of: symbol), forbidden.contains(module) else { continue }
			foreign.append((module, symbol))
		}
		guard foreign.isEmpty else {
			for entry in foreign.prefix(8) {
				print("  foreign: \(entry.module)  \(entry.symbol)")
			}
			let modules = Set(foreign.map(\.module)).sorted()
			print("WebUIIsland: symbol audit FAILED — '\(product)' carries \(foreign.count) symbol(s) from \(modules)")
			throw WebUIIslandError.artifactViolation("\(product) carries foreign capability symbols: \(modules)")
		}
		print("WebUIIsland: symbol audit: \(defined) defined, 0 foreign (forbidden: \(forbidden.sorted()))")
	}

	/// the wire's canonical entry points. the gate ships with the framework, so it
	/// carries them; in-package it also cross-checks the runtime's `@_expose` set
	/// against this list, so the two can never drift apart silently.
	///
	/// five symbols, one set, no per-product branching: `webui_dispatch_event`
	/// is exported by every artifact and returns `0` on a static island (no
	/// reducer installed), which the engine treats exactly like a missing
	/// export. the alternative — a per-product export surface — would put a
	/// static artifact one symbol away from an interactive one for no benefit.
	private static let standardExports: Set<String> = [
		"webui_input_ptr", "webui_frame_ptr", "webui_frame_len", "webui_render_region",
		"webui_dispatch_event",
	]

	/// returns the artifact's full export surface, sorted — the manifest's `exports`.
	private func auditExports(
		artifact: String,
		product: String,
		context: PluginContext
	) throws -> [String] {
		let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: artifact)))
		let exported = Set(try Self.exportNames(bytes))
		let runtimeExposed = Set(Self.exposedNames(in: context.package, target: "WebUIIslandRuntime"))
		if !runtimeExposed.isEmpty, runtimeExposed != Self.standardExports {
			let drift = runtimeExposed.symmetricDifference(Self.standardExports).sorted()
			print("WebUIIsland: export audit: wire contract drifted \(drift)")
			throw WebUIIslandError.artifactViolation("WebUIIslandRuntime exports \(drift) beyond the canonical wire set")
		}
		let declared = Self.standardExports.union(Self.exposedNames(in: context.package, target: product))
		// wasm always exports memory, and a wasi command module exports _start;
		// everything else must be declared in source.
		let baseline: Set<String> = ["memory", "_start"]
		let missing = declared.subtracting(exported).sorted()
		let undeclared = exported.subtracting(declared).subtracting(baseline).sorted()
		guard missing.isEmpty, undeclared.isEmpty else {
			if !missing.isEmpty { print("WebUIIsland: export audit: missing \(missing)") }
			if !undeclared.isEmpty { print("WebUIIsland: export audit: undeclared \(undeclared)") }
			throw WebUIIslandError.artifactViolation("export surface of \(product) does not match its declarations")
		}
		print("WebUIIsland: export audit: \(exported.count) exports (\(exported.sorted().joined(separator: ", ")))")
		return exported.sorted()
	}

	/// the shared layer every island links. nothing here may depend on a capability.
	private static let sharedModules: Set<String> = [
		"WebUISharedCore", "WebUIMarkup", "WebUIIslandWire", "WebUIIslandWireRAW", "WebUIIslandRuntime",
		// `@IslandPayload`'s implementation target: a compile-time plugin, not a
		// capability. it contributes no symbol to any artifact, and without this
		// entry the graph rule below reads `WebUIIslandWire` as depending on a
		// capability module.
		"WebUIDesignSystemMacros",
	]

	/// graph rules, checked before any build:
	///   r1  a capability module is a leaf — it depends only on the shared layer
	///   r2  an island product owns at most one capability module
	///   r3  a shared module never depends on a capability module
	/// without these, the symbol audit's "foreign" set is self-referential: an
	/// accidental edge would move the leaked module into the product's own closure
	/// and the gate would call the leak legitimate.
	private func auditDependencyGraph(package: Package) throws {
		var byName: [String: Target] = [:]
		for target in package.targets { byName[target.name] = target }
		let products = package.targets.filter { $0.name.hasSuffix("Island") }
		guard !products.isEmpty else { return }

		var capability: Set<String> = []
		for product in products {
			capability.formUnion(Self.closure(of: product.name, in: byName).subtracting(Self.sharedModules))
		}
		capability.subtract(Set(products.map(\.name)))

		for shared in Self.sharedModules.sorted() {
			guard let target = byName[shared] else { continue }
			for dependency in target.dependencies {
				guard case .target(let dependency) = dependency, capability.contains(dependency.name) else { continue }
				throw WebUIIslandError.artifactViolation(
					"shared module \(shared) depends on capability module \(dependency.name) — the shared layer is capability-free"
				)
			}
		}

		for name in capability.sorted() {
			guard let target = byName[name] else { continue }
			for dependency in target.dependencies {
				guard case .target(let dependency) = dependency,
				      capability.contains(dependency.name), dependency.name != name
				else { continue }
				throw WebUIIslandError.artifactViolation(
					"capability module \(name) depends on capability module \(dependency.name) — capability modules are leaves"
				)
			}
		}

		for product in products {
			let owned = product.dependencies.compactMap { dependency -> String? in
				guard case .target(let target) = dependency, capability.contains(target.name) else { return nil }
				return target.name
			}
			guard owned.count <= 1 else {
				throw WebUIIslandError.artifactViolation(
					"\(product.name) owns \(owned.count) capability modules (\(owned.sorted())) — a product is one capability"
				)
			}
		}
	}

	private static func closure(of name: String, in byName: [String: Target]) -> Set<String> {
		var seen: Set<String> = []
		var stack = [name]
		while let current = stack.popLast() {
			guard seen.insert(current).inserted, let target = byName[current] else { continue }
			for dependency in target.dependencies {
				if case .target(let target) = dependency { stack.append(target.name) }
			}
		}
		return seen
	}

	/// capability modules another island product reaches but this one does not.
	/// the shared wire/runtime/leaf are never foreign, and neither is anything in
	/// this product's own closure (two fixtures sharing a helper is not a leak).
	private static func foreignCapabilityModules(product: String, package: Package) -> Set<String> {
		var byName: [String: Target] = [:]
		for target in package.targets { byName[target.name] = target }
		let own = closure(of: product, in: byName)
		var foreign: Set<String> = []
		for target in package.targets
		where target.name.hasSuffix("Island") && target.name != product {
			foreign.formUnion(closure(of: target.name, in: byName).subtracting(sharedModules).subtracting(own))
		}
		return foreign
	}

	private static func exposedNames(in package: Package, target name: String) -> [String] {
		guard let target = package.targets.first(where: { $0.name == name }) as? SwiftSourceModuleTarget else {
			return []
		}
		var names: [String] = []
		for file in target.sourceFiles where file.path.string.hasSuffix(".swift") {
			guard let text = try? String(contentsOfFile: file.path.string, encoding: .utf8) else { continue }
			var remainder = Substring(text)
			while let marker = remainder.range(of: "@_expose(wasm,") {
				remainder = remainder[marker.upperBound...]
				guard let open = remainder.firstIndex(of: "\""),
				      let close = remainder[remainder.index(after: open)...].firstIndex(of: "\"")
				else { break }
				names.append(String(remainder[remainder.index(after: open)..<close]))
				remainder = remainder[close...]
			}
		}
		return names
	}

	/// module name out of a swift symbol ($e15WebUIIslandWire… / $s15WebUIIslandWire…):
	/// skip the mangling prefix letters, read the length, take that many characters.
	private static func moduleName(of symbol: String) -> String? {
		guard let dollar = symbol.firstIndex(of: "$") else { return nil }
		var rest = symbol[symbol.index(after: dollar)...]
		while let character = rest.first, character.isLetter { rest = rest.dropFirst() }
		var digits = ""
		while let character = rest.first, character.isNumber {
			digits.append(character)
			rest = rest.dropFirst()
		}
		guard let length = Int(digits), length > 0,
		      let end = rest.index(rest.startIndex, offsetBy: length, limitedBy: rest.endIndex)
		else { return nil }
		return String(rest[rest.startIndex..<end])
	}

	/// wasm export section (id 7): count, then (name, kind, index) triples.
	private static func exportNames(_ bytes: [UInt8]) throws -> [String] {
		guard bytes.count > 8, bytes[0] == 0x00, bytes[1] == 0x61, bytes[2] == 0x73, bytes[3] == 0x6d else {
			throw WebUIIslandError.artifactViolation("not a wasm binary")
		}
		var cursor = 8
		func byte() -> UInt8 { defer { cursor += 1 }; return bytes[cursor] }
		func leb() -> Int {
			var result = 0
			var shift = 0
			while true {
				let chunk = byte()
				result |= Int(chunk & 0x7f) << shift
				if chunk & 0x80 == 0 { return result }
				shift += 7
			}
		}
		while cursor < bytes.count {
			let section = byte()
			let size = leb()
			let end = cursor + size
			guard section == 7 else {
				cursor = end
				continue
			}
			var names: [String] = []
			for _ in 0..<leb() {
				let length = leb()
				names.append(String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self))
				cursor += length
				_ = byte()  // kind
				_ = leb()   // index
			}
			return names
		}
		return []
	}

	private static func llvmNM(swiftBin: String) -> String? {
		let environment = ProcessInfo.processInfo.environment
		var candidates: [String] = []
		if let override = environment["WEBUI_LLVM_NM"], !override.isEmpty { candidates.append(override) }
		candidates.append((swiftBin as NSString).deletingLastPathComponent + "/llvm-nm")
		for probe in [
			(executable: "/usr/bin/which", arguments: ["llvm-nm"]),
			(executable: "/usr/bin/xcrun", arguments: ["--find", "llvm-nm"]),
		] {
			guard let found = try? run(probe.executable, probe.arguments) else { continue }
			let trimmed = found.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { candidates.append(trimmed) }
		}
		let toolchains = (environment["HOME"] ?? "") + "/Library/Developer/Toolchains"
		for entry in (try? FileManager.default.contentsOfDirectory(atPath: toolchains)) ?? [] {
			candidates.append(toolchains + "/" + entry + "/usr/bin/llvm-nm")
		}
		return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
	}

	private static func run(_ executable: String, _ arguments: [String]) throws -> String {
		guard FileManager.default.isExecutableFile(atPath: executable) else { return "" }
		let process = Process()
		process.executableURL = URL(fileURLWithPath: executable)
		process.arguments = arguments
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		// drain before waiting — `llvm-nm --defined-only` on the counter island
		// prints 70,296 bytes, past the 64 KiB pipe buffer, so waiting first
		// deadlocks the audit (the child blocks writing, this process blocks on
		// `waitUntilExit`).
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return String(data: data, encoding: .utf8) ?? ""
	}


	private static func copyFile(from: String, to: String) throws {
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: to).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		if FileManager.default.fileExists(atPath: to) {
			try FileManager.default.removeItem(atPath: to)
		}
		try FileManager.default.copyItem(atPath: from, toPath: to)
	}
}

enum WebUIIslandError: Error, CustomStringConvertible {
	case usage(String)
	case buildFailed(Int32)
	case artifactMissing(String)
	case stripFailed
	case gzipFailed(String)
	case manifestFailed(String)
	case productsFailed([String])
	case artifactViolation(String)
	var description: String {
		switch self {
		case .usage(let reason): return "wasm-island: \(reason)"
		case .buildFailed(let code): return "wasm island cross-build failed with exit \(code)"
		case .artifactMissing(let path): return "built island artifact missing at \(path)"
		case .stripFailed: return "custom-section strip of the island artifact failed"
		case .gzipFailed(let path): return "gzip of the island artifact failed at \(path)"
		case .manifestFailed(let reason): return "islands manifest: \(reason)"
		case .productsFailed(let products): return "island build failed for \(products.joined(separator: ", "))"
		case .artifactViolation(let reason): return "island artifact contract violated: \(reason)"
		}
	}
}
