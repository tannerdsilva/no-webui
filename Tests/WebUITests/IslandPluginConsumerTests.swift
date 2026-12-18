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
