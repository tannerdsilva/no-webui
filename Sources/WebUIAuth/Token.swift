import WebUI
import RAW
import RAW_sha256

// MARK: - Session token

/// opaque client-held session tokens.
///
/// `generate` draws 32 bytes exclusively from rawdog's OS entropy door — it
/// fails loudly if the source is unavailable and never falls back to a PRNG
/// (the `SystemRandomNumberGenerator` fallback elsewhere in the codebase is
/// deliberately unreachable from here).
public enum SessionToken {
	public static let byteCount = 32

	public enum TokenError: Error, Equatable, Sendable {
		/// the OS entropy source failed; no fallback was attempted.
		case entropyUnavailable
		/// the token has an invalid length for hashing.
		case invalidLength
	}

	/// generate a fresh 32-byte token.
	public static func generate() throws -> [UInt8] {
		do {
			return try generateSecureRandomBytes(count: byteCount)
		} catch {
			throw TokenError.entropyUnavailable
		}
	}

	/// the SHA-256 of a token — the only form a session store may persist.
	public static func hash(_ token: [UInt8]) throws -> [UInt8] {
		guard token.count == byteCount else {
			throw TokenError.invalidLength
		}
		var hasher = RAW_sha256.Hasher()
		token.withUnsafeBytes { buffer in
			hasher.update(buffer)
		}
		var out = [UInt8](repeating: 0, count: 32)
		// non-empty buffer ⇒ non-nil base address; a nil base would mean the
		// digest size drifted, which must fail loudly, never silently.
		let finished = try out.withUnsafeMutableBytes { buffer -> Bool in
			guard let base = buffer.baseAddress else { return false }
			try hasher.finish(into: base)
			return true
		}
		precondition(finished, "token digest buffer has no base address")
		return out
	}
}
