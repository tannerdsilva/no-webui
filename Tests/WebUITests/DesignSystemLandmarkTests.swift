import Testing
import WebUI
import WebUIDesignSystem

// S-B13: the shell/card landmarks.
//
// - `WebUIPanel` is a `<section>` named by its title through `aria-label`;
// - `WebUISidebar` is a `<nav>`;
// - a titled `WebUICard` is a `<section>`; an untitled card stays a `<div>`.

private func rendered(_ view: some View) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

@Suite("design system landmarks")
struct DesignSystemLandmarkTests {

    @Test("a panel is a labelled section")
    func panelIsALabelledSection() {
        let html = rendered(WebUIPanel(title: "Workspace", subtitle: "2", edge: .leading) { Text("body") })
        #expect(html.hasPrefix("<section class=\"panel panel--leading\" aria-label=\"Workspace\">"))
        #expect(html.hasSuffix("</section>"))
        // the title still renders in the header, and the body is intact
        #expect(html.contains("<div class=\"panel__title\">Workspace<span class=\"panel__subtitle\">2</span></div>"))
        #expect(html.contains("<div class=\"panel__body\">body</div>"))
        // a11y clean
        #expect(A11yAudit.audit(WebUIPanel(title: "Workspace") { Text("body") }).isEmpty)
    }

    @Test("an untitled panel adds no aria-label")
    func emptyTitleAddsNoLabel() {
        let html = rendered(WebUIPanel(title: "") { Text("body") })
        #expect(html.hasPrefix("<section class=\"panel panel--leading\">"))
        #expect(!html.contains("aria-label"))
    }

    @Test("a sidebar is a nav landmark with its classes and wiring intact")
    func sidebarIsANav() {
        let html = rendered(WebUISidebar<String>(
            items: [WebUISidebarItem(id: "inbox", label: "Inbox", icon: .inbox)],
            activeID: "inbox",
            id: "side",
            header: "Main",
            onSelect: { _ in .fragments([]) }
        ))
        #expect(html.hasPrefix("<nav class=\"sidebar\""))
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "side").value)\""))
        #expect(html.hasSuffix("</nav>"))
    }

    @Test("a titled card is a section and an untitled card stays a div")
    func titledCardIsASection() {
        let titled = rendered(WebUICard(title: "Deploys") { Text("body") })
        #expect(titled.hasPrefix("<section class=\"card card--elevated\" aria-label=\"Deploys\">"))
        #expect(titled.hasSuffix("</section>"))
        #expect(titled.contains("<div class=\"card__title\">Deploys</div>"))

        let untitled = rendered(WebUICard { Text("body") })
        #expect(untitled == "<div class=\"card card--elevated\"><div class=\"card__body\">body</div></div>")

        let emptyTitle = rendered(WebUICard(title: "") { Text("body") })
        #expect(emptyTitle.hasPrefix("<div class=\"card card--elevated\">"))

        let other = rendered(WebUICard(elevation: .outlined, eyebrow: "Uptime", title: "Health") { Text("ok") })
        #expect(other.hasPrefix("<section class=\"card card--outlined\" aria-label=\"Health\">"))
        #expect(other.contains("card__eyebrow"))
    }
}
