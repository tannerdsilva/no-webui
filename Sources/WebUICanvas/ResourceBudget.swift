import WebUIWire

// the resource budgets (D7).
//
// a pi 5's unified memory is the ceiling this file encodes. decoded bitmaps
// live outside wasm32 linear memory — the host owns them behind a
// `BrowserHandle` — and the kernel's job is to keep their decoded total at or
// below 32 MiB while telling the host exactly which handles to release. the
// tile atlas is the second ceiling: 16 tiles of 512×512 RGBA is 16 MiB of
// vram-safe scratch, and the pool never allocates a seventeenth.
//
// both are strict: the eviction loop runs until the total is at or below the
// cap, never "one eviction per insert", and every evicted handle is released
// through the same deterministic path. `evictedIDs`/`evictedKeys` and
// `releaseCount` make the accounting observable to a test, which is what lets
// the boundary be asserted byte-for-byte instead of described. both histories
// are bounded (`maxEvictionHistory`): a multi-hour session on a 2 GB pi 5 must
// not grow a diagnostics array by one record per eviction for ever.

// MARK: - BrowserHandleKey

/// the composite identity of one host handle: the host table its slot lives
/// in, and the slot number the host minted.
///
/// `BrowserHandle` is move-only, so a cache cannot store one; this is the
/// copyable pair it stores instead. keying on the pair rather than on `id`
/// alone is what keeps two host tables from colliding on one slot number —
/// image slot 1 and worker slot 1 are different host resources, and an
/// id-only key both let one overwrite the other and leaked the handle it
/// displaced.
@frozen
public struct BrowserHandleKey: Sendable, Hashable {
	/// the host table the slot lives in.
	public let kind: BrowserHandle.Kind
	/// the slot number the host minted.
	public let id: UInt32

	public init(kind: BrowserHandle.Kind, id: UInt32) {
		self.kind = kind
		self.id = id
	}
}

// MARK: - BitmapLRU

/// a decoded-RGBA bitmap cache bounded at 32 MiB.
///
/// entries are keyed by the composite `(kind, id)` host handle identity; the
/// cache stores a `BrowserHandleKey` rather than the move-only `BrowserHandle`
/// itself, and mints a fresh handle at eviction to release exactly that host
/// slot. inserting past the cap evicts least-recently-used entries until the
/// new entry fits, so `totalBytes` is never above `byteCap` once an insert
/// returns.
///
/// the single-argument doors (`contains(id:)`, `entry(for:)`, `touch(id:)`,
/// `remove(id:)`) default to the image table — the only kind the cache held
/// before the key existed — so an image caller keeps its old spelling while
/// every other kind is explicit and collision-free.
public struct BitmapLRU: Sendable {

	/// the decoded-RGBA ceiling: 32 MiB.
	public static let byteCap = 32 * 1024 * 1024

	/// one cached bitmap: its host identity, its decoded weight, and its
	/// recency stamp (larger is newer).
	public struct Entry: Sendable, Hashable {
		/// the host slot number.
		public let id: UInt32
		/// the host table the slot lives in.
		public let kind: BrowserHandle.Kind
		/// the decoded size in bytes (`width * height * 4`).
		public let byteCount: Int
		/// the recency stamp; larger is newer.
		public let stamp: UInt64

		/// the composite identity this entry is cached under.
		public var key: BrowserHandleKey { BrowserHandleKey(kind: kind, id: id) }

		public init(id: UInt32, kind: BrowserHandle.Kind, byteCount: Int, stamp: UInt64) {
			self.id = id
			self.kind = kind
			self.byteCount = byteCount
			self.stamp = stamp
		}
	}

	/// the live entries, in insertion order.
	public private(set) var entries: [Entry] = []

	/// the sum of every live entry's `byteCount`.
	public private(set) var totalBytes: Int = 0

	/// the ids evicted by the cap, oldest eviction first, at most
	/// `maxEvictionHistory` records long.
	public private(set) var evictedIDs: [UInt32] = []

	/// how many host handles this cache has released (evictions, explicit
	/// removals, and refused inserts), the observable half of "deterministic
	/// release".
	public private(set) var releaseCount: Int = 0

	/// the most eviction records `evictedIDs` keeps: when a new record would
	/// overflow, the oldest is dropped, so a multi-hour session cannot grow
	/// the history without bound.
	public let maxEvictionHistory: Int

	private var nextStamp: UInt64 = 1

	/// - parameter maxEvictionHistory: how many eviction records to keep; the
	///   default 256 is enough diagnostic tail for one session without
	///   retaining an unbounded log on a 2 GB host.
	public init(maxEvictionHistory: Int = 256) {
		self.maxEvictionHistory = Swift.max(0, maxEvictionHistory)
	}

	/// the number of live entries.
	public var count: Int { entries.count }

	/// whether the cache holds no entries.
	public var isEmpty: Bool { entries.isEmpty }

	/// whether the accounting invariant holds: the decoded total is at or
	/// below the cap.
	public var isWithinCap: Bool { totalBytes <= Self.byteCap }

	/// whether `id` in `kind`'s host table is cached.
	public func contains(kind: BrowserHandle.Kind = .image, id: UInt32) -> Bool {
		entry(kind: kind, id: id) != nil
	}

	/// whether the handle named by `key` is cached.
	public func contains(_ key: BrowserHandleKey) -> Bool {
		entry(key) != nil
	}

	/// the entry cached under `id` in `kind`'s host table, or `nil`.
	public func entry(kind: BrowserHandle.Kind = .image, id: UInt32) -> Entry? {
		entries.first { $0.kind == kind && $0.id == id }
	}

	/// the entry cached under `id` in the image table, or `nil`.
	///
	/// the single-argument door of the pre-key API; it is exactly
	/// `entry(kind: .image, id:)`.
	public func entry(for id: UInt32) -> Entry? {
		entry(kind: .image, id: id)
	}

	/// the entry cached under `key`, or `nil`.
	public func entry(_ key: BrowserHandleKey) -> Entry? {
		entries.first { $0.key == key }
	}

	// MARK: - insertion

	/// cache a host handle with a known decoded weight, taking ownership of
	/// the handle identity.
	///
	/// the handle value is spent by this call: on success the cache owns
	/// `(kind, id)` and releases it when it is evicted or removed; on refusal
	/// the handle is released immediately and counted. returns whether the
	/// entry was accepted (a weight above the cap can never fit).
	@discardableResult
	public mutating func insert(_ handle: consuming BrowserHandle, byteCount: Int) -> Bool {
		let kind = handle.kind
		let id = handle.id
		guard byteCount > 0, byteCount <= Self.byteCap else {
			handle.release()
			releaseCount += 1
			return false
		}
		let accepted = insert(kind: kind, id: id, byteCount: byteCount)
		if !accepted {
			handle.release()
			releaseCount += 1
		}
		return accepted
	}

	/// cache a host identity by `(kind, id)` and decoded weight.
	@discardableResult
	public mutating func insert(kind: BrowserHandle.Kind, id: UInt32, byteCount: Int) -> Bool {
		insert(BrowserHandleKey(kind: kind, id: id), byteCount: byteCount)
	}

	/// cache a host identity by composite key and decoded weight.
	///
	/// re-inserting an existing key re-weights it in place (the host slot did
	/// not change, so nothing is released); otherwise the entry is appended
	/// with the newest stamp.
	@discardableResult
	public mutating func insert(_ key: BrowserHandleKey, byteCount: Int) -> Bool {
		guard byteCount > 0, byteCount <= Self.byteCap else { return false }
		if let index = entries.firstIndex(where: { $0.key == key }) {
			totalBytes -= entries[index].byteCount
			entries.remove(at: index)
		}
		while totalBytes + byteCount > Self.byteCap {
			guard let victimIndex = entries.indices.min(by: { entries[$0].stamp < entries[$1].stamp }) else {
				return false
			}
			let victim = entries.remove(at: victimIndex)
			totalBytes -= victim.byteCount
			let handle = BrowserHandle(kind: victim.kind, id: victim.id)
			handle.release()
			releaseCount += 1
			recordEviction(victim.id)
		}
		entries.append(Entry(id: key.id, kind: key.kind, byteCount: byteCount, stamp: nextStamp))
		nextStamp += 1
		totalBytes += byteCount
		return true
	}

	// MARK: - recency and removal

	/// mark `id` in `kind`'s host table as most recently used.
	@discardableResult
	public mutating func touch(kind: BrowserHandle.Kind = .image, id: UInt32) -> Bool {
		touch(BrowserHandleKey(kind: kind, id: id))
	}

	/// mark the handle named by `key` as most recently used.
	@discardableResult
	public mutating func touch(_ key: BrowserHandleKey) -> Bool {
		guard let index = entries.firstIndex(where: { $0.key == key }) else { return false }
		let existing = entries[index]
		entries[index] = Entry(id: existing.id, kind: existing.kind,
							   byteCount: existing.byteCount, stamp: nextStamp)
		nextStamp += 1
		return true
	}

	/// remove `id` from `kind`'s host table and release its host handle.
	@discardableResult
	public mutating func remove(kind: BrowserHandle.Kind = .image, id: UInt32) -> Bool {
		remove(BrowserHandleKey(kind: kind, id: id))
	}

	/// remove the handle named by `key` and release it.
	@discardableResult
	public mutating func remove(_ key: BrowserHandleKey) -> Bool {
		guard let index = entries.firstIndex(where: { $0.key == key }) else { return false }
		let entry = entries.remove(at: index)
		totalBytes -= entry.byteCount
		let handle = BrowserHandle(kind: entry.kind, id: entry.id)
		handle.release()
		releaseCount += 1
		return true
	}

	/// release every cached handle and empty the cache.
	public mutating func removeAll() {
		for entry in entries {
			let handle = BrowserHandle(kind: entry.kind, id: entry.id)
			handle.release()
			releaseCount += 1
		}
		entries.removeAll()
		totalBytes = 0
	}

	// MARK: - internals

	/// append one eviction record, dropping the oldest when the history is
	/// already at `maxEvictionHistory`.
	private mutating func recordEviction(_ id: UInt32) {
		evictedIDs.append(id)
		let overflow = evictedIDs.count - maxEvictionHistory
		if overflow > 0 {
			evictedIDs.removeFirst(overflow)
		}
	}
}

// MARK: - TileKey

/// one tile's atlas-space coordinate: `(x, y)` in tile units, 8 bytes.
@frozen
public struct TileKey: Sendable, Hashable {
	/// the tile column.
	public var x: Int32
	/// the tile row.
	public var y: Int32

	public init(x: Int32, y: Int32) {
		self.x = x
		self.y = y
	}
}

// MARK: - Tile

/// one 512×512 RGBA tile resident in the atlas.
public struct Tile: Sendable, Hashable {
	/// the tile's atlas coordinate.
	public let key: TileKey
	/// the atlas slot (`0..<TilePool.capacity`).
	public let slot: Int
	/// the tile's byte size; always `TilePool.tileByteCount`.
	public let byteCount: Int
	/// whether the tile has unsaved edits.
	public var isDirty: Bool
	/// the recency stamp; larger is newer.
	public var stamp: UInt64

	public init(key: TileKey, slot: Int, byteCount: Int, isDirty: Bool, stamp: UInt64) {
		self.key = key
		self.slot = slot
		self.byteCount = byteCount
		self.isDirty = isDirty
		self.stamp = stamp
	}
}

// MARK: - TilePool

/// a dirty-tile atlas bounded at 16 tiles of 512×512 RGBA (16 MiB).
///
/// a tile that already exists is touched and returned; a new tile evicts the
/// least-recently-used **clean** tile first, and only when every tile is dirty
/// does it evict the least-recently-used dirty one. the hard cap is asserted
/// after every acquire, so the pool can never hold a seventeenth tile — the
/// VideoCore VII ceiling is an invariant, not a best effort.
public struct TilePool: Sendable {

	/// the tile edge in pixels.
	public static let tileEdge = 512

	/// one tile's RGBA byte size: 1 MiB.
	public static let tileByteCount = tileEdge * tileEdge * 4

	/// the maximum resident tiles: 16.
	public static let capacity = 16

	/// the atlas byte ceiling: 16 MiB.
	public static let byteCap = capacity * tileByteCount

	/// the resident tiles, in acquisition order.
	public private(set) var tiles: [Tile] = []

	/// the keys evicted by the cap, oldest eviction first, at most
	/// `maxEvictionHistory` records long.
	public private(set) var evictedKeys: [TileKey] = []

	/// the most eviction records `evictedKeys` keeps: when a new record would
	/// overflow, the oldest is dropped, so a multi-hour session cannot grow
	/// the history without bound.
	public let maxEvictionHistory: Int

	private var nextStamp: UInt64 = 1

	/// - parameter maxEvictionHistory: how many eviction records to keep; the
	///   default 256 is the same bound `BitmapLRU` uses.
	public init(maxEvictionHistory: Int = 256) {
		self.maxEvictionHistory = Swift.max(0, maxEvictionHistory)
	}

	/// the number of resident tiles.
	public var count: Int { tiles.count }

	/// the resident byte total.
	public var totalBytes: Int { tiles.count * Self.tileByteCount }

	/// whether both cap invariants hold.
	public var isWithinCap: Bool { tiles.count <= Self.capacity && totalBytes <= Self.byteCap }

	/// the resident tile for `key`, or `nil`.
	public func tile(for key: TileKey) -> Tile? {
		tiles.first { $0.key == key }
	}

	// MARK: - acquire

	/// return the tile for `key`, allocating one if needed.
	///
	/// an allocation at capacity evicts one tile first, so this always
	/// succeeds while the cap holds. the result may be discarded when the
	/// caller only needs the tile resident.
	@discardableResult
	public mutating func acquire(_ key: TileKey) -> Tile {
		if let index = tiles.firstIndex(where: { $0.key == key }) {
			tiles[index].stamp = nextStamp
			nextStamp += 1
			return tiles[index]
		}
		if tiles.count == Self.capacity {
			evictOne()
		}
		precondition(tiles.count < Self.capacity, "TilePool exceeded its 16-tile cap")
		let slot = firstFreeSlot()
		tiles.append(Tile(key: key, slot: slot, byteCount: Self.tileByteCount,
						  isDirty: false, stamp: nextStamp))
		nextStamp += 1
		precondition(totalBytes <= Self.byteCap, "TilePool exceeded its 16 MiB byte cap")
		return tiles[tiles.count - 1]
	}

	// MARK: - tile state

	/// mark `key` dirty; returns `false` when it is not resident.
	@discardableResult
	public mutating func markDirty(_ key: TileKey) -> Bool {
		guard let index = tiles.firstIndex(where: { $0.key == key }) else { return false }
		tiles[index].isDirty = true
		return true
	}

	/// mark `key` clean; returns `false` when it is not resident.
	@discardableResult
	public mutating func markClean(_ key: TileKey) -> Bool {
		guard let index = tiles.firstIndex(where: { $0.key == key }) else { return false }
		tiles[index].isDirty = false
		return true
	}

	/// drop `key` without recording an eviction; returns `false` when it is
	/// not resident.
	@discardableResult
	public mutating func release(_ key: TileKey) -> Bool {
		guard let index = tiles.firstIndex(where: { $0.key == key }) else { return false }
		tiles.remove(at: index)
		return true
	}

	// MARK: - internals

	/// evict the least-recently-used clean tile, or the least-recently-used
	/// dirty tile when every tile is dirty.
	private mutating func evictOne() {
		let cleanIndices = tiles.indices.filter { !tiles[$0].isDirty }
		let candidates = cleanIndices.isEmpty ? Array(tiles.indices) : cleanIndices
		guard let victimIndex = candidates.min(by: { tiles[$0].stamp < tiles[$1].stamp }) else { return }
		let victim = tiles.remove(at: victimIndex)
		recordEviction(victim.key)
	}

	/// append one eviction record, dropping the oldest when the history is
	/// already at `maxEvictionHistory`.
	private mutating func recordEviction(_ key: TileKey) {
		evictedKeys.append(key)
		let overflow = evictedKeys.count - maxEvictionHistory
		if overflow > 0 {
			evictedKeys.removeFirst(overflow)
		}
	}

	/// the lowest atlas slot not currently in use; `count < capacity`
	/// guarantees one exists.
	private func firstFreeSlot() -> Int {
		var used = [Bool](repeating: false, count: Self.capacity)
		for tile in tiles {
			if tile.slot >= 0 && tile.slot < Self.capacity {
				used[tile.slot] = true
			}
		}
		guard let slot = (0..<Self.capacity).first(where: { !used[$0] }) else {
			preconditionFailure("TilePool: no free atlas slot below capacity")
		}
		return slot
	}
}
