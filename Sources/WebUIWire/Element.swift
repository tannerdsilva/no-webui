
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
// `control:` binds one interaction to the element. the binding is recorded on
// the arena node, not wired at construction: the render walk resolves it
// against the pass in force — minting an unnamed id, registering the handler,
// and folding the routing pair into the same open tag the attribute bag
// produces (the installed render environment owns those rules for all three
// doors; `wireControls` is the leaf side of that door).
//
// the children are one flat `ViewNode`, not a `Content: View` parameter: the
// element is arena-backed, so a container frames its block without a generic
// type per nesting level.

/// a content element with children, carrying a typed attribute bag.
public struct Element: ArenaBackedView {
	public let tag: Tag
	public let attributes: [ElementAttribute]
	/// the interaction this element carries into the render pass.
	public let control: ControlBinding?
	public let content: ViewNode

	/// the convenience door: `class:` then `id:` build a bag in the order the
	/// pre-4.0 element emitted, so the bytes do not move.
	public init(
		_ tag: Tag,
		class className: ClassName? = nil,
		id: String? = nil,
		control: ControlBinding? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		precondition(!tag.isVoid, "void tag \(tag) requires VoidElement")
		self.tag = tag
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let className { bag.append(.class(className)) }
		self.attributes = bag
		self.control = control
		self.content = content()
	}

	/// the typed door: the bag is emitted in the caller's order, folded through
	/// the shared merge rules (duplicate `class` appends, duplicate `style`
	/// appends declarations, any other duplicate key keeps its first value).
	public init(
		_ tag: Tag,
		_ attributes: [ElementAttribute] = [],
		control: ControlBinding? = nil,
		@ViewBuilder content: () -> ViewNode = { .empty }
	) {
		precondition(!tag.isVoid, "void tag \(tag) requires VoidElement")
		self.tag = tag
		self.attributes = attributes
		self.control = control
		self.content = content()
	}

	/// the element as one arena node: the same tag, the same bag, the same
	/// children, serialized by the one `mergeAttributes`/`serializeAttr` pair.
	public var viewNode: ViewNode {
		.element(tag: tag, attributes: attributes, controls: control.map { [$0] } ?? [], children: content)
	}
}

/// a void element — no closing tag, no children.
///
/// arena-backed like ``Element``: the render walk's void arm performs the same
/// `mergeAttributes` + `wireControls` + `buffer.voidElement` fold, so a control
/// settled by a modifier lands on this element itself instead of a
/// `rawRender` wrapper around it — and the bytes are identical either way.
public struct VoidElement: ArenaBackedView {
	public let tag: Tag
	public let attributes: [ElementAttribute]
	/// the interaction this element carries into the render pass.
	public let control: ControlBinding?

	public init(_ tag: Tag, _ attributes: [ElementAttribute] = [], control: ControlBinding? = nil) {
		precondition(tag.isVoid, "\(tag) is not a void element")
		self.tag = tag
		self.attributes = attributes
		self.control = control
	}

	/// the void element as one arena node: the same tag and bag, folded by the
	/// same `mergeAttributes` and `wireControls` pair the content elements use.
	public var viewNode: ViewNode {
		.element(tag: tag, attributes: attributes, controls: control.map { [$0] } ?? [])
	}
}

// MARK: - control wiring

/// the routing pair one resolved control contributes, as typed attributes.
///
/// the one spelling of the pair: the host's wiring closure builds it, the walk
/// folds it in as `incoming` (so a control's id replaces a caller-supplied
/// duplicate instead of doubling it), and the raw-render arm serializes it.
package func routingAttributes(id: ComponentID, events: [HTMLEvent]) -> [ElementAttribute] {
	precondition(!events.isEmpty, "routing attributes need at least one event")
	var attributes: [ElementAttribute] = [
		.custom(name: "data-component-id", value: id.value),
		.custom(name: "data-event", value: events[0].rawValue),
	]
	if events.count > 1 {
		attributes.append(.custom(name: "data-events", value: events.map { $0.rawValue }.joined(separator: ",")))
	}
	return attributes
}

/// the routing pair for one event — forwards to the multi-event form.
package func routingAttributes(id: ComponentID, event: HTMLEvent) -> [ElementAttribute] {
	routingAttributes(id: id, events: [event])
}

/// the pair as one attribute string, escaped, with no leading space:
/// `addAttribute` owns the separator it joins with.
///
/// the bytes are ``appendSerializedAttr(_:into:)``'s, one attribute at a time
/// (its leading space dropped for the first), so the embedded leaf needs no
/// string serializer.
package func routingAttributeText(_ attributes: [ElementAttribute]) -> String {
	var bytes: [UInt8] = []
	for attribute in attributes {
		guard let first = attribute.parsed().first else { continue }
		appendSerializedAttr(first, into: &bytes)
	}
	if !bytes.isEmpty { bytes.removeFirst() }
	return String(decoding: bytes, as: UTF8.self)
}

/// resolve `controls` against the render environment in force.
///
/// the leaf owns the question — "what does this binding contribute here?" — and
/// the host owns the answer, because only it knows what a render pass is:
/// ``RenderEnvironment/controlAttributes`` mints ids and registers handlers when
/// a pass is in force, and ships an explicit id's pair on every render.
///
/// with nothing installed (an island, or a static renderer that never made a
/// router) the explicit ids still ship: a named routing pair is pure data, and a
/// page rendered outside a pass must keep the ids its author named — that is
/// what lets a fragment re-render from inside a handler keep routing. an unnamed
/// binding contributes nothing and reports nothing, because there is no pass to
/// mint it and no logger in this leaf to say so.
package func wireControls(_ controls: [ControlBinding], on element: String) -> [ElementAttribute] {
	guard !controls.isEmpty else { return [] }
	if let environment = RenderEnvironment.current {
		return environment.controlAttributes(controls, element)
	}
	return controls.flatMap { binding in
		binding.id.map { routingAttributes(id: $0, events: binding.events) } ?? []
	}
}
