import Testing
import WebUIWire
import WebUIWorkspaces

// red reproducer for `clipboard-empty-field-coercion`: an empty tsv field must denote no value, so pasting one clears the cell instead of writing `.text("")` over it and turning a dependent `#DIV/0!` into `#VALUE!`.

@Suite("hardening red r27")
struct HardeningRedR27Tests {

	@Test("an empty field coerces to .empty, not .text(\"\")")
	func emptyFieldIsNoValue() {
		let typed = GridClipboard.value(for: "")
		#expect(typed.formula == nil)
		#expect(typed.value == .empty)
	}

	@Test("pasting an empty field clears a zero divisor and keeps #DIV/0!")
	func emptyPasteClearsDivisor() {
		var session = SheetSession(rows: 100, columns: 10)
		let divisor = CellAddress(row: 0, column: 0)
		let quotient = CellAddress(row: 0, column: 1)
		session.model.engine.setValue(.number(0), at: divisor)
		session.model.engine.setFormula("1/A1", at: quotient)
		session.model.engine.evaluateDirty()
		#expect(session.model.engine.value(at: quotient) == .error(.divideByZero))
		#expect(session.model.engine.store.populatedCellCount == 2)

		// a quoted empty field is the tsv spelling of one blank cell
		session.pasteTSV("\"\"")

		// the blank cell is cleared, not stored as text
		#expect(session.model.engine.value(at: divisor) == .empty)
		#expect(session.model.engine.store.populatedCellCount == 1)
		// 1/blank is 1/0, still a division by zero; a `.text("")` divisor would make it #VALUE!
		#expect(session.model.engine.value(at: quotient) == .error(.divideByZero))
	}
}
