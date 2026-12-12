// the drag-group vocabulary: the board a draggable card belongs to.
//
// a drag source names the group whose id-bearing children are draggable, and a
// drop target names the group it accepts. when the group was a raw string, two
// unrelated boards could share a spelling and accept each other's cards, and a
// reorder could land in the wrong board without a type error. the group is
// minted from a seed the same way a storage key is, so a page and an island
// derive the same `dg-` spelling without a handshake.
//
// this file is Foundation-free on purpose: it is part of the wire leaf.

// MARK: - DragGroup

/// the board a draggable element belongs to, spelled `dg-<8 base36>`.
///
/// conformance is the declaration: a workspace names its boards once (an enum
/// whose raw value is the seed), and `DragSource(group: some DragGroup)` accepts
/// only that vocabulary. two boards cannot silently merge, because the minted
/// spelling is derived from the seed rather than typed at the call site.
public protocol DragGroup: Sendable, Hashable {
	/// the group name the engine matches a source and a target against:
	/// `dg-<8 base36>`.
	var groupName: String { get }
}

extension DragGroup where Self: RawRepresentable, Self.RawValue == String {
	/// the raw value is the seed; the minted spelling is the group name.
	public var groupName: String {
		Base36Mint.name(seed: rawValue, prefix: DragGroupName.prefix)
	}
}

/// a drag group with no vocabulary behind it — the door an ad-hoc board spells,
/// and the concrete type a `some DragGroup` parameter is satisfied by.
public struct DragGroupName: DragGroup, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
	/// the prefix every drag group carries.
	public static let prefix = "dg-"

	/// the seed the group is minted from, or an already-minted group name.
	public let rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// a group seeded by `rawValue`.
	public init(_ rawValue: String) {
		self.rawValue = rawValue
	}

	public init(stringLiteral value: String) {
		self.rawValue = value
	}

	/// the minted group name.
	public var description: String { groupName }

	/// the minted spelling of `seed` under the drag-group prefix.
	public static func mint(_ seed: String) -> String {
		Base36Mint.name(seed: seed, prefix: prefix)
	}
}
