// MARK: - the island envelope scanner
//
// the island doors read a handful of flat, known-key, ascii json objects: the
// string mount (input/width/region), the outer render envelope (name/args/
// region), the typed mount wrapper (frame/width) and the dispatch frame
// (region/action/value). the general `JSONValue`/`JSONParser` pair builds a
// `[String: JSONValue]` tree for any document; on the island path that tree
// costs string-keyed dictionaries, sorted keys and canonical string comparison,
// and it drags the unicode normalization tables into every island link.
//
// this scanner reads the same documents byte-first: it validates the whole
// document with the grammar `JSONParser` accepts (same escapes, number shape,
// literals, nesting bound and trailing-byte rule), keeps only the known
// top-level fields, and slices nested values raw so a mount payload is never
// rebuilt as a tree. the string writer beside it spells the dispatch frame in
// the same sorted-key compact bytes `JSONValue.serialize()` writes.
//
// `package`, not `public`: the island doors in this package share it — the
// frozen public surface does not grow.

package enum IslandEnvelopeScanner {
	// MARK: - the decoded shapes

	/// the string mount's fields: `{"input": …, "width": …, "region": …}`.
	package struct Mount: Sendable, Equatable {
		package let input: String
		package let width: Int?
		package let region: String

		package init(input: String, width: Int?, region: String) {
			self.input = input
			self.width = width
			self.region = region
		}
	}

	/// the dispatch frame's fields: `{"region": …, "action": …, "value": …}`.
	package struct Dispatch: Sendable, Equatable {
		package let region: String
		package let action: String
		package let value: String?

		package init(region: String, action: String, value: String?) {
			self.region = region
			self.action = action
			self.value = value
		}
	}

	// MARK: - the doors

	/// decode a string island's mount args; `nil` when the document is not a
	/// valid json object (the caller then applies its own empty fallback).
	///
	/// a width that arrives as a quoted number is accepted too: the engine
	/// writes a number, but a hand-rolled args attribute need not. an absurd
	/// number (not representable as `Int`) decodes as no width, never a trap.
	package static func stringMount(_ argsJSON: String) -> Mount? {
		guard let fields = fields(in: argsJSON) else { return nil }
		return Mount(input: fields.input ?? "", width: fields.width, region: fields.region ?? "")
	}

	/// the measured width out of a mount args object, or `nil` when the payload
	/// is not a valid json object or carries no usable width.
	package static func width(_ argsJSON: String) -> Int? {
		fields(in: argsJSON)?.width
	}

	/// the outer render envelope's routing name (`{name, args, region}`), or
	/// `""` when the document is not a valid json object or names none.
	///
	/// the bundle runtime routes a render envelope by this key: the
	/// single-island doors ignore it, and `renderArgs` still unwraps the
	/// envelope's `args` member the way they always have.
	package static func envelopeName(_ json: String) -> String {
		fields(in: json)?.name ?? ""
	}

	/// the mount envelope's region id, or `""` when it names none (or the
	/// document is not a valid json object).
	package static func region(_ argsJSON: String) -> String {
		fields(in: argsJSON)?.region ?? ""
	}

	/// decode the dispatch frame `{"region": …, "action": …, "value": …}`;
	/// `nil` when it is not a dispatch frame.
	///
	/// all-or-nothing, exactly as `IslandDispatchRequest` documents: an action
	/// must be a non-empty string, a value that is present must be a string,
	/// and anything after the object is a refusal. a non-string region is not
	/// a refusal — it decodes as the default region, as the parsed-dictionary
	/// door always did.
	package static func dispatch(_ json: String) -> Dispatch? {
		guard let fields = fields(in: json),
		      let action = fields.action, !action.isEmpty,
		      !fields.valuePresent || fields.valueIsString else { return nil }
		return Dispatch(region: fields.region ?? "", action: action, value: fields.value)
	}

	/// the typed mount wrapper (frame + width): the armored frame string plus
	/// the engine-measured width when it is a number in `(0, 1_000_000)`.
	/// `nil` when the document is not a valid json object or carries no string
	/// `frame`.
	package static func typedMount(_ argsJSON: String) -> (frame: String, width: Int?)? {
		guard let fields = fields(in: argsJSON), let frame = fields.frame else { return nil }
		var measured: Int?
		if let number = fields.measured, number > 0, number < 1_000_000 {
			measured = integer(number)
		}
		return (frame, measured)
	}

	/// the args payload a renderer receives from the outer envelope
	/// `{name, args, region}`.
	///
	/// a valid envelope with an `args` member yields that member's raw bytes;
	/// an *interactive* island additionally has the envelope's region folded
	/// into an object `args` (the engine keys a region's state by the id it
	/// minted, and that id rides beside `args`). anything else — no `args`,
	/// not an object, not valid json — hands the whole document through, the
	/// same degrade the parsed door always applied.
	package static func renderArgs(_ envelope: String, interactive: Bool) -> String {
		var scanner = Scanner(envelope)
		guard let fields = scanner.scanFields(), scanner.finish() else { return envelope }
		guard fields.hasArgs else { return envelope }
		if interactive, fields.argsKind == .object, let region = fields.region,
		   let spliced = scanner.spliceRegion(into: fields.argsRange, region: region) {
			return spliced
		}
		return scanner.text(of: fields.argsRange)
	}

	/// the dispatch frame's json — the same object the engine writes, spelled
	/// deterministically: sorted keys (`action`, `region`, `value`), compact,
	/// an absent region or value omitted, escaped exactly as
	/// `JSONValue.escapeString` escapes.
	package static func dispatchJSON(region: String, action: String, value: String?) -> String {
		let actionBytes = Array(action.utf8)
		let regionBytes = Array(region.utf8)
		let valueBytes: [UInt8] = value.map { Array($0.utf8) } ?? []
		var size = 13 + actionBytes.count * 6
		if !region.isEmpty { size += 12 + regionBytes.count * 6 }
		if value != nil { size += 11 + valueBytes.count * 6 }
		var out = [UInt8](repeating: 0, count: size)
		var n = 1
		out[0] = 0x7B
		write("\"action\":", into: &out, at: &n)
		writeQuoted(actionBytes, into: &out, at: &n)
		if !region.isEmpty {
			out[n] = 0x2C
			n += 1
			write("\"region\":", into: &out, at: &n)
			writeQuoted(regionBytes, into: &out, at: &n)
		}
		if value != nil {
			out[n] = 0x2C
			n += 1
			write("\"value\":", into: &out, at: &n)
			writeQuoted(valueBytes, into: &out, at: &n)
		}
		out[n] = 0x7D
		n += 1
		out.removeLast(out.count - n)
		return String(decoding: out, as: UTF8.self)
	}

	// MARK: - helpers

	/// scan a whole document into its known top-level fields; `nil` when the
	/// document is not a valid json object or carries trailing bytes.
	private static func fields(in json: String) -> Fields? {
		var scanner = Scanner(json)
		guard let fields = scanner.scanFields(), scanner.finish() else { return nil }
		return fields
	}

	/// a quoted width: the ascii integer `Int(String)` parses (optional sign,
	/// ascii digits, no whitespace), parsed here so the scanner does not inline
	/// the stdlib integer parser into every island.
	static func quotedInt(_ text: String) -> Int? {
		let bytes = Array(text.utf8)
		guard !bytes.isEmpty else { return nil }
		var i = 0
		var negative = false
		if bytes[0] == 0x2D {
			negative = true
			i = 1
		} else if bytes[0] == 0x2B {
			i = 1
		}
		guard i < bytes.count else { return nil }
		let limit: UInt = negative ? UInt(bitPattern: Int.min) : UInt(bitPattern: Int.max)
		var magnitude: UInt = 0
		while i < bytes.count {
			let byte = bytes[i]
			guard byte >= 0x30, byte <= 0x39 else { return nil }
			let digit = UInt(byte - 0x30)
			guard magnitude <= (limit - digit) / 10 else { return nil }
			magnitude = magnitude * 10 + digit
			i += 1
		}
		if negative {
			return magnitude == UInt(bitPattern: Int.min) ? Int.min : -Int(magnitude)
		}
		return magnitude <= UInt(Int.max) ? Int(magnitude) : nil
	}

	/// a finite `Double` as `Int`, truncating toward zero and yielding `nil`
	/// instead of trapping when the value is not representable.
	static func integer(_ value: Double) -> Int? {
		guard value.isFinite else { return nil }
		return Int(exactly: value.rounded(.towardZero))
	}

	/// byte equality between a decoded key and an ascii literal.
	static func matches(_ key: [UInt8], _ literal: StaticString) -> Bool {
		let count = literal.utf8CodeUnitCount
		guard key.count == count else { return false }
		let start = literal.utf8Start
		for offset in 0..<count where key[offset] != start[offset] { return false }
		return true
	}

	/// the known top-level key a decoded key bytes spell, or `0` for an
	/// unknown key: `1` input, `2` region, `3` width, `4` action, `5` value,
	/// `6` frame, `7` args, `8` name.
	static func keyID(_ key: [UInt8]) -> Int {
		if matches(key, "input") { return 1 }
		if matches(key, "region") { return 2 }
		if matches(key, "width") { return 3 }
		if matches(key, "action") { return 4 }
		if matches(key, "value") { return 5 }
		if matches(key, "frame") { return 6 }
		if matches(key, "args") { return 7 }
		if matches(key, "name") { return 8 }
		return 0
	}

	// MARK: - the string writer

	/// write one json string literal (quotes included) into `out` at `cursor`:
	/// `"`, `\`, the short control escapes, and `\u00xx` (lowercase hex) for
	/// the rest of `0x00...0x1F`; every other utf-8 byte passes through raw,
	/// matching `JSONValue.writeJSONStringBody`. `out` must have room for
	/// `source.count * 6 + 2` bytes.
	static func writeQuoted(_ source: [UInt8], into out: inout [UInt8], at cursor: inout Int) {
		out[cursor] = 0x22
		cursor += 1
		for byte in source {
			if byte == 0x22 {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x22
				cursor += 2
			} else if byte == 0x5C {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x5C
				cursor += 2
			} else if byte == 0x08 {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x62
				cursor += 2
			} else if byte == 0x0C {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x66
				cursor += 2
			} else if byte == 0x0A {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x6E
				cursor += 2
			} else if byte == 0x0D {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x72
				cursor += 2
			} else if byte == 0x09 {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x74
				cursor += 2
			} else if byte < 0x20 {
				out[cursor] = 0x5C
				out[cursor + 1] = 0x75
				out[cursor + 2] = 0x30
				out[cursor + 3] = 0x30
				out[cursor + 4] = hexDigitChar(byte >> 4)
				out[cursor + 5] = hexDigitChar(byte & 0x0F)
				cursor += 6
			} else {
				out[cursor] = byte
				cursor += 1
			}
		}
		out[cursor] = 0x22
		cursor += 1
	}

	/// copy an ascii literal into `out` at `cursor`.
	static func write(_ literal: StaticString, into out: inout [UInt8], at cursor: inout Int) {
		let count = literal.utf8CodeUnitCount
		let start = literal.utf8Start
		for offset in 0..<count {
			out[cursor + offset] = start[offset]
		}
		cursor += count
	}

	/// copy a byte range of `source` into `out` at `cursor`.
	static func copy(_ source: [UInt8], from start: Int, to end: Int, into out: inout [UInt8], at cursor: inout Int) {
		var i = start
		while i < end {
			out[cursor] = source[i]
			cursor += 1
			i += 1
		}
	}

	/// one lowercase hex digit.
	static func hexDigitChar(_ nibble: UInt8) -> UInt8 {
		nibble < 10 ? 0x30 + nibble : 0x61 + (nibble - 10)
	}
}

// MARK: - the known top-level fields

private enum ValueKind {
	case string
	case number
	case object
	case array
	case other
}

/// the fields the island doors read, last-write-wins as a parsed dictionary
/// keeps the last duplicate key. a field whose last occurrence is the wrong
/// json kind stays `nil` (or clears a previous value).
private struct Fields {
	var input: String?
	var width: Int?
	var measured: Double?
	var region: String?
	var action: String?
	var value: String?
	var valuePresent = false
	var valueIsString = false
	var frame: String?
	var hasArgs = false
	var argsKind: ValueKind = .other
	var argsRange: Range<Int> = 0..<0
	var name: String?
}

// MARK: - the byte scanner

private struct Scanner {
	let bytes: [UInt8]
	var index: Int

	init(_ text: String) {
		self.bytes = Array(text.utf8)
		self.index = 0
	}

	init(bytes: [UInt8], index: Int) {
		self.bytes = bytes
		self.index = index
	}

	/// the same nesting bound `JSONParser` enforces.
	static let maxNestingDepth = 128

	// MARK: cursors

	mutating func skipWhitespace() {
		while index < bytes.count {
			switch bytes[index] {
			case 0x20, 0x09, 0x0A, 0x0D:
				index += 1
			default:
				return
			}
		}
	}

	mutating func finish() -> Bool {
		skipWhitespace()
		return index == bytes.count
	}

	// MARK: the top-level object

	mutating func scanFields() -> Fields? {
		skipWhitespace()
		guard index < bytes.count, bytes[index] == 0x7B else { return nil }
		index += 1
		var fields = Fields()
		skipWhitespace()
		if index < bytes.count, bytes[index] == 0x7D {
			index += 1
			return fields
		}
		while true {
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x22 else { return nil }
			guard let keyRange = scanStringRange(),
			      let key = Scanner.decodeStringBytes(bytes, keyRange) else { return nil }
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x3A else { return nil }
			index += 1
			guard let value = scanValue(depth: 1) else { return nil }
			apply(key: key, kind: value.kind, range: value.range, to: &fields)
			skipWhitespace()
			guard index < bytes.count else { return nil }
			let separator = bytes[index]
			index += 1
			if separator == 0x7D { return fields }
			guard separator == 0x2C else { return nil }
		}
	}

	/// fold one top-level member into `fields`; an unknown key is ignored.
	func apply(key: [UInt8], kind: ValueKind, range: Range<Int>, to fields: inout Fields) {
		switch IslandEnvelopeScanner.keyID(key) {
		case 1:
			fields.input = stringValue(kind, range)
		case 2:
			fields.region = stringValue(kind, range)
		case 3:
			fields.width = nil
			fields.measured = nil
			if kind == .number, let number = number(in: range) {
				fields.width = IslandEnvelopeScanner.integer(number)
				fields.measured = number
			} else if kind == .string, let text = string(in: range) {
				fields.width = IslandEnvelopeScanner.quotedInt(text)
			}
		case 4:
			fields.action = stringValue(kind, range)
		case 5:
			fields.valuePresent = true
			fields.valueIsString = kind == .string
			fields.value = stringValue(kind, range)
		case 6:
			fields.frame = stringValue(kind, range)
		case 7:
			fields.hasArgs = true
			fields.argsKind = kind
			fields.argsRange = range
		case 8:
			fields.name = stringValue(kind, range)
		default:
			break
		}
	}

	func stringValue(_ kind: ValueKind, _ range: Range<Int>) -> String? {
		kind == .string ? string(in: range) : nil
	}

	// MARK: values

	mutating func scanValue(depth: Int) -> (kind: ValueKind, range: Range<Int>)? {
		skipWhitespace()
		guard index < bytes.count else { return nil }
		let start = index
		switch bytes[index] {
		case 0x22:
			guard let range = scanStringRange() else { return nil }
			return (.string, range)
		case 0x7B:
			guard skipObjectBody(depth: depth + 1) else { return nil }
			return (.object, start..<index)
		case 0x5B:
			guard skipArrayBody(depth: depth + 1) else { return nil }
			return (.array, start..<index)
		case 0x74:
			guard scanLiteral("true") else { return nil }
			return (.other, start..<index)
		case 0x66:
			guard scanLiteral("false") else { return nil }
			return (.other, start..<index)
		case 0x6E:
			guard scanLiteral("null") else { return nil }
			return (.other, start..<index)
		case 0x2D, 0x30...0x39:
			guard let range = scanNumberRange() else { return nil }
			return (.number, range)
		default:
			return nil
		}
	}

	mutating func skipObjectBody(depth: Int) -> Bool {
		guard depth <= Self.maxNestingDepth else { return false }
		guard index < bytes.count, bytes[index] == 0x7B else { return false }
		index += 1
		skipWhitespace()
		if index < bytes.count, bytes[index] == 0x7D {
			index += 1
			return true
		}
		while true {
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x22, scanStringRange() != nil else { return false }
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x3A else { return false }
			index += 1
			guard scanValue(depth: depth) != nil else { return false }
			skipWhitespace()
			guard index < bytes.count else { return false }
			let separator = bytes[index]
			index += 1
			if separator == 0x7D { return true }
			guard separator == 0x2C else { return false }
		}
	}

	mutating func skipArrayBody(depth: Int) -> Bool {
		guard depth <= Self.maxNestingDepth else { return false }
		guard index < bytes.count, bytes[index] == 0x5B else { return false }
		index += 1
		skipWhitespace()
		if index < bytes.count, bytes[index] == 0x5D {
			index += 1
			return true
		}
		while true {
			guard scanValue(depth: depth) != nil else { return false }
			skipWhitespace()
			guard index < bytes.count else { return false }
			let separator = bytes[index]
			index += 1
			if separator == 0x5D { return true }
			guard separator == 0x2C else { return false }
		}
	}

	// MARK: scalars

	mutating func scanLiteral(_ literal: StaticString) -> Bool {
		let count = literal.utf8CodeUnitCount
		guard index + count <= bytes.count else { return false }
		let start = literal.utf8Start
		for offset in 0..<count where bytes[index + offset] != start[offset] { return false }
		index += count
		return true
	}

	/// validate one string starting at its opening quote; returns the range
	/// including both quotes.
	mutating func scanStringRange() -> Range<Int>? {
		guard index < bytes.count, bytes[index] == 0x22 else { return nil }
		let start = index
		index += 1
		while index < bytes.count {
			let byte = bytes[index]
			if byte == 0x22 {
				index += 1
				return start..<index
			}
			if byte == 0x5C {
				index += 1
				guard index < bytes.count else { return nil }
				switch bytes[index] {
				case 0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74:
					index += 1
				case 0x75:
					index += 1
					guard let first = scanHex4() else { return nil }
					if first >= 0xD800, first <= 0xDBFF {
						guard index + 1 < bytes.count,
						      bytes[index] == 0x5C, bytes[index + 1] == 0x75 else { return nil }
						index += 2
						guard let second = scanHex4(), second >= 0xDC00, second <= 0xDFFF else { return nil }
					} else if first >= 0xDC00, first <= 0xDFFF {
						return nil
					}
				default:
					return nil
				}
			} else if byte < 0x20 {
				return nil
			} else {
				index += 1
			}
		}
		return nil
	}

	mutating func scanHex4() -> UInt32? {
		var value: UInt32 = 0
		for _ in 0..<4 {
			guard index < bytes.count, let digit = Scanner.hexDigit(bytes[index]) else { return nil }
			value = (value << 4) | digit
			index += 1
		}
		return value
	}

	/// validate one number with `JSONParser`'s grammar and require a finite
	/// `Double`, exactly as its `parseNumber` does.
	mutating func scanNumberRange() -> Range<Int>? {
		let start = index
		if index < bytes.count, bytes[index] == 0x2D { index += 1 }
		while index < bytes.count, Scanner.isDigit(bytes[index]) { index += 1 }
		if index < bytes.count, bytes[index] == 0x2E {
			index += 1
			guard index < bytes.count, Scanner.isDigit(bytes[index]) else { return nil }
			while index < bytes.count, Scanner.isDigit(bytes[index]) { index += 1 }
		}
		if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
			index += 1
			if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
			guard index < bytes.count, Scanner.isDigit(bytes[index]) else { return nil }
			while index < bytes.count, Scanner.isDigit(bytes[index]) { index += 1 }
		}
		let token = String(decoding: bytes[start..<index], as: UTF8.self)
		guard let value = Double(token), value.isFinite else { return nil }
		return start..<index
	}

	// MARK: reading validated values

	func text(of range: Range<Int>) -> String {
		String(decoding: bytes[range], as: UTF8.self)
	}

	func string(in range: Range<Int>) -> String? {
		guard let decoded = Scanner.decodeStringBytes(bytes, range) else { return nil }
		return String(decoding: decoded, as: UTF8.self)
	}

	func number(in range: Range<Int>) -> Double? {
		let token = String(decoding: bytes[range], as: UTF8.self)
		guard let value = Double(token), value.isFinite else { return nil }
		return value
	}

	// MARK: splicing

	/// rebuild an object range with the envelope's region folded in: every
	/// member except any existing `region` is kept raw and in order, and one
	/// escaped `"region"` is appended. the range came from a validated value.
	mutating func spliceRegion(into range: Range<Int>, region: String) -> String? {
		let regionBytes = Array(region.utf8)
		index = range.lowerBound
		guard index < bytes.count, bytes[index] == 0x7B else { return nil }
		index += 1
		var out = [UInt8](repeating: 0, count: range.count + regionBytes.count * 6 + 24)
		var n = 1
		out[0] = 0x7B
		var first = true
		skipWhitespace()
		if index < bytes.count, bytes[index] == 0x7D {
			index += 1
		} else {
			while true {
				skipWhitespace()
				guard index < bytes.count, bytes[index] == 0x22 else { return nil }
				let keyStart = index
				guard let keyRange = scanStringRange() else { return nil }
				guard let key = Scanner.decodeStringBytes(bytes, keyRange) else { return nil }
				skipWhitespace()
				guard index < bytes.count, bytes[index] == 0x3A else { return nil }
				index += 1
				guard let value = scanValue(depth: 2) else { return nil }
				if !IslandEnvelopeScanner.matches(key, "region") {
					if !first {
						out[n] = 0x2C
						n += 1
					}
					first = false
					IslandEnvelopeScanner.copy(bytes, from: keyStart, to: value.range.upperBound, into: &out, at: &n)
				}
				skipWhitespace()
				guard index < bytes.count else { return nil }
				let separator = bytes[index]
				index += 1
				if separator == 0x7D { break }
				guard separator == 0x2C else { return nil }
			}
		}
		if !first {
			out[n] = 0x2C
			n += 1
		}
		IslandEnvelopeScanner.write("\"region\":", into: &out, at: &n)
		IslandEnvelopeScanner.writeQuoted(regionBytes, into: &out, at: &n)
		out[n] = 0x7D
		n += 1
		out.removeLast(out.count - n)
		return String(decoding: out, as: UTF8.self)
	}

	// MARK: decoding

	static func isDigit(_ byte: UInt8) -> Bool {
		byte >= 0x30 && byte <= 0x39
	}

	static func hexDigit(_ byte: UInt8) -> UInt32? {
		switch byte {
		case 0x30...0x39: return UInt32(byte - 0x30)
		case 0x61...0x66: return UInt32(byte - 0x61 + 10)
		case 0x41...0x46: return UInt32(byte - 0x41 + 10)
		default: return nil
		}
	}

	/// decode a validated string range (quotes included) to utf-8 bytes,
	/// applying the same escape table `JSONParser.parseString` applies.
	static func decodeStringBytes(_ bytes: [UInt8], _ range: Range<Int>) -> [UInt8]? {
		guard range.count >= 2 else { return nil }
		let start = range.lowerBound + 1
		let end = range.upperBound - 1
		var out = [UInt8](repeating: 0, count: end - start)
		var n = 0
		var i = start
		while i < end {
			let byte = bytes[i]
			if byte != 0x5C {
				out[n] = byte
				n += 1
				i += 1
				continue
			}
			i += 1
			guard i < end else { return nil }
			switch bytes[i] {
			case 0x22: out[n] = 0x22; n += 1; i += 1
			case 0x5C: out[n] = 0x5C; n += 1; i += 1
			case 0x2F: out[n] = 0x2F; n += 1; i += 1
			case 0x62: out[n] = 0x08; n += 1; i += 1
			case 0x66: out[n] = 0x0C; n += 1; i += 1
			case 0x6E: out[n] = 0x0A; n += 1; i += 1
			case 0x72: out[n] = 0x0D; n += 1; i += 1
			case 0x74: out[n] = 0x09; n += 1; i += 1
			case 0x75:
				i += 1
				guard let first = decodeHex4(bytes, &i, end) else { return nil }
				var scalar = first
				if first >= 0xD800, first <= 0xDBFF {
					guard i + 1 < end, bytes[i] == 0x5C, bytes[i + 1] == 0x75 else { return nil }
					i += 2
					guard let second = decodeHex4(bytes, &i, end),
					      second >= 0xDC00, second <= 0xDFFF else { return nil }
					scalar = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
				} else if first >= 0xDC00, first <= 0xDFFF {
					return nil
				}
				writeScalar(scalar, into: &out, at: &n)
			default:
				return nil
			}
		}
		out.removeLast(out.count - n)
		return out
	}

	static func decodeHex4(_ bytes: [UInt8], _ i: inout Int, _ end: Int) -> UInt32? {
		guard i + 4 <= end else { return nil }
		var value: UInt32 = 0
		for _ in 0..<4 {
			guard let digit = hexDigit(bytes[i]) else { return nil }
			value = (value << 4) | digit
			i += 1
		}
		return value
	}

	/// write one scalar's utf-8 bytes at `cursor`; a surrogate or out-of-range
	/// value is never produced by the validated decoder.
	static func writeScalar(_ scalar: UInt32, into out: inout [UInt8], at cursor: inout Int) {
		guard scalar <= 0x10FFFF, !(scalar >= 0xD800 && scalar <= 0xDFFF) else { return }
		if scalar < 0x80 {
			out[cursor] = UInt8(scalar)
			cursor += 1
		} else if scalar < 0x800 {
			out[cursor] = UInt8(0xC0 | (scalar >> 6))
			out[cursor + 1] = UInt8(0x80 | (scalar & 0x3F))
			cursor += 2
		} else if scalar < 0x10000 {
			out[cursor] = UInt8(0xE0 | (scalar >> 12))
			out[cursor + 1] = UInt8(0x80 | ((scalar >> 6) & 0x3F))
			out[cursor + 2] = UInt8(0x80 | (scalar & 0x3F))
			cursor += 3
		} else {
			out[cursor] = UInt8(0xF0 | (scalar >> 18))
			out[cursor + 1] = UInt8(0x80 | ((scalar >> 12) & 0x3F))
			out[cursor + 2] = UInt8(0x80 | ((scalar >> 6) & 0x3F))
			out[cursor + 3] = UInt8(0x80 | (scalar & 0x3F))
			cursor += 4
		}
	}
}
