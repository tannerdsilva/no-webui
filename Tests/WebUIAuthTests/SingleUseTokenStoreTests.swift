import Testing
import Foundation
import WebUIAuth

// MARK: - SingleUseTokenStore

@Suite("SingleUseTokenStore")
struct SingleUseTokenStoreTests {

	@Test("a token can be consumed exactly once")
	func singleUse() async {
		let store = SingleUseTokenStore(maxEntries: 100)
		let now = Date().timeIntervalSince1970
		#expect(await store.consume("token-a", expiresAt: now + 60))
		// replay of the same token returns false.
		#expect(!(await store.consume("token-a", expiresAt: now + 60)))
		#expect(await store.consume("token-b", expiresAt: now + 60))
	}

	@Test("expired tokens are pruned and can be re-consumed")
	func expiryPrunes() async {
		let store = SingleUseTokenStore(maxEntries: 100)
		// real wall-clock base: the store's prune compares against the current
		// time, so synthetic epochs in the past expire immediately.
		let now = Date().timeIntervalSince1970
		#expect(await store.consume("old", expiresAt: now - 10))
		#expect(await store.consume("live", expiresAt: now + 60))
		// prune runs unconditionally on the next store call (no entry-count
		// threshold): the expired entry is gone; the live one is retained.
		#expect(await store.consume("old", expiresAt: now + 60))
		#expect(!(await store.consume("live", expiresAt: now + 60)))
	}

	@Test("fails closed at capacity")
	func failClosedAtCapacity() async {
		let store = SingleUseTokenStore(maxEntries: 3)
		let now = Date().timeIntervalSince1970
		#expect(await store.consume("a", expiresAt: now + 60))
		#expect(await store.consume("b", expiresAt: now + 60))
		#expect(await store.consume("c", expiresAt: now + 60))
		#expect(!(await store.consume("d", expiresAt: now + 60)))
	}

	@Test("reserve fails closed at capacity and consume fails at maxEntries 1")
	func reserveFailsClosedAtCapacity() async {
		let store = SingleUseTokenStore(maxEntries: 1, maxOutstandingPerKey: 5)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("t1", expiresAt: now + 60, key: "ip:a"))
		// the store is full: a new reservation and a new consume both refuse.
		#expect(!(await store.reserve("t2", expiresAt: now + 60, key: "ip:b")))
		#expect(!(await store.consume("t2", expiresAt: now + 60)))
		// a pending entry at capacity is also refused by consume (the store
		// checks capacity before replacing the entry).
		#expect(!(await store.consume("t1", expiresAt: now + 60)))
	}

	@Test("consume of an unknown token records it below capacity")
	func consumeUnknownToken() async {
		let store = SingleUseTokenStore(maxEntries: 10)
		let now = Date().timeIntervalSince1970
		// below capacity an unknown token is accepted and recorded as consumed.
		#expect(await store.consume("unknown", expiresAt: now + 60))
		#expect(!(await store.consume("unknown", expiresAt: now + 60)))
	}

	@Test("reserve enforces the per-key outstanding budget")
	func reserveBudget() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 3)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("t1", expiresAt: now + 60, key: "ip:a"))
		#expect(await store.reserve("t2", expiresAt: now + 60, key: "ip:a"))
		#expect(await store.reserve("t3", expiresAt: now + 60, key: "ip:a"))
		// budget exhausted for this key...
		#expect(!(await store.reserve("t4", expiresAt: now + 60, key: "ip:a")))
		// ...but a different key still has room.
		#expect(await store.reserve("t5", expiresAt: now + 60, key: "ip:b"))
	}

	@Test("per-key isolation: key b is not blocked by key a's budget")
	func perKeyIsolation() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 1)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("a1", expiresAt: now + 60, key: "ip:a"))
		#expect(!(await store.reserve("a2", expiresAt: now + 60, key: "ip:a")))
		#expect(await store.reserve("b1", expiresAt: now + 60, key: "ip:b"))
		#expect(!(await store.reserve("b2", expiresAt: now + 60, key: "ip:b")))
	}

	@Test("consuming a reserved token releases its key's budget")
	func reserveReleasedByConsume() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 2)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("t1", expiresAt: now + 60, key: "ip:a"))
		#expect(await store.reserve("t2", expiresAt: now + 60, key: "ip:a"))
		#expect(!(await store.reserve("t3", expiresAt: now + 60, key: "ip:a")))
		// submit one: the key's outstanding drops, freeing a slot.
		#expect(await store.consume("t1", expiresAt: now + 60, key: "ip:a"))
		#expect(await store.reserve("t3", expiresAt: now + 60, key: "ip:a"))
		// the consumed token cannot be replayed or re-reserved.
		#expect(!(await store.consume("t1", expiresAt: now + 60)))
		#expect(!(await store.reserve("t1", expiresAt: now + 60, key: "ip:a")))
	}

	@Test("an expired pending entry releases its key's budget on the next reserve")
	func reserveExpiryReleases() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 1)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("t1", expiresAt: now - 10, key: "ip:a"))
		// t1 has already expired: reserve prunes it unconditionally (no entry-count
		// threshold) and releases its budget, so t2 succeeds.
		#expect(await store.reserve("t2", expiresAt: now + 60, key: "ip:a"))
		// the expired t1 is gone from the store: it is no longer a duplicate, so
		// the same token string can be reserved under another key.
		#expect(await store.reserve("t1", expiresAt: now + 60, key: "ip:b"))
	}

	@Test("prune releases pending budget and removes expired consumed entries")
	func pruneSweepsBothEntryKinds() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 1)
		let now = Date().timeIntervalSince1970
		// one pending and one consumed entry, both expiring at now + 5.
		#expect(await store.reserve("p1", expiresAt: now + 5, key: "ip:a"))
		#expect(await store.consume("c1", expiresAt: now + 5))
		// key a is at budget while p1 is outstanding.
		#expect(!(await store.reserve("p2", expiresAt: now + 60, key: "ip:a")))
		// sweep: both expired entries drop and p1's budget is released.
		await store.prune(now: now + 10)
		#expect(await store.reserve("p2", expiresAt: now + 60, key: "ip:a"))
		// the expired consumed entry was removed, so c1 can be consumed again.
		#expect(await store.consume("c1", expiresAt: now + 60))
	}

	@Test("pending reservations occupy capacity")
	func reserveCountsTowardCapacity() async {
		let store = SingleUseTokenStore(maxEntries: 2, maxOutstandingPerKey: 10)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("t1", expiresAt: now + 60, key: "ip:a"))
		#expect(await store.reserve("t2", expiresAt: now + 60, key: "ip:a"))
		#expect(!(await store.consume("t3", expiresAt: now + 60)))
		#expect(!(await store.reserve("t4", expiresAt: now + 60, key: "ip:a")))
	}
}
