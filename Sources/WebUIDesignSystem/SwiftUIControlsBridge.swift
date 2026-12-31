import WebUI

// MARK: - SwiftUI controls bridge
//
// the twenty controls the SwiftUI surface was missing, each emitting the
// design-system sheet's own classes — the classes the retired `WebUI*` twins
// already shipped. every control here is byte-compatible with the twin it
// replaced: the twin's renderer moved in whole, so the client receives the
// identical bytes.
//
// each control's body is built from arena nodes: the element layer carries the
// typed attribute bag, so a class, an id, a routing pair and an aria state
// reach the tag through the same merge-and-serialize path the rest of the
// framework uses. the attribute order each renderer emitted is preserved
// exactly, because that order is the served-byte contract.
//
// the one fragment the element vocabulary cannot frame is the ring's `<svg>`:
// `Tag` excludes the svg namespace by decision (D1), so it rides
// `TrustedMarkup(_:from: .icon)` — the same door `WebUIStat` and `WebUITable`
// use for their geometry — and holds only static geometry plus a computed
// numeric offset.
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
/// the bytes are the retired stepper twin's: `<div class="stepper">` around two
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
	public let onChange: OutcomeHandler?

	/// this component's own class for a shared size — the sheet's bytes are
	/// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
	private static func classFor(_ size: ControlSize) -> String {
		var classes = SheetClass.stepper.css
		switch size {
			case .sm: classes += " " + SheetClass.stepperSm.css
			case .md: break
			case .lg: classes += " " + SheetClass.stepperLg.css
			case .xl: classes += " " + SheetClass.stepperXl.css
		}
		return classes
	}

	/// the twin's shape: a value, a size, an optional routing pair.
	public init(_ value: Int, size: ControlSize = .md, id: String? = nil, onChange: OutcomeHandler? = nil) {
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
		onChange: OutcomeHandler? = nil
	) {
		self.value = value
		self.title = title
		self.size = size
		self.id = id
		self.onChange = onChange
	}

	/// one button's attributes, in the order the renderer emitted them:
	/// the class, the derived id, the accessible name.
	private func buttonAttributes(_ suffix: String, label: String) -> [ElementAttribute] {
		var attributes: [ElementAttribute] = [.sheetClass(SheetClass.stepperBtn)]
		if let id { attributes.append(ExtrasIdentity.readable(id).child(spelling: suffix).idAttribute) }
		attributes.append(.aria([.label(label)]))
		return attributes
	}

	public var body: some View {
		var root: [ElementAttribute] = [.class(ClassName(Self.classFor(size)))]
		if let id {
			root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onChange))
		}
		root.append(.role(.group))
		root.append(.aria([.label(title ?? RenderContext.currentStrings.stepper)]))

		return Element(.div, root) {
			Element(.button, buttonAttributes("dec", label: RenderContext.currentStrings.decrease)) {
				Text("−")
			}
			Element(.span, [.sheetClass(SheetClass.stepperValue)]) { Text("\(value)") }
			Element(.button, buttonAttributes("inc", label: RenderContext.currentStrings.increase)) {
				Text("+")
			}
		}
	}
}

// MARK: - ProgressView

/// a progress indicator: a linear bar by default, a ring under
/// `.progressViewStyle(.circular)`.
///
/// the linear form's bytes are the retired progress twin's (`progress`, the tone
/// class, the size class, `progress__bar` with an inline width). the circular
/// form's bytes are the retired ring twin's (`ring`, `ring__track`, `ring__fill`,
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
	private static func classFor(_ tone: Tone) -> SheetClass {
		switch tone {
			case .neutral: return SheetClass.progressNeutral
			case .primary: return SheetClass.progressPrimary
			case .secondary: return SheetClass.progressSecondary
			case .info: return SheetClass.progressInfo
			case .success: return SheetClass.progressSuccess
			case .warning: return SheetClass.progressWarning
			case .danger: return SheetClass.progressDanger
		}
	}

	/// this component's own class for a shared size — the sheet's bytes are
	/// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
	private static func classFor(_ size: ControlSize) -> SheetClass {
		switch size {
			case .sm: return SheetClass.progressSm
			case .md: return SheetClass.progressMd
			case .lg: return SheetClass.progressLg
			case .xl: return SheetClass.progressXl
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

	public var body: some View {
		switch shape {
			case .linear: return linearNode
			case .circular: return ringNode
		}
	}

	/// choose the sheet's shared size axis: `sm` and `lg` take the family's own
	/// modifier class, `md` is the unstyled base.
	public func controlSize(_ size: ControlSize) -> ProgressView {
		var copy = self
		copy.sizeOverride = size
		return copy
	}

	private var linearNode: ViewNode {
		let pct = Int(value * 100)
		let root: [ElementAttribute] = [
			.class(ClassName(SheetClass.progress.css + " " + Self.classFor(tone).css + " " + Self.classFor(effectiveSize).css)),
			.role(.progressbar),
			.aria([.valuenow(pct), .valuemin(0), .valuemax(100)]),
		]
		return Element(.div, root) {
			Element(.div, [
				.sheetClass(SheetClass.progressBar),
				.custom(name: "style", value: "width: \(pct)%"),
			]) {
				if showLabel {
					Element(.span, [.sheetClass(SheetClass.progressLabel)]) { Text("\(pct)%") }
				}
			}
		}.viewNode
	}

	private var ringNode: ViewNode {
		let clamped = value < 0 ? 0 : (value > 1 ? 1 : value)
		var classes = "ring"
		let sizeClass = Self.ringClassFor(effectiveSize)
		if !sizeClass.isEmpty { classes += " " + sizeClass }
		let toneClass = Self.ringToneClassFor(tone)
		if !toneClass.isEmpty { classes += " " + toneClass }
		if indeterminate { classes += " ring--indeterminate" }

		var root: [ElementAttribute] = [
			.class(ClassName(classes)),
			.role(.progressbar),
			.aria([.label(ariaLabel)]),
		]
		if !indeterminate {
			root.append(.aria([.valuemin(0), .valuemax(100), .valuenow(Int((clamped * 100).rounded()))]))
		}

		// the geometry is static apart from the computed offset; the svg
		// namespace is outside `Tag`, so it rides the icon provenance door
		// the converted table and stat components already use.
		let fill: String
		if indeterminate {
			fill = "<circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\"/>"
		} else {
			let offset = webuiFixedPoint((1 - clamped) * 100, places: 1)
			fill = "<circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"\(offset)\"/>"
		}
		let ring = InlineSVG(
			head: "<svg viewBox=\"0 0 36 36\"",
			tail: "><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/>" + fill + "</svg>"
		).viewNode

		return Element(.div, root) {
			ring
			if label != nil || sublabel != nil {
				Element(.span, [.sheetClass(SheetClass.ringLabel)]) {
					if let label { Text(label) }
					if let sublabel { Element(.span, [.sheetClass(SheetClass.ringLabelSub)]) { Text(sublabel) } }
				}
			}
		}.viewNode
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

	public var body: some View {
		let pct = Int(value * 100)
		let toneClass: SheetClass
		switch tone {
			case .neutral: toneClass = SheetClass.progressNeutral
			case .primary: toneClass = SheetClass.progressPrimary
			case .secondary: toneClass = SheetClass.progressSecondary
			case .info: toneClass = SheetClass.progressInfo
			case .success: toneClass = SheetClass.progressSuccess
			case .warning: toneClass = SheetClass.progressWarning
			case .danger: toneClass = SheetClass.progressDanger
		}
		return Element(.div, [.sheetClass(SheetClass.stat)]) {
			Element(.div, [.sheetClass(SheetClass.statRow)]) {
				Element(.span, [.sheetClass(SheetClass.statLabel)]) { Text(title) }
				Element(.span, [.sheetClass(SheetClass.statValue)]) { Text(display ?? "\(pct)%") }
			}
			Element(.div, [
				.class(ClassName(SheetClass.progress.css + " " + toneClass.css + " " + SheetClass.progressMd.css)),
				.role(.progressbar),
				.aria([.valuenow(pct), .valuemin(0), .valuemax(100)]),
			]) {
				Element(.div, [
					.sheetClass(SheetClass.progressBar),
					.custom(name: "style", value: "width: \(pct)%"),
				])
			}
		}
	}
}

// MARK: - DatePicker

/// a compact day-grid date picker: a month header with previous/next buttons,
/// a weekday row and one button per day. the bytes are the retired date-picker
/// twin's.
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
	public let onChange: OutcomeHandler?

	public init(month: String, weekdays: [String] = ["S", "M", "T", "W", "T", "F", "S"], days: [Day],
	            id: String? = nil, onChange: OutcomeHandler? = nil) {
		self.month = month; self.weekdays = weekdays; self.days = days
		self.id = id; self.onChange = onChange
	}

	/// one day cell's class ladder and derived id, in the renderer's order.
	private func dayAttributes(_ day: Day, index i: Int) -> [ElementAttribute] {
		var cls = "date-picker__day"
		if day.muted { cls += " date-picker__day--muted" }
		if day.disabled { cls += " date-picker__day--disabled" }
		if day.selected { cls += " date-picker__day--selected" }
		if day.today { cls += " date-picker__day--today" }
		if day.rangeStart { cls += " date-picker__day--range-start" }
		if day.rangeEnd { cls += " date-picker__day--range-end" }
		if day.inRange { cls += " date-picker__day--in-range" }
		var attributes: [ElementAttribute] = [.class(ClassName(cls))]
		if let id { attributes.append(ExtrasIdentity.readable(id).child(spelling: "day").child(spelling: String(i)).idAttribute) }
		if day.disabled { attributes.append(.flag(.disabled)) }
		return attributes
	}

	public var body: some View {
		var root: [ElementAttribute] = [.sheetClass(SheetClass.datePicker)]
		if let id {
			root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onChange))
		}

		var grid: [ViewNode] = []
		for wd in weekdays {
			grid.append(Element(.div, [.sheetClass(SheetClass.datePickerWeekday)]) { Text(wd) }.viewNode)
		}
		for (i, day) in days.enumerated() {
			grid.append(Element(.button, dayAttributes(day, index: i)) { Text("\(day.num)") }.viewNode)
		}

		return Element(.div, root) {
			Element(.div, [.sheetClass(SheetClass.datePickerHeader)]) {
				Element(.button, [.sheetClass(SheetClass.datePickerNav), .aria([.label(RenderContext.currentStrings.previous)])]) {
					Text("‹")
				}
				Element(.div, [.sheetClass(SheetClass.datePickerMonth)]) { Text(month) }
				Element(.button, [.sheetClass(SheetClass.datePickerNav), .aria([.label(RenderContext.currentStrings.next)])]) {
					Text("›")
				}
			}
			Element(.div, [.sheetClass(SheetClass.datePickerGrid)]) { .group(grid) }
		}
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
	public let onChange: OutcomeHandler?

	public init(_ title: String, value: String, id: String? = nil, onChange: OutcomeHandler? = nil) {
		self.title = title
		self.value = value
		self.id = id
		self.onChange = onChange
	}

	public var body: some View {
		var attributes: [ElementAttribute] = [
			.type("color"),
			.class("input color-picker"),
		]
		if let id { attributes.append(.id(id)) }
		attributes.append(.value(value))
		attributes.append(.aria([.label(title)]))
		if let id {
			attributes.append(contentsOf: wiredControlAttributeList(id: id, event: .input, outcome: onChange))
		}
		return VoidElement(.input, attributes)
	}
}

// MARK: - TextEditor

/// a multi-line plain-text editor: the sheet's `textarea` control.
///
/// the default render is the bytes the 1.x control shipped (`class="textarea"`
/// and `rows`). the additive slots — `name`, `ariaLabel`, a caller class and
/// `autogrow` — land only when asked for, so an existing call is unchanged.
public struct TextEditor: View {
	/// the SSR text.
	public let text: String
	public let placeholder: String
	public let rows: Int
	public let id: String?
	/// the posted field name, when the editor is part of a form.
	public let name: String?
	/// the accessible name, when the field has no visible label.
	public let ariaLabel: String?
	/// a caller class composed after the sheet's `textarea` class.
	public let `class`: ClassName?
	/// the native autogrow hook: `data-autogrow` grows the box where the
	/// browser supports `field-sizing`, and `rows` becomes the line-count
	/// fallback for a browser that does not.
	public let autogrow: Bool
	public let onChange: OutcomeHandler?

	public init(
		_ text: String,
		placeholder: String = "",
		rows: Int = 4,
		id: String? = nil,
		name: String? = nil,
		ariaLabel: String? = nil,
		class: ClassName? = nil,
		autogrow: Bool = false,
		onChange: OutcomeHandler? = nil
	) {
		self.text = text
		self.placeholder = placeholder
		self.rows = max(rows, 1)
		self.id = id
		self.name = name
		self.ariaLabel = ariaLabel
		self.`class` = `class`
		self.autogrow = autogrow
		self.onChange = onChange
	}

	public var body: some View {
		var attributes: [ElementAttribute] = [.sheetClass(SheetClass.textarea)]
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(.id(id)) }
		if let name { attributes.append(.name(name)) }
		// the server fallback for an autogrow box is the value's own line
		// count, clamped up to the caller's declared rows — the same contract
		// `WebUIServer.AutogrowContract.rows(for:minimum:)` computes, which
		// this module does not depend on.
		attributes.append(.rows(autogrow ? Self.autogrowRows(for: text, minimum: rows) : rows))
		if !placeholder.isEmpty { attributes.append(.placeholder(placeholder)) }
		if let ariaLabel { attributes.append(.aria([.label(ariaLabel)])) }
		if autogrow { attributes.append(.behavior(Autogrow())) }
		if let id {
			attributes.append(contentsOf: wiredControlAttributeList(id: id, event: .input, outcome: onChange))
		}
		return Element(.textarea, attributes) { Text(text) }
	}

	/// the newline-separated line count of `text`, at least `minimum`.
	private static func autogrowRows(for text: String, minimum: Int) -> Int {
		var lines = 1
		for scalar in text.unicodeScalars where scalar == "\n" {
			lines += 1
		}
		return max(minimum, lines)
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
///
/// the row identity is the caller's own type (`ItemID`): `Item.id` and
/// `selectedID` speak it, so a selection that names no row cannot be rendered.
/// each row's element id spells ``renderedID(_:)``'s readable form of the id.
public struct List<ItemID: Hashable & Sendable>: View {
	/// one selectable row.
	public struct Item: Sendable, Equatable {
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

	public let items: [Item]
	public let selectedID: ItemID?
	public let id: String
	public let onSelect: OutcomeHandler?

	public init(items: [Item], selectedID: ItemID? = nil, id: String, onSelect: OutcomeHandler? = nil) {
		self.items = items
		self.selectedID = selectedID
		self.id = id
		self.onSelect = onSelect
	}

	/// one row's children, in the renderer's order: the icon slot, the body
	/// (title, optional subtitle), then the trailing meta.
	private func rowChildren(_ item: Item) -> [ViewNode] {
		var nodes: [ViewNode] = []
		if let icon = item.icon {
			nodes.append(Element(.span, [.class("list__icon fill-slot")]) {
				WebUIIcon(icon, size: .slot)
			}.viewNode)
		}
		nodes.append(Element(.span, [.sheetClass(SheetClass.listBody)]) {
			Element(.span, [.sheetClass(SheetClass.listTitle)]) { Text(item.title) }
			if let subtitle = item.subtitle {
				Element(.span, [.sheetClass(SheetClass.listSub)]) { Text(subtitle) }
			}
		}.viewNode)
		if let meta = item.meta {
			nodes.append(Element(.span, [.sheetClass(SheetClass.listMeta)]) { Text(meta) }.viewNode)
		}
		return nodes
	}

	public var body: some View {
		var root: [ElementAttribute] = [
			.sheetClass(SheetClass.list),
			.id(id),
		]
		root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onSelect))

		var rows: [ViewNode] = []
		for item in items {
			var itemClass = SheetClass.listItem.css
			if item.id == selectedID { itemClass += " " + SheetClass.listItemSelected.css }
			rows.append(Element(.li, [
				.class(ClassName(itemClass)),
				.id(renderedID(item.id)),
			]) {
				.group(rowChildren(item))
			}.viewNode)
		}

		return Element(.ul, root) { .group(rows) }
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

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.vstack)]) { children }
	}
}

// MARK: - LazyHStack

/// a horizontal stack. the sheet declares `.hstack`.
public struct LazyHStack: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.hstack)]) { children }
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

	public var body: some View {
		var cls = "grid"
		switch columns {
			case 2: cls += " grid--2"
			case 3: cls += " grid--3"
			case 4: cls += " grid--4"
			default: break
		}
		return Element(.div, [.class(ClassName(cls))]) { children }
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

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.row)]) { children }
	}
}

// MARK: - NavigationStack

/// a navigation surface: the sheet's top application bar — brand, search slot,
/// links, trailing actions and the narrow-breakpoint hamburger.
///
/// the bytes are the retired navbar twin's, byte for byte, so folding a call
/// site here serves the same bar. the plan's `.nav` is not a declared class;
/// `.navbar` is the sheet's bar and is what both the stack and ``ToolbarItem`` use.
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
	public let onNavigate: OutcomeHandler?

	public init(brand: String? = nil, links: [Link] = [], sticky: Bool = false,
	            search: Search? = nil, mobileMenu: Bool = false,
	            mobileMenuLabel: String = WebUIStrings.english.menu,
	            id: String? = nil, onNavigate: OutcomeHandler? = nil,
	            @ViewBuilder actions: () -> ViewNode) {
		let built = actions()
		self.brand = brand; self.links = links; self.sticky = sticky
		self.search = search; self.mobileMenu = mobileMenu
		self.mobileMenuLabel = mobileMenuLabel
		self.id = id; self.onNavigate = onNavigate
		self.actions = built
		self.hasActions = !built.isEmpty
		self.content = nil
	}

	/// no trailing actions: the block yields nothing, and the wrapper is absent.
	public init(brand: String? = nil, links: [Link] = [], sticky: Bool = false,
	            search: Search? = nil, mobileMenu: Bool = false,
	            mobileMenuLabel: String = WebUIStrings.english.menu,
	            id: String? = nil, onNavigate: OutcomeHandler? = nil) {
		self.brand = brand; self.links = links; self.sticky = sticky
		self.search = search; self.mobileMenu = mobileMenu
		self.mobileMenuLabel = mobileMenuLabel
		self.id = id; self.onNavigate = onNavigate
		self.actions = .empty
		self.hasActions = false
		self.content = nil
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
		self.content = content()
	}

	/// the caller's whole bar body, when the content door was taken.
	private var content: ViewNode?

	/// one link's attributes: the class ladder, the derived id, the href.
	private func linkAttributes(_ link: Link, index: Int) -> [ElementAttribute] {
		var linkClass = SheetClass.navbarLink.css
		if link.active { linkClass += " " + SheetClass.navbarLinkActive.css }
		var attributes: [ElementAttribute] = [
			.class(ClassName(linkClass)),
		]
		if let id { attributes.append(ExtrasIdentity.readable(id).child(spelling: "link").child(spelling: String(index)).idAttribute) }
		attributes.append(.href(link.href))
		return attributes
	}

	public var body: some View {
		let barClass = sticky
			? SheetClass.navbar.css + " " + SheetClass.navbarSticky.css
			: SheetClass.navbar.css
		if let content {
			return Element(.nav, [.class(ClassName(barClass))]) { content }
		}

		var root: [ElementAttribute] = [.class(ClassName(barClass))]
		if let id {
			root.append(contentsOf: wiredControlAttributeList(id: id, event: .click, outcome: onNavigate))
		}

		var brandNode: ViewNode = .empty
		if let brand {
			brandNode = Element(.a, [.sheetClass(SheetClass.navbarBrand), .href("/")]) {
				Element(.span, [.sheetClass(SheetClass.navbarBrandMark)])
				Text(brand)
			}.viewNode
		}

		var searchNode: ViewNode = .empty
		if let search {
			var field: [ElementAttribute] = [.type("search")]
			if let sid = search.id { field.append(.id(sid)) }
			field.append(.placeholder(search.placeholder))
			field.append(.aria([.label(search.placeholder)]))
			searchNode = Element(.label, [.sheetClass(SheetClass.navbarSearch), .role(.search)]) {
				VoidElement(.input, field)
				if let shortcut = search.shortcut {
					Element(.kbd) { Text(shortcut) }
				}
			}.viewNode
		}

		var linksNode: ViewNode = .empty
		if !links.isEmpty {
			var linkNodes: [ViewNode] = []
			for (index, link) in links.enumerated() {
				linkNodes.append(Element(.a, linkAttributes(link, index: index)) { Text(link.label) }.viewNode)
			}
			linksNode = Element(.div, [.sheetClass(SheetClass.navbarLinks)]) { .group(linkNodes) }.viewNode
		}

		var menuNode: ViewNode = .empty
		if mobileMenu {
			menuNode = Element(.button, [
				.sheetClass(SheetClass.navbarHamburger),
				.type("button"),
				.aria([.label(mobileMenuLabel)]),
			]) {
				Element(.span)
				Element(.span)
				Element(.span)
			}.viewNode
		}

		return Element(.nav, root) {
			brandNode
			searchNode
			linksNode
			if hasActions {
				Element(.div, [.sheetClass(SheetClass.navbarActions)]) { actions }
			}
			menuNode
		}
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

	public var body: some View {
		let linkClass = active
			? SheetClass.navbarLink.css + " " + SheetClass.navbarLinkActive.css
			: SheetClass.navbarLink.css
		var attributes: [ElementAttribute] = [
			.class(ClassName(linkClass)),
		]
		if let id { attributes.append(.id(id)) }
		attributes.append(.href(destination))
		if active { attributes.append(.aria([.current(.page)])) }
		return Element(.a, attributes) { Text(title) }
	}
}

// MARK: - TabView

/// which tab surface a ``TabView`` renders.
///
/// `.content` is the in-panel tab list — the retired tabs twin's bytes.
/// `.windowStrip` is the window chrome's strip — the retired tab-bar twin's
/// bytes: the denser, edge-to-edge row, with a close affordance on every
/// `closable` tab.
public enum TabViewStyle: Sendable {
	case content
	case windowStrip
}

/// a tab list with one active panel id and an optional selection handler.
///
/// the default surface is the content tabs (the retired tabs twin's `nav.tabs`,
/// `tabs__tab`, `--active`). `.tabViewStyle(.windowStrip)` selects the
/// window-chrome strip instead (the retired tab-bar twin's `nav.tab-bar`,
/// `tab-bar__tab`, `tab-bar__close`), the denser row the desktop shell draws.
/// both surfaces read this type's tab identity, so a caller folds a bar onto a
/// tab list without respelling its ids.
///
/// the tab identity is the caller's own type (`ID`): `Tab.id`, `activeTab` and
/// the handler's payload speak it, so a tab outside the strip cannot be
/// selected and a handler cannot receive a tab the strip does not show. each
/// tab's derived id and `data-tab` value spell ``renderedID(_:)``'s readable
/// form of the id on the content surface, and the strip's one structural token
/// on the window surface.
public struct TabView<ID: Hashable & Sendable>: View {
	/// one tab: the id it selects under, its label, and whether the strip draws
	/// a close affordance for it.
	public struct Tab: Sendable {
		public let id: ID
		public let label: String
		/// the strip's close affordance. the content surface has none, so only
		/// `.windowStrip` reads this slot.
		public let closable: Bool
		public init(id: ID, label: String, closable: Bool = false) {
			self.id = id
			self.label = label
			self.closable = closable
		}
	}

	public let tabs: [Tab]
	public let activeTab: ID
	public let id: String?
	/// which surface the tabs render on; `.content` unless a caller selects
	/// the strip with `.tabViewStyle(_:)`.
	public var style: TabViewStyle
	/// tab-switch handler. receives `(me, tabID)` — `me` is the tablist root
	/// ref (the stable `id`), `tabID` the clicked tab's typed id.
	public var onSelect: (@Sendable (ElementRef, ID) async -> [FragmentUpdate])?

	public init(
		tabs: [Tab],
		activeTab: ID,
		id: String? = nil,
		onSelect: (@Sendable (ElementRef, ID) async -> [FragmentUpdate])? = nil
	) {
		self.tabs = tabs
		self.activeTab = activeTab
		self.id = id
		self.style = .content
		self.onSelect = onSelect
	}

	/// one content tab's attributes, in the renderer's order: the class ladder,
	/// the tab role with its selected state, the data payload, the derived id,
	/// then the routing pair.
	///
	/// the tab's identity is a child of the strip's: `{base}-{tabID}`, folded
	/// once and read by the `id=` attribute and the handler registration so the
	/// two cannot name different elements.
	private func tabAttributes(_ tab: Tab, base: String?, me: ElementRef) -> [ElementAttribute] {
		let tabID = renderedID(tab.id)
		var tabClass = SheetClass.tabsTab.css
		if tab.id == activeTab { tabClass += " " + SheetClass.tabsTabActive.css }
		var attributes: [ElementAttribute] = [
			.class(ClassName(tabClass)),
			.role(.tab),
			.aria([.selected(tab.id == activeTab ? .yes : .no)]),
			.data(name: "tab", value: tabID),
		]
		let identity = base.map { ExtrasIdentity.readable($0).child(spelling: tabID) }
		if let identity { attributes.append(identity.idAttribute) }
		if let onSelect, let identity {
			let handler = onSelect
			attributes.append(contentsOf: identity.wiring(.click, { _ in .fragments(await handler(me, tab.id)) }))
		}
		return attributes
	}

	/// one strip tab's attributes, in the retired tab-bar twin's order: the tab
	/// class, the data payload, the tab role with its selected state, the active
	/// class, the derived id, then the routing pair.
	///
	/// the per-tab token is the strip's identity folded by the tab's slot, so
	/// the element id, the routed control id and `data-tab` all spell it.
	private func stripAttributes(
		_ tab: Tab,
		index: Int,
		base: String?,
		me: ElementRef,
		stripToken: IDToken
	) -> [ElementAttribute] {
		let isActive = tab.id == activeTab
		let tabToken = stripToken.child("tab").child(index)
		var attributes: [ElementAttribute] = [
			.sheetClass(SheetClass.tabBarTab),
			.data(name: "tab", value: tabToken.domID),
			.role(.tab),
			.aria([.selected(isActive ? .yes : .no)]),
		]
		if isActive { attributes.append(.sheetClass(SheetClass.tabBarTabActive)) }
		if base != nil { attributes.append(.id(tabToken.domID)) }
		if let onSelect, base != nil {
			let handler = onSelect
			attributes.append(contentsOf: wiredControlAttributeList(token: tabToken, event: .click, outcome: { _ in .fragments(await handler(me, tab.id)) }))
		}
		return attributes
	}

	public var body: some View {
		switch style {
			case .content: return contentBody
			case .windowStrip: return stripBody
		}
	}

	/// the content surface: the retired tabs twin's bytes.
	private var contentBody: Element {
		let base = id
		let me = base.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-tabs")

		var root: [ElementAttribute] = [.sheetClass(SheetClass.tabs)]
		if let id { root.append(.id(id)) }
		root.append(.role(.tablist))

		var tabNodes: [ViewNode] = []
		for tab in tabs {
			tabNodes.append(Element(.button, tabAttributes(tab, base: base, me: me)) { Text(tab.label) }.viewNode)
		}

		return Element(.nav, root) { .group(tabNodes) }
	}

	/// the window-chrome surface: the retired tab-bar twin's bytes, including the close
	/// affordance a `closable` tab carries.
	private var stripBody: Element {
		let base = id
		let me = base.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-tab-bar")
		let stripToken = MintedDOMTarget(base ?? "webui-tab-bar").token

		var root: [ElementAttribute] = [.sheetClass(SheetClass.tabBar)]
		if let id { root.append(.id(id)) }
		root.append(.role(.tablist))
		root.append(.aria([.label("Open tabs")]))

		var tabNodes: [ViewNode] = []
		for (index, tab) in tabs.enumerated() {
			tabNodes.append(Element(.button, stripAttributes(tab, index: index, base: base, me: me, stripToken: stripToken)) {
				Element(.span, [.sheetClass(SheetClass.tabBarTitle)]) { Text(tab.label) }
				if tab.closable {
					Element(.span, [.sheetClass(SheetClass.tabBarClose)]) {
						WebUIIcon(.x, size: .small)
					}
				}
			}.viewNode)
		}

		return Element(.nav, root) { .group(tabNodes) }
	}
}

public extension TabView {
	/// attach a tab-switch handler (fluent form; same drill as the twin's).
	func onSelect(_ handler: @escaping @Sendable (ElementRef, ID) async -> [FragmentUpdate]) -> Self {
		var copy = self
		copy.onSelect = handler
		return copy
	}

	/// select the tab surface: the content tabs (the default) or the window
	/// strip.
	func tabViewStyle(_ style: TabViewStyle) -> Self {
		var copy = self
		copy.style = style
		return copy
	}
}

// MARK: - DisclosureGroup

/// a native `<details>`/`<summary>` disclosure. the bytes are the retired
/// disclosure twin's (`details.disclosure`, `summary.disclosure__summary`,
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
	/// a caller class composed after the sheet's `disclosure__summary` class.
	public let summaryClass: ClassName?
	/// a caller class composed after the sheet's `disclosure__body` class.
	public let contentClass: ClassName?
	/// the toggle handler: a native `<details>` fires `toggle` on open and
	/// close, so the handler is wired under the disclosure's own identity.
	/// `nil` renders no wiring pair and keeps the 1.x bytes.
	public var onToggle: OutcomeHandler?
	public let children: ViewNode

	public init(
		_ summary: String,
		isExpanded: Bool = false,
		id: String? = nil,
		summaryClass: ClassName? = nil,
		contentClass: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.summary = summary
		self.isExpanded = isExpanded
		self.id = id
		self.summaryClass = summaryClass
		self.contentClass = contentClass
		self.onToggle = nil
		self.children = content()
	}

	public var body: some View {
		// a handler makes the disclosure a routed control: its identity is
		// the caller's id when named and a minted one otherwise, so the
		// element id, the routing id and the registration agree.
		let identity: ExtrasIdentity?
		if onToggle != nil {
			identity = ExtrasIdentity.root(id, wired: true)
		} else {
			identity = nil
		}

		var root: [ElementAttribute] = [.sheetClass(SheetClass.disclosure)]
		if let id {
			root.append(.id(id))
		} else if let identity {
			root.append(identity.idAttribute)
		}
		if let onToggle, let identity {
			root.append(contentsOf: identity.wiring(.custom("toggle"), onToggle))
		}

		var summaryAttributes: [ElementAttribute] = [.sheetClass(SheetClass.disclosureSummary)]
		if let summaryClass { summaryAttributes.append(.class(summaryClass)) }

		let bodyClass = contentClass.map { ClassName(SheetClass.disclosureBody.css + " " + $0.value) }
			?? ClassName(SheetClass.disclosureBody.css)

		return Details(
			open: isExpanded,
			preserveOpen: id != nil || identity != nil,
			attributes: root,
			summaryAttributes: summaryAttributes,
			summary: { Text(summary) },
			content: { Div(class: bodyClass) { children } }
		)
	}
}

public extension DisclosureGroup {
	/// attach a toggle handler: the native `toggle` event dispatches to
	/// `handler` under the disclosure's own identity.
	func onToggle(_ handler: @escaping OutcomeHandler) -> Self {
		var copy = self
		copy.onToggle = handler
		return copy
	}
}

// MARK: - LabeledContent

/// a labelled form row: a label (with an optional required marker, a
/// validation note and a counter on its row) above the control, and helper
/// text below it. the control is whatever the caller passes as content.
/// the bytes are the retired field twin's (`field`, `field__row`, `field__label`,
/// `field__hint`, `field__count`, `field__helper`).
public struct LabeledContent: View {
	/// the tint of the label row's inline note.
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

	public var body: some View {
		var row: [ViewNode] = []
		if let label {
			let labelClass = required
				? SheetClass.fieldLabel.css + " " + SheetClass.fieldLabelRequired.css
				: SheetClass.fieldLabel.css
			var attributes: [ElementAttribute] = [
				.class(ClassName(labelClass)),
			]
			if let controlID { attributes.append(.for(controlID)) }
			row.append(Element(.label, attributes) { Text(label) }.viewNode)
		}
		if let note {
			let cls = noteKind.rawValue.isEmpty ? "field__hint" : "field__hint " + noteKind.rawValue
			row.append(Element(.span, [.class(ClassName(cls))]) { Text(note) }.viewNode)
		}
		if let count {
			row.append(Element(.span, [.sheetClass(SheetClass.fieldCount)]) { Text(count) }.viewNode)
		}

		return Element(.div, [.sheetClass(SheetClass.field)]) {
			if !row.isEmpty {
				Element(.div, [.sheetClass(SheetClass.fieldRow)]) { .group(row) }
			}
			children
			if let helper {
				let helperClass = helperIsError
					? SheetClass.fieldHelper.css + " " + SheetClass.fieldHelperError.css
					: SheetClass.fieldHelper.css
				Element(.span, [.class(ClassName(helperClass))]) {
					Text(helper)
				}
			}
		}
	}
}

// MARK: - ControlGroup

/// a joined group of controls: the sheet's `button-group` container with the
/// group role. the bytes are the retired button-group twin's.
public struct ControlGroup: View {
	public let children: ViewNode

	public init(@ViewBuilder content: () -> ViewNode) {
		self.children = content()
	}

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.buttonGroup), .role(.group)]) { children }
	}
}

// MARK: - ButtonToggleStyle

public extension Toggle.ButtonToggleStyle {
	/// the sheet's pressed-button toggle: the `chip chip--filter` button
	/// the retired toggle-group twin drew, as a ``Toggle`` shape.
	///
	/// the classes are the three tokens that group composes — `chip`,
	/// `chip--filter` and, while the toggle is on, `chip--filter-active` — so a
	/// `ControlGroup { Toggle(…).toggleStyle(.button) }` row renders the chips
	/// the retired group rendered. the row itself carries no class: the group's
	/// container has none, and its layout is the inline flex row the toggle
	/// emits.
	static let button = Toggle.ButtonToggleStyle(
		chip: ClassName(SheetClass.chip.css + " " + SheetClass.chipFilter.css),
		chipActive: ClassName(SheetClass.chipFilterActive.css)
	)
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

		/// the sheet token for this frame: the enum's raw values are the 1.x
		/// class fragments, so the token is the typed spelling of the same rule.
		fileprivate var sheetToken: SheetClass {
			switch self {
				case .square: return SheetClass.aspect11
				case .widescreen: return SheetClass.aspect169
				case .standard: return SheetClass.aspect43
			}
		}
	}

	public let url: String
	public let alt: String
	public let aspect: Aspect

	public init(_ url: String, alt: String = "", aspect: Aspect = .widescreen) {
		self.url = url
		self.alt = alt
		self.aspect = aspect
	}

	public var body: some View {
		Element(.div, [.class(ClassName(SheetClass.aspect.css + " " + aspect.sheetToken.css))]) {
			VoidElement(.img, [
				.class("skeleton skeleton--rect"),
				.src(url),
				.alt(alt),
				.loading("lazy"),
			])
		}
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

	public var body: some View {
		var attributes: [ElementAttribute] = [
			.class("skeleton skeleton--rect"),
			.src(src),
		]
		if controls { attributes.append(.flag(.controls)) }
		return Element(.div, [.class(ClassName(SheetClass.aspect.css + " " + aspect.sheetToken.css))]) {
			Element(.video, attributes)
		}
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

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.navbarActions), .role(.group)]) { children }
	}
}

// MARK: - MenuStyle

public extension MenuStyle {
	/// the sheet's dropdown menu: the root and panel treatments, the header and
	/// search rows, and every slot one row carries — the same tokens, in the same
	/// order, the retired generic menu twin composed, so folding a call site
	/// onto `Menu(items:style: .menu)` serves the identical chrome.
	///
	/// the initials chip is one composed token list rather than three slots:
	/// `avatar`, `avatar--initials` and `avatar--sm` are one element's class list
	/// in the sheet, never three independent choices.
	static let menu = MenuStyle(
		root: ClassName(SheetClass.menu.css),
		panel: ClassName(SheetClass.menuPanel.css),
		header: ClassName(SheetClass.menuHeader.css),
		search: ClassName(SheetClass.menuSearch.css),
		item: ClassName(SheetClass.menuItem.css),
		itemDanger: ClassName(SheetClass.menuItemDanger.css),
		itemActive: ClassName(SheetClass.menuItemActive.css),
		itemHasSub: ClassName(SheetClass.menuItemHasSub.css),
		itemLabel: ClassName(SheetClass.menuLabel.css),
		itemHint: ClassName(SheetClass.menuHint.css),
		itemShortcut: ClassName(SheetClass.menuShortcut.css),
		itemAvatar: ClassName(SheetClass.menuAvatar.css),
		avatarChip: ClassName(
			SheetClass.avatar.css + " " + SheetClass.avatarInitials.css + " " + SheetClass.avatarSm.css
		),
		itemIcon: ClassName(SheetClass.menuIcon.css),
		section: ClassName(SheetClass.menuSection.css),
		divider: ClassName(SheetClass.menuDivider.css),
		submenu: ClassName(SheetClass.menuSubmenu.css)
	)
}

// MARK: - DrawerStyle

public extension DrawerStyle {
	/// the sheet's drawer chrome: one class per block, the tokens the retired
	/// drawer twin emitted, so folding a call site onto `Drawer(…, style: .drawer)`
	/// serves the identical descendant structure the sheet and the browser probe
	/// address.
	///
	/// the root class is the caller's, not a slot: a page composes it with its own
	/// edge and size words (`drawer drawer--right`), exactly as the retired
	/// component's `edge`/`size` pair did.
	static let drawer = DrawerStyle(
		panel: SheetClass.drawerPanel.css,
		header: SheetClass.drawerHeader.css,
		title: SheetClass.drawerTitle.css,
		close: SheetClass.drawerClose.css,
		content: SheetClass.drawerContent.css,
		footer: SheetClass.drawerFooter.css,
		scrim: SheetClass.drawerScrim.css
	)
}
