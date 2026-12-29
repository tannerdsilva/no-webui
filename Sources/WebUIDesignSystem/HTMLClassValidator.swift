import Foundation
import Synchronization

/// dev-time guardrail for the string seam. the framework renders raw html
/// strings, so an undefined design-system class silently renders unstyled and
/// no test catches it. this validator answers "which classes on a rendered
/// document are not defined in the shipped sheet" so hosts can log or fail
/// while iterating.
public struct HTMLClassReport: Sendable {
	/// classes found on rendered elements but absent from the shared sheet,
	/// sorted and deduplicated. page-scoped classes passed via `extra` are
	/// treated as known and never appear here.
	public let undefined: [String]
}

/// the class-token validator: what the finished document emits versus what the
/// shipped sheet defines.
///
/// it stays a scan of the finished bytes, and that is a decision, not a
/// leftover. the typed-markup migration moved the island grant, the style
/// catalogs and the icon/design-system flags onto the render walk's
/// `DocumentManifest`, because those facts are known where they are written. a
/// class token is not one of them: what this reports on is exactly "what the
/// browser parsed", and a page reaches that through doors no arena sees — a raw
/// `UnsafeMarkup` body (the plain `body:` initializer, `Raw`), `HTMLDocument`
/// used directly, a `WebUIBlocks` page assembled from strings — plus the
/// classes the engine's own javascript writes at runtime (``engineClasses``),
/// which no swift render emits at all. `Raw` markup is one opaque
/// `trustedMarkup` node to the walk, so re-pointing this at the arena would
/// blind it to the typo'd class it exists to catch.
///
/// what consumes it, so it is not deleted as dead: `WebUIDocument.render`
/// calls ``report(html:extra:)`` when `checkClasses` is on;
/// ``orphanClasses(in:extra:defined:)`` is the inverse direction (sheet classes
/// no page emits) and cannot be answered by one walk; ``classes(in:)`` is the
/// public door a host builds its own reachability set from. the documented
/// surface is `Documentation/API.md`.
public enum HTMLClassValidator {
	/// called once per undefined class, in report order. nil (the default)
	/// silences validation entirely. hosts wire this to their logger or to a
	/// test assertion; the showcase hooks it in dev mode.
	public static var onUndefined: (@Sendable (String) -> Void)? {
		get { _hook.withLock { $0 } }
		set { _hook.withLock { $0 = newValue } }
	}

	private static let _hook = Mutex<(@Sendable (String) -> Void)?>(nil)

	/// a task-scoped handler consulted ahead of ``onUndefined``. bound through
	/// ``withUndefinedHandler(_:operation:)``; nil means no scope is active, so
	/// `report` falls back to the process-global hook rather than silencing it —
	/// a scope that names no handler has nothing to say about the host's wiring.
	@TaskLocal private static var scopedOnUndefined: (@Sendable (String) -> Void)?

	/// run `operation` with `handler` as this task's undefined-class hook — and
	/// its children's — ahead of the process-global ``onUndefined``. pass nil to
	/// fall back to the global hook; the scope ends when `operation` returns.
	@discardableResult
	public static func withUndefinedHandler<R>(
		_ handler: (@Sendable (String) -> Void)?,
		operation: () throws -> R
	) rethrows -> R {
		try Self.$scopedOnUndefined.withValue(handler) { try operation() }
	}

	/// the async twin of ``withUndefinedHandler(_:operation:)``.
	@discardableResult
	public static func withUndefinedHandler<R>(
		_ handler: (@Sendable (String) -> Void)?,
		operation: () async throws -> R
	) async rethrows -> R {
		try await Self.$scopedOnUndefined.withValue(handler) { try await operation() }
	}

	private static let _defined = Mutex<Set<String>?>(nil)
	private static let _prefixes = Mutex<[String]>(["chart__"])

	/// class tokens only the client runtime writes (`className = …` in
	/// `webui-engine.js` and the lazy shims). no swift render can emit them, so:
	/// the orphan census must never call them orphans, and a page that prunes its
	/// sheet to its own markup must declare them anyway — the engine mounts its
	/// own DOM (the status chip, the upload tray, the drop indicator) and that DOM
	/// is styled by the same sheet.
	public static let engineClasses: Set<String> = [
		"engine-status",
		"engine-status--visible",
		"engine-status__dot",
		"engine-status__text",
		"upload-tray",
		"upload-tray__row",
		"upload-tray__name",
		"upload-tray__status",
		"upload-tray__cancel",
		"upload-tray__pause",
		"upload-tray__track",
		"upload-tray__bar",
		"webui-drop-line",
		"canva-collab__cursor",
		"canva-collab__cursor-label",
		"selected-text-reply-btn",
	]

	/// register a class-name prefix as framework-defined (the toolkit's own
	/// inline-styled families — e.g. `WebUIChart`'s `chart__*` marks, which
	/// carry their presentation in `style=` attributes rather than sheet
	/// rules). classes matching a registered prefix are never flagged. the
	/// chart prefix is pre-registered; hosts with other inline-styled
	/// families add their own once at startup.
	public static func registerKnownPrefix(_ prefix: String) {
		_prefixes.withLock { values in
			if !values.contains(prefix) { values.append(prefix) }
		}
	}

	/// every class selector the shipped sheet declares, parsed once and
	/// cached. a best-effort scan: class tokens in compound selectors
	/// (`div.card`) count; decimal-number dots (`1.5rem`) do not. passing an
	/// explicit `css` bypasses the cache (used by tests and page-scoped
	/// sheets) — only the default full-sheet parse is memoised.
	public static func definedClasses(css: String? = nil) -> Set<String> {
		let source = css ?? DesignSystemAssets.minifiedCss
		if css == nil, let cached = _defined.withLock({ $0 }) { return cached }
		let parsed = parseClasses(in: source)
		if css == nil { _defined.withLock { $0 = parsed } }
		return parsed
	}

	/// class tokens present on `class="..."` attributes in `html` that are
	/// neither in the shipped sheet, nor matching a registered prefix, nor in
	/// `extra` (page-scoped classes).
	public static func undefinedClasses(in html: String, extra: Set<String> = []) -> [String] {
		let known = definedClasses().union(extra)
		let prefixes = _prefixes.withLock { $0 }
		var unknown = Set<String>()
		for name in classTokens(in: html) {
			if known.contains(name) { continue }
			if prefixes.contains(where: { name.hasPrefix($0) }) { continue }
			unknown.insert(name)
		}
		return unknown.sorted()
	}

	/// class tokens the sheet defines that no supplied html emits — the inverse
	/// of `undefinedClasses(in:)`. the forward check catches "styled nothing";
	/// this one catches "styled but unreachable from any api". `extra` carries
	/// js-toggled and page-scoped names so they never read as orphans.
	///
	/// `defined` overrides the sheet the census measures. the default is the full
	/// shipped sheet; a caller auditing the pruned delivery passes
	/// ``WebUIDesignSystem/DesignSystemAssets/declaredCss`` and measures the
	/// reachable sheet instead.
	public static func orphanClasses(
		in htmls: [String], extra: Set<String> = [], defined: Set<String>? = nil
	) -> [String] {
		var emitted = Set<String>()
		for html in htmls { emitted.formUnion(classTokens(in: html)) }
		return (defined ?? definedClasses()).subtracting(emitted).subtracting(extra).sorted()
	}

	/// every class token on a `class="...` attribute in `html`. the public door
	/// onto the same scanner the validators use, so a page can declare its own
	/// reachability set without a second parser.
	public static func classes(in html: String) -> Set<String> {
		classTokens(in: html)
	}

	/// every class token appearing on a `class` attribute of an element open
	/// tag in `html`.
	///
	/// a byte scanner, not `Swift Regex`: this runs over a whole rendered page
	/// (the showcase is ~166 KB), and the regex form cost ~42 ms per page — more
	/// than the page's own render. the scan is one pass over `HTMLTagScanner`
	/// (the grammar the browser opens tags with): a `class` attribute is
	/// matched ascii case-insensitively at an attribute-name boundary (so
	/// `data-class` is not `class`), its value may be double-quoted,
	/// single-quoted or unquoted, and comments, raw-text element content
	/// (`script`, `style`, `textarea`, `title`) and `<template>` content carry
	/// no element — a `class="…"` in their text is not a token.
	private static func classTokens(in html: String) -> Set<String> {
		var tokens = Set<String>()
		var scanner = HTMLTagScanner(html)
		while let tag = scanner.next() {
			guard !tag.isClose else { continue }
			for attribute in scanner.attributes(of: tag) where attribute.name == classAttribute {
				guard let value = attribute.value else { continue }
				let bytes = Array(value.utf8)
				var t = 0
				while t < bytes.count {
					while t < bytes.count, isASCIISpace(bytes[t]) { t += 1 }
					let tokenStart = t
					while t < bytes.count, !isASCIISpace(bytes[t]) { t += 1 }
					if t > tokenStart {
						tokens.insert(String(decoding: bytes[tokenStart..<t], as: UTF8.self))
					}
				}
			}
		}
		return tokens
	}

	/// the `class` attribute name, ascii-lowercased bytes.
	private static let classAttribute: [UInt8] = Array("class".utf8)

	private static func isASCIISpace(_ b: UInt8) -> Bool {
		b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C
	}

	/// run a report and route each undefined class through the scoped handler or,
	/// failing that, `onUndefined` once.
	/// returns the report for hosts that want to fail hard on it.
	@discardableResult
	public static func report(html: String, extra: Set<String> = []) -> HTMLClassReport {
		let report = HTMLClassReport(undefined: undefinedClasses(in: html, extra: extra))
		let hook = scopedOnUndefined ?? onUndefined
		if let hook {
			for name in report.undefined { hook(name) }
		}
		return report
	}

	// a class token must not follow a digit (`1.5rem`) or another dot, and
	// must itself start with a letter or underscore — number literals can
	// never be classes. swift regex has no lookbehind, so check the preceding
	// byte on each `.token` candidate directly.
	private static func parseClasses(in css: String) -> Set<String> {
		let candidate = /\.([A-Za-z_][A-Za-z0-9_-]*)/
		let bytes = Array(css.utf8)
		var classes = Set<String>()
		for match in css.matches(of: candidate) {
			// the match range is a character index into `css`, so the utf8 view
			// index init does not fail for this input — but skip the candidate
			// rather than trap if a future pattern breaks that assumption.
			guard let lower = String.UTF8View.Index(match.range.lowerBound, within: css) else { continue }
			let pos = css.utf8.distance(from: css.utf8.startIndex, to: lower)
			if pos > 0 {
				let prev = bytes[pos - 1]
				if prev == 46 || (prev >= 48 && prev <= 57) { continue }
			}
			classes.insert(String(match.output.1))
		}
		return classes
	}
}

// MARK: - HTMLTagScanner
//
// the tag grammar the class validator and the server's shard guard both read:
// one pass over the document's bytes that yields the element tags a browser
// sees, and the attributes of one tag as `name[=value]` pairs.
//
// skipped without yielding: comments (`<!-- … -->`), declarations and
// processing instructions (`<!…>`, `<?…>`), the raw-text body of `<script>`,
// `<style>`, `<textarea>` and `<title>` (its bytes are text, not elements)
// and the content of `<template>` (inert: it holds no element the document
// styles or links). a `<` that does not open a tag — no ascii letter follows
// it (or `/`) — is text, not an element.
package struct HTMLTagScanner {
	/// one element tag of the document.
	package struct Tag {
		/// the tag name, ascii-lowercased.
		package let name: [UInt8]
		/// a close tag (`</name>`).
		package let isClose: Bool
		/// where the attributes live: the bytes after the tag name through the
		/// byte before `>`.
		package let interior: Range<Int>
		/// the byte offset just past the tag's `>`.
		package let end: Int
	}

	/// one attribute of a tag's interior.
	package struct Attribute {
		/// the attribute name, ascii-lowercased.
		package let name: [UInt8]
		/// the attribute's value, or nil for a name with no `=` value.
		package let value: String?
	}

	private let bytes: [UInt8]
	private var index: Int = 0

	package init(_ markup: String) {
		bytes = Array(markup.utf8)
	}

	/// the next element tag, or nil at the end of the document.
	package mutating func next() -> Tag? {
		while index < bytes.count {
			guard bytes[index] == Self.lt else { index += 1; continue }
			let afterAngle = index + 1
			guard afterAngle < bytes.count else { return nil }
			// a comment carries no element
			if bytes[afterAngle] == Self.bang, afterAngle + 2 < bytes.count,
				bytes[afterAngle + 1] == Self.dash, bytes[afterAngle + 2] == Self.dash
			{
				guard let close = Self.find([Self.dash, Self.dash, Self.gt], in: bytes, from: afterAngle + 3)
				else { return nil }
				index = close + 3
				continue
			}
			// a declaration or processing instruction carries no element
			if bytes[afterAngle] == Self.bang || bytes[afterAngle] == Self.question {
				guard let close = Self.tagEnd(in: bytes, from: afterAngle) else { return nil }
				index = close
				continue
			}
			let isClose = bytes[afterAngle] == Self.slash
			let nameStart = isClose ? afterAngle + 1 : afterAngle
			guard nameStart < bytes.count, Self.isASCIILetter(bytes[nameStart]) else {
				index += 1
				continue
			}
			var nameEnd = nameStart
			while nameEnd < bytes.count, !Self.isSpace(bytes[nameEnd]), bytes[nameEnd] != Self.gt,
				bytes[nameEnd] != Self.slash
			{
				nameEnd += 1
			}
			guard let close = Self.tagEnd(in: bytes, from: nameEnd) else { return nil }
			let name = Self.lowercased(bytes[nameStart..<nameEnd])
			let tag = Tag(name: name, isClose: isClose, interior: nameEnd..<(close - 1), end: close)
			index = close
			if !isClose {
				if Self.rawTextNames.contains(name) {
					index = Self.rawTextEnd(name, in: bytes, from: close)
				} else if name == Self.templateName {
					index = Self.templateEnd(in: bytes, from: close)
				}
			}
			return tag
		}
		return nil
	}

	/// the attributes of one tag, in document order.
	package func attributes(of tag: Tag) -> [Attribute] {
		Self.attributes(in: bytes, interior: tag.interior)
	}

	/// the value of the first attribute named `name` (ascii case-insensitive),
	/// or nil when the tag carries none.
	package func value(of name: String, in tag: Tag) -> String? {
		let wanted = Array(name.utf8)
		for attribute in attributes(of: tag) where attribute.name == wanted {
			return attribute.value
		}
		return nil
	}

	// MARK: grammar

	private static let lt: UInt8 = 0x3C
	private static let gt: UInt8 = 0x3E
	private static let bang: UInt8 = 0x21
	private static let question: UInt8 = 0x3F
	private static let dash: UInt8 = 0x2D
	private static let slash: UInt8 = 0x2F
	private static let equals: UInt8 = 0x3D
	private static let doubleQuote: UInt8 = 0x22
	private static let apostrophe: UInt8 = 0x27
	private static let templateName: [UInt8] = Array("template".utf8)
	private static let rawTextNames: [[UInt8]] = ["script", "style", "textarea", "title"].map { Array($0.utf8) }

	private static func attributes(in bytes: [UInt8], interior: Range<Int>) -> [Attribute] {
		var attributes: [Attribute] = []
		var index = interior.lowerBound
		while index < interior.upperBound {
			while index < interior.upperBound, isSpace(bytes[index]) { index += 1 }
			guard index < interior.upperBound else { break }
			let nameStart = index
			while index < interior.upperBound, !isSpace(bytes[index]), bytes[index] != equals,
				bytes[index] != slash
			{
				index += 1
			}
			let nameEnd = index
			guard nameEnd > nameStart else {
				index += 1
				continue
			}
			let name = lowercased(bytes[nameStart..<nameEnd])
			while index < interior.upperBound, isSpace(bytes[index]) { index += 1 }
			guard index < interior.upperBound, bytes[index] == equals else {
				attributes.append(Attribute(name: name, value: nil))
				continue
			}
			index += 1
			while index < interior.upperBound, isSpace(bytes[index]) { index += 1 }
			guard index < interior.upperBound else {
				attributes.append(Attribute(name: name, value: nil))
				break
			}
			if bytes[index] == doubleQuote || bytes[index] == apostrophe {
				let quote = bytes[index]
				index += 1
				let valueStart = index
				while index < interior.upperBound, bytes[index] != quote { index += 1 }
				attributes.append(Attribute(
					name: name,
					value: String(decoding: bytes[valueStart..<index], as: UTF8.self)))
				if index < interior.upperBound { index += 1 }
			} else {
				let valueStart = index
				while index < interior.upperBound, !isSpace(bytes[index]) { index += 1 }
				attributes.append(Attribute(
					name: name,
					value: String(decoding: bytes[valueStart..<index], as: UTF8.self)))
			}
		}
		return attributes
	}

	/// the byte offset just past the `>` closing the tag whose scan starts at
	/// `from`, respecting quoted attribute values.
	private static func tagEnd(in bytes: [UInt8], from start: Int) -> Int? {
		var index = start
		var quote: UInt8?
		while index < bytes.count {
			let byte = bytes[index]
			if let active = quote {
				if byte == active { quote = nil }
			} else if byte == doubleQuote || byte == apostrophe {
				quote = byte
			} else if byte == gt {
				return index + 1
			}
			index += 1
		}
		return nil
	}

	/// the byte past the close tag `</name …>` of a raw-text element whose
	/// body starts at `start`; the rest of the input when no close tag follows
	/// (raw text runs to the end, as a browser reads it).
	private static func rawTextEnd(_ name: [UInt8], in bytes: [UInt8], from start: Int) -> Int {
		var index = start
		while index + name.count + 2 <= bytes.count {
			if bytes[index] == lt, bytes[index + 1] == slash,
				equals(bytes, index + 2, name)
			{
				let after = index + 2 + name.count
				if after >= bytes.count || isSpace(bytes[after]) || bytes[after] == gt || bytes[after] == slash {
					return tagEnd(in: bytes, from: after) ?? bytes.count
				}
			}
			index += 1
		}
		return bytes.count
	}

	/// the byte past the `</template>` matching the `<template>` whose content
	/// starts at `start`, nested templates and raw-text elements inside it
	/// counted; the rest of the input when it never closes.
	private static func templateEnd(in bytes: [UInt8], from start: Int) -> Int {
		var depth = 1
		var index = start
		while index < bytes.count {
			guard bytes[index] == lt, index + 1 < bytes.count else { index += 1; continue }
			let afterAngle = index + 1
			if bytes[afterAngle] == bang, afterAngle + 2 < bytes.count,
				bytes[afterAngle + 1] == dash, bytes[afterAngle + 2] == dash
			{
				guard let close = find([dash, dash, gt], in: bytes, from: afterAngle + 3) else { return bytes.count }
				index = close + 3
				continue
			}
			if bytes[afterAngle] == bang || bytes[afterAngle] == question {
				guard let close = tagEnd(in: bytes, from: afterAngle) else { return bytes.count }
				index = close
				continue
			}
			let isClose = bytes[afterAngle] == slash
			let nameStart = isClose ? afterAngle + 1 : afterAngle
			guard nameStart < bytes.count, isASCIILetter(bytes[nameStart]) else { index += 1; continue }
			var nameEnd = nameStart
			while nameEnd < bytes.count, !isSpace(bytes[nameEnd]), bytes[nameEnd] != gt,
				bytes[nameEnd] != slash
			{
				nameEnd += 1
			}
			guard let close = tagEnd(in: bytes, from: nameEnd) else { return bytes.count }
			let name = lowercased(bytes[nameStart..<nameEnd])
			if isClose {
				if name == templateName {
					depth -= 1
					if depth == 0 { return close }
				}
				index = close
				continue
			}
			if name == templateName { depth += 1 }
			if rawTextNames.contains(name) {
				index = rawTextEnd(name, in: bytes, from: close)
				continue
			}
			index = close
		}
		return bytes.count
	}

	/// the first index of `needle` at or after `from`.
	private static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
		guard !needle.isEmpty, from + needle.count <= bytes.count else { return nil }
		var index = from
		while index + needle.count <= bytes.count {
			if bytes[index] == needle[0] {
				var offset = 1
				var matched = true
				while offset < needle.count {
					if bytes[index + offset] != needle[offset] {
						matched = false
						break
					}
					offset += 1
				}
				if matched { return index }
			}
			index += 1
		}
		return nil
	}

	/// true when the ascii bytes at `start` equal `name` (already lowercased),
	/// comparing ascii case-insensitively.
	private static func equals(_ bytes: [UInt8], _ start: Int, _ name: [UInt8]) -> Bool {
		guard start >= 0, start + name.count <= bytes.count else { return false }
		for offset in 0..<name.count {
			var byte = bytes[start + offset]
			if byte >= 65, byte <= 90 { byte += 32 }
			if byte != name[offset] { return false }
		}
		return true
	}

	private static func lowercased(_ slice: ArraySlice<UInt8>) -> [UInt8] {
		var out = [UInt8]()
		out.reserveCapacity(slice.count)
		for byte in slice { out.append((byte >= 65 && byte <= 90) ? byte + 32 : byte) }
		return out
	}

	private static func isASCIILetter(_ byte: UInt8) -> Bool {
		(byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
	}

	/// html's ascii whitespace: tab, line feed, form feed, carriage return and
	/// space (vertical tab is not tag whitespace).
	private static func isSpace(_ byte: UInt8) -> Bool {
		byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
	}
}
