import RAW
import RAW_hex
import RAW_hmac
import RAW_sha256
import WebUICore

// MARK: - HMAC-SHA256

// the retired 1.x hmac facade: every member is unavailable and names the
// rawdog one-shot that replaced it (`RAW_sha256.Hasher.hmac(key:message:)`
// armored with `RAW_hex`). the vectors that pinned it are now pinned against
// those primitives directly — Tests/WebUITests/CryptoTests.swift.
public enum HMACSHA256 {

	@available(*, unavailable, message:"use RAW_sha256.Hasher.hmac(key:message:) directly.")
	public static func authenticate(message: [UInt8], with key: [UInt8]) throws -> [UInt8] {
		// tombstone: rawdog's one-shot owns the algorithm now.
		let digest = try RAW_sha256.Hasher.hmac(key: key, message: message)
		return digest.RAW_access_immutable(UnsafeRawBufferPointer.self) { [UInt8]($0) }
	}
	
	@available(*, unavailable, message:"use String(RAW_hex.encode(RAW_sha256.Hasher.hmac(key:message:))) directly.")
	public static func hex(message: [UInt8], key: [UInt8]) throws -> String {
		String(RAW_hex.encode(try RAW_sha256.Hasher.hmac(key: key, message: message)))
	}

	@available(*, unavailable, message:"use String(RAW_hex.encode(RAW_sha256.Hasher.hmac(key:message:))) over utf-8 bytes.")
	public static func hex(message: String, key: String) throws -> String? {
		String(RAW_hex.encode(try RAW_sha256.Hasher.hmac(
			key: [UInt8](key.utf8),
			message: [UInt8](message.utf8)
		)))
	}
}

// MARK: - SHA-256

/// plain sha-256 over rawdog's implementation. it exists because `CryptoKit`
/// is apple-only: the design system hashes its stylesheet into a content
/// address, and that hash has to be computable on linux too. the digest is
/// identical to any conforming implementation, so addresses derived from it
/// are stable across platforms.
public enum SHA256 {
	/// lowercase hex of `sha256(bytes)`.
	public static func hex(_ bytes: [UInt8]) -> String {
		var hasher = RAW_sha256.Hasher()
		bytes.withUnsafeBytes { buffer in
			hasher.update(buffer)
		}
		var out = [UInt8](repeating: 0, count: 32)
		// `finish(into:)` fails only on a buffer-size mismatch, and 32 bytes is
		// exactly the sha-256 digest size: a failure means the hasher contract
		// moved underneath us. fail loudly — a silently truncated digest would
		// mint a wrong content address for the stylesheet.
		let finished = out.withUnsafeMutableBytes { buffer -> Bool in
			guard let base = buffer.baseAddress else { return false }
			do {
				try hasher.finish(into: base)
				return true
			} catch {
				return false
			}
		}
		precondition(finished, "RAW_sha256.finish failed on a 32-byte buffer")
		return String(RAW_hex.encode(out))
	}
}

// MARK: - Byte helpers
@available(*, unavailable, message:"use String(RAW_hex.encode(_:)) instead")
public func bytesToHex(_ bytes: [UInt8]) -> String {
	// tombstone: rawdog owns hex encoding now.
	String(RAW_hex.encode(bytes))
}

// MARK: - Secure Random

// cryptographically secure random bytes come from rawdog's os entropy door
// (`RAW.generateSecureRandomBytes`). this enum is the migration tombstone; the
// injectable ``SecureRandomSource`` below is the surviving seam.
public enum SecureRandom {
	/// `count` fresh random bytes, or `nil` when the platform source fails.
	@available(*, unavailable, message:"use generateSecureRandomBytes(count:) instead.")
	public static func bytes(_ count: Int) -> [UInt8]? {
		// tombstone: delegates to the seam that now owns the platform call, so
		// a stale caller gets the migration message, never a second entropy
		// implementation.
		SystemSecureRandom().bytes(count)
	}
}

// MARK: - Secure Random Source

/// the entropy source, as an injectable value.
///
/// `SecureRandom` is the platform call; this protocol is the same shape a
/// caller can substitute so a test can make entropy *fail* — the one condition
/// that must produce a degraded render rather than a tokenless page — without
/// a process-wide switch. the render token is the only consumer today.
public protocol SecureRandomSource: Sendable {
	/// `count` fresh bytes, or `nil` when the source cannot produce them.
	func bytes(_ count: Int) -> [UInt8]?
}

/// the platform source: rawdog's os entropy (`RAW.generateSecureRandomBytes`),
/// the door ``SecureRandom/bytes(_:)`` used to wrap.
public struct SystemSecureRandom: SecureRandomSource {
	public init() {}

	public func bytes(_ count: Int) -> [UInt8]? {
		// rawdog's generator is capped at 256 bytes; a larger request is a
		// source that cannot produce the value, which this door reports as nil
		// rather than trapping.
		guard count >= 0 else { return nil }
		if count == 0 { return [] }
		return try? generateSecureRandomBytes(count: count)
	}
}

extension SecureRandomSource where Self == SystemSecureRandom {
	/// the production source, spelled so a defaulted parameter can say
	/// `.system` and mean today's behaviour.
	public static var system: SystemSecureRandom { SystemSecureRandom() }
}

// MARK: - Strict entropy

// the failure shape a render owner needs: `bytes` reports `nil` and the caller
// has to decide. `requireBytes` is the decision already made — no token, no
// page — so a render that cannot be token-bound fails as `entropyUnavailable`
// instead of shipping a tokenless page (design C, §7.2 rule 4).

extension SecureRandomSource {
	/// `count` fresh bytes from this source, or
	/// ``WebUIFailure/entropyUnavailable``.
	///
	/// this is the loud door every render path should use: a `nil` from
	/// ``bytes(_:)`` is a *failure*, not a value to paper over with an empty
	/// token, which would make every event on the page unroutable while the
	/// page itself looked fine.
	public func requireBytes(_ count: Int) throws -> [UInt8] {
		guard let bytes = bytes(count) else { throw WebUIFailure.entropyUnavailable }
		return bytes
	}
}

extension SecureRandom {
	/// `count` bytes from `source`, or ``WebUIFailure/entropyUnavailable``.
	///
	/// the sibling of ``SecureRandom/bytes(_:)`` that fails loudly, so a caller
	/// that must not degrade (a render minting its token) writes one `try`
	/// instead of an `if let` whose `else` is easy to leave empty.
	public static func requireBytes(
		_ count: Int,
		using source: any SecureRandomSource = .system
	) throws -> [UInt8] {
		try source.requireBytes(count)
	}
}
