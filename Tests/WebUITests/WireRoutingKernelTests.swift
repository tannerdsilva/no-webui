import Testing
import WebUIWire

// the C1 kernel contract pins: multi-event bindings, the wire spelling, the
// routing attributes, the drop-passthrough behavior, the public form door, the
// textarea's event parameter, and the fragment-only handler alias.

@Suite("wire routing kernel")
struct WireRoutingKernelTests {

	private static let answer: OutcomeHandler = { _ in .refresh }

	// MARK: - ControlBinding events

	@Test("a single-event binding stores a one-element events array")
	func singleEventBinding() {
		let binding = ControlBinding(event: .click, outcome: Self.answer)
		#expect(binding.events == [.click])
		#expect(binding.event == .click)
		#expect(binding.id == nil)
	}

	@Test("a multi-event binding dedupes first-occurrence, order-preserving")
	func multiEventBindingDedupes() {
		let binding = ControlBinding(events: [.click, .change, .click], outcome: Self.answer)
		#expect(binding.events == [.click, .change])
		#expect(binding.event == .click)
	}

	@Test("the IDToken events door converts the token and dedupes")
	func tokenEventsDoor() {
		let token = IDToken(rawHash: 7)
		let binding = ControlBinding(id: token, events: [.input, .click, .input], outcome: Self.answer)
		#expect(binding.id == ComponentID(token))
		#expect(binding.events == [.input, .click])
		#expect(binding.event == .input)
	}

	@Test("the DOMTarget events door converts the target and dedupes")
	func targetEventsDoor() {
		let target = MintedDOMTarget("kernel-target")
		let binding = ControlBinding(target: target, events: [.change, .change, .blur], outcome: Self.answer)
		#expect(binding.id == ComponentID(target))
		#expect(binding.events == [.change, .blur])
		#expect(binding.event == .change)
	}

	// MARK: - Wire

	@Test("a single-event wire keeps the base attribute spelling byte-identical")
	func wireSingleEventBytes() {
		let component = ComponentID(seed: "c0")
		let wire = Wire(component, on: .click)
		#expect(wire.events == [.click])
		#expect(wire.event == .click)
		#expect(
			wire.attributeText == " data-component-id=\"\(component.value)\" data-event=\"click\"",
			"got: \(wire.attributeText)"
		)
	}

	@Test("a multi-event wire appends data-events after data-event")
	func wireMultiEventBytes() {
		let component = ComponentID(seed: "c0")
		let wire = Wire(component, on: [.click, .keyup])
		#expect(wire.events == [.click, .keyup])
		#expect(wire.event == .click)
		let text = wire.attributeText
		#expect(text.hasPrefix(" data-component-id=\"\(component.value)\" data-event=\"click\""))
		#expect(text.hasSuffix(" data-events=\"click,keyup\""), "got: \(text)")
	}

	@Test("the multi-event wire init dedupes first-occurrence")
	func wireMultiEventDedupes() {
		let component = ComponentID(seed: "c0")
		let wire = Wire(component, on: [.click, .input, .click])
		#expect(wire.events == [.click, .input])
		#expect(wire.attributeText.hasSuffix(" data-events=\"click,input\""))
	}

	// MARK: - routingAttributes

	@Test("routingAttributes emits two attributes for one event")
	func routingAttributesSingleEvent() {
		let attributes = routingAttributes(id: ComponentID(seed: "anchor"), events: [.click])
		#expect(attributes.count == 2)
		#expect(attributes[0] == .custom(name: "data-component-id", value: ComponentID(seed: "anchor").value))
		#expect(attributes[1] == .custom(name: "data-event", value: "click"))
	}

	@Test("routingAttributes emits data-events for multiple events")
	func routingAttributesMultipleEvents() {
		let id = ComponentID(seed: "anchor")
		let attributes = routingAttributes(id: id, events: [.click, .input])
		#expect(attributes.count == 3)
		#expect(attributes[0] == .custom(name: "data-component-id", value: id.value))
		#expect(attributes[1] == .custom(name: "data-event", value: "click"))
		#expect(attributes[2] == .custom(name: "data-events", value: "click,input"))
	}

	@Test("the single-event overload forwards to the multi-event one")
	func routingAttributesSingleOverloadForwards() {
		let id = ComponentID(seed: "anchor")
		let single = routingAttributes(id: id, event: .change)
		let multi = routingAttributes(id: id, events: [.change])
		#expect(single == multi)
		#expect(single.count == 2)
	}

	// MARK: - DropPassthrough

	@Test("DropPassthroughAttribute is a bare core presence attribute")
	func dropPassthroughAttribute() {
		let attribute = DropPassthroughAttribute()
		#expect(attribute.value == "")
		#expect(DropPassthroughAttribute.name == "data-drop-passthrough")
		#expect(DropPassthroughAttribute.clientFeature == .core)
		#expect(DropPassthrough().attribute().value == "")
		#expect(DropPassthrough().serializedAttribute == " data-drop-passthrough")
	}

	@Test("a view carrying DropPassthrough renders the bare attribute")
	func dropPassthroughBehaviorRenders() {
		let html = Text("x").behavior(DropPassthrough()).markup.html
		#expect(html == "<span data-drop-passthrough>x</span>", "got: \(html)")
	}

	// MARK: - FormValues(event:)

	@Test("FormValues is publicly constructible from an event payload")
	func formValuesPublicEventInit() {
		let event = EventData(
			component: ComponentID(IDToken(rawHash: 0)),
			event: .submit,
			data: ["a": .string("b")]
		)
		let form = FormValues(event: event)
		#expect(form["a"] == "b")
		#expect(form.string("a") == "b")
	}

	// MARK: - TextArea.event

	@Test("TextArea defaults to the input event")
	func textAreaDefaultEvent() {
		let html = TextArea(id: "t", onInput: { _ in }).markup.html
		#expect(html.contains("data-event=\"input\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "t").value)\""), "got: \(html)")
	}

	@Test("TextArea carries a caller-chosen event into its routing pair")
	func textAreaChosenEvent() {
		let html = TextArea(id: "x", event: .change, onInput: { _ in }).markup.html
		#expect(html.contains("data-event=\"change\""), "got: \(html)")
		#expect(!html.contains("data-event=\"input\""), "got: \(html)")

		let target = MintedDOMTarget("ta-target")
		let byTarget = TextArea(id: target, event: .change, onInput: { _ in }).markup.html
		#expect(byTarget.contains("data-event=\"change\""), "got: \(byTarget)")

		let local = ElementID()
		let byID = TextArea(id: local, event: .change, onInput: { _ in }).markup.html
		#expect(byID.contains("data-event=\"change\""), "got: \(byID)")
	}

	// MARK: - FragmentHandler

	@Test("FragmentHandler compiles as a fragment-only async closure")
	func fragmentHandlerAlias() async {
		let handler: FragmentHandler = { _ in [] }
		let event = EventData(component: ComponentID(seed: "c0"), event: .click)
		let updates = await handler(event)
		#expect(updates.isEmpty)
	}

	// MARK: - HandlerOutcome.unchanged

	@Test("unchanged is handled and silent — no frame, no fragments, no navigation")
	func unchangedOutcomeIsSilent() {
		let outcome = HandlerOutcome.unchanged
		#expect(outcome.wireMessages.isEmpty)
		#expect(outcome.fragments.isEmpty)
		#expect(!outcome.navigates)
		#expect(!outcome.isFailure)
	}

	// MARK: - HTMLEvent.keymap

	@Test("keymap is a named event with its own wire word")
	func keymapIsNamed() {
		#expect(HTMLEvent.keymap.rawValue == "keymap")
		#expect(HTMLEvent(rawValue: "keymap") == .keymap)
		#expect(HTMLEvent(rawValue: "keymap") != .custom("keymap"))
		#expect(HTMLEvent.named.contains(.keymap))

		// the routing pair the engine dispatches the keymap frame on
		let component = ComponentID(seed: "c0")
		let wire = Wire(component, on: .keymap)
		#expect(
			wire.attributeText == " data-component-id=\"\(component.value)\" data-event=\"keymap\"",
			"got: \(wire.attributeText)"
		)
	}
}
