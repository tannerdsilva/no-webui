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
/// the child model is declared, not rendered: a `@Part` property is emitted by
/// the shared renderer before `content`, in declaration order, so a component
/// that assembles a small subtree writes no `render(into:)` at all.
public protocol StyledElement: View {
    /// the root element to emit, or nil for an element-free component.
    ///
    /// an element-free component frames nothing of its own: it emits its
    /// declared parts and then `content`, and carries no class, no id and no
    /// contributed attribute — there is no element to put them on.
    /// `@StyledElement(nil)` spells it.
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

// MARK: - ClassAxis

/// a class that belongs to exactly one component.
///
/// the distinction that makes this worth a protocol: `CSSClass` says a token is
/// *real*. `ClassAxis` says a token is *valid here* — a component scopes the
/// conformance to a nested enum, so `SetRow(stack: .danger)` does not compile
/// while `SetRow(stack: .large)` does. a generic class argument can only ever
/// express the first of those; this expresses the second.
///
/// named `ClassAxis` rather than `Variant` or `Axis` because the design-system
/// core already owns both (`Variant` is the deprecated spelling of `Tone`).
///
/// an axis whose token is empty contributes no class at all, which is how a
/// `.normal` / `.default` case means "the base element, unchanged".
@available(*, deprecated, message: "the scoped axis spelling is retired with @StyledElement in 10.0 — use CSSClass")
public protocol ClassAxis: CSSClass {}

// MARK: - @Axis

/// marks one stored property as a class axis.
///
/// ```swift
/// @StyledElement(.div, class: .setRow)
/// struct SetRow {
///     enum Stack: String, ClassAxis { case regular = "set-row-stack" }
///     @Axis var stack: Stack? = nil          // a class axis
///     let rows: [Row]                        // payload, required at init
/// }
/// ```
///
/// unmarked stored properties are payload: kept as stored data and required by
/// the generated initializer. marked ones additionally contribute their token
/// through `contribute(to:)`.
@available(*, deprecated, message: "class axes are retired with @StyledElement in 10.0 — pass the token through the component's initializer")
@attached(peer, names: arbitrary)
public macro Axis() = #externalMacro(module: "WebUIDesignSystemMacros", type: "AxisMacro")

// MARK: - @Part

/// marks one stored property as a **declared child part** of a
/// `@StyledElement` host.
///
/// ```swift
/// @StyledElement(.div, class: .detailCard)
/// struct DetailCard {
///     @Part(.h1, class: .detailTitle) var title: String = ""
///     @Part(.div, class: .detailSub) var sub: String = ""
/// }
/// ```
///
/// the host's renderer emits its parts in **declaration order**, after the
/// host's open tag and before `content`, each inside its own element with the
/// property's value as escaped text. a part whose value is nil or empty is
/// omitted entirely — no empty element.
///
/// peer role, empty expansion: the marker contributes nothing to the host. the
/// enclosing `@StyledElement` reads it off the property, the same rawdog shape
/// `@Axis` uses, because a macro cannot ask the type checker what a property's
/// value is for.
///
/// - Parameters:
///   - tag: the element the part frames, e.g. `.h1`, `.div`.
///   - class: the class the part carries; absent, the part carries none.
@available(*, deprecated, message: "declared child parts are retired with @StyledElement in 10.0 — compose the children in the body")
@attached(peer, names: arbitrary)
public macro Part(_ tag: Tag, class: ClassName? = nil) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "PartMacro")

// MARK: - @StyledElement

/// one line at the type: the element's tag and its base classes are stated
/// here, and every call site names only the component.
///
/// the attribute derives the stored content, both initializers, and
/// `render(into:)`. the base classes merge with a call site's `class:` extra
/// classes, in order, duplicates dropped.
///
/// ```swift
/// @StyledElement(.div, class: .detailSub)
/// public struct DetailSub { }
///
/// DetailSub { Text("Add or remove the model configurations…") }
/// DetailSub(id: "hint", class: .cardSub) { … }
/// ```
///
/// the host declares no child-view generic: the children are stored as
/// ``WebUICore/ViewNode``, the product a builder block already has.
///
/// - Parameters:
///   - tag: the element to emit, e.g. `.div`, `.span`, `.h1`; nil for an
///     element-free component, which emits its parts and content alone.
///   - class: the base classes; written once, here, and never at a call site.
@available(*, deprecated, message: "the generated component shape is retired in 10.0 — use Element/Div with the typed class surface")
@attached(extension, conformances: StyledElement)
@attached(member, names: arbitrary)
public macro StyledElement(_ tag: Tag?, class: ClassName? = nil) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "StyledElementMacro")
