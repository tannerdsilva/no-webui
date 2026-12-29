import Foundation
import Testing
import WebUICanvas
import WebUICanvaWorkspace
import WebUIWire

// W1-3: the canvas rotate handle and the signature pad both used a local
// truncated `atan2` series (ratio · (1 − r²/3 + r²·r²/5 − …)), which is ~0.05
// rad (~2.8°) off at the 45° diagonal. both now call `WebUIMath.arcTangent2`.
// these tests pin the shared angle at the axes and 45°, and drive the public
// rotate gesture so the real caller — not just the helper — carries the fix.

@Suite("math accuracy")
struct MathAccuracyTests {
	@Test("arcTangent2 is exact at the axes and the 45 degree diagonal")
	func arcTangent2AxesAndDiagonal() {
		let quarter = Double.pi / 4
		#expect(WebUIMath.arcTangent2(0, 1) == 0)
		#expect(WebUIMath.arcTangent2(1, 0) == Double.pi / 2)
		#expect(WebUIMath.arcTangent2(-1, 0) == -Double.pi / 2)
		#expect(abs(WebUIMath.arcTangent2(0, -1) - Double.pi) < 1e-12)
		#expect(abs(WebUIMath.arcTangent2(1, 1) - quarter) < 1e-12)
		#expect(abs(WebUIMath.arcTangent2(-1, -1) + quarter * 3) < 1e-12)
		#expect(abs(WebUIMath.arcTangent2(1, -1) - quarter * 3) < 1e-12)
		#expect(abs(WebUIMath.arcTangent2(-1, 1) + quarter) < 1e-12)
	}

	@Test("the float projection of arcTangent2 stays inside f32 precision at 45 degrees")
	func floatProjectionAt45Degrees() {
		let projected = Float(WebUIMath.arcTangent2(1, 1))
		#expect(abs(projected - Float.pi / 4) < 1e-6,
			"projected \(projected) should equal \(Float.pi / 4)")
	}

	/// press the shape to select it, then return the world-space point the
	/// rotate handle sits at for the default (zoom 1, dpr 1, offset 0) camera.
	private func selectFirstShape(_ interaction: inout CanvaInteraction) throws -> (shapeID: UInt32, center: PointF, handle: PointF) {
		let shape = try #require(interaction.scene.shape(id: 0))
		let center = shape.center
		let selected = interaction.pointer(PointerSample(
			x: center.x, y: center.y, pressure: 1,
			kind: .mouse, phase: .down, pointerID: 1, buttons: 0x01
		))
		#expect(selected)
		_ = interaction.pointer(PointerSample(
			x: center.x, y: center.y, pressure: 0,
			kind: .mouse, phase: .up, pointerID: 1, buttons: 0
		))
		let bounds = interaction.scene.selectionBounds
		let midX = bounds.minX + bounds.width / 2
		// the handle radius pointerDown asks with is `9 / scale`, and scale is 1.
		let radius: Float = 9
		let handle = PointF(x: midX, y: bounds.minY - radius * 2.4)
		#expect(interaction.scene.gizmoHandle(at: handle, radius: radius) == .rotate)
		return (shape.id, center, handle)
	}

	@Test("a rotate gesture turns the selection by the true 45 degree diagonal")
	func rotateGestureAt45Degrees() throws {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 1, seed: 7), peerID: 1)
		let selected = try selectFirstShape(&interaction)
		guard let before = interaction.scene.shape(id: selected.shapeID) else {
			Issue.record("the selected shape vanished")
			return
		}
		let startRotation = before.rotation
		// press the rotate handle (directly above the bounds centre) ...
		let pressed = interaction.pointer(PointerSample(
			x: selected.handle.x, y: selected.handle.y, pressure: 1,
			kind: .mouse, phase: .down, pointerID: 2, buttons: 0x01
		))
		#expect(pressed)
		// ... drag onto the 45-degree diagonal: -π/2 → π/4 is a 3π/4 turn.
		let moved = interaction.pointer(PointerSample(
			x: selected.center.x + 12, y: selected.center.y + 12, pressure: 1,
			kind: .mouse, phase: .move, pointerID: 2, buttons: 0x01
		))
		#expect(moved)
		let after = try #require(interaction.scene.shape(id: selected.shapeID))
		let expected = startRotation + Float.pi * 3 / 4
		#expect(abs(after.rotation - expected) < 1e-4,
			"rotation \(after.rotation) should be \(expected) (the old series was ~0.0495 rad short)")
	}

	@Test("the axis cases of a rotate gesture are exact")
	func rotateGestureAxisCases() throws {
		// moving straight right of the centre is a quarter turn from -π/2 to 0.
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 1, seed: 7), peerID: 1)
		let selected = try selectFirstShape(&interaction)
		let startRotation = try #require(interaction.scene.shape(id: selected.shapeID)).rotation
		let pressed = interaction.pointer(PointerSample(
			x: selected.handle.x, y: selected.handle.y, pressure: 1,
			kind: .mouse, phase: .down, pointerID: 2, buttons: 0x01
		))
		#expect(pressed)
		let moved = interaction.pointer(PointerSample(
			x: selected.center.x + 40, y: selected.center.y, pressure: 1,
			kind: .mouse, phase: .move, pointerID: 2, buttons: 0x01
		))
		#expect(moved)
		let after = try #require(interaction.scene.shape(id: selected.shapeID))
		let expected = startRotation + Float.pi / 2
		#expect(abs(after.rotation - expected) < 1e-5,
			"rotation \(after.rotation) should be \(expected)")
	}
}
