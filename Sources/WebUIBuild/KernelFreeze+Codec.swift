import Foundation

extension KernelFreeze {
	// MARK: - parse

	static let manifestKeys: Set<String> = [
		"schema", "state", "kernelVersion", "minifierVersion", "minifierSha256",
		"files", "routes", "aggregate",
	]
	static let rowKeys: Set<String> = [
		"path", "role", "frozen", "sourceSha256", "servedSha256",
		"sourceBytes", "servedBytes", "gzipBytes", "brotliBytes", "exports",
	]
	static let aggregateKeys: Set<String> = [
		"servedBytes", "gzipBytes", "brotliBytes",
		"ceilingBytes", "ceilingGzipBytes", "ceilingBrotliBytes",
	]

	/// parse manifest text into the model. structural only — unknown keys, wrong types,
	/// missing keys and an unsupported schema fail here; duplicates, versions, exports,
	/// canonical form and everything on disk are `verify`'s checks.
	public static func parse(_ text: String) throws -> Manifest {
		var parser = JSONParser(text)
		let root = try parser.parse()
		guard case .object(let object) = root else {
			throw Failure.malformedManifest("manifest is not a json object")
		}
		try rejectUnknown(object, allowed: manifestKeys, context: "manifest")

		guard case .int(let schema)? = object["schema"] else {
			throw Failure.malformedManifest("'schema' must be an integer")
		}
		guard schema == schemaVersion else { throw Failure.unsupportedSchema(schema) }
		guard case .string(let stateRaw)? = object["state"], let state = State(rawValue: stateRaw) else {
			throw Failure.malformedManifest("'state' must be \"placeholder\" or \"measured\"")
		}
		guard case .string(let kernelVersion)? = object["kernelVersion"] else {
			throw Failure.malformedManifest("'kernelVersion' must be a string")
		}
		guard case .string(let minifierVersion)? = object["minifierVersion"] else {
			throw Failure.malformedManifest("'minifierVersion' must be a string")
		}
		guard case .string(let minifierSha256)? = object["minifierSha256"] else {
			throw Failure.malformedManifest("'minifierSha256' must be a string")
		}
		guard case .array(let fileValues)? = object["files"] else {
			throw Failure.malformedManifest("'files' must be an array")
		}
		var files: [Row] = []
		for (index, value) in fileValues.enumerated() {
			files.append(try decodeRow(value, index: index))
		}
		guard case .object(let routeValues)? = object["routes"] else {
			throw Failure.malformedManifest("'routes' must be an object")
		}
		var routes: [String: String] = [:]
		for (url, value) in routeValues {
			guard case .string(let target) = value else {
				throw Failure.malformedManifest("routes['\(url)'] must be a string")
			}
			routes[url] = target
		}
		guard let aggregateValue = object["aggregate"] else {
			throw Failure.malformedManifest("missing key 'aggregate'")
		}
		let aggregate = try decodeAggregate(aggregateValue)

		return Manifest(
			schema: schema,
			state: state,
			kernelVersion: kernelVersion,
			minifierVersion: minifierVersion,
			minifierSha256: minifierSha256,
			files: files,
			routes: routes,
			aggregate: aggregate
		)
	}

	static func decodeRow(_ value: JSONParser.JSON, index: Int) throws -> Row {
		guard case .object(let object) = value else {
			throw Failure.malformedManifest("files[\(index)] is not a json object")
		}
		guard case .string(let path)? = object["path"], !path.isEmpty else {
			throw Failure.malformedManifest("files[\(index)]: 'path' must be a non-empty string")
		}
		let context = "files[\(index)] (\(path))"
		try rejectUnknown(object, allowed: rowKeys, context: context)
		guard case .string(let role)? = object["role"] else {
			throw Failure.malformedManifest("\(context): 'role' must be a string")
		}
		guard case .bool(let frozen)? = object["frozen"] else {
			throw Failure.malformedManifest("\(context): 'frozen' must be a boolean")
		}
		guard case .string(let sourceSha)? = object["sourceSha256"] else {
			throw Failure.malformedManifest("\(context): 'sourceSha256' must be a string")
		}
		guard case .string(let servedSha)? = object["servedSha256"] else {
			throw Failure.malformedManifest("\(context): 'servedSha256' must be a string")
		}
		let sourceBytes = try intField(object, "sourceBytes", context: context)
		let servedBytes = try intField(object, "servedBytes", context: context)
		let gzipBytes = try intField(object, "gzipBytes", context: context)
		let brotliBytes = try intField(object, "brotliBytes", context: context)
		guard case .array(let exportValues)? = object["exports"] else {
			throw Failure.malformedManifest("\(context): 'exports' must be an array")
		}
		var exports: [String] = []
		for exportValue in exportValues {
			guard case .string(let name) = exportValue else {
				throw Failure.malformedManifest("\(context): 'exports' must be an array of strings")
			}
			exports.append(name)
		}
		return Row(
			path: path, role: role, frozen: frozen,
			sourceSha256: sourceSha, servedSha256: servedSha,
			sourceBytes: sourceBytes, servedBytes: servedBytes,
			gzipBytes: gzipBytes, brotliBytes: brotliBytes,
			exports: exports
		)
	}

	static func decodeAggregate(_ value: JSONParser.JSON) throws -> Aggregate {
		guard case .object(let object) = value else {
			throw Failure.malformedManifest("'aggregate' must be an object")
		}
		try rejectUnknown(object, allowed: aggregateKeys, context: "aggregate")
		return Aggregate(
			servedBytes: try intField(object, "servedBytes", context: "aggregate"),
			gzipBytes: try intField(object, "gzipBytes", context: "aggregate"),
			brotliBytes: try intField(object, "brotliBytes", context: "aggregate"),
			ceilingBytes: try intField(object, "ceilingBytes", context: "aggregate"),
			ceilingGzipBytes: try intField(object, "ceilingGzipBytes", context: "aggregate"),
			ceilingBrotliBytes: try intField(object, "ceilingBrotliBytes", context: "aggregate")
		)
	}

	static func intField(_ object: [String: JSONParser.JSON], _ key: String, context: String) throws -> Int {
		guard case .int(let value)? = object[key] else {
			throw Failure.malformedManifest("\(context): '\(key)' must be an integer")
		}
		guard value >= 0 else {
			throw Failure.malformedManifest("\(context): '\(key)' must not be negative")
		}
		return value
	}

	static func rejectUnknown(_ object: [String: JSONParser.JSON], allowed: Set<String>, context: String) throws {
		let unknown = object.keys.filter { !allowed.contains($0) }.sorted(by: utf8Less)
		guard unknown.isEmpty else {
			let names = unknown.map { "'\($0)'" }.joined(separator: ", ")
			throw Failure.malformedManifest("\(context): unknown key(s) \(names)")
		}
	}

	// MARK: - canonical serialization

	/// the canonical text of a manifest: sorted keys, two-space indent, rows sorted by
	/// path, export arrays sorted, one trailing newline. byte-for-byte deterministic.
	public static func canonicalText(of manifest: Manifest) -> String {
		render(json(of: manifest)) + "\n"
	}

	/// canonical form of any manifest value — `serialize` is the name the tools call.
	public static func serialize(_ manifest: Manifest) -> String {
		canonicalText(of: manifest)
	}

	static func json(of manifest: Manifest) -> JSONParser.JSON {
		let rows = manifest.files.sorted { lhs, rhs in
			lhs.path == rhs.path ? utf8Less(lhs.role, rhs.role) : utf8Less(lhs.path, rhs.path)
		}
		var routeObject: [String: JSONParser.JSON] = [:]
		for (url, target) in manifest.routes {
			routeObject[url] = .string(target)
		}
		return .object([
			"schema": .int(manifest.schema),
			"state": .string(manifest.state.rawValue),
			"kernelVersion": .string(manifest.kernelVersion),
			"minifierVersion": .string(manifest.minifierVersion),
			"minifierSha256": .string(manifest.minifierSha256),
			"files": .array(rows.map(json(of:))),
			"routes": .object(routeObject),
			"aggregate": .object([
				"servedBytes": .int(manifest.aggregate.servedBytes),
				"gzipBytes": .int(manifest.aggregate.gzipBytes),
				"brotliBytes": .int(manifest.aggregate.brotliBytes),
				"ceilingBytes": .int(manifest.aggregate.ceilingBytes),
				"ceilingGzipBytes": .int(manifest.aggregate.ceilingGzipBytes),
				"ceilingBrotliBytes": .int(manifest.aggregate.ceilingBrotliBytes),
			]),
		])
	}

	static func json(of row: Row) -> JSONParser.JSON {
		.object([
			"path": .string(row.path),
			"role": .string(row.role),
			"frozen": .bool(row.frozen),
			"sourceSha256": .string(row.sourceSha256),
			"servedSha256": .string(row.servedSha256),
			"sourceBytes": .int(row.sourceBytes),
			"servedBytes": .int(row.servedBytes),
			"gzipBytes": .int(row.gzipBytes),
			"brotliBytes": .int(row.brotliBytes),
			"exports": .array(row.exports.sorted(by: utf8Less).map { .string($0) }),
		])
	}

	static func render(_ value: JSONParser.JSON, indent: Int = 0) -> String {
		let pad = String(repeating: " ", count: indent)
		switch value {
		case .null:
			return "null"
		case .bool(let flag):
			return flag ? "true" : "false"
		case .int(let number):
			return String(number)
		case .double(let number):
			return "\(number)"
		case .string(let text):
			return "\"\(escape(text))\""
		case .array(let items):
			guard !items.isEmpty else { return "[]" }
			let inner = String(repeating: " ", count: indent + 2)
			var lines: [String] = []
			for item in items {
				lines.append(inner + render(item, indent: indent + 2))
			}
			return "[\n" + lines.joined(separator: ",\n") + "\n" + pad + "]"
		case .object(let object):
			guard !object.isEmpty else { return "{}" }
			let inner = String(repeating: " ", count: indent + 2)
			let sorted = object.sorted { utf8Less($0.key, $1.key) }
			var lines: [String] = []
			for (key, member) in sorted {
				lines.append(inner + "\"\(escape(key))\": " + render(member, indent: indent + 2))
			}
			return "{\n" + lines.joined(separator: ",\n") + "\n" + pad + "}"
		}
	}

	static func escape(_ text: String) -> String {
		var out = ""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\"": out += "\\\""
			case "\\": out += "\\\\"
			case "\n": out += "\\n"
			case "\r": out += "\\r"
			case "\t": out += "\\t"
			case "\u{08}": out += "\\b"
			case "\u{0C}": out += "\\f"
			default:
				if scalar.value < 0x20 {
					let hex = String(scalar.value, radix: 16)
					out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
				} else {
					out.unicodeScalars.append(scalar)
				}
			}
		}
		return out
	}

	// MARK: - helpers

	/// utf-8 byte order — stable across platforms and locales, unlike `String` ordering
	/// on non-ascii keys.
	static func utf8Less(_ lhs: String, _ rhs: String) -> Bool {
		lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
	}

	static func basename(_ path: String) -> String {
		path.split(separator: "/").last.map(String.init) ?? path
	}

	/// a manifest path stays inside the shipped tree: relative, no `..` component, no
	/// leading slash, no backslash, no empty component.
	static func isSafePath(_ path: String) -> Bool {
		guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
		let parts = path.split(separator: "/", omittingEmptySubsequences: false)
		guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
		return path == passkeysPath || path.hasPrefix("designer/assets/")
	}

	static func fileBytes(_ url: URL, path: String) throws -> [UInt8] {
		do {
			return Array(try Data(contentsOf: url))
		} catch {
			throw Failure.unreadable(path: path, detail: "\(error)")
		}
	}

	/// the sha-256 of the minifier source file (`minifierSourcePath`) under `root`: the
	/// whole file's bytes, no extraction. a missing file is an unreadable failure.
	static func minifierSourceHash(root: URL) throws -> String {
		let url = root.appendingPathComponent(minifierSourcePath)
		guard FileManager.default.fileExists(atPath: url.path) else {
			throw Failure.unreadable(
				path: minifierSourcePath,
				detail: "missing minifier source under \(root.path)"
			)
		}
		return sha256Hex(try fileBytes(url, path: minifierSourcePath))
	}

	/// every `.js` file under `designer/assets/**` plus the passkeys asset when present,
	/// as sorted root-relative paths.
	static func shippedScriptPaths(root: URL) throws -> [String] {
		let assets = root.appendingPathComponent("designer/assets")
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: assets.path, isDirectory: &isDirectory), isDirectory.boolValue else {
			throw Failure.unreadable(path: "designer/assets", detail: "missing directory under \(root.path)")
		}
		var found: [String] = []
		func walk(_ directory: URL, relative: String) throws {
			let names: [String]
			do {
				names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(by: utf8Less)
			} catch {
				throw Failure.unreadable(path: relative, detail: "\(error)")
			}
			for name in names {
				let child = directory.appendingPathComponent(name)
				var childIsDirectory: ObjCBool = false
				guard FileManager.default.fileExists(atPath: child.path, isDirectory: &childIsDirectory) else { continue }
				let childRelative = relative + "/" + name
				if childIsDirectory.boolValue {
					try walk(child, relative: childRelative)
				} else if name.hasSuffix(".js") {
					found.append(childRelative)
				}
			}
		}
		try walk(assets, relative: "designer/assets")
		let passkeys = root.appendingPathComponent(passkeysPath)
		if FileManager.default.fileExists(atPath: passkeys.path) {
			found.append(passkeysPath)
		}
		return found.sorted(by: utf8Less)
	}

	/// the first line where `actual` and `canonical` differ, for the nonCanonical message.
	static func describeDrift(_ actual: String, _ canonical: String) -> String {
		let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		let canonicalLines = canonical.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		let shared = min(actualLines.count, canonicalLines.count)
		for index in 0..<shared where actualLines[index] != canonicalLines[index] {
			return "line \(index + 1) is \(String(reflecting: actualLines[index])), canonical is \(String(reflecting: canonicalLines[index]))"
		}
		if actualLines.count != canonicalLines.count {
			return "file has \(actualLines.count) line(s), canonical has \(canonicalLines.count)"
		}
		return "bytes differ from canonical form"
	}
}

// MARK: - the local json reader
//
// a tiny recursive-descent json parser over utf-8 bytes: objects, arrays, strings
// (escapes and surrogate pairs), integers and doubles, booleans and null. duplicate
// object keys and nesting deeper than 32 are refused. nothing here depends on
// `JSONSerialization`, so parse errors carry an offset and object order is the file's.

struct JSONParser {
	indirect enum JSON: Equatable, Sendable {
		case null
		case bool(Bool)
		case int(Int)
		case double(Double)
		case string(String)
		case array([JSON])
		case object([String: JSON])
	}

	static let maxDepth = 32

	let bytes: [UInt8]
	var index = 0
	var depth = 0

	init(_ text: String) {
		bytes = Array(text.utf8)
	}

	mutating func parse() throws -> JSON {
		skipWhitespace()
		let value = try parseValue()
		skipWhitespace()
		guard index == bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("trailing bytes at offset \(index)")
		}
		return value
	}

	mutating func skipWhitespace() {
		while index < bytes.count {
			switch bytes[index] {
			case 0x20, 0x09, 0x0A, 0x0D: index += 1
			default: return
			}
		}
	}

	mutating func parseValue() throws -> JSON {
		guard index < bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("unexpected end of input")
		}
		switch bytes[index] {
		case 0x7B: return try parseObject()
		case 0x5B: return try parseArray()
		case 0x22: return .string(try parseString())
		case 0x74: try expect("true"); return .bool(true)
		case 0x66: try expect("false"); return .bool(false)
		case 0x6E: try expect("null"); return .null
		case 0x2D, 0x30...0x39: return try parseNumber()
		default:
			let hex = String(bytes[index], radix: 16)
			throw KernelFreeze.Failure.malformedJSON("unexpected byte 0x\(hex) at offset \(index)")
		}
	}

	mutating func expect(_ literal: String) throws {
		for byte in literal.utf8 {
			guard index < bytes.count, bytes[index] == byte else {
				throw KernelFreeze.Failure.malformedJSON("expected '\(literal)' at offset \(index)")
			}
			index += 1
		}
	}

	mutating func parseObject() throws -> JSON {
		depth += 1
		guard depth <= Self.maxDepth else {
			throw KernelFreeze.Failure.malformedJSON("nesting deeper than \(Self.maxDepth)")
		}
		defer { depth -= 1 }
		index += 1
		skipWhitespace()
		var object: [String: JSON] = [:]
		if index < bytes.count, bytes[index] == 0x7D {
			index += 1
			return .object(object)
		}
		while true {
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x22 else {
				throw KernelFreeze.Failure.malformedJSON("expected object key at offset \(index)")
			}
			let key = try parseString()
			guard object[key] == nil else {
				throw KernelFreeze.Failure.malformedJSON("duplicate object key '\(key)'")
			}
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x3A else {
				throw KernelFreeze.Failure.malformedJSON("expected ':' at offset \(index)")
			}
			index += 1
			skipWhitespace()
			object[key] = try parseValue()
			skipWhitespace()
			guard index < bytes.count else {
				throw KernelFreeze.Failure.malformedJSON("unterminated object")
			}
			if bytes[index] == 0x2C { index += 1; continue }
			if bytes[index] == 0x7D { index += 1; return .object(object) }
			throw KernelFreeze.Failure.malformedJSON("expected ',' or '}' at offset \(index)")
		}
	}

	mutating func parseArray() throws -> JSON {
		depth += 1
		guard depth <= Self.maxDepth else {
			throw KernelFreeze.Failure.malformedJSON("nesting deeper than \(Self.maxDepth)")
		}
		defer { depth -= 1 }
		index += 1
		skipWhitespace()
		var array: [JSON] = []
		if index < bytes.count, bytes[index] == 0x5D {
			index += 1
			return .array(array)
		}
		while true {
			skipWhitespace()
			array.append(try parseValue())
			skipWhitespace()
			guard index < bytes.count else {
				throw KernelFreeze.Failure.malformedJSON("unterminated array")
			}
			if bytes[index] == 0x2C { index += 1; continue }
			if bytes[index] == 0x5D { index += 1; return .array(array) }
			throw KernelFreeze.Failure.malformedJSON("expected ',' or ']' at offset \(index)")
		}
	}

	mutating func parseString() throws -> String {
		index += 1
		var out: [UInt8] = []
		while index < bytes.count {
			let byte = bytes[index]
			if byte == 0x22 {
				index += 1
				return String(decoding: out, as: UTF8.self)
			}
			if byte == 0x5C {
				index += 1
				guard index < bytes.count else {
					throw KernelFreeze.Failure.malformedJSON("unterminated escape")
				}
				let escapeByte = bytes[index]
				index += 1
				switch escapeByte {
				case 0x22: out.append(0x22)
				case 0x5C: out.append(0x5C)
				case 0x2F: out.append(0x2F)
				case 0x62: out.append(0x08)
				case 0x66: out.append(0x0C)
				case 0x6E: out.append(0x0A)
				case 0x72: out.append(0x0D)
				case 0x74: out.append(0x09)
				case 0x75:
					let scalar = try parseUnicodeEscape()
					out.append(contentsOf: Array(String(scalar).utf8))
				default:
					throw KernelFreeze.Failure.malformedJSON("unknown escape at offset \(index - 1)")
				}
				continue
			}
			if byte < 0x20 {
				throw KernelFreeze.Failure.malformedJSON("raw control byte in string at offset \(index)")
			}
			out.append(byte)
			index += 1
		}
		throw KernelFreeze.Failure.malformedJSON("unterminated string")
	}

	mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
		let unit = try parseHex4()
		if unit >= 0xD800, unit <= 0xDBFF {
			guard index + 2 <= bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
				throw KernelFreeze.Failure.malformedJSON("lone high surrogate in \\u escape")
			}
			index += 2
			let low = try parseHex4()
			guard low >= 0xDC00, low <= 0xDFFF else {
				throw KernelFreeze.Failure.malformedJSON("bad surrogate pair in \\u escape")
			}
			let value = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
			guard let scalar = Unicode.Scalar(value) else {
				throw KernelFreeze.Failure.malformedJSON("bad scalar in \\u escape")
			}
			return scalar
		}
		guard let scalar = Unicode.Scalar(unit) else {
			throw KernelFreeze.Failure.malformedJSON("bad scalar in \\u escape")
		}
		return scalar
	}

	mutating func parseHex4() throws -> UInt32 {
		guard index + 4 <= bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("short \\u escape at offset \(index)")
		}
		var value: UInt32 = 0
		for _ in 0..<4 {
			let byte = bytes[index]
			index += 1
			let digit: UInt32
			switch byte {
			case 0x30...0x39: digit = UInt32(byte - 0x30)
			case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
			case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
			default:
				throw KernelFreeze.Failure.malformedJSON("bad hex digit in \\u escape at offset \(index - 1)")
			}
			value = (value << 4) | digit
		}
		return value
	}

	mutating func parseNumber() throws -> JSON {
		let start = index
		if index < bytes.count, bytes[index] == 0x2D { index += 1 }
		guard index < bytes.count, Self.isDigit(bytes[index]) else {
			throw KernelFreeze.Failure.malformedJSON("bad number at offset \(start)")
		}
		var isInteger = true
		if bytes[index] == 0x30 {
			index += 1
		} else {
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		if index < bytes.count, bytes[index] == 0x2E {
			isInteger = false
			index += 1
			guard index < bytes.count, Self.isDigit(bytes[index]) else {
				throw KernelFreeze.Failure.malformedJSON("bad fraction at offset \(start)")
			}
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
			isInteger = false
			index += 1
			if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
			guard index < bytes.count, Self.isDigit(bytes[index]) else {
				throw KernelFreeze.Failure.malformedJSON("bad exponent at offset \(start)")
			}
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		let token = String(decoding: bytes[start..<index], as: UTF8.self)
		if isInteger, let value = Int(token) { return .int(value) }
		guard let value = Double(token) else {
			throw KernelFreeze.Failure.malformedJSON("bad number '\(token)'")
		}
		return .double(value)
	}

	static func isDigit(_ byte: UInt8) -> Bool {
		byte >= 0x30 && byte <= 0x39
	}
}
