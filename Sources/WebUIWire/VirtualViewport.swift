// the virtualizer's viewport arithmetic.
//
// a browser caps a scroll container's css height (chromium stops around
// 16,777,216 px; 15,000,000 stays clear of every engine's ceiling). a million
// 28-px rows are 28,000,000 px, so the scrollbar cannot address the content
// directly. the shape here is the one virtualized lists use: the scroller's
// content is capped at the ceiling, and an inner layer is translated so the
// window the scrollbar names is the window on screen. the scrollbar stays
// continuous across the whole list — the mapping is a scale, not a page
// boundary a reader has to cross — and the layer's translation is always a
// small number (the overscan), never a multi-million-pixel offset that would
// cost layout precision.
//
// every value is an integer pixel count, so a lookup can never drift by a
// rounding error: `logicalOffset` is floor(top * content / scrollHeight), and
// the item range is derived from it, not accumulated per frame. the type is
// foundation-free and embedded-clean, beside `FenwickTree` on the wire leaf.

/// the 1d / 2d window arithmetic for a virtualized scroller.
///
/// `itemHeight` is the uniform row height the 1d helpers assume; a list with
/// variable rows derives its own range from ``FenwickTree`` and uses
/// ``PagedScroll/layerTop(windowStart:)`` for the transform. `overscan` is the
/// number of rows kept on each side of the visible window, so a fast scroll
/// reveals a rendered row before the next frame paints it.
public struct VirtualViewport: Sendable, Equatable {
	/// the css height ceiling a scroll container can address; 15,000,000 px
	/// leaves headroom under chromium's 16,777,216-px cap.
	public static let defaultPageHeight = 15_000_000

	/// the capped scroll geometry: what the scroller's own knobs mean, and
	/// where the content slice sits inside it.
	///
	/// `scrollHeight` is the height to give the sizer element (≤
	/// `pageHeight`); `logicalOffset` is the absolute content offset displayed
	/// at the viewport's top edge; `logicalExtent` is how many content pixels
	/// the viewport covers (the extent times the scale). a list shorter than
	/// the ceiling is exact: `scrollHeight == contentHeight`, the scale is one,
	/// and `logicalOffset == scrollTop`.
	public struct PagedScroll: Sendable, Equatable, Hashable {
		/// the scroll offset to assign, clamped to the scrollable travel.
		public let scrollTop: Int
		/// the sizer's css height — never above the browser ceiling.
		public let scrollHeight: Int
		/// the full logical height of the content.
		public let contentHeight: Int
		/// the absolute content offset at the viewport's top edge.
		public let logicalOffset: Int
		/// how many logical content pixels the viewport covers.
		public let logicalExtent: Int

		/// whether the content is taller than the scroller can address.
		public var isPaged: Bool { contentHeight > scrollHeight }

		/// the inner layer's `translateY`, given the first rendered row's
		/// logical offset (`windowStart`).
		///
		/// the layer holds the window's rows at `rowOffset - windowStart`, so
		/// translating it by `scrollTop - (logicalOffset - windowStart)` puts
		/// the row at `logicalOffset` at the viewport's top edge. the result is
		/// the scroll position inside the capped sizer (at most `scrollHeight`),
		/// while the row offsets inside the layer stay within one viewport —
		/// the split that keeps the browser from laying out at content-sized
		/// coordinates.
		public func layerTop(windowStart: Int) -> Int {
			scrollTop - (logicalOffset - windowStart)
		}
	}

	/// one 1d window: the rows to render and the transform that places them.
	public struct Window: Sendable, Equatable, Hashable {
		/// the rows to render, overscan included.
		public let range: Range<Int>
		/// the capped scroll geometry the window was derived from.
		public let scroll: PagedScroll
		/// the first rendered row's logical y offset, in px.
		public let windowStart: Int
		/// the inner layer's `translateY`, in px.
		public let layerTop: Int
	}

	/// a 2d offset in px.
	public struct Point: Sendable, Equatable, Hashable {
		public var x: Int
		public var y: Int

		public init(x: Int, y: Int) {
			self.x = x
			self.y = y
		}
	}

	/// a 2d extent in px.
	public struct Size: Sendable, Equatable, Hashable {
		public var width: Int
		public var height: Int

		public init(width: Int, height: Int) {
			self.width = width
			self.height = height
		}
	}

	/// one 2d window: the rows and columns to render, and both transforms.
	public struct GridWindow: Sendable, Equatable, Hashable {
		public let rows: Range<Int>
		public let columns: Range<Int>
		public let rowStart: Int
		public let columnStart: Int
		public let vertical: PagedScroll
		public let horizontal: PagedScroll
		public let layerTop: Int
		public let layerLeft: Int
	}

	/// the uniform row height in px.
	public let itemHeight: Int
	/// how many rows of overscan sit on each side of the visible window.
	public let overscan: Int
	/// the scroll container's css height ceiling.
	public let pageHeight: Int

	/// a viewport over uniform rows.
	public init(itemHeight: Int, overscan: Int = 4, pageHeight: Int = VirtualViewport.defaultPageHeight) {
		self.itemHeight = max(1, itemHeight)
		self.overscan = max(0, overscan)
		self.pageHeight = max(1, pageHeight)
	}

	/// the capped scroll geometry for `contentHeight`, given the scroller's
	/// current offset and the viewport's height in px.
	public func pagedScroll(offset: Int, extent: Int, contentHeight: Int) -> PagedScroll {
		let content = max(0, contentHeight)
		let view = max(0, extent)
		guard content > 0 else {
			return PagedScroll(
				scrollTop: 0, scrollHeight: 0, contentHeight: 0,
				logicalOffset: 0, logicalExtent: 0
			)
		}
		let scrollHeight = min(content, pageHeight)
		let travel = max(0, scrollHeight - view)
		let top = min(max(0, offset), travel)
		// content the scroller can address exactly: the mapping is the identity.
		if content <= scrollHeight {
			let logicalExtent = min(view, content)
			let logicalOffset = min(top, max(0, content - logicalExtent))
			return PagedScroll(
				scrollTop: top, scrollHeight: scrollHeight, contentHeight: content,
				logicalOffset: logicalOffset, logicalExtent: logicalExtent
			)
		}
		let logicalExtent = scaledExtent(view, content: content, scrollHeight: scrollHeight)
		let rawOffset = scaledOffset(top, content: content, scrollHeight: scrollHeight)
		let logicalOffset = min(rawOffset, max(0, content - logicalExtent))
		return PagedScroll(
			scrollTop: top, scrollHeight: scrollHeight, contentHeight: content,
			logicalOffset: logicalOffset, logicalExtent: logicalExtent
		)
	}

	/// the rows to render for `count` uniform rows at `offset`.
	public func window(offset: Int, extent: Int, count: Int) -> Window {
		let rows = max(0, count)
		let scroll = pagedScroll(offset: offset, extent: extent, contentHeight: multiplied(rows, itemHeight))
		let (range, start) = itemRange(
			logicalOffset: scroll.logicalOffset, logicalExtent: scroll.logicalExtent,
			item: itemHeight, count: rows
		)
		return Window(
			range: range, scroll: scroll, windowStart: start,
			layerTop: scroll.layerTop(windowStart: start)
		)
	}

	/// the visible rows (overscan included) for `count` uniform rows.
	public func visibleRange(offset: Int, extent: Int, count: Int) -> Range<Int> {
		window(offset: offset, extent: extent, count: count).range
	}

	/// the cell window for a `rows` × `columns` grid of uniform cells.
	public func gridWindow(
		offset: Point, extent: Size, itemSize: Size, columns: Int, rows: Int
	) -> GridWindow {
		let rowCount = max(0, rows)
		let columnCount = max(0, columns)
		let cellHeight = max(1, itemSize.height)
		let cellWidth = max(1, itemSize.width)
		let vertical = pagedScroll(
			offset: offset.y, extent: extent.height,
			contentHeight: multiplied(rowCount, cellHeight)
		)
		let horizontal = pagedScroll(
			offset: offset.x, extent: extent.width,
			contentHeight: multiplied(columnCount, cellWidth)
		)
		let (rowRange, rowStart) = itemRange(
			logicalOffset: vertical.logicalOffset, logicalExtent: vertical.logicalExtent,
			item: cellHeight, count: rowCount
		)
		let (columnRange, columnStart) = itemRange(
			logicalOffset: horizontal.logicalOffset, logicalExtent: horizontal.logicalExtent,
			item: cellWidth, count: columnCount
		)
		return GridWindow(
			rows: rowRange, columns: columnRange,
			rowStart: rowStart, columnStart: columnStart,
			vertical: vertical, horizontal: horizontal,
			layerTop: vertical.layerTop(windowStart: rowStart),
			layerLeft: horizontal.layerTop(windowStart: columnStart)
		)
	}

	// MARK: - arithmetic

	/// the item range and its first item's logical offset.
	///
	/// the first row is the one containing `logicalOffset`; the last is the one
	/// containing the viewport's final pixel. both ends then grow by `overscan`
	/// and clamp, so the range is always inside `0..<count`.
	private func itemRange(
		logicalOffset: Int, logicalExtent: Int, item: Int, count: Int
	) -> (Range<Int>, Int) {
		guard count > 0, item > 0 else { return (0..<0, 0) }
		let firstVisible = min(count - 1, max(0, logicalOffset / item))
		let lastVisible = logicalExtent <= 0
			? firstVisible
			: min(count - 1, max(firstVisible, (logicalOffset + logicalExtent - 1) / item))
		let lower = max(0, firstVisible - overscan)
		let upper = min(count, max(lower, lastVisible + 1 + overscan))
		return (lower..<upper, lower * item)
	}

	/// `offset * content / scrollHeight`, without overflowing on a huge list.
	private func scaledOffset(_ offset: Int, content: Int, scrollHeight: Int) -> Int {
		guard scrollHeight > 0, offset > 0 else { return 0 }
		let quotient = content / scrollHeight
		let remainder = content % scrollHeight
		let (base, overflow) = offset.multipliedReportingOverflow(by: quotient)
		if overflow { return content }
		let extra = offset * remainder / scrollHeight
		return min(content, base + extra)
	}

	/// `ceil(extent * content / scrollHeight)` — how many logical pixels the
	/// viewport covers once the content is scaled into the capped height.
	private func scaledExtent(_ extent: Int, content: Int, scrollHeight: Int) -> Int {
		guard scrollHeight > 0, extent > 0 else { return 0 }
		let quotient = content / scrollHeight
		let remainder = content % scrollHeight
		let (base, overflow) = extent.multipliedReportingOverflow(by: quotient)
		if overflow { return content }
		let extra = (extent * remainder + scrollHeight - 1) / scrollHeight
		return min(content, base + extra)
	}

	/// `a * b` clamped to `Int.max` rather than trapping on overflow.
	private func multiplied(_ a: Int, _ b: Int) -> Int {
		guard a > 0, b > 0 else { return 0 }
		let (result, overflow) = a.multipliedReportingOverflow(by: b)
		return overflow ? Int.max : result
	}
}
