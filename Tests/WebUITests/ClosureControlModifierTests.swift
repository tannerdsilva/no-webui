import Testing
import Synchronization
import WebUI

// c1: the outcome-first control door.
//
// every modifier here settles one `ControlBinding` onto the view's own node.
// an unnamed binding inherits the id the markup already ships — `stableID`,
// which must name the id `mergeAttributes` actually folds in (first
// occurrence wins), never a shadowed entry. only when there is no id at all
// does the render pass mint one.

extension WebUITestRoot {
	@Suite("closure control modifiers", .serialized)
	struct ClosureControlModifierTests {
		/// render `view` inside a pass against `context`'s router.
		private func render(_ view: some View, in context: RenderContext) -> String {
			RenderContext.$current.withValue(context) { view.markup.html }
		}

		// MARK: - stableID inheritance

		@Test("a primitive's own id: is the binding id an unnamed click inherits")
		func primitiveIDIsInherited() {
			let router = EventRouter()
			let markup = render(Div(id: "btn") { Text("Go") }.onClick { }, in: RenderContext(router: router))

			#expect(markup.contains("id=\"btn\""), "got: \(markup)")
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "btn").value)\""), "got: \(markup)")
			#expect(markup.contains("data-event=\"click\""), "got: \(markup)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")
		}

		@Test("an .id(_:) modifier's id is inherited too")
		func modifierIDIsInherited() {
			let router = EventRouter()
			let markup = render(Div { Text("Go") }.id("row").onClick { }, in: RenderContext(router: router))

			#expect(markup.contains("id=\"row\""), "got: \(markup)")
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "row").value)\""), "got: \(markup)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")
		}

		@Test("an explicit binding id names the control, never a second markup id")
		func explicitBindingIDDoesNotMoveTheMarkupID() {
			let markup = render(
				Div(id: "inner") { Text("Go") }.onClick(id: "outer") { },
				in: RenderContext(router: EventRouter())
			)

			#expect(markup.contains(" id=\"inner\""), "got: \(markup)")
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "outer").value)\""), "got: \(markup)")
			#expect(!markup.contains(" id=\"outer\""), "the binding id leaked into the markup: \(markup)")
		}

		@Test("neither id: the pass mints, in document order")
		func unnamedControlMintsInsideThePass() {
			let router = EventRouter()
			let page = Div {
				Div { Text("a") }.onClick { }
				Div { Text("b") }.onClick { }
			}
			let markup = render(page, in: RenderContext(router: router))

			#expect(markup.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "got: \(markup)")
			#expect(markup.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 1)).value)\""), "got: \(markup)")
			#expect(router.handlerCount == 2, "got: \(router.handlerCount)")

			// the binding is settled, not named: nothing to inherit.
			#expect(Div { Text("Go") }.onClick { }.viewNode.stableID == nil)
		}

		@Test("stableID names the id the markup ships, not the shadowed batch entry")
		func stableIDNamesTheShippedID() {
			let node = Div(id: "inner") { Text("x") }.id("outer")

			#expect(node.markup.html == "<div id=\"inner\">x</div>", "got: \(node.markup.html)")
			#expect(node.stableID == "inner", "got: \(String(describing: node.stableID))")
		}

		// MARK: - dispatch

		@Test("the default answer is .refresh")
		func defaultOutcomeIsRefresh() async {
			let router = EventRouter()
			_ = render(Div(id: "go") { Text("Go") }.onClick { }, in: RenderContext(router: router))

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "go"), event: .click))
			if case .refresh = outcome {
				// the body ran, the page re-renders.
			} else {
				Issue.record("expected .refresh, got \(outcome)")
			}
		}

		@Test("onChange and onInput hand the handler the control's value")
		func valueDoorsHandTheValue() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])

			_ = render(
				Div {
					Div(id: "change") { Text("c") }.onChange { value in seen.withLock { $0.append(value) } }
					Div(id: "input") { Text("i") }.onInput { value in seen.withLock { $0.append(value) } }
				},
				in: RenderContext(router: router)
			)

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "change"),
				event: .change,
				data: ["value": .string("hi")]
			))
			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "input"),
				event: .input,
				data: ["value": .string("hi")]
			))

			#expect(seen.withLock { $0 } == ["hi", "hi"])
		}

		@Test("onSubmit hands the handler the form values")
		func submitHandsTheFormValues() async {
			let router = EventRouter()
			let email = Mutex<String?>(nil)

			let markup = render(
				Div(id: "form") { Text("f") }.onSubmit { values in
					email.withLock { $0 = values[FieldID(String("email"))] }
				},
				in: RenderContext(router: router)
			)
			#expect(markup.contains("data-component-id=\"\(ComponentID(seed: "form").value)\""), "got: \(markup)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "form"),
				event: .submit,
				data: ["email": .string("a@b.test")]
			))

			#expect(email.withLock { $0 } == "a@b.test")
		}

		@Test("the outcome door passes a redirect through unwrapped")
		func outcomeDoorPassesRedirectThrough() async {
			let router = EventRouter()
			_ = render(
				Div(id: "go") { Text("Go") }.onClick(outcome: { _ in .redirect(to: "/next") }),
				in: RenderContext(router: router)
			)

			let outcome = await router.dispatch(EventData(component: ComponentID(seed: "go"), event: .click))
			if case .redirect(let to, _) = outcome {
				#expect(to == "/next", "got: \(to)")
			} else {
				Issue.record("expected .redirect, got \(outcome)")
			}
		}

		// MARK: - mint ordering

		@Test("a control on a bridged view mints after the content it wraps")
		func bridgedRootMintsAfterItsContent() {
			// a view that is not arena-backed is bridged through one `rawRender`
			// node, and that node wires its controls after the closure rendered
			// (`renderRaw`'s documented post-order). the content's own control
			// therefore takes the lower id even though the wrapper is the outer
			// view, and the wrapper's pair folds into the first tag the content
			// wrote — a different element here, so no id is shadowed.
			struct Widget: View {
				func render(into buffer: inout HTMLBuffer) {
					Div { Text("head") }.render(into: &buffer)
					Div { Text("tail") }.onClick { }.render(into: &buffer)
				}
			}
			let router = EventRouter()
			let markup = render(Widget().onClick { }, in: RenderContext(router: router))

			let beforeTail = markup.components(separatedBy: "tail").first ?? ""
			let afterHead = markup.components(separatedBy: "head").last ?? ""
			#expect(beforeTail.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 1)).value)\""), "the wrapper did not mint after its content: \(markup)")
			#expect(afterHead.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "the content's control did not take the lower id: \(markup)")
			#expect(router.handlerCount == 2, "got: \(router.handlerCount)")
		}

		// MARK: - outside a pass

		@Test("outside a render pass an unnamed control routes nowhere and does not crash")
		func outsideAPassNothingRoutes() {
			let markup = Div { Text("Go") }.onClick { }.markup.html

			#expect(!markup.contains("data-component-id"), "got: \(markup)")
			#expect(!markup.contains("data-event"), "got: \(markup)")
		}
	}
}
