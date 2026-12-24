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

    @Test("the pruner's class extractor reads selector classes only")
    func classExtractorReadsSelectorsOnly() {
        let css = #".card{color:red}.nav>.item:not(.hidden):is(.alt,.other){margin:0}[data-x=".fake"]{color:blue}#hero.lead:hover{display:block}@media (min-width:10px){.grid{gap:1px}}"#
        #expect(CSSRulePruner.classNames(in: css) == ["card", "nav", "item", "lead", "grid"])
    }
}
