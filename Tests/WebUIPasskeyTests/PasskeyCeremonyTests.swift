import RAW_sha256
import Synchronization
import Testing
import WebUICore
@testable import WebUIPasskey

// MARK: - fixtures
//
// every fixture is built from bytes and from rawdog directly — never from the
// implementation under test — so a wrong `PasskeyHash` cannot make its own
// expectations pass. the rp id hash and the signed message are recomputed here.

private func testSHA256(_ bytes: [UInt8]) -> [UInt8] {
	var hasher = RAW_sha256.Hasher()
	bytes.withUnsafeBytes { buffer in
		hasher.update(buffer)
	}
	var digest = [UInt8](repeating: 0, count: 32)
	let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
		guard let base = buffer.baseAddress else { return false }
		do {
			try hasher.finish(into: base)
			return true
		} catch {
			return false
		}
	}
	precondition(finished, "fixture sha-256 failed on a 32-byte buffer")
	return digest
}

private let testRpID = "example.com"
private let testOrigin = "https://example.com"
private let testIdentityID = "user-1"
private let testStart: Epoch = 1_700_000_000
private let testSessionBytes: [UInt8] = Array("session-1".utf8)
private let testOtherSessionBytes: [UInt8] = Array("session-2".utf8)
private let testCredentialID: [UInt8] = (0..<16).map { UInt8(0x40 + $0) }
private let testAAGUID: [UInt8] = [UInt8](repeating: 0xAA, count: 16)
private let testSignature: [UInt8] = [0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x01]

private let flagUP: UInt8 = 0x01
private let flagUV: UInt8 = 0x04
private let flagBE: UInt8 = 0x08
private let flagBS: UInt8 = 0x10
private let flagAT: UInt8 = 0x40

private let testKeyCBOR: CBORValue = .map([
	.int(1): .unsigned(2),
	.int(3): .negative(-7),
	.int(-1): .unsigned(1),
	.int(-2): .bytes([UInt8](repeating: 0x11, count: 32)),
	.int(-3): .bytes([UInt8](repeating: 0x22, count: 32)),
])

private enum FixtureError: Swift.Error {
	case missingChallenge
	case notAnObject
}

/// a clock the test moves by hand; the party and the store read it through the
/// `@Sendable` closures they were constructed with.
private final class TestClock: Sendable {
	private let storage: Mutex<Epoch>

	init(_ start: Epoch) {
		self.storage = Mutex(start)
	}

	var now: Epoch { storage.withLock { $0 } }

	func advance(_ seconds: UInt64) {
		storage.withLock { $0 += seconds }
	}
}

/// the injected verifier: records every call and can be told to refuse.
///
/// it is the only signature check any P4 test exercises — no test here claims
/// ecdsa correctness (that is P5's `RawP256Verifier`).
private final class StubVerifier: PasskeySignatureVerifier, Sendable {
	struct Call: Sendable, Equatable {
		let signature: [UInt8]
		let message: [UInt8]
		let key: COSEPublicKey
	}

	private struct State: Sendable {
		var calls: [Call] = []
		var refusal: PasskeyError?
	}

	private let state = Mutex<State>(State())

	var calls: [Call] { state.withLock { $0.calls } }

	func refuse(_ error: PasskeyError) {
		state.withLock { $0.refusal = error }
	}

	func verifyES256(signature: [UInt8], message: [UInt8], key: COSEPublicKey) throws {
		state.withLock {
			$0.calls.append(Call(signature: signature, message: message, key: key))
		}
		if let refusal = state.withLock({ $0.refusal }) { throw refusal }
	}
}

/// a credential store whose lookup reports the credential as it stood *before*
/// a concurrent assertion moved the counter. every other door is the real store,
/// so `recordAssertion`'s compare-and-set is exercised against live state while
/// the ceremony's read is stale — exactly the race the CAS exists for.
private final class StaleReadCredentialStore: PasskeyCredentialStore, Sendable {
	private let inner: InMemoryPasskeyCredentialStore
	private let snapshot: PasskeyCredential

	init(inner: InMemoryPasskeyCredentialStore, snapshot: PasskeyCredential) {
		self.inner = inner
		self.snapshot = snapshot
	}

	func save(_ credential: PasskeyCredential) async throws {
		try await inner.save(credential)
	}

	func credential(id: [UInt8]) async throws -> PasskeyCredential? {
		if id == snapshot.credentialID { return snapshot }
		return try await inner.credential(id: id)
	}

	func credentials(forUserHandle userHandle: [UInt8]) async throws -> [PasskeyCredential] {
		try await inner.credentials(forUserHandle: userHandle)
	}

	func credentials(forIdentity identityID: String) async throws -> [PasskeyCredential] {
		try await inner.credentials(forIdentity: identityID)
	}

	func recordAssertion(
		credentialID: [UInt8], expected: UInt32, new: UInt32, at: Epoch
	) async throws -> Bool {
		try await inner.recordAssertion(
			credentialID: credentialID,
			expected: expected,
			new: new,
			at: at
		)
	}

	func delete(id: [UInt8]) async throws {
		try await inner.delete(id: id)
	}
}

private struct Harness: Sendable {
	let party: PasskeyRelyingParty
	let clock: TestClock
	let credentials: InMemoryPasskeyCredentialStore
	let challenges: InMemoryPasskeyChallengeStore
	let verifier: StubVerifier
}

private func makeHarness(
	userVerification: UserVerificationRequirement = .required,
	maxOutstandingPerKey: Int = 5
) throws -> Harness {
	let clock = TestClock(testStart)
	let credentials = InMemoryPasskeyCredentialStore()
	let challenges = InMemoryPasskeyChallengeStore(
		now: { clock.now },
		maxOutstandingPerKey: maxOutstandingPerKey
	)
	let verifier = StubVerifier()
	let party = try PasskeyRelyingParty(
		rpID: testRpID,
		rpName: "WebUI Test",
		origin: testOrigin,
		credentials: credentials,
		challenges: challenges,
		verifier: verifier,
		userVerification: userVerification,
		now: { clock.now }
	)
	return Harness(
		party: party,
		clock: clock,
		credentials: credentials,
		challenges: challenges,
		verifier: verifier
	)
}

private func makeParty(rpID: String = testRpID, origin: String = testOrigin) throws -> PasskeyRelyingParty {
	let clock = TestClock(testStart)
	return try PasskeyRelyingParty(
		rpID: rpID,
		rpName: "WebUI Test",
		origin: origin,
		credentials: InMemoryPasskeyCredentialStore(),
		challenges: InMemoryPasskeyChallengeStore(now: { clock.now }),
		verifier: StubVerifier(),
		now: { clock.now }
	)
}

private func optionsObject(_ json: String) throws -> [String: JSONValue] {
	guard case .object(let object) = try JSONValue.parse(json) else {
		throw FixtureError.notAnObject
	}
	return object
}

private func optionChallenge(_ json: String) throws -> [UInt8] {
	guard case .string(let encoded)? = try optionsObject(json)["challenge"],
	      let bytes = Base64.decodeURL(encoded) else {
		throw FixtureError.missingChallenge
	}
	return bytes
}

private func makeUser(
	identityID: String = testIdentityID,
	name: String = "alice"
) throws -> PasskeyUser {
	try PasskeyUser(id: PasskeyUser.handle(for: identityID), name: name, displayName: name)
}

private func makeCredential(
	credentialID: [UInt8],
	identityID: String = testIdentityID,
	userHandle: [UInt8]? = nil,
	signCount: UInt32 = 0,
	backupEligible: Bool = false,
	backedUp: Bool = false,
	transports: Set<AuthenticatorTransport> = [.internal]
) throws -> PasskeyCredential {
	PasskeyCredential(
		credentialID: credentialID,
		identityID: identityID,
		userHandle: userHandle ?? PasskeyUser.handle(for: identityID),
		publicKey: try COSEPublicKey(cbor: testKeyCBOR),
		signCount: signCount,
		transports: transports,
		aaguid: testAAGUID,
		backupEligible: backupEligible,
		backedUp: backedUp,
		createdAt: testStart,
		lastUsedAt: testStart
	)
}

private func clientDataJSON(
	type: String,
	challenge: [UInt8],
	origin: String = testOrigin,
	crossOrigin: Bool = false
) -> [UInt8] {
	Array(
		JSONValue.object([
			"type": .string(type),
			"challenge": .string(Base64.encodeURL(challenge)),
			"origin": .string(origin),
			"crossOrigin": .bool(crossOrigin),
		]).serialize().utf8
	)
}

private func makeAuthenticatorData(
	rpIDHash: [UInt8]? = nil,
	flags: UInt8,
	signCount: UInt32 = 0,
	credentialID: [UInt8] = testCredentialID,
	aaguid: [UInt8] = testAAGUID,
	attestedKey: CBORValue = testKeyCBOR,
	trailing: [UInt8] = []
) -> [UInt8] {
	var out = rpIDHash ?? testSHA256(Array(testRpID.utf8))
	out.append(flags)
	out.append(UInt8(truncatingIfNeeded: signCount >> 24))
	out.append(UInt8(truncatingIfNeeded: signCount >> 16))
	out.append(UInt8(truncatingIfNeeded: signCount >> 8))
	out.append(UInt8(truncatingIfNeeded: signCount))
	// attested credential data follows only when the AT flag says so: a
	// fixture that appended it unconditionally would exercise the parser's
	// trailing-bytes check instead of the flag's meaning.
	if flags & flagAT != 0 {
		out.append(contentsOf: aaguid)
		out.append(UInt8(truncatingIfNeeded: credentialID.count >> 8))
		out.append(UInt8(truncatingIfNeeded: credentialID.count))
		out.append(contentsOf: credentialID)
		out.append(contentsOf: attestedKey.serialize())
	}
	out.append(contentsOf: trailing)
	return out
}

private func makeAttestationObject(
	authData: [UInt8],
	format: String = "none",
	statement: [CBORKey: CBORValue] = [:]
) -> [UInt8] {
	CBORValue.map([
		.text("fmt"): .text(format),
		.text("attStmt"): .map(statement),
		.text("authData"): .bytes(authData),
	]).serialize()
}

private func credentialDocument(
	credentialID: [UInt8],
	response: [String: JSONValue]
) -> [UInt8] {
	Array(
		JSONValue.object([
			"id": .string(Base64.encodeURL(credentialID)),
			"rawId": .string(Base64.encodeURL(credentialID)),
			"type": .string("public-key"),
			"response": .object(response),
		]).serialize().utf8
	)
}

private func makeRegistrationResponse(
	credentialID: [UInt8] = testCredentialID,
	clientData: [UInt8],
	attestationObject: [UInt8],
	transports: [String] = ["internal", "hybrid"]
) -> [UInt8] {
	credentialDocument(
		credentialID: credentialID,
		response: [
			"clientDataJSON": .string(Base64.encodeURL(clientData)),
			"attestationObject": .string(Base64.encodeURL(attestationObject)),
			"transports": .array(transports.map { .string($0) }),
		]
	)
}

private func makeAssertionResponse(
	credentialID: [UInt8] = testCredentialID,
	clientData: [UInt8],
	authenticatorData: [UInt8],
	signature: [UInt8] = testSignature,
	userHandle: [UInt8]? = nil
) -> [UInt8] {
	var response: [String: JSONValue] = [
		"clientDataJSON": .string(Base64.encodeURL(clientData)),
		"authenticatorData": .string(Base64.encodeURL(authenticatorData)),
		"signature": .string(Base64.encodeURL(signature)),
	]
	if let userHandle {
		response["userHandle"] = .string(Base64.encodeURL(userHandle))
	}
	return credentialDocument(credentialID: credentialID, response: response)
}

/// begin a registration and return the ceremony plus the challenge it minted.
private func beginRegistration(
	_ harness: Harness,
	identityID: String = testIdentityID,
	binding: ChallengeBinding = .session(testSessionBytes),
	budgetKey: String = "enroll"
) async throws -> (ceremony: RegistrationCeremony, challenge: [UInt8]) {
	let ceremony = try await harness.party.beginRegistration(
		for: try makeUser(identityID: identityID),
		identityID: identityID,
		budgetKey: budgetKey,
		binding: binding
	)
	return (ceremony, try optionChallenge(ceremony.options.json))
}

/// the whole registration happy path, with the knobs a refusal test needs.
@discardableResult
private func completeRegistration(
	_ harness: Harness,
	identityID: String = testIdentityID,
	credentialID: [UInt8] = testCredentialID,
	flags: UInt8 = flagUP | flagUV | flagAT,
	signCount: UInt32 = 0,
	transports: [String] = ["internal", "hybrid"],
	binding: ChallengeBinding = .session(testSessionBytes),
	format: String = "none"
) async throws -> PasskeyRegistration {
	let begun = try await beginRegistration(harness, identityID: identityID, binding: binding)
	let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
	let authData = makeAuthenticatorData(flags: flags, signCount: signCount, credentialID: credentialID)
	let document = makeRegistrationResponse(
		credentialID: credentialID,
		clientData: clientData,
		attestationObject: makeAttestationObject(authData: authData, format: format),
		transports: transports
	)
	return try await harness.party.finishRegistration(
		try RegistrationResponse(json: document),
		binding: binding
	)
}

/// begin an assertion ceremony, discoverable or scoped to one user handle.
private func beginAuthentication(
	_ harness: Harness,
	for userHandle: [UInt8]? = nil,
	budgetKey: String = "login"
) async throws -> AuthenticationCeremony {
	if let userHandle {
		return try await harness.party.beginAuthentication(for: userHandle, budgetKey: budgetKey)
	}
	return try await harness.party.beginAuthentication(budgetKey: budgetKey)
}

/// finish an assertion ceremony with the shape a specific test needs.
@discardableResult
private func finishAssertion(
	_ harness: Harness,
	ceremony: AuthenticationCeremony,
	credentialID: [UInt8] = testCredentialID,
	signCount: UInt32,
	flags: UInt8 = flagUP | flagUV,
	userHandle: [UInt8]? = nil,
	signature: [UInt8] = testSignature,
	origin: String = testOrigin,
	type: String = "webauthn.get",
	crossOrigin: Bool = false,
	rpIDHash: [UInt8]? = nil
) async throws -> PasskeyAssertion {
	let challenge = try optionChallenge(ceremony.options.json)
	let clientData = clientDataJSON(
		type: type,
		challenge: challenge,
		origin: origin,
		crossOrigin: crossOrigin
	)
	let authData = makeAuthenticatorData(
		rpIDHash: rpIDHash,
		flags: flags,
		signCount: signCount
	)
	let document = makeAssertionResponse(
		credentialID: credentialID,
		clientData: clientData,
		authenticatorData: authData,
		signature: signature,
		userHandle: userHandle
	)
	return try await harness.party.finishAuthentication(
		try AssertionResponse(json: document)
	)
}

@Suite struct PasskeyCeremonyTests {

	// MARK: - configuration

	@Test func refusesAnRpIDThatCarriesAScheme() throws {
		#expect(throws: PasskeyConfigurationError.rpIDMustBeAHost("https://example.com")) {
			_ = try makeParty(rpID: "https://example.com")
		}
	}

	@Test func refusesAnRpIDThatCarriesAPort() throws {
		#expect(throws: PasskeyConfigurationError.rpIDMustBeAHost("example.com:443")) {
			_ = try makeParty(rpID: "example.com:443")
		}
	}

	@Test func refusesAnRpIDThatCarriesAPath() throws {
		#expect(throws: PasskeyConfigurationError.rpIDMustBeAHost("example.com/login")) {
			_ = try makeParty(rpID: "example.com/login")
		}
	}

	@Test func refusesAnOriginWithoutAScheme() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("example.com")) {
			_ = try makeParty(origin: "example.com")
		}
	}

	@Test func refusesAnOriginWithAPath() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("https://example.com/login")) {
			_ = try makeParty(origin: "https://example.com/login")
		}
	}

	@Test func refusesAnOriginWithANonNumericPort() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("https://example.com:abc")) {
			_ = try makeParty(origin: "https://example.com:abc")
		}
	}

	@Test func refusesAnOriginWithAZeroPort() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("https://example.com:0")) {
			_ = try makeParty(origin: "https://example.com:0")
		}
	}

	@Test func refusesAnOriginWithUserInfo() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("https://user@example.com")) {
			_ = try makeParty(origin: "https://user@example.com")
		}
	}

	@Test func refusesAnOriginWithWhitespace() throws {
		#expect(throws: PasskeyConfigurationError.invalidOrigin("https://exa mple.com")) {
			_ = try makeParty(origin: "https://exa mple.com")
		}
	}

	@Test func refusesAnOriginWhoseHostIsNotTheRpID() throws {
		#expect(
			throws: PasskeyConfigurationError.originHostMismatch(
				origin: "https://evil.test",
				rpID: "example.com"
			)
		) {
			_ = try makeParty(origin: "https://evil.test")
		}
	}

	@Test func acceptsAnHTTPLoopbackOrigin() async throws {
		let party = try makeParty(rpID: "127.0.0.1", origin: "http://127.0.0.1:9091")
		let ceremony = try await party.beginAuthentication(budgetKey: "login")
		let options = try optionsObject(ceremony.options.json)
		#expect(options["rpId"] == .string("127.0.0.1"))
	}

	// MARK: - user value

	@Test func refusesAUserIDOutsideTheByteBounds() throws {
		#expect(throws: PasskeyUserError.invalidIDLength(0)) {
			_ = try PasskeyUser(id: [], name: "a", displayName: "a")
		}
		#expect(throws: PasskeyUserError.invalidIDLength(65)) {
			_ = try PasskeyUser(id: [UInt8](repeating: 1, count: 65), name: "a", displayName: "a")
		}
	}

	@Test func refusesANameOverSixtyFourBytes() throws {
		let long = String(repeating: "a", count: 65)
		#expect(throws: PasskeyUserError.nameTooLong(65)) {
			_ = try PasskeyUser(id: [1], name: long, displayName: "a")
		}
		#expect(throws: PasskeyUserError.displayNameTooLong(65)) {
			_ = try PasskeyUser(id: [1], name: "a", displayName: long)
		}
	}

	@Test func userHandlesAreSixteenDomainSeparatedBytes() throws {
		let alice = PasskeyUser.handle(for: "alice")
		let bob = PasskeyUser.handle(for: "bob")
		#expect(alice.count == 16)
		#expect(alice != bob)
		let expected = Array(
			testSHA256(Array("webui.passkey.user:".utf8) + Array("alice".utf8)).prefix(16)
		)
		#expect(alice == expected)
	}

	// MARK: - ceremony kinds

	@Test func ceremonyKindsPinTheirWebauthnTypes() throws {
		#expect(RegistrationCeremony.webauthnType == "webauthn.create")
		#expect(RegistrationCeremony.defaultLabel == "Add a passkey")
		#expect(AuthenticationCeremony.webauthnType == "webauthn.get")
		#expect(AuthenticationCeremony.defaultLabel == "Sign in with a passkey")
	}

	// MARK: - beginRegistration

	@Test func beginRegistrationMintsA32ByteChallenge() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		#expect(begun.challenge.count == 32)
	}

	@Test func beginRegistrationStoresTheChallengeWithItsBindingAndPendingUser() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let stored = try await harness.challenges.consume(
			begun.challenge,
			as: .registration,
			binding: .session(testSessionBytes)
		)
		let challenge = try #require(stored)
		#expect(challenge.value == begun.challenge)
		#expect(challenge.ceremony == .registration)
		#expect(challenge.binding == .session(testSessionBytes))
		#expect(challenge.expiresAt == testStart + 300)
		#expect(challenge.pendingUser?.identityID == testIdentityID)
		#expect(challenge.pendingUser?.user == (try makeUser()))
	}

	@Test func beginRegistrationAsksForAResidentCredentialAndNoAttestation() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let options = try optionsObject(begun.ceremony.options.json)
		guard case .object(let selection)? = options["authenticatorSelection"],
		      case .object(let rp)? = options["rp"] else {
			Issue.record("options lost their rp or authenticatorSelection object")
			return
		}
		#expect(selection["residentKey"] == .string("required"))
		#expect(selection["userVerification"] == .string("required"))
		#expect(options["attestation"] == .string("none"))
		#expect(rp["id"] == .string(testRpID))
		#expect(rp["name"] == .string("WebUI Test"))
		guard case .object(let user)? = options["user"],
		      case .string(let encodedUserID)? = user["id"],
		      let userID = Base64.decodeURL(encodedUserID) else {
			Issue.record("options lost the user object")
			return
		}
		#expect(userID == PasskeyUser.handle(for: testIdentityID))
	}

	@Test func beginRegistrationExcludesStoredCredentialsInCredentialIDOrder() async throws {
		let harness = try makeHarness()
		let high: [UInt8] = [0xFF, 0x01]
		let low: [UInt8] = [0x01, 0xFF]
		try await harness.credentials.save(try makeCredential(credentialID: high))
		try await harness.credentials.save(try makeCredential(credentialID: low))
		let begun = try await beginRegistration(harness)
		let options = try optionsObject(begun.ceremony.options.json)
		guard case .array(let excluded)? = options["excludeCredentials"] else {
			Issue.record("excludeCredentials was omitted with credentials stored")
			return
		}
		let ids = excluded.compactMap { value -> [UInt8]? in
			guard case .object(let descriptor) = value,
			      case .string(let encoded)? = descriptor["id"] else { return nil }
			return Base64.decodeURL(encoded)
		}
		#expect(ids == [low, high])
	}

	// MARK: - finishRegistration

	@Test func finishRegistrationStoresTheCredential() async throws {
		let harness = try makeHarness()
		let flags = flagUP | flagUV | flagAT | flagBE | flagBS
		let registration = try await completeRegistration(
			harness,
			flags: flags,
			signCount: 9,
			transports: ["internal", "hybrid"]
		)
		let credential = registration.credential
		#expect(registration.attestationFormat == "none")
		#expect(credential.credentialID == testCredentialID)
		#expect(credential.identityID == testIdentityID)
		#expect(credential.userHandle == PasskeyUser.handle(for: testIdentityID))
		#expect(credential.aaguid == testAAGUID)
		#expect(credential.transports == [.internal, .hybrid])
		#expect(credential.backupEligible)
		#expect(credential.backedUp)
		#expect(credential.signCount == 9)
		#expect(credential.createdAt == testStart)
		#expect(credential.lastUsedAt == testStart)
		let stored = try await harness.credentials.credential(id: testCredentialID)
		#expect(stored == credential)
	}

	@Test func finishRegistrationRefusesAReplayedChallenge() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		await #expect(throws: PasskeyError.challengeRejected) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesAWrongOrigin() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(
			type: "webauthn.create",
			challenge: begun.challenge,
			origin: "https://evil.test"
		)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(
			throws: PasskeyError.originMismatch(expected: testOrigin, actual: "https://evil.test")
		) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesACrossOriginClientData() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(
			type: "webauthn.create",
			challenge: begun.challenge,
			crossOrigin: true
		)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(
			throws: PasskeyError.originMismatch(expected: testOrigin, actual: testOrigin)
		) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	/// a credential that declares anything but es256 is refused by name, not
	/// collapsed into a generic parse failure.
	@Test func finishRegistrationRefusesANonES256AttestedKey() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let wrongAlgorithm: CBORValue = .map([
			.int(1): .unsigned(2),
			.int(3): .negative(-257),
			.int(-1): .unsigned(1),
			.int(-2): .bytes([UInt8](repeating: 0x01, count: 32)),
			.int(-3): .bytes([UInt8](repeating: 0x02, count: 32)),
		])
		let authData = makeAuthenticatorData(
			flags: flagUP | flagUV | flagAT,
			credentialID: testCredentialID,
			attestedKey: wrongAlgorithm
		)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(authData: authData)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.unsupportedAlgorithm) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesANonMapAttestationStatement() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let authData = makeAuthenticatorData(
			flags: flagUP | flagUV | flagAT,
			credentialID: testCredentialID
		)
		let attestationObject = CBORValue.map([
			.text("fmt"): .text("none"),
			.text("attStmt"): .unsigned(0),
			.text("authData"): .bytes(authData),
		]).serialize()
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: attestationObject
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.malformedAuthenticatorData("attestation object")) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesAWrongCeremonyType() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.get", challenge: begun.challenge)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(
			throws: PasskeyError.ceremonyTypeMismatch(expected: "webauthn.create", actual: "webauthn.get")
		) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesAWrongRelyingPartyHash() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let authData = makeAuthenticatorData(
			rpIDHash: [UInt8](repeating: 0, count: 32),
			flags: flagUP | flagUV | flagAT,
			credentialID: testCredentialID
		)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(authData: authData)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.relyingPartyMismatch) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesAMissingUserPresence() async throws {
		let harness = try makeHarness()
		await #expect(throws: PasskeyError.userNotPresent) {
			_ = try await completeRegistration(harness, flags: flagUV | flagAT)
		}
	}

	@Test func finishRegistrationRefusesAMissingUserVerification() async throws {
		let harness = try makeHarness()
		await #expect(throws: PasskeyError.userVerificationRequired) {
			_ = try await completeRegistration(harness, flags: flagUP | flagAT)
		}
	}

	@Test func finishRegistrationAllowsAMissingUserVerificationWhenPreferred() async throws {
		let harness = try makeHarness(userVerification: .preferred)
		let registration = try await completeRegistration(harness, flags: flagUP | flagAT)
		#expect(registration.credential.credentialID == testCredentialID)
	}

	@Test func finishRegistrationRefusesADuplicateCredential() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		await #expect(throws: PasskeyError.credentialAlreadyRegistered) {
			_ = try await completeRegistration(harness)
		}
	}

	@Test func finishRegistrationRefusesAMissingAttestedCredentialData() async throws {
		let harness = try makeHarness()
		await #expect(throws: PasskeyError.malformedAuthenticatorData("attested credential data")) {
			_ = try await completeRegistration(harness, flags: flagUP | flagUV)
		}
	}

	@Test func finishRegistrationRefusesACredentialIDMismatch() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let otherID: [UInt8] = [0x99, 0x98]
		let authData = makeAuthenticatorData(
			flags: flagUP | flagUV | flagAT,
			credentialID: otherID
		)
		let document = makeRegistrationResponse(
			credentialID: testCredentialID,
			clientData: clientData,
			attestationObject: makeAttestationObject(authData: authData)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.malformedAuthenticatorData("attested credential id")) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesASessionBindingMismatch() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness, binding: .session(testSessionBytes))
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.challengeRejected) {
			_ = try await harness.party.finishRegistration(
				response,
				binding: .session(testOtherSessionBytes)
			)
		}
		// a refused binding burns the challenge: the right binding cannot retry it
		await #expect(throws: PasskeyError.challengeRejected) {
			_ = try await harness.party.finishRegistration(
				response,
				binding: .session(testSessionBytes)
			)
		}
	}

	@Test func finishRegistrationAcceptsAnAnonymousBinding() async throws {
		// the binding is the host's choice; `.anonymous` is what a host with no
		// session uses (and what every assertion challenge carries).
		let harness = try makeHarness()
		let registration = try await completeRegistration(harness, binding: .anonymous)
		#expect(registration.credential.credentialID == testCredentialID)
	}

	@Test func finishRegistrationRefusesAMalformedAttestationObject() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: Array("not a cbor map".utf8)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.malformedAuthenticatorData("attestation object")) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRefusesTrailingAuthenticatorData() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let authData = makeAuthenticatorData(
			flags: flagUP | flagUV | flagAT,
			credentialID: testCredentialID,
			trailing: [0x00]
		)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(authData: authData)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: PasskeyError.malformedAuthenticatorData("authenticator data")) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
	}

	@Test func finishRegistrationRecordsTheAttestationFormatAndIgnoresItsStatement() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = clientDataJSON(type: "webauthn.create", challenge: begun.challenge)
		let attestation = makeAttestationObject(
			authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID),
			format: "packed",
			statement: [.text("sig"): .bytes([0xDE, 0xAD]), .text("alg"): .negative(-7)]
		)
		let document = makeRegistrationResponse(clientData: clientData, attestationObject: attestation)
		let registration = try await harness.party.finishRegistration(
			try RegistrationResponse(json: document),
			binding: .session(testSessionBytes)
		)
		#expect(registration.attestationFormat == "packed")
		#expect(harness.verifier.calls.isEmpty)
	}

	@Test func finishRegistrationRefusesAnOversizedDocument() throws {
		// the 64 kib document cap is enforced by the response parser, the only
		// door a ceremony response arrives through.
		let padding = String(repeating: "A", count: 65_536)
		let document = credentialDocument(
			credentialID: testCredentialID,
			response: ["clientDataJSON": .string(padding)]
		)
		#expect(document.count > 65_536)
		#expect(throws: PasskeyWireError.tooLarge(document.count)) {
			_ = try RegistrationResponse(json: document)
		}
	}

	@Test func finishRegistrationRefusesAnOversizedClientDataDocument() async throws {
		let harness = try makeHarness()
		let begun = try await beginRegistration(harness)
		let clientData = Array(
			JSONValue.object([
				"type": .string("webauthn.create"),
				"challenge": .string(Base64.encodeURL(begun.challenge)),
				"origin": .string(testOrigin),
				"padding": .string(String(repeating: "a", count: 8 * 1024)),
			]).serialize().utf8
		)
		#expect(clientData.count > ClientData.maxBytes)
		let document = makeRegistrationResponse(
			clientData: clientData,
			attestationObject: makeAttestationObject(
				authData: makeAuthenticatorData(flags: flagUP | flagUV | flagAT, credentialID: testCredentialID)
			)
		)
		let response = try RegistrationResponse(json: document)
		await #expect(throws: ClientDataError.tooLarge(clientData.count)) {
			_ = try await harness.party.finishRegistration(response, binding: .session(testSessionBytes))
		}
		// the documented order parses client data *before* it consumes: the
		// challenge is still spendable after this refusal
		let stillLive = try await harness.challenges.consume(
			begun.challenge,
			as: .registration,
			binding: .session(testSessionBytes)
		)
		#expect(stillLive != nil)
	}

	// MARK: - beginAuthentication

	@Test func beginAuthenticationIssuesA32ByteAnonymousChallenge() async throws {
		let harness = try makeHarness()
		let ceremony = try await beginAuthentication(harness)
		let challenge = try optionChallenge(ceremony.options.json)
		#expect(challenge.count == 32)
		let stored = try await harness.challenges.consume(
			challenge,
			as: .authentication,
			binding: .anonymous
		)
		let value = try #require(stored)
		#expect(value.ceremony == .authentication)
		#expect(value.binding == .anonymous)
		#expect(value.expiresAt == testStart + 300)
		#expect(value.pendingUser == nil)
	}

	@Test func discoverableAuthenticationOmitsAllowCredentials() async throws {
		let harness = try makeHarness()
		let ceremony = try await beginAuthentication(harness)
		let options = try optionsObject(ceremony.options.json)
		#expect(options["allowCredentials"] == nil)
		#expect(options["rpId"] == .string(testRpID))
	}

	@Test func scopedAuthenticationAllowsTheUserHandlesCredentialsInOrder() async throws {
		let harness = try makeHarness()
		let handle = PasskeyUser.handle(for: testIdentityID)
		let high: [UInt8] = [0xF0]
		let low: [UInt8] = [0x0F]
		try await harness.credentials.save(try makeCredential(credentialID: high, userHandle: handle))
		try await harness.credentials.save(try makeCredential(credentialID: low, userHandle: handle))
		try await harness.credentials.save(
			try makeCredential(credentialID: [0x77], identityID: "other", userHandle: [0xEE])
		)
		let ceremony = try await beginAuthentication(harness, for: handle)
		let options = try optionsObject(ceremony.options.json)
		guard case .array(let allowed)? = options["allowCredentials"] else {
			Issue.record("allowCredentials was omitted for a scoped ceremony")
			return
		}
		let ids = allowed.compactMap { value -> [UInt8]? in
			guard case .object(let descriptor) = value,
			      case .string(let encoded)? = descriptor["id"] else { return nil }
			return Base64.decodeURL(encoded)
		}
		#expect(ids == [low, high])
	}

	// MARK: - finishAuthentication

	@Test func finishAuthenticationVerifiesTheStoredKeyOverTheSignedMessage() async throws {
		let harness = try makeHarness()
		let registration = try await completeRegistration(harness, signCount: 3)
		let ceremony = try await beginAuthentication(harness, for: registration.credential.userHandle)
		let challenge = try optionChallenge(ceremony.options.json)
		let clientData = clientDataJSON(type: "webauthn.get", challenge: challenge)
		let authDataBytes = makeAuthenticatorData(flags: flagUP | flagUV, signCount: 7)
		let document = makeAssertionResponse(
			clientData: clientData,
			authenticatorData: authDataBytes,
			signature: testSignature,
			userHandle: registration.credential.userHandle
		)
		let assertion = try await harness.party.finishAuthentication(
			try AssertionResponse(json: document)
		)
		#expect(assertion.credentialID == testCredentialID)
		#expect(assertion.identityID == testIdentityID)
		#expect(assertion.userHandle == PasskeyUser.handle(for: testIdentityID))
		#expect(assertion.userVerified)
		#expect(assertion.backedUp == false)
		#expect(assertion.signCount == 7)
		#expect(harness.verifier.calls.count == 1)
		let call = try #require(harness.verifier.calls.first)
		#expect(call.signature == testSignature)
		// authData || SHA256(clientDataJSON), with the wire bytes verbatim
		#expect(call.message == authDataBytes + testSHA256(clientData))
		#expect(call.key == registration.credential.publicKey)
		let stored = try await harness.credentials.credential(id: testCredentialID)
		#expect(stored?.signCount == 7)
		#expect(stored?.lastUsedAt == testStart)
	}

	@Test func finishAuthenticationBurnsTheChallengeWhenTheVerifierRefuses() async throws {
		let harness = try makeHarness()
		let registration = try await completeRegistration(harness, signCount: 1)
		harness.verifier.refuse(.challengeRejected)
		let ceremony = try await beginAuthentication(harness, for: registration.credential.userHandle)
		await #expect(throws: PasskeyError.challengeRejected) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 2)
		}
		// the same challenge cannot be presented again, even with a good signature
		await #expect(throws: PasskeyError.challengeRejected) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 2)
		}
	}

	@Test func finishAuthenticationRefusesAnUnknownCredential() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.credentialNotFound) {
			_ = try await finishAssertion(
				harness,
				ceremony: ceremony,
				credentialID: [0x55, 0x66],
				signCount: 1
			)
		}
	}

	@Test func finishAuthenticationRefusesAUserHandleMismatch() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.userHandleMismatch) {
			_ = try await finishAssertion(
				harness,
				ceremony: ceremony,
				signCount: 1,
				userHandle: [UInt8](repeating: 0x00, count: 16)
			)
		}
	}

	@Test func finishAuthenticationAcceptsAnAbsentUserHandle() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness, signCount: 1)
		let ceremony = try await beginAuthentication(harness)
		let assertion = try await finishAssertion(harness, ceremony: ceremony, signCount: 2)
		#expect(assertion.userHandle == PasskeyUser.handle(for: testIdentityID))
	}

	@Test func finishAuthenticationRefusesAWrongCeremonyType() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(
			throws: PasskeyError.ceremonyTypeMismatch(expected: "webauthn.get", actual: "webauthn.create")
		) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 1, type: "webauthn.create")
		}
	}

	@Test func finishAuthenticationRefusesAWrongOrigin() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(
			throws: PasskeyError.originMismatch(expected: testOrigin, actual: "https://evil.test")
		) {
			_ = try await finishAssertion(
				harness,
				ceremony: ceremony,
				signCount: 1,
				origin: "https://evil.test"
			)
		}
	}

	@Test func finishAuthenticationRefusesAWrapperOrigin() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(
			throws: PasskeyError.originMismatch(expected: testOrigin, actual: testOrigin)
		) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 1, crossOrigin: true)
		}
	}

	@Test func finishAuthenticationRefusesAWrongRelyingPartyHash() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.relyingPartyMismatch) {
			_ = try await finishAssertion(
				harness,
				ceremony: ceremony,
				signCount: 1,
				rpIDHash: [UInt8](repeating: 0, count: 32)
			)
		}
	}

	@Test func finishAuthenticationRefusesAMissingUserPresence() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.userNotPresent) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 1, flags: flagUV)
		}
	}

	@Test func finishAuthenticationRefusesAMissingUserVerification() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.userVerificationRequired) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 1, flags: flagUP)
		}
	}

	@Test func finishAuthenticationRefusesASignCountRegression() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness, signCount: 5)
		let ceremony = try await beginAuthentication(harness)
		await #expect(throws: PasskeyError.signCountRegression(stored: 5, received: 5)) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 5)
		}
	}

	@Test func finishAuthenticationAllowsAZeroCountBackupEligibleCredential() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness, flags: flagUP | flagUV | flagAT | flagBE, signCount: 0)
		let ceremony = try await beginAuthentication(harness)
		let assertion = try await finishAssertion(harness, ceremony: ceremony, signCount: 0)
		#expect(assertion.signCount == 0)
	}

	@Test func finishAuthenticationAllowsAZeroCountPairWithoutBackup() async throws {
		let harness = try makeHarness()
		_ = try await completeRegistration(harness, signCount: 0)
		let ceremony = try await beginAuthentication(harness)
		let assertion = try await finishAssertion(harness, ceremony: ceremony, signCount: 0)
		#expect(assertion.signCount == 0)
	}

	@Test func finishAuthenticationRefusesWhenTheRecordAssertionLosesTheRace() async throws {
		let clock = TestClock(testStart)
		let inner = InMemoryPasskeyCredentialStore()
		let snapshot = try makeCredential(credentialID: testCredentialID, signCount: 5)
		try await inner.save(snapshot)
		// a concurrent assertion moves the real count after this ceremony read it
		let movedAhead = try await inner.recordAssertion(
			credentialID: testCredentialID,
			expected: 5,
			new: 7,
			at: testStart
		)
		#expect(movedAhead)
		let challenges = InMemoryPasskeyChallengeStore(now: { clock.now })
		let verifier = StubVerifier()
		let party = try PasskeyRelyingParty(
			rpID: testRpID,
			rpName: "WebUI Test",
			origin: testOrigin,
			credentials: StaleReadCredentialStore(inner: inner, snapshot: snapshot),
			challenges: challenges,
			verifier: verifier,
			now: { clock.now }
		)
		let harness = Harness(
			party: party,
			clock: clock,
			credentials: inner,
			challenges: challenges,
			verifier: verifier
		)
		let ceremony = try await beginAuthentication(harness)
		// the counter rule passes (6 > 5 as read); the compare-and-set refuses
		await #expect(throws: PasskeyError.signCountRegression(stored: 5, received: 6)) {
			_ = try await finishAssertion(harness, ceremony: ceremony, signCount: 6)
		}
		// the concurrent writer's count is untouched
		let stored = try await inner.credential(id: testCredentialID)
		#expect(stored?.signCount == 7)
	}
}
