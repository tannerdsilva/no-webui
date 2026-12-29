import Testing
import WebUICanvas
import WebUISync
import WebUIWire

// MARK: - WebUICanvas and WebUISync public API surface pins
//
// the two capability modules the workspace targets link had no pin suite.
// `WebUICanvas` is the canvalite scene, camera, renderer and resource half;
// `WebUISync` is the D10 CRDT half. every initializer, label and factory below
// is referenced at compile time, and the assertions are the contracts each
// family documents. note `HLC` is `WebUIWire`'s (the wire leaf), not
// `WebUISync`'s — it is imported from `WebUIWire` here, as the sync types
// themselves do.

// MARK: - helpers and conformers

private func pinShape(
	id: UInt32,
	x: Float = 0,
	y: Float = 0,
	width: Float = 10,
	height: Float = 10
) -> CanvaShape {
	CanvaShape(
		id: id,
		center: PointF(x: x, y: y),
		size: SizeF(width: width, height: height),
		rotation: 0,
		color: RGBA8(r: 255, g: 0, b: 0, a: 255),
		imageID: 0,
		baseSize: nil,
		poseScale: 1,
		poseStamp: .zero
	)
}

/// a document the undo manager can invert: every edit is an additive step.
private struct PinEditDocument: UndoableDocument {
	var value: Int = 0

	mutating func apply(_ edit: Int, at stamp: HLC) -> Int? {
		value += edit
		return -edit
	}

	func transform(_ edit: Int, at stamp: HLC) -> Int? {
		edit
	}
}

// MARK: - WebUICanvas

@Test("WebUICanvas pins the scene, shape and stroke vocabulary")
func canvasScenePins() {
	// geometry: PointF / SizeF / RectF / RGBA8.
	#expect(PointF(x: 1, y: 2).x == 1)
	#expect(PointF(x: 1, y: 2).y == 2)
	#expect(SizeF(width: 3, height: 4).height == 4)
	#expect(RectF(x: 0, y: 0, width: 3, height: 4).width == 3)
	#expect(RectF.zero == RectF(x: 0, y: 0, width: 0, height: 0))
	#expect(RGBA8(r: 1, g: 2, b: 3, a: 4).packed == 0x0403_0201)
	#expect(RGBA8.white.a == 255)
	#expect(RGBA8.clear.a == 0)

	// CanvaShape: the full initializer label set and its geometry.
	let shape = pinShape(id: 1, x: 100, y: 50, width: 20, height: 10)
	#expect(shape.id == 1)
	#expect(shape.center == PointF(x: 100, y: 50))
	#expect(shape.size == SizeF(width: 20, height: 10))
	#expect(shape.rotation == 0)
	#expect(shape.imageID == 0)
	#expect(shape.poseScale == 1)
	#expect(shape.poseStamp == .zero)
	#expect(shape.baseSize == shape.size)
	#expect(shape.localRect == RectF(x: -10, y: -5, width: 20, height: 10))
	#expect(shape.bounds == RectF(x: 90, y: 45, width: 20, height: 10))
	#expect(shape.contains(PointF(x: 100, y: 50)))
	#expect(!shape.contains(PointF(x: 0, y: 0)))
	let rotated = CanvaShape(
		id: 2,
		center: PointF(x: 0, y: 0),
		size: SizeF(width: 20, height: 10),
		rotation: Float.pi / 2,
		color: RGBA8.white
	)
	#expect(rotated.bounds.height > rotated.bounds.width, "a quarter turn swaps the bounds")
	#expect(rotated.contains(PointF(x: 0, y: 0)))

	// CanvaGizmoHandle / CanvaSnapGuide / CanvaStroke / CanvaTool / CanvaChrome.
	#expect(CanvaGizmoHandle.allCases.count == 10)
	#expect(CanvaGizmoHandle.rotate.rawValue == 9)
	let guide = CanvaSnapGuide(x: 5, y: nil, from: 0, to: 10)
	#expect(guide.x == 5)
	#expect(guide.y == nil)
	#expect(guide.from == 0)
	#expect(guide.to == 10)
	var stroke = CanvaStroke(baseWidth: 3, color: RGBA8.black)
	#expect(stroke.isEmpty)
	stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 1))
	#expect(stroke.isEmpty, "one sample draws nothing")
	stroke.append(CanvaStroke.Sample(x: 10, y: 0, pressure: 1))
	#expect(!stroke.isEmpty)
	#expect(stroke.samples.count == 2)
	#expect(stroke.samples[1].x == 5, "the second sample is smoothed halfway to the raw point")
	#expect(stroke.width(at: 1) == 3)
	#expect(stroke.width(at: 9) == 0)
	#expect(stroke.widths().count == 2)
	#expect(stroke.bounds.width == 11)
	#expect(CanvaTool.select.rawValue == 0)
	#expect(CanvaTool.pen.rawValue == 1)
	let chrome = CanvaChrome(
		marquee: RectF(x: 0, y: 0, width: 1, height: 1),
		guides: [guide],
		activeStroke: stroke,
		showGrid: false,
		tool: .pen
	)
	#expect(chrome.marquee != nil)
	#expect(chrome.guides.count == 1)
	#expect(chrome.activeStroke == stroke)
	#expect(chrome.showGrid == false)
	#expect(chrome.tool == .pen)
	#expect(CanvaChrome().showGrid)
	#expect(CanvaChrome().tool == .select)

	// CanvaScene: ordering, lookup, selection, hits and strokes.
	let scene = CanvaScene(shapes: [pinShape(id: 2, x: 200), pinShape(id: 1)])
	#expect(scene.count == 2)
	#expect(scene.shapes.map(\.id) == [1, 2], "the scene sorts shapes by id")
	#expect(scene.shape(id: 2)?.center == PointF(x: 200, y: 0))
	#expect(scene.shape(id: 9) == nil)
	#expect(scene.position(of: 2) == 1)
	#expect(scene.hitTest(PointF(x: 0, y: 0)) == 1)
	#expect(scene.hitTest(PointF(x: 1_000, y: 1_000)) == nil)
	#expect(scene.ids(in: RectF(x: -20, y: -20, width: 40, height: 40)) == [1])
	#expect(scene.marquee(RectF(x: -20, y: -20, width: 40, height: 40)) == [1])
	#expect(scene.worldBounds.width > 0)
	var editable = scene
	editable.select([1, 2])
	#expect(editable.selection == [1, 2])
	#expect(editable.selectionBounds.width > 0)
	editable.clearSelection()
	#expect(editable.selection.isEmpty)
	editable.select([1])
	editable.moveShape(1, by: PointF(x: 5, y: 5))
	#expect(editable.shape(id: 1)?.center == PointF(x: 5, y: 5))
	editable.moveSelection(by: PointF(x: 1, y: 1))
	#expect(editable.shape(id: 1)?.center == PointF(x: 6, y: 6))
	editable.addToSelection(2)
	#expect(editable.selection == [1, 2])
	editable.deleteSelection()
	#expect(editable.count == 0)
	#expect(editable.selection.isEmpty)
	editable.addStroke(stroke)
	#expect(editable.strokes.count == 1)

	// the seeded proof document and the pose bookkeeping.
	let seeded = CanvaScene(count: 100, seed: 7)
	#expect(seeded.count == 100)
	#expect(seeded.poseDigest() == CanvaScene(count: 100, seed: 7).poseDigest(), "the seed is deterministic")
	#expect(seeded.stampedShapeIDs().isEmpty)
	var posed = seeded
	posed.markPose(shapeID: 3, scale: 2, stamp: HLC(epochSeconds: 5, counter: 1, peerID: 1))
	#expect(posed.stampedShapeIDs() == [3])
	#expect(posed.poseFields(of: 3)?.scale == 2)
	#expect(posed.poseFields(of: 3)?.stamp == HLC(epochSeconds: 5, counter: 1, peerID: 1))
	#expect(posed.poseVersion == 1)
	#expect(posed.shape(id: 3)?.poseScale == 2)
	#expect(posed.poseDigest() != seeded.poseDigest())
	#expect(posed.poseDigest().count == 16)
	let fields = CanvaScene.PoseFields(x: 1, y: 2, rotation: 3, scale: 4, stamp: .zero)
	#expect(fields.x == 1)
	#expect(fields.rotation == 3)
	#expect(fields.scale == 4)
}

@Test("WebUICanvas pins the camera, renderer, display list and mirrors")
func canvasRenderPins() {
	// CanvasCamera: construction, clamping, the transform and conversions.
	let camera = CanvasCamera(
		viewport: SizeF(width: 800, height: 600),
		zoom: 2,
		dpr: 2,
		offset: PointF(x: 10, y: 20),
		zoomConstraint: .interactive
	)
	#expect(camera.viewport == SizeF(width: 800, height: 600))
	#expect(camera.zoom == 2)
	#expect(camera.dpr == 2)
	#expect(camera.offset == PointF(x: 10, y: 20))
	#expect(camera.scale == 4)
	#expect(camera.zoomConstraint == .interactive)
	#expect(camera.transform == AffineTransform2D(a: 4, b: 0, c: 0, d: 4, tx: -40, ty: -80))
	#expect(camera.frustum == RectF(x: 10, y: 20, width: 200, height: 150))
	#expect(camera.viewCenter == PointF(x: 400, y: 300))
	#expect(camera.viewPoint(fromWorld: PointF(x: 10, y: 20)) == PointF(x: 0, y: 0))
	#expect(camera.worldPoint(fromView: PointF(x: 0, y: 0)) == PointF(x: 10, y: 20))
	#expect(CanvasCamera(viewport: .zero, zoom: 1e9).zoom == CanvasCamera.zoomRange.upperBound)
	#expect(CanvasCamera(viewport: .zero, zoom: 0).zoom == CanvasCamera.zoomRange.lowerBound)
	#expect(CanvasCamera(viewport: .zero, dpr: 99).dpr == CanvasCamera.dprRange.upperBound)
	#expect(CanvasCamera.zoomRange == 0.05...64)
	#expect(CanvasCamera.exportZoomRange == 1e-4...1e6)
	#expect(CanvasCamera.dprRange == 1...4)
	#expect(CanvasCamera.viewportRange == 0...16_384)
	#expect(CanvasCamera.ZoomConstraint.positive.zoomRange == CanvasCamera.exportZoomRange)
	let exportCamera = CanvasCamera.export(viewport: SizeF(width: 100, height: 100), zoom: 100_000)
	#expect(exportCamera.zoom == 100_000)
	#expect(exportCamera.dpr == 1)
	#expect(exportCamera.zoomConstraint == .positive)

	// CanvaRenderer: the same frame into any GraphicsContext.
	let scene = CanvaScene(shapes: [pinShape(id: 1)])
	let fitted = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: PointF(x: -50, y: -50))
	var recorder = RecordingGraphicsContext()
	CanvaRenderer.render(
		scene: scene,
		camera: fitted,
		chrome: CanvaChrome(),
		palette: SurfacePalette(appearance: .dark),
		into: &recorder
	)
	#expect(!recorder.primitives.isEmpty)
	#expect(recorder.primitives.contains { primitive in
		if case .setTransform = primitive { return true }
		return false
	})
	let firstPass = recorder.primitives.count
	recorder.reset()
	var scratch: [UInt32] = []
	CanvaRenderer.render(
		scene: scene,
		camera: fitted,
		chrome: CanvaChrome(),
		palette: SurfacePalette(appearance: .light),
		visibleScratch: &scratch,
		into: &recorder
	)
	#expect(recorder.primitives.count == firstPass, "the scratch door emits the same frame")
	recorder.reset()
	#expect(recorder.primitives.isEmpty)
	let fittedExport = CanvaRenderer.exportCamera(for: scene, size: SizeF(width: 400, height: 300))
	#expect(fittedExport.zoomConstraint == .positive)
	#expect(fittedExport.dpr == 1)

	// CanvaRenderer.svg / CanvaSVG / SVGContext: the host-side svg sink.
	let svg = CanvaSVG(
		scene: scene,
		camera: fitted,
		chrome: CanvaChrome(),
		palette: SurfacePalette(appearance: .light),
		accessibilityLabel: "Board"
	)
	#expect(svg.markup.html.contains("<svg"))
	#expect(svg.markup.html.contains("aria-label=\"Board\""))
	#expect(svg.markup.html.contains("<rect"))
	#expect(CanvaRenderer.svg(scene: scene, camera: fitted).html.contains("<svg"))
	var svgContext = SVGContext()
	svgContext.save()
	svgContext.setTransform(AffineTransform2D.translation(x: 1, y: 2))
	svgContext.fillRect(RectF(x: 0, y: 0, width: 10, height: 10), color: RGBA8.black)
	svgContext.restore()
	#expect(svgContext.elements.count == 1)
	#expect(svgContext.markup.contains("<rect"))

	// DisplayListEncoder / DisplayListBuffer: the display list bytes.
	#expect(DisplayListEncoder.version == 1)
	#expect(DisplayListEncoder.header == [0x57, 0x44, 0x4C, 0x31, 0x01, 0x00, 0x00, 0x00])
	#expect(DisplayListEncoder.header(opaqueBackground: true)[5] == 0x01)
	#expect(DisplayListEncoder.Opcode.allCases.count == 8)
	#expect(DisplayListEncoder.Opcode.fillRect.rawValue == 0x05)
	#expect(CanvasTextAlignment.left.rawValue == 0)
	var list = DisplayListBuffer(initialCapacity: 64)
	let byteCount = list.encode(opaqueBackground: false) { encoder in
		encoder.save()
		encoder.setTransform(AffineTransform2D.translation(x: 1, y: 2))
		encoder.clipRect(RectF(x: 0, y: 0, width: 1, height: 1))
		encoder.fillRect(RectF(x: 1, y: 2, width: 3, height: 4), color: RGBA8.white)
		encoder.drawImage(7, src: RectF(x: 0, y: 0, width: 1, height: 1), dst: RectF(x: 0, y: 0, width: 2, height: 2))
		encoder.fillText("a", x: 0, y: 0, size: 12, alignment: .left, color: RGBA8.black)
		encoder.restore()
	}
	#expect(byteCount == list.byteCount)
	#expect(byteCount > 8)
	#expect(Array(list.bytes.prefix(8)) == DisplayListEncoder.header)
	#expect(list.capacity >= 64)
	#expect(list.withSealedBytes { $0.count } == byteCount)

	// CanvasA11yMirror: the non-visual tree beside the frame.
	let mirror = CanvasA11yMirror(
		root: CanvasA11yMirror.Node(role: .grid, label: "Sheet", rowCount: 1, columnCount: 1, children: [
			CanvasA11yMirror.Node(role: .row, row: 1, children: [
				CanvasA11yMirror.Node(role: .gridcell, text: "A1", column: 1, key: "a1"),
			]),
		])
	)
	#expect(mirror.label == "Sheet")
	#expect(mirror.markup.contains("role=\"grid\""))
	#expect(mirror.markup.contains("A1"))
	#expect(mirror.json.contains("\"grid\""))
	#expect(mirror.activeKey == nil)
	#expect(CanvasA11yMirror.Role.listItem.rawValue == "listitem")
	#expect(CanvasA11yMirror.Role.allCases.count == 11)
	#expect(CanvasA11yMirror.Node(role: .text, token: IDToken(seed: "pin")).domID == IDToken(seed: "pin").domID)
	#expect(CanvasA11yMirror.Node(role: .text, key: "k").domID == "k")

	// CanvaPoseHash: the digest arithmetic two replicas share.
	#expect(CanvaPoseHash.hex(UInt64(0)) == "0000000000000000")
	#expect(CanvaPoseHash.hex([UInt8]()) == "cbf29ce484222325")
	#expect(CanvaPoseHash.hex([1, 2]).count == 16)
	#expect(CanvaPoseHash.StreamingHasher.offsetBasis == 0xcbf2_9ce4_8422_2325)
	#expect(CanvaPoseHash.StreamingHasher.prime == 0x0000_0100_0000_01b3)
	var poseBytes: [UInt8] = []
	CanvaPoseHash.append(shapeID: 1, x: 2, y: 3, rotation: 0, scale: 1, stamp: .zero, into: &poseBytes)
	#expect(poseBytes.count == 36)
	var hasher = CanvaPoseHash.StreamingHasher()
	hasher.combine(shapeID: 1, x: 2, y: 3, rotation: 0, scale: 1, stamp: .zero)
	#expect(hasher.digest == CanvaPoseHash.hex(poseBytes), "the streaming hasher is the byte door's twin")
	#expect(hasher.value != CanvaPoseHash.StreamingHasher.offsetBasis)

	// CanvaInputOp / CanvaInputFrame: the pointer frame vocabulary.
	#expect(CanvaInputOp.allCases.count == 10)
	#expect(CanvaInputOp.down.rawValue == 0x01)
	#expect(CanvaInputOp.trap.rawValue == 0x7F)
	let inputFrame = CanvaInputFrame(
		op: .move,
		flags: 1,
		pointerID: 7,
		x: 10,
		y: 20,
		pressure: 0.5,
		tiltX: 3,
		tiltY: 4,
		samples: [CanvaInputFrame.Sample(x: 1, y: 2, pressure: 0.25)],
		actionBytes: [1, 2]
	)
	#expect(inputFrame.op == .move)
	#expect(inputFrame.flags == 1)
	#expect(inputFrame.pointerID == 7)
	#expect(inputFrame.x == 10)
	#expect(inputFrame.y == 20)
	#expect(inputFrame.tiltX == 3)
	#expect(inputFrame.tiltY == 4)
	#expect(inputFrame.samples.count == 1)
	#expect(inputFrame.actionBytes == [1, 2])
	#expect(CanvaInputFrame.Sample(x: 1, y: 2, pressure: 0.25).pressure == 0.25)

	// the resource tables: Tile / TileKey / TilePool / BitmapLRU.
	let tileKey = TileKey(x: 1, y: 2)
	#expect(tileKey.x == 1)
	#expect(tileKey.y == 2)
	let tile = Tile(key: tileKey, slot: 0, byteCount: 1_024, isDirty: true, stamp: 9)
	#expect(tile.isDirty)
	#expect(tile.stamp == 9)
	#expect(tile.byteCount == 1_024)
	let pool = TilePool(maxEvictionHistory: 8)
	#expect(pool.count == 0)
	#expect(pool.isWithinCap)
	let lru = BitmapLRU(maxEvictionHistory: 8)
	#expect(lru.isEmpty)
	#expect(lru.count == 0)
	#expect(BrowserHandleKey(kind: .image, id: 4) == BrowserHandleKey(kind: .image, id: 4))
	#expect(lru.contains(BrowserHandleKey(kind: .image, id: 4)) == false)
}

// MARK: - WebUISync

@Suite("canvas and sync surface pins")
struct CanvasSyncSurfacePinSuite {

	@Test("WebUISync pins the state vector and the LWW map")
	func syncRegisterPins() {
		// StateVector: the catch-up half.
		var vector = StateVector()
		#expect(vector.count == 0)
		#expect(vector.peers.isEmpty)
		#expect(vector[1] == 0)
		let observed = vector.observe(1, 5)
		let duplicate = vector.observe(1, 5)
		let stale = vector.observe(1, 2)
		#expect(observed)
		#expect(!duplicate, "a duplicate observation changes nothing")
		#expect(stale == false, "a stale observation changes nothing")
		#expect(vector[1] == 5)
		let observedStamp = vector.observe(HLC(epochSeconds: 0, counter: 3, peerID: 2))
		#expect(observedStamp)
		#expect(vector[2] == 3)
		#expect(vector.count == 2)
		#expect(vector.peers == [1, 2])
		#expect(StateVector().encoded == [0, 0, 0, 0])
		#expect(StateVector.decode(vector.encoded) == vector)
		#expect(StateVector.decode([0]) == nil)
		let a = StateVector([1: 5, 2: 3])
		let b = StateVector([1: 4, 3: 9])
		#expect(a.dominates(StateVector([1: 4])))
		#expect(a.dominates(b) == false)
		#expect(b.dominates(a) == false)
		#expect(a.concurrent(with: b))
		#expect(a.missingCounts(from: b) == [3: 9])
		var merged = b
		let mergedCount = merged.merge(a)
		#expect(mergedCount == 2)
		#expect(merged[1] == 5)
		#expect(merged[2] == 3)
		#expect(merged[3] == 9)
		#expect(StateVector.decode(merged.encoded) == merged)

		// LWWMap: per-key maxima over HLC's total order, with tombstones.
		var map = LWWMap<String, Int>()
		let s1 = HLC(epochSeconds: 1, counter: 0, peerID: 1)
		let s2 = HLC(epochSeconds: 2, counter: 0, peerID: 1)
		#expect(map.count == 0)
		#expect(map.liveCount == 0)
		let firstSet = map.set(10, for: "a", at: s1)
		let equalSet = map.set(5, for: "a", at: s1)
		let newerSet = map.set(5, for: "a", at: s1.tick())
		let secondSet = map.set(20, for: "a", at: s2)
		#expect(firstSet)
		#expect(!equalSet, "an equal stamp keeps the existing value")
		#expect(newerSet, "a greater stamp wins")
		#expect(map.value(for: "a") == 20)
		#expect(secondSet)
		#expect(map.stamp(for: "a") == s2)
		#expect(map.keys == ["a"])
		#expect(map.liveCount == 1)
		#expect(map.tombstoneCount == 0)
		#expect(map.entry(for: "a")?.isTombstone == false)
		let removed = map.remove(for: "a", at: s2)
		#expect(removed, "a tombstone wins an equal-stamp tie")
		#expect(map.value(for: "a") == nil)
		#expect(map.liveCount == 0)
		#expect(map.tombstoneCount == 1)
		#expect(map.keys.isEmpty)
		#expect(map.count == 1)
		#expect(map.entry(for: "a")?.isTombstone == true)
		var other = LWWMap<String, Int>()
		other.set(99, for: "b", at: s1)
		let mapChange = map.merge(other)
		#expect(mapChange == 1)
		#expect(map.value(for: "b") == 99)
		#expect(map == LWWMap([
			"a": LWWMap<String, Int>.Entry(value: nil, stamp: s2),
			"b": LWWMap<String, Int>.Entry(value: 99, stamp: s1),
		]))
		#expect(LWWMap<String, Int>(["b": LWWMap<String, Int>.Entry(value: 1, stamp: s1)]).liveCount == 1)
		#expect(LWWMap<String, Int>.Entry(value: 1, stamp: s1).isTombstone == false)
		#expect(LWWMap<String, Int>.Entry(value: nil, stamp: s1).isTombstone)
	}

	@Test("WebUISync pins the tree, sequence and key CRDTs")
	func syncTreeAndSequencePins() {
		// CycleFreeTree: replicated parent pointers that never cycle.
		var tree = CycleFreeTree<String>()
		#expect(tree.isEmpty)
		#expect(tree.count == 0)
		#expect(tree.nodes.isEmpty)
		let t0 = HLC(epochSeconds: 10, counter: 0, peerID: 1)
		let rootAssigned = tree.assign(nil, to: "root", at: t0)
		let childAssigned = tree.assign("root", to: "child", at: t0.tick())
		#expect(rootAssigned)
		#expect(childAssigned)
		#expect(tree.parent(of: "child") == "root")
		#expect(tree.parent(of: "root") == nil)
		#expect(tree.children(of: "root") == ["child"])
		#expect(tree.children(of: nil) == ["root"])
		#expect(tree.roots == ["root"])
		#expect(tree.nodes == ["child", "root"])
		#expect(tree.count == 2)
		#expect(!tree.isEmpty)
		#expect(tree.contains("child"))
		#expect(!tree.hasCycle)
		#expect(tree.isAncestor("root", of: "child"))
		#expect(!tree.isAncestor("child", of: "root"))
		#expect(tree.assignment(for: "child") == CycleFreeTree<String>.Assignment(parent: "root", stamp: t0.tick()))
		let staleAssign = tree.assign("other", to: "child", at: t0)
		#expect(!staleAssign, "an older stamp loses")
		// a later assign that would close a cycle is resolved, never kept.
		_ = tree.assign("child", to: "root", at: t0.tick().tick())
		#expect(!tree.hasCycle, "the resolver dropped one edge of the cycle")
		#expect(tree.nodes == ["child", "root"])
		var treeReplica = CycleFreeTree<String>()
		let treeMerged = treeReplica.merge(tree)
		#expect(treeMerged == 2)
		#expect(treeReplica.parent(of: "child") == tree.parent(of: "child"))
		#expect(treeReplica.roots == tree.roots)
		let treeMergedAgain = treeReplica.merge(tree)
		#expect(treeMergedAgain == 0, "a second merge changes nothing")

		// FugueSequence: the sequence CRDT with a tombstone delete.
		var sequence = FugueSequence<String>()
		#expect(sequence.isEmpty)
		#expect(sequence.visibleCount == 0)
		let a = HLC(epochSeconds: 100, counter: 0, peerID: 1)
		let b = HLC(epochSeconds: 100, counter: 1, peerID: 1)
		let c = HLC(epochSeconds: 100, counter: 2, peerID: 1)
		let insertedA = sequence.insert("a", at: 0, id: a)
		let insertedB = sequence.insert("b", at: 1, id: b)
		#expect(insertedA != nil)
		#expect(insertedB != nil)
		#expect(sequence.values == ["a", "b"])
		#expect(sequence.visibleCount == 2)
		#expect(sequence.nodeCount == 2)
		#expect(sequence.tombstoneCount == 0)
		#expect(sequence.visibleIDs == [a, b])
		#expect(sequence.allIDs == [a, b])
		#expect(sequence.contains(a))
		#expect(sequence.node(a)?.value == "a")
		#expect(sequence.node(a)?.parent == nil)
		let outOfRange = sequence.insert("x", at: 99, id: c)
		let duplicateInsert = sequence.insert("dup", at: 0, id: a)
		#expect(outOfRange == nil, "an out-of-range index mints nothing")
		#expect(duplicateInsert == nil, "a duplicate id is refused")
		let deletedB = sequence.delete(b)
		#expect(deletedB)
		#expect(sequence.values == ["a"])
		#expect(sequence.isDeleted(b))
		#expect(sequence.tombstoneCount == 1)
		#expect(sequence.visibleCount == 1)
		let deletedAgain = sequence.delete(b)
		#expect(!deletedAgain, "a delete is idempotent")
		var sequenceReplica = FugueSequence<String>()
		let node = FugueSequence<String>.Node(id: a, parent: nil, side: .right, value: "a")
		let appliedInsert = sequenceReplica.apply(.insert(node))
		let replayedInsert = sequenceReplica.apply(.insert(node))
		let appliedDelete = sequenceReplica.apply(.delete(a))
		#expect(appliedInsert)
		#expect(!replayedInsert, "a duplicate insert is a no-op")
		#expect(appliedDelete)
		#expect(sequenceReplica.values.isEmpty)
		#expect(sequenceReplica.isDeleted(a))
		#expect(FugueSequence<String>.Side.right.rawValue == 1)
		#expect(FugueSequence<String>.Side.left.rawValue == 0)
		#expect(FugueSequence<String>.Node(id: a, parent: nil, side: .left, value: "a").side == .left)

		// FractionalKey: the reorder key between two neighbours.
		#expect(FractionalKey.minimum.isMinimum)
		#expect(FractionalKey.minimum.bytes.isEmpty)
		#expect(FractionalKey(128).bytes == [128])
		#expect(FractionalKey(bytes: [1, 0]).bytes == [1], "trailing zero bytes are stripped")
		#expect(FractionalKey.minimum < FractionalKey(1))
		#expect(FractionalKey(1) < FractionalKey(2))
		#expect(!(FractionalKey(2) < FractionalKey(1)))
		let low = FractionalKey(1)
		let high = FractionalKey(2)
		let middle = FractionalKey.between(low, high)
		#expect(middle != nil)
		if let middle {
			#expect(low < middle)
			#expect(middle < high)
		}
		#expect(FractionalKey.between(low, low) == nil, "an empty interval mints nothing")
		#expect(FractionalKey.between(nil, nil) == FractionalKey(128))
		#expect(low.successor() == high)
		#expect(FractionalKey.between(low, nil) == low.successor())

		// EditHistory / EditRecord / UndoableDocument: the bounded undo manager.
		var document = PinEditDocument()
		var history = EditHistory<PinEditDocument>(origin: 1)
		#expect(history.origin == 1)
		#expect(EditHistory<PinEditDocument>.stepLimit == 200)
		#expect(!history.canUndo)
		#expect(!history.canRedo)
		#expect(!history.isTransactionOpen)
		#expect(history.undoCount == 0)
		#expect(history.redoCount == 0)
		let stamp = HLC(epochSeconds: 500, counter: 0, peerID: 1)
		let recorded = history.record(2, origin: 1, in: &document, at: stamp)
		#expect(recorded)
		#expect(document.value == 2)
		#expect(history.undoCount == 1)
		#expect(history.canUndo)
		// a foreign origin applies the edit but is never recorded
		let foreign = history.record(3, origin: 2, in: &document, at: stamp.tick())
		#expect(!foreign)
		#expect(document.value == 5)
		#expect(history.undoCount == 1)
		let undone = history.undo(in: &document, at: stamp.tick().tick())
		#expect(undone.count == 1)
		#expect(undone.first?.edit == -2)
		#expect(undone.first?.stamp == stamp.tick().tick())
		#expect(document.value == 3)
		#expect(history.canRedo)
		#expect(history.redoCount == 1)
		let redone = history.redo(in: &document, at: stamp.tick().tick().tick())
		#expect(redone.count == 1)
		#expect(document.value == 5)
		#expect(!history.canRedo)

		// a transaction groups its edits into one undo step
		var txDocument = PinEditDocument()
		var txHistory = EditHistory<PinEditDocument>(origin: 7)
		txHistory.beginTransaction()
		#expect(txHistory.isTransactionOpen)
		let txFirst = txHistory.record(1, origin: 7, in: &txDocument, at: stamp)
		let txSecond = txHistory.record(1, origin: 7, in: &txDocument, at: stamp.tick())
		#expect(txFirst)
		#expect(txSecond)
		#expect(txDocument.value == 2)
		#expect(txHistory.undoCount == 0, "an open transaction pushes no step yet")
		let committed = txHistory.commitTransaction()
		#expect(committed)
		#expect(!txHistory.isTransactionOpen)
		#expect(txHistory.undoCount == 1)
		let secondCommit = txHistory.commitTransaction()
		#expect(secondCommit == false, "no transaction is open")
		let txUndone = txHistory.undo(in: &txDocument, at: stamp.tick().tick())
		#expect(txUndone.count == 2)
		#expect(txDocument.value == 0)
		#expect(EditRecord(edit: 4, stamp: stamp).edit == 4)
		#expect(EditHistory<PinEditDocument>.Step(edits: [1], inverses: [-1], origin: 7, stamp: stamp).origin == 7)
	}
}
