import Logging

// MARK: - Typography Tokens

/// one weight of the type scale, from thin to black, with `.custom` for a value the scale does not name.
public enum FontWeight: Sendable {
    case thin
    case light
    case normal
    case medium
    case semibold
    case bold
    case extraBold
    case black
    case custom(String)

    public var rawValue: String {
        switch self {
        case .thin:     return "100"
        case .light:    return "200"
        case .normal:   return "400"
        case .medium:   return "500"
        case .semibold: return "600"
        case .bold:     return "700"
        case .extraBold: return "800"
        case .black:    return "900"
        case .custom(let v): return v
        }
    }
}

/// the horizontal alignment of a text block, as the css values it emits.
public enum TextAlignment: String, Sendable {
    case left = "left"
    case center = "center"
    case right = "right"
    case justify = "justify"
}

// MARK: - Box Model Sides

/// one axis of the box model.
///
/// not named `Axis`: `WebUIDesignSystemCore` already declares a public `Axis`
/// with exactly these two cases, and every consumer that imports both `WebUI`
/// and `WebUIDesignSystem` would then have to qualify every bare `Axis` — the
/// repo's own `StateFamilyTests`/`DeprecatedVocabularyTests` are such files and
/// failed to compile with "ambiguous use of 'Axis'". a second spelling of the
/// same concept is the defect this vocabulary is meant to remove, so the
/// framework's box-model axis carries its own name.
public enum SpacingAxis: Sendable, Hashable, CaseIterable { case horizontal, vertical }

// MARK: - View Modifier Methods

extension ViewNode {
    /// apply several inline declarations in emit order.
    ///
    /// the batch door of ``ViewNode/dynamicStyle(_:_:)``: a modifier that emits
    /// a multi-declaration inline style keeps one spelling for every site, so an
    /// inline `style=` in the framework's output is always one of these two
    /// calls and never a hand-built attribute.
    fileprivate func dynamicStyles(_ declarations: [(property: CSSProperty, value: String)]) -> ViewNode {
        var node = self
        for declaration in declarations {
            node = node.dynamicStyle(declaration.property, declaration.value)
        }
        return node
    }

    /// opt this element into the event delegator's drop-passthrough walk: an
    /// event this node does not claim falls through to the nearest ancestor
    /// carrying `data-drop-passthrough`.
    public consuming func dropPassthrough() -> ViewNode {
        adding(attributes: [.behavior(name: ClientAttribute.dropPassthrough.name.description, value: "")])
    }
}

extension View {

    // MARK: - Typography
    public consuming func fontFamily(_ family: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.fontFamily, family)
    }
    public consuming func textAlign(_ alignment: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.textAlign, alignment)
    }
    public func textAlign(_ alignment: TextAlignment) -> ViewNode {
        textAlign(alignment.rawValue)
    }

    // MARK: - Spacing
    /// one numeric spacing step all round: `padding: var(--space-N);`.
    ///
    /// ``Space`` carries every step, so a layout that needs `--space-7` or a
    /// multiple of the base unit keeps a typed door the scale-only token could
    /// not offer. a sheet step settles from the static table — no array, no hash
    /// pass — and an off-scale step builds its one style on the spot.
    public consuming func padding(_ space: Space) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.padding(space))
    }

    // MARK: - Edge Spacing
    /// one step on one side: `padding-left: var(--space-N);`.
    ///
    /// `space` defaults to `4`, the step the no-argument `.padding()` uses, so
    /// `.padding(.top)` is the one-sided spelling of it.
    public consuming func padding(_ edge: Edge, _ space: Space = 4) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.custom("padding-\(edge.cssName)"), space.cssText)
    }

    // MARK: - Fill
    /// make this view occupy all remaining space of a flex/grid parent: grow
    /// on the main axis, shrink below content size, stretch across the cross
    /// axis, and drop the flex min-size floors so a large child (a textarea,
    /// a table) scrolls the parent instead of blowing it open.
    /// the layout primitives (`VStack`, `HStack`, `ScrollView`) are
    /// content-sized by default — this is the explicit opt-in to filling.
    public consuming func fill() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyles([
            (.flex, "1 1 0%"),
            (.custom("min-width"), "0"),
            (.custom("min-height"), "0"),
            (.custom("align-self"), "stretch"),
        ])
    }

    /// stretch across the parent's cross axis without growing on the main
    /// axis — the fixed-size counterpart of ``fill()`` (a 220px sidebar that
    /// still spans the row's full height, a header bar that spans the width).
    public consuming func stretch() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyles([
            (.custom("align-self"), "stretch"),
            (.custom("min-width"), "0"),
            (.custom("min-height"), "0"),
        ])
    }

    // MARK: - Visibility
    public consuming func showIf(_ condition: Bool) -> ViewNode {
        let node = viewNode
        _ = consume self
        return condition ? node : node.dynamicStyle(.display, "none")
    }

    // MARK: - HTML Attributes
    public consuming func id(_ id: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.id(id)])
    }
    public consuming func `class`(_ name: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.class(ClassName(name))])
    }
    public consuming func attribute(_ key: String, _ value: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.custom(name: key, value: value)])
    }

    // MARK: Drop Passthrough

    /// opt this view's element into the event delegator's drop-passthrough
    /// walk: an event this control does not claim falls through to the nearest
    /// ancestor carrying `data-drop-passthrough`.
    public consuming func dropPassthrough() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.behavior(name: ClientAttribute.dropPassthrough.name.description, value: "")])
    }

    // MARK: - Event Handlers
    //
    // the 1.x `EventHandler` sugars below are deprecated in 5.0: each one
    // forwards to `onFragments`, whose body is exactly what the sugar used to
    // carry, so post-order minting and the emitted
    // `data-component-id`/`data-event` bytes do not move. public callers use
    // the 5.0 closure doors in "Outcome-First Event Modifiers" below
    // (`onClick(id:perform:)`, `onChange(id:perform:)`, `onAction(_:)`);
    // in-package code and the tests call `onFragments` directly.

    /// the one implementation the deprecated 1.x event sugars forward to,
    /// and the door in-package code (and the test suite) calls.
    ///
    /// the body is exactly what every sugar had — one post-order outcome
    /// modifier settled on the view's node — so the rendered bytes and the
    /// minted-id order are unchanged.
    package func onFragments(_ event: HTMLEvent, _ handler: @escaping EventHandler) -> ViewNode {
        viewNode.decorating(with: OutcomeEventHandlerModifier(event: event, handler: { data in
            .fragments(await handler(data))
        }))
    }

    // MARK: - Wave-4 Event Deck (W4.1)
    //
    // one typed modifier per deck event, in the spelling convention above. the
    // handler receives an `EventData` whose typed payload decodes through the
    // accessors in `EventHandling.swift` (`event.pointer()`, `event.drag()`,
    // `event.paste()`, ...) — the magic strings are retired for these events.

    // MARK: pointer

    // MARK: touch

    // MARK: drag & drop

    // MARK: clipboard

    // MARK: wheel & scroll

    // MARK: misc

    // MARK: media

    // MARK: - Optimistic Events

    public func onOptimisticClick(predict: @escaping () -> [FragmentUpdate], perform: @escaping EventHandler) -> ViewNode {
        viewNode.decorating(with: OptimisticClickModifier(prediction: predict(), handler: perform))
    }

    /// an optimistic click addressed by a compile-time dom target: the
    /// prediction ships under the target's id, so the client can apply it
    /// before the server answers and the handler's own frames address the same
    /// element.
    public func onOptimisticClick(
        target: some DOMTarget,
        predict: @escaping () -> [FragmentUpdate],
        perform: @escaping EventHandler
    ) -> ViewNode {
        viewNode.decorating(with: OptimisticClickModifier(
            prediction: predict(),
            componentID: ComponentID(target),
            handler: perform
        ))
    }

    /// an optimistic click addressed by its 8-byte identity.
    public func onOptimisticClick(
        token: IDToken,
        predict: @escaping () -> [FragmentUpdate],
        perform: @escaping EventHandler
    ) -> ViewNode {
        viewNode.decorating(with: OptimisticClickModifier(
            prediction: predict(),
            componentID: ComponentID(token),
            handler: perform
        ))
    }

    /// an optimistic click addressed by a declaration-site element id.
    public func onOptimisticClick(
        elementID: ElementID,
        predict: @escaping () -> [FragmentUpdate],
        perform: @escaping EventHandler
    ) -> ViewNode {
        viewNode.decorating(with: OptimisticClickModifier(
            prediction: predict(),
            componentID: ComponentID(elementID.token),
            handler: perform
        ))
    }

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
// the 1.x `EventHandler` overloads above are deprecated in 5.0 (removed in
// 6.0.0); in-package code calls `onFragments` instead. the `StateBinding`
// sugars below keep their own door and are not deprecated.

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
    // MARK: click

    /// a click addressed by a compile-time dom target.
    public func onClick(target: some DOMTarget, perform action: @escaping RefreshAction) -> ViewNode {
        settling(ControlBinding(target: target, event: .click, perform: action))
    }

    /// a click addressed by its 8-byte identity.
    public func onClick(token: IDToken, perform action: @escaping RefreshAction) -> ViewNode {
        settling(ControlBinding(id: token, event: .click, perform: action))
    }

    /// a click addressed by a declaration-site element id.
    public func onClick(elementID: ElementID, perform action: @escaping RefreshAction) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .click, perform: action))
    }

    /// a click addressed by a compile-time dom target, with its own outcome.
    public func onClick(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(target: target, event: .click, outcome: handler))
    }

    /// a click addressed by its 8-byte identity, with its own outcome.
    public func onClick(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: token, event: .click, outcome: handler))
    }

    /// a click addressed by a declaration-site element id, with its own outcome.
    public func onClick(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .click, outcome: handler))
    }

    // MARK: value events

    /// a change addressed by a compile-time dom target.
    public func onChange(target: some DOMTarget, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(target: target, event: .change, outcome: valueOutcome(action)))
    }

    /// a change addressed by its 8-byte identity.
    public func onChange(token: IDToken, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: token, event: .change, outcome: valueOutcome(action)))
    }

    /// a change addressed by a declaration-site element id.
    public func onChange(elementID: ElementID, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .change, outcome: valueOutcome(action)))
    }

    /// an input addressed by a compile-time dom target.
    public func onInput(target: some DOMTarget, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(target: target, event: .input, outcome: valueOutcome(action)))
    }

    /// an input addressed by its 8-byte identity.
    public func onInput(token: IDToken, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: token, event: .input, outcome: valueOutcome(action)))
    }

    /// an input addressed by a declaration-site element id.
    public func onInput(elementID: ElementID, perform action: @escaping @Sendable (String) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .input, outcome: valueOutcome(action)))
    }

    /// a submit addressed by a compile-time dom target.
    public func onSubmit(target: some DOMTarget, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
        settling(ControlBinding(target: target, event: .submit, outcome: submitOutcome(action)))
    }

    /// a submit addressed by its 8-byte identity.
    public func onSubmit(token: IDToken, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: token, event: .submit, outcome: submitOutcome(action)))
    }

    /// a submit addressed by a declaration-site element id.
    public func onSubmit(elementID: ElementID, perform action: @escaping @Sendable (FormValues) async throws -> Void) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .submit, outcome: submitOutcome(action)))
    }

    /// a change on a compile-time dom target, with its own outcome.
    public func onChange(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(target: target, event: .change, outcome: handler))
    }

    /// a change addressed by its 8-byte identity, with its own outcome.
    public func onChange(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: token, event: .change, outcome: handler))
    }

    /// a change addressed by a declaration-site element id, with its own outcome.
    public func onChange(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .change, outcome: handler))
    }

    /// an input on a compile-time dom target, with its own outcome.
    public func onInput(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(target: target, event: .input, outcome: handler))
    }

    /// an input addressed by its 8-byte identity, with its own outcome.
    public func onInput(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: token, event: .input, outcome: handler))
    }

    /// an input addressed by a declaration-site element id, with its own outcome.
    public func onInput(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .input, outcome: handler))
    }

    /// a submit on a compile-time dom target, with its own outcome.
    public func onSubmit(target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(target: target, event: .submit, outcome: handler))
    }

    /// a submit addressed by its 8-byte identity, with its own outcome.
    public func onSubmit(token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: token, event: .submit, outcome: handler))
    }

    /// a submit addressed by a declaration-site element id, with its own outcome.
    public func onSubmit(elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: .submit, outcome: handler))
    }

    // MARK: any event

    /// any event on a compile-time dom target.
    public func on(_ event: HTMLEvent, target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(target: target, event: event, outcome: handler))
    }

    /// any event on a control named by its 8-byte identity.
    public func on(_ event: HTMLEvent, token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: token, event: event, outcome: handler))
    }

    /// any event on a control named by a declaration-site element id.
    public func on(_ event: HTMLEvent, elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: event, outcome: handler))
    }

    /// any of several events on a compile-time dom target.
    public func on(_ events: [HTMLEvent], target: some DOMTarget, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settlingEvents(events, id: ComponentID(target), outcome: handler)
    }

    /// any of several events on a control named by its 8-byte identity.
    public func on(_ events: [HTMLEvent], token: IDToken, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settlingEvents(events, id: ComponentID(token), outcome: handler)
    }

    /// any of several events on a control named by a declaration-site element id.
    public func on(_ events: [HTMLEvent], elementID: ElementID, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settlingEvents(events, id: ComponentID(elementID.token), outcome: handler)
    }

    // MARK: typed action dispatch

    /// a typed-action container named by a compile-time dom target.
    public func onAction<A: DecodableAction>(
        _ type: A.Type,
        target: some DOMTarget,
        on event: HTMLEvent = .click,
        outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
    ) -> ViewNode {
        settling(ControlBinding(target: target, event: event, outcome: actionOutcome(type, handler)))
    }

    /// a typed-action container named by its 8-byte identity.
    public func onAction<A: DecodableAction>(
        _ type: A.Type,
        token: IDToken,
        on event: HTMLEvent = .click,
        outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
    ) -> ViewNode {
        settling(ControlBinding(id: token, event: event, outcome: actionOutcome(type, handler)))
    }

    /// a typed-action container named by a declaration-site element id.
    public func onAction<A: DecodableAction>(
        _ type: A.Type,
        elementID: ElementID,
        on event: HTMLEvent = .click,
        outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
    ) -> ViewNode {
        settling(ControlBinding(id: elementID.token, event: event, outcome: actionOutcome(type, handler)))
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
// `EventHandlerModifier` `.onClick(perform:)` builds — same minted component id,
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

// MARK: - SwiftUI Alignment
//
// the two-axis placement a frame and an overlay take. SwiftUI spells it with
// eight points around a centre; the CSS it lands on has two vocabularies —
// flex alignment (`align-items` across the cross axis, `justify-content` along
// the main one) and absolute insets — so the enum carries both readings and
// neither modifier invents its own.

/// where content sits inside its frame: the eight points around the centre, as SwiftUI names them.
public enum Alignment: Sendable, Hashable, CaseIterable {
    case center
    case top
    case bottom
    case leading
    case trailing
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    /// the flex cross-axis value (`align-items`) for this placement.
    public var alignItems: String {
        switch self {
        case .top, .topLeading, .topTrailing: return "flex-start"
        case .bottom, .bottomLeading, .bottomTrailing: return "flex-end"
        case .center, .leading, .trailing: return "center"
        }
    }

    /// the flex main-axis value (`justify-content`) for this placement.
    public var justifyContent: String {
        switch self {
        case .leading, .topLeading, .bottomLeading: return "flex-start"
        case .trailing, .topTrailing, .bottomTrailing: return "flex-end"
        case .center, .top, .bottom: return "center"
        }
    }
}

// MARK: - SwiftUI typography
//
// the sheet's type scale is one dimensional (`--font-size-2xs` … `--font-size-5xl`)
// and SwiftUI's text styles are eleven named sizes; the mapping below is the
// nearest step on that scale, kept in the enum so a call site names a style and
// the sheet keeps owning the numbers.
//
// | style       | size token        | extra declaration                      |
// | ----------- | ----------------- | -------------------------------------- |
// | largeTitle  | --font-size-5xl   | —                                      |
// | title       | --font-size-4xl   | —                                      |
// | title2      | --font-size-3xl   | —                                      |
// | title3      | --font-size-2xl   | —                                      |
// | headline    | --font-size-xl    | font-weight: var(--font-weight-semibold) |
// | body        | --font-size-base  | —                                      |
// | callout     | --font-size-base  | —                                      |
// | subheadline | --font-size-sm    | —                                      |
// | caption     | --font-size-xs    | —                                      |
// | monospaced  | --font-size-base  | font-family: var(--font-mono)          |
//
// callout and body share a step: the sheet has no size between 1rem and
// 0.875rem, and collapsing them keeps the order (body ≥ callout > subheadline)
// that a reader sees rather than inventing a token the sheet does not define.

/// one of SwiftUI's named text styles, mapped onto the sheet's `--font-size-*` / `--font-weight-*` steps.
public enum TextStyle: Sendable, Hashable, CaseIterable {
    case largeTitle
    case title
    case title2
    case title3
    case headline
    case subheadline
    case body
    case callout
    case caption
    case monospaced

    /// the `--font-size-*` custom property this style renders at.
    public var fontSizeVariable: String {
        switch self {
        case .largeTitle: return "--font-size-5xl"
        case .title: return "--font-size-4xl"
        case .title2: return "--font-size-3xl"
        case .title3: return "--font-size-2xl"
        case .headline: return "--font-size-xl"
        case .subheadline: return "--font-size-sm"
        case .body, .callout, .monospaced: return "--font-size-base"
        case .caption: return "--font-size-xs"
        }
    }

    /// the `--font-weight-*` step this style carries, when it carries one.
    public var fontWeightVariable: String? {
        switch self {
        case .headline: return "--font-weight-semibold"
        default: return nil
        }
    }

    /// the `--font-*` family this style carries, when it is a face rather than a size.
    public var fontFamilyVariable: String? {
        switch self {
        case .monospaced: return "--font-mono"
        default: return nil
        }
    }

    /// the size step as the ``FontSizeToken`` the variable name spells.
    ///
    /// the string above and this token are the same step; the token is what a
    /// harvested rule needs, because a declaration takes a typed value.
    public var sizeToken: FontSizeToken {
        switch self {
        case .largeTitle: return .display
        case .title: return .huge
        case .title2: return .xxxl
        case .title3: return .xxl
        case .headline: return .xl
        case .subheadline: return .sm
        case .body, .callout, .monospaced: return .base
        case .caption: return .xs
        }
    }

    /// the weight step this style carries, as the token the variable names.
    public var weightToken: FontWeightToken? {
        switch self {
        case .headline: return .semibold
        default: return nil
        }
    }

    /// the family this style carries, as the token the variable names.
    public var familyToken: FontFamilyToken? {
        switch self {
        case .monospaced: return .mono
        default: return nil
        }
    }
}

// MARK: - Static Single-Token Style Tables
//
// a modifier that takes one token settles exactly one declaration, so the
// `Style` it builds is a function of that token — a constant. each table below
// mints its styles once, at first use: one `Style` per token, its class token
// already folded from the declaration bytes. the modifier returns the stored
// value, so a call allocates no declaration array and runs no hash pass.
//
// a token the table does not cover still settles correctly — an off-scale
// spacing step has no sheet property to pre-fold — it just pays the one-off
// build the table exists to skip.

/// the pre-hashed `Style` for each single-token modifier.
enum SingleTokenStyles {
    /// the thirteen steps `designer/assets/design-system.css` declares
    /// (`--space-0` through `--space-24`) — the scale `Space.isSheetStep` names.
    private static let sheetSpaceSteps: [UInt16] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24]

    /// `padding: var(--space-N);`, one entry per sheet step.
    static let paddings: [Space: Style] = {
        var table: [Space: Style] = [:]
        table.reserveCapacity(sheetSpaceSteps.count)
        for steps in sheetSpaceSteps {
            let space = Space(steps)
            table[space] = Style([.padding(space)])
        }
        return table
    }()

    /// `color: var(--color-…);`, one entry per semantic colour.
    static let foregrounds: [ColorToken: Style] =
        Dictionary(uniqueKeysWithValues: ColorToken.allCases.map { ($0, Style([.color($0)])) })

    /// `background-color: var(--color-…);`, one entry per semantic colour.
    static let backgrounds: [ColorToken: Style] =
        Dictionary(uniqueKeysWithValues: ColorToken.allCases.map { ($0, Style([.backgroundColor($0)])) })

    /// `border-radius: var(--radius-…);`, one entry per sheet radius.
    static let corners: [RadiusToken: Style] =
        Dictionary(uniqueKeysWithValues: RadiusToken.allCases.map { ($0, Style([.cornerRadius($0)])) })

    /// a named text style's size (and weight or family) tokens, one rule.
    static let fonts: [TextStyle: Style] =
        Dictionary(uniqueKeysWithValues: TextStyle.allCases.map { ($0, fontStyle($0)) })

    /// `padding: var(--space-N);` — the pre-folded style for a sheet step.
    static func padding(_ space: Space) -> Style {
        paddings[space] ?? Style([.padding(space)])
    }

    /// `color: var(--color-…);` — the pre-folded style for a colour token.
    static func foreground(_ token: ColorToken) -> Style {
        foregrounds[token] ?? Style([.color(token)])
    }

    /// `background-color: var(--color-…);`
    static func background(_ token: ColorToken) -> Style {
        backgrounds[token] ?? Style([.backgroundColor(token)])
    }

    /// `border-radius: var(--radius-…);`
    static func cornerRadius(_ token: RadiusToken) -> Style {
        corners[token] ?? Style([.cornerRadius(token)])
    }

    /// the rule a named text style settles.
    static func font(_ style: TextStyle) -> Style {
        fonts[style] ?? fontStyle(style)
    }

    /// the declarations a named text style builds from scratch — the table's mint.
    private static func fontStyle(_ style: TextStyle) -> Style {
        var declarations: [StyleDecl] = [.fontSize(style.sizeToken)]
        if let weight = style.weightToken { declarations.append(.fontWeight(weight)) }
        if let family = style.familyToken { declarations.append(.fontFamily(family)) }
        return Style(declarations)
    }
}

// MARK: - SwiftUI Modifier Methods
//
// the SwiftUI spellings, each settling onto the content's own node through the
// same `adding(attributes:)` door every 1.x modifier uses, so a chain costs no
// wrapper type and the bytes are the ones the existing `style` vocabulary
// already emits.
//
// two names were already taken and keep their 1.x declaration: `cornerRadius(_
// radius: String)` gains the token overload beside it, and `disabled(_:)` /
// `hidden()` are the 1.x presence-attribute doors (they emit the html
// attribute, not a css rule), so no second spelling of them exists here.

extension View {
    /// a fixed and/or bounded size, with the content's placement inside it.
    ///
    /// the width and height families are inline declarations, so a frame costs
    /// no class and no generated rule. `alignment` is emitted only when it is
    /// not `.center`: SwiftUI's default placement is already the css default
    /// for a centred flex line, and the two flex properties are inert on a
    /// block box — so a non-centre alignment declares the flex container it
    /// means (`display: flex`) instead of shipping properties nothing applies.
    public consuming func frame(
        width: CSSLength? = nil,
        height: CSSLength? = nil,
        minWidth: CSSLength? = nil,
        maxWidth: CSSLength? = nil,
        minHeight: CSSLength? = nil,
        maxHeight: CSSLength? = nil,
        alignment: Alignment = .center
    ) -> ViewNode {
        var declarations: [(property: CSSProperty, value: String)] = []
        if let width { declarations.append((.width, width.cssText)) }
        if let height { declarations.append((.height, height.cssText)) }
        if let minWidth { declarations.append((.custom("min-width"), minWidth.cssText)) }
        if let maxWidth { declarations.append((.maxWidth, maxWidth.cssText)) }
        if let minHeight { declarations.append((.custom("min-height"), minHeight.cssText)) }
        if let maxHeight { declarations.append((.custom("max-height"), maxHeight.cssText)) }
        if alignment != .center {
            declarations.append((.display, "flex"))
            declarations.append((.alignItems, alignment.alignItems))
            declarations.append((.custom("justify-content"), alignment.justifyContent))
        }
        let node = viewNode
        _ = consume self
        return node.dynamicStyles(declarations)
    }

    /// the token form of `backgroundColor`: `background-color: var(--color-…);`,
    /// as a harvested rule the element names by class.
    public consuming func background(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.background(token))
    }

    /// the SwiftUI spelling of `foregroundColor(_:)`: `color: var(--color-…);`,
    /// as a harvested rule the element names by class.
    public consuming func foregroundStyle(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.foreground(token))
    }

    /// one of SwiftUI's named text styles, as the sheet's size (and weight or family) tokens.
    ///
    /// the three declarations ride one rule, so a page of headings carries one
    /// class per style rather than three inline declarations per heading.
    public consuming func font(_ style: TextStyle) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.font(style))
    }

    /// a named text style at an explicit weight step — the weight the sheet
    /// declares, not a numeric one, so the rule keeps following the theme.
    public consuming func font(_ style: TextStyle, weight: FontWeightToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(Style([.fontSize(style.sizeToken), .fontWeight(weight)]))
    }

    /// the type scale's weight step, as the numeric `font-weight` the sheet compares against.
    public consuming func fontWeight(_ weight: FontWeight) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.fontWeight, weight.rawValue)
    }

    /// `font-weight: 700;` — the sheet's bold step.
    public consuming func bold() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.fontWeight, FontWeight.bold.rawValue)
    }

    /// `font-style: italic;`.
    public consuming func italic() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.custom("font-style"), "italic")
    }

    /// the sheet's monospace family: `font-family: var(--font-mono);`.
    public consuming func monospaced() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.fontFamily, "var(--font-mono)")
    }

    /// one spacing step all round: `padding: var(--space-4);` — SwiftUI's `.padding()`.
    public consuming func padding() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.padding(Space(4)))
    }

    /// one step on both sides of an axis: two longhand declarations, in one bag.
    public consuming func padding(_ axis: SpacingAxis, _ space: Space = 4) -> ViewNode {
        let first: Edge
        let second: Edge
        switch axis {
        case .horizontal:
            first = .left
            second = .right
        case .vertical:
            first = .top
            second = .bottom
        }
        let node = viewNode
        _ = consume self
        return node.dynamicStyles([
            (.custom("padding-\(first.cssName)"), space.cssText),
            (.custom("padding-\(second.cssName)"), space.cssText),
        ])
    }

    /// `opacity: 0.5;` — clamped to `0...1`, because a value outside it is not a
    /// state css can show (both ends are already transparent).
    public consuming func opacity(_ value: Double) -> ViewNode {
        let clamped = Swift.min(Swift.max(value, 0), 1)
        let node = viewNode
        _ = consume self
        return node.dynamicStyle(.custom("opacity"), Self.cssNumber(clamped))
    }

    /// a corner radius from the sheet's `--radius-*` scale.
    public consuming func cornerRadius(_ token: RadiusToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.styled(SingleTokenStyles.cornerRadius(token))
    }

    /// layer `content` over this view at `alignment`.
    ///
    /// the host is a positioned box (`position: relative`) holding the content
    /// and one absolutely-positioned layer, so the overlay follows its content
    /// instead of the nearest positioned ancestor — which is what SwiftUI's
    /// `.overlay` means. the layer is one plain `div` with the placement
    /// inline; there is no generated class, so a page that never overlays
    /// ships no bytes for it.
    public func overlay(
        alignment: Alignment = .center,
        @ViewBuilder content: () -> ViewNode
    ) -> ViewNode {
        let layered = content()
        let layer = Element(.div) { layered }.viewNode.dynamicStyles(Self.overlayInsets(alignment))
        let host = Element(.div) {
            viewNode
            layer
        }.viewNode
        return host.dynamicStyle(.custom("position"), "relative")
    }

    /// the SwiftUI spelling of `.onClick`: a tap re-renders the page.
    public func onTapGesture(perform action: @escaping RefreshAction) -> ViewNode {
        onClick(perform: action)
    }

    /// one double without a trailing `.0`: `opacity: 1;`, not `opacity: 1.0;`.
    private static func cssNumber(_ value: Double) -> String {
        var text = String(value)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }

    /// the absolute-placement declarations one alignment means, in emit order.
    private static func overlayInsets(_ alignment: Alignment) -> [(property: CSSProperty, value: String)] {
        var bag: [(property: CSSProperty, value: String)] = [(.custom("position"), "absolute")]
        switch alignment {
        case .center:
            bag.append((.custom("top"), "50%"))
            bag.append((.custom("left"), "50%"))
            bag.append((.custom("transform"), "translate(-50%, -50%)"))
        case .top:
            bag.append((.custom("top"), "0"))
            bag.append((.custom("left"), "50%"))
            bag.append((.custom("transform"), "translateX(-50%)"))
        case .bottom:
            bag.append((.custom("bottom"), "0"))
            bag.append((.custom("left"), "50%"))
            bag.append((.custom("transform"), "translateX(-50%)"))
        case .leading:
            bag.append((.custom("top"), "50%"))
            bag.append((.custom("left"), "0"))
            bag.append((.custom("transform"), "translateY(-50%)"))
        case .trailing:
            bag.append((.custom("top"), "50%"))
            bag.append((.custom("right"), "0"))
            bag.append((.custom("transform"), "translateY(-50%)"))
        case .topLeading:
            bag.append((.custom("top"), "0"))
            bag.append((.custom("left"), "0"))
        case .topTrailing:
            bag.append((.custom("top"), "0"))
            bag.append((.custom("right"), "0"))
        case .bottomLeading:
            bag.append((.custom("bottom"), "0"))
            bag.append((.custom("left"), "0"))
        case .bottomTrailing:
            bag.append((.custom("bottom"), "0"))
            bag.append((.custom("right"), "0"))
        }
        return bag
    }
}

// MARK: - SwiftUI Effects, Type Control & Presentation (F2)
//
// the twenty-one modifiers this slice adds, each settling onto the content's
// own node through the same `adding(attributes:)` door every other modifier
// uses, so a chain costs no wrapper type and the content's bytes are still
// there underneath.
//
// two rules shape them:
//
// - no new css class. the sheet is the vocabulary: a modifier may reuse a
//   class it already declares (`modal-overlay`, `modal`, `popover`,
//   `context-menu`, `alert`, `navbar`) or emit an inline declaration built from
//   the typed tokens, never a class the sheet would not style.
// - `offset`, `scaleEffect` and `rotationEffect` write the independent css
//   transform properties (`translate`, `scale`, `rotate`) rather than one
//   `transform` shorthand: the three compose in one element, where a second
//   `transform` declaration would silently replace the first.

/// the shape a ``View/clipShape(_:)`` clips its content to.
///
/// the sheet has no clip vocabulary, so the cases are the css `clip-path`
/// functions their names mean; the rounded rectangle takes a ``RadiusToken``, so
/// the corner is the sheet's own step rather than a number this enum invents.
public enum ClipShape: Sendable, Hashable {
	/// `clip-path: circle(50%)`.
	case circle
	/// `clip-path: ellipse(50% 50%)`.
	case ellipse
	/// `clip-path: inset(0 round var(--radius-full))` — the pill.
	case capsule
	/// `clip-path: inset(0 round var(--radius-…))` — a rounded rectangle at a scale step.
	case roundedRect(RadiusToken)

	/// the `clip-path` value this shape emits.
	public var clipPath: String {
		switch self {
		case .circle: return "circle(50%)"
		case .ellipse: return "ellipse(50% 50%)"
		case .capsule: return "inset(0 round var(--radius-full))"
		case .roundedRect(let token): return "inset(0 round var(\(token.cssVariable)))"
		}
	}
}

extension View {
	// MARK: - Colour, shape & effects

	/// the control tint: `accent-color: var(--color-…);`.
	///
	/// the one declaration a browser paints a checked checkbox, a range's filled
	/// track and a text selection's caret from, so a control inherits the token
	/// instead of a colour literal.
	public consuming func tint(_ token: ColorToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("accent-color"), "var(\(token.cssVariable))")
	}

	/// clip this view to `shape` — one `clip-path` declaration.
	public consuming func clipShape(_ shape: ClipShape) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("clip-path"), shape.clipPath)
	}

	/// a drop shadow: `box-shadow: <x> <y> <radius> var(--color-…);`.
	///
	/// the offsets and the blur are px because the sheet names no scale for
	/// them; the colour is a token, so the shadow follows the theme. defaults
	/// put a four-pixel blur straight down at the border colour — the sheet's
	/// own elevation, spelled by hand.
	public consuming func shadow(
		color: ColorToken = .borderStrong,
		radius: Int = 4,
		x: Int = 0,
		y: Int = 0
	) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.shadow(x: x, y: y, blur: radius, color: color)]))
	}

	/// one of the sheet's four `--shadow-*` elevation steps, as a harvested rule.
	public consuming func shadow(_ token: ShadowToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.shadow(token)]))
	}

	/// a gaussian blur: `filter: blur(<radius>px);`.
	public consuming func blur(radius: Int) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("filter"), "blur(\(radius)px)")
	}

	/// a solid border in a token colour: `border: <width> solid var(--color-…);`.
	///
	/// the width is an `Int` so the two steps the sheet declares are the ones a
	/// caller asks for — `1` emits `var(--border-width)`, `2` emits
	/// `var(--border-width-2)`, and anything else is the px length it says.
	public consuming func border(_ token: ColorToken, width: Int = 1) -> ViewNode {
		let node = viewNode
		_ = consume self
		let step: BorderWidth
		switch width {
		case 1: step = .hairline
		case 2: step = .thick
		default: step = .px(width)
		}
		return node.styled(Style([.border(step, color: token)]))
	}

	// MARK: - Type control

	/// clamp the text to `limit` lines — the `-webkit-line-clamp` box.
	///
	/// `nil` is swiftui's "no limit" and emits nothing at all; a number declares
	/// the clamp box the browser paints, with `overflow: hidden` so the clipped
	/// line does not bleed. the display is part of the clamp, so a view that also
	/// sets `display` should say which one wins — css keeps the last.
	public consuming func lineLimit(_ limit: Int?) -> ViewNode {
		guard let limit else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.dynamicStyles([
			(.display, "-webkit-box"),
			(.custom("-webkit-box-orient"), "vertical"),
			(.custom("-webkit-line-clamp"), "\(limit)"),
			(.overflow, "hidden"),
		])
	}

	/// the alignment of a text block's wrapped lines: `text-align: …;`.
	///
	/// the swiftui spelling of `textAlign(_:)`, which is the 1.x name for the
	/// same declaration.
	public consuming func multilineTextAlignment(_ alignment: TextAlignment) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.textAlign, alignment.rawValue)
	}

	/// whether a reader may select this view's text: `user-select: text|none;`.
	public consuming func textSelection(_ enabled: Bool = true) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("user-select"), enabled ? "text" : "none")
	}

	/// size this view to its content on the named axes, keeping a flex parent
	/// from growing or shrinking it — `width/height: max-content` plus
	/// `flex-shrink: 0`.
	///
	/// both axes false is the view itself: no declaration, no node.
	public consuming func fixedSize(horizontal: Bool = false, vertical: Bool = false) -> ViewNode {
		guard horizontal || vertical else { return viewNode }
		var declarations: [(property: CSSProperty, value: String)] = []
		if horizontal { declarations.append((.width, "max-content")) }
		if vertical { declarations.append((.height, "max-content")) }
		declarations.append((.custom("flex-shrink"), "0"))
		let node = viewNode
		_ = consume self
		return node.dynamicStyles(declarations)
	}

	// MARK: - Geometry

	/// a visual offset that does not move the layout: `translate: <x>px <y>px;`.
	///
	/// the independent `translate` property, not `transform`: it composes with
	/// `scaleEffect` and `rotationEffect` on the same element.
	public consuming func offset(x: Int = 0, y: Int = 0) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("translate"), "\(x)px \(y)px")
	}

	/// the stacking order inside the parent's stacking context: `z-index: <n>;`.
	public consuming func zIndex(_ value: Int) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("z-index"), "\(value)")
	}

	/// a uniform scale: `scale: <factor>;`.
	public consuming func scaleEffect(_ factor: Double) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("scale"), Self.cssNumber(factor))
	}

	/// a rotation in degrees: `rotate: <degrees>deg;`.
	public consuming func rotationEffect(_ degrees: Double) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("rotate"), "\(Self.cssNumber(degrees))deg")
	}

	// MARK: - Accessibility

	/// the accessible name of a view whose visible content is not its name:
	/// `aria-label="…"`.
	public consuming func accessibilityLabel(_ text: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria([.label(text)])])
	}

	/// hide this subtree from assistive technology: `aria-hidden="true"`.
	///
	/// `false` ships no attribute at all — absence is "not hidden", and the
	/// framework's other aria doors keep the same rule.
	public consuming func accessibilityHidden(_ hidden: Bool = true) -> ViewNode {
		guard hidden else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria([.hidden(.yes)])])
	}

	// MARK: - Presentation

	/// present `content` in a modal overlay while `isPresented` is true.
	///
	/// the host is the sheet's own modal pair: a `modal-overlay` (the scrim and
	/// the centring grid) holding one `modal` card. the wrapped view always
	/// renders — a sheet is presented *over* it, not instead of it — and a false
	/// binding emits the wrapped view alone, so a page that never presents a
	/// sheet ships no overlay bytes.
	///
	/// server-rendered, with no client script: the overlay is present exactly
	/// when the binding is true at render time. a dismissal is a state write
	/// that re-renders the page.
	public func sheet(
		isPresented: Binding<Bool>,
		@ViewBuilder content: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let overlay = Element(.div, [.class(ClassName("modal-overlay"))]) {
			Element(.div, [.class(ClassName("modal"))]) { content() }
		}
		return Group {
			viewNode
			overlay
		}.viewNode
	}

	/// present `title`, `message` and `actions` as an alert while `isPresented`
	/// is true.
	///
	/// the host is the sheet's `alert` panel with `role="alert"`, its
	/// `alert__body`, and the `alert__title` the sheet styles — message first,
	/// then the actions, which is the reading order of a dialog's text before its
	/// buttons.
	public func alert(
		_ title: String,
		isPresented: Binding<Bool>,
		@ViewBuilder actions: () -> ViewNode,
		@ViewBuilder message: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let panel = Element(.div, [.class(ClassName("alert")), .role(.alert)]) {
			Element(.div, [.class(ClassName("alert__body"))]) {
				Element(.span, [.class(ClassName("alert__title"))]) { Text(title) }
				message()
				actions()
			}
		}
		return Group {
			viewNode
			panel
		}.viewNode
	}

	/// present `content` as a popover panel while `isPresented` is true.
	///
	/// one `popover` panel — the sheet's own layer — placed after the wrapped
	/// view, which always renders. the engine's anchor placement is
	/// ``Popover``'s business; this modifier is the plain "the panel is in the
	/// document when the state says so" shape.
	public func popover(
		isPresented: Binding<Bool>,
		@ViewBuilder content: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let panel = Element(.div, [.class(ClassName("popover"))]) { content() }
		return Group {
			viewNode
			panel
		}.viewNode
	}

	/// the menu items a context menu shows: one `context-menu` panel after the
	/// wrapped view.
	///
	/// there is no binding — swiftui's spelling has none either — so the panel is
	/// part of the markup and a page reveals it with whatever client behaviour it
	/// adds. the panel is the sheet's own menu surface (raised, bordered,
	/// `--z-modal`), so it needs no styling of its own.
	public func contextMenu(@ViewBuilder menuItems: () -> ViewNode) -> ViewNode {
		let panel = Element(.div, [.class(ClassName("context-menu"))]) { menuItems() }
		return Group {
			viewNode
			panel
		}.viewNode
	}

	/// the page's title, as the heading that introduces this view.
	///
	/// the sheet declares no page-title class, so the heading is a plain `h1`
	/// carrying the token declarations a title reads at: the `3xl` step, the
	/// semibold weight, and the stack's `space-3` under it. it renders before the
	/// wrapped view — a navigation title heads what follows it.
	public consuming func navigationTitle(_ title: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		let heading = Element(.h1) {
			Text(title)
		}.viewNode.dynamicStyles([
			(.fontSize, "var(--font-size-3xl)"),
			(.fontWeight, "var(--font-weight-semibold)"),
			(.margin, "0 0 var(--space-3)"),
		])
		return Group {
			heading
			node
		}.viewNode
	}

	/// the controls a page's toolbar holds, as one bar above the wrapped view.
	///
	/// the sheet has no `.toolbar` rule; the bar it does declare is `navbar` — a
	/// flex row with the gap, the padding and the bottom border a toolbar wants —
	/// so that is the host, and the wrapped view follows it.
	public func toolbar(@ViewBuilder content: () -> ViewNode) -> ViewNode {
		let bar = Element(.div, [.class(ClassName("navbar"))]) { content() }
		return Group {
			bar
			viewNode
		}.viewNode
	}
}
