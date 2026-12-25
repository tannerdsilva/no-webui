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
        #expect(sha == "c97ea0900e6ec41de1c6c9682c9b95cdc73c29a7e264ba19704fdae123101c7a", "default full page sha drifted: \(sha) bytes=\(html.utf8.count)")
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
        #expect(SheetClass.allCount == 1_500)
        #expect(full.classes.count == 1_512)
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
            "tr--selected", "tr--expanded",
            "empty-state", "empty-state__icon", "empty-state__title", "empty-state__message",
            "fill-slot", "icon",
            "typing", "typing--inline", "typing__dot",
            "validation", "validation--success", "validation--warning", "validation--error",
            "validation__icon", "validation__text",
        ])
        #expect(runtime.count == 17)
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
        #expect(Set(families.keys) == ["table", "table__row", "avatar-stack"])
        #expect(families["table"] == [
            "tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded",
            "table__detail", "table__detail-row", "table__detail-label",
            "table__empty", "table__empty-icon", "table__empty-title", "table__empty-message",
            "fill-slot", "icon",
            "table__expand-icon", "table__expand", "table__expand-btn", "table__expand-col",
            "table__select", "table__select-col",
        ])
        #expect(families["table__row"] == families["table"])
        #expect(families["avatar-stack"] == [
            "avatar", "avatar--md", "avatar--initials", "avatar--more",
            "avatar__img", "avatar__img--letter", "avatar__img--sm",
            "avatar__initials", "avatar__status",
        ])
        for family in families.values {
            for token in family {
                #expect(DesignSystemAssets.fullSheet.classes.contains(token), "keyed runtime class not in the sheet: \(token)")
            }
        }
        // the flat table and the keyed families are disjoint from the witnesses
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
        // `table` carries the table state/detail/empty family (its witness).
        let table = try shard(["table"])
        for token in ["tr--selected", "tr--expanded", "table__row--selected", "table__row--expanded", "table__detail", "table__empty"] {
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

    // MARK: - the census

    @Test("census: every literal-emitted class token is in the runtime/keyed table or on a resting render path")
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
        let table = DesignSystemAssets.runtimeStateClasses
            .union(DesignSystemAssets.runtimeFamilyClasses.values.flatMap { $0 })
        let resting = Set(Self.restingLiteralClasses)
        #expect(emitted.count == 141, "census population moved: \(emitted.count)")
        // the two sets are disjoint and every token is a sheet class
        #expect(resting.isDisjoint(with: table))
        #expect(resting.isSubset(of: full.classes))
        // every literal token is either in the runtime/keyed table or pinned as
        // a resting render-path class; a new literal fails here until classified.
        #expect(emitted.subtracting(table) == resting, "literal class tokens drifted: \(emitted.subtracting(table).symmetricDifference(resting).sorted())")
        // the post-paint state literals are covered by the table, never the resting pin
        for postPaint in ["tr--selected", "tr--expanded", "fill-slot", "validation__text"] {
            #expect(emitted.contains(postPaint))
            #expect(table.contains(postPaint), "post-paint literal \(postPaint) must be in the runtime table")
        }
        // the table holds no token the sheet cannot style
        #expect(table.isSubset(of: full.classes))
    }

    /// literal contexts that are not class emissions: element types, ids, form
    /// names, data domains, readable spellings, aria labels, messages.
    private static let nonClassLiteralContexts: [String] = [
        ".type(", ".name(", ".id(", ".value(", ".data(", ".role(", ".aria(", ".title(",
        "domain:", ".child(", ".childID(", ".child(spelling:", ".spelling", "DataIdentity(",
        "rawTextNames", ".language:", "language:", "title:", ".placeholder(", ".tabindex(", ".colspan(",
        "ariaLabel", "precondition(",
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

    /// the literal-emitted class tokens the design-system sources render on a
    /// component's own render path (a component's base class and the variant /
    /// placement / size / state modifiers its markup selects for the props it was
    /// constructed with). the page that renders the component declares them at
    /// first paint, so they are not the runtime table's business; the table holds
    /// the post-paint state families (the `tr--*` rows, `typing*`, `validation*`,
    /// `empty-state`, `fill-slot`, `icon`, and the keyed `table`/`avatar-stack`
    /// families). the census pins this list exactly: a new literal class name
    /// fails the test until it is classified.
    private static let restingLiteralClasses: [String] = [
        "accordion--card", "accordion--ghost", "align-center",
        "aspect--1-1", "aspect--16-9", "aspect--21-9", "aspect--3x4", "aspect--4-3", "aspect--9x16",
        "attachment--idle",
        "badge", "badge--danger", "badge--dot", "badge--info", "badge--lg", "badge--md",
        "badge--neutral", "badge--primary", "badge--secondary", "badge--sm", "badge--success", "badge--warning",
        "banner--neutral", "banner--primary", "banner--secondary",
        "breadcrumb__item", "breadcrumb__item--current",
        "card", "card--compact", "card--disabled", "card--elevated", "card--flat",
        "card--horizontal", "card--hover", "card--interactive", "card--outlined",
        "card-input__brand-icon--discover",
        "chat__bubble--received", "chat__bubble--sent", "color-picker",
        "date-picker__day", "date-picker__day--disabled", "date-picker__day--in-range",
        "date-picker__day--muted", "date-picker__day--range-end", "date-picker__day--range-start",
        "date-picker__day--selected", "date-picker__day--today", "delta--flat",
        "fab--danger", "fab--lg", "fab--secondary", "fab--sm",
        "field__hint", "field__hint--error", "field__hint--success",
        "grid", "grid--2", "grid--3", "grid--4",
        "inline-edit__input--error", "input", "kbd--lg", "kbd--sm", "list__icon",
        "mfa__step--current", "multiselect__chevron", "multiselect__option--selected",
        "multiselect__placeholder", "num", "otp--xl",
        "pagination__btn", "pagination__btn--active",
        "rating--xl", "rating__star--filled",
        "ring", "ring--danger", "ring--indeterminate", "ring--info", "ring--lg", "ring--neutral",
        "ring--secondary", "ring--sm", "ring--success", "ring--warning", "ring--xl",
        "segmented--lg", "segmented--md", "segmented--sm",
        "skeleton", "skeleton--rect", "slider--xl", "slider__input", "sort-cell",
        "stat", "stat--lg", "stat--sm", "stepper--xl",
        "table", "table--compact", "table--hoverable", "table--responsive", "table--striped",
        "tag--danger", "tag--ghost", "tag--info", "tag--outlined", "tag--primary",
        "tag--solid", "tag--success", "tag--warning", "tag__label",
        "timeline", "timeline--horizontal", "toast__close",
        "toggle--xl", "toggle__label",
        "tooltip--bottom", "tooltip--left", "tooltip--right", "tooltip--top",
        "tree", "tree--interactive", "tree__caret", "tree__caret--leaf", "tree__icon",
        "tree__node", "tree__node--open", "tree__row", "tree__row--selected",
        "wizard__step--completed", "wizard__step--current", "wizard__step--done", "wizard__step--error",
    ]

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

    @Test("the consumer-shard budget row pins this measurement: 34,647 raw -> headroomPin 35,000")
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
        // (43,338 before the class-exact pruner + the flat runtime-state table +
        // the keyed table/avatar-stack families: the BEM stem closure is gone,
        // so the dashboard shard keeps only the classes it declares and the
        // explicit runtime-state table; the dashboard declares `table`, so it
        // carries the keyed table family too).
        #expect(raw == 34_647, "automatic shard raw moved: \(raw)")
        let fullRaw = DesignSystemAssets.minifiedCss.utf8.count
        #expect(fullRaw == 252_661)
        let prunePct = 100.0 * (1.0 - Double(raw) / Double(fullRaw))
        #expect(String(format: "%.1f", prunePct) == "86.3", "prune pct: \(prunePct)")
        #expect(prunePct >= 82.0)
        // headroomPin(34,647) = 35,000: the smallest hundred at or above
        // max(raw + 100, ceil(1% of raw)) — 34,994 -> 35,000, +353 B (the 1% term,
        // 347 B, dominates the +100 floor).
        let floor = max(raw + 100, (raw * 101 + 99) / 100)
        let pin = ((floor + 99) / 100) * 100
        #expect(pin == 35_000)
        #expect(35_000 - raw == 353)
        #expect(raw <= 35_000)
        // the budget plugin carries the same measured constant and ceiling, the
        // headroom policy check and the breach rule that trips past 35,000.
        let pluginPath = packageRoot().appendingPathComponent("Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift")
        let plugin = try String(contentsOf: pluginPath, encoding: .utf8)
        #expect(plugin.contains("private static let consumerShardName = \"consumer-shard\""))
        #expect(plugin.contains("private static let consumerShardMeasured = 34_647"))
        #expect(plugin.contains("private static let consumerShardCeiling = 35_000"))
        #expect(plugin.contains("breaches.append(\"consumer shard \\(consumerShardName): \\(raw) raw bytes > \\(ceiling) pinned\")"))
        #expect(plugin.contains("if ceiling != headroomPin(raw) {"))
        // the build-time page-shard rows are re-measured for the class-exact
        // pruner too: the heaviest page shard is blocks-patterns raw (28,879) and
        // blocks-sidebar-* gz/br (5,965 / 5,245); showcase 93,107 / 15,422 / 13,235.
        #expect(plugin.contains("private static let pageShardCeiling = (raw: 29_200, gz: 6_100, br: 5_400)"))
        #expect(plugin.contains("private static let showcaseShardCeiling = (raw: 94_100, gz: 15_600, br: 13_400)"))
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
        #expect(DesignSystemAssets.fullSheet.classes.count == 1_512)
    }
}
