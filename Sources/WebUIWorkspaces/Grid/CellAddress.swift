// the grid's cell vocabulary (d14).
//
// a spreadsheet address is a (row, column) pair, both zero-based, and the a1
// spelling is derived from it rather than stored. the reference type keeps the
// two `$` absoluteness bits a formula carries; the address is what every map,
// store and renderer keys on. keeping the two apart is why a formula copied
// down a column can rewrite its relative half without touching the value.

// MARK: - CellAddress

/// one cell's zero-based position in the sheet.
///
/// the address is the identity a store, a formula graph and a selection all
/// share. it never carries allocuteness: that belongs to ``CellReference``,
/// which is a *spelling* concern, not an identity one.
public struct CellAddress: Sendable, Hashable, Comparable {
	/// the zero-based row.
	public var row: Int
	/// the zero-based column.
	public var column: Int

	public init(row: Int, column: Int) {
		self.row = row
		self.column = column
	}

	/// the `A1` spelling, without `$` markers.
	public var a1: String {
		CellAddress.columnLabel(column) + String(row + 1)
	}

	/// row-major order: a row comparison first, then the column.
	public static func < (lhs: CellAddress, rhs: CellAddress) -> Bool {
		lhs.row == rhs.row ? lhs.column < rhs.column : lhs.row < rhs.row
	}

	/// parse an `A1`-style address; `nil` for anything else.
	///
	/// this is the lenient door: it accepts `$A$1` too, because a store key
	/// read out of a formula never cares whether the author pinned it.
	public init?(a1 text: String) {
		guard let reference = CellReference(a1: text) else { return nil }
		self = reference.address
	}

	/// the column label for a zero-based index: 0 → `A`, 25 → `Z`, 26 → `AA`.
	///
	/// bijective base-26, which is the one detail a spreadsheet letter column
	/// gets wrong when it is written as plain base-26 (`Z` + 1 must be `AA`,
	/// not `BA`).
	public static func columnLabel(_ column: Int) -> String {
		guard column >= 0 else { return "" }
		var value = column
		var scalars: [Unicode.Scalar] = []
		while true {
			let remainder = value % 26
			scalars.append(Unicode.Scalar(UInt8(65 + remainder)))
			if value < 26 { break }
			value = value / 26 - 1
		}
		var text = ""
		text.unicodeScalars.append(contentsOf: scalars.reversed())
		return text
	}

	/// the zero-based index for a column label; `nil` when the label is not
	/// one or more ascii letters.
	public static func columnIndex(_ label: String) -> Int? {
		guard !label.isEmpty else { return nil }
		var value = 0
		for scalar in label.unicodeScalars {
			let isUpper = scalar.value >= 65 && scalar.value <= 90
			let isLower = scalar.value >= 97 && scalar.value <= 122
			guard isUpper || isLower else { return nil }
			let upper = scalar.value >= 97 ? scalar.value - 32 : scalar.value
			value = value * 26 + Int(upper - 64)
			if value > 1 << 22 { return nil }
		}
		return value - 1
	}
}

// MARK: - CellReference

/// a formula's spelling of a cell: its address plus the two `$` pins.
public struct CellReference: Sendable, Hashable {
	/// the cell the reference names.
	public var address: CellAddress
	/// whether the column is pinned (`$A1`).
	public var columnAbsolute: Bool
	/// whether the row is pinned (`A$1`).
	public var rowAbsolute: Bool

	public init(address: CellAddress, columnAbsolute: Bool = false, rowAbsolute: Bool = false) {
		self.address = address
		self.columnAbsolute = columnAbsolute
		self.rowAbsolute = rowAbsolute
	}

	/// parse `A1`, `$A1`, `A$1` or `$A$1`; `nil` for anything else.
	public init?(a1 text: String) {
		var index = text.startIndex
		var columnAbsolute = false
		var rowAbsolute = false
		if index < text.endIndex, text[index] == "$" {
			columnAbsolute = true
			index = text.index(after: index)
		}
		let columnStart = index
		while index < text.endIndex, text[index].isLetter { index = text.index(after: index) }
		guard index > columnStart else { return nil }
		let column = CellAddress.columnIndex(String(text[columnStart..<index]))
		guard let column else { return nil }
		if index < text.endIndex, text[index] == "$" {
			rowAbsolute = true
			index = text.index(after: index)
		}
		let rowStart = index
		while index < text.endIndex, text[index].isNumber { index = text.index(after: index) }
		guard index > rowStart, index == text.endIndex else { return nil }
		guard let rowNumber = Int(text[rowStart..<index]), rowNumber >= 1 else { return nil }
		self.init(address: CellAddress(row: rowNumber - 1, column: column),
			columnAbsolute: columnAbsolute, rowAbsolute: rowAbsolute)
	}

	/// the `$`-pinned spelling the formula author wrote, canonicalised.
	public var a1: String {
		(columnAbsolute ? "$" : "") + CellAddress.columnLabel(address.column) + (rowAbsolute ? "$" : "") + String(address.row + 1)
	}
}

// MARK: - CellRange

/// a rectangular block of cells, inclusive on both corners.
public struct CellRange: Sendable, Hashable {
	/// the top-left corner.
	public var start: CellAddress
	/// the bottom-right corner; normalised so it is never above or left of
	/// ``start``.
	public var end: CellAddress

	public init(start: CellAddress, end: CellAddress) {
		let top = min(start.row, end.row)
		let bottom = max(start.row, end.row)
		let left = min(start.column, end.column)
		let right = max(start.column, end.column)
		self.start = CellAddress(row: top, column: left)
		self.end = CellAddress(row: bottom, column: right)
	}

	/// a one-cell range.
	public init(_ address: CellAddress) {
		self.init(start: address, end: address)
	}

	/// the number of cells the range covers.
	public var count: Int {
		max(0, end.row - start.row + 1) * max(0, end.column - start.column + 1)
	}

	/// whether `address` lies inside the block.
	public func contains(_ address: CellAddress) -> Bool {
		address.row >= start.row && address.row <= end.row
			&& address.column >= start.column && address.column <= end.column
	}

	/// the block's cells in row-major order.
	public func addresses() -> [CellAddress] {
		var result: [CellAddress] = []
		result.reserveCapacity(count)
		for row in start.row...max(start.row, end.row) {
			for column in start.column...max(start.column, end.column) {
				result.append(CellAddress(row: row, column: column))
			}
		}
		return result
	}
}
