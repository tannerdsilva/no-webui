import Foundation
import PackagePlugin

extension WebUIIslandPlugin {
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
	static func islandProducts(in package: Package) -> [String] {
		package.targets
			.filter { $0.name.hasSuffix("Island") }
			.filter { target in
				guard let source = target as? SwiftSourceModuleTarget else { return false }
				return source.kind == .executable
			}
			.map(\.name)
			.sorted()
	}

	/// every target whose name ends in `Bundle` and that builds an executable — the
	/// bundle pass, parallel to ``islandProducts(in:)``.
	static func bundleProducts(in package: Package) -> [String] {
		package.targets
			.filter { $0.name.hasSuffix("Bundle") }
			.filter { target in
				guard let source = target as? SwiftSourceModuleTarget else { return false }
				return source.kind == .executable
			}
			.map(\.name)
			.sorted()
	}

	/// a product target is either an island or a bundle: the set the graph and symbol
	/// audits treat as an owner (and never as a capability module).
	static func isProductTargetName(_ name: String) -> Bool {
		name.hasSuffix("Island") || name.hasSuffix("Bundle")
	}

	func auditSymbols(
		artifact: String,
		product: String,
		swiftBin: String,
		context: PluginContext,
		shared: Set<String>
	) throws {
		let forbidden = Self.foreignCapabilityModules(product: product, package: context.package, shared: shared)
		guard !forbidden.isEmpty else {
			print("WebUIIsland: symbol audit: no other island or bundle product, nothing foreign to check")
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

	/// the lean-symbol audit (C0-B, C1-D): the rule table lives in
	/// `WebUIBuild/LeanSymbolAudit.swift` and is applied by
	/// `WebUITool wasm --lean-audit`. runs on the unstripped artifact in the
	/// same window as ``auditSymbols`` because only the name section carries
	/// symbol names. an enforced hit prints `lean-symbol violation: <symbol>
	/// (module <module>) in <product>` — or `(rule unicode-table)` for the
	/// conditional unicode-table row — and fails this product's build; a
	/// deferred hit prints `lean-symbol pending (<owner>): <symbol> in
	/// <product>` and does not fail yet.
	///
	/// the unicode-free opt-in (C1-C) is one gate with this audit (C1-D):
	/// `unicodeFree` passes `--unicode-free` to the tool so the conditional
	/// `unicode-table` row runs for an opted-in product only. the fail-closed
	/// guarantees of the old separate step stay — a product opted in with a
	/// missing `llvm-nm` or an empty name listing fails naming the product
	/// instead of taking the SKIPPED path, which is reserved for products
	/// that did not opt in.
	///
	/// the table is 26 rows (25 host-only + the conditional `unicode-table`
	/// row). the plugin mirrors both halves — ``leanHostOnlyRules`` for the
	/// host-only rows and ``unicodeFreeForbiddenPrefixes``/``Substrings`` for the
	/// conditional one — so a symbol either mirror forbids fails closed naming the
	/// product even when the invoked `WebUITool` skipped the row (C6-B).
	func auditLeanSymbols(
		artifact: String,
		product: String,
		swiftBin: String,
		context: PluginContext,
		unicodeFree: Bool
	) throws {
		guard let nm = Self.llvmNM(swiftBin: swiftBin) else {
			guard unicodeFree else {
				print("WebUIIsland: lean-symbol audit SKIPPED (no llvm-nm; set WEBUI_LLVM_NM)")
				return
			}
			print("WebUIIsland: lean-symbol audit FAILED for \(product): no llvm-nm to read the name section (set WEBUI_LLVM_NM)")
			throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): no llvm-nm (set WEBUI_LLVM_NM)")
		}
		let listing = try Self.run(nm, ["--defined-only", artifact])
		if unicodeFree {
			// fail closed: an opted-in product whose name section reads empty has
			// nothing to audit, so it fails rather than passing on zero symbols.
			let listed = listing.split(whereSeparator: { $0.isNewline }).filter {
				$0.split(separator: " ", omittingEmptySubsequences: true).count == 3
			}
			guard !listed.isEmpty else {
				print("WebUIIsland: lean-symbol audit FAILED for \(product): llvm-nm reported no symbols")
				throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): llvm-nm reported no symbols")
			}
		}
		let tool = try context.tool(named: "WebUITool")
		let audit = Process()
		audit.executableURL = tool.url
		audit.arguments = ["wasm", "--lean-audit", "--symbols", "-", "--product", product]
		if unicodeFree {
			audit.arguments?.append("--unicode-free")
		}
		let inPipe = Pipe()
		let outPipe = Pipe()
		audit.standardInput = inPipe
		audit.standardOutput = outPipe
		audit.standardError = outPipe
		try audit.run()
		// feed the nm listing on stdin (`--symbols -`), then drain the output
		// before waiting so neither pipe buffer can deadlock the audit.
		if let payload = listing.data(using: .utf8) {
			try? inPipe.fileHandleForWriting.write(contentsOf: payload)
		}
		try? inPipe.fileHandleForWriting.close()
		let data = outPipe.fileHandleForReading.readDataToEndOfFile()
		audit.waitUntilExit()
		let output = String(data: data, encoding: .utf8) ?? ""
		if !output.isEmpty {
			print(output.hasSuffix("\n") ? String(output.dropLast()) : output)
		}
		guard audit.terminationStatus == 0 else {
			if unicodeFree {
				if output.contains("(rule unicode-table)") {
					print("WebUIIsland: remedy — the island-reachable closure still references String ==/hash/switch, Dictionary<String, _>, Character/scalar properties, or String.count; make the graph byte-clean per ISLANDS §9 (the unicode-free opt-in subsection).")
				}
				print("WebUIIsland: lean-symbol audit FAILED — '\(product)' carries host-only or unicode-table symbols (see violations above)")
				throw WebUIIslandError.artifactViolation("\(product) carries host-only or unicode-table lean symbols")
			}
			print("WebUIIsland: lean-symbol audit FAILED — '\(product)' carries host-only symbols (see violations above)")
			throw WebUIIslandError.artifactViolation("\(product) carries host-only lean symbols")
		}
		// a `WebUITool` built before the `--unicode-free` door existed ignores the
		// flag and passes an opted-in product unaudited. the pinned mirror is the
		// plugin-side cross-check: a symbol the mirror forbids fails closed naming
		// the product and the symbol instead of shipping.
		if unicodeFree {
			let missed = Self.unicodeTableViolations(in: listing)
			guard missed.isEmpty else {
				print("WebUIIsland: lean-symbol audit FAILED for \(product): \(missed.count) unicode-table symbol(s) (the audit tool skipped the unicode-table rule)")
				for symbol in missed.prefix(8) {
					print("  unicode-table: \(symbol)")
				}
				throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): \(missed.count) unicode-table symbol(s)")
			}
		}
		// the 25 host-only rows are mirrored too (C6-B): a `WebUITool` built before
		// a row existed would skip it, so the pinned mirror fails a host-only symbol
		// the tool let through instead of shipping it. measured zero in every
		// unstripped artifact at HEAD d63cb23.
		let missedHostOnly = Self.leanHostOnlyViolations(in: listing)
		guard missedHostOnly.isEmpty else {
			print("WebUIIsland: lean-symbol audit FAILED for \(product): \(missedHostOnly.count) host-only symbol(s) (the audit tool skipped a host-only rule)")
			for symbol in missedHostOnly.prefix(8) {
				print("  host-only: \(symbol)")
			}
			throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): \(missedHostOnly.count) host-only symbol(s)")
		}
	}

	/// the unicode-table symbol families (C1-C). a command plugin cannot import
	/// the `WebUIBuild` library: `IslandUnicodeAudit` is the single oracle and
	/// the `unicode-table` rule row carries its arrays, applied by
	/// `WebUITool wasm --lean-audit --unicode-free`. this mirror stays pinned
	/// byte-for-byte against the helper by `IslandUnicodeOptInTests` and is the
	/// plugin-side cross-check that fails an opted-in product when the tool
	/// skipped the conditional row.
	private static let unicodeFreeForbiddenPrefixes: [String] = [
		"_swift_stdlib_",
		"$es32_swift_stdlib_",
	]

	private static let unicodeFreeForbiddenSubstrings: [String] = [
		"stringCompareSlow",
		"normalizedHash",
		"hasNormalizationBoundary",
	]

	/// whether one `llvm-nm` symbol names a unicode table: the same predicate as
	/// `IslandUnicodeAudit.isViolation`. a defined GOT stub is printed as
	/// `GOT.data.internal.<symbol>`; the wrapper is stripped before matching.
	private static func isUnicodeTableSymbol(_ symbol: String) -> Bool {
		var name = symbol
		let wrapper = "GOT.data.internal."
		if name.hasPrefix(wrapper) { name.removeFirst(wrapper.count) }
		if unicodeFreeForbiddenPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
		return unicodeFreeForbiddenSubstrings.contains(where: { name.contains($0) })
	}

	/// the unicode-table symbols in one `llvm-nm --defined-only` listing,
	/// deduplicated and sorted (the plugin-side mirror of the tool's rule).
	static func unicodeTableViolations(in listing: String) -> [String] {
		var hits: Set<String> = []
		for line in listing.split(whereSeparator: { $0.isNewline }) {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			let symbol = String(parts[2])
			if Self.isUnicodeTableSymbol(symbol) { hits.insert(symbol) }
		}
		return hits.sorted()
	}

	// MARK: the host-only lean-rule mirror (C6-B)

	/// one host-only lean-symbol row mirrored from `WebUIBuild/LeanSymbolAudit.swift`:
	/// the rule name (for the same-module abbreviation) and its mangled nominal-type
	/// prefix.
	struct LeanHostOnlyRule {
		let name: String
		let prefix: String
	}

	/// the 25 host-only rows of the lean-symbol table (C6-B closed the C2-F table
	/// gaps: `CascadeLayer` and `ClassNameAudit`, both measured zero in every
	/// unstripped artifact at HEAD d63cb23). a command plugin cannot import
	/// `WebUIBuild`, so the table is mirrored here and pinned byte-for-byte against
	/// `LeanSymbolAuditReport.rules` by `IslandUnicodeOptInTests`; it is the
	/// plugin-side cross-check that fails a symbol the invoked `WebUITool` skipped.
	/// the module is not carried — the match runs on the token below the `$e` head,
	/// so the WebUIServer row (`DocumentAttributes`) matches like the WebUIWire rows.
	static let leanHostOnlyRules: [LeanHostOnlyRule] = [
		LeanHostOnlyRule(name: "DiffExclusion", prefix: "$e9WebUIWire13DiffExclusion"),
		LeanHostOnlyRule(name: "StyleCompiler", prefix: "$e9WebUIWire13StyleCompiler"),
		LeanHostOnlyRule(name: "ProseGuard", prefix: "$e9WebUIWire10ProseGuard"),
		LeanHostOnlyRule(name: "DocumentAttributes", prefix: "$e11WebUIServer18DocumentAttributes"),
		LeanHostOnlyRule(name: "FragmentOp", prefix: "$e9WebUIWire10FragmentOp"),
		LeanHostOnlyRule(name: "FragmentUpdate", prefix: "$e9WebUIWire14FragmentUpdate"),
		LeanHostOnlyRule(name: "WSIncoming", prefix: "$e9WebUIWire10WSIncoming"),
		LeanHostOnlyRule(name: "WSOutgoing", prefix: "$e9WebUIWire10WSOutgoing"),
		LeanHostOnlyRule(name: "WSMessageError", prefix: "$e9WebUIWire14WSMessageError"),
		LeanHostOnlyRule(name: "Keymap", prefix: "$e9WebUIWire6Keymap"),
		LeanHostOnlyRule(name: "RawRenderSite", prefix: "$e9WebUIWire13RawRenderSite"),
		LeanHostOnlyRule(name: "CSSRule", prefix: "$e9WebUIWire7CSSRule"),
		LeanHostOnlyRule(name: "CSSRuleBuilder", prefix: "$e9WebUIWire14CSSRuleBuilder"),
		LeanHostOnlyRule(name: "StyleDecl", prefix: "$e9WebUIWire9StyleDecl"),
		LeanHostOnlyRule(name: "CSSProperty", prefix: "$e9WebUIWire11CSSProperty"),
		LeanHostOnlyRule(name: "DocumentManifest", prefix: "$e9WebUIWire16DocumentManifest"),
		LeanHostOnlyRule(name: "IslandDescriptor", prefix: "$e9WebUIWire16IslandDescriptor"),
		LeanHostOnlyRule(name: "parseOpeningTag", prefix: "$e9WebUIWire15parseOpeningTag"),
		LeanHostOnlyRule(name: "parseAttributeString", prefix: "$e9WebUIWire20parseAttributeString"),
		LeanHostOnlyRule(name: "serializeAttr", prefix: "$e9WebUIWire13serializeAttr"),
		LeanHostOnlyRule(name: "mergedAttributeText", prefix: "$e9WebUIWire19mergedAttributeText"),
		LeanHostOnlyRule(name: "trimmingHTMLWhitespace", prefix: "$e9WebUIWire22trimmingHTMLWhitespace"),
		LeanHostOnlyRule(name: "writeMergedAttributes", prefix: "$e9WebUIWire10HTMLBufferV21writeMergedAttributes"),
		LeanHostOnlyRule(name: "CascadeLayer", prefix: "$e9WebUIWire12CascadeLayer"),
		LeanHostOnlyRule(name: "ClassNameAudit", prefix: "$e9WebUIWire14ClassNameAudit"),
	]

	/// whether one `llvm-nm` symbol names a host-only lean type: the same
	/// predicate as `LeanSymbolRule.matches` for a mangled-type row — the
	/// module-qualified token anywhere in the symbol (a merged or specialized name
	/// spells it mid-symbol, the C1-B ProseGuard lesson), or the same-module
	/// abbreviation `AA<len><name>` a wire function's signature spells.
	private static func isLeanHostOnlySymbol(_ symbol: String) -> Bool {
		for rule in leanHostOnlyRules {
			let token = rule.prefix.hasPrefix("$e") ? String(rule.prefix.dropFirst(2)) : rule.prefix
			if symbol.contains(token) { return true }
			if symbol.contains("AA\(rule.name.count)\(rule.name)") { return true }
		}
		return false
	}

	/// the host-only lean symbols in one `llvm-nm --defined-only` listing,
	/// deduplicated and sorted (the plugin-side mirror of the enforced host-only
	/// rows).
	static func leanHostOnlyViolations(in listing: String) -> [String] {
		var hits: Set<String> = []
		for line in listing.split(whereSeparator: { $0.isNewline }) {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			let symbol = String(parts[2])
			if Self.isLeanHostOnlySymbol(symbol) { hits.insert(symbol) }
		}
		return hits.sorted()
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
	static let wireExports: Set<String> = [
		"webui_input_ptr", "webui_frame_ptr", "webui_frame_len", "webui_render_region",
		"webui_dispatch_event",
	]

	/// the bundle-only export: a `WEBUI_BUNDLE` artifact (`IslandEntry.run(Bundle)`)
	/// compiles `webui_bundle_info` beside the wire set; a plain island never does
	/// (the artifact check below still refuses it on an island). the source scan is
	/// `#if`-blind, so the runtime cross-check expects `wireExports ∪ bundleExports`.
	static let bundleExports: Set<String> = [
		"webui_bundle_info",
	]

	/// the client ABI's entry points (`D5`): exported only by an artifact whose
	/// product declares capabilities, because `IslandEntry` compiles them behind
	/// `WEBUI_CLIENT_ABI` — which this verb defines exactly for that product.
	///
	/// `webui_alloc_table` is the audit door beside the six: its address is the
	/// `(u32 count, u32 offset, u32 length)` table a host reads to see what the
	/// module still holds. `webui_worker_exec` is the generic compute entry, and
	/// it is gated a second time on `WEBUI_CLIENT_WORKER` — only a `.worker`
	/// grant compiles it, so ``abiSurface(for:)`` is what an artifact must match.
	static let abiExports: Set<String> = [
		"webui_alloc", "webui_free", "webui_boot", "webui_frame", "webui_event",
		"webui_pump", "webui_alloc_table", "webui_worker_exec",
	]

	/// the ABI doors an artifact with `capabilities` must export:
	/// ``abiExports``, minus `webui_worker_exec` unless the grant names
	/// `.worker`. the source scan sees all eight declarations regardless of
	/// their `#if`, so the artifact check is the one that has to be conditional.
	static func abiSurface(for capabilities: Set<String>) -> Set<String> {
		capabilities.contains("worker")
			? Self.abiExports
			: Self.abiExports.subtracting(["webui_worker_exec"])
	}

	/// the `@_expose` names a *capability* island declares on top of the
	/// canonical set: exactly none.
	///
	/// the expected export surface is the wire set (5) or the wire ∪ ABI set
	/// (7, plus `webui_worker_exec` when `.worker` is granted). a product that
	/// adds its own name — `webui_editor_call`, `webui_sheet_call`, the
	/// `webui_worker_pump`/`webui_worker_result` pair — is a per-app door the
	/// grant cannot audit, so it fails the cross-build naming the extra
	/// symbol. `memory` and `_start` are the wasm/wasi baseline, not
	/// declarations.
	///
	/// a static island (an empty grant) is not covered: it names no host door,
	/// so the reference product's own export survives.
	static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String] {
		productExposed.subtracting(canonical).subtracting(["memory", "_start"]).sorted()
	}

	/// returns the artifact's full export surface, sorted — the manifest's `exports`.
	///
	/// three artifact shapes are legal, and each has its own required surface:
	///
	/// - an *island* artifact (its closure links `WebUIClientRuntime`) exports the
	///   five-export wire, plus the seven-export ABI only when the product
	///   declares a capability;
	/// - a *bundle* artifact is island-shaped and exports the wire, the ABI when its
	///   union grant is non-empty, and `webui_bundle_info` — exactly;
	/// - a *kernel* artifact (leaf-only, no island runtime) exports the seven
	///   ABI doors and nothing else, so it must declare at least one capability.
	///
	/// the split is what lets a workspace kernel stay under the size ceiling: the
	/// island runtime's five exports are roots that keep the json envelope, the
	/// utf-8 scanner and the action vocabulary alive.
	func auditExports(
		artifact: String,
		product: String,
		capabilities: Set<String>,
		isBundle: Bool,
		context: PluginContext,
		shared: Set<String>
	) throws -> [String] {
		let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: artifact)))
		let exported = Set(try Self.exportNames(bytes))
		// the runtime declares the wire set; the leaf declares the ABI set. each
		// is cross-checked against its target's `@_expose` names, so the two
		// cannot drift apart silently.
		let runtimeExposed = Set(Self.exposedNames(in: context.package, target: "WebUIClientRuntime"))
		let declaredRuntime = Self.wireExports.union(Self.bundleExports)
		if !runtimeExposed.isEmpty, runtimeExposed != declaredRuntime {
			let drift = runtimeExposed.symmetricDifference(declaredRuntime).sorted()
			print("WebUIIsland: export audit: wire contract drifted \(drift)")
			throw WebUIIslandError.artifactViolation("WebUIClientRuntime exports \(drift) beyond the canonical wire set")
		}
		let leafExposed = Set(Self.exposedNames(in: context.package, target: "WebUIWire"))
		if !leafExposed.isEmpty, leafExposed != Self.abiExports {
			let drift = leafExposed.symmetricDifference(Self.abiExports).sorted()
			print("WebUIIsland: export audit: client ABI drifted \(drift)")
			throw WebUIIslandError.artifactViolation("WebUIWire exports \(drift) beyond the canonical ABI set")
		}
		// the product's own `@_expose` names. a *capability* island may add
		// none: its export surface is exactly the canonical wire ∪ ABI set, so
		// no product can smuggle a per-app door (`webui_editor_call`,
		// `webui_sheet_call`, …) past the grant audit. a static island (an empty
		// grant) keeps the reference product's extra export — the validate
		// island's `webui_validate` — because it names no host door at all.
		let productExposed = Set(Self.exposedNames(in: context.package, target: product))

		// was: byName from context.package.targets; closure(of: product, in: byName); shape.contains("WebUIClientRuntime")
		let isIslandArtifact = Self.rootTarget(named: product, in: context.package)
			.map { Self.moduleClosure(of: $0).contains("WebUIClientRuntime") } ?? false

		let required: Set<String>
		if isBundle {
			// a bundle is always island-shaped (it links the runtime) and always
			// carries `webui_bundle_info`: wire ∪ abiSurface(union grant) ∪ the
			// bundle export, exactly. no per-app `@_expose` is allowed even when
			// the union grant is empty.
			guard isIslandArtifact else {
				throw WebUIIslandError.artifactViolation(
					"\(product) links no island runtime — a bundle product must link WebUIClientRuntime"
				)
			}
			required = Self.wireExports
				.union(capabilities.isEmpty ? [] : Self.abiSurface(for: capabilities))
				.union(Self.bundleExports)
		} else if isIslandArtifact {
			required = capabilities.isEmpty
				? Self.wireExports
				: Self.wireExports.union(Self.abiSurface(for: capabilities))
		} else {
			guard !capabilities.isEmpty else {
				throw WebUIIslandError.artifactViolation(
					"\(product) links no island runtime and declares no capabilities — a kernel artifact must declare at least one host door"
				)
			}
			required = Self.abiSurface(for: capabilities)
		}
		let declared = isBundle ? required : required.union(productExposed)
		if isBundle || !capabilities.isEmpty {
			let custom = Self.customExports(productExposed: productExposed, canonical: required)
			guard custom.isEmpty else {
				print("WebUIIsland: export audit: \(product) adds \(custom)")
				if isBundle {
					throw WebUIIslandError.artifactViolation(
						"\(product) exports \(custom.joined(separator: ", ")) beyond the canonical wire ∪ ABI ∪ bundle set — a bundle may not add a per-app @_expose"
					)
				}
				throw WebUIIslandError.artifactViolation(
					"\(product) exports \(custom.joined(separator: ", ")) beyond the canonical wire ∪ ABI set — a capability island may not add a per-app @_expose"
				)
			}
		}
		// wasm always exports memory, and a wasi command module exports _start;
		// everything else must be declared in source.
		let baseline: Set<String> = ["memory", "_start"]
		let missing = declared.subtracting(exported).sorted()
		let undeclared = exported.subtracting(declared).subtracting(baseline).sorted()
		guard missing.isEmpty, undeclared.isEmpty else {
			if !missing.isEmpty { print("WebUIIsland: export audit: missing \(missing)") }
			if !undeclared.isEmpty { print("WebUIIsland: export audit: undeclared \(undeclared)") }
			let abiDrift = Set(missing).union(undeclared).intersection(Self.abiExports)
			if !abiDrift.isEmpty {
				print("WebUIIsland: export audit: the client ABI surface drifted \(abiDrift.sorted()) — the grant is \(capabilities.isEmpty ? "[]" : capabilities.sorted().joined(separator: ","))")
			}
			throw WebUIIslandError.artifactViolation("export surface of \(product) does not match its declarations")
		}
		print("WebUIIsland: export audit: \(exported.count) exports (\(exported.sorted().joined(separator: ", "))) [\(isBundle ? "bundle" : (isIslandArtifact ? "island" : "kernel")) shape]")
		return exported.sorted()
	}
}
