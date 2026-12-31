// the cartesian family: bars, areas, lines, points, rects and rules, and the
// legend, selection and screen-reader table they resolve to.

import WebUIWire

// MARK: - cartesian layout

extension ChartSpec {
	func cartesianChart(width: Double, height: Double) -> ResolvedChart {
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

	func slotColor(_ index: Int) -> ChartColorSlot {
		ChartColorSlot(slotIndex: UInt8(((index % 8) + 8) % 8)) ?? .c1
	}

	/// a mark's colour and the palette class that paints it: the explicit or
	/// mapped colour when it has one (no class for a semantic token), else the
	/// series slot and its `chart__cN`.
	func resolvedColor(_ mark: ChartMark) -> (color: ChartColor, cssClass: String) {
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
				var classes = markClasses(item.mark, "chart__bar")
				if isSelectedMark(item.mark) { classes.append("chart__mark--selected") }
				shapes.append(ResolvedMarkShape(
					geometry: geometry,
					style: ResolvedStyle(
						color: resolvedColor(item.mark).color,
						opacity: item.mark.style.opacity,
						cssClasses: classes
					),
					hit: hit(
						suffix: suffix,
						category: key,
						axis: item.spec.orientation == .horizontal ? .y : .x,
						series: series,
						value: value
					),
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
		var classes = markClasses(mark, "chart__point")
		if isSelectedMark(mark) { classes.append("chart__mark--selected") }
		return ResolvedMarkShape(
			geometry: symbolGeometry(symbol, x: x, y: y, size: size),
			style: ResolvedStyle(
				color: resolvedColor(mark).color,
				opacity: mark.style.opacity,
				cssClasses: classes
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
			var classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__rect"]
			if isSelectedMark(mark) { classes.append("chart__mark--selected") }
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

	/// a cartesian mark's label on one axis: the band category a click on the
	/// mark carries for that axis, or the formatted datum on a quantitative
	/// axis (which no category selection matches).
	private func markAxisLabel(_ mark: ChartMark, on axis: ChartAxis) -> String? {
		let plottable: Plottable?
		switch mark.payload {
		case .bar(let bar):
			plottable = extentPlottable(axis == .x ? bar.x : bar.y)
		case .line(let line):
			plottable = axis == .x ? line.x.value : line.y.value
		case .area(let area):
			plottable = axis == .x ? area.x.value : extentPlottable(area.y)
		case .point(let point):
			plottable = axis == .x ? point.x.value : point.y.value
		case .rect(let rect):
			plottable = extentPlottable(axis == .x ? rect.x : rect.y)
		case .rule(let rule):
			switch rule.line {
			case .horizontal(let constant): plottable = axis == .y ? constant.value : nil
			case .horizontalSegment(let constant, let start, _): plottable = axis == .y ? constant.value : start.value
			case .vertical(let constant): plottable = axis == .x ? constant.value : nil
			case .verticalSegment(let constant, let start, _): plottable = axis == .x ? constant.value : start.value
			}
		case .sector, .radar, .radial:
			plottable = nil
		}
		return plottable.map(plottableText)
	}

	/// whether the mark's label on the selection's own axis is the selected
	/// category: a bar's band, a cell's column or row, a point's datum.
	func isSelectedMark(_ mark: ChartMark) -> Bool {
		guard let selection = config.selection,
			case .category(let selected)? = selection.value,
			let label = markAxisLabel(mark, on: selection.axis)
		else { return false }
		return label == selected
	}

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
		// a y banded band (a horizontal bar chart) is one row across the plot:
		// the emitter draws it as a horizontal line at the band's centre.
		if case .category(let category) = value,
			case .banded(let banded) = y,
			let start = banded.position(of: category)
		{
			return ResolvedSelection(
				x: frame.plotLeft, y: start,
				width: frame.plotWidth, height: banded.bandWidth,
				category: category
			)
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
