import Foundation

// MARK: - lean-symbol audit
//
// the host-only symbol gate (C0-B): `WebUIIslandPlugin` runs this audit on the
// unstripped island artifact beside the foreign-capability symbol audit, over
// `llvm-nm --defined-only` output. A declared set of host-only symbol prefixes
// must appear zero times in every island artifact — the wire leaf is compiled
// for host and wasm alike, so a host-only declaration that is not behind
// `#if !hasFeature(Embedded)` leaks into every island. A hit in the enforced
// tier prints `lean-symbol violation: <symbol> (module <module>) in <product>`
// and fails the product's build; a hit in the deferred tier prints
// `lean-symbol pending (<owner>): <symbol> in <product>` and does not fail
// until the child named by `owner` clears it and moves the row to enforced.
//
// matching is by the mangled nominal-type token, not a bare keyword: the token
// `<moduleLen><module><nameLen><name>` catches the type's own symbols and
// stdlib specializations that name it, and the same-module abbreviation
// `AA<nameLen><name>` catches references in other wire functions' signatures
// (e.g. `renderChunk(... AA16DocumentManifest ...)`). It deliberately does not
// match `appendStyleDeclaration`, which contains the substring "StyleDecl" but
// is an ordinary wire function present in every island.
//
// the token is a *substring* of the symbol, not a prefix, on purpose: a merged
// or specialized symbol can spell the type mid-name (`$es23_ContiguousArray…D9WebUIWire9StyleDecl…`)
// and the C1-B leak that motivated the ProseGuard fence was exactly such a
// merged name (`WebUIWire.ProseGuard.Finding` emitted for a product that had
// dropped JSONParser). the mangled length digits are part of the token: a
// length-13 `CascadeLayer` spelling would match nothing, and the table carries
// the real lengths (`12CascadeLayer`, `14ClassNameAudit`, C6-B).

/// whether a host-only prefix fails the build today or is waiting on a child.
public enum LeanSymbolTier: Sendable, Equatable {
	/// a hit fails the artifact immediately.
	case enforced
	/// a hit is reported, naming the child that will clear it, but does not fail.
	case deferred(owner: String)
}

/// which products a rule applies to.
public enum LeanSymbolScope: Sendable, Equatable {
	/// every island and bundle artifact.
	case all
	/// only a product that opted into the unicode-free contract
	/// (`ISLANDS.md` §6, "the unicode-free opt-in"); skipped otherwise.
	case unicodeFree
}

/// one symbol family in the lean-symbol table: either a host-only nominal
/// type (matched by its mangled token) or the unicode-table family (matched by
/// `IslandUnicodeAudit`'s prefixes + substrings).
public struct LeanSymbolRule: Sendable, Equatable {
	/// the unmangled nominal type name (`StyleDecl`, `DocumentManifest`, …) or
	/// the family id (`unicode-table`).
	public let name: String
	/// the Swift module that owns the type (the stdlib for `unicode-table`).
	public let module: String
	/// the canonical mangled prefix (`$e<moduleLen><module><nameLen><name>`);
	/// empty for a family row, which matches `prefixes` + `substrings`.
	public let prefix: String
	/// enforced now, or deferred to `owner`.
	public let tier: LeanSymbolTier
	/// baseline note for the table (e.g. `no symbol at 7e6f1fb`).
	public let note: String?
	/// symbol prefixes matched at the start of a symbol; empty for a
	/// mangled-type row.
	public let prefixes: [String]
	/// substrings matched anywhere in a symbol; empty for a mangled-type row.
	public let substrings: [String]
	/// `.all` for a host-only row, `.unicodeFree` for the unicode-table row.
	public let scope: LeanSymbolScope

	public init(
		name: String,
		module: String = "WebUIWire",
		prefix: String = "",
		tier: LeanSymbolTier,
		note: String? = nil,
		prefixes: [String] = [],
		substrings: [String] = [],
		scope: LeanSymbolScope = .all
	) {
		self.name = name
		self.module = module
		self.prefix = prefix
		self.tier = tier
		self.note = note
		self.prefixes = prefixes
		self.substrings = substrings
		self.scope = scope
	}

	/// whether the row is a family row (the unicode-table row) rather than a
	/// mangled nominal-type row.
	public var isFamily: Bool { !prefixes.isEmpty || !substrings.isEmpty }

	/// the clearing child for a deferred row; `nil` for an enforced row.
	public var owner: String? {
		if case .deferred(let owner) = tier { return owner }
		return nil
	}

	/// the module-qualified token without the `$e` prefix — matches both the
	/// type's own symbols (`$e9WebUIWire9StyleDeclO…`) and stdlib
	/// specializations that carry `9WebUIWire9StyleDecl` mid-symbol.
	var qualifiedToken: String {
		prefix.hasPrefix("$e") ? String(prefix.dropFirst(2)) : prefix
	}

	/// the same-module abbreviation (`AA9StyleDecl`) — matches a wire function
	/// whose signature names the host-only type without re-spelling the module.
	var sameModuleToken: String {
		"AA\(name.count)\(name)"
	}

	func matches(_ symbol: String) -> Bool {
		// a family row (the unicode-table row) matches through the canonical
		// `IslandUnicodeAudit` predicate: the GOT wrapper is stripped, then a
		// prefix or substring hit flags it.
		if isFamily {
			return IslandUnicodeAudit.matches(symbol, prefixes: prefixes, substrings: substrings)
		}
		return symbol.contains(qualifiedToken) || symbol.contains(sameModuleToken)
	}
}

/// one symbol that matched a table row.
public struct LeanSymbolHit: Sendable, Equatable {
	/// the raw symbol name from `llvm-nm`.
	public let symbol: String
	/// the module that owns the host-only type (the rule's module).
	public let module: String
	/// the table row that matched.
	public let rule: LeanSymbolRule
}

/// the audit result for one artifact.
public struct LeanSymbolAuditReport: Sendable, Equatable {
	public let product: String
	public let defined: Int
	public let enforced: [LeanSymbolHit]
	public let deferred: [LeanSymbolHit]
	/// whether the product opted into the unicode-free contract: when true the
	/// `unicode-table` row is applied, when false it is skipped.
	public let unicodeFree: Bool

	/// the artifact passes when no enforced prefix hit it; deferred hits are pending.
	public var passed: Bool { enforced.isEmpty }

	// MARK: - the prefix table

	/// the one lean-symbol table, 26 rows: 25 host-only mangled-type rows
	/// (scope `.all`) plus the unicode-table family row (scope `.unicodeFree`,
	/// C1-D, enforced only for a product that opted into the unicode-free
	/// contract). enforced rows must appear
	/// zero times in every island artifact; deferred rows are present today and
	/// name the child that clears them. C2-A fenced StyleDecl/CSSProperty,
	/// C2-B split the harvest walk out of embedded (DocumentManifest/
	/// IslandDescriptor), and C2-C split the html-string re-parse/serialize
	/// family out of embedded while keeping the typed element-bag fold
	/// (`mergeAttributes`/`mergeSmallBag`/`appendClassList`/`appendParsed`) —
	/// the deferred tier is empty. C6-B closed the C2-F table gaps:
	/// `CascadeLayer` and `ClassNameAudit` join the host-only rows.
	///
	/// measured with `llvm-nm --defined-only` on all 8 unstripped artifacts
	/// after the C2-C html-string split: every row is enforced and every
	/// enforced row measures zero mangled symbols (`no symbol at 7e6f1fb`
	/// records the pre-existing rows; the C2-A/C2-B/C2-C rows carry their
	/// clearing slice; the C6-B rows measured zero in the 8 islands and the
	/// smoke bundle at HEAD d63cb23). the C2-C rows are the string helpers
	/// only: the typed bag fold they once fed is a retained island contract and
	/// has no row.
	///
	/// the ProseGuard row is the tripwire for a *merged* name: the type itself
	/// is compile-time protected by its `#if !hasFeature(Embedded)` fence in the
	/// wire leaf, so the only way it reaches an artifact is a merged or
	/// specialized symbol spelling it mid-name (C1-B found exactly that). the
	/// match is the mangled token substring plus the same-module `AA` form,
	/// never a bare keyword.
	public static let rules: [LeanSymbolRule] = [
		// enforced — must appear zero times in every island artifact.
		// `no symbol at 7e6f1fb`: the type is already fenced/dead-stripped at
		// baseline; the row arms the gate against a future ungated reference.
		LeanSymbolRule(
			name: "DiffExclusion",
			prefix: "$e9WebUIWire13DiffExclusion",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "StyleCompiler",
			prefix: "$e9WebUIWire13StyleCompiler",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "ProseGuard",
			prefix: "$e9WebUIWire10ProseGuard",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		// DocumentAttributes lives in WebUIServer, not the wire leaf.
		LeanSymbolRule(
			name: "DocumentAttributes",
			module: "WebUIServer",
			prefix: "$e11WebUIServer18DocumentAttributes",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		// host WebSocketProtocol codecs (WebUIWire/WebSocketProtocol.swift).
		LeanSymbolRule(
			name: "FragmentOp",
			prefix: "$e9WebUIWire10FragmentOp",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "FragmentUpdate",
			prefix: "$e9WebUIWire14FragmentUpdate",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "WSIncoming",
			prefix: "$e9WebUIWire10WSIncoming",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "WSOutgoing",
			prefix: "$e9WebUIWire10WSOutgoing",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "WSMessageError",
			prefix: "$e9WebUIWire14WSMessageError",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "Keymap",
			prefix: "$e9WebUIWire6Keymap",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "RawRenderSite",
			prefix: "$e9WebUIWire13RawRenderSite",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		// CSSRule/CSSRuleBuilder measure zero at 7e6f1fb (already fenced), so
		// they sit in the enforced tier rather than deferred.
		LeanSymbolRule(
			name: "CSSRule",
			prefix: "$e9WebUIWire7CSSRule",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		LeanSymbolRule(
			name: "CSSRuleBuilder",
			prefix: "$e9WebUIWire14CSSRuleBuilder",
			tier: .enforced,
			note: "no symbol at 7e6f1fb"
		),
		// C2-A fenced the host-only style vocabulary out of the embedded build
		// (ElementAttribute.style and the host StyleDecl enum); the island style
		// catalogs build the embedded byte-pair declaration under a nominal the
		// audit does not claim, so both prefixes measure zero across all 8.
		LeanSymbolRule(
			name: "StyleDecl",
			prefix: "$e9WebUIWire9StyleDecl",
			tier: .enforced,
			note: "cleared by the C2-A embedded fence"
		),
		LeanSymbolRule(
			name: "CSSProperty",
			prefix: "$e9WebUIWire11CSSProperty",
			tier: .enforced,
			note: "cleared by the C2-A embedded fence"
		),
		// C2-B split the harvest walk out of embedded: DocumentManifest.swift
		// compiles only on host, the embedded render walk takes no manifest and
		// IslandDescriptor has no embedded leaf, so both prefixes measure zero
		// across all 8 artifacts.
		LeanSymbolRule(
			name: "DocumentManifest",
			prefix: "$e9WebUIWire16DocumentManifest",
			tier: .enforced,
			note: "cleared by the C2-B harvest split"
		),
		LeanSymbolRule(
			name: "IslandDescriptor",
			prefix: "$e9WebUIWire16IslandDescriptor",
			tier: .enforced,
			note: "cleared by the C2-B harvest split"
		),
		// C2-C split the html-string re-parse/serialize helpers out of the
		// embedded leaf (host-gated in Attributes.swift / HTMLBuffer.swift /
		// CSSMinify.swift, replaced there by the compact byte scanner and
		// `appendSerializedAttr`). the typed element-bag fold
		// (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) stays in
		// embedded and has no row: islands fold duplicate class keys.
		LeanSymbolRule(
			name: "parseOpeningTag",
			prefix: "$e9WebUIWire15parseOpeningTag",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		LeanSymbolRule(
			name: "parseAttributeString",
			prefix: "$e9WebUIWire20parseAttributeString",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		LeanSymbolRule(
			name: "serializeAttr",
			prefix: "$e9WebUIWire13serializeAttr",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		LeanSymbolRule(
			name: "mergedAttributeText",
			prefix: "$e9WebUIWire19mergedAttributeText",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		LeanSymbolRule(
			name: "trimmingHTMLWhitespace",
			prefix: "$e9WebUIWire22trimmingHTMLWhitespace",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		// a private HTMLBuffer method: the mangled prefix carries the nominal
		// type (`10HTMLBufferV`) before the method name. host-gated with the
		// rest of the merge arm; the embedded `writeOpenTag` folds byte-wise.
		LeanSymbolRule(
			name: "writeMergedAttributes",
			prefix: "$e9WebUIWire10HTMLBufferV21writeMergedAttributes",
			tier: .enforced,
			note: "C2-C html-string split; typed-bag fold (mergeAttributes/mergeSmallBag/appendClassList/appendParsed) retained"
		),
		// C6-B closed the C2-F table gaps: both are host-only nominal types in
		// the wire leaf (`WebUIWire/CascadeLayer.swift` and
		// `WebUIWire/AttributeVocabulary.swift`) and measured zero in all 8
		// unstripped artifacts and the smoke bundle at HEAD d63cb23. the
		// mangled lengths are the real ones — `CascadeLayer` is 12 characters
		// and `ClassNameAudit` is 14 (the folded-forward C2-F note spelled both
		// 13, which matches nothing).
		LeanSymbolRule(
			name: "CascadeLayer",
			prefix: "$e9WebUIWire12CascadeLayer",
			tier: .enforced,
			note: "measured zero at HEAD d63cb23 (8 islands + bundle); C6-B table closure (C2-F nit)"
		),
		LeanSymbolRule(
			name: "ClassNameAudit",
			prefix: "$e9WebUIWire14ClassNameAudit",
			tier: .enforced,
			note: "measured zero at HEAD d63cb23 (8 islands + bundle); C6-B table closure (C2-F nit)"
		),
		// C1-D: the unicode-table family (the 26th row, table-last). the match set is
		// `IslandUnicodeAudit`'s prefixes + substrings — not copied literals —
		// and the row is enforced only for a product that opted into the
		// unicode-free contract (`scope: .unicodeFree`). a product that did not
		// opt in still links the tables and skips this row; an opted-in product
		// that links one fails. the table families are `_swift_stdlib_*`
		// (normalization, scalar-props, grapheme, emoji), the hashing seed
		// `$es32_swift_stdlib_*`, and the normalization-aware String
		// compare/hash symbols.
		LeanSymbolRule(
			name: "unicode-table",
			module: "Swift",
			tier: .enforced,
			note: "C1-D unicode-free rule; enforced only for an opted-in product (ISLANDS §6 the unicode-free opt-in)",
			prefixes: IslandUnicodeAudit.forbiddenPrefixes,
			substrings: IslandUnicodeAudit.forbiddenSubstrings,
			scope: .unicodeFree
		),
	]

	/// the enforced rows of the table: 25 host-only rows (scope `.all`) plus
	/// the unicode-table row (scope `.unicodeFree`, enforced only when the
	/// audit runs with `unicodeFree: true`).
	public static var enforcedRules: [LeanSymbolRule] {
		rules.filter { $0.tier == .enforced }
	}

	/// the deferred rows of the table.
	public static var deferredRules: [LeanSymbolRule] {
		rules.filter { $0.owner != nil }
	}

	// MARK: - matching

	/// classify one artifact's defined symbols. Every rule is tested against
	/// every symbol (a symbol may name two host-only types — e.g.
	/// `DocumentManifest.record(... IslandDescriptor ...)` — and counts under
	/// each), in table order, so output is deterministic. a row whose scope is
	/// `.unicodeFree` (the `unicode-table` row) is applied only when
	/// `unicodeFree` is true; every other row is applied always.
	public static func audit(symbols: [String], product: String, unicodeFree: Bool = false) -> LeanSymbolAuditReport {
		var enforced: [LeanSymbolHit] = []
		var deferred: [LeanSymbolHit] = []
		for rule in rules {
			if rule.scope == .unicodeFree && !unicodeFree { continue }
			for symbol in symbols where rule.matches(symbol) {
				let hit = LeanSymbolHit(symbol: symbol, module: rule.module, rule: rule)
				switch rule.tier {
				case .enforced:
					enforced.append(hit)
				case .deferred:
					deferred.append(hit)
				}
			}
		}
		return LeanSymbolAuditReport(
			product: product,
			defined: symbols.count,
			enforced: enforced,
			deferred: deferred,
			unicodeFree: unicodeFree
		)
	}

	/// classify raw `llvm-nm --defined-only` output.
	public static func audit(nmListing: String, product: String, unicodeFree: Bool = false) -> LeanSymbolAuditReport {
		audit(symbols: symbols(fromNMListing: nmListing), product: product, unicodeFree: unicodeFree)
	}

	/// extract symbol names from `llvm-nm --defined-only` lines
	/// (`<address> <type> <symbol>`). a single-token line is taken as a bare
	/// symbol; a two-token line (`U symbol` / other noise) is ignored.
	public static func symbols(fromNMListing listing: String) -> [String] {
		var result: [String] = []
		for rawLine in listing.split(whereSeparator: { $0.isNewline }) {
			let line = rawLine.trimmingCharacters(in: .whitespaces)
			guard !line.isEmpty else { continue }
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			if parts.count == 3 {
				result.append(String(parts[2]))
			} else if parts.count == 1 {
				result.append(String(parts[0]))
			}
		}
		return result
	}

	// MARK: - messages

	/// the violation lines, the pending lines, then the per-product summary.
	/// a hit on a `.unicodeFree` row names the rule (`(rule unicode-table)`)
	/// instead of a owning module; a host-only hit keeps `(module <module>)`.
	public func messageLines() -> [String] {
		var lines: [String] = []
		for hit in enforced {
			if hit.rule.scope == .unicodeFree {
				lines.append("lean-symbol violation: \(hit.symbol) (rule \(hit.rule.name)) in \(product)")
			} else {
				lines.append("lean-symbol violation: \(hit.symbol) (module \(hit.module)) in \(product)")
			}
		}
		for hit in deferred {
			let owner = hit.rule.owner ?? "unowned"
			lines.append("lean-symbol pending (\(owner)): \(hit.symbol) in \(product)")
		}
		var counts: [String: Int] = [:]
		for hit in deferred {
			counts[hit.rule.owner ?? "unowned", default: 0] += 1
		}
		let pending = counts.keys.sorted().map { "\($0): \(counts[$0] ?? 0)" }.joined(separator: ", ")
		var summary = "lean-symbol audit: \(product) — \(defined) defined, \(enforced.count) enforced violation(s), \(deferred.count) deferred pending"
		if !pending.isEmpty { summary += " (\(pending))" }
		// the rule-count / conditional note: 26 rows = 25 host-only + 1
		// unicode-table row, and the unicode row ran (enforced) or was skipped.
		let unicodeRows = Self.rules.filter { $0.scope == .unicodeFree }
		let hostOnlyRows = Self.rules.count - unicodeRows.count
		summary += " (\(Self.rules.count) rules: \(hostOnlyRows) host-only + \(unicodeRows.count) unicode-free \(unicodeFree ? "enforced" : "skipped"))"
		lines.append(summary)
		return lines
	}

	/// the human-readable audit output (one line per hit, then the summary).
	public func text() -> String {
		messageLines().joined(separator: "\n")
	}

	/// the machine-readable report (schema 1).
	public func jsonString() -> String {
		let enforcedJSON: [[String: Any]] = enforced.map { hit in
			[
				"symbol": hit.symbol,
				"module": hit.module,
				"rule": hit.rule.name,
				"prefix": hit.rule.prefix,
			]
		}
		let deferredJSON: [[String: Any]] = deferred.map { hit in
			[
				"symbol": hit.symbol,
				"module": hit.module,
				"rule": hit.rule.name,
				"prefix": hit.rule.prefix,
				"owner": hit.rule.owner ?? "",
			]
		}
		let deferredRulesJSON: [[String: Any]] = Self.deferredRules.map { rule in
			[
				"prefix": rule.prefix,
				"rule": rule.name,
				"owner": rule.owner ?? "",
			]
		}
		let object: [String: Any] = [
			"schema": 1,
			"product": product,
			"defined": defined,
			"passed": passed,
			"unicodeFree": unicodeFree,
			"enforced": enforcedJSON,
			"deferred": deferredJSON,
			"rules": [
				"enforced": Self.rules.filter { $0.tier == .enforced && $0.scope == .all }.map(\.prefix),
				"unicodeFree": Self.rules.filter { $0.scope == .unicodeFree }.map(\.name),
				"deferred": deferredRulesJSON,
			],
		]
		guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
		      let string = String(data: data, encoding: .utf8)
		else { return "{}" }
		return string
	}
}
