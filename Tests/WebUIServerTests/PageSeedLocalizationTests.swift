import Foundation
import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - B-D3: the render pass's seed, catalog and page region
//
// three doors on the render pass: `PageSeed` / `initialState(for:)` (a store
// seeded from the request's principal), `localization(for:)` (a catalog read
// off the state before the body renders, so the first render speaks it), and
// the page-region wrapper the loop puts around every body (so a whole-page
// refresh patches the region instead of reloading).

// MARK: - fixtures

/// a page whose first state knows who is asking.
private struct SeededPage: StatefulPage {
	struct State: Sendable, Equatable {
		var identityID: String?
		var roles: Set<String> = []
		var count = 0
	}

	func initialState() -> State { State() }

	func initialState(for seed: PageSeed) -> State {
		State(identityID: seed.identityID, roles: seed.roles)
	}

	func body(_ state: State) -> some View {
		VStack {
			Text("identity \(state.identityID ?? "guest")")
			Text("roles \(state.roles.sorted().joined(separator: ","))")
			Text("count \(state.count)")
		}
	}
}

/// a page that keeps the zero-argument seed: it inherits the default
/// `initialState(for:)` and never reads the seed.
private struct ZeroSeedPage: StatefulPage {
	struct State: Sendable, Equatable { var count = 0 }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		Text("count \(state.count)")
	}
}

/// what a body reads to prove which catalog the pass installed: the component
/// accessor, the document-level task-local, and the environment.
private struct CatalogProbe: View {
	@Environment(\.locale) var locale
	@Environment(\.direction) var direction

	var body: some View {
		VStack {
			Text("strings=\(RenderContext.currentStrings.save)")
			Text("document=\(RenderContext.documentLocalized?.strings.save ?? "none")")
			Text("locale=\(locale)")
			Text("direction=\(direction.rawValue)")
		}
	}
}

/// a page whose catalog follows its state: "ar" is the arabic catalog, "en"
/// names none (the ambient one).
private struct LocalizedPage: StatefulPage {
	struct State: Sendable, Equatable {
		var locale = "ar"
		var count = 0
	}

	func initialState() -> State { State() }

	func localization(for state: State) -> WebUILocalization? {
		guard state.locale == "ar" else { return nil }
		return WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl)
	}

	func body(_ state: State) -> some View {
		VStack {
			CatalogProbe()
			Text("count \(state.count)")
		}
	}
}

/// a page that renders the page region itself, so the loop's own wrapper must
/// not be nested inside a second element with the same id.
private struct SelfWrappedPage: StatefulPage {
	struct State: Sendable { var count = 0 }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		Div(id: WebUIServer.pageRegion) {
			Text("self-wrapped \(state.count)")
		}
	}
}

/// the region a control patches under the default `.elementID` policy.
@IDScope
private enum SeedRegion {
	case counter
}

/// a page with one patchable control and one value outside it, so the loop's
/// fragment verdict is observable through the wrapper.
private struct SplitPage: StatefulPage {
	struct State: Sendable, Equatable {
		var label = "zero"
		var heading = "heading"
	}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack {
			Text(state.heading)
			Button(state.label).on(.click, outcome: { _ in .fragments([]) }).region(SeedRegion.counter)
		}
	}
}

/// a page whose body reads `@Environment(\.principal)`.
private struct PrincipalPage: StatefulPage {
	struct State: Sendable { var count = 0 }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack {
			Text("id=\(EnvironmentValues.current.principal.identityID ?? "guest")")
			Text("roles=\(EnvironmentValues.current.principal.roles.sorted().joined(separator: ","))")
		}
	}
}

// MARK: - scene fixtures

private struct ScenePage: SceneStatefulPage {
	struct State: Sendable, Equatable { var count = 0 }

	init() {}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack { Text("count \(state.count)") }
	}
}

private struct SeedScenePath: StaticRoutePath { static let pattern: PathPattern = "/seed-scene" }

private struct SeedNodeScenePath: StaticRoutePath { static let pattern: PathPattern = "/seed-node-scene" }

/// a string document with no page region of its own: the loop's wrapper is the
/// only page region the delivered document carries.
private func regionlessDocument(_ body: String, _ runtime: RuntimeConfig) -> String {
	"<!doctype html><html><head><title>scene</title></head><body>\(body)</body></html>"
}

/// the node-preserving twin, for the `.viewStateful` arm.
private func nodeDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	HTMLDocument(title: "scene", body: { node }, runtimeConfig: runtime)
}

private final class PushSink: SessionPatchSink, Sendable {
	struct Push: Sendable {
		let updates: [FragmentUpdate]
		let session: RenderSessionID
	}

	private let pushes = Mutex<[Push]>([])
	private let sends = Mutex<[WSOutgoing]>([])

	func push(_ updates: [FragmentUpdate], to session: RenderSessionID) async {
		pushes.withLock { $0.append(Push(updates: updates, session: session)) }
	}

	func send(_ frame: WSOutgoing, to session: RenderSessionID) async {
		sends.withLock { $0.append(frame) }
	}

	var recordedPushes: [Push] { pushes.withLock { $0 } }
	var recordedSends: [WSOutgoing] { sends.withLock { $0 } }
}

private struct SceneApp: WebApp {
	let store: Store<ScenePage.State>?

	init() { self.init(store: nil) }

	init(store: Store<ScenePage.State>?) { self.store = store }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			SeedScenePath.self,
			ScenePage.self,
			store: store.map { $0 as any SceneStore },
			document: regionlessDocument
		)
	}
}

private struct NodeSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			SeedNodeScenePath.self,
			ScenePage.self,
			store: nil,
			document: nodeDocument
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

/// one scene render through the plan's router, answering the delivered markup.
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

private func waitUntil(
	timeout: Duration = .seconds(2),
	_ condition: @Sendable () -> Bool
) async -> Bool {
	let deadline = ContinuousClock.now + timeout
	while ContinuousClock.now < deadline {
		if condition() { return true }
		try? await Task.sleep(for: .milliseconds(2))
	}
	return condition()
}

/// how often `needle` occurs in `text`.
private func count(of needle: String, in text: String) -> Int {
	text.components(separatedBy: needle).count - 1
}

/// the page region's opening tag as the loop writes it.
private var pageRegionOpen: String { "<div id=\"\(WebUIServer.pageRegion.idToken)\">" }

/// the page region's attribute as a document carries it.
private var pageRegionAttribute: String { "id=\"\(WebUIServer.pageRegion.idToken)\"" }

// MARK: - PageSeed / initialState(for:)

@Suite("page seed")
struct PageSeedTests {

	@Test("PageSeed carries its session key, identity and roles, anonymous by default")
	func pageSeedStoresFields() {
		let key = SessionKey(hash: [1, 2, 3])
		let bare = PageSeed(sessionKey: key)
		#expect(bare.sessionKey == key)
		#expect(bare.identityID == nil)
		#expect(bare.roles.isEmpty)

		let named = PageSeed(sessionKey: key, identityID: "alice", roles: ["admin"])
		#expect(named.identityID == "alice")
		#expect(named.roles == ["admin"])
		#expect(named.principal == PagePrincipal(identityID: "alice", roles: ["admin"]))
		#expect(bare.principal == .anonymous)
	}

	@Test("initialState(for:) defaults to initialState()")
	func initialStateForDefaultsToInitialState() {
		let page = ZeroSeedPage()
		let seed = PageSeed(sessionKey: SessionKey(hash: [9]), identityID: "alice", roles: ["admin"])
		#expect(page.initialState(for: seed) == page.initialState())
	}

	@Test("initialState(for:) sees the seed's identity and roles")
	func initialStateForSeesTheSeed() {
		let seed = PageSeed(sessionKey: SessionKey(hash: [4]), identityID: "alice", roles: ["admin", "editor"])
		let state = SeededPage().initialState(for: seed)
		#expect(state.identityID == "alice")
		#expect(state.roles == ["admin", "editor"])

		let anonymous = SeededPage().initialState(for: PageSeed(sessionKey: seed.sessionKey))
		#expect(anonymous.identityID == nil)
		#expect(anonymous.roles.isEmpty)
	}

	@Test("PageSeed(from:) maps an AuthContext's session key, identity and roles")
	func pageSeedFromAuthContext() async throws {
		let store = InMemoryAuthSessionStore()
		let login = try await Fixture.logIn(store: store, identityID: "alice")
		let principal = AuthContext(session: login.session, identity: Identity(id: "alice", roles: ["admin"]))
		let seed = PageSeed(from: principal)
		#expect(seed.sessionKey == SessionKey(hash: login.session.tokenHash))
		#expect(seed.sessionKey == login.sessionKey)
		#expect(seed.identityID == "alice")
		#expect(seed.roles == ["admin"])

		// a session with no identity: anonymous, still keyed by its session.
		let anonymous = PageSeed(from: AuthContext(session: login.session))
		#expect(anonymous.sessionKey == login.sessionKey)
		#expect(anonymous.identityID == nil)
		#expect(anonymous.roles.isEmpty)
	}

	@Test("SessionPages.render seeds a new store from the request's principal and keeps it")
	func sessionPagesSeedsFromThePrincipal() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice", roles: ["admin"])),
			renderToken: RenderToken("seed-render")
		)

		let first = try await pages.render(SeededPage(), for: request, document: { doc in doc.body })
		#expect(first.html.html.contains("identity alice"))
		#expect(first.html.html.contains("roles admin"))

		// the seeded store is the session's store: a commit through it is what
		// the next render serves, and the seed is not applied a second time.
		let store = try await pages.store(for: PageSeed(from: request.principal).sessionKey) {
			SeededPage.State()
		}
		store.commit { $0.count += 1 }
		let second = try await pages.render(SeededPage(), for: request, document: { doc in doc.body })
		#expect(second.html.html.contains("identity alice"))
		#expect(second.html.html.contains("count 1"))
	}

	@Test("a page that keeps the zero-argument seed renders its initialState through the host")
	func zeroSeedPageRendersThroughTheHost() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice", roles: ["admin"])),
			renderToken: RenderToken("zero-seed-render")
		)
		let rendered = try await pages.render(ZeroSeedPage(), for: request, document: { doc in doc.body })
		#expect(rendered.html.html == "count 0" || rendered.html.html.contains("count 0"))
		#expect(!rendered.html.html.contains("alice"))
	}

	@Test("SessionPages.render sets the pass's principal from the request")
	func sessionPagesRenderSetsThePrincipal() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice", roles: ["admin"])),
			renderToken: RenderToken("principal-render")
		)
		let rendered = try await pages.render(PrincipalPage(), for: request, document: { doc in doc.body })
		#expect(rendered.html.html.contains("id=alice"))
		#expect(rendered.html.html.contains("roles=admin"))

		// a second pass in the same session still carries it.
		let again = try await pages.render(PrincipalPage(), for: request, document: { doc in doc.body })
		#expect(again.html.html.contains("id=alice"))
	}
}

// MARK: - localization(for:)

@Suite("page localization")
struct PageLocalizationTests {

	private func loop(_ page: LocalizedPage, session: String) -> (StatefulPageSession<LocalizedPage>, RenderContext) {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(session))
		return (StatefulPageSession(page), context)
	}

	@Test("localization(for:) defaults to nil")
	func localizationDefaultsToNil() {
		#expect(ZeroSeedPage().localization(for: ZeroSeedPage.State()) == nil)
		#expect(LocalizedPage().localization(for: LocalizedPage.State(locale: "en")) == nil)
		#expect(LocalizedPage().localization(for: LocalizedPage.State(locale: "ar")) != nil)
	}

	@Test("the first render already speaks the page's catalog")
	func firstRenderSpeaksTheCatalog() throws {
		let (page, context) = loop(LocalizedPage(), session: "localized-first-render")
		// no warm-up render: the very first pass must speak the locale.
		let first = try #require(page.render(in: context))
		#expect(first.html.contains("strings=حفظ"), "currentStrings must read the page's catalog on pass one")
		#expect(first.html.contains("document=حفظ"), "documentLocalized must be installed around the body walk")
		#expect(first.html.contains("locale=ar-SA"))
		#expect(first.html.contains("direction=rtl"))
		#expect(!first.html.contains("strings=Save"), "the english catalog leaked into the first render")
	}

	@Test("localization(for:) answering nil leaves the bytes unchanged")
	func nilLocalizationKeepsTheAmbientCatalog() throws {
		struct PlainPage: StatefulPage {
			struct State: Sendable { var locale = "en" }
			func initialState() -> State { State() }
			func body(_ state: State) -> some View { CatalogProbe() }
		}
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("localized-none"))
		let rendered = try #require(StatefulPageSession(PlainPage()).render(in: context))
		#expect(rendered.html.contains("strings=Save"))
		#expect(rendered.html.contains("document=none"))
		#expect(rendered.html.contains("locale=en"))
		#expect(rendered.html.contains("direction=ltr"))
	}

	@Test("the catalog follows the state across passes and resumes on the router")
	func catalogFollowsTheState() throws {
		let (page, context) = loop(LocalizedPage(), session: "localized-follow")
		_ = try #require(page.render(in: context))
		// the adopted catalog is what a fragment render resumed later reads.
		#expect(RenderContext.resuming(context.router, session: context.session).locale == "ar-SA")

		page.store.commit { $0.locale = "en" }
		let second = try #require(page.patch(in: context))
		#expect(second.html.contains("strings=Save"))
		#expect(second.html.contains("document=none"))
		#expect(second.html.contains("locale=en"))
	}
}

// MARK: - the page-region wrapper

@Suite("page region wrapper")
struct PageRegionWrapperTests {

	private func loop(_ page: SplitPage, session: String) -> (StatefulPageSession<SplitPage>, RenderContext) {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(session))
		return (StatefulPageSession(page), context)
	}

	@Test("the loop wraps every rendered body in the page region, once")
	func loopWrapsTheBodyOnce() throws {
		let (page, context) = loop(SplitPage(), session: "region-wrap")
		let patch = try #require(page.patch(in: context))
		#expect(patch.html.hasPrefix(pageRegionOpen))
		#expect(patch.html.hasSuffix("</div>"))
		#expect(count(of: pageRegionAttribute, in: patch.html) == 1)
	}

	@Test("a page that renders its own page region ships one wrapper, not two")
	func selfWrappedPageShipsOneWrapper() throws {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("region-self"))
		let page = StatefulPageSession(SelfWrappedPage())
		let patch = try #require(page.patch(in: context))
		#expect(count(of: pageRegionAttribute, in: patch.html) == 1)
		#expect(patch.html.contains("self-wrapped 0"))
	}

	@Test("the loop's fragments stay control-level inside the page-region wrapper")
	func fragmentsStayControlLevel() throws {
		let (page, context) = loop(SplitPage(), session: "region-fragments")
		let first = try #require(page.patch(in: context))
		#expect(first.isFullPage)

		try page.store.mutate { $0.label = "one" }
		let patch = try #require(page.patch(in: context))
		#expect(!patch.isFullPage)
		#expect(patch.fragments.count == 1)
		#expect(patch.fragments.first?.id == SeedRegion.counter.idToken)
		#expect(patch.fragments.first?.id != WebUIServer.pageRegion.idToken)

		// a change outside every control is still a full page, not a wrapper fragment.
		try page.store.mutate { $0.heading = "renamed" }
		let outOfRegion = try #require(page.patch(in: context))
		#expect(outOfRegion.isFullPage)
		#expect(outOfRegion.fragments.isEmpty)
		#expect(outOfRegion.html.contains("renamed"))
	}

	@Test("plainDocument delivers exactly one page region for a loop body")
	func plainDocumentShipsOneWrapper() {
		let token = RenderToken("region-plain")
		let loopBody = "\(pageRegionOpen)<p>payload</p></div>"
		let html = SessionPages.plainDocument(title: "Region")(HostedDocument(body: loopBody, renderToken: token))
		#expect(count(of: pageRegionAttribute, in: html) == 1)
		#expect(html.contains(loopBody))
		#expect(html.contains(token.value))
	}

	@Test("plainDocument still wraps a bare body in one page region")
	func plainDocumentWrapsABareBody() {
		let token = RenderToken("region-bare")
		let html = SessionPages.plainDocument(title: "Region")(HostedDocument(body: "<p>bare</p>", renderToken: token))
		#expect(count(of: pageRegionAttribute, in: html) == 1)
		#expect(html.contains("\(pageRegionOpen)<p>bare</p></div>"))
	}

	@Test("a hosted render ships one page region around the loop's wrapped body")
	func hostedRenderShipsOneRegion() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session),
			renderToken: RenderToken("region-hosted")
		)
		let rendered = try await pages.render(SplitPage(), for: request)
		let html = rendered.html.html
		#expect(count(of: pageRegionAttribute, in: html) == 1)
		#expect(html.contains(pageRegionOpen))
	}

	@Test("a stateful scene's regionless document still carries the page region")
	func statefulSceneDocumentCarriesTheRegion() async throws {
		let plan = makePlan(SceneApp())
		let token = RenderToken("region-scene")
		let html = try await sceneMarkup(plan, path: SeedScenePath.pattern.pattern, token: token)
		#expect(count(of: pageRegionAttribute, in: html) == 1)
		#expect(html.contains(pageRegionOpen))
	}

	@Test("a .viewStateful scene's document carries the page region around the body node")
	func viewStatefulSceneDocumentCarriesTheRegion() async throws {
		let plan = makePlan(NodeSceneApp())
		let token = RenderToken("region-node-scene")
		let html = try await sceneMarkup(plan, path: SeedNodeScenePath.pattern.pattern, token: token)
		#expect(count(of: pageRegionAttribute, in: html) == 1)
		#expect(html.contains(pageRegionOpen))
		#expect(html.contains("count 0"))
	}

	@Test("a stateful scene's full-page patch is a page-region fragment, not a reload")
	func statefulSceneRefreshIsARegionPatch() async throws {
		let store = Store(ScenePage.State())
		let plan = makePlan(SceneApp(store: store))
		let sink = PushSink()
		for host in plan.observationHosts {
			host.attachObservation(sink)
		}
		let token = RenderToken("region-scene-refresh")
		let html = try await sceneMarkup(plan, path: SeedScenePath.pattern.pattern, token: token)
		#expect(count(of: pageRegionAttribute, in: html) == 1)

		store.commit { $0.count += 1 }

		let arrived = await waitUntil { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		let push = try #require(sink.recordedPushes.first)
		let update = try #require(push.updates.first)
		#expect(update.id == WebUIServer.pageRegion.idToken, "the patch addresses the page region")
		#expect(update.html.contains("count 1"))
		#expect(!update.html.contains("<head"), "the page-region fragment drops the head")
		#expect(sink.recordedSends.isEmpty, "a page-region patch must not fall back to a reload")
	}
}
