// the cross-container drag vocabulary: a source names the group whose id-bearing
// children are draggable, a target names the group it accepts, and an optional
// hidden input receives the arrangement after a drop.
//
// one group is one board: a card may move between any two containers that name
// the same group. the engine's half is `data-drag-source` / `data-drop-target`
// in `webui-engine-ext.js`; this file is the typed door the markup is spelled
// through, so a hand-written attribute cannot drift from the contract.

// MARK: - DragSource

/// mark a container whose id-bearing children are draggable.
public struct DragSource: Behavior {
	/// the group a drop target must name to accept this drag.
	public let group: String

	public init(group: String) {
		self.group = group
	}

	/// mark the drag source of a typed board: the group is the minted
	/// `dg-<8 base36>` spelling, so two boards cannot accept each other's cards
	/// by sharing a hand-written string.
	public init(group: some DragGroup) {
		self.init(group: group.groupName)
	}

	public func attribute() -> DragSourceAttribute {
		DragSourceAttribute(group: group)
	}
}

/// `data-drag-source` — the serialized form of ``DragSource``.
public struct DragSourceAttribute: AttributeRepresentable {
	public static let name = "data-drag-source"

	public let group: String

	public init(group: String) {
		self.group = group
	}

	public var value: String { group }
}

// MARK: - DropTarget

/// mark a container that accepts drags from `group` and shows the drop line.
public struct DropTarget: Behavior {
	/// the group whose drags this container accepts.
	public let group: String

	public init(group: String) {
		self.group = group
	}

	/// accept the drags of a typed board, by its minted group name.
	public init(group: some DragGroup) {
		self.init(group: group.groupName)
	}

	public func attribute() -> DropTargetAttribute {
		DropTargetAttribute(group: group)
	}
}

/// `data-drop-target` — the serialized form of ``DropTarget``.
public struct DropTargetAttribute: AttributeRepresentable {
	public static let name = "data-drop-target"

	public let group: String

	public init(group: String) {
		self.group = group
	}

	public var value: String { group }
}

// MARK: - DropOrderInput

/// name the hidden input a drop writes the group's arrangement into.
///
/// the engine writes one json object — `{"<container-id>": ["<child-id>", …]}`
/// — and dispatches `change` on the input, the same wire `Reorder` uses. the
/// input is optional: a board with no input still moves cards locally, it just
/// has no server-visible order.
public struct DropOrderInput: Behavior {
	/// the hidden input id the arrangement is written into.
	public let inputID: String

	public init(inputID: String) {
		self.inputID = inputID
	}

	/// name the input by the dom target it is, so the input's own `id=` and
	/// the order's destination are one declaration.
	public init(target: some DOMTarget) {
		self.init(inputID: target.idToken)
	}

	/// name the input by its declaration-site element id.
	public init(target: ElementID) {
		self.init(inputID: target.domID)
	}

	public func attribute() -> DropOrderInputAttribute {
		DropOrderInputAttribute(inputID: inputID)
	}
}

/// `data-drop-input` — the serialized form of ``DropOrderInput``.
public struct DropOrderInputAttribute: AttributeRepresentable {
	public static let name = "data-drop-input"

	public let inputID: String

	public init(inputID: String) {
		self.inputID = inputID
	}

	public var value: String { inputID }
}
