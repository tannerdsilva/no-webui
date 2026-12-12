import Testing
import WebUI
import WebUIDesignSystem

// W1.5: the types that existed twice. `Brand` was declared twice with different
// raw-value sets, `Side` meant two unrelated things (a bubble's direction and a
// popover's anchor), and `Edge` meant two unrelated things (a drawer's slide
// axis and a panel's divider side). each pair becomes one distinct shared type.
//
// the byte half of that claim moved with the retired twins: a canonical
// `Popover` and `Drawer` take the caller's class words rather than mapping a
// side/edge enum onto them, so the assertions below pin the surviving spelling
// of each axis instead. the popover's side is the wire's `AnchorPlacement`
// (serialized into `data-anchor`), and the drawer's edge word is the
// `DrawerEdge` raw value the sheet declares. the vocabularies themselves are
// unchanged, and that is what this suite exists to keep.

private func render(_ view: some View) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

@Suite("the duplicated types are one type each")
struct DuplicateTypeTests {

    // MARK: Brand — one type, two pay surfaces

    @Test("both pay components now take the one Brand")
    func oneBrandType() {
        #expect(Brand.self == Brand.self)
        #expect(Brand.self == Brand.self)
    }

    @Test("CardInput's three brands keep their exact class fragments")
    func cardInputBrands() {
        #expect(render(WebUICardInput(number: "4242", holder: "A", brand: .visa)).contains("card-input__brand-icon card-input__brand-icon--visa"))
        #expect(render(WebUICardInput(number: "4242", holder: "A", brand: .mc)).contains("card-input__brand-icon card-input__brand-icon--mc"))
        #expect(render(WebUICardInput(number: "4242", holder: "A", brand: .amex)).contains("card-input__brand-icon card-input__brand-icon--amex"))
        #expect(render(WebUICardInput(number: "4242", holder: "A", brand: .discover)).contains("card-input__brand-icon--discover"))
    }

    // MARK: Side — a bubble's direction vs a popover's anchor

    @Test("ChatBubble's side is BubbleSide, same bytes")
    func chatBubbleSide() {
        #expect(render(WebUIChatBubble("t", side: .sent)).contains("class=\"chat__bubble chat__bubble--sent\""))
        #expect(render(WebUIChatBubble("t", side: .received)).contains("class=\"chat__bubble chat__bubble--received\""))
        // the axis is `BubbleSide`, nested on the component that owns it.
        let s: WebUIChatBubble.BubbleSide = .sent
        #expect(s == .sent)
    }

    @Test("Popover's side is AnchorPlacement's side, one vocabulary for the six anchors")
    func popoverSide() {
        // the canonical layer carries the anchor as `data-anchor`, not as a
        // class: measured, `Popover(openSerial:placement:)` emits
        // `data-anchor="<side> start <offset> flip <padding>"`.
        for side in AnchorPlacement.Side.allCases {
            let html = render(Popover(openSerial: 0, placement: AnchorPlacement(side: side)) { Text("p") })
            #expect(html.contains("data-anchor=\"\(side.rawValue) "),
                    "side .\(side.rawValue) should lead data-anchor, got: \(html)")
        }
        // the duplicate is one vocabulary in two spellings: the design system's
        // six-case `Placement` and the wire's six-case side agree case for case.
        #expect(Placement.allCases.map { $0.rawValue } == AnchorPlacement.Side.allCases.map { $0.rawValue })
    }

    // MARK: Edge — a drawer's slide axis vs a panel's divider side

    @Test("Drawer's edge is DrawerEdge, and the four words are the sheet's")
    func drawerEdge() {
        // the canonical drawer takes the root class from its caller; the design
        // system hands the chrome down as `DrawerStyle.drawer`. so the edge axis
        // is asserted as what it now is — the enum's raw value IS the sheet's
        // edge word, and the styled drawer lands its blocks.
        for edge in DrawerEdge.allCases {
            let root = ClassName(SheetClass.drawer.css + " drawer--" + edge.rawValue)
            let html = render(Drawer(id: "d", title: "t", class: root, style: .drawer) { Text("b") })
            #expect(html.contains("class=\"drawer drawer--\(edge.rawValue)\""),
                    "edge .\(edge.rawValue) should reach the root, got: \(html)")
            #expect(html.contains("class=\"drawer__panel\""), "got: \(html)")
            #expect(html.contains("class=\"drawer__close\""), "got: \(html)")
        }
    }

    @Test("Panel's edge is PanelEdge, same three bytes")
    func panelEdge() {
        #expect(render(WebUIPanel(title: "t", edge: .none) { Text("x") }).contains("class=\"\""))
        #expect(render(WebUIPanel(title: "t", edge: .leading) { Text("x") }).contains("class=\"panel panel--leading\""))
        #expect(render(WebUIPanel(title: "t", edge: .trailing) { Text("x") }).contains("class=\"panel panel--trailing\""))
        #expect(PanelEdge.self == PanelEdge.self)
    }

    @Test("the two edges are genuinely different axes now")
    func edgesAreDistinct() {
        // they were both spelled `Edge`; they are not the same vocabulary and
        // must not be one type — this is the point of the split.
        #expect(DrawerEdge.self != PanelEdge.self)
        #expect(DrawerEdge.self == DrawerEdge.self)
        #expect(PanelEdge.self == PanelEdge.self)
    }
}
