import Foundation
import Testing

@testable import WebUIAuth

@Suite("InMemoryAuthSessionStore")
struct InMemoryAuthSessionStoreTests {

	func makeSession(id: UInt8, identityID: String = "u1", createdAt: Double = 1_000, expiresAt: Double = 10_000) -> AuthenticatedSession {
		AuthenticatedSession(
			id: [id],
			tokenHash: [UInt8](repeating: id, count: 32),
			identityID: identityID,
			csrfSeed: [id, 0xEE],
			createdAt: Date(timeIntervalSince1970: createdAt),
			expiresAt: Date(timeIntervalSince1970: expiresAt),
			lastSeenAt: Date(timeIntervalSince1970: createdAt)
		)
	}

	@Test("create then find by token hash")
	func createAndFind() async throws {
		let store = InMemoryAuthSessionStore()
		let session = makeSession(id: 1)
		try await store.create(session)
		let found = try await store.find(tokenHash: session.tokenHash)
		#expect(found == session)
	}

	@Test("find returns nil for an unknown token hash")
	func findUnknown() async throws {
		let store = InMemoryAuthSessionStore()
		#expect(try await store.find(tokenHash: [UInt8](repeating: 0x77, count: 32)) == nil)
	}

	@Test("duplicate create throws")
	func duplicate() async throws {
		let store = InMemoryAuthSessionStore()
		let session = makeSession(id: 1)
		try await store.create(session)
		do {
			try await store.create(session)
			Issue.record("expected duplicateSession error")
		} catch let error as AuthStoreError {
			#expect(error == AuthStoreError.duplicateSession)
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	@Test("touch updates lastSeenAt")
	func touch() async throws {
		let store = InMemoryAuthSessionStore()
		var session = makeSession(id: 1)
		try await store.create(session)
		session.lastSeenAt = Date(timeIntervalSince1970: 9_999)
		try await store.touch(session)
		let found = try await store.find(tokenHash: session.tokenHash)
		#expect(found?.lastSeenAt == session.lastSeenAt)
	}

	@Test("invalidate removes the session; missing invalidate throws")
	func invalidate() async throws {
		let store = InMemoryAuthSessionStore()
		let session = makeSession(id: 1)
		try await store.create(session)
		try await store.invalidate(id: session.id)
		#expect(try await store.find(tokenHash: session.tokenHash) == nil)
		do {
			try await store.invalidate(id: session.id)
			Issue.record("expected notFound error")
		} catch let error as AuthStoreError {
			#expect(error == AuthStoreError.notFound)
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	@Test("invalidateAll removes every session for one identity only")
	func invalidateAll() async throws {
		let store = InMemoryAuthSessionStore()
		let a1 = makeSession(id: 1, identityID: "u1")
		let a2 = makeSession(id: 2, identityID: "u1")
		let b1 = makeSession(id: 3, identityID: "u2")
		try await store.create(a1)
		try await store.create(a2)
		try await store.create(b1)
		try await store.invalidateAll(for: "u1")
		#expect(try await store.find(tokenHash: a1.tokenHash) == nil)
		#expect(try await store.find(tokenHash: a2.tokenHash) == nil)
		#expect(try await store.find(tokenHash: b1.tokenHash) == b1)
	}

	@Test("listSessions returns newest first")
	func listNewestFirst() async throws {
		let store = InMemoryAuthSessionStore()
		let old = makeSession(id: 1, createdAt: 1_000)
		let new = makeSession(id: 2, createdAt: 2_000)
		try await store.create(old)
		try await store.create(new)
		let listed = try await store.listSessions(for: "u1")
		#expect(listed.map(\.id) == [new.id, old.id])
	}

	@Test("purgeExpired removes only expired sessions and reports the count")
	func purge() async throws {
		let store = InMemoryAuthSessionStore()
		let live = makeSession(id: 1, expiresAt: 5_000)
		let dead = makeSession(id: 2, expiresAt: 3_000)
		try await store.create(live)
		try await store.create(dead)
		let count = try await store.purgeExpired(before: Date(timeIntervalSince1970: 4_000))
		#expect(count == 1)
		#expect(try await store.find(tokenHash: live.tokenHash) == live)
		#expect(try await store.find(tokenHash: dead.tokenHash) == nil)
	}

	@Test("create refuses past maxSessions and keeps the existing rows")
	func capRefusesWhenFull() async throws {
		let store = InMemoryAuthSessionStore(maxSessions: 2)
		let first = makeSession(id: 1, createdAt: 1_000, expiresAt: 10_000)
		let second = makeSession(id: 2, createdAt: 1_001, expiresAt: 10_000)
		try await store.create(first)
		try await store.create(second)

		let third = makeSession(id: 3, createdAt: 1_002, expiresAt: 10_000)
		do {
			try await store.create(third)
			Issue.record("expected capacityExceeded error")
		} catch let error as AuthStoreError {
			#expect(error == AuthStoreError.capacityExceeded)
		} catch {
			Issue.record("unexpected error: \(error)")
		}

		// fail closed: the refusal evicts nothing, so both live rows still resolve.
		#expect(try await store.find(tokenHash: first.tokenHash) == first)
		#expect(try await store.find(tokenHash: second.tokenHash) == second)
		#expect(try await store.find(tokenHash: third.tokenHash) == nil)
	}

	@Test("create purges expired rows before refusing")
	func capPurgesExpiredBeforeRefusing() async throws {
		let store = InMemoryAuthSessionStore(maxSessions: 2)
		let live = makeSession(id: 1, createdAt: 1_000, expiresAt: 10_000)
		let stale = makeSession(id: 2, createdAt: 1_000, expiresAt: 1_500)
		try await store.create(live)
		try await store.create(stale)

		// the new session's `createdAt` is the purge clock: the stale row is
		// already expired there, so it pays for the new one.
		let fresh = makeSession(id: 3, createdAt: 2_000, expiresAt: 10_000)
		try await store.create(fresh)

		#expect(try await store.find(tokenHash: stale.tokenHash) == nil, "the expired row paid for the new one")
		#expect(try await store.find(tokenHash: live.tokenHash) == live)
		#expect(try await store.find(tokenHash: fresh.tokenHash) == fresh)
	}

	@Test("concurrent create/invalidate stays consistent")
	func concurrentStress() async throws {
		let store = InMemoryAuthSessionStore()
		await withTaskGroup(of: Void.self) { group in
			for i in 0..<100 {
				group.addTask {
					let session = AuthenticatedSession(
						id: [UInt8(i % 250), UInt8(i >> 8)],
						tokenHash: [UInt8](repeating: UInt8(i), count: 32),
						identityID: "load",
						csrfSeed: [0x00],
						createdAt: Date(),
						expiresAt: .distantFuture,
						lastSeenAt: Date()
					)
					try? await store.create(session)
				}
			}
		}
		let listed = try await store.listSessions(for: "load")
		#expect(listed.count == 100)
	}
}
