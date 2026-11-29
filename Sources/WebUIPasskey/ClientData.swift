import WebUICore

/// the ways `clientDataJSON` can fail to parse.
public enum ClientDataError: Swift.Error, Equatable, Sendable {
	/// the input exceeded the 8 kib cap.
	case tooLarge(Int)
	/// the bytes were not well-formed utf-8.
	case invalidUTF8
	/// the text was not a single json document.
	case invalidJSON
	/// the document was json but not an object.
	case notAnObject
	/// a required member was absent.
	case missingField(String)
	/// a member was present with the wrong json type.
	case unexpectedValueType(String)
	/// the challenge was not unpadded base64url.
	case invalidChallenge
}

/// the client data a webauthn ceremony signs over.
///
/// `clientDataJSON` is attacker-controlled, so parsing bounds the input, proves
/// it is a json object, and requires the three members every ceremony needs.
/// whether `type` matches the ceremony's expected `webauthn.create` /
/// `webauthn.get` is the ceremony's decision, not this type's.
public struct ClientData: Sendable, Equatable {
	/// `webauthn.create` for registration, `webauthn.get` for authentication.
	public let type: String
	/// the ceremony challenge, decoded from base64url.
	public let challenge: [UInt8]
	public let origin: String
	public let crossOrigin: Bool

	/// the largest accepted `clientDataJSON`, in bytes.
	static let maxBytes = 8 * 1024

	/// parse a `clientDataJSON` payload.
	///
	/// `crossOrigin` is optional and defaults to false; when present it must be
	/// a json boolean. every other missing or mistyped member throws.
	public init(json: [UInt8]) throws {
		guard json.count <= ClientData.maxBytes else {
			throw ClientDataError.tooLarge(json.count)
		}
		guard let text = String(validating: json, as: UTF8.self) else {
			throw ClientDataError.invalidUTF8
		}
		let value: JSONValue
		do {
			value = try JSONValue.parse(text)
		} catch {
			throw ClientDataError.invalidJSON
		}
		guard case .object(let object) = value else {
			throw ClientDataError.notAnObject
		}
		let type = try ClientData.requiredString("type", in: object)
		let encodedChallenge = try ClientData.requiredString("challenge", in: object)
		guard let challenge = Base64.decodeURL(encodedChallenge) else {
			throw ClientDataError.invalidChallenge
		}
		let origin = try ClientData.requiredString("origin", in: object)
		let crossOrigin: Bool
		if let raw = object["crossOrigin"] {
			guard case .bool(let flag) = raw else {
				throw ClientDataError.unexpectedValueType("crossOrigin")
			}
			crossOrigin = flag
		} else {
			crossOrigin = false
		}
		self.type = type
		self.challenge = challenge
		self.origin = origin
		self.crossOrigin = crossOrigin
	}

	private static func requiredString(_ name: String, in object: [String: JSONValue]) throws -> String {
		guard let raw = object[name] else { throw ClientDataError.missingField(name) }
		guard case .string(let value) = raw else {
			throw ClientDataError.unexpectedValueType(name)
		}
		return value
	}
}
