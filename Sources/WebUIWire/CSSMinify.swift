// MARK: - CSS Miniification

// the sheet's bytes are a shipped surface: `designer/assets/design-system.css`
// is authored for a reader (one declaration per line, indented, with designer
// notes), and a client pays for every byte it never needs. the build runs this
// function over the composed sheet before embedding it, so what ships is
// comment-free and whitespace-collapsed.
//
// three jobs in one scan over the bytes:
//
//   1. drop `/* … */` comments — prose never reaches a client (the first law).
//      a comment is only a comment outside a string and outside `url(…)`. css
//      tokenization treats a comment as a token separator, so when the dropped
//      comment sits between two bytes that could re-tokenize as one unit
//      (`red/**/blue`, `10/**/px`, `u/**/rl(`, `#ff/**/0000`, `@media
//      screen/**/and`) the scan leaves a single space in its place; two sides
//      that cannot fuse (`a/**/.b`) get nothing. the one exception is a `+`
//      combinator in a selector: the whitespace after `+` is dropped as
//      insignificant anyway and a space there would not change the tokens.
//   2. collapse every run of whitespace to at most one space, and to nothing
//      where the grammar makes a space insignificant: around `{ } ; , > + ~`,
//      before `)` / after `(`, after a declaration's `:` (and before it), and
//      after `!` of `!important`. two comma lists keep their padding: a custom
//      property's value (it is a token stream) and the `@layer` order
//      statement, which the cascade probes read literally.
//   3. strip the `;` a declaration block ends with (`.a{color:red}`).
//
// what the scanner never does, because each one changes a rule's meaning:
//
//   - touch a quoted string: `content: "a  b"` keeps both spaces, `content:
//     " *"` keeps its leading one (`url("a b.png")` is copied whole too).
//   - touch an unquoted `url(…)`: a data uri's spaces, commas and semicolons
//     are data, not structure.
//   - fuse two tokens of a custom property's value: the value is an arbitrary
//     token stream, so `--foo: 1px 2px` only collapses its runs (never
//     `1px2px`); the one space it drops is the declaration colon's own.
//   - drop the whitespace `calc()` requires around `+` / `-` (a minus is a
//     name character too: `calc(100% - 4px)` is not `calc(100%-4px)`).
//   - drop the descendant-combinator space before a pseudo-class: `.a :hover`
//     is not `.a:hover`. `:` is read as a declaration colon only inside a
//     declaration block (or an at-rule prelude's parenthesised condition), so
//     a selector's `:` is left alone — the block context stack decides.
//   - fuse the word boundary of an at-rule prelude: `@media (min-width: 600px)
//     and (max-width: 900px)` becomes `@media (min-width:600px) and
//     (max-width:900px)` — the space before `and` survives, the one inside the
//     condition's parentheses does not. `selector(…)` holds a selector, never
//     a declaration, so its contents are treated as selector text.
//   - rewrite `@keyframes` percentages or `@supports` conditions: the block
//     stack knows a grouping at-rule from a declaration at-rule, so a
//     keyframe's `0%`/`from` is selector text and `@font-face`'s body is
//     declarations.
//
// the function is pure and idempotent: every whitespace decision is a function
// of the significant bytes around it, and a second run sees only single spaces,
// so `minifyCSS(minifyCSS(x)) == minifyCSS(x)`. no set or dictionary is
// consulted for output order — the output is the input's bytes in order.
//
// Foundation-free: the scan is over `[UInt8]`, and `String(decoding:as:)` is
// stdlib. host-only after the C2-C html-string split: the stylesheet minifier
// runs in the host build tool, and the embedded leaf does not link it.
#if !hasFeature(Embedded)

/// the minified form of `css`: `/* */` comments gone, whitespace runs collapsed,
/// insignificant whitespace dropped, block-final `;` stripped.
///
/// the transform, per byte, in one pass — see the file header for what each
/// decision preserves, and `Tests/WebUITests/CSSMinifyTests.swift` for the
/// pins (tricky cases, determinism, idempotence, the served sheet's rule
/// sequence compared against the working file's).
public func minifyCSS(_ css: String) -> String {
	String(decoding: minifyCSSBytes(Array(css.utf8)), as: UTF8.self)
}

/// the byte-level minifier behind ``minifyCSS(_:)``: the same transform over
/// the bytes, without building an intermediate `String`.
///
/// `package` so the renderer's inline `<style>` writer shares the one grammar
/// (`Sources/WebUI/HTMLDocument.swift`): the sheet's build-time pass and the
/// page's inline pass are the same code, pinned byte-identical by
/// `UnifiedCSSASTTests`.
package func minifyCSSBytes(_ css: [UInt8]) -> [UInt8] {
	var minifier = CSSByteMinifier()
	minifier.reserve(css.count)
	var index = 0
	while index < css.count {
		let byte = css[index]
		// a comment is prose: dropped wherever a token can start. css treats a
		// comment as a token separator, so a comment dropped between two bytes
		// that could re-tokenize as one unit leaves one space behind.
		if byte == CSSByteMinifier.Byte.slash, index + 1 < css.count,
		   css[index + 1] == CSSByteMinifier.Byte.star {
			let end = CSSByteMinifier.commentEnd(css, from: index + 2)
			if !minifier.pendingSpace, let left = minifier.out.last,
			   let right = CSSByteMinifier.nextSignificantByte(css, from: end),
			   CSSByteMinifier.commentNeedsSeparator(left: left, right: right)
			{
				minifier.pendingSpace = true
			}
			index = end
			continue
		}
		// a whitespace run becomes one pending space; the next significant
		// byte decides whether it survives
		if CSSByteMinifier.isWhitespace(byte) {
			minifier.pendingSpace = true
			minifier.noteWhitespace()
			index += 1
			continue
		}
		// a quoted string is data, copied whole
		if byte == CSSByteMinifier.Byte.doubleQuote || byte == CSSByteMinifier.Byte.singleQuote {
			let end = CSSByteMinifier.stringEnd(css, from: index)
			minifier.emitRun(css[index..<end])
			index = end
			continue
		}
		// `url(…)` is data, quoted or not, copied whole
		if CSSByteMinifier.isURLStart(css, at: index) {
			let end = CSSByteMinifier.urlEnd(css, from: index)
			minifier.emitRun(css[index..<end])
			index = end
			continue
		}
		// a backslash and the byte it escapes are one unit (an escaped `:` is
		// not a colon)
		if byte == CSSByteMinifier.Byte.backslash, index + 1 < css.count {
			minifier.emitRun(css[index..<(index + 2)])
			index += 2
			continue
		}
		minifier.emit(byte)
		index += 1
	}
	return minifier.out
}

// MARK: - the byte scanner

private struct CSSByteMinifier {

	/// the ascii bytes the scan compares against. every decision is on one of
	/// these; any other byte (a multi-byte scalar's continuation byte included)
	/// is an ordinary token byte.
	enum Byte {
		static let tab: UInt8 = 0x09
		static let newline: UInt8 = 0x0A
		static let formFeed: UInt8 = 0x0C
		static let carriageReturn: UInt8 = 0x0D
		static let space: UInt8 = 0x20
		static let bang: UInt8 = 0x21
		static let doubleQuote: UInt8 = 0x22
		static let hash: UInt8 = 0x23
		static let singleQuote: UInt8 = 0x27
		static let openParen: UInt8 = 0x28
		static let closeParen: UInt8 = 0x29
		static let star: UInt8 = 0x2A
		static let plus: UInt8 = 0x2B
		static let comma: UInt8 = 0x2C
		static let minus: UInt8 = 0x2D
		static let dot: UInt8 = 0x2E
		static let slash: UInt8 = 0x2F
		static let colon: UInt8 = 0x3A
		static let semicolon: UInt8 = 0x3B
		static let greaterThan: UInt8 = 0x3E
		static let at: UInt8 = 0x40
		static let backslash: UInt8 = 0x5C
		static let openBrace: UInt8 = 0x7B
		static let closeBrace: UInt8 = 0x7D
		static let tilde: UInt8 = 0x7E
		static let lowerU: UInt8 = 0x75
		static let upperU: UInt8 = 0x55
		static let lowerR: UInt8 = 0x72
		static let upperR: UInt8 = 0x52
		static let lowerL: UInt8 = 0x6C
		static let upperL: UInt8 = 0x4C
	}

	/// what a block's body holds. the distinction is the whole safety story for
	/// `:` — a declaration's colon drops its surrounding space, a selector's
	/// pseudo-class colon keeps it.
	private enum Block {
		/// rules (a grouping at-rule's body, the top level, a `@keyframes` body)
		case rules
		/// declarations (a qualified rule's body, `@font-face`, `@property`, …)
		case declarations
	}

	/// what a parenthesised group holds: `selector(…)` in an at-rule prelude is
	/// a selector, so its `:` is a pseudo-class and its spaces matter.
	private enum Paren {
		case normal
		case selector
	}

	/// at-rules whose block holds declarations rather than rules. the default
	/// for an at-rule this does not name is `rules` — the conservative side:
	/// no `:`-space is dropped where a selector might hide.
	private static let declarationAtRules: Set<String> = [
		"font-face", "property", "page", "counter-style", "font-feature-values",
		"font-palette-values", "color-profile", "position-try", "viewport", "-ms-viewport",
	]

	private(set) var out: [UInt8] = []

	/// true when whitespace was seen since the last significant byte and has
	/// not been emitted or discarded yet.
	var pendingSpace = false

	/// whether a space after the byte just written is insignificant (set when
	/// that byte is written — `:`, `!`, `{`, `}`, `;`, `,`, `(`, `>`, `+`, `~`).
	private var dropSpaceAfter = false

	/// the open blocks, innermost last. empty = the top level, which holds rules.
	private var blocks: [Block] = []

	/// the parenthesised groups of the current statement, innermost last.
	private var parens: [Paren] = []

	/// significant units emitted since the last `{`, `}`, or `;`.
	private var statementTokens = 0
	/// the first byte of the statement's first two units — a statement whose
	/// first two units start with `-` `-` declares a custom property.
	private var firstTokenByte: UInt8 = 0
	private var secondTokenByte: UInt8 = 0
	/// the statement opens with `@`; `atRuleName` is its lowercased name.
	private var statementIsAtRule = false
	private var atRuleName: [UInt8] = []
	private var atRuleNameClosed = false
	/// a declaration's `:` has been emitted in this statement: a second colon at
	/// paren depth 0 is part of the value, not another declaration.
	private var declarationColonEmitted = false

	mutating func reserve(_ bytes: Int) {
		out.reserveCapacity(bytes)
	}

	// MARK: context queries

	private var currentBlock: Block { blocks.last ?? .rules }

	private var isCustomProperty: Bool {
		statementTokens >= 2 && firstTokenByte == Byte.minus && secondTokenByte == Byte.minus
	}

	/// whether a `:` emitted now is a declaration's colon (not a pseudo-class,
	/// not a token inside a value).
	private var colonIsDeclarationColon: Bool {
		if statementIsAtRule {
			// an at-rule prelude's parenthesised condition: `(min-width: 600px)`,
			// `(anchor-name: --a)`. `selector(…)` holds selector text.
			return !parens.isEmpty && !parens.contains(.selector)
		}
		switch currentBlock {
		case .declarations:
			return parens.isEmpty && !declarationColonEmitted
		case .rules:
			return false
		}
	}

	/// the block a `{` opens here, read from the statement that precedes it.
	private var blockOpeningHere: Block {
		guard statementIsAtRule else { return .declarations }
		var name = ""
		name.reserveCapacity(atRuleName.count)
		for byte in atRuleName { name.append(Character(UnicodeScalar(byte))) }
		return Self.declarationAtRules.contains(name) ? .declarations : .rules
	}

	// MARK: emitting

	/// whether a comma's padding survives: a custom property's value keeps its
	/// token spacing, and the `@layer` order statement keeps its authored list —
	/// `@layer webui, webui.utilities;` opens the shipped sheet and is read
	/// literally by the cascade probes (`designer/cascade-probe.mjs`,
	/// `designer/browser-smoke.mjs`), whose pair it is that proves the layer
	/// order. one space, and the statement stays the cascade contract it is.
	private var keepsCommaPadding: Bool {
		if isCustomProperty { return true }
		if statementIsAtRule, currentBlock == .rules, parens.isEmpty {
			return atRuleName == Self.layerName
		}
		return false
	}

	/// `layer`, lowercased, as the at-rule name bytes the scanner collects.
	private static let layerName: [UInt8] = [0x6C, 0x61, 0x79, 0x65, 0x72]

	/// whether a pending space before `byte` is insignificant.
	private func dropsSpaceBefore(_ byte: UInt8) -> Bool {
		switch byte {
		case Byte.openBrace:
			return true
		case Byte.closeParen:
			return !isCustomProperty
		case Byte.closeBrace, Byte.semicolon:
			// a custom property's value is a token stream: its trailing space is
			// left as authored, never deleted
			return !isCustomProperty
		case Byte.comma:
			return !keepsCommaPadding
		case Byte.colon:
			return colonIsDeclarationColon
		case Byte.bang:
			return currentBlock == .declarations && !isCustomProperty
		case Byte.greaterThan, Byte.plus, Byte.tilde:
			return currentBlock == .rules
		default:
			return false
		}
	}

	private mutating func writePendingSpace(next byte: UInt8) {
		let drops = dropsSpaceBefore(byte) || dropSpaceAfter
		if pendingSpace, !out.isEmpty, !drops { out.append(Byte.space) }
		pendingSpace = false
	}

	/// a run of bytes copied verbatim (a string, a `url(…)`, an escape): the
	/// space before it is decided by its first byte, the rest is data.
	mutating func emitRun(_ bytes: ArraySlice<UInt8>) {
		guard let first = bytes.first else { return }
		writePendingSpace(next: first)
		out.append(contentsOf: bytes)
		dropSpaceAfter = false
		recordToken(first)
	}

	/// one structural or token byte.
	mutating func emit(_ byte: UInt8) {
		switch byte {
		case Byte.colon:
			let declaration = colonIsDeclarationColon
			writePendingSpace(next: byte)
			out.append(byte)
			dropSpaceAfter = declaration
			if declaration { declarationColonEmitted = true }
			recordToken(byte)
		case Byte.bang:
			let declaration = currentBlock == .declarations && !isCustomProperty
			writePendingSpace(next: byte)
			out.append(byte)
			dropSpaceAfter = declaration
			recordToken(byte)
		case Byte.openBrace:
			writePendingSpace(next: byte)
			out.append(byte)
			let opened = blockOpeningHere
			blocks.append(opened)
			resetStatement()
			dropSpaceAfter = true
		case Byte.closeBrace:
			// the `;` a block ends with is dead: `.a{color:red;}`
			while out.last == Byte.semicolon { out.removeLast() }
			writePendingSpace(next: byte)
			out.append(byte)
			if !blocks.isEmpty { blocks.removeLast() }
			resetStatement()
			dropSpaceAfter = true
		case Byte.semicolon:
			writePendingSpace(next: byte)
			out.append(byte)
			resetStatement()
			dropSpaceAfter = true
		case Byte.openParen:
			let selectorFunction = selectorFunctionBeforeParen()
			writePendingSpace(next: byte)
			parens.append(selectorFunction ? .selector : .normal)
			out.append(byte)
			dropSpaceAfter = !isCustomProperty
			recordToken(byte)
		case Byte.closeParen:
			writePendingSpace(next: byte)
			if !parens.isEmpty { parens.removeLast() }
			out.append(byte)
			dropSpaceAfter = false
			recordToken(byte)
		case Byte.comma:
			writePendingSpace(next: byte)
			out.append(byte)
			dropSpaceAfter = !keepsCommaPadding
			recordToken(byte)
		case Byte.greaterThan, Byte.plus, Byte.tilde:
			// a selector combinator in a rules context; in a declaration a `+`
			// is `calc` arithmetic, where the space is required
			writePendingSpace(next: byte)
			out.append(byte)
			dropSpaceAfter = currentBlock == .rules
			recordToken(byte)
		default:
			writePendingSpace(next: byte)
			out.append(byte)
			dropSpaceAfter = false
			recordToken(byte)
		}
	}

	// MARK: statement tracking

	/// whitespace ends an at-rule's name: `@media screen` is the at-rule
	/// `media`, not `mediascreen`.
	mutating func noteWhitespace() {
		if statementIsAtRule, statementTokens >= 1 { atRuleNameClosed = true }
	}

	private mutating func resetStatement() {
		statementTokens = 0
		firstTokenByte = 0
		secondTokenByte = 0
		statementIsAtRule = false
		atRuleName.removeAll(keepingCapacity: true)
		atRuleNameClosed = false
		declarationColonEmitted = false
		parens.removeAll(keepingCapacity: true)
	}

	private mutating func recordToken(_ byte: UInt8) {
		if statementTokens == 0 {
			firstTokenByte = byte
			statementIsAtRule = byte == Byte.at
			atRuleName.removeAll(keepingCapacity: true)
			atRuleNameClosed = false
		} else if statementTokens == 1 {
			secondTokenByte = byte
		}
		if statementIsAtRule, statementTokens >= 1 {
			if !atRuleNameClosed, Self.isIdentByte(byte) {
				atRuleName.append(Self.lowercased(byte))
			} else if !atRuleNameClosed {
				atRuleNameClosed = true
			}
		}
		statementTokens += 1
	}

	/// true when the ident immediately before this `(` is `selector`
	/// (case-insensitive): `@supports selector(.a :hover)` holds selector text,
	/// whose descendant space must survive.
	private func selectorFunctionBeforeParen() -> Bool {
		var start = out.count
		while start > 0, Self.isIdentByte(out[start - 1]) { start -= 1 }
		guard out.count - start == 8 else { return false }
		let expected: [UInt8] = [0x73, 0x65, 0x6C, 0x65, 0x63, 0x74, 0x6F, 0x72]
		for offset in 0..<8 where Self.lowercased(out[start + offset]) != expected[offset] {
			return false
		}
		return true
	}

	// MARK: byte helpers

	static func isWhitespace(_ byte: UInt8) -> Bool {
		byte == Byte.space || byte == Byte.tab || byte == Byte.newline
			|| byte == Byte.formFeed || byte == Byte.carriageReturn
	}

	static func isIdentByte(_ byte: UInt8) -> Bool {
		(byte >= 0x61 && byte <= 0x7A) || (byte >= 0x41 && byte <= 0x5A)
			|| (byte >= 0x30 && byte <= 0x39) || byte == Byte.minus || byte == 0x5F
			|| byte >= 0x80
	}

	static func isDigit(_ byte: UInt8) -> Bool {
		byte >= 0x30 && byte <= 0x39
	}

	/// whether a comment dropped between `left` and `right` must leave a
	/// single space so the two sides do not re-tokenize as one unit: both
	/// sides ident/number continuation (`red/**/blue`, `10/**/px`,
	/// `#ff/**/0000`, `div/**/p`), left `@`/`#`/`.`/`+`/`-`/digit and right
	/// ident or digit (`@/**/media`, `.5`-style prefixes), or left ident byte
	/// and right `(` (`u/**/rl(` would become a `url(` token). a
	/// delimiter+delimiter pair (`.a/**/.b`) cannot fuse and gets nothing.
	/// the caller sets one pending space, which the normal whitespace rules
	/// keep for every right byte above except a `+` combinator in a selector
	/// (where the space is insignificant and does not change the tokens).
	static func commentNeedsSeparator(left: UInt8, right: UInt8) -> Bool {
		if isIdentByte(left), isIdentByte(right) { return true }
		if left == Byte.at || left == Byte.hash || left == Byte.dot
			|| left == Byte.plus || left == Byte.minus
		{
			return isIdentByte(right) || isDigit(right)
		}
		return isIdentByte(left) && right == Byte.openParen
	}

	/// the first byte at or after `start` that is neither whitespace nor a
	/// comment; nil when only those remain.
	static func nextSignificantByte(_ css: [UInt8], from start: Int) -> UInt8? {
		var index = start
		while index < css.count {
			let byte = css[index]
			if isWhitespace(byte) { index += 1; continue }
			if byte == Byte.slash, index + 1 < css.count, css[index + 1] == Byte.star {
				index = commentEnd(css, from: index + 2)
				continue
			}
			return byte
		}
		return nil
	}

	static func lowercased(_ byte: UInt8) -> UInt8 {
		(byte >= 0x41 && byte <= 0x5A) ? byte + 32 : byte
	}

	// MARK: runs

	/// the index just past the `*/` closing a comment whose body starts at
	/// `start`; an unterminated comment runs to the end (it never ships).
	static func commentEnd(_ css: [UInt8], from start: Int) -> Int {
		var index = start
		while index + 1 < css.count {
			if css[index] == Byte.star, css[index + 1] == Byte.slash { return index + 2 }
			index += 1
		}
		return css.count
	}

	/// the index just past the closing quote of the string starting at `start`;
	/// an unterminated string runs to the end. `\` escapes the next byte, so
	/// `"a\"b"` is one string.
	static func stringEnd(_ css: [UInt8], from start: Int) -> Int {
		let quote = css[start]
		var index = start + 1
		while index < css.count {
			let byte = css[index]
			if byte == Byte.backslash { index += 2; continue }
			if byte == quote { return index + 1 }
			index += 1
		}
		return css.count
	}

	/// whether a `url(` token starts at `index` (case-insensitive, and not the
	/// tail of a longer ident).
	static func isURLStart(_ css: [UInt8], at index: Int) -> Bool {
		guard index + 3 < css.count else { return false }
		let first = css[index]
		guard first == Byte.lowerU || first == Byte.upperU else { return false }
		let second = css[index + 1]
		guard second == Byte.lowerR || second == Byte.upperR else { return false }
		let third = css[index + 2]
		guard third == Byte.lowerL || third == Byte.upperL else { return false }
		guard css[index + 3] == Byte.openParen else { return false }
		if index > 0, isIdentByte(css[index - 1]) { return false }
		return true
	}

	/// the index just past the `)` closing the `url(` token at `start`, quotes
	/// and escapes inside it included; an unterminated `url(` runs to the end.
	static func urlEnd(_ css: [UInt8], from start: Int) -> Int {
		var index = start + 4
		var depth = 1
		var quote: UInt8 = 0
		while index < css.count {
			let byte = css[index]
			if quote != 0 {
				if byte == Byte.backslash { index += 2; continue }
				if byte == quote { quote = 0 }
				index += 1
				continue
			}
			if byte == Byte.doubleQuote || byte == Byte.singleQuote {
				quote = byte
				index += 1
				continue
			}
			if byte == Byte.backslash { index += 2; continue }
			if byte == Byte.openParen {
				depth += 1
			} else if byte == Byte.closeParen {
				depth -= 1
				if depth == 0 { return index + 1 }
			}
			index += 1
		}
		return css.count
	}
}

// MARK: - one authored dark pass, one derived media token rule
//
// dark is authored once, in the explicit `[data-theme="dark"]` rules (the resolved-theme
// attribute the runtime writes in its pre-paint prelude): the `:root[data-theme="dark"]`
// token block and the component overrides re-keyed under `[data-theme="dark"]`. a page
// that ships the runtime gets that whole pass.
//
// a page with `includeRuntime: false` has no script to set the attribute, so the shipped
// sheet also carries a `@media (prefers-color-scheme: dark)` block prefixed
// `:root:not([data-theme="light"])` — the OS-dark encoding. it carries the token rule
// ONLY: the `:root[data-theme="dark"]` declarations plus `color-scheme: dark`, so every
// token-driven colour resolves dark-correct without js. the component-level overrides
// (the `[data-theme="dark"] X` rules) are not mirrored into the media block: they ship
// once, under the explicit attribute, so a no-js page keeps the base declaration of a
// component whose dark tweak is a non-token value.
//
// the working file authors the explicit form plus a STUB media block: its only child is
// the `:root:not([data-theme="light"])` rule and that rule declares nothing but
// `color-scheme: dark` (preludes are compared after removing comments and whitespace;
// the media prelude ascii-case-insensitively). a stub body carrying any other
// declaration refuses the derivation — the body is never partly overwritten — so the
// pass is total on the one authored file and a no-op everywhere else: the served sheet
// (whose media block already declares tokens), a host theme sheet (which carries its
// own palette pass), a page-scoped stylesheet. calling it twice returns the same bytes.
//
// `CSSRulePruner` sees the media token rule as structural — its selector names no class
// — so it is kept by every prune. the output is a pure function of the input bytes.

/// derive the `@media (prefers-color-scheme: dark)` token rule from the authored
/// `:root[data-theme="dark"]` rule — see the section header above the scanner.
///
/// the byte door skips the scan (and the string conversion) when the payload cannot
/// carry a stub: a stylesheet without `prefers-color-scheme` in it has no dark media
/// block to fill.
package func expandingDarkThemeRules(_ css: [UInt8]) -> [UInt8] {
	guard DarkPass.containsBytes(css, DarkPass.mediaNeedle),
	      DarkPass.containsBytes(css, DarkPass.themeNeedle)
	else { return css }
	return Array(expandDarkThemeRules(String(decoding: css, as: UTF8.self)).utf8)
}

/// the string form of ``expandingDarkThemeRules(_:)``: the stylesheet with its dark
/// media stub filled with the token rule, or the input unchanged.
package func expandDarkThemeRules(_ css: String) -> String {
	let chars = Array(css)
	let nodes = DarkPass.scan(chars, from: 0, to: chars.count)
	var sources = DarkPassSources()
	DarkPass.gather(chars, nodes, insideDarkMedia: false, into: &sources)
	guard sources.mediaBlocks.count == 1 else { return css }
	let media = sources.mediaBlocks[0]
	// the stub test: one child, the system token rule (compared after
	// removing comments and whitespace), whose body carries nothing but its
	// `color-scheme: dark` declaration. any other declaration in the body
	// refuses the expansion rather than being dropped, and any custom property
	// in it means the block is already a pass.
	guard media.children.count == 1,
	      case .rule(let stubPrelude, let stubBodyStart, let stubBodyEnd) = media.children[0].kind,
	      DarkPass.compact(DarkPass.removingComments(stubPrelude)) == DarkPass.mediaPrefix
	else { return css }
	let stubBody = String(chars[stubBodyStart..<stubBodyEnd])
	guard DarkPass.stubBodyIsClean(stubBody) else { return css }
	// a stub with no explicit token rule has nothing to derive
	guard let tokenBody = sources.tokenBody else { return css }
	let line = DarkPass.mediaPrefix + "{" + DarkPass.tokenDeclarations(from: tokenBody) + "}"
	let block = "\n" + line + "\n"
	return String(chars[0..<media.bodyStart]) + block + String(chars[media.bodyEnd...])
}

/// what the derivation reads off the stylesheet: the explicit token rule and the dark
/// media blocks found.
private struct DarkPassSources {
	var tokenBody: String?
	var mediaBlocks: [(bodyStart: Int, bodyEnd: Int, children: [DarkPassNode])] = []
}

/// one node of the flat scan: a qualified rule or a grouping at-rule block, with the
/// character range of its body so the media block can be spliced in place.
private struct DarkPassNode {
	enum Kind {
		case rule(prelude: String, bodyStart: Int, bodyEnd: Int)
		case group(prelude: String, bodyStart: Int, bodyEnd: Int, children: [DarkPassNode])
	}
	let kind: Kind
}

private enum DarkPass {
	static let mediaPrefix = ":root:not([data-theme=\"light\"])"
	static let mediaPrelude = "@media(prefers-color-scheme:dark)"
	static let tokenPrelude = ":root[data-theme=\"dark\"]"
	static let mediaNeedle: [UInt8] = Array("prefers-color-scheme".utf8)
	static let themeNeedle: [UInt8] = Array("[data-theme=\"dark\"]".utf8)

	/// grouping at-rules whose body holds rules rather than declarations.
	static let groupingAtRules: Set<String> = [
		"layer", "media", "supports", "container", "scope", "starting-style", "document",
	]

	// MARK: bytes

	/// whether `haystack` contains `needle` byte for byte.
	static func containsBytes(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
		guard let first = needle.first, haystack.count >= needle.count else { return false }
		var index = 0
		while index <= haystack.count - needle.count {
			if haystack[index] == first {
				var matched = true
				var offset = 1
				while offset < needle.count {
					if haystack[index + offset] != needle[offset] {
						matched = false
						break
					}
					offset += 1
				}
				if matched { return true }
			}
			index += 1
		}
		return false
	}

	// MARK: text helpers

	static func trimmed(_ text: String) -> String {
		var start = text.startIndex
		var end = text.endIndex
		while start < end, text[start].isWhitespace { start = text.index(after: start) }
		while end > start, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
		return String(text[start..<end])
	}

	/// the text without its whitespace — the form a prelude is compared in.
	static func compact(_ text: String) -> String {
		String(text.filter { !$0.isWhitespace })
	}

	/// the text without comments or whitespace, ascii-lowercased: the form the
	/// dark media prelude is compared in, so `@MEDIA
	/// (PREFERS-COLOR-SCHEME: DARK)` or a note between the tokens still names
	/// the one dark media block.
	static func compactLowercased(_ text: String) -> String {
		String(removingComments(text).filter { !$0.isWhitespace }).lowercased()
	}

	/// whether a stub body carries nothing besides its `color-scheme: dark`
	/// declaration (comments removed first, so a designer note does not
	/// disarm the pass). the derivation replaces the whole body, so any other
	/// declaration — a custom property or an authored non-token rule — must
	/// leave the sheet unchanged rather than be dropped.
	static func stubBodyIsClean(_ body: String) -> Bool {
		let cleaned = removingComments(body)
		for part in splitTopLevel(cleaned, separator: ";") {
			let declaration = trimmed(part)
			if declaration.isEmpty { continue }
			guard let colon = declaration.firstIndex(of: ":") else { return false }
			let name = trimmed(String(declaration[declaration.startIndex..<colon])).lowercased()
			let value = compact(String(declaration[declaration.index(after: colon)...])).lowercased()
			guard name == "color-scheme", value == "dark" else { return false }
		}
		return true
	}

	/// the text without `/* … */` comments, quoted strings left whole.
	static func removingComments(_ text: String) -> String {
		let chars = Array(text)
		var out: [Character] = []
		out.reserveCapacity(chars.count)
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
				var closed = false
				while cursor + 1 < chars.count {
					if chars[cursor] == "*", chars[cursor + 1] == "/" {
						cursor += 2
						closed = true
						break
					}
					cursor += 1
				}
				index = closed ? cursor : chars.count
				continue
			}
			out.append(character)
			index += 1
		}
		return String(out)
	}

	/// split on a top-level separator: commas, brackets and quoted strings do not split.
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
		return parts.map(trimmed)
	}

	// MARK: scan

	/// the index just past the `*/` closing the comment that opens at `start`, or
	/// `end` when it never closes. a designer note may carry a brace
	/// (`chip--{variant}`), so the scanner must step over one rather than count it.
	static func commentEnd(_ chars: [Character], from start: Int, end: Int) -> Int {
		var cursor = start + 2
		while cursor + 1 < end {
			if chars[cursor] == "*", chars[cursor + 1] == "/" { return cursor + 2 }
			cursor += 1
		}
		return end
	}

	/// grouping at-rules whose block holds rules; `@keyframes`, `@font-face` and
	/// friends are copied past, their bodies never scanned for rules.
	static func isGrouping(_ prelude: String) -> Bool {
		let cleaned = trimmed(removingComments(prelude))
		guard cleaned.hasPrefix("@") else { return false }
		var name = ""
		var index = cleaned.index(after: cleaned.startIndex)
		while index < cleaned.endIndex, cleaned[index].isLetter || cleaned[index] == "-" {
			name.append(cleaned[index])
			index = cleaned.index(after: index)
		}
		return groupingAtRules.contains(name.lowercased())
	}

	/// the nodes of one nesting level over `chars[start..<end]`.
	static func scan(_ chars: [Character], from start: Int, to end: Int) -> [DarkPassNode] {
		var nodes: [DarkPassNode] = []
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
			switch character {
			case "/":
				if index + 1 < end, chars[index + 1] == "*" {
					index = commentEnd(chars, from: index, end: end)
					continue
				}
				index += 1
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
				let prelude = trimmed(String(chars[statementStart..<index]))
				guard let close = matchingBrace(chars, open: index, end: end) else { return nodes }
				let bodyStart = index + 1
				if isGrouping(prelude) {
					let children = scan(chars, from: bodyStart, to: close)
					nodes.append(DarkPassNode(kind: .group(
						prelude: prelude, bodyStart: bodyStart, bodyEnd: close, children: children
					)))
				} else if !trimmed(removingComments(prelude)).hasPrefix("@") {
					nodes.append(DarkPassNode(kind: .rule(
						prelude: prelude, bodyStart: bodyStart, bodyEnd: close
					)))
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
		return nodes
	}

	/// the index of the `}` matching the `{` at `open`, quoted strings and comments
	/// skipped, or nil when the sheet is unbalanced.
	static func matchingBrace(_ chars: [Character], open: Int, end: Int) -> Int? {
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
				index = commentEnd(chars, from: index, end: end)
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

	// MARK: gather

	/// read the explicit token rule and the dark media blocks off the tree.
	static func gather(
		_ chars: [Character],
		_ nodes: [DarkPassNode],
		insideDarkMedia: Bool,
		into sources: inout DarkPassSources
	) {
		for node in nodes {
			switch node.kind {
			// a grouping at-rule's prelude is compared after removing its
			// comments, its whitespace and (for the at-rule name and media
			// query, both ascii case-insensitive) its case
			case .group(let prelude, let bodyStart, let bodyEnd, let children):
				let isDarkMedia = compactLowercased(prelude) == mediaPrelude
				if isDarkMedia {
					sources.mediaBlocks.append((bodyStart, bodyEnd, children))
				}
				gather(chars, children, insideDarkMedia: insideDarkMedia || isDarkMedia, into: &sources)
			case .rule(let prelude, let bodyStart, let bodyEnd):
				if insideDarkMedia { continue }
				guard compact(removingComments(prelude)) == tokenPrelude else { continue }
				sources.tokenBody = String(chars[bodyStart..<bodyEnd])
			}
		}
	}

	// MARK: declarations

	/// the media token rule's declaration list: `color-scheme: dark` then every
	/// declaration of the explicit token rule, in authored order and without its prose.
	static func tokenDeclarations(from body: String) -> String {
		let cleaned = removingComments(body)
		var declarations: [String] = ["color-scheme: dark"]
		for part in splitTopLevel(cleaned, separator: ";") {
			let declaration = trimmed(part)
			if declaration.isEmpty { continue }
			guard let colon = declaration.firstIndex(of: ":") else { continue }
			let name = trimmed(String(declaration[declaration.startIndex..<colon]))
			if name == "color-scheme" { continue }
			declarations.append(declaration)
		}
		return declarations.joined(separator: ";") + ";"
	}
}
#endif
