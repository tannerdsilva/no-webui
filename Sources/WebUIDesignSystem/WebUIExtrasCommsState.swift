import WebUI

// ============================================================================
// MARK: - Comms & social extras
// ============================================================================

// MARK: WebUI Mention
/// an inline @mention chip within text, or a mention suggestion dropdown.
public struct WebUIMention: View {
    public struct Option: Sendable { public let name: String; public let handle: String; public let active: Bool
        public init(_ name: String, handle: String, active: Bool = false) { self.name = name; self.handle = handle; self.active = active } }
    public let text: String
    public let options: [Option]
    public let id: String?
    public let onSelect: EventHandler?
    public init(text: String = "", options: [Option] = [], id: String? = nil, onSelect: EventHandler? = nil) {
        self.text = text; self.options = options; self.id = id; self.onSelect = onSelect
    }

    @ViewBuilder
    public var body: some View {
        if options.isEmpty {
            Element(.span, [.class(ClassName("mention"))]) {
                Text("@\(text)")
            }
        } else {
            Element(.div, dropdownAttributes) {
                for (index, option) in options.enumerated() {
                    Element(.div, attributes(for: option, at: index)) {
                        Element(.span, [.class(ClassName("mention-option__avatar"))]) { EmptyView() }
                        Element(.span, [.class(ClassName("mention-option__name"))]) { Text(option.name) }
                        Element(.span, [.class(ClassName("mention-option__handle"))]) { Text(option.handle) }
                    }
                }
            }
        }
    }

    /// the dropdown root's bag: the class first, then the routing pair at the
    /// position the string builder spliced it.
    private var dropdownAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.class(ClassName("mention-dropdown"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onSelect) }
        return attributes
    }

    private func attributes(for option: Option, at index: Int) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName("mention-option\(option.active ? " mention-option--active" : "")")),
        ]
        if let id { attributes.append(.id("\(id)-option-\(index)")) }
        return attributes
    }
}

// MARK: WebUI Reactions
/// an emoji reaction summary with counts.
public struct WebUIReactions: View {
    public struct Reaction: Sendable { public let emoji: String; public let count: Int; public let active: Bool
        public init(_ emoji: String, count: Int = 0, active: Bool = false) { self.emoji = emoji; self.count = count; self.active = active } }
    public let reactions: [Reaction]
    public let id: String?
    public let onChange: EventHandler?
    public init(reactions: [Reaction], id: String? = nil, onChange: EventHandler? = nil) {
        self.reactions = reactions; self.id = id; self.onChange = onChange
    }

    public var body: some View {
        Element(.div, rootAttributes) {
            for (index, reaction) in reactions.enumerated() {
                Element(.button, emojiAttributes(reaction, at: index)) {
                    Element(.span, [.aria([.hidden(.yes)])]) { Text(reaction.emoji) }
                    Element(.span, [.class(ClassName("reactions__count"))]) { Text(String(reaction.count)) }
                }
            }
            Element(.button, [
                .class(ClassName("reactions__more")),
                .aria([.label(RenderContext.currentStrings.addReaction)]),
            ]) {
                Text("＋")
            }
        }
    }

    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.class(ClassName("reactions"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onChange) }
        return attributes
    }

    private func emojiAttributes(_ reaction: Reaction, at index: Int) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName("reactions__emoji\(reaction.active ? " reactions__emoji--active" : "")")),
        ]
        if let id { attributes.append(.id("\(id)-r-\(index)")) }
        return attributes
    }
}

// MARK: WebUI Typing Indicator
/// an animated typing indicator.
public struct WebUITypingIndicator: View {
    public let inline: Bool
    public init(inline: Bool = false) { self.inline = inline }

    public var body: some View {
        Element(.div, [
            .class(ClassName("typing\(inline ? " typing--inline" : "")")),
            .role(.status),
            .aria([.label(RenderContext.currentStrings.someoneIsTyping)]),
        ]) {
            Element(.span, [.class(ClassName("typing__dot"))]) { EmptyView() }
            Element(.span, [.class(ClassName("typing__dot"))]) { EmptyView() }
            Element(.span, [.class(ClassName("typing__dot"))]) { EmptyView() }
        }
    }
}

// MARK: WebUI Notification
/// a notification row within a panel.
public struct WebUINotification: View {
    // measured (W1.4): `Kind` was declared but never referenced — no property, no
    // init parameter, no render use. a vocabulary duplicate with no reader, so it
    // resolves to the shared `Tone` rather than carrying a private case set.
    public let title: String?
    public let text: String
    public let time: String
    public let read: Bool
    public let icon: IconName?
    public let id: String?
    public let onTap: EventHandler?
    public init(title: String? = nil, text: String, time: String = "", read: Bool = false, icon: IconName? = nil, id: String? = nil, onTap: EventHandler? = nil) {
        self.title = title; self.text = text; self.time = time; self.read = read; self.icon = icon; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        Element(.div, rootAttributes) {
            if let icon {
                Element(.span, [.class(ClassName("notification__icon"))]) {
                    WebUIIcon(icon, size: .medium)
                }
            } else {
                Element(.span, [.class(ClassName("notification__icon"))]) {
                    Element(.span, [.class(ClassName("notification__unread"))]) { EmptyView() }
                }
            }
            Element(.div, [.class(ClassName("notification__body"))]) {
                if let title {
                    Element(.div, [.class(ClassName("notification__title"))]) { Text(title) }
                }
                Element(.div, [.class(ClassName("notification__text"))]) { Text(text) }
                if !time.isEmpty {
                    Element(.div, [.class(ClassName("notification__time"))]) { Text(time) }
                }
            }
        }
    }

    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName("notification\(read ? " notification--read" : "")")),
        ]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onTap) }
        return attributes
    }
}

// MARK: WebUI Toast Stack
/// a stack container for toasts.
public struct WebUIToastStack: View {
    public let children: ViewNode
    public init(@ViewBuilder content: () -> ViewNode) { self.children = content() }

    public var body: some View {
        Element(.div, [.class(ClassName("toast-stack")), .aria([.live(.polite)])]) {
            children
        }
    }
}

// MARK: WebUI Bell
/// a notification bell with a badge.
public struct WebUIBell: View {
    public let count: Int
    public let icon: IconName
    public let id: String?
    public let onTap: EventHandler?
    public init(count: Int = 0, icon: IconName = .bell, id: String? = nil, onTap: EventHandler? = nil) {
        self.count = count; self.icon = icon; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        Element(.button, rootAttributes) {
            Element(.span, [.class(ClassName("bell__icon"))]) {
                WebUIIcon(icon, size: .medium)
            }
            if count > 0 {
                Element(.span, [.class(ClassName("bell__badge"))]) { Text(String(count)) }
            }
        }
    }

    /// the class, then the routing pair, then the accessible name — the order
    /// the string builder emitted them in.
    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.class(ClassName("bell"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onTap) }
        let name = RenderContext.currentStrings.notifications
            + (count > 0 ? RenderContext.currentStrings.unreadCount(count) : "")
        attributes.append(.aria([.label(name)]))
        return attributes
    }
}

// ============================================================================
// MARK: - Feedback & state extras
// ============================================================================

// MARK: WebUI Stat Card
/// a metric card with a delta.
public struct WebUIStatCard: View {
    public let label: String
    public let value: String
    public let delta: String?
    public let trend: String?
    public let accent: Bool
    public init(_ label: String, value: String, delta: String? = nil, trend: String? = nil, accent: Bool = false) {
        self.label = label; self.value = value; self.delta = delta; self.trend = trend; self.accent = accent
    }

    public var body: some View {
        Element(.div, [.class(ClassName("stat-card\(accent ? " stat-card--accent" : "")"))]) {
            Element(.div, [.class(ClassName("stat-card__label"))]) { Text(label) }
            Element(.div, [.class(ClassName("stat-card__value"))]) { Text(value) }
            if let delta {
                let up = (trend ?? "") != "down"
                Element(.div, [.class(ClassName("stat-card__delta delta \(up ? "delta--up" : "delta--down")"))]) {
                    Text(delta)
                }
            }
        }
    }
}

// MARK: WebUI Delta
/// a small up/down trend indicator.
public struct WebUIDelta: View {

    public let text: String
    public let direction: Trend
    public init(_ text: String, direction: Trend = .up) { self.text = text; self.direction = direction }

    public var body: some View {
        // the shared Trend offers `flat`, which Delta never did: it forwards the
        // component's own class pattern and a neutral bar glyph.
        let suffix: String
        let glyph: String
        switch direction {
            case .up: suffix = " delta--up"; glyph = "▲"
            case .down: suffix = " delta--down"; glyph = "▼"
            case .flat: suffix = " delta--flat"; glyph = "▬"
        }
        return Element(.span, [.class(ClassName("delta\(suffix)"))]) {
            Text("\(glyph) \(text)")
        }
    }
}

// MARK: WebUI Skeleton Card
/// a skeleton placeholder card.
public struct WebUISkeletonCard: View {
    public let withMedia: Bool
    public init(withMedia: Bool = true) { self.withMedia = withMedia }

    public var body: some View {
        Element(.div, [.class(ClassName("skeleton-card"))]) {
            if withMedia {
                Element(.div, [.class(ClassName("skeleton-card__media skeleton skeleton--rect"))]) { EmptyView() }
            }
            Element(.div, [.class(ClassName("skeleton__text skeleton__text--w100 skeleton"))]) { EmptyView() }
            Element(.div, [.class(ClassName("skeleton__text skeleton__text--w60 skeleton"))]) { EmptyView() }
        }
    }
}

// MARK: WebUI Avatar Stack
/// overlapping avatars.
public struct WebUIAvatarStack: View {
    public let initials: [String]
    public let more: Int
    public init(initials: [String], more: Int = 0) { self.initials = initials; self.more = more }

    public var body: some View {
        Element(.div, [.class(ClassName("avatar-stack"))]) {
            for entry in initials {
                Element(.span, [.class(ClassName("avatar avatar--md avatar--initials"))]) { Text(entry) }
            }
            if more > 0 {
                Element(.span, [.class(ClassName("avatar avatar--md avatar--more"))]) { Text("+\(more)") }
            }
        }
    }
}

// MARK: WebUI Badge Status
/// an online/away/busy status badge.
public struct WebUIBadgeStatus: View {

    public let label: String
    public let status: Presence

    /// this component's own class for a shared presence — an exact case-for-case
    /// match, so every 1.x byte is unchanged (leading space included).
    private static func classFor(_ status: Presence) -> String {
        switch status {
            case .online: return " badge-status__dot--online"
            case .away: return " badge-status__dot--away"
            case .busy: return " badge-status__dot--busy"
            case .offline: return " badge-status__dot--offline"
            case .live: return " badge-status__dot--live"
        }
    }

    public init(_ label: String, status: Presence = .online) { self.label = label; self.status = status }

    public var body: some View {
        Element(.span, [.class(ClassName("badge-status"))]) {
            Element(.span, [.class(ClassName("badge-status__dot \(Self.classFor(status))"))]) { EmptyView() }
            Text(label)
        }
    }
}

// MARK: WebUI Badge Count
/// a count badge attached to an icon.
public struct WebUIBadgeCount: View {
    public let count: Int
    public let icon: IconName
    public init(count: Int, icon: IconName) { self.count = count; self.icon = icon }

    public var body: some View {
        Element(.span, [.class(ClassName("badge-count"))]) {
            Element(.span, [.class(ClassName("badge-count__icon"))]) {
                WebUIIcon(icon, size: .medium)
            }
            Element(.span, [.class(ClassName("badge-count__num"))]) { Text(String(count)) }
        }
    }
}

// MARK: WebUI Radio Group
/// a grouped set of radio options.
public struct WebUIRadioGroup: View {
    public struct Option: Sendable { public let label: String; public let value: String
        public init(_ label: String, value: String? = nil) { self.label = label; self.value = value ?? label } }
    public let options: [Option]
    public let selected: String?
    public let inline: Bool
    public init(options: [Option], selected: String? = nil, inline: Bool = false) { self.options = options; self.selected = selected; self.inline = inline }

    public var body: some View {
        Element(.div, [
            .class(ClassName("radio-group\(inline ? " radio-group--inline" : "")")),
            .role(.radioGroup),
        ]) {
            for option in options {
                Element(.label, [.class(ClassName("radio"))]) {
                    VoidElement(.input, Self.inputAttributes(option, checked: option.value == selected))
                    Element(.span, [.class(ClassName("radio__circle"))]) { EmptyView() }
                    Element(.span, [.class(ClassName("radio__label"))]) { Text(option.label) }
                }
            }
        }
    }

    /// type, name, value, the checked flag, then the class — the order the
    /// string builder emitted them in.
    private static func inputAttributes(_ option: Option, checked: Bool) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [.type("radio"), .name("radio-group"), .value(option.value)]
        if checked { attributes.append(.flag(.checked)) }
        attributes.append(.class(ClassName("radio__input")))
        return attributes
    }
}

// MARK: WebUI Checkbox Group
/// a grouped set of checkbox options.
public struct WebUICheckboxGroup: View {
    public struct Option: Sendable { public let label: String; public let checked: Bool
        public init(_ label: String, checked: Bool = false) { self.label = label; self.checked = checked } }
    public let options: [Option]
    public let inline: Bool
    public init(options: [Option], inline: Bool = false) { self.options = options; self.inline = inline }

    public var body: some View {
        Element(.div, [.class(ClassName("checkbox-group\(inline ? " checkbox-group--inline" : "")"))]) {
            for option in options {
                Element(.label, [.class(ClassName("checkbox"))]) {
                    VoidElement(.input, Self.inputAttributes(checked: option.checked))
                    Element(.span, [.class(ClassName("checkbox__box"))]) { EmptyView() }
                    Element(.span, [.class(ClassName("checkbox__label"))]) { Text(option.label) }
                }
            }
        }
    }

    /// type, then the class, then the checked flag — the string builder's order.
    private static func inputAttributes(checked: Bool) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [.type("checkbox"), .class(ClassName("checkbox__input"))]
        if checked { attributes.append(.flag(.checked)) }
        return attributes
    }
}

// MARK: WebUI Banner
/// a page-level message strip: full-bleed, persistent, dismissible. distinct
/// from the in-content alert, which is rounded and inset; the sheet gives the
/// banner a bottom border and no radius, for the top of a page or a section.
public struct WebUIBanner: View, Dismissible {

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"banner--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "banner--neutral"
            case .primary: return "banner--primary"
            case .secondary: return "banner--secondary"
            case .info: return "banner--info"
            case .success: return "banner--success"
            case .warning: return "banner--warning"
            case .danger: return "banner--error"
        }
    }

    private static func defaultIcon(for tone: Tone) -> IconName {
        switch tone {
        case .info: return .info
        case .success: return .checkCircle
        case .warning: return .alertTriangle
        case .danger: return .xCircle
                case .neutral, .primary, .secondary: return .info
}
    }

    public let tone: Tone
    public let title: String?
    public let message: String
    public let dismissible: Bool
    public let icon: IconName
    public let id: String?
    public var onDismiss: DismissHandler?


    public init(
        tone: Tone = .info,
        title: String? = nil,
        message: String,
        dismissible: Bool = false,
        icon: IconName? = nil,
        id: String? = nil
    ) {
        self.tone = tone
        self.title = title
        self.message = message
        self.dismissible = dismissible
        self.icon = icon ?? Self.defaultIcon(for: tone)
        self.id = id
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { "banner__close" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    @ViewBuilder
    public var body: some View {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
        Element(.div, attributes(for: dismissal)) {
            Element(.div, [.class(ClassName("banner__icon fill-slot"))]) {
                WebUIIcon(icon, size: .slot)
            }
            Element(.div, [.class(ClassName("banner__body"))]) {
                if let title {
                    Element(.span, [.class(ClassName("banner__title"))]) { Text(title) }
                }
                Element(.div, [.class(ClassName("banner__text"))]) { Text(message) }
            }
            if dismissible || onDismiss != nil {
                // the close button is `Dismissible`'s own bytes: its glyph is the
                // `&times;` entity, which no typed node can spell, so the
                // framework's string is admitted with its source named.
                TrustedMarkup(dismissal.buttonHTML, from: .other("dismissible"))
            }
        }
    }

    private func attributes(for dismissal: Dismissal) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName("banner \(Self.classFor(tone))")),
            .role(.status),
        ]
        if let elementID = dismissal.elementID ?? id {
            attributes.append(.id(elementID))
        }
        return attributes
    }
}

// MARK: WebUI Activity Feed
/// a grouped activity stream: a group heading, then rows of glyph, text and
/// relative time. the sheet draws the group rule and the circular icon chip.
public struct WebUIActivityFeed: View {
    public struct Item: Sendable {
        public let icon: IconName
        public let text: String
        /// trailing relative time, e.g. "2h".
        public let time: String?
        public init(icon: IconName, text: String, time: String? = nil) {
            self.icon = icon
            self.text = text
            self.time = time
        }
    }

    public struct Group: Sendable {
        public let title: String
        public let items: [Item]
        public init(_ title: String, items: [Item]) {
            self.title = title
            self.items = items
        }
    }

    public let groups: [Group]

    public init(_ groups: [Group]) {
        self.groups = groups
    }

    public var body: some View {
        Element(.div, [.class(ClassName("activity"))]) {
            for group in groups {
                Element(.div, [.class(ClassName("activity__group"))]) { Text(group.title) }
                for item in group.items {
                    Element(.div, [.class(ClassName("activity__item"))]) {
                        Element(.div, [.class(ClassName("activity__icon fill-slot"))]) {
                            WebUIIcon(item.icon, size: .slot)
                        }
                        Element(.div, [.class(ClassName("activity__text"))]) { Text(item.text) }
                        if let time = item.time {
                            Element(.span, [.class(ClassName("activity__time"))]) { Text(time) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: WebUI Message Scroller
/// a bottom-anchored scroller for message streams. the sheet's `.scroll-area`
/// supplies the viewport and the sticky edge mask; the reverse-column modifier
/// keeps the view pinned to the newest item with no client javascript. that
/// layout requirement is why children are emitted in reverse dom order: pass
/// them chronologically (oldest first) and the newest lands lowest, with the
/// scroll origin already at the bottom.
public struct WebUIMessageScroller: View {
    /// viewport height as a css length, e.g. "20rem" or "60vh".
    public let height: String
    public let id: String?
    /// mask the top and bottom edges as they scroll out of view.
    public let fade: Bool
    /// accessible name for the log region.
    public let ariaLabel: String
    /// the key this scroller's offset survives a patch under; `nil` keeps the
    /// engine's default (no per-key memory), which is what a single scroller on
    /// a page wants.
    public let scrollKey: String?
    /// // erased: the scroller renders its children in REVERSE order
    /// (`children.reversed()`), a runtime sequence walk with no node
    /// equivalent — a group renders forwards. an erased array says so at the
    /// parameter; N19 site.
    public let children: [any View]

    public init(
        height: String = "20rem",
        id: String? = nil,
        fade: Bool = true,
        ariaLabel: String = WebUIStrings.english.messages,
        scrollKey: String? = nil,
        content: [any View]           // erased: rendered in reverse (see `children`)
    ) {
        self.height = height
        self.id = id
        self.fade = fade
        self.ariaLabel = ariaLabel
        self.scrollKey = scrollKey
        self.children = content
    }

    public var body: some View {
        Element(.div, rootAttributes) {
            for child in children.reversed() {
                child.viewNode
            }
        }
    }

    /// class, id, the two behaviors, the inline height, then the log contract —
    /// every pair at the position the string builder emitted it.
    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName("scroll-area scroll-area--reverse\(fade ? " scroll-area--fade-y" : "")")),
        ]
        if let id { attributes.append(.id(id)) }
        attributes.append(.behavior(ScrollFollow()))
        if let scrollKey, !scrollKey.isEmpty { attributes.append(.behavior(ScrollKey(key: scrollKey))) }
        attributes.append(.custom(name: "style", value: "height: \(height); max-height: \(height)"))
        attributes.append(.role(.log))
        attributes.append(.aria([.live(.polite), .label(ariaLabel)]))
        attributes.append(.tabindex(0))
        return attributes
    }
}

// MARK: WebUI Marker
/// a labelled break in a stream, e.g. a day divider. sits between two rules by
/// default; `spread: false` drops the rules for a bare label, and `sticky` pins
/// the marker to the top of its scroller while the stream moves under it.
public struct WebUIMarker: View {
    public let label: String
    public let icon: IconName?
    public let sticky: Bool
    public let spread: Bool

    public init(_ label: String, icon: IconName? = nil, sticky: Bool = false, spread: Bool = true) {
        self.label = label
        self.icon = icon
        self.sticky = sticky
        self.spread = spread
    }

    public var body: some View {
        Element(.div, [
            .class(ClassName("marker\(sticky ? " marker--sticky" : "")")),
            .role(.separator),
        ]) {
            if spread {
                Element(.span, [.class(ClassName("marker__rule"))]) { EmptyView() }
            }
            if let icon {
                Element(.span, [.class(ClassName("marker__glyph"))]) {
                    WebUIIcon(icon, size: .slot)
                }
            }
            Element(.span, [.class(ClassName("marker__label"))]) { Text(label) }
            if spread {
                Element(.span, [.class(ClassName("marker__rule"))]) { EmptyView() }
            }
        }
    }
}

// MARK: WebUI Attachment
/// a file chip: glyph, name, a meta line (size, type, or why it failed) and an
/// optional remove affordance. conforms to `Dismissible`, so the remove button
/// takes the standard `.onDismiss { me, _ in [me.remove()] }` handler.
public struct WebUIAttachment: View, Dismissible {

    public let name: String
    /// secondary line: size, mime type, or the failure reason.
    public let meta: String?
    public let icon: IconName
    public let state: LoadState
    public let removable: Bool
    public let id: String?
    public var onDismiss: DismissHandler?

    /// this component's own class for a shared load state — `ready` is the base
    /// surface (the 1.x empty string); `loading` keeps the `uploading` bytes and
    /// `failed` the `error` ones.
    private static func classFor(_ state: LoadState) -> String {
        switch state {
            case .idle: return "attachment--idle"
            case .loading: return "attachment--uploading"
            case .ready: return ""
            case .failed: return "attachment--error"
        }
    }

    public init(
        name: String,
        meta: String? = nil,
        icon: IconName? = nil,
        state: LoadState = .ready,
        removable: Bool = false,
        id: String? = nil
    ) {
        self.name = name
        self.meta = meta
        self.icon = icon ?? .fileText
        self.state = state
        self.removable = removable
        self.id = id
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { "attachment__remove" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    @ViewBuilder
    public var body: some View {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.removeAttachment)
        Element(.div, attributes(for: dismissal)) {
            Element(.span, [.class(ClassName("attachment__icon"))]) {
                WebUIIcon(icon, size: .small)
            }
            Element(.span, [.class(ClassName("attachment__body"))]) {
                Element(.span, [.class(ClassName("attachment__name"))]) { Text(name) }
                if let meta {
                    Element(.span, [.class(ClassName("attachment__meta"))]) { Text(meta) }
                }
            }
            if removable || onDismiss != nil {
                // `Dismissible`'s own bytes, for the same reason the banner keeps
                // them: the remove glyph is the `&times;` entity.
                TrustedMarkup(dismissal.buttonHTML, from: .other("dismissible"))
            }
        }
    }

    private func attributes(for dismissal: Dismissal) -> [ElementAttribute] {
        let stateClass = Self.classFor(state)
        var attributes: [ElementAttribute] = [
            .class(ClassName("attachment\(stateClass.isEmpty ? "" : " \(stateClass)")")),
        ]
        if let elementID = dismissal.elementID ?? id {
            attributes.append(.id(elementID))
        }
        return attributes
    }
}

// MARK: WebUI Chat Bubble
/// one message bubble. `side` picks the outgoing (solid, right-aligned) or
/// incoming (inset, left-aligned) treatment; time, receipt and reaction pills
/// are optional. the sheet carries both a `--sent/--received` pair and an
/// `--own` pair for the same idea; this component uses the side pair and
/// `WebUIMessage` uses the owned pair inside a thread.
public struct WebUIChatBubble: View {
    /// the bubble's own axis, named for what it is: `Side` meant two unrelated
    /// things across the framework (this, and a popover's anchor), so neither
    /// keeps the bare name.
    public enum BubbleSide: String, Sendable {
        case sent = "chat__bubble--sent"
        case received = "chat__bubble--received"
    }

    /// delivery state of an outgoing bubble.
    public enum Receipt: String, Sendable {
        case sent
        case delivered
        case read
    }

    public struct Reaction: Sendable {
        public let label: String
        public let count: Int
        public let active: Bool
        public init(label: String, count: Int = 1, active: Bool = false) {
            self.label = label
            self.count = count
            self.active = active
        }
    }

    public let text: String
    public let side: BubbleSide
    /// timestamp shown at the bubble's trailing edge.
    public let time: String?
    /// only meaningful for `.sent`; renders a glyph with an accessible name.
    public let receipt: Receipt?
    public let reactions: [Reaction]
    public let id: String?

    public init(
        _ text: String,
        side: BubbleSide = .received,
        time: String? = nil,
        receipt: Receipt? = nil,
        reactions: [Reaction] = [],
        id: String? = nil
    ) {
        self.text = text
        self.side = side
        self.time = time
        self.receipt = receipt
        self.reactions = reactions
        self.id = id
    }

    private func receiptView(_ receipt: Receipt) -> some View {
        let icon: IconName
        let label: String
        let extraClass: String
        switch receipt {
        case .sent:
            icon = .check
            label = RenderContext.currentStrings.sent
            extraClass = ""
        case .delivered:
            icon = .checkCheck
            label = RenderContext.currentStrings.delivered
            extraClass = ""
        case .read:
            icon = .checkCheck
            label = RenderContext.currentStrings.read
            extraClass = " chat__receipt--read"
        }
        return Element(.span, [
            .class(ClassName("chat__receipt\(extraClass)")),
            .role(.img),
            .aria([.label(label)]),
        ]) {
            WebUIIcon(icon, size: .small)
        }
    }

    private func reactionPill(_ reaction: Reaction) -> some View {
        Element(.span, [
            .class(ClassName("chat__reaction\(reaction.active ? " chat__reaction--active" : "")")),
        ]) {
            Element(.span, [.aria([.hidden(.yes)])]) { Text(reaction.label) }
            Element(.span, []) { Text(String(reaction.count)) }
        }
    }

    @ViewBuilder
    public var body: some View {
        Element(.div, bubbleAttributes) {
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if index > 0 { VoidElement(.br) }
                Text(line)
            }
            if let time {
                Element(.span, [.class(ClassName("chat__time"))]) {
                    Text(time)
                    if let receipt, side == .sent {
                        receiptView(receipt)
                    }
                }
            }
        }
        if !reactions.isEmpty {
            Element(.div, [.class(ClassName("chat__reactions"))]) {
                for reaction in reactions {
                    reactionPill(reaction)
                }
            }
        }
    }

    private var bubbleAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.class(ClassName("chat__bubble \(side.rawValue)"))]
        if let id { attributes.append(.id(id)) }
        return attributes
    }
}

// MARK: WebUI Message
/// a threaded message: an author/time meta row above an owned or other bubble.
/// use it when messages carry an author; the bare `WebUIChatBubble` is enough
/// for a single-voice stream.
public struct WebUIMessage: View {
    public let name: String
    public let text: String
    public let time: String?
    /// true renders the thread (and its bubble) as the local participant.
    public let own: Bool
    public let reactions: [WebUIChatBubble.Reaction]

    public init(
        name: String,
        text: String,
        time: String? = nil,
        own: Bool = false,
        reactions: [WebUIChatBubble.Reaction] = []
    ) {
        self.name = name
        self.text = text
        self.time = time
        self.own = own
        self.reactions = reactions
    }

    private func reactionPill(_ reaction: WebUIChatBubble.Reaction) -> some View {
        Element(.span, [
            .class(ClassName("chat__reaction\(reaction.active ? " chat__reaction--active" : "")")),
        ]) {
            Element(.span, [.aria([.hidden(.yes)])]) { Text(reaction.label) }
            Element(.span, []) { Text(String(reaction.count)) }
        }
    }

    public var body: some View {
        Element(.div, [.class(ClassName("chat__thread\(own ? " chat__thread--own" : "")"))]) {
            Element(.div, [.class(ClassName("chat__meta"))]) {
                Element(.span, []) { Text(name) }
                if let time { Element(.span, []) { Text(time) } }
            }
            Element(.div, [.class(ClassName("chat__bubble\(own ? " chat__bubble--own" : "")"))]) {
                for (index, line) in text.components(separatedBy: "\n").enumerated() {
                    if index > 0 { VoidElement(.br) }
                    Text(line)
                }
            }
            if !reactions.isEmpty {
                Element(.div, [.class(ClassName("chat__reactions"))]) {
                    for reaction in reactions {
                        reactionPill(reaction)
                    }
                }
            }
        }
    }
}
