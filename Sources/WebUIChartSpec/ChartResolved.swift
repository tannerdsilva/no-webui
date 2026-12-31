// MARK: - the resolved half of a chart
//
// a chart declaration is pixel-free: ``ChartSpec`` names marks and scales, and
// ``ChartSpec/resolve(widthOverride:)`` turns that intent into the geometry an
// emitter paints. everything here is that output — pure value types in viewbox
// space, with no html, no svg text, and no knowledge of who paints them.
//
// the split is the reason the layout is testable at all: a test asserts a bar's
// rect, a tick's label, a sector's path, or a mark's hit target directly,
// instead of regex-scraping a rendered document. the emitter's whole job is to
// turn these values into elements, so the shape vocabulary below is sized for a
// dumb painter: geometry, style, hit, tooltip, nothing else.
//
// this file is foundation-free by construction.

// MARK: - ChartMarkHit

/// the stable identity and semantic payload of one interactive mark.
///
/// the hit is what a server `.onSelectMark` handler and the client island both
/// route on: ``markID`` is the element id (and therefore the click target),
/// ``category`` is the value handed to the handler, and ``series``/``value``
/// carry the rest of the datum. a chart with no ``ChartSpec/id`` still mints a
/// hit — its ``markID`` is empty, so the element paints no `id` attribute
/// while an island still reads the category it routes on.
public struct ChartMarkHit: Sendable, Hashable {
	/// the rendered element's id, e.g. `smoke-chart-mark-Jan-Atlas`, or `""`
	/// when the chart is anonymous (no ``ChartSpec/id``).
	public let markID: String
	/// the compact semantic key inside a client action (`category` or
	/// `category|series`).
	public let wireSlot: String
	/// the primary label/category handed to `.onSelectMark`.
	public let category: String
	/// the axis this mark's category lives on: `.y` for a horizontal bar's
	/// band, `.x` for every other mark.
	public let axis: ChartAxis
	/// the series name, when the mark is styled by series.
	public let series: String?
	/// the numeric magnitude, when the mark has one.
	public let value: Double?

	public init(
		markID: String,
		wireSlot: String,
		category: String,
		axis: ChartAxis = .x,
		series: String? = nil,
		value: Double? = nil
	) {
		self.markID = markID
		self.wireSlot = wireSlot
		self.category = category
		self.axis = axis
		self.series = series
		self.value = value
	}
}

// MARK: - geometry

/// one painted shape, in viewbox units.
///
/// `cornerRadius` on a rect is the radius the emitter writes as `rx` (already
/// clamped to half the smaller side), and `anchor` on text is the svg
/// `text-anchor` vocabulary (`start`, `middle`, `end`) with `size` its font
/// size in viewbox units.
package enum ResolvedGeometry: Sendable, Hashable {
	case rect(x: Double, y: Double, width: Double, height: Double, cornerRadius: Double)
	case path(d: String, closed: Bool)
	case circle(cx: Double, cy: Double, r: Double)
	case line(x1: Double, y1: Double, x2: Double, y2: Double)
	case text(x: Double, y: Double, value: String, anchor: String, size: Double)
}

/// one shape's appearance.
///
/// ``cssClasses`` is the complete class list the emitter writes, in order: a
/// mark carries `chart__mark`, its palette slot (`chart__c1`…`chart__c8`) when
/// it has one, and its family class (`chart__bar`, `chart__line`, …). a
/// decoration (a grid ring, the baseline, an axis title) carries only its own
/// class and no `chart__mark`.
package struct ResolvedStyle: Sendable, Hashable {
	package var color: ChartColor
	package var opacity: Double
	package var lineWidth: Double
	package var dash: [Double]
	package var gradient: ChartGradient?
	package var cssClasses: [String]

	package init(
		color: ChartColor = .automatic,
		opacity: Double = 1,
		lineWidth: Double = 0,
		dash: [Double] = [],
		gradient: ChartGradient? = nil,
		cssClasses: [String] = []
	) {
		self.color = color
		self.opacity = opacity
		self.lineWidth = lineWidth
		self.dash = dash
		self.gradient = gradient
		self.cssClasses = cssClasses
	}
}

/// a hover/focus tip: its anchor point and its text.
package struct ResolvedTooltip: Sendable, Hashable {
	package var x: Double
	package var y: Double
	package var text: String

	package init(x: Double, y: Double, text: String) {
		self.x = x
		self.y = y
		self.text = text
	}
}

/// one painted shape plus the metadata the emitter attaches to it.
package struct ResolvedMarkShape: Sendable, Hashable {
	package var geometry: ResolvedGeometry
	package var style: ResolvedStyle
	package var hit: ChartMarkHit?
	package var tooltip: ResolvedTooltip?

	package init(
		geometry: ResolvedGeometry,
		style: ResolvedStyle,
		hit: ChartMarkHit? = nil,
		tooltip: ResolvedTooltip? = nil
	) {
		self.geometry = geometry
		self.style = style
		self.hit = hit
		self.tooltip = tooltip
	}
}

// MARK: - axis furniture

/// one grid line, spanning the plot on one axis.
package struct ResolvedGridLine: Sendable, Hashable {
	package var axis: ChartAxis
	package var x1: Double
	package var y1: Double
	package var x2: Double
	package var y2: Double
	/// a labelled grid line (a tick) rather than a decoration.
	package var isMajor: Bool

	package init(axis: ChartAxis, x1: Double, y1: Double, x2: Double, y2: Double, isMajor: Bool = true) {
		self.axis = axis
		self.x1 = x1
		self.y1 = y1
		self.x2 = x2
		self.y2 = y2
		self.isMajor = isMajor
	}
}

/// one axis label: its coordinate **along** its axis, its text, and where the
/// text is anchored against the plot.
///
/// the anchor is a placement, not only a `text-anchor`: `end` is a y label
/// right-aligned at `plotLeft - 6`, `start` a y label left-aligned at
/// `plotRight + 6`, `bottom` an x label centred under the plot, and `top` an x
/// label centred above it. that keeps a tick self-describing — the emitter
/// needs nothing but the tick and the metrics to place it.
package struct ResolvedTick: Sendable, Hashable {
	package var axis: ChartAxis
	package var position: Double
	package var label: String
	package var anchor: String

	package init(axis: ChartAxis, position: Double, label: String, anchor: String) {
		self.axis = axis
		self.position = position
		self.label = label
		self.anchor = anchor
	}
}

/// the highlighted value a chart renders as selected.
package struct ResolvedSelection: Sendable, Hashable {
	package var x: Double
	package var y: Double
	package var width: Double
	package var height: Double
	/// the selected category, when the selection addresses a band.
	package var category: String?

	package init(x: Double, y: Double, width: Double, height: Double, category: String? = nil) {
		self.x = x
		self.y = y
		self.width = width
		self.height = height
		self.category = category
	}
}

// MARK: - legend, donut centre, table

/// one legend entry: its text, its color, and the swatch class list.
///
/// `cssClass` is the palette slot class when the color resolved to a slot, and
/// empty when it resolved to a semantic token — the emitter then paints the
/// swatch from ``color`` instead of from a slot rule.
package struct ResolvedLegendItem: Sendable, Hashable {
	package var label: String
	package var color: ChartColor
	package var cssClass: String

	package init(label: String, color: ChartColor, cssClass: String = "") {
		self.label = label
		self.color = color
		self.cssClass = cssClass
	}
}

/// the text a donut renders in its hole.
package struct ResolvedDonutCenter: Sendable, Hashable {
	package var value: String
	package var label: String?

	package init(value: String, label: String? = nil) {
		self.value = value
		self.label = label
	}
}

/// the visually-hidden table a chart exposes to a screen reader.
package struct ResolvedAccessibilityTable: Sendable, Hashable {
	package var header: [String]
	package var rows: [[String]]

	package init(header: [String], rows: [[String]]) {
		self.header = header
		self.rows = rows
	}
}

// MARK: - metrics

/// the plot's frame: the viewbox and the rectangle marks are laid out inside.
package struct ChartMetrics: Sendable, Hashable {
	package var width: Double
	package var height: Double
	package var plotLeft: Double
	package var plotTop: Double
	package var plotRight: Double
	package var plotBottom: Double

	package init(
		width: Double,
		height: Double,
		plotLeft: Double,
		plotTop: Double,
		plotRight: Double,
		plotBottom: Double
	) {
		self.width = width
		self.height = height
		self.plotLeft = plotLeft
		self.plotTop = plotTop
		self.plotRight = plotRight
		self.plotBottom = plotBottom
	}

	/// the plot's usable width, never zero.
	package var plotWidth: Double { max(1, plotRight - plotLeft) }
	/// the plot's usable height, never zero.
	package var plotHeight: Double { max(1, plotBottom - plotTop) }
}

// MARK: - ResolvedChart

/// which family of frame a resolved chart paints.
///
/// the emitter needs the family before it reads a single mark — the figure's
/// kind class, and the empty state, are properties of the whole chart, not of
/// any one shape. the layout knows the family by construction (it dispatched
/// on it), so the resolved value carries it rather than making the emitter
/// re-infer it from shapes a zero-valued chart may not have produced.
package enum ChartFamily: Sendable, Hashable {
	/// a cartesian plot (bars, lines, areas, points, rects, rules).
	case cartesian
	/// a pie or donut.
	case polar
	/// a radar plot.
	case radar
	/// a concentric radial gauge.
	case radial
	/// no marks at all: the empty state, which paints no plot.
	case empty
}

/// one chart, resolved to pixel space.
///
/// ``marks`` is in paint order: grid decorations first (the baseline, axis
/// titles), then data marks, then annotations. a shape with no ``hit`` is not
/// interactive; a shape with no `chart__mark` class is decoration.
package struct ResolvedChart: Sendable, Hashable {
	package var metrics: ChartMetrics
	package var family: ChartFamily
	package var isEmpty: Bool
	package var title: String?
	package var gridLines: [ResolvedGridLine]
	package var ticks: [ResolvedTick]
	package var marks: [ResolvedMarkShape]
	package var selection: ResolvedSelection?
	package var legendItems: [ResolvedLegendItem]
	/// where the legend sits against the plot (the emitter's placement class).
	package var legendPosition: LegendPosition
	package var donutCenter: ResolvedDonutCenter?
	package var accessibilityTable: ResolvedAccessibilityTable?
	/// how many declared marks the layout excluded because they belonged to a
	/// family other than the one this chart paints.
	///
	/// a declaration paints as one family — the single-family precedence is
	/// `radar > radial > sector > cartesian`, applied by
	/// ``ChartSpec/resolve(widthOverride:)`` — and every mark of a lower
	/// family is dropped from the geometry rather than painted out of place.
	/// the unit is the declared mark: one ``ChartMark`` counts once whatever
	/// its payload carries (a radar mark with six spoke values is one mark).
	/// `0` when every mark belongs to the painted family, and for the empty
	/// state.
	package var droppedMarkCount: Int
	/// the distinct families whose marks ``droppedMarkCount`` excluded, in
	/// declaration order (first appearance in the spec's marks). empty when
	/// nothing was dropped.
	package var droppedFamilies: [ChartFamily]

	package init(
		metrics: ChartMetrics,
		family: ChartFamily = .cartesian,
		isEmpty: Bool = false,
		title: String? = nil,
		gridLines: [ResolvedGridLine] = [],
		ticks: [ResolvedTick] = [],
		marks: [ResolvedMarkShape] = [],
		selection: ResolvedSelection? = nil,
		legendItems: [ResolvedLegendItem] = [],
		legendPosition: LegendPosition = .automatic,
		donutCenter: ResolvedDonutCenter? = nil,
		accessibilityTable: ResolvedAccessibilityTable? = nil,
		droppedMarkCount: Int = 0,
		droppedFamilies: [ChartFamily] = []
	) {
		self.metrics = metrics
		self.family = family
		self.isEmpty = isEmpty
		self.title = title
		self.gridLines = gridLines
		self.ticks = ticks
		self.marks = marks
		self.selection = selection
		self.legendItems = legendItems
		self.legendPosition = legendPosition
		self.donutCenter = donutCenter
		self.accessibilityTable = accessibilityTable
		self.droppedMarkCount = droppedMarkCount
		self.droppedFamilies = droppedFamilies
	}
}

// MARK: - text measurement

/// how wide a label is expected to paint, for the layout decisions that must
/// keep text inside the frame (a radar's spoke gutter).
///
/// svg text has no intrinsic box before font loading, so the estimator is a
/// declared convention rather than a measurement: 0.55 em per character, the
/// average advance of the design system's sans face. the layout reserves the
/// gutter from this estimate, and the emitter may use the same function to
/// decide on an overflow class later.
package enum ChartTextMetrics {
	/// the estimated painted width of `text` at `size` viewbox units.
	package static func width(_ text: String, size: Double) -> Double {
		Double(text.count) * size * 0.55
	}
}
