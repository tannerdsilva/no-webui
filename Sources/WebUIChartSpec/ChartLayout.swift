// MARK: - the declared → resolved layout solver
//
// ``ChartSpec/resolve(widthOverride:)`` is the whole geometry engine: a pure
// function from a declaration to the pixel-space ``ResolvedChart`` an emitter
// paints. it performs no i/o and holds no state, so the same declaration and
// the same width always resolve to the same numbers — the property the layout
// tests rely on.
//
// the structural rule this file enforces: no mark lays out through a
// "is this axis categorical" branch. every cartesian coordinate is asked of a
// ``ResolvedAxisScale`` — a quantitative scale or a band scale, as one closed
// sum — so a rule, a heatmap cell, or a bar lands on a band axis by the same
// call that lands it on a numeric one, and a datum that cannot sit on an axis
// is skipped rather than silently drawn at zero.
//
// a declaration is painted as ONE family: the single-family precedence is
// `radar > radial > sector > cartesian` (see ``ChartSpec/resolve(widthOverride:)``
// below), and a mark of any other family is dropped from the geometry rather
// than painted out of place. the drop is observable, not silent — the resolved
// chart counts the excluded marks in ``ResolvedChart/droppedMarkCount`` and
// names their families in ``ResolvedChart/droppedFamilies``.
//
// this file is foundation-free and logging-free by construction.

import WebUIWire

extension ChartSpec {
	/// resolve this declaration into pixel-space geometry.
	///
	/// the width is the caller's override, else the configured aspect ratio
	/// applied to the configured height, clamped to a legible `160…4096`.
	///
	/// single-family precedence: a declaration paints as one family, and the
	/// highest-precedence family any mark carries wins —
	/// `radar > radial > sector > cartesian` (the empty state when there are
	/// no marks at all). marks of any other family are dropped from the
	/// geometry rather than painted out of place, and the drop is recorded:
	/// ``ResolvedChart/droppedMarkCount`` counts the excluded marks (one unit
	/// per ``ChartMark``) and ``ResolvedChart/droppedFamilies`` names their
	/// families in declaration order.
	package func resolve(widthOverride: Int? = nil) -> ResolvedChart {
		let height = Double(max(120, config.height))
		let requested = widthOverride ?? Int((Double(config.height) * config.aspectRatio).rounded())
		let width = Double(min(max(requested, 160), 4096))
		if marks.isEmpty { return emptyChart(width: width, height: height) }
		let families = marks.map { $0.payloadFamily }
		let winning: ChartFamily
		if families.contains(.radar) {
			winning = .radar
		} else if families.contains(.radial) {
			winning = .radial
		} else if families.contains(.polar) {
			winning = .polar
		} else {
			winning = .cartesian
		}
		let chart: ResolvedChart
		switch winning {
		case .radar: chart = radarChart(width: width, height: height)
		case .radial: chart = radialChart(width: width, height: height)
		case .polar: chart = polarChart(width: width, height: height)
		case .cartesian, .empty: chart = cartesianChart(width: width, height: height)
		}
		let dropped = families.filter { $0 != winning }
		var resolved = chart
		resolved.droppedMarkCount = dropped.count
		for family in dropped where !resolved.droppedFamilies.contains(family) {
			resolved.droppedFamilies.append(family)
		}
		return resolved
	}

	// MARK: frame

	/// the plot's frame: margins sized for the labels, titles, and legend the
	/// configuration asks for, and the plot rectangle inside them.
	func chartMetrics(width: Double, height: Double) -> ChartMetrics {
		let showsYLabel = config.yAxis.axisLabel != nil
		let showsXLabel = config.xAxis.axisLabel != nil
		let wantsY = config.yAxis.showsGrid || config.yAxis.showsTicks || showsYLabel
		let wantsX = config.xAxis.showsGrid || config.xAxis.showsTicks || showsXLabel
		let yTrailing = config.yAxis.position == .trailing
		let xTop = config.xAxis.position == .top
		let legendTrailing = config.legend.position == .trailing
		let legendTop = config.legend.position == .top
		let hasTitle = !config.title.isEmpty

		let baseLeft = yTrailing ? 16.0 : (showsYLabel ? 56.0 : (wantsY ? 44.0 : 16.0))
		// a banded y axis (a horizontal bar chart) sizes its left gutter to the
		// widest band label so the label never clips left of the viewbox; every
		// other chart keeps the fixed gutter it always had.
		let left: Double
		if !yTrailing, wantsY, config.yAxis.labelFormat != .hidden, config.yAxis.showsTicks || showsYLabel {
			left = bandedYLabelGutter(width: width, baseLeft: baseLeft)
		} else {
			left = baseLeft
		}
		var right = legendTrailing ? 108.0 : 16.0
		if yTrailing { right += showsYLabel ? 56.0 : 44.0 }
		var top = legendTop ? (hasTitle ? 64.0 : 44.0) : (hasTitle ? 44.0 : 20.0)
		if xTop { top += 28 }
		let bottom = xTop ? 16.0 : (wantsX ? 40.0 : 16.0)

		return ChartMetrics(
			width: width,
			height: height,
			plotLeft: left,
			plotTop: top,
			plotRight: width - right,
			plotBottom: height - bottom
		)
	}

	/// the left gutter a banded y axis needs for its longest label: the band
	/// labels measured at 12 px plus their gap, capped at 42% of the width so
	/// the plot is never starved. a quantitative y axis returns `baseLeft`.
	private func bandedYLabelGutter(width: Double, baseLeft: Double) -> Double {
		let data = axisData()
		guard isBanded(.y, data.y) else { return baseLeft }
		let labels: [String]
		if case .categorical(let domain?) = config.yScale {
			labels = domain
		} else {
			labels = data.y.categories
		}
		var widest = 0.0
		for label in labels where !label.isEmpty {
			widest = max(widest, ChartTextMetrics.width(label, size: 12))
		}
		guard widest > 0 else { return baseLeft }
		return min(max(baseLeft, widest + 14), max(baseLeft, width * 0.42))
	}

	var chartTitle: String? { config.title.isEmpty ? nil : config.title }

	private func emptyChart(width: Double, height: Double) -> ResolvedChart {
		ResolvedChart(metrics: chartMetrics(width: width, height: height), family: .empty, isEmpty: true, title: chartTitle)
	}

	/// the id html elements are named from; spaces are stripped because an html
	/// id may not contain one.
	private var safeId: String? { id.map { String($0.filter { $0 != " " }) } }

	/// a hit for this chart's mark. an anonymous chart still mints a hit — its
	/// ``ChartMarkHit/markID`` is empty, so no element id paints — while an
	/// island still reads the category it routes on.
	func hit(
		suffix: String,
		category: String,
		axis: ChartAxis = .x,
		series: String?,
		value: Double?
	) -> ChartMarkHit {
		let slot = series.map { "\(category)|\($0)" } ?? category
		return ChartMarkHit(
			markID: safeId.map { "\($0)-mark-\(suffix)" } ?? "",
			wireSlot: slot,
			category: category,
			axis: axis,
			series: series,
			value: value
		)
	}

	/// the selected category label, when the declaration's selection addresses
	/// a category (`nil` for a numeric selection or none).
	var selectedCategoryLabel: String? {
		guard case .category(let category)? = config.selection?.value else { return nil }
		return category
	}

	/// whether `label` is the selected category on any axis: polar, radar and
	/// radial marks carry no cartesian band axis.
	func isSelectedValue(_ label: String) -> Bool {
		selectedCategoryLabel == label
	}
}

// MARK: - small shared helpers

/// `plottable` as a human string: a category verbatim, a number through the
/// axis formatter, a timestamp as a short date.
func plottableText(_ plottable: Plottable) -> String {
	switch plottable {
	case .category(let category): return category
	case .number(let value): return ChartValueFormat.format(value, style: .automatic)
	case .timestamp(let seconds): return ChartValueFormat.formatTimestamp(seconds, style: .timestampShort)
	}
}

func extentPlottable(_ extent: MarkExtent) -> Plottable? {
	switch extent {
	case .value(let value): return value.value
	case .range(let start, _): return start.value
	}
}

/// the magnitude a mark plots, if it plots one.
func magnitude(of mark: ChartMark) -> Double? {
	switch mark.payload {
	case .bar(let bar):
		let extent = bar.orientation == .horizontal ? bar.x : bar.y
		return extentValue(extent)
	case .area(let area): return extentValue(area.y)
	case .line(let line): return line.y.value.numericValue
	case .point(let point): return point.y.value.numericValue
	default: return nil
	}
}

func extentValue(_ extent: MarkExtent) -> Double? {
	switch extent {
	case .value(let value): return value.value.numericValue
	case .range(_, let end): return end.value.numericValue
	}
}

func extentRange(_ extent: MarkExtent) -> (Double, Double)? {
	switch extent {
	case .value(let value):
		guard let number = value.value.numericValue else { return nil }
		return (number, number)
	case .range(let start, let end):
		guard let low = start.value.numericValue, let high = end.value.numericValue else { return nil }
		return (low, high)
	}
}

func isRange(_ extent: MarkExtent) -> Bool {
	if case .range = extent { return true }
	return false
}

extension ChartMark {
	/// the family this mark's payload paints in.
	///
	/// `.radar`, `.radial`, and `.sector` name their own families; every
	/// other payload — bar, line, area, point, rect, rule — lays out on
	/// cartesian axes, which is why cartesian is the fallthrough.
	fileprivate var payloadFamily: ChartFamily {
		switch payload {
		case .radar: return .radar
		case .radial: return .radial
		case .sector: return .polar
		case .bar, .line, .area, .point, .rect, .rule: return .cartesian
		}
	}
}

// MARK: - numeric text

/// a viewbox coordinate as text: two decimals at most, trailing zeros
/// stripped, never `-0`, never `nan`.
///
/// one implementation for the two doors that spell a coordinate: the layout's
/// path builder and the emitter's attribute writer. the contract they share is
/// that a coordinate reads identically in an attribute and in a path, and two
/// copies of this rule could not promise that — so the emitter calls this and
/// the path builder below is its local spelling.
package enum ChartCoordinate {
	/// the coordinate's decimal text.
	package static func text(_ value: Double) -> String {
		guard value.isFinite else { return "0" }
		var text = ChartMath.fixedString(value, decimals: 2)
		while text.hasSuffix("0") { text.removeLast() }
		if text.hasSuffix(".") { text.removeLast() }
		return text == "-0" ? "0" : text
	}
}

func num(_ value: Double) -> String {
	ChartCoordinate.text(value)
}

// MARK: - path geometry

/// a straight-or-curved path through `points`, in the requested interpolation.
func linePath(_ points: [(x: Double, y: Double)], _ interpolation: InterpolationMethod) -> String {
	guard let first = points.first else { return "" }
	var d = "M\(num(first.x)),\(num(first.y))"
	switch interpolation {
	case .linear:
		for index in 1..<points.count {
			d += " L\(num(points[index].x)),\(num(points[index].y))"
		}
	case .stepStart:
		for index in 1..<points.count {
			d += " L\(num(points[index - 1].x)),\(num(points[index].y))"
			d += " L\(num(points[index].x)),\(num(points[index].y))"
		}
	case .stepEnd:
		for index in 1..<points.count {
			d += " L\(num(points[index].x)),\(num(points[index - 1].y))"
			d += " L\(num(points[index].x)),\(num(points[index].y))"
		}
	case .cardinal(let tension):
		for index in 1..<points.count {
			d += splineSegment(points, index, k: (1 - tension) / 6)
		}
	case .catmullRom:
		for index in 1..<points.count {
			d += splineSegment(points, index, k: 1.0 / 6.0)
		}
	case .monotone:
		d += monotonePath(points)
	}
	return d
}

/// one cubic-bezier segment of a uniform cardinal/catmull-rom spline.
private func splineSegment(_ points: [(x: Double, y: Double)], _ index: Int, k: Double) -> String {
	let a = points[index - 1]
	let b = points[index]
	let before = index >= 2 ? points[index - 2] : a
	let after = index + 1 < points.count ? points[index + 1] : b
	let c1x = a.x + (b.x - before.x) * k
	let c1y = a.y + (b.y - before.y) * k
	let c2x = b.x - (after.x - a.x) * k
	let c2y = b.y - (after.y - a.y) * k
	return " C\(num(c1x)),\(num(c1y)) \(num(c2x)),\(num(c2y)) \(num(b.x)),\(num(b.y))"
}

/// fritsch–carlson monotone cubics: no overshoot between data points.
private func monotonePath(_ points: [(x: Double, y: Double)]) -> String {
	guard points.count >= 3 else {
		return points.count == 2 ? " L\(num(points[1].x)),\(num(points[1].y))" : ""
	}
	var slopes: [Double] = []
	for index in 0..<(points.count - 1) {
		let dx = points[index + 1].x - points[index].x
		slopes.append(dx == 0 ? 0 : (points[index + 1].y - points[index].y) / dx)
	}
	var tangents = [Double](repeating: 0, count: points.count)
	tangents[0] = slopes[0]
	tangents[points.count - 1] = slopes[slopes.count - 1]
	for index in 1..<(points.count - 1) {
		if slopes[index - 1] == 0 || slopes[index] == 0 || slopes[index - 1].sign != slopes[index].sign {
			tangents[index] = 0
		} else {
			let span = points[index + 1].x - points[index - 1].x
			tangents[index] = 3 * span
				/ ((2 * points[index + 1].x - points[index - 1].x) / slopes[index - 1] + span / slopes[index])
		}
	}
	var d = ""
	for index in 0..<(points.count - 1) {
		let a = points[index]
		let b = points[index + 1]
		let dx = b.x - a.x
		let c1y = a.y + tangents[index] * dx / 3
		let c2y = b.y - tangents[index + 1] * dx / 3
		d += " C\(num(a.x + dx / 3)),\(num(c1y)) \(num(b.x - dx / 3)),\(num(c2y)) \(num(b.x)),\(num(b.y))"
	}
	return d
}

/// the glyph a point mark paints, centred on `(x, y)`.
func symbolGeometry(_ symbol: ChartSymbolShape, x: Double, y: Double, size: Double) -> ResolvedGeometry {
	switch symbol {
	case .none, .circle:
		return .circle(cx: x, cy: y, r: size)
	case .square:
		return .rect(x: x - size, y: y - size, width: 2 * size, height: 2 * size, cornerRadius: 0)
	case .triangle:
		let height = size * 1.1547
		return .path(
			d: "M\(num(x)),\(num(y - height)) L\(num(x - size)),\(num(y + height / 2)) L\(num(x + size)),\(num(y + height / 2)) Z",
			closed: true
		)
	case .diamond:
		let reach = size * 1.4
		return .path(
			d: "M\(num(x)),\(num(y - reach)) L\(num(x + reach)),\(num(y)) L\(num(x)),\(num(y + reach)) L\(num(x - reach)),\(num(y)) Z",
			closed: true
		)
	case .cross:
		return .path(
			d: "M\(num(x - size)),\(num(y - size)) L\(num(x + size)),\(num(y + size))"
				+ " M\(num(x - size)),\(num(y + size)) L\(num(x + size)),\(num(y - size))",
			closed: false
		)
	case .asterisk:
		let inner = size * 0.7
		return .path(
			d: "M\(num(x - size)),\(num(y)) L\(num(x + size)),\(num(y))"
				+ " M\(num(x)),\(num(y - size)) L\(num(x)),\(num(y + size))"
				+ " M\(num(x - inner)),\(num(y - inner)) L\(num(x + inner)),\(num(y + inner))"
				+ " M\(num(x - inner)),\(num(y + inner)) L\(num(x + inner)),\(num(y - inner))",
			closed: false
		)
	}
}

/// a point on a circle, 0° at 12 o'clock, increasing clockwise (y-down space).
func pointOnCircle(centerX: Double, centerY: Double, radius: Double, degrees: Double) -> (x: Double, y: Double) {
	let radians = (degrees - 90) * Double.pi / 180
	return (
		x: centerX + radius * ChartMath.cos(radians),
		y: centerY + radius * ChartMath.sin(radians)
	)
}

/// one arc command, ending at `to`.
private func arcSegment(centerX: Double, centerY: Double, radius: Double, from: Double, to: Double) -> String {
	let end = pointOnCircle(centerX: centerX, centerY: centerY, radius: radius, degrees: to)
	let large = abs(to - from) > 180 ? 1 : 0
	let sweep = to >= from ? 1 : 0
	return "A\(num(radius)),\(num(radius)) 0 \(large) \(sweep) \(num(end.x)),\(num(end.y))"
}

/// a pie/donut sector from `from` to `to` degrees. a full turn is drawn as two
/// semicircles: one 360° arc collapses to a zero-length path in svg.
func sectorPath(
	centerX: Double,
	centerY: Double,
	inner: Double,
	outer: Double,
	from: Double,
	to: Double
) -> String {
	let start = pointOnCircle(centerX: centerX, centerY: centerY, radius: outer, degrees: from)
	if to - from >= 359.99 {
		if inner > 0.5 {
			let innerTop = pointOnCircle(centerX: centerX, centerY: centerY, radius: inner, degrees: 0)
			return "M\(num(start.x)),\(num(start.y))"
				+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: 0, to: 180))"
				+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: 180, to: 360))"
				+ " L\(num(innerTop.x)),\(num(innerTop.y))"
				+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: inner, from: 0, to: -180))"
				+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: inner, from: 180, to: 0))"
				+ " Z"
		}
		return "M\(num(start.x)),\(num(start.y))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: 0, to: 180))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: 180, to: 360))"
			+ " Z"
	}
	if inner > 0.5 {
		let innerEnd = pointOnCircle(centerX: centerX, centerY: centerY, radius: inner, degrees: to)
		return "M\(num(start.x)),\(num(start.y))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: from, to: to))"
			+ " L\(num(innerEnd.x)),\(num(innerEnd.y))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: inner, from: to, to: from))"
			+ " Z"
	}
	return "M\(num(centerX)),\(num(centerY)) L\(num(start.x)),\(num(start.y))"
		+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: outer, from: from, to: to)) Z"
}

/// a closed polygon through every spoke angle.
func polygonPath(centerX: Double, centerY: Double, radius: Double, count: Int) -> String {
	var d = ""
	for step in 0..<count {
		let point = pointOnCircle(
			centerX: centerX, centerY: centerY,
			radius: radius, degrees: 360 * Double(step) / Double(count)
		)
		d += (step == 0 ? "M" : " L") + "\(num(point.x)),\(num(point.y))"
	}
	return d + " Z"
}

/// a stroked gauge arc: `fraction` of a full turn, starting at 12 o'clock.
func ringPath(centerX: Double, centerY: Double, radius: Double, fraction: Double) -> String {
	let start = pointOnCircle(centerX: centerX, centerY: centerY, radius: radius, degrees: 0)
	let sweep = min(max(fraction, 0), 1) * 360
	if sweep >= 359.99 {
		return "M\(num(start.x)),\(num(start.y))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: radius, from: 0, to: 180))"
			+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: radius, from: 180, to: 360))"
			+ " Z"
	}
	return "M\(num(start.x)),\(num(start.y))"
		+ " \(arcSegment(centerX: centerX, centerY: centerY, radius: radius, from: 0, to: sweep))"
}

/// the human label of an extent's own axis.
func extentLabel(_ extent: MarkExtent) -> String {
	switch extent {
	case .value(let value): return value.label
	case .range(let start, _): return start.label
	}
}
