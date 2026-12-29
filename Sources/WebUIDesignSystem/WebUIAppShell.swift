import WebUI

// MARK: - App Shell

/// the page-level landmark frame: a skip link, a banner header (brand plus an
/// optional primary navigation), a named `main` and an optional footer.
///
/// the shell emits the landmark tags by default so a page built inside it
/// needs no hand-written `header`/`nav`/`main`/`footer` markup:
///
/// - `<a class="skip-link" href="#main">` is the first focusable element in
///   the document; it is visually hidden until keyboard focus, and activating
///   it moves focus to the `main` element (`tabindex="-1"`). its text is
///   `RenderContext.currentStrings.skipToContent`.
/// - `<header class="app-shell__header">` carries the brand as a
///   `<span class="app-shell__brand">`, an optional `header` slot for anything
///   else the bar holds (a tagline, a theme toggle, a locale switch — rendered
///   right after the brand, before the nav), and — only when `navigation`
///   renders a non-empty node — `<nav class="app-shell__nav" aria-label="…">`
///   whose name is `RenderContext.currentStrings.primaryNavigation`.
/// - `<main id="main" class="app-shell__main" tabindex="-1">` wraps the
///   content; a visible `:focus-visible` ring is kept for the programmatic
///   focus the skip link gives it.
/// - `<footer class="app-shell__footer">` appears only when `footer` renders a
///   non-empty node.
///
/// the root is a `<div class="app-shell">` column filling the viewport
/// (`min-height: 100vh`). no javascript is involved.
public struct WebUIAppShell: View {

    /// where the sidebar rail sits in the DOM.
    ///
    /// `.sidebarFirst` is the 14.1 order (`<aside>` before `<main>`).
    /// `.contentFirst` emits `<main>` first and paints the rail on the left
    /// grid track through `.app-shell--content-first`: a keyboard tab order
    /// that reaches the page before walking a long rail.
    public enum SidebarOrder: Sendable, Equatable {
        case sidebarFirst
        case contentFirst
    }

    /// the product or site name shown at the start of the header.
    public let brand: String
    /// header content beside the brand (a tagline, a theme toggle, a locale
    /// switch); rendered inside `<header>` before the navigation.
    public let header: ViewNode
    /// the primary navigation nodes; empty means no `<nav>` landmark renders.
    public let navigation: ViewNode
    /// the footer nodes; empty means no `<footer>` landmark renders.
    public let footer: ViewNode
    /// the left rail nodes; empty keeps the bare shell layout (no body grid,
    /// no `<aside>`), non-empty places the rail beside `main`.
    public let sidebar: ViewNode
    /// whether `<main>` precedes `<aside>` inside the body grid.
    public let sidebarOrder: SidebarOrder
    /// the page body, wrapped in `<main id="main">`.
    public let content: ViewNode

    /// the journal's signature names `navigation` and `content`; `header`,
    /// `footer` and `sidebar` are defaulted ahead of `content` so the trailing
    /// closure stays the content and a two-argument call is unchanged.
    public init(
        _ brand: String,
        @ViewBuilder navigation: () -> ViewNode = { .empty },
        @ViewBuilder header: () -> ViewNode = { .empty },
        @ViewBuilder footer: () -> ViewNode = { .empty },
        @ViewBuilder sidebar: () -> ViewNode = { .empty },
        sidebarOrder: SidebarOrder = .sidebarFirst,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.brand = brand
        self.header = header()
        self.navigation = navigation()
        self.footer = footer()
        self.sidebar = sidebar()
        self.sidebarOrder = sidebarOrder
        self.content = content()
    }

    public var body: some View {
        let strings = RenderContext.currentStrings
        // `.app-shell--sidebar` and `.app-shell__sidebar` both flatten to
        // `appShellSidebar`; the modifier appears first in the sheet, so it
        // takes the unsuffixed identifier and the rail element gets the `2`.
        var rootAttributes: [ElementAttribute] = [.sheetClass(SheetClass.appShell)]
        if !sidebar.isEmpty {
            rootAttributes.append(.sheetClass(SheetClass.appShellSidebar))
            if sidebarOrder == .contentFirst {
                rootAttributes.append(.sheetClass(SheetClass.appShellContentFirst))
            }
        }
        return Element(.div, rootAttributes) {
            Element(.a, [.sheetClass(SheetClass.skipLink), .href("#main")]) {
                Text(strings.skipToContent)
            }
            Element(.header, [.sheetClass(SheetClass.appShellHeader)]) {
                Element(.span, [.sheetClass(SheetClass.appShellBrand)]) {
                    Text(brand)
                }
                if !header.isEmpty {
                    header
                }
                if !navigation.isEmpty {
                    Element(.nav, [.sheetClass(SheetClass.appShellNav), .aria([.label(strings.primaryNavigation)])]) {
                        navigation
                    }
                }
            }
            if sidebar.isEmpty {
                mainLandmark
            } else {
                Element(.div, [.sheetClass(SheetClass.appShellBody)]) {
                    if sidebarOrder == .contentFirst {
                        mainLandmark
                        sidebarRail
                    } else {
                        sidebarRail
                        mainLandmark
                    }
                }
            }
            if !footer.isEmpty {
                Element(.footer, [.sheetClass(SheetClass.appShellFooter)]) {
                    footer
                }
            }
        }
    }

    /// the rail landmark, shared by both sidebar orders.
    private var sidebarRail: Element {
        Element(.aside, [.sheetClass(SheetClass.appShellSidebar2), .aria([.label("Sidebar")])]) {
            sidebar
        }
    }

    /// the one `<main>` landmark, shared by the bare shell and the sidebar grid.
    private var mainLandmark: Element {
        // the typed anchor door spells `id="main"` verbatim (the string
        // `.id("main")` is the retired legacy door); the skip link's
        // `#main` fragment names it.
        Element(.main, [.anchor(AnchorTarget("main")), .sheetClass(SheetClass.appShellMain), .tabindex(-1)]) {
            content
        }
    }
}
