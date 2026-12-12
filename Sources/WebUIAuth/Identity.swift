import Foundation

// MARK: - SubjectID

/// the backend's stable identifier for one authenticated subject.
///
/// a member number, an email, a database row id — whatever the backend names a
/// principal by. the type exists so a subject cannot be swapped with any other
/// string in a signature; its wire form is `rawValue` unchanged, so a typed
/// call and the string spelling it replaces name the same principal.
public struct SubjectID: Sendable, Hashable, Codable, CustomStringConvertible {
	/// the string the backend stores and matches — the subject's wire form.
	public let rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// the unlabelled spelling, matching the framework's other one-value
	/// identities (`FieldID(_:)`, `RenderToken(_:)`).
	public init(_ rawValue: String) {
		self.rawValue = rawValue
	}

	public var description: String { rawValue }
}

// MARK: - Identity

/// an authenticated principal in the backend's domain.
///
/// `id` is the backend's stable identifier (member number, email, …). `roles`
/// is the role set the framework guards on (`"member"`, `"admin"`, and any
/// backend-defined role); the backend owns the mapping from stored credentials
/// to identities. `subjectID` is the same identifier under its typed name —
/// `id` stays the stored wire form until the string door is retired.
public struct Identity: Sendable, Codable, Hashable {
	public let id: String
	public let roles: Set<String>

	public init(id: String, roles: Set<String> = []) {
		self.id = id
		self.roles = roles
	}

	/// the typed door to `id`: the same string, named for what it is. computed,
	/// so `Codable` output keeps the existing `id` + `roles` shape and there is
	/// no second stored copy that could drift from the first.
	public var subjectID: SubjectID { SubjectID(rawValue: id) }

	/// the typed door to `init(id:roles:)`, beside it until the string
	/// initializer is retired.
	public init(subject: SubjectID, roles: Set<String> = []) {
		self.id = subject.rawValue
		self.roles = roles
	}
}

/// well-known role strings. backends are free to define their own roles; these
/// are the conventional ones the example and guards reference.
public enum Role {
	public static let member = "member"
	public static let admin = "admin"
}

// MARK: - Credential

/// credentials presented at login. `secret` is the raw password bytes and is
/// intended for single-use — never retain it past the authentication call
/// that consumes it.
public struct Credential: Sendable, Equatable {
	public let username: String
	public let secret: [UInt8]

	public init(username: String, secret: [UInt8]) {
		self.username = username
		self.secret = secret
	}
}
