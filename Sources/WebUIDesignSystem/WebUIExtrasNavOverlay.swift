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
	func wire(_ handler: OutcomeHandler?, event: HTMLEvent = .click) -> [ElementAttribute] {
		switch self {
			case .legacy(let base):
				return wiredControlAttributeList(id: base, event: event, outcome: handler)
			case .token(let token):
				return wiredControlAttributeList(token: token, event: event, outcome: handler)
		}
	}

	/// the multi-event routing pair this identity wires — none without a handler.
	/// one component can listen to several events (`data-events`): the combo
	/// listens to its option clicks and its field's input, so the server owns
	/// the filtering (WA-15 retired the client filter shard).
	func wire(_ handler: OutcomeHandler?, events: [HTMLEvent]) -> [ElementAttribute] {
		switch self {
			case .legacy(let base):
				return wiredControlAttributeList(id: base, events: events, outcome: handler)
			case .token(let token):
				return wiredControlAttributeList(token: token, events: events, outcome: handler)
		}
	}
}

// ============================================================================
// MARK: - Navigation & chrome extras
// ============================================================================

// MARK: WebUI Bottom Nav
/// mobile bottom navigation bar with icons, labels, and badges.
///
/// `landmark` picks the outer landmark: `.nav` (the default) is a
/// `<nav aria-label="Primary">`, `.group` is a `<div role="group">` for a bar
/// that is not the page's primary navigation landmark. in the `.group` form an
/// active item announces `aria-current="page"`; items may carry a real `href`
/// (sanitized through `sanitizeURL` like every other link) instead of `#`.
public struct WebUIBottomNav: View {
    /// the outer landmark the bar renders as.
    public enum Landmark: String, Sendable {
        /// `<nav>` — the historical landmark, byte-identical to 15.0.
        case nav
        /// `<div role="group">` — a bar that is not a navigation landmark.
        case group
    }

    public struct Item: Sendable {
        public let label: String
        public let icon: IconName
        public let badge: String?
        /// the item's real destination; `nil` keeps the historical `#`.
        public let href: String?
        public let active: Bool
        public init(_ label: String, icon: IconName, badge: String? = nil, href: String? = nil, active: Bool = false) {
            self.label = label; self.icon = icon; self.badge = badge; self.href = href; self.active = active
        }
    }
    public let items: [Item]
    /// the outer landmark: `.nav` default, `.group` emits `<div role="group">`.
    public let landmark: Landmark
    /// the identity the items derive from — a caller-spelled string or a typed
    /// target. when set with `onSelect` each item self-wires.
    let identity: NavChildIdentity?
    public let onSelect: OutcomeHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(items: [Item], landmark: Landmark = .nav, id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.items = items; self.landmark = landmark; self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the bar, and every item folds out of it.
    public init(items: [Item], landmark: Landmark = .nav, target: some DOMTarget, onSelect: OutcomeHandler? = nil) {
        self.items = items; self.landmark = landmark; self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a bar named by a declaration site.
    public init(items: [Item], landmark: Landmark = .nav, target: ElementID, onSelect: OutcomeHandler? = nil) {
        self.items = items; self.landmark = landmark; self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.bottomNav)]
        if let identity {
            root.append(contentsOf: identity.wire(onSelect))
        }
        if landmark == .group {
            root.append(.role(.group))
        }
        root.append(.aria([.label(RenderContext.currentStrings.primary)]))
        var itemNodes: [ViewNode] = []
        for (index, item) in items.enumerated() {
            var attrs: [ElementAttribute] = [
                .class(ClassName(SheetClass.bottomNavItem.css + (item.active ? " " + SheetClass.bottomNavItemActive.css : ""))),
            ]
            if let identity { attrs.append(.id(identity.childID("item", index))) }
            attrs.append(.href(item.href ?? "#"))
            if item.active, landmark == .group {
                attrs.append(.aria([.current(.page)]))
            }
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
        return Element(landmark == .group ? .div : .nav, root) {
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
    public let onTap: OutcomeHandler?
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
                size: ControlSize = .md, extended: Bool = false, id: String? = nil, onTap: OutcomeHandler? = nil) {
        self.label = label; self.icon = icon; self.tone = tone
        self.size = size; self.extended = extended; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        var classes = SheetClass.fab.css + Self.classFor(tone) + Self.classFor(size)
        if extended { classes += " " + SheetClass.fabExtended.css }
        var root: [ElementAttribute] = [.class(ClassName(classes))]
        if let id {
            root.append(.id(id))
            root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onTap))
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
    public let onSelect: OutcomeHandler?
    public init(_ label: String, caret: Bool = true, id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.label = label; self.caret = caret; self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the group, and both segments fold out of it.
    public init(_ label: String, caret: Bool = true, target: some DOMTarget, onSelect: OutcomeHandler? = nil) {
        self.label = label; self.caret = caret; self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a group named by a declaration site.
    public init(_ label: String, caret: Bool = true, target: ElementID, onSelect: OutcomeHandler? = nil) {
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

// MARK: Scrollspy Anchor
/// a section that a ``WebUIToc`` can link to and that can render itself with
/// the matching DOM `id`: one value drives both the section's `<section id>`
/// and the table-of-contents `href="#..."`, so the two can never drift.
///
/// a string-backed enum conforms by declaring `anchorLabel`; its raw value is
/// the fragment slug unless it overrides `fragmentSlug`.
public protocol ScrollspyAnchor: AnchorScope {
    /// the label the table of contents shows for this section.
    var anchorLabel: String { get }
}

public extension ScrollspyAnchor where Self: RawRepresentable, RawValue == String {
    /// a string-backed enum's raw value is its fragment slug.
    var fragmentSlug: String { rawValue }
}

public extension View {
    /// wrap this content in a `<section>` whose DOM `id` is the anchor's
    /// fragment slug — the exact `#fragment` a ``WebUIToc(title:anchors:)``
    /// built from the same anchor links to.
    func scrollSection<Anchor: ScrollspyAnchor>(_ anchor: Anchor) -> some View {
        Element(.section, [
            .anchorID(anchor.fragmentSlug),
            .aria([.label(anchor.anchorLabel)]),
        ]) {
            self.viewNode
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

    /// the coupled door: one `ScrollspyAnchor` per section renders the row's
    /// label and its `href="#<fragmentSlug>"`; `active` names the section
    /// currently in force.
    public init<Anchor: ScrollspyAnchor>(
        title: String = WebUIStrings.english.onThisPage,
        anchors: [Anchor],
        active: Anchor? = nil
    ) {
        self.title = title
        self.entries = anchors.map { anchor in
            Entry(anchor.anchorLabel, href: "#" + anchor.fragmentSlug, active: active == anchor)
        }
    }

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
    public let onToggle: OutcomeHandler?
    public init(items: [Item], appearance: Appearance = .default_, id: String? = nil, onToggle: OutcomeHandler? = nil) {
        self.items = items; self.appearance = appearance; self.identity = id.map(NavChildIdentity.legacy); self.onToggle = onToggle
    }

    /// the typed door: one target names the accordion, and every header folds out of it.
    public init(items: [Item], appearance: Appearance = .default_, target: some DOMTarget, onToggle: OutcomeHandler? = nil) {
        self.items = items; self.appearance = appearance; self.identity = .token(target.token); self.onToggle = onToggle
    }

    /// the typed door for an accordion named by a declaration site.
    public init(items: [Item], appearance: Appearance = .default_, target: ElementID, onToggle: OutcomeHandler? = nil) {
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
    public let onSelect: OutcomeHandler?
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.title = title; self.sub = sub; self.actions = actions; self.cancel = cancel
        self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the sheet, and every row folds out of it.
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                target: some DOMTarget, onSelect: OutcomeHandler? = nil) {
        self.title = title; self.sub = sub; self.actions = actions; self.cancel = cancel
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a sheet named by a declaration site.
    public init(title: String? = nil, sub: String? = nil, actions: [Action], cancel: String = WebUIStrings.english.cancel,
                target: ElementID, onSelect: OutcomeHandler? = nil) {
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
    /// the accessible name of the modal dialog. nil falls back to `caption`,
    /// then to the localized image-viewer string.
    public let label: String?
    /// when true the frame is a native `<dialog>`: `.lightbox--modal` plus the
    /// `data-dialog` driver hook, so the browser supplies Escape, focus
    /// containment, an inert background and `::backdrop`. the browser owns the
    /// `role="dialog"` and modal semantics — the component adds neither.
    public let modal: Bool
    /// the identity the frame and its three tools fold out of — a caller-spelled
    /// string or a typed target. when set with `onNavigate` the tools self-wire
    /// (the `prev`, `next` and `close` slots).
    let identity: NavChildIdentity?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public let onNavigate: OutcomeHandler?
    public init(image: String, caption: String? = nil, count: String? = nil,
                label: String? = nil, modal: Bool = false, id: String? = nil,
                onNavigate: OutcomeHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count; self.label = label
        self.modal = modal
        self.identity = id.map(NavChildIdentity.legacy); self.onNavigate = onNavigate
    }

    /// the typed door: one target names the frame, and every tool folds out of it.
    public init(image: String, caption: String? = nil, count: String? = nil,
                label: String? = nil, modal: Bool = false, target: some DOMTarget,
                onNavigate: OutcomeHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count; self.label = label
        self.modal = modal
        self.identity = .token(target.token); self.onNavigate = onNavigate
    }

    /// the typed door for a frame named by a declaration site.
    public init(image: String, caption: String? = nil, count: String? = nil,
                label: String? = nil, modal: Bool = false, target: ElementID,
                onNavigate: OutcomeHandler? = nil) {
        self.image = image; self.caption = caption; self.count = count; self.label = label
        self.modal = modal
        self.identity = .token(target.token); self.onNavigate = onNavigate
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.lightbox)]
        if modal { root.append(.sheetClass(SheetClass.lightboxModal)) }
        if let identity, let onNavigate {
            root.append(contentsOf: identity.wire(onNavigate))
        }
        if modal {
            root.append(.behavior(name: "data-dialog", value: ""))
            root.append(.aria([.label(label ?? caption ?? RenderContext.currentStrings.imageViewer)]))
            if let identity {
                root.append(.behavior(name: "data-dialog-close", value: identity.childID("close")))
            }
        } else {
            // the non-modal frame keeps the legacy `role="dialog"` +
            // `aria-modal="true"` bytes for compatibility with the pre-native
            // rendering; it is not a browser-managed modal (no focus trap, no
            // inert background), so a real modal uses `modal: true` and a native
            // `<dialog data-dialog>`. API.md documents these exact bytes.
            root.append(.role(.dialog))
            root.append(.aria([.modal(.yes)]))
        }
        var prev: [ElementAttribute] = [.sheetClass(SheetClass.lightboxTool)]
        if let identity { prev.append(.id(identity.childID("prev"))) }
        prev.append(.aria([.label(RenderContext.currentStrings.previous)]))
        var next: [ElementAttribute] = [.sheetClass(SheetClass.lightboxTool)]
        if let identity { next.append(.id(identity.childID("next"))) }
        next.append(.aria([.label(RenderContext.currentStrings.next)]))
        var closeAttrs: [ElementAttribute] = [.sheetClass(SheetClass.lightboxClose)]
        if let identity { closeAttrs.append(.id(identity.childID("close"))) }
        closeAttrs.append(.aria([.label(RenderContext.currentStrings.close)]))
        return Element(modal ? .dialog : .div, root) {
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
                if modal && onNavigate == nil {
                    // zero-js close: `method="dialog"` closes the nearest dialog
                    // without a request, so the reader can dismiss with no handler.
                    Element(.form, [.custom(name: "method", value: "dialog")]) {
                        Element(.button, closeAttrs) { Text("×") }
                    }
                } else {
                    Element(.button, closeAttrs) { Text("×") }
                }
            }
            if let caption { Element(.div, [.sheetClass(SheetClass.lightboxCaption)]) { Text(caption) } }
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
/// server-driven, so the plain door opens and closes by rendering a flipped
/// bool — not client state.
///
/// `placement` makes the dropdown an anchored native popover (the contract
/// ``WebUIComboBox`` uses): the panel carries `popover`, the id the trigger's
/// `popovertarget` names, the declared ``AnchorPlacement`` as `data-anchor`,
/// and — while `isOpen` — the bare `data-popover` server-open marker the boot
/// bridge maps onto `showPopover()`; the component-rendered trigger carries
/// `popovertarget`, `aria-haspopup`, `aria-controls` and `aria-expanded`. the
/// browser owns the top layer, light dismiss and Escape, the anchor bridge
/// places the panel against its invoker (the trigger), and no WebSocket frame
/// is dispatched for the toggle. `isOpen` is the server-open state. `nil`
/// keeps the pre-anchor bytes and the server-wired trigger.
///
/// in placement mode the trigger is the popover's invoker and `onSelect` is not
/// registered for it: a wired click would round-trip what the browser owns.
/// items inside the panel route as they always did. the caller-trigger form
/// emits its trigger verbatim, so it injects nothing into it — give that
/// trigger `NativePrimitiveAttributes.popoverTarget(panelID)` yourself (the
/// panel id is `<id>-panel`, or `webui-dropdown-panel` when no id is named).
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
    /// makes `.dropdown--open .dropdown__panel` paint — and, in placement mode,
    /// the `data-popover` marker that opens the native panel at boot.
    public let isOpen: Bool
    public let children: ViewNode
    /// stable component id; when set with `onSelect` the trigger carries both
    /// `id="<id>"` and `data-component-id="<id>"` — no `-trigger` suffix, so
    /// the id the engine dispatches to is the id the caller keyed on.
    public let id: String?
    public let onSelect: OutcomeHandler?
    /// declared anchor placement; `nil` keeps the server-driven bytes.
    public let placement: AnchorPlacement?

    /// a component-rendered text trigger: `trigger` plus the chevron, inside
    /// the button that is the click boundary.
    public init(_ trigger: String, id: String? = nil, onSelect: OutcomeHandler? = nil,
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
    public init(id: String? = nil, onSelect: OutcomeHandler? = nil, isOpen: Bool = false,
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
            context.register(outcome: onSelect, for: ComponentID(seed: id))
        }
    }

    public var body: some View {
        let identity = id.map(NavChildIdentity.legacy)
        // the panel id a placed dropdown's trigger names with popovertarget: the
        // derived `<id>-panel` pair, or the fixed fallback for an id-less door
        // (the same convention WebUIComboBox's `webui-combo-panel` takes).
        let panelID: String? = placement.map { _ in identity?.childID("panel") ?? "webui-dropdown-panel" }
        let root: [ElementAttribute] = [.class(ClassName(SheetClass.dropdown.css + (isOpen ? " " + SheetClass.dropdownOpen.css : "")))]

        var triggerAttrs: [ElementAttribute] = []
        if !hasTriggerViews {
            triggerAttrs.append(.sheetClass(SheetClass.dropdownTrigger))
            if let id {
                triggerAttrs.append(.id(id))
                if placement == nil {
                    triggerAttrs.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onSelect))
                }
            }
            if let panelID {
                // the placement door is the native popover contract: the trigger
                // is the panel's invoker and the anchor bridge places the panel
                // against it from `data-anchor`.
                triggerAttrs.append(NativePrimitiveAttributes.popoverTarget(panelID).elementAttribute)
                triggerAttrs.append(.aria([.hasPopup(.menu)]))
                triggerAttrs.append(.aria([.controls(panelID)]))
            }
            // expanded only while open: a closed dropdown keeps the bytes it
            // shipped before this state existed, and its panel is out of the
            // accessibility tree either way (display: none). a placement
            // declares the open pair, so its closed state spells `false`.
            if isOpen {
                triggerAttrs.append(.aria([.expanded(.yes)]))
            } else if placement != nil {
                triggerAttrs.append(.aria([.expanded(.no)]))
            }
        }

        // the panel's open tag: a placed panel is a native popover — `popover`,
        // the id the trigger's `popovertarget` names, the `data-popover`
        // server-open marker while `isOpen`, then the declared placement.
        var panelAttrs: [ElementAttribute] = [.sheetClass(SheetClass.dropdownPanel)]
        if let panelID {
            panelAttrs.append(.id(panelID))
            panelAttrs.append(NativePrimitiveAttributes.popover().elementAttribute)
            if isOpen { panelAttrs.append(NativePrimitiveAttributes.popoverSync().elementAttribute) }
        }
        if let placement {
            panelAttrs.append(.behavior(placement))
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
    public let onChange: OutcomeHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = id.map(NavChildIdentity.legacy); self.onChange = onChange
    }

    /// the typed door: one target names the box, and every option folds out of it.
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                target: some DOMTarget, onChange: OutcomeHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = .token(target.token); self.onChange = onChange
    }

    /// the typed door for a box named by a declaration site.
    public init(placeholder: String = "", options: [Option], emptyMessage: String = WebUIStrings.english.noMatches,
                target: ElementID, onChange: OutcomeHandler? = nil) {
        self.placeholder = placeholder; self.options = options; self.emptyMessage = emptyMessage
        self.identity = .token(target.token); self.onChange = onChange
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.combo)]
        if let identity {
            // click selects an option; input carries the typed query so the
            // server filters the options (WA-15 retired the filter shard).
            root.append(contentsOf: identity.wire(onChange, events: [.click, .input]))
        }
        // the panel is a native popover: the chevron is its trigger
        // (`popovertarget`), the browser owns the top layer, light dismiss and
        // Escape, and no `data-open` marker exists (retired by WA-15).
        let panelID = identity?.childID("panel") ?? "webui-combo-panel"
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
        var inputAttributes: [ElementAttribute] = [.type("text"), .placeholder(placeholder)]
        // a stable id is the clean morph's first control key: a server patch
        // that re-renders the combo keeps focus in the field.
        if let identity { inputAttributes.append(.id(identity.childID("input"))) }
        var triggerAttributes: [ElementAttribute] = [
            .type("button"),
            .sheetClass(SheetClass.dropdownChevron),
            .aria([.label(RenderContext.currentStrings.options)]),
        ]
        triggerAttributes.append(NativePrimitiveAttributes.popoverTarget(panelID).elementAttribute)
        // the panel keeps the popover's own closed state: no marker at render,
        // no `data-open` (the server-open path is `data-popover` for a page that
        // drives the panel from its own server state).
        let panel = Element(.div, [
            .sheetClass(SheetClass.comboPanel),
            .id(panelID),
            NativePrimitiveAttributes.popover().elementAttribute,
            .behavior(Roving()),
        ]) {
            if options.isEmpty {
                Element(.div, [.sheetClass(SheetClass.comboEmpty)]) { Text(emptyMessage) }
            }
            ViewNode.group(optionNodes)
        }
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.comboInput)]) {
                VoidElement(.input, inputAttributes)
                Element(.button, triggerAttributes) { Text("▾") }
            }
            panel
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
    public let onSelect: OutcomeHandler?
    /// the caller-spelled base id, when the string door built this value.
    public var id: String? { identity?.baseID }
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = id.map(NavChildIdentity.legacy); self.onSelect = onSelect
    }

    /// the typed door: one target names the palette, and every command row
    /// folds out of it.
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                target: some DOMTarget, onSelect: OutcomeHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    /// the typed door for a palette named by a declaration site.
    public init(commands: [Command], placeholder: String = WebUIStrings.english.typeACommand, footer: String? = nil,
                target: ElementID, onSelect: OutcomeHandler? = nil) {
        self.commands = commands; self.placeholder = placeholder; self.footer = footer
        self.identity = .token(target.token); self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.commandPalette)]
        if let identity {
            // the row selection and the typed query travel to the same handler
            // (WA-15 retired the filter shard: the palette filters server-side).
            root.append(contentsOf: identity.wire(onSelect, events: [.click, .input]))
        }
        // the palette is a native popover panel: the browser owns the top layer,
        // light dismiss and Escape, and the bare `data-popover` server-open
        // marker has the boot bridge call showPopover() (the palette renders
        // when it is open). the retired dismiss marker is gone.
        root.append(NativePrimitiveAttributes.popover().elementAttribute)
        root.append(NativePrimitiveAttributes.popoverSync().elementAttribute)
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
                attrs.append(.role(.option))
                attrs.append(.aria([.selected(.no)]))
                attrs.append(.behavior(name: ClientAttribute.keyActivate.name.description, value: ""))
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
        let inputLabel = placeholder.isEmpty ? RenderContext.currentStrings.typeACommand : placeholder
        var inputAttributes: [ElementAttribute] = [
            .type("text"),
            .placeholder(placeholder),
            .aria([.label(inputLabel)]),
            .behavior(FocusOnAppear()),
        ]
        // a stable id is the clean morph's first control key: a server patch
        // that re-renders the palette keeps focus in the query field.
        if let identity { inputAttributes.append(.id(identity.childID("input"))) }
        return Element(.div, root) {
            Element(.div, [.sheetClass(SheetClass.commandPaletteInput)]) {
                VoidElement(.input, inputAttributes)
            }
            Element(.div, [.sheetClass(SheetClass.commandPaletteResults), .behavior(Roving()),
                           .role(.listbox)]) {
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
    public let onTap: OutcomeHandler?
    /// the element id the affordance scrolls to. `nil` is the document top —
    /// the affordance's own promise — carried as the empty `data-scroll-to`
    /// value the engine reads as the window.
    public let scrollToID: String?

    public init(
        progress: Double? = nil,
        icon: IconName = .arrowUp,
        label: String = WebUIStrings.english.backToTop,
        id: String? = nil,
        onTap: OutcomeHandler? = nil,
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
            attrs = wiredControlAttributes(id: id, event: .click, outcome: onTap)
        } else {
            attrs = ""
        }
        var html = "<button class=\"scroll-top\(progress != nil ? " scroll-top--ring" : "")\" type=\"button\"" + Aria.label(label).render()
        if let id { html += " id=\"\(htmlEscape(id))\"" }
        html += attrs + ScrollTo(id: scrollToID ?? "").serializedAttribute + ">"
        buffer.append(html)
        if let progress {
            let clamped = progress < 0 ? 0 : (progress > 1 ? 1 : progress)
            let offset = webuiFixedPoint((1 - clamped) * 100, places: 1)
            // the ring's `aria-hidden` pair is a typed attribute emission written
            // straight into the buffer, so the fragment carries no `render()` string.
            var ring: [UInt8] = []
            writeStatic("<svg class=\"scroll-top__ring\" viewBox=\"0 0 36 36\"", into: &ring)
            Aria.hidden(.yes).writeAttribute(into: &ring)
            writeStatic("><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"", into: &ring)
            ring.append(contentsOf: offset.utf8)
            writeStatic("\"/></svg>", into: &ring)
            buffer.appendBytes(ring)
        }
        buffer.append("<span class=\"scroll-top__icon\">")
        buffer.append(WebUIIcon(icon, size: .medium).markup.html)
        buffer.append("</span></button>")
    }
}
