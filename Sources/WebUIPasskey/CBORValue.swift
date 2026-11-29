/// a cbor map key.
///
/// the ctap2 subset admits integers and text only: a map that carries a byte
/// string or a container as a key is refused rather than normalized.
public enum CBORKey: Hashable, Sendable {
	case int(Int64)
	case text(String)
}

/// a strict, bounded cbor value.
///
/// the subset is the one a webauthn attestation object and a cose key use:
/// unsigned and negative integers, definite byte and text strings, arrays,
/// maps, booleans and null. tags, floats, indefinite lengths, simple values
/// and non-minimal integer encodings are rejected on parse, so a parser bug
/// cannot be hidden inside a permissive decoder.
///
/// parsing is bounded at three points — nesting depth, total input bytes and
/// entries per container — because the wire is attacker-controlled.
public indirect enum CBORValue: Hashable, Sendable {
	case unsigned(UInt64)
	/// major type 1 stores `-1 - n`; this case holds the semantic value.
	case negative(Int64)
	case bytes([UInt8])
	case text(String)
	case array([CBORValue])
	case map([CBORKey: CBORValue])
	case bool(Bool)
	case null

	/// the parse bounds. a caller that parses authenticator data in the middle
	/// of a buffer (``parsePrefix(_:at:limits:)``) keeps the same bounds.
	public struct Limits: Sendable {
		/// nested containers, the root container at depth 1.
		public var maxDepth = 16
		/// total input bytes, and the largest declared byte/text string.
		public var maxBytes = 65_536
		/// entries in one array or map.
		public var maxItems = 256
		public init() {}
	}

	/// the ways a document can fail to be this subset.
	public enum Error: Swift.Error, Equatable, Sendable {
		case truncated
		case trailingBytes(Int)
		case unsupportedMajorType(UInt8)
		case indefiniteLength
		case tagUnsupported
		case floatUnsupported
		case nonMinimalInteger
		case duplicateMapKey
		case invalidUTF8
		case depthExceeded
		case bytesExceeded
		case itemsExceeded
		case mapKeyUnsupported
	}

	/// parse one complete document.
	public static func parse(_ bytes: [UInt8], limits: Limits = .init()) throws -> CBORValue {
		guard bytes.count <= limits.maxBytes else { throw Error.bytesExceeded }
		var reader = Reader(bytes: bytes, start: 0, limits: limits)
		let value = try reader.parseValue(depth: 0)
		guard reader.offset == bytes.count else {
			throw Error.trailingBytes(bytes.count - reader.offset)
		}
		return value
	}

	/// parse one item starting at `offset`, reporting how many bytes it
	/// consumed — authenticator data embeds a cose key and an extensions map
	/// mid-buffer.
	public static func parsePrefix(
		_ bytes: [UInt8], at offset: Int, limits: Limits = .init()
	) throws -> (value: CBORValue, consumed: Int) {
		guard offset >= 0, offset <= bytes.count else { throw Error.truncated }
		var reader = Reader(bytes: bytes, start: offset, limits: limits)
		let value = try reader.parseValue(depth: 0)
		return (value, reader.offset - offset)
	}

	/// the ctap2 canonical encoding: shortest-form integers, definite lengths,
	/// and map entries ordered by encoded-key length then bytewise.
	public func serialize() -> [UInt8] {
		var out: [UInt8] = []
		append(to: &out)
		return out
	}

	private func append(to out: inout [UInt8]) {
		switch self {
		case .unsigned(let value):
			CBORValue.writeArgument(value, major: 0, into: &out)
		case .negative(let value):
			// -1 - value is non-negative for every stored negative, including
			// Int64.min, whose argument is Int64.max.
			CBORValue.writeArgument(UInt64(-1 - value), major: 1, into: &out)
		case .bytes(let payload):
			CBORValue.writeArgument(UInt64(payload.count), major: 2, into: &out)
			out.append(contentsOf: payload)
		case .text(let string):
			let payload = Array(string.utf8)
			CBORValue.writeArgument(UInt64(payload.count), major: 3, into: &out)
			out.append(contentsOf: payload)
		case .array(let values):
			CBORValue.writeArgument(UInt64(values.count), major: 4, into: &out)
			for value in values { value.append(to: &out) }
		case .map(let map):
			CBORValue.writeArgument(UInt64(map.count), major: 5, into: &out)
			let entries = map
				.map { (key: CBORValue.encodedKey($0.key), value: $0.value) }
				.sorted { lhs, rhs in
					lhs.key.count == rhs.key.count
						? lhs.key.lexicographicallyPrecedes(rhs.key)
						: lhs.key.count < rhs.key.count
				}
			for entry in entries {
				out.append(contentsOf: entry.key)
				entry.value.append(to: &out)
			}
		case .bool(let flag):
			out.append(flag ? 0xf5 : 0xf4)
		case .null:
			out.append(0xf6)
		}
	}

	private static func writeArgument(_ value: UInt64, major: UInt8, into out: inout [UInt8]) {
		let head = major << 5
		switch value {
		case 0..<24:
			out.append(head | UInt8(value))
		case 24...0xff:
			out.append(head | 24)
			out.append(UInt8(value))
		case 0x100...0xffff:
			out.append(head | 25)
			out.append(UInt8(truncatingIfNeeded: value >> 8))
			out.append(UInt8(truncatingIfNeeded: value))
		case 0x1_0000...0xffff_ffff:
			out.append(head | 26)
			out.append(UInt8(truncatingIfNeeded: value >> 24))
			out.append(UInt8(truncatingIfNeeded: value >> 16))
			out.append(UInt8(truncatingIfNeeded: value >> 8))
			out.append(UInt8(truncatingIfNeeded: value))
		default:
			out.append(head | 27)
			for shift in stride(from: 56, through: 0, by: -8) {
				out.append(UInt8(truncatingIfNeeded: value >> shift))
			}
		}
	}

	/// the canonical encoding of a map key, used only for ordering.
	private static func encodedKey(_ key: CBORKey) -> [UInt8] {
		var out: [UInt8] = []
		switch key {
		case .int(let value):
			if value >= 0 {
				writeArgument(UInt64(value), major: 0, into: &out)
			} else {
				writeArgument(UInt64(-1 - value), major: 1, into: &out)
			}
		case .text(let string):
			let payload = Array(string.utf8)
			writeArgument(UInt64(payload.count), major: 3, into: &out)
			out.append(contentsOf: payload)
		}
		return out
	}

	private struct Reader {
		let bytes: [UInt8]
		let limits: CBORValue.Limits
		var offset: Int
		let end: Int

		init(bytes: [UInt8], start: Int, limits: CBORValue.Limits) {
			self.bytes = bytes
			self.limits = limits
			self.offset = start
			self.end = bytes.count
		}

		mutating func parseValue(depth: Int) throws -> CBORValue {
			guard offset < end else { throw CBORValue.Error.truncated }
			let byte = bytes[offset]
			offset += 1
			let major = byte >> 5
			let info = byte & 0x1f
			switch major {
			case 0:
				return .unsigned(try readArgument(info: info, major: major))
			case 1:
				let argument = try readArgument(info: info, major: major)
				guard argument <= UInt64(Int64.max) else {
					// -1 - n is below Int64.min; the subset cannot represent it.
					throw CBORValue.Error.unsupportedMajorType(major)
				}
				return .negative(-1 - Int64(argument))
			case 2:
				let count = try readLength(info: info, major: major)
				return .bytes(try readBytes(count))
			case 3:
				let count = try readLength(info: info, major: major)
				let raw = try readBytes(count)
				guard let text = String(validating: raw, as: UTF8.self) else {
					throw CBORValue.Error.invalidUTF8
				}
				return .text(text)
			case 4:
				let count = try readCount(
					info: info, major: major, limit: limits.maxItems, error: .itemsExceeded
				)
				let childDepth = depth + 1
				guard childDepth <= limits.maxDepth else { throw CBORValue.Error.depthExceeded }
				var values: [CBORValue] = []
				values.reserveCapacity(count)
				for _ in 0..<count {
					values.append(try parseValue(depth: childDepth))
				}
				return .array(values)
			case 5:
				let count = try readCount(
					info: info, major: major, limit: limits.maxItems, error: .itemsExceeded
				)
				let childDepth = depth + 1
				guard childDepth <= limits.maxDepth else { throw CBORValue.Error.depthExceeded }
				var map: [CBORKey: CBORValue] = [:]
				map.reserveCapacity(count)
				for _ in 0..<count {
					let keyValue = try parseValue(depth: childDepth)
					let key = try CBORValue.key(from: keyValue)
					let value = try parseValue(depth: childDepth)
					guard map[key] == nil else { throw CBORValue.Error.duplicateMapKey }
					map[key] = value
				}
				return .map(map)
			case 6:
				throw CBORValue.Error.tagUnsupported
			default:
				switch info {
				case 20: return .bool(false)
				case 21: return .bool(true)
				case 22: return .null
				case 25, 26, 27: throw CBORValue.Error.floatUnsupported
				case 31: throw CBORValue.Error.indefiniteLength
				default: throw CBORValue.Error.unsupportedMajorType(7)
				}
			}
		}

		mutating func readArgument(info: UInt8, major: UInt8) throws -> UInt64 {
			switch info {
			case 0..<24:
				return UInt64(info)
			case 24:
				let value = try readUInt(1)
				guard value >= 24 else { throw CBORValue.Error.nonMinimalInteger }
				return value
			case 25:
				let value = try readUInt(2)
				guard value > 0xff else { throw CBORValue.Error.nonMinimalInteger }
				return value
			case 26:
				let value = try readUInt(4)
				guard value > 0xffff else { throw CBORValue.Error.nonMinimalInteger }
				return value
			case 27:
				let value = try readUInt(8)
				guard value > 0xffff_ffff else { throw CBORValue.Error.nonMinimalInteger }
				return value
			case 31:
				throw CBORValue.Error.indefiniteLength
			default:
				throw CBORValue.Error.unsupportedMajorType(major)
			}
		}

		mutating func readUInt(_ count: Int) throws -> UInt64 {
			guard end - offset >= count else { throw CBORValue.Error.truncated }
			var value: UInt64 = 0
			for _ in 0..<count {
				value = (value << 8) | UInt64(bytes[offset])
				offset += 1
			}
			return value
		}

		mutating func readLength(info: UInt8, major: UInt8) throws -> Int {
			let raw = try readArgument(info: info, major: major)
			guard raw <= UInt64(limits.maxBytes) else { throw CBORValue.Error.bytesExceeded }
			return Int(raw)
		}

		mutating func readCount(
			info: UInt8, major: UInt8, limit: Int, error: CBORValue.Error
		) throws -> Int {
			let raw = try readArgument(info: info, major: major)
			guard raw <= UInt64(limit) else { throw error }
			return Int(raw)
		}

		mutating func readBytes(_ count: Int) throws -> [UInt8] {
			guard end - offset >= count else { throw CBORValue.Error.truncated }
			let payload = Array(bytes[offset..<(offset + count)])
			offset += count
			return payload
		}
	}

	private static func key(from value: CBORValue) throws -> CBORKey {
		switch value {
		case .unsigned(let value):
			guard value <= UInt64(Int64.max) else { throw Error.mapKeyUnsupported }
			return .int(Int64(value))
		case .negative(let value):
			return .int(value)
		case .text(let string):
			return .text(string)
		default:
			throw Error.mapKeyUnsupported
		}
	}
}
