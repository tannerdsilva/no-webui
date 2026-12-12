import WebUI

// MARK: - Nav child identity
//
// the identity a nav or palette component derives its children from.
//
// a caller that already holds a typed target passes it, and every child id
// folds out of that one 8-byte token — no call site spells a suffix, and the
// children cannot drift from the root they belong to. the legacy string door
// keeps the `<id>-<slot>-<index>` spelling it has always emitted; that spelling
// now lives here, once, instead of at each child site.

/// the identity a component's children are derived from.
enum NavChildIdentity: Sendable {
	/// a caller-spelled base id: children spell `<base>-<slot>-<index>`.
	case legacy(String)
	/// a typed target: children fold `token.child(slot).child(index)`.
	case token(IDToken)

	/// the base id the caller wrote, when the string door built the value.
	var baseID: String? {
		switch self {
			case .legacy(let base): return base
			case .token: return nil
		}
	}

	/// one child's rendered id, in the identity's own spelling.
	func childID(_ slot: StaticString, _ index: Int) -> String {
		switch self {
			case .legacy(let base): return base + "-" + slot.description + "-" + String(index)
			case .token(let token): return token.child(slot).child(index).domID
		}
	}

	/// one unindexed child's rendered id, in the identity's own spelling.
	func childID(_ slot: StaticString) -> String {
		switch self {
			case .legacy(let base): return base + "-" + slot.description
			case .token(let token): return token.child(slot).domID
		}
	}

	/// the identity one nested level derives from, in the identity's own
	/// spelling: a legacy root keeps `<base>-<slot>-<index>`, a typed one folds
	/// the slot out of its token.
	func child(_ slot: StaticString, _ index: Int) -> NavChildIdentity {
		switch self {
			case .legacy(let base): return .legacy(base + "-" + slot.description + "-" + String(index))
			case .token(let token): return .token(token.child(slot).child(index))
		}
	}

	/// the root element's own rendered id, in the identity's own spelling.
	///
	/// the string door's root is the caller's readable id, verbatim; the typed
	/// door's is the target's minted `i-<8 base36>` one. a primitive that takes
	/// a drawer root by string (`DrawerScrim(target:)`) is handed this, so the
	/// scrim and the panel cannot name different drawers.
	var rootDomID: String {
		switch self {
			case .legacy(let base): return base
			case .token(let token): return token.domID
		}
	}

	/// the routing pair this identity wires — none without a handler.
	func wire(_ handler: EventHandler?, event: HTMLEvent = .click) -> [ElementAttribute] {
		switch self {
			case .legacy(let base):
				return wiredControlAttributeList(id: base, event: event, handler: handler)
			case .token(let token):
				return wiredControlAttributeList(token: token, event: event, handler: handler)
		}
	}
}

// ============================================================================
// MARK: - Navigation & chrome extras
// ============================================================================

// MARK: WebUI Navbar
/// a top application bar: brand, nav links, and trailing actions.
@available(*, deprecated, message: "use NavigationStack(brand:links:sticky:search:mobileMenu:id:onNavigate:actions:)")
public struct WebUINavbar: View {
    public struct Link: Sendable {
        public let label: String
        public let href: String
        public let active: Bool
        public init(_ label: String, href: String, active: Bool = false) {
            self.label = label; self.href = href; self.active = active
        }
    }
    /// the navbar's search slot: a field plus an optional key hint.
    public struct Search: Sendable {
        public let placeholder: String
        /// key hint rendered in the trailing kbd, e.g. "Ctrl K".
        public let shortcut: String?
        public let id: String?
        public init(placeholder: String = WebUIStrings.english.search, shortcut: String? = nil, id: String? = nil) {
            self.placeholder = placeholder
            self.shortcut = shortcut
            self.id = id
        }
    }
    public let brand: String?
    public let links: [Link]
    public let actions: ViewNode
    /// whether the caller supplied any trailing action. the wrapper is emitted
    /// only when there is one — the same branch `!actions.isEmpty` made over the
    /// erased array, now decided once at init from the block's own arity.
    public let hasActions: Bool
    public let sticky: Bool
    /// search slot; `nil` renders no field.
    public let search: Search?
    /// hamburger for the narrow breakpoint (the sheet hides it above it).
    public let mobileMenu: Bool
    /// accessible name for the hamburger.
    public let mobileMenuLabel: String
    /// stable container id; when set with `onNavigate` each link self-wires
    /// (`targetId == "<id>-link-<index>"`).
    public let id: String?
    public let onNavigate: EventHandler?
    public init(brand: String? = nil, links: [Link] = [], sticky: Bool = false,
                search: Search? = nil, mobileMenu: Bool = false,
                mobileMenuLabel: String = WebUIStrings.english.menu,
                id: String? = nil, onNavigate: EventHandler? = nil,
                @ViewBuilder actions: () -> ViewNode) {
        let built = actions()
        self.brand = brand; self.links = links; self.sticky = sticky
        self.search = search; self.mobileMenu = mobileMenu
        self.mobileMenuLabel = mobileMenuLabel
        self.id = id; self.onNavigate = onNavigate
        self.actions = built
        self.hasActions = !built.isEmpty
    }

    /// no trailing actions: the block yields nothing, and the wrapper is
    /// absent — the bytes a call site that omitted the block rendered.
    public init(brand: String? = nil, links: [Link] = [], sticky: Bool = false,
                search: Search? = nil, mobileMenu: Bool = false,
                mobileMenuLabel: String = WebUIStrings.english.menu,
                id: String? = nil, onNavigate: EventHandler? = nil) {
        self.brand = brand; self.links = links; self.sticky = sticky
        self.search = search; self.mobileMenu = mobileMenu
        self.mobileMenuLabel = mobileMenuLabel
        self.id = id; self.onNavigate = onNavigate
        self.actions = .empty
        self.hasActions = false
    }

    public var body: some View {
        NavigationStack(
            brand: brand,
            links: links.map { NavigationStack.Link($0.label, href: $0.href, active: $0.active) },
            sticky: sticky,
            search: search.map {
                NavigationStack.Search(placeholder: $0.placeholder, shortcut: $0.shortcut, id: $0.id)
            },
            mobileMenu: mobileMenu,
            mobileMenuLabel: mobileMenuLabel,
            id: id,
            onNavigate: onNavigate,
            actions: { actions }
        )
    }
}

// MARK: WebUI Bottom Nav
/// mobile bottom navigation bar with icons, labels, and badges.
public struct WebUIBottomNav: View {
    public struct Item: Sendable {
        public let label: String
        public let icon: IconName
        public let badge: String?
        public let active: Bool
        public init(_ label: String, icon: IconName, badge: String? = nil, active: Bool = false) {
            self.label = label; self.icon = icon; self.badge = badge; self.active = active
        }
    }
    public let items: [Item]
    /// the identity the items derive from — a caller-spelled string or a typed
    /// target. when set with `onSelect` each item self-wires.
    let identity: NavChildIdentity?
    public let onSelect: EventHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(items: [Item], id: String? = nil, onSelect: EventHandler? = nil) {
        self.items = items; self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the bar, and every item folds out of it.
    public init(items: [Item], target: some DOMTarget, onSelect: EventHandler? = nil) {
        self.items = items; self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a bar named by a declaration site.
    public init(items: [Item], target: ElementID, onSelect: EventHandler? = nil) {
        self.items = items; self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.bottomNav)]
        if let identity {
            root.append(contentsOf: identity.wire(onSelect))
        }
        root.append(.aria([.label(RenderContext.currentStrings.primary)]))
        var itemNodes: [ViewNode] = []
        for (index, item) in items.enumerated() {
            var attrs: [ElementAttribute] = [
                .class(ClassName(SheetClass.bottomNavItem.css + (item.active ? " " + SheetClass.bottomNavItemActive.css : ""))),
            ]
            if let identity { attrs.append(.id(identity.childID("item", index))) }
            attrs.append(.href("#"))
            itemNodes.append(Element(.a, attrs) {
                Element(.span, [.sheetClass(SheetClass.bottomNavIcon)]) {
                    WebUIIcon(item.icon, size: .medium)
                }
                if let badge = item.badge {
                    Element(.span, [.sheetClass(SheetClass.bottomNavBadge)]) { Text(badge) }
                }
                Element(.span, [.sheetClass(SheetClass.bottomNavLabel)]) { Text(item.label) }
            }.viewNode)
        }
        return Element(.nav, root) {
            .group(itemNodes)
        }
    }
}

// MARK: WebUI Fab
/// a floating action button.
public struct WebUIFab: View {

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`" fab--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return " fab--neutral"
            case .primary: return ""
            case .secondary: return " fab--secondary"
            case .info: return " fab--info"
            case .success: return " fab--success"
            case .warning: return " fab--warning"
            case .danger: return " fab--danger"
        }
    }
    public let label: String?
    public let icon: IconName
    public let tone: Tone
    public let size: ControlSize
    public let extended: Bool
    public let id: String?
    public let onTap: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " fab--sm"
            case .md: return ""
            case .lg: return " fab--lg"
            case .xl: return " fab--xl"
        }
    }


    public init(_ label: String? = nil, icon: IconName, tone: Tone = .primary,
                size: ControlSize = .md, extended: Bool = false, id: String? = nil, onTap: EventHandler? = nil) {
        self.label = label; self.icon = icon; self.tone = tone
        self.size = size; self.extended = extended; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        var classes = SheetClass.fab.css + Self.classFor(tone) + Self.classFor(size)
        if extended { classes += " " + SheetClass.fabExtended.css }
        var root: [ElementAttribute] = [.class(ClassName(classes))]
        if let id {
            root.append(.id(id))
            root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, handler: onTap))
        }
        root.append(.aria([.label(label ?? "")]))
        return Element(.button, root) {
            Element(.span, [.sheetClass(SheetClass.fabIcon)]) {
                WebUIIcon(icon, size: .medium)
            }
            if let label {
                Element(.span, [.sheetClass(SheetClass.fabLabel)]) { Text(label) }
            }
        }
    }
}

// MARK: WebUI Wizard
/// progress wizard with completed / current / error steps.
public struct WebUIWizard: View {

    public struct Step: Sendable {
        public let label: String
        public let desc: String?
        public let status: StepStatus
        public init(_ label: String, desc: String? = nil, status: StepStatus = .pending) {
            self.label = label; self.desc = desc; self.status = status
        }
    }
    public let steps: [Step]
    public let vertical: Bool
    public init(steps: [Step], vertical: Bool = false) { self.steps = steps; self.vertical = vertical }

    /// this component's own class for a shared step status — every 1.x case keeps
    /// its exact bytes, `.completed` included (the sheet ships it as a peer of
    /// `--done`, which is why `StepStatus` carries both).
    private static func classFor(_ status: StepStatus) -> String {
        switch status {
            case .pending: return ""
            case .current: return " wizard__step--current"
            case .completed: return " wizard__step--completed"
            case .done: return " wizard__step--done"
            case .error: return " wizard__step--error"
        }
    }

    public var body: some View {
        var itemNodes: [ViewNode] = []
        for step in steps {
            itemNodes.append(Element(.li, [.class(ClassName(SheetClass.wizardStep.css + Self.classFor(step.status)))]) {
                Element(.span, [.sheetClass(SheetClass.wizardDot)]) { EmptyView() }
                Element(.span, [.sheetClass(SheetClass.wizardLabel)]) { Text(step.label) }
                if let desc = step.desc {
                    Element(.span, [.sheetClass(SheetClass.wizardDesc)]) { Text(desc) }
                }
            }.viewNode)
        }
        return Element(.ol, [.class(ClassName(SheetClass.wizard.css + (vertical ? " " + SheetClass.wizardVertical.css : "")))]) {
            .group(itemNodes)
        }
    }
}

// MARK: WebUI Transfer
/// dual-list transfer control (available <-> selected).
public struct WebUITransfer: View {
    public struct Option: Sendable {
        public let label: String
        public let selected: Bool
        public let moved: Bool
        public init(_ label: String, selected: Bool = false, moved: Bool = false) {
            self.label = label; self.selected = selected; self.moved = moved
        }
    }
    public let title: String
    public let options: [Option]
    public let searchPlaceholder: String
    public init(title: String = "", options: [Option], searchPlaceholder: String = WebUIStrings.english.filter) {
        self.title = title; self.options = options; self.searchPlaceholder = searchPlaceholder
    }

    public var body: some View {
        var listNodes: [ViewNode] = []
        for option in options {
            let cls = SheetClass.transferItem.css + (option.selected ? " " + SheetClass.transferItemSelected.css : "") + (option.moved ? " " + SheetClass.transferRowMoved.css : "")
            listNodes.append(Element(.div, [.class(ClassName(cls))]) {
                Element(.span, [.sheetClass(SheetClass.transferRowLabel)]) { Text(option.label) }
                if option.moved {
                    Element(.button, [
                        .sheetClass(SheetClass.transferRemove),
                        .aria([.label(RenderContext.currentStrings.remove)]),
                    ]) { Text("×") }
                }
            }.viewNode)
        }
        return Element(.div, [.sheetClass(SheetClass.transfer)]) {
            Element(.div, [.sheetClass(SheetClass.transferHead)]) {
                Element(.span, [.sheetClass(SheetClass.transferTitle)]) { Text(title) }
                Element(.span, [.sheetClass(SheetClass.transferCount)]) { Text(String(options.count)) }
            }
            Element(.div, [.sheetClass(SheetClass.transferSearch)]) {
                VoidElement(.input, [.type("search"), .placeholder(searchPlaceholder)])
            }
            Element(.div, [.sheetClass(SheetClass.transferList)]) {
                .group(listNodes)
            }
            Element(.div, [.sheetClass(SheetClass.transferControls)]) {
                Element(.button, [
                    .sheetClass(SheetClass.transferBtn),
                    .aria([.label(RenderContext.currentStrings.add)]),
                ]) { Text("→") }
                Element(.button, [
                    .sheetClass(SheetClass.transferBtn),
                    .aria([.label(RenderContext.currentStrings.remove)]),
                ]) { Text("←") }
            }
        }
    }
}

// MARK: WebUI Button Group
/// a joined group of buttons.
@available(*, deprecated, message: "use ControlGroup(content:)")
public struct WebUIButtonGroup: View {
    public let children: ViewNode
    public init(@ViewBuilder content: () -> ViewNode) { self.children = content() }

    public var body: some View {
        ControlGroup(content: { children })
    }
}

// MARK: WebUI Split Button
/// a main action button with an attached caret/options segment.
public struct WebUISplitButton: View {
    public let label: String
    public let caret: Bool
    /// the identity the group and its two segments fold out of — a caller-spelled
    /// string or a typed target.
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    /// handler for main/caret clicks; the main button carries the `main` slot
    /// (the typed door folds the same slot out of its token), the caret the
    /// `caret` one (`event.data["targetId"]`).
    public let onSelect: EventHandler?
    public init(_ label: String, caret: Bool = true, id: String? = nil, onSelect: EventHandler? = nil) {
        self.label = label; self.caret = caret; self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the group, and both segments fold out of it.
    public init(_ label: String, caret: Bool = true, target: some DOMTarget, onSelect: EventHandler? = nil) {
        self.label = label; self.caret = caret; self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a group named by a declaration site.
    public init(_ label: String, caret: Bool = true, target: ElementID, onSelect: EventHandler? = nil) {
        self.label = label; self.caret = caret; self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.splitButton)]
        if let identity, let onSelect {
            root.append(contentsOf: identity.wire(onSelect))
        }
        var main: [ElementAttribute] = [
            .class(ClassName(SheetClass.button.css)),
            .class(ClassName(SheetClass.buttonPrimary.css)),
        ]
        if let identity { main.append(.id(identity.childID("main"))) }
        var caretAttrs: [ElementAttribute] = [
            .class(ClassName(SheetClass.button.css)),
            .class(ClassName(SheetClass.buttonPrimary.css)),
            .sheetClass(SheetClass.buttonCaret),
        ]
        if let identity { caretAttrs.append(.id(identity.childID("caret"))) }
        caretAttrs.append(.aria([.label(RenderContext.currentStrings.options)]))
        return Element(.div, root) {
            Element(.button, main) { Text(label) }
            if caret {
                Element(.button, caretAttrs) { Text("▾") }
            }
        }
    }
}

// MARK: WebUI Toc
/// a table-of-contents rail.
public struct WebUIToc: View {
    public struct Entry: Sendable {
        public let label: String
        public let href: String
        public let depth: Int
        public let active: Bool
        public init(_ label: String, href: String, depth: Int = 0, active: Bool = false) {
            self.label = label; self.href = href; self.depth = depth; self.active = active
        }
    }
    public let entries: [Entry]
    public let title: String
    public init(title: String = WebUIStrings.english.onThisPage, entries: [Entry]) { self.title = title; self.entries = entries }

    public var body: some View {
        var entryNodes: [ViewNode] = []
        for entry in entries {
            var cls = SheetClass.tocRailItem.css
            if entry.depth > 0 { cls += " " + (entry.depth > 1 ? SheetClass.tocLinkNested2.css : SheetClass.tocLinkNested.css) }
            if entry.active { cls += " " + SheetClass.tocRailItemActive.css }
            entryNodes.append(Element(.a, [
                .class(ClassName(cls)),
                .href(entry.href),
            ]) { Text(entry.label) }.viewNode)
        }
        return Element(.nav, [
            .sheetClass(SheetClass.tocRail),
            .aria([.label(RenderContext.currentStrings.tableOfContents)]),
        ]) {
            Element(.div, [.sheetClass(SheetClass.tocRailTitle)]) { Text(title) }
            ViewNode.group(entryNodes)
        }
    }
}

// ============================================================================
// MARK: - Overlays & surfaces extras
// ============================================================================

// MARK: WebUI Accordion
/// stacked expandable sections.
public struct WebUIAccordion: View {
    /// the accordion's ONE appearance axis — two discrete surface treatments
    /// (`.accordion--card`/`.accordion--ghost`) that share no axis with any
    /// shared vocabulary type, so they stay component-local. renamed from
    /// `Variant`.
    public enum Appearance: String, Sendable { case default_ = "", card = " accordion--card", ghost = " accordion--ghost" }

    public struct Item: Sendable {
        public let title: String
        public let open: Bool
        /// the item's content as the rendered markup the 1.x API exposed
        /// (`APISurfaceTests` pins it). an `Item` is a `Sendable` value held in
        /// an array, so a generic item would make `[Item]` heterogeneous; the
        /// block is typed, so its type reaches this init — the flattening
        /// happens once, here, and never per render.
        public let children: String
        /// the same content as one arena node — what the body composes, so the
        /// render path never splices pre-rendered markup.
        package let childrenNode: ViewNode
        public init<Content: View>(_ title: String, open: Bool = false, @ViewBuilder content: () -> Content) {
            let built = content()
            self.title = title; self.open = open
            self.children = built.markup.html
            self.childrenNode = built.viewNode
        }
    }
    public let items: [Item]
    public let appearance: Appearance
    /// the identity the container and its headers fold out of — a caller-spelled
    /// string or a typed target. when set alongside `onToggle`, the accordion
    /// self-wires its item headers (dispatch on `event.targetID`).
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    /// handler for item toggles; each header carries the `item` slot at its index.
    public let onToggle: EventHandler?
    public init(items: [Item], appearance: Appearance = .default_, id: String? = nil, onToggle: EventHandler? = nil) {
        self.items = items; self.appearance = appearance; self.identity = id.map(NavChildIdentity.legacy); self.onToggle = onToggle
    }

    /// the typed door: one target names the accordion, and every header folds out of it.
    public init(items: [Item], appearance: Appearance = .default_, target: some DOMTarget, onToggle: EventHandler? = nil) {
        self.items = items; self.appearance = appearance; self.identity = .token(target.token); self.onToggle = onToggle
    }

    /// the typed door for an accordion named by a declaration site.
    public init(items: [Item], appearance: Appearance = .default_, target: ElementID, onToggle: EventHandler? = nil) {
        self.items = items; self.appearance = appearance; self.identity = .token(target.token); self.onToggle = onToggle
    }

    public var body: some View {
        var root: [ElementAttribute] = [.class(ClassName(SheetClass.accordion.css + appearance.rawValue))]
        if let identity, let onToggle {
            root.append(contentsOf: identity.wire(onToggle))
        }
        var itemNodes: [ViewNode] = []
        for (index, item) in items.enumerated() {
            var header: [ElementAttribute] = [.sheetClass(SheetClass.accordionHeader)]
            if let identity { header.append(.id(identity.childID("item", index))) }
            header.append(.aria([.expanded(item.open ? .yes : .no)]))
            itemNodes.append(Element(.div, [
                .class(ClassName(SheetClass.accordionItem2.css + (item.open ? " " + SheetClass.accordionItemOpen2.css : ""))),
            ]) {
                Element(.button, header) {
                    Element(.span, [.sheetClass(SheetClass.accordionChevron)]) { EmptyView() }
                    Text(item.title)
                }
                Element(.div, [.sheetClass(SheetClass.accordionBody)]) { item.childrenNode }
            }.viewNode)
        }
        return Element(.div, root) {
            .group(itemNodes)
        }
    }
}

// MARK: WebUI Disclosure
/// a native `<details>`/`<summary>` disclosure.
///
/// the platform already knows how to open and close; what a patch would discard
/// is the reader's choice, so an `id` also carries `data-preserve-open` and the
/// engine restores `open` across a replace. no id means no memo key, so the
/// marker is omitted rather than emitted inert.
@available(*, deprecated, message: "use DisclosureGroup(_:isExpanded:id:content:)")
public struct WebUIDisclosure: View {
    public let summary: String
    public let open: Bool
    /// the id the open state is remembered under; `nil` renders an uncoupled
    /// disclosure that keeps native behaviour only.
    public let id: String?
    public let children: ViewNode

    public init(_ summary: String, open: Bool = false, id: String? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.summary = summary
        self.open = open
        self.id = id
        self.children = content()
    }

    public var body: some View {
        DisclosureGroup(summary, isExpanded: open, id: id, content: { children })
    }
}

// MARK: WebUI Collapse
/// a single collapsible region.
@available(*, deprecated, message: "use DisclosureGroup(_:isExpanded:id:content:) where a native <details> fits, or Div { } with the collapse classes where a routed toggle is needed")
public struct WebUICollapse: View {
    public let header: String
    public let open: Bool
    public let children: ViewNode
    /// stable container id. when set alongside `onToggle`, the collapse
    /// self-wires its header toggle.
    public let id: String?
    public let onToggle: EventHandler?
    public init(_ header: String, open: Bool = false, id: String? = nil, onToggle: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.header = header; self.open = open; self.id = id; self.onToggle = onToggle; self.children = content()
    }

    public var body: some View {
        var root: [ElementAttribute] = [.class(ClassName(SheetClass.collapse.css + (open ? " " + SheetClass.collapseOpen.css : "")))]
        if let id, let onToggle {
            root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, handler: onToggle))
        }
        var headerAttrs: [ElementAttribute] = [.sheetClass(SheetClass.collapseHeader)]
        if let id { headerAttrs.append(.id(id)) }
        headerAttrs.append(.aria([.expanded(open ? .yes : .no)]))
        return Element(.div, root) {
            Element(.button, headerAttrs) {
                Element(.span, [.sheetClass(SheetClass.collapseChevron)]) { EmptyView() }
                Text(header)
            }
            Element(.div, [.sheetClass(SheetClass.collapseContent)]) {
                Element(.div, [.sheetClass(SheetClass.collapseInner)]) { children }
            }
        }
    }
}

// MARK: WebUI Action Sheet
/// a contextual action list with an optional title/sub and cancel row.
public struct WebUIActionSheet: View {
    public struct Action: Sendable {
        public let label: String
        public let destructive: Bool
        public init(_ label: String, destructive: Bool = false) { self.label = label; self.destructive = destructive }
    }
    public let title: String?
    public let sub: String?
    public let actions: [Action]
    public let cancel: String
    /// the identity the sheet and its rows fold out of — a caller-spelled string
    /// or a typed target. when set with `onSelect` the root self-wires and each
    /// action carries the `item` slot at its index, the cancel row the `cancel` one.
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public let onSelect: EventHandler?
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                id: String? = nil, onSelect: EventHandler? = nil) {
        self.title = title; self.sub = sub; self.actions = actions; self.cancel = cancel
        self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the sheet, and every row folds out of it.
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                target: some DOMTarget, onSelect: EventHandler? = nil) {
        self.title = title; self.sub = sub; self.actions = actions; self.cancel = cancel
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a sheet named by a declaration site.
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                target: ElementID, onSelect: EventHandler? = nil) {
        self.title = title; self.sub = sub; self.actions = actions; self.cancel = cancel
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.actionSheet)]
        if let identity, let onSelect {
            root.append(contentsOf: identity.wire(onSelect))
        }
        root.append(.role(.menu))
        var actionNodes: [ViewNode] = []
        for (index, action) in actions.enumerated() {
            var item: [ElementAttribute] = [
                .class(ClassName(SheetClass.actionSheetItem.css + (action.destructive ? " " + SheetClass.actionSheetItemDestructive.css : ""))),
            ]
            if let identity { item.append(.id(identity.childID("item", index))) }
            item.append(.role(.menuitem))
            actionNodes.append(Element(.button, item) { Text(action.label) }.viewNode)
        }
        var cancelAttrs: [ElementAttribute] = [.sheetClass(SheetClass.actionSheetCancel)]
        if let identity { cancelAttrs.append(.id(identity.childID("cancel"))) }
        return Element(.div, root) {
            if let title {
                Element(.div, [.sheetClass(SheetClass.actionSheetHeader)]) {
                    Element(.div, [.sheetClass(SheetClass.actionSheetTitle)]) { Text(title) }
                    if let sub { Element(.div, [.sheetClass(SheetClass.actionSheetSub)]) { Text(sub) } }
                }
            } else if let sub {
                Element(.div, [.sheetClass(SheetClass.actionSheetSub)]) { Text(sub) }
            }
            ViewNode.group(actionNodes)
            Element(.div, [.sheetClass(SheetClass.actionSheetDivider)]) { EmptyView() }
            Element(.button, cancelAttrs) { Text(cancel) }
        }
    }
}

// MARK: WebUI Bottom Sheet
/// bottom-anchored modal surface.
@available(*, deprecated, message: "use the sheet presentation modifier over a Div { } surface")
public struct WebUIBottomSheet: View {
    public let title: String?
    public let children: ViewNode
    public let footer: ViewNode
    /// whether the footer block has content. the footer wrapper exists only when
    /// it does — the branch `!footer.isEmpty` made over the erased array, decided
    /// once at init.
    public let hasFooter: Bool
    public let position: SlidePosition
    /// the identity the surface and its close control fold out of — a
    /// caller-spelled string or a typed target. when set with `onDismiss` the
    /// close button self-wires (the `close` slot).
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public let onDismiss: EventHandler?

    /// this component's own class for a shared shape — same three values, same
    /// bytes, including the leading space the 1.x raw values carried.
    private static func classFor(_ position: SlidePosition) -> String {
        switch position {
            case .peek: return " bottom-sheet--peek"
            case .half: return " bottom-sheet--half"
            case .full: return " bottom-sheet--full"
        }
    }

    public init(title: String? = nil, position: SlidePosition = .half, id: String? = nil, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.position = position; self.identity = id.map(NavChildIdentity.legacy); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// no footer: the block yields nothing, so the wrapper is absent.
    public init(title: String? = nil, position: SlidePosition = .half, id: String? = nil, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.position = position; self.identity = id.map(NavChildIdentity.legacy); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    /// the typed door: one target names the surface, and the close control folds out of it.
    public init(title: String? = nil, position: SlidePosition = .half, target: some DOMTarget, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.position = position; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// the typed door, with no footer: the wrapper stays absent.
    public init(title: String? = nil, position: SlidePosition = .half, target: some DOMTarget, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.position = position; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    /// the typed door for a surface named by a declaration site.
    public init(title: String? = nil, position: SlidePosition = .half, target: ElementID, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.position = position; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// the declaration-site door, with no footer: the wrapper stays absent.
    public init(title: String? = nil, position: SlidePosition = .half, target: ElementID, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.position = position; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    public var body: some View {
        var root: [ElementAttribute] = [.class(ClassName(SheetClass.bottomSheet.css + Self.classFor(position)))]
        if let identity, let onDismiss {
            root.append(contentsOf: identity.wire(onDismiss))
        }
        root.append(.role(.dialog))
        root.append(.aria([.modal(.yes)]))
        var closeAttrs: [ElementAttribute] = [.sheetClass(SheetClass.bottomSheetClose)]
        if let identity { closeAttrs.append(.id(identity.childID("close"))) }
        closeAttrs.append(.aria([.label(RenderContext.currentStrings.close)]))
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.bottomSheetHandle)]) { EmptyView() }
            if let title {
                Element(.div, [.sheetClass(SheetClass.bottomSheetHeader)]) {
                    Element(.div, [.sheetClass(SheetClass.bottomSheetTitle)]) { Text(title) }
                    Element(.button, closeAttrs) { Text("×") }
                }
            }
            Element(.div, [.sheetClass(SheetClass.bottomSheetBody)]) { children }
            if hasFooter {
                Element(.div, [.sheetClass(SheetClass.bottomSheetFooter)]) { footer }
            }
        }
    }
}

// MARK: WebUI Drawer
/// edge-anchored sliding surface.
@available(*, deprecated, message: "use Drawer(target:title:content:) with the sheet's drawer classes")
public struct WebUIDrawer: View {

    public let title: String?
    public let edge: DrawerEdge
    public let size: ControlSize
    public let children: ViewNode
    public let footer: ViewNode
    /// whether the footer block has content — see ``WebUIBottomSheet/hasFooter``.
    public let hasFooter: Bool
    /// the identity the surface and its close control fold out of — a
    /// caller-spelled string or a typed target. when set with `onDismiss` the
    /// close button self-wires (the `close` slot).
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public let onDismiss: EventHandler?
    /// this component's own class for a shared edge — same four values, same bytes.
    private static func classFor(_ edge: DrawerEdge) -> String {
        switch edge {
            case .left: return " drawer--left"
            case .right: return " drawer--right"
            case .top: return " drawer--top"
            case .bottom: return " drawer--bottom"
        }
    }

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " drawer--sm"
            case .md: return ""
            case .lg: return " drawer--lg"
            case .xl: return " drawer--xl"
        }
    }

    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, id: String? = nil, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.edge = edge; self.size = size; self.identity = id.map(NavChildIdentity.legacy); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// no footer: the block yields nothing, so the wrapper is absent.
    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, id: String? = nil, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.edge = edge; self.size = size; self.identity = id.map(NavChildIdentity.legacy); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    /// the typed door: one target names the drawer, and the scrim, the toggle
    /// and the close control all address the token it mints.
    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, target: some DOMTarget, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.edge = edge; self.size = size; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// the typed door, with no footer: the wrapper stays absent.
    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, target: some DOMTarget, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.edge = edge; self.size = size; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    /// the typed door for a drawer named by a declaration site.
    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, target: ElementID, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode, @ViewBuilder footer: () -> ViewNode) {
        let builtFooter = footer()
        self.title = title; self.edge = edge; self.size = size; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
    }

    /// the declaration-site door, with no footer: the wrapper stays absent.
    public init(title: String? = nil, edge: DrawerEdge = .right, size: ControlSize = .md, target: ElementID, onDismiss: EventHandler? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.title = title; self.edge = edge; self.size = size; self.identity = .token(target.token); self.onDismiss = onDismiss
        self.children = content(); self.footer = .empty
        self.hasFooter = false
    }

    public var body: some View {
        var root: [ElementAttribute] = [.class(ClassName(SheetClass.drawer.css + Self.classFor(edge) + Self.classFor(size)))]
        if let identity { root.append(.id(identity.rootDomID)) }
        if let identity, let onDismiss {
            root.append(contentsOf: identity.wire(onDismiss))
        }
        root.append(.role(.dialog))
        root.append(.aria([.modal(.yes)]))
        var panel: [ElementAttribute] = [
            .sheetClass(SheetClass.drawerPanel),
            .behavior(DismissStack()),
        ]
        if identity != nil { panel.append(.tabindex(-1)) }
        var closeAttrs: [ElementAttribute] = [.sheetClass(SheetClass.drawerClose)]
        if let identity { closeAttrs.append(.id(identity.childID("close"))) }
        closeAttrs.append(.behavior(DismissStack()))
        if let identity { closeAttrs.append(.behavior(DrawerToggle(drawerID: identity.rootDomID))) }
        closeAttrs.append(.aria([.label(RenderContext.currentStrings.close)]))
        return Element(.div, root) {
            if let identity {
                // the scrim is the drawer primitive's: it owns the toggle marker
                // and the focus-return fallback. the styled drawer's scrim
                // predates `aria-hidden`, so the primitive's marker is opted out.
                DrawerScrim(target: identity.rootDomID, class: ClassName(SheetClass.drawerScrim.css), ariaHidden: false)
            }
            Element(.div, panel) {
                if let title {
                    Element(.div, [.sheetClass(SheetClass.drawerHeader)]) {
                        Element(.div, [.sheetClass(SheetClass.drawerTitle)]) { Text(title) }
                        Element(.button, closeAttrs) { Text("×") }
                    }
                }
                Element(.div, [.sheetClass(SheetClass.drawerContent)]) { children }
                if hasFooter {
                    Element(.div, [.sheetClass(SheetClass.drawerFooter)]) { footer }
                }
            }
        }
    }
}

// MARK: WebUI Popover
/// an anchored floating popover with arrow.
@available(*, deprecated, message: "use Popover(class:openSerial:content:)")
public struct WebUIPopover: View {

    public let title: String?
    public let text: String?
    public let side: Placement
    public let children: ViewNode
    /// whether the content block has content — the `!children.isEmpty` branch,
    /// decided once at init.
    public let hasContent: Bool

    /// this component's own class for a shared placement — the four 1.x anchors
    /// keep their bytes; `leading`/`trailing` forward the pattern.
    private static func classFor(_ side: Placement) -> String {
        switch side {
            case .top: return " popover--top"
            case .bottom: return " popover--bottom"
            case .left: return " popover--left"
            case .right: return " popover--right"
            case .leading: return " popover--leading"
            case .trailing: return " popover--trailing"
        }
    }

    public init(title: String? = nil, text: String? = nil, side: Placement = .bottom,
                @ViewBuilder content: () -> ViewNode) {
        let built = content()
        self.title = title; self.text = text; self.side = side
        self.children = built
        self.hasContent = !built.isEmpty
    }

    /// no content: the block yields nothing, so the actions wrapper is absent.
    public init(title: String? = nil, text: String? = nil, side: Placement = .bottom) {
        self.title = title; self.text = text; self.side = side
        self.children = .empty
        self.hasContent = false
    }

    public var body: some View {
        // a styled popover is a CLOSED headless layer: it ships no `data-open`
        // serial and therefore no dismiss marker. opening is a page-level
        // concern (`Popover`'s serial), not this component's state.
        Popover(class: ClassName(SheetClass.popover.css + Self.classFor(side)), openSerial: nil) {
            Element(.span, [.sheetClass(SheetClass.popoverArrow)])
            if let title { Element(.div, [.sheetClass(SheetClass.popoverTitle)]) { Text(title) } }
            if let text { Element(.div, [.sheetClass(SheetClass.popoverText)]) { Text(text) } }
            if hasContent {
                Element(.div, [.sheetClass(SheetClass.popoverActions)]) {
                    children
                }
            }
        }
    }
}

// MARK: WebUI Hover Card
/// a rich card revealed on hover of an anchor.
public struct WebUIHoverCard: View {
    public let name: String
    public let handle: String
    public let bio: String?
    public let meta: [(String, String)]
    public let domain: String
    public let children: ViewNode
    /// whether the content block has content — the `!children.isEmpty` branch,
    /// decided once at init.
    public let hasContent: Bool
    public init(name: String, handle: String, bio: String? = nil, meta: [(String, String)] = [],
                domain: String = "", @ViewBuilder content: () -> ViewNode) {
        let built = content()
        self.name = name; self.handle = handle; self.bio = bio; self.meta = meta
        self.domain = domain; self.children = built
        self.hasContent = !built.isEmpty
    }

    /// no content: the block yields nothing, so the actions wrapper is absent.
    public init(name: String, handle: String, bio: String? = nil, meta: [(String, String)] = [],
                domain: String = "") {
        self.name = name; self.handle = handle; self.bio = bio; self.meta = meta
        self.domain = domain; self.children = .empty
        self.hasContent = false
    }

    public var body: some View {
        var metaNodes: [ViewNode] = []
        for (k, v) in meta {
            metaNodes.append(Element(.span) {
                Text("\(k): ")
                Element(.strong) { Text(v) }
            }.viewNode)
        }
        return Element(.div, [.sheetClass(SheetClass.hovercard)]) {
            Element(.div, [.sheetClass(SheetClass.hovercardBody)]) {
                Element(.div, [.sheetClass(SheetClass.hovercardName)]) { Text(name) }
                Element(.div, [.sheetClass(SheetClass.hovercardHandle)]) { Text(handle) }
                if let bio { Element(.div, [.sheetClass(SheetClass.hovercardBio)]) { Text(bio) } }
                if !meta.isEmpty {
                    Element(.div, [.sheetClass(SheetClass.hovercardMeta)]) {
                        ViewNode.group(metaNodes)
                    }
                }
                if !domain.isEmpty { Element(.div, [.sheetClass(SheetClass.hovercardDomain)]) { Text(domain) } }
                if hasContent {
                    Element(.div, [.sheetClass(SheetClass.hovercardActions)]) {
                        children
                    }
                }
            }
        }
    }
}

// MARK: WebUI Lightbox
/// full-screen image viewer.
public struct WebUILightbox: View {
    public let image: String
    public let caption: String?
    public let count: String?
    /// the identity the frame and its three tools fold out of — a caller-spelled
    /// string or a typed target. when set with `onNavigate` the tools self-wire
    /// (the `prev`, `next` and `close` slots).
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public let onNavigate: EventHandler?
    public init(image: String, caption: String? = nil, count: String? = nil,
                id: String? = nil, onNavigate: EventHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count
        self.identity = id.map(NavChildIdentity.legacy); self.onNavigate = onNavigate
    }

    /// the typed door: one target names the frame, and every tool folds out of it.
    public init(image: String, caption: String? = nil, count: String? = nil,
                target: some DOMTarget, onNavigate: EventHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count
        self.identity = .token(target.token); self.onNavigate = onNavigate
    }

    /// the typed door for a frame named by a declaration site.
    public init(image: String, caption: String? = nil, count: String? = nil,
                target: ElementID, onNavigate: EventHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count
        self.identity = .token(target.token); self.onNavigate = onNavigate
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.lightbox)]
        if let identity, let onNavigate {
            root.append(contentsOf: identity.wire(onNavigate))
        }
        root.append(.role(.dialog))
        root.append(.aria([.modal(.yes)]))
        var prev: [ElementAttribute] = [.sheetClass(SheetClass.lightboxTool)]
        if let identity { prev.append(.id(identity.childID("prev"))) }
        prev.append(.aria([.label(RenderContext.currentStrings.previous)]))
        var next: [ElementAttribute] = [.sheetClass(SheetClass.lightboxTool)]
        if let identity { next.append(.id(identity.childID("next"))) }
        next.append(.aria([.label(RenderContext.currentStrings.next)]))
        var closeAttrs: [ElementAttribute] = [.sheetClass(SheetClass.lightboxClose)]
        if let identity { closeAttrs.append(.id(identity.childID("close"))) }
        closeAttrs.append(.aria([.label(RenderContext.currentStrings.close)]))
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.lightboxStage)]) {
                VoidElement(.img, [
                    .sheetClass(SheetClass.lightboxImg),
                    .src(image),
                    .alt(caption ?? ""),
                ])
            }
            Element(.div, [.sheetClass(SheetClass.lightboxToolbar)]) {
                if let count { Element(.div, [.sheetClass(SheetClass.lightboxCounter)]) { Text(count) } }
                Element(.button, prev) { Text("‹") }
                Element(.button, next) { Text("›") }
                Element(.button, closeAttrs) { Text("×") }
            }
            if let caption { Element(.div, [.sheetClass(SheetClass.lightboxCaption)]) { Text(caption) } }
        }
    }
}

// MARK: WebUI Menu
/// a dropdown menu of actions with optional icons, shortcuts, and dividers.
///
/// `placement` turns the menu root into a client-resolved overlay: the engine
/// promotes it to the top layer, resolves the declared anchor placement against
/// the viewport, and re-resolves it on scroll/resize. `cursor` marks it as a
/// right-click menu: the caller's region carries `data-overlay-context` naming
/// this menu, and the engine opens it at the pointer.
///
/// an item with nested `submenuItems` opens a cascading submenu — the nested
/// panel follows the item as a sibling, the engine opens it on hover or
/// ArrowRight, and the safe triangle keeps it open while the pointer travels
/// diagonally toward it. `submenu` stays the chevron-only flag it always was;
/// an item with nested items is a submenu whether or not that flag is set.
@available(*, deprecated, message: "use Menu(items:target:onSelect:) with .contextMenu(_:)")
public struct WebUIMenu<ActionID: Hashable & Sendable>: View {
    public struct Item: Sendable {
        public let label: String
        public let shortcut: String?
        public let icon: IconName?
        public let disabled: Bool
        /// leading initials chip instead of a glyph.
        public let avatar: String?
        /// muted second line under the label.
        public let hint: String?
        /// marks the item as the current one.
        public let active: Bool
        /// danger treatment.
        public let danger: Bool
        /// opens a submenu; the sheet draws the trailing chevron via `::after`.
        public let submenu: Bool
        /// renders a rule above this item.
        public let dividerBefore: Bool
        /// renders a section label above this item.
        public let section: String?
        /// nested items: when non-empty this item opens a cascading submenu.
        public let submenuItems: [Item]
        /// the typed action this item fires, when the menu was declared with
        /// one. `onAction` receives it; the string door ignores it.
        public let action: ActionID?

        public init(_ label: String, shortcut: String? = nil, icon: IconName? = nil,
                    disabled: Bool = false,
                    avatar: String? = nil, hint: String? = nil, active: Bool = false,
                    danger: Bool = false, submenu: Bool = false,
                    dividerBefore: Bool = false, section: String? = nil,
                    submenuItems: [Item] = [], action: ActionID? = nil) {
            self.label = label; self.shortcut = shortcut; self.icon = icon
            self.disabled = disabled
            self.avatar = avatar; self.hint = hint; self.active = active
            self.danger = danger; self.submenu = submenu
            self.dividerBefore = dividerBefore; self.section = section
            self.submenuItems = submenuItems
            self.action = action
        }

        /// whether this item opens a submenu — the chevron flag or nested items.
        public var hasSubmenu: Bool { submenu || !submenuItems.isEmpty }
    }
    public let items: [Item]
    /// heading above the items.
    public let header: String?
    /// search placeholder; renders a `menu__search` row above the items.
    public let search: String?
    /// panelled treatment (`menu__panel`) for a floating menu.
    public let panel: Bool
    /// stable container id; when set with `onSelect` each item self-wires
    /// (`targetId == "<id>-item-<index>"`).
    public let id: String?
    public let onSelect: EventHandler?
    /// the typed door: the clicked item's declared action, decoded from the
    /// item control id inside the component. a page that declares actions
    /// never parses `targetId` — the item slot it clicked becomes the value
    /// its declaration named. takes precedence over ``onSelect``.
    public let onAction: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])?
    /// declared anchor placement; `nil` keeps the pre-anchor bytes.
    public let placement: AnchorPlacement?
    /// cursor-anchored: the panel opens at the pointer on a right click.
    public let cursor: Bool
    /// one extra class token on the menu root (the context menu's own surface).
    public let extraClass: ClassName?
    public init(items: [Item], id: String? = nil, onSelect: EventHandler? = nil,
                header: String? = nil, search: String? = nil, panel: Bool = false,
                placement: AnchorPlacement? = nil, cursor: Bool = false,
                extraClass: ClassName? = nil,
                onAction: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil) {
        self.items = items; self.id = id; self.onSelect = onSelect
        self.header = header; self.search = search; self.panel = panel
        self.placement = placement; self.cursor = cursor; self.extraClass = extraClass
        self.onAction = onAction
    }

    /// the item slot a menu control id names, or `nil` when the clicked id is
    /// not one of this menu's item controls.
    ///
    /// every item id is `{base}-item-{index}` (a submenu item extends it as
    /// `{base}-item-{index}-sub-item-{n}`), so the slot is the digit run after
    /// the menu's own prefix — the inverse of ``itemAttributes``'s mint, never
    /// a suffix split the caller has to guess.
    private func itemSlot(in target: String, base: String) -> Int? {
        let prefix = base + "-item-"
        guard target.hasPrefix(prefix) else { return nil }
        let digits = target.dropFirst(prefix.count).prefix(while: { $0.isNumber })
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    /// the action a clicked item control names, when the item declared one.
    private func action(forSlot slot: Int) -> ActionID? {
        guard slot >= 0, slot < items.count else { return nil }
        return items[slot].action
    }
    /// one item's attribute bag, in the order a class-based menu pins it:
    /// `class`, `id`, the menuitem role, then `disabled`. an item that opens a
    /// submenu carries its popup pair after the role.
    private func itemAttributes(for item: Item, index: Int, prefix: NavChildIdentity?) -> [ElementAttribute] {
        var cls = SheetClass.menuItem.css
        // one class for one concept: two flags and two parallel css blocks were
        // the same treatment emitted twice.
        if item.danger { cls += " " + SheetClass.menuItemDanger.css }
        if item.active { cls += " " + SheetClass.menuItemActive.css }
        if item.hasSubmenu { cls += " " + SheetClass.menuItemHasSub.css }
        var bag: [ElementAttribute] = [.class(ClassName(cls))]
        if let prefix { bag.append(.id(prefix.childID("item", index))) }
        bag.append(.role(.menuitem))
        // only a real submenu (nested items) declares the popup pair: the
        // chevron-only flag keeps the bytes it always shipped.
        if !item.submenuItems.isEmpty { bag.append(.aria([.hasPopup(.menu), .expanded(.no)])) }
        if item.disabled { bag.append(.flag(.disabled)) }
        return bag
    }

    /// one item's own content, before the submenu panel (when it has one).
    private func itemContent(for item: Item) -> ViewNode {
        .group(itemContentParts(item))
    }

    private func itemContentParts(_ item: Item) -> [ViewNode] {
        var parts: [ViewNode] = []
        if let avatar = item.avatar {
            parts.append(Element(.span, [.sheetClass(SheetClass.menuAvatar)]) {
                Element(.span, [
                    .sheetClass(SheetClass.avatar),
                    .sheetClass(SheetClass.avatarInitials),
                    .sheetClass(SheetClass.avatarSm),
                ]) { Text(avatar) }
            }.viewNode)
        }
        if let icon = item.icon {
            parts.append(Element(.span, [.sheetClass(SheetClass.menuIcon)]) {
                WebUIIcon(icon, size: .small)
            }.viewNode)
        }
        parts.append(Element(.span, [.sheetClass(SheetClass.menuLabel)]) { Text(item.label) }.viewNode)
        if let hint = item.hint { parts.append(Element(.span, [.sheetClass(SheetClass.menuHint)]) { Text(hint) }.viewNode) }
        if let shortcut = item.shortcut { parts.append(Element(.span, [.sheetClass(SheetClass.menuShortcut)]) { Text(shortcut) }.viewNode) }
        return parts
    }

    /// the items, flat plus one nested panel per submenu item. the panel is the
    /// item's next sibling so the engine can find it without an id (and the
    /// menu's id, when present, gives it one for `aria-controls`).
    private func itemNodes(_ items: [Item], prefix: NavChildIdentity?) -> [ViewNode] {
        var nodes: [ViewNode] = []
        for (index, item) in items.enumerated() {
            if let section = item.section { nodes.append(Element(.span, [.sheetClass(SheetClass.menuSection)]) { Text(section) }.viewNode) }
            if item.dividerBefore { nodes.append(Element(.div, [.sheetClass(SheetClass.menuDivider)]).viewNode) }
            nodes.append(Element(.button, itemAttributes(for: item, index: index, prefix: prefix)) {
                itemContent(for: item)
            }.viewNode)
            guard !item.submenuItems.isEmpty else { continue }
            let subPrefix = prefix?.child("sub", index)
            var attrs: [ElementAttribute] = [
                .sheetClass(SheetClass.menu),
                .sheetClass(SheetClass.menuPanel),
                .sheetClass(SheetClass.menuSubmenu),
            ]
            if let subPrefix { attrs.append(.id(subPrefix.rootDomID)) }
            attrs.append(.role(.menu))
            attrs.append(.data(name: "submenu-for", value: prefix?.childID("item", index) ?? ""))
            attrs.append(.data(name: "anchor", value: "right start 0 flip 8"))
            nodes.append(Element(.div, attrs) {
                .group(itemNodes(item.submenuItems, prefix: subPrefix))
            }.viewNode)
        }
        return nodes
    }

    public var body: some View {
        // the menu root is the click container: the routing pair carries the
        // menu's own id, which is what a caller keys `targetId` on. the binding
        // is built only when both halves are present, exactly as before.
        var binding: ControlBinding?
        if let id, let onAction {
            binding = ControlBinding(id: ComponentID(id), event: .click, outcome: { event in
                guard let target = event.targetID, let slot = itemSlot(in: target, base: id),
                      let action = action(forSlot: slot) else { return .fragments([]) }
                return .fragments(await onAction(ElementRef.stable(id), action))
            })
        } else if let id, let onSelect {
            binding = ControlBinding(id: ComponentID(id), event: .click, outcome: { event in
                .fragments(await onSelect(event))
            })
        }
        var className = SheetClass.menu.css + (panel ? " " + SheetClass.menuPanel.css : "")
        if let extraClass { className += " " + extraClass.value }
        let menu = Menu(
            id: id,
            class: ClassName(className),
            openSerial: nil,
            roving: false,
            control: binding
        ) {
            if let header { Element(.div, [.sheetClass(SheetClass.menuHeader)]) { Text(header) } }
            if let search {
                Element(.div, [.sheetClass(SheetClass.menuSearch)]) {
                    VoidElement(.input, [.type("search"), .placeholder(search), .aria([.label(search)])])
                }
            }
            // the item ids fold out of the menu's own id. both doors exist:
            // the legacy string handler sees `targetId`, the typed `onAction`
            // decodes the same id back into the item's declared action.
            ViewNode.group(itemNodes(items, prefix: id.map(NavChildIdentity.legacy)))
        }
        var node = menu.viewNode
        if let placement {
            var attrs: [ElementAttribute] = [.behavior(placement)]
            if cursor { attrs.append(.data(name: "anchor-cursor", value: "")) }
            node = node.adding(attributes: attrs)
        }
        return node
    }
}

// MARK: WebUI Context Menu
/// a right-click context menu (a .menu with the context modifier).
///
/// `placement` makes it a cursor-anchored overlay: the menu root carries the
/// declared placement plus the cursor marker, the caller's region carries
/// `data-overlay-context` naming this menu's id, and the engine opens it at the
/// pointer. `nil` keeps the static surface the component always rendered.
@available(*, deprecated, message: "use Menu(items:target:onSelect:) with .contextMenu(_:)")
public struct WebUIContextMenu<ActionID: Hashable & Sendable>: View {
    public let items: [WebUIMenu<ActionID>.Item]
    /// stable container id; when set with `onSelect` the inner menu self-wires
    /// each item (`targetId == "<id>-item-<index>"`).
    public let id: String?
    public let onSelect: EventHandler?
    /// the typed action door the inner menu decodes, forwarded verbatim.
    public let onAction: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])?
    /// declared cursor placement; `nil` keeps the pre-anchor bytes.
    public let placement: AnchorPlacement?
    public init(items: [WebUIMenu<ActionID>.Item], id: String? = nil, onSelect: EventHandler? = nil,
                placement: AnchorPlacement? = nil,
                onAction: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil) {
        self.items = items; self.id = id; self.onSelect = onSelect
        self.placement = placement
        self.onAction = onAction
    }

    @ViewBuilder
    public var body: some View {
        if let placement {
            // cursor mode: one menu element is the surface and the layer, so a
            // closed menu is hidden by the engine instead of leaving the
            // wrapper's empty panel on screen.
            WebUIMenu<ActionID>(items: items, id: id, onSelect: onSelect, placement: placement,
                      cursor: true, extraClass: ClassName(SheetClass.contextMenu.css), onAction: onAction)
        } else {
            Element(.div, [.sheetClass(SheetClass.contextMenu)]) {
                WebUIMenu<ActionID>(items: items, id: id, onSelect: onSelect, onAction: onAction)
            }
        }
    }
}

// MARK: WebUI Dropdown
/// a trigger with an attached options panel.
///
/// the trigger **is** the click boundary. the wrapper is layout only — it
/// carries no routing attributes — so the element the engine resolves as the
/// component (the nearest `data-component-id`) is the same element a caller
/// sees and keys their handler on. putting the boundary on the wrapper while
/// the button carries `id + "-trigger"` instead makes every click report
/// `event.data["targetId"] == "<id>-trigger"`, and a caller keyed on the real
/// id never hears it.
///
/// two ways to supply the trigger:
///
/// - ``init(_:id:onSelect:isOpen:content:)`` renders a text trigger — the
///   label and the chevron — inside the button that is the boundary;
/// - ``init(id:onSelect:isOpen:trigger:panel:)`` takes the trigger as views and
///   renders them **verbatim**: no wrapper button, no injected chevron, no
///   injected attributes, so a caller's own typed control keeps its exact
///   markup, its own `id`, and its own handle. (wrapping a caller's `<button>`
///   in the component's `<button>` would also be invalid html.)
///
/// the panel is open only when ``isOpen`` says so: this framework is
/// server-driven, nothing in the client runtime toggles a dropdown, so opening
/// and closing is a render that flips one bool — not client state, not an
/// animation.
///
/// `placement` opts the dropdown into the client-side anchor engine: the
/// component-rendered trigger carries `data-overlay-trigger`, `aria-haspopup`,
/// `aria-controls` and `aria-expanded`, the panel carries the declared
/// ``AnchorPlacement`` and `data-overlay-open-class="dropdown--open"`, and a
/// click toggles the layer locally — no WebSocket frame is dispatched for the
/// toggle. `isOpen` still seeds the initial state, so a server render can open
/// the dropdown once and the client owns it from there. `nil` keeps the
/// pre-anchor bytes and the server-wired trigger.
///
/// in placement mode the trigger's click is the toggle boundary, so `onSelect`
/// is not registered for it: a toggle that round-trips would contradict the
/// zero-frame contract. items inside the panel route as they always did. the
/// caller-trigger form emits its trigger verbatim, so it cannot carry the
/// toggle wiring — apply ``OverlayTrigger`` to that trigger yourself.
public struct WebUIDropdown: View {
    /// the component-rendered trigger's label; `nil` when the caller supplies
    /// ``triggerViews`` instead.
    public let trigger: String?
    /// the caller-rendered trigger, emitted verbatim in place of the button;
    /// the empty node for the label form.
    public let triggerViews: ViewNode
    /// which init built this value: the label form renders the component's own
    /// button, the view form emits the caller's trigger verbatim. this replaces
    /// `triggerViews.isEmpty`, the branch that used to decide it.
    public let hasTriggerViews: Bool
    /// server state: `true` adds `dropdown--open` to the wrapper and
    /// `aria-expanded="true"` to a component-rendered trigger — the pair that
    /// makes `.dropdown--open .dropdown__panel` paint.
    public let isOpen: Bool
    public let children: ViewNode
    /// stable component id; when set with `onSelect` the trigger carries both
    /// `id="<id>"` and `data-component-id="<id>"` — no `-trigger` suffix, so
    /// the id the engine dispatches to is the id the caller keyed on.
    public let id: String?
    public let onSelect: EventHandler?
    /// declared anchor placement; `nil` keeps the server-driven bytes.
    public let placement: AnchorPlacement?

    /// a component-rendered text trigger: `trigger` plus the chevron, inside
    /// the button that is the click boundary.
    public init(_ trigger: String, id: String? = nil, onSelect: EventHandler? = nil,
                isOpen: Bool = false, placement: AnchorPlacement? = nil,
                @ViewBuilder content: () -> ViewNode) {
        self.trigger = trigger; self.triggerViews = .empty
        self.hasTriggerViews = false
        self.isOpen = isOpen; self.id = id; self.onSelect = onSelect
        self.placement = placement
        self.children = content()
    }

    /// a caller-rendered trigger.
    ///
    /// `trigger`'s views are emitted untouched and are their own boundary:
    /// give them an `id`/`data-component-id`/`aria-*` and the engine dispatches
    /// exactly that id. pass `id:` + `onSelect:` only when the framework should
    /// register the handler too — this form emits no attributes of its own, so
    /// the markup carrying the matching `data-component-id` stays the caller's.
    public init(id: String? = nil, onSelect: EventHandler? = nil, isOpen: Bool = false,
                placement: AnchorPlacement? = nil,
                @ViewBuilder trigger: () -> ViewNode,
                @ViewBuilder panel: () -> ViewNode) {
        let builtTrigger = trigger()
        self.trigger = nil; self.triggerViews = builtTrigger
        self.hasTriggerViews = !builtTrigger.isEmpty
        self.isOpen = isOpen; self.id = id; self.onSelect = onSelect
        self.placement = placement
        self.children = panel()
        // register-only: the caller owns the attributes, so the canonical
        // routing string is discarded and only the registration is kept.
        if placement == nil, let id, let onSelect, var context = RenderContext.current {
            context.register(handler: onSelect, for: ComponentID(id))
        }
    }

    public var body: some View {
        let identity = id.map(NavChildIdentity.legacy)
        let panelID = placement.flatMap { _ in identity?.childID("panel") }
        let root: [ElementAttribute] = [.class(ClassName(SheetClass.dropdown.css + (isOpen ? " " + SheetClass.dropdownOpen.css : "")))]

        var triggerAttrs: [ElementAttribute] = []
        if !hasTriggerViews {
            triggerAttrs.append(.sheetClass(SheetClass.dropdownTrigger))
            if let id {
                triggerAttrs.append(.id(id))
                if placement == nil {
                    triggerAttrs.append(contentsOf: wiredControlAttributeList(id: id, event: .click, handler: onSelect))
                }
            }
            if placement != nil {
                if let panelID {
                    triggerAttrs.append(.data(name: "overlay-trigger", value: panelID))
                    triggerAttrs.append(.aria([.hasPopup(.menu)]))
                    triggerAttrs.append(.aria([.controls(panelID)]))
                } else {
                    triggerAttrs.append(.data(name: "overlay-trigger", value: ""))
                    triggerAttrs.append(.aria([.hasPopup(.menu)]))
                }
            }
            // expanded only while open: a closed dropdown keeps the bytes it
            // shipped before this state existed, and its panel is out of the
            // accessibility tree either way (display: none). a placement
            // declares the toggle contract, so its closed state spells `false`.
            if isOpen {
                triggerAttrs.append(.aria([.expanded(.yes)]))
            } else if placement != nil {
                triggerAttrs.append(.aria([.expanded(.no)]))
            }
        }

        // the panel's open tag: the declared placement and the wrapper class the
        // engine toggles, only when a placement was declared.
        var panelAttrs: [ElementAttribute] = [.sheetClass(SheetClass.dropdownPanel)]
        if let placement {
            if let panelID { panelAttrs.append(.id(panelID)) }
            panelAttrs.append(.behavior(placement))
            panelAttrs.append(.data(name: "overlay-open-class", value: "dropdown--open"))
        }

        return Element(.div, root) {
            if hasTriggerViews {
                // the caller's trigger is emitted verbatim, before the panel opens.
                triggerViews
            } else {
                Element(.button, triggerAttrs) {
                    Text(trigger ?? "")
                    Element(.span, [.sheetClass(SheetClass.dropdownChevron)]) { Text("▾") }
                }
            }
            Element(.div, panelAttrs) {
                children
            }
        }
    }
}

// MARK: WebUI ComboBox
/// an autocomplete input with an options panel.
public struct WebUIComboBox: View {
    public struct Option: Sendable {
        public let label: String
        public let value: String
        public let selected: Bool
        public init(_ label: String, value: String? = nil, selected: Bool = false) {
            self.label = label; self.value = value ?? label; self.selected = selected
        }
    }
    public let placeholder: String
    public let options: [Option]
    public let emptyMessage: String
    /// the identity the options derive from — a caller-spelled string or a
    /// typed target. when set with `onChange` each option self-wires.
    let identity: NavChildIdentity?
    public let onChange: EventHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = id.map(NavChildIdentity.legacy); self.onChange = onChange
    }

    /// the typed door: one target names the box, and every option folds out of it.
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                target: some DOMTarget, onChange: EventHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = .token(target.token); self.onChange = onChange
    }

    /// the typed door for a box named by a declaration site.
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                target: ElementID, onChange: EventHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = .token(target.token); self.onChange = onChange
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.combo)]
        if let identity {
            root.append(contentsOf: identity.wire(onChange))
        }
        root.append(.behavior(FilterList()))
        var optionNodes: [ViewNode] = []
        for (index, option) in options.enumerated() {
            var cls = SheetClass.comboOption.css
            if option.selected { cls += " " + SheetClass.comboOptionSelected.css }
            var attrs: [ElementAttribute] = [.class(ClassName(cls))]
            if let identity { attrs.append(.id(identity.childID("opt", index))) }
            attrs.append(.tabindex(-1))
            attrs.append(.role(.option))
            attrs.append(.aria([.selected(option.selected ? .yes : .no)]))
            optionNodes.append(Element(.div, attrs) { Text(option.label) }.viewNode)
        }
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.comboInput)]) {
                VoidElement(.input, [.type("text"), .placeholder(placeholder)])
                Element(.span, [.sheetClass(SheetClass.dropdownChevron)]) { Text("▾") }
            }
            Element(.div, [.sheetClass(SheetClass.comboPanel), .behavior(DismissStack()), .behavior(Roving())]) {
                if options.isEmpty {
                    Element(.div, [.sheetClass(SheetClass.comboEmpty)]) { Text(emptyMessage) }
                }
                ViewNode.group(optionNodes)
            }
        }
    }
}

// MARK: WebUI Command Palette
/// a searchable command palette.
public struct WebUICommandPalette: View {
    public struct Command: Sendable {
        public let label: String
        public let group: String
        public let shortcut: String?
        public init(_ label: String, group: String = "", shortcut: String? = nil) {
            self.label = label; self.group = group; self.shortcut = shortcut
        }
    }
    public let commands: [Command]
    public let placeholder: String
    public let footer: String?
    /// the identity the command rows derive from — a caller-spelled string or a
    /// typed target. when set with `onSelect` each command self-wires.
    let identity: NavChildIdentity?
    public let onSelect: EventHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                id: String? = nil, onSelect: EventHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the palette, and every command row
    /// folds out of it.
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                target: some DOMTarget, onSelect: EventHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a palette named by a declaration site.
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                target: ElementID, onSelect: EventHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.commandPalette)]
        if let identity {
            root.append(contentsOf: identity.wire(onSelect))
        }
        root.append(.behavior(DismissStack()))
        root.append(.behavior(FilterList()))
        root.append(.role(.dialog))
        root.append(.aria([.modal(.yes)]))
        let groupsOrdered = commands.map(\.group).filter { !$0.isEmpty }.uniquePreservingOrder
        var cmdIndex = 0
        var groupNodes: [ViewNode] = []
        for group in groupsOrdered {
            var cmdNodes: [ViewNode] = []
            for c in commands where c.group == group {
                var attrs: [ElementAttribute] = [.sheetClass(SheetClass.commandPaletteItem)]
                if let identity { attrs.append(.id(identity.childID("cmd", cmdIndex))) }
                attrs.append(.tabindex(-1))
                cmdNodes.append(Element(.div, attrs) {
                    Element(.span, [.sheetClass(SheetClass.commandPaletteItemLabel)]) { Text(c.label) }
                    if let sc = c.shortcut { Element(.kbd) { Text(sc) } }
                }.viewNode)
                cmdIndex += 1
            }
            groupNodes.append(Element(.div, [.sheetClass(SheetClass.commandPaletteGroup)]) {
                Element(.div, [.sheetClass(SheetClass.commandPaletteGroupLabel)]) { Text(group) }
                ViewNode.group(cmdNodes)
            }.viewNode)
        }
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.commandPaletteInput)]) {
                VoidElement(.input, [.type("text"), .placeholder(placeholder)])
            }
            Element(.div, [.sheetClass(SheetClass.commandPaletteResults), .behavior(Roving())]) {
                ViewNode.group(groupNodes)
            }
            if let footer { Element(.div, [.sheetClass(SheetClass.commandPaletteFooter)]) { Text(footer) } }
        }
    }
}

private extension Array where Element: Hashable {
    var uniquePreservingOrder: [Element] {
        var seen = Set<Element>(); var out: [Element] = []
        for e in self where seen.insert(e).inserted { out.append(e) }
        return out
    }
}

// MARK: WebUI Separator
/// a rule between or across content. the sheet's divider family carries four
/// shapes: plain, strong, vertical, and a labelled rule. the label form is the
/// two-line pair (text between the lines, e.g. "or"); the glyph form puts an
/// icon badge on the line itself.
@available(*, deprecated, message: "use Divider() for a plain rule, or Div { } with the divider classes for the labelled and glyph shapes")
public struct WebUISeparator: View {

    public let orientation: Axis
    /// text rendered between two lines. ignored when `icon` is set.
    public let label: String?
    /// glyph rendered on the line. wins over `label`.
    public let icon: IconName?
    public let strong: Bool

    public init(
        _ label: String? = nil,
        orientation: Axis = .horizontal,
        icon: IconName? = nil,
        strong: Bool = false
    ) {
        self.orientation = orientation
        self.label = label
        self.icon = icon
        self.strong = strong
    }

    @ViewBuilder
    public var body: some View {
        if orientation == .vertical {
            Element(.div, [
                .sheetClass(SheetClass.divider),
                .sheetClass(SheetClass.dividerVertical),
                .role(.separator),
                .aria([.orientation(.vertical)]),
            ]) { EmptyView() }
        } else if let icon {
            Element(.div, [
                .class(ClassName(SheetClass.divider.css + " " + SheetClass.dividerIcon.css + (strong ? " " + SheetClass.dividerStrong.css : ""))),
                .role(.separator),
            ]) {
                Element(.span, [.sheetClass(SheetClass.dividerLabel)]) {
                    WebUIIcon(icon, size: .slot)
                }
            }
        } else if let label {
            Element(.div, [
                .sheetClass(SheetClass.dividerDivider),
                .role(.separator),
            ]) {
                Element(.span, [.sheetClass(SheetClass.dividerDividerLabel)]) { Text(label) }
            }
        } else {
            Element(.div, [
                .class(ClassName(SheetClass.divider.css + (strong ? " " + SheetClass.dividerStrong.css : ""))),
                .role(.separator),
            ]) { EmptyView() }
        }
    }
}

// MARK: WebUI Kbd
/// a keyboard key or combination. one key renders bare; several render as a
/// combo whose keys sit adjacently (the macOS convention, `⌘K`) or with a
/// separator glyph between them (`separator: "+"`).
public struct WebUIKbd: View {

    public let keys: [String]
    public let size: ControlSize
    /// glyph placed between keys. `nil` places them adjacently without one.
    public let separator: String?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "kbd--sm"
            case .md: return ""
            case .lg: return "kbd--lg"
            case .xl: return "kbd--xl"
        }
    }

    public init(_ key: String, size: ControlSize = .md) {
        self.keys = [key]
        self.size = size
        self.separator = nil
    }

    public init(_ keys: [String], size: ControlSize = .md, separator: String? = nil) {
        self.keys = keys
        self.size = size
        self.separator = separator
    }

    private func keyNode(_ key: String) -> ViewNode {
        // kbd appends the size class after the base class, so an empty mapping
        // means no trailing space — the shape the 1.x raw values encoded.
        let kbdSize = Self.classFor(size)
        let sizeClass = kbdSize.isEmpty ? "" : " \(kbdSize)"
        return Element(.kbd, [.class(ClassName(SheetClass.kbd.css + sizeClass))]) { Text(key) }.viewNode
    }

    @ViewBuilder
    public var body: some View {
        if keys.count > 1 {
            Element(.span, [.sheetClass(SheetClass.kbdCombo)]) {
                for (index, key) in keys.enumerated() {
                    if index > 0, let separator, !separator.isEmpty {
                        Element(.span, [.sheetClass(SheetClass.kbdSep)]) { Text(separator) }
                    }
                    keyNode(key)
                }
            }
        } else {
            keyNode(keys.first ?? "")
        }
    }
}


// MARK: WebUI Scroll Top
/// a floating back-to-top affordance. `progress` (0...1) adds the ring around
/// it, reusing the circular-progress classes the sheet already styles for
/// `scroll-top--ring`. position it against a `position: relative` ancestor.
public struct WebUIScrollTop: View {
    /// 0...1 scroll progress; `nil` renders the icon-only button.
    public let progress: Double?
    public let icon: IconName
    public let label: String
    public let id: String?
    public let onTap: EventHandler?
    /// the element id the affordance scrolls to. `nil` is the document top —
    /// the affordance's own promise — carried as the empty `data-scroll-to`
    /// value the engine reads as the window.
    public let scrollToID: String?

    public init(
        progress: Double? = nil,
        icon: IconName = .arrowUp,
        label: String = WebUIStrings.english.backToTop,
        id: String? = nil,
        onTap: EventHandler? = nil,
        scrollToID: String? = nil
    ) {
        self.progress = progress
        self.icon = icon
        self.label = label
        self.id = id
        self.onTap = onTap
        self.scrollToID = scrollToID
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attrs: String
        if let id, let onTap {
            attrs = wiredControlAttributes(id: id, event: .click, handler: onTap)
        } else {
            attrs = ""
        }
        var html = "<button class=\"scroll-top\(progress != nil ? " scroll-top--ring" : "")\" type=\"button\"" + Aria.label(label).render()
        if let id { html += " id=\"\(htmlEscape(id))\"" }
        html += attrs + ScrollTo(id: scrollToID ?? "").serializedAttribute + ">"
        if let progress {
            let clamped = progress < 0 ? 0 : (progress > 1 ? 1 : progress)
            let offset = webuiFixedPoint((1 - clamped) * 100, places: 1)
            html += "<svg class=\"scroll-top__ring\" viewBox=\"0 0 36 36\"" + Aria.hidden(.yes).render() + ">"
            html += "<circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/>"
            html += "<circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"\(offset)\"/>"
            html += "</svg>"
        }
        html += "<span class=\"scroll-top__icon\">" + WebUIIcon(icon, size: .medium).markup.html + "</span>"
        html += "</button>"
        buffer.append(html)
    }
}
