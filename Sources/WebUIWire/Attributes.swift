// MARK: - Foundation-free string helpers
//
// stdlib stand-ins for the Foundation APIs these renderers used
// (`CharacterSet`-based trimming, `replacingOccurrences(of:with:)`) so the
// rendering core never links Foundation/ICU. Behaviour matches the Foundation
// equivalents exactly for the inputs these renderers produce.

#if !hasFeature(Embedded)
/// trims leading/trailing space + tab (U+0020/U+0009) — the same set
/// `CharacterSet.whitespaces` covers (NOT newlines, matching Foundation).
///
/// host-only after the C2-C html-string split: the embedded leaf trims style
/// values with the byte-level ``trimmedStyleValue(_:)`` and never scans an
/// opening tag or minifies a stylesheet.
package func trimmingHTMLWhitespace(_ string: String) -> String {
	var start = string.startIndex
	var end = string.endIndex
	while start < end {
		let c = string[start]
		if c == " " || c.asciiValue == 0x09 { start = string.index(after: start) } else { break }
	}
	while end > start {
		let prev = string.index(before: end)
		let c = string[prev]
		if c == " " || c.asciiValue == 0x09 { end = prev } else { break }
	}
	return String(string[start..<end])
}
#endif

/// substring membership without `firstRange(of:)`/`contains(_:)` — the embedded
/// stdlib drops the range-returning String API, and `String.contains(_:)` with it.
/// scalar comparison, and single-source parity holds: the same code runs on host.
package func scalarContains(_ value: String, _ needle: String) -> Bool {
	if needle.unicodeScalars.isEmpty { return true }
	let h = Array(value.unicodeScalars)
	let n = Array(needle.unicodeScalars)
	if n.count > h.count { return false }
	var i = 0
	while i <= h.count - n.count {
		var j = 0
		while j < n.count, h[i + j] == n[j] { j += 1 }
		if j == n.count { return true }
		i += 1
	}
	return false
}

/// non-overlapping replace-all, matching `String.replacingOccurrences(of:with:)`.
/// scalar-level for the same reason: the embedded stdlib has no `firstRange(of:)`,
/// and for the attribute text and markdown markers these renderers produce, a scalar
/// scan is the same scan a character-level one performs (single-source parity: the
/// same code runs on host, pinned by the attribute-merge tests).
package func replacingAllOccurrences(_ string: String, of target: String, with replacement: String) -> String {
	guard !target.isEmpty else { return string }
	let needle = Array(target.unicodeScalars)
	guard !needle.isEmpty else { return string }
	let haystack = Array(string.unicodeScalars)
	var out: [Unicode.Scalar] = []
	out.reserveCapacity(haystack.count)
	var i = 0
	while i < haystack.count {
		if i + needle.count <= haystack.count, haystack[i..<(i + needle.count)].elementsEqual(needle) {
			out.append(contentsOf: replacement.unicodeScalars)
			i += needle.count
		} else {
			out.append(haystack[i])
			i += 1
		}
	}
	return String(String.UnicodeScalarView(out))
}

// MARK: - Attribute Model
//
// the attribute model shared by the html-string path (`injectAttributes`, which
// lives in WebUICore) and the render buffer (`HTMLBuffer`). it sits in this leaf
// so both can use it without widening the public surface — everything here is
// `package`.
//
// the framework emits one attribute per key, but a modifier chain applies
// attributes to *already rendered* html, which may carry the same key already —
// and may be caller-supplied (`Raw`). the merge rules below are what keep a
// chained `style` alive, stop a dead duplicate attribute from shipping, and
// reproduce browser semantics exactly; they are pinned by
// `Tests/WebUITests/AttributeMergeTests.swift`.

/// One attribute parsed from an opening tag. `value` is the raw text as
/// written in the source (for quoted values: the text between the quotes,
/// character references and all — it is re-emitted verbatim, never
/// re-escaped, so a value the emitter already escaped cannot double-escape).
/// `hadValue` records whether the source had a `=` at all (boolean attrs).
/// `sourceQuote` is the quote char the source used, or nil for unquoted.
package struct ParsedAttr {
	let key: String
	let keyLower: String
	var value: String
	let hadValue: Bool
	let sourceQuote: Character?

	/// the package-level door `WebUICore` needs to build an attribute from the
	/// typed vocabulary. the stored properties stay internal, so only this
	/// module reads them; `mergeAttributes` and `serializeAttr` remain the
	/// readers.
	package init(key: String, keyLower: String, value: String, hadValue: Bool, sourceQuote: Character?) {
		self.key = key
		self.keyLower = keyLower
		self.value = value
		self.hadValue = hadValue
		self.sourceQuote = sourceQuote
	}
}

#if !hasFeature(Embedded)
/// Scans an opening tag (without its terminating `>` / `/>`) into its tag
/// name and attribute occurrences. Quoted values are respected, so `=` and
/// `>` inside an attribute value never terminate a token. Returns nil when
/// the tag name is not recognizable (the caller falls back to the legacy
/// append behaviour).
///
/// host-only after the C2-C html-string split: the embedded leaf scans the
/// same tag with the byte-level ``scanOpeningTagBytes(_:)`` instead.
package func parseOpeningTag(_ tag: String) -> (name: String, attrs: [ParsedAttr])? {
	var i = tag.index(after: tag.startIndex)
	let nameStart = i
	guard i < tag.endIndex else { return nil }
	while i < tag.endIndex {
		let c = tag[i]
		if c.isLetter || c.isNumber || c == "-" || c == "_" || c == ":" || c == "." {
			i = tag.index(after: i)
		} else {
			break
		}
	}
	let nameEnd = i
	guard nameEnd > nameStart else { return nil }
	let name = String(tag[nameStart..<nameEnd])

	var attrs: [ParsedAttr] = []
	while i < tag.endIndex {
		while i < tag.endIndex, tag[i].isWhitespace { i = tag.index(after: i) }
		if i >= tag.endIndex { break }
		if tag[i] == ">" { break }
		let attrStart = i
		while i < tag.endIndex, !tag[i].isWhitespace, tag[i] != "=", tag[i] != ">" {
			i = tag.index(after: i)
		}
		guard i > attrStart else {
			// stray character (defensive — never emitted by this framework)
			i = tag.index(after: i)
			continue
		}
		let key = String(tag[attrStart..<i])
		if i < tag.endIndex, tag[i] == "=" {
			i = tag.index(after: i)
			if i < tag.endIndex, tag[i] == "\"" || tag[i] == "'" {
				let quote = tag[i]
				i = tag.index(after: i)
				let vStart = i
				while i < tag.endIndex, tag[i] != quote {
					i = tag.index(after: i)
				}
				let vEnd = i
				if i < tag.endIndex { i = tag.index(after: i) } // closing quote
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: String(tag[vStart..<vEnd]), hadValue: true, sourceQuote: quote))
			} else if i < tag.endIndex, !tag[i].isWhitespace {
				let vStart = i
				while i < tag.endIndex, !tag[i].isWhitespace, tag[i] != ">" {
					i = tag.index(after: i)
				}
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: String(tag[vStart..<i]), hadValue: true, sourceQuote: nil))
			} else {
				// `key=` with an empty value — keep as a quoted empty
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: "", hadValue: true, sourceQuote: "\""))
			}
		} else {
			attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: "", hadValue: false, sourceQuote: nil))
		}
	}
	return (name, attrs)
}
#endif

/// One attribute's plain spelling, before escaping: the key and the value
/// `serializeAttr` writes as ` key="value"`, with `nil` for the bare form.
///
/// Every pair the typed vocabulary's `parsed()` builds takes `serializeAttr`'s
/// plain branch — `htmlEscape` has already cleared the value of quotes, so the
/// quote-selection branches cannot be reached. This shape is what lets the
/// render walk hand one attribute to `HTMLBuffer` and have the bytes appended
/// directly: the same five pieces, one `String` (`[ParsedAttr]`) fewer.
/// ``ElementAttribute/directAttribute()`` is the only producer, and the parity
/// test pins it against `serializeAttr` case by case.
package struct DirectAttribute: Sendable {
	/// the attribute name; a name that passed the vocabulary's grammar
	/// escapes to itself, so it is written verbatim.
	let key: String
	/// the value BEFORE `htmlEscape`; `nil` is the bare form (`disabled`).
	let value: String?

	package init(key: String, value: String?) {
		self.key = key
		self.value = value
	}
}

#if !hasFeature(Embedded)
/// Serializes one attribute. Quote choice never re-escapes: a value that
/// already carries a literal `"` (possible only when the source used single
/// quotes) either keeps single quotes or is `&quot;`-escaped into double
/// quotes — both semantically identical in the DOM.
///
/// host-only after the C2-C html-string split: the embedded leaf appends the
/// same bytes with ``appendSerializedAttr(_:into:)`` instead.
package func serializeAttr(_ a: ParsedAttr) -> String {
	guard a.hadValue else { return " \(a.key)" }
	let v = a.value
	if v.contains("\"") {
		if !v.contains("'") {
			return " \(a.key)='\(v)'"
		}
		return " \(a.key)=\"\(replacingAllOccurrences(v, of: "\"", with: "&quot;"))\""
	}
	if v.contains("'") {
		return " \(a.key)=\"\(v)\""
	}
	if a.sourceQuote == "'" {
		return " \(a.key)='\(v)'"
	}
	return " \(a.key)=\"\(v)\""
}
#endif

/// Appends one attribute's bytes — exactly the text ``serializeAttr(_:)``
/// returns, appended instead of built.
///
/// this is the one byte-level owner of the quote-choice rules after the C2-C
/// html-string split: it spells every branch `serializeAttr` spells (the plain
/// quoted pair, the single-quoted pair, the `&quot;` rewrite for a value that
/// carries both quote characters, and the bare presence form) without building
/// a `String`. the value is never re-escaped here: `parsed()` escaped it at its
/// own door, and both serializers re-emit it verbatim.
package func appendSerializedAttr(_ a: ParsedAttr, into storage: inout [UInt8]) {
	storage.append(UInt8(ascii: " "))
	storage.append(contentsOf: a.key.utf8)
	guard a.hadValue else { return }
	let value = a.value
	var hasDouble = false
	var hasSingle = false
	for byte in value.utf8 {
		if byte == 0x22 {
			hasDouble = true
		} else if byte == 0x27 {
			hasSingle = true
		}
	}
	storage.append(UInt8(ascii: "="))
	if hasDouble, !hasSingle {
		storage.append(UInt8(ascii: "'"))
		storage.append(contentsOf: value.utf8)
		storage.append(UInt8(ascii: "'"))
		return
	}
	if hasDouble {
		// both quote characters present: double-quote the `&quot;`-escaped value
		storage.append(UInt8(ascii: "\""))
		for byte in value.utf8 {
			if byte == 0x22 {
				storage.append(contentsOf: "&quot;".utf8)
			} else {
				storage.append(byte)
			}
		}
		storage.append(UInt8(ascii: "\""))
		return
	}
	if hasSingle || a.sourceQuote != "'" {
		storage.append(UInt8(ascii: "\""))
		storage.append(contentsOf: value.utf8)
		storage.append(UInt8(ascii: "\""))
		return
	}
	storage.append(UInt8(ascii: "'"))
	storage.append(contentsOf: value.utf8)
	storage.append(UInt8(ascii: "'"))
}

#if !hasFeature(Embedded)
/// Parses an injected attribute string (whitespace-separated `key=value`
/// tokens; values quoted or unquoted). Values are returned verbatim — the
/// emitters escape them, and re-escaping would double-escape entities.
///
/// host-only after the C2-C html-string split: the embedded leaf scans the
/// same text with the byte-level ``scanAttributeBytes(_:)`` instead.
package func parseAttributeString(_ attributes: String) -> [ParsedAttr] {
	var attrs: [ParsedAttr] = []
	var i = attributes.startIndex
	while i < attributes.endIndex {
		while i < attributes.endIndex, attributes[i].isWhitespace { i = attributes.index(after: i) }
		if i >= attributes.endIndex { break }
		let keyStart = i
		while i < attributes.endIndex, !attributes[i].isWhitespace, attributes[i] != "=" {
			i = attributes.index(after: i)
		}
		let keyEnd = i
		guard keyEnd > keyStart else {
			i = attributes.index(after: i)
			continue
		}
		let key = String(attributes[keyStart..<keyEnd])
		if i < attributes.endIndex, attributes[i] == "=" {
			i = attributes.index(after: i)
			if i < attributes.endIndex, attributes[i] == "\"" || attributes[i] == "'" {
				let quote = attributes[i]
				i = attributes.index(after: i)
				let vStart = i
				while i < attributes.endIndex, attributes[i] != quote { i = attributes.index(after: i) }
				let vEnd = i
				if i < attributes.endIndex { i = attributes.index(after: i) }
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: String(attributes[vStart..<vEnd]), hadValue: true, sourceQuote: quote))
			} else if i < attributes.endIndex, !attributes[i].isWhitespace {
				let vStart = i
				while i < attributes.endIndex, !attributes[i].isWhitespace { i = attributes.index(after: i) }
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: String(attributes[vStart..<i]), hadValue: true, sourceQuote: nil))
			} else {
				attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: "", hadValue: true, sourceQuote: "\""))
			}
		} else {
			attrs.append(ParsedAttr(key: key, keyLower: key.lowercased(), value: "", hadValue: false, sourceQuote: nil))
		}
	}
	return attrs
}
#endif

// MARK: - byte-level attribute scanning

/// the ascii bytes an opening tag name can carry: letters, digits and the
/// four punctuation marks `parseOpeningTag` admits.
@inline(__always)
private func isTagNameByte(_ byte: UInt8) -> Bool {
	(byte >= 0x30 && byte <= 0x39)
		|| (byte >= 0x41 && byte <= 0x5a)
		|| (byte >= 0x61 && byte <= 0x7a)
		|| byte == 0x2d || byte == 0x5f || byte == 0x3a || byte == 0x2e
}

/// the utf-8 byte width a lead byte announces: `1` for ascii, `2`–`4` for a
/// multi-byte scalar.
@inline(__always)
private func utf8ScalarWidth(_ lead: UInt8) -> Int {
	if lead < 0xc0 { return 1 }
	if lead < 0xe0 { return 2 }
	if lead < 0xf0 { return 3 }
	return 4
}

/// the width in bytes of the whitespace character at `bytes[index]`, or `0`
/// when the byte does not start one.
///
/// ascii space, tab, newline, vertical tab, form feed and carriage return are
/// the fast path; a non-ascii scalar asks `Character.isWhitespace`, the same
/// predicate the host parser's Character scan uses, so a non-ascii separator
/// splits attributes exactly as the host parser does.
@inline(__always)
private func attributeSpaceWidth(_ bytes: [UInt8], at index: Int) -> Int {
	let byte = bytes[index]
	if byte < 0x80 {
		return byte == 0x20 || (byte >= 0x09 && byte <= 0x0d) ? 1 : 0
	}
	let width = utf8ScalarWidth(byte)
	guard width > 1, index + width <= bytes.count else { return 0 }
	let scalar = String(decoding: bytes[index..<(index + width)], as: UTF8.self)
	return scalar.first?.isWhitespace == true ? width : 0
}

/// the width in bytes of a tag-name character at `bytes[index]`, or `0` when
/// the byte does not start one.
///
/// ascii letters, digits and `-`/`_`/`:`/`.` are the fast path; a non-ascii
/// scalar asks `Character.isLetter`/`isNumber`, the host
/// `parseOpeningTag` predicates.
@inline(__always)
private func tagNameWidth(_ bytes: [UInt8], at index: Int) -> Int {
	let byte = bytes[index]
	if byte < 0x80 {
		return isTagNameByte(byte) ? 1 : 0
	}
	let width = utf8ScalarWidth(byte)
	guard width > 1, index + width <= bytes.count else { return 0 }
	let scalar = String(decoding: bytes[index..<(index + width)], as: UTF8.self)
	guard let first = scalar.first else { return 0 }
	return first.isLetter || first.isNumber ? width : 0
}

/// scans whitespace-separated `key=value` / `key` occurrences from
/// `bytes[start..<end]`, byte-wise — the embedded twin of the host-only
/// ``parseAttributeString(_:)`` with the same key, quote and value rules.
///
/// `stopAtGreaterThan` is `true` for an opening-tag scan, where `>` ends the
/// tag and therefore terminates a key or an unquoted value, and `false` for
/// plain attribute text.
package func scanAttributeBytes(
	_ bytes: [UInt8],
	start: Int,
	end: Int,
	stopAtGreaterThan: Bool
) -> [ParsedAttr] {
	var attrs: [ParsedAttr] = []
	var i = start
	while i < end {
		var space = attributeSpaceWidth(bytes, at: i)
		while space > 0 {
			i += space
			if i >= end { break }
			space = attributeSpaceWidth(bytes, at: i)
		}
		if i >= end { break }
		if stopAtGreaterThan, bytes[i] == UInt8(ascii: ">") { break }
		let keyStart = i
		while i < end {
			if attributeSpaceWidth(bytes, at: i) > 0 { break }
			if bytes[i] == UInt8(ascii: "=") { break }
			if stopAtGreaterThan, bytes[i] == UInt8(ascii: ">") { break }
			i += 1
		}
		let keyEnd = i
		guard keyEnd > keyStart else {
			i += 1
			continue
		}
		let key = String(decoding: bytes[keyStart..<keyEnd], as: UTF8.self)
		if i < end, bytes[i] == UInt8(ascii: "=") {
			i += 1
			if i < end, bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") {
				let quote = bytes[i]
				i += 1
				let valueStart = i
				while i < end, bytes[i] != quote { i += 1 }
				let valueEnd = i
				if i < end { i += 1 }
				attrs.append(ParsedAttr(
					key: key,
					keyLower: key.lowercased(),
					value: String(decoding: bytes[valueStart..<valueEnd], as: UTF8.self),
					hadValue: true,
					sourceQuote: quote == UInt8(ascii: "'") ? "'" : "\""
				))
			} else if i < end, attributeSpaceWidth(bytes, at: i) == 0 {
				let valueStart = i
				while i < end, attributeSpaceWidth(bytes, at: i) == 0 {
					if stopAtGreaterThan, bytes[i] == UInt8(ascii: ">") { break }
					i += 1
				}
				attrs.append(ParsedAttr(
					key: key,
					keyLower: key.lowercased(),
					value: String(decoding: bytes[valueStart..<i], as: UTF8.self),
					hadValue: true,
					sourceQuote: nil
				))
			} else {
				attrs.append(ParsedAttr(
					key: key,
					keyLower: key.lowercased(),
					value: "",
					hadValue: true,
					sourceQuote: "\""
				))
			}
		} else {
			attrs.append(ParsedAttr(
				key: key,
				keyLower: key.lowercased(),
				value: "",
				hadValue: false,
				sourceQuote: nil
			))
		}
	}
	return attrs
}

/// ``scanAttributeBytes(_:start:end:stopAtGreaterThan:)`` over a string's raw
/// utf-8 bytes.
package func scanAttributeBytes(_ text: String) -> [ParsedAttr] {
	let bytes = Array(text.utf8)
	return scanAttributeBytes(bytes, start: 0, end: bytes.count, stopAtGreaterThan: false)
}

/// scans an opening tag (without its terminating `>` / `/>`) into its tag name
/// and attribute occurrences — the embedded twin of the host-only
/// ``parseOpeningTag(_:)``, over raw bytes.
///
/// the first scalar is skipped, whatever it is: `<` for a tag, or the preamble
/// character the legacy string path read as part of the tag. returns `nil` when
/// the tag name is not recognizable.
package func scanOpeningTagBytes(_ tag: [UInt8]) -> (name: [UInt8], attrs: [ParsedAttr])? {
	guard let first = tag.first else { return nil }
	var i = utf8ScalarWidth(first)
	if i > tag.count { i = tag.count }
	guard i < tag.count else { return nil }
	let nameStart = i
	while i < tag.count {
		let width = tagNameWidth(tag, at: i)
		if width == 0 { break }
		i += width
	}
	let nameEnd = i
	guard nameEnd > nameStart else { return nil }
	let name = Array(tag[nameStart..<nameEnd])
	let attrs = scanAttributeBytes(tag, start: i, end: tag.count, stopAtGreaterThan: true)
	return (name, attrs)
}

#if hasFeature(Embedded)
/// trims U+0020/U+0009 from both ends of a style value, byte-wise — the
/// embedded twin of the host-only ``trimmingHTMLWhitespace(_:)``.
private func trimmedStyleValue(_ value: String) -> String {
	let bytes = Array(value.utf8)
	var start = 0
	var end = bytes.count
	while start < end, bytes[start] == 0x20 || bytes[start] == 0x09 { start += 1 }
	while end > start, bytes[end - 1] == 0x20 || bytes[end - 1] == 0x09 { end -= 1 }
	if start == 0, end == bytes.count { return value }
	return String(decoding: bytes[start..<end], as: UTF8.self)
}

/// the merged attribute text for `base` and `incoming`, built byte-wise: scan
/// both with the compact byte scanner, fold through the kept
/// ``mergeAttributes(base:incoming:)``, and append each attribute with
/// ``appendSerializedAttr(_:into:)``.
package func mergedAttributeTextBytes(base: String, incoming: String) -> String {
	let merged = mergeAttributes(
		base: scanAttributeBytes(base),
		incoming: scanAttributeBytes(incoming)
	)
	return serializedAttributeText(merged)
}

/// one attribute list's serialized text — exactly what joining `serializeAttr`'s
/// output would produce, built byte-wise with ``appendSerializedAttr(_:into:)``.
package func serializedAttributeText(_ attributes: [ParsedAttr]) -> String {
	var bytes: [UInt8] = []
	for attribute in attributes {
		appendSerializedAttr(attribute, into: &bytes)
	}
	return String(decoding: bytes, as: UTF8.self)
}
#endif

/// Joins a new style declaration onto an existing style value, inserting the
/// `; ` separator when the existing value is non-empty and lacks one.
/// (CSS drops a declaration when two run together without a separator, so
/// the join is what keeps both halves of a merged style alive.)
package func appendStyleDeclaration(existing: String, declaration: String) -> String {
#if hasFeature(Embedded)
	let e = trimmedStyleValue(existing)
	let d = trimmedStyleValue(declaration)
#else
	let e = trimmingHTMLWhitespace(existing)
	let d = trimmingHTMLWhitespace(declaration)
#endif
	if d.isEmpty { return existing }
	if e.isEmpty { return d }
	if e.hasSuffix(";") { return e + " " + d }
	return e + "; " + d
}

/// Joins an incoming class list onto an existing one, space-separated, without
/// repeating a name the existing list already has.
///
/// the join is what makes `.class("mine")` *add* to a component's own classes
/// instead of erasing them. skipping repeats is what keeps `.class("x")`
/// written twice from emitting `x x`: the browser would not care, but a
/// duplicate in the markup is a fact a reader has to reason about.
package func appendClassList(existing: String, incoming: String) -> String {
	let separators: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
	var names = existing.split(whereSeparator: separators).map(String.init)
	// a linear membership scan: a class list is a handful of names, and a
	// `Set<String>` pulls String hashing (and its unicode normalization path)
	// into every island that ever merges a duplicate class.
	for name in incoming.split(whereSeparator: separators).map(String.init) where !names.contains(name) {
		names.append(name)
	}
	return names.joined(separator: " ")
}

/// Merge `incoming` attribute occurrences into `base`, by the rules html and
/// the browser agree on:
///
/// - a key that already exists keeps its first source position;
/// - a *duplicated* `style` appends its declarations to the first occurrence,
///   a duplicated `class` appends its names (skipping ones already present),
///   and any other duplicated key keeps the first value (the browser drops the
///   rest, so shipping them would be a dead attribute);
/// - an incoming `style` appends its declarations (the chained-style case), and
///   an incoming `class` appends its names — the 2.0 rule, so a caller's
///   `.class(…)` adds to a component's own classes instead of replacing them;
/// - any other incoming key REPLACES the first occurrence — a later value is
///   the newer intent;
/// - a key that does not exist yet is appended.
///
/// `base` is `consuming`: the array is about to become the result, so taking
/// it by value lets the first `var merged = base` move it instead of bumping a
/// copy-on-write reference the caller usually drops immediately anyway. every
/// call site passes a freshly built bag, never a value it reads again.
package func mergeAttributes(base: consuming [ParsedAttr], incoming: [ParsedAttr]) -> [ParsedAttr] {
	// a small bag matches by linear scan: the merge runs once per element, and
	// a `[String: Int]` index costs a heap allocation (and a rebuild after
	// compaction) to answer a question eight string comparisons answer. the
	// rules and the order are the same — `mergeSmallBag` is this function with
	// the index replaced by a scan.
#if hasFeature(Embedded)
	// embedded islands always take the scan: the `[String: Int]` index below is
	// a heap allocation plus a String hash probe per key (String hashing walks
	// the unicode normalization tables), and an island element carries a
	// handful of attributes at most. the rules and order are identical.
	return mergeSmallBag(base: base, incoming: incoming)
#else
	if base.count <= smallAttributeBagLimit, incoming.count <= smallAttributeBagLimit {
		return mergeSmallBag(base: base, incoming: incoming)
	}

	var merged = base
	var firstIndex: [String: Int] = [:]
	for (idx, a) in merged.enumerated() where firstIndex[a.keyLower] == nil {
		firstIndex[a.keyLower] = idx
	}

	// fold pre-existing duplicate occurrences into their first sibling
	for idx in merged.indices {
		let a = merged[idx]
		guard let first = firstIndex[a.keyLower], first != idx else { continue }
		if a.hadValue, !a.value.isEmpty, a.keyLower == "style" {
			merged[first].value = appendStyleDeclaration(existing: merged[first].value, declaration: a.value)
		} else if a.hadValue, !a.value.isEmpty, a.keyLower == "class" {
			merged[first].value = appendClassList(existing: merged[first].value, incoming: a.value)
		}
		merged[idx] = ParsedAttr(key: "\0", keyLower: a.keyLower, value: "", hadValue: false, sourceQuote: nil) // tombstone
	}
	merged = merged.filter { $0.key != "\0" }

	// rebuild the index before using it: it above holds positions in the
	// PRE-filter array, and compaction shifts every position after the first
	// dropped duplicate — which is what made a target key whose first
	// occurrence followed a tombstone index past the end (the regression fixed
	// in commit 91a21d9). after filtering, each key occurs exactly once.
	firstIndex.removeAll(keepingCapacity: true)
	for (idx, a) in merged.enumerated() {
		firstIndex[a.keyLower] = idx
	}

	// apply incoming attributes: merge into an existing first-occurrence or append
	for inc in incoming {
		if let first = firstIndex[inc.keyLower] {
			if inc.hadValue, !inc.value.isEmpty {
				if inc.keyLower == "style" {
					merged[first].value = appendStyleDeclaration(existing: merged[first].value, declaration: inc.value)
				} else if inc.keyLower == "class" {
					// class merges: a component's own classes survive a caller's added ones
					merged[first].value = appendClassList(existing: merged[first].value, incoming: inc.value)
				} else {
					merged[first] = inc // the newer value replaces the older
				}
			} else if inc.keyLower == "style" {
				// empty incoming style: leave the existing value untouched
			} else {
				merged[first] = inc // explicit empty / boolean intent
			}
		} else {
			firstIndex[inc.keyLower] = merged.count
			merged.append(inc)
		}
	}
	return merged
#endif
}

/// the largest bag `mergeAttributes` merges by linear scan.
///
/// eight is measured, not guessed: the attribute bags this framework builds are
/// one `style`/`class`/`id` entry per layer, and a showcase element carries a
/// handful at most. a scan of eight keys is cheaper than the dictionary's first
/// insert, and a bag that large still costs only 64 comparisons.
private let smallAttributeBagLimit = 8

/// `mergeAttributes` for small bags: the same rules in the same order, with the
/// `[String: Int]` key index replaced by a scan over at most sixteen entries.
///
/// a duplicate folds into its first sibling and then leaves the array, which is
/// what the tombstone-and-filter dance does in the large path — same positions,
/// same order, no allocation. `base` is consumed for the same reason
/// ``mergeAttributes(base:incoming:)`` consumes it.
///
/// `package` so the host tests can hold the scan to the large-bag index path
/// on bags past `smallAttributeBagLimit` (the embedded large path is this
/// function).
package func mergeSmallBag(base: consuming [ParsedAttr], incoming: [ParsedAttr]) -> [ParsedAttr] {
	var merged = base

	// fold pre-existing duplicate occurrences into their first sibling
	var cursor = 1
	while cursor < merged.count {
		let attribute = merged[cursor]
		var first = 0
		while first < cursor, merged[first].keyLower != attribute.keyLower { first += 1 }
		guard first < cursor else {
			cursor += 1
			continue
		}
		if attribute.hadValue, !attribute.value.isEmpty, attribute.keyLower == "style" {
			merged[first].value = appendStyleDeclaration(existing: merged[first].value, declaration: attribute.value)
		} else if attribute.hadValue, !attribute.value.isEmpty, attribute.keyLower == "class" {
			merged[first].value = appendClassList(existing: merged[first].value, incoming: attribute.value)
		}
		// any other duplicate is dropped: the browser keeps the first value, so
		// shipping the rest would be a dead attribute
		merged.remove(at: cursor)
	}

	// apply incoming attributes: merge into an existing first-occurrence or append
	for attribute in incoming {
		var first = 0
		while first < merged.count, merged[first].keyLower != attribute.keyLower { first += 1 }
		guard first < merged.count else {
			merged.append(attribute)
			continue
		}
		if attribute.hadValue, !attribute.value.isEmpty {
			if attribute.keyLower == "style" {
				merged[first].value = appendStyleDeclaration(existing: merged[first].value, declaration: attribute.value)
			} else if attribute.keyLower == "class" {
				// class merges: a component's own classes survive a caller's added ones
				merged[first].value = appendClassList(existing: merged[first].value, incoming: attribute.value)
			} else {
				merged[first] = attribute // the newer value replaces the older
			}
		} else if attribute.keyLower == "style" {
			// empty incoming style: leave the existing value untouched
		} else {
			merged[first] = attribute // explicit empty / boolean intent
		}
	}
	return merged
}

#if !hasFeature(Embedded)
/// Merge `incoming` attribute text into a tag's own `base` attribute text, and
/// serialize the result. every attribute is preceded by a space, so a caller
/// writes `"<div" + mergedAttributeText(base: existing, incoming: added) + ">"`.
///
/// this is the whole reason the machinery lives in the shared leaf: the render
/// buffer merges at open-tag time instead of re-parsing rendered html.
///
/// host-only after the C2-C html-string split: the embedded leaf builds the
/// same text with ``mergedAttributeTextBytes(base:incoming:)``.
package func mergedAttributeText(base: String, incoming: String) -> String {
	var out = ""
	for a in mergeAttributes(base: parseAttributeString(base), incoming: parseAttributeString(incoming)) {
		out += serializeAttr(a)
	}
	return out
}
#endif