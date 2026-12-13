import Testing
import WebUICanvaWorkspace
import WebUICanvas
import WebUIWire

// the canvalite collaboration suite (d12, n3a).
//
// three claims are worth a test rather than a caption:
//
// - the op codec is byte-exact (the server and the browser decode the same 38
//   bytes, so a field reorder must fail here, not in a browser);
// - the pose state is the shape's own stamp, and the merge is one comparison —
//   converging whatever order the records arrive in, and idempotent under a
//   replay (the reconnect path drains an outbox);
// - one gesture is one undo step, and its inverse is a *write*: a fresh stamp
//   that reaches the room like any other local edit.
//
// before n3a this file pinned `CanvaSyncDocument` (`LWWMap<UInt32, CanvaPose>`).
// the s5 spike priced that dictionary inside the artifact at 8,061 B, over the
// slice's gate, so the pose map is gone and the stamp lives on `CanvaShape`.

// MARK: - SHA-256

@Suite struct WireSHA256Tests {
	@Test("sha-256 matches the fips vectors")
	func knownVectors() {
		#expect(SHA256Digest.hex([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
		#expect(SHA256Digest.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
		#expect(SHA256Digest.hex(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
			== "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
	}

	@Test("sha-256 pads a block boundary correctly")
	func blockBoundary() {
		// 56 bytes is exactly where the length field no longer fits beside the
		// 0x80 terminator, so this pins the second padding block.
		let text = String(repeating: "a", count: 56)
		#expect(SHA256Digest.hex(Array(text.utf8))
			== "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
	}
}

// MARK: - the wire unit

@Suite struct CanvaSyncRecordTests {
	@Test("a record round-trips through its 38 wire bytes")
	func codecRoundTrip() {
		let original = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0x0102_0304, pose: CanvaPose(x: 12.5, y: -3.25, rotation: 0.5, scale: 1.75)),
			stamp: HLC(epochSeconds: 0x0102_0304_0506_0708, counter: 0x0a0b_0c0d, peerID: 0x0e0f_1011)
		)
		let bytes = original.encoded
		#expect(bytes.count == CanvaSyncRecord.payloadByteCount)
		#expect(bytes[0] == 1)
		#expect(bytes[2] == 0x01)
		#expect(bytes[3] == 0x02)
		#expect(bytes[4] == 0x03)
		#expect(bytes[5] == 0x04)
		// the stamp is the last 16 bytes, big-endian.
		#expect(Array(bytes[22..<30]) == [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
		#expect(CanvaSyncRecord(payload: bytes) == original)
	}

	@Test("a malformed or short payload is refused")
	func codecRejects() {
		#expect(CanvaSyncRecord(payload: [1, 0, 0]) == nil)
		#expect(CanvaSyncRecord(payload: []) == nil)
		var bytes = [UInt8](repeating: 0, count: CanvaSyncRecord.payloadByteCount)
		bytes[0] = 9
		#expect(CanvaSyncRecord(payload: bytes) == nil)
	}
}

// MARK: - the per-shape stamp

@Suite struct CanvaPoseMergeTests {
	private func scene() -> CanvaScene {
		CanvaScene(shapes: [
			CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 10, g: 20, b: 30, a: 255)),
			CanvaShape(id: 1, center: PointF(x: 250, y: 25), size: SizeF(width: 100, height: 50),
					   color: RGBA8(r: 40, g: 50, b: 60, a: 255)),
		])
	}

	private func stamp(_ second: UInt64, _ counter: UInt32 = 0, _ peer: UInt32 = 1) -> HLC {
		HLC(epochSeconds: second, counter: counter, peerID: peer)
	}

	@Test("the stamp is resident on the shape record")
	func stampLivesOnTheShape() {
		var scene = scene()
		#expect(scene.shape(id: 0)?.poseStamp == .zero)
		let applied = scene.applyPose(shapeID: 0, x: 10, y: 20, rotation: 0, scale: 1, stamp: stamp(2))
		#expect(applied)
		#expect(scene.shape(id: 0)?.poseStamp == stamp(2))
		#expect(scene.shape(id: 0)?.center == PointF(x: 10, y: 20))
		// the untouched shape keeps the zero stamp, so it is not in the document.
		#expect(scene.stampedShapeIDs() == [0])
	}

	@Test("a newer stamp wins and an older one is ignored")
	func staleWriteLoses() {
		var scene = scene()
		let newer = scene.applyPose(shapeID: 0, x: 100, y: 0, rotation: 0, scale: 1, stamp: stamp(5))
		#expect(newer)
		let stale = scene.applyPose(shapeID: 0, x: 999, y: 999, rotation: 0, scale: 1, stamp: stamp(4))
		#expect(!stale)
		#expect(scene.shape(id: 0)?.center == PointF(x: 100, y: 0))
		let newest = scene.applyPose(shapeID: 0, x: 200, y: 0, rotation: 0, scale: 1, stamp: stamp(6))
		#expect(newest)
		#expect(scene.shape(id: 0)?.center == PointF(x: 200, y: 0))
	}

	@Test("applying the same record twice changes nothing")
	func idempotentReplay() {
		var scene = scene()
		let first = scene.applyPose(shapeID: 0, x: 33, y: 44, rotation: 0, scale: 1, stamp: stamp(7, 2))
		#expect(first)
		let digest = scene.poseDigest()
		let replay = scene.applyPose(shapeID: 0, x: 33, y: 44, rotation: 0, scale: 1, stamp: stamp(7, 2))
		#expect(!replay)
		#expect(scene.poseDigest() == digest)
	}

	@Test("two replicas converge whatever order the records arrive in")
	func orderFreeConvergence() {
		let records = [
			(shape: UInt32(0), pose: CanvaPose(x: 10, y: 20, rotation: 0, scale: 1), stamp: stamp(100, 0, 1)),
			(shape: UInt32(0), pose: CanvaPose(x: 30, y: 40, rotation: 0.1, scale: 1.1), stamp: stamp(100, 1, 2)),
			(shape: UInt32(1), pose: CanvaPose(x: 50, y: 60, rotation: 0, scale: 0.5), stamp: stamp(101, 0, 1)),
			(shape: UInt32(0), pose: CanvaPose(x: 70, y: 80, rotation: 0, scale: 1), stamp: stamp(99, 5, 3)),
		]
		var forward = scene()
		var backward = scene()
		for item in records {
			forward.applyPose(shapeID: item.shape, x: item.pose.x, y: item.pose.y,
							  rotation: item.pose.rotation, scale: item.pose.scale, stamp: item.stamp)
		}
		for item in records.reversed() {
			backward.applyPose(shapeID: item.shape, x: item.pose.x, y: item.pose.y,
							   rotation: item.pose.rotation, scale: item.pose.scale, stamp: item.stamp)
		}
		#expect(forward.poseDigest() == backward.poseDigest())
		#expect(forward.shape(id: 0)?.center == PointF(x: 30, y: 40))
		#expect(forward.stampedShapeIDs().count == 2)
	}

	@Test("the scene and the room's document hash the same bytes")
	func digestParity() {
		var scene = scene()
		var document = CanvaPoseDocument()
		let records = [
			CanvaSyncRecord(op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 4, y: 5, rotation: 0.1, scale: 2)),
							stamp: stamp(9, 0, 3)),
			CanvaSyncRecord(op: CanvaSyncOp(shapeID: 1, pose: CanvaPose(x: -7, y: 8, rotation: -0.2, scale: 0.5)),
							stamp: stamp(9, 1, 3)),
		]
		for record in records {
			scene.applyPose(shapeID: record.op.shapeID, x: record.op.pose.x, y: record.op.pose.y,
							rotation: record.op.pose.rotation, scale: record.op.pose.scale, stamp: record.stamp)
			document.apply(record)
		}
		#expect(scene.poseDigest() == document.digest())
		#expect(document.liveCount == 2)
	}

	@Test("the document refuses a duplicate and a stale record")
	func documentMerge() {
		var document = CanvaPoseDocument()
		let newer = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 3, pose: CanvaPose(x: 1, y: 2, rotation: 0, scale: 1)),
			stamp: stamp(10)
		)
		let older = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 3, pose: CanvaPose(x: 9, y: 9, rotation: 0, scale: 1)),
			stamp: stamp(8)
		)
		let inserted = document.apply(newer)
		#expect(inserted)
		let duplicate = document.apply(newer)
		#expect(!duplicate)
		let olderResult = document.apply(older)
		#expect(!olderResult)
		#expect(document.pose(of: 3) == CanvaPose(x: 1, y: 2, rotation: 0, scale: 1))
		#expect(document.stamp(of: 3) == stamp(10))
	}

	@Test("apply's single search and the streaming digest agree with the canonical bytes")
	func canvaPoseDocumentApplyAndDigestParity() {
		var document = CanvaPoseDocument()
		var winning: [UInt32: (pose: CanvaPose, stamp: HLC)] = [:]
		// 100 writes over 40 shapes, in an order that keeps landing in the middle
		// of the register: the insert path and the update path share one search,
		// and an insert that guessed its index would show up as a misordered
		// `shapeIDs` here rather than as a digest mismatch nobody can explain.
		// `17` and `40` are coprime, so every shape is visited more than once.
		for step in 0..<100 {
			let shapeID = UInt32((step * 17 + 3) % 40)
			let record = CanvaSyncRecord(
				op: CanvaSyncOp(
					shapeID: shapeID,
					pose: CanvaPose(
						x: Float(step) * 1.5 - 20,
						y: Float(step) * -0.75 + 8,
						rotation: Float(step % 7) * 0.125,
						scale: 1 + Float(step % 5) * 0.2
					)
				),
				stamp: stamp(5_000 + UInt64(step), 0, 9)
			)
			let applied = document.apply(record)
			#expect(applied)
			winning[shapeID] = (record.op.pose, record.stamp)
		}
		#expect(document.liveCount == winning.count)
		#expect(document.shapeIDs == winning.keys.sorted())
		for (shapeID, expected) in winning {
			#expect(document.pose(of: shapeID) == expected.pose)
			#expect(document.stamp(of: shapeID) == expected.stamp)
		}
		// `digest()` streams the six fields `canonicalBytes()` writes, in the same
		// order, so the byte door is the witness the streaming one is checked
		// against.
		#expect(document.digest() == CanvaPoseHash.hex(document.canonicalBytes()))
		// a stale record changes nothing and leaves the ascending order the
		// single search depends on intact.
		let stale = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 7, pose: CanvaPose(x: -1, y: -1, rotation: 0, scale: 1)),
			stamp: stamp(1, 0, 9)
		)
		let appliedStale = document.apply(stale)
		#expect(!appliedStale)
		#expect(document.shapeIDs == winning.keys.sorted())
		#expect(document.digest() == CanvaPoseHash.hex(document.canonicalBytes()))
	}
}

// MARK: - the interaction's outbox and its undo stack

@Suite struct CanvaInteractionSyncTests {
	/// a 100-shape board with a viewport and a fitted camera, so a pointer
	/// sample lands on a shape this replica owns.
	private func interaction() -> CanvaInteraction {
		var interaction = CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3), peerID: 12)
		_ = interaction.handle(CanvaInputFrame(op: .attach, x: 800, y: 600, pressure: 1))
		interaction.fitToDocument()
		return interaction
	}

	/// the css-pixel point that presses a shape whose centre is its own hit.
	private func pressPoint(_ interaction: CanvaInteraction) -> (shape: CanvaShape, x: Float, y: Float)? {
		guard let shape = interaction.scene.shapes.first(where: { interaction.scene.hitTest($0.center) == $0.id }) else {
			return nil
		}
		let view = interaction.camera.viewPoint(fromWorld: shape.center)
		return (shape, view.x / interaction.camera.dpr, view.y / interaction.camera.dpr)
	}

	@Test("a drag stamps the moved shapes and queues their records")
	func dragEmitsRecords() {
		var interaction = interaction()
		guard let target = pressPoint(interaction) else {
			Issue.record("no pressable shape")
			return
		}
		_ = interaction.handle(CanvaInputFrame(op: .down, flags: 8, pointerID: 1, x: target.x, y: target.y, pressure: 0.5), now: 1_000)
		_ = interaction.handle(CanvaInputFrame(op: .move, flags: 8, pointerID: 1, x: target.x + 12, y: target.y + 6, pressure: 0.5), now: 1_010)
		_ = interaction.handle(CanvaInputFrame(op: .up, flags: 8, pointerID: 1, x: target.x + 12, y: target.y + 6, pressure: 0.5), now: 1_020)
		let records = interaction.drainPoseRecords()
		#expect(!records.isEmpty)
		#expect(records.allSatisfy { $0.stamp.peerID == 12 })
		#expect(records.contains { $0.op.shapeID == target.shape.id })
		#expect(interaction.poseDigest() != CanvaInteraction(config: CanvaWorkspaceConfig(count: 100, seed: 3)).poseDigest())
		// draining twice yields nothing: the outbox is the send.
		#expect(interaction.drainPoseRecords().isEmpty)
	}

	@Test("one gesture is one undo step and its inverse is a fresh write")
	func gestureGroupsAndUndoes() {
		var interaction = interaction()
		guard let target = pressPoint(interaction) else {
			Issue.record("no pressable shape")
			return
		}
		_ = interaction.handle(CanvaInputFrame(op: .down, flags: 8, pointerID: 1, x: target.x, y: target.y), now: 2_000)
		_ = interaction.handle(CanvaInputFrame(op: .move, flags: 8, pointerID: 1, x: target.x + 12, y: target.y + 6), now: 2_010)
		_ = interaction.handle(CanvaInputFrame(op: .up, flags: 8, pointerID: 1, x: target.x + 12, y: target.y + 6), now: 2_020)
		let moved = interaction.scene.shape(id: target.shape.id)?.center
		#expect(moved != target.shape.center)
		_ = interaction.drainPoseRecords()
		let undone = interaction.undo(now: 2_030)
		#expect(undone)
		#expect(interaction.scene.shape(id: target.shape.id)?.center == target.shape.center)
		// the inverse is a write, not a rewind: it carries a newer stamp and it
		// reaches the room like any other local edit.
		let inverses = interaction.drainPoseRecords()
		#expect(!inverses.isEmpty)
		let redone = interaction.redo(now: 2_040)
		#expect(redone)
		#expect(interaction.scene.shape(id: target.shape.id)?.center == moved)
	}

	@Test("a remote record with a newer stamp wins, an older one is ignored")
	func remoteRecordMerge() {
		var interaction = interaction()
		let newer = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 100, y: 200, rotation: 0.5, scale: 1.5)),
			stamp: HLC(epochSeconds: 9_000, counter: 0, peerID: 77)
		)
		let appliedNewer = interaction.applyRemote(newer)
		#expect(appliedNewer)
		#expect(interaction.scene.shape(id: 0)?.center == PointF(x: 100, y: 200))
		let stale = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 0, y: 0, rotation: 0, scale: 1)),
			stamp: HLC(epochSeconds: 1, counter: 0, peerID: 77)
		)
		let appliedStale = interaction.applyRemote(stale)
		#expect(!appliedStale)
		#expect(interaction.scene.shape(id: 0)?.center == PointF(x: 100, y: 200))
		// every record the merge rejected queued nothing.
		#expect(interaction.drainPoseRecords().isEmpty)
	}

	@Test("the toolbar verbs reduce and the action frames still name them")
	func actionsReduce() {
		var interaction = interaction()
		#expect(CanvaInteraction.actionName(Array("tool-pen".utf8)) == "tool-pen")
		#expect(CanvaInteraction.actionName(Array("nope".utf8)) == nil)
		_ = interaction.handle(CanvaInputFrame(op: .action, actionBytes: Array("tool-pen".utf8)))
		#expect(interaction.chrome.tool == .pen)
		interaction.reduce(.toolSelect)
		#expect(interaction.chrome.tool == .select)
	}

	@Test("an armed export renders the full document at the export size")
	func exportRequest() {
		var interaction = interaction()
		interaction.reduce(.exportPNG)
		#expect(interaction.exportRequest == CanvaExportRequest(width: CanvaWorkspace.exportWidth, height: CanvaWorkspace.exportHeight))
		interaction.reduce(.exportDone)
		#expect(interaction.exportRequest == nil)
	}

	@Test("a remote pose reaches the spatial index immediately")
	func applyRemoteUpdatesSpatialIndexImmediately() {
		var interaction = interaction()
		// a frustum a long way from the seeded document: nothing lives there, and
		// the shape about to be posed is not the exception.
		let far = RectF(x: 400_000, y: 400_000, width: 200, height: 200)
		#expect(!interaction.scene.ids(in: far).contains(0))
		let record = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0, pose: CanvaPose(x: 400_100, y: 400_100, rotation: 0, scale: 1)),
			stamp: HLC(epochSeconds: 4_000, counter: 0, peerID: 31)
		)
		let applied = interaction.applyRemote(record)
		#expect(applied)
		// no rebuild between the merge and the query: the mutator keeps the index
		// by construction (G06), so the very next frame's frustum walk finds the
		// shape where the record put it.
		#expect(interaction.scene.ids(in: far).contains(0))
		// and the neighbourhood it left no longer answers with it.
		#expect(!interaction.scene.ids(in: interaction.camera.frustum).contains(0))
	}

	@Test("resize clamps a negative and an extreme viewport into the camera's range")
	func resizeClampsNegativeAndExtremeDimensions() {
		var interaction = interaction()
		let resized = interaction.resize(width: -10, height: 1_000_000, dpr: 2)
		#expect(resized)
		// one source for the clamp: `CanvasCamera.setViewport` bounds each axis to
		// 0...16_384 device pixels (G05), and `resize` hands it the css-pixel
		// measurement times the ratio it clamped the dpr to. a second clamp here
		// would be a constant to keep in step with the camera's.
		#expect(interaction.camera.viewport == SizeF(width: 0, height: 16_384))
		#expect(interaction.camera.dpr == 2)
	}

	@Test("the cached pose digest tracks the scene across every pose mutation")
	func cachedPoseDigestMatchesSceneDigest() {
		var interaction = interaction()
		// the mount takes the seeded document's digest, so a replica that has
		// never posed a shape answers the digest door from the cache.
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		#expect(interaction.poseDigest() == interaction.scene.poseDigest())
		guard let target = pressPoint(interaction) else {
			Issue.record("no pressable shape")
			return
		}
		// a local drag: the poses are stamped when the gesture closes, and the
		// cache is taken from the document the gesture left.
		_ = interaction.handle(CanvaInputFrame(op: .down, flags: 8, pointerID: 1, x: target.x, y: target.y), now: 3_000)
		_ = interaction.handle(CanvaInputFrame(op: .move, flags: 8, pointerID: 1, x: target.x + 14, y: target.y + 9), now: 3_010)
		_ = interaction.handle(CanvaInputFrame(op: .up, flags: 8, pointerID: 1, x: target.x + 14, y: target.y + 9), now: 3_020)
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		#expect(interaction.poseDigest() == interaction.scene.poseDigest())
		// a remote pose
		let remote = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 7, pose: CanvaPose(x: 30, y: 40, rotation: 0.25, scale: 1.5)),
			stamp: HLC(epochSeconds: 9_000, counter: 0, peerID: 41)
		)
		let appliedRemote = interaction.applyRemote(remote)
		#expect(appliedRemote)
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		// undo and redo are writes: each re-stamps and re-takes the cache.
		let undone = interaction.undo(now: 3_030)
		#expect(undone)
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		let redone = interaction.redo(now: 3_040)
		#expect(redone)
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		// a delete drops a stamped shape, and the closed gesture re-takes it.
		let deleted = interaction.reduce(.delete, now: 3_050)
		#expect(deleted)
		#expect(interaction.scene.shape(id: target.shape.id) == nil)
		#expect(interaction.cachedPoseDigest == interaction.scene.poseDigest())
		#expect(interaction.poseDigest() == interaction.scene.poseDigest())
	}
}

// MARK: - the region markup

@Suite struct CanvaWorkspaceMarkupTests {
	@Test("the region carries the island name, the action family and the count")
	func markup() {
		let html = CanvaWorkspace.region(CanvaWorkspace.seed("{\"count\":10000}"), width: nil).markup.html
		#expect(html.contains("data-gfx-island=\"canva-workspace\""))
		#expect(html.contains("data-canva-shapes=\"10000\""))
		// `data-gfx-actions` was retired with the legacy gfx shim in n3c-fix:
		// the island's actions carry `data-island-action` now, and the unified
		// host channel is what the region declares.
		#expect(html.contains("data-gfx-events=\"host\""))
		#expect(html.contains("data-gfx-action=\"tool-pen\""))
		#expect(html.contains("data-webui-gfx=\"canva\""))
	}

	@Test("the toolbar's verbs decode as the island's action vocabulary")
	func actionVocabulary() {
		#expect(CanvaAction(parts: [ActionPart("tool-pen")]) == .toolPen)
		#expect(CanvaAction(parts: [ActionPart("export-png")]) == .exportPNG)
		#expect(CanvaAction(parts: [ActionPart("export-done")]) == .exportDone)
		#expect(CanvaAction(parts: [ActionPart("nope")]) == nil)
		#expect(ActionKey(wireID: CanvaAction.toolSelect.key.wireID)?.family == "canva")
	}
}
