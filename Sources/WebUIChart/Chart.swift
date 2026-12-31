// the host chart
//
// `Chart` is the server-side *view* over the chart grammar: a ``ChartSpec``
// mounted as the `chart` capability island. the island paints the figure as
// its first render, re-lays the plot at every measured container width, and
// reduces mark clicks client-locally with no websocket round trip.
//
// construction, configuration, and geometry live in `WebUIChartSpec` (and the
// ``ChartConfigurable`` modifiers, defined once over `chartSpec`); this target
// adds the island mount and its opt-outs. the typed `root:` door re-addresses
// the figure and every mark structurally; the string `id:` door keeps the
// layout's readable spellings.

@_exported import WebUIChartSpec
import WebUI

// MARK: - Chart

/// a chart: marks, configuration, and identity — mounted as the `chart`
/// capability island by default. `.chartStatic()` opts out and paints only
/// the figure; `.chartInteractive(false)` keeps the resizable island with
/// static marks; `.chartMarkHook(_:)` names the marks a gate addresses.
public struct Chart: View, ChartConfigurable {
	/// the chart declaration: its marks, configuration, and identity.
	public var chartSpec: ChartSpec
	/// the typed root this chart was declared under, when one was.
	var declaredRoot: ChartRoot?
	/// whether this chart opts out of the island and paints only the figure.
	var isStatic: Bool = false

	/// the identity this chart's root element addresses: the declared root,
	/// else a root spelled by the string-id door, else ``ChartRoot/automatic``.
	public var root: ChartRoot {
		declaredRoot ?? chartSpec.id.map { ChartRoot(id: $0) } ?? .automatic
	}

	/// the marks-first door: an explicit array, empty by default.
	public init(_ marks: [ChartMark] = [], id: String? = nil, ariaLabel: String? = nil) {
		self.chartSpec = ChartSpec(marks, id: id, ariaLabel: ariaLabel)
		self.declaredRoot = nil
	}

	/// the marks-first door under a typed root: the root's spelling is the
	/// chart's id and its token is every mark's address.
	public init(_ marks: [ChartMark] = [], root: some DOMTarget, ariaLabel: String? = nil) {
		self.init(marks, root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the marks-first door under an already-erased root.
	public init(_ marks: [ChartMark] = [], root: ChartRoot, ariaLabel: String? = nil) {
		self.chartSpec = ChartSpec(marks, id: root.id, ariaLabel: ariaLabel)
		self.declaredRoot = root
	}

	/// the layer door: any number of mark arrays, concatenated in order.
	public init(layers: [ChartMark]..., id: String? = nil, ariaLabel: String? = nil) {
		self.init(layers.flatMap { $0 }, id: id, ariaLabel: ariaLabel)
	}

	/// the layer door under a typed root.
	public init(layers: [ChartMark]..., root: some DOMTarget, ariaLabel: String? = nil) {
		self.init(layers.flatMap { $0 }, root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the sequence door: one mark per element.
	public init<S: Sequence>(_ data: S, id: String? = nil, ariaLabel: String? = nil, mark: (S.Element) -> ChartMark) {
		self.init(data.map(mark), id: id, ariaLabel: ariaLabel)
	}

	/// the sequence door under a typed root.
	public init<S: Sequence>(_ data: S, root: some DOMTarget, ariaLabel: String? = nil, mark: (S.Element) -> ChartMark) {
		self.init(data.map(mark), root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the multi-mark sequence door: several marks per element.
	public init<S: Sequence>(_ data: S, id: String? = nil, ariaLabel: String? = nil, marks: (S.Element) -> [ChartMark]) {
		self.init(data.flatMap(marks), id: id, ariaLabel: ariaLabel)
	}

	/// the multi-mark sequence door under a typed root.
	public init<S: Sequence>(_ data: S, root: some DOMTarget, ariaLabel: String? = nil, marks: (S.Element) -> [ChartMark]) {
		self.init(data.flatMap(marks), root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the spec door: wrap an already-declared chart.
	public init(_ spec: ChartSpec) {
		self.chartSpec = spec
		self.declaredRoot = nil
	}

	/// the spec door under a typed root: the root replaces the declaration's
	/// id, its marks and configuration are kept.
	public init(_ spec: ChartSpec, root: some DOMTarget) {
		self.init(spec, root: ChartRoot(root))
	}

	/// the spec door under an already-erased root.
	public init(_ spec: ChartSpec, root: ChartRoot) {
		var spec = spec
		spec.id = root.id
		self.chartSpec = spec
		self.declaredRoot = root
	}

	// MARK: body

	/// the island mount, or the bare figure when opted out.
	@ViewBuilder
	public var body: some View {
		if isStatic {
			staticFigure
		} else {
			IslandView(ChartIsland.self, input: chartSpec)
		}
	}

	/// the server-side figure: a typed root selects the structural emitter
	/// door, the string-id door keeps the layout's spellings.
	private var staticFigure: ViewNode {
		if let declaredRoot {
			return ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil), root: declaredRoot,
				ariaLabel: chartSpec.ariaLabel, markHook: chartSpec.config.markHook,
				wiring: StaticChartWiring()
			)
		}
		return ChartSVGEmitter.render(
			chartSpec.resolve(widthOverride: nil), id: chartSpec.id,
			ariaLabel: chartSpec.ariaLabel, markHook: chartSpec.config.markHook,
			wiring: StaticChartWiring()
		)
	}

	// MARK: render

	/// render into the caller's buffer: the island region by default, the
	/// streamed figure when opted out. the bytes agree with ``body``.
	public func render(into buffer: inout HTMLBuffer) {
		if isStatic {
			streamStaticFigure(into: &buffer)
		} else {
			IslandView(ChartIsland.self, input: chartSpec).render(into: &buffer)
		}
	}

	/// ``staticFigure``'s byte twin: same declaration, same wiring, no node.
	private func streamStaticFigure(into buffer: inout HTMLBuffer) {
		if let declaredRoot {
			ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil), root: declaredRoot,
				ariaLabel: chartSpec.ariaLabel, markHook: chartSpec.config.markHook,
				wiring: StaticChartWiring(), into: &buffer
			)
			return
		}
		ChartSVGEmitter.render(
			chartSpec.resolve(widthOverride: nil), id: chartSpec.id,
			ariaLabel: chartSpec.ariaLabel, markHook: chartSpec.config.markHook,
			wiring: StaticChartWiring(), into: &buffer
		)
	}

	// MARK: opt-outs

	/// opt out of the client island and render only the server-side SVG
	/// fallback figure.
	public consuming func chartStatic(_ enabled: Bool = true) -> Chart {
		var copy = self
		copy.isStatic = enabled
		return copy
	}

	/// toggle client-local mark click selection while keeping dynamic
	/// container-width resizing.
	public consuming func chartInteractive(_ enabled: Bool) -> Chart {
		var copy = self
		copy.chartSpec.config.enablesIslandSelection = enabled
		return copy
	}

	/// name this chart's marks for a browser gate: the prefix rides the WUI1
	/// v2 frame and stamps `data-testid="<hook>-<label>"` on every mark.
	public consuming func chartMarkHook(_ hook: some TestHook) -> Chart {
		var copy = self
		copy.chartSpec.config.markHook = hook.testID
		return copy
	}
}
