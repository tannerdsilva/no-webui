import Foundation
import Testing
@testable import WebUI
@testable import WebUIDesignSystem

// MARK: - Dismissible wiring

/// every `id="…"` the markup carries, in emit order.
///
/// a wired, id-less dismissal mints a *structural* identity — the token's
/// `i-…` spelling — rather than the bare `e0` counter it used to, so a test
/// reads the id the markup shipped instead of predicting it. predicting it
/// would pin an implementation detail the token exists to hide.
private func elementIDs(in html: String) -> [String] {
    var ids: [String] = []
    var rest = Substring(html)
    while let range = rest.range(of: " id=\"") {
        let tail = rest[range.upperBound...]
        ids.append(String(tail.prefix { $0 != "\"" }))
        rest = tail
    }
    return ids
}

@Suite("Dismissible components")
struct DismissibleTests {

    /// the pass counter's mint: `nextComponentID` derives `rawHash` from the
    /// session's ordinal, so `cN` is `IDToken(rawHash: N)`.
    private func minted(_ ordinal: UInt64) -> String { ComponentID(IDToken(rawHash: ordinal)).value }

    /// the minted spelling a seeded identity renders.
    private func seeded(_ id: String) -> String { ComponentID(seed: id).value }

    // MARK: wired routing

    @Test("onDismiss wires the toast close button as a routed component")
    func toastOnDismissWiresButton() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            WebUIToast(message: "Saved")
                .onDismiss { _, _ in [] }
                .markup.html
        }

        // the close button becomes a routed component
        #expect(html.contains("data-component-id=\"\(minted(0))\""), "emitted: \(html)")
        #expect(html.contains("data-event=\"click\""), "emitted: \(html)")
        // the static marker is retained so the button still announces dismissal
        #expect(html.contains("data-dismiss"), "emitted: \(html)")
        // no caller id → the dismissal minted a structural root identity
        let root = elementIDs(in: html).first
        #expect(root?.hasPrefix("i-") == true, "the root id is the token's spelling, emitted: \(html)")

        // the click routes to the registered handler
        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
        #expect(updates.isEmpty)
    }

    @Test("onDismiss receives a self ref whose remove() targets the toast root")
    func toastOnDismissMeRemove() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            WebUIToast(message: "Saved", id: "toast-1")
                .onDismiss { me, _ in
                    // me must reference the toast root: both remove and replace
                    // target the same stable id, no string matching anywhere.
                    [me.remove(), me.replace(with: "<div>gone</div>")]
                }
                .markup.html
        }

        // stable caller id is used as the element id
        #expect(html.contains("id=\"toast-1\""), "emitted: \(html)")

        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))

        // the handler ran and every fragment targeted the toast root
        #expect(updates.count == 2)
        #expect(updates[0] == FragmentUpdate(id: "toast-1", html: ""),
                "remove() must produce an empty fragment for the toast root, got \(updates[0])")
        #expect(updates[1] == FragmentUpdate(id: "toast-1", html: "<div>gone</div>"))
    }

    @Test("each wired dismissible routes to exactly its own handler")
    func multipleDismissiblesRouteIndependently() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            Div {
                WebUIToast(message: "One", id: "toast-1")
                    .onDismiss { me, _ in [me.remove()] }
                WebUIToast(message: "Two", id: "toast-2")
                    .onDismiss { me, _ in [me.remove()] }
            }
            .markup.html
        }

        // each close button is its own routed component
        #expect(html.contains("data-component-id=\"\(minted(0))\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(minted(1))\""), "emitted: \(html)")

        // dispatch to component c1 → only toast-2's handler runs
        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 1)), event: "click", data: [:]))
        #expect(updates == [FragmentUpdate(id: "toast-2", html: "")],
                "c1 must route to the second toast only, got \(updates)")

        let updates2 = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
        #expect(updates2 == [FragmentUpdate(id: "toast-1", html: "")])
    }

    @Test("onDismiss without a RenderContext falls back to the static marker")
    func onDismissWithoutContextStaticFallback() {
        let html = WebUIToast(message: "Saved")
            .onDismiss { _, _ in [] }
            .markup.html

        // no component id, no minted element id — the toast's close control
        // keeps its `data-dismiss` selector (the `data-toast-expire` fallback)
        // while the root is not a dismiss layer any more.
        #expect(!html.contains("data-component-id"), "emitted: \(html)")
        #expect(html == "<div class=\"toast toast--info\" role=\"alert\"><span class=\"toast__icon\"></span><span class=\"toast__message\">Saved</span><button class=\"toast__close\" data-dismiss aria-label=\"Dismiss\">&times;</button></div>")
    }

    // MARK: static byte-compatibility (the legacy container-handler pattern)

    @Test("unwired dismissible toast keeps the close control's static marker")
    func toastStaticMarkerUnchanged() {
        let html = WebUIToast(message: "Saved", dismissible: true).markup.html
        #expect(html == "<div class=\"toast toast--info\" role=\"alert\"><span class=\"toast__icon\"></span><span class=\"toast__message\">Saved</span><button class=\"toast__close\" data-dismiss aria-label=\"Dismiss\">&times;</button></div>")
        #expect(!html.contains("data-component-id"))
    }

    @Test("unwired drawer close control is a form method=dialog submit")
    func drawerStaticMarkerUnchanged() {
        let html = Drawer(id: "confirm", title: "Confirm", style: .drawer) { Text("body") }.markup.html
        #expect(html.contains("<form method=\"dialog\"><button type=\"submit\" class=\"drawer__close\" id=\"confirm-close\" aria-label=\"Close\">×</button></form>"), "emitted: \(html)")
        #expect(!html.contains("data-component-id"))
        #expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
    }

    @Test("unwired dismissible banner keeps a marker-free close control")
    func bannerStaticMarkerUnchanged() {
        let html = WebUIBanner(message: "Saved", dismissible: true).markup.html
        #expect(html.contains("<button class=\"banner__close\" aria-label=\"Dismiss\">&times;</button>"), "emitted: \(html)")
        #expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
        #expect(!html.contains("data-component-id"))
    }

    @Test("unwired attachment remove control keeps a marker-free close control")
    func attachmentStaticMarkerUnchanged() {
        let html = WebUIAttachment(name: "doc.pdf", removable: true).markup.html
        #expect(html.contains("<button class=\"attachment__remove\" aria-label=\"Remove attachment\">&times;</button>"), "emitted: \(html)")
        #expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
        #expect(!html.contains("data-component-id"))
    }

    @Test("non-dismissible components render no close button even with static marker support")
    func nonDismissibleRendersNoButton() {
        let html = WebUIToast(message: "Saved", dismissible: false).markup.html
        #expect(!html.contains("toast__close"))
    }

    // MARK: banner uses the dismiss marker when wired

    @Test("wired banner close button carries component routing and no dismiss marker")
    func bannerOnDismissWiresCloseButton() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            WebUIBanner(message: "Tag", id: "banner-1")
                .onDismiss { me, _ in [me.remove()] }
                .markup.html
        }

        #expect(html.contains("data-component-id=\"\(minted(0))\""), "emitted: \(html)")
        #expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
        #expect(html.contains("id=\"banner-1\""), "emitted: \(html)")

        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
        #expect(updates == [FragmentUpdate(id: "banner-1", html: "")])
    }

    @Test("wired drawer close control returns fragments for a stable drawer id")
    func drawerOnDismissRoutes() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            Drawer(id: "modal-1", title: "Confirm", style: .drawer, onDismiss: { _ in
                .fragments([FragmentUpdate(id: "modal-1", html: "")])
            }) { Text("body") }.markup.html
        }

        // the close control routes under the drawer's own derived close id.
        #expect(html.contains("data-component-id=\"\(seeded("modal-1-close"))\""), "emitted: \(html)")
        #expect(html.contains("id=\"modal-1\""), "emitted: \(html)")

        let updates = await router.handle(EventData(component: ComponentID(seed: "modal-1-close"), event: "click", data: [:]))
        #expect(updates == [FragmentUpdate(id: "modal-1", html: "")])
    }

    @Test("wired banner close button returns fragments for a minted banner id")
    func bannerOnDismissRoutes() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            WebUIBanner(message: "notice")
                .onDismiss { me, _ in [me.remove()] }
                .markup.html
        }

        // no caller id → the dismissal mints a structural root id
        let root = elementIDs(in: html).first
        #expect(root?.hasPrefix("i-") == true, "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(minted(0))\""), "emitted: \(html)")

        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
        // the ref the handler held addresses exactly the root the markup shipped
        #expect(updates == [FragmentUpdate(id: root ?? "", html: "")])
    }

    // MARK: element id minting is independent of component ids

    @Test("element ids and component ids come from separate counters")
    func elementAndComponentIdsAreDistinct() async {
        let router = EventRouter()
        let context = RenderContext(router: router)

        let html = RenderContext.$current.withValue(context) {
            Div {
                WebUIToast(message: "A").onDismiss { me, _ in [me.remove()] }
                WebUIToast(message: "B").onDismiss { me, _ in [me.remove()] }
            }
            .markup.html
        }

        // component ids: c0, c1 — root identities: two distinct tokens, so the
        // two roots are two elements even though one pass minted them
        #expect(html.contains("data-component-id=\"\(minted(0))\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(minted(1))\""), "emitted: \(html)")
        let roots = elementIDs(in: html)
        #expect(roots.count == 2, "two dismissible roots, emitted: \(html)")
        #expect(roots.allSatisfy { $0.hasPrefix("i-") }, "each root is a token, emitted: \(html)")
        #expect(Set(roots).count == 2, "the two roots are two identities, emitted: \(html)")
        // a component id must never appear as a standalone id attribute
        // (data-component-id=... contains "id=\"c" as a substring, so match the
        // space-prefixed attribute form to distinguish them)
        #expect(!html.contains(" id=\"c"), "a component id must never be used as an element id: \(html)")
    }

    // MARK: ElementRef

    @Test("ElementRef.remove produces an empty-html fragment for its id")
    func elementRefRemove() {
        let ref = ElementRef(id: "target")
        #expect(ref.remove() == FragmentUpdate(id: "target", html: ""))
    }

    @Test("ElementRef.replace produces a fragment with the given html")
    func elementRefReplace() {
        let ref = ElementRef(id: "target")
        #expect(ref.replace(with: "<div>hi</div>") == FragmentUpdate(id: "target", html: "<div>hi</div>"))
    }

    @Test("ElementRef.update renders a view into a fragment")
    func elementRefUpdate() {
        let ref = ElementRef(id: "target")
        let update = ref.update(Text("hello"))
        #expect(update.id == "target")
        #expect(update.html.contains("hello"))
    }
}
