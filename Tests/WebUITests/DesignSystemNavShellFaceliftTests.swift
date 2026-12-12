import Testing
import WebUI
import WebUIDesignSystem

// MARK: - F4d facelift pins
//
// one byte-exact pin per component in the five F4d files: nav, overlay, shell,
// split view and virtual list. the conversions moved every renderer onto
// `View.body` built from arena nodes, so the only thing that can prove the
// facelift did not move the served bytes is the served bytes themselves —
// every expectation below is the renderer's output captured before the
// conversion. two extra pins cover the virtual list's inline geometry (it
// carries no class names) and the split view's desktop attributes (the
// Phase-1 pane contract the engine's binder reads).

private func tapHandler(_ event: EventData) async -> [FragmentUpdate] { [] }

/// the dock-rail and tab-strip fixtures: both components take the caller's
/// item type, so each pin declares the vocabulary it renders.
private enum FaceliftDockApp: String, Hashable, Sendable {
    case a
    case b
}

private enum FaceliftTab: String, Hashable, Sendable {
    case a
    case b
}

private func selectHandler(_ ref: ElementRef, _ id: FaceliftTab) async -> [FragmentUpdate] { [] }

/// the structural token of slot `index` in a dock rail or tab strip seeded by `root`.
private func slotToken(_ root: String, _ section: StaticString, _ index: Int) -> String {
    MintedDOMTarget(root).token.child(section).child(index).domID
}

private let menuItems: [WebUIMenu<String>.Item] = [
    .init("Cut", shortcut: "Cmd X", icon: .x, disabled: false, avatar: "AB", hint: "hint", active: true),
    .init("Div", dividerBefore: true, section: "More"),
    .init("Open", submenu: true),
    .init("Sub", submenuItems: [.init("Inner", icon: .settings, disabled: true)]),
    .init("Danger", disabled: true, danger: true),
]

@Test func navbarRendersExactBytes() {
    let html = WebUINavbar(
        brand: "Acme",
        links: [WebUINavbar.Link("A", href: "/a", active: true), WebUINavbar.Link("B", href: "/b")],
        sticky: true,
        search: WebUINavbar.Search(placeholder: "Find", shortcut: "Ctrl K", id: "ns"),
        mobileMenu: true,
        mobileMenuLabel: "Menu",
        id: "nav",
        onNavigate: tapHandler,
        actions: { Button("Go") }
    ).markup.html
    #expect(html == ##"""
    <nav class="navbar navbar--sticky" data-component-id="nav" data-event="click"><a class="navbar__brand" href="/"><span class="navbar__brand-mark"></span>Acme</a><label class="navbar__search" role="search"><input type="search" id="ns" placeholder="Find" aria-label="Find"><kbd>Ctrl K</kbd></label><div class="navbar__links"><a class="navbar__link navbar__link--active" id="nav-link-0" href="/a">A</a><a class="navbar__link" id="nav-link-1" href="/b">B</a></div><div class="navbar__actions"><button type="submit">Go</button></div><button class="navbar__hamburger" type="button" aria-label="Menu"><span></span><span></span><span></span></button></nav>
    """##)
}
@Test func bottomNavRendersExactBytes() {
    let html = WebUIBottomNav(
        items: [.init("Home", icon: .settings, badge: "3", active: true), .init("Other", icon: .x)],
        id: "bn", onSelect: tapHandler
    ).markup.html
    #expect(html == ##"""
    <nav class="bottom-nav" data-component-id="bn" data-event="click" aria-label="Primary"><a class="bottom-nav__item bottom-nav__item--active" id="bn-item-0" href="#"><span class="bottom-nav__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="bottom-nav__badge">3</span><span class="bottom-nav__label">Home</span></a><a class="bottom-nav__item" id="bn-item-1" href="#"><span class="bottom-nav__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="bottom-nav__label">Other</span></a></nav>
    """##)
}
@Test func fabRendersExactBytes() {
    let html = WebUIFab("New", icon: .x, tone: .danger, size: .lg, extended: true, id: "fab", onTap: tapHandler).markup.html
    #expect(html == ##"""
    <button class="fab fab--danger fab--lg fab--extended" id="fab" data-component-id="fab" data-event="click" aria-label="New"><span class="fab__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="fab__label">New</span></button>
    """##)
}
@Test func wizardRendersExactBytes() {
    let html = WebUIWizard(steps: [
        .init("One", desc: "first", status: .done),
        .init("Two", status: .current),
        .init("Three", desc: "bad", status: .error),
        .init("Four", status: .completed),
    ], vertical: true).markup.html
    #expect(html == ##"""
    <ol class="wizard wizard--vertical"><li class="wizard__step wizard__step--done"><span class="wizard__dot"></span><span class="wizard__label">One</span><span class="wizard__desc">first</span></li><li class="wizard__step wizard__step--current"><span class="wizard__dot"></span><span class="wizard__label">Two</span></li><li class="wizard__step wizard__step--error"><span class="wizard__dot"></span><span class="wizard__label">Three</span><span class="wizard__desc">bad</span></li><li class="wizard__step wizard__step--completed"><span class="wizard__dot"></span><span class="wizard__label">Four</span></li></ol>
    """##)
}
@Test func transferRendersExactBytes() {
    let html = WebUITransfer(title: "Pick", options: [
        .init("a", selected: true), .init("b", moved: true), .init("c"),
    ], searchPlaceholder: "filter here").markup.html
    #expect(html == ##"""
    <div class="transfer"><div class="transfer__head"><span class="transfer__title">Pick</span><span class="transfer__count">3</span></div><div class="transfer__search"><input type="search" placeholder="filter here"></div><div class="transfer__list"><div class="transfer__item transfer__item--selected"><span class="transfer__row-label">a</span></div><div class="transfer__item transfer__row--moved"><span class="transfer__row-label">b</span><button class="transfer__remove" aria-label="Remove">×</button></div><div class="transfer__item"><span class="transfer__row-label">c</span></div></div><div class="transfer__controls"><button class="transfer__btn" aria-label="Add">→</button><button class="transfer__btn" aria-label="Remove">←</button></div></div>
    """##)
}
@Test func buttonGroupRendersExactBytes() {
    let html = WebUIButtonGroup(content: { Button("A"); Button("B") }).markup.html
    #expect(html == ##"""
    <div class="button-group" role="group"><button type="submit">A</button><button type="submit">B</button></div>
    """##)
}
@Test func splitButtonRendersExactBytes() {
    let html = WebUISplitButton("Save", caret: true, id: "sb", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <div class="split-button" data-component-id="sb" data-event="click"><button class="button button--primary" id="sb-main">Save</button><button class="button button--primary button--caret" id="sb-caret" aria-label="Options">▾</button></div>
    """##)
}
@Test func tocRendersExactBytes() {
    let html = WebUIToc(entries: [
        .init("Intro", href: "#intro"),
        .init("Sub", href: "#sub", depth: 1, active: true),
        .init("Deep", href: "#deep", depth: 2),
    ]).markup.html
    #expect(html == ##"""
    <nav class="toc-rail" aria-label="Table of contents"><div class="toc-rail__title">On this page</div><a class="toc-rail__item" href="#intro">Intro</a><a class="toc-rail__item toc__link--nested toc-rail__item--active" href="#sub">Sub</a><a class="toc-rail__item toc__link--nested-2" href="#deep">Deep</a></nav>
    """##)
}
@Test func accordionRendersExactBytes() {
    let html = WebUIAccordion(
        items: [.init("One", open: true, content: { Text("body") }), .init("Two", content: { Text("b2") })],
        appearance: .card, id: "acc", onToggle: tapHandler
    ).markup.html
    #expect(html == ##"""
    <div class="accordion accordion--card" data-component-id="acc" data-event="click"><div class="accordion__item accordion__item--open"><button class="accordion__header" id="acc-item-0" aria-expanded="true"><span class="accordion__chevron"></span>One</button><div class="accordion__body">body</div></div><div class="accordion__item"><button class="accordion__header" id="acc-item-1" aria-expanded="false"><span class="accordion__chevron"></span>Two</button><div class="accordion__body">b2</div></div></div>
    """##)
}
@Test func disclosureRendersExactBytes() {
    let html = WebUIDisclosure("Sum", open: true, id: "disc") { Text("inner") }.markup.html
    #expect(html == ##"""
    <details class="disclosure" id="disc" data-preserve-open open><summary class="disclosure__summary">Sum</summary><div class="disclosure__body">inner</div></details>
    """##)
}
@Test func collapseRendersExactBytes() {
    let html = WebUICollapse("Head", open: true, id: "col", onToggle: tapHandler) { Text("inner") }.markup.html
    #expect(html == ##"""
    <div class="collapse collapse--open" data-component-id="col" data-event="click"><button class="collapse__header" id="col" aria-expanded="true"><span class="collapse__chevron"></span>Head</button><div class="collapse__content"><div class="collapse__inner">inner</div></div></div>
    """##)
}
@Test func actionSheetRendersExactBytes() {
    let html = WebUIActionSheet(title: "T", sub: "S", actions: [
        .init("Delete", destructive: true), .init("Keep"),
    ], cancel: "Nope", id: "as", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <div class="action-sheet" data-component-id="as" data-event="click" role="menu"><div class="action-sheet__header"><div class="action-sheet__title">T</div><div class="action-sheet__sub">S</div></div><button class="action-sheet__item action-sheet__item--destructive" id="as-item-0" role="menuitem">Delete</button><button class="action-sheet__item" id="as-item-1" role="menuitem">Keep</button><div class="action-sheet__divider"></div><button class="action-sheet__cancel" id="as-cancel">Nope</button></div>
    """##)
}
@Test func bottomSheetRendersExactBytes() {
    let html = WebUIBottomSheet(title: "T", position: .peek, id: "bs", onDismiss: tapHandler, content: { Text("body") }, footer: { Text("foot") }).markup.html
    #expect(html == ##"""
    <div class="bottom-sheet bottom-sheet--peek" data-component-id="bs" data-event="click" role="dialog" aria-modal="true"><div class="bottom-sheet__handle"></div><div class="bottom-sheet__header"><div class="bottom-sheet__title">T</div><button class="bottom-sheet__close" id="bs-close" aria-label="Close">×</button></div><div class="bottom-sheet__body">body</div><div class="bottom-sheet__footer">foot</div></div>
    """##)
}
@Test func drawerRendersExactBytes() {
    let html = WebUIDrawer(title: "T", edge: .left, size: .lg, id: "dr", onDismiss: tapHandler, content: { Text("body") }, footer: { Text("foot") }).markup.html
    #expect(html == ##"""
    <div class="drawer drawer--left drawer--lg" id="dr" data-component-id="dr" data-event="click" role="dialog" aria-modal="true"><div class="drawer__scrim" data-drawer-toggle="dr"></div><div class="drawer__panel" data-dismiss tabindex="-1"><div class="drawer__header"><div class="drawer__title">T</div><button class="drawer__close" id="dr-close" data-dismiss data-drawer-toggle="dr" aria-label="Close">×</button></div><div class="drawer__content">body</div><div class="drawer__footer">foot</div></div></div>
    """##)
}
@Test func popoverRendersExactBytes() {
    let html = WebUIPopover(title: "T", text: "X", side: .top) { Text("actions") }.markup.html
    #expect(html == ##"""
    <div class="popover popover--top"><span class="popover__arrow"></span><div class="popover__title">T</div><div class="popover__text">X</div><div class="popover__actions">actions</div></div>
    """##)
}
@Test func hoverCardRendersExactBytes() {
    let html = WebUIHoverCard(name: "Ann", handle: "@ann", bio: "bio", meta: [("k", "v")], domain: "a.b") { Text("actions") }.markup.html
    #expect(html == ##"""
    <div class="hovercard"><div class="hovercard__body"><div class="hovercard__name">Ann</div><div class="hovercard__handle">@ann</div><div class="hovercard__bio">bio</div><div class="hovercard__meta"><span>k: <strong>v</strong></span></div><div class="hovercard__domain">a.b</div><div class="hovercard__actions">actions</div></div></div>
    """##)
}
@Test func lightboxRendersExactBytes() {
    let html = WebUILightbox(image: "/i.png", caption: "Cap", count: "1/3", id: "lb", onNavigate: tapHandler).markup.html
    #expect(html == ##"""
    <div class="lightbox" data-component-id="lb" data-event="click" role="dialog" aria-modal="true"><div class="lightbox__stage"><img class="lightbox__img" src="/i.png" alt="Cap"></div><div class="lightbox__toolbar"><div class="lightbox__counter">1/3</div><button class="lightbox__tool" id="lb-prev" aria-label="Previous">‹</button><button class="lightbox__tool" id="lb-next" aria-label="Next">›</button><button class="lightbox__close" id="lb-close" aria-label="Close">×</button></div><div class="lightbox__caption">Cap</div></div>
    """##)
}
@Test func menuRendersExactBytes() {
    let html = WebUIMenu<String>(items: menuItems, id: "m", onSelect: tapHandler, header: "H", search: "Find", panel: true).markup.html
    #expect(html == ##"""
    <div class="menu menu__panel" id="m" data-component-id="m" data-event="click" role="menu"><div class="menu__header">H</div><div class="menu__search"><input type="search" placeholder="Find" aria-label="Find"></div><button class="menu__item menu__item--active" id="m-item-0" role="menuitem"><span class="menu__avatar"><span class="avatar avatar--initials avatar--sm">AB</span></span><span class="menu__icon"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="menu__label">Cut</span><span class="menu__hint">hint</span><span class="menu__shortcut">Cmd X</span></button><span class="menu__section">More</span><div class="menu__divider"></div><button class="menu__item" id="m-item-1" role="menuitem"><span class="menu__label">Div</span></button><button class="menu__item menu__item--has-sub" id="m-item-2" role="menuitem"><span class="menu__label">Open</span></button><button class="menu__item menu__item--has-sub" id="m-item-3" role="menuitem" aria-haspopup="menu" aria-expanded="false"><span class="menu__label">Sub</span></button><div class="menu menu__panel menu--submenu" id="m-sub-3" role="menu" data-submenu-for="m-item-3" data-anchor="right start 0 flip 8"><button class="menu__item" id="m-sub-3-item-0" role="menuitem" disabled><span class="menu__icon"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="menu__label">Inner</span></button></div><button class="menu__item menu__item--danger" id="m-item-4" role="menuitem" disabled><span class="menu__label">Danger</span></button></div>
    """##)
}
@Test func contextMenuRendersExactBytes() {
    let html = WebUIContextMenu<String>(items: [.init("A", shortcut: "K")], id: "cm", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <div class="context-menu"><div class="menu" id="cm" data-component-id="cm" data-event="click" role="menu"><button class="menu__item" id="cm-item-0" role="menuitem"><span class="menu__label">A</span><span class="menu__shortcut">K</span></button></div></div>
    """##)
}
@Test func dropdownRendersExactBytes() {
    let html = WebUIDropdown("Pick", id: "dd", onSelect: tapHandler, isOpen: true) { Text("item") }.markup.html
    #expect(html == ##"""
    <div class="dropdown dropdown--open"><button class="dropdown__trigger" id="dd" data-component-id="dd" data-event="click" aria-expanded="true">Pick<span class="dropdown__chevron">▾</span></button><div class="dropdown__panel">item</div></div>
    """##)
}
@Test func comboBoxRendersExactBytes() {
    let html = WebUIComboBox(placeholder: "Type", options: [.init("A", selected: true), .init("B", value: "b")], id: "cb", onChange: tapHandler).markup.html
    #expect(html == ##"""
    <div class="combo" data-component-id="cb" data-event="click" data-filter-list><div class="combo__input"><input type="text" placeholder="Type"><span class="dropdown__chevron">▾</span></div><div class="combo__panel" data-dismiss data-roving><div class="combo__option combo__option--selected" id="cb-opt-0" tabindex="-1" role="option" aria-selected="true">A</div><div class="combo__option" id="cb-opt-1" tabindex="-1" role="option" aria-selected="false">B</div></div></div>
    """##)
}
@Test func commandPaletteRendersExactBytes() {
    let html = WebUICommandPalette(commands: [
        .init("Open", group: "File", shortcut: "Cmd O"), .init("Close", group: "File"),
        .init("About", group: "Help"),
    ], placeholder: "Type", footer: "foot", id: "cp", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <div class="command-palette" data-component-id="cp" data-event="click" data-dismiss data-filter-list role="dialog" aria-modal="true"><div class="command-palette__input"><input type="text" placeholder="Type"></div><div class="command-palette__results" data-roving><div class="command-palette__group"><div class="command-palette__group-label">File</div><div class="command-palette__item" id="cp-cmd-0" tabindex="-1"><span class="command-palette__item-label">Open</span><kbd>Cmd O</kbd></div><div class="command-palette__item" id="cp-cmd-1" tabindex="-1"><span class="command-palette__item-label">Close</span></div></div><div class="command-palette__group"><div class="command-palette__group-label">Help</div><div class="command-palette__item" id="cp-cmd-2" tabindex="-1"><span class="command-palette__item-label">About</span></div></div></div><div class="command-palette__footer">foot</div></div>
    """##)
}
@Test func separatorRendersExactBytes() {
    let html = WebUISeparator("or").markup.html
    #expect(html == ##"""
    <div class="divider-divider" role="separator"><span class="divider-divider__label">or</span></div>
    """##)
}
@Test func kbdRendersExactBytes() {
    let html = WebUIKbd(["Ctrl", "K"], size: .sm, separator: "+").markup.html
    #expect(html == ##"""
    <span class="kbd-combo"><kbd class="kbd kbd--sm">Ctrl</kbd><span class="kbd-sep">+</span><kbd class="kbd kbd--sm">K</kbd></span>
    """##)
}
@Test func scrollTopKeepsItsRendererAndBytes() {
    let html = WebUIScrollTop(progress: 0.4, id: "to-top", onTap: tapHandler).markup.html
    #expect(html == ##"""
    <button class="scroll-top scroll-top--ring" type="button" aria-label="Back to top" id="to-top" data-component-id="to-top" data-event="click" data-scroll-to><svg class="scroll-top__ring" viewBox="0 0 36 36" aria-hidden="true"><circle class="ring__track" cx="18" cy="18" r="15.915"/><circle class="ring__fill" cx="18" cy="18" r="15.915" stroke-dasharray="100" stroke-dashoffset="60.0"/></svg><span class="scroll-top__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="12" y1="19" x2="12" y2="5"/><polyline points="5 12 12 5 19 12"/></svg></span></button>
    """##)
}
@Test func carouselRendersExactBytes() {
    let html = WebUICarousel(id: "car", label: "Slides", slides: [Text("one"), Text("two")]).markup.html
    #expect(html == "<div class=\"carousel\" id=\"car\"><div class=\"carousel__track\" tabindex=\"0\" role=\"group\" aria-label=\"Slides\"><div class=\"carousel__slide\" id=\"\(slotToken("car", "carousel.slide", 0))\">one</div><div class=\"carousel__slide\" id=\"\(slotToken("car", "carousel.slide", 1))\">two</div></div><div class=\"carousel__dots\"><a class=\"carousel__dot\" href=\"#\(slotToken("car", "carousel.slide", 0))\" aria-label=\"Slide 1\"></a><a class=\"carousel__dot\" href=\"#\(slotToken("car", "carousel.slide", 1))\" aria-label=\"Slide 2\"></a></div></div>")
}
@Test func menubarRendersExactBytes() {
    let html = WebUIMenubar(items: [
        .init("File", entries: [.init("Open", href: "/open"), .init("Prefs")]),
        .init("Edit", entries: []),
    ], id: "mb").markup.html
    #expect(html == "<nav class=\"menubar\" id=\"mb\" aria-label=\"Main\"><div class=\"menubar__item\"><button type=\"button\" class=\"menubar__trigger\" aria-haspopup=\"true\" aria-expanded=\"false\" aria-controls=\"\(slotToken("mb", "menubar.panel", 0))\">File</button><div class=\"menubar__panel\" id=\"\(slotToken("mb", "menubar.panel", 0))\" role=\"menu\"><a class=\"menubar__link\" role=\"menuitem\" href=\"/open\">Open</a><span class=\"menubar__link\" role=\"menuitem\">Prefs</span></div></div><div class=\"menubar__item\"><button type=\"button\" class=\"menubar__trigger\" aria-haspopup=\"true\" aria-expanded=\"false\" aria-controls=\"\(slotToken("mb", "menubar.panel", 1))\">Edit</button><div class=\"menubar__panel\" id=\"\(slotToken("mb", "menubar.panel", 1))\" role=\"menu\"></div></div></nav>")
}
@Test func sidebarRendersExactBytes() {
    let html = WebUISidebar<String>(items: [
        .init(id: "home", label: "Home", icon: .settings, href: "/"),
        .init(id: "inbox", label: "Inbox", icon: .x, badge: "2"),
    ], activeID: "inbox", id: "side", header: "Main", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <nav class="sidebar" data-component-id="side" data-event="click"><div class="sidebar__section"><div class="sidebar__section-label">Main</div><a class="sidebar__item" href="/"><span class="sidebar__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="sidebar__item-label">Home</span></a><div class="sidebar__item sidebar__item--active" id="inbox"><span class="sidebar__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="sidebar__item-label">Inbox</span><span class="sidebar__item-badge">2</span></div></div></nav>
    """##)
}
@Test func segmentedControlRendersExactBytes() {
    let html = WebUISegmentedControl<String>(items: [
        .init(id: "a", label: "A", count: 3), .init(id: "b", label: "B"),
    ], selectedID: "a", id: "seg", size: .sm, onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <div class="segmented segmented--sm" data-component-id="seg" data-event="click"><div class="segmented__item segmented__item--active" id="a" role="tab" aria-selected="true"><span class="segmented__label">A</span><span class="segmented__count">3</span></div><div class="segmented__item" id="b" role="tab" aria-selected="false"><span class="segmented__label">B</span></div></div>
    """##)
}
@Test func searchFieldRendersExactBytes() {
    let html = WebUISearchField(placeholder: "Search", id: "sf", value: "v", ariaLabel: "Find", onInput: tapHandler).markup.html
    #expect(html == ##"""
    <div class="search-field" data-component-id="sf" data-event="input"><span class="search-field__icon"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg></span><input class="search-field__input" type="search" aria-label="Find" placeholder="Search" value="v"></div>
    """##)
}
@Test func listViewRendersExactBytes() {
    let html = WebUIListView<String>(items: [
        .init(id: "a", title: "A", subtitle: "sub", meta: "42 ms", icon: .settings),
        .init(id: "b", title: "B"),
    ], selectedID: "b", id: "lv", onSelect: tapHandler).markup.html
    #expect(html == ##"""
    <ul class="list" id="lv" data-component-id="lv" data-event="click"><li class="list__item" id="a"><span class="list__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="list__body"><span class="list__title">A</span><span class="list__sub">sub</span></span><span class="list__meta">42 ms</span></li><li class="list__item list__item--selected" id="b"><span class="list__body"><span class="list__title">B</span></span></li></ul>
    """##)
}
@Test func composerRendersExactBytes() {
    let html = WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", ariaLabel: "Msg", onSubmit: tapHandler, onAttach: tapHandler, hint: "enter").markup.html
    #expect(html == ##"""
    <form class="composer" id="comp" data-component-id="comp" data-event="submit"><div class="composer__input-row"><textarea class="composer__textarea" id="i1" name="message" rows="1" aria-label="Msg" placeholder="Say"></textarea><div class="composer__tools"><button type="button" class="composer__tool" aria-label="attach" data-component-id="comp-attach" data-event="click"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><path d="M21.44 11.05l-9.19 9.19a6 6 0 0 1-8.49-8.49l9.19-9.19a4 4 0 0 1 5.66 5.66l-9.2 9.19a2 2 0 0 1-2.83-2.83l8.49-8.48"/></svg></button></div><button type="submit" class="composer__send" aria-label="send"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="22" y1="2" x2="11" y2="13"/><polygon points="22 2 15 22 11 13 2 9 22 2"/></svg></button></div><div class="composer__hint">enter</div></form>
    """##)
}
@Test func panelRendersExactBytes() {
    let html = WebUIPanel(title: "T", subtitle: "S", id: "p", edge: .trailing, actions: [Button("A").viewNode, Text("B").viewNode]) { Text("body") }.markup.html
    #expect(html == ##"""
    <section class="panel panel--trailing" id="p"><header class="panel__header"><div class="panel__title">T<span class="panel__subtitle">S</span></div><div class="panel__actions"><button type="submit">A</button>B</div></header><div class="panel__body">body</div></section>
    """##)
}
@Test func engineStatusRendersExactBytes() {
    let html = WebUIEngineStatus().markup.html
    #expect(html == ##"""
    <span class="engine-status-mirror" data-webui-status data-webui-state="reconnecting" role="status">
      <span class="engine-status-mirror__dot"></span>
      <span class="engine-status-mirror__state engine-status-mirror__state--connected">connected</span>
      <span class="engine-status-mirror__state engine-status-mirror__state--reconnecting">reconnecting…</span>
    </span>
    """##)
}
@Test func themeToggleRendersExactBytes() {
    let html = WebUIThemeToggle().markup.html
    #expect(html == ##"""
    <div class="theme-toggle" role="group" aria-label="Theme">
      <button type="button" class="theme-toggle__btn" data-theme-choice="system" aria-pressed="false">System</button>
      <button type="button" class="theme-toggle__btn" data-theme-choice="light" aria-pressed="false">Light</button>
      <button type="button" class="theme-toggle__btn" data-theme-choice="dark" aria-pressed="false">Dark</button>
    </div>
    """##)
}
@Test func itemRendersExactBytes() {
    let html = WebUIItem(title: "T", subtitle: "S", meta: "m", icon: .settings, selected: true, id: "it", actions: [Button("A").viewNode, Text("B").viewNode]).markup.html
    #expect(html == ##"""
    <div class="list__item list__item--selected" id="it"><span class="list__icon"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="list__body"><span class="list__title">T</span><span class="list__sub">S</span></span><span class="list__meta">m</span><span class="list__actions"><span class="list__action"><button type="submit">A</button></span><span class="list__action">B</span></span></div>
    """##)
}
@Test func splitViewRendersExactBytes() {
    let html = WebUISplitView(orientation: .vertical, ratio: 0.3, minimum: 0.1, maximum: 0.9, storageKey: StorageKeyName("k"), collapsible: .leading, id: "sv") { Text("lead") } trailing: { Text("trail") }.markup.html
    #expect(html == ##"""
    <div class="split-view split-view--vertical" id="sv" data-split-pane data-split-orientation="vertical" data-split-ratio="30" data-split-default="30" data-split-min="10" data-split-max="90" data-split-storage="\##(StorageKeyName("k").storageName)" style="--split-ratio:30"><div class="split-view__pane split-view__pane--leading">lead</div><div class="split-view__sash"><div class="split-view__grip" data-split-grip role="separator" aria-label="Resize panes" aria-orientation="horizontal" aria-valuemin="10" aria-valuemax="90" aria-valuenow="30" tabindex="0"></div><button type="button" class="split-view__collapse" data-split-collapse="leading" aria-expanded="true" aria-label="Collapse leading pane"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><polyline points="15 18 9 12 15 6"/></svg></button></div><div class="split-view__pane split-view__pane--trailing">trail</div></div>
    """##)
}
@Test func dockLayoutRendersExactBytes() {
    let html = WebUIDockLayout<FaceliftDockApp>(apps: [
        .init(id: .a, label: "Mail", icon: .settings, selected: true),
        .init(id: .b, label: "Chat", icon: .x),
    ], label: "Apps", id: "dock") { Text("workspace") }.markup.html
    let a = slotToken("dock", "app", 0)
    let b = slotToken("dock", "app", 1)
    #expect(html == ##"""
    <div class="dock-layout" id="dock"><nav class="dock-layout__rail" role="navigation" aria-label="Apps"><button type="button" class="dock-layout__app dock-layout__app--active" data-dock-app="\##(a)" aria-label="Mail" aria-current="page"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></button><button type="button" class="dock-layout__app" data-dock-app="\##(b)" aria-label="Chat"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></button></nav><div class="dock-layout__workspace">workspace</div></div>
    """##)
}
@Test func tabBarRendersExactBytes() {
    let html = WebUITabBar<FaceliftTab>(tabs: [
        .init(id: .a, title: "A", closable: true), .init(id: .b, title: "B"),
    ], active: .a, id: "tb", onSelect: selectHandler).markup.html
    let a = slotToken("tb", "tab", 0)
    let b = slotToken("tb", "tab", 1)
    #expect(html == ##"""
    <nav class="tab-bar" id="tb" role="tablist" aria-label="Open tabs"><button class="tab-bar__tab tab-bar__tab--active" data-tab="\##(a)" role="tab" aria-selected="true" id="\##(a)" data-component-id="\##(a)" data-event="click"><span class="tab-bar__title">A</span><span class="tab-bar__close"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span></button><button class="tab-bar__tab" data-tab="\##(b)" role="tab" aria-selected="false" id="\##(b)" data-component-id="\##(b)" data-event="click"><span class="tab-bar__title">B</span></button></nav>
    """##)
}
@Test func statusBarRendersExactBytes() {
    let html = WebUIStatusBar(items: [
        .init(label: "conn", value: "ok", icon: .settings, id: "s1"),
        .init(label: "pos", value: "1:2"),
        .init(label: "plain"),
    ], id: "sb").markup.html
    #expect(html == ##"""
    <footer class="status-bar" id="sb" aria-label="Status"><span class="status-bar__item"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg><span class="status-bar__label">conn</span><span class="status-bar__value" id="s1">ok</span></span><span class="status-bar__item"><span class="status-bar__label">pos</span><span class="status-bar__value">1:2</span></span><span class="status-bar__item"><span class="status-bar__label">plain</span></span></footer>
    """##)
}
@Test func virtualListRendersExactBytes() {
    let html = WebUIVirtualList(id: "vl", itemCount: 100, itemHeight: 30, overscan: 2, viewportHeight: 300, pageHeight: 100000, labelFormat: "row {i} of {n}") { i in
        Element(.span, [.class(ClassName("cell"))]) { Text(String(i)) }.viewNode
    }.markup.html
    #expect(html == ##"""
    <div role="list" id="vl" data-virtual-list data-virtual-count="100" data-virtual-item-height="30" data-virtual-overscan="2" data-virtual-page-height="100000" data-virtual-format="row {i} of {n}" style="position:relative;height:300px;overflow-y:auto;overflow-x:hidden"><div role="presentation" data-virtual-sizer style="position:relative;height:3000px"><div role="presentation" data-virtual-window style="position:absolute;left:0;right:0;top:0;transform:translateY(0px)"><div data-virtual-row data-virtual-index="0" role="listitem" aria-posinset="1" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(0px)"><span class="cell">0</span><span data-virtual-label>row 1 of 100</span></div><div data-virtual-row data-virtual-index="1" role="listitem" aria-posinset="2" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(30px)"><span class="cell">1</span><span data-virtual-label>row 2 of 100</span></div><div data-virtual-row data-virtual-index="2" role="listitem" aria-posinset="3" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(60px)"><span class="cell">2</span><span data-virtual-label>row 3 of 100</span></div><div data-virtual-row data-virtual-index="3" role="listitem" aria-posinset="4" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(90px)"><span class="cell">3</span><span data-virtual-label>row 4 of 100</span></div><div data-virtual-row data-virtual-index="4" role="listitem" aria-posinset="5" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(120px)"><span class="cell">4</span><span data-virtual-label>row 5 of 100</span></div><div data-virtual-row data-virtual-index="5" role="listitem" aria-posinset="6" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(150px)"><span class="cell">5</span><span data-virtual-label>row 6 of 100</span></div><div data-virtual-row data-virtual-index="6" role="listitem" aria-posinset="7" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(180px)"><span class="cell">6</span><span data-virtual-label>row 7 of 100</span></div><div data-virtual-row data-virtual-index="7" role="listitem" aria-posinset="8" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(210px)"><span class="cell">7</span><span data-virtual-label>row 8 of 100</span></div><div data-virtual-row data-virtual-index="8" role="listitem" aria-posinset="9" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(240px)"><span class="cell">8</span><span data-virtual-label>row 9 of 100</span></div><div data-virtual-row data-virtual-index="9" role="listitem" aria-posinset="10" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(270px)"><span class="cell">9</span><span data-virtual-label>row 10 of 100</span></div><div data-virtual-row data-virtual-index="10" role="listitem" aria-posinset="11" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(300px)"><span class="cell">10</span><span data-virtual-label>row 11 of 100</span></div><div data-virtual-row data-virtual-index="11" role="listitem" aria-posinset="12" aria-setsize="100" style="position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(330px)"><span class="cell">11</span><span data-virtual-label>row 12 of 100</span></div></div></div></div>
    """##)
}

// MARK: - the two geometry pins

@Test func virtualListKeepsItsInlineGeometry() {
    // no classes, no sheet dependency: the sizer, the layer and every row
    // carry their geometry as `style` declarations, spelled with no space
    // after the colon. the typed `.style` door cannot reproduce that, so
    // the declarations ride `.custom` verbatim.
    let html = WebUIVirtualList(id: "vl", itemCount: 100, itemHeight: 30, overscan: 2, viewportHeight: 300, pageHeight: 100000, labelFormat: "row {i} of {n}") { i in
        Element(.span, [.class(ClassName("cell"))]) { Text(String(i)) }.viewNode
    }.markup.html
    #expect(html.contains("<div role=\"list\" id=\"vl\" data-virtual-list data-virtual-count=\"100\" data-virtual-item-height=\"30\" data-virtual-overscan=\"2\" data-virtual-page-height=\"100000\" data-virtual-format=\"row {i} of {n}\" style=\"position:relative;height:300px;overflow-y:auto;overflow-x:hidden\">"))
    #expect(html.contains("<div role=\"presentation\" data-virtual-sizer style=\"position:relative;height:3000px\">"))
    #expect(html.contains("<div role=\"presentation\" data-virtual-window style=\"position:absolute;left:0;right:0;top:0;transform:translateY(0px)\">"))
    #expect(html.contains("<div data-virtual-row data-virtual-index=\"0\" role=\"listitem\" aria-posinset=\"1\" aria-setsize=\"100\" style=\"position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(0px)\">"))
    #expect(html.contains("style=\"position:relative;height:3000px\""))
    #expect(html.contains("style=\"position:absolute;left:0;right:0;top:0;transform:translateY(0px)\""))
    #expect(html.contains("style=\"position:absolute;left:0;right:0;top:0;height:30px;transform:translateY(30px)\""))
    #expect(html.contains("data-virtual-count=\"100\" data-virtual-item-height=\"30\" data-virtual-overscan=\"2\" data-virtual-page-height=\"100000\" data-virtual-format=\"row {i} of {n}\""))
}

@Test func splitViewKeepsItsDesktopAttributes() {
    // the Phase-1 desktop split view: the ratio and its constraints ship as
    // data attributes, `--split-ratio` seeds the pane width, and the sash
    // grip stays a focusable separator with its value range.
    let html = WebUISplitView(orientation: .vertical, ratio: 0.3, minimum: 0.1, maximum: 0.9, storageKey: StorageKeyName("k"), collapsible: .leading, id: "sv") {
        Text("lead")
    } trailing: {
        Text("trail")
    }.markup.html
    #expect(html.contains("class=\"split-view split-view--vertical\" id=\"sv\" data-split-pane data-split-orientation=\"vertical\" data-split-ratio=\"30\" data-split-default=\"30\" data-split-min=\"10\" data-split-max=\"90\" data-split-storage=\"\(StorageKeyName("k").storageName)\" style=\"--split-ratio:30\""))
    #expect(html.contains("class=\"split-view__grip\" data-split-grip role=\"separator\" aria-label=\"Resize panes\" aria-orientation=\"horizontal\" aria-valuemin=\"10\" aria-valuemax=\"90\" aria-valuenow=\"30\" tabindex=\"0\""))
    #expect(html.contains("class=\"split-view__collapse\" data-split-collapse=\"leading\" aria-expanded=\"true\" aria-label=\"Collapse leading pane\""))
    #expect(html.contains("class=\"split-view__pane split-view__pane--leading\">lead</div>"))
    #expect(html.contains("class=\"split-view__pane split-view__pane--trailing\">trail</div>"))
}
