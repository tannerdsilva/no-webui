// the sheet model: geometry, scroll, selection and the resolved frame (d14).
//
// the model is the "declared" half of the journal's phase-4 split: a
// ``FormulaEngine`` (store + dirty dag), the scroll position and the
// selection. ``resolvedFrame(width:height:)`` is the "resolved" half: the
// visible window only, with every x/y already computed, so the renderer is a
// pure function from a frame to a display list and a test can assert the
// window without a canvas.
//
// a million rows never becomes a million rects: the scroll position is a
// pixel offset, the first visible row is one division, and the frame contains
// exactly the rows and columns whose rect intersects the viewport.

import WebUICanvas
import WebUIWire

// MARK: - GridGeometry

/// the sheet's metric constants and per-column overrides.
public struct GridGeometry: Sendable {

	/// the addressable rows.
	public var rows: Int
	/// the addressable columns.
	public var columns: Int
	/// the height of every data row.
	public var rowHeight: Float
	/// the width of a column with no override.
	public var defaultColumnWidth: Float
	/// the width of the row-number gutter.
	public var gutterWidth: Float
	/// the height of the column-letter header.
	public var headerHeight: Float
	/// how many data rows stay pinned above the scrolling region.
	public var frozenRows: Int
	/// how many data columns stay pinned left of the scrolling region.
	public var frozenColumns: Int
	/// per-column width overrides.
	public var columnWidths: [Int: Float]
	/// the font size cell text is drawn at.
	public var fontSize: Float

	public init(
		rows: Int,
		columns: Int,
		rowHeight: Float = 24,
		defaultColumnWidth: Float = 96,
		gutterWidth: Float = 64,
		headerHeight: Float = 30,
		frozenRows: Int = 1,
		frozenColumns: Int = 1,
		columnWidths: [Int: Float] = [:],
		fontSize: Float = 12
	) {
		self.rows = max(0, rows)
		self.columns = max(0, columns)
		self.rowHeight = rowHeight
		self.defaultColumnWidth = defaultColumnWidth
		self.gutterWidth = gutterWidth
		self.headerHeight = headerHeight
		self.frozenRows = max(0, min(frozenRows, self.rows))
		self.frozenColumns = max(0, min(frozenColumns, self.columns))
		self.columnWidths = columnWidths
		self.fontSize = fontSize
	}

	/// the width of `column`.
	public func width(ofColumn column: Int) -> Float {
		columnWidths[column] ?? defaultColumnWidth
	}

	/// the x offset of `column` relative to the first data column (0 at A).
	public func xOffset(ofColumn column: Int) -> Float {
		var x: Float = 0
		for index in 0..<max(0, column) { x += width(ofColumn: index) }
		return x
	}

	/// the total width of every data column.
	public var contentWidth: Float {
		var total: Float = 0
		for column in 0..<columns { total += width(ofColumn: column) }
		return total
	}

	/// the total height of every data row.
	public var contentHeight: Float { Float(rows) * rowHeight }

	/// the height of the pinned data rows.
	public var frozenHeight: Float { Float(frozenRows) * rowHeight }

	/// the width of the pinned data columns.
	public var frozenWidth: Float { xOffset(ofColumn: frozenColumns) }
}

// MARK: - GridSelection

/// the active cell and the corner the selection was dragged to.
public struct GridSelection: Sendable, Hashable {
	/// where the selection began (the active cell).
	public var anchor: CellAddress
	/// where the selection ends.
	public var focus: CellAddress

	public init(anchor: CellAddress = CellAddress(row: 0, column: 0), focus: CellAddress? = nil) {
		self.anchor = anchor
		self.focus = focus ?? anchor
	}

	/// the selected block, normalised.
	public var range: CellRange { CellRange(start: anchor, end: focus) }

	/// make `address` both ends of the selection.
	public mutating func select(_ address: CellAddress) {
		anchor = address
		focus = address
	}

	/// extend the selection to `address`.
	public mutating func extend(to address: CellAddress) {
		focus = address
	}
}

// MARK: - GridScroll

/// the scroll position in pixels, per axis, over the *scrollable* region.
public struct GridScroll: Sendable, Hashable {
	/// pixels scrolled vertically (0 shows the first scrollable row).
	public var rowPixels: Double
	/// pixels scrolled horizontally.
	public var columnPixels: Double

	public init(rowPixels: Double = 0, columnPixels: Double = 0) {
		self.rowPixels = max(0, rowPixels)
		self.columnPixels = max(0, columnPixels)
	}
}

// MARK: - ResolvedGridFrame

/// the visible window, every coordinate resolved.
public struct ResolvedGridFrame: Sendable {

	/// one data row in the window.
	public struct Row: Sendable, Hashable {
		/// the row's zero-based index.
		public let index: Int
		/// the row's top edge in css pixels.
		public let y: Float
		/// the row's height.
		public let height: Float
		/// whether the row is pinned above the scrolling region.
		public let frozen: Bool
		public init(index: Int, y: Float, height: Float, frozen: Bool) {
			self.index = index
			self.y = y
			self.height = height
			self.frozen = frozen
		}
	}

	/// one data column in the window.
	public struct Column: Sendable, Hashable {
		/// the column's zero-based index.
		public let index: Int
		/// the column's left edge in css pixels.
		public let x: Float
		/// the column's width.
		public let width: Float
		/// whether the column is pinned left of the scrolling region.
		public let frozen: Bool
		public init(index: Int, x: Float, width: Float, frozen: Bool) {
			self.index = index
			self.x = x
			self.width = width
			self.frozen = frozen
		}
	}

	/// one non-empty cell in the window.
	public struct Cell: Sendable, Hashable {
		/// the cell's row.
		public let row: Int
		/// the cell's column.
		public let column: Int
		/// the text the renderer draws.
		public let text: String
		/// how the text anchors to ``rect``.
		public let alignment: CanvasTextAlignment
		/// the cell's rect.
		public let rect: RectF
		/// whether the cell carries an error.
		public let isError: Bool
		public init(row: Int, column: Int, text: String, alignment: CanvasTextAlignment, rect: RectF, isError: Bool) {
			self.row = row
			self.column = column
			self.text = text
			self.alignment = alignment
			self.rect = rect
			self.isError = isError
		}
	}

	/// the viewport the frame was resolved for.
	public let viewport: SizeF
	/// the row-number gutter's width.
	public let gutterWidth: Float
	/// the column-letter header's height.
	public let headerHeight: Float
	/// the visible rows, frozen first.
	public let rows: [Row]
	/// the visible columns, frozen first.
	public let columns: [Column]
	/// the visible non-empty cells.
	public let cells: [Cell]
	/// the selected block, when any part of it is visible.
	public let selectionRect: RectF?
	/// how many data rows are pinned.
	public let frozenRowCount: Int
	/// how many data columns are pinned.
	public let frozenColumnCount: Int
	/// the first scrolling row in the window.
	public let firstScrollRow: Int
	/// the first scrolling column in the window.
	public let firstScrollColumn: Int
	/// the addressable row count.
	public let contentRows: Int
	/// the addressable column count.
	public let contentColumns: Int
	/// the font size cell text is drawn at.
	public let fontSize: Float

	/// whether any part of the sheet is scrolled.
	public var isScrolled: Bool { firstScrollRow > frozenRowCount || firstScrollColumn > frozenColumnCount }
}

// MARK: - SheetModel

/// a sheet: its grid engine, its scroll and its selection.
public struct SheetModel: Sendable {

	/// the sheet's metrics.
	public var geometry: GridGeometry
	/// the store and the dirty formula dag.
	public var engine: FormulaEngine
	/// the active selection.
	public var selection: GridSelection
	/// the scroll position.
	public var scroll: GridScroll

	/// a sheet of `rows` × `columns` with no cells.
	public init(rows: Int, columns: Int, geometry: GridGeometry? = nil) {
		let geometry = geometry ?? GridGeometry(rows: rows, columns: columns)
		self.geometry = geometry
		self.engine = FormulaEngine(rows: rows, columns: columns)
		self.selection = GridSelection()
		self.scroll = GridScroll()
	}

	// MARK: - scroll

	/// scroll by `pixels` vertically and horizontally, clamped to the content.
	public mutating func scrollBy(rowPixels: Double, columnPixels: Double) {
		setScroll(rowPixels: scroll.rowPixels + rowPixels, columnPixels: scroll.columnPixels + columnPixels)
	}

	/// set the scroll position, clamped so the last row/column can reach the
	/// top/left edge but no further.
	public mutating func setScroll(rowPixels: Double, columnPixels: Double) {
		let verticalLimit = max(0, Double(geometry.contentHeight - geometry.frozenHeight - geometry.rowHeight))
		let horizontalLimit = max(0, Double(geometry.contentWidth - geometry.frozenWidth - geometry.defaultColumnWidth))
		scroll.rowPixels = min(max(0, rowPixels), verticalLimit)
		scroll.columnPixels = min(max(0, columnPixels), horizontalLimit)
	}

	/// jump so `row` is the first scrollable row, and optionally `column` the
	/// first scrollable column.
	public mutating func scrollTo(row: Int, column: Int? = nil) {
		let targetRow = max(0, row - geometry.frozenRows)
		let rowPixels = Double(targetRow) * Double(geometry.rowHeight)
		var columnPixels = scroll.columnPixels
		if let column {
			let targetColumn = max(0, column - geometry.frozenColumns)
			columnPixels = Double(geometry.xOffset(ofColumn: targetColumn))
		}
		setScroll(rowPixels: rowPixels, columnPixels: columnPixels)
	}

	// MARK: - selection

	/// the value of the active cell.
	public var activeValue: CellValue {
		engine.value(at: selection.anchor)
	}

	/// the source of the active cell's formula, or `nil`.
	public var activeFormula: String? {
		engine.formulaSource(at: selection.anchor)
	}

	// MARK: - resolution

	/// resolve the visible window for a `width` × `height` css-pixel viewport.
	public func resolve(width: Float, height: Float) -> ResolvedGridFrame {
		let viewport = SizeF(width: max(0, width), height: max(0, height))
		let dataLeft = geometry.gutterWidth
		let dataTop = geometry.headerHeight

		var rows: [ResolvedGridFrame.Row] = []
		var columns: [ResolvedGridFrame.Column] = []

		// frozen rows sit at the top of the data area, unscrolled
		for index in 0..<geometry.frozenRows {
			rows.append(.init(index: index, y: dataTop + Float(index) * geometry.rowHeight,
				height: geometry.rowHeight, frozen: true))
		}
		let scrollingTop = dataTop + geometry.frozenHeight
		let rowOffset = Float(scroll.rowPixels)
		let firstRow = geometry.frozenRows + max(0, Int(rowOffset / max(geometry.rowHeight, 1)))
		let leadingRowPixels = rowOffset - Float(firstRow - geometry.frozenRows) * geometry.rowHeight
		var rowIndex = firstRow
		var rowY = scrollingTop - leadingRowPixels
		while rowIndex < geometry.rows, rowY < viewport.height {
			rows.append(.init(index: rowIndex, y: rowY, height: geometry.rowHeight, frozen: false))
			rowY += geometry.rowHeight
			rowIndex += 1
		}

		// frozen columns sit at the left of the data area, unscrolled
		for index in 0..<geometry.frozenColumns {
			columns.append(.init(index: index, x: dataLeft + geometry.xOffset(ofColumn: index),
				width: geometry.width(ofColumn: index), frozen: true))
		}
		let scrollingLeft = dataLeft + geometry.frozenWidth
		let columnOffset = Float(scroll.columnPixels)
		var columnIndex = geometry.frozenColumns
		var skippedPixels: Float = 0
		while columnIndex < geometry.columns, skippedPixels + geometry.width(ofColumn: columnIndex) <= columnOffset {
			skippedPixels += geometry.width(ofColumn: columnIndex)
			columnIndex += 1
		}
		let firstColumn = max(geometry.frozenColumns, columnIndex)
		let leadingColumnPixels = columnOffset - skippedPixels
		var columnX = scrollingLeft - leadingColumnPixels
		columnIndex = firstColumn
		while columnIndex < geometry.columns, columnX < viewport.width {
			let width = geometry.width(ofColumn: columnIndex)
			columns.append(.init(index: columnIndex, x: columnX, width: width, frozen: false))
			columnX += width
			columnIndex += 1
		}

		// non-empty cells in the window
		var cells: [ResolvedGridFrame.Cell] = []
		let rowLookup = Dictionary(uniqueKeysWithValues: rows.map { ($0.index, $0) })
		let columnLookup = Dictionary(uniqueKeysWithValues: columns.map { ($0.index, $0) })
		let rowRange = rows.map { $0.index }
		let columnRange = columns.map { $0.index }
		if let firstRowIndex = rowRange.first, let lastRowIndex = rowRange.last,
		   let firstColumnIndex = columnRange.first, let lastColumnIndex = columnRange.last {
			let populated = engine.store.populatedCells(
				rows: firstRowIndex..<(lastRowIndex + 1),
				columns: firstColumnIndex..<(lastColumnIndex + 1)
			)
			for entry in populated {
				guard let row = rowLookup[entry.row], let column = columnLookup[entry.column] else { continue }
				let text = entry.cell.value.displayText
				guard !text.isEmpty else { continue }
				let rect = RectF(x: column.x, y: row.y, width: column.width, height: row.height)
				cells.append(.init(
					row: entry.row, column: entry.column, text: text,
					alignment: entry.cell.value.isNumeric ? .right : .left,
					rect: rect,
					isError: entry.cell.value.errorValue != nil
				))
			}
		}

		return ResolvedGridFrame(
			viewport: viewport,
			gutterWidth: geometry.gutterWidth,
			headerHeight: geometry.headerHeight,
			rows: rows,
			columns: columns,
			cells: cells,
			selectionRect: selectionRect(rows: rowLookup, columns: columnLookup, viewport: viewport),
			frozenRowCount: geometry.frozenRows,
			frozenColumnCount: geometry.frozenColumns,
			firstScrollRow: firstRow,
			firstScrollColumn: firstColumn,
			contentRows: geometry.rows,
			contentColumns: geometry.columns,
			fontSize: geometry.fontSize
		)
	}

	/// the selection's visible rect, clipped to the data viewport.
	private func selectionRect(
		rows: [Int: ResolvedGridFrame.Row],
		columns: [Int: ResolvedGridFrame.Column],
		viewport: SizeF
	) -> RectF? {
		let range = selection.range
		var minX: Float?
		var maxX: Float?
		var minY: Float?
		var maxY: Float?
		for (index, column) in columns where index >= range.start.column && index <= range.end.column {
			minX = minX.map { Swift.min($0, column.x) } ?? column.x
			maxX = maxX.map { Swift.max($0, column.x + column.width) } ?? column.x + column.width
		}
		for (index, row) in rows where index >= range.start.row && index <= range.end.row {
			minY = minY.map { Swift.min($0, row.y) } ?? row.y
			maxY = maxY.map { Swift.max($0, row.y + row.height) } ?? row.y + row.height
		}
		guard let minX, let maxX, let minY, let maxY else { return nil }
		let clipped = RectF(x: max(minX, geometry.gutterWidth), y: max(minY, geometry.headerHeight),
			width: max(0, min(maxX, viewport.width) - max(minX, geometry.gutterWidth)),
			height: max(0, min(maxY, viewport.height) - max(minY, geometry.headerHeight)))
		return clipped.isEmpty ? nil : clipped
	}
}
