import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// MARK: - the whitespace-collapsing css minifier
//
// `minifyCSS` decides the bytes of a shipped surface (the design sheet, and the
// inline `<style>` block through the same byte scan), so two things are pinned
// here:
//
//   1. `trickyCases` — exact outputs, one per construct where collapsing
//      whitespace naively changes a rule's meaning: strings, `url(…)`, custom
//      property values, `calc()` arithmetic, the descendant-combinator space
//      before a pseudo-class, media/supports conditions, keyframe selectors,
//      escapes, `!important`.
//   2. `theServedSheetKeepsEveryEffectiveRule` — a differential over the real
//      322 KB sheet: the working file and its minified form parse to the same
//      rule sequence, selector for selector and declaration for declaration,
//      with comments dropped and only *insignificant* whitespace normalised.
//
// determinism and idempotence are pinned too: the transform is a pure function
// of the input bytes, and a second pass over its own output changes nothing.

@Suite("CSS Minifier Semantics")
struct CSSMinifyTests {

    /// one pinned transform: `input` minifies to `expected` byte for byte.
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let input: String
        let expected: String
        var testDescription: String { name }
    }

    static let trickyCases: [Case] = [
        Case(
            name: "a rule block loses its padding and its block-final semicolon",
            input: ".a {\n  color: red;\n}\n",
            expected: ".a{color:red}"
        ),
        Case(
            name: "comments are dropped wherever a token can start",
            input: "/* designer note: tuned for the dark pass */\n.a { /* inline */ color: red; }\n",
            expected: ".a{color:red}"
        ),
        Case(
            name: "a comment inside a value does not glue two tokens together",
            input: ".a { margin: 1px /* gap */ 2px; }",
            expected: ".a{margin:1px 2px}"
        ),
        Case(
            name: "a quoted string keeps its internal whitespace",
            input: ".a { content: \"a  b\"; }",
            expected: ".a{content:\"a  b\"}"
        ),
        Case(
            name: "a string of one space and a leading-space marker both survive",
            input: ".a::before { content: \" \"; }\n.b::after { content: \" *\"; }",
            expected: ".a::before{content:\" \"}.b::after{content:\" *\"}"
        ),
        Case(
            name: "a string holding a comment opener is data, not prose",
            input: ".a { content: \"/* not a comment */\"; }",
            expected: ".a{content:\"/* not a comment */\"}"
        ),
        Case(
            name: "an escaped quote inside a string does not end it",
            input: ".a { content: \"a\\\"  b\"; }",
            expected: ".a{content:\"a\\\"  b\"}"
        ),
        Case(
            name: "a quoted url is copied whole",
            input: ".a { background-image: url(\"a b.png\"); }",
            expected: ".a{background-image:url(\"a b.png\")}"
        ),
        Case(
            name: "an unquoted url keeps its bytes: spaces, commas, semicolons",
            input: ".a {\n  background: url( data:image/svg+xml;charset=utf8,<svg a=\"1\" /> ) no-repeat;\n}",
            expected: ".a{background:url( data:image/svg+xml;charset=utf8,<svg a=\"1\" /> ) no-repeat}"
        ),
        Case(
            name: "a data uri inside url(\"…\") keeps its svg",
            input: ".a { background-image: url(\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'/%3E\"); }",
            expected: ".a{background-image:url(\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'/%3E\")}"
        ),
        Case(
            name: "a custom property value keeps its token spaces",
            input: ":root {\n  --custom: 1px 2px;\n}",
            expected: ":root{--custom:1px 2px}"
        ),
        Case(
            name: "a custom property value's whitespace runs collapse but never vanish",
            input: ":root {\n  --shadow: 0   1px    2px   rgba(15, 23, 42, 0.12),   0 4px 8px rgba(15, 23, 42, 0.08);\n}",
            expected: ":root{--shadow:0 1px 2px rgba(15, 23, 42, 0.12), 0 4px 8px rgba(15, 23, 42, 0.08)}"
        ),
        Case(
            name: "a custom property value holding a second colon keeps that colon's space",
            input: ":root { --pair: a: b; }",
            expected: ":root{--pair:a: b}"
        ),
        Case(
            name: "the descendant-combinator space before a pseudo-class survives",
            input: ".a :hover { color: red; }",
            expected: ".a :hover{color:red}"
        ),
        Case(
            name: "…and a compound selector's pseudo-class is unchanged",
            input: ".a:hover { color: red; }",
            expected: ".a:hover{color:red}"
        ),
        Case(
            name: "the space between a compound selector and a functional pseudo survives",
            input: ".a :not(.b) { color: red; }",
            expected: ".a :not(.b){color:red}"
        ),
        Case(
            name: "media conditions lose their colon padding but keep the keyword boundaries",
            input: "@media (min-width: 600px) and (max-width: 900px) { .a { color: red; } }",
            expected: "@media (min-width:600px) and (max-width:900px){.a{color:red}}"
        ),
        Case(
            name: "a media query list drops its comma padding",
            input: "@media screen, print { .a { color: red; } }",
            expected: "@media screen,print{.a{color:red}}"
        ),
        Case(
            name: "a supports condition loses its colon padding",
            input: "@supports (position-anchor: --a) { .a { top: 0; } }",
            expected: "@supports (position-anchor:--a){.a{top:0}}"
        ),
        Case(
            name: "a supports selector() condition keeps the descendant space",
            input: "@supports selector(.a :hover) { .a { color: red; } }",
            expected: "@supports selector(.a :hover){.a{color:red}}"
        ),
        Case(
            name: "grid tracks drop their comma padding",
            input: ".a { grid-template-columns: repeat(2, minmax(0, 1fr)); }",
            expected: ".a{grid-template-columns:repeat(2,minmax(0,1fr))}"
        ),
        Case(
            name: "the font shorthand keeps its word spaces and loses the comma's",
            input: ".a { font: 600 1rem/1.5 \"Inter\", sans-serif; }",
            expected: ".a{font:600 1rem/1.5 \"Inter\",sans-serif}"
        ),
        Case(
            name: "grid-area keeps the slash's spaces",
            input: ".zstack > * { grid-area: 1 / 1; }",
            expected: ".zstack>*{grid-area:1 / 1}"
        ),
        Case(
            name: "calc keeps the spaces around + and -",
            input: ".a { width: calc(100% - 4px); }",
            expected: ".a{width:calc(100% - 4px)}"
        ),
        Case(
            name: "calc over tokens keeps both operators' spaces",
            input: ".a { transform: translate(calc(2.5rem - 1.375rem + 0.15rem), -50%); }",
            expected: ".a{transform:translate(calc(2.5rem - 1.375rem + 0.15rem),-50%)}"
        ),
        Case(
            name: "a negative operand in calc is untouched",
            input: ".a { margin-inline-start: calc(var(--border-width) * -1); }",
            expected: ".a{margin-inline-start:calc(var(--border-width) * -1)}"
        ),
        Case(
            name: "min()/max()/clamp() lose their comma padding only",
            input: ".a { width: min(100%, max(50px, clamp(1rem, 2vw + 1rem, 3rem))); }",
            expected: ".a{width:min(100%,max(50px,clamp(1rem,2vw + 1rem,3rem)))}"
        ),
        Case(
            name: "var() loses its fallback comma's padding",
            input: ".a { gap: var(--space-2, 4px); }",
            expected: ".a{gap:var(--space-2,4px)}"
        ),
        Case(
            name: "a dark-theme attribute selector keeps its space before the descendant",
            input: "[data-theme=\"dark\"] .x { color: #fff; }",
            expected: "[data-theme=\"dark\"] .x{color:#fff}"
        ),
        Case(
            name: "an attribute selector's quoted value keeps its bytes",
            input: "a[data-x=\"a  b\"] { color: red; }",
            expected: "a[data-x=\"a  b\"]{color:red}"
        ),
        Case(
            name: "!important loses the space before the bang",
            input: ".a { color: red !important; }",
            expected: ".a{color:red!important}"
        ),
        Case(
            name: "! important collapses to !important",
            input: ".a { color: red ! important; }",
            expected: ".a{color:red!important}"
        ),
        Case(
            name: "a keyframes block keeps its percentage selectors and loses the block padding",
            input: "@keyframes spin {\n  0% { transform: rotate(0deg); }\n  100% { transform: rotate(360deg); }\n}",
            expected: "@keyframes spin{0%{transform:rotate(0deg)}100%{transform:rotate(360deg)}}"
        ),
        Case(
            name: "a keyframes block keyed by from/to stays intact",
            input: "@keyframes fade { from { opacity: 0; } to { opacity: 1; } }",
            expected: "@keyframes fade{from{opacity:0}to{opacity:1}}"
        ),
        Case(
            name: "font-face keeps its strings and its url token",
            input: "@font-face {\n  font-family: \"X Y\";\n  src: url(x.woff2) format(\"woff2\");\n}",
            expected: "@font-face{font-family:\"X Y\";src:url(x.woff2) format(\"woff2\")}"
        ),
        Case(
            name: "@property's descriptor block is declarations",
            input: "@property --x {\n  syntax: \"<length>\";\n  initial-value: 0px;\n  inherits: false;\n}",
            expected: "@property --x{syntax:\"<length>\";initial-value:0px;inherits:false}"
        ),
        Case(
            name: "an escaped character in a selector is one unit",
            input: ".a\\:hover { color: red; }",
            expected: ".a\\:hover{color:red}"
        ),
        Case(
            name: "an escaped character in a value is left alone",
            input: ".a { content: \"\\2713\"; }",
            expected: ".a{content:\"\\2713\"}"
        ),
        Case(
            name: "a selector list drops comma padding and its combinators' spaces",
            input: ".a  >  .b , .c\n  +  .d { color: red; }",
            expected: ".a>.b,.c+.d{color:red}"
        ),
        Case(
            name: "a :is() list drops comma padding",
            input: ":is(.a, .b) > .c { color: red; }",
            expected: ":is(.a,.b)>.c{color:red}"
        ),
        Case(
            name: "an nth-child An+B drops the combinator padding",
            input: ".a:nth-child(2n + 1) { color: red; }",
            expected: ".a:nth-child(2n+1){color:red}"
        ),
        Case(
            name: "the layer order statement keeps its authored comma list",
            input: "@layer webui, webui.utilities;",
            expected: "@layer webui, webui.utilities;"
        ),
        Case(
            name: "a layer block keeps its name boundary and loses the brace padding",
            input: "@layer webui {\n  .a { color: red; }\n}",
            expected: "@layer webui{.a{color:red}}"
        ),
        Case(
            name: "two adjacent rules lose the whitespace between them",
            input: ".a { color: red; }\n\n.b { color: blue; }",
            expected: ".a{color:red}.b{color:blue}"
        ),
        Case(
            name: "a double semicolon is stripped with the block-final one",
            input: ".a { color: red;; }",
            expected: ".a{color:red}"
        ),
        Case(
            name: "a trailing declaration without a semicolon is unchanged",
            input: ".a { color: red }",
            expected: ".a{color:red}"
        ),
        Case(
            name: "tabs and carriage returns collapse like spaces",
            input: ".a {\r\n\tcolor:\tred;\r\n}\r\n",
            expected: ".a{color:red}"
        ),
        Case(
            name: "a gradient with calc keeps every internal space",
            input: ".a { background: linear-gradient(90deg, transparent, #000 16px, #000 calc(100% - 16px), transparent); }",
            expected: ".a{background:linear-gradient(90deg,transparent,#000 16px,#000 calc(100% - 16px),transparent)}"
        ),
        Case(
            name: "an escaped backslash ends nothing early",
            input: ".a { content: \"\\\\\"; }",
            expected: ".a{content:\"\\\\\"}"
        ),
        // a comment is a token separator in css: dropping one between two bytes
        // that would re-tokenize as one unit leaves a single space (D-C9-H2).
        Case(
            name: "a comment between two idents leaves a space (red/**/blue)",
            input: ".a{color:red/**/blue}",
            expected: ".a{color:red blue}"
        ),
        Case(
            name: "a comment between a number and a unit leaves a space (10/**/px)",
            input: ".a{width:10/**/px}",
            expected: ".a{width:10 px}"
        ),
        Case(
            name: "a comment inside a media query prelude leaves a space (screen/**/and)",
            input: "@media screen/**/and (min-width: 600px){.a{color:red}}",
            expected: "@media screen and (min-width:600px){.a{color:red}}"
        ),
        Case(
            name: "a comment between two numbers in a custom property leaves a space (1/**/2)",
            input: ".a{--x: 1/**/2}",
            expected: ".a{--x:1 2}"
        ),
        Case(
            name: "a comment inside an ident leaves a space (u/**/rl() is not a url token)",
            input: ".a{background:u/**/rl(x.png)}",
            expected: ".a{background:u rl(x.png)}"
        ),
        Case(
            name: "a comment inside a hex color leaves a space (#ff/**/0000)",
            input: "#ff/**/0000{color:red}",
            expected: "#ff 0000{color:red}"
        ),
        Case(
            name: "a comment between a type selector's two idents leaves a space (div/**/p)",
            input: "div/**/p{color:red}",
            expected: "div p{color:red}"
        ),
        Case(
            name: "a comment between two delimiters adds nothing (.a/**/.b is .a.b)",
            input: ".a/**/.b{color:red}",
            expected: ".a.b{color:red}"
        ),
        Case(
            name: "a comment between an at-keyword and an ident leaves a space (@/**/media)",
            input: "@/**/media screen{.a{color:red}}",
            expected: "@ media screen{.a{color:red}}"
        ),
    ]

    /// the fusion matrix (D-C9-H2): every pair whose two sides could re-tokenize
    /// as one unit when the comment between them is dropped; the last two rows
    /// are the negative controls that must not gain a space.
    @Test("a dropped comment leaves a space only where the two sides could fuse")
    func commentFusionMatrix() {
        let rows: [(input: String, expected: String)] = [
            (".a{color:red/**/blue}", ".a{color:red blue}"),
            (".a{width:10/**/px}", ".a{width:10 px}"),
            ("@media screen/**/and (min-width: 600px){.a{color:red}}", "@media screen and (min-width:600px){.a{color:red}}"),
            (".a{--x: 1/**/2}", ".a{--x:1 2}"),
            (".a{background:u/**/rl(x.png)}", ".a{background:u rl(x.png)}"),
            ("#ff/**/0000{color:red}", "#ff 0000{color:red}"),
            ("div/**/p{color:red}", "div p{color:red}"),
            (".a/**/.b{color:red}", ".a.b{color:red}"),
        ]
        for row in rows {
            #expect(minifyCSS(row.input) == row.expected, "fusion row: \(row.input)")
            #expect(minifyCSS(minifyCSS(row.input)) == row.expected, "fusion row must be a fixed point: \(row.input)")
        }
        // the negative controls: the fused bytes would be a different selector
        #expect(!minifyCSS(".a/**/.b{color:red}").contains(".a .b"))
        #expect(!minifyCSS("div/**/p{color:red}").contains("divp"))
    }

    @Test("tricky cases minify to their pinned bytes", arguments: CSSMinifyTests.trickyCases)
    func trickyCase(_ item: CSSMinifyTests.Case) {
        #expect(minifyCSS(item.input) == item.expected, "case: \(item.name)")
    }

    @Test("every tricky case is a fixed point: minifying its output changes nothing")
    func trickyCasesAreFixedPoints() {
        for item in Self.trickyCases {
            let once = minifyCSS(item.input)
            #expect(minifyCSS(once) == once, "not idempotent: \(item.name)")
        }
    }

    @Test("minifying an empty or whitespace-only input yields an empty string")
    func emptyInput() {
        #expect(minifyCSS("") == "")
        #expect(minifyCSS("   \n\t\r\n  ") == "")
        #expect(minifyCSS("/* only a note */") == "")
        #expect(minifyCSS("/* unterminated note") == "")
    }

    @Test("the transform is deterministic: the same bytes in, the same bytes out")
    func deterministic() {
        let source = WebUIAssets.css
        let first = minifyCSS(source)
        let second = minifyCSS(source)
        #expect(first == second)
        // a separately-built copy of the same bytes is the same input
        let copy = String(decoding: Array(source.utf8), as: UTF8.self)
        #expect(minifyCSS(copy) == first)
    }

    @Test("the shipped sheet's minify is idempotent")
    func servedSheetIsIdempotent() {
        let served = DesignSystemAssets.minifiedCss
        #expect(minifyCSS(served) == served)
    }

    @Test("the minified sheet carries no comment, no run of whitespace, and no line break")
    func servedSheetIsClean() {
        let served = DesignSystemAssets.minifiedCss
        #expect(!served.contains("/*"))
        #expect(!served.contains("*/"))
        #expect(!served.contains("\n"))
        #expect(!served.contains("\t"))
        #expect(!served.contains("  "))
        #expect(!served.contains("; }"))
        #expect(!served.contains(";{"))
        #expect(!served.contains("{;"))
    }

    @Test("ProseGuard finds no comment in the minified sheet or in a fresh minify")
    func proseGuardIsClean() {
        let findings = ProseGuard.findings(in: DesignSystemAssets.minifiedCss, language: .css)
        #expect(findings.isEmpty, "shipped sheet carries prose: \(findings)")
        let fresh = minifyCSS(WebUIAssets.css)
        #expect(ProseGuard.findings(in: fresh, language: .css).isEmpty)
    }

    @Test("the served sheet is a fresh minify of the composed working file")
    func servedSheetMatchesFreshMinify() {
        // the composition is the asset tool's: the layer order statement, the
        // layout primitives in `webui.utilities`, then the layered sheet — with the
        // `@media (prefers-color-scheme: dark)` pass derived from the authored
        // `[data-theme="dark"]` rules before the minify (`expandDarkThemeRules`).
        let composed = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
            + CSSStylesheet(LayoutStyles.complete).markup.html
            + "\n}\n\n" + WebUIAssets.css
        let derived = expandDarkThemeRules(composed)
        let minified = minifyCSS(derived)
        #expect(DesignSystemAssets.minifiedCss == minified)
        #expect(minified.utf8.count < composed.utf8.count)
        // the derivation adds the media pass back: the working file authors dark once
        #expect(derived.utf8.count > composed.utf8.count)
    }

    @Test("the served sheet keeps every effective rule of the working file")
    func theServedSheetKeepsEveryEffectiveRule() throws {
        let composed = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
            + CSSStylesheet(LayoutStyles.complete).markup.html
            + "\n}\n\n" + WebUIAssets.css
        let derived = expandDarkThemeRules(composed)
        let minified = minifyCSS(derived)

        let before = SheetDifferential.normalized(SheetDifferential.entries(of: derived))
        let after = SheetDifferential.normalized(SheetDifferential.entries(of: minified))

        #expect(before == after, "the minified sheet changed its effective rules")
        // the differential has to actually be looking at the sheet: a parse that
        // silently produced nothing would pass the equality above.
        let rules = SheetDifferential.ruleCount(before)
        let declarations = SheetDifferential.declarationCount(before)
        #expect(rules > 2_000, "expected the whole sheet's rules, parsed \(rules)")
        #expect(declarations > 7_500, "expected the whole sheet's declarations, parsed \(declarations)")
        // the selector spaces the collapse must never touch are still there.
        #expect(after.count == before.count)
    }

    @Test("the collapse never removes a space a selector needs")
    func selectorSpacesSurvive() {
        let probes: [(String, String)] = [
            (".a .b { color: red; }", ".a .b{color:red}"),
            (".a  .b { color: red; }", ".a .b{color:red}"),
            (".a\n.b { color: red; }", ".a .b{color:red}"),
            ("[data-theme=\"dark\"] ::selection { color: #fff; }", "[data-theme=\"dark\"] ::selection{color:#fff}"),
            ("html[data-x] :has(>[data-anchor]) { color: red; }", "html[data-x] :has(>[data-anchor]){color:red}"),
        ]
        for (input, expected) in probes {
            #expect(minifyCSS(input) == expected, "selector space lost in: \(input)")
        }
        // the served sheet still names a descendant pseudo-class
        #expect(DesignSystemAssets.minifiedCss.contains("[data-theme=\"dark\"] ::selection{"))
        #expect(DesignSystemAssets.minifiedCss.contains("] :has(>"))
    }

    @Test("the minifier is a function of the input only: no state survives a call")
    func statelessAcrossCalls() {
        let a = minifyCSS(".a :hover { color: red; }")
        _ = minifyCSS("@media (min-width: 1px) { .b :hover { content: \"  \"; } }")
        let b = minifyCSS(".a :hover { color: red; }")
        #expect(a == b)
    }
}

// MARK: - the test's own rule reader
//
// a second, independent reader of both sides: it parses a stylesheet into
// statements, rules (selector + declaration list) and grouping blocks, then
// normalises only what the css grammar calls insignificant — a whitespace run
// to one space, the padding around `,` and selector combinators, the padding
// around a declaration's `:` and `!`, the edges of `(` `)`. it never drops a
// space before a selector's `:`, so a minifier that fused `.a :hover` into
// `.a:hover` fails the equality.

private enum SheetDifferential {

    indirect enum Entry: Equatable {
        /// an at-rule statement: `@layer a, b;`
        case statement(String)
        /// a leaf block: a selector (or a declaration at-rule prelude) and its body
        case rule(prelude: String, body: String)
        /// a grouping at-rule: its prelude and its children
        case group(prelude: String, children: [Entry])
    }

    indirect enum Normalized: Equatable {
        case statement(String)
        case rule(selector: String, declarations: [String])
        case group(prelude: String, children: [Normalized])
    }

    /// at-rules whose block holds rules (or keyframe rules) rather than
    /// declarations.
    static let groupingAtRules: Set<String> = [
        "layer", "media", "supports", "container", "scope", "starting-style", "document",
        "keyframes", "-webkit-keyframes", "-moz-keyframes", "-o-keyframes",
    ]

    // MARK: parse

    static func entries(of css: String) -> [Entry] {
        let chars = Array(stripComments(css))
        var index = 0
        return scan(chars, &index, stopAtClose: false)
    }

    /// the css without its `/* … */` comments — the working file carries designer
    /// notes the minified form does not, and the differential compares the rules
    /// the bytes express, not the notes.
    static func stripComments(_ css: String) -> String {
        let chars = Array(css)
        var out = ""
        out.reserveCapacity(chars.count)
        var index = 0
        var quote: Character?
        while index < chars.count {
            let c = chars[index]
            if let q = quote {
                out.append(c)
                if c == "\\", index + 1 < chars.count {
                    out.append(chars[index + 1])
                    index += 2
                    continue
                }
                if c == q { quote = nil }
                index += 1
                continue
            }
            if c == "\"" || c == "'" {
                quote = c
                out.append(c)
                index += 1
                continue
            }
            if c == "/", index + 1 < chars.count, chars[index + 1] == "*" {
                var cursor = index + 2
                while cursor + 1 < chars.count {
                    if chars[cursor] == "*", chars[cursor + 1] == "/" {
                        cursor += 2
                        break
                    }
                    cursor += 1
                }
                index = cursor
                continue
            }
            out.append(c)
            index += 1
        }
        return out
    }

    private static func scan(_ chars: [Character], _ index: inout Int, stopAtClose: Bool) -> [Entry] {
        var entries: [Entry] = []
        var prelude = ""
        var parens = 0
        var brackets = 0
        var quote: Character?
        while index < chars.count {
            let c = chars[index]
            index += 1
            if let q = quote {
                prelude.append(c)
                if c == "\\", index < chars.count {
                    prelude.append(chars[index])
                    index += 1
                } else if c == q {
                    quote = nil
                }
                continue
            }
            switch c {
            case "\"", "'":
                quote = c
                prelude.append(c)
            case "\\":
                prelude.append(c)
                if index < chars.count {
                    prelude.append(chars[index])
                    index += 1
                }
            case "(":
                parens += 1
                prelude.append(c)
            case ")":
                parens = max(0, parens - 1)
                prelude.append(c)
            case "[":
                brackets += 1
                prelude.append(c)
            case "]":
                brackets = max(0, brackets - 1)
                prelude.append(c)
            case "{":
                let head = prelude
                prelude = ""
                parens = 0
                brackets = 0
                if isGrouping(head) {
                    let children = scan(chars, &index, stopAtClose: true)
                    entries.append(.group(prelude: head, children: children))
                } else {
                    let body = leafBody(chars, &index)
                    entries.append(.rule(prelude: head, body: body))
                }
            case "}":
                if stopAtClose { return entries }
                prelude = ""
                parens = 0
                brackets = 0
            case ";":
                if parens == 0, brackets == 0, !collapse(prelude).isEmpty {
                    entries.append(.statement(prelude))
                    prelude = ""
                } else {
                    prelude.append(c)
                }
            default:
                prelude.append(c)
            }
        }
        return entries
    }

    /// the body of a leaf block: everything up to its matching `}`.
    private static func leafBody(_ chars: [Character], _ index: inout Int) -> String {
        var body = ""
        var depth = 1
        var quote: Character?
        while index < chars.count {
            let c = chars[index]
            index += 1
            if let q = quote {
                body.append(c)
                if c == "\\", index < chars.count {
                    body.append(chars[index])
                    index += 1
                } else if c == q {
                    quote = nil
                }
                continue
            }
            if c == "\"" || c == "'" {
                quote = c
                body.append(c)
                continue
            }
            if c == "\\" {
                body.append(c)
                if index < chars.count {
                    body.append(chars[index])
                    index += 1
                }
                continue
            }
            if c == "{" { depth += 1 }
            if c == "}" {
                depth -= 1
                if depth == 0 { return body }
            }
            body.append(c)
        }
        return body
    }

    private static func isGrouping(_ prelude: String) -> Bool {
        let trimmed = collapse(prelude)
        guard trimmed.hasPrefix("@") else { return false }
        var name = ""
        for c in trimmed.dropFirst() {
            if c.isLetter || c == "-" { name.append(c) } else { break }
        }
        return groupingAtRules.contains(name.lowercased())
    }

    // MARK: normalise

    static func normalized(_ entries: [Entry]) -> [Normalized] {
        entries.map(normalize)
    }

    private static func normalize(_ entry: Entry) -> Normalized {
        switch entry {
        case .statement(let text):
            return .statement(join(tokens(text), dropAround: [",", ";", ":", "(", ")", "!", ">", "+", "~"]))
        case .group(let prelude, let children):
            return .group(
                prelude: join(tokens(prelude), dropAround: [",", ":", "(", ")", ">", "+", "~", "!"]),
                children: children.map(normalize)
            )
        case .rule(let prelude, let body):
            let trimmed = collapse(prelude)
            let selector: String
            if trimmed.hasPrefix("@") {
                selector = join(tokens(prelude), dropAround: [",", ":", "(", ")", ">", "+", "~", "!"])
            } else {
                // a selector: only the comma and the combinators drop their
                // padding — never `:` (the descendant space before a
                // pseudo-class is a different selector)
                selector = join(tokens(prelude), dropAround: [",", ">", "+", "~", "(", ")"])
            }
            return .rule(selector: selector, declarations: declarations(in: body))
        }
    }

    /// a declaration body split into `name:value` strings, each side normalised.
    private static func declarations(in body: String) -> [String] {
        var result: [String] = []
        for part in split(body, on: [";"]) {
            let trimmed = collapse(part)
            if trimmed.isEmpty { continue }
            guard let colon = firstTopLevel(part, character: ":") else {
                result.append(trimmed)
                continue
            }
            let name = collapse(String(part[part.startIndex..<colon]))
            let value = String(part[part.index(after: colon)...])
            if name.hasPrefix("--") {
                // a custom property's value is a token stream: only its runs
                // collapse
                result.append("\(name):\(collapse(value))")
            } else {
                let normalized = join(
                    tokens(value),
                    dropAround: [",", "(", ")", "!", ":", ">", "~"]
                )
                result.append("\(name):\(normalized)")
            }
        }
        return result
    }

    // MARK: tokens

    /// one significant token: a quoted string, a `url(…)`, a run of word bytes,
    /// or a single punctuation character.
    private static func tokens(_ text: String) -> [(text: String, spaceBefore: Bool)] {
        let chars = Array(text)
        var out: [(text: String, spaceBefore: Bool)] = []
        var index = 0
        var sawSpace = false
        func isPunctuation(_ c: Character) -> Bool {
            ",;:()[]!>+~".contains(c)
        }
        func isWordByte(_ c: Character) -> Bool {
            !c.isWhitespace && !isPunctuation(c) && c != "\"" && c != "'"
        }
        while index < chars.count {
            let c = chars[index]
            if c.isWhitespace {
                sawSpace = true
                index += 1
                continue
            }
            if c == "\"" || c == "'" {
                var token = String(c)
                index += 1
                while index < chars.count {
                    let d = chars[index]
                    token.append(d)
                    index += 1
                    if d == "\\", index < chars.count {
                        token.append(chars[index])
                        index += 1
                        continue
                    }
                    if d == c { break }
                }
                out.append((token, sawSpace && !out.isEmpty))
                sawSpace = false
                continue
            }
            if isPunctuation(c) {
                out.append((String(c), sawSpace && !out.isEmpty))
                sawSpace = false
                index += 1
                continue
            }
            // a word — a `url(…)`, a `calc(…)` name, a hash, a dimension, a class
            var token = ""
            while index < chars.count, isWordByte(chars[index]) {
                token.append(chars[index])
                index += 1
            }
            if token.lowercased() == "url", index < chars.count, chars[index] == "(" {
                // the whole url token is one unit: its content is data
                var depth = 0
                var quote: Character?
                while index < chars.count {
                    let d = chars[index]
                    token.append(d)
                    index += 1
                    if let q = quote {
                        if d == "\\", index < chars.count {
                            token.append(chars[index])
                            index += 1
                        } else if d == q {
                            quote = nil
                        }
                        continue
                    }
                    if d == "\"" || d == "'" { quote = d; continue }
                    if d == "(" { depth += 1 }
                    if d == ")" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                }
            }
            out.append((token, sawSpace && !out.isEmpty))
            sawSpace = false
        }
        return out
    }

    private static func join(_ tokens: [(text: String, spaceBefore: Bool)], dropAround: Set<String>) -> String {
        var out = ""
        var previous: String?
        for token in tokens {
            let keeps = token.spaceBefore && previous != nil
                && !dropAround.contains(token.text)
                && !(previous.map { dropAround.contains($0) } ?? false)
            if keeps { out.append(" ") }
            out.append(token.text)
            previous = token.text
        }
        return out
    }

    // MARK: counts

    static func ruleCount(_ entries: [Normalized]) -> Int {
        var count = 0
        for entry in entries {
            switch entry {
            case .statement: break
            case .rule: count += 1
            case .group(_, let children): count += ruleCount(children)
            }
        }
        return count
    }

    static func declarationCount(_ entries: [Normalized]) -> Int {
        var count = 0
        for entry in entries {
            switch entry {
            case .statement: break
            case .rule(_, let declarations): count += declarations.count
            case .group(_, let children): count += declarationCount(children)
            }
        }
        return count
    }

    // MARK: text helpers

    static func collapse(_ text: String) -> String {
        var out = ""
        var pendingSpace = false
        for c in text {
            if c.isWhitespace {
                pendingSpace = true
                continue
            }
            if pendingSpace, !out.isEmpty { out.append(" ") }
            pendingSpace = false
            out.append(c)
        }
        return out
    }

    private static func firstTopLevel(_ text: String, character: Character) -> String.Index? {
        var index = text.startIndex
        var parens = 0
        var brackets = 0
        var quote: Character?
        while index < text.endIndex {
            let c = text[index]
            if let q = quote {
                if c == "\\" {
                    index = text.index(after: index)
                    if index < text.endIndex { index = text.index(after: index) }
                    continue
                }
                if c == q { quote = nil }
                index = text.index(after: index)
                continue
            }
            if c == "\"" || c == "'" {
                quote = c
            } else if c == "(" {
                parens += 1
            } else if c == ")" {
                parens = max(0, parens - 1)
            } else if c == "[" {
                brackets += 1
            } else if c == "]" {
                brackets = max(0, brackets - 1)
            } else if c == character, parens == 0, brackets == 0 {
                return index
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func split(_ text: String, on separators: Set<Character>) -> [String] {
        var parts: [String] = []
        var current = ""
        var parens = 0
        var brackets = 0
        var quote: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            if let q = quote {
                current.append(c)
                if c == "\\" {
                    index = text.index(after: index)
                    if index < text.endIndex {
                        current.append(text[index])
                        index = text.index(after: index)
                    }
                    continue
                }
                if c == q { quote = nil }
                index = text.index(after: index)
                continue
            }
            if c == "\"" || c == "'" {
                quote = c
                current.append(c)
            } else if c == "(" {
                parens += 1
                current.append(c)
            } else if c == ")" {
                parens = max(0, parens - 1)
                current.append(c)
            } else if c == "[" {
                brackets += 1
                current.append(c)
            } else if c == "]" {
                brackets = max(0, brackets - 1)
                current.append(c)
            } else if separators.contains(c), parens == 0, brackets == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(c)
            }
            index = text.index(after: index)
        }
        parts.append(current)
        return parts
    }
}
