/// the ways authenticator data can fail to parse.
///
/// every truncation — mid header, mid aaguid, mid credential id, mid cose key,
/// mid extensions — reports `truncated`; the remaining cases name the boundary
/// that was crossed.
public enum AuthenticatorDataError: Swift.Error, Equatable, Sendable {
	/// the buffer ended before the structure did.
	case truncated
	/// the credential id length was 0 or above 1023.
	case invalidCredentialIDLength(Int)
	/// the extension data was present but did not parse as a cbor map.
	case invalidExtensions
	/// bytes remained after the last declared field.
	case trailingBytes(Int)
}

/// the authenticator data a webauthn ceremony signs over.
///
/// layout: `rpIdHash(32) || flags(1) || signCount(4) || attestedCredentialData?
/// || extensions?`. the exact bytes are retained because the signature covers
/// them: re-serializing the embedded cbor would reorder extension map keys and
/// change what the authenticator signed.
public struct AuthenticatorData: Sendable, Equatable {

	/// the flag bits rfc 8809 defines.
	public struct Flags: OptionSet, Sendable {
		/// user presence: the user touched the authenticator.
		public static let userPresent = Flags(rawValue: 0x01)
		/// user verification: the user proved who they are.
		public static let userVerified = Flags(rawValue: 0x04)
		/// the credential may be backed up.
		public static let backupEligible = Flags(rawValue: 0x08)
		/// the credential is currently backed up.
		public static let backedUp = Flags(rawValue: 0x10)
		/// attested credential data follows the sign count.
		public static let attestedCredentialData = Flags(rawValue: 0x40)
		/// a cbor extensions map follows the attested credential data.
		public static let extensionData = Flags(rawValue: 0x80)

		public let rawValue: UInt8

		public init(rawValue: UInt8) {
			self.rawValue = rawValue
		}
	}

	/// the credential a registration ceremony created.
	public struct AttestedCredentialData: Sendable, Equatable {
		/// the authenticator's aaguid, 16 bytes.
		public let aaguid: [UInt8]
		/// the credential id, 1...1023 bytes.
		public let credentialID: [UInt8]
		public let publicKey: COSEPublicKey
	}

	/// the sha-256 of the relying party id, 32 bytes.
	public let rpIdHash: [UInt8]
	public let flags: Flags
	/// the signature counter, big-endian on the wire.
	public let signCount: UInt32
	public let attestedCredentialData: AttestedCredentialData?
	/// the parsed extensions map; policy ignores it, the signature does not.
	public let extensions: CBORValue?

	/// the bytes this value was parsed from, kept verbatim for signing.
	///
	/// a full `parse` call stores the whole input; a caller that lifted an
	/// authenticator-data prefix out of an attestation object passes exactly
	/// the slice it consumed.
	let rawBytes: [UInt8]

	/// parse authenticator data.
	///
	/// the order is fixed: header, attested credential data when the flag is
	/// set (aaguid, credential id length, credential id, one cbor item), then
	/// one cbor item when the extension flag is set. no trailing bytes are
	/// accepted.
	public static func parse(_ bytes: [UInt8]) throws -> AuthenticatorData {
		guard bytes.count >= 37 else { throw AuthenticatorDataError.truncated }
		let rpIdHash = Array(bytes[0..<32])
		let flags = Flags(rawValue: bytes[32])
		let signCount = UInt32(bytes[33]) << 24
			| UInt32(bytes[34]) << 16
			| UInt32(bytes[35]) << 8
			| UInt32(bytes[36])
		var offset = 37

		var attestedCredentialData: AttestedCredentialData?
		if flags.contains(.attestedCredentialData) {
			guard bytes.count >= offset + 18 else { throw AuthenticatorDataError.truncated }
			let aaguid = Array(bytes[offset..<(offset + 16)])
			offset += 16
			let credentialIDLength = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
			offset += 2
			guard (1...1023).contains(credentialIDLength) else {
				throw AuthenticatorDataError.invalidCredentialIDLength(credentialIDLength)
			}
			guard bytes.count >= offset + credentialIDLength else {
				throw AuthenticatorDataError.truncated
			}
			let credentialID = Array(bytes[offset..<(offset + credentialIDLength)])
			offset += credentialIDLength
			let (value, consumed) = try CBORValue.parsePrefix(bytes, at: offset)
			offset += consumed
			attestedCredentialData = AttestedCredentialData(
				aaguid: aaguid,
				credentialID: credentialID,
				publicKey: try COSEPublicKey(cbor: value)
			)
		}

		var extensions: CBORValue?
		if flags.contains(.extensionData) {
			guard offset < bytes.count else { throw AuthenticatorDataError.truncated }
			let (value, consumed) = try CBORValue.parsePrefix(bytes, at: offset)
			guard case .map = value else { throw AuthenticatorDataError.invalidExtensions }
			offset += consumed
			extensions = value
		}

		guard offset == bytes.count else {
			throw AuthenticatorDataError.trailingBytes(bytes.count - offset)
		}
		return AuthenticatorData(
			rpIdHash: rpIdHash,
			flags: flags,
			signCount: signCount,
			attestedCredentialData: attestedCredentialData,
			extensions: extensions,
			rawBytes: bytes
		)
	}

	/// the exact bytes ecdsa signs: `authenticatorData || sha256(clientDataJSON)`.
	///
	/// the first half is the wire bytes, never a re-serialization.
	public func signedMessage(clientDataHash: [UInt8]) -> [UInt8] {
		rawBytes + clientDataHash
	}
}
