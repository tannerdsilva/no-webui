import WebUIWire

// MARK: - fugue sequence
//
// a replicated ordered sequence (D10). an index-based insert would be a
// position that remote ops invalidate, so the sequence is a tree instead: each
// element records the element it follows (its left origin) and the side it
// hangs on, and the visible order is a traversal of that tree. the op is the
// node, not the index, so it means the same thing on every replica.
//
// the algorithm is Fugue (Weidner & Kleppmann, "The Art of the Fugue",
// Algorithm 1): a new element becomes a right child of its left origin when
// that origin has no right child, and a left child of its right origin
// otherwise. siblings are ordered by id, so concurrent inserts at one position
// have one deterministic order.
//
// deletions are tombstones, not removals: the node stays in the tree, and a
// delete op can arrive before the insert it names. an orphan node (a parent
// that has not arrived yet) is stored and simply unreachable from the root
// until the parent lands, so out-of-order delivery needs no side buffer.

/// a Fugue list CRDT: a replicated ordered sequence whose insertion tree gives
/// a deterministic order without an index rewrite.
///
/// convergence argument: the state is a set of nodes plus a set of deleted ids,
/// and both grow by union. the traversal is a pure function of those sets, so
/// two replicas holding the same set produce the same sequence whatever order
/// the ops arrived in. ``apply(_:)`` is idempotent by construction: a node id
/// that is already present is a duplicate, and a delete of an already-deleted
/// id is a no-op.
public struct FugueSequence<Element: Sendable & Equatable>: Sendable, Equatable {

	/// which side of its parent a node hangs on.
	public enum Side: UInt8, Sendable, Hashable {
		/// traversed before the parent.
		case left = 0
		/// traversed after the parent.
		case right = 1
	}

	/// one element in the tree.
	public struct Node: Sendable, Equatable {

		/// the element's identity: the stamp of the insert that created it.
		public let id: HLC

		/// the parent node, or `nil` for a child of the virtual root.
		public let parent: HLC?

		/// which side of the parent the node hangs on.
		public let side: Side

		/// the element's value. a tombstone keeps it so a restore can reuse it.
		public let value: Element

		public init(id: HLC, parent: HLC?, side: Side, value: Element) {
			self.id = id
			self.parent = parent
			self.side = side
			self.value = value
		}
	}

	/// one replicated sequence operation.
	public enum Op: Sendable, Equatable {
		/// add a node to the tree.
		case insert(Node)
		/// tombstone the node with this id.
		case delete(HLC)
	}

	private var nodes: [HLC: Node]
	private var deleted: Set<HLC>

	public init() {
		nodes = [:]
		deleted = []
	}

	/// the number of live elements.
	public var visibleCount: Int { visibleIDs.count }

	/// whether the sequence has no live elements.
	public var isEmpty: Bool { visibleIDs.isEmpty }

	/// the number of tombstoned elements.
	public var tombstoneCount: Int { deleted.count }

	/// the number of nodes in the tree, tombstones included.
	public var nodeCount: Int { nodes.count }

	/// whether a node with this id exists.
	public func contains(_ id: HLC) -> Bool { nodes[id] != nil }

	/// whether the node with this id is tombstoned.
	public func isDeleted(_ id: HLC) -> Bool { deleted.contains(id) }

	/// the node with this id, or `nil`.
	public func node(_ id: HLC) -> Node? { nodes[id] }

	/// the live values in sequence order.
	public var values: [Element] {
		var out: [Element] = []
		for id in visibleIDs {
			if let node = nodes[id] { out.append(node.value) }
		}
		return out
	}

	/// the live node ids in sequence order.
	public var visibleIDs: [HLC] { traversal(includeTombstones: false) }

	/// every node id in traversal order, tombstones included.
	public var allIDs: [HLC] { traversal(includeTombstones: true) }

	// MARK: - local edits

	/// insert `element` at a visible `index`, minting a node with `id`.
	///
	/// returns the op to broadcast, or `nil` when the index is out of range or
	/// `id` is already present.
	public mutating func insert(_ element: Element, at index: Int, id: HLC) -> Op? {
		let visible = visibleIDs
		guard index >= 0, index <= visible.count else { return nil }
		let left: HLC? = index == 0 ? nil : visible[index - 1]
		return insert(element, after: left, before: successor(of: left), id: id)
	}

	/// insert `element` between two anchors.
	///
	/// `leftOrigin` is the element the new one follows (`nil` for the start);
	/// `rightOrigin` is the element it precedes (`nil` for the end). the anchors
	/// are stable ids, so the same op applies at the same logical place after a
	/// remote insert moved the index. returns `nil` when `id` is already present
	/// or the anchors cannot place the node.
	public mutating func insert(
		_ element: Element,
		after leftOrigin: HLC?,
		before rightOrigin: HLC?,
		id: HLC
	) -> Op? {
		guard let node = node(for: element, after: leftOrigin, before: rightOrigin, id: id) else { return nil }
		nodes[id] = node
		return .insert(node)
	}

	/// the node an insert would create, without inserting it.
	///
	/// the placement rule is Fugue's: a right child of the left origin when that
	/// origin has no right child, otherwise a left child of the right origin.
	/// the caller carries the returned node in the op, so every replica applies
	/// the author's placement rather than re-deriving it from local state.
	public func node(
		for element: Element,
		after leftOrigin: HLC?,
		before rightOrigin: HLC?,
		id: HLC
	) -> Node? {
		guard nodes[id] == nil else { return nil }
		let parent: HLC?
		let side: Side
		if !hasRightChild(leftOrigin) {
			parent = leftOrigin
			side = .right
		} else {
			guard let rightOrigin else { return nil }
			parent = rightOrigin
			side = .left
		}
		return Node(id: id, parent: parent, side: side, value: element)
	}

	/// tombstone the element at a visible `index`; returns the op to broadcast.
	@discardableResult
	public mutating func remove(at index: Int) -> Op? {
		let visible = visibleIDs
		guard index >= 0, index < visible.count else { return nil }
		let target = visible[index]
		guard !deleted.contains(target) else { return nil }
		deleted.insert(target)
		return .delete(target)
	}

	/// tombstone the node with `id`; returns whether it changed anything.
	///
	/// a delete may arrive before the insert it names, so the id is tombstoned
	/// even when the node is not present yet — the insert, when it lands, is
	/// stored and filtered by the tombstone.
	@discardableResult
	public mutating func delete(_ id: HLC) -> Bool {
		guard !deleted.contains(id) else { return false }
		deleted.insert(id)
		return true
	}

	/// re-insert a tombstoned element at the tombstone's position.
	///
	/// the tombstone stays buried; the restore is a new node with `stamp` as
	/// its id, so every replica that applies the same op mints the same node.
	/// returns the new node, or `nil` when `id` is not tombstoned or `stamp` is
	/// already taken.
	public mutating func restore(_ id: HLC, at stamp: HLC) -> Node? {
		guard let node = nodes[id], deleted.contains(id), nodes[stamp] == nil else { return nil }
		let parent: HLC?
		let side: Side
		if !hasRightChild(id) {
			parent = id
			side = .right
		} else {
			guard let right = successor(of: id) else { return nil }
			parent = right
			side = .left
		}
		let restored = Node(id: stamp, parent: parent, side: side, value: node.value)
		nodes[stamp] = restored
		return restored
	}

	// MARK: - replication

	/// apply a remote op. idempotent: a duplicate insert or delete is a no-op.
	@discardableResult
	public mutating func apply(_ op: Op) -> Bool {
		switch op {
		case .insert(let node):
			guard nodes[node.id] == nil else { return false }
			nodes[node.id] = node
			return true
		case .delete(let id):
			guard !deleted.contains(id) else { return false }
			deleted.insert(id)
			return true
		}
	}

	/// merge another replica's state by set union; returns the number of nodes
	/// and tombstones added.
	@discardableResult
	public mutating func merge(_ other: FugueSequence<Element>) -> Int {
		var changed = 0
		for (id, node) in other.nodes where nodes[id] == nil {
			nodes[id] = node
			changed += 1
		}
		for id in other.deleted where !deleted.contains(id) {
			deleted.insert(id)
			changed += 1
		}
		return changed
	}

	// MARK: - traversal

	/// the node after `id` in the traversal that includes tombstones, or the
	/// first node when `id` is `nil`. `nil` when `id` is the last node.
	public func successor(of id: HLC?) -> HLC? {
		let all = allIDs
		guard let id else { return all.first }
		guard let index = all.firstIndex(of: id) else { return nil }
		let next = index + 1
		return next < all.count ? all[next] : nil
	}

	private func hasRightChild(_ parent: HLC?) -> Bool {
		for node in nodes.values where node.parent == parent && node.side == .right {
			return true
		}
		return false
	}

	/// the sequence's ids in traversal order.
	///
	/// the walk is iterative on purpose. it used to recurse per node, which is
	/// one stack frame per character of a block: a 1,000-character paragraph
	/// overflowed a 512 KiB thread stack in a debug build, and the wasm island
	/// has a smaller stack still. an explicit stack costs one array and makes
	/// the depth the heap's problem, not the caller's.
	private func traversal(includeTombstones: Bool) -> [HLC] {
		var leftChildren: [HLC?: [HLC]] = [:]
		var rightChildren: [HLC?: [HLC]] = [:]
		for node in nodes.values {
			switch node.side {
			case .left:
				leftChildren[node.parent, default: []].append(node.id)
			case .right:
				rightChildren[node.parent, default: []].append(node.id)
			}
		}
		// the frame a recursive walk would have been in: either descend into a
		// parent's children, or emit that parent between its two subtrees.
		var ordered: [HLC] = []
		ordered.reserveCapacity(nodes.count)
		var visited: Set<HLC> = []
		var stack: [TraversalFrame] = [.visit(nil)]
		while let frame = stack.popLast() {
			switch frame {
			case .emit(let parent):
				if let parent, includeTombstones || !deleted.contains(parent) {
					ordered.append(parent)
				}
			case .visit(let parent):
				for child in (rightChildren[parent] ?? []).sorted().reversed()
				where visited.insert(child).inserted {
					stack.append(.visit(child))
				}
				stack.append(.emit(parent))
				for child in (leftChildren[parent] ?? []).sorted().reversed()
				where visited.insert(child).inserted {
					stack.append(.visit(child))
				}
			}
		}
		return ordered
	}

}

/// one step of the iterative traversal: descend into a parent's children, or
/// emit that parent between its two subtrees.
private enum TraversalFrame {
	case visit(HLC?)
	case emit(HLC?)
}
