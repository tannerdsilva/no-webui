import WebUI

// MARK: - PasskeyConfigurationError

/// the ways a relying party configuration is refused at construction.
///
/// every case carries the offending value: configuration is host-supplied, so
/// naming it is safe and is the only way a misconfiguration is debuggable.
public enum PasskeyConfigurationError: Swift.Error, Equatable, Sendable {
	/// the rp id carried a scheme, port, path, query, fragment, or whitespace.
	case rpIDMustBeAHost(String)
	/// the origin did not parse as `scheme://host[:port]`.
	case invalidOrigin(String)
	/// the origin's host is not the configured rp id.
	case originHostMismatch(origin: String, rpID: String)
}

// MARK: - PasskeyOrigin

/// one parsed origin: the authority a ceremony's `clientData.origin` must name.
///
/// an origin is `scheme://host[:port]` and nothing else — no path, query,
/// fragment or userinfo. parsing exists to prove that shape at construction
/// time, not to normalize: the origin a ceremony compares against is the
/// configured string, byte for byte.
struct PasskeyOrigin: Sendable, Equatable {
	let scheme: String
	let host: String
	let port: UInt16?

	init(_ text: String) throws {
		guard let separator = text.firstRange(of: "://") else {
			throw PasskeyConfigurationError.invalidOrigin(text)
		}
		let scheme = text[text.startIndex..<separator.lowerBound]
		let remainder = text[separator.upperBound...]
		guard !scheme.isEmpty, !remainder.isEmpty else {
			throw PasskeyConfigurationError.invalidOrigin(text)
		}
		guard !remainder.contains(where: { character in
			character == "/" || character == "?" || character == "#" || character == "@"
				|| character.isWhitespace
		}) else {
			throw PasskeyConfigurationError.invalidOrigin(text)
		}
		var host = String(remainder)
		var port: UInt16?
		if let colon = host.lastIndex(of: ":") {
			let digits = String(host[host.index(after: colon)...])
			guard !digits.isEmpty,
			      digits.allSatisfy({ $0.isASCII && $0.isNumber }),
			      let value = UInt16(digits),
			      value > 0 else {
				throw PasskeyConfigurationError.invalidOrigin(text)
			}
			port = value
			host = String(host[..<colon])
		}
		guard !host.isEmpty else { throw PasskeyConfigurationError.invalidOrigin(text) }
		self.scheme = scheme.lowercased()
		self.host = host.lowercased()
		self.port = port
	}
}

// MARK: - PasskeyAttestation

/// the parts of a cbor attestation object a ceremony reads.
///
/// `fmt` is recorded and `attStmt` is deliberately discarded: attestation
/// statements are not verified in this release, so the only thing that matters
/// is that the member is a map (a malformed object is refused) and that
/// `authData` is present as bytes.
struct PasskeyAttestation: Sendable, Equatable {
	let format: String
	let authData: [UInt8]

	static func parse(_ bytes: [UInt8]) throws -> PasskeyAttestation {
		let value: CBORValue
		do {
			value = try CBORValue.parse(bytes)
		} catch {
			throw PasskeyError.malformedAuthenticatorData("attestation object")
		}
		guard case .map(let map) = value,
		      case .text(let format)? = map[.text("fmt")],
		      case .map(_)? = map[.text("attStmt")],
		      case .bytes(let authData)? = map[.text("authData")]
		else {
			throw PasskeyError.malformedAuthenticatorData("attestation object")
		}
		return PasskeyAttestation(format: format, authData: authData)
	}
}

// MARK: - PasskeyRelyingParty

/// the relying party: it mints challenges, and it is the only door a ceremony
/// response is accepted through.
///
/// every check in the plan's §2.9 table lives here, in a fixed order. the
/// challenge is consumed before any cryptographic check, so a refusal after
/// that point cannot be retried with the same challenge — a captured response
/// is worth exactly one attempt.
public struct PasskeyRelyingParty: Sendable {
	/// how long a challenge stays acceptable, in seconds. the same value the
	/// default challenge store holds (`ttlSeconds`).
	private static let challengeTTLSeconds: UInt64 = 300

	/// 32 csprng bytes, the webauthn challenge minimum.
	private static let challengeByteCount = 32

	/// the rp id, lowercased: the authenticator hashed the browser's effective
	/// domain, which is always lowercase.
	private let rpID: String
	private let rpName: String
	/// the origin compared byte for byte against `clientData.origin`; pass it
	/// in the canonical spelling the browser serializes.
	private let origin: String
	private let credentials: any PasskeyCredentialStore
	private let challenges: any PasskeyChallengeStore
	private let verifier: any PasskeySignatureVerifier
	private let userVerification: UserVerificationRequirement
	private let now: @Sendable () -> Epoch

	/// configure a relying party.
	///
	/// throws `PasskeyConfigurationError` when the rp id is not a bare host, the
	/// origin is not `scheme://host[:port]`, or the two name different hosts.
	/// `http` is accepted: a loopback demo served from `http://localhost:9091`
	/// is a secure context in every browser, so no tls-only rule is imposed
	/// here. the rp id must be `localhost`, never `127.0.0.1` — an ip literal is
	/// not a registrable domain and the browser refuses it.
	public init(
		rpID: String,
		rpName: String,
		origin: String,
		credentials: any PasskeyCredentialStore,
		challenges: any PasskeyChallengeStore,
		verifier: any PasskeySignatureVerifier,
		userVerification: UserVerificationRequirement = .required,
		now: @escaping @Sendable () -> Epoch
	) throws {
		guard Self.isHost(rpID) else {
			throw PasskeyConfigurationError.rpIDMustBeAHost(rpID)
		}
		let parsed = try PasskeyOrigin(origin)
		guard parsed.host == rpID.lowercased() else {
			throw PasskeyConfigurationError.originHostMismatch(origin: origin, rpID: rpID)
		}
		self.rpID = rpID.lowercased()
		self.rpName = rpName
		self.origin = origin
		self.credentials = credentials
		self.challenges = challenges
		self.verifier = verifier
		self.userVerification = userVerification
		self.now = now
	}

	// MARK: - Registration

	/// mint a registration challenge for `user` and encode the options.
	///
	/// the challenge is stored under `budgetKey` with `binding`, and carries the
	/// pending registration so `finishRegistration` — which has no user
	/// parameter — knows who the credential is for.
	public func beginRegistration(
		for user: PasskeyUser,
		identityID: String,
		budgetKey: String,
		binding: ChallengeBinding
	) async throws -> RegistrationCeremony {
		// read the exclusion list first: a store failure must not burn a
		// challenge slot on a ceremony that cannot be offered.
		let existing = try await credentials.credentials(forIdentity: identityID)
		let challenge = PasskeyChallenge(
			value: try PasskeyRandom.bytes(Self.challengeByteCount),
			ceremony: .registration,
			binding: binding,
			expiresAt: now() + Self.challengeTTLSeconds,
			pendingUser: PendingRegistration(identityID: identityID, user: user)
		)
		try await challenges.issue(challenge, key: budgetKey)
		return RegistrationCeremony(
			options: RegistrationOptions(
				relyingPartyID: rpID,
				relyingPartyName: rpName,
				userID: user.id,
				userName: user.name,
				userDisplayName: user.displayName,
				challenge: challenge.value,
				excludeCredentials: existing.map(Self.descriptor(for:)),
				residentKey: .required,
				userVerification: userVerification,
				attestation: .none
			)
		)
	}

	/// accept a registration response and store the credential.
	///
	/// the order is fixed: parse the response, parse the client data, consume
	/// the challenge (which burns it), then every policy and cryptographic
	/// check. see the numbered steps in the body.
	public func finishRegistration(
		_ response: RegistrationResponse,
		binding: ChallengeBinding
	) async throws -> PasskeyRegistration {
		// 1. the response itself parsed before it reached this door.
		// 2. client data, bounded at 8 kib by `ClientData` itself.
		let clientData = try ClientData(json: response.clientDataJSON)
		// 3. consume: the challenge dies here, whatever happens next.
		guard let challenge = try await challenges.consume(
			clientData.challenge, as: .registration, binding: binding
		) else {
			throw PasskeyError.challengeRejected
		}
		// 4. the ceremony type the client data claims.
		guard clientData.type == RegistrationCeremony.webauthnType else {
			throw PasskeyError.ceremonyTypeMismatch(
				expected: RegistrationCeremony.webauthnType,
				actual: clientData.type
			)
		}
		// 5. origin and cross-origin.
		try verifyOrigin(clientData)
		// 6. the attestation object: fmt recorded, attStmt never verified.
		let attestation = try PasskeyAttestation.parse(response.attestationObject)
		// 7. authenticator data.
		let authData = try parseAuthenticatorData(attestation.authData)
		// 8. relying party binding.
		guard authData.rpIdHash == PasskeyHash.sha256(Array(rpID.utf8)) else {
			throw PasskeyError.relyingPartyMismatch
		}
		// 9. presence, and verification when the policy requires it.
		try verifyUserFlags(authData)
		// 10. attested credential data must exist for a registration.
		guard let attested = authData.attestedCredentialData else {
			throw PasskeyError.malformedAuthenticatorData("attested credential data")
		}
		// 11. the attested id is the credential the browser claimed.
		guard attested.credentialID == response.credentialID else {
			throw PasskeyError.malformedAuthenticatorData("attested credential id")
		}
		// 12. the pending registration the challenge carried.
		guard let pending = challenge.pendingUser else {
			throw PasskeyError.challengeRejected
		}
		// 13. the credential the attested data describes.
		let instant = now()
		let credential = PasskeyCredential(
			credentialID: response.credentialID,
			identityID: pending.identityID,
			userHandle: pending.user.id,
			publicKey: attested.publicKey,
			signCount: authData.signCount,
			transports: response.transports,
			aaguid: attested.aaguid,
			backupEligible: authData.flags.contains(.backupEligible),
			backedUp: authData.flags.contains(.backedUp),
			createdAt: instant,
			lastUsedAt: instant
		)
		// 14. store: no second credential for the same id. the store's insert
		//     is one atomic check-and-insert, so two registrations racing on
		//     one id cannot both succeed.
		guard try await credentials.insertIfAbsent(credential) else {
			throw PasskeyError.credentialAlreadyRegistered
		}
		return PasskeyRegistration(
			credential: credential,
			attestationFormat: attestation.format
		)
	}

	// MARK: - Authentication

	/// mint a discoverable assertion challenge: no `allowCredentials`, so the
	/// authenticator offers whichever resident credential it holds.
	public func beginAuthentication(budgetKey: String) async throws -> AuthenticationCeremony {
		try await beginAuthentication(allowCredentials: [], budgetKey: budgetKey)
	}

	/// mint an assertion challenge scoped to one discoverable user handle.
	public func beginAuthentication(
		for userHandle: [UInt8],
		budgetKey: String
	) async throws -> AuthenticationCeremony {
		let existing = try await credentials.credentials(forUserHandle: userHandle)
		return try await beginAuthentication(
			allowCredentials: existing.map(Self.descriptor(for:)),
			budgetKey: budgetKey
		)
	}

	/// accept an assertion response.
	///
	/// the signature is checked against the **stored** key over
	/// `authData || sha256(clientDataJSON)`; the wire never supplies a key.
	public func finishAuthentication(
		_ response: AssertionResponse
	) async throws -> PasskeyAssertion {
		let clientData = try ClientData(json: response.clientDataJSON)
		// assertion challenges are always anonymous: the door has no binding
		// parameter by design (§2.5).
		guard try await challenges.consume(
			clientData.challenge, as: .authentication, binding: .anonymous
		) != nil else {
			throw PasskeyError.challengeRejected
		}
		guard clientData.type == AuthenticationCeremony.webauthnType else {
			throw PasskeyError.ceremonyTypeMismatch(
				expected: AuthenticationCeremony.webauthnType,
				actual: clientData.type
			)
		}
		try verifyOrigin(clientData)
		guard let credential = try await credentials.credential(id: response.credentialID) else {
			throw PasskeyError.credentialNotFound
		}
		let authData = try parseAuthenticatorData(response.authenticatorData)
		guard authData.rpIdHash == PasskeyHash.sha256(Array(rpID.utf8)) else {
			throw PasskeyError.relyingPartyMismatch
		}
		try verifyUserFlags(authData)
		let message = authData.signedMessage(
			clientDataHash: PasskeyHash.sha256(response.clientDataJSON)
		)
		try verifier.verifyES256(
			signature: response.signature,
			message: message,
			key: credential.publicKey
		)
		if let handle = response.userHandle {
			guard handle == credential.userHandle else {
				throw PasskeyError.userHandleMismatch
			}
		}
		try verifySignCount(stored: credential, received: authData.signCount)
		// compare-and-set: a concurrent assertion that moved the counter wins,
		// and this one is refused rather than silently overwriting it.
		let moved = try await credentials.recordAssertion(
			credentialID: credential.credentialID,
			expected: credential.signCount,
			new: authData.signCount,
			at: now()
		)
		guard moved else {
			throw PasskeyError.signCountRegression(
				stored: credential.signCount,
				received: authData.signCount
			)
		}
		return PasskeyAssertion(
			credentialID: credential.credentialID,
			identityID: credential.identityID,
			userHandle: credential.userHandle,
			userVerified: authData.flags.contains(.userVerified),
			backedUp: authData.flags.contains(.backedUp),
			signCount: authData.signCount
		)
	}

	// MARK: - Shared doors

	private func beginAuthentication(
		allowCredentials: [CredentialDescriptor],
		budgetKey: String
	) async throws -> AuthenticationCeremony {
		let challenge = PasskeyChallenge(
			value: try PasskeyRandom.bytes(Self.challengeByteCount),
			ceremony: .authentication,
			binding: .anonymous,
			expiresAt: now() + Self.challengeTTLSeconds,
			pendingUser: nil
		)
		try await challenges.issue(challenge, key: budgetKey)
		return AuthenticationCeremony(
			options: AuthenticationOptions(
				challenge: challenge.value,
				rpID: rpID,
				allowCredentials: allowCredentials,
				userVerification: userVerification
			)
		)
	}

	/// a bare host: no scheme, port, path, query, fragment, or whitespace.
	private static func isHost(_ rpID: String) -> Bool {
		guard !rpID.isEmpty else { return false }
		return !rpID.contains("://")
			&& !rpID.contains("/")
			&& !rpID.contains(":")
			&& !rpID.contains("?")
			&& !rpID.contains("#")
			&& !rpID.contains(where: { $0.isWhitespace })
	}

	private static func descriptor(for credential: PasskeyCredential) -> CredentialDescriptor {
		CredentialDescriptor(
			credentialID: credential.credentialID,
			transports: credential.transports
		)
	}

	/// the configured origin must match exactly, and the client must not have
	/// been a cross-origin frame. there is one error case for both: an origin
	/// refusal. a cross-origin refusal names the configured origin and the
	/// origin that claimed it, which is the same bytes.
	private func verifyOrigin(_ clientData: ClientData) throws {
		guard clientData.origin == origin, !clientData.crossOrigin else {
			throw PasskeyError.originMismatch(expected: origin, actual: clientData.origin)
		}
	}

	private func verifyUserFlags(_ authData: AuthenticatorData) throws {
		guard authData.flags.contains(.userPresent) else {
			throw PasskeyError.userNotPresent
		}
		if userVerification == .required {
			guard authData.flags.contains(.userVerified) else {
				throw PasskeyError.userVerificationRequired
			}
		}
	}

	/// authenticator data parsing failures collapse into one fixed-label case:
	/// the parser's own error names byte offsets, and none of it belongs in a
	/// value that can reach a page. the one exception is the cose algorithm: a
	/// credential that declares anything but es256 gets its own refusal rather
	/// than reading as a generic parse failure.
	private func parseAuthenticatorData(_ bytes: [UInt8]) throws -> AuthenticatorData {
		do {
			return try AuthenticatorData.parse(bytes)
		} catch COSEKeyError.unsupportedAlgorithm(_) {
			throw PasskeyError.unsupportedAlgorithm
		} catch {
			throw PasskeyError.malformedAuthenticatorData("authenticator data")
		}
	}

	/// the counter rule: strictly increasing, unless the credential is backed up
	/// (a synced credential's counter is not comparable across authenticators),
	/// or both counts are 0 (a counter-less authenticator).
	private func verifySignCount(stored: PasskeyCredential, received: UInt32) throws {
		if received > stored.signCount { return }
		if stored.backupEligible || stored.backedUp { return }
		if stored.signCount == 0 && received == 0 { return }
		throw PasskeyError.signCountRegression(stored: stored.signCount, received: received)
	}
}
