import WebUI

// MARK: - p7 long tail: carousel (t2) and menubar (t3)
//
// both are deliberately zero-js. the engine delivers only declared events, so a
// component that ships a client script would break the contract the rest of the
// design system holds; where a full-fidelity interaction needs javascript, the
// divergence is documented here and in Documentation/DESIGN_SYSTEM.md rather
// than paid for with a script.

/// A horizontally scrollable slide track built on css scroll-snap.
///
/// the track is focusable, so arrow keys scroll it natively; the dots are
/// anchors into the slides, which means they *navigate* but cannot reflect the
/// current slide without javascript (the documented divergence).
public struct WebUICarousel: View {

    public let id: String
    /// accessible name for the scroll region
    public let label: String
    /// one entry per slide, in order.
    ///
    /// the 11.0 spelling is a node list: a slide is materialized where the
    /// caller builds it, so the track appends nodes instead of re-bridging
    /// erased views on every render.
    public let slides: [ViewNode]
    public let showsDots: Bool

    public init(id: String, label: String, showsDots: Bool = true, slides: [ViewNode]) {
        self.id = id
        self.label = label
        self.showsDots = showsDots
        self.slides = slides
    }

    /// the compatibility door for a caller that still holds erased views.
    ///
    /// each slide becomes the node it would have bridged to, which renders the
    /// same bytes; the `[ViewNode]` door above is the 11.0 spelling.
    public init(id: String, label: String, showsDots: Bool = true, slides: [any View]) {
        self.init(id: id, label: label, showsDots: showsDots, slides: slides.map { $0.viewNode })
    }

    public var body: some View {
        let identity = DataIdentity(id, domain: "carousel")
        let slideTokens = slides.indices.map { identity.token.child("carousel.slide").child($0) }
        let track: [ElementAttribute] = [
            .sheetClass(SheetClass.carouselTrack),
            .tabindex(0),
            .role(.group),
            .aria([.label(label)]),
        ]
        var slideNodes: [ViewNode] = []
        for (i, slide) in slides.enumerated() {
            slideNodes.append(Element(.div, [.sheetClass(SheetClass.carouselSlide), .idToken(slideTokens[i])]) {
                slide
            }.viewNode)
        }
        var dotNodes: [ViewNode] = []
        if showsDots && slides.count > 1 {
            for i in slides.indices {
                dotNodes.append(Element(.a, [
                    .sheetClass(SheetClass.carouselDot),
                    .href("#" + slideTokens[i].domID),
                    .aria([.label(RenderContext.currentStrings.slide(i + 1))]),
                ]) { EmptyView() }.viewNode)
            }
        }
        return Element(.div, [.sheetClass(SheetClass.carousel), .id(id)]) {
            Element(.div, track) {
                .group(slideNodes)
            }
            if showsDots && slides.count > 1 {
                Element(.div, [.sheetClass(SheetClass.carouselDots)]) {
                    .group(dotNodes)
                }
            }
        }
    }
}

/// A horizontal menu bar whose panels open on hover or keyboard focus.
///
/// panel visibility is `:hover` + `:focus-within`, so the bar is reachable by
/// tabbing onto a trigger and needs no javascript. escape-to-close and
/// click-to-toggle are the divergences: both need a keydown/click channel the
/// engine does not provide for non-routed chrome.
public struct WebUIMenubar: View {

    /// one entry inside a panel: a navigation link, or a plain row when `href`
    /// is nil (application menus carry handlers instead, wired by the caller).
    public struct Entry: Sendable {
        public let label: String
        public let href: String?

        public init(_ label: String, href: String? = nil) {
            self.label = label
            self.href = href
        }
    }

    /// one top-level item: a trigger plus its panel entries.
    public struct Item: Sendable {
        public let label: String
        public let entries: [Entry]

        public init(_ label: String, entries: [Entry]) {
            self.label = label
            self.entries = entries
        }
    }

    public let items: [Item]
    public let id: String?

    public init(items: [Item], id: String? = nil) {
        self.items = items
        self.id = id
    }

    public var body: some View {
        let identity = DataIdentity(id, domain: "menubar")
        var root: [ElementAttribute] = [.sheetClass(SheetClass.menubar)]
        if let id, !id.isEmpty {
            root.append(.id(id))
        } else {
            root.append(.idToken(identity.token))
        }
        root.append(.aria([.label(RenderContext.currentStrings.mainNavigation)]))
        var itemNodes: [ViewNode] = []
        for (i, item) in items.enumerated() {
            let panelToken = identity.token.child("menubar.panel").child(i)
            let trigger: [ElementAttribute] = [
                .type("button"),
                .sheetClass(SheetClass.menubarTrigger),
                .aria([
                    .hasPopup(.yes),
                    .expanded(.no),
                    .controlsToken(panelToken),
                ]),
            ]
            let panel: [ElementAttribute] = [
                .sheetClass(SheetClass.menubarPanel),
                .idToken(panelToken),
                .role(.menu),
            ]
            var entryNodes: [ViewNode] = []
            for entry in item.entries {
                if let href = entry.href {
                    entryNodes.append(Element(.a, [
                        .sheetClass(SheetClass.menubarLink),
                        .role(.menuitem),
                        .href(href),
                    ]) { Text(entry.label) }.viewNode)
                } else {
                    entryNodes.append(Element(.span, [
                        .sheetClass(SheetClass.menubarLink),
                        .role(.menuitem),
                    ]) { Text(entry.label) }.viewNode)
                }
            }
            itemNodes.append(Element(.div, [.sheetClass(SheetClass.menubarItem)]) {
                Element(.button, trigger) { Text(item.label) }
                Element(.div, panel) { .group(entryNodes) }
            }.viewNode)
        }
        return Element(.nav, root) {
            .group(itemNodes)
        }
    }
}