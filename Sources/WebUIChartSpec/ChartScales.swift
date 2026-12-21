// MARK: - the scale, tick, and label engine
//
// one quantitative port (``QuantitativeScale``) and three conformers — linear,
// logarithmic, and utc-epoch timestamp — beside the discrete ``ChartBandedScale``
// and the existential-free ``ResolvedAxisScale`` sum type that C4's layout will
// dispatch through, so no mark-layout function ever branches on "is this axis
// categorical".
//
// every scale maps a domain onto `[rangeStart, rangeEnd]`: the range may run
// backwards (a vertical axis maps "up" to a lower y, a right-to-left axis maps
// larger values left), which is why the range is two scalars rather than a
// `ClosedRange`. `position(of:)` clamps to the domain, so a datum outside a
// pinned axis lands on the frame edge instead of off-canvas; `value(at:)` is
// the clamped inverse.
//
// this file is foundation-free by construction and imports nothing: it must
// compile into an embedded wasm island, where foundation does not exist.

// MARK: - QuantitativeScale

/// one continuous axis: a value domain projected onto a pixel range.
///
/// three conformers ship — ``ChartLinearScale``, ``ChartLogScale``, and
/// ``ChartTimestampScale`` — and the protocol extension owns the two pieces
/// every axis shares: where the baseline lands, and which ticks survive the
/// domain filter.
package protocol QuantitativeScale: Sendable {
	/// the value interval this axis covers, low to high.
	var domain: ClosedRange<Double> { get }
	/// the pixel coordinate the domain minimum maps to.
	var rangeStart: Double { get }
	/// the pixel coordinate the domain maximum maps to.
	var rangeEnd: Double { get }
	/// the value marks grow from (zero on a linear axis, the floor on a log
	/// or epoch axis).
	var baselineValue: Double { get }
	/// `value` projected into the range, clamped to the domain.
	func position(of value: Double) -> Double
	/// the inverse of ``position(of:)``, clamped to the domain.
	func value(at position: Double) -> Double
	/// candidate tick values, un-filtered: a scale may return values slightly
	/// outside the domain (nice numbers overshoot); ``ticks(count:explicit:)``
	/// trims them.
	func rawTicks(count: Int) -> [Double]
}

extension QuantitativeScale {
	/// the pixel coordinate the baseline maps to.
	package var baselinePosition: Double { position(of: baselineValue) }

	/// the ticks an axis actually draws: an explicit list wins outright,
	/// otherwise the scale's nice ticks filtered into the domain.
	///
	/// the epsilon is a rounding allowance, not a data allowance: a nice tick
	/// at the domain endpoint (1000 on `1...1000`) must survive.
	package func ticks(count: Int, explicit: [Double]? = nil) -> [Double] {
		if let explicit { return explicit }
		return rawTicks(count: count).filter {
			$0 >= domain.lowerBound - 1e-6 && $0 <= domain.upperBound + 1e-6
		}
	}
}

// MARK: - ChartLinearScale

/// a continuous linear axis: `value → rangeStart + (value − lo) / span · rangeSpan`.
package struct ChartLinearScale: QuantitativeScale {
	package let domain: ClosedRange<Double>
	package let rangeStart: Double
	package let rangeEnd: Double
	package let baselineValue: Double

	package init(
		domain: ClosedRange<Double>,
		rangeStart: Double,
		rangeEnd: Double,
		baseline: Double = 0
	) {
		self.domain = min(domain.lowerBound, domain.upperBound)...max(domain.lowerBound, domain.upperBound)
		self.rangeStart = rangeStart
		self.rangeEnd = rangeEnd
		self.baselineValue = baseline
	}

	/// the domain's width.
	package var span: Double { domain.upperBound - domain.lowerBound }
	/// the range's width; negative on a reversed (vertical) axis.
	package var rangeSpan: Double { rangeEnd - rangeStart }

	package func position(of value: Double) -> Double {
		guard span > 0 else { return (rangeStart + rangeEnd) / 2 }
		let t = min(max((value - domain.lowerBound) / span, 0), 1)
		return rangeStart + t * rangeSpan
	}

	package func value(at position: Double) -> Double {
		guard rangeSpan != 0 else { return domain.lowerBound }
		let t = min(max((position - rangeStart) / rangeSpan, 0), 1)
		return domain.lowerBound + t * span
	}

	package func rawTicks(count: Int) -> [Double] {
		ChartTicks.ticks(min: domain.lowerBound, max: domain.upperBound, count: count)
	}
}

// MARK: - ChartLogScale

/// a continuous logarithmic axis: equal pixel distance per equal *ratio*.
///
/// `log(1) = 0`, `log(10) = 1`, `log(100) = 2` on a base-10 axis over
/// `1...1000`, so those anchors land at 0%, 33.3%, 66.7%, and 100% of the
/// range. a non-positive value has no logarithm: it clamps to the domain floor
/// (never NaN, never -infinity), which is the safe answer for an empty column
/// on a log chart.
package struct ChartLogScale: QuantitativeScale {
	package let base: Double
	package let domain: ClosedRange<Double>
	package let rangeStart: Double
	package let rangeEnd: Double
	/// `log_base` of the two domain endpoints, computed once.
	private let logFloor: Double
	private let logCeiling: Double

	package init(
		base: Double = 10,
		domain: ClosedRange<Double>,
		rangeStart: Double,
		rangeEnd: Double
	) {
		let requested = min(domain.lowerBound, domain.upperBound)...max(domain.lowerBound, domain.upperBound)
		let safeBase = (base.isFinite && base > 0 && base != 1) ? base : 10
		// a logarithm needs a strictly positive domain; the plan pins the floor
		// at 1e-9, so a caller that pins a zero or negative floor gets a log axis
		// over the smallest plottable magnitude instead of one of NaN positions.
		let floor = requested.lowerBound >= 1e-9 ? requested.lowerBound : 1e-9
		let ceiling = requested.upperBound > floor ? requested.upperBound : floor * 10
		self.base = safeBase
		self.domain = floor...ceiling
		self.rangeStart = rangeStart
		self.rangeEnd = rangeEnd
		self.logFloor = ChartMath.log(floor, base: safeBase)
		self.logCeiling = ChartMath.log(ceiling, base: safeBase)
	}

	package var baselineValue: Double { domain.lowerBound }

	package func position(of value: Double) -> Double {
		guard !value.isNaN else { return rangeStart }
		let clamped = min(max(value, domain.lowerBound), domain.upperBound)
		let span = logCeiling - logFloor
		guard span > 0 else { return (rangeStart + rangeEnd) / 2 }
		let t = (ChartMath.log(clamped, base: base) - logFloor) / span
		return rangeStart + min(max(t, 0), 1) * (rangeEnd - rangeStart)
	}

	package func value(at position: Double) -> Double {
		let span = logCeiling - logFloor
		guard span > 0, rangeEnd != rangeStart else { return domain.lowerBound }
		let t = min(max((position - rangeStart) / (rangeEnd - rangeStart), 0), 1)
		return ChartMath.pow(base, logFloor + t * span)
	}

	package func rawTicks(count: Int) -> [Double] {
		let floor = domain.lowerBound
		let ceiling = domain.upperBound
		guard floor > 0, ceiling > floor else { return [floor] }
		let decades = logCeiling - logFloor
		if base == 10, decades >= 2 {
			// wide span: one tick per power of ten. the 1e-9 nudge keeps an
			// endpoint like 1000 (whose log lands a hair below 3.0) in range.
			var powers: [Double] = []
			var exponent = Int((logFloor - 1e-9).rounded(.up))
			let last = Int((logCeiling + 1e-9).rounded(.down))
			while exponent <= last && powers.count < 64 {
				powers.append(ChartMath.pow10(exponent))
				exponent += 1
			}
			if powers.count >= 3 { return powers }
		}
		if base == 10 {
			// narrow span: the 1-2-5 ladder at each decade.
			var ladders: [Double] = []
			var exponent = ChartMath.decimalExponent(floor) - 1
			let last = ChartMath.decimalExponent(ceiling) + 1
			while exponent <= last && ladders.count < 64 {
				let decade = ChartMath.pow10(exponent)
				for mantissa in [1.0, 2.0, 5.0] {
					let tick = mantissa * decade
					if tick >= floor - 1e-9, tick <= ceiling + 1e-9, ladders.last != tick {
						ladders.append(tick)
					}
				}
				exponent += 1
			}
			return ladders
		}
		// a non-decimal base has only its own integer powers as natural ticks.
		var powers: [Double] = []
		let first = Int((logFloor - 1e-9).rounded(.up))
		let last = Int((logCeiling + 1e-9).rounded(.down))
		guard last - first <= 64 else { return [floor, ceiling] }
		var exponent = first
		while exponent <= last {
			powers.append(ChartMath.pow(base, Double(exponent)))
			exponent += 1
		}
		return powers.isEmpty ? [floor, ceiling] : powers
	}
}

// MARK: - ChartTimestampScale

/// a continuous utc-epoch-seconds axis — a linear axis over `Double` seconds
/// whose ticks land on human time boundaries (minutes, hours, days, weeks)
/// rather than on decimal nice numbers.
///
/// the domain is held in whole `UInt64` seconds (the house epoch type) and
/// widened to `Double` for the protocol; ticks are emitted as `Double` seconds
/// because every other scale speaks doubles. the baseline is the domain floor.
package struct ChartTimestampScale: QuantitativeScale {
	/// the axis domain in whole epoch seconds.
	package let epochDomain: ClosedRange<UInt64>
	package let domain: ClosedRange<Double>
	package let rangeStart: Double
	package let rangeEnd: Double

	package init(domain: ClosedRange<UInt64>, rangeStart: Double, rangeEnd: Double) {
		let lower = min(domain.lowerBound, domain.upperBound)
		let upper = max(domain.lowerBound, domain.upperBound)
		self.epochDomain = lower...upper
		self.domain = Double(lower)...Double(upper)
		self.rangeStart = rangeStart
		self.rangeEnd = rangeEnd
	}

	package var baselineValue: Double { domain.lowerBound }

	package func position(of value: Double) -> Double {
		let span = domain.upperBound - domain.lowerBound
		guard span > 0 else { return (rangeStart + rangeEnd) / 2 }
		let t = min(max((value - domain.lowerBound) / span, 0), 1)
		return rangeStart + t * (rangeEnd - rangeStart)
	}

	package func value(at position: Double) -> Double {
		let span = domain.upperBound - domain.lowerBound
		guard span > 0, rangeEnd != rangeStart else { return domain.lowerBound }
		let t = min(max((position - rangeStart) / (rangeEnd - rangeStart), 0), 1)
		return domain.lowerBound + t * span
	}

	package func rawTicks(count: Int) -> [Double] {
		let floor = domain.lowerBound
		let ceiling = domain.upperBound
		guard ceiling > floor else { return [floor] }
		let target = (ceiling - floor) / Double(max(count - 1, 1))
		guard let interval = Self.tickIntervals.first(where: { $0 >= target }) else {
			// more than a decade between ticks: decimal nice numbers read better
			// than a 5-year interval aligned to the epoch.
			return ChartTicks.ticks(min: floor, max: ceiling, count: count)
		}
		var ticks: [Double] = []
		var tick = (floor / interval).rounded(.up) * interval
		while tick <= ceiling + interval * 1e-9 && ticks.count < 256 {
			ticks.append(tick)
			tick += interval
		}
		return ticks
	}

	/// the tick ladder, in seconds: seconds, minutes, hours, days, weeks, and
	/// the month/year steps a chart axis actually labels.
	private static let tickIntervals: [Double] = [
		1, 2, 5, 10, 15, 30,
		60, 120, 300, 600, 900, 1_800,
		3_600, 7_200, 10_800, 21_600, 43_200,
		86_400, 172_800, 604_800, 1_209_600, 2_419_200,
		7_776_000, 15_552_000, 31_536_000,
		63_072_000, 157_680_000, 315_360_000,
	]
}

// MARK: - ChartBandedScale

/// a discrete band axis — d3 `scaleBand` geometry.
///
/// the range is cut into `n − paddingInner + 2·paddingOuter` equal steps; each
/// category owns one step, and its mark fills `step · (1 − paddingInner)` of
/// that step, centred. padding values are fractions of a step, exactly the d3
/// convention this replaces.
///
/// the range direction carries the orientation: `40...360` is a horizontal
/// axis (or a vertical one read top-to-bottom, first band at the top);
/// `360...40` reverses it. there is no separate vertical layout.
package struct ChartBandedScale: Sendable {
	/// the categories, in draw order.
	package let domain: [String]
	package let rangeStart: Double
	package let rangeEnd: Double
	package let paddingInner: Double
	package let paddingOuter: Double

	package init(
		domain: [String],
		rangeStart: Double,
		rangeEnd: Double,
		paddingInner: Double = 0.1,
		paddingOuter: Double = 0.05
	) {
		self.domain = domain
		self.rangeStart = rangeStart
		self.rangeEnd = rangeEnd
		self.paddingInner = min(max(paddingInner, 0), 1)
		self.paddingOuter = max(paddingOuter, 0)
	}

	package var bandCount: Int { domain.count }

	/// d3's step: `span / (n − inner + 2·outer)`.
	package var step: Double {
		guard bandCount > 0 else { return 0 }
		let denominator = Double(bandCount) - paddingInner + 2 * paddingOuter
		guard denominator > 0 else { return 0 }
		return (rangeEnd - rangeStart) / denominator
	}

	/// the width of one mark (the centred portion of its step).
	package var bandWidth: Double {
		guard bandCount > 0 else { return 0 }
		return step * (1 - paddingInner)
	}

	/// the category's position in the domain, first occurrence wins.
	package func index(of category: String) -> Int? {
		domain.firstIndex(of: category)
	}

	/// the band's leading edge — where a rect starts and a rule sits.
	package func position(of category: String) -> Double? {
		guard let index = index(of: category) else { return nil }
		return rangeStart + step * (paddingOuter + Double(index))
	}

	/// the band's centre — where a point, a line vertex, or a label sits.
	package func bandCenter(of category: String) -> Double? {
		guard let start = position(of: category) else { return nil }
		return start + bandWidth / 2
	}
}

// MARK: - ResolvedAxisScale

/// one resolved axis: a quantitative scale or a band scale, as a closed sum.
///
/// the enum is the seam that ends axis-kind branching: a mark layout
/// asks an axis for a plottable's coordinate and gets an optional back, so a
/// category on a quantitative axis (or a number on a band axis) is `nil` — a
/// mark that does not belong there simply is not drawn, rather than silently
/// landing at zero.
package enum ResolvedAxisScale: Sendable {
	case linear(ChartLinearScale)
	case logarithmic(ChartLogScale)
	case timestamp(ChartTimestampScale)
	case banded(ChartBandedScale)

	/// whether this axis is discrete.
	package var isBanded: Bool {
		if case .banded = self { return true }
		return false
	}

	/// the axis's numeric extent: the value domain on a quantitative axis, the
	/// `0…n−1` index domain on a band axis.
	package var numericDomain: ClosedRange<Double> {
		switch self {
		case .linear(let scale): return scale.domain
		case .logarithmic(let scale): return scale.domain
		case .timestamp(let scale): return scale.domain
		case .banded(let scale): return 0...Double(max(scale.bandCount - 1, 0))
		}
	}

	/// the plottable's coordinate on this axis, or `nil` when the datum's kind
	/// cannot be placed here.
	///
	/// a category resolves to its band **centre** (the datum's coordinate, the
	/// same thing a number's position is); a band's leading edge is
	/// ``ChartBandedScale/position(of:)``, which rect layout reads directly.
	package func position(of plottable: Plottable) -> Double? {
		switch self {
		case .linear(let scale):
			guard let value = plottable.numericValue else { return nil }
			return scale.position(of: value)
		case .logarithmic(let scale):
			guard let value = plottable.numericValue else { return nil }
			return scale.position(of: value)
		case .timestamp(let scale):
			guard let value = plottable.numericValue else { return nil }
			return scale.position(of: value)
		case .banded(let scale):
			guard case .category(let category) = plottable else { return nil }
			return scale.bandCenter(of: category)
		}
	}

	/// the value at a pixel coordinate, or `nil` on a band axis (a position
	/// resolves to no single category).
	package func value(at position: Double) -> Double? {
		switch self {
		case .linear(let scale): return scale.value(at: position)
		case .logarithmic(let scale): return scale.value(at: position)
		case .timestamp(let scale): return scale.value(at: position)
		case .banded: return nil
		}
	}

	/// the axis's ticks; a band axis has none.
	package func ticks(count: Int) -> [Double] {
		switch self {
		case .linear(let scale): return scale.ticks(count: count)
		case .logarithmic(let scale): return scale.ticks(count: count)
		case .timestamp(let scale): return scale.ticks(count: count)
		case .banded: return []
		}
	}
}

// MARK: - ChartTicks

/// nice numbers and tick thinning — Heckbert's algorithm, adapted from the
/// legacy renderer so a migrated chart's gridlines land on the same values.
package enum ChartTicks {
	/// round `x` to the nearest member of the 1-2-5 ladder at its own decade.
	///
	/// `round: true` picks the nearest of 1/2/5/10; `round: false` picks the
	/// smallest ladder member that covers `x`, which is what a *range* wants.
	package static func nice(_ x: Double, round: Bool) -> Double {
		guard x.isFinite, x > 0 else { return 1 }
		let exponent = ChartMath.decimalExponent(x)
		let decade = ChartMath.pow10(exponent)
		let fraction = x / decade
		let picked: Double
		if round {
			picked = fraction < 1.5 ? 1 : (fraction < 3 ? 2 : (fraction < 7 ? 5 : 10))
		} else {
			picked = fraction <= 1 ? 1 : (fraction <= 2 ? 2 : (fraction <= 5 ? 5 : 10))
		}
		return picked * decade
	}

	/// about `count` nice tick values covering `[lo, hi]`.
	///
	/// the endpoints are snapped outward to the tick spacing, so the returned
	/// list may extend past the domain; ``QuantitativeScale/ticks(count:explicit:)``
	/// filters it back down.
	package static func ticks(min lo: Double, max hi: Double, count: Int = 5) -> [Double] {
		guard lo.isFinite, hi.isFinite, lo < hi else {
			return lo.isFinite ? [lo] : []
		}
		let range = nice(hi - lo, round: false)
		let spacing = nice(range / Double(max(count - 1, 1)), round: true)
		let first = (lo / spacing).rounded(.down) * spacing
		let last = (hi / spacing).rounded(.up) * spacing
		var values: [Double] = []
		var value = first
		var emitted = 0
		while value <= last + spacing * 0.5 && emitted < 1_000 {
			values.append((value * 1_000).rounded() / 1_000)
			value += spacing
			emitted += 1
		}
		return values
	}

	/// the indices of `count` labels to keep when they are drawn across
	/// `availablePixels` and each needs `minSlotPixels` of breathing room.
	///
	/// index 0 always survives (the axis starts labelled), then every `stride`th
	/// label, with `stride = ceil(count / floor(available / minSlot))` clamped
	/// to 1. a stride computed that way guarantees consecutive kept labels are
	/// at least `minSlotPixels` apart, so the caller never has to re-check
	/// overlap.
	package static func thinIndices(
		count: Int,
		availablePixels: Double,
		minSlotPixels: Double
	) -> [Int] {
		guard count > 0 else { return [] }
		guard count > 1,
			availablePixels.isFinite, minSlotPixels.isFinite,
			availablePixels > 0, minSlotPixels > 0
		else { return [0] }
		let capacity = (availablePixels / minSlotPixels).rounded(.down)
		guard capacity >= 1 else { return [0] }
		let stride = max(1, Int((Double(count) / capacity).rounded(.up)))
		var indices: [Int] = []
		var index = 0
		while index < count {
			indices.append(index)
			index += stride
		}
		return indices
	}
}

// MARK: - ChartValueFormat

/// tick and tooltip label text, in the en-US / UTC style the legacy formatter
/// emitted — the mobile audit measures painted widths, so the abbreviations do
/// not change.
///
/// the returned string is plain text: escaping belongs to the emitter that
/// places it in a text node, exactly once, so a currency code cannot smuggle
/// markup in twice.
package enum ChartValueFormat {
	/// format a numeric value for an axis label.
	package static func format(_ value: Double, style: AxisLabelFormat) -> String {
		switch style {
		case .hidden:
			return ""
		case .integer:
			return trim(ChartMath.fixedString(value, decimals: 0))
		case .decimal(let places):
			return trim(ChartMath.fixedString(value, decimals: max(places, 0)))
		case .percent:
			// a fraction renders as percent: 0.42 → 42%.
			return trim(ChartMath.fixedString(value * 100, decimals: 0)) + "%"
		case .currency(let code):
			return "\(code) " + trim(ChartMath.fixedString(value, decimals: 0))
		case .numberCompact:
			return compact(value)
		case .automatic:
			return automatic(value)
		case .timestampShort, .timestampMonthYear, .timestampWeekday, .timestampHourMinute:
			return formatTimestamp(seconds(from: value), style: style)
		}
	}

	/// format a utc epoch-second instant for a timestamp axis.
	///
	/// `Jan 5`, `Jan 2026`, `Mon`, `14:30` — english three-letter abbreviations,
	/// zero-padded clock fields, proleptic gregorian dates.
	package static func formatTimestamp(_ seconds: UInt64, style: AxisLabelFormat) -> String {
		switch style {
		case .hidden:
			return ""
		case .timestampWeekday:
			return weekdayNames[civil(fromDays: dayNumber(seconds)).weekday]
		case .timestampMonthYear:
			let date = civil(fromDays: dayNumber(seconds))
			return "\(monthNames[date.month - 1]) \(date.year)"
		case .timestampHourMinute:
			let secondOfDay = Int(seconds % 86_400)
			return twoDigits(secondOfDay / 3_600) + ":" + twoDigits((secondOfDay % 3_600) / 60)
		case .timestampShort:
			let date = civil(fromDays: dayNumber(seconds))
			return "\(monthNames[date.month - 1]) \(date.day)"
		default:
			return format(Double(seconds), style: style)
		}
	}

	// MARK: - numeric helpers

	/// `12_400` → `12.4k`, `1_500_000` → `1.5M`, `2e9` → `2B`.
	private static func compact(_ value: Double) -> String {
		let magnitude = abs(value)
		let suffix: String
		let scaled: Double
		if magnitude >= 1_000_000_000 {
			suffix = "B"
			scaled = value / 1_000_000_000
		} else if magnitude >= 1_000_000 {
			suffix = "M"
			scaled = value / 1_000_000
		} else if magnitude >= 1_000 {
			suffix = "k"
			scaled = value / 1_000
		} else {
			return automatic(value)
		}
		let text = trim(ChartMath.fixedString(scaled, decimals: 1))
		// a value just under the next unit rounds to `1000k` / `1000M`; promote
		// to the next suffix so `999_999` reads `1M` instead of `1000k`.
		if text == "1000" || text == "-1000" {
			switch suffix {
			case "k": return trim(ChartMath.fixedString(value / 1_000_000, decimals: 1)) + "M"
			case "M": return trim(ChartMath.fixedString(value / 1_000_000_000, decimals: 1)) + "B"
			default: break
			}
		}
		return text + suffix
	}

	/// the unasked-for style: compact above 9,999, integer when whole below
	/// that, otherwise two decimals — the legacy renderer's default, with the
	/// compact tail keeping a donut hole's total short.
	private static func automatic(_ value: Double) -> String {
		if abs(value) >= 10_000 { return compact(value) }
		if value.rounded() == value && abs(value) < 1e15 {
			return trim(ChartMath.fixedString(value, decimals: 0))
		}
		return trim(ChartMath.fixedString(value, decimals: 2))
	}

	/// strip trailing fraction zeros: `1.50` → `1.5`, `100.00` → `100`.
	private static func trim(_ text: String) -> String {
		guard text.contains(".") else { return text }
		var trimmed = text
		while trimmed.hasSuffix("0") { trimmed.removeLast() }
		if trimmed.hasSuffix(".") { trimmed.removeLast() }
		return trimmed
	}

	// MARK: - civil dates

	private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	/// monday = 0, matching the civil algorithm below.
	private static let weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

	private struct CivilDate {
		let year: Int
		let month: Int
		let day: Int
		/// 0 = monday.
		let weekday: Int
	}

	/// whole days since 1970-01-01, clamped far past any plausible chart datum
	/// so a hostile `UInt64` cannot overflow `Int` on a 32-bit wasm target.
	private static func dayNumber(_ seconds: UInt64) -> Int {
		Int(min(seconds / 86_400, 100_000_000))
	}

	/// a utc instant into the double a timestamp formatter expects.
	private static func seconds(from value: Double) -> UInt64 {
		guard value.isFinite, value > 0 else { return 0 }
		if value >= Double(UInt64.max) { return UInt64.max }
		return UInt64(value)
	}

	private static func twoDigits(_ value: Int) -> String {
		value < 10 ? "0" + String(value) : String(value)
	}

	/// days-since-1970-01-01 → (year, month, day, weekday), howard hinnant's
	/// `civil_from_days`: proleptic gregorian, exact for every `Int` day.
	///
	/// 1970-01-01 was a thursday, so `weekday = (days + 3) mod 7` with
	/// monday = 0 gives `Thu` for day zero.
	private static func civil(fromDays days: Int) -> CivilDate {
		let shifted = days + 719_468
		let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
		let dayOfEra = shifted - era * 146_097
		let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
		let year = yearOfEra + era * 400
		let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
		let monthPrime = (5 * dayOfYear + 2) / 153
		let day = dayOfYear - (153 * monthPrime + 2) / 5 + 1
		let month = monthPrime < 10 ? monthPrime + 3 : monthPrime - 9
		let gregorianYear = month <= 2 ? year + 1 : year
		let weekday = ((days + 3) % 7 + 7) % 7
		return CivilDate(year: gregorianYear, month: month, day: day, weekday: weekday)
	}
}
