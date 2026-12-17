import Testing
import Foundation
import WebUIAuth

/// red-first reproducer for opportunity `token-budget-prune` at base `bb63333`.
/// `SingleUseTokenStore.prune` returns early while `entries.count < 64`, so
/// expired pending reservations never release their issuer's outstanding budget
/// and a caller holding the default budget of five is locked out after five renders.
@Suite("HardeningRedR23Tests")
struct HardeningRedR23Tests {

	@Test("prune drops an expired pending reservation below 64 entries")
	func pruneDropsExpiredEntriesBelowThreshold() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 5)
		let now = Date().timeIntervalSince1970
		#expect(await store.reserve("expired", expiresAt: now - 10, key: "ip:a"))
		await store.prune(now: now)
		#expect(await store.reserve("expired", expiresAt: now + 60, key: "ip:a"))
	}

	@Test("five expired renders do not lock out the next render")
	func fiveExpiredRendersDoNotLockOutTheNextRender() async {
		let store = SingleUseTokenStore(maxEntries: 100, maxOutstandingPerKey: 5)
		let now = Date().timeIntervalSince1970
		for i in 0..<5 {
			#expect(await store.reserve("render-\(i)", expiresAt: now - 10, key: "ip:a"))
		}
		#expect(await store.reserve("render-5", expiresAt: now + 60, key: "ip:a"))
	}
}
