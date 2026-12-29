import WebUI

// MARK: - PasskeyStoreError

/// the ways an in-memory passkey store refuses to hold a value.
///
/// both are availability refusals, not validation failures: the value offered
/// was well formed, but honoring it would let one caller exhaust the store.
public enum PasskeyStoreError: Swift.Error, Equatable, Sendable {
	/// the store already holds `maxEntries` challenges.
	case capacityExceeded
	/// the budget key already holds `maxOutstandingPerKey` unspent challenges.
	case outstandingBudgetExceeded
}

// MARK: - PasskeyCredentialStore

/// where registered credentials live.
///
/// a host backs this with whatever it has (memory, a database, lmdb); the
/// ceremonies only need these seven doors. `recordAssertion` is the concurrency
/// point: it must be a compare-and-set on `signCount` so two assertions racing
/// on one credential cannot both move the counter. `insertIfAbsent` is the
/// other one: it must insert only when the credential id is absent, as one
/// step, so two registrations racing on one id cannot both register it.
public protocol PasskeyCredentialStore: Sendable {
	func save(_ credential: PasskeyCredential) async throws
	func credential(id: [UInt8]) async throws -> PasskeyCredential?
	/// every credential for one discoverable user handle.
	func credentials(forUserHandle: [UInt8]) async throws -> [PasskeyCredential]
	/// every credential owned by one host identity.
	func credentials(forIdentity: String) async throws -> [PasskeyCredential]
	/// compare-and-set: false when the stored count moved (a concurrent assertion).
	func recordAssertion(
		credentialID: [UInt8], expected: UInt32, new: UInt32, at: Epoch
	) async throws -> Bool
	func delete(id: [UInt8]) async throws
	/// insert `credential` only when its credential id is absent: `true` when
	/// this call inserted it, `false` when a credential with that id already
	/// exists. a conformer that can make the check and the insert one atomic
	/// step should override this door's default.
	func insertIfAbsent(_ credential: PasskeyCredential) async throws -> Bool
}

public extension PasskeyCredentialStore {
	/// the default: a lookup followed by a `save`.
	///
	/// this is **not atomic** — two callers racing on one credential id can
	/// both read "absent" and both save — so it preserves source compatibility
	/// for external stores only. a store that needs the guarantee (the in-memory
	/// store does) implements `insertIfAbsent` itself in one atomic step.
	func insertIfAbsent(_ credential: PasskeyCredential) async throws -> Bool {
		if try await self.credential(id: credential.credentialID) != nil {
			return false
		}
		try await save(credential)
		return true
	}
}

// MARK: - PasskeyChallengeStore

/// where issued challenges live until they are spent.
public protocol PasskeyChallengeStore: Sendable {
	/// `key` is the budget key (session id for enrollment, ip for assertion).
	func issue(_ challenge: PasskeyChallenge, key: String) async throws
	/// single-use: removes the entry whether or not the caller goes on to verify,
	/// and reports `nil` for an expired, wrong-ceremony, or wrong-binding value.
	func consume(
		_ value: [UInt8], as ceremony: PasskeyCeremony, binding: ChallengeBinding
	) async throws -> PasskeyChallenge?
}

// MARK: - InMemoryPasskeyCredentialStore

/// a credential store in a dictionary, guarded by the actor.
///
/// `save` is an upsert keyed by credential id; the duplicate refusal
/// (`PasskeyError.credentialAlreadyRegistered`) is the ceremony's, and it asks
/// for it through ``insertIfAbsent(_:)``, which the actor makes atomic. a
/// re-save of the same value through `save` stays an upsert.
public actor InMemoryPasskeyCredentialStore: PasskeyCredentialStore {
	private var entries: [[UInt8]: PasskeyCredential] = [:]

	public init() {}

	public func save(_ credential: PasskeyCredential) async throws {
		entries[credential.credentialID] = credential
	}

	/// the check and the insert are one actor-isolated step, so two
	/// registrations racing on one credential id cannot both return true.
	public func insertIfAbsent(_ credential: PasskeyCredential) async throws -> Bool {
		guard entries[credential.credentialID] == nil else { return false }
		entries[credential.credentialID] = credential
		return true
	}

	public func credential(id: [UInt8]) async throws -> PasskeyCredential? {
		entries[id]
	}

	public func credentials(forUserHandle userHandle: [UInt8]) async throws -> [PasskeyCredential] {
		sorted(entries.values.filter { $0.userHandle == userHandle })
	}

	public func credentials(forIdentity identityID: String) async throws -> [PasskeyCredential] {
		sorted(entries.values.filter { $0.identityID == identityID })
	}

	/// compare-and-set on the signature counter.
	///
	/// the guard is a single actor-isolated read-modify-write, so two
	/// assertions that both read `expected` cannot both return true.
	public func recordAssertion(
		credentialID: [UInt8], expected: UInt32, new: UInt32, at: Epoch
	) async throws -> Bool {
		guard let stored = entries[credentialID], stored.signCount == expected else {
			return false
		}
		entries[credentialID] = stored.updating(signCount: new, lastUsedAt: at)
		return true
	}

	public func delete(id: [UInt8]) async throws {
		entries[id] = nil
	}

	/// credential id order, so every lookup is byte-stable across calls.
	/// `Dictionary` has no iteration order and `[UInt8]` compares
	/// lexicographically, which is what `excludeCredentials` /
	/// `allowCredentials` are built from.
	private func sorted(_ credentials: some Sequence<PasskeyCredential>) -> [PasskeyCredential] {
		credentials.sorted { $0.credentialID.lexicographicallyPrecedes($1.credentialID) }
	}
}

// MARK: - InMemoryPasskeyChallengeStore

/// a challenge store that mirrors `SingleUseTokenStore`'s discipline: ttl
/// prune, one consume, per-key outstanding budget, fail closed at capacity —
/// but a challenge also carries a ceremony kind and a caller binding instead of
/// an hmac.
///
/// the clock is injected (`Epoch` seconds), so the type is foundation-free and
/// a test can move time instead of sleeping.
public actor InMemoryPasskeyChallengeStore: PasskeyChallengeStore {
	/// one issued challenge and the budget key that paid for it.
	private struct Entry: Sendable {
		let challenge: PasskeyChallenge
		let key: String
		/// the store's own retention deadline: `min(expiresAt, issuedAt + ttl)`.
		/// the challenge's expiry is the contract; the ttl is the ceiling that
		/// keeps a far-future value from pinning memory.
		let deadline: Epoch
	}

	private var entries: [[UInt8]: Entry] = [:]
	private var outstanding: [String: Int] = [:]
	private let now: @Sendable () -> Epoch

	public let maxEntries: Int
	public let maxOutstandingPerKey: Int
	public let ttlSeconds: UInt64

	public init(
		now: @escaping @Sendable () -> Epoch,
		maxEntries: Int = 10_000,
		maxOutstandingPerKey: Int = 5,
		ttlSeconds: UInt64 = 300
	) {
		precondition(maxEntries > 0 && maxOutstandingPerKey > 0)
		self.now = now
		self.maxEntries = maxEntries
		self.maxOutstandingPerKey = maxOutstandingPerKey
		self.ttlSeconds = ttlSeconds
	}

	public func issue(_ challenge: PasskeyChallenge, key: String) async throws {
		prune()
		guard entries.count < maxEntries else { throw PasskeyStoreError.capacityExceeded }
		guard (outstanding[key] ?? 0) < maxOutstandingPerKey else {
			throw PasskeyStoreError.outstandingBudgetExceeded
		}
		let issuedAt = now()
		entries[challenge.value] = Entry(
			challenge: challenge,
			key: key,
			deadline: min(challenge.expiresAt, issuedAt + ttlSeconds)
		)
		outstanding[key, default: 0] += 1
	}

	/// the entry leaves the store before any comparison: a wrong ceremony, a
	/// wrong binding, or an expired value is still *spent*, so a captured
	/// challenge cannot be replayed against a later ceremony.
	public func consume(
		_ value: [UInt8], as ceremony: PasskeyCeremony, binding: ChallengeBinding
	) async throws -> PasskeyChallenge? {
		prune()
		guard let entry = entries.removeValue(forKey: value) else { return nil }
		outstanding[entry.key] = max((outstanding[entry.key] ?? 1) - 1, 0)
		guard entry.challenge.ceremony == ceremony, entry.challenge.binding == binding else {
			return nil
		}
		guard entry.deadline > now() else { return nil }
		return entry.challenge
	}

	/// drop every expired entry and release its budget key.
	///
	/// run on every `issue` and `consume`, so a store that stops being used
	/// still cannot hold an expired entry past the next call.
	private func prune() {
		let instant = now()
		for (value, entry) in entries where entry.deadline <= instant {
			entries[value] = nil
			outstanding[entry.key] = max((outstanding[entry.key] ?? 1) - 1, 0)
		}
	}
}
