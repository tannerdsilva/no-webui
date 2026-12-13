import WebUIWire

// the pose digest's arithmetic (n3a).
//
// one function pair, shared by the two replicas that must agree: the browser's
// `CanvaScene.poseDigest()` and the room's `CanvaPoseDocument.digest()`. both
// hash the same six fields per stamped shape in ascending id order, so their
// 16-character strings compare directly.
//
// fnv-1a 64, not sha-256: the digest is an equality check between replicas, and
// a canvas leaf that pulled in a hash construction would spend the artifact's
// headroom on a signature nobody checks. fnv-1a is eight lines and spreads the
// float bit patterns as well as anything this size needs.

// MARK: - CanvaPoseHash

/// the digest arithmetic both replicas share.
public enum CanvaPoseHash {
	/// fnv-1a 64 over `bytes`, lowercase hex.
	public static func hex(_ bytes: [UInt8]) -> String {
		var hash: UInt64 = 0xcbf2_9ce4_8422_2325
		for byte in bytes {
			hash ^= UInt64(byte)
			hash = hash &* 0x0000_0100_0000_01b3
		}
		return HexCodec.encode(hash)
	}

	/// the lowercase hex of one 64-bit value, 16 characters.
	public static func hex(_ value: UInt64) -> String {
		HexCodec.encode(value)
	}

	/// append one entry's bytes: id, pose fields, stamp — big-endian.
	public static func append(
		shapeID: UInt32,
		x: Float,
		y: Float,
		rotation: Float,
		scale: Float,
		stamp: HLC,
		into bytes: inout [UInt8]
	) {
		ByteCodec.appendUInt32(shapeID, into: &bytes)
		ByteCodec.appendUInt32(x.bitPattern, into: &bytes)
		ByteCodec.appendUInt32(y.bitPattern, into: &bytes)
		ByteCodec.appendUInt32(rotation.bitPattern, into: &bytes)
		ByteCodec.appendUInt32(scale.bitPattern, into: &bytes)
		stamp.encode(into: &bytes)
	}

	/// append one big-endian `UInt32`.
	public static func appendUInt32(_ value: UInt32, into bytes: inout [UInt8]) {
		ByteCodec.appendUInt32(value, into: &bytes)
	}
}

// MARK: - CanvaPoseHash.StreamingHasher

extension CanvaPoseHash {

	/// the same fnv-1a 64 as ``hex(_:)``, fed one field at a time.
	///
	/// the byte-at-a-time door builds a `[UInt8]` per digest — 36 bytes per
	/// stamped shape, 360 kb on the ten-thousand-shape document — because the
	/// bytes exist only to be hashed. the streaming twin keeps the accumulator
	/// in a local and mixes each field's big-endian bytes as they are read, so a
	/// per-frame `poseDigest()` allocates nothing.
	///
	/// the result is bit-identical to ``hex(_:)`` over what ``append`` would
	/// have written: feed ``combine(shapeID:x:y:rotation:scale:stamp:)`` once per
	/// stamped shape in ascending id order, then read ``digest``.
	public struct StreamingHasher: Sendable, Equatable {

		/// the fnv-1a 64 offset basis.
		public static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325

		/// the fnv-1a 64 prime.
		public static let prime: UInt64 = 0x0000_0100_0000_01b3

		/// the running accumulator.
		public private(set) var value: UInt64

		/// start a digest at the offset basis.
		public init() {
			value = Self.offsetBasis
		}

		/// mix one byte.
		public mutating func combine(_ byte: UInt8) {
			value ^= UInt64(byte)
			value = value &* Self.prime
		}

		/// mix one `UInt32` big-endian, the width ``CanvaPoseHash/append`` writes.
		public mutating func combine(_ word: UInt32) {
			combine(UInt8(truncatingIfNeeded: word >> 24))
			combine(UInt8(truncatingIfNeeded: word >> 16))
			combine(UInt8(truncatingIfNeeded: word >> 8))
			combine(UInt8(truncatingIfNeeded: word))
		}

		/// mix one `UInt64` big-endian, the width a stamp's epoch uses.
		public mutating func combine(_ wide: UInt64) {
			combine(UInt8(truncatingIfNeeded: wide >> 56))
			combine(UInt8(truncatingIfNeeded: wide >> 48))
			combine(UInt8(truncatingIfNeeded: wide >> 40))
			combine(UInt8(truncatingIfNeeded: wide >> 32))
			combine(UInt8(truncatingIfNeeded: wide >> 24))
			combine(UInt8(truncatingIfNeeded: wide >> 16))
			combine(UInt8(truncatingIfNeeded: wide >> 8))
			combine(UInt8(truncatingIfNeeded: wide))
		}

		/// mix one stamp: epoch, counter, peer — the order ``HLC/encode(into:)``
		/// writes.
		public mutating func combine(_ stamp: HLC) {
			combine(stamp.epochSeconds)
			combine(stamp.counter)
			combine(stamp.peerID)
		}

		/// mix one entry: id, pose fields, stamp — ``CanvaPoseHash/append``'s
		/// order, field for field.
		public mutating func combine(
			shapeID: UInt32,
			x: Float,
			y: Float,
			rotation: Float,
			scale: Float,
			stamp: HLC
		) {
			combine(shapeID)
			combine(x.bitPattern)
			combine(y.bitPattern)
			combine(rotation.bitPattern)
			combine(scale.bitPattern)
			combine(stamp)
		}

		/// the lowercase hex of the accumulator, 16 characters.
		public var digest: String {
			CanvaPoseHash.hex(value)
		}
	}
}
