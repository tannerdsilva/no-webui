import WebUI

// MARK: - SwiftUI controls bridge
//
// the twenty controls the SwiftUI surface was missing, each emitting the
// design-system sheet's own classes — the classes the `WebUI*` twins already
// shipped. every control here is byte-compatible with the twin it replaces:
// the twin's renderer moved in whole, so a deprecated twin forwards to one of
// these and the client receives the identical bytes.
//
// the hard css boundary holds: a control names only a class
// `designer/assets/design-system.css` declares. where the plan's table named a
// class the sheet never declared (`.toolbar`, `.media`, `.virtual-list`,
// `.list-view`, `.list-item`, `.circular-progress`, `.toggle-group`, `.nav`),
// this file uses the declared class that already backs the same visual —
// `.navbar__actions`, `.skeleton`, `.list`, `.list__item`, `.ring`, `.toggle`,
// `.navbar` — and the doc comment on the control says so.
//
// these live in `WebUIDesignSystem` rather than `WebUI` because they depend on
// the sheet's token vocabulary (`ControlSize`, `Tone`, the icon catalog). the
// `WebUI` module is the sheet-agnostic core.

// MARK: - Stepper

/// a numeric stepper with a decrement and an increment button.
///
/// the bytes are ``WebUIStepper``'s: `<div class="stepper">` around two
/// `stepper__btn` buttons and the `stepper__value` readout. `title` is the
/// accessible name of the button pair; the twin's localized "Stepper" label is
/// kept when no title is given.
public struct Stepper: View {
	/// the value the readout shows.
	public let value: Int
	/// the accessible name of the group.
	public let title: String?
	public var size: ControlSize
	/// stable container id; when set with `onChange` the +/− buttons
	/// self-wire (`targetId == "<id>-inc" | "<id>-dec"`).
	public let id: String?
	public let onChange: EventHandler?

	/// this component's own class for a shared size — the sheet's bytes are
	/// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
	private static func classFor(_ size: ControlSize) -> String {
		switch size {
			case .sm: return " stepper--sm"
			case .md: return ""
			case .lg: return " stepper--lg"
			case .xl: return " stepper--xl"
		}
	}

	/// the twin's shape: a value, a size, an optional routing pair.
	public init(_ value: Int, size: ControlSize = .md, id: String? = nil, onChange: EventHandler? = nil) {
		self.value = value
		self.title = nil
		self.size = size
		self.id = id
		self.onChange = onChange
	}

	/// choose the sheet's shared size axis: `sm` and `lg` take the family's own
	/// modifier class, `md` is the unstyled base.
	public func controlSize(_ size: ControlSize) -> Stepper {
		var copy = self
		copy.size = size
		return copy
	}

	/// swiftui's spelling: a title, the value, and the range it walks. the
	/// range is advisory on the server — the browser owns the increment.
	public init(
		_ title: String,
		value: Int,
		in _: ClosedRange<Int> = Int.min...Int.max,
		size: ControlSize = .md,
		id: String? = nil,
		onChange: EventHandler? = nil
	) {
		self.value = value
		self.title = title
		self.size = size
		self.id = id
		self.onChange = onChange
	}

	public func render(into buffer: inout HTMLBuffer) {
		let attrs: String
		if let id, let onChange {
			attrs = wiredControlAttributes(id: id, event: .click, handler: onChange)
		} else {
			attrs = ""
		}
		let decID = id.map { " id=\"\(htmlEscape("\($0)-dec"))\"" } ?? ""
		let incID = id.map { " id=\"\(htmlEscape("\($0)-inc"))\"" } ?? ""
		let groupLabel = title ?? RenderContext.currentStrings.stepper
		var html = "<div class=\"stepper\(Self.classFor(size))\"\(attrs)" + Aria.attributes([.label(groupLabel)], role: .group) + ">"
		html += "<button class=\"stepper__btn\"\(decID)" + Aria.label(RenderContext.currentStrings.decrease).render() + ">−</button>"
		html += "<span class=\"stepper__value\">\(value)</span>"
		html += "<button class=\"stepper__btn\"\(incID)" + Aria.label(RenderContext.currentStrings.increase).render() + ">+</button>"
		html += "</div>"
		buffer.append(html)
	}
}

// MARK: - ProgressView

/// a progress indicator: a linear bar by default, a ring under
/// `.progressViewStyle(.circular)`.
///
/// the linear form's bytes are ``WebUIProgress``'s (`progress`, the tone class,
/// the size class, `progress__bar` with an inline width). the circular form's
/// bytes are ``WebUICircularProgress``'s (`ring`, `ring__track`, `ring__fill`,
/// the 36-unit viewBox). the sheet declares `.ring`, not `.circular-progress`,
/// so the ring is the circular spelling.
public struct ProgressView: View {
	/// which of the two renderers this view uses.
	public enum Shape: Sendable {
		case linear
		case circular
	}

	/// completion in 0...1 (clamped).
	public let value: Double
	public let tone: Tone
	/// the linear form's inline percentage label.
	public let showLabel: Bool
	public let size: ControlSize
	/// the circular form's centre label.
	public let label: String?
	/// the circular form's muted second line.
	public let sublabel: String?
	public let indeterminate: Bool
	/// accessible name for the ring's `progressbar` role.
	public let ariaLabel: String
	/// the renderer; `.linear` is the default.
	public var shape: Shape
	/// the size `.controlSize(_:)` selected, when it did.
	public var sizeOverride: ControlSize?

	/// the effective size: the modifier's choice, else the init's.
	private var effectiveSize: ControlSize { sizeOverride ?? size }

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

	/// the linear ring class for the circular renderer — the sheet's own four
	/// fragments; `md` is the empty string, as the twin shipped it.
	private static func ringClassFor(_ size: ControlSize) -> String {
		switch size {
			case .sm: return "ring--sm"
			case .md: return ""
			case .lg: return "ring--lg"
			case .xl: return "ring--xl"
		}
	}

	/// the circular tone class — `primary` is the empty string, as the twin shipped it.
	private static func ringToneClassFor(_ tone: Tone) -> String {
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

	/// the twin's shape: a value, a tone, an optional inline label, a size.
	public init(value: Double, tone: Tone = .primary, showLabel: Bool = false, size: ControlSize = .md) {
		self.value = min(max(value, 0), 1)
		self.tone = tone
		self.showLabel = showLabel
		self.size = size
		self.label = nil
		self.sublabel = nil
		self.indeterminate = false
		self.ariaLabel = "progress"
		self.shape = .linear
		self.sizeOverride = nil
	}

	/// the ring's shape: value, centre label and sublabel, tone, size,
	/// indeterminate state, accessible name.
	public init(
		value: Double,
		label: String? = nil,
		sublabel: String? = nil,
		tone: Tone = .primary,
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
		self.showLabel = false
		self.shape = .circular
		self.sizeOverride = nil
	}

	/// choose the circular renderer. a concrete member, so the shape changes
	/// rather than a class token landing on the linear root.
	public func progressViewStyle(_: CircularProgressViewStyle) -> ProgressView {
		var copy = self
		copy.shape = .circular
		return copy
	}

	/// choose the linear renderer.
	public func progressViewStyle(_: LinearProgressViewStyle) -> ProgressView {
		var copy = self
		copy.shape = .linear
		return copy
	}

	public func render(into buffer: inout HTMLBuffer) {
		switch shape {
			case .linear: renderLinear(into: &buffer)
			case .circular: renderCircular(into: &buffer)
		}
	}

	/// choose the sheet's shared size axis: `sm` and `lg` take the family's own
	/// modifier class, `md` is the unstyled base.
	public func controlSize(_ size: ControlSize) -> ProgressView {
		var copy = self
		copy.sizeOverride = size
		return copy
	}

	private func renderLinear(into buffer: inout HTMLBuffer) {
		let classes = "progress \(Self.classFor(tone)) \(Self.classFor(effectiveSize))"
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

	private func renderCircular(into buffer: inout HTMLBuffer) {
		let clamped = value < 0 ? 0 : (value > 1 ? 1 : value)
		var classes = ["ring"]
		if !Self.ringClassFor(effectiveSize).isEmpty { classes.append(Self.ringClassFor(effectiveSize)) }
		let toneClass = Self.ringToneClassFor(tone)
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

// MARK: - Gauge

/// a labelled measurement: the value as a `stat` readout over a thin
/// `progress` bar. the sheet declares both families, so the gauge composes
/// them instead of inventing a token.
public struct Gauge: View {
	/// the label above the reading.
	public let title: String
	/// completion in 0...1 (clamped).
	public let value: Double
	public let tone: Tone
	/// the right-hand reading; defaults to the percentage.
	public let display: String?

	public init(_ title: String, value: Double, tone: Tone = .primary, display: String? = nil) {
		self.title = title
		self.value = min(max(value, 0), 1)
		self.tone = tone
		self.display = display
	}

	public func render(into buffer: inout HTMLBuffer) {
		let pct = Int(value * 100)
		let toneClass: String
		switch tone {
			case .neutral: toneClass = "progress--neutral"
			case .primary: toneClass = "progress--primary"
			case .secondary: toneClass = "progress--secondary"
			case .info: toneClass = "progress--info"
			case .success: toneClass = "progress--success"
			case .warning: toneClass = "progress--warning"
			case .danger: toneClass = "progress--danger"
		}
		var html = "<div class=\"stat\">"
		html += "<div class=\"stat__row\">"
		html += "<span class=\"stat__label\">\(htmlEscape(title))</span>"
		html += "<span class=\"stat__value\">\(htmlEscape(display ?? "\(pct)%"))</span>"
		html += "</div>"
		html += "<div class=\"progress \(toneClass) progress--md\"" + Aria.attributes([.valuenow(pct), .valuemin(0), .valuemax(100)], role: .progressbar) + ">"
		html += "<div class=\"progress__bar\" style=\"width: \(pct)%\"></div>"
		html += "</div></div>"
		buffer.append(html)
	}
}

// MARK: - DatePicker

/// a compact day-grid date picker: a month header with previous/next buttons,
/// a weekday row and one button per day. the bytes are ``WebUIDatePicker``'s.
public struct DatePicker: View {
	/// one day cell's state, as the caller computed it.
	public struct Day: Sendable {
		public let num: Int
		public let muted: Bool
		public let disabled: Bool
		public let selected: Bool
		public let today: Bool
		public let rangeStart: Bool
		public let rangeEnd: Bool
		public let inRange: Bool
		public init(_ num: Int, muted: Bool = false, disabled: Bool = false, selected: Bool = false,
		            today: Bool = false, rangeStart: Bool = false, rangeEnd: Bool = false, inRange: Bool = false) {
			self.num = num; self.muted = muted; self.disabled = disabled; self.selected = selected
			self.today = today; self.rangeStart = rangeStart; self.rangeEnd = rangeEnd; self.inRange = inRange
		}
	}
	public let month: String
	public let weekdays: [String]
	public let days: [Day]
	/// stable component id — the routing anchor; also prefixes child day ids.
	public let id: String?
	public let onChange: EventHandler?

	public init(month: String, weekdays: [String] = ["S", "M", "T", "W", "T", "F", "S"], days: [Day],
	            id: String? = nil, onChange: EventHandler? = nil) {
		self.month = month; self.weekdays = weekdays; self.days = days
		self.id = id; self.onChange = onChange
	}

	public func render(into buffer: inout HTMLBuffer) {
		let attrs = id.map { wiredControlAttributes(id: $0, event: .click, handler: onChange) } ?? ""
		var html = "<div class=\"date-picker\"\(attrs)>"
		html += "<div class=\"date-picker__header\"><button class=\"date-picker__nav\"" + Aria.label(RenderContext.currentStrings.previous).render() + ">‹</button>"
		html += "<div class=\"date-picker__month\">\(htmlEscape(month))</div>"
		html += "<button class=\"date-picker__nav\"" + Aria.label(RenderContext.currentStrings.next).render() + ">›</button></div>"
		html += "<div class=\"date-picker__grid\">"
		for wd in weekdays { html += "<div class=\"date-picker__weekday\">\(htmlEscape(wd))</div>" }
		for (i, day) in days.enumerated() {
			var cls = "date-picker__day"
			if day.muted { cls += " date-picker__day--muted" }
			if day.disabled { cls += " date-picker__day--disabled" }
			if day.selected { cls += " date-picker__day--selected" }
			if day.today { cls += " date-picker__day--today" }
			if day.rangeStart { cls += " date-picker__day--range-start" }
			if day.rangeEnd { cls += " date-picker__day--range-end" }
			if day.inRange { cls += " date-picker__day--in-range" }
			let dayID = id.map { " id=\"\(htmlEscape($0))-day-\(i)\"" } ?? ""
			html += "<button class=\"\(cls)\"\(dayID)\(day.disabled ? " disabled" : "")>\(day.num)</button>"
		}
		html += "</div></div>"
		buffer.append(html)
	}
}

// MARK: - ColorPicker

/// a colour input: the sheet's `input` control with `type="color"`, plus the
/// `color-picker` marker the sheet styles. the value is the html `#rrggbb`
/// spelling the browser's own picker writes back.
public struct ColorPicker: View {
	/// the accessible name beside the swatch.
	public let title: String
	/// the selected colour, `#rrggbb`.
	public let value: String
	public let id: String?
	public let onChange: EventHandler?

	public init(_ title: String, value: String, id: String? = nil, onChange: EventHandler? = nil) {
		self.title = title
		self.value = value
		self.id = id
		self.onChange = onChange
	}

	public func render(into buffer: inout HTMLBuffer) {
		let attrs = id.map { wiredControlAttributes(id: $0, event: .input, handler: onChange) } ?? ""
		var html = "<input type=\"color\" class=\"input color-picker\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += " value=\"\(htmlEscape(value))\""
		html += Aria.label(title).render()
		html += attrs
		html += ">"
		buffer.append(html)
	}
}

// MARK: - TextEditor

/// a multi-line plain-text editor: the sheet's `textarea` control.
public struct TextEditor: View {
	/// the SSR text.
	public let text: String
	public let placeholder: String
	public let rows: Int
	public let id: String?
	public let onChange: EventHandler?

	public init(_ text: String, placeholder: String = "", rows: Int = 4, id: String? = nil, onChange: EventHandler? = nil) {
		self.text = text
		self.placeholder = placeholder
		self.rows = max(rows, 1)
		self.id = id
		self.onChange = onChange
	}

	public func render(into buffer: inout HTMLBuffer) {
		let attrs = id.map { wiredControlAttributes(id: $0, event: .input, handler: onChange) } ?? ""
		var html = "<textarea class=\"textarea\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += " rows=\"\(rows)\""
		if !placeholder.isEmpty { html += " placeholder=\"\(htmlEscape(placeholder))\"" }
		html += attrs
		html += ">\(htmlEscape(text))</textarea>"
		buffer.append(html)
	}
}

// MARK: - List

/// a vertical list of selectable rows. the sheet declares the `list` family
/// (`.list`, `.list__item`, `.list__item--selected`), so the control emits
/// those; the plan's `.list-view` / `.list-item` spellings are not in the sheet.
///
/// rows route a click to the single `onSelect` handler, dispatched on
/// `event.data["targetId"]`; row children are `pointer-events: none` so clicks
/// resolve to the row.
public struct List: View {
	/// one selectable row.
	public struct Item: Sendable, Equatable {
		public let id: String
		public let title: String
		public let subtitle: String?
		public let meta: String?
		public let icon: IconName?

		public init(id: String, title: String, subtitle: String? = nil, meta: String? = nil, icon: IconName? = nil) {
			self.id = id
			self.title = title
			self.subtitle = subtitle
			self.meta = meta
			self.icon = icon
		}
	}

	public let items: [Item]
	public let selectedID: String?
	public let id: String
	public let onSelect: EventHandler?

	public init(items: [Item], selectedID: String? = nil, id: String, onSelect: EventHandler? = nil) {
		self.items = items
		self.selectedID = selectedID
		self.id = id
		self.onSelect = onSelect
	}

	public func render(into buffer: inout HTMLBuffer) {
		let attrs = wiredControlAttributes(id: id, event: .click, handler: onSelect)
		var html = "<ul class=\"list\" id=\"\(htmlEscape(id))\"\(attrs)>"
		for item in items {
			let selected = item.id == selectedID ? " list__item--selected" : ""
			html += "<li class=\"list__item\(selected)\" id=\"\(htmlEscape(item.id))\">"
			if let icon = item.icon {
				html += "<span class=\"list__icon fill-slot\">"
				html += WebUIIcon(icon, size: .slot).markup.html
				html += "</span>"
			}
			html += "<span class=\"list__body\">"
			html += "<span class=\"list__title\">\(htmlEscape(item.title))</span>"
			if let subtitle = item.subtitle {
				html += "<span class=\"list__sub\">\(htmlEscape(subtitle))</span>"
			}
			html += "</span>"
			if let meta = item.meta {
				html += "<span class=\"list__meta\">\(htmlEscape(meta))</span>"
			}
			html += "</li>"
		}
		html += "</ul>"
		buffer.append(html)
	}
}

// MARK: - LazyVStack

/// a vertical stack that lays its children out in document order. the sheet
/// declares `.vstack` (the vertical stack), not the plan's `.virtual-list`.
public struct LazyVStack: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append("<div class=\"vstack\">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}

// MARK: - LazyHStack

/// a horizontal stack. the sheet declares `.hstack`.
public struct LazyHStack: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append("<div class=\"hstack\">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}

// MARK: - LazyVGrid

/// a vertical grid. the sheet declares `grid` and the `grid--2/3/4` column
/// counts; a column count outside 2...4 renders the bare `grid`.
public struct LazyVGrid: View {
	public let columns: Int
	public let children: ViewNode

	public init(columns: Int = 2, @ViewBuilder content: () -> ViewNode) {
		self.columns = columns
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		var cls = "grid"
		switch columns {
			case 2: cls += " grid--2"
			case 3: cls += " grid--3"
			case 4: cls += " grid--4"
			default: break
		}
		buffer.append("<div class=\"\(cls)\">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}

// MARK: - LazyHGrid

/// a horizontal grid — one row of cells. the sheet declares the `row` family
/// for a horizontal track, so the control emits `.row`.
public struct LazyHGrid: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append("<div class=\"row\">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}

// MARK: - NavigationStack

/// a navigation surface: the sheet's top application bar — brand, search slot,
/// links, trailing actions and the narrow-breakpoint hamburger.
///
/// the bytes are ``WebUINavbar``'s, byte for byte, so the navbar twin forwards
/// here. the plan's `.nav` is not a declared class; `.navbar` is the sheet's
/// bar and is what both the stack and ``ToolbarItem`` use.
public struct NavigationStack: View {
	/// one link in the bar.
	public struct Link: Sendable {
		public let label: String
		public let href: String
		public let active: Bool
		public init(_ label: String, href: String, active: Bool = false) {
			self.label = label; self.href = href; self.active = active
		}
	}

	/// the bar's search slot: a field plus an optional key hint.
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
	/// only when there is one.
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
		self.body = nil
	}

	/// no trailing actions: the block yields nothing, and the wrapper is absent.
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
		self.body = nil
	}

	/// the swiftui door: a bar whose whole body is the caller's content.
	public init(sticky: Bool = false, @ViewBuilder content: () -> ViewNode) {
		self.brand = nil
		self.links = []
		self.sticky = sticky
		self.search = nil
		self.mobileMenu = false
		self.mobileMenuLabel = WebUIStrings.english.menu
		self.id = nil
		self.onNavigate = nil
		self.actions = .empty
		self.hasActions = false
		self.body = content()
	}

	private var body: ViewNode?

	public func render(into buffer: inout HTMLBuffer) {
		if let body {
			buffer.append("<nav class=\"navbar\(sticky ? " navbar--sticky" : "")\">")
			body.render(into: &buffer)
			buffer.append("</nav>")
			return
		}
		let attrs: String
		if let id, let onNavigate {
			attrs = wiredControlAttributes(id: id, event: .click, handler: onNavigate)
		} else {
			attrs = ""
		}
		var html = "<nav class=\"navbar\(sticky ? " navbar--sticky" : "")\"\(attrs)>"
		if let brand {
			html += "<a class=\"navbar__brand\" href=\"/\"><span class=\"navbar__brand-mark\"></span>\(htmlEscape(brand))</a>"
		}
		if let search {
			html += "<label class=\"navbar__search\"" + AriaRole.search.render() + ">"
			html += "<input type=\"search\""
			if let sid = search.id { html += " id=\"\(htmlEscape(sid))\"" }
			html += " placeholder=\"\(htmlEscape(search.placeholder))\"" + Aria.label(search.placeholder).render() + ">"
			if let shortcut = search.shortcut { html += "<kbd>\(htmlEscape(shortcut))</kbd>" }
			html += "</label>"
		}
		if !links.isEmpty {
			html += "<div class=\"navbar__links\">"
			for (index, link) in links.enumerated() {
				let linkID = id.map { " id=\"\(htmlEscape("\($0)-link-\(index)"))\"" } ?? ""
				html += "<a class=\"navbar__link\(link.active ? " navbar__link--active" : "")\"\(linkID) href=\"\(htmlEscape(link.href))\">\(htmlEscape(link.label))</a>"
			}
			html += "</div>"
		}
		if hasActions { html += "<div class=\"navbar__actions\">" }
		buffer.append(html)
		if hasActions {
			actions.render(into: &buffer)
			buffer.append("</div>")
		}
		html = ""
		if mobileMenu {
			html += "<button class=\"navbar__hamburger\" type=\"button\"" + Aria.label(mobileMenuLabel).render() + ">"
			html += "<span></span><span></span><span></span>"
			html += "</button>"
		}
		html += "</nav>"
		buffer.append(html)
	}
}

// MARK: - NavigationLink

/// one link in a ``NavigationStack`` bar: an anchor carrying the sheet's
/// `navbar__link` class (and `--active` when it is the current page).
public struct NavigationLink: View {
	public let title: String
	public let destination: String
	public let active: Bool
	public let id: String?

	public init(_ title: String, destination: String, active: Bool = false, id: String? = nil) {
		self.title = title
		self.destination = destination
		self.active = active
		self.id = id
	}

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<a class=\"navbar__link\(active ? " navbar__link--active" : "")\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += " href=\"\(htmlEscape(destination))\""
		if active { html += Aria.current(.page).render() }
		html += ">\(htmlEscape(title))</a>"
		buffer.append(html)
	}
}

// MARK: - TabView

/// a tab list with one active panel id and an optional selection handler.
/// the bytes are ``WebUITabs``'s (`nav.tabs`, `tabs__tab`, `--active`).
///
/// the window-chrome strip (``WebUITabBar``, `.tab-bar`) is a denser surface
/// with its own close affordance; the sheet declares both families, and the
/// two do not collapse into one markup, so the bar keeps its own renderer.
public struct TabView: View {
	/// one tab: the id it selects under and its label.
	public struct Tab: Sendable {
		public let id: String
		public let label: String
		public init(id: String, label: String) {
			self.id = id
			self.label = label
		}
	}

	public let tabs: [Tab]
	public let activeTab: String
	public let id: String?
	/// tab-switch handler. receives `(me, tabID)` — `me` is the tablist root
	/// ref (the stable `id`), `tabID` the clicked tab's id.
	public var onSelect: (@Sendable (ElementRef, String) async -> [FragmentUpdate])?

	public init(
		tabs: [Tab],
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

public extension TabView {
	/// attach a tab-switch handler (fluent form; same drill as the twin's).
	func onSelect(_ handler: @escaping @Sendable (ElementRef, String) async -> [FragmentUpdate]) -> Self {
		var copy = self
		copy.onSelect = handler
		return copy
	}
}

// MARK: - DisclosureGroup

/// a native `<details>`/`<summary>` disclosure. the bytes are
/// ``WebUIDisclosure``'s (`details.disclosure`, `summary.disclosure__summary`,
/// `div.disclosure__body`).
///
/// the platform already knows how to open and close; what a patch would discard
/// is the reader's choice, so an `id` also carries `data-preserve-open` and the
/// engine restores `open` across a replace.
public struct DisclosureGroup: View {
	public let summary: String
	public let isExpanded: Bool
	/// the id the open state is remembered under; `nil` renders an uncoupled
	/// disclosure that keeps native behaviour only.
	public let id: String?
	public let children: ViewNode

	public init(_ summary: String, isExpanded: Bool = false, id: String? = nil,
	            @ViewBuilder content: () -> ViewNode) {
		self.summary = summary
		self.isExpanded = isExpanded
		self.id = id
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		Details(
			open: isExpanded,
			preserveOpen: id != nil,
			attributes: [.class(ClassName("disclosure"))] + (id.map { [.id($0)] } ?? []),
			summaryAttributes: [.class(ClassName("disclosure__summary"))],
			summary: { Text(summary) },
			content: { Div(class: ClassName("disclosure__body")) { children } }
		).viewNode.render(into: &buffer)
	}
}

// MARK: - LabeledContent

/// a labelled form row: a label (with an optional required marker, a
/// validation note and a counter on its row) above the control, and helper
/// text below it. the control is whatever the caller passes as content.
/// the bytes are ``WebUIField``'s (`field`, `field__row`, `field__label`,
/// `field__hint`, `field__count`, `field__helper`).
public struct LabeledContent: View {
	public enum Note: String, Sendable {
		case neutral = ""
		case error = "field__hint--error"
		case success = "field__hint--success"
	}

	public let label: String?
	/// associates the label with the control (`for=`).
	public let controlID: String?
	public let required: Bool
	/// inline note on the label row.
	public let note: String?
	public let noteKind: Note
	/// right-aligned counter on the label row, e.g. "12 / 80".
	public let count: String?
	/// helper text under the control; tinted when `helperIsError`.
	public let helper: String?
	public let helperIsError: Bool
	public let children: ViewNode

	public init(
		label: String? = nil,
		controlID: String? = nil,
		required: Bool = false,
		note: String? = nil,
		noteKind: Note = .neutral,
		count: String? = nil,
		helper: String? = nil,
		helperIsError: Bool = false,
		@ViewBuilder content: () -> ViewNode
	) {
		self.label = label
		self.controlID = controlID
		self.required = required
		self.note = note
		self.noteKind = noteKind
		self.count = count
		self.helper = helper
		self.helperIsError = helperIsError
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<div class=\"field\">"
		if label != nil || note != nil || count != nil {
			html += "<div class=\"field__row\">"
			if let label {
				html += "<label class=\"field__label\(required ? " field__label--required" : "")\""
				if let controlID { html += " for=\"\(htmlEscape(controlID))\"" }
				html += ">\(htmlEscape(label))</label>"
			}
			if let note {
				html += "<span class=\"field__hint\(noteKind.rawValue.isEmpty ? "" : " " + noteKind.rawValue)\">\(htmlEscape(note))</span>"
			}
			if let count {
				html += "<span class=\"field__count\">\(htmlEscape(count))</span>"
			}
			html += "</div>"
		}
		buffer.append(html)
		children.render(into: &buffer)
		var tail = ""
		if let helper {
			tail += "<span class=\"field__helper\(helperIsError ? " field__helper--error" : "")\">\(htmlEscape(helper))</span>"
		}
		tail += "</div>"
		buffer.append(tail)
	}
}

// MARK: - ControlGroup

/// a joined group of controls: the sheet's `button-group` container with the
/// group role. the bytes are ``WebUIButtonGroup``'s.
public struct ControlGroup: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append("<div class=\"button-group\"" + AriaRole.group.render() + ">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}

// MARK: - AsyncImage

/// a remote image: the sheet's `skeleton` placeholder shape inside an `aspect`
/// frame, so the layout settles before the bytes arrive.
///
/// the plan names `.media`, which the sheet does not declare; `.skeleton` and
/// `.aspect` are the declared loading pair.
public struct AsyncImage: View {
	/// the frame the image settles into.
	public enum Aspect: String, Sendable {
		case square = "aspect--1-1"
		case widescreen = "aspect--16-9"
		case standard = "aspect--4-3"
	}

	public let url: String
	public let alt: String
	public let aspect: Aspect

	public init(_ url: String, alt: String = "", aspect: Aspect = .widescreen) {
		self.url = url
		self.alt = alt
		self.aspect = aspect
	}

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<div class=\"aspect \(aspect.rawValue)\">"
		html += "<img class=\"skeleton skeleton--rect\" src=\"\(htmlEscape(url))\" alt=\"\(htmlEscape(alt))\" loading=\"lazy\">"
		html += "</div>"
		buffer.append(html)
	}
}

// MARK: - VideoPlayer

/// a video surface: the sheet's `skeleton` loading shape on the `video`
/// element itself. the plan names `.media`, which the sheet does not declare.
public struct VideoPlayer: View {
	public let src: String
	public let controls: Bool
	public let aspect: AsyncImage.Aspect

	public init(_ src: String, controls: Bool = true, aspect: AsyncImage.Aspect = .widescreen) {
		self.src = src
		self.controls = controls
		self.aspect = aspect
	}

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<div class=\"aspect \(aspect.rawValue)\">"
		html += "<video class=\"skeleton skeleton--rect\" src=\"\(htmlEscape(src))\""
		if controls { html += " controls" }
		html += "></video></div>"
		buffer.append(html)
	}
}

// MARK: - ToolbarItem

/// one item of a bar's trailing action slot. the sheet has no `.toolbar`
/// class — the declared bar action container is `.navbar__actions`, so that is
/// the wrapper this control emits.
public struct ToolbarItem: View {
	/// which end of the bar the item belongs to. the sheet declares one action
	/// slot; both placements share it, so the class tokens are identical.
	public enum Placement: Sendable {
		case leading
		case trailing
	}

	public let placement: Placement
	public let children: ViewNode

	public init(placement: Placement = .trailing, @ViewBuilder content: () -> ViewNode) {
		self.placement = placement
		self.children = content()
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append("<div class=\"navbar__actions\"" + AriaRole.group.render() + ">")
		children.render(into: &buffer)
		buffer.append("</div>")
	}
}
