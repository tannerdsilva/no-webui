import Testing
import WebUI
import WebUIDesignSystem

// MARK: - U22: typed identity across the non-generic core controls
//
// the design system's non-generic controls (`WebUIComponents*.swift`) used to
// name their roots with
// a caller-supplied `String?` and, when the caller named none, with whatever the
// pass's counter happened to mint. this suite pins the two properties the typed
// doors exist for:
//
//   1. a `DOMTarget` or an `ElementID` names the element, so the `id=` the
//      markup ships, the `for=` a label points at and the `data-component-id`
//      a handler routes under are one identity rather than three strings;
//   2. a dismissal with no caller id mints a *structural* identity from the
//      pass (`Dismissible.makeDismissal`), so the `ElementRef` a handler holds
//      and the element the markup shipped agree — and a re-render of the same
//      page re-mints the same id instead of walking the element counter.
//
// every render below runs inside a `RenderContext`, because a pass is what
// mints. `renderPass` starts the pass the way a re-render does
// (`EventRouter.begin`), so two calls are two passes over one page.

private func renderPass<R: View>(
    _ router: EventRouter,
    session: RenderSessionID = .default,
    _ build: () -> R
) -> String {
    router.begin(session)
    return RenderContext.$current.withValue(RenderContext(router: router, session: session)) {
        build().markup.html
    }
}

/// every `id="…"` the markup carries, in emit order.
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

@Suite("design system core identity", .serialized)
struct DesignSystemCoreIdentityTests {

    // MARK: the two typed doors

    @Test("a card's root is named by the identity its caller holds")
    func cardRoot() {
        let identity = ElementID()
        let plain = renderPass(EventRouter()) { WebUICard(id: identity) { Text("x") } }
        #expect(plain.contains("<div class=\"card card--elevated\" id=\"\(identity.domID)\""), "emitted: \(plain)")

        let target = MintedDOMTarget("u22.card.action")
        let withActions = renderPass(EventRouter()) {
            WebUICard(id: target, actions: { Button("a") }, content: { Text("x") })
        }
        #expect(withActions.contains("id=\"\(target.idToken)\""), "emitted: \(withActions)")
        #expect(withActions.contains("card__actions"), "emitted: \(withActions)")
    }

    @Test("a pagination id prefix is the identity's spelling")
    func paginationPrefix() {
        let target = MintedDOMTarget("u22.pages")
        let html = renderPass(EventRouter()) {
            WebUIPagination(page: 2, pages: 5, id: target, rowsPerPage: 10)
                .onPageChange { _, _ in .fragments([]) }
        }
        #expect(html.contains("id=\"\(target.idToken)-prev\""), "emitted: \(html)")
        #expect(html.contains("id=\"\(target.idToken)-page-2\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "\(target.idToken)-next").value)\""), "emitted: \(html)")
    }

    // MARK: dismissal identity (the U15 defect folded onto makeDismissal)

    @Test("a toast mints a structural root when the caller names none")
    func dismissiblesCarryStructuralRoots() {
        let router = EventRouter()
        // the structural root is the *wired* dismissal's identity: a
        // dismissible with no handler ships the static marker and no id at all
        // (the 1.x behaviour, kept).
        let nothing: DismissHandler = { _, _ in [] }
        let toast = renderPass(router) { WebUIToast(message: "m").onDismiss(nothing) }

        let roots = elementIDs(in: toast)
        #expect(roots.first?.hasPrefix("i-") == true, "toast root is a token, emitted: \(toast)")
        #expect(!toast.contains("id=\"e0\""), "toast root is not a bare counter, emitted: \(toast)")
    }

    @Test("a wired dismissal hands its handler the root the markup shipped")
    func dismissalRefTargetsItsRoot() async {
        let router = EventRouter()
        let html = renderPass(router) {
            WebUIToast(message: "saved").onDismiss { me, _ in [me.remove()] }
        }
        let root = elementIDs(in: html).first ?? ""
        #expect(root.hasPrefix("i-"), "emitted: \(html)")

        let updates = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
        #expect(updates == [FragmentUpdate(id: root, html: "")], "the ref addresses the rendered root")
    }

    @Test("a re-render of the same page keeps the same minted root id")
    func dismissalRerenderKeepsItsID() {
        let router = EventRouter()
        let first = renderPass(router) { WebUIToast(message: "saved").onDismiss { me, _ in [me.remove()] } }
        let second = renderPass(router) { WebUIToast(message: "saved").onDismiss { me, _ in [me.remove()] } }

        let firstRoot = elementIDs(in: first).first ?? ""
        let secondRoot = elementIDs(in: second).first ?? ""
        #expect(!firstRoot.isEmpty, "emitted: \(first)")
        #expect(firstRoot == secondRoot, "a re-render re-mints the same structural id: \(firstRoot) vs \(secondRoot)")
    }

    @Test("two dismissibles in one pass are two identities")
    func twoDismissiblesTwoIdentities() {
        let html = renderPass(EventRouter()) {
            Div {
                WebUIToast(message: "one").onDismiss { me, _ in [me.remove()] }
                WebUIToast(message: "two").onDismiss { me, _ in [me.remove()] }
            }
        }
        let roots = elementIDs(in: html)
        #expect(roots.count == 2, "emitted: \(html)")
        #expect(Set(roots).count == 2, "the pass must not mint one id for both: \(roots)")
        #expect(roots.allSatisfy { $0.hasPrefix("i-") }, "emitted: \(html)")
    }

    @Test("a caller-named root still wins over the mint")
    func callerRootWins() {
        let html = renderPass(EventRouter()) {
            WebUIToast(message: "saved", id: "toast-1").onDismiss { me, _ in [me.remove()] }
        }
        #expect(html.contains("id=\"toast-1\""), "emitted: \(html)")
        #expect(elementIDs(in: html).allSatisfy { !$0.hasPrefix("i-") }, "a caller's readable id is kept verbatim, emitted: \(html)")
    }
}
