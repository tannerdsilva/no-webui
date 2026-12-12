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
	/// package-scoped on purpose: a structural token is derived by the arena or
	/// spelled by a compile-time macro, never chosen by a call site.
	package init(rawHash: UInt64) {
		self.hash = rawHash
	}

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
