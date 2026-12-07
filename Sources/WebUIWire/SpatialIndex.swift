// the spatial index (D7).
//
// an mx-cif quadtree over `RectF`: an entry lives at the node where it no
// longer fits wholly inside one child quadrant. that invariant is what makes
// both query and remove deterministic — a query descends every child whose
// bounds meet the marquee and tests the entries parked at each visited node,
// and a remove walks the same path from the stored rect, so no scan of the
// whole tree is needed.
//
// the tree is an array of nodes, not a graph of objects: `SpatialIndex` is a
// value with no heap identity, and an island can hold one in linear memory.
//
// the root starts as a 2^20 square and doubles (rebuilding in place) when an
// insert escapes it, so a caller never has to know the world extent up front.

/// a quadtree over axis-aligned float rects: insert, remove, window query and
/// marquee query, with ids as the caller's `UInt32` handles.
public struct SpatialIndex: Sendable {

	/// one indexed rect and the id that owns it.
	public struct Entry: Sendable, Hashable {
		/// the caller's id.
		public let id: UInt32
		/// the indexed rect.
		public let rect: RectF

		public init(id: UInt32, rect: RectF) {
			self.id = id
			self.rect = rect
		}
	}

	/// how a marquee treats a candidate rect.
	public enum MarqueeMode: Sendable, Hashable {
		/// select every rect the marquee touches (a positive-area overlap).
		case intersects
		/// select only rects wholly inside the marquee.
		case contains
	}

	private struct Node: Sendable {
		var bounds: RectF
		var depth: Int
		var entries: [Entry]
		var children: [Int]
	}

	private var nodes: [Node]
	private var rectsByID: [UInt32: RectF]
	private let capacity: Int
	private let maxDepth: Int

	/// the number of live entries.
	public private(set) var count: Int = 0

	/// build an empty index over `bounds`.
	///
	/// `capacity` is the entry count at which a node splits into four
	/// quadrants; `maxDepth` bounds the split chain for pathological inputs
	/// (many identical rects) so the tree stays finite.
	public init(
		bounds: RectF = RectF(x: -524_288, y: -524_288, width: 1_048_576, height: 1_048_576),
		capacity: Int = 8,
		maxDepth: Int = 12
	) {
		precondition(capacity >= 1, "SpatialIndex capacity must be at least one")
		precondition(maxDepth >= 0, "SpatialIndex maxDepth must not be negative")
		self.capacity = capacity
		self.maxDepth = maxDepth
		self.nodes = [Node(bounds: bounds, depth: 0, entries: [], children: [])]
		self.rectsByID = [:]
	}

	// MARK: - inspection

	/// whether the index holds no entries.
	public var isEmpty: Bool { count == 0 }

	/// the root's world bounds; every live rect lies inside them.
	public var bounds: RectF { nodes[0].bounds }

	/// whether `id` is indexed.
	public func contains(id: UInt32) -> Bool {
		rectsByID[id] != nil
	}

	/// the rect indexed under `id`, or `nil`.
	public func rect(for id: UInt32) -> RectF? {
		rectsByID[id]
	}

	// MARK: - mutation

	/// index `rect` under `id`, replacing any rect already indexed there.
	///
	/// an empty rect is refused: it can never be hit, and indexing one would
	/// only spend a slot. returns whether the insert was accepted.
	@discardableResult
	public mutating func insert(id: UInt32, rect: RectF) -> Bool {
		guard !rect.isEmpty else { return false }
		if let previous = rectsByID[id] {
			rectsByID[id] = nil
			removeEntry(id: id, rect: previous)
			count -= 1
		}
		if !nodes[0].bounds.contains(rect) {
			grow(toInclude: rect)
		}
		rectsByID[id] = rect
		insert(Entry(id: id, rect: rect), at: 0)
		count += 1
		return true
	}

	/// remove `id`; returns `false` when it was not indexed.
	@discardableResult
	public mutating func remove(id: UInt32) -> Bool {
		guard let rect = rectsByID[id] else { return false }
		rectsByID[id] = nil
		removeEntry(id: id, rect: rect)
		count -= 1
		return true
	}

	/// drop every entry.
	public mutating func removeAll() {
		nodes = [Node(bounds: nodes[0].bounds, depth: 0, entries: [], children: [])]
		rectsByID.removeAll()
		count = 0
	}

	// MARK: - queries

	/// every id whose rect overlaps `rect`, ascending.
	///
	/// touching edges do not count as an overlap, so a zero-area query rect
	/// returns nothing.
	public func query(_ rect: RectF) -> [UInt32] {
		guard !rect.isEmpty else { return [] }
		var result: [UInt32] = []
		collect(rect, mode: .intersects, node: 0, into: &result)
		result.sort()
		return result
	}

	/// every id the marquee selects, ascending.
	///
	/// `.intersects` is the freehand lasso's rule (touch anything); `.contains`
	/// is the rectangle marquee's rule (the shape must sit wholly inside).
	public func queryMarquee(_ rect: RectF, mode: MarqueeMode = .intersects) -> [UInt32] {
		guard !rect.isEmpty else { return [] }
		var result: [UInt32] = []
		collect(rect, mode: mode, node: 0, into: &result)
		result.sort()
		return result
	}

	// MARK: - tree internals

	/// the child of `node` that wholly contains `rect`, or `nil` when the rect
	/// straddles a quadrant boundary (or the node has not split).
	private func childContaining(_ rect: RectF, in node: Node) -> Int? {
		guard !node.children.isEmpty else { return nil }
		for child in node.children where nodes[child].bounds.contains(rect) {
			return child
		}
		return nil
	}

	private mutating func insert(_ entry: Entry, at start: Int) {
		var index = start
		while true {
			let node = nodes[index]
			if node.children.isEmpty {
				nodes[index].entries.append(entry)
				if nodes[index].entries.count > capacity && node.depth < maxDepth {
					split(index)
				}
				return
			}
			if let child = childContaining(entry.rect, in: node) {
				index = child
				continue
			}
			nodes[index].entries.append(entry)
			return
		}
	}

	/// split `index` into four quadrants and push down every entry that fits
	/// one; entries that straddle a boundary stay at `index`, which is the
	/// invariant `remove` and `query` both rely on.
	private mutating func split(_ index: Int) {
		let node = nodes[index]
		guard node.children.isEmpty, node.depth < maxDepth else { return }
		let halfWidth = node.bounds.width / 2
		let halfHeight = node.bounds.height / 2
		let midX = node.bounds.minX + halfWidth
		let midY = node.bounds.minY + halfHeight
		let base = nodes.count
		let childDepth = node.depth + 1
		nodes.append(Node(bounds: RectF(x: node.bounds.minX, y: node.bounds.minY, width: halfWidth, height: halfHeight),
						  depth: childDepth, entries: [], children: []))
		nodes.append(Node(bounds: RectF(x: midX, y: node.bounds.minY, width: halfWidth, height: halfHeight),
						  depth: childDepth, entries: [], children: []))
		nodes.append(Node(bounds: RectF(x: node.bounds.minX, y: midY, width: halfWidth, height: halfHeight),
						  depth: childDepth, entries: [], children: []))
		nodes.append(Node(bounds: RectF(x: midX, y: midY, width: halfWidth, height: halfHeight),
						  depth: childDepth, entries: [], children: []))
		nodes[index].children = [base, base + 1, base + 2, base + 3]
		let carried = nodes[index].entries
		nodes[index].entries = []
		for entry in carried {
			if let child = childContaining(entry.rect, in: nodes[index]) {
				nodes[child].entries.append(entry)
			} else {
				nodes[index].entries.append(entry)
			}
		}
		for child in base..<(base + 4) where nodes[child].entries.count > capacity && nodes[child].depth < maxDepth {
			split(child)
		}
	}

	private mutating func removeEntry(id: UInt32, rect: RectF) {
		var index = 0
		while true {
			if let entryIndex = nodes[index].entries.firstIndex(where: { $0.id == id }) {
				nodes[index].entries.remove(at: entryIndex)
				return
			}
			guard let child = childContaining(rect, in: nodes[index]) else { return }
			index = child
		}
	}

	private func collect(_ rect: RectF, mode: MarqueeMode, node index: Int, into result: inout [UInt32]) {
		let node = nodes[index]
		guard node.bounds.intersects(rect) else { return }
		for entry in node.entries {
			switch mode {
			case .intersects:
				if entry.rect.intersects(rect) { result.append(entry.id) }
			case .contains:
				if rect.contains(entry.rect) { result.append(entry.id) }
			}
		}
		for child in node.children {
			collect(rect, mode: mode, node: child, into: &result)
		}
	}

	// MARK: - root growth

	/// expand the root to a square that contains the old bounds and `rect`,
	/// then re-index every entry. growth is rare (a caller starts with a 2^20
	/// world), so the rebuild is cheaper than per-node bound bookkeeping.
	private mutating func grow(toInclude rect: RectF) {
		let union = nodes[0].bounds.union(rect)
		let side = union.width > union.height ? union.width : union.height
		guard side > 0 else { return }
		var power: Float = 1
		while power < side { power *= 2 }
		let centerX = union.minX + union.width / 2
		let centerY = union.minY + union.height / 2
		let expanded = RectF(x: centerX - power / 2, y: centerY - power / 2, width: power, height: power)
		let entries = allEntries()
		nodes = [Node(bounds: expanded, depth: 0, entries: [], children: [])]
		for entry in entries {
			insert(entry, at: 0)
		}
	}

	private func allEntries() -> [Entry] {
		var result: [Entry] = []
		collectEntries(node: 0, into: &result)
		return result
	}

	private func collectEntries(node index: Int, into result: inout [Entry]) {
		result.append(contentsOf: nodes[index].entries)
		for child in nodes[index].children {
			collectEntries(node: child, into: &result)
		}
	}
}
