import Synchronization
import WebUI

// MARK: - Sidebar

/// one navigation entry in a ``WebUISidebar``. when `href` is set the item
/// renders as an `<a>` (page navigation); otherwise it renders as a click
/// row routed to the sidebar's `onSelect` handler.
///
/// the item identity is the caller's own type (`ItemID`), so `activeID` can
/// only name an item the sidebar holds; the rendered row id spells
/// ``renderedID(_:)``'s readable form of it.
public struct WebUISidebarItem<ItemID: Hashable & Sendable>: Sendable, Equatable {
    public let id: ItemID
    public let label: String
    public let icon: IconName
    public let badge: String?
    public let href: String?

    public init(id: ItemID, label: String, icon: IconName, badge: String? = nil, href: String? = nil) {
        self.id = id
        self.label = label
        self.icon = icon
        self.badge = badge
        self.href = href
    }
}

/// one labelled group of navigation rows in a grouped ``WebUISidebar``. the
/// title renders through the existing `.sidebar__section-label` class; a
/// `nil` title renders the group with no heading.
public struct WebUISidebarSection<ItemID: Hashable & Sendable>: Sendable {
    public let title: String?
    public let items: [WebUISidebarItem<ItemID>]

    public init(title: String? = nil, items: [WebUISidebarItem<ItemID>]) {
        self.title = title
        self.items = items
    }
}

/// a vertical navigation sidebar. `.rail` collapses the sidebar to an
/// icon-only nav rail (labels + section header hidden); `.full` renders the
/// label rows with an optional section header. every item routes a click to
/// the single `onSelect` handler, dispatched on `event.data["targetId"]`
/// (the clicked row's id). the row's children are `pointer-events: none` so
/// clicks resolve to the row itself.
///
/// the flat `items:` initializer keeps its historical bytes, including the
/// active row (`sidebar__item--active`, no `aria-current`). the grouped
/// `sections:` initializer renders one `.sidebar__section` per group and marks
/// the active row with `aria-current="page"` so assistive tech can announce
/// the current page. `itemClass` appends a caller class to every row (an
/// extension point — no sheet class is required).
public struct WebUISidebar<ItemID: Hashable & Sendable>: View {

    public enum Style: String, Sendable {
        case full
        case rail
    }

    public let items: [WebUISidebarItem<ItemID>]
    /// the grouped form's sections; the flat form is one unlabelled/`header`
    /// section so both render through the same walk.
    public let sections: [WebUISidebarSection<ItemID>]
    public let activeID: ItemID?
    /// stable component id — the routing anchor that survives fragment
    /// re-renders (see ``controlAttributes``).
    public let id: String
    public let style: Style
    public let header: String?
    /// caller-supplied extra class applied to every row.
    public let itemClass: ClassName?
    /// whether the active row also announces `aria-current="page"`: the
    /// grouped door opts in; the flat door keeps its 15.0 bytes.
    private let announcesCurrentPage: Bool
    public let onSelect: OutcomeHandler?

    public init(
        items: [WebUISidebarItem<ItemID>],
        activeID: ItemID? = nil,
        id: String,
        style: Style = .full,
        header: String? = nil,
        itemClass: ClassName? = nil,
        onSelect: OutcomeHandler? = nil
    ) {
        self.items = items
        self.sections = [WebUISidebarSection(title: header, items: items)]
        self.activeID = activeID
        self.id = id
        self.style = style
        self.header = header
        self.itemClass = itemClass
        self.announcesCurrentPage = false
        self.onSelect = onSelect
    }

    /// the grouped door: one `.sidebar__section` per section, with
    /// `aria-current="page"` on the active row.
    public init(
        sections: [WebUISidebarSection<ItemID>],
        activeID: ItemID? = nil,
        id: String,
        style: Style = .full,
        itemClass: ClassName? = nil,
        onSelect: OutcomeHandler? = nil
    ) {
        self.items = sections.flatMap(\.items)
        self.sections = sections
        self.activeID = activeID
        self.id = id
        self.style = style
        self.header = sections.first?.title
        self.itemClass = itemClass
        self.announcesCurrentPage = true
        self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.sidebar)]
        if style == .rail { root.append(.sheetClass(SheetClass.sidebarCollapsed)) }
        root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onSelect))
        var groupNodes: [ViewNode] = []
        for section in sections {
            var sectionNodes: [ViewNode] = []
            if let title = section.title, style == .full {
                sectionNodes.append(Element(.div, [.sheetClass(SheetClass.sidebarSectionLabel)]) {
                    Text(title)
                }.viewNode)
            }
            for item in section.items {
                var attrs: [ElementAttribute] = [.sheetClass(SheetClass.sidebarItem)]
                if item.id == activeID {
                    attrs.append(.sheetClass(SheetClass.sidebarItemActive))
                }
                if let itemClass { attrs.append(.class(itemClass)) }
                if item.id == activeID, announcesCurrentPage {
                    attrs.append(.aria([.current(.page)]))
                }
                var tag: Tag = .div
                if let href = item.href {
                    attrs.append(.href(href))
                    tag = .a
                } else {
                    attrs.append(.id(renderedID(item.id)))
                }
                var children: [ViewNode] = [
                    Element(.span, [.sheetClass(SheetClass.sidebarIcon), .sheetClass(SheetClass.fillSlot)]) {
                        WebUIIcon(item.icon, size: .slot)
                    }.viewNode,
                    Element(.span, [.sheetClass(SheetClass.sidebarItemLabel)]) { Text(item.label) }.viewNode,
                ]
                if let badge = item.badge {
                    children.append(Element(.span, [.sheetClass(SheetClass.sidebarItemBadge)]) { Text(badge) }.viewNode)
                }
                sectionNodes.append(Element(tag, attrs) { .group(children) }.viewNode)
            }
            groupNodes.append(Element(.div, [.sheetClass(SheetClass.sidebarSection)]) {
                .group(sectionNodes)
            }.viewNode)
        }
        return Element(.nav, root) {
            .group(groupNodes)
        }
    }
}

// MARK: - Segmented control

/// one option in a ``WebUISegmentedControl``.
public struct WebUISegmentedItem<ItemID: Hashable & Sendable>: Sendable, Equatable {
    public let id: ItemID
    public let label: String
    public let count: Int?

    public init(id: ItemID, label: String, count: Int? = nil) {
        self.id = id
        self.label = label
        self.count = count
    }
}

/// a segmented (tab-like) single-select control. the selected option clips a
/// count badge; clicks route to the single `onSelect` handler, dispatched on
/// `event.data["targetId"]`.
///
/// the option identity is the caller's own type (`ItemID`), so `selectedID`
/// can only name an option the control renders; each option's element id
/// spells ``renderedID(_:)``'s readable form of it.
public struct WebUISegmentedControl<ItemID: Hashable & Sendable>: View {

    public let items: [WebUISegmentedItem<ItemID>]
    public let selectedID: ItemID?
    public let id: String
    public let size: WebUISegmentedControlSize?
    public let onSelect: OutcomeHandler?

    public init(
        items: [WebUISegmentedItem<ItemID>],
        selectedID: ItemID? = nil,
        id: String,
        size: WebUISegmentedControlSize? = nil,
        onSelect: OutcomeHandler? = nil
    ) {
        self.items = items
        self.selectedID = selectedID
        self.id = id
        self.size = size
        self.onSelect = onSelect
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.segmented)]
        if let size { root.append(Self.sizeClass(size)) }
        root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onSelect))
        var itemNodes: [ViewNode] = []
        for item in items {
            var attrs: [ElementAttribute] = [
                .sheetClass(SheetClass.segmentedItem),
                .id(renderedID(item.id)),
                .role(.tab),
                .aria([.selected(item.id == selectedID ? .yes : .no)]),
            ]
            if item.id == selectedID { attrs.append(.sheetClass(SheetClass.segmentedItemActive)) }
            itemNodes.append(Element(.div, attrs) {
                Element(.span, [.sheetClass(SheetClass.segmentedLabel)]) { Text(item.label) }
                if let count = item.count {
                    Element(.span, [.sheetClass(SheetClass.segmentedCount)]) { Text(String(count)) }
                }
            }.viewNode)
        }
        return Element(.div, root) {
            .group(itemNodes)
        }
    }

    /// the size step's class. the sheet declares `--sm` and `--lg` only, so
    /// `--md` keeps its raw string (unstyled debt, no generated token).
    private static func sizeClass(_ size: WebUISegmentedControlSize) -> ElementAttribute {
        switch size {
            case .sm: return .sheetClass(SheetClass.segmentedSm)
            case .lg: return .sheetClass(SheetClass.segmentedLg)
            case .md: return .class(ClassName(size.rawValue))
        }
    }
}

/// the supported sizes of ``WebUISegmentedControl``.
public enum WebUISegmentedControlSize: String, Sendable {
    case sm = "segmented--sm"
    case md = "segmented--md"
    case lg = "segmented--lg"
}

// MARK: - Search field

/// one element id minted for this render pass, or `nil` outside a context.
///
/// a component that wires a control without a caller-named id asks here: the
/// id is fresh for the pass, which is what a composer's box needs so a sent
/// message is never restored into it. outside a render context nothing is
/// minted — a static preview renders no routing pair.
private func mintedRenderToken() -> IDToken? {
	guard var context = RenderContext.current else { return nil }
	return context.nextElementID().token
}

/// a labelled search / filter input with a leading search glyph. typing
/// routes an `input` event to `onInput` (`event.data["value"]`).
public struct WebUISearchField: View {

    public let placeholder: String
    /// the DOM id the `<input>` itself carries; the root's routing pair stays
    /// on `id` / `target`, so a caller can name the box for a `<label for>`
    /// without disturbing `data-component-id`.
    public let inputID: String?
    /// the routing key the field wires under; `nil` with a handler mints one
    /// for the render, and `nil` without a handler emits no wiring at all.
    public let id: String?
    /// the typed door's routing token, when a caller passed a target.
    public let target: IDToken?
    public let value: String?
    public let ariaLabel: String?
    public let onInput: OutcomeHandler?

    public init(
        placeholder: String,
        inputID: String? = nil,
        id: String? = nil,
        value: String? = nil,
        ariaLabel: String? = nil,
        onInput: OutcomeHandler? = nil
    ) {
        self.placeholder = placeholder
        self.inputID = inputID
        self.id = id
        self.target = nil
        self.value = value
        self.ariaLabel = ariaLabel
        self.onInput = onInput
    }

    /// the typed door: one target routes the field, and no string is spelled.
    public init(
        placeholder: String,
        target: some DOMTarget,
        inputID: String? = nil,
        value: String? = nil,
        ariaLabel: String? = nil,
        onInput: OutcomeHandler? = nil
    ) {
        self.placeholder = placeholder
        self.inputID = inputID
        self.id = nil
        self.target = target.token
        self.value = value
        self.ariaLabel = ariaLabel
        self.onInput = onInput
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.searchField)]
        if let target {
            root.append(contentsOf: wiredControlAttributeList(token: target, event: .input, outcome: onInput))
        } else if let wireID = id {
            root.append(contentsOf: wiredControlAttributeList(id: wireID, event: .input, outcome: onInput))
        } else if onInput != nil, let token = mintedRenderToken() {
            root.append(contentsOf: wiredControlAttributeList(token: token, event: .input, outcome: onInput))
        }
        var input: [ElementAttribute] = [
            .sheetClass(SheetClass.searchFieldInput),
            .type("search"),
        ]
        if let inputID { input.append(.id(inputID)) }
        // an unnamed search input ships no accessible name: fall back to the
        // placeholder so the field is never announced as a bare edit box.
        if let resolvedLabel = ariaLabel ?? (placeholder.isEmpty ? nil : placeholder) {
            input.append(.aria([.label(resolvedLabel)]))
        }
        input.append(.placeholder(placeholder))
        if let value, !value.isEmpty {
            input.append(.value(value))
        }
        return Element(.div, root) {
            Element(.span, [.sheetClass(SheetClass.searchFieldIcon)]) {
                WebUIIcon(.search, size: .slot)
            }
            VoidElement(.input, input)
        }
    }
}

// MARK: - List view

/// one selectable row in a list.
public struct WebUIListItem<ItemID: Hashable & Sendable>: Sendable, Equatable {
    public let id: ItemID
    public let title: String
    public let subtitle: String?
    public let meta: String?
    public let icon: IconName?

    public init(id: ItemID, title: String, subtitle: String? = nil, meta: String? = nil, icon: IconName? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.meta = meta
        self.icon = icon
    }
}

// MARK: - Composer

/// a docked message composer: an input row (textarea + tool glyphs) with a
/// circular send button. submits a `submit` event to `onSubmit` with the
/// form payload (`event.data["message"]`). the caller supplies a fresh
/// `inputID` per render so a sent message can't be restored into the box;
/// the form keeps the stable `id` routing anchor.
///
/// the send button is **enabled by default** and never auto-disabled. the
/// host opts into a disabled state explicitly by passing `disabled: true` —
/// the component imposes no automatic busy/disabled behavior.
public struct WebUIComposer: View {

    public let placeholder: String
    /// the box's id: a caller-named one, or `nil` to mint a fresh id for this
    /// render — the rotation a sent message needs so it is never restored.
    public let inputID: String?
    /// the form's routing anchor: a caller-named id, a typed target's rendered
    /// id, or `nil` to mint one.
    public let id: String?
    /// the typed door's routing token, when a caller passed a target.
    public let target: IDToken?
    public let disabled: Bool
    public let ariaLabel: String?
    public let onSubmit: OutcomeHandler?
    /// when set the attach tool is wired as an interactive control; when nil
    /// it renders disabled so the affordance is honest rather than a dead
    /// button the user clicks and nothing happens.
    public let onAttach: OutcomeHandler?
    /// when true the submit handler clears the box server-side (WA-16): the
    /// wrapper answers a patch that re-renders the form with a fresh box
    /// identity (the clean morph's control key) and the core
    /// `data-focus-on-appear` marker, so the empty value lands on the focused
    /// box and focus returns to it. no `data-clear-on-submit` marker ships.
    public let clearOnSubmit: Bool
    /// the enter-to-send gesture the textarea declares; `nil` ships no
    /// `SubmitOnEnter` behavior at all.
    public let submitOnEnter: SubmitOnEnterMode?
    /// an optional muted helper line shown under the input row (e.g. the
    /// enter-to-send hint).
    public let hint: String?

    public init(
        placeholder: String,
        inputID: String? = nil,
        id: String? = nil,
        disabled: Bool = false,
        ariaLabel: String? = nil,
        onSubmit: OutcomeHandler? = nil,
        onAttach: OutcomeHandler? = nil,
        clearOnSubmit: Bool = false,
        submitOnEnter: SubmitOnEnterMode? = nil,
        hint: String? = nil
    ) {
        self.placeholder = placeholder
        self.inputID = inputID
        self.id = id
        self.target = nil
        self.disabled = disabled
        self.ariaLabel = ariaLabel
        self.onSubmit = onSubmit
        self.onAttach = onAttach
        self.clearOnSubmit = clearOnSubmit
        self.submitOnEnter = submitOnEnter
        self.hint = hint
    }

    /// the typed door: one target anchors the form, and the box mints its own
    /// rotation unless the caller named one.
    public init(
        placeholder: String,
        target: some DOMTarget,
        inputID: String? = nil,
        disabled: Bool = false,
        ariaLabel: String? = nil,
        onSubmit: OutcomeHandler? = nil,
        onAttach: OutcomeHandler? = nil,
        clearOnSubmit: Bool = false,
        submitOnEnter: SubmitOnEnterMode? = nil,
        hint: String? = nil
    ) {
        self.placeholder = placeholder
        self.inputID = inputID
        self.id = nil
        self.target = target.token
        self.disabled = disabled
        self.ariaLabel = ariaLabel
        self.onSubmit = onSubmit
        self.onAttach = onAttach
        self.clearOnSubmit = clearOnSubmit
        self.submitOnEnter = submitOnEnter
        self.hint = hint
    }

    /// the typed door for a form named by a declaration site.
    public init(
        placeholder: String,
        target: ElementID,
        inputID: String? = nil,
        disabled: Bool = false,
        ariaLabel: String? = nil,
        onSubmit: OutcomeHandler? = nil,
        onAttach: OutcomeHandler? = nil,
        clearOnSubmit: Bool = false,
        submitOnEnter: SubmitOnEnterMode? = nil,
        hint: String? = nil
    ) {
        self.placeholder = placeholder
        self.inputID = inputID
        self.id = nil
        self.target = target.token
        self.disabled = disabled
        self.ariaLabel = ariaLabel
        self.onSubmit = onSubmit
        self.onAttach = onAttach
        self.clearOnSubmit = clearOnSubmit
        self.submitOnEnter = submitOnEnter
        self.hint = hint
    }

    public var body: some View {
        let rootToken = id == nil && target == nil ? mintedRenderToken() : nil
        let rootID = id ?? target?.domID ?? rootToken?.domID ?? ""
        let boxID = inputID ?? mintedRenderToken()?.domID ?? ""
        var rootBase: [ElementAttribute] = [.sheetClass(SheetClass.composer)]
        if !rootID.isEmpty { rootBase.append(.id(rootID)) }

        // the textarea, tool and send bags are shared by the rendered form and
        // the cleared form the clear-on-submit wrapper patches in.
        var boxBase: [ElementAttribute] = [
            .sheetClass(SheetClass.composerTextarea),
            .name("message"),
            .rows(1),
        ]
        if let submitOnEnter { boxBase.append(.behavior(SubmitOnEnter(mode: submitOnEnter))) }
        if let ariaLabel { boxBase.append(.aria([.label(ariaLabel)])) }
        boxBase.append(.placeholder(placeholder))

        var tool: [ElementAttribute] = [
            .type("button"),
            .sheetClass(SheetClass.composerTool),
            .aria([.label("attach")]),
        ]
        if onAttach != nil {
            tool.append(contentsOf: wiredControlAttributeList(id: rootID + "-attach", event: .click, outcome: onAttach))
        } else {
            tool.append(.sheetClass(SheetClass.composerToolDisabled))
            tool.append(.flag(.disabled))
            tool.append(.aria([.disabled(true)]))
        }

        var send: [ElementAttribute] = [
            .type("submit"),
            .sheetClass(SheetClass.composerSend),
            .aria([.label("send")]),
        ]
        if disabled { send.append(.flag(.disabled)) }

        // clear-on-submit (WA-16): the server clears the box by answering a
        // patch that re-renders the form with a fresh box identity and the core
        // focus-on-appear marker — the clean morph's control key (WA-13 keeps a
        // focused control's live value when the key matches, so a fresh id is
        // what lets the empty value land) and the marker returns focus to it.
        let staticRouting: [ElementAttribute]
        if let target {
            staticRouting = [.wire(Wire(ComponentID(target), on: [.submit]))]
        } else if let rootToken {
            staticRouting = [.wire(Wire(ComponentID(rootToken), on: [.submit]))]
        } else if !rootID.isEmpty {
            staticRouting = [.wire(Wire(ComponentID(seed: rootID), on: [.submit]))]
        } else {
            staticRouting = []
        }
        let submitOutcome: OutcomeHandler?
        if clearOnSubmit, !rootID.isEmpty, !boxID.isEmpty, let onSubmit {
            let clearedBase = mintedRenderToken()?.domID ?? (boxID + "-c")
            let counter = Mutex<Int>(0)
            let clearedRootBase = rootBase
            let clearedBoxBase = boxBase
            let clearedTool = tool
            let clearedSend = send
            let clearedStaticRouting = staticRouting
            let clearedHint = hint
            let clearedRoot = rootID
            submitOutcome = { event in
                let outcome = try await onSubmit(event)
                let generation = counter.withLock { value -> Int in
                    value += 1
                    return value
                }
                let clearedForm = Element(.form, clearedRootBase + clearedStaticRouting) {
                    Element(.div, [.sheetClass(SheetClass.composerInputRow)]) {
                        // the fresh identity is a token, not a concatenated name:
                        // the clean morph's control key reads the minted id.
                        let clearedBoxToken = IDToken(seed: "webui-composer-cleared-\(clearedBase)-\(generation)")
                        Element(.textarea, clearedBoxBase + [.idToken(clearedBoxToken), .behavior(FocusOnAppear())]) { EmptyView() }
                        Element(.div, [.sheetClass(SheetClass.composerTools)]) {
                            Element(.button, clearedTool) {
                                WebUIIcon(.paperclip, size: .slot)
                            }
                        }
                        Element(.button, clearedSend) {
                            WebUIIcon(.send, size: .slot)
                        }
                    }
                    if let clearedHint {
                        Element(.div, [.sheetClass(SheetClass.composerHint)]) { Text(clearedHint) }
                    }
                }.viewNode
                let clearUpdate = FragmentUpdate(FragmentPatch.replace(targetToken: clearedRoot, content: clearedForm))
                switch outcome {
                    case .fragments(let updates): return .fragments(updates + [clearUpdate])
                    // a refused submit answers `.unchanged` and keeps the draft:
                    // the wrapper's clear is a post-action, and `.unchanged`
                    // suppresses it.
                    case .unchanged: return .unchanged
                    default: return outcome
                }
            }
        } else {
            submitOutcome = onSubmit
        }

        var root = rootBase
        if let target {
            root.append(contentsOf: wiredControlAttributeList(token: target, event: .submit, outcome: submitOutcome))
        } else if let rootToken {
            root.append(contentsOf: wiredControlAttributeList(token: rootToken, event: .submit, outcome: submitOutcome))
        } else if !rootID.isEmpty {
            root.append(contentsOf: wiredControlAttributeList(id: rootID, event: .submit, outcome: submitOutcome))
        }
        var textarea = boxBase
        if !boxID.isEmpty { textarea.insert(.id(boxID), at: 1) }

        return Element(.form, root) {
            Element(.div, [.sheetClass(SheetClass.composerInputRow)]) {
                Element(.textarea, textarea) { EmptyView() }
                Element(.div, [.sheetClass(SheetClass.composerTools)]) {
                    Element(.button, tool) {
                        WebUIIcon(.paperclip, size: .slot)
                    }
                }
                Element(.button, send) {
                    WebUIIcon(.send, size: .slot)
                }
            }
            if let hint {
                Element(.div, [.sheetClass(SheetClass.composerHint)]) { Text(hint) }
            }
        }
    }
}

// MARK: - Panel

/// a titled side panel: a header row (title, optional count, trailing
/// actions) above a body that owns its own scroll. the base for the
/// conversations list and the workspace/file-tree pane.
public struct WebUIPanel: View {

    public let title: String
    public let subtitle: String?
    /// trailing header actions. each is a materialized node — the caller
    /// builds the array from a heterogeneous list (`[WebUIButton(...).viewNode,
    /// WebUIBadge(...).viewNode]`), and the component groups the nodes it
    /// receives without erasing them again.
    public let actions: [ViewNode]
    public let content: ViewNode
    public let id: String?
    public let edge: PanelEdge

    /// this component's own class for a shared panel edge — the 1.x raw values
    /// carried the base class too, so the map does; `none` is the empty string.
    private static func classFor(_ edge: PanelEdge) -> String {
        switch edge {
            case .none: return ""
            case .leading: return "\(SheetClass.panel.css) \(SheetClass.panelLeading.css)"
            case .trailing: return "\(SheetClass.panel.css) \(SheetClass.panelTrailing.css)"
        }
    }

    public init(
        title: String,
        subtitle: String? = nil,
        id: String? = nil,
        edge: PanelEdge = .leading,
        actions: [ViewNode] = [],
        @ViewBuilder content: () -> ViewNode
    ) {
        self.title = title
        self.subtitle = subtitle
        self.id = id
        self.edge = edge
        self.actions = actions
        self.content = content()
    }

    public var body: some View {
        var root: [ElementAttribute] = [.class(ClassName(Self.classFor(edge)))]
        if let id { root.append(.id(id)) }
        // the panel is already a <section>; a title names that region, so a
        // screen reader can jump to it by name. an empty title names nothing
        // and adds no attribute.
        if !title.isEmpty { root.append(.aria([.label(title)])) }
        return Element(.section, root) {
            Element(.header, [.sheetClass(SheetClass.panelHeader)]) {
                Element(.div, [.sheetClass(SheetClass.panelTitle)]) {
                    Text(title)
                    if let subtitle = subtitle {
                        Element(.span, [.sheetClass(SheetClass.panelSubtitle)]) { Text(subtitle) }
                    }
                }
                if !actions.isEmpty {
                    Element(.div, [.sheetClass(SheetClass.panelActions)]) {
                        .group(actions)
                    }
                }
            }
            Element(.div, [.sheetClass(SheetClass.panelBody)]) {
                content
            }
        }
    }
}

// MARK: - Engine Status

/// a truthful live-connection indicator. the engine drives any element
/// carrying `data-webui-status` (setting `data-webui-state` to `connected` or
/// `reconnecting` as its socket state changes); this component renders the
/// three possible states up front and the css shows exactly one of them, so
/// the label can never contradict the runtime. server-rendered default is
/// `reconnecting` — a page with no runtime is not connected.
public struct WebUIEngineStatus: View {
    public init() {}

    public var body: some View {
        // the three states ship up front, one per line, and the sheet shows
        // exactly one — so the whitespace between them is part of the bytes.
        Element(.span, [
            .sheetClass(SheetClass.engineStatusMirror),
            .behavior(name: "data-webui-status", value: ""),
            .data(name: "webui-state", value: "reconnecting"),
            .role(.status),
        ]) {
            Text("\n  ")
            Element(.span, [.sheetClass(SheetClass.engineStatusMirrorDot)]) { EmptyView() }
            Text("\n  ")
            Element(.span, [.sheetClass(SheetClass.engineStatusMirrorState), .sheetClass(SheetClass.engineStatusMirrorStateConnected)]) {
                Text(RenderContext.currentStrings.connected)
            }
            Text("\n  ")
            Element(.span, [.sheetClass(SheetClass.engineStatusMirrorState), .sheetClass(SheetClass.engineStatusMirrorStateReconnecting)]) {
                Text(RenderContext.currentStrings.reconnecting)
            }
            Text("\n")
        }
    }
}

// MARK: - Theme Toggle

/// a system/light/dark switch. the engine drives `[data-theme-choice]`
/// buttons client-side (no round trip): clicking persists the choice in
/// `localStorage` (key `webui-theme`), sets/removes `data-theme` on `<html>`,
/// and updates `aria-pressed` on the group. the sheet emits both dark
/// selectors — `:root[data-theme="dark"]` and the `prefers-color-scheme: dark`
/// media query scoped to `:root:not([data-theme="light"])` — so the explicit
/// choice and the os preference both resolve. the group label and the three
/// option labels resolve from the active `WebUIStrings` catalog.
public struct WebUIThemeToggle: View {
    public init() {}

    public var body: some View {
        let strings = RenderContext.currentStrings
        return Element(.div, [
            .sheetClass(SheetClass.themeToggle),
            .role(.group),
            .aria([.label(strings.theme)]),
        ]) {
            Text("\n  ")
            Element(.button, [
                .type("button"),
                .sheetClass(SheetClass.themeToggleBtn),
                .data(name: "theme-choice", value: "system"),
                .aria([.pressed(.no)]),
            ]) { Text(strings.themeSystem) }
            Text("\n  ")
            Element(.button, [
                .type("button"),
                .sheetClass(SheetClass.themeToggleBtn),
                .data(name: "theme-choice", value: "light"),
                .aria([.pressed(.no)]),
            ]) { Text(strings.themeLight) }
            Text("\n  ")
            Element(.button, [
                .type("button"),
                .sheetClass(SheetClass.themeToggleBtn),
                .data(name: "theme-choice", value: "dark"),
                .aria([.pressed(.no)]),
            ]) { Text(strings.themeDark) }
            Text("\n")
        }
    }
}


// MARK: WebUI Item
/// a list row composed from the sheet's `list__*` parts: an optional leading
/// glyph, a title/subtitle body, a trailing meta line, and hover-revealed
/// actions. the hide/reveal is the sheet's density treatment for management
/// rows (`.list__item:hover .list__actions`), not an accident.
public struct WebUIItem: View {
    public let title: String
    public let subtitle: String?
    /// trailing monospace meta, e.g. "42 ms".
    public let meta: String?
    public let icon: IconName?
    public let selected: Bool
    public let id: String?
    /// trailing actions, materialized: every action renders inside its own
    /// `list__action` span, so the component wraps each node it receives —
    /// wrapping the whole block in one span would change the bytes.
    public let actions: [ViewNode]

    public init(
        title: String,
        subtitle: String? = nil,
        meta: String? = nil,
        icon: IconName? = nil,
        selected: Bool = false,
        id: String? = nil,
        actions: [ViewNode] = []
    ) {
        self.title = title
        self.subtitle = subtitle
        self.meta = meta
        self.icon = icon
        self.selected = selected
        self.id = id
        self.actions = actions
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.listItem)]
        if selected { root.append(.sheetClass(SheetClass.listItemSelected)) }
        if let id { root.append(.id(id)) }
        var children: [ViewNode] = []
        if let icon {
            children.append(Element(.span, [.sheetClass(SheetClass.listIcon)]) {
                WebUIIcon(icon, size: .small)
            }.viewNode)
        }
        children.append(Element(.span, [.sheetClass(SheetClass.listBody)]) {
            Element(.span, [.sheetClass(SheetClass.listTitle)]) { Text(title) }
            if let subtitle {
                Element(.span, [.sheetClass(SheetClass.listSub)]) { Text(subtitle) }
            }
        }.viewNode)
        if let meta {
            children.append(Element(.span, [.sheetClass(SheetClass.listMeta)]) { Text(meta) }.viewNode)
        }
        if !actions.isEmpty {
            children.append(Element(.span, [.sheetClass(SheetClass.listActions)]) {
                .group(actions.map { action in
                    Element(.span, [.sheetClass(SheetClass.listAction)]) { action }.viewNode
                })
            }.viewNode)
        }
        return Element(.div, root) {
            .group(children)
        }
    }
}
