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

    @Test("runtimeStateClasses are full-sheet classes and survive a single-class prune")
    func runtimeStateClassesAreFullSheetClasses() throws {
        let runtime = DesignSystemAssets.runtimeStateClasses
        #expect(runtime == ["tr--selected", "tr--expanded", "empty-state", "fill-slot", "icon"])
        #expect(runtime.isSubset(of: DesignSystemAssets.fullSheet.classes))
        // the union is unconditional: a page that declares the table component
        // still ships every runtime-state rule, whatever state the page reaches
        // later. the `tr--*` rules are scoped `.table tbody tr.tr--selected`, so
        // the owning component class (`table`) is the declaration that makes
        // them reachable — the runtime state rides beside it, never alone.
        let url = DesignSystemAssets.stylesheetURL(declaring: ["table"])
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.classes.contains("table"))
        for name in runtime {
            #expect(sheet.classes.contains(name), "a single-class prune dropped the runtime-state class \(name)")
        }
        #expect(!sheet.classes.contains("carousel"))
    }

    @Test("an empty declaration still prunes: structural + engine + runtime-state classes, not the full sheet")
    func emptyDeclarationPrunes() throws {
        let url = DesignSystemAssets.stylesheetURL(declaring: [])
        #expect(url != DesignSystemAssets.stylesheetURL)
        let tag = String(url.dropFirst("/__assets/css.".count))
        let sheet = try #require(DesignSystemAssets.sheet(tag: tag))
        #expect(sheet.name == "declared")
        #expect(sheet.css.utf8.count < DesignSystemAssets.minifiedCss.utf8.count)
        #expect(sheet.css.contains("--color-primary-500"))
        // the component-independent runtime-state classes survive; the
        // `.table`-scoped `tr--*` rules need the table component declared (see
        // the single-class test above).
        for name in ["empty-state", "fill-slot", "icon"] {
            #expect(sheet.classes.contains(name), "an empty declaration dropped the runtime-state class \(name)")
        }
        #expect(!sheet.classes.contains("carousel"))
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

    @Test("the consumer-shard budget row pins this measurement: 43,338 raw -> headroomPin 43,800")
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
        // (41,771 before the runtime-state union: +1,567 B for the five
        // runtime-state classes' rules).
        #expect(raw == 43_338, "automatic shard raw moved: \(raw)")
        let fullRaw = DesignSystemAssets.minifiedCss.utf8.count
        #expect(fullRaw == 252_661)
        let prunePct = 100.0 * (1.0 - Double(raw) / Double(fullRaw))
        #expect(String(format: "%.1f", prunePct) == "82.8", "prune pct: \(prunePct)")
        #expect(prunePct >= 82.0)
        // headroomPin(43,338) = 43,800: the smallest hundred at or above
        // max(raw + 100, ceil(1% of raw)) — 43,772 -> 43,800, +462 B (the 1% term,
        // 434 B, dominates the +100 floor; 43,500 is only the +100 term rounded up).
        let floor = max(raw + 100, (raw * 101 + 99) / 100)
        let pin = ((floor + 99) / 100) * 100
        #expect(pin == 43_800)
        #expect(43_800 - raw == 462)
        #expect(raw <= 43_800)
        // the budget plugin carries the same measured constant and ceiling, the
        // headroom policy check and the breach rule that trips past 43,800.
        let pluginPath = packageRoot().appendingPathComponent("Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift")
        let plugin = try String(contentsOf: pluginPath, encoding: .utf8)
        #expect(plugin.contains("private static let consumerShardName = \"consumer-shard\""))
        #expect(plugin.contains("private static let consumerShardMeasured = 43_338"))
        #expect(plugin.contains("private static let consumerShardCeiling = 43_800"))
        #expect(plugin.contains("breaches.append(\"consumer shard \\(consumerShardName): \\(raw) raw bytes > \\(ceiling) pinned\")"))
        #expect(plugin.contains("if ceiling != headroomPin(raw) {"))
        // the build-time page-shard rows still hold their D-C3-fix pins (the
        // runtime-state union is render-time only; the build-time shard bytes
        // are unchanged).
        #expect(plugin.contains("private static let pageShardCeiling = (raw: 40_000, gz: 7_900, br: 6_900)"))
        #expect(plugin.contains("private static let showcaseShardCeiling = (raw: 115_100, gz: 18_600, br: 15_700)"))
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
