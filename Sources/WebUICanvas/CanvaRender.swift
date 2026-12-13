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
///
/// colours are never literals here: every surface is a ``ColorToken`` resolved
/// through ``SurfacePalette`` for the frame's appearance, so a dark page draws
/// a dark canvas and the design sheet stays the one colour vocabulary. the
/// statics below are the light appearance's slots — the source-compatible door
/// for a caller that names a colour directly.
public enum CanvaRenderer {

	/// the canvas background.
	public static let background = SurfacePalette(appearance: .light).background
	/// the minor grid line.
	public static let gridColor = SurfacePalette(appearance: .light).border
	/// the selection accent.
	public static let accent = SurfacePalette(appearance: .light).accent
	/// a magnetic guide.
	public static let guideColor = SurfacePalette(appearance: .light).translucent(.danger, alpha: 220)
	/// the marquee's translucent fill.
	public static let marqueeFill = SurfacePalette(appearance: .light).translucent(.primary, alpha: 38)
	/// the marquee's edge.
	public static let marqueeEdge = SurfacePalette(appearance: .light).translucent(.primary, alpha: 180)
	/// the freehand stroke.
	public static let ink = SurfacePalette(appearance: .light).text

	/// draw one frame of `scene` through `camera`.
	///
	/// the world-to-device transform is set once; each rotated shape pushes its
	/// own transform, so an unrotated shape is one primitive and a rotated one
	/// is three. every shape is culled by the spatial index against the camera's
	/// frustum, which is what keeps a ten-thousand-shape document inside a
	/// frame's time budget at every zoom.
	///
	/// `palette` is the appearance the page is in: the default is the light
	/// sheet, and a dark frame is the same call with
	/// `SurfacePalette(appearance: .dark)`.
	///
	/// this door mints the visible-id array. a caller that paints every frame
	/// hands its own buffer to
	/// ``render(scene:camera:chrome:palette:visibleScratch:into:)`` instead and
	/// allocates nothing per frame.
	public static func render<C: GraphicsContext>(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome,
		palette: SurfacePalette = SurfacePalette(appearance: .light),
		into context: inout C
	) {
		var scratch: [UInt32] = []
		render(scene: scene, camera: camera, chrome: chrome, palette: palette,
			visibleScratch: &scratch, into: &context)
	}

	/// draw one frame of `scene`, reusing `visibleScratch` for its visible ids.
	///
	/// the buffer is the caller's: ``CanvaScene/ids(in:into:)`` replaces its
	/// contents and keeps its capacity, so a steady-state frame neither mints
	/// nor grows an array. the frame is otherwise byte-for-byte the five-argument
	/// door's.
	public static func render<C: GraphicsContext>(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome,
		palette: SurfacePalette = SurfacePalette(appearance: .light),
		visibleScratch: inout [UInt32],
		into context: inout C
	) {
		let transform = camera.transform
		let scale = camera.scale
		guard scale > 0 else { return }
		let frustum = camera.frustum

		context.setTransform(transform)
		context.fillRect(frustum, color: palette.background)

		if chrome.showGrid {
			drawGrid(frustum: frustum, scale: scale, color: palette.border, into: &context)
		}

		scene.ids(in: frustum, into: &visibleScratch)
		for id in visibleScratch {
			guard let shape = scene.shape(id: id) else { continue }
			draw(shape: shape, cameraTransform: transform, into: &context)
		}

		drawStrokes(scene.strokes, scale: scale, into: &context)
		if let stroke = chrome.activeStroke {
			drawStrokes([stroke], scale: scale, into: &context)
		}

		if !scene.selection.isEmpty {
			drawSelection(scene: scene, scale: scale, color: palette.accent, into: &context)
		}
		drawGuides(chrome.guides, scale: scale,
			color: palette.translucent(.danger, alpha: 220), into: &context)
		if let marquee = chrome.marquee, !marquee.isEmpty {
			drawMarquee(
				marquee,
				scale: scale,
				fill: palette.translucent(.primary, alpha: 38),
				edge: palette.translucent(.primary, alpha: 180),
				into: &context
			)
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
		palette: SurfacePalette = SurfacePalette(appearance: .light),
		into context: inout C
	) {
		let camera = exportCamera(for: scene, size: size)
		render(scene: scene, camera: camera, chrome: CanvaChrome(showGrid: false), palette: palette, into: &context)
	}

	/// the camera that fits `scene`'s world bounds into `size`, with a margin.
	///
	/// the fit is built through ``CanvasCamera/export(viewport:zoom:offset:)``,
	/// not the gesture initializer: a fit of a tiny document is the whole reason
	/// that door exists (a 1×1 document at 1024² is zoom 962.56, far above the
	/// interactive ceiling of 64), and the `.interactive` clamp would draw a
	/// speck in the corner of the export surface.
	public static func exportCamera(for scene: CanvaScene, size: SizeF) -> CanvasCamera {
		let bounds = scene.worldBounds
		let width = max(bounds.width, 1)
		let height = max(bounds.height, 1)
		let zoom = min(size.width / width, size.height / height) * 0.94
		var camera = CanvasCamera.export(viewport: size, zoom: zoom, offset: .zero)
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
		let (cosine, sine) = CanvaScene.cosSin(shape.rotation)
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

	/// the adaptive grid: one line per cell, clamped to the frustum.
	///
	/// the step starts at 256 world units and only ever grows. the first loop
	/// keeps a cell at least 16 device pixels wide, so a zoomed-out camera draws
	/// a legible grid instead of a grey wash; the second caps the cells per axis
	/// at 256, so a hostile viewport or the export zoom floor cannot blow the
	/// display list up. both together bound one frame to at most 514 grid rects
	/// (256 lines plus the edge line, per axis) whatever the viewport or zoom.
	///
	/// the walk itself is capped at that same line count: `step` grows by
	/// doubling, never by shrinking, so the cap is a ceiling the adaptive step
	/// already respects — and a `Float` that stops accumulating near a huge
	/// offset cannot turn the walk into a hang.
	private static func drawGrid<C: GraphicsContext>(
		frustum: RectF,
		scale: Float,
		color: RGBA8,
		into context: inout C
	) {
		var step: Float = 256
		let minPixelSpacing: Float = 16
		let maxLinesPerAxis: Float = 256
		while step * scale < minPixelSpacing { step *= 2 }
		while frustum.width / step > maxLinesPerAxis || frustum.height / step > maxLinesPerAxis {
			step *= 2
		}
		guard step > 0, step.isFinite else { return }

		let thickness = max(1 / scale, 0.5)
		let lineCap = Int(maxLinesPerAxis) + 1
		var x = (frustum.minX / step).rounded(.down) * step
		var columns = 0
		while x <= frustum.maxX, columns < lineCap {
			context.fillRect(RectF(x: x, y: frustum.minY, width: thickness, height: frustum.height), color: color)
			x += step
			columns += 1
		}
		var y = (frustum.minY / step).rounded(.down) * step
		var rows = 0
		while y <= frustum.maxY, rows < lineCap {
			context.fillRect(RectF(x: frustum.minX, y: y, width: frustum.width, height: thickness), color: color)
			y += step
			rows += 1
		}
	}

	/// the selection box and its nine handles.
	private static func drawSelection<C: GraphicsContext>(
		scene: CanvaScene,
		scale: Float,
		color: RGBA8,
		into context: inout C
	) {
		let bounds = scene.selectionBounds
		guard !bounds.isEmpty else { return }
		let line = max(1.5 / scale, 0.5)
		context.fillRect(RectF(x: bounds.minX, y: bounds.minY, width: bounds.width, height: line), color: color)
		context.fillRect(RectF(x: bounds.minX, y: bounds.maxY - line, width: bounds.width, height: line), color: color)
		context.fillRect(RectF(x: bounds.minX, y: bounds.minY, width: line, height: bounds.height), color: color)
		context.fillRect(RectF(x: bounds.maxX - line, y: bounds.minY, width: line, height: bounds.height), color: color)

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
								   width: handle, height: handle), color: color)
		}
	}

	/// the magnetic guides: one thin line per snapped axis.
	private static func drawGuides<C: GraphicsContext>(
		_ guides: [CanvaSnapGuide],
		scale: Float,
		color: RGBA8,
		into context: inout C
	) {
		let thickness = max(1 / scale, 0.5)
		for guide in guides {
			if let x = guide.x {
				context.fillRect(RectF(x: x - thickness / 2, y: guide.from,
									   width: thickness, height: guide.to - guide.from), color: color)
			}
			if let y = guide.y {
				context.fillRect(RectF(x: guide.from, y: y - thickness / 2,
									   width: guide.to - guide.from, height: thickness), color: color)
			}
		}
	}

	/// the marquee: a translucent fill plus four edges.
	private static func drawMarquee<C: GraphicsContext>(
		_ rect: RectF,
		scale: Float,
		fill: RGBA8,
		edge: RGBA8,
		into context: inout C
	) {
		context.fillRect(rect, color: fill)
		let line = max(1 / scale, 0.5)
		context.fillRect(RectF(x: rect.minX, y: rect.minY, width: rect.width, height: line), color: edge)
		context.fillRect(RectF(x: rect.minX, y: rect.maxY - line, width: rect.width, height: line), color: edge)
		context.fillRect(RectF(x: rect.minX, y: rect.minY, width: line, height: rect.height), color: edge)
		context.fillRect(RectF(x: rect.maxX - line, y: rect.minY, width: line, height: rect.height), color: edge)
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
			var previous = stroke.samples[0]
			for index in 1..<stroke.samples.count {
				let sample = stroke.samples[index]
				let width = max(stroke.width(at: index), minimum)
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
