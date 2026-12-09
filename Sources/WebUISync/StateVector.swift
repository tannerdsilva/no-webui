import WebUIWire

// MARK: - state vector
//
// the catch-up half of the sync engine (D10): per peer, the highest op counter
// a replica has observed. two replicas compare vectors to learn exactly which
// ops the other is missing, so a reconnect ships the gap instead of the log.

/// a version vector: per peer, the highest op counter observed.
///
/// convergence argument: the join is a pointwise maximum, which is commutative,
/// associative and idempotent — two peers that have seen the same ops have the
/// same vector, whatever order the ops arrived in.
public struct StateVector: Sendable, Equatable {

	private var versions: [UInt32: UInt64]

	public init() {
		versions = [:]
	}

	public init(_ versions: [UInt32: UInt64]) {
		self.versions = versions
	}

	/// the number of peers the vector names.
	public var count: Int { versions.count }

	/// the named peers, sorted.
	public var peers: [UInt32] { versions.keys.sorted() }

	/// the highest counter observed for `peerID`; 0 when the peer is unknown.
	public subscript(peerID: UInt32) -> UInt64 { versions[peerID] ?? 0 }

	/// record that `counter` has been observed for `peerID`.
	///
	/// returns whether the vector advanced (a stale or duplicate observation
	/// changes nothing).
	@discardableResult
	public mutating func observe(_ peerID: UInt32, _ counter: UInt64) -> Bool {
		guard counter > (versions[peerID] ?? 0) else { return false }
		versions[peerID] = counter
		return true
	}

	/// record that `stamp` has been observed.
	@discardableResult
	public mutating func observe(_ stamp: HLC) -> Bool {
		observe(stamp.peerID, UInt64(stamp.counter))
	}

	/// merge `other` into this vector, taking the pointwise maximum.
	///
	/// returns the number of peers whose counter advanced.
	@discardableResult
	public mutating func merge(_ other: StateVector) -> Int {
		var changed = 0
		for (peer, counter) in other.versions {
			if counter > (versions[peer] ?? 0) {
				versions[peer] = counter
				changed += 1
			}
		}
		return changed
	}

	/// whether this vector has seen at least everything `other` has.
	public func dominates(_ other: StateVector) -> Bool {
		for (peer, counter) in other.versions where (versions[peer] ?? 0) < counter {
			return false
		}
		return true
	}

	/// whether neither vector dominates the other (both are missing ops).
	public func concurrent(with other: StateVector) -> Bool {
		!dominates(other) && !other.dominates(self)
	}

	/// how many ops this vector is missing to catch up with `other`, per peer.
	public func missingCounts(from other: StateVector) -> [UInt32: UInt64] {
		var missing: [UInt32: UInt64] = [:]
		for (peer, counter) in other.versions {
			let known = versions[peer] ?? 0
			if counter > known { missing[peer] = counter - known }
		}
		return missing
	}

	// MARK: - wire bytes

	/// the vector's wire bytes: a big-endian count, then each peer's id and
	/// counter, sorted by peer so the encoding is canonical.
	public var encoded: [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(4 + versions.count * 12)
		ByteCodec.appendUInt32(UInt32(versions.count), into: &out)
		for peer in peers {
			ByteCodec.appendUInt32(peer, into: &out)
			ByteCodec.appendUInt64(versions[peer] ?? 0, into: &out)
		}
		return out
	}

	/// decode a vector from its wire bytes, or `nil` when the bytes are
	/// truncated or the declared count does not fit.
	public static func decode(_ bytes: [UInt8]) -> StateVector? {
		guard bytes.count >= 4 else { return nil }
		let count = Int(ByteCodec.readUInt32(bytes, at: 0))
		guard bytes.count >= 4 + count * 12 else { return nil }
		var versions: [UInt32: UInt64] = [:]
		for index in 0..<count {
			let offset = 4 + index * 12
			versions[ByteCodec.readUInt32(bytes, at: offset)] = ByteCodec.readUInt64(bytes, at: offset + 4)
		}
		return StateVector(versions)
	}
}
