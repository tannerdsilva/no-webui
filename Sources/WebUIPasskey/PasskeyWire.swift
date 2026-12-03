import WebUICore
import WebUISharedCore

// MARK: - PasskeyWireError

/// the ways a webauthn wire document can fail to build or parse.
public enum PasskeyWireError: Swift.Error, Equatable, Sendable {
	/// the document exceeded the 64 kib cap.
	case tooLarge(Int)
	/// the document bytes were not well-formed utf-8.
	case invalidUTF8
	/// the text was not a single json document.
	case invalidJSON
	/// the document was json but not an object.
	case notAnObject
	/// a required member was absent.
	case missingField(String)
	/// a member was present with the wrong json type.
	case unexpectedValueType(String)
	/// a member that must be unpadded base64url held something else.
	case invalidBase64URL(field: String)
	/// `type` was a string other than `public-key`.
	case unsupportedCredentialType(String)
	/// `id` did not equal `base64url(rawId)`.
	case idMismatch
}

// MARK: - Value types

/// a webauthn authenticator transport, as named on the wire.
///
/// `smart-card` is the one spelling that is not the lowercased case name, so it
/// is pinned explicitly; `internal` is a keyword and escapes its case name.
public enum AuthenticatorTransport: String, Sendable, Codable {
	case usb
	case nfc
	case ble
	case hybrid
	case `internal`
	case smartCard = "smart-card"
}

/// one credential a ceremony may use: the raw id plus the transports the
/// authenticator reported.
public struct CredentialDescriptor: Sendable, Equatable, Codable {
	/// the credential id bytes (`rawId`), not its base64url spelling.
	public let credentialID: [UInt8]
	/// the transports to hint to the client; empty when unknown.
	public let transports: Set<AuthenticatorTransport>
}

/// how much attestation a relying party asks for.
public enum AttestationConveyancePreference: String, Sendable {
	case none
	case indirect
	case direct
	case enterprise
}

/// whether the client must verify the user during a ceremony.
public enum UserVerificationRequirement: String, Sendable {
	case required
	case preferred
	case discouraged
}

/// whether the credential should be discoverable (resident).
public enum ResidentKeyRequirement: String, Sendable {
	case required
	case preferred
	case discouraged
}

// MARK: - Options

/// the inner `PublicKeyCredentialCreationOptions` a registration ceremony
/// hands to the browser.
///
/// `json` is the object without a `publicKey` wrapper — the bridge wraps it as
/// `navigator.credentials.create({ publicKey: options })`. it is a `let`
/// because the challenge inside must stay the one the ceremony minted; a host
/// reads it and never edits it.
public struct RegistrationOptions: Sendable {
	/// the compact json options object.
	public let json: String

	/// encode the options for one registration ceremony.
	///
	/// `excludeCredentials` is omitted entirely when empty (an empty array and
	/// an absent member mean the same thing to the client, but only one of them
	/// is byte-stable across versions). transports are sorted by name because a
	/// `Set` has no iteration order and the json must be reproducible.
	init(
		relyingPartyID: String,
		relyingPartyName: String,
		userID: [UInt8],
		userName: String,
		userDisplayName: String,
		challenge: [UInt8],
		timeoutMilliseconds: UInt32 = 60_000,
		excludeCredentials: [CredentialDescriptor] = [],
		residentKey: ResidentKeyRequirement = .required,
		userVerification: UserVerificationRequirement = .required,
		attestation: AttestationConveyancePreference = .none
	) {
		var object: [String: JSONValue] = [
			"rp": .object([
				"id": .string(relyingPartyID),
				"name": .string(relyingPartyName),
			]),
			"user": .object([
				"id": .string(Base64.encodeURL(userID)),
				"name": .string(userName),
				"displayName": .string(userDisplayName),
			]),
			"challenge": .string(Base64.encodeURL(challenge)),
			"pubKeyCredParams": .array([
				.object([
					"type": .string("public-key"),
					"alg": .number(-7),
				]),
			]),
			"timeout": .number(Double(timeoutMilliseconds)),
			"authenticatorSelection": .object([
				"residentKey": .string(residentKey.rawValue),
				"userVerification": .string(userVerification.rawValue),
			]),
			"attestation": .string(attestation.rawValue),
		]
		if !excludeCredentials.isEmpty {
			object["excludeCredentials"] = .array(excludeCredentials.map(\.wireObject))
		}
		self.json = JSONValue.object(object).serialize()
	}
}

/// the inner `PublicKeyCredentialRequestOptions` an authentication ceremony
/// hands to the browser.
public struct AuthenticationOptions: Sendable {
	/// the compact json options object.
	public let json: String

	/// encode the options for one authentication ceremony.
	///
	/// `allowCredentials` is omitted entirely when empty: an absent list is what
	/// makes the ceremony discoverable. transports are sorted for the same
	/// byte-stability reason as `RegistrationOptions`.
	init(
		challenge: [UInt8],
		rpID: String,
		timeoutMilliseconds: UInt32 = 60_000,
		allowCredentials: [CredentialDescriptor] = [],
		userVerification: UserVerificationRequirement = .required
	) {
		var object: [String: JSONValue] = [
			"challenge": .string(Base64.encodeURL(challenge)),
			"rpId": .string(rpID),
			"timeout": .number(Double(timeoutMilliseconds)),
			"userVerification": .string(userVerification.rawValue),
		]
		if !allowCredentials.isEmpty {
			object["allowCredentials"] = .array(allowCredentials.map(\.wireObject))
		}
		self.json = JSONValue.object(object).serialize()
	}
}

// MARK: - Responses

/// the browser's answer to a registration ceremony, parsed from the
/// `PublicKeyCredential.toJSON()` shape.
///
/// credential members (`id`, `rawId`, `type`) sit at the top level; the
/// authenticator's output (`clientDataJSON`, `attestationObject`, `transports`)
/// sits under `response`, as the browser serializes it. unknown members —
/// including unknown transport names — are ignored so a newer client does not
/// break an older host. `transports` is advisory: absent and `null` both mean
/// "unknown", which decodes as the empty set.
public struct RegistrationResponse: Sendable {
	/// the credential id, decoded from `rawId` after proving `id` matches.
	public let credentialID: [UInt8]
	/// the raw client data the signature covers a hash of.
	public let clientDataJSON: [UInt8]
	/// the cbor attestation object (`fmt`, `attStmt`, `authData`).
	public let attestationObject: [UInt8]
	/// the transports the authenticator reported; unknown names are dropped.
	public let transports: Set<AuthenticatorTransport>

	/// parse a registration response document.
	public init(json: [UInt8]) throws {
		let document = try decodeWireDocument(json)
		try requirePublicKeyType(in: document)
		let credentialID = try matchingCredentialID(in: document)
		let response = try requiredObject("response", in: document)
		self.credentialID = credentialID
		self.clientDataJSON = try requiredBase64URL("clientDataJSON", in: response)
		self.attestationObject = try requiredBase64URL("attestationObject", in: response)
		self.transports = try decodeTransports(in: response)
	}
}

/// the browser's answer to an authentication ceremony, parsed from the
/// `PublicKeyCredential.toJSON()` shape.
public struct AssertionResponse: Sendable {
	/// the credential id, decoded from `rawId` after proving `id` matches.
	public let credentialID: [UInt8]
	/// the raw client data the signature covers a hash of.
	public let clientDataJSON: [UInt8]
	/// the raw authenticator data the signature covers.
	public let authenticatorData: [UInt8]
	/// the ASN.1 DER signature over `authenticatorData || SHA256(clientDataJSON)`.
	public let signature: [UInt8]
	/// the user handle for a discoverable credential; absent and `null` are nil.
	public let userHandle: [UInt8]?

	/// parse an assertion response document.
	public init(json: [UInt8]) throws {
		let document = try decodeWireDocument(json)
		try requirePublicKeyType(in: document)
		let credentialID = try matchingCredentialID(in: document)
		let response = try requiredObject("response", in: document)
		self.credentialID = credentialID
		self.clientDataJSON = try requiredBase64URL("clientDataJSON", in: response)
		self.authenticatorData = try requiredBase64URL("authenticatorData", in: response)
		self.signature = try requiredBase64URL("signature", in: response)
		self.userHandle = try optionalBase64URL("userHandle", in: response)
	}
}

// MARK: - Encoding helpers

private extension CredentialDescriptor {
	/// the `PublicKeyCredentialDescriptor` json object.
	var wireObject: JSONValue {
		.object([
			"type": .string("public-key"),
			"id": .string(Base64.encodeURL(credentialID)),
			// sorted so the same set always serializes to the same bytes.
			"transports": .array(transports.map(\.rawValue).sorted().map { .string($0) }),
		])
	}
}

// MARK: - Parsing helpers

/// the largest accepted response document, in bytes.
private let maxWireDocumentBytes = 65_536

/// prove the bytes are one json object inside the size cap.
private func decodeWireDocument(_ json: [UInt8]) throws -> [String: JSONValue] {
	guard json.count <= maxWireDocumentBytes else {
		throw PasskeyWireError.tooLarge(json.count)
	}
	guard let text = String(validating: json, as: UTF8.self) else {
		throw PasskeyWireError.invalidUTF8
	}
	let value: JSONValue
	do {
		value = try JSONValue.parse(text)
	} catch {
		throw PasskeyWireError.invalidJSON
	}
	guard case .object(let object) = value else {
		throw PasskeyWireError.notAnObject
	}
	return object
}

/// `type` must be the string `public-key`; anything else is unsupported.
private func requirePublicKeyType(in document: [String: JSONValue]) throws {
	let type = try requiredString("type", in: document)
	guard type == "public-key" else {
		throw PasskeyWireError.unsupportedCredentialType(type)
	}
}

/// decode `id` and `rawId` and prove they name the same bytes.
///
/// both members are attacker-controlled, so the browser's redundancy is made a
/// check: a document whose spellings disagree is rejected outright.
private func matchingCredentialID(in document: [String: JSONValue]) throws -> [UInt8] {
	let idString = try requiredString("id", in: document)
	let rawIDString = try requiredString("rawId", in: document)
	guard let id = Base64.decodeURL(idString) else {
		throw PasskeyWireError.invalidBase64URL(field: "id")
	}
	guard let rawID = Base64.decodeURL(rawIDString) else {
		throw PasskeyWireError.invalidBase64URL(field: "rawId")
	}
	guard id == rawID else { throw PasskeyWireError.idMismatch }
	return rawID
}

/// the known transport names in `transports`; unknown names are ignored.
///
/// an absent member and a `null` member both decode as unknown. a member that
/// is not an array of strings is malformed.
private func decodeTransports(in response: [String: JSONValue]) throws -> Set<AuthenticatorTransport> {
	guard let raw = response["transports"] else { return [] }
	if case .null = raw { return [] }
	guard case .array(let elements) = raw else {
		throw PasskeyWireError.unexpectedValueType("transports")
	}
	var transports: Set<AuthenticatorTransport> = []
	for element in elements {
		guard case .string(let name) = element else {
			throw PasskeyWireError.unexpectedValueType("transports")
		}
		guard let transport = AuthenticatorTransport(rawValue: name) else { continue }
		transports.insert(transport)
	}
	return transports
}

/// a required string member.
private func requiredString(_ name: String, in object: [String: JSONValue]) throws -> String {
	guard let raw = object[name] else { throw PasskeyWireError.missingField(name) }
	guard case .string(let value) = raw else {
		throw PasskeyWireError.unexpectedValueType(name)
	}
	return value
}

/// a required object member.
private func requiredObject(_ name: String, in object: [String: JSONValue]) throws -> [String: JSONValue] {
	guard let raw = object[name] else { throw PasskeyWireError.missingField(name) }
	guard case .object(let value) = raw else {
		throw PasskeyWireError.unexpectedValueType(name)
	}
	return value
}

/// a required unpadded base64url member, decoded to bytes.
private func requiredBase64URL(_ name: String, in object: [String: JSONValue]) throws -> [UInt8] {
	let encoded = try requiredString(name, in: object)
	guard let bytes = Base64.decodeURL(encoded) else {
		throw PasskeyWireError.invalidBase64URL(field: name)
	}
	return bytes
}

/// an optional base64url member: absent and `null` are nil, a string decodes,
/// and any other json type is malformed.
private func optionalBase64URL(_ name: String, in object: [String: JSONValue]) throws -> [UInt8]? {
	guard let raw = object[name] else { return nil }
	switch raw {
	case .null:
		return nil
	case .string(let encoded):
		guard let bytes = Base64.decodeURL(encoded) else {
			throw PasskeyWireError.invalidBase64URL(field: name)
		}
		return bytes
	default:
		throw PasskeyWireError.unexpectedValueType(name)
	}
}
