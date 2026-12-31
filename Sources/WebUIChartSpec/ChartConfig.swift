// MARK: - the chart configuration & the declarative spec
//
// a chart is declared, never built: ``ChartSpec`` is a pure value — its
// ``ChartMark`` array, one ``ChartConfig``, and an optional id and accessible
// name — that a layout turns into pixel geometry and an emitter into svg. it
// carries no width: width is a *resolution* input, not a declaration.
//
// every configuration knob is reachable through one fluent modifier defined
// once on ``ChartConfigurable``, so the pure spec here and the host `Chart`
// view in `WebUIChart` cannot drift apart in spelling, argument order, or
// defaults. the modifiers are `consuming` value transformations: each copies
// the spec, mutates one field, and returns the copy.
//
// this file is foundation-free and logging-free by construction.

// MARK: - scales

/// an explicit (or automatic) scale family for one axis.
///
/// a `nil` domain means "infer from the data"; a non-`nil` domain pins the
/// axis. the bare spellings (`.linear`, `.logarithmic`, `.timestamp`,
/// `.categorical`) are the domain-inferring forms.
public enum ChartScaleType: Sendable, Hashable {
	/// infer the family from the data.
	case automatic
	/// a continuous quantitative axis.
	case linear(domain: ClosedRange<Double>?)
	/// a continuous axis mapped through `log(value, base:)`.
	case logarithmic(base: Double, domain: ClosedRange<Double>?)
	/// a continuous utc-epoch-seconds axis.
	case timestamp(domain: ClosedRange<UInt64>?)
	/// a discrete band axis, optionally pinning the band order.
	case categorical(domain: [String]?)
}

extension ChartScaleType {
	/// a linear scale over the data's own domain.
	public static var linear: ChartScaleType { .linear(domain: nil) }
	/// a base-10 logarithmic scale over the data's own domain.
	public static var logarithmic: ChartScaleType { .logarithmic(base: 10, domain: nil) }
	/// a timestamp scale over the data's own domain.
	public static var timestamp: ChartScaleType { .timestamp(domain: nil) }
	/// a categorical scale over the data's own encounter order.
	public static var categorical: ChartScaleType { .categorical(domain: nil) }

	/// a logarithmic scale with an explicit base and an inferred domain.
	public static func logarithmic(base: Double) -> ChartScaleType {
		.logarithmic(base: base, domain: nil)
	}
}

// MARK: - axes

/// which axis of a chart a selection addresses.
public enum ChartAxis: Sendable, Hashable {
	case x
	case y
}

/// where an axis sits against the plot.
public enum AxisPosition: Sendable, Hashable {
	/// the conventional side for the axis's orientation.
	case automatic
	case leading
	case trailing
	case top
	case bottom
}

/// how an axis's values render as tick labels.
public enum AxisLabelFormat: Sendable, Hashable {
	case automatic
	/// whole numbers.
	case integer
	/// a fixed number of fraction digits.
	case decimal(Int)
	/// `0.42` → `42%`.
	case percent
	/// a currency prefix followed by the amount.
	case currency(String)
	/// `12_400` → `12.4k`.
	case numberCompact
	/// `jan 5`.
	case timestampShort
	/// `jan 2026`.
	case timestampMonthYear
	/// `mon`.
	case timestampWeekday
	/// `14:30`.
	case timestampHourMinute
	/// no labels at all.
	case hidden
}

/// one configured axis.
public struct AxisConfig: Sendable, Hashable {
	public var position: AxisPosition
	public var labelFormat: AxisLabelFormat
	public var showsGrid: Bool
	public var showsTicks: Bool
	/// a human label for the whole axis (e.g. "units sold"); `nil` hides it.
	public var axisLabel: String?
	/// the requested tick count; `nil` uses the axis default (5 on a value
	/// axis, 6 on a band axis).
	public var tickCount: Int?
	/// explicit tick positions on a continuous axis; `nil` computes nice ticks.
	public var explicitValues: [Double]?

	public init(
		position: AxisPosition = .automatic,
		labelFormat: AxisLabelFormat = .automatic,
		showsGrid: Bool = true,
		showsTicks: Bool = true,
		axisLabel: String? = nil,
		tickCount: Int? = nil,
		explicitValues: [Double]? = nil
	) {
		self.position = position
		self.labelFormat = labelFormat
		self.showsGrid = showsGrid
		self.showsTicks = showsTicks
		self.axisLabel = axisLabel
		self.tickCount = tickCount
		self.explicitValues = explicitValues
	}

	public static let automatic = AxisConfig()
	/// no labels, no grid, no ticks — an axis that contributes nothing.
	public static let hidden = AxisConfig(labelFormat: .hidden, showsGrid: false, showsTicks: false)
}

// MARK: - legend

/// where a chart's legend sits against the plot.
public enum LegendPosition: Sendable, Hashable {
	case automatic
	case top
	case bottom
	case leading
	case trailing
	case hidden
}

/// a chart's legend settings.
public struct LegendConfig: Sendable, Hashable {
	public var position: LegendPosition

	public init(position: LegendPosition = .automatic) {
		self.position = position
	}

	public static let automatic = LegendConfig()
}

// MARK: - selection

/// the chosen value a chart renders as selected, on one named axis.
public struct SelectionConfig: Sendable, Hashable {
	public var axis: ChartAxis
	/// the selected value; `nil` clears the selection.
	public var value: Plottable?

	public init(axis: ChartAxis, value: Plottable?) {
		self.axis = axis
		self.value = value
	}
}

// MARK: - donut center

/// what a donut renders in its hole.
public enum DonutCenterConfig: Sendable, Hashable {
	/// the formatted sum over the sectors, captioned "total".
	case automatic
	/// a caller-provided value and optional caption.
	case custom(value: String, label: String?)
	/// an empty hole.
	case hidden
}

// MARK: - ChartConfig

/// every knob a chart declaration carries.
///
/// the fields are pure declaration: no pixel geometry, no resolved scale, no
/// width. a later layout slice reads them; this slice only carries them.
public struct ChartConfig: Sendable, Hashable {
	/// a title rendered above the plot; empty renders none.
	public var title: String
	public var xScale: ChartScaleType
	public var yScale: ChartScaleType
	public var xAxis: AxisConfig
	public var yAxis: AxisConfig
	/// series name → color, consulted before the automatic palette.
	public var foregroundScale: [String: ChartColor]
	public var xDomain: ClosedRange<Double>?
	public var yDomain: ClosedRange<Double>?
	public var legend: LegendConfig
	public var selection: SelectionConfig?
	/// a polar chart's donut hole (`0…1`); a per-mark ratio wins when present.
	public var innerRadius: Double?
	/// a polar chart's gap between sectors, in degrees; a per-mark inset wins.
	public var angularInset: Double?
	public var donutCenter: DonutCenterConfig
	/// whether marks carry hover/focus tooltips.
	///
	/// on by default — the legacy renderer always emitted a hover tip, and the
	/// responsive audit asserts tips stay inside the plot. a chart that wants
	/// none opts out with `.chartTooltips(false)`.
	public var tooltips: Bool
	/// the plot's design height in viewbox units.
	public var height: Int
	/// the viewbox aspect ratio (width = height × ratio).
	public var aspectRatio: Double
	/// whether a mounted island handles mark clicks locally, with no
	/// websocket round trip. on by default: a chart mounted as an island
	/// answers its mark clicks locally, and a caller that wants static wiring
	/// sets it off explicitly (the `bars` convenience forwards `interactive`).
	public var enablesIslandSelection: Bool
	/// the `data-testid` prefix the island stamps on its marks so a gate can
	/// address them by label; `nil` emits no hook.
	public var markHook: String?

	public init(
		title: String = "",
		xScale: ChartScaleType = .automatic,
		yScale: ChartScaleType = .automatic,
		xAxis: AxisConfig = .automatic,
		yAxis: AxisConfig = .automatic,
		foregroundScale: [String: ChartColor] = [:],
		xDomain: ClosedRange<Double>? = nil,
		yDomain: ClosedRange<Double>? = nil,
		legend: LegendConfig = .automatic,
		selection: SelectionConfig? = nil,
		innerRadius: Double? = nil,
		angularInset: Double? = nil,
		donutCenter: DonutCenterConfig = .automatic,
		tooltips: Bool = true,
		height: Int = 320,
		aspectRatio: Double = 2,
		enablesIslandSelection: Bool = true,
		markHook: String? = nil
	) {
		self.title = title
		self.xScale = xScale
		self.yScale = yScale
		self.xAxis = xAxis
		self.yAxis = yAxis
		self.foregroundScale = foregroundScale
		self.xDomain = xDomain
		self.yDomain = yDomain
		self.legend = legend
		self.selection = selection
		self.innerRadius = innerRadius
		self.angularInset = angularInset
		self.donutCenter = donutCenter
		self.tooltips = tooltips
		self.height = height
		self.aspectRatio = aspectRatio
		self.enablesIslandSelection = enablesIslandSelection
		self.markHook = markHook
	}
}

// MARK: - ChartConfigurable

/// a value that carries a chart declaration.
///
/// conformance is one stored-or-computed ``chartSpec``; the twenty fluent
/// `.chart…` modifiers below then apply to any conformer — the pure
/// ``ChartSpec`` in this target and the host `Chart` view in `WebUIChart`
/// alike — so the two can never offer different options.
public protocol ChartConfigurable: Sendable {
	var chartSpec: ChartSpec { get set }
}

extension ChartConfigurable {
	/// set the plot title; an empty string renders none.
	public consuming func chartTitle(_ title: String) -> Self {
		var copy = self
		copy.chartSpec.config.title = title
		return copy
	}

	/// override the x scale.
	public consuming func chartXScale(_ scale: ChartScaleType) -> Self {
		var copy = self
		copy.chartSpec.config.xScale = scale
		return copy
	}

	/// override the y scale.
	public consuming func chartYScale(_ scale: ChartScaleType) -> Self {
		var copy = self
		copy.chartSpec.config.yScale = scale
		return copy
	}

	/// configure the x axis.
	public consuming func chartXAxis(_ axis: AxisConfig) -> Self {
		var copy = self
		copy.chartSpec.config.xAxis = axis
		return copy
	}

	/// configure the y axis.
	public consuming func chartYAxis(_ axis: AxisConfig) -> Self {
		var copy = self
		copy.chartSpec.config.yAxis = axis
		return copy
	}

	/// map series names to colors, consulted before the automatic palette.
	public consuming func chartForegroundStyleScale(_ mapping: [String: ChartColor]) -> Self {
		var copy = self
		copy.chartSpec.config.foregroundScale = mapping
		return copy
	}

	/// pin the x domain.
	public consuming func chartXDomain(_ range: ClosedRange<Double>) -> Self {
		var copy = self
		copy.chartSpec.config.xDomain = range
		return copy
	}

	/// pin the y domain.
	public consuming func chartYDomain(_ range: ClosedRange<Double>) -> Self {
		var copy = self
		copy.chartSpec.config.yDomain = range
		return copy
	}

	/// configure the legend.
	public consuming func chartLegend(_ legend: LegendConfig) -> Self {
		var copy = self
		copy.chartSpec.config.legend = legend
		return copy
	}

	/// set (or clear) the rendered selection.
	public consuming func chartSelection(_ selection: SelectionConfig?) -> Self {
		var copy = self
		copy.chartSpec.config.selection = selection
		return copy
	}

	/// render `value` as the selected x value (`nil` clears it).
	public consuming func chartXSelection(_ value: Plottable?) -> Self {
		var copy = self
		copy.chartSpec.config.selection = value.map { SelectionConfig(axis: .x, value: $0) }
		return copy
	}

	/// render `value` as the selected y value (`nil` clears it).
	public consuming func chartYSelection(_ value: Plottable?) -> Self {
		var copy = self
		copy.chartSpec.config.selection = value.map { SelectionConfig(axis: .y, value: $0) }
		return copy
	}

	/// set a polar chart's donut hole ratio (`0…1`).
	public consuming func chartInnerRadius(_ ratio: Double?) -> Self {
		var copy = self
		copy.chartSpec.config.innerRadius = ratio
		return copy
	}

	/// set a polar chart's gap between sectors, in degrees.
	public consuming func chartAngularInset(_ degrees: Double?) -> Self {
		var copy = self
		copy.chartSpec.config.angularInset = degrees
		return copy
	}

	/// set what a donut renders in its hole.
	public consuming func chartDonutCenter(_ center: DonutCenterConfig) -> Self {
		var copy = self
		copy.chartSpec.config.donutCenter = center
		return copy
	}

	/// enable or disable mark tooltips (they are on by default).
	public consuming func chartTooltips(_ enabled: Bool = true) -> Self {
		var copy = self
		copy.chartSpec.config.tooltips = enabled
		return copy
	}

	/// set the plot's design height in viewbox units.
	public consuming func chartHeight(_ height: Int) -> Self {
		var copy = self
		copy.chartSpec.config.height = height
		return copy
	}

	/// set the viewbox aspect ratio.
	public consuming func chartAspectRatio(_ ratio: Double) -> Self {
		var copy = self
		copy.chartSpec.config.aspectRatio = ratio
		return copy
	}

	/// set the chart's stable id (the anchor interactive routing references).
	public consuming func chartID(_ id: String) -> Self {
		var copy = self
		copy.chartSpec.id = id
		return copy
	}

	/// set the chart's accessible name, overriding any inferred one.
	public consuming func chartAccessibilityLabel(_ label: String) -> Self {
		var copy = self
		copy.chartSpec.ariaLabel = label
		return copy
	}
}

// MARK: - ChartSpec

/// one chart, declared.
///
/// the marks, the configuration, and the chart's identity — no dimensions, no
/// resolved scales, no emitted markup. every construction door produces the
/// same value:
///
/// ```swift
/// ChartSpec()                                       // an empty state
/// ChartSpec([.sector(angle: .value("n", 3), category: "a")])
/// ChartSpec(quarters) { q in .bar(x: .value("q", q), y: .value("v", 3)) }
/// ChartSpec(weeks) { w in [.area(…), .line(…), .point(…)] }
/// ChartSpec(layers: actuals.map { .line(…) }, [.rule(y: .value("zero", 0))])
/// ```
///
/// none of the doors takes a result builder: a single mark per element, an
/// array of marks per element, and a variadic list of mark arrays are plain
/// Swift closures and literals.
public struct ChartSpec: Sendable, Hashable, ChartConfigurable {
	public var marks: [ChartMark]
	public var config: ChartConfig
	/// the chart's stable id; interactive routing references it.
	public var id: String?
	/// the chart's accessible name, when one was given explicitly.
	public var ariaLabel: String?

	public var chartSpec: ChartSpec {
		get { self }
		set { self = newValue }
	}

	/// the marks-first door: an explicit array, empty by default.
	public init(
		_ marks: [ChartMark] = [],
		config: ChartConfig = ChartConfig(),
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.marks = marks
		self.config = config
		self.id = id
		self.ariaLabel = ariaLabel
	}

	/// the layer door: any number of mark arrays, concatenated in order.
	public init(
		layers: [ChartMark]...,
		config: ChartConfig = ChartConfig(),
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.init(layers.flatMap { $0 }, config: config, id: id, ariaLabel: ariaLabel)
	}

	/// the sequence door: one mark per element.
	///
	/// the closure is non-escaping and runs synchronously, so it may read
	/// actor-isolated data at the call site with no `Sendable` hop.
	public init<S: Sequence>(
		_ data: S,
		config: ChartConfig = ChartConfig(),
		id: String? = nil,
		ariaLabel: String? = nil,
		mark: (S.Element) -> ChartMark
	) {
		self.init(data.map(mark), config: config, id: id, ariaLabel: ariaLabel)
	}

	/// the multi-mark sequence door: several marks per element, in the order
	/// the closure returns them.
	public init<S: Sequence>(
		_ data: S,
		config: ChartConfig = ChartConfig(),
		id: String? = nil,
		ariaLabel: String? = nil,
		marks: (S.Element) -> [ChartMark]
	) {
		self.init(data.flatMap(marks), config: config, id: id, ariaLabel: ariaLabel)
	}

	/// the indexed-series door: one vertical bar per value, x = its index.
	///
	/// this is the shape the typed island's proof payload ships; it survives
	/// until the island's binary codec moves onto the full grammar.
	package init(title: String, values: [Double]) {
		var config = ChartConfig()
		config.title = title
		self.init(
			values.enumerated().map { index, value in
				.bar(x: .value("i", Double(index)), y: .value("v", value))
			},
			config: config
		)
	}

	/// the plot title, as configuration.
	public var title: String {
		config.title
	}

	/// the y values of the chart's bar marks, in declaration order.
	///
	/// a mark that is not a bar, or a bar whose magnitude is a range rather
	/// than a single value, contributes nothing; a non-numeric y (a band)
	/// contributes nothing either. this is the accessor the typed island's
	/// proof renderer reads.
	public var values: [Double] {
		marks.compactMap { mark in
			guard case .bar(let bar) = mark.payload, case .value(let y) = bar.y else { return nil }
			return y.value.numericValue
		}
	}

	/// an indexed bar series from raw values.
	///
	/// each value becomes one bar whose band is its index, written as a
	/// category (`"0"`, `"1"`, …) rather than a numeric x: the island's local
	/// selection is a *category* toggle, and a category can only resolve on a
	/// band axis — the shape the smoke island mounts and the browser gate
	/// clicks.
	///
	/// the chart carries an `id` so its marks paint stable element identities;
	/// an anonymous chart's marks still carry island actions, but no `id`
	/// attribute. pass a distinct id when a page mounts more than one
	/// convenience bar chart. `interactive` sets
	/// ``ChartConfig/enablesIslandSelection``, so a spec mounted as an island
	/// answers mark clicks locally.
	public static func bars(
		title: String = "",
		values: [Double],
		id: String = "chart",
		interactive: Bool = false
	) -> ChartSpec {
		var config = ChartConfig()
		config.title = title
		config.enablesIslandSelection = interactive
		return ChartSpec(
			values.enumerated().map { index, value in
				.bar(x: .value("i", "\(index)"), y: .value("v", value))
			},
			config: config,
			id: id
		)
	}
}
