import WebUIWire

// the canvalite scene (d8).
//
// this is the pure half of the phase-2 proof: a deterministic ten-thousand-shape
// document, the hit/marquee/gizmo/snap math a workspace needs, and a freehand
// stroke model. nothing here touches a browser, a hostcall or a display list —
// the renderer (`CanvaRender.swift`) encodes it through `GraphicsContext` and
// the island product is the shell that feeds it pointer frames.
//
// every operation is value-shaped and deterministic: the same seed yields the
// same shapes, the same selection yields the same bounds, and the same drag
// yields the same snapped rect on an arm64 host and in the embedded wasm build.
// that is what lets the gate assert a real ten-thousand-shape document instead
// of trusting a number in a caption.

// MARK: - CanvaShape

/// one editable shape: a rotated rectangle with a fill, or a host image.
///
/// `center`/`size` are world-space; `rotation` is radians about the center.
/// `imageID == 0` is a fill rect; any other value is a `drawImage` handle the
/// client's bitmap table owns.
public struct CanvaShape: Sendable, Equatable {
	/// the stable id, ascending in document order.
	public var id: UInt32
	/// the world-space center.
	public var center: PointF
	/// the world-space size.
	public var size: SizeF
	/// rotation about the center, radians.
	public var rotation: Float
	/// the fill color for a rect shape.
	public var color: RGBA8
	/// the host image handle; `0` is a fill rect.
	public var imageID: UInt32
	/// the size the shape was seeded at; ``poseScale`` multiplies it.
	///
	/// a replicated pose carries one uniform scale, so the local size stays
	/// `baseSize × poseScale` and a remote write is idempotent: applying the
	/// same scale twice yields the same geometry.
	public var baseSize: SizeF
	/// the winning pose's uniform scale. `1` until a pose has won.
	public var poseScale: Float
	/// the stamp of the pose that last won; `.zero` until one has.
	public var poseStamp: HLC

	public init(
		id: UInt32,
		center: PointF,
		size: SizeF,
		rotation: Float = 0,
		color: RGBA8,
		imageID: UInt32 = 0,
		baseSize: SizeF? = nil,
		poseScale: Float = 1,
		poseStamp: HLC = .zero
	) {
		self.id = id
		self.center = center
		self.size = size
		self.rotation = rotation
		self.color = color
		self.imageID = imageID
		self.baseSize = baseSize ?? size
		self.poseScale = poseScale
		self.poseStamp = poseStamp
	}

	/// the local (unrotated) rect, centered on the origin.
	public var localRect: RectF {
		RectF(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
	}

	/// the axis-aligned bounds of the rotated shape.
	public var bounds: RectF {
		guard rotation != 0 else {
			return RectF(x: center.x - size.width / 2, y: center.y - size.height / 2,
						 width: size.width, height: size.height)
		}
		let cosine = CanvaScene.cosSin(rotation).0
		let sine = CanvaScene.cosSin(rotation).1
		let halfWidth = size.width / 2
		let halfHeight = size.height / 2
		let ex = abs(cosine) * halfWidth + abs(sine) * halfHeight
		let ey = abs(sine) * halfWidth + abs(cosine) * halfHeight
		return RectF(x: center.x - ex, y: center.y - ey, width: ex * 2, height: ey * 2)
	}

	/// whether `point` (world space) lies inside the rotated shape.
	public func contains(_ point: PointF) -> Bool {
		let dx = point.x - center.x
		let dy = point.y - center.y
		let cosine = CanvaScene.cosSin(-rotation).0
		let sine = CanvaScene.cosSin(-rotation).1
		let localX = dx * cosine - dy * sine
		let localY = dx * sine + dy * cosine
		return abs(localX) <= size.width / 2 && abs(localY) <= size.height / 2
	}
}

// MARK: - CanvaGizmoHandle

/// the nine drag handles a selection shows.
///
/// eight resize handles name a corner or edge; `rotate` is the one handle above
/// the top edge. `move` is not drawn — it is the body drag a press inside the
/// selection starts.
public enum CanvaGizmoHandle: UInt8, Sendable, CaseIterable {
	case move = 0
	case northWest = 1
	case north = 2
	case northEast = 3
	case west = 4
	case east = 5
	case southWest = 6
	case south = 7
	case southEast = 8
	case rotate = 9
}

// MARK: - CanvaSnapGuide

/// one magnetic guide the drag snapped to.
public struct CanvaSnapGuide: Sendable, Equatable {
	/// the world-space x of a vertical guide, or `nil` for a horizontal one.
	public var x: Float?
	/// the world-space y of a horizontal guide, or `nil` for a vertical one.
	public var y: Float?
	/// the guide's extent along the other axis.
	public var from: Float
	/// the guide's extent along the other axis.
	public var to: Float

	public init(x: Float? = nil, y: Float? = nil, from: Float, to: Float) {
		self.x = x
		self.y = y
		self.from = from
		self.to = to
	}
}

// MARK: - CanvaStroke

/// one freehand stroke: pressure-weighted samples plus the smoothing rule.
///
/// a stylus reports pressure per sample; a mouse reports `0.5`. the renderer
/// widens the segment with pressure, and the smoothing pass averages each
/// sample with its predecessor so a 240 Hz pen does not draw a staircase.
public struct CanvaStroke: Sendable, Equatable {
	/// one sample: world position and stylus pressure in `0...1`.
	public struct Sample: Sendable, Equatable {
		public var x: Float
		public var y: Float
		public var pressure: Float

		public init(x: Float, y: Float, pressure: Float) {
			self.x = x
			self.y = y
			self.pressure = pressure
		}
	}

	/// the samples in arrival order.
	public private(set) var samples: [Sample] = []
	/// the base width in world units at pressure 1.
	public var baseWidth: Float
	/// the stroke color.
	public var color: RGBA8

	/// the stroke's color: the sheet's ink for the light appearance, so a pen
	/// stroke and a selection handle are the same token's two resolutions.
	public init(baseWidth: Float = 4, color: RGBA8 = SurfacePalette(appearance: .light).text) {
		self.baseWidth = baseWidth
		self.color = color
	}

	/// whether the stroke has nothing to draw.
	public var isEmpty: Bool { samples.count < 2 }

	/// append one sample, smoothing its position against the previous sample.
	///
	/// the first sample is stored verbatim; every later one moves halfway toward
	/// the raw point, which is the one-pole smoothing a signature pad uses. the
	/// pressure is clamped into `0...1` on the way in, so a hostile event cannot
	/// produce a negative or absurd width.
	public mutating func append(_ raw: Sample) {
		let pressure = min(max(raw.pressure, 0), 1)
		guard let last = samples.last else {
			samples.append(Sample(x: raw.x, y: raw.y, pressure: pressure))
			return
		}
		let smoothedX = (last.x + raw.x) * 0.5
		let smoothedY = (last.y + raw.y) * 0.5
		let smoothedPressure = (last.pressure + pressure) * 0.5
		samples.append(Sample(x: smoothedX, y: smoothedY, pressure: smoothedPressure))
	}

	/// the segment widths in sample order: `baseWidth * (0.35 + 0.65 * pressure)`.
	public func widths() -> [Float] {
		samples.map { baseWidth * (0.35 + 0.65 * $0.pressure) }
	}

	/// the stroke's axis-aligned bounds, padded by its widest segment.
	public var bounds: RectF {
		guard let first = samples.first else { return .zero }
		var minX = first.x, maxX = first.x
		var minY = first.y, maxY = first.y
		for sample in samples {
			minX = min(minX, sample.x)
			maxX = max(maxX, sample.x)
			minY = min(minY, sample.y)
			maxY = max(maxY, sample.y)
		}
		let pad = baseWidth
		return RectF(x: minX - pad, y: minY - pad,
					 width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
	}
}

// MARK: - CanvaScene

/// a ten-thousand-shape editing document.
///
/// the shapes are stored in document order and indexed by their axis-aligned
/// bounds in a `SpatialIndex`, so a marquee, a hit test and a snap candidate
/// query are all sub-linear on the 10k-node tree D7 already pins.
public struct CanvaScene: Sendable {
	/// the shapes, ascending by id.
	public private(set) var shapes: [CanvaShape]
	/// the selected ids, ascending.
	public private(set) var selection: [UInt32] = []
	/// the index over every shape's bounds.
	public private(set) var index: SpatialIndex
	/// the freehand strokes, in draw order.
	public private(set) var strokes: [CanvaStroke] = []
	/// the document's world bounds.
	public private(set) var worldBounds: RectF

	/// the shape count, measured rather than asserted.
	public var count: Int { shapes.count }

	// MARK: - construction

	/// build a scene from explicit shapes.
	///
	/// the seed path is the proof document; this door is what a test or an
	/// importer uses to pin a handful of shapes without the generator.
	public init(shapes: [CanvaShape]) {
		self.shapes = shapes
		worldBounds = Self.union(of: shapes.map { $0.bounds })
		index = Self.buildIndex(for: shapes)
	}

	/// build `count` shapes from a seed.
	///
	/// the layout is a jittered grid: `columns` wide, as square as the count
	/// allows, so the world is a compact canvas rather than a line. every 19th
	/// shape is an image, every 23rd is rotated — enough of both that a frame
	/// exercises the `drawImage` and rotated-transform paths without making the
	/// document unrepresentative of a real board.
	public init(count: Int, seed: UInt64 = 7) {
		let total = max(count, 0)
		let columns = max(1, Self.integerSquareRoot(total))
		let cellWidth: Float = 128
		let cellHeight: Float = 96
		var generator = CanvaRandom(seed: seed)
		var built: [CanvaShape] = []
		built.reserveCapacity(total)
		for i in 0..<total {
			let column = i % columns
			let row = i / columns
			let jitterX = generator.float(in: -26...26)
			let jitterY = generator.float(in: -20...20)
			let width = generator.float(in: 46...118)
			let height = generator.float(in: 34...88)
			let center = PointF(
				x: Float(column) * cellWidth + cellWidth / 2 + jitterX,
				y: Float(row) * cellHeight + cellHeight / 2 + jitterY
			)
			let paletteIndex = Int(generator.next() % 12)
			let rotation: Float = i % 23 == 0 ? Float(1 + (i % 7)) * (Float.pi / 24) : 0
			let imageID: UInt32 = i % 19 == 0 ? UInt32(1 + (i % 24)) : 0
			built.append(CanvaShape(
				id: UInt32(i),
				center: center,
				size: SizeF(width: width, height: height),
				rotation: rotation,
				color: Self.palette[paletteIndex],
				imageID: imageID
			))
		}
		shapes = built
		worldBounds = Self.union(of: built.map { $0.bounds })
		index = Self.buildIndex(for: built)
	}

	/// the twelve fills a board uses.
	///
	/// every fill is a design token resolved through ``SurfacePalette``: the six
	/// chromatic roles of the sheet at full strength, then the same six as a
	/// wash. a fixed palette keeps the document's bytes stable across runs and
	/// keeps the client's color cache warm, and deriving it from the vocabulary
	/// is what keeps a dark page from seeding a light board — ``palette(for:)``
	/// resolves the same twelve for the other appearance.
	public static let palette: [RGBA8] = palette(for: .light)

	/// the twelve fills for `appearance`.
	public static func palette(for appearance: ThemeAppearance) -> [RGBA8] {
		let surface = SurfacePalette(appearance: appearance)
		let hues: [ColorToken] = [.info, .success, .warning, .danger, .primary, .primarySolid]
		return hues.map { surface.color($0) }
			+ hues.map { surface.translucent($0, alpha: 140) }
	}

	// MARK: - queries

	/// the ids whose bounds overlap `rect`, ascending.
	public func ids(in rect: RectF) -> [UInt32] {
		index.query(rect)
	}

	/// the ids a marquee selects.
	public func marquee(_ rect: RectF, mode: SpatialIndex.MarqueeMode = .contains) -> [UInt32] {
		index.queryMarquee(rect, mode: mode)
	}

	/// the topmost shape containing `point`, or `nil`.
	public func hitTest(_ point: PointF) -> UInt32? {
		let probe = RectF(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
		let candidates = index.query(probe)
		var hit: UInt32?
		for id in candidates where shape(id: id)?.contains(point) == true {
			hit = id
		}
		return hit
	}

	/// the shape for `id`, or `nil`.
	public func shape(id: UInt32) -> CanvaShape? {
		guard let position = position(of: id) else { return nil }
		return shapes[position]
	}

	// MARK: - replicated poses

	/// one shape's pose as the wire carries it.
	public struct PoseFields: Sendable, Equatable {
		public var x: Float
		public var y: Float
		public var rotation: Float
		public var scale: Float
		public var stamp: HLC

		public init(x: Float, y: Float, rotation: Float, scale: Float, stamp: HLC) {
			self.x = x
			self.y = y
			self.rotation = rotation
			self.scale = scale
			self.stamp = stamp
		}
	}

	/// the pose the wire would read off `id`, or `nil`.
	public func poseFields(of id: UInt32) -> PoseFields? {
		guard let shape = shape(id: id) else { return nil }
		return PoseFields(
			x: shape.center.x,
			y: shape.center.y,
			rotation: shape.rotation,
			scale: shape.poseScale,
			stamp: shape.poseStamp
		)
	}

	/// apply one replicated pose under the per-shape last-writer-wins rule.
	///
	/// the stamp is resident on the shape, so the whole merge is one
	/// comparison: `stamp > existing.poseStamp`. a stale or duplicate record
	/// returns `false` and touches nothing, which is what makes a replayed log
	/// and a duplicated relay frame converge without a second mechanism.
	///
	/// the applied geometry is `baseSize × scale`, so the transform is
	/// idempotent: applying the same record twice — or the same scale after a
	/// local resize — yields the same rect.
	@discardableResult
	public mutating func applyPose(
		shapeID: UInt32,
		x: Float,
		y: Float,
		rotation: Float,
		scale: Float,
		stamp: HLC
	) -> Bool {
		guard let position = position(of: shapeID) else { return false }
		guard stamp > shapes[position].poseStamp else { return false }
		shapes[position].center = PointF(x: x, y: y)
		shapes[position].rotation = rotation
		shapes[position].poseScale = scale
		shapes[position].poseStamp = stamp
		shapes[position].size = SizeF(
			width: shapes[position].baseSize.width * scale,
			height: shapes[position].baseSize.height * scale
		)
		worldBounds = Self.union(of: shapes.map { $0.bounds })
		return true
	}

	/// record that a local gesture moved `id`, under `stamp`, with `scale`.
	///
	/// the geometry is already in place — this is the bookkeeping half of a
	/// local edit, so the next merge compares against the stamp this replica
	/// authored instead of the `.zero` a fresh shape carries.
	public mutating func markPose(shapeID: UInt32, scale: Float, stamp: HLC) {
		guard let position = position(of: shapeID) else { return }
		shapes[position].poseScale = scale
		shapes[position].poseStamp = stamp
	}

	/// the digest of every shape with a winning pose, ascending by id.
	///
	/// the server's ``CanvaPoseDocument`` hashes the same six fields in the same
	/// order, so one string compares a browser replica against the room.
	public func poseDigest() -> String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(shapes.count * 36)
		for shape in shapes where shape.poseStamp != .zero {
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
		return CanvaPoseHash.hex(bytes)
	}

	/// the ids that carry a winning pose, ascending.
	public func stampedShapeIDs() -> [UInt32] {
		shapes.filter { $0.poseStamp != .zero }.map { $0.id }
	}

	/// the index of `id` in document order.
	public func position(of id: UInt32) -> Int? {
		var low = 0
		var high = shapes.count - 1
		while low <= high {
			let middle = (low + high) / 2
			let value = shapes[middle].id
			if value == id { return middle }
			if value < id { low = middle + 1 } else { high = middle - 1 }
		}
		return nil
	}

	/// the axis-aligned bounds of the current selection; `zero` when empty.
	public var selectionBounds: RectF {
		Self.union(of: selection.compactMap { shape(id: $0)?.bounds })
	}

	// MARK: - selection

	/// replace the selection.
	public mutating func select(_ ids: [UInt32]) {
		var unique: [UInt32] = []
		for id in ids.sorted() where !unique.contains(id) {
			if shape(id: id) != nil { unique.append(id) }
		}
		selection = unique
	}

	/// clear the selection.
	public mutating func clearSelection() {
		selection = []
	}

	/// add `id` to the selection.
	public mutating func addToSelection(_ id: UInt32) {
		guard shape(id: id) != nil, !selection.contains(id) else { return }
		selection = (selection + [id]).sorted()
	}

	/// the gizmo handle under `point`, given a world-space handle radius.
	public func gizmoHandle(at point: PointF, radius: Float) -> CanvaGizmoHandle? {
		guard !selection.isEmpty else { return nil }
		let bounds = selectionBounds
		let midX = bounds.minX + bounds.width / 2
		let midY = bounds.minY + bounds.height / 2
		let anchors: [(CanvaGizmoHandle, PointF)] = [
			(.northWest, PointF(x: bounds.minX, y: bounds.minY)),
			(.north, PointF(x: midX, y: bounds.minY)),
			(.northEast, PointF(x: bounds.maxX, y: bounds.minY)),
			(.west, PointF(x: bounds.minX, y: midY)),
			(.east, PointF(x: bounds.maxX, y: midY)),
			(.southWest, PointF(x: bounds.minX, y: bounds.maxY)),
			(.south, PointF(x: midX, y: bounds.maxY)),
			(.southEast, PointF(x: bounds.maxX, y: bounds.maxY)),
			(.rotate, PointF(x: midX, y: bounds.minY - radius * 2.4)),
		]
		for (handle, anchor) in anchors {
			let dx = point.x - anchor.x
			let dy = point.y - anchor.y
			if dx * dx + dy * dy <= radius * radius { return handle }
		}
		if bounds.contains(point) { return .move }
		return nil
	}

	// MARK: - edits

	/// move every selected shape by `delta`.
	public mutating func moveSelection(by delta: PointF) {
		for id in selection {
			guard let position = position(of: id) else { continue }
			shapes[position].center.x += delta.x
			shapes[position].center.y += delta.y
		}
	}

	/// move one shape by `delta`.
	public mutating func moveShape(_ id: UInt32, by delta: PointF) {
		guard let position = position(of: id) else { return }
		shapes[position].center.x += delta.x
		shapes[position].center.y += delta.y
	}

	/// resize the selection by dragging `handle` to `point`.
	///
	/// the opposite edge/corner is the anchor, so the rect grows away from it.
	/// the result clamps to a two-unit minimum rather than flipping through
	/// zero, which is what keeps a resize from turning a shape inside out.
	public mutating func resizeSelection(handle: CanvaGizmoHandle, to point: PointF) {
		guard !selection.isEmpty else { return }
		let bounds = selectionBounds
		var minX = bounds.minX, minY = bounds.minY
		var maxX = bounds.maxX, maxY = bounds.maxY
		switch handle {
		case .northWest: minX = point.x; minY = point.y
		case .north: minY = point.y
		case .northEast: maxX = point.x; minY = point.y
		case .west: minX = point.x
		case .east: maxX = point.x
		case .southWest: minX = point.x; maxY = point.y
		case .south: maxY = point.y
		case .southEast: maxX = point.x; maxY = point.y
		default: return
		}
		guard maxX - minX >= 2, maxY - minY >= 2 else { return }
		let targetWidth = maxX - minX
		let targetHeight = maxY - minY
		let scaleX = bounds.width > 0 ? targetWidth / bounds.width : 1
		let scaleY = bounds.height > 0 ? targetHeight / bounds.height : 1
		for id in selection {
			guard let position = position(of: id) else { continue }
			let shape = shapes[position]
			shapes[position].center.x = minX + (shape.center.x - bounds.minX) * scaleX
			shapes[position].center.y = minY + (shape.center.y - bounds.minY) * scaleY
			shapes[position].size.width = max(4, shape.size.width * scaleX)
			shapes[position].size.height = max(4, shape.size.height * scaleY)
		}
	}

	/// rotate the selection about its center by `radians`.
	public mutating func rotateSelection(by radians: Float) {
		guard !selection.isEmpty else { return }
		let bounds = selectionBounds
		let centerX = bounds.minX + bounds.width / 2
		let centerY = bounds.minY + bounds.height / 2
		let cosine = Self.cosSin(radians).0
		let sine = Self.cosSin(radians).1
		for id in selection {
			guard let position = position(of: id) else { continue }
			let dx = shapes[position].center.x - centerX
			let dy = shapes[position].center.y - centerY
			shapes[position].center.x = centerX + dx * cosine - dy * sine
			shapes[position].center.y = centerY + dx * sine + dy * cosine
			shapes[position].rotation += radians
		}
	}

	/// delete every selected shape.
	public mutating func deleteSelection() {
		guard !selection.isEmpty else { return }
		shapes.removeAll { selection.contains($0.id) }
		selection = []
		worldBounds = Self.union(of: shapes.map { $0.bounds })
		index = Self.buildIndex(for: shapes)
	}

	/// append a freehand stroke.
	public mutating func addStroke(_ stroke: CanvaStroke) {
		guard !stroke.isEmpty else { return }
		strokes.append(stroke)
	}

	/// rebuild the index after a drag mutated shape geometry.
	public mutating func rebuildIndex() {
		index = Self.buildIndex(for: shapes)
		worldBounds = Self.union(of: shapes.map { $0.bounds })
	}

	// MARK: - magnetic snapping

	/// snap a moved selection against nearby shapes.
	///
	/// returns the corrected delta and the guides the snap created. the
	/// candidate set is the index's answer to a rect around the moved selection
	/// expanded by `threshold`, minus the selection itself, so a drag over a
	/// thousand shapes only compares against the handful it can reach.
	public func snapMove(
		delta: PointF,
		threshold: Float
	) -> (delta: PointF, guides: [CanvaSnapGuide]) {
		guard !selection.isEmpty else { return (delta, []) }
		let bounds = selectionBounds
		let moved = bounds.offsetBy(dx: delta.x, dy: delta.y)
		let expanded = moved.insetBy(dx: -threshold, dy: -threshold)
		let candidates = index.query(expanded).filter { !selection.contains($0) }
		var bestX: (delta: Float, guide: CanvaSnapGuide)?
		var bestY: (delta: Float, guide: CanvaSnapGuide)?
		let movedEdgesX = [moved.minX, moved.minX + moved.width / 2, moved.maxX]
		let movedEdgesY = [moved.minY, moved.minY + moved.height / 2, moved.maxY]
		for id in candidates {
			guard let other = shape(id: id) else { continue }
			let otherBounds = other.bounds
			let edgesX = [otherBounds.minX, otherBounds.minX + otherBounds.width / 2, otherBounds.maxX]
			let edgesY = [otherBounds.minY, otherBounds.minY + otherBounds.height / 2, otherBounds.maxY]
			for edge in movedEdgesX {
				for target in edgesX {
					let distance = target - edge
					guard abs(distance) <= threshold else { continue }
					if bestX == nil || abs(distance) < abs(bestX!.delta) {
						bestX = (distance, CanvaSnapGuide(
							x: target,
							from: min(moved.minY, otherBounds.minY),
							to: max(moved.maxY, otherBounds.maxY)
						))
					}
				}
			}
			for edge in movedEdgesY {
				for target in edgesY {
					let distance = target - edge
					guard abs(distance) <= threshold else { continue }
					if bestY == nil || abs(distance) < abs(bestY!.delta) {
						bestY = (distance, CanvaSnapGuide(
							y: target,
							from: min(moved.minX, otherBounds.minX),
							to: max(moved.maxX, otherBounds.maxX)
						))
					}
				}
			}
		}
		var guides: [CanvaSnapGuide] = []
		var corrected = delta
		if let bestX {
			corrected.x += bestX.delta
			guides.append(bestX.guide)
		}
		if let bestY {
			corrected.y += bestY.delta
			guides.append(bestY.guide)
		}
		return (corrected, guides)
	}

	// MARK: - internals

	/// the deterministic cosine/sine pair for an angle.
	///
	/// the wire leaf's rotation factory is the one series both the host and the
	/// embedded build agree on, so the scene's rotation math is bit-identical
	/// across them.
	static func cosSin(_ radians: Float) -> (Float, Float) {
		let rotation = AffineTransform2D.rotation(radians: radians)
		return (rotation.a, rotation.b)
	}

	/// `floor(sqrt(n))` by integer search: no libm, no floating point.
	static func integerSquareRoot(_ n: Int) -> Int {
		guard n > 0 else { return 0 }
		var guess = 1
		while (guess + 1) * (guess + 1) <= n { guess += 1 }
		return guess
	}

	/// build an index over `shapes`.
	static func buildIndex(for shapes: [CanvaShape]) -> SpatialIndex {
		var index = SpatialIndex()
		for shape in shapes {
			index.insert(id: shape.id, rect: shape.bounds)
		}
		return index
	}

	/// the smallest rect containing every rect; `zero` for an empty list.
	static func union(of rects: [RectF]) -> RectF {
		var result: RectF?
		for rect in rects where !rect.isEmpty {
			result = result.map { $0.union(rect) } ?? rect
		}
		return result ?? .zero
	}
}

// MARK: - CanvaRandom

/// the deterministic generator behind the seeded document.
///
/// a 64-bit lcg: the same seed yields the same ten thousand shapes on every
/// host, so the gate's "10,000 shapes" is a property of the document, not of
/// the machine that rendered it.
struct CanvaRandom: Sendable {
	private var state: UInt64

	init(seed: UInt64) {
		state = seed &* 2_862_933_555_777_941_757 &+ 3_037_000_493
	}

	mutating func next() -> UInt64 {
		state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
		return state >> 17
	}

	/// a float in `range` (uniform over the upper 24 bits).
	mutating func float(in range: ClosedRange<Float>) -> Float {
		let unit = Float(next() >> 40) / Float(UInt64(1) << 24)
		return range.lowerBound + unit * (range.upperBound - range.lowerBound)
	}
}
