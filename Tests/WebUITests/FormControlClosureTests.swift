import Testing
import Synchronization
import WebUI

// c4: the controls' own typed closures.
//
// `Input`, `TextArea`, `Select` and `Form` each take one optional closure and
// settle it as one `ControlBinding` on their own element, so the routing pair
// rides the tag the attribute bag already builds and `stableID` comes from the
// same node. one closure per control is the contract, not an omission: a tag
// carries one `data-component-id`/`data-event` pair (`mergeAttributes` keeps
// the first duplicate), so a second typed handler would register a binding
// nothing can route to.
//
// a control rendered without a closure must not move a byte — the parity net
// in `FormPrimitiveElementParityTests` pins the same strings, and these tests
// pin the routing door beside them.

extension WebUITestRoot {
	@Suite("form control closures", .serialized)
	struct FormControlClosureTests {
		/// render `view` inside a pass against `context`'s router.
		private func render(_ view: some View, in context: RenderContext) -> String {
			RenderContext.$current.withValue(context) { view.markup.html }
		}

		// MARK: - without a closure: the bytes do not move

		@Test("an input with no closure keeps its exact bytes and ships no routing pair")
		func inputWithoutClosureIsByteIdentical() {
			let html = render(Input(id: "q", placeholder: "p", value: "v"), in: RenderContext(router: EventRouter()))

			#expect(html == "<input id=\"q\" type=\"text\" placeholder=\"p\" value=\"v\">", "got: \(html)")
			#expect(!html.contains("data-component-id"), "got: \(html)")
			#expect(!html.contains("data-event"), "got: \(html)")
		}

		@Test("no control routes without a closure")
		func noClosureMeansNoRoutingPair() {
			let pages: [(name: String, html: String)] = [
				("input", render(Input(id: "q", placeholder: "p", value: "v"), in: RenderContext(router: EventRouter()))),
				("textarea", render(TextArea(id: "t", value: "v"), in: RenderContext(router: EventRouter()))),
				(
					"select",
					render(
						Select(id: "s", options: [SelectOption(value: "a", label: "A")]),
						in: RenderContext(router: EventRouter())
					)
				),
				("form", render(Form(id: "f") { Text("x") }, in: RenderContext(router: EventRouter()))),
			]

			let expected: [String: String] = [
				"input": "<input id=\"q\" type=\"text\" placeholder=\"p\" value=\"v\">",
				"textarea": "<textarea id=\"t\" rows=\"3\">v</textarea>",
				"select": "<select id=\"s\"><option value=\"a\">A</option></select>",
				"form": "<form id=\"f\" method=\"post\">x</form>",
			]

			for page in pages {
				#expect(page.html == expected[page.name], "\(page.name) moved a byte: \(page.html)")
				#expect(!page.html.contains("data-component-id"), "\(page.name) routed without a closure: \(page.html)")
				#expect(!page.html.contains("data-event"), "\(page.name) routed without a closure: \(page.html)")
			}
		}

		// MARK: - the four closure doors

		@Test("an input's onChange settles a change binding on the input itself")
		func inputChangeRoutesUnderItsOwnID() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])
			let html = render(
				Input(id: "q", onChange: { value in seen.withLock { $0.append(value) } }),
				in: RenderContext(router: router)
			)

			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "q").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"change\""), "got: \(html)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "q"),
				event: .change,
				data: ["value": .string("typed")]
			))

			#expect(seen.withLock { $0 } == ["typed"], "the handler did not see the value")
		}

		@Test("a textarea's onInput settles an input binding on the textarea itself")
		func textAreaInputRoutes() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])
			let html = render(
				TextArea(id: "t", onInput: { value in seen.withLock { $0.append(value) } }),
				in: RenderContext(router: router)
			)

			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "t").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"input\""), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "t"),
				event: .input,
				data: ["value": .string("draft")]
			))

			#expect(seen.withLock { $0 } == ["draft"], "the handler did not see the value")
		}

		@Test("a select's onChange settles a change binding on the select itself")
		func selectChangeRoutes() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])
			let html = render(
				Select(
					id: "s",
					options: [SelectOption(value: "a", label: "A"), SelectOption(value: "b", label: "B")],
					onChange: { value in seen.withLock { $0.append(value) } }
				),
				in: RenderContext(router: router)
			)

			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "s").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"change\""), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "s"),
				event: .change,
				data: ["value": .string("b")]
			))

			#expect(seen.withLock { $0 } == ["b"], "the handler did not see the value")
		}

		@Test("a form's onSubmit settles a submit binding and hands it the form values")
		func formSubmitRoutes() async {
			let router = EventRouter()
			let email = Mutex<String?>(nil)
			let html = render(
				Form(id: "f", onSubmit: { values in email.withLock { $0 = values[FieldID(String("email"))] } }) {
					Text("x")
				},
				in: RenderContext(router: router)
			)

			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "f").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"submit\""), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "f"),
				event: .submit,
				data: ["email": .string("a@b")]
			))

			#expect(email.withLock { $0 } == "a@b", "the handler did not read the field")
		}

		// MARK: - the typed identity travels with the handler

		@Test("the FieldID doors forward the closure under the field's own id and name")
		func fieldIDDoorsForwardTheClosure() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])

			let input = render(
				Input(field: FieldID(String("email")), onChange: { value in seen.withLock { $0.append(value) } }),
				in: RenderContext(router: router)
			)
			let textArea = render(
				TextArea(field: FieldID(String("notes")), onInput: { value in seen.withLock { $0.append(value) } }),
				in: RenderContext(router: router)
			)
			let select = render(
				Select(
					field: FieldID(String("effort")),
					options: [SelectOption(value: "s", label: "S")],
					onChange: { value in seen.withLock { $0.append(value) } }
				),
				in: RenderContext(router: router)
			)

			#expect(input.contains("id=\"email\" name=\"email\""), "got: \(input)")
			#expect(textArea.contains("id=\"notes\" name=\"notes\""), "got: \(textArea)")
			#expect(select.contains("id=\"effort\" name=\"effort\""), "got: \(select)")

			#expect(input.contains("data-component-id=\"\(ComponentID(seed: "email").value)\""), "got: \(input)")
			#expect(textArea.contains("data-component-id=\"\(ComponentID(seed: "notes").value)\""), "got: \(textArea)")
			#expect(select.contains("data-component-id=\"\(ComponentID(seed: "effort").value)\""), "got: \(select)")

			_ = await router.dispatch(EventData(component: ComponentID(seed: "email"), event: .change, data: ["value": .string("email")]))
			_ = await router.dispatch(EventData(component: ComponentID(seed: "notes"), event: .input, data: ["value": .string("notes")]))
			_ = await router.dispatch(EventData(component: ComponentID(seed: "effort"), event: .change, data: ["value": .string("effort")]))
			#expect(seen.withLock { $0 } == ["email", "notes", "effort"], "got: \(seen.withLock { $0 })")
		}

		// MARK: - arena-backed inheritance

		@Test("an input keeps its own id as stableID, so a modifier binds under it")
		func inputIsArenaBacked() {
			#expect(Input(id: "q").viewNode.stableID == "q", "stableID did not name the emitted id")

			let router = EventRouter()
			let html = render(Input(id: "q").onClick { }, in: RenderContext(router: router))

			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "q").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"click\""), "got: \(html)")
			#expect(router.handlerCount == 1, "got: \(router.handlerCount)")

			// one binding, one id: the modifier must not invent a second markup id.
			let markupIDs = html.components(separatedBy: " id=\"").count - 1
			#expect(markupIDs == 1, "the binding invented a second markup id: \(html)")
		}

		// MARK: - both form inits carry the door

		@Test("the raw-method form init carries onSubmit too")
		func rawMethodFormSubmitRoutes() async {
			let router = EventRouter()
			let email = Mutex<String?>(nil)
			let html = render(
				Form(
					action: "/save",
					method: "post",
					enctype: "",
					id: "f",
					class: nil,
					csrfToken: nil,
					onSubmit: { values in email.withLock { $0 = values[FieldID(String("email"))] } }
				) {
					Text("x")
				},
				in: RenderContext(router: router)
			)

			#expect(html.contains("method=\"post\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "f").value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"submit\""), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "f"),
				event: .submit,
				data: ["email": .string("a@b")]
			))

			#expect(email.withLock { $0 } == "a@b", "the handler did not read the field")
		}
	}
}
