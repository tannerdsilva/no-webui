// MARK: - BoundedOrderTable
//
// one bounded, order-remembering table: a key→value map with a fixed capacity
// that evicts its oldest live entry when a new key would overflow it.
//
// the four hand-rolled copies of this shape — the server's diff state, the two
// scene hosts' render-token tables and the scene observation table — now share
// this one. they agree on FIFO eviction and disagree on one point: what writing
// an existing key does to its place in the order. that difference is a policy
// (``Reinsert``), not a fork: the scene hosts and the observation table keep
// the first insertion's place, the diff state's entries move to the newest
// position (a session re-rendered a thousand times must be the last evicted).

/// a bounded key/value table that remembers insertion order and evicts the
/// oldest entry first.
///
/// the map answers in O(1); the order is an append-only queue consumed from its
/// head, so an eviction is O(1) amortised rather than a sort or a re-scan. an
/// order row is stale when its key was written again under a newer generation
/// (``Reinsert/moveToNewest``) or dropped (``remove(_:)``), and a stale row is
/// skipped without touching the map: the key's newer row is further down the
/// queue and is seen (or consumed) then. the queue is compacted once it grows
/// past `capacity * 4` rows, keeping exactly the live rows in order.
package struct BoundedOrderTable<Key: Hashable & Sendable, Value: Sendable>: Sendable {
	/// what writing an existing key does to its place in the eviction order.
	package enum Reinsert: Sendable {
		/// the key keeps the place its first insertion gave it: the order is
		/// first-insertion order and a write moves only the value. (a table
		/// whose rows are created once and refreshed later: the scene hosts'
		/// render-token tables and the observation table.)
		case keepPlace
		/// the key moves to the newest position: the order is most-recent-write
		/// order, so a key written again becomes the last one evicted. (the
		/// server's diff state: a session whose page is re-rendered must not
		/// fall off the table while it is the busiest.)
		case moveToNewest
	}

	/// one live row: the value, and the generation its order row was written
	/// under. an order row carrying another generation is a superseded write.
	private struct Entry: Sendable {
		var value: Value
		let generation: UInt64
	}

	/// the live entries.
	private var entries: [Key: Entry] = [:]
	/// every write's `(key, generation)`, oldest first. rows are never removed in
	/// place: `head` consumes them and compaction rebuilds the rest.
	private var order: [(key: Key, generation: UInt64)] = []
	/// how many leading `order` rows have been consumed.
	private var head = 0
	private var nextGeneration: UInt64 = 0

	/// how many live entries the table keeps.
	package let capacity: Int
	/// what a write to an existing key does to its place in the order.
	package let reinsert: Reinsert

	package init(capacity: Int, reinsert: Reinsert = .keepPlace) {
		self.capacity = max(1, capacity)
		self.reinsert = reinsert
	}

	/// the value for `key`, or nil when the table does not hold it.
	///
	/// a write replaces the value of a key the table already holds **in place**:
	/// the row keeps its generation and its place in the eviction order whatever
	/// ``reinsert`` says (the door for a row that is refreshed, not re-inserted).
	/// writing a key the table does not hold inserts it as a new row, and may
	/// evict the oldest one. write nil to drop the key.
	package subscript(key: Key) -> Value? {
		get { entries[key]?.value }
		set {
			guard let newValue else {
				remove(key)
				return
			}
			if let existing = entries[key] {
				entries[key] = Entry(value: newValue, generation: existing.generation)
			} else {
				insert(newValue, for: key)
			}
		}
	}

	/// how many live entries the table holds. never above ``capacity``.
	package var count: Int { entries.count }

	/// whether the table holds no entry.
	package var isEmpty: Bool { entries.isEmpty }

	/// the live keys, oldest first.
	///
	/// a lazy snapshot of the table's two collections: both are copy-on-write, so
	/// taking the snapshot copies no bytes, and a caller can read (or mutate the
	/// table through its own lock) while it walks. rows consumed or superseded are
	/// skipped by the same generation check eviction uses.
	package var orderedKeys: some Sequence<Key> {
		let entries = self.entries
		let order = self.order
		let head = self.head
		return order[head...].lazy.compactMap { row in
			entries[row.key]?.generation == row.generation ? row.key : nil
		}
	}

	/// the live values in ``orderedKeys`` order — the same lazy snapshot.
	package var orderedValues: some Sequence<Value> {
		let entries = self.entries
		let order = self.order
		let head = self.head
		return order[head...].lazy.compactMap { row in
			guard let entry = entries[row.key], entry.generation == row.generation else { return nil }
			return entry.value
		}
	}

	/// write `value` for `key`, evicting the oldest live entry when the table is
	/// over ``capacity``; answers the evicted row, or nil when none was dropped.
	///
	/// an existing key's write follows ``reinsert``: ``Reinsert/keepPlace``
	/// leaves the order alone (and so evicts nothing), ``Reinsert/moveToNewest``
	/// re-appends the key at the newest position.
	@discardableResult
	package mutating func insert(_ value: Value, for key: Key) -> (key: Key, value: Value)? {
		if let existing = entries[key] {
			switch reinsert {
			case .keepPlace:
				entries[key] = Entry(value: value, generation: existing.generation)
				return nil
			case .moveToNewest:
				nextGeneration &+= 1
				entries[key] = Entry(value: value, generation: nextGeneration)
				order.append((key, nextGeneration))
			}
		} else {
			nextGeneration &+= 1
			entries[key] = Entry(value: value, generation: nextGeneration)
			order.append((key, nextGeneration))
		}
		return evictDownToCapacity()
	}

	/// drop `key`'s value; its order rows become stale and are skipped by the
	/// generation check. answers the value that was held, or nil.
	@discardableResult
	package mutating func remove(_ key: Key) -> Value? {
		entries.removeValue(forKey: key)?.value
	}

	/// empty the table.
	package mutating func removeAll() {
		entries.removeAll()
		order.removeAll()
		head = 0
	}

	/// drop the oldest live entries until the table holds ``capacity``.
	private mutating func evictDownToCapacity() -> (key: Key, value: Value)? {
		var evicted: (key: Key, value: Value)?
		while entries.count > capacity, head < order.count {
			let row = order[head]
			head += 1
			guard let current = entries[row.key], current.generation == row.generation else { continue }
			entries.removeValue(forKey: row.key)
			evicted = (row.key, current.value)
		}
		compactIfNeeded()
		return evicted
	}

	/// rebuild the queue from the live rows when it has accumulated too many
	/// superseded ones. filtering preserves order, so eviction still reads
	/// oldest-first afterwards.
	private mutating func compactIfNeeded() {
		// an absurd capacity must not trap on the multiply; the table simply
		// never compacts, which is the unbounded behaviour it had.
		let limit = capacity > Int.max / 4 ? Int.max : capacity * 4
		guard order.count > limit else { return }
		var kept: [(key: Key, generation: UInt64)] = []
		kept.reserveCapacity(entries.count)
		for row in order where entries[row.key]?.generation == row.generation {
			kept.append(row)
		}
		order = kept
		head = 0
	}
}
