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
//
// the chart's root has two doors too. the string `id:` door is the one every
// page used first: the figure renders the id, the layout mints `{id}-mark-…`
// hits, and its bytes do not move. the typed `root:` door takes a `DOMTarget`:
// the figure renders the target's own spelling and the emitter re-addresses
// every mark structurally (`root.child("mark").child(index)`), so a routed
// mark's id is derived from the chart's identity rather than folded from a
// label. a chart that declares neither still has a root — ``ChartRoot/automatic``
// — so the handler's `me` never falls back to a hand-spelled string.

@_exported import WebUIChartSpec
import WebUI

// MARK: - handlers

/// the handler attached via `.onSelectMark(_:)`: the chart's root element and
/// the selected mark's category string.
public typealias ChartSelectHandler = @Sendable (ElementRef, String) async -> [FragmentUpdate]

/// the handler attached via `.onSelectMarkHit(_:)`: the chart's root element
/// and the selected mark's full identity.
public typealias ChartMarkSelectHandler = @Sendable (ElementRef, ChartMarkHit) async throws -> HandlerOutcome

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

	/// the typed root this chart was declared under, when one was.
	///
	/// nil is the string-id door: the figure and its marks keep the layout's
	/// readable spellings, and `me` follows ``ChartSpec/id``. a typed root
	/// re-addresses the figure and every mark structurally.
	var declaredRoot: ChartRoot?

	/// the readable `data-testid` prefix this chart's marks ship under, when a
	/// gate addresses them.
	///
	/// nil is the unhooked render: every mark keeps the layout's readable id
	/// and no `data-testid` ships. a prefix renames nothing and reroutes
	/// nothing — each mark's element id mints to `i-…` and carries
	/// `data-testid="<prefix>-<label>"` beside it, so a gate's selector stays
	/// readable while the id stays opaque.
	var markHookPrefix: String? = nil

	/// the identity this chart's root element addresses.
	///
	/// the declared root when there is one, else a root spelled by the
	/// readable id the string door declared, else ``ChartRoot/automatic`` —
	/// so `me` always names the figure the emitter painted, and an id-less
	/// chart is still addressed by a token rather than a fallback string.
	public var root: ChartRoot {
		declaredRoot ?? chartSpec.id.map { ChartRoot(id: $0) } ?? .automatic
	}

	/// the marks-first door: an explicit array, empty by default.
	public init(
		_ marks: [ChartMark] = [],
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.chartSpec = ChartSpec(marks, id: id, ariaLabel: ariaLabel)
		self.markHandler = nil
		self.declaredRoot = nil
	}

	/// the marks-first door under a typed root: the root's spelling is the
	/// chart's id and its token is every mark's address.
	public init(
		_ marks: [ChartMark] = [],
		root: some DOMTarget,
		ariaLabel: String? = nil
	) {
		self.init(marks, root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the marks-first door under an already-erased root.
	public init(
		_ marks: [ChartMark] = [],
		root: ChartRoot,
		ariaLabel: String? = nil
	) {
		self.chartSpec = ChartSpec(marks, id: root.id, ariaLabel: ariaLabel)
		self.markHandler = nil
		self.declaredRoot = root
	}

	/// the layer door: any number of mark arrays, concatenated in order.
	public init(
		layers: [ChartMark]...,
		id: String? = nil,
		ariaLabel: String? = nil
	) {
		self.init(layers.flatMap { $0 }, id: id, ariaLabel: ariaLabel)
	}

	/// the layer door under a typed root.
	public init(
		layers: [ChartMark]...,
		root: some DOMTarget,
		ariaLabel: String? = nil
	) {
		self.init(layers.flatMap { $0 }, root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the sequence door: one mark per element.
	public init<S: Sequence>(
		_ data: S,
		id: String? = nil,
		ariaLabel: String? = nil,
		mark: (S.Element) -> ChartMark
	) {
		self.init(data.map(mark), id: id, ariaLabel: ariaLabel)
	}

	/// the sequence door under a typed root.
	public init<S: Sequence>(
		_ data: S,
		root: some DOMTarget,
		ariaLabel: String? = nil,
		mark: (S.Element) -> ChartMark
	) {
		self.init(data.map(mark), root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the multi-mark sequence door: several marks per element.
	public init<S: Sequence>(
		_ data: S,
		id: String? = nil,
		ariaLabel: String? = nil,
		marks: (S.Element) -> [ChartMark]
	) {
		self.init(data.flatMap(marks), id: id, ariaLabel: ariaLabel)
	}

	/// the multi-mark sequence door under a typed root.
	public init<S: Sequence>(
		_ data: S,
		root: some DOMTarget,
		ariaLabel: String? = nil,
		marks: (S.Element) -> [ChartMark]
	) {
		self.init(data.flatMap(marks), root: ChartRoot(root), ariaLabel: ariaLabel)
	}

	/// the spec door: wrap an already-declared chart.
	public init(_ spec: ChartSpec) {
		self.chartSpec = spec
		self.markHandler = nil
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
		self.markHandler = nil
		self.declaredRoot = root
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
			figure(wiring: ServerChartWiring(root: root, handler: markHandler))
		} else {
			figure(wiring: StaticChartWiring())
		}
	}

	/// one figure through one wiring: a typed root selects the structural
	/// emitter door, the string-id door keeps the layout's spellings. the
	/// mark hook prefix, when one was declared, travels to either door.
	private func figure<W: ChartMarkWiring>(wiring: W) -> ViewNode {
		if let declaredRoot {
			return ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil),
				root: declaredRoot,
				ariaLabel: chartSpec.ariaLabel,
				markHook: markHookPrefix,
				wiring: wiring
			)
		}
		return ChartSVGEmitter.render(
			chartSpec.resolve(widthOverride: nil),
			id: chartSpec.id,
			ariaLabel: chartSpec.ariaLabel,
			markHook: markHookPrefix,
			wiring: wiring
		)
	}

	// MARK: render

	/// render the figure straight into the caller's buffer.
	///
	/// `View`'s default would take the node ``body`` builds — whose chart node
	/// holds the whole figure as one `String` — and append it. this door skips
	/// both: the emitter writes `<figure>`, the svg, every mark and the
	/// screen-reader table into the buffer in paint order, so a page that
	/// contains a chart never materializes the chart's markup on the way in.
	///
	/// the bytes are the arena door's: both are one pass of the same painter,
	/// and `ChartSVGByteSinkTests` pins every kind against the pre-sink output.
	public func render(into buffer: inout HTMLBuffer) {
		if let markHandler {
			stream(wiring: ServerChartWiring(root: root, handler: markHandler), into: &buffer)
		} else {
			stream(wiring: StaticChartWiring(), into: &buffer)
		}
	}

	/// ``figure(wiring:)``'s byte twin: same declaration, same wiring, no node.
	private func stream<W: ChartMarkWiring>(wiring: W, into buffer: inout HTMLBuffer) {
		if let declaredRoot {
			ChartSVGEmitter.render(
				chartSpec.resolve(widthOverride: nil),
				root: declaredRoot,
				ariaLabel: chartSpec.ariaLabel,
				markHook: markHookPrefix,
				wiring: wiring,
				into: &buffer
			)
			return
		}
		ChartSVGEmitter.render(
			chartSpec.resolve(widthOverride: nil),
			id: chartSpec.id,
			ariaLabel: chartSpec.ariaLabel,
			markHook: markHookPrefix,
			wiring: wiring,
			into: &buffer
		)
	}

	// MARK: test hook

	/// name this chart's marks for a gate.
	///
	/// every mark ships `data-testid="<hook>-<label>"` beside a minted `i-…`
	/// element id — the typed controls' test-hook door, applied to the marks —
	/// while the figure's own id and the marks' routing pair are unchanged, so
	/// a click still reaches `.onSelectMark` exactly as before. a chart with no
	/// hook emits the legacy bytes: readable mark ids and no `data-testid`.
	public consuming func chartMarkHook(_ hook: some TestHook) -> Chart {
		var copy = self
		copy.markHookPrefix = hook.testID
		return copy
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
		onSelectMarkHit { me, hit in .fragments(await handler(me, hit.category)) }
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
	/// the chart's root identity — the element a handler addresses with `me`.
	let root: ChartRoot
	/// the server handler the mark's click reduces to.
	let handler: ChartMarkSelectHandler

	func attributes(for hit: ChartMarkHit) -> String {
		let me = ElementRef.stable(root.id)
		return wiredControlAttributes(id: hit.markID) { _ in
			try await handler(me, hit)
		}
	}

	/// the same pair, written into the render buffer rather than returned into
	/// the emitter's concatenation.
	///
	/// registration is still ``wiredControlAttributes(id:event:outcome:)``'s —
	/// one door, one registration — but its text goes straight into the buffer
	/// the figure is being painted into. `markIndex` is unused: the router keys
	/// a mark by the id the emitter already minted from the hit.
	func writeAttributes(for hit: ChartMarkHit, markIndex: Int?, into buffer: inout HTMLBuffer) {
		let me = ElementRef.stable(root.id)
		buffer.append(wiredControlAttributes(id: hit.markID) { _ in
			try await handler(me, hit)
		})
	}
}
