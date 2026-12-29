// MARK: - CSS rule reachability
//
// the sheet is written for every component the design system can render; a page
// renders a few dozen of them. the gap between those two facts is dead weight a
// client pays for — measured at ~1,800 class selectors in the shipped sheet
// against the ~300 one page reaches.
//
// this pruner removes the rules a page cannot reach, and only those. it is a
// structural pass, not a minifier: a kept rule's declaration text is copied
// byte for byte, and the cascade order of the surviving rules is the order they
// had in the input.
//
// the preservation rules, each of which a test pins:
//
//   - a rule whose selector names no class is kept. `:root`, `html`, `body`,
//     `*`, `[data-theme]` and the layer-order statements are the sheet's
//     structure, not a component's style — pruning them would change the
//     document, not shrink it.
//   - a rule is kept when at least one complex selector in its list can still
//     match: every class that selector names (outside `:not()`) must be
//     *reachable* — named in the used set (see `Reachability`) — and every
//     `:is()`/`:where()` branch must have one alternative that is reachable. an
//     element matches a complex selector only when it carries all of that
//     selector's classes, so requiring all of them is the exact test, not an
//     approximation. the test is class-exact: `card` reaches the `card` rules
//     and nothing else — a `card__title` or `card--flat` rule survives only when
//     that token is named (a page declares what it renders; the framework's
//     explicit runtime-state table names the classes it applies after the first
//     paint — see `DesignSystemAssets.runtimeStateClasses`).
//   - a class inside `:not()` never disqualifies a selector: `.card:not(.flat)`
//     still matches a plain `.card`, so ignoring the negation is the safe
//     direction (it can only keep too much, never drop a live rule).
//   - `@layer`, `@media`, `@supports`, `@container`, `@scope` and
//     `@starting-style` wrappers survive with their pruned children; their
//     preludes are never rewritten, so layer order and conditions stay exactly
//     as authored.
//   - `@keyframes`, `@font-face`, `@property` and `@page` blocks are kept whole:
//     their contents are not selector-gated (an inline `style=` or a script can
//     name a keyframe), so reachability cannot be decided here.
//   - custom-property closure: a pruned rule that declares a `--token` a
//     surviving rule still reads with `var()` is kept, transitively. dropping it
//     would silently change the surviving rule's computed value — the one way a
//     structural prune could alter semantics without touching a selector.

/// what a prune kept, dropped, and why — the numbers the build records so a
/// sheet that quietly stopped declaring a component is visible in the manifest.
public struct CSSPruneOutcome: Sendable, Equatable {
    /// the pruned stylesheet.
    public let css: String
    /// qualified rules kept, at every nesting depth.
    public let keptRules: Int
    /// qualified rules dropped.
    public let droppedRules: Int
    /// complex selectors kept. a selector list survives whole when any branch
    /// reaches, so `kept + dropped` is the branch count, not the rule count.
    public let keptSelectors: Int
    /// complex selectors dropped.
    public let droppedSelectors: Int
    /// rules kept only because a surviving rule reads a custom property they declare.
    public let retainedForTokens: Int
    /// bytes in, bytes out — the two numbers a budget row reports.
    public let inputBytes: Int
    public let outputBytes: Int

    public init(
        css: String, keptRules: Int, droppedRules: Int, keptSelectors: Int,
        droppedSelectors: Int, retainedForTokens: Int, inputBytes: Int, outputBytes: Int
    ) {
        self.css = css
        self.keptRules = keptRules
        self.droppedRules = droppedRules
        self.keptSelectors = keptSelectors
        self.droppedSelectors = droppedSelectors
        self.retainedForTokens = retainedForTokens
        self.inputBytes = inputBytes
        self.outputBytes = outputBytes
    }

    /// kept ÷ total rules, in [0, 1].
    public var keptFraction: Double {
        let total = keptRules + droppedRules
        return total == 0 ? 1 : Double(keptRules) / Double(total)
    }
}

// MARK: - CSSRulePruner

public enum CSSRulePruner {

    /// prune `css` to the rules `usedClasses` can reach.
    ///
    /// an empty `usedClasses` set is a legitimate input — a page that declares
    /// no class gets the structural rules and the token blocks, nothing else.
    /// a caller that has no declaration at all must not call this: the
    /// fallback is the untouched sheet (see `Assets`/`DesignSystemAssets`).
    public static func pruning(_ css: String, usedClasses: Set<String>) -> CSSPruneOutcome {
        let clean = strippingComments(css)
        var items = Parser(clean).parse()
        // phase 1 — selector reachability
        //
        // reachability is class-exact: a rule survives only when every class its
        // selector names is in `usedClasses`. the page's declaration names the
        // classes its first paint renders, and the framework's explicit
        // runtime-state table (`DesignSystemAssets.runtimeStateClasses` / the
        // keyed families) names the classes it applies after that paint — so the
        // used set carries every token the sheet must style, and the prune keeps
        // exactly the rules that set can reach. `.card` keeps the `.card` rules;
        // `.card__title` survives only when it is named.
        let reach = Reachability(classes: usedClasses)
        for index in items.indices {
            guard case .rule(let prelude, _) = items[index].kind else { continue }
            let verdict = SelectorList.reach(prelude, used: reach)
            items[index].keep = verdict.keeps
            items[index].keptSelectors = verdict.kept
            items[index].droppedSelectors = verdict.dropped
        }
        // phase 2 — custom-property closure over the surviving rules
        let retained = retainTokenDeclarations(in: &items)
        // phase 3 — emit in authored order
        var out: [String] = []
        var keptRules = 0
        var droppedRules = 0
        var keptSelectors = 0
        var droppedSelectors = 0
        for item in items {
            switch item.kind {
            case .verbatim(let text):
                out.append(String(text))
            case .groupOpen(let text):
                out.append(String(text) + " {")
            case .groupClose:
                out.append("}")
            case .rule(let prelude, let body):
                if item.keep {
                    keptRules += 1
                    keptSelectors += item.keptSelectors
                    droppedSelectors += item.droppedSelectors
                    // the declaration text is copied, not rewritten: only its
                    // outer whitespace goes, so a minified body stays minified
                    // and a hand-written one keeps its inner layout.
                    out.append(String(prelude) + "{" + body.trimmedEdges + "}")
                } else {
                    droppedRules += 1
                    droppedSelectors += item.droppedSelectors
                }
            }
        }
        let joined = out.joined(separator: "\n")
        return CSSPruneOutcome(
            css: joined,
            keptRules: keptRules,
            droppedRules: droppedRules,
            keptSelectors: keptSelectors,
            droppedSelectors: droppedSelectors,
            retainedForTokens: retained,
            inputBytes: css.utf8.count,
            outputBytes: joined.utf8.count
        )
    }

    // MARK: - class extraction

    /// the class vocabulary a stylesheet's rules style: every class token in a
    /// qualified-rule selector outside attribute selectors, quoted strings and
    /// the negating/relational functional pseudo-classes (`:not()`, `:has()`).
    ///
    /// a class token decodes its css escapes (`\:`, `\/`, `\31 `…) so an
    /// escaped selector class is the same string a markup `class="…"` token
    /// is, and the arguments of `:is()`/`:where()` (and their `:matches()`/
    /// `:any()` aliases) are read in: those selectors style the element the
    /// argument names, so a class reachable only through them belongs to the
    /// vocabulary. a class inside `:not()` or `:has()` is still excluded — it
    /// is a condition, not a subject the rule styles.
    ///
    /// this is the selector-side door onto the same parser the pruner uses, so
    /// the set a `Sheet` carries and the bytes it ships come from one pass over
    /// one grammar. deterministic: the parse is a single authored-order pass
    /// and the result is a set.
    package static func classNames(in css: String) -> Set<String> {
        let clean = strippingComments(css)
        let items = Parser(clean).parse()
        var classes = Set<String>()
        for item in items {
            guard case .rule(let prelude, _) = item.kind else { continue }
            selectorClasses(prelude, into: &classes)
        }
        return classes
    }

    /// collect the top-level class tokens of one selector list.
    static func selectorClasses(_ selector: Substring, into classes: inout Set<String>) {
        var i = selector.startIndex
        while i < selector.endIndex {
            let c = selector[i]
            if c == "[" {
                guard let close = SelectorList.matching(selector, from: i, open: "[", close: "]") else { return }
                i = selector.index(after: close)
                continue
            }
            if c == "\"" || c == "'" {
                var j = selector.index(after: i)
                while j < selector.endIndex, selector[j] != c { j = selector.index(after: j) }
                i = j < selector.endIndex ? selector.index(after: j) : j
                continue
            }
            if c == ":" {
                let j = selector.index(after: i)
                if j < selector.endIndex, selector[j] == ":" {
                    i = selector.index(after: j)
                    continue
                }
                var pseudo = ""
                var k = j
                while k < selector.endIndex, selector[k].isLetter || selector[k] == "-" {
                    pseudo.append(selector[k])
                    k = selector.index(after: k)
                }
                if k < selector.endIndex, selector[k] == "(" {
                    guard let close = SelectorList.matching(selector, from: k, open: "(", close: ")") else { return }
                    let inner = selector[selector.index(after: k)..<close]
                    switch pseudo.lowercased() {
                    case "is", "where", "matches", "any":
                        selectorClasses(inner, into: &classes)
                    default:
                        break
                    }
                    i = selector.index(after: close)
                    continue
                }
                i = k
                continue
            }
            if c == "." {
                let start = selector.index(after: i)
                guard start < selector.endIndex, isClassNameStart(selector[start]) else { i = start; continue }
                let parsed = className(selector, from: start)
                if !parsed.name.isEmpty { classes.insert(parsed.name) }
                i = parsed.end
                continue
            }
            i = selector.index(after: i)
        }
    }

    /// read one class name at `start` (just past the `.`), decoding css escapes
    /// so `sm\:flex` is `sm:flex`, `grid-cols-\[1fr_2fr\]` is
    /// `grid-cols-[1fr_2fr]` and `\31 0` is `10` — the string the markup
    /// scanner reads off `class="…"`. returns the name and the index just past
    /// it (the name is empty when no name byte or escape starts there).
    static func className(
        _ selector: Substring, from start: Substring.Index
    ) -> (name: String, end: Substring.Index) {
        var index = start
        var name = ""
        while index < selector.endIndex {
            let character = selector[index]
            if character == "\\" {
                guard let escaped = escape(selector, at: index) else { break }
                name.append(escaped.character)
                index = escaped.end
                continue
            }
            guard isClassByte(character) else { break }
            name.append(character)
            index = selector.index(after: index)
        }
        return (name, index)
    }

    /// one css escape at the `\` at `start`: `\` + a 1–6 hex-digit run + one
    /// optional whitespace is that code point (a zero, surrogate or
    /// out-of-range value is the replacement character); `\` + any other
    /// character is that character. nil when nothing follows the backslash.
    static func escape(
        _ text: Substring, at start: Substring.Index
    ) -> (character: Character, end: Substring.Index)? {
        let index = text.index(after: start)
        guard index < text.endIndex else { return nil }
        var hex = ""
        var cursor = index
        while cursor < text.endIndex, hex.count < 6, isHexDigit(text[cursor]) {
            hex.append(text[cursor])
            cursor = text.index(after: cursor)
        }
        if !hex.isEmpty {
            // one whitespace byte after the hex run terminates the escape
            if cursor < text.endIndex,
                text[cursor] == " " || text[cursor] == "\t" || text[cursor] == "\n"
                    || text[cursor] == "\r" || text[cursor] == "\u{0C}"
            {
                cursor = text.index(after: cursor)
            }
            let value = UInt32(hex, radix: 16) ?? 0xFFFD
            let replacement: UnicodeScalar = "\u{FFFD}"
            guard value != 0, value <= 0x10FFFF, !(value >= 0xD800 && value <= 0xDFFF),
                let scalar = UnicodeScalar(value)
            else {
                return (Character(replacement), cursor)
            }
            return (Character(scalar), cursor)
        }
        let character = text[index]
        return (character, text.index(after: index))
    }

    private static func isHexDigit(_ c: Character) -> Bool {
        guard c.isASCII else { return false }
        return c.isNumber || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")
    }

    /// a class name opens on a letter, `_`, a non-ascii byte or an escape
    /// (`.\31 0` is the class `10`).
    private static func isClassNameStart(_ c: Character) -> Bool {
        c == "\\" || c == "_" || c.isLetter || (c.unicodeScalars.first.map { $0.value >= 0x80 } ?? false)
    }

    private static func isClassByte(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-" || c == "_"
            || (c.unicodeScalars.first.map { $0.value >= 0x80 } ?? false)
    }

    // MARK: - token closure

    /// keep any dropped rule that declares a custom property a surviving rule
    /// reads, transitively. a re-kept rule's own reads join the worklist, which
    /// is why this runs to a fixpoint rather than one pass.
    private static func retainTokenDeclarations(in items: inout [Item]) -> Int {
        var retained = 0
        while true {
            var reads = Set<String>()
            var declared = Set<String>()
            for item in items where item.keep {
                guard case .rule(_, let body) = item.kind else { continue }
                collectReads(body, into: &reads)
                collectDeclarations(body, into: &declared)
            }
            var keptAnother = false
            for index in items.indices where !items[index].keep {
                guard case .rule(_, let body) = items[index].kind else { continue }
                var declares = Set<String>()
                collectDeclarations(body, into: &declares)
                guard !declares.isDisjoint(with: reads.subtracting(declared)) else { continue }
                items[index].keep = true
                retained += 1
                keptAnother = true
            }
            if !keptAnother { return retained }
        }
    }

    /// the next `var(` occurrence at or after `from`, as a range of its end.
    /// `Substring` has no `range(of:)` off Foundation, and the wire leaf is
    /// Foundation-free, so the scan is explicit.
    private static func findVarCall(
        in body: Substring, from start: Substring.Index
    ) -> Range<Substring.Index>? {
        var i = start
        while i < body.endIndex {
            guard body[i] == "v", i < body.endIndex else {
                i = body.index(after: i)
                continue
            }
            var j = body.index(after: i)
            var matched = true
            for expected in ["a", "r", "("] {
                guard j < body.endIndex, body[j] == Character(expected) else {
                    matched = false
                    break
                }
                j = body.index(after: j)
            }
            if matched { return i..<j }
            i = body.index(after: i)
        }
        return nil
    }

    /// `var(--name` references in a declaration body, with an optional fallback —
    /// `var(--x, 4px)` still reads `--x` whenever it is defined.
    private static func collectReads(_ body: Substring, into reads: inout Set<String>) {
        var i = body.startIndex
        while let found = findVarCall(in: body, from: i) {
            var j = found.upperBound
            while j < body.endIndex, body[j] == " " || body[j] == "\t" || body[j] == "\n" {
                j = body.index(after: j)
            }
            guard j < body.endIndex, body[j] == "-",
                  body.index(after: j) < body.endIndex, body[body.index(after: j)] == "-"
            else {
                i = found.upperBound
                continue
            }
            var k = body.index(after: body.index(after: j))
            var name = "--"
            while k < body.endIndex, isNameByte(body[k]) {
                name.append(body[k])
                k = body.index(after: k)
            }
            if name.count > 2 { reads.insert(name) }
            i = found.upperBound
        }
    }

    /// custom properties a rule *declares* (`--name:` at a declaration boundary).
    private static func collectDeclarations(_ body: Substring, into declared: inout Set<String>) {
        var i = body.startIndex
        while i < body.endIndex {
            guard body[i] == "-", i < body.endIndex else {
                i = body.index(after: i)
                continue
            }
            // a declaration starts at the body start, after `;`, or after `{`
            // (a nested block's first declaration). anything else is a value.
            let previous = i == body.startIndex ? nil : body[body.index(before: i)]
            let atBoundary = previous == nil
                || previous == ";"
                || previous == "{"
                || previous == " "
                || previous == "\t"
                || previous == "\n"
            guard atBoundary,
                  let name = declarationName(body, at: i)
            else {
                i = body.index(after: i)
                continue
            }
            declared.insert(name)
            i = body.index(after: i)
        }
    }

    /// parses `--name:` at `i`; nil when the `--` is a `var()` reference or a
    /// value fragment rather than a declaration.
    private static func declarationName(_ body: Substring, at i: Substring.Index) -> String? {
        var j = body.index(after: i)
        guard j < body.endIndex, body[j] == "-" else { return nil }
        j = body.index(after: j)
        var name = "--"
        while j < body.endIndex, isNameByte(body[j]) {
            name.append(body[j])
            j = body.index(after: j)
        }
        guard name.count > 2 else { return nil }
        while j < body.endIndex, body[j] == " " || body[j] == "\t" {
            j = body.index(after: j)
        }
        guard j < body.endIndex, body[j] == ":" else { return nil }
        return name
    }

    private static func isNameByte(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-" || c == "_"
    }

    // MARK: - comments

    /// drop `/* … */` runs before parsing: a note may carry a brace, and the
    /// parser must never see one. an unterminated comment is dropped to the end
    /// (the minifier's contract: shipped bytes carry no prose).
    static func strippingComments(_ css: String) -> String {
        var out = ""
        out.reserveCapacity(css.utf8.count)
        var i = css.startIndex
        while i < css.endIndex {
            let c = css[i]
            if c == "/", css.index(after: i) < css.endIndex, css[css.index(after: i)] == "*" {
                var j = css.index(after: css.index(after: i))
                while j < css.endIndex {
                    if css[j] == "*", css.index(after: j) < css.endIndex,
                       css[css.index(after: j)] == "/" {
                        j = css.index(after: css.index(after: j))
                        break
                    }
                    j = css.index(after: j)
                }
                i = j
                continue
            }
            out.append(c)
            i = css.index(after: i)
        }
        return out
    }

    // MARK: - items

    /// one flat, ordered item of a stylesheet. keeping the tree flat is what
    /// makes the rebuild a single pass in authored order — a nested
    /// representation would have to re-walk to place a re-kept rule back where
    /// it was written, and cascade order is exactly that position.
    struct Item {
        enum Kind {
            /// a `@layer a, b;` statement, a `@keyframes`/`@font-face` block, or
            /// anything else copied through untouched.
            case verbatim(Substring)
            /// the prelude of a grouping at-rule (`@layer webui {`, `@media … {`).
            case groupOpen(Substring)
            /// the matching `}` of a grouping at-rule.
            case groupClose(Substring)
            /// a qualified rule: selector(s) and the raw declaration text.
            case rule(prelude: Substring, body: Substring)
        }

        var kind: Kind
        var keep: Bool = true
        var keptSelectors: Int = 0
        var droppedSelectors: Int = 0
    }

    // MARK: - parser

    /// a byte scanner, not a regex: the sheet is ~340 KB and a rule-level parse
    /// runs at build time on every target that embeds it.
    struct Parser {
        let text: Substring

        init(_ text: String) { self.text = Substring(text) }

        /// grouping at-rules whose body contains rules, not declarations.
        private static let groupingAtRules: Set<String> = [
            "layer", "media", "supports", "container", "scope", "starting-style", "document",
        ]

        func parse() -> [Item] {
            var items: [Item] = []
            var pending = text.startIndex
            var i = text.startIndex
            // a `{`/`}`/`;` inside a quoted string or inside parens is data, not
            // structure: the sheet carries `url("data:image/svg+xml,…;…")`, whose
            // semicolons would otherwise split a rule apart.
            var quote: Character? = nil
            var depth = 0
            while i < text.endIndex {
                if let active = quote {
                    if text[i] == active { quote = nil }
                    i = text.index(after: i)
                    continue
                }
                switch text[i] {
                case "\"", "'":
                    quote = text[i]
                    i = text.index(after: i)
                case "(":
                    depth += 1
                    i = text.index(after: i)
                case ")":
                    depth = max(0, depth - 1)
                    i = text.index(after: i)
                case "{" where depth == 0:
                    let prelude = text[pending..<i]
                    guard let close = matchingBrace(from: i) else {
                        // unbalanced input: copy the rest verbatim rather than
                        // guessing. a build gate fails elsewhere; the pruner stays
                        // total so a hand-edited sheet cannot crash a build.
                        items.append(Item(kind: .verbatim(text[pending..<text.endIndex])))
                        return items
                    }
                    let bodyStart = text.index(after: i)
                    let body = text[bodyStart..<close]
                    let trimmedPrelude = trimming(prelude)
                    if isGrouping(trimmedPrelude) {
                        items.append(Item(kind: .groupOpen(trimmedPrelude)))
                        let inner = Parser(String(body))
                        items.append(contentsOf: inner.parse())
                        items.append(Item(kind: .groupClose("}")))
                    } else if trimmedPrelude.hasPrefix("@") {
                        // a verbatim block is copied with its edges trimmed: the
                        // whitespace between items is the emitter's business, and
                        // keeping the source's would grow on every re-prune
                        // (idempotence is a test).
                        items.append(Item(kind: .verbatim(trimming(text[pending..<text.index(after: close)]))))
                    } else {
                        var rule = Item(kind: .rule(prelude: trimmedPrelude, body: body))
                        rule.keep = true
                        items.append(rule)
                    }
                    i = text.index(after: close)
                    pending = i
                case ";" where depth == 0:
                    let statement = trimming(text[pending...i])
                    if !statement.isEmpty {
                        items.append(Item(kind: .verbatim(statement)))
                    }
                    i = text.index(after: i)
                    pending = i
                default:
                    i = text.index(after: i)
                }
            }
            let tail = trimming(text[pending..<text.endIndex])
            if !tail.isEmpty {
                items.append(Item(kind: .verbatim(tail)))
            }
            return items
        }

        /// `@media (…)` and friends: the body holds rules. `@keyframes`,
        /// `@font-face`, `@property`, `@page`, `@counter-style` hold
        /// declarations or keyframe selectors and are copied whole.
        private func isGrouping(_ prelude: Substring) -> Bool {
            guard prelude.hasPrefix("@") else { return false }
            var name = ""
            var i = prelude.index(after: prelude.startIndex)
            while i < prelude.endIndex, prelude[i].isLetter || prelude[i] == "-" {
                name.append(prelude[i])
                i = prelude.index(after: i)
            }
            return Self.groupingAtRules.contains(name.lowercased())
        }

        /// the index of the `}` matching the `{` at `open`, or nil when the
        /// sheet is unbalanced.
        private func matchingBrace(from open: Substring.Index) -> Substring.Index? {
            var depth = 0
            var i = open
            var quote: Character? = nil
            while i < text.endIndex {
                if let active = quote {
                    if text[i] == active { quote = nil }
                    i = text.index(after: i)
                    continue
                }
                switch text[i] {
                case "\"", "'": quote = text[i]
                case "{": depth += 1
                case "}":
                    depth -= 1
                    if depth == 0 { return i }
                default: break
                }
                i = text.index(after: i)
            }
            return nil
        }

        private func trimming(_ slice: Substring) -> Substring {
            var start = slice.startIndex
            var end = slice.endIndex
            while start < end, isSpace(slice[start]) { start = slice.index(after: start) }
            while start < end, isSpace(slice[slice.index(before: end)]) { end = slice.index(before: end) }
            return slice[start..<end]
        }

        private func isSpace(_ c: Character) -> Bool {
            c == " " || c == "\t" || c == "\n" || c == "\r"
        }
    }
}

// MARK: - selectors

/// what a page declared, in the form the selector test consumes: the class
/// names themselves.
///
/// reachability is **class-exact**: declaring `button` reaches the `button`
/// rules and nothing else. the BEM family closure this type used to carry
/// (`button` → `button--danger`, `card` → `card__body`) over-kept whole
/// component families on every shard — measured at 10–20 KB on the shipped
/// sheet — so the closure is gone. the framework's literal-emitted classes are
/// carried by the explicit runtime table instead — `runtimeFlatClasses` for the
/// families with no first-paint witness and `runtimeFamilies` for the keyed
/// families whose witness the page declares (see `DesignSystemAssets`, which
/// aliases both) — so every literal-emitted token is reachable while a class
/// the framework never emits stays class-exact.
///
/// ``stems`` and ``stem(of:)`` remain as the family-stem vocabulary (a BEM
/// token's stem is everything before the first `__` or `--`) for source
/// compatibility; ``contains(_:)`` no longer consults them.
public struct Reachability: Sendable, Equatable {
    public let classes: Set<String>
    public let stems: Set<String>

    public init(classes: Set<String>) {
        self.classes = classes
        self.stems = Set(classes.map(Self.stem(of:)))
    }

    /// whether a selector's class is reachable: exactly when the class is in
    /// ``classes`` (no family closure).
    public func contains(_ name: String) -> Bool {
        classes.contains(name)
    }

    /// the family stem of a BEM token: everything before the first `__` or `--`.
    public static func stem(of name: String) -> String {
        let characters = Array(name)
        var index = 0
        while index + 1 < characters.count {
            let pair = (characters[index], characters[index + 1])
            if pair == ("_", "_") || pair == ("-", "-") {
                return String(characters[0..<index])
            }
            index += 1
        }
        return name
    }
}

// MARK: - selectors

/// the reachability test for one selector list.
enum SelectorList {

    struct Verdict {
        let keeps: Bool
        let kept: Int
        let dropped: Int
    }

    /// true when at least one comma-separated branch of `selector` is reachable.
    static func reach(_ selector: Substring, used: Reachability) -> Verdict {
        let branches = split(selector, on: ",")
        var kept = 0
        var dropped = 0
        for branch in branches where !branch.isEmpty {
            if complexReaches(branch, used: used) { kept += 1 } else { dropped += 1 }
        }
        return Verdict(keeps: kept > 0, kept: kept, dropped: dropped)
    }

    /// one complex selector reaches when every class it names (outside `:not`)
    /// is used, and every `:is()`/`:where()` alternative has one reachable
    /// branch of its own.
    ///
    /// a function's contents are skipped by the flat scan and judged separately:
    /// `:not(...)` and `:has(...)` never disqualify (ignoring them can only keep
    /// too much, and a dropped live rule is the one outcome this must never
    /// produce), while `:is()`/`:where()` are selector lists whose branches are
    /// alternatives — the selector matches when *any* branch does.
    static func complexReaches(_ selector: Substring, used: Reachability) -> Bool {
        var i = selector.startIndex
        var alternatives: [[Substring]] = []
        while i < selector.endIndex {
            let c = selector[i]
            if c == "[" {
                // an attribute selector: its contents are not classes.
                guard let close = matching(selector, from: i, open: "[", close: "]") else {
                    return false
                }
                i = selector.index(after: close)
                continue
            }
            if c == ":" {
                // a pseudo-class or pseudo-element; `::` carries no function of interest.
                var j = selector.index(after: i)
                if j < selector.endIndex, selector[j] == ":" {
                    i = selector.index(after: j)
                    continue
                }
                var name = ""
                while j < selector.endIndex, selector[j].isLetter || selector[j] == "-" {
                    name.append(selector[j])
                    j = selector.index(after: j)
                }
                if j < selector.endIndex, selector[j] == "(" {
                    guard let close = matching(selector, from: j, open: "(", close: ")") else {
                        return false
                    }
                    let inner = selector[selector.index(after: j)..<close]
                    switch name.lowercased() {
                    case "is", "where", "matches", "any":
                        alternatives.append(split(inner, on: ","))
                    default:
                        break
                    }
                    i = selector.index(after: close)
                    continue
                }
                i = j
                continue
            }
            if c == "." {
                let start = selector.index(after: i)
                guard start < selector.endIndex, isClassNameStart(selector[start]) else { i = start; continue }
                let parsed = CSSRulePruner.className(selector, from: start)
                if !parsed.name.isEmpty, !used.contains(parsed.name) { return false }
                i = parsed.end
                continue
            }
            i = selector.index(after: i)
        }
        // every `:is()` group must have at least one branch that reaches. a
        // group with no reachable branch means this complex selector cannot
        // match anything, so the whole branch is dropped.
        for group in alternatives {
            guard group.contains(where: { complexReaches($0, used: used) }) else { return false }
        }
        return true
    }

    private static func isClassNameStart(_ c: Character) -> Bool {
        c == "\\" || c == "_" || c.isLetter || (c.unicodeScalars.first.map { $0.value >= 0x80 } ?? false)
    }

    static func matching(
        _ text: Substring, from start: Substring.Index, open: Character, close: Character
    ) -> Substring.Index? {
        var depth = 0
        var i = start
        while i < text.endIndex {
            if text[i] == open { depth += 1 }
            if text[i] == close {
                depth -= 1
                if depth == 0 { return i }
            }
            i = text.index(after: i)
        }
        return nil
    }

    /// split on a top-level separator (commas), ignoring separators inside
    /// parentheses, brackets or quoted strings — `.a:not(.b, .c), .d` has two
    /// branches, not three.
    static func split(_ text: Substring, on separator: Character) -> [Substring] {
        var parts: [Substring] = []
        var depth = 0
        var start = text.startIndex
        var i = text.startIndex
        var quote: Character? = nil
        while i < text.endIndex {
            let c = text[i]
            if let q = quote {
                if c == q { quote = nil }
                i = text.index(after: i)
                continue
            }
            switch c {
            case "\"", "'": quote = c
            case "(", "[": depth += 1
            case ")", "]": depth -= 1
            case separator where depth == 0:
                parts.append(text[start..<i])
                start = text.index(after: i)
            default: break
            }
            i = text.index(after: i)
        }
        parts.append(text[start..<text.endIndex])
        return parts.map { part in
            var s = part.startIndex
            var e = part.endIndex
            while s < e, part[s] == " " || part[s] == "\t" || part[s] == "\n" || part[s] == "\r" {
                s = part.index(after: s)
            }
            while s < e, part[part.index(before: e)] == " " || part[part.index(before: e)] == "\t"
                || part[part.index(before: e)] == "\n" || part[part.index(before: e)] == "\r" {
                e = part.index(before: e)
            }
            return part[s..<e]
        }
    }
}

extension Substring {
    /// the slice without leading or trailing whitespace — the pruner's one
    /// normalisation of copied declaration text.
    var trimmedEdges: Substring {
        var start = startIndex
        var end = endIndex
        while start < end, self[start] == " " || self[start] == "\t" || self[start] == "\n" || self[start] == "\r" {
            start = index(after: start)
        }
        while start < end, self[index(before: end)] == " " || self[index(before: end)] == "\t"
            || self[index(before: end)] == "\n" || self[index(before: end)] == "\r" {
            end = index(before: end)
        }
        return self[start..<end]
    }
}

// MARK: - runtime class families

extension CSSRulePruner {

    /// the framework-emitted classes no first-paint witness can declare: a
    /// table row's selected/expanded state, the zero-row and pushed
    /// `empty-state` family, its `fill-slot` icon slot, the `icon` element
    /// class, the typing indicator, the validation message, the accordion's
    /// conditional appearances and the whole `inline-edit` cycle (it renders in
    /// a fragment branch after the first paint).
    /// they are unioned into every declared-sheet prune and every build-time
    /// page-shard prune, so a page that links a shard can style every state
    /// the framework mounts later and the shard guard ships no full-sheet
    /// fallback when the state appears.
    ///
    /// every name resolves in the full sheet's class vocabulary (pinned by
    /// `StyleShardingTests`), and every literal-emitted class token of the
    /// design system is either here or in ``runtimeFamilies``.
    package static let runtimeFlatClasses: Set<String> = [
        "accordion--card", "accordion--ghost", "empty-state", "empty-state__icon", "empty-state__message",
        "empty-state__title", "fill-slot", "icon", "inline-edit", "inline-edit--editing",
        "inline-edit--error", "inline-edit--idle", "inline-edit--saved", "inline-edit__actions", "inline-edit__check",
        "inline-edit__editing", "inline-edit__input", "inline-edit__input--error", "inline-edit__pencil", "inline-edit__value",
        "tr--expanded", "tr--selected", "typing",
        "typing--inline", "typing__dot", "validation", "validation--error", "validation--success",
        "validation--warning", "validation__icon", "validation__text",
    ]

    /// the keyed runtime families: each key is a resting witness class the
    /// component emits on its first paint (its BEM stem's base or another
    /// resting class), and the family is the literal-emitted (plus the known
    /// SheetClass/control emitted) state or variant classes of that stem that
    /// a later prop, state or fragment can apply. a page pays a family only
    /// when its declaration carries the witness, so the pull never behaves like
    /// the old stem closure: a class the framework never emits (`.card__title`)
    /// stays class-exact.
    ///
    /// the table keeps the H2 keyed `table`/`table__row` (row state, detail and
    /// empty-row classes plus the sibling tokens its compound selectors name)
    /// and `avatar-stack` (an initially empty roster fills later) entries, and
    /// folds every stem the census classifies as keyed into the same mechanism.
    package static let runtimeFamilies: [String: Set<String>] = [
        "align-center": [
            "align-center",
        ],
        "aspect": [
            "aspect--1-1", "aspect--16-9", "aspect--21-9", "aspect--3x4",
            "aspect--4-3", "aspect--9x16",
        ],
        "attachment": [
            "attachment--idle",
        ],
        "avatar-stack": [
            "avatar", "avatar--md", "avatar--initials", "avatar--more",
            "avatar__img", "avatar__img--letter", "avatar__img--sm", "avatar__initials",
            "avatar__status",
        ],
        "badge": [
            "badge", "badge--neutral", "badge--primary", "badge--secondary",
            "badge--info", "badge--success", "badge--warning", "badge--danger",
            "badge--sm", "badge--md", "badge--lg", "badge--dot",
            "badge__dot",
        ],
        "banner": [
            "banner--neutral", "banner--primary", "banner--secondary",
        ],
        "breadcrumb": [
            "breadcrumb__item", "breadcrumb__item--current",
        ],
        "button": [
            "button", "button--primary", "button--secondary", "button--outline",
            "button--ghost", "button--danger", "button--success", "button--warning",
            "button--sm", "button--lg",
        ],
        "card": [
            "card", "card--compact", "card--disabled", "card--elevated",
            "card--flat", "card--horizontal", "card--hover", "card--interactive",
            "card--outlined",
        ],
        "card-input": [
            "card-input__brand-icon--discover",
        ],
        "chart": [
            "chart", "chart--empty", "chart__empty", "chart__empty-title",
            "chart__empty-message", "chart__area", "chart__area--fade", "chart__line",
        ],
        "chat__bubble": [
            "chat__bubble--received", "chat__bubble--sent",
        ],
        "color-picker": [
            "color-picker",
        ],
        "date-picker": [
            "date-picker__day", "date-picker__day--disabled", "date-picker__day--in-range", "date-picker__day--muted",
            "date-picker__day--range-end", "date-picker__day--range-start", "date-picker__day--selected", "date-picker__day--today",
        ],
        "delta": [
            "delta--flat",
        ],
        "fab": [
            "fab--danger", "fab--lg", "fab--secondary", "fab--sm",
        ],
        "field": [
            "field__hint", "field__hint--error", "field__hint--success",
        ],
        "grid": [
            "grid", "grid--2", "grid--3", "grid--4",
        ],
        "input": [
            "input",
        ],
        "kbd": [
            "kbd--lg", "kbd--sm",
        ],
        "list": [
            "list__icon",
        ],
        "mfa": [
            "mfa__step--current",
        ],
        "multiselect": [
            "multiselect__chevron", "multiselect__option--selected", "multiselect__placeholder",
        ],
        "num": [
            "num",
        ],
        "otp": [
            "otp--xl",
        ],
        "pagination": [
            "pagination__btn", "pagination__btn--active",
        ],
        "rating": [
            "rating--xl", "rating__star--filled",
        ],
        "ring": [
            "ring", "ring--danger", "ring--indeterminate", "ring--info",
            "ring--lg", "ring--neutral", "ring--secondary", "ring--sm",
            "ring--success", "ring--warning", "ring--xl",
        ],
        "segmented": [
            "segmented--lg", "segmented--md", "segmented--sm",
        ],
        "skeleton": [
            "skeleton", "skeleton--rect",
        ],
        "slider": [
            "slider--xl", "slider__input",
        ],
        "sort-cell": [
            "sort-cell",
        ],
        "stat": [
            "stat", "stat--sm", "stat--lg", "stat__spark",
            "stat__spark-area", "stat__spark-line",
        ],
        "stepper": [
            "stepper--xl",
        ],
        "table": [
            "tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded",
            "table__detail", "table__detail-row", "table__detail-label", "table__empty",
            "table__empty-icon", "table__empty-title", "table__empty-message", "fill-slot",
            "icon", "table__expand-icon", "table__expand", "table__expand-btn",
            "table__expand-col", "table__select", "table__select-col", "table",
            "table--compact", "table--hoverable", "table--responsive", "table--striped",
        ],
        "table__row": [
            "tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded",
            "table__detail", "table__detail-row", "table__detail-label", "table__empty",
            "table__empty-icon", "table__empty-title", "table__empty-message", "fill-slot",
            "icon", "table__expand-icon", "table__expand", "table__expand-btn",
            "table__expand-col", "table__select", "table__select-col", "table",
            "table--compact", "table--hoverable", "table--responsive", "table--striped",
        ],
        "tag": [
            "tag--danger", "tag--ghost", "tag--info", "tag--outlined",
            "tag--primary", "tag--solid", "tag--success", "tag--warning",
            "tag__label",
        ],
        "timeline": [
            "timeline", "timeline--horizontal",
        ],
        "toast": [
            "toast__close",
        ],
        "toggle": [
            "toggle--xl", "toggle__label",
        ],
        "tooltip": [
            "tooltip--bottom", "tooltip--left", "tooltip--right", "tooltip--top",
        ],
        "tree": [
            "tree", "tree--interactive", "tree__caret", "tree__caret--leaf",
            "tree__icon", "tree__node", "tree__node--open", "tree__row",
            "tree__row--selected",
        ],
        "wizard": [
            "wizard", "wizard__step--completed", "wizard__step--current", "wizard__step--done",
            "wizard__step--error",
        ],
    ]

    /// the keyed runtime families whose witness class the declaration carries.
    package static func runtimeFamilyClasses(for classes: Set<String>) -> Set<String> {
        var union = Set<String>()
        for witness in classes {
            if let family = runtimeFamilies[witness] { union.formUnion(family) }
        }
        return union
    }

    /// the classes a declared-sheet prune treats as used: the declaration, the
    /// flat runtime table and the keyed families whose witness is declared.
    /// `DesignSystemAssets.usedClasses(declaring:)` adds the engine vocabulary on
    /// top; the build-time page shards pass their scope's declared classes
    /// through this same derivation so a page shard carries the same families a
    /// render-time declaration would.
    package static func runtimeUsedClasses(declaring classes: Set<String>) -> Set<String> {
        classes.union(runtimeFlatClasses).union(runtimeFamilyClasses(for: classes))
    }
}
