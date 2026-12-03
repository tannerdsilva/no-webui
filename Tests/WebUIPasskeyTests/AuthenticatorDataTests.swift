import Testing
@testable import WebUIPasskey

private let authRpIdHash: [UInt8] = (0..<32).map { UInt8($0) }
private let authAAGUID: [UInt8] = [UInt8](repeating: 0x11, count: 16)
private let authCredentialID: [UInt8] = (0..<16).map { UInt8(0x80 + $0) }

/// the header every authenticator data starts with: 32-byte rp id hash,
/// one flags byte, and a big-endian sign count.
private func authHeader(flags: UInt8, signCount: UInt32 = 0) -> [UInt8] {
	var out = authRpIdHash
	out.append(flags)
	out.append(UInt8(truncatingIfNeeded: signCount >> 24))
	out.append(UInt8(truncatingIfNeeded: signCount >> 16))
	out.append(UInt8(truncatingIfNeeded: signCount >> 8))
	out.append(UInt8(truncatingIfNeeded: signCount))
	return out
}

private func authCOSEKey() -> [UInt8] {
	CBORValue.map([
		.int(1): .unsigned(2),
		.int(3): .negative(-7),
		.int(-1): .unsigned(1),
		.int(-2): .bytes((0..<32).map { UInt8($0) }),
		.int(-3): .bytes([UInt8](repeating: 0x42, count: 32)),
	]).serialize()
}

private func attestedTail(
	credentialID: [UInt8] = authCredentialID,
	key: [UInt8]? = nil
) -> [UInt8] {
	var out = authAAGUID
	out.append(UInt8(credentialID.count >> 8))
	out.append(UInt8(credentialID.count & 0xff))
	out.append(contentsOf: credentialID)
	out.append(contentsOf: key ?? authCOSEKey())
	return out
}

/// a map whose encoded key order is deliberately not canonical: the text key
/// `z` is written before the integer key `1`. parsing accepts it; serializing
/// would reorder it. the signed message must keep the wire bytes.
private let nonCanonicalExtensions: [UInt8] = [0xa2, 0x61, 0x7a, 0x01, 0x01, 0x02]

@Suite struct AuthenticatorDataTests {

	// MARK: - the minimal header

	@Test func parsesMinimalAuthenticatorData() throws {
		let bytes = authHeader(flags: 0x00)
		let data = try AuthenticatorData.parse(bytes)
		#expect(data.rpIdHash == authRpIdHash)
		#expect(data.flags.isEmpty)
		#expect(data.signCount == 0)
		#expect(data.attestedCredentialData == nil)
		#expect(data.extensions == nil)
		#expect(data.rawBytes == bytes)
	}

	@Test func decodesEachFlag() throws {
		let userPresent = try AuthenticatorData.parse(authHeader(flags: 0x01))
		#expect(userPresent.flags.contains(.userPresent))
		#expect(!userPresent.flags.contains(.userVerified))

		let userVerified = try AuthenticatorData.parse(authHeader(flags: 0x04))
		#expect(userVerified.flags.contains(.userVerified))
		#expect(!userVerified.flags.contains(.backupEligible))

		let backupEligible = try AuthenticatorData.parse(authHeader(flags: 0x08))
		#expect(backupEligible.flags.contains(.backupEligible))
		#expect(!backupEligible.flags.contains(.backedUp))

		let backedUp = try AuthenticatorData.parse(authHeader(flags: 0x10))
		#expect(backedUp.flags.contains(.backedUp))
		#expect(!backedUp.flags.contains(.userPresent))
	}

	@Test func decodesCombinedUserFlags() throws {
		let data = try AuthenticatorData.parse(authHeader(flags: 0x1d))
		#expect(data.flags == [.userPresent, .userVerified, .backupEligible, .backedUp])
	}

	@Test func decodesSignCountBigEndian() throws {
		#expect(try AuthenticatorData.parse(authHeader(flags: 0, signCount: 7)).signCount == 7)
		#expect(try AuthenticatorData.parse(authHeader(flags: 0, signCount: 0x0000_0102)).signCount == 0x102)
		#expect(try AuthenticatorData.parse(authHeader(flags: 0, signCount: .max)).signCount == UInt32.max)
	}

	// MARK: - attested credential data

	@Test func parsesAttestedCredentialData() throws {
		let bytes = authHeader(flags: 0x41, signCount: 1) + attestedTail()
		let data = try AuthenticatorData.parse(bytes)
		let attested = try #require(data.attestedCredentialData)
		#expect(attested.aaguid == authAAGUID)
		#expect(attested.credentialID == authCredentialID)
		#expect(attested.publicKey.algorithm == .es256)
		#expect(attested.publicKey.x == (0..<32).map { UInt8($0) })
		#expect(attested.publicKey.y == [UInt8](repeating: 0x42, count: 32))
		#expect(data.rawBytes == bytes)
	}

	@Test func acceptsMaximumLengthCredentialID() throws {
		let credentialID = [UInt8](repeating: 0x5a, count: 1023)
		let bytes = authHeader(flags: 0x41) + attestedTail(credentialID: credentialID)
		let data = try AuthenticatorData.parse(bytes)
		#expect(data.attestedCredentialData?.credentialID == credentialID)
	}

	@Test func rejectsZeroLengthCredentialID() {
		let bytes = authHeader(flags: 0x41) + attestedTail(credentialID: [])
		#expect(throws: AuthenticatorDataError.invalidCredentialIDLength(0)) {
			try AuthenticatorData.parse(bytes)
		}
	}

	@Test func rejectsCredentialIDLongerThan1023() {
		var tail = authAAGUID
		tail.append(0x04)
		tail.append(0x00)
		#expect(throws: AuthenticatorDataError.invalidCredentialIDLength(1024)) {
			try AuthenticatorData.parse(authHeader(flags: 0x41) + tail)
		}
	}

	@Test func rejectsAttestedFlagWithoutData() {
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(authHeader(flags: 0x40))
		}
	}

	// MARK: - extensions

	@Test func parsesExtensionsMap() throws {
		let bytes = authHeader(flags: 0x80) + [0xa1, 0x01, 0x02]
		let data = try AuthenticatorData.parse(bytes)
		#expect(data.extensions == .map([.int(1): .unsigned(2)]))
	}

	@Test func rejectsExtensionFlagWithoutData() {
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(authHeader(flags: 0x80))
		}
	}

	@Test func rejectsNonMapExtensions() {
		#expect(throws: AuthenticatorDataError.invalidExtensions) {
			try AuthenticatorData.parse(authHeader(flags: 0x80) + [0x01])
		}
	}

	@Test func rejectsTrailingBytes() {
		#expect(throws: AuthenticatorDataError.trailingBytes(1)) {
			try AuthenticatorData.parse(authHeader(flags: 0) + [0x00])
		}
	}

	// MARK: - truncation

	@Test func rejectsEveryTruncatedPrefix() throws {
		let bytes = authHeader(flags: 0xc1, signCount: 1)
			+ attestedTail()
			+ nonCanonicalExtensions
		#expect(try AuthenticatorData.parse(bytes).attestedCredentialData != nil)
		for count in 0..<bytes.count {
			let prefix = Array(bytes.prefix(count))
			#expect(throws: (any Error).self) {
				try AuthenticatorData.parse(prefix)
			}
		}
	}

	@Test func rejectsTruncationAtEachFieldBoundary() {
		let header = authHeader(flags: 0x41)
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(Array(header.prefix(36)))
		}
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(header + Array(authAAGUID.prefix(8)))
		}
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(header + authAAGUID)
		}
		#expect(throws: AuthenticatorDataError.truncated) {
			try AuthenticatorData.parse(header + authAAGUID + [0x00, 0x10] + Array(authCredentialID.prefix(4)))
		}
		#expect(throws: CBORValue.Error.truncated) {
			try AuthenticatorData.parse(header + authAAGUID + [0x00, 0x10] + authCredentialID)
		}
		#expect(throws: CBORValue.Error.truncated) {
			try AuthenticatorData.parse(header + authAAGUID + [0x00, 0x10] + authCredentialID + Array(authCOSEKey().prefix(10)))
		}
	}

	// MARK: - the signed message

	@Test func signedMessageAppendsTheDigestToTheRawBytes() throws {
		let bytes = authHeader(flags: 0xc1, signCount: 3)
			+ attestedTail()
			+ nonCanonicalExtensions
		let data = try AuthenticatorData.parse(bytes)
		let digest = [UInt8](repeating: 0xab, count: 32)
		let message = data.signedMessage(clientDataHash: digest)
		#expect(message == bytes + digest)
		#expect(message.count == bytes.count + 32)
		#expect(Array(message.suffix(32)) == digest)
	}

	@Test func signedMessageKeepsNonCanonicalExtensionBytes() throws {
		let bytes = authHeader(flags: 0x80) + nonCanonicalExtensions
		let data = try AuthenticatorData.parse(bytes)
		let digest = [UInt8](repeating: 0xcd, count: 32)
		let extensionValue = try #require(data.extensions)
		let canonical = authHeader(flags: 0x80) + extensionValue.serialize()
		#expect(canonical != bytes)
		#expect(data.signedMessage(clientDataHash: digest) == bytes + digest)
		#expect(data.signedMessage(clientDataHash: digest) != canonical + digest)
	}

	@Test func reportsMultiByteTrailingBytes() {
		let bytes = authHeader(flags: 0) + [0xaa, 0xbb]
		#expect(throws: AuthenticatorDataError.trailingBytes(2)) {
			try AuthenticatorData.parse(bytes)
		}
	}
}
