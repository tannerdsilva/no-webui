// MARK: - CSSRuleBuilder
//
// `CascadeLayer` is the wire leaf's (`WebUIWire/CascadeLayer.swift`), re-exported
// through `WebUISharedCoreExport.swift`'s `@_exported import`, so `CascadeLayer`
// still resolves from `import WebUI` — the host copy this file used to declare
// is gone (one vocabulary, one `orderStatement`). the rules are the wire leaf's
// typed `CSSRule`s, so a host sheet compiles to the same declarations the
// framework's own rules do.

/// the result builder behind ``StyleSheet/init(name:layer:_:)``.
///
/// accepts single ``CSSRule``s, arrays of them (`LayoutStyles.complete`), and
/// `if`/`switch`/`for` forms, flattening into the flat rule list the sheet
/// owns.
@resultBuilder
public enum CSSRuleBuilder {
    public static func buildExpression(_ expression: CSSRule) -> [CSSRule] { [expression] }
    public static func buildExpression(_ expression: [CSSRule]) -> [CSSRule] { expression }
    public static func buildBlock(_ components: [CSSRule]...) -> [CSSRule] { components.flatMap { $0 } }
    public static func buildOptional(_ component: [CSSRule]?) -> [CSSRule] { component ?? [] }
    public static func buildEither(first component: [CSSRule]) -> [CSSRule] { component }
    public static func buildEither(second component: [CSSRule]) -> [CSSRule] { component }
    public static func buildArray(_ components: [[CSSRule]]) -> [CSSRule] { components.flatMap { $0 } }
}

// MARK: - StyleSheet

/// a host-defined chunk of css with the same guarantees as the framework's own
/// sheet: a rule the host ships in ``CascadeLayer/host`` beats the framework's
/// rules by cascade origin, without specificity games and without `!important`.
///
/// ``css`` is a complete, placement-independent artifact — the canonical layer
/// order statement followed by the rules inside `@layer <layer> { … }` — so a
/// host can inline it anywhere (the document's style slot, a file, a route)
/// and the cascade still lands the same way.
///
/// the bytes come from ``writeCSS(into:)``, the same one-pass door every other
/// css artifact uses; ``css`` is that pass decoded, so the string a reader sees
/// and the bytes a document streams cannot disagree.
public struct StyleSheet: Sendable, Hashable, CSSWritable {
    /// a stable label for diagnostics and debugging; not emitted into the css.
    public let name: String
    /// the cascade layer these rules ride. `.host` by default; ``webui`` /
    /// ``utilities`` for a host that deliberately augments a framework layer
    /// and accepts that layer's position in the cascade.
    public let layer: CascadeLayer
    /// the rules, in author order.
    public let rules: [CSSRule]

    public init(name: String, layer: CascadeLayer = .host, @CSSRuleBuilder _ rules: () -> [CSSRule]) {
        self.name = name
        self.layer = layer
        self.rules = rules()
    }

    /// append the full layered artifact: the canonical order statement, then the
    /// rules inside `@layer <layer> { … }`.
    public func writeCSS(into buffer: inout [UInt8]) {
        buffer.append(contentsOf: CascadeLayer.orderStatement.utf8)
        buffer.append(UInt8(ascii: "\n"))
        writeStatic("@layer ", into: &buffer)
        buffer.append(contentsOf: layer.rawValue.utf8)
        writeStatic(" {\n", into: &buffer)
        var inner: [UInt8] = []
        inner.reserveCapacity(rules.count * 64)
        CSSStylesheet(rules).writeCSS(into: &inner)
        writeIndentedCSSLines(inner, into: &buffer)
        writeStatic("\n}", into: &buffer)
    }

    /// the full layered artifact, ready to ship: the canonical order
    /// statement, then the rules inside `@layer <layer> { … }`.
    public var css: String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(rules.count * 64)
        writeCSS(into: &bytes)
        return String(decoding: bytes, as: UTF8.self)
    }
}
