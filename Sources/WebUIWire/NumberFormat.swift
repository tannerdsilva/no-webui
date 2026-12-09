// MARK: - deterministic, foundation-free number formatting
//
// the chart axis formatter and any server-rendered label need the same
// decimal text on the host and inside an embedded island. `String(format:)`
// and `NumberFormatter` are Foundation (and the former pulls locale tables
// the embedded runtime omits), so the rounding and spelling live here: one
// implementation, no locale, no grouping except the explicit `grouped` door.
//
// the rounding rule is uniform and documented:
//
//   - half to even, applied to the value's **exact binary digits** (not to
//     `value * 10^d`, whose product carries its own error). that is the rule
//     `String(format: "%.*f")` implements, so `1.05` at one decimal is `1.1`
//     and `1.15` at one decimal is `1.1` — the stored doubles sit on opposite
//     sides of the decimal midpoint, and the formatter honours the stored
//     value rather than the decimal the source text suggested.
//   - a negative magnitude that rounds to zero renders without a sign
//     (`-0.001` at zero decimals is `0`, never `-0`).
//   - `NaN` spells `nan` and the infinities spell `inf`/`-inf` — the chart
//     engine's label vocabulary, not a locale's.
//   - `decimals` is clamped to `0...17`; beyond 17 a double has no decimal
//     fraction left to show, and a negative request is `0`.
//   - a magnitude beyond the 64-bit scaled range has no exact unit count, so
//     `fixed` falls back to Swift's shortest round-trip spelling
//     (`String(value)`), which may be exponential. callers that need a
//     non-exponential spelling of such a value should use `scientific`.

public enum NumberFormat {

	// MARK: - numeric rounding

	/// `value` rounded to `decimals` fraction digits, ties to even, on the
	/// value's exact binary digits.
	///
	/// the same result `String(format: "%.*f")` produces, without printf.
	/// `NaN` and the infinities pass through unchanged.
	@inline(never)
	public static func rounded(_ value: Double, decimals: Int) -> Double {
		guard value.isFinite else { return value }
		if decimals < 0 {
			guard decimals >= -300 else { return value }
			let step = pow10(-decimals)
			return (value / step).rounded(.toNearestOrEven) * step
		}
		guard decimals <= 17 else { return value }
		guard let scaled = scaledDecimal(value, places: decimals) else {
			let step = pow10(decimals)
			return (value * step).rounded(.toNearestOrEven) / step
		}
		guard scaled.units != 0 else { return 0 }
		let magnitude = Double(scaled.units) / pow10(scaled.places)
		return scaled.negative ? -magnitude : magnitude
	}

	// MARK: - fixed decimal text

	/// `rounded`, rendered as decimal text: whole digits, a point, and exactly
	/// `decimals` fraction digits (no exponent, no locale, no grouping).
	///
	/// `rounded` alone cannot spell a label — `String(1000.0)` is `"1000.0"`
	/// and `String(1e20)` is scientific notation — so the formatter reads this
	/// instead. `nan`/`inf`/`-inf` are the non-finite spellings; a magnitude
	/// beyond the 64-bit scaled range falls back to `String(value)` and is the
	/// one case where an exponent can appear.
	@inline(never)
	public static func fixed(_ value: Double, decimals: Int) -> String {
		if value.isNaN { return "nan" }
		if value.isInfinite { return value > 0 ? "inf" : "-inf" }
		let places = clampDecimals(decimals)
		guard let scaled = scaledDecimal(value, places: places) else {
			return String(value)
		}
		return spell(scaled)
	}

	/// `1,234,567.89`: `fixed` with a comma every three integer digits.
	///
	/// grouping applies to a plain decimal spelling only. a non-finite value,
	/// or the `String(value)` fallback for an out-of-range magnitude, is
	/// returned unchanged — inserting commas into `1e+20` would not make it a
	/// grouped decimal, it would make it wrong.
	@inline(never)
	public static func grouped(_ value: Double, decimals: Int) -> String {
		let text = fixed(value, decimals: decimals)
		guard isPlainDecimal(text) else { return text }
		var sign = ""
		var body = text
		if body.hasPrefix("-") {
			sign = "-"
			body.removeFirst()
		}
		let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
		return sign + groupDigits(String(parts[0])) + (parts.count > 1 ? "." + parts[1] : "")
	}

	/// `0.1234` at two decimals → `"12.34%"`: the value scaled by 100, then
	/// `fixed`, with a trailing percent sign. `nan%`, `inf%` and `-inf%` are
	/// the non-finite spellings.
	@inline(never)
	public static func percent(_ value: Double, decimals: Int) -> String {
		fixed(value * 100, decimals: decimals) + "%"
	}

	/// `1.23e+05`: one mantissa digit, a point, `decimals` fraction digits,
	/// then `e` and a signed exponent with at least two digits.
	///
	/// the exponent is `floor(log10(|value|))` by decimal counting (exact at
	/// powers of ten), and the mantissa is rounded half to even at `decimals`
	/// places. a carry out of the mantissa (`9.99` at two decimals) bumps the
	/// exponent: `9.996` at two decimals is `1.00e+00`.
	///
	/// edges: zero is `0` plus the fraction and `e+00`; `NaN`/infinities are
	/// the same spellings `fixed` uses; a subnormal keeps its (rounded)
	/// magnitude and a full-length negative exponent.
	@inline(never)
	public static func scientific(_ value: Double, decimals: Int) -> String {
		if value.isNaN { return "nan" }
		if value.isInfinite { return value > 0 ? "inf" : "-inf" }
		let places = clampDecimals(decimals)
		let negative = value.sign == .minus
		let magnitude = negative ? -value : value
		if magnitude == 0 {
			return "0" + fractionSuffix(places) + "e+00"
		}
		var exponent = decimalExponent(magnitude)
		var mantissa = magnitude
		if exponent > 0 {
			for _ in 0..<exponent { mantissa /= 10 }
		} else if exponent < 0 {
			for _ in 0..<(-exponent) { mantissa *= 10 }
		}
		guard let scaled = scaledDecimal(mantissa, places: places) else {
			return (negative ? "-" : "") + String(magnitude) + "e+00"
		}
		let ten = UInt64(pow10(places))
		var units = scaled.units
		if units >= ten * 10 {
			units /= 10
			exponent += 1
		}
		let whole = units / ten
		let fraction = units % ten
		var text = String(whole)
		if places > 0 {
			var digits = String(fraction)
			while digits.count < places { digits = "0" + digits }
			text += "." + digits
		}
		return (negative ? "-" : "") + text + "e" + exponentText(exponent)
	}

	// MARK: - decimal decades

	/// `floor(log10(x))` for a positive `x`, by counting decimal digits — exact
	/// at powers of ten, where a libm `log10` can floor one step off.
	@inline(never)
	public static func decimalExponent(_ value: Double) -> Int {
		guard value.isFinite, value > 0 else { return 0 }
		var exponent = 0
		var scaled = value
		if scaled >= 1 {
			while scaled >= 10 {
				scaled /= 10
				exponent += 1
			}
		} else {
			while scaled < 1 {
				scaled *= 10
				exponent -= 1
			}
		}
		return exponent
	}

	/// `10^exponent` by repeated multiplication — exact for every exponent a
	/// tick ladder uses (|exponent| ≤ 22 is representable exactly).
	@inline(never)
	public static func pow10(_ exponent: Int) -> Double {
		var result = 1.0
		if exponent >= 0 {
			for _ in 0..<exponent { result *= 10 }
		} else {
			for _ in 0..<(-exponent) { result /= 10 }
		}
		return result
	}

	// MARK: - internals

	/// a decimal value scaled to an integer unit count, with the sign split
	/// out so a rounded-to-zero negative renders as plain `0`, never `-0`.
	private struct ScaledDecimal {
		let negative: Bool
		let units: UInt64
		let places: Int
	}

	private static func clampDecimals(_ decimals: Int) -> Int {
		min(max(decimals, 0), 17)
	}

	private static func spell(_ scaled: ScaledDecimal) -> String {
		guard scaled.units != 0 else {
			return scaled.places > 0 ? "0" + fractionSuffix(scaled.places) : "0"
		}
		let ten = UInt64(pow10(scaled.places))
		let whole = scaled.units / ten
		let fraction = scaled.units % ten
		var text = String(whole)
		if scaled.places > 0 {
			var digits = String(fraction)
			while digits.count < scaled.places { digits = "0" + digits }
			text += "." + digits
		}
		return scaled.negative ? "-" + text : text
	}

	private static func fractionSuffix(_ places: Int) -> String {
		guard places > 0 else { return "" }
		var out = "."
		for _ in 0..<places { out += "0" }
		return out
	}

	/// `value · 10^places` as an exact integer unit count.
	///
	/// the double is `m · 2^e` exactly, so `value · 10^d = (m · 5^d) · 2^(e+d)`:
	/// the multiply is integer, and the divide rounds half to even with integer
	/// arithmetic. `nil` means the magnitude outran 64 bits — caller falls back
	/// to floating rounding.
	private static func scaledDecimal(_ value: Double, places: Int) -> ScaledDecimal? {
		guard value.isFinite else { return nil }
		guard value != 0 else { return ScaledDecimal(negative: false, units: 0, places: places) }
		let negative = value.sign == .minus
		let magnitude = negative ? -value : value
		let bits = magnitude.bitPattern
		var mantissa: UInt64 = bits & 0x000F_FFFF_FFFF_FFFF
		let exponentField = Int((bits >> 52) & 0x7FF)
		let exponent: Int
		if exponentField == 0 {
			exponent = -1074
		} else {
			mantissa |= 1 << 52
			exponent = exponentField - 1075
		}
		var numerator = mantissa
		for _ in 0..<places {
			let (product, overflow) = numerator.multipliedReportingOverflow(by: 5)
			if overflow { return nil }
			numerator = product
		}
		let shift = exponent + places
		var units: UInt64
		if shift >= 0 {
			var shifted = numerator
			var remaining = shift
			while remaining > 0 {
				if shifted > UInt64.max >> 1 { return nil }
				shifted <<= 1
				remaining -= 1
			}
			units = shifted
		} else {
			let down = -shift
			if down >= 64 {
				units = 0
			} else {
				let divisor = UInt64(1) << down
				let quotient = numerator / divisor
				let remainder = numerator % divisor
				var rounded = quotient
				if remainder != 0 {
					let doubled = remainder << 1
					if doubled > divisor {
						rounded += 1
					} else if doubled == divisor && rounded & 1 == 1 {
						rounded += 1
					}
				}
				units = rounded
			}
		}
		return ScaledDecimal(negative: negative && units != 0, units: units, places: places)
	}

	private static func isPlainDecimal(_ text: String) -> Bool {
		var sawDigit = false
		for character in text {
			if character == "-" && !sawDigit { continue }
			if character == "." { continue }
			guard let ascii = character.asciiValue, ascii >= 48, ascii <= 57 else { return false }
			sawDigit = true
		}
		return sawDigit
	}

	private static func groupDigits(_ digits: String) -> String {
		var out = ""
		out.reserveCapacity(digits.count + digits.count / 3)
		let characters = Array(digits)
		for (index, character) in characters.enumerated() {
			if index > 0 && (characters.count - index) % 3 == 0 {
				out.append(",")
			}
			out.append(character)
		}
		return out
	}

	private static func exponentText(_ exponent: Int) -> String {
		let sign = exponent < 0 ? "-" : "+"
		let magnitude = exponent < 0 ? -exponent : exponent
		var digits = String(magnitude)
		while digits.count < 2 { digits = "0" + digits }
		return sign + digits
	}
}
