// the render and export doors: the frame and export encodes, the
// host-captured export reply and the legacy action frame path.

import WebUICanvas
import WebUIWire

extension CanvaInteraction {

	// MARK: - the export reply

	/// store one host-captured export; `true` when it answered the armed request.
	///
	/// the reply carries its request id, and the id is the kind plus one, so the
	/// kind needs no table kept between the render that armed the capture and the
	/// event that answers it. a reply that does not answer the request this
	/// replica currently holds armed — a stale frame, another island's export on
	/// the same page, a second kind armed before the first answered — is dropped,
	/// which is what keeps the two islands on the phase-2 page from trading
	/// captures.
	///
	/// a stored capture is a repaint, and the armed request is spent: the export
	/// must not re-fire on the next frame.
	@discardableResult
	public mutating func captureExport(request: UInt32, ok: Bool, bytes: [UInt8]) -> Bool {
		guard ok, !bytes.isEmpty,
		      let kind = CanvaWorkspace.exportKind(forRequest: request),
		      exportRequest?.kind == kind
		else { return false }
		export = CanvaExport(kind: kind, bytes: bytes)
		reduce(.exportDone)
		pendingFullPaint = true
		return true
	}

	// MARK: - actions (legacy frame path)

	/// match an action payload against the toolbar's ascii names.
	///
	/// the island's action door decodes ``CanvaAction``; this stays for the
	/// binary `CanvaInputFrame` path the renderer's tests drive.
	package static func actionName(_ bytes: [UInt8]) -> String? {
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

	/// encode the current frame into the state's own buffer and flush it through
	/// the graphics hostcall.
	///
	/// `fullDocument` paints every shape (the first paint and the export path);
	/// otherwise the renderer culls against the frustum. on a host build the
	/// flush is the documented no-op, so a test can still assert the encoder's
	/// bytes before they are dropped.
	///
	/// the buffer and the visible-id scratch are the state's own, so a
	/// steady-state frame neither allocates nor grows either: this is the door a
	/// caller that owns the interaction mutably drives per frame.
	@discardableResult
	public mutating func renderFrame(fullDocument: Bool = false) -> Int {
		// the renderer reads these three by value: capturing them keeps the
		// closure's only access to `self` the scratch's own storage, which the
		// frame buffer's exclusive borrow does not overlap.
		let scene = self.scene
		let camera = self.camera
		let chrome = self.chrome
		frameBuffer.encode { encoder in
			Self.paint(
				scene: scene,
				camera: camera,
				chrome: chrome,
				fullDocument: fullDocument,
				visibleScratch: &self.visibleScratch,
				into: &encoder
			)
		}
		frameBuffer.withSealedBytes { buffer in
			WebUIGraphics.flushCanvas(buffer.baseAddress.map { UnsafeRawPointer($0) }, length: buffer.count)
		}
		return frameBuffer.byteCount
	}

	/// encode the whole document at `width` × `height` device pixels and flush.
	@discardableResult
	public mutating func renderExport(width: Float, height: Float) -> Int {
		var encoder = DisplayListEncoder()
		CanvaRenderer.renderExport(scene: scene, size: SizeF(width: width, height: height), into: &encoder)
		encoder.finish()
		encoder.flush()
		return encoder.byteCount
	}

	/// encode one frame into `encoder` without flushing it.
	///
	/// the island's `render(_:host:)` uses this: it hands the finished bytes to
	/// `host.flushSurface` instead of reaching for the graphics import itself.
	/// the state arrives there by value, so the visible-id scratch cannot be the
	/// state's own; the frame buffer can still be reused, which is what the
	/// island's local ``DisplayListBuffer`` is.
	public func encode(fullDocument: Bool, into encoder: inout DisplayListEncoder) {
		var scratch: [UInt32] = []
		Self.paint(
			scene: scene,
			camera: camera,
			chrome: chrome,
			fullDocument: fullDocument,
			visibleScratch: &scratch,
			into: &encoder
		)
	}

	/// run one renderer call and seal the frame it produced.
	///
	/// static because both encode doors call it — the state's own (with its
	/// reused scratch) and the island's (with its local one) — and a static
	/// call inside a buffer's closure touches no stored property of `self`.
	private static func paint(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome,
		fullDocument: Bool,
		visibleScratch: inout [UInt32],
		into encoder: inout DisplayListEncoder
	) {
		if fullDocument {
			CanvaRenderer.renderExport(scene: scene, size: camera.viewport, into: &encoder)
		} else {
			CanvaRenderer.render(scene: scene, camera: camera, chrome: chrome, visibleScratch: &visibleScratch, into: &encoder)
		}
		encoder.finish()
	}
}
