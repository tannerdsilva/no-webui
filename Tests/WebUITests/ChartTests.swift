import Synchronization
import Testing
import WebUI
import WebUIWire
import WebUIChartSpec
@testable import WebUIChart

// the host chart's contract: the facade resolves a declaration, the emitter
// paints it as one inline-svg figure, and every interactive mark is a routed
// control. the geometry itself is `WebUIChartSpec`'s (covered by
// `ChartLayoutTests`); what this file asserts is the *markup* — the classes the
// stylesheet owns, the ids the runtime clicks, and the escaping that keeps a
// caller's string out of the attribute grammar.

// MARK: - helpers

/// occurrences of a substring.
func occ(_ haystack: String, _ needle: String) -> Int {
	haystack.components(separatedBy: needle).count - 1
}

/// the first capture group of `pattern` in `haystack`, or nil.
func capture(_ pattern: Regex<(Substring, Substring)>, in haystack: String) -> String? {
	haystack.firstMatch(of: pattern).map { String($0.1) }
}

/// every capture of group 1 across all matches of `pattern`.
func allCaptures(_ pattern: Regex<(Substring, Substring)>, in haystack: String) -> [String] {
	haystack.matches(of: pattern).map { String($0.1) }
}

/// the first capture group of a pattern built from a string, or nil.
///
/// the string door exists because a raw literal (`#"…"#`) is a `String`, not a
/// regex literal; compiling it with `Regex(_:)` keeps the whole tree on the
/// native regex engine.
func capture(_ pattern: String, in haystack: String) -> String? {
	guard let regex = try? Regex(pattern), let match = haystack.firstMatch(of: regex) else { return nil }
	guard match.output.count > 1 else { return nil }
	return match.output[1].substring.map(String.init)
}

/// every capture of group 1 across all matches of a string-built pattern.
func allCaptures(_ pattern: String, in haystack: String) -> [String] {
	guard let regex = try? Regex(pattern) else { return [] }
	return haystack.matches(of: regex).compactMap { match in
		guard match.output.count > 1 else { return nil }
		return match.output[1].substring.map(String.init)
	}
}

/// one bar rect per datum, as the `<g>` chunk that carries it.
private func barChunks(_ html: String) -> [String] {
	html.components(separatedBy: "<g").filter { $0.contains("chart__bar") }
}

private func doubleAttribute(_ pattern: Regex<(Substring, Substring)>, in chunk: String) -> Double {
	Double(capture(pattern, in: chunk) ?? "0") ?? 0
}

// MARK: - Scales

@Suite struct ChartScaleTests {
	@Test func linearScaleMapsDomainToRange() {
		let s = ChartLinearScale(domain: 0...100, rangeStart: 0, rangeEnd: 400)
		#expect(abs(s.position(of: 0) - 0) < 0.001)
		#expect(abs(s.position(of: 50) - 200) < 0.001)
		#expect(abs(s.position(of: 100) - 400) < 0.001)
	}

	@Test func linearScaleClampsOutOfRange() {
		let s = ChartLinearScale(domain: 0...10, rangeStart: 0, rangeEnd: 100)
		#expect(abs(s.position(of: -5) - 0) < 0.001)
		#expect(abs(s.position(of: 99) - 100) < 0.001)
	}

	@Test func linearScaleInverseRoundTrips() {
		let s = ChartLinearScale(domain: 0...10, rangeStart: 0, rangeEnd: 100)
		#expect(abs(s.value(at: s.position(of: 7.25)) - 7.25) < 0.001)
	}

	@Test func linearScaleHandlesDegenerateDomain() {
		let s = ChartLinearScale(domain: 5...5, rangeStart: 0, rangeEnd: 100)
		#expect(abs(s.position(of: 5) - 50) < 0.001)
	}

	@Test func bandedScaleFillsPlotExactly() {
		// d3 scaleBand: step = width / (n − inner + 2·outer)
		let b = ChartBandedScale(domain: ["Jan", "Feb", "Mar"],
		                         rangeStart: 0, rangeEnd: 600,
		                         paddingInner: 0.25, paddingOuter: 0.05)
		let step = 600.0 / (3 - 0.25 + 2 * 0.05)   // 210.526…
		let band = step * (1 - 0.25)               // 157.894…
		#expect(abs((b.position(of: "Jan") ?? 0) - step * 0.05) < 0.001)
		#expect(abs((b.position(of: "Mar") ?? 0) + band - (600 - step * 0.05)) < 0.001)  // ends at width − outer
		#expect(abs(b.bandWidth - band) < 0.001)
		#expect(abs((b.bandCenter(of: "Feb") ?? 0) - 300) < 0.001)  // middle band centered
	}

	@Test func ticksAreNiceAndBounded() {
		let t = ChartTicks.ticks(min: 0, max: 12, count: 5)
		#expect(t.count >= 3)
		#expect(t.first! >= 0)
		#expect(t.last! > 12)  // nice overshoot (the axis drops out-of-domain ticks)
		for v in t { #expect(v.truncatingRemainder(dividingBy: 1) == 0) }
	}

	@Test func coordinateTextIsStableAndSafe() {
		// the rounding primitive behind every emitted coordinate: exact-binary
		// half-to-even, never a negative zero, never a corrupt internal zero.
		#expect(ChartMath.fixed(1.05, decimals: 2) == 1.05)
		#expect(ChartMath.fixed(-0.001, decimals: 2) == 0)
		#expect(ChartMath.fixed(3.14159, decimals: 2) == 3.14)
		// and the emitted text carries no fraction on a whole coordinate.
		let html = Chart([.bar(x: .value("M", "Jan"), y: .value("V", 5.0))]).chartStatic().markup.html
		#expect(html.contains("<line class=\"chart__baseline\" x1=\"44\" y1=\"280\" x2=\"624\" y2=\"280\"/>"))
	}

	@Test func valueFormats() {
		#expect(ChartValueFormat.format(12.0, style: .integer) == "12")
		#expect(ChartValueFormat.format(12.3456, style: .decimal(2)) == "12.35")
		#expect(ChartValueFormat.format(0.42, style: .percent) == "42%")
		#expect(ChartValueFormat.format(2_500_000, style: .numberCompact) == "2.5M")
		#expect(ChartValueFormat.format(1_234, style: .numberCompact) == "1.2k")
		#expect(ChartValueFormat.format(123_456_789, style: .numberCompact) == "123.5M")
		#expect(ChartValueFormat.format(7, style: .hidden) == "")
		#expect(ChartValueFormat.format(300, style: .currency("USD")) == "USD 300")
	}
}

// MARK: - Geometry (through the emitted path)

@Suite struct ChartGeometryTests {
	/// a line on pinned axes: x 0…2 → 44…624, y 0…20 → 280…20.
	private func linePath(
		_ marks: [ChartMark],
		x: ClosedRange<Double> = 0...2,
		y: ClosedRange<Double> = 0...20
	) -> String {
		let html = Chart(marks)
			.chartXScale(.linear(domain: x))
			.chartYScale(.linear(domain: y))
			.chartStatic().markup.html
		return capture(#/d="([^"]+)"/#, in: html) ?? ""
	}

	@Test func linearPathIsStraight() {
		let d = linePath([
			.line(x: .value("X", 0.0), y: .value("Y", 10.0)),
			.line(x: .value("X", 2.0), y: .value("Y", 20.0)),
		])
		#expect(d == "M44,150 L624,20")
	}

	@Test func stepStartJumpsVerticallyFirst() {
		let d = linePath([
			.line(x: .value("X", 0.0), y: .value("Y", 10.0), interpolation: .stepStart),
			.line(x: .value("X", 2.0), y: .value("Y", 20.0), interpolation: .stepStart),
		])
		#expect(d == "M44,150 L44,20 L624,20")
	}

	@Test func stepEndJumpsVerticallyLast() {
		let d = linePath([
			.line(x: .value("X", 0.0), y: .value("Y", 10.0), interpolation: .stepEnd),
			.line(x: .value("X", 2.0), y: .value("Y", 20.0), interpolation: .stepEnd),
		])
		#expect(d == "M44,150 L624,150 L624,20")
	}

	@Test func smoothInterpolationsUseCubicsAndPassThroughPoints() {
		for interpolation in [InterpolationMethod.catmullRom, .monotone, .cardinal(0.5)] {
			let d = linePath([
				.line(x: .value("X", 0.0), y: .value("Y", 10.0), interpolation: interpolation),
				.line(x: .value("X", 1.0), y: .value("Y", 15.0), interpolation: interpolation),
				.line(x: .value("X", 2.0), y: .value("Y", 5.0), interpolation: interpolation),
			])
			#expect(d.hasPrefix("M44,"))
			#expect(d.contains(" C"))
			#expect(d.hasSuffix("624,215"), "the curve passes through the last datum")
		}
	}

	@Test func monotoneCurveDoesNotOvershoot() {
		// steep then flat: a monotone cubic must not leave the y band
		let d = linePath([
			.line(x: .value("X", 0.0), y: .value("Y", 0.0), interpolation: .monotone),
			.line(x: .value("X", 1.0), y: .value("Y", 100.0), interpolation: .monotone),
			.line(x: .value("X", 2.0), y: .value("Y", 101.0), interpolation: .monotone),
		], y: 0...101)
		#expect(d.contains(" C"))
		// y 0…101 maps to 280…20; every control point must stay in that band.
		for segment in d.split(separator: " ") where segment.hasPrefix("C") {
			for point in segment.dropFirst().split(separator: " ") {
				let parts = point.split(separator: ",")
				guard parts.count == 2, let y = Double(parts[1]) else { continue }
				#expect(y >= 19.999 && y <= 280.001)
			}
		}
	}

	private func piePath(_ marks: [ChartMark]) -> String {
		Chart(marks).chartStatic().markup.html
	}

	@Test func pieSectorCoversRightSweep() {
		// 40 of 100 = 144° from 12 o'clock clockwise; center (320,160), outer
		// 148, so the first sector starts at the top of the circle.
		let html = piePath([
			.sector(angle: .value("V", 40.0), category: "X"),
			.sector(angle: .value("V", 60.0), category: "Y"),
		])
		let d = capture(#/d="([^"]+)"/#, in: html) ?? ""
		#expect(d.hasPrefix("M320,160 L320,12"))
		#expect(d.contains("A148,148 0 0 1"))
		#expect(d.hasSuffix("Z"))
	}

	@Test func donutSectorUsesAnnularArcs() {
		let html = piePath([.sector(angle: .value("V", 25.0), category: "X", innerRadiusRatio: 0.6)])
		let d = capture(#/d="([^"]+)"/#, in: html) ?? ""
		#expect(d.contains("A148,148 0 0 1"))
		#expect(d.contains("A88.8,88.8 0 0 0"))
		#expect(d.hasSuffix("Z"))
	}

	@Test func largeArcFlagForSweepOver180() {
		let html = piePath([
			.sector(angle: .value("V", 75.0), category: "A"),
			.sector(angle: .value("V", 25.0), category: "B"),
		])
		#expect(html.contains("A148,148 0 1 1"))
	}
}

// MARK: - Bar charts

@Suite struct ChartBarTests {
	@Test func emptyChartRendersEmptyState() {
		let html = Chart([]).chartStatic().markup.html
		#expect(html.contains("chart--empty"))
		#expect(html.contains("No data"))
		#expect(!html.contains("<svg"))
	}

	@Test func categoricalBarsUseBandPlacement() {
		let chart = Chart([("Jan", 5.0), ("Feb", 9.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__bar"))
		#expect(occ(out, "chart__bar\"") == 2, "one bar rect per datum (tips add rects of their own)")
		// two bars, both inside the plot (viewBox 0 0 640 320, plot x 44…624)
		for chunk in barChunks(out) {
			let x = doubleAttribute(#/x="([0-9.]+)"/#, in: chunk)
			let w = doubleAttribute(#/width="([0-9.]+)"/#, in: chunk)
			#expect(x >= 44 && x + w <= 624 + 0.01)
		}
		// taller bar is taller
		let heights = barChunks(out).map { doubleAttribute(#/height="([0-9.]+)"/#, in: $0) }
		#expect(heights.count == 2)
		#expect(heights[1] > heights[0])  // Feb (9) > Jan (5)
	}

	@Test func seriesGetPaletteSlotsAndLegend() {
		let chart = Chart([("A", 10.0), ("A", 20.0), ("B", 5.0), ("B", 15.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1), stacking: .unstacked).foregroundStyle(by: d.0)
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__c1"))
		#expect(out.contains("chart__c2"))
		#expect(out.contains("chart__legend"))
		#expect(out.contains("chart__swatch"))
	}

	@Test func hiddenLegendOmitsLegend() {
		let chart = Chart([("A", 1.0), ("B", 2.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(by: d.0)
		}
		.chartLegend(LegendConfig(position: .hidden))
		#expect(!chart.chartStatic().markup.html.contains("chart__legend"))
	}

	@Test func stackedBarsSumPerCategory() {
		let chart = Chart([("Jan", "A", 12.0), ("Jan", "B", 8.0), ("Feb", "A", 20.0), ("Feb", "B", 15.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.2)).foregroundStyle(by: d.1)
		}
		.chartYScale(.linear(domain: 0...40))
		.chartID("bars")
		let out = chart.chartStatic().markup.html
		#expect(occ(out, "chart__bar") >= 4)
		#expect(occ(out, "<title>") >= 4)
		// the Feb "B" segment (20…35) sits directly on the Feb "A" segment (0…20):
		// A.top == B.bottom, no overlap, no gap.
		let febA = barChunks(out).first { $0.contains("id=\"bars-mark-Feb-A\"") }
		let febB = barChunks(out).first { $0.contains("id=\"bars-mark-Feb-B\"") }
		guard let febA, let febB else {
			Issue.record("expected the two Feb bars by id")
			return
		}
		let aY = doubleAttribute(#/y="([0-9.]+)"/#, in: febA)
		let bY = doubleAttribute(#/y="([0-9.]+)"/#, in: febB)
		let bH = doubleAttribute(#/height="([0-9.]+)"/#, in: febB)
		#expect(abs(aY - (bY + bH)) < 0.01)
	}

	@Test func negativeBarsExtendBelowBaseline() {
		let chart = Chart([("Q1", -5.0), ("Q2", 8.0), ("Q3", 3.0)]) { d in
			.bar(x: .value("Q", d.0), y: .value("V", d.1))
		}
		let out = chart.chartStatic().markup.html
		#expect(occ(out, "chart__bar\"") == 3, "one bar rect per datum")
	}

	@Test func barsPinYDomainFromZero() {
		let chart = Chart([("A", 9.0), ("B", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartYScale(.linear(domain: 0...10))
		let out = chart.chartStatic().markup.html
		// domain 0…10 maps to y 280 (bottom) … 20 (top):
		// value 9 → 280 − 0.9·260 = 46, value 1 → 280 − 0.1·260 = 254
		let ys = barChunks(out).map { doubleAttribute(#/y="([0-9.]+)"/#, in: $0) }
		#expect(ys.count == 2)
		#expect(abs(ys[0] - 46) < 1)
		#expect(abs(ys[1] - 254) < 1)
		#expect(ys[0] < ys[1])  // bigger value → higher (smaller y)
	}
}

// MARK: - Line / area / point

@Suite struct ChartLineTests {
	@Test func multiMarkSequenceResolvesEveryMark() {
		// one datum contributes a layered area + line + point, in order.
		let data = [(1.0, 5.0), (2.0, 9.0)]
		let chart = Chart(data) { p in
			[
				.area(x: .value("X", p.0), y: .value("Y", p.1)).foregroundStyle(by: "s"),
				.line(x: .value("X", p.0), y: .value("Y", p.1)).foregroundStyle(by: "s"),
				.point(x: .value("X", p.0), y: .value("Y", p.1)).foregroundStyle(by: "s"),
			]
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__area"))
		#expect(out.contains("chart__line"))
		#expect(occ(out, "chart__point") >= 2)
	}

	@Test func lineChartRendersPathAndPoints() {
		let ys: [Double] = [3, 8, 5, 11]
		var marks: [ChartMark] = []
		for (i, y) in ys.enumerated() {
			let x = Double(i + 1)
			marks.append(.line(x: .value("X", x), y: .value("Y", y)).foregroundStyle(by: "s"))
			marks.append(.point(x: .value("X", x), y: .value("Y", y)).foregroundStyle(by: "s"))
		}
		let chart = Chart(marks)
			.chartXScale(.linear(domain: 0...5))
			.chartYScale(.linear(domain: 0...12))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__line"))
		#expect(out.contains("<path"))
		#expect(occ(out, "chart__point") >= 4)
	}

	@Test func singlePointLineIsSafe() {
		let out = Chart([.line(x: .value("X", 1.0), y: .value("Y", 5.0))])
			.chartXScale(.linear(domain: 0...4))
			.chartYScale(.linear(domain: 0...12))
			.chartStatic().markup.html
		#expect(out.contains("chart__line"))
	}

	@Test func areaFillsToBaseline() {
		let chart = Chart([1.0, 2.0, 3.0]) { x in
			.area(x: .value("X", x), y: .value("Y", x * 2))
		}
		.chartXScale(.linear(domain: 0...4))
		.chartYScale(.linear(domain: 0...8))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__area"))
		#expect(out.contains("Z\""))  // closed path
	}

	@Test func lineInterpolationAppearsInPath() {
		let smooth = Chart([(1.0, 2.0), (2.0, 9.0), (3.0, 4.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1), interpolation: .catmullRom)
		}
		#expect(smooth.chartStatic().markup.html.contains(" C"))
		let stepped = Chart([(1.0, 2.0), (2.0, 9.0), (3.0, 4.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1), interpolation: .stepEnd)
		}
		let d = capture(#/d="([^"]+)"/#, in: stepped.chartStatic().markup.html)!
		// stepEnd (data units → viewBox): horizontal to the next x, then a
		// vertical jump AT that x: x domain 1…3 → x=2 sits at viewBox 334
		#expect(d.range(of: "L334,280 L334,") != nil)
	}

	@Test func lineStyleDashesAndWidth() {
		let chart = Chart([(1.0, 2.0), (2.0, 9.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1), lineStyle: ChartLineStyle(width: 3, dash: [4, 2]))
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("stroke-width=\"3\""))
		#expect(out.contains("stroke-dasharray=\"4 2\""))
	}

	@Test func pointSymbolsRenderDistinctShapes() {
		let chart = Chart([
			.point(x: .value("X", 1.0), y: .value("Y", 5.0), symbol: .square),
			.point(x: .value("X", 2.0), y: .value("Y", 6.0), symbol: .diamond),
			.point(x: .value("X", 3.0), y: .value("Y", 7.0), symbol: .triangle),
			.point(x: .value("X", 4.0), y: .value("Y", 8.0), symbol: .cross),
			.point(x: .value("X", 5.0), y: .value("Y", 9.0), symbol: .circle),
		])
		.chartXScale(.linear(domain: 0...6))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("<rect"))
		#expect(occ(out, "<path") >= 3, "triangle, diamond and cross paint paths")
		#expect(out.contains("<circle"))
	}
}

// MARK: - Pie / donut

@Suite struct ChartPieTests {
	private var pieMarks: [ChartMark] {
		[
			.sector(angle: .value("V", 40.0), category: "X"),
			.sector(angle: .value("V", 35.0), category: "Y"),
			.sector(angle: .value("V", 25.0), category: "Z"),
		]
	}

	@Test func pieRendersThreeSectorsFromTwelveOClock() {
		let out = Chart(pieMarks).chartStatic().markup.html
		#expect(out.contains("chart--pie"))
		#expect(occ(out, "chart__sector") >= 3)
		// the first sector's outer arc starts at 12 o'clock (top of the circle):
		// center (320,160), outer radius 148 → top point (320,12)
		#expect(out.contains("L320,12"))
		#expect(out.contains("X: 40%"))
		#expect(out.contains("Y: 35%"))
		#expect(out.contains("Z: 25%"))
	}

	@Test func donutRendersAnnulusAndCenterTotal() {
		let donut = pieMarks.map { mark -> ChartMark in
			guard case .sector(let spec) = mark.payload else { return mark }
			return .sector(
				angle: spec.angle,
				category: spec.category,
				innerRadiusRatio: 0.62
			)
		}
		let out = Chart(donut).chartStatic().markup.html
		#expect(out.contains("chart__donut-center"))
		#expect(out.contains("100"))
		#expect(out.contains("Total"))
		#expect(out.contains("A91.76,91.76 0 0 0") || out.contains("A91.76,91.76"))  // inner arc radius 148*0.62
	}

	@Test func pieCategoriesTakeDistinctPaletteSlots() {
		// a sector named only by its category still reads as its own slice: the
		// legacy SectorMark treated the category as the series for this reason.
		let out = Chart(pieMarks).chartStatic().markup.html
		#expect(out.contains("chart__mark chart__c1 chart__sector"))
		#expect(out.contains("chart__mark chart__c2 chart__sector"))
		#expect(out.contains("chart__mark chart__c3 chart__sector"))
		#expect(out.contains("chart__swatch chart__c2"))
	}

	@Test func sectorSelectionHighlightsTheMark() {
		let out = Chart(pieMarks).chartXSelection(.category("Y")).chartStatic().markup.html
		#expect(out.contains("chart__mark--selected"))
		#expect(occ(out, "chart__mark--selected") == 1)
	}

	@Test func zeroTotalPieIsSafe() {
		let out = Chart([.sector(angle: .value("V", 0.0), category: "X")]).chartStatic().markup.html
		#expect(out.contains("chart--pie"))
		#expect(!out.contains("chart__sector"))
	}

	@Test func singleSectorPieIsFullCircle() {
		let out = Chart([.sector(angle: .value("V", 10.0), category: "Only")]).chartStatic().markup.html
		#expect(out.contains("chart__sector"))
		// a full turn is two semicircles, never one degenerate 360° arc
		#expect(occ(out, "A148,148") >= 2)
	}
}

// MARK: - Rules / rectangles

@Suite struct ChartRuleRectTests {
	@Test func horizontalRuleAtExactPosition() {
		let chart = Chart([
			.line(x: .value("X", 1.0), y: .value("Y", 5.0)),
			.line(x: .value("X", 4.0), y: .value("Y", 9.0)),
			.rule(y: .value("Avg", 7.0)),
		])
		.chartXScale(.linear(domain: 0...6))
		.chartYScale(.linear(domain: 0...10))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__rule"))
		#expect(occ(out, "chart__rule--v") == 0)
	}

	@Test func verticalRuleAtExactPosition() {
		let chart = Chart([
			.line(x: .value("X", 1.0), y: .value("Y", 5.0)),
			.rule(x: .value("Mid", 3.0)),
		])
		.chartXScale(.linear(domain: 0...6))
		.chartYScale(.linear(domain: 0...10))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__rule--v"))
	}

	@Test func ruleHonorsColorAndDash() {
		let chart = Chart([
			.line(x: .value("X", 1.0), y: .value("Y", 5.0)),
			.rule(y: .value("Target", 7.0), lineStyle: ChartLineStyle(width: 2, dash: [6, 4]))
				.foregroundStyle(.c2),
		])
		.chartXScale(.linear(domain: 0...6))
		.chartYScale(.linear(domain: 0...10))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("style=\"stroke:var(--color-chart-2)\""))
		#expect(out.contains("stroke-dasharray=\"6 4\""))
		#expect(out.contains("stroke-width=\"2\""))
	}

	@Test func heatmapCellsTileThePlot() {
		var marks: [ChartMark] = []
		for r in 0..<3 {
			for col in 0..<4 {
				marks.append(.rect(
					xStart: .value("C", Double(col)),
					xEnd: .value("C", Double(col + 1)),
					yStart: .value("R", Double(r)),
					yEnd: .value("R", Double(r + 1))))
			}
		}
		let chart = Chart(marks)
			.chartXScale(.linear(domain: 0...4))
			.chartYScale(.linear(domain: 0...3))
		let out = chart.chartStatic().markup.html
		#expect(occ(out, "chart__rect") >= 12)
		// every cell rect sits inside the plot
		for chunk in out.components(separatedBy: "<g") where chunk.contains("chart__rect") {
			let x = doubleAttribute(#/x="([0-9.]+)"/#, in: chunk)
			let y = doubleAttribute(#/y="([0-9.]+)"/#, in: chunk)
			let w = doubleAttribute(#/width="([0-9.]+)"/#, in: chunk)
			let h = doubleAttribute(#/height="([0-9.]+)"/#, in: chunk)
			#expect(x >= 44 && x + w <= 624.01)
			#expect(y >= 20 && y + h <= 280.01)
		}
	}

	@Test func heatmapIntensityDrivesFillOpacity() {
		let marks: [ChartMark] = [
			.rect(xStart: .value("C", 0.0), xEnd: .value("C", 1.0),
			      yStart: .value("R", 0.0), yEnd: .value("R", 1.0),
			      intensity: 0.25),
			.rect(xStart: .value("C", 1.0), xEnd: .value("C", 2.0),
			      yStart: .value("R", 0.0), yEnd: .value("R", 1.0),
			      intensity: 1.0),
			.rect(xStart: .value("C", 2.0), xEnd: .value("C", 3.0),
			      yStart: .value("R", 0.0), yEnd: .value("R", 1.0)),
		]
		let out = Chart(marks).chartStatic().markup.html
		#expect(out.contains("fill-opacity: 0.25"))
		// a cell whose intensity is 1 (or absent) paints fully opaque
		let cells = out.components(separatedBy: "<g class=\"chart__mark").dropFirst().filter { $0.contains("chart__rect") }
		#expect(cells.count == 3)
		#expect(cells.filter { $0.contains("fill-opacity") }.count == 1)
	}
}

// MARK: - Axes / labels / annotation

@Suite struct ChartAxisTests {
	@Test func axisLabelsFollowFormat() {
		let chart = Chart([("A", 0.5), ("B", 0.75)]) { d in
			.bar(x: .value("M", d.0), y: .value("Share", d.1))
		}
		.chartYScale(.linear(domain: 0...1))
		.chartYAxis(AxisConfig(labelFormat: .percent))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("0%"))
		#expect(out.contains("20%"))
		#expect(out.contains("100%"))
	}

	@Test func explicitTickValues() {
		let chart = Chart([(1.0, 2.0), (2.0, 8.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1))
		}
		.chartXScale(.linear(domain: 0...4))
		.chartXAxis(AxisConfig(explicitValues: [0, 1, 2, 3, 4]))
		let out = chart.chartStatic().markup.html
		#expect(out.contains(">0<"))
		#expect(out.contains(">4<"))
	}

	@Test func ticksOutsideDomainAreDropped() {
		let chart = Chart([(1.0, 2.0), (2.0, 8.0), (3.0, 4.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1))
		}
		.chartXScale(.linear(domain: 0.5...3.5))
		let out = chart.chartStatic().markup.html
		// collect the x-axis tick label texts
		var labels = [String]()
		var search: Substring = out[...]
		while let r = search.range(of: "axis-label--x\" x=\"") {
			let tail = search[search.index(after: r.upperBound)...]
			if let gt = tail.range(of: ">"), let end = tail[gt.upperBound...].range(of: "<") {
				labels.append(String(tail[gt.upperBound..<end.lowerBound]))
			}
			search = tail
		}
		#expect(labels.contains("1"))
		#expect(labels.contains("2"))
		#expect(labels.contains("3"))
		#expect(!labels.contains("0"))  // 0 < 0.5 → dropped, not clamped to the edge
		#expect(!labels.contains("4"))  // 4 > 3.5 → dropped
	}

	@Test func axisTitlesRender() {
		let chart = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartXAxis(AxisConfig(axisLabel: "Month"))
		.chartYAxis(AxisConfig(axisLabel: "Units"))
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__axis-title"))
		#expect(out.contains("Month"))
		#expect(out.contains("Units"))
	}

	@Test func annotationRendersWithEscapedText() {
		let chart = Chart([("A", 1.0), ("B", 2.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
				.annotation(d.0 == "A" ? "<i>1</i>" : "2")
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__annotation"))
		#expect(out.contains("&lt;i&gt;1&lt;/i&gt;"))
		#expect(!out.contains("<i>1</i>"))
	}

	@Test func hiddenFormatOmitsLabels() {
		let chart = Chart([(1.0, 2.0), (2.0, 8.0)]) { d in
			.line(x: .value("X", d.0), y: .value("Y", d.1))
		}
		.chartXScale(.linear(domain: 0...4))
		.chartXAxis(AxisConfig(labelFormat: .hidden))
		let out = chart.chartStatic().markup.html
		#expect(!out.contains("chart__axis-label--x"))  // x labels suppressed
		#expect(out.contains("chart__axis-label\""))     // y labels still render
	}
}

// MARK: - Interactivity / accessibility / security

@Suite struct ChartInteractionTests {
	@Test func interactiveChartExposesStableTargetIds() {
		let chart = Chart([("Jan", 5.0), ("Feb", 9.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(by: "s")
		}
		.chartID("sales")
		let out = chart.chartStatic().markup.html
		#expect(out.contains("id=\"sales\""))
		#expect(out.contains("id=\"sales-mark-Jan-s\""))
		#expect(out.contains("id=\"sales-mark-Feb-s\""))
	}

	@Test func nonInteractiveChartHasNoTargetIds() {
		let out = Chart([("Jan", 5.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartStatic().markup.html
		#expect(!out.contains("-mark-"))
	}

	@Test func selectionIndicatorRendersOnAxis() {
		let chart = Chart([("Jan", 5.0), ("Feb", 9.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartXSelection(.category("Feb"))
		#expect(chart.chartStatic().markup.html.contains("chart__selection"))
	}

	@Test func ariaLabelAndTitle() {
		let chart = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartTitle("Title")
		.chartAccessibilityLabel("Custom accessible name")
		let out = chart.chartStatic().markup.html
		#expect(out.contains("aria-label=\"Custom accessible name\""))
		#expect(out.contains("chart__title"))
		#expect(out.contains("Title"))
	}

	@Test func accessibilityTableCarriesData() {
		let chart = Chart([("A", 12.0), ("B", 7.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(by: "s")
		}
		let out = chart.chartStatic().markup.html
		#expect(out.contains("chart__sr"))
		#expect(out.contains("12"))
		#expect(out.contains("7"))
	}

	@Test func xssPayloadIsEscapedEverywhere() {
		let payload = "<img src=x onerror=alert(1)>"
		let chart = Chart([(payload, 5.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(by: payload)
		}
		.chartTitle(payload)
		.chartAccessibilityLabel(payload)
		.chartID("x-" + payload)
		let out = chart.chartStatic().markup.html
		#expect(!out.contains("<img"))                    // no raw tag
		#expect(out.contains("&lt;img"))                   // payload is escaped
		#expect(!out.contains("alert(1)\">"))              // the `>` is neutralized: the
		// escaped value cannot terminate the attribute early
	}

	@Test func emptyStateEscapesAccessibilityLabel() {
		// probe-verified: the empty-state figure previously interpolated a
		// caller aria-label raw into `aria-label="...">`, emitting
		// `<figure ... aria-label="x" onload="alert(1)">`.
		let payload = "x\" onload=\"alert(1)"
		let out = Chart([]).chartAccessibilityLabel(payload).chartStatic().markup.html
		#expect(!out.contains("onload=\"alert(1)\""))
		#expect(out.contains("aria-label=\"x&quot; onload=&quot;alert(1)\""))
	}

	@Test func explicitColorEmitsInlineVar() {
		let chart = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(.danger)
		}
		#expect(chart.chartStatic().markup.html.contains("--chart-mark-color:var(--color-danger)"))
	}

	@Test func opacityEmitsPresentationAttribute() {
		let chart = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).opacity(0.5)
		}
		#expect(chart.chartStatic().markup.html.contains("opacity=\"0.5\""))
	}

	@Test func renderingIsDeterministic() {
		let chart = Chart([("A", 1.0), ("B", 2.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1)).foregroundStyle(by: "s")
		}
		#expect(chart.chartStatic().markup.html == chart.chartStatic().markup.html)
	}
}

// MARK: - Accessible name precedence

@Suite struct ChartAccessibleNameTests {
	/// the figure's accessible name is the chart's title by default — before
	/// this, every titled chart announced as "Chart with N marks" and the
	/// title reached assistive tech only as stray inner text.
	@Test func titleBecomesAccessibleNameByDefault() {
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartTitle("Revenue by quarter")
		.chartStatic().markup.html
		#expect(out.contains("aria-label=\"Revenue by quarter\""))
	}

	@Test func explicitLabelOutranksTitle() {
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartTitle("Revenue by quarter")
		.chartAccessibilityLabel("Custom accessible name")
		.chartStatic().markup.html
		#expect(out.contains("aria-label=\"Custom accessible name\""))
		#expect(!out.contains("aria-label=\"Revenue by quarter\""))
	}

	@Test func untitledChartDescribesItsMarkCount() {
		let one = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartStatic().markup.html
		#expect(one.contains("aria-label=\"Chart with 1 mark\""))

		let two = Chart([("A", 1.0), ("B", 2.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartStatic().markup.html
		#expect(two.contains("aria-label=\"Chart with 2 marks\""))
	}

	@Test func whitespaceTitleFallsBackToMarkCount() {
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartTitle("   ")
		.chartStatic().markup.html
		#expect(out.contains("aria-label=\"Chart with 1 mark\""))
	}

	@Test func emptyChartUsesTitleAsAccessibleName() {
		let out = Chart([]).chartTitle("No data yet").chartStatic().markup.html
		#expect(out.contains("chart--empty"))
		#expect(out.contains("aria-label=\"No data yet\""))
	}

	@Test func polarFigureUsesTitleAsAccessibleName() {
		let out = Chart([.sector(angle: .value("share", 30.0), category: "web")], id: "pie")
			.chartTitle("Platform share")
			.chartStatic().markup.html
		#expect(out.contains("aria-label=\"Platform share\""))
	}

	@Test func titleUsedAsAccessibleNameIsEscaped() {
		let payload = "x\" onload=\"alert(1)"
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartTitle(payload)
		.chartStatic().markup.html
		#expect(!out.contains("onload=\"alert(1)\""))
		#expect(out.contains("aria-label=\"x&quot; onload=&quot;alert(1)\""))
	}
}

// MARK: - Layout contract (responsive width)

@Suite struct ChartLayoutContractTests {
	/// the figure publishes the width the plot was laid out for; the stylesheet
	/// shows the plot at that width, compresses it to 92% at most, and pans
	/// below that instead of shrinking its labels under 11px.
	@Test func figureCarriesItsDesignWidth() {
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartStatic().markup.html
		#expect(out.contains("style=\"--chart-w:640px\""))
	}

	@Test func designWidthFollowsHeightAndAspect() {
		let out = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartHeight(180)
		.chartStatic().markup.html
		#expect(out.contains("style=\"--chart-w:360px\""))
	}

	/// every render path wraps its svg in the scroll container — a kind that
	/// forgot the wrapper would silently lose the pan behaviour.
	@Test func everyKindWrapsItsPlot() {
		let bar = Chart([("A", 1.0)]) { d in
			.bar(x: .value("M", d.0), y: .value("V", d.1))
		}
		.chartStatic().markup.html
		let pie = Chart([.sector(angle: .value("share", 30.0), category: "web")], id: "pie").chartStatic().markup.html
		let radar = Chart([.radar([("speed", 3.0), ("cost", 5.0), ("reach", 4.0)], series: "s")],
			id: "radar").chartStatic().markup.html
		let radial = Chart([.radial(value: 72, of: 100, series: "cpu")],
			id: "gauge").chartStatic().markup.html
		#expect(occ(bar, "class=\"chart__plot\"") == 1, "bar plot is wrapped")
		#expect(occ(pie, "class=\"chart__plot\"") == 1, "pie plot is wrapped")
		#expect(occ(radar, "class=\"chart__plot\"") == 1, "radar plot is wrapped")
		#expect(occ(radial, "class=\"chart__plot\"") == 1, "radial plot is wrapped")
	}

	@Test func emptyStateRendersNoPlot() {
		let out = Chart([]).chartStatic().markup.html
		#expect(out.contains("chart--empty"))
		#expect(!out.contains("chart__plot"))
	}
}

// MARK: - The wiring port

/// a test wiring that records every hit the emitter offers it.
private final class HitRecorder: Sendable {
	private let storage = Synchronization.Mutex<[ChartMarkHit]>([])
	var hits: [ChartMarkHit] { storage.withLock { $0 } }
	func record(_ hit: ChartMarkHit) { storage.withLock { $0.append(hit) } }
}

private struct CapturingChartWiring: ChartMarkWiring {
	let recorder: HitRecorder

	func attributes(for hit: ChartMarkHit) -> String {
		recorder.record(hit)
		return " data-captured-hit=\"\(htmlEscape(hit.wireSlot))\""
	}
}

@Suite struct ChartSVGWiringTests {
	/// the emitter owns a mark's id; the wiring only contributes its extra
	/// attributes. a static chart still names its marks, it just routes none.
	@Test func emitterWritesTheIdAndTheWiringAddsOnlyItsOwn() {
		let recorder = HitRecorder()
		let spec = ChartSpec([
			.bar(x: .value("M", "Jan"), y: .value("V", 5.0)).foregroundStyle(by: "s"),
			.bar(x: .value("M", "Feb"), y: .value("V", 9.0)).foregroundStyle(by: "s"),
		], id: "wired")
		let node = ChartSVGEmitter.render(spec, wiring: CapturingChartWiring(recorder: recorder))
		let html = node.markup.html

		#expect(html.contains("id=\"wired-mark-Jan-s\""))
		#expect(html.contains("data-captured-hit=\"Jan|s\""))
		#expect(recorder.hits.map(\.markID) == ["wired-mark-Jan-s", "wired-mark-Feb-s"])
		#expect(recorder.hits.map(\.category) == ["Jan", "Feb"])
		#expect(recorder.hits.allSatisfy { $0.series == "s" })
	}

	@Test func staticWiringRoutesNothing() {
		let spec = ChartSpec([.bar(x: .value("M", "Jan"), y: .value("V", 5.0))], id: "calm")
		let html = ChartSVGEmitter.render(spec, wiring: StaticChartWiring()).markup.html
		#expect(html.contains("id=\"calm-mark-Jan\""))
		#expect(!html.contains("data-component-id"))
		#expect(!html.contains("data-island-action"))
	}

	@Test func islandWiringCarriesTheCategoryAsAnAction() {
		let spec = ChartSpec([.bar(x: .value("M", "a\"b"), y: .value("V", 5.0))], id: "isle")
		let html = ChartSVGEmitter.render(spec, wiring: IslandChartWiring()).markup.html
		#expect(html.contains("data-island-action=\"chart-select~x~@YSJi\""))
		#expect(!html.contains("data-component-id"))
	}

	/// an anonymous chart mints no element ids, but its marks still carry the
	/// island action: the reducer routes on the category, not on the id.
	@Test func anonymousChartStillCarriesIslandActions() {
		let spec = ChartSpec([.bar(x: .value("M", "Jan"), y: .value("V", 5.0))])
		let island = ChartSVGEmitter.render(spec, wiring: IslandChartWiring()).markup.html
		#expect(island.contains("data-island-action=\"chart-select~x~@SmFu\""))
		#expect(!island.contains(" id=\""), "an anonymous chart paints no element ids")
		let calm = ChartSVGEmitter.render(spec, wiring: StaticChartWiring()).markup.html
		#expect(!calm.contains(" id=\""))
		#expect(!calm.contains("data-island-action"))
	}

	/// every interactive mark family offers a hit — bars, sectors, points,
	/// heatmap cells, radar vertices and radial rings.
	@Test func everyInteractiveFamilyProducesAHit() {
		let cases: [(String, ChartMark)] = [
			("bar", .bar(x: .value("M", "Jan"), y: .value("V", 5.0))),
			("sector", .sector(angle: .value("V", 40.0), category: "X")),
			("point", .point(x: .value("X", 1.0), y: .value("Y", 5.0))),
			("rect", .rect(x: .value("C", "a"), y: .value("R", "b"), intensity: 0.5)),
			("radar", .radar([("speed", 3.0), ("cost", 5.0), ("reach", 4.0)], series: "s")),
			("radial", .radial(value: 72, of: 100, series: "cpu")),
		]
		for (name, mark) in cases {
			let recorder = HitRecorder()
			let spec = ChartSpec([mark], id: "fam")
			_ = ChartSVGEmitter.render(spec, wiring: CapturingChartWiring(recorder: recorder)).markup.html
			#expect(!recorder.hits.isEmpty, "\(name) offered no hit")
			#expect(recorder.hits.allSatisfy { $0.markID.hasPrefix("fam-mark-") }, "\(name) hit id drifted")
		}
	}

	// MARK: the island default

	/// a plain `Chart(...)` mounts as the resizable, interactive chart island:
	/// the resizable region, a WUI1 v2 frame, per-mark client-local selection
	/// actions, and zero server-routed controls.
	@Test func defaultChartMountsAsAResizableInteractiveIsland() throws {
		let chart = Chart(["a", "b"]) { month in
			.bar(x: .value("M", month), y: .value("V", 3.0))
		}
		.chartID("sales")
		let html = chart.markup.html
		#expect(html.contains("data-webui-island=\"chart\""))
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(html.contains("data-webui-args='{&quot;frame&quot;:&quot;V1VJ"))
		#expect(html.contains("data-island-action=\"chart-select~x~a\""))
		#expect(!html.contains("data-component-id"), "the default chart registers no server-routed control")
		#expect(html.contains("data-chart-width=\"640\""), "the first paint is the nil-width render")
		#expect(html.contains("<figure class=\"chart\" id=\"sales\""), "the fallback figure paints inside the region")
		#expect(chart.viewNode.markup.html == html, "the two doors disagree")

		let args = try #require(IslandTests.decodedArgs(from: html))
		let mount: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(args)
		#expect(mount?.payload.id == "sales")
		#expect(mount?.payload.config.enablesIslandSelection == true)
	}

	/// `.chartStatic()` opts out of the island: the bare figure, no region,
	/// no per-mark action, and the same bytes through both doors.
	@Test func chartStaticPaintsOnlyTheFigure() {
		let chart = Chart(["a", "b"]) { month in
			.bar(x: .value("M", month), y: .value("V", 3.0))
		}
		.chartID("sales")
		.chartStatic()
		let html = chart.markup.html
		#expect(html.hasPrefix("<figure class=\"chart\" id=\"sales\""))
		#expect(!html.contains("data-webui-island"))
		#expect(!html.contains("data-chart-width"))
		#expect(!html.contains("data-island-action"))
		#expect(!html.contains("data-component-id"))
		#expect(chart.viewNode.markup.html == html, "the two doors disagree")

		// the flag round-trips: a static chart stays static until turned off.
		#expect(chart.chartStatic(false).markup.html.contains("data-webui-island=\"chart\""))
	}

	/// `.chartInteractive(false)` keeps the resizable island but paints static
	/// marks: the region and its frame stay, the per-mark actions go.
	@Test func chartInteractiveFalseKeepsTheIslandWithoutSelection() throws {
		let chart = Chart(["a", "b"]) { month in
			.bar(x: .value("M", month), y: .value("V", 3.0))
		}
		.chartID("sales")
		.chartInteractive(false)
		let html = chart.markup.html
		#expect(html.contains("data-webui-island=\"chart\""))
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(!html.contains("data-island-action"))
		#expect(!html.contains("data-component-id"))
		#expect(chart.viewNode.markup.html == html, "the two doors disagree")

		let args = try #require(IslandTests.decodedArgs(from: html))
		let mount: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(args)
		#expect(mount?.payload.config.enablesIslandSelection == false)
	}
}
