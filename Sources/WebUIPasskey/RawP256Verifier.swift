import RAW_p256
import RAW_sha256

/// the ways an es256 signature is refused.
public enum P256VerificationError: Swift.Error, Equatable, Sendable {
	/// the signature was not a der `SEQUENCE { INTEGER r, INTEGER s }`.
	case invalidSignatureEncoding
	/// the cose key was not a 65-byte uncompressed p-256 point on the curve.
	case invalidPublicKey
	/// the signature did not hold for the key and message.
	case verificationFailed
}

/// the real es256 verifier.
///
/// this file is the only one that names rawdog's p-256 symbols; the ceremony
/// sees `PasskeySignatureVerifier` and never the library. the adapter decodes
/// asn.1 der into the raw `r || s` pair rawdog verifies, hashes the message
/// with `RAW_sha256.Hasher`, and asks rawdog's prehashed door:
///
/// - `RAW_p256.PublicKey(uncompressed:)` — 65 bytes, leading `0x04`; `nil`
///   when the point is off the curve.
/// - `RAW_p256.Signature(RAW_decode:)` — the generated 64-byte door, holding
///   `r || s` (32 + 32 big-endian).
/// - `RAW_p256.verify(signature:publicKey:digest:)` — `Bool`.
public struct RawP256Verifier: PasskeySignatureVerifier {
	public init() {}

	public func verifyES256(signature: [UInt8], message: [UInt8], key: COSEPublicKey) throws {
		let scalars = try P256SignatureDER.components(signature)
		let publicKey = try Self.publicKey(x: key.x, y: key.y)
		let raw = scalars.r + scalars.s
		guard raw.count == P256SignatureDER.scalarBytes * 2,
		      let parsed = raw.withUnsafeBytes({ buffer in
			      RAW_p256.Signature(RAW_decode: buffer)
		      })
		else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		let digest = Self.sha256(message)
		guard let hash = digest.withUnsafeBytes({ buffer in
			RAW_sha256.Hash(RAW_decode: buffer)
		}) else {
			// a sha-256 digest is 32 bytes by construction; a nil here means
			// the hasher contract moved, and no signature can be accepted.
			throw P256VerificationError.verificationFailed
		}
		guard verify(signature: parsed, publicKey: publicKey, digest: hash) else {
			throw P256VerificationError.verificationFailed
		}
	}

	/// the uncompressed point encoding rawdog decodes.
	private static func publicKey(x: [UInt8], y: [UInt8]) throws -> RAW_p256.PublicKey {
		guard x.count == P256SignatureDER.scalarBytes,
		      y.count == P256SignatureDER.scalarBytes
		else {
			throw P256VerificationError.invalidPublicKey
		}
		let uncompressed = [0x04] + x + y
		guard let key = uncompressed.withUnsafeBufferPointer({ buffer in
			RAW_p256.PublicKey(uncompressed: buffer)
		}) else {
			throw P256VerificationError.invalidPublicKey
		}
		return key
	}

	/// `sha256(message)`, in the shape `RAW_sha256.Hash` decodes from.
	private static func sha256(_ message: [UInt8]) -> [UInt8] {
		var hasher = RAW_sha256.Hasher()
		message.withUnsafeBytes { buffer in
			hasher.update(buffer)
		}
		var digest = [UInt8](repeating: 0, count: 32)
		// `finish(into:)` fails only on a buffer-size mismatch, and 32 bytes is
		// exactly the sha-256 digest size: a failure means the hasher contract
		// moved underneath us. fail loudly rather than verify a zero digest.
		let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
			guard let base = buffer.baseAddress else { return false }
			do {
				try hasher.finish(into: base)
				return true
			} catch {
				return false
			}
		}
		precondition(finished, "RAW_sha256.finish failed on a 32-byte buffer")
		return digest
	}
}

// MARK: - P256SignatureDER

/// the asn.1 der shape webauthn puts a signature in:
/// `SEQUENCE { INTEGER r, INTEGER s }`, both unsigned, big-endian, at most 32
/// bytes of magnitude after the one pad byte der may prepend.
///
/// the parser is strict on purpose: two spellings of the same signature would
/// make a replay cache keyed on the bytes disagree with the verifier, and der's
/// long-form lengths are never needed by a p-256 signature. anything the browser
/// would not emit is refused rather than repaired.
private enum P256SignatureDER {
	static let scalarBytes = 32

	/// the sequence tag.
	private static let sequenceTag: UInt8 = 0x30
	/// the integer tag.
	private static let integerTag: UInt8 = 0x02

	static func components(_ signature: [UInt8]) throws -> (r: [UInt8], s: [UInt8]) {
		var offset = 0
		guard read(signature, &offset) == sequenceTag else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		guard let length = readLength(signature, &offset),
		      // the declared length must account for exactly the rest of the
		      // buffer: shorter leaves trailing bytes, longer is truncated.
		      length == signature.count - offset
		else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		let end = offset + length
		let r = try integer(signature, &offset, end: end)
		let s = try integer(signature, &offset, end: end)
		guard offset == end else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		return (r, s)
	}

	/// one content byte.
	private static func read(_ bytes: [UInt8], _ offset: inout Int) -> UInt8? {
		guard offset < bytes.count else { return nil }
		let byte = bytes[offset]
		offset += 1
		return byte
	}

	/// a der length: short form below `0x80`, long form above it.
	///
	/// indefinite (`0x80`), a long form that could have been short, and a
	/// long form with a leading zero byte are all refused: they are alternate
	/// spellings, not alternate values.
	private static func readLength(_ bytes: [UInt8], _ offset: inout Int) -> Int? {
		guard let first = read(bytes, &offset) else { return nil }
		if first & 0x80 == 0 { return Int(first) }
		let count = Int(first & 0x7f)
		guard (1...4).contains(count), offset + count <= bytes.count else { return nil }
		var value = 0
		for index in 0..<count {
			value = value << 8 | Int(bytes[offset + index])
		}
		offset += count
		guard value >= 0x80, value >> (8 * (count - 1)) != 0 else { return nil }
		return value
	}

	/// one integer, returned left-padded to exactly 32 bytes.
	private static func integer(_ bytes: [UInt8], _ offset: inout Int, end: Int) throws -> [UInt8] {
		guard offset < end, bytes[offset] == integerTag else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		offset += 1
		guard let length = readLength(bytes, &offset),
		      length > 0,
		      offset + length <= end
		else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		let value = Array(bytes[offset..<(offset + length)])
		offset += length
		// the high bit of the first content byte is der's sign bit: an ecdsa
		// scalar is unsigned, so a set bit without a `0x00` pad is a negative
		// integer and never a signature.
		guard value[0] & 0x80 == 0 else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		var magnitude = value
		// at most one pad byte is stripped; a second `0x00` is non-minimal and
		// survives into the length check below.
		if magnitude.count > 1, magnitude[0] == 0x00 {
			magnitude.removeFirst()
		}
		guard magnitude.count <= scalarBytes else {
			throw P256VerificationError.invalidSignatureEncoding
		}
		if magnitude.count < scalarBytes {
			magnitude = [UInt8](repeating: 0, count: scalarBytes - magnitude.count) + magnitude
		}
		return magnitude
	}
}
