import Testing
import Foundation
import WebUICanvas
import WebUICanvaWorkspace
import WebUIWire

// the canvalite suite (d8).
//
// the proof document, the editing math, the binary pointer frame, the
// display-list renderer and the input state machine. the gate drives a real
// browser; this suite pins the same promises without one, so a regression
// names the function that broke rather than a percentile that moved.

// MARK: - the document

@Suite struct CanvaSceneTests {

	@Test func seededDocumentIsTenThousandShapes() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		#expect(scene.count == 10_000)
		#expect(scene.shapes.first?.id == 0)
		#expect(scene.shapes.last?.id == 9_999)
		#expect(scene.worldBounds.width > 1_000)
		#expect(scene.worldBounds.height > 1_000)
	}

	@Test func seededDocumentIsDeterministic() {
		let first = CanvaScene(count: 10_000, seed: 7)
		let second = CanvaScene(count: 10_000, seed: 7)
		#expect(first.shapes == second.shapes)
		let other = CanvaScene(count: 10_000, seed: 8)
		#expect(first.shapes != other.shapes)
	}

	@Test func documentCarriesImagesAndRotations() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		let images = scene.shapes.filter { $0.imageID != 0 }
		let rotated = scene.shapes.filter { $0.rotation != 0 }
		#expect(images.count > 400)
		#expect(rotated.count > 400)
		// the handles cycle through the client's bitmap table, so a frame
		// exercises more than one ImageBitmap.
		#expect(Set(images.map(\.imageID)).count >= 20)
	}

	@Test func frustumCullingKeepsAFrameSmall() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		let camera = CanvasCamera(viewport: SizeF(width: 1200, height: 800), zoom: 1, dpr: 1, offset: .zero)
		let visible = scene.ids(in: camera.frustum)
		#expect(visible.count > 0)
		#expect(visible.count < 600)
		#expect(visible == visible.sorted())
	}

	@Test func hitTestReturnsATopmostShapeThatContainsThePoint() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		let shape = scene.shapes[500]
		let hit = scene.hitTest(shape.center)
		#expect(hit != nil)
		if let hit {
			#expect(scene.shape(id: hit)?.contains(shape.center) == true)
		}
	}

	@Test func marqueeSelectsShapesWhollyInside() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		let shape = scene.shapes[42]
		let selected = scene.marquee(shape.bounds, mode: .contains)
		#expect(selected.contains(42))
	}
}

// MARK: - editing

@Suite struct CanvaEditingTests {

	private func twoShapes() -> CanvaScene {
		CanvaScene(shapes: [
			CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 10, g: 20, b: 30, a: 255)),
			CanvaShape(id: 1, center: PointF(x: 250, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 40, g: 50, b: 60, a: 255)),
		])
	}

	@Test func gizmoHandlesNameTheEdgesAndTheRotateHandle() {
		var scene = twoShapes()
		scene.select([0])
		#expect(scene.gizmoHandle(at: PointF(x: 0, y: 0), radius: 8) == .northWest)
		#expect(scene.gizmoHandle(at: PointF(x: 100, y: 0), radius: 8) == .northEast)
		#expect(scene.gizmoHandle(at: PointF(x: 100, y: 50), radius: 8) == .southEast)
		#expect(scene.gizmoHandle(at: PointF(x: 50, y: 25), radius: 8) == .move)
		#expect(scene.gizmoHandle(at: PointF(x: 50, y: -20), radius: 10) == .rotate)
	}

	@Test func resizeAnchorsTheOppositeCorner() {
		var scene = twoShapes()
		scene.select([0])
		scene.resizeSelection(handle: .southEast, to: PointF(x: 300, y: 300))
		let bounds = scene.selectionBounds
		#expect(bounds.minX == 0)
		#expect(bounds.minY == 0)
		#expect(bounds.maxX == 300)
		#expect(bounds.maxY == 300)
	}

	@Test func resizeRefusesToInvertAShape() {
		var scene = twoShapes()
		scene.select([0])
		let before = scene.selectionBounds
		scene.resizeSelection(handle: .east, to: PointF(x: -50, y: 25))
		#expect(scene.selectionBounds == before)
	}

	@Test func rotateKeepsTheSelectionCenter() {
		var scene = twoShapes()
		scene.select([0])
		let center = PointF(x: 50, y: 25)
		scene.rotateSelection(by: Float.pi / 2)
		#expect(abs(scene.selectionBounds.minX - (center.x - 25)) < 0.5)
		#expect(abs(scene.selectionBounds.maxY - (center.y + 50)) < 0.5)
		#expect(abs(scene.shapes[0].rotation - Float.pi / 2) < 0.001)
	}

	@Test func magneticSnapAlignsEdgesAndReportsAGuide() {
		var scene = twoShapes()
		scene.select([0])
		let snapped = scene.snapMove(delta: PointF(x: 95, y: 0), threshold: 6)
		#expect(abs(snapped.delta.x - 100) < 0.001)
		#expect(snapped.delta.y == 0)
		#expect(snapped.guides.contains { $0.x == 200 })
	}

	@Test func magneticSnapLeavesFarDragsAlone() {
		var scene = CanvaScene(shapes: [
			CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 10, g: 20, b: 30, a: 255)),
			CanvaShape(id: 1, center: PointF(x: 250, y: 225), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 40, g: 50, b: 60, a: 255)),
		])
		scene.select([0])
		let snapped = scene.snapMove(delta: PointF(x: 20, y: 0), threshold: 6)
		#expect(snapped.delta == PointF(x: 20, y: 0))
		#expect(snapped.guides.isEmpty)
	}

	@Test func deleteRemovesTheSelectionAndRebuildsTheIndex() {
		var scene = twoShapes()
		scene.select([0])
		scene.deleteSelection()
		#expect(scene.count == 1)
		#expect(scene.shapes.first?.id == 1)
		#expect(scene.index.contains(id: 1))
		#expect(!scene.index.contains(id: 0))
	}
}

// MARK: - strokes

@Suite struct CanvaStrokeTests {

	@Test func smoothingAveragesEachSampleWithItsPredecessor() {
		var stroke = CanvaStroke(baseWidth: 4)
		stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 0.2))
		stroke.append(CanvaStroke.Sample(x: 10, y: 10, pressure: 0.6))
		stroke.append(CanvaStroke.Sample(x: 30, y: 30, pressure: 1.0))
		#expect(stroke.samples.count == 3)
		#expect(stroke.samples[0].x == 0)
		#expect(stroke.samples[1].x == 5)
		#expect(stroke.samples[2].x == 17.5)
	}

	@Test func pressureDrivesWidthAndIsClamped() {
		var stroke = CanvaStroke(baseWidth: 4)
		stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 5))
		stroke.append(CanvaStroke.Sample(x: 10, y: 0, pressure: -2))
		let widths = stroke.widths()
		#expect(widths[0] == 4)
		// the append clamps each raw pressure (5 -> 1, -2 -> 0) and the smoothing
		// averages them (0.5), so the second segment is 4 * (0.35 + 0.65 * 0.5).
		#expect(abs(widths[1] - 4 * 0.675) < 0.001)
	}

	@Test func aSingleSampleIsNotADrawableStroke() {
		var stroke = CanvaStroke()
		stroke.append(CanvaStroke.Sample(x: 1, y: 2, pressure: 0.5))
		#expect(stroke.isEmpty)
	}
}

// MARK: - the pointer frame

@Suite struct CanvaInputTests {

	@Test func frameLayoutIsTwentyEightBytesPlusSamples() {
		let frame = CanvaInputFrame(
			op: .move,
			flags: 0b0011,
			pointerID: 7,
			x: 10, y: 20, pressure: 0.75, tiltX: 12, tiltY: -4,
			samples: [
				CanvaInputFrame.Sample(x: 11, y: 21, pressure: 0.5),
				CanvaInputFrame.Sample(x: 12, y: 22, pressure: 0.6),
			]
		)
		var storage = [UInt8](repeating: 0, count: 64)
		let written = storage.withUnsafeMutableBytes { frame.encode(into: $0) }
		#expect(written == CanvaInputFrame.headerBytes + 24)
		#expect(storage[0] == CanvaInputOp.move.rawValue)
		#expect(storage[1] == 0b0011)
		let decoded = storage.withUnsafeBytes { raw in
			CanvaInputFrame.decode(UnsafeRawBufferPointer(rebasing: raw.prefix(written)))
		}
		#expect(decoded == frame)
		#expect(decoded?.isPen == true)
		#expect(decoded?.isCoalesced == true)
	}

	@Test func aTruncatedTailIsRefused() {
		var storage = [UInt8](repeating: 0, count: 40)
		let frame = CanvaInputFrame(op: .move, x: 1, y: 2, samples: [
			CanvaInputFrame.Sample(x: 3, y: 4, pressure: 0.5),
			CanvaInputFrame.Sample(x: 5, y: 6, pressure: 0.5),
		])
		_ = storage.withUnsafeMutableBytes { frame.encode(into: $0) }
		let truncated = storage.withUnsafeBytes { raw in
			CanvaInputFrame.decode(UnsafeRawBufferPointer(rebasing: raw.prefix(40)))
		}
		#expect(truncated == nil)
	}

	@Test func actionFramesCarryTheirAsciiPayload() {
		let frame = CanvaInputFrame(op: .action, actionBytes: Array("tool-pen".utf8))
		#expect(CanvaInteraction.actionName(frame.actionBytes) == "tool-pen")
		#expect(CanvaInteraction.actionName(Array("nope".utf8)) == nil)
	}
}

// MARK: - rendering

@Suite struct CanvaRenderTests {

	private func singleShapeScene() -> CanvaScene {
		CanvaScene(shapes: [
			CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 10, g: 20, b: 30, a: 255)),
		])
	}

	@Test func rendererEmitsTransformThenBackgroundThenShape() {
		let scene = singleShapeScene()
		let camera = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(scene: scene, camera: camera,
							 chrome: CanvaChrome(showGrid: false), into: &recording)
		#expect(recording.primitives.count == 3)
		#expect(recording.primitives[0] == .setTransform(camera.transform))
		#expect(recording.primitives[1] == .fillRect(camera.frustum, CanvaRenderer.background))
		#expect(recording.primitives[2] == .fillRect(RectF(x: 0, y: 0, width: 100, height: 50),
													 RGBA8(r: 10, g: 20, b: 30, a: 255)))
	}

	@Test func rotatedShapePushesAndPopsItsTransform() {
		let shape = CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 40, height: 20),
							   rotation: Float.pi / 4, color: RGBA8(r: 1, g: 2, b: 3, a: 255))
		let scene = CanvaScene(shapes: [shape])
		let camera = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(scene: scene, camera: camera,
							 chrome: CanvaChrome(showGrid: false), into: &recording)
		#expect(recording.primitives.contains(.save))
		#expect(recording.primitives.contains(.restore))
	}

	@Test func displayListLayoutIsTheD7HeaderPlusPrimitives() {
		let scene = singleShapeScene()
		let camera = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: .zero)
		var encoder = DisplayListEncoder()
		CanvaRenderer.render(scene: scene, camera: camera,
							 chrome: CanvaChrome(showGrid: false), into: &encoder)
		encoder.finish()
		#expect(encoder.byteCount == 8 + 25 + 21 + 21 + 1)
		#expect(Array(encoder.bytes.prefix(8)) == DisplayListEncoder.header)
		#expect(encoder.bytes.last == DisplayListEncoder.Opcode.end.rawValue)
	}

	@Test func theWholeDocumentEncodesAsOneDisplayList() {
		let scene = CanvaScene(count: 10_000, seed: 7)
		var encoder = DisplayListEncoder()
		CanvaRenderer.renderExport(scene: scene, size: SizeF(width: 1600, height: 1000), into: &encoder)
		encoder.finish()
		// 10,000 fill rects at 21 bytes each is 210,000; the rotated shapes add a
		// save/transform/restore each, so the real frame is above 210 kb.
		#expect(encoder.byteCount > 210_000)
		#expect(encoder.byteCount < 262_144)
	}
}

// MARK: - the interaction

@Suite struct CanvaInteractionTests {

	@Test func attachSetsTheDeviceViewport() {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3))
		let painted = interaction.handle(CanvaInputFrame(op: .attach, x: 800, y: 600, pressure: 2))
		#expect(painted)
		#expect(interaction.camera.viewport == SizeF(width: 1600, height: 1200))
		#expect(interaction.camera.dpr == 2)
	}

	@Test func ctrlWheelZoomsAboutTheCursor() {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3))
		_ = interaction.handle(CanvaInputFrame(op: .attach, x: 400, y: 300, pressure: 1))
		let focal = PointF(x: 200, y: 150)
		let before = interaction.camera.worldPoint(fromView: focal)
		_ = interaction.handle(CanvaInputFrame(op: .wheel, x: 200, y: 150, pressure: 1.5, tiltX: 0, tiltY: 0))
		let after = interaction.camera.worldPoint(fromView: focal)
		#expect(abs(after.x - before.x) < 0.01)
		#expect(abs(after.y - before.y) < 0.01)
		#expect(interaction.camera.zoom > 1)
	}

	@Test func wheelWithoutCtrlPans() {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3))
		_ = interaction.handle(CanvaInputFrame(op: .attach, x: 400, y: 300, pressure: 1))
		let before = interaction.camera.offset
		_ = interaction.handle(CanvaInputFrame(op: .wheel, x: 200, y: 150, pressure: 1, tiltX: 16, tiltY: 8))
		#expect(interaction.camera.offset.x < before.x)
		#expect(interaction.camera.offset.y < before.y)
	}

	@Test func aPressSelectsAndADragMovesTheShape() {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3))
		_ = interaction.handle(CanvaInputFrame(op: .attach, x: 400, y: 300, pressure: 1))
		interaction.fitToDocument()
		let target = interaction.scene.shapes.first { interaction.scene.hitTest($0.center) == $0.id }!
		let view = interaction.camera.viewPoint(fromWorld: target.center)
		let cssX = view.x / interaction.camera.dpr
		let cssY = view.y / interaction.camera.dpr
		_ = interaction.handle(CanvaInputFrame(op: .down, flags: 8, pointerID: 1, x: cssX, y: cssY, pressure: 0.5))
		#expect(interaction.scene.selection == [target.id])
		_ = interaction.handle(CanvaInputFrame(op: .move, flags: 8, pointerID: 1, x: cssX + 12, y: cssY + 6, pressure: 0.5))
		_ = interaction.handle(CanvaInputFrame(op: .up, flags: 8, pointerID: 1, x: cssX + 12, y: cssY + 6, pressure: 0.5))
		let moved = interaction.scene.shape(id: target.id)!
		#expect(moved.center.x != target.center.x)
		#expect(moved.center.y != target.center.y)
	}

	@Test func aPenPressStartsAPressureStroke() {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3))
		_ = interaction.handle(CanvaInputFrame(op: .attach, x: 400, y: 300, pressure: 1))
		_ = interaction.handle(CanvaInputFrame(op: .action, actionBytes: Array("tool-pen".utf8)))
		#expect(interaction.chrome.tool == .pen)
		_ = interaction.handle(CanvaInputFrame(op: .down, flags: 1, pointerID: 2, x: 100, y: 100, pressure: 0.9))
		_ = interaction.handle(CanvaInputFrame(op: .move, flags: 1, pointerID: 2, x: 140, y: 120, pressure: 0.4))
		#expect(interaction.chrome.activeStroke != nil)
		_ = interaction.handle(CanvaInputFrame(op: .up, flags: 1, pointerID: 2, x: 160, y: 140, pressure: 0.4))
		#expect(interaction.scene.strokes.count == 1)
		#expect(interaction.chrome.activeStroke == nil)
	}
}
