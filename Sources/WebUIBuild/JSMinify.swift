import WebUIWire

// MARK: - js minifier
//
// a token-preserving whitespace/comment remover for javascript destined for the wire.
// it is not an optimizer: token text is copied byte-for-byte, nothing is renamed or
// folded, no expression is rewritten, and semicolons are neither inserted nor removed.
// the only bytes dropped are whitespace and comments between tokens; the only bytes
// added are the single space or newline a tokenizer or ASI needs to keep the stream
// identical.
//
// that makes the contract testable: `tokens(source) == tokens(minify(source))` — a
// hazard that changes tokenization fails a token-equivalence check rather than a
// browser probe. `ProseGuard` remains the first law's gate: the minifier strips source
// comments as defense in depth (and ``proseFindings(in:)`` reports them before they are
// stripped), never as a way to ship prose.
//
// pure swift over `[Unicode.Scalar]`: no Foundation, no regex engine, no npm. the
// scanner is a single left-to-right pass (longest-match punctuators, a lookahead for
// regex-vs-division, a brace stack for template holes), so time is O(n) in the input.
//
// classic script payloads also admit the Annex B html-like line comments: `<!--`
// anywhere a token can start and `-->` at the start of a line (after a line
// terminator). the lexer treats both as line comments, so they are stripped like
// `//` rather than re-emitted as code tokens; ProseGuard reports them on the
// source and on the output. a leading hashbang line (`#!…`) is skipped the same
// way: node accepts it, it is not a token, and no shipped payload carries one.

public enum JSMinify {

	// MARK: failure

	/// a minification refusal, positioned in the *source* by 1-based line and column.
	public enum Failure: Error, CustomStringConvertible, Equatable, Sendable {
		/// a quoted string ran to end of line or end of file without its closing quote.
		/// `kind` names the literal family (`"string"` for both single and double quotes).
		case unterminatedLiteral(kind: String, line: Int, column: Int)
		/// a backtick template literal — or a `${ … }` hole inside one — never closed.
		case unterminatedTemplate(line: Int, column: Int)
		/// a `/` in expression position opened a regex literal that never formed a
		/// well-founded `/body/flags`.
		case unterminatedRegex(line: Int, column: Int)
		/// a `/*` block comment never reached its `*/`.
		case unterminatedComment(line: Int, column: Int)
		/// raw bytes handed to ``minify(utf8:)`` were not well-formed utf-8.
		case invalidUTF8

		public var description: String {
			switch self {
			case .unterminatedLiteral(let kind, let line, let column):
				return "unterminated \(kind) literal at \(line):\(column)"
			case .unterminatedTemplate(let line, let column):
				return "unterminated template literal at \(line):\(column)"
			case .unterminatedRegex(let line, let column):
				return "unterminated regex literal at \(line):\(column)"
			case .unterminatedComment(let line, let column):
				return "unterminated comment at \(line):\(column)"
			case .invalidUTF8:
				return "invalid utf-8"
			}
		}
	}

	// MARK: public surface

	/// the output rules' version. the kernel-freeze manifest records it as
	/// `minifierVersion`; bump it whenever the emitted bytes for a fixed input can change.
	public static let version = "jsmin/1"

	/// minify `source`: strip inter-token whitespace and comments, keep every token's
	/// text byte-for-byte, and keep (or insert) only the single space/newline that keeps
	/// tokenization and ASI identical. deterministic, O(n), never mutates its input.
	///
	/// throws ``Failure`` on malformed input (unterminated string, template, regex or
	/// block comment); never traps.
	public static func minify(_ source: String) throws -> String {
		var lexer = Lexer(source)
		return try emit(lexer.lex())
	}

	/// minify raw utf-8 bytes. throws ``Failure/invalidUTF8`` when the bytes are not
	/// well-formed utf-8; a `String` cannot carry invalid sequences, so ``minify(_:)``
	/// never throws that case.
	public static func minify(utf8 bytes: [UInt8]) throws -> String {
		try minify(decodeUTF8(bytes))
	}

	/// the comment-free, whitespace-free token stream of `source` — the token door.
	///
	/// a token carries only `kind` + text (comments and whitespace are never tokens),
	/// so `tokens(source) == tokens(minify(source))` is the token-preservation contract.
	public static func tokens(_ source: String) throws -> [JSToken] {
		var lexer = Lexer(source)
		return try lexer.lex().map { JSToken(kind: $0.kind, text: $0.text) }
	}

	/// the prose guard's findings over a javascript *source*, as `line N: …` strings.
	///
	/// call this on the input before ``minify(_:)``: the minifier strips comments, so a
	/// source comment would otherwise vanish silently instead of failing the build.
	public static func proseFindings(in source: String) -> [String] {
		ProseGuard.findings(in: source, language: .javaScript).map { $0.description }
	}

	// MARK: token model

	/// one javascript token: its family and its source text, copied verbatim.
	public struct JSToken: Equatable, Sendable, CustomStringConvertible {
		/// the lexer family a token belongs to.
		public enum Kind: String, Sendable, Equatable {
			case identifier
			case keyword
			case number
			case string
			case template
			case regexp
			case punctuator
		}

		public let kind: Kind
		public let text: String

		public init(kind: Kind, text: String) {
			self.kind = kind
			self.text = text
		}

		public var description: String { "\(kind.rawValue) \(text)" }
	}

	// MARK: internal token

	/// a token plus what the emitter needs: whether a line terminator stood before it
	/// in the source, and what a following `/` means after it.
	struct Token {
		let kind: JSToken.Kind
		let text: String
		let precededByLineTerminator: Bool
		let regexContext: RegexContext
	}

	/// what a `/` right after a token means: a regex can open (`.strong`), a regex can
	/// open only if the lookahead proves one (`.weak`), or the slash is division (`.never`).
	enum RegexContext {
		case strong
		case weak
		case never
	}

	// MARK: emitter (whitespace + ASI)

	/// join tokens with the minimum separator that preserves tokenization and ASI.
	static func emit(_ tokens: [Token]) -> String {
		guard let first = tokens.first else { return "" }
		var out = String()
		out.reserveCapacity(tokens.reduce(0) { $0 + $1.text.utf8.count })
		out += first.text
		var prev = first
		for token in tokens.dropFirst() {
			if token.precededByLineTerminator, preservesNewline(prev: prev, next: token) {
				out += "\n"
			} else if needsSpace(prev: prev, next: token) {
				out += " "
			}
			out += token.text
			prev = token
		}
		return out
	}

	/// whether a source line terminator between `prev` and `next` must survive as `\n`:
	/// after a restricted-production keyword, before `++`/`--`, or wherever ASI could
	/// otherwise fire (`endsExpression(prev)` and `startsExpression(next)`).
	static func preservesNewline(prev: Token, next: Token) -> Bool {
		switch prev.text {
		case "return", "throw", "break", "continue", "yield", "debugger":
			return true
		case "async":
			if next.text == "function" { return true }
		default:
			break
		}
		if next.text == "++" || next.text == "--" { return true }
		return endsExpression(prev) && startsExpression(next)
	}

	/// whether concatenating `prev` and `next` would change tokenization.
	static func needsSpace(prev: Token, next: Token) -> Bool {
		guard let p = prev.text.unicodeScalars.last, let n = next.text.unicodeScalars.first else {
			return false
		}
		let pIdent = isIdentifierPart(p)
		let nIdent = isIdentifierPart(n)
		// identifier / keyword / number adjacency (`return x`, `typeof x`, `a in b`).
		if pIdent && nIdent { return true }
		// a regex with or without flags must not swallow the next identifier (`/re/ in x`).
		if (prev.kind == .number || prev.kind == .regexp) && nIdent { return true }
		// a numeric literal followed by `.` would become a decimal point (`1 .toString()`).
		if prev.kind == .number && n == "." { return true }
		// `?` then `.`/`?` would fuse into `?.`/`??` (`a?.5:b`, `a? ?b : c`).
		if p == "?" && (n == "." || n == "?") { return true }
		// doubled operator chars would fuse into a different punctuator (`+ +`, `- -`, `**`).
		if p == n, "+-<>=!&|*?/%^".unicodeScalars.contains(p) { return true }
		// `<` then `!` could open an html comment (`a < !--b`).
		if p == "<" && n == "!" { return true }
		// `--` then `>` could close one (`a-- > b`).
		if p == "-" && prev.text.hasSuffix("--") && n == ">" { return true }
		// `/` then `/` or `*` would open a comment.
		if p == "/" && (n == "/" || n == "*") { return true }
		// `!` then `=` would fuse into `!=`.
		if p == "!" && n == "=" { return true }
		return false
	}

	/// whether a token can end an expression (so a newline after it may trigger ASI).
	static func endsExpression(_ token: Token) -> Bool {
		switch token.kind {
		case .identifier, .number, .string, .template, .regexp:
			return true
		case .keyword:
			switch token.text {
			case "this", "true", "false", "null", "super":
				return true
			default:
				return false
			}
		case .punctuator:
			switch token.text {
			case ")", "]", "}", "++", "--":
				return true
			default:
				return false
			}
		}
	}

	/// whether a token can start an expression or statement. only tokens that would
	/// *continue* the previous expression are excluded (`in`, `instanceof`, `.`, `?`,
	/// `,`, `;`, `:`, `)`, `]`, `}`) — everything else preserves a source newline, which
	/// is conservative: a preserved newline is always semantically identical to the source.
	static func startsExpression(_ token: Token) -> Bool {
		switch token.kind {
		case .identifier, .number, .string, .template, .regexp:
			return true
		case .keyword:
			switch token.text {
			case "in", "instanceof":
				return false
			default:
				return true
			}
		case .punctuator:
			switch token.text {
			case ")", "]", "}", ",", ";", ":", ".", "?":
				return false
			default:
				return true
			}
		}
	}

	// MARK: scanner primitives

	/// ascii letter / `$` / `_`, or any non-space scalar >= 0x80 (the journal's unicode
	/// identifier rule). line terminators and whitespace are excluded before this runs.
	static func isIdentifierStart(_ c: Unicode.Scalar) -> Bool {
		if c == "$" || c == "_" { return true }
		if c.value >= 0x80 { return !c.properties.isWhitespace }
		return (c.value >= 0x41 && c.value <= 0x5A) || (c.value >= 0x61 && c.value <= 0x7A)
	}

	static func isIdentifierPart(_ c: Unicode.Scalar) -> Bool {
		if isIdentifierStart(c) { return true }
		return c.value >= 0x30 && c.value <= 0x39
	}

	static func isDigit(_ c: Unicode.Scalar) -> Bool {
		c.value >= 0x30 && c.value <= 0x39
	}

	static func isLineTerminator(_ c: Unicode.Scalar) -> Bool {
		c == "\n" || c == "\r" || c == "\u{2028}" || c == "\u{2029}"
	}

	static func isWhitespace(_ c: Unicode.Scalar) -> Bool {
		if isLineTerminator(c) { return false }
		if c == " " || c == "\t" || c == "\u{000B}" || c == "\u{000C}" { return true }
		return c.properties.isWhitespace
	}

	/// reserved words (including `let`, reserved in strict mode). contextual words
	/// (`async`, `of`, `get`, `set`, `from`, `as`, `static`) stay identifiers.
	static let keywords: Set<String> = [
		"await", "break", "case", "catch", "class", "const", "continue", "debugger",
		"default", "delete", "do", "else", "enum", "export", "extends", "false",
		"finally", "for", "function", "if", "import", "in", "instanceof", "let",
		"new", "null", "return", "super", "switch", "this", "throw", "true",
		"try", "typeof", "var", "void", "while", "with", "yield",
	]

	/// what a `/` after `word` means.
	static func keywordRegexContext(_ word: String) -> RegexContext {
		switch word {
		case "this", "true", "false", "null", "super":
			return .never
		default:
			return .strong
		}
	}

	/// what a `/` after the punctuator `text` means. `)` is refined by the paren stack;
	/// `]`, `++`, `--` end an expression and `}` is decided by lookahead (`weak`).
	static func punctuatorRegexContext(_ text: String) -> RegexContext {
		switch text {
		case "]", "++", "--":
			return .never
		case ")", "}":
			return .weak
		default:
			return .strong
		}
	}

	// MARK: lexer

	private struct Lexer {
		let scalars: [Unicode.Scalar]
		var i = 0
		var line = 1
		var column = 1

		init(_ source: String) {
			scalars = Array(source.unicodeScalars)
		}

		var count: Int { scalars.count }
		var isAtEnd: Bool { i >= count }

		func peek(_ offset: Int = 0) -> Unicode.Scalar? {
			let j = i + offset
			return j >= 0 && j < count ? scalars[j] : nil
		}

		mutating func advance() {
			guard i < count else { return }
			let c = scalars[i]
			i += 1
			switch c {
			case "\n", "\u{2028}", "\u{2029}":
				line += 1
				column = 1
			case "\r":
				// a `\r\n` pair counts as one terminator, incremented on the `\n`.
				if i < count, scalars[i] == "\n" {
					column += 1
				} else {
					line += 1
					column = 1
				}
			default:
				column += 1
			}
		}

		mutating func advance(until end: Int) {
			while i < end { advance() }
		}

		func text(from a: Int, to b: Int) -> String {
			var view = String.UnicodeScalarView()
			view.append(contentsOf: scalars[a..<b])
			return String(view)
		}

		/// whether a `{` opens a statement block (true) or an object literal (false).
		/// the decision looks only at the previous token and the enclosing brace, both of
		/// which survive whitespace removal — so the classification is stable across a
		/// minify round-trip (a `}` followed by `/` means the same thing either way).
		static func braceIsBlock(prev: Token?, lineTerminated: Bool, enclosingBlock: Bool) -> Bool {
			guard let prev else { return true }
			if prev.kind == .punctuator {
				switch prev.text {
				case ")", "=>", ";", "{", "}":
					return true
				case ":":
					return enclosingBlock
				default:
					return false
				}
			}
			if prev.kind == .keyword {
				switch prev.text {
				case "do", "else", "try", "finally":
					return true
				default:
					return false
				}
			}
			return lineTerminated && JSMinify.endsExpression(prev)
		}

		// MARK: main loop

		mutating func lex() throws -> [Token] {
			var tokens: [Token] = []
			var pendingLineTerminator = false
			// true until a token is produced on the current line; `-->` is an
			// Annex B line comment at line start (the first line included).
			var atLineStart = true
			// true per open `(`: a control paren (`if (…)`, `while (…)`, …) may be followed
			// by a regex statement; an expression paren is always division.
			var parenStack: [Bool] = []
			// true per open `{`: a block brace may be followed by a regex statement; an
			// object-literal brace always ends an expression (division).
			var braceStack: [Bool] = []
			var prev: Token?

			// a classic script may open with a hashbang line (`#!/usr/bin/env node`).
			// node accepts it and it is not a token, so the lexer skips the whole
			// line: `tokens` and `minify` both see the script after it.
			if i == 0, peek(0) == "#", peek(1) == "!" {
				while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
			}

			while true {
				// whitespace and comments between tokens
				while !isAtEnd {
					let c = scalars[i]
					if JSMinify.isLineTerminator(c) {
						pendingLineTerminator = true
						atLineStart = true
						advance()
						continue
					}
					if JSMinify.isWhitespace(c) {
						advance()
						continue
					}
					// Annex B html-like comments: `<!--` opens a line comment
					// anywhere, `-->` at line start (the first line included).
					if c == "<", peek(1) == "!", peek(2) == "-", peek(3) == "-" {
						advance()
						advance()
						advance()
						advance()
						while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
						continue
					}
					if atLineStart, c == "-", peek(1) == "-", peek(2) == ">" {
						advance()
						advance()
						advance()
						while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
						continue
					}
					if c == "/", let n = peek(1) {
						if n == "/" {
							advance()
							advance()
							while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
							continue
						}
						if n == "*" {
							let startLine = line
							let startColumn = column
							advance()
							advance()
							var closed = false
							while !isAtEnd {
								if scalars[i] == "*", peek(1) == "/" {
									advance()
									advance()
									closed = true
									break
								}
								if JSMinify.isLineTerminator(scalars[i]) {
									pendingLineTerminator = true
									atLineStart = true
								}
								advance()
							}
							if !closed {
								throw Failure.unterminatedComment(line: startLine, column: startColumn)
							}
							continue
						}
					}
					break
				}
				if isAtEnd { break }

				let startLine = line
				let startColumn = column
				let c = scalars[i]
				var kind: JSToken.Kind
				var text: String
				var context: RegexContext

				if c == "\"" || c == "'" {
					text = try scanQuotedString(quote: c)
					kind = .string
					context = .never
				} else if c == "`" {
					text = try scanTemplate()
					kind = .template
					context = .never
				} else if JSMinify.isIdentifierStart(c) {
					let start = i
					while !isAtEnd, JSMinify.isIdentifierPart(scalars[i]) { advance() }
					text = self.text(from: start, to: i)
					if JSMinify.keywords.contains(text) {
						kind = .keyword
						context = JSMinify.keywordRegexContext(text)
					} else {
						kind = .identifier
						context = .never
					}
				} else if JSMinify.isDigit(c)
							|| (c == "." && (peek(1).map(JSMinify.isDigit) ?? false)) {
					text = scanNumber()
					kind = .number
					context = .never
				} else if c == "/" {
					let slashContext = prev?.regexContext ?? .strong
					if slashContext != .never, let end = regexLookahead(from: i) {
						let start = i
						advance(until: end)
						text = self.text(from: start, to: i)
						kind = .regexp
						context = .never
					} else if slashContext == .strong {
						throw Failure.unterminatedRegex(line: startLine, column: startColumn)
					} else {
						text = scanPunctuator()
						kind = .punctuator
						context = JSMinify.punctuatorRegexContext(text)
					}
				} else {
					text = scanPunctuator()
					kind = .punctuator
					context = JSMinify.punctuatorRegexContext(text)
				}

				if kind == .punctuator {
					if text == "(" {
						let control = prev.map {
							["if", "while", "for", "with", "switch", "catch"].contains($0.text)
						} ?? false
						parenStack.append(control)
						context = .strong
					} else if text == ")" {
						let control = parenStack.popLast() ?? false
						context = control ? .strong : .never
					} else if text == "{" {
						braceStack.append(Lexer.braceIsBlock(prev: prev, lineTerminated: pendingLineTerminator,
														   enclosingBlock: braceStack.last ?? true))
						context = .strong
					} else if text == "}" {
						let block = braceStack.popLast() ?? true
						context = block ? .weak : .never
					}
				}

				// member access ends an expression: the word after `.` / `?.` is a
				// property name, never a keyword preceder, so `obj.return / 2` is
				// division and cannot open a regex. `ProseGuard` agrees.
				if let p = prev, p.kind == .punctuator, p.text == "." || p.text == "?." {
					context = .never
				}

				let token = Token(
					kind: kind,
					text: text,
					precededByLineTerminator: pendingLineTerminator,
					regexContext: context
				)
				pendingLineTerminator = false
				atLineStart = false
				tokens.append(token)
				prev = token
			}
			return tokens
		}

		// MARK: strings

		mutating func scanQuotedString(quote: Unicode.Scalar) throws -> String {
			let start = i
			let startLine = line
			let startColumn = column
			advance()
			while true {
				guard !isAtEnd else {
					throw Failure.unterminatedLiteral(kind: "string", line: startLine, column: startColumn)
				}
				let c = scalars[i]
				if c == "\\" {
					advance()
					guard !isAtEnd else {
						throw Failure.unterminatedLiteral(kind: "string", line: startLine, column: startColumn)
					}
					// a line continuation may be `\` + `\r\n`; advance updates line/column.
					if scalars[i] == "\r", peek(1) == "\n" { advance() }
					advance()
					continue
				}
				if c == quote {
					advance()
					return text(from: start, to: i)
				}
				if c == "\n" || c == "\r" {
					throw Failure.unterminatedLiteral(kind: "string", line: startLine, column: startColumn)
				}
				advance()
			}
		}

		// MARK: numbers

		mutating func scanNumber() -> String {
			let start = i
			if scalars[i] == "0", let n = peek(1) {
				if n == "x" || n == "X" || n == "b" || n == "B" || n == "o" || n == "O" {
					advance()
					advance()
					while !isAtEnd, JSMinify.isIdentifierPart(scalars[i]) || scalars[i] == "_" {
						advance()
					}
					return text(from: start, to: i)
				}
			}
			while !isAtEnd, JSMinify.isDigit(scalars[i]) || scalars[i] == "_" { advance() }
			if !isAtEnd, scalars[i] == "." {
				advance()
				while !isAtEnd, JSMinify.isDigit(scalars[i]) || scalars[i] == "_" { advance() }
			}
			if !isAtEnd, scalars[i] == "e" || scalars[i] == "E" {
				var lookahead = 1
				if let sign = peek(1), sign == "+" || sign == "-" { lookahead = 2 }
				if let digit = peek(lookahead), JSMinify.isDigit(digit) {
					advance()
					if lookahead == 2 { advance() }
					while !isAtEnd, JSMinify.isDigit(scalars[i]) || scalars[i] == "_" { advance() }
				}
			}
			if !isAtEnd, scalars[i] == "n" { advance() }
			return text(from: start, to: i)
		}

		// MARK: punctuators

		/// the letters a regex literal may carry as flags.
		static let flagLetters: Set<Unicode.Scalar> = ["d", "g", "i", "m", "s", "u", "v", "y"]

		static let punctuators4: [[Unicode.Scalar]] = [Array(">>>=".unicodeScalars)]
		static let punctuators3: [[Unicode.Scalar]] = [
			Array("===".unicodeScalars), Array("!==".unicodeScalars), Array(">>>".unicodeScalars),
			Array("<<=".unicodeScalars), Array(">>=".unicodeScalars), Array("**=".unicodeScalars),
			Array("&&=".unicodeScalars), Array("||=".unicodeScalars), Array("??=".unicodeScalars),
			Array("...".unicodeScalars),
		]
		static let punctuators2: [[Unicode.Scalar]] = [
			Array("=>".unicodeScalars), Array("==".unicodeScalars), Array("!=".unicodeScalars),
			Array("<=".unicodeScalars), Array(">=".unicodeScalars), Array("&&".unicodeScalars),
			Array("||".unicodeScalars), Array("??".unicodeScalars), Array("?.".unicodeScalars),
			Array("++".unicodeScalars), Array("--".unicodeScalars), Array("+=".unicodeScalars),
			Array("-=".unicodeScalars), Array("*=".unicodeScalars), Array("/=".unicodeScalars),
			Array("%=".unicodeScalars), Array("&=".unicodeScalars), Array("|=".unicodeScalars),
			Array("^=".unicodeScalars), Array("**".unicodeScalars), Array("<<".unicodeScalars),
			Array(">>".unicodeScalars),
		]

		mutating func scanPunctuator() -> String {
			// `?.` is not `?.` before a decimal digit: `a?.5:b` is `a ? .5 : b`.
			if scalars[i] == "?", peek(1) == ".", let d = peek(2), JSMinify.isDigit(d) {
				advance()
				return "?"
			}
			for group in [Lexer.punctuators4, Lexer.punctuators3, Lexer.punctuators2] {
				for candidate in group where matches(candidate) {
					let start = i
					for _ in 0..<candidate.count { advance() }
					return text(from: start, to: i)
				}
			}
			let start = i
			advance()
			return text(from: start, to: i)
		}

		func matches(_ candidate: [Unicode.Scalar]) -> Bool {
			guard i + candidate.count <= count else { return false }
			for k in 0..<candidate.count where scalars[i + k] != candidate[k] { return false }
			return true
		}

		// MARK: regex

		/// if a well-formed `/body/flags` literal starts at `start` and the token after it
		/// can follow an expression, the index just past it; otherwise `nil`.
		func regexLookahead(from start: Int) -> Int? {
			var j = start + 1
			var inClass = false
			while j < count {
				let c = scalars[j]
				if JSMinify.isLineTerminator(c) { return nil }
				if c == "\\" {
					if j + 1 >= count { return nil }
					if JSMinify.isLineTerminator(scalars[j + 1]) { return nil }
					j += 2
					continue
				}
				if c == "[" {
					inClass = true
					j += 1
					continue
				}
				if c == "]" {
					inClass = false
					j += 1
					continue
				}
				if c == "/", !inClass {
					j += 1
					// flags: only the real flag letters, so `a / size / y` cannot
					// masquerade as `/size/y` once the spaces are gone.
					while j < count, Lexer.flagLetters.contains(scalars[j]) { j += 1 }
					// the follower: a newline (ASI) or end of input is fine; so is any
					// character that ends an expression (`,`, `)`, `.`, operators …),
					// including the infix keywords `in` / `instanceof`. an identifier,
					// digit, quote or backtick would merge with the literal.
					var k = j
					while k < count, JSMinify.isWhitespace(scalars[k]) { k += 1 }
					if k >= count { return j }
					let follower = scalars[k]
					if JSMinify.isLineTerminator(follower) { return j }
					if JSMinify.isIdentifierStart(follower) {
						var w = k
						while w < count, JSMinify.isIdentifierPart(scalars[w]) { w += 1 }
						let word = String(String.UnicodeScalarView(scalars[k..<w]))
						return word == "in" || word == "instanceof" ? j : nil
					}
					if JSMinify.isDigit(follower) { return nil }
					if follower == "\"" || follower == "'" || follower == "`" { return nil }
					return j
				}
				j += 1
			}
			return nil
		}

		// MARK: templates

		mutating func scanTemplate() throws -> String {
			let start = i
			let startLine = line
			let startColumn = column
			advance()
			while true {
				guard !isAtEnd else {
					throw Failure.unterminatedTemplate(line: startLine, column: startColumn)
				}
				let c = scalars[i]
				if c == "\\" {
					advance()
					guard !isAtEnd else {
						throw Failure.unterminatedTemplate(line: startLine, column: startColumn)
					}
					if scalars[i] == "\r", peek(1) == "\n" { advance() }
					advance()
					continue
				}
				if c == "`" {
					advance()
					return text(from: start, to: i)
				}
				if c == "$", peek(1) == "{" {
					advance()
					advance()
					try skipHole(startLine: startLine, startColumn: startColumn)
					continue
				}
				advance()
			}
		}

		/// advance past a `${ … }` hole, leaving `i` just after the matching `}`. the
		/// hole's bytes are copied verbatim into the template token, so a comment
		/// inside a hole survives minification: that is deliberate (the hole is a
		/// nested expression the emitter does not rewrite) and safe because ProseGuard
		/// runs on both the source and the minified output, so a hole comment fails
		/// the build gate on either side. the scan still tracks nested braces,
		/// strings, templates, comments (including the Annex B html-like forms) and
		/// regexes so nothing inside the hole can end the template early.
		mutating func skipHole(startLine: Int, startColumn: Int) throws {
			var depth = 1
			var context = RegexContext.strong
			var atLineStart = false
			// true right after a `.` / `?.` punctuator: the next word is a
			// property name, so a keyword there never opens a regex.
			var afterMemberDot = false
			while true {
				guard !isAtEnd else {
					throw Failure.unterminatedTemplate(line: startLine, column: startColumn)
				}
				let c = scalars[i]
				if JSMinify.isLineTerminator(c) || JSMinify.isWhitespace(c) {
					if JSMinify.isLineTerminator(c) { atLineStart = true }
					advance()
					continue
				}
				if c == "<", peek(1) == "!", peek(2) == "-", peek(3) == "-" {
					advance()
					advance()
					advance()
					advance()
					while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
					continue
				}
				if atLineStart, c == "-", peek(1) == "-", peek(2) == ">" {
					advance()
					advance()
					advance()
					while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
					continue
				}
				atLineStart = false
				if c == "`" {
					_ = try scanTemplate()
					context = .never
					afterMemberDot = false
					continue
				}
				if c == "\"" || c == "'" {
					_ = try scanQuotedString(quote: c)
					context = .never
					afterMemberDot = false
					continue
				}
				if c == "/" {
					if peek(1) == "/" {
						advance()
						advance()
						while !isAtEnd, !JSMinify.isLineTerminator(scalars[i]) { advance() }
						continue
					}
					if peek(1) == "*" {
						let commentLine = line
						let commentColumn = column
						advance()
						advance()
						var closed = false
						while !isAtEnd {
							if scalars[i] == "*", peek(1) == "/" {
								advance()
								advance()
								closed = true
								break
							}
							if JSMinify.isLineTerminator(scalars[i]) { atLineStart = true }
							advance()
						}
						if !closed {
							throw Failure.unterminatedComment(line: commentLine, column: commentColumn)
						}
						continue
					}
					if context != .never, let end = regexLookahead(from: i) {
						advance(until: end)
						context = .never
						afterMemberDot = false
						continue
					}
					let punctuator = scanPunctuator()
					context = .strong
					afterMemberDot = punctuator == "." || punctuator == "?."
					continue
				}
				if c == "{" {
					depth += 1
					advance()
					context = .strong
					afterMemberDot = false
					continue
				}
				if c == "}" {
					depth -= 1
					advance()
					if depth == 0 { return }
					context = .weak
					afterMemberDot = false
					continue
				}
				if JSMinify.isIdentifierStart(c) {
					let start = i
					while !isAtEnd, JSMinify.isIdentifierPart(scalars[i]) { advance() }
					let word = text(from: start, to: i)
					if JSMinify.keywords.contains(word), !afterMemberDot {
						context = JSMinify.keywordRegexContext(word)
					} else {
						context = .never
					}
					afterMemberDot = false
					continue
				}
				if JSMinify.isDigit(c) || (c == "." && (peek(1).map(JSMinify.isDigit) ?? false)) {
					_ = scanNumber()
					context = .never
					afterMemberDot = false
					continue
				}
				let punctuator = scanPunctuator()
				switch punctuator {
				case "]", "++", "--":
					context = .never
				case ")", "}":
					context = .weak
				default:
					context = .strong
				}
				afterMemberDot = punctuator == "." || punctuator == "?."
			}
		}
	}

	// MARK: utf-8

	/// strict utf-8 → `String`; any ill-formed sequence throws ``Failure/invalidUTF8``.
	static func decodeUTF8(_ bytes: [UInt8]) throws -> String {
		var scalars: [Unicode.Scalar] = []
		scalars.reserveCapacity(bytes.count)
		var i = 0
		func isContinuation(_ k: Int) -> Bool {
			k < bytes.count && bytes[k] & 0xC0 == 0x80
		}
		while i < bytes.count {
			let b0 = bytes[i]
			if b0 < 0x80 {
				scalars.append(Unicode.Scalar(b0))
				i += 1
			} else if b0 >= 0xC2 && b0 <= 0xDF {
				guard i + 1 < bytes.count, isContinuation(i + 1) else { throw Failure.invalidUTF8 }
				let cp = (UInt32(b0 & 0x1F) << 6) | UInt32(bytes[i + 1] & 0x3F)
				guard let scalar = Unicode.Scalar(cp) else { throw Failure.invalidUTF8 }
				scalars.append(scalar)
				i += 2
			} else if b0 >= 0xE0 && b0 <= 0xEF {
				guard i + 2 < bytes.count, isContinuation(i + 1), isContinuation(i + 2) else {
					throw Failure.invalidUTF8
				}
				let b1 = bytes[i + 1]
				if b0 == 0xE0 && b1 < 0xA0 { throw Failure.invalidUTF8 }
				if b0 == 0xED && b1 >= 0xA0 { throw Failure.invalidUTF8 }
				let cp = (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(bytes[i + 2] & 0x3F)
				guard let scalar = Unicode.Scalar(cp) else { throw Failure.invalidUTF8 }
				scalars.append(scalar)
				i += 3
			} else if b0 >= 0xF0 && b0 <= 0xF4 {
				guard i + 3 < bytes.count, isContinuation(i + 1), isContinuation(i + 2),
					  isContinuation(i + 3) else {
					throw Failure.invalidUTF8
				}
				let b1 = bytes[i + 1]
				if b0 == 0xF0 && b1 < 0x90 { throw Failure.invalidUTF8 }
				if b0 == 0xF4 && b1 >= 0x90 { throw Failure.invalidUTF8 }
				let cp = (UInt32(b0 & 0x07) << 18) | (UInt32(b1 & 0x3F) << 12)
					| (UInt32(bytes[i + 2] & 0x3F) << 6) | UInt32(bytes[i + 3] & 0x3F)
				guard let scalar = Unicode.Scalar(cp) else { throw Failure.invalidUTF8 }
				scalars.append(scalar)
				i += 4
			} else {
				throw Failure.invalidUTF8
			}
		}
		var view = String.UnicodeScalarView()
		view.append(contentsOf: scalars)
		return String(view)
	}
}
