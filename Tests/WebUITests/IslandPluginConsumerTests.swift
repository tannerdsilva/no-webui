import Foundation
import Testing

/// static pins on the island plugin's consumer door (C6 §1.6): the
/// `--shared-module` flag, the `webui-islands.json` declaration file, the
/// product-dependency graph walk, and the frozen audit strings it preserves.
@Suite("island plugin consumer door")
struct IslandPluginConsumerTests {
	private static let pluginPath = "Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift"

	// MARK: - the shared-module door

	@Test("the plugin declares the --shared-module flag and the declaration file")
	func pluginDeclaresSharedModuleDoor() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("case \"--shared-module\":"))
		#expect(Self.occurrences(of: "case \"--shared-module\":", in: plugin) == 1)
		#expect(plugin.contains("[--shared-module <Module>]..."))
		#expect(plugin.contains("--shared-module needs a module name"))
		#expect(plugin.contains("sharedModuleFlags.append(value)"))
		#expect(plugin.contains("static let sharedModuleDeclarationFile = \"webui-islands.json\""))
		#expect(plugin.contains("webui-islands.json"))
		#expect(Self.linesContaining("sharedModuleDeclarationFile", in: plugin) >= 2)
		#expect(plugin.contains("private struct SharedModuleDeclaration: Decodable"))
		#expect(plugin.contains("static func readSharedModuleDeclaration(packageRoot: String) throws -> [String]"))
		#expect(plugin.contains("static func effectiveSharedModules("))
		#expect(plugin.contains("is not a valid declaration (expected"))
		#expect(plugin.contains("is not supported (this plugin reads schema 1)"))
		#expect(plugin.contains("an island product, not a shared module"))
		#expect(plugin.contains("which is not a target of this package"))
	}

	@Test("the shared layer is the built-in set plus declared modules")
	func pluginKeepsTheBuiltInSharedLayer() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("builtInSharedModules"))
		#expect(plugin.contains("if builtInSharedModules.contains(name)"))
		#expect(Self.occurrences(of: "if builtInSharedModules.contains(name)", in: plugin) == 1)
		#expect(Self.linesContaining("builtInSharedModules", in: plugin) == 3)
		#expect(plugin.contains("var shared = builtInSharedModules"))
		for builtIn in [
			"WebUIWire", "WebUIClientRuntime", "WebUICanvas", "WebUISync", "WebUIDesignSystemMacros",
		] {
			#expect(plugin.contains("\"\(builtIn)\""), "built-in shared module \(builtIn) is missing")
		}
	}

	// MARK: - the graph walk

	@Test("the graph walk follows .target and .product edges")
	func pluginWalksTheDependencyGraph() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(!plugin.contains("func closure(of name"))
		#expect(plugin.contains("moduleClosure(of:"))
		#expect(Self.occurrences(of: "moduleClosure(of:", in: plugin) >= 4)
		#expect(plugin.contains("static func moduleClosure(of root: Target)"))
		#expect(Self.occurrences(of: "static func moduleClosure(of root: Target)", in: plugin) == 1)
		#expect(plugin.contains("private static func dependencyNames(_ dependency: TargetDependency) -> [String]"))
		#expect(Self.occurrences(of: "private static func dependencyNames(", in: plugin) == 1)
		#expect(plugin.contains("static func rootTarget(named name: String, in package: Package) -> Target?"))
		#expect(plugin.contains("case .product(let product):"))
		#expect(plugin.contains("stack.append(contentsOf: product.targets)"))
		#expect(!plugin.contains("context.package.targets { byName"))
		#expect(plugin.contains("auditDependencyGraph(package: Package, shared: Set<String>)"))
		#expect(plugin.contains("static func foreignCapabilityModules("))
	}

	@Test("the shared set threads through the build and the audits")
	func pluginThreadsSharedThroughTheCallSites() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("let declaredShared = try Self.readSharedModuleDeclaration(packageRoot: context.package.directoryURL.path)"))
		#expect(plugin.contains("try auditDependencyGraph(package: context.package, shared: shared)"))
		#expect(plugin.contains("Self.foreignCapabilityModules(product: product, package: context.package, shared: shared)"))
		#expect(plugin.contains("func auditSymbols("))
		#expect(plugin.contains("func auditExports("))
		#expect(plugin.contains("Self.rootTarget(named: product, in: context.package)"))
	}

	@Test("the existing audit pins survive the graph-walk rewrite")
	func pluginKeepsFrozenAuditStrings() throws {
		let plugin = try Self.source(Self.pluginPath)
		for pin in [
			"static let abiExports: Set<String> = [",
			"static let wireExports: Set<String> = [",
			"static func importEntries(",
			"func auditImports(",
			"func declaredCapabilities(product: String, package: Package) throws -> Set<String>",
			"private static func capabilityTokens(in text: String) throws -> [String]?",
			"owned.count <= 1 || owned.count <= grant.count",
			"static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String]",
			"\"webui_dispatch_event\"",
			"static func abiSurface(for capabilities: Set<String>) -> Set<String>",
		] {
			#expect(plugin.contains(pin), "missing frozen pin: \(pin)")
		}
	}

	// MARK: - the lean-symbol audit gate

	@Test("the lean-symbol audit gate is wired into the island build")
	func pluginWiresTheLeanSymbolAudit() throws {
		let plugin = try Self.source(Self.pluginPath)
		let audit = try Self.source("Sources/WebUIBuild/LeanSymbolAudit.swift")
		#expect(plugin.contains("func auditLeanSymbols("))
		#expect(Self.occurrences(of: "func auditLeanSymbols(", in: plugin) == 1)
		#expect(plugin.contains("try auditLeanSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, unicodeFree: unicodeFree)"))
		#expect(plugin.contains("\"wasm\", \"--lean-audit\", \"--symbols\", \"-\", \"--product\", product"))
		#expect(plugin.contains("\"--unicode-free\""))
		#expect(plugin.contains("lean-symbol audit FAILED"))
		#expect(plugin.contains("lean-symbol audit SKIPPED"))
		#expect(plugin.contains(#"WebUIIslandError.artifactViolation("\(product) carries host-only lean symbols")"#))
		// the violation/pending messages live in the pure matcher the tool runs
		#expect(audit.contains(#"lean-symbol violation: \(hit.symbol) (module \(hit.module)) in \(product)"#))
		#expect(audit.contains(#"lean-symbol violation: \(hit.symbol) (rule \(hit.rule.name)) in \(product)"#))
		#expect(audit.contains(#"lean-symbol pending (\(owner)): \(hit.symbol) in \(product)"#))
		// the conditional unicode-table row: one row, scope `.unicodeFree`,
		// skipped unless the audit runs with unicodeFree: true
		#expect(audit.contains("name: \"unicode-table\""))
		#expect(audit.contains("prefixes: IslandUnicodeAudit.forbiddenPrefixes"))
		#expect(audit.contains("substrings: IslandUnicodeAudit.forbiddenSubstrings"))
		#expect(audit.contains("scope: .unicodeFree"))
		#expect(audit.contains("if rule.scope == .unicodeFree && !unicodeFree { continue }"))
		// the summary states the rule count and whether the unicode row ran
		#expect(audit.contains("unicodeFree ? \"enforced\" : \"skipped\""))
		#expect(audit.contains("\\(Self.rules.count) rules: \\(hostOnlyRows) host-only + \\(unicodeRows.count) unicode-free"))
		// the prefix table: enforced rows first, deferred rows naming their child
		for prefix in [
			"$e9WebUIWire13DiffExclusion",
			"$e9WebUIWire13StyleCompiler",
			"$e9WebUIWire10ProseGuard",
			"$e11WebUIServer18DocumentAttributes",
			"$e9WebUIWire10FragmentOp",
			"$e9WebUIWire14FragmentUpdate",
			"$e9WebUIWire10WSIncoming",
			"$e9WebUIWire10WSOutgoing",
			"$e9WebUIWire14WSMessageError",
			"$e9WebUIWire6Keymap",
			"$e9WebUIWire13RawRenderSite",
			"$e9WebUIWire7CSSRule",
			"$e9WebUIWire14CSSRuleBuilder",
			"$e9WebUIWire9StyleDecl",
			"$e9WebUIWire11CSSProperty",
			"$e9WebUIWire16DocumentManifest",
			"$e9WebUIWire16IslandDescriptor",
			"$e9WebUIWire15parseOpeningTag",
			"$e9WebUIWire20parseAttributeString",
			"$e9WebUIWire13serializeAttr",
			"$e9WebUIWire19mergedAttributeText",
			"$e9WebUIWire22trimmingHTMLWhitespace",
			"$e9WebUIWire10HTMLBufferV21writeMergedAttributes",
			// C6-B closed the C2-F table gaps (mangled lengths 12 and 14).
			"$e9WebUIWire12CascadeLayer",
			"$e9WebUIWire14ClassNameAudit",
		] {
			#expect(audit.contains("\"\(prefix)\""), "lean-symbol table is missing prefix \(prefix)")
		}
		// 26 enforced rows: the 25 host-only prefixes above + the unicode-table row
		#expect(Self.occurrences(of: "tier: .enforced,", in: audit) == 26)
		#expect(!audit.contains("tier: .deferred(owner: \"C2-A\")"))
		#expect(!audit.contains("tier: .deferred(owner: \"C2-B\")"))
		#expect(!audit.contains("tier: .deferred(owner:"))
		#expect(Self.linesContaining("no symbol at 7e6f1fb", in: audit) >= 13)
	}

	// MARK: - the per-island name check (C5-A)

	@Test("the plugin checks a non-bundle product's manifest name against the closure's Island.name")
	func pluginChecksPerIslandNameAgreement() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the check function + its one production call (the build path), no other call
		#expect(plugin.contains("private func auditIslandManifestName("))
		#expect(Self.occurrences(of: "private func auditIslandManifestName(", in: plugin) == 1)
		#expect(Self.occurrences(of: "auditIslandManifestName(", in: plugin) == 2)
		#expect(plugin.contains("try auditIslandManifestName("))
		#expect(plugin.contains("product: product,"))
		#expect(plugin.contains("manifestName: name,"))
		#expect(plugin.contains("nameOverride: nameOverride,"))
		// the effective manifest name: the --product X=<name> override, else derived
		#expect(plugin.contains("package: Package"))
		#expect(plugin.contains("let nameSource = nameOverride == nil"))
		#expect(plugin.contains("? \"derived from the product name\""))
		#expect(plugin.contains("\"--product \\(product)=\\(manifestName) override\""))
		#expect(plugin.contains("nameOverride: overrides[product],"))
		#expect(plugin.contains("nameOverride: String?,"))
		#expect(plugin.contains("?? (isBundle ? Self.bundleName(for: product) : Self.capabilityName(for: product))"))
		// the comparison: some Island/InteractiveIsland conformer in the closure declares it
		#expect(plugin.contains("if let match = declared.first(where: { $0.value == manifestName }) {"))
		#expect(plugin.contains("var declared: [(value: String, description: String)] = []"))
		#expect(plugin.contains("unreadable.append("))
		// the scan runs over the product closure, source-only (before the cross-build)
		#expect(plugin.contains("for module in Self.moduleClosure(of: target).sorted() {"))
		#expect(plugin.contains(".filter { $0.isIslandDeclaration }"))
		#expect(plugin.contains("protocols.contains(\"Island\") || protocols.contains(\"InteractiveIsland\")"))
		#expect(plugin.contains("Self.mergeNameScopes(Self.nameScopes(in: text, path: file.url.path), into: &scopes)"))
		// the failure names the product, the effective name + source, the declared literals
		// with type (path:line) and the remedy
		#expect(plugin.contains("does not equal any declared Island.name in the product's closure"))
		#expect(plugin.contains("— declared: \\(listed) — rename the product, rename the island's `static let name`, or pass --product \\(product)=<declared name> — the manifest route name and the page's granted capability name must agree"))
		#expect(plugin.contains("no readable `static let name = \\\"…\\\"` literal in the closure"))
		#expect(plugin.contains("cannot be checked"))
		#expect(plugin.contains("declare `static let name = \\\"\\(manifestName)\\\"` on the island type, rename the product, or pass --product \\(product)=<declared name>"))
		#expect(plugin.contains("\"\\(conformer.typeName) = \\\"\\(name)\\\" (\\(conformer.path):\\(conformer.line))\""))
		#expect(plugin.contains("conformer.typeName) (\\(conformer.path):\\(conformer.line))"))
		#expect(plugin.contains("print(\"  name check: \\(product): manifest name '\\(manifestName)' (\\(nameSource))"))
		#expect(plugin.contains("print(\"WebUIIsland: name check: \\(product) manifest name '\\(manifestName)' == \\(match.description)\")"))
		// the check is guarded to non-bundle products only (bundles keep NO agreement rule)
		#expect(Self.occurrences(of: "if !isBundle {", in: plugin) == 1)
		let nonBundleGuard = try #require(plugin.range(of: "if !isBundle {"))
		let guardBody = plugin[nonBundleGuard.upperBound...].prefix(400)
		#expect(guardBody.contains("try auditIslandManifestName("))
		#expect(guardBody.contains("if !isBundle {") == false)
		// a computed/missing name is refused, except the readable IslandHandle indirection:
		// static var name: String { X.handle.name } -> X.handle = IslandHandle(name: islandName, …)
		// -> static let islandName = "…"
		#expect(plugin.contains("resolveComputedIslandName("))
		#expect(Self.occurrences(of: "static func resolveComputedIslandName(", in: plugin) == 1)
		#expect(plugin.contains("guard let expression = conformer.computedName, expression.count >= 5 else { return nil }"))
		#expect(plugin.contains("expression[count - 3] == \"handle\","))
		#expect(plugin.contains("expression[count - 1] == \"name\""))
		#expect(plugin.contains("value.text == \"IslandHandle\","))
		#expect(plugin.contains("tokens[j + 6].text == \"name\","))
		#expect(plugin.contains("static var name: String { X.handle.name }"))
		#expect(plugin.contains("let computedName: [String]?"))
	}

	@Test("every repo island's derived capability name equals its declared Island.name")
	func repoIslandsAgreeOnDerivedAndDeclaredNames() throws {
		// the measured table (each declared name agrees with derivedName(product, "Island")).
		// literal form: static let name = "…" on the conformer.
		let literals: [(product: String, derived: String, file: String, declaration: String)] = [
			("WebUICounterIsland", "counter", "Sources/WebUIIslandFixtures/CounterIsland.swift", "public static let name = \"counter\""),
			("WebUIValidateIsland", "validate", "Sources/WebUIIslandFixtures/ValidateIsland.swift", "public static let name = \"validate\""),
			("WebUIWidthProbeIsland", "width-probe", "Sources/WebUIIslandFixtures/WidthProbeIsland.swift", "public static let name = \"width-probe\""),
			("WebUIChartIsland", "chart", "Sources/WebUIChartSpec/ChartIsland.swift", "public static let name = \"chart\""),
		]
		for entry in literals {
			let source = try Self.source(entry.file)
			#expect(source.contains(entry.declaration), "\(entry.file) no longer declares \(entry.declaration)")
			#expect(source.contains("public static let name = \"\(entry.derived)\""))
		}
		// the four interactive islands use the IslandHandle single-declaration shape:
		// static var name: String { X.handle.name }, X.handle = IslandHandle(name: islandName, …),
		// static let islandName = "…" (the literal the name resolves to).
		let handles: [(product: String, derived: String, conformance: String, computed: String, capability: String, literal: String)] = [
			("WebUICanvaWorkspaceIsland", "canva-workspace", "Sources/WebUICanvaWorkspaceIsland/CanvaIsland.swift", "public static var name: String { CanvaWorkspace.handle.name }", "Sources/WebUICanvaWorkspace/CanvaWorkspace.swift", "public static let islandName = \"canva-workspace\""),
			("WebUISignatureIsland", "signature", "Sources/WebUISignatureIsland/SignatureIsland.swift", "public static var name: String { SignaturePad.handle.name }", "Sources/WebUISignaturePad/SignaturePad.swift", "public static let islandName = \"signature\""),
			("WebUIEditorIsland", "editor", "Sources/WebUIEditorIsland/Main.swift", "public static var name: String { DocsLite.handle.name }", "Sources/WebUIWorkspaces/Document/DocsLite.swift", "public static let islandName = \"editor\""),
			("WebUIWorkspacesIsland", "workspaces", "Sources/WebUIWorkspacesIsland/SheetsIsland.swift", "public static var name: String { SheetsLite.handle.name }", "Sources/WebUIWorkspaces/Grid/SheetsLite.swift", "public static let islandName = \"workspaces\""),
		]
		for entry in handles {
			let conformance = try Self.source(entry.conformance)
			#expect(conformance.contains(entry.computed), "\(entry.conformance) no longer declares \(entry.computed)")
			let capability = try Self.source(entry.capability)
			#expect(capability.contains(entry.literal), "\(entry.capability) no longer declares \(entry.literal)")
			#expect(capability.contains("name: islandName"))
			#expect(entry.product.hasSuffix("Island"))
		}
	}

	// MARK: - source access

	/// a source read: a split monolith is `Name.swift` plus `Name+*.swift` siblings, so
	/// a path naming the primary file returns its whole group in sorted filename order
	/// joined with a newline (island plugin, budget plugin, assets, kernel freeze,
	/// chart layout, canva workspace, editing). every other path reads one file.
	private static func source(_ path: String) throws -> String {
		let url = packageRoot.appendingPathComponent(path)
		let dir = url.deletingLastPathComponent()
		let base = url.deletingPathExtension().lastPathComponent
		let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
		let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
		if group.count > 1 {
			return try group
				.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
				.joined(separator: "\n")
		}
		return try String(contentsOf: url, encoding: .utf8)
	}

	private static func occurrences(of needle: String, in text: String) -> Int {
		guard !needle.isEmpty else { return 0 }
		return text.components(separatedBy: needle).count - 1
	}

	private static func linesContaining(_ needle: String, in text: String) -> Int {
		text.split(separator: "\n", omittingEmptySubsequences: false)
			.filter { $0.contains(needle) }
			.count
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}
}
