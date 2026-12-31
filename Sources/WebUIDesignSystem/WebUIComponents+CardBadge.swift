import Logging
import WebUI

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
	/// the heading rank the title renders at. `nil` keeps the legacy `<div>`
	/// title; a level renders the same class on a real `<h2>`/`<h3>` heading so
	/// the page keeps an outline.
	public let headingLevel: HeadingLevel?
	/// an opening lead paragraph above the body's own content. `nil` renders
	/// nothing, so the body's bytes are the ones the card always shipped.
	public let lead: String?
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
		self.headingLevel = headingLevel
		self.lead = lead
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
		self.headingLevel = headingLevel
		self.lead = lead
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
							if let headingLevel {
								Heading(title, level: headingLevel, class: ClassName(SheetClass.cardTitle.css))
							} else {
								Element(.div, [.sheetClass(SheetClass.cardTitle)]) { Text(title) }
							}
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
				if let lead {
					Element(.p, [.sheetClass(SheetClass.cardDesc)]) { Text(lead) }
				}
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
/// one tab of a `TabView`: the id it selects under and the label it shows.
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

// MARK: - Typed identity doors
//
// every control in this module that names its root with a `String?` id also takes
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
			headingLevel: headingLevel,
			lead: lead,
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
			headingLevel: headingLevel,
			lead: lead,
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
			headingLevel: headingLevel,
			lead: lead,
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
		headingLevel: HeadingLevel? = nil,
		lead: String? = nil,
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
			headingLevel: headingLevel,
			lead: lead,
			content: content
		)
	}
}
