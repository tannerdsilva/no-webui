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
	private func chartMetrics(width: Double, height: Double) -> ChartMetrics {
		let showsYLabel = config.yAxis.axisLabel != nil
		let showsXLabel = config.xAxis.axisLabel != nil
		let wantsY = config.yAxis.showsGrid || config.yAxis.showsTicks || showsYLabel
		let wantsX = config.xAxis.showsGrid || config.xAxis.showsTicks || showsXLabel
		let yTrailing = config.yAxis.position == .trailing
		let xTop = config.xAxis.position == .top
		let legendTrailing = config.legend.position == .trailing
		let legendTop = config.legend.position == .top
		let hasTitle = !config.title.isEmpty

		let left = yTrailing ? 16.0 : (showsYLabel ? 56.0 : (wantsY ? 44.0 : 16.0))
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

	private var chartTitle: String? { config.title.isEmpty ? nil : config.title }

	private func emptyChart(width: Double, height: Double) -> ResolvedChart {
		ResolvedChart(metrics: chartMetrics(width: width, height: height), family: .empty, isEmpty: true, title: chartTitle)
	}

	/// the id html elements are named from; spaces are stripped because an html
	/// id may not contain one.
	private var safeId: String? { id.map { String($0.filter { $0 != " " }) } }

	/// a hit for this chart, or `nil` when the chart is anonymous.
	private func hit(suffix: String, category: String, series: String?, value: Double?) -> ChartMarkHit? {
		guard let safeId else { return nil }
		let slot = series.map { "\(category)|\($0)" } ?? category
		return ChartMarkHit(
			markID: "\(safeId)-mark-\(suffix)",
			wireSlot: slot,
			category: category,
			series: series,
			value: value
		)
	}

	// MARK: axis data

	/// the plottables a declaration puts on one axis, in encounter order.
	private struct AxisData {
		var first: Plottable?
		var categories: [String] = []
		var numbers: [Double] = []

		mutating func add(_ plottable: Plottable) {
			if first == nil { first = plottable }
			switch plottable {
			case .category(let category):
				if !categories.contains(category) { categories.append(category) }
			case .number(let value):
				if value.isFinite { numbers.append(value) }
			case .timestamp(let seconds):
				numbers.append(Double(seconds))
			}
		}

		mutating func add(_ extent: MarkExtent) {
			switch extent {
			case .value(let value): add(value.value)
			case .range(let start, let end): add(start.value); add(end.value)
			}
		}
	}

	private func axisData() -> (x: AxisData, y: AxisData) {
		var x = AxisData()
		var y = AxisData()
		for mark in marks {
			switch mark.payload {
			case .bar(let bar):
				x.add(bar.x)
				y.add(bar.y)
			case .line(let line):
				x.add(line.x.value)
				y.add(line.y.value)
			case .area(let area):
				x.add(area.x.value)
				y.add(area.y)
			case .point(let point):
				x.add(point.x.value)
				y.add(point.y.value)
			case .rect(let rect):
				x.add(rect.x)
				y.add(rect.y)
			case .rule(let rule):
				switch rule.line {
				case .horizontal(let constant):
					y.add(constant.value)
				case .horizontalSegment(let constant, let start, let end):
					y.add(constant.value)
					x.add(start.value)
					x.add(end.value)
				case .vertical(let constant):
					x.add(constant.value)
				case .verticalSegment(let constant, let start, let end):
					x.add(constant.value)
					y.add(start.value)
					y.add(end.value)
				}
			case .sector, .radar, .radial:
				break
			}
		}
		return (x, y)
	}

	private func configuredScale(_ axis: ChartAxis) -> ChartScaleType {
		axis == .x ? config.xScale : config.yScale
	}

	/// whether an axis is discrete: an explicit categorical scale, else the kind
	/// of the first datum the axis carries.
	private func isBanded(_ axis: ChartAxis, _ data: AxisData) -> Bool {
		switch configuredScale(axis) {
		case .categorical: return true
		case .linear, .logarithmic, .timestamp: return false
		case .automatic: break
		}
		if let first = data.first, case .category = first { return true }
		return data.numbers.isEmpty && !data.categories.isEmpty
	}

	/// the categories a band axis draws, in order: the pinned domain when the
	/// scale names one, else first encounter.
	private func bandCategories(_ axis: ChartAxis, _ data: AxisData) -> [String] {
		if case .categorical(let domain?) = configuredScale(axis) { return domain }
		return data.categories
	}

	/// the domain a pinned scale type carries, as a numeric interval.
	private func pinnedDomain(_ scale: ChartScaleType) -> ClosedRange<Double>? {
		switch scale {
		case .linear(let domain): return domain
		case .logarithmic(_, let domain): return domain
		case .timestamp(let domain):
			guard let domain else { return nil }
			return Double(domain.lowerBound)...Double(domain.upperBound)
		case .categorical, .automatic: return nil
		}
	}

	/// the axes that carry a magnitude, and therefore grow from zero.
	private var magnitudeAxes: Set<ChartAxis> {
		var axes: Set<ChartAxis> = []
		for mark in marks {
			switch mark.payload {
			case .bar(let bar): axes.insert(bar.orientation == .horizontal ? .x : .y)
			case .area: axes.insert(.y)
			default: break
			}
		}
		return axes
	}

	private func stacking(of mark: ChartMark) -> MarkStackingMethod {
		switch mark.payload {
		case .bar(let bar): return bar.stacking
		case .area(let area): return area.stacking
		default: return .unstacked
		}
	}

	private var isNormalized: Bool {
		marks.contains { stacking(of: $0) == .normalized }
	}

	/// the value domain an axis covers.
	private func axisDomain(_ axis: ChartAxis, data: AxisData) -> ClosedRange<Double> {
		if let pinned = axis == .x ? config.xDomain : config.yDomain {
			let lo = min(pinned.lowerBound, pinned.upperBound)
			let hi = max(pinned.lowerBound, pinned.upperBound)
			return hi > lo ? lo...hi : nonDegenerate(lo, hi)
		}
		if let pinned = pinnedDomain(configuredScale(axis)) { return pinned }
		if let stacked = stackedDomain(axis) { return stacked }
		let values = data.numbers
		guard let low = values.min(), let high = values.max() else { return 0...1 }
		if magnitudeAxes.contains(axis) { return min(low, 0)...max(high, 0) }
		// the value axis keeps the legacy 8% headroom above the data so the
		// topmost mark is not clipped by the frame; an x axis keeps its exact
		// extent, so a category's coordinate stays where the data puts it.
		guard axis == .y else { return nonDegenerate(low, high) }
		let headroom = high > low ? (high - low) * 0.08 : 1
		return nonDegenerate(low, high + headroom)
	}

	/// the domain a stack mode forces, if one applies to this axis.
	private func stackedDomain(_ axis: ChartAxis) -> ClosedRange<Double>? {
		var totals: [String: Double] = [:]
		var centered = false
		var normalized = false
		for mark in marks {
			guard stacking(of: mark) != .unstacked else { continue }
			let valueAxis: ChartAxis
			switch mark.payload {
			case .bar(let bar): valueAxis = bar.orientation == .horizontal ? .x : .y
			case .area: valueAxis = .y
			default: continue
			}
			guard valueAxis == axis else { continue }
			switch stacking(of: mark) {
			case .normalized: normalized = true
			case .centered: centered = true
			default: break
			}
			if centered, let magnitude = magnitude(of: mark), let key = stackingKey(of: mark) {
				totals[key, default: 0] += magnitude
			}
		}
		if normalized { return 0...1 }
		guard centered, let total = totals.values.max(), total > 0 else { return nil }
		return (-total / 2)...(total / 2)
	}

	/// the key a stack accumulates under: the band the mark belongs to.
	private func stackingKey(of mark: ChartMark) -> String? {
		switch mark.payload {
		case .bar(let bar):
			let band: MarkExtent = bar.orientation == .horizontal ? bar.y : bar.x
			return extentPlottable(band).map(plottableText)
		case .area(let area):
			return plottableText(area.x.value)
		default:
			return nil
		}
	}

	private func nonDegenerate(_ low: Double, _ high: Double) -> ClosedRange<Double> {
		guard high <= low else { return low...high }
		let pad = max(abs(low) * 0.1, 0.5)
		return (low - pad)...(high + pad)
	}

	private func epochDomain(_ domain: ClosedRange<Double>) -> ClosedRange<UInt64> {
		let low = domain.lowerBound.isFinite ? min(max(domain.lowerBound, 0), 1e17) : 0
		let high = domain.upperBound.isFinite ? min(max(domain.upperBound, low), 1e17) : low + 1
		return UInt64(low)...UInt64(max(high, low + 1))
	}

	/// one axis, resolved: a band scale for a discrete axis, else the
	/// quantitative family the configuration names.
	private func axisScale(_ axis: ChartAxis, data: AxisData, banded: Bool, _ metrics: ChartMetrics) -> ResolvedAxisScale {
		let start = axis == .x ? metrics.plotLeft : (banded ? metrics.plotTop : metrics.plotBottom)
		let end = axis == .x ? metrics.plotRight : (banded ? metrics.plotBottom : metrics.plotTop)
		if banded {
			return .banded(ChartBandedScale(
				domain: bandCategories(axis, data),
				rangeStart: start,
				rangeEnd: end,
				paddingInner: 0.25,
				paddingOuter: 0.05
			))
		}
		let domain = axisDomain(axis, data: data)
		switch configuredScale(axis) {
		case .logarithmic(let base, _):
			return .logarithmic(ChartLogScale(base: base, domain: domain, rangeStart: start, rangeEnd: end))
		case .timestamp:
			return .timestamp(ChartTimestampScale(domain: epochDomain(domain), rangeStart: start, rangeEnd: end))
		default:
			return .linear(ChartLinearScale(domain: domain, rangeStart: start, rangeEnd: end))
		}
	}

	// MARK: ticks and grid

	/// the label format an axis paints with, after resolving `.automatic`.
	private func effectiveFormat(_ axis: ChartAxis) -> AxisLabelFormat {
		let format = axis == .x ? config.xAxis.labelFormat : config.yAxis.labelFormat
		guard format == .automatic else { return format }
		if axis == .y, isNormalized { return .percent }
		if case .timestamp = configuredScale(axis) { return .timestampShort }
		return .automatic
	}

	private static let bandedLabelAdvance = 7.2
	private static let bandedLabelGap = 6.0

	/// the index stride that keeps banded x labels from overlapping.
	///
	/// a requested `tickCount` may thin further (a larger stride), never bypass
	/// the label-width collision floor (a smaller one).
	private func bandedLabelStride(labels: [String], pitch: Double, requested: Int?) -> Int {
		let longest = labels.map { $0.count }.max() ?? 0
		let labelWidth = Double(longest) * Self.bandedLabelAdvance
		let collisionStride = Swift.max(1, Int(((labelWidth + Self.bandedLabelGap) / pitch).rounded(.up)))
		guard let requested else { return collisionStride }
		let target = Swift.max(1, requested)
		let requestedStride = Swift.max(1, Int((Double(labels.count) / Double(target)).rounded(.up)))
		return Swift.max(requestedStride, collisionStride)
	}

	private func axisTicks(_ axis: ChartAxis, scale: ResolvedAxisScale, _ metrics: ChartMetrics) -> [ResolvedTick] {
		let axisConfig = axis == .x ? config.xAxis : config.yAxis
		guard axisConfig.labelFormat != .hidden, axisConfig.showsTicks || axisConfig.axisLabel != nil else { return [] }
		let anchor: String
		if axis == .x {
			anchor = config.xAxis.position == .top ? "top" : "bottom"
		} else {
			anchor = config.yAxis.position == .trailing ? "start" : "end"
		}
		var ticks: [ResolvedTick] = []
		if case .banded(let banded) = scale {
			var pairs: [(category: String, center: Double)] = []
			for category in banded.domain where !category.isEmpty {
				guard let center = banded.bandCenter(of: category) else { continue }
				pairs.append((category, center))
			}
			var stride = 1
			if axis == .x, pairs.count > 1, banded.bandWidth > 0 {
				stride = bandedLabelStride(
					labels: pairs.map { $0.category },
					pitch: banded.bandWidth,
					requested: config.xAxis.tickCount
				)
			}
			for (index, pair) in pairs.enumerated() where index % stride == 0 {
				ticks.append(ResolvedTick(axis: axis, position: pair.center, label: pair.category, anchor: anchor))
			}
			return ticks
		}
		let count = axisConfig.tickCount ?? (axis == .y ? 5 : 6)
		let values = axisConfig.explicitValues ?? scale.ticks(count: count)
		let format = effectiveFormat(axis)
		for value in values {
			guard let position = scale.position(of: .number(value)), position.isFinite else { continue }
			let label = ChartValueFormat.format(value, style: format)
			guard !label.isEmpty else { continue }
			if axis == .y {
				guard position >= metrics.plotTop - 1, position <= metrics.plotBottom + 1 else { continue }
			} else {
				guard position >= metrics.plotLeft - 1, position <= metrics.plotRight + 1 else { continue }
			}
			ticks.append(ResolvedTick(axis: axis, position: position, label: label, anchor: anchor))
		}
		return ticks
	}

	/// the x positions a banded x axis draws a grid line at: every non-empty
	/// category centre, independent of label thinning.
	private func bandedGridCenters(_ scale: ResolvedAxisScale) -> [Double] {
		guard case .banded(let banded) = scale else { return [] }
		var centers: [Double] = []
		for category in banded.domain where !category.isEmpty {
			guard let center = banded.bandCenter(of: category) else { continue }
			centers.append(center)
		}
		return centers
	}

	private func gridLines(_ ticks: [ResolvedTick], _ metrics: ChartMetrics, xBandCenters: [Double] = []) -> [ResolvedGridLine] {
		var lines: [ResolvedGridLine] = []
		if config.yAxis.showsGrid {
			for tick in ticks where tick.axis == .y {
				lines.append(ResolvedGridLine(
					axis: .y,
					x1: metrics.plotLeft, y1: tick.position,
					x2: metrics.plotRight, y2: tick.position
				))
			}
		}
		if config.xAxis.showsGrid {
			if xBandCenters.isEmpty {
				for tick in ticks where tick.axis == .x {
					lines.append(ResolvedGridLine(
						axis: .x,
						x1: tick.position, y1: metrics.plotTop,
						x2: tick.position, y2: metrics.plotBottom
					))
				}
			} else {
				for center in xBandCenters {
					lines.append(ResolvedGridLine(
						axis: .x,
						x1: center, y1: metrics.plotTop,
						x2: center, y2: metrics.plotBottom
					))
				}
			}
		}
		return lines
	}
}

// MARK: - small shared helpers

/// `plottable` as a human string: a category verbatim, a number through the
/// axis formatter, a timestamp as a short date.
private func plottableText(_ plottable: Plottable) -> String {
	switch plottable {
	case .category(let category): return category
	case .number(let value): return ChartValueFormat.format(value, style: .automatic)
	case .timestamp(let seconds): return ChartValueFormat.formatTimestamp(seconds, style: .timestampShort)
	}
}

private func extentPlottable(_ extent: MarkExtent) -> Plottable? {
	switch extent {
	case .value(let value): return value.value
	case .range(let start, _): return start.value
	}
}

/// the magnitude a mark plots, if it plots one.
private func magnitude(of mark: ChartMark) -> Double? {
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

private func extentValue(_ extent: MarkExtent) -> Double? {
	switch extent {
	case .value(let value): return value.value.numericValue
	case .range(_, let end): return end.value.numericValue
	}
}

private func extentRange(_ extent: MarkExtent) -> (Double, Double)? {
	switch extent {
	case .value(let value):
		guard let number = value.value.numericValue else { return nil }
		return (number, number)
	case .range(let start, let end):
		guard let low = start.value.numericValue, let high = end.value.numericValue else { return nil }
		return (low, high)
	}
}

private func isRange(_ extent: MarkExtent) -> Bool {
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

private func num(_ value: Double) -> String {
	ChartCoordinate.text(value)
}

// MARK: - cartesian layout

extension ChartSpec {
	private func cartesianChart(width: Double, height: Double) -> ResolvedChart {
		let frame = chartMetrics(width: width, height: height)
		let data = axisData()
		let xScale = axisScale(.x, data: data.x, banded: isBanded(.x, data.x), frame)
		let yScale = axisScale(.y, data: data.y, banded: isBanded(.y, data.y), frame)
		let ticks = axisTicks(.x, scale: xScale, frame) + axisTicks(.y, scale: yScale, frame)
		let gridTicks = ticks.contains { $0.axis == .x } ? bandedGridCenters(xScale) : []
		var shapes = baselineShape(frame)
		shapes += areaShapes(x: xScale, y: yScale, frame)
		shapes += rectShapes(x: xScale, y: yScale, frame)
		shapes += barShapes(x: xScale, y: yScale, frame)
		shapes += lineShapes(x: xScale, y: yScale, frame)
		shapes += pointShapes(x: xScale, y: yScale, frame)
		shapes += ruleShapes(x: xScale, y: yScale, frame)
		shapes += axisTitleShapes(frame)
		return ResolvedChart(
			metrics: frame,
			family: .cartesian,
			title: chartTitle,
			gridLines: gridLines(ticks, frame, xBandCenters: gridTicks),
			ticks: ticks,
			marks: shapes,
			selection: selectionShape(x: xScale, y: yScale, frame),
			legendItems: cartesianLegend(),
			legendPosition: config.legend.position,
			accessibilityTable: cartesianTable()
		)
	}

	// MARK: series & colour

	/// the series names in first-appearance order; empty when no mark is
	/// styled by series.
	private func seriesOrder() -> [String] {
		var order: [String] = []
		for mark in marks {
			guard let series = mark.style.series, !order.contains(series) else { continue }
			order.append(series)
		}
		return order
	}

	private func slotColor(_ index: Int) -> ChartColorSlot {
		ChartColorSlot(slotIndex: UInt8(((index % 8) + 8) % 8)) ?? .c1
	}

	/// a mark's colour and the palette class that paints it: the explicit or
	/// mapped colour when it has one (no class for a semantic token), else the
	/// series slot and its `chart__cN`.
	private func resolvedColor(_ mark: ChartMark) -> (color: ChartColor, cssClass: String) {
		if case .automatic = mark.style.color {} else { return (mark.style.color, "") }
		if let series = mark.style.series, let mapped = config.foregroundScale[series] {
			if case .slot(let slot) = mapped { return (mapped, slot.cssClass) }
			return (mapped, "")
		}
		let index = mark.style.series.flatMap { seriesOrder().firstIndex(of: $0) } ?? 0
		let slot = slotColor(index)
		return (.slot(slot), slot.cssClass)
	}

	private func markClasses(_ mark: ChartMark, _ family: String) -> [String] {
		let resolved = resolvedColor(mark)
		return ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + [family]
	}

	private func legendClass(_ color: ChartColor) -> String {
		guard case .slot(let slot) = color else { return "" }
		return slot.cssClass
	}

	private func cartesianLegend() -> [ResolvedLegendItem] {
		guard config.legend.position != .hidden else { return [] }
		return seriesOrder().enumerated().map { index, series in
			let color = config.foregroundScale[series] ?? .slot(slotColor(index))
			return ResolvedLegendItem(label: series, color: color, cssClass: legendClass(color))
		}
	}

	// MARK: shared shapes

	private func baselineShape(_ frame: ChartMetrics) -> [ResolvedMarkShape] {
		[ResolvedMarkShape(
			geometry: .line(
				x1: frame.plotLeft, y1: frame.plotBottom,
				x2: frame.plotRight, y2: frame.plotBottom
			),
			style: ResolvedStyle(lineWidth: 1, cssClasses: ["chart__baseline"])
		)]
	}

	private func axisTitleShapes(_ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var shapes: [ResolvedMarkShape] = []
		if let label = config.yAxis.axisLabel {
			shapes.append(ResolvedMarkShape(
				geometry: .text(x: 14, y: frame.plotTop - 6, value: label, anchor: "start", size: 12),
				style: ResolvedStyle(cssClasses: ["chart__axis-title"])
			))
		}
		if let label = config.xAxis.axisLabel {
			shapes.append(ResolvedMarkShape(
				geometry: .text(x: frame.plotRight, y: frame.height - 4, value: label, anchor: "end", size: 12),
				style: ResolvedStyle(cssClasses: ["chart__axis-title"])
			))
		}
		return shapes
	}

	private func annotationShape(_ annotation: ChartAnnotation, x: Double, y: Double) -> ResolvedMarkShape {
		let offset = annotation.position == .bottom ? 12.0 : -6.0
		return ResolvedMarkShape(
			geometry: .text(x: x, y: y + offset, value: annotation.text, anchor: "middle", size: 12),
			style: ResolvedStyle(cssClasses: ["chart__annotation"])
		)
	}

	private func tooltip(_ mark: ChartMark, value: Double?, label: String, x: Double, y: Double) -> ResolvedTooltip? {
		guard config.tooltips || mark.style.tooltip != nil else { return nil }
		let text = mark.style.tooltip
			?? (value.map { "\(label): \(ChartValueFormat.format($0, style: .automatic))" } ?? label)
		return ResolvedTooltip(x: x, y: y, text: text)
	}

	// MARK: bars

	/// the band a bar occupies, and how much of it the mark may use.
	private func bandSlot(
		_ spec: BarMarkSpec,
		x: ResolvedAxisScale,
		y: ResolvedAxisScale,
		_ frame: ChartMetrics
	) -> (start: Double, width: Double)? {
		let horizontal = spec.orientation == .horizontal
		let axis = horizontal ? y : x
		let extent = horizontal ? spec.y : spec.x
		let span = horizontal ? frame.plotHeight : frame.plotWidth
		let cell = span / 24
		switch extent {
		case .value(let value):
			if case .banded(let banded) = axis {
				guard case .category(let category) = value.value, let start = banded.position(of: category) else { return nil }
				return (start, banded.bandWidth)
			}
			guard let center = axis.position(of: value.value) else { return nil }
			return (center - cell / 2, cell)
		case .range(let startValue, let endValue):
			guard let a = axis.position(of: startValue.value), let b = axis.position(of: endValue.value) else { return nil }
			return (min(a, b), abs(b - a))
		}
	}

	private func barThickness(
		_ dimension: MarkDimension,
		slot: Double,
		banded: Bool,
		_ frame: ChartMetrics
	) -> Double {
		switch dimension {
		case .fixed(let width): return max(0, width)
		case .ratio(let ratio): return max(0, (banded ? slot : frame.plotWidth) * ratio)
		case .automatic: return banded ? slot : min(24, frame.plotWidth * 0.1)
		}
	}

	private func barShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var keys: [String] = []
		var groups: [String: [(mark: ChartMark, spec: BarMarkSpec)]] = [:]
		for (index, mark) in marks.enumerated() {
			guard case .bar(let spec) = mark.payload else { continue }
			let bandExtent = spec.orientation == .horizontal ? spec.y : spec.x
			let key = extentPlottable(bandExtent).map(plottableText) ?? "\(index)"
			if groups[key] == nil { keys.append(key) }
			groups[key, default: []].append((mark, spec))
		}
		var shapes: [ResolvedMarkShape] = []
		for key in keys {
			guard let group = groups[key], let first = group.first else { continue }
			let stacking = first.spec.stacking
			let count = Double(group.count)
			let banded = (first.spec.orientation == .horizontal ? y : x).isBanded
			guard let slot = bandSlot(first.spec, x: x, y: y, frame) else { continue }
			var cumulative = 0.0
			var total = 0.0
			switch stacking {
			case .normalized:
				total = group.reduce(0) { $0 + max(magnitude(of: $1.mark) ?? 0, 0) }
			case .centered:
				total = group.reduce(0) { $0 + (magnitude(of: $1.mark) ?? 0) }
				cumulative = -total / 2
			default:
				break
			}
			for (offset, item) in group.enumerated() {
				let share = stacking == .unstacked ? slot.width / count : slot.width
				let start = slot.start + (stacking == .unstacked ? Double(offset) * share : 0)
				let center = start + share / 2
				let requested = barThickness(item.spec.width, slot: share, banded: banded, frame)
				let thickness = banded ? min(requested, max(share, 1)) : requested
				let valueExtent = item.spec.orientation == .horizontal ? item.spec.x : item.spec.y
				let valueScale = item.spec.orientation == .horizontal ? x : y
				let value = magnitude(of: item.mark) ?? 0
				var lower = 0.0
				var upper = value
				if isRange(valueExtent), let pair = extentRange(valueExtent) {
					lower = pair.0
					upper = pair.1
				} else {
					switch stacking {
					case .normalized:
						guard total > 0 else { continue }
						lower = cumulative
						cumulative += max(value, 0) / total
						upper = cumulative
					case .stacked, .centered:
						lower = cumulative
						cumulative += value
						upper = cumulative
					case .unstacked:
						lower = 0
						upper = value
					}
				}
				guard let p0 = valueScale.position(of: .number(lower)),
					let p1 = valueScale.position(of: .number(upper))
				else { continue }
				let leading = min(p0, p1)
				let length = abs(p1 - p0)
				let radius = min(item.spec.cornerRadius, thickness / 2)
				let geometry: ResolvedGeometry
				let tip: ResolvedTooltip?
				if item.spec.orientation == .horizontal {
					geometry = .rect(x: leading, y: center - thickness / 2, width: length, height: thickness, cornerRadius: radius)
					tip = tooltip(item.mark, value: value, label: extentLabel(valueExtent), x: max(p0, p1), y: center)
				} else {
					geometry = .rect(x: center - thickness / 2, y: leading, width: thickness, height: length, cornerRadius: radius)
					tip = tooltip(item.mark, value: value, label: extentLabel(valueExtent), x: center, y: leading)
				}
				let series = item.mark.style.series
				let suffix = series.map { "\(key)-\($0)" } ?? key
				shapes.append(ResolvedMarkShape(
					geometry: geometry,
					style: ResolvedStyle(
						color: resolvedColor(item.mark).color,
						opacity: item.mark.style.opacity,
						cssClasses: markClasses(item.mark, "chart__bar")
					),
					hit: hit(suffix: suffix, category: key, series: series, value: value),
					tooltip: tip
				))
				if let annotation = item.mark.style.annotation {
					shapes.append(annotationShape(annotation, x: center, y: leading))
				}
			}
		}
		return shapes
	}
}

// MARK: - cartesian marks: areas, lines, points, rects, rules

extension ChartSpec {
	private func areaShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var keys: [String] = []
		var groups: [String: [ChartMark]] = [:]
		for mark in marks {
			guard case .area(let area) = mark.payload else { continue }
			let key = "\(mark.style.series ?? "")|\(isRange(area.y))"
			if groups[key] == nil { keys.append(key) }
			groups[key, default: []].append(mark)
		}
		// the per-x totals a normalized/centered stack needs, across series.
		var totals: [String: Double] = [:]
		for mark in marks {
			guard case .area(let area) = mark.payload, area.stacking != .unstacked else { continue }
			let key = plottableText(area.x.value)
			switch area.stacking {
			case .normalized: totals[key, default: 0] += max(extentValue(area.y) ?? 0, 0)
			case .centered: totals[key, default: 0] += extentValue(area.y) ?? 0
			default: break
			}
		}
		var cumulative: [String: Double] = [:]
		var shapes: [ResolvedMarkShape] = []
		for key in keys {
			guard let group = groups[key], let firstMark = group.first, case .area(let firstSpec) = firstMark.payload else { continue }
			var points: [(x: Double, mark: ChartMark, area: AreaMarkSpec)] = []
			for mark in group {
				guard case .area(let area) = mark.payload, let px = x.position(of: area.x.value) else { continue }
				points.append((px, mark, area))
			}
			points.sort { $0.x < $1.x }
			guard !points.isEmpty else { continue }
			var upper: [(x: Double, y: Double)] = []
			var lower: [(x: Double, y: Double)] = []
			for point in points {
				let bounds = areaBounds(
					point.area,
					key: plottableText(point.area.x.value),
					totals: totals,
					cumulative: &cumulative
				)
				guard let high = y.position(of: .number(bounds.upper)),
					let low = y.position(of: .number(bounds.lower))
				else { continue }
				upper.append((point.x, high))
				lower.append((point.x, low))
			}
			guard !upper.isEmpty, upper.count == lower.count else { continue }
			var d = linePath(upper, firstSpec.interpolation)
			for point in lower.reversed() { d += " L\(num(point.x)),\(num(point.y))" }
			d += " Z"
			let resolved = resolvedColor(firstMark)
			var classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__area"]
			if firstSpec.gradient != nil { classes.append("chart__area--fade") }
			shapes.append(ResolvedMarkShape(
				geometry: .path(d: d, closed: true),
				style: ResolvedStyle(
					color: resolved.color,
					opacity: firstMark.style.opacity,
					gradient: firstSpec.gradient,
					cssClasses: classes
				)
			))
		}
		return shapes
	}

	/// the value interval one area datum fills: its own range, or its stack's.
	private func areaBounds(
		_ area: AreaMarkSpec,
		key: String,
		totals: [String: Double],
		cumulative: inout [String: Double]
	) -> (lower: Double, upper: Double) {
		if isRange(area.y), let pair = extentRange(area.y) { return (min(pair.0, pair.1), max(pair.0, pair.1)) }
		let value = extentValue(area.y) ?? 0
		switch area.stacking {
		case .unstacked:
			return (0, value)
		case .normalized:
			let total = totals[key] ?? 0
			guard total > 0 else { return (0, 0) }
			let low = cumulative[key] ?? 0
			let high = low + max(value, 0) / total
			cumulative[key] = high
			return (low, high)
		case .centered:
			let low = cumulative[key] ?? -(totals[key] ?? 0) / 2
			let high = low + value
			cumulative[key] = high
			return (low, high)
		case .stacked:
			let low = cumulative[key] ?? 0
			let high = low + value
			cumulative[key] = high
			return (low, high)
		}
	}

	private func lineShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var order: [String] = []
		var groups: [String: [ChartMark]] = [:]
		for mark in marks {
			guard case .line = mark.payload else { continue }
			let key = mark.style.series ?? ""
			if groups[key] == nil { order.append(key) }
			groups[key, default: []].append(mark)
		}
		var shapes: [ResolvedMarkShape] = []
		for key in order {
			guard let group = groups[key], let firstMark = group.first, case .line(let firstSpec) = firstMark.payload else { continue }
			var points: [(x: Double, y: Double, mark: ChartMark)] = []
			for mark in group {
				guard case .line(let line) = mark.payload,
					let px = x.position(of: line.x.value),
					let py = y.position(of: line.y.value)
				else { continue }
				points.append((px, py, mark))
			}
			points.sort { $0.x < $1.x }
			guard !points.isEmpty else { continue }
			let resolved = resolvedColor(firstMark)
			let classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__line"]
			shapes.append(ResolvedMarkShape(
				geometry: .path(d: linePath(points.map { ($0.x, $0.y) }, firstSpec.interpolation), closed: false),
				style: ResolvedStyle(
					color: resolved.color,
					opacity: firstMark.style.opacity,
					lineWidth: firstSpec.lineStyle.width,
					dash: firstSpec.lineStyle.dash,
					cssClasses: classes
				)
			))
			guard firstSpec.symbol != .none else { continue }
			for (index, point) in points.enumerated() {
				shapes.append(symbolShape(
					point.mark,
					symbol: firstSpec.symbol,
					size: firstSpec.symbolSize,
					x: point.x,
					y: point.y,
					suffix: "line-\(key.isEmpty ? "s" : key)-\(index)",
					label: firstSpec.y.label
				))
			}
		}
		return shapes
	}

	private func pointShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var shapes: [ResolvedMarkShape] = []
		for (index, mark) in marks.enumerated() {
			guard case .point(let point) = mark.payload,
				let px = x.position(of: point.x.value),
				let py = y.position(of: point.y.value)
			else { continue }
			shapes.append(symbolShape(
				mark,
				symbol: point.symbol,
				size: point.size,
				x: px,
				y: py,
				suffix: "pt-\(mark.style.series ?? "s")-\(index)",
				label: point.y.label
			))
		}
		return shapes
	}

	private func symbolShape(
		_ mark: ChartMark,
		symbol: ChartSymbolShape,
		size: Double,
		x: Double,
		y: Double,
		suffix: String,
		label: String
	) -> ResolvedMarkShape {
		let value = magnitude(of: mark)
		let category = cartesianX(mark).map(plottableText) ?? label
		return ResolvedMarkShape(
			geometry: symbolGeometry(symbol, x: x, y: y, size: size),
			style: ResolvedStyle(
				color: resolvedColor(mark).color,
				opacity: mark.style.opacity,
				cssClasses: markClasses(mark, "chart__point")
			),
			hit: hit(suffix: suffix, category: category, series: mark.style.series, value: value),
			tooltip: tooltip(mark, value: value, label: label, x: x, y: y)
		)
	}

	private func rectShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var shapes: [ResolvedMarkShape] = []
		for (index, mark) in marks.enumerated() {
			guard case .rect(let spec) = mark.payload,
				let xSpan = extentSpan(spec.x, axis: x, plotSpan: frame.plotWidth),
				let ySpan = extentSpan(spec.y, axis: y, plotSpan: frame.plotHeight)
			else { continue }
			let left = min(xSpan.0, xSpan.1)
			let width = abs(xSpan.1 - xSpan.0)
			let top = min(ySpan.0, ySpan.1)
			let height = abs(ySpan.1 - ySpan.0)
			let resolved = resolvedColor(mark)
			let classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__rect"]
			shapes.append(ResolvedMarkShape(
				geometry: .rect(
					x: left, y: top, width: width, height: height,
					cornerRadius: min(spec.cornerRadius, min(width, height) / 2)
				),
				style: ResolvedStyle(
					color: resolved.color,
					opacity: spec.intensity.map { min(max($0, 0.05), 1) } ?? mark.style.opacity,
					cssClasses: classes
				),
				hit: hit(
					suffix: "rect-\(index)",
					category: extentPlottable(spec.x).map(plottableText) ?? "cell",
					series: mark.style.series,
					value: spec.intensity
				),
				tooltip: tooltip(mark, value: spec.intensity, label: extentLabel(spec.y), x: left + width / 2, y: top)
			))
		}
		return shapes
	}

	/// the pixel span one extent covers: a band when the axis is discrete, the
	/// two endpoints when it is a range, else a one-cell interval around the value.
	private func extentSpan(_ extent: MarkExtent, axis: ResolvedAxisScale, plotSpan: Double) -> (Double, Double)? {
		switch extent {
		case .range(let start, let end):
			guard let a = axis.position(of: start.value), let b = axis.position(of: end.value) else { return nil }
			return (a, b)
		case .value(let value):
			if case .banded(let banded) = axis {
				guard case .category(let category) = value.value, let start = banded.position(of: category) else { return nil }
				return (start, start + banded.bandWidth)
			}
			guard let center = axis.position(of: value.value) else { return nil }
			let half = plotSpan / 48
			return (center - half, center + half)
		}
	}

	private func ruleShapes(x: ResolvedAxisScale, y: ResolvedAxisScale, _ frame: ChartMetrics) -> [ResolvedMarkShape] {
		var shapes: [ResolvedMarkShape] = []
		for (index, mark) in marks.enumerated() {
			guard case .rule(let spec) = mark.payload else { continue }
			let geometry: ResolvedGeometry
			let vertical: Bool
			let category: String
			let value: Double?
			switch spec.line {
			case .horizontal(let constant):
				guard let py = y.position(of: constant.value) else { continue }
				geometry = .line(x1: frame.plotLeft, y1: py, x2: frame.plotRight, y2: py)
				vertical = false
				category = constant.label
				value = constant.value.numericValue
			case .horizontalSegment(let constant, let start, let end):
				guard let py = y.position(of: constant.value),
					let a = x.position(of: start.value),
					let b = x.position(of: end.value)
				else { continue }
				geometry = .line(x1: a, y1: py, x2: b, y2: py)
				vertical = false
				category = start.label
				value = constant.value.numericValue
			case .vertical(let constant):
				guard let px = x.position(of: constant.value) else { continue }
				geometry = .line(x1: px, y1: frame.plotTop, x2: px, y2: frame.plotBottom)
				vertical = true
				category = constant.label
				value = constant.value.numericValue
			case .verticalSegment(let constant, let start, let end):
				guard let px = x.position(of: constant.value),
					let a = y.position(of: start.value),
					let b = y.position(of: end.value)
				else { continue }
				geometry = .line(x1: px, y1: a, x2: px, y2: b)
				vertical = true
				category = start.label
				value = constant.value.numericValue
			}
			let resolved = resolvedColor(mark)
			var classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__rule"]
			if vertical { classes.append("chart__rule--v") }
			let anchor = midpoint(geometry) ?? (0, 0)
			shapes.append(ResolvedMarkShape(
				geometry: geometry,
				style: ResolvedStyle(
					color: resolved.color,
					opacity: mark.style.opacity,
					lineWidth: spec.lineStyle.width,
					dash: spec.lineStyle.dash,
					cssClasses: classes
				),
				hit: hit(suffix: "rule-\(index)", category: category, series: mark.style.series, value: value),
				tooltip: tooltip(mark, value: value, label: category, x: anchor.x, y: anchor.y)
			))
		}
		return shapes
	}

	private func midpoint(_ geometry: ResolvedGeometry) -> (x: Double, y: Double)? {
		guard case .line(let x1, let y1, let x2, let y2) = geometry else { return nil }
		return ((x1 + x2) / 2, (y1 + y2) / 2)
	}

	// MARK: selection & table

	private func selectionShape(
		x: ResolvedAxisScale,
		y: ResolvedAxisScale,
		_ frame: ChartMetrics
	) -> ResolvedSelection? {
		guard let selection = config.selection, let value = selection.value else { return nil }
		if selection.axis == .x {
			if case .category(let category) = value,
				case .banded(let banded) = x,
				let start = banded.position(of: category)
			{
				return ResolvedSelection(
					x: start, y: frame.plotTop,
					width: banded.bandWidth, height: frame.plotHeight,
					category: category
				)
			}
			guard let position = x.position(of: value) else { return nil }
			return ResolvedSelection(x: position - 0.5, y: frame.plotTop, width: 1, height: frame.plotHeight)
		}
		guard let position = y.position(of: value) else { return nil }
		return ResolvedSelection(x: frame.plotLeft, y: position - 0.5, width: frame.plotWidth, height: 1)
	}

	private func cartesianX(_ mark: ChartMark) -> Plottable? {
		switch mark.payload {
		case .bar(let bar): return extentPlottable(bar.orientation == .horizontal ? bar.y : bar.x)
		case .line(let line): return line.x.value
		case .area(let area): return area.x.value
		case .point(let point): return point.x.value
		case .rect(let rect): return extentPlottable(rect.x)
		case .rule(let rule):
			switch rule.line {
			case .vertical(let constant): return constant.value
			case .verticalSegment(let constant, _, _): return constant.value
			case .horizontalSegment(_, let start, _): return start.value
			case .horizontal: return nil
			}
		case .sector, .radar, .radial: return nil
		}
	}

	/// the screen-reader table: one row per x datum, one column per series.
	private func cartesianTable() -> ResolvedAccessibilityTable? {
		let series = seriesOrder()
		let columns = series.isEmpty ? ["Value"] : series
		var order: [String] = []
		var cells: [String: [String: [String]]] = [:]
		for mark in marks {
			guard let xPlottable = cartesianX(mark), let value = magnitude(of: mark) else { continue }
			let key = plottableText(xPlottable)
			if cells[key] == nil {
				order.append(key)
				cells[key] = [:]
			}
			let column = mark.style.series ?? columns[0]
			var row = cells[key] ?? [:]
			row[column, default: []].append(ChartValueFormat.format(value, style: .automatic))
			cells[key] = row
		}
		guard !order.isEmpty else { return nil }
		let rows = order.map { key in
			[key] + columns.map { (cells[key]?[$0] ?? []).joined(separator: ", ") }
		}
		return ResolvedAccessibilityTable(header: ["Category"] + columns, rows: rows)
	}
}

// MARK: - polar (pie / donut)

extension ChartSpec {
	private func polarChart(width: Double, height: Double) -> ResolvedChart {
		let frame = chartMetrics(width: width, height: height)
		let sectors = marks.compactMap { mark -> (mark: ChartMark, spec: SectorMarkSpec)? in
			guard case .sector(let spec) = mark.payload else { return nil }
			return (mark, spec)
		}
		guard !sectors.isEmpty else {
			return ResolvedChart(metrics: frame, family: .polar, isEmpty: true, title: chartTitle)
		}
		let values = sectors.map { max($0.spec.angle.value.numericValue ?? 0, 0) }
		let total = values.reduce(0, +)
		let centerX = width / 2
		let centerY = height / 2
		let outer = max(1, min(width, height) / 2 - 12)
		let gap = max(sectors.first?.spec.angularInset ?? config.angularInset ?? 0, 0)
		let selected = config.selection?.value

		var shapes: [ResolvedMarkShape] = []
		var legend: [ResolvedLegendItem] = []
		var rows: [[String]] = []
		var start = 0.0
		var holeRatio = 0.0
		for (index, sector) in sectors.enumerated() {
			let value = values[index]
			let sweep = total > 0 ? value / total * 360 : 0
			let hole = min(max(sector.spec.innerRadiusRatio ?? config.innerRadius ?? 0, 0), 0.95)
			holeRatio = max(holeRatio, hole)
			let inset = min(gap / 2, sweep / 2)
			let from = start + inset
			let to = max(from, start + sweep - inset)
			let resolved = sectorColor(index, sector.mark)
			if sweep > 0 {
				var classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__sector"]
				if isSelectedSector(sector.mark, sector.spec, selected) { classes.append("chart__mark--selected") }
				let percent = total > 0 ? Int((value / total * 100).rounded()) : 0
				let tip: ResolvedTooltip?
				if config.tooltips || sector.mark.style.tooltip != nil {
					let radius = hole > 0 ? outer * (hole + 1) / 2 : outer * 0.6
					let anchor = pointOnCircle(
						centerX: centerX, centerY: centerY,
						radius: radius, degrees: (from + to) / 2
					)
					tip = ResolvedTooltip(
						x: anchor.x, y: anchor.y,
						text: sector.mark.style.tooltip ?? "\(sector.spec.category): \(percent)%"
					)
				} else {
					tip = nil
				}
				shapes.append(ResolvedMarkShape(
					geometry: .path(
						d: sectorPath(
							centerX: centerX, centerY: centerY,
							inner: outer * hole, outer: outer,
							from: from, to: to
						),
						closed: true
					),
					style: ResolvedStyle(color: resolved.color, opacity: sector.mark.style.opacity, cssClasses: classes),
					hit: hit(suffix: "\(index)", category: sector.spec.category, series: sector.mark.style.series, value: value),
					tooltip: tip
				))
			}
			start += sweep
			legend.append(ResolvedLegendItem(label: sector.spec.category, color: resolved.color, cssClass: resolved.cssClass))
			let percent = total > 0 ? Int((value / total * 100).rounded()) : 0
			rows.append([sector.spec.category, ChartValueFormat.format(value, style: .automatic), "\(percent)%"])
		}

		let center: ResolvedDonutCenter?
		if holeRatio > 0 {
			switch config.donutCenter {
			case .hidden: center = nil
			case .custom(let value, let label): center = ResolvedDonutCenter(value: value, label: label)
			case .automatic: center = ResolvedDonutCenter(value: ChartValueFormat.format(total, style: .automatic), label: "Total")
			}
		} else {
			center = nil
		}
		return ResolvedChart(
			metrics: frame,
			family: .polar,
			title: chartTitle,
			marks: shapes,
			legendItems: (config.legend.position == .hidden || sectors.count < 2) ? [] : legend,
			legendPosition: config.legend.position,
			donutCenter: center,
			accessibilityTable: total > 0
				? ResolvedAccessibilityTable(header: ["Category", "Value", "Share"], rows: rows)
				: nil
		)
	}

	/// a sector's colour.
	///
	/// a sector styled by an explicit series (`.foregroundStyle(by:)`) keeps the
	/// series palette, so several sectors of one series share a colour; an
	/// unseries'd sector takes its own ordinal slot, which is what makes a pie's
	/// categories read as distinct slices (the legacy `SectorMark` treated its
	/// category as the series for exactly this reason).
	private func sectorColor(_ index: Int, _ mark: ChartMark) -> (color: ChartColor, cssClass: String) {
		if case .automatic = mark.style.color, mark.style.series == nil {
			let slot = slotColor(index)
			return (.slot(slot), slot.cssClass)
		}
		return resolvedColor(mark)
	}

	private func isSelectedSector(_ mark: ChartMark, _ spec: SectorMarkSpec, _ selection: Plottable?) -> Bool {
		guard let selection else { return false }
		switch selection {
		case .category(let category):
			return spec.category == category || mark.style.series == category
		case .number(let value):
			return abs((spec.angle.value.numericValue ?? 0) - value) < 0.001
		case .timestamp:
			return false
		}
	}
}

// MARK: - radar

extension ChartSpec {
	private func radarChart(width: Double, height: Double) -> ResolvedChart {
		let frame = chartMetrics(width: width, height: height)
		let entries = marks.compactMap { mark -> (mark: ChartMark, values: [RadarAxisValue])? in
			guard case .radar(let values) = mark.payload else { return nil }
			return (mark, values)
		}
		guard let firstEntry = entries.first, firstEntry.values.count >= 3 else {
			return ResolvedChart(metrics: frame, family: .radar, isEmpty: true, title: chartTitle)
		}
		let axes = firstEntry.values.map { $0.label }
		let centerX = width / 2
		let centerY = height / 2
		let labelSize = 12.0
		let labelGap = 12.0
		// the widest spoke label sets the horizontal gutter: the outer radius
		// gives up exactly the room the label's own box needs, so no label can
		// leave the viewbox on either side.
		var widest = 0.0
		for axis in axes { widest = max(widest, ChartTextMetrics.width(axis, size: labelSize)) }
		let outer = max(24, min(width / 2 - labelGap - widest - 4, height / 2 - 18))
		let maximum = max(config.yDomain?.upperBound ?? 1, entries.flatMap { $0.values.map { $0.value } }.max() ?? 1)

		var shapes: [ResolvedMarkShape] = []
		for level in 1...4 {
			let radius = outer * Double(level) / 4
			shapes.append(ResolvedMarkShape(
				geometry: .path(d: polygonPath(centerX: centerX, centerY: centerY, radius: radius, count: axes.count), closed: true),
				style: ResolvedStyle(opacity: 0.6, cssClasses: ["chart__grid-ring"])
			))
		}
		for (index, axis) in axes.enumerated() {
			let degrees = 360 * Double(index) / Double(axes.count)
			let edge = pointOnCircle(centerX: centerX, centerY: centerY, radius: outer, degrees: degrees)
			shapes.append(ResolvedMarkShape(
				geometry: .line(x1: centerX, y1: centerY, x2: edge.x, y2: edge.y),
				style: ResolvedStyle(cssClasses: ["chart__grid-line"])
			))
			let spot = pointOnCircle(centerX: centerX, centerY: centerY, radius: outer + labelGap, degrees: degrees)
			let anchor = abs(spot.x - centerX) < 1 ? "middle" : (spot.x > centerX ? "start" : "end")
			shapes.append(ResolvedMarkShape(
				geometry: .text(x: spot.x, y: spot.y + 3, value: axis, anchor: anchor, size: labelSize),
				style: ResolvedStyle(cssClasses: ["chart__axis-label"])
			))
		}
		var legend: [ResolvedLegendItem] = []
		for (seriesIndex, entry) in entries.enumerated() {
			let resolved = resolvedColor(entry.mark)
			var d = ""
			var points: [(x: Double, y: Double)] = []
			for (index, value) in entry.values.enumerated() {
				let radius = outer * min(max(value.value / maximum, 0), 1)
				let point = pointOnCircle(
					centerX: centerX, centerY: centerY,
					radius: radius, degrees: 360 * Double(index) / Double(axes.count)
				)
				d += (index == 0 ? "M" : " L") + "\(num(point.x)),\(num(point.y))"
				points.append(point)
			}
			d += " Z"
			let classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__radar"]
			shapes.append(ResolvedMarkShape(
				geometry: .path(d: d, closed: true),
				style: ResolvedStyle(color: resolved.color, opacity: entry.mark.style.opacity, cssClasses: classes)
			))
			let vertexClasses = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__radar-vertex"]
			for (index, point) in points.enumerated() {
				let label = axes[index]
				let value = entry.values[index].value
				shapes.append(ResolvedMarkShape(
					geometry: .circle(cx: point.x, cy: point.y, r: 3),
					style: ResolvedStyle(color: resolved.color, cssClasses: vertexClasses),
					hit: hit(
						suffix: "vertex-\(entry.mark.style.series ?? "s")-\(index)",
						category: label,
						series: entry.mark.style.series,
						value: value
					),
					tooltip: config.tooltips || entry.mark.style.tooltip != nil
						? ResolvedTooltip(x: point.x, y: point.y, text: entry.mark.style.tooltip ?? "\(label): \(ChartValueFormat.format(value, style: .automatic))")
						: nil
				))
			}
			legend.append(ResolvedLegendItem(
				label: entry.mark.style.series ?? "Series \(seriesIndex + 1)",
				color: resolved.color,
				cssClass: resolved.cssClass
			))
		}

		var rows: [[String]] = []
		for (index, axis) in axes.enumerated() {
			var row = [axis]
			for entry in entries {
				let value = index < entry.values.count ? entry.values[index].value : 0
				row.append(ChartValueFormat.format(value, style: .automatic))
			}
			rows.append(row)
		}
		let columns = entries.count > 1 || entries.first?.mark.style.series != nil
			? entries.map { $0.mark.style.series ?? "Series" }
			: ["Value"]
		return ResolvedChart(
			metrics: frame,
			family: .radar,
			title: chartTitle,
			marks: shapes,
			legendItems: (config.legend.position == .hidden || entries.count < 2) ? [] : legend,
			legendPosition: config.legend.position,
			accessibilityTable: ResolvedAccessibilityTable(header: ["Axis"] + columns, rows: rows)
		)
	}
}

// MARK: - radial

extension ChartSpec {
	private func radialChart(width: Double, height: Double) -> ResolvedChart {
		let frame = chartMetrics(width: width, height: height)
		let entries = marks.compactMap { mark -> (mark: ChartMark, spec: RadialMarkSpec)? in
			guard case .radial(let spec) = mark.payload else { return nil }
			return (mark, spec)
		}
		guard !entries.isEmpty else {
			return ResolvedChart(metrics: frame, family: .radial, isEmpty: true, title: chartTitle)
		}
		let centerX = width / 2
		let centerY = height / 2
		let outer = max(20, min(width, height) / 2 - 18)
		var shapes: [ResolvedMarkShape] = []
		var legend: [ResolvedLegendItem] = []
		var rows: [[String]] = []
		var headline = 0
		for (index, entry) in entries.enumerated() {
			let ring = max(20, outer - Double(index) * 26)
			let total = entry.spec.total
			let fraction = total > 0 ? min(max(entry.spec.value / total, 0), 1) : 0
			let resolved = resolvedColor(entry.mark)
			shapes.append(ResolvedMarkShape(
				geometry: .circle(cx: centerX, cy: centerY, r: ring),
				style: ResolvedStyle(lineWidth: 14, cssClasses: ["chart__radial-track"])
			))
			if fraction > 0 {
				let classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__radial"]
				shapes.append(ResolvedMarkShape(
					geometry: .path(d: ringPath(centerX: centerX, centerY: centerY, radius: ring, fraction: fraction), closed: false),
					style: ResolvedStyle(color: resolved.color, opacity: entry.mark.style.opacity, lineWidth: 14, cssClasses: classes),
					hit: hit(
						suffix: "radial-\(index)",
						category: entry.mark.style.series ?? "Series \(index + 1)",
						series: entry.mark.style.series,
						value: entry.spec.value
					),
					tooltip: config.tooltips || entry.mark.style.tooltip != nil
						? ResolvedTooltip(
							x: centerX, y: centerY - ring,
							text: entry.mark.style.tooltip ?? "\(entry.mark.style.series ?? "Series \(index + 1)"): \(Int((fraction * 100).rounded()))%"
						)
						: nil
				))
			}
			let label = entry.mark.style.series ?? "Series \(index + 1)"
			legend.append(ResolvedLegendItem(label: label, color: resolved.color, cssClass: resolved.cssClass))
			let percent = Int((fraction * 100).rounded())
			rows.append([label, ChartValueFormat.format(entry.spec.value, style: .automatic), "\(percent)%"])
			if index == 0 { headline = percent }
		}
		shapes.append(ResolvedMarkShape(
			geometry: .text(x: centerX, y: centerY, value: "\(headline)%", anchor: "middle", size: 18),
			style: ResolvedStyle(cssClasses: ["chart__radial-value"])
		))
		return ResolvedChart(
			metrics: frame,
			family: .radial,
			title: chartTitle,
			marks: shapes,
			legendItems: config.legend.position == .hidden ? [] : legend,
			legendPosition: config.legend.position,
			accessibilityTable: ResolvedAccessibilityTable(header: ["Series", "Value", "Percent"], rows: rows)
		)
	}
}

// MARK: - path geometry

/// a straight-or-curved path through `points`, in the requested interpolation.
private func linePath(_ points: [(x: Double, y: Double)], _ interpolation: InterpolationMethod) -> String {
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
private func symbolGeometry(_ symbol: ChartSymbolShape, x: Double, y: Double, size: Double) -> ResolvedGeometry {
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
private func pointOnCircle(centerX: Double, centerY: Double, radius: Double, degrees: Double) -> (x: Double, y: Double) {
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
private func sectorPath(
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
private func polygonPath(centerX: Double, centerY: Double, radius: Double, count: Int) -> String {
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
private func ringPath(centerX: Double, centerY: Double, radius: Double, fraction: Double) -> String {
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
private func extentLabel(_ extent: MarkExtent) -> String {
	switch extent {
	case .value(let value): return value.label
	case .range(let start, _): return start.label
	}
}
