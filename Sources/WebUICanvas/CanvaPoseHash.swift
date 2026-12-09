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
