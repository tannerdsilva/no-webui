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
		// C6-B closed the C2-F table gaps (real mangled lengths: 12, 14).
		"$e9WebUIWire12CascadeLayer",
		"$e9WebUIWire14ClassNameAudit",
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

	@Test("the C6-B rows fail an artifact naming CascadeLayer or ClassNameAudit")
	func c2FTableGapRulesAreEnforced() throws {
		// the mangled lengths are part of the token: `CascadeLayer` is 12 and
		// `ClassNameAudit` is 14 (the folded-forward C2-F note spelled both 13,
		// which matches nothing).
		let cascade = "$e9WebUIWire12CascadeLayerO14orderStatementSSvgZ"
		let classAudit = "$e9WebUIWire14ClassNameAuditO10undeclared4used8declaredySaySSGSayAA0cD0VG_ShySSGtFZ"
		let report = LeanSymbolAuditReport.audit(
			symbols: [cascade, classAudit],
			product: "WebUIChartIsland"
		)
		#expect(!report.passed)
		#expect(report.deferred.isEmpty)
		#expect(report.enforced.count == 2)
		for (name, prefix, symbol) in [
			("CascadeLayer", "$e9WebUIWire12CascadeLayer", cascade),
			("ClassNameAudit", "$e9WebUIWire14ClassNameAudit", classAudit),
		] {
			let hit = try #require(report.enforced.first { $0.rule.name == name }, "missing enforced hit for \(name)")
			#expect(hit.symbol == symbol)
			#expect(hit.rule.prefix == prefix)
			#expect(hit.rule.module == "WebUIWire")
			#expect(hit.rule.tier == .enforced)
			#expect(hit.rule.scope == .all)
			#expect(hit.rule.owner == nil)
			#expect(!hit.rule.isFamily)
			#expect(report.text().contains("lean-symbol violation: \(symbol) (module WebUIWire) in WebUIChartIsland"))
		}
		// the same-module `AA` abbreviation flags too (a wire function's signature),
		// while the `ClassName` value type, `appendStyleDeclaration` and a
		// wrong-length spelling are not the audited types.
		let abbreviated = "$e9WebUIWire8ViewNodeV11renderChunkyAA12CascadeLayer_S2SFZ"
		let abbrReport = LeanSymbolAuditReport.audit(symbols: [abbreviated], product: "WebUIWidthProbeIsland")
		#expect(!abbrReport.passed)
		#expect(abbrReport.enforced.map(\.rule.name) == ["CascadeLayer"])
		let nearMisses = [
			"$e9WebUIWire9ClassNameV4nameSSvg",
			"$e9WebUIWire22appendStyleDeclaration8existing11declarationS2S_SStF",
			"$e9WebUIWire13classNameAuditV1xSivg",
			"$e9WebUIWire11CascadeLayerV1xSivg",
		]
		let clean = LeanSymbolAuditReport.audit(symbols: nearMisses, product: "WebUIWidthProbeIsland")
		#expect(clean.passed)
		#expect(clean.enforced.isEmpty)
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
			#expect(rule.scope == .all)
			#expect(!rule.isFamily)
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
		// nothing and is dead. the family rows (the `unicode-table` row) carry
		// prefixes/substrings instead of a mangled token and have no prefix.
		for rule in rules where !rule.isFamily {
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
		for rule in rules where rule.isFamily {
			#expect(rule.prefix.isEmpty, "a family row has no mangled prefix")
			#expect(rule.scope == .unicodeFree)
		}
		// the rule-count pin: 26 rows = 25 host-only mangled-type rows before
		// the C1-D unicode-table row (17 rows before the C2-C html-string
		// split, plus the five string helpers and the host-gated HTMLBuffer
		// method, plus the two C6-B rows CascadeLayer/ClassNameAudit) + the one
		// conditional unicode-table row. every row's tier is enforced; the
		// unicode row's applicability is its scope, not its tier.
		#expect(rules.count == 26)
		#expect(LeanSymbolAuditReport.enforcedRules.count == 26)
		#expect(LeanSymbolAuditReport.enforcedRules.count == rules.count)
		#expect(LeanSymbolAuditReport.deferredRules.isEmpty)
		#expect(rules.filter { $0.scope == .all }.count == 25)
		#expect(rules.filter { $0.scope == .unicodeFree }.count == 1)
	}

	// MARK: - the unicode-table rule (C1-D)

	static let unicodeFreeBaselineSymbols: [String] = [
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
		"GOT.data.internal._swift_stdlib_nfd_decompositions",
		"$es32_swift_stdlib_Hashing_parameters_WZ",
		"$es18_stringCompareSlow",
		"$es16_StringGutsSliceV15_normalizedHash4intoys6HasherVz_tF",
		"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
	]

	@Test("the unicode-table rule is the 26th (last) row and carries the IslandUnicodeAudit tables")
	func unicodeTableRuleCarriesTheOracle() throws {
		let rule = try #require(LeanSymbolAuditReport.rules.first { $0.name == "unicode-table" })
		#expect(LeanSymbolAuditReport.rules.last == rule, "the unicode-table row is the 26th (last) row")
		#expect(rule.tier == .enforced)
		#expect(rule.owner == nil)
		#expect(rule.scope == .unicodeFree)
		#expect(rule.isFamily)
		#expect(rule.prefix.isEmpty)
		#expect(rule.module == "Swift")
		// the match set is the oracle's two lists, not copied literals
		#expect(rule.prefixes == IslandUnicodeAudit.forbiddenPrefixes)
		#expect(rule.substrings == IslandUnicodeAudit.forbiddenSubstrings)
		#expect(rule.prefixes == ["_swift_stdlib_", "$es32_swift_stdlib_"])
		#expect(rule.substrings == ["stringCompareSlow", "normalizedHash", "hasNormalizationBoundary"])
		#expect(rule.note?.contains("C1-D") == true)
		// exactly one row is conditional; every other row applies to every artifact
		let conditional = LeanSymbolAuditReport.rules.filter { $0.scope == .unicodeFree }
		#expect(conditional.map(\.name) == ["unicode-table"])
	}

	@Test("the C1-A baseline symbols fail only when the product is unicode-free")
	func unicodeTableRuleIsConditionalOnTheOptIn() throws {
		let symbols = Self.unicodeFreeBaselineSymbols
		let optedIn = LeanSymbolAuditReport.audit(
			symbols: symbols,
			product: "WebUIWidthProbeIsland",
			unicodeFree: true
		)
		#expect(!optedIn.passed)
		#expect(optedIn.unicodeFree)
		#expect(optedIn.deferred.isEmpty)
		#expect(optedIn.enforced.count == symbols.count)
		#expect(optedIn.enforced.allSatisfy { $0.rule.name == "unicode-table" })
		#expect(optedIn.enforced.allSatisfy { $0.rule.scope == .unicodeFree })
		#expect(optedIn.text().contains("lean-symbol violation: _swift_stdlib_getNormData (rule unicode-table) in WebUIWidthProbeIsland"))
		#expect(optedIn.text().contains("lean-symbol violation: GOT.data.internal._swift_stdlib_nfd_decompositions (rule unicode-table) in WebUIWidthProbeIsland"))
		#expect(optedIn.text().contains("(26 rules: 25 host-only + 1 unicode-free enforced)"))
		#expect(!optedIn.text().contains("(module Swift)"))

		// the same list, not opted in (explicit false and the defaulted call):
		// the unicode-table row is skipped and the artifact passes.
		let plain = LeanSymbolAuditReport.audit(
			symbols: symbols,
			product: "WebUIWidthProbeIsland",
			unicodeFree: false
		)
		let defaulted = LeanSymbolAuditReport.audit(symbols: symbols, product: "WebUIWidthProbeIsland")
		for report in [plain, defaulted] {
			#expect(report.passed)
			#expect(!report.unicodeFree)
			#expect(report.enforced.isEmpty)
			#expect(report.deferred.isEmpty)
			#expect(!report.text().contains("lean-symbol violation:"))
			#expect(report.text().contains("(26 rules: 25 host-only + 1 unicode-free skipped)"))
		}
		// the nm-listing door carries the same condition
		let listing = symbols.map { "0000000000000000 T \($0)" }.joined(separator: "\n")
		let listedOptedIn = LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUIWidthProbeIsland", unicodeFree: true)
		#expect(!listedOptedIn.passed)
		#expect(listedOptedIn.enforced.count == symbols.count)
		#expect(LeanSymbolAuditReport.audit(nmListing: listing, product: "WebUIWidthProbeIsland").passed)
	}

	@Test("a clean symbol list passes the unicode-free audit")
	func unicodeFreeCleanListPasses() {
		let clean = [
			"$e9WebUIWire8ViewNodeV5groupyACSayACGFZ",
			"$e9WebUIWire22appendStyleDeclaration8existing11declarationS2S_SStF",
			"$es23_ContiguousArrayStorageCfD9WebUIWire3TagV",
			"memcpy",
			"_start",
			"__stdio_write",
		]
		let report = LeanSymbolAuditReport.audit(symbols: clean, product: "WebUIWidthProbeIsland", unicodeFree: true)
		#expect(report.passed)
		#expect(report.unicodeFree)
		#expect(report.enforced.isEmpty)
		#expect(report.text().contains("(26 rules: 25 host-only + 1 unicode-free enforced)"))
		#expect(!report.text().contains("lean-symbol violation:"))
	}

	@Test("the unicode-table rule flags a hit in each family, GOT stubs included")
	func unicodeTableFamiliesAreFlagged() throws {
		let hits = [
			"_swift_stdlib_getScalarBitArrayIdx",
			"_swift_stdlib_isExtendedPictographic",
			"GOT.data.internal.$es32_swift_stdlib_Hashing_parameters_Wz",
			"$es18_stringCompareSlow33_835F230159459CFFE280B5F8E69D8077LL__9expectingSbSRys5UInt8VG_AFs23_StringComparisonResultOtF",
			"$es16_StringGutsSliceV15_normalizedHash4intoys6HasherVz_tF",
			"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
		]
		let report = LeanSymbolAuditReport.audit(symbols: hits, product: "C1CLeafIsland", unicodeFree: true)
		#expect(!report.passed)
		#expect(report.enforced.count == hits.count)
		let flagged = Set(report.enforced.map(\.symbol))
		for symbol in hits {
			#expect(flagged.contains(symbol), "unicode-table symbol \(symbol) was not flagged")
		}
		// partial words are not the family and do not trip the rule
		let nearMisses = ["stringCompare", "normalizationBoundary", "_swift_stdlibX", "GOT.data.internal.$e9WebUIWire8ViewNodeV"]
		let clean = LeanSymbolAuditReport.audit(symbols: nearMisses, product: "C1CLeafIsland", unicodeFree: true)
		#expect(clean.passed)
		#expect(clean.enforced.isEmpty)
	}

	@Test("the 25 host-only rules still fire for a unicode-free product")
	func hostOnlyRulesUnchangedWhenUnicodeFree() throws {
		let styleSymbol = "$e9WebUIWire9StyleDeclO10rawIfValidyACSgAA11CSSPropertyO_SStFZ"
		let unicodeSymbol = "_swift_stdlib_getNormData"
		let report = LeanSymbolAuditReport.audit(
			symbols: [styleSymbol, unicodeSymbol],
			product: "WebUIWidthProbeIsland",
			unicodeFree: true
		)
		#expect(!report.passed)
		let hostHits = report.enforced.filter { $0.rule.scope == .all }
		let unicodeHits = report.enforced.filter { $0.rule.scope == .unicodeFree }
		#expect(hostHits.map(\.rule.name).sorted() == ["CSSProperty", "StyleDecl"])
		#expect(unicodeHits.map(\.rule.name) == ["unicode-table"])
		#expect(report.text().contains("lean-symbol violation: \(styleSymbol) (module WebUIWire) in WebUIWidthProbeIsland"))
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
		#expect(root["unicodeFree"] as? Bool == false)
		let enforced = try #require(root["enforced"] as? [[String: Any]])
		#expect(enforced.count == 1)
		#expect(enforced[0]["symbol"] as? String == symbol)
		#expect(enforced[0]["module"] as? String == "WebUIWire")
		#expect(enforced[0]["rule"] as? String == "DiffExclusion")
		#expect(enforced[0]["prefix"] as? String == "$e9WebUIWire13DiffExclusion")
		let rulesJSON = try #require(root["rules"] as? [String: Any])
		let deferredRules = try #require(rulesJSON["deferred"] as? [[String: Any]])
		#expect(deferredRules.isEmpty)
		#expect(rulesJSON["unicodeFree"] as? [String] == ["unicode-table"])
		#expect((rulesJSON["enforced"] as? [String])?.count == 25)
	}

	// MARK: - tool CLI

	static var toolAvailable: Bool { strictTestGuard(toolURL() != nil) }
	static let unavailable: Comment = strictGuardNote("WebUITool not built — run `swift build` first")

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

	@Test("the lean-audit verb applies the unicode-table rule only with --unicode-free",
	      .enabled(if: toolAvailable, unavailable))
	func cliUnicodeTableIsConditional() throws {
		let symbol = "_swift_stdlib_getNormData"
		let path = try writeListing("0000000000000000 T \(symbol)\n", name: "unicode-free")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let plain = try runTool(["--lean-audit", "--symbols", path, "--product", "WebUIWidthProbeIsland"])
		#expect(plain.status == 0)
		#expect(plain.out.contains("0 enforced violation(s)"))
		#expect(plain.out.contains("(26 rules: 25 host-only + 1 unicode-free skipped)"))
		let optedIn = try runTool([
			"--lean-audit", "--symbols", path, "--product", "WebUIWidthProbeIsland", "--unicode-free",
		])
		#expect(optedIn.status == 1)
		#expect(optedIn.out.contains("lean-symbol violation: \(symbol) (rule unicode-table) in WebUIWidthProbeIsland"))
		#expect(optedIn.out.contains("(26 rules: 25 host-only + 1 unicode-free enforced)"))
	}

	@Test("the lean-audit verb rejects a missing --symbols argument",
	      .enabled(if: toolAvailable, unavailable))
	func cliRequiresSymbols() throws {
		let (status, out) = try runTool(["--lean-audit", "--product", "WebUIChartIsland"])
		#expect(status == 2)
		#expect(out.contains("--symbols"))
	}
}
