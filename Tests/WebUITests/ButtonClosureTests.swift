import Testing
import Synchronization
import WebUI

// c3: the core `Button` is non-generic and closure-bearing.
//
// four inits: a `String` title or an `@ElementBuilder` label, each with or
// without an inline `action:` that settles one `ControlBinding` under
// `routing`, else `id`, else the render pass's mint. the title form with no
// action is the pre-5.0 submit spelling and must stay byte-identical.
//
// every render below runs inside a `RenderContext` so an unnamed binding mints
// instead of logging the outside-a-pass warning; a named one routes under its
// own id either way.

extension WebUITestRoot {
	@Suite("closure-bearing button", .serialized)
	struct ButtonClosureTests {
		/// render `view` inside a pass against `router`'s context.
		private func render(_ view: some View, router: EventRouter = EventRouter()) -> String {
			RenderContext.$current.withValue(RenderContext(router: router)) { view.markup.html }
		}

		// MARK: - the four inits

		@Test("the title form with no action is the byte-identical submit button")
		func titleAloneKeepsTheSubmitSpelling() {
			let html = render(Button("Save"))

			#expect(html == "<button type=\"submit\">Save</button>", "got: \(html)")
		}

		@Test("the attribute order is id, class, name, type, disabled and the label escapes")
		func attributeOrderAndEscaping() {
			let html = render(
				Button("Go & stop", id: "go", class: "btn", type: .button, disabled: true, name: "act")
			)

			#expect(
				html == "<button id=\"go\" class=\"btn\" name=\"act\" type=\"button\" disabled>Go &amp; stop</button>",
				"got: \(html)"
			)
		}

		@Test("a builder label with no action defaults to type=button")
		func builderLabelWithoutAction() {
			let html = render(Button { Span { Text("x") } })

			#expect(html == "<button type=\"button\"><span>x</span></button>", "got: \(html)")
		}

		@Test("a builder label with an action carries the routing pair")
		func builderLabelWithAction() {
			let html = render(Button(id: "b", action: { }) { Span { Text("x") } })

			#expect(html.contains("id=\"b\""), "got: \(html)")
			#expect(html.contains("type=\"button\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "b").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"click\""), "got: \(html)")
			#expect(html.contains("<span>x</span>"), "got: \(html)")
		}

		// the asymmetry is deliberate: an interactive control that also submits
		// a form double-fires, so only the action-free inits keep `submit`.

		@Test("a title with an action defaults to type=button")
		func titleWithActionDefaultsToButton() {
			let html = render(Button("Go", action: { }))

			#expect(html.contains("type=\"button\""), "got: \(html)")
			#expect(!html.contains("type=\"submit\""), "got: \(html)")
		}

		@Test("an explicit submit type with an action is the caller's choice")
		func explicitSubmitWithAction() {
			let html = render(Button("Go", type: .submit, action: { }))

			#expect(html.contains("type=\"submit\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"click\""), "got: \(html)")
		}

		// MARK: - routing

		@Test("routing wins the binding and leaves the markup id alone")
		func routingWinsTheBinding() {
			let html = render(Button("Go", id: "go", routing: ComponentID(seed: "nav"), action: { }))

			#expect(html.contains("id=\"go\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "nav").value)\""), "got: \(html)")
			#expect(!html.contains("data-component-id=\"\(ComponentID(seed: "go").value)\""), "got: \(html)")
		}

		@Test("a button with no action emits no routing pair")
		func nonInteractiveEmitsNoRoutingPair() {
			let html = render(Button("Go"))

			#expect(!html.contains("data-component-id"), "got: \(html)")
			#expect(!html.contains("data-event"), "got: \(html)")
		}

		// MARK: - dispatch

		@Test("the inline action answers .refresh and its body runs once")
		func inlineActionDispatchesOnce() async {
			let router = EventRouter()
			let seen = Mutex(0)
			let html = render(
				Button("Go", id: "go", action: { seen.withLock { $0 += 1 } }),
				router: router
			)
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "go").value)\""), "got: \(html)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "go"), event: .click))
			if case .refresh = outcome {
				// the body ran, the page re-renders.
			} else {
				Issue.record("expected .refresh, got \(outcome)")
			}

			#expect(seen.withLock { $0 } == 1, "body ran \(seen.withLock { $0 }) times")
		}

		// MARK: - the outcome door

		@Test("a title button with an outcome handler answers that outcome")
		func outcomeHandlerAnswers() async {
			let router = EventRouter()
			let html = render(
				Button("Save", id: "save", outcome: { _ in .fail(code: "invalid", message: "bad") }),
				router: router
			)

			#expect(html.contains("type=\"button\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "save").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"click\""), "got: \(html)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "save"), event: .click))
			guard case .fail(let code, let message, _) = outcome else {
				Issue.record("expected .fail, got \(outcome)")
				return
			}
			#expect(code == "invalid")
			#expect(message == "bad")
		}

		@Test("the outcome door carries .unchanged and .navigate")
		func outcomeUnchangedAndNavigate() async {
			let router = EventRouter()
			let unchangedHTML = render(
				Button("Noop", id: "noop", outcome: { _ in .unchanged }),
				router: router
			)
			let navigateHTML = render(
				Button("Next", id: "next", outcome: { _ in .navigate(to: "/next") }),
				router: router
			)

			#expect(unchangedHTML.contains("data-component-id=\"\(ComponentID(seed: "noop").value)\""), "got: \(unchangedHTML)")
			#expect(navigateHTML.contains("data-component-id=\"\(ComponentID(seed: "next").value)\""), "got: \(navigateHTML)")

			let unchanged = await router.dispatch(EventData(component: ComponentID(seed: "noop"), event: .click))
			if case .unchanged = unchanged {
				// handled, nothing shipped.
			} else {
				Issue.record("expected .unchanged, got \(unchanged)")
			}

			let navigated = await router.dispatch(EventData(component: ComponentID(seed: "next"), event: .click))
			if case .navigate(let to, let replace) = navigated {
				#expect(to == "/next")
				#expect(!replace)
			} else {
				Issue.record("expected .navigate, got \(navigated)")
			}
		}

		@Test("a builder label with an outcome carries the routing pair")
		func builderLabelWithOutcome() async {
			let router = EventRouter()
			let html = render(
				Button(id: "b", outcome: { _ in .unchanged }) { Span { Text("x") } },
				router: router
			)

			#expect(html.contains("id=\"b\""), "got: \(html)")
			#expect(html.contains("type=\"button\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "b").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"click\""), "got: \(html)")
			#expect(html.contains("<span>x</span>"), "got: \(html)")

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "b"), event: .click))
			if case .unchanged = outcome {
				// the handler's answer, not the action door's .refresh.
			} else {
				Issue.record("expected .unchanged, got \(outcome)")
			}
		}

		@Test("routing wins the binding for the outcome door")
		func outcomeRoutingWins() {
			let html = render(
				Button("Go", id: "go", routing: ComponentID(seed: "nav"), outcome: { _ in .refresh })
			)

			#expect(html.contains("id=\"go\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "nav").value)\""), "got: \(html)")
			#expect(!html.contains("data-component-id=\"\(ComponentID(seed: "go").value)\""), "got: \(html)")
		}

		@Test("the outcome door and the action door resolve side by side")
		func outcomeAndActionAreUnambiguous() async {
			let router = EventRouter()
			let ran = Mutex(0)
			let actionHTML = render(Button("A", id: "a", action: { ran.withLock { $0 += 1 } }), router: router)
			let outcomeHTML = render(Button("B", id: "b", outcome: { _ in .navigate(to: "/b") }), router: router)

			#expect(actionHTML.contains("data-component-id=\"\(ComponentID(seed: "a").value)\""), "got: \(actionHTML)")
			#expect(outcomeHTML.contains("data-component-id=\"\(ComponentID(seed: "b").value)\""), "got: \(outcomeHTML)")

			let actionOutcome = await router.dispatch(EventData(component: ComponentID(seed: "a"), event: .click))
			if case .refresh = actionOutcome {
				// the action door keeps its .refresh wrap.
			} else {
				Issue.record("expected .refresh, got \(actionOutcome)")
			}
			#expect(ran.withLock { $0 } == 1)

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "b"), event: .click))
			if case .navigate(let to, _) = outcome {
				#expect(to == "/b")
			} else {
				Issue.record("expected .navigate, got \(outcome)")
			}
		}
	}
}
