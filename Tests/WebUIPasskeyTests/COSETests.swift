import Foundation
import Testing
@testable import WebUIPasskey

private let coseX: [UInt8] = (0..<32).map { UInt8($0) }
private let coseY: [UInt8] = [UInt8](repeating: 0x42, count: 32)

/// the shortest-form cbor encoding of one integer.
private func coseInteger(_ value: Int) -> [UInt8] {
	if value >= 0 { return [UInt8(value)] }
	let argument = -1 - value
	switch argument {
	case 0..<24: return [0x20 | UInt8(argument)]
	case 24...0xff: return [0x38, UInt8(argument)]
	default: return [0x39, UInt8(argument >> 8), UInt8(argument & 0xff)]
	}
}

private func coseBytes(_ payload: [UInt8]) -> [UInt8] {
	var out: [UInt8] = payload.count < 24 ? [0x40 | UInt8(payload.count)] : [0x58, UInt8(payload.count)]
	out.append(contentsOf: payload)
	return out
}

private func coseMap(_ entries: [(Int, [UInt8])]) -> [UInt8] {
	var out: [UInt8] = [0xa0 | UInt8(entries.count)]
	for (key, value) in entries {
		out.append(contentsOf: coseInteger(key))
		out.append(contentsOf: value)
	}
	return out
}

private func coseKey(
	kty: [UInt8] = [0x02],
	alg: [UInt8] = [0x26],
	crv: [UInt8] = [0x01],
	x: [UInt8] = coseX,
	y: [UInt8] = coseY,
	includeY: Bool = true
) -> [UInt8] {
	var entries: [(Int, [UInt8])] = [
		(1, kty),
		(3, alg),
		(-1, crv),
		(-2, coseBytes(x)),
	]
	if includeY { entries.append((-3, coseBytes(y))) }
	return coseMap(entries)
}

@Suite struct COSETests {

	// MARK: - accepting the es256 shape

	@Test func parsesAValidES256Key() throws {
		let key = try COSEPublicKey(cbor: CBORValue.parse(coseKey()))
		#expect(key.algorithm == .es256)
		#expect(key.x == coseX)
		#expect(key.y == coseY)
	}

	@Test func cborRoundTripsThroughCanonicalEncoding() throws {
		let bytes = coseKey()
		let key = try COSEPublicKey(cbor: CBORValue.parse(bytes))
		#expect(key.cbor().serialize() == bytes)
	}

	@Test func cborCarriesTheRequiredLabels() throws {
		let key = try COSEPublicKey(cbor: CBORValue.parse(coseKey()))
		guard case .map(let map) = key.cbor() else {
			Issue.record("cbor() did not return a map")
			return
		}
		#expect(map[.int(1)] == .unsigned(2))
		#expect(map[.int(3)] == .negative(-7))
		#expect(map[.int(-1)] == .unsigned(1))
		#expect(map[.int(-2)] == .bytes(coseX))
		#expect(map[.int(-3)] == .bytes(coseY))
	}

	@Test func codableRoundTrips() throws {
		let key = try COSEPublicKey(cbor: CBORValue.parse(coseKey()))
		let encoded = try JSONEncoder().encode(key)
		let decoded = try JSONDecoder().decode(COSEPublicKey.self, from: encoded)
		#expect(decoded == key)
	}

	// MARK: - rejecting every other shape

	@Test func rejectsKeyTypeThree() {
		#expect(throws: COSEKeyError.unsupportedKeyType(3)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(kty: [0x03])))
		}
	}

	@Test func rejectsAlgorithm257() {
		#expect(throws: COSEKeyError.unsupportedAlgorithm(-257)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(alg: coseInteger(-257))))
		}
	}

	@Test func rejectsCurveTwo() {
		#expect(throws: COSEKeyError.unsupportedCurve(2)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(crv: [0x02])))
		}
	}

	@Test func rejectsShortXCoordinate() {
		#expect(throws: COSEKeyError.invalidCoordinateLength(31)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(x: (0..<31).map { UInt8($0) })))
		}
	}

	@Test func rejectsLongYCoordinate() {
		let y = [UInt8](repeating: 0x42, count: 33)
		#expect(throws: COSEKeyError.invalidCoordinateLength(33)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(y: y)))
		}
	}

	@Test func rejectsYWithTheWrongType() {
		let bytes = coseMap([
			(1, [0x02]),
			(3, [0x26]),
			(-1, [0x01]),
			(-2, coseBytes(coseX)),
			(-3, [0x78, 0x20] + [UInt8](repeating: 0x61, count: 32)),
		])
		#expect(throws: COSEKeyError.unexpectedValueType(-3)) {
			try COSEPublicKey(cbor: CBORValue.parse(bytes))
		}
	}

	@Test func rejectsMissingY() {
		#expect(throws: COSEKeyError.missingKey(-3)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(includeY: false)))
		}
	}

	@Test func rejectsMissingKeyType() {
		let bytes = coseMap([
			(3, [0x26]),
			(-1, [0x01]),
			(-2, coseBytes(coseX)),
			(-3, coseBytes(coseY)),
		])
		#expect(throws: COSEKeyError.missingKey(1)) {
			try COSEPublicKey(cbor: CBORValue.parse(bytes))
		}
	}

	@Test func rejectsNegativeKeyType() {
		#expect(throws: COSEKeyError.unsupportedKeyType(-1)) {
			try COSEPublicKey(cbor: CBORValue.parse(coseKey(kty: [0x20])))
		}
	}

	@Test func rejectsNonMapInput() {
		#expect(throws: COSEKeyError.notAMap) {
			try COSEPublicKey(cbor: CBORValue.parse([0x80]))
		}
	}

	/// a real authenticator is free to add members the es256 shape does not
	/// need; they are ignored rather than refused.
	@Test func ignoresUnknownCoseLabels() throws {
		let bytes = coseMap([
			(1, coseInteger(2)),
			(3, coseInteger(-7)),
			(4, coseBytes([0x02])),
			(-1, coseInteger(1)),
			(-2, coseBytes(coseX)),
			(-3, coseBytes(coseY)),
		])
		let key = try COSEPublicKey(cbor: CBORValue.parse(bytes))
		#expect(key.algorithm == .es256)
		#expect(key.x == coseX)
		#expect(key.y == coseY)
	}

	// MARK: - codable

	private func coordinateJSON(_ count: Int) -> String {
		Array(repeating: "0", count: count).joined(separator: ",")
	}

	@Test func codableRejectsUnknownAlgorithm() {
		let coordinates = coordinateJSON(32)
		let json = #"{"algorithm":-257,"x":[\#(coordinates)],"y":[\#(coordinates)]}"#
		#expect(throws: DecodingError.self) {
			_ = try JSONDecoder().decode(COSEPublicKey.self, from: Data(json.utf8))
		}
	}

	@Test func codableRejectsShortCoordinate() {
		let short = coordinateJSON(31)
		let full = coordinateJSON(32)
		let json = #"{"algorithm":-7,"x":[\#(short)],"y":[\#(full)]}"#
		#expect(throws: DecodingError.self) {
			_ = try JSONDecoder().decode(COSEPublicKey.self, from: Data(json.utf8))
		}
	}
}
