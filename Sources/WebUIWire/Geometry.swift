// geometry (D7).
//
// the flat values the canvas, the spatial index and the camera share. every
// one is `@frozen` and every stored field is a fixed-width scalar, so
// `MemoryLayout<T>.size` is the wire size — a host test pins each one — and an
// island can copy a value into linear memory without an encoder.
//
// measured: PointF 8 B, SizeF 8 B, RectF 16 B, RGBA8 4 B,
// AffineTransform2D 24 B (six `Float`s in the canvas 2d
// `setTransform(a, b, c, d, e, f)` order).
//
// the file lives in `WebUIWire` because the spatial index does, and because an
// island that draws links the wire leaf only. no foundation: floats, integers,
// and the stdlib. the one transcendental a rotation needs is a deterministic
// series — embedded wasm links no libm, and `ChartMath` lives in a target
// *above* this leaf, so the reduction is repeated here rather than crossing
// upward.

// MARK: - PointF

/// a 2d point in float coordinates: `x` and `y` only, 8 bytes.
@frozen
public struct PointF: Sendable, Hashable {
	/// the horizontal coordinate.
	public var x: Float
	/// the vertical coordinate.
	public var y: Float

	public init(x: Float, y: Float) {
		self.x = x
		self.y = y
	}

	/// the origin.
	public static let zero = PointF(x: 0, y: 0)
}

// MARK: - SizeF

/// a 2d extent in float coordinates: `width` and `height` only, 8 bytes.
@frozen
public struct SizeF: Sendable, Hashable {
	/// the horizontal extent.
	public var width: Float
	/// the vertical extent.
	public var height: Float

	public init(width: Float, height: Float) {
		self.width = width
		self.height = height
	}

	/// the empty extent.
	public static let zero = SizeF(width: 0, height: 0)
}

// MARK: - RectF

/// an axis-aligned rectangle in float coordinates, 16 bytes.
///
/// the origin is the minimum corner: `minX` is `x` and `maxX` is
/// `x + width`, so a negative width describes an empty rect rather than an
/// inverted one. an empty rect (zero or negative extent) never contains,
/// intersects, or is indexed — callers that need an inverted rect normalize it
/// before handing it to ``SpatialIndex``.
@frozen
public struct RectF: Sendable, Hashable {
	/// the minimum x coordinate.
	public var x: Float
	/// the minimum y coordinate.
	public var y: Float
	/// the horizontal extent; a non-positive value makes the rect empty.
	public var width: Float
	/// the vertical extent; a non-positive value makes the rect empty.
	public var height: Float

	public init(x: Float, y: Float, width: Float, height: Float) {
		self.x = x
		self.y = y
		self.width = width
		self.height = height
	}

	/// a rect from its minimum corner and its extent.
	public init(origin: PointF, size: SizeF) {
		self.init(x: origin.x, y: origin.y, width: size.width, height: size.height)
	}

	/// the empty rect at the origin.
	public static let zero = RectF(x: 0, y: 0, width: 0, height: 0)

	/// the minimum x coordinate.
	public var minX: Float { x }
	/// the minimum y coordinate.
	public var minY: Float { y }
	/// the maximum x coordinate.
	public var maxX: Float { x + width }
	/// the maximum y coordinate.
	public var maxY: Float { y + height }

	/// whether either extent is zero or negative (a NaN extent is not empty).
	public var isEmpty: Bool { width <= 0 || height <= 0 }

	/// the rect's area; zero for an empty rect.
	public var area: Float { isEmpty ? 0 : width * height }

	/// whether `point` lies inside the half-open rect `[min, max)`.
	public func contains(_ point: PointF) -> Bool {
		guard !isEmpty else { return false }
		return point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
	}

	/// whether `other` lies wholly inside this rect, edges included.
	public func contains(_ other: RectF) -> Bool {
		guard !isEmpty, !other.isEmpty else { return false }
		return other.minX >= minX && other.maxX <= maxX
			&& other.minY >= minY && other.maxY <= maxY
	}

	/// whether the two rects share a positive-area region; touching edges do
	/// not count, so a marquee flush against a shape does not select it.
	public func intersects(_ other: RectF) -> Bool {
		guard !isEmpty, !other.isEmpty else { return false }
		return maxX > other.minX && other.maxX > minX
			&& maxY > other.minY && other.maxY > minY
	}

	/// the shared region, or ``zero`` when the rects are disjoint.
	public func intersection(_ other: RectF) -> RectF {
		let x0 = minX > other.minX ? minX : other.minX
		let y0 = minY > other.minY ? minY : other.minY
		let x1 = maxX < other.maxX ? maxX : other.maxX
		let y1 = maxY < other.maxY ? maxY : other.maxY
		guard x1 > x0, y1 > y0 else { return .zero }
		return RectF(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
	}

	/// the smallest rect containing both; an empty operand is ignored.
	public func union(_ other: RectF) -> RectF {
		guard !isEmpty else { return other }
		guard !other.isEmpty else { return self }
		let x0 = minX < other.minX ? minX : other.minX
		let y0 = minY < other.minY ? minY : other.minY
		let x1 = maxX > other.maxX ? maxX : other.maxX
		let y1 = maxY > other.maxY ? maxY : other.maxY
		return RectF(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
	}

	/// a rect shrunk by `dx` on each horizontal edge and `dy` on each vertical
	/// edge; extents clamp at zero rather than going negative.
	public func insetBy(dx: Float, dy: Float) -> RectF {
		let w = width - 2 * dx
		let h = height - 2 * dy
		return RectF(x: x + dx, y: y + dy, width: w > 0 ? w : 0, height: h > 0 ? h : 0)
	}

	/// a rect translated by `dx`/`dy`.
	public func offsetBy(dx: Float, dy: Float) -> RectF {
		RectF(x: x + dx, y: y + dy, width: width, height: height)
	}
}

// MARK: - RGBA8

/// one non-premultiplied 8-bit-per-channel color, 4 bytes.
///
/// the field order is `r, g, b, a` and ``packed`` puts `r` in the least
/// significant byte, which is the byte order a canvas decoder reads from a
/// little-endian stream.
@frozen
public struct RGBA8: Sendable, Hashable {
	/// the red channel.
	public var r: UInt8
	/// the green channel.
	public var g: UInt8
	/// the blue channel.
	public var b: UInt8
	/// the alpha channel.
	public var a: UInt8

	public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
		self.r = r
		self.g = g
		self.b = b
		self.a = a
	}

	/// the four channels as one little-endian word: `r | g << 8 | b << 16 | a << 24`.
	public var packed: UInt32 {
		UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
	}

	/// fully transparent black.
	public static let clear = RGBA8(r: 0, g: 0, b: 0, a: 0)
	/// opaque black.
	public static let black = RGBA8(r: 0, g: 0, b: 0, a: 255)
	/// opaque white.
	public static let white = RGBA8(r: 255, g: 255, b: 255, a: 255)
}

// MARK: - AffineTransform2D

/// a 2d affine transform: six floats, 24 bytes, in the canvas 2d
/// `setTransform(a, b, c, d, tx, ty)` order.
///
/// a point maps as
///
///     x' = a * x + c * y + tx
///     y' = b * x + d * y + ty
///
/// so `a`/`d` scale, `b`/`c` skew or rotate, and `tx`/`ty` translate.
@frozen
public struct AffineTransform2D: Sendable, Hashable {
	/// the x scale / rotation cosine term.
	public var a: Float
	/// the y shear / rotation sine term.
	public var b: Float
	/// the x shear / negated rotation sine term.
	public var c: Float
	/// the y scale / rotation cosine term.
	public var d: Float
	/// the x translation.
	public var tx: Float
	/// the y translation.
	public var ty: Float

	public init(a: Float, b: Float, c: Float, d: Float, tx: Float, ty: Float) {
		self.a = a
		self.b = b
		self.c = c
		self.d = d
		self.tx = tx
		self.ty = ty
	}

	/// the identity transform.
	public static let identity = AffineTransform2D(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

	/// a translation by `x`/`y`.
	public static func translation(x: Float, y: Float) -> AffineTransform2D {
		AffineTransform2D(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)
	}

	/// a scale by `x`/`y`.
	public static func scale(x: Float, y: Float) -> AffineTransform2D {
		AffineTransform2D(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0)
	}

	/// a counter-clockwise rotation by `radians` around the origin.
	///
	/// the cosine and sine come from the deterministic series below, not from
	/// libm, so the same angle yields the same bits on the host and in an
	/// embedded wasm island.
	public static func rotation(radians: Float) -> AffineTransform2D {
		let cosine = geometryCos(radians)
		let sine = geometrySin(radians)
		return AffineTransform2D(a: cosine, b: sine, c: -sine, d: cosine, tx: 0, ty: 0)
	}

	/// whether this is exactly the identity transform.
	public var isIdentity: Bool {
		a == 1 && b == 0 && c == 0 && d == 1 && tx == 0 && ty == 0
	}

	/// apply the transform to one point.
	public func applying(to point: PointF) -> PointF {
		PointF(x: a * point.x + c * point.y + tx,
			   y: b * point.x + d * point.y + ty)
	}

	/// the transform that applies `other` first, then `self` — the canvas 2d
	/// `transform(...)` composition order (`self × other`).
	public func concatenating(_ other: AffineTransform2D) -> AffineTransform2D {
		AffineTransform2D(
			a: a * other.a + c * other.b,
			b: b * other.a + d * other.b,
			c: a * other.c + c * other.d,
			d: b * other.c + d * other.d,
			tx: a * other.tx + c * other.ty + tx,
			ty: b * other.tx + d * other.ty + ty
		)
	}

	/// the inverse transform, or `nil` when the determinant is zero (the
	/// transform collapses the plane onto a line or a point).
	public func inverted() -> AffineTransform2D? {
		let determinant = a * d - b * c
		guard determinant != 0, determinant.isFinite else { return nil }
		return AffineTransform2D(
			a: d / determinant,
			b: -b / determinant,
			c: -c / determinant,
			d: a / determinant,
			tx: (c * ty - d * tx) / determinant,
			ty: (b * tx - a * ty) / determinant
		)
	}

	/// the axis-aligned bounds of `rect` after the transform maps its four
	/// corners.
	public func transformed(_ rect: RectF) -> RectF {
		guard !rect.isEmpty else { return .zero }
		let p0 = applying(to: PointF(x: rect.minX, y: rect.minY))
		let p1 = applying(to: PointF(x: rect.maxX, y: rect.minY))
		let p2 = applying(to: PointF(x: rect.maxX, y: rect.maxY))
		let p3 = applying(to: PointF(x: rect.minX, y: rect.maxY))
		let x0 = min(min(p0.x, p1.x), min(p2.x, p3.x))
		let x1 = max(max(p0.x, p1.x), max(p2.x, p3.x))
		let y0 = min(min(p0.y, p1.y), min(p2.y, p3.y))
		let y1 = max(max(p0.y, p1.y), max(p2.y, p3.y))
		return RectF(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
	}
}

// MARK: - deterministic trigonometry
//
// `sin`/`cos` for a rotation. the embedded wasm stdlib carries no libm, so a
// range reduction plus a Taylor series is the whole implementation — the same
// shape `ChartMath` uses one target up. accuracy is ~1e-7 for float, below a
// pixel at any zoom a camera allows, and the host test diffs it against libm.

private let geometryTwoPi: Float = 2 * Float.pi

private func geometrySinSeries(_ x: Float) -> Float {
	var term = x
	var sum = x
	let squared = x * x
	for n in 1...12 {
		term *= -squared / Float((2 * n) * (2 * n + 1))
		sum += term
		if abs(term) < 1e-8 { break }
	}
	return sum
}

private func geometrySin(_ x: Float) -> Float {
	guard x.isFinite else { return .nan }
	var reduced = x.truncatingRemainder(dividingBy: geometryTwoPi)
	if reduced > Float.pi {
		reduced -= geometryTwoPi
	} else if reduced < -Float.pi {
		reduced += geometryTwoPi
	}
	let positive = reduced >= 0
	let magnitude = positive ? reduced : -reduced
	let series = magnitude <= Float.pi / 2
		? geometrySinSeries(magnitude)
		: geometrySinSeries(Float.pi - magnitude)
	return positive ? series : -series
}

private func geometryCos(_ x: Float) -> Float {
	geometrySin(x + Float.pi / 2)
}
