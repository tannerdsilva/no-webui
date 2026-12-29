import Testing
import WebUI
import WebUIServer

// stage 0's reaper seam: the public `reapIdle()` is the clock's door, so it
// drops idle stores without being over the cap and reports what it dropped.

private struct Tally: Sendable {
	var count = 0
}

@Suite("stage 0 — idle reaping")
struct SpineReapIdleTests {
	private func key(_ byte: UInt8) -> SessionKey { SessionKey(hash: [byte]) }

	@Test("a tick drops the idle store and keeps the live one")
	func tickDropsIdleKeepsLive() throws {
		// the default cap on purpose: nothing here is under pressure, so a drop
		// proves the clock's walk is not cap-gated.
		let stores = SessionStores(idleGraceTicks: 0)
		let live = key(1)
		let idle = key(2)
		let liveStore = try #require(stores.resolve(for: live) { Tally() }.store)
		_ = try #require(stores.resolve(for: idle) { Tally() }.store)
		stores.markLive(live)

		let dropped = stores.reapIdle()

		#expect(dropped == [idle])
		#expect(stores.existing(for: idle, as: Tally.self) == nil)
		#expect(stores.existing(for: live, as: Tally.self) === liveStore)
		#expect(stores.count == 1)
		#expect(stores.liveCount == 1)
	}

	@Test("a tick with every store live drops nothing and answers nothing")
	func tickWithNothingIdle() throws {
		let stores = SessionStores(idleGraceTicks: 0)
		let only = key(3)
		_ = try #require(stores.resolve(for: only) { Tally() }.store)
		stores.markLive(only)

		#expect(stores.reapIdle().isEmpty)
		#expect(stores.count == 1)
		#expect(stores.liveCount == 1)
	}

	@Test("a closed socket makes its store reapable again")
	func closedSocketIsReapable() throws {
		let stores = SessionStores(idleGraceTicks: 0)
		let session = key(4)
		_ = try #require(stores.resolve(for: session) { Tally() }.store)
		stores.markLive(session)
		#expect(stores.reapIdle().isEmpty)

		stores.markClosed(session)
		#expect(stores.reapIdle() == [session])
		#expect(stores.count == 0)
	}
}


// MARK: - the grace window

@Suite("stage 0 — idle grace")
struct SpineReapIdleGraceTests {
	private func key(_ byte: UInt8) -> SessionKey { SessionKey(hash: [byte]) }

	@Test("the default grace keeps a closed store for fifteen ticks and reaps on the sixteenth")
	func defaultGraceKeepsClosedStore() throws {
		let stores = SessionStores()
		#expect(stores.idleGraceTicks == 15)
		let session = key(5)
		_ = try #require(stores.resolve(for: session) { Tally() }.store)
		stores.markLive(session)
		stores.markClosed(session)

		for tick in 1...15 {
			#expect(stores.reapIdle().isEmpty, "tick \(tick) must keep the closed store")
			#expect(stores.count == 1)
		}
		#expect(stores.reapIdle() == [session])
		#expect(stores.count == 0)
	}

	@Test("markLive resets the grace countdown")
	func markLiveResetsGrace() throws {
		let stores = SessionStores()
		let session = key(6)
		_ = try #require(stores.resolve(for: session) { Tally() }.store)
		stores.markLive(session)
		stores.markClosed(session)
		for _ in 1...10 { #expect(stores.reapIdle().isEmpty) }
		// the socket came back, then dropped again: a fresh grace window
		stores.markLive(session)
		stores.markClosed(session)
		for _ in 1...10 { #expect(stores.reapIdle().isEmpty) }
		#expect(stores.count == 1)
		for _ in 1...6 { _ = stores.reapIdle() }
		#expect(stores.count == 0)
	}

	@Test("a fresh render resets the grace countdown")
	func resolveResetsGrace() throws {
		let stores = SessionStores()
		let session = key(7)
		_ = try #require(stores.resolve(for: session) { Tally() }.store)
		stores.markLive(session)
		stores.markClosed(session)
		for _ in 1...10 { #expect(stores.reapIdle().isEmpty) }
		// a page GET rendered the session again: it is activity, not abandonment
		_ = try #require(stores.resolve(for: session) { Tally() }.store)
		for _ in 1...10 { #expect(stores.reapIdle().isEmpty) }
		#expect(stores.count == 1)
		for _ in 1...6 { _ = stores.reapIdle() }
		#expect(stores.count == 0)
	}

	@Test("pressure eviction ignores the grace so the cap still bounds idle stores")
	func pressureStillBoundsIdleStores() throws {
		let stores = SessionStores(maxSessions: 2)
		let first = key(8)
		_ = try #require(stores.resolve(for: first) { Tally() }.store)
		for index in 0..<5 {
			_ = stores.resolve(for: key(UInt8(20 + index))) { Tally() }
		}
		#expect(stores.count <= stores.maxSessions)
		#expect(stores.existing(for: first, as: Tally.self) == nil)
	}
}
