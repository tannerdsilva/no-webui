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
//      a comment is only a comment outside a string and outside `url(…)`.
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
		// a comment is prose: dropped wherever a token can start
		if byte == CSSByteMinifier.Byte.slash, index + 1 < css.count,
		   css[index + 1] == CSSByteMinifier.Byte.star {
			index = CSSByteMinifier.commentEnd(css, from: index + 2)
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
		static let singleQuote: UInt8 = 0x27
		static let openParen: UInt8 = 0x28
		static let closeParen: UInt8 = 0x29
		static let star: UInt8 = 0x2A
		static let plus: UInt8 = 0x2B
		static let comma: UInt8 = 0x2C
		static let minus: UInt8 = 0x2D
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
#endif
