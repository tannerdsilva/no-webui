import WebUIWire

// the canvalite renderer (d8).
//
// the scene, the camera and the transient chrome (marquee, snap guides, the
// in-progress stroke) encode through `GraphicsContext`; the island's sink is
// `DisplayListEncoder`, and the tests' sink is `RecordingGraphicsContext`.
// keeping the renderer here — rather than in the island — is what makes the
// display list a pure function of the document, so a test can assert the
// primitive sequence without a browser and the gate can assert the same bytes
// reach the canvas.

// MARK: - CanvaTool

/// the workspace's two tools.
public enum CanvaTool: UInt8, Sendable {
	/// select, move, resize, rotate.
	case select = 0
	/// freehand drawing with pressure.
	case pen = 1
}

// MARK: - CanvaChrome

/// the transient overlays a frame draws beside the document.
public struct CanvaChrome: Sendable {
	/// the marquee rect, or `nil`.
	public var marquee: RectF?
	/// the magnetic guides the last drag snapped to.
	public var guides: [CanvaSnapGuide]
	/// the in-progress freehand stroke.
	public var activeStroke: CanvaStroke?
	/// whether the grid is drawn.
	public var showGrid: Bool
	/// the active tool.
	public var tool: CanvaTool

	public init(
		marquee: RectF? = nil,
		guides: [CanvaSnapGuide] = [],
		activeStroke: CanvaStroke? = nil,
		showGrid: Bool = true,
		tool: CanvaTool = .select
	) {
		self.marquee = marquee
		self.guides = guides
		self.activeStroke = activeStroke
		self.showGrid = showGrid
		self.tool = tool
	}
}

// MARK: - CanvaRenderer

/// the display-list producer for a `CanvaScene`.
public enum CanvaRenderer {

	/// the canvas background.
	public static let background = RGBA8(r: 247, g: 246, b: 242, a: 255)
	/// the minor grid line.
	public static let gridColor = RGBA8(r: 231, g: 229, b: 222, a: 255)
	/// the selection accent.
	public static let accent = RGBA8(r: 48, g: 112, b: 220, a: 255)
	/// a magnetic guide.
	public static let guideColor = RGBA8(r: 226, g: 74, b: 74, a: 220)
	/// the marquee's translucent fill.
	public static let marqueeFill = RGBA8(r: 48, g: 112, b: 220, a: 38)
	/// the marquee's edge.
	public static let marqueeEdge = RGBA8(r: 48, g: 112, b: 220, a: 180)
	/// the freehand stroke.
	public static let ink = RGBA8(r: 30, g: 30, b: 34, a: 255)

	/// draw one frame of `scene` through `camera`.
	///
	/// the world-to-device transform is set once; each rotated shape pushes its
	/// own transform, so an unrotated shape is one primitive and a rotated one
	/// is three. every shape is culled by the spatial index against the camera's
	/// frustum, which is what keeps a ten-thousand-shape document inside a
	/// frame's time budget at every zoom.
	public static func render<C: GraphicsContext>(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome,
		into context: inout C
	) {
		let transform = camera.transform
		let scale = camera.scale
		guard scale > 0 else { return }
		let frustum = camera.frustum

		context.setTransform(transform)
		context.fillRect(frustum, color: background)

		if chrome.showGrid {
			drawGrid(frustum: frustum, scale: scale, into: &context)
		}

		let visible = scene.ids(in: frustum)
		for id in visible {
			guard let shape = scene.shape(id: id) else { continue }
			draw(shape: shape, cameraTransform: transform, into: &context)
		}

		drawStrokes(scene.strokes, scale: scale, into: &context)
		if let stroke = chrome.activeStroke {
			drawStrokes([stroke], scale: scale, into: &context)
		}

		if !scene.selection.isEmpty {
			drawSelection(scene: scene, scale: scale, into: &context)
		}
		drawGuides(chrome.guides, scale: scale, into: &context)
		if let marquee = chrome.marquee, !marquee.isEmpty {
			drawMarquee(marquee, scale: scale, into: &context)
		}
	}

	/// draw the whole document fitted into `size` device pixels, with no chrome.
	///
	/// this is the export frame: the same encoder, the same shapes, a camera
	/// fitted to the document's bounds. the client captures it into an
	/// `OffscreenCanvas` and converts it to a png.
	public static func renderExport<C: GraphicsContext>(
		scene: CanvaScene,
		size: SizeF,
		into context: inout C
	) {
		let camera = exportCamera(for: scene, size: size)
		render(scene: scene, camera: camera, chrome: CanvaChrome(showGrid: false), into: &context)
	}

	/// the camera that fits `scene`'s world bounds into `size`, with a margin.
	public static func exportCamera(for scene: CanvaScene, size: SizeF) -> CanvasCamera {
		let bounds = scene.worldBounds
		let width = max(bounds.width, 1)
		let height = max(bounds.height, 1)
		let zoomX = size.width / width
		let zoomY = size.height / height
		let zoom = min(zoomX, zoomY) * 0.94
		var camera = CanvasCamera(viewport: size, zoom: zoom, dpr: 1, offset: .zero)
		let centerX = bounds.minX + bounds.width / 2
		let centerY = bounds.minY + bounds.height / 2
		camera.center(on: PointF(x: centerX, y: centerY))
		return camera
	}

	// MARK: - primitives

	/// one shape: a fill rect, a rotated fill rect, or an image quad.
	private static func draw<C: GraphicsContext>(
		shape: CanvaShape,
		cameraTransform: AffineTransform2D,
		into context: inout C
	) {
		if shape.rotation == 0 {
			let rect = RectF(
				x: shape.center.x - shape.size.width / 2,
				y: shape.center.y - shape.size.height / 2,
				width: shape.size.width,
				height: shape.size.height
			)
			if shape.imageID != 0 {
				context.drawImage(shape.imageID, src: RectF(x: 0, y: 0, width: shape.size.width, height: shape.size.height), dst: rect)
			} else {
				context.fillRect(rect, color: shape.color)
			}
			return
		}
		let cosine = CanvaScene.cosSin(shape.rotation).0
		let sine = CanvaScene.cosSin(shape.rotation).1
		let local = AffineTransform2D(
			a: cosine, b: sine,
			c: -sine, d: cosine,
			tx: shape.center.x, ty: shape.center.y
		)
		context.save()
		context.setTransform(compose(cameraTransform, local))
		if shape.imageID != 0 {
			context.drawImage(shape.imageID, src: RectF(x: 0, y: 0, width: shape.size.width, height: shape.size.height), dst: shape.localRect)
		} else {
			context.fillRect(shape.localRect, color: shape.color)
		}
		context.restore()
	}

	/// the grid: one line every 256 world units, clamped to the frustum.
	private static func drawGrid<C: GraphicsContext>(
		frustum: RectF,
		scale: Float,
		into context: inout C
	) {
		let step: Float = 256
		let thickness = max(1 / scale, 0.5)
		let firstX = (frustum.minX / step).rounded(.down) * step
		var x = firstX
		while x <= frustum.maxX {
			context.fillRect(RectF(x: x, y: frustum.minY, width: thickness, height: frustum.height), color: gridColor)
			x += step
		}
		let firstY = (frustum.minY / step).rounded(.down) * step
		var y = firstY
		while y <= frustum.maxY {
			context.fillRect(RectF(x: frustum.minX, y: y, width: frustum.width, height: thickness), color: gridColor)
			y += step
		}
	}

	/// the selection box and its nine handles.
	private static func drawSelection<C: GraphicsContext>(
		scene: CanvaScene,
		scale: Float,
		into context: inout C
	) {
		let bounds = scene.selectionBounds
		guard !bounds.isEmpty else { return }
		let line = max(1.5 / scale, 0.5)
		context.fillRect(RectF(x: bounds.minX, y: bounds.minY, width: bounds.width, height: line), color: accent)
		context.fillRect(RectF(x: bounds.minX, y: bounds.maxY - line, width: bounds.width, height: line), color: accent)
		context.fillRect(RectF(x: bounds.minX, y: bounds.minY, width: line, height: bounds.height), color: accent)
		context.fillRect(RectF(x: bounds.maxX - line, y: bounds.minY, width: line, height: bounds.height), color: accent)

		let handle = max(7 / scale, 1)
		let midX = bounds.minX + bounds.width / 2
		let midY = bounds.minY + bounds.height / 2
		let anchors = [
			PointF(x: bounds.minX, y: bounds.minY),
			PointF(x: midX, y: bounds.minY),
			PointF(x: bounds.maxX, y: bounds.minY),
			PointF(x: bounds.minX, y: midY),
			PointF(x: bounds.maxX, y: midY),
			PointF(x: bounds.minX, y: bounds.maxY),
			PointF(x: midX, y: bounds.maxY),
			PointF(x: bounds.maxX, y: bounds.maxY),
			PointF(x: midX, y: bounds.minY - handle * 2.4),
		]
		for anchor in anchors {
			context.fillRect(RectF(x: anchor.x - handle / 2, y: anchor.y - handle / 2,
								   width: handle, height: handle), color: accent)
		}
	}

	/// the magnetic guides: one thin line per snapped axis.
	private static func drawGuides<C: GraphicsContext>(
		_ guides: [CanvaSnapGuide],
		scale: Float,
		into context: inout C
	) {
		let thickness = max(1 / scale, 0.5)
		for guide in guides {
			if let x = guide.x {
				context.fillRect(RectF(x: x - thickness / 2, y: guide.from,
									   width: thickness, height: guide.to - guide.from), color: guideColor)
			}
			if let y = guide.y {
				context.fillRect(RectF(x: guide.from, y: y - thickness / 2,
									   width: guide.to - guide.from, height: thickness), color: guideColor)
			}
		}
	}

	/// the marquee: a translucent fill plus four edges.
	private static func drawMarquee<C: GraphicsContext>(
		_ rect: RectF,
		scale: Float,
		into context: inout C
	) {
		context.fillRect(rect, color: marqueeFill)
		let line = max(1 / scale, 0.5)
		context.fillRect(RectF(x: rect.minX, y: rect.minY, width: rect.width, height: line), color: marqueeEdge)
		context.fillRect(RectF(x: rect.minX, y: rect.maxY - line, width: rect.width, height: line), color: marqueeEdge)
		context.fillRect(RectF(x: rect.minX, y: rect.minY, width: line, height: rect.height), color: marqueeEdge)
		context.fillRect(RectF(x: rect.maxX - line, y: rect.minY, width: line, height: rect.height), color: marqueeEdge)
	}

	/// freehand segments: one pressure-weighted square per sample.
	///
	/// a canvas 2d path would be one primitive, but the WDL1 vocabulary D7
	/// pinned is rects and images; a square per sample is the faithful
	/// encoding, and 240 Hz coalescing keeps a long stroke in the hundreds of
	/// primitives, not the thousands.
	private static func drawStrokes<C: GraphicsContext>(
		_ strokes: [CanvaStroke],
		scale: Float,
		into context: inout C
	) {
		let minimum = max(1.2 / scale, 0.4)
		for stroke in strokes where !stroke.isEmpty {
			let widths = stroke.widths()
			var previous = stroke.samples[0]
			for index in 1..<stroke.samples.count {
				let sample = stroke.samples[index]
				let width = max(widths[index], minimum)
				let midX = (previous.x + sample.x) / 2
				let midY = (previous.y + sample.y) / 2
				context.fillRect(RectF(x: midX - width / 2, y: midY - width / 2,
									   width: width, height: width), color: stroke.color)
				previous = sample
			}
		}
	}

	/// `outer ∘ inner`, in the canvas `setTransform` order.
	///
	/// a point maps through `inner` first, then `outer` — the transform a
	/// rotated shape needs under the camera's world-to-device matrix.
	static func compose(_ outer: AffineTransform2D, _ inner: AffineTransform2D) -> AffineTransform2D {
		AffineTransform2D(
			a: outer.a * inner.a + outer.c * inner.b,
			b: outer.b * inner.a + outer.d * inner.b,
			c: outer.a * inner.c + outer.c * inner.d,
			d: outer.b * inner.c + outer.d * inner.d,
			tx: outer.a * inner.tx + outer.c * inner.ty + outer.tx,
			ty: outer.b * inner.tx + outer.d * inner.ty + outer.ty
		)
	}
}
