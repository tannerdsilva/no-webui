import Testing
import WebUIChartSpec

// what happens to a declaration whose marks belong to more than one family.
//
// `ChartSpec.resolve` paints a chart as ONE family — the single-family
// precedence is `radar > radial > sector > cartesian` — and every mark of a
// lower-precedence family is excluded from the geometry rather than painted
// out of place. the exclusion is observable, not silent: the resolved chart
// counts the excluded marks in ``ResolvedChart/droppedMarkCount`` and names
// the families they came from in ``ResolvedChart/droppedFamilies``.
//
// every assertion below reads the diagnostic off a resolved chart, so the
// contract is the layout solver's, not the emitter's.

@Suite("ChartFamilySafetyTests")
struct ChartFamilySafetyTests {
	/// one cartesian mark (a bar).
	private static let bar = ChartMark.bar(x: .value("M", "jan"), y: .value("V", 5.0))
	/// one more cartesian mark, of a different payload kind.
	private static let line = ChartMark.line(x: .value("X", 1.0), y: .value("Y", 3.0))
	/// one polar mark.
	private static let sector = ChartMark.sector(angle: .value("Share", 40.0), category: "alpha")
	/// one radial mark.
	private static let radial = ChartMark.radial(value: 72, of: 100, series: "cpu")
	/// one radar mark with the three spokes the layout requires.
	private static let radar = ChartMark.radar(
		[("speed", 8.0), ("cost", 4.0), ("reach", 6.0)],
		series: "probe"
	)

	// MARK: single-family declarations drop nothing

	@Test("a single-family declaration drops nothing")
	func singleFamilyDropsNothing() {
		let cartesian = ChartSpec([Self.bar, Self.line], id: "c").resolve()
		#expect(cartesian.family == .cartesian)
		#expect(cartesian.droppedMarkCount == 0)
		#expect(cartesian.droppedFamilies.isEmpty)

		let polar = ChartSpec([Self.sector, Self.sector], id: "p").resolve()
		#expect(polar.family == .polar)
		#expect(polar.droppedMarkCount == 0)
		#expect(polar.droppedFamilies.isEmpty)

		let radial = ChartSpec([Self.radial], id: "r").resolve()
		#expect(radial.family == .radial)
		#expect(radial.droppedMarkCount == 0)
		#expect(radial.droppedFamilies.isEmpty)

		let radar = ChartSpec([Self.radar], id: "ra").resolve()
		#expect(radar.family == .radar)
		#expect(radar.droppedMarkCount == 0)
		#expect(radar.droppedFamilies.isEmpty)
	}

	@Test("an empty declaration drops nothing")
	func emptyDeclarationDropsNothing() {
		let empty = ChartSpec([], id: "e").resolve()
		#expect(empty.family == .empty)
		#expect(empty.isEmpty)
		#expect(empty.droppedMarkCount == 0)
		#expect(empty.droppedFamilies.isEmpty)
	}

	@Test("the memberwise init defaults the dropped diagnostic to nothing")
	func initDefaults() {
		let chart = ResolvedChart(metrics: ChartMetrics(
			width: 200,
			height: 100,
			plotLeft: 0,
			plotTop: 0,
			plotRight: 200,
			plotBottom: 100
		))
		#expect(chart.droppedMarkCount == 0)
		#expect(chart.droppedFamilies.isEmpty)
	}

	// MARK: the precedence

	/// the one-family precedence asserted as a ladder: each family a
	/// declaration adds outranks every family below it, so the highest rung
	/// present is the family that paints.
	@Test("single-family precedence is radar > radial > sector > cartesian")
	func precedence() {
		#expect(ChartSpec([Self.bar], id: "1").resolve().family == .cartesian)
		#expect(ChartSpec([Self.bar, Self.sector], id: "2").resolve().family == .polar)
		#expect(ChartSpec([Self.bar, Self.sector, Self.radial], id: "3").resolve().family == .radial)
		#expect(ChartSpec([Self.bar, Self.sector, Self.radial, Self.radar], id: "4").resolve().family == .radar)
	}

	// MARK: mixed declarations count what they drop

	/// `bar + sector`: the sector mark makes the chart polar and the bar is
	/// excluded — one cartesian mark dropped.
	@Test("a bar beside a sector is counted as dropped; polar wins over cartesian")
	func barAndSector() {
		let chart = ChartSpec([Self.bar, Self.sector], id: "mixed").resolve()
		#expect(chart.family == .polar)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.cartesian])
		// the dropped bar is excluded from the geometry, not painted beside
		// the sectors.
		#expect(chart.marks.contains { $0.style.cssClasses.contains("chart__sector") })
		#expect(!chart.marks.contains { $0.style.cssClasses.contains("chart__bar") })
	}

	/// `sector + radar`: the radar mark makes the chart a radar plot and the
	/// sector is excluded — one polar mark dropped.
	@Test("a sector beside a radar mark is counted as dropped; radar wins over sector")
	func sectorAndRadar() {
		let chart = ChartSpec([Self.sector, Self.radar], id: "mixed").resolve()
		#expect(chart.family == .radar)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.polar])
		#expect(chart.marks.contains { $0.style.cssClasses.contains("chart__radar") })
		#expect(!chart.marks.contains { $0.style.cssClasses.contains("chart__sector") })
	}

	/// `sector + radial`: the radial gauge wins and the sector is dropped.
	@Test("a sector beside a radial mark is counted as dropped; radial wins over sector")
	func sectorAndRadial() {
		let chart = ChartSpec([Self.sector, Self.radial], id: "mixed").resolve()
		#expect(chart.family == .radial)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.polar])
	}

	/// `bar + radial`: a cartesian mark beside a radial gauge is dropped.
	@Test("a bar beside a radial mark is counted as dropped; radial wins over cartesian")
	func barAndRadial() {
		let chart = ChartSpec([Self.bar, Self.radial], id: "mixed").resolve()
		#expect(chart.family == .radial)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.cartesian])
	}

	/// every other family beside radar is excluded, and the families are
	/// named once each in declaration order.
	@Test("a four-family declaration drops the three lower families")
	func fourFamilies() {
		let chart = ChartSpec([Self.bar, Self.sector, Self.radial, Self.radar], id: "all").resolve()
		#expect(chart.family == .radar)
		#expect(chart.droppedMarkCount == 3)
		#expect(chart.droppedFamilies == [.cartesian, .polar, .radial])
	}

	/// the count is per mark, not per dropped family: two excluded cartesian
	/// marks drop two marks while the family is named once.
	@Test("droppedMarkCount counts marks; droppedFamilies names each family once")
	func marksVersusFamilies() {
		let chart = ChartSpec([Self.bar, Self.line, Self.sector, Self.sector], id: "two").resolve()
		#expect(chart.family == .polar)
		#expect(chart.droppedMarkCount == 2)
		#expect(chart.droppedFamilies == [.cartesian])
	}

	/// one mark is one unit whatever its payload carries: a radar mark with
	/// six spoke values is one dropped mark, not six.
	@Test("a multi-value mark counts once")
	func markUnit() {
		let sixSpoke = ChartMark.radar(
			[("a", 1.0), ("b", 2.0), ("c", 3.0), ("d", 4.0), ("e", 5.0), ("f", 6.0)],
			series: "wide"
		)
		let chart = ChartSpec([Self.bar, sixSpoke], id: "unit").resolve()
		#expect(chart.family == .radar)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.cartesian])
	}

	/// the drop diagnostic survives the winning family's empty fallback: a
	/// radar mark with too few spokes paints the radar empty state, and the
	/// excluded cartesian mark is still counted.
	@Test("the dropped diagnostic survives the winning family's empty state")
	func emptyWinningFamilyStillCounts() {
		let shortRadar = ChartMark.radar([("speed", 8.0), ("cost", 4.0)], series: "short")
		let chart = ChartSpec([Self.bar, shortRadar], id: "short").resolve()
		#expect(chart.family == .radar)
		#expect(chart.isEmpty)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.cartesian])
	}

	/// a chart with no id reports the same diagnostic: the count is geometry,
	/// not identity.
	@Test("an anonymous mixed declaration reports the same drop")
	func anonymousChart() {
		let chart = ChartSpec([Self.sector, Self.radar]).resolve()
		#expect(chart.family == .radar)
		#expect(chart.droppedMarkCount == 1)
		#expect(chart.droppedFamilies == [.polar])
	}
}
