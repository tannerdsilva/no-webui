import Testing
import WebUIChartSpec

// the chart grammar's contract: a declaration is a pure value, every door
// produces the same shape, a mark's geometry is a closed sum type with the
// options its factory names, and the twenty configuration modifiers exist once
// and apply to every conformer.
//
// this file imports `WebUIChartSpec` and nothing else — no `WebUICore`, no
// `Foundation` — because the grammar must compile into an embedded wasm island
// where neither exists.

// MARK: - a consumer's own domain enum

/// the point of the plottable port: a consumer enum plots with no `.rawValue`
/// at the call site and no chart-specific conformance boilerplate.
enum Quarter: String, ChartPlottable {
	case q1 = "Q1"
	case q2 = "Q2"
	case q3 = "Q3"
	case q4 = "Q4"
}

// MARK: - the five construction doors

@Suite("chart grammar doors")
struct ChartGrammarTests {
	@Test("an empty declaration carries no marks and default configuration")
	func emptyDoor() {
		let spec = ChartSpec()
		#expect(spec.marks.isEmpty)
		#expect(spec.config.xScale == .automatic)
		#expect(spec.config.height == 320)
		#expect(spec.config.aspectRatio == 2)
		#expect(spec.config.enablesIslandSelection, "island selection is on by default")
		#expect(spec.config.markHook == nil)
	}

	@Test("the static mark array door builds polar sectors")
	func staticArrayDoor() {
		let spec = ChartSpec([
			.sector(angle: .value("share", 3.0), category: "desktop"),
			.sector(angle: .value("share", 5.0), category: "mobile"),
		])
		#expect(spec.marks.count == 2)
		guard case .sector(let first) = spec.marks[0].payload else {
			Issue.record("expected a sector payload")
			return
		}
		#expect(first.category == "desktop")
	}

	@Test("the single-mark sequence door plots a consumer enum with no rawValue")
	func singleMarkSequenceDoor() {
		let quarters = [Quarter.q1, .q2, .q3, .q4]
		let spec = ChartSpec(quarters) { quarter in
			.bar(x: .value("quarter", quarter), y: .value("revenue", 1.0))
		}
		#expect(spec.marks.count == 4)
		guard case .bar(let bar) = spec.marks[0].payload, case .value(let x) = bar.x else {
			Issue.record("expected a bar with a single x position")
			return
		}
		#expect(x.label == "quarter")
		#expect(x.value == .category("Q1"))
	}

	@Test("the multi-mark sequence door takes a plain array literal")
	func multiMarkSequenceDoor() {
		let weeks: [Double] = [1, 2]
		let spec = ChartSpec(weeks) { week in
			[
				.area(x: .value("week", week), y: .value("visits", week)),
				.line(x: .value("week", week), y: .value("visits", week)),
				.point(x: .value("week", week), y: .value("visits", week)),
			]
		}
		#expect(spec.marks.count == 6)
	}

	@Test("the layer door composes heterogeneous mapped series and a rule")
	func layerDoor() {
		let actuals: [Double] = [1, 2]
		let forecast: [Double] = [3, 4]
		let spec = ChartSpec(
			layers: actuals.map { .line(x: .value("week", $0), y: .value("value", $0)) },
			forecast.map { .area(x: .value("week", $0), y: .value("value", $0)) },
			[.rule(y: .value("target", 2.5))]
		)
		#expect(spec.marks.count == 5)
		guard case .rule(let rule) = spec.marks[4].payload else {
			Issue.record("expected the trailing rule layer")
			return
		}
		#expect(rule.line == .horizontal(y: .value("target", 2.5)))
	}

	@Test("the sequence closure is non-escaping: it may mutate a captured local")
	func nonEscapingDoor() {
		var seen = 0
		let spec = ChartSpec([1.0, 2.0, 3.0]) { value in
			seen += 1
			return .bar(x: .value("i", value), y: .value("v", value))
		}
		#expect(seen == 3)
		#expect(spec.marks.count == 3)
	}
}

// MARK: - plottable data

@Suite("chart grammar plottable")
struct ChartGrammarPlottableTests {
	@Test("every standard numeric family and a string plots")
	func plottableConformances() {
		#expect(PlottableValue.value("i", 3).value == .number(3))
		#expect(PlottableValue.value("i32", Int32(3)).value == .number(3))
		#expect(PlottableValue.value("i64", Int64(3)).value == .number(3))
		#expect(PlottableValue.value("u", UInt(3)).value == .number(3))
		#expect(PlottableValue.value("u32", UInt32(3)).value == .number(3))
		#expect(PlottableValue.value("u64", UInt64(3)).value == .number(3))
		#expect(PlottableValue.value("d", 3.5).value == .number(3.5))
		#expect(PlottableValue.value("f", Float(3.5)).value == .number(3.5))
		#expect(PlottableValue.value("s", "jan").value == .category("jan"))
	}

	@Test("an epoch value is a timestamp, never a count")
	func epochValues() {
		let value = PlottableValue.epoch("start", 1_700_000_000)
		#expect(value.value == .timestamp(1_700_000_000))
		#expect(value.value.scaleKind == .timestamp)
		#expect(PlottableValue.epoch("start", ChartEpoch(1_700_000_000)) == value)
	}

	@Test("ChartEpoch orders by seconds")
	func epochOrdering() {
		#expect(ChartEpoch(1) < ChartEpoch(2))
		#expect(!(ChartEpoch(2) < ChartEpoch(2)))
		#expect([ChartEpoch(3), ChartEpoch(1), ChartEpoch(2)].sorted() == [ChartEpoch(1), ChartEpoch(2), ChartEpoch(3)])
	}

	@Test("a numeric datum exposes its magnitude; a category does not")
	func numericProjection() {
		#expect(Plottable.number(4.5).numericValue == 4.5)
		#expect(Plottable.timestamp(10).numericValue == 10)
		#expect(Plottable.category("a").numericValue == nil)
	}
}

// MARK: - marks

@Suite("chart grammar marks")
struct ChartGrammarMarkTests {
	@Test("bar orientation is inferred from the band axis")
	func barOrientationInference() {
		let vertical = ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 4.0))
		guard case .bar(let verticalBar) = vertical.payload else {
			Issue.record("expected a bar")
			return
		}
		#expect(verticalBar.orientation == .vertical)

		let horizontal = ChartMark.bar(x: .value("sales", 4.0), y: .value("month", "jan"))
		guard case .bar(let horizontalBar) = horizontal.payload else {
			Issue.record("expected a bar")
			return
		}
		#expect(horizontalBar.orientation == .horizontal)
	}

	@Test("a range bar carries a range extent on its magnitude axis")
	func rangedBars() {
		let floating = ChartMark.bar(
			x: .value("stage", "build"),
			yStart: .value("low", 1.0),
			yEnd: .value("high", 4.0)
		)
		guard case .bar(let bar) = floating.payload, case .range(let start, let end) = bar.y else {
			Issue.record("expected a vertical ranged bar")
			return
		}
		#expect(bar.orientation == .vertical)
		#expect(start.value == .number(1))
		#expect(end.value == .number(4))

		let horizontal = ChartMark.bar(
			xStart: .value("low", 1.0),
			xEnd: .value("high", 4.0),
			y: .value("stage", "build")
		)
		guard case .bar(let flat) = horizontal.payload, case .range = flat.x else {
			Issue.record("expected a horizontal ranged bar")
			return
		}
		#expect(flat.orientation == .horizontal)
	}

	@Test("a ranged area, a ranged rect, and both rule forms")
	func rangedAreaRectAndRules() {
		let band = ChartMark.area(
			x: .value("day", 1.0),
			yStart: .value("low", 1.0),
			yEnd: .value("high", 2.0),
			gradient: .fade(.primary)
		)
		guard case .area(let area) = band.payload, case .range = area.y else {
			Issue.record("expected a ranged area")
			return
		}
		#expect(area.gradient?.stops.count == 2)

		let cell = ChartMark.rect(
			xStart: .value("x0", 0.0),
			xEnd: .value("x1", 1.0),
			yStart: .value("y0", 0.0),
			yEnd: .value("y1", 1.0),
			intensity: 0.5
		)
		guard case .rect(let rect) = cell.payload, case .range = rect.x, case .range = rect.y else {
			Issue.record("expected a continuous rect")
			return
		}
		#expect(rect.intensity == 0.5)

		let categorical = ChartMark.rect(x: .value("x", "a"), y: .value("y", "b"), intensity: 0.25)
		guard case .rect(let band2) = categorical.payload else {
			Issue.record("expected a categorical rect")
			return
		}
		#expect(band2.x == .value(.value("x", "a")))
		#expect(band2.y == .value(.value("y", "b")))

		let segment = ChartMark.rule(
			y: .value("mean", 5.0),
			xStart: .value("x0", 0.0),
			xEnd: .value("x1", 3.0)
		)
		guard case .rule(let horizontalRule) = segment.payload else {
			Issue.record("expected a rule")
			return
		}
		#expect(horizontalRule.line == .horizontalSegment(
			y: .value("mean", 5.0),
			xStart: .value("x0", 0.0),
			xEnd: .value("x1", 3.0)
		))

		let vertical = ChartMark.rule(x: .value("now", 10.0))
		guard case .rule(let verticalRule) = vertical.payload else {
			Issue.record("expected a rule")
			return
		}
		#expect(verticalRule.line == .vertical(x: .value("now", 10.0)))
	}

	@Test("the radar tuple convenience stores hashable struct spokes")
	func radarSpokes() {
		let mark = ChartMark.radar([(label: "speed", value: 8), ("cost", 2)], series: "region")
		guard case .radar(let axes) = mark.payload else {
			Issue.record("expected a radar payload")
			return
		}
		#expect(axes == [
			RadarAxisValue(label: "speed", value: 8),
			RadarAxisValue(label: "cost", value: 2),
		])
		#expect(mark.style.series == "region")
	}

	@Test("universal metadata chains onto any mark")
	func universalMetadata() {
		let mark = ChartMark.point(x: .value("x", 1.0), y: .value("y", 2.0))
			.foregroundStyle(.c3)
			.foregroundStyle(by: "series a")
			.opacity(0.4)
			.annotation("2", position: .top)
			.tooltip("value 2")
		#expect(mark.style.color == .c3)
		#expect(mark.style.series == "series a")
		#expect(mark.style.opacity == 0.4)
		#expect(mark.style.annotation == ChartAnnotation(text: "2", position: .top))
		#expect(mark.style.tooltip == "value 2")
	}

	@Test("a mark and a spec are equatable and hashable values")
	func valueSemantics() {
		let mark = ChartMark.bar(x: .value("x", "a"), y: .value("y", 1.0))
		let twin = ChartMark.bar(x: .value("x", "a"), y: .value("y", 1.0))
		#expect(mark == twin)
		#expect(Set([mark, twin]).count == 1)

		let spec = ChartSpec([mark], id: "a", ariaLabel: "chart a")
		let specTwin = ChartSpec([twin], id: "a", ariaLabel: "chart a")
		#expect(spec == specTwin)
		#expect(Set([spec, specTwin]).count == 1)
		#expect(spec != ChartSpec([mark], id: "b", ariaLabel: "chart a"))
	}

	@Test("a mark stays inside its 320-byte ceiling")
	func markLayout() {
		#expect(MemoryLayout<ChartMark>.size <= 320)
		#expect(MemoryLayout<ChartMarkPayload>.size <= MemoryLayout<ChartMark>.size)
	}
}

// MARK: - the indexed convenience

@Suite("chart grammar indexed series")
struct ChartGrammarIndexedTests {
	@Test("the indexed door rebuilds bar marks and reads its values back")
	func indexedValues() {
		let spec = ChartSpec(title: "quarterly", values: [3, 7, 2, 9, 5])
		#expect(spec.title == "quarterly")
		#expect(spec.values == [3, 7, 2, 9, 5])
		#expect(spec.marks.count == 5)
	}

	@Test("nan survives the values accessor")
	func nanValues() {
		let spec = ChartSpec(title: "x", values: [.nan, 1])
		#expect(spec.values.count == 2)
		#expect(spec.values[0].isNaN)
		#expect(spec.values[1] == 1)
	}

	@Test("values reads bars only, in declaration order")
	func valuesSkipsOtherMarks() {
		let spec = ChartSpec([
			.line(x: .value("x", 1.0), y: .value("y", 99.0)),
			.bar(x: .value("x", "a"), y: .value("y", 2.0)),
			.sector(angle: .value("share", 1.0), category: "a"),
			.bar(x: .value("x", "b"), y: .value("y", 5.0)),
		])
		#expect(spec.values == [2, 5])
	}

	@Test("the bars convenience can enable local island selection")
	func barsConvenience() {
		let plain = ChartSpec.bars(values: [1, 2])
		#expect(plain.title == "")
		#expect(!plain.config.enablesIslandSelection)
		#expect(plain.values == [1, 2])

		let interactive = ChartSpec.bars(title: "cpu", values: [4], interactive: true)
		#expect(interactive.title == "cpu")
		#expect(interactive.config.enablesIslandSelection)
	}
}

// MARK: - ChartConfigurable parity

/// a second conformer: the twenty modifiers live on the protocol, so this box
/// gets the identical surface as `ChartSpec` with no forwarding code.
private struct ChartGrammarBox: ChartConfigurable {
	var chartSpec: ChartSpec

	init(_ spec: ChartSpec = ChartSpec()) {
		self.chartSpec = spec
	}
}

/// spell every modifier once, generically: a missing one fails to compile for
/// both conformers at the same time.
private func fullyConfigured<C: ChartConfigurable>(_ value: C) -> C {
	value
		.chartTitle("revenue")
		.chartXScale(.categorical)
		.chartYScale(.linear(domain: 0...100))
		.chartXAxis(AxisConfig(showsGrid: false))
		.chartYAxis(.hidden)
		.chartForegroundStyleScale(["a": .c1, "b": .danger])
		.chartXDomain(0...4)
		.chartYDomain(0...10)
		.chartLegend(LegendConfig(position: .bottom))
		.chartXSelection(.category("q2"))
		.chartYSelection(.number(3))
		.chartInnerRadius(0.5)
		.chartAngularInset(2)
		.chartDonutCenter(.custom(value: "42", label: "total"))
		.chartTooltips()
		.chartHeight(180)
		.chartAspectRatio(1.5)
		.chartID("revenue-chart")
		.chartAccessibilityLabel("revenue by quarter")
		.chartSelection(SelectionConfig(axis: .x, value: .category("q1")))
}

@Suite("chart grammar configuration")
struct ChartGrammarConfigTests {
	@Test("all twenty modifiers mutate the field they name")
	func modifierFields() {
		let spec = fullyConfigured(ChartSpec())

		#expect(spec.title == "revenue")
		#expect(spec.config.xScale == .categorical)
		#expect(spec.config.yScale == .linear(domain: 0...100))
		#expect(spec.config.xAxis == AxisConfig(showsGrid: false))
		#expect(spec.config.yAxis == .hidden)
		#expect(spec.config.foregroundScale == ["a": .c1, "b": .danger])
		#expect(spec.config.xDomain == 0...4)
		#expect(spec.config.yDomain == 0...10)
		#expect(spec.config.legend == LegendConfig(position: .bottom))
		#expect(spec.config.innerRadius == 0.5)
		#expect(spec.config.angularInset == 2)
		#expect(spec.config.donutCenter == .custom(value: "42", label: "total"))
		#expect(spec.config.tooltips)
		#expect(spec.config.height == 180)
		#expect(spec.config.aspectRatio == 1.5)
		#expect(spec.id == "revenue-chart")
		#expect(spec.ariaLabel == "revenue by quarter")
		// the selection modifier runs last in the chain, so it wins: the two
		// axis shorthand modifiers were exercised on the way.
		#expect(spec.config.selection == SelectionConfig(axis: .x, value: .category("q1")))
	}

	@Test("the selection modifiers address their axis and clear with nil")
	func selectionModifiers() {
		let x = ChartSpec().chartXSelection(.category("q2"))
		#expect(x.config.selection == SelectionConfig(axis: .x, value: .category("q2")))

		let y = ChartSpec().chartYSelection(.number(3))
		#expect(y.config.selection == SelectionConfig(axis: .y, value: .number(3)))

		let cleared = x.chartSelection(nil)
		#expect(cleared.config.selection == nil)

		let disabled = ChartSpec().chartTooltips(false)
		#expect(!disabled.config.tooltips)
	}

	@Test("a second conformer receives the identical result")
	func conformerParity() {
		let fromSpec = fullyConfigured(ChartSpec())
		let fromBox = fullyConfigured(ChartGrammarBox())
		#expect(fromBox.chartSpec == fromSpec)
	}

	@Test("scale spellings carry no domain, explicit ones do")
	func scaleSpellings() {
		#expect(ChartScaleType.linear == .linear(domain: nil))
		#expect(ChartScaleType.logarithmic == .logarithmic(base: 10, domain: nil))
		#expect(ChartScaleType.timestamp == .timestamp(domain: nil))
		#expect(ChartScaleType.categorical == .categorical(domain: nil))
		#expect(ChartScaleType.logarithmic(base: 2) == .logarithmic(base: 2, domain: nil))
	}
}

// MARK: - actor isolation

/// the sequence doors take a non-escaping, synchronous closure, so a chart can
/// be declared inside an actor with no `Sendable` hop and no escaping
/// diagnostic.
actor ChartGrammarActor {
	var rows: [Int] = [3, 1, 4]

	func buildSpec() -> ChartSpec {
		ChartSpec(self.rows) { row in
			.bar(x: .value("row", row), y: .value("value", row))
		}
	}
}

@Suite("chart grammar isolation")
struct ChartGrammarIsolationTests {
	@Test("a spec is built from actor-isolated data synchronously")
	func actorIsolatedConstruction() async {
		let builder = ChartGrammarActor()
		let spec = await builder.buildSpec()
		#expect(spec.marks.count == 3)
		#expect(spec.values == [3, 1, 4])
	}
}
