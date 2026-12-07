// the fenwick (binary indexed) tree the virtualizer stands on.
//
// a list taller than the browser's css ceiling still needs an o(log n) answer
// to "which row starts at this scroll offset", and a million rows of variable
// height make the naive prefix walk o(n) per frame. a fenwick tree keeps the
// prefix sums in one array: update and query are both o(log n), and the tree
// never stores an offset per row beyond the row's own size, so a million rows
// cost 16 bytes each (the value and the tree slot).
//
// the type is foundation-free and embedded-clean: `[Int]`, integers and the
// stdlib only. it lives in the wire leaf because the virtualizer — a value the
// server and the browser both run — owns it, not because a page renders it.

/// a fenwick tree over row sizes: o(log n) prefix sums, point updates and
/// offset-to-index lookup.
///
/// the tree is 1-based internally (`tree[0]` is the unused sentinel), which is
/// what makes the `i & -i` walk a single subtraction per level. a caller never
/// sees that: every index in this api is 0-based, exactly like an array.
public struct FenwickTree: Sendable, Equatable {
	/// how many values the tree holds.
	public private(set) var count: Int
	/// the sum of every value — kept beside the tree so a lookup's bound check
	/// costs one comparison, not a second prefix walk.
	public private(set) var total: Int
	/// the fenwick nodes, 1-based. `tree[i]` covers `(i - i & -i, i]`.
	private var tree: [Int]
	/// the values themselves, so `setValue` can turn an assignment into a delta.
	private var values: [Int]

	/// a tree of `count` rows, each `value` tall — the uniform-height fast path.
	///
	/// a row height of zero is legal (a collapsed row still occupies an index);
	/// a negative one is not, and is clamped to zero rather than corrupting the
	/// prefix sums every later lookup depends on.
	public init(count: Int, value: Int = 1) {
		let n = max(0, count)
		let v = max(0, value)
		self.count = n
		self.total = n * v
		self.values = Array(repeating: v, count: n)
		self.tree = Array(repeating: 0, count: n + 1)
		if n > 0 {
			for i in 0..<n { tree[i + 1] = v }
			// the o(n) build: every node absorbs its child once.
			var i = 1
			while i <= n {
				let parent = i + (i & -i)
				if parent <= n { tree[parent] += tree[i] }
				i += 1
			}
		}
	}

	/// a tree over explicit row sizes.
	public init(values: [Int]) {
		let n = values.count
		self.count = n
		self.total = values.reduce(0) { $0 + max(0, $1) }
		self.values = values.map { max(0, $0) }
		self.tree = Array(repeating: 0, count: n + 1)
		if n > 0 {
			for i in 0..<n { tree[i + 1] = self.values[i] }
			var i = 1
			while i <= n {
				let parent = i + (i & -i)
				if parent <= n { tree[parent] += tree[i] }
				i += 1
			}
		}
	}

	/// the size of one row.
	public func value(at index: Int) -> Int {
		guard index >= 0, index < count else { return 0 }
		return values[index]
	}

	/// replace one row's size, adjusting every prefix sum above it.
	public mutating func setValue(_ value: Int, at index: Int) {
		guard index >= 0, index < count else { return }
		let next = max(0, value)
		let delta = next - values[index]
		guard delta != 0 else { return }
		values[index] = next
		total += delta
		var i = index + 1
		while i <= count {
			tree[i] += delta
			i += i & -i
		}
	}

	/// add `delta` to one row's size.
	public mutating func add(_ delta: Int, at index: Int) {
		guard index >= 0, index < count else { return }
		setValue(values[index] + delta, at: index)
	}

	/// the sum of the first `index` rows — `[0, index)`, not `[0, index]`.
	///
	/// the half-open shape is the one callers already use for ranges; an index
	/// outside the list clamps, so `prefixSum(upTo: count)` is the total and a
	/// negative index is zero.
	public func prefixSum(upTo index: Int) -> Int {
		var i = min(max(index, 0), count)
		var sum = 0
		while i > 0 {
			sum += tree[i]
			i -= i & -i
		}
		return sum
	}

	/// the index of the row containing byte/px `offset`.
	///
	/// the answer is the last row whose prefix sum is `<= offset`, so an offset
	/// exactly on a boundary belongs to the row that starts there. an offset at
	/// or past the total answers `count` (one past the last row) — the
	/// half-open convention `range(offset:extent:)` needs to produce an empty
	/// tail instead of pinning the last row.
	public func index(atOffset offset: Int) -> Int {
		guard count > 0, offset > 0 else { return 0 }
		guard offset < total else { return count }
		var bit = 1
		while bit <= count { bit <<= 1 }
		bit >>= 1
		var position = 0
		var remaining = offset
		return tree.withUnsafeBufferPointer { nodes in
			while bit > 0 {
				let next = position + bit
				if next <= count, nodes[next] <= remaining {
					position = next
					remaining -= nodes[next]
				}
				bit >>= 1
			}
			return min(position, count - 1)
		}
	}

	/// the rows intersecting `[offset, offset + extent)`.
	///
	/// an empty extent answers an empty range at the containing row. an extent
	/// past the end clamps to `count`, so a caller never indexes a row that
	/// does not exist.
	public func range(offset: Int, extent: Int) -> Range<Int> {
		guard count > 0 else { return 0..<0 }
		let start = index(atOffset: offset)
		guard extent > 0, start < count else { return start..<start }
		let endOffset = offset + extent - 1
		let end = endOffset < offset ? count : min(count, index(atOffset: endOffset) + 1)
		return start..<max(start, end)
	}
}
