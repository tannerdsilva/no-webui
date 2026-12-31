// MARK: - the resolved chart's svg emitter
//
// this is the second half of the two-phase pipeline: ``ChartSpec/resolve(widthOverride:)``
// turns a declaration into pixel geometry, and this file paints that geometry
// as one self-contained inline `<svg>` inside the design system's `.chart`
// figure. it knows nothing about a declaration — every coordinate, class, and
// tip is on the ``ResolvedChart`` it is handed — which is why the same emitter
// serves the host server (routed through `WebUIChart`) and the wasm island.
//
// it paints bytes, not a string: every tag, attribute name and separator is a
// `StaticString` written straight into the caller's `HTMLBuffer`, and a
// coordinate or a caller value is appended at its own door. the `String` door
// beside the byte door is DERIVED from it (one buffer, one pass), so the two
// cannot disagree about a byte — and a chart embedded in a larger page costs
// no whole-figure `String` on the way in.
//
// the one thing the emitter cannot decide for itself is *transport*: a mark's
// click attributes belong to the server's event router or to the island's
// client reducer, and neither may be imported here (this module links into
// embedded wasm). ``ChartMarkWiring`` is that seam — a two-method generic port
// the caller specializes: `attributes(for:)` returns the text, and
// `writeAttributes(for:markIndex:into:)` streams it into the buffer, whose
// default implementation is the former. the emitter still owns the mark's `id`
// (identity is geometry, not transport); the wiring contributes only the extra
// attributes its transport needs, and writes either nothing or text that
// begins with a space.
//
// a mark a gate must address carries one readable name beside its opaque id:
// a render given a hook prefix ships `data-testid="<prefix>-<label>"` and
// mints the element id (`i-…`), mirroring the typed controls' test-hook door.
// the layout's label is the suffix it already folds into the mark id, so the
// pinned spelling survives the id's obfuscation. a render with no prefix keeps
// the legacy bytes exactly — readable mark ids, no `data-testid`.
//
// a chart declared under a typed root is painted through the root door: the
// figure carries the root's own id spelling and every mark is re-addressed
// structurally (`root.child("mark").child(index)`), so a mark id is derived
// from the chart's identity instead of spelled from its readable label. the
// string-id door beside it keeps the layout's `{id}-mark-…` spelling and its
// bytes.
//
// this file is foundation-free, logging-free, and event-router-free by
// construction.

import WebUIWire

// MARK: - ChartRoot

/// a chart's root identity, erased to its token at the door.
///
/// the id spelling is carried beside the 8-byte token because a conforming
/// ``DOMTarget`` may render a readable anchor slug; the figure must carry the
/// same id a fragment patch or an aria reference addresses. storing the pair
/// keeps this leaf target free of a stored existential — `some DOMTarget` is
/// erased here, once, and nothing downstream holds a box.
public struct ChartRoot: Sendable, Hashable {
	/// the 8-byte identity every mark id derives from.
	public let token: IDToken
	/// the `id="…"` spelling the figure renders.
	public let id: String

	/// erase a target to the token and spelling it renders.
	public init(_ target: some DOMTarget) {
		self.token = target.token
		self.id = target.idToken
	}

	/// identity from a token alone: the spelling is its `i-…` dom id.
	public init(token: IDToken) {
		self.token = token
		self.id = token.domID
	}

	/// a root spelled by the readable id the string door declared.
	///
	/// the spelling is rendered verbatim — a handler's `me` and a fragment
	/// patch both name the id the figure carries — while the token is still
	/// minted, so the value is one identity either way. the string door never
	/// derives mark ids from this token; its marks keep the layout's spelling.
	public init(id: String) {
		self.id = id
		self.token = MintedDOMTarget(id).token
	}

	/// the root an id-less chart mints automatically.
	///
	/// one structural token under the page root, so a chart that declared no
	/// identity is still addressed by a token rather than a fallback string.
	/// it names the chart domain, not one chart: a page with two id-less
	/// charts that both route should declare ids.
	public static let automatic = ChartRoot(token: IDToken.root.child("chart"))
}

// MARK: - ChartMarkWiring

/// the transport seam for a mark's click behaviour.
///
/// the emitter writes `id="<hit.markID>"` itself; a conformer contributes the
/// attributes that make that id *actionable* on its side of the wire — the
/// server's `data-component-id`/`data-event` pair, the island's
/// `data-island-action`, or nothing at all for a static chart.
///
/// the attribute text is empty, or begins with a space: it is spliced verbatim
/// into the painted element's attribute list.
public protocol ChartMarkWiring: Sendable {
	/// the transport attributes for one interactive mark, or `""`.
	func attributes(for hit: ChartMarkHit) -> String

	/// write the transport attributes for one interactive mark straight into
	/// the render buffer — the byte door, whose default is ``attributes(for:)``
	/// so an existing conformer needs no change.
	///
	/// `markIndex` is the mark's structural slot inside the chart (the ordinal
	/// the typed root addresses it by), which a wiring that has to name the
	/// slot — rather than the id the emitter already minted — is handed here.
	func writeAttributes(for hit: ChartMarkHit, markIndex: Int?, into buffer: inout HTMLBuffer)
}

extension ChartMarkWiring {
	/// the string door, appended: a conformer that has nothing to gain from a
	/// second implementation keeps the one it already has.
	public func writeAttributes(for hit: ChartMarkHit, markIndex: Int?, into buffer: inout HTMLBuffer) {
		let attributes = attributes(for: hit)
		guard !attributes.isEmpty else { return }
		buffer.append(attributes)
	}
}

/// a chart that paints marks without routing their clicks.
///
/// this is the wiring a server-rendered chart with no `.onSelectMark` handler
/// uses: the marks still carry stable ids (so a caller can address them), but
/// nothing is registered and no click is delivered.
public struct StaticChartWiring: ChartMarkWiring {
	public init() {}

	public func attributes(for hit: ChartMarkHit) -> String { "" }

	public func writeAttributes(for hit: ChartMarkHit, markIndex: Int?, into buffer: inout HTMLBuffer) {}
}

/// the wiring the wasm island uses: a click carries the mark's axis and
/// category to the client-side reducer as a `chart-select` action, with no
/// websocket traffic.
public struct IslandChartWiring: ChartMarkWiring {
	public init() {}

	public func attributes(for hit: ChartMarkHit) -> String {
		" data-island-action=\"" + htmlEscape(actionWireID(for: hit)) + "\""
	}

	/// the same bytes, written rather than built: the action is pure wire
	/// ascii, escaped at the buffer's door either way.
	public func writeAttributes(for hit: ChartMarkHit, markIndex: Int?, into buffer: inout HTMLBuffer) {
		writeLiteral(" data-island-action=\"", into: &buffer)
		buffer.appendEscaped(actionWireID(for: hit))
		writeLiteral("\"", into: &buffer)
	}

	/// the two-part action frame the reducer decodes:
	/// `chart-select~<x|y>~<encoded category>`.
	private func actionWireID(for hit: ChartMarkHit) -> String {
		ChartIslandAction(axis: hit.axis, category: hit.category).key.wireID
	}
}

// MARK: - ChartSVGEmitter

/// paints a resolved chart as a single inline-svg figure.
///
/// the public door takes a declaration and resolves it; the package door takes
/// an already-resolved chart, which is what the island's resize loop holds.
///
/// every door has two shapes: one hands back a ``ViewNode`` (an arena node
/// holding the figure), and one streams the figure's bytes into a caller's
/// `HTMLBuffer`. the `ViewNode` shape is one `HTMLBuffer` pass too — it
/// materializes the same sink into one string — so there is exactly one
/// painter below both.
public enum ChartSVGEmitter {
	/// resolve `spec` and paint it. `width` overrides the aspect-derived design
	/// width (the island passes its measured container width). `markHook` is
	/// the `data-testid` prefix a gate addresses the marks by; nil keeps the
	/// legacy readable mark ids and emits no hook.
	public static func render<W: ChartMarkWiring>(
		_ spec: ChartSpec,
		width: Int? = nil,
		markHook: String? = nil,
		wiring: W
	) -> ViewNode {
		renderNode(
			spec.resolve(widthOverride: width),
			id: spec.id,
			root: nil,
			ariaLabel: spec.ariaLabel,
			markHook: markHook,
			wiring: wiring
		)
	}

	/// resolve `spec` and paint it under a typed root.
	///
	/// the figure renders the root's own id spelling, and every mark is
	/// re-addressed structurally — `root.child("mark").child(index)` — so no
	/// mark id is a string folded from the chart's readable id. the wiring is
	/// handed the same structural identity the element renders.
	public static func render<W: ChartMarkWiring>(
		_ spec: ChartSpec,
		root: ChartRoot,
		width: Int? = nil,
		markHook: String? = nil,
		wiring: W
	) -> ViewNode {
		renderNode(
			spec.resolve(widthOverride: width),
			id: root.id,
			root: root.token,
			ariaLabel: spec.ariaLabel,
			markHook: markHook,
			wiring: wiring
		)
	}

	/// paint an already-resolved chart.
	///
	/// `id` and `ariaLabel` travel beside the geometry because they are the
	/// declaration's, not the layout's: the resolved marks carry their own hit
	/// ids, and the figure's id and accessible name are what a caller asked for.
	package static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		id: String?,
		ariaLabel: String?,
		markHook: String? = nil,
		wiring: W
	) -> ViewNode {
		renderNode(
			resolved,
			id: id,
			root: nil,
			ariaLabel: ariaLabel,
			markHook: markHook,
			wiring: wiring
		)
	}

	/// paint an already-resolved chart under a typed root.
	package static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		root: ChartRoot,
		ariaLabel: String?,
		markHook: String? = nil,
		wiring: W
	) -> ViewNode {
		renderNode(
			resolved,
			id: root.id,
			root: root.token,
			ariaLabel: ariaLabel,
			markHook: markHook,
			wiring: wiring
		)
	}

	// MARK: the byte door

	/// resolve `spec` and stream its bytes into `buffer` — the figure, with no
	/// intermediate whole-svg `String` on the path.
	public static func render<W: ChartMarkWiring>(
		_ spec: ChartSpec,
		width: Int? = nil,
		markHook: String? = nil,
		wiring: W,
		into buffer: inout HTMLBuffer
	) {
		render(
			spec.resolve(widthOverride: width),
			id: spec.id,
			root: nil,
			ariaLabel: spec.ariaLabel,
			markHook: markHook,
			wiring: wiring,
			target: .buffer,
			into: &buffer
		)
	}

	/// resolve `spec` and stream its bytes under a typed root.
	public static func render<W: ChartMarkWiring>(
		_ spec: ChartSpec,
		root: ChartRoot,
		width: Int? = nil,
		markHook: String? = nil,
		wiring: W,
		into buffer: inout HTMLBuffer
	) {
		render(
			spec.resolve(widthOverride: width),
			id: root.id,
			root: root.token,
			ariaLabel: spec.ariaLabel,
			markHook: markHook,
			wiring: wiring,
			target: .buffer,
			into: &buffer
		)
	}

	/// stream an already-resolved chart.
	package static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		id: String?,
		ariaLabel: String?,
		markHook: String? = nil,
		wiring: W,
		into buffer: inout HTMLBuffer
	) {
		render(
			resolved,
			id: id,
			root: nil,
			ariaLabel: ariaLabel,
			markHook: markHook,
			wiring: wiring,
			target: .buffer,
			into: &buffer
		)
	}

	/// stream an already-resolved chart under a typed root.
	package static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		root: ChartRoot,
		ariaLabel: String?,
		markHook: String? = nil,
		wiring: W,
		into buffer: inout HTMLBuffer
	) {
		render(
			resolved,
			id: root.id,
			root: root.token,
			ariaLabel: ariaLabel,
			markHook: markHook,
			wiring: wiring,
			target: .buffer,
			into: &buffer
		)
	}

	// MARK: the one painter body

	/// where one `render` call's painted bytes land.
	///
	/// the eight overloads above differ only in where their inputs come from
	/// (a declaration or an already-resolved chart, a plain identity or a
	/// typed root) and in this target; every one of them forwards to the
	/// shared body below, which switches on the target once.
	private enum ChartRenderTarget {
		/// the figure materialized into one arena node.
		case node
		/// the figure appended to a caller's buffer, with no whole-svg
		/// `String` on the path.
		case buffer
	}

	/// the shared painting body every `render` overload forwards to.
	///
	/// a `buffer` target paints straight into `buffer` and returns `nil` —
	/// the bytes are already the caller's. a `node` target paints into the
	/// scratch buffer its door handed over and returns the finished node;
	/// ``renderNode(_:id:root:ariaLabel:markHook:wiring:)`` is the one place
	/// that buffer and that node meet.
	@discardableResult
	private static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		id: String?,
		root: IDToken?,
		ariaLabel: String?,
		markHook: String?,
		wiring: W,
		target: ChartRenderTarget,
		into buffer: inout HTMLBuffer
	) -> ViewNode? {
		let painter = ChartSVGPainter(resolved: resolved, id: id, root: root, ariaLabel: ariaLabel, markHook: markHook, wiring: wiring)
		painter.paint(into: &buffer)
		guard case .node = target else { return nil }
		return ViewNode.trusted(buffer.finish(), from: .other("chart-svg"))
	}

	/// the `node` target's one step: a fresh buffer, the shared body, the
	/// finished arena node. the scratch buffer and the narrowing live here,
	/// once, so no node door repeats them.
	private static func renderNode<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		id: String?,
		root: IDToken?,
		ariaLabel: String?,
		markHook: String?,
		wiring: W
	) -> ViewNode {
		var buffer = HTMLBuffer(capacity: 4096)
		guard let node = render(
			resolved,
			id: id,
			root: root,
			ariaLabel: ariaLabel,
			markHook: markHook,
			wiring: wiring,
			target: .node,
			into: &buffer
		) else {
			// a node target paints its figure into the scratch buffer and
			// finishes it; reaching here means the shared body broke that
			// contract.
			preconditionFailure("ChartSVGEmitter: a node render painted no node")
		}
		return node
	}
}

// MARK: - painter

/// one resolved chart, painted. a pure function of its six inputs.
private struct ChartSVGPainter<W: ChartMarkWiring> {
	let resolved: ResolvedChart
	let id: String?
	/// the structural root, when the chart declared one: every mark id is
	/// derived from it instead of the layout's readable spelling.
	let root: IDToken?
	let ariaLabel: String?
	/// the `data-testid` prefix a gate addresses the marks by, when one was
	/// supplied. nil is the legacy render: readable ids, no hook.
	let markHook: String?
	let wiring: W

	/// html ids may not contain spaces; the layout sanitizes mark ids the same
	/// way, so the figure and its marks agree on the prefix.
	private var safeID: String? { id.map { String($0.filter { $0 != " " }) } }

	private var metrics: ChartMetrics { resolved.metrics }

	// MARK: document

	/// stream the whole figure into `buffer`, in paint order.
	func paint(into buffer: inout HTMLBuffer) {
		guard resolved.family != .empty else {
			writeEmptyState(into: &buffer)
			return
		}
		writeFigureOpen(into: &buffer)
		if let title = resolved.title {
			writeLiteral("<figcaption class=\"chart__title\">", into: &buffer)
			buffer.appendEscaped(title)
			writeLiteral("</figcaption>", into: &buffer)
		}
		writePlotOpen(into: &buffer)
		writeGradientDefs(into: &buffer)
		writeGrid(into: &buffer)
		writeMarks(into: &buffer)
		writeTicks(into: &buffer)
		writeSelection(into: &buffer)
		writeLiteral("</svg></div>", into: &buffer)
		writeLegend(into: &buffer)
		writeDonutCenter(into: &buffer)
		writeTable(into: &buffer)
		writeLiteral("</figure>", into: &buffer)
	}

	private var figureClass: StaticString {
		switch resolved.family {
		case .empty: return "chart chart--empty"
		case .polar: return "chart chart--pie"
		case .radar: return "chart chart--radar"
		case .radial: return "chart chart--radial"
		case .cartesian: return "chart"
		}
	}

	/// the figure publishes the width the plot was laid out for; the stylesheet
	/// shows the plot at that width, compresses it to 92% at most, and pans
	/// below that instead of shrinking its labels under 11px.
	private func writeFigureOpen(into buffer: inout HTMLBuffer) {
		writeLiteral("<figure class=\"", into: &buffer)
		writeLiteral(figureClass, into: &buffer)
		writeLiteral("\"", into: &buffer)
		writeFigureID(into: &buffer)
		writeLiteral(" style=\"--chart-w:", into: &buffer)
		writeNumber(metrics.width, into: &buffer)
		writeLiteral("px\" role=\"img\" aria-label=\"", into: &buffer)
		buffer.appendEscaped(accessibleName)
		writeLiteral("\">", into: &buffer)
	}

	private func writePlotOpen(into buffer: inout HTMLBuffer) {
		writeLiteral("<div class=\"chart__plot\"><svg class=\"chart__svg\" viewBox=\"0 0 ", into: &buffer)
		writeNumber(metrics.width, into: &buffer)
		writeLiteral(" ", into: &buffer)
		writeNumber(metrics.height, into: &buffer)
		writeLiteral("\" width=\"", into: &buffer)
		writeNumber(metrics.width, into: &buffer)
		writeLiteral("\" height=\"", into: &buffer)
		writeNumber(metrics.height, into: &buffer)
		writeLiteral("\" role=\"presentation\">", into: &buffer)
	}

	/// the figure's `id`, when the declaration named one.
	private func writeFigureID(into buffer: inout HTMLBuffer) {
		guard let safeID else { return }
		writeLiteral(" id=\"", into: &buffer)
		buffer.appendEscaped(safeID)
		writeLiteral("\"", into: &buffer)
	}

	private func writeEmptyState(into buffer: inout HTMLBuffer) {
		writeLiteral("<figure class=\"chart chart--empty\"", into: &buffer)
		writeFigureID(into: &buffer)
		writeLiteral(" role=\"img\" aria-label=\"", into: &buffer)
		buffer.appendEscaped(accessibleName)
		writeLiteral("\"><figcaption class=\"chart__empty\"><span class=\"chart__empty-title\">No data</span>", into: &buffer)
		writeLiteral("<span class=\"chart__empty-message\">Add points to display a chart.</span></figcaption>", into: &buffer)
		writeLiteral("</figure>", into: &buffer)
	}

	/// the figure's accessible name: an explicit label wins, then the chart's
	/// own title — the name a sighted reader already has — and only then the
	/// mark count.
	private var accessibleName: String {
		if let ariaLabel, ariaLabel.contains(where: { !$0.isWhitespace }) { return ariaLabel }
		if let title = resolved.title, title.contains(where: { !$0.isWhitespace }) { return title }
		let count = resolved.marks.filter { $0.style.cssClasses.contains("chart__mark") }.count
		return "Chart with \(count) \(count == 1 ? "mark" : "marks")"
	}

	// MARK: defs

	/// one `<linearGradient>` per distinct gradient in paint order; the id is a
	/// content hash, so the same gradient paints the same id on every render and
	/// two different gradients never share one.
	private func writeGradientDefs(into buffer: inout HTMLBuffer) {
		var seen = Set<String>()
		var opened = false
		for shape in resolved.marks {
			guard let gradient = shape.style.gradient else { continue }
			let gradientID = self.gradientID(gradient)
			guard seen.insert(gradientID).inserted else { continue }
			if !opened {
				writeLiteral("<defs>", into: &buffer)
				opened = true
			}
			writeLiteral("<linearGradient id=\"", into: &buffer)
			buffer.append(gradientID)
			writeLiteral("\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">", into: &buffer)
			let count = max(gradient.stops.count, 1)
			for (index, stop) in gradient.stops.enumerated() {
				let offset = gradient.stops.count <= 1 ? 0 : Double(index) / Double(count - 1)
				writeLiteral("<stop offset=\"", into: &buffer)
				writeNumber(offset * 100, into: &buffer)
				writeLiteral("%\" style=\"stop-color:", into: &buffer)
				buffer.appendEscaped(stop.color.cssExpression())
				writeLiteral("\"", into: &buffer)
				if stop.opacity != 1 {
					writeLiteral(" stop-opacity=\"", into: &buffer)
					writeNumber(stop.opacity, into: &buffer)
					writeLiteral("\"", into: &buffer)
				}
				writeLiteral("/>", into: &buffer)
			}
			writeLiteral("</linearGradient>", into: &buffer)
		}
		if opened { writeLiteral("</defs>", into: &buffer) }
	}

	/// a stable, deterministic id for one gradient: fnv-1a over every stop's css
	/// expression and opacity. no randomness, no per-process state.
	private func gradientID(_ gradient: ChartGradient) -> String {
		var hash: UInt64 = 0xcbf2_9ce4_8422_2325
		for stop in gradient.stops {
			for scalar in stop.color.cssExpression().unicodeScalars {
				hash ^= UInt64(scalar.value)
				hash = hash &* 0x0000_0100_0000_01b3
			}
			for scalar in coordinateText(stop.opacity).unicodeScalars {
				hash ^= UInt64(scalar.value)
				hash = hash &* 0x0000_0100_0000_01b3
			}
		}
		return "chart-grad-" + String(hash, radix: 16)
	}

	// MARK: grid

	private func writeGrid(into buffer: inout HTMLBuffer) {
		for line in resolved.gridLines {
			writeLiteral("<line class=\"", into: &buffer)
			writeLiteral(line.axis == .x ? "chart__grid chart__grid--v" : "chart__grid", into: &buffer)
			writeLiteral("\" x1=\"", into: &buffer)
			writeNumber(line.x1, into: &buffer)
			writeLiteral("\" y1=\"", into: &buffer)
			writeNumber(line.y1, into: &buffer)
			writeLiteral("\" x2=\"", into: &buffer)
			writeNumber(line.x2, into: &buffer)
			writeLiteral("\" y2=\"", into: &buffer)
			writeNumber(line.y2, into: &buffer)
			writeLiteral("\"/>", into: &buffer)
		}
	}

	// MARK: marks

	private func writeMarks(into buffer: inout HTMLBuffer) {
		var markIndex = 0
		for shape in resolved.marks {
			// the structural address counts *marks*, not painted shapes: a
			// decoration (the baseline, an axis title) occupies no slot, so a
			// chart's first interactive mark is always `child("mark").child(0)`.
			let slot: Int?
			if shape.hit != nil {
				slot = markIndex
				markIndex += 1
			} else {
				slot = nil
			}
			writeMark(shape, markIndex: slot, into: &buffer)
		}
	}

	/// one resolved shape, painted.
	///
	/// the shape's css class list decides the wrapper: a *filled* mark carries
	/// its classes on a `<g>` around the painted shape (so the stylesheet's
	/// `.chart__point circle` / `.chart__sector path` descendant rules match),
	/// while a bar carries them on the rect itself — the element a click
	/// targets, and the one the hover-tip sibling selector names.
	///
	/// `markIndex` is the shape's ordinal among interactive marks: under a
	/// typed root it is the mark's structural address inside the chart.
	private func writeMark(_ shape: ResolvedMarkShape, markIndex: Int?, into buffer: inout HTMLBuffer) {
		let classes = shape.style.cssClasses
		if classes.contains("chart__bar") { writeBar(shape, markIndex: markIndex, into: &buffer); return }
		if classes.contains("chart__rect") { writeCell(shape, markIndex: markIndex, into: &buffer); return }
		if classes.contains("chart__point") { writeGrouped(shape, markIndex: markIndex, into: &buffer); return }
		if classes.contains("chart__sector") { writeGrouped(shape, markIndex: markIndex, into: &buffer); return }
		if classes.contains("chart__radar-vertex") { writeGrouped(shape, markIndex: markIndex, into: &buffer); return }
		writePainted(shape, markIndex: markIndex, into: &buffer)
	}

	/// a bar: the rect carries the class list, its id and its transport
	/// attributes; the tip is the rect's next sibling, which is the pair the
	/// stylesheet's `.chart__bar:hover + .chart__tip` rule reveals.
	private func writeBar(_ shape: ResolvedMarkShape, markIndex: Int?, into buffer: inout HTMLBuffer) {
		writeLiteral("<g", into: &buffer)
		writeOpacity(shape.style.opacity, into: &buffer)
		writeLiteral(">", into: &buffer)
		writeMarkTitle(shape, into: &buffer)
		writeElement(
			shape,
			classes: shape.style.cssClasses,
			hit: shape.hit,
			markIndex: markIndex,
			extra: [],
			styles: colorStyles(shape.style, directStroke: false),
			into: &buffer
		)
		writeTip(shape.tooltip, into: &buffer)
		writeLiteral("</g>", into: &buffer)
	}

	/// a heatmap cell: classes on the group (the rect inherits fill/stroke), the
	/// cell's intensity as `fill-opacity` on the rect itself.
	private func writeCell(_ shape: ResolvedMarkShape, markIndex: Int?, into buffer: inout HTMLBuffer) {
		writeLiteral("<g", into: &buffer)
		writeClasses(shape.style.cssClasses, into: &buffer)
		writeIdentity(shape.hit, markIndex: markIndex, into: &buffer)
		writeStyles(colorStyles(shape.style, directStroke: false), into: &buffer)
		writeLiteral(">", into: &buffer)
		writeMarkTitle(shape, into: &buffer)
		let intensity = shape.style.opacity == 1 ? [] : ["fill-opacity: \(coordinateText(shape.style.opacity))"]
		writeElement(
			shape,
			classes: [],
			hit: nil,
			markIndex: nil,
			extra: [],
			styles: intensity,
			into: &buffer
		)
		writeTip(shape.tooltip, into: &buffer)
		writeLiteral("</g>", into: &buffer)
	}

	/// a filled mark whose stylesheet rules reach *inside* the group: point,
	/// sector, radar vertex. the tip follows the group so the sibling-hover
	/// selector can reveal it.
	private func writeGrouped(_ shape: ResolvedMarkShape, markIndex: Int?, into buffer: inout HTMLBuffer) {
		writeLiteral("<g", into: &buffer)
		writeClasses(shape.style.cssClasses, into: &buffer)
		writeIdentity(shape.hit, markIndex: markIndex, into: &buffer)
		writeStyles(colorStyles(shape.style, directStroke: false), into: &buffer)
		writeOpacity(shape.style.opacity, into: &buffer)
		writeLiteral(">", into: &buffer)
		writeMarkTitle(shape, into: &buffer)
		writeElement(shape, classes: [], hit: nil, markIndex: nil, extra: [], styles: [], into: &buffer)
		writeLiteral("</g>", into: &buffer)
		writeTip(shape.tooltip, into: &buffer)
	}

	/// a mark that paints its own element: line, area, rule, radar polygon,
	/// gauge arc, grid furniture, and every text decoration.
	private func writePainted(_ shape: ResolvedMarkShape, markIndex: Int?, into buffer: inout HTMLBuffer) {
		if case .text = shape.geometry {
			writeTextElement(shape, into: &buffer)
			return
		}
		let classes = shape.style.cssClasses
		var extra: [String] = []
		if classes.contains("chart__rule") {
			if shape.style.lineWidth > 0 { extra.append(" stroke-width=\"\(coordinateText(shape.style.lineWidth))\"") }
			if !shape.style.dash.isEmpty { extra.append(" stroke-dasharray=\"\(dashText(shape.style.dash))\"") }
		}
		if classes.contains("chart__line") {
			let width = shape.style.lineWidth > 0 ? shape.style.lineWidth : 2
			extra.append(" stroke-width=\"\(coordinateText(width))\"")
			if !shape.style.dash.isEmpty { extra.append(" stroke-dasharray=\"\(dashText(shape.style.dash))\"") }
		}
		if classes.contains("chart__radial") || classes.contains("chart__radial-track") {
			extra.append(" fill=\"none\"")
			if shape.style.lineWidth > 0 { extra.append(" stroke-width=\"\(coordinateText(shape.style.lineWidth))\"") }
			if classes.contains("chart__radial") { extra.append(" stroke-linecap=\"round\"") }
		}
		if classes.contains("chart__mark") { extra.append(opacityAttribute(shape.style.opacity)) }
		var styles = colorStyles(shape.style, directStroke: classes.contains("chart__rule"))
		// a gradient is an inline `fill` declaration, not the presentation
		// attribute: `.chart__area` sets `fill` in the sheet, and a stylesheet
		// declaration beats a presentation attribute — the attribute form would
		// paint the flat colour and silently drop the gradient.
		if let gradient = shape.style.gradient {
			styles.append("fill:url(#\(gradientID(gradient)))")
		}
		writeElement(
			shape,
			classes: classes,
			hit: shape.hit,
			markIndex: markIndex,
			extra: extra,
			styles: styles,
			into: &buffer
		)
	}

	/// the painted svg element for one shape's geometry.
	private func writeElement(
		_ shape: ResolvedMarkShape,
		classes: [String],
		hit: ChartMarkHit?,
		markIndex: Int?,
		extra: [String],
		styles: [String],
		into buffer: inout HTMLBuffer
	) {
		switch shape.geometry {
		case .rect(let x, let y, let width, let height, let cornerRadius):
			writeLiteral("<rect", into: &buffer)
			writeClasses(classes, into: &buffer)
			writeIdentity(hit, markIndex: markIndex, into: &buffer)
			writeLiteral(" x=\"", into: &buffer)
			writeNumber(x, into: &buffer)
			writeLiteral("\" y=\"", into: &buffer)
			writeNumber(y, into: &buffer)
			writeLiteral("\" width=\"", into: &buffer)
			writeNumber(width, into: &buffer)
			writeLiteral("\" height=\"", into: &buffer)
			writeNumber(height, into: &buffer)
			writeLiteral("\" rx=\"", into: &buffer)
			writeNumber(cornerRadius, into: &buffer)
			writeLiteral("\"", into: &buffer)
			writeExtra(extra, into: &buffer)
			writeStyles(styles, into: &buffer)
			writeLiteral("/>", into: &buffer)
		case .path(let d, _):
			writeLiteral("<path", into: &buffer)
			writeClasses(classes, into: &buffer)
			writeIdentity(hit, markIndex: markIndex, into: &buffer)
			writeLiteral(" d=\"", into: &buffer)
			buffer.appendEscaped(d)
			writeLiteral("\"", into: &buffer)
			writeExtra(extra, into: &buffer)
			writeStyles(styles, into: &buffer)
			writeLiteral("/>", into: &buffer)
		case .circle(let cx, let cy, let r):
			writeLiteral("<circle", into: &buffer)
			writeClasses(classes, into: &buffer)
			writeIdentity(hit, markIndex: markIndex, into: &buffer)
			writeLiteral(" cx=\"", into: &buffer)
			writeNumber(cx, into: &buffer)
			writeLiteral("\" cy=\"", into: &buffer)
			writeNumber(cy, into: &buffer)
			writeLiteral("\" r=\"", into: &buffer)
			writeNumber(r, into: &buffer)
			writeLiteral("\"", into: &buffer)
			writeExtra(extra, into: &buffer)
			writeStyles(styles, into: &buffer)
			writeLiteral("/>", into: &buffer)
		case .line(let x1, let y1, let x2, let y2):
			writeLiteral("<line", into: &buffer)
			writeClasses(classes, into: &buffer)
			writeIdentity(hit, markIndex: markIndex, into: &buffer)
			writeLiteral(" x1=\"", into: &buffer)
			writeNumber(x1, into: &buffer)
			writeLiteral("\" y1=\"", into: &buffer)
			writeNumber(y1, into: &buffer)
			writeLiteral("\" x2=\"", into: &buffer)
			writeNumber(x2, into: &buffer)
			writeLiteral("\" y2=\"", into: &buffer)
			writeNumber(y2, into: &buffer)
			writeLiteral("\"", into: &buffer)
			writeExtra(extra, into: &buffer)
			writeStyles(styles, into: &buffer)
			writeLiteral("/>", into: &buffer)
		case .text:
			writeTextElement(shape, into: &buffer)
		}
	}

	private func writeTextElement(_ shape: ResolvedMarkShape, into buffer: inout HTMLBuffer) {
		guard case .text(let x, let y, let value, let anchor, _) = shape.geometry else { return }
		writeLiteral("<text", into: &buffer)
		writeClasses(shape.style.cssClasses, into: &buffer)
		writeLiteral(" x=\"", into: &buffer)
		writeNumber(x, into: &buffer)
		writeLiteral("\" y=\"", into: &buffer)
		writeNumber(y, into: &buffer)
		writeLiteral("\" text-anchor=\"", into: &buffer)
		buffer.appendEscaped(anchor)
		writeLiteral("\">", into: &buffer)
		buffer.appendEscaped(value)
		writeLiteral("</text>", into: &buffer)
	}

	/// the browser's own hover text. a decorated mark carries the tip text as a
	/// `<title>`; that is what a hover shows when css is unavailable, and it is
	/// the legacy renderer's behaviour.
	private func writeMarkTitle(_ shape: ResolvedMarkShape, into buffer: inout HTMLBuffer) {
		if let tooltip = shape.tooltip, !tooltip.text.isEmpty {
			writeLiteral("<title>", into: &buffer)
			buffer.appendEscaped(tooltip.text)
			writeLiteral("</title>", into: &buffer)
			return
		}
		guard let hit = shape.hit else { return }
		let label = hit.series ?? hit.category
		writeLiteral("<title>", into: &buffer)
		if let value = hit.value {
			buffer.appendEscaped(label + " " + ChartValueFormat.format(value, style: .automatic))
		} else {
			buffer.appendEscaped(label)
		}
		writeLiteral("</title>", into: &buffer)
	}

	private func writeTip(_ tooltip: ResolvedTooltip?, into buffer: inout HTMLBuffer) {
		guard let tooltip, !tooltip.text.isEmpty else { return }
		let width = max(30, Double(tooltip.text.count) * 6.65 + 16)
		let boxX = tooltip.x - width / 2
		let boxY = tooltip.y - 30
		writeLiteral("<g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"", into: &buffer)
		writeNumber(boxX, into: &buffer)
		writeLiteral("\" y=\"", into: &buffer)
		writeNumber(boxY, into: &buffer)
		writeLiteral("\" width=\"", into: &buffer)
		writeNumber(width, into: &buffer)
		writeLiteral("\" height=\"20\" rx=\"4\"/><text x=\"", into: &buffer)
		writeNumber(tooltip.x, into: &buffer)
		writeLiteral("\" y=\"", into: &buffer)
		writeNumber(boxY + 14, into: &buffer)
		writeLiteral("\" text-anchor=\"middle\">", into: &buffer)
		buffer.appendEscaped(tooltip.text)
		writeLiteral("</text></g>", into: &buffer)
	}

	// MARK: selection

	private func writeSelection(into buffer: inout HTMLBuffer) {
		guard let selection = resolved.selection else { return }
		writeLiteral("<line class=\"chart__selection\" x1=\"", into: &buffer)
		if selection.width <= selection.height {
			let x = selection.x + selection.width / 2
			writeNumber(x, into: &buffer)
			writeLiteral("\" y1=\"", into: &buffer)
			writeNumber(selection.y, into: &buffer)
			writeLiteral("\" x2=\"", into: &buffer)
			writeNumber(x, into: &buffer)
			writeLiteral("\" y2=\"", into: &buffer)
			writeNumber(selection.y + selection.height, into: &buffer)
			writeLiteral("\"/>", into: &buffer)
			return
		}
		let y = selection.y + selection.height / 2
		writeNumber(selection.x, into: &buffer)
		writeLiteral("\" y1=\"", into: &buffer)
		writeNumber(y, into: &buffer)
		writeLiteral("\" x2=\"", into: &buffer)
		writeNumber(selection.x + selection.width, into: &buffer)
		writeLiteral("\" y2=\"", into: &buffer)
		writeNumber(y, into: &buffer)
		writeLiteral("\"/>", into: &buffer)
	}

	// MARK: ticks

	private func writeTicks(into buffer: inout HTMLBuffer) {
		for tick in resolved.ticks {
			switch (tick.axis, tick.anchor) {
			case (.y, "start"):
				writeAxisLabel(
					classes: "chart__axis-label",
					x: metrics.plotRight + 6,
					y: tick.position + 3,
					anchor: "start",
					text: tick.label,
					into: &buffer
				)
			case (.y, _):
				writeAxisLabel(
					classes: "chart__axis-label",
					x: metrics.plotLeft - 6,
					y: tick.position + 3,
					anchor: "end",
					text: tick.label,
					into: &buffer
				)
			case (.x, "top"):
				writeAxisLabel(
					classes: "chart__axis-label chart__axis-label--x",
					x: tick.position,
					y: metrics.plotTop - 8,
					anchor: "middle",
					text: tick.label,
					into: &buffer
				)
			case (.x, _):
				writeAxisLabel(
					classes: "chart__axis-label chart__axis-label--x",
					x: tick.position,
					y: metrics.plotBottom + 16,
					anchor: "middle",
					text: tick.label,
					into: &buffer
				)
			}
		}
	}

	private func writeAxisLabel(
		classes: StaticString,
		x: Double,
		y: Double,
		anchor: StaticString,
		text: String,
		into buffer: inout HTMLBuffer
	) {
		writeLiteral("<text class=\"", into: &buffer)
		writeLiteral(classes, into: &buffer)
		writeLiteral("\" x=\"", into: &buffer)
		writeNumber(x, into: &buffer)
		writeLiteral("\" y=\"", into: &buffer)
		writeNumber(y, into: &buffer)
		writeLiteral("\" text-anchor=\"", into: &buffer)
		writeLiteral(anchor, into: &buffer)
		writeLiteral("\">", into: &buffer)
		buffer.appendEscaped(text)
		writeLiteral("</text>", into: &buffer)
	}

	// MARK: legend, donut centre, screen-reader table

	private func writeLegend(into buffer: inout HTMLBuffer) {
		guard !resolved.legendItems.isEmpty else { return }
		writeLiteral("<figcaption class=\"chart__legend chart__legend--", into: &buffer)
		writeLiteral(legendSide, into: &buffer)
		writeLiteral("\">", into: &buffer)
		for item in resolved.legendItems {
			writeLiteral("<span class=\"chart__legend-item\"><span class=\"chart__swatch ", into: &buffer)
			buffer.appendEscaped(item.cssClass)
			writeLiteral("\"></span>", into: &buffer)
			buffer.appendEscaped(item.label)
			writeLiteral("</span>", into: &buffer)
		}
		writeLiteral("</figcaption>", into: &buffer)
	}

	private var legendSide: StaticString {
		switch resolved.legendPosition {
		case .top: return "top"
		case .leading: return "left"
		case .trailing: return "right"
		case .bottom, .automatic, .hidden: return "bottom"
		}
	}

	private func writeDonutCenter(into buffer: inout HTMLBuffer) {
		guard let center = resolved.donutCenter else { return }
		writeLiteral("<figcaption class=\"chart__donut-center\"><span class=\"chart__donut-value\">", into: &buffer)
		buffer.appendEscaped(center.value)
		writeLiteral("</span>", into: &buffer)
		if let label = center.label {
			writeLiteral("<span class=\"chart__donut-label\">", into: &buffer)
			buffer.appendEscaped(label)
			writeLiteral("</span>", into: &buffer)
		}
		writeLiteral("</figcaption>", into: &buffer)
	}

	private func writeTable(into buffer: inout HTMLBuffer) {
		guard let table = resolved.accessibilityTable else { return }
		writeLiteral("<table class=\"chart__sr\" role=\"presentation\"><caption>", into: &buffer)
		buffer.appendEscaped(resolved.title ?? "Chart data")
		writeLiteral("</caption><thead><tr>", into: &buffer)
		for column in table.header {
			writeLiteral("<th scope=\"col\">", into: &buffer)
			buffer.appendEscaped(column)
			writeLiteral("</th>", into: &buffer)
		}
		writeLiteral("</tr></thead><tbody>", into: &buffer)
		for row in table.rows {
			writeLiteral("<tr>", into: &buffer)
			for (index, cell) in row.enumerated() {
				if index == 0 {
					writeLiteral("<th scope=\"row\">", into: &buffer)
					buffer.appendEscaped(cell)
					writeLiteral("</th>", into: &buffer)
				} else {
					writeLiteral("<td>", into: &buffer)
					buffer.appendEscaped(cell)
					writeLiteral("</td>", into: &buffer)
				}
			}
			writeLiteral("</tr>", into: &buffer)
		}
		writeLiteral("</tbody></table>", into: &buffer)
	}

	// MARK: attribute helpers

	private func writeClasses(_ classes: [String], into buffer: inout HTMLBuffer) {
		guard !classes.isEmpty else { return }
		writeLiteral(" class=\"", into: &buffer)
		writeJoined(classes, separator: " ", into: &buffer)
		writeLiteral("\"", into: &buffer)
	}

	/// one `style` attribute from its declarations, in order.
	private func writeStyles(_ declarations: [String], into buffer: inout HTMLBuffer) {
		guard !declarations.isEmpty else { return }
		writeLiteral(" style=\"", into: &buffer)
		writeJoined(declarations, separator: ";", into: &buffer)
		writeLiteral("\"", into: &buffer)
	}

	/// the mark's attributes no vocabulary owns: streamed as they were composed.
	private func writeExtra(_ attributes: [String], into buffer: inout HTMLBuffer) {
		for attribute in attributes { buffer.append(attribute) }
	}

	/// `values` joined by `separator`, every value escaped on its own.
	///
	/// a separator is a single unescaped ascii byte, so joining the escaped
	/// values is the same byte sequence as escaping the joined string — the
	/// separator cannot hide inside an escape, and every escape is pure ascii.
	private func writeJoined(_ values: [String], separator: StaticString, into buffer: inout HTMLBuffer) {
		var first = true
		for value in values {
			if first {
				first = false
			} else {
				writeLiteral(separator, into: &buffer)
			}
			buffer.appendEscaped(value)
		}
	}

	/// the mark's own id plus whatever the transport adds.
	///
	/// a typed root re-addresses the hit itself — the wiring is handed the
	/// same structural identity the element renders, so a routed control and
	/// its id cannot drift. without one, the layout's readable mark id ships
	/// unchanged.
	///
	/// a hooked render mints the element id (`i-…`) from that hit and writes
	/// `data-testid="<prefix>-<label>"` beside it: the id stays opaque, the
	/// gate's selector stays readable, and the routing pair the wiring
	/// contributes is the hit's own id either way. an unhooked render takes
	/// neither branch and emits exactly the bytes it always has.
	///
	/// an anonymous chart's hit has an empty `markID`: no `id` and no
	/// `data-testid` paint, while the wiring still writes its action so an
	/// island can route the click.
	private func writeIdentity(_ hit: ChartMarkHit?, markIndex: Int?, into buffer: inout HTMLBuffer) {
		guard let hit else { return }
		let identified = identify(hit, markIndex: markIndex)
		if !identified.markID.isEmpty {
			let elementID = root == nil && markHook != nil
				? MintedDOMTarget(identified.markID).token.domID
				: identified.markID
			writeLiteral(" id=\"", into: &buffer)
			buffer.appendEscaped(elementID)
			writeLiteral("\"", into: &buffer)
			if let markHook {
				writeLiteral(" data-testid=\"", into: &buffer)
				buffer.appendEscaped(markHook + "-" + markLabel(of: hit))
				writeLiteral("\"", into: &buffer)
			}
		}
		wiring.writeAttributes(for: identified, markIndex: markIndex, into: &buffer)
	}

	/// the hit this element renders: re-addressed at the typed root's slot when
	/// one is declared, the layout's own hit otherwise.
	private func identify(_ hit: ChartMarkHit, markIndex: Int?) -> ChartMarkHit {
		guard let root, let markIndex else { return hit }
		return hit.addressed(at: root.child("mark").child(markIndex))
	}

	/// the layout's readable label for a mark: the suffix it already folds
	/// into `markID` after the chart's own `-mark-` separator.
	///
	/// the hook prefix replaces only the id's readable *head*, so a bar's
	/// `smoke-chart-mark-Jan-Atlas` keeps that spelling as its `data-testid`
	/// even when its element id mints to `i-…`. a hit that does not carry the
	/// layout's prefix (a caller-built hit) is its own label.
	private func markLabel(of hit: ChartMarkHit) -> String {
		guard let safeID, hit.markID.hasPrefix(safeID + "-mark-") else { return hit.markID }
		return String(hit.markID.dropFirst(safeID.count + "-mark-".count))
	}

	private func writeOpacity(_ opacity: Double, into buffer: inout HTMLBuffer) {
		guard opacity != 1 else { return }
		writeLiteral(" opacity=\"", into: &buffer)
		writeNumber(opacity, into: &buffer)
		writeLiteral("\"", into: &buffer)
	}

	private func opacityAttribute(_ opacity: Double) -> String {
		opacity == 1 ? "" : " opacity=\"\(coordinateText(opacity))\""
	}

	/// the color override for a mark the palette classes cannot paint: an
	/// explicit slot, a semantic token, or a caller's series mapping. the
	/// stylesheet reads `--chart-mark-color` for fills and strokes; a rule's
	/// own rule hard-codes the faint reference color, so a rule writes `stroke`
	/// directly.
	private func colorStyles(_ style: ResolvedStyle, directStroke: Bool) -> [String] {
		guard let declaration = colorDeclaration(style, directStroke: directStroke) else { return [] }
		return [declaration]
	}

	private func colorDeclaration(_ style: ResolvedStyle, directStroke: Bool) -> String? {
		guard !style.cssClasses.contains(where: { isSlotClass($0) }) else { return nil }
		guard case .automatic = style.color else {
			return directStroke ? "stroke:\(style.color.cssExpression())" : "--chart-mark-color:\(style.color.cssExpression())"
		}
		return nil
	}

	private func isSlotClass(_ name: String) -> Bool {
		guard name.hasPrefix("chart__c") else { return false }
		return ["chart__c1", "chart__c2", "chart__c3", "chart__c4", "chart__c5", "chart__c6", "chart__c7", "chart__c8"].contains(name)
	}

	private func dashText(_ dash: [Double]) -> String {
		dash.map(coordinateText).joined(separator: " ")
	}
}

// MARK: - the byte sink

/// append a compile-time string's bytes, with no `String` on the path.
///
/// the emitter's tags, attribute names and separators are fixed at compile
/// time, so they cost a pointer and a count rather than an allocation. this is
/// the local helper the brief allows until `HTMLBuffer` grows its own
/// `StaticString` door: one `appendBytes` of a contiguous ascii run.
@inline(__always)
private func writeLiteral(_ text: StaticString, into buffer: inout HTMLBuffer) {
	text.withUTF8Buffer { buffer.appendBytes($0) }
}

/// one viewbox coordinate's text, through the layout's single formatter.
///
/// `ChartCoordinate` is the layout's (and so the path builder's) rule too, which
/// is what makes a coordinate read identically in an attribute and in a path.
@inline(__always)
private func coordinateText(_ value: Double) -> String {
	ChartCoordinate.text(value)
}

/// one viewbox coordinate's bytes, through the layout's single formatter.
@inline(__always)
private func writeNumber(_ value: Double, into buffer: inout HTMLBuffer) {
	buffer.append(coordinateText(value))
}

// MARK: - structural mark identity

private extension ChartMarkHit {
	/// this hit, re-addressed at the token a typed root derives for its slot.
	///
	/// only the element id moves; the category, series and value the handler
	/// receives are the layout's. both the rendered attribute and the wiring
	/// read the returned hit, so a routed mark and its id stay one identity.
	func addressed(at token: IDToken) -> ChartMarkHit {
		ChartMarkHit(
			markID: token.domID,
			wireSlot: wireSlot,
			category: category,
			axis: axis,
			series: series,
			value: value
		)
	}
}
