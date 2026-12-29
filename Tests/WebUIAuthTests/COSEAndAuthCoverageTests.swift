import Foundation
import Testing
import WebUIAuth

// MARK: - COSE vocabulary and its key round trip
//
// `COSETests` drives the p-256 attestation parser end to end. this suite pins
// the small closed vocabulary a consumer reads beside it — `COSECurve`,
// `COSEKeyType`, `COSEAlgorithm` and `COSEKeyError` — by their wire numbers,
// and drives a key through `COSEPublicKey`'s cbor and `Codable` doors, so a
// renumbering of a cose label or a dropped refusal fails here.

// MARK: - fixtures and helpers

private let pinX: [UInt8] = (0..<32).map { UInt8($0) }
private let pinY: [UInt8] = [UInt8](repeating: 0x42, count: 32)

/// one cose key map, spelled from the vocabulary's own raw values so a
/// renumbering moves the fixture with it.
private func pinCOSEKey(
	kty: UInt64 = UInt64(COSEKeyType.ec2.rawValue),
	alg: Int64 = Int64(COSEAlgorithm.es256.rawValue),
	crv: UInt64 = UInt64(COSECurve.p256.rawValue),
	x: [UInt8] = pinX,
	y: [UInt8] = pinY,
	includeY: Bool = true
) -> CBORValue {
	var map: [CBORKey: CBORValue] = [
		.int(1): .unsigned(kty),
		.int(3): .negative(alg),
		.int(-1): .unsigned(crv),
		.int(-2): .bytes(x),
	]
	if includeY {
		map[.int(-3)] = .bytes(y)
	}
	return .map(map)
}

/// the key a given cbor item parses to, or the refusal it raised.
private func pinCOSEKeyRead(_ cbor: CBORValue) -> Result<COSEPublicKey, COSEKeyError> {
	do {
		return .success(try COSEPublicKey(cbor: cbor))
	} catch {
		return .failure(error as? COSEKeyError ?? .notAMap)
	}
}

/// the seven `COSEKeyError` cases, exhaustively: an eighth case fails to build.
private func coseErrorRank(_ error: COSEKeyError) -> Int {
	switch error {
	case .notAMap: return 0
	case .missingKey: return 1
	case .unexpectedValueType: return 2
	case .unsupportedKeyType: return 3
	case .unsupportedAlgorithm: return 4
	case .unsupportedCurve: return 5
	case .invalidCoordinateLength: return 6
	}
}

// MARK: - the vocabulary

@Test("the cose vocabulary pins its raw wire numbers")
func coseVocabularyPins() {
	// the three closed vocabularies: key type, curve, algorithm.
	#expect(COSEKeyType.ec2.rawValue == 2)
	#expect(COSECurve.p256.rawValue == 1)
	#expect(COSEAlgorithm.es256.rawValue == -7)

	// the raw-value doors round-trip and refuse what is not declared.
	#expect(COSEKeyType(rawValue: 2) == .ec2)
	#expect(COSECurve(rawValue: 1) == .p256)
	#expect(COSEAlgorithm(rawValue: -7) == .es256)
	#expect(COSEKeyType(rawValue: 1) == nil)
	#expect(COSEKeyType(rawValue: 0) == nil)
	#expect(COSECurve(rawValue: 0) == nil)
	#expect(COSECurve(rawValue: 2) == nil)
	#expect(COSEAlgorithm(rawValue: 0) == nil)
	#expect(COSEAlgorithm(rawValue: -8) == nil)

	// the three are the labelled values the cose map carries: label 1 is the
	// key type, label -1 the curve, label 3 the algorithm.
	let keyType: COSEKeyType = .ec2
	let curve: COSECurve = .p256
	#expect(Int64(keyType.rawValue) == 2)
	#expect(Int64(curve.rawValue) == 1)
	#expect(COSEKeyType(rawValue: curve.rawValue * 2) == keyType)

	// the refusal vocabulary: all seven cases, in order.
	#expect(coseErrorRank(.notAMap) == 0)
	#expect(coseErrorRank(.missingKey(1)) == 1)
	#expect(coseErrorRank(.unexpectedValueType(3)) == 2)
	#expect(coseErrorRank(.unsupportedKeyType(3)) == 3)
	#expect(coseErrorRank(.unsupportedAlgorithm(1)) == 4)
	#expect(coseErrorRank(.unsupportedCurve(2)) == 5)
	#expect(coseErrorRank(.invalidCoordinateLength(31)) == 6)
	#expect(COSEKeyError.missingKey(1) == COSEKeyError.missingKey(1))
	#expect(COSEKeyError.missingKey(1) != COSEKeyError.missingKey(3))
	#expect(COSEKeyError.unsupportedCurve(2) != COSEKeyError.unsupportedKeyType(2))
}

@Test("a cose key round-trips through its cbor and Codable doors")
func coseKeyRoundTripPins() throws {
	// the shape the webauthn credential carries: es256 over p-256.
	let key = try COSEPublicKey(cbor: pinCOSEKey())
	#expect(key.algorithm == .es256)
	#expect(key.x == pinX)
	#expect(key.y == pinY)
	#expect(key.x.count == 32)
	#expect(key.y.count == 32)

	// cbor() is the canonical map the parser accepts: byte-for-byte the fixture.
	let map = key.cbor()
	#expect(map == pinCOSEKey())
	let reparsed = try CBORValue.parse(map.serialize())
	let again = try COSEPublicKey(cbor: reparsed)
	#expect(again == key)

	// the two coordinates are independent: a swapped pair parses to the swap.
	let swapped = try COSEPublicKey(cbor: pinCOSEKey(x: pinY, y: pinX))
	#expect(swapped.x == pinY)
	#expect(swapped.y == pinX)
	#expect(swapped != key)

	// Codable writes the algorithm as its integer identifier and validates the
	// coordinates on the way back.
	let data = try JSONEncoder().encode(key)
	let decoded = try JSONDecoder().decode(COSEPublicKey.self, from: data)
	#expect(decoded == key)
	let algorithm = try COSEPublicKey(cbor: pinCOSEKey()).algorithm
	#expect(algorithm.rawValue == -7)

	// every refusal names its label.
	if case .failure(let error) = pinCOSEKeyRead(.unsigned(1)) {
		#expect(error == .notAMap)
	} else {
		#expect(Bool(false), "a non-map item must be refused")
	}
	#expect(pinCOSEKeyRead(pinCOSEKey(kty: 3)) == .failure(.unsupportedKeyType(3)))
	#expect(pinCOSEKeyRead(pinCOSEKey(alg: -8)) == .failure(.unsupportedAlgorithm(-8)))
	#expect(pinCOSEKeyRead(pinCOSEKey(crv: 2)) == .failure(.unsupportedCurve(2)))
	#expect(pinCOSEKeyRead(pinCOSEKey(x: [UInt8](repeating: 0, count: 31))) == .failure(.invalidCoordinateLength(31)))
	#expect(pinCOSEKeyRead(pinCOSEKey(y: [UInt8](repeating: 0, count: 33))) == .failure(.invalidCoordinateLength(33)))
	#expect(pinCOSEKeyRead(pinCOSEKey(includeY: false)) == .failure(.missingKey(-3)))
	if case .failure(let missing) = pinCOSEKeyRead(.map([.int(1): .unsigned(2)])) {
		#expect(missing == .missingKey(3), "the next required label is the algorithm")
	} else {
		#expect(Bool(false), "a partial map must be refused")
	}
}
