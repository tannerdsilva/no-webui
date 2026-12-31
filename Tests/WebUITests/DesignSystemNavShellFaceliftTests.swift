import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// MARK: - F4d facelift pins
//
// one byte-exact pin per surviving component in the five F4d files: nav,
// overlay, shell and split view — the virtual list's pins retired with the
// deprecated `WebUIVirtualList` they addressed. the conversions moved every
// renderer onto `View.body` built from arena nodes, so the only thing that can
// prove the facelift did not move the served bytes is the served bytes
// themselves — every expectation below is the renderer's output captured before
// the conversion. the geometry pin covers the split view's desktop attributes
// (the Phase-1 pane contract the engine's binder reads).

/// the outcome-door handler: every nav/overlay/shell component takes an
/// `OutcomeHandler` (C1 §4.2, §4.5).
private func tapOutcome(_ event: EventData) async -> HandlerOutcome { .fragments([]) }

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

private let menuItems: [MenuItem<String>] = [
    .init("Cut", shortcut: "Cmd X", icon: .x, disabled: false, avatar: "AB", hint: "hint", active: true),
    .init("Div", separator: true, section: "More"),
    .init("Open", submenu: true),
    .init("Sub", submenuItems: [.init("Inner", icon: .settings, disabled: true)]),
    .init("Danger", disabled: true, destructive: true),
]

@Test func navbarRendersExactBytes() {
    let html = NavigationStack(
        brand: "Acme",
        links: [NavigationStack.Link("A", href: "/a", active: true), NavigationStack.Link("B", href: "/b")],
        sticky: true,
        search: NavigationStack.Search(placeholder: "Find", shortcut: "Ctrl K", id: "ns"),
        mobileMenu: true,
        mobileMenuLabel: "Menu",
        id: "nav",
        onNavigate: tapOutcome,
        actions: { Button("Go") }
    ).markup.html
    #expect(html == ##"""
    <nav class="navbar navbar--sticky" data-component-id="\##(ComponentID(seed: "nav").value)" data-event="click"><a class="navbar__brand" href="/"><span class="navbar__brand-mark"></span>Acme</a><label class="navbar__search" role="search"><input type="search" id="ns" placeholder="Find" aria-label="Find"><kbd>Ctrl K</kbd></label><div class="navbar__links"><a class="navbar__link navbar__link--active" id="nav-link-0" href="/a">A</a><a class="navbar__link" id="nav-link-1" href="/b">B</a></div><div class="navbar__actions"><button type="submit">Go</button></div><button class="navbar__hamburger" type="button" aria-label="Menu"><span></span><span></span><span></span></button></nav>
    """##)
}
@Test func bottomNavRendersExactBytes() {
    let html = WebUIBottomNav(
        items: [.init("Home", icon: .settings, badge: "3", active: true), .init("Other", icon: .x)],
        id: "bn", onSelect: tapOutcome
    ).markup.html
    #expect(html == ##"""
    <nav class="bottom-nav" data-component-id="\##(ComponentID(seed: "bn").value)" data-event="click" aria-label="Primary"><a class="bottom-nav__item bottom-nav__item--active" id="bn-item-0" href="#"><span class="bottom-nav__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="bottom-nav__badge">3</span><span class="bottom-nav__label">Home</span></a><a class="bottom-nav__item" id="bn-item-1" href="#"><span class="bottom-nav__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="bottom-nav__label">Other</span></a></nav>
    """##)
}
@Test func fabRendersExactBytes() {
    let html = WebUIFab("New", icon: .x, tone: .danger, size: .lg, extended: true, id: "fab", onTap: tapOutcome).markup.html
    #expect(html == ##"""
    <button class="fab fab--danger fab--lg fab--extended" id="fab" data-component-id="\##(ComponentID(seed: "fab").value)" data-event="click" aria-label="New"><span class="fab__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="fab__label">New</span></button>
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
    let html = ControlGroup(content: { Button("A"); Button("B") }).markup.html
    #expect(html == ##"""
    <div class="button-group" role="group"><button type="submit">A</button><button type="submit">B</button></div>
    """##)
}
@Test func splitButtonRendersExactBytes() {
    let html = WebUISplitButton("Save", caret: true, id: "sb", onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="split-button" data-component-id="\##(ComponentID(seed: "sb").value)" data-event="click"><button class="button button--primary" id="sb-main">Save</button><button class="button button--primary button--caret" id="sb-caret" aria-label="Options">▾</button></div>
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
        appearance: .card, id: "acc", onToggle: tapOutcome
    ).markup.html
    #expect(html == ##"""
    <div class="accordion accordion--card" data-component-id="\##(ComponentID(seed: "acc").value)" data-event="click"><div class="accordion__item accordion__item--open"><button class="accordion__header" id="acc-item-0" aria-expanded="true"><span class="accordion__chevron"></span>One</button><div class="accordion__body">body</div></div><div class="accordion__item"><button class="accordion__header" id="acc-item-1" aria-expanded="false"><span class="accordion__chevron"></span>Two</button><div class="accordion__body">b2</div></div></div>
    """##)
}
@Test func disclosureRendersExactBytes() {
    let html = DisclosureGroup("Sum", isExpanded: true, id: "disc") { Text("inner") }.markup.html
    #expect(html == ##"""
    <details class="disclosure" id="disc" data-preserve-open open><summary class="disclosure__summary">Sum</summary><div class="disclosure__body">inner</div></details>
    """##)
}
@Test func actionSheetRendersExactBytes() {
    let html = WebUIActionSheet(title: "T", sub: "S", actions: [
        .init("Delete", destructive: true), .init("Keep"),
    ], cancel: "Nope", id: "as", onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="action-sheet" data-component-id="\##(ComponentID(seed: "as").value)" data-event="click" role="menu"><div class="action-sheet__header"><div class="action-sheet__title">T</div><div class="action-sheet__sub">S</div></div><button class="action-sheet__item action-sheet__item--destructive" id="as-item-0" role="menuitem">Delete</button><button class="action-sheet__item" id="as-item-1" role="menuitem">Keep</button><div class="action-sheet__divider"></div><button class="action-sheet__cancel" id="as-cancel">Nope</button></div>
    """##)
}
@Test func hoverCardRendersExactBytes() {
    let html = WebUIHoverCard(name: "Ann", handle: "@ann", bio: "bio", meta: [("k", "v")], domain: "a.b") { Text("actions") }.markup.html
    #expect(html == ##"""
    <div class="hovercard"><div class="hovercard__body"><div class="hovercard__name">Ann</div><div class="hovercard__handle">@ann</div><div class="hovercard__bio">bio</div><div class="hovercard__meta"><span>k: <strong>v</strong></span></div><div class="hovercard__domain">a.b</div><div class="hovercard__actions">actions</div></div></div>
    """##)
}
@Test func lightboxRendersExactBytes() {
    let html = WebUILightbox(image: "/i.png", caption: "Cap", count: "1/3", id: "lb", onNavigate: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="lightbox" data-component-id="\##(ComponentID(seed: "lb").value)" data-event="click" role="dialog" aria-modal="true"><div class="lightbox__stage"><img class="lightbox__img" src="/i.png" alt="Cap"></div><div class="lightbox__toolbar"><div class="lightbox__counter">1/3</div><button class="lightbox__tool" id="lb-prev" aria-label="Previous">‹</button><button class="lightbox__tool" id="lb-next" aria-label="Next">›</button><button class="lightbox__close" id="lb-close" aria-label="Close">×</button></div><div class="lightbox__caption">Cap</div></div>
    """##)
}
@Test func menuRendersExactBytes() {
    let html = Menu(items: menuItems, id: "m", header: "H", search: "Find", panel: true, style: .menu, onSelect: { _, _ in [] }).markup.html
    #expect(html == ##"""
    <div class="menu menu__panel" id="m" data-component-id="\##(ComponentID(seed: "m").value)" data-event="click" role="menu"><div class="menu__header">H</div><div class="menu__search"><input type="search" placeholder="Find" aria-label="Find"></div><button class="menu__item menu__item--active" type="button" id="m-item-0" role="menuitem"><span class="menu__avatar"><span class="avatar avatar--initials avatar--sm">AB</span></span><span class="menu__icon"><svg class="icon icon--sm" viewBox="0 0 24 24" width="0.75em" height="0.75em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="menu__label">Cut</span><span class="menu__hint">hint</span><span class="menu__shortcut">Cmd X</span></button><span class="menu__section">More</span><div class="menu__divider" role="separator"></div><button class="menu__item" type="button" id="m-item-1" role="menuitem"><span class="menu__label">Div</span></button><button class="menu__item menu__item--has-sub" type="button" id="m-item-2" role="menuitem"><span class="menu__label">Open</span></button><button class="menu__item" type="button" id="m-item-3" role="menuitem"><span class="menu__label">Sub</span></button><button class="menu__item menu__item--danger" type="button" id="m-item-4" role="menuitem" data-destructive="true" disabled><span class="menu__label">Danger</span></button></div>
    """##)
}
@Test func dropdownRendersExactBytes() {
    let html = WebUIDropdown("Pick", id: "dd", onSelect: tapOutcome, isOpen: true) { Text("item") }.markup.html
    #expect(html == ##"""
    <div class="dropdown dropdown--open"><button class="dropdown__trigger" id="dd" data-component-id="\##(ComponentID(seed: "dd").value)" data-event="click" aria-expanded="true">Pick<span class="dropdown__chevron">▾</span></button><div class="dropdown__panel">item</div></div>
    """##)
}
@Test func comboBoxRendersExactBytes() {
    let html = WebUIComboBox(placeholder: "Type", options: [.init("A", selected: true), .init("B", value: "b")], id: "cb", onChange: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="combo" data-component-id="\##(ComponentID(seed: "cb").value)" data-event="click" data-events="click,input"><div class="combo__input"><input type="text" placeholder="Type" id="cb-input"><button type="button" class="dropdown__chevron" aria-label="Options" popovertarget="cb-panel">▾</button></div><div class="combo__panel" id="cb-panel" popover data-roving><div class="combo__option combo__option--selected" id="cb-opt-0" tabindex="-1" role="option" aria-selected="true">A</div><div class="combo__option" id="cb-opt-1" tabindex="-1" role="option" aria-selected="false">B</div></div></div>
    """##)
}
@Test func commandPaletteRendersExactBytes() {
    let html = WebUICommandPalette(commands: [
        .init("Open", group: "File", shortcut: "Cmd O"), .init("Close", group: "File"),
        .init("About", group: "Help"),
    ], placeholder: "Type", footer: "foot", id: "cp", onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="command-palette" data-component-id="\##(ComponentID(seed: "cp").value)" data-event="click" data-events="click,input" popover data-popover role="dialog" aria-modal="true"><div class="command-palette__input"><input type="text" placeholder="Type" aria-label="Type" data-focus-on-appear id="cp-input"></div><div class="command-palette__results" data-roving role="listbox"><div class="command-palette__group"><div class="command-palette__group-label">File</div><div class="command-palette__item" id="cp-cmd-0" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">Open</span><kbd>Cmd O</kbd></div><div class="command-palette__item" id="cp-cmd-1" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">Close</span></div></div><div class="command-palette__group"><div class="command-palette__group-label">Help</div><div class="command-palette__item" id="cp-cmd-2" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">About</span></div></div></div><div class="command-palette__footer">foot</div></div>
    """##)
}
@Test func kbdRendersExactBytes() {
    let html = WebUIKbd(["Ctrl", "K"], size: .sm, separator: "+").markup.html
    #expect(html == ##"""
    <span class="kbd-combo"><kbd class="kbd kbd--sm">Ctrl</kbd><span class="kbd-sep">+</span><kbd class="kbd kbd--sm">K</kbd></span>
    """##)
}
@Test func scrollTopKeepsItsRendererAndBytes() {
    let html = WebUIScrollTop(progress: 0.4, id: "to-top", onTap: tapOutcome).markup.html
    #expect(html == ##"""
    <button class="scroll-top scroll-top--ring" type="button" aria-label="Back to top" id="to-top" data-component-id="\##(ComponentID(seed: "to-top").value)" data-event="click" data-scroll-to><svg class="scroll-top__ring" viewBox="0 0 36 36" aria-hidden="true"><circle class="ring__track" cx="18" cy="18" r="15.915"/><circle class="ring__fill" cx="18" cy="18" r="15.915" stroke-dasharray="100" stroke-dashoffset="60.0"/></svg><span class="scroll-top__icon"><svg class="icon icon--md" viewBox="0 0 24 24" width="1em" height="1em" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="12" y1="19" x2="12" y2="5"/><polyline points="5 12 12 5 19 12"/></svg></span></button>
    """##)
}
@Test func carouselRendersExactBytes() {
    let html = WebUICarousel(id: "car", label: "Slides", slides: [Text("one").viewNode, Text("two").viewNode]).markup.html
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
    ], activeID: "inbox", id: "side", header: "Main", onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <nav class="sidebar" data-component-id="\##(ComponentID(seed: "side").value)" data-event="click"><div class="sidebar__section"><div class="sidebar__section-label">Main</div><a class="sidebar__item" href="/"><span class="sidebar__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="sidebar__item-label">Home</span></a><div class="sidebar__item sidebar__item--active" id="inbox"><span class="sidebar__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></span><span class="sidebar__item-label">Inbox</span><span class="sidebar__item-badge">2</span></div></div></nav>
    """##)
}
@Test func segmentedControlRendersExactBytes() {
    let html = WebUISegmentedControl<String>(items: [
        .init(id: "a", label: "A", count: 3), .init(id: "b", label: "B"),
    ], selectedID: "a", id: "seg", size: .sm, onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="segmented segmented--sm" data-component-id="\##(ComponentID(seed: "seg").value)" data-event="click"><div class="segmented__item segmented__item--active" id="a" role="tab" aria-selected="true"><span class="segmented__label">A</span><span class="segmented__count">3</span></div><div class="segmented__item" id="b" role="tab" aria-selected="false"><span class="segmented__label">B</span></div></div>
    """##)
}
@Test func searchFieldRendersExactBytes() {
    let html = WebUISearchField(placeholder: "Search", id: "sf", value: "v", ariaLabel: "Find", onInput: tapOutcome).markup.html
    #expect(html == ##"""
    <div class="search-field" data-component-id="\##(ComponentID(seed: "sf").value)" data-event="input"><span class="search-field__icon"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg></span><input class="search-field__input" type="search" aria-label="Find" placeholder="Search" value="v"></div>
    """##)
}
@Test func listViewRendersExactBytes() {
    let html = List<String>(items: [
        .init(id: "a", title: "A", subtitle: "sub", meta: "42 ms", icon: .settings),
        .init(id: "b", title: "B"),
    ], selectedID: "b", id: "lv", onSelect: tapOutcome).markup.html
    #expect(html == ##"""
    <ul class="list" id="lv" data-component-id="\##(ComponentID(seed: "lv").value)" data-event="click"><li class="list__item" id="a"><span class="list__icon fill-slot"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></span><span class="list__body"><span class="list__title">A</span><span class="list__sub">sub</span></span><span class="list__meta">42 ms</span></li><li class="list__item list__item--selected" id="b"><span class="list__body"><span class="list__title">B</span></span></li></ul>
    """##)
}
@Test func composerRendersExactBytes() {
    let html = WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", ariaLabel: "Msg", onSubmit: tapOutcome, onAttach: tapOutcome, hint: "enter").markup.html
    #expect(html == ##"""
    <form class="composer" id="comp" data-component-id="\##(ComponentID(seed: "comp").value)" data-event="submit"><div class="composer__input-row"><textarea class="composer__textarea" id="i1" name="message" rows="1" aria-label="Msg" placeholder="Say"></textarea><div class="composer__tools"><button type="button" class="composer__tool" aria-label="attach" data-component-id="\##(ComponentID(seed: "comp-attach").value)" data-event="click"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><path d="M21.44 11.05l-9.19 9.19a6 6 0 0 1-8.49-8.49l9.19-9.19a4 4 0 0 1 5.66 5.66l-9.2 9.19a2 2 0 0 1-2.83-2.83l8.49-8.48"/></svg></button></div><button type="submit" class="composer__send" aria-label="send"><svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="butt" stroke-linejoin="miter" aria-hidden="true"><line x1="22" y1="2" x2="11" y2="13"/><polygon points="22 2 15 22 11 13 2 9 22 2"/></svg></button></div><div class="composer__hint">enter</div></form>
    """##)
}
@Test func composerClearOnSubmitIsServerSideNotAMarker() {
    let plain = WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: tapOutcome, onAttach: tapOutcome).markup.html
    #expect(!plain.contains("data-clear-on-submit"))
    let clearing = WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: tapOutcome, onAttach: tapOutcome, clearOnSubmit: true).markup.html
    // WA-16 retired the textarea's data-clear-on-submit marker: the clear is
    // the submit wrapper's server patch (a fresh box identity + the core
    // focus-on-appear marker), so the rendered bytes equal the plain render.
    #expect(!clearing.contains("data-clear-on-submit"))
    #expect(clearing == plain, "clearOnSubmit ships no client marker: \(clearing)")
}
@Test func panelRendersExactBytes() {
    let html = WebUIPanel(title: "T", subtitle: "S", id: "p", edge: .trailing, actions: [Button("A").viewNode, Text("B").viewNode]) { Text("body") }.markup.html
    #expect(html == ##"""
    <section class="panel panel--trailing" id="p" aria-label="T"><header class="panel__header"><div class="panel__title">T<span class="panel__subtitle">S</span></div><div class="panel__actions"><button type="submit">A</button>B</div></header><div class="panel__body">body</div></section>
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
    let html = TabView<FaceliftTab>(tabs: [
        .init(id: .a, label: "A", closable: true), .init(id: .b, label: "B"),
    ], activeTab: .a, id: "tb", onSelect: selectHandler).tabViewStyle(.windowStrip).markup.html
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
// MARK: - the geometry pin

// MARK: - Wave 2 additive API pins

private enum FaceliftAnchor: String, Hashable, Sendable, ScrollspyAnchor {
    case tasks
    case discussion
    var anchorLabel: String {
        switch self {
            case .tasks: return "Tasks"
            case .discussion: return "Discussion"
        }
    }
}

@Test func groupedSidebarEmitsSectionsAriaCurrentAndItemClass() {
    let html = WebUISidebar<String>(
        sections: [
            WebUISidebarSection(title: "Main", items: [
                .init(id: "home", label: "Home", icon: .settings, href: "/"),
                .init(id: "inbox", label: "Inbox", icon: .x, badge: "2"),
            ]),
            WebUISidebarSection(title: "More", items: [
                .init(id: "settings", label: "Settings", icon: .settings),
            ]),
        ],
        activeID: "inbox",
        id: "side",
        itemClass: ClassName("sidebar-wide"),
        onSelect: tapOutcome
    ).markup.html
    #expect(html.contains("<div class=\"sidebar__section\"><div class=\"sidebar__section-label\">Main</div>"), "got: \(html)")
    #expect(html.contains("<div class=\"sidebar__section\"><div class=\"sidebar__section-label\">More</div>"), "got: \(html)")
    #expect(html.contains("class=\"sidebar__item sidebar__item--active sidebar-wide\" aria-current=\"page\" id=\"inbox\""), "got: \(html)")
    #expect(html.components(separatedBy: "aria-current=\"page\"").count - 1 == 1, "only the active row is current: \(html)")
}

@Test func flatSidebarKeepsByteIdentityWithoutAriaCurrent() {
    let html = WebUISidebar<String>(
        items: [.init(id: "inbox", label: "Inbox", icon: .x)],
        activeID: "inbox", id: "side"
    ).markup.html
    #expect(!html.contains("aria-current"), "flat sidebar moved: \(html)")
    #expect(html.contains("<div class=\"sidebar__item sidebar__item--active\" id=\"inbox\">"), "got: \(html)")
}

@Test func bottomNavGroupLandmarkRendersRealHrefsAndAriaCurrent() {
    let html = WebUIBottomNav(
        items: [
            .init("Home", icon: .settings, href: "/home", active: true),
            .init("Docs", icon: .x, href: "/docs"),
            .init("Bad", icon: .x, href: "javascript:alert(1)"),
        ],
        landmark: .group, id: "bn", onSelect: tapOutcome
    ).markup.html
    #expect(html.hasPrefix("<div class=\"bottom-nav\""), "got: \(html)")
    #expect(html.contains("role=\"group\""), "got: \(html)")
    #expect(!html.hasPrefix("<nav"), "got: \(html)")
    #expect(html.contains("href=\"/home\""), "got: \(html)")
    #expect(html.contains("href=\"/docs\""), "got: \(html)")
    #expect(!html.contains("javascript:"), "unsafe href leaked: \(html)")
    #expect(html.contains("class=\"bottom-nav__item bottom-nav__item--active\" id=\"bn-item-0\" href=\"/home\" aria-current=\"page\""), "got: \(html)")
    #expect(html.components(separatedBy: "aria-current=\"page\"").count - 1 == 1, "got: \(html)")
}

@Test func bottomNavDefaultNavLandmarkIsUnchanged() {
    let html = WebUIBottomNav(
        items: [.init("Home", icon: .settings, active: true)],
        id: "bn", onSelect: tapOutcome
    ).markup.html
    #expect(html.hasPrefix("<nav class=\"bottom-nav\""), "got: \(html)")
    #expect(!html.contains("role=\"group\""), "got: \(html)")
    #expect(!html.contains("aria-current"), "default nav moved: \(html)")
    #expect(html.contains("href=\"#\""), "got: \(html)")
}

@Test func emptyStateLinkActionRendersAnchor() {
    let html = WebUIEmptyState(
        title: "No projects", message: "Create one to get started.",
        linkAction: ("New project", "/projects/new")
    ).markup.html
    #expect(html.contains("<a class=\"button button--primary\" href=\"/projects/new\">New project</a>"), "got: \(html)")
    let unsafe = WebUIEmptyState(title: "T", message: "M", linkAction: ("Click", "javascript:alert(1)")).markup.html
    #expect(!unsafe.contains("javascript:"), "unsafe href leaked: \(unsafe)")
    #expect(unsafe.contains("<a class=\"button button--primary\">Click</a>"), "got: \(unsafe)")
    let button = WebUIEmptyState(title: "T", message: "M", action: ("Retry", "retry-btn")).markup.html
    #expect(button.contains("<button class=\"button button--primary\" id=\"retry-btn\">Retry</button>"), "got: \(button)")
}

@Test func scrollspyAnchorCouplesTocAndSectionIDs() {
    let toc = WebUIToc(title: "On this page", anchors: [FaceliftAnchor.tasks, FaceliftAnchor.discussion]).markup.html
    #expect(toc.contains("<nav class=\"toc-rail\" aria-label=\"Table of contents\"><div class=\"toc-rail__title\">On this page</div>"), "got: \(toc)")
    #expect(toc.contains("<a class=\"toc-rail__item\" href=\"#tasks\">Tasks</a>"), "got: \(toc)")
    #expect(toc.contains("<a class=\"toc-rail__item\" href=\"#discussion\">Discussion</a>"), "got: \(toc)")
    let active = WebUIToc(anchors: [FaceliftAnchor.tasks, FaceliftAnchor.discussion], active: .discussion).markup.html
    #expect(active.contains("<a class=\"toc-rail__item toc-rail__item--active\" href=\"#discussion\">Discussion</a>"), "got: \(active)")
    let section = Text("tasks body").scrollSection(FaceliftAnchor.tasks).markup.html
    #expect(section.hasPrefix("<section id=\"tasks\" aria-label=\"Tasks\">"), "got: \(section)")
    #expect(section.contains("tasks body"), "got: \(section)")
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
