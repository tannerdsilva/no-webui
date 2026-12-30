import Foundation
import Testing

/// static pins on the island plugin's bundle door (C4-B): `*Bundle` discovery, the
/// `-DWEBUI_BUNDLE` define and the `bundle` scratch shape, the union grant, graph
/// r2′, the symbol/export/import audits, the name audit and manifest schema 2.
@Suite("island plugin bundle door")
struct IslandBundlePluginPinsTests {
	private static let pluginPath = "Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift"

	// MARK: - discovery + selection

	@Test("the plugin discovers *Bundle executables beside *Island executables")
	func pluginDiscoversBundleProducts() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("static func islandProducts(in package: Package) -> [String]"))
		#expect(plugin.contains("static func bundleProducts(in package: Package) -> [String]"))
		#expect(plugin.contains("$0.name.hasSuffix(\"Bundle\")"))
		#expect(plugin.contains("static func isProductTargetName(_ name: String) -> Bool"))
		#expect(plugin.contains("name.hasSuffix(\"Island\") || name.hasSuffix(\"Bundle\")"))
		// the optional filters and the one selection path
		#expect(plugin.contains("case \"--bundle\":"))
		#expect(plugin.contains("case \"--no-bundles\":"))
		#expect(plugin.contains("--bundle and --no-bundles are mutually exclusive"))
		#expect(plugin.contains("[--bundle | --no-bundles]"))
		#expect(plugin.contains("let discovered: [String]"))
		#expect(plugin.contains("discovered = islands + bundles"))
		#expect(plugin.contains("--product \\(selection.product) is not an island or bundle target"))
		#expect(plugin.contains("excluded by the --bundle/--no-bundles filter"))
		// the manifest name derivation strips the Bundle suffix
		#expect(plugin.contains("static func bundleName(for product: String) -> String"))
		#expect(plugin.contains("derivedName(for: product, suffix: \"Bundle\")"))
		#expect(plugin.contains("Self.bundleName(for: product)"))
		#expect(plugin.contains("let isBundle = bundleProducts.contains(product)"))
	}

	// MARK: - defines + scratch root + union grant

	@Test("a bundle builds with -DWEBUI_BUNDLE in its own scratch shape under the union grant")
	func bundleDefinesScratchAndUnionGrant() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the bundle define
		#expect(plugin.contains("buildArguments += [\"-Xswiftc\", \"-DWEBUI_BUNDLE\"]"))
		// the scratch shape is a fourth root beside plain / abi / abi-worker
		#expect(plugin.contains("shape = \"bundle\""))
		#expect(plugin.contains("let scratch = scratchBase + \"/\" + shape"))
		// the ABI and worker defines ride the union grant, the same gates an island uses
		#expect(plugin.contains("if !capabilities.isEmpty {"))
		#expect(plugin.contains("buildArguments += [\"-Xswiftc\", \"-DWEBUI_CLIENT_ABI\"]"))
		#expect(plugin.contains("if capabilities.contains(\"worker\") {"))
		#expect(plugin.contains("buildArguments += [\"-Xswiftc\", \"-DWEBUI_CLIENT_WORKER\"]"))
		// the union grant: the closure's declared capabilities, shared layer excluded
		#expect(plugin.contains("func bundleUnionGrant(product: String, package: Package, shared: Set<String>) throws -> Set<String>"))
		#expect(plugin.contains("Self.moduleClosure(of: target).subtracting(shared).sorted()"))
		#expect(plugin.contains("capabilities.formUnion(try declaredCapabilities(product: module, package: package))"))
		#expect(plugin.contains("capabilities = try bundleUnionGrant(product: product, package: context.package, shared: shared)"))
		// declaredCapabilities resolves modules across the package graph (dependency modules too)
		#expect(plugin.contains("guard let target = Self.sourceTarget(named: product, in: package) else {"))
	}

	// MARK: - audits

	@Test("the island build links with a 64 MiB wasm linear-memory maximum")
	func islandBuildLinkMemoryMaximum() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the flag rides a target-platform toolset JSON (wasm link only — host
		// macro links reject `--max-memory`); wasm-ld records a 1024-page max.
		#expect(plugin.contains("\\\"-Xlinker\\\",\\\"--max-memory=67108864\\\""))
		#expect(plugin.contains("let toolsetPath = scratchBase + \"/memory-toolset.json\""))
		#expect(plugin.contains("\"--toolset\", toolsetPath,"))
	}

	@Test("bundle graph r2′ requires every closure capability module to declare an island")
	func bundleGraphR2Prime() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("r2′: a bundle owns exactly the capability modules of its closure"))
		#expect(plugin.contains("for bundle in bundleProducts {"))
		#expect(plugin.contains("which declares no Island, InteractiveIsland or ClientFeature"))
		#expect(plugin.contains("declare it shared (webui-islands.json / --shared-module)"))
		#expect(plugin.contains("graph audit: bundle \\(bundle.name) owns capability modules"))
		#expect(plugin.contains("let islandProducts = products.filter { $0.name.hasSuffix(\"Island\") }"))
		#expect(plugin.contains("let bundleProducts = products.filter { $0.name.hasSuffix(\"Bundle\") }"))
		// a bundle product is never a shared module
		#expect(plugin.contains("a bundle product, not a shared module"))
	}

	@Test("bundle symbol/export/import audits use the owner set, the exact surface and the union grant")
	func bundleSymbolExportImportAudits() throws {
		let plugin = try Self.source(Self.pluginPath)
		// symbol audit: foreign is any other island/bundle product's closure
		#expect(plugin.contains("where isProductTargetName(target.name) && target.name != product"))
		#expect(plugin.contains("capability modules another island or bundle product reaches"))
		// export audit: wire ∪ abiSurface(union grant) ∪ bundleExports, exactly
		#expect(plugin.contains("if isBundle {"))
		#expect(plugin.contains(".union(Self.bundleExports)"))
		#expect(plugin.contains("a bundle product must link WebUIClientRuntime"))
		#expect(plugin.contains("a bundle may not add a per-app @_expose"))
		#expect(plugin.contains("let declared = isBundle ? required : required.union(productExposed)"))
		#expect(plugin.contains("if isBundle || !capabilities.isEmpty {"))
		#expect(plugin.contains("isBundle ? \"bundle\" :"))
		#expect(plugin.contains("static let bundleExports: Set<String> = ["))
		#expect(plugin.contains("\"webui_bundle_info\""))
		// import audit: auditImports receives the union grant
		#expect(plugin.contains("let hostImports = try auditImports("))
		#expect(plugin.contains("capabilities: capabilities,"))
	}

	@Test("the name audit reads the bundle's declared islands list and resolves each member's name")
	func bundleNameAudit() throws {
		let plugin = try Self.source(Self.pluginPath)
		// C5-C-fix: the member set is the bundle's DECLARED islands list (the
		// `IslandBundle` conformer's `static var islands` body), not every
		// conformer in the module closure.
		#expect(plugin.contains("func auditIslandNames(product: String, package: Package) throws -> [String]"))
		#expect(plugin.contains("struct DeclaredBundleIslands"))
		#expect(plugin.contains("static func declaredBundleIslands(in text: String, path: String) -> [DeclaredBundleIslands]"))
		#expect(plugin.contains("static func islandsTypeList(tokens: [SourceToken], bodyOpenIndex: Int, bodyCloseIndex: Int) -> [String]?"))
		#expect(plugin.contains("parsed.conformances.contains(\"IslandBundle\")"))
		#expect(plugin.contains("if let bundleTarget = Self.sourceTarget(named: target.name, in: package) {"))
		#expect(plugin.contains("let useDeclared = bundleConformers > 0 && !complexList"))
		#expect(plugin.contains("has no simple declared islands list"))
		#expect(plugin.contains("falling back to the closure scan"))
		// each declared member must resolve to exactly one conformer in the closure
		#expect(plugin.contains("is not an Island/InteractiveIsland/ClientFeature conformer in \\(product)'s closure"))
		#expect(plugin.contains("matches more than one conformer in its dependency closure"))
		#expect(plugin.contains("declared member \\(conformer.typeName) (\\(conformer.path):\\(conformer.line)) does not declare a readable `static let name ="))
		// the conformer scan is the resolution table (dependency-target modules too)
		#expect(plugin.contains("for module in Self.moduleClosure(of: target).sorted() {"))
		#expect(plugin.contains("static func conformers(in text: String, path: String) -> [IslandConformer]"))
		#expect(plugin.contains("static func conformers(in target: SwiftSourceModuleTarget) -> [IslandConformer]"))
		#expect(plugin.contains("let protocols: Set<String> = [\"Island\", \"InteractiveIsland\", \"ClientFeature\"]"))
		#expect(plugin.contains("duplicate Island.name among the bundle's declared members"))
		#expect(plugin.contains("name audit: \\(members.count) member(s)"))
		#expect(plugin.contains("(declared islands list: \\(declaredSites.joined(separator: \", \")))"))
		#expect(plugin.contains("members: members"))
		// the scan is lexical: comments/strings masked, brace depth tracked
		#expect(plugin.contains("static func maskedStructure(_ characters: [Character]) -> [Character]"))
		#expect(plugin.contains("static func sourceTokens(_ characters: [Character], structure: [Character]) -> [SourceToken]"))
		// the name audit runs before the cross-build
		#expect(plugin.contains("let members = isBundle"))
		#expect(plugin.contains("? try auditIslandNames(product: product, package: context.package)"))
		// the closure-omitted over-report is gone: the declared path walks the
		// declared types, never the closure's conformer list as members.
		#expect(plugin.contains("for typeName in declaredTypes {"))
	}

	// MARK: - no bundle name-agreement rule (C5-A)

	@Test("a bundle has NO name-agreement rule: the per-island check never runs on a bundle")
	func bundleHasNoNameAgreementRule() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the per-island manifest-name check is called only under the non-bundle
		// guard; the bundle path keeps the literal + uniqueness name audit
		#expect(Self.occurrences(of: "if !isBundle {", in: plugin) == 1)
		let nonBundleGuard = try #require(plugin.range(of: "if !isBundle {"))
		#expect(plugin[nonBundleGuard.upperBound...].prefix(400).contains("try auditIslandManifestName("))
		#expect(Self.occurrences(of: "try auditIslandManifestName(", in: plugin) == 1)
		#expect(!plugin.contains("auditIslandManifestName(product: product, package: context.package)"))
		#expect(plugin.contains("let members = isBundle"))
		#expect(plugin.contains("? try auditIslandNames(product: product, package: context.package)"))
		#expect(plugin.contains("func auditIslandNames(product: String, package: Package) throws -> [String]"))
		// the bundle manifest name is the product-derived route name: no comparison
		// against any member's Island.name exists in the plugin
		#expect(plugin.contains("static func bundleName(for product: String) -> String"))
		#expect(plugin.contains("derivedName(for: product, suffix: \"Bundle\")"))
		#expect(plugin.contains("let name = overrides[product]"))
		#expect(plugin.contains("?? (isBundle ? Self.bundleName(for: product) : Self.capabilityName(for: product))"))
		#expect(!plugin.contains("bundle manifest name must"))
		#expect(!plugin.contains("bundle name must equal"))
		#expect(!plugin.contains("members.contains(name)"))
		// the bundle name audit stays literal + uniqueness only
		#expect(plugin.contains("does not declare a readable `static let name = \\\"…\\\"` literal"))
		#expect(plugin.contains("duplicate Island.name among the bundle's declared members"))
		// the usage header states both rules
		#expect(plugin.contains("a **bundle** product (`*Bundle`) has **no** agreement rule"))
		#expect(plugin.contains("must agree with **no** `Island.name`"))
	}

	// MARK: - manifest schema 2

	@Test("the plugin writes manifest schema 2 with a bundles array and bundle entries")
	func manifestSchemaTwo() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("private static let manifestSchema = 2"))
		#expect(plugin.contains("struct BundleEntry"))
		#expect(plugin.contains("\"bundles\": bundles,"))
		#expect(plugin.contains("\"members\": members,"))
		#expect(plugin.contains("bundles: builtBundles"))
		#expect(plugin.contains("existingBundles = root?[\"bundles\"] as? [[String: Any]] ?? []"))
		#expect(plugin.contains("replacedBundles = Set(builtBundles.map(\\.product))"))
		#expect(plugin.contains("bundles.sort { sortKey($0) < sortKey($1) }"))
		#expect(plugin.contains("return .bundle(BundleEntry("))
		#expect(plugin.contains("return .island(ManifestEntry("))
		// the doc comment documents schema 2 and both arrays
		#expect(plugin.contains("manifest schema, version 2:"))
		#expect(plugin.contains("\"schema\": 2,"))
		#expect(plugin.contains("## the bundle product"))
		#expect(plugin.contains("`bundles` is always written"))
	}

	@Test("the manifest reader and its schema constant moved to 2")
	func readerSchemaPin() throws {
		let reader = try Self.source("Sources/WebUIBuild/Islands.swift")
		#expect(reader.contains("public static let supportedSchema = 2"))
		#expect(reader.contains("static let minimumSchema = 1"))
		#expect(reader.contains("public struct Bundle: Sendable"))
		#expect(reader.contains("public let bundles: [Bundle]"))
		#expect(reader.contains("static let bundleRootKeys: Set<String> = [\"schema\", \"sdk\", \"islands\", \"bundles\"]"))
		#expect(reader.contains("static let bundleKeys: Set<String> = ["))
		#expect(reader.contains("static func bundle(from raw: [String: Any]) throws -> Bundle"))
		#expect(reader.contains("already declared by \\(previous)"))
	}

	// MARK: - shadow resolution (C4-G)

	@Test("the manifest writer shadows standalone islands whose name a bundle member owns")
	func manifestWriterShadowFilter() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the filter runs on the assembled arrays: after both appends (which include the
		// single-product merge rows) and before the sort, so a merge cannot re-add a
		// shadowed name while the bundle entry exists.
		let islandAppend = try #require(plugin.range(of: "islands.append(contentsOf: builtIslands.map(\\.json))"))
		let filterCall = try #require(plugin.range(of: "islands = Self.shadowedIslands(islands, bundles: bundles)"))
		let islandSort = try #require(plugin.range(of: "islands.sort { sortKey($0) < sortKey($1) }"))
		#expect(islandAppend.lowerBound < filterCall.lowerBound)
		#expect(filterCall.lowerBound < islandSort.lowerBound)
		// the rule: member names of every bundle entry; drop a standalone entry whose
		// name matches; keep every other entry; no bundles → no filtering.
		#expect(plugin.contains("private static func shadowedIslands("))
		#expect(plugin.contains("for bundle in bundles {"))
		#expect(plugin.contains("for member in bundle[\"members\"] as? [String] ?? [] {"))
		#expect(plugin.contains("memberNames.insert(member)"))
		#expect(plugin.contains("guard !memberNames.isEmpty else { return islands }"))
		#expect(plugin.contains("guard let name = entry[\"name\"] as? String else { return true }"))
		#expect(plugin.contains("return !memberNames.contains(name)"))
		// the reader stays strict: the shadow filter lives only in the writer — the load
		// path still refuses a manifest carrying both an island and a bundle member.
		let reader = try Self.source("Sources/WebUIBuild/Islands.swift")
		#expect(!reader.contains("shadowedIslands"))
		#expect(reader.contains("every name owns one route"))
		#expect(reader.contains("bundle member '\\(member)' in bundle \\(bundle.name) repeats a name"))
	}

	// MARK: - writer-side name validation (WA-HR3 L2) and the feature-only warning (WA-G3 N4)

	@Test("the writer validates the effective name before the cross-build and refuses name collisions (WA-HR3 L2)")
	func writerSideNameValidation() throws {
		let plugin = try Self.source(Self.pluginPath)
		// the route-segment rule mirrors the reader's (`Islands.swift` isRouteSegment).
		let reader = try Self.source("Sources/WebUIBuild/Islands.swift")
		#expect(reader.contains("static func isRouteSegment(_ name: String) -> Bool"))
		#expect(plugin.contains("static func isRouteSegment(_ name: String) -> Bool"))
		#expect(plugin.contains("which is not a route segment ([a-z0-9-]+) — every name owns one /__assets/webui-<name> route"))
		// the check runs before the build loop and before buildOne: a bad override
		// never burns the wasm cross-build.
		let nameCheck = try #require(plugin.range(of: "guard Self.isRouteSegment(name) else {"))
		let buildLoop = try #require(plugin.range(of: "for (index, product) in products.enumerated() {"))
		let buildOne = try #require(plugin.range(of: "let entry = try buildOne("))
		#expect(nameCheck.lowerBound < buildLoop.lowerBound)
		#expect(nameCheck.lowerBound < buildOne.lowerBound)
		// collisions are refused at write time, after the shadow filter and before the sort.
		let shadow = try #require(plugin.range(of: "islands = Self.shadowedIslands(islands, bundles: bundles)"))
		let collisions = try #require(plugin.range(of: "try Self.rejectNameCollisions(islands: islands, bundles: bundles, path: path)"))
		let sort = try #require(plugin.range(of: "islands.sort { sortKey($0) < sortKey($1) }"))
		#expect(shadow.lowerBound < collisions.lowerBound)
		#expect(collisions.lowerBound < sort.lowerBound)
		#expect(plugin.contains("private static func rejectNameCollisions("))
		#expect(plugin.contains("island name '\\(name)' repeats — every name owns one route (already declared by \\(previous)) — manifest not written to \\(path)"))
		#expect(plugin.contains("bundle name '\\(name)' repeats an island name — every name owns one route (already declared by \\(previous)) — manifest not written to \\(path)"))
		#expect(plugin.contains("bundle member '\\(member)' in bundle \\(name) repeats a name — every name owns one route (already declared by \\(previous)) — manifest not written to \\(path)"))
	}

	@Test("a feature-only bundle warns, naming the bundle (WA-G3 N4)")
	func featureOnlyBundleWarns() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("if !members.isEmpty, regionMembers == 0 {"))
		#expect(plugin.contains("WebUIIsland: WARNING \\(product): all \\(members.count) member(s) are ClientFeature — a feature-only bundle has no [data-webui-island] region"))
		#expect(plugin.contains("if conformer.isIslandDeclaration { regionMembers += 1 }"))
	}

	// MARK: - source access

	/// the plugin's source: `WebUIIslandPlugin.swift` split into tab-indented sibling
	/// `WebUIIslandPlugin+*.swift` files, so a monolith path reads its whole group,
	/// filenames sorted and joined with a newline. every other path reads one file.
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
