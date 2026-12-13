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
// a node names its four children by index (`firstChild`) instead of holding a
// `[Int]`, so splitting a leaf appends four nodes and allocates nothing else —
// the child block is `firstChild..<firstChild + 4` and a leaf carries `-1`.
//
// every traversal is iterative, over an explicit stack bounded by the split
// chain (`maxDepth`), so a pathological document cannot grow the call stack;
// and every query has an `into:` door that fills a caller's buffer instead of
// returning a fresh array, so a per-frame marquee reuses one allocation.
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

	/// one quadtree node, flat: 29 bytes, stride 32.
	///
	/// `firstChild` is the index of the first of four contiguous children, or
	/// `-1` for a leaf; `depth` is a single byte because the split chain is
	/// bounded by `maxDepth`. neither field is an array, so an interior node
	/// heap-allocates nothing beyond its entry list.
	private struct Node: Sendable {
		var bounds: RectF
		var entries: [Entry]
		var firstChild: Int32
		var depth: UInt8
	}

	/// the marker `firstChild` carries on a leaf.
	private static let leaf: Int32 = -1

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
	/// (many identical rects) so the tree stays finite. `maxDepth` clamps at
	/// 255 because a node's depth is one byte wide.
	public init(
		bounds: RectF = RectF(x: -524_288, y: -524_288, width: 1_048_576, height: 1_048_576),
		capacity: Int = 8,
		maxDepth: Int = 12
	) {
		precondition(capacity >= 1, "SpatialIndex capacity must be at least one")
		precondition(maxDepth >= 0, "SpatialIndex maxDepth must not be negative")
		self.capacity = capacity
		self.maxDepth = min(maxDepth, Int(UInt8.max))
		self.nodes = [Node(bounds: bounds, entries: [], firstChild: Self.leaf, depth: 0)]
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
	/// only spend a slot. a rect the world cannot grow to hold — its far edge
	/// overflows `Float`, or the world would have to exceed 1e30 on a side —
	/// is refused too, before any state changes. returns whether the insert
	/// was accepted.
	@discardableResult
	public mutating func insert(id: UInt32, rect: RectF) -> Bool {
		guard !rect.isEmpty else { return false }
		if !nodes[0].bounds.contains(rect) {
			guard grow(toInclude: rect) else { return false }
		}
		if let previous = rectsByID[id] {
			rectsByID[id] = nil
			removeEntry(id: id, rect: previous)
			count -= 1
		}
		rectsByID[id] = rect
		parkEntry(Entry(id: id, rect: rect))
		count += 1
		return true
	}

	/// move `id` to `rect` in place; returns whether the update was accepted.
	///
	/// the rect an entry keeps and the node it is parked in are updated where
	/// they already are when the move stays inside one node — no entry array is
	/// shifted and nothing is allocated, which is what makes a per-frame drag
	/// update `O(log n)` instead of a rebuilt tree. a move across a quadrant
	/// boundary removes from the old node and re-inserts at the new one.
	///
	/// `false` when `id` is not indexed, or when `rect` is empty or
	/// uncontainable — the previous rect then stays indexed, exactly as a
	/// refused ``insert(id:rect:)`` leaves the index untouched.
	@discardableResult
	public mutating func update(id: UInt32, rect: RectF) -> Bool {
		guard let previous = rectsByID[id] else { return false }
		guard !rect.isEmpty else { return false }
		if previous == rect { return true }
		if !nodes[0].bounds.contains(rect) {
			// the rebuild re-parks the old rect, so resolve after it, not before
			guard grow(toInclude: rect) else { return false }
			rectsByID[id] = nil
			removeEntry(id: id, rect: previous)
			count -= 1
			return insert(id: id, rect: rect)
		}
		guard let holder = holderNode(of: id, rect: previous) else {
			// the tree and the id map disagree: fall back to a re-insert, which
			// costs one walk but cannot leave a stale entry behind
			rectsByID[id] = nil
			count -= 1
			return insert(id: id, rect: rect)
		}
		if parkNode(for: rect) == holder,
		   let slot = nodes[holder].entries.firstIndex(where: { $0.id == id }) {
			nodes[holder].entries[slot] = Entry(id: id, rect: rect)
			rectsByID[id] = rect
			return true
		}
		rectsByID[id] = nil
		removeEntry(id: id, rect: previous)
		count -= 1
		return insert(id: id, rect: rect)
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
		nodes = [Node(bounds: nodes[0].bounds, entries: [], firstChild: Self.leaf, depth: 0)]
		rectsByID.removeAll()
		count = 0
	}

	// MARK: - queries

	/// every id whose rect overlaps `rect`, ascending.
	///
	/// touching edges do not count as an overlap, so a zero-area query rect
	/// returns nothing.
	public func query(_ rect: RectF) -> [UInt32] {
		var result: [UInt32] = []
		query(rect, into: &result)
		return result
	}

	/// fill `result` with every id whose rect overlaps `rect`, ascending.
	///
	/// the buffer's contents are replaced and its capacity is kept, so a
	/// per-frame caller reuses one allocation for every query it runs.
	public func query(_ rect: RectF, into result: inout [UInt32]) {
		result.removeAll(keepingCapacity: true)
		guard !rect.isEmpty else { return }
		traverse(rect, mode: .intersects) { result.append($0.id) }
		result.sort()
	}

	/// every id the marquee selects, ascending.
	///
	/// `.intersects` is the freehand lasso's rule (touch anything); `.contains`
	/// is the rectangle marquee's rule (the shape must sit wholly inside).
	public func queryMarquee(_ rect: RectF, mode: MarqueeMode = .intersects) -> [UInt32] {
		var result: [UInt32] = []
		queryMarquee(rect, mode: mode, into: &result)
		return result
	}

	/// fill `result` with every id the marquee selects, ascending.
	///
	/// the `into:` twin of ``queryMarquee(_:mode:)``: same selection, same
	/// order, and the caller's buffer keeps its capacity across calls.
	public func queryMarquee(_ rect: RectF, mode: MarqueeMode = .intersects, into result: inout [UInt32]) {
		result.removeAll(keepingCapacity: true)
		guard !rect.isEmpty else { return }
		traverse(rect, mode: mode) { result.append($0.id) }
		result.sort()
	}

	/// call `body` with every id whose rect overlaps `rect`.
	///
	/// the streaming twin of ``query(_:)``: it builds no result buffer, so a
	/// caller that filters as it walks — a hit test, a snap search — allocates
	/// nothing per visited id. the visit order is the traversal's, not
	/// ascending; a caller that needs order sorts its own collection.
	public func forEach(in rect: RectF, _ body: (UInt32) -> Void) {
		guard !rect.isEmpty else { return }
		traverse(rect, mode: .intersects) { body($0.id) }
	}

	// MARK: - tree internals

	/// the child of `node` that wholly contains `rect`, or `nil` when the rect
	/// straddles a quadrant boundary (or the node has not split).
	private func childContaining(_ rect: RectF, in node: Node) -> Int? {
		guard node.firstChild != Self.leaf else { return nil }
		let base = Int(node.firstChild)
		for offset in 0..<4 {
			let child = base + offset
			if nodes[child].bounds.contains(rect) { return child }
		}
		return nil
	}

	/// the node an entry for `rect` would be parked at: the deepest node along
	/// the child chain that wholly contains it.
	private func parkNode(for rect: RectF) -> Int {
		var index = 0
		while true {
			let node = nodes[index]
			guard let child = childContaining(rect, in: node) else { return index }
			index = child
		}
	}

	/// the node currently holding `id`'s entry for `rect`.
	///
	/// walks the same path ``removeEntry(id:rect:)`` does, so `nil` means the
	/// tree does not hold the entry the id map claims it does.
	private func holderNode(of id: UInt32, rect: RectF) -> Int? {
		var index = 0
		while true {
			if nodes[index].entries.contains(where: { $0.id == id }) { return index }
			guard let child = childContaining(rect, in: nodes[index]) else { return nil }
			index = child
		}
	}

	/// park `entry` at the deepest node that wholly contains it, splitting the
	/// leaf it lands in when that leaf overflows.
	private mutating func parkEntry(_ entry: Entry) {
		var index = 0
		while true {
			let node = nodes[index]
			if node.firstChild == Self.leaf {
				nodes[index].entries.append(entry)
				if nodes[index].entries.count > capacity && Int(node.depth) < maxDepth {
					split(index)
				}
				return
			}
			guard let child = childContaining(entry.rect, in: node) else {
				nodes[index].entries.append(entry)
				return
			}
			index = child
		}
	}

	/// split `index` into four quadrants and push down every entry that fits
	/// one; entries that straddle a boundary stay at `index`, which is the
	/// invariant `remove` and `query` both rely on.
	///
	/// a quadrant that overflows after the push-down is split in turn, walked
	/// with an explicit stack (one index per level) instead of by recursion.
	private mutating func split(_ index: Int) {
		var pending: [Int] = [index]
		pending.reserveCapacity(maxDepth + 1)
		while let current = pending.popLast() {
			let node = nodes[current]
			guard node.firstChild == Self.leaf,
			      node.entries.count > capacity,
			      Int(node.depth) < maxDepth else { continue }
			let halfWidth = node.bounds.width / 2
			let halfHeight = node.bounds.height / 2
			// a quadrant thinner than one float ulp cannot separate its entries;
			// stop there rather than mint four nodes with the same bounds
			guard halfWidth.isFinite, halfHeight.isFinite, halfWidth > 0, halfHeight > 0 else { continue }
			let midX = node.bounds.minX + halfWidth
			let midY = node.bounds.minY + halfHeight
			let base = nodes.count
			let childDepth = node.depth + 1
			nodes.append(Node(bounds: RectF(x: node.bounds.minX, y: node.bounds.minY,
			                                width: halfWidth, height: halfHeight),
			                  entries: [], firstChild: Self.leaf, depth: childDepth))
			nodes.append(Node(bounds: RectF(x: midX, y: node.bounds.minY,
			                                width: halfWidth, height: halfHeight),
			                  entries: [], firstChild: Self.leaf, depth: childDepth))
			nodes.append(Node(bounds: RectF(x: node.bounds.minX, y: midY,
			                                width: halfWidth, height: halfHeight),
			                  entries: [], firstChild: Self.leaf, depth: childDepth))
			nodes.append(Node(bounds: RectF(x: midX, y: midY,
			                                width: halfWidth, height: halfHeight),
			                  entries: [], firstChild: Self.leaf, depth: childDepth))
			nodes[current].firstChild = Int32(base)
			let carried = nodes[current].entries
			nodes[current].entries = []
			for entry in carried {
				if let child = childContaining(entry.rect, in: nodes[current]) {
					nodes[child].entries.append(entry)
				} else {
					nodes[current].entries.append(entry)
				}
			}
			for offset in 0..<4 {
				let child = base + offset
				if nodes[child].entries.count > capacity && Int(nodes[child].depth) < maxDepth {
					pending.append(child)
				}
			}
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

	/// the depth-first stack's high-water mark: a descent pushes four children
	/// and pops one, so it can trail at most three pending siblings per level.
	private var stackCapacity: Int { 3 * (maxDepth + 1) + 4 }

	/// hand every entry the query selects to `visit`, depth first.
	///
	/// iterative on purpose: the stack holds node indices (bounded by the split
	/// chain), so a document with a deep chain cannot recurse the call stack,
	/// and no node is visited whose bounds miss the query — a child's bounds
	/// lie inside its parent's.
	private func traverse(_ rect: RectF, mode: MarqueeMode, _ visit: (Entry) -> Void) {
		var stack: [Int] = []
		stack.reserveCapacity(stackCapacity)
		stack.append(0)
		while let index = stack.popLast() {
			guard nodes[index].bounds.intersects(rect) else { continue }
			for entry in nodes[index].entries {
				switch mode {
				case .intersects:
					if entry.rect.intersects(rect) { visit(entry) }
				case .contains:
					if rect.contains(entry.rect) { visit(entry) }
				}
			}
			let firstChild = nodes[index].firstChild
			guard firstChild != Self.leaf else { continue }
			let base = Int(firstChild)
			stack.append(base)
			stack.append(base + 1)
			stack.append(base + 2)
			stack.append(base + 3)
		}
	}

	// MARK: - root growth

	/// expand the root to a square that contains the old bounds and `rect`,
	/// then re-index every entry; returns whether the world could hold `rect`.
	///
	/// growth is rare (a caller starts with a 2^20 world), so the rebuild is
	/// cheaper than per-node bound bookkeeping. the side is capped at 1e30: the
	/// next power of two above that (2^100) is still finite in `Float`, so the
	/// doubling below cannot reach `.infinity`, and a rect that needs more is
	/// refused instead of poisoning the root with `inf`/`NaN`.
	private mutating func grow(toInclude rect: RectF) -> Bool {
		let union = nodes[0].bounds.union(rect)
		let side = union.width > union.height ? union.width : union.height
		guard side.isFinite, side > 0, side <= 1.0e30 else { return false }
		var power: Float = 1
		while power < side { power *= 2 }
		let centerX = union.minX + union.width / 2
		let centerY = union.minY + union.height / 2
		let expanded = RectF(x: centerX - power / 2, y: centerY - power / 2,
		                     width: power, height: power)
		guard expanded.minX.isFinite, expanded.minY.isFinite, expanded.width.isFinite,
		      expanded.contains(rect) else { return false }
		let entries = allEntries()
		nodes = [Node(bounds: expanded, entries: [], firstChild: Self.leaf, depth: 0)]
		for entry in entries {
			parkEntry(entry)
		}
		return true
	}

	private func allEntries() -> [Entry] {
		var result: [Entry] = []
		result.reserveCapacity(count)
		var stack: [Int] = [0]
		while let index = stack.popLast() {
			result.append(contentsOf: nodes[index].entries)
			let firstChild = nodes[index].firstChild
			guard firstChild != Self.leaf else { continue }
			let base = Int(firstChild)
			stack.append(base)
			stack.append(base + 1)
			stack.append(base + 2)
			stack.append(base + 3)
		}
		return result
	}
}
