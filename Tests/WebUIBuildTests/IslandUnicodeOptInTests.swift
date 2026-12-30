import Foundation
import Testing
import WebUIBuild

// tests for the unicode-free opt-in (C1-C) and its lean-symbol rule (C1-D): the
// pure `IslandUnicodeAudit` matcher over `llvm-nm` symbol names, its
// prefix/substring families, the GOT stub wrapper, and the plugin source pins
// for the two opt-in doors (`webui-islands.json` `unicodeFree`,
// `--unicode-free`/`--no-unicode-free`), the `-DWEBUI_UNICODE_FREE` define, the
// scratch shape, the folded lean-audit enforcement (fails closed) and the
// mirrored symbol table.
@Suite("unicode-free opt-in")
struct IslandUnicodeOptInTests {

	// MARK: - fixtures: the C1-A baseline symbol names

	/// the `swift_stdlib_symbols` names the C1-A spike measured on the
	/// unstripped `WebUIWidthProbeIsland` artifact (12 accessors, the nfd data
	/// symbol, and the hashing-parameters seed).
	static let c1aSwiftStdlibSymbols: [String] = [
		"_swift_stdlib_getBinaryProperties",
		"_swift_stdlib_getComposition",
		"_swift_stdlib_getDecompositionEntry",
		"_swift_stdlib_getGraphemeBreakProperty",
		"_swift_stdlib_getMapping",
		"_swift_stdlib_getMphIdx",
		"_swift_stdlib_getNormData",
		"_swift_stdlib_getNumericType",
		"_swift_stdlib_getScalarBitArrayIdx",
		"_swift_stdlib_getSpecialMapping",
		"_swift_stdlib_isExtendedPictographic",
		"_swift_stdlib_isInCB_Consonant",
		"_swift_stdlib_nfd_decompositions",
		"$es32_swift_stdlib_Hashing_parameters_WZ",
	]

	/// the unicode entries of `key_stdlib_symbols_present` (the normalization
	/// compare/hash path).
	static let c1aKeyUnicodeSymbols: [String] = [
		"$es18_stringCompareSlow",
		"$es16_StringGutsSliceV15_normalizedHash4intoys6HasherVz_tF",
		"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
	]

	/// the non-unicode `key_stdlib_symbols_present` entries: String-keyed
	/// dictionaries and the JSON parser are the *cause* of the table link, not
	/// unicode-table symbols themselves, so the audit must not flag them.
	static let c1aNonUnicodeSymbols: [String] = [
		"$es17_NativeDictionaryVSS_9WebUIWire9JSONValueO",
		"$es11_SetStorageCSS_Tg5",
		"$e9WebUIWire10JSONParser",
	]

	// MARK: - the matcher

	@Test("the C1-A baseline symbol names produce the 17 unicode-table violations")
	func violationsFromC1ABaseline() {
		let symbols = Self.c1aSwiftStdlibSymbols + Self.c1aKeyUnicodeSymbols + Self.c1aNonUnicodeSymbols
		let violations = IslandUnicodeAudit.violations(in: symbols)
		let expected = (Self.c1aSwiftStdlibSymbols + Self.c1aKeyUnicodeSymbols).sorted()
		#expect(violations == expected)
		#expect(violations.count == 17)
		for symbol in Self.c1aNonUnicodeSymbols {
			#expect(!violations.contains(symbol), "non-unicode symbol \(symbol) was flagged")
		}
	}

	@Test("a clean symbol list yields no violations")
	func cleanListIsEmpty() {
		let clean = [
			"$e9WebUIWire8ViewNodeV5groupyACSayACGFZ",
			"$e9WebUIWire3TagV3divACvpZ",
			"$es23_ContiguousArrayStorageCfD9WebUIWire3TagV",
			"memcmp",
			"_start",
			"__stdio_write",
		]
		#expect(IslandUnicodeAudit.violations(in: clean).isEmpty)
		#expect(IslandUnicodeAudit.violations(in: []).isEmpty)
	}

	@Test("prefix entries match the start of a symbol and nothing looser")
	func prefixMatching() {
		#expect(IslandUnicodeAudit.isViolation("_swift_stdlib_getNormData"))
		#expect(IslandUnicodeAudit.isViolation("_swift_stdlib_nfd_decompositions"))
		#expect(IslandUnicodeAudit.isViolation("$es32_swift_stdlib_Hashing_parameters_WZ"))
		// the trailing underscore is part of the prefix: `_swift_stdlibX` is not a table symbol.
		#expect(!IslandUnicodeAudit.isViolation("_swift_stdlibX"))
		// a mid-symbol match is not a prefix hit.
		#expect(!IslandUnicodeAudit.isViolation("prefix_swift_stdlib_getNormData"))
		// the mangling length is part of the prefix: another module length is not the seed.
		#expect(!IslandUnicodeAudit.isViolation("$es30_swift_stdlib_Hashing_parameters_WZ"))
	}

	@Test("substring entries match anywhere in a symbol")
	func substringMatching() {
		#expect(IslandUnicodeAudit.isViolation("$es18_stringCompareSlow33_835F230159459CFFE280B5F8E69D8077LL__9expectingSbSRys5UInt8VG_AFs23_StringComparisonResultOtF"))
		#expect(IslandUnicodeAudit.isViolation("wrapper_stringCompareSlow_suffix"))
		#expect(IslandUnicodeAudit.isViolation("prefixnormalizedHashSuffix"))
		#expect(IslandUnicodeAudit.isViolation("prefixhasNormalizationBoundarySuffix"))
		// partial words are not the family.
		#expect(!IslandUnicodeAudit.isViolation("stringCompare"))
		#expect(!IslandUnicodeAudit.isViolation("normalizationBoundary"))
	}

	@Test("the GOT stub wrapper is stripped before matching")
	func gotStubWrapperMatchesLikeItsSymbol() {
		#expect(IslandUnicodeAudit.isViolation("GOT.data.internal._swift_stdlib_nfd_decompositions"))
		#expect(IslandUnicodeAudit.isViolation("GOT.data.internal.$es32_swift_stdlib_Hashing_parameters_Wz"))
		#expect(!IslandUnicodeAudit.isViolation("GOT.data.internal.$e18WebUIClientRuntime11FrameBuffer33_F4D96C326655BBEEBD81DBA710822C54LLO6bufferSvvpZ"))
	}

	@Test("violations are deduplicated and sorted independent of nm order")
	func dedupAndDeterministicOrder() {
		let first = [
			"_swift_stdlib_getNormData",
			"_swift_stdlib_getNormData",
			"$es18_stringCompareSlow",
			"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
		]
		let second = Array(first.reversed())
		let a = IslandUnicodeAudit.violations(in: first)
		let b = IslandUnicodeAudit.violations(in: second)
		#expect(a == b)
		#expect(a == a.sorted())
		#expect(a.count == 3)
	}

	@Test("the helper exposes the canonical prefix and substring tables")
	func helperTables() {
		#expect(IslandUnicodeAudit.forbiddenPrefixes == ["_swift_stdlib_", "$es32_swift_stdlib_"])
		#expect(IslandUnicodeAudit.forbiddenSubstrings == [
			"stringCompareSlow",
			"normalizedHash",
			"hasNormalizationBoundary",
		])
	}

	// MARK: - plugin pins

	@Test("the plugin declares both unicode-free verb flags and the json key")
	func pluginDeclaresOptInDoors() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("case \"--unicode-free\":"))
		#expect(plugin.contains("unicodeFreeFlags.append(next)"))
		#expect(plugin.contains("--unicode-free needs a product name"))
		#expect(plugin.contains("case \"--no-unicode-free\":"))
		#expect(plugin.contains("noUnicodeFree = true"))
		#expect(plugin.contains("unicodeFreeSelected = true"))
		#expect(plugin.contains("pushedBackFlag = next"))
		#expect(plugin.contains("unicodeFreeProducts.formUnion(products)"))
		#expect(plugin.contains("[--unicode-free <Product>]... [--no-unicode-free]"))
		#expect(plugin.contains("## the unicode-free opt-in (C1-C)"))
		// webui-islands.json reader: absent key = none, wrong shape names the key/entry
		#expect(plugin.contains("let declaredUnicodeFree = try Self.readUnicodeFreeDeclaration(packageRoot: context.package.directoryURL.path)"))
		#expect(plugin.contains("static func readUnicodeFreeDeclaration(packageRoot: String) throws -> [String]"))
		#expect(plugin.contains("root[\"unicodeFree\"]"))
		#expect(plugin.contains("key \\\"unicodeFree\\\" must be an array of product names"))
		#expect(plugin.contains("key \\\"unicodeFree\\\" entry \\(index) must be a non-empty product name"))
		// effective set: json entries unless --no-unicode-free, unioned with every flag
		#expect(plugin.contains("static func effectiveUnicodeFreeProducts("))
		#expect(plugin.contains("if !noUnicodeFree {"))
		#expect(plugin.contains("effective.formUnion(declared)"))
		#expect(plugin.contains("is not an island or bundle product"))
		#expect(plugin.contains("--unicode-free names '\\(name)', which is not an island or bundle product"))
		#expect(plugin.contains("unicodeFree: unicodeFreeProducts.contains(product)"))
		#expect(plugin.contains("let unicodeFreeNominated = try Self.effectiveUnicodeFreeProducts("))
	}

	@Test("an opted-in product builds with -DWEBUI_UNICODE_FREE in its own scratch shape")
	func pluginDefinesAndScratchShape() throws {
		let plugin = try Self.source(Self.pluginPath)
		#expect(plugin.contains("if unicodeFree {"))
		#expect(plugin.contains("buildArguments += [\"-Xswiftc\", \"-DWEBUI_UNICODE_FREE\"]"))
		#expect(plugin.contains("let shapeSuffix = (unicodeFree ? \"-unicode-free\" : \"\") + (noStrip ? \"-fault-injection\" : \"\")"))
		#expect(plugin.contains("let scratch = scratchBase + \"/\" + shape + shapeSuffix"))
		#expect(plugin.contains("unicodeFree ? \" [unicode-free]\" : \"\""))
		#expect(plugin.contains("unicodeFree: Bool"))
	}

	@Test("the unicode-free audit is folded into the lean-symbol audit and fails closed")
	func pluginAuditPlacementAndMessage() throws {
		let plugin = try Self.source(Self.pluginPath)
		// one enforcement site (C1-D): the C1-C separate step is gone. the lean
		// audit reads the opt-in and passes `--unicode-free` to the tool, whose
		// rule table applies the conditional `unicode-table` row.
		#expect(!plugin.contains("auditUnicodeSymbols"))
		#expect(plugin.contains("func auditLeanSymbols("))
		#expect(Self.occurrences(of: "func auditLeanSymbols(", in: plugin) == 1)
		#expect(plugin.contains("unicodeFree: Bool"))
		#expect(plugin.contains("audit.arguments?.append(\"--unicode-free\")"))
		let toolArguments = try #require(plugin.range(of: "\"wasm\", \"--lean-audit\", \"--symbols\", \"-\", \"--product\", product"))
		let unicodeFlag = try #require(plugin.range(of: "audit.arguments?.append(\"--unicode-free\")"))
		#expect(toolArguments.lowerBound < unicodeFlag.lowerBound)
		let auditCall = try #require(plugin.range(of: "try auditLeanSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, unicodeFree: unicodeFree)"))
		let stripCall = try #require(plugin.range(of: "\"wasm\", \"--strip-input\", builtArtifact, \"--strip-output\", stripped"))
		#expect(auditCall.lowerBound < stripCall.lowerBound)
		// the tool prints the rule + symbol + product; the plugin prints the
		// failure and the remedy when the unicode-table rule fired
		#expect(plugin.contains("output.contains(\"(rule unicode-table)\")"))
		#expect(plugin.contains("make the graph byte-clean per ISLANDS §9"))
		#expect(plugin.contains("lean-symbol audit FAILED — '\\(product)' carries host-only or unicode-table symbols (see violations above)"))
		#expect(plugin.contains("WebUIIslandError.artifactViolation(\"\\(product) carries host-only or unicode-table lean symbols\")"))
		// fail-closed: an opted-in product with no llvm-nm or an empty listing
		// fails naming the product; SKIPPED is reserved for a product that did
		// not opt in.
		#expect(plugin.contains("guard unicodeFree else {"))
		#expect(plugin.contains("lean-symbol audit SKIPPED (no llvm-nm; set WEBUI_LLVM_NM)"))
		#expect(plugin.contains("lean-symbol audit FAILED for \\(product): no llvm-nm to read the name section (set WEBUI_LLVM_NM)"))
		#expect(plugin.contains("lean-symbol audit FAILED for \\(product): llvm-nm reported no symbols"))
		#expect(plugin.contains("Self.run(nm, [\"--defined-only\", artifact])"))
		// the stale-tool cross-check: a tool that skipped the conditional row
		// still fails closed through the pinned mirror, naming product + symbol
		#expect(plugin.contains("static func unicodeTableViolations(in listing: String) -> [String]"))
		#expect(plugin.contains("Self.unicodeTableViolations(in: listing)"))
		#expect(plugin.contains("the audit tool skipped the unicode-table rule"))
		#expect(plugin.contains("  unicode-table: \\(symbol)"))
		// the rule row carries the oracle's lists; the audit skips it unless
		// the product opted in
		let audit = try Self.source("Sources/WebUIBuild/LeanSymbolAudit.swift")
		#expect(audit.contains("name: \"unicode-table\""))
		#expect(audit.contains("prefixes: IslandUnicodeAudit.forbiddenPrefixes"))
		#expect(audit.contains("substrings: IslandUnicodeAudit.forbiddenSubstrings"))
		#expect(audit.contains("if rule.scope == .unicodeFree && !unicodeFree { continue }"))
	}

	@Test("the plugin mirrors the helper's forbidden tables and predicate")
	func pluginMirrorsHelperTables() throws {
		let plugin = try Self.source(Self.pluginPath)
		// exact array blocks built from the helper's canonical constants, so a
		// change to one side fails here until the mirror is updated.
		let prefixesBlock = "private static let unicodeFreeForbiddenPrefixes: [String] = [\n"
			+ IslandUnicodeAudit.forbiddenPrefixes.map { "\t\t\"\($0)\"," }.joined(separator: "\n")
			+ "\n\t]"
		let substringsBlock = "private static let unicodeFreeForbiddenSubstrings: [String] = [\n"
			+ IslandUnicodeAudit.forbiddenSubstrings.map { "\t\t\"\($0)\"," }.joined(separator: "\n")
			+ "\n\t]"
		#expect(plugin.contains(prefixesBlock))
		#expect(plugin.contains(substringsBlock))
		#expect(plugin.contains("private static func isUnicodeTableSymbol(_ symbol: String) -> Bool"))
		#expect(plugin.contains("if name.hasPrefix(wrapper) { name.removeFirst(wrapper.count) }"))
		#expect(plugin.contains("if unicodeFreeForbiddenPrefixes.contains(where: { name.hasPrefix($0) }) { return true }"))
		#expect(plugin.contains("return unicodeFreeForbiddenSubstrings.contains(where: { name.contains($0) })"))
	}

	@Test("the plugin mirrors the 25 host-only lean rules byte-for-byte")
	func pluginMirrorsHostOnlyLeanRules() throws {
		let plugin = try Self.source(Self.pluginPath)
		let hostOnly = LeanSymbolAuditReport.rules.filter {
			!$0.isFamily && $0.tier == .enforced && $0.scope == .all
		}
		#expect(hostOnly.count == 25)
		let tab = String(UnicodeScalar(9))
		let indent = tab + tab
		let block = "static let leanHostOnlyRules: [LeanHostOnlyRule] = [\n"
			+ hostOnly.map {
				indent + "LeanHostOnlyRule(name: \"\($0.name)\", prefix: \"\($0.prefix)\"),"
			}.joined(separator: "\n")
			+ "\n" + tab + "]"
		#expect(plugin.contains(block))
		// C6-B closed the C2-F table gaps: both rows carry their real mangled
		// lengths (12 and 14) in the model table and in the plugin mirror.
		#expect(hostOnly.contains { $0.name == "CascadeLayer" && $0.prefix == "$e9WebUIWire12CascadeLayer" })
		#expect(hostOnly.contains { $0.name == "ClassNameAudit" && $0.prefix == "$e9WebUIWire14ClassNameAudit" })
		#expect(block.contains("LeanHostOnlyRule(name: \"CascadeLayer\", prefix: \"$e9WebUIWire12CascadeLayer\"),"))
		#expect(block.contains("LeanHostOnlyRule(name: \"ClassNameAudit\", prefix: \"$e9WebUIWire14ClassNameAudit\"),"))
		// the mirror predicate + the fail-closed cross-check wiring.
		#expect(plugin.contains("struct LeanHostOnlyRule {"))
		#expect(plugin.contains("private static func isLeanHostOnlySymbol(_ symbol: String) -> Bool"))
		#expect(plugin.contains("static func leanHostOnlyViolations(in listing: String) -> [String]"))
		#expect(plugin.contains("let missedHostOnly = Self.leanHostOnlyViolations(in: listing)"))
		#expect(plugin.contains("the audit tool skipped a host-only rule"))
		// the usage header states the 26-row arithmetic.
		#expect(plugin.contains("is 26 rows — 25 host-only mangled-type rows plus the conditional `unicode-table`"))
		#expect(plugin.contains("(26 rules: 25 host-only + 1 unicode-free\n/// skipped|enforced)"))
		#expect(!plugin.contains("24th rule"))
	}

	// MARK: - source access

	private static let pluginPath = "Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift"

	/// a source read: the split monoliths (`WebUIIslandPlugin.swift`, `WebUIBudgetPlugin.swift`,
	/// `Assets.swift`, `KernelFreeze.swift`) are now `Name.swift` plus `Name+*.swift` siblings,
	/// so a monolith path returns its whole group in sorted filename order joined with a
	/// newline. every other path reads one file.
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
