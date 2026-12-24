// MARK: - ProseGuard
//
// the first law's enforcement, in the core so the asset tool, the tests and any
// future gate can share one definition: prose never reaches a client.
//
// the payloads a client can receive are the minified sheet and the three js
// assets. the *working* sheet is allowed designer notes — they are stripped by
// `minifyCSS` before embedding — but the js assets have no strip step, so their
// source must be clean. a prose guard run over the payloads turns "the client
// never sees a comment" from a hope into a build-time fact.
//
// why a scanner and not `grep -c '//'`: a `//` inside a string is not a comment
// (the engine carries `'ws://'`), and a `/*` inside a css string is not a comment
// either. a naive count reports prose where there is none — and a gate that
// cries wolf is a gate people learn to ignore. this scanner reads comments only
// where the language says one can start.
//
// known limit, stated rather than hidden: javascript regex literals are
// disambiguated from division by the previous significant character or
// keyword (`= /re/`, `return /re/`). a regex whose *body* opens a comment
// delimiter after a token that cannot precede one (e.g. `foo()/a\/\//`) is
// therefore read as a comment and reported; build the pattern from a string
// when that comes up. false positives are otherwise structurally impossible,
// and every comment that opens in code position is reported.
//
// classic scripts also admit two html-like comments (Annex B): `<!--` opens a
// line comment anywhere a token can start, and `-->` opens one at the start of
// a line (only whitespace, comments or a line terminator before it). every
// javascript line terminator ends a line here — `\n`, `\r`, the `\r\n` grapheme,
// U+2028 and U+2029 — in every mode, so the line numbers and the `-->` branch
// match the minifier. both are reported here so prose cannot ride them past
// the build gate.
#if !hasFeature(Embedded) // host-only: ProseGuard is the build's prose gate, never an island path
package enum ProseGuard {

	/// which comment syntax to read.
	package enum Language: Sendable {
		/// block comments only — `//` is not a css comment.
		case css
		case javaScript
	}

	/// one comment found where a client could receive it.
	package struct Finding: Sendable, CustomStringConvertible {
		/// 1-based line number of the comment's opening delimiter.
		package let line: Int
		/// the comment's opening line, trimmed — enough to recognize the prose.
		package let text: String

		package var description: String { "line \(line): \(text)" }
	}

	/// every comment in `text`, in document order.
	package static func findings(in text: String, language: Language) -> [Finding] {
		var scanner = Scanner(language: language)
		return scanner.run(text)
	}

	/// the guard, as one pass. an explicit mode stack rather than an index into a
	/// split: the languages interleave strings, template literals and two comment
	/// forms, and the whole point is to get each case exactly right.
	private struct Scanner {
		let language: Language
		var findings: [Finding] = []

		private enum Mode { case code, singleQuote, doubleQuote, template, lineComment, blockComment }

		/// characters that cannot end an expression, so a following `/` opens a
		/// regex literal rather than a division (`= /re/`).
		private static let regexPreceders: Set<Character> = [
			"(", ",", "=", ":", "[", "!", "&", "|", "?", "{", "}", ";", "+", "-", "*", "%", "^", "<", ">", "~",
		]

		/// keywords that cannot end an expression, so a `/` after one opens a
		/// regex literal too (`return /re/`, `typeof /re/`). without these a
		/// regex body carrying `<!--` is scanned as division and reported.
		/// contextual `of` is deliberately absent: `JSMinify` lexes it as an
		/// identifier (division after it), so the pair agrees — `for (x of
		/// /<!--/)` is reported here rather than silently passing the minifier.
		private static let keywordPreceders: Set<String> = [
			"return", "typeof", "case", "throw", "delete", "void", "new", "in", "else", "do",
			"yield", "await", "instanceof",
		]

		/// every javascript line terminator: `\n`, `\r`, `\r\n` (one grapheme in
		/// swift), U+2028 and U+2029. the annex B `-->` branch and the line
		/// counter both reset on each of them.
		private static func isLineTerminator(_ c: Character) -> Bool {
			c == "\n" || c == "\r" || c == "\r\n" || c == "\u{2028}" || c == "\u{2029}"
		}

		/// ascii identifier characters, so a preceder word can be read back.
		private static func isIdentifierPart(_ c: Character) -> Bool {
			c == "_" || c == "$" || c.isLetter || c.isNumber
		}

		mutating func run(_ text: String) -> [Finding] {
			let chars = Array(text)
			var modes: [Mode] = [.code]
			/// brace depth of each open `${ … }` hole; parallel to the open holes,
			/// in order. only meaningful while the top mode is `.code`.
			var holes: [Int] = []
			var i = 0
			var line = 1
			/// false once any code character has been consumed on the current
			/// line; `-->` only opens a comment at line start.
			var lineHasCode = false

			func previousSignificant(_ at: Int) -> Character? {
				var j = at - 1
				while j >= 0, chars[j].isWhitespace { j -= 1 }
				return j >= 0 ? chars[j] : nil
			}

			/// the identifier word immediately before `at`, skipping whitespace.
			/// nil when the word is a member name (`obj.return`, `obj?.return`,
			/// `obj . return`): a property access ends an expression, so a `/`
			/// after it is division, not a regex literal.
			func identifierBefore(_ at: Int) -> String? {
				var j = at - 1
				while j >= 0, chars[j].isWhitespace { j -= 1 }
				guard j >= 0, Scanner.isIdentifierPart(chars[j]) else { return nil }
				var start = j
				while start > 0, Scanner.isIdentifierPart(chars[start - 1]) { start -= 1 }
				var before = start - 1
				while before >= 0, chars[before].isWhitespace { before -= 1 }
				if before >= 0, chars[before] == "." { return nil }
				return String(chars[start...j])
			}

			/// whether a `/` at `at` opens a regex literal: after a punctuator
			/// that cannot end an expression, or after a keyword that cannot.
			func regexPreceded(_ at: Int) -> Bool {
				if let prev = previousSignificant(at), Scanner.regexPreceders.contains(prev) { return true }
				if let word = identifierBefore(at), Scanner.keywordPreceders.contains(word) { return true }
				return false
			}

			while i < chars.count {
				let c = chars[i]
				switch modes[modes.count - 1] {
				case .code:
					if Scanner.isLineTerminator(c) { line += 1; lineHasCode = false; i += 1; continue }
					if language == .javaScript,
					   c == "<", i + 3 < chars.count, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
						record(chars, from: i, delimiter: 4, label: "<!--", line: line)
						modes.append(.lineComment)
						lineHasCode = true
						i += 4
						continue
					}
					if language == .javaScript, !lineHasCode,
					   c == "-", i + 2 < chars.count, chars[i + 1] == "-", chars[i + 2] == ">" {
						record(chars, from: i, delimiter: 3, label: "-->", line: line)
						modes.append(.lineComment)
						lineHasCode = true
						i += 3
						continue
					}
					if language == .javaScript, c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
						record(chars, from: i, delimiter: 2, label: "//", line: line)
						modes.append(.lineComment)
						lineHasCode = true
						i += 2
						continue
					}
					if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
						record(chars, from: i, delimiter: 2, label: "/*", line: line)
						modes.append(.blockComment)
						i += 2
						continue
					}
					if language == .javaScript, c == "/", regexPreceded(i) {
						i += 1
						var inClass = false
						while i < chars.count {
							let r = chars[i]
							if r == "\\" { i += 2; continue }
							if Scanner.isLineTerminator(r) { break }
							if r == "[" { inClass = true }
							else if r == "]" { inClass = false }
							else if r == "/", !inClass { i += 1; break }
							i += 1
						}
						lineHasCode = true
						continue
					}
					if c == "\"" { modes.append(.doubleQuote); lineHasCode = true; i += 1; continue }
					if c == "'" { modes.append(.singleQuote); lineHasCode = true; i += 1; continue }
					if c == "`", language == .javaScript { modes.append(.template); lineHasCode = true; i += 1; continue }
					if c == "{", !holes.isEmpty { holes[holes.count - 1] += 1; i += 1; continue }
					if c == "}", !holes.isEmpty {
						holes[holes.count - 1] -= 1
						if holes[holes.count - 1] == 0 {
							holes.removeLast()
							modes.removeLast()
						}
						i += 1
						continue
					}
					if !c.isWhitespace { lineHasCode = true }
					i += 1
				case .singleQuote, .doubleQuote:
					let quote: Character = modes[modes.count - 1] == .doubleQuote ? "\"" : "'"
					if c == "\\" {
						// a line continuation (`\` + LF/CRLF/CR/LS/PS) spans a line:
						// count it so later findings keep their real line number.
						if i + 1 < chars.count, Scanner.isLineTerminator(chars[i + 1]) {
							line += 1
							lineHasCode = false
						}
						i += 2
						continue
					}
					if Scanner.isLineTerminator(c) { line += 1; lineHasCode = false }
					else if !c.isWhitespace { lineHasCode = true }
					if c == quote { modes.removeLast() }
					i += 1
				case .template:
					if c == "\\" {
						if i + 1 < chars.count, Scanner.isLineTerminator(chars[i + 1]) {
							line += 1
							lineHasCode = false
						}
						i += 2
						continue
					}
					if Scanner.isLineTerminator(c) { line += 1; lineHasCode = false; i += 1; continue }
					if c == "`" { modes.removeLast(); lineHasCode = true; i += 1; continue }
					if c == "$", i + 1 < chars.count, chars[i + 1] == "{" {
						holes.append(1)
						modes.append(.code)
						lineHasCode = true
						i += 2
						continue
					}
					if !c.isWhitespace { lineHasCode = true }
					i += 1
				case .lineComment:
					if Scanner.isLineTerminator(c) { modes.removeLast(); line += 1; lineHasCode = false }
					i += 1
				case .blockComment:
					if c == "*", i + 1 < chars.count, chars[i + 1] == "/" {
						modes.removeLast()
						i += 2
						continue
					}
					if Scanner.isLineTerminator(c) { line += 1; lineHasCode = false }
					i += 1
				}
			}
			return findings
		}

		private mutating func record(_ chars: [Character], from: Int, delimiter: Int, label: String, line: Int) {
			let start = from + delimiter
			let end = min(chars.count, start + 96)
			let body = String(chars[start..<end])
			var firstLine = ""
			for character in body {
				if Scanner.isLineTerminator(character) { break }
				firstLine.append(character)
			}
			var trimmed = Substring(firstLine)
			while let f = trimmed.first, f.isWhitespace { trimmed = trimmed.dropFirst() }
			while let l = trimmed.last, l.isWhitespace { trimmed = trimmed.dropLast() }
			findings.append(Finding(line: line, text: label + " " + trimmed))
		}
	}
}
#endif