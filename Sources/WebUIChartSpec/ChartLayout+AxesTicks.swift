// the axis half of the layout solver: one axis's plottable data, its
// resolved scale, its ticks and its grid.

import WebUIWire

extension ChartSpec {

	// MARK: axis data

	/// the plottables a declaration puts on one axis, in encounter order.
	struct AxisData {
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

	func axisData() -> (x: AxisData, y: AxisData) {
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
	func isBanded(_ axis: ChartAxis, _ data: AxisData) -> Bool {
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
	func axisScale(_ axis: ChartAxis, data: AxisData, banded: Bool, _ metrics: ChartMetrics) -> ResolvedAxisScale {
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

	func axisTicks(_ axis: ChartAxis, scale: ResolvedAxisScale, _ metrics: ChartMetrics) -> [ResolvedTick] {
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
	func bandedGridCenters(_ scale: ResolvedAxisScale) -> [Double] {
		guard case .banded(let banded) = scale else { return [] }
		var centers: [Double] = []
		for category in banded.domain where !category.isEmpty {
			guard let center = banded.bandCenter(of: category) else { continue }
			centers.append(center)
		}
		return centers
	}

	func gridLines(_ ticks: [ResolvedTick], _ metrics: ChartMetrics, xBandCenters: [Double] = []) -> [ResolvedGridLine] {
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
