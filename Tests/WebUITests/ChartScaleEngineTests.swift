import Foundation
import Testing
import WebUIChartSpec

// the chart scale engine's contract: deterministic, foundation-free arithmetic
// (decimal rounding, trigonometry, logarithms), the three quantitative scales
// plus the d3-compatible band scale, nice ticks, tick-stride thinning, and the
// label formats the axis resolver paints.
//
// `Foundation` is imported here and only here: the engine may not reach it, so
// the reference `sin`/`cos`/`log`/`pow` calls below are the libm ground truth
// the engine is diffed against — a test-side oracle, never an engine
// dependency.

// MARK: - helpers

/// absolute comparison with an explicit tolerance, so a failure prints the
/// distance rather than a bare `false`.
private func near(_ actual: Double, _ expected: Double, within tolerance: Double = 1e-9) -> Bool {
	abs(actual - expected) <= tolerance
}

// MARK: - ChartMath

@Suite("chart math")
struct ChartMathTests {
	@Test("fixed rounds half to even on the value's exact binary digits")
	func fixedParity() {
		// 1.05 is stored a hair above the decimal midpoint, so it rounds up.
		#expect(ChartMath.fixed(1.05, decimals: 1) == 1.1)
		// 1.15 is stored a hair below the midpoint, so it rounds down.
		#expect(ChartMath.fixed(1.15, decimals: 1) == 1.1)
		// 2.675 is stored below the midpoint too — printf/Foundation parity.
		#expect(ChartMath.fixed(2.675, decimals: 2) == 2.67)
		// an exact tie lands on the even digit.
		#expect(ChartMath.fixed(0.125, decimals: 2) == 0.12)
		#expect(ChartMath.fixed(2.5, decimals: 0) == 2)
		#expect(ChartMath.fixed(3.5, decimals: 0) == 4)
		#expect(ChartMath.fixed(-2.5, decimals: 0) == -2)
		#expect(ChartMath.fixed(1234.5678, decimals: 2) == 1234.57)
	}

	@Test("fixed maps a small negative to plus zero at zero decimals")
	func fixedNegativeZero() {
		let value = ChartMath.fixed(-0.001, decimals: 0)
		#expect(value == 0)
		#expect(value.sign == .plus)
	}

	@Test("fixed rounds subnormals to zero and preserves nan and infinity")
	func fixedEdges() {
		#expect(ChartMath.fixed(Double.leastNonzeroMagnitude, decimals: 0) == 0)
		let negativeSubnormal = ChartMath.fixed(-Double.leastNonzeroMagnitude, decimals: 0)
		#expect(negativeSubnormal == 0)
		#expect(negativeSubnormal.sign == .plus)
		#expect(ChartMath.fixed(.nan, decimals: 2).isNaN)
		#expect(ChartMath.fixed(.infinity, decimals: 2) == .infinity)
		#expect(ChartMath.fixed(-Double.infinity, decimals: 2) == -Double.infinity)
		// more places than a double can carry leaves the value untouched.
		#expect(ChartMath.fixed(1.2345678901234567, decimals: 40) == 1.2345678901234567)
	}

	@Test("sin and cos match libm to better than 1e-14 across the full turn")
	func trigAccuracy() {
		var worstSin = 0.0
		var worstCos = 0.0
		var x = -2 * Double.pi
		while x <= 2 * Double.pi {
			worstSin = max(worstSin, abs(ChartMath.sin(x) - sin(x)))
			worstCos = max(worstCos, abs(ChartMath.cos(x) - cos(x)))
			x += 0.0005
		}
		print("ChartMath worst |sin - libm| = \(worstSin), worst |cos - libm| = \(worstCos)")
		#expect(worstSin < 1e-14)
		#expect(worstCos < 1e-14)
		// the quadrant anchors, at exact zero error.
		#expect(ChartMath.sin(0) == 0)
		#expect(near(ChartMath.sin(Double.pi / 2), 1, within: 1e-15))
		#expect(near(ChartMath.cos(0), 1, within: 1e-15))
		#expect(near(ChartMath.cos(Double.pi), -1, within: 1e-15))
	}

	@Test("ln and log match libm to better than 1e-13 from 1e-9 through 1e12")
	func logAccuracy() {
		var samples: [Double] = []
		for exponent in -9...12 {
			let decade = pow(10.0, Double(exponent))
			for mantissa in [1.0, 1.5, 2.0, 3.0, 5.0, 7.0, 9.9] {
				samples.append(mantissa * decade)
			}
		}
		var worstLn = 0.0
		var worstBase2 = 0.0
		var worstBaseE = 0.0
		var worstBase10 = 0.0
		let e = exp(1.0)
		for value in samples {
			worstLn = max(worstLn, abs(ChartMath.ln(value) - log(value)))
			worstBase2 = max(worstBase2, abs(ChartMath.log(value, base: 2) - log(value) / log(2.0)))
			worstBaseE = max(worstBaseE, abs(ChartMath.log(value, base: e) - log(value)))
			worstBase10 = max(worstBase10, abs(ChartMath.log(value, base: 10) - log10(value)))
		}
		print("ChartMath worst ln error = \(worstLn), log2 = \(worstBase2), loge = \(worstBaseE), log10 = \(worstBase10)")
		#expect(worstLn < 1e-13)
		#expect(worstBase2 < 1e-13)
		#expect(worstBaseE < 1e-13)
		#expect(worstBase10 < 1e-13)
		#expect(ChartMath.ln(1) == 0)
		#expect(near(ChartMath.log(1000, base: 10), 3, within: 1e-12))
		#expect(ChartMath.ln(0) == -Double.infinity)
		#expect(ChartMath.ln(-1).isNaN)
	}
}

// MARK: - ChartTicks

@Suite("chart ticks")
struct ChartTicksTests {
	@Test("nice rounds to the 1-2-5 ladder")
	func niceLadder() {
		#expect(ChartTicks.nice(9.5, round: true) == 10)
		#expect(ChartTicks.nice(1.5, round: true) == 2)
		#expect(ChartTicks.nice(0.07, round: false) == 0.1)
		#expect(ChartTicks.nice(94, round: false) == 100)
		#expect(ChartTicks.nice(0, round: true) == 1)
		#expect(ChartTicks.nice(-3, round: true) == 1)
	}

	@Test("ticks span a nice range around the domain")
	func tickGeneration() {
		#expect(ChartTicks.ticks(min: 0, max: 100, count: 5) == [0, 20, 40, 60, 80, 100])
		#expect(ChartTicks.ticks(min: 3, max: 97, count: 5) == [0, 20, 40, 60, 80, 100])
		#expect(ChartTicks.ticks(min: 0, max: 1, count: 5) == [0, 0.2, 0.4, 0.6, 0.8, 1])
		// a degenerate domain yields the single finite endpoint, never a crash.
		#expect(ChartTicks.ticks(min: 5, max: 5, count: 5) == [5])
	}

	@Test("thinIndices keeps every label when the slots are wide enough")
	func thinningKeepsAll() {
		// 12 labels across 360 px with 30 px per label: every slot fits.
		#expect(ChartTicks.thinIndices(count: 12, availablePixels: 360, minSlotPixels: 30) == Array(0..<12))
		// 7 labels across 700 px at 100 px each: still every slot.
		#expect(ChartTicks.thinIndices(count: 7, availablePixels: 700, minSlotPixels: 100) == Array(0..<7))
	}

	@Test("thinIndices strides 60 labels in 300 px at 36 px per label")
	func thinningStrides() {
		let kept = ChartTicks.thinIndices(count: 60, availablePixels: 300, minSlotPixels: 36)
		#expect(kept == [0, 8, 16, 24, 32, 40, 48, 56])
		#expect(kept.first == 0)
		// the cadence is regular and every pair is at least 36 px apart:
		// slot = 300 / 60 = 5 px, stride 8 → 40 px.
		let slot = 300.0 / 60.0
		for index in kept.indices.dropFirst() {
			#expect(kept[index] - kept[index - 1] == 8)
			#expect(Double(kept[index] - kept[index - 1]) * slot >= 36)
		}
	}

	@Test("thinIndices degenerates safely")
	func thinningEdges() {
		#expect(ChartTicks.thinIndices(count: 0, availablePixels: 300, minSlotPixels: 36).isEmpty)
		#expect(ChartTicks.thinIndices(count: 1, availablePixels: 300, minSlotPixels: 36) == [0])
		#expect(ChartTicks.thinIndices(count: 10, availablePixels: 0, minSlotPixels: 36) == [0])
		#expect(ChartTicks.thinIndices(count: 10, availablePixels: 300, minSlotPixels: 0) == [0])
	}
}

// MARK: - ChartLinearScale

@Suite("chart linear scale")
struct ChartLinearScaleTests {
	@Test("maps the domain onto the range and inverts")
	func mapping() {
		let scale = ChartLinearScale(domain: 0...100, rangeStart: 40, rangeEnd: 360)
		#expect(scale.position(of: 0) == 40)
		#expect(scale.position(of: 50) == 200)
		#expect(scale.position(of: 100) == 360)
		#expect(scale.position(of: 150) == 360)   // clamped past the domain
		#expect(scale.position(of: -10) == 40)    // clamped below the domain
		#expect(scale.value(at: 200) == 50)
		#expect(scale.value(at: 40) == 0)
		#expect(scale.value(at: 360) == 100)
	}

	@Test("a reversed range inverts the axis for vertical plots")
	func reversedRange() {
		let scale = ChartLinearScale(domain: 0...100, rangeStart: 360, rangeEnd: 40)
		#expect(scale.position(of: 0) == 360)
		#expect(scale.position(of: 100) == 40)
		#expect(scale.baselinePosition == 360)
	}

	@Test("a degenerate domain pins to the range midpoint")
	func degenerateDomain() {
		let scale = ChartLinearScale(domain: 5...5, rangeStart: 40, rangeEnd: 360)
		#expect(scale.position(of: 5) == 200)
		#expect(scale.value(at: 200) == 5)
	}

	@Test("ticks are nice numbers filtered into the domain")
	func ticks() {
		let scale = ChartLinearScale(domain: 0...100, rangeStart: 0, rangeEnd: 300)
		#expect(scale.ticks(count: 5) == [0, 20, 40, 60, 80, 100])
		#expect(scale.ticks(count: 5, explicit: [10, 50, 90]) == [10, 50, 90])
	}

	@Test("the baseline defaults to zero and is configurable")
	func baseline() {
		let fromZero = ChartLinearScale(domain: 10...100, rangeStart: 0, rangeEnd: 100)
		#expect(fromZero.baselineValue == 0)
		#expect(fromZero.baselinePosition == 0)   // clamped to the domain floor

		let banded = ChartLinearScale(domain: 10...100, rangeStart: 0, rangeEnd: 100, baseline: 10)
		#expect(banded.baselinePosition == 0)
	}
}

// MARK: - ChartLogScale

@Suite("chart logarithmic scale")
struct ChartLogScaleTests {
	@Test("maps each decade to an equal share of the range")
	func decadeMapping() {
		let scale = ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		print("log scale percentages: 1 → \(scale.position(of: 1) / 300 * 100)%, 10 → \(scale.position(of: 10) / 300 * 100)%, 100 → \(scale.position(of: 100) / 300 * 100)%, 1000 → \(scale.position(of: 1000) / 300 * 100)%")
		#expect(near(scale.position(of: 1), 0))
		#expect(near(scale.position(of: 10), 100))
		#expect(near(scale.position(of: 100), 200))
		#expect(near(scale.position(of: 1000), 300))
		// the same anchors as percentages of the 300-unit range.
		#expect(near(scale.position(of: 1) / 300 * 100, 0))
		#expect(near(scale.position(of: 10) / 300 * 100, 100.0 / 3.0, within: 1e-9))
		#expect(near(scale.position(of: 100) / 300 * 100, 200.0 / 3.0, within: 1e-9))
		#expect(near(scale.position(of: 1000) / 300 * 100, 100))
	}

	@Test("round-trips through the inverse")
	func inverse() {
		let scale = ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		for value in [1.0, 2.5, 10.0, 42.0, 500.0, 1000.0] {
			let recovered = scale.value(at: scale.position(of: value))
			#expect(near(recovered, value, within: 1e-9 * value))
		}
	}

	@Test("clamps zero, negatives, and out-of-domain values without nan or infinity")
	func safeClamping() {
		let scale = ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		for value in [0.0, -0.0, -1.0, -1000.0, 0.5] {
			let position = scale.position(of: value)
			#expect(position == 0)
			#expect(!position.isNaN)
			#expect(!position.isInfinite)
		}
		let above = scale.position(of: 1e9)
		#expect(above == 300)
		#expect(!above.isNaN)
	}

	@Test("a non-positive domain floor clamps to the plan's 1e-9")
	func domainFloorClamp() {
		let scale = ChartLogScale(domain: 0...100, rangeStart: 0, rangeEnd: 300)
		#expect(scale.domain.lowerBound == 1e-9)
		#expect(scale.domain.upperBound == 100)
		let atZero = scale.position(of: 0)
		#expect(atZero == 0)
		#expect(!atZero.isNaN)
		#expect(!atZero.isInfinite)
	}

	@Test("a reversed range inverts a vertical log axis")
	func reversedRange() {
		let scale = ChartLogScale(domain: 1...1000, rangeStart: 300, rangeEnd: 0)
		#expect(near(scale.position(of: 1), 300))
		#expect(near(scale.position(of: 10), 200))
		#expect(near(scale.position(of: 1000), 0))
	}

	@Test("ticks are clean powers of the base on a wide span")
	func powerTicks() {
		let scale = ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		#expect(scale.rawTicks(count: 5) == [1, 10, 100, 1000])
		#expect(scale.ticks(count: 5) == [1, 10, 100, 1000])
	}

	@Test("ticks fall back to the 1-2-5 ladder on a narrow span")
	func narrowTicks() {
		let scale = ChartLogScale(domain: 1...50, rangeStart: 0, rangeEnd: 100)
		#expect(scale.rawTicks(count: 6) == [1, 2, 5, 10, 20, 50])
	}

	@Test("ticks stay inside the domain")
	func ticksRespectDomain() {
		let scale = ChartLogScale(domain: 2...900, rangeStart: 0, rangeEnd: 300)
		for tick in scale.ticks(count: 8) {
			#expect(tick >= 2 - 1e-6)
			#expect(tick <= 900 + 1e-6)
		}
	}
}

// MARK: - ChartTimestampScale

@Suite("chart timestamp scale and date labels")
struct ChartTimestampScaleTests {
	@Test("epoch zero is a thursday at midnight in january 1970")
	func epochZero() {
		#expect(ChartValueFormat.formatTimestamp(0, style: .timestampShort) == "Jan 1")
		#expect(ChartValueFormat.formatTimestamp(0, style: .timestampMonthYear) == "Jan 1970")
		#expect(ChartValueFormat.formatTimestamp(0, style: .timestampWeekday) == "Thu")
		#expect(ChartValueFormat.formatTimestamp(0, style: .timestampHourMinute) == "00:00")
	}

	@Test("1_700_062_200 is wednesday 15 november 2023 at 15:30 utc")
	func knownInstant() {
		#expect(ChartValueFormat.formatTimestamp(1_700_062_200, style: .timestampShort) == "Nov 15")
		#expect(ChartValueFormat.formatTimestamp(1_700_062_200, style: .timestampMonthYear) == "Nov 2023")
		#expect(ChartValueFormat.formatTimestamp(1_700_062_200, style: .timestampWeekday) == "Wed")
		#expect(ChartValueFormat.formatTimestamp(1_700_062_200, style: .timestampHourMinute) == "15:30")
	}

	@Test("leap days and a non-leap century boundary convert exactly")
	func civilDates() {
		#expect(ChartValueFormat.formatTimestamp(951_782_400, style: .timestampShort) == "Feb 29")
		#expect(ChartValueFormat.formatTimestamp(951_782_400, style: .timestampMonthYear) == "Feb 2000")
		#expect(ChartValueFormat.formatTimestamp(4_107_542_400, style: .timestampShort) == "Mar 1")
		#expect(ChartValueFormat.formatTimestamp(4_107_542_400, style: .timestampMonthYear) == "Mar 2100")
	}

	@Test("the hour-minute label zero-pads both fields")
	func clockPadding() {
		#expect(ChartValueFormat.formatTimestamp(1_704_445_500, style: .timestampHourMinute) == "09:05")
		#expect(ChartValueFormat.formatTimestamp(1_767_225_600, style: .timestampMonthYear) == "Jan 2026")
	}

	@Test("an unknown style degrades to the numeric formatter and hidden is empty")
	func formatFallbacks() {
		#expect(ChartValueFormat.formatTimestamp(0, style: .hidden) == "")
		#expect(ChartValueFormat.formatTimestamp(42, style: .integer) == "42")
	}

	@Test("maps the epoch domain onto the range and inverts")
	func mapping() {
		let scale = ChartTimestampScale(domain: 0...86_400, rangeStart: 40, rangeEnd: 360)
		#expect(scale.domain == 0...86_400)
		#expect(scale.baselineValue == 0)
		#expect(scale.position(of: 0) == 40)
		#expect(scale.position(of: 43_200) == 200)
		#expect(scale.position(of: 86_400) == 360)
		#expect(scale.value(at: 200) == 43_200)
		// a timestamp plottable round-trips through the scale.
		let instant = 1_700_062_200.0
		let wide = ChartTimestampScale(domain: 0...2_000_000_000, rangeStart: 0, rangeEnd: 1_000)
		#expect(near(wide.value(at: wide.position(of: instant)), instant, within: 0.5))
	}

	@Test("ticks align to whole hours across a one-day domain")
	func hourTicks() {
		let scale = ChartTimestampScale(domain: 0...86_400, rangeStart: 0, rangeEnd: 300)
		#expect(scale.rawTicks(count: 5) == [0, 21_600, 43_200, 64_800, 86_400])
		for tick in scale.ticks(count: 5) {
			#expect(tick.truncatingRemainder(dividingBy: 3_600) == 0)
		}
	}

	@Test("ticks land on hour boundaries inside a 2023 domain")
	func alignedTicks() {
		let start: UInt64 = 1_700_000_000   // 2023-11-14T22:13:20Z
		let scale = ChartTimestampScale(domain: start...(start + 86_400), rangeStart: 0, rangeEnd: 300)
		let ticks = scale.rawTicks(count: 5)
		#expect(!ticks.isEmpty)
		for tick in ticks {
			#expect(tick.truncatingRemainder(dividingBy: 3_600) == 0)
			#expect(tick >= Double(start) - 1)
			#expect(tick <= Double(start + 86_400) + 1)
		}
	}
}

// MARK: - ChartBandedScale

@Suite("chart banded scale")
struct ChartBandedScaleTests {
	@Test("lays out a horizontal band axis with d3 scaleBand geometry")
	func horizontal() {
		let scale = ChartBandedScale(
			domain: ["alpha", "beta", "gamma"],
			rangeStart: 40,
			rangeEnd: 360
		)
		// step = 320 / (3 - 0.1 + 0.1) = 106.666…; band = step × 0.9 = 96.
		#expect(near(scale.bandWidth, 96))
		#expect(near(scale.position(of: "alpha")!, 45.333333333333336))
		#expect(near(scale.position(of: "beta")!, 152))
		#expect(near(scale.position(of: "gamma")!, 258.6666666666667))
		#expect(near(scale.bandCenter(of: "alpha")!, 93.33333333333334))
		#expect(near(scale.bandCenter(of: "beta")!, 200))
		#expect(near(scale.bandCenter(of: "gamma")!, 306.6666666666667))
		#expect(scale.index(of: "beta") == 1)
		#expect(scale.position(of: "delta") == nil)
		#expect(scale.bandCenter(of: "delta") == nil)
		#expect(scale.index(of: "delta") == nil)
	}

	@Test("the first band sits at the top of a vertical plot")
	func vertical() {
		let top = 20.0
		let bottom = 220.0
		let scale = ChartBandedScale(
			domain: ["alpha", "beta", "gamma"],
			rangeStart: top,
			rangeEnd: bottom
		)
		// step = 200 / 3 = 66.666…; band = 60.
		#expect(near(scale.bandWidth, 60))
		#expect(near(scale.position(of: "alpha")!, 23.333333333333332))
		#expect(near(scale.position(of: "gamma")!, 156.66666666666669))
		#expect(scale.position(of: "alpha")! < scale.position(of: "gamma")!)
		// the first band's center is nearer the plot top than the last's.
		#expect(scale.bandCenter(of: "alpha")! < scale.bandCenter(of: "gamma")!)
		#expect(near(scale.bandCenter(of: "alpha")!, top + 33.33333333333333))
	}

	@Test("a reversed vertical range puts the first band at the bottom")
	func reversedVertical() {
		let scale = ChartBandedScale(
			domain: ["alpha", "beta", "gamma"],
			rangeStart: 360,
			rangeEnd: 40
		)
		#expect(scale.position(of: "alpha")! > scale.position(of: "gamma")!)
	}

	@Test("padding changes the band width but not the band count")
	func padding() {
		let flush = ChartBandedScale(
			domain: ["a", "b"],
			rangeStart: 0,
			rangeEnd: 100,
			paddingInner: 0,
			paddingOuter: 0
		)
		#expect(near(flush.bandWidth, 50))
		#expect(near(flush.position(of: "a")!, 0))
		#expect(near(flush.position(of: "b")!, 50))

		let padded = ChartBandedScale(
			domain: ["a", "b"],
			rangeStart: 0,
			rangeEnd: 100,
			paddingInner: 0.5,
			paddingOuter: 0.25
		)
		// step = 100 / (2 - 0.5 + 0.5) = 50; band = 25.
		#expect(near(padded.bandWidth, 25))
		#expect(near(padded.position(of: "a")!, 12.5))
		#expect(near(padded.position(of: "b")!, 62.5))
	}

	@Test("duplicate categories resolve to their first index")
	func duplicateCategories() {
		let scale = ChartBandedScale(domain: ["a", "b", "a"], rangeStart: 0, rangeEnd: 300)
		#expect(scale.index(of: "a") == 0)
		#expect(scale.index(of: "b") == 1)
	}
}

// MARK: - ResolvedAxisScale

@Suite("resolved axis scale")
struct ResolvedAxisScaleTests {
	@Test("a category on a quantitative axis resolves to nil, not zero")
	func categoryOnQuantitative() {
		let linear = ResolvedAxisScale.linear(
			ChartLinearScale(domain: 0...100, rangeStart: 0, rangeEnd: 300)
		)
		#expect(linear.position(of: .category("Q1")) == nil)
		let log = ResolvedAxisScale.logarithmic(
			ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		)
		#expect(log.position(of: .category("Q1")) == nil)
		let time = ResolvedAxisScale.timestamp(
			ChartTimestampScale(domain: 0...86_400, rangeStart: 0, rangeEnd: 300)
		)
		#expect(time.position(of: .category("Q1")) == nil)
	}

	@Test("numbers, timestamps, and categories dispatch to the right conformer")
	func dispatch() {
		let linear = ResolvedAxisScale.linear(
			ChartLinearScale(domain: 0...100, rangeStart: 0, rangeEnd: 300)
		)
		#expect(linear.position(of: .number(50)) == 150)
		#expect(linear.value(at: 150) == 50)
		#expect(!linear.isBanded)
		#expect(linear.numericDomain == 0...100)

		let time = ResolvedAxisScale.timestamp(
			ChartTimestampScale(domain: 0...86_400, rangeStart: 40, rangeEnd: 360)
		)
		#expect(time.position(of: .timestamp(43_200)) == 200)
		#expect(time.position(of: .number(43_200)) == 200)
		#expect(time.isBanded == false)

		let banded = ResolvedAxisScale.banded(
			ChartBandedScale(domain: ["alpha", "beta", "gamma"], rangeStart: 40, rangeEnd: 360)
		)
		#expect(banded.isBanded)
		#expect(near(banded.position(of: .category("beta"))!, 200))
		#expect(banded.position(of: .number(1)) == nil)
		#expect(banded.value(at: 200) == nil)
		#expect(banded.numericDomain == 0...2)
		#expect(banded.ticks(count: 5).isEmpty)
	}

	@Test("ticks resolve through the sum type")
	func ticks() {
		let linear = ResolvedAxisScale.linear(
			ChartLinearScale(domain: 0...100, rangeStart: 0, rangeEnd: 300)
		)
		#expect(linear.ticks(count: 5) == [0, 20, 40, 60, 80, 100])

		let log = ResolvedAxisScale.logarithmic(
			ChartLogScale(domain: 1...1000, rangeStart: 0, rangeEnd: 300)
		)
		#expect(log.ticks(count: 5) == [1, 10, 100, 1000])

		let time = ResolvedAxisScale.timestamp(
			ChartTimestampScale(domain: 0...86_400, rangeStart: 0, rangeEnd: 300)
		)
		#expect(time.ticks(count: 5) == [0, 21_600, 43_200, 64_800, 86_400])
	}
}

// MARK: - ChartValueFormat

@Suite("chart value format")
struct ChartValueFormatTests {
	@Test("integer labels round to whole numbers")
	func integers() {
		#expect(ChartValueFormat.format(42, style: .integer) == "42")
		#expect(ChartValueFormat.format(-3.4, style: .integer) == "-3")
		#expect(ChartValueFormat.format(1_000, style: .integer) == "1000")
	}

	@Test("decimal labels trim trailing fraction zeros like the legacy formatter")
	func decimals() {
		#expect(ChartValueFormat.format(1.23456, style: .decimal(2)) == "1.23")
		#expect(ChartValueFormat.format(1.5, style: .decimal(2)) == "1.5")
		#expect(ChartValueFormat.format(2, style: .decimal(2)) == "2")
	}

	@Test("percent labels scale by one hundred")
	func percents() {
		#expect(ChartValueFormat.format(0.42, style: .percent) == "42%")
		#expect(ChartValueFormat.format(1, style: .percent) == "100%")
		#expect(ChartValueFormat.format(0, style: .percent) == "0%")
	}

	@Test("currency labels carry the code and a whole amount")
	func currency() {
		#expect(ChartValueFormat.format(1_234.6, style: .currency("USD")) == "USD 1235")
		#expect(ChartValueFormat.format(0, style: .currency("EUR")) == "EUR 0")
	}

	@Test("compact labels scale to k, m, and b")
	func compact() {
		#expect(ChartValueFormat.format(12_400, style: .numberCompact) == "12.4k")
		#expect(ChartValueFormat.format(1_500_000, style: .numberCompact) == "1.5M")
		#expect(ChartValueFormat.format(2_000_000_000, style: .numberCompact) == "2B")
		#expect(ChartValueFormat.format(999, style: .numberCompact) == "999")
	}

	@Test("automatic picks integer, two decimals, or compact by magnitude")
	func automatic() {
		#expect(ChartValueFormat.format(1, style: .automatic) == "1")
		#expect(ChartValueFormat.format(0.30000000000000004, style: .automatic) == "0.3")
		#expect(ChartValueFormat.format(2_500_000, style: .automatic) == "2.5M")
		// totals below 10,000 stay exact; 10,000 and up compact with a trimmed
		// decimal.
		#expect(ChartValueFormat.format(2_500, style: .automatic) == "2500")
		#expect(ChartValueFormat.format(9_999, style: .automatic) == "9999")
		#expect(ChartValueFormat.format(10_000, style: .automatic) == "10k")
		#expect(ChartValueFormat.format(12_400, style: .automatic) == "12.4k")
		#expect(ChartValueFormat.format(100_000, style: .automatic) == "100k")
		#expect(ChartValueFormat.format(124_800, style: .automatic) == "124.8k")
		#expect(ChartValueFormat.format(1_234_567, style: .automatic) == "1.2M")
		// a value just under the next unit promotes instead of reading 1000k/1000M
		#expect(ChartValueFormat.format(999_999, style: .automatic) == "1M")
		#expect(ChartValueFormat.format(999_999_999, style: .automatic) == "1B")
	}

	@Test("hidden formats to the empty string")
	func hidden() {
		#expect(ChartValueFormat.format(42, style: .hidden) == "")
	}
}
