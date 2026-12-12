// MARK: - the host's room authorizer
//
// `WebUIServer` must never import `WebUIAuth`: transport, rooms and presence
// stay auth-agnostic so they are testable without credentials. the host is the
// one place that knows both halves, so this is where a session hash becomes a
// room role.
//
// the seam is a closure rather than a concrete store: a deployment with a
// grant table closes over it, a deployment that derives roles from a
// tenancy claim closes over that, and neither shape leaks into `WebUIServer`.

import WebUIServer
import WebUI

/// resolves a room role from the host's session/tenancy policy.
///
/// the room half of the policy is a ``RoomID``, not a string: the identity is
/// namespace-qualified (`docs:main` and `canva:main` are two rooms), so a grant
/// table cannot accidentally admit a session to the wrong workspace's room of
/// the same name. `sessionID` stays the lowercase-hex spelling of the session
/// token hash (`RoomSessionID.encode`), because it is an opaque handle rather
/// than an identity the host models.
public struct HostRoomAuthorizer: RoomAuthorizer {
	/// the policy: `(sessionID, roomID) -> role?`, where `nil` means "not
	/// admitted". `sessionID` is the lowercase-hex spelling of the session
	/// token hash (`RoomSessionID.encode`), and `roomID` is the room's
	/// namespace-qualified identity.
	public typealias Policy = @Sendable (_ sessionID: String, _ roomID: RoomID) async -> RoomRole?

	private let policy: Policy

	public init(policy: @escaping Policy) {
		self.policy = policy
	}

	/// a fixed table: the shape a host uses when roles live in configuration.
	///
	/// a grant names its room by ``RoomID`` (``StaticRoomAuthorizer/Grant`` has
	/// the typed door), so the table and the policy agree on the identity.
	public init(grants: [StaticRoomAuthorizer.Grant]) {
		let table = StaticRoomAuthorizer(grants)
		self.policy = { sessionID, roomID in
			await table.role(for: sessionID, roomID: roomID)
		}
	}

	/// nobody may do anything — the safe default for a host that has not
	/// wired room policy yet.
	public static let denyAll = HostRoomAuthorizer { _, _ in nil }

	/// the string witness: the transport hands a wire spelling, and the policy
	/// is asked in its own vocabulary.
	public func role(for sessionID: String, roomID: String) async -> RoomRole? {
		await policy(sessionID, RoomID(roomID))
	}

	/// the typed door: the room arrives as its identity, so no spelling is
	/// parsed on the way in.
	public func role(for sessionID: String, roomID: RoomID) async -> RoomRole? {
		await policy(sessionID, roomID)
	}
}
