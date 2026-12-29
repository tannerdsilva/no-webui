import WebUI

// MARK: - PasskeyUserError

/// the ways a passkey user can fail its bounds.
///
/// every case carries the measured length so a host can say what was wrong
/// without re-deriving it. construction never truncates: a value that would
/// have to be shortened to fit is refused instead.
public enum PasskeyUserError: Swift.Error, Equatable, Sendable {
	/// the opaque user id was empty or longer than 64 bytes.
	case invalidIDLength(Int)
	/// `name` was longer than 64 utf-8 bytes.
	case nameTooLong(Int)
	/// `displayName` was longer than 64 utf-8 bytes.
	case displayNameTooLong(Int)
}

// MARK: - PasskeyUser

/// the `PublicKeyCredentialUserEntity` a registration ceremony creates a
/// credential for.
///
/// `id` is the opaque handle the authenticator stores with a discoverable
/// credential; it is never the host's identity string. `PasskeyUser.handle(for:)`
/// derives a stable 16-byte handle from an identity id so a host does not have
/// to invent one (and cannot accidentally leak the identity itself into an
/// authenticator).
public struct PasskeyUser: Sendable, Equatable, Codable {
	/// the opaque handle, 1...64 bytes.
	public let id: [UInt8]
	/// the account name the authenticator shows, at most 64 utf-8 bytes.
	public let name: String
	/// the human-readable name the authenticator shows, at most 64 utf-8 bytes.
	public let displayName: String

	/// validate and build a user.
	///
	/// throws `PasskeyUserError` when a bound is violated — never truncates
	/// silently, because a truncated id would no longer match the handle the
	/// authenticator stored.
	public init(id: [UInt8], name: String, displayName: String) throws {
		guard (1...64).contains(id.count) else {
			throw PasskeyUserError.invalidIDLength(id.count)
		}
		guard name.utf8.count <= 64 else {
			throw PasskeyUserError.nameTooLong(name.utf8.count)
		}
		guard displayName.utf8.count <= 64 else {
			throw PasskeyUserError.displayNameTooLong(displayName.utf8.count)
		}
		self.id = id
		self.name = name
		self.displayName = displayName
	}

	/// the domain-separated, stable handle for a host identity id.
	///
	/// `SHA256("webui.passkey.user:" + identityID)` truncated to 16 bytes: the
	/// prefix keeps the digest from ever colliding with a bare hash of the
	/// identity id used for some other purpose, and 16 bytes is the width a
	/// discoverable-credential user handle is expected to have.
	public static func handle(for identityID: String) -> [UInt8] {
		let domain = Array("webui.passkey.user:".utf8)
		return Array(PasskeyHash.sha256(domain + Array(identityID.utf8)).prefix(16))
	}
}

// MARK: - PasskeyCredential

/// one registered credential: what an assertion is verified against.
///
/// `publicKey` is the cose key the authenticator attested at registration. it
/// is the *stored* key every later signature is checked against — the wire
/// never supplies a key for an assertion.
public struct PasskeyCredential: Sendable, Equatable, Codable {
	/// the credential id bytes (`rawId`), not its base64url spelling.
	public let credentialID: [UInt8]
	/// the host identity that owns this credential.
	public let identityID: String
	/// the discoverable user handle the credential was created with.
	public let userHandle: [UInt8]
	/// the p-256 es256 key the authenticator attested.
	public let publicKey: COSEPublicKey
	/// the signature counter as of the last accepted assertion.
	public let signCount: UInt32
	/// the transports the authenticator reported at registration.
	public let transports: Set<AuthenticatorTransport>
	/// the authenticator's aaguid, 16 bytes.
	public let aaguid: [UInt8]
	/// the credential may be backed up (multi-device).
	public let backupEligible: Bool
	/// the credential is currently backed up.
	public let backedUp: Bool
	/// when the credential was registered.
	public let createdAt: Epoch
	/// when the last accepted assertion moved the counter.
	public let lastUsedAt: Epoch
}

extension PasskeyCredential {
	/// the same credential with a new signature counter and last-use stamp.
	///
	/// the store's compare-and-set rebuilds the value through this door; every
	/// other member is carried over verbatim. public so a persistent
	/// `PasskeyCredentialStore` outside this module can implement
	/// `recordAssertion` without re-encoding the credential.
	public func updating(signCount: UInt32, lastUsedAt: Epoch) -> PasskeyCredential {
		PasskeyCredential(
			credentialID: credentialID,
			identityID: identityID,
			userHandle: userHandle,
			publicKey: publicKey,
			signCount: signCount,
			transports: transports,
			aaguid: aaguid,
			backupEligible: backupEligible,
			backedUp: backedUp,
			createdAt: createdAt,
			lastUsedAt: lastUsedAt
		)
	}
}

// MARK: - Ceremony value types

/// which webauthn ceremony a challenge belongs to. a challenge minted for one
/// ceremony is refused by the other.
public enum PasskeyCeremony: String, Sendable, Codable {
	case registration
	case authentication
}

/// what a challenge is bound to.
///
/// a registration issued to one session can only be finished by that session
/// (`.session`); an assertion carries no binding parameter, so its challenges
/// are `.anonymous` by design.
public enum ChallengeBinding: Hashable, Sendable, Codable {
	/// bound to the bytes of one host session.
	case session([UInt8])
	/// not bound to any caller — the assertion door has no binding parameter.
	case anonymous
}

/// the user a registration ceremony is creating a credential for.
///
/// `finishRegistration` has no user parameter, so the challenge carries the
/// pending registration; a host store round-trips it through `Codable`.
public struct PendingRegistration: Sendable, Equatable, Codable {
	/// the host identity that will own the credential.
	public let identityID: String
	/// the user entity the options advertised.
	public let user: PasskeyUser
}

/// one issued challenge: the bytes a ceremony signed over, plus everything the
/// finish door needs to decide whether to honor it.
public struct PasskeyChallenge: Sendable, Equatable, Codable {
	/// 32 csprng bytes, encoded as base64url in the options.
	public let value: [UInt8]
	/// the ceremony this challenge was issued for.
	public let ceremony: PasskeyCeremony
	/// the caller binding the finish door must present.
	public let binding: ChallengeBinding
	/// when the challenge stops being acceptable.
	public let expiresAt: Epoch
	/// registration only: who the credential is being created for.
	public let pendingUser: PendingRegistration?
}
