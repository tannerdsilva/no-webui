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

/// resolves a room role from the host's session/tenancy policy.
public struct HostRoomAuthorizer: RoomAuthorizer {
	/// the policy: `(sessionID, roomID) -> role?`, where `nil` means "not
	/// admitted". `sessionID` is the lowercase-hex spelling of the session
	/// token hash (`RoomSessionID.encode`).
	public typealias Policy = @Sendable (_ sessionID: String, _ roomID: String) async -> RoomRole?

	private let policy: Policy

	public init(policy: @escaping Policy) {
		self.policy = policy
	}

	/// a fixed table: the shape a host uses when roles live in configuration.
	public init(grants: [StaticRoomAuthorizer.Grant]) {
		let table = StaticRoomAuthorizer(grants)
		self.policy = { sessionID, roomID in
			await table.role(for: sessionID, roomID: roomID)
		}
	}

	/// nobody may do anything — the safe default for a host that has not
	/// wired room policy yet.
	public static let denyAll = HostRoomAuthorizer { _, _ in nil }

	public func role(for sessionID: String, roomID: String) async -> RoomRole? {
		await policy(sessionID, roomID)
	}
}
