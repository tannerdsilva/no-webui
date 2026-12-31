// MARK: - Horizontal Alignment

/// how a stack's children line up across its horizontal axis.
public enum HorizontalAlignment: Sendable {
	case leading
	case center
	case trailing
	/// fill the stack's cross axis — a block child spans the column instead of
	/// shrink-wrapping to its content width. the `VStack` default.
	case stretch
	public var cssValue: String {
		switch self {
		case .leading:  return "flex-start"
		case .center:   return "center"
		case .trailing: return "flex-end"
		case .stretch:  return "stretch"
		}
	}
}
/// how a stack's children line up across its vertical axis.
public enum VerticalAlignment: Sendable {
	case top
	case center
	case bottom
	public var cssValue: String {
		switch self {
		case .top:    return "flex-start"
		case .center: return "center"
		case .bottom: return "flex-end"
		}
	}
}

// MARK: - Text
/// literal text, escaped on the way out; it frames no element of its own.
public struct Text: View {
	public let content: String
	public init(_ content: String) {
		self.content = content
	}

	/// the buffer route writes the escaped bytes straight in. text frames no
	/// element, so there is nothing for a buffer round trip to buy: escaping
	/// once beats materializing a string and re-scanning it. a modifier wrapping
	/// text still settles against the fragment it wrote.
	public func render(into buffer: inout HTMLBuffer) {
		buffer.appendEscaped(content)
	}
}

// MARK: - Div
/// a block container: an id, a class and the content it wraps.
public struct Div: ArenaBackedView {
	public let id: String?
	public let `class`: ClassName?
	public let content: ViewNode
	public init(
		id: String? = nil,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id
		self.class = `class`
		self.content = content()
	}

	/// a div named by a dom target: the id a fragment patch replaces is the one
	/// the target's declaration minted, so a patch and its region cannot drift.
	public init(
		id: some DOMTarget,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.idToken, class: `class`, content: content)
	}

	/// a div named by a declaration-site element id.
	public init(
		id: ElementID,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.domID, class: `class`, content: content)
	}

	public var viewNode: ViewNode {
		// the element layer builds the base bag in `id`, `class` order — the
		// order the prepending contribution slot used to produce — and a
		// modifier's contribution appends after that bag at `endOpenTag`.
		Element(.div, class: `class`, id: id) { content }.viewNode
	}
}

// MARK: - Span
/// an inline container for content that needs its own id, class or handlers.
public struct Span: ArenaBackedView {
	public let id: String?
	public let `class`: ClassName?
	public let content: ViewNode
	public init(
		id: String? = nil,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id
		self.class = `class`
		self.content = content()
	}

	/// a span named by a dom target.
	public init(
		id: some DOMTarget,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.idToken, class: `class`, content: content)
	}

	/// a span named by a declaration-site element id.
	public init(
		id: ElementID,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.domID, class: `class`, content: content)
	}

	public var viewNode: ViewNode {
		Element(.span, class: `class`, id: id) { content }.viewNode
	}
}

// MARK: - Button
//
// one non-generic shape for every button: a `ViewNode` label — escaped text
// from a title, or an `@ViewBuilder` body — and an optional inline action
// that settles ONE `ControlBinding` on the button's own element node.
//
// the binding routes under `routing`, else `id`, else `nil` so the render pass
// mints. nothing is minted at init time, and neither `routing` nor a binding
// id is written into the markup: `id:` is the DOM id, the binding only names
// the component. an id-less action outside a render pass therefore routes
// nowhere and logs the documented warning rather than inventing an id.
//
// `type` defaults differ on purpose: an interactive control (inits taking
// `action:`) defaults to `.button`, because a button that both runs a handler
// and submits the form it sits in fires twice. the action-free title form is
// the pre-5.0 spelling and keeps `.submit` — `Button("Save")` is
// `<button type="submit">Save</button>`, byte for byte.
/// a `<button>` with a type, a disabled state, an optional name and one routing or binding pair.
public struct Button: ArenaBackedView {
	public let id: String?
	public let `class`: ClassName?
	public let type: ButtonType
	public let disabled: Bool
	public let name: String?
	public let routing: ComponentID?
	public let label: ViewNode
	public let binding: ControlBinding?

	public enum ButtonType: String, Sendable {
		case submit = "submit"
		case button = "button"
		case reset = "reset"
	}

	/// the one stored shape: every public init settles into this.
	private init(
		id: String?,
		class: ClassName?,
		type: ButtonType,
		disabled: Bool,
		name: String?,
		routing: ComponentID?,
		label: ViewNode,
		binding: ControlBinding?
	) {
		self.id = id
		self.class = `class`
		self.type = type
		self.disabled = disabled
		self.name = name
		self.routing = routing
		self.label = label
		self.binding = binding
	}

	/// the binding an inline action settles: `routing` names the component,
	/// else the markup id does, else the render pass mints at render time.
	private static func settledBinding(
		_ routing: ComponentID?,
		_ id: String?,
		_ action: RefreshAction?
	) -> ControlBinding? {
		guard let action else { return nil }
		return ControlBinding(id: routing ?? id.map { ComponentID(seed: $0) }, event: .click, perform: action)
	}

	/// the binding an outcome handler settles: the same routing pair an action
	/// gets, with the handler's own answer instead of the `.refresh` wrap.
	private static func settledBinding(
		_ routing: ComponentID?,
		_ id: String?,
		outcome handler: @escaping OutcomeHandler
	) -> ControlBinding {
		ControlBinding(id: routing ?? id.map { ComponentID(seed: $0) }, event: .click, outcome: handler)
	}

	/// a builder label with an inline action.
	public init(
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		routing: ComponentID? = nil,
		action: @escaping RefreshAction,
		@ViewBuilder label: () -> ViewNode
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: routing,
			label: label(),
			binding: Self.settledBinding(routing, id, action)
		)
	}

	/// a title with an inline action.
	public init(
		_ title: String,
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		routing: ComponentID? = nil,
		action: @escaping RefreshAction
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: routing,
			label: .text(title),
			binding: Self.settledBinding(routing, id, action)
		)
	}

	/// a builder label whose handler answers with its own outcome.
	///
	/// the same routing pair as `action:` — `routing`, else the markup id, else
	/// the render pass's mint — with the handler's answer returned as-is, so a
	/// button can decline (`.unchanged`), fail (`.fail`) or navigate.
	public init(
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		routing: ComponentID? = nil,
		outcome: @escaping OutcomeHandler,
		@ViewBuilder label: () -> ViewNode
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: routing,
			label: label(),
			binding: Self.settledBinding(routing, id, outcome: outcome)
		)
	}

	/// a title whose handler answers with its own outcome.
	public init(
		_ title: String,
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		routing: ComponentID? = nil,
		outcome: @escaping OutcomeHandler
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: routing,
			label: .text(title),
			binding: Self.settledBinding(routing, id, outcome: outcome)
		)
	}

	/// a title with no action — the pre-5.0 submit spelling, unchanged.
	public init(
		_ title: String,
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .submit,
		disabled: Bool = false,
		name: String? = nil
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: nil,
			label: .text(title),
			binding: nil
		)
	}

	/// a builder label with no action.
	public init(
		id: String? = nil,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		@ViewBuilder label: () -> ViewNode
	) {
		self.init(
			id: id,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: nil,
			label: label(),
			binding: nil
		)
	}

	/// a title button with an inline action, named by a dom target: the routing
	/// pair falls back to the id this door writes, so a typed id and an unnamed
	/// action agree.
	public init(
		_ title: String,
		id: some DOMTarget,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		action: @escaping RefreshAction
	) {
		self.init(
			title,
			id: id.idToken,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: ComponentID(id),
			action: action
		)
	}

	/// the action-free submit spelling, named by a dom target.
	public init(
		_ title: String,
		id: some DOMTarget,
		class: ClassName? = nil,
		type: ButtonType = .submit,
		disabled: Bool = false,
		name: String? = nil
	) {
		self.init(title, id: id.idToken, class: `class`, type: type, disabled: disabled, name: name)
	}

	/// a title button with an inline action, named by a declaration-site element id.
	public init(
		_ title: String,
		id: ElementID,
		class: ClassName? = nil,
		type: ButtonType = .button,
		disabled: Bool = false,
		name: String? = nil,
		action: @escaping RefreshAction
	) {
		self.init(
			title,
			id: id.domID,
			class: `class`,
			type: type,
			disabled: disabled,
			name: name,
			routing: ComponentID(id.token),
			action: action
		)
	}

	/// the action-free submit spelling, named by a declaration-site element id.
	public init(
		_ title: String,
		id: ElementID,
		class: ClassName? = nil,
		type: ButtonType = .submit,
		disabled: Bool = false,
		name: String? = nil
	) {
		self.init(title, id: id.domID, class: `class`, type: type, disabled: disabled, name: name)
	}

	/// the emitted order is `id`, `class`, `name`, `type`, then the valueless
	/// `disabled` — the order the concatenated attribute text produced.
	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let `class` { bag.append(.class(`class`)) }
		if let name { bag.append(.name(name)) }
		bag.append(.type(type.rawValue))
		if disabled { bag.append(.flag(.disabled)) }
		return .element(tag: .button, attributes: bag, controls: binding.map { [$0] } ?? [], children: label)
	}
}

// MARK: - Link Target
/// where a link opens: the same tab, a new one, the parent frame or the top frame.
public enum LinkTarget: String, Sendable {
	case `self` = "_self"
	case blank = "_blank"
	case parent = "_parent"
	case top = "_top"
}

// MARK: - Link Rel
/// the `rel` tokens a link can carry, combined as an option set.
public struct LinkRel: OptionSet, Sendable {
	public let rawValue: Int
	public init(rawValue: Int) { self.rawValue = rawValue }

	public static let noopener   = LinkRel(rawValue: 1 << 0)
	public static let noreferrer = LinkRel(rawValue: 1 << 1)
	public static let nofollow   = LinkRel(rawValue: 1 << 2)
	public static let external   = LinkRel(rawValue: 1 << 3)
	public static let help       = LinkRel(rawValue: 1 << 4)
	public static let license    = LinkRel(rawValue: 1 << 5)
	public static let next       = LinkRel(rawValue: 1 << 6)
	public static let prev       = LinkRel(rawValue: 1 << 7)
	public static let search     = LinkRel(rawValue: 1 << 8)
	public static let tag        = LinkRel(rawValue: 1 << 9)

	public var htmlValue: String {
		var values: [String] = []
		if contains(.noopener)   { values.append("noopener") }
		if contains(.noreferrer) { values.append("noreferrer") }
		if contains(.nofollow)   { values.append("nofollow") }
		if contains(.external)   { values.append("external") }
		if contains(.help)       { values.append("help") }
		if contains(.license)    { values.append("license") }
		if contains(.next)       { values.append("next") }
		if contains(.prev)       { values.append("prev") }
		if contains(.search)     { values.append("search") }
		if contains(.tag)        { values.append("tag") }
		return values.joined(separator: " ")
	}
}

// MARK: - Link
/// an `<a>`: its text, its destination and the target and rel policy it opens under.
public struct Link: View {
	public let text: String
	public let href: String
	public let `class`: ClassName?
	public let target: LinkTarget?
	public let rel: LinkRel?
	public init(
		_ text: String,
		href: String,
		class: ClassName? = nil,
		target: LinkTarget? = nil,
		rel: LinkRel? = nil
	) {
		self.text = text
		self.href = href
		self.class = `class`
		self.target = target
		self.rel = rel
	}

	/// a link to a typed route: the href is derived from the value, so the
	/// pattern the router registers and the path the anchor emits cannot drift.
	public init(
		_ text: String,
		to route: some RoutePath,
		class: ClassName? = nil,
		target: LinkTarget? = nil,
		rel: LinkRel? = nil
	) {
		self.init(text, href: route.href, class: `class`, target: target, rel: rel)
	}

	/// a link to a readable in-page anchor: the href is the target's fragment.
	///
	/// the destination is spelled `#` + the slug, so it resolves as a fragment of
	/// the current page and never as a scheme of its own; it is then handed to the
	/// `href` door, which is where every destination this type emits is sanitized
	/// (a slug cannot escape the fragment, and a rejected href renders its text
	/// alone rather than an `<a>` with no destination).
	///
	/// the parameter is the ``AnchorScope`` protocol, not ``AnchorTarget``, so any
	/// scope a page declares — an enum case with a slug, a section key read from
	/// data — is a link destination without a second spelling of the slug.
	public init(
		_ label: String,
		to anchor: some AnchorScope,
		class: ClassName? = nil,
		target: LinkTarget? = nil,
		rel: LinkRel? = nil
	) {
		self.init(label, href: "#" + anchor.fragmentSlug, class: `class`, target: target, rel: rel)
	}

	public func render(into buffer: inout HTMLBuffer) {
		// a rejected href still renders the text alone, never an empty `<a>`;
		// `.href` sanitizes the already-sanitized value again (idempotent) and
		// escapes it at its own door.
		guard let safeHref = sanitizeURL(href) else {
			Text(text).render(into: &buffer)
			return
		}
		var bag: [ElementAttribute] = [.href(safeHref)]
		if let `class` { bag.append(.class(`class`)) }
		if let target { bag.append(.target(target.rawValue)) }
		if let rel { bag.append(.rel(rel.htmlValue)) }
		Element(.a, bag) { Text(text) }.render(into: &buffer)
	}
}

// MARK: - Heading Level
/// which rank a heading renders, h1 through h6.
public enum HeadingLevel: Int, Sendable {
	case h1 = 1, h2 = 2, h3 = 3, h4 = 4, h5 = 5, h6 = 6
}

/// the tag a heading level frames. private on purpose: the public surface
/// gains no `HeadingLevel.tag` property for a render detail.
private extension HeadingLevel {
	var elementTag: Tag {
		switch self {
		case .h1: return .h1
		case .h2: return .h2
		case .h3: return .h3
		case .h4: return .h4
		case .h5: return .h5
		case .h6: return .h6
		}
	}
}

// MARK: - Header Elements
/// a heading element at a chosen rank, with an optional class.
public struct Heading: View {
	public let level: HeadingLevel
	public let text: String
	public let `class`: ClassName?

	public init(_ text: String, level: HeadingLevel = .h1, class: ClassName? = nil) {
		self.text = text
		self.level = level
		self.class = `class`
	}

	public func render(into buffer: inout HTMLBuffer) {
		// the element layer builds the same `class`-only base bag, then `Text`
		// escapes the content at its own door.
		Element(level.elementTag, class: `class`) { Text(text) }.render(into: &buffer)
	}
}
/// a `<p>` of escaped text, with an optional class.
public struct Paragraph: View {
	public let text: String
	public let `class`: ClassName?

	public init(_ text: String, class: ClassName? = nil) {
		self.text = text
		self.class = `class`
	}

	public func render(into buffer: inout HTMLBuffer) {
		Element(.p, class: `class`) { Text(text) }.render(into: &buffer)
	}
}

// MARK: - Structural walks

extension ViewNode {
	/// the root-level parts of this node, each standing alone.
	///
	/// a group's root chain is its children; a single view is one part. the
	/// chain is copied once with each root's sibling link cut, so the parts
	/// share one array rather than one copy per part.
	var parts: [ViewNode] {
		guard let chunk else { return [] }
		let payload = chunk.snapshot()
		guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { return [] }
		var roots: [Int32] = []
		var index = payload.rootFirst
		while index >= 0 {
			roots.append(index)
			index = payload.nodes[Int(index)].next
		}
		guard roots.count > 1 else { return [self] }
		var nodes = payload.nodes
		for root in roots { nodes[Int(root)] = nodes[Int(root)].settingNext(ArenaNode.none) }
		return roots.map { ViewNode(chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: $0, rootLast: $0))) }
	}
}

// MARK: - List Elements

/// renders `content` as list items — one `<li>` per root part.
///
/// a block's parts are its expressions, so a three-expression block is three
/// items and a loop is one item per iteration. a single view — a `Group`, a
/// `ForEach` — is one part and therefore one item, which is the shape the
/// typed builder's group walk gave it.
@inline(__always)
private func listItems(_ content: ViewNode) -> ViewNode {
	ViewNode.group(content.parts.map { ViewNode.element(tag: .li, children: $0) })
}

/// a `<ul>` whose items are written through the element builder.
public struct UnorderedList: ArenaBackedView {
	public let content: ViewNode
	public let `class`: ClassName?

	public init(class: ClassName? = nil, @ViewBuilder items: () -> ViewNode) {
		self.class = `class`
		self.content = items()
	}

	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let `class` { bag.append(.class(`class`)) }
		return .element(tag: .ul, attributes: bag, children: listItems(content))
	}
}
/// an `<ol>` whose items are written through the element builder.
public struct OrderedList: ArenaBackedView {
	public let content: ViewNode
	public let `class`: ClassName?

	public init(class: ClassName? = nil, @ViewBuilder items: () -> ViewNode) {
		self.class = `class`
		self.content = items()
	}

	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let `class` { bag.append(.class(`class`)) }
		return .element(tag: .ol, attributes: bag, children: listItems(content))
	}
}

// MARK: - Inline elements

/// the `<small>` inline hint, for text set below the body size.
public struct Small: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .small, children: content) }
}

/// an inline `<code>` span for an identifier or a short snippet.
public struct InlineCode: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .code, children: content) }
}

/// a `<pre>` block that keeps its whitespace, for source or terminal output.
public struct Preformatted: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .pre, children: content) }
}

/// a `<strong>` span for text that carries importance.
public struct Strong: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .strong, children: content) }
}

/// an `<em>` span for text that carries stress emphasis.
public struct Emphasis: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .em, children: content) }
}

/// a `<blockquote>` for quoted content set apart from the flow.
public struct Blockquote: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .blockquote, children: content) }
}

/// an `<article>` region for content that stands on its own.
public struct Article: ArenaBackedView {
	public let content: ViewNode
	public init(_ text: String) { self.content = ViewNode.text(text) }
	public init(@ViewBuilder content: () -> ViewNode) { self.content = content() }
	public var viewNode: ViewNode { .element(tag: .article, children: content) }
}

/// a `<br>`, for a line break inside text that is one block.
public struct LineBreak: View {
	public init() {}
	public func render(into buffer: inout HTMLBuffer) { buffer.voidElement("br") }
}

/// the native `<details>` disclosure, headless.
///
/// zero css opinion: the caller owns the root bag (`attributes`) and the
/// `<summary>`'s bag (`summaryAttributes`), so a design system layers its
/// classes on top without a second `<details>` implementation.
///
/// root emit order is the contract a class-based disclosure depends on:
/// `attributes` in caller order, then `data-preserve-open` when
/// `preserveOpen`, then `open`. the order is observable, so it is fixed here
/// rather than left to a settling pass that appends.
public struct Details: ArenaBackedView {
	public let isOpen: Bool
	public let preserveOpen: Bool
	public let attributes: [ElementAttribute]
	public let summaryAttributes: [ElementAttribute]
	public let summary: ViewNode
	public let content: ViewNode
	public init(open: Bool = false,
				preserveOpen: Bool = false,
				attributes: [ElementAttribute] = [],
				summaryAttributes: [ElementAttribute] = [],
				@ViewBuilder summary: () -> ViewNode,
				@ViewBuilder content: () -> ViewNode) {
		self.isOpen = open
		self.preserveOpen = preserveOpen
		self.attributes = attributes
		self.summaryAttributes = summaryAttributes
		self.summary = summary()
		self.content = content()
	}
	public var viewNode: ViewNode {
		var root: [ElementAttribute] = attributes
		if preserveOpen { root.append(.behavior(Disclosure())) }
		if isOpen { root.append(.flag(.open)) }
		return .element(
			tag: .details,
			attributes: root,
			children: .group([
				.element(tag: .summary, attributes: summaryAttributes, children: summary),
				content,
			])
		)
	}
}
