import Testing
import WebUI
import WebUIChartSpec
@testable import WebUIChart

// radar, radial, css-only tips, area gradients, negative values.
//
// the assertions read the emitted markup through swift regexes (the same
// `capture`/`allCaptures` helpers `ChartTests` defines): a chart's public
// contract is its html, so the tests exercise the facade rather than the
// layout internals — those have their own suite (`ChartLayoutTests`).

@Suite struct ChartRadialMarkTests {

	// MARK: t5  negative values

	@Test func negativeValuesRenderSymmetricBarsAroundZero() {
		let marks: [ChartMark] = [
			.bar(x: .value("month", "up"), y: .value("change", 30.0)),
			.bar(x: .value("month", "down"), y: .value("change", -30.0)),
		]
		let html = Chart(marks, id: "neg").markup.html
		let heights = allCaptures(#/chart__bar"[^>]*height="([0-9.]+)"/#, in: html).compactMap(Double.init)
		#expect(heights.count == 2, "expected one bar per datum, got \(heights)")
		if heights.count == 2 {
			#expect(abs(heights[0] - heights[1]) < 0.75,
				"bars of +30 and -30 must be the same height around zero: \(heights)")
		}
		let negativeTicks = allCaptures(#/>(-[0-9]+(?:\.[0-9]+)?)</#, in: html)
		#expect(!negativeTicks.isEmpty, "a negative datum must put a negative tick on the y axis")
	}

	@Test func negativeValuesStayBelowAProportionalPositiveBar() {
		let marks: [ChartMark] = [
			.bar(x: .value("m", "a"), y: .value("v", 10.0)),
			.bar(x: .value("m", "b"), y: .value("v", -40.0)),
		]
		let html = Chart(marks, id: "neg2").markup.html
		let heights = allCaptures(#/chart__bar"[^>]*height="([0-9.]+)"/#, in: html).compactMap(Double.init)
		#expect(heights.count == 2)
		if heights.count == 2 {
			#expect(heights[1] > heights[0], "the larger magnitude must be the taller bar: \(heights)")
		}
	}

	// MARK: t1  radar

	@Test func radarRendersRingsSpokesAndOnePolygonPerSeries() {
		let marks: [ChartMark] = [
			.radar([("speed", 8), ("reliability", 6), ("cost", 4), ("support", 7)], series: "eu"),
			.radar([("speed", 5), ("reliability", 9), ("cost", 7), ("support", 3)], series: "us"),
		]
		let html = Chart(marks, id: "radar").markup.html
		#expect(html.contains("figure class=\"chart chart--radar\""))
		#expect(occ(html, "chart__mark chart__c1 chart__radar\"") == 1, "one polygon for the first series")
		#expect(occ(html, "chart__mark chart__c2 chart__radar\"") == 1, "one polygon for the second series")
		#expect(occ(html, "chart__grid-ring") == 4, "four grid rings")
		#expect(occ(html, "chart__grid-line") == 4, "one spoke per axis")
		#expect(occ(html, "chart__radar-vertex") == 8, "a vertex per series per axis")
		for axis in ["speed", "reliability", "cost", "support"] {
			#expect(html.contains(">\(axis)<"), "axis label \(axis) must be present")
		}
		#expect(!html.contains("<script"), "no script in chart output")
	}

	@Test func radarNeedsThreeAxes() {
		let html = Chart([.radar([("a", 1), ("b", 2)], series: "s")], id: "thin").markup.html
		#expect(html.contains("chart--radar"))
		#expect(!html.contains("chart__radar\""), "a two-axis radar draws no polygon")
	}

	// MARK: t2  radial

	@Test func radialRendersAStrokedArcRingWithCenterValue() {
		let html = Chart([.radial(value: 72, of: 100, series: "cpu")], id: "gauge").markup.html
		#expect(html.contains("figure class=\"chart chart--radial\""))
		#expect(occ(html, "chart__radial-track") == 1, "one track per ring")
		#expect(occ(html, "chart__mark chart__c1 chart__radial\"") == 1, "one value arc")
		// the arc is a stroked ring, never a filled wedge
		#expect(html.contains("fill=\"none\""))
		#expect(html.contains("stroke-width=\"14\""))
		#expect(html.contains("stroke-linecap=\"round\""))
		#expect(!html.contains("chart__sector"))
		#expect(html.contains(">72%<"), "the center label is the percentage")
	}

	@Test func radialClampsOverAndUnderOneHundredPercent() {
		let over = Chart([.radial(value: 250, of: 100)], id: "over").markup.html
		let under = Chart([.radial(value: -5, of: 100)], id: "under").markup.html
		#expect(over.contains(">100%<"), "a value over the total clamps to a full ring")
		#expect(under.contains(">0%<"), "a negative value clamps to an empty ring")
	}

	// MARK: t4  area gradients

	@Test func areaGradientEmitsScopedDefsAndIsReferenced() {
		let gradient = ChartGradient(colors: [.c2, .border])
		let mark = ChartMark.area(x: .value("x", 1.0), y: .value("y", 10.0), gradient: gradient)
		let html = Chart([mark], id: "area-a").markup.html
		#expect(html.contains("<defs><linearGradient id=\"chart-grad-"))
		#expect(html.contains("fill:url(#chart-grad-"), "the area path references its gradient")
		#expect(html.contains("stop-color:var(--color-chart-2)"))
		let defsCount = occ(html, "<linearGradient")
		#expect(defsCount == 1)
	}

	@Test func gradientIdsDoNotCollideAcrossCharts() {
		func rendered(_ color: ChartColor, id: String) -> String {
			Chart([ChartMark.area(x: .value("x", 1.0), y: .value("y", 10.0),
			                     gradient: ChartGradient(colors: [color, .border]))], id: id).markup.html
		}
		let a = rendered(.c2, id: "one")
		let b = rendered(.c4, id: "two")
		let idA = allCaptures(#/fill:url\(#(chart-grad-[0-9a-f]+)\)"/#, in: a).first
		let idB = allCaptures(#/fill:url\(#(chart-grad-[0-9a-f]+)\)"/#, in: b).first
		#expect(idA != nil)
		#expect(idB != nil)
		#expect(idA != idB, "two charts with different gradients must not share an id: \(idA ?? "-") vs \(idB ?? "-")")
	}

	@Test func gradientIdsAreDeterministicAcrossRenders() {
		func rendered() -> String {
			Chart([ChartMark.area(x: .value("x", 1.0), y: .value("y", 10.0),
			                     gradient: .fade(.c3))], id: "same").markup.html
		}
		#expect(rendered() == rendered(), "render must be byte-identical for the same input")
	}

	@Test func flatAreaIsUnchangedWithoutAGradient() {
		let html = Chart([ChartMark.area(x: .value("x", 1.0), y: .value("y", 10.0))], id: "flat").markup.html
		#expect(html.contains("class=\"chart__mark chart__c1 chart__area\""), "the default flat fill is preserved")
		#expect(!html.contains("<defs>"), "no defs without a gradient")
		#expect(html.contains("fill-opacity") == false)
	}

	@Test func typedGradientStopsCannotCarryCssOrMarkup() {
		// a gradient stop is a `ChartColor`, so a css expression or a tag cannot
		// be constructed into one at all — the legacy string door is gone.
		let html = Chart([ChartMark.area(x: .value("x", 1.0), y: .value("y", 10.0),
		                                gradient: ChartGradient(colors: [.danger, .border]))],
		                 id: "inject").markup.html
		#expect(!html.contains("<script"), "a stop color cannot inject markup")
		let stops = allCaptures(#/style="stop-color:([^"]*)"/#, in: html)
		#expect(!stops.isEmpty)
		for stop in stops {
			#expect(!stop.contains(";") && !stop.contains("<"), "a style value must not carry css or markup: \(stop)")
		}
	}

	// MARK: t3  css-only tips

	@Test func barsCarryAnAdjacentHoverTip() {
		let marks: [ChartMark] = [
			.bar(x: .value("m", "a"), y: .value("v", 5.0)),
			.bar(x: .value("m", "b"), y: .value("v", 8.0)),
		]
		let html = Chart(marks, id: "tips").markup.html
		#expect(occ(html, "class=\"chart__tip\"") == 2, "one tip per bar")
		// the css contract is *adjacency*: the tip is the mark's next sibling, so
		// the pair renders as `.../><g class="chart__tip"`. instead of a regex
		// over the whole document, count that exact junction.
		let junctions = occ(html, "/><g class=\"chart__tip\"")
		#expect(junctions == 2, "every tip must be its mark's adjacent sibling (found \(junctions))")
		#expect(occ(html, "aria-hidden=\"true\"") >= 2, "tips are decorative for screen readers")
	}

	@Test func tipTextIsEscapedAndNoScriptLeaks() {
		let mark = ChartMark.bar(x: .value("m", "a"), y: .value("v", 5.0))
			.tooltip("<b>bold</b> & \"quoted\"")
		let html = Chart([mark], id: "tiptext").markup.html
		#expect(html.contains("&lt;b&gt;"), "markup in a tip is escaped")
		#expect(!html.contains("<b>bold</b>"))
		#expect(!html.contains("<script"))
	}

	@Test func pointsAndSectorsCarryTipsToo() {
		let points = Chart([.point(x: .value("x", 1.0), y: .value("y", 3.0))], id: "pts").markup.html
		#expect(occ(points, "class=\"chart__tip\"") == 1, "a point gets a tip")
		let sectors = Chart([.sector(angle: .value("share", 30.0), category: "web", innerRadiusRatio: 0.0)],
			id: "pie").markup.html
		#expect(occ(sectors, "class=\"chart__tip\"") == 1, "a sector gets a tip")
	}
}
