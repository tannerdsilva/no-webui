import Foundation
import PackagePlugin

extension WebUIIslandPlugin {
	// MARK: - build

	/// what one built product contributes to the manifest: a standalone island entry
	/// or a bundle entry.
	enum BuiltEntry {
		case island(ManifestEntry)
		case bundle(BundleEntry)
	}

	/// one product: cross-build → symbol audit (unstripped) → strip → export audit → gzip.
	/// returns the manifest entry for the artifact that actually ships.
	func buildOne(
		product: String,
		name: String,
		nameOverride: String?,
		isBundle: Bool,
		sdk: String,
		swiftBin: String,
		packageDir: String,
		scratchBase: String,
		context: PluginContext,
		noStrip: Bool,
		destinationOverride: String?,
		shared: Set<String>,
		unicodeFree: Bool
	) throws -> BuiltEntry {
		let env = ProcessInfo.processInfo.environment

		// the grant first: it decides both the build flags and the audit. an island
		// declares its own; a bundle gets the union over its closure's declarations.
		let capabilities: Set<String>
		if isBundle {
			capabilities = try bundleUnionGrant(product: product, package: context.package, shared: shared)
		} else {
			capabilities = try declaredCapabilities(product: product, package: context.package)
		}
		// the name audit runs before the cross-build: the manifest's member list is
		// the bundle's declared islands list (`auditIslandNames`), so an unreadable
		// name or a duplicate fails here instead of after minutes of compilation.
		let members = isBundle
			? try auditIslandNames(product: product, package: context.package)
			: []
		// the per-island name check (C5-A) runs beside the bundle name audit and
		// before the cross-build: the effective manifest name — the
		// `--product X=<name>` override when given, else the derived capability
		// name — must equal an `Island.name` declared in the product's closure. a
		// bundle keeps NO agreement rule: its members are auditIslandNames'
		// literals and its manifest name is the product-derived route name.
		if !isBundle {
			try auditIslandManifestName(
				product: product,
				manifestName: name,
				nameOverride: nameOverride,
				package: context.package
			)
		}
		// a capability product compiles the client ABI, so it builds in its own
		// scratch root — a `-D` flag that flips per product would otherwise
		// invalidate every other island's incremental state on each run. a
		// `.worker` grant adds a second define, hence a third root; a bundle
		// always builds in `bundle` (its `-DWEBUI_BUNDLE` define is its own shape).
		let shape: String
		if isBundle {
			shape = "bundle"
		} else {
			shape = capabilities.isEmpty ? "plain" : (capabilities.contains("worker") ? "abi-worker" : "abi")
		}
		// an opted-in product compiles `-DWEBUI_UNICODE_FREE`, so it builds in a
		// shape of its own (`plain-unicode-free`, `bundle-unicode-free`, …): a `-D`
		// define that flips per product would otherwise invalidate every other
		// product's incremental state on each alternating run.
		//
		// `--no-strip` compiles `-DWEBUI_FAULT_INJECTION` (the `.trap` doors the
		// a11y audit symbolizes), so it takes a shape of its own too: a stripped
		// release build and an unstripped one must never share incremental state.
		let shapeSuffix = (unicodeFree ? "-unicode-free" : "") + (noStrip ? "-fault-injection" : "")
		let scratch = scratchBase + "/" + shape + shapeSuffix

		// the embedded unicode tables are declared as a wasi-scoped linker
		// setting on `WebUIClientRuntime` (see Package.swift), not passed here:
		// a global `-Xswiftc -lswiftUnicodeDataTables` also lands on the host
		// link of any macro target in the graph (rawdog's RAW_macros), where ld
		// rejects the wasm archive ("not a mach-o file"). the same is true of
		// `swift_ConcurrencyDefaultExecutor`, which is why both are target
		// settings rather than flags here.
		//
		// the 64 MiB wasm linear-memory maximum takes the same target-scoped
		// route: a global `-Xlinker --max-memory=67108864` reaches the host
		// macro/tool links in the graph too (ld64: "unknown options"), so the
		// flag rides a `--toolset` JSON, which SwiftPM merges into the target
		// platform's toolset only (the wasm link). wasm-ld then records the
		// memory section maximum as 1024 pages (67,108,864 B), matching the
		// host's ISLAND_MEMORY_CEILING and MemoryAllocator.maxBytes.
		let toolsetPath = scratchBase + "/memory-toolset.json"
		let toolsetJSON = "{\"schemaVersion\":\"1.0\",\"swiftCompiler\":{\"extraCLIOptions\":[\"-Xlinker\",\"--max-memory=67108864\"]}}\n"
		try FileManager.default.createDirectory(atPath: scratchBase, withIntermediateDirectories: true)
		try toolsetJSON.write(toFile: toolsetPath, atomically: true, encoding: .utf8)

		let grantLabel = capabilities.isEmpty ? "" : " [capabilities: \(capabilities.sorted().joined(separator: ","))]"
		print("WebUIIsland: cross-building '\(product)' with \(sdk) (via \(swiftBin))\(isBundle ? " [bundle]" : "")\(unicodeFree ? " [unicode-free]" : "")\(grantLabel)")
		let build = Process()
		build.executableURL = URL(fileURLWithPath: swiftBin)
		// the codegen flags ride on `-Xswiftc` so they reach every swiftc job of
		// the wasm cross-build (the same mechanism as `-Osize`; the host macro/tool
		// links in the graph also see them, which is harmless for a SIL/codegen
		// heuristic and costs one host rebuild per fresh scratch root).
		// `-sil-inline-caller-benefit-reduction-factor` is the SIL inliner's
		// caller-benefit divisor: the default is 2, and 4 means less aggressive
		// inlining under `-Osize` (more calls, fewer inlined callee bodies).
		// measured on swift 6.4.4 (run C3-A, separate-arg spelling only): WidthProbe
		// 312,721 -> 310,522 B, Chart 656,804 -> 649,167 B, exports/imports and
		// the lean-symbol audit unchanged; CMO and the wasm-ld linker knobs
		// measured 0 B. the optimum is toolchain-version-specific — re-measure the
		// shootout on a toolchain bump.
		var buildArguments = [
			"build",
			"-c", "release",
			"--swift-sdk", sdk,
			"--build-path", scratch,
			"--package-path", packageDir,
			"--product", product,
			"-Xswiftc", "-Osize",
			"-Xswiftc", "-Xfrontend",
			"-Xswiftc", "-sil-inline-caller-benefit-reduction-factor",
			"-Xswiftc", "-Xfrontend",
			"-Xswiftc", "4",
			// the wasm linear-memory maximum (64 MiB = 1024 pages): the
			// target-platform toolset carries `-Xlinker --max-memory=67108864`
			// to the wasm link only, never to the host macro/tool links.
			"--toolset", toolsetPath,
		]
		// a bundle compiles its raw-envelope render door and `webui_bundle_info`
		// behind WEBUI_BUNDLE, and its member code behind the union grant's ABI
		// flags — the same two gates a capability island uses.
		if isBundle {
			buildArguments += ["-Xswiftc", "-DWEBUI_BUNDLE"]
		}
		// the client ABI is compiled only for a product that declares a
		// capability: `IslandEntry` guards its exports on this flag, and an
		// ordinary island must not carry the allocator/pump code. the generic
		// worker entry is a second gate — only a `.worker` grant compiles
		// `webui_worker_exec`.
		if !capabilities.isEmpty {
			buildArguments += ["-Xswiftc", "-DWEBUI_CLIENT_ABI"]
		}
		if capabilities.contains("worker") {
			buildArguments += ["-Xswiftc", "-DWEBUI_CLIENT_WORKER"]
		}
		// the unicode-free contract's define (C1-C): a hook for future `#if`
		// fences; no source keys on it today. the audit below is the enforcement.
		if unicodeFree {
			buildArguments += ["-Xswiftc", "-DWEBUI_UNICODE_FREE"]
		}
		// `--no-strip` keeps the fault-injection `.trap` doors compiled in: the
		// a11y audit symbolizes a real trap instruction from the artifact's name
		// section, and a stripped release build ships no trap door at all.
		if noStrip {
			buildArguments += ["-Xswiftc", "-DWEBUI_FAULT_INJECTION"]
		}
		build.arguments = buildArguments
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
		try auditSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, shared: shared)
		// artifact contract, part 1b — no host-only wire symbol may appear in an
		// island, and an opted-in product (C1-C) must link zero unicode-table
		// symbols: the lean-symbol audit applies the conditional
		// `unicode-table` rule when `unicodeFree` is true (C1-D). also reads
		// the unstripped artifact's name section: an enforced prefix hit fails
		// this product, a deferred hit prints pending.
		try auditLeanSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, unicodeFree: unicodeFree)

		let destination = destinationOverride
			?? packageDir + "/.build/out/Products/Release-webassembly-wasm32/" + product + ".wasm"

		// the strip path below hands `WebUITool wasm` an output beside `destination`, and the
		// tool does not create directories — on a checkout where
		// `.build/out/Products/Release-webassembly-wasm32/` does not exist yet (no artifact
		// has been produced), the write fails and the plugin reports "custom-section strip …
		// failed". `copyFile` creates the directory for the no-strip path; create it here for
		// both, before anything writes.
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: destination).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)

		let tool = try context.tool(named: "WebUITool")
		if noStrip {
			try Self.copyFile(from: builtArtifact, to: destination)
		} else {
			let stripped = destination + ".stripped"
			let strip = Process()
			strip.executableURL = tool.url
			strip.arguments = ["wasm", "--strip-input", builtArtifact, "--strip-output", stripped]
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

		// artifact contract, part 2 — every `webui_*` import must be covered by
		// the product's declared capabilities, and declared in the catalog. the
		// import section survives stripping, so this reads the shipped bytes.
		let hostImports = try auditImports(
			artifact: destination,
			product: product,
			capabilities: capabilities,
			context: context
		)

		// artifact contract, part 3 — the export surface is the wire contract,
		// checked on the artifact that actually ships (stripping removes the name
		// section, never the export section).
		let exports = try auditExports(
			artifact: destination,
			product: product,
			capabilities: capabilities,
			isBundle: isBundle,
			context: context,
			shared: shared
		)

		// pre-gzip: the serving seam (and the embed plugin after it) ships the
		// compressed bytes, so the manifest pins both forms and the digests the
		// content-addressed routes use. one implementation (`WebUIBuild.gzip`),
		// reached through the tool the plugin already runs.
		let gzipPath = destination + ".gz"
		let digest = try Self.gzip(tool: tool.url, source: destination, destination: gzipPath)
		print("WebUIIsland: ready \(product)\(isBundle ? " [bundle]" : "") (name '\(name)') — \(digest.bytes) B\(noStrip ? "" : " stripped") → \(digest.gzipBytes) B gz, sha \(digest.sha256.prefix(12))…, \(exports.count) exports, \(hostImports.count) host imports")

		if isBundle {
			return .bundle(BundleEntry(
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
				stripped: !noStrip,
				members: members
			))
		}
		return .island(ManifestEntry(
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
		))
	}

	// MARK: - sdk

	/// the id used when `swift sdk list` reports no embedded sdk. never trusted
	/// blindly: the caller warns, and refuses when the list is readable but lacks it.
	private static let fallbackSDK = "swift-6.4.0-RELEASE_wasm-embedded"

	/// `SWIFT_BIN`, then the swiftly shim, then whatever `swift` resolves to. the same
	/// binary runs the build *and* `sdk list`, so both see one toolchain.
	static func swiftBinary(environment: [String: String]) -> String {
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
	static func resolveSDK(_ override: String?, swiftBin: String) throws -> String {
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
	static func installedSDKs(swiftBin: String) -> [String] {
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

	static func versionComponents(of sdkID: String) -> [Int] {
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

	static func pathComponent(_ sdk: String) -> String {
		sdk.map { $0 == "/" || $0 == " " ? "_" : String($0) }.joined()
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
			print("WebUIIsland: \(printed) embedded-swift hint(s); the island leaf (`WebUIWire`) is the reference for what compiles there")
		}
	}

	// MARK: - the per-island name check (C5-A)

	/// one top-level type body's name-bearing `static let` declarations. the four
	/// interactive islands declare `static var name: String { X.handle.name }`; the
	/// `X` type declares `static let handle = IslandHandle(name: islandName, …)`
	/// and `static let islandName = "…"`. this table lets the per-island name check
	/// read the declared literal through that one indirection instead of guessing
	/// at a computed property.
	struct IslandNameScope {
		/// `static let <ident> = "…"` — the literal and where it is spelled.
		var constants: [String: (value: String, path: String, line: Int)] = [:]
		/// `static let handle = IslandHandle(name: <arg>` — the `name:` argument
		/// token (a string literal or an identifier naming a constant above).
		var handle: (argument: String, path: String, line: Int)? = nil
	}

	/// the resolved literal behind a computed `static var name`.
	struct ComputedIslandName {
		let value: String
		let expression: String
		let owner: String
		let constant: String
		let path: String
		let line: Int
	}

	/// the interior of a simple `"…"` literal (no escapes), or nil for a string
	/// the scan cannot read verbatim.
	private static func unquotedName(_ literal: String) -> String? {
		guard literal.count >= 2, literal.hasPrefix("\""), literal.hasSuffix("\"") else { return nil }
		let interior = String(literal.dropFirst().dropLast())
		guard !interior.contains("\\") else { return nil }
		return interior
	}

	/// every top-level type body's `static let` string constants and
	/// `IslandHandle(name: …)` argument in one file, keyed by type name. reuses the
	/// conformer scan's declaration walker (masked comments/strings, brace depth),
	/// so a nested, commented or string-embedded declaration is never read.
	static func nameScopes(in text: String, path: String) -> [String: IslandNameScope] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var scopes: [String: IslandNameScope] = [:]
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      )
			else {
				index += 1
				continue
			}
			var scope = scopes[parsed.typeName] ?? IslandNameScope()
			let bodyDepth = tokens[parsed.bodyOpenIndex].depth + 1
			var j = parsed.bodyOpenIndex + 1
			while j < parsed.bodyCloseIndex {
				let t = tokens[j]
				guard t.depth == bodyDepth, !t.isString, t.text == "static",
				      j + 4 < parsed.bodyCloseIndex,
				      !tokens[j + 1].isString, tokens[j + 1].text == "let",
				      !tokens[j + 2].isString,
				      !tokens[j + 3].isString, tokens[j + 3].text == "="
				else {
					j += 1
					continue
				}
				let identifier = tokens[j + 2].text
				let value = tokens[j + 4]
				if value.isString {
					if let literal = unquotedName(value.text) {
						scope.constants[identifier] = (literal, path, value.line)
					}
				} else if value.text == "IslandHandle",
				          j + 8 < parsed.bodyCloseIndex,
				          tokens[j + 5].text == "(",
				          tokens[j + 6].text == "name",
				          tokens[j + 7].text == ":"
				{
					let argument = tokens[j + 8]
					scope.handle = (argument.text, path, argument.line)
				}
				j += 1
			}
			scopes[parsed.typeName] = scope
			index = parsed.bodyCloseIndex + 1
		}
		return scopes
	}

	static func mergeNameScopes(
		_ scopes: [String: IslandNameScope],
		into merged: inout [String: IslandNameScope]
	) {
		for type in scopes.keys.sorted() {
			guard let scope = scopes[type] else { continue }
			var existing = merged[type] ?? IslandNameScope()
			for constant in scope.constants.keys.sorted() where existing.constants[constant] == nil {
				existing.constants[constant] = scope.constants[constant]
			}
			if existing.handle == nil { existing.handle = scope.handle }
			merged[type] = existing
		}
	}

	/// the declared name of a conformer whose `static var name` is the documented
	/// `IslandHandle` indirection: `static var name: String { X.handle.name }`
	/// resolves through `X.handle = IslandHandle(name: <constant or literal>)` to
	/// the `static let` literal in the same type's body. nil for any other
	/// computed expression (refused, never guessed).
	static func resolveComputedIslandName(
		_ conformer: IslandConformer,
		scopes: [String: IslandNameScope]
	) -> ComputedIslandName? {
		guard let expression = conformer.computedName, expression.count >= 5 else { return nil }
		let count = expression.count
		guard expression[count - 4] == ".", expression[count - 3] == "handle",
		      expression[count - 2] == ".", expression[count - 1] == "name"
		else { return nil }
		let owner = expression[count - 5]
		guard !owner.isEmpty, owner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
		      let scope = scopes[owner], let handle = scope.handle
		else { return nil }
		if handle.argument.hasPrefix("\"") {
			guard let literal = unquotedName(handle.argument) else { return nil }
			return ComputedIslandName(
				value: literal,
				expression: expression.joined(),
				owner: owner,
				constant: "handle.name",
				path: handle.path,
				line: handle.line
			)
		}
		guard let constant = scope.constants[handle.argument] else { return nil }
		return ComputedIslandName(
			value: constant.value,
			expression: expression.joined(),
			owner: owner,
			constant: handle.argument,
			path: constant.path,
			line: constant.line
		)
	}

	/// the per-island name check (C5-A): a non-bundle product's effective manifest
	/// name — the `--product X=<name>` override when given, else the name derived
	/// from the product — must equal an `Island.name` declared in the product's
	/// dependency closure. source-only, so it runs before the cross-build. the
	/// closure may declare several conformers (counter/validate/width-probe share
	/// `WebUIIslandFixtures`), so the rule is "some `Island`/`InteractiveIsland`
	/// conformer in the closure declares the effective name". a computed or missing
	/// name is refused the same way the bundle name audit refuses it, except the
	/// readable `IslandHandle` indirection (``resolveComputedIslandName``). a bundle
	/// product is never passed here: a bundle has no agreement rule.
	private func auditIslandManifestName(
		product: String,
		manifestName: String,
		nameOverride: String?,
		package: Package
	) throws {
		let nameSource = nameOverride == nil
			? "derived from the product name"
			: "--product \(product)=\(manifestName) override"
		guard let target = Self.rootTarget(named: product, in: package) else { return }
		var conformers: [IslandConformer] = []
		var scopes: [String: IslandNameScope] = [:]
		for module in Self.moduleClosure(of: target).sorted() {
			guard let moduleTarget = Self.sourceTarget(named: module, in: package) else { continue }
			for file in moduleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				conformers.append(contentsOf: Self.conformers(in: text, path: file.url.path).filter { $0.isIslandDeclaration })
				Self.mergeNameScopes(Self.nameScopes(in: text, path: file.url.path), into: &scopes)
			}
		}
		var declared: [(value: String, description: String)] = []
		var unreadable: [String] = []
		for conformer in conformers {
			if let name = conformer.name, !name.isEmpty {
				declared.append((name, "\(conformer.typeName) = \"\(name)\" (\(conformer.path):\(conformer.line))"))
				continue
			}
			if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
				let description = "\(conformer.typeName) = \"\(computed.value)\" (\(conformer.path):\(conformer.line); computed name \(computed.expression) → \(computed.owner).\(computed.constant) = \"\(computed.value)\" (\(computed.path):\(computed.line)))"
				declared.append((computed.value, description))
				continue
			}
			unreadable.append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
		}
		let listed = declared.map { $0.description }.joined(separator: ", ")
		if !unreadable.isEmpty || declared.isEmpty {
			let found = unreadable.isEmpty
				? "no readable `static let name = \"…\"` literal in the closure"
				: "no readable `static let name = \"…\"` literal in the closure: \(unreadable.joined(separator: ", "))\(declared.isEmpty ? "" : " (declared: \(listed))")"
			print("  name check: \(product): manifest name '\(manifestName)' (\(nameSource)) does not match a readable Island.name in the closure")
			throw WebUIIslandError.artifactViolation(
				"\(product): the manifest name '\(manifestName)' (\(nameSource)) cannot be checked — \(found) — declare `static let name = \"\(manifestName)\"` on the island type, rename the product, or pass --product \(product)=<declared name> — the manifest route name and the page's granted capability name must agree"
			)
		}
		if let match = declared.first(where: { $0.value == manifestName }) {
			print("WebUIIsland: name check: \(product) manifest name '\(manifestName)' == \(match.description)")
			return
		}
		print("  name check: \(product): manifest name '\(manifestName)' (\(nameSource)) does not equal a declared Island.name: \(listed)")
		throw WebUIIslandError.artifactViolation(
			"\(product): the manifest name '\(manifestName)' (\(nameSource)) does not equal any declared Island.name in the product's closure — declared: \(listed) — rename the product, rename the island's `static let name`, or pass --product \(product)=<declared name> — the manifest route name and the page's granted capability name must agree"
		)
	}
}
