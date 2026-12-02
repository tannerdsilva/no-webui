import Logging
import WebUICore

// MARK: - Foundation-free formatting helpers
//
// printf-equivalent number formatting that never touches Foundation, so this
// module renders identically in plain-stdlib contexts (shared with the
// server build). `String(format:)` previously backed these call sites; these
// mirror its output: fixed-point `%.Nf` (round half-to-even at the last
// printed digit, matching the FPU's default mode) and zero-padded `%0Nd`
// integers (the sign occupies one width slot, like printf).

/// `%.Nf`-style fixed-point rendering of `Double`: exactly `places` digits
/// after the decimal separator. rounds half-to-even at that position, like
/// `printf`'s `%.Nf` under the default FPU rounding mode.
func webuiFixedPoint(_ value: Double, places: Int) -> String {
    precondition(places >= 0 && places <= 6, "webuiFixedPoint: unsupported places")
    guard value.isFinite else { return String(value) }
    if value == 0 {
        let f = String(repeating: "0", count: places)
        let dot = f.isEmpty ? "" : "."
        return (value.sign == .minus ? "-" : "") + "0" + dot + f
    }
    // exact integer = round-half-even(value * 10^places).
    // value = m * 2^(e-52) exactly (m = 53-bit significand, e = exponent), so
    // value * 10^p = m * 5^p * 2^(e-52+p) = A / 2^s with A = m*5^p integer.
    // rounding A/2^s to the nearest integer (ties to even) is pure integer
    // arithmetic -- no intermediate double rounding, matching printf %.Nf.
    let fraction = value.significandBitPattern & ((1 << 52) - 1)
    let m = (1 << 52) | fraction
    var pow5: Int64 = 1
    for _ in 0..<places { pow5 *= 5 }
    let A = Int64(bitPattern: m) * pow5
    let s = 52 - value.exponent - places
    let scaled: Int64
    if s <= 0 {
        let shift = -s
        if shift >= 63 { scaled = 0 } else if shift == 0 {
            scaled = Int64(clamping: A)
        } else {
            scaled = Int64(clamping: A) &<< shift
        }
    } else if s >= 63 {
        scaled = 0
    } else {
        let half = Int64(1) << (s - 1)
        let q = Int64(A >> s)
        let r = Int64(clamping: A) & ((Int64(1) << s) - 1)
        scaled = r > half ? q + 1 : (r < half ? q : (q % 2 == 0 ? q : q + 1))
    }
    let absScaled: Int64 = scaled < 0 ? -scaled : scaled
    var f = 1
    for _ in 0..<places { f *= 10 }
    let whole = absScaled / Int64(f)
    let frac = absScaled % Int64(f)
    var fracStr = String(frac)
    if fracStr.count < places {
        fracStr = String(repeating: "0", count: places - fracStr.count) + fracStr
    }
    let neg = value.sign == .minus
    let dot = places > 0 ? "." : ""
    return (neg ? "-" : "") + String(whole) + dot + fracStr
}

/// `%0Nd`-style rendering of `Int`: zero-padded to at least `width`
/// characters.
func webuiZeroPad(_ value: Int, width: Int) -> String {
    if value < 0 {
        return "-" + webuiZeroPad(-value, width: max(width - 1, 0))
    }
    let digits = "\(value)"
    if digits.count >= width { return digits }
    return String(repeating: "0", count: width - digits.count) + digits
}

// MARK: - WebUI Button
/// the design system's button: one of seven named appearances, an optional size and icon, and one routing or binding pair.
public struct WebUIButton: View {
    /// the button's ONE appearance axis. measured (W1.3 part 3): these seven
    /// cases are discrete named appearances whose sheet classes CONFLICT — they
    /// set the same `--btn-bg`/`background` properties, and no `.button--outline.button--danger`
    /// pair exists in the sheet — so there is nothing to split along. the defect
    /// was the name, not the shape. renamed from `Variant`.
    public enum Appearance: String, Sendable {
        case primary   = "button--primary"
        case secondary = "button--secondary"
        case outline   = "button--outline"
        case ghost     = "button--ghost"
        case danger    = "button--danger"
        case success   = "button--success"
        case warning   = "button--warning"
    }

    @available(*, unavailable, renamed: "Appearance")
    public typealias Variant = Appearance

    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    public let label: String
    public let appearance: Appearance
    public let size: ControlSize
    public let disabled: Bool
    public let id: String?
    public let fullWidth: Bool
    public let loading: Bool
    /// self-wiring tap handler. when set, the button routes its click under
    /// the stable `id` (a render-context id is minted when `id` is nil) via
    /// `controlAttributes`, so a re-rendered region keeps routing without the
    /// `.onClick` modifier dance. nil (default) renders the static button.
    public let onTap: EventHandler?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "button--sm"
            case .md: return "button--md"
            case .lg: return "button--lg"
            case .xl: return "button--xl"
        }
    }

    public init(
        _ label: String,
        appearance: Appearance = .primary,
        size: ControlSize = .md,
        disabled: Bool = false,
        id: String? = nil,
        fullWidth: Bool = false,
        loading: Bool = false,
        onTap: EventHandler? = nil
    ) {
        self.label = label
        self.appearance = appearance
        self.size = size
        self.disabled = disabled
        self.id = id
        self.fullWidth = fullWidth
        self.loading = loading
        self.onTap = onTap
    }

    /// the 1.x initializer. `variant:` was the fused vocabulary's spelling; the
    /// parameter is renamed and forwards, so a 1.x call site keeps compiling
    /// with byte-identical output. the parameter is required (no default) so it
    /// discriminates cleanly from the `appearance:` initializer above.
    @available(*, unavailable, message: "use appearance: — the members are the button's one appearance axis")
    public init(
        _ label: String,
        variant: Appearance,
        size: ControlSize = .md,
        disabled: Bool = false,
        id: String? = nil,
        fullWidth: Bool = false,
        loading: Bool = false,
        onTap: EventHandler? = nil
    ) {
        self.init(label, appearance: variant, size: size, disabled: disabled, id: id, fullWidth: fullWidth, loading: loading, onTap: onTap)
    }

    public func render(into buffer: inout HTMLBuffer) {
        var classes = "button \(appearance.rawValue) \(Self.classFor(size))"
        if fullWidth { classes += " button--full" }
        if loading { classes += " button--loading" }

        // self-wiring: an onTap handler routes the tap under the stable id
        // (minting one from the render context when the caller left id nil),
        // so a re-rendered region keeps routing without the .onClick dance.
        var wireAttrs = ""
        if onTap != nil {
            let wireID: String
            if let id {
                wireID = id
            } else if var ctx = RenderContext.current {
                wireID = ctx.nextComponentID().value
            } else {
                wireID = ""
            }
            if !wireID.isEmpty {
                wireAttrs = wiredControlAttributes(id: wireID, event: .click, handler: onTap)
            }
        }

        var attributeText = ""
        if let id { attributeText += " id=\"\(htmlEscape(id))\"" }
        attributeText += wireAttrs
        attributeText += " class=\"\(classes)\""
        if disabled { attributeText += " disabled" }
        if loading { attributeText += Aria.busy(.yes).render() }
        buffer.beginElement("button", attributeText)
        buffer.endOpenTag()
        if loading {
            buffer.append("<span class=\"button__spinner\"></span>")
        }
        buffer.append("<span class=\"button__label\">\(htmlEscape(label))</span>")
        buffer.endElement()
    }
}

// MARK: - WebUI Text Input
/// the design system's text field: label, placeholder, help text and validation state in one control.
public struct WebUIInput: View {
    @available(*, unavailable, renamed: "ValidationState")
    public typealias State = ValidationState

    public let placeholder: String
    public let state: ValidationState
    public let disabled: Bool
    public let id: String?
    public let type: InputType
    public let label: String?
    public let helpText: String?

    /// this component's own class for a shared validation state — the sheet's
    /// bytes are unchanged, `none`'s empty string included.
    private static func classFor(_ state: ValidationState) -> String {
        switch state {
            case .none: return ""
            case .success: return "input--success"
            case .warning: return "input--warning"
            case .error: return "input--error"
        }
    }

    public init(
        placeholder: String = "",
        state: ValidationState = .none,
        disabled: Bool = false,
        id: String? = nil,
        type: InputType = .text,
        label: String? = nil,
        helpText: String? = nil
    ) {
        self.placeholder = placeholder
        self.state = state
        self.disabled = disabled
        self.id = id
        self.type = type
        self.label = label
        self.helpText = helpText
    }

    public func render(into buffer: inout HTMLBuffer) {

        if let label {
            buffer.append("<label class=\"input__label\"")
            if let id { buffer.append(" for=\"\(id)\"") }
            buffer.append(">\(htmlEscape(label))</label>")
        }

        buffer.append("<div class=\"input-wrapper\">")
        buffer.append("<input")
        if let id { buffer.append(" id=\"\(htmlEscape(id))\"") }
        buffer.append(" type=\"\(type.rawValue)\"")
        buffer.append(" class=\"input \(Self.classFor(state))\"")
        buffer.append(" placeholder=\"\(htmlEscape(placeholder))\"")
        if disabled { buffer.append(" disabled") }
        buffer.append(">")
        buffer.append("</div>")

        if let helpText {
            let helpClass = state == .error ? "input__help input__help--error" : "input__help"
            buffer.append("<span class=\"\(helpClass)\">\(htmlEscape(helpText))</span>")
        }

    }
}

// MARK: - WebUI Card
/// the card surface plus the anatomy the sheet styles above the body:
/// an optional media block (with a badge), a header (eyebrow / title / trailing
/// glyph), the body itself, a footer meta line, and a full-bleed action bar.
/// every anatomy slot defaults to absent, so a bare `WebUICard { … }` renders
/// exactly the markup it always has.
public struct WebUICard: View {
    /// the 1.x fused enum, kept only for the deprecated initializer below.
    ///
    /// a `Variant` that could be `.disabled`, or `.compact`, was never a variant:
    /// it fused an elevation axis (`elevated`/`outlined`/`flat`) with five
    /// orthogonal flags. use `elevation:` plus the typed flags.
    @available(*, unavailable, message: "use elevation: plus the typed flags")
    public enum Variant: String, Sendable {
        case elevated = "card--elevated"
        case outlined = "card--outlined"
        case flat     = "card--flat"
        case interactive = "card--interactive"
        /// media beside the body (`.card--horizontal`). the sheet's horizontal
        /// model is media + body only, so a header here becomes its own middle
        /// column — prefer media plus body content for this variant.
        case horizontal  = "card--horizontal"
        /// hover-lift without the pointer affordance (`.card--hover`).
        case hover       = "card--hover"
        /// tighter body padding (`.card--compact`).
        case compact     = "card--compact"
        /// inert treatment (`.card--disabled`).
        case disabled    = "card--disabled"
    }

    /// the elevation axis. `nil` leaves the card at its BASE surface — no
    /// elevation class at all — which is exactly what the fused 1.x flag cases
    /// rendered, since the enum could hold only one class. keeping that surface
    /// expressible is what lets the flags COMPOSE with elevation while every 1.x
    /// call site still renders byte-identically.
    public let elevation: Elevation?
    public let interactive: Bool
    public let horizontal: Bool
    public let hover: Bool
    public let compact: Bool
    public let disabled: Bool
    public let id: String?
    public let children: ViewNode
    /// small caps label above the title.
    public let eyebrow: String?
    public let title: String?
    /// muted line under the title.
    public let description: String?
    /// glyph in the header's trailing slot.
    public let headerIcon: IconName?
    /// leading media block. a glyph placeholder, so the component never has to
    /// sanitize caller-supplied geometry.
    public let media: IconName?
    /// badge text over the media block.
    public let mediaBadge: String?
    /// muted copy above the body's own content.
    public let text: String?
    /// footer's meta line.
    public let footerMeta: String?
    /// full-bleed action bar under the body.
    public let actions: ViewNode
    /// whether the actions block has content. the action bar exists only when it
    /// does — the `!actions.isEmpty` branch, decided once at init.
    public let hasActions: Bool

    /// this component's own class for a shared elevation — the sheet's bytes are
    /// unchanged.
    private static func classFor(_ elevation: Elevation) -> String {
        switch elevation {
            case .flat: return "card--flat"
            case .outlined: return "card--outlined"
            case .elevated: return "card--elevated"
        }
    }

    public init(
        elevation: Elevation? = .elevated,
        interactive: Bool = false,
        horizontal: Bool = false,
        hover: Bool = false,
        compact: Bool = false,
        disabled: Bool = false,
        id: String? = nil,
        eyebrow: String? = nil,
        title: String? = nil,
        description: String? = nil,
        headerIcon: IconName? = nil,
        media: IconName? = nil,
        mediaBadge: String? = nil,
        text: String? = nil,
        footerMeta: String? = nil,
        @ElementBuilder actions: () -> ViewNode,
        @ElementBuilder content: () -> ViewNode
    ) {
        let builtActions = actions()
        self.elevation = elevation
        self.interactive = interactive
        self.horizontal = horizontal
        self.hover = hover
        self.compact = compact
        self.disabled = disabled
        self.id = id
        self.eyebrow = eyebrow
        self.title = title
        self.description = description
        self.headerIcon = headerIcon
        self.media = media
        self.mediaBadge = mediaBadge
        self.text = text
        self.footerMeta = footerMeta
        self.actions = builtActions
        self.hasActions = !builtActions.isEmpty
        self.children = content()
    }

    /// no action bar: the block yields nothing, so the bar is absent.
    public init(
        elevation: Elevation? = .elevated,
        interactive: Bool = false,
        horizontal: Bool = false,
        hover: Bool = false,
        compact: Bool = false,
        disabled: Bool = false,
        id: String? = nil,
        eyebrow: String? = nil,
        title: String? = nil,
        description: String? = nil,
        headerIcon: IconName? = nil,
        media: IconName? = nil,
        mediaBadge: String? = nil,
        text: String? = nil,
        footerMeta: String? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.elevation = elevation
        self.interactive = interactive
        self.horizontal = horizontal
        self.hover = hover
        self.compact = compact
        self.disabled = disabled
        self.id = id
        self.eyebrow = eyebrow
        self.title = title
        self.description = description
        self.headerIcon = headerIcon
        self.media = media
        self.mediaBadge = mediaBadge
        self.text = text
        self.footerMeta = footerMeta
        self.actions = .empty
        self.hasActions = false
        self.children = content()
    }

    /// the 1.x initializer. it maps the fused vocabulary onto the split one and
    /// reproduces the fused enum's EXACT bytes: a flag case rendered the base
    /// surface with no elevation class, so it maps to `elevation: nil` + the flag.
    /// the parameter is required (no default) so it discriminates cleanly from
    /// the `elevation:` initializer above.
    @available(*, unavailable, message: "use elevation: plus the typed flags")
    public init(
        variant: Variant,
        id: String? = nil,
        eyebrow: String? = nil,
        title: String? = nil,
        description: String? = nil,
        headerIcon: IconName? = nil,
        media: IconName? = nil,
        mediaBadge: String? = nil,
        text: String? = nil,
        footerMeta: String? = nil,
        @ElementBuilder actions: () -> ViewNode,
        @ElementBuilder content: () -> ViewNode
    ) {
        var elevation: Elevation? = .elevated
        var interactive = false, horizontal = false, hover = false, compact = false, disabled = false
        switch variant {
            case .elevated: break
            case .outlined: elevation = .outlined
            case .flat: elevation = .flat
            case .interactive: elevation = nil; interactive = true
            case .horizontal: elevation = nil; horizontal = true
            case .hover: elevation = nil; hover = true
            case .compact: elevation = nil; compact = true
            case .disabled: elevation = nil; disabled = true
        }
        self.init(
            elevation: elevation, interactive: interactive, horizontal: horizontal,
            hover: hover, compact: compact, disabled: disabled,
            id: id, eyebrow: eyebrow, title: title, description: description,
            headerIcon: headerIcon, media: media, mediaBadge: mediaBadge,
            text: text, footerMeta: footerMeta, actions: actions, content: content
        )
    }

    /// the 1.x initializer without an action bar.
    @available(*, unavailable, message: "use elevation: plus the typed flags")
    public init(
        variant: Variant,
        id: String? = nil,
        eyebrow: String? = nil,
        title: String? = nil,
        description: String? = nil,
        headerIcon: IconName? = nil,
        media: IconName? = nil,
        mediaBadge: String? = nil,
        text: String? = nil,
        footerMeta: String? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        var elevation: Elevation? = .elevated
        var interactive = false, horizontal = false, hover = false, compact = false, disabled = false
        switch variant {
            case .elevated: break
            case .outlined: elevation = .outlined
            case .flat: elevation = .flat
            case .interactive: elevation = nil; interactive = true
            case .horizontal: elevation = nil; horizontal = true
            case .hover: elevation = nil; hover = true
            case .compact: elevation = nil; compact = true
            case .disabled: elevation = nil; disabled = true
        }
        self.init(
            elevation: elevation, interactive: interactive, horizontal: horizontal,
            hover: hover, compact: compact, disabled: disabled,
            id: id, eyebrow: eyebrow, title: title, description: description,
            headerIcon: headerIcon, media: media, mediaBadge: mediaBadge,
            text: text, footerMeta: footerMeta, content: content
        )
    }

    public func render(into buffer: inout HTMLBuffer) {
        var classes = "card"
        if let elevation { classes += " \(Self.classFor(elevation))" }
        if interactive { classes += " card--interactive" }
        if horizontal { classes += " card--horizontal" }
        if hover { classes += " card--hover" }
        if compact { classes += " card--compact" }
        if disabled { classes += " card--disabled" }
        var attributeText = " class=\"\(classes)\""
        if let id { attributeText += " id=\"\(htmlEscape(id))\"" }
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        if let media {
            buffer.append("<div class=\"card__media\">")
            if let mediaBadge { buffer.append("<span class=\"card__media-badge\">\(htmlEscape(mediaBadge))</span>") }
            WebUIIcon(media, size: .extraLarge).render(into: &buffer)
            buffer.append("</div>")
        }
        if eyebrow != nil || title != nil || headerIcon != nil {
            buffer.append("<div class=\"card__header\"><div>")
            if let eyebrow { buffer.append("<span class=\"card__eyebrow\">\(htmlEscape(eyebrow))</span>") }
            if let title { buffer.append("<div class=\"card__title\">\(htmlEscape(title))</div>") }
            buffer.append("</div>")
            if let headerIcon {
                buffer.append("<span class=\"card__icon\">" + WebUIIcon(headerIcon, size: .medium).markup.html + "</span>")
            }
            buffer.append("</div>")
        }
        // the padded interior: the design-system `.card__body` rule carries
        // the `--space-4` default, so a consumer can override the padding
        // through the normal cascade (modifier or page-scoped style)
        // without touching this component.
        buffer.append("<div class=\"card__body\">")
        if let description { buffer.append("<div class=\"card__desc\">\(htmlEscape(description))</div>") }
        if let text { buffer.append("<div class=\"card__text\">\(htmlEscape(text))</div>") }
        children.render(into: &buffer)
        if let footerMeta {
            buffer.append("<div class=\"card__footer\"><span class=\"card__meta\">\(htmlEscape(footerMeta))</span></div>")
        }
        buffer.append("</div>")
        if hasActions {
            buffer.append("<div class=\"card__actions\">")
            actions.render(into: &buffer)
            buffer.append("</div>")
        }
        buffer.endElement()
    }
}

// MARK: - WebUI Badge
/// a small status label attached to content — a count, a state or a category.
public struct WebUIBadge: View {    @available(*, unavailable, renamed: "Tone")
    public typealias Variant = Tone

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"badge--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "badge--neutral"
            case .primary: return "badge--primary"
            case .secondary: return "badge--secondary"
            case .info: return "badge--info"
            case .success: return "badge--success"
            case .warning: return "badge--warning"
            case .danger: return "badge--danger"
        }
    }

    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    public let text: String
    public let tone: Tone
    public let size: ControlSize
    public let dot: Bool

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "badge--sm"
            case .md: return "badge--md"
            case .lg: return "badge--lg"
            case .xl: return "badge--xl"
        }
    }
    @available(*, unavailable, message: "use tone: — Tone is the shared vocabulary")

    public init(
        _ text: String,
        variant: Tone,
        size: ControlSize = .md,
        dot: Bool = false
    ) {
        self.text = text
        self.tone = variant
        self.size = size
        self.dot = dot
    }


    public init(
        _ text: String,
        tone: Tone = .neutral,
        size: ControlSize = .md,
        dot: Bool = false
    ) {
        self.text = text
        self.tone = tone
        self.size = size
        self.dot = dot
    }

    public func render(into buffer: inout HTMLBuffer) {
        var classes = "badge \(Self.classFor(tone)) \(Self.classFor(size))"
        if dot { classes += " badge--dot" }

        Element(.span, [.class(ClassName(classes))]) {
            if dot {
                Element(.span, [.class("badge__dot")]) { EmptyView() }
                Text(" ")
            }
            Text(text)
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Alert
/// an inline message block for a state the reader should see, from info through danger, dismissible when the page wants it.
public struct WebUIAlert: View, Dismissible {    @available(*, unavailable, renamed: "Tone")
    public typealias Variant = Tone

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"alert--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "alert--neutral"
            case .primary: return "alert--primary"
            case .secondary: return "alert--secondary"
            case .info: return "alert--info"
            case .success: return "alert--success"
            case .warning: return "alert--warning"
            case .danger: return "alert--danger"
        }
    }

    /// Semantic default glyph for a variant (used when `icon` is not set).
    private static func defaultIcon(for tone: Tone) -> IconName {
        switch tone {
        case .info:    return .info
        case .success: return .checkCircle
        case .warning: return .alertTriangle
        case .danger:  return .xCircle
                case .neutral, .primary, .secondary: return .info
}
    }

    public let tone: Tone
    public let title: String?
    public let message: String
    public let dismissible: Bool
    /// Stable element id for the alert root. When set, the `ElementRef`
    /// handed to `.onDismiss` references it, so re-rendered fragments keep
    /// routing to the same handler.
    public let id: String?
    /// Icon to render. `nil` (the default) renders the variant's semantic
    /// glyph (info → `.info`, success → `.checkCircle`, warning →
    /// `.alertTriangle`, danger → `.xCircle`); pass a specific `IconName` to
    /// override.
    public let icon: IconName
    /// handler wired onto the close button; `nil` renders the static
    /// `data-dismiss` marker only.
    public var onDismiss: DismissHandler?
    @available(*, unavailable, message: "use tone: — Tone is the shared vocabulary")

    public init(
        variant: Tone,
        title: String? = nil,
        message: String,
        dismissible: Bool = false,
        icon: IconName? = nil,
        id: String? = nil
    ) {
        self.tone = variant
        self.title = title
        self.message = message
        self.dismissible = dismissible
        self.icon = icon ?? Self.defaultIcon(for: variant)
        self.id = id
        self.onDismiss = nil
    }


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

    public var dismissButtonClass: String { "alert__close" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    public func render(into buffer: inout HTMLBuffer) {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
        var attributeText = " class=\"alert \(Self.classFor(tone))\"" + AriaRole.alert.render()
        if let elementID = dismissal.elementID ?? id {
            attributeText += " id=\"\(htmlEscape(elementID))\""
        }
        if dismissible || onDismiss != nil { attributeText += " data-dismissible" }
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<div class=\"alert__icon fill-slot\">" + WebUIIcon(icon, size: .slot).markup.html + "</div>")
        buffer.append("<div class=\"alert__body\">")
        if let title {
            buffer.append("<div class=\"alert__title\">\(htmlEscape(title))</div>")
        }
        buffer.append("<div class=\"alert__message\">\(htmlEscape(message))</div>")
        buffer.append("</div>")
        if dismissible || onDismiss != nil {
            buffer.append(dismissal.buttonHTML)
        }
        buffer.endElement()
    }
}

// MARK: - Tab Item
/// one tab of a `WebUITabs`: the id it selects under and the label it shows.
public struct TabItem: Sendable {
    public let id: String
    public let label: String
    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

// MARK: - WebUI Tabs
/// a tab list with one active panel id and an optional selection handler.
public struct WebUITabs: View {
    public let tabs: [TabItem]
    public let activeTab: String
    public let id: String?
    /// tab-switch handler. receives `(me, tabID)` — `me` is the tablist root
    /// ref (the stable `id`), `tabID` the clicked tab's id. `nil` (default)
    /// renders the tabs statically with no routing attributes.
    public var onSelect: (@Sendable (ElementRef, String) async -> [FragmentUpdate])?

    public init(
        tabs: [TabItem],
        activeTab: String,
        id: String? = nil,
        onSelect: (@Sendable (ElementRef, String) async -> [FragmentUpdate])? = nil
    ) {
        self.tabs = tabs
        self.activeTab = activeTab
        self.id = id
        self.onSelect = onSelect
    }

    public func render(into buffer: inout HTMLBuffer) {
        let base = id
        let wired = onSelect != nil && base != nil
        let me = base.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-tabs")
        var html = "<nav class=\"tabs\""
        if let id { html += " id=\"\(htmlEscape(id))\"" }
        html += AriaRole.tablist.render() + ">"
        for tab in tabs {
            let active = tab.id == activeTab ? " tabs__tab--active" : ""
            var route = ""
            if wired, let onSelect, let base {
                let handler = onSelect
                let tabID = tab.id
                route = wiredControlAttributes(id: "\(base)-\(tabID)", handler: { _ in await handler(me, tabID) })
            }
            let idAttr = base.map { " id=\"\(htmlEscape($0))-\(htmlEscape(tab.id))\"" } ?? ""
            html += "<button class=\"tabs__tab\(active)\"\(Aria.attributes([.selected(tab.id == activeTab ? .yes : .no)], role: .tab)) data-tab=\"\(htmlEscape(tab.id))\"\(idAttr)\(route)>\(htmlEscape(tab.label))</button>"
        }
        html += "</nav>"
        buffer.append(html)
    }
}

public extension WebUITabs {
    /// attach a tab-switch handler (fluent form; same drill as the table's
    /// typed handlers).
    func onSelect(_ handler: @escaping @Sendable (ElementRef, String) async -> [FragmentUpdate]) -> Self {
        var copy = self
        copy.onSelect = handler
        return copy
    }
}

// MARK: - WebUI Avatar
/// a person or entity's identity mark: initials, an optional image, a size and an optional presence status.
public struct WebUIAvatar: View {
    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    public let initials: String
    public let size: ControlSize
    public let src: String?
    public let status: AvatarStatus?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "avatar--sm"
            case .md: return "avatar--md"
            case .lg: return "avatar--lg"
            case .xl: return "avatar--xl"
        }
    }

    public init(
        initials: String,
        size: ControlSize = .md,
        src: String? = nil,
        status: AvatarStatus? = nil
    ) {
        self.initials = initials
        self.size = size
        self.src = src
        self.status = status
    }

    public func render(into buffer: inout HTMLBuffer) {
        var attributes: [ElementAttribute] = [.class(ClassName("avatar \(Self.classFor(size))"))]
        if let status {
            attributes.append(.data(name: "status", value: status.rawValue))
        }
        Element(.div, attributes) {
            if let src {
                VoidElement(.img, [.class("avatar__img"), .src(src), .alt(initials)])
            } else {
                Element(.span, [.class("avatar__initials")]) { Text(initials) }
            }
            if status != nil {
                Element(.span, [.class("avatar__status")]) { EmptyView() }
            }
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Progress
/// a progress bar for work the page is doing, determinate or not.
public struct WebUIProgress: View {    @available(*, unavailable, renamed: "Tone")
    public typealias Variant = Tone

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"progress--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "progress--neutral"
            case .primary: return "progress--primary"
            case .secondary: return "progress--secondary"
            case .info: return "progress--info"
            case .success: return "progress--success"
            case .warning: return "progress--warning"
            case .danger: return "progress--danger"
        }
    }

    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    public let value: Double  // 0.0 to 1.0
    public let tone: Tone
    public let showLabel: Bool
    public let size: ControlSize

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "progress--sm"
            case .md: return "progress--md"
            case .lg: return "progress--lg"
            case .xl: return "progress--xl"
        }
    }
    @available(*, unavailable, message: "use tone: — Tone is the shared vocabulary")

    public init(
        value: Double,
        variant: Tone,
        showLabel: Bool = false,
        size: ControlSize = .md
    ) {
        self.value = min(max(value, 0), 1)
        self.tone = variant
        self.showLabel = showLabel
        self.size = size
    }


    public init(
        value: Double,
        tone: Tone = .primary,
        showLabel: Bool = false,
        size: ControlSize = .md
    ) {
        self.value = min(max(value, 0), 1)
        self.tone = tone
        self.showLabel = showLabel
        self.size = size
    }

    public func render(into buffer: inout HTMLBuffer) {
        let classes = "progress \(Self.classFor(tone)) \(Self.classFor(size))"

        let attributeText = " class=\"\(classes)\"" + Aria.attributes([.valuenow(Int(value * 100)), .valuemin(0), .valuemax(100)], role: .progressbar)
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<div class=\"progress__bar\" style=\"width: \(Int(value * 100))%\">")
        if showLabel {
            buffer.append("<span class=\"progress__label\">\(Int(value * 100))%</span>")
        }
        buffer.append("</div>")
        buffer.endElement()
    }
}

// MARK: - WebUI Skeleton
/// placeholder shapes shown while content loads, so the layout settles before the data does.
public struct WebUISkeleton: View {
    @available(*, unavailable, renamed: "SkeletonShape")
    public typealias Variant = SkeletonShape

    public let shape: SkeletonShape
    public let width: String?
    public let height: String?
    public let count: Int

    /// this component's own class for a shared shape. `custom` maps to the empty
    /// string, which is what its 1.x raw value was — so the emitted class keeps
    /// its trailing space ("skeleton ") exactly as before.
    private static func classFor(_ shape: SkeletonShape) -> String {
        switch shape {
            case .text: return "skeleton--text"
            case .title: return "skeleton--title"
            case .avatar: return "skeleton--avatar"
            case .card: return "skeleton--card"
            case .custom: return ""
        }
    }

    public init(
        shape: SkeletonShape = .text,
        width: String? = nil,
        height: String? = nil,
        count: Int = 1
    ) {
        self.shape = shape
        self.width = width
        self.height = height
        self.count = max(count, 1)
    }

    /// the 1.x initializer. `SkeletonShape` is the shared vocabulary, so the old
    /// spelling takes it directly rather than resolving the alias.
    @available(*, unavailable, message: "use shape: — SkeletonShape is the shared vocabulary")
    public init(
        variant: SkeletonShape,
        width: String? = nil,
        height: String? = nil,
        count: Int = 1
    ) {
        self.init(shape: variant, width: width, height: height, count: count)
    }

    public func render(into buffer: inout HTMLBuffer) {
        var result = ""
        for _ in 0..<count {
            var html = "<div class=\"skeleton \(Self.classFor(shape))\""
            if let width { html += " style=\"width:\(width)\"" }
            if let height { html += " style=\"height:\(height)\"" }
            html += Aria.hidden(.yes).render() + "></div>"
            result += html
        }
        buffer.append(result)
    }
}

// MARK: - WebUI Toast
/// a transient notification card, dismissible, for the outcome of an action.
public struct WebUIToast: View, Dismissible {    @available(*, unavailable, renamed: "Tone")
    public typealias Variant = Tone

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"toast--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "toast--neutral"
            case .primary: return "toast--primary"
            case .secondary: return "toast--secondary"
            case .info: return "toast--info"
            case .success: return "toast--success"
            case .warning: return "toast--warning"
            case .danger: return "toast--danger"
        }
    }

    public let tone: Tone
    public let message: String
    public let id: String?
    public let dismissible: Bool
    /// handler wired onto the close button; `nil` renders the static
    /// `data-dismiss` marker only.
    public var onDismiss: DismissHandler?
    @available(*, unavailable, message: "use tone: — Tone is the shared vocabulary")

    public init(
        variant: Tone,
        message: String,
        id: String? = nil,
        dismissible: Bool = true
    ) {
        self.tone = variant
        self.message = message
        self.id = id
        self.dismissible = dismissible
        self.onDismiss = nil
    }


    public init(
        tone: Tone = .info,
        message: String,
        id: String? = nil,
        dismissible: Bool = true
    ) {
        self.tone = tone
        self.message = message
        self.id = id
        self.dismissible = dismissible
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { "toast__close" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    public func render(into buffer: inout HTMLBuffer) {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
        var attributeText = " class=\"toast \(Self.classFor(tone))\"" + DismissStack().serializedAttribute + AriaRole.alert.render()
        if let elementID = dismissal.elementID ?? id {
            attributeText += " id=\"\(htmlEscape(elementID))\""
        }
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<span class=\"toast__icon\"></span>")
        buffer.append("<span class=\"toast__message\">\(htmlEscape(message))</span>")
        if dismissible || onDismiss != nil {
            buffer.append(dismissal.buttonHTML)
        }
        buffer.endElement()
    }
}

// MARK: - WebUI Modal
/// a dialog card with a title, a body, an optional footer and a dismiss handler; trapping and focus return belong to the engine.
public struct WebUIModal: View, Dismissible {
    public let title: String
    public let id: String?
    public let children: ViewNode
    public let footer: ViewNode
    /// whether the footer block has content. the footer wrapper exists only when
    /// it does — the `!footer.isEmpty` check, decided once at init.
    public let hasFooter: Bool
    /// handler wired onto the close button; `nil` renders the static
    /// `data-dismiss` marker only.
    public var onDismiss: DismissHandler?

    public init(
        title: String,
        id: String? = nil,
        @ElementBuilder content: () -> ViewNode,
        @ElementBuilder footer: () -> ViewNode
    ) {
        let builtFooter = footer()
        self.title = title
        self.id = id
        self.children = content()
        self.footer = builtFooter
        self.hasFooter = !builtFooter.isEmpty
        self.onDismiss = nil
    }

    /// no footer: the block yields nothing, so the wrapper is absent.
    public init(
        title: String,
        id: String? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.title = title
        self.id = id
        self.children = content()
        self.footer = .empty
        self.hasFooter = false
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { "modal__close" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    public func render(into buffer: inout HTMLBuffer) {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.close)
        var attributeText = " class=\"modal-overlay\""
        if let elementID = dismissal.elementID ?? id {
            attributeText += " id=\"\(htmlEscape(elementID))\""
        }
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<div class=\"modal\"" + Aria.attributes([.modal(.yes), .labelledby(htmlEscape(id ?? "") + "-title")], role: .dialog) + ">")
        buffer.append("<div class=\"modal__header\">")
        buffer.append("<h2 class=\"modal__title\" id=\"\(htmlEscape(id ?? ""))-title\">\(htmlEscape(title))</h2>")
        buffer.append(dismissal.buttonHTML)
        buffer.append("</div>")
        buffer.append("<div class=\"modal__body\">")
        children.render(into: &buffer)
        buffer.append("</div>")
        if hasFooter {
            buffer.append("<div class=\"modal__footer\">")
            footer.render(into: &buffer)
            buffer.append("</div>")
        }
        buffer.append("</div>")
        buffer.endElement()
    }
}

// MARK: - Typed interactive handlers

/// sort-header click: `(me, column)` — `me` is the table root (`ElementRef`),
/// `column` the clicked column index. the handler decides the next sort state.
public typealias TableSortHandler = @Sendable (ElementRef, Int) async -> [FragmentUpdate]

/// select-all checkbox click: `(me)` — handler decides the new selection set.
public typealias TableSelectAllHandler = @Sendable (ElementRef) async -> [FragmentUpdate]

/// per-row select checkbox click: `(me, rowID)`.
public typealias TableSelectRowHandler = @Sendable (ElementRef, String) async -> [FragmentUpdate]

/// expand/collapse button click: `(me, rowID)`.
public typealias TableExpandHandler = @Sendable (ElementRef, String) async -> [FragmentUpdate]

// MARK: - WebUI Table
/// a data table with typed column alignment, an optional empty state and the per-row controls a routed page needs.
public struct WebUITable: View {
    /// Per-column cell alignment. `.trailing` maps to the `.num` class
    /// (right-aligned + tabular numerals, the numeric-column convention).
    public enum Alignment: Sendable {
        case leading
        case center
        case trailing
    }

    /// Compact empty state rendered inside the table body when `rows` is
    /// empty. Distinct from the standalone `WebUIEmptyState` card: it sits in
    /// a colspan row so the table frame stays visible with no data.
    public struct EmptyState: Sendable {
        public let icon: IconName
        public let title: String
        public let message: String

        public init(icon: IconName = .inbox, title: String, message: String) {
            self.icon = icon
            self.title = title
            self.message = message
        }
    }

    public let headers: [String]
    /// // erased: rows are runtime-heterogeneous data — an array of rows, each an
    /// array of mixed cell views built from a data model. no builder block
    /// describes that shape. N19 site.
    public let rows: [[any View]]
    public let striped: Bool
    public let hoverable: Bool
    public let compact: Bool
    public let responsive: Bool
    public let wrapped: Bool
    public let alignments: [Alignment]
    /// // erased: paired with `rows` — the footer is a plain array the caller
    /// assembles beside its rows, and `nil` (absent) is distinct from `[]`.
    /// N19 site.
    public let footer: [any View]?
    public let emptyState: EmptyState?

    /// Sort direction for the active column.
    public enum SortDirection: String, Sendable {
        case ascending
        case descending
    }

    /// Stable element id for the outermost rendered element (the `.table-wrap`
    /// div when `wrapped`, otherwise the `<table>` tag). Interactive tables
    /// re-emit themselves as `FragmentUpdate(id:)` patches and register typed
    /// handlers (`onSort`/`onSelectAll`/`onSelect`/`onToggleExpand`) under
    /// stable control ids derived from this value (`{id}-sort-{col}`,
    /// `{id}-select-all`, `{id}-select-{rowId}`, `{id}-expand-{rowId}`).
    public let id: String?
    /// Column indices that may be clicked to sort (emit `.sort` affordance).
    public let sortableColumns: Set<Int>
    /// columns removed from the render entirely, by index into `headers`. the
    /// host owns this set (it is a view of the host's state), which is how the
    /// table stays server-rendered: a visibility toggle mutates host state and
    /// re-renders, rather than hiding cells in the client.
    public let hiddenColumns: Set<Int>
    /// The active sort (column + direction), rendered with `aria-sort`.
    public let sort: (column: Int, direction: SortDirection)?
    /// Render a select-all + per-row selection control (server is source of
    /// truth; `selectedRows` must be re-passed on each re-render).
    public let selectable: Bool
    /// Row identifiers, parallel to `rows`; required when `selectable` or
    /// `rowDetails` is used.
    public let rowIds: [String]
    /// Currently selected row ids (renders `tr--selected`).
    public let selectedRows: Set<String>
    /// Currently expanded row ids (renders the detail row, rotates the icon).
    public let expandedRows: Set<String>
    /// Per-row expanded detail content, keyed by row id.
    public let rowDetails: [String: any View]?

    /// sorted-column click; `nil` renders sort headers statically (no routing).
    public var onSort: TableSortHandler?
    /// select-all click; `nil` renders the checkbox statically.
    public var onSelectAll: TableSelectAllHandler?
    /// per-row select click; `nil` renders row checkboxes statically.
    public var onSelect: TableSelectRowHandler?
    /// expand/collapse click; `nil` renders expand buttons statically.
    public var onToggleExpand: TableExpandHandler?
    private static let log = Logger(label: "webui.table")

    public init(
        headers: [String],
        rows: [[any View]],          // erased: runtime-heterogeneous rows (see `rows`)
        striped: Bool = true,
        hoverable: Bool = true,
        compact: Bool = false,
        responsive: Bool = false,
        wrapped: Bool = false,
        alignments: [Alignment] = [],
        footer: [any View]? = nil,   // erased: paired with `rows` (see `footer`)
        emptyState: EmptyState? = nil,
        id: String? = nil,
        sortableColumns: Set<Int> = [],
        hiddenColumns: Set<Int> = [],
        sort: (column: Int, direction: SortDirection)? = nil,
        selectable: Bool = false,
        rowIds: [String] = [],
        selectedRows: Set<String> = [],
        expandedRows: Set<String> = [],
        rowDetails: [String: any View]? = nil
    ) {
        self.headers = headers
        self.rows = rows
        self.striped = striped
        self.hoverable = hoverable
        self.compact = compact
        self.responsive = responsive
        self.wrapped = wrapped
        self.alignments = alignments
        self.footer = footer
        self.emptyState = emptyState
        self.id = id
        self.sortableColumns = sortableColumns
        self.hiddenColumns = hiddenColumns
        self.sort = sort
        self.selectable = selectable
        self.rowIds = rowIds
        self.selectedRows = selectedRows
        self.expandedRows = expandedRows
        self.rowDetails = rowDetails
        self.onSort = nil
        self.onSelectAll = nil
        self.onSelect = nil
        self.onToggleExpand = nil
    }

    public func render(into buffer: inout HTMLBuffer) {
        var classes = "table"
        if striped { classes += " table--striped" }
        if hoverable { classes += " table--hoverable" }
        if compact { classes += " table--compact" }
        if responsive { classes += " table--responsive" }

        // interactive geometry
        let base = id ?? "webui-table"
        let hasSelect = selectable && !rows.isEmpty && rowIds.count == rows.count
        let hasExpand = !(rowDetails?.isEmpty ?? true) && !rows.isEmpty
        let visibleColumnCount = headers.indices.filter { !hiddenColumns.contains($0) }.count
        let totalColumns = visibleColumnCount + (hasSelect ? 1 : 0) + (hasExpand ? 1 : 0)

        let interactiveWanted = onSort != nil || onSelectAll != nil || onSelect != nil || onToggleExpand != nil
        if interactiveWanted, id == nil {
            Self.log.warning("WebUITable: typed handlers require a stable `id:` for routing; rendering controls statically.")
        }
        // `me` is the ref the typed handlers receive; the table root carries
        // the caller's stable `id`, so `me.update(...)` patches the table in
        // place and re-emitted fragments carry identical routing ids.
        let me = ElementRef.stable(base)
        let wired = interactiveWanted && id != nil

        let sortArrow = "<svg class=\"sort__arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"" + Aria.hidden(.yes).render() + "><path d=\"M2 6.5L5 3.5l3 3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
        let expandIcon = "<svg class=\"table__expand-icon\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"" + Aria.hidden(.yes).render() + "><path d=\"M3.5 2.5L6.5 5l-3 2.5\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"

        func alignmentClass(_ index: Int) -> String? {
            guard index < alignments.count else { return nil }
            switch alignments[index] {
            case .leading: return nil
            case .center: return "align-center"
            case .trailing: return "num"
            }
        }

        var tableOpen = "<table"
        if let id { tableOpen += " id=\"\(htmlEscape(id))\"" }
        tableOpen += " class=\"\(classes)\">"

        var html = tableOpen
        if !headers.isEmpty {
            html += "<thead><tr>"
            if hasSelect {
                let state: String
                if selectedRows.count == rowIds.count { state = "true" }
                else if selectedRows.isEmpty { state = "false" }
                else { state = "mixed" }
                var selectAllHandler: EventHandler? = nil
                if let onSelectAll {
                    let h: TableSelectAllHandler = onSelectAll
                    selectAllHandler = { event in await h(me) }
                }
                let selectAllAttrs = wired
                    ? wiredControlAttributes(id: "\(base)-select-all", handler: selectAllHandler)
                    : ""
                html += "<th class=\"table__select-col align-center\" scope=\"col\"><span class=\"table__select\" id=\"\(htmlEscape(base))-select-all\"" + Aria.attributes([.checked(AriaChecked(rawValue: state) ?? .no), .label(RenderContext.currentStrings.selectAllRows)], role: .checkbox) + " tabindex=\"0\"\(selectAllAttrs)></span></th>"
            }
            if hasExpand {
                html += "<th class=\"table__expand-col\"" + Aria.hidden(.yes).render() + "></th>"
            }
            for (i, h) in headers.enumerated() where !hiddenColumns.contains(i) {
                let align = alignmentClass(i)
                let sortPrefix = (align.map { "\($0) " } ?? "") + "sort-cell"
                var sortHandler: EventHandler? = nil
                if let onSort {
                    let h: TableSortHandler = onSort
                    sortHandler = { event in await h(me, i) }
                }
                let sortAttrs = wired
                    ? wiredControlAttributes(id: "\(base)-sort-\(i)", handler: sortHandler)
                    : ""
                if let sort, sort.column == i {
                    let aria = sort.direction == .ascending ? "ascending" : "descending"
                    let desc = sort.direction == .descending ? " sort--desc" : ""
                    html += "<th class=\"\(sortPrefix)\"" + Aria.sort(AriaSort(rawValue: aria) ?? .none).render() + ">"
                    html += "<span class=\"sort sort--active\(desc)\" id=\"\(htmlEscape(base))-sort-\(i)\"\(sortAttrs)>\(htmlEscape(h))\(sortArrow)</span>"
                    html += "</th>"
                } else if sortableColumns.contains(i) {
                    html += "<th class=\"\(sortPrefix)\">"
                    html += "<span class=\"sort\" id=\"\(htmlEscape(base))-sort-\(i)\"\(sortAttrs)>\(htmlEscape(h))\(sortArrow)</span>"
                    html += "</th>"
                } else if let a = align {
                    html += "<th class=\"\(a)\">\(htmlEscape(h))</th>"
                } else {
                    html += "<th>\(htmlEscape(h))</th>"
                }
            }
            html += "</tr></thead>"
        }
        html += "<tbody>"
        if rows.isEmpty, let empty = emptyState {
            let colspan = totalColumns > 0 ? totalColumns : 1
            html += "<tr><td colspan=\"\(colspan)\" class=\"table__empty\">"
            html += "<div class=\"table__empty-icon fill-slot\">" + WebUIIcon(empty.icon, size: .slot).markup.html + "</div>"
            html += "<div class=\"table__empty-title\">\(htmlEscape(empty.title))</div>"
            if !empty.message.isEmpty {
                html += "<div class=\"table__empty-message\">\(htmlEscape(empty.message))</div>"
            }
            html += "</td></tr>"
        } else {
            for (rowIndex, row) in rows.enumerated() {
                let rowId = rowIndex < rowIds.count ? rowIds[rowIndex] : "row-\(rowIndex)"
                let selected = selectedRows.contains(rowId)
                let expanded = expandedRows.contains(rowId)
                let trClass = [
                    selected ? "tr--selected" : nil,
                    expanded ? "tr--expanded" : nil,
                ].compactMap { $0 }.joined(separator: " ")
                let trAttrs = trClass.isEmpty ? "" : " class=\"\(trClass)\""
                html += "<tr\(trAttrs)>"
                if hasSelect {
                    var selectHandler: EventHandler? = nil
                    if let onSelect {
                        let h: TableSelectRowHandler = onSelect
                        selectHandler = { event in await h(me, rowId) }
                    }
                    let selectAttrs = wired
                        ? wiredControlAttributes(id: "\(base)-select-\(rowId)", handler: selectHandler)
                        : ""
                    html += "<td class=\"table__select-col align-center\"><span class=\"table__select\" id=\"\(htmlEscape(base))-select-\(htmlEscape(rowId))\"" + Aria.attributes([.checked(selected ? .yes : .no), .label(RenderContext.currentStrings.selectRow(rowId))], role: .checkbox) + " tabindex=\"0\"\(selectAttrs)></span></td>"
                }
                if hasExpand {
                    let canExpand = rowDetails?[rowId] != nil
                    var expandHandler: EventHandler? = nil
                    if let onToggleExpand {
                        let h: TableExpandHandler = onToggleExpand
                        expandHandler = { event in await h(me, rowId) }
                    }
                    let expandAttrs = wired
                        ? wiredControlAttributes(id: "\(base)-expand-\(rowId)", handler: expandHandler)
                        : ""
                    if canExpand {
                        html += "<td class=\"table__expand-col\"><button type=\"button\" class=\"table__expand-btn\" id=\"\(htmlEscape(base))-expand-\(htmlEscape(rowId))\"" + Aria.attributes([.expanded(expanded ? .yes : .no), .label(RenderContext.currentStrings.expandRow(rowId))]) + "\(expandAttrs)>\(expandIcon)</button></td>"
                    } else {
                        html += "<td class=\"table__expand-col\"><button type=\"button\" class=\"table__expand-btn\" id=\"\(htmlEscape(base))-expand-\(htmlEscape(rowId))\"" + Aria.disabled(true).render() + " disabled" + Aria.label(RenderContext.currentStrings.expandRow(rowId)).render() + "\(expandAttrs)>\(expandIcon)</button></td>"
                    }
                }
                for (i, cell) in row.enumerated() where !hiddenColumns.contains(i) {
                    var attrs = ""
                    if responsive, i < headers.count {
                        attrs += "data-label=\"\(htmlEscape(headers[i]))\""
                    }
                    if let a = alignmentClass(i) {
                        if attrs.isEmpty {
                            attrs += "class=\"\(a)\""
                        } else {
                            attrs += " class=\"\(a)\""
                        }
                    }
                    let tdAttrs = attrs.isEmpty ? "" : " " + attrs
                    html += "<td\(tdAttrs)>\(cell.markup.html)</td>"
                }
                html += "</tr>"
                if hasExpand, expanded, let detail = rowDetails?[rowId] {
                    html += "<tr class=\"table__detail-row\"><td colspan=\"\(totalColumns)\"><div class=\"table__detail\">\(detail.markup.html)</div></td></tr>"
                }
            }
        }
        html += "</tbody>"
        if let footer {
            html += "<tfoot><tr>"
            for (i, cell) in footer.enumerated() {
                if let a = alignmentClass(i) {
                    html += "<td class=\"\(a)\">\(cell.markup.html)</td>"
                } else {
                    html += "<td>\(cell.markup.html)</td>"
                }
            }
            html += "</tr></tfoot>"
        }
        html += "</table>"
        if wrapped {
            html = "<div class=\"table-wrap\">" + html + "</div>"
        }
        buffer.append(html)
    }
}

// MARK: - WebUITable typed handlers

public extension WebUITable {
    /// attach a sorted-column click handler. `me` references the table root
    /// element; the receiver decides the next sort state.
    func onSort(_ handler: @escaping TableSortHandler) -> Self {
        var copy = self
        copy.onSort = handler
        return copy
    }

    /// attach a select-all click handler. `me` references the table root.
    func onSelectAll(_ handler: @escaping TableSelectAllHandler) -> Self {
        var copy = self
        copy.onSelectAll = handler
        return copy
    }

    /// attach a per-row select handler; receives the clicked row id.
    func onSelect(_ handler: @escaping TableSelectRowHandler) -> Self {
        var copy = self
        copy.onSelect = handler
        return copy
    }

    /// attach an expand/collapse handler; receives the toggled row id.
    func onToggleExpand(_ handler: @escaping TableExpandHandler) -> Self {
        var copy = self
        copy.onToggleExpand = handler
        return copy
    }
}

// MARK: - WebUI Chip
/// a compact token for a filter, a tag or a selection, dismissible when the page wants it gone.
public struct WebUIChip: View, Dismissible {    @available(*, unavailable, renamed: "Tone")
    public typealias Variant = Tone

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"chip--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        switch tone {
            case .neutral: return "chip--neutral"
            case .primary: return "chip--primary"
            case .secondary: return "chip--secondary"
            case .info: return "chip--info"
            case .success: return "chip--success"
            case .warning: return "chip--warning"
            case .danger: return "chip--danger"
        }
    }

    public let text: String
    public let tone: Tone
    public let removable: Bool
    public let id: String?
    /// handler wired onto the remove button; `nil` renders the static
    /// `data-remove` marker only.
    public var onDismiss: DismissHandler?
    @available(*, unavailable, message: "use tone: — Tone is the shared vocabulary")

    public init(
        _ text: String,
        variant: Tone,
        removable: Bool = false,
        id: String? = nil
    ) {
        self.text = text
        self.tone = variant
        self.removable = removable
        self.id = id
        self.onDismiss = nil
    }


    public init(
        _ text: String,
        tone: Tone = .neutral,
        removable: Bool = false,
        id: String? = nil
    ) {
        self.text = text
        self.tone = tone
        self.removable = removable
        self.id = id
        self.onDismiss = nil
    }

    public var dismissButtonClass: String { "chip__remove" }
    public var dismissMarker: String { "data-remove" }
    public var dismissRootIdentifier: String? { id }

    public func render(into buffer: inout HTMLBuffer) {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.remove)
        var attributes: [ElementAttribute] = [.class(ClassName("chip \(Self.classFor(tone))"))]
        if let elementID = dismissal.elementID ?? id {
            attributes.append(.id(elementID))
        }
        Element(.span, attributes) {
            Element(.span, [.class("chip__label")]) { Text(text) }
            if removable || onDismiss != nil {
                TrustedMarkup(dismissal.buttonHTML, from: .other("dismissal"))
            }
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Empty State
/// the placeholder a page shows when a collection holds nothing: icon, title, message and one optional action.
public struct WebUIEmptyState: View {
    public let icon: IconName
    public let title: String
    public let message: String
    public let action: (label: String, id: String)?

    public init(
        icon: IconName = .inbox,
        title: String,
        message: String,
        action: (String, String)? = nil
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.action = action
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attributeText = " class=\"empty-state\""
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<div class=\"empty-state__icon fill-slot\">" + WebUIIcon(icon, size: .slot).markup.html + "</div>")
        buffer.append("<h3 class=\"empty-state__title\">\(htmlEscape(title))</h3>")
        buffer.append("<p class=\"empty-state__message\">\(htmlEscape(message))</p>")
        if let (label, actionId) = action {
            buffer.append("<button class=\"button button--primary\" id=\"\(htmlEscape(actionId))\">\(htmlEscape(label))</button>")
        }
        buffer.endElement()
    }
}

// MARK: - WebUI Spinner
/// a rotating busy indicator for a wait with no determinate progress.
public struct WebUISpinner: View {
    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    public let size: ControlSize
    public let label: String?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "spinner--sm"
            case .md: return "spinner--md"
            case .lg: return "spinner--lg"
            case .xl: return "spinner--xl"
        }
    }

    public init(size: ControlSize = .md, label: String? = nil) {
        self.size = size
        self.label = label
    }

    public func render(into buffer: inout HTMLBuffer) {
        Element(
            .div,
            [.class(ClassName("spinner \(Self.classFor(size))")), .role(.status)]
                + (label.map { [.aria([.label($0)])] } ?? [])
        ) {
            Element(.div, [.class("spinner__ring")]) { EmptyView() }
            if let label {
                Element(.span, [.class("spinner__label")]) { Text(label) }
            }
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Tooltip
/// a short label revealed around the content it describes.
public struct WebUITooltip: View {
    public enum Position: String, Sendable {
        case top    = "tooltip--top"
        case bottom = "tooltip--bottom"
        case left   = "tooltip--left"
        case right  = "tooltip--right"
    }

    public let text: String
    public let position: Position
    public let children: ViewNode

    public init(
    _ text: String,
        position: Position = .top,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.text = text
        self.position = position
        self.children = content()
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attributeText = " class=\"tooltip-container\""
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        children.render(into: &buffer)
        buffer.append("<div class=\"tooltip \(position.rawValue)\"" + AriaRole.tooltip.render() + ">")
        buffer.append("<span class=\"tooltip__arrow\"></span>")
        buffer.append("<span class=\"tooltip__text\">\(htmlEscape(text))</span>")
        buffer.append("</div>")
        buffer.endElement()
    }
}

// MARK: - WebUI Stat
/// KPI / metric card: a label, a large tabular value, an optional
/// trend (direction + magnitude) and compare note, and an optional
/// sparkline. Renders the canonical `.stat` block.
public struct WebUIStat: View {
    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    @available(*, unavailable, renamed: "WebUIDesignSystemCore.Trend")
    public typealias Trend = WebUIDesignSystemCore.Trend

    public let label: String
    public let value: String
    public let size: ControlSize
    /// Trend magnitude text, e.g. "+4.2%" — renders with the up/down
    /// arrow when `trendDirection` is set.
    public let trend: String?
    public let trendDirection: WebUIDesignSystemCore.Trend?
    /// Small muted note beside the trend, e.g. "vs last week".
    public let compare: String?
    /// Normalized sparkline data points (any indexed series).
    public let spark: [Double]?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "stat stat--sm"
            case .md: return "stat"
            case .lg: return "stat stat--lg"
            case .xl: return "stat stat--xl"
        }
    }

    public init(
        label: String,
        value: String,
        size: ControlSize = .md,
        trend: String? = nil,
        trendDirection: WebUIDesignSystemCore.Trend? = nil,
        compare: String? = nil,
        spark: [Double]? = nil
    ) {
        self.label = label
        self.value = value
        self.size = size
        self.trend = trend
        self.trendDirection = trendDirection
        self.compare = compare
        self.spark = spark
    }

    public func render(into buffer: inout HTMLBuffer) {
        // the trend arrow is a raw svg fragment; the builder body carries only
        // views, so the path and class are decided before the element tree.
        // the shared Trend offers `flat`, which `WebUIStat` never did: it
        // forwards the component's own class pattern and a neutral rule glyph.
        let trendArrow: (svg: String, className: String)?
        if let trendDirection {
            let path: String
            let className: String
            switch trendDirection {
                case .up: path = "M2 6.5L5 3.5l3 3"; className = "stat__trend--up"
                case .down: path = "M2 3.5L5 6.5l3-3"; className = "stat__trend--down"
                case .flat: path = "M2 5h6"; className = "stat__trend--flat"
            }
            let svg = "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"" + Aria.hidden(.yes).render() + "><path d=\"\(path)\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
            trendArrow = (svg, className)
        } else {
            trendArrow = nil
        }

        Element(.div, [.class(ClassName(Self.classFor(size)))]) {
            Element(.span, [.class("stat__label")]) { Text(label) }
            Element(.span, [.class("stat__value")]) { Text(value) }
            if let trend, let trendArrow {
                Element(.span, [.class("stat__row")]) {
                    Element(.span, [.class(ClassName("stat__trend \(trendArrow.className)"))]) {
                        TrustedMarkup(trendArrow.svg, from: .icon)
                        Text(trend)
                    }
                    if let compare {
                        Element(.span, [.class("stat__compare")]) { Text(compare) }
                    }
                }
            } else if let compare {
                Element(.span, [.class("stat__compare")]) { Text(compare) }
            }
            if let spark, spark.count >= 2 {
                Element(.span, [.class("stat__spark")]) {
                    TrustedMarkup(sparklineSVG(spark), from: .icon)
                }
            }
        }.render(into: &buffer)
    }

    /// A 100×32 viewBox sparkline: the series as a polyline, with a soft
    /// area fill beneath (CSS carries the token colors).
    private func sparklineSVG(_ points: [Double]) -> String {
        let (minV, maxV) = (points.min() ?? 0, points.max() ?? 1)
        let span = maxV - minV
        let h = 32.0
        let step = 100.0 / Double(points.count - 1)
        let coords = points.enumerated().map { (i, v) -> String in
            let x = Double(i) * step
            let y = span == 0 ? h / 2 : h - ((v - minV) / span) * h
            return webuiFixedPoint(x, places: 1) + "," + webuiFixedPoint(y, places: 1)
        }
        let line = coords.joined(separator: " ")
        let area = "\(coords.first ?? "0,16") \(line) 100,32 0,32"
        return "<svg viewBox=\"0 0 100 32\" preserveAspectRatio=\"none\"" + Aria.hidden(.yes).render() + ">"
            + "<polygon class=\"stat__spark-area\" points=\"\(area)\"/>"
            + "<polyline class=\"stat__spark-line\" points=\"\(line)\"/></svg>"
    }
}

// MARK: - WebUI Pagination
/// Page navigation with prev/next controls, a windowed page-number list
/// (first, last, and a ±1 window around the current page, gaps
/// ellipsized), and an optional rows-per-page meta control.
/// Renders `.pagination`.
public struct WebUIPagination: View {
    public let page: Int
    public let pages: Int
    /// Stable id prefix for interactive use: `{id}-prev`, `{id}-next`,
    /// `{id}-page-{n}`, `{id}-rows`. Omit for a purely display pagination.
    public let id: String?
    /// Rows-per-page meta: current size + allowed sizes.
    public let rowsPerPage: Int?
    public let rowsPerPageOptions: [Int]
    /// page-change click (prev/next/number); `nil` renders the controls
    /// statically. receives `(me, targetPage)`.
    public var onPageChange: (@Sendable (ElementRef, Int) async -> [FragmentUpdate])?
    /// rows-per-page select change (`.change` event); receives `(me, newSize)`.
    public var onRowsPerPageChange: (@Sendable (ElementRef, Int) async -> [FragmentUpdate])?
    private static let log = Logger(label: "webui.pagination")

    public init(
        page: Int,
        pages: Int,
        id: String? = nil,
        rowsPerPage: Int? = nil,
        rowsPerPageOptions: [Int] = [10, 25, 50, 100]
    ) {
        self.page = page
        self.pages = pages
        self.id = id
        self.rowsPerPage = rowsPerPage
        self.rowsPerPageOptions = rowsPerPageOptions
        self.onPageChange = nil
        self.onRowsPerPageChange = nil
    }

    public func render(into buffer: inout HTMLBuffer) {
        let page = max(1, page)
        let pages = max(1, pages)
        let base = id.map { htmlEscape($0) }
        func pid(_ s: String) -> String? { base.map { "\($0)-\(s)" } }

        let interactiveWanted = onPageChange != nil || onRowsPerPageChange != nil
        if interactiveWanted, id == nil {
            Self.log.warning("WebUIPagination: typed handlers require a stable `id:` for routing; rendering controls statically.")
        }
        let wired = interactiveWanted && id != nil
        let me = id.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-pagination")

        let attributeText = " class=\"pagination\"" + Aria.label(RenderContext.currentStrings.pagination).render()
        buffer.beginElement("nav", attributeText)
        buffer.endOpenTag()
        let prevIdAttr = pid("prev").map { " id=\"\($0)\"" } ?? ""
        let prevDisabled = page <= 1 ? " disabled" : ""
        var prevHandler: EventHandler? = nil
        if wired, let onPageChange {
            let h: @Sendable (ElementRef, Int) async -> [FragmentUpdate] = onPageChange
            prevHandler = { event in await h(me, max(1, page - 1)) }
        }
        let prevRoute = wired
            ? wiredControlAttributes(id: base.map { "\($0)-prev" } ?? "", handler: prevHandler)
            : ""
        buffer.append("<button class=\"pagination__btn\"\(prevIdAttr) type=\"button\"" + Aria.label(RenderContext.currentStrings.previousPage).render() + "\(prevDisabled)\(prevRoute)>&#8249;</button>")
        for item in pageWindow(page: page, pages: pages) {
            switch item {
            case .ellipsis:
                buffer.append("<span class=\"pagination__ellipsis\">…</span>")
            case .number(let n):
                let isActive = n == page
                let cls = isActive ? "pagination__btn pagination__btn--active" : "pagination__btn"
                let idAttr = pid("page-\(n)").map { " id=\"\($0)\"" } ?? ""
                let current = isActive ? Aria.current(.page).render() : ""
                var pageHandler: EventHandler? = nil
                if wired, let onPageChange {
                    let h: @Sendable (ElementRef, Int) async -> [FragmentUpdate] = onPageChange
                    pageHandler = { event in await h(me, n) }
                }
                let pageRoute = wired
                    ? wiredControlAttributes(id: base.map { "\($0)-page-\(n)" } ?? "", handler: pageHandler)
                    : ""
                buffer.append("<button class=\"\(cls)\"\(idAttr) type=\"button\"\(current)\(pageRoute)>\(n)</button>")
            }
        }
        let nextIdAttr = pid("next").map { " id=\"\($0)\"" } ?? ""
        let nextDisabled = page >= pages ? " disabled" : ""
        var nextHandler: EventHandler? = nil
        if wired, let onPageChange {
            let h: @Sendable (ElementRef, Int) async -> [FragmentUpdate] = onPageChange
            nextHandler = { event in await h(me, min(pages, page + 1)) }
        }
        let nextRoute = wired
            ? wiredControlAttributes(id: base.map { "\($0)-next" } ?? "", handler: nextHandler)
            : ""
        buffer.append("<button class=\"pagination__btn\"\(nextIdAttr) type=\"button\"" + Aria.label(RenderContext.currentStrings.nextPage).render() + "\(nextDisabled)\(nextRoute)>&#8250;</button>")
        if let rowsPerPage {
            let rowsIdAttr = pid("rows").map { " id=\"\($0)\"" } ?? ""
            var rowsHandler: EventHandler? = nil
            if wired, let onRowsPerPageChange {
                let h: @Sendable (ElementRef, Int) async -> [FragmentUpdate] = onRowsPerPageChange
                rowsHandler = { event in
                    let raw = event.value ?? ""
                    let size = Int(raw) ?? rowsPerPage
                    return await h(me, size)
                }
            }
            let rowsRoute = wired
                ? wiredControlAttributes(
                    id: base.map { "\($0)-rows" } ?? "",
                    event: .change,
                    handler: rowsHandler
                )
                : ""
            // the rows-per-page select is a form control: name it with an
            // explicit `for` when the control carries an id, or wrap the
            // control when it does not — either way the association is real.
            let rowsName: String
            let rowsNameClose: String
            if let rowsID = pid("rows") {
                rowsName = "<label for=\"\(htmlEscape(rowsID))\">\(RenderContext.currentStrings.rowsPerPage)</label>"
                rowsNameClose = ""
            } else {
                rowsName = "<label>\(RenderContext.currentStrings.rowsPerPage)"
                rowsNameClose = "</label>"
            }
            buffer.append("<span class=\"pagination__meta\">\(rowsName)<select class=\"select\"\(rowsIdAttr)\(rowsRoute)>")
            for opt in rowsPerPageOptions {
                let selected = opt == rowsPerPage ? " selected" : ""
                buffer.append("<option value=\"\(opt)\"\(selected)>\(opt)</option>")
            }
            buffer.append("</select>\(rowsNameClose)</span>")
        }
        buffer.endElement()
    }

    private enum Item {
        case number(Int)
        case ellipsis
    }

    /// 1 … 4 5 6 … 12 style windowing: first + last always, ±1 around the
    /// current page, gaps collapsed to a single ellipsis.
    private func pageWindow(page: Int, pages: Int) -> [Item] {
        if pages <= 7 { return (1...pages).map { .number($0) } }
        var shown: Set<Int> = [1, 2, pages - 1, pages]
        for n in max(1, page - 1)...min(pages, page + 1) { shown.insert(n) }
        var items: [Item] = []
        var prev = 0
        for n in shown.sorted() {
            if n - prev > 1 { items.append(.ellipsis) }
            items.append(.number(n))
            prev = n
        }
        return items
    }
}

// MARK: - WebUIPagination typed handlers

public extension WebUIPagination {
    /// attach a page-change handler. `me` references the pagination root;
    /// the receiver decides the next page.
    func onPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async -> [FragmentUpdate]) -> Self {
        var copy = self
        copy.onPageChange = handler
        return copy
    }

    /// attach a rows-per-page change handler; receives the new size.
    func onRowsPerPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async -> [FragmentUpdate]) -> Self {
        var copy = self
        copy.onRowsPerPageChange = handler
        return copy
    }
}

// MARK: - WebUI Timeline
/// A vertical (or horizontal) event timeline with status dots. Each event
/// can be plain, completed (filled dot + check), current (pulsing dot), or
/// error (danger dot). Renders `.timeline`.
public struct WebUITimeline: View {
    @available(*, unavailable, renamed: "Axis")
    public typealias Orientation = Axis

    @available(*, unavailable, renamed: "StepStatus")
    public typealias Status = StepStatus

    public struct Event: Sendable {
        public let time: String
        public let title: String
        public let desc: String?
        public let status: StepStatus

        public init(time: String, title: String, desc: String? = nil, status: StepStatus = .pending) {
            self.time = time
            self.title = title
            self.desc = desc
            self.status = status
        }
    }

    public let events: [Event]
    public let orientation: Axis

    /// this component's own class for a shared orientation — same two bytes.
    private static func classFor(_ orientation: Axis) -> String {
        switch orientation {
            case .vertical: return "timeline"
            case .horizontal: return "timeline timeline--horizontal"
        }
    }

    /// this component's own class for a shared step status — `pending` is the bare
    /// base the 1.x `plain` case rendered; `done` forwards the pattern.
    private static func classFor(_ status: StepStatus) -> String {
        switch status {
            case .pending: return ""
            case .current: return "timeline__event--current"
            case .completed: return "timeline__event--completed"
            case .done: return "timeline__event--done"
            case .error: return "timeline__event--error"
        }
    }

    public init(events: [Event], orientation: Axis = .vertical) {
        self.events = events
        self.orientation = orientation
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attributeText = " class=\"\(Self.classFor(orientation))\""
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        for event in events {
            let statusClass = Self.classFor(event.status)
            let statusCls = statusClass.isEmpty ? "" : " \(statusClass)"
            buffer.append("<div class=\"timeline__event\(statusCls)\"><span class=\"timeline__dot\"></span>")
            buffer.append("<span class=\"timeline__time\">\(htmlEscape(event.time))</span>")
            buffer.append("<div class=\"timeline__title\">\(htmlEscape(event.title))</div>")
            if let desc = event.desc {
                buffer.append("<div class=\"timeline__desc\">\(htmlEscape(desc))</div>")
            }
            buffer.append("</div>")
        }
        buffer.endElement()
    }
}

// MARK: - WebUI Tree
/// A recursive node tree with rotating carets, leaf indicators, icons,
/// and row selection. Open/closed state and selection are rendered from
/// the passed-in state (server-driven, like the interactive table); row
/// elements carry stable `id`s when a base `id` is provided.
/// Renders `.tree`.
public struct WebUITree: View {
    public struct Node: Sendable {
        public let id: String
        public let label: String
        public let icon: IconName?
        public let children: [Node]?

        public init(id: String, label: String, icon: IconName? = nil, children: [Node]? = nil) {
            self.id = id
            self.label = label
            self.icon = icon
            self.children = children
        }
    }

    public let nodes: [Node]
    public let id: String?
    public let expanded: Set<String>
    public let selected: String?
    public let onToggle: EventHandler?

    public init(nodes: [Node], id: String? = nil, expanded: Set<String> = [], selected: String? = nil, onToggle: EventHandler? = nil) {
        self.nodes = nodes
        self.id = id
        self.expanded = expanded
        self.selected = selected
        self.onToggle = onToggle
    }

    public func render(into buffer: inout HTMLBuffer) {
        let interactive = onToggle != nil && id != nil
        var html = interactive
            ? "<div class=\"tree tree--interactive\"" + AriaRole.tree.render()
            : "<div class=\"tree\"" + AriaRole.tree.render()
        if let id = id {
            html += " id=\"" + htmlEscape(id) + "\""
        }
        if onToggle != nil, let id = id {
            html += wiredControlAttributes(id: id, event: .click, handler: onToggle)
        }
        html += ">"
        for node in nodes { html += renderNode(node, level: 1, interactive: interactive) }
        html += "</div>"
        buffer.append(html)
    }

    private func renderNode(_ node: Node, level: Int, interactive: Bool) -> String {
        let hasChildren = !(node.children?.isEmpty ?? true)
        let isOpen = hasChildren && expanded.contains(node.id)
        let nodeCls = isOpen ? "tree__node tree__node--open" : "tree__node"
        let rowCls = selected == node.id ? "tree__row tree__row--selected" : "tree__row"
        let caretCls = hasChildren ? "tree__caret" : "tree__caret tree__caret--leaf"

        var rowAttrs = ""
        if let base = id {
            rowAttrs += " id=\"" + htmlEscape(base) + "-node-" + htmlEscape(node.id) + "\""
        }
        rowAttrs += AriaRole.treeitem.render()
        rowAttrs += Aria.level(level).render()
        if hasChildren {
            rowAttrs += Aria.expanded(isOpen ? .yes : .no).render()
        }
        if interactive {
            rowAttrs += " tabindex=\"0\""
        }

        var html = "<div class=\"" + nodeCls + "\""
        if hasChildren { html += AriaRole.group.render() }
        html += ">"
        html += "<div class=\"" + rowCls + "\"" + rowAttrs + ">"
        html += "<span class=\"" + caretCls + "\"></span>"
        if let icon = node.icon {
            html += "<span class=\"tree__icon fill-slot\">" + WebUIIcon(icon, size: .slot).markup.html + "</span>"
        }
        html += "<span class=\"tree__label\">" + htmlEscape(node.label) + "</span>"
        html += "</div>"
        if let children = node.children, !children.isEmpty {
            html += "<div class=\"tree__children\">"
            for child in children { html += renderNode(child, level: level + 1, interactive: interactive) }
            html += "</div>"
        }
        html += "</div>"
        return html
    }
}

// MARK: - WebUI Breadcrumb
/// Hierarchical navigation trail. Leading items render as links; the
/// current item is emphasized and aria-current. When `collapse` is set and
/// the trail exceeds `maxItems`, the middle collapses to an ellipsis
/// button. Renders `.breadcrumb`.
public struct WebUIBreadcrumb: View {
    public struct Item: Sendable {
        public let label: String
        public let href: String?

        public init(_ label: String, href: String? = nil) {
            self.label = label
            self.href = href
        }
    }

    public let items: [Item]
    public let current: Item
    public let slash: Bool
    public let id: String?
    /// Collapse the middle when the total exceeds `maxItems`.
    public let collapse: Bool
    public let maxItems: Int

    public init(
        items: [Item],
        current: Item,
        slash: Bool = false,
        id: String? = nil,
        collapse: Bool = true,
        maxItems: Int = 5
    ) {
        self.items = items
        self.current = current
        self.slash = slash
        self.id = id
        self.collapse = collapse
        self.maxItems = maxItems
    }

    public func render(into buffer: inout HTMLBuffer) {
        let all = items + [current]
        let sep: String = slash ? "/" : "›"
        let base = id.map { htmlEscape($0) }
        let slashCls = slash ? " breadcrumb--slash" : ""

        // which segments render as links (head), which are collapsed into
        // the ellipsis, which render as the tail
        let collapsed = collapse && all.count > maxItems
        let headCount = collapsed ? 1 : all.count - 1
        // the tail always carries the current segment: the last two entries
        // when collapsed (last link + current), and just the current otherwise —
        // a zero-length tail dropped the current entirely on every short trail.
        let tailCount = collapsed ? 2 : 1

        func itemHTML(_ item: Item, index: Int, isCurrent: Bool) -> String {
            let idAttr = isCurrent ? "" : base.map { " id=\"\($0)-item-\(index)\"" } ?? ""
            if isCurrent {
                return "<span class=\"breadcrumb__item breadcrumb__item--current\"" + Aria.current(.page).render() + ">\(htmlEscape(item.label))</span>"
            }
            if let href = item.href {
                // canonical URL policy: a blocked scheme degrades to plain
                // text (never an href) — mirrors the Link/Image primitives.
                guard let safe = sanitizeURL(href) else {
                    return "<span class=\"breadcrumb__item\"\(idAttr)>\(htmlEscape(item.label))</span>"
                }
                return "<a class=\"breadcrumb__item\"\(idAttr) href=\"\(htmlEscape(safe))\">\(htmlEscape(item.label))</a>"
            }
            return "<span class=\"breadcrumb__item\"\(idAttr)>\(htmlEscape(item.label))</span>"
        }
        func sepHTML() -> String {
            "<span class=\"breadcrumb__separator\"" + Aria.hidden(.yes).render() + ">\(htmlEscape(sep))</span>"
        }

        let attributeText = " class=\"breadcrumb\(slashCls)\"" + Aria.label(RenderContext.currentStrings.breadcrumb).render()
        buffer.beginElement("nav", attributeText)
        buffer.endOpenTag()
        // head (links)
        for i in 0..<headCount {
            buffer.append(itemHTML(all[i], index: i, isCurrent: false))
            buffer.append(sepHTML())
        }
        // collapsed middle
        if collapsed {
            let ellipsisId = base.map { " id=\"\($0)-ellipsis\"" } ?? ""
            buffer.append("<button type=\"button\" class=\"breadcrumb__ellipsis\"\(ellipsisId)" + Aria.label(RenderContext.currentStrings.showOmittedItems).render() + ">…</button>")
            buffer.append(sepHTML())
        }
        // tail (last N−1 as links, final as current)
        let tailStart = all.count - tailCount
        for i in 0..<tailCount {
            let idx = tailStart + i
            let isCurrent = idx == all.count - 1
            buffer.append(itemHTML(all[idx], index: idx, isCurrent: isCurrent))
            if !isCurrent { buffer.append(sepHTML()) }
        }
        buffer.endElement()
    }
}

// MARK: - WebUI Description List
/// A term/detail description list — the canonical payload for an
/// expanded table row or a detail panel. Renders `.list--desc` (a
/// two-column grid: medium-weight term, muted detail).
public struct WebUIDescriptionList: View {
    public let items: [(term: String, detail: String)]

    public init(_ items: [(String, String)]) {
        self.items = items.map { (term: $0.0, detail: $0.1) }
    }

    public func render(into buffer: inout HTMLBuffer) {
        Element(.dl, [.class("list--desc")]) {
            for item in items {
                Element(.dt) { Text(item.term) }
                Element(.dd) { Text(item.detail) }
            }
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Aspect Ratio
/// a box locked to a fixed width:height ratio, for media, embeds and
/// placeholders. it fills the width its container gives it, so compose it with
/// a sized parent (grid track, fixed `.width(_:)`, or a full-width block).
/// the sheet ships the dashed-form variants (`aspect--16-9`); the
/// older `x` spellings (`16x9-style`) stay in the sheet for legacy call sites
/// and are not addressable from here.
public struct WebUIAspectRatio: View {
    public enum Ratio: String, Sendable {
        case wide = "aspect--21-9"
        case standard = "aspect--16-9"
        case photo = "aspect--4-3"
        case square = "aspect--1-1"
        case portrait = "aspect--3x4"
        case tall = "aspect--9x16"
    }

    public let ratio: Ratio
    /// caption drawn inside the box, e.g. "16 / 9".
    public let label: String?

    public init(_ ratio: Ratio = .standard, label: String? = nil) {
        self.ratio = ratio
        self.label = label
    }

    public func render(into buffer: inout HTMLBuffer) {
        Element(.div, [.class(ClassName("aspect \(ratio.rawValue)"))]) {
            if let label {
                Element(.span, [.class("aspect__label")]) { Text(label) }
            }
        }.render(into: &buffer)
    }
}

// MARK: - WebUI Circular Progress
/// a radial progress ring with an optional centre label. the arc uses the
/// sheet's stroke-dashoffset technique on a 36-unit viewBox, so the
/// circumference is 100 and the dash offset reads directly as a percentage.
public struct WebUICircularProgress: View {
    /// the 1.x nested `Tone` — the framework's tone slot now. the shared type
    /// carries seven cases against this one's four, so the three it could not
    /// express (neutral, secondary, info) forward the ring's own pattern rather
    /// than being unrepresentable.
    @available(*, unavailable, renamed: "WebUIDesignSystemCore.Tone")
    public typealias Tone = WebUIDesignSystemCore.Tone

    @available(*, unavailable, renamed: "ControlSize")
    public typealias Size = ControlSize

    /// completion in 0...1 (clamped). ignored when `indeterminate`.
    public let value: Double
    public let label: String?
    public let sublabel: String?
    public let tone: WebUIDesignSystemCore.Tone
    public let size: ControlSize
    public let indeterminate: Bool
    /// accessible name for the `progressbar` role.
    public let ariaLabel: String

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return "ring--sm"
            case .md: return ""
            case .lg: return "ring--lg"
            case .xl: return "ring--xl"
        }
    }

    /// this component's own class for a shared tone — the 1.x nested enum's four
    /// fragments, byte for byte (`primary` was the empty string); the three the
    /// shared slot adds forward the ring's pattern.
    private static func classFor(_ tone: WebUIDesignSystemCore.Tone) -> String {
        switch tone {
            case .primary: return ""
            case .neutral: return "ring--neutral"
            case .secondary: return "ring--secondary"
            case .info: return "ring--info"
            case .success: return "ring--success"
            case .warning: return "ring--warning"
            case .danger: return "ring--danger"
        }
    }

    public init(
        value: Double,
        label: String? = nil,
        sublabel: String? = nil,
        tone: WebUIDesignSystemCore.Tone = .primary,
        size: ControlSize = .md,
        indeterminate: Bool = false,
        ariaLabel: String = "progress"
    ) {
        self.value = value
        self.label = label
        self.sublabel = sublabel
        self.tone = tone
        self.size = size
        self.indeterminate = indeterminate
        self.ariaLabel = ariaLabel
    }

    public func render(into buffer: inout HTMLBuffer) {
        let clamped = value < 0 ? 0 : (value > 1 ? 1 : value)
        var classes = ["ring"]
        if !Self.classFor(size).isEmpty { classes.append(Self.classFor(size)) }
        let toneClass = Self.classFor(tone)
        if !toneClass.isEmpty { classes.append(toneClass) }
        if indeterminate { classes.append("ring--indeterminate") }
        var attributeText = " class=\"\(classes.joined(separator: " "))\"" + AriaRole.progressbar.render()
        attributeText += Aria.label(ariaLabel).render()
        if !indeterminate {
            attributeText += Aria.attributes([.valuemin(0), .valuemax(100), .valuenow(Int((clamped * 100).rounded()))])
        }
        buffer.beginElement("div", attributeText)
        buffer.endOpenTag()
        buffer.append("<svg viewBox=\"0 0 36 36\"" + Aria.hidden(.yes).render() + ">")
        buffer.append("<circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/>")
        if indeterminate {
            buffer.append("<circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\"/>")
        } else {
            let offset = webuiFixedPoint((1 - clamped) * 100, places: 1)
            buffer.append("<circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"\(offset)\"/>")
        }
        buffer.append("</svg>")
        if label != nil || sublabel != nil {
            buffer.append("<span class=\"ring__label\">")
            if let label { buffer.append(htmlEscape(label)) }
            if let sublabel { buffer.append("<span class=\"ring__label-sub\">\(htmlEscape(sublabel))</span>") }
            buffer.append("</span>")
        }
        buffer.endElement()
    }
}
