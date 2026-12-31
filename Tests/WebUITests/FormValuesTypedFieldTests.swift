import Synchronization
import Testing
import WebUI

// MARK: - the typed field subscript, after the move to the wire leaf
//
// `FormValues[FormField<V>]` lives in `WebUIWire/FormValues.swift` now; `import
// WebUI` re-exports it, so the consumer spelling is unchanged and the symbol is
// reachable from the module every handler already imports.

@Suite("typed form field subscript")
struct FormValuesTypedFieldTests {

	private func form(_ fields: [String: JSONValue]) -> FormValues {
		FormValues(event: EventData(component: ComponentID(seed: "typed"), event: .submit, data: fields))
	}

	@Test("a typed field decodes its value type and a missing field answers nil")
	func typedSubscribe() {
		let values = form([
			"username": .string("alice"),
			"age": .string("42"),
			"password": .string("s3cret"),
		])
		let username = FormField<String>("username")
		let age = FormField<Int>("age")
		let password = FormField<Password>("password")

		#expect(values[username] == "alice")
		#expect(values[age] == 42)
		#expect(values[password]?.secret == "s3cret")
		#expect(values[FormField<Int>("missing")] == nil)
		#expect(values[FormField<Int>("username")] == nil, "text that is not an integer decodes to nil")
	}

	@Test("a string key still resolves through the string-keyed subscript")
	func stringKeyUnchanged() {
		let values = form(["username": .string("alice")])
		#expect(values["username"] == "alice")
		#expect(values["missing"] == nil)
	}
}

// MARK: - controls bound to a field and its draft
//
// the seam between a control and the state it edits: the control renders its
// SSR value from the `Binding`, writes the browser's text back through the
// binding and answers `.refresh`, and decodes through the `FormField`'s value
// type so an undecodable edit never lands in the draft.

extension WebUITestRoot {
	@Suite("typed field-bound controls", .serialized)
	struct TypedFieldControlBindingTests {

		private enum Plan: String, FormFieldValue, CustomStringConvertible, Sendable {
			case free
			case pro

			static var defaultInputKind: InputKind { .text }
			static func decodeFormValue(_ raw: String) -> Plan? { Plan(rawValue: raw) }
			var description: String { rawValue }
		}

		/// render `view` inside a pass against `router`'s context.
		private func render(_ view: some View, router: EventRouter) -> String {
			RenderContext.$current.withValue(RenderContext(router: router)) { view.markup.html }
		}

		/// one mutable draft value a control's `Binding` reads and writes.
		private final class Draft<Value: Sendable>: Sendable {
			private let value: Mutex<Value>

			init(_ value: Value) {
				self.value = Mutex(value)
			}

			var current: Value {
				value.withLock { $0 }
			}

			func binding() -> Binding<Value> {
				Binding(
					get: { self.value.withLock { $0 } },
					set: { next in self.value.withLock { $0 = next } }
				)
			}
		}

		// MARK: - Input

		@Test("an input bound to a typed field renders the draft and writes the change back")
		func inputFieldBinding() async {
			let router = EventRouter()
			let draft = Draft("ada")
			let name = FormField<String>("name")
			let html = render(Input(name, value: draft.binding()), router: router)

			#expect(html.contains("id=\"\(name.idToken)\""), "got: \(html)")
			#expect(html.contains("name=\"name\""), "got: \(html)")
			#expect(html.contains("value=\"ada\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: name.idToken).value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"change\""), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: name.idToken),
				event: .change,
				data: ["value": .string("grace")]
			))
			if case .refresh = outcome {
				// the draft moved, the page re-renders.
			} else {
				Issue.record("expected .refresh, got \(outcome)")
			}
			#expect(draft.current == "grace")
		}

		@Test("an int field decodes a valid change and leaves the draft alone on garbage")
		func inputIntFieldBinding() async {
			let router = EventRouter()
			let draft = Draft(42)
			let age = FormField<Int>("age")
			let html = render(Input(age, value: draft.binding()), router: router)

			#expect(html.contains("type=\"number\""), "got: \(html)")
			#expect(html.contains("value=\"42\""), "got: \(html)")

			let good = await router.dispatch(EventData(
				component: ComponentID(seed: age.idToken),
				event: .change,
				data: ["value": .string("7")]
			))
			if case .refresh = good {} else { Issue.record("expected .refresh, got \(good)") }
			#expect(draft.current == 7)

			let bad = await router.dispatch(EventData(
				component: ComponentID(seed: age.idToken),
				event: .change,
				data: ["value": .string("seven")]
			))
			if case .refresh = bad {} else { Issue.record("expected .refresh, got \(bad)") }
			#expect(draft.current == 7, "an undecodable change must not overwrite the draft")
		}

		@Test("an input bound to a FieldID writes a string binding back")
		func inputFieldIDBinding() async {
			let router = EventRouter()
			let draft = Draft("")
			let html = render(
				Input(field: FieldID(String("email")), value: draft.binding()),
				router: router
			)

			#expect(html.contains("id=\"email\" name=\"email\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "email").value)\""), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: "email"),
				event: .change,
				data: ["value": .string("ada@example.com")]
			))
			if case .refresh = outcome {} else { Issue.record("expected .refresh, got \(outcome)") }
			#expect(draft.current == "ada@example.com")
		}

		// MARK: - TextArea

		@Test("a textarea bound to a typed field renders the draft and writes the input back")
		func textAreaFieldBinding() async {
			let router = EventRouter()
			let draft = Draft("seed")
			let notes = FormField<String>("notes")
			let html = render(TextArea(notes, value: draft.binding()), router: router)

			#expect(html.contains("id=\"\(notes.idToken)\""), "got: \(html)")
			#expect(html.contains("name=\"notes\""), "got: \(html)")
			#expect(html.contains(">seed</textarea>"), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: notes.idToken).value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"input\""), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: notes.idToken),
				event: .input,
				data: ["value": .string("draft")]
			))
			if case .refresh = outcome {} else { Issue.record("expected .refresh, got \(outcome)") }
			#expect(draft.current == "draft")
		}

		@Test("a textarea bound to a FieldID writes a string binding back")
		func textAreaFieldIDBinding() async {
			let router = EventRouter()
			let draft = Draft("")
			let html = render(
				TextArea(field: FieldID(String("notes")), value: draft.binding()),
				router: router
			)

			#expect(html.contains("id=\"notes\" name=\"notes\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: "notes").value)\""), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "notes"),
				event: .input,
				data: ["value": .string("x")]
			))
			#expect(draft.current == "x")
		}

		@Test("a textarea names a typed form field without a binding")
		func textAreaFieldStateless() {
			let notes = FormField<String>("notes")
			let html = TextArea(notes, value: "seed").markup.html
			#expect(html.contains("id=\"\(notes.idToken)\""), "got: \(html)")
			#expect(html.contains("name=\"notes\""), "got: \(html)")
			#expect(html.contains(">seed</textarea>"), "got: \(html)")
			#expect(!html.contains("data-component-id"), "got: \(html)")
		}

		// MARK: - Select

		@Test("a select bound to a typed enum field marks the draft and writes back")
		func selectFieldBinding() async {
			let router = EventRouter()
			let draft = Draft(Plan.free)
			let plan = FormField<Plan>("plan")
			let options = [
				SelectOption(value: "free", label: "Free"),
				SelectOption(value: "pro", label: "Pro"),
			]
			let html = render(
				Select(plan, options: options, selection: draft.binding()),
				router: router
			)

			#expect(html.contains("id=\"\(plan.idToken)\""), "got: \(html)")
			#expect(html.contains("name=\"plan\""), "got: \(html)")
			#expect(html.contains("<option value=\"free\" selected>Free</option>"), "got: \(html)")
			#expect(html.contains("<option value=\"pro\">Pro</option>"), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: plan.idToken).value)\""), "got: \(html)")
			#expect(html.contains("data-event=\"change\""), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: plan.idToken),
				event: .change,
				data: ["value": .string("pro")]
			))
			if case .refresh = outcome {} else { Issue.record("expected .refresh, got \(outcome)") }
			#expect(draft.current == .pro)

			let bad = await router.dispatch(EventData(
				component: ComponentID(seed: plan.idToken),
				event: .change,
				data: ["value": .string("enterprise")]
			))
			if case .refresh = bad {} else { Issue.record("expected .refresh, got \(bad)") }
			#expect(draft.current == .pro, "an undecodable option must not overwrite the draft")
		}

		@Test("a select bound to a FieldID writes a string binding back")
		func selectFieldIDBinding() async {
			let router = EventRouter()
			let draft = Draft("a")
			let options = [
				SelectOption(value: "a", label: "A"),
				SelectOption(value: "b", label: "B"),
			]
			let html = render(
				Select(field: FieldID(String("effort")), options: options, selection: draft.binding()),
				router: router
			)

			#expect(html.contains("id=\"effort\" name=\"effort\""), "got: \(html)")
			#expect(html.contains("<option value=\"a\" selected>A</option>"), "got: \(html)")

			_ = await router.dispatch(EventData(
				component: ComponentID(seed: "effort"),
				event: .change,
				data: ["value": .string("b")]
			))
			#expect(draft.current == "b")
		}

		// MARK: - Input's styling slots

		@Test("an input door carries class, ariaLabel and style beside the binding")
		func inputStyleSlots() {
			let router = EventRouter()
			let draft = Draft("v")
			let name = FormField<String>("name")
			let style = Style([.padding(2)])
			let html = render(
				Input(name, value: draft.binding(), class: "field-input", ariaLabel: "Your name", style: style),
				router: router
			)

			#expect(html.contains("aria-label=\"Your name\""), "got: \(html)")
			#expect(html.contains("field-input"), "got: \(html)")
			#expect(html.contains(style.token.cssClass), "got: \(html)")
			#expect(html.contains("value=\"v\""), "got: \(html)")
		}

		@Test("an input with no class, ariaLabel or style keeps its exact bytes")
		func inputSlotsOmittedAreByteIdentical() {
			let html = Input(name: "name", value: "v").markup.html
			#expect(html == "<input name=\"name\" type=\"text\" value=\"v\">", "got: \(html)")
		}

		// MARK: - the OutcomeHandler doors

		@Test("the outcome doors route each control's own event and answer the handler's outcome")
		func outcomeDoors() async {
			let router = EventRouter()
			let seen = Mutex<[String]>([])

			let inputHTML = render(
				Input(field: FieldID(String("email")), outcome: { event in
					seen.withLock { $0.append("input:" + (event.value ?? "")) }
					return .fail(code: "bad", message: "nope")
				}),
				router: router
			)
			let textAreaHTML = render(
				TextArea(field: FieldID(String("notes")), outcome: { event in
					seen.withLock { $0.append("textarea:" + (event.value ?? "")) }
					return .unchanged
				}),
				router: router
			)
			let selectHTML = render(
				Select(
					field: FieldID(String("effort")),
					options: [SelectOption(value: "s", label: "S"), SelectOption(value: "l", label: "L")],
					outcome: { event in
						seen.withLock { $0.append("select:" + (event.value ?? "")) }
						return .navigate(to: "/done")
					}
				),
				router: router
			)

			#expect(inputHTML.contains("id=\"email\" name=\"email\""), "got: \(inputHTML)")
			#expect(textAreaHTML.contains("id=\"notes\" name=\"notes\""), "got: \(textAreaHTML)")
			#expect(selectHTML.contains("id=\"effort\" name=\"effort\""), "got: \(selectHTML)")

			let inputOutcome = await router.dispatch(EventData(
				component: ComponentID(seed: "email"),
				event: .change,
				data: ["value": .string("a@b")]
			))
			if case .fail(let code, _, _) = inputOutcome {
				#expect(code == "bad")
			} else {
				Issue.record("expected .fail, got \(inputOutcome)")
			}

			let textAreaOutcome = await router.dispatch(EventData(
				component: ComponentID(seed: "notes"),
				event: .input,
				data: ["value": .string("draft")]
			))
			if case .unchanged = textAreaOutcome {} else {
				Issue.record("expected .unchanged, got \(textAreaOutcome)")
			}

			let selectOutcome = await router.dispatch(EventData(
				component: ComponentID(seed: "effort"),
				event: .change,
				data: ["value": .string("l")]
			))
			if case .navigate(let to, let replace) = selectOutcome {
				#expect(to == "/done")
				#expect(!replace)
			} else {
				Issue.record("expected .navigate, got \(selectOutcome)")
			}

			#expect(seen.withLock { $0 } == ["input:a@b", "textarea:draft", "select:l"])
		}

		@Test("a typed form field carries the outcome handler under the field's minted id")
		func typedFieldOutcome() async {
			let router = EventRouter()
			let name = FormField<String>("name")
			let seen = Mutex("")
			let html = render(
				Input(name, value: "ada", outcome: { event in
					seen.withLock { $0 = event.value ?? "" }
					return .refresh
				}),
				router: router
			)

			#expect(html.contains("id=\"\(name.idToken)\""), "got: \(html)")
			#expect(html.contains("name=\"name\""), "got: \(html)")
			#expect(html.contains("value=\"ada\""), "got: \(html)")
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: name.idToken).value)\""), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: name.idToken),
				event: .change,
				data: ["value": .string("grace")]
			))
			if case .refresh = outcome {} else { Issue.record("expected .refresh, got \(outcome)") }
			#expect(seen.withLock { $0 } == "grace")
		}

		@Test("a typed select carries the outcome handler under the field's minted id")
		func typedSelectOutcome() async {
			let router = EventRouter()
			let plan = FormField<Plan>("plan")
			let seen = Mutex("")
			let html = render(
				Select(
					plan,
					options: [SelectOption(value: "free", label: "Free"), SelectOption(value: "pro", label: "Pro")],
					selected: "pro",
					outcome: { event in
						seen.withLock { $0 = event.value ?? "" }
						return .unchanged
					}
				),
				router: router
			)

			#expect(html.contains("id=\"\(plan.idToken)\""), "got: \(html)")
			#expect(html.contains("<option value=\"pro\" selected>Pro</option>"), "got: \(html)")

			let outcome = await router.dispatch(EventData(
				component: ComponentID(seed: plan.idToken),
				event: .change,
				data: ["value": .string("free")]
			))
			if case .unchanged = outcome {} else { Issue.record("expected .unchanged, got \(outcome)") }
			#expect(seen.withLock { $0 } == "free")
		}
	}
}
