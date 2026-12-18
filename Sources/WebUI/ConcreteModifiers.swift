// the concrete modifier types, and the compatibility door they share.
//
// a `View` extension returns a `ViewNode` now: an attribute modifier appends to
// the node's attribute bag, and a render-time modifier — one that mints
// component ids, registers handlers, or rewrites the bytes its content wrote —
// is wrapped in a single `rawRender` node by `View.decorating(with:)`. the
// types here are what those wrappers carry, plus `apply(to:)`, the string door
// derived from `decorate` so a modifier has exactly one behaviour.

import Logging

extension ViewModifier {
    /// the 1.x spelling: decorate an already-rendered string.
    ///
    /// derived, so a modifier has ONE implementation. `Raw` is the view that
    /// carries the markup back through the buffered door, which settles the
    /// attribute at the first element exactly as the old string splice did.
    public func apply(to html: String) -> String {
        var buffer = HTMLBuffer()
        decorate(Raw(UnsafeMarkup.trusted(html)), into: &buffer)
        return buffer.finish()
    }
}

// MARK: - Concrete Modifiers
/// the modifier behind `.style(_:_:)`: one css declaration contributed to the element that opens next.
///
/// this is the modifier-shaped twin of ``ViewNode/dynamicStyle(_:_:)``, and the
/// only other door that writes an inline `style=` on purpose: the value is the
/// caller's, so no class token can name it and no rule can be harvested for it.
/// every *named* style modifier folds into a `Style` instead — see
/// `Documentation/ARCHITECTURE.md` and `ViewStyleModifiers.swift`.
public struct InlineStyle: ViewModifier {
    public let property: CSSProperty
    public let value: String
    public init(_ property: CSSProperty, _ value: String) {
        self.property = property
        self.value = value
    }

    /// contribute the declaration to the element that opens next, then render
    /// the content through the buffer. content that renders as a string — and
    /// so opens no element — is settled through the string-path rules instead.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        let mark = buffer.mark
        buffer.addAttribute(attributeText)
        content.render(into: &buffer)
        buffer.settlePendingAttributes(from: mark)
    }

    private var attributeText: String {
        "style=\"\(htmlEscape(property.rawValue)): \(htmlEscape(value));\""
    }
}
/// the modifier behind `.attribute(_:_:)`: one name/value pair contributed to the element that opens next.
public struct HTMLAttribute: ViewModifier {
    public let key: String
    public let value: String
    public init(_ key: String, _ value: String) {
        self.key = key
        self.value = value
    }

    /// contribute the attribute to the element that opens next, then render the
    /// content through the buffer; string-rendered content falls back.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        let mark = buffer.mark
        buffer.addAttribute(attributeText)
        content.render(into: &buffer)
        buffer.settlePendingAttributes(from: mark)
    }

    private var attributeText: String {
        "\(htmlEscape(key))=\"\(htmlEscape(value))\""
    }
}

// MARK: - Modifier Composition
/// two modifiers applied in order as one — the type `.andThen` returns.
public struct ComposedModifier<First: ViewModifier, Second: ViewModifier>: ViewModifier {
    public let first: First
    public let second: Second
    public init(first: First, second: Second) {
        self.first = first
        self.second = second
    }

    /// render through the nesting the string path composes — `second` wrapping
    /// `first` wrapping the content — so the layers contribute in the order
    /// `second.apply(to: first.apply(to: html))` would have contributed. both
    /// doors of each layer are the layer's own `decorate`, so the derived
    /// `apply` of the composition lands on the same bytes.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        second.decorate(DecoratedView(content: content, modifier: first), into: &buffer)
    }
}

/// content wrapped in one modifier's buffered decoration.
///
/// internal, and deliberately not a public wrapper type: composing two
/// modifiers needs a `View` to hand the outer one, and a view whose whole body
/// is `first.decorate(content)` is that. a caller composes with `andThen` and
/// never names a wrapper type, so the type itself stays out of the surface.
struct DecoratedView<Content: View, Modifier: ViewModifier>: View {
    let content: Content
    let modifier: Modifier

    func render(into buffer: inout HTMLBuffer) {
        modifier.decorate(content, into: &buffer)
    }
}

extension ViewModifier {
    public func andThen<Other: ViewModifier>(_ other: Other) -> ComposedModifier<Self, Other> {
        ComposedModifier(first: self, second: other)
    }
}
/// a modifier that changes nothing, for a generic path that must carry a modifier type and has nothing to contribute.
public struct NoopModifier: ViewModifier {
    public init() {}

    /// nothing to contribute and nothing to transform — the content renders
    /// straight into the buffer.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        content.render(into: &buffer)
    }
}

// MARK: - Event Handler Modifier
/// the modifier behind the typed event modifiers: it mints a component id, registers the handler, and stamps the routing pair onto the content's first element.
public struct EventHandlerModifier: ViewModifier {
    public let event: HTMLEvent
    public let handler: EventHandler
    private static let log = Logger(label: "webui.modifiers")
    public init(event: HTMLEvent, handler: @escaping EventHandler) {
        self.event = event
        self.handler = handler
    }

    /// mint the id AFTER the content renders (the string path's post-order: the
    /// innermost modifier mints first, and pages pin `c0`/`c1`), then settle the
    /// contribution over the bytes the content wrote — `settlePendingAttributes`
    /// from `mark` applies it to the first element the content opened, exactly
    /// where `injectAttributes` spliced it. minting before the content rendered
    /// would renumber every page with nested minting.
    ///
    /// wave-2 shim (deleted by W3-M06): forwards the 1.x fragment handler
    /// through ``OutcomeEventHandlerModifier`` as `.fragments`.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        guard var context = RenderContext.current else {
            Self.log.warning("EventHandlerModifier used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The event handler for '\(event.rawValue)' will not fire.")
            content.render(into: &buffer)
            return
        }
        let mark = buffer.mark
        content.render(into: &buffer)
        let componentID = context.nextComponentID()
        context.register(outcome: { data in .fragments(await handler(data)) }, for: componentID)
        buffer.addAttribute(
            "data-component-id=\"\(componentID.value)\" data-event=\"\(htmlEscape(event.rawValue))\""
        )
        buffer.settlePendingAttributes(from: mark)
    }
}

// MARK: - Outcome Event Handler Modifier
/// the modifier behind the outcome-first event modifiers: it mints a component
/// id, registers the outcome handler, and stamps the routing pair onto the
/// content's first element.
public struct OutcomeEventHandlerModifier: ViewModifier {
    public let event: HTMLEvent
    public let handler: OutcomeHandler
    private static let log = Logger(label: "webui.modifiers")
    public init(event: HTMLEvent, handler: @escaping OutcomeHandler) {
        self.event = event
        self.handler = handler
    }

    /// mint the id AFTER the content renders (the string path's post-order:
    /// the innermost modifier mints first, and pages pin `c0`/`c1`), then
    /// register the outcome handler and settle the routing pair over the bytes
    /// the content wrote.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        guard var context = RenderContext.current else {
            Self.log.warning("OutcomeEventHandlerModifier used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The event handler for '\(event.rawValue)' will not fire.")
            content.render(into: &buffer)
            return
        }
        let mark = buffer.mark
        content.render(into: &buffer)
        let componentID = context.nextComponentID()
        context.register(outcome: handler, for: componentID)
        buffer.addAttribute(
            "data-component-id=\"\(componentID.value)\" data-event=\"\(htmlEscape(event.rawValue))\""
        )
        buffer.settlePendingAttributes(from: mark)
    }
}

// MARK: - Stable-ID Event Handler
/// Registers the handler under a *caller-chosen, stable* component id
/// (instead of the auto-incremented id `.onClick(perform:)` allocates), and
/// emits `data-component-id`/`data-event` attributes that are byte-identical
/// on every render.
///
/// Re-rendered regions (e.g. an interactive table re-emitted as a
/// `FragmentUpdate`) can keep routing events to the SAME handler because the
/// id never changes — `EventRouter.handle` routes by `component.value`.
///
/// This is the container-handler pattern: one stable id on a wrapper (or the
/// table element itself) plus `event.data.targetId` to tell WHICH control was
/// clicked. The runtime's `clickTargetData` reports the clicked element's id.
public struct StableIDEventHandlerModifier: ViewModifier {
    public let componentID: String
    public let event: HTMLEvent
    public let handler: EventHandler
    private static let log = Logger(label: "webui.modifiers")

    public init(componentID: String, event: HTMLEvent, handler: @escaping EventHandler) {
        self.componentID = componentID
        self.event = event
        self.handler = handler
    }

    /// contribute the routing attributes to the element that opens next, then
    /// render the content through the buffer. the id is caller-supplied, so
    /// unlike the auto-minting `EventHandlerModifier` there is no ordering
    /// constraint to preserve — registration order is not observable (the
    /// router keys by id), so the fast path is safe here.
    ///
    /// wave-2 shim (deleted by W3-M06): the 1.x fragment handler registers as
    /// an outcome handler answering `.fragments`.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        guard var context = RenderContext.current else {
            Self.log.warning("StableIDEventHandlerModifier used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The event handler for '\(event.rawValue)' will not fire.")
            content.render(into: &buffer)
            return
        }
        let mark = buffer.mark
        let component = ComponentID(seed: componentID)
        context.register(outcome: { data in .fragments(await handler(data)) }, for: component)
        buffer.addAttribute("data-component-id=\"\(htmlEscape(component.value))\" data-event=\"\(htmlEscape(event.rawValue))\"")
        content.render(into: &buffer)
        buffer.settlePendingAttributes(from: mark)
    }
}

extension View {
    /// Attach a click handler to a view using a caller-chosen, STABLE
    /// component id. Unlike `.onClick(perform:)` (which allocates a new
    /// auto-incremented id on every render), the id here is fixed, so
    /// re-rendered fragments keep routing to the same handler.
    ///
    /// `event.data.targetId` identifies the specific control clicked (the
    /// runtime reports the id of the innermost clicked element). Use this for
    /// interactive regions (sortable/selectable/expandable tables) where a
    /// single container handler dispatches on `targetId`.
    /// the stable-id fragments door the framework and its tests use while the
    /// public sugar above is deprecated. one body with it, so the modifier and
    /// its post-order minting are unchanged.
    package func onFragments(_ event: HTMLEvent, id: String, _ handler: @escaping EventHandler) -> ViewNode {
        decorating(with: StableIDEventHandlerModifier(componentID: id, event: event, handler: handler))
    }

}

// MARK: - Control
//
// the first-class stable-id door (§22.2 D2, G7 #2). `controlAttributes`
// registers during a render pass and emits its routing pair — but only when a
// `RenderContext` is present, and a host that re-renders a fragment *outside*
// one (the shape every push edge has) lost `data-component-id` on the first
// replacement. `.control` splits the two halves deliberately: the pair is a
// property of the control and always ships; registration is a property of the
// pass and happens when there is a pass to register in.
//
// the handler is an `OutcomeHandler`, not an `EventHandler`, because the door
// this modifier exists for is `HandlerOutcome.refresh` — a handler that
// re-renders the page and lets the server diff it. `fragments:` is the 1.x
// shape, forwarded, so a host migrating one control at a time keeps compiling.

/// the modifier ``View/control(id:on:perform:)`` stands on.
public struct ControlModifier: ViewModifier {
    /// the stable component id this control routes under — emitted as
    /// `data-component-id` and registered as the handler's key.
    public let componentID: String
    public let event: HTMLEvent
    public let handler: OutcomeHandler
    /// the one identity both the registration and the emitted pair read: the
    /// string door folds its seed, a typed door keeps its token.
    private let resolved: ComponentID

    public init(componentID: String, event: HTMLEvent, handler: @escaping OutcomeHandler) {
        self.componentID = componentID
        self.resolved = ComponentID(seed: componentID)
        self.event = event
        self.handler = handler
    }

    /// a control named by an already-resolved identity (the typed doors).
    init(id: ComponentID, event: HTMLEvent, handler: @escaping OutcomeHandler) {
        self.componentID = id.value
        self.resolved = id
        self.event = event
        self.handler = handler
    }

    /// emit the routing pair onto the element the content opens, and register
    /// the handler when a render pass is in force.
    ///
    /// outside a pass nothing is registered and nothing is skipped: the
    /// registration the page-build made persists in the router, so a fragment
    /// re-rendered from inside a handler carries identical routing attributes
    /// and still reaches the handler it was built with.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        let mark = buffer.mark
        if var context = RenderContext.current {
            context.register(outcome: handler, for: resolved)
        }
        buffer.addAttribute("data-component-id=\"\(htmlEscape(resolved.value))\" data-event=\"\(htmlEscape(event.rawValue))\"")
        content.render(into: &buffer)
        buffer.settlePendingAttributes(from: mark)
    }
}

extension View {
    /// Wire this control to `handler` under the stable id `id`.
    ///
    /// the routing attributes are emitted on **every** render, inside a
    /// `RenderContext` or not; the handler is registered only when a context is
    /// present, so a fragment re-render outside a pass keeps its pair and its
    /// page-build registration.
    ///
    ///     Button { Text("Refresh") }.control(id: "fx-refresh") { _ in .refresh }
    ///
    /// - parameters:
    ///   - id: the component id — stable across renders, and what the event
    ///     frame names.
    ///   - event: the DOM event that fires it. `.click` unless a control needs
    ///     `.submit`, `.change`, …
    ///   - handler: answers with a `HandlerOutcome`; `.refresh` re-renders the
    ///     dispatch session's page and ships the diff to all its sockets.
    public func control(
        id: String,
        on event: HTMLEvent = .click,
        perform handler: @escaping OutcomeHandler
    ) -> ViewNode {
        decorating(with: ControlModifier(componentID: id, event: event, handler: handler))
    }

    /// Wire this control to a fragment-returning handler — the 1.x `EventHandler`
    /// shape, forwarded through ``HandlerOutcome/fragments(_:)``.
    ///
    /// distinct label (`fragments:`) rather than an overload of `perform:`, the
    /// same disambiguation `controlAttributes(id:event:handler:)` and
    /// `controlAttributes(id:event:outcome:)` use.
    public func control(
        id: String,
        on event: HTMLEvent = .click,
        fragments handler: @escaping EventHandler
    ) -> ViewNode {
        control(id: id, on: event, perform: { event in .fragments(await handler(event)) })
    }

    // MARK: typed identity doors

    /// Wire this control under a compile-time dom target.
    ///
    /// the routing pair spells the target's `id=` spelling, so the control and
    /// the element it sits on are one declaration: `Div { … }.id(Region.panel)`
    /// needs no second naming to route.
    public func control(
        target: some DOMTarget,
        on event: HTMLEvent = .click,
        perform handler: @escaping OutcomeHandler
    ) -> ViewNode {
        decorating(with: ControlModifier(id: ComponentID(target), event: event, handler: handler))
    }

    /// Wire this control under a compile-time dom target, to a
    /// fragment-returning handler.
    public func control(
        target: some DOMTarget,
        on event: HTMLEvent = .click,
        fragments handler: @escaping EventHandler
    ) -> ViewNode {
        control(target: target, on: event, perform: { event in .fragments(await handler(event)) })
    }

    /// Wire this control under its 8-byte identity.
    public func control(
        token: IDToken,
        on event: HTMLEvent = .click,
        perform handler: @escaping OutcomeHandler
    ) -> ViewNode {
        decorating(with: ControlModifier(id: ComponentID(token), event: event, handler: handler))
    }

    /// Wire this control under its 8-byte identity, to a fragment-returning
    /// handler.
    public func control(
        token: IDToken,
        on event: HTMLEvent = .click,
        fragments handler: @escaping EventHandler
    ) -> ViewNode {
        control(token: token, on: event, perform: { event in .fragments(await handler(event)) })
    }

    /// Wire this control under a declaration-site element id.
    public func control(
        elementID: ElementID,
        on event: HTMLEvent = .click,
        perform handler: @escaping OutcomeHandler
    ) -> ViewNode {
        decorating(with: ControlModifier(id: ComponentID(elementID.token), event: event, handler: handler))
    }

    /// Wire this control under a declaration-site element id, to a
    /// fragment-returning handler.
    public func control(
        elementID: ElementID,
        on event: HTMLEvent = .click,
        fragments handler: @escaping EventHandler
    ) -> ViewNode {
        control(elementID: elementID, on: event, perform: { event in .fragments(await handler(event)) })
    }
}

/// a click modifier that also ships predicted fragment updates, which the client applies before the server answers and rolls back when the handler fails.
public struct OptimisticClickModifier: ViewModifier {
    public let prediction: [FragmentUpdate]
    public let handler: OutcomeHandler
    /// the component id this click routes under, or `nil` to mint one after the
    /// content renders — the 1.x post-order shape. a typed door passes the
    /// identity its declaration already named, so the prediction and the answer
    /// address the element the caller wrote.
    public let componentID: ComponentID?
    private static let log = Logger(label: "webui.modifiers")

    public init(prediction: [FragmentUpdate], handler: @escaping OutcomeHandler) {
        self.prediction = prediction
        self.componentID = nil
        self.handler = handler
    }

    public init(prediction: [FragmentUpdate], componentID: ComponentID?, handler: @escaping OutcomeHandler) {
        self.prediction = prediction
        self.componentID = componentID
        self.handler = handler
    }

    /// wave-2 shim (deleted by W3-M06): the 1.x fragment-returning handler,
    /// forwarded through ``HandlerOutcome/fragments(_:)``.
    public init(prediction: [FragmentUpdate], handler: @escaping EventHandler) {
        let forwarded: OutcomeHandler = { event in .fragments(await handler(event)) }
        self.init(prediction: prediction, handler: forwarded)
    }

    /// wave-2 shim (deleted by W3-M06): the 1.x fragment-returning handler
    /// anchored to an explicit component id.
    public init(prediction: [FragmentUpdate], componentID: ComponentID?, handler: @escaping EventHandler) {
        let forwarded: OutcomeHandler = { event in .fragments(await handler(event)) }
        self.init(prediction: prediction, componentID: componentID, handler: forwarded)
    }

    /// mint and register AFTER the content renders (the string path's
    /// post-order), then settle both attributes — the routing pair and the
    /// predicted fragments — onto the first element the content opened.
    public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
        guard var context = RenderContext.current else {
            Self.log.warning("OptimisticClickModifier used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The event handler will not fire.")
            content.render(into: &buffer)
            return
        }
        let mark = buffer.mark
        content.render(into: &buffer)
        let componentID = self.componentID ?? context.nextComponentID()
        context.register(outcome: handler, for: componentID)
        // data-free json emission of the predicted fragments — the runtime
        // parses this exactly like the JSONEncoder-serialized form it replaces
        // (`[{"id":..., "html":...}]`).
        let predictions = JSONValue.array(prediction.map { update in
            .object([
                "id": .string(update.id),
                "html": .string(update.html),
            ])
        })
        let encoded = predictions.serialize()
        buffer.addAttribute(
            "data-component-id=\"\(componentID.value)\" data-event=\"click\" data-optimistic=\"\(htmlEscape(encoded))\""
        )
        buffer.settlePendingAttributes(from: mark)
    }
}
