import Synchronization
import Testing
import WebUICore
@testable import WebUIPasskey

// MARK: - fixtures

/// a clock the test moves by hand; the challenge store reads it through the
/// `@Sendable` closure it was constructed with.
private final class TestClock: Sendable {
	private let storage: Mutex<Epoch>

	init(_ start: Epoch = 1_000) {
		self.storage = Mutex(start)
	}

	var now: Epoch { storage.withLock { $0 } }

	func advance(_ seconds: UInt64) {
		storage.withLock { $0 += seconds }
	}
}

private let sessionBinding: ChallengeBinding = .session([1, 2, 3])

private func makeChallenge(
	_ value: UInt8,
	ceremony: PasskeyCeremony = .registration,
	binding: ChallengeBinding = sessionBinding,
	expiresAt: Epoch
) -> PasskeyChallenge {
	PasskeyChallenge(
		value: [value],
		ceremony: ceremony,
		binding: binding,
		expiresAt: expiresAt,
		pendingUser: nil
	)
}

private func makeCredential(
	credentialID: [UInt8],
	identityID: String = "user-1",
	userHandle: [UInt8] = [0xAA],
	signCount: UInt32 = 0,
	transports: Set<AuthenticatorTransport> = [.internal]
) throws -> PasskeyCredential {
	PasskeyCredential(
		credentialID: credentialID,
		identityID: identityID,
		userHandle: userHandle,
		publicKey: try COSEPublicKey(cbor: .map([
			.int(1): .unsigned(2),
			.int(3): .negative(-7),
			.int(-1): .unsigned(1),
			.int(-2): .bytes([UInt8](repeating: 0x11, count: 32)),
			.int(-3): .bytes([UInt8](repeating: 0x22, count: 32)),
		])),
		signCount: signCount,
		transports: transports,
		aaguid: [UInt8](repeating: 0xAA, count: 16),
		backupEligible: false,
		backedUp: false,
		createdAt: 1_000,
		lastUsedAt: 1_000
	)
}

@Suite struct PasskeyStoreTests {

	// MARK: - challenge store: one consume

	@Test func issuesAndConsumesAChallenge() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		let challenge = makeChallenge(0x01, expiresAt: 1_300)
		try await store.issue(challenge, key: "ip")
		let consumed = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(consumed == challenge)
	}

	@Test func aSecondConsumeReturnsNil() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		try await store.issue(makeChallenge(0x01, expiresAt: 1_300), key: "ip")
		let first = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		let second = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(first != nil)
		#expect(second == nil)
	}

	@Test func anUnknownValueConsumesToNil() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		let consumed = try await store.consume([0xFF], as: .registration, binding: sessionBinding)
		#expect(consumed == nil)
	}

	// MARK: - challenge store: ceremony and binding

	@Test func aWrongCeremonyConsumesToNilAndBurnsTheValue() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		try await store.issue(makeChallenge(0x01, ceremony: .registration, expiresAt: 1_300), key: "ip")
		let wrong = try await store.consume([0x01], as: .authentication, binding: sessionBinding)
		let retry = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(wrong == nil)
		#expect(retry == nil)
	}

	@Test func aWrongBindingConsumesToNilAndBurnsTheValue() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		try await store.issue(makeChallenge(0x01, expiresAt: 1_300), key: "ip")
		let wrong = try await store.consume([0x01], as: .registration, binding: .session([9, 9]))
		let retry = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(wrong == nil)
		#expect(retry == nil)
	}

	@Test func anAnonymousRegistrationIsRefusedASessionBoundChallenge() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		try await store.issue(
			makeChallenge(0x01, binding: .anonymous, expiresAt: 1_300),
			key: "ip"
		)
		let consumed = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(consumed == nil)
	}

	// MARK: - challenge store: expiry

	@Test func anExpiredChallengeConsumesToNil() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		try await store.issue(makeChallenge(0x01, expiresAt: 1_300), key: "ip")
		clock.advance(301)
		let consumed = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(consumed == nil)
	}

	@Test func issuingPrunesAnExpiredEntryAndReleasesItsBudget() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now }, maxOutstandingPerKey: 1)
		try await store.issue(makeChallenge(0x01, expiresAt: 1_300), key: "ip")
		clock.advance(301)
		// the pruned entry no longer counts against the key's budget of one
		try await store.issue(makeChallenge(0x02, expiresAt: clock.now + 300), key: "ip")
		let expired = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		let live = try await store.consume([0x02], as: .registration, binding: sessionBinding)
		#expect(expired == nil)
		#expect(live != nil)
	}

	@Test func theStoresOwnTTLCapsAFarFutureChallenge() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now }, ttlSeconds: 1)
		// the challenge claims 300 seconds; the store holds it for one
		try await store.issue(makeChallenge(0x01, expiresAt: clock.now + 300), key: "ip")
		clock.advance(2)
		try await store.issue(makeChallenge(0x02, expiresAt: clock.now + 300), key: "ip")
		let old = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		#expect(old == nil)
	}

	// MARK: - challenge store: budgets and capacity

	@Test func thePerKeyBudgetIsFive() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		for value in UInt8(1)...UInt8(5) {
			try await store.issue(makeChallenge(value, expiresAt: 1_300), key: "ip")
		}
		await #expect(throws: PasskeyStoreError.outstandingBudgetExceeded) {
			try await store.issue(makeChallenge(0x06, expiresAt: 1_300), key: "ip")
		}
		// a different key still has its own budget
		try await store.issue(makeChallenge(0x07, expiresAt: 1_300), key: "other")
	}

	@Test func consumingReleasesTheBudgetSlot() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now })
		for value in UInt8(1)...UInt8(5) {
			try await store.issue(makeChallenge(value, expiresAt: 1_300), key: "ip")
		}
		_ = try await store.consume([0x01], as: .registration, binding: sessionBinding)
		try await store.issue(makeChallenge(0x06, expiresAt: 1_300), key: "ip")
		let issued = try await store.consume([0x06], as: .registration, binding: sessionBinding)
		#expect(issued != nil)
	}

	@Test func capacityIsEnforcedAcrossKeys() async throws {
		let clock = TestClock()
		let store = InMemoryPasskeyChallengeStore(now: { clock.now }, maxEntries: 1)
		try await store.issue(makeChallenge(0x01, expiresAt: 1_300), key: "a")
		await #expect(throws: PasskeyStoreError.capacityExceeded) {
			try await store.issue(makeChallenge(0x02, expiresAt: 1_300), key: "b")
		}
	}

	// MARK: - credential store

	@Test func savesAndFindsACredential() async throws {
		let store = InMemoryPasskeyCredentialStore()
		let credential = try makeCredential(credentialID: [0x01], signCount: 4)
		try await store.save(credential)
		let byID = try await store.credential(id: [0x01])
		let byIdentity = try await store.credentials(forIdentity: "user-1")
		let byHandle = try await store.credentials(forUserHandle: [0xAA])
		#expect(byID == credential)
		#expect(byIdentity == [credential])
		#expect(byHandle == [credential])
	}

	@Test func lookupsAreEmptyForAnUnknownIdentityOrHandle() async throws {
		let store = InMemoryPasskeyCredentialStore()
		try await store.save(try makeCredential(credentialID: [0x01]))
		let unknownID = try await store.credential(id: [0xFF])
		let unknownIdentity = try await store.credentials(forIdentity: "nobody")
		let unknownHandle = try await store.credentials(forUserHandle: [0xBB])
		#expect(unknownID == nil)
		#expect(unknownIdentity.isEmpty)
		#expect(unknownHandle.isEmpty)
	}

	@Test func lookupsSortByCredentialIDLexicographically() async throws {
		let store = InMemoryPasskeyCredentialStore()
		let ids: [[UInt8]] = [[0x02], [0x01, 0x09], [0x01, 0x02], [0x00, 0xFF]]
		for id in ids {
			try await store.save(try makeCredential(credentialID: id))
		}
		let sorted = try await store.credentials(forIdentity: "user-1")
		#expect(sorted.map(\.credentialID) == [[0x00, 0xFF], [0x01, 0x02], [0x01, 0x09], [0x02]])
	}

	@Test func saveReplacesACredentialWithTheSameID() async throws {
		let store = InMemoryPasskeyCredentialStore()
		try await store.save(try makeCredential(credentialID: [0x01], signCount: 1))
		try await store.save(try makeCredential(credentialID: [0x01], signCount: 2))
		let stored = try await store.credential(id: [0x01])
		let all = try await store.credentials(forIdentity: "user-1")
		#expect(stored?.signCount == 2)
		#expect(all.count == 1)
	}

	@Test func deleteRemovesTheCredential() async throws {
		let store = InMemoryPasskeyCredentialStore()
		try await store.save(try makeCredential(credentialID: [0x01]))
		try await store.delete(id: [0x01])
		let stored = try await store.credential(id: [0x01])
		let all = try await store.credentials(forIdentity: "user-1")
		#expect(stored == nil)
		#expect(all.isEmpty)
	}

	// MARK: - credential store: compare and set

	@Test func recordAssertionMovesTheCounterAndTheLastUse() async throws {
		let store = InMemoryPasskeyCredentialStore()
		try await store.save(try makeCredential(credentialID: [0x01], signCount: 3))
		let moved = try await store.recordAssertion(
			credentialID: [0x01],
			expected: 3,
			new: 4,
			at: 2_000
		)
		let stored = try await store.credential(id: [0x01])
		#expect(moved)
		#expect(stored?.signCount == 4)
		#expect(stored?.lastUsedAt == 2_000)
		#expect(stored?.createdAt == 1_000)
	}

	/// the copy-on-write door the store's compare-and-set writes through: the
	/// counter and the last-use stamp move, creation time and identity do not,
	/// and the receiver is untouched.
	@Test func updatingCarriesTheCounterAndTimestamp() throws {
		let credential = try makeCredential(credentialID: [0x01], signCount: 3)
		let moved = credential.updating(signCount: 9, lastUsedAt: 1_700_000_999)
		#expect(moved.signCount == 9)
		#expect(moved.lastUsedAt == 1_700_000_999)
		#expect(moved.createdAt == credential.createdAt)
		#expect(moved.identityID == credential.identityID)
		#expect(credential.signCount == 3)
	}

	@Test func recordAssertionRefusesAStaleExpectedCount() async throws {
		let store = InMemoryPasskeyCredentialStore()
		try await store.save(try makeCredential(credentialID: [0x01], signCount: 5))
		let moved = try await store.recordAssertion(
			credentialID: [0x01],
			expected: 4,
			new: 6,
			at: 2_000
		)
		let stored = try await store.credential(id: [0x01])
		#expect(moved == false)
		#expect(stored?.signCount == 5)
		#expect(stored?.lastUsedAt == 1_000)
	}

	@Test func recordAssertionRefusesAMissingCredential() async throws {
		let store = InMemoryPasskeyCredentialStore()
		let moved = try await store.recordAssertion(
			credentialID: [0xFF],
			expected: 0,
			new: 1,
			at: 2_000
		)
		#expect(moved == false)
	}
}
