import Testing
@testable import WebUICanvas
import WebUIWire

// the scene's structural invariants (g06).
//
// three promises the type now keeps by construction, each pinned here rather
// than trusted: `shapes` is ascending and unique whatever a caller hands
// `init(shapes:)`, the spatial index is fresh after every mutator (a stale cell
// is a shape a marquee cannot find), and the pose digest is streamed from the
// same arithmetic the byte encoding is defined by. the last test measures the
// per-pose cost on the proof document, because the incremental world bounds are
// the whole point of the change and a number is the only proof of it.

@Suite struct CanvaSceneIndexTests {

	/// one 100×50 shape centered at `(x, y)`.
	private func shape(
		_ id: UInt32,
		x: Float,
		y: Float,
		width: Float = 100,
		height: Float = 50,
		rotation: Float = 0
	) -> CanvaShape {
		CanvaShape(
			id: id,
			center: PointF(x: x, y: y),
			size: SizeF(width: width, height: height),
			rotation: rotation,
			color: RGBA8(r: 10, g: 20, b: 30, a: 255)
		)
	}

	/// whether the index still holds `id` at the shape's current bounds.
	///
	/// the query answer — not the stored rect alone — is the freshness probe:
	/// a stale cell means `ids(in:)` comes back without the shape.
	private func indexAgrees(_ scene: CanvaScene, _ id: UInt32) -> Bool {
		guard let shape = scene.shape(id: id) else { return false }
		guard scene.index.rect(for: id) == shape.bounds else { return false }
		return scene.ids(in: shape.bounds).contains(id)
	}

	/// a scene whose shape 1 carries a winning pose, with just that id selected.
	private func stampedScene() -> CanvaScene {
		var scene = CanvaScene(shapes: [
			shape(0, x: 50, y: 50),
			shape(1, x: 300, y: 300),
			shape(2, x: 600, y: 100),
		])
		scene.markPose(shapeID: 1, scale: 1, stamp: HLC(epochSeconds: 10, counter: 1, peerID: 1))
		scene.select([1])
		return scene
	}

	// MARK: - sorted and unique by construction (F05)

	@Test func unsortedInputIsSortedAndLookupSucceeds() {
		var scene = CanvaScene(shapes: [shape(5, x: 500, y: 500), shape(2, x: 100, y: 100)])
		#expect(scene.shapes.map { $0.id } == [2, 5])
		#expect(scene.shape(id: 2) != nil)
		#expect(scene.shape(id: 5) != nil)
		#expect(scene.hitTest(PointF(x: 100, y: 100)) == 2)
		#expect(scene.ids(in: scene.shapes[0].bounds) == [2])
		scene.select([2])
		#expect(scene.selection == [2])
		#expect(scene.worldBounds.minX == 50)
		#expect(scene.worldBounds.maxX == 550)
	}

	@Test func duplicateIDsCollapseToTheLastOccurrence() {
		let scene = CanvaScene(shapes: [
			shape(3, x: 50, y: 50),
			shape(9, x: 900, y: 900),
			shape(3, x: 300, y: 300),
		])
		#expect(scene.count == 2)
		#expect(scene.shapes.map { $0.id } == [3, 9])
		// "last wins" is the input order, not the sort's
		#expect(scene.shapes[0].center == PointF(x: 300, y: 300))
		#expect(scene.ids(in: RectF(x: 250, y: 250, width: 100, height: 100)) == [3])
		#expect(scene.ids(in: RectF(x: 0, y: 0, width: 100, height: 100)).isEmpty)
	}

	@Test func anEmptySceneHasNoBoundsAndNoDigest() {
		let scene = CanvaScene(shapes: [CanvaShape]())
		#expect(scene.count == 0)
		#expect(scene.worldBounds == .zero)
		#expect(scene.selectionBounds == .zero)
		#expect(scene.position(of: 0) == nil)
		#expect(scene.poseDigest() == CanvaPoseHash.hex([UInt8]()))
	}

	// MARK: - O(1) dense lookup (F16)

	@Test func denseDocumentsAnswerByPositionAndSparseOnesBySearch() {
		let dense = CanvaScene(count: 500, seed: 7)
		#expect(dense.isDense)
		#expect(dense.position(of: 0) == 0)
		#expect(dense.position(of: 499) == 499)
		#expect(dense.position(of: 500) == nil)
		#expect(dense.shape(id: 499)?.id == 499)

		let sparse = CanvaScene(shapes: [shape(10, x: 10, y: 10), shape(20, x: 200, y: 200)])
		#expect(!sparse.isDense)
		#expect(sparse.position(of: 10) == 0)
		#expect(sparse.position(of: 20) == 1)
		#expect(sparse.position(of: 15) == nil)
		#expect(sparse.shape(id: 20)?.center == PointF(x: 200, y: 200))
	}

	@Test func aDeletionLeavesTheLookupSparseAndCorrect() {
		var scene = CanvaScene(shapes: [
			shape(0, x: 50, y: 50),
			shape(1, x: 250, y: 50),
			shape(2, x: 450, y: 50),
		])
		scene.select([1])
		scene.deleteSelection()
		#expect(scene.count == 2)
		#expect(!scene.isDense)
		#expect(scene.position(of: 0) == 0)
		#expect(scene.position(of: 1) == nil)
		#expect(scene.position(of: 2) == 1)
		#expect(scene.shape(id: 2)?.center == PointF(x: 450, y: 50))
	}

	// MARK: - the index is fresh after every mutator (F01, F14)

	@Test func mutatorsKeepSpatialIndexFresh() {
		var scene = CanvaScene(shapes: [
			shape(0, x: 50, y: 50),
			shape(1, x: 600, y: 400),
			shape(2, x: 50, y: 400),
		])

		// moveShape
		scene.moveShape(1, by: PointF(x: 40, y: 20))
		#expect(indexAgrees(scene, 1))

		// moveSelection
		scene.select([0, 2])
		scene.moveSelection(by: PointF(x: -20, y: -10))
		#expect(indexAgrees(scene, 0))
		#expect(indexAgrees(scene, 2))

		// resizeSelection
		scene.select([0])
		scene.resizeSelection(handle: .southEast, to: PointF(x: 400, y: 400))
		#expect(indexAgrees(scene, 0))

		// rotateSelection
		scene.select([2])
		scene.rotateSelection(by: Float.pi / 4)
		#expect(indexAgrees(scene, 2))

		// applyPose (called outside `#expect`: a mutating call inside the macro
		// expands against an immutable binding)
		let posed = scene.applyPose(
			shapeID: 1,
			x: 900,
			y: 900,
			rotation: 0.5,
			scale: 2,
			stamp: HLC(epochSeconds: 5, counter: 1, peerID: 3)
		)
		#expect(posed)
		#expect(indexAgrees(scene, 1))

		// and the world bounds followed the pose to the far corner
		#expect(scene.worldBounds.maxX >= 900)
		#expect(scene.worldBounds.maxY >= 900)
	}

	@Test func deletingASelectionKeepsEveryOtherCellIndexed() {
		var scene = CanvaScene(count: 200, seed: 7)
		let removed = [scene.shapes[3], scene.shapes[7], scene.shapes[150]]
		scene.select(removed.map { $0.id })
		scene.deleteSelection()
		#expect(scene.count == 197)
		for shape in removed {
			#expect(scene.shape(id: shape.id) == nil)
			#expect(!scene.index.contains(id: shape.id))
			#expect(!scene.ids(in: shape.bounds).contains(shape.id))
		}
		var disagreements = 0
		for shape in scene.shapes where !indexAgrees(scene, shape.id) {
			disagreements += 1
		}
		#expect(disagreements == 0)
	}

	// MARK: - incremental world bounds (F14)

	@Test func worldBoundsFollowMovesAndDeletes() {
		var scene = CanvaScene(shapes: [shape(0, x: 0, y: 0), shape(1, x: 500, y: 500)])
		#expect(scene.worldBounds.minX == -50)
		#expect(scene.worldBounds.maxX == 550)
		// shape 1 owns the far edge, so its move pays the rescan
		scene.moveShape(1, by: PointF(x: 100, y: 0))
		#expect(scene.worldBounds.maxX == 650)
		// ... and deleting it gives the edge back
		scene.select([1])
		scene.deleteSelection()
		#expect(scene.worldBounds.minX == -50)
		#expect(scene.worldBounds.maxX == 50)
	}

	@Test func anInteriorShapeCannotShrinkTheWorldItLeaves() {
		var scene = CanvaScene(shapes: [
			shape(0, x: 0, y: 0),
			shape(1, x: 200, y: 200),
			shape(2, x: 400, y: 400),
		])
		// shape 1 owns no edge, so its move neither shrinks the union nor needs
		// the rescan: the new rect folds in and the far edge follows it out
		scene.moveShape(1, by: PointF(x: 1_000, y: 1_000))
		#expect(scene.worldBounds.minX == -50)
		#expect(scene.worldBounds.maxX == 1_250)
		#expect(scene.worldBounds.maxY == 1_225)
	}

	// MARK: - streaming digest (F15)

	@Test func streamingPoseDigestMatchesByteEncoding() {
		var scene = CanvaScene(count: 200, seed: 7)
		let stampedIDs = scene.shapes.prefix(20).map { $0.id }
		for (offset, id) in stampedIDs.enumerated() {
			guard let shape = scene.shape(id: id) else { continue }
			_ = scene.applyPose(
				shapeID: id,
				x: shape.center.x + Float(offset),
				y: shape.center.y - Float(offset),
				rotation: shape.rotation + 0.125,
				scale: 1,
				stamp: HLC(epochSeconds: 1, counter: UInt32(offset + 1), peerID: 9)
			)
		}

		// the reference: the bytes `CanvaPoseHash.append` writes for the same
		// stamped shapes in ascending id order
		var bytes: [UInt8] = []
		for shape in scene.shapes where shape.poseStamp != .zero {
			CanvaPoseHash.append(
				shapeID: shape.id,
				x: shape.center.x,
				y: shape.center.y,
				rotation: shape.rotation,
				scale: shape.poseScale,
				stamp: shape.poseStamp,
				into: &bytes
			)
		}
		#expect(bytes.count == 20 * 36)
		#expect(scene.poseDigest() == CanvaPoseHash.hex(bytes))

		// and the streaming hasher fed the same fields accumulates the same value
		var hasher = CanvaPoseHash.StreamingHasher()
		for shape in scene.shapes where shape.poseStamp != .zero {
			hasher.combine(
				shapeID: shape.id,
				x: shape.center.x,
				y: shape.center.y,
				rotation: shape.rotation,
				scale: shape.poseScale,
				stamp: shape.poseStamp
			)
		}
		#expect(CanvaPoseHash.hex(hasher.value) == CanvaPoseHash.hex(bytes))
		#expect(hasher.digest == scene.poseDigest())
		#expect(scene.stampedShapeIDs() == stampedIDs)
	}

	@Test func everyPoseMutationAdvancesTheVersionCoherently() {
		let operations: [(name: String, apply: (inout CanvaScene) -> Void)] = [
			("applyPose", { scene in
				_ = scene.applyPose(shapeID: 1, x: 320, y: 300, rotation: 0, scale: 1,
									stamp: HLC(epochSeconds: 11, counter: 0, peerID: 1))
			}),
			("markPose", { scene in
				scene.markPose(shapeID: 1, scale: 2, stamp: HLC(epochSeconds: 12, counter: 0, peerID: 1))
			}),
			("moveShape", { scene in
				scene.moveShape(1, by: PointF(x: 5, y: 5))
			}),
			("moveSelection", { scene in
				scene.moveSelection(by: PointF(x: 5, y: 0))
			}),
			("resizeSelection", { scene in
				scene.resizeSelection(handle: .southEast, to: PointF(x: 700, y: 700))
			}),
			("rotateSelection", { scene in
				scene.rotateSelection(by: 0.25)
			}),
			("deleteSelection", { scene in
				scene.deleteSelection()
			}),
		]
		for operation in operations {
			var scene = stampedScene()
			let digestBefore = scene.poseDigest()
			let versionBefore = scene.poseVersion
			operation.apply(&scene)
			// the contract: a digest that moved always arrives with a version
			// that moved. over-bumping costs a redundant re-read, under-bumping
			// ships a stale digest, so the mutators bump and never skip.
			#expect(scene.poseVersion > versionBefore, "\(operation.name) must advance poseVersion")
			if scene.poseDigest() != digestBefore {
				#expect(scene.poseVersion > versionBefore, "\(operation.name) moved the digest")
			}
		}
	}

	@Test func editsThatCannotMoveTheDigestLeaveTheVersionAlone() {
		var scene = stampedScene()
		let version = scene.poseVersion
		let digest = scene.poseDigest()

		scene.select([0, 2])
		scene.addToSelection(1)
		scene.clearSelection()
		var stroke = CanvaStroke(baseWidth: 4)
		stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 0.5))
		stroke.append(CanvaStroke.Sample(x: 10, y: 10, pressure: 0.5))
		scene.addStroke(stroke)

		#expect(scene.poseVersion == version)
		#expect(scene.poseDigest() == digest)

		// and a deletion only counts when a deleted shape carried a stamp
		var unstamped = CanvaScene(shapes: [shape(0, x: 50, y: 50), shape(1, x: 300, y: 300)])
		let unstampedVersion = unstamped.poseVersion
		unstamped.select([0])
		unstamped.deleteSelection()
		#expect(unstamped.poseVersion == unstampedVersion)
	}

	// MARK: - throughput (F14)

	@Test func applyPoseThroughputOnTenThousandShapes() {
		var scene = CanvaScene(count: 10_000, seed: 7)
		// the replication burst: 200 poses on a band of shapes in the middle of
		// the document. none of them owns a world edge, which is the case the
		// incremental path exists for — an edge owner legitimately pays the
		// rescan, and the point here is that the other 199 shapes do not.
		var targets: [(id: UInt32, x: Float, y: Float, rotation: Float)] = []
		targets.reserveCapacity(200)
		for row in 40..<50 {
			for column in 40..<60 {
				let id = UInt32(row * 100 + column)
				guard let shape = scene.shape(id: id) else { continue }
				targets.append((id, shape.center.x + 2, shape.center.y + 1, shape.rotation))
			}
		}
		#expect(targets.count == 200)

		// one pose first, so the measurement is the burst and not the first
		// touch of a cold index cell
		if let warm = scene.shape(id: 6_000) {
			_ = scene.applyPose(shapeID: warm.id, x: warm.center.x, y: warm.center.y,
								rotation: warm.rotation, scale: 1,
								stamp: HLC(epochSeconds: 1, counter: 1, peerID: 7))
		}

		let worldBefore = scene.worldBounds
		var applied = 0
		let clock = ContinuousClock()
		let start = clock.now
		for index in 0..<targets.count {
			let target = targets[index]
			if scene.applyPose(
				shapeID: target.id,
				x: target.x,
				y: target.y,
				rotation: target.rotation,
				scale: 1,
				stamp: HLC(epochSeconds: 2, counter: UInt32(index + 1), peerID: 7)
			) {
				applied += 1
			}
		}
		let elapsed = clock.now - start
		let milliseconds = Double(elapsed.components.seconds) * 1_000
			+ Double(elapsed.components.attoseconds) / 1e15
		print("applyPose throughput: 200 poses on 10,000 shapes in \(milliseconds) ms")
		// the burst did the work it times: every pose won and moved its shape
		#expect(applied == 200)
		#expect(scene.shape(id: targets[0].id)?.center == PointF(x: targets[0].x, y: targets[0].y))
		#expect(milliseconds < 20, "200 applyPose calls on 10k shapes took \(milliseconds) ms")
		// the poses stayed inside the document, so the world bounds did not move
		// and no rescan was paid
		#expect(scene.worldBounds == worldBefore)
	}
}
