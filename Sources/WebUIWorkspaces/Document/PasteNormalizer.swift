import WebUIWire

// MARK: - paste normalization
//
// the bridge from the clipboard to the schema (D15). paste is where a document
// model meets the web's worst input: word and docs both emit deeply nested
// `span`s with inline styles, event handlers, `mso-*` comments, `<o:p>` tags
// and tables wrapped in three layers of `div`. the normalizer's job is to turn
// any of it into the schema's flat shape — blocks with mark runs — without
// trusting a byte of it.
//
// what it guarantees, in order of importance:
//
//   deterministic   the result is a pure function of the input bytes: no
//                   dates, no environment, no dictionary iteration, no
//                   locale-sensitive comparison. `normalize(x) == normalize(x)`
//                   is a test, and ``PasteResult`` is `Equatable`.
//   schema-valid    the output is blocks whose kind is a ``BlockKind`` and runs
//                   whose marks are a ``MarkSet``; nothing else can be
//                   represented, so nothing else can escape.
//   safe            `script`/`style`/`iframe`/`object`/`svg`/... subtrees are
//                   skipped wholesale (their *content* included), no attribute
//                   is copied at all (so no handler, style, class or URL
//                   survives), and control characters are dropped.
//   flat            nesting is erased: at most one block level plus inline
//                   marks. the parser's open-element stack is capped, and an
//                   element deeper than the cap contributes its text but not
//                   its structure.
//   bounded         at most ``maxBlocks`` blocks and ``maxCharacters``
//                   characters; a hostile paste is truncated, not allowed to
//                   allocate without bound.
//
// links are deliberately not carried: `<a href>` contributes its children and
// the href is dropped. a URL is a security decision (scheme allow-listing,
// `javascript:` refusal) that belongs to the surface that renders it, not to a
// text normalizer, and a half-sanitized URL in the model would be worse than
// none.

// MARK: - PasteRun

/// a run of pasted text sharing one mark set.
public struct PasteRun: Sendable, Equatable {

	/// the run's text.
	public let text: String

	/// the marks that apply to it.
	public let marks: MarkSet

	public init(text: String, marks: MarkSet = []) {
		self.text = text
		self.marks = marks
	}
}

// MARK: - PasteBlock

/// one pasted block: a kind, a list nesting depth, and mark runs.
public struct PasteBlock: Sendable, Equatable {

	/// the block's kind.
	public let kind: BlockKind

	/// list nesting, capped at ``BlockMeta/indentLimit``.
	public let indent: UInt8

	/// the block's text, as mark runs.
	public let runs: [PasteRun]

	public init(kind: BlockKind, indent: UInt8 = 0, runs: [PasteRun]) {
		self.kind = kind
		self.indent = min(indent, BlockMeta.indentLimit)
		self.runs = runs
	}

	/// the block's plain text.
	public var text: String {
		var out = ""
		for run in runs { out += run.text }
		return out
	}
}

// MARK: - PasteResult

/// a normalized paste: schema-valid blocks, ready to insert.
public struct PasteResult: Sendable, Equatable {

	/// the blocks, in order.
	public let blocks: [PasteBlock]

	public init(blocks: [PasteBlock]) {
		self.blocks = blocks
	}

	/// whether the paste carries no text.
	public var isEmpty: Bool { blocks.isEmpty }

	/// the paste's plain text, blocks separated by a newline.
	public var text: String {
		var out = ""
		for (index, block) in blocks.enumerated() {
			if index > 0 { out.append("\n") }
			out.append(block.text)
		}
		return out
	}
}

// MARK: - PasteNormalizer

/// turns pasted html or plain text into schema-valid blocks and marks.
public enum PasteNormalizer {

	/// the most blocks one paste may produce.
	public static let maxBlocks = 4_096

	/// the most characters one paste may produce.
	public static let maxCharacters = 262_144

	/// the deepest open-element stack the parser will track.
	public static let maxDepth = 256

	// MARK: - entry points

	/// normalize plain text: one block per line, whitespace collapsed.
	public static func normalize(text: String) -> PasteResult {
		var blocks: [PasteBlock] = []
		var line = ""
		var characters = 0
		func flush() {
			let trimmed = collapseTrimmed(line)
			line = ""
			guard !trimmed.isEmpty, blocks.count < maxBlocks, characters < maxCharacters else { return }
			let room = maxCharacters - characters
			let text = trimmed.count <= room ? trimmed : String(trimmed.prefix(room))
			guard !text.isEmpty else { return }
			characters += text.count
			blocks.append(PasteBlock(kind: .paragraph, runs: [PasteRun(text: text)]))
		}
		for scalar in text.unicodeScalars {
			if scalar == "\n" || scalar == "\r" {
				flush()
			} else if scalar == "\u{0b}" || scalar == "\u{0c}" || scalar == "\u{85}" || scalar == "\u{2028}" || scalar == "\u{2029}" {
				flush()
			} else {
				line.unicodeScalars.append(scalar)
			}
		}
		flush()
		return PasteResult(blocks: blocks)
	}

	/// normalize pasted html. plain text is valid html, so this entry point
	/// handles both.
	public static func normalize(html: String) -> PasteResult {
		var parser = PasteParser(bytes: Array(html.utf8))
		parser.run()
		return PasteResult(blocks: parser.blocks)
	}

	// MARK: - shared text helpers

	/// collapse whitespace runs to one space and trim the ends.
	static func collapseTrimmed(_ text: String) -> String {
		var out = ""
		var pending = false
		for scalar in text.unicodeScalars {
			if isWhitespace(scalar) {
				pending = true
				continue
			}
			if isControl(scalar) { continue }
			if pending && !out.isEmpty { out.unicodeScalars.append(" ") }
			pending = false
			out.unicodeScalars.append(scalar)
		}
		return out
	}

	static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar {
		case " ", "\t", "\n", "\r", "\u{0b}", "\u{0c}", "\u{85}", "\u{a0}", "\u{2028}", "\u{2029}":
			return true
		default:
			return false
		}
	}

	static func isControl(_ scalar: Unicode.Scalar) -> Bool {
		scalar.value < 0x20 || scalar.value == 0x7f || (scalar.value >= 0x80 && scalar.value < 0xa0)
	}

	// MARK: - entities

	/// decode the entity at `bytes[index]` (which is `&`), returning the
	/// replacement's utf-8 bytes and the index past it.
	///
	/// an unknown or unterminated entity is not an entity: the caller keeps the
	/// `&` and moves on, so malformed input degrades to its literal text.
	static func decodeEntity(_ bytes: [UInt8], at index: Int) -> (bytes: [UInt8], next: Int)? {
		guard index < bytes.count, bytes[index] == 0x26 else { return nil }
		var cursor = index + 1
		guard cursor < bytes.count else { return nil }
		if bytes[cursor] == 0x23 {
			// numeric: &#123; or &#x1f600;
			cursor += 1
			var hex = false
			if cursor < bytes.count, bytes[cursor] == 0x78 || bytes[cursor] == 0x58 {
				hex = true
				cursor += 1
			}
			var value: UInt32 = 0
			var digits = 0
			while cursor < bytes.count {
				let byte = bytes[cursor]
				let digit: UInt32
				if byte >= 0x30 && byte <= 0x39 {
					digit = UInt32(byte - 0x30)
				} else if hex && byte >= 0x61 && byte <= 0x66 {
					digit = UInt32(byte - 0x61 + 10)
				} else if hex && byte >= 0x41 && byte <= 0x46 {
					digit = UInt32(byte - 0x41 + 10)
				} else {
					break
				}
				value = value &* (hex ? 16 : 10) &+ digit
				digits += 1
				cursor += 1
				if digits > 8 { return nil }
			}
			guard digits > 0, cursor < bytes.count, bytes[cursor] == 0x3b else { return nil }
			guard let scalar = Unicode.Scalar(value), scalar.value != 0 else {
				return (Array("\u{fffd}".utf8), cursor + 1)
			}
			return (Array(String(Character(scalar)).utf8), cursor + 1)
		}
		var name: [UInt8] = []
		while cursor < bytes.count, name.count < 10 {
			let byte = bytes[cursor]
			guard byte >= 0x61 && byte <= 0x7a || byte >= 0x41 && byte <= 0x5a || byte >= 0x30 && byte <= 0x39 else { break }
			name.append(byte >= 0x41 && byte <= 0x5a ? byte + 0x20 : byte)
			cursor += 1
		}
		guard cursor < bytes.count, bytes[cursor] == 0x3b else { return nil }
		let replacement: String
		switch name {
		case Array("amp".utf8): replacement = "&"
		case Array("lt".utf8): replacement = "<"
		case Array("gt".utf8): replacement = ">"
		case Array("quot".utf8): replacement = "\""
		case Array("apos".utf8): replacement = "'"
		case Array("nbsp".utf8): replacement = " "
		case Array("ndash".utf8): replacement = "\u{2013}"
		case Array("mdash".utf8): replacement = "\u{2014}"
		case Array("hellip".utf8): replacement = "\u{2026}"
		case Array("lsquo".utf8): replacement = "\u{2018}"
		case Array("rsquo".utf8): replacement = "\u{2019}"
		case Array("ldquo".utf8): replacement = "\u{201c}"
		case Array("rdquo".utf8): replacement = "\u{201d}"
		case Array("bull".utf8): replacement = "\u{2022}"
		case Array("copy".utf8): replacement = "\u{a9}"
		case Array("reg".utf8): replacement = "\u{ae}"
		case Array("trade".utf8): replacement = "\u{2122}"
		default: return nil
		}
		return (Array(replacement.utf8), cursor + 1)
	}
}

// MARK: - PasteParser

/// the html tokenizer and flattener.
///
/// one pass, one open-element stack, one block under construction. the parser
/// never builds a tree: a start tag changes the current kind/marks (and pushes
/// the previous values), an end tag restores them. malformed nesting is
/// tolerated by popping to the matching open element when there is one and
/// ignoring the end tag when there is not.
struct PasteParser {

	let bytes: [UInt8]
	var index = 0

	var blocks: [PasteBlock] = []
	var runs: [PasteRun] = []
	var currentText = ""
	var currentMarks: MarkSet = []
	var currentKind = BlockKind.paragraph
	var currentIndent: UInt8 = 0
	var pendingSpace = false
	var preformatted = false
	var listDepth = 0
	var characters = 0
	var stopped = false

	struct OpenElement {
		let name: String
		let kind: BlockKind
		let indent: UInt8
		let marks: MarkSet
		let preformatted: Bool
		let listDepth: Int
		let blockOpen: Bool
	}

	var stack: [OpenElement] = []

	init(bytes: [UInt8]) {
		self.bytes = bytes
	}

	// MARK: - the pass

	mutating func run() {
		while index < bytes.count && !stopped {
			if bytes[index] == 0x3c {
				if !parseMarkup() {
					appendText(ArraySlice([bytes[index]]))
					index += 1
				}
			} else {
				let start = index
				while index < bytes.count && bytes[index] != 0x3c { index += 1 }
				appendText(bytes[start..<index])
			}
		}
		flushBlock()
	}

	// MARK: - markup

	mutating func parseMarkup() -> Bool {
		guard index + 1 < bytes.count else { return false }
		let next = bytes[index + 1]

		// comment or declaration
		if next == 0x21 {
			if index + 3 < bytes.count, bytes[index + 2] == 0x2d, bytes[index + 3] == 0x2d {
				index += 4
				while index + 2 < bytes.count {
					if bytes[index] == 0x2d, bytes[index + 1] == 0x2d, bytes[index + 2] == 0x3e {
						index += 3
						return true
					}
					index += 1
				}
				index = bytes.count
				return true
			}
			skipPast(0x3e)
			return true
		}

		// end tag
		if next == 0x2f {
			index += 2
			let name = readName()
			skipPast(0x3e)
			guard let name else { return true }
			closeTag(name)
			return true
		}

		// start tag: a name must start with an ascii letter
		guard next >= 0x41 && next <= 0x5a || next >= 0x61 && next <= 0x7a else { return false }
		index += 1
		guard let name = readName() else { return true }
		let selfClosing = readAttributes()
		guard !selfClosing else {
			openTag(name, selfClosing: true)
			return true
		}
		openTag(name, selfClosing: false)
		return true
	}

	mutating func readName() -> String? {
		var name: [UInt8] = []
		while index < bytes.count, name.count < 32 {
			let byte = bytes[index]
			let isName = byte >= 0x61 && byte <= 0x7a || byte >= 0x41 && byte <= 0x5a
				|| byte >= 0x30 && byte <= 0x39 || byte == 0x2d || byte == 0x3a || byte == 0x5f
			guard isName else { break }
			name.append(byte >= 0x41 && byte <= 0x5a ? byte + 0x20 : byte)
			index += 1
		}
		guard !name.isEmpty else { return nil }
		return String(decoding: name, as: UTF8.self)
	}

	/// consume attributes up to `>`; returns whether the tag self-closed.
	mutating func readAttributes() -> Bool {
		var selfClosing = false
		while index < bytes.count {
			let byte = bytes[index]
			if byte == 0x3e {
				index += 1
				return selfClosing
			}
			if byte == 0x2f {
				selfClosing = true
				index += 1
				continue
			}
			if byte == 0x22 || byte == 0x27 {
				let quote = byte
				index += 1
				while index < bytes.count, bytes[index] != quote { index += 1 }
				if index < bytes.count { index += 1 }
				continue
			}
			index += 1
		}
		return selfClosing
	}

	mutating func skipPast(_ byte: UInt8) {
		while index < bytes.count {
			let current = bytes[index]
			index += 1
			if current == byte { return }
		}
	}

	// MARK: - raw-text subtrees

	/// elements whose entire subtree (text included) is dropped.
	static func isSkipped(_ name: String) -> Bool {
		switch name {
		case "script", "style", "title", "noscript", "iframe", "object", "embed",
			"svg", "math", "template", "head", "textarea", "select", "option",
			"button", "canvas", "video", "audio", "picture", "applet", "frame",
			"frameset", "map", "area":
			return true
		default:
			return false
		}
	}

	/// elements that never open a nested tree.
	static func isVoid(_ name: String) -> Bool {
		switch name {
		case "br", "hr", "img", "input", "meta", "link", "base", "col", "embed",
			"param", "source", "track", "wbr", "area":
			return true
		default:
			return false
		}
	}

	mutating func skipRawText(_ name: String) {
		var close: [UInt8] = [0x3c, 0x2f]
		close.append(contentsOf: Array(name.utf8))
		while index < bytes.count {
			guard bytes[index] == 0x3c else {
				index += 1
				continue
			}
			if matches(close, at: index) {
				index += close.count
				skipPast(0x3e)
				return
			}
			index += 1
		}
	}

	mutating func matches(_ needle: [UInt8], at offset: Int) -> Bool {
		guard offset + needle.count <= bytes.count else { return false }
		for position in 0..<needle.count where bytes[offset + position] != needle[position] {
			return false
		}
		// a tag name must end at a boundary, so `</svga` is not `</svg`
		let end = offset + needle.count
		if end < bytes.count {
			let byte = bytes[end]
			let isName = byte >= 0x61 && byte <= 0x7a || byte >= 0x30 && byte <= 0x39
			if isName { return false }
		}
		return true
	}

	// MARK: - tags

	mutating func openTag(_ name: String, selfClosing: Bool) {
		if PasteParser.isSkipped(name) {
			if PasteParser.isVoid(name) || selfClosing { return }
			skipRawText(name)
			return
		}
		if name == "br" {
			appendRaw("\n")
			return
		}
		if name == "hr" {
			flushBlock()
			return
		}
		if name == "img" || name == "input" || name == "meta" || name == "link" || name == "base" {
			return
		}

		// list containers do not open a block; they deepen the indent
		if name == "ul" || name == "ol" || name == "menu" || name == "dir" {
			push(name, blockOpen: false)
			listDepth += 1
			return
		}

		if name == "td" || name == "th" {
			if !currentText.isEmpty || !runs.isEmpty { appendRaw(" | ") }
			return
		}

		if let kind = PasteParser.blockKind(name, inheriting: currentKind) {
			flushBlock()
			currentKind = kind
			currentIndent = indent(for: name)
			if name == "pre" { preformatted = true }
			push(name, blockOpen: true)
			return
		}

		if let mark = PasteParser.mark(name) {
			// a pending space belongs to the run *before* the mark change, not
			// to the marked run: `Intro <b>bold</b>` must not bold the space
			commitPendingSpace()
			flushRun()
			push(name, blockOpen: false)
			currentMarks.formUnion(MarkSet(mark))
			return
		}

		// an unknown or purely structural inline tag: keep the children
		push(name, blockOpen: false)
	}

	mutating func push(_ name: String, blockOpen: Bool) {
		guard stack.count < PasteNormalizer.maxDepth else { return }
		stack.append(OpenElement(
			name: name,
			kind: currentKind,
			indent: currentIndent,
			marks: currentMarks,
			preformatted: preformatted,
			listDepth: listDepth,
			blockOpen: blockOpen
		))
	}

	mutating func closeTag(_ name: String) {
		if name == "br" || name == "hr" { return }
		var found: Int?
		var cursor = stack.count - 1
		while cursor >= 0 {
			if stack[cursor].name == name {
				found = cursor
				break
			}
			cursor -= 1
		}
		guard let found else { return }
		// an end tag closes everything opened after its match, which is what a
		// browser's parser does with misnested inline markup.
		while stack.count > found {
			let element = stack.removeLast()
			if element.blockOpen { flushBlock() }
			if element.listDepth != listDepth { listDepth = element.listDepth }
			currentKind = element.kind
			currentIndent = element.indent
			if element.marks != currentMarks {
				commitPendingSpace()
				flushRun()
				currentMarks = element.marks
			}
			preformatted = element.preformatted
		}
	}

	// MARK: - tag vocabulary

	static func blockKind(_ name: String, inheriting kind: BlockKind) -> BlockKind? {
		switch name {
		case "p", "div", "section", "article", "header", "footer", "main",
			"aside", "nav", "address", "form", "fieldset", "details", "summary",
			"figure", "figcaption", "dl", "dt", "dd", "table", "tbody", "thead",
			"tfoot", "tr", "caption", "center", "hgroup":
			return kind
		case "h1": return .heading1
		case "h2": return .heading2
		case "h3": return .heading3
		case "h4": return .heading4
		case "h5": return .heading5
		case "h6": return .heading6
		case "blockquote": return .quote
		case "li": return .listItem
		case "pre": return .code
		default: return nil
		}
	}

	static func mark(_ name: String) -> Mark? {
		switch name {
		case "b", "strong": return .bold
		case "i", "em", "cite", "var", "dfn": return .italic
		case "u", "ins": return .underline
		case "s", "strike", "del": return .strike
		case "code", "tt", "kbd", "samp": return .code
		case "mark": return .highlight
		default: return nil
		}
	}

	func indent(for name: String) -> UInt8 {
		if name == "li" {
			let depth = max(0, listDepth - 1)
			return UInt8(min(depth, Int(BlockMeta.indentLimit)))
		}
		return currentIndent
	}

	// MARK: - text

	mutating func appendText(_ slice: ArraySlice<UInt8>) {
		guard !stopped else { return }
		var decoded: [UInt8] = []
		decoded.reserveCapacity(slice.count)
		var cursor = slice.startIndex
		while cursor < slice.endIndex {
			if bytes[cursor] == 0x26, let entity = PasteNormalizer.decodeEntity(bytes, at: cursor) {
				decoded.append(contentsOf: entity.bytes)
				cursor = entity.next
			} else {
				decoded.append(bytes[cursor])
				cursor += 1
			}
		}
		let text = String(decoding: decoded, as: UTF8.self)
		for scalar in text.unicodeScalars { appendScalar(scalar) }
	}

	mutating func appendScalar(_ scalar: Unicode.Scalar) {
		if preformatted {
			if scalar == "\r" { return }
			if scalar == "\n" || scalar == "\t" || scalar == " " || scalar == "\u{a0}" {
				appendRaw(scalar == "\n" || scalar == "\t" ? String(Character(scalar)) : " ")
				return
			}
			guard !PasteNormalizer.isControl(scalar) else { return }
			appendRaw(String(Character(scalar)))
			return
		}
		if PasteNormalizer.isWhitespace(scalar) {
			pendingSpace = true
			return
		}
		guard !PasteNormalizer.isControl(scalar) else { return }
		if pendingSpace {
			pendingSpace = false
			if !currentText.isEmpty || !runs.isEmpty { appendRaw(" ") }
		}
		appendRaw(String(Character(scalar)))
	}

	mutating func appendRaw(_ text: String) {
		guard !stopped else { return }
		guard characters < PasteNormalizer.maxCharacters else {
			stopped = true
			return
		}
		currentText += text
		characters += text.count
	}

	// MARK: - blocks

	/// commit a pending collapsed space to the current run.
	mutating func commitPendingSpace() {
		guard pendingSpace else { return }
		pendingSpace = false
		if !currentText.isEmpty || !runs.isEmpty { appendRaw(" ") }
	}

	mutating func flushRun() {
		guard !currentText.isEmpty else { return }
		runs.append(PasteRun(text: currentText, marks: currentMarks))
		currentText = ""
	}

	mutating func flushBlock() {
		flushRun()
		pendingSpace = false
		// trim the block's outer whitespace, run by run, without touching the
		// interior (a run boundary is a mark boundary, not a word boundary)
		while let first = runs.first, first.text.isEmpty { runs.removeFirst() }
		while let first = runs.first {
			let trimmed = PasteParser.trimLeading(first.text)
			if trimmed.isEmpty {
				runs.removeFirst()
			} else {
				runs[0] = PasteRun(text: trimmed, marks: first.marks)
				break
			}
		}
		while let last = runs.last, last.text.isEmpty { runs.removeLast() }
		if let last = runs.last {
			let trimmed = PasteParser.trimTrailing(last.text)
			if trimmed.isEmpty {
				runs.removeLast()
			} else {
				runs[runs.count - 1] = PasteRun(text: trimmed, marks: last.marks)
			}
		}
		// coalesce adjacent runs with equal marks, so a tag boundary that did
		// not change formatting leaves no seam
		let coalesced = PasteParser.coalesce(runs)
		if !coalesced.isEmpty, blocks.count < PasteNormalizer.maxBlocks {
			blocks.append(PasteBlock(kind: currentKind, indent: currentIndent, runs: coalesced))
		}
		runs = []
		currentKind = .paragraph
		currentIndent = 0
	}

	static func coalesce(_ runs: [PasteRun]) -> [PasteRun] {
		var out: [PasteRun] = []
		for run in runs {
			guard !run.text.isEmpty else { continue }
			if let last = out.last, last.marks == run.marks {
				out[out.count - 1] = PasteRun(text: last.text + run.text, marks: last.marks)
			} else {
				out.append(run)
			}
		}
		return out
	}

	static func trimLeading(_ text: String) -> String {
		var view = Substring(text)
		while let first = view.first, PasteNormalizer.isWhitespace(first.unicodeScalars.first ?? " ") {
			view = view.dropFirst()
		}
		return String(view)
	}

	static func trimTrailing(_ text: String) -> String {
		var view = Substring(text)
		while let last = view.last, PasteNormalizer.isWhitespace(last.unicodeScalars.first ?? " ") {
			view = view.dropLast()
		}
		return String(view)
	}
}
