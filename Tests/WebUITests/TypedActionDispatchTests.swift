import Testing
import Synchronization
import WebUI

// c5: a typed action decodes from `data-action` alone.
//
// the child emits one attribute — `data-action="<wireID>"` — and registers
// nothing, so the click bubbles to the container. the container's `.onAction`
// reads the `actionKey` payload the engine fills, decodes it into the typed
// action, and runs one handler. a frame that does not decode is dropped:
// a malformed key is a frame the server never minted, never a trap in the
// dispatch path.

/// the fixture the slice names: two verbs, one with a payload.
private enum MenuAction: DecodableAction {
	case pin(String)
	case assign(category: String, session: String)

	static let family = "menu"

	var parts: [ActionPart] {
		switch self {
		case .pin(let session):
			return [ActionPart("pin"), ActionPart(session)]
		case .assign(let category, let session):
			return [ActionPart("assign"), ActionPart(category), ActionPart(session)]
		}
	}

	init?(parts: [ActionPart]) {
		guard let verb = parts.first?.decoded else { return nil }
		switch verb {
		case "pin":
			guard parts.count == 2, let session = parts[1].decoded else { return nil }
			self = .pin(session)
		case "assign":
			guard parts.count == 3,
				let category = parts[1].decoded,
				let session = parts[2].decoded
			else { return nil }
			self = .assign(category: category, session: session)
		default:
			return nil
		}
	}
}

extension WebUITestRoot {
	@Suite("typed action dispatch", .serialized)
	struct TypedActionDispatchTests {
		/// render `view` inside a pass against `context`'s router.
		private func render(_ view: some View, in context: RenderContext) -> String {
			RenderContext.$current.withValue(context) { view.markup.html }
		}

		/// the frame the engine sends for a container named `menu`.
		private func frame(_ wire: String) -> EventData {
			EventData(component: ComponentID(seed: "menu"), event: .click, data: ["actionKey": .string(wire)])
		}

		// MARK: - the derived decoder

		@Test("every case round-trips through its wire id")
		func everyCaseRoundTrips() throws {
			let actions: [MenuAction] = [.pin("s1"), .assign(category: "work", session: "s9")]
			for action in actions {
				let wire = ActionKey(MenuAction.family, action.parts).wireID
				let key = try #require(ActionKey(wireID: wire))
				let decoded = MenuAction(key: key, event: EventData(component: ComponentID(seed: "menu"), event: .click))
				#expect(decoded == action, "\(wire) did not round-trip")
			}
		}

		@Test("another family's frame is isolated")
		func familyMismatchIsIsolated() {
			let key = ActionKey("other", [ActionPart("pin"), ActionPart("s1")])
			#expect(MenuAction(key: key, event: EventData(component: ComponentID(seed: "other"), event: .click)) == nil)
		}

		@Test("a short frame or an unknown verb is refused")
		func malformedSlotsAreRefused() {
			let short = ActionKey("menu", [ActionPart("pin")])
			#expect(MenuAction(key: short, event: EventData(component: ComponentID(seed: "menu"), event: .click)) == nil)

			let unknown = ActionKey("menu", [ActionPart("nope"), ActionPart("s1")])
			#expect(MenuAction(key: unknown, event: EventData(component: ComponentID(seed: "menu"), event: .click)) == nil)
		}

		// MARK: - the container's decode

		@Test("a malformed frame drops the dispatch and never traps")
		func malformedFrameDrops() async {
			let router = EventRouter()
			let ran = Mutex(0)
			let markup = render(
				Div(id: "menu") { Text("m") }.onAction(MenuAction.self, id: "menu") { _, _ in
					ran.withLock { $0 += 1 }
					return .refresh
				},
				in: RenderContext(router: router)
			)
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "menu").value)\""), "got: \(markup)")

			// `menu~pin~` has an empty trailing slot: `ActionKey` refuses it.
			let outcome = await router.dispatch(frame("menu~pin~"))
			#expect(outcome.fragments.isEmpty, "a malformed frame answers with no fragments")
			#expect(ran.withLock { $0 } == 0, "a malformed frame never reaches the handler")
		}

		@Test("a frame for another family drops")
		func otherFamilyDrops() async {
			let router = EventRouter()
			let ran = Mutex(0)
			_ = render(
				Div(id: "menu") { Text("m") }.onAction(MenuAction.self, id: "menu") { _, _ in
					ran.withLock { $0 += 1 }
					return .refresh
				},
				in: RenderContext(router: router)
			)

			let outcome = await router.dispatch(frame("other~pin~s1"))
			#expect(outcome.fragments.isEmpty)
			#expect(ran.withLock { $0 } == 0)
		}

		// MARK: - the child's emission

		@Test("the child emits data-action and registers nothing")
		func dataActionEmission() {
			let markup = Div { Text("x") }.action(MenuAction.pin("s1")).markup.html

			#expect(markup.contains("data-action=\"menu~pin~s1\""), "got: \(markup)")
			#expect(!markup.contains("data-component-id"), "the child must not route itself: \(markup)")
			#expect(!markup.contains("data-event"), "the child must not route itself: \(markup)")
		}

		// MARK: - the round trip

		@Test("a click on a child decodes at the container and re-renders")
		func containerRoundTrip() async {
			let router = EventRouter()
			let seen = Mutex<MenuAction?>(nil)
			let markup = render(
				Div(id: "menu") { Text("m") }.onAction(MenuAction.self) { action, _ in
					seen.withLock { $0 = action }
					return .refresh
				},
				in: RenderContext(router: router)
			)
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "menu").value)\""), "the container routes under its own id: \(markup)")

			let outcome = await router.dispatch(frame("menu~pin~s1"))
			#expect(seen.withLock { $0 } == .pin("s1"), "the handler did not receive the typed action")
			if case .refresh = outcome {
				// the body ran, the page re-renders.
			} else {
				Issue.record("expected .refresh, got \(outcome)")
			}
		}

		@Test("the outcome door passes a redirect through")
		func outcomeDoorPassesRedirect() async {
			let router = EventRouter()
			_ = render(
				Div(id: "menu") { Text("m") }.onAction(MenuAction.self, id: "menu") { _, _ -> HandlerOutcome in
					.redirect(to: "/after")
				},
				in: RenderContext(router: router)
			)

			let outcome = await router.dispatch(frame("menu~pin~s1"))
			if case .redirect(let to, _) = outcome {
				#expect(to == "/after", "got: \(to)")
			} else {
				Issue.record("expected .redirect, got \(outcome)")
			}
		}

		// MARK: - the caller's event

		@Test("the event is the caller's")
		func eventIsTheCallers() {
			let markup = Div(id: "menu") { Text("m") }
				.onAction(MenuAction.self, id: "menu", on: .change) { _, _ -> HandlerOutcome in
					.refresh
				}
				.markup.html

			#expect(markup.contains("data-event=\"change\""), "got: \(markup)")
		}
	}
}
