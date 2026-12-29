import Testing
import WebUI
@testable import WebUIAuth

// MARK: - argon2 fixtures

/// a PHC string in the shape ``PasswordRecord/encodedString()`` emits, with
/// the cost parameters the test names. no hash is computed: the bound check
/// precedes any argon2 work.
private func phcString(memoryKiB: UInt32, timeCost: UInt32, parallelism: UInt32) -> String {
	let salt = Base64.encodeURL([UInt8](repeating: 0x41, count: 16))
	let hash = Base64.encodeURL([UInt8](repeating: 0x42, count: 32))
	return "$argon2id$v=19$m=\(memoryKiB),t=\(timeCost),p=\(parallelism)$\(salt)$\(hash)"
}

// MARK: - passkey fixtures

private let passkeyRpID = "example.com"
private let passkeyOrigin = "https://example.com"
private let passkeyNow: Epoch = 1_700_000_000
private let passkeyIdentityID = "user-1"

/// an es256 key: the attested credential data carries it, and no check here
/// inspects the key's bytes.
private let passkeyKeyCBOR: CBORValue = .map([
	.int(1): .unsigned(2),
	.int(3): .negative(-7),
	.int(-1): .unsigned(1),
	.int(-2): .bytes([UInt8](repeating: 0x11, count: 32)),
	.int(-3): .bytes([UInt8](repeating: 0x22, count: 32)),
])

private enum FixtureError: Error {
	case missingChallenge
}

/// the signature seam: a registration runs no ecdsa check.
private struct AcceptingVerifier: PasskeySignatureVerifier {
	func verifyES256(signature: [UInt8], message: [UInt8], key: COSEPublicKey) throws {}
}

/// the registration document for `challenge` carrying `credentialID`.
private func registrationDocument(challenge: [UInt8], credentialID: [UInt8]) -> [UInt8] {
	let clientData = JSONValue.object([
		"type": .string("webauthn.create"),
		"challenge": .string(Base64.encodeURL(challenge)),
		"origin": .string(passkeyOrigin),
		"crossOrigin": .bool(false),
	]).serialize()

	// rp id hash, flags (user present, user verified, attested credential
	// data), zero sign count, attested credential data.
	var authData = PasskeyHash.sha256(Array(passkeyRpID.utf8))
	authData.append(0x01 | 0x04 | 0x40)
	authData.append(contentsOf: [0, 0, 0, 0])
	authData.append(contentsOf: [UInt8](repeating: 0xAA, count: 16))
	authData.append(UInt8(truncatingIfNeeded: credentialID.count >> 8))
	authData.append(UInt8(truncatingIfNeeded: credentialID.count))
	authData.append(contentsOf: credentialID)
	authData.append(contentsOf: passkeyKeyCBOR.serialize())

	let attestation = CBORValue.map([
		.text("fmt"): .text("none"),
		.text("attStmt"): .map([:]),
		.text("authData"): .bytes(authData),
	]).serialize()

	let document = JSONValue.object([
		"id": .string(Base64.encodeURL(credentialID)),
		"rawId": .string(Base64.encodeURL(credentialID)),
		"type": .string("public-key"),
		"response": .object([
			"clientDataJSON": .string(Base64.encodeURL(Array(clientData.utf8))),
			"attestationObject": .string(Base64.encodeURL(attestation)),
			"transports": .array([.string("internal")]),
		]),
	])
	return Array(document.serialize().utf8)
}

/// the challenge bytes a begun registration ceremony minted.
private func challengeBytes(of ceremony: RegistrationCeremony) throws -> [UInt8] {
	guard case .object(let options) = try JSONValue.parse(ceremony.options.json),
	      case .string(let encoded)? = options["challenge"],
	      let bytes = Base64.decodeURL(encoded) else {
		throw FixtureError.missingChallenge
	}
	return bytes
}

private func makeParty(credentials: any PasskeyCredentialStore) throws -> PasskeyRelyingParty {
	try PasskeyRelyingParty(
		rpID: passkeyRpID,
		rpName: "WebUI Test",
		origin: passkeyOrigin,
		credentials: credentials,
		challenges: InMemoryPasskeyChallengeStore(now: { passkeyNow }),
		verifier: AcceptingVerifier(),
		now: { passkeyNow }
	)
}

private func makeUser(_ identityID: String = passkeyIdentityID) throws -> PasskeyUser {
	try PasskeyUser(
		id: PasskeyUser.handle(for: identityID),
		name: identityID,
		displayName: identityID
	)
}

private func makeCredential(credentialID: [UInt8]) throws -> PasskeyCredential {
	PasskeyCredential(
		credentialID: credentialID,
		identityID: passkeyIdentityID,
		userHandle: PasskeyUser.handle(for: passkeyIdentityID),
		publicKey: try COSEPublicKey(cbor: passkeyKeyCBOR),
		signCount: 0,
		transports: [.internal],
		aaguid: [UInt8](repeating: 0xAA, count: 16),
		backupEligible: false,
		backedUp: false,
		createdAt: passkeyNow,
		lastUsedAt: passkeyNow
	)
}

/// a store that widens the window between a lookup and a write: every read and
/// write yields a few times first, so a check-then-save ceremony lets both
/// racing registrations through, while an atomic `insertIfAbsent` (delegated
/// to the inner actor in one step) does not.
private final class SlowWindowCredentialStore: PasskeyCredentialStore, Sendable {
	private let inner: InMemoryPasskeyCredentialStore

	init(inner: InMemoryPasskeyCredentialStore) {
		self.inner = inner
	}

	func save(_ credential: PasskeyCredential) async throws {
		for _ in 0..<4 { await Task.yield() }
		try await inner.save(credential)
	}

	func credential(id: [UInt8]) async throws -> PasskeyCredential? {
		for _ in 0..<4 { await Task.yield() }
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

	/// the atomic door is the inner store's: one step, no widened window.
	func insertIfAbsent(_ credential: PasskeyCredential) async throws -> Bool {
		try await inner.insertIfAbsent(credential)
	}
}

/// how one racing registration ended.
private enum RegistrationOutcome: Sendable, Equatable {
	case registered
	case duplicate
	case other
}

@Suite("auth hardening blitz")
struct AuthHardeningBlitzTests {

	// MARK: - argon2 PHC parameter bounds

	@Test("an in-bounds PHC string is accepted, including at each cap")
	func inBoundsPHCIsAccepted() throws {
		let atCaps = try PasswordRecord(encoded: phcString(
			memoryKiB: Argon2Parameters.maxMemoryKiB,
			timeCost: Argon2Parameters.maxIterations,
			parallelism: Argon2Parameters.maxParallelism
		))
		#expect(atCaps.parameters == Argon2Parameters(
			timeCost: Argon2Parameters.maxIterations,
			memoryCostKiB: Argon2Parameters.maxMemoryKiB,
			parallelism: Argon2Parameters.maxParallelism
		))

		let recommended = try PasswordRecord(encoded: PasswordRecord(
			salt: [UInt8](repeating: 0x41, count: 16),
			hash: [UInt8](repeating: 0x42, count: 32),
			parameters: .recommended
		).encodedString())
		#expect(recommended.parameters == .recommended)
	}

	@Test("a PHC string above the memory cap is refused as malformed")
	func memoryAboveCapIsRefused() {
		let phc = phcString(
			memoryKiB: Argon2Parameters.maxMemoryKiB + 1,
			timeCost: 2,
			parallelism: 1
		)
		#expect(throws: PasswordVerifier.VerifierError.malformedEncoding(phc)) {
			_ = try PasswordRecord(encoded: phc)
		}
	}

	@Test("a hostile PHC string naming gigabytes of memory is refused as malformed")
	func hostileMemoryIsRefused() {
		let phc = "$argon2id$v=19$m=4294967295,t=2,p=1$AAAA$AAAA"
		#expect(throws: PasswordVerifier.VerifierError.malformedEncoding(phc)) {
			_ = try PasswordRecord(encoded: phc)
		}
	}

	@Test("a PHC string above the time cap is refused as malformed")
	func timeAboveCapIsRefused() {
		let phc = phcString(
			memoryKiB: 19_456,
			timeCost: Argon2Parameters.maxIterations + 1,
			parallelism: 1
		)
		#expect(throws: PasswordVerifier.VerifierError.malformedEncoding(phc)) {
			_ = try PasswordRecord(encoded: phc)
		}
	}

	@Test("a PHC string above the parallelism cap is refused as malformed")
	func parallelismAboveCapIsRefused() {
		let phc = phcString(
			memoryKiB: 19_456,
			timeCost: 2,
			parallelism: Argon2Parameters.maxParallelism + 1
		)
		#expect(throws: PasswordVerifier.VerifierError.malformedEncoding(phc)) {
			_ = try PasswordRecord(encoded: phc)
		}
	}

	@Test("a PHC string below the lower bounds is refused as malformed")
	func belowLowerBoundsIsRefused() {
		for phc in [
			phcString(memoryKiB: 0, timeCost: 2, parallelism: 1),
			phcString(memoryKiB: 19_456, timeCost: 0, parallelism: 1),
			phcString(memoryKiB: 19_456, timeCost: 2, parallelism: 0),
		] {
			#expect(throws: PasswordVerifier.VerifierError.malformedEncoding(phc)) {
				_ = try PasswordRecord(encoded: phc)
			}
		}
	}

	// MARK: - atomic passkey registration

	@Test("insertIfAbsent on the in-memory store inserts once and refuses the second")
	func insertIfAbsentInsertsOnce() async throws {
		let store = InMemoryPasskeyCredentialStore()
		let credential = try makeCredential(credentialID: [0x01, 0x02])
		let first = try await store.insertIfAbsent(credential)
		let second = try await store.insertIfAbsent(credential)
		#expect(first)
		#expect(second == false)
		let stored = try await store.credential(id: [0x01, 0x02])
		#expect(stored == credential)
	}

	@Test("two concurrent registrations of one credential id cannot both succeed")
	func concurrentRegistrationOfOneCredentialID() async throws {
		// the store yields inside every read and write, so a check-then-save
		// ceremony lets both registrations through; the atomic insert refuses
		// exactly one of them in every round.
		for round in 0..<8 {
			let inner = InMemoryPasskeyCredentialStore()
			let party = try makeParty(credentials: SlowWindowCredentialStore(inner: inner))
			let credentialID: [UInt8] = [0x10, UInt8(truncatingIfNeeded: round)]
			let bindingA = ChallengeBinding.session([0xA1, UInt8(truncatingIfNeeded: round)])
			let bindingB = ChallengeBinding.session([0xB2, UInt8(truncatingIfNeeded: round)])
			let user = try makeUser()

			let begunA = try await party.beginRegistration(
				for: user,
				identityID: passkeyIdentityID,
				budgetKey: "enroll-a-\(round)",
				binding: bindingA
			)
			let begunB = try await party.beginRegistration(
				for: user,
				identityID: passkeyIdentityID,
				budgetKey: "enroll-b-\(round)",
				binding: bindingB
			)
			let responseA = try RegistrationResponse(json: registrationDocument(
				challenge: try challengeBytes(of: begunA),
				credentialID: credentialID
			))
			let responseB = try RegistrationResponse(json: registrationDocument(
				challenge: try challengeBytes(of: begunB),
				credentialID: credentialID
			))

			let outcomes = await withTaskGroup(of: RegistrationOutcome.self) { group in
				group.addTask {
					do {
						_ = try await party.finishRegistration(responseA, binding: bindingA)
						return .registered
					} catch let error as PasskeyError where error == .credentialAlreadyRegistered {
						return .duplicate
					} catch {
						return .other
					}
				}
				group.addTask {
					do {
						_ = try await party.finishRegistration(responseB, binding: bindingB)
						return .registered
					} catch let error as PasskeyError where error == .credentialAlreadyRegistered {
						return .duplicate
					} catch {
						return .other
					}
				}
				var collected: [RegistrationOutcome] = []
				for await outcome in group { collected.append(outcome) }
				return collected
			}

			#expect(
				outcomes.filter { $0 == .registered }.count == 1,
				"round \(round): exactly one registration wins (\(outcomes))"
			)
			#expect(
				outcomes.filter { $0 == .duplicate }.count == 1,
				"round \(round): the other is refused as already registered (\(outcomes))"
			)
			#expect(try await inner.credentials(forIdentity: passkeyIdentityID).count == 1)
		}
	}
}
