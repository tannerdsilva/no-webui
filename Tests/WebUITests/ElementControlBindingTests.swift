import Testing
import WebUI
import WebUIWire

// the element layer's control door: `control:` binds one interaction to the
// element an initializer builds, and the arena wires it at render time.
//
// the split is the same one `.control` makes, for the same reason:
//
//   * the routing pair is a property of the CONTROL — an explicit id ships on
//     every render, inside a pass or not, so a fragment re-rendered from
//     inside a handler keeps routing to the registration the page build made;
//   * registration is a property of the PASS — it happens only when a
//     `RenderContext` is in force;
//   * an unnamed binding has no id of its own, so it mints one inside a pass
//     and contributes nothing outside one (a warning, never a crash and never
//     an invented id).

@Suite("element control binding")
struct ElementControlBindingTests {

	/// answer with a value the dispatch reads back, so "did it route" is a
	/// comparison rather than an inference from a handler count.
	private static let answer = HandlerOutcome.redirect(to: "/routed", replace: false)

	/// an explicit binding names its routing id by folding the seed.
	private func explicit(_ seed: String) -> ComponentID { ComponentID(seed: seed) }

	/// the pass counter's mint: `nextComponentID` derives `rawHash` from the
	/// session's ordinal.
	private func minted(_ ordinal: UInt64) -> ComponentID { ComponentID(IDToken(rawHash: ordinal)) }

	private func click(_ id: String) -> EventData {
		EventData(component: ComponentID(seed: id), event: .click)
	}

	// MARK: inside a pass

	@Test("an explicit id emits the pair and registers inside a render context")
	func explicitIDInsidePass() async {
		let router = EventRouter()
		let session = RenderSessionID("element-control-inside")
		let context = RenderContext(router: router, session: session)
		let chat = explicit("nav-chat")

		let html: String = RenderContext.$current.withValue(context) {
			Element(.button, [.id("nav-chat")], control: ControlBinding(id: chat) { _ in .refresh }) {
				Text("chat")
			}
			.markup.html
		}

		#expect(
			html == "<button id=\"nav-chat\" data-component-id=\"\(chat.value)\" data-event=\"click\">chat</button>",
			"got: \(html)"
		)
		#expect(router.handlerCount(in: session) == 1, "the pass registered the binding")

		// the registration is the binding's handler, not a placeholder: the
		// outcome the closure returned is the outcome dispatch answers with.
		let outcome = await router.dispatch(click("nav-chat"), in: session)
		if case .refresh = outcome {
			// the handler ran
		} else {
			Issue.record("expected the registered handler's .refresh, got \(outcome)")
		}
	}

	@Test("the convenience door carries a control too")
	func convenienceDoorCarriesControl() {
		let s1 = explicit("s1")
		let html: String = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			Element(.section, class: "card", id: "s1", control: ControlBinding(id: s1) { _ in Self.answer }) {
				Text("hi")
			}
			.markup.html
		}
		#expect(
			html == "<section id=\"s1\" class=\"card\" data-component-id=\"\(s1.value)\" data-event=\"click\">hi</section>",
			"got: \(html)"
		)
	}

	@Test("a void element emits the pair and registers inside a render context")
	func voidElementInsidePass() async {
		let router = EventRouter()
		let session = RenderSessionID("element-control-void")
		let context = RenderContext(router: router, session: session)
		let x = explicit("x")

		let html: String = RenderContext.$current.withValue(context) {
			VoidElement(.input, [.id("x")], control: ControlBinding(id: x) { _ in .refresh }).markup.html
		}

		#expect(html == "<input id=\"x\" data-component-id=\"\(x.value)\" data-event=\"click\">", "got: \(html)")
		#expect(router.handlerCount(in: session) == 1)
		let outcome = await router.dispatch(click("x"), in: session)
		if case .refresh = outcome {
			// the handler ran
		} else {
			Issue.record("expected the registered handler's .refresh, got \(outcome)")
		}
	}

	@Test("an unnamed binding mints an id inside a render context")
	func unnamedBindingMintsInsidePass() async {
		let router = EventRouter()
		let session = RenderSessionID("element-control-mint")
		let context = RenderContext(router: router, session: session)
		let first = minted(0)

		let html: String = RenderContext.$current.withValue(context) {
			Element(.button, control: ControlBinding { _ in .refresh }) {
				Text("x")
			}
			.markup.html
		}

		#expect(html == "<button data-component-id=\"\(first.value)\" data-event=\"click\">x</button>", "got: \(html)")
		#expect(router.handlerCount(in: session) == 1)

		let outcome = await router.dispatch(EventData(component: first, event: .click), in: session)
		if case .refresh = outcome {
			// the minted id routed
		} else {
			Issue.record("expected the minted control's .refresh, got \(outcome)")
		}
	}

	// MARK: outside a pass

	@Test("an explicit id emits the pair and registers nothing outside a render context")
	func explicitIDOutsidePass() async {
		let router = EventRouter()
		let chat = explicit("nav-chat")

		let html = Element(.button, [.id("nav-chat")], control: ControlBinding(id: chat) { _ in .refresh }) {
			Text("chat")
		}
		.markup.html

		#expect(
			html == "<button id=\"nav-chat\" data-component-id=\"\(chat.value)\" data-event=\"click\">chat</button>",
			"got: \(html)"
		)
		#expect(router.handlerCount == 0, "a render outside a pass registers nothing")
		#expect(router.hostHandlerCount == 0, "and it must not leak into the host table")

		let outcome = await router.dispatch(click("nav-chat"), in: .default)
		#expect(outcome.fragments.isEmpty, "nothing answers an unregistered id")
	}

	@Test("a void element outside a pass keeps the pair and registers nothing")
	func voidElementOutsidePass() {
		let router = EventRouter()
		let x = explicit("x")
		let html = VoidElement(.input, [.id("x")], control: ControlBinding(id: x) { _ in .refresh }).markup.html
		#expect(html == "<input id=\"x\" data-component-id=\"\(x.value)\" data-event=\"click\">", "got: \(html)")
		#expect(router.handlerCount == 0)
	}

	@Test("an unnamed binding emits no routing attributes outside a render context")
	func unnamedBindingOutsidePassEmitsNothing() {
		let router = EventRouter()

		let content = Element(.button, control: ControlBinding { _ in .refresh }) { Text("x") }
		#expect(content.markup.html == "<button>x</button>", "got: \(content.markup.html)")

		let void = VoidElement(.input, control: ControlBinding { _ in .refresh })
		#expect(void.markup.html == "<input>", "got: \(void.markup.html)")

		#expect(router.handlerCount == 0)
	}

	// MARK: the merge rule

	@Test("the control's id wins over a caller-supplied routing attribute")
	func controlIDReplacesACallerSuppliedPair() {
		let chat = explicit("nav-chat")
		let html = Element(
			.button,
			[.custom(name: "data-component-id", value: "wrong")],
			control: ControlBinding(id: chat) { _ in .refresh }
		) {
			Text("x")
		}
		.markup.html

		#expect(
			html == "<button data-component-id=\"\(chat.value)\" data-event=\"click\">x</button>",
			"got: \(html)"
		)
		let occurrences = html.components(separatedBy: "data-component-id").count - 1
		#expect(occurrences == 1, "the pair is emitted exactly once; got: \(html)")
	}

	// MARK: the raw-render arm

	@Test("a control settled onto a raw-render node mints after its content renders")
	func rawRenderControlMintsAfterContent() {
		let router = EventRouter()
		let session = RenderSessionID("element-control-raw")
		let context = RenderContext(router: router, session: session)

		// a closure that renders one outer element around a control-bearing
		// child, with a control settled onto the wrapper — the shape a fluent
		// modifier produces. the wrapper mints AFTER its content (the string
		// path's post-order), so the child's control is the first mint and the
		// wrapper's is the second.
		let node = ViewNode.rawRender { buffer in
			Element(.div) {
				Element(.span, control: ControlBinding { _ in Self.answer }) { Text("inner") }
			}
			.render(into: &buffer)
		}
		.adding(attributes: [], controls: [ControlBinding { _ in .refresh }])
		let html: String = RenderContext.$current.withValue(context) { node.markup.html }

		#expect(
			html == "<div data-component-id=\"\(minted(1).value)\" data-event=\"click\"><span data-component-id=\"\(minted(0).value)\" data-event=\"click\">inner</span></div>",
			"the wrapper's control settles onto the first element and mints after its content; got: \(html)"
		)
		#expect(router.handlerCount(in: session) == 2)
	}
}
