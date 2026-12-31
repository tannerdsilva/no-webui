import WebUI

// MARK: - ExtrasCommsClass

/// the class tokens this file's components emit that the shipped sheet does not declare.
///
/// the sheet styles four of the banner's seven tones (`info`, `success`,
/// `warning`, `error`) and two of the attachment's four load states, so the
/// generated `SheetClass` catalog has no member for the rest. they stay exact
/// strings, named once here — the same shape `T12`/`T15` used for a host-only
/// vocabulary.
enum ExtrasCommsClass: String, Sendable, CSSClass {
	/// the banner's neutral tone.
	case bannerNeutral = "banner--neutral"
	/// the banner's primary tone.
	case bannerPrimary = "banner--primary"
	/// the banner's secondary tone.
	case bannerSecondary = "banner--secondary"
	/// the attachment's idle state.
	case attachmentIdle = "attachment--idle"
	/// the delta's flat trend.
	case deltaFlat = "delta--flat"
}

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
    /// stable id; when set with `onSelect` the dropdown self-wires
    /// (`targetId == "<id>"`, event `.click`); each option gets
    /// `id == "<id>-option-<index>"`.
    public let id: String?
    public let onSelect: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    public init(text: String = "", options: [Option] = [], id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.text = text; self.options = options; self.id = id; self.onSelect = onSelect
        self.identity = nil
    }

    /// the typed door: a declaration site names the dropdown and its options.
    public init(text: String = "", options: [Option] = [], id: ElementID, onSelect: OutcomeHandler? = nil) {
        self.text = text; self.options = options; self.id = id.domID; self.onSelect = onSelect
        self.identity = .token(id.token)
    }

    /// the identity the dropdown and its options derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onSelect != nil)
    }

    @ViewBuilder
    public var body: some View {
        if options.isEmpty {
            Element(.span, [.sheetClass(SheetClass.mention)]) {
                Text("@\(text)")
            }
        } else {
            Element(.div, dropdownAttributes) {
                for (index, option) in options.enumerated() {
                    Element(.div, attributes(for: option, at: index)) {
                        Element(.span, [.sheetClass(SheetClass.mentionOptionAvatar)]) { EmptyView() }
                        Element(.span, [.sheetClass(SheetClass.mentionOptionName)]) { Text(option.name) }
                        Element(.span, [.sheetClass(SheetClass.mentionOptionHandle)]) { Text(option.handle) }
                    }
                }
            }
        }
    }

    /// the dropdown root's bag: the class first, then the routing pair at the
    /// position the string builder spliced it.
    private var dropdownAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.mentionDropdown)]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onSelect) }
        return attributes
    }

    private func attributes(for option: Option, at index: Int) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.mentionOption.css + (option.active ? " " + SheetClass.mentionOptionActive.css : ""))),
        ]
        if let option = rootIdentity?.child("option", index) { attributes.append(option.idAttribute) }
        return attributes
    }
}

// MARK: WebUI Reactions
/// an emoji reaction summary with counts.
public struct WebUIReactions: View {
    public struct Reaction: Sendable { public let emoji: String; public let count: Int; public let active: Bool
        public init(_ emoji: String, count: Int = 0, active: Bool = false) { self.emoji = emoji; self.count = count; self.active = active } }
    public let reactions: [Reaction]
    /// stable id; when set with `onChange` the root self-wires
    /// (`targetId == "<id>"`, event `.click`); each emoji gets
    /// `id == "<id>-r-<index>"`.
    public let id: String?
    public let onChange: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    public init(reactions: [Reaction], id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.reactions = reactions; self.id = id; self.onChange = onChange
        self.identity = nil
    }

    /// the typed door: a declaration site names the root and its emoji.
    public init(reactions: [Reaction], id: ElementID, onChange: OutcomeHandler? = nil) {
        self.reactions = reactions; self.id = id.domID; self.onChange = onChange
        self.identity = .token(id.token)
    }

    /// the identity the root and its emoji derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onChange != nil)
    }

    public var body: some View {
        Element(.div, rootAttributes) {
            for (index, reaction) in reactions.enumerated() {
                Element(.button, emojiAttributes(reaction, at: index)) {
                    Element(.span, [.aria([.hidden(.yes)])]) { Text(reaction.emoji) }
                    Element(.span, [.sheetClass(SheetClass.reactionsCount)]) { Text(String(reaction.count)) }
                }
            }
            Element(.button, [
                .sheetClass(SheetClass.reactionsMore),
                .aria([.label(RenderContext.currentStrings.addReaction)]),
            ]) {
                Text("＋")
            }
        }
    }

    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.reactions)]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onChange) }
        return attributes
    }

    private func emojiAttributes(_ reaction: Reaction, at index: Int) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.reactionsEmoji.css + (reaction.active ? " " + SheetClass.reactionsEmojiActive.css : ""))),
        ]
        if let emoji = rootIdentity?.child("r", index) { attributes.append(emoji.idAttribute) }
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
            .class(ClassName(SheetClass.typing.css + (inline ? " " + SheetClass.typingInline.css : ""))),
            .role(.status),
            .aria([.label(RenderContext.currentStrings.someoneIsTyping)]),
        ]) {
            Element(.span, [.sheetClass(SheetClass.typingDot)]) { EmptyView() }
            Element(.span, [.sheetClass(SheetClass.typingDot)]) { EmptyView() }
            Element(.span, [.sheetClass(SheetClass.typingDot)]) { EmptyView() }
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
    public let onTap: OutcomeHandler?
    public init(title: String? = nil, text: String, time: String = "", read: Bool = false, icon: IconName? = nil, id: String? = nil, onTap: OutcomeHandler? = nil) {
        self.title = title; self.text = text; self.time = time; self.read = read; self.icon = icon; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        Element(.div, rootAttributes) {
            if let icon {
                Element(.span, [.sheetClass(SheetClass.notificationIcon)]) {
                    WebUIIcon(icon, size: .medium)
                }
            } else {
                Element(.span, [.sheetClass(SheetClass.notificationIcon)]) {
                    Element(.span, [.sheetClass(SheetClass.notificationUnread)]) { EmptyView() }
                }
            }
            Element(.div, [.sheetClass(SheetClass.notificationBody)]) {
                if let title {
                    Element(.div, [.sheetClass(SheetClass.notificationTitle)]) { Text(title) }
                }
                Element(.div, [.sheetClass(SheetClass.notificationText)]) { Text(text) }
                if !time.isEmpty {
                    Element(.div, [.sheetClass(SheetClass.notificationTime)]) { Text(time) }
                }
            }
        }
    }

    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.notification.css + (read ? " " + SheetClass.notificationRead.css : ""))),
        ]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, outcome: onTap) }
        return attributes
    }
}

// MARK: WebUI Toast Stack
/// where a toast stack sits in the viewport.
///
/// the five placements are the stack's own class vocabulary:
/// `toast-stack--<rawValue>`. a fixed placement pins the stack to a corner
/// above the page (`--z-toast`); `inline` leaves it in the flow where the page
/// rendered it.
public enum ToastPlacement: String, Sendable, CaseIterable {
    case topLeading = "top-leading"
    case topTrailing = "top-trailing"
    case bottomLeading = "bottom-leading"
    case bottomTrailing = "bottom-trailing"
    case inline

    /// the sheet class the placement names.
    public var sheetClass: SheetClass {
        switch self {
            case .topLeading: return SheetClass.toastStackTopLeading
            case .topTrailing: return SheetClass.toastStackTopTrailing
            case .bottomLeading: return SheetClass.toastStackBottomLeading
            case .bottomTrailing: return SheetClass.toastStackBottomTrailing
            case .inline: return SheetClass.toastStackInline
        }
    }
}

/// a stack container for toasts.
public struct WebUIToastStack: View {
    public let children: ViewNode
    /// where the stack is fixed in the viewport; `topTrailing` by default.
    public let placement: ToastPlacement
    public init(placement: ToastPlacement = .topTrailing, @ViewBuilder content: () -> ViewNode) {
        self.placement = placement
        self.children = content()
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.toastStack), .sheetClass(placement.sheetClass), .aria([.live(.polite)])]) {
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
    public let onTap: OutcomeHandler?
    public init(count: Int = 0, icon: IconName = .bell, id: String? = nil, onTap: OutcomeHandler? = nil) {
        self.count = count; self.icon = icon; self.id = id; self.onTap = onTap
    }

    public var body: some View {
        Element(.button, rootAttributes) {
            Element(.span, [.sheetClass(SheetClass.bellIcon)]) {
                WebUIIcon(icon, size: .medium)
            }
            if count > 0 {
                Element(.span, [.sheetClass(SheetClass.bellBadge)]) { Text(String(count)) }
            }
        }
    }

    /// the class, then the routing pair, then the accessible name — the order
    /// the string builder emitted them in.
    private var rootAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.bell)]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, outcome: onTap) }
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
///
/// the default render is the inert `<div>`; giving `onTap` turns the card into
/// a `<button type="button">` carrying the same classes plus the click routing
/// pair (`id` names the routing key, `nil` mints one for the render pass).
public struct WebUIStatCard: View {
    public let label: String
    public let value: String
    public let delta: String?
    /// the legacy string trend; the typed door stores `trendDirection` instead.
    public let trend: String?
    /// the typed trend the typed door named; `nil` keeps the legacy string reading.
    public let trendDirection: Trend?
    public let accent: Bool
    /// whether the card is the selected member of a set: emits `aria-pressed`
    /// on an interactive card and the accent ring always.
    public let selected: Bool
    /// the routing key the interactive button wires under.
    public let id: String?
    public let onTap: OutcomeHandler?
    /// the accessible name an interactive card announces; nil keeps the
    /// button's content-derived name, which is its label + value text.
    public let ariaLabel: String?
    /// the structural identity a typed door named: its spelling is the dom
    /// id and its token is the routing id, so one symbol names both.
    private let identityToken: IDToken?

    public init(_ label: String, value: String, delta: String? = nil, trend: String? = nil, accent: Bool = false, id: String? = nil, onTap: OutcomeHandler? = nil, ariaLabel: String? = nil, selected: Bool = false) {
        self.init(label, value: value, delta: delta, trend: trend, trendDirection: nil, accent: accent, selected: selected, id: id, identityToken: nil, onTap: onTap, ariaLabel: ariaLabel)
    }

    /// the typed-trend door: the direction is the shared `Trend`, not a string.
    public init(_ label: String, value: String, delta: String? = nil, trend: Trend?, accent: Bool = false, selected: Bool = false, id: String? = nil, onTap: OutcomeHandler? = nil, ariaLabel: String? = nil) {
        self.init(label, value: value, delta: delta, trend: nil, trendDirection: trend, accent: accent, selected: selected, id: id, identityToken: nil, onTap: onTap, ariaLabel: ariaLabel)
    }

    /// the single-identity door: one `DOMTarget` is the dom id, the routing id
    /// and the handler registration.
    public init(_ label: String, value: String, delta: String? = nil, accent: Bool = false, selected: Bool = false, trend: Trend? = nil, target: some DOMTarget, onTap: OutcomeHandler? = nil, ariaLabel: String? = nil) {
        self.init(label, value: value, delta: delta, trend: nil, trendDirection: trend, accent: accent, selected: selected, id: target.idToken, identityToken: target.token, onTap: onTap, ariaLabel: ariaLabel)
    }

    /// the declaration-site twin of the single-identity door.
    public init(_ label: String, value: String, delta: String? = nil, accent: Bool = false, selected: Bool = false, trend: Trend? = nil, target: ElementID, onTap: OutcomeHandler? = nil, ariaLabel: String? = nil) {
        self.init(label, value: value, delta: delta, trend: nil, trendDirection: trend, accent: accent, selected: selected, id: target.domID, identityToken: target.token, onTap: onTap, ariaLabel: ariaLabel)
    }

    private init(_ label: String, value: String, delta: String?, trend: String?, trendDirection: Trend?, accent: Bool, selected: Bool, id: String?, identityToken: IDToken?, onTap: OutcomeHandler?, ariaLabel: String?) {
        self.label = label
        self.value = value
        self.delta = delta
        self.trend = trend
        self.trendDirection = trendDirection
        self.accent = accent
        self.selected = selected
        self.id = id
        self.identityToken = identityToken
        self.onTap = onTap
        self.ariaLabel = ariaLabel
    }

    public var body: some View {
        let className = ClassName(SheetClass.statCard.css + ((accent || selected) ? " " + SheetClass.statCardAccent.css : ""))
        return statCardElement(className: className)
    }

    /// the labels, value and optional delta shared by both renders.
    @ViewBuilder
    private var cardContent: ViewNode {
        Element(.div, [.sheetClass(SheetClass.statCardLabel)]) { Text(label) }
        Element(.div, [.sheetClass(SheetClass.statCardValue)]) { Text(value) }
        if let delta {
            Element(.div, [.class(ClassName(SheetClass.statCardDelta.css + " " + SheetClass.delta.css + " " + deltaTone))]) {
                Text(delta)
            }
        }
    }

    /// the delta's tone class: the typed direction owns its tone, and the
    /// legacy string keeps the 1.x reading (`"down"` is down, anything else up).
    private var deltaTone: String {
        if let trendDirection {
            switch trendDirection {
                case .up: return SheetClass.deltaUp.css
                case .down: return SheetClass.deltaDown.css
                case .flat: return ExtrasCommsClass.deltaFlat.token
            }
        }
        let up = (trend ?? "") != "down"
        return up ? SheetClass.deltaUp.css : SheetClass.deltaDown.css
    }

    /// the interactive card is a button; the inert one keeps the div bytes.
    private func statCardElement(className: ClassName) -> Element {
        // a selected card announces its pressed state; a typed interactive
        // card announces the unselected half too, so the pair is a real toggle.
        let pressed: AriaPressed? = selected ? .yes : ((identityToken != nil && onTap != nil) ? .no : nil)
        guard let onTap else {
            var attributes: [ElementAttribute] = [.class(className)]
            if identityToken != nil, let id { attributes.append(.id(id)) }
            if let pressed { attributes.append(.aria([.pressed(pressed)])) }
            return Element(.div, attributes) { cardContent }
        }
        var attributes: [ElementAttribute] = [.type("button"), .class(className)]
        if identityToken != nil, let id { attributes.append(.id(id)) }
        if let ariaLabel, let pressed {
            attributes.append(.aria([.label(ariaLabel), .pressed(pressed)]))
        } else if let ariaLabel {
            attributes.append(.aria([.label(ariaLabel)]))
        } else if let pressed {
            attributes.append(.aria([.pressed(pressed)]))
        }
        if let identityToken {
            attributes += wiredControlAttributeList(token: identityToken, event: .click, outcome: onTap)
        } else if let id {
            attributes += wiredControlAttributeList(id: id, event: .click, outcome: onTap)
        } else if let token = mintedStatToken() {
            attributes += wiredControlAttributeList(token: token, event: .click, outcome: onTap)
        }
        return Element(.button, attributes) { cardContent }
    }
}

// MARK: WebUI Stat Strip
/// a row of stat cards on the sheet's `grid`, named by an optional label so
/// assistive tech reads the strip as one group rather than loose numbers.
public struct WebUIStatStrip: View {
    public let label: String?
    public let id: String?
    public let columns: Int
    public let children: ViewNode

    public init(_ label: String? = nil, id: String? = nil, columns: Int = 4, @ViewBuilder content: () -> ViewNode) {
        self.label = label
        self.id = id
        self.columns = columns
        self.children = content()
    }

    public var body: some View {
        var cls = "grid"
        switch columns {
            case 2: cls += " grid--2"
            case 3: cls += " grid--3"
            case 4: cls += " grid--4"
            default: break
        }
        var attributes: [ElementAttribute] = [.class(ClassName(cls))]
        if let id { attributes.append(.id(id)) }
        if let label { attributes.append(.aria([.label(label)])) }
        return Element(.div, attributes) { children }
    }
}

/// one element id minted for this render pass, or `nil` outside a context —
/// the same door `WebUISearchField` uses when a caller named no id.
private func mintedStatToken() -> IDToken? {
    guard var context = RenderContext.current else { return nil }
    return context.nextElementID().token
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
            case .up: suffix = " " + SheetClass.deltaUp.css; glyph = "▲"
            case .down: suffix = " " + SheetClass.deltaDown.css; glyph = "▼"
            case .flat: suffix = " " + ExtrasCommsClass.deltaFlat.token; glyph = "▬"
        }
        return Element(.span, [.class(ClassName(SheetClass.delta.css + suffix))]) {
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
        Element(.div, [.sheetClass(SheetClass.skeletonCard)]) {
            if withMedia {
                Element(.div, [.class(ClassName(SheetClass.skeletonCardMedia.css + " " + SheetClass.skeleton.css + " " + SheetClass.skeletonRect.css))]) { EmptyView() }
            }
            Element(.div, [.class(ClassName(SheetClass.skeletonText.css + " " + SheetClass.skeletonTextW100.css + " " + SheetClass.skeleton.css))]) { EmptyView() }
            Element(.div, [.class(ClassName(SheetClass.skeletonText.css + " " + SheetClass.skeletonTextW60.css + " " + SheetClass.skeleton.css))]) { EmptyView() }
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
        Element(.div, [.sheetClass(SheetClass.avatarStack)]) {
            for entry in initials {
                Element(.span, [.class(ClassName(SheetClass.avatar.css + " " + SheetClass.avatarMd.css + " " + SheetClass.avatarInitials.css))]) { Text(entry) }
            }
            if more > 0 {
                Element(.span, [.class(ClassName(SheetClass.avatar.css + " " + SheetClass.avatarMd.css + " " + SheetClass.avatarMore.css))]) { Text("+\(more)") }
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
            case .online: return " " + SheetClass.badgeStatusDotOnline.css
            case .away: return " " + SheetClass.badgeStatusDotAway.css
            case .busy: return " " + SheetClass.badgeStatusDotBusy.css
            case .offline: return " " + SheetClass.badgeStatusDotOffline.css
            case .live: return " " + SheetClass.badgeStatusDotLive.css
        }
    }

    public init(_ label: String, status: Presence = .online) { self.label = label; self.status = status }

    public var body: some View {
        Element(.span, [.sheetClass(SheetClass.badgeStatus)]) {
            Element(.span, [.class(ClassName(SheetClass.badgeStatusDot.css + " " + Self.classFor(status)))]) { EmptyView() }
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
        Element(.span, [.sheetClass(SheetClass.badgeCount)]) {
            Element(.span, [.sheetClass(SheetClass.badgeCountIcon)]) {
                WebUIIcon(icon, size: .medium)
            }
            Element(.span, [.sheetClass(SheetClass.badgeCountNum)]) { Text(String(count)) }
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
            .class(ClassName(SheetClass.radioGroup.css + (inline ? " " + SheetClass.radioGroupInline.css : ""))),
            .role(.radioGroup),
        ]) {
            for option in options {
                Element(.label, [.sheetClass(SheetClass.radio)]) {
                    VoidElement(.input, Self.inputAttributes(option, checked: option.value == selected))
                    Element(.span, [.sheetClass(SheetClass.radioCircle)]) { EmptyView() }
                    Element(.span, [.sheetClass(SheetClass.radioLabel)]) { Text(option.label) }
                }
            }
        }
    }

    /// type, name, value, the checked flag, then the class — the order the
    /// string builder emitted them in.
    private static func inputAttributes(_ option: Option, checked: Bool) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [.type("radio"), .name("radio-group"), .value(option.value)]
        if checked { attributes.append(.flag(.checked)) }
        attributes.append(.sheetClass(SheetClass.radioInput))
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
        Element(.div, [.class(ClassName(SheetClass.checkboxGroup.css + (inline ? " " + SheetClass.checkboxGroupInline.css : "")))]) {
            for option in options {
                Element(.label, [.sheetClass(SheetClass.checkbox)]) {
                    VoidElement(.input, Self.inputAttributes(checked: option.checked))
                    Element(.span, [.sheetClass(SheetClass.checkboxBox)]) { EmptyView() }
                    Element(.span, [.sheetClass(SheetClass.checkboxLabel)]) { Text(option.label) }
                }
            }
        }
    }

    /// type, then the class, then the checked flag — the string builder's order.
    private static func inputAttributes(checked: Bool) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = [.type("checkbox"), .sheetClass(SheetClass.checkboxInput)]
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
            case .neutral: return ExtrasCommsClass.bannerNeutral.token
            case .primary: return ExtrasCommsClass.bannerPrimary.token
            case .secondary: return ExtrasCommsClass.bannerSecondary.token
            case .info: return SheetClass.bannerInfo.css
            case .success: return SheetClass.bannerSuccess.css
            case .warning: return SheetClass.bannerWarning.css
            case .danger: return SheetClass.bannerError.css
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
    /// the root's readable id, when the string door built this value.
    public let id: String?
    /// the root's typed identity, when a caller passed a target: the id the
    /// dismissal hands back to `onDismiss` is the token's `i-<8 base36>`
    /// spelling, so the root a patch removes is the root the render emitted.
    public let target: IDToken?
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
        self.target = nil
        self.onDismiss = nil
    }

    /// the typed door: one target names the strip's root, and the dismissal
    /// hands the same identity back to `onDismiss`.
    public init(
        tone: Tone = .info,
        title: String? = nil,
        message: String,
        dismissible: Bool = false,
        icon: IconName? = nil,
        target: some DOMTarget
    ) {
        self.tone = tone
        self.title = title
        self.message = message
        self.dismissible = dismissible
        self.icon = icon ?? Self.defaultIcon(for: tone)
        self.id = nil
        self.target = target.token
        self.onDismiss = nil
    }

    /// the typed door for a strip named by a declaration site.
    public init(
        tone: Tone = .info,
        title: String? = nil,
        message: String,
        dismissible: Bool = false,
        icon: IconName? = nil,
        target: ElementID
    ) {
        self.tone = tone
        self.title = title
        self.message = message
        self.dismissible = dismissible
        self.icon = icon ?? Self.defaultIcon(for: tone)
        self.id = nil
        self.target = target.token
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { SheetClass.bannerClose.css }
    /// the banner's close control is a wired click control (`.onDismiss`); there
    /// is no static dismiss marker — `data-dismiss` is the toast's own selector.
    public var dismissMarker: String { "" }
    /// the root's identity in the door's own spelling: the caller's readable id,
    /// or the typed target's minted one. either way it is the id the handler's
    /// `me` carries, so a patch addresses the element the render emitted.
    public var dismissRootIdentifier: String? { id ?? target?.domID }

    @ViewBuilder
    public var body: some View {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
        Element(.div, attributes(for: dismissal)) {
            Element(.div, [.class(ClassName(SheetClass.bannerIcon.css + " " + SheetClass.fillSlot.css))]) {
                WebUIIcon(icon, size: .slot)
            }
            Element(.div, [.sheetClass(SheetClass.bannerBody)]) {
                if let title {
                    Element(.span, [.sheetClass(SheetClass.bannerTitle)]) { Text(title) }
                }
                Element(.div, [.sheetClass(SheetClass.bannerText)]) { Text(message) }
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
            .class(ClassName(SheetClass.banner.css + " " + Self.classFor(tone))),
            .role(.status),
        ]
        if let elementID = dismissal.elementID ?? id ?? target?.domID {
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
        Element(.div, [.sheetClass(SheetClass.activity)]) {
            for group in groups {
                Element(.div, [.sheetClass(SheetClass.activityGroup)]) { Text(group.title) }
                for item in group.items {
                    Element(.div, [.sheetClass(SheetClass.activityItem)]) {
                        Element(.div, [.class(ClassName(SheetClass.activityIcon.css + " " + SheetClass.fillSlot.css))]) {
                            WebUIIcon(item.icon, size: .slot)
                        }
                        Element(.div, [.sheetClass(SheetClass.activityText)]) { Text(item.text) }
                        if let time = item.time {
                            Element(.span, [.sheetClass(SheetClass.activityTime)]) { Text(time) }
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
    /// the children, as the nodes the builder already produced.
    ///
    /// the scroller renders them in REVERSE order (`children.reversed()`), a
    /// runtime sequence walk with no `Group` equivalent — a group renders
    /// forwards — so the slot stays an array rather than a builder closure.
    public let children: [ViewNode]

    public init(
        height: String = "20rem",
        id: String? = nil,
        fade: Bool = true,
        ariaLabel: String = WebUIStrings.english.messages,
        scrollKey: String? = nil,
        content: [ViewNode]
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
            .class(ClassName(SheetClass.scrollArea.css + " " + SheetClass.scrollAreaReverse.css + (fade ? " " + SheetClass.scrollAreaFadeY.css : ""))),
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
            .class(ClassName(SheetClass.marker.css + (sticky ? " " + SheetClass.markerSticky.css : ""))),
            .role(.separator),
        ]) {
            if spread {
                Element(.span, [.sheetClass(SheetClass.markerRule)]) { EmptyView() }
            }
            if let icon {
                Element(.span, [.sheetClass(SheetClass.markerGlyph)]) {
                    WebUIIcon(icon, size: .slot)
                }
            }
            Element(.span, [.sheetClass(SheetClass.markerLabel)]) { Text(label) }
            if spread {
                Element(.span, [.sheetClass(SheetClass.markerRule)]) { EmptyView() }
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
            case .idle: return ExtrasCommsClass.attachmentIdle.token
            case .loading: return SheetClass.attachmentUploading.css
            case .ready: return ""
            case .failed: return SheetClass.attachmentError.css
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

    public var dismissButtonClass: String { SheetClass.attachmentRemove.css }
    /// the attachment's remove control is a wired click control (`.onDismiss`);
    /// there is no static dismiss marker — `data-dismiss` is the toast's own
    /// selector.
    public var dismissMarker: String { "" }
    public var dismissRootIdentifier: String? { id }

    @ViewBuilder
    public var body: some View {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.removeAttachment)
        Element(.div, attributes(for: dismissal)) {
            Element(.span, [.sheetClass(SheetClass.attachmentIcon)]) {
                WebUIIcon(icon, size: .small)
            }
            Element(.span, [.sheetClass(SheetClass.attachmentBody)]) {
                Element(.span, [.sheetClass(SheetClass.attachmentName)]) { Text(name) }
                if let meta {
                    Element(.span, [.sheetClass(SheetClass.attachmentMeta)]) { Text(meta) }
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
            .class(ClassName(SheetClass.attachment.css + (stateClass.isEmpty ? "" : " " + stateClass))),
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
            extraClass = " " + SheetClass.chatReceiptRead.css
        }
        return Element(.span, [
            .class(ClassName(SheetClass.chatReceipt.css + extraClass)),
            .role(.img),
            .aria([.label(label)]),
        ]) {
            WebUIIcon(icon, size: .small)
        }
    }

    private func reactionPill(_ reaction: Reaction) -> some View {
        Element(.span, [
            .class(ClassName(SheetClass.chatReaction.css + (reaction.active ? " " + SheetClass.chatReactionActive.css : ""))),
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
                Element(.span, [.sheetClass(SheetClass.chatTime)]) {
                    Text(time)
                    if let receipt, side == .sent {
                        receiptView(receipt)
                    }
                }
            }
        }
        if !reactions.isEmpty {
            Element(.div, [.sheetClass(SheetClass.chatReactions)]) {
                for reaction in reactions {
                    reactionPill(reaction)
                }
            }
        }
    }

    private var bubbleAttributes: [ElementAttribute] {
        var attributes: [ElementAttribute] = [.class(ClassName(SheetClass.chatBubble.css + " " + side.rawValue))]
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
            .class(ClassName(SheetClass.chatReaction.css + (reaction.active ? " " + SheetClass.chatReactionActive.css : ""))),
        ]) {
            Element(.span, [.aria([.hidden(.yes)])]) { Text(reaction.label) }
            Element(.span, []) { Text(String(reaction.count)) }
        }
    }

    public var body: some View {
        Element(.div, [.class(ClassName(SheetClass.chatThread.css + (own ? " " + SheetClass.chatThreadOwn.css : "")))]) {
            Element(.div, [.sheetClass(SheetClass.chatMeta)]) {
                Element(.span, []) { Text(name) }
                if let time { Element(.span, []) { Text(time) } }
            }
            Element(.div, [.class(ClassName(SheetClass.chatBubble.css + (own ? " " + SheetClass.chatBubbleOwn.css : "")))]) {
                for (index, line) in text.components(separatedBy: "\n").enumerated() {
                    if index > 0 { VoidElement(.br) }
                    Text(line)
                }
            }
            if !reactions.isEmpty {
                Element(.div, [.sheetClass(SheetClass.chatReactions)]) {
                    for reaction in reactions {
                        reactionPill(reaction)
                    }
                }
            }
        }
    }
}
