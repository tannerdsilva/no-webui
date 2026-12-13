// MARK: - CSSDeclaration
/// one `property: value` pair of a css rule — the unit the stylesheet builders assemble.
///
/// the type is the bridge a caller still holding strings compiles against: a
/// ``CSSRule`` takes either typed ``StyleDecl``s or one of these, and a later
/// slice retires this door. nothing in the framework builds one.
public struct CSSDeclaration: Sendable, Equatable {
    public let property: String
    public let value: String
    public init(_ property: String, _ value: String) {
        self.property = property
        self.value = value
    }
}

// MARK: - the bridge's equality
//
// a typed declaration and the legacy pair name the same css exactly when they
// emit the same property and value. the operator belongs to the bridge: it
// retires with `CSSDeclaration`.

extension StyleDecl {
    /// whether this declaration and a legacy pair emit the same property and value.
    public static func == (lhs: StyleDecl, rhs: CSSDeclaration) -> Bool {
        lhs.property == rhs.property && lhs.value == rhs.value
    }
}

// MARK: - CSSRule
/// one selector and its declarations: a single css block the framework can render.
///
/// the declarations are the typed vocabulary (``StyleDecl``), so a rule carries no
/// strings and writes its own bytes through ``writeCSS(into:)``.
public struct CSSRule: Sendable, Hashable, CSSWritable {
    public let selector: String
    /// the declarations, in emit order.
    public let declarations: [StyleDecl]

    /// one rule from its typed declarations.
    public init(_ selector: String, _ declarations: [StyleDecl]) {
        self.selector = selector
        self.declarations = declarations
    }

    /// the bridge a caller holding ``CSSDeclaration``s still has.
    ///
    /// a `CSSDeclaration` never validated its text and this door cannot start:
    /// it stores the pair as the audited raw case, byte for byte, so a rule a
    /// legacy caller ships keeps the bytes it always had. the door is disfavoured
    /// so `CSSRule("…", [])` — an empty array literal, which both doors accept —
    /// keeps resolving to the typed one.
    @_disfavoredOverload
    public init(_ selector: String, _ legacy: [CSSDeclaration]) {
        self.selector = selector
        self.declarations = legacy.map { declaration in
            .custom(.custom(declaration.property), RawCSSValue.authored(declaration.value))
        }
    }

    /// append the rule: the selector, then one `  property: value;` line per
    /// declaration, wrapped in braces.
    public func writeCSS(into buffer: inout [UInt8]) {
        buffer.append(contentsOf: selector.utf8)
        writeStatic(" {\n", into: &buffer)
        for (index, declaration) in declarations.enumerated() {
            if index > 0 { buffer.append(UInt8(ascii: "\n")) }
            writeRuleDeclaration(declaration, indent: "  ", into: &buffer)
        }
        writeStatic("\n}", into: &buffer)
    }
}

// MARK: - CSSStylesheet
/// an ordered list of css rules rendered as a stylesheet; it is not a view, so it frames no element.
public struct CSSStylesheet: Sendable, Hashable, BufferRendering, CSSWritable {
    public let rules: [CSSRule]
    public init(_ rules: [CSSRule]) {
        self.rules = rules
    }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.appendWritable(self)
    }

    /// append the rules, separated by one blank line.
    public func writeCSS(into buffer: inout [UInt8]) {
        for (index, rule) in rules.enumerated() {
            if index > 0 { writeStatic("\n\n", into: &buffer) }
            rule.writeCSS(into: &buffer)
        }
    }
}

// MARK: - CSSMediaQuery
/// a stylesheet whose rules apply only while a media condition holds.
public struct CSSMediaQuery: Sendable, Hashable, BufferRendering, CSSWritable {
    public let condition: String
    public let rules: [CSSRule]
    public init(_ condition: String, rules: [CSSRule]) {
        self.condition = condition
        self.rules = rules
    }
    public func render(into buffer: inout HTMLBuffer) {
        buffer.appendWritable(self)
    }

    /// append `@media (<condition>) { … }` with the inner sheet indented.
    ///
    /// the inner rules render into a byte scratch, not a throwaway
    /// `HTMLBuffer`, and the indent is a byte pass over their lines rather than a
    /// `split`/`joined` round trip.
    public func writeCSS(into buffer: inout [UInt8]) {
        writeStatic("@media (", into: &buffer)
        buffer.append(contentsOf: condition.utf8)
        writeStatic(") {\n", into: &buffer)
        var inner: [UInt8] = []
        inner.reserveCapacity(256)
        CSSStylesheet(rules).writeCSS(into: &inner)
        writeIndentedCSSLines(inner, into: &buffer)
        writeStatic("\n}", into: &buffer)
    }
}

// MARK: - CSSKeyframes
/// a named `@keyframes` animation, the block a transition or a spinner refers to by name.
public struct CSSKeyframes: Sendable, BufferRendering, CSSWritable {
    public let name: String
    public let keyframes: [(String, [CSSDeclaration])]
    public init(_ name: String, _ keyframes: [(String, [CSSDeclaration])]) {
        self.name = name
        self.keyframes = keyframes
    }

    // the storage is a tuple array, which swift does not synthesise `Equatable`
    // or `Hashable` over, so both conformances are written out here — the same
    // content identity a `[String: …]` pair list would have.

    public static func == (lhs: CSSKeyframes, rhs: CSSKeyframes) -> Bool {
        guard lhs.name == rhs.name, lhs.keyframes.count == rhs.keyframes.count else { return false }
        for index in lhs.keyframes.indices {
            guard lhs.keyframes[index].0 == rhs.keyframes[index].0,
                  lhs.keyframes[index].1 == rhs.keyframes[index].1
            else { return false }
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        for (selector, declarations) in keyframes {
            hasher.combine(selector)
            for declaration in declarations {
                hasher.combine(declaration.property)
                hasher.combine(declaration.value)
            }
        }
    }

    public func render(into buffer: inout HTMLBuffer) {
        buffer.appendWritable(self)
    }

    /// append the block: one `  <selector> { … }` group per stop, in order.
    public func writeCSS(into buffer: inout [UInt8]) {
        writeStatic("@keyframes ", into: &buffer)
        buffer.append(contentsOf: name.utf8)
        writeStatic(" {\n", into: &buffer)
        for (index, stop) in keyframes.enumerated() {
            if index > 0 { buffer.append(UInt8(ascii: "\n")) }
            writeStatic("  ", into: &buffer)
            buffer.append(contentsOf: stop.0.utf8)
            writeStatic(" {\n", into: &buffer)
            for (declarationIndex, declaration) in stop.1.enumerated() {
                if declarationIndex > 0 { buffer.append(UInt8(ascii: "\n")) }
                writeRuleDeclaration(declaration, indent: "    ", into: &buffer)
            }
            writeStatic("\n  }", into: &buffer)
        }
        writeStatic("\n}", into: &buffer)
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

// MARK: - rule emission
//
// the one declaration line a rule or a keyframe stop writes: the indent, the
// property, `: `, the value and `;` — the spacing a css rule has always
// shipped, which is not ``StyleDecl``'s own `property:value;` spelling.

@inline(__always)
private func writeRuleDeclaration(_ declaration: StyleDecl, indent: StaticString, into buffer: inout [UInt8]) {
    writeStatic(indent, into: &buffer)
    declaration.writeProperty(into: &buffer)
    writeStatic(": ", into: &buffer)
    declaration.writeValue(into: &buffer)
    buffer.append(UInt8(ascii: ";"))
}

/// the same line for a keyframe stop's legacy pair — `@keyframes` still takes
/// ``CSSDeclaration``s until the slice that retires them.
@inline(__always)
private func writeRuleDeclaration(_ declaration: CSSDeclaration, indent: StaticString, into buffer: inout [UInt8]) {
    writeStatic(indent, into: &buffer)
    buffer.append(contentsOf: declaration.property.utf8)
    writeStatic(": ", into: &buffer)
    buffer.append(contentsOf: declaration.value.utf8)
    buffer.append(UInt8(ascii: ";"))
}

/// append `lines`' non-empty lines, each prefixed by two spaces.
///
/// the blank line between two rules does not survive: the string path `split` the
/// inner sheet, which omits empty subsequences, so dropping them is the byte
/// contract rather than an optimisation.
package func writeIndentedCSSLines(_ lines: [UInt8], into buffer: inout [UInt8]) {
    var lineStart = 0
    var isFirst = true
    var index = 0
    while index <= lines.count {
        if index == lines.count || lines[index] == UInt8(ascii: "\n") {
            if index > lineStart {
                if !isFirst { buffer.append(UInt8(ascii: "\n")) }
                isFirst = false
                writeStatic("  ", into: &buffer)
                buffer.append(contentsOf: lines[lineStart..<index])
            }
            lineStart = index + 1
        }
        index += 1
    }
}

// MARK: - Layout Styles
/// the css rules the layout primitives rely on (`.vstack`, `.hstack`, `.grid`, …), collected so a host can ship them without the design-system sheet.
public enum LayoutStyles {
    public static let all: [CSSRule] = [
        vstack, hstack, zstack, zstackOverlap, spacer, scrollview, grid,
    ]
    public static let vstack = CSSRule(".vstack", [
        .display(.flex),
        .flexDirection(.column),
    ])
    public static let hstack = CSSRule(".hstack", [
        .display(.flex),
        .flexDirection(.row),
    ])
    public static let zstack = CSSRule(".zstack", [
        .display(.grid),
        layoutDeclaration(.placeItems, "center center"),
    ])
    // zstack children must share the single grid cell or they stack in
    // separate rows instead of overlapping. the same rule exists in
    // design-system.css for the designer preview; here it makes the core
    // self-sufficient when only LayoutStyles is shipped.
    public static let zstackOverlap = CSSRule(".zstack > *", [
        layoutDeclaration(.custom("grid-area"), "1 / 1"),
    ])
    public static let spacer = CSSRule(".spacer", [
        layoutDeclaration(.flex, "1"),
    ])
    public static let scrollview = CSSRule(".scrollview", [
        .overflow(.auto),
    ])
    public static let grid = CSSRule(".grid", [
        .display(.grid),
    ])
}

/// one layout declaration from text the closed vocabulary does not name, stored
/// unchanged — these are the layout shorthands (`flex: 1`,
/// `place-items: center center`) that have no typed case yet.
private func layoutDeclaration(_ property: CSSProperty, _ value: String) -> StyleDecl {
    .custom(property, RawCSSValue.authored(value))
}

// MARK: - Spacing Classes Generator
public func generateSpacingClasses(_ values: [Int]) -> [CSSRule] {
    values.map { px in
        CSSRule(".spacing-\(px)", [
            layoutDeclaration(.gap, "\(px)px"),
        ])
    }
}
public func generateAlignmentClasses(_ values: [String]) -> [CSSRule] {
    values.map { value in
        CSSRule(".align-\(value)", [
            layoutDeclaration(.alignItems, value),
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

extension CSSRule: Codable {
    /// the json shape the synthesized conformance produced — one object per
    /// declaration, `property` and `value` as their own keys. the theme catalog
    /// ships this payload to the client, so the shape is contract.
    private struct WireDeclaration: Codable {
        let property: String
        let value: String
    }

    private enum CodingKeys: String, CodingKey {
        case selector
        case declarations
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.selector = try container.decode(String.self, forKey: .selector)
        self.declarations = try container.decode([WireDeclaration].self, forKey: .declarations)
            .map { declaration in
                .custom(.custom(declaration.property), RawCSSValue.authored(declaration.value))
            }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(selector, forKey: .selector)
        try container.encode(
            declarations.map { WireDeclaration(property: $0.property, value: $0.value) },
            forKey: .declarations
        )
    }
}
#endif
