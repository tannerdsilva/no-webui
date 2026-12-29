import WebUIWire

// MARK: - cycle-free tree
//
// a replicated tree over parent pointers (D10). each node's parent is a
// last-writer-wins register, so a reparent is one assignment rather than a
// rewrite of the subtree.
//
// cycles are the hard part. a single move can point a node at its own
// descendant, and two concurrent moves can close a loop with no single
// culprit, so "reject the op that created the cycle" is not order-independent:
// the peer that saw the second move rejects it, and the peer that saw the first
// move rejects that one instead. this tree therefore keeps the winning
// assignment per node and resolves cycles as a pure function of that set: it
// finds every node whose parent edge lies on a cycle and drops the edge with
// the smallest stamp, repeating until no cycle remains. every replica holding
// the same assignments computes the same forest, whatever order they arrived
// in.

/// a replicated tree of parent pointers that cannot contain a cycle.
///
/// convergence argument: the state is a map of per-node winning assignments
/// (a pointwise maximum over ``HLC``'s total order, hence a join), and the
/// effective forest is a deterministic function of that map. ``assign(_:to:at:)``
/// reports whether the requested parent survived the resolution, but the state
/// never depends on the report.
public struct CycleFreeTree<NodeID: Hashable & Comparable & Sendable>: Sendable {

	/// one node's winning parent assignment.
	public struct Assignment: Sendable, Equatable {

		/// the parent the assignment names, or `nil` for a root.
		public let parent: NodeID?

		/// the stamp that won this node.
		public let stamp: HLC

		public init(parent: NodeID?, stamp: HLC) {
			self.parent = parent
			self.stamp = stamp
		}
	}

	private var desired: [NodeID: Assignment]
	private var effective: [NodeID: NodeID?]

	public init() {
		desired = [:]
		effective = [:]
	}

	/// the tree's nodes, sorted.
	public var nodes: [NodeID] { desired.keys.sorted() }

	/// the number of nodes.
	public var count: Int { desired.count }

	/// whether the tree has no nodes.
	public var isEmpty: Bool { desired.isEmpty }

	/// whether `node` has an assignment.
	public func contains(_ node: NodeID) -> Bool { desired[node] != nil }

	/// the winning assignment for `node`, before cycle resolution.
	public func assignment(for node: NodeID) -> Assignment? { desired[node] }

	/// the effective parent after cycle resolution, or `nil` for a root.
	public func parent(of node: NodeID) -> NodeID? { effective[node] ?? nil }

	/// the effective children of `parent` (`nil` for roots), sorted.
	public func children(of parent: NodeID?) -> [NodeID] {
		var out: [NodeID] = []
		for node in desired.keys where (effective[node] ?? nil) == parent { out.append(node) }
		return out.sorted()
	}

	/// the effective roots, sorted.
	public var roots: [NodeID] { children(of: nil) }

	/// whether the effective forest contains a cycle. false by construction;
	/// exposed so a caller can assert the invariant rather than trust it.
	public var hasCycle: Bool { !CycleFreeTree.cycleNodes(effective).isEmpty }

	/// whether `ancestor` is on the effective parent chain of `node`.
	public func isAncestor(_ ancestor: NodeID, of node: NodeID) -> Bool {
		var current = parent(of: node)
		var steps = 0
		while let step = current {
			if step == ancestor { return true }
			steps += 1
			guard steps <= count else { return false }
			current = parent(of: step)
		}
		return false
	}

	/// assign `parent` to `node` at `stamp`, then resolve cycles.
	///
	/// returns whether `parent` is the node's effective parent after resolution
	/// — `false` means the move was rejected (it lost the stamp comparison or
	/// its edge was the one the resolver dropped).
	@discardableResult
	public mutating func assign(_ parent: NodeID?, to node: NodeID, at stamp: HLC) -> Bool {
		if let existing = desired[node] {
			if stamp < existing.stamp { return false }
			if stamp == existing.stamp, existing.parent != parent {
				// the same stamp with a different parent is a malformed duplicate;
				// pick one deterministically rather than letting arrival order decide.
				if !CycleFreeTree.less(parent, existing.parent) { return false }
			}
		}
		desired[node] = Assignment(parent: parent, stamp: stamp)
		resolve()
		return (effective[node] ?? nil) == parent
	}

	/// merge another replica's assignments, keeping the greater stamp per node.
	///
	/// returns the number of nodes whose winning assignment changed.
	@discardableResult
	public mutating func merge(_ other: CycleFreeTree<NodeID>) -> Int {
		var changed = 0
		for (node, assignment) in other.desired {
			if let existing = desired[node] {
				if assignment.stamp > existing.stamp {
					desired[node] = assignment
					changed += 1
				} else if assignment.stamp == existing.stamp,
					assignment.parent != existing.parent,
					CycleFreeTree.less(assignment.parent, existing.parent) {
					desired[node] = assignment
					changed += 1
				}
			} else {
				desired[node] = assignment
				changed += 1
			}
		}
		if changed > 0 { resolve() }
		return changed
	}

	// MARK: - cycle resolution

	private mutating func resolve() {
		var parents: [NodeID: NodeID?] = [:]
		for (node, assignment) in desired { parents[node] = assignment.parent }
		while true {
			let cycle = CycleFreeTree.cycleNodes(parents)
			guard !cycle.isEmpty else { break }
			// the victim is the globally smallest-stamped edge among every edge
			// on a cycle, so the choice does not depend on which cycle was
			// discovered first.
			var victim: NodeID? = nil
			var victimStamp: HLC? = nil
			for node in cycle.sorted() {
				guard let stamp = desired[node]?.stamp else { continue }
				if let best = victimStamp, !(stamp < best) { continue }
				victimStamp = stamp
				victim = node
			}
			guard let victim else { break }
			parents[victim] = nil
		}
		effective = parents
	}

	/// every node whose parent edge lies on a cycle.
	private static func cycleNodes(_ parents: [NodeID: NodeID?]) -> Set<NodeID> {
		var onCycle: Set<NodeID> = []
		for start in parents.keys.sorted() {
			var path: [NodeID] = []
			var indexByNode: [NodeID: Int] = [:]
			var current: NodeID? = start
			while let node = current {
				if let index = indexByNode[node] {
					for member in path[index...] { onCycle.insert(member) }
					break
				}
				indexByNode[node] = path.count
				path.append(node)
				current = parents[node] ?? nil
			}
		}
		return onCycle
	}

	/// optional ordering for the same-stamp tie-break: `nil` (a root) sorts
	/// before every parent id.
	private static func less(_ lhs: NodeID?, _ rhs: NodeID?) -> Bool {
		switch (lhs, rhs) {
		case (nil, nil):
			return false
		case (nil, .some(_)):
			return true
		case (.some(_), nil):
			return false
		case (.some(let left), .some(let right)):
			return left < right
		}
	}
}

extension CycleFreeTree: Equatable {}
