import Logging
import WebUI

// MARK: - InlineSVG

/// A decorative inline svg fragment: a compile-time head, the typed
/// `aria-hidden` pair, and a runtime tail.
///
/// the three pieces are written straight into the render buffer, so the pair is
/// a typed emission (``Aria/writeAttribute(into:)``) rather than
/// `Aria.hidden(.yes).render()` concatenated into a `String`: the fragment
/// allocates nothing for the attribute and nothing for the head.
struct InlineSVG: View {
	/// everything before the aria pair — compile-time text.
	let head: StaticString
	/// everything after it: the fragment's geometry and its close.
	let tail: String

	func render(into buffer: inout HTMLBuffer) {
		buffer.append(head)
		buffer.appendAttribute(Aria.hidden(.yes))
		buffer.append(tail)
	}
}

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

// MARK: - Typed identifier spelling
//
// the generic composites (`WebUITable<RowID>`, `TabView<ID>`, `WebUITree<ID>`,
// `WebUIMenu<ActionID>`, `WebUISidebar<ItemID>`, `List<ItemID>`) carry the
// caller's own identifier type, but the derived element ids they render
// (`{base}-select-{row}`, `{base}-node-{node}`, …) are still dom strings. one
// door spells a typed identifier, so a component never asks its caller for a
// string alongside the value:
//
//   * `String` renders itself — the 1.x call sites keep their exact bytes;
//   * an enum renders its `description`, which a `CustomStringConvertible`
//     conformance pins to the readable spelling it already shipped (the case
//     name alone would rename every id an enum-backed call site renders).
//
// the spelling is never a structural reflection of the value: a type that is
// not `String` or `CustomStringConvertible` is still legal as an identity, its
// derived ids simply take the case spelling `String(describing:)` produces.

/// the readable spelling of a typed identifier, for the derived ids a generic
/// composite renders around it.
@inlinable func renderedID<ID>(_ id: ID) -> String {
    if let text = id as? String { return text }
    return String(describing: id)
}

// MARK: - WebUI Card
/// the card surface plus the anatomy the sheet styles above the body:
/// an optional media block (with a badge), a header (eyebrow / title / trailing
/// glyph), the body itself, a footer meta line, and a full-bleed action bar.
/// every anatomy slot defaults to absent, so a bare `WebUICard { … }` renders
/// exactly the markup it always has.
public struct WebUICard: View {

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
        @ViewBuilder actions: () -> ViewNode,
        @ViewBuilder content: () -> ViewNode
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
        @ViewBuilder content: () -> ViewNode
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

    public var body: some View {
        var classes = "card"
        if let elevation { classes += " \(Self.classFor(elevation))" }
        if interactive { classes += " card--interactive" }
        if horizontal { classes += " card--horizontal" }
        if hover { classes += " card--hover" }
        if compact { classes += " card--compact" }
        if disabled { classes += " card--disabled" }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let id { attributes.append(.id(id)) }
        // a titled card is a named piece of content, so it is a landmark region
        // named by its title (aria-label, the WebUIPanel convention); an
        // untitled one has no name to be a region under and stays a div.
        let named = title?.isEmpty == false
        let rootTag: Tag = named ? .section : .div
        if named, let title { attributes.append(.aria([.label(title)])) }
        return Element(rootTag, attributes) {
            if let media {
                Element(.div, [.sheetClass(SheetClass.cardMedia)]) {
                    if let mediaBadge {
                        Element(.span, [.sheetClass(SheetClass.cardMediaBadge)]) { Text(mediaBadge) }
                    }
                    WebUIIcon(media, size: .extraLarge)
                }
            }
            if eyebrow != nil || title != nil || headerIcon != nil {
                Element(.div, [.sheetClass(SheetClass.cardHeader)]) {
                    Element(.div) {
                        if let eyebrow {
                            Element(.span, [.sheetClass(SheetClass.cardEyebrow)]) { Text(eyebrow) }
                        }
                        if let title {
                            Element(.div, [.sheetClass(SheetClass.cardTitle)]) { Text(title) }
                        }
                    }
                    if let headerIcon {
                        Element(.span, [.sheetClass(SheetClass.cardIcon)]) {
                            WebUIIcon(headerIcon, size: .medium)
                        }
                    }
                }
            }
            // the padded interior: the design-system `.card__body` rule carries
            // the `--space-4` default, so a consumer can override the padding
            // through the normal cascade (modifier or page-scoped style)
            // without touching this component.
            Element(.div, [.sheetClass(SheetClass.cardBody)]) {
                if let description {
                    Element(.div, [.sheetClass(SheetClass.cardDesc)]) { Text(description) }
                }
                if let text {
                    Element(.div, [.sheetClass(SheetClass.cardText)]) { Text(text) }
                }
                children
                if let footerMeta {
                    Element(.div, [.sheetClass(SheetClass.cardFooter)]) {
                        Element(.span, [.sheetClass(SheetClass.cardMeta)]) { Text(footerMeta) }
                    }
                }
            }
            if hasActions {
                Element(.div, [.sheetClass(SheetClass.cardActions)]) { actions }
            }
        }
    }
}

// MARK: - WebUI Badge
/// a small status label attached to content — a count, a state or a category.
public struct WebUIBadge: View {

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

    public var body: some View {
        var classes = "badge \(Self.classFor(tone)) \(Self.classFor(size))"
        if dot { classes += " badge--dot" }

        return Element(.span, [.class(ClassName(classes))]) {
            if dot {
                Element(.span, [.sheetClass(SheetClass.badgeDot)]) { EmptyView() }
                Text(" ")
            }
            Text(text)
        }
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

// MARK: - WebUI Avatar
/// a person or entity's identity mark: initials, an optional image, a size and an optional presence status.
public struct WebUIAvatar: View {

    public let initials: String
    public let size: ControlSize
    public let src: String?
    public let status: AvatarStatus?

    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return SheetClass.avatarSm.css
            case .md: return SheetClass.avatarMd.css
            case .lg: return SheetClass.avatarLg.css
            case .xl: return SheetClass.avatarXl.css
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

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName(SheetClass.avatar.css + " " + Self.classFor(size)))]
        if let status {
            attributes.append(.data(name: "status", value: status.rawValue))
        }
        return Element(.div, attributes) {
            if let src {
                VoidElement(.img, [.sheetClass(SheetClass.avatarImg), .src(src), .alt(initials)])
            } else {
                Element(.span, [.sheetClass(SheetClass.avatarInitials4)]) { Text(initials) }
            }
            if status != nil {
                Element(.span, [.sheetClass(SheetClass.avatarStatus)]) { EmptyView() }
            }
        }
    }
}

// MARK: - WebUI Skeleton
/// placeholder shapes shown while content loads, so the layout settles before the data does.
public struct WebUISkeleton: View {

    public let shape: SkeletonShape
    public let width: String?
    public let height: String?
    public let count: Int

    /// this component's own class for a shared shape. `custom` maps to the empty
    /// string, which is what its 1.x raw value was — so the emitted class keeps
    /// its trailing space ("skeleton ") exactly as before.
    /// the generated catalog's `2` suffix is its collision ordinal: the sheet
    /// declares `skeleton-card` (a composed card) before `skeleton--card`, so
    /// the shape variants carry the ordinal rather than the plainer name.
    private static func classFor(_ shape: SkeletonShape) -> String {
        switch shape {
            case .text: return SheetClass.skeletonText2.css
            case .title: return SheetClass.skeletonTitle.css
            case .avatar: return SheetClass.skeletonAvatar.css
            case .card: return SheetClass.skeletonCard2.css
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

    public var body: some View {
        var views: [ViewNode] = []
        for _ in 0..<count {
            var attributes: [ElementAttribute] = [.class(ClassName(SheetClass.skeleton.css + " " + Self.classFor(shape)))]
            if let width { attributes.append(.custom(name: "style", value: "width:\(width)")) }
            if let height { attributes.append(.custom(name: "style", value: "height:\(height)")) }
            attributes.append(.aria([.hidden(.yes)]))
            views.append(Element(.div, attributes) { EmptyView() }.viewNode)
        }
        return ViewNode.group(views)
    }
}

// MARK: - WebUI Toast
/// a transient notification card, dismissible, for the outcome of an action.
public struct WebUIToast: View, Dismissible {

    /// this component's own class for a shared tone. a tone this component
    /// never offered forwards the same pattern (`"toast--neutral"`) rather than
    /// silently rendering the default — the class stays an extension point.
    private static func classFor(_ tone: Tone) -> String {
        // `toast--primary` and `toast--secondary` have no rule in the sheet: the
        // component has always forwarded the pattern as an extension point.
        switch tone {
            case .neutral: return SheetClass.toastNeutral.css
            case .primary: return SheetClass("toast--primary").css
            case .secondary: return SheetClass("toast--secondary").css
            case .info: return SheetClass.toastInfo.css
            case .success: return SheetClass.toastSuccess.css
            case .warning: return SheetClass.toastWarning.css
            case .danger: return SheetClass.toastDanger.css
        }
    }

    public let tone: Tone
    public let message: String
    public let id: String?
    public let dismissible: Bool
    /// how long the toast stays before the engine dismisses it; `nil` ships no
    /// `data-toast-expire` attribute, so the toast lives until a patch removes it.
    public let expiresAfter: Duration?
    /// handler wired onto the close button; `nil` renders the static
    /// `data-dismiss` close-control marker only (the engine's `data-toast-expire`
    /// fallback fires that control when the toast declares no close event).
    public var onDismiss: DismissHandler?


    public init(
        tone: Tone = .info,
        message: String,
        id: String? = nil,
        dismissible: Bool = true,
        expiresAfter: Duration? = nil
    ) {
        self.tone = tone
        self.message = message
        self.id = id
        self.dismissible = dismissible
        self.expiresAfter = expiresAfter
        self.onDismiss = nil
    }

    /// the toast's time-to-live in whole milliseconds — `Duration.seconds(4)` is
    /// `4000`. sub-millisecond fractions truncate, and a negative duration
    /// clamps to zero (the engine arms no timer for a non-positive value).
    package static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        let ms = Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
        return max(0, ms)
    }

    public var dismissButtonClass: String { "toast__close" }
    public var dismissMarker: String { "data-dismiss" }
    public var dismissRootIdentifier: String? { id }

    public var body: some View {
        let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
        // the toast root is not a dismiss layer: the close control keeps
        // `data-dismiss` as its own selector (the `data-toast-expire` fallback),
        // and the toast's TTL rides `data-toast-expire`.
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.toast.css + " " + Self.classFor(tone))),
            .role(.alert),
        ]
        if let elementID = dismissal.elementID ?? id {
            attributes.append(.id(elementID))
        }
        if let expiresAfter {
            attributes.append(.behavior(name: ClientAttribute.toastExpire.name.description,
                                        value: String(Self.milliseconds(expiresAfter))))
        }
        return Element(.div, attributes) {
            Element(.span, [.sheetClass(SheetClass.toastIcon)]) { EmptyView() }
            Element(.span, [.sheetClass(SheetClass.toastMessage)]) { Text(message) }
            if dismissible || onDismiss != nil {
                // the close button is `Dismissible`'s own bytes, so the root id
                // above is the token-seeded identity its handler receives.
                TrustedMarkup(dismissal.buttonHTML, from: .other("dismiss-button"))
            }
        }
    }
}

// MARK: - Typed interactive handlers

/// sort-header click: `(me, column)` — `me` is the table root (`ElementRef`),
/// `column` the clicked column index. the handler decides the next sort state.
public typealias TableSortHandler = @Sendable (ElementRef, Int) async throws -> HandlerOutcome

/// select-all checkbox click: `(me)` — handler decides the new selection set.
public typealias TableSelectAllHandler = @Sendable (ElementRef) async throws -> HandlerOutcome

/// per-row select checkbox click: `(me, rowID)` — the row identity is the
/// caller's own type, so a handler cannot receive a row the table does not hold.
public typealias TableSelectRowHandler<RowID: Hashable & Sendable> = @Sendable (ElementRef, RowID) async throws -> HandlerOutcome

/// expand/collapse button click: `(me, rowID)` — typed like
/// ``TableSelectRowHandler``.
public typealias TableExpandHandler<RowID: Hashable & Sendable> = @Sendable (ElementRef, RowID) async throws -> HandlerOutcome

/// the table's warning funnel: a generic type cannot hold a static stored
/// property, so the one logger lives at file scope.
private let webuiTableLog = Logger(label: "webui.table")

// MARK: - derived control identity

/// the string-suffix door for a derived control id.
///
/// ``ExtrasIdentity`` names an indexed child by slot; a routed control is
/// sometimes named by a caller-derived *spelling* instead — a table row's
/// rendered id, a tab's rendered id — which has no slot to fold. the readable
/// arm keeps the 1.x suffix byte for byte, and the token arm folds the
/// spelling's mint as a salt, so neither arm concatenates a free-hand string.
extension ExtrasIdentity {
    /// the child spelled `suffix` — one path segment below this identity.
    func child(spelling suffix: String) -> ExtrasIdentity {
        switch self {
            case .readable(let id): return .readable(id + "-" + suffix)
            case .token(let token): return .token(token.child(MintedDOMTarget(suffix).token.hash))
        }
    }
}

// MARK: - WebUI Table
/// a data table with typed column alignment, an optional empty state and the per-row controls a routed page needs.
///
/// the row identity is the caller's own type (`RowID`): `rowIds`,
/// `selectedRows`, `expandedRows`, `rowDetails` and every typed row handler
/// speak it, so a table cannot be handed a selection set that names a row it
/// does not render. the derived control ids (`{id}-select-{row}`,
/// `{id}-expand-{row}`) spell ``renderedID(_:)``'s readable form of the row,
/// which is the row's own string for a `String` row identity.
public struct WebUITable<RowID: Hashable & Sendable>: View {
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
    public let rowIds: [RowID]
    /// Currently selected row ids (renders `tr--selected`).
    public let selectedRows: Set<RowID>
    /// Currently expanded row ids (renders the detail row, rotates the icon).
    public let expandedRows: Set<RowID>
    /// Per-row expanded detail content, keyed by row id.
    public let rowDetails: [RowID: any View]?
    /// an accessible name for the table itself, emitted as `aria-label` on the
    /// `<table>` when present. `nil` (the default) adds no attribute, so the
    /// bytes are unchanged for every existing call site.
    public let label: String?

    /// sorted-column click; `nil` renders sort headers statically (no routing).
    public var onSort: TableSortHandler?
    /// select-all click; `nil` renders the checkbox statically.
    public var onSelectAll: TableSelectAllHandler?
    /// per-row select click; `nil` renders row checkboxes statically.
    public var onSelect: TableSelectRowHandler<RowID>?
    /// expand/collapse click; `nil` renders expand buttons statically.
    public var onToggleExpand: TableExpandHandler<RowID>?
    /// the readable `data-testid` prefix for the table's derived controls.
    ///
    /// a gate addresses a derived control (`{id}-sort-{column}`,
    /// `{id}-select-all`, `{id}-expand-{row}`) by a name, but the id that
    /// routes it is minted from the caller's identity. the hook is the
    /// readable half: each derived control ships
    /// `data-testid="<hook>-sort-<column>"` and friends beside its opaque id.
    public let hookPrefix: String?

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
        rowIds: [RowID] = [],
        selectedRows: Set<RowID> = [],
        expandedRows: Set<RowID> = [],
        rowDetails: [RowID: any View]? = nil,
        label: String? = nil,
        hook: (any TestHook)? = nil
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
        self.label = label
        self.hookPrefix = hook?.testID
        self.onSort = nil
        self.onSelectAll = nil
        self.onSelect = nil
        self.onToggleExpand = nil
    }

    /// the active sort header's class: the sort affordance, its active marker
    /// and — descending — the arrow flip, each from the sheet's own tokens.
    private static func activeSortClass(_ direction: SortDirection) -> String {
        switch direction {
            case .ascending:
                return SheetClass.sort.css + " " + SheetClass.sortActive.css
            case .descending:
                return SheetClass.sort.css + " " + SheetClass.sortActive.css + " " + SheetClass.sortDesc.css
        }
    }

    public var body: some View {
        var classes = "table"
        if striped { classes += " table--striped" }
        if hoverable { classes += " table--hoverable" }
        if compact { classes += " table--compact" }
        if responsive { classes += " table--responsive" }

        // interactive geometry
        let base = id ?? "webui-table"
        // one identity roots every routed control: the caller's id keeps its
        // readable spelling (each child spells the 1.x suffix byte for byte),
        // and the fallback names the table itself. the `id=` attribute, the
        // `data-component-id` pair and the registered handler all read this
        // one value, so a control cannot route somewhere it does not render.
        let controls = ExtrasIdentity.readable(base)
        let hasSelect = selectable && !rows.isEmpty && rowIds.count == rows.count
        let hasExpand = !(rowDetails?.isEmpty ?? true) && !rows.isEmpty
        let visibleColumnCount = headers.indices.filter { !hiddenColumns.contains($0) }.count
        let totalColumns = visibleColumnCount + (hasSelect ? 1 : 0) + (hasExpand ? 1 : 0)

        let interactiveWanted = onSort != nil || onSelectAll != nil || onSelect != nil || onToggleExpand != nil
        if interactiveWanted, id == nil {
            webuiTableLog.warning("WebUITable: typed handlers require a stable `id:` for routing; rendering controls statically.")
        }

        let sortArrow = InlineSVG(
            head: "<svg class=\"sort__arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
            tail: "><path d=\"M2 6.5L5 3.5l3 3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
        ).viewNode
        let expandIcon = InlineSVG(
            head: "<svg class=\"table__expand-icon\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
            tail: "><path d=\"M3.5 2.5L6.5 5l-3 2.5\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
        ).viewNode

        func alignmentClass(_ index: Int) -> String? {
            guard index < alignments.count else { return nil }
            switch alignments[index] {
            case .leading: return nil
            case .center: return "align-center"
            case .trailing: return "num"
            }
        }

        var tableAttributes: [ElementAttribute] = []
        if let id { tableAttributes.append(.id(id)) }
        tableAttributes.append(.class(ClassName(classes)))
        // the sheet has no `.sr-only` rule to hide a <caption> with, so the
        // table's own name rides `aria-label` — no new class, no sheet move.
        if let label, !label.isEmpty { tableAttributes.append(.aria([.label(label)])) }
        if let hookPrefix { tableAttributes.append(.testHook(hookPrefix)) }

        var sections: [ViewNode] = []
        if !headers.isEmpty {
            var cells: [ViewNode] = []
            if hasSelect {
                // the select-all state is the intersection of what is selected
                // with the rows this render actually shows: a selection set
                // carrying ids from other pages must not read as "all selected".
                // a table with no row ids cannot be all-selected, so it reads
                // "false".
                let pageSelected = rowIds.filter { selectedRows.contains($0) }
                let state: String
                if rowIds.isEmpty { state = "false" }
                else if pageSelected.count == rowIds.count { state = "true" }
                else if pageSelected.isEmpty { state = "false" }
                else { state = "mixed" }
                let selectAllID = controls.child("select-all")
                var spanAttributes: [ElementAttribute] = [
                    .sheetClass(SheetClass.tableSelect),
                    selectAllID.idAttribute,
                    .role(.checkbox),
                    .aria([.checked(AriaChecked(rawValue: state) ?? .no), .label(RenderContext.currentStrings.selectAllRows)]),
                    .tabindex(0),
                    NativePrimitiveAttributes.keyActivate.elementAttribute,
                ]
                if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-select-all")) }
                cells.append(Element(.th, [.class("table__select-col align-center"), .scope(.col)]) {
                    Element(.span, spanAttributes) { EmptyView() }
                }.viewNode)
            }
            if hasExpand {
                cells.append(Element(.th, [.sheetClass(SheetClass.tableExpandCol), .aria([.hidden(.yes)])]) { EmptyView() }.viewNode)
            }
            for (i, h) in headers.enumerated() where !hiddenColumns.contains(i) {
                let align = alignmentClass(i)
                let sortPrefix = (align.map { "\($0) " } ?? "") + "sort-cell"
                let sortID = controls.child("sort", i)
                if let sort, sort.column == i {
                    let aria = sort.direction == .ascending ? "ascending" : "descending"
                    var spanAttributes: [ElementAttribute] = [
                        .class(ClassName(Self.activeSortClass(sort.direction))),
                        sortID.idAttribute,
                        .role(.button),
                        .tabindex(0),
                        NativePrimitiveAttributes.keyActivate.elementAttribute,
                    ]
                    if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-sort-\(i)")) }
                    cells.append(Element(.th, [.class(ClassName(sortPrefix)), .aria([.sort(AriaSort(rawValue: aria) ?? .none)])]) {
                        Element(.span, spanAttributes) {
                            Text(h)
                            sortArrow
                        }
                    }.viewNode)
                } else if sortableColumns.contains(i) {
                    var spanAttributes: [ElementAttribute] = [
                        .sheetClass(SheetClass.sort),
                        sortID.idAttribute,
                        .role(.button),
                        .tabindex(0),
                        NativePrimitiveAttributes.keyActivate.elementAttribute,
                    ]
                    if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-sort-\(i)")) }
                    cells.append(Element(.th, [.class(ClassName(sortPrefix))]) {
                        Element(.span, spanAttributes) {
                            Text(h)
                            sortArrow
                        }
                    }.viewNode)
                } else if let a = align {
                    cells.append(Element(.th, [.class(ClassName(a))]) { Text(h) }.viewNode)
                } else {
                    cells.append(Element(.th) { Text(h) }.viewNode)
                }
            }
            sections.append(Element(.thead) { Element(.tr) { cells } }.viewNode)
        }

        var rowsOut: [ViewNode] = []
        if rows.isEmpty, let empty = emptyState {
            let colspan = totalColumns > 0 ? totalColumns : 1
            rowsOut.append(Element(.tr) {
                Element(.td, [.colspan(colspan), .sheetClass(SheetClass.tableEmpty)]) {
                    Element(.div, [.class("table__empty-icon fill-slot")]) {
                        WebUIIcon(empty.icon, size: .slot)
                    }
                    Element(.div, [.sheetClass(SheetClass.tableEmptyTitle)]) { Text(empty.title) }
                    if !empty.message.isEmpty {
                        Element(.div, [.sheetClass(SheetClass.tableEmptyMessage)]) { Text(empty.message) }
                    }
                }
            }.viewNode)
        } else {
            for (rowIndex, row) in rows.enumerated() {
                let rowID = rowIndex < rowIds.count ? rowIds[rowIndex] : nil
                let rowIDSuffix = rowIndex < rowIds.count ? renderedID(rowIds[rowIndex]) : "row-\(rowIndex)"
                let selected = rowID.map { selectedRows.contains($0) } ?? false
                let expanded = rowID.map { expandedRows.contains($0) } ?? false
                let trClass = [
                    selected ? "tr--selected" : nil,
                    expanded ? "tr--expanded" : nil,
                ].compactMap { $0 }.joined(separator: " ")
                var rowAttributes: [ElementAttribute] = []
                if !trClass.isEmpty { rowAttributes.append(.class(ClassName(trClass))) }
                var cells: [ViewNode] = []
                if hasSelect {
                    let selectID = controls.child("select").child(spelling: rowIDSuffix)
                    var spanAttributes: [ElementAttribute] = [
                        .sheetClass(SheetClass.tableSelect),
                        selectID.idAttribute,
                        .role(.checkbox),
                        .aria([.checked(selected ? .yes : .no), .label(RenderContext.currentStrings.selectRow(rowIDSuffix))]),
                        .tabindex(0),
                        NativePrimitiveAttributes.keyActivate.elementAttribute,
                    ]
                    if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-select-\(rowIDSuffix)")) }
                    cells.append(Element(.td, [.class("table__select-col align-center")]) {
                        Element(.span, spanAttributes) { EmptyView() }
                    }.viewNode)
                }
                if hasExpand {
                    let canExpand = rowID.map { rowDetails?[$0] != nil } ?? false
                    let expandID = controls.child("expand").child(spelling: rowIDSuffix)
                    var buttonAttributes: [ElementAttribute] = [
                        .type("button"),
                        .sheetClass(SheetClass.tableExpandBtn),
                        expandID.idAttribute,
                    ]
                    if let hookPrefix { buttonAttributes.append(.testHook("\(hookPrefix)-expand-\(rowIDSuffix)")) }
                    if canExpand {
                        buttonAttributes.append(.aria([.expanded(expanded ? .yes : .no), .label(RenderContext.currentStrings.expandRow(rowIDSuffix))]))
                    } else {
                        buttonAttributes.append(.aria([.disabled(true)]))
                        buttonAttributes.append(.flag(.disabled))
                        buttonAttributes.append(.aria([.label(RenderContext.currentStrings.expandRow(rowIDSuffix))]))
                    }
                    cells.append(Element(.td, [.sheetClass(SheetClass.tableExpandCol)]) {
                        Element(.button, buttonAttributes) { expandIcon }
                    }.viewNode)
                }
                for (i, cell) in row.enumerated() where !hiddenColumns.contains(i) {
                    var cellAttributes: [ElementAttribute] = []
                    if responsive, i < headers.count {
                        cellAttributes.append(.data(name: "label", value: headers[i]))
                    }
                    if let a = alignmentClass(i) {
                        cellAttributes.append(.class(ClassName(a)))
                    }
                    cells.append(Element(.td, cellAttributes) { cell.viewNode }.viewNode)
                }
                rowsOut.append(Element(.tr, rowAttributes) { cells }.viewNode)
                if hasExpand, expanded, let rowID, let detail = rowDetails?[rowID] {
                    rowsOut.append(Element(.tr, [.sheetClass(SheetClass.tableDetailRow)]) {
                        Element(.td, [.colspan(totalColumns)]) {
                            Element(.div, [.sheetClass(SheetClass.tableDetail)]) { detail.viewNode }
                        }
                    }.viewNode)
                }
            }
        }
        sections.append(Element(.tbody) { rowsOut }.viewNode)
        if let footer {
            var cells: [ViewNode] = []
            for (i, cell) in footer.enumerated() {
                if let a = alignmentClass(i) {
                    cells.append(Element(.td, [.class(ClassName(a))]) { cell.viewNode }.viewNode)
                } else {
                    cells.append(Element(.td) { cell.viewNode }.viewNode)
                }
            }
            sections.append(Element(.tfoot) { Element(.tr) { cells } }.viewNode)
        }

        // `me` is the ref the typed handlers receive; the table root carries
        // the caller's stable `id`, so `me.update(...)` patches the table in
        // place and re-emitted fragments carry identical routing ids.
        let rootBinding: ControlBinding? = {
            guard let id, hasSelect || hasExpand || onSort != nil || onSelectAll != nil
                || onSelect != nil || onToggleExpand != nil else { return nil }
            let root = ExtrasIdentity.readable(id)
            let sortPrefix = root.child("sort").spelling + "-"
            let selectPrefix = root.child("select").spelling + "-"
            let expandPrefix = root.child("expand").spelling + "-"
            let selectAllSpelling = root.child("select-all").spelling
            let me = ElementRef.stable(id)
            return ControlBinding(id: ComponentID(seed: id), event: .click, outcome: { event in
                guard let target = event.targetID else { return .fragments([]) }
                if target == selectAllSpelling, let onSelectAll { return try await onSelectAll(me) }
                if target.hasPrefix(selectPrefix), let onSelect,
                   let row = Self.rowID(rendering: String(target.dropFirst(selectPrefix.count)), in: rowIds) {
                    return try await onSelect(me, row)
                }
                if target.hasPrefix(expandPrefix), let onToggleExpand,
                   let row = Self.rowID(rendering: String(target.dropFirst(expandPrefix.count)), in: rowIds) {
                    return try await onToggleExpand(me, row)
                }
                if target.hasPrefix(sortPrefix), let column = Int(target.dropFirst(sortPrefix.count)), let onSort {
                    return try await onSort(me, column)
                }
                return .fragments([])
            })
        }()
        let table = Element(.table, tableAttributes, control: rootBinding) { sections }.viewNode
        if wrapped {
            return Element(.div, [.sheetClass(SheetClass.tableWrap)]) { table }.viewNode
        }
        return table
    }

    /// the row whose rendered spelling matches `spelling` — the inverse of the
    /// derived control ids `{id}-select-{row}` / `{id}-expand-{row}`.
    private static func rowID(rendering spelling: String, in rowIds: [RowID]) -> RowID? {
        rowIds.first { renderedID($0) == spelling }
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
    func onSelect(_ handler: @escaping TableSelectRowHandler<RowID>) -> Self {
        var copy = self
        copy.onSelect = handler
        return copy
    }

    /// attach an expand/collapse handler; receives the toggled row id.
    func onToggleExpand(_ handler: @escaping TableExpandHandler<RowID>) -> Self {
        var copy = self
        copy.onToggleExpand = handler
        return copy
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

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.emptyState)]) {
            Element(.div, [.class("empty-state__icon fill-slot")]) {
                WebUIIcon(icon, size: .slot)
            }
            Element(.h3, [.sheetClass(SheetClass.emptyStateTitle)]) { Text(title) }
            Element(.p, [.sheetClass(SheetClass.emptyStateMessage)]) { Text(message) }
            if let (label, actionId) = action {
                Element(.button, [.class("button button--primary"), .id(actionId)]) { Text(label) }
            }
        }
    }
}

// MARK: - WebUI Tooltip
/// a short label revealed around the content it describes.
///
/// the bubble is an engine overlay, not a css-hover sibling: the container
/// carries `data-overlay-hover` naming the panel's id, the panel carries
/// `data-anchor`, and the engine's hover group opens/closes it with one grace
/// window for travel between the two halves. no tooltip-specific script ships.
public struct WebUITooltip: View {
    public enum Position: String, Sendable {
        case top    = "tooltip--top"
        case bottom = "tooltip--bottom"
        case left   = "tooltip--left"
        case right  = "tooltip--right"
    }

    public let text: String
    public let position: Position
    /// explicit id for the bubble; nil derives a stable slug from the label
    /// and position, so identical tooltips share one panel (and a caller that
    /// needs two distinct panels on one page names them).
    public let id: String?
    public let children: ViewNode

    public init(
    _ text: String,
        position: Position = .top,
        id: String? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.text = text
        self.position = position
        self.id = id
        self.children = content()
    }

    /// the sheet token for this side: the class the bubble carries, named once
    /// rather than derived from the raw value at the call site.
    private var sideToken: SheetClass {
        switch position {
            case .top: return SheetClass.tooltipTop
            case .bottom: return SheetClass.tooltipBottom
            case .left: return SheetClass.tooltipLeft
            case .right: return SheetClass.tooltipRight
        }
    }

    /// the side the engine's anchor placement resolves against (`leading` /
    /// `trailing` are the direction-aware spellings the engine understands).
    private var anchorSide: String {
        switch position {
            case .top: return "top"
            case .bottom: return "bottom"
            case .left: return "leading"
            case .right: return "trailing"
        }
    }

    /// fnv-1a over the bubble's own content: stable across renders and
    /// processes, so the server-rendered id and a later re-render agree.
    private var panelID: String {
        if let id { return id }
        var hash: UInt32 = 2_166_136_261
        for byte in "\(position.rawValue)|\(text)".utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return "tooltip-\(String(hash, radix: 16))"
    }

    public var body: some View {
        let panel = panelID
        return Element(.div, [
            .sheetClass(SheetClass.tooltipContainer),
            .data(name: "overlay-hover", value: panel),
            .aria([.describedby(panel)]),
        ]) {
            children
            Element(.div, [
                .class(ClassName(SheetClass.tooltip.css + " " + sideToken.css)),
                .id(panel),
                .data(name: "anchor", value: "\(anchorSide) center"),
                .role(.tooltip),
            ]) {
                Element(.span, [.sheetClass(SheetClass.tooltipArrow)]) { EmptyView() }
                Element(.span, [.sheetClass(SheetClass.tooltipText)]) { Text(text) }
            }
        }
    }
}

// MARK: - WebUI Stat
/// KPI / metric card: a label, a large tabular value, an optional
/// trend (direction + magnitude) and compare note, and an optional
/// sparkline. Renders the canonical `.stat` block.
public struct WebUIStat: View {

    public let label: String
    public let value: String
    public let size: ControlSize
    /// Trend magnitude text, e.g. "+4.2%" — renders with the up/down
    /// arrow when `trendDirection` is set.
    public let trend: String?
    public let trendDirection: WebUIDesignSystem.Trend?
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
        trendDirection: WebUIDesignSystem.Trend? = nil,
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

    public var body: some View {
        // the trend arrow is a raw svg fragment; the builder body carries only
        // views, so the path and class are decided before the element tree.
        // the shared Trend offers `flat`, which `WebUIStat` never did: it
        // forwards the component's own class pattern and a neutral rule glyph.
        let trendArrow: (svg: InlineSVG, token: SheetClass)?
        if let trendDirection {
            let path: String
            // the sheet declares no `stat__trend--flat` rule: the shared `Trend`
            // offers a direction this component never had, so it forwards the
            // pattern the way it always has.
            let token: SheetClass
            switch trendDirection {
                case .up: path = "M2 6.5L5 3.5l3 3"; token = SheetClass.statTrendUp
                case .down: path = "M2 3.5L5 6.5l3-3"; token = SheetClass.statTrendDown
                case .flat: path = "M2 5h6"; token = SheetClass("stat__trend--flat")
            }
            let svg = InlineSVG(
                head: "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
                tail: "><path d=\"\(path)\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
            )
            trendArrow = (svg, token)
        } else {
            trendArrow = nil
        }

        return Element(.div, [.class(ClassName(Self.classFor(size)))]) {
            Element(.span, [.sheetClass(SheetClass.statLabel)]) { Text(label) }
            Element(.span, [.sheetClass(SheetClass.statValue)]) { Text(value) }
            if let trend, let trendArrow {
                Element(.span, [.sheetClass(SheetClass.statRow)]) {
                    Element(.span, [.class(ClassName(SheetClass.statTrend.css + " " + trendArrow.token.css))]) {
                        trendArrow.svg
                        Text(trend)
                    }
                    if let compare {
                        Element(.span, [.sheetClass(SheetClass.statCompare)]) { Text(compare) }
                    }
                }
            } else if let compare {
                Element(.span, [.sheetClass(SheetClass.statCompare)]) { Text(compare) }
            }
            if let spark, spark.count >= 2 {
                Element(.span, [.sheetClass(SheetClass.statSpark)]) {
                    sparklineSVG(spark)
                }
            }
        }
    }

    /// A 100×32 viewBox sparkline: the series as a polyline, with a soft
    /// area fill beneath (CSS carries the token colors).
    private func sparklineSVG(_ points: [Double]) -> InlineSVG {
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
        return InlineSVG(
            head: "<svg viewBox=\"0 0 100 32\" preserveAspectRatio=\"none\"",
            tail: "><polygon class=\"stat__spark-area\" points=\"\(area)\"/><polyline class=\"stat__spark-line\" points=\"\(line)\"/></svg>"
        )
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
    public var onPageChange: (@Sendable (ElementRef, Int) async throws -> HandlerOutcome)?
    /// rows-per-page select change (`.change` event); receives `(me, newSize)`.
    public var onRowsPerPageChange: (@Sendable (ElementRef, Int) async throws -> HandlerOutcome)?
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

    public var body: some View {
        let page = max(1, page)
        let pages = max(1, pages)
        // one identity roots the pager's controls: the caller's id keeps its
        // readable spelling, and every control is a named child of it, so the
        // element's `id=`, the rows-per-page label's `for=` and the registered
        // handler all read the same value.
        let controls = id.map { ExtrasIdentity.readable($0) }

        let interactiveWanted = onPageChange != nil || onRowsPerPageChange != nil
        if interactiveWanted, id == nil {
            Self.log.warning("WebUIPagination: typed handlers require a stable `id:` for routing; rendering controls statically.")
        }
        let wired = interactiveWanted && id != nil
        let me = id.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-pagination")

        var children: [ViewNode] = []

        // previous-page control
        var prevHandler: OutcomeHandler? = nil
        if wired, let onPageChange {
            let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
            prevHandler = { _ in try await h(me, max(1, page - 1)) }
        }
        var prevAttributes: [ElementAttribute] = [.sheetClass(SheetClass.paginationBtn)]
        let prevIdentity = controls?.child("prev")
        if let prevIdentity { prevAttributes.append(prevIdentity.idAttribute) }
        prevAttributes.append(.type("button"))
        prevAttributes.append(.aria([.label(RenderContext.currentStrings.previousPage)]))
        if page <= 1 { prevAttributes.append(.flag(.disabled)) }
        if wired {
            prevAttributes.append(contentsOf: prevIdentity?.wiring(.click, prevHandler) ?? [])
        }
        children.append(Element(.button, prevAttributes) {
            TrustedMarkup("&#8249;", from: .other("entity"))
        }.viewNode)

        for item in pageWindow(page: page, pages: pages) {
            switch item {
            case .ellipsis:
                children.append(Element(.span, [.sheetClass(SheetClass.paginationEllipsis)]) { Text("…") }.viewNode)
            case .number(let n):
                let isActive = n == page
                let cls = isActive ? "pagination__btn pagination__btn--active" : "pagination__btn"
                var pageHandler: OutcomeHandler? = nil
                if wired, let onPageChange {
                    let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
                    pageHandler = { _ in try await h(me, n) }
                }
                var attributes: [ElementAttribute] = [.class(ClassName(cls))]
                let pageIdentity = controls?.child("page", n)
                if let pageIdentity { attributes.append(pageIdentity.idAttribute) }
                attributes.append(.type("button"))
                if isActive { attributes.append(.aria([.current(.page)])) }
                if wired {
                    attributes.append(contentsOf: pageIdentity?.wiring(.click, pageHandler) ?? [])
                }
                children.append(Element(.button, attributes) { Text(String(n)) }.viewNode)
            }
        }

        // next-page control
        var nextHandler: OutcomeHandler? = nil
        if wired, let onPageChange {
            let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
            nextHandler = { _ in try await h(me, min(pages, page + 1)) }
        }
        var nextAttributes: [ElementAttribute] = [.sheetClass(SheetClass.paginationBtn)]
        let nextIdentity = controls?.child("next")
        if let nextIdentity { nextAttributes.append(nextIdentity.idAttribute) }
        nextAttributes.append(.type("button"))
        nextAttributes.append(.aria([.label(RenderContext.currentStrings.nextPage)]))
        if page >= pages { nextAttributes.append(.flag(.disabled)) }
        if wired {
            nextAttributes.append(contentsOf: nextIdentity?.wiring(.click, nextHandler) ?? [])
        }
        children.append(Element(.button, nextAttributes) {
            TrustedMarkup("&#8250;", from: .other("entity"))
        }.viewNode)

        if let rowsPerPage {
            var rowsHandler: OutcomeHandler? = nil
            if wired, let onRowsPerPageChange {
                let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onRowsPerPageChange
                rowsHandler = { event in
                    let raw = event.value ?? ""
                    let size = Int(raw) ?? rowsPerPage
                    return try await h(me, size)
                }
            }
            // the `ClassName` door, not `.sheetClass`: the arena's
            // `harvestClasses` reads only `.class` bags, and `select` is one of
            // the 17 `ControlClass` tokens that mark `usesDesignSystem`.
            var selectAttributes: [ElementAttribute] = [.class(ClassName(SheetClass.select.css))]
            let rowsIdentity = controls?.child("rows")
            if let rowsIdentity { selectAttributes.append(rowsIdentity.idAttribute) }
            if wired {
                selectAttributes.append(contentsOf: rowsIdentity?.wiring(.change, rowsHandler) ?? [])
            }
            var options: [ViewNode] = []
            for opt in rowsPerPageOptions {
                var optionAttributes: [ElementAttribute] = [.value(String(opt))]
                if opt == rowsPerPage { optionAttributes.append(.flag(.selected)) }
                options.append(Element(.option, optionAttributes) { Text(String(opt)) }.viewNode)
            }
            // the rows-per-page select is a form control: name it with an
            // explicit `for` when the control carries an id, or wrap the
            // control when it does not — either way the association is real.
            if let rowsIdentity {
                children.append(Element(.span, [.sheetClass(SheetClass.paginationMeta)]) {
                    Element(.label, [.for(rowsIdentity.spelling)]) { Text(RenderContext.currentStrings.rowsPerPage) }
                    Element(.select, selectAttributes) { options }
                }.viewNode)
            } else {
                children.append(Element(.span, [.sheetClass(SheetClass.paginationMeta)]) {
                    Element(.label) {
                        Text(RenderContext.currentStrings.rowsPerPage)
                        Element(.select, selectAttributes) { options }
                    }
                }.viewNode)
            }
        }

        var rootAttributes: [ElementAttribute] = [.sheetClass(SheetClass.pagination)]
        if let id { rootAttributes.append(.id(id)) }
        rootAttributes.append(.aria([.label(RenderContext.currentStrings.pagination)]))
        return Element(.nav, rootAttributes) { children }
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
    func onPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async throws -> HandlerOutcome) -> Self {
        var copy = self
        copy.onPageChange = handler
        return copy
    }

    /// attach a rows-per-page change handler; receives the new size.
    func onRowsPerPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async throws -> HandlerOutcome) -> Self {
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
        // `timeline__event--done` has no rule in the sheet: the 1.x `done` case
        // forwarded the pattern, and the shared `StepStatus` keeps that door.
        switch status {
            case .pending: return ""
            case .current: return SheetClass.timelineEventCurrent.css
            case .completed: return SheetClass.timelineEventCompleted.css
            case .done: return SheetClass("timeline__event--done").css
            case .error: return SheetClass.timelineEventError.css
        }
    }

    public init(events: [Event], orientation: Axis = .vertical) {
        self.events = events
        self.orientation = orientation
    }

    public var body: some View {
        return Element(.div, [.class(ClassName(Self.classFor(orientation)))]) {
            for event in events {
                let statusClass = Self.classFor(event.status)
                let statusCls = statusClass.isEmpty ? "" : " \(statusClass)"
                Element(.div, [.class(ClassName(SheetClass.timelineEvent.css + statusCls))]) {
                    Element(.span, [.sheetClass(SheetClass.timelineDot)]) { EmptyView() }
                    Element(.span, [.sheetClass(SheetClass.timelineTime)]) { Text(event.time) }
                    Element(.div, [.sheetClass(SheetClass.timelineTitle)]) { Text(event.title) }
                    if let desc = event.desc {
                        Element(.div, [.sheetClass(SheetClass.timelineDesc)]) { Text(desc) }
                    }
                }
            }
        }
    }
}

// MARK: - WebUI Tree
/// A recursive node tree with rotating carets, leaf indicators, icons,
/// and row selection. Open/closed state and selection are rendered from
/// the passed-in state (server-driven, like the interactive table); row
/// elements carry stable `id`s when a base `id` is provided.
/// Renders `.tree`.
///
/// the node identity is the caller's own type (`ID`): `Node.id`, `expanded`,
/// `selected` and the typed toggle handler speak it, so an expansion set can
/// only name a node the tree renders. the row ids fold `{base}-node-{id}`
/// from ``renderedID(_:)``'s readable spelling.
public struct WebUITree<ID: Hashable & Sendable>: View {
    public struct Node: Sendable {
        public let id: ID
        public let label: String
        public let icon: IconName?
        public let children: [Node]?

        public init(id: ID, label: String, icon: IconName? = nil, children: [Node]? = nil) {
            self.id = id
            self.label = label
            self.icon = icon
            self.children = children
        }
    }

    public let nodes: [Node]
    public let id: String?
    public let expanded: Set<ID>
    public let selected: ID?
    /// node toggle / select click: `(me, nodeID)` — the clicked row's typed
    /// identity, decoded from the rooted `{id}-node-{node}` control id, so a
    /// page never parses the suffix itself. `nil` renders the tree statically.
    public let onToggle: (@Sendable (ElementRef, ID) async throws -> HandlerOutcome)?

    public init(
        nodes: [Node],
        id: String? = nil,
        expanded: Set<ID> = [],
        selected: ID? = nil,
        onToggle: (@Sendable (ElementRef, ID) async throws -> HandlerOutcome)? = nil
    ) {
        self.nodes = nodes
        self.id = id
        self.expanded = expanded
        self.selected = selected
        self.onToggle = onToggle
    }

    public var body: some View {
        let interactive = onToggle != nil && id != nil
        // every row is a child of one identity: `{id}` roots the tree, its
        // node group is `{id}-node`, and each row adds the node's rendered
        // spelling. the handler inverts exactly that fold, so the row it
        // dispatches for is the row the attribute named.
        let root = id.map { ExtrasIdentity.readable($0) }
        let nodeGroup = root.map { $0.child("node") }
        var attributes: [ElementAttribute] = [
            .class(ClassName(interactive ? "tree tree--interactive" : "tree")),
            .role(.tree),
        ]
        if let root {
            attributes.append(root.idAttribute)
        }
        if let onToggle, let id = id, let root, let nodeGroup {
            // the container handler decodes the clicked row's control id back
            // into the typed node identity: every row id is rooted at this
            // tree's own id, so the suffix after `{id}-node-` is the node's
            // rendered spelling, and the node whose spelling matches is the
            // node the handler receives.
            let prefix = nodeGroup.spelling + "-"
            let handler: OutcomeHandler = { event in
                guard let target = event.targetID, target.hasPrefix(prefix) else { return .fragments([]) }
                let suffix = String(target.dropFirst(prefix.count))
                guard let node = Self.findNode(in: nodes, spelling: suffix) else { return .fragments([]) }
                return try await onToggle(ElementRef.stable(id), node.id)
            }
            attributes.append(contentsOf: root.wiring(.click, handler))
        }
        return Element(.div, attributes) {
            for node in nodes { renderNode(node, level: 1, interactive: interactive, nodeGroup: nodeGroup) }
        }
    }

    /// the node whose rendered spelling matches `spelling`, depth-first in
    /// render order — the inverse of the derived row id.
    private static func findNode(in nodes: [Node], spelling: String) -> Node? {
        for node in nodes {
            if renderedID(node.id) == spelling { return node }
            if let children = node.children, let found = findNode(in: children, spelling: spelling) {
                return found
            }
        }
        return nil
    }

    private func renderNode(_ node: Node, level: Int, interactive: Bool, nodeGroup: ExtrasIdentity?) -> ViewNode {
        let hasChildren = !(node.children?.isEmpty ?? true)
        let isOpen = hasChildren && expanded.contains(node.id)
        let nodeCls = isOpen ? "tree__node tree__node--open" : "tree__node"
        let rowCls = selected == node.id ? "tree__row tree__row--selected" : "tree__row"
        let caretCls = hasChildren ? "tree__caret" : "tree__caret tree__caret--leaf"

        var nodeAttributes: [ElementAttribute] = [.class(ClassName(nodeCls))]
        if hasChildren { nodeAttributes.append(.role(.group)) }

        var rowAttributes: [ElementAttribute] = [.class(ClassName(rowCls))]
        if let nodeGroup {
            rowAttributes.append(nodeGroup.child(spelling: renderedID(node.id)).idAttribute)
        }
        rowAttributes.append(.role(.treeitem))
        rowAttributes.append(.aria([.level(level)]))
        if hasChildren {
            rowAttributes.append(.aria([.expanded(isOpen ? .yes : .no)]))
        }
        if interactive {
            rowAttributes.append(.tabindex(0))
        }

        return Element(.div, nodeAttributes) {
            Element(.div, rowAttributes) {
                Element(.span, [.class(ClassName(caretCls))]) { EmptyView() }
                if let icon = node.icon {
                    Element(.span, [.class("tree__icon fill-slot")]) { WebUIIcon(icon, size: .slot) }
                }
                Element(.span, [.sheetClass(SheetClass.treeLabel)]) { Text(node.label) }
            }
            if let children = node.children, !children.isEmpty {
                Element(.div, [.sheetClass(SheetClass.treeChildren)]) {
                    for child in children { renderNode(child, level: level + 1, interactive: interactive, nodeGroup: nodeGroup) }
                }
            }
        }.viewNode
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

    public var body: some View {
        let all = items + [current]
        let sep: String = slash ? "/" : "›"
        // the trail's segments and its ellipsis are children of one identity:
        // `{id}-item-{n}` and `{id}-ellipsis`, derived rather than assembled.
        let controls = id.map { ExtrasIdentity.readable($0) }

        // which segments render as links (head), which are collapsed into
        // the ellipsis, which render as the tail
        let collapsed = collapse && all.count > maxItems
        let headCount = collapsed ? 1 : all.count - 1
        // the tail always carries the current segment: the last two entries
        // when collapsed (last link + current), and just the current otherwise —
        // a zero-length tail dropped the current entirely on every short trail.
        let tailCount = collapsed ? 2 : 1

        func itemView(_ item: Item, index: Int, isCurrent: Bool) -> ViewNode {
            if isCurrent {
                return Element(.span, [
                    .class("breadcrumb__item breadcrumb__item--current"),
                    .aria([.current(.page)]),
                ]) { Text(item.label) }.viewNode
            }
            var attributes: [ElementAttribute] = [.sheetClass(SheetClass.breadcrumbItem)]
            if let controls { attributes.append(controls.child("item", index).idAttribute) }
            if let href = item.href {
                // canonical URL policy: a blocked scheme degrades to plain
                // text (never an href) — mirrors the Link/Image primitives.
                guard let safe = sanitizeURL(href) else {
                    return Element(.span, attributes) { Text(item.label) }.viewNode
                }
                attributes.append(.href(safe))
                return Element(.a, attributes) { Text(item.label) }.viewNode
            }
            return Element(.span, attributes) { Text(item.label) }.viewNode
        }
        func separatorView() -> ViewNode {
            Element(.span, [.sheetClass(SheetClass.breadcrumbSeparator), .aria([.hidden(.yes)])]) { Text(sep) }.viewNode
        }

        var ellipsisAttributes: [ElementAttribute] = [.type("button"), .sheetClass(SheetClass.breadcrumbEllipsis)]
        if let controls { ellipsisAttributes.append(controls.child("ellipsis").idAttribute) }
        ellipsisAttributes.append(.aria([.label(RenderContext.currentStrings.showOmittedItems)]))

        return Element(.nav, [
            .class(ClassName(SheetClass.breadcrumb.css + (slash ? " " + SheetClass.breadcrumbSlash.css : ""))),
            .aria([.label(RenderContext.currentStrings.breadcrumb)]),
        ]) {
            // head (links)
            for i in 0..<headCount {
                itemView(all[i], index: i, isCurrent: false)
                separatorView()
            }
            // collapsed middle
            if collapsed {
                Element(.button, ellipsisAttributes) { Text("…") }
                separatorView()
            }
            // tail (last N−1 as links, final as current)
            let tailStart = all.count - tailCount
            for i in 0..<tailCount {
                let idx = tailStart + i
                let isCurrent = idx == all.count - 1
                itemView(all[idx], index: idx, isCurrent: isCurrent)
                if !isCurrent { separatorView() }
            }
        }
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

    public var body: some View {
        return Element(.dl, [.sheetClass(SheetClass.listDesc)]) {
            for item in items {
                Element(.dt) { Text(item.term) }
                Element(.dd) { Text(item.detail) }
            }
        }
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

    /// the sheet token for this ratio. the enum's raw values are the 1.x class
    /// fragments (`aspect--16-9` and the older `aspect--3x4` spellings), so the
    /// token is the typed spelling of the same rule.
    private var sheetToken: SheetClass {
        switch ratio {
            case .wide: return SheetClass.aspect219
            case .standard: return SheetClass.aspect169
            case .photo: return SheetClass.aspect43
            case .square: return SheetClass.aspect11
            case .portrait: return SheetClass.aspect3x4
            case .tall: return SheetClass.aspect9x16
        }
    }

    public init(_ ratio: Ratio = .standard, label: String? = nil) {
        self.ratio = ratio
        self.label = label
    }

    public var body: some View {
        return Element(.div, [.class(ClassName(SheetClass.aspect.css + " " + sheetToken.css))]) {
            if let label {
                Element(.span, [.sheetClass(SheetClass.aspectLabel)]) { Text(label) }
            }
        }
    }
}

// MARK: - Typed identity doors
//
// every control in this file that names its root with a `String?` id also takes
// the two typed spellings of that id: a `DOMTarget` (an enum case, an
// `@IDScope` target, a `MintedDOMTarget`) and a declaration-site `ElementID`.
// the doors forward to the string initializer with the identity's own
// `i-<8 base36>` spelling, so a component's `id=`, the `for=` an input's label
// points at, and the `data-component-id` its handler routes under all come from
// one symbol instead of three copies of one string.
//
// `ElementID` is not a `DOMTarget` (conforming it would make every
// `init(id:)` overload pair ambiguous), which is why each component carries
// both doors rather than one generic one.

public extension WebUICard {
	/// the typed door for the action-bearing card.
	init(
		elevation: Elevation? = .elevated,
		interactive: Bool = false,
		horizontal: Bool = false,
		hover: Bool = false,
		compact: Bool = false,
		disabled: Bool = false,
		id: some DOMTarget,
		eyebrow: String? = nil,
		title: String? = nil,
		description: String? = nil,
		headerIcon: IconName? = nil,
		media: IconName? = nil,
		mediaBadge: String? = nil,
		text: String? = nil,
		footerMeta: String? = nil,
		@ViewBuilder actions: () -> ViewNode,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			elevation: elevation,
			interactive: interactive,
			horizontal: horizontal,
			hover: hover,
			compact: compact,
			disabled: disabled,
			id: id.idToken,
			eyebrow: eyebrow,
			title: title,
			description: description,
			headerIcon: headerIcon,
			media: media,
			mediaBadge: mediaBadge,
			text: text,
			footerMeta: footerMeta,
			actions: actions,
			content: content
		)
	}

	/// the typed door for the action-bearing card, named by a declaration site.
	init(
		elevation: Elevation? = .elevated,
		interactive: Bool = false,
		horizontal: Bool = false,
		hover: Bool = false,
		compact: Bool = false,
		disabled: Bool = false,
		id: ElementID,
		eyebrow: String? = nil,
		title: String? = nil,
		description: String? = nil,
		headerIcon: IconName? = nil,
		media: IconName? = nil,
		mediaBadge: String? = nil,
		text: String? = nil,
		footerMeta: String? = nil,
		@ViewBuilder actions: () -> ViewNode,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			elevation: elevation,
			interactive: interactive,
			horizontal: horizontal,
			hover: hover,
			compact: compact,
			disabled: disabled,
			id: id.domID,
			eyebrow: eyebrow,
			title: title,
			description: description,
			headerIcon: headerIcon,
			media: media,
			mediaBadge: mediaBadge,
			text: text,
			footerMeta: footerMeta,
			actions: actions,
			content: content
		)
	}

	/// the typed door for the plain card.
	init(
		elevation: Elevation? = .elevated,
		interactive: Bool = false,
		horizontal: Bool = false,
		hover: Bool = false,
		compact: Bool = false,
		disabled: Bool = false,
		id: some DOMTarget,
		eyebrow: String? = nil,
		title: String? = nil,
		description: String? = nil,
		headerIcon: IconName? = nil,
		media: IconName? = nil,
		mediaBadge: String? = nil,
		text: String? = nil,
		footerMeta: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			elevation: elevation,
			interactive: interactive,
			horizontal: horizontal,
			hover: hover,
			compact: compact,
			disabled: disabled,
			id: id.idToken,
			eyebrow: eyebrow,
			title: title,
			description: description,
			headerIcon: headerIcon,
			media: media,
			mediaBadge: mediaBadge,
			text: text,
			footerMeta: footerMeta,
			content: content
		)
	}

	/// the typed door for the plain card, named by a declaration site.
	init(
		elevation: Elevation? = .elevated,
		interactive: Bool = false,
		horizontal: Bool = false,
		hover: Bool = false,
		compact: Bool = false,
		disabled: Bool = false,
		id: ElementID,
		eyebrow: String? = nil,
		title: String? = nil,
		description: String? = nil,
		headerIcon: IconName? = nil,
		media: IconName? = nil,
		mediaBadge: String? = nil,
		text: String? = nil,
		footerMeta: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			elevation: elevation,
			interactive: interactive,
			horizontal: horizontal,
			hover: hover,
			compact: compact,
			disabled: disabled,
			id: id.domID,
			eyebrow: eyebrow,
			title: title,
			description: description,
			headerIcon: headerIcon,
			media: media,
			mediaBadge: mediaBadge,
			text: text,
			footerMeta: footerMeta,
			content: content
		)
	}
}

public extension WebUIToast {
	/// the typed door: the toast's root id is the identity its dismiss handler
	/// receives as `me`.
	init(
		tone: Tone = .info,
		message: String,
		id: some DOMTarget,
		dismissible: Bool = true
	) {
		self.init(tone: tone, message: message, id: id.idToken, dismissible: dismissible)
	}

	/// the typed door for a declaration-site identity.
	init(
		tone: Tone = .info,
		message: String,
		id: ElementID,
		dismissible: Bool = true
	) {
		self.init(tone: tone, message: message, id: id.domID, dismissible: dismissible)
	}
}

public extension WebUIPagination {
	/// the typed door: the id prefix every routed control is derived from is the
	/// identity's spelling, so no call site composes `-prev`, `-next`, `-page-N`.
	init(
		page: Int,
		pages: Int,
		id: some DOMTarget,
		rowsPerPage: Int? = nil,
		rowsPerPageOptions: [Int] = [10, 25, 50, 100]
	) {
		self.init(
			page: page,
			pages: pages,
			id: id.idToken,
			rowsPerPage: rowsPerPage,
			rowsPerPageOptions: rowsPerPageOptions
		)
	}

	/// the typed door for a declaration-site identity.
	init(
		page: Int,
		pages: Int,
		id: ElementID,
		rowsPerPage: Int? = nil,
		rowsPerPageOptions: [Int] = [10, 25, 50, 100]
	) {
		self.init(
			page: page,
			pages: pages,
			id: id.domID,
			rowsPerPage: rowsPerPage,
			rowsPerPageOptions: rowsPerPageOptions
		)
	}
}
