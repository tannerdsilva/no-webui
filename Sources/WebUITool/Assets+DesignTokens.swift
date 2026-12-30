import Foundation
import WebUIBuild
import WebUIWire

extension WebUIAssetTool {
	// MARK: - DesignToken generation
	//
	// enumerates the custom properties that appear inside a `:root` block
	// (at any nesting, so `@media (prefers-color-scheme: dark) { :root { ... } }`
	// counts too). only `:root`-scoped tokens respond to a later `:root`
	// override, so component-scoped custom properties (`.btn { --btn-bg: ... }`)
	// are deliberately excluded — they are restyled through theme rules, not
	// token overrides.

	/// custom properties declared inside any `:root` block, first-declaration
	/// order, deduplicated.
	static func rootTokens(in css: String) throws -> [String] {
		let clean = stripCSSComments(css)
		var stack: [String] = []
		var names: [String] = []
		var seen = Set<String>()
		var pending = ""
		var i = clean.startIndex
		while i < clean.endIndex {
			let c = clean[i]
			if c == "{" {
				stack.append(pending.trimmingCharacters(in: .whitespacesAndNewlines))
				pending = ""
				i = clean.index(after: i)
			} else if c == "}" {
				if !stack.isEmpty { stack.removeLast() }
				pending = ""
				i = clean.index(after: i)
			} else if c == ";", !stack.isEmpty {
				pending = ""
				i = clean.index(after: i)
			} else if c == "-", isStartOfTokenDecl(clean, at: i) {
				guard let (name, end) = parseTokenName(clean, from: i) else {
					pending.append(c)
					i = clean.index(after: i)
					continue
				}
				if stack.contains(":root"), !seen.contains(name) {
					seen.insert(name)
					names.append(name)
				}
				i = end
			} else {
				pending.append(c)
				i = clean.index(after: i)
			}
		}
		return names
	}

	static func stripCSSComments(_ css: String) -> String {
		var out = ""
		out.reserveCapacity(css.utf8.count)
		var i = css.startIndex
		while i < css.endIndex {
			let c = css[i]
			if c == "/", css.index(after: i) != css.endIndex, css[css.index(after: i)] == "*" {
				var j = css.index(after: i)
				j = css.index(after: j)
				var closed = false
				while j != css.endIndex {
					if css[j] == "*", css.index(after: j) != css.endIndex, css[css.index(after: j)] == "/" {
						closed = true
						j = css.index(after: j)
						j = css.index(after: j)
						break
					}
					j = css.index(after: j)
				}
				i = j
				if closed { continue }
			}
			out.append(c)
			i = css.index(after: i)
		}
		return out
	}

	/// true when `css[i]` begins a custom property declaration (`--name:`) as
	/// opposed to a `var(--name)` reference.
	static func isStartOfTokenDecl(_ css: String, at i: String.Index) -> Bool {
		// the char before must not be a letter/digit/hyphen (a `var(--x)`
		// reference has `(` before; `--x` inside a value's `var(...)` is not a
		// declaration). a declaration appears right after `{`, `;`, or `}` +
		// whitespace.
		guard i != css.startIndex else { return true }
		let prev = css[css.index(before: i)]
		return !(prev.isLetter || prev.isNumber || prev == "-")
	}

	/// parses `--name` and the following optional whitespace + `:`. returns
	/// the name and the index just past the colon when a `:` follows; returns
	/// nil when the `--` is a `var(--name)` reference or other non-declaration
	/// (so the caller falls back to character-by-character scanning).
	static func parseTokenName(_ css: String, from i: String.Index) -> (name: String, end: String.Index)? {
		var j = css.index(after: i) // skip first '-'
		j = css.index(after: j)     // skip second '-'
		var name = ""
		while j != css.endIndex, isNameChar(css[j]) {
			name.append(css[j])
			j = css.index(after: j)
		}
		guard !name.isEmpty else { return nil }
		var k = j
		while k != css.endIndex, css[k] == " " || css[k] == "\t" {
			k = css.index(after: k)
		}
		guard k != css.endIndex, css[k] == ":" else { return nil }
		return (name, css.index(after: k))
	}

	static func isNameChar(_ c: Character) -> Bool {
		c.isLetter || c.isNumber || c == "-" || c == "_"
	}

	/// maps `color-primary-solid` → `colorPrimarySolid`. deterministic and
	/// collision-checked; Swift keywords are backticked; a leading digit gets
	/// a `token` prefix so every case name is a legal identifier.
	static func camelCase(_ name: String) -> String {
		let parts = name.split(separator: "-", omittingEmptySubsequences: true)
		guard let first = parts.first else { return name }
		var result = String(first)
		for part in parts.dropFirst() {
			result += part.prefix(1).uppercased() + part.dropFirst()
		}
		if let digit = result.first, digit.isNumber {
			result = "token" + result
		}
		if swiftKeywords.contains(result) {
			return "`\(result)`"
		}
		return result
	}

	static let swiftKeywords: Set<String> = [
		"associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
		"func", "import", "init", "inout", "internal", "let", "open", "operator",
		"private", "protocol", "public", "rethrows", "static", "struct",
		"subscript", "typealias", "var", "break", "case", "continue", "default",
		"defer", "do", "else", "fallthrough", "for", "guard", "if", "in",
		"repeat", "return", "switch", "where", "while", "as", "any", "catch",
		"false", "is", "nil", "super", "self", "Self", "throw", "throws", "true",
		"try", "await", "actor", "async", "borrowing", "consuming", "distributed",
		"each", "macro", "nonisolated", "package", "some", "sending", "then",
		"isolated",
	]

	static func designTokenSource(from css: String) throws -> String {
		let names = try rootTokens(in: css)
		var caseLines: [String] = []
		var seenCaseNames = Set<String>()
		for name in names {
			let caseName = camelCase(name)
			guard seenCaseNames.insert(caseName).inserted else {
				throw TokenGenerationError.camelCaseCollision(name)
			}
			caseLines.append("\tcase \(caseName) = \"\(name)\"")
		}
		let cases = caseLines.joined(separator: "\n")
		let count = names.count
		// the (a) side of the completeness check, emitted verbatim: the exact
		// names `rootTokens(in:)` found, so the two-way check's generated half
		// and the test's independent read of the same file must agree.
		let namesArray = names.map { name in "\t\t\"\(name)\"," }.joined(separator: "\n")
		return """
        /// design tokens declared on `:root` in `design-system.css`, generated
        /// by `WebUIAssetPlugin`. exactly the custom properties that respond to
        /// a later `:root` override — the theme surface. component-scoped custom
        /// properties are excluded by construction.
        public enum DesignToken: String, CaseIterable, Hashable, Sendable {
        \(cases)

        \t/// the css custom property name, including the leading `--`.
        \tpublic var cssVariable: String { "--\\(rawValue)" }
        \t/// number of tokens enumerated from the shipped stylesheet.
        \tpublic static let tokenCount = \(count)
        }

        // MARK: - MissingToken

        /// a token the completeness check could not reconcile.
        ///
        /// a ``MissingToken`` names exactly one thing — the token — and says
        /// how it is missing. the generated ``DesignToken.verify(_:)`` and the
        /// token-completeness test suite both report these, so a hole in
        /// either direction is a named failure, not a muddle.
        public struct MissingToken: Sendable, Equatable {
        \t/// how the token is missing.
        \tpublic enum Kind: String, Sendable, Equatable {
        \t\t/// the stylesheet declares `--<name>` but no ``DesignToken`` reader exists.
        \t\tcase notInVocabulary
        \t\t/// a ``DesignToken`` reader names `--<name>` but the stylesheet does not declare it.
        \t\tcase notInStylesheet
        \t\t/// a theme reads the token on an axis its name does not allow.
        \t\tcase misplacedAxis
        \t}
        \t/// the css custom-property name, without the leading `--`.
        \tpublic let name: String
        \t/// the failure mode.
        \tpublic let kind: Kind

        \tpublic init(name: String, kind: Kind) {
        \t\tself.name = name
        \t\tself.kind = kind
        \t}
        }

        // MARK: - completeness (generated with the vocabulary)

        extension DesignToken {
        \t/// the names declared on `:root` in the shipped stylesheet, in
        \t/// first-declaration order. this is the (a) side of the completeness
        \t/// check: the vocabulary must read exactly these names.
        \tpublic static let stylesheetTokenNames: [String] = [
        \(namesArray)
        \t]

        \t/// the theme audit: every token a theme reads on one of its five
        \t/// axes must be a real stylesheet token, read on the axis its name
        \t/// declares (``MissingToken/Kind/notInStylesheet`` and
        \t/// ``MissingToken/Kind/misplacedAxis``).
        \t///
        \t/// returns one ``MissingToken`` per violation, sorted by token name.
        \t/// a token a theme places on the wrong axis is read as a value the
        \t/// author never wrote (the later axis wins on a duplicate), so a
        \t/// hand-written ``DesignTheme`` conformance that routes `space4`
        \t/// through `motion` is exactly the kind of silent precedence
        \t/// surprise this catches.
        \tpublic static func verify(_ theme: any DesignTheme.Type) -> [MissingToken] {
        \t\tlet declared = Set(stylesheetTokenNames)
        \t\tvar findings: [MissingToken] = []
        \t\tfunc audit(_ axis: DesignTokenAxis, _ tokens: [DesignToken]) {
        \t\t\tfor token in tokens {
        \t\t\t\tif !declared.contains(token.rawValue) {
        \t\t\t\t\tfindings.append(MissingToken(name: token.rawValue, kind: .notInStylesheet))
        \t\t\t\t} else if token.axis != axis {
        \t\t\t\t\tfindings.append(MissingToken(name: token.rawValue, kind: .misplacedAxis))
        \t\t\t\t}
        \t\t\t}
        \t\t}
        \t\taudit(.palette, Array(theme.palette.tokens.keys))
        \t\taudit(.spacing, Array(theme.spacing.tokens.keys))
        \t\taudit(.radii, Array(theme.radii.tokens.keys))
        \t\taudit(.typography, Array(theme.typography.tokens.keys))
        \t\taudit(.motion, Array(theme.motion.tokens.keys))
        \t\treturn findings.sorted { $0.name < $1.name }
        \t}
        }
        """
	}
}
