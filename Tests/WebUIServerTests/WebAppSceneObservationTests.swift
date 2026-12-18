import Foundation
import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIWire

// MARK: - fixtures

/// the region the observed scene patches under the default `.elementID` policy.
@IDScope
private enum SceneRegion {
	case root
}

private struct ObservedScenePage: SceneStatefulPage {
	struct State: Sendable, Equatable {
		var count = 0
	}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack {
			Text("count \(state.count)")
		}
		.region(SceneRegion.root)
	}
}

private struct ScenePath: StaticRoutePath { static let pattern: PathPattern = "/scene" }

private struct NodeScenePath: StaticRoutePath { static let pattern: PathPattern = "/node-scene" }

/// a string-document scene document: a full-page patch becomes a page-region
/// fragment only when the document carries the page region, and a fragment
/// patch needs no document at all.
private func sceneDocument(_ body: String, _ runtime: RuntimeConfig) -> String {
	"<!doctype html><html><head><title>scene</title></head><body>\(body)</body></html>"
}

/// the node-preserving twin, for the `.viewStateful` arm.
private func nodeSceneDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	HTMLDocument(title: "scene", body: { node }, runtimeConfig: runtime)
}

/// a sink that records what the observation pushed or sent.
private final class RecordingSink: SessionPatchSink, Sendable {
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

/// a `WebApp` whose body is one `.stateful` scene.
private struct SceneApp: WebApp {
	let store: Store<ObservedScenePage.State>?
	let maxSessions: Int

	init() { self.init(store: nil, maxSessions: 1_024) }

	init(store: Store<ObservedScenePage.State>?, maxSessions: Int = 1_024) {
		self.store = store
		self.maxSessions = maxSessions
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(maxSessions: maxSessions) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			ScenePath.self,
			ObservedScenePage.self,
			store: store.map { $0 as any SceneStore },
			document: sceneDocument
		)
	}
}

/// a `WebApp` whose body is one `.viewStateful` scene: it contributes no
/// observable host.
private struct NodeSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.viewStateful(
			NodeScenePath.self,
			ObservedScenePage.self,
			store: nil,
			document: nodeSceneDocument
		)
	}
}

private let sceneStamp = "0123456789ab"

private func makePlan<App: WebApp>(_ app: App) -> WebAppPlan {
	App.plan(
		app: app,
		buildStamp: sceneStamp,
		roomStorageRoot: FileManager.default.temporaryDirectory
	)
}

/// one scene render through the plan's router, under the render pass a server
/// establishes around a page request.
private func render(_ plan: WebAppPlan, path: String, token: RenderToken) async throws {
	let request = HTTPRequest(method: .get, path: path, renderToken: token)
	let response = try await RenderContext.$current.withValue(
		RenderContext(router: plan.events, session: token.session)
	) {
		try await plan.router.respond(to: request)
	}
	guard case .html = response.body else {
		Issue.record("the scene route did not answer html")
		return
	}
}

/// poll until `condition` holds or the timeout elapses.
private func eventually(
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

private func webAppSource() throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(
				contentsOf: url.appendingPathComponent("Sources/WebUIServer/WebApp.swift"),
				encoding: .utf8
			)
		}
	}
	throw SceneObservationTestError.sourceNotFound
}

private enum SceneObservationTestError: Error {
	case sourceNotFound
}

// MARK: - tests

@Suite("webapp scene observation")
struct WebAppSceneObservationTests {

	@Test("a .stateful scene host conforms to ObservableSceneHost and pushes a commit to the sink")
	func statefulScenePushesThroughWebAppHook() async throws {
		let store = Store(ObservedScenePage.State())
		let plan = makePlan(SceneApp(store: store))
		#expect(plan.observationHosts.count == 1, "a .stateful scene contributes one observable host")

		let sink = RecordingSink()
		for host in plan.observationHosts {
			host.attachObservation(sink)
		}
		let token = RenderToken("tok-scene-push")
		try await render(plan, path: ScenePath.pattern.pattern, token: token)
		store.commit { $0.count += 1 }

		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		let push = try #require(sink.recordedPushes.first)
		#expect(push.session == RenderSessionID(token.value))
		#expect(push.updates.count == 1)
		let update = try #require(push.updates.first)
		#expect(update.id == SceneRegion.root.idToken)
		#expect(update.html.contains("count 1"))
		#expect(sink.recordedSends.isEmpty)
	}

	@Test("a .viewStateful scene contributes no observation host")
	func viewStatefulContributesNoHost() {
		let plan = makePlan(NodeSceneApp())
		#expect(plan.observationHosts.isEmpty)
	}

	@Test("evicting the oldest render token removes its observation subscription")
	func evictionRemovesObservation() async throws {
		let store = Store(ObservedScenePage.State())
		let plan = makePlan(SceneApp(store: store, maxSessions: 1))
		let sink = RecordingSink()
		for host in plan.observationHosts {
			host.attachObservation(sink)
		}
		let first = RenderToken("tok-scene-a")
		let second = RenderToken("tok-scene-b")
		try await render(plan, path: ScenePath.pattern.pattern, token: first)
		#expect(store.observedSessions == [SessionKey(hash: Array(first.value.utf8))])

		try await render(plan, path: ScenePath.pattern.pattern, token: second)
		#expect(
			store.observedSessions == [SessionKey(hash: Array(second.value.utf8))],
			"the evicted token's subscription is disconnected"
		)

		store.commit { $0.count += 1 }
		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		#expect(sink.recordedPushes.count == 1)
		#expect(sink.recordedPushes.allSatisfy { $0.session == RenderSessionID(second.value) })
	}

	@Test("the WebApp hook registers before the baseline patch and removes evicted tokens after the lock")
	func observationWiringSourcePin() throws {
		let source = try webAppSource()
		let anchor = try #require(source.range(of: "let row = row(for: request.renderToken.value)"))
		let afterAnchor = source[anchor.upperBound...]
		let register = try #require(afterAnchor.range(of: "observation.register("))
		let patch = try #require(afterAnchor.range(of: "guard let patch = row.loop.patch(in: context)"))
		#expect(register.lowerBound < patch.lowerBound, "register must precede the baseline patch")

		let returned = try #require(source.range(of: "return (fresh, evicted)"))
		let removed = try #require(source.range(of: "observation.remove(token: evicted)"))
		#expect(returned.lowerBound < removed.lowerBound, "the eviction is removed after releasing the live lock")

		#expect(source.contains("observation: SceneObservation<Page>"))
		#expect(source.contains("for host in plan.observationHosts {"))
		#expect(source.contains("host.attachObservation(server)"))
	}
}
