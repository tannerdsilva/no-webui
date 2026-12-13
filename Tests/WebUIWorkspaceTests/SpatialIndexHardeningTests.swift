import Testing
import WebUIWire

// the geometry boundary's hardening suite (G01).
//
// `GeometryLayoutTests` and `SpatialIndexTests` in `CanvasTests.swift` pin the
// shapes the canvas already relies on and stay the regression baseline; this
// suite pins what the hardening slice adds: a non-finite rect is empty and can
// never enter an index, an indexed rect moves in place, and every query has a
// door that fills a caller's buffer instead of returning a fresh array.
//
// the fixtures are the same jittered-free grid the marquee gate uses — 8×8
// rects on a 10 px pitch — because an integer grid is the one layout whose
// expected hit set is arithmetic rather than eyeballed.

@Suite struct SpatialIndexHardeningTests {

	/// a `columns × rows` grid of 8×8 rects on a 10 px pitch, ids ascending by
	/// row: the id of the rect at (`column`, `row`) is `row * columns + column + 1`.
	private func grid(columns: Int, rows: Int) -> SpatialIndex {
		var index = SpatialIndex()
		for row in 0..<rows {
			for column in 0..<columns {
				let id = UInt32(row * columns + column + 1)
				index.insert(id: id,
				             rect: RectF(x: Float(column) * 10, y: Float(row) * 10,
				                         width: 8, height: 8))
			}
		}
		return index
	}

	// MARK: - non-finite geometry

	@Test func nonFiniteRectsAreEmpty() {
		#expect(RectF(x: 0, y: 0, width: .nan, height: 10).isEmpty)
		#expect(RectF(x: 0, y: 0, width: 10, height: .nan).isEmpty)
		#expect(RectF(x: .nan, y: 0, width: 10, height: 10).isEmpty)
		#expect(RectF(x: 0, y: .nan, width: 10, height: 10).isEmpty)
		#expect(RectF(x: 0, y: 0, width: .infinity, height: 10).isEmpty)
		#expect(RectF(x: 0, y: 0, width: 10, height: -.infinity).isEmpty)
		#expect(RectF(x: .infinity, y: 0, width: 10, height: 10).isEmpty)
		#expect(RectF(x: -.infinity, y: 0, width: 10, height: 10).isEmpty)
		// a finite rect answers exactly as it did before the change
		#expect(!RectF(x: 0, y: 0, width: 10, height: 10).isEmpty)
		#expect(RectF(x: 0, y: 0, width: 0, height: 10).isEmpty)
		#expect(RectF(x: 0, y: 0, width: -5, height: 10).isEmpty)
		#expect(RectF.zero.isEmpty)
	}

	@Test func nonFiniteRectsAreRefused() {
		var index = SpatialIndex()
		#expect(index.insert(id: 1, rect: RectF(x: 0, y: 0, width: .infinity, height: 10)) == false)
		#expect(index.insert(id: 2, rect: RectF(x: 0, y: 0, width: .nan, height: 10)) == false)
		#expect(index.insert(id: 3, rect: RectF(x: .nan, y: 0, width: 10, height: 10)) == false)
		#expect(index.insert(id: 4, rect: RectF(x: 0, y: 0, width: 10, height: .infinity)) == false)
		#expect(index.isEmpty)
		#expect(index.count == 0)
		#expect(!index.contains(id: 1))
		// the root bounds are untouched by a refused insert
		#expect(index.bounds == SpatialIndex().bounds)

		index.insert(id: 5, rect: RectF(x: 0, y: 0, width: 10, height: 10))
		// a non-finite query matches nothing rather than comparing against NaN
		#expect(index.query(RectF(x: 0, y: 0, width: .nan, height: 10)).isEmpty)
		#expect(index.queryMarquee(RectF(x: 0, y: 0, width: .infinity, height: 10)).isEmpty)
		var streamed: [UInt32] = []
		index.forEach(in: RectF(x: 0, y: 0, width: .nan, height: 10)) { streamed.append($0) }
		#expect(streamed.isEmpty)
		var buffer: [UInt32] = [99]
		index.query(RectF(x: 0, y: 0, width: .nan, height: 10), into: &buffer)
		#expect(buffer.isEmpty)
	}

	// MARK: - update

	@Test func updateMovesWithinOneNode() {
		var index = grid(columns: 20, rows: 20)
		#expect(index.count == 400)
		// one pixel in each direction: the entry stays parked in the same node,
		// which is the fast path that writes the rect in place
		#expect(index.update(id: 1, rect: RectF(x: 1, y: 1, width: 8, height: 8)) == true)
		#expect(index.count == 400)
		#expect(index.rect(for: 1) == RectF(x: 1, y: 1, width: 8, height: 8))
		// the old top-left corner is no longer covered, the new bottom-right is
		#expect(index.query(RectF(x: 0.25, y: 0.25, width: 0.5, height: 0.5)).isEmpty)
		#expect(index.query(RectF(x: 8.25, y: 8.25, width: 0.5, height: 0.5)) == [1])
		// every other id is where it was
		#expect(index.rect(for: 2) == RectF(x: 10, y: 0, width: 8, height: 8))
		#expect(index.rect(for: 21) == RectF(x: 0, y: 10, width: 8, height: 8))
	}

	@Test func updateMovesAcrossQuadrants() {
		var index = grid(columns: 20, rows: 20)
		// from the world's top-left quadrant to a distant one: the entry leaves
		// its node, so the update is a remove plus a re-park
		#expect(index.update(id: 1, rect: RectF(x: 200, y: 200, width: 8, height: 8)) == true)
		#expect(index.count == 400)
		#expect(index.rect(for: 1) == RectF(x: 200, y: 200, width: 8, height: 8))
		#expect(index.query(RectF(x: 0, y: 0, width: 8, height: 8)).isEmpty)
		#expect(index.query(RectF(x: 200, y: 200, width: 8, height: 8)) == [1])
		// and back again: the reverse move is as cheap and leaves no ghost
		#expect(index.update(id: 1, rect: RectF(x: 0, y: 0, width: 8, height: 8)) == true)
		#expect(index.query(RectF(x: 200, y: 200, width: 8, height: 8)).isEmpty)
		#expect(index.query(RectF(x: 0, y: 0, width: 8, height: 8)) == [1])
	}

	@Test func updateRefusesUnknownIDAndEmptyRect() {
		var index = grid(columns: 4, rows: 4)
		#expect(index.update(id: 999, rect: RectF(x: 0, y: 0, width: 8, height: 8)) == false)
		#expect(index.count == 16)
		// an empty (here: non-finite) rect is refused the way `insert` refuses
		// it, and the previous rect stays indexed
		#expect(index.update(id: 1, rect: RectF(x: 0, y: 0, width: .nan, height: 8)) == false)
		#expect(index.rect(for: 1) == RectF(x: 0, y: 0, width: 8, height: 8))
		#expect(index.count == 16)
		#expect(index.query(RectF(x: 0, y: 0, width: 8, height: 8)) == [1])
		// an unchanged rect is a no-op that still reports acceptance
		#expect(index.update(id: 1, rect: RectF(x: 0, y: 0, width: 8, height: 8)) == true)
		#expect(index.count == 16)
	}

	// the equivalence the fast paths must preserve: after any sequence of
	// moves, an incrementally updated index answers exactly like one built by
	// remove + insert, and it still holds one entry per id.
	@Test func updateAgreesWithRemoveAndInsert() {
		let original = grid(columns: 20, rows: 20)
		var moved = original
		var rebuilt = original
		for step in 0..<400 {
			let id = UInt32(step + 1)
			let row = Float(step / 20) * 10
			let column = Float(step % 20) * 10
			// a deterministic nudge that keeps every rect inside the world
			let nudge = Float(step % 5) * 2 - 4
			let target = RectF(x: column + nudge, y: row - nudge, width: 8, height: 8)
			#expect(moved.update(id: id, rect: target) == true)
			rebuilt.remove(id: id)
			#expect(rebuilt.insert(id: id, rect: target) == true)
		}
		#expect(moved.count == rebuilt.count)
		for id in UInt32(1)...400 {
			#expect(moved.rect(for: id) == rebuilt.rect(for: id))
		}
		for window in [RectF(x: 0, y: 0, width: 1000, height: 1000),
		               RectF(x: 50, y: 50, width: 100, height: 100),
		               RectF(x: 0, y: 0, width: 8, height: 8),
		               RectF(x: 190, y: 190, width: 30, height: 30)] {
			#expect(moved.query(window) == rebuilt.query(window))
			#expect(moved.queryMarquee(window, mode: .contains) == rebuilt.queryMarquee(window, mode: .contains))
		}
		#expect(moved.query(RectF(x: 0, y: 0, width: 1000, height: 1000)).count == 400)
	}

	// MARK: - forEach

	@Test func forEachStreamsTheSameIDsAsQuery() {
		let index = grid(columns: 20, rows: 20)
		for marquee in [RectF(x: 0, y: 0, width: 1000, height: 1000),
		                RectF(x: 15, y: 15, width: 40, height: 40),
		                RectF(x: 0, y: 0, width: 1, height: 1),
		                RectF(x: 500, y: 500, width: 10, height: 10)] {
			var streamed: [UInt32] = []
			index.forEach(in: marquee) { streamed.append($0) }
			// the visit order is the traversal's; the id set is the query's
			streamed.sort()
			#expect(streamed == index.query(marquee))
		}
		var visited = 0
		index.forEach(in: .zero) { _ in visited += 1 }
		#expect(visited == 0)
		#expect(index.query(RectF(x: 0, y: 0, width: 1000, height: 1000)).count == 400)
	}

	// MARK: - buffer reuse

	@Test func queryIntoReusesTheCallersBuffer() {
		let index = grid(columns: 20, rows: 20)
		let wide = RectF(x: 0, y: 0, width: 1000, height: 1000)
		var buffer: [UInt32] = []
		buffer.reserveCapacity(1024)
		index.query(wide, into: &buffer)
		#expect(buffer.count == 400)
		let capacity = buffer.capacity
		#expect(capacity >= 1024)
		let address = buffer.withUnsafeMutableBufferPointer { pointer in
			pointer.baseAddress.map { UnsafeMutableRawPointer($0) }
		}
		#expect(address != nil)
		// the same query again fills the same storage; nothing is reallocated
		index.query(wide, into: &buffer)
		let again = buffer.withUnsafeMutableBufferPointer { pointer in
			pointer.baseAddress.map { UnsafeMutableRawPointer($0) }
		}
		#expect(buffer.count == 400)
		#expect(buffer.capacity == capacity)
		#expect(again == address)
		// a narrower query replaces the contents instead of appending to them
		index.query(RectF(x: 0, y: 0, width: 15, height: 15), into: &buffer)
		#expect(buffer == [1, 2, 21, 22])
		#expect(buffer.capacity == capacity)
	}

	@Test func queryMarqueeIntoMatchesTheReturningDoor() {
		let index = grid(columns: 20, rows: 20)
		var buffer: [UInt32] = []
		buffer.reserveCapacity(512)
		for marquee in [RectF(x: 0, y: 0, width: 1000, height: 1000),
		                RectF(x: 15, y: 15, width: 40, height: 40),
		                RectF(x: 0, y: 0, width: 8, height: 8),
		                RectF(x: -10, y: -10, width: 0, height: 10)] {
			for mode in [SpatialIndex.MarqueeMode.intersects, SpatialIndex.MarqueeMode.contains] {
				index.queryMarquee(marquee, mode: mode, into: &buffer)
				#expect(buffer == index.queryMarquee(marquee, mode: mode))
			}
		}
		#expect(buffer.isEmpty)
		#expect(buffer.capacity >= 512)
	}

	// entries that straddle a quadrant boundary stay parked at the interior
	// node, and identical rects can never be pushed into a quadrant: both are
	// cases a query must still reach and a split must not lose.
	@Test func straddlingAndIdenticalEntriesStayReachable() {
		var index = SpatialIndex()
		for step in 0..<10 {
			let x = Float(step) * 10 - 300
			#expect(index.insert(id: UInt32(step + 1),
			                     rect: RectF(x: x, y: -300, width: 600, height: 600)) == true)
		}
		#expect(index.count == 10)
		#expect(index.query(RectF(x: 0, y: 0, width: 10, height: 10)).count == 10)
		var streamed: [UInt32] = []
		index.forEach(in: RectF(x: 0, y: 0, width: 10, height: 10)) { streamed.append($0) }
		#expect(streamed.count == 10)
		#expect(index.queryMarquee(RectF(x: -400, y: -400, width: 500, height: 500),
		                           mode: .contains).isEmpty)

		var stacked = SpatialIndex()
		let same = RectF(x: 0, y: 0, width: 4, height: 4)
		for id in UInt32(1)...50 {
			#expect(stacked.insert(id: id, rect: same) == true)
		}
		#expect(stacked.count == 50)
		#expect(stacked.query(same).count == 50)
		#expect(stacked.query(RectF(x: 10, y: 10, width: 4, height: 4)).isEmpty)
		for id in UInt32(1)...50 {
			#expect(stacked.remove(id: id) == true)
		}
		#expect(stacked.isEmpty)
		#expect(stacked.query(same).isEmpty)
	}

	// MARK: - root growth

	@Test func growStaysFiniteForAHugeRect() {
		var index = SpatialIndex()
		let huge = RectF(x: 0, y: 0, width: 1.0e30, height: 1.0e30)
		#expect(index.insert(id: 1, rect: huge) == true)
		#expect(index.count == 1)
		// the doubling that sizes the new root stops at 2^100, so the bounds a
		// 1e30-side rect forces are still finite — never `inf`, never `NaN`
		#expect(index.bounds.minX.isFinite)
		#expect(index.bounds.minY.isFinite)
		#expect(index.bounds.width.isFinite)
		#expect(index.bounds.height.isFinite)
		#expect(index.bounds.width > 0)
		#expect(index.bounds.height > 0)
		#expect(index.bounds.contains(huge))
		#expect(index.query(RectF(x: 1, y: 1, width: 1, height: 1)) == [1])
		// the grown world still answers, and it can still be updated
		#expect(index.update(id: 1, rect: RectF(x: 2, y: 2, width: 8, height: 8)) == true)
		#expect(index.rect(for: 1) == RectF(x: 2, y: 2, width: 8, height: 8))
		#expect(index.query(RectF(x: 2, y: 2, width: 8, height: 8)) == [1])
	}

	@Test func rectWhoseFarEdgeOverflowsIsRefused() {
		var index = grid(columns: 4, rows: 4)
		let before = index.bounds
		// every field is finite, so the rect is not empty — but `x + width`
		// overflows `Float`, so the world would have to grow past the cap and
		// the insert is refused instead of parking an unreachable entry
		let overflowing = RectF(x: 3.0e38, y: 0, width: 1.0e38, height: 10)
		#expect(!overflowing.isEmpty)
		#expect(!overflowing.maxX.isFinite)
		#expect(index.insert(id: 99, rect: overflowing) == false)
		#expect(index.count == 16)
		#expect(!index.contains(id: 99))
		#expect(index.bounds == before)
		#expect(index.bounds.width.isFinite)
		// the same cap refuses an update, leaving the previous rect in place
		#expect(index.update(id: 1, rect: overflowing) == false)
		#expect(index.rect(for: 1) == RectF(x: 0, y: 0, width: 8, height: 8))
		#expect(index.count == 16)
	}
}