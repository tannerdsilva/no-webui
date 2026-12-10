// MARK: - CSSRuleBuilder
//
// `CascadeLayer` is the wire leaf's (`WebUIWire/CascadeLayer.swift`), re-exported
// through `WebUISharedCoreExport.swift`'s `@_exported import`, so `CascadeLayer`
// still resolves from `import WebUI` — the host copy this file used to declare
// is gone (one vocabulary, one `orderStatement`). `StyleSheet`'s own `CSSRule`
// machinery stays here; unifying it with the typed style vocabulary is a later
// slice.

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
public struct StyleSheet: Sendable, Equatable {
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

    /// the full layered artifact, ready to ship: the canonical order
    /// statement, then the rules inside `@layer <layer> { … }`.
    public var css: String {
        let indented = CSSStylesheet(rules).markup.html
            .split(separator: "\n")
            .map { "  " + String($0) }
            .joined(separator: "\n")
        return "\(CascadeLayer.orderStatement)\n@layer \(layer.rawValue) {\n\(indented)\n}"
    }
}
