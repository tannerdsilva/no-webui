// MARK: - Horizontal Alignment
public enum HorizontalAlignment: Sendable {
    case leading
    case center
    case trailing
    public var cssValue: String {
        switch self {
        case .leading:  return "flex-start"
        case .center:   return "center"
        case .trailing: return "flex-end"
        }
    }
}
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
public struct Div<Content: View>: View {
    public let id: String?
    public let `class`: ClassName?
    public let content: Content
    public init(
        id: String? = nil,
        class: ClassName? = nil,
        @ElementBuilder content: () -> Content
    ) {
        self.id = id
        self.class = `class`
        self.content = content()
    }

    public func render(into buffer: inout HTMLBuffer) {
        // the element layer builds the base bag in `id`, `class` order — the
        // order the prepending contribution slot used to produce — and a
        // modifier's contribution appends after that bag at `endOpenTag`.
        Element(.div, class: `class`, id: id) { content }.render(into: &buffer)
    }
}

// MARK: - Span
public struct Span<Content: View>: View {
    public let id: String?
    public let `class`: ClassName?
    public let content: Content
    public init(
        id: String? = nil,
        class: ClassName? = nil,
        @ElementBuilder content: () -> Content
    ) {
        self.id = id
        self.class = `class`
        self.content = content()
    }

    public func render(into buffer: inout HTMLBuffer) {
        Element(.span, class: `class`, id: id) { content }.render(into: &buffer)
    }
}

// MARK: - Button
public struct Button: View {
    public let label: String
    public let id: String?
    public let `class`: ClassName?
    public let type: ButtonType
    public let disabled: Bool
    public let name: String?
    public enum ButtonType: String, Sendable {
        case submit = "submit"
        case button = "button"
        case reset = "reset"
    }
    public init(
        _ label: String,
        id: String? = nil,
        class: ClassName? = nil,
        type: ButtonType = .submit,
        disabled: Bool = false,
        name: String? = nil
    ) {
        self.label = label
        self.id = id
        self.class = `class`
        self.type = type
        self.disabled = disabled
        self.name = name
    }

    public func render(into buffer: inout HTMLBuffer) {
        // the emitted order is `id`, `class`, `name`, `type`, then the valueless
        // `disabled` — the order the concatenated attribute text produced.
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let `class` { bag.append(.class(`class`)) }
        if let name { bag.append(.name(name)) }
        bag.append(.type(type.rawValue))
        if disabled { bag.append(.flag(.disabled)) }
        Element(.button, bag) { Text(label) }.render(into: &buffer)
    }
}

// MARK: - Input Type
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
public struct Input: View {
    public let id: String?
    public let name: String?
    public let placeholder: String
    public let type: InputType?
    public let value: String
    public let disabled: Bool
    public let required: Bool
    public let accept: String
    public let multiple: Bool
    public let attributes: [(String, String)]
    public init(
        id: String? = nil,
        name: String? = nil,
        placeholder: String = "",
        type: InputType? = .text,
        value: String = "",
        disabled: Bool = false,
        required: Bool = false,
        accept: String = "",
        multiple: Bool = false,
        attributes: [(String, String)] = []
    ) {
        self.id = id
        self.name = name
        self.placeholder = placeholder
        self.type = type
        self.value = value
        self.disabled = disabled
        self.required = required
        self.accept = accept
        self.multiple = multiple
        self.attributes = attributes
    }

    public func render(into buffer: inout HTMLBuffer) {
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        if let type { bag.append(.type(type.rawValue)) }
        if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
        if !value.isEmpty { bag.append(.value(value)) }
        if disabled { bag.append(.flag(.disabled)) }
        if required { bag.append(.flag(.required)) }
        // a file input's picker filters by `accept` and `multiple` lets the
        // browser send several files under one field.
        if !accept.isEmpty { bag.append(.accept(accept)) }
        if multiple { bag.append(.flag(.multiple)) }
        // the arbitrary pairs go through `.custom`, the audited door: a bad
        // key traps instead of shipping, and a duplicate folds first-wins.
        for (key, value) in attributes { bag.append(.custom(name: key, value: value)) }
        VoidElement(.input, bag).render(into: &buffer)
    }
}

// MARK: - Image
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
public enum LinkTarget: String, Sendable {
    case `self` = "_self"
    case blank = "_blank"
    case parent = "_parent"
    case top = "_top"
}

// MARK: - Link Rel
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

/// renders one child as a list item.
@inline(__always)
private func renderListItem(_ node: ViewNode, into buffer: inout HTMLBuffer) {
    buffer.beginElement("li")
    buffer.endOpenTag()
    node.render(into: &buffer)
    buffer.endElement()
}

/// renders `content` as list items — one `<li>` per root part.
///
/// a block's parts are its expressions, so a three-expression block is three
/// items and a loop is one item per iteration. a single view — a `Group`, a
/// `ForEach` — is one part and therefore one item, which is the shape the
/// typed builder's group walk gave it.
@inline(__always)
private func renderListItems<Content: View>(_ content: Content, into buffer: inout HTMLBuffer) {
    for part in content.viewNode.parts {
        renderListItem(part, into: &buffer)
    }
}

public struct UnorderedList<Content: View>: View {
    public let content: Content
    public let `class`: ClassName?

    public init(class: ClassName? = nil, @ElementBuilder items: () -> Content) {
        self.class = `class`
        self.content = items()
    }

    public func render(into buffer: inout HTMLBuffer) {
        var attributes = ""
        if let `class` { attributes += " class=\"\(htmlEscape(`class`.value))\"" }
        buffer.beginElement("ul", attributes)
        buffer.endOpenTag()
        renderListItems(content, into: &buffer)
        buffer.endElement()
    }
}
public struct OrderedList<Content: View>: View {
    public let content: Content
    public let `class`: ClassName?

    public init(class: ClassName? = nil, @ElementBuilder items: () -> Content) {
        self.class = `class`
        self.content = items()
    }

    public func render(into buffer: inout HTMLBuffer) {
        var attributes = ""
        if let `class` { attributes += " class=\"\(htmlEscape(`class`.value))\"" }
        buffer.beginElement("ol", attributes)
        buffer.endOpenTag()
        renderListItems(content, into: &buffer)
        buffer.endElement()
    }
}

// MARK: - Table Elements
public struct Table: View {
    public let headers: [String]
    public let rows: [[any View]]
    public let `class`: ClassName?
    public init(headers: [String], rows: [[any View]], class: ClassName? = nil) {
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
public struct SelectOption: Sendable {
    public let value: String
    public let label: String
    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

// MARK: - Form Elements
public struct Label: View {
    public let text: String
    public let `for`: String?
    public let `class`: ClassName?

    public init(_ text: String, for: String? = nil, class: ClassName? = nil) {
        self.text = text
        self.for = `for`
        self.class = `class`
    }

    public func render(into buffer: inout HTMLBuffer) {
        // `for` then `class` — the emitted order, each conditional.
        var bag: [ElementAttribute] = []
        if let forVal = `for` { bag.append(.for(forVal)) }
        if let `class` { bag.append(.class(`class`)) }
        Element(.label, bag) { Text(text) }.render(into: &buffer)
    }
}
public struct TextArea: View {
    public let id: String?
    public let name: String?
    public let placeholder: String
    public let value: String
    public let rows: Int
    public let `class`: ClassName?

    public init(
        id: String? = nil,
        name: String? = nil,
        placeholder: String = "",
        value: String = "",
        rows: Int = 3,
        class: ClassName? = nil
    ) {
        self.id = id
        self.name = name
        self.placeholder = placeholder
        self.value = value
        self.rows = rows
        self.class = `class`
    }

    public func render(into buffer: inout HTMLBuffer) {
        // `id`, `name`, `rows`, `placeholder` (when non-empty), `class` — then
        // the value as the element's text, never as a `.value` attribute.
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        bag.append(.rows(rows))
        if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
        if let `class` { bag.append(.class(`class`)) }
        Element(.textarea, bag) { Text(value) }.render(into: &buffer)
    }
}
public struct Select: View {
    public let id: String?
    public let name: String?
    public let options: [SelectOption]
    public let selected: String?
    public let `class`: ClassName?

    public init(
        id: String? = nil,
        name: String? = nil,
        options: [SelectOption],
        selected: String? = nil,
        class: ClassName? = nil
    ) {
        self.id = id
        self.name = name
        self.options = options
        self.selected = selected
        self.class = `class`
    }

    public func render(into buffer: inout HTMLBuffer) {
        var bag: [ElementAttribute] = []
        if let id { bag.append(.id(id)) }
        if let name { bag.append(.name(name)) }
        if let `class` { bag.append(.class(`class`)) }
        Element(.select, bag) {
            for option in options {
                let optionBag: [ElementAttribute] = option.value == selected
                    ? [.value(option.value), .flag(.selected)]
                    : [.value(option.value)]
                Element(.option, optionBag) { Text(option.label) }
            }
        }.render(into: &buffer)
    }
}

// MARK: - ForEach
//
// `@Sendable` on the builder closure is load-bearing: `View` is `Sendable`, so
// anything a view renders may cross an isolation boundary, and the closure is
// part of the view. it therefore cannot read actor-isolated state.
//
// when a list's contents live on an actor, use a plain `for` INSIDE the
// surrounding `@ElementBuilder` — the builder flattens its elements exactly as
// `ForEach` does, and the loop body stays on the actor that owns the data:
//
//     Group {
//         for row in store.rows { RowView(row) }     // correct
//         // ForEach(store.rows) { RowView($0) }    // does not compile
//     }
//
// `ForEach` remains the right tool for data that is already `Sendable` and
// non-isolated (a literal, a value passed in).
/// repeats one view per element of `data`.
///
/// `content` returns a single view, so an element costs no array and no
/// existential box — the element's own type flows into the render loop. a body
/// that wants several views per element wraps them in ``Group`` (which frames
/// nothing), and the markup is byte-identical to the array form it replaced.
public struct ForEach<Data: RandomAccessCollection & Sendable, Content: View>: View {
    public let data: Data
    public let content: @Sendable (Data.Element) -> Content
    public init(_ data: Data, @ElementBuilder content: @escaping @Sendable (Data.Element) -> Content) {
        self.data = data
        self.content = content
    }

    public func render(into buffer: inout HTMLBuffer) {
        for element in data {
            content(element).render(into: &buffer)
        }
    }
}
extension ForEach where Data == Range<Int> {
    public init(_ range: Range<Int>, @ElementBuilder content: @escaping @Sendable (Int) -> Content) {
        self.data = range
        self.content = content
    }
}

extension ForEach: ArenaBackedView {
	/// the loop as one node: one part per element, in data order.
	///
	/// a repetition is one expression even when it renders nothing, so an empty
	/// loop keeps a node rather than `.empty` — a component's "did the caller
	/// supply children" branch must not flip when the data happens to be empty
	/// (pinned by `APISurfaceTests.emptyBlockArityPin`).
	public var viewNode: ViewNode {
		let node = ViewNode.group(data.map { content($0).viewNode })
		return node.isEmpty ? .rawRender { _ in } : node
	}
}

// MARK: - Group
public struct Group<Content: View>: View {
    public let content: Content
    public init(@ElementBuilder content: () -> Content) {
        self.content = content()
    }

    public func render(into buffer: inout HTMLBuffer) {
        content.render(into: &buffer)
    }
}

extension Group: ArenaBackedView {
	/// a group frames nothing: its node is its content's node, so nesting a
	/// group costs no depth and keeps the payloads its content carries.
	public var viewNode: ViewNode { content.viewNode }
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
public struct Form<Content: View>: View {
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
    public let content: Content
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
        @ElementBuilder content: () -> Content
    ) {
        self.action = action
        self.method = method
        self.enctype = enctype
        self.rawMethod = nil
        self.id = id
        self.class = `class`
        self.csrfToken = csrfToken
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
        @ElementBuilder content: () -> Content
    ) {
        self.action = action
        self.method = FormMethod(rawValue: method) ?? .post
        self.enctype = enctype
        self.rawMethod = method
        self.id = id
        self.class = `class`
        self.csrfToken = csrfToken
        self.content = content()
    }

    /// the exact `method` attribute value this form emits, or nil when the
    /// attribute should be omitted entirely.
    private var emittedMethod: String? { rawMethod ?? method?.rawValue }

    public func render(into buffer: inout HTMLBuffer) {
        // the framework's own default is the one its own server refuses: a POST
        // form with no render context has nothing to intercept its submit, so the
        // browser sends a real POST and `WebUIServer` answers 405 with no
        // explanation anywhere. say so once, where the welder can act on it.
        if let m = emittedMethod, m.lowercased() == "post", RenderContext.current == nil {
            RenderDiagnostics.warnOnce(
                "form.post-without-render-context",
                """
                a <form method="post"> rendered with no RenderContext: nothing \
                intercepts its submit, so the browser POSTs and WebUIServer \
                answers 405. use method: .get, or serve the page through \
                WebUIServer with an .onSubmit handler (POST support: W3) — see \
                Documentation/API.md#forms
                """
            )
        }
        var attributeText = ""
        if let id { attributeText += " id=\"\(htmlEscape(id))\"" }
        if let `class` { attributeText += " class=\"\(htmlEscape(`class`.value))\"" }
        let safeAction = sanitizeURL(action) ?? ""
        if !safeAction.isEmpty {
            attributeText += " action=\"\(htmlEscape(safeAction))\""
        }
        if let m = emittedMethod {
            attributeText += " method=\"\(htmlEscape(m))\""
        }
        if !enctype.isEmpty { attributeText += " enctype=\"\(htmlEscape(enctype))\"" }
        buffer.beginElement("form", attributeText)
        buffer.endOpenTag()
        if let token = csrfToken {
            VoidElement(.input, [.type("hidden"), .name("_csrf"), .value(token)]).render(into: &buffer)
        }
        content.render(into: &buffer)
        buffer.endElement()
    }
}

// MARK: - Inline elements

public struct Small<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("small"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct InlineCode<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("code"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct Preformatted<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("pre"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct Strong<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("strong"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct Emphasis<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("em"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct Blockquote<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("blockquote"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct Article<Content: View>: View {
    public let content: Content
    public init(_ text: String) where Content == Text { self.content = Text(text) }
    public init(@ElementBuilder content: () -> Content) { self.content = content() }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("article"); buffer.endOpenTag()
        content.render(into: &buffer)
        buffer.endElement()
    }
}

public struct LineBreak: View {
    public init() {}
    public func render(into buffer: inout HTMLBuffer) { buffer.voidElement("br") }
}

public struct Details<Summary: View, Content: View>: View {
    public let isOpen: Bool
    public let summary: Summary
    public let content: Content
    public init(open: Bool = false,
                @ElementBuilder summary: () -> Summary,
                @ElementBuilder content: () -> Content) {
        self.isOpen = open; self.summary = summary(); self.content = content()
    }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("details", isOpen ? " open" : "")
        buffer.endOpenTag()
        buffer.beginElement("summary"); buffer.endOpenTag()
        summary.render(into: &buffer)
        buffer.endElement()
        content.render(into: &buffer)
        buffer.endElement()
    }
}
