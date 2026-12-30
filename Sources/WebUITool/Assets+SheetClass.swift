import Foundation
import WebUIBuild
import WebUIWire

extension WebUIAssetTool {
	// MARK: - SheetClass generation
	//
	// every class selector the working sheet declares becomes one typed token.
	// the scan reads selector preludes only — the text between the previous
	// `{`, `}` or `;` and the next `{`. comments are stripped before preludes
	// are delimited at all (a designer note may hold a brace, which would shift
	// every boundary after it), quoted strings never reach the selector scan
	// (an `xmlns` url carries `www.w3.org`), and a prelude that begins with `@`
	// is an at-rule rather than a selector (`@layer webui.utilities` names a
	// layer, not a class).

	/// every distinct class selector the working sheet declares, in
	/// first-appearance order. 1,795 tokens at `e036c89`.
	static func sheetClassTokens(in css: String) -> [String] {
		let source = Array(css.utf8)
		var tokens: [String] = []
		var seen = Set<String>()
		var prelude: [UInt8] = []
		prelude.reserveCapacity(256)
		let slash = UInt8(ascii: "/")
		let star = UInt8(ascii: "*")
		let openBrace = UInt8(ascii: "{")
		let closeBrace = UInt8(ascii: "}")
		let semicolon = UInt8(ascii: ";")
		let doubleQuote = UInt8(ascii: "\"")
		let singleQuote = UInt8(ascii: "'")
		let backslash = UInt8(ascii: "\\")
		let space = UInt8(ascii: " ")
		var quote: UInt8?
		var i = 0
		while i < source.count {
			let byte = source[i]
			// inside a quoted string: consume to the closing quote, honoring a
			// backslash escape. nothing inside reaches the prelude.
			if let open = quote {
				if byte == backslash {
					i = min(i + 2, source.count)
					continue
				}
				if byte == open { quote = nil }
				i += 1
				continue
			}
			if byte == slash, i + 1 < source.count, source[i + 1] == star {
				i += 2
				while i + 1 < source.count, !(source[i] == star && source[i + 1] == slash) {
					i += 1
				}
				i = min(i + 2, source.count)
				prelude.append(space)
				continue
			}
			if byte == doubleQuote || byte == singleQuote {
				quote = byte
				prelude.append(space)
				i += 1
				continue
			}
			if byte == openBrace {
				appendSheetClassTokens(in: prelude, to: &tokens, seen: &seen)
				prelude.removeAll(keepingCapacity: true)
				i += 1
				continue
			}
			if byte == closeBrace || byte == semicolon {
				prelude.removeAll(keepingCapacity: true)
				i += 1
				continue
			}
			prelude.append(byte)
			i += 1
		}
		return tokens
	}

	/// the class tokens of one selector prelude — `\.(-?[A-Za-z_][A-Za-z0-9_-]*)`
	/// over a prelude that does not begin with `@`.
	private static func appendSheetClassTokens(
		in prelude: [UInt8],
		to tokens: inout [String],
		seen: inout Set<String>
	) {
		let dot = UInt8(ascii: ".")
		let hyphen = UInt8(ascii: "-")
		let at = UInt8(ascii: "@")
		guard let start = prelude.firstIndex(where: { !isCSSWhitespace($0) }),
			  prelude[start] != at
		else { return }
		var i = start
		while i < prelude.count {
			guard prelude[i] == dot else {
				i += 1
				continue
			}
			var end = i + 1
			if end < prelude.count, prelude[end] == hyphen { end += 1 }
			guard end < prelude.count, isCSSIdentifierStart(prelude[end]) else {
				i += 1
				continue
			}
			end += 1
			while end < prelude.count, isCSSIdentifierBody(prelude[end]) { end += 1 }
			let token = String(decoding: prelude[(i + 1)..<end], as: UTF8.self)
			if seen.insert(token).inserted { tokens.append(token) }
			i = end
		}
	}

	/// css whitespace: space, tab, newline, carriage return, form feed.
	private static func isCSSWhitespace(_ byte: UInt8) -> Bool {
		byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12
	}

	/// the first byte of a css identifier after the class dot: an ascii letter
	/// or `_` (a leading `-` is consumed before this check).
	private static func isCSSIdentifierStart(_ byte: UInt8) -> Bool {
		(byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95
	}

	/// the body of a css identifier: letters, digits, `-`, `_`.
	private static func isCSSIdentifierBody(_ byte: UInt8) -> Bool {
		isCSSIdentifierStart(byte) || (byte >= 48 && byte <= 57) || byte == 45
	}

	/// maps a css class name to a deterministic, legal swift identifier:
	/// `card__header` → `cardHeader`, `button--sm` → `buttonSm`. a leading `-`
	/// (a negative utility) keeps a `neg` prefix, a leading digit gets `x`, and
	/// a swift keyword gets a `Value` suffix — a suffix rather than a backtick
	/// keeps every generated name spellable at a use site and in a selector.
	static func sheetClassIdentifier(for token: String) -> String {
		var body = Substring(token)
		var negated = false
		if body.hasPrefix("-") {
			negated = true
			body = body.dropFirst()
		}
		let parts = body.split(whereSeparator: { $0 == "-" || $0 == "_" })
		guard let first = parts.first else { return "sheet" }
		var identifier = String(first)
		for part in parts.dropFirst() {
			identifier += part.prefix(1).uppercased() + part.dropFirst()
		}
		if negated {
			identifier = "neg" + identifier.prefix(1).uppercased() + identifier.dropFirst()
		}
		if let head = identifier.first, head.isNumber {
			identifier = "x" + identifier
		}
		if swiftKeywords.contains(identifier) {
			identifier += "Value"
		}
		return identifier
	}

	/// (css token, swift identifier) pairs in first-appearance order. a residual
	/// collision — BEM's `button--icon` and `button__icon` both flatten to
	/// `buttonIcon` — resolves with a stable numeric suffix in first-appearance
	/// order, so the emitted names are unique and byte-stable.
	static func sheetClassMembers(in css: String) -> [(css: String, identifier: String)] {
		var used = Set<String>()
		var members: [(css: String, identifier: String)] = []
		for token in sheetClassTokens(in: css) {
			var identifier = sheetClassIdentifier(for: token)
			if !used.insert(identifier).inserted {
				var ordinal = 2
				while !used.insert(identifier + String(ordinal)).inserted {
					ordinal += 1
				}
				identifier += String(ordinal)
			}
			members.append((token, identifier))
		}
		return members
	}

	/// emit `SheetClass+Generated.swift`: the typed class catalog the design
	/// system compiles against. one `@inlinable static var` per class selector,
	/// in first-appearance order, plus the count and the raw token list. every
	/// member carries its token as a `StaticString` literal, so a byte writer
	/// reads the class name without materializing a `String`.
	static func sheetClassSource(from css: String) -> String {
		let members = sheetClassMembers(in: css)
		var lines: [String] = []
		func emit(_ line: String = "") { lines.append(line) }

		emit("// generated by WebUIAssetPlugin from designer/assets/design-system.css — do not edit.")
		emit("//")
		emit("// the sheet is a selector list, so every class it declares is a token: one")
		emit("// `@inlinable static var` per class, in first-appearance order, so this file is")
		emit("// byte-stable across builds.")
		emit("")
		emit("// `SheetClassToken` travels through `WebUI`, which re-exports the wire leaf.")
		emit("import WebUI")
		emit("")
		emit("/// a typed reference to one class name declared by the shipped stylesheet.")
		emit("///")
		emit("/// the value is the class name exactly as the sheet spells it, without the")
		emit("/// leading dot: `SheetClass.buttonPrimary.css == \"button--primary\"`.")
		emit("public struct SheetClass: SheetClassToken, Sendable, Hashable {")
		emit("\t/// the class name as a constant: a generated member carries it, so a byte")
		emit("\t/// writer can copy it into a buffer without materializing a `String`. a name")
		emit("\t/// spelled at runtime (``init(_:)``) answers the empty literal — read ``css``")
		emit("\t/// for its text.")
		emit("\tpublic let staticCSS: StaticString")
		emit("")
		emit("\t/// the runtime-spelled class name; `nil` on every generated member.")
		emit("\t@usableFromInline let dynamicCSS: String?")
		emit("")
		emit("\t/// the css class name, without the leading dot.")
		emit("\tpublic var css: String { dynamicCSS ?? String(describing: staticCSS) }")
		emit("")
		emit("\t/// the class token exactly as ``SheetClassToken`` spells it.")
		emit("\tpublic var cssClass: String { css }")
		emit("")
		emit("\t/// wraps a css class name spelled at runtime.")
		emit("\tpublic init(_ css: String) {")
		emit("\t\tself.staticCSS = \"\"")
		emit("\t\tself.dynamicCSS = css")
		emit("\t}")
		emit("")
		emit("\t/// wraps a class name the catalog spells, keeping it as a constant.")
		emit("\t@usableFromInline")
		emit("\tinit(staticCSS: StaticString) {")
		emit("\t\tself.staticCSS = staticCSS")
		emit("\t\tself.dynamicCSS = nil")
		emit("\t}")
		emit("")
		emit("\t/// the two tokens are equal when their bytes are, whichever door spelled")
		emit("\t/// them — the value semantics a stored `String` had before the constant")
		emit("\t/// backing existed.")
		emit("\tpublic static func == (lhs: SheetClass, rhs: SheetClass) -> Bool {")
		emit("\t\tswitch (lhs.dynamicCSS, rhs.dynamicCSS) {")
		emit("\t\tcase (nil, nil):")
		emit("\t\t\treturn staticEquals(lhs.staticCSS, rhs.staticCSS)")
		emit("\t\tcase (let left?, let right?):")
		emit("\t\t\treturn left == right")
		emit("\t\tdefault:")
		emit("\t\t\treturn lhs.css == rhs.css")
		emit("\t\t}")
		emit("\t}")
		emit("")
		emit("\tpublic func hash(into hasher: inout Hasher) {")
		emit("\t\thasher.combine(css)")
		emit("\t}")
		emit("")
		emit("\t/// byte equality over two constant tokens, allocation-free.")
		emit("\tprivate static func staticEquals(_ lhs: StaticString, _ rhs: StaticString) -> Bool {")
		emit("\t\tlhs.withUTF8Buffer { left in")
		emit("\t\t\trhs.withUTF8Buffer { right in")
		emit("\t\t\t\tguard left.count == right.count else { return false }")
		emit("\t\t\t\tfor index in left.indices where left[index] != right[index] { return false }")
		emit("\t\t\t\treturn true")
		emit("\t\t\t}")
		emit("\t\t}")
		emit("\t}")
		for member in members {
			emit("")
			emit("\t/// the `.\(member.css)` class.")
			emit("\t@inlinable public static var \(member.identifier): SheetClass { SheetClass(staticCSS: \"\(swiftStringLiteral(member.css))\") }")
		}
		emit("")
		emit("\t/// the number of distinct class selectors the shipped sheet declares.")
		emit("\tpackage static let allCount = \(members.count)")
		emit("")
		emit("\t/// every class name the shipped sheet declares, in first-appearance order.")
		emit("\tpackage static func allTokens() -> [String] {")
		emit("\t\t[")
		for member in members {
			emit("\t\t\t\"\(swiftStringLiteral(member.css))\",")
		}
		emit("\t\t]")
		emit("\t}")
		emit("}")
		return lines.joined(separator: "\n") + "\n"
	}

	/// a class name inside a swift string literal. class names are
	/// `[A-Za-z0-9_-]` by construction, but a literal that cannot be escaped is
	/// a compile error the generator must never be able to cause.
	private static func swiftStringLiteral(_ text: String) -> String {
		text.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "\"", with: "\\\"")
	}
}
