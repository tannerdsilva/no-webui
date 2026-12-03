import Foundation
import Testing
import WebUICore
@testable import WebUIPasskey

// MARK: - fixed inputs

/// 32 bytes `0...31` as unpadded base64url — the registration challenge.
private let challenge32 = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"

private let registrationCredentialID: [UInt8] = [0x0a, 0x1b, 0x2c, 0x3d, 0x4e, 0x5f]
private let registrationClientData: [UInt8] =
	Array(#"{"type":"webauthn.create","challenge":"AQIDBAU","origin":"https://example.com"}"#.utf8)
private let registrationAttestationObject: [UInt8] =
	[0xa3, 0x63, 0x66, 0x6d, 0x74, 0x66, 0x6e, 0x6f, 0x6e, 0x65]

private let assertionCredentialID: [UInt8] = [0x01, 0x23, 0x45, 0x67, 0x89, 0xab]
private let assertionClientData: [UInt8] =
	Array(#"{"type":"webauthn.get","challenge":"AQIDBAU","origin":"https://example.com"}"#.utf8)
private let assertionAuthenticatorData: [UInt8] = (0..<37).map { UInt8($0) }
private let assertionSignature: [UInt8] = [0x30, 0x44, 0x02, 0x20, 0x01, 0x02, 0x03, 0x04, 0x05]
private let assertionUserHandle: [UInt8] = Array("user-1".utf8)

// MARK: - goldens

/// the exact bytes `RegistrationOptions` must emit for `makeRegistrationOptions()`.
private let registrationGolden =
	#"{"attestation":"none","authenticatorSelection":{"residentKey":"required","userVerification":"required"},"challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","excludeCredentials":[{"id":"3q2-7w","transports":["internal","usb"],"type":"public-key"}],"pubKeyCredParams":[{"alg":-7,"type":"public-key"}],"rp":{"id":"example.com","name":"Example"},"timeout":60000,"user":{"displayName":"Alice","id":"AQIDBA","name":"alice@example.com"}}"#

/// the same options without `excludeCredentials` — the key is absent, not `[]`.
private let registrationGoldenWithoutExclusions =
	#"{"attestation":"none","authenticatorSelection":{"residentKey":"required","userVerification":"required"},"challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","pubKeyCredParams":[{"alg":-7,"type":"public-key"}],"rp":{"id":"example.com","name":"Example"},"timeout":60000,"user":{"displayName":"Alice","id":"AQIDBA","name":"alice@example.com"}}"#

/// the exact bytes `AuthenticationOptions` must emit for the two-descriptor case.
private let authenticationGolden =
	#"{"allowCredentials":[{"id":"AQID","transports":["usb"],"type":"public-key"},{"id":"_-7d","transports":["nfc","smart-card"],"type":"public-key"}],"challenge":"AQIDBAU","rpId":"example.com","timeout":120000,"userVerification":"preferred"}"#

/// the same options without `allowCredentials`.
private let authenticationGoldenWithoutAllowances =
	#"{"challenge":"AQIDBAU","rpId":"example.com","timeout":60000,"userVerification":"required"}"#

// MARK: - fixture builders

/// a compact json object from raw member fragments; `nil` omits a member.
private func jsonObject(_ members: [String: String?]) -> String {
	var rendered: [String] = []
	for (key, value) in members {
		guard let value else { continue }
		rendered.append("\"\(key)\":\(value)")
	}
	return "{" + rendered.sorted().joined(separator: ",") + "}"
}

private func quoted(_ value: String) -> String {
	"\"" + value + "\""
}

/// the canonical `PublicKeyCredential.toJSON()` shape: credential members at the
/// top level, authenticator members nested under `response`. every member is a
/// raw json fragment so a test can omit it or give it the wrong type.
private func registrationResponseJSON(
	id: String? = quoted(Base64.encodeURL(registrationCredentialID)),
	rawID: String? = quoted(Base64.encodeURL(registrationCredentialID)),
	type: String? = quoted("public-key"),
	clientDataJSON: String? = quoted(Base64.encodeURL(registrationClientData)),
	attestationObject: String? = quoted(Base64.encodeURL(registrationAttestationObject)),
	transports: String? = #"["usb","nfc","ble","hybrid","internal","smart-card"]"#,
	includeResponse: Bool = true,
	responseOverride: String? = nil,
	extra: [String: String] = [:]
) -> String {
	var top: [String: String?] = [
		"id": id,
		"rawId": rawID,
		"type": type,
		"clientExtensionResults": "{}",
		"authenticatorAttachment": quoted("platform"),
	]
	if includeResponse {
		top["response"] = responseOverride ?? jsonObject([
			"clientDataJSON": clientDataJSON,
			"attestationObject": attestationObject,
			"transports": transports,
		])
	}
	for (key, value) in extra {
		top[key] = value
	}
	return jsonObject(top)
}

/// the assertion counterpart; `userHandle` is a raw fragment so `null`, a
/// base64url string, and an absent member are each expressible.
private func assertionResponseJSON(
	id: String? = quoted(Base64.encodeURL(assertionCredentialID)),
	rawID: String? = quoted(Base64.encodeURL(assertionCredentialID)),
	type: String? = quoted("public-key"),
	clientDataJSON: String? = quoted(Base64.encodeURL(assertionClientData)),
	authenticatorData: String? = quoted(Base64.encodeURL(assertionAuthenticatorData)),
	signature: String? = quoted(Base64.encodeURL(assertionSignature)),
	userHandle: String? = nil,
	extra: [String: String] = [:]
) -> String {
	var top: [String: String?] = [
		"id": id,
		"rawId": rawID,
		"type": type,
		"clientExtensionResults": "{}",
	]
	top["response"] = jsonObject([
		"clientDataJSON": clientDataJSON,
		"authenticatorData": authenticatorData,
		"signature": signature,
		"userHandle": userHandle,
	])
	for (key, value) in extra {
		top[key] = value
	}
	return jsonObject(top)
}

@Suite struct PasskeyWireTests {

	// MARK: - registration options

	private func makeRegistrationOptions() -> RegistrationOptions {
		RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01, 0x02, 0x03, 0x04],
			userName: "alice@example.com",
			userDisplayName: "Alice",
			challenge: (0..<32).map { UInt8($0) },
			excludeCredentials: [
				CredentialDescriptor(
					credentialID: [0xde, 0xad, 0xbe, 0xef],
					transports: [.usb, .internal]
				),
			]
		)
	}

	@Test func registrationOptionsEncodeTheGoldenJSON() {
		#expect(makeRegistrationOptions().json == registrationGolden)
	}

	@Test func registrationOptionsCarryNoPublicKeyWrapper() {
		#expect(!makeRegistrationOptions().json.contains("\"publicKey\""))
	}

	@Test func registrationOptionsEncodeTheFixedChallengeAsUnpaddedBase64URL() {
		#expect(makeRegistrationOptions().json.contains("\"challenge\":\"\(challenge32)\""))
	}

	@Test func registrationOptionsOmitEmptyExcludeCredentials() {
		let options = RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01, 0x02, 0x03, 0x04],
			userName: "alice@example.com",
			userDisplayName: "Alice",
			challenge: (0..<32).map { UInt8($0) }
		)
		#expect(options.json == registrationGoldenWithoutExclusions)
		#expect(!options.json.contains("excludeCredentials"))
	}

	@Test func registrationOptionsSortTransportsForByteStability() {
		let options = RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01],
			userName: "alice",
			userDisplayName: "Alice",
			challenge: [0x01],
			excludeCredentials: [
				CredentialDescriptor(
					credentialID: [0x01],
					transports: [.usb, .hybrid, .internal, .smartCard, .nfc, .ble]
				),
			]
		)
		#expect(options.json.contains(#""transports":["ble","hybrid","internal","nfc","smart-card","usb"]"#))
	}

	@Test func registrationOptionsEncodeNonDefaultSelection() {
		let options = RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01],
			userName: "alice",
			userDisplayName: "Alice",
			challenge: [0x01],
			residentKey: .preferred,
			userVerification: .discouraged,
			attestation: .direct
		)
		#expect(options.json.contains(#""residentKey":"preferred""#))
		#expect(options.json.contains(#""userVerification":"discouraged""#))
		#expect(options.json.contains(#""attestation":"direct""#))
	}

	// MARK: - authentication options

	@Test func authenticationOptionsEncodeTheGoldenJSON() {
		let options = AuthenticationOptions(
			challenge: [0x01, 0x02, 0x03, 0x04, 0x05],
			rpID: "example.com",
			timeoutMilliseconds: 120_000,
			allowCredentials: [
				CredentialDescriptor(credentialID: [0x01, 0x02, 0x03], transports: [.usb]),
				CredentialDescriptor(credentialID: [0xff, 0xee, 0xdd], transports: [.smartCard, .nfc]),
			],
			userVerification: .preferred
		)
		#expect(options.json == authenticationGolden)
	}

	@Test func authenticationOptionsOmitEmptyAllowCredentials() {
		let options = AuthenticationOptions(
			challenge: [0x01, 0x02, 0x03, 0x04, 0x05],
			rpID: "example.com"
		)
		#expect(options.json == authenticationGoldenWithoutAllowances)
		#expect(!options.json.contains("allowCredentials"))
	}

	@Test func authenticationOptionsDefaultToRequiredUserVerification() {
		let options = AuthenticationOptions(challenge: [0x01], rpID: "example.com")
		#expect(options.json.contains("\"userVerification\":\"required\""))
	}

	// MARK: - registration responses

	@Test func parsesARealisticRegistrationResponse() throws {
		let response = try RegistrationResponse(json: Array(registrationResponseJSON().utf8))
		#expect(response.credentialID == registrationCredentialID)
		#expect(response.clientDataJSON == registrationClientData)
		#expect(response.attestationObject == registrationAttestationObject)
		#expect(response.transports == [.usb, .nfc, .ble, .hybrid, .internal, .smartCard])
	}

	@Test func decodesKnownTransportsAndIgnoresUnknownStrings() throws {
		let json = registrationResponseJSON(transports: #"["usb","cross-platform","smart-card"]"#)
		let response = try RegistrationResponse(json: Array(json.utf8))
		#expect(response.transports == [.usb, .smartCard])
	}

	@Test func treatsMissingTransportsAsAnEmptySet() throws {
		let response = try RegistrationResponse(json: Array(registrationResponseJSON(transports: nil).utf8))
		#expect(response.transports.isEmpty)
	}

	@Test func treatsNullTransportsAsAnEmptySet() throws {
		let response = try RegistrationResponse(json: Array(registrationResponseJSON(transports: "null").utf8))
		#expect(response.transports.isEmpty)
	}

	@Test func ignoresUnknownTopLevelMembers() throws {
		let json = registrationResponseJSON(extra: [
			"futureField": #"{"nested":[1,2,3]}"#,
			"authenticatorAttachment": quoted("cross-platform"),
		])
		let response = try RegistrationResponse(json: Array(json.utf8))
		#expect(response.credentialID == registrationCredentialID)
	}

	@Test func rejectsAnIDThatDisagreesWithRawID() {
		let json = registrationResponseJSON(rawID: quoted(Base64.encodeURL([0x01, 0x02])))
		#expect(throws: PasskeyWireError.idMismatch) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsInvalidBase64URLInID() {
		let json = registrationResponseJSON(id: quoted("!!!!"))
		#expect(throws: PasskeyWireError.invalidBase64URL(field: "id")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsANonPublicKeyCredentialType() {
		let json = registrationResponseJSON(type: quoted("password"))
		#expect(throws: PasskeyWireError.unsupportedCredentialType("password")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingType() {
		let json = registrationResponseJSON(type: nil)
		#expect(throws: PasskeyWireError.missingField("type")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsANonStringType() {
		let json = registrationResponseJSON(type: "7")
		#expect(throws: PasskeyWireError.unexpectedValueType("type")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingRawID() {
		let json = registrationResponseJSON(rawID: nil)
		#expect(throws: PasskeyWireError.missingField("rawId")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingResponseObject() {
		let json = registrationResponseJSON(includeResponse: false)
		#expect(throws: PasskeyWireError.missingField("response")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsANonObjectResponseMember() {
		let json = registrationResponseJSON(responseOverride: "[]")
		#expect(throws: PasskeyWireError.unexpectedValueType("response")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingClientDataJSON() {
		let json = registrationResponseJSON(clientDataJSON: nil)
		#expect(throws: PasskeyWireError.missingField("clientDataJSON")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAWronglyTypedAttestationObject() {
		let json = registrationResponseJSON(attestationObject: "7")
		#expect(throws: PasskeyWireError.unexpectedValueType("attestationObject")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsInvalidBase64URLInClientDataJSON() {
		let json = registrationResponseJSON(clientDataJSON: quoted("!!!!"))
		#expect(throws: PasskeyWireError.invalidBase64URL(field: "clientDataJSON")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAWronglyTypedTransportsMember() {
		let json = registrationResponseJSON(transports: quoted("usb"))
		#expect(throws: PasskeyWireError.unexpectedValueType("transports")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsANonStringTransportElement() {
		let json = registrationResponseJSON(transports: #"["usb",7]"#)
		#expect(throws: PasskeyWireError.unexpectedValueType("transports")) {
			try RegistrationResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsA64KiBOverflow() {
		let oversized = [UInt8](repeating: 0x20, count: 65_537)
		#expect(throws: PasskeyWireError.tooLarge(65_537)) {
			try RegistrationResponse(json: oversized)
		}
	}

	@Test func acceptsExactly64KiB() throws {
		let base = Array(registrationResponseJSON().utf8)
		let padded = base + [UInt8](repeating: 0x20, count: 65_536 - base.count)
		let response = try RegistrationResponse(json: padded)
		#expect(response.credentialID == registrationCredentialID)
	}

	@Test func rejectsInvalidUTF8() {
		#expect(throws: PasskeyWireError.invalidUTF8) {
			try RegistrationResponse(json: [0xff, 0xfe])
		}
	}

	@Test func rejectsNonJSONText() {
		#expect(throws: PasskeyWireError.invalidJSON) {
			try RegistrationResponse(json: Array("{not json".utf8))
		}
	}

	@Test func rejectsANonObjectDocument() {
		#expect(throws: PasskeyWireError.notAnObject) {
			try RegistrationResponse(json: Array("[1,2,3]".utf8))
		}
	}

	// MARK: - assertion responses

	@Test func parsesARealisticAssertionResponse() throws {
		let json = assertionResponseJSON(userHandle: quoted(Base64.encodeURL(assertionUserHandle)))
		let response = try AssertionResponse(json: Array(json.utf8))
		#expect(response.credentialID == assertionCredentialID)
		#expect(response.clientDataJSON == assertionClientData)
		#expect(response.authenticatorData == assertionAuthenticatorData)
		#expect(response.signature == assertionSignature)
		#expect(response.userHandle == assertionUserHandle)
	}

	@Test func treatsANullUserHandleAsNil() throws {
		let response = try AssertionResponse(json: Array(assertionResponseJSON(userHandle: "null").utf8))
		#expect(response.userHandle == nil)
	}

	@Test func treatsAnAbsentUserHandleAsNil() throws {
		let response = try AssertionResponse(json: Array(assertionResponseJSON().utf8))
		#expect(response.userHandle == nil)
	}

	@Test func rejectsAWronglyTypedUserHandle() {
		let json = assertionResponseJSON(userHandle: "7")
		#expect(throws: PasskeyWireError.unexpectedValueType("userHandle")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsInvalidBase64URLInUserHandle() {
		let json = assertionResponseJSON(userHandle: quoted("!!!!"))
		#expect(throws: PasskeyWireError.invalidBase64URL(field: "userHandle")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingSignature() {
		let json = assertionResponseJSON(signature: nil)
		#expect(throws: PasskeyWireError.missingField("signature")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsInvalidBase64URLInSignature() {
		let json = assertionResponseJSON(signature: quoted("****"))
		#expect(throws: PasskeyWireError.invalidBase64URL(field: "signature")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAnAssertionIDMismatch() {
		let json = assertionResponseJSON(id: quoted(Base64.encodeURL([0x01])))
		#expect(throws: PasskeyWireError.idMismatch) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func ignoresUnknownAssertionMembers() throws {
		let json = assertionResponseJSON(extra: [
			"clientExtensionResults": #"{"prf":{"enabled":true}}"#,
			"futureField": "null",
		])
		let response = try AssertionResponse(json: Array(json.utf8))
		#expect(response.credentialID == assertionCredentialID)
	}

	@Test func rejectsAnAssertion64KiBOverflow() {
		let json = assertionResponseJSON(extra: ["pad": quoted(String(repeating: "a", count: 70_000))])
		#expect(throws: PasskeyWireError.self) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingAssertionClientDataJSON() {
		let json = assertionResponseJSON(clientDataJSON: nil)
		#expect(throws: PasskeyWireError.missingField("clientDataJSON")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func rejectsAMissingAssertionAuthenticatorData() {
		let json = assertionResponseJSON(authenticatorData: nil)
		#expect(throws: PasskeyWireError.missingField("authenticatorData")) {
			try AssertionResponse(json: Array(json.utf8))
		}
	}

	@Test func collapsesDuplicateTransportNames() throws {
		let json = registrationResponseJSON(transports: #"["usb","usb","nfc"]"#)
		let response = try RegistrationResponse(json: Array(json.utf8))
		#expect(response.transports == [.usb, .nfc])
	}

	// MARK: - codable value types

	@Test func credentialDescriptorRoundTripsThroughCodable() throws {
		let descriptor = CredentialDescriptor(
			credentialID: [0x00, 0x01, 0xfe, 0xff],
			transports: [.usb, .smartCard, .internal]
		)
		let encoded = try JSONEncoder().encode(descriptor)
		let decoded = try JSONDecoder().decode(CredentialDescriptor.self, from: encoded)
		#expect(decoded == descriptor)

		let text = String(decoding: encoded, as: UTF8.self)
		#expect(text.contains("\"smart-card\""))
		#expect(text.contains("\"internal\""))
		#expect(!text.contains("smartCard"))
	}

	@Test func authenticatorTransportRawValuesMatchTheWireVocabulary() {
		#expect(AuthenticatorTransport.usb.rawValue == "usb")
		#expect(AuthenticatorTransport.smartCard.rawValue == "smart-card")
		#expect(AuthenticatorTransport.internal.rawValue == "internal")
		#expect(AuthenticatorTransport(rawValue: "smart-card") == .smartCard)
		#expect(AuthenticatorTransport(rawValue: "cross-platform") == nil)
	}
}
