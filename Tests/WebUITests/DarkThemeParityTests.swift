import Testing
import Foundation
import WebUI
import WebUIDesignSystem
import WebUIWire

// MARK: - dark parity: one authored pass, one derived media token rule
//
// dark is authored once, in the explicit `[data-theme="dark"]` rules (the
// resolved-theme attribute the runtime writes in its pre-paint prelude): the
// `:root[data-theme="dark"]` token block plus the 56 component overrides
// re-keyed under `[data-theme="dark"]`. a page that ships the runtime gets that
// whole pass — tokens and component overrides.
//
// a page with `includeRuntime: false` has no script to set the attribute, so
// the shipped sheet also carries a `@media (prefers-color-scheme: dark)` block
// prefixed `:root:not([data-theme="light"])`. it carries the token rule ONLY:
// the `:root[data-theme="dark"]` declarations plus `color-scheme: dark`, so
// every token-driven colour resolves dark-correct on an OS-dark page without
// js; the component-level overrides do not apply there (no component twin
// ships). the working sheet authors the explicit form plus a media stub;
// `expandDarkThemeRules` derives the token rule from it at build time (and on
// the inline `<style>` path). these tests pin that rule for rule:
//
//   - the media block is exactly one rule — the `:root:not([data-theme="light"])`
//     token rule, 60 declarations opening with `color-scheme: dark`;
//   - the media token declarations are the explicit token declarations plus
//     `color-scheme: dark` — nothing else, nothing missing — and the explicit
//     token rule carries no `color-scheme`;
//   - the media block carries ZERO component rules: the 56 explicit
//     `[data-theme="dark"]` component rules are the only dark component
//     overrides in the derived and the served sheet;
//   - the rule counts, the `@layer` placement and the catalog size (`SheetClass`
//     1,500) are pinned;
//   - the derivation is deterministic, idempotent, and a no-op on a sheet that
//     already carries its own media pass (the served sheet, a host theme sheet).

// MARK: - the test's own rule reader

/// one qualified rule as the sheet writes it: a normalized selector, its normalized
/// declarations, and the grouping at-rule context it sits in.
private struct ParityRule: Equatable {
	let selector: String
	let declarations: [String]
	let context: [String]

	var insideDarkMedia: Bool {
		context.contains { $0.filter { !$0.isWhitespace } == Parity.darkMediaCompact }
	}
	var inFrameworkLayer: Bool { context.contains("@layer webui") }
}

/// the reader: an independent scan over the stylesheet text (no shared code with
/// `WebUIWire`'s own scanner), so a bug in the derivation's scanner cannot hide
/// behind the same bug in the test.
private enum Parity {
	static let darkPrefix = "[data-theme=\"dark\"]"
	static let systemPrefix = ":root:not([data-theme=\"light\"])"
	static let tokenSelector = ":root[data-theme=\"dark\"]"
	static let darkMediaCompact = "@media(prefers-color-scheme:dark)"

	static let groupingAtRules: Set<String> = [
		"layer", "media", "supports", "container", "scope", "starting-style", "document",
	]

	static func rules(in css: String) -> [ParityRule] {
		let chars = Array(css)
		var out: [ParityRule] = []
		level(chars, from: 0, to: chars.count, context: [], into: &out)
		return out
	}

	private static func level(
		_ chars: [Character], from start: Int, to end: Int, context: [String], into out: inout [ParityRule]
	) {
		var index = start
		var statementStart = start
		var paren = 0
		var bracket = 0
		var quote: Character?
		while index < end {
			let character = chars[index]
			if let active = quote {
				if character == "\\" { index += 2; continue }
				if character == active { quote = nil }
				index += 1
				continue
			}
			if character == "/", index + 1 < end, chars[index + 1] == "*" {
				var cursor = index + 2
				while cursor + 1 < end, !(chars[cursor] == "*" && chars[cursor + 1] == "/") { cursor += 1 }
				index = cursor + 1 < end ? cursor + 2 : end
				continue
			}
			switch character {
			case "\"", "'":
				quote = character
				index += 1
			case "(":
				paren += 1
				index += 1
			case ")":
				paren = max(0, paren - 1)
				index += 1
			case "[":
				bracket += 1
				index += 1
			case "]":
				bracket = max(0, bracket - 1)
				index += 1
			case "{":
				if paren > 0 || bracket > 0 {
					index += 1
					continue
				}
				let prelude = normalize(String(chars[statementStart..<index]))
				guard let close = matchingBrace(chars, open: index, end: end) else { return }
				let body = String(chars[(index + 1)..<close])
				if isGrouping(prelude) {
					level(chars, from: index + 1, to: close, context: context + [prelude], into: &out)
				} else if !prelude.hasPrefix("@") {
					out.append(ParityRule(
						selector: prelude, declarations: declarations(in: body), context: context
					))
				}
				index = close + 1
				statementStart = index
			case "}":
				index += 1
				statementStart = index
			case ";":
				if paren == 0, bracket == 0 { statementStart = index + 1 }
				index += 1
			default:
				index += 1
			}
		}
	}

	private static func isGrouping(_ prelude: String) -> Bool {
		guard prelude.hasPrefix("@") else { return false }
		var name = ""
		var index = prelude.index(after: prelude.startIndex)
		while index < prelude.endIndex, prelude[index].isLetter || prelude[index] == "-" {
			name.append(prelude[index])
			index = prelude.index(after: index)
		}
		return groupingAtRules.contains(name.lowercased())
	}

	private static func matchingBrace(_ chars: [Character], open: Int, end: Int) -> Int? {
		var depth = 0
		var index = open
		var quote: Character?
		while index < end {
			let character = chars[index]
			if let active = quote {
				if character == "\\" { index += 2; continue }
				if character == active { quote = nil }
				index += 1
				continue
			}
			if character == "/", index + 1 < end, chars[index + 1] == "*" {
				var cursor = index + 2
				while cursor + 1 < end, !(chars[cursor] == "*" && chars[cursor + 1] == "/") { cursor += 1 }
				index = cursor + 1 < end ? cursor + 2 : end
				continue
			}
			if character == "\"" || character == "'" {
				quote = character
				index += 1
				continue
			}
			if character == "{" { depth += 1 }
			if character == "}" {
				depth -= 1
				if depth == 0 { return index }
			}
			index += 1
		}
		return nil
	}

	// MARK: text

	static func stripComments(_ text: String) -> String {
		let chars = Array(text)
		var out = ""
		var index = 0
		var quote: Character?
		while index < chars.count {
			let character = chars[index]
			if let active = quote {
				out.append(character)
				if character == "\\", index + 1 < chars.count {
					out.append(chars[index + 1])
					index += 2
					continue
				}
				if character == active { quote = nil }
				index += 1
				continue
			}
			if character == "\"" || character == "'" {
				quote = character
				out.append(character)
				index += 1
				continue
			}
			if character == "/", index + 1 < chars.count, chars[index + 1] == "*" {
				var cursor = index + 2
				while cursor + 1 < chars.count, !(chars[cursor] == "*" && chars[cursor + 1] == "/") {
					cursor += 1
				}
				index = cursor + 1 < chars.count ? cursor + 2 : chars.count
				continue
			}
			out.append(character)
			index += 1
		}
		return out
	}

	static func collapse(_ text: String) -> String {
		var out = ""
		var pending = false
		for character in text {
			if character.isWhitespace {
				pending = true
				continue
			}
			if pending, !out.isEmpty { out.append(" ") }
			pending = false
			out.append(character)
		}
		return out
	}

	static func normalize(_ text: String) -> String {
		collapse(stripComments(text))
	}

	/// the whitespace-collapsed text with the whitespace around the punctuators the
	/// minifier drops (`,`, `>`) removed — the form a minified selector list and a
	/// declaration list are compared in.
	static func minifiedForm(_ text: String) -> String {
		var out = ""
		for character in collapse(text) {
			if character == "," || character == ">" {
				if out.hasSuffix(" ") { out.removeLast() }
				out.append(character)
				continue
			}
			if character == " ", let last = out.last, last == "," || last == ">" { continue }
			out.append(character)
		}
		return out
	}

	static func splitTopLevel(_ text: String, separator: Character) -> [String] {
		var parts: [String] = []
		var current = ""
		var paren = 0
		var bracket = 0
		var quote: Character?
		var index = text.startIndex
		while index < text.endIndex {
			let character = text[index]
			if let active = quote {
				current.append(character)
				if character == "\\" {
					index = text.index(after: index)
					if index < text.endIndex {
						current.append(text[index])
						index = text.index(after: index)
					}
					continue
				}
				if character == active { quote = nil }
				index = text.index(after: index)
				continue
			}
			switch character {
			case "\"", "'":
				quote = character
				current.append(character)
			case "(":
				paren += 1
				current.append(character)
			case ")":
				paren = max(0, paren - 1)
				current.append(character)
			case "[":
				bracket += 1
				current.append(character)
			case "]":
				bracket = max(0, bracket - 1)
				current.append(character)
			default:
				if character == separator, paren == 0, bracket == 0 {
					parts.append(current)
					current = ""
				} else {
					current.append(character)
				}
			}
			index = text.index(after: index)
		}
		parts.append(current)
		return parts.map { collapse($0) }
	}

	/// a declaration body split into `name:value`, each side normalized: the one
	/// form the working, derived and served sheets agree on.
	static func declarations(in body: String) -> [String] {
		var result: [String] = []
		for part in splitTopLevel(stripComments(body), separator: ";") {
			let declaration = collapse(part)
			if declaration.isEmpty { continue }
			guard let colon = declaration.firstIndex(of: ":") else {
				result.append(declaration)
				continue
			}
			let name = collapse(String(declaration[declaration.startIndex..<colon]))
			let value = collapse(String(declaration[declaration.index(after: colon)...]))
			result.append("\(name):\(value)")
		}
		return result
	}

	// MARK: the dark-rule vocabulary

	static func branches(_ selector: String) -> [String] {
		splitTopLevel(selector, separator: ",")
	}

	static func isExplicitDarkBranch(_ branch: String) -> Bool {
		guard branch.hasPrefix(darkPrefix) else { return false }
		let rest = branch.dropFirst(darkPrefix.count)
		return rest.isEmpty || rest.first!.isWhitespace
	}

	/// every branch is `[data-theme="dark"] X` — the authored component rules (the
	/// `html[…]` and `:root[…]` rules are not components).
	static func explicitComponents(_ rules: [ParityRule]) -> [ParityRule] {
		rules.filter { rule in
			guard !rule.insideDarkMedia else { return false }
			let parts = branches(rule.selector)
			guard !parts.isEmpty else { return false }
			return parts.allSatisfy { isExplicitDarkBranch($0) }
		}
	}

	/// every branch is `:root:not([data-theme="light"]) X` inside the dark media block
	/// — the component mirrors the sheet must not ship (the token rule has no descendant).
	static func mediaComponents(_ rules: [ParityRule]) -> [ParityRule] {
		rules.filter { rule in
			guard rule.insideDarkMedia else { return false }
			let parts = branches(rule.selector)
			guard !parts.isEmpty else { return false }
			return parts.allSatisfy { $0.hasPrefix(systemPrefix + " ") }
		}
	}

	/// every rule inside the dark media block.
	static func mediaRules(_ rules: [ParityRule]) -> [ParityRule] {
		rules.filter { $0.insideDarkMedia }
	}

	static func mediaBlocks(_ css: String) -> Int {
		let compacted = String(css.filter { !$0.isWhitespace })
		return compacted.components(separatedBy: "@media(prefers-color-scheme:dark)").count - 1
	}
}

@Suite("dark theme parity")
struct DarkThemeParityTests {

	/// the authored source: the working file, its dark token rule derived.
	private var expanded: String { expandDarkThemeRules(WebUIAssets.css) }
	private var workingRules: [ParityRule] { Parity.rules(in: WebUIAssets.css) }
	private var expandedRules: [ParityRule] { Parity.rules(in: expanded) }
	private var servedRules: [ParityRule] { Parity.rules(in: DesignSystemAssets.minifiedCss) }

	// MARK: the media block is the token rule only

	@Test("the media block is exactly one rule: the :root token rule, 60 declarations")
	func mediaBlockIsTheTokenRuleOnly() throws {
		for (name, rules) in [("derived", expandedRules), ("served", servedRules)] {
			let media = Parity.mediaRules(rules)
			#expect(media.count == 1, "\(name) media rules: \(media.map(\.selector))")
			let token = try #require(media.first, "\(name) media block has no rule")
			#expect(token.selector == Parity.systemPrefix, "\(name) media rule: \(token.selector)")
			#expect(token.declarations.count == 60, "\(name) media token declarations: \(token.declarations.count)")
			#expect(token.declarations.first == "color-scheme:dark", "\(name): the media rule opens with the scheme")
			#expect(Parity.mediaComponents(rules).isEmpty, "\(name) ships media component mirrors")
		}
		// the stub itself (working file) is the same one-rule block, scheme only
		let workingMedia = Parity.mediaRules(workingRules)
		#expect(workingMedia.count == 1, "working media rules: \(workingMedia.map(\.selector))")
		#expect(workingMedia.first?.selector == Parity.systemPrefix, "the working media block is the token stub")
		#expect(workingMedia.first?.declarations == ["color-scheme:dark"])
	}

	@Test("the 56 explicit [data-theme=\"dark\"] component rules are the only dark component overrides")
	func explicitComponentsAreTheOnlyDarkOverrides() {
		// the working file authors the component overrides once, under the attribute
		let authored = Parity.explicitComponents(workingRules)
		#expect(authored.count == 56, "authored [data-theme=\"dark\"] component rules: \(authored.count)")
		#expect(Parity.mediaComponents(workingRules).isEmpty, "the working sheet authors no media component rule")

		// the derivation adds no component mirror and drops no authored rule: the
		// derived sheet's explicit component rules are the authored ones verbatim
		let derived = Parity.explicitComponents(expandedRules)
		#expect(derived.count == 56, "derived [data-theme=\"dark\"] component rules: \(derived.count)")
		#expect(derived.map(\.selector) == authored.map(\.selector),
			"derived explicit component rules drifted from the authored order")
		#expect(derived.map(\.declarations) == authored.map(\.declarations),
			"derived explicit component declarations drifted from the authored source")
		#expect(Parity.mediaComponents(expandedRules).isEmpty, "the derived sheet ships a media component mirror")

		// the served (minified) sheet ships the same 56: the minifier drops the
		// whitespace around `,` and `>`, so both sides are compared in that form
		let served = Parity.explicitComponents(servedRules)
		#expect(served.count == 56, "served [data-theme=\"dark\"] component rules: \(served.count)")
		#expect(served.map { Parity.minifiedForm($0.selector) } == authored.map { Parity.minifiedForm($0.selector) },
			"served explicit component selectors drifted from the authored order")
		#expect(served.map { $0.declarations.map(Parity.minifiedForm) } == authored.map { $0.declarations.map(Parity.minifiedForm) },
			"served explicit component declarations drifted from the authored source")
		#expect(Parity.mediaComponents(servedRules).isEmpty, "the served sheet ships a media component mirror")
	}

	@Test("the media block declares the root token vocabulary only — no component override")
	func mediaBlockDeclaresRootTokensOnly() throws {
		for (name, rules) in [("derived", expandedRules), ("served", servedRules)] {
			let media = Parity.mediaRules(rules)
			#expect(media.count == 1, "\(name) media rules: \(media.map(\.selector))")
			let token = try #require(media.first)
			#expect(token.selector == Parity.systemPrefix, "\(name) media rule: \(token.selector)")
			for declaration in token.declarations {
				let property = String(declaration.split(separator: ":")[0])
				#expect(property == "color-scheme" || property.hasPrefix("--"),
					"\(name) media rule declares a non-token property: \(declaration)")
			}
			// the 56 explicit `[data-theme="dark"] X` rules are the only dark component overrides
			let explicit = Parity.explicitComponents(rules)
			#expect(explicit.count == 56, "\(name) explicit dark component rules: \(explicit.count)")
			for rule in explicit {
				#expect(Parity.branches(rule.selector).allSatisfy { $0.hasPrefix(Parity.darkPrefix + " ") },
					"\(name) explicit dark rule without a component selector: \(rule.selector)")
			}
		}
	}

	// MARK: the token pair

	@Test("the media token rule is the explicit token rule plus color-scheme: dark")
	func tokenPairParity() throws {
		let explicitToken = try #require(expandedRules.first {
			$0.selector == Parity.tokenSelector && !$0.insideDarkMedia
		})
		let mediaToken = try #require(expandedRules.first {
			$0.selector == Parity.systemPrefix && $0.insideDarkMedia
		})
		#expect(explicitToken.declarations.count == 59, "explicit token declarations: \(explicitToken.declarations.count)")
		#expect(mediaToken.declarations.count == 60, "media token declarations: \(mediaToken.declarations.count)")
		#expect(mediaToken.declarations.first == "color-scheme:dark", "the media pass opens with the scheme")
		#expect(Array(mediaToken.declarations.dropFirst()) == explicitToken.declarations,
			"the media token body must be the explicit one, declaration for declaration")
		let explicitTokens = Set(explicitToken.declarations.map { String($0.split(separator: ":")[0]) })
		let mediaTokens = Set(mediaToken.declarations.map { String($0.split(separator: ":")[0]) })
		#expect(explicitTokens.subtracting(mediaTokens).isEmpty, "tokens missing from the media pass")
		#expect(mediaTokens.subtracting(explicitTokens) == ["color-scheme"], "extra media-only declarations")
	}

	@Test("the served token pair is the same pair")
	func servedTokenPairParity() throws {
		let explicitToken = try #require(servedRules.first {
			$0.selector == Parity.tokenSelector && !$0.insideDarkMedia
		})
		let mediaToken = try #require(servedRules.first {
			$0.selector == Parity.systemPrefix && $0.insideDarkMedia
		})
		#expect(explicitToken.declarations.count == 59)
		#expect(mediaToken.declarations.count == 60)
		#expect(Array(mediaToken.declarations.dropFirst()) == explicitToken.declarations)
	}

	@Test("color-scheme: dark lives on the media token rule and the explicit html rule only")
	func colorSchemeDarkIsPinned() {
		// the explicit token rule carries no color-scheme: the scheme is the
		// `html[data-theme="dark"]` rule's job on the explicit side and the token
		// rule's on the media side — one declaration per pass, never both.
		let explicitToken = expandedRules.first { $0.selector == Parity.tokenSelector && !$0.insideDarkMedia }
		#expect(explicitToken?.declarations.contains { $0.hasPrefix("color-scheme:") } == false,
			"the explicit :root dark token rule must not declare color-scheme")
		let htmlDark = expandedRules.first { $0.selector == "html[data-theme=\"dark\"]" }
		#expect(htmlDark?.declarations == ["color-scheme:dark"], "the explicit scheme rides html[data-theme=\"dark\"]")

		// in the served sheet exactly two rules declare color-scheme: dark
		let darkSchemeRules = servedRules.filter { $0.declarations.contains("color-scheme:dark") }
		#expect(darkSchemeRules.count == 2, "rules declaring color-scheme:dark: \(darkSchemeRules.map(\.selector))")
		#expect(darkSchemeRules.contains { $0.selector == "html[data-theme=\"dark\"]" && !$0.insideDarkMedia })
		#expect(darkSchemeRules.contains { $0.selector == Parity.systemPrefix && $0.insideDarkMedia })
	}

	// MARK: counts and structure

	@Test("the dark rule counts are pinned")
	func darkRuleCountsArePinned() {
		// working file: 58 [data-theme="dark"] rules (the html scheme rule, the token
		// rule and 56 component overrides) and one media block holding the stub only
		let workingDark = workingRules.filter { $0.selector.contains("[data-theme=\"dark\"]") }
		#expect(workingDark.count == 58, "working [data-theme=\"dark\"] rules: \(workingDark.count)")
		#expect(Parity.mediaBlocks(WebUIAssets.css) == 1)
		#expect(Parity.mediaRules(workingRules).count == 1, "working media rules: \(Parity.mediaRules(workingRules).count)")

		// derived: 58 explicit + 1 media (the token rule)
		#expect(expandedRules.filter { $0.selector.contains("[data-theme=\"dark\"]") && !$0.insideDarkMedia }.count == 58)
		#expect(Parity.mediaRules(expandedRules).count == 1)
		#expect(Parity.mediaBlocks(expanded) == 1)

		// served: the same 58 + 1
		#expect(servedRules.filter { $0.selector.contains("[data-theme=\"dark\"]") && !$0.insideDarkMedia }.count == 58)
		#expect(Parity.mediaRules(servedRules).count == 1)
		#expect(Parity.mediaBlocks(DesignSystemAssets.minifiedCss) == 1)
	}

	@Test("the derived pass stays inside the framework layer")
	func derivedPassIsLayered() {
		// both selector forms ride `@layer webui`: the utilities layer names no dark
		// rule, and no dark rule escapes into the unlayered origin
		let servedDark = servedRules.filter { $0.selector.contains("[data-theme=\"dark\"]") || $0.selector == Parity.systemPrefix }
		#expect(servedDark.count == 59, "dark rules in the served sheet: \(servedDark.count)")
		for rule in servedDark {
			#expect(rule.inFrameworkLayer, "dark rule outside @layer webui: \(rule.selector) [\(rule.context)]")
		}
		let mediaRules = Parity.mediaRules(servedRules)
		#expect(mediaRules.count == 1)
		for rule in mediaRules {
			#expect(rule.context.count == 2 && rule.context[0] == "@layer webui",
				"dark media rule context: \(rule.context)")
		}
	}

	@Test("the SheetClass catalog is 1,504 classes")
	func sheetClassCatalogIsUnchanged() {
		#expect(SheetClass.allCount == 1_504)
	}

	// MARK: determinism, idempotence, no-op surfaces

	@Test("the derivation is deterministic and idempotent")
	func derivationIsDeterministicAndIdempotent() {
		let once = expandDarkThemeRules(WebUIAssets.css)
		let twice = expandDarkThemeRules(once)
		#expect(once == twice, "the derivation is not idempotent")
		#expect(expandDarkThemeRules(WebUIAssets.css) == once, "the derivation is not deterministic")
		// the served sheet already carries its derived token rule: the derivation is a no-op
		#expect(expandDarkThemeRules(DesignSystemAssets.minifiedCss) == DesignSystemAssets.minifiedCss)
	}

	@Test("a sheet that already carries its own media pass is left alone")
	func completeMediaPassIsLeftAlone() {
		// a host theme sheet: its own `:root` palette pass inside the media query
		let themed = WebUITheme(
			palette: ThemePalette(tokens: [.colorBg: "#FFFFFF", .colorText: "#111111"]),
			dark: ThemePalette(tokens: [.colorBg: "#101014", .colorText: "#F2F2F2"])
		).stylesheet(scope: .root)
		#expect(expandDarkThemeRules(themed) == themed, "the derivation rewrote a host theme sheet")

		// an authored full media pass (tokens in the block) is not a stub
		let full = """
			:root[data-theme="dark"] { --color-bg: #060910; }
			[data-theme="dark"] .button { --btn-bg-active: red; }
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; --color-bg: #060910; }
			:root:not([data-theme="light"]) .button { --btn-bg-active: red; }
			}
			"""
		#expect(expandDarkThemeRules(full) == full, "the derivation rewrote a complete media pass")

		// a stub with no explicit dark rules derives nothing
		let stubOnly = """
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; }
			}
			"""
		#expect(expandDarkThemeRules(stubOnly) == stubOnly)

		// a stub with component rules but no explicit token rule derives nothing
		// either: the media block carries the token rule only
		let noToken = """
			[data-theme="dark"] .card { background: #0c111c; }
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; }
			}
			"""
		#expect(expandDarkThemeRules(noToken) == noToken)
	}

	@Test("a compressed light-dark theme folds the dark palette and leaves the authored sheet untouched")
	func lightDarkCompressionParity() {
		let theme = WebUITheme(
			palette: ThemePalette(tokens: [.colorBg: "#FFFFFF"]),
			dark: ThemePalette(tokens: [.colorBg: "#101014"])
		)
		let authored = theme.stylesheet(scope: .root)
		#expect(theme.stylesheet(scope: .root, compression: .none) == authored)
		#expect(authored.contains(":root[data-theme=\"dark\"] {"), "the authored sheet lost its dark block")
		let folded = theme.stylesheet(scope: .root, compression: .lightDark)
		#expect(folded == ":root{color-scheme:light dark;--color-bg:light-dark(#FFFFFF,#101014)}", "got: \(folded)")
		// the folded sheet already carries its own dark values: the derivation is a no-op
		#expect(expandDarkThemeRules(folded) == folded)
	}

	@Test("the dark expander refuses a stub body with any other declaration and normalises the preludes")
	func stubShapeAndPreludeNormalisation() {
		// D-C9-L5: the expansion replaces the stub body, so a body carrying any
		// declaration besides `color-scheme: dark` leaves the sheet unchanged
		// (never a silent drop); preludes compare after removing comments and
		// whitespace, and the media prelude is ascii case-insensitive.
		let base = ":root[data-theme=\"dark\"] { --color-bg: #060910; }\n"
		let extraDecl = base + """
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; display: block; }
			}
			"""
		#expect(expandDarkThemeRules(extraDecl) == extraDecl, "a non-color-scheme declaration must not be dropped")

		let customProperty = base + """
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; --other: 1; }
			}
			"""
		#expect(expandDarkThemeRules(customProperty) == customProperty, "a stub body with a custom property is a pass")

		// a comment carrying `--` in the stub body does not disarm the pass
		let commentedBody = base + """
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; /* --not-a-token */ }
			}
			"""
		let derived = expandDarkThemeRules(commentedBody)
		let media = Parity.mediaRules(Parity.rules(in: derived))
		#expect(media.count == 1, "derived media rules: \(media.count)")
		#expect(media.first?.declarations == ["color-scheme:dark", "--color-bg:#060910"])

		// an uppercase @MEDIA prelude and a commented stub prelude still name the stub
		let upper = base + """
			@MEDIA (PREFERS-COLOR-SCHEME: DARK) {
			:root:not(/* keep */[data-theme="light"]) { color-scheme: dark; }
			}
			"""
		let upperDerived = expandDarkThemeRules(upper)
		#expect(upperDerived != upper)
		#expect(upperDerived.contains(":root:not([data-theme=\"light\"]){color-scheme: dark;--color-bg: #060910;}"),
			"the uppercase/commented stub did not expand: \(upperDerived)")
		#expect(upperDerived.contains("@MEDIA (PREFERS-COLOR-SCHEME: DARK) {"),
			"the authored media prelude stays as written: \(upperDerived)")
	}

	@Test("a stub expands to the token rule only, with the token body derived")
	func stubExpandsToTheTokenRuleOnly() {
		let small = """
			:root[data-theme="dark"] { --color-bg: #060910; }
			html[data-theme="dark"] { color-scheme: dark; }
			[data-theme="dark"] .card { background: #0c111c; }
			[data-theme="dark"] .card, [data-theme="dark"] .panel { color: #e7ecf5; }
			@media (prefers-color-scheme: dark) {
			:root:not([data-theme="light"]) { color-scheme: dark; }
			}
			"""
		let derived = expandDarkThemeRules(small)
		let rules = Parity.rules(in: derived)
		let media = Parity.mediaRules(rules)
		#expect(media.count == 1, "derived media rules: \(media.count)")
		#expect(media[0].selector == Parity.systemPrefix)
		#expect(media[0].declarations == ["color-scheme:dark", "--color-bg:#060910"])
		// neither the html rule nor a component rule is mirrored into the media block
		#expect(!media.contains { $0.selector.contains("html") })
		#expect(Parity.mediaComponents(rules).isEmpty, "component rules leaked into the media block")
		// the explicit component rules still ship, once
		#expect(Parity.explicitComponents(rules).count == 2)
	}

	// MARK: the inline path and the pruner

	@Test("the inline <style> path carries the token-only media rule")
	func inlineStylePathCarriesTheTokenOnlyMediaRule() throws {
		let doc = HTMLDocument(
			title: "dark parity",
			body: { Div { Text("x") } },
			rawStyles: [WebUIAssets.css],
			includeRuntime: false,
			themePrelude: false,
			icon: "",
			stylesheetURL: nil,
			inlinedComponentStyles: true
		)
		let html = doc.markup.html
		let open = try #require(html.range(of: "<style>\n"))
		let close = try #require(html.range(of: "\n</style>"))
		let block = String(html[open.upperBound..<close.lowerBound])
		#expect(block == minifyCSS(expandDarkThemeRules(WebUIAssets.css)),
			"the inline style block must be the derived sheet, minified")
		#expect(block.contains(#"@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){color-scheme:dark;--color-bg:#060910"#))
		#expect(block.contains(#"[data-theme="dark"] .button{--btn-bg-active:var(--color-bg-inset)}"#))
		#expect(!block.contains(#":root:not([data-theme="light"]) .button{"#),
			"the inline sheet must not carry a media component mirror")
	}

	@Test("the rule pruner keeps the media token rule and the explicit component overrides")
	func prunerKeepsTheMediaTokenRule() {
		let served = DesignSystemAssets.minifiedCss
		let keepsButton = CSSRulePruner.pruning(served, usedClasses: ["button"])
		#expect(keepsButton.css.contains(#"[data-theme="dark"] .button{--btn-bg-active:var(--color-bg-inset)}"#))
		#expect(keepsButton.css.contains(#":root:not([data-theme="light"]){color-scheme:dark;"#),
			"the media token rule is structural and must survive every prune")
		#expect(!keepsButton.css.contains(#":root:not([data-theme="light"]) .button{"#),
			"no media component mirror exists to keep")
		let dropsButton = CSSRulePruner.pruning(served, usedClasses: ["card"])
		#expect(!dropsButton.css.contains(#"[data-theme="dark"] .button{"#))
		#expect(!dropsButton.css.contains(#":root:not([data-theme="light"]) .button{"#))
		#expect(dropsButton.css.contains(#":root:not([data-theme="light"]){color-scheme:dark;"#))
	}
}
