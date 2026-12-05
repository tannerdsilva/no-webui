// MARK: - deterministic, foundation-free chart arithmetic
//
// the chart engine runs in two places that share no libc: the host process and
// an embedded wasm island. `Double`'s `+ - * /` and `.squareRoot()` are
// stdlib; `sin`, `cos`, `log`, and `exp` are not — they live in the platform's
// libm, which embedded wasm does not link. this file replaces the four the
// scale engine needs with deterministic series, so the same input produces the
// same bits on every host and inside the island.
//
// no foundation, darwin, or glibc import is allowed here: the target builds
// for `wasm32-unknown-none-wasm` with `-enable-experimental-feature Embedded`,
// where those modules do not exist.
//
// accuracy is a contract, not an aspiration: `sin`/`cos` stay within 1e-14 of
// libm across a full turn, `ln`/`log` within 1e-13 across 1e-9…1e12 for bases
// 2, e, and 10. `Tests/WebUITests/ChartScaleEngineTests.swift` diffs every
// function against libm and fails when the margin moves.

// MARK: - ChartMath

/// the chart engine's arithmetic: exact decimal rounding plus the handful of
/// transcendental functions the scale engine needs.
package enum ChartMath {

	// MARK: - decimal rounding

	/// a decimal value scaled to an integer unit count, with the sign split
	/// out so a rounded-to-zero negative renders as plain `0`, never `-0`.
	private struct ScaledDecimal {
		let negative: Bool
		let units: UInt64
		let places: Int
	}

	/// round `value` to `decimals` fraction digits, ties to even, on the
	/// value's **exact binary digits** — the same result `String(format:
	/// "%.*f")` produces, without the printf.
	///
	/// rounding the exact value (not `value * 10^d`) is what makes `1.05` at
	/// one decimal round to `1.1`: the stored double is a hair above the
	/// decimal midpoint. NaN and infinity pass through unchanged, `-0.001` at
	/// zero decimals becomes `+0`, and a subnormal rounds to zero.
	package static func fixed(_ value: Double, decimals: Int) -> Double {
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

	/// `fixed`, rendered as decimal text: whole digits, a point, and exactly
	/// `decimals` fraction digits (no exponent, no locale, no grouping).
	///
	/// `fixed` alone cannot spell a label — `String(1000.0)` is `"1000.0"` and
	/// `String(1e20)` is scientific notation — so the formatter reads this
	/// instead. a value beyond 64-bit integer range falls back to `String`.
	package static func fixedString(_ value: Double, decimals: Int) -> String {
		if value.isNaN { return "nan" }
		if value.isInfinite { return value > 0 ? "inf" : "-inf" }
		let places = min(max(decimals, 0), 17)
		guard let scaled = scaledDecimal(value, places: places) else {
			return String(value)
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

	// MARK: - trigonometry

	/// `sin`, via range reduction to `[0, π]` and a Taylor series on `[0, π/2]`.
	/// matches libm to ~1e-16 across a full turn; infinity and NaN yield NaN.
	package static func sin(_ x: Double) -> Double {
		guard x.isFinite else { return .nan }
		var reduced = x.truncatingRemainder(dividingBy: 2 * Double.pi)
		if reduced > Double.pi {
			reduced -= 2 * Double.pi
		} else if reduced < -Double.pi {
			reduced += 2 * Double.pi
		}
		let positive = reduced >= 0
		let magnitude = positive ? reduced : -reduced
		let series = magnitude <= Double.pi / 2
			? sinSeries(magnitude)
			: sinSeries(Double.pi - magnitude)
		return positive ? series : -series
	}

	/// `cos`, as `sin` shifted a quarter turn.
	package static func cos(_ x: Double) -> Double {
		sin(x + Double.pi / 2)
	}

	private static func sinSeries(_ x: Double) -> Double {
		var term = x
		var sum = x
		let squared = x * x
		for n in 1...24 {
			term *= -squared / Double((2 * n) * (2 * n + 1))
			sum += term
			if abs(term) < 1e-19 { break }
		}
		return sum
	}

	// MARK: - logarithms & exponentials

	/// `ln 2` to the last bit a double can carry.
	private static let ln2 = 0.693147180559945309417232121458176568

	/// the natural logarithm, by decomposing the double into `m · 2^e` with
	/// `m ∈ [1, √2]` and summing `2·atanh(z)` for `z = (m−1)/(m+1) ≤ 0.172`.
	///
	/// `ln(0)` is `-infinity` (the mathematical limit, and what an axis
	/// formatter can still print); a negative argument is `NaN`.
	package static func ln(_ x: Double) -> Double {
		if x.isNaN || x < 0 { return .nan }
		if x == 0 { return -.infinity }
		if x == .infinity { return .infinity }
		let bits = x.bitPattern
		let exponentField = Int((bits >> 52) & 0x7FF)
		var mantissa: Double
		var exponent: Int
		if exponentField == 0 {
			// subnormal: lift into the normal range, then correct the exponent.
			let lifted = x * 0x1p64
			mantissa = significand(of: lifted.bitPattern)
			exponent = Int((lifted.bitPattern >> 52) & 0x7FF) - 1023 - 64
		} else {
			mantissa = significand(of: bits)
			exponent = exponentField - 1023
		}
		if mantissa > 1.4142135623730951 {
			mantissa /= 2
			exponent += 1
		}
		return lnSeries((mantissa - 1) / (mantissa + 1)) + Double(exponent) * ln2
	}

	/// the mantissa of an IEEE-754 double bit pattern, normalized to `[1, 2)`.
	private static func significand(of bits: UInt64) -> Double {
		Double(bitPattern: (bits & 0x000F_FFFF_FFFF_FFFF) | 0x3FF0_0000_0000_0000)
	}

	/// `2 · (z + z³/3 + z⁵/5 + …)`; converges in ≤ 20 terms for `|z| ≤ 0.172`.
	private static func lnSeries(_ z: Double) -> Double {
		let squared = z * z
		var term = z
		var sum = z
		var denominator = 3.0
		for _ in 0..<20 {
			term *= squared
			let add = term / denominator
			sum += add
			if abs(add) < 1e-18 { break }
			denominator += 2
		}
		return 2 * sum
	}

	/// `log(value, base)` as the ratio of two natural logarithms.
	///
	/// a base of 1 or a non-positive base has no logarithm; the result is NaN
	/// rather than an infinity that would poison a scale's range.
	package static func log(_ value: Double, base: Double) -> Double {
		guard base.isFinite, base > 0, base != 1 else { return .nan }
		return ln(value) / ln(base)
	}

	/// `e^x`, by reduction to `x = k·ln2 + r` with `|r| ≤ ln2/2`, a Taylor
	/// series on `r`, and an exact power-of-two scale of the result.
	package static func exp(_ x: Double) -> Double {
		if x.isNaN { return .nan }
		if x == .infinity { return .infinity }
		if x == -.infinity { return 0 }
		if x > 709.782712893384 { return .infinity }
		if x < -745.1332191019412 { return 0 }
		let steps = (x / ln2).rounded(.toNearestOrEven)
		let remainder = x - steps * ln2
		var term = 1.0
		var sum = 1.0
		for n in 1...20 {
			term *= remainder / Double(n)
			sum += term
			if abs(term) < 1e-18 * abs(sum) { break }
		}
		return Double(sign: sum < 0 ? .minus : .plus, exponent: Int(steps), significand: abs(sum))
	}

	/// `base^exponent` for a positive base, as `exp(exponent · ln(base))`.
	///
	/// a negative base with a fractional exponent has no real value, so it is
	/// NaN; `0^0` is 1 by the usual convention, and `0^positive` is 0.
	package static func pow(_ base: Double, _ exponent: Double) -> Double {
		if base.isNaN || exponent.isNaN { return .nan }
		if exponent == 0 { return 1 }
		if base < 0 { return .nan }
		if base == 0 { return exponent > 0 ? 0 : .infinity }
		return exp(exponent * ln(base))
	}

	// MARK: - decimal decades

	/// `floor(log10(x))` for a positive `x`, by counting decimal digits — exact
	/// at powers of ten, where a libm `log10` can floor one step off.
	package static func decimalExponent(_ x: Double) -> Int {
		guard x.isFinite, x > 0 else { return 0 }
		var exponent = 0
		var value = x
		if value >= 1 {
			while value >= 10 {
				value /= 10
				exponent += 1
			}
		} else {
			while value < 1 {
				value *= 10
				exponent -= 1
			}
		}
		return exponent
	}

	/// `10^exponent` by repeated multiplication — exact for every exponent a
	/// tick ladder uses (|exponent| ≤ 22 is representable exactly).
	package static func pow10(_ exponent: Int) -> Double {
		var result = 1.0
		if exponent >= 0 {
			for _ in 0..<exponent { result *= 10 }
		} else {
			for _ in 0..<(-exponent) { result /= 10 }
		}
		return result
	}
}
