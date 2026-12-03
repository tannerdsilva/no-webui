import Foundation
import Testing
import WebUICore
@testable import WebUIPasskey

// MARK: - hex

/// strict lowercase-or-uppercase hex to bytes; the nist vector and the
/// independent jwk are written as hex, and a typo must not silently become a
/// shorter buffer.
private enum FixtureHex {
	static func bytes(_ text: String) throws -> [UInt8] {
		guard text.count % 2 == 0 else { throw FixtureError.malformed("odd-length hex") }
		var bytes: [UInt8] = []
		bytes.reserveCapacity(text.count / 2)
		var index = text.startIndex
		while index < text.endIndex {
			let next = text.index(index, offsetBy: 2)
			guard let byte = UInt8(text[index..<next], radix: 16) else {
				throw FixtureError.malformed("non-hex byte in \(text)")
			}
			bytes.append(byte)
			index = next
		}
		return bytes
	}

	static func hex(_ bytes: [UInt8]) -> String {
		let table = Array("0123456789abcdef".utf8)
		var out: [UInt8] = []
		out.reserveCapacity(bytes.count * 2)
		for byte in bytes {
			out.append(table[Int(byte >> 4)])
			out.append(table[Int(byte & 0x0f)])
		}
		return String(decoding: out, as: UTF8.self)
	}
}

// MARK: - fixtures

private enum FixtureError: Swift.Error, CustomStringConvertible {
	/// a fixture file the generator owns is absent or unreadable.
	case missing(String)
	/// a fixture file exists but does not carry the shape the test needs.
	case malformed(String)

	var description: String {
		switch self {
		case .missing(let name):
			return "fixture \(name) is missing — run `node designer/passkey-fixtures.mjs`"
		case .malformed(let detail):
			return "fixture is malformed: \(detail)"
		}
	}
}

/// where the committed fixtures live, relative to this file.
///
/// the generator writes them beside the test source; `Bundle.module` is tried
/// first because that is how a packaged runner sees them, and the source path
/// is the fallback for runners that do not vend the test bundle.
private let fixtureDirectory = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.appendingPathComponent("Fixtures")

private func loadFixture(_ name: String) throws -> [UInt8] {
	if let url = Bundle.module.url(forResource: name, withExtension: nil),
	   let data = try? Data(contentsOf: url) {
		return [UInt8](data)
	}
	if let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"),
	   let data = try? Data(contentsOf: url) {
		return [UInt8](data)
	}
	let url = fixtureDirectory.appendingPathComponent(name)
	guard FileManager.default.fileExists(atPath: url.path) else {
		throw FixtureError.missing(name)
	}
	return [UInt8](try Data(contentsOf: url))
}

/// the independent public key the generator derived from the virtual
/// authenticator's pkcs#8 private key — never from the attestation object.
private struct IndependentPublicKey {
	let x: [UInt8]
	let y: [UInt8]

	init(json: [UInt8]) throws {
		guard let text = String(validating: json, as: UTF8.self),
		      let value = try? JSONValue.parse(text),
		      case .object(let object) = value,
		      case .string(let xHex)? = object["x"],
		      case .string(let yHex)? = object["y"]
		else {
			throw FixtureError.malformed("public-key.json")
		}
		self.x = try FixtureHex.bytes(xHex)
		self.y = try FixtureHex.bytes(yHex)
		guard self.x.count == 32, self.y.count == 32 else {
			throw FixtureError.malformed("public-key.json coordinates are not 32 bytes")
		}
	}
}

// MARK: - nist vector

/// rfc 6979 a.2.5: p-256, sha-256, message "sample".
///
/// the values were verified independently in a browser's webcrypto this
/// session. a failure here means the adapter is wrong, not the vector.
private enum NIST {
	static let message = Array("sample".utf8)
	static let x = "60FED4BA255A9D31C961EB74C6356D68C049B8923B61FA6CE669622E60F29FB6"
	static let y = "7903FE1008B8BC99A41AE9E95628BC64F2F1B20C2D7E9F5177A3C294D4462299"
	static let r = "EFD48B2AACB6A8FD1140DD9CD45E81D69D2C877B56AAF991C34D0EA84EAF3716"
	static let s = "F7CB1C942D657C41D436C7A1B6E29F65F3E900DBB9AFF4064DC4AB2F843ACDA8"

	static func key(x: [UInt8]? = nil, y: [UInt8]? = nil) throws -> COSEPublicKey {
		try COSEPublicKey(cbor: .map([
			.int(1): .unsigned(2),
			.int(3): .negative(-7),
			.int(-1): .unsigned(1),
			.int(-2): .bytes(x ?? FixtureHex.bytes(Self.x)),
			.int(-3): .bytes(y ?? FixtureHex.bytes(Self.y)),
		]))
	}

	/// the signature as the browser emits it: der, with a 0x00 pad whenever a
	/// scalar's high bit would otherwise read as a sign bit.
	static func signature() throws -> [UInt8] {
		try derSequence(
			r: FixtureHex.bytes(Self.r),
			s: FixtureHex.bytes(Self.s)
		)
	}
}

// MARK: - der

private func derInteger(_ value: [UInt8]) -> [UInt8] {
	var magnitude = value
	while magnitude.count > 1 && magnitude[0] == 0x00 { magnitude.removeFirst() }
	if magnitude[0] & 0x80 != 0 { magnitude.insert(0x00, at: 0) }
	// every integer here is 32 or 33 bytes, so the length is always der's
	// short form.
	return [0x02, UInt8(magnitude.count)] + magnitude
}

private func derSequence(r: [UInt8], s: [UInt8]) -> [UInt8] {
	let body = derInteger(r) + derInteger(s)
	return [0x30, UInt8(body.count)] + body
}

// MARK: - ceremony harness

// chromium refuses an ip literal as a webauthn rp id ("This is an invalid
// domain."), so the fixtures are minted at the loopback domain `localhost`.
private let fixtureRpID = "localhost"
private let fixtureOrigin = "http://localhost:9096"
private let fixtureIdentityID = "fixture-user"
private let fixtureSession: [UInt8] = Array("fixture-session".utf8)
private let fixtureStart: Epoch = 1_700_000_000
private let fixtureChallengeTTL: UInt64 = 300

private struct FixtureHarness: Sendable {
	let party: PasskeyRelyingParty
	let challenges: InMemoryPasskeyChallengeStore
	let credentials: InMemoryPasskeyCredentialStore
}

/// a real relying party over real stores with the real verifier: the only
/// stubbed thing is the clock.
private func makeFixtureHarness() throws -> FixtureHarness {
	let challenges = InMemoryPasskeyChallengeStore(now: { fixtureStart })
	let credentials = InMemoryPasskeyCredentialStore()
	let party = try PasskeyRelyingParty(
		rpID: fixtureRpID,
		rpName: "WebUI Fixtures",
		origin: fixtureOrigin,
		credentials: credentials,
		challenges: challenges,
		verifier: RawP256Verifier(),
		now: { fixtureStart }
	)
	return FixtureHarness(party: party, challenges: challenges, credentials: credentials)
}

private func fixtureUser() throws -> PasskeyUser {
	try PasskeyUser(
		id: Array(fixtureIdentityID.utf8),
		name: "fixture",
		displayName: "WebUI Fixture"
	)
}

/// seed the challenge store with the exact value the browser signed over.
///
/// the ceremony consumes a challenge; it never mints one on this path, so the
/// test can prove the verifier without pretending the clock and the csprng
/// produced the fixture's bytes.
private func seedChallenge(
	_ harness: FixtureHarness,
	value: [UInt8],
	ceremony: PasskeyCeremony,
	pendingUser: PendingRegistration?,
	key: String
) async throws {
	try await harness.challenges.issue(
		PasskeyChallenge(
			value: value,
			ceremony: ceremony,
			binding: ceremony == .registration ? .session(fixtureSession) : .anonymous,
			expiresAt: fixtureStart + fixtureChallengeTTL,
			pendingUser: pendingUser
		),
		key: key
	)
}

/// register the committed fixture credential, returning what the ceremony
/// stored plus the raw fixture values a caller asserts against.
private func registerFixture(
	_ harness: FixtureHarness
) async throws -> (response: RegistrationResponse, registration: PasskeyRegistration) {
	let response = try RegistrationResponse(json: loadFixture("registration.json"))
	let clientData = try ClientData(json: response.clientDataJSON)
	try await seedChallenge(
		harness,
		value: clientData.challenge,
		ceremony: .registration,
		pendingUser: PendingRegistration(identityID: fixtureIdentityID, user: fixtureUser()),
		key: "enroll"
	)
	let registration = try await harness.party.finishRegistration(
		response,
		binding: .session(fixtureSession)
	)
	return (response, registration)
}

// MARK: - assertion documents

/// rebuild an assertion response document around a tampered signature.
///
/// `AssertionResponse` has no public memberwise init — the wire is the only
/// door — so a tamper case re-serializes the browser's own bytes in the
/// `PublicKeyCredential.toJSON()` shape the parser accepts.
private func assertionDocument(
	credentialID: [UInt8],
	clientData: [UInt8],
	authenticatorData: [UInt8],
	signature: [UInt8],
	userHandle: [UInt8]?
) throws -> [UInt8] {
	let encodedID = Base64.encodeURL(credentialID)
	var response: [String: JSONValue] = [
		"clientDataJSON": .string(Base64.encodeURL(clientData)),
		"authenticatorData": .string(Base64.encodeURL(authenticatorData)),
		"signature": .string(Base64.encodeURL(signature)),
	]
	if let userHandle {
		response["userHandle"] = .string(Base64.encodeURL(userHandle))
	}
	let document: [String: JSONValue] = [
		"id": .string(encodedID),
		"rawId": .string(encodedID),
		"type": .string("public-key"),
		"response": .object(response),
		"clientExtensionResults": .object([:]),
	]
	return Array(JSONValue.object(document).serialize().utf8)
}

// MARK: - P256VectorTests

@Suite struct P256VectorTests {

	// MARK: - the nist vector

	@Test func verifiesTheNistP256Sha256Vector() throws {
		try RawP256Verifier().verifyES256(
			signature: try NIST.signature(),
			message: NIST.message,
			key: try NIST.key()
		)
	}

	@Test func refusesASignatureWithOneFlippedByte() throws {
		var signature = try NIST.signature()
		signature[signature.count - 1] ^= 0x01
		#expect(throws: P256VerificationError.verificationFailed) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesASwappedPublicKey() throws {
		// (y, x) is not a point on p-256 for this vector — measured, not
		// assumed — so the refusal is the key one, before any signature math.
		#expect(throws: P256VerificationError.invalidPublicKey) {
			try RawP256Verifier().verifyES256(
				signature: try NIST.signature(),
				message: NIST.message,
				key: try NIST.key(x: FixtureHex.bytes(NIST.y), y: FixtureHex.bytes(NIST.x))
			)
		}
	}

	@Test func refusesAThirtyThreeByteScalar() throws {
		// a 33-byte magnitude that does not start with a pad byte: der allows
		// it, ecdsa on p-256 does not.
		var r: [UInt8] = [0x01]
		r.append(contentsOf: [UInt8](repeating: 0x11, count: 32))
		let signature = try derSequence(r: r, s: FixtureHex.bytes(NIST.s))
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesATruncatedSignature() throws {
		var signature = try NIST.signature()
		signature.removeLast()
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesANegativeScalar() throws {
		// the same r, but without the 0x00 pad der requires once the high bit
		// is set: the first content byte reads as a sign bit.
		let r = try FixtureHex.bytes(NIST.r)
		let body: [UInt8] = [0x02, UInt8(r.count)] + r + derInteger(try FixtureHex.bytes(NIST.s))
		let signature: [UInt8] = [0x30, UInt8(body.count)] + body
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesAnIndefiniteLength() throws {
		// der's indefinite form (`0x80`) has no terminator in a signature
		// buffer; it is refused before any content is read.
		let signature: [UInt8] = [0x30, 0x80] + (try NIST.signature().dropFirst(2))
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesAnOverLongLength() throws {
		// `0x81 0x08` is the long form of 8: a value that fits the short form
		// is an alternate spelling, and alternate spellings are refused.
		var signature = try NIST.signature()
		signature[1] = 0x81
		signature.insert(0x08, at: 2)
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func refusesTrailingBytes() throws {
		var signature = try NIST.signature()
		signature.append(0x00)
		#expect(throws: P256VerificationError.invalidSignatureEncoding) {
			try RawP256Verifier().verifyES256(
				signature: signature,
				message: NIST.message,
				key: try NIST.key()
			)
		}
	}

	@Test func acceptsAScalarWithOneLeadingZeroPad() throws {
		// the nist r has its high bit set, so `derInteger` emitted the 0x00 pad
		// the adapter must strip; prove the stripped form is exactly 32 bytes.
		let r = try FixtureHex.bytes(NIST.r)
		#expect(r.count == 32 && r[0] & 0x80 != 0)
		let padded = derInteger(r)
		#expect(padded.count == 2 + 33 && padded[2] == 0x00)
		try RawP256Verifier().verifyES256(
			signature: try NIST.signature(),
			message: NIST.message,
			key: try NIST.key()
		)
	}

	// MARK: - browser fixtures

	@Test func registrationFixtureVerifiesAndStoresTheCredential() async throws {
		let harness = try makeFixtureHarness()
		let (response, registration) = try await registerFixture(harness)
		let attestation = try PasskeyAttestation.parse(response.attestationObject)
		let authData = try AuthenticatorData.parse(attestation.authData)
		let independent = try IndependentPublicKey(json: loadFixture("public-key.json"))

		#expect(registration.credential.credentialID == response.credentialID)
		#expect(registration.credential.identityID == fixtureIdentityID)
		#expect(registration.credential.userHandle == Array(fixtureIdentityID.utf8))
		#expect(registration.credential.signCount == authData.signCount)
		#expect(registration.credential.backupEligible == authData.flags.contains(.backupEligible))
		#expect(registration.credential.backedUp == authData.flags.contains(.backedUp))
		#expect(registration.credential.publicKey.algorithm == .es256)
		#expect(registration.credential.publicKey.x == independent.x)
		#expect(registration.credential.publicKey.y == independent.y)
		#expect(registration.attestationFormat == "none")
	}

	@Test func assertionFixtureVerifiesAgainstTheStoredCredential() async throws {
		let harness = try makeFixtureHarness()
		let (registered, _) = try await registerFixture(harness)
		let assertion = try AssertionResponse(json: loadFixture("assertion.json"))
		let clientData = try ClientData(json: assertion.clientDataJSON)
		let authData = try AuthenticatorData.parse(assertion.authenticatorData)

		#expect(assertion.credentialID == registered.credentialID)
		#expect(clientData.type == "webauthn.get")
		#expect(clientData.origin == fixtureOrigin)

		try await seedChallenge(
			harness,
			value: clientData.challenge,
			ceremony: .authentication,
			pendingUser: nil,
			key: "login"
		)
		let assertionResult = try await harness.party.finishAuthentication(assertion)

		#expect(assertionResult.identityID == fixtureIdentityID)
		#expect(assertionResult.credentialID == registered.credentialID)
		#expect(assertionResult.userHandle == Array(fixtureIdentityID.utf8))
		#expect(assertionResult.signCount == authData.signCount)
		#expect(assertionResult.userVerified == authData.flags.contains(.userVerified))
	}

	@Test func aTamperedAssertionSignatureIsRefused() async throws {
		let harness = try makeFixtureHarness()
		_ = try await registerFixture(harness)
		let assertion = try AssertionResponse(json: loadFixture("assertion.json"))
		let clientData = try ClientData(json: assertion.clientDataJSON)
		var signature = assertion.signature
		signature[signature.count - 1] ^= 0x01
		let tampered = try AssertionResponse(json: assertionDocument(
			credentialID: assertion.credentialID,
			clientData: assertion.clientDataJSON,
			authenticatorData: assertion.authenticatorData,
			signature: signature,
			userHandle: assertion.userHandle
		))
		try await seedChallenge(
			harness,
			value: clientData.challenge,
			ceremony: .authentication,
			pendingUser: nil,
			key: "login"
		)
		await #expect(throws: P256VerificationError.verificationFailed) {
			try await harness.party.finishAuthentication(tampered)
		}
	}

	// MARK: - the generator

	@Test func missingFixtureNamesTheGeneratorCommand() throws {
		do {
			_ = try loadFixture("no-such-fixture.json")
			Issue.record("a missing fixture must throw")
		} catch {
			let message = String(describing: error)
			#expect(message.contains("node designer/passkey-fixtures.mjs"))
		}
	}
}
