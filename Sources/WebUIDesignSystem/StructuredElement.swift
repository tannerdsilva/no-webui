import WebUI

// MARK: - ClassTokens

/// the class attribute's tokens: emission order, no duplicates.
///
/// one non-generic value type, so every styled element shares a single merger in
/// the binary. an element never re-implements the dedupe.
public struct ClassTokens: Sendable {
    private var tokens: [String] = []

    public init() {}

    /// seed with an element's base classes. an empty `ClassName` contributes
    /// nothing, which is how a component with no base class is expressed.
    public init(_ base: ClassName) {
        add(base)
    }

    public mutating func add(_ name: ClassName?) {
        guard let name else {
            return
        }
        for token in name.value.split(separator: " ") {
            add(token: String(token))
        }
    }

    public mutating func add(token: String) {
        guard !token.isEmpty, !tokens.contains(token) else {
            return
        }
        tokens.append(token)
    }

    public var isEmpty: Bool { tokens.isEmpty }
    public var joined: String { tokens.joined(separator: " ") }
}

// MARK: - AttributeTokens

/// the element's non-class attributes, in contribution order.
///
/// the twin of ``ClassTokens``: one non-generic value type, so every styled
/// element shares a single formatter, and an element never concatenates
/// attribute text by hand. values are escaped here, at the only door, so a
/// contributed value cannot reach the wire unescaped.
public struct AttributeTokens: Sendable {
    private var rendered: [String] = []

    public init() {}

    /// `name="value"`.
    public mutating func add(_ name: String, _ value: String) {
        rendered.append("\(htmlEscape(name))=\"\(htmlEscape(value))\"")
    }

    /// `name="value"`, omitted entirely when nil.
    public mutating func add(_ name: String, _ value: String?) {
        guard let value else {
            return
        }
        add(name, value)
    }

    /// `name=""` when true, omitted when false — the boolean spelling.
    public mutating func add(flag name: String, _ on: Bool) {
        guard on else {
            return
        }
        rendered.append("\(htmlEscape(name))=\"\"")
    }

    /// `data-<name>="value"`.
    public mutating func add(data name: String, _ value: String?) {
        add("data-\(name)", value)
    }

    /// `aria-<name>="value"`.
    public mutating func add(aria name: String, _ value: String?) {
        add("aria-\(name)", value)
    }

    public var isEmpty: Bool { rendered.isEmpty }
    /// the attribute text, in contribution order.
    public var entries: [String] { rendered }
}

// MARK: - StyledElement

/// a component that renders one root element.
///
/// the renderer lives here, once. a conforming type states its tag, its base
/// classes, and how its axes contribute — and inherits the framing, the class
/// merge, and the attribute order. no element rendering is written per
/// component, so 97 components cost 97 declarations and one renderer.
///
/// the three data requirements have defaults: a component with no children, no
/// id, no extra classes and no axes writes only `tag`, `base` and `content`.
///
/// the child model is declared, not rendered: a component's parts are emitted
/// by the shared renderer before `content`, in declaration order, so a
/// component that assembles a small subtree writes only `renderParts(into:)`.
public protocol StyledElement: View {
    /// the root element to emit, or nil for an element-free component.
    ///
    /// an element-free component frames nothing of its own: it emits its
    /// declared parts and then `content`, and carries no class, no id and no
    /// contributed attribute — there is no element to put them on.
    static var tag: Tag? { get }

    /// the classes every instance carries. an empty ``ClassName`` means none.
    static var base: ClassName { get }

    /// the element's children, flat.
    ///
    /// a `ViewNode`, not a `Content: View` parameter: a builder block already
    /// flattens to one, so the component declares no child-view generic and
    /// every element shares a single storage type.
    var content: ViewNode { get }

    /// the element's `id` attribute.
    var id: String? { get }

    /// classes a call site adds on top of the base.
    var extra: ClassName? { get }

    /// add this element's variant tokens, in declaration order.
    func contribute(to tokens: inout ClassTokens)

    /// add this element's non-class attributes, in emission order.
    func contributeAttributes(to attributes: inout AttributeTokens)

    /// render this element's declared parts, in declaration order, before
    /// `content`.
    ///
    /// a part is a *prefix* of the child sequence, never a second `content`:
    /// that is what keeps the body's single inference slot and the renderer's
    /// single body. a component that declares no part inherits the empty
    /// default below.
    func renderParts(into buffer: inout HTMLBuffer)
}

extension StyledElement {
    public var id: String? { nil }
    public var extra: ClassName? { nil }
    public func contribute(to tokens: inout ClassTokens) {}
    public func contributeAttributes(to attributes: inout AttributeTokens) {}
    public func renderParts(into buffer: inout HTMLBuffer) {}

    /// emit one declared part: its element, its class, and its value as escaped
    /// text.
    ///
    /// a part whose value is nil or empty is omitted **entirely** — not emitted
    /// as an empty element, because the sheet gives these tokens their own
    /// margins and an empty node renders as a visible gap. the rule lives here,
    /// once, so every part of every component omits identically.
    public func renderPart(
        _ value: String?,
        tag: Tag,
        class name: ClassName?,
        into buffer: inout HTMLBuffer
    ) {
        guard let value, !value.isEmpty else {
            return
        }
        precondition(!tag.isVoid, "void tag \(tag) cannot carry a part value")
        buffer.beginElement(tag.rawValue)
        if let name, !name.value.isEmpty {
            buffer.addAttributeValue("class", name.value)
        }
        buffer.endOpenTag()
        buffer.appendEscaped(value)
        buffer.endElement()
    }

    public func render(into buffer: inout HTMLBuffer) {
        // element-free: the declared parts and the content, with no framing of
        // our own. there is no element to carry a class, an id or a contributed
        // attribute, so none is emitted — and nothing reaches the buffer's
        // pending slot to leak onto the first element the content opens.
        guard let tag = Self.tag else {
            renderParts(into: &buffer)
            content.render(into: &buffer)
            return
        }
        // a dynamic `Tag("img")` bypasses the macro's compile-time refusal;
        // trap here rather than emit `<img>…</img>`.
        precondition(!tag.isVoid, "void tag \(tag) requires VoidElement; a StyledElement always carries content")

        var tokens = ClassTokens(Self.base)
        contribute(to: &tokens)
        tokens.add(extra)

        var attributes = AttributeTokens()
        contributeAttributes(to: &attributes)

        // the buffer prepends every contribution, so the calls run in reverse
        // and the emitted order is: id, class, then the contributed attributes.
        buffer.beginElement(tag.rawValue)
        for entry in attributes.entries.reversed() {
            buffer.addAttribute(entry)
        }
        if !tokens.isEmpty {
            buffer.addAttributeValue("class", tokens.joined)
        }
        if let id {
            buffer.addAttributeValue("id", id)
        }
        buffer.endOpenTag()
        renderParts(into: &buffer)
        content.render(into: &buffer)
        buffer.endElement()
    }
}
