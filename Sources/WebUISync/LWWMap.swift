import WebUIWire

// MARK: - last-writer-wins map
//
// the register half of the sync engine (D10). every key is a register whose
// write is stamped by a hybrid logical clock, so two peers that write the same
// key concurrently agree on the winner without talking to each other.
//
// a removal is a tombstone, not a delete. that is the whole reason the map
// converges: a stale write with a lower stamp cannot resurrect a key that a
// newer removal buried, and a peer that missed the removal still merges to the
// same state as one that saw it.

/// a last-writer-wins map: every key keeps the entry with the greatest ``HLC``
/// stamp seen for it.
///
/// convergence argument: the state is a map of per-key maxima under ``HLC``'s
/// total order. `max` is commutative, associative and idempotent, so the merge
/// of any set of entries — in any order, with duplicates — is the same map.
public struct LWWMap<Key: Hashable & Comparable & Sendable, Value: Sendable>: Sendable {

	/// one key's winning entry.
	public struct Entry: Sendable {

		/// the value, or `nil` when the entry is a tombstone.
		public let value: Value?

		/// the stamp that won this key.
		public let stamp: HLC

		public init(value: Value?, stamp: HLC) {
			self.value = value
			self.stamp = stamp
		}

		/// whether the entry is a removal.
		public var isTombstone: Bool { value == nil }
	}

	private var entries: [Key: Entry]

	public init() {
		entries = [:]
	}

	/// build a map from entries as-is. a caller merging a snapshot in should
	/// use ``merge(_:)`` instead; this initializer is for a decoded snapshot.
	public init(_ entries: [Key: Entry]) {
		self.entries = entries
	}

	/// the number of keys the map has ever seen (live and tombstoned).
	public var count: Int { entries.count }

	/// the number of live keys.
	public var liveCount: Int {
		var live = 0
		for entry in entries.values where entry.value != nil { live += 1 }
		return live
	}

	/// the number of tombstones.
	public var tombstoneCount: Int { count - liveCount }

	/// the live keys, sorted so iteration is deterministic.
	public var keys: [Key] {
		var live: [Key] = []
		for (key, entry) in entries where entry.value != nil { live.append(key) }
		return live.sorted()
	}

	/// the winning entry for `key`, tombstone included.
	public func entry(for key: Key) -> Entry? { entries[key] }

	/// the live value for `key`, or `nil` for an absent key or a tombstone.
	public func value(for key: Key) -> Value? { entries[key]?.value }

	/// the stamp that won `key`, or `nil` for an absent key.
	public func stamp(for key: Key) -> HLC? { entries[key]?.stamp }

	/// write `value` at `stamp`; ignored when an equal-or-greater stamp already
	/// holds the key.
	@discardableResult
	public mutating func set(_ value: Value, for key: Key, at stamp: HLC) -> Bool {
		write(Entry(value: value, stamp: stamp), for: key)
	}

	/// bury `key` at `stamp` with a tombstone.
	@discardableResult
	public mutating func remove(for key: Key, at stamp: HLC) -> Bool {
		write(Entry(value: nil, stamp: stamp), for: key)
	}

	/// merge `other` into this map, keeping the greater stamp per key.
	///
	/// equal-stamp tie-break, matching ``CycleFreeTree``'s deterministic
	/// same-stamp rule: on an equal ``HLC`` stamp a tombstone beats a live
	/// value, in either merge direction (`remove` wins the tie). ``HLC``'s
	/// total order names one peer and one counter per stamp, so two live
	/// values at one stamp cannot come from honest peers; on that
	/// protocol-violating input the entry already held wins and the incoming
	/// live value is ignored. two tombstones at one stamp are identical.
	///
	/// returns the number of keys whose winning entry changed.
	@discardableResult
	public mutating func merge(_ other: LWWMap<Key, Value>) -> Int {
		var changed = 0
		for (key, entry) in other.entries {
			if write(entry, for: key) { changed += 1 }
		}
		return changed
	}

	/// install `entry` when it beats the key's current entry.
	///
	/// the rule is the one ``merge(_:)`` documents: a greater stamp wins; on
	/// an equal stamp a tombstone beats a live value; two live values at one
	/// stamp keep the existing entry; two tombstones at one stamp are equal.
	private mutating func write(_ entry: Entry, for key: Key) -> Bool {
		if let existing = entries[key] {
			if entry.stamp < existing.stamp { return false }
			if entry.stamp == existing.stamp {
				guard entry.isTombstone, !existing.isTombstone else { return false }
			}
		}
		entries[key] = entry
		return true
	}
}

extension LWWMap: Equatable where Value: Equatable {

	/// two maps are equal when every key holds the same value at the same
	/// stamp. `Entry` itself is not `Equatable` because `Value` need not be.
	public static func == (lhs: LWWMap<Key, Value>, rhs: LWWMap<Key, Value>) -> Bool {
		guard lhs.entries.count == rhs.entries.count else { return false }
		for (key, entry) in lhs.entries {
			guard let other = rhs.entries[key], other.stamp == entry.stamp, other.value == entry.value else {
				return false
			}
		}
		return true
	}
}
