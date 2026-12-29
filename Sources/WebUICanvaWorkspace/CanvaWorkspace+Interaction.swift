// the interaction state machine: the frame door, pointer gestures, wheel,
// keys, toolbar actions and the replicated-pose bookkeeping.

import WebUICanvas
import WebUIWire

extension CanvaInteraction {

	// MARK: - frames

	/// apply one pointer frame; `true` when the client should paint.
	///
	/// the coalesced samples are applied in order, so a 240 Hz pen's whole move
	/// lands in one wasm call and one display list. every op leaves the state
	/// consistent: a malformed sample is ignored, a resize never inverts a
	/// shape, and a wheel's focal point stays under the cursor.
	public mutating func handle(_ frame: CanvaInputFrame, now: Double = 0) -> Bool {
		pendingFullPaint = false
		switch frame.op {
		case .attach, .resize:
			let dpr = min(max(frame.pressure, 1), 4)
			camera.setDPR(dpr)
			camera.setViewport(SizeF(width: frame.x * dpr, height: frame.y * dpr))
			pendingFullPaint = true
			return true
		case .down:
			return pointerDown(frame)
		case .move:
			return pointerMove(frame)
		case .up:
			finishGesture(now: now)
			return true
		case .cancel:
			gesture = .none
			gestureStart = []
			chrome.marquee = nil
			chrome.activeStroke = nil
			chrome.guides = []
			return true
		case .wheel:
			return legacyWheel(frame)
		case .action:
			// the binary frame's toolbar verb. the mounted client sends the
			// island's `CanvaAction` frames instead (the action door), but the
			// frame path stays: the renderer's tests drive it directly.
			guard let name = Self.actionName(frame.actionBytes) else { return false }
			switch name {
			case "tool-select": return reduce(.toolSelect)
			case "tool-pen": return reduce(.toolPen)
			case "delete": return reduce(.delete, now: now)
			case "fit": return reduce(.fit)
			default: return false
			}
		case .export:
			exportRequest = CanvaExportRequest(width: frame.x, height: frame.y)
			return true
		case .trap:
			#if DEBUG || WEBUI_FAULT_INJECTION
			// the gate's fault-injection door: read outside linear memory so the
			// engine's recovery path runs against a real trap, not a simulated one.
			// compiled in only for debug builds and the plugin's `--no-strip`
			// cross-build, so a stripped release artifact carries no trap door.
			let pointer = UnsafeRawPointer(bitPattern: Int(frame.pointerID)) ?? UnsafeRawPointer(bitPattern: 1)!
			_ = pointer.load(as: UInt32.self)
			#endif
			return false
		}
	}

	/// apply one standard pointer sample; `true` when the client should paint.
	///
	/// this is the unified door's shape of the same gesture: a `PointerSample`
	/// becomes the `CanvaInputFrame` op the state machine already speaks, so the
	/// pointer pipeline has one implementation and the host's channel layout has
	/// nothing to do with it.
	@discardableResult
	public mutating func pointer(_ sample: PointerSample, now: Double = 0) -> Bool {
		lastPointer = viewPoint(sample.x, sample.y)
		let op: CanvaInputOp
		switch sample.phase {
		case .down: op = .down
		case .move: op = .move
		case .up: op = .up
		case .cancel: op = .cancel
		}
		let flags: UInt8 = (sample.kind == .pen ? 0x01 : 0) | (isShiftHeld ? 0x04 : 0)
		let frame = CanvaInputFrame(
			op: op,
			flags: flags,
			pointerID: sample.pointerID,
			x: sample.x,
			y: sample.y,
			pressure: sample.pressure
		)
		return handle(frame, now: now)
	}

	// MARK: - wheel

	/// apply one `CanvaInputFrame` wheel op: `pressure` is the zoom scale,
	/// `tiltX`/`tiltY` the pan delta.
	///
	/// the binary frame's own vocabulary, kept for the frame door the renderer's
	/// tests drive. the mounted client sends the unified wheel event instead,
	/// whose raw deltas `wheel(dx:dy:modifiers:)` interprets.
	private mutating func legacyWheel(_ frame: CanvaInputFrame) -> Bool {
		pendingFullPaint = false
		let focal = viewPoint(frame.x, frame.y)
		let scale = frame.pressure
		if scale > 0, abs(scale - 1) > 0.0001 {
			camera.setZoom(camera.zoom * scale, focalPoint: focal)
		} else {
			camera.pan(byView: PointF(x: frame.tiltX * camera.dpr, y: frame.tiltY * camera.dpr))
		}
		return true
	}

	/// apply one wheel delta; `true` when the client should paint.
	///
	/// `ctrl` (the trackpad pinch's modifier) zooms about the last pointer
	/// position with the same `exp(-dy/100)` curve the shim used to compute in
	/// javascript; a bare wheel pans. the curve and the clamp live here now — the
	/// shim forwards raw deltas.
	@discardableResult
	public mutating func wheel(dx: Float, dy: Float, modifiers: UInt8) -> Bool {
		pendingFullPaint = false
		let focal = lastPointer
		if modifiers & 0x02 != 0 {
			var scale = 1 - dy * 0.01
			if scale < 0.2 { scale = 0.2 }
			if scale > 5 { scale = 5 }
			camera.setZoom(camera.zoom * scale, focalPoint: focal)
		} else {
			camera.pan(byView: PointF(x: -dx * camera.dpr, y: -dy * camera.dpr))
		}
		return true
	}

	/// apply one container measurement: css pixels and the device ratio.
	@discardableResult
	public mutating func resize(width: Int32, height: Int32, dpr: Float) -> Bool {
		let ratio = min(max(dpr, 1), 4)
		camera.setDPR(ratio)
		camera.setViewport(SizeF(width: Float(width) * ratio, height: Float(height) * ratio))
		pendingFullPaint = true
		return true
	}

	// MARK: - keys

	/// the shortcut table, in swift.
	///
	/// the same verbs the toolbar's buttons carry: `p`/`v` switch tools, delete
	/// removes the selection, `escape` fits the document, and the meta chords are
	/// undo/redo. `true` when the key changed the document. the table lives here
	/// — never in javascript — so the shim forwards keys and knows no commands.
	@discardableResult
	public mutating func key(_ key: String, phase: UInt8, modifiers: UInt8, now: Double = 0) -> Bool {
		isShiftHeld = modifiers & 0x01 != 0
		guard phase == 0 else { return false }
		pendingFullPaint = false
		let meta = modifiers & 0x08 != 0
		let shift = modifiers & 0x01 != 0
		if meta {
			switch key {
			case "z", "Z":
				return shift ? redo(now: now) : undo(now: now)
			case "y", "Y":
				return redo(now: now)
			default:
				return false
			}
		}
		switch key {
		case "p", "P":
			chrome.tool = .pen
			return true
		case "v", "V":
			chrome.tool = .select
			return true
		case "Delete", "Backspace":
			scene.deleteSelection()
			finishGesture(now: now)
			return true
		case "Escape":
			fitToDocument()
			return true
		default:
			return false
		}
	}

	// MARK: - actions

	/// reduce one toolbar verb; `true` when the document changed.
	///
	/// the action door (`IslandEntry`'s reducer) calls this; a verb that only
	/// arms a host capture — the export pair — reports `false` because the
	/// document itself did not move.
	@discardableResult
	public mutating func reduce(_ action: CanvaAction, now: Double = 0) -> Bool {
		pendingFullPaint = false
		switch action {
		case .toolSelect:
			chrome.tool = .select
			return false
		case .toolPen:
			chrome.tool = .pen
			return false
		case .fit:
			fitToDocument()
			return true
		case .delete:
			scene.deleteSelection()
			finishGesture(now: now)
			return true
		case .exportPNG:
			exportRequest = CanvaExportRequest(width: CanvaWorkspace.exportWidth, height: CanvaWorkspace.exportHeight, kind: 0)
			return false
		case .exportSVG:
			exportRequest = CanvaExportRequest(width: CanvaWorkspace.exportWidth, height: CanvaWorkspace.exportHeight, kind: 2)
			return false
		case .exportDone:
			exportRequest = nil
			return false
		}
	}

	// MARK: - replicated poses

	/// the pose writes this replica owes the link and the log.
	///
	/// draining is the send: the artifact's event hook hands each record to
	/// `link_send` (and `log_append` when `.storage` is granted) right after the
	/// handler returns, so the state stays the single source of truth.
	public mutating func drainPoseRecords() -> [CanvaSyncRecord] {
		guard !pendingRecords.isEmpty else { return [] }
		let drained = pendingRecords
		pendingRecords = []
		return drained
	}

	/// apply one remote record under the per-shape last-writer-wins rule.
	///
	/// the stamp is resident on the shape, so the merge is one comparison. the
	/// local clock is pulled past the remote stamp first: a local edit made after
	/// receiving this record always wins, whatever the two wall clocks say.
	@discardableResult
	public mutating func applyRemote(_ record: CanvaSyncRecord) -> Bool {
		guard record.op.kind == .setPose else { return false }
		pendingFullPaint = false
		clock.observe(record.stamp)
		let pose = record.op.pose
		let applied = scene.applyPose(
			shapeID: record.op.shapeID,
			x: pose.x,
			y: pose.y,
			rotation: pose.rotation,
			scale: pose.scale,
			stamp: record.stamp
		)
		if applied { refreshPoseDigest() }
		return applied
	}

	/// the digest of every shape with a winning pose.
	///
	/// the cache is trusted only while it was taken at the scene's current
	/// version, so a frame that follows a pan, a zoom, a marquee or a hover —
	/// none of which touch a pose — answers in O(1) with no allocation, while a
	/// stale cache can never be observed: a version the cache was not taken at
	/// falls back to the scene's own streaming digest.
	public func poseDigest() -> String {
		scene.poseVersion == cachedPoseVersion ? cachedPoseDigest : scene.poseDigest()
	}

	/// re-take the cached digest at the scene's current version.
	private mutating func refreshPoseDigest() {
		cachedPoseDigest = scene.poseDigest()
		cachedPoseVersion = scene.poseVersion
	}

	/// undo the last gesture; `true` when anything moved.
	///
	/// the restore is a new write, not a rewind: it mints a fresh stamp per
	/// shape, so an undo beats a concurrent remote write the way any other local
	/// edit does, and it reaches the room like one. one gesture is one step — the
	/// same granularity the phase-3 proof's undo counted.
	@discardableResult
	public mutating func undo(now: Double = 0) -> Bool {
		guard !undoStep.isEmpty else { return false }
		redoStep = restore(undoStep, now: now)
		undoStep = []
		refreshPoseDigest()
		return true
	}

	/// redo the gesture the last undo took back.
	@discardableResult
	public mutating func redo(now: Double = 0) -> Bool {
		guard !redoStep.isEmpty else { return false }
		undoStep = restore(redoStep, now: now)
		redoStep = []
		refreshPoseDigest()
		return true
	}

	/// apply `steps` under fresh stamps and answer the poses they replaced.
	private mutating func restore(_ steps: [CanvaPoseStep], now: Double) -> [CanvaPoseStep] {
		var replaced: [CanvaPoseStep] = []
		replaced.reserveCapacity(steps.count)
		for entry in steps {
			if let current = scene.poseFields(of: entry.shapeID) {
				replaced.append(CanvaPoseStep(
					shapeID: entry.shapeID,
					pose: CanvaPose(x: current.x, y: current.y, rotation: current.rotation, scale: current.scale)
				))
			}
			let stamp = clock.mint(nowMilliseconds: now, peer: peerID)
			scene.applyPose(
				shapeID: entry.shapeID,
				x: entry.pose.x,
				y: entry.pose.y,
				rotation: entry.pose.rotation,
				scale: entry.pose.scale,
				stamp: stamp
			)
			enqueuePose(entry.shapeID, stamp: stamp)
		}
		return replaced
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
		lastPointer = viewPoint(frame.x, frame.y)
		lastWorld = world
		dragOrigin = world
		chrome.guides = []
		chrome.marquee = nil
		gestureStart = []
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
				rotateStartAngle = Float(WebUIMath.arcTangent2(Double(world.y - rotateCenter.y), Double(world.x - rotateCenter.x)))
				gesture = .rotate
			default:
				gesture = .resize(handle: handle)
			}
			gestureStart = poses(of: scene.selection)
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
			gestureStart = poses(of: scene.selection)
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
		lastPointer = viewPoint(frame.x, frame.y)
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
			let angle = Float(WebUIMath.arcTangent2(Double(world.y - rotateCenter.y), Double(world.x - rotateCenter.x)))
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

	/// close the gesture: publish the pose writes it produced, and close it.
	///
	/// one gesture is one undo step and one batch of records: every shape whose
	/// pose actually moved is stamped, marked and queued, so a drag of a
	/// twelve-shape selection is twelve writes in one frame, not twelve frames.
	private mutating func finishGesture(now: Double = 0) {
		if case .stroke = gesture, let stroke = chrome.activeStroke {
			scene.addStroke(stroke)
		}
		gesture = .none
		chrome.activeStroke = nil
		chrome.marquee = nil
		chrome.guides = []
		publishGesturePoses(now: now)
		refreshPoseDigest()
	}

	/// diff the gesture's start snapshot against the scene and queue the writes.
	private mutating func publishGesturePoses(now: Double) {
		guard !gestureStart.isEmpty else { return }
		var before: [CanvaPoseStep] = []
		for entry in gestureStart {
			guard let current = scene.poseFields(of: entry.shapeID) else { continue }
			let pose = CanvaPose(x: current.x, y: current.y, rotation: current.rotation, scale: poseScale(of: entry.shapeID))
			guard pose != entry.pose else { continue }
			before.append(entry)
			let stamp = clock.mint(nowMilliseconds: now, peer: peerID)
			scene.markPose(shapeID: entry.shapeID, scale: pose.scale, stamp: stamp)
			enqueuePose(entry.shapeID, stamp: stamp)
		}
		gestureStart = []
		guard !before.isEmpty else { return }
		undoStep = before
		redoStep = []
	}

	/// the uniform scale a shape's live size represents over its seeded size.
	private func poseScale(of id: UInt32) -> Float {
		guard let shape = scene.shape(id: id), shape.baseSize.width > 0 else { return 1 }
		return shape.size.width / shape.baseSize.width
	}

	/// the current poses of `ids`, as undo steps.
	private func poses(of ids: [UInt32]) -> [CanvaPoseStep] {
		var steps: [CanvaPoseStep] = []
		steps.reserveCapacity(ids.count)
		for id in ids {
			guard let fields = scene.poseFields(of: id) else { continue }
			steps.append(CanvaPoseStep(
				shapeID: id,
				pose: CanvaPose(x: fields.x, y: fields.y, rotation: fields.rotation, scale: fields.scale)
			))
		}
		return steps
	}

	/// queue one record for the shape's current pose at `stamp`.
	private mutating func enqueuePose(_ id: UInt32, stamp: HLC) {
		guard let fields = scene.poseFields(of: id) else { return }
		pendingRecords.append(CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: id, pose: CanvaPose(
				x: fields.x,
				y: fields.y,
				rotation: fields.rotation,
				scale: fields.scale
			)),
			stamp: stamp
		))
	}
}
