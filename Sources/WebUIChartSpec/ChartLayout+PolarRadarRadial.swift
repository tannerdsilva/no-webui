// the polar, radar and radial families: sectors, spoke polygons and gauge
// rings.

import WebUIWire

// MARK: - polar (pie / donut)

extension ChartSpec {
	func polarChart(width: Double, height: Double) -> ResolvedChart {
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
	func radarChart(width: Double, height: Double) -> ResolvedChart {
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
			let vertexBase = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__radar-vertex"]
			for (index, point) in points.enumerated() {
				let label = axes[index]
				let value = entry.values[index].value
				var vertexClasses = vertexBase
				if isSelectedValue(label) { vertexClasses.append("chart__mark--selected") }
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
	func radialChart(width: Double, height: Double) -> ResolvedChart {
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
			let label = entry.mark.style.series ?? "Series \(index + 1)"
			shapes.append(ResolvedMarkShape(
				geometry: .circle(cx: centerX, cy: centerY, r: ring),
				style: ResolvedStyle(lineWidth: 14, cssClasses: ["chart__radial-track"])
			))
			if fraction > 0 {
				var classes = ["chart__mark"] + (resolved.cssClass.isEmpty ? [] : [resolved.cssClass]) + ["chart__radial"]
				if isSelectedValue(label) { classes.append("chart__mark--selected") }
				shapes.append(ResolvedMarkShape(
					geometry: .path(d: ringPath(centerX: centerX, centerY: centerY, radius: ring, fraction: fraction), closed: false),
					style: ResolvedStyle(color: resolved.color, opacity: entry.mark.style.opacity, lineWidth: 14, cssClasses: classes),
					hit: hit(
						suffix: "radial-\(index)",
						category: label,
						series: entry.mark.style.series,
						value: entry.spec.value
					),
					tooltip: config.tooltips || entry.mark.style.tooltip != nil
						? ResolvedTooltip(
							x: centerX, y: centerY - ring,
							text: entry.mark.style.tooltip ?? "\(label): \(Int((fraction * 100).rounded()))%"
						)
						: nil
				))
			}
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
