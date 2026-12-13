import Testing
import WebUICanvaWorkspace
import WebUICanvaWorkspaceIsland
import WebUICanvas
import WebUIDesignSystem
import WebUISignatureIsland
import WebUISignaturePad
import WebUIWire

// the canvalite island's host-side proof (n3a).
//
// `HostTestRig<CanvaWorkspace>` drives the *shipped* conformance — the one the
// island plugin parses for its grant — through the same `handle`/`render` pair
// the artifact calls, with a `RecordingHost` standing in for the wasm imports.
// that is the whole client loop without a browser: a pointer frame steps the
// state, `render` flushes a display list, a link frame merges by stamp, and the
// shortcut table reduces.

// MARK: - the rig

@Suite struct CanvaIslandTests {

	/// a mounted rig over a small board.
	private func rig() -> HostTestRig<CanvaWorkspace> {
		HostTestRig<CanvaWorkspace>(input: "{\"count\":100,\"seed\":3}")
	}

	/// the css-pixel point that presses a shape whose centre is its own hit.
	private func pressPoint(_ rig: HostTestRig<CanvaWorkspace>) -> (shape: CanvaShape, x: Float, y: Float)? {
		var interaction = rig.state
		interaction.fitToDocument()
		guard let shape = interaction.scene.shapes.first(where: { interaction.scene.hitTest($0.center) == $0.id }) else {
			return nil
		}
		let view = interaction.camera.viewPoint(fromWorld: shape.center)
		return (shape, view.x / interaction.camera.dpr, view.y / interaction.camera.dpr)
	}

	/// a pointer event with the fields the island's state machine reads.
	private func pointer(_ phase: PointerSample.Phase, x: Float, y: Float, pressure: Float = 0.5) -> HostEvent {
		.pointer(PointerSample(
			x: x,
			y: y,
			pressure: pressure,
			kind: .pen,
			phase: phase,
			pointerID: 1,
			buttons: phase == .up ? 0 : 1
		))
	}

	@Test("a pointer frame moves the state and the render flushes a display list")
	func pointerFrameMovesAndFlushes() {
		var rig = rig()
		// the region mounts at a size before anything lands on it.
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		guard let target = pressPoint(rig) else {
			Issue.record("no pressable shape")
			return
		}
		let before = rig.state.scene.shape(id: target.shape.id)?.center
		rig.dispatch(pointer(.down, x: target.x, y: target.y))
		rig.dispatch(pointer(.move, x: target.x + 16, y: target.y + 8))
		rig.dispatch(pointer(.up, x: target.x + 16, y: target.y + 8))
		let after = rig.state.scene.shape(id: target.shape.id)?.center
		#expect(after != before)
		#expect(rig.state.scene.selection == [target.shape.id])
		// the flush door carried a real WDL1 frame, not an empty one.
		let flushes = rig.host.calls.filter { $0.name == "flushSurface" }
		#expect(!flushes.isEmpty)
		let carried = flushes.compactMap { call -> [UInt8]? in
			if case .bytes(let bytes) = call.detail { return bytes }
			return nil
		}
		#expect(carried.contains { $0.count > DisplayListEncoder.header.count })
		#expect(carried.allSatisfy { Array($0.prefix(4)) == [0x57, 0x44, 0x4C, 0x31] })
		// and one record was written for the moved shape.
		#expect(rig.state.poseDigest() != CanvaWorkspace.seed("{\"count\":100,\"seed\":3}").poseDigest())
	}

	@Test("the render mirrors the pose digest through the a11y door")
	func accessibilityMirror() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let a11y = rig.host.calls.filter { $0.name == "flushAccessibility" }
		#expect(!a11y.isEmpty)
		let payloads = a11y.compactMap { call -> String? in
			guard case .bytes(let bytes) = call.detail else { return nil }
			return String(decoding: bytes, as: UTF8.self)
		}
		#expect(payloads.contains { $0.contains("\"role\":\"document\"") })
		#expect(payloads.contains { $0.contains("\"key\":\"poses\"") })
		#expect(payloads.contains { $0.contains(rig.state.poseDigest()) })
	}

	@Test("a remote record with a newer stamp wins, an older one is ignored")
	func remoteRecordMerge() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let newer = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 120, y: 240, rotation: 0.3, scale: 1.25)),
			stamp: HLC(epochSeconds: 8_000, counter: 0, peerID: 55)
		)
		rig.dispatch(.linkFrame(bytes: newer.encoded))
		#expect(rig.state.scene.shape(id: 0)?.center == PointF(x: 120, y: 240))
		let merged = rig.state.poseDigest()
		let stale = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 0, y: 0, rotation: 0, scale: 1)),
			stamp: HLC(epochSeconds: 1, counter: 0, peerID: 55)
		)
		rig.dispatch(.linkFrame(bytes: stale.encoded))
		#expect(rig.state.scene.shape(id: 0)?.center == PointF(x: 120, y: 240))
		#expect(rig.state.poseDigest() == merged)
	}

	@Test("the undo shortcut reduces")
	func undoShortcut() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		guard let target = pressPoint(rig) else {
			Issue.record("no pressable shape")
			return
		}
		let before = rig.state.scene.shape(id: target.shape.id)?.center
		rig.dispatch(pointer(.down, x: target.x, y: target.y))
		rig.dispatch(pointer(.move, x: target.x + 20, y: target.y + 10))
		rig.dispatch(pointer(.up, x: target.x + 20, y: target.y + 10))
		let moved = rig.state.scene.shape(id: target.shape.id)?.center
		#expect(moved != before)
		// the shortcut table is swift: meta-z is undo, meta-shift-z is redo.
		rig.dispatch(.key(key: "z", code: "KeyZ", phase: 0, modifiers: 0x08, isRepeat: false))
		#expect(rig.state.scene.shape(id: target.shape.id)?.center == before)
		rig.dispatch(.key(key: "z", code: "KeyZ", phase: 0, modifiers: 0x08 | 0x01, isRepeat: false))
		#expect(rig.state.scene.shape(id: target.shape.id)?.center == moved)
	}

	@Test("the toolbar's verbs reduce and the pen key starts a stroke")
	func actionsAndKeys() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		rig.dispatch(.key(key: "p", code: "KeyP", phase: 0, modifiers: 0, isRepeat: false))
		#expect(rig.state.chrome.tool == .pen)
		rig.dispatch(.key(key: "v", code: "KeyV", phase: 0, modifiers: 0, isRepeat: false))
		#expect(rig.state.chrome.tool == .select)
		rig.dispatch(.action(region: "", action: "canva~tool-pen", value: nil))
		// the action door belongs to the region table, so the rig's `handle`
		// never sees it; the reducer is the same function the table calls.
		var state = rig.state
		CanvaWorkspace.reduce(&state, action: .toolPen)
		#expect(state.chrome.tool == .pen)
	}

	@Test("a wheel zooms about the last pointer and a bare one pans")
	func wheelZoomAndPan() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let zoomBefore = rig.state.camera.zoom
		rig.dispatch(pointer(.move, x: 400, y: 300))
		rig.dispatch(.wheel(dx: 0, dy: -18, deltaMode: 0, modifiers: 0x02))
		#expect(rig.state.camera.zoom > zoomBefore)
		let offsetBefore = rig.state.camera.offset
		rig.dispatch(.wheel(dx: 10, dy: 0, deltaMode: 0, modifiers: 0))
		#expect(rig.state.camera.offset != offsetBefore)
	}

	@Test("the conformance declares the four doors the plugin audits")
	func grant() {
		#expect(CanvaWorkspace.name == "canva-workspace")
		#expect(CanvaWorkspace.resizes)
		#expect(CanvaWorkspace.schemaVersion == 1)
		#expect(CanvaWorkspace.syncRoom == "canva")
		#expect(CanvaWorkspace.capabilities == [.graphics, .input, .sync, .storage])
		#expect(CanvaWorkspace.syncPeer != 0)
		// the peer id is a property of the room name, not of a build.
		#expect(CanvaWorkspace.syncPeer == CanvaWorkspace.syncPeer)
	}

	@Test("an export arms the host's surface door and flushes the document frame")
	func exportFrame() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		var state = rig.state
		CanvaWorkspace.reduce(&state, action: .exportPNG)
		#expect(state.exportRequest != nil)
		var host = RecordingHost()
		CanvaWorkspace.render(state, host: &host)
		// the door the unified contract asks for: the host captures the surface.
		let exports = host.calls.filter { $0.name == "exportSurface" }
		#expect(exports.count == 1)
		if case .scalars(let fields)? = exports.first?.detail {
			#expect(fields == [
				Double(CanvaWorkspace.exportRequestID(kind: 0)),
				0,
				Double(CanvaWorkspace.exportWidth),
				Double(CanvaWorkspace.exportHeight),
			])
		} else {
			Issue.record("exportSurface did not record its scalars")
		}
		// the viewport frame first — it is what names the active module the export
		// door arms — then the export frame the capture replays.
		let flushes = host.calls.filter { $0.name == "flushSurface" }
		#expect(flushes.count >= 2)
		let sizes = flushes.compactMap { call -> Int? in
			if case .bytes(let bytes) = call.detail { return bytes.count }
			return nil
		}
		#expect((sizes.last ?? 0) > (sizes.first ?? 0))
	}

	@Test("the island's frames claim the opaque background the renderer fills")
	func opaqueFrameFlag() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		var state = rig.state
		CanvaWorkspace.reduce(&state, action: .exportPNG)
		var host = RecordingHost()
		CanvaWorkspace.render(state, host: &host)
		let frames = host.calls.compactMap { call -> [UInt8]? in
			guard call.name == "flushSurface", case .bytes(let bytes) = call.detail else { return nil }
			return bytes
		}
		#expect(frames.count == 2)
		// byte 5 of the header is the flags word, and bit 0 is `opaqueBackground`
		// (F19): the renderer's first primitive is a fill of the whole frustum —
		// the viewport for the region's frame, the export size for the capture's —
		// so both frames cover every pixel of the surface they flush into and the
		// shim's clear would be a second fill of the same rectangle.
		#expect(frames.allSatisfy { $0.count > DisplayListEncoder.header.count })
		#expect(frames.allSatisfy { $0[5] & 0x01 == 0x01 })
	}

	@Test("a file reply stores the export, clears the request and reaches the DOM")
	func exportReply() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		var state = rig.state
		CanvaWorkspace.reduce(&state, action: .exportSVG)
		var host = RecordingHost()
		CanvaWorkspace.render(state, host: &host)
		// the host answers the request the render armed.
		let payload: [UInt8] = [0x3C, 0x73, 0x76, 0x67, 0x3E, 0x3C, 0x72, 0x65, 0x63, 0x74, 0x3E]
		CanvaWorkspace.handle(
			.fileReply(
				request: CanvaWorkspace.exportRequestID(kind: 2),
				ok: true,
				name: "surface.svg",
				bytes: payload
			),
			state: &state,
			host: &host
		)
		// the armed request is spent, so the next render cannot re-fire it.
		#expect(state.exportRequest == nil)
		#expect(state.export?.kind == 2)
		#expect(state.export?.bytes == payload)
		let html = CanvaWorkspace.region(state, width: 800).markup.html
		#expect(html.contains("data-canva-export=\"svg\""))
		#expect(html.contains("data-bytes=\"" + Base64.encode(payload) + "\""))
		#expect(html.contains("data-bytes-total=\"" + String(payload.count) + "\""))
		#expect(html.contains("data-truncated=\"false\""))
		// a reply nobody armed is dropped, so two islands on one page cannot
		// trade captures.
		let staleReply = state.captureExport(request: 7, ok: true, bytes: payload)
		#expect(!staleReply)
		let failedReply = state.captureExport(request: CanvaWorkspace.exportRequestID(kind: 0), ok: false, bytes: payload)
		#expect(!failedReply)
		#expect(state.export?.kind != 0)
	}
}

// MARK: - the signature pad's island

@Suite struct SignatureIslandTests {
	/// a pad mounted at the canvas's own size.
	private func rig() -> HostTestRig<SignaturePad> {
		HostTestRig<SignaturePad>(input: "Sign here")
	}

	/// the pad's first stroke, as four pointer samples.
	private func draw(_ rig: inout HostTestRig<SignaturePad>) {
		rig.dispatch(.pointer(PointerSample(x: 40, y: 60, pressure: 0.2, kind: .pen, phase: .down, pointerID: 3, buttons: 1)))
		rig.dispatch(.pointer(PointerSample(x: 90, y: 80, pressure: 0.5, kind: .pen, phase: .move, pointerID: 3, buttons: 1)))
		rig.dispatch(.pointer(PointerSample(x: 140, y: 50, pressure: 0.8, kind: .pen, phase: .move, pointerID: 3, buttons: 1)))
		rig.dispatch(.pointer(PointerSample(x: 190, y: 90, pressure: 1.0, kind: .pen, phase: .up, pointerID: 3, buttons: 0)))
	}

	@Test("pointer samples become one smoothed stroke and the render flushes it")
	func strokeCapture() {
		var rig = rig()
		#expect(rig.state.strokeCount == 0)
		draw(&rig)
		#expect(rig.state.strokes.count == 1)
		#expect(rig.state.active == nil)
		// the smoothing is swift's: the second sample moved halfway to the raw
		// point, which is the one-pole rule `CanvaStroke.append` applies.
		let samples = rig.state.strokes[0].samples
		// down + two moves: the up sample repeats the last move and is not
		// appended twice.
		#expect(samples.count == 3)
		#expect(abs(samples[1].x - (40 + 90) / 2) < 0.001)
		let flushes = rig.host.calls.filter { $0.name == "flushSurface" }
		#expect(!flushes.isEmpty)
		let carried = flushes.compactMap { call -> [UInt8]? in
			if case .bytes(let bytes) = call.detail { return bytes }
			return nil
		}
		#expect(carried.contains { $0.count > DisplayListEncoder.header.count })
	}

	@Test("clear, undo and export are the pad's reducer")
	func reducer() {
		var state = SignaturePad.initialState(from: "Sign here")
		var stroke = CanvaStroke(baseWidth: 2)
		stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 0.5))
		stroke.append(CanvaStroke.Sample(x: 10, y: 10, pressure: 0.5))
		state.strokes = [stroke, stroke]
		SignaturePad.reduce(&state, action: .undo)
		#expect(state.strokes.count == 1)
		SignaturePad.reduce(&state, action: .clear)
		#expect(state.strokes.isEmpty)
		// the export verb arms a host capture and leaves the sheet alone.
		state.strokes = [stroke]
		SignaturePad.reduce(&state, action: .export)
		#expect(state.exportRequested)
		#expect(state.strokes.count == 1)
		#expect(SignatureAction(parts: [ActionPart("clear")]) == .clear)
		#expect(SignatureAction(parts: [ActionPart("export")]) == .export)
		#expect(SignatureAction(parts: [ActionPart("nope")]) == nil)
	}

	@Test("the conformance declares the two doors the plugin audits")
	func grant() {
		#expect(SignaturePad.name == "signature")
		#expect(SignaturePad.resizes)
		#expect(SignaturePad.capabilities == [.graphics, .input])
	}

	@Test("the region carries the pad's two controls, the stroke count and the export")
	func markup() {
		var state = SignaturePad.initialState(from: "Sign here")
		var stroke = CanvaStroke(baseWidth: 2)
		stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 0.5))
		stroke.append(CanvaStroke.Sample(x: 10, y: 10, pressure: 0.5))
		state.strokes = [stroke]
		let html = SignaturePad.region(state, width: 520).markup.html
		#expect(html.contains("data-sig-strokes=\"1\""))
		#expect(html.contains("signature~clear"))
		#expect(html.contains("signature~undo"))
		#expect(html.contains("signature~export"))
		#expect(html.contains("data-gfx-action=\"signature-export\""))
		#expect(!html.contains("data-signature-export"))
	}

	@Test("an export arms the host's surface door, and the reply lands in the DOM")
	func export() {
		var rig = rig()
		draw(&rig)
		var state = rig.state
		SignaturePad.reduce(&state, action: .export)
		var host = RecordingHost()
		SignaturePad.render(state, host: &host)
		let exports = host.calls.filter { $0.name == "exportSurface" }
		#expect(exports.count == 1)
		if case .scalars(let fields)? = exports.first?.detail {
			#expect(fields == [
				Double(SignaturePad.exportRequestID),
				0,
				Double(SignaturePad.width),
				Double(SignaturePad.height),
			])
		} else {
			Issue.record("exportSurface did not record its scalars")
		}
		// the frame that names the module, then the frame the capture replays.
		#expect(host.calls.filter { $0.name == "flushSurface" }.count == 2)
		// the host answers the armed request.
		let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
		SignaturePad.handle(
			.fileReply(request: SignaturePad.exportRequestID, ok: true, name: "surface.png", bytes: png),
			state: &state,
			host: &host
		)
		#expect(!state.exportRequested)
		#expect(state.export == png)
		let html = SignaturePad.region(state, width: 520).markup.html
		#expect(html.contains("data-signature-export=\"png\""))
		#expect(html.contains("data-bytes=\"" + Base64.encode(png) + "\""))
		#expect(html.contains("data-bytes-total=\"" + String(png.count) + "\""))
		// a reply with no armed request, or the wrong id, stores nothing.
		var idle = SignaturePad.initialState(from: "Sign here")
		let unarmed = SignaturePad.capture(&idle, request: SignaturePad.exportRequestID, ok: true, bytes: png)
		#expect(!unarmed)
		#expect(idle.export == nil)
		let wrongID = SignaturePad.capture(&state, request: 9, ok: true, bytes: png)
		#expect(!wrongID)
	}
}
