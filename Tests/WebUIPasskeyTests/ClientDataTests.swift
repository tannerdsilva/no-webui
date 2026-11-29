import Testing
@testable import WebUIPasskey

/// base64url of the bytes `0...31`.
private let challengeBase64URL = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"

@Suite struct ClientDataTests {

	// MARK: - accepting the two ceremony shapes

	@Test func parsesRegistrationClientData() throws {
		let json = #"{"type":"webauthn.create","challenge":"AQIDBAU","origin":"https://example.com"}"#
		let data = try ClientData(json: Array(json.utf8))
		#expect(data.type == "webauthn.create")
		#expect(data.challenge == [1, 2, 3, 4, 5])
		#expect(data.origin == "https://example.com")
		#expect(data.crossOrigin == false)
	}

	@Test func parsesAuthenticationClientData() throws {
		let json = #"{"type":"webauthn.get","challenge":"AQIDBAU","origin":"https://example.com/login","crossOrigin":false}"#
		let data = try ClientData(json: Array(json.utf8))
		#expect(data.type == "webauthn.get")
		#expect(data.challenge == [1, 2, 3, 4, 5])
		#expect(data.origin == "https://example.com/login")
	}

	@Test func decodesTheChallengeToExactBytes() throws {
		let json = #"{"type":"webauthn.get","challenge":"\#(challengeBase64URL)","origin":"https://example.com"}"#
		let data = try ClientData(json: Array(json.utf8))
		#expect(data.challenge == (0..<32).map { UInt8($0) })
	}

	@Test func parsesCrossOriginTrue() throws {
		let json = #"{"type":"webauthn.get","challenge":"AQID","origin":"https://example.com","crossOrigin":true}"#
		#expect(try ClientData(json: Array(json.utf8)).crossOrigin)
	}

	// MARK: - rejecting malformed input

	@Test func rejectsMissingType() {
		let json = #"{"challenge":"AQID","origin":"https://example.com"}"#
		#expect(throws: ClientDataError.missingField("type")) {
			try ClientData(json: Array(json.utf8))
		}
	}

	@Test func rejectsMissingChallenge() {
		let json = #"{"type":"webauthn.get","origin":"https://example.com"}"#
		#expect(throws: ClientDataError.missingField("challenge")) {
			try ClientData(json: Array(json.utf8))
		}
	}

	@Test func rejectsMissingOrigin() {
		let json = #"{"type":"webauthn.get","challenge":"AQID"}"#
		#expect(throws: ClientDataError.missingField("origin")) {
			try ClientData(json: Array(json.utf8))
		}
	}

	@Test func rejectsWrongFieldTypes() {
		let typeAsNumber = #"{"type":7,"challenge":"AQID","origin":"https://example.com"}"#
		#expect(throws: ClientDataError.unexpectedValueType("type")) {
			try ClientData(json: Array(typeAsNumber.utf8))
		}

		let challengeAsNumber = #"{"type":"webauthn.get","challenge":7,"origin":"https://example.com"}"#
		#expect(throws: ClientDataError.unexpectedValueType("challenge")) {
			try ClientData(json: Array(challengeAsNumber.utf8))
		}

		let originAsBool = #"{"type":"webauthn.get","challenge":"AQID","origin":true}"#
		#expect(throws: ClientDataError.unexpectedValueType("origin")) {
			try ClientData(json: Array(originAsBool.utf8))
		}

		let crossOriginAsString = #"{"type":"webauthn.get","challenge":"AQID","origin":"https://example.com","crossOrigin":"yes"}"#
		#expect(throws: ClientDataError.unexpectedValueType("crossOrigin")) {
			try ClientData(json: Array(crossOriginAsString.utf8))
		}
	}

	@Test func rejectsNonJSON() {
		#expect(throws: ClientDataError.invalidJSON) {
			try ClientData(json: Array("not json".utf8))
		}
		#expect(throws: ClientDataError.invalidJSON) {
			try ClientData(json: Array("{".utf8))
		}
	}

	@Test func rejectsNonObjectJSON() {
		#expect(throws: ClientDataError.notAnObject) {
			try ClientData(json: Array("[]".utf8))
		}
	}

	@Test func rejectsInvalidUTF8() {
		#expect(throws: ClientDataError.invalidUTF8) {
			try ClientData(json: [0xff, 0xfe, 0x00])
		}
	}

	@Test func rejectsInvalidBase64URLChallenge() {
		let json = #"{"type":"webauthn.get","challenge":"a+b/","origin":"https://example.com"}"#
		#expect(throws: ClientDataError.invalidChallenge) {
			try ClientData(json: Array(json.utf8))
		}
	}

	// MARK: - the size cap

	@Test func rejectsInputOverEightKiB() {
		let prefix = #"{"type":"webauthn.get","challenge":"AQID","origin":"https://example.com","pad":""#
		let suffix = #""}"#
		let filler = String(repeating: "a", count: 8 * 1024 + 1 - prefix.utf8.count - suffix.utf8.count)
		let json = prefix + filler + suffix
		#expect(json.utf8.count == 8 * 1024 + 1)
		#expect(throws: ClientDataError.tooLarge(8 * 1024 + 1)) {
			try ClientData(json: Array(json.utf8))
		}
	}

	@Test func acceptsExactlyEightKiB() throws {
		let prefix = #"{"type":"webauthn.get","challenge":"AQID","origin":"https://example.com","pad":""#
		let suffix = #""}"#
		let filler = String(repeating: "a", count: 8 * 1024 - prefix.utf8.count - suffix.utf8.count)
		let json = prefix + filler + suffix
		#expect(json.utf8.count == 8 * 1024)
		let data = try ClientData(json: Array(json.utf8))
		#expect(data.type == "webauthn.get")
	}
}
