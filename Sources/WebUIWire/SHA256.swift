// SHA-256 over bytes, in the wire leaf.
//
// the framework needs one digest both sides agree on: an asset's served bytes,
// a page's integrity check, an island artifact's provenance. the wire leaf is
// the only target both sides already link, and the implementation is plain
// integer arithmetic (no Foundation, no platform crypto), so the embedded wasm
// build can hash too. (the canvalite pose digest is fnv-1a 64 in
// `WebUICanvas.CanvaPoseHash`, not this: it is an equality check between
// replicas and the artifact's headroom is measured in hundreds of bytes.)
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
		var hasher = Hasher()
		hasher.update(bytes)
		return hasher.finalize()
	}

	/// the incremental half: one running digest fed as bytes arrive, so a
	/// stream of any size hashes in constant memory (64 bytes of block
	/// buffer + 8 state words).
	///
	/// a value type on purpose — `finalize()` mutates the padding state, so a
	/// caller that wants the digest of a prefix copies first:
	/// `var probe = hasher; let prefix = probe.finalize()`.
	///
	/// this is what the chunked upload store feeds per socket read: a 500 mb
	/// upload never exists as one buffer, and the digest still covers every
	/// byte that reached the disk.
	public struct Hasher: Sendable {
		/// the eight state words, initialised to the fips 180-4 iv.
		private var state: [UInt32] = [
			0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
			0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
		]
		/// bytes of the current, not-yet-compressed block.
		private var block = [UInt8](repeating: 0, count: 64)
		/// how much of `block` is live.
		private var blockCount = 0
		/// every byte fed so far — the length field, not a buffer.
		private var totalBytes: UInt64 = 0
		/// the message schedule, reused across blocks.
		private var schedule = [UInt32](repeating: 0, count: 64)

		public init() {}

		/// feed the next span of bytes.
		public mutating func update(_ bytes: [UInt8]) {
			guard !bytes.isEmpty else { return }
			totalBytes = totalBytes &+ UInt64(bytes.count)
			var index = 0
			if blockCount > 0 {
				let room = 64 - blockCount
				let take = bytes.count < room ? bytes.count : room
				for offset in 0..<take { block[blockCount + offset] = bytes[offset] }
				blockCount += take
				index = take
				if blockCount == 64 {
					// a local copy: `compress` mutates self, and borrowing
					// `self.block` while mutating self is the exclusivity
					// violation the compiler refuses.
					let finished = block
					finished.withUnsafeBufferPointer { compress($0, at: 0) }
					blockCount = 0
				}
			}
			bytes.withUnsafeBufferPointer { buffer in
				while buffer.count - index >= 64 {
					compress(buffer, at: index)
					index += 64
				}
			}
			if index < bytes.count {
				let rest = bytes.count - index
				for offset in 0..<rest { block[offset] = bytes[index + offset] }
				blockCount = rest
			}
		}

		/// pad and close the digest. mutates this value (the padding is
		/// appended), so a caller that needs the hasher again copies it first.
		public mutating func finalize() -> [UInt8] {
			let bitLength = totalBytes &* 8
			// 0x80, then zeros until the message is 56 mod 64, then the
			// big-endian 64-bit bit length.
			let remainder = Int(totalBytes % 64)
			let zeroes = (56 - (remainder + 1) % 64 + 64) % 64
			var padding: [UInt8] = [0x80]
			padding.append(contentsOf: [UInt8](repeating: 0, count: zeroes))
			for shift in stride(from: 56, through: 0, by: -8) {
				padding.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
			}
			// `update` advances `totalBytes`, which the length field above
			// already captured — the digest is unaffected.
			update(padding)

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

		/// one 64-byte block through the 64-round compression.
		private mutating func compress(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) {
			for index in 0..<16 {
				let at = offset + index * 4
				schedule[index] =
					UInt32(bytes[at]) << 24
					| UInt32(bytes[at + 1]) << 16
					| UInt32(bytes[at + 2]) << 8
					| UInt32(bytes[at + 3])
			}
			for index in 16..<64 {
				let s0 = SHA256Digest.rotateRight(schedule[index - 15], 7)
					^ SHA256Digest.rotateRight(schedule[index - 15], 18)
					^ (schedule[index - 15] >> 3)
				let s1 = SHA256Digest.rotateRight(schedule[index - 2], 17)
					^ SHA256Digest.rotateRight(schedule[index - 2], 19)
					^ (schedule[index - 2] >> 10)
				schedule[index] = schedule[index - 16] &+ s0 &+ schedule[index - 7] &+ s1
			}

			var a = state[0], b = state[1], c = state[2], d = state[3]
			var e = state[4], f = state[5], g = state[6], h = state[7]
			for index in 0..<64 {
				let s1 = SHA256Digest.rotateRight(e, 6) ^ SHA256Digest.rotateRight(e, 11) ^ SHA256Digest.rotateRight(e, 25)
				let choose = (e & f) ^ (~e & g)
				let temp1 = h &+ s1 &+ choose &+ constants[index] &+ schedule[index]
				let s0 = SHA256Digest.rotateRight(a, 2) ^ SHA256Digest.rotateRight(a, 13) ^ SHA256Digest.rotateRight(a, 22)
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
		}
	}

	/// lowercase hex of the digest: `hex(bytes)` is
	/// `hexEncoded(hash(bytes))`.
	///
	/// named for the digest on purpose — the byte array a caller holds is
	/// usually the output of ``hash(_:)`` or ``Hasher/finalize()``. a caller
	/// that already has a digest and wants it rendered as text (an upload id,
	/// a truncated etag) calls ``hexEncoded(_:)``, which never re-hashes.
	public static func hex(_ bytes: [UInt8]) -> String {
		hexEncoded(hash(bytes))
	}

	/// lowercase hex of `bytes`, byte for byte — no hashing.
	///
	/// the distinction from ``hex(_:)`` matters: feeding an already-final
	/// digest to `hex` hashes it a second time and answers a different (still
	/// plausible-looking) string. this is the door for that case, and it is
	/// what mint ids and truncated validators use.
	public static func hexEncoded(_ bytes: [UInt8]) -> String {
		let table = Array("0123456789abcdef".utf8)
		var out: [UInt8] = []
		out.reserveCapacity(bytes.count * 2)
		for byte in bytes {
			out.append(table[Int(byte >> 4)])
			out.append(table[Int(byte & 0x0f)])
		}
		return String(decoding: out, as: UTF8.self)
	}

	private static func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
		(value >> amount) | (value << (32 - amount))
	}
}
