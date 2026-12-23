import Foundation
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
        #expect(html == "<div popover data-anchor=\"bottom start 4 flip 8\">body</div>", "the placed bytes moved: \(html)")
    }

    @Test("a placed open popover keeps the server-open marker, placement in order")
    func popoverPlacementOpen() {
        let html = Popover(openSerial: 1, placement: AnchorPlacement()) { Text("body") }.markup.html
        #expect(html == "<div popover data-popover data-anchor=\"bottom start 4 flip 8\">body</div>",
                "the placed open bytes moved: \(html)")
    }

    @Test("an explicit anchor id names the element the placement resolves against")
    func popoverAnchorID() {
        let placement = AnchorPlacement(side: .top, align: .center, offset: 6,
                                        flip: false, collisionPadding: 12)
        let html = Popover(id: "tip", openSerial: 1, placement: placement, anchorID: "trig") {
            Text("body")
        }.markup.html
        #expect(html == "<div id=\"tip\" popover data-popover data-anchor=\"top center 6 none 12\" data-anchor-to=\"trig\">body</div>",
                "the anchored bytes moved: \(html)")
    }

    @Test("a nil placement keeps the pre-anchor popover bytes")
    func popoverDefaultBytes() {
        #expect(Popover(openSerial: nil) { Text("body") }.markup.html == "<div popover>body</div>")
        #expect(Popover(openSerial: 1) { Text("body") }.markup.html == "<div popover data-popover>body</div>")
    }

    // MARK: - dropdown

    @Test("a placed dropdown is a native popover: trigger invokes, panel carries the placement")
    func dropdownPlacement() {
        let html = WebUIDropdown("Options", id: "dd", placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" id=\"dd\" popovertarget=\"dd-panel\" aria-haspopup=\"menu\" aria-controls=\"dd-panel\" aria-expanded=\"false\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\" id=\"dd-panel\" popover data-anchor=\"bottom start 4 flip 8\">x</div></div>",
                "the placed dropdown bytes moved: \(html)")
    }

    @Test("a placed dropdown without an id falls back to the shared panel id")
    func dropdownPlacementWithoutID() {
        let html = WebUIDropdown("Options", placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" popovertarget=\"webui-dropdown-panel\" aria-haspopup=\"menu\" aria-controls=\"webui-dropdown-panel\" aria-expanded=\"false\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\" id=\"webui-dropdown-panel\" popover data-anchor=\"bottom start 4 flip 8\">x</div></div>",
                "the id-less placement bytes moved: \(html)")
    }

    @Test("a placed dropdown keeps the server render's open state as the popover marker")
    func dropdownPlacementOpen() {
        let html = WebUIDropdown("Options", id: "dd", isOpen: true, placement: AnchorPlacement()) { Text("x") }.markup.html
        #expect(html.hasPrefix("<div class=\"dropdown dropdown--open\">"))
        #expect(html.contains("popovertarget=\"dd-panel\""))
        #expect(html.contains("aria-expanded=\"true\""))
        #expect(html.contains("id=\"dd-panel\" popover data-popover data-anchor=\"bottom start 4 flip 8\""),
                "the server-open placed panel lost its popover marker: \(html)")
    }

    @Test("a placed caller trigger is still emitted verbatim; the panel carries the anchor")
    func dropdownCallerTriggerPlacement() {
        let caller = "<button class=\"button button--ghost\" id=\"acct\" data-component-id=\"\(ComponentID(seed: "acct").value)\" data-event=\"click\" type=\"button\"><span class=\"button__label\">tanner</span></button>"
        let html = WebUIDropdown(id: "acct", placement: AnchorPlacement(),
                                 trigger: { CallerTrigger(html: caller) },
                                 panel: { Text("Sign out") }).markup.html
        #expect(html.contains(caller), "the caller's trigger must survive byte for byte: \(html)")
        #expect(html.contains("<div class=\"dropdown__panel\" id=\"acct-panel\" popover data-anchor=\"bottom start 4 flip 8\">"))
        #expect(html.components(separatedBy: "<button").count - 1 == 1, "no wrapper button may appear")
        #expect(!html.contains("data-overlay-trigger"), "this form injects nothing into the trigger")
        #expect(!html.contains("data-overlay-open-class"))
    }

    @Test("a nil placement keeps the server-wired dropdown bytes")
    func dropdownDefaultBytes() {
        let html = WebUIDropdown("Options", id: "dd") { Text("x") }.markup.html
        #expect(html == "<div class=\"dropdown\"><button class=\"dropdown__trigger\" id=\"dd\">Options<span class=\"dropdown__chevron\">▾</span></button><div class=\"dropdown__panel\">x</div></div>")
    }

    // MARK: - cascading menu (retired: the wasm submenu door owns it, WA-17/WA-18)

    @Test("a nested submenu item renders no panel: the row is plain and the tree stays out")
    func menuCascade() {
        let html = Menu(items: [
            MenuItem<String>("File", submenuItems: [
                MenuItem<String>("New"),
                MenuItem<String>("Open"),
            ]),
        ], id: "m", panel: true, style: .menu).markup.html
        #expect(html == "<div class=\"menu menu__panel\" id=\"m\" role=\"menu\"><button class=\"menu__item\" type=\"button\" id=\"m-item-0\" role=\"menuitem\"><span class=\"menu__label\">File</span></button></div>",
                "the fail-closed submenu bytes moved: \(html)")
        #expect(!html.contains("menu--submenu"), "the nested panel is still in the tree")
        #expect(!html.contains("data-anchor"), "the retired cascade anchor is back")
        #expect(!html.contains("aria-haspopup"), "the row still declares a popup it cannot open")
    }

    @Test("a nested submenu drops its whole tree: no nested ids, no nested rows")
    func menuNestedCascade() {
        let html = Menu(items: [
            MenuItem<String>("More", submenuItems: [
                MenuItem<String>("Deep", submenuItems: [MenuItem<String>("Leaf")]),
            ]),
        ], id: "m", style: .menu).markup.html
        #expect(html == "<div class=\"menu\" id=\"m\" role=\"menu\"><button class=\"menu__item\" type=\"button\" id=\"m-item-0\" role=\"menuitem\"><span class=\"menu__label\">More</span></button></div>",
                "the nested tree leaked into the markup: \(html)")
        #expect(!html.contains("m-sub-0"), "a nested id shipped")
        #expect(!html.contains("Leaf"), "a nested row shipped")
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

    @Test("a placed context menu is one cursor-anchored element; the cursor marker retired")
    func contextMenuCursor() {
        let html = Menu(items: [MenuItem<String>("Copy")], id: "ctx",
                        placement: AnchorPlacement(offset: 2), cursor: true,
                        extraClass: ClassName("context-menu"), style: .menu).markup.html
        #expect(html == "<div class=\"menu context-menu\" id=\"ctx\" role=\"menu\" data-anchor=\"bottom start 2 flip 8\"><button class=\"menu__item\" type=\"button\" id=\"ctx-item-0\" role=\"menuitem\"><span class=\"menu__label\">Copy</span></button></div>",
                "the cursor bytes moved: \(html)")
        #expect(!html.contains("data-anchor-cursor"), "the retired cursor marker is back")
    }

    @Test("a nil placement keeps the static context-menu bytes")
    func contextMenuDefaultBytes() {
        let html = EmptyView().contextMenu {
            Menu(items: [MenuItem<String>("Open")], style: .menu)
        }.markup.html
        #expect(html == "<div class=\"context-menu\"><div class=\"menu\" role=\"menu\"><button class=\"menu__item\" type=\"button\" role=\"menuitem\"><span class=\"menu__label\">Open</span></button></div></div>",
                "the static context-menu bytes moved: \(html)")
    }

    // MARK: - the native css hooks (WA-12)

    /// the sheet with every whitespace run collapsed to one space, so a rule
    /// asserted as one string still reads as css (selectors and values keep
    /// their inner spaces).
    private func collapsedSheet() throws -> String {
        let sheet = try String(
            contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
            encoding: .utf8
        )
        return sheet.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test("the sheet carries the @supports-gated anchor hook block the placement vocabulary keys on")
    func sheetCarriesTheAnchorBaseRules() throws {
        let sheet = try collapsedSheet()
        #expect(sheet.contains("@supports (anchor-name: --webui-anchor) {"),
                "the anchor rules left @supports (anchor-name: --webui-anchor)")
        // the css branch's panel: fixed, inset auto, zero margin, the shared
        // anchor name and the flip fallback chain.
        #expect(sheet.contains("[data-webui-anchor-mode=\"css\"][data-anchor] { position: fixed; inset: auto; margin: 0; position-anchor: --webui-anchor; position-try-fallbacks: flip-block, flip-inline, flip-block flip-inline; }"),
                "the [data-anchor] anchor base rule moved")
        #expect(sheet.contains("[data-webui-anchor-mode=\"css\"][data-anchor*=\" none \"] { position-try-fallbacks: none; }"),
                "the flip:none try-fallbacks rule is missing")
        // declarative naming for a layer whose anchor is its invoking trigger,
        // scoped to the layer's parent. the retired data-overlay-trigger selector
        // is gone: the native `popovertarget` invoker is the one anchor carrier.
        #expect(sheet.contains("html[data-webui-anchor-mode=\"css\"] [popovertarget] { anchor-name: --webui-anchor; }"),
                "the declarative anchor-name rule is missing")
        #expect(!sheet.contains("[data-overlay-trigger]"),
                "the retired overlay-trigger selector is still in the sheet")
        #expect(sheet.contains("html[data-webui-anchor-mode=\"css\"] :has(> [data-anchor]) { anchor-scope: --webui-anchor; }"),
                "the anchor-scope rule is missing")
    }

    @Test("every AnchorPlacement side and align has a position-area rule")
    func sheetCarriesEveryPositionArea() throws {
        let sheet = try collapsedSheet()
        let sides: [(AnchorPlacement.Side, String, String, String)] = [
            (.top, "top", "span-right", "span-left"),
            (.bottom, "bottom", "span-right", "span-left"),
            (.left, "left", "span-bottom", "span-top"),
            (.right, "right", "span-bottom", "span-top"),
            (.leading, "left", "span-bottom", "span-top"),
            (.trailing, "right", "span-bottom", "span-top"),
        ]
        for (side, physical, startSpan, endSpan) in sides {
            let prefix = "[data-webui-anchor-mode=\"css\"][data-anchor^=\"\(side.rawValue) "
            #expect(sheet.contains("\(prefix)start\"] { position-area: \(physical) \(startSpan); }"),
                    "missing position-area for \(side.rawValue) start")
            #expect(sheet.contains("\(prefix)center\"] { position-area: \(physical); }"),
                    "missing position-area for \(side.rawValue) center")
            #expect(sheet.contains("\(prefix)end\"] { position-area: \(physical) \(endSpan); }"),
                    "missing position-area for \(side.rawValue) end")
        }
        // leading/trailing resolve under :dir(rtl).
        #expect(sheet.contains("[data-webui-anchor-mode=\"css\"][data-anchor^=\"leading start\"]:dir(rtl) { position-area: right span-bottom; }"),
                "the rtl override for leading start is missing")
        #expect(sheet.contains("[data-webui-anchor-mode=\"css\"][data-anchor^=\"trailing end\"]:dir(rtl) { position-area: left span-top; }"),
                "the rtl override for trailing end is missing")
        // the declared offset token drives the gap.
        for rule in ["[data-webui-anchor-mode=\"css\"][data-anchor^=\"bottom\"] { margin-block-start: var(--webui-anchor-gap, 4px); }",
                     "[data-webui-anchor-mode=\"css\"][data-anchor^=\"top\"] { margin-block-end: var(--webui-anchor-gap, 4px); }",
                     "[data-webui-anchor-mode=\"css\"][data-anchor^=\"right\"] { margin-inline-start: var(--webui-anchor-gap, 4px); }",
                     "[data-webui-anchor-mode=\"css\"][data-anchor^=\"left\"] { margin-inline-end: var(--webui-anchor-gap, 4px); }",
                     "[data-webui-anchor-mode=\"css\"][data-anchor^=\"leading\"] { margin-inline-end: var(--webui-anchor-gap, 4px); }",
                     "[data-webui-anchor-mode=\"css\"][data-anchor^=\"trailing\"] { margin-inline-start: var(--webui-anchor-gap, 4px); }"] {
            #expect(sheet.contains(rule), "missing gap rule \(rule)")
        }
    }
}
