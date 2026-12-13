import Testing
import WebUICanvas
import WebUIWire

// the composite handle key's suite (F09).
//
// `BitmapLRU` used to key on the bare slot number, so an image slot and a
// worker slot that happened to share an id overwrote each other and the
// displaced handle was never released. `BrowserHandleKey` is the `(kind, id)`
// pair that makes those two entries distinct, and `maxEvictionHistory` is the
// bound that keeps a multi-hour session's eviction log finite. the first test
// is the collision (it fails on an id-only key); the second drives 300
// evictions through both caches and checks the history caps while the release
// accounting stays exact.

@Suite struct BitmapHandleKeyTests {

	@Test func bitmapLRUDistinguishesHandlesByKindAndID() {
		var cache = BitmapLRU()
		#expect(cache.insert(kind: .image, id: 1, byteCount: 100) == true)
		#expect(cache.insert(kind: .worker, id: 1, byteCount: 200) == true)
		// an id-only key folds these into one 200-byte entry.
		#expect(cache.count == 2)
		#expect(cache.totalBytes == 300)
		#expect(cache.contains(kind: .image, id: 1))
		#expect(cache.contains(kind: .worker, id: 1))
		#expect(cache.contains(BrowserHandleKey(kind: .worker, id: 1)))
		#expect(cache.entry(kind: .image, id: 1)?.byteCount == 100)
		#expect(cache.entry(kind: .worker, id: 1)?.byteCount == 200)
		#expect(cache.entry(kind: .image, id: 1)?.key == BrowserHandleKey(kind: .image, id: 1))
		// the single-argument doors keep the image default.
		#expect(cache.contains(id: 1))
		#expect(cache.entry(for: 1)?.kind == .image)
		#expect(cache.entry(for: 1)?.byteCount == 100)
		// per-kind removal: dropping the image leaves the worker resident.
		#expect(cache.remove(kind: .image, id: 1) == true)
		#expect(cache.count == 1)
		#expect(cache.totalBytes == 200)
		#expect(cache.releaseCount == 1)
		#expect(cache.contains(kind: .image, id: 1) == false)
		#expect(cache.contains(kind: .worker, id: 1))
		#expect(cache.remove(id: 1) == false)
		#expect(cache.remove(BrowserHandleKey(kind: .worker, id: 1)) == true)
		#expect(cache.isEmpty)
		#expect(cache.releaseCount == 2)
	}

	@Test func evictionHistoryIsBounded() {
		let historyCap = 64
		#expect(BitmapLRU().maxEvictionHistory == 256)
		#expect(TilePool().maxEvictionHistory == 256)

		// 300 cap evictions: four 8 MiB entries fill the 32 MiB cache, then
		// every further 8 MiB insert evicts exactly the oldest entry.
		var cache = BitmapLRU(maxEvictionHistory: historyCap)
		let eightMiB = 8 * 1024 * 1024
		for id in UInt32(1)...4 {
			#expect(cache.insert(kind: .image, id: id, byteCount: eightMiB) == true)
		}
		#expect(cache.evictedIDs.isEmpty)
		for offset in UInt32(0)..<300 {
			#expect(cache.insert(kind: .image, id: 100 + offset, byteCount: eightMiB) == true)
		}
		#expect(cache.releaseCount == 300)
		#expect(cache.count == 4)
		#expect(cache.isWithinCap)
		// ids 1...4 then 100...395 were evicted oldest-first; the newest 64
		// records survive and the oldest 236 were dropped.
		#expect(cache.evictedIDs.count == historyCap)
		#expect(cache.evictedIDs.first == 332)
		#expect(cache.evictedIDs.last == 395)
		#expect(cache.evictedIDs == Array(UInt32(332)...UInt32(395)))

		// the same 300 evictions through the 16-tile pool: acquiring a 17th
		// tile evicts the oldest clean one, one per acquire.
		var pool = TilePool(maxEvictionHistory: historyCap)
		for x in Int32(0)..<Int32(TilePool.capacity) {
			pool.acquire(TileKey(x: x, y: 0))
		}
		#expect(pool.evictedKeys.isEmpty)
		for step in Int32(0)..<300 {
			pool.acquire(TileKey(x: Int32(TilePool.capacity) + step, y: 0))
		}
		#expect(pool.count == TilePool.capacity)
		#expect(pool.isWithinCap)
		#expect(pool.evictedKeys.count == historyCap)
		#expect(pool.evictedKeys.first == TileKey(x: 236, y: 0))
		#expect(pool.evictedKeys.last == TileKey(x: 299, y: 0))
	}

	@Test func evictionHistoryCanBeDisabled() {
		var cache = BitmapLRU(maxEvictionHistory: 0)
		let eightMiB = 8 * 1024 * 1024
		for id in UInt32(1)...4 {
			cache.insert(kind: .image, id: id, byteCount: eightMiB)
		}
		cache.insert(kind: .image, id: 5, byteCount: eightMiB)
		#expect(cache.releaseCount == 1)
		#expect(cache.evictedIDs.isEmpty)
	}
}
