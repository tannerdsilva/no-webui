import Testing
import WebUIWire
import WebUIWorkspaces

// paste and set clearing semantics: a blank field is absence, never `.text("")`.

@Suite("sheet paste clearing")
struct SheetSessionPasteTests {

	private func address(_ a1: String) -> CellAddress {
		CellAddress(a1: a1)!
	}

	@Test("a blank TSV field clears an existing cell and leaves no empty text cell")
	func blankFieldClears() {
		var session = SheetSession(rows: 10, columns: 10)
		let anchor = address("A1")
		session.model.selection.select(anchor)
		session.model.engine.setValue(.number(1), at: address("A1"))
		session.model.engine.setValue(.text("old"), at: address("B1"))
		session.model.engine.setValue(.number(3), at: address("C1"))

		let outcome = session.pasteTSV("5\t\t7")
		#expect(outcome.cells == 3)
		#expect(session.model.engine.value(at: address("A1")) == .number(5))
		#expect(session.model.engine.value(at: address("B1")) == .empty)
		#expect(session.model.engine.value(at: address("C1")) == .number(7))
		#expect(session.model.engine.store.cell(row: 0, column: 1) == nil)
		for populated in session.model.engine.store.populatedCells(rows: 0..<10, columns: 0..<10) {
			#expect(populated.cell.value != .text(""))
		}
		#expect(session.model.engine.store.populatedCellCount == 2)
	}

	@Test("blank paste over a zero divisor keeps the dependent #DIV/0!, never #VALUE!")
	func blankPasteClearsDivisorAndKeepsDivideByZero() {
		var session = SheetSession(rows: 100, columns: 10)
		let divisor = address("A1")
		let quotient = address("B1")
		session.model.selection.select(divisor)
		session.model.engine.setValue(.number(0), at: divisor)
		session.model.engine.setFormula("1/A1", at: quotient)
		session.model.engine.evaluateDirty()
		#expect(session.model.engine.value(at: quotient) == .error(.divideByZero))
		#expect(session.model.engine.store.populatedCellCount == 2)

		let outcome = session.pasteTSV("\"\"")
		#expect(outcome.cells == 1)
		#expect(session.model.engine.value(at: divisor) == .empty)
		#expect(session.model.engine.store.cell(row: 0, column: 0) == nil)
		#expect(session.model.engine.store.populatedCellCount == 1)
		#expect(session.model.engine.value(at: quotient) == .error(.divideByZero))
	}

	@Test("a lone apostrophe in a field writes explicit empty text")
	func apostropheWritesEmptyText() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.selection.select(address("A1"))
		let outcome = session.pasteTSV("'")
		#expect(outcome.cells == 1)
		let cell = session.model.engine.store.cell(row: 0, column: 0)
		#expect(cell?.value == .text(""))
		#expect(session.model.engine.value(at: address("A1")) == .text(""))
		#expect(session.model.engine.store.populatedCellCount == 1)
	}

	@Test("undo restores a cell cleared by a blank paste")
	func undoRestoresClearedCell() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.selection.select(address("A1"))
		session.model.engine.setValue(.number(42), at: address("A1"))
		let outcome = session.pasteTSV("\"\"")
		#expect(outcome.cells == 1)
		#expect(session.model.engine.value(at: address("A1")) == .empty)
		#expect(session.model.engine.store.cell(row: 0, column: 0) == nil)

		let undone = session.undo()
		#expect(undone)
		#expect(session.model.engine.value(at: address("A1")) == .number(42))
		#expect(session.model.engine.store.cell(row: 0, column: 0)?.value == .number(42))
	}

	@Test("undo restores an explicit empty text cell, not absence")
	func undoRestoresExplicitEmptyText() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.selection.select(address("A1"))
		session.pasteTSV("'")
		#expect(session.model.engine.store.cell(row: 0, column: 0)?.value == .text(""))

		session.pasteTSV("\"\"")
		#expect(session.model.engine.value(at: address("A1")) == .empty)
		#expect(session.model.engine.store.cell(row: 0, column: 0) == nil)

		let undone = session.undo()
		#expect(undone)
		#expect(session.model.engine.value(at: address("A1")) == .text(""))
		#expect(session.model.engine.store.cell(row: 0, column: 0)?.value == .text(""))
	}

	@Test("set with empty text clears the cell")
	func setEmptyTextClears() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.engine.setValue(.number(7), at: address("A1"))
		let response = session.handleCall("{\"op\":\"set\",\"row\":0,\"column\":0,\"text\":\"\"}")
		#expect(!response.contains("\"error\""))
		#expect(session.model.engine.value(at: address("A1")) == .empty)
		#expect(session.model.engine.store.cell(row: 0, column: 0) == nil)

		session.model.engine.setFormula("1+1", at: address("B1"))
		session.model.engine.evaluateDirty()
		let formulaResponse = session.handleCall("{\"op\":\"set\",\"row\":0,\"column\":1,\"text\":\"\"}")
		#expect(!formulaResponse.contains("\"error\""))
		#expect(session.model.engine.value(at: address("B1")) == .empty)
		#expect(session.model.engine.formulaSource(at: address("B1")) == nil)
		#expect(session.model.engine.store.cell(row: 0, column: 1) == nil)
	}

	@Test("a division-by-zero cell is listed in diagnostics errorCells")
	func diagnosticErrorCell() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.engine.setValue(.number(0), at: address("A1"))
		session.model.engine.setFormula("1/A1", at: address("B1"))
		session.model.engine.evaluateDirty()
		#expect(session.model.engine.value(at: address("B1")) == .error(.divideByZero))
		#expect(session.diagnostics().errorCells == ["B1 #DIV/0!"])
		#expect(session.diagnostics().cyclicCells == [])
	}

	@Test("a circular pair is listed in diagnostics cyclicCells")
	func diagnosticCyclicCells() {
		var session = SheetSession(rows: 10, columns: 10)
		session.model.engine.setFormula("B2", at: address("A2"))
		session.model.engine.setFormula("A2", at: address("B2"))
		session.model.engine.evaluateDirty()
		#expect(session.model.engine.value(at: address("A2")) == .error(.cycle))
		#expect(session.model.engine.value(at: address("B2")) == .error(.cycle))
		let diagnostics = session.diagnostics()
		#expect(diagnostics.cyclicCells == ["A2", "B2"])
		#expect(diagnostics.errorCells == ["A2 #CYCLE!", "B2 #CYCLE!"])
	}
}
