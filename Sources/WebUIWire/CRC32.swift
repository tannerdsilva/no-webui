// MARK: - CRC32 (IEEE 802.3)
//
// the checksum a WAL record carries. a length prefix alone cannot tell a
// complete record from a torn one whose length happened to survive the crash;
// the checksum is what makes "these bytes are the bytes that were written" a
// per-record fact rather than a hope.
//
// the polynomial is the reflected IEEE 802.3 one (`0xEDB8_8320`, the reversed
// spelling of `0x04C1_1DB7`), init `0xFFFF_FFFF`, final xor `0xFFFF_FFFF` —
// the CRC-32 every zlib/gzip/png implementation computes, so a record can be
// checked by tooling that never saw this file. the loop is table-free on
// purpose: a WAL record is tens to thousands of bytes and the table would be
// 1 KiB of rodata for a saving the disk write already dwarfs.

/// IEEE 802.3 CRC-32, bit at a time.
public enum CRC32 {
	/// the reflected polynomial, as the arithmetic mask the loop uses.
	private static let polynomial: UInt32 = 0xEDB8_8320

	/// the CRC-32 of `bytes`.
	///
	/// the known vector: `CRC32.checksum(Array("123456789".utf8))` is
	/// `0xCBF4_3926`.
	public static func checksum(_ bytes: some Collection<UInt8>) -> UInt32 {
		var crc: UInt32 = 0xFFFF_FFFF
		for byte in bytes {
			crc ^= UInt32(byte)
			for _ in 0..<8 {
				// the low bit selects the polynomial: `0 &- 1` is all ones,
				// `0 &- 0` is zero, so the branch is a mask and the loop has
				// one shape.
				let mask = 0 &- (crc & 1)
				crc = (crc >> 1) ^ (polynomial & mask)
			}
		}
		return crc ^ 0xFFFF_FFFF
	}
}
