
// the event-routing vocabulary: attributes the core event delegator reads.
//
// `DropPassthrough` opts an element out of the table/row shadow drop, so a
// nested drop target inside a table row receives its own drag events.

// MARK: - DropPassthrough

/// opt an element out of the table/row shadow drop.
public struct DropPassthrough: Behavior {
	/// the no-argument behavior.
	public init() {}

	/// the bare presence attribute this behavior emits.
	public func attribute() -> DropPassthroughAttribute { DropPassthroughAttribute() }
}

/// `data-drop-passthrough` — bare presence attribute; core event delegator.
public struct DropPassthroughAttribute: AttributeRepresentable {
	/// the attribute name the core event delegator reads.
	public static let name = "data-drop-passthrough"
	/// the core engine owns the consequence.
	public static let clientFeature: ClientFeatures = .core

	/// the no-argument attribute value.
	public init() {}

	/// the bare spelling: an empty value writes no `="…"`.
	public var value: String { "" }
	// inherits AttributeRepresentable.writeAttribute (bare spelling)
}
