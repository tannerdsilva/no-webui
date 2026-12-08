// the sparse cell matrix (d14).
//
// a million rows by a hundred columns is 100,000,000 addresses, and a
// spreadsheet that allocated them would be a hundred-megabyte document before
// the user typed anything. the store is therefore a two-level sparse matrix:
//
//     row chunk   64 rows     (1,000,000 rows → 15,625 row chunks)
//     col chunk   16 columns  (100 columns  →      7 col chunks)
//     chunk       64×16 = 1,024 cell slots
//
// a chunk exists only once a cell in it is written, and inside a chunk only
// the populated slots are stored — a sorted `[Entry]`, not a dense 1,024-slot
// array. that second level is what makes a column of ten thousand values cost
// ten thousand entries rather than ten thousand *chunks* of 1,024 slots each
// (the shape a dense-block store degrades to when a user fills a long column).
//
// the address space is bounded by `rows`/`columns` and never by allocation:
// `init(rows: 1_000_000, columns: 100)` allocates nothing at all.

// MARK: - SparseCellStore

/// a 64×16-chunked sparse matrix of cells.
public struct SparseCellStore: Sendable {

	/// the rows in one chunk.
	public static let chunkRows = 64
	/// the columns in one chunk.
	public static let chunkColumns = 16
	/// the cell slots in a fully populated chunk.
	public static let cellsPerChunk = chunkRows * chunkColumns

	/// one stored cell: its value plus the formula source that produced it.
	///
	/// the source lives beside the value so the formula bar can show what was
	/// typed rather than what was computed — the graph holds the parsed AST,
	/// not the spelling.
	public struct Cell: Sendable, Hashable {
		/// the current value.
		public var value: CellValue
		/// the formula source without the leading `=`, or `nil` for a literal.
		public var formula: String?

		public init(value: CellValue = .empty, formula: String? = nil) {
			self.value = value
			self.formula = formula
		}
	}

	/// one populated address inside a chunk.
	private struct Entry: Sendable {
		/// `localRow * 16 + localColumn`, 0..<1,024.
		var local: UInt16
		/// the stored cell.
		var cell: Cell
	}

	/// one materialised 64×16 block, sparse inside.
	private struct Chunk: Sendable {
		/// entries sorted by ``Entry/local``.
		var entries: [Entry]
	}

	/// one cell a range query found.
	public struct PopulatedCell: Sendable, Hashable {
		/// the cell's row.
		public let row: Int
		/// the cell's column.
		public let column: Int
		/// the stored cell.
		public let cell: Cell

		public init(row: Int, column: Int, cell: Cell) {
			self.row = row
			self.column = column
			self.cell = cell
		}
	}

	/// the addressable rows.
	public let rows: Int
	/// the addressable columns.
	public let columns: Int
	/// the materialised chunks, keyed by `(rowChunk << 32) | colChunk`.
	private var chunks: [UInt64: Chunk]
	/// a monotonic counter bumped by every mutation.
	///
	/// the accessibility mirror reads it as a cheap "did any text change"
	/// signature, so a repaint that only updates counters (a cascade post, a
	/// stats refresh) does not rebuild the mirror's DOM.
	public private(set) var revision: UInt64 = 0

	/// a store with `rows` × `columns` addressable cells and no allocation.
	public init(rows: Int, columns: Int) {
		self.rows = max(0, rows)
		self.columns = max(0, columns)
		self.chunks = [:]
	}

	/// whether no cell has ever been written.
	public var isEmpty: Bool { chunks.isEmpty }

	/// how many chunks are materialised. the ceiling is
	/// `ceil(rows / 64) * ceil(columns / 16)`; a good store touches a tiny
	/// fraction of it.
	public var chunkCount: Int { chunks.count }

	/// how many cells hold an entry (an explicitly empty cell is removed, so
	/// this is the count of non-empty spellings).
	public var populatedCellCount: Int {
		var total = 0
		for chunk in chunks.values { total += chunk.entries.count }
		return total
	}

	/// the bytes the store's arrays account for, as an estimate.
	///
	/// this is the number the d14 report quotes for "memory at 1M × 100": the
	/// entry arrays (`MemoryLayout<Entry>.stride` × capacity) plus the chunk
	/// dictionary's buckets, approximated at 24 bytes per materialised chunk.
	/// it deliberately excludes the formula graph, which owns its own ASTs.
	public var accountedBytes: Int {
		var total = chunks.count * 24
		for chunk in chunks.values {
			total += MemoryLayout<Chunk>.stride
			total += chunk.entries.capacity * MemoryLayout<Entry>.stride
		}
		return total
	}

	// MARK: - reads

	/// the stored cell at `row`/`column`, or `nil` when the address is out of
	/// bounds or never written.
	public func cell(row: Int, column: Int) -> Cell? {
		guard let (key, local) = Self.slot(row: row, column: column, rows: rows, columns: columns) else {
			return nil
		}
		guard let chunk = chunks[key] else { return nil }
		guard let index = Self.index(of: local, in: chunk.entries) else { return nil }
		return chunk.entries[index].cell
	}

	/// the value at `row`/`column`; an unwritten cell is `.empty`.
	public func value(row: Int, column: Int) -> CellValue {
		cell(row: row, column: column)?.value ?? .empty
	}

	/// whether the address has a stored entry.
	public func hasCell(row: Int, column: Int) -> Bool {
		cell(row: row, column: column) != nil
	}

	// MARK: - writes

	/// write `cell` at `row`/`column`.
	///
	/// a `nil` cell, or a cell whose value is `.empty` with no formula, removes
	/// the entry and drops the chunk when it becomes empty. out-of-bounds
	/// writes are refused (`false`) rather than trapping: a paste that runs off
	/// the sheet is a clipped paste, not a crash.
	@discardableResult
	public mutating func set(_ cell: Cell?, row: Int, column: Int) -> Bool {
		revision &+= 1
		guard let (key, local) = Self.slot(row: row, column: column, rows: rows, columns: columns) else {
			return false
		}
		let removing = cell == nil || (cell?.value == .empty && cell?.formula == nil)
		var chunk = chunks[key] ?? Chunk(entries: [])
		let existing = Self.index(of: local, in: chunk.entries)
		if removing {
			guard let existing else { return true }
			chunk.entries.remove(at: existing)
			if chunk.entries.isEmpty { chunks.removeValue(forKey: key) } else { chunks[key] = chunk }
			return true
		}
		let entry = Entry(local: local, cell: cell!)
		if let existing {
			chunk.entries[existing] = entry
		} else {
			let position = Self.insertionPoint(of: local, in: chunk.entries)
			chunk.entries.insert(entry, at: position)
		}
		chunks[key] = chunk
		return true
	}

	/// write a value, keeping any formula source already stored.
	@discardableResult
	public mutating func setValue(_ value: CellValue, row: Int, column: Int) -> Bool {
		revision &+= 1
		let formula = cell(row: row, column: column)?.formula
		return set(Cell(value: value, formula: formula), row: row, column: column)
	}

	/// write a contiguous run of numbers down one column.
	///
	/// the worker delivers a cascade as a run, not as ten thousand individual
	/// edits: the chunks are reserved once and filled in row order, so the
	/// delivery cost is a memcpy-shaped pass rather than ten thousand
	/// dictionary lookups with a growing array each. returns the number of
	/// cells written.
	@discardableResult
	public mutating func setNumberRun(_ values: [Double], column: Int, startRow: Int) -> Int {
		revision &+= 1
		guard column >= 0, column < columns, !values.isEmpty else { return 0 }
		let firstRow = max(0, startRow)
		let lastRow = min(rows, startRow + values.count)
		guard firstRow < lastRow else { return 0 }
		var row = firstRow
		while row < lastRow {
			let rowChunk = row / Self.chunkRows
			let chunkEnd = min(lastRow, (rowChunk + 1) * Self.chunkRows)
			let key = Self.key(rowChunk: rowChunk, columnChunk: column / Self.chunkColumns)
			let localColumn = column % Self.chunkColumns
			var chunk = chunks[key] ?? Chunk(entries: [])
			chunk.entries.reserveCapacity(chunk.entries.count + (chunkEnd - row))
			for current in row..<chunkEnd {
				let local = UInt16((current % Self.chunkRows) * Self.chunkColumns + localColumn)
				let entry = Entry(local: local, cell: Cell(value: .number(values[current - startRow]), formula: nil))
				let position = Self.insertionPoint(of: local, in: chunk.entries)
				if position == chunk.entries.count {
					chunk.entries.append(entry)
				} else if chunk.entries[position].local == local {
					chunk.entries[position] = entry
				} else {
					chunk.entries.insert(entry, at: position)
				}
			}
			chunks[key] = chunk
			row = chunkEnd
		}
		return lastRow - firstRow
	}

	/// drop every cell in the store, keeping its address space.
	public mutating func removeAll() {
		revision &+= 1
		chunks.removeAll(keepingCapacity: false)
	}

	// MARK: - range queries

	/// every populated cell inside the half-open row and column ranges, in
	/// row-major order.
	///
	/// the chunk index narrows the walk to the blocks the window actually
	/// covers, so a viewport-sized query touches a handful of blocks regardless
	/// of how large the document is.
	public func populatedCells(rows rowRange: Range<Int>, columns columnRange: Range<Int>) -> [PopulatedCell] {
		let rowLow = max(0, min(rows, rowRange.lowerBound))
		let rowHigh = max(0, min(rows, rowRange.upperBound))
		let columnLow = max(0, min(columns, columnRange.lowerBound))
		let columnHigh = max(0, min(columns, columnRange.upperBound))
		guard rowLow < rowHigh, columnLow < columnHigh else { return [] }

		var result: [PopulatedCell] = []
		let firstRowChunk = rowLow / Self.chunkRows
		let lastRowChunk = (rowHigh - 1) / Self.chunkRows
		let firstColumnChunk = columnLow / Self.chunkColumns
		let lastColumnChunk = (columnHigh - 1) / Self.chunkColumns
		for rowChunk in firstRowChunk...lastRowChunk {
			for columnChunk in firstColumnChunk...lastColumnChunk {
				let key = Self.key(rowChunk: rowChunk, columnChunk: columnChunk)
				guard let chunk = chunks[key] else { continue }
				for entry in chunk.entries {
					let localRow = Int(entry.local) / Self.chunkColumns
					let localColumn = Int(entry.local) % Self.chunkColumns
					let row = rowChunk * Self.chunkRows + localRow
					let column = columnChunk * Self.chunkColumns + localColumn
					guard row >= rowLow, row < rowHigh, column >= columnLow, column < columnHigh else { continue }
					result.append(PopulatedCell(row: row, column: column, cell: entry.cell))
				}
			}
		}
		result.sort { $0.row == $1.row ? $0.column < $1.column : $0.row < $1.row }
		return result
	}

	// MARK: - the chunk arithmetic

	/// the chunk key and local slot for an address, or `nil` when it is out of
	/// bounds.
	private static func slot(row: Int, column: Int, rows: Int, columns: Int) -> (UInt64, UInt16)? {
		guard row >= 0, row < rows, column >= 0, column < columns else { return nil }
		let rowChunk = row / chunkRows
		let columnChunk = column / chunkColumns
		let localRow = row % chunkRows
		let localColumn = column % chunkColumns
		return (key(rowChunk: rowChunk, columnChunk: columnChunk), UInt16(localRow * chunkColumns + localColumn))
	}

	private static func key(rowChunk: Int, columnChunk: Int) -> UInt64 {
		(UInt64(truncatingIfNeeded: rowChunk) << 32) | UInt64(truncatingIfNeeded: columnChunk)
	}

	/// the index of `local` in a sorted entry array, or `nil`.
	private static func index(of local: UInt16, in entries: [Entry]) -> Int? {
		var low = 0
		var high = entries.count - 1
		while low <= high {
			let middle = (low + high) / 2
			let candidate = entries[middle].local
			if candidate == local { return middle }
			if candidate < local { low = middle + 1 } else { high = middle - 1 }
		}
		return nil
	}

	/// the first index whose entry sorts after `local`.
	private static func insertionPoint(of local: UInt16, in entries: [Entry]) -> Int {
		var low = 0
		var high = entries.count
		while low < high {
			let middle = (low + high) / 2
			if entries[middle].local < local { low = middle + 1 } else { high = middle }
		}
		return low
	}
}
