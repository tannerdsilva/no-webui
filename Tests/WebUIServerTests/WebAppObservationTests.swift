import Foundation
import Logging
import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIWire

// MARK: - fixtures

/// the region the observed page patches under the default `.elementID` policy.
@IDScope
private enum ObservedRegion {
	case root
}

private struct ObservedPage: StatefulPage {
	struct State: Sendable, Equatable {
		var count = 0
	}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		VStack {
			Text("count \(state.count)")
			Button("+").onClick(binding) { store in
				store.mutate { $0.count += 1 }
			}
		}.region(ObservedRegion.root)
	}
}

/// a document that carries the page region element: a full-page patch becomes a
/// page-region fragment.
private func documentWithRegion(_ body: String, _ runtime: RuntimeConfig) -> String {
	"<!doctype html><html><head><title>observed</title></head><body><main id=\"\(WebUIServer.pageRegion.idToken)\">\(body)</main></body></html>"
}

/// a document with no page region element: a full-page patch has nothing to
/// patch in place, so the scene sends a reload. its body is static — a
/// stateful page's rendered body always carries the page region itself.
private func documentWithoutRegion(_ body: String, _ runtime: RuntimeConfig) -> String {
	"<!doctype html><html><head><title>observed</title></head><body><p>static</p></body></html>"
}

/// a sink that records what the observation pushed or sent.
private final class FakeSink: SessionPatchSink, Sendable {
	struct Push: Sendable {
		let updates: [FragmentUpdate]
		let session: RenderSessionID
	}

	struct Send: Sendable {
		let frame: WSOutgoing
		let session: RenderSessionID
	}

	private let pushes = Mutex<[Push]>([])
	private let sends = Mutex<[Send]>([])
	private let delay: Duration?

	init(delay: Duration? = nil) {
		self.delay = delay
	}

	func push(_ updates: [FragmentUpdate], to session: RenderSessionID) async {
		if let delay { try? await Task.sleep(for: delay) }
		pushes.withLock { $0.append(Push(updates: updates, session: session)) }
	}

	func send(_ frame: WSOutgoing, to session: RenderSessionID) async {
		if let delay { try? await Task.sleep(for: delay) }
		sends.withLock { $0.append(Send(frame: frame, session: session)) }
	}

	var recordedPushes: [Push] { pushes.withLock { $0 } }
	var recordedSends: [Send] { sends.withLock { $0 } }
}

/// one line a `TestLogHandler` kept.
private struct TestLogLine: Sendable, Equatable {
	let level: Logger.Level
	let message: String
}

/// a `LogHandler` that keeps every line it is handed, so a warning assertion is
/// about what the component emitted rather than stdout.
private final class TestLogHandler: LogHandler, Sendable {
	private struct Store: Sendable {
		var metadata: Logger.Metadata = [:]
		var lines: [TestLogLine] = []
	}

	private let store = Mutex(Store())
	private let level = Mutex(Logger.Level.trace)

	var metadata: Logger.Metadata {
		get { store.withLock { $0.metadata } }
		set { store.withLock { $0.metadata = newValue } }
	}

	var logLevel: Logger.Level {
		get { level.withLock { $0 } }
		set { level.withLock { $0 = newValue } }
	}

	subscript(metadataKey key: String) -> Logger.Metadata.Value? {
		get { store.withLock { $0.metadata[key] } }
		set { store.withLock { $0.metadata[key] = newValue } }
	}

	func log(event: LogEvent) {
		store.withLock { $0.lines.append(TestLogLine(level: event.level, message: event.message.description)) }
	}

	var lines: [TestLogLine] { store.withLock { $0.lines } }

	func saw(_ level: Logger.Level, containing needle: String) -> Bool {
		lines.contains { $0.level == level && $0.message.contains(needle) }
	}
}

private func capturingLogger(_ label: String = "webui.scene.tests") -> (Logger, TestLogHandler) {
	let handler = TestLogHandler()
	return (Logger(label: label) { _ in handler }, handler)
}

/// a sink that records the observations it is handed.
private final class RecordingObserver: StateObserver, Sendable {
	let observations = Mutex<[StateObservation]>([])

	func stateDidChange(revision: UInt64, session: SessionKey) {
		observations.withLock { $0.append(StateObservation(revision: revision, session: session)) }
	}
}

/// a host whose scene observation is reachable through the `ObservableSceneHost` door.
private final class FakeObservableHost<Page: StatefulPage>: ObservableSceneHost, Sendable {
	let observation: SceneObservation<Page>

	init(capacity: Int = 1_024) {
		self.observation = SceneObservation(capacity: capacity)
	}

	func attachObservation(_ sink: any SessionPatchSink) {
		observation.attach(sink)
	}
}

/// a page whose first render delivers a notification while the render claim is
/// held, so `loop.patch(in:)` coalesces and `onBusy` fires.
private struct BusyProbePage: StatefulPage {
	let slot: BusyProbeSlot

	func initialState() -> Int { 0 }

	func body(_ state: Int) -> some View {
		let first = slot.attempted.withLock { attempted -> Bool in
			guard !attempted else { return false }
			attempted = true
			return true
		}
		if first, let subscription = slot.subscription.withLock({ $0 }) {
			subscription.stateDidChange(revision: 1, session: SessionKey(hash: [7]))
		}
		return Text("state \(state)")
	}
}

private final class BusyProbeSlot: Sendable {
	let attempted = Mutex(false)
	let subscription = Mutex<PageSubscription<BusyProbePage>?>(nil)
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

// MARK: - tests

struct WebAppObservationTests {

	// MARK: Store observer capacity

	@Test("ensureObserverCapacity raises the cap monotonically and observe honors it")
	func storeCapacityIsMonotonicAndHonored() {
		let store = Store(ObservedPage.State(), maxObservers: 1)
		#expect(store.maxObservers == 1)
		#expect(store.ensureObserverCapacity(atLeast: 3) == 3)
		#expect(store.maxObservers == 3)
		// never shrinks
		#expect(store.ensureObserverCapacity(atLeast: 2) == 3)
		#expect(store.maxObservers == 3)

		for index in 0..<3 {
			#expect(store.observe(RecordingObserver(), session: SessionKey(hash: [UInt8(index)])))
		}
		#expect(store.observedSessions.count == 3)
		// a fourth observer is refused at the cap and admitted once it is raised
		#expect(store.observe(RecordingObserver(), session: SessionKey(hash: [9])) == false)
		#expect(store.ensureObserverCapacity(atLeast: 4) == 4)
		#expect(store.observe(RecordingObserver(), session: SessionKey(hash: [9])))
		#expect(store.observedSessions.count == 4)
	}

	// MARK: PageSubscription.onBusy

	@Test("onBusy is invoked when the loop is busy and the patch is not silently dropped")
	func onBusyIsInvokedAndPatchRetries() async {
		let slot = BusyProbeSlot()
		let loop = StatefulPageSession(BusyProbePage(slot: slot))
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("busy"))
		let pushed = Mutex<[PagePatch]>([])
		let busy = Mutex(0)
		let subscription = PageSubscription(
			to: loop,
			in: context,
			push: { patch in pushed.withLock { $0.append(patch) } },
			onBusy: { busy.withLock { $0 += 1 } }
		)
		slot.subscription.withLock { $0 = subscription }

		// the outer pass receives a notification while it holds the claim: the
		// nested patch coalesces and onBusy fires instead of dropping silently.
		_ = loop.patch(in: context)
		#expect(busy.withLock { $0 } == 1)
		#expect(pushed.withLock { $0 }.isEmpty)

		// the retry the caller schedules after the pass ships the change.
		subscription.stateDidChange(revision: 2, session: SessionKey(hash: [7]))
		#expect(pushed.withLock { $0 }.count == 1)
	}

	// MARK: SceneObservation push decisions

	@Test("a fragment patch is pushed as an updates frame to the token's session")
	func fragmentPatchIsPushed() async throws {
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		observation.attach(sink)
		let token = "tok-fragment"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		// a baseline render, so the commit's patch is a fragment diff.
		_ = loop.patch(in: context)
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		let push = try #require(sink.recordedPushes.first)
		#expect(push.session == RenderSessionID(token))
		#expect(push.updates.count == 1)
		let update = try #require(push.updates.first)
		#expect(update.id == ObservedRegion.root.idToken)
		#expect(update.html.contains("count 1"))
		#expect(sink.recordedSends.isEmpty)
	}

	@Test("an empty-diff patch puts nothing on the wire")
	func emptyDiffIsNoOp() async {
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		observation.attach(sink)
		let token = "tok-noop"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		_ = loop.patch(in: context)
		// the revision moves and the rendered bytes do not.
		loop.store.commit { _ in }
		// a later real change is the probe that the drain finished: only its
		// patch reaches the sink, never the no-op.
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { sink.recordedPushes.count == 1 }
		#expect(arrived)
		#expect(sink.recordedPushes.count == 1)
		#expect(sink.recordedPushes.first?.updates.first?.html.contains("count 1") == true)
		#expect(sink.recordedSends.isEmpty)
	}

	@Test("a full-page patch carrying the page region pushes a page-region fragment")
	func fullPageWithRegionPushesPageRegionFragment() async throws {
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		observation.attach(sink)
		let token = "tok-full"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		// no baseline render: the first commit's patch is a full-page answer.
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		let push = try #require(sink.recordedPushes.first)
		#expect(push.session == RenderSessionID(token))
		let update = try #require(push.updates.first)
		#expect(update.id == WebUIServer.pageRegion.idToken)
		#expect(update.html.contains("count 1"))
		#expect(!update.html.contains("<head"), "the page-region fragment drops the head")
		#expect(sink.recordedSends.isEmpty)
	}

	@Test("a full-page patch whose document has no page region sends reload and logs a warning")
	func fullPageWithoutRegionReloads() async throws {
		let (logger, handler) = capturingLogger()
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16, logger: logger)
		observation.attach(sink)
		let token = "tok-noregion"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithoutRegion
		)
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { !sink.recordedSends.isEmpty }
		#expect(arrived)
		#expect(sink.recordedPushes.isEmpty)
		let send = try #require(sink.recordedSends.first)
		#expect(send.session == RenderSessionID(token))
		if case .reload = send.frame {
			// expected
		} else {
			Issue.record("a document without a page region must answer with a reload frame")
		}
		let warned = await eventually { handler.saw(.warning, containing: token) }
		#expect(warned)
	}

	@Test("patches are delivered in revision order")
	func patchesArriveInRevisionOrder() async {
		let sink = FakeSink(delay: .milliseconds(10))
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		observation.attach(sink)
		let token = "tok-order"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		_ = loop.patch(in: context)
		for _ in 0..<3 {
			loop.store.commit { $0.count += 1 }
		}

		let arrived = await eventually { sink.recordedPushes.count == 3 }
		#expect(arrived)
		let htmls = sink.recordedPushes.map { $0.updates.first?.html ?? "" }
		#expect(htmls.count == 3)
		#expect(htmls[0].contains("count 1"))
		#expect(htmls[1].contains("count 2"))
		#expect(htmls[2].contains("count 3"))
		#expect(sink.recordedPushes.allSatisfy { $0.session == RenderSessionID(token) })
	}

	// MARK: capacity + idempotence

	@Test("capacity eviction disconnects the oldest token and forgets it")
	func capacityEvictionDisconnectsOldest() async {
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 2)
		observation.attach(sink)
		var stores: [String: Store<ObservedPage.State>] = [:]
		var loops: [String: StatefulPageSession<ObservedPage>] = [:]
		for token in ["a", "b", "c"] {
			let loop = StatefulPageSession(ObservedPage())
			let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
			observation.register(
				token: token,
				loop: loop,
				store: loop.store,
				context: context,
				runtime: RuntimeConfig(),
				document: documentWithRegion
			)
			stores[token] = loop.store
			loops[token] = loop
		}

		#expect(stores["a"]?.observedSessions.isEmpty == true, "the oldest token is evicted and disconnected")
		#expect(stores["b"]?.observedSessions == [SessionKey(hash: Array("b".utf8))])
		#expect(stores["c"]?.observedSessions == [SessionKey(hash: Array("c".utf8))])

		// a commit on the evicted token's store reaches no sink.
		stores["a"]?.commit { $0.count += 1 }
		try? await Task.sleep(for: .milliseconds(30))
		#expect(sink.recordedPushes.isEmpty)

		// remove(token:) disconnects and forgets one token too.
		observation.remove(token: "c")
		#expect(stores["c"]?.observedSessions.isEmpty == true)
		#expect(loops["b"]?.store.observedSessions == [SessionKey(hash: Array("b".utf8))])
	}

	@Test("a second register for the same token refreshes the document without a second subscription")
	func secondRegisterRefreshesWithoutDoubleSubscribing() async throws {
		let sink = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		observation.attach(sink)
		let token = "tok-twice"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithoutRegion
		)
		// a second render of the same token: a new document that carries the region.
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		#expect(loop.store.observedSessions == [SessionKey(hash: Array(token.utf8))])

		// the first (full-page) patch uses the refreshed document: a page-region
		// fragment rather than a reload, and exactly one push for the commit.
		loop.store.commit { $0.count += 1 }
		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		#expect(sink.recordedPushes.count == 1)
		#expect(sink.recordedSends.isEmpty)
		let update = try #require(sink.recordedPushes.first?.updates.first)
		#expect(update.id == WebUIServer.pageRegion.idToken)
	}

	@Test("register raises the store's observer cap for the tokens sharing it")
	func registerRaisesObserverCapacity() {
		let observation = SceneObservation<ObservedPage>(capacity: 16)
		let store = Store(ObservedPage.State(), maxObservers: 1)
		for token in ["a", "b", "c"] {
			let loop = StatefulPageSession(ObservedPage(), store: store)
			let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
			observation.register(
				token: token,
				loop: loop,
				store: store,
				context: context,
				runtime: RuntimeConfig(),
				document: documentWithRegion
			)
		}
		#expect(store.maxObservers == 3)
		#expect(store.observedSessions.count == 3)
	}

	// MARK: warnings + host door

	@Test("a push before attach logs one warning naming the token")
	func pushBeforeAttachWarns() async {
		let (logger, handler) = capturingLogger()
		let observation = SceneObservation<ObservedPage>(capacity: 16, logger: logger)
		let token = "tok-unattached"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		loop.store.commit { $0.count += 1 }

		let warned = await eventually { handler.saw(.warning, containing: token) }
		#expect(warned)
		#expect(handler.lines.filter { $0.level == .warning && $0.message.contains(token) }.count == 1)
	}

	@Test("attaching a replacement sink logs one warning and pushes through the new sink")
	func attachReplacementWarnsAndSwitches() async {
		let (logger, handler) = capturingLogger()
		let first = FakeSink()
		let second = FakeSink()
		let observation = SceneObservation<ObservedPage>(capacity: 16, logger: logger)
		observation.attach(first)
		#expect(handler.lines.isEmpty, "the first attach is not a replacement")
		observation.attach(second)
		#expect(handler.lines.filter { $0.level == .warning }.count == 1)

		let token = "tok-replaced"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		_ = loop.patch(in: context)
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { !second.recordedPushes.isEmpty }
		#expect(arrived)
		#expect(first.recordedPushes.isEmpty)
	}

	@Test("a scene host attaches through the ObservableSceneHost door")
	func observableSceneHostConformance() async {
		let host = FakeObservableHost<ObservedPage>(capacity: 16)
		let sink = FakeSink()
		host.attachObservation(sink)

		let token = "tok-host"
		let loop = StatefulPageSession(ObservedPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID(token))
		host.observation.register(
			token: token,
			loop: loop,
			store: loop.store,
			context: context,
			runtime: RuntimeConfig(),
			document: documentWithRegion
		)
		_ = loop.patch(in: context)
		loop.store.commit { $0.count += 1 }

		let arrived = await eventually { !sink.recordedPushes.isEmpty }
		#expect(arrived)
		#expect(sink.recordedPushes.first?.session == RenderSessionID(token))
	}
}
