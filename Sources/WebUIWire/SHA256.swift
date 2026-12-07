// SHA-256 over bytes, in the wire leaf.
//
// the sync layer needs one digest both sides agree on: the server's
// `CanvaSyncDocument` and the browser shim hash the same canonical bytes, so
// "the tabs converged" is a byte comparison rather than a claim. the wire leaf
// is the only target both sides already link, and the implementation is plain
// integer arithmetic (no Foundation, no platform crypto), so the embedded wasm
// build can hash too.
//
// this is FIPS 180-4's transform: the 64-round compression over eight 32-bit
// state words. the padding and the length field are part of the contract; a
// test pins the empty string and both "abc" vectors so a wrong rotate or a
// missing final block fails loudly.

/// the FIPS 180-4 hash, byte in, 32 bytes out.
///
/// named `SHA256Digest`, not `SHA256`: `WebUI` already ships a rawdog-backed
/// `SHA256`, and a target that links both would face two spellings of the same
/// digest. this one is Foundation-free, which is why the embedded wasm build
/// can reach it.
public enum SHA256Digest {
	/// the digest size in bytes.
	public static let byteCount = 32

	/// the round constants: the first 32 bits of the fractional parts of the
	/// cube roots of the first 64 primes.
	private static let constants: [UInt32] = [
		0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
		0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
		0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
		0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
		0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
		0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
		0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
		0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
	]

	/// sha-256 of `bytes`.
	public static func hash(_ bytes: [UInt8]) -> [UInt8] {
		var state: [UInt32] = [
			0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
			0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
		]

		// the message is padded with 0x80, zeros, then the bit length as a
		// big-endian 64-bit integer, to a multiple of 64 bytes.
		var padded = bytes
		let bitLength = UInt64(bytes.count) &* 8
		padded.append(0x80)
		while padded.count % 64 != 56 {
			padded.append(0)
		}
		for shift in stride(from: 56, through: 0, by: -8) {
			padded.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
		}

		var schedule = [UInt32](repeating: 0, count: 64)
		var block = 0
		while block < padded.count {
			for index in 0..<16 {
				let offset = block + index * 4
				schedule[index] =
					UInt32(padded[offset]) << 24
					| UInt32(padded[offset + 1]) << 16
					| UInt32(padded[offset + 2]) << 8
					| UInt32(padded[offset + 3])
			}
			for index in 16..<64 {
				let s0 = rotateRight(schedule[index - 15], 7)
					^ rotateRight(schedule[index - 15], 18)
					^ (schedule[index - 15] >> 3)
				let s1 = rotateRight(schedule[index - 2], 17)
					^ rotateRight(schedule[index - 2], 19)
					^ (schedule[index - 2] >> 10)
				schedule[index] = schedule[index - 16] &+ s0 &+ schedule[index - 7] &+ s1
			}

			var a = state[0], b = state[1], c = state[2], d = state[3]
			var e = state[4], f = state[5], g = state[6], h = state[7]
			for index in 0..<64 {
				let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
				let choose = (e & f) ^ (~e & g)
				let temp1 = h &+ s1 &+ choose &+ constants[index] &+ schedule[index]
				let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
				let majority = (a & b) ^ (a & c) ^ (b & c)
				let temp2 = s0 &+ majority
				h = g
				g = f
				f = e
				e = d &+ temp1
				d = c
				c = b
				b = a
				a = temp1 &+ temp2
			}
			state[0] = state[0] &+ a
			state[1] = state[1] &+ b
			state[2] = state[2] &+ c
			state[3] = state[3] &+ d
			state[4] = state[4] &+ e
			state[5] = state[5] &+ f
			state[6] = state[6] &+ g
			state[7] = state[7] &+ h
			block += 64
		}

		var digest: [UInt8] = []
		digest.reserveCapacity(byteCount)
		for word in state {
			digest.append(UInt8((word >> 24) & 0xff))
			digest.append(UInt8((word >> 16) & 0xff))
			digest.append(UInt8((word >> 8) & 0xff))
			digest.append(UInt8(word & 0xff))
		}
		return digest
	}

	/// lowercase hex of the digest.
	public static func hex(_ bytes: [UInt8]) -> String {
		let table = Array("0123456789abcdef".utf8)
		var out: [UInt8] = []
		out.reserveCapacity(byteCount * 2)
		for byte in hash(bytes) {
			out.append(table[Int(byte >> 4)])
			out.append(table[Int(byte & 0x0f)])
		}
		return String(decoding: out, as: UTF8.self)
	}

	private static func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
		(value >> amount) | (value << (32 - amount))
	}
}
