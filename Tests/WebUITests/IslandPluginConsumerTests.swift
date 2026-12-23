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
		#expect(plugin.contains("private static let sharedModuleDeclarationFile = \"webui-islands.json\""))
		#expect(plugin.contains("webui-islands.json"))
		#expect(Self.linesContaining("sharedModuleDeclarationFile", in: plugin) >= 2)
		#expect(plugin.contains("private struct SharedModuleDeclaration: Decodable"))
		#expect(plugin.contains("private static func readSharedModuleDeclaration(packageRoot: String) throws -> [String]"))
		#expect(plugin.contains("private static func effectiveSharedModules("))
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
		#expect(plugin.contains("private static func moduleClosure(of root: Target)"))
		#expect(Self.occurrences(of: "private static func moduleClosure(of root: Target)", in: plugin) == 1)
		#expect(plugin.contains("private static func dependencyNames(_ dependency: TargetDependency) -> [String]"))
		#expect(Self.occurrences(of: "private static func dependencyNames(", in: plugin) == 1)
		#expect(plugin.contains("private static func rootTarget(named name: String, in package: Package) -> Target?"))
		#expect(plugin.contains("case .product(let product):"))
		#expect(plugin.contains("stack.append(contentsOf: product.targets)"))
		#expect(!plugin.contains("context.package.targets { byName"))
		#expect(plugin.contains("auditDependencyGraph(package: Package, shared: Set<String>)"))
		#expect(plugin.contains("private static func foreignCapabilityModules("))
	}

	@Test("the shared set threads through the build and the audits")
	func pluginThreadsSharedThroughTheCallSites() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("let declaredShared = try Self.readSharedModuleDeclaration(packageRoot: context.package.directoryURL.path)"))
		#expect(plugin.contains("try auditDependencyGraph(package: context.package, shared: shared)"))
		#expect(plugin.contains("Self.foreignCapabilityModules(product: product, package: context.package, shared: shared)"))
		#expect(plugin.contains("private func auditSymbols("))
		#expect(plugin.contains("private func auditExports("))
		#expect(plugin.contains("Self.rootTarget(named: product, in: context.package)"))
	}

	@Test("the existing audit pins survive the graph-walk rewrite")
	func pluginKeepsFrozenAuditStrings() throws {
		let plugin = try Self.source(Self.pluginPath)
		for pin in [
			"private static let abiExports: Set<String> = [",
			"private static let wireExports: Set<String> = [",
			"private static func importEntries(",
			"private func auditImports(",
			"private func declaredCapabilities(product: String, package: Package) throws -> Set<String>",
			"private static func capabilityTokens(in text: String) throws -> [String]?",
			"owned.count <= 1 || owned.count <= grant.count",
			"private static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String]",
			"\"webui_dispatch_event\"",
			"private static func abiSurface(for capabilities: Set<String>) -> Set<String>",
		] {
			#expect(plugin.contains(pin), "missing frozen pin: \(pin)")
		}
	}

	// MARK: - the lean-symbol audit gate

	@Test("the lean-symbol audit gate is wired into the island build")
	func pluginWiresTheLeanSymbolAudit() throws {
		let plugin = try Self.source(Self.pluginPath)
		let audit = try Self.source("Sources/WebUIBuild/LeanSymbolAudit.swift")
		#expect(plugin.contains("private func auditLeanSymbols("))
		#expect(Self.occurrences(of: "private func auditLeanSymbols(", in: plugin) == 1)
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
		] {
			#expect(audit.contains("\"\(prefix)\""), "lean-symbol table is missing prefix \(prefix)")
		}
		// 24 enforced rows: the 23 host-only prefixes above + the unicode-table row
		#expect(Self.occurrences(of: "tier: .enforced,", in: audit) == 24)
		#expect(!audit.contains("tier: .deferred(owner: \"C2-A\")"))
		#expect(!audit.contains("tier: .deferred(owner: \"C2-B\")"))
		#expect(!audit.contains("tier: .deferred(owner:"))
		#expect(Self.linesContaining("no symbol at 7e6f1fb", in: audit) >= 13)
	}

	// MARK: - source access

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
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
