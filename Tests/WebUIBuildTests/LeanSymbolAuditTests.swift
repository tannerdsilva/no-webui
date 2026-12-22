import Foundation
import Testing
import WebUIBuild

// tests for the lean-symbol audit gate (C0-B): the pure matcher over
// `llvm-nm --defined-only` symbol names, the prefix table with its enforced and
// deferred tiers, the violation/pending message formats, and the
// `WebUITool wasm --lean-audit` sub-verb. violation fixtures come first — a
// host-only prefix must be flagged with the exact symbol, module and product.
struct LeanSymbolAuditTests {

	// MARK: - fixtures

	static let enforcedPrefixes: [String] = [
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
	]

	static let deferredPrefixes: [String: String] = [:]

	// MARK: - enforcement fixtures

	@Test("a host-only enforced prefix is flagged with symbol, module and product")
	func enforcedHitNamesSymbolModuleProduct() throws {
		let symbol = "$e9WebUIWire13DiffExclusionO7exclude8againstyS2SF"
		let listing = """
		0000000000000120 T $e9WebUIWire8ViewNodeV5groupyACSayACGFZ
		0000000000000180 T \(symbol)
		"""
		let report = LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUIWidthProbeIsland")
		#expect(!report.passed)
		#expect(report.defined == 2)
		#expect(report.enforced.count == 1)
		let hit = try #require(report.enforced.first)
		#expect(hit.symbol == symbol)
		#expect(hit.module == "WebUIWire")
		#expect(hit.rule.name == "DiffExclusion")
		#expect(hit.rule.prefix == "$e9WebUIWire13DiffExclusion")
		#expect(report.text().contains("lean-symbol violation: \(symbol) (module WebUIWire) in WebUIWidthProbeIsland"))
	}

	@Test("a clean symbol list passes with zero enforced and zero deferred hits")
	func cleanListPasses() throws {
		// `appendStyleDeclaration` contains the substring "StyleDecl" but is a
		// wire function, not the host-only StyleDecl type — a substring match on
		// the bare type name would wrongly flag it, so the gate matches the
		// mangled type token, not the keyword.
		let listing = """
		0000000000000000 T $e9WebUIWire22appendStyleDeclaration8existing11declarationS2S_SStF
		0000000000000008 T $e9WebUIWire8ViewNodeV5groupyACSayACGFZ
		0000000000000010 T $e9WebUIWire9ClassNameV4nameSSvg
		0000000000000018 T memcpy
		"""
		let report = LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUICounterIsland")
		#expect(report.passed)
		#expect(report.defined == 4)
		#expect(report.enforced.isEmpty)
		#expect(report.deferred.isEmpty)
		#expect(report.text().contains("lean-symbol audit: WebUICounterIsland"))
		#expect(!report.text().contains("lean-symbol violation:"))
	}

	@Test("the harvest vocabulary prefixes fail as enforced violations")
	func harvestVocabularyPrefixesAreEnforced() throws {
		let descriptorSymbol = "$e9WebUIWire16IslandDescriptorVWOc"
		let manifestSymbol = "$e9WebUIWire16DocumentManifestV6record6island7resizesyAA16IslandDescriptorV_SbtF"
		let listing = """
		0000000000000000 T \(descriptorSymbol)
		0000000000000008 T \(manifestSymbol)
		"""
		let report = LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUIEditorIsland")
		#expect(!report.passed)
		#expect(report.enforced.count == 3)  // IslandDescriptor + DocumentManifest + IslandDescriptor in the manifest signature
		#expect(report.deferred.isEmpty)
		#expect(report.text().contains("lean-symbol violation: \(descriptorSymbol) (module WebUIWire) in WebUIEditorIsland"))
		#expect(report.text().contains("lean-symbol violation: \(manifestSymbol) (module WebUIWire) in WebUIEditorIsland"))
		#expect(!report.text().contains("lean-symbol pending"))
		for hit in report.enforced where hit.rule.name == "IslandDescriptor" {
			#expect(hit.rule.tier == .enforced)
			#expect(hit.rule.owner == nil)
		}
		for hit in report.enforced where hit.rule.name == "DocumentManifest" {
			#expect(hit.rule.tier == .enforced)
			#expect(hit.rule.owner == nil)
		}
	}

	@Test("fenced StyleDecl and CSSProperty prefixes now fail as enforced")
	func fencedStylePrefixesAreEnforced() throws {
		let styleSymbol = "$e9WebUIWire9StyleDeclO10rawIfValidyACSgAA11CSSPropertyO_SStFZ"
		let report = LeanSymbolAuditReport.audit(symbols: [styleSymbol], product: "WebUICanvaWorkspaceIsland")
		#expect(!report.passed)
		#expect(report.deferred.isEmpty)
		let styleHits = report.enforced.filter { $0.rule.name == "StyleDecl" }
		#expect(styleHits.count == 1)
		let cssHits = report.enforced.filter { $0.rule.name == "CSSProperty" }
		#expect(cssHits.count == 1)
		#expect(report.text().contains("lean-symbol violation: \(styleSymbol) (module WebUIWire) in WebUICanvaWorkspaceIsland"))
	}

	@Test("the html-string helpers fail as enforced while the typed fold stays clean")
	func htmlStringSplitRulesAreEnforced() throws {
		let removed = [
			"$e9WebUIWire15parseOpeningTagySS4name_SayAA10ParsedAttrVG5attrstSgSSF",
			"$e9WebUIWire20parseAttributeStringySayAA10ParsedAttrVGSSF",
			"$e9WebUIWire13serializeAttrySSAA06ParsedD0VF",
			"$e9WebUIWire19mergedAttributeText4base8incomingS2S_SStF",
			"$e9WebUIWire22trimmingHTMLWhitespaceyS2SF",
			"$e9WebUIWire10HTMLBufferV21writeMergedAttributes33_5A081F042BCDEEC8E340B782AC15E871LL4base8incomingySS_SStF",
		]
		let report = LeanSymbolAuditReport.audit(symbols: removed, product: "WebUIWidthProbeIsland")
		#expect(!report.passed)
		#expect(report.enforced.count == removed.count)
		#expect(report.deferred.isEmpty)
		for ruleName in [
			"parseOpeningTag", "parseAttributeString", "serializeAttr",
			"mergedAttributeText", "trimmingHTMLWhitespace", "writeMergedAttributes",
		] {
			let hit = try #require(
				report.enforced.first { $0.rule.name == ruleName },
				"missing enforced hit for \(ruleName)"
			)
			#expect(hit.rule.tier == .enforced)
			#expect(hit.rule.note?.contains("C2-C html-string split") == true)
			#expect(hit.rule.note?.contains("typed-bag fold") == true)
		}
		// the typed element-bag fold the split retains, plus the byte-level
		// replacements: none of these symbols may trip a rule.
		let retained = [
			"$e9WebUIWire15mergeAttributes4base8incomingSayAA10ParsedAttrVGAGn_AGtF",
			"$e9WebUIWire13mergeSmallBag33_F5EB19A169B653EF7738B730323EFCA1LL4base8incomingSayAA10ParsedAttrVGAHn_AHtF",
			"$e9WebUIWire15appendClassList8existing8incomingS2S_SStF",
			"$e9WebUIWire16ElementAttributeO12appendParsed4intoySayAA0F4AttrVGz_tF",
			"$e9WebUIWire16ElementAttributeO12appendParsed4into5scopeySayAA0F4AttrVGz_AA7IDTokenVtF",
			"$e9WebUIWire20appendSerializedAttr_4intoyAA06ParsedE0V_Says5UInt8VGztF",
			"$e9WebUIWire20routingAttributeTextySSSayAA07ElementD0OGF",
			"$e9WebUIWire23mergedAttributeTextBytes4base8incomingS2S_SStF",
			"$e9WebUIWire20scanAttributeBytesySayAA10ParsedAttrVGAG10start3end17stopAtGreaterThanSbtF",
			"$e9WebUIWire19scanOpeningTagBytesySS4name_SayAA10ParsedAttrVG5attrstSgSayS4UInt8VGF",
		]
		let clean = LeanSymbolAuditReport.audit(symbols: retained, product: "WebUIWidthProbeIsland")
		#expect(clean.passed)
		#expect(clean.enforced.isEmpty)
		#expect(clean.deferred.isEmpty)
	}

	@Test("an enforced hit fails with the artifact name in the violation")
	func enforcedHitFailsNamingProduct() throws {
		let symbol = "$e9WebUIWire13StyleCompilerO7compileyS2SF"
		let listing = "0000000000000000 T \(symbol)"
		let report = LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUIChartIsland")
		#expect(!report.passed)
		#expect(report.text().contains("lean-symbol violation: \(symbol) (module WebUIWire) in WebUIChartIsland"))
	}

	// MARK: - reference shapes

	@Test("same-module AA abbreviations and stdlib specializations are flagged")
	func referenceShapesAreFlagged() throws {
		let abbreviated = "$e9WebUIWire8ViewNodeV11renderChunk_4into9seedScope10harvestingyAA05ArenaF0C_AA10HTMLBufferVzAA7IDTokenVAA16DocumentManifestVSgztFZ"
		let specialized = "$es23_ContiguousArrayStorageCfD9WebUIWire9StyleDeclOSg_Tgq5"
		let abbreviatedStyle = "$e9WebUIWire9StyleDeclO10rawIfValidyACSgAA11CSSPropertyO_SStFZ"
		let report = LeanSymbolAuditReport.audit(symbols: [abbreviated, specialized, abbreviatedStyle], product: "WebUICanvaWorkspaceIsland")
		#expect(!report.passed)
		let documentHits = report.enforced.filter { $0.rule.name == "DocumentManifest" }
		#expect(documentHits.count == 1)
		#expect(documentHits.first?.symbol == abbreviated)
		let styleHits = report.enforced.filter { $0.rule.name == "StyleDecl" }
		#expect(styleHits.count == 2)
		#expect(styleHits.map(\.symbol).contains(specialized))
		let cssHits = report.enforced.filter { $0.rule.name == "CSSProperty" }
		#expect(cssHits.count == 1)
		#expect(cssHits.first?.symbol == abbreviatedStyle)
	}

	@Test("module names other than WebUIWire are matched for DocumentAttributes")
	func moduleNameComesFromTheTable() throws {
		let symbol = "$e11WebUIServer18DocumentAttributesV6headerS2Svg"
		let report = LeanSymbolAuditReport.audit(symbols: [symbol], product: "WebUIChartIsland")
		#expect(!report.passed)
		let hit = try #require(report.enforced.first)
		#expect(hit.module == "WebUIServer")
		#expect(report.text().contains("lean-symbol violation: \(symbol) (module WebUIServer) in WebUIChartIsland"))
	}

	// MARK: - prefix table

	@Test("the prefix table carries the host-only vocabulary with enforced and deferred tiers")
	func prefixTableCarriesHostOnlyVocabulary() throws {
		let rules = LeanSymbolAuditReport.rules
		let prefixes = Dictionary(uniqueKeysWithValues: rules.map { ($0.prefix, $0) })
		#expect(prefixes.count == rules.count, "duplicate prefix in the lean-symbol table")
		for prefix in Self.enforcedPrefixes {
			let rule = try #require(prefixes[prefix], "missing enforced prefix \(prefix)")
			#expect(rule.tier == .enforced)
			#expect(rule.owner == nil)
		}
		#expect(Self.deferredPrefixes.isEmpty)
		#expect(LeanSymbolAuditReport.deferredRules.isEmpty)
		for (prefix, owner) in Self.deferredPrefixes {
			let rule = try #require(prefixes[prefix], "missing deferred prefix \(prefix)")
			#expect(rule.tier == .deferred(owner: owner))
			#expect(rule.owner == owner)
		}
		// no enforced rule is also deferred, and every deferred row names its child
		for rule in rules {
			if case .deferred(let owner) = rule.tier {
				#expect(!owner.isEmpty)
				#expect(!Self.enforcedPrefixes.contains(rule.prefix))
			}
		}
		// the table's declared prefix must agree with the mangling lengths:
		// a free function/type is `$e<moduleLen><module><nameLen><name>`; a
		// nominal-type member carries the type token between them
		// (`$e9WebUIWire10HTMLBufferV21writeMergedAttributes`). the module
		// head and the name tail must both match, otherwise the rule matches
		// nothing and is dead
		for rule in rules {
			let head = "$e\(rule.module.count)\(rule.module)"
			#expect(
				rule.prefix.hasPrefix(head),
				"bad mangled module head \(rule.prefix) for \(rule.module).\(rule.name)"
			)
			#expect(
				rule.prefix.hasSuffix("\(rule.name.count)\(rule.name)"),
				"bad mangled name tail \(rule.prefix) for \(rule.module).\(rule.name)"
			)
		}
		// the rule-count pin: 17 rows before the C2-C html-string split, plus
		// the five string helpers and the host-gated HTMLBuffer method.
		#expect(LeanSymbolAuditReport.enforcedRules.count == 23)
		#expect(LeanSymbolAuditReport.enforcedRules.count == rules.count)
	}

	@Test("no deferred rows remain and the harvest vocabulary is enforced")
	func deferredRowsClearedAndHarvestRowsEnforced() {
		let owners = Set(LeanSymbolAuditReport.rules.compactMap(\.owner))
		#expect(owners.isEmpty)
		let styleDecl = LeanSymbolAuditReport.rules.first { $0.name == "StyleDecl" }
		#expect(styleDecl?.owner == nil)
		#expect(styleDecl?.tier == .enforced)
		let cssProperty = LeanSymbolAuditReport.rules.first { $0.name == "CSSProperty" }
		#expect(cssProperty?.owner == nil)
		#expect(cssProperty?.tier == .enforced)
		let islandDescriptor = LeanSymbolAuditReport.rules.first { $0.name == "IslandDescriptor" }
		#expect(islandDescriptor?.owner == nil)
		#expect(islandDescriptor?.tier == .enforced)
		let documentManifest = LeanSymbolAuditReport.rules.first { $0.name == "DocumentManifest" }
		#expect(documentManifest?.owner == nil)
		#expect(documentManifest?.tier == .enforced)
	}

	// MARK: - nm listing parser

	@Test("the nm listing parser extracts defined symbols and ignores noise")
	func nmListingParserExtractsSymbols() {
		let listing = "\n  0000000000000010 T $e9WebUIWire9ClassNameV4nameSSvg\n  U someUndefinedSymbol\n  $e9WebUIWire8ViewNodeV\n  \n"
		let symbols = LeanSymbolAuditReport.symbols(fromNMListing: listing)
		#expect(symbols == ["$e9WebUIWire9ClassNameV4nameSSvg", "$e9WebUIWire8ViewNodeV"])
	}

	// MARK: - json

	@Test("the json report carries product, defined count, passed and per-tier hits")
	func jsonReportShape() throws {
		let symbol = "$e9WebUIWire13DiffExclusionO7exclude8againstyS2SF"
		let report = LeanSymbolAuditReport.audit(nmListing: "0000000000000008 T \(symbol)", product: "WebUIEditorIsland")
		let data = Data(report.jsonString().utf8)
		let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(root["schema"] as? Int == 1)
		#expect(root["product"] as? String == "WebUIEditorIsland")
		#expect(root["defined"] as? Int == 1)
		#expect(root["passed"] as? Bool == false)
		let enforced = try #require(root["enforced"] as? [[String: Any]])
		#expect(enforced.count == 1)
		#expect(enforced[0]["symbol"] as? String == symbol)
		#expect(enforced[0]["module"] as? String == "WebUIWire")
		#expect(enforced[0]["rule"] as? String == "DiffExclusion")
		#expect(enforced[0]["prefix"] as? String == "$e9WebUIWire13DiffExclusion")
		let deferredRules = try #require((root["rules"] as? [String: Any])?["deferred"] as? [[String: Any]])
		#expect(deferredRules.isEmpty)
	}

	// MARK: - tool CLI

	static var toolAvailable: Bool { toolURL() != nil }
	static let unavailable: Comment = "WebUITool not built — run `swift build` first"

	static func toolURL() -> URL? {
		let root = ".build/out/Products"
		if let entries = try? FileManager.default.contentsOfDirectory(atPath: root) {
			for dir in entries.sorted() {
				let candidate = root + "/" + dir + "/WebUITool"
				if FileManager.default.isExecutableFile(atPath: candidate) {
					return URL(fileURLWithPath: candidate)
				}
			}
		}
		for legacy in [".build/debug/WebUITool", ".build/release/WebUITool"] {
			if FileManager.default.isExecutableFile(atPath: legacy) {
				return URL(fileURLWithPath: legacy)
			}
		}
		return nil
	}

	func runTool(_ args: [String]) throws -> (status: Int32, out: String) {
		let url = try #require(Self.toolURL(), "\(Self.unavailable)")
		let process = Process()
		process.executableURL = url
		process.arguments = ["wasm"] + args
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		process.waitUntilExit()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
	}

	func writeListing(_ listing: String, name: String) throws -> String {
		let path = NSTemporaryDirectory() + "lean-symbols-\(name)-\(UUID().uuidString).txt"
		try listing.write(toFile: path, atomically: true, encoding: .utf8)
		return path
	}

	@Test("the lean-audit verb fails on an enforced hit naming symbol, module and product",
	      .enabled(if: toolAvailable, unavailable))
	func cliFailsOnEnforcedHit() throws {
		let symbol = "$e9WebUIWire13StyleCompilerO7compileyS2SF"
		let path = try writeListing("0000000000000010 T \(symbol)\n", name: "enforced")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let (status, out) = try runTool(["--lean-audit", "--symbols", path, "--product", "WebUIChartIsland"])
		#expect(status == 1)
		#expect(out.contains("lean-symbol violation: \(symbol) (module WebUIWire) in WebUIChartIsland"))
		#expect(out.contains("lean-symbol audit: WebUIChartIsland"))
	}

	@Test("the lean-audit verb fails on the former deferred island descriptor prefix",
	      .enabled(if: toolAvailable, unavailable))
	func cliFailsOnHarvestPrefix() throws {
		let descriptorSymbol = "$e9WebUIWire16IslandDescriptorVWOc"
		let listing = """
		0000000000000000 T \(descriptorSymbol)
		0000000000000008 T $e9WebUIWire8ViewNodeV5groupyACSayACGFZ
		"""
		let path = try writeListing(listing, name: "harvest")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let (status, out) = try runTool(["--lean-audit", "--symbols", path, "--product", "WebUIWidthProbeIsland"])
		#expect(status == 1)
		#expect(out.contains("lean-symbol violation: \(descriptorSymbol) (module WebUIWire) in WebUIWidthProbeIsland"))
		#expect(out.contains("lean-symbol audit: WebUIWidthProbeIsland"))
		#expect(!out.contains("lean-symbol pending"))
	}

	@Test("the lean-audit verb reads nm output from stdin when --symbols is -",
	      .enabled(if: toolAvailable, unavailable))
	func cliReadsStdin() throws {
		let url = try #require(Self.toolURL(), "\(Self.unavailable)")
		let symbol = "$e9WebUIWire16IslandDescriptorVWOc"
		let process = Process()
		process.executableURL = url
		process.arguments = ["wasm", "--lean-audit", "--symbols", "-", "--product", "WebUIValidateIsland"]
		let inPipe = Pipe()
		let outPipe = Pipe()
		process.standardInput = inPipe
		process.standardOutput = outPipe
		process.standardError = outPipe
		try process.run()
		inPipe.fileHandleForWriting.write(Data("0000000000000000 T \(symbol)\n".utf8))
		try? inPipe.fileHandleForWriting.close()
		let data = outPipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		let out = String(data: data, encoding: .utf8) ?? ""
		#expect(process.terminationStatus == 1)
		#expect(out.contains("lean-symbol violation: \(symbol) (module WebUIWire) in WebUIValidateIsland"))
	}

	@Test("the lean-audit verb supports --json", .enabled(if: toolAvailable, unavailable))
	func cliJSON() throws {
		let symbol = "$e9WebUIWire13DiffExclusionO7exclude8againstyS2SF"
		let path = try writeListing("0000000000000000 T \(symbol)\n", name: "json")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let (status, out) = try runTool(["--lean-audit", "--symbols", path, "--product", "WebUIChartIsland", "--json"])
		#expect(status == 1)
		let root = try #require(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
		#expect(root["product"] as? String == "WebUIChartIsland")
		#expect(root["passed"] as? Bool == false)
		#expect((root["enforced"] as? [[String: Any]])?.count == 1)
	}

	@Test("the lean-audit verb rejects a missing --symbols argument",
	      .enabled(if: toolAvailable, unavailable))
	func cliRequiresSymbols() throws {
		let (status, out) = try runTool(["--lean-audit", "--product", "WebUIChartIsland"])
		#expect(status == 2)
		#expect(out.contains("--symbols"))
	}
}
