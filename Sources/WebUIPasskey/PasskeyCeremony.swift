import RAW
import RAW_sha256
import WebUICore

// MARK: - Hashing

/// the module's one sha-256 door.
///
/// `RAW_sha256` is a dependency and `WebUICore` must stay rawdog-free, so the
/// facade lives here rather than in the leaf every client build reaches. it is
/// the same primitive `WebUIBuild/Hash.swift` wraps, written once so a rp id
/// hash, a client-data hash and a user handle can never disagree about how a
/// digest is produced.
enum PasskeyHash {
	static func sha256(_ bytes: [UInt8]) -> [UInt8] {
		var hasher = RAW_sha256.Hasher()
		bytes.withUnsafeBytes { buffer in
			hasher.update(buffer)
		}
		var digest = [UInt8](repeating: 0, count: 32)
		// `finish(into:)` fails only on a buffer-size mismatch, and 32 bytes is
		// exactly the sha-256 digest size: a failure means the hasher contract
		// moved underneath us. fail loudly rather than hash nothing.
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

// MARK: - Entropy

/// challenges and nothing else come from here.
enum PasskeyRandom {
	/// `count` bytes from the platform csprng; the error is rawdog's.
	///
	/// rawdog exposes the door as a module-level function (`RAW` also names a
	/// macro-generated integer type, so the `RAW.` spelling does not resolve).
	static func bytes(_ count: Int) throws -> [UInt8] {
		try generateSecureRandomBytes(count: count)
	}
}

// MARK: - PasskeyCeremonyKind

/// the two ceremonies, as the `data-webui-passkey` attribute spells them.
///
/// the view emits this value and the browser bridge branches on it, so a
/// ceremony kind that named neither could not render a working control.
public enum PasskeyCeremonyMode: String, Sendable {
	/// `navigator.credentials.create`.
	case register
	/// `navigator.credentials.get`.
	case signin
}

/// the static facts one ceremony kind carries.
///
/// the associated `Options` is what a view embeds and what the browser bridge
/// hands to `navigator.credentials.create` / `.get`; the generic parameter also
/// selects the `data-webui-passkey` value and the default label.
public protocol PasskeyCeremonyKind: Sendable {
	associatedtype Options: Sendable
	/// `webauthn.create` for registration, `webauthn.get` for authentication.
	static var webauthnType: String { get }
	/// the button label a view uses when the host passes none.
	static var defaultLabel: String { get }
	/// the `data-webui-passkey` value the view emits.
	///
	/// typed rather than derived by matching `webauthnType`: the attribute has
	/// exactly two values, and a stringly derivation is a contract the
	/// compiler cannot check.
	static var mode: PasskeyCeremonyMode { get }
	/// the encoded options the view embeds for the browser bridge.
	var optionsJSON: String { get }
}

/// the registration ceremony's kind.
public struct RegistrationCeremony: PasskeyCeremonyKind, Sendable {
	public typealias Options = RegistrationOptions
	public static let webauthnType = "webauthn.create"
	public static let defaultLabel = "Add a passkey"
	public static let mode = PasskeyCeremonyMode.register
	/// the `PublicKeyCredentialCreationOptions` the browser consumes.
	public let options: RegistrationOptions
	/// the encoded options the view embeds, unchanged.
	public var optionsJSON: String { options.json }
}

/// the authentication ceremony's kind.
public struct AuthenticationCeremony: PasskeyCeremonyKind, Sendable {
	public typealias Options = AuthenticationOptions
	public static let webauthnType = "webauthn.get"
	public static let defaultLabel = "Sign in with a passkey"
	public static let mode = PasskeyCeremonyMode.signin
	/// the `PublicKeyCredentialRequestOptions` the browser consumes.
	public let options: AuthenticationOptions
	/// the encoded options the view embeds, unchanged.
	public var optionsJSON: String { options.json }
}

// MARK: - Results

/// what a completed registration produced.
public struct PasskeyRegistration: Sendable {
	/// the credential as stored.
	public let credential: PasskeyCredential
	/// the attestation statement format the authenticator named.
	///
	/// recorded, never trusted: `attStmt` is not verified (see the plan's open
	/// decision on attestation trust), so this is evidence, not a decision.
	public let attestationFormat: String
}

/// what a completed assertion proved.
public struct PasskeyAssertion: Sendable {
	public let credentialID: [UInt8]
	/// the host identity the credential belongs to.
	public let identityID: String
	/// the discoverable handle the credential was created with.
	public let userHandle: [UInt8]
	/// the user verified themselves during this assertion.
	public let userVerified: Bool
	/// the credential is currently backed up.
	public let backedUp: Bool
	/// the signature counter as received on this assertion.
	public let signCount: UInt32
}

// MARK: - PasskeyError

/// the ways a ceremony refuses a response.
///
/// every case is a fixed shape: no case carries an attacker-controlled string,
/// so a refusal cannot be used to reflect a payload back into a page.
public enum PasskeyError: Swift.Error, Equatable, Sendable {
	/// the challenge was unknown, expired, already spent, or bound elsewhere.
	case challengeRejected
	case originMismatch(expected: String, actual: String)
	case ceremonyTypeMismatch(expected: String, actual: String)
	/// the authenticator data's rp id hash was not `sha256(rpID)`.
	case relyingPartyMismatch
	case userNotPresent
	case userVerificationRequired
	/// the authenticator data or the attestation object did not parse.
	/// the string is a fixed label, never wire content.
	case malformedAuthenticatorData(String)
	case unsupportedAlgorithm
	case credentialNotFound
	case userHandleMismatch
	case signCountRegression(stored: UInt32, received: UInt32)
	case credentialAlreadyRegistered
}

// MARK: - PasskeySignatureVerifier

/// the seam a real ecdsa verifier plugs into.
///
/// the ceremony decides *what* is signed (the stored key, the exact wire bytes);
/// this protocol only decides whether the signature holds. no test before P5
/// claims ecdsa correctness — the ceremony tests inject a stub.
public protocol PasskeySignatureVerifier: Sendable {
	/// ECDSA P-256 over SHA-256(`message`); `signature` is ASN.1 DER (r,s).
	func verifyES256(signature: [UInt8], message: [UInt8], key: COSEPublicKey) throws
}
