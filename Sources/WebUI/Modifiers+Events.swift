import Logging

extension View {
	// MARK: - Optimistic Events

	/// an optimistic click whose handler answers with its own outcome.
	public func onOptimisticClick(
		predict: @escaping () -> [FragmentUpdate],
		perform: @escaping OutcomeHandler
	) -> ViewNode {
		viewNode.decorating(with: OptimisticClickModifier(prediction: predict(), handler: perform))
	}

	/// an optimistic click addressed by a compile-time dom target, with its own outcome.
	public func onOptimisticClick(
		target: some DOMTarget,
		predict: @escaping () -> [FragmentUpdate],
		perform: @escaping OutcomeHandler
	) -> ViewNode {
		viewNode.decorating(with: OptimisticClickModifier(
			prediction: predict(),
			componentID: ComponentID(target),
			handler: perform
		))
	}

	/// an optimistic click addressed by its 8-byte identity, with its own outcome.
	public func onOptimisticClick(
		token: IDToken,
		predict: @escaping () -> [FragmentUpdate],
		perform: @escaping OutcomeHandler
	) -> ViewNode {
		viewNode.decorating(with: OptimisticClickModifier(
			prediction: predict(),
			componentID: ComponentID(token),
			handler: perform
		))
	}

	/// an optimistic click addressed by a declaration-site element id, with its own outcome.
	public func onOptimisticClick(
		elementID: ElementID,
		predict: @escaping () -> [FragmentUpdate],
		perform: @escaping OutcomeHandler
	) -> ViewNode {
		viewNode.decorating(with: OptimisticClickModifier(
			prediction: predict(),
			componentID: ComponentID(elementID.token),
			handler: perform
		))
	}
}

// MARK: - Outcome-First Event Modifiers
//
// the 5.0 door on a control: the handler answers with an outcome — or with
// nothing, and the page re-renders — and the modifier settles ONE
// `ControlBinding` on the view's own node. an unnamed binding inherits the id
// the markup already ships (`ViewNode.stableID`), so `Div(id: "btn") { … }`
// needs no second spelling to route under `btn`. only a view with no id at
// all reaches the render pass, which mints there; nothing mints at
// modifier-build time.
//
// the `StateBinding` sugars below keep their own door and are not deprecated.

extension View {
	/// the id a binding routes under: the caller's, else the one the markup
	/// already ships, else `nil` for the render pass to mint.
	private func settledControlID(_ explicit: String?) -> ComponentID? {
		if let explicit { return ComponentID(seed: explicit) }
		return viewNode.stableID.map { ComponentID(seed: $0) }
	}

	/// settle one binding onto this view's own element node.
	private consuming func settling(_ binding: ControlBinding) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [], controls: [binding])
	}

	/// dedupe a multi-event list, keeping first-occurrence order.
	private func orderedEvents(_ events: [HTMLEvent]) -> [HTMLEvent] {
		var ordered: [HTMLEvent] = []
		ordered.reserveCapacity(events.count)
		for event in events where !ordered.contains(event) {
			ordered.append(event)
		}
		return ordered
	}

	/// settle one binding over one or more events onto this view's own node.
	///
	/// a single event is the single-event door's exact binding, byte for byte.
	/// more than one event adds the `data-events` list (`a,b,c`, first-occurrence
	/// order) beside the routing pair, which names the first event.
	private consuming func settlingEvents(
		_ events: [HTMLEvent],
		id: ComponentID?,
		outcome handler: @escaping OutcomeHandler
	) -> ViewNode {
		let ordered = orderedEvents(events)
		precondition(!ordered.isEmpty, ".on requires at least one event")
		let binding = ControlBinding(id: id, event: ordered[0], outcome: handler)
		guard ordered.count > 1 else { return settling(binding) }
		let node = viewNode
		_ = consume self
		let list = ordered.map(\.rawValue).joined(separator: ",")
		return node.adding(
			attributes: [.custom(name: "data-events", value: list)],
			controls: [binding]
		)
	}

	/// a click whose body re-renders the page when it finishes.
	public func onClick(id: String? = nil, perform action: @escaping RefreshAction) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .click, perform: action))
	}

	/// a click whose handler answers with its own outcome.
	public func onClick(id: String? = nil, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .click, outcome: handler))
	}

	/// a change whose handler receives the control's current value.
	public func onChange(
		id: String? = nil,
		perform action: @escaping @Sendable (String) async throws -> Void
	) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .change, outcome: { event in
			try await action(event.value ?? "")
			return .refresh
		}))
	}

	/// a change whose handler answers with its own outcome.
	public func onChange(id: String? = nil, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .change, outcome: handler))
	}

	/// an input whose handler receives the control's current value.
	public func onInput(
		id: String? = nil,
		perform action: @escaping @Sendable (String) async throws -> Void
	) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .input, outcome: { event in
			try await action(event.value ?? "")
			return .refresh
		}))
	}

	/// an input whose handler answers with its own outcome.
	public func onInput(id: String? = nil, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .input, outcome: handler))
	}

	/// a submit whose handler receives the submitted form.
	public func onSubmit(
		id: String? = nil,
		perform action: @escaping @Sendable (FormValues) async throws -> Void
	) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .submit, outcome: { event in
			try await action(event.formValues)
			return .refresh
		}))
	}

	/// a submit whose handler answers with its own outcome.
	public func onSubmit(id: String? = nil, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: .submit, outcome: handler))
	}

	/// any event, with the handler answering with its own outcome.
	public func on(
		_ event: HTMLEvent,
		id: String? = nil,
		outcome handler: @escaping OutcomeHandler
	) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: event, outcome: handler))
	}

	/// any of several events, with the handler answering with its own outcome.
	public func on(
		_ events: [HTMLEvent],
		id: String? = nil,
		outcome handler: @escaping OutcomeHandler
	) -> ViewNode {
		settlingEvents(events, id: settledControlID(id), outcome: handler)
	}

	// MARK: typed action dispatch

	/// a container that decodes a clicked descendant's `data-action` into `A`.
	///
	/// the child carries `data-action` and registers nothing; this is the one
	/// place the frame is read. `actionKey` is the payload field the engine
	/// fills from the nearest `[data-action]` inside the container's boundary,
	/// so one registration serves every descendant the container renders. a
	/// frame that does not decode — malformed, or another family's — answers
	/// with no fragments and never reaches the handler.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		id: String? = nil,
		on event: HTMLEvent = .click,
		outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
	) -> ViewNode {
		settling(ControlBinding(id: settledControlID(id), event: event, outcome: { data in
			guard let wire = data.string("actionKey"),
				  let key = ActionKey(wireID: wire),
				  let decoded = A(key: key, event: data)
			else { return .fragments([]) }
			return try await handler(decoded, data)
		}))
	}

	/// the same container, for a body that answers `.refresh`.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		id: String? = nil,
		on event: HTMLEvent = .click,
		perform handler: @escaping @Sendable (A) async throws -> Void
	) -> ViewNode {
		onAction(type, id: id, on: event, outcome: { action, _ in
			try await handler(action)
			return .refresh
		})
	}
}

// MARK: - Typed Identity Doors
//
// the `id:` doors above spell the rendered component id. these address the same
// binding with a compile-time identity instead: a `DOMTarget` declaration (the
// element's own `id=`), an `ElementID` (the call-site pair a component mints for
// its internals), or the 8-byte token both resolve to. one binding either way —
// `ControlBinding` converts the identity once, in the leaf, so a token never
// spells its `i-…` form until the render writes it.

/// the outcome a value-reading event's body implies: read `value`, run, refresh.
private func valueOutcome(
	_ action: @escaping @Sendable (String) async throws -> Void
) -> OutcomeHandler {
	{ event in
		try await action(event.value ?? "")
		return .refresh
	}
}

/// the outcome a submit body implies: decode the form, run, refresh.
private func submitOutcome(
	_ action: @escaping @Sendable (FormValues) async throws -> Void
) -> OutcomeHandler {
	{ event in
		try await action(event.formValues)
		return .refresh
	}
}

/// the outcome a typed-action container answers with: decode the clicked
/// descendant's frame into `A` before the body sees it.
private func actionOutcome<A: DecodableAction>(
	_ type: A.Type,
	_ handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
) -> OutcomeHandler {
	{ data in
		guard let wire = data.string("actionKey"),
			  let key = ActionKey(wireID: wire),
			  let decoded = A(key: key, event: data)
		else { return .fragments([]) }
		return try await handler(decoded, data)
	}
}

extension View {
	// MARK: identity-addressed event doors

	/// one control binding for one event, addressed by a resolved identity.
	///
	/// the typed overloads below differ only in which identity door they take
	/// and which `ControlBinding` door they enter; the identity is resolved once
	/// (to a `ComponentID`) and every overload settles through this one door, so
	/// the bytes one overload emits are the bytes every other one emits.
	private func settled(
		_ event: HTMLEvent,
		id: ComponentID?,
		outcome handler: @escaping OutcomeHandler
	) -> ViewNode {
		settling(ControlBinding(id: id, event: event, outcome: handler))
	}

	/// the `perform:` door of ``settled(_:id:outcome:)``: the body runs, then the
	/// page re-renders — the `ControlBinding` `perform:` initializer's own answer.
	private func settled(
		_ event: HTMLEvent,
		id: ComponentID?,
		perform action: @escaping RefreshAction
	) -> ViewNode {
		settling(ControlBinding(id: id, event: event, perform: action))
	}

	/// the value-reading door: the body receives the control's current value.
	private func settled(
		_ event: HTMLEvent,
		id: ComponentID?,
		value action: @escaping @Sendable (String) async throws -> Void
	) -> ViewNode {
		settling(ControlBinding(id: id, event: event, outcome: valueOutcome(action)))
	}

	/// the submit door: the body receives the decoded submitted form.
	private func settled(
		_ event: HTMLEvent,
		id: ComponentID?,
		form action: @escaping @Sendable (FormValues) async throws -> Void
	) -> ViewNode {
		settling(ControlBinding(id: id, event: event, outcome: submitOutcome(action)))
	}

	/// the typed-action door: `type` decodes the clicked descendant's frame.
	private func settled<A: DecodableAction>(
		_ event: HTMLEvent,
		id: ComponentID?,
		action type: A.Type,
		outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
	) -> ViewNode {
		settling(ControlBinding(id: id, event: event, outcome: actionOutcome(type, handler)))
	}

	/// the multi-event door: one binding over several events, deduped and
	/// ordered by ``settlingEvents(_:id:outcome:)``.
	private func settled(
		_ events: [HTMLEvent],
		id: ComponentID?,
		outcome handler: @escaping OutcomeHandler
	) -> ViewNode {
		settlingEvents(events, id: id, outcome: handler)
	}

	// MARK: click

	/// a click addressed by a compile-time dom target.
	public func onClick(target: some DOMTarget, perform action: @escaping RefreshAction) -> ViewNode {
		settled(.click, id: ComponentID(target), perform: action)
	}

	/// a click addressed by its 8-byte identity.
	public func onClick(token: IDToken, perform action: @escaping RefreshAction) -> ViewNode {
		settled(.click, id: ComponentID(token), perform: action)
	}

	/// a click addressed by a declaration-site element id.
	public func onClick(elementID: ElementID, perform action: @escaping RefreshAction) -> ViewNode {
		settled(.click, id: ComponentID(elementID.token), perform: action)
	}

	/// a click addressed by a compile-time dom target, with its own outcome.
	public func onClick(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.click, id: ComponentID(target), outcome: handler)
	}

	/// a click addressed by its 8-byte identity, with its own outcome.
	public func onClick(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.click, id: ComponentID(token), outcome: handler)
	}

	/// a click addressed by a declaration-site element id, with its own outcome.
	public func onClick(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.click, id: ComponentID(elementID.token), outcome: handler)
	}

	// MARK: value events

	/// a change addressed by a compile-time dom target.
	public func onChange(target: some DOMTarget, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.change, id: ComponentID(target), value: action)
	}

	/// a change addressed by its 8-byte identity.
	public func onChange(token: IDToken, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.change, id: ComponentID(token), value: action)
	}

	/// a change addressed by a declaration-site element id.
	public func onChange(elementID: ElementID, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.change, id: ComponentID(elementID.token), value: action)
	}

	/// an input addressed by a compile-time dom target.
	public func onInput(target: some DOMTarget, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.input, id: ComponentID(target), value: action)
	}

	/// an input addressed by its 8-byte identity.
	public func onInput(token: IDToken, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.input, id: ComponentID(token), value: action)
	}

	/// an input addressed by a declaration-site element id.
	public func onInput(elementID: ElementID, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
		settled(.input, id: ComponentID(elementID.token), value: action)
	}

	/// a submit addressed by a compile-time dom target.
	public func onSubmit(target: some DOMTarget, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
		settled(.submit, id: ComponentID(target), form: action)
	}

	/// a submit addressed by its 8-byte identity.
	public func onSubmit(token: IDToken, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
		settled(.submit, id: ComponentID(token), form: action)
	}

	/// a submit addressed by a declaration-site element id.
	public func onSubmit(elementID: ElementID, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
		settled(.submit, id: ComponentID(elementID.token), form: action)
	}

	/// a change on a compile-time dom target, with its own outcome.
	public func onChange(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.change, id: ComponentID(target), outcome: handler)
	}

	/// a change addressed by its 8-byte identity, with its own outcome.
	public func onChange(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.change, id: ComponentID(token), outcome: handler)
	}

	/// a change addressed by a declaration-site element id, with its own outcome.
	public func onChange(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.change, id: ComponentID(elementID.token), outcome: handler)
	}

	/// an input on a compile-time dom target, with its own outcome.
	public func onInput(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.input, id: ComponentID(target), outcome: handler)
	}

	/// an input addressed by its 8-byte identity, with its own outcome.
	public func onInput(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.input, id: ComponentID(token), outcome: handler)
	}

	/// an input addressed by a declaration-site element id, with its own outcome.
	public func onInput(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.input, id: ComponentID(elementID.token), outcome: handler)
	}

	/// a submit on a compile-time dom target, with its own outcome.
	public func onSubmit(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.submit, id: ComponentID(target), outcome: handler)
	}

	/// a submit addressed by its 8-byte identity, with its own outcome.
	public func onSubmit(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.submit, id: ComponentID(token), outcome: handler)
	}

	/// a submit addressed by a declaration-site element id, with its own outcome.
	public func onSubmit(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(.submit, id: ComponentID(elementID.token), outcome: handler)
	}

	// MARK: any event

	/// any event on a compile-time dom target.
	public func on(_ event: HTMLEvent, target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(event, id: ComponentID(target), outcome: handler)
	}

	/// any event on a control named by its 8-byte identity.
	public func on(_ event: HTMLEvent, token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(event, id: ComponentID(token), outcome: handler)
	}

	/// any event on a control named by a declaration-site element id.
	public func on(_ event: HTMLEvent, elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(event, id: ComponentID(elementID.token), outcome: handler)
	}

	/// any of several events on a compile-time dom target.
	public func on(_ events: [HTMLEvent], target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(events, id: ComponentID(target), outcome: handler)
	}

	/// any of several events on a control named by its 8-byte identity.
	public func on(_ events: [HTMLEvent], token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(events, id: ComponentID(token), outcome: handler)
	}

	/// any of several events on a control named by a declaration-site element id.
	public func on(_ events: [HTMLEvent], elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
		settled(events, id: ComponentID(elementID.token), outcome: handler)
	}

	// MARK: typed action dispatch

	/// a typed-action container named by a compile-time dom target.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		target: some DOMTarget,
		on event: HTMLEvent = .click,
		outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
	) -> ViewNode {
		settled(event, id: ComponentID(target), action: type, outcome: handler)
	}

	/// a typed-action container named by its 8-byte identity.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		token: IDToken,
		on event: HTMLEvent = .click,
		outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
	) -> ViewNode {
		settled(event, id: ComponentID(token), action: type, outcome: handler)
	}

	/// a typed-action container named by a declaration-site element id.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		elementID: ElementID,
		on event: HTMLEvent = .click,
		outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
	) -> ViewNode {
		settled(event, id: ComponentID(elementID.token), action: type, outcome: handler)
	}

	/// the same container, for a body that answers `.refresh`, named by a
	/// compile-time dom target.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		target: some DOMTarget,
		on event: HTMLEvent = .click,
		perform handler: @escaping @Sendable (A) async throws -> Void
	) -> ViewNode {
		onAction(type, target: target, on: event, outcome: { action, _ in
			try await handler(action)
			return .refresh
		})
	}

	/// the same container, for a body that answers `.refresh`, named by its
	/// 8-byte identity.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		token: IDToken,
		on event: HTMLEvent = .click,
		perform handler: @escaping @Sendable (A) async throws -> Void
	) -> ViewNode {
		onAction(type, token: token, on: event, outcome: { action, _ in
			try await handler(action)
			return .refresh
		})
	}

	/// the same container, for a body that answers `.refresh`, named by a
	/// declaration-site element id.
	public func onAction<A: DecodableAction>(
		_ type: A.Type,
		elementID: ElementID,
		on event: HTMLEvent = .click,
		perform handler: @escaping @Sendable (A) async throws -> Void
	) -> ViewNode {
		onAction(type, elementID: elementID, on: event, outcome: { action, _ in
			try await handler(action)
			return .refresh
		})
	}
}

// MARK: - State-Mutating Event Handlers
//
// design B's door on a control: the handler receives the render's typed state
// binding and mutates it — the page re-renders from the store, so the handler
// never names a fragment or a byte of html.
//
// the markup is not this family's business. each sugar builds the *same*
// `OutcomeEventHandlerModifier` `.onClick(perform:)` builds — same minted component id,
// same `data-component-id`/`data-event` attributes, same element — so converting
// a handler to a mutation cannot move a byte of output (§14 N21: fix the
// modifier, never the pin).
//
// a nil binding is a page rendered outside a state-bound loop. the handler is
// still registered (so the markup is identical) and logs what is missing when it
// fires; the house style bans a `#if DEBUG`-only warning for a path that is
// silent in production.

private let stateModifierLog = Logger(label: "webui.state")

private func stateHandler<State: Sendable>(
	_ event: HTMLEvent,
	binding: StateBinding<State>?,
	mutation: @escaping @Sendable (StateBinding<State>) -> Void
) -> OutcomeHandler {
	{ _ in
		guard let binding else {
			stateModifierLog.warning(
				"state-mutating \(event.rawValue) fired with no state binding; render the page through StatefulPageSession so the control's store is in scope."
			)
			return .fragments([])
		}
		mutation(binding)
		return .fragments([])
	}
}

extension View {
	/// a click that mutates the page's state instead of authoring html.
	///
	/// `binding` is the door the render pass hands the control — in a
	/// `StatefulPage` body it is ``StatefulPage/binding``. the closure returns
	/// nothing: it mutates, the store bumps its revision, and the host re-renders.
	public func onClick<State: Sendable>(
		_ binding: StateBinding<State>?,
		perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
	) -> ViewNode {
		viewNode.decorating(with: OutcomeEventHandlerModifier(event: .click, handler: stateHandler(.click, binding: binding, mutation: mutation)))
	}

	/// a submit that mutates the page's state instead of authoring html.
	public func onSubmit<State: Sendable>(
		_ binding: StateBinding<State>?,
		perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
	) -> ViewNode {
		viewNode.decorating(with: OutcomeEventHandlerModifier(event: .submit, handler: stateHandler(.submit, binding: binding, mutation: mutation)))
	}

	/// an input that mutates the page's state instead of authoring html.
	public func onInput<State: Sendable>(
		_ binding: StateBinding<State>?,
		perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
	) -> ViewNode {
		viewNode.decorating(with: OutcomeEventHandlerModifier(event: .input, handler: stateHandler(.input, binding: binding, mutation: mutation)))
	}

	/// a change that mutates the page's state instead of authoring html.
	public func onChange<State: Sendable>(
		_ binding: StateBinding<State>?,
		perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
	) -> ViewNode {
		viewNode.decorating(with: OutcomeEventHandlerModifier(event: .change, handler: stateHandler(.change, binding: binding, mutation: mutation)))
	}

	/// declare any event whose handler mutates the page's state — the general
	/// door the sugars above are spelled from.
	public func on<State: Sendable>(
		_ event: HTMLEvent,
		_ binding: StateBinding<State>?,
		perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
	) -> ViewNode {
		viewNode.decorating(with: OutcomeEventHandlerModifier(event: event, handler: stateHandler(event, binding: binding, mutation: mutation)))
	}
}
