import WebUICanvas
import WebUIWire

// the canvalite workspace (d8).
//
// this target is the shell half: the region's markup, the input state machine
// that turns pointer frames into scene edits, and the one-frame render call.
// the document, the hit/marquee/gizmo/snap math and the display-list encoder
// live in `WebUICanvas`; the wasm entry lives in `WebUICanvaWorkspaceIsland`.
//
// the state machine is host-testable: every `handle(_:)` is a pure function of
// the frame and the current state, and `renderFrame()` encodes through the same
// `DisplayListEncoder` the island flushes. a test drives a drag and asserts the
// bytes a browser would receive.

// MARK: - CanvaWorkspaceConfig

/// the mount input: how many shapes and which seed.
public struct CanvaWorkspaceConfig: Sendable, Equatable {
	/// the shape count; the proof document is 10,000.
	public var count: Int
	/// the deterministic seed.
	public var seed: UInt64

	public init(count: Int = 10_000, seed: UInt64 = 7) {
		self.count = max(count, 1)
		self.seed = seed
	}

	/// decode `{"count": 10000, "seed": 7}`; a malformed input keeps the proof
	/// document rather than rendering nothing.
	public static func decode(_ input: String) -> CanvaWorkspaceConfig {
		guard let root = try? JSONValue.parse(input), case .object(let object) = root else {
			return CanvaWorkspaceConfig()
		}
		var config = CanvaWorkspaceConfig()
		if case .number(let number)? = object["count"] { config.count = max(Int(number), 1) }
		if case .number(let number)? = object["seed"] { config.seed = UInt64(max(Int(number), 0)) }
		return config
	}
}

// MARK: - CanvaWorkspace

/// the region's markup and its mount input.
public enum CanvaWorkspace: Sendable {
	/// the capability name the engine mounts (`data-webui-island`).
	public static let islandName = "canva-workspace"

	/// the region: a toolbar, the canvas surface, and a status line carrying the
	/// document's measured shape count.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		let config = CanvaWorkspaceConfig.decode(input)
		return Div(class: "canva") {
			Div(class: "canva__toolbar") {
				Element(.span, [.class(ClassName("canva__title"))]) { Text("CanvaLite") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "tool-select"),
					.type("button"),
				]) { Text("Select") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "tool-pen"),
					.type("button"),
				]) { Text("Pen") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "fit"),
					.type("button"),
				]) { Text("Fit") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "delete"),
					.type("button"),
				]) { Text("Delete") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "export-png"),
					.type("button"),
				]) { Text("PNG") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "export-svg"),
					.type("button"),
				]) { Text("SVG") }
			}
			Div(class: "canva__stage") {
				Element(.canvas, [
					.class(ClassName("canva__surface")),
					.data(name: "webui-gfx", value: "canva"),
					.custom(name: "data-gfx-island", value: islandName),
					.tabindex(0),
					.role(.img),
					.aria([.label("CanvaLite workspace")]),
				])
			}
			Div(class: "canva__status") {
				Element(.span, [
					.class(ClassName("canva__count")),
					.data(name: "canva-shapes", value: String(config.count)),
				]) { Text(String(config.count) + " shapes") }
				Element(.span, [.class(ClassName("canva__hint"))]) { Text("drag to pan · ctrl+wheel to zoom · marquee to select") }
			}
		}.viewNode
	}
}

// MARK: - CanvaInteraction

/// the workspace's input state machine.
///
/// one instance owns the scene, the camera, the chrome and the active gesture.
/// `handle(_:)` returns whether the frame changed anything the client should
/// paint, so an idle pointer event never costs a draw.
public struct CanvaInteraction: Sendable {

	/// the document.
	public private(set) var scene: CanvaScene
	/// the viewport camera.
	public private(set) var camera: CanvasCamera
	/// the transient overlays.
	public private(set) var chrome: CanvaChrome

	/// the gesture in progress.
	private enum Gesture: Sendable, Equatable {
		case none
		case marquee(start: PointF)
		case move
		case resize(handle: CanvaGizmoHandle)
		case rotate
		case stroke
	}

	private var gesture: Gesture = .none
	private var dragOrigin: PointF = .zero
	private var lastWorld: PointF = .zero
	private var baseBounds: RectF = .zero
	private var rotateCenter: PointF = .zero
	private var rotateStartAngle: Float = 0
	/// whether the first full-document frame has been painted.
	public private(set) var didPaintFullDocument = false

	/// record that the full-document frame has been painted.
	public mutating func markFullDocumentPainted() {
		didPaintFullDocument = true
	}

	/// build an interaction over a seeded document.
	public init(config: CanvaWorkspaceConfig = CanvaWorkspaceConfig()) {
		scene = CanvaScene(count: config.count, seed: config.seed)
		camera = CanvasCamera()
		chrome = CanvaChrome()
	}

	// MARK: - frames

	/// apply one pointer frame; `true` when the client should paint.
	///
	/// the coalesced samples are applied in order, so a 240 Hz pen's whole move
	/// lands in one wasm call and one display list. every op leaves the state
	/// consistent: a malformed sample is ignored, a resize never inverts a
	/// shape, and a wheel's focal point stays under the cursor.
	public mutating func handle(_ frame: CanvaInputFrame) -> Bool {
		switch frame.op {
		case .attach, .resize:
			let dpr = min(max(frame.pressure, 1), 4)
			camera.setDPR(dpr)
			camera.setViewport(SizeF(width: frame.x * dpr, height: frame.y * dpr))
			return true
		case .down:
			return pointerDown(frame)
		case .move:
			return pointerMove(frame)
		case .up:
			finishGesture()
			return true
		case .cancel:
			gesture = .none
			chrome.marquee = nil
			chrome.activeStroke = nil
			chrome.guides = []
			return true
		case .wheel:
			return wheel(frame)
		case .action:
			return action(frame)
		case .export:
			return true
		case .trap:
			// the gate's fault-injection door: read outside linear memory so the
			// engine's recovery path runs against a real trap, not a simulated one.
			let pointer = UnsafeRawPointer(bitPattern: Int(frame.pointerID)) ?? UnsafeRawPointer(bitPattern: 1)!
			_ = pointer.load(as: UInt32.self)
			return false
		}
	}

	/// the view-space point of a css-pixel sample.
	private func viewPoint(_ x: Float, _ y: Float) -> PointF {
		PointF(x: x * camera.dpr, y: y * camera.dpr)
	}

	private func worldPoint(_ x: Float, _ y: Float) -> PointF {
		camera.worldPoint(fromView: viewPoint(x, y))
	}

	// MARK: - pointer

	private mutating func pointerDown(_ frame: CanvaInputFrame) -> Bool {
		let world = worldPoint(frame.x, frame.y)
		lastWorld = world
		dragOrigin = world
		chrome.guides = []
		chrome.marquee = nil
		let scale = max(camera.scale, 0.0001)

		if chrome.tool == .pen {
			var stroke = CanvaStroke(baseWidth: 4 / scale, color: CanvaRenderer.ink)
			stroke.append(CanvaStroke.Sample(x: world.x, y: world.y, pressure: frame.pressure))
			chrome.activeStroke = stroke
			gesture = .stroke
			return true
		}

		if let handle = scene.gizmoHandle(at: world, radius: 9 / scale) {
			baseBounds = scene.selectionBounds
			switch handle {
			case .move:
				gesture = .move
			case .rotate:
				rotateCenter = PointF(x: baseBounds.minX + baseBounds.width / 2,
									  y: baseBounds.minY + baseBounds.height / 2)
				rotateStartAngle = geometryAtan2(world.y - rotateCenter.y, world.x - rotateCenter.x)
				gesture = .rotate
			default:
				gesture = .resize(handle: handle)
			}
			return true
		}

		if let id = scene.hitTest(world) {
			if frame.isShift {
				scene.addToSelection(id)
			} else {
				scene.select([id])
			}
			baseBounds = scene.selectionBounds
			gesture = .move
			return true
		}

		scene.clearSelection()
		gesture = .marquee(start: world)
		chrome.marquee = RectF(x: world.x, y: world.y, width: 0, height: 0)
		return true
	}

	private mutating func pointerMove(_ frame: CanvaInputFrame) -> Bool {
		var changed = false
		for sample in frame.samples {
			changed = applyMove(worldPoint(sample.x, sample.y), pressure: sample.pressure) || changed
		}
		changed = applyMove(worldPoint(frame.x, frame.y), pressure: frame.pressure) || changed
		return changed
	}

	private mutating func applyMove(_ world: PointF, pressure: Float) -> Bool {
		let scale = max(camera.scale, 0.0001)
		switch gesture {
		case .none:
			return false
		case .marquee(let start):
			let rect = RectF(
				x: min(start.x, world.x), y: min(start.y, world.y),
				width: abs(world.x - start.x), height: abs(world.y - start.y)
			)
			chrome.marquee = rect
			scene.select(scene.marquee(rect, mode: .contains))
			return true
		case .move:
			let delta = PointF(x: world.x - lastWorld.x, y: world.y - lastWorld.y)
			let snapped = scene.snapMove(delta: delta, threshold: 6 / scale)
			scene.moveSelection(by: snapped.delta)
			chrome.guides = snapped.guides
			lastWorld = world
			return true
		case .resize(let handle):
			scene.resizeSelection(handle: handle, to: world)
			chrome.guides = []
			lastWorld = world
			return true
		case .rotate:
			let angle = geometryAtan2(world.y - rotateCenter.y, world.x - rotateCenter.x)
			var delta = angle - rotateStartAngle
			if abs(delta) > .pi * 2 { delta = delta.truncatingRemainder(dividingBy: .pi * 2) }
			rotateStartAngle = angle
			scene.rotateSelection(by: delta)
			lastWorld = world
			return true
		case .stroke:
			guard var stroke = chrome.activeStroke else { return false }
			stroke.append(CanvaStroke.Sample(x: world.x, y: world.y, pressure: pressure))
			chrome.activeStroke = stroke
			lastWorld = world
			return true
		}
	}

	private mutating func finishGesture() {
		if case .stroke = gesture, let stroke = chrome.activeStroke {
			scene.addStroke(stroke)
		}
		gesture = .none
		chrome.activeStroke = nil
		chrome.marquee = nil
		chrome.guides = []
		scene.rebuildIndex()
	}

	// MARK: - wheel

	private mutating func wheel(_ frame: CanvaInputFrame) -> Bool {
		let focal = viewPoint(frame.x, frame.y)
		let scale = frame.pressure
		if scale > 0, abs(scale - 1) > 0.0001 {
			camera.setZoom(camera.zoom * scale, focalPoint: focal)
		} else {
			camera.pan(byView: PointF(x: frame.tiltX * camera.dpr, y: frame.tiltY * camera.dpr))
		}
		return true
	}

	// MARK: - actions

	private mutating func action(_ frame: CanvaInputFrame) -> Bool {
		switch Self.actionName(frame.actionBytes) {
		case "tool-select":
			chrome.tool = .select
		case "tool-pen":
			chrome.tool = .pen
		case "delete":
			scene.deleteSelection()
			finishGesture()
		case "fit":
			fitToDocument()
		default:
			return false
		}
		return true
	}

	/// match an action payload against the toolbar's ascii names.
	///
	/// the island's embedded stdlib has no replacement-decoding `String`
	/// initializer, and an action is a fixed ascii word, so the comparison runs
	/// over bytes and never builds a string for an unknown action.
	public static func actionName(_ bytes: [UInt8]) -> String? {
		for name in ["tool-select", "tool-pen", "delete", "fit"] {
			if bytes == Array(name.utf8) { return name }
		}
		return nil
	}

	/// centre and zoom the camera so the whole document is visible.
	public mutating func fitToDocument() {
		let bounds = scene.worldBounds
		guard !bounds.isEmpty else { return }
		let width = max(bounds.width, 1)
		let height = max(bounds.height, 1)
		let zoom = min(camera.viewport.width / width, camera.viewport.height / height) * 0.92
		camera.setZoom(zoom)
		camera.center(on: PointF(x: bounds.minX + bounds.width / 2,
								 y: bounds.minY + bounds.height / 2))
	}

	// MARK: - rendering

	/// encode the current frame and flush it through the graphics hostcall.
	///
	/// `fullDocument` paints every shape (the first paint and the export path);
	/// otherwise the renderer culls against the frustum. on a host build the
	/// flush is the documented no-op, so a test can still assert the encoder's
	/// bytes before they are dropped.
	@discardableResult
	public mutating func renderFrame(fullDocument: Bool = false) -> Int {
		var encoder = DisplayListEncoder()
		if fullDocument {
			CanvaRenderer.renderExport(scene: scene, size: camera.viewport, into: &encoder)
		} else {
			CanvaRenderer.render(scene: scene, camera: camera, chrome: chrome, into: &encoder)
		}
		encoder.finish()
		let bytes = encoder.byteCount
		encoder.flush()
		return bytes
	}

	/// encode the whole document at `width` × `height` device pixels and flush.
	@discardableResult
	public mutating func renderExport(width: Float, height: Float) -> Int {
		var encoder = DisplayListEncoder()
		CanvaRenderer.renderExport(scene: scene, size: SizeF(width: width, height: height), into: &encoder)
		encoder.finish()
		let bytes = encoder.byteCount
		encoder.flush()
		return bytes
	}
}

// MARK: - geometry trig

/// `atan2` without libm: the wire leaf's series, good enough for a rotate handle.
func geometryAtan2(_ y: Float, _ x: Float) -> Float {
	if x == 0 && y == 0 { return 0 }
	let absX = abs(x)
	let absY = abs(y)
	let maximum = max(absX, absY)
	let minimum = min(absX, absY)
	let ratio = minimum / maximum
	// atan(ratio) for 0...1 by its series, then fold into the quadrant.
	let r2 = ratio * ratio
	var angle = ratio * (1 - r2 / 3 + r2 * r2 / 5 - r2 * r2 * r2 / 7 + r2 * r2 * r2 * r2 / 9)
	if absY > absX { angle = Float.pi / 2 - angle }
	if x < 0 { angle = Float.pi - angle }
	if y < 0 { angle = -angle }
	return angle
}
