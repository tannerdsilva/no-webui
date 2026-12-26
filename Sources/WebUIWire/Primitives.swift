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

// MARK: - Input Type
/// the `type` of an input control, as the closed set of values the framework emits.
public enum InputType: String, Sendable {
    case button
    case checkbox
    case color
    case date
    case datetimeLocal = "datetime-local"
    case email
    case file
    case hidden
    case image
    case month
    case number
    case password
    case radio
    case range
    case reset
    case search
    case submit
    case tel
    case text
    case time
    case url
    case week
}

// MARK: - Input
/// a single-line form control: type, name, value, placeholder and the validation attributes.
public struct Input: ArenaBackedView {
    public let id: String?
    public let name: String?
    public let placeholder: String
    public let type: InputType?
    public let value: String
    /// whether a checkbox/radio renders checked — the SSR state a two-way
    /// binding's `Toggle` reads back from.
    public let checked: Bool
    public let disabled: Bool
    public let required: Bool
    public let accept: String
    public let multiple: Bool
    public let attributes: [(String, String)]
    /// the change handler, when the caller passed one.
    ///
    /// one closure, deliberately: a tag carries one
    /// `data-component-id`/`data-event` pair, so two typed handlers on one
    /// element would register a binding nothing can route to.
    public let onChange: (@Sendable (String) -> Void)?
    public init(
        id: String? = nil,
        name: String? = nil,
        placeholder: String = "",
        type: InputType? = .text,
        value: String = "",
        checked: Bool = false,
        disabled: Bool = false,
        required: Bool = false,
        accept: String = "",
        multiple: Bool = false,
        attributes: [(String, String)] = [],
        onChange: (@Sendable (String) -> Void)? = nil
    ) {
        self.id = id
        self.name = name
        self.placeholder = placeholder
        self.type = type
        self.value = value
        self.checked = checked
        self.disabled = disabled
        self.required = required
        self.accept = accept
        self.multiple = multiple
        self.attributes = attributes
        self.onChange = onChange
    }

	/// an input named by a dom target — the id a patch replaces and an aria
	/// reference points at, beside the posted `name`.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		placeholder: String = "",
		type: InputType? = .text,
		value: String = "",
		checked: Bool = false,
		disabled: Bool = false,
		required: Bool = false,
		accept: String = "",
		multiple: Bool = false,
		attributes: [(String, String)] = [],
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			placeholder: placeholder,
			type: type,
			value: value,
			checked: checked,
			disabled: disabled,
			required: required,
			accept: accept,
			multiple: multiple,
			attributes: attributes,
			onChange: onChange
		)
	}

	/// an input named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		placeholder: String = "",
		type: InputType? = .text,
		value: String = "",
		checked: Bool = false,
		disabled: Bool = false,
		required: Bool = false,
		accept: String = "",
		multiple: Bool = false,
		attributes: [(String, String)] = [],
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			placeholder: placeholder,
			type: type,
			value: value,
			checked: checked,
			disabled: disabled,
			required: required,
			accept: accept,
			multiple: multiple,
			attributes: attributes,
			onChange: onChange
		)
	}

	/// a control for a typed form field.
	///
	/// the `id` is the field's minted `idToken` and the `name` is the field's own
	/// `wireName`, so a `Label(for: field)` and this control pair on the one
	/// identity the declaration minted while the browser still posts the readable
	/// name. the `type` is the kind its value type declares, so the control a page
	/// renders and the decode its handler reads name the same field. `accept` is
	/// the mime vocabulary a file field advertises, joined into the one `accept`
	/// attribute.
	///
	/// `type` overrides the kind the field declares — the element's own
	/// ``InputType`` (a superset of ``InputKind``: it can say `radio`, `range`,
	/// `submit`, which a value type cannot). `nil` is "derive from the field",
	/// so this door has no spelling for "emit no `type` attribute": a control
	/// with no type posts as text, and a typed field always knows its kind.
	///
	/// a `.textarea` kind is the one field kind with no `<input type>` spelling —
	/// it is an element, not an input — so a multi-line field renders here as its
	/// text entry and belongs to ``TextArea`` instead.
	public init<V: FormFieldValue>(
		_ field: FormField<V>,
		placeholder: String? = nil,
		value: String? = nil,
		required: Bool = false,
		accept: [MIMEType] = [],
		type: InputType? = nil
	) {
		self.init(
			id: field.idToken,
			name: field.wireName,
			placeholder: placeholder ?? "",
			type: type ?? Self.elementType(for: field.inputKind),
			value: value ?? "",
			required: required,
			accept: accept.map { $0.rawValue }.joined(separator: ",")
		)
	}

	/// the `<input type>` a form-field kind renders as.
	private static func elementType(for kind: InputKind) -> InputType {
		InputType(rawValue: kind.rawValue) ?? .text
	}

    /// the caller's closure as the one binding this element carries: it routes
    /// under the input's own `id` (the pass mints when there is none) and
    /// answers `.refresh`, so the page re-renders after the body ran.
    private var changeBinding: ControlBinding? {
        onChange.map { action in
            ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .change, outcome: { event in
                action(event.value ?? "")
                return .refresh
            })
        }
    }

    /// the emitted order is `id`, `name`, `type`, `placeholder`, `value`,
    /// `disabled`, `required`, `accept`, `multiple`, then the arbitrary pairs.
    public var viewNode: ViewNode {
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        if let type { bag.append(.type(type.rawValue)) }
        if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
        if !value.isEmpty { bag.append(.value(value)) }
        if checked { bag.append(.flag(.checked)) }
        if disabled { bag.append(.flag(.disabled)) }
        if required { bag.append(.flag(.required)) }
        // a file input's picker filters by `accept` and `multiple` lets the
        // browser send several files under one field.
        if !accept.isEmpty { bag.append(.accept(accept)) }
        if multiple { bag.append(.flag(.multiple)) }
        // the arbitrary pairs go through `.custom`, the audited door: a bad
        // key traps instead of shipping, and a duplicate folds first-wins.
        for (key, value) in attributes { bag.append(.custom(name: key, value: value)) }
        return VoidElement(.input, bag, control: changeBinding).viewNode
    }
}

// MARK: - Image
/// an `<img>` with its source, alt text and a loading and decoding strategy.
public struct Image: View {
    public let src: String
    public let alt: String
    public let `class`: ClassName?
    public let loading: ImageLoading?
    public let decoding: ImageDecoding?
    public enum ImageLoading: String, Sendable {
        case eager = "eager"
        case lazy = "lazy"
    }
    public enum ImageDecoding: String, Sendable {
        case sync = "sync"
        case async = "async"
        case auto = "auto"
    }
    public init(
        src: String,
        alt: String,
        class: ClassName? = nil,
        loading: ImageLoading? = nil,
        decoding: ImageDecoding? = nil
    ) {
        self.src = src
        self.alt = alt
        self.class = `class`
        self.loading = loading
        self.decoding = decoding
    }

    public func render(into buffer: inout HTMLBuffer) {
        guard let safeSrc = sanitizeURL(src) else {
            buffer.voidElement("img", " alt=\"\(htmlEscape(alt))\"")
            return
        }
        var attributeText = " src=\"\(htmlEscape(safeSrc))\" alt=\"\(htmlEscape(alt))\""
        if let `class` { attributeText += " class=\"\(htmlEscape(`class`.value))\"" }
        if let loading { attributeText += " loading=\"\(loading.rawValue)\"" }
        if let decoding { attributeText += " decoding=\"\(decoding.rawValue)\"" }
        buffer.voidElement("img", attributeText)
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

// MARK: - Table Elements
/// a simple table from header labels and rows of views, for tabular data that needs no routing.
///
/// a cell is a ``ViewNode``: the builder's own product, so a row costs no
/// existential box per cell. the `[[any View]]` door stays for the call sites
/// that still hold erased views (deprecated in `T33`); it maps each cell to the
/// node it would have bridged to, which renders the same bytes.
public struct Table: View {
    public let headers: [String]
    public let rows: [[ViewNode]]
    public let `class`: ClassName?
    /// rows of views the caller already erased — each cell becomes its node.
    public init(headers: [String], rows: [[any View]], class: ClassName? = nil) {
        self.headers = headers
        self.rows = rows.map { $0.map { $0.viewNode } }
        self.class = `class`
    }

    /// rows the builder already produced.
    public init(headers: [String], rows: [[ViewNode]], class: ClassName? = nil) {
        self.headers = headers
        self.rows = rows
        self.class = `class`
    }

    public func render(into buffer: inout HTMLBuffer) {
        var attributeText = ""
        if let `class` { attributeText += " class=\"\(htmlEscape(`class`.value))\"" }
        buffer.beginElement("table", attributeText)
        buffer.endOpenTag()

        if !headers.isEmpty {
            buffer.beginElement("thead")
            buffer.endOpenTag()
            buffer.beginElement("tr")
            buffer.endOpenTag()
            for h in headers {
                buffer.beginElement("th")
                buffer.endOpenTag()
                buffer.appendEscaped(h)
                buffer.endElement()
            }
            buffer.endElement()
            buffer.endElement()
        }

        buffer.beginElement("tbody")
        buffer.endOpenTag()
        for row in rows {
            buffer.beginElement("tr")
            buffer.endOpenTag()
            for cell in row {
                buffer.beginElement("td")
                buffer.endOpenTag()
                cell.render(into: &buffer)
                buffer.endElement()
            }
            buffer.endElement()
        }
        buffer.endElement()
        buffer.endElement()
    }
}

// MARK: - Select Option
/// one option of a `Select`: the value it posts and the label it shows.
public struct SelectOption: Sendable {
    public let value: String
    public let label: String
    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

// MARK: - Form Elements
/// a `<label>` bound to a control's id, so a click on the text reaches the field.
public struct Label: View {
    public let text: String
    public let `for`: String?
    public let `class`: ClassName?
    /// a leading glyph (the `Label(_:systemImage:)` door renders its icon here).
    /// nil keeps the 8.x byte-identical `<label>` shape.
    public let leading: ViewNode?

    /// the seam every typed `for:` door forwards into: the reference is already resolved.
    init(_ text: String, renderedFor: String?, class: ClassName?) {
        self.text = text
        self.for = renderedFor
        self.class = `class`
        self.leading = nil
    }

    /// a label bound to a dom target's element: `for` is the id the target
	/// renders, so the text a reader clicks and the control that takes the focus
	/// name one identity instead of two strings.
	public init(_ text: String, for target: some DOMTarget, class: ClassName? = nil) {
		self.init(text, renderedFor: target.idToken, class: `class`)
	}

	/// a label bound to a declaration-site element id.
	public init(_ text: String, for local: ElementID, class: ClassName? = nil) {
		self.init(text, renderedFor: local.domID, class: `class`)
	}

	/// a label bound to a typed form field's control: `for` is the field's own
	/// minted `idToken` — the id `Input(field)` writes on the control — while the
	/// control still posts the field's readable `wireName`, so the text a reader
	/// clicks and the input that receives the focus cannot name different fields.
	public init<V: FormFieldValue>(_ text: String, for field: FormField<V>, class: ClassName? = nil) {
		self.init(text, renderedFor: field.idToken, class: `class`)
	}

	/// a label with no control reference — a group heading or a standalone
	/// caption. no `for` attribute is emitted, so the bytes stay
	/// `<label>text</label>`; this is the door the retired string-target
	/// initializer was the only one to reach.
	public init(_ text: String, class: ClassName? = nil) {
		self.init(text, renderedFor: nil, class: `class`)
	}

	/// a label with a leading view — the shape `Label("Save", systemImage: .check)`
	/// settles into. `for` is ignored: an icon label is not a form label.
	public init(_ text: String, leading: ViewNode, class: ClassName? = nil) {
        self.text = text
        self.for = nil
        self.class = `class`
        self.leading = leading
    }

    public func render(into buffer: inout HTMLBuffer) {
        if let leading {
            // the swiftui shape: glyph then title, inside one inline span.
            // no class is invented — the sheet declares no `.label` token, so
            // the span borrows its context's typography.
            Element(.span, `class`.map { [.class($0)] } ?? []) {
                Group {
                    leading
                    Text(text)
                }
            }.render(into: &buffer)
            return
        }
        // `for` then `class` — the emitted order, each conditional.
        var bag: [ElementAttribute] = []
        if let forVal = `for` { bag.append(.for(forVal)) }
        if let `class` { bag.append(.class(`class`)) }
        Element(.label, bag) { Text(text) }.render(into: &buffer)
    }
}

// MARK: - LabeledField

/// a label and the control it names, minted as one pair.
///
/// the pair's point is that the caller spells no id: the label's `for=` and the
/// control's `id=` are the same value, and this type is the one place it is
/// decided. the `content` door hands the minted ``ElementID`` to the control the
/// caller writes; the field door pairs a typed field's own declaration-site
/// identity with the control that posts it.
///
/// by default the pair is wrapped in a `div class="field"` — the sheet's
/// stacked label-over-control column (`display: flex; flex-direction: column;
/// gap`) — so a labeled field lays out without the caller adding a wrapper.
/// `stacked: false` renders the flat shape the type shipped before the
/// wrapper: the label and the control as siblings, nothing between them.
///
/// `class:` names the wrapper's own class list, so a field that needs a layout
/// or state class takes it here instead of a manual `Div { LabeledField(…) }`
/// wrapper; it lands after the `.field` literal (`class="field row"`). a flat
/// pair has no `.field` wrapper, so a `class:` there wraps the siblings in a
/// bare `div` carrying only that class.
public struct LabeledField: ArenaBackedView {
	/// the visible label text.
	public let label: String
	/// the label's own class, when the caller set one.
	public let labelClass: ClassName?
	/// the wrapper's own class, when the caller set one.
	public let `class`: ClassName?
	/// the `for=` reference the label carries — the identity the pair shares.
	public let labelTarget: ElementAttribute
	/// the control the label names.
	public let content: ViewNode
	/// whether the label sits above the control inside the `.field` wrapper.
	public let stacked: Bool

	/// pair a label with a control, minting one element id for both halves.
	///
	/// `file`, `line` and `column` default to the caller's own position, so two
	/// declarations in one file mint two ids rather than sharing one.
	public init(
		_ label: String,
		labelClass: ClassName? = nil,
		class: ClassName? = nil,
		stacked: Bool = true,
		file: StaticString = #fileID,
		line: UInt = #line,
		column: UInt = #column,
		@ViewBuilder content: (ElementID) -> ViewNode
	) {
		let id = ElementID(file: file, line: line, column: column)
		self.label = label
		self.labelClass = labelClass
		self.class = `class`
		self.stacked = stacked
		self.labelTarget = .for(id)
		self.content = content(id)
	}

	/// pair a label with a typed form field's control.
	///
	/// the field already carries its declaration-site identity, so the label takes
	/// its `for=` from it and `content` writes the control that emits the same id.
	public init<V: FormFieldValue>(
		_ label: String,
		field: FormField<V>,
		labelClass: ClassName? = nil,
		class: ClassName? = nil,
		stacked: Bool = true,
		@ViewBuilder content: () -> ViewNode
	) {
		self.label = label
		self.labelClass = labelClass
		self.class = `class`
		self.stacked = stacked
		self.labelTarget = .for(field)
		self.content = content()
	}

	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = [labelTarget]
		if let labelClass { bag.append(.class(labelClass)) }
		let labelNode = ViewNode.element(tag: .label, attributes: bag, children: .text(label))
		let pair = ViewNode.group([labelNode, content])
		guard stacked else {
			// a flat pair has no `.field` wrapper to carry the class, so a
			// caller's class still gets an element to land on rather than
			// being dropped.
			guard let `class` else { return pair }
			return ViewNode.element(tag: .div, attributes: [.class(`class`)], children: pair)
		}
		var wrapper: [ElementAttribute] = [.staticClass("field")]
		if let `class` { wrapper.append(.class(`class`)) }
		return ViewNode.element(tag: .div, attributes: wrapper, children: pair)
	}
}

/// a multi-line text field with rows, a placeholder and an optional input handler.
public struct TextArea: ArenaBackedView {
	public let id: String?
	public let name: String?
	public let placeholder: String
	public let value: String
	public let rows: Int
	public let `class`: ClassName?
	/// the input handler, when the caller passed one. one closure, deliberately
	/// — a tag carries one `data-component-id`/`data-event` pair.
	public let onInput: (@Sendable (String) -> Void)?
	/// the client event the binding listens for; `.input` by default.
	public let event: HTMLEvent

	public init(
		id: String? = nil,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.id = id
		self.name = name
		self.placeholder = placeholder
		self.value = value
		self.rows = rows
		self.class = `class`
		self.event = event
		self.onInput = onInput
	}

	/// a textarea named by a dom target.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			placeholder: placeholder,
			value: value,
			rows: rows,
			class: `class`,
			event: event,
			onInput: onInput
		)
	}

	/// a textarea named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			placeholder: placeholder,
			value: value,
			rows: rows,
			class: `class`,
			event: event,
			onInput: onInput
		)
	}

	/// the caller's closure as the one binding this element carries.
	private var inputBinding: ControlBinding? {
		onInput.map { action in
			ControlBinding(id: id.map { ComponentID(seed: $0) }, event: event, outcome: { event in
				action(event.value ?? "")
				return .refresh
			})
		}
	}

    /// `id`, `name`, `rows`, `placeholder` (when non-empty), `class` — then the
    /// value as the element's text, never as a `.value` attribute.
    public var viewNode: ViewNode {
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        bag.append(.rows(rows))
        if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
        if let `class` { bag.append(.class(`class`)) }
        return Element(.textarea, bag, control: inputBinding) { Text(value) }.viewNode
    }
}
/// a `<select>` over a fixed option list, with one selected value and an optional change handler.
public struct Select: ArenaBackedView {
    public let id: String?
    public let name: String?
    public let options: [SelectOption]
    public let selected: String?
    public let `class`: ClassName?
    /// the accessible name, when the caller passed one: `aria-label="…"`.
    public let ariaLabel: String?
    public let noRestore: Bool
    /// the change handler, when the caller passed one. one closure, deliberately
    /// — a tag carries one `data-component-id`/`data-event` pair.
    public let onChange: (@Sendable (String) -> Void)?

    public init(
        id: String? = nil,
        name: String? = nil,
        options: [SelectOption],
        selected: String? = nil,
        class: ClassName? = nil,
        ariaLabel: String? = nil,
        noRestore: Bool = false,
        onChange: (@Sendable (String) -> Void)? = nil
    ) {
        self.id = id
        self.name = name
        self.options = options
        self.selected = selected
        self.class = `class`
        self.ariaLabel = ariaLabel
        self.noRestore = noRestore
        self.onChange = onChange
    }

	/// a select for a typed form field.
	///
	/// the mirror of `Input(field:)`: the `id` is the field's minted `idToken`
	/// and the `name` is the field's own `wireName`, so a `LabeledField(_:field:)`
	/// or `Label(for: field)` and this control pair on the one identity the
	/// declaration minted while the browser still posts the readable name.
	public init<V: FormFieldValue>(
		field: FormField<V>,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: field.idToken,
			name: field.wireName,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// a select named by a dom target.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// a select named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// `data-no-restore`, the same behaviour `noRestore()` emits (BehaviorModifiers.swift:188-193).
	public consuming func noRestore(_ active: Bool = true) -> Select {
		let select = self
		_ = consume self
		guard active else { return select }
		return Select(
			id: select.id,
			name: select.name,
			options: select.options,
			selected: select.selected,
			class: select.class,
			ariaLabel: select.ariaLabel,
			noRestore: true,
			onChange: select.onChange
		)
	}

    /// the caller's closure as the one binding this element carries.
    private var changeBinding: ControlBinding? {
        onChange.map { action in
            ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .change, outcome: { event in
                action(event.value ?? "")
                return .refresh
            })
        }
    }

    public var viewNode: ViewNode {
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        if let ariaLabel { bag.append(.aria([.label(ariaLabel)])) }
        if noRestore { bag.append(.behavior(NoRestore())) }
        if let `class` { bag.append(.class(`class`)) }
        return Element(.select, bag, control: changeBinding) {
            for option in options {
                let optionBag: [ElementAttribute] = option.value == selected
                    ? [.value(option.value), .flag(.selected)]
                    : [.value(option.value)]
                Element(.option, optionBag) { Text(option.label) }
            }
        }.viewNode
    }
}

// MARK: - ForEach
//
// the builder closure is non-escaping and non-`@Sendable`: it runs once per
// element at init, synchronously, on the caller's isolation. a `View` is
// `Sendable`, but the closure never becomes part of the view — only the built
// `ViewNode` does — so a loop written inside an `actor` may read actor-isolated
// state:
//
//     actor Store {
//         var rows: [Row] = []
//         func row(_ row: Row) -> ViewNode { /* reads self */ ... }
//         func list() -> ForEach {
//             ForEach(self.rows) { self.row($0) }   // same isolation: compiles
//         }
//     }
//
// this inverted the pre-5.0 guidance, which required hoisting the data out of
// the actor (or spelling the loop inside a `Group`) because an escaping
// `@Sendable` closure could not touch isolated state.
/// repeats one view per element of `data`.
///
/// `data` is any ``Sequence`` — an array, a `Range`, a dictionary, a slice, an
/// `enumerated()` pair — so `ForEach` is not a collection and carries no
/// element type: the closure runs at init and the view is the node it built.
///
/// `content` is one ``ViewBuilder`` body per element, so a row may hold
/// several views, an `if`/`else` with different element types, or a nested
/// loop; every element still contributes exactly one node, in sequence order,
/// and the whole loop is one flat group — no array of views, no existential
/// box, no wrapper node per row.
///
/// an empty sequence is `.empty`, exactly like an empty block: the two arity
/// probes take one branch — a component's "did the caller supply children"
/// question is about bytes, not about whether the caller wrote a loop
/// (pinned by `APISurfaceTests.emptyBlockArityPin`).
public struct ForEach: ArenaBackedView {
	/// the loop as one node: one part per element, in data order.
	public let viewNode: ViewNode

	/// builds `content` once per element, now, in the caller's isolation, each
	/// row under its own index scope.
	public init<S: Sequence>(_ data: S, @ViewBuilder content: (S.Element) -> ViewNode) {
		var rows: [ViewNode] = []
		rows.reserveCapacity(data.underestimatedCount)
		for (index, element) in data.enumerated() {
			rows.append(content(element).idScope(UInt64(index)))
		}
		self.viewNode = .group(rows)
	}
}

// MARK: - Group
/// a container that frames nothing: its node is its children's node, so nesting costs no depth.
public struct Group: ArenaBackedView {
    public let content: ViewNode
    public init(@ViewBuilder content: () -> ViewNode) {
        self.content = content()
    }

    /// a group frames nothing: its node is its content's node, so nesting a
    /// group costs no depth and keeps the payloads its content carries.
    public var viewNode: ViewNode { content }
}

// MARK: - FormMethod

/// the `method` attribute of a ``Form``.
///
/// `dialog` is html's third value: it closes the nearest `<dialog>` and fires no
/// request, which is why it is not simply a spelling of get or post.
public enum FormMethod: String, Sendable, CaseIterable {
    case get
    case post
    case dialog
}

// MARK: - Form
/// a `<form>` with its action, method and encoding, plus the submission wiring a handler needs.
public struct Form: ArenaBackedView {
    public let action: String
    /// the emitted `method`, when non-nil. the default is `.post`, which is
    /// what the framework's own `WebUIServer` does *not* answer — see the
    /// render-time diagnostic in `render(into:)`. pass `method: nil` to omit
    /// the attribute entirely (the browser then uses its GET default).
    public let method: FormMethod?
    /// the emitted `enctype`, when non-empty. a form with a file input should
    /// set `enctype: "multipart/form-data"` so the browser's native submit
    /// sends a multipart body the server can parse (plan w3.3).
    public let enctype: String
    public let id: String?
    public let `class`: ClassName?
    public let csrfToken: String?
    public let content: ViewNode
    /// the submit handler, when the caller passed one. one closure,
    /// deliberately — a tag carries one `data-component-id`/`data-event` pair,
    /// so a second typed handler here could never route.
    public let onSubmit: (@Sendable (FormValues) -> Void)?
    /// the verbatim attribute text when the caller passed a raw string.
    ///
    /// the typed initializer leaves this nil. the raw initializer needs
    /// byte-for-byte fidelity — an attribute-escaping test pins a hostile method
    /// string — and an enum with three named cases cannot carry an arbitrary
    /// value, so the raw spelling is kept beside it rather than mapped onto it.
    private let rawMethod: String?

    public init(
        action: String = "",
        method: FormMethod? = .post,
        enctype: String = "",
        id: String? = nil,
        class: ClassName? = nil,
        csrfToken: String? = nil,
        onSubmit: (@Sendable (FormValues) -> Void)? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.action = action
        self.method = method
        self.enctype = enctype
        self.rawMethod = nil
        self.id = id
        self.class = `class`
        self.csrfToken = csrfToken
        self.onSubmit = onSubmit
        self.content = content()
    }

    /// the raw-string spelling, kept so a 1.x call site emits exactly what it
    /// always did.
    public init(
        action: String = "",
        method: String,
        enctype: String = "",
        id: String? = nil,
        class: ClassName? = nil,
        csrfToken: String? = nil,
        onSubmit: (@Sendable (FormValues) -> Void)? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.action = action
        self.method = FormMethod(rawValue: method) ?? .post
        self.enctype = enctype
        self.rawMethod = method
        self.id = id
        self.class = `class`
        self.csrfToken = csrfToken
        self.onSubmit = onSubmit
        self.content = content()
    }

	/// a form named by a dom target: the id a patch replaces is the one its
	/// declaration minted.
	public init(
		action: String = "",
		method: FormMethod? = .post,
		enctype: String = "",
		id: some DOMTarget,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: action,
			method: method,
			enctype: enctype,
			id: id.idToken,
			class: `class`,
			csrfToken: csrfToken,
			onSubmit: onSubmit,
			content: content
		)
	}

	/// a form named by a declaration-site element id.
	public init(
		action: String = "",
		method: FormMethod? = .post,
		enctype: String = "",
		id: ElementID,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: action,
			method: method,
			enctype: enctype,
			id: id.domID,
			class: `class`,
			csrfToken: csrfToken,
			onSubmit: onSubmit,
			content: content
		)
	}

	/// a form that posts to a typed route, under a typed encoding.
	///
	/// `action` is the route's own ``RoutePath/href`` and `enctype` is the
	/// encoding's mime spelling, so the path a form posts to and the pattern the
	/// router registers cannot drift — and a form cannot post a body encoding the
	/// server was never told to parse.
	///
	/// the default encoding is `urlencoded`, so this door always emits
	/// `enctype`; the string door emits it only when asked. the two are
	/// byte-identical once the string door is given the same enctype (pinned by
	/// `TypedPrimitivesTests`).
	public init(
		to route: some RoutePath,
		method: FormMethod = .post,
		encoding: FormEncoding = .urlencoded,
		csrfToken: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: route.href,
			method: method,
			enctype: encoding.rawValue,
			csrfToken: csrfToken,
			content: content
		)
	}

    /// the exact `method` attribute value this form emits, or nil when the
    /// attribute should be omitted entirely.
    private var emittedMethod: String? { rawMethod ?? method?.rawValue }

    /// the caller's closure as the one binding this element carries: the
    /// submitted field set reaches it as ``FormValues``, and the page
    /// re-renders after the body ran.
    private var submitBinding: ControlBinding? {
        onSubmit.map { action in
            ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .submit, outcome: { event in
                action(event.formValues)
                return .refresh
            })
        }
    }

    public var viewNode: ViewNode {
        // the framework's own default is the one its own server refuses: a POST
        // form with no render context has nothing to intercept its submit, so the
        // browser sends a real POST and `WebUIServer` answers 405 with no
        // explanation anywhere. say so once, where the welder can act on it.
        //
        // the leaf cannot see a render pass, so it asks the environment; the
        // installed hook decides whether a pass is in force and owns the text.
        if let m = emittedMethod, m.lowercased() == "post" {
            RenderEnvironment.current?.formWithoutRenderPass()
        }
        // the emitted order is `id`, `class`, `action`, `method`, `enctype`.
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let `class` { bag.append(.class(`class`)) }
        let safeAction = sanitizeURL(action) ?? ""
        if !safeAction.isEmpty {
            bag.append(.custom(name: "action", value: safeAction))
        }
        if let m = emittedMethod {
            bag.append(.custom(name: "method", value: m))
        }
        if !enctype.isEmpty { bag.append(.custom(name: "enctype", value: enctype)) }
        // the csrf field leads the content, exactly as the explicit void
        // element did before the form was a single arena node.
        var children: [ViewNode] = []
        if let token = csrfToken {
            children.append(.element(tag: .input, attributes: [.type("hidden"), .name("_csrf"), .value(token)]))
        }
        children.append(content)
        return .element(tag: .form, attributes: bag, controls: submitBinding.map { [$0] } ?? [], children: .group(children))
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
