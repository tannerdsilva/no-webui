// MARK: - hybrid logical clock
//
// the causal stamp every sync operation carries (D10). it lives on the wire
// leaf rather than in `WebUISync` because it is wire vocabulary: a durable op
// frame (WUI2's `durableOp` lane) names its stamp in bytes, and the server and
// the browser wasm both read those bytes with the same decoder.
//
// a hybrid logical clock is wall time plus a counter: two events in the same
// second still get distinct stamps, and a peer that receives a stamp ahead of
// its own clock advances past it. the peer id is the last tie-breaker, so two
// peers that mint the same (epoch, counter) pair — which is common when both
// start at zero — still have a total order. that total order is what lets
// every CRDT here resolve a conflict without consulting delivery order.

/// a 16-byte hybrid logical clock stamp: wall time, a same-instant counter, and
/// the peer that minted it.
///
/// layout, big-endian, time-first — the WUI2 house style:
///
/// ```text
/// offset  size  field
/// 0       8     epochSeconds  UInt64
/// 8       4     counter       UInt32
/// 12      4     peerID        UInt32
/// ```
///
/// ``Comparable`` is a total order: epoch, then counter, then peer. the order
/// is also the wire order, so a sort of the encoded bytes is a sort of the
/// stamps.
public struct HLC: Sendable, Hashable, Comparable {

	/// the stamp's wire size.
	public static let byteCount = 16

	/// seconds since the unix epoch.
	public var epochSeconds: UInt64

	/// the same-second sequence number.
	public var counter: UInt32

	/// the peer that minted the stamp.
	public var peerID: UInt32

	public init(epochSeconds: UInt64, counter: UInt32, peerID: UInt32) {
		self.epochSeconds = epochSeconds
		self.counter = counter
		self.peerID = peerID
	}

	/// the smallest stamp: epoch 0, counter 0, peer 0.
	public static let zero = HLC(epochSeconds: 0, counter: 0, peerID: 0)

	/// total order: epoch, then counter, then peer.
	public static func < (lhs: HLC, rhs: HLC) -> Bool {
		if lhs.epochSeconds != rhs.epochSeconds { return lhs.epochSeconds < rhs.epochSeconds }
		if lhs.counter != rhs.counter { return lhs.counter < rhs.counter }
		return lhs.peerID < rhs.peerID
	}

	// MARK: - wire bytes

	/// the stamp's 16 wire bytes.
	public var encoded: [UInt8] {
		var out: [UInt8] = []
		out.reserveCapacity(HLC.byteCount)
		encode(into: &out)
		return out
	}

	/// append the stamp's 16 wire bytes to `bytes`.
	public func encode(into bytes: inout [UInt8]) {
		ByteCodec.appendUInt64(epochSeconds, into: &bytes)
		ByteCodec.appendUInt32(counter, into: &bytes)
		ByteCodec.appendUInt32(peerID, into: &bytes)
	}

	/// decode a stamp from the start of `bytes`, or `nil` when fewer than 16
	/// bytes are present.
	public static func decode(_ bytes: [UInt8]) -> HLC? {
		decode(bytes, at: 0)
	}

	/// decode a stamp at `offset`, or `nil` when the bytes do not reach
	/// `offset + 16`.
	public static func decode(_ bytes: [UInt8], at offset: Int) -> HLC? {
		guard offset >= 0, bytes.count >= offset + HLC.byteCount else { return nil }
		return HLC(
			epochSeconds: ByteCodec.readUInt64(bytes, at: offset),
			counter: ByteCodec.readUInt32(bytes, at: offset + 8),
			peerID: ByteCodec.readUInt32(bytes, at: offset + 12)
		)
	}

	/// decode a stamp from a slice, or `nil` when it holds fewer than 16 bytes.
	public static func decode(_ bytes: ArraySlice<UInt8>) -> HLC? {
		guard bytes.count >= HLC.byteCount else { return nil }
		return decode(Array(bytes.prefix(HLC.byteCount)))
	}

	// MARK: - clock arithmetic

	/// the next stamp this peer would mint at the same wall time.
	public func tick() -> HLC {
		HLC(epochSeconds: epochSeconds, counter: counter &+ 1, peerID: peerID)
	}

	/// the next stamp this peer mints at wall time `now` (unix seconds).
	///
	/// the wall-clock rule: the epoch is the later of `now` and this stamp's
	/// epoch, so a clock that reads behind the last stamp never moves the stamp
	/// backwards. the counter increments only when the epoch did not advance
	/// (same-second events still get distinct stamps); an epoch advance resets
	/// it to zero. the peer is the one the caller names, so a stamp minted for a
	/// peer carries that peer's tie-breaker. `&+` wraps on the counter at
	/// `UInt32.max`, the same arithmetic ``tick()`` keeps.
	public func next(peer: UInt32, now: UInt64) -> HLC {
		let epoch = max(now, epochSeconds)
		return HLC(
			epochSeconds: epoch,
			counter: epoch == epochSeconds ? counter &+ 1 : 0,
			peerID: peer
		)
	}

	/// merge a received stamp into this peer's clock (the HLC receive rule).
	///
	/// the result is strictly greater than both inputs and keeps this peer's
	/// id, so a local event that follows a remote one is causally after it.
	public func merged(with remote: HLC) -> HLC {
		if remote.epochSeconds > epochSeconds {
			return HLC(epochSeconds: remote.epochSeconds, counter: remote.counter &+ 1, peerID: peerID)
		}
		if remote.epochSeconds == epochSeconds {
			return HLC(epochSeconds: epochSeconds, counter: max(counter, remote.counter) &+ 1, peerID: peerID)
		}
		return HLC(epochSeconds: epochSeconds, counter: counter &+ 1, peerID: peerID)
	}
}
