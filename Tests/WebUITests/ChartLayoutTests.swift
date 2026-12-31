import Testing
import WebUIChartSpec

// the layout solver's contract: ``ChartSpec/resolve(widthOverride:)`` turns a
// declaration into pixel geometry a dumb emitter can paint, so every assertion
// here reads ``ResolvedChart`` values directly — no html, no regexes.
//
// the expectations are expressed as scale arithmetic, not literal pixels: a
// value's position on a linear axis is `plotBottom - (v - lo) / span * plotHeight`,
// and a band's geometry is d3's `step = span / (n - 0.25 + 0.1)`,
// `bandWidth = step * 0.75`. those two formulas are the legacy renderer's
// measured padding, re-derived here rather than copied from the layout.

private let tolerance = 0.01

/// absolute comparison with a printed distance on failure.
private func near(_ actual: Double, _ expected: Double, _ tol: Double = tolerance) -> Bool {
	abs(actual - expected) <= tol
}

/// every resolved shape carrying `cssClass`.
private func shapes(_ chart: ResolvedChart, _ cssClass: String) -> [ResolvedMarkShape] {
	chart.marks.filter { $0.style.cssClasses.contains(cssClass) }
}

private func firstShape(_ chart: ResolvedChart, _ cssClass: String) -> ResolvedMarkShape? {
	shapes(chart, cssClass).first
}

/// the rect payload of a shape, if it is one.
private func rectOf(_ shape: ResolvedMarkShape?) -> (x: Double, y: Double, width: Double, height: Double, radius: Double)? {
	guard let shape, case .rect(let x, let y, let width, let height, let radius) = shape.geometry else { return nil }
	return (x, y, width, height, radius)
}

/// the line payload of a shape, if it is one.
private func lineOf(_ shape: ResolvedMarkShape?) -> (x1: Double, y1: Double, x2: Double, y2: Double)? {
	guard let shape, case .line(let x1, let y1, let x2, let y2) = shape.geometry else { return nil }
	return (x1, y1, x2, y2)
}

private func pathOf(_ shape: ResolvedMarkShape?) -> (d: String, closed: Bool)? {
	guard let shape, case .path(let d, let closed) = shape.geometry else { return nil }
	return (d, closed)
}

private func textOf(_ shape: ResolvedMarkShape) -> (x: Double, y: Double, value: String, anchor: String, size: Double)? {
	guard case .text(let x, let y, let value, let anchor, let size) = shape.geometry else { return nil }
	return (x, y, value, anchor, size)
}

/// the `x,y` pairs a linear path visits — every command in these paths is
/// `M` or `L`, so each whitespace token after a command is one pair.
private func linePoints(_ d: String) -> [(x: Double, y: Double)] {
	var points: [(x: Double, y: Double)] = []
	for chunk in d.split(whereSeparator: { $0 == "M" || $0 == "L" || $0 == "Z" }) {
		for token in chunk.split(whereSeparator: { $0 == " " }) {
			let pair = token.split(separator: ",")
			guard pair.count == 2, let x = Double(pair[0]), let y = Double(pair[1]) else { continue }
			points.append((x, y))
		}
	}
	return points
}

/// d3 band geometry over `count` categories across `span` pixels.
private func bandStep(_ span: Double, _ count: Int) -> Double {
	span / (Double(count) - 0.25 + 0.1)
}

/// the label column a y tick's text occupies: `right + 6` start-anchored, or
/// `left - 6` end-anchored. this is the placement rule the emitter applies.
private func tickLabelX(_ tick: ResolvedTick, _ metrics: ChartMetrics) -> Double {
	tick.anchor == "start" ? metrics.plotRight + 6 : metrics.plotLeft - 6
}

/// the label row an x tick's text occupies: above the plot for a top axis,
/// below it otherwise.
private func tickLabelY(_ tick: ResolvedTick, _ metrics: ChartMetrics) -> Double {
	tick.anchor == "top" ? metrics.plotTop - 8 : metrics.plotBottom + 16
}

// MARK: - frame

@Suite("chart layout · frame")
struct ChartLayoutFrameTests {
	@Test("width resolves from height × aspect ratio, clamps, and yields to the override")
	func widthResolution() {
		let spec = ChartSpec(
			[.bar(x: .value("x", "a"), y: .value("y", 1.0))],
			config: ChartConfig(height: 320, aspectRatio: 2),
			id: "w"
		)
		#expect(spec.resolve().metrics.width == 640)
		#expect(spec.resolve(widthOverride: 900).metrics.width == 900)
		#expect(spec.resolve(widthOverride: 10).metrics.width == 160)
		#expect(spec.resolve(widthOverride: 99_999).metrics.width == 4096)
		#expect(spec.resolve().metrics.height == 320)
	}

	@Test("foregroundScale colors marks and legend swatches; unmapped series cycle the palette")
	func foregroundScaleWiring() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "Q1"), y: .value("Sales", 3.0)).foregroundStyle(by: "Boreas"),
			.bar(x: .value("Q", "Q1"), y: .value("Sales", 4.0)).foregroundStyle(by: "Errors"),
			.bar(x: .value("Q", "Q1"), y: .value("Sales", 5.0)).foregroundStyle(by: "Zephyr"),
		]
		let chart = ChartSpec(
			marks,
			config: ChartConfig(foregroundScale: ["Boreas": .c5, "Errors": .danger]),
			id: "fs"
		).resolve()
		let bars = shapes(chart, "chart__bar")
		#expect(bars.count == 3)
		#expect(bars[0].style.color == .c5)
		#expect(bars[0].style.cssClasses.contains("chart__c5"))
		#expect(bars[1].style.color == .danger)
		#expect(!bars[1].style.cssClasses.contains("chart__c3"))
		#expect(bars[2].style.color == .c3)
		#expect(bars[2].style.cssClasses.contains("chart__c3"))

		#expect(chart.legendItems.map(\.label) == ["Boreas", "Errors", "Zephyr"])
		#expect(chart.legendItems[0].color == .c5)
		#expect(chart.legendItems[0].cssClass == "chart__c5")
		#expect(chart.legendItems[1].color == .danger)
		#expect(chart.legendItems[1].cssClass == "")
		#expect(chart.legendItems[2].color == .c3)
		#expect(chart.legendItems[2].cssClass == "chart__c3")
	}

	@Test("a trailing y axis shifts plotRight inward and start-anchors its ticks")
	func trailingYAxis() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "Q1"), y: .value("V", 4.0)),
			.bar(x: .value("Q", "Q2"), y: .value("V", 6.0)),
		]
		let automatic = ChartSpec(marks, id: "ty").resolve()
		let trailing = ChartSpec(marks, config: ChartConfig(yAxis: AxisConfig(position: .trailing)), id: "ty").resolve()
		#expect(trailing.metrics.plotRight < automatic.metrics.plotRight)
		#expect(trailing.metrics.plotLeft < automatic.metrics.plotLeft)

		let yTicks = trailing.ticks.filter { $0.axis == .y }
		#expect(!yTicks.isEmpty)
		#expect(yTicks.allSatisfy { $0.anchor == "start" })
		#expect(yTicks.allSatisfy { near(tickLabelX($0, trailing.metrics), trailing.metrics.plotRight + 6) })
		#expect(automatic.ticks.filter { $0.axis == .y }.allSatisfy { $0.anchor == "end" })
		#expect(yTicks.allSatisfy { $0.position >= trailing.metrics.plotTop - 1 && $0.position <= trailing.metrics.plotBottom + 1 })
	}

	@Test("a top x axis moves the plot down and anchors its ticks above it")
	func topXAxis() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "Q1"), y: .value("V", 4.0)),
			.bar(x: .value("Q", "Q2"), y: .value("V", 6.0)),
		]
		let automatic = ChartSpec(marks, id: "tx").resolve()
		let top = ChartSpec(marks, config: ChartConfig(xAxis: AxisConfig(position: .top)), id: "tx").resolve()
		#expect(top.metrics.plotTop > automatic.metrics.plotTop)

		let xTicks = top.ticks.filter { $0.axis == .x }
		#expect(!xTicks.isEmpty)
		#expect(xTicks.allSatisfy { $0.anchor == "top" })
		#expect(xTicks.allSatisfy { tickLabelY($0, top.metrics) < top.metrics.plotTop })
		#expect(xTicks.map(\.label) == ["Q1", "Q2"])
		#expect(automatic.ticks.filter { $0.axis == .x }.allSatisfy { $0.anchor == "bottom" })
	}

	@Test("grid lines follow the axis flags and the baseline survives a hidden axis")
	func gridLinesAndBaseline() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "Q1"), y: .value("V", 4.0)),
			.bar(x: .value("Q", "Q2"), y: .value("V", 6.0)),
		]
		let chart = ChartSpec(marks, id: "g").resolve()
		#expect(chart.gridLines.contains { $0.axis == .y })
		#expect(chart.gridLines.contains { $0.axis == .x })
		let horizontal = chart.gridLines.filter { $0.axis == .y }
		#expect(horizontal.allSatisfy { near($0.x1, chart.metrics.plotLeft) && near($0.x2, chart.metrics.plotRight) })
		#expect(chart.gridLines.allSatisfy { $0.isMajor })

		let bare = ChartSpec(marks, config: ChartConfig(xAxis: .hidden, yAxis: .hidden), id: "g").resolve()
		#expect(bare.gridLines.isEmpty)
		#expect(bare.ticks.isEmpty)
		let baseline = firstShape(bare, "chart__baseline")
		let line = lineOf(baseline)
		#expect(line != nil)
		#expect(near(line?.y1 ?? 0, bare.metrics.plotBottom))
		#expect(near(line?.x1 ?? 0, bare.metrics.plotLeft))
		#expect(near(line?.x2 ?? 0, bare.metrics.plotRight))
	}

	@Test("an empty declaration resolves an empty chart that still carries its title")
	func emptyChart() {
		let chart = ChartSpec([], config: ChartConfig(title: "Nothing"), id: "e").resolve()
		#expect(chart.isEmpty)
		#expect(chart.title == "Nothing")
		#expect(chart.marks.isEmpty)
		#expect(chart.gridLines.isEmpty)
		#expect(chart.ticks.isEmpty)
		#expect(chart.legendItems.isEmpty)
		#expect(chart.selection == nil)
		#expect(chart.donutCenter == nil)
		#expect(chart.accessibilityTable == nil)
		#expect(chart.metrics.width > 0)
		#expect(chart.metrics.plotWidth > 0)
		#expect(chart.metrics.plotHeight > 0)
	}

	@Test("banded x labels thin by a measured stride and always keep index 0")
	func bandedXAxisThinsLongLabels() {
		let labels = (1...8).map { "Very long \($0)" }
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let chart = ChartSpec(marks, id: "bt").resolve(widthOverride: 490)
		let xTicks = chart.ticks.filter { $0.axis == .x }
		let step = bandStep(chart.metrics.plotWidth, labels.count)
		let pitch = step * 0.75
		let longest = labels.map { $0.count }.max() ?? 0
		let expectedStride = Int(((Double(longest) * 7.2 + 6.0) / pitch).rounded(.up))
		#expect(expectedStride == 3)
		#expect(xTicks.count == 3)
		#expect(xTicks.first?.label == labels[0])
		#expect(xTicks.map(\.label) == [labels[0], labels[3], labels[6]])
		for (slot, tick) in xTicks.enumerated() {
			let index = slot * expectedStride
			let expectedCenter = chart.metrics.plotLeft + step * (0.05 + Double(index)) + pitch / 2
			#expect(near(tick.position, expectedCenter))
		}
	}

	@Test("an explicit x tickCount caps banded x labels")
	func bandedXAxisTickCountCaps() {
		let labels = ["A", "B", "C", "D", "E", "F", "G", "H"]
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let auto = ChartSpec(marks, id: "tc").resolve(widthOverride: 490)
		let capped = ChartSpec(
			marks,
			config: ChartConfig(xAxis: AxisConfig(tickCount: 3)),
			id: "tc"
		).resolve(widthOverride: 490)
		#expect(auto.ticks.filter { $0.axis == .x }.map(\.label) == labels)
		let xTicks = capped.ticks.filter { $0.axis == .x }
		#expect(xTicks.count == 3)
		#expect(xTicks.map(\.label) == [labels[0], labels[3], labels[6]])
	}

	@Test("short banded x labels keep a one-to-one tick")
	func shortBandedXLabelsKeepOneToOne() {
		let labels = ["A", "B", "C", "D", "E", "F", "G", "H"]
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let chart = ChartSpec(marks, id: "st").resolve(widthOverride: 490)
		let xTicks = chart.ticks.filter { $0.axis == .x }
		#expect(xTicks.count == labels.count)
		#expect(xTicks.map(\.label) == labels)
	}

	@Test("banded x grid lines keep one line per category when labels thin")
	func bandedXGridLinesStayPerCategory() {
		let labels = (1...8).map { "Very long \($0)" }
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let chart = ChartSpec(marks, id: "bg").resolve(widthOverride: 490)
		let xTicks = chart.ticks.filter { $0.axis == .x }
		let xLines = chart.gridLines.filter { $0.axis == .x }
		#expect(xTicks.count == 3)
		#expect(xLines.count == labels.count)
		let step = bandStep(chart.metrics.plotWidth, labels.count)
		let pitch = step * 0.75
		for (index, line) in xLines.enumerated() {
			let expected = chart.metrics.plotLeft + step * (0.05 + Double(index)) + pitch / 2
			#expect(near(line.x1, expected))
			#expect(near(line.x2, expected))
			#expect(near(line.y1, chart.metrics.plotTop))
			#expect(near(line.y2, chart.metrics.plotBottom))
		}
	}

	@Test("a requested x tickCount never bypasses the banded collision stride")
	func bandedTickCountRespectsCollisionStride() {
		let labels = (1...12).map { "Very long \($0)" }
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let width = 490
		let baseline = ChartSpec(marks, id: "tcb").resolve(widthOverride: width)
		let baselineTicks = baseline.ticks.filter { $0.axis == .x }
		let step = bandStep(baseline.metrics.plotWidth, labels.count)
		let pitch = step * 0.75
		let longest = labels.map { $0.count }.max() ?? 0
		let labelWidth = Double(longest) * 7.2
		let collisionStride = Int(((labelWidth + 6.0) / pitch).rounded(.up))
		#expect(collisionStride == 4)
		// no request: collision thinning alone.
		#expect(baselineTicks.map(\.label) == [labels[0], labels[4], labels[8]])
		#expect(baselineTicks.count == 3)

		// tickCount: 8 would ask for stride ceil(12 / 8) = 2, below the collision
		// floor of 4 — the fix clamps up to max(2, 4) = 4.
		let cappedAtEight = ChartSpec(
			marks,
			config: ChartConfig(xAxis: AxisConfig(tickCount: 8)),
			id: "tcb"
		).resolve(widthOverride: width)
		let eightTicks = cappedAtEight.ticks.filter { $0.axis == .x }
		#expect(eightTicks.map(\.label) == [labels[0], labels[4], labels[8]])
		#expect(eightTicks.count <= 6, "pre-fix tickCount: 8 emitted 6 overlapping ticks")
		#expect(eightTicks.count <= baselineTicks.count)
		for (a, b) in zip(eightTicks, eightTicks.dropFirst()) {
			#expect(b.position - a.position >= labelWidth + 6.0 - 0.01)
		}
		let eightStride = Int(((eightTicks[1].position - eightTicks[0].position) / step).rounded())
		#expect(eightStride >= collisionStride)

		// tickCount: 2 asks for stride ceil(12 / 2) = 6, above the floor — the
		// request may thin further, so 6 wins.
		let cappedAtTwo = ChartSpec(
			marks,
			config: ChartConfig(xAxis: AxisConfig(tickCount: 2)),
			id: "tcb"
		).resolve(widthOverride: width)
		let twoTicks = cappedAtTwo.ticks.filter { $0.axis == .x }
		#expect(twoTicks.map(\.label) == [labels[0], labels[6]])
		#expect(twoTicks.count == 2)
		let twoStride = Int(((twoTicks[1].position - twoTicks[0].position) / step).rounded())
		#expect(twoStride >= collisionStride)
		#expect(twoTicks[1].position - twoTicks[0].position >= labelWidth + 6.0 - 0.01)
	}

	@Test("a single-category banded x axis stays stride one")
	func singleBandedCategoryKeepsStrideOne() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "A very long single category"), y: .value("V", 5.0)),
		]
		let chart = ChartSpec(
			marks,
			config: ChartConfig(xAxis: AxisConfig(tickCount: 8)),
			id: "sbc"
		).resolve(widthOverride: 160)
		let xTicks = chart.ticks.filter { $0.axis == .x }
		#expect(xTicks.count == 1)
		#expect(xTicks.first?.label == "A very long single category")
		let step = bandStep(chart.metrics.plotWidth, 1)
		let pitch = step * 0.75
		let expectedCenter = chart.metrics.plotLeft + step * 0.05 + pitch / 2
		#expect(near(xTicks.first?.position ?? 0, expectedCenter))
	}

	@Test("the tick and donut probe fixtures match the emitter's pinned markup")
	func probeFixturesMatchEmitter() {
		let labels = (1...12).map { "Very long \($0)" }
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("Q", label), y: .value("V", Double(index + 1)))
		}
		let ticks = ChartSVGEmitter.render(
			ChartSpec(marks, config: ChartConfig(xAxis: AxisConfig(tickCount: 8)), id: "tick-probe"),
			width: 490,
			wiring: StaticChartWiring()
		).markup.html
		#expect(ticks.contains("<text class=\"chart__axis-label chart__axis-label--x\" x=\"59.42\" y=\"296\" text-anchor=\"middle\">Very long 1</text>"))
		#expect(ticks.contains("<text class=\"chart__axis-label chart__axis-label--x\" x=\"204.57\" y=\"296\" text-anchor=\"middle\">Very long 5</text>"))
		#expect(ticks.contains("<text class=\"chart__axis-label chart__axis-label--x\" x=\"349.72\" y=\"296\" text-anchor=\"middle\">Very long 9</text>"))
		#expect(ticks.components(separatedBy: "chart__axis-label--x").count - 1 == 3)

		let donut = ChartSVGEmitter.render(
			ChartSpec([
				.sector(angle: .value("S", 60_000.0), category: "A"),
				.sector(angle: .value("S", 64_800.0), category: "B"),
			], config: ChartConfig(innerRadius: 0.55), id: "donut-probe"),
			wiring: StaticChartWiring()
		).markup.html
		#expect(donut.contains("<figcaption class=\"chart__donut-center\"><span class=\"chart__donut-value\">124.8k</span><span class=\"chart__donut-label\">Total</span></figcaption>"))
		#expect(donut.contains("A81.4,81.4"))
	}
}

// MARK: - bars

@Suite("chart layout · bars")
struct ChartLayoutBarTests {
	@Test("a categorical y lays horizontal bars along x from zero to the value")
	func horizontalBars() {
		let chart = ChartSpec(
			[.bar(x: .value("Sales", 40.0), y: .value("Region", "EU"))],
			id: "hb"
		).resolve()
		let bar = rectOf(firstShape(chart, "chart__bar"))
		#expect(bar != nil)
		guard let bar else { return }
		// the inferred x domain is zero-pinned, so 0 is plotLeft and 40 is plotRight.
		#expect(near(bar.x, chart.metrics.plotLeft))
		#expect(near(bar.x + bar.width, chart.metrics.plotRight))
		#expect(bar.width > 0)
		// one band across the plot: its mark centres vertically on a symmetric
		// d3 band (outer + half the band = half the span).
		#expect(near(bar.y + bar.height / 2, (chart.metrics.plotTop + chart.metrics.plotBottom) / 2))
		#expect(near(bar.height, bandStep(chart.metrics.plotHeight, 1) * 0.75))
	}

	@Test("a banded y axis keeps every label regardless of length or count")
	func bandedYAxisNeverThins() {
		let labels = (1...8).map { "Very long \($0)" }
		let marks: [ChartMark] = labels.enumerated().map { index, label in
			.bar(x: .value("V", Double(index + 1)), y: .value("Q", label))
		}
		let chart = ChartSpec(
			marks,
			config: ChartConfig(yAxis: AxisConfig(tickCount: 2)),
			id: "yb"
		).resolve(widthOverride: 490)
		let yTicks = chart.ticks.filter { $0.axis == .y }
		#expect(yTicks.count == labels.count)
		#expect(yTicks.map(\.label) == labels)
	}

	@Test("a horizontal bar carries its band category as the hit")
	func horizontalBarHit() {
		let chart = ChartSpec(
			[.bar(x: .value("Sales", 40.0), y: .value("Region", "eu"))],
			id: "hb"
		).resolve()
		let hit = firstShape(chart, "chart__bar")?.hit
		#expect(hit?.category == "eu")
		#expect(hit?.markID == "hb-mark-eu")
		#expect(hit?.axis == .y, "a horizontal bar's band lives on the y axis")

		// a vertical bar's category lives on x
		let vertical = ChartSpec(
			[.bar(x: .value("Region", "eu"), y: .value("Sales", 40.0))],
			id: "vb"
		).resolve()
		#expect(firstShape(vertical, "chart__bar")?.hit?.axis == .x)
	}

	@Test("a y-axis selection on a horizontal bar resolves to the band's row")
	func horizontalBarSelection() {
		let chart = ChartSpec(
			[
				.bar(x: .value("Sales", 40.0), y: .value("Region", "eu")),
				.bar(x: .value("Sales", 25.0), y: .value("Region", "us")),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .y, value: .category("us"))),
			id: "hb"
		).resolve()
		guard let selection = chart.selection else {
			Issue.record("expected a y-band selection")
			return
		}
		#expect(selection.category == "us")
		#expect(near(selection.x, chart.metrics.plotLeft))
		#expect(near(selection.width, chart.metrics.plotWidth))
		#expect(near(selection.height, bandStep(chart.metrics.plotHeight, 2) * 0.75))
		let bars = shapes(chart, "chart__bar")
		let selected = bars.filter { $0.style.cssClasses.contains("chart__mark--selected") }
		#expect(selected.count == 1)
		#expect(selected.first?.hit?.category == "us")
		guard let bar = rectOf(selected.first) else {
			Issue.record("expected the selected bar")
			return
		}
		#expect(near(selection.y, bar.y))
		#expect(near(selection.y + selection.height, bar.y + bar.height))
	}

	@Test("a horizontal bar with long y labels widens the left gutter without starving the plot")
	func horizontalBarYLabelGutter() {
		let spec = ChartSpec(
			[
				.bar(x: .value("V", 3.0), y: .value("Q", "Priya Patel")),
				.bar(x: .value("V", 5.0), y: .value("Q", "Membership")),
			],
			id: "gutter"
		)
		let chart = spec.resolve(widthOverride: 480)
		#expect(chart.metrics.plotLeft > 56)
		#expect(chart.metrics.plotLeft <= 480 * 0.42)
		#expect(near(chart.metrics.plotLeft, ChartTextMetrics.width("Priya Patel", size: 12) + 14))

		let narrow = spec.resolve(widthOverride: 160)
		#expect(near(narrow.metrics.plotLeft, 160 * 0.42), "the gutter never takes more than 42% of the width")

		let vertical = ChartSpec([.bar(x: .value("Q", "Jan"), y: .value("V", 4.0))], id: "v").resolve()
		#expect(near(vertical.metrics.plotLeft, 44), "a vertical chart's metrics do not move")
	}

	@Test("normalized stacking rescales each band to 0…1 and labels the axis in percent")
	func normalizedStacking() {
		let marks: [ChartMark] = [
			.bar(x: .value("Q", "Q1"), y: .value("V", 30.0), stacking: .normalized).foregroundStyle(by: "A"),
			.bar(x: .value("Q", "Q1"), y: .value("V", 70.0), stacking: .normalized).foregroundStyle(by: "B"),
		]
		let chart = ChartSpec(marks, id: "ns").resolve()
		let bars = shapes(chart, "chart__bar")
		#expect(bars.count == 2)
		let first = rectOf(bars.first)
		let second = rectOf(bars.count > 1 ? bars[1] : nil)
		#expect(first != nil && second != nil)
		guard let first, let second else { return }
		let plotHeight = chart.metrics.plotHeight
		#expect(near(first.height, plotHeight * 0.3))
		#expect(near(second.height, plotHeight * 0.7))
		#expect(near(second.y + second.height, first.y))
		#expect(near(second.y, chart.metrics.plotTop))
		#expect(near(first.y + first.height, chart.metrics.plotBottom))
		#expect(near(first.x, second.x))
		#expect(near(first.width, second.width))

		let labels = chart.ticks.filter { $0.axis == .y }.map(\.label)
		#expect(labels.contains("0%"))
		#expect(labels.contains("100%"))
	}

	@Test("a floating bar spans its two bounds, never the baseline")
	func floatingBar() {
		let chart = ChartSpec(
			[.bar(x: .value("Day", "Mon"), yStart: .value("Lo", 10.0), yEnd: .value("Hi", 25.0))],
			config: ChartConfig(yDomain: 0...30),
			id: "fb"
		).resolve()
		guard let bar = rectOf(firstShape(chart, "chart__bar")) else {
			Issue.record("expected a floating bar")
			return
		}
		let plotHeight = chart.metrics.plotHeight
		let bottom = chart.metrics.plotBottom
		#expect(near(bar.y, bottom - 25.0 / 30 * plotHeight))
		#expect(near(bar.y + bar.height, bottom - 10.0 / 30 * plotHeight))
		#expect(!near(bar.y + bar.height, bottom))
	}

	@Test("MarkDimension.ratio measures pixels, never a data span")
	func ratioWidth() {
		let plain = ChartSpec([.bar(x: .value("Q", "Q1"), y: .value("V", 5.0))], id: "rw").resolve()
		let ratio = ChartSpec([.bar(x: .value("Q", "Q1"), y: .value("V", 5.0), width: .ratio(0.5))], id: "rw").resolve()
		guard let full = rectOf(firstShape(plain, "chart__bar")),
			let half = rectOf(firstShape(ratio, "chart__bar"))
		else {
			Issue.record("expected two bars")
			return
		}
		#expect(near(half.width, full.width * 0.5))

		let linear = ChartSpec(
			[.bar(x: .value("X", 3.0), y: .value("V", 5.0), width: .ratio(0.5))],
			id: "rw2"
		).resolve()
		guard let wide = rectOf(firstShape(linear, "chart__bar")) else {
			Issue.record("expected a bar on a linear axis")
			return
		}
		#expect(near(wide.width, linear.metrics.plotWidth * 0.5))
	}

	@Test("the smoke page's six bars resolve the ids browser-smoke.mjs clicks")
	func smokePageIDs() {
		let data: [(month: String, product: String, sales: Double)] = [
			("Jan", "Atlas", 12), ("Jan", "Boreas", 8),
			("Feb", "Atlas", 20), ("Feb", "Boreas", 15),
			("Mar", "Atlas", 16), ("Mar", "Boreas", 24),
		]
		let marks = data.map { datum in
			ChartMark.bar(
				x: .value("Month", datum.month),
				y: .value("Sales", datum.sales),
				stacking: .unstacked
			).foregroundStyle(by: datum.product)
		}
		let chart = ChartSpec(
			marks,
			config: ChartConfig(yScale: .linear(domain: 0...28)),
			id: "smoke-chart"
		).resolve()
		let bars = shapes(chart, "chart__bar")
		#expect(bars.count == 6)
		#expect(Set(bars.compactMap { $0.hit?.markID }) == [
			"smoke-chart-mark-Jan-Atlas", "smoke-chart-mark-Jan-Boreas",
			"smoke-chart-mark-Feb-Atlas", "smoke-chart-mark-Feb-Boreas",
			"smoke-chart-mark-Mar-Atlas", "smoke-chart-mark-Mar-Boreas",
		])
		// unstacked bars share a band by subdividing it: six distinct starts,
		// each half a band wide.
		let frames = bars.compactMap { rectOf($0) }
		#expect(frames.count == 6)
		#expect(Set(frames.map { ($0.x * 100).rounded() }).count == 6)
		#expect(Set(frames.map { ($0.width * 100).rounded() }).count == 1)
		let band = bandStep(chart.metrics.plotWidth, 3) * 0.75
		#expect(near(frames[0].width, band / 2))
	}

	@Test("bar hit ids follow {id}-mark-{category}[-{series}]")
	func barHitIDs() {
		let plain = ChartSpec(
			[.bar(x: .value("Q", "Jan"), y: .value("V", 4.0))],
			id: "smoke-chart"
		).resolve()
		let plainHit = firstShape(plain, "chart__bar")?.hit
		#expect(plainHit?.markID == "smoke-chart-mark-Jan")
		#expect(plainHit?.category == "Jan")
		#expect(plainHit?.series == nil)
		#expect(plainHit?.value == 4)

		let series = ChartSpec(
			[.bar(x: .value("Q", "Jan"), y: .value("V", 4.0)).foregroundStyle(by: "Atlas")],
			id: "smoke-chart"
		).resolve()
		let seriesHit = firstShape(series, "chart__bar")?.hit
		#expect(seriesHit?.markID == "smoke-chart-mark-Jan-Atlas")
		#expect(seriesHit?.series == "Atlas")
		#expect(seriesHit?.wireSlot == "Jan|Atlas")

		// html ids may not contain spaces; the legacy renderer stripped them.
		let spaced = ChartSpec(
			[.bar(x: .value("Q", "Jan"), y: .value("V", 4.0))],
			id: "my chart"
		).resolve()
		#expect(firstShape(spaced, "chart__bar")?.hit?.markID == "mychart-mark-Jan")

		// no id means no stable element identity, but the hit still exists so
		// an island can route the click: its markID is empty.
		let anonymous = ChartSpec([.bar(x: .value("Q", "Jan"), y: .value("V", 4.0))]).resolve()
		let anonymousHit = firstShape(anonymous, "chart__bar")?.hit
		#expect(anonymousHit != nil)
		#expect(anonymousHit?.markID == "")
		#expect(anonymousHit?.category == "Jan")
	}
}

// MARK: - areas, rules, rects

@Suite("chart layout · areas, rules and rects")
struct ChartLayoutAreaRuleRectTests {
	@Test("a ranged area closes between its two bounds rather than the baseline")
	func rangedArea() {
		let chart = ChartSpec(
			[
				.area(x: .value("M", "Jan"), yStart: .value("p10", 10.0), yEnd: .value("p90", 25.0)),
				.area(x: .value("M", "Feb"), yStart: .value("p10", 12.0), yEnd: .value("p90", 22.0)),
			],
			config: ChartConfig(yDomain: 0...30),
			id: "ra"
		).resolve()
		#expect(shapes(chart, "chart__area").count == 1)
		guard let area = pathOf(firstShape(chart, "chart__area")) else {
			Issue.record("expected an area path")
			return
		}
		#expect(area.closed)
		let points = linePoints(area.d)
		#expect(points.count == 4)
		let ys = points.map(\.y)
		let plotHeight = chart.metrics.plotHeight
		let bottom = chart.metrics.plotBottom
		#expect(near(ys.min() ?? 0, bottom - 25.0 / 30 * plotHeight))
		#expect(near(ys.max() ?? 0, bottom - 10.0 / 30 * plotHeight))
		#expect(!ys.contains { near($0, bottom, 0.5) })
	}

	@Test("stacked areas accumulate upper and lower baselines per x")
	func stackedAreas() {
		let marks: [ChartMark] = [
			.area(x: .value("X", 1.0), y: .value("V", 10.0), stacking: .stacked).foregroundStyle(by: "A"),
			.area(x: .value("X", 2.0), y: .value("V", 20.0), stacking: .stacked).foregroundStyle(by: "A"),
			.area(x: .value("X", 1.0), y: .value("V", 5.0), stacking: .stacked).foregroundStyle(by: "B"),
			.area(x: .value("X", 2.0), y: .value("V", 5.0), stacking: .stacked).foregroundStyle(by: "B"),
		]
		let chart = ChartSpec(marks, config: ChartConfig(yDomain: 0...30), id: "sa").resolve()
		let areas = shapes(chart, "chart__area")
		#expect(areas.count == 2)
		guard areas.count == 2,
			let lowerSeries = pathOf(areas[0]),
			let upperSeries = pathOf(areas[1])
		else {
			Issue.record("expected two stacked area paths")
			return
		}
		let plotHeight = chart.metrics.plotHeight
		let bottom = chart.metrics.plotBottom
		// series a: upper 10..20, lower 0.
		let a = linePoints(lowerSeries.d).map(\.y)
		#expect(near(a.min() ?? 0, bottom - 20.0 / 30 * plotHeight))
		#expect(near(a.max() ?? 0, bottom))
		// series b stacks on a: upper 15..25, lower 10..20.
		let b = linePoints(upperSeries.d).map(\.y)
		#expect(near(b.min() ?? 0, bottom - 25.0 / 30 * plotHeight))
		#expect(near(b.max() ?? 0, bottom - 10.0 / 30 * plotHeight))
	}

	@Test("a single positive area pins the y domain's lower bound to zero")
	func areaZeroPin() {
		let chart = ChartSpec(
			[
				.area(x: .value("X", 1.0), y: .value("V", 10.0)),
				.area(x: .value("X", 2.0), y: .value("V", 30.0)),
			],
			id: "az"
		).resolve()
		#expect(chart.ticks.filter { $0.axis == .y }.map(\.label).contains("0"))
		guard let area = pathOf(firstShape(chart, "chart__area")) else {
			Issue.record("expected an area path")
			return
		}
		#expect(near(linePoints(area.d).map(\.y).max() ?? 0, chart.metrics.plotBottom))
	}

	@Test("a horizontal rule on a categorical bar chart keeps its colour and dash")
	func styledHorizontalRule() {
		let chart = ChartSpec(
			[
				.bar(x: .value("Q", "Jan"), y: .value("V", 12.0)),
				.rule(y: .value("Target", 15.0), lineStyle: ChartLineStyle(width: 2, dash: [6, 4]))
					.foregroundStyle(.c2),
			],
			config: ChartConfig(yDomain: 0...28),
			id: "rule"
		).resolve()
		guard let rule = firstShape(chart, "chart__rule") else {
			Issue.record("expected a rule")
			return
		}
		#expect(rule.style.color == .c2)
		#expect(rule.style.dash == [6, 4])
		#expect(rule.style.lineWidth == 2)
		#expect(!rule.style.cssClasses.contains("chart__rule--v"))
		guard let line = lineOf(rule) else {
			Issue.record("expected a rule line")
			return
		}
		#expect(near(line.x1, chart.metrics.plotLeft))
		#expect(near(line.x2, chart.metrics.plotRight))
		#expect(near(line.y1, line.y2))
		#expect(near(line.y1, chart.metrics.plotBottom - 15.0 / 28 * chart.metrics.plotHeight))
	}

	@Test("a bounded segment rule lands on the band centre and spans its two bounds")
	func boundedSegmentRule() {
		let chart = ChartSpec(
			[
				.bar(x: .value("Q", "Jan"), y: .value("V", 12.0)),
				.bar(x: .value("Q", "Feb"), y: .value("V", 9.0)),
				.rule(x: .value("M", "Jan"), yStart: .value("p10", 8.0), yEnd: .value("p90", 22.0)),
			],
			config: ChartConfig(yDomain: 0...28),
			id: "seg"
		).resolve()
		guard let rule = firstShape(chart, "chart__rule"), let line = lineOf(rule) else {
			Issue.record("expected a segment rule")
			return
		}
		#expect(rule.style.cssClasses.contains("chart__rule--v"))
		#expect(near(line.x1, line.x2))
		let step = bandStep(chart.metrics.plotWidth, 2)
		let expectedX = chart.metrics.plotLeft + step * 0.05 + step * 0.75 / 2
		#expect(near(line.x1, expectedX))
		// the segment spans 8…22; which end is y1 depends on the extent's order.
		#expect(near(min(line.y1, line.y2), chart.metrics.plotBottom - 22.0 / 28 * chart.metrics.plotHeight))
		#expect(near(max(line.y1, line.y2), chart.metrics.plotBottom - 8.0 / 28 * chart.metrics.plotHeight))
	}

	@Test("three days by four hours resolve twelve non-overlapping band-aligned cells")
	func rectGrid() {
		var marks: [ChartMark] = []
		for day in ["Mon", "Tue", "Wed"] {
			for hour in ["0", "6", "12", "18"] {
				marks.append(.rect(x: .value("Day", day), y: .value("Hour", hour), intensity: 0.5))
			}
		}
		let chart = ChartSpec(marks, id: "grid").resolve()
		let cells = shapes(chart, "chart__rect")
		#expect(cells.count == 12)
		var frames: [(x: Double, y: Double, width: Double, height: Double)] = []
		for cell in cells {
			guard let frame = rectOf(cell) else {
				Issue.record("expected a rect")
				return
			}
			#expect(frame.width > 0)
			#expect(frame.height > 0)
			frames.append((frame.x, frame.y, frame.width, frame.height))
		}
		for i in frames.indices {
			for j in frames.indices where j > i {
				let a = frames[i], b = frames[j]
				let overlap = a.x < b.x + b.width && b.x < a.x + a.width
					&& a.y < b.y + b.height && b.y < a.y + a.height
				#expect(!overlap)
			}
		}
		#expect(Set(frames.map { ($0.x * 100).rounded() }).count == 3)
		#expect(Set(frames.map { ($0.y * 100).rounded() }).count == 4)
		#expect(Set(frames.map { ($0.width * 100).rounded() }).count == 1)
		#expect(Set(frames.map { ($0.height * 100).rounded() }).count == 1)
	}
}

// MARK: - polar

@Suite("chart layout · polar")
struct ChartLayoutPolarTests {
	@Test("a single-sector pie closes with two semicircles and tips at the angular midpoint")
	func fullCircleSector() {
		let chart = ChartSpec(
			[.sector(angle: .value("S", 10.0), category: "Only")],
			config: ChartConfig(tooltips: true, height: 300, aspectRatio: 1),
			id: "pie"
		).resolve()
		guard let sector = firstShape(chart, "chart__sector"), let path = pathOf(sector) else {
			Issue.record("expected a sector path")
			return
		}
		#expect(path.closed)
		#expect(path.d.hasSuffix("Z"))
		// two arc commands: a single 360° arc collapses to nothing in svg.
		#expect(path.d.split(separator: "A").count - 1 == 2)
		// non-degenerate: the path spans a full diameter.
		let points = linePoints(path.d)
		let ys = points.map(\.y)
		let diameter = 2 * (Double(min(chart.metrics.width, chart.metrics.height)) / 2 - 12)
		#expect(near((ys.max() ?? 0) - (ys.min() ?? 0), diameter, 0.05))

		guard let tip = sector.tooltip else {
			Issue.record("expected a tooltip")
			return
		}
		let centreX = chart.metrics.width / 2
		let centreY = chart.metrics.height / 2
		#expect(near(tip.x, centreX))
		#expect(tip.y > centreY + 10)
	}

	@Test("a donut reports its centre; a pie does not")
	func donutCenter() {
		let sectors: [ChartMark] = [
			.sector(angle: .value("S", 4.0), category: "A"),
			.sector(angle: .value("S", 6.0), category: "B"),
		]
		let pie = ChartSpec(sectors, id: "d1").resolve()
		#expect(pie.donutCenter == nil)
		#expect(pie.legendItems.map(\.label) == ["A", "B"])

		let donut = ChartSpec(sectors, config: ChartConfig(innerRadius: 0.6), id: "d2").resolve()
		#expect(donut.donutCenter?.value == "10")
		#expect(donut.donutCenter?.label == "Total")

		let custom = ChartSpec(
			sectors,
			config: ChartConfig(innerRadius: 0.6, donutCenter: .custom(value: "42", label: nil)),
			id: "d3"
		).resolve()
		#expect(custom.donutCenter?.value == "42")
		#expect(custom.donutCenter?.label == nil)

		let hidden = ChartSpec(
			sectors,
			config: ChartConfig(innerRadius: 0.6, donutCenter: .hidden),
			id: "d4"
		).resolve()
		#expect(hidden.donutCenter == nil)
	}

	@Test("a large donut total compacts so the centre fits the hole; small totals stay exact")
	func donutCenterCompactsLargeTotal() {
		let large: [ChartMark] = [
			.sector(angle: .value("S", 60_000.0), category: "A"),
			.sector(angle: .value("S", 64_800.0), category: "B"),
		]
		let chart = ChartSpec(large, config: ChartConfig(innerRadius: 0.55), id: "d5").resolve()
		#expect(chart.donutCenter?.value == "124.8k")
		#expect((chart.donutCenter?.value.count ?? 0) <= 6)
		#expect(chart.donutCenter?.label == "Total")

		let small: [ChartMark] = [
			.sector(angle: .value("S", 1_000.0), category: "A"),
			.sector(angle: .value("S", 1_500.0), category: "B"),
		]
		let exact = ChartSpec(small, config: ChartConfig(innerRadius: 0.55), id: "d6").resolve()
		#expect(exact.donutCenter?.value == "2500")

		let boundary: [ChartMark] = [
			.sector(angle: .value("S", 9_999.0), category: "A"),
		]
		let atNineNineNineNine = ChartSpec(boundary, config: ChartConfig(innerRadius: 0.55), id: "d7").resolve()
		#expect(atNineNineNineNine.donutCenter?.value == "9999")
		let atTenThousand: [ChartMark] = [
			.sector(angle: .value("S", 10_000.0), category: "A"),
		]
		let compacted = ChartSpec(atTenThousand, config: ChartConfig(innerRadius: 0.55), id: "d8").resolve()
		#expect(compacted.donutCenter?.value == "10k")
	}

	@Test("a pie exposes a screen-reader table with one row per sector")
	func polarTable() {
		let chart = ChartSpec(
			[
				.sector(angle: .value("S", 3.0), category: "A"),
				.sector(angle: .value("S", 1.0), category: "B"),
			],
			id: "pt"
		).resolve()
		#expect(chart.accessibilityTable?.rows.count == 2)
		#expect(chart.accessibilityTable?.header.first == "Category")
		#expect(chart.accessibilityTable?.rows.first == ["A", "3", "75%"])
	}
}

// MARK: - radar and radial

@Suite("chart layout · radar and radial")
struct ChartLayoutRadialTests {
	private var spokeValues: [RadarAxisValue] {
		[
			RadarAxisValue(label: "reach", value: 8),
			RadarAxisValue(label: "reliability", value: 6),
			RadarAxisValue(label: "speed", value: 9),
			RadarAxisValue(label: "cost", value: 4),
			RadarAxisValue(label: "support", value: 7),
		]
	}

	@Test("radar reserves a label gutter so no spoke label leaves the frame")
	func radarLabelGutter() {
		let chart = ChartSpec(
			[.radar(spokeValues, series: "current")],
			config: ChartConfig(height: 300, aspectRatio: 1),
			id: "radar"
		).resolve()
		let labels = chart.marks.filter { $0.style.cssClasses.contains("chart__axis-label") }
		#expect(labels.count == spokeValues.count)
		for label in labels {
			guard let text = textOf(label) else {
				Issue.record("expected a text label")
				continue
			}
			let width = ChartTextMetrics.width(text.value, size: text.size)
			let box: ClosedRange<Double>
			switch text.anchor {
			case "start": box = text.x...(text.x + width)
			case "end": box = (text.x - width)...text.x
			default: box = (text.x - width / 2)...(text.x + width / 2)
			}
			#expect(box.lowerBound >= 0)
			#expect(box.upperBound <= chart.metrics.width)
		}
		let table = chart.accessibilityTable
		#expect(table != nil)
		#expect(table?.rows.count == spokeValues.count)
		#expect(table?.header.first == "Axis")
		#expect(table?.rows.first?.first == "reach")
	}

	@Test("radar draws four grid rings, one vertex per axis per series, and a legend")
	func radarRingsAndVertices() {
		let chart = ChartSpec(
			[
				.radar(spokeValues, series: "current"),
				.radar(spokeValues.map { RadarAxisValue(label: $0.label, value: $0.value / 2) }, series: "baseline"),
			],
			config: ChartConfig(height: 320, aspectRatio: 1),
			id: "radar2"
		).resolve()
		#expect(shapes(chart, "chart__grid-ring").count == 4)
		#expect(shapes(chart, "chart__grid-line").count == spokeValues.count)
		#expect(shapes(chart, "chart__radar").count == 2)
		#expect(shapes(chart, "chart__radar-vertex").count == 2 * spokeValues.count)
		#expect(chart.legendItems.map(\.label) == ["current", "baseline"])
	}

	@Test("two concentric radial series fill the legend and the screen-reader table")
	func radialSeries() {
		let chart = ChartSpec(
			[
				.radial(value: 72, of: 100, series: "cpu"),
				.radial(value: 45, of: 100, series: "memory"),
			],
			config: ChartConfig(height: 280, aspectRatio: 1),
			id: "radial"
		).resolve()
		#expect(chart.legendItems.map(\.label) == ["cpu", "memory"])
		#expect(chart.legendItems[0].color == .c1)
		#expect(chart.legendItems[1].color == .c2)
		#expect(shapes(chart, "chart__radial").count == 2)
		#expect(shapes(chart, "chart__radial-track").count == 2)
		let table = chart.accessibilityTable
		#expect(table?.rows.count == 2)
		#expect(table?.rows.first == ["cpu", "72", "72%"])

		let arcs = shapes(chart, "chart__radial").compactMap { pathOf($0) }
		#expect(arcs.count == 2)
		#expect(arcs.allSatisfy { !$0.closed && $0.d.contains("A") })
		// concentric: every ring starts at 12 o'clock, and the second sits one
		// ring pitch (26 units) inside the first.
		let outerStart = linePoints(arcs[0].d).first?.y ?? 0
		let innerStart = linePoints(arcs[1].d).first?.y ?? 0
		#expect(innerStart > outerStart)
		#expect(near(innerStart - outerStart, 26))

		let centreText = shapes(chart, "chart__radial-value").compactMap { textOf($0) }
		#expect(centreText.count == 1)
		#expect(centreText.first?.value == "72%")
	}
}

// MARK: - points and selection

@Suite("chart layout · points and selection")
struct ChartLayoutPointSelectionTests {
	@Test("points keep unique ids across all six shapes and honour size")
	func pointShapes() {
		let symbols: [ChartSymbolShape] = [.circle, .square, .triangle, .diamond, .cross, .asterisk]
		var marks: [ChartMark] = []
		for (index, symbol) in symbols.enumerated() {
			marks.append(.point(
				x: .value("X", Double(index)),
				y: .value("Y", Double(index) + 1),
				symbol: symbol,
				size: 5
			))
		}
		let chart = ChartSpec(marks, config: ChartConfig(tooltips: true), id: "pts").resolve()
		let points = shapes(chart, "chart__point")
		#expect(points.count == 6)
		#expect(Set(points.compactMap { $0.hit?.markID }).count == 6)
		#expect(points.allSatisfy { $0.hit != nil })
		#expect(points.allSatisfy { $0.tooltip != nil })
		#expect(points.first?.hit?.markID == "pts-mark-pt-s-0")

		guard let circle = points.first, case .circle(_, _, let radius) = circle.geometry else {
			Issue.record("expected a circle point")
			return
		}
		#expect(near(radius, 5))
		guard let square = rectOf(points.count > 1 ? points[1] : nil) else {
			Issue.record("expected a square point")
			return
		}
		#expect(near(square.width, 10))
		#expect(near(square.height, 10))
		// the glyph is centred on its datum: x = 1 of a 0…5 domain.
		#expect(near(square.x + square.width / 2, chart.metrics.plotLeft + chart.metrics.plotWidth / 5))
		for point in points.dropFirst(2) {
			guard case .path = point.geometry else {
				Issue.record("expected a symbol path")
				continue
			}
		}
	}

	@Test("a series'd point carries its series in the id")
	func seriesPointID() {
		let chart = ChartSpec(
			[.point(x: .value("X", 2.0), y: .value("Y", 3.0)).foregroundStyle(by: "Atlas")],
			config: ChartConfig(tooltips: true),
			id: "sp"
		).resolve()
		#expect(firstShape(chart, "chart__point")?.hit?.markID == "sp-mark-pt-Atlas-0")
	}

	@Test("a categorical x selection resolves to the band's frame")
	func categorySelection() {
		let chart = ChartSpec(
			[
				.bar(x: .value("Q", "Jan"), y: .value("V", 3.0)),
				.bar(x: .value("Q", "Feb"), y: .value("V", 5.0)),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("Feb"))),
			id: "sel"
		).resolve()
		guard let selection = chart.selection else {
			Issue.record("expected a selection")
			return
		}
		#expect(selection.category == "Feb")
		#expect(near(selection.y, chart.metrics.plotTop))
		#expect(near(selection.height, chart.metrics.plotHeight))
		#expect(near(selection.width, bandStep(chart.metrics.plotWidth, 2) * 0.75))
		#expect(selection.x > chart.metrics.plotLeft)
		// the selected band starts where feb's bar starts.
		guard let bar = rectOf(shapes(chart, "chart__bar").count > 1 ? shapes(chart, "chart__bar")[1] : nil) else {
			Issue.record("expected a bar")
			return
		}
		#expect(near(selection.x, bar.x))
	}

	@Test("every mark family carries the legacy css classes")
	func classParity() {
		let bar = ChartSpec([.bar(x: .value("Q", "a"), y: .value("V", 1.0))], id: "c").resolve()
		#expect(firstShape(bar, "chart__bar")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__bar"])

		let line = ChartSpec(
			[
				.line(x: .value("X", 1.0), y: .value("Y", 2.0)).foregroundStyle(by: "S"),
				.line(x: .value("X", 2.0), y: .value("Y", 3.0)).foregroundStyle(by: "S"),
			],
			id: "c"
		).resolve()
		#expect(firstShape(line, "chart__line")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__line"])

		let area = ChartSpec(
			[
				.area(x: .value("X", 1.0), y: .value("Y", 2.0), gradient: .fade()),
				.area(x: .value("X", 2.0), y: .value("Y", 3.0), gradient: .fade()),
			],
			id: "c"
		).resolve()
		#expect(firstShape(area, "chart__area")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__area", "chart__area--fade"])
		#expect(firstShape(area, "chart__area")?.style.gradient != nil)

		let point = ChartSpec([.point(x: .value("X", 1.0), y: .value("Y", 2.0))], id: "c").resolve()
		#expect(firstShape(point, "chart__point")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__point"])

		let rect = ChartSpec([.rect(x: .value("X", "a"), y: .value("Y", "b"))], id: "c").resolve()
		#expect(firstShape(rect, "chart__rect")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__rect"])

		let horizontalRule = ChartSpec([.rule(y: .value("Y", 2.0))], id: "c").resolve()
		#expect(firstShape(horizontalRule, "chart__rule")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__rule"])

		let verticalRule = ChartSpec([.rule(x: .value("X", 2.0))], id: "c").resolve()
		#expect(firstShape(verticalRule, "chart__rule")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__rule", "chart__rule--v"])

		let sector = ChartSpec([.sector(angle: .value("S", 1.0), category: "a")], id: "c").resolve()
		#expect(firstShape(sector, "chart__sector")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__sector"])

		let radar = ChartSpec(
			[.radar([("a", 1.0), ("b", 2.0), ("c", 3.0)])],
			id: "c"
		).resolve()
		#expect(firstShape(radar, "chart__radar")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__radar"])
		#expect(firstShape(radar, "chart__radar-vertex")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__radar-vertex"])

		let radial = ChartSpec([.radial(value: 50, of: 100)], id: "c").resolve()
		#expect(firstShape(radial, "chart__radial")?.style.cssClasses == ["chart__mark", "chart__c1", "chart__radial"])
		#expect(firstShape(radial, "chart__radial-track")?.style.cssClasses == ["chart__radial-track"])
	}

	@Test("a selected radar vertex and radial ring paint the selected mark class")
	func polarSelectedMarks() {
		let radar = ChartSpec(
			[.radar([("speed", 8.0), ("cost", 4.0), ("reach", 6.0)], series: "s")],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("cost"))),
			id: "rad"
		).resolve()
		let vertices = shapes(radar, "chart__radar-vertex")
		#expect(vertices.count == 3)
		#expect(vertices.filter { $0.style.cssClasses.contains("chart__mark--selected") }.map { $0.hit?.category } == ["cost"])

		let radial = ChartSpec(
			[
				.radial(value: 30, of: 100, series: "cpu"),
				.radial(value: 20, of: 100, series: "mem"),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("mem"))),
			id: "gauge"
		).resolve()
		let rings = shapes(radial, "chart__radial")
		#expect(rings.count == 2)
		#expect(rings.filter { $0.style.cssClasses.contains("chart__mark--selected") }.map { $0.hit?.category } == ["mem"])
	}

	@Test("a selected bar, heatmap cell and point carry the selected mark class")
	func cartesianSelectedMarks() {
		let bars = ChartSpec(
			[
				.bar(x: .value("Q", "Jan"), y: .value("V", 3.0)),
				.bar(x: .value("Q", "Feb"), y: .value("V", 5.0)),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("Feb"))),
			id: "sel"
		).resolve()
		let selectedBars = shapes(bars, "chart__bar").filter { $0.style.cssClasses.contains("chart__mark--selected") }
		#expect(selectedBars.map { $0.hit?.category } == ["Feb"])

		let cells = ChartSpec(
			[
				.rect(x: .value("Col", "a"), y: .value("Row", "r1"), intensity: 0.2),
				.rect(x: .value("Col", "b"), y: .value("Row", "r1"), intensity: 0.9),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("b"))),
			id: "heat"
		).resolve()
		let selectedCells = shapes(cells, "chart__rect").filter { $0.style.cssClasses.contains("chart__mark--selected") }
		#expect(selectedCells.count == 1)
		#expect(selectedCells.first?.hit?.category == "b")

		let points = ChartSpec(
			[
				.point(x: .value("Q", "jan"), y: .value("V", 3.0)),
				.point(x: .value("Q", "feb"), y: .value("V", 5.0)),
			],
			config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("feb"))),
			id: "pts"
		).resolve()
		let selectedPoints = shapes(points, "chart__point").filter { $0.style.cssClasses.contains("chart__mark--selected") }
		#expect(selectedPoints.map { $0.hit?.category } == ["feb"])
	}
}
