/// the signature algorithm a cose key declares. the 4.1.0 shape admits es256
/// only; every other algorithm is refused at parse time.
public enum COSEAlgorithm: Int, Sendable {
	case es256 = -7
}

/// the key type a cose key declares — elliptic curve over a named curve is the
/// one shape a webauthn credential carries.
public enum COSEKeyType: Int, Sendable {
	case ec2 = 2
}

/// the curve a cose key declares. p-256 is the only curve es256 is defined on.
public enum COSECurve: Int, Sendable {
	case p256 = 1
}

/// the ways a cbor item can fail to be a p-256 es256 cose key.
///
/// the labels are the integer members of the cose key map, so a caller can
/// tell a missing coordinate from a coordinate of the wrong length.
public enum COSEKeyError: Swift.Error, Equatable, Sendable {
	/// the item is not a map at all.
	case notAMap
	/// a required label is absent.
	case missingKey(Int)
	/// a required label is present with a non-integer or non-byte-string value.
	case unexpectedValueType(Int)
	/// label 1 is not `ec2` (2).
	case unsupportedKeyType(Int64)
	/// label 3 is not `es256` (-7).
	case unsupportedAlgorithm(Int64)
	/// label -1 is not `p256` (1).
	case unsupportedCurve(Int64)
	/// a coordinate is not exactly 32 bytes.
	case invalidCoordinateLength(Int)
}

/// a p-256 public key in cose encoding.
///
/// this is the shape a webauthn credential carries in attested credential
/// data and the shape a signature verifier consumes: the algorithm is pinned
/// to es256, the curve to p-256, and both coordinates are exactly 32 bytes
/// big-endian.
public struct COSEPublicKey: Sendable, Equatable, Codable {
	public let algorithm: COSEAlgorithm
	/// the x coordinate, 32 bytes big-endian.
	public let x: [UInt8]
	/// the y coordinate, 32 bytes big-endian.
	public let y: [UInt8]

	/// read a cose key map: `{1: 2, 3: -7, -1: 1, -2: x, -3: y}`.
	///
	/// unknown labels are ignored — a real authenticator is free to add
	/// members — but every label the es256 shape needs must be present and
	/// well typed.
	public init(cbor: CBORValue) throws {
		guard case .map(let map) = cbor else { throw COSEKeyError.notAMap }
		let keyType = try Self.integer(1, in: map)
		guard keyType == Int64(COSEKeyType.ec2.rawValue) else {
			throw COSEKeyError.unsupportedKeyType(keyType)
		}
		let algorithm = try Self.integer(3, in: map)
		guard algorithm == Int64(COSEAlgorithm.es256.rawValue) else {
			throw COSEKeyError.unsupportedAlgorithm(algorithm)
		}
		let curve = try Self.integer(-1, in: map)
		guard curve == Int64(COSECurve.p256.rawValue) else {
			throw COSEKeyError.unsupportedCurve(curve)
		}
		self.algorithm = .es256
		self.x = try Self.coordinate(-2, in: map)
		self.y = try Self.coordinate(-3, in: map)
	}

	/// the same key as a cbor map, in the canonical encoding `serialize` emits.
	public func cbor() -> CBORValue {
		.map([
			.int(1): .unsigned(UInt64(COSEKeyType.ec2.rawValue)),
			.int(3): .negative(Int64(algorithm.rawValue)),
			.int(-1): .unsigned(UInt64(COSECurve.p256.rawValue)),
			.int(-2): .bytes(x),
			.int(-3): .bytes(y),
		])
	}

	private static func integer(_ label: Int, in map: [CBORKey: CBORValue]) throws -> Int64 {
		guard let value = map[.int(Int64(label))] else {
			throw COSEKeyError.missingKey(label)
		}
		switch value {
		case .unsigned(let unsigned):
			guard unsigned <= UInt64(Int64.max) else {
				throw COSEKeyError.unexpectedValueType(label)
			}
			return Int64(unsigned)
		case .negative(let negative):
			return negative
		default:
			throw COSEKeyError.unexpectedValueType(label)
		}
	}

	private static func coordinate(_ label: Int, in map: [CBORKey: CBORValue]) throws -> [UInt8] {
		guard let value = map[.int(Int64(label))] else {
			throw COSEKeyError.missingKey(label)
		}
		guard case .bytes(let bytes) = value else {
			throw COSEKeyError.unexpectedValueType(label)
		}
		guard bytes.count == 32 else {
			throw COSEKeyError.invalidCoordinateLength(bytes.count)
		}
		return bytes
	}

	// MARK: - Codable
	//
	// written by hand so `algorithm` round-trips as its integer identifier
	// rather than as a synthesized enum case name, and so a decoded key is
	// validated against the same 32-byte coordinate rule `init(cbor:)` applies.

	private enum CodingKeys: String, CodingKey {
		case algorithm
		case x
		case y
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let rawAlgorithm = try container.decode(Int.self, forKey: .algorithm)
		guard let algorithm = COSEAlgorithm(rawValue: rawAlgorithm) else {
			throw DecodingError.dataCorruptedError(
				forKey: .algorithm,
				in: container,
				debugDescription: "unsupported cose algorithm \(rawAlgorithm)"
			)
		}
		let x = try container.decode([UInt8].self, forKey: .x)
		let y = try container.decode([UInt8].self, forKey: .y)
		guard x.count == 32, y.count == 32 else {
			throw DecodingError.dataCorruptedError(
				forKey: .x,
				in: container,
				debugDescription: "cose coordinates must be 32 bytes"
			)
		}
		self.algorithm = algorithm
		self.x = x
		self.y = y
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(algorithm.rawValue, forKey: .algorithm)
		try container.encode(x, forKey: .x)
		try container.encode(y, forKey: .y)
	}
}
