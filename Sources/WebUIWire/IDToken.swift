// the 8-byte identity token every typed identity in the wire leaf resolves to.
//
// one `UInt64` is the whole value: `StyleHash`'s deterministic fnv-1a fold, so
// a token is identical on the host, in an embedded wasm island and across runs.
// the spelled form is `i-` plus eight base36 digits, and the byte writer emits
// that spelling without building a `String`.

// MARK: - IDToken

/// an 8-byte deterministic identity.
///
/// the token is the hash itself, so it has no storage beyond one word and no
/// spelling beyond ``domID``. a child is derived by folding the parent's hash
/// with a salt, a slot or a label, which keeps a tree's identities distinct
/// without a process-wide counter.
public struct IDToken: Sendable, Hashable {
	/// the 64-bit hash the token is.
	public let hash: UInt64

	/// mint a token from a hash.
	///
	/// public because a compile-time macro (`@IDScope`) and a consumer
	/// building an identity from a constant need the zero-cost door.
	public init(rawHash: UInt64) {
		self.hash = rawHash
	}

	/// mint a token by folding `seed`'s utf8 bytes and a `0xff` terminator —
	/// the fold `MintedDOMTarget.token` and `FieldID.token` use.
	///
	/// `IDToken(seed: "body").domID == MintedDOMTarget("body").token.domID`.
	public init(seed: String) {
		var hash = StyleHash()
		hash.combine(seed)
		self.hash = hash.state
	}

	/// decode a rendered `i-<8 base36>` dom id back into the 41-bit identity it
	/// spells; `nil` for any other spelling, including an 8-digit base36 value
	/// at or above `2^41` (36^8 > 2^41, so those spellings are not minted).
	public init?(domID: String) {
		let bytes = Array(domID.utf8)
		guard bytes.count == 10, bytes[0] == 0x69, bytes[1] == 0x2d else { return nil }
		var value: UInt64 = 0
		for byte in bytes[2...] {
			let digit: UInt64
			switch byte {
				case 0x30...0x39: digit = UInt64(byte - 0x30)
				case 0x61...0x7a: digit = UInt64(byte - 0x61) + 10
				default: return nil
			}
			value = value * 36 + digit
		}
		guard value <= 0x0000_01ff_ffff_ffff else { return nil }
		self.hash = value
	}

	/// the 41-bit identity the dom spelling carries — `hash` masked to the bits
	/// `StyleHash.writeBase36` writes.
	public var domIdentity: UInt64 { hash & 0x0000_01ff_ffff_ffff }

	// MARK: derivation

	/// derive a child by folding `salt`'s eight little-endian bytes into the parent hash.
	public func child(_ salt: UInt64) -> IDToken {
		var digest = StyleHash(seed: hash)
		digest.combine(salt)
		return IDToken(rawHash: digest.state)
	}

	/// derive a child from a loop slot, as eight little-endian bytes.
	public func child(_ slot: Int) -> IDToken {
		child(UInt64(bitPattern: Int64(slot)))
	}

	/// derive a child from a static label, folded as utf8 plus a `0xff` terminator.
	public func child(_ label: StaticString) -> IDToken {
		var digest = StyleHash(seed: hash)
		label.withUTF8Buffer { bytes in
			for byte in bytes { digest.combine(byte) }
		}
		digest.combine(0xff as UInt8)
		return IDToken(rawHash: digest.state)
	}

	// MARK: spelling

	/// the `i-<8 base36>` dom id spelling.
	public var domID: String {
		var bytes: [UInt8] = []
		writeBytes(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the ten dom-id bytes (`i-` plus eight base36 digits) to `buffer`.
	///
	/// the zero-allocation emitter path: nothing here builds a `String`.
	package func writeBytes(into buffer: inout [UInt8]) {
		buffer.reserveCapacity(buffer.count + 10)
		buffer.append(0x69)
		buffer.append(0x2d)
		StyleHash.writeBase36(hash, into: &buffer)
	}

	/// append the ten dom-id bytes into `buffer`, reusing `scratch` between calls.
	package func appendIDBytes(to buffer: inout HTMLBuffer, scratch: inout [UInt8]) {
		scratch.removeAll(keepingCapacity: true)
		writeBytes(into: &scratch)
		buffer.appendBytes(scratch)
	}
}
