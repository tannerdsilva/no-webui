import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - G-B02 veto remediation: document locale from the pass, page-region dedupe
//
// two of the B2 guardian's vetoes pinned here: `localization(for:)` must reach
// the delivered document's `<html lang dir>` (one locale call, never a second
// on the document), and every stateful scene ships exactly one page-region
// element — a self-wrapped body or a wrapping document must not nest a second.

// MARK: - fixtures

/// a stateful page whose catalog is arabic (RTL) whatever its state is.
private struct ArabPage: StatefulPage {
	struct State: Sendable { var count = 0 }

	func initialState() -> State { State() }

	func localization(for state: State) -> WebUILocalization? {
		WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl)
	}

	func body(_ state: State) -> some View {
		VStack { Text("count \(state.count)") }
	}
}

/// the scene twin: a `SceneStatefulPage` with the same catalog.
private struct ArabScenePage: SceneStatefulPage {
	struct State: Sendable { var count = 0 }

	init() {}

	func initialState() -> State { State() }

	func localization(for state: State) -> WebUILocalization? {
		WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl)
	}

	func body(_ state: State) -> some View {
		VStack { Text("count \(state.count)") }
	}
}

/// a scene page that renders the page region itself.
private struct SelfWrappedScenePage: SceneStatefulPage {
	struct State: Sendable { var count = 0 }

	init() {}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		Div(id: WebUIServer.pageRegion) { Text("self-wrapped \(state.count)") }
	}
}

/// a scene page with an UNNAMED control: its component id is minted at render
/// time, so a second walk of the body node would mint a different id.
private struct ControlScenePage: SceneStatefulPage {
	struct State: Sendable { var count = 0 }

	init() {}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack { Button("bump").on(.click, outcome: { _ in .fragments([]) }) }
	}
}

private struct ArabStringScenePath: StaticRoutePath { static let pattern: PathPattern = "/gbt-arab-string" }
private struct ArabNodeScenePath: StaticRoutePath { static let pattern: PathPattern = "/gbt-arab-node" }
private struct SelfWrappedNodePath: StaticRoutePath { static let pattern: PathPattern = "/gbt-self-node" }
private struct WrappingStringPath: StaticRoutePath { static let pattern: PathPattern = "/gbt-wrap-string" }
private struct WrappingNodePath: StaticRoutePath { static let pattern: PathPattern = "/gbt-wrap-node" }
private struct WrappingControlNodePath: StaticRoutePath { static let pattern: PathPattern = "/gbt-wrap-control" }

/// the rendered-body document with NO locale fields: the `<html lang dir>` must
/// come from the pass's catalog.
private func localeBlindRenderedDocument(
	_ body: RenderedBody,
	_ runtime: RuntimeConfig
) -> any BufferRendering {
	WebUIDocument(title: "scene", runtimeConfig: runtime, rendered: body)
}

/// the node document with NO locale fields.
private func localeBlindNodeDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	WebUIDocument(title: "scene", runtimeConfig: runtime) { node }
}

/// the plain node document (`HTMLDocument`), no locale of its own.
private func plainNodeDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	HTMLDocument(title: "scene", body: { node }, runtimeConfig: runtime)
}

/// a custom string document that wraps the loop's body in its own page-region
/// div (the shape every app wrote before the loop owned the region).
private func wrappingStringDocument(_ body: String, _ runtime: RuntimeConfig) -> String {
	WebUIDocument(
		title: "scene",
		body: { Div(id: WebUIServer.pageRegion) { Raw(UnsafeMarkup.trusted(body)) } },
		runtimeConfig: runtime
	).markup.html
}

/// a node document that wraps the loop's body node in its own page-region div.
private func wrappingNodeDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	WebUIDocument(title: "scene", body: { Div(id: WebUIServer.pageRegion) { node } }, runtimeConfig: runtime)
}

private struct ArabStringSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.renderedStateful(
			ArabStringScenePath.self,
			ArabScenePage.self,
			store: nil,
			document: localeBlindRenderedDocument
		)
	}
}

private struct ArabNodeSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			ArabNodeScenePath.self,
			ArabScenePage.self,
			store: nil,
			document: localeBlindNodeDocument
		)
	}
}

private struct SelfWrappedNodeApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			SelfWrappedNodePath.self,
			SelfWrappedScenePage.self,
			store: nil,
			document: plainNodeDocument
		)
	}
}

private struct WrappingStringApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			WrappingStringPath.self,
			ArabScenePage.self,
			store: nil,
			document: wrappingStringDocument
		)
	}
}

private struct WrappingNodeApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			WrappingNodePath.self,
			ArabScenePage.self,
			store: nil,
			document: wrappingNodeDocument
		)
	}
}

private struct WrappingControlNodeApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			WrappingControlNodePath.self,
			ControlScenePage.self,
			store: nil,
			document: wrappingNodeDocument
		)
	}
}

private func makePlan<App: WebApp>(_ app: App) -> WebAppPlan {
	App.plan(
		app: app,
		buildStamp: "0123456789ab",
		roomStorageRoot: FileManager.default.temporaryDirectory
	)
}

private func sceneMarkup(_ plan: WebAppPlan, path: String, token: RenderToken) async throws -> String {
	let request = HTTPRequest(method: .get, path: path, renderToken: token)
	let response = try await RenderContext.$current.withValue(
		RenderContext(router: plan.events, session: token.session)
	) {
		try await plan.router.respond(to: request)
	}
	guard case .html(let markup) = response.body else {
		Issue.record("the scene route did not answer html")
		return ""
	}
	return markup.html
}

private func count(of needle: String, in text: String) -> Int {
	text.components(separatedBy: needle).count - 1
}

private var pageRegionAttribute: String { "id=\"\(WebUIServer.pageRegion.idToken)\"" }
private var arabicHTMLTag: String { "<html lang=\"ar-SA\" dir=\"rtl\">" }

// MARK: - the document learns the page's locale

@Suite("document locale from the pass")
struct DocumentLocalePassTests {

	@Test("plainDocument emits the page's catalog as <html lang dir> from one localization call")
	func plainDocumentEmitsThePagesLocale() async throws {
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: RouterTable())
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("gbt-locale-plain")
		)
		let rendered = try await pages.render(
			ArabPage(),
			for: request,
			document: SessionPages.plainDocument(title: "Locale")
		)
		let html = rendered.html.html
		#expect(html.contains(arabicHTMLTag), "the document must carry the page's lang/dir: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}

	@Test("a hosted custom DocumentBuilder with no locale of its own carries the page's lang/dir")
	func hostedCustomDocumentBuilderCarriesTheLocale() async throws {
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: RouterTable())
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("gbt-locale-custom")
		)
		let rendered = try await pages.render(ArabPage(), for: request, document: { doc in
			WebUIDocument(
				title: "Custom",
				runtimeConfig: RuntimeConfig(renderToken: doc.renderToken.value),
				rendered: doc.renderedBody
			).markup.html
		})
		let html = rendered.html.html
		#expect(html.contains(arabicHTMLTag), "a custom builder must inherit the pass catalog: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}

	@Test("a hosted custom builder that wraps doc.body still ships one page region")
	func hostedCustomWrappingBuilderShipsOneRegion() async throws {
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: RouterTable())
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("gbt-wrap-hosted")
		)
		let rendered = try await pages.render(ArabPage(), for: request, document: { doc in
			WebUIDocument(
				title: "Custom",
				body: { Div(id: WebUIServer.pageRegion) { Raw(UnsafeMarkup.trusted(doc.body)) } },
				runtimeConfig: RuntimeConfig(renderToken: doc.renderToken.value)
			).markup.html
		})
		let html = rendered.html.html
		#expect(count(of: pageRegionAttribute, in: html) == 1, "expected one page region, got: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}

	@Test("the structural collapse tolerates whitespace between the wrappers")
	func structuralCollapseToleratesWhitespace() {
		let token = WebUIServer.pageRegion.idToken
		let html = "<div id=\"\(token)\">\n<div id=\"\(token)\">body</div>\n</div>"
		let collapsed = WebUIServer.strippingDuplicatePageRegion(in: html)
		#expect(count(of: pageRegionAttribute, in: collapsed) == 1)
		#expect(collapsed.contains("body"))
		// no duplicate wrapper: nothing left to strip is a no-op
		#expect(WebUIServer.strippingDuplicatePageRegion(in: collapsed) == collapsed)
	}

	@Test("a rendered-body scene document with no locale of its own carries the page's lang/dir")
	func renderedSceneDocumentCarriesTheLocale() async throws {
		let plan = makePlan(ArabStringSceneApp())
		let html = try await sceneMarkup(
			plan,
			path: ArabStringScenePath.pattern.pattern,
			token: RenderToken("gbt-locale-rendered-scene")
		)
		#expect(html.contains(arabicHTMLTag), "the scene document must carry the page's lang/dir: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}

	@Test("a .viewStateful scene document with no locale of its own carries the page's lang/dir")
	func viewStatefulSceneDocumentCarriesTheLocale() async throws {
		let plan = makePlan(ArabNodeSceneApp())
		let html = try await sceneMarkup(
			plan,
			path: ArabNodeScenePath.pattern.pattern,
			token: RenderToken("gbt-locale-node-scene")
		)
		#expect(html.contains(arabicHTMLTag), "the view scene document must carry the page's lang/dir: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}
}

// MARK: - one page-region element per delivered page

@Suite("page region dedupe across scene doors")
struct PageRegionDedupeTests {

	@Test("a self-wrapped .viewStateful body ships one page region, not two")
	func selfWrappedNodeSceneShipsOneRegion() async throws {
		let plan = makePlan(SelfWrappedNodeApp())
		let html = try await sceneMarkup(
			plan,
			path: SelfWrappedNodePath.pattern.pattern,
			token: RenderToken("gbt-self-node")
		)
		#expect(count(of: pageRegionAttribute, in: html) == 1, "expected one page region, got: \(html.prefix(400))")
		#expect(html.contains("self-wrapped 0"))
	}

	@Test("a custom .stateful string document that wraps the body ships one page region")
	func wrappingStringSceneDocumentShipsOneRegion() async throws {
		let plan = makePlan(WrappingStringApp())
		let html = try await sceneMarkup(
			plan,
			path: WrappingStringPath.pattern.pattern,
			token: RenderToken("gbt-wrap-string")
		)
		#expect(count(of: pageRegionAttribute, in: html) == 1, "expected one page region, got: \(html.prefix(400))")
		#expect(html.contains("count 0"))
		#expect(html.contains("<div id=\"\(WebUIServer.pageRegion.idToken)\">"))
	}

	@Test("a .viewStateful document that wraps the body node ships one page region")
	func wrappingNodeSceneDocumentShipsOneRegion() async throws {
		let plan = makePlan(WrappingNodeApp())
		let html = try await sceneMarkup(
			plan,
			path: WrappingNodePath.pattern.pattern,
			token: RenderToken("gbt-wrap-node")
		)
		#expect(count(of: pageRegionAttribute, in: html) == 1, "expected one page region, got: \(html.prefix(400))")
		#expect(html.contains("count 0"))
	}

	@Test("a wrapping node document with an unnamed control still ships one page region")
	func wrappingNodeDocumentWithUnnamedControlShipsOneRegion() async throws {
		let plan = makePlan(WrappingControlNodeApp())
		let html = try await sceneMarkup(
			plan,
			path: WrappingControlNodePath.pattern.pattern,
			token: RenderToken("gbt-wrap-control")
		)
		#expect(count(of: pageRegionAttribute, in: html) == 1, "expected one page region, got: \(html.prefix(400))")
		#expect(html.contains("bump"))
		#expect(!html.contains("<div id=\"\(WebUIServer.pageRegion.idToken)\"><div id=\"\(WebUIServer.pageRegion.idToken)\">"))
	}
}
