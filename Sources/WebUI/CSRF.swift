import Foundation
import RAW
import RAW_hex
import RAW_hmac
import RAW_sha256

// MARK: - CSRF Protection
public enum CSRFError: Swift.Error, Equatable, Sendable {
    /// the os entropy source failed — no fallback was attempted. every minting
    /// door in this layer fails loudly rather than degrade to a prng (mirrors
    /// `SessionToken.generate`), and this one case is that failure for both
    /// `CSRFProtection` and the document's render nonce.
    case entropyUnavailable
    /// hmac failure while signing a token.
    case signingFailed
}

// MARK: - CSRFScope

/// the typed name of the form action a csrf token is bound to.
///
/// a scope's identity on the wire is exactly `scopeName`, so adopting a scope
/// does not move a byte: a token minted for `.login` carries the payload the
/// string spelling `"login"` carries, and each door accepts the other's token.
/// the default witness below conforms every `RawRepresentable` scope with a
/// `String` raw value in one line (`enum LoginScope: String, CSRFScope`); a
/// scope whose wire name is not its raw value implements `scopeName` itself.
///
/// `String` deliberately does not conform. the existing `token(for: String, …)`
/// and `validate(_:for: String, …)` doors stay for callers that have not moved
/// yet, and a raw string is never silently accepted where a typed scope was
/// meant.
public protocol CSRFScope: Sendable, Hashable {
    /// the string the token's payload is bound to — the scope's identity on the wire.
    var scopeName: String { get }
}

extension CSRFScope where Self: RawRepresentable, Self.RawValue == String {
    public var scopeName: String { rawValue }
}

public enum CSRFProtection {
    /// 30 minutes, in `Epoch` seconds — the framework's one time
    /// representation (`Epoch` is unix seconds, defined in `WebUISharedCore`).
    public static let defaultMaxAge: Epoch = 1800
    public static func generateSecret() throws -> String {
        Base64.encode(try freshEntropy(32))
    }
    /// `count` bytes from rawdog's os entropy, or
    /// ``CSRFError/entropyUnavailable``. one door, so both minting sites in
    /// this file carry the same failure policy: fail loudly, never degrade to
    /// a prng.
    private static func freshEntropy(_ count: Int) throws -> [UInt8] {
        do {
            return try generateSecureRandomBytes(count: count)
        } catch {
            throw CSRFError.entropyUnavailable
        }
    }
    /// the one bridge from wall time to the framework's clock: `Date` speaks
    /// double seconds, everything else in this file speaks `Epoch`. computed and
    /// private — it is only the default the injectable `now` parameter falls back
    /// to, never a settable seam, so nothing can pin or skew time behind a
    /// caller's back.
    private static var currentEpoch: Epoch { Epoch(Date().timeIntervalSince1970) }
    /// `now` is the clock this token is minted against — the injectable seam, not
    /// a stored one: production callers take the default, tests pass a pinned
    /// `Epoch` and never sleep.
    @available(*, deprecated, message: "name the form by its `CSRFScope`: token(for: some CSRFScope, secret:) — a raw form id can drift from the scope a token is accepted by")
    public static func token(
        for formID: String,
        secret: String,
        maxAge: Epoch = defaultMaxAge,
        now instant: Epoch? = nil
    ) throws -> String {
        try mintedToken(for: formID, secret: secret, maxAge: maxAge, now: instant)
    }
    /// the mint both public doors forward into: the form id is already resolved.
    private static func mintedToken(
        for formID: String,
        secret: String,
        maxAge: Epoch = defaultMaxAge,
        now instant: Epoch? = nil
    ) throws -> String {
        let now = instant ?? currentEpoch
        // `now + maxAge` on `UInt64` traps on overflow, and `maxAge` is
        // caller-supplied. the pre-Epoch code saturated `TimeInterval` to `inf`
        // here — "a token that never expires" — so clamping to `.max` keeps that
        // meaning without a trap in a security primitive.
        let (sum, overflowed) = now.addingReportingOverflow(maxAge)
        let expires = overflowed ? Epoch.max : sum
        // a per-token random nonce is required: the embedded expiry has
        // one-second resolution, so without a nonce two tokens minted at the
        // same `now` would be byte-identical — harmless for stateless
        // validation, but fatal for the single-use login-token store, which
        // would reject the second one as consumed. the bytes come from
        // `freshEntropy` — the same os-entropy door `generateSecret()` uses —
        // hex-encoded to the 32-character shape this payload always carried.
        // (a Foundation uuid string used to sit here: a second entropy source
        // with its own failure semantics, in a layer that otherwise refuses
        // anything but the os source.)
        let nonce = String(RAW_hex.encode(try freshEntropy(16)))
        // `expires` is an `Epoch` and interpolates as whole seconds — the same
        // digits the old `Int(expires)` truncation produced, so the wire format
        // (`base64(formID:expiry:nonce:signature)`) did not move.
        let payload = "\(formID):\(expires):\(nonce)"
        let signature: String
        do {
            signature = try hmacSHA256(key: secret, message: payload)
        } catch {
            // a signing failure must surface as this module's own error. letting
            // the hmac layer's error escape a public `throws` would force every
            // caller to import the crypto dependency just to catch it, and no
            // caller can act differently on which internal step failed — so the
            // cause is collapsed on purpose rather than leaked.
            throw CSRFError.signingFailed
        }
        return Base64.encode([UInt8]("\(payload):\(signature)".utf8))
    }
    /// the typed-scope door to ``token(for:secret:maxAge:now:)``: the scope's
    /// wire name is the form id, so both spellings mint the same payload shape
    /// and a caller can adopt a scope one site at a time.
    public static func token(
        for scope: some CSRFScope,
        secret: String,
        maxAge: Epoch = defaultMaxAge,
        now instant: Epoch? = nil
    ) throws -> String {
        try mintedToken(for: scope.scopeName, secret: secret, maxAge: maxAge, now: instant)
    }
    public static func validate(
        _ token: String,
        for formID: String,
        secret: String,
        now instant: Epoch? = nil
    ) -> Bool {
        verified(token, for: formID, secret: secret, now: instant)
    }
    /// the verification both public doors forward into: the form id is already resolved.
    private static func verified(
        _ token: String,
        for formID: String,
        secret: String,
        now instant: Epoch? = nil
    ) -> Bool {
        let now = instant ?? currentEpoch
        guard let tokenBytes = Base64.decode(token) else {
            return false
        }
        let tokenStr = String(decoding: tokenBytes, as: UTF8.self)
        let parts = tokenStr.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let payloadFormID = String(parts[0])
        let expiresStr = String(parts[1])
        let nonce = String(parts[2])
        let signature = String(parts[3])

        guard payloadFormID == formID,
              let expires = Epoch(expiresStr),
              now < expires else {
            return false
        }

        let expectedSignature: String
        do {
            expectedSignature = try hmacSHA256(key: secret, message: "\(formID):\(expiresStr):\(nonce)")
        } catch {
            // an hmac failure must reject, never accept. the old `try?` + ""
            // fallback compared attacker-supplied "" against expected "" when
            // the hmac threw — an empty-signature token would validate.
            return false
        }
        // constant-time compare — the caller's signature is attacker-controlled,
        // and a short-circuiting == would leak prefix bytes of the MAC.
        return constantTimeEquals(Array(signature.utf8), Array(expectedSignature.utf8))
    }
    /// the typed-scope door to ``validate(_:for:secret:now:)``: forwards the
    /// scope's wire name, so a token is accepted by exactly the scope that
    /// minted it and the constant-time compare is inherited, not re-implemented.
    public static func validate(
        _ token: String,
        for scope: some CSRFScope,
        secret: String,
        now instant: Epoch? = nil
    ) -> Bool {
        verified(token, for: scope.scopeName, secret: secret, now: instant)
    }
    /// the embedded expiry (unix seconds, `Epoch`) of a well-formed token, or
    /// `nil` when the token does not decode to `formID:expiry:nonce:signature`.
    /// callers should only pass tokens that have already passed `validate`.
    public static func expiry(of token: String) -> Epoch? {
        guard let tokenBytes = Base64.decode(token) else {
            return nil
        }
        let tokenStr = String(decoding: tokenBytes, as: UTF8.self)
        let parts = tokenStr.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return Epoch(parts[1])
    }
    private static func hmacSHA256(key: String, message: String) throws -> String {
        String(RAW_hex.encode(try RAW_sha256.Hasher.hmac(
            key: [UInt8](key.utf8),
            message: [UInt8](message.utf8)
        )))
    }
}
