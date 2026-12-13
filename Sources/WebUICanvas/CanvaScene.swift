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
		let (cosine, sine) = CanvaScene.cosSin(rotation)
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
		let (cosine, sine) = CanvaScene.cosSin(-rotation)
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

	/// the width of segment `index`: `baseWidth * (0.35 + 0.65 * pressure)`.
	///
	/// the scalar door the renderer walks its samples with. ``widths()`` builds
	/// one array per stroke per frame; this answers one sample without building
	/// anything, and out-of-range reads answer `0` rather than trapping in the
	/// middle of a paint.
	public func width(at index: Int) -> Float {
		guard index >= 0, index < samples.count else { return 0 }
		return baseWidth * (0.35 + 0.65 * samples[index].pressure)
	}

	/// the segment widths in sample order: `baseWidth * (0.35 + 0.65 * pressure)`.
	public func widths() -> [Float] {
		var result: [Float] = []
		result.reserveCapacity(samples.count)
		for index in 0..<samples.count {
			result.append(width(at: index))
		}
		return result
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
/// the shapes are stored in document order — ascending and unique by id, which
/// every door that takes shapes enforces — and indexed by their axis-aligned
/// bounds in a `SpatialIndex`, so a marquee, a hit test and a snap candidate
/// query are all sub-linear on the 10k-node tree D7 already pins.
///
/// the three pieces of state a query leans on are the type's own invariant:
/// `shapes` is sorted and unique, `index` is updated by every mutator (a stale
/// cell is a shape a marquee cannot find), and `cachedWorldBounds` is the union
/// of every shape's bounds maintained incrementally.
public struct CanvaScene: Sendable {
	/// the shapes, ascending and unique by id.
	public private(set) var shapes: [CanvaShape]
	/// the selected ids, ascending.
	public private(set) var selection: [UInt32] = []
	/// the index over every shape's bounds, fresh after every mutator.
	public private(set) var index: SpatialIndex
	/// the freehand strokes, in draw order.
	public private(set) var strokes: [CanvaStroke] = []
	/// how many times the pose data has changed.
	///
	/// a replica bumps this on every edit that can move ``poseDigest()`` and on
	/// nothing else, so a reader that caches the digest compares one integer
	/// instead of rehashing the document. over-bumping costs a redundant
	/// re-read; under-bumping would ship a stale digest, so the mutators bump
	/// first and ask later.
	public private(set) var poseVersion: UInt64 = 0
	/// whether `shapes[i].id == UInt32(i)` throughout, so a lookup is the id.
	///
	/// the seed path is dense by construction and a deletion is the only door
	/// that breaks it; ``position(of:)`` reads this to answer in O(1) instead of
	/// paying a binary search on the common case.
	private(set) var isDense = false
	/// the cached union of every shape's bounds; the store behind ``worldBounds``.
	private var cachedWorldBounds = RectF.zero

	/// the shape count, measured rather than asserted.
	public var count: Int { shapes.count }

	/// the document's world bounds: the union of every shape's bounds, `zero`
	/// for an empty document.
	///
	/// cached rather than derived per read. the derivation used to build a fresh
	/// `shapes.map { $0.bounds }` array on every call — 160 kb on ten thousand
	/// shapes — where the mutation that changed the document already knows both
	/// rects. a read is now one load.
	public var worldBounds: RectF { cachedWorldBounds }

	// MARK: - construction

	/// build a scene from explicit shapes.
	///
	/// the seed path is the proof document; this door is what a test or an
	/// importer uses to pin a handful of shapes without the generator. the
	/// input is not trusted to be ordered: an out-of-order or duplicated list is
	/// sorted by id (last occurrence wins) before anything is built, so every
	/// lookup and every query in the type can lean on `shapes` ascending.
	public init(shapes: [CanvaShape]) {
		let ordered = Self.sortedUnique(shapes)
		self.shapes = ordered
		cachedWorldBounds = Self.bounds(of: ordered)
		index = Self.buildIndex(for: ordered)
		isDense = Self.hasDenseIDs(ordered)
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
		// the generator mints ids `0..<total`, so the seed document is sorted,
		// unique and dense without a scan
		shapes = built
		cachedWorldBounds = Self.bounds(of: built)
		index = Self.buildIndex(for: built)
		isDense = true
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

	/// fill `buffer` with the ids whose bounds overlap `rect`, ascending.
	///
	/// the reusable twin of ``ids(in:)``: a caller that queries once per frame —
	/// the renderer's frustum walk — hands the same array back every time and
	/// keeps its capacity instead of minting one array per frame.
	public func ids(in rect: RectF, into buffer: inout [UInt32]) {
		index.query(rect, into: &buffer)
	}

	/// the ids a marquee selects.
	public func marquee(_ rect: RectF, mode: SpatialIndex.MarqueeMode = .contains) -> [UInt32] {
		index.queryMarquee(rect, mode: mode)
	}

	/// the topmost shape containing `point`, or `nil`.
	///
	/// the candidates stream out of the index instead of landing in an array,
	/// and the winner is the highest id — document order is draw order, so the
	/// last shape drawn is the one a press lands on. a press is one query per
	/// pointer event, and this door allocates nothing to answer it.
	public func hitTest(_ point: PointF) -> UInt32? {
		let probe = RectF(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
		var hit: UInt32?
		index.forEach(in: probe) { id in
			guard let position = position(of: id), shapes[position].contains(point) else { return }
			if let current = hit {
				if id > current { hit = id }
			} else {
				hit = id
			}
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
		let previous = shapes[position].bounds
		shapes[position].center = PointF(x: x, y: y)
		shapes[position].rotation = rotation
		shapes[position].poseScale = scale
		shapes[position].poseStamp = stamp
		shapes[position].size = SizeF(
			width: shapes[position].baseSize.width * scale,
			height: shapes[position].baseSize.height * scale
		)
		reindex(position, from: previous)
		poseVersion &+= 1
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
		poseVersion &+= 1
	}

	/// the digest of every shape with a winning pose, ascending by id.
	///
	/// the server's ``CanvaPoseDocument`` hashes the same six fields in the same
	/// order, so one string compares a browser replica against the room. the
	/// hash is streamed field by field — the byte encoding this digest is defined
	/// against is written by ``CanvaPoseHash/append`` and equals
	/// ``CanvaPoseHash/StreamingHasher`` fed the same shapes — so a digest of the
	/// whole ten-thousand-shape document allocates nothing.
	public func poseDigest() -> String {
		var hasher = CanvaPoseHash.StreamingHasher()
		for shape in shapes where shape.poseStamp != .zero {
			hasher.combine(
				shapeID: shape.id,
				x: shape.center.x,
				y: shape.center.y,
				rotation: shape.rotation,
				scale: shape.poseScale,
				stamp: shape.poseStamp
			)
		}
		return hasher.digest
	}

	/// the ids that carry a winning pose, ascending.
	public func stampedShapeIDs() -> [UInt32] {
		shapes.filter { $0.poseStamp != .zero }.map { $0.id }
	}

	/// the index of `id` in document order.
	///
	/// a dense document — every id equal to its own position, which is what the
	/// generator mints — answers the id itself: no search, one bounds check. a
	/// deletion is what breaks density, and only then does the binary search run.
	public func position(of id: UInt32) -> Int? {
		if isDense {
			// `UInt64(id) < UInt64(count)` rather than `Int(id) < count`: the
			// narrowing conversion is what would trap on a 32-bit wasm host
			return UInt64(id) < UInt64(shapes.count) ? Int(id) : nil
		}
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
	///
	/// folded in place: the previous form built a `compactMap` array per read,
	/// and a gizmo asks this question on every pointer frame.
	public var selectionBounds: RectF {
		var result = RectF.zero
		var hasResult = false
		for id in selection {
			guard let position = position(of: id) else { continue }
			let rect = shapes[position].bounds
			guard !rect.isEmpty else { continue }
			result = hasResult ? result.union(rect) : rect
			hasResult = true
		}
		return hasResult ? result : .zero
	}

	// MARK: - selection

	/// replace the selection.
	///
	/// sorted once and deduplicated against the last accepted id, so a marquee
	/// answer that arrives unsorted or with repeats costs O(k log k): the
	/// previous `!unique.contains(id)` was a linear scan per id inside the sort.
	public mutating func select(_ ids: [UInt32]) {
		var sorted = ids
		sorted.sort()
		var unique: [UInt32] = []
		unique.reserveCapacity(sorted.count)
		for id in sorted where unique.last != id {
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
	///
	/// each moved shape re-indexes its own cell and folds its bounds change into
	/// the cached world bounds, so no caller has to remember a rebuild.
	public mutating func moveSelection(by delta: PointF) {
		guard !selection.isEmpty, delta.x != 0 || delta.y != 0 else { return }
		for id in selection {
			guard let position = position(of: id) else { continue }
			let previous = shapes[position].bounds
			shapes[position].center.x += delta.x
			shapes[position].center.y += delta.y
			reindex(position, from: previous)
		}
		poseVersion &+= 1
	}

	/// move one shape by `delta`.
	public mutating func moveShape(_ id: UInt32, by delta: PointF) {
		guard let position = position(of: id) else { return }
		guard delta.x != 0 || delta.y != 0 else { return }
		let previous = shapes[position].bounds
		shapes[position].center.x += delta.x
		shapes[position].center.y += delta.y
		reindex(position, from: previous)
		poseVersion &+= 1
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
			let previous = shape.bounds
			shapes[position].center.x = minX + (shape.center.x - bounds.minX) * scaleX
			shapes[position].center.y = minY + (shape.center.y - bounds.minY) * scaleY
			shapes[position].size.width = max(4, shape.size.width * scaleX)
			shapes[position].size.height = max(4, shape.size.height * scaleY)
			reindex(position, from: previous)
		}
		poseVersion &+= 1
	}

	/// rotate the selection about its center by `radians`.
	public mutating func rotateSelection(by radians: Float) {
		guard !selection.isEmpty else { return }
		let bounds = selectionBounds
		let centerX = bounds.minX + bounds.width / 2
		let centerY = bounds.minY + bounds.height / 2
		let (cosine, sine) = Self.cosSin(radians)
		for id in selection {
			guard let position = position(of: id) else { continue }
			let previous = shapes[position].bounds
			let dx = shapes[position].center.x - centerX
			let dy = shapes[position].center.y - centerY
			shapes[position].center.x = centerX + dx * cosine - dy * sine
			shapes[position].center.y = centerY + dx * sine + dy * cosine
			shapes[position].rotation += radians
			reindex(position, from: previous)
		}
		poseVersion &+= 1
	}

	/// delete every selected shape.
	///
	/// one two-pointer sweep over two ascending arrays — the shapes and the
	/// selection — so the walk is O(N + S) and never asks `selection.contains`
	/// per shape. the index loses exactly the deleted ids (`index.remove`, not a
	/// rebuild: the other nine-thousand-nine-hundred entries are still correct),
	/// and the world bounds are rescanned only when a deleted shape owned a
	/// cached edge.
	public mutating func deleteSelection() {
		guard !selection.isEmpty else { return }
		var kept: [CanvaShape] = []
		kept.reserveCapacity(shapes.count)
		var selectionIndex = 0
		var dense = true
		var stamped = false
		var touchedEdge = false
		for shape in shapes {
			while selectionIndex < selection.count, selection[selectionIndex] < shape.id {
				selectionIndex += 1
			}
			guard selectionIndex < selection.count, selection[selectionIndex] == shape.id else {
				if dense, UInt64(shape.id) != UInt64(kept.count) { dense = false }
				kept.append(shape)
				continue
			}
			selectionIndex += 1
			index.remove(id: shape.id)
			if shape.poseStamp != .zero { stamped = true }
			let rect = shape.bounds
			if rect.minX <= cachedWorldBounds.minX || rect.maxX >= cachedWorldBounds.maxX
				|| rect.minY <= cachedWorldBounds.minY || rect.maxY >= cachedWorldBounds.maxY {
				touchedEdge = true
			}
		}
		guard kept.count != shapes.count else {
			// the selection named no live shape, so nothing was deleted
			selection = []
			return
		}
		shapes = kept
		selection = []
		isDense = dense
		if stamped { poseVersion &+= 1 }
		if touchedEdge { cachedWorldBounds = Self.bounds(of: shapes) }
	}

	/// append a freehand stroke.
	public mutating func addStroke(_ stroke: CanvaStroke) {
		guard !stroke.isEmpty else { return }
		strokes.append(stroke)
	}

	/// reconcile the index and the world bounds with `shapes`.
	///
	/// every mutator above keeps both fresh, so on a scene this type built this
	/// is a no-op — it verifies before it rebuilds, and a verification is one
	/// dictionary lookup and one bounds comparison per shape. it survives as the
	/// safety door for a caller that edited geometry through a door this type
	/// does not own, which is what the workspace's undo/redo used to need it for.
	public mutating func rebuildIndex() {
		var stale = index.count != shapes.count
		if !stale {
			for shape in shapes where index.rect(for: shape.id) != shape.bounds {
				stale = true
				break
			}
		}
		guard stale else { return }
		index = Self.buildIndex(for: shapes)
		cachedWorldBounds = Self.bounds(of: shapes)
		isDense = Self.hasDenseIDs(shapes)
	}

	// MARK: - magnetic snapping

	/// snap a moved selection against nearby shapes.
	///
	/// returns the corrected delta and the guides the snap created. the
	/// candidate set is the index's answer to a rect around the moved selection
	/// expanded by `threshold`, minus the selection itself, so a drag over a
	/// thousand shapes only compares against the handful it can reach.
	///
	/// a drag calls this once per pointer frame, so nothing here allocates: the
	/// three edges of each rect travel as fixed tuples instead of `[Float]`
	/// literals, membership in the selection is a binary search over the sorted
	/// ids instead of a linear `contains`, and the winning guides are tuples on
	/// the stack.
	public func snapMove(
		delta: PointF,
		threshold: Float
	) -> (delta: PointF, guides: [CanvaSnapGuide]) {
		guard !selection.isEmpty else { return (delta, []) }
		let bounds = selectionBounds
		let moved = bounds.offsetBy(dx: delta.x, dy: delta.y)
		let expanded = moved.insetBy(dx: -threshold, dy: -threshold)
		let candidates = index.query(expanded)
		var bestX: (delta: Float, guide: CanvaSnapGuide)?
		var bestY: (delta: Float, guide: CanvaSnapGuide)?
		// a closer candidate wins; an equal one does not, so the first id the
		// index answers keeps the guide it proposed
		func recordX(_ distance: Float, _ target: Float, _ from: Float, _ to: Float) {
			if let current = bestX, abs(distance) >= abs(current.delta) { return }
			bestX = (distance, CanvaSnapGuide(x: target, from: from, to: to))
		}
		func recordY(_ distance: Float, _ target: Float, _ from: Float, _ to: Float) {
			if let current = bestY, abs(distance) >= abs(current.delta) { return }
			bestY = (distance, CanvaSnapGuide(y: target, from: from, to: to))
		}
		let movedEdgesX = (moved.minX, moved.minX + moved.width / 2, moved.maxX)
		let movedEdgesY = (moved.minY, moved.minY + moved.height / 2, moved.maxY)
		for id in candidates where !selectionContains(id) {
			guard let position = position(of: id) else { continue }
			let other = shapes[position].bounds
			let edgesX = (other.minX, other.minX + other.width / 2, other.maxX)
			let edgesY = (other.minY, other.minY + other.height / 2, other.maxY)
			if let snap = Self.closestSnap(moved: movedEdgesX, target: edgesX, threshold: threshold) {
				recordX(snap.distance, snap.target,
				        min(moved.minY, other.minY), max(moved.maxY, other.maxY))
			}
			if let snap = Self.closestSnap(moved: movedEdgesY, target: edgesY, threshold: threshold) {
				recordY(snap.distance, snap.target,
				        min(moved.minX, other.minX), max(moved.maxX, other.maxX))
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

	/// the union of every shape's bounds; `zero` for an empty document.
	///
	/// one allocation-free fold, and the single place a full rescan happens:
	/// `init`, ``rebuildIndex()``, and a mutation of a shape that owned a cached
	/// world edge. the previous form built a `shapes.map { $0.bounds }` array
	/// first, which is 160 kb of temporary on the ten-thousand-shape document.
	static func bounds(of shapes: [CanvaShape]) -> RectF {
		var result = RectF.zero
		var hasResult = false
		for shape in shapes {
			let rect = shape.bounds
			guard !rect.isEmpty else { continue }
			result = hasResult ? result.union(rect) : rect
			hasResult = true
		}
		return hasResult ? result : .zero
	}
}

// MARK: - CanvaScene (invariants)

extension CanvaScene {

	/// `shapes` ascending and unique by id, last occurrence of an id winning.
	///
	/// an ordered list is returned untouched — the seed path and every internal
	/// rebuild are already ordered, so they pay one O(N) scan and nothing else.
	/// a list that is not ordered is decorated with its input position, sorted by
	/// id then by descending input position, and folded; the decoration is what
	/// makes "last wins" deterministic, because `sort` is not a stable sort.
	static func sortedUnique(_ shapes: [CanvaShape]) -> [CanvaShape] {
		guard !isAscendingUnique(shapes) else { return shapes }
		var decorated: [(shape: CanvaShape, order: Int)] = []
		decorated.reserveCapacity(shapes.count)
		for order in 0..<shapes.count {
			decorated.append((shapes[order], order))
		}
		decorated.sort { lhs, rhs in
			lhs.shape.id == rhs.shape.id ? lhs.order > rhs.order : lhs.shape.id < rhs.shape.id
		}
		var result: [CanvaShape] = []
		result.reserveCapacity(decorated.count)
		for entry in decorated {
			if let last = result.last, last.id == entry.shape.id { continue }
			result.append(entry.shape)
		}
		return result
	}

	/// whether the ids ascend strictly, which is the whole of the sorted-unique
	/// invariant.
	static func isAscendingUnique(_ shapes: [CanvaShape]) -> Bool {
		var previous: UInt32?
		for shape in shapes {
			if let previous, shape.id <= previous { return false }
			previous = shape.id
		}
		return true
	}

	/// whether `shapes[i].id == UInt32(i)` throughout.
	static func hasDenseIDs(_ shapes: [CanvaShape]) -> Bool {
		for position in 0..<shapes.count {
			if UInt64(shapes[position].id) != UInt64(position) { return false }
		}
		return true
	}

	/// whether `id` is selected: a binary search over the ascending selection.
	func selectionContains(_ id: UInt32) -> Bool {
		var low = 0
		var high = selection.count - 1
		while low <= high {
			let middle = (low + high) / 2
			let value = selection[middle]
			if value == id { return true }
			if value < id { low = middle + 1 } else { high = middle - 1 }
		}
		return false
	}

	/// the closest of the nine edge pairs between two three-edge tuples, when
	/// any of them is within `threshold`.
	///
	/// the edges arrive as fixed tuples rather than as `[Float]` literals: a drag
	/// asks this question once per candidate per axis, and an array literal there
	/// is a heap allocation per candidate per frame.
	static func closestSnap(
		moved: (Float, Float, Float),
		target: (Float, Float, Float),
		threshold: Float
	) -> (distance: Float, target: Float)? {
		var best: (distance: Float, target: Float)?
		func consider(_ edge: Float, _ candidate: Float) {
			let distance = candidate - edge
			guard abs(distance) <= threshold else { return }
			if let current = best, abs(distance) >= abs(current.distance) { return }
			best = (distance, candidate)
		}
		consider(moved.0, target.0)
		consider(moved.0, target.1)
		consider(moved.0, target.2)
		consider(moved.1, target.0)
		consider(moved.1, target.1)
		consider(moved.1, target.2)
		consider(moved.2, target.0)
		consider(moved.2, target.1)
		consider(moved.2, target.2)
		return best
	}
}

// MARK: - CanvaScene (mutation bookkeeping)

extension CanvaScene {

	/// re-index shape `position` after its geometry changed, and fold the change
	/// into the cached world bounds.
	///
	/// the one place a mutator reports a move: `previous` is the bounds the shape
	/// had before the edit, so the index cell and the world union are repaired
	/// together and neither can drift.
	mutating func reindex(_ position: Int, from previous: RectF) {
		let shape = shapes[position]
		let current = shape.bounds
		index.update(id: shape.id, rect: current)
		noteBoundsChange(from: previous, to: current)
	}

	/// fold one shape's bounds change into the cached world bounds.
	///
	/// a shape whose old bounds sat strictly inside every cached edge cannot have
	/// owned an extreme — some other shape is the one at each edge it is short of
	/// — so dropping its contribution cannot shrink the union and folding the new
	/// rect in is exact. a shape that did touch an edge is the only kind that can
	/// shrink the document, and only then is the O(N) allocation-free rescan paid.
	mutating func noteBoundsChange(from previous: RectF, to current: RectF) {
		if previous == current { return }
		let cached = cachedWorldBounds
		if !cached.isEmpty,
		   previous.minX > cached.minX, previous.maxX < cached.maxX,
		   previous.minY > cached.minY, previous.maxY < cached.maxY {
			cachedWorldBounds = cached.union(current)
			return
		}
		cachedWorldBounds = Self.bounds(of: shapes)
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
