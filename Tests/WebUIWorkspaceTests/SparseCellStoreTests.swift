import Testing
import WebUICanvas
import WebUIWire
import WebUIWorkspaces

// the sparse store's address arithmetic, its chunk shape and its memory.

@Suite("d14 SparseCellStore")
struct SparseCellStoreTests {

	@Test("a1 spellings round-trip across the column vocabulary")
	func addresses() {
		#expect(CellAddress(row: 0, column: 0).a1 == "A1")
		#expect(CellAddress(row: 999, column: 25).a1 == "Z1000")
		#expect(CellAddress.columnLabel(0) == "A")
		#expect(CellAddress.columnLabel(25) == "Z")
		#expect(CellAddress.columnLabel(26) == "AA")
		#expect(CellAddress.columnLabel(99) == "CV")
		#expect(CellAddress.columnIndex("A") == 0)
		#expect(CellAddress.columnIndex("Z") == 25)
		#expect(CellAddress.columnIndex("AA") == 26)
		#expect(CellAddress.columnIndex("CV") == 99)
		for column in 0..<200 {
			#expect(CellAddress.columnIndex(CellAddress.columnLabel(column)) == column)
		}
		#expect(CellReference(a1: "$A$1")?.columnAbsolute == true)
		#expect(CellReference(a1: "$A$1")?.rowAbsolute == true)
		#expect(CellReference(a1: "A$1")?.columnAbsolute == false)
		#expect(CellReference(a1: "A$1")?.rowAbsolute == true)
		#expect(CellReference(a1: "A0") == nil)
		#expect(CellReference(a1: "$1") == nil)
	}

	@Test("a million by a hundred address space allocates nothing")
	func emptyStoreAllocatesNothing() {
		let store = SparseCellStore(rows: 1_000_000, columns: 100)
		#expect(store.isEmpty)
		#expect(store.chunkCount == 0)
		#expect(store.populatedCellCount == 0)
		#expect(store.accountedBytes == 0)
		#expect(store.value(row: 999_999, column: 99) == .empty)
		#expect(store.value(row: 1_000_000, column: 0) == .empty)
	}

	@Test("ten thousand values in one column cost a few hundred kilobytes")
	func longColumnMemory() {
		var store = SparseCellStore(rows: 1_000_000, columns: 100)
		for row in 0..<10_000 {
			let stored = store.set(SparseCellStore.Cell(value: .number(Double(row))), row: row, column: 0)
			#expect(stored)
		}
		#expect(store.populatedCellCount == 10_000)
		// 10,000 rows / 64 = 157 row chunks, one column chunk each.
		#expect(store.chunkCount == 157)
		#expect(store.accountedBytes < 1_048_576)
		print("d14 store: 10k cells, \(store.chunkCount) chunks, \(store.accountedBytes) accounted bytes")
		for row in [0, 63, 64, 9_999] {
			#expect(store.value(row: row, column: 0) == .number(Double(row)))
		}
		#expect(store.value(row: 10_001, column: 0) == .empty)
	}

	@Test("a scattered fill touches only its own chunks")
	func scatter() {
		var store = SparseCellStore(rows: 1_000_000, columns: 100)
		let addresses = [
			CellAddress(row: 0, column: 0),
			CellAddress(row: 0, column: 15),
			CellAddress(row: 0, column: 16),
			CellAddress(row: 63, column: 99),
			CellAddress(row: 64, column: 99),
			CellAddress(row: 999_999, column: 99),
		]
		for (index, address) in addresses.enumerated() {
			let stored = store.set(.init(value: .number(Double(index))), row: address.row, column: address.column)
			#expect(stored)
		}
		#expect(store.populatedCellCount == addresses.count)
		// (0,0)/(0,15) share a chunk; (0,16) and (63,99) are other column
		// chunks on row chunk 0; (64,99) is row chunk 1; (999999,99) is row
		// chunk 15,624. five chunks, not six addresses.
		#expect(store.chunkCount == 5)
		#expect(store.value(row: 999_999, column: 99) == .number(5))
		#expect(store.value(row: 64, column: 0) == .empty)
	}

	@Test("removal drops the entry and then the chunk")
	func removal() {
		var store = SparseCellStore(rows: 128, columns: 32)
		store.set(.init(value: .text("x")), row: 1, column: 1)
		#expect(store.hasCell(row: 1, column: 1))
		store.set(nil, row: 1, column: 1)
		#expect(!store.hasCell(row: 1, column: 1))
		#expect(store.chunkCount == 0)
	}

	@Test("out-of-bounds writes are refused, not trapped")
	func bounds() {
		var store = SparseCellStore(rows: 10, columns: 10)
		#expect(store.set(.init(value: .number(1)), row: 10, column: 0) == false)
		#expect(store.set(.init(value: .number(1)), row: 0, column: 10) == false)
		#expect(store.set(.init(value: .number(1)), row: -1, column: 0) == false)
		#expect(store.isEmpty)
	}

	@Test("a window query returns only visible cells in row-major order")
	func windowQuery() {
		var store = SparseCellStore(rows: 1_000_000, columns: 100)
		store.set(.init(value: .number(1)), row: 40, column: 2)
		store.set(.init(value: .number(2)), row: 41, column: 1)
		store.set(.init(value: .number(3)), row: 200, column: 2)
		let window = store.populatedCells(rows: 40..<42, columns: 0..<4)
		#expect(window.map(\.row) == [40, 41])
		#expect(window.map(\.column) == [2, 1])
		let wide = store.populatedCells(rows: 0..<300, columns: 0..<100)
		#expect(wide.count == 3)
	}
}
