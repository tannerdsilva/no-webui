import Logging

// MARK: - ElementRef

/// a type-safe handle to a rendered element, minted by the framework during a
/// render pass. capture it in an event handler and the handler can address the
/// element it was attached to without knowing its id.
///
/// the wrapped id is never caller-supplied: it is either the conforming
/// component's own stable `dismissRootIdentifier`, a framework-minted element
/// id (`e0`, `e1`, ...), or the `i-<8 base36>` spelling of a typed identity.
/// construction is module-internal (or token-shaped, below) so refs can only
/// come from the framework.
public struct ElementRef: Sendable, Hashable {
    internal let id: String

    /// the 8-byte identity the element's id derives from, when the ref was
    /// minted from one.
    ///
    /// `nil` is the honest answer for a readable id (`.stable("toast-1")`, a
    /// `dismissRootIdentifier`, a minted `e0`): nothing about that spelling
    /// came from a token, so there is no identity to seed a fragment walk
    /// with. a ref that carries a token seeds every fragment it renders at
    /// that identity, which is what keeps a re-rendered subtree's
    /// declaration-site ids the ones the page minted.
    public let token: IDToken?

    internal init(id: String, token: IDToken? = nil) {
        self.id = id
        self.token = token
    }

    /// a ref to the element a typed identity spells.
    ///
    /// the wrapped id is the token's `i-<8 base36>` dom id, and the token rides
    /// with the ref so `update(_:)` and the builder `replace` seed the walk a
    /// fragment re-render takes.
    public init(token: IDToken) {
        self.id = token.domID
        self.token = token
    }

    /// a ref to an element with a caller-chosen stable id. framework-facing:
    /// components mint this for their own root when handing `me` to typed
    /// handlers (table sort/select/expand, chart mark selection, pagination).
    /// callers composing fragment updates should keep receiving refs from the
    /// framework rather than fabricating them.
    public static func stable(_ id: String) -> ElementRef {
        ElementRef(id: id)
    }

    /// a ref to the element a compile-time target names.
    ///
    /// the wrapped id is the target's minted `idToken`, so an element that
    /// carries `.id(some DOMTarget)` and a ref built here agree on one spelling
    /// without a caller ever holding the token. this is the door that replaces a
    /// string id at the two ends of one identity: the render and the patch. the
    /// target's 8-byte token rides along, so a fragment the ref re-renders is
    /// walked under the same identity the declaration named.
    public static func target(_ target: some DOMTarget) -> ElementRef {
        ElementRef(id: target.idToken, token: target.token)
    }

    /// equality is over the element the ref addresses, not how it was minted:
    /// `.target(region)` and `.stable(region.idToken)` are one handle, and a
    /// set of refs stays a set of elements.
    public static func == (lhs: ElementRef, rhs: ElementRef) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// a typed patch that replaces this element's subtree with a freshly
    /// rendered view — the ``FragmentPatch`` spelling of
    /// ``replace(with:)-(String)``. the content renders under this ref's
    /// identity (see ``token``), so the ids the patch ships are the ones a
    /// render at the ref's element would have minted.
    public func replace(@ViewBuilder with content: () -> ViewNode) -> FragmentPatch {
        FragmentPatch.replace(targetToken: id, content: seeded(content()))
    }

    /// the wire frame a typed patch serializes to, addressed at *this* element.
    ///
    /// a ref only ever addresses the element it was minted for, so a patch that
    /// names another target is retargeted here rather than sending a handler's
    /// update to an element it did not hold. the patch's content renders once,
    /// inside the bridge, through the same arena walk the page took — seeded at
    /// this ref's identity, so a declaration-site id inside the fragment keeps
    /// the spelling the page gave it.
    public func patch(_ patch: FragmentPatch) -> FragmentUpdate {
        FragmentUpdate(patch.retargeted(to: id, seeding: { seeded($0) }))
    }

    /// a fragment update that removes the referenced element from the DOM.
    /// the runtime replaces the element with an empty fragment.
    public func remove() -> FragmentUpdate {
        FragmentUpdate(id: id, html: "")
    }

    /// a fragment update that replaces the referenced element's outerHTML.
    public func replace(with html: String) -> FragmentUpdate {
        FragmentUpdate(id: id, html: html)
    }

    /// a fragment update that replaces the referenced element with a freshly
    /// rendered view, walked under this ref's identity.
    public func update<V: View>(_ view: V) -> FragmentUpdate {
        FragmentUpdate(id: id, html: seededHTML(view.viewNode))
    }
}

// MARK: - seeded fragment rendering

extension ElementRef {
    /// `node`'s bytes, rendered under this ref's own identity.
    ///
    /// a fragment a handler re-renders is walked on its own, so every
    /// declaration-site id inside it would resolve against whatever scope the
    /// walk started at rather than the one the page rendered it under. seeding
    /// the walk at ``token`` puts the fragment back in its element's scope, so
    /// the ids the patch ships are the ids the page would have shipped. a ref
    /// with no token seeds at `.root` — the whole-page walk, byte-identical to
    /// the unseeded render.
    private func seededHTML(_ node: ViewNode) -> String {
        guard let token else { return node.markup.html }
        var buffer = HTMLBuffer()
        node.render(into: &buffer, seedScope: token)
        return buffer.finish()
    }

    /// `node` as a patch payload this ref can carry: rendered now, under the
    /// ref's identity, and re-shipped as trusted bytes.
    ///
    /// the patch bridge renders its content through the arena; a node that has
    /// already been walked under the right scope is bytes, and splicing those
    /// bytes is what makes the seed survive the trip. without a token the node
    /// is handed over untouched — nothing to seed.
    private func seeded(_ node: ViewNode) -> ViewNode {
        guard token != nil else { return node }
        return .trusted(seededHTML(node), from: .other("element-ref-seed"))
    }
}

// MARK: - retargeting

private extension FragmentPatch {
    /// this patch aimed at `token` instead of the target it was declared with,
    /// with its content passed through `seed` on the way.
    ///
    /// the shape a ref applies its own identity to: the declaration keeps its
    /// operation, its payload and its transition, and only the addressed element
    /// moves — and a content node is re-walked under the ref's scope so the ids
    /// inside it are the ones the page minted.
    func retargeted(to token: String, seeding seed: (ViewNode) -> ViewNode) -> FragmentPatch {
        switch self {
            case .replace(_, let content, let transition):
                return .replace(targetToken: token, content: seed(content), transition: transition)
            case .morph(_, let content, let transition):
                return .morph(targetToken: token, content: seed(content), transition: transition)
            case .append(_, let content, let before, let transition):
                return .append(targetToken: token, content: seed(content), before: before, transition: transition)
            case .text(_, let value, let transition):
                return .text(targetToken: token, value: value, transition: transition)
            case .remove:
                return .remove(targetToken: token)
        }
    }
}

// MARK: - DismissHandler

/// the handler type attached via `.onDismiss(_:)`. receives the referenced
/// element (`me`) and the originating event; returns the fragments to send.
public typealias DismissHandler = @Sendable (ElementRef, EventData) async -> [FragmentUpdate]

// MARK: - Dismissible

/// a view that renders a dismiss/remove affordance. when `onDismiss` is set and
/// a `RenderContext` is present during render, the close button becomes a routed
/// component: the framework allocates a component id for the button, registers
/// the handler, and the handler receives an `ElementRef` to this component's own
/// root element. no container handler, no class-string matching.
///
/// when no handler is set, `makeDismissal()` produces the static marker
/// (`dismissMarker`, no component id) — an empty `dismissMarker` emits a class +
/// label close button with no dismiss attribute at all. the toast keeps
/// `data-dismiss` because the engine's `data-toast-expire` fallback fires the
/// toast's own `button[data-dismiss]` control when the toast declares no close
/// event; every other dismissible's close is a wired click control.
public protocol Dismissible: View {
    /// the css class the close/remove button carries (e.g. `toast__close`).
    var dismissButtonClass: String { get }

    /// the static marker emitted when no handler is wired (`data-dismiss` for
    /// the toast's expiry fallback; empty for a component whose close is a
    /// wired click control).
    var dismissMarker: String { get }

    /// the caller-supplied stable id of this component's root element, if any.
    /// the `ElementRef` handed to the handler references this id when present;
    /// otherwise the framework mints one for the render pass.
    var dismissRootIdentifier: String? { get }

    /// the handler wired onto the close button. `nil` renders the static marker
    /// only (the legacy container-handler pattern still works unchanged).
    var onDismiss: DismissHandler? { get set }
}

/// the result of `makeDismissal()`: the id the root element must carry plus the
/// close-button html to emit.
public struct Dismissal: Sendable {
    /// the id the root element must carry (`nil` when nothing was wired).
    public let elementID: String?

    /// the 8-byte identity ``elementID`` derives from, when it was minted from
    /// one. a caller-supplied readable root id derives from no token and
    /// reports `nil`.
    public let token: IDToken?

    /// the close-button html to emit.
    public let buttonHTML: String

    internal init(elementID: String?, token: IDToken?, buttonHTML: String) {
        self.elementID = elementID
        self.token = token
        self.buttonHTML = buttonHTML
    }
}

private enum DismissibleLog {
    static let log = Logger(label: "webui.dismissible")
}

public extension Dismissible {
    /// attach the dismiss handler. the close button becomes a routed component
    /// and the handler receives an `ElementRef` to this component's own root
    /// element — `me.remove()` removes it from the DOM.
    func onDismiss(_ handler: @escaping DismissHandler) -> Self {
        var copy = self
        copy.onDismiss = handler
        return copy
    }

    /// build the root-element id and close-button html for this render pass.
    /// call at the top of `render()`, emit `elementID` on the root tag, and
    /// `buttonHTML` where the close button goes.
    ///
    /// - no handler → static marker (when the conformer names one), no element
    ///   id minted
    /// - handler + context → component id allocated for the button, handler
    ///   registered, root identity taken from `dismissRootIdentifier` when one
    ///   is declared and minted structurally otherwise (see
    ///   ``dismissRootIdentity(context:)``)
    /// - handler without context → static-marker fallback plus a warning
    ///   (mirrors `OutcomeEventHandlerModifier`)
    func makeDismissal(ariaLabel: String) -> Dismissal {
        let cls = dismissButtonClass
        // the marker is the conformer's own: the toast keeps `data-dismiss` for
        // the engine's expiry fallback; a component whose close is a wired click
        // control names no marker at all.
        let marker = dismissMarker.isEmpty ? "" : " " + dismissMarker
        guard let onDismiss, var context = RenderContext.current else {
            if onDismiss != nil {
                DismissibleLog.log.warning("Dismissible used without RenderContext. Wrap your render call in RenderContext.$current.withValue(...). The onDismiss handler will not fire.")
            }
            return Dismissal(
                elementID: nil,
                token: nil,
                buttonHTML: "<button class=\"\(cls)\"\(marker)\(Aria.label(ariaLabel).render())>&times;</button>"
            )
        }
        let buttonID = context.nextComponentID()
        let me = dismissRootIdentity(context: &context)
        context.register(outcome: { event in
            .fragments(await onDismiss(me, event))
        }, for: buttonID)
        return Dismissal(
            elementID: me.id,
            token: me.token,
            buttonHTML: "<button class=\"\(cls)\"\(marker)\(Wire(buttonID, on: .click).attributeText)\(Aria.label(ariaLabel).render())>&times;</button>"
        )
    }

    /// the identity the handler's `me` carries, and the id the root element
    /// must render.
    ///
    /// a declared ``dismissRootIdentifier`` is the identity: it is a caller's
    /// readable spelling, so the ref carries no token and a fragment it
    /// re-renders seeds at `.root` — honest, because a readable id derives from
    /// no identity the arena minted.
    ///
    /// with no declared root the pass mints a *structural* token instead of a
    /// bare counter spelling: the seed is the pass's session plus the element
    /// ordinal the pass is at, hashed into an 8-byte identity. two dismissibles
    /// in one pass are therefore two identities, and a re-render of the same
    /// page restarts the counter, so the same instance re-mints the same token.
    /// the ordinal is still drawn from the element counter, so the framework's
    /// component/element sequences do not move.
    private func dismissRootIdentity(context: inout RenderContext) -> ElementRef {
        if let dismissRootIdentifier {
            return ElementRef(id: dismissRootIdentifier)
        }
        let ordinal = context.nextElementID().value
        let token = MintedDOMTarget("dismiss:\(context.session.rawValue):\(ordinal)").token
        return ElementRef(token: token)
    }
}
