import Testing
import Foundation
import WebUICanvas
import WebUIWire

// the renderer's bounds suite (f08, f10, f16).
//
// four promises about the frame's own size, none of which a browser is needed
// to check. an export camera fits a tiny document into the export surface
// instead of being clamped into the gesture zoom range (f08); the adaptive grid
// holds every frame to at most 514 rects for any viewport and any zoom (f10);
// a rotated shape's quad lands on the corners its angle names — the observable
// half of the single-`cosSin` collapse; and the visible-id scratch door keeps
// its capacity across frames, which is the per-frame `[UInt32]` allocation the
// renderer used to mint (f16).

@Suite struct CanvaRenderBoundsTests {

	/// one world-unit square at `(1, 1)`.
	private static func unitShape() -> CanvaShape {
		CanvaShape(
			id: 0,
			center: PointF(x: 1, y: 1),
			size: SizeF(width: 1, height: 1),
			color: RGBA8(r: 10, g: 20, b: 30, a: 255)
		)
	}

	/// the `.fillRect` primitives the log carries, background included.
	private static func fillRects(_ recording: RecordingGraphicsContext) -> [RectF] {
		recording.primitives.compactMap { primitive in
			guard case .fillRect(let rect, _) = primitive else { return nil }
			return rect
		}
	}

	// MARK: - the export fit (f08)

	@Test func exportCameraFitsSmallDocument() {
		let scene = CanvaScene(shapes: [Self.unitShape()])
		let size = SizeF(width: 1024, height: 1024)
		let camera = CanvaRenderer.exportCamera(for: scene, size: size)

		// a 1×1 document at 1024² is a 94%-margin fit, not a gesture zoom.
		#expect(abs(camera.zoom - 1024 * 0.94) < 0.01)
		#expect(camera.zoomConstraint == .positive)
		#expect(camera.dpr == 1)
		#expect(camera.viewport == size)

		// the fit is above the interactive ceiling: the `.interactive`
		// initializer would have clamped this frame to 64 and drawn a speck.
		#expect(camera.zoom > CanvasCamera.zoomRange.upperBound)
	}

	@Test func theFittedCameraDrawsTheDocumentAcross94PercentOfTheSurface() {
		let scene = CanvaScene(shapes: [Self.unitShape()])
		let size = SizeF(width: 1024, height: 1024)
		let camera = CanvaRenderer.exportCamera(for: scene, size: size)
		let shape = Self.unitShape()
		let minView = camera.viewPoint(fromWorld: PointF(x: shape.bounds.minX, y: shape.bounds.minY))
		let maxView = camera.viewPoint(fromWorld: PointF(x: shape.bounds.maxX, y: shape.bounds.maxY))
		#expect(abs((maxView.x - minView.x) - 1024 * 0.94) < 0.1)
		#expect(abs((maxView.y - minView.y) - 1024 * 0.94) < 0.1)
		// centred: equal margins on both sides.
		#expect(abs(minView.x - (size.width - maxView.x)) < 0.1)
		#expect(abs(minView.y - (size.height - maxView.y)) < 0.1)
	}

	@Test func theExportFrameRendersTheWholeTinyDocument() {
		let scene = CanvaScene(shapes: [Self.unitShape()])
		var recording = RecordingGraphicsContext()
		CanvaRenderer.renderExport(scene: scene, size: SizeF(width: 1024, height: 1024), into: &recording)
		// the transform, the surface, then the one shape — nothing culled.
		#expect(recording.primitives.count == 3)
		#expect(Self.fillRects(recording).count == 2)
	}

	// MARK: - the bounded grid (f10)

	@Test func gridIsBoundedUnderExtremeViewportAndMinZoom() {
		let scene = CanvaScene(shapes: [])
		let camera = CanvasCamera(viewport: SizeF(width: 16_384, height: 16_384), zoom: 0.05, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(scene: scene, camera: camera, chrome: CanvaChrome(showGrid: true), into: &recording)

		// the adaptive step lands on 2048 world units here: 161 lines per axis,
		// 322 rects beside the one background fill.
		let gridRects = Self.fillRects(recording).count - 1
		#expect(gridRects > 0)
		#expect(gridRects <= 514)
		#expect(gridRects == 322)

		var encoder = DisplayListEncoder()
		CanvaRenderer.render(scene: scene, camera: camera, chrome: CanvaChrome(showGrid: true), into: &encoder)
		encoder.finish()
		// header + world transform + the background + 322 rects + end.
		#expect(encoder.byteCount == 8 + 25 + 21 + 322 * 21 + 1)
		#expect(encoder.byteCount < 16_384)
	}

	@Test func gridStaysUnder514RectsAtEveryExtreme() {
		// the two adaptive loops have to hold at both zoom clamps, at the
		// viewport clamp, at a degenerate single-pixel axis, and with an
		// offset the step does not divide.
		let cases: [(SizeF, Float, Float)] = [
			(SizeF(width: 16_384, height: 16_384), 0.05, 1),
			(SizeF(width: 16_384, height: 16_384), 0.05, 4),
			(SizeF(width: 16_384, height: 1), 0.05, 1),
			(SizeF(width: 1, height: 16_384), 0.05, 1),
			(SizeF(width: 16_384, height: 16_384), 64, 4),
			(SizeF(width: 16_384, height: 16_384), 1e6, 1),
			(SizeF(width: 800, height: 600), 1, 1),
		]
		for (viewport, zoom, dpr) in cases {
			var camera = CanvasCamera.export(viewport: viewport, zoom: zoom)
			camera.setDPR(dpr)
			camera.center(on: PointF(x: 12_345.5, y: -987.25))
			var recording = RecordingGraphicsContext()
			CanvaRenderer.render(
				scene: CanvaScene(shapes: []),
				camera: camera,
				chrome: CanvaChrome(showGrid: true),
				into: &recording
			)
			let gridRects = Self.fillRects(recording).count - 1
			#expect(gridRects > 0, "no grid at \(viewport) zoom \(zoom) dpr \(dpr)")
			#expect(gridRects <= 514, "\(gridRects) rects at \(viewport) zoom \(zoom) dpr \(dpr)")
		}
	}

	@Test func aZoomedInCameraStillDrawsGridLines() {
		// the growth loops only ever grow `step`: a camera whose frustum is
		// narrower than one cell must still draw the lines it covers.
		let camera = CanvasCamera(viewport: SizeF(width: 800, height: 600), zoom: 64, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: CanvaScene(shapes: []),
			camera: camera,
			chrome: CanvaChrome(showGrid: true),
			into: &recording
		)
		let gridRects = Self.fillRects(recording).count - 1
		#expect(gridRects > 0)
		#expect(gridRects <= 514)
	}

	@Test func hidingTheGridEmitsNoGridRects() {
		let camera = CanvasCamera(viewport: SizeF(width: 800, height: 600), zoom: 1, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: CanvaScene(shapes: []),
			camera: camera,
			chrome: CanvaChrome(showGrid: false),
			into: &recording
		)
		#expect(Self.fillRects(recording).count == 1)
	}

	// MARK: - the rotated quad

	@Test func aRotatedShapesCornersFollowItsAngle() {
		let rotation = Float.pi / 4
		let center = PointF(x: 50, y: 25)
		let size = SizeF(width: 40, height: 20)
		let shape = CanvaShape(
			id: 0,
			center: center,
			size: size,
			rotation: rotation,
			color: RGBA8(r: 1, g: 2, b: 3, a: 255)
		)
		let camera = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: CanvaScene(shapes: [shape]),
			camera: camera,
			chrome: CanvaChrome(showGrid: false),
			into: &recording
		)

		// the camera's transform, then the shape's own: the quad fills through
		// the second one, so it is the one the angle has to land in.
		let transforms: [AffineTransform2D] = recording.primitives.compactMap { primitive in
			guard case .setTransform(let transform) = primitive else { return nil }
			return transform
		}
		#expect(transforms.count == 2)
		guard transforms.count == 2 else { return }
		let local = transforms[1]

		let cosine = Float(cos(Double(rotation)))
		let sine = Float(sin(Double(rotation)))
		#expect(abs(local.a - cosine) < 1e-5)
		#expect(abs(local.b - sine) < 1e-5)
		#expect(abs(local.c + sine) < 1e-5)
		#expect(abs(local.d - cosine) < 1e-5)
		#expect(local.tx == center.x)
		#expect(local.ty == center.y)

		let halfWidth = size.width / 2
		let halfHeight = size.height / 2
		let corners: [(Float, Float)] = [
			(halfWidth, halfHeight),
			(-halfWidth, halfHeight),
			(-halfWidth, -halfHeight),
			(halfWidth, -halfHeight),
		]
		for (x, y) in corners {
			let emitted = local.applying(to: PointF(x: x, y: y))
			let expected = PointF(
				x: center.x + x * cosine - y * sine,
				y: center.y + x * sine + y * cosine
			)
			#expect(abs(emitted.x - expected.x) < 0.01)
			#expect(abs(emitted.y - expected.y) < 0.01)
		}

		// one corner in absolute terms: (20, 10) at 45° is (50 + 7.07, 25 + 21.21).
		let topRight = local.applying(to: PointF(x: halfWidth, y: halfHeight))
		#expect(abs(topRight.x - 57.071_068) < 0.01)
		#expect(abs(topRight.y - 46.213_203) < 0.01)
	}

	// MARK: - the visible-id scratch (f16)

	@Test func theVisibleScratchDoorReusesTheCallersBuffer() {
		let scene = CanvaScene(count: 200, seed: 7)
		let camera = CanvasCamera(viewport: SizeF(width: 1200, height: 800), zoom: 1, dpr: 1, offset: .zero)
		var scratch: [UInt32] = []
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(showGrid: false),
			visibleScratch: &scratch,
			into: &recording
		)
		// the buffer holds the frame's ids, exactly — the query replaces.
		#expect(scratch == scene.ids(in: camera.frustum))
		#expect(!scratch.isEmpty)
		let capacity = scratch.capacity

		// a second frame through the same buffer neither grows it nor appends.
		recording.reset()
		CanvaRenderer.render(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(showGrid: false),
			visibleScratch: &scratch,
			into: &recording
		)
		#expect(scratch == scene.ids(in: camera.frustum))
		#expect(scratch.capacity == capacity)
	}

	@Test func bothRenderDoorsEmitTheSameFrame() {
		let scene = CanvaScene(count: 200, seed: 7)
		let camera = CanvasCamera(viewport: SizeF(width: 1200, height: 800), zoom: 1.4, dpr: 2, offset: PointF(x: -20, y: 10))
		var scratch: [UInt32] = []
		var reused = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(showGrid: true),
			visibleScratch: &scratch,
			into: &reused
		)
		var allocated = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(showGrid: true),
			into: &allocated
		)
		#expect(reused.primitives == allocated.primitives)
	}
}
