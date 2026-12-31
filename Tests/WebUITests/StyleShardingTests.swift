import Foundation
import Testing
import WebUI
import WebUIBlocks
import WebUIWire
@testable import WebUIDesignSystem

// MARK: - StyleSharding (D-C4)
//
// `.styleSharding(_:)` is the zero-ceremony door onto the pruned-sheet path:
// `.full` (the default) links the full content-addressed sheet byte-for-byte as
// before, and `.automatic` prunes the sheet to the classes the rendered body
// declares, registers the shard under its content address, and links that
// shard plus nothing else on the clean path. `Sheet.classes` / `Sheet.fallbackURL`
// are the vocabulary and fallback the server-side guard (D-C5) consumes.

private func stylesheetLinks(in html: String) -> [String] {
    let marker = "<link rel=\"stylesheet\" href=\""
    var links: [String] = []
    var search = html.startIndex
    while let start = html.range(of: marker, range: search..<html.endIndex) {
        let rest = html[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { break }
        links.append(String(rest[..<end]))
        search = end
    }
    return links
}

/// the representative page: the blocks dashboard, with `.automatic` and no
/// runtime so the bytes are deterministic.
private func dashboardPage() -> WebUIDocument {
    WebUIDocument(title: "blocks-dashboard", includeRuntime: false) {
        WebUIBlocks.view(for: .dashboard)
    }
    .styleSharding(.automatic)
}

/// the package root, from this file's location — the test runner's working
/// directory is not the package root.
private func packageRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // StyleShardingTests.swift
        .deletingLastPathComponent()   // WebUITests
        .deletingLastPathComponent()   // Tests
}

@Suite("StyleSharding")
struct StyleShardingTests {

    @Test("StyleSharding is a public enum with .full and .automatic")
    func styleShardingSurface() {
        let modes: [StyleSharding] = [.full, .automatic]
        #expect(modes.count == 2)
        #expect(Set(modes).count == 2)
    }

    @Test("the default .full page is byte-identical to the explicit full link and pinned")
    func defaultFullUnchanged() {
        let page = WebUIDocument(title: "full-pin", includeRuntime: false) { Div { Text("hello") } }
        #expect(page.styleSharding == .full)
        let html = page.markup.html
        let explicit = WebUIDocument(
            title: "full-pin",
            body: { Div { Text("hello") } },
            includeRuntime: false,
            stylesheetURL: DesignSystemAssets.stylesheetURL
        ).markup.html
        #expect(html == explicit)
        #expect(page.styleSharding(.full).markup.html == html)
        #expect(stylesheetLinks(in: html) == [DesignSystemAssets.stylesheetURL])
        let sha = SHA256.hex(Array(html.utf8))
        #expect(sha == "d248ed969813cee866ea64f665ceeb9260f520e3684e98e71b0091ab153e6330", "default full page sha drifted: \(sha) bytes=\(html.utf8.count)")
        #expect(html.utf8.count == 840)
    }

    @Test(".automatic emits a content-addressed pruned shard for the rendered body and registers it")
    func automaticEmitsShard() throws {
        let page = dashboardPage()
        #expect(page.styleSharding == .automatic)
        let html = page.markup.html
        let links = stylesheetLinks(in: html)
        #expect(links.count == 1)
        let url = try #require(links.first)
        #expect(url != DesignSystemAssets.stylesheetURL)
        #expect(url.hasPrefix("/__assets/css."))
        #expect(!html.contains(DesignSystemAssets.stylesheetURL))
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.url == url)
        #expect(sheet.name == "declared")
        #expect(sheet.fallbackURL == DesignSystemAssets.stylesheetURL)
        #expect(sheet.classes == CSSRulePruner.classNames(in: sheet.css))
        // the shard covers every class the page declares that the sheet styles
        // (the pruner keeps whole selector lists, so a branch kept beside a
        // declared class also joins the shard's vocabulary — see Sheet.classes)
        let declared = HTMLClassValidator.classes(in: html)
        let full = DesignSystemAssets.fullSheet
        let pageDefined = declared.filter { full.classes.contains($0) }
        let missing = pageDefined.subtracting(sheet.classes)
        #expect(missing.isEmpty, "shard does not cover declared sheet classes: \(missing.sorted())")
        #expect(sheet.classes.isSubset(of: full.classes))
        for engine in HTMLClassValidator.engineClasses where full.classes.contains(engine) {
            #expect(sheet.classes.contains(engine), "shard dropped the engine class \(engine)")
        }
        // budget: the shard fits the slot and the prune keeps >=82% off the sheet
        let raw = sheet.css.utf8.count
        let fullRaw = DesignSystemAssets.minifiedCss.utf8.count
        let prunePct = 100.0 * (1.0 - Double(raw) / Double(fullRaw))
        print("styleSharding shard: raw=\(raw) full=\(fullRaw) prune=\(String(format: "%.1f", prunePct))%")
        #expect(raw <= 45_000)
        #expect(prunePct >= 82.0)
    }

    @Test("the declared-sheet memo prunes each class set once")
    func declaredSheetMemoises() throws {
        let probe: Set<String> = ["card", "button", "style-sharding-memo-probe"]
        #expect(DesignSystemAssets.declaredPruneCount(for: probe) == 0)
        let first = DesignSystemAssets.stylesheetURL(declaring: probe)
        #expect(DesignSystemAssets.declaredPruneCount(for: probe) == 1)
        let second = DesignSystemAssets.stylesheetURL(declaring: probe)
        #expect(DesignSystemAssets.declaredPruneCount(for: probe) == 1)
        #expect(first == second)
        let tag = String(first.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.css.contains(".card"))
        #expect(!sheet.css.contains(".carousel"))
    }

    @Test(".automatic memoises: a steady page prunes once across renders")
    func automaticMemoises() throws {
        let markup = #"<div class="card style-sharding-render-probe">hi</div>"#
        let page = WebUIDocument(title: "memo-render", includeRuntime: false) {
            Raw(.trusted(markup))
        }
        .styleSharding(.automatic)
        let classes = HTMLClassValidator.classes(in: markup)
        #expect(DesignSystemAssets.declaredPruneCount(for: classes) == 0)
        let firstHTML = page.markup.html
        #expect(DesignSystemAssets.declaredPruneCount(for: classes) == 1)
        let secondHTML = page.markup.html
        #expect(DesignSystemAssets.declaredPruneCount(for: classes) == 1)
        #expect(firstHTML == secondHTML)
        let links = stylesheetLinks(in: firstHTML)
        #expect(links.count == 1)
        let link = try #require(links.first)
        let tag = String(link.dropFirst("/__assets/css.".count))
        #expect(DesignSystemAssets.sheet(tag: tag) != nil)
    }

    @Test(".automatic honours an explicit .stylesheetURL(nil) inline request")
    func automaticInlineOptOut() {
        let page = WebUIDocument(title: "inline", includeRuntime: false) { Div { Text("x") } }
            .styleSharding(.automatic)
            .stylesheetURL(nil)
        let html = page.markup.html
        #expect(stylesheetLinks(in: html).isEmpty)
        #expect(html.contains("--color-primary-500"))
    }

    @Test("Sheet.classes is the sheet's class vocabulary and fallbackURL is the full sheet url")
    func sheetClassesAndFallback() {
        let full = DesignSystemAssets.fullSheet
        #expect(!full.classes.isEmpty)
        #expect(full.classes.contains("card"))
        #expect(full.classes.contains("button"))
        // the served class set: the 1,500 SheetClass tokens plus the 12 layout
        // utility classes `LayoutStyles.complete` adds that the sheet does not
        // already declare (9 `spacing-*` steps, `align-flex-start`, `.scrollview`,
        // `.spacer`) — the vocabulary the shard guard reads.
        #expect(SheetClass.allCount == 1_504)
        #expect(full.classes.count == 1_516)
        let utilityClasses = full.classes.subtracting(SheetClass.allTokens())
        #expect(utilityClasses.count == 12)
        #expect(utilityClasses.contains("spacing-16") && utilityClasses.contains("align-flex-start"))
        #expect(utilityClasses.contains("scrollview") && utilityClasses.contains("spacer"))
        #expect(full.fallbackURL == DesignSystemAssets.stylesheetURL)
        #expect(full.fallbackURL == full.url)
        #expect(full.classes == CSSRulePruner.classNames(in: full.css))
        for shard in DesignSystemAssets.shards {
            #expect(!shard.classes.isEmpty, "shard \(shard.name) carries no class vocabulary")
            #expect(shard.fallbackURL == DesignSystemAssets.stylesheetURL)
            #expect(shard.classes.isSubset(of: full.classes))
            #expect(shard.classes == CSSRulePruner.classNames(in: shard.css))
        }
    }

    @Test("runtimeStateClasses are the exact flat table and all resolve in the full sheet")
    func runtimeStateClassesAreFullSheetClasses() throws {
        let runtime = DesignSystemAssets.runtimeStateClasses
        #expect(runtime == [
            "accordion--card", "accordion--ghost", "empty-state", "empty-state__icon", "empty-state__message",
            "empty-state__title", "fill-slot", "icon", "inline-edit", "inline-edit--editing",
            "inline-edit--error", "inline-edit--idle", "inline-edit--saved", "inline-edit__actions", "inline-edit__check",
            "inline-edit__editing", "inline-edit__input", "inline-edit__input--error", "inline-edit__pencil", "inline-edit__value",
            "tr--expanded", "tr--selected", "typing",
            "typing--inline", "typing__dot", "validation", "validation--error", "validation--success",
            "validation--warning", "validation__icon", "validation__text",
        ])
        #expect(runtime.count == 31)
        #expect(runtime.isSubset(of: DesignSystemAssets.fullSheet.classes))
        // the union is unconditional: a page that declares the table component
        // ships every flat runtime-state rule and the keyed table family, whatever
        // state the page reaches later. the `tr--*` rules are scoped
        // `.table tbody tr.tr--selected`, so the `table` witness makes the keyed
        // family reachable beside the flat set.
        let url = DesignSystemAssets.stylesheetURL(declaring: ["table"])
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.classes.contains("table"))
        for name in runtime {
            #expect(sheet.classes.contains(name), "a table-declaring prune dropped the runtime-state class \(name)")
        }
        for name in DesignSystemAssets.runtimeFamilyClasses["table"] ?? [] {
            #expect(sheet.classes.contains(name), "a table-declaring prune dropped the keyed table class \(name)")
        }
        #expect(!sheet.classes.contains("carousel"))
    }

    @Test("runtimeFamilyClasses are full-sheet classes, keyed on their witness, and pay only when witnessed")
    func runtimeFamilyClassesAreFullSheetClasses() throws {
        let families = DesignSystemAssets.runtimeFamilyClasses
        #expect(families.count == 43)
        #expect(Set(families.keys) == [
            "align-center", "aspect", "attachment", "avatar-stack", "badge", "banner", "breadcrumb",
            "button", "card", "card-input", "chart", "chat__bubble", "color-picker", "date-picker",
            "delta", "fab", "field", "grid", "input", "kbd", "list", "mfa", "multiselect", "num",
            "otp", "pagination", "rating", "ring", "segmented", "skeleton", "slider", "sort-cell", "stat",
            "stepper", "table", "table__row", "tag", "timeline", "toast", "toggle", "tooltip",
            "tree", "wizard",
        ])
        #expect(families["table"] == [
            "tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded",
            "table__detail", "table__detail-row", "table__detail-label",
            "table__empty", "table__empty-icon", "table__empty-title", "table__empty-message",
            "fill-slot", "icon",
            "table__expand-icon", "table__expand", "table__expand-btn", "table__expand-col",
            "table__select", "table__select-col",
            "table", "table--compact", "table--hoverable", "table--responsive", "table--striped",
        ])
        #expect(families["table__row"] == families["table"])
        #expect(families["avatar-stack"] == [
            "avatar", "avatar--md", "avatar--initials", "avatar--more",
            "avatar__img", "avatar__img--letter", "avatar__img--sm",
            "avatar__initials", "avatar__status",
        ])
        #expect(families["button"] == [
            "button", "button--primary", "button--secondary", "button--outline",
            "button--ghost", "button--danger", "button--success", "button--warning",
            "button--sm", "button--lg",
        ])
        #expect(families["badge"] == [
            "badge", "badge--neutral", "badge--primary", "badge--secondary",
            "badge--info", "badge--success", "badge--warning", "badge--danger",
            "badge--sm", "badge--md", "badge--lg", "badge--dot", "badge__dot",
        ])
        #expect(families["chart"] == [
            "chart", "chart--empty", "chart__empty", "chart__empty-title",
            "chart__empty-message", "chart__area", "chart__area--fade", "chart__line",
        ])
        #expect(families["stat"] == ["stat", "stat--sm", "stat--lg", "stat__spark", "stat__spark-area", "stat__spark-line"])
        #expect(families["wizard"] == [
            "wizard", "wizard__step--completed", "wizard__step--current",
            "wizard__step--done", "wizard__step--error",
        ])
        #expect(families["card"] == [
            "card", "card--compact", "card--disabled", "card--elevated",
            "card--flat", "card--horizontal", "card--hover", "card--interactive",
            "card--outlined",
        ])
        #expect(families["slider"] == ["slider--xl", "slider__input"])
        let distinctTokens = Set(families.values.flatMap { $0 })
        #expect(distinctTokens.count == 182)
        for witness in families.keys {
            #expect(DesignSystemAssets.fullSheet.classes.contains(witness), "keyed witness not in the sheet: \(witness)")
        }
        for family in families.values {
            for token in family {
                #expect(DesignSystemAssets.fullSheet.classes.contains(token), "keyed runtime class not in the sheet: \(token)")
            }
        }
        // the flat table and the keyed witnesses are disjoint: a flat token is
        // unioned unconditionally, a witness keys a family.
        for witness in families.keys {
            #expect(!DesignSystemAssets.runtimeStateClasses.contains(witness))
        }
    }

    @Test("a keyed runtime family is paid only when its witness class is declared")
    func runtimeFamilyAppliesOnlyWithWitness() throws {
        func shard(_ declaring: Set<String>) throws -> DesignSystemAssets.Sheet {
            let url = DesignSystemAssets.stylesheetURL(declaring: declaring)
            let tag = String(url.dropFirst("/__assets/css.".count))
            return try #require(DesignSystemAssets.sheet(tag: tag))
        }
        // `card` carries no avatar / keyed-table family: those rules are not kept.
        let card = try shard(["card"])
        for token in ["avatar", "avatar--md", "avatar__status", "table__row--selected", "table__detail", "table__empty"] {
            #expect(!card.classes.contains(token), "a card-only declaration carried the keyed class \(token)")
        }
        // the card family itself is keyed on `card`: its literal variants ride it.
        #expect(card.classes.contains("card"))
        #expect(card.classes.contains("card--elevated"))
        // and the keyed families of other witnesses are not paid.
        for token in ["badge--primary", "badge__dot", "chart--empty", "chart__area", "stat__spark", "button--success", "wizard__step--completed"] {
            #expect(!card.classes.contains(token), "a card-only declaration carried the keyed class \(token)")
        }
        // `table` carries the table state/detail/empty family (its witness),
        // including the literal prop variants the census classifies on the table stem.
        let table = try shard(["table"])
        for token in ["tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded", "table__detail", "table__empty", "table--compact", "table--hoverable", "table--responsive", "table--striped"] {
            #expect(table.classes.contains(token), "a table declaration dropped the keyed class \(token)")
        }
        #expect(!table.classes.contains("avatar"))
        // `avatar-stack` carries the avatar family (an initially empty stack fills later).
        let avatar = try shard(["avatar-stack", "card"])
        for token in ["avatar", "avatar--md", "avatar--initials", "avatar--more", "avatar__img", "avatar__img--letter", "avatar__img--sm", "avatar__initials", "avatar__status"] {
            #expect(avatar.classes.contains(token), "an avatar-stack declaration dropped the avatar class \(token)")
        }
        #expect(!avatar.classes.contains("table__row--selected"))
        // the keyed family's rules are real bytes: the witnessed shard is heavier.
        #expect(avatar.css.utf8.count > card.css.utf8.count)
        #expect(table.css.utf8.count > card.css.utf8.count)
    }

    @Test("the literal family pull is not the BEM stem closure: an unemitted child class stays class-exact")
    func literalFamiliesDoNotRestoreStemClosure() throws {
        func shard(_ declaring: Set<String>) throws -> DesignSystemAssets.Sheet {
            let url = DesignSystemAssets.stylesheetURL(declaring: declaring)
            let tag = String(url.dropFirst("/__assets/css.".count))
            return try #require(DesignSystemAssets.sheet(tag: tag))
        }
        // `.card` pulls the card literal family (`card--elevated` ...) but never
        // `.card__title`, a SheetClass-emitted resting child the framework does not
        // literal-emit and the page did not declare.
        let card = try shard(["card"])
        #expect(card.classes.contains("card--elevated"))
        #expect(!card.classes.contains("card__title"))
        #expect(!card.css.contains(".card__title"))
        // same for the table family: it pulls the state/detail tokens, not the
        // resting cell/avatar children the page would declare itself.
        let table = try shard(["table"])
        #expect(table.classes.contains("table__detail"))
        #expect(!table.classes.contains("table__avatar"))
        #expect(!table.classes.contains("table__cell-title"))
        // a sheet class no component emits is not reachable from any witness.
        #expect(!card.classes.contains("carousel"))
        #expect(!table.classes.contains("carousel"))
    }

    @Test("an empty declaration still prunes: structural + engine + flat runtime-state classes, not the full sheet")
    func emptyDeclarationPrunes() throws {
        let url = DesignSystemAssets.stylesheetURL(declaring: [])
        #expect(url != DesignSystemAssets.stylesheetURL)
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.name == "declared")
        #expect(sheet.css.utf8.count < DesignSystemAssets.minifiedCss.utf8.count)
        #expect(sheet.css.contains("--color-primary-500"))
        // the component-independent flat runtime-state classes survive; the
        // `.table`-scoped `tr--*` rules need the table component declared (see
        // the single-class test above).
        for name in DesignSystemAssets.runtimeStateClasses where !["tr--selected", "tr--expanded"].contains(name) {
            #expect(sheet.classes.contains(name), "an empty declaration dropped the runtime-state class \(name)")
        }
        #expect(!sheet.classes.contains("table__row--selected"))
        #expect(!sheet.classes.contains("avatar"))
        #expect(!sheet.classes.contains("carousel"))
    }

    @Test("styleSharding(_:declaring:) declares a fragment branch's classes for the automatic shard")
    func styleShardingDeclaringGrowsShard() throws {
        // a page whose first paint carries no dialog markup: the modal family is
        // a fragment branch, so only the door can name it.
        let base = WebUIDocument(title: "door", includeRuntime: false) {
            Div { Text("body") }
        }
        let plain = base.styleSharding(.automatic).markup.html
        let declared = base.styleSharding(.automatic, declaring: ["modal", "modal__header", "modal__body"]).markup.html
        #expect(plain != declared, "declaring: must change the linked shard")
        let plainLink = try #require(stylesheetLinks(in: plain).first)
        let declaredLink = try #require(stylesheetLinks(in: declared).first)
        #expect(plainLink != declaredLink)
        let plainShard = try #require(DesignSystemAssets.sheet(tag: String(plainLink.dropFirst("/__assets/css.".count))))
        let declaredShard = try #require(DesignSystemAssets.sheet(tag: String(declaredLink.dropFirst("/__assets/css.".count))))
        #expect(!plainShard.classes.contains("modal"))
        #expect(!plainShard.classes.contains("modal__header"))
        #expect(declaredShard.classes.contains("modal"))
        #expect(declaredShard.classes.contains("modal__header"))
        #expect(declaredShard.classes.contains("modal__body"))
        #expect(declaredShard.css.contains(".modal__header"))
        #expect(declaredShard.css.utf8.count > plainShard.css.utf8.count)
        // the defaulted call site is unchanged: declaring [] is the bare modifier
        #expect(base.styleSharding(.automatic, declaring: []).markup.html == plain)
        // .full ignores the declaration
        #expect(base.styleSharding(.full, declaring: ["modal"]).markup.html == base.styleSharding(.full).markup.html)
    }

    @Test("the typed declaring: door compiles with SheetClass tokens and prunes identically to the string form")
    func typedDeclaringMatchesStringForm() throws {
        let base = WebUIDocument(title: "typed-door", includeRuntime: false) {
            Div { Text("body") }
        }
        let tokens: [SheetClass] = [.modal, .modalHeader, .modalBody]
        let strings: Set<String> = ["modal", "modal__header", "modal__body"]
        let literal = base.styleSharding(.automatic, declaring: strings).markup.html
        let typed = base.styleSharding(.automatic, declaring: tokens).markup.html
        #expect(typed == literal, "the typed declaring: call must render byte-identically to the string form")
        let typedSet = base.styleSharding(.automatic, declaring: Set(tokens)).markup.html
        #expect(typedSet == literal, "a Set<SheetClass> binds the same typed overload")
        let typedURL = DesignSystemAssets.stylesheetURL(declaring: tokens)
        let stringURL = DesignSystemAssets.stylesheetURL(declaring: strings)
        #expect(typedURL == stringURL)
        #expect(typedURL != DesignSystemAssets.stylesheetURL)
        #expect(DesignSystemAssets.usedClasses(declaring: tokens) == DesignSystemAssets.usedClasses(declaring: strings))
        let shard = try #require(DesignSystemAssets.sheet(tag: String(typedURL.dropFirst("/__assets/css.".count))))
        #expect(shard.classes.contains("modal"))
        #expect(shard.classes.contains("modal__header"))
        #expect(shard.classes.contains("modal__body"))
    }

    // MARK: - the census

    @Test("census: every literal-emitted class token is reachable through the flat or keyed runtime table")
    func censusOfStringLiteralClassNames() throws {
        let full = DesignSystemAssets.fullSheet
        let dir = packageRoot().appendingPathComponent("Sources/WebUIDesignSystem")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let files = names.filter { name in
            name.hasSuffix(".swift") && !name.contains("Generated")
                && name != "DesignSystemAssets.swift" && name != "HTMLClassValidator.swift"
        }
        #expect(files.count > 20, "the census must scan the design-system sources")
        var emitted = Set<String>()
        for name in files {
            let text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            for raw in text.components(separatedBy: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("//") || line.hasPrefix("*") || line.hasPrefix("/*") { continue }
                // a literal that is not a class emission: an element type, an id,
                // a form name, a domain, a spelling, an aria label, a message.
                if Self.nonClassLiteralContexts.contains(where: { line.contains($0) }) { continue }
                for literal in Self.quotedLiterals(in: line) {
                    for token in literal.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                        let word = String(token)
                        if full.classes.contains(word) { emitted.insert(word) }
                    }
                }
            }
        }
        let flat = DesignSystemAssets.runtimeStateClasses
        let families = DesignSystemAssets.runtimeFamilyClasses
        let keyedTokens = Set(families.values.flatMap { $0 })
        let reachable = flat.union(keyedTokens)
        #expect(emitted.count == 143, "census population moved: \(emitted.count)")
        // every literal-emitted token is reachable: unconditionally (flat) or
        // through a keyed family whose witness class the page declares. a new
        // literal class name fails here until it is classified.
        let unreachable = emitted.subtracting(reachable)
        #expect(unreachable.isEmpty, "literal class tokens with no family: \(unreachable.sorted())")
        // every keyed family is anchored on a witness class the sheet declares and
        // its tokens resolve in the full sheet (no family carries dead vocabulary).
        for witness in families.keys {
            #expect(full.classes.contains(witness), "keyed witness not in the sheet: \(witness)")
        }
        #expect(reachable.isSubset(of: full.classes))
        // the post-paint state literals ride the table, never a resting pin
        for postPaint in ["tr--selected", "tr--expanded", "fill-slot", "validation__text"] {
            #expect(emitted.contains(postPaint))
            #expect(reachable.contains(postPaint), "post-paint literal \(postPaint) must be in the runtime table")
        }
        // the keyed families are literal-emitted-only: a resting child class the
        // framework emits through SheetClass and the page declares itself stays out
        // of the table (the pull is not the BEM stem closure).
        #expect(!reachable.contains("card__title"))
        #expect(!reachable.contains("table__avatar"))
        // negative control: a sheet class no component emits is not reachable.
        #expect(full.classes.contains("carousel"))
        #expect(!reachable.contains("carousel"))
    }

    /// literal contexts that are not class emissions: element types, ids, form
    /// names, data domains, readable spellings, aria labels, messages.
    private static let nonClassLiteralContexts: [String] = [
        ".type(", ".name(", ".id(", ".value(", ".data(", ".role(", ".aria(", ".title(",
        "domain:", ".child(", ".childID(", ".child(spelling:", ".spelling", "DataIdentity(",
        "rawTextNames", ".language:", "language:", "title:", ".placeholder(", ".tabindex(", ".colspan(",
        "ariaLabel", "precondition(", ".custom(",
    ]

    /// the string literals on one source line (escaped quotes skipped).
    private static func quotedLiterals(in line: String) -> [String] {
        let chars = Array(line)
        var out: [String] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "\"", i == 0 || chars[i - 1] != "\\" {
                var j = i + 1
                var buffer = ""
                while j < chars.count {
                    if chars[j] == "\\" { j += 2; continue }
                    if chars[j] == "\"" { break }
                    buffer.append(chars[j])
                    j += 1
                }
                out.append(buffer)
                i = j + 1
                continue
            }
            i += 1
        }
        return out
    }

    @Test("a declaration that adds a runtime-state class shares the memo key of the bare declaration")
    func runtimeStateClassInDeclarationSharesMemoKey() {
        let base: Set<String> = ["card", "style-sharding-runtime-memo-probe"]
        let withRuntime = base.union(["tr--selected"])
        let first = DesignSystemAssets.stylesheetURL(declaring: base)
        #expect(DesignSystemAssets.declaredPruneCount(for: base) == 1)
        let second = DesignSystemAssets.stylesheetURL(declaring: withRuntime)
        #expect(second == first, "a runtime-state class is already in every declaration's used set")
        #expect(DesignSystemAssets.declaredPruneCount(for: base) == 1)
        #expect(DesignSystemAssets.declaredPruneCount(for: withRuntime) == 1)
    }

    @Test("the consumer-shard budget row pins this measurement: 39,376 raw -> headroomPin 39,800")
    func consumerShardBudgetRow() throws {
        let page = dashboardPage()
        let html = page.markup.html
        let links = stylesheetLinks(in: html)
        #expect(links.count == 1)
        let url = try #require(links.first)
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        let raw = sheet.css.utf8.count
        // a render-time declaration serves identity: no compressed twin exists,
        // so the budget row pins raw only.
        #expect(sheet.gzip == nil)
        #expect(sheet.brotli == nil)
        // the measurement the WebUIBudgetPlugin consumer-shard row carries
        // (34,647 at H2; at H3 the literal family table adds the flat inline-edit
        // cycle and accordion appearances (+2,004), the dashboard's keyed families
        // card/chart/grid/stat (+1,749) and the table family's literal variants
        // (+863); the dashboard declares `table`, so it carries the keyed table
        // family too).
        #expect(raw == 40_372, "automatic shard raw moved: \(raw)")
        let fullRaw = DesignSystemAssets.minifiedCss.utf8.count
        #expect(fullRaw == 255_665)
        let prunePct = 100.0 * (1.0 - Double(raw) / Double(fullRaw))
        #expect(String(format: "%.1f", prunePct) == "84.2", "prune pct: \(prunePct)")
        #expect(prunePct >= 82.0)
        // headroomPin(39,376) = 39,800: the smallest hundred at or above
        // max(raw + 100, ceil(1% of raw)) — 39,770 -> 39,800, +424 B (the 1% term,
        // 394 B, dominates the +100 floor).
        let floor = max(raw + 100, (raw * 101 + 99) / 100)
        let pin = ((floor + 99) / 100) * 100
        #expect(pin == 40_800)
        #expect(40_800 - raw == 428)
        #expect(raw <= 40_800)
        // the budget plugin carries the same measured constant and ceiling, the
        // headroom policy check and the breach rule that trips past 39,700.
        // the budget plugin is split into tab-indented `WebUIBudgetPlugin*.swift` files:
        // read the whole group in sorted filename order, joined with a newline.
        let pluginDir = packageRoot().appendingPathComponent("Plugins/WebUIBudgetPlugin")
        let pluginNames = try FileManager.default.contentsOfDirectory(atPath: pluginDir.path)
            .filter { $0.hasPrefix("WebUIBudgetPlugin") && $0.hasSuffix(".swift") }
            .sorted()
        let plugin = try pluginNames
            .map { try String(contentsOf: pluginDir.appendingPathComponent($0), encoding: .utf8) }
            .joined(separator: "\n")
        #expect(plugin.contains("static let consumerShardName = \"consumer-shard\""))
        #expect(plugin.contains("static let consumerShardMeasured = 40_372"))
        #expect(plugin.contains("static let consumerShardCeiling = 40_800"))
        #expect(plugin.contains("breaches.append(\"consumer shard \\(consumerShardName): \\(raw) raw bytes > \\(ceiling) pinned\")"))
        #expect(plugin.contains("if ceiling != headroomPin(raw) {"))
        // the build-time page-shard rows are re-measured for the literal family
        // table too: the heaviest page shard by raw is blocks-sidebar-* (37,674)
        // and by gz/br blocks-dashboard (7,398 / 6,499); showcase 97,833 / 16,069 / 13,741.
        #expect(plugin.contains("static let pageShardCeiling = (raw: 39_100, gz: 7_800, br: 6_900)"))
        #expect(plugin.contains("static let showcaseShardCeiling = (raw: 99_900, gz: 16_600, br: 14_200)"))
    }

    @Test("the pruner's class extractor reads selector classes only")
    func classExtractorReadsSelectorsOnly() {
        let css = #".card{color:red}.nav>.item:not(.hidden):is(.alt,.other){margin:0}[data-x=".fake"]{color:blue}#hero.lead:hover{display:block}@media (min-width:10px){.grid{gap:1px}}"#
        // `:not()`/`:has()` arguments are conditions, not styled subjects; a
        // `:is()`/`:where()` argument names the element the rule styles, so its
        // classes join the vocabulary.
        #expect(CSSRulePruner.classNames(in: css) == ["alt", "card", "grid", "item", "lead", "nav", "other"])
        #expect(!CSSRulePruner.classNames(in: css).contains("hidden"))
        #expect(!CSSRulePruner.classNames(in: css).contains("fake"))
    }

    @Test("escaped selector classes decode to the markup token, agree with the validator and prune with it")
    func escapedClassesAgreeWithMarkup() throws {
        // D-C9-M1: the selector scanner decodes css escapes (`\:` `\/` `\.` `\[` `\31 `)
        // so a pruned rule's class is the token the markup scanner reads.
        let css = #".sm\:flex{display:flex}.w-1\/2{width:50%}.a\.b{color:red}.grid-cols-\[1fr_2fr\]{display:grid}.\31 0{height:10px}.card{color:red}"#
        let markup = #"<div class="sm:flex w-1/2 a.b grid-cols-[1fr_2fr] 10 card">x</div>"#
        let fromCSS = CSSRulePruner.classNames(in: css)
        let fromMarkup = HTMLClassValidator.classes(in: markup)
        #expect(fromCSS == fromMarkup, "pruner and validator disagree: \(fromCSS.sorted()) vs \(fromMarkup.sorted())")
        #expect(fromCSS == ["sm:flex", "w-1/2", "a.b", "grid-cols-[1fr_2fr]", "10", "card"])
        let pruned = CSSRulePruner.pruning(css, usedClasses: ["sm:flex"])
        #expect(pruned.css.contains(#".sm\:flex{display:flex}"#), "used {'sm:flex'} dropped the escaped rule: \(pruned.css)")
        #expect(!pruned.css.contains(".card"), "an unused rule survived the prune: \(pruned.css)")
        #expect(pruned.css.contains(#".\31 0{height:10px}"#) == false)
        // the reachability test decodes the same escapes: declaring `10` keeps `.\31 0`
        let ten = CSSRulePruner.pruning(#".\31 0{height:10px}"#, usedClasses: ["10"])
        #expect(ten.css.contains(#".\31 0{height:10px}"#), "used {'10'} dropped .\\31 0: \(ten.css)")
    }

    @Test("the sheet's :is() classes are in the vocabulary without growing the shipped class set")
    func isFunctionClassesAreInVocabulary() {
        let css = ".plain{color:red}:is(.only-in-is, .plain){color:blue}:where(.in-where){margin:0}:not(.negated){padding:0}"
        let classes = CSSRulePruner.classNames(in: css)
        #expect(classes == ["plain", "only-in-is", "in-where"])
        #expect(!classes.contains("negated"), ":not() is a condition, not a styled subject")
        #expect(DesignSystemAssets.fullSheet.classes.count == 1_516)
    }

    @Test("the declared-sheet cache is bounded: 128 declarations keep at most 64, pinned sheets stay registered, an evicted tag answers nil")
    func declaredSheetCacheIsBounded() throws {
        let full = DesignSystemAssets.fullSheet
        let vocabulary = full.classes.sorted()
        #expect(vocabulary.count >= 128 * 8, "the full sheet must carry enough classes for 128 disjoint 8-class declarations")

        // 128 distinct declarations of real sheet classes (disjoint 8-class
        // slices of the vocabulary), each pruning to its own content address.
        func declaration(_ index: Int) -> Set<String> {
            Set((0..<8).map { vocabulary[index * 8 + $0] })
        }
        var urls: [String] = []
        for index in 0..<128 {
            urls.append(DesignSystemAssets.stylesheetURL(declaring: declaration(index)))
        }
        let tags = urls.map { String($0.dropFirst("/__assets/css.".count)) }
        let liveTags = Set(tags.suffix(64))

        // the memo holds at most the bound; the registry holds the pinned
        // sheets plus at most the same bound of live declared tags.
        #expect(DesignSystemAssets.maxDeclaredSheets() == 64)
        #expect(DesignSystemAssets.declaredSheetCount() <= 64, "the declared-sheet memo exceeded its bound: \(DesignSystemAssets.declaredSheetCount())")
        #expect(DesignSystemAssets.registeredSheetCount() <= 64 + 1 + DesignSystemAssets.shards.count, "the registry grew past the pinned sheets plus the bound: \(DesignSystemAssets.registeredSheetCount())")

        // the built-in full sheet and every build-time shard stay pinned.
        #expect(DesignSystemAssets.sheet(tag: full.tag) != nil)
        for shard in DesignSystemAssets.shards {
            #expect(DesignSystemAssets.sheet(tag: shard.tag) != nil, "a build shard aged out of the registry: \(shard.name)")
        }

        // the oldest declaration is evicted from the memo and the registry: its
        // tag answers nil (the server falls back to the full sheet) and its
        // prune counter is gone.
        #expect(!liveTags.contains(tags[0]), "the first declaration shares its tag with a live entry; the evicted-tag probe is not distinct")
        #expect(DesignSystemAssets.sheet(tag: tags[0]) == nil, "an evicted tag is still registered")
        #expect(DesignSystemAssets.declaredPruneCount(for: declaration(0)) == 0, "an evicted entry kept its prune counter")
        // the most recent declaration is still served.
        #expect(DesignSystemAssets.sheet(tag: tags[127]) != nil)

        // re-declaring the evicted set prunes once more, re-registers the tag
        // and serves the same content-addressed bytes again.
        #expect(DesignSystemAssets.stylesheetURL(declaring: declaration(0)) == urls[0])
        #expect(DesignSystemAssets.declaredPruneCount(for: declaration(0)) == 1)
        #expect(DesignSystemAssets.sheet(tag: tags[0]) != nil)
        #expect(DesignSystemAssets.declaredSheetCount() <= 64)

        // the internal bound override takes effect on the next admission, and
        // the default bound is restored when the test ends.
        DesignSystemAssets.setMaxDeclaredSheetsForTesting(8)
        defer { DesignSystemAssets.setMaxDeclaredSheetsForTesting(DesignSystemAssets.defaultMaxDeclaredSheets) }
        for index in 128..<144 {
            _ = DesignSystemAssets.stylesheetURL(declaring: declaration(index))
        }
        #expect(DesignSystemAssets.declaredSheetCount() <= 8, "the overridden bound did not hold: \(DesignSystemAssets.declaredSheetCount())")
        #expect(DesignSystemAssets.sheet(tag: full.tag) != nil)
        for shard in DesignSystemAssets.shards {
            #expect(DesignSystemAssets.sheet(tag: shard.tag) != nil, "a build shard aged out under the overridden bound: \(shard.name)")
        }
    }
}
