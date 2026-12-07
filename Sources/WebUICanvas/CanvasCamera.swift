import WebUIWire

// the canvas camera (D7).
//
// a pure-value viewport: a world-space origin, a zoom, a device-pixel ratio,
// and the viewport size. it produces the one `AffineTransform2D` a renderer
// hands to `setTransform`, the world-space frustum a renderer culls against,
// and the two point conversions a pointer handler needs.
//
// the focal-point rule is the one a trackpad pinch expects: the world point
// under the gesture's focal point stays under it while the zoom changes.
// zoom and dpr are clamped (0.05…64 and 1…4), so a hostile wheel event or a
// broken devicePixelRatio cannot make the transform singular or allocate a
// 10-gigapixel framebuffer.

// MARK: - CanvasCamera

/// a pure-value 2d viewport transform.
public struct CanvasCamera: Sendable, Hashable {

	/// the zoom range every camera is clamped into.
	public static let zoomRange: ClosedRange<Float> = 0.05...64

	/// the device-pixel-ratio range every camera is clamped into.
	public static let dprRange: ClosedRange<Float> = 1...4

	/// the viewport's size in device pixels.
	public private(set) var viewport: SizeF

	/// the world-to-device zoom factor.
	public private(set) var zoom: Float

	/// the device-pixel ratio.
	public private(set) var dpr: Float

	/// the world-space point at the viewport's top-left corner.
	public private(set) var offset: PointF

	/// build a camera looking at `offset` with the given zoom and dpr.
	///
	/// both factors are clamped on the way in, so an out-of-range value never
	/// reaches the transform.
	public init(
		viewport: SizeF = .zero,
		zoom: Float = 1,
		dpr: Float = 1,
		offset: PointF = .zero
	) {
		self.viewport = viewport
		self.zoom = Self.clamp(zoom, to: Self.zoomRange)
		self.dpr = Self.clamp(dpr, to: Self.dprRange)
		self.offset = offset
	}

	// MARK: - derived values

	/// the world-to-device scale: `zoom * dpr`.
	public var scale: Float { zoom * dpr }

	/// the world-to-device transform.
	///
	///     device = (world - offset) * scale
	public var transform: AffineTransform2D {
		let s = scale
		return AffineTransform2D(a: s, b: 0, c: 0, d: s, tx: -offset.x * s, ty: -offset.y * s)
	}

	/// the world-space rect the viewport currently shows.
	public var frustum: RectF {
		let s = scale
		guard s > 0 else { return RectF(x: offset.x, y: offset.y, width: 0, height: 0) }
		return RectF(x: offset.x, y: offset.y, width: viewport.width / s, height: viewport.height / s)
	}

	/// the viewport's centre in view coordinates.
	public var viewCenter: PointF {
		PointF(x: viewport.width / 2, y: viewport.height / 2)
	}

	// MARK: - conversions

	/// map a world point to view (device-pixel) coordinates.
	public func viewPoint(fromWorld point: PointF) -> PointF {
		let s = scale
		return PointF(x: (point.x - offset.x) * s, y: (point.y - offset.y) * s)
	}

	/// map a view (device-pixel) point to world coordinates.
	public func worldPoint(fromView point: PointF) -> PointF {
		let s = scale
		guard s > 0 else { return offset }
		return PointF(x: point.x / s + offset.x, y: point.y / s + offset.y)
	}

	// MARK: - mutation

	/// replace the viewport size; the origin and zoom are unchanged.
	public mutating func setViewport(_ size: SizeF) {
		viewport = size
	}

	/// zoom about the viewport centre.
	public mutating func setZoom(_ newZoom: Float) {
		setZoom(newZoom, focalPoint: viewCenter)
	}

	/// zoom about `focalPoint` (in view coordinates), keeping the world point
	/// under it fixed.
	public mutating func setZoom(_ newZoom: Float, focalPoint: PointF) {
		let world = worldPoint(fromView: focalPoint)
		zoom = Self.clamp(newZoom, to: Self.zoomRange)
		let newScale = scale
		offset = PointF(x: world.x - focalPoint.x / newScale,
						y: world.y - focalPoint.y / newScale)
	}

	/// set the device-pixel ratio, clamped to ``dprRange``.
	///
	/// the world point at the viewport origin stays put; the frustum grows or
	/// shrinks with the ratio.
	public mutating func setDPR(_ newDPR: Float) {
		dpr = Self.clamp(newDPR, to: Self.dprRange)
	}

	/// pan by a view-space delta: dragging right moves the content right, so
	/// the world origin moves left.
	public mutating func pan(byView delta: PointF) {
		let s = scale
		guard s > 0 else { return }
		offset = PointF(x: offset.x - delta.x / s, y: offset.y - delta.y / s)
	}

	/// centre the viewport on a world point.
	public mutating func center(on point: PointF) {
		let s = scale
		guard s > 0 else { return }
		offset = PointF(x: point.x - viewport.width / (2 * s),
						y: point.y - viewport.height / (2 * s))
	}

	// MARK: - clamping

	private static func clamp(_ value: Float, to range: ClosedRange<Float>) -> Float {
		if value.isNaN { return range.lowerBound }
		return min(max(value, range.lowerBound), range.upperBound)
	}
}
