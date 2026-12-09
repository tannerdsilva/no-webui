// MARK: - deterministic, foundation-free arithmetic
//
// the framework runs its arithmetic in two places that share no libm: the host
// process and an embedded wasm island. `Double`'s `+ - * /` and `squareRoot()`
// are stdlib; `sin`, `cos`, `log`, `atan2` and `exp` are not — they live in the
// platform's libm, which the embedded wasm SDK does not link. this file is the
// one implementation both sides call, so the same input produces the same
// bits on every host and inside every island.
//
// no `Foundation`, `Darwin` or `Glibc` import is allowed here: the target
// builds for `wasm32-unknown-none-wasm` with `-enable-experimental-feature
// Embedded`, where those modules do not exist. only stdlib `Double` arithmetic
// and the Swift standard library's rounding helpers are used.
//
// accuracy is a contract, not an aspiration:
//
//   squareRoot   correctly rounded to within 1 ulp (Newton, bit-hack seed)
//   sine/cosine  within 1e-15 of libm across a full turn
//   tangent      sin/cos; the quotient's own error near a pole is unbounded
//   arcTangent2  within 2e-15 of libm on every finite quadrant
//   exponential  within 1e-14 relative across the normal range
//   logarithm    within 1e-14 relative across 1e-9…1e12
//
// `Tests/WebUITests/WebUIMathAndCodecTests.swift` pins those margins on fixed
// vectors. the domain edges are documented on each entry point and tested — a
// caller never gets a silently clamped value it did not ask for.
//
// every entry point is `@inline(never)`: the embedded cross-build inlines a
// public body into its caller, and `CanvaShape.bounds` maps every shape through
// the rotation factory — inlining `sine` there measured +740 B in each of five
// `CanvaScene` methods (+3.7 kb on the canva island). one shared body is both
// the smaller artifact and the one implementation this module exists to be.

// MARK: - WebUIMath

/// the framework's arithmetic: the transcendental functions the chart scale
/// engine, the canvas rotation factory and the spreadsheet formula engine
/// need, implemented without libm so host and wasm agree bit for bit.
public enum WebUIMath {

	// MARK: - square root

	/// the square root of a non-negative value, by Newton–Raphson.
	///
	/// the seed comes from the IEEE-754 exponent bit hack (a half-exponent
	/// shift), so the iteration starts within a few ulps and converges
	/// quadratically; the loop stops when the next iterate is the same double.
	/// a subnormal is lifted by `2^64` first, because Newton on a value whose
	/// exponent is at the very bottom of the range would spend a thousand
	/// halvings finding the magnitude.
	///
	/// domain edges:
	/// - `0` (either sign) → `0`
	/// - `+infinity` → `+infinity`
	/// - any negative value, `-infinity` included → `NaN` (no real root; this
	///   is the one documented out-of-domain answer, never a clamp to zero)
	/// - `NaN` → `NaN`
	@inline(never)
	public static func squareRoot(_ value: Double) -> Double {
		if value.isNaN { return .nan }
		if value == .infinity { return .infinity }
		guard value > 0 else { return value == 0 ? 0 : .nan }

		var scaled = value
		var scale = 1.0
		if value < Double.leastNormalMagnitude {
			scaled = value * 0x1p64
			scale = 0x1p32
		}
		var guess = Double(bitPattern: (scaled.bitPattern >> 1) + 0x1FF8_0000_0000_0000)
		for _ in 0..<12 {
			let next = (guess + scaled / guess) / 2
			if next == guess { break }
			guess = next
		}
		return guess / scale
	}

	// MARK: - powers

	/// `base` raised to `exponent`, as `exp(exponent · ln(base))`.
	///
	/// domain edges, matching the chart scale engine's contract:
	/// - `exponent == 0` → `1` (including `0^0`, the usual convention)
	/// - a negative base with a fractional exponent → `NaN` (no real value)
	/// - `0^positive` → `0`
	/// - `0^negative` → `+infinity`
	/// - `NaN` in either argument → `NaN`
	@inline(never)
	public static func power(_ base: Double, _ exponent: Double) -> Double {
		if base.isNaN || exponent.isNaN { return .nan }
		if exponent == 0 { return 1 }
		if base < 0 { return .nan }
		if base == 0 { return exponent > 0 ? 0 : .infinity }
		return exponential(exponent * logarithm(base))
	}

	// MARK: - trigonometry

	/// `sin`, by range reduction to `[-π, π]` and a Taylor series on `[0, π/2]`.
	///
	/// the reduction is exact for the test vectors; a magnitude beyond
	/// `2^53` loses fractional bits before the reduction runs, so the answer
	/// stays deterministic but is no longer a meaningful angle. infinity and
	/// NaN yield `NaN` (they have no phase).
	@inline(never)
	public static func sine(_ radians: Double) -> Double {
		guard radians.isFinite else { return .nan }
		let twoPi = 2 * Double.pi
		var reduced = radians
		if reduced > twoPi || reduced < -twoPi {
			// truncate toward zero, then subtract the whole turns. this is a
			// wasm `f64.trunc`; `truncatingRemainder` would link libm's `fmod`,
			// which measured +540 B on every island that rotates a canvas.
			// beyond 2^53 the double has no fractional bits left, so the
			// reduction is deterministic but no longer a meaningful angle.
			let turns = (reduced / twoPi).rounded(.towardZero)
			reduced -= turns * twoPi
		}
		if reduced > Double.pi {
			reduced -= twoPi
		} else if reduced < -Double.pi {
			reduced += twoPi
		}
		let positive = reduced >= 0
		let magnitude = positive ? reduced : -reduced
		let series = magnitude <= Double.pi / 2
			? sinSeries(magnitude)
			: sinSeries(Double.pi - magnitude)
		return positive ? series : -series
	}

	/// `cos`, as `sine` shifted a quarter turn.
	@inline(never)
	public static func cosine(_ radians: Double) -> Double {
		sine(radians + Double.pi / 2)
	}

	/// `tan`, as `sine / cosine`.
	///
	/// the reduction lands `cosine(π/2)` on an exact zero (`sine(π)` reduces to
	/// `sine(0)`), so the pole is the IEEE quotient `±infinity`; just beside it
	/// the quotient is a very large finite value. `NaN` propagates.
	@inline(never)
	public static func tangent(_ radians: Double) -> Double {
		sine(radians) / cosine(radians)
	}

	/// `atan2(y, x)`, the angle of the point `(x, y)` in `[-π, π]`.
	///
	/// the quadrants are chosen from the signs of both arguments, so
	/// `arcTangent2(1, -1)` is `3π/4` and `arcTangent2(-1, -1)` is `-3π/4`.
	/// the infinities are special-cased to their limits; `atan2(0, 0)` is
	/// defined here as `0`, and a NaN argument yields `NaN`.
	@inline(never)
	public static func arcTangent2(_ y: Double, _ x: Double) -> Double {
		if x.isNaN || y.isNaN { return .nan }
		if x == .infinity {
			if y == .infinity { return Double.pi / 4 }
			if y == -.infinity { return -Double.pi / 4 }
			return y.sign == .minus ? -0 : 0
		}
		if x == -.infinity {
			if y == .infinity { return 3 * Double.pi / 4 }
			if y == -.infinity { return -3 * Double.pi / 4 }
			return y.sign == .minus ? -Double.pi : Double.pi
		}
		if y == .infinity { return Double.pi / 2 }
		if y == -.infinity { return -Double.pi / 2 }
		if x > 0 { return arcTangent(y / x) }
		if x < 0 {
			return y >= 0 ? arcTangent(y / x) + Double.pi : arcTangent(y / x) - Double.pi
		}
		if y > 0 { return Double.pi / 2 }
		if y < 0 { return -Double.pi / 2 }
		return 0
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

	/// `atan` on `|x| ≤ √2−1`, reached through the two reciprocal identities
	/// from anywhere else: `atan(x) = π/2 − atan(1/x)` above 1, and
	/// `atan(x) = π/4 + atan((x−1)/(x+1))` in the octant beside it.
	private static func arcTangent(_ value: Double) -> Double {
		let negative = value < 0
		let magnitude = negative ? -value : value
		let result: Double
		if magnitude > 1 {
			result = Double.pi / 2 - arcTangent(1 / magnitude)
		} else if magnitude > 0.41421356237309503 {
			result = Double.pi / 4 + arcTangent((magnitude - 1) / (magnitude + 1))
		} else {
			result = arcTangentSeries(magnitude)
		}
		return negative ? -result : result
	}

	private static func arcTangentSeries(_ x: Double) -> Double {
		let squared = x * x
		var term = x
		var sum = x
		var denominator = 3.0
		var negative = true
		for _ in 0..<24 {
			term *= squared
			let add = term / denominator
			sum += negative ? -add : add
			if abs(add) < 1e-18 { break }
			denominator += 2
			negative.toggle()
		}
		return sum
	}

	// MARK: - logarithms & exponentials

	/// `ln 2` to the last bit a double can carry.
	private static let ln2 = 0.693147180559945309417232121458176568

	/// the natural logarithm.
	///
	/// the double is decomposed into `m · 2^e` with `m ∈ [1, √2]`, then
	/// `2·atanh(z)` is summed for `z = (m−1)/(m+1) ≤ 0.172`, which converges
	/// in ≤ 20 terms. a subnormal is lifted into the normal range first and
	/// its exponent corrected.
	///
	/// domain edges:
	/// - `0` (either sign) → `-infinity` (the mathematical limit)
	/// - a negative value → `NaN`
	/// - `+infinity` → `+infinity`
	/// - `NaN` → `NaN`
	@inline(never)
	public static func logarithm(_ value: Double) -> Double {
		if value.isNaN || value < 0 { return .nan }
		if value == 0 { return -.infinity }
		if value == .infinity { return .infinity }
		let bits = value.bitPattern
		let exponentField = Int((bits >> 52) & 0x7FF)
		var mantissa: Double
		var exponent: Int
		if exponentField == 0 {
			// subnormal: lift into the normal range, then correct the exponent.
			let lifted = value * 0x1p64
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

	/// `e^x`, by reduction to `x = k·ln2 + r` with `|r| ≤ ln2/2`, a Taylor
	/// series on `r`, and an exact power-of-two scale of the result.
	///
	/// the overflow and underflow cutoffs are the largest/smallest arguments
	/// whose rounded result is still finite/nonzero; beyond them the answer is
	/// `+infinity` / `0`, the IEEE limits. `NaN` → `NaN`.
	@inline(never)
	public static func exponential(_ x: Double) -> Double {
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
}
