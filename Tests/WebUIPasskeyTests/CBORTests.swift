import Testing
@testable import WebUIPasskey

@Suite struct CBORTests {

	// MARK: - integers

	@Test func unsignedIntegers() throws {
		#expect(try CBORValue.parse([0x00]) == .unsigned(0))
		#expect(try CBORValue.parse([0x17]) == .unsigned(23))
		#expect(try CBORValue.parse([0x18, 0x18]) == .unsigned(24))
		#expect(try CBORValue.parse([0x19, 0x03, 0xe8]) == .unsigned(1000))
		#expect(try CBORValue.parse([0x1b, 0, 0, 0, 1, 0, 0, 0, 0]) == .unsigned(4_294_967_296))
	}

	@Test func negativeIntegers() throws {
		#expect(try CBORValue.parse([0x20]) == .negative(-1))
		#expect(try CBORValue.parse([0x38, 0x63]) == .negative(-100))
		#expect(try CBORValue.parse([0x3b, 0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
			== .negative(Int64.min))
	}

	// MARK: - strings

	@Test func byteStrings() throws {
		#expect(try CBORValue.parse([0x40]) == .bytes([]))
		#expect(try CBORValue.parse([0x43, 0x01, 0x02, 0x03]) == .bytes([1, 2, 3]))
	}

	@Test func textStrings() throws {
		#expect(try CBORValue.parse([0x60]) == .text(""))
		#expect(try CBORValue.parse([0x63, 0x61, 0x62, 0x63]) == .text("abc"))
		#expect(try CBORValue.parse([0x62, 0xc3, 0xa9]) == .text("é"))
	}

	// MARK: - containers

	@Test func arrays() throws {
		#expect(try CBORValue.parse([0x80]) == .array([]))
		#expect(try CBORValue.parse([0x83, 0x01, 0x02, 0x03])
			== .array([.unsigned(1), .unsigned(2), .unsigned(3)]))
	}

	@Test func maps() throws {
		#expect(try CBORValue.parse([0xa0]) == .map([:]))
		#expect(try CBORValue.parse([0xa1, 0x01, 0x02]) == .map([.int(1): .unsigned(2)]))
		#expect(try CBORValue.parse([0xa1, 0x61, 0x61, 0x02]) == .map([.text("a"): .unsigned(2)]))
	}

	@Test func booleansAndNull() throws {
		#expect(try CBORValue.parse([0xf4]) == .bool(false))
		#expect(try CBORValue.parse([0xf5]) == .bool(true))
		#expect(try CBORValue.parse([0xf6]) == .null)
	}

	// MARK: - rejection set

	@Test func rejectsIndefiniteLengths() {
		for bytes: [UInt8] in [[0x5f], [0x7f], [0x9f], [0xbf], [0xff]] {
			#expect(throws: CBORValue.Error.indefiniteLength) {
				try CBORValue.parse(bytes)
			}
		}
	}

	@Test func rejectsTags() {
		#expect(throws: CBORValue.Error.tagUnsupported) {
			try CBORValue.parse([0xc0])
		}
	}

	@Test func rejectsFloats() {
		for bytes: [UInt8] in [[0xf9, 0x00, 0x00], [0xfa, 0, 0, 0, 0], [0xfb, 0, 0, 0, 0, 0, 0, 0, 0]] {
			#expect(throws: CBORValue.Error.floatUnsupported) {
				try CBORValue.parse(bytes)
			}
		}
	}

	@Test func rejectsUnsupportedSimpleValues() {
		#expect(throws: CBORValue.Error.unsupportedMajorType(7)) {
			try CBORValue.parse([0xf7])
		}
		#expect(throws: CBORValue.Error.unsupportedMajorType(7)) {
			try CBORValue.parse([0xf8, 0x20])
		}
	}

	@Test func rejectsNonMinimalIntegers() {
		for bytes: [UInt8] in [
			[0x18, 0x17],
			[0x19, 0x00, 0x18],
			[0x1a, 0x00, 0x00, 0x00, 0x18],
			[0x1b, 0, 0, 0, 0, 0, 0, 0, 0x18],
		] {
			#expect(throws: CBORValue.Error.nonMinimalInteger) {
				try CBORValue.parse(bytes)
			}
		}
	}

	@Test func rejectsDuplicateMapKeys() {
		#expect(throws: CBORValue.Error.duplicateMapKey) {
			try CBORValue.parse([0xa2, 0x01, 0x00, 0x01, 0x01])
		}
	}

	@Test func rejectsNonIntegerOrTextMapKeys() {
		#expect(throws: CBORValue.Error.mapKeyUnsupported) {
			try CBORValue.parse([0xa1, 0x41, 0x00, 0x00])
		}
	}

	@Test func rejectsTruncation() {
		for bytes: [UInt8] in [[], [0x18], [0x43, 0x01, 0x02], [0x82, 0x01], [0xa1, 0x01]] {
			#expect(throws: CBORValue.Error.truncated) {
				try CBORValue.parse(bytes)
			}
		}
	}

	@Test func rejectsTrailingBytes() {
		#expect(throws: CBORValue.Error.trailingBytes(1)) {
			try CBORValue.parse([0x00, 0x00])
		}
	}

	@Test func rejectsInvalidUTF8() {
		#expect(throws: CBORValue.Error.invalidUTF8) {
			try CBORValue.parse([0x61, 0xff])
		}
	}

	@Test func rejectsReservedAdditionalInfo() {
		#expect(throws: CBORValue.Error.unsupportedMajorType(0)) {
			try CBORValue.parse([0x1c])
		}
	}

	// MARK: - bounds

	@Test func depthLimit() throws {
		let allowed = Array(repeating: UInt8(0x81), count: 16) + [0x00]
		var expected: CBORValue = .unsigned(0)
		for _ in 0..<16 { expected = .array([expected]) }
		#expect(try CBORValue.parse(allowed) == expected)

		let refused = Array(repeating: UInt8(0x81), count: 17) + [0x00]
		#expect(throws: CBORValue.Error.depthExceeded) {
			try CBORValue.parse(refused)
		}
	}

	@Test func itemsLimit() throws {
		let allowed = [0x99, 0x01, 0x00] + Array(repeating: UInt8(0x00), count: 256)
		#expect(try CBORValue.parse(allowed)
			== .array(Array(repeating: .unsigned(0), count: 256)))

		let refused = [0x99, 0x01, 0x01] + Array(repeating: UInt8(0x00), count: 257)
		#expect(throws: CBORValue.Error.itemsExceeded) {
			try CBORValue.parse(refused)
		}
	}

	@Test func bytesLimit() throws {
		var limits = CBORValue.Limits()
		limits.maxBytes = 4
		#expect(try CBORValue.parse([0x43, 0x01, 0x02, 0x03], limits: limits)
			== .bytes([1, 2, 3]))
		#expect(throws: CBORValue.Error.bytesExceeded) {
			try CBORValue.parse([0x43, 0x01, 0x02, 0x03, 0x00], limits: limits)
		}

		// a declared length is capped before it is used to size anything.
		var prefixLimits = CBORValue.Limits()
		prefixLimits.maxBytes = 16
		#expect(throws: CBORValue.Error.bytesExceeded) {
			try CBORValue.parsePrefix([0x5a, 0x00, 0x10, 0x00, 0x00], at: 0, limits: prefixLimits)
		}
	}

	// MARK: - canonical serialization

	@Test func canonicalMapOrder() throws {
		let map: CBORValue = .map([
			.int(1000): .unsigned(1),
			.text("aa"): .unsigned(2),
			.text("b"): .unsigned(3),
		])
		let canonical: [UInt8] = [
			0xa3,
			0x61, 0x62, 0x03,                          // "b" (2-byte key), 3
			0x19, 0x03, 0xe8, 0x01,                    // 1000 (3-byte key), 1
			0x62, 0x61, 0x61, 0x02,                    // "aa" (3-byte key), 2
		]
		#expect(map.serialize() == canonical)

		let nonCanonical: [UInt8] = [
			0xa3,
			0x62, 0x61, 0x61, 0x02,
			0x19, 0x03, 0xe8, 0x01,
			0x61, 0x62, 0x03,
		]
		#expect(try CBORValue.parse(nonCanonical).serialize() == canonical)
	}

	@Test func roundTripsNestedDocuments() throws {
		let document: CBORValue = .map([
			.int(1): .text("ok"),
			.int(-7): .array([.unsigned(0), .bool(true), .null, .bytes([0xde, 0xad])]),
		])
		let bytes = document.serialize()
		#expect(try CBORValue.parse(bytes) == document)
		#expect(try CBORValue.parse(bytes).serialize() == bytes)
	}

	@Test func parsePrefixReportsConsumption() throws {
		let bytes: [UInt8] = [0x81, 0x01, 0xff]
		let (array, consumed) = try CBORValue.parsePrefix(bytes, at: 0)
		#expect(array == .array([.unsigned(1)]))
		#expect(consumed == 2)

		let (scalar, scalarConsumed) = try CBORValue.parsePrefix(bytes, at: 1)
		#expect(scalar == .unsigned(1))
		#expect(scalarConsumed == 1)
	}
}
