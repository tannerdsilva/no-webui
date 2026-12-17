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
	}
}
