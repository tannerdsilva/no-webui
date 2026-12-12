// MARK: - the resolved chart's svg emitter
//
// this is the second half of the two-phase pipeline: ``ChartSpec/resolve(widthOverride:)``
// turns a declaration into pixel geometry, and this file paints that geometry
// as one self-contained inline `<svg>` inside the design system's `.chart`
// figure. it knows nothing about a declaration — every coordinate, class, and
// tip is on the ``ResolvedChart`` it is handed — which is why the same emitter
// serves the host server (routed through `WebUIChart`) and the wasm island.
//
// the one thing the emitter cannot decide for itself is *transport*: a mark's
// click attributes belong to the server's event router or to the island's
// client reducer, and neither may be imported here (this module links into
// embedded wasm). ``ChartMarkWiring`` is that seam — a one-method generic port
// the caller specializes. the emitter still owns the mark's `id` (identity is
// geometry, not transport); the wiring contributes only the extra attributes
// its transport needs, and returns either an empty string or a string that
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
/// the returned string is spliced verbatim into the painted element's
/// attribute list, so it must be empty or begin with a space.
public protocol ChartMarkWiring: Sendable {
	/// the transport attributes for one interactive mark, or `""`.
	func attributes(for hit: ChartMarkHit) -> String
}

/// a chart that paints marks without routing their clicks.
///
/// this is the wiring a server-rendered chart with no `.onSelectMark` handler
/// uses: the marks still carry stable ids (so a caller can address them), but
/// nothing is registered and no click is delivered.
public struct StaticChartWiring: ChartMarkWiring {
	public init() {}

	public func attributes(for hit: ChartMarkHit) -> String { "" }
}

/// the wiring the wasm island uses: a click carries the mark's category to the
/// client-side reducer as a `chart-select` action, with no websocket traffic.
public struct IslandChartWiring: ChartMarkWiring {
	public init() {}

	public func attributes(for hit: ChartMarkHit) -> String {
		" data-island-action=\"chart-select~\(htmlEscape(hit.category))\""
	}
}

// MARK: - ChartSVGEmitter

/// paints a resolved chart as a single inline-svg figure.
///
/// the public door takes a declaration and resolves it; the package door takes
/// an already-resolved chart, which is what the island's resize loop holds.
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
		render(
			spec.resolve(widthOverride: width),
			id: spec.id,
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
		render(
			spec.resolve(widthOverride: width),
			root: root,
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
		paint(resolved, id: id, root: nil, ariaLabel: ariaLabel, markHook: markHook, wiring: wiring)
	}

	/// paint an already-resolved chart under a typed root.
	package static func render<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		root: ChartRoot,
		ariaLabel: String?,
		markHook: String? = nil,
		wiring: W
	) -> ViewNode {
		paint(resolved, id: root.id, root: root.token, ariaLabel: ariaLabel, markHook: markHook, wiring: wiring)
	}

	/// the one painter door: a resolved chart, the figure's id spelling, and
	/// the structural root when the marks derive from one.
	private static func paint<W: ChartMarkWiring>(
		_ resolved: ResolvedChart,
		id: String?,
		root: IDToken?,
		ariaLabel: String?,
		markHook: String?,
		wiring: W
	) -> ViewNode {
		let painter = ChartSVGPainter(resolved: resolved, id: id, root: root, ariaLabel: ariaLabel, markHook: markHook, wiring: wiring)
		return ViewNode.trusted(painter.markup, from: .other("chart-svg"))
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

	var markup: String {
		guard resolved.family != .empty else { return emptyMarkup }
		var out = figureOpen
		if let title = resolved.title {
			out += "<figcaption class=\"chart__title\">\(htmlEscape(title))</figcaption>"
		}
		out += plotOpen
		out += gradientDefs
		out += gridMarkup
		out += marksMarkup
		out += ticksMarkup
		out += selectionMarkup
		out += "</svg></div>"
		out += legendMarkup
		out += donutCenterMarkup
		out += tableMarkup
		out += "</figure>"
		return out
	}

	private var figureClass: String {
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
	private var figureOpen: String {
		var out = "<figure class=\"\(figureClass)\""
		if let safeID { out += " id=\"\(htmlEscape(safeID))\"" }
		out += " style=\"--chart-w:\(numText(metrics.width))px\" role=\"img\" aria-label=\"\(htmlEscape(accessibleName))\">"
		return out
	}

	private var plotOpen: String {
		let width = numText(metrics.width)
		let height = numText(metrics.height)
		return "<div class=\"chart__plot\"><svg class=\"chart__svg\" viewBox=\"0 0 \(width) \(height)\" width=\"\(width)\" height=\"\(height)\" role=\"presentation\">"
	}

	private var emptyMarkup: String {
		var out = "<figure class=\"chart chart--empty\""
		if let safeID { out += " id=\"\(htmlEscape(safeID))\"" }
		out += " role=\"img\" aria-label=\"\(htmlEscape(accessibleName))\">"
		out += "<figcaption class=\"chart__empty\"><span class=\"chart__empty-title\">No data</span>"
		out += "<span class=\"chart__empty-message\">Add points to display a chart.</span></figcaption>"
		out += "</figure>"
		return out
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
	private var gradientDefs: String {
		var defs = ""
		var seen = Set<String>()
		for shape in resolved.marks {
			guard let gradient = shape.style.gradient else { continue }
			let id = gradientID(gradient)
			guard seen.insert(id).inserted else { continue }
			defs += "<linearGradient id=\"\(id)\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
			let count = max(gradient.stops.count, 1)
			for (index, stop) in gradient.stops.enumerated() {
				let offset = gradient.stops.count <= 1 ? 0 : Double(index) / Double(count - 1)
				defs += "<stop offset=\"\(numText(offset * 100))%\" style=\"stop-color:\(htmlEscape(stop.color.cssExpression()))\""
				if stop.opacity != 1 {
					defs += " stop-opacity=\"\(numText(stop.opacity))\""
				}
				defs += "/>"
			}
			defs += "</linearGradient>"
		}
		return defs.isEmpty ? "" : "<defs>\(defs)</defs>"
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
			for scalar in numText(stop.opacity).unicodeScalars {
				hash ^= UInt64(scalar.value)
				hash = hash &* 0x0000_0100_0000_01b3
			}
		}
		return "chart-grad-" + String(hash, radix: 16)
	}

	// MARK: grid

	private var gridMarkup: String {
		var out = ""
		for line in resolved.gridLines {
			let classes = line.axis == .x ? "chart__grid chart__grid--v" : "chart__grid"
			out += "<line class=\"\(classes)\" x1=\"\(numText(line.x1))\" y1=\"\(numText(line.y1))\" x2=\"\(numText(line.x2))\" y2=\"\(numText(line.y2))\"/>"
		}
		return out
	}

	// MARK: marks

	private var marksMarkup: String {
		var out = ""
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
			out += markMarkup(shape, markIndex: slot)
		}
		return out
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
	private func markMarkup(_ shape: ResolvedMarkShape, markIndex: Int?) -> String {
		let classes = shape.style.cssClasses
		if classes.contains("chart__bar") { return barMarkup(shape, markIndex: markIndex) }
		if classes.contains("chart__rect") { return rectMarkup(shape, markIndex: markIndex) }
		if classes.contains("chart__point") { return groupedMarkup(shape, markIndex: markIndex) }
		if classes.contains("chart__sector") { return groupedMarkup(shape, markIndex: markIndex) }
		if classes.contains("chart__radar-vertex") { return groupedMarkup(shape, markIndex: markIndex) }
		return paintedMarkup(shape, markIndex: markIndex)
	}

	/// a bar: the rect carries the class list, its id and its transport
	/// attributes; the tip is the rect's next sibling, which is the pair the
	/// stylesheet's `.chart__bar:hover + .chart__tip` rule reveals.
	private func barMarkup(_ shape: ResolvedMarkShape, markIndex: Int?) -> String {
		var out = "<g\(opacityAttribute(shape.style.opacity))>"
		out += titleMarkup(shape)
		out += element(
			shape,
			classes: shape.style.cssClasses,
			identity: identityAttributes(shape.hit, markIndex: markIndex),
			attributes: "",
			styles: [colorDeclaration(shape.style, directStroke: false)].compactMap { $0 }
		)
		out += tipMarkup(shape.tooltip)
		return out + "</g>"
	}

	/// a heatmap cell: classes on the group (the rect inherits fill/stroke), the
	/// cell's intensity as `fill-opacity` on the rect itself.
	private func rectMarkup(_ shape: ResolvedMarkShape, markIndex: Int?) -> String {
		var out = "<g\(classAttribute(shape.style.cssClasses))\(identityAttributes(shape.hit, markIndex: markIndex))"
		out += styleAttribute([colorDeclaration(shape.style, directStroke: false)].compactMap { $0 })
		out += ">"
		out += titleMarkup(shape)
		let intensity = shape.style.opacity == 1 ? [] : ["fill-opacity: \(numText(shape.style.opacity))"]
		out += element(shape, classes: [], identity: "", attributes: "", styles: intensity)
		out += tipMarkup(shape.tooltip)
		return out + "</g>"
	}

	/// a filled mark whose stylesheet rules reach *inside* the group: point,
	/// sector, radar vertex. the tip follows the group so the sibling-hover
	/// selector can reveal it.
	private func groupedMarkup(_ shape: ResolvedMarkShape, markIndex: Int?) -> String {
		var out = "<g\(classAttribute(shape.style.cssClasses))\(identityAttributes(shape.hit, markIndex: markIndex))"
		out += styleAttribute([colorDeclaration(shape.style, directStroke: false)].compactMap { $0 })
		out += opacityAttribute(shape.style.opacity) + ">"
		out += titleMarkup(shape)
		out += element(shape, classes: [], identity: "", attributes: "", styles: [])
		out += "</g>"
		out += tipMarkup(shape.tooltip)
		return out
	}

	/// a mark that paints its own element: line, area, rule, radar polygon,
	/// gauge arc, grid furniture, and every text decoration.
	private func paintedMarkup(_ shape: ResolvedMarkShape, markIndex: Int?) -> String {
		if case .text = shape.geometry { return textElement(shape) }
		let classes = shape.style.cssClasses
		var attributes = ""
		if classes.contains("chart__rule") {
			if shape.style.lineWidth > 0 { attributes += " stroke-width=\"\(numText(shape.style.lineWidth))\"" }
			if !shape.style.dash.isEmpty { attributes += " stroke-dasharray=\"\(dashText(shape.style.dash))\"" }
		}
		if classes.contains("chart__line") {
			attributes += " stroke-width=\"\(numText(shape.style.lineWidth > 0 ? shape.style.lineWidth : 2))\""
			if !shape.style.dash.isEmpty { attributes += " stroke-dasharray=\"\(dashText(shape.style.dash))\"" }
		}
		if classes.contains("chart__radial") || classes.contains("chart__radial-track") {
			attributes += " fill=\"none\""
			if shape.style.lineWidth > 0 { attributes += " stroke-width=\"\(numText(shape.style.lineWidth))\"" }
			if classes.contains("chart__radial") { attributes += " stroke-linecap=\"round\"" }
		}
		if classes.contains("chart__mark") { attributes += opacityAttribute(shape.style.opacity) }
		var styles = [colorDeclaration(shape.style, directStroke: classes.contains("chart__rule"))].compactMap { $0 }
		// a gradient is an inline `fill` declaration, not the presentation
		// attribute: `.chart__area` sets `fill` in the sheet, and a stylesheet
		// declaration beats a presentation attribute — the attribute form would
		// paint the flat colour and silently drop the gradient.
		if let gradient = shape.style.gradient {
			styles.append("fill:url(#\(gradientID(gradient)))")
		}
		return element(shape, classes: classes, identity: identityAttributes(shape.hit, markIndex: markIndex), attributes: attributes, styles: styles)
	}

	/// the painted svg element for one shape's geometry.
	private func element(
		_ shape: ResolvedMarkShape,
		classes: [String],
		identity: String,
		attributes: String,
		styles: [String]
	) -> String {
		let classText = classAttribute(classes)
		let style = styleAttribute(styles)
		switch shape.geometry {
		case .rect(let x, let y, let width, let height, let cornerRadius):
			return "<rect\(classText)\(identity) x=\"\(numText(x))\" y=\"\(numText(y))\" width=\"\(numText(width))\" height=\"\(numText(height))\" rx=\"\(numText(cornerRadius))\"\(attributes)\(style)/>"
		case .path(let d, _):
			return "<path\(classText)\(identity) d=\"\(htmlEscape(d))\"\(attributes)\(style)/>"
		case .circle(let cx, let cy, let r):
			return "<circle\(classText)\(identity) cx=\"\(numText(cx))\" cy=\"\(numText(cy))\" r=\"\(numText(r))\"\(attributes)\(style)/>"
		case .line(let x1, let y1, let x2, let y2):
			return "<line\(classText)\(identity) x1=\"\(numText(x1))\" y1=\"\(numText(y1))\" x2=\"\(numText(x2))\" y2=\"\(numText(y2))\"\(attributes)\(style)/>"
		case .text:
			return textElement(shape)
		}
	}

	/// one `style` attribute from its declarations, in order.
	private func styleAttribute(_ declarations: [String]) -> String {
		declarations.isEmpty ? "" : " style=\"\(htmlEscape(declarations.joined(separator: ";")))\""
	}

	private func textElement(_ shape: ResolvedMarkShape) -> String {
		guard case .text(let x, let y, let value, let anchor, _) = shape.geometry else { return "" }
		return "<text\(classAttribute(shape.style.cssClasses)) x=\"\(numText(x))\" y=\"\(numText(y))\" text-anchor=\"\(htmlEscape(anchor))\">\(htmlEscape(value))</text>"
	}

	/// the browser's own hover text. a decorated mark carries the tip text as a
	/// `<title>`; that is what a hover shows when css is unavailable, and it is
	/// the legacy renderer's behaviour.
	private func titleMarkup(_ shape: ResolvedMarkShape) -> String {
		if let tooltip = shape.tooltip, !tooltip.text.isEmpty {
			return "<title>\(htmlEscape(tooltip.text))</title>"
		}
		guard let hit = shape.hit else { return "" }
		let label = hit.series ?? hit.category
		if let value = hit.value {
			return "<title>\(htmlEscape(label + " " + ChartValueFormat.format(value, style: .automatic)))</title>"
		}
		return "<title>\(htmlEscape(label))</title>"
	}

	private func tipMarkup(_ tooltip: ResolvedTooltip?) -> String {
		guard let tooltip, !tooltip.text.isEmpty else { return "" }
		let width = max(30, Double(tooltip.text.count) * 6.65 + 16)
		let boxX = tooltip.x - width / 2
		let boxY = tooltip.y - 30
		return "<g class=\"chart__tip\" aria-hidden=\"true\">"
			+ "<rect x=\"\(numText(boxX))\" y=\"\(numText(boxY))\" width=\"\(numText(width))\" height=\"20\" rx=\"4\"/>"
			+ "<text x=\"\(numText(tooltip.x))\" y=\"\(numText(boxY + 14))\" text-anchor=\"middle\">\(htmlEscape(tooltip.text))</text>"
			+ "</g>"
	}

	// MARK: selection

	private var selectionMarkup: String {
		guard let selection = resolved.selection else { return "" }
		if selection.width <= selection.height {
			let x = numText(selection.x + selection.width / 2)
			return "<line class=\"chart__selection\" x1=\"\(x)\" y1=\"\(numText(selection.y))\" x2=\"\(x)\" y2=\"\(numText(selection.y + selection.height))\"/>"
		}
		let y = numText(selection.y + selection.height / 2)
		return "<line class=\"chart__selection\" x1=\"\(numText(selection.x))\" y1=\"\(y)\" x2=\"\(numText(selection.x + selection.width))\" y2=\"\(y)\"/>"
	}

	// MARK: ticks

	private var ticksMarkup: String {
		var out = ""
		for tick in resolved.ticks {
			switch (tick.axis, tick.anchor) {
			case (.y, "start"):
				out += "<text class=\"chart__axis-label\" x=\"\(numText(metrics.plotRight + 6))\" y=\"\(numText(tick.position + 3))\" text-anchor=\"start\">\(htmlEscape(tick.label))</text>"
			case (.y, _):
				out += "<text class=\"chart__axis-label\" x=\"\(numText(metrics.plotLeft - 6))\" y=\"\(numText(tick.position + 3))\" text-anchor=\"end\">\(htmlEscape(tick.label))</text>"
			case (.x, "top"):
				out += "<text class=\"chart__axis-label chart__axis-label--x\" x=\"\(numText(tick.position))\" y=\"\(numText(metrics.plotTop - 8))\" text-anchor=\"middle\">\(htmlEscape(tick.label))</text>"
			case (.x, _):
				out += "<text class=\"chart__axis-label chart__axis-label--x\" x=\"\(numText(tick.position))\" y=\"\(numText(metrics.plotBottom + 16))\" text-anchor=\"middle\">\(htmlEscape(tick.label))</text>"
			}
		}
		return out
	}

	// MARK: legend, donut centre, screen-reader table

	private var legendMarkup: String {
		guard !resolved.legendItems.isEmpty else { return "" }
		var out = "<figcaption class=\"chart__legend chart__legend--\(legendSide)\">"
		for item in resolved.legendItems {
			out += "<span class=\"chart__legend-item\"><span class=\"chart__swatch \(htmlEscape(item.cssClass))\"></span>\(htmlEscape(item.label))</span>"
		}
		return out + "</figcaption>"
	}

	private var legendSide: String {
		switch resolved.legendPosition {
		case .top: return "top"
		case .leading: return "left"
		case .trailing: return "right"
		case .bottom, .automatic, .hidden: return "bottom"
		}
	}

	private var donutCenterMarkup: String {
		guard let center = resolved.donutCenter else { return "" }
		var out = "<figcaption class=\"chart__donut-center\"><span class=\"chart__donut-value\">\(htmlEscape(center.value))</span>"
		if let label = center.label {
			out += "<span class=\"chart__donut-label\">\(htmlEscape(label))</span>"
		}
		return out + "</figcaption>"
	}

	private var tableMarkup: String {
		guard let table = resolved.accessibilityTable else { return "" }
		var out = "<table class=\"chart__sr\" role=\"presentation\">"
		out += "<caption>\(htmlEscape(resolved.title ?? "Chart data"))</caption>"
		out += "<thead><tr>"
		for column in table.header { out += "<th scope=\"col\">\(htmlEscape(column))</th>" }
		out += "</tr></thead><tbody>"
		for row in table.rows {
			out += "<tr>"
			for (index, cell) in row.enumerated() {
				out += index == 0
					? "<th scope=\"row\">\(htmlEscape(cell))</th>"
					: "<td>\(htmlEscape(cell))</td>"
			}
			out += "</tr>"
		}
		return out + "</tbody></table>"
	}

	// MARK: attribute helpers

	private func classAttribute(_ classes: [String]) -> String {
		classes.isEmpty ? "" : " class=\"\(htmlEscape(classes.joined(separator: " ")))\""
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
	private func identityAttributes(_ hit: ChartMarkHit?, markIndex: Int?) -> String {
		guard let hit else { return "" }
		let identified = root.flatMap { token in
			markIndex.map { hit.addressed(at: token.child("mark").child($0)) }
		} ?? hit
		let elementID = root == nil && markHook != nil
			? MintedDOMTarget(identified.markID).token.domID
			: identified.markID
		var out = " id=\"\(htmlEscape(elementID))\""
		if let markHook {
			out += " data-testid=\"\(htmlEscape(markHook + "-" + markLabel(of: hit)))\""
		}
		return out + wiring.attributes(for: identified)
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

	private func opacityAttribute(_ opacity: Double) -> String {
		opacity == 1 ? "" : " opacity=\"\(numText(opacity))\""
	}

	/// the color override for a mark the palette classes cannot paint: an
	/// explicit slot, a semantic token, or a caller's series mapping. the
	/// stylesheet reads `--chart-mark-color` for fills and strokes; a rule's
	/// own rule hard-codes the faint reference color, so a rule writes `stroke`
	/// directly.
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
		dash.map(numText).joined(separator: " ")
	}
}

// MARK: - coordinate text

/// a viewbox coordinate as text: two decimals at most, trailing zeros
/// stripped, never `-0`, never `nan`. the same convention the layout's path
/// builder uses, so a coordinate reads identically in an attribute and in a
/// path.
private func numText(_ value: Double) -> String {
	guard value.isFinite else { return "0" }
	var text = ChartMath.fixedString(value, decimals: 2)
	while text.hasSuffix("0") { text.removeLast() }
	if text.hasSuffix(".") { text.removeLast() }
	return text == "-0" ? "0" : text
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
			series: series,
			value: value
		)
	}
}
