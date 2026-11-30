// the element layer.
//
// `Element` frames a content element around its children; `VoidElement` frames
// one of the nine void elements, which has no closing tag and no children.
// both carry the typed `[ElementAttribute]` bag, so every attribute the
// vocabulary names reaches the element through the same `parsed()` →
// `mergeAttributes` → `serializeAttr` path the buffer and the string renderers
// already use — one serializer, no hand-built attribute text.
//
// the split is enforced at construction: `Element` refuses a void tag and
// `VoidElement` refuses a content tag, so the two shapes cannot be confused.
//
// `class:`/`id:` stays as a convenience door: it builds the bag in the order
// the old `Element` emitted (`id`, then `class`), which keeps every existing
// call site byte-identical. the bag initializer preserves the caller's order.
//
// the children are one flat `ViewNode`, not a `Content: View` parameter: the
// element is arena-backed, so a container frames its block without a generic
// type per nesting level.

/// a content element with children, carrying a typed attribute bag.
public struct Element: ArenaBackedView {
	public let tag: Tag
	public let attributes: [ElementAttribute]
	public let content: ViewNode

	/// the convenience door: `class:` then `id:` build a bag in the order the
	/// pre-4.0 element emitted, so the bytes do not move.
	public init(
		_ tag: Tag,
		class className: ClassName? = nil,
		id: String? = nil,
		@ElementBuilder content: () -> ViewNode
	) {
		precondition(!tag.isVoid, "void tag \(tag) requires VoidElement")
		self.tag = tag
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let className { bag.append(.class(className)) }
		self.attributes = bag
		self.content = content()
	}

	/// the typed door: the bag is emitted in the caller's order, folded through
	/// the shared merge rules (duplicate `class` appends, duplicate `style`
	/// appends declarations, any other duplicate key keeps its first value).
	public init(
		_ tag: Tag,
		_ attributes: [ElementAttribute],
		@ElementBuilder content: () -> ViewNode
	) {
		precondition(!tag.isVoid, "void tag \(tag) requires VoidElement")
		self.tag = tag
		self.attributes = attributes
		self.content = content()
	}

	/// the element as one arena node: the same tag, the same bag, the same
	/// children, serialized by the one `mergeAttributes`/`serializeAttr` pair.
	public var viewNode: ViewNode {
		.element(tag: tag, attributes: attributes, children: content)
	}
}

/// a void element — no closing tag, no children.
public struct VoidElement: View {
	public let tag: Tag
	public let attributes: [ElementAttribute]

	public init(_ tag: Tag, _ attributes: [ElementAttribute] = []) {
		precondition(tag.isVoid, "\(tag) is not a void element")
		self.tag = tag
		self.attributes = attributes
	}

	public func render(into buffer: inout HTMLBuffer) {
		let folded = mergeAttributes(base: attributes.flatMap { $0.parsed() }, incoming: [])
		buffer.voidElement(tag.rawValue, folded.map(serializeAttr).joined())
	}
}
