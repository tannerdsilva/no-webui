import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer

// the d13 gate: a 1,000,000-row list has an o(log n) offset lookup, a window
// that never exceeds the page ceiling, and a structural differ that ships only
// the ops that moved — with the byte scanner provably untouched.
//
// the timing assertions measure the lookup itself (clock read included, so the
// number is conservative) rather than a batch average: p50 and p95 are the
// report the slice asks for, and both must sit under 5 µs. a 2,000-lookup
// warm-up is discarded and the assertion uses the median of 3 batches of
// 20,000 samples, so one contention blip under a parallel run cannot flake it.

@Suite("VirtualizerAndArenaDiffTests", .serialized)
struct VirtualizerAndArenaDiffTests {
	private static let rowCount = 1_000_000
	private static let rowHeight = 28

	private func microseconds(_ duration: Duration) -> Double {
		Double(duration.components.attoseconds) / 1e12
			+ Double(duration.components.seconds) * 1e6
	}

	private func format(_ value: Double) -> String {
		String(format: "%.3f", value)
	}

	// MARK: - fenwick

	@Test("a 1M-row fenwick lookup stays under 5 µs at p50 and p95")
	func fenwickLookupIsSubMicrosecond() {
		let tree = FenwickTree(count: Self.rowCount, value: Self.rowHeight)
		#expect(tree.total == Self.rowCount * Self.rowHeight)
		#expect(tree.prefixSum(upTo: 0) == 0)
		#expect(tree.prefixSum(upTo: 1) == Self.rowHeight)
		#expect(tree.prefixSum(upTo: Self.rowCount) == tree.total)
		#expect(tree.index(atOffset: 0) == 0)
		#expect(tree.index(atOffset: Self.rowHeight) == 1)
		#expect(tree.index(atOffset: tree.total) == Self.rowCount)

		// a deterministic spread over the whole range, so the percentile is
		// not an artefact of the first page staying in cache.
		var state: UInt64 = 0x9e37_79b9_7f4a_7c15
		func nextOffset() -> Int {
			state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
			return Int(state % UInt64(tree.total))
		}
		let clock = ContinuousClock()
		var checksum = 0
		func measureBatch(_ count: Int) -> (p50: Double, p95: Double) {
			var samples: [Double] = []
			samples.reserveCapacity(count)
			for _ in 0..<count {
				let offset = nextOffset()
				let start = clock.now
				let index = tree.index(atOffset: offset)
				let elapsed = clock.now - start
				checksum &+= index
				samples.append(microseconds(elapsed))
			}
			samples.sort()
			return (samples[samples.count / 2], samples[samples.count * 95 / 100])
		}
		// a warm-up pass pays the first-touch cost (cache, frequency ramp) and is discarded:
		// under the full parallel suite a cold first sample can carry one >5 µs blip that no
		// steady-state lookup ever pays.
		_ = measureBatch(2_000)
		// three measured batches; the median batch absorbs a single contention blip without
		// moving the 5 µs bound.
		var batchP50: [Double] = []
		var batchP95: [Double] = []
		for _ in 0..<3 {
			let batch = measureBatch(20_000)
			batchP50.append(batch.p50)
			batchP95.append(batch.p95)
		}
		#expect(checksum >= 0)
		let p50 = batchP50.sorted()[1]
		let p95 = batchP95.sorted()[1]
		print("Fenwick 1M-row lookup: p50 = \(format(p50)) µs, p95 = \(format(p95)) µs (median of 3 batches × 20,000 samples after a 2,000-lookup warm-up)")
		#expect(p50 < 5.0, "fenwick p50 is \(format(p50)) µs, over the 5 µs target")
		#expect(p95 < 5.0, "fenwick p95 is \(format(p95)) µs, over the 5 µs target")

		// the uniform tree must agree with the closed form at every boundary.
		for index in [0, 1, 17, 999_999] {
			#expect(tree.index(atOffset: index * Self.rowHeight) == index)
			#expect(tree.range(offset: index * Self.rowHeight, extent: Self.rowHeight) == index..<(index + 1))
		}
	}

	@Test("variable row sizes keep prefix sums and offset lookup exact")
	func fenwickVariableSizes() {
		var values: [Int] = []
		values.reserveCapacity(Self.rowCount)
		for index in 0..<Self.rowCount { values.append(index % 5 + 1) }
		var tree = FenwickTree(values: values)
		#expect(tree.total == values.reduce(0, +))
		var offset = 0
		while offset < tree.total {
			let index = tree.index(atOffset: offset)
			let prefix = tree.prefixSum(upTo: index)
			#expect(prefix <= offset)
			#expect(offset < prefix + tree.value(at: index))
			offset += 97_777
		}
		tree.setValue(10, at: 500_000)
		#expect(tree.value(at: 500_000) == 10)
		#expect(tree.prefixSum(upTo: 500_001) == tree.prefixSum(upTo: 500_000) + 10)
		tree.add(5, at: 500_000)
		#expect(tree.value(at: 500_000) == 15)
		#expect(tree.range(offset: 0, extent: 0).isEmpty)
	}

	// MARK: - viewport

	@Test("1D window caps the sizer at 15M px and keeps the rendered window bounded")
	func viewport1D() {
		let viewport = VirtualViewport(itemHeight: Self.rowHeight, overscan: 4)
		let top = viewport.window(offset: 0, extent: 480, count: Self.rowCount)
		#expect(top.scroll.scrollHeight == VirtualViewport.defaultPageHeight)
		#expect(top.scroll.contentHeight == Self.rowCount * Self.rowHeight)
		#expect(top.scroll.isPaged)
		#expect(top.scroll.scrollHeight < top.scroll.contentHeight)
		#expect(top.range.lowerBound == 0)
		#expect(top.range.count < 64, "a 480-px window rendered \(top.range.count) rows")
		#expect(top.layerTop == 0)

		let bottomOffset = top.scroll.scrollHeight - 480
		let bottom = viewport.window(offset: bottomOffset, extent: 480, count: Self.rowCount)
		#expect(bottom.range.upperBound == Self.rowCount)
		#expect(bottom.scroll.logicalOffset + bottom.scroll.logicalExtent >= Self.rowCount * Self.rowHeight - Self.rowHeight)
		// the layer's position is its content y (the scroll offset), not a
		// content-sized multiple: it is always inside the capped sizer.
		#expect(bottom.layerTop >= 0)
		#expect(bottom.layerTop <= bottom.scroll.scrollHeight)

		// monotonic: moving the scrollbar down never moves the first rendered
		// row up, and the window stays inside the content.
		var previous = -1
		for step in 0...32 {
			let offset = step * (top.scroll.scrollHeight - 480) / 32
			let window = viewport.window(offset: offset, extent: 480, count: Self.rowCount)
			#expect(window.range.lowerBound >= previous)
			#expect(window.range.lowerBound >= 0)
			#expect(window.range.upperBound <= Self.rowCount)
			previous = window.range.lowerBound
		}

		// a list shorter than the ceiling is exact: identity mapping, no paging.
		let small = VirtualViewport(itemHeight: 20, overscan: 2)
			.window(offset: 100, extent: 100, count: 10)
		#expect(!small.scroll.isPaged)
		#expect(small.scroll.scrollHeight == 200)
		#expect(small.scroll.logicalOffset == 100)
		#expect(small.range == 3..<10)
	}

	@Test("2D window returns both axes, with the horizontal axis unscaled when it fits")
	func viewport2D() {
		let viewport = VirtualViewport(itemHeight: 24, overscan: 1)
		let grid = viewport.gridWindow(
			offset: VirtualViewport.Point(x: 0, y: 24_000),
			extent: VirtualViewport.Size(width: 800, height: 600),
			itemSize: VirtualViewport.Size(width: 100, height: 24),
			columns: 100, rows: Self.rowCount
		)
		#expect(grid.columns.lowerBound == 0)
		#expect(grid.columns.upperBound == 9)
		#expect(grid.rows.lowerBound == 1599)
		#expect(grid.rows.count > 30 && grid.rows.count < 64)
		#expect(grid.vertical.isPaged)
		#expect(!grid.horizontal.isPaged)
		#expect(grid.vertical.contentHeight == Self.rowCount * 24)
		#expect(grid.horizontal.contentHeight == 10_000)
		#expect(grid.layerTop >= 0 && grid.layerTop <= grid.vertical.scrollHeight)
		#expect(grid.layerLeft == 0)
	}

	// MARK: - the view

	/// the geometry has no SwiftUI twin, so the window `VirtualViewport` cuts
	/// is what a `LazyVStack` is fed: this pins the pair, so a million-row
	/// source reaches the view as one window of rows and never as a million.
	@Test("a windowed render emits a window of rows, not a million")
	func virtualListWindow() {
		let viewport = VirtualViewport(itemHeight: Self.rowHeight, overscan: 4)
		let window = viewport.window(offset: 0, extent: 480, count: Self.rowCount)
		let list = LazyVStack {
			for index in window.range {
				Div { Text("row \(index)") }
			}
		}
		let html = list.markup.html
		#expect(window.range.count == 36, "the 480-px window covers \(window.range.count) rows, expected 36")
		#expect(html.contains("class=\"vstack\""))
		let rows = occurrences(of: ">row ", in: html)
		#expect(rows == 36, "the 480-px window rendered \(rows) rows, expected 36")
		#expect(html.contains(">row 35<"))
		#expect(!html.contains("row 999999"))
	}

	// MARK: - the arena differ

	private func row(_ id: String, _ text: String) -> ViewNode {
		Div { Text(text) }.id(id)
	}

	private func list(_ rows: [ViewNode]) -> ViewNode {
		Div { rows }.id("root")
	}

	@Test("identical trees diff to nothing")
	func diffIdentical() {
		let tree = list([row("a", "one"), row("b", "two")])
		let differ = ArenaDiffer()
		#expect(differ.diff(previous: tree, next: tree, root: "root").isEmpty)
	}

	@Test("a text change is one text op, never a re-render")
	func diffText() {
		let before = list([row("a", "one"), row("b", "two")])
		let after = list([row("a", "one"), row("b", "two!")])
		let ops = ArenaDiffer().diff(previous: before, next: after, root: "root")
		#expect(ops == [.text(id: "b", value: "two!")])
	}

	@Test("an attribute change is one setAttr, and a style change is one setStyle")
	func diffAttributes() {
		let before = Div { row("a", "one").title("old") }.id("root")
		let after = Div { row("a", "one").title("new") }.id("root")
		let ops = ArenaDiffer().diff(previous: before, next: after, root: "root")
		#expect(ops == [.setAttr(id: "a", name: "title", value: "new")])

		let styledBefore = Div { row("a", "one").dynamicStyle(.color, "red") }.id("root")
		let styledAfter = Div { row("a", "one").dynamicStyle(.color, "blue") }.id("root")
		let styleOps = ArenaDiffer().diff(previous: styledBefore, next: styledAfter, root: "root")
		#expect(styleOps == [.setStyle(id: "a", name: "color", value: "blue")])
	}

	@Test("an inserted row appends before its anchor; a removed row removes")
	func diffInsertAndRemove() {
		let before = list([row("a", "one"), row("b", "two")])
		let after = list([row("a", "one"), row("b", "two"), row("c", "three")])
		let inserted = ArenaDiffer().diff(previous: before, next: after, root: "root")
		#expect(inserted.count == 1)
		#expect(inserted[0].op == .append)
		#expect(inserted[0].id == "root")
		#expect(inserted[0].html.contains("id=\"c\""))
		#expect(inserted[0].before == nil)

		let removed = ArenaDiffer().diff(previous: after, next: before, root: "root")
		#expect(removed == [.remove(id: "c")])
	}

	@Test("a reorder is one reorder op with the new child order")
	func diffReorder() {
		let before = list([row("a", "one"), row("b", "two"), row("c", "three")])
		let after = list([row("c", "three"), row("a", "one"), row("b", "two")])
		let ops = ArenaDiffer().diff(previous: before, next: after, root: "root")
		#expect(ops == [.reorder(id: "root", order: ["c", "a", "b"])])
	}

	@Test("an unaddressable change morphs the nearest id-bearing ancestor")
	func diffUnaddressable() {
		let before = Div {
			Div { Text("one") }.data("webui-key", "k1")
		}.id("root")
		let after = Div {
			Div { Text("two") }.data("webui-key", "k1")
		}.id("root")
		let ops = ArenaDiffer().diff(previous: before, next: after, root: "root")
		#expect(ops.count == 1)
		#expect(ops[0].op == FragmentOp.morph)
		#expect(ops[0].id == "root")
		#expect(ops[0].html.contains("two"))
	}

	@Test("a structural diff records zero MarkupScan invocations")
	func diffNeverScansMarkup() {
		let before = list((0..<40).map { row("r\($0)", "row \($0)") })
		let after = list((0..<40).map { row("r\($0)", $0 == 17 ? "row seventeen" : "row \($0)") })
		let differ = ArenaDiffer()
		// positive control: a real byte scan inside the armed scope must move
		// the counter, or the zero below would be a dead measurement.
		MarkupScanProbe.reset()
		let scanned = MarkupScanProbe.$insideDiff.withValue(true) {
			RenderSnapshot.derived(fromMarkup: "<div id=\"\(RegionID(seed: "probe").rawValue)\">probe</div>")
		}
		#expect(scanned.digest.regions.count == 1)
		#expect(MarkupScanProbe.armedPasses > 0, "the MarkupScan probe is not wired to the scanner")
		// warm the outline path so the measured window is the diff itself.
		_ = differ.diff(previous: before, next: after, root: "root")
		MarkupScanProbe.reset()
		let ops = differ.diff(previous: before, next: after, root: "root")
		let passes = MarkupScanProbe.armedPasses
		print("MarkupScan passes during ArenaDiffer.diff = \(passes) (must be 0)")
		#expect(passes == 0, "a structural diff entered the byte scanner \(passes) time(s)")
		#expect(ops == [.text(id: "r17", value: "row seventeen")])
	}

	// MARK: - helpers

	private func occurrences(of needle: String, in haystack: String) -> Int {
		var count = 0
		var range = haystack.startIndex..<haystack.endIndex
		while let hit = haystack.range(of: needle, range: range) {
			count += 1
			range = hit.upperBound..<haystack.endIndex
		}
		return count
	}
}
