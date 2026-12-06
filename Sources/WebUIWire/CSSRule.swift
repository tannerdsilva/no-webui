// MARK: - CSSDeclaration
/// one `property: value` pair of a css rule — the unit the stylesheet builders assemble.
public struct CSSDeclaration: Sendable, Equatable {
    public let property: String
    public let value: String
    public init(_ property: String, _ value: String) {
        self.property = property
        self.value = value
    }
}

// MARK: - CSSRule
/// one selector and its declarations: a single css block the framework can render.
public struct CSSRule: Sendable, Equatable {
    public let selector: String
    public let declarations: [CSSDeclaration]
    public init(_ selector: String, _ declarations: [CSSDeclaration]) {
        self.selector = selector
        self.declarations = declarations
    }
}

// MARK: - CSSStylesheet
/// an ordered list of css rules rendered as a stylesheet; it is not a view, so it frames no element.
public struct CSSStylesheet: Sendable, BufferRendering {
    public let rules: [CSSRule]
    public init(_ rules: [CSSRule]) {
        self.rules = rules
    }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.append(rules.map { rule in
            let declarations = rule.declarations.map { "  \($0.property): \($0.value);" }.joined(separator: "\n")
            return "\(rule.selector) {\n\(declarations)\n}"
        }.joined(separator: "\n\n"))
    }
}

// MARK: - CSSMediaQuery
/// a stylesheet whose rules apply only while a media condition holds.
public struct CSSMediaQuery: Sendable, BufferRendering {
    public let condition: String
    public let rules: [CSSRule]
    public init(_ condition: String, rules: [CSSRule]) {
        self.condition = condition
        self.rules = rules
    }
    public func render(into buffer: inout HTMLBuffer) {
        // `CSSStylesheet` is a stylesheet, not a `View`, so it has no
        // buffer-materializing helper: it renders into its own buffer.
        var innerBuffer = HTMLBuffer()
        CSSStylesheet(rules).render(into: &innerBuffer)
        let inner = String(decoding: innerBuffer.bytes, as: UTF8.self)
        buffer.append("""
        @media (\(condition)) {
        \(inner.split(separator: "\n").map { "  \($0)" }.joined(separator: "\n"))
        }
        """)
    }
}

// MARK: - CSSKeyframes
/// a named `@keyframes` animation, the block a transition or a spinner refers to by name.
public struct CSSKeyframes: Sendable, BufferRendering {
    public let name: String
    public let keyframes: [(String, [CSSDeclaration])]
    public init(_ name: String, _ keyframes: [(String, [CSSDeclaration])]) {
        self.name = name
        self.keyframes = keyframes
    }
    public func render(into buffer: inout HTMLBuffer) {
        let stops = keyframes.map { (selector, declarations) in
            let decls = declarations.map { "    \($0.property): \($0.value);" }.joined(separator: "\n")
            return "  \(selector) {\n\(decls)\n  }"
        }.joined(separator: "\n")
        buffer.append("""
        @keyframes \(name) {
        \(stops)
        }
        """)
    }
}

// MARK: - CSSFontFace
/// a `@font-face` block declaring one typeface and where its bytes come from.
public struct CSSFontFace: Sendable, BufferRendering {
    public let declarations: [CSSDeclaration]

    public init(_ declarations: [CSSDeclaration]) {
        self.declarations = declarations
    }
    public func render(into buffer: inout HTMLBuffer) {
        let decls = declarations.map { "  \($0.property): \($0.value);" }.joined(separator: "\n")
        buffer.append("""
        @font-face {
        \(decls)
        }
        """)
    }
}

// MARK: - Layout Styles
/// the css rules the layout primitives rely on (`.vstack`, `.hstack`, `.grid`, …), collected so a host can ship them without the design-system sheet.
public enum LayoutStyles {
    public static let all: [CSSRule] = [
        vstack, hstack, zstack, zstackOverlap, spacer, scrollview, grid,
    ]
    public static let vstack = CSSRule(".vstack", [
        CSSDeclaration("display", "flex"),
        CSSDeclaration("flex-direction", "column"),
    ])
    public static let hstack = CSSRule(".hstack", [
        CSSDeclaration("display", "flex"),
        CSSDeclaration("flex-direction", "row"),
    ])
    public static let zstack = CSSRule(".zstack", [
        CSSDeclaration("display", "grid"),
        CSSDeclaration("place-items", "center center"),
    ])
    // zstack children must share the single grid cell or they stack in
    // separate rows instead of overlapping. the same rule exists in
    // design-system.css for the designer preview; here it makes the core
    // self-sufficient when only LayoutStyles is shipped.
    public static let zstackOverlap = CSSRule(".zstack > *", [
        CSSDeclaration("grid-area", "1 / 1"),
    ])
    public static let spacer = CSSRule(".spacer", [
        CSSDeclaration("flex", "1"),
    ])
    public static let scrollview = CSSRule(".scrollview", [
        CSSDeclaration("overflow", "auto"),
    ])
    public static let grid = CSSRule(".grid", [
        CSSDeclaration("display", "grid"),
    ])
}

// MARK: - Spacing Classes Generator
public func generateSpacingClasses(_ values: [Int]) -> [CSSRule] {
    values.map { px in
        CSSRule(".spacing-\(px)", [
            CSSDeclaration("gap", "\(px)px"),
        ])
    }
}
public func generateAlignmentClasses(_ values: [String]) -> [CSSRule] {
    values.map { value in
        CSSRule(".align-\(value)", [
            CSSDeclaration("align-items", value),
        ])
    }
}

// MARK: - Default Layout Stylesheet

extension LayoutStyles {
    public static let complete: [CSSRule] = {
        let spacings = generateSpacingClasses([0, 2, 4, 8, 12, 16, 20, 24, 32])
        let aligns = generateAlignmentClasses(["flex-start", "center", "flex-end"])
        return all + spacings + aligns
    }()
}

#if !hasFeature(Embedded)
// `Codable` is unavailable in embedded Swift (stdlib reflection); the host
// build keeps the conformance the theme encoder relies on.
extension CSSDeclaration: Codable {}
extension CSSRule: Codable {}
#endif
