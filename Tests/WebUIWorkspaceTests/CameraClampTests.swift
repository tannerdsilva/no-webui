import Testing
import WebUICanvas
import WebUIWire

// the camera's clamp suite (F08, F10).
//
// the camera is the one value every renderer and every pointer handler reads,
// so it refuses hostile numbers instead of trusting its callers: a resize or
// attach frame cannot install a viewport no framebuffer could hold, and an
// export fit cannot be squeezed into the gesture zoom range.

@Suite struct CameraClampTests {

	@Test func viewportIsClampedAndRejectsNaN() {
		var camera = CanvasCamera(viewport: SizeF(width: 800, height: 600))
		camera.setViewport(SizeF(width: 1_000_000, height: 1_000_000))
		#expect(camera.viewport == SizeF(width: 16_384, height: 16_384))
		camera.setViewport(SizeF(width: -50, height: -50))
		#expect(camera.viewport == SizeF(width: 0, height: 0))
		camera.setViewport(SizeF(width: .nan, height: .nan))
		#expect(camera.viewport == SizeF(width: 0, height: 0))
	}

	@Test func clampedViewportBoundsTheFrustum() {
		let camera = CanvasCamera(viewport: SizeF(width: 4_000_000, height: .infinity), zoom: 1, dpr: 1)
		#expect(camera.viewport == SizeF(width: 16_384, height: 0))
		#expect(camera.frustum.width == 16_384)
		#expect(camera.frustum.height == 0)
	}

	@Test func exportCameraPermitsZoomAboveInteractiveCeiling() {
		let camera = CanvasCamera.export(viewport: SizeF(width: 1024, height: 1024), zoom: 962.56)
		#expect(camera.zoom == 962.56)
		#expect(camera.zoomConstraint == .positive)
		#expect(CanvasCamera(viewport: SizeF(width: 1024, height: 1024), zoom: 962.56).zoom == 64)
	}

	@Test func exportZoomIsClampedToItsOwnRange() {
		#expect(CanvasCamera.export(viewport: SizeF(width: 1024, height: 1024), zoom: 0).zoom == 1e-4)
		#expect(CanvasCamera.export(viewport: SizeF(width: 1024, height: 1024), zoom: 1e9).zoom == 1e6)
		var camera = CanvasCamera.export(viewport: SizeF(width: 1024, height: 1024), zoom: 1)
		camera.setZoom(500)
		#expect(camera.zoom == 500)
	}
}
