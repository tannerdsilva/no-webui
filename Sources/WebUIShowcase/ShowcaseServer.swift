import Foundation
import Logging
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIBlocks

// MARK: - the showcase app
//
// the live showcase is one `WebApp`: two routes (the showcase at `/` plus the
// historic `/index.html` alias the request-render init served), one stateful
// scene, and one process-wide store — the demo shape where two tabs are two
// views of one model. `WebApp.main()` is the only launch door: it mints the
// build stamp, folds the render token / stamp / capabilities into every page's
// `RuntimeConfig`, and runs the one `ServiceGroup`. the hand-rolled
// `EventRouter` + `Router` + `WebUIServer` + `ServiceGroup` bootstrap that used
// to live here is gone.

/// the showcase's typed route: the page's own path, spelled once.
struct ShowcasePath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// the historic alias: the path the render-closure init answered beside `/`.
struct ShowcaseIndexPath: StaticRoutePath {
	static let pattern = PathPattern("/index.html")
}

/// the showcase as a stateful scene.
///
/// `ShowcasePage` renders from the store's committed value; the binding the
/// render loop hands this page is what every wired handler commits through
/// (`ShowcaseStateDoor`), so a click mutates the app's store and the re-render
/// reads the committed state — no page-owned lock, no stale copy.
struct ShowcaseScene: SceneStatefulPage {
	typealias State = ShowcaseState
	typealias Body = ShowcasePage

	init() {}

	func initialState() -> ShowcaseState { ShowcaseState() }

	func body(_ state: Binding<ShowcaseState>) -> ShowcasePage {
		ShowcasePage(state: state.wrappedValue)
	}
}

// MARK: - the document

/// the page scope the showcase declares to the build.
///
/// `designer/assets/page-scopes.txt` names it `showcase`, and the generated
/// `PageScope.showcase` is that name as a typed member — so both the live
/// server and the generated artifact link the shard the build pruned for
/// exactly this scope without either spelling the string (a drifted name is
/// answered with the full sheet, silently).
enum ShowcaseSheetScope {
	/// the scope this page declares.
	static let scope = PageScope.showcase

	/// the pruned sheet url the build produced for this scope.
	static var stylesheetURL: String { DesignSystemAssets.stylesheetURL(for: scope) }
}

/// dev page: class validation is on by default so a typo'd class is loud, and
/// `--no-class-check` serves/measures the page without the validator in the
/// request path.
let showcaseChecksClasses = !CommandLine.arguments.contains("--no-class-check")

/// the document one rendered body is wrapped in.
///
/// the body is wrapped in `WebUIServer.pageRegion` — the typed target an
/// in-place `navigate` patches, so the region the server addresses and the one
/// the page renders are one declaration — and the runtime config (this render's
/// token, the build's stamp, the capabilities the app declares) travels
/// verbatim. the sheet is the pruned shard the build produced for this page's
/// declared scope (D19): the live page and the frozen artifact link the same
/// one.
@Sendable func showcaseDocument(
	_ page: ViewNode,
	_ runtime: RuntimeConfig?,
	checkClasses: Bool = showcaseChecksClasses
) -> WebUIDocument {
	HTMLClassValidator.onUndefined = { className in
		// the one page-scoped structural wrapper (documented in the class pin
		// test) — everything else should be in the sheet.
		if className == "demo-section" { return }
		Logger(label: "webui.showcase-server").warning(
			"undefined design-system class on showcase: \(className)"
		)
	}
	return WebUIDocument(
		title: "WebUI Showcase",
		// the page NODE, not its pre-rendered bytes: an opaque `Raw` body hides
		// every `w-…` token from the harvest, so the page's own folded styles
		// shipped no `@layer host` rule at all and the elements rendered unstyled.
		body: { Div(id: WebUIServer.pageRegion) { page } },
		includeRuntime: true,
		runtimeConfig: runtime,
		rawStyles: [ShowcaseStyles.narrowCSS, ShowcaseOverflowStyles.rawCSS],
		styleSheets: [ShowcaseStyles.sheet],
		stylesheetURL: ShowcaseSheetScope.stylesheetURL,
		checkClasses: checkClasses
	)
}

// MARK: - the app

/// the live showcase, as one `WebApp`.
struct WebUIShowcaseApp: WebApp {
	/// the demo's state belongs to the process, not to a tab: two tabs are two
	/// views of one model, which is what `store:` (rather than `nil`) says.
	let state: Store<ShowcaseState>
	let port: Int

	init() {
		self.init(port: selectorPort("--serve", default: 9092))
	}

	init(port: Int) {
		self.port = port
		self.state = Store(ShowcaseState())
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			ShowcasePath.self,
			ShowcaseScene.self,
			store: state,
			document: { node, runtime in showcaseDocument(node, runtime) }
		)
		WebSceneItem.stateful(
			ShowcaseIndexPath.self,
			ShowcaseScene.self,
			store: state,
			document: { node, runtime in showcaseDocument(node, runtime) }
		)
	}
}

// MARK: - render profiling

/// instrumented render profile. the page render is the server's entire cost on
/// a small box, so this attributes it: the page itself (with and without class
/// validation), a synthetic N-node tree for the *generic* per-node overhead,
/// and the three micro-paths the render leans on (id minting, escaping, string
/// growth).
///
/// every render here is wrapped in a `RenderContext`, exactly as the server
/// does. without it each handler registration logs a warning, and those log
/// writes land inside the timed region — the first version of this bench did
/// that and inflated every number.
func renderBench(n: Int) {
    let state = ShowcaseState()
    let router = EventRouter()
    let ctx = RenderContext(router: router)

    func report(_ label: String, iterations: Int, _ body: () -> Void) {
        body()  // warm
        let t0 = Date().timeIntervalSince1970
        for _ in 0..<iterations { body() }
        let ms = (Date().timeIntervalSince1970 - t0) * 1000 / Double(iterations)
        print(label.padding(toLength: 38, withPad: " ", startingAt: 0) + String(format: "%9.3f ms", ms))
    }

    print("=== page render (server-shaped: RenderContext present) ===")
    for check in [true, false] {
        report("page, class-check \(check ? "on " : "off")", iterations: n) {
            _ = RenderContext.$current.withValue(ctx) {
                showcaseDocument(ShowcasePage(state: state).viewNode, nil, checkClasses: check).markup.html
            }
        }
    }

    print("=== synthetic tree: generic per-node cost ===")
    let nodes = 2000
    let tree = VStack(spacing: 0) {
        ForEach(0..<nodes) { i in
            Div { Text("row \(i)") }
        }
    }
    report("synthetic \(nodes) div+text nodes", iterations: max(5, n / 4)) {
        _ = RenderContext.$current.withValue(ctx) { tree.markup.html }
    }

    // the same shape, but every node carries one handler — this is the row that
    // makes the modifier path a number instead of an argument. one handler per
    // node costs one router registration per node per render, so keep the
    // iteration count where `renders * 1000` stays under the router's 10_000
    // handler cap: past it every registration logs a warning inside the timed
    // region and the number becomes noise.
    let handlerNodes = 1000
    let handlerTree = VStack(spacing: 0) {
        ForEach(0..<handlerNodes) { i in
            Div { Text("row \(i)") }.on(.click, outcome: { _ in .fragments([]) })
        }
    }
    report("synthetic \(handlerNodes) onClick nodes", iterations: max(5, n / 4)) {
        _ = RenderContext.$current.withValue(ctx) { handlerTree.markup.html }
    }

    print("=== micro paths the render leans on ===")
    report("nextComponentID (mutex + string alloc)", iterations: 200_000) {
        _ = router.nextComponentID()
    }
    // uppercase on purpose: the orphan ratchet scans every token in Sources/,
    // so a lowercase sample containing a real class name would mark that class
    // reachable and fail the baseline-tightness test.
    let clean = "PLAIN_PROSE 12345 MIXED_CASE_TOKENS"
    report("htmlEscape (nothing to escape)", iterations: 200_000) {
        _ = htmlEscape(clean)
    }
    let dirty = "<A HREF=\"X\">TOM & JERRY'S</A>"
    report("htmlEscape (escapables present)", iterations: 200_000) {
        _ = htmlEscape(dirty)
    }
    let pieces = (0..<2850).map { "chunk\($0)_abcdefghij" }
    report("string growth: 2850 plain appends", iterations: 200) {
        var s = ""
        for p in pieces { s += p }
        _ = s.utf8.count
    }
    report("string growth: same + reserveCapacity", iterations: 200) {
        var s = ""
        s.reserveCapacity(60_000)
        for p in pieces { s += p }
        _ = s.utf8.count
    }

    // A/B on identical input: the retired Swift-Regex scanner against the
    // shipped byte scanner, each doing the same work (tokenize the page, then
    // subtract the sheet's classes). the first bench reported the difference
    // between these two as ~42 ms, but that comparison was polluted by log
    // writes inside the timed region — this one is not.
    let html = RenderContext.$current.withValue(ctx) {
        showcaseDocument(ShowcasePage(state: state).viewNode, nil, checkClasses: false).markup.html
    }
    let defined = HTMLClassValidator.definedClasses()
    let retired = /class\s*=\s*["']([^"']*)["']/
    report("validation, RETIRED regex form", iterations: max(3, n / 4)) {
        var tokens = Set<String>()
        for match in html.matches(of: retired) {
            for token in match.output.1.split(whereSeparator: \.isWhitespace) {
                tokens.insert(String(token))
            }
        }
        _ = defined.subtracting(tokens).count
    }
    report("validation, SHIPPED byte form", iterations: max(3, n / 4)) {
        _ = HTMLClassValidator.undefinedClasses(in: html).count
    }
    print("   (page under test: \(html.utf8.count) bytes, sheet: \(defined.count) classes)")
}

// MARK: - the process door

/// the showcase server's entry: `--render-bench <n>` profiles and returns,
/// anything else hosts the app.
struct WebUIShowcaseServer {
    static func run(port: Int) async throws {
        if let i = CommandLine.arguments.firstIndex(of: "--render-bench"),
           i + 1 < CommandLine.arguments.count,
           let n = Int(CommandLine.arguments[i + 1]) {
            renderBench(n: n)
            return
        }
        try await WebUIShowcaseApp(port: port).run()
    }
}
