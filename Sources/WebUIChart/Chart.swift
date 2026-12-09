// the host chart
//
// `Chart` is the server-side *view* over the chart grammar, and nothing more:
// a ``ChartSpec`` (the declaration), plus the click handler the server routes
// through its event router. construction, configuration, and geometry all
// live in `WebUIChartSpec` — this target only adds what needs a live
// `EventRouter`, so a chart on the server and a chart inside the wasm island
// share one grammar, one layout solver, and one emitter.
//
// the fluent `.chart…` modifiers are not declared here: ``ChartConfigurable``
// defines all of them once over `chartSpec`, and `Chart` inherits them, so the
// host view and the pure spec cannot drift apart in spelling, argument order,
// or defaults.
//
// mark selection has two doors. `.onSelectMark` keeps the original
// `(me, category)` signature pages already use; `.onSelectMarkHit` hands over
// the whole ``ChartMarkHit`` — its stable id, its category, its series, and its
// value — for a handler that wants more than the label.

@_exported import WebUIChartSpec
import WebUI

// MARK: - handlers

/// the handler attached via `.onSelectMark(_:)`: the chart's root element and
/// the selected mark's category string.
public typealias ChartSelectHandler = @Sendable (ElementRef, String) async -> [FragmentUpdate]

/// the handler attached via `.onSelectMarkHit(_:)`: the chart's root element
/// and the selected mark's full identity.
public typealias ChartMarkSelectHandler = @Sendable (ElementRef, ChartMarkHit) async -> [FragmentUpdate]

// MARK: - Chart

/// a server-rendered chart: marks, configuration, and (optionally) a click
/// handler wired per mark.
///
/// ```swift
/// Chart(sales) { d in
///     .bar(x: .value("Month", d.month), y: .value("Sales", d.amount))
///         .foregroundStyle(by: d.product)
/// }
/// .chartYScale(.linear(domain: 0...120))
/// .chartLegend(LegendConfig(position: .bottom))
/// .chartXSelection(.category("March"))
/// .chartID("sales")
/// .onSelectMark { me, category in [me.replace(with: page(state))] }
/// ```
public struct Chart: View, ChartConfigurable {
	/// the chart declaration: its marks, configuration, and identity.
	public var chartSpec: ChartSpec

	/// the server-routed mark handler, when one was attached.
	///
	/// the handler is stored as the *hit* form because that is the shape the
	/// wiring receives; `.onSelectMark` adapts the category door onto it, so
	/// both spellings share one registration path and one set of mark ids.
	var markHandler: ChartMarkSelectHandler?

	/// the marks-first door: an explicit array, empty by default.
	public init(
		_ marks: [ChartMark] = [],
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.chartSpec = ChartSpec(marks, id: id, ariaLabel: ariaLabel)
		self.markHandler = nil
	}

	/// the layer door: any number of mark arrays, concatenated in order.
	public init(
		layers: [ChartMark]...,
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.chartSpec = ChartSpec(layers.flatMap { $0 }, id: id, ariaLabel: ariaLabel)
		self.markHandler = nil
	}

	/// the sequence door: one mark per element.
	public init<S: Sequence>(
		_ data: S,
		id: String? = nil,
		ariaLabel: String? = nil,
		mark: (S.Element) -> ChartMark
	) {
		self.chartSpec = ChartSpec(data, id: id, ariaLabel: ariaLabel, mark: mark)
		self.markHandler = nil
	}

	/// the multi-mark sequence door: several marks per element.
	public init<S: Sequence>(
		_ data: S,
		id: String? = nil,
		ariaLabel: String? = nil,
		marks: (S.Element) -> [ChartMark]
	) {
		self.chartSpec = ChartSpec(data, id: id, ariaLabel: ariaLabel, marks: marks)
		self.markHandler = nil
	}

	/// the spec door: wrap an already-declared chart.
	public init(_ spec: ChartSpec) {
		self.chartSpec = spec
		self.markHandler = nil
	}

	// MARK: body

	/// the figure, as one arena node: the emitter already paints a `ViewNode`,
	/// so there is nothing left for this view to concatenate.
	///
	/// the two wirings differ only in the per-mark attributes they contribute,
	/// so the branch is at the composition and not inside the painter: a
	/// server-routed chart registers each mark with the event router, a static
	/// one leaves them addressable and inert.
	@ViewBuilder
	public var body: some View {
		if let markHandler {
			ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil),
				id: chartSpec.id,
				ariaLabel: chartSpec.ariaLabel,
				wiring: ServerChartWiring(chartID: chartSpec.id ?? "chart", handler: markHandler)
			)
		} else {
			ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil),
				id: chartSpec.id,
				ariaLabel: chartSpec.ariaLabel,
				wiring: StaticChartWiring()
			)
		}
	}

	// MARK: selection

	/// attach a mark-click handler. `me` references the chart root element (the
	/// `<figure>` carrying the chart's id); the second argument is the clicked
	/// mark's category — a bar's band, a sector's category, a radar spoke's
	/// axis, or a point's x label.
	///
	/// the component wires each mark under a stable id minted from the chart id
	/// and the mark's own category/series/index, so a re-rendered figure keeps
	/// routing with no re-registration.
	public func onSelectMark(_ handler: @escaping ChartSelectHandler) -> Chart {
		onSelectMarkHit { me, hit in await handler(me, hit.category) }
	}

	/// attach a mark-click handler that receives the mark's whole identity —
	/// stable id, category, series, and numeric value.
	public func onSelectMarkHit(_ handler: @escaping ChartMarkSelectHandler) -> Chart {
		var copy = self
		copy.markHandler = handler
		return copy
	}

	// MARK: island

	/// mount this chart as a client-resizable `WebUIChartIsland` region.
	///
	/// the declaration travels as a `WUI1` binary frame; the artifact re-lays
	/// the plot at every measured container width. `interactive` also makes
	/// mark clicks client-local: a click toggles the mark's category inside
	/// the artifact with no websocket frame, instead of calling a server
	/// handler (an island mount ignores `markHandler`, which is server
	/// transport).
	public func island(interactive: Bool = false) -> IslandView<ChartIsland> {
		var exported = chartSpec
		exported.config.enablesIslandSelection = interactive
		return IslandView(ChartIsland.self, input: exported)
	}
}

// MARK: - ServerChartWiring

/// the host's ``ChartMarkWiring``: each interactive mark becomes a routed
/// control the server's `EventRouter` dispatches to the chart's handler.
///
/// registration goes through `wiredControlAttributes`, the same in-package
/// door the typed table and pagination controls use: the id is the mark's
/// stable hit id, and the handler closes over the chart's root `ElementRef`
/// plus the hit it was minted for.
struct ServerChartWiring: ChartMarkWiring {
	/// the chart figure's id — the anchor a handler addresses with `me`.
	let chartID: String
	/// the server handler the mark's click reduces to.
	let handler: ChartMarkSelectHandler

	func attributes(for hit: ChartMarkHit) -> String {
		let me = ElementRef.stable(chartID)
		return wiredControlAttributes(id: hit.markID) { _ in
			await handler(me, hit)
		}
	}
}
