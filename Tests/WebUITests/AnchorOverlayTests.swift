import Testing
import WebUI
import WebUIDesignSystem

// the declared half of D3: `AnchorPlacement` is the value the swift side
// declares and the engine resolves. these tests pin the declaration's bytes and
// the overlay wiring each component emits when it opts in. the resolver itself
// is javascript — `designer/overlay-positioning-probe.mjs` is its gate.
//
// the opt-in rule matters: every component's default bytes stay exactly what
// they shipped before the anchor engine, so a page that does not declare a
// placement cannot drift. the placement cases are whole documents for the same
// reason the parity suites are: a reordered attribute is a failure, not a
// detail.

private struct CallerTrigger: View {
    let html: String
    func render(into buffer: inout HTMLBuffer) { buffer.append(html) }
}

@Suite("anchor overlays")
struct AnchorOverlayTests {

    // MARK: - the declared value

    @Test("the default placement serializes side, align, offset, flip and padding")
    func placementDefault() {
        let placement = AnchorPlacement()
        #expect(placement.serialized == "bottom start 4 flip 8")
        #expect(AnchorPlacementAttribute(placement: placement).value == "bottom start 4 flip 8")
        #expect(AnchorPlacementAttribute.name == "data-anchor")
    }

    @Test("a declared placement keeps every field in the one string")
    func placementDeclared() {
        let placement = AnchorPlacement(side: .leading, align: .center, offset: 12,
                                        flip: false, collisionPadding: 20)
        #expect(placement.serialized == "leading center 12 none 20")
        #expect(AnchorPlacement(side: .trailing, align: .end).serialized == "trailing end 4 flip 8")
        #expect(AnchorPlacement(side: .top, align: .start, offset: 0).serialized == "top start 0 flip 8")
    }

    @Test("the placement is a typed behavior: data-anchor lands on the element")
    func placementBehavior() {
        let html = Text("x").behavior(AnchorPlacement(side: .right, align: .end, offset: 6)).markup.html
        #expect(html == "<span data-anchor=\"right end 6 flip 8\">x</span>", "the behavior bytes moved: \(html)")
    }

    @Test("the three overlay entry points emit their typed attributes")
    func overlayEntryPoints() {
        #expect(OverlayTrigger(panelID: "p").serializedAttribute == " data-overlay-trigger=\"p\"")
        #expect(OverlayHover(panelID: "p").serializedAttribute == " data-overlay-hover=\"p\"")
        #expect(OverlayContext(panelID: "p").serializedAttribute == " data-overlay-context=\"p\"")
        #expect(OverlayTriggerAttribute.name == "data-overlay-trigger")
        #expect(OverlayHoverAttribute.name == "data-overlay-hover")
        #expect(OverlayContextAttribute.name == "data-overlay-context")
    }

    // MARK: - popover layer

    @Test("a placed closed popover declares the placement and nothing else")
    func popoverPlacementClosed() {
        let html = Popover(openSerial: nil, placement: AnchorPlacement()) { Text("body") }.markup.html
        #expect(html == "<div data-anchor=\"bottom start 4 flip 8\">body</div>", "the placed bytes moved: \(html)")
    }

    @Test("a placed open popover keeps serial, placement and dismiss in order")
    func popoverPlacementOpen() {
        let html = Popover(openSerial: 1, placement: AnchorPlacement()) { Text("body") }.markup.html
        #expect(html == "<div data-open=\"1\" data-anchor=\"bottom start 4 flip 8\" data-dismiss>body</div>",
                "the placed open bytes moved: \(html)")
    }

    @Test("an explicit anchor id names the element the placement resolves against")
    func popoverAnchorID() {
        let placement = AnchorPlacement(side: .top, align: .center, offset: 6,
                                        flip: false, collisionPadding: 12)
        let html = Popover(id: "tip", openSerial: 1, placement: placement, anchorID: "trig") {
            Text("body")
        }.markup.html
        #expect(html == "<div id=\"tip\" data-open=\"1\" data-anchor=\"top center 6 none 12\" data-anchor-to=\"trig\" data-dismiss>body</div>",
                "the anchored bytes moved: \(html)")
    }

    @Test("a nil placement keeps the pre-anchor popover bytes")
    func popoverDefaultBytes() {
        #expect(Popover(openSerial: nil) { Text("body") }.markup.html == "<div>body</div>")
        #expect(Popover(openSerial: 1) { Text("body") }.markup.html == "<div data-open=\"1\" data-dismiss>body</div>")
    }

    // MARK: - dropdown

    @Test("a placed dropdown is a client toggle: trigger aria + panel anchor")
    func dropdownPlacement() {
        let html = WebUIDropdown("Options", id: "dd", placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" id=\"dd\" data-overlay-trigger=\"dd-panel\" aria-haspopup=\"menu\" aria-controls=\"dd-panel\" aria-expanded=\"false\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\" id=\"dd-panel\" data-anchor=\"bottom start 4 flip 8\" data-overlay-open-class=\"dropdown--open\">x</div></div>",
                "the placed dropdown bytes moved: \(html)")
    }

    @Test("a placed dropdown without an id resolves its panel by adjacency")
    func dropdownPlacementWithoutID() {
        let html = WebUIDropdown("Options", placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" data-overlay-trigger=\"\" aria-haspopup=\"menu\" aria-expanded=\"false\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\" data-anchor=\"bottom start 4 flip 8\" data-overlay-open-class=\"dropdown--open\">x</div></div>",
                "the id-less placement bytes moved: \(html)")
    }

    @Test("a placed dropdown keeps the server render's open state")
    func dropdownPlacementOpen() {
        let html = WebUIDropdown("Options", id: "dd", isOpen: true, placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html.hasPrefix("<div class=\"dropdown dropdown--open\">"))
        #expect(html.contains("aria-expanded=\"true\""))
        #expect(html.contains("id=\"dd-panel\" data-anchor=\"bottom start 4 flip 8\""))
    }

    @Test("a placed caller trigger is still emitted verbatim; the panel carries the anchor")
    func dropdownCallerTriggerPlacement() {
        let caller = "<button class=\"button button--ghost\" id=\"acct\" data-component-id=\"\(ComponentID(seed: "acct").value)\" data-event=\"click\" type=\"button\"><span class=\"button__label\">tanner</span></button>"
        let html = WebUIDropdown(id: "acct", placement: AnchorPlacement(),
                                 trigger: { CallerTrigger(html: caller) },
                                 panel: { Text("Sign out") }).markup.html
        #expect(html.contains(caller), "the caller's trigger must survive byte for byte: \(html)")
        #expect(html.contains("<div class=\"dropdown__panel\" id=\"acct-panel\" data-anchor=\"bottom start 4 flip 8\" data-overlay-open-class=\"dropdown--open\">"))
        #expect(html.components(separatedBy: "<button").count - 1 == 1, "no wrapper button may appear")
        #expect(!html.contains("data-overlay-trigger"), "this form injects nothing into the trigger")
    }

    @Test("a nil placement keeps the server-wired dropdown bytes")
    func dropdownDefaultBytes() {
        let html = WebUIDropdown("Options", id: "dd") { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" id=\"dd\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\">x</div></div>")
    }

    // MARK: - cascading menu

    @Test("a submenu item renders its nested panel as the next sibling")
    func menuCascade() {
        let html = Menu(items: [
            MenuItem<String>("File", submenuItems: [
                MenuItem<String>("New"),
                MenuItem<String>("Open"),
            ]),
        ], id: "m", panel: true, style: .menu).markup.html
        #expect(html == "<div class=\"menu menu__panel\" id=\"m\" role=\"menu\"><button class=\"menu__item menu__item--has-sub\" type=\"button\" id=\"m-item-0\" role=\"menuitem\" aria-haspopup=\"menu\" aria-expanded=\"false\"><span class=\"menu__label\">File</span></button><div class=\"menu menu__panel menu--submenu\" id=\"m-sub-0\" role=\"menu\" data-submenu-for=\"m-item-0\" data-anchor=\"right start 0 flip 8\"><button class=\"menu__item\" type=\"button\" id=\"m-sub-0-item-0\" role=\"menuitem\"><span class=\"menu__label\">New</span></button><button class=\"menu__item\" type=\"button\" id=\"m-sub-0-item-1\" role=\"menuitem\"><span class=\"menu__label\">Open</span></button></div></div>",
                "the cascade bytes moved: \(html)")
    }

    @Test("a nested submenu recurses with its own prefix")
    func menuNestedCascade() {
        let html = Menu(items: [
            MenuItem<String>("More", submenuItems: [
                MenuItem<String>("Deep", submenuItems: [MenuItem<String>("Leaf")]),
            ]),
        ], id: "m", style: .menu).markup.html
        #expect(html.contains("id=\"m-sub-0\""))
        #expect(html.contains("id=\"m-sub-0-item-0\" role=\"menuitem\" aria-haspopup=\"menu\" aria-expanded=\"false\""))
        #expect(html.contains("id=\"m-sub-0-sub-0\" role=\"menu\" data-submenu-for=\"m-sub-0-item-0\""))
        #expect(html.contains("id=\"m-sub-0-sub-0-item-0\" role=\"menuitem\""))
    }

    @Test("a chevron-only submenu flag keeps the pre-cascade bytes")
    func menuChevronOnlyBytes() {
        let html = Menu(items: [MenuItem<String>("Two", submenu: true)], style: .menu).markup.html
        #expect(html == "<div class=\"menu\" role=\"menu\"><button class=\"menu__item menu__item--has-sub\" type=\"button\" role=\"menuitem\"><span class=\"menu__label\">Two</span></button></div>")
        #expect(!html.contains("aria-haspopup"), "the flag alone must not declare a popup")
    }

    @Test("a placed menu root carries the declared anchor")
    func menuPlacement() {
        let html = Menu(items: [MenuItem<String>("A")], id: "pm",
                        placement: AnchorPlacement(side: .right, align: .end, offset: 2,
                                                   flip: false, collisionPadding: 16),
                        style: .menu).markup.html
        #expect(html == "<div class=\"menu\" id=\"pm\" role=\"menu\" data-anchor=\"right end 2 none 16\"><button class=\"menu__item\" type=\"button\" id=\"pm-item-0\" role=\"menuitem\"><span class=\"menu__label\">A</span></button></div>",
                "the placed menu bytes moved: \(html)")
    }

    // MARK: - context menu

    @Test("a placed context menu is one cursor-anchored element")
    func contextMenuCursor() {
        let html = Menu(items: [MenuItem<String>("Copy")], id: "ctx",
                        placement: AnchorPlacement(offset: 2), cursor: true,
                        extraClass: ClassName("context-menu"), style: .menu).markup.html
        #expect(html == "<div class=\"menu context-menu\" id=\"ctx\" role=\"menu\" data-anchor=\"bottom start 2 flip 8\" data-anchor-cursor=\"\"><button class=\"menu__item\" type=\"button\" id=\"ctx-item-0\" role=\"menuitem\"><span class=\"menu__label\">Copy</span></button></div>",
                "the cursor bytes moved: \(html)")
    }

    @Test("a nil placement keeps the static context-menu bytes")
    func contextMenuDefaultBytes() {
        let html = EmptyView().contextMenu {
            Menu(items: [MenuItem<String>("Open")], style: .menu)
        }.markup.html
        #expect(html == "<div class=\"context-menu\"><div class=\"menu\" role=\"menu\"><button class=\"menu__item\" type=\"button\" role=\"menuitem\"><span class=\"menu__label\">Open</span></button></div></div>",
                "the static context-menu bytes moved: \(html)")
    }
}
