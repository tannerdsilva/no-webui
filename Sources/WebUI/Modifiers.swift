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

extension View {

    // MARK: - Background & Foreground
    public consuming func backgroundColor(_ color: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.backgroundColor, color)])
    }
    /// the token form: `background-color: var(--color-primary-500);` for `.primary`.
    public consuming func backgroundColor(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.backgroundColor, "var(\(token.cssVariable))")])
    }
    public consuming func foregroundColor(_ color: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.color, color)])
    }
    public consuming func foregroundColor(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.color, "var(\(token.cssVariable))")])
    }

    // MARK: - Typography
    public consuming func font(size: Int, weight: String = "normal") -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.fontSize, "\(size)px"), .style(.fontWeight, weight)])
    }
    public func font(size: Int, weight: FontWeight) -> ViewNode {
        font(size: size, weight: weight.rawValue)
    }
    public consuming func fontFamily(_ family: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.fontFamily, family)])
    }
    public consuming func textAlign(_ alignment: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.textAlign, alignment)])
    }
    public func textAlign(_ alignment: TextAlignment) -> ViewNode {
        textAlign(alignment.rawValue)
    }

    // MARK: - Spacing
    public consuming func padding(_ all: Int) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.padding, "\(all)px")])
    }
    public consuming func padding(_ token: SpaceToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.padding, "var(\(token.cssVariable))")])
    }
    public consuming func padding(horizontal: Int, vertical: Int) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.padding, "\(vertical)px \(horizontal)px")])
    }
    public consuming func margin(_ all: Int) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.margin, "\(all)px")])
    }

    // MARK: - Edge Spacing
    /// one token all round: `margin: var(--space-N);`.
    public consuming func margin(_ space: SpaceToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.margin, "var(\(space.cssVariable))")])
    }
    /// one token on one side: `margin-top: var(--space-N);`.
    public consuming func margin(_ edge: Edge, _ space: SpaceToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("margin-\(edge.cssName)"), "var(\(space.cssVariable))")])
    }
    /// one token on one side: `padding-left: var(--space-N);`.
    ///
    /// `token` defaults to `.four`, the scale step the no-argument
    /// `.padding()` uses, so `.padding(.top)` is the one-sided spelling of it.
    public consuming func padding(_ edge: Edge, _ space: SpaceToken = .four) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("padding-\(edge.cssName)"), "var(\(space.cssVariable))")])
    }
    /// the two-value shorthand: one declaration, `margin: <vertical> <horizontal>;`
    /// — css reads the first value as vertical, so the order here is deliberate.
    ///
    /// no `= .zero` defaults: a leading-dot default would need a zero token, and
    /// `SpaceToken.zero` collides with `Int.zero` at every call site that has
    /// both `margin(_ all: Int)` and `margin(_ space: SpaceToken)` in scope
    /// (`margin(.zero)` reports "ambiguous use of 'zero'"). both sides are
    /// required, so no call needs the token that cannot be spelled.
    public consuming func margin(
        horizontal: SpaceToken,
        vertical: SpaceToken
    ) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.margin, "var(\(vertical.cssVariable)) var(\(horizontal.cssVariable))" )])
    }
    /// one token on both sides of an axis: two declarations, in one bag.
    ///
    /// both go through `ViewNode.adding`, so the pair folds onto the element
    /// in the order written — no composition type, and no second node.
    public consuming func margin(
        _ axis: SpacingAxis,
        _ space: SpaceToken
    ) -> ViewNode {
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
        return node.adding(attributes: [
            .style(.custom("margin-\(first.cssName)"), "var(\(space.cssVariable))"),
            .style(.custom("margin-\(second.cssName)"), "var(\(space.cssVariable))"),
        ])
    }

    // MARK: - Dimensions
    public consuming func maxWidth(_ width: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.maxWidth, width)])
    }
    /// the typed form: `max-width: 48rem;`.
    public consuming func maxWidth(_ length: CSSLength) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.maxWidth, length.cssText)])
    }
    public consuming func minWidth(_ width: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("min-width"), width)])
    }
    /// the typed form: `min-width: 200px;`.
    public consuming func minWidth(_ length: CSSLength) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("min-width"), length.cssText)])
    }
    public consuming func minHeight(_ height: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("min-height"), height)])
    }
    /// the typed form: `min-height: 100vh;` — `CSSLength` spells it `.custom("100vh")`.
    public consuming func minHeight(_ length: CSSLength) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("min-height"), length.cssText)])
    }

    // MARK: - Layout
    public consuming func display(_ display: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.display, display)])
    }
    public consuming func flex(_ flex: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.flex, flex)])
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
        return node.adding(attributes: [
            .style(.flex, "1 1 0%"),
            .style(.custom("min-width"), "0"),
            .style(.custom("min-height"), "0"),
            .style(.custom("align-self"), "stretch"),
        ])
    }

    /// stretch across the parent's cross axis without growing on the main
    /// axis — the fixed-size counterpart of ``fill()`` (a 220px sidebar that
    /// still spans the row's full height, a header bar that spans the width).
    public consuming func stretch() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [
            .style(.custom("align-self"), "stretch"),
            .style(.custom("min-width"), "0"),
            .style(.custom("min-height"), "0"),
        ])
    }

    /// a single arbitrary css declaration — the escape hatch for properties
    /// the named modifiers don't cover (`border-bottom`, `z-index`, …).
    public consuming func style(_ property: String, _ value: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom(property), value)])
    }

    // MARK: - Borders
    public consuming func border(_ border: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.border, border)])
    }
    public consuming func cornerRadius(_ radius: String) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.borderRadius, radius)])
    }

    // MARK: - Visibility
    public consuming func showIf(_ condition: Bool) -> ViewNode {
        let node = viewNode
        _ = consume self
        return condition ? node : node.adding(attributes: [.style(.display, "none")])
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
    /// the body is exactly what every sugar had — one `EventHandlerModifier`
    /// settled on the view's node — so the rendered bytes are unchanged.
    package func onFragments(_ event: HTMLEvent, _ handler: @escaping EventHandler) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: event, handler: handler))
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
        if let explicit { return ComponentID(explicit) }
        return viewNode.stableID.map { ComponentID($0) }
    }

    /// settle one binding onto this view's own element node.
    private consuming func settling(_ binding: ControlBinding) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [], controls: [binding])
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

    /// any event, with the handler answering with its own outcome.
    public func on(
        _ event: HTMLEvent,
        id: String? = nil,
        outcome handler: @escaping OutcomeHandler
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: event, outcome: handler))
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

// MARK: - Class Names

extension View {
    /// add class names to the content's own, keeping both.
    ///
    /// the merge is what changed in 2.0: before, a modifier's `class` replaced
    /// whatever the content rendered, so `WebUIButton("x").class("mine")`
    /// erased `button button--primary button--md`. now both survive, and a name
    /// already present is not repeated.
    ///
    /// each slot is optional, so `ClassName.when` composes a conditional list in
    /// one call. a list that contributes no token renders no `class` attribute —
    /// the view is returned unchanged.
    public consuming func classes(_ names: ClassName?...) -> ViewNode {
        let joined = names.compactMap { $0?.value }.joined(separator: " ")
        guard !joined.isEmpty else { return viewNode }
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.class(ClassName(joined))])
    }

    /// add one class name — the singular reading of `classes(_:)`, optionally
    /// only when a condition holds.
    public consuming func addClass(_ name: ClassName, when condition: Bool = true) -> ViewNode {
        guard condition else { return viewNode }
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.class(name)])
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
) -> EventHandler {
    { _ in
        guard let binding else {
            stateModifierLog.warning(
                "state-mutating \(event.rawValue) fired with no state binding; render the page through StatefulPageSession so the control's store is in scope."
            )
            return []
        }
        mutation(binding)
        return []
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
        viewNode.decorating(with: EventHandlerModifier(event: .click, handler: stateHandler(.click, binding: binding, mutation: mutation)))
    }

    /// a submit that mutates the page's state instead of authoring html.
    public func onSubmit<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .submit, handler: stateHandler(.submit, binding: binding, mutation: mutation)))
    }

    /// an input that mutates the page's state instead of authoring html.
    public func onInput<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .input, handler: stateHandler(.input, binding: binding, mutation: mutation)))
    }

    /// a change that mutates the page's state instead of authoring html.
    public func onChange<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .change, handler: stateHandler(.change, binding: binding, mutation: mutation)))
    }

    /// declare any event whose handler mutates the page's state — the general
    /// door the sugars above are spelled from.
    public func on<State: Sendable>(
        _ event: HTMLEvent,
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: event, handler: stateHandler(event, binding: binding, mutation: mutation)))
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
        var bag: [ElementAttribute] = []
        if let width { bag.append(.style(.width, width.cssText)) }
        if let height { bag.append(.style(.height, height.cssText)) }
        if let minWidth { bag.append(.style(.custom("min-width"), minWidth.cssText)) }
        if let maxWidth { bag.append(.style(.maxWidth, maxWidth.cssText)) }
        if let minHeight { bag.append(.style(.custom("min-height"), minHeight.cssText)) }
        if let maxHeight { bag.append(.style(.custom("max-height"), maxHeight.cssText)) }
        if alignment != .center {
            bag.append(.style(.display, "flex"))
            bag.append(.style(.alignItems, alignment.alignItems))
            bag.append(.style(.custom("justify-content"), alignment.justifyContent))
        }
        let node = viewNode
        _ = consume self
        return node.adding(attributes: bag)
    }

    /// the token form of `backgroundColor`: `background-color: var(--color-…);`.
    public consuming func background(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.backgroundColor, "var(\(token.cssVariable))")])
    }

    /// the SwiftUI spelling of `foregroundColor(_:)`: `color: var(--color-…);`.
    public consuming func foregroundStyle(_ token: ColorToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.color, "var(\(token.cssVariable))")])
    }

    /// one of SwiftUI's named text styles, as the sheet's size (and weight or family) tokens.
    public consuming func font(_ style: TextStyle) -> ViewNode {
        var bag: [ElementAttribute] = [.style(.fontSize, "var(\(style.fontSizeVariable))")]
        if let weight = style.fontWeightVariable {
            bag.append(.style(.fontWeight, "var(\(weight))"))
        }
        if let family = style.fontFamilyVariable {
            bag.append(.style(.fontFamily, "var(\(family))"))
        }
        let node = viewNode
        _ = consume self
        return node.adding(attributes: bag)
    }

    /// the type scale's weight step, as the numeric `font-weight` the sheet compares against.
    public consuming func fontWeight(_ weight: FontWeight) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.fontWeight, weight.rawValue)])
    }

    /// `font-weight: 700;` — the sheet's bold step.
    public consuming func bold() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.fontWeight, FontWeight.bold.rawValue)])
    }

    /// `font-style: italic;`.
    public consuming func italic() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("font-style"), "italic")])
    }

    /// the sheet's monospace family: `font-family: var(--font-mono);`.
    public consuming func monospaced() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.fontFamily, "var(--font-mono)")])
    }

    /// one spacing token all round: `padding: var(--space-4);` — SwiftUI's `.padding()`.
    public consuming func padding() -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.padding, "var(\(SpaceToken.four.cssVariable))")])
    }

    /// one token on both sides of an axis: two longhand declarations, in one bag.
    public consuming func padding(_ axis: SpacingAxis, _ space: SpaceToken = .four) -> ViewNode {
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
        return node.adding(attributes: [
            .style(.custom("padding-\(first.cssName)"), "var(\(space.cssVariable))"),
            .style(.custom("padding-\(second.cssName)"), "var(\(space.cssVariable))"),
        ])
    }

    /// `opacity: 0.5;` — clamped to `0...1`, because a value outside it is not a
    /// state css can show (both ends are already transparent).
    public consuming func opacity(_ value: Double) -> ViewNode {
        let clamped = Swift.min(Swift.max(value, 0), 1)
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.custom("opacity"), Self.cssNumber(clamped))])
    }

    /// a corner radius from the sheet's `--radius-*` scale.
    public consuming func cornerRadius(_ token: RadiusToken) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: [.style(.borderRadius, "var(\(token.cssVariable))")])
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
        @ElementBuilder content: () -> ViewNode
    ) -> ViewNode {
        let layered = content()
        let layer = Element(.div, Self.overlayInsets(alignment)) { layered }.viewNode
        return Element(.div, [.style(.custom("position"), "relative")]) {
            viewNode
            layer
        }.viewNode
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
    private static func overlayInsets(_ alignment: Alignment) -> [ElementAttribute] {
        var bag: [ElementAttribute] = [.style(.custom("position"), "absolute")]
        switch alignment {
        case .center:
            bag.append(.style(.custom("top"), "50%"))
            bag.append(.style(.custom("left"), "50%"))
            bag.append(.style(.custom("transform"), "translate(-50%, -50%)"))
        case .top:
            bag.append(.style(.custom("top"), "0"))
            bag.append(.style(.custom("left"), "50%"))
            bag.append(.style(.custom("transform"), "translateX(-50%)"))
        case .bottom:
            bag.append(.style(.custom("bottom"), "0"))
            bag.append(.style(.custom("left"), "50%"))
            bag.append(.style(.custom("transform"), "translateX(-50%)"))
        case .leading:
            bag.append(.style(.custom("top"), "50%"))
            bag.append(.style(.custom("left"), "0"))
            bag.append(.style(.custom("transform"), "translateY(-50%)"))
        case .trailing:
            bag.append(.style(.custom("top"), "50%"))
            bag.append(.style(.custom("right"), "0"))
            bag.append(.style(.custom("transform"), "translateY(-50%)"))
        case .topLeading:
            bag.append(.style(.custom("top"), "0"))
            bag.append(.style(.custom("left"), "0"))
        case .topTrailing:
            bag.append(.style(.custom("top"), "0"))
            bag.append(.style(.custom("right"), "0"))
        case .bottomLeading:
            bag.append(.style(.custom("bottom"), "0"))
            bag.append(.style(.custom("left"), "0"))
        case .bottomTrailing:
            bag.append(.style(.custom("bottom"), "0"))
            bag.append(.style(.custom("right"), "0"))
        }
        return bag
    }
}
