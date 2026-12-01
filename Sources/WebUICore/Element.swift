import Logging
import WebUISharedCore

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
// produces (`wireControls` owns those rules for all three doors).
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
		@ElementBuilder content: () -> ViewNode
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
		@ElementBuilder content: () -> ViewNode = { .empty }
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

/// one control binding resolved to the id it routes under at render time.
package struct WiredControl {
	/// the component id the routing pair names.
	package let id: ComponentID
	/// the event the routing pair listens for.
	package let event: HTMLEvent

	/// the pair as typed entries, folded in as `incoming` so the control's id
	/// replaces a caller-supplied duplicate instead of doubling it.
	package var elementAttributes: [ElementAttribute] {
		[
			.custom(name: "data-component-id", value: id.value),
			.custom(name: "data-event", value: event.rawValue),
		]
	}

	/// the pair as parsed attributes — the arena's fold input.
	package var parsedAttributes: [ParsedAttr] { elementAttributes.flatMap { $0.parsed() } }

	/// the pair as one attribute string, escaped, with no leading space:
	/// `addAttribute` owns the separator it joins with.
	package var attributeText: String {
		"data-component-id=\"\(htmlEscape(id.value))\" data-event=\"\(htmlEscape(event.rawValue))\""
	}
}

/// the one logger for a binding that cannot route.
private let controlLogger = Logger(label: "webui.control")

/// resolve `controls` against the render pass in force.
///
/// an explicit id is a property of the control: its pair ships on every
/// render, inside a pass or not, because the page-build registration persists
/// in the router — the same contract `controlAttributes(id:event:outcome:)`
/// keeps, and what lets a fragment re-rendered from inside a handler keep
/// routing to the handler it was built with.
///
/// an unnamed binding has no id of its own. inside a pass it mints one through
/// the router; outside one there is nothing to name it and nothing to register
/// it, so it contributes no attributes and logs one warning naming the element
/// — never a crash, and never an id the router does not know.
///
/// `element` is the tag the warning names; the raw-render arm passes the shape
/// it wraps, since it has no tag of its own.
package func wireControls(_ controls: [ControlBinding], on element: String) -> [WiredControl] {
	guard !controls.isEmpty else { return [] }
	// a tag can carry one routing pair, so a second binding on it registers a
	// handler the client can never reach. name the element once rather than
	// letting a modifier plus a control's own closure fail silently.
	if controls.count > 1 {
		RenderDiagnostics.warnOnce(
			"multiple-controls-on-\(element)",
			"\(element) carries \(controls.count) control bindings; a tag has one data-component-id/data-event pair, so only the first routes. attach the second to a nested element."
		)
	}
	var pass = RenderContext.current
	var wired: [WiredControl] = []
	wired.reserveCapacity(controls.count)
	for binding in controls {
		let id: ComponentID
		if let explicit = binding.id {
			id = explicit
		} else if var minting = pass {
			id = minting.nextComponentID()
			pass = minting
		} else {
			controlLogger.warning(
				"\(element) carries a ControlBinding with no id outside a RenderContext, so it cannot route. give the binding an id, or render inside RenderContext.$current.withValue(...)."
			)
			continue
		}
		if var registering = pass {
			registering.register(outcome: binding.handler, for: id)
			pass = registering
		}
		wired.append(WiredControl(id: id, event: binding.event))
	}
	return wired
}
