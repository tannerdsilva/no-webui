// the deterministic content hash the typed style vocabulary addresses css by.
//
// `Hasher` is seeded per process, so a `Style`'s class name would differ between
// two runs of the same server and between the host and a wasm island. fnv-1a is
// a fixed arithmetic fold instead: the same bytes produce the same 64-bit state
// on macOS, linux and wasm32, which is what lets a style token be written into a
// document now and matched by a client later.

// MARK: - StyleHash

/// a deterministic 64-bit fnv-1a hash — identical across macOS, linux, and embedded wasm32.
///
/// the fold is `state ^= byte; state &*= prime` over every utf8 byte, and the
/// state is the hash. `combine(_ text:)` appends a `0xff` terminator so two
/// texts cannot concatenate into a third text's byte stream.
public struct StyleHash: Sendable, Hashable {
	/// the fnv-1a 64-bit offset basis.
	public static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
	/// the fnv-1a 64-bit prime.
	public static let prime: UInt64 = 0x0000_0100_0000_01b3

	/// the running hash state; `offsetBasis` before the first `combine`.
	public private(set) var state: UInt64 = StyleHash.offsetBasis

	/// a hash at the offset basis, ready to fold bytes into.
	public init() {}

	/// a hash already seeded with `seed`'s eight little-endian bytes.
	///
	/// the seed path exists so a token derivation starts from an existing
	/// 64-bit identity instead of a string spelling it would have to allocate.
	public init(seed: UInt64) {
		self.state = StyleHash.offsetBasis
		combine(seed)
	}

	/// fold one byte into the state.
	@inline(__always)
	public mutating func combine(_ byte: UInt8) {
		state ^= UInt64(byte)
		state &*= Self.prime
	}

	/// fold one 64-bit word, as eight little-endian bytes.
	@inline(__always)
	public mutating func combine(_ value: UInt64) {
		var remaining = value
		for _ in 0..<8 {
			combine(UInt8(truncatingIfNeeded: remaining))
			remaining >>= 8
		}
	}

	/// fold a string's utf8 bytes, then a `0xff` terminator.
	@inline(__always)
	public mutating func combine(_ text: String) {
		for byte in text.utf8 { combine(byte) }
		combine(0xff as UInt8)
	}

	/// fold a byte sequence, then `terminator` when one is given.
	///
	/// the byte door ``combine(_:)-(String)`` has: same fold, same bytes, with the
	/// `0xff` separator supplied by the caller instead of by a text's own storage.
	/// a declaration's token is four such segments — property, `:`, value, `;` —
	/// which is exactly the stream the string door used to produce, so a fold that
	/// moves to bytes keeps every class name it had already minted.
	@inline(__always)
	public mutating func combine<Bytes: Sequence>(_ bytes: Bytes, terminator: UInt8?) where Bytes.Element == UInt8 {
		for byte in bytes { combine(byte) }
		if let terminator { combine(terminator) }
	}

	/// `prefix` followed by the low 41 bits of the state as eight base36 digits.
	///
	/// 41 bits fits eight base36 digits (`36^8` is about `2^41.36`), so the
	/// suffix is always exactly eight characters — the `w-` class name and the
	/// `--v-` custom property both depend on that width.
	public func token(prefix: String) -> String {
		var bytes = [UInt8](prefix.utf8)
		Self.writeBase36(state, into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the low 41 bits of `value` as eight base36 digits, most significant first.
	///
	/// no `String` is built on this path: the digits are packed eight bits apart
	/// into one `UInt64` and appended as raw bytes, so a caller already holding a
	/// buffer pays only the buffer's own growth.
	@inline(__always)
	static func writeBase36(_ value: UInt64, into buffer: inout [UInt8]) {
		var remainder = value & 0x0000_01ff_ffff_ffff
		var packed: UInt64 = 0
		for index in UInt64(0)..<8 {
			let digit = remainder % 36
			remainder /= 36
			packed |= digit << (index * 8)
		}
		buffer.reserveCapacity(buffer.count + 8)
		for index in (UInt64(0)..<8).reversed() {
			let digit = UInt8((packed >> (index * 8)) & 0xff)
			// `0-9` are `48...57`, `a-z` are `97...122`.
			buffer.append(digit < 10 ? 48 + digit : 87 + digit)
		}
	}
}

// MARK: - StyleToken

/// an opaque, content-addressed css class token, spelled `w-<8 base36>`.
///
/// the token is the 8-byte `UInt64` it was minted from, so an element carries no
/// `String` for its class and `writeBytes` formats the ten class bytes straight
/// into a byte buffer. ``cssClass`` is the computed spelling, for assertions and
/// for the paths that need a `String` anyway.
public struct StyleToken: Sendable, Hashable {
	/// the 64-bit hash the token was minted from.
	public let hash: UInt64

	/// mint a token from a hash. package-scoped on purpose: a token a sheet never
	/// declared has no rule behind it, so only the style vocabulary mints them.
	package init(hash: UInt64) {
		self.hash = hash
	}

	/// the `w-<8 base36>` class name, as a string.
	public var cssClass: String {
		var bytes: [UInt8] = [0x77, 0x2d]
		StyleHash.writeBase36(hash, into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the ten class-name bytes (`w-` plus eight base36 digits) to `buffer`.
	///
	/// this is the zero-allocation emitter path: nothing here builds a `String`.
	package func writeBytes(into buffer: inout [UInt8]) {
		buffer.reserveCapacity(buffer.count + 10)
		buffer.append(0x77)
		buffer.append(0x2d)
		StyleHash.writeBase36(hash, into: &buffer)
	}
}
