// the low-ceremony typed door: one generated value per attribute token.
public struct ClientAttribute: Sendable, Hashable {
	public let name: StaticString
	/// the single feature that owns this token (one token -> one feature).
	public let feature: ClientFeatures

	@usableFromInline
	init(name: StaticString, feature: ClientFeatures) {
		self.name = name
		self.feature = feature
	}

	public static func == (lhs: ClientAttribute, rhs: ClientAttribute) -> Bool {
		guard lhs.feature == rhs.feature,
			lhs.name.utf8CodeUnitCount == rhs.name.utf8CodeUnitCount else { return false }
		return lhs.name.withUTF8Buffer { a in rhs.name.withUTF8Buffer { b in a.elementsEqual(b) } }
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(feature)
		name.withUTF8Buffer { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
	}
}

extension View {
	/// attach one generated client attribute. settles as `.behavior(name:value:)`,
	/// so the byte output is identical and one harvest case covers every door.
	public consuming func client(
		_ attribute: ClientAttribute,
		value: String = "",
		when condition: Bool = true
	) -> ViewNode {
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(name: attribute.name.description, value: value)])
	}
}
