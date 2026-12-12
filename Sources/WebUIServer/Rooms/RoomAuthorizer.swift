// MARK: - room roles and the ACL port
//
// the first of D11's three room ports. a socket's room identity is resolved
// once at join and again before every durable commit, so a frame can never
// outrun the permission that admitted it.
//
// the rule: an unauthenticated or `.viewer` socket can never commit a durable
// mutation, regardless of what its binary frames claim. the directory enforces
// it on the durable lane; presence is ephemeral and only needs a resolvable
// role.

import WebUIWire

/// a session's permission level in one room.
///
/// ordered by capability: a viewer reads, a commenter may commit a durable
/// mutation (a comment is one), and an editor may do everything a commenter
/// may. the ordering is the policy — there is no second table of "which role
/// may write" to drift from it.
public enum RoomRole: UInt8, Sendable, Equatable, Hashable, CaseIterable, Comparable {
	case viewer = 0
	case commenter = 1
	case editor = 2

	/// whether this role may commit a durable op to the room's canonical log.
	///
	/// `false` for ``viewer`` and nobody else: the rule the journal states is
	/// that a viewer never commits, so the predicate lives on the role rather
	/// than at each call site.
	public var canCommitDurableOps: Bool {
		self != .viewer
	}

	public static func < (lhs: RoomRole, rhs: RoomRole) -> Bool {
		lhs.rawValue < rhs.rawValue
	}
}

/// resolves an authenticated session's role in a room.
///
/// makes unrepresentable: "a room write without an ACL answer" — the directory
/// cannot reach its op log without calling this port first, at join and before
/// every durable append. `nil` means "not admitted": the session is unknown,
/// expired, or has no grant in this room.
public protocol RoomAuthorizer: Sendable {
	/// the role `sessionID` holds in `roomID`, or `nil` when it holds none.
	func role(for sessionID: String, roomID: String) async -> RoomRole?
}

extension RoomAuthorizer {
	/// the typed door: the room is its 8-byte identity, not a spelling.
	///
	/// the default forwards to the string witness every conformer already
	/// implements, so a host that has not adopted ``RoomID`` compiles and
	/// answers unchanged.
	public func role(for sessionID: String, roomID: RoomID) async -> RoomRole? {
		await role(for: sessionID, roomID: roomID.rawValue)
	}

	/// the scope door: a workspace names its room vocabulary once and the id
	/// is derived (`<namespace>:<name>`), so two workspaces that both keep a
	/// room called `main` cannot collide.
	public func role(for sessionID: String, room: some RoomScope) async -> RoomRole? {
		await role(for: sessionID, roomID: room.roomID)
	}
}

// MARK: - session identity on the room wire

/// the stable string spelling of a session's opaque hash.
///
/// the transport carries `SessionKey.hash` as bytes; the room ports speak
/// `String`, so the two agree on one spelling: lowercase hex of every byte.
/// a host that resolves a session from a cookie gets the same bytes back from
/// ``decode(_:)`` and can look the session up by token hash.
public enum RoomSessionID {
	/// lowercase hex, two characters per byte.
	public static func encode(_ hash: [UInt8]) -> String {
		var out = ""
		out.reserveCapacity(hash.count * 2)
		for byte in hash {
			out.append(Self.digit(byte >> 4))
			out.append(Self.digit(byte & 0x0f))
		}
		return out
	}

	/// the bytes ``encode(_:)`` produced, or `nil` for a malformed string.
	public static func decode(_ string: String) -> [UInt8]? {
		let utf8 = Array(string.utf8)
		guard utf8.count % 2 == 0 else { return nil }
		var bytes: [UInt8] = []
		bytes.reserveCapacity(utf8.count / 2)
		var index = 0
		while index < utf8.count {
			guard let high = Self.value(utf8[index]), let low = Self.value(utf8[index + 1]) else {
				return nil
			}
			bytes.append((high << 4) | low)
			index += 2
		}
		return bytes
	}

	private static func digit(_ nibble: UInt8) -> Character {
		let scalars = Array("0123456789abcdef".unicodeScalars)
		return Character(scalars[Int(nibble)])
	}

	private static func value(_ character: UInt8) -> UInt8? {
		switch character {
		case 48...57: return character - 48
		case 97...102: return character - 87
		case 65...70: return character - 55
		default: return nil
		}
	}
}

// MARK: - StaticRoomAuthorizer

/// a fixed grant table: the unit-test and demo double.
///
/// no lookup, no store, no expiry — the answers are the table the caller
/// handed in. production uses ``HostRoomAuthorizer``; this conformer exists so
/// a room test can say "this session is a viewer here" without standing up an
/// auth stack.
public struct StaticRoomAuthorizer: RoomAuthorizer {
	/// one session's grant in one room.
	public struct Grant: Sendable, Equatable, Hashable {
		public var sessionID: String
		public var roomID: String
		public var role: RoomRole

		public init(sessionID: String, roomID: String, role: RoomRole) {
			self.sessionID = sessionID
			self.roomID = roomID
			self.role = role
		}

		/// the typed door: the grant names the room by its 8-byte identity.
		///
		/// the stored spelling is the rendered `rawValue`, so a grant built
		/// from a token equals one built from the same string.
		public init(sessionID: String, roomID: RoomID, role: RoomRole) {
			self.init(sessionID: sessionID, roomID: roomID.rawValue, role: role)
		}

		/// the scope door: the room id is derived from the workspace's
		/// vocabulary (`<namespace>:<name>`).
		public init(sessionID: String, room: some RoomScope, role: RoomRole) {
			self.init(sessionID: sessionID, roomID: room.roomID, role: role)
		}
	}

	private let grants: [Grant]

	public init(_ grants: [Grant] = []) {
		self.grants = grants
	}

	public init(sessionID: String, roomID: String, role: RoomRole) {
		self.init([Grant(sessionID: sessionID, roomID: roomID, role: role)])
	}

	/// a one-grant table naming the room by its 8-byte identity.
	public init(sessionID: String, roomID: RoomID, role: RoomRole) {
		self.init([Grant(sessionID: sessionID, roomID: roomID, role: role)])
	}

	/// a one-grant table naming the room through its workspace scope.
	public init(sessionID: String, room: some RoomScope, role: RoomRole) {
		self.init([Grant(sessionID: sessionID, room: room, role: role)])
	}

	public func role(for sessionID: String, roomID: String) async -> RoomRole? {
		for grant in grants where grant.sessionID == sessionID && grant.roomID == roomID {
			return grant.role
		}
		return nil
	}
}

// MARK: - PeerRoomAuthorizer

/// the WUI2 socket's own grant rule: a `peer-<n>` session is an editor, and
/// nothing else is admitted.
///
/// this is the rule the collaboration probes share, and it is a rule about the
/// *transport*, not about an auth stack: the link shim binds its socket with
/// the replica's peer id, the ingress spells that as `peer-<n>`, and the room
/// admits the replica it is already talking to. a deployment with real
/// identities answers with its own ``RoomAuthorizer`` (the demo's
/// `HostRoomAuthorizer`); this conformer exists so a probe — or a
/// ``WebApp``'s default `.durable` room — needs no identity service to be a
/// working room.
public struct PeerRoomAuthorizer: RoomAuthorizer {
	/// the session-name prefix a peer id is spelled with on the room wire.
	public static let sessionPrefix = RoomIngress.sessionPrefix

	public init() {}

	public func role(for sessionID: String, roomID: String) async -> RoomRole? {
		sessionID.hasPrefix(Self.sessionPrefix) ? .editor : nil
	}
}
