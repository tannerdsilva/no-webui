import Foundation
import Testing
import WebUI
import WebUIBlocks
import WebUIBuild
import WebUIDesignSystem
import WebUIWire

// MARK: - page scopes

/// the page census: which design-system classes each shipped page renders, and
/// whether `designer/assets/page-scopes.txt` still says so.
///
/// the file is what the asset tool prunes the sheet against, so it is a build
/// input, not documentation — a page that grows a class without the file growing
/// is a page whose new rule gets pruned away. the pair of assertions below is
/// the same shape as the orphan ratchet: one direction forbids a missing entry,
/// the other forbids a stale one.
///
/// regenerate with `WEBUI_SCOPES_EMIT=1 swift test --filter PageScopeCensusTests`;
/// the emit path writes exactly the bytes `CSSScopeFile.render` produces, so the
/// committed file and a regenerated one are identical.
@Suite("PageScopeCensus")
struct PageScopeCensusTests {

    /// every shipped page, in the order the scope file lists them.
    static func pages() -> [(name: String, html: String)] {
        var pages: [(String, String)] = [
            ("showcase", ShowcasePage(state: ShowcaseState()).markup.html),
            ("blocks-index", WebUIBlocks.indexPage()),
        ]
        for block in WebUIBlocks.all {
            pages.append(("blocks-\(block.rawValue)", WebUIBlocks.page(for: block)))
        }
        return pages
    }

    static func scopes() -> [CSSPageScope] {
        pages().map { page in
            // a folded style's `w-…` class is declared by the page's own
            // `@layer host` block, not by the sheet; the census is a list of
            // *sheet* classes (it is what the pruner keeps rules for), so the
            // page's own layer is not part of it — listing those tokens would
            // ask the pruner to keep rules that do not exist.
            let sheetClasses = HTMLClassValidator.classes(in: page.html).filter { !$0.hasPrefix("w-") }
            return CSSPageScope(name: page.name, classes: Array(sheetClasses))
        }
    }

    /// the package root, from this file's location — the test runner's working
    /// directory is not the package root.
    static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // PageScopeCensusTests.swift
            .deletingLastPathComponent()   // WebUITests
            .deletingLastPathComponent()   // Tests
    }

    static var scopeFile: URL {
        packageRoot.appendingPathComponent("designer/assets/page-scopes.txt")
    }

    @Test("the committed scope file matches the pages it was generated from")
    func scopeFileIsCurrent() throws {
        let scopes = Self.scopes()
        if ProcessInfo.processInfo.environment["WEBUI_SCOPES_EMIT"] == "1" {
            let rendered = CSSScopeFile.render(scopes)
            try rendered.write(to: Self.scopeFile, atomically: true, encoding: .utf8)
            print("page-scopes: wrote \(Self.scopeFile.path) (\(scopes.count) scopes)")
        }
        let text = try String(contentsOf: Self.scopeFile, encoding: .utf8)
        let committed = try CSSScopeFile.parse(text)
        #expect(committed.map(\.name) == scopes.map(\.name), "the scope file lists a different page set")
        // growth: a page that renders a class the file omits would have that
        // class's rules pruned out of the page's own shard.
        for (page, scope) in zip(scopes, committed) {
            let missing = Set(page.classes).subtracting(scope.classes)
            #expect(missing.isEmpty, """
                page '\(page.name)' renders classes the scope file omits — rerun with \
                WEBUI_SCOPES_EMIT=1: \(missing.sorted().joined(separator: " "))
                """)
        }
        // tightness: a declared class no page renders keeps a rule alive for
        // nothing, which is the weight this slice exists to remove.
        let emitted = Set(scopes.flatMap(\.classes))
        for scope in committed {
            let stale = Set(scope.classes).subtracting(emitted)
            #expect(stale.isEmpty, "scope '\(scope.name)' declares classes no page emits: \(stale.sorted())")
        }
    }

    @Test("every class a shipped page renders is a class the sheet defines")
    func declaredClassesExist() {
        // the same test the document's `checkClasses` runs at render time, held
        // to every shipped page. `demo-section` is the showcase's documented
        // page-scoped wrapper (the sheet does not define it, by design); the
        // `chart__*` family carries inline styles and is a registered prefix.
        for page in Self.pages() {
            // `demo-section` is the showcase's documented page-scoped wrapper;
            // every `w-…` token is declared by the page's own host layer.
            let hostLayer = Set(HTMLClassValidator.classes(in: page.html).filter { $0.hasPrefix("w-") })
            let undefined = HTMLClassValidator.undefinedClasses(
                in: page.html, extra: hostLayer.union(["demo-section"])
            )
            #expect(undefined.isEmpty, "page '\(page.name)' renders undefined classes: \(undefined)")
        }
    }

    @Test("pruning the sheet to the page census drops most of it")
    func censusPrunesMostOfTheSheet() throws {
        // the number the slice is measured by. the full sheet is ~332 KB served;
        // a page's reachable set is a fraction of it, so the shard must be well
        // under half — and this assertion is a floor, not the exact value.
        let scopes = try CSSScopeFile.load(from: Self.scopeFile.path)
        let full = DesignSystemAssets.minifiedCss
        for scope in scopes {
            let outcome = CSSRulePruner.pruning(full, usedClasses: Set(scope.classes))
            #expect(
                outcome.outputBytes * 2 < outcome.inputBytes,
                "scope '\(scope.name)' pruned only to \(outcome.outputBytes) of \(outcome.inputBytes) bytes"
            )
            #expect(outcome.droppedRules > 0)
        }
    }

    @Test("a page that declares nothing links the full sheet; a declaring page does not")
    func fallbackToFullSheet() throws {
        // the fallback is the whole point of the opt-in shape: a document that
        // says nothing about its classes must render styled, so it links the full
        // sheet — and a page that declares must not.
        let quiet = WebUIDocument(title: "quiet", body: { Raw(.trusted("<div>hi</div>")) }).markup.html
        #expect(quiet.contains(DesignSystemAssets.stylesheetURL))
        #expect(DesignSystemAssets.stylesheetURL == DesignSystemAssets.fullSheet.url)

        let declaring = DesignSystemAssets.stylesheetURL(declaring: ["card", "button"])
        #expect(declaring != DesignSystemAssets.stylesheetURL)
        let sheet = try #require(DesignSystemAssets.sheet(tag: String(declaring.dropFirst("/__assets/css.".count))))
        #expect(sheet.css.utf8.count < DesignSystemAssets.minifiedCss.utf8.count)
        #expect(sheet.css.contains(".card"))
        #expect(!sheet.css.contains(".carousel"))

        let markup = #"<div class="card">hi</div>"#
        let pageURL = DesignSystemAssets.stylesheetURL(declaringClassesIn: markup)
        let declared = WebUIDocument(
            title: "declaring", body: { Raw(.trusted(markup)) }, stylesheetURL: pageURL
        ).markup.html
        #expect(declared.contains(pageURL))
        #expect(pageURL != DesignSystemAssets.stylesheetURL)
    }

    /// the 10.x string-scope door falls back to the full sheet rather than
    /// 404ing — the behaviour a page naming a scope the build did not produce
    /// still depends on, kept apart from the typed census above.
    @Test("a raw scope name the build did not produce falls back rather than 404ing")
    @available(*, deprecated, message: "string-scope door ping: the fallback is the door's own behaviour")
    func rawScopeNameFallsBack() {
        #expect(DesignSystemAssets.stylesheetURL(for: "no-such-scope") == DesignSystemAssets.stylesheetURL)
    }

    @Test("the declared sheet is smaller than the full sheet and keeps every token")
    func declaredSheetKeepsTokens() {
        let declared = DesignSystemAssets.declaredCss
        #expect(declared.utf8.count < DesignSystemAssets.minifiedCss.utf8.count)
        // the token vocabulary is generated from the working file, and the pruned
        // sheet must still declare all of it: `:root` carries no class selector,
        // so the pruner keeps it whole. this is the cross-check the token suite
        // relies on.
        for token in DesignToken.allCases {
            #expect(declared.contains(token.cssVariable + ":"), "pruned sheet dropped \(token.cssVariable)")
        }
    }
}
