import WebUIWire

// MARK: - the chart engine's arithmetic
//
// the trigonometry, the logarithms and the exact decimal rounding this engine
// used to carry moved into `WebUIWire`'s `WebUIMath`/`NumberFormat` in n4a.
// the canvas rotation factory and the spreadsheet's `SQRT` need the same
// functions, and three copies of a Taylor series are three chances for the
// host and an island to disagree about a bit. this enum keeps the chart-facing
// spelling the scale renderer already calls; every entry point is a one-line
// delegate, and `Tests/WebUITests/ChartScaleEngineTests.swift` still pins the
// chart's own behaviour against libm.

package enum ChartMath {

	// MARK: - decimal rounding

	/// `value` rounded to `decimals` fraction digits, ties to even, on the
	/// value's exact binary digits.
	package static func fixed(_ value: Double, decimals: Int) -> Double {
		NumberFormat.rounded(value, decimals: decimals)
	}

	/// `fixed`, rendered as decimal text: whole digits, a point, and exactly
	/// `decimals` fraction digits (no exponent, no locale, no grouping).
	package static func fixedString(_ value: Double, decimals: Int) -> String {
		NumberFormat.fixed(value, decimals: decimals)
	}

	// MARK: - trigonometry

	/// `sin`, by range reduction and a Taylor series on `[0, π/2]`.
	package static func sin(_ x: Double) -> Double {
		WebUIMath.sine(x)
	}

	/// `cos`, as `sin` shifted a quarter turn.
	package static func cos(_ x: Double) -> Double {
		WebUIMath.cosine(x)
	}

	// MARK: - logarithms & exponentials

	/// the natural logarithm.
	package static func ln(_ x: Double) -> Double {
		WebUIMath.logarithm(x)
	}

	/// `log(value, base)` as the ratio of two natural logarithms.
	///
	/// a base of 1 or a non-positive base has no logarithm; the result is NaN
	/// rather than an infinity that would poison a scale's range.
	package static func log(_ value: Double, base: Double) -> Double {
		guard base.isFinite, base > 0, base != 1 else { return .nan }
		return WebUIMath.logarithm(value) / WebUIMath.logarithm(base)
	}

	/// `e^x`, by reduction and a Taylor series with an exact binary scale.
	package static func exp(_ x: Double) -> Double {
		WebUIMath.exponential(x)
	}

	/// `base^exponent` for a positive base, as `exp(exponent · ln(base))`.
	package static func pow(_ base: Double, _ exponent: Double) -> Double {
		WebUIMath.power(base, exponent)
	}

	// MARK: - decimal decades

	/// `floor(log10(x))` for a positive `x`, by counting decimal digits — exact
	/// at powers of ten, where a libm `log10` can floor one step off.
	package static func decimalExponent(_ x: Double) -> Int {
		NumberFormat.decimalExponent(x)
	}

	/// `10^exponent` by repeated multiplication — exact for every exponent a
	/// tick ladder uses (|exponent| ≤ 22 is representable exactly).
	package static func pow10(_ exponent: Int) -> Double {
		NumberFormat.pow10(exponent)
	}
}
