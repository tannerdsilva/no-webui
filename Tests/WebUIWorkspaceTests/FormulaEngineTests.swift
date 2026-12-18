import Foundation
import Testing
import WebUIWorkspaces

// the formula language, the dirty dag and the 10k cascade.

@Suite("d14 FormulaEngine")
struct FormulaEngineTests {

	private func engine(_ rows: Int = 100) -> FormulaEngine {
		FormulaEngine(rows: rows, columns: 10)
	}

	private func value(_ engine: FormulaEngine, _ a1: String) -> CellValue {
		engine.value(at: CellAddress(a1: a1)!)
	}

	@Test("arithmetic honours precedence and parentheses")
	func arithmetic() {
		var engine = engine()
		engine.setValue(.number(2), at: CellAddress(a1: "A1")!)
		engine.setValue(.number(3), at: CellAddress(a1: "B1")!)
		engine.setFormula("=1+2*3", at: CellAddress(a1: "C1")!)
		engine.setFormula("=(1+2)*3", at: CellAddress(a1: "C2")!)
		engine.setFormula("=A1+B1*2", at: CellAddress(a1: "C3")!)
		engine.setFormula("=-A1^2", at: CellAddress(a1: "C4")!)
		engine.setFormula("=10/4", at: CellAddress(a1: "C5")!)
		engine.setFormula("=50%", at: CellAddress(a1: "C6")!)
		engine.evaluateDirty()
		#expect(value(engine, "C1") == .number(7))
		#expect(value(engine, "C2") == .number(9))
		#expect(value(engine, "C3") == .number(8))
		#expect(value(engine, "C4") == .number(4))
		#expect(value(engine, "C5") == .number(2.5))
		#expect(value(engine, "C6") == .number(0.5))
	}

	@Test("a chain recomputes only its dirty tail")
	func dirtyChain() {
		var engine = engine()
		engine.setValue(.number(1), at: CellAddress(a1: "A1")!)
		for row in 2...50 {
			engine.setFormula("=A\(row - 1)+1", at: CellAddress(a1: "A\(row)")!)
		}
		let first = engine.evaluateDirty()
		#expect(first == 49)
		#expect(value(engine, "A50") == .number(50))
		// writing A1 must dirty the other 49 cells, not the whole sheet
		engine.setValue(.number(100), at: CellAddress(a1: "A1")!)
		#expect(engine.graph.dirtyCount == 49)
		let second = engine.evaluateDirty()
		#expect(second == 49)
		#expect(value(engine, "A50") == .number(149))
		// a clean drain is free and evaluates nothing
		#expect(engine.evaluateDirty() == 0)
	}

	@Test("functions read ranges")
	func functions() {
		var engine = engine()
		for row in 1...5 {
			engine.setValue(.number(Double(row)), at: CellAddress(a1: "A\(row)")!)
		}
		engine.setValue(.text("hello"), at: CellAddress(a1: "B1")!)
		engine.setFormula("=SUM(A1:A5)", at: CellAddress(a1: "C1")!)
		engine.setFormula("=AVERAGE(A1:A5)", at: CellAddress(a1: "C2")!)
		engine.setFormula("=MIN(A1:A5)", at: CellAddress(a1: "C3")!)
		engine.setFormula("=MAX(A1:A5)", at: CellAddress(a1: "C4")!)
		engine.setFormula("=COUNT(A1:B5)", at: CellAddress(a1: "C5")!)
		engine.setFormula("=COUNTA(A1:B5)", at: CellAddress(a1: "C6")!)
		engine.setFormula("=IF(C1>10,\"big\",\"small\")", at: CellAddress(a1: "C7")!)
		engine.setFormula("=IF(C1>100,\"big\",\"small\")", at: CellAddress(a1: "C8")!)
		engine.setFormula("=ABS(0-C3)", at: CellAddress(a1: "C9")!)
		engine.setFormula("=ROUND(2.345,2)", at: CellAddress(a1: "C10")!)
		engine.setFormula("=ROUND(-2.5,0)", at: CellAddress(a1: "D1")!)
		engine.setFormula("=SQRT(81)", at: CellAddress(a1: "D2")!)
		engine.setFormula("=LEN(B1)", at: CellAddress(a1: "D3")!)
		engine.setFormula("=CONCAT(\"a\",\"b\",B1)", at: CellAddress(a1: "D4")!)
		engine.setFormula("=B1&\"!\"", at: CellAddress(a1: "D5")!)
		engine.evaluateDirty()
		#expect(value(engine, "C1") == .number(15))
		#expect(value(engine, "C2") == .number(3))
		#expect(value(engine, "C3") == .number(1))
		#expect(value(engine, "C4") == .number(5))
		#expect(value(engine, "C5") == .number(5))
		#expect(value(engine, "C6") == .number(6))
		#expect(value(engine, "C7") == .text("big"))
		#expect(value(engine, "C8") == .text("small"))
		#expect(value(engine, "C9") == .number(1))
		#expect(value(engine, "C10") == .number(2.35))
		#expect(value(engine, "D1") == .number(-3))
		#expect(value(engine, "D2") == .number(9))
		#expect(value(engine, "D3") == .number(5))
		#expect(value(engine, "D4") == .text("abhello"))
		#expect(value(engine, "D5") == .text("hello!"))
	}

	@Test("ROUND decides on the decimal spelling, half away from zero")
	func precisionRound() {
		var engine = engine()
		let cases: [(formula: String, expected: Double)] = [
			("ROUND(2.345,2)", 2.35),
			("ROUND(-2.5,0)", -3),
			("ROUND(2.675,2)", 2.68),
			("ROUND(1.005,2)", 1.01),
			("ROUND(-2.675,2)", -2.68),
			("ROUND(2.5,0)", 3),
			("ROUND(0.5,0)", 1),
			("ROUND(69.15,1)", 69.2),
			("ROUND(1250,-2)", 1300),
			("ROUND(149,-2)", 100),
			("ROUND(150,-2)", 200),
			("ROUND(4,-2)", 0),
			("ROUND(1.0e20,2)", 1.0e20),
			("ROUND(2.5,13)", 2.5),
			("ROUND(1234.5,-13)", 0)
		]
		for (row, entry) in cases.enumerated() {
			engine.setFormula("=" + entry.formula, at: CellAddress(a1: "A\(row + 1)")!)
		}
		let evaluated = engine.evaluateDirty()
		#expect(evaluated == cases.count)
		for (row, entry) in cases.enumerated() {
			#expect(value(engine, "A\(row + 1)") == .number(entry.expected), "\(entry.formula)")
		}
	}

	@Test("ROUND carries through nines and clamps digits to the twelve limit")
	func roundCarriesAndClamps() {
		var engine = engine()
		let cases: [(formula: String, expected: Double)] = [
			("ROUND(9.995,2)", 10),
			("ROUND(1.999,2)", 2),
			("ROUND(1.1234567890123,13)", 1.123456789012),
			("ROUND(12345678901234,-13)", 12000000000000)
		]
		for (row, entry) in cases.enumerated() {
			engine.setFormula("=" + entry.formula, at: CellAddress(a1: "A\(row + 1)")!)
		}
		let evaluated = engine.evaluateDirty()
		#expect(evaluated == cases.count)
		for (row, entry) in cases.enumerated() {
			#expect(value(engine, "A\(row + 1)") == .number(entry.expected), "\(entry.formula)")
		}
	}

	@Test("errors are values, not traps")
	func errors() {
		var engine = engine()
		engine.setValue(.number(0), at: CellAddress(a1: "A1")!)
		engine.setFormula("=1/A1", at: CellAddress(a1: "B1")!)
		engine.setFormula("=NOPE(1)", at: CellAddress(a1: "B2")!)
		engine.setFormula("=\"a\"+\"b\"", at: CellAddress(a1: "B3")!)
		engine.setFormula("=SUM)", at: CellAddress(a1: "B4")!)
		engine.setFormula("=B1+1", at: CellAddress(a1: "B5")!)
		engine.evaluateDirty()
		#expect(value(engine, "B1") == .error(.divideByZero))
		#expect(value(engine, "B2") == .error(.name))
		#expect(value(engine, "B3") == .error(.value))
		#expect(value(engine, "B4") == .error(.value))
		#expect(value(engine, "B5") == .error(.divideByZero))
	}

	@Test("a cycle is detected and its cells report #CYCLE!")
	func cycles() {
		var engine = engine()
		engine.setFormula("=B1", at: CellAddress(a1: "A1")!)
		engine.setFormula("=A1", at: CellAddress(a1: "B1")!)
		engine.setFormula("=A1+1", at: CellAddress(a1: "C1")!)
		let evaluated = engine.evaluateDirty()
		#expect(evaluated == 3)
		#expect(engine.lastCycleCount == 3)
		#expect(value(engine, "A1") == .error(.cycle))
		#expect(value(engine, "B1") == .error(.cycle))
		#expect(value(engine, "C1") == .error(.cycle))

		// a self-reference is a one-cell cycle
		var selfie = engine
		selfie.setFormula("=A5+1", at: CellAddress(a1: "A5")!)
		selfie.evaluateDirty()
		#expect(value(selfie, "A5") == .error(.cycle))
	}

	@Test("a ten-thousand-cell cascade evaluates in one drain")
	func cascade() {
		let start = Date()
		let result = SheetSession.evaluateCascade(count: 10_000, seed: 1000)
		let elapsed = Date().timeIntervalSince(start)
		#expect(result.evaluated == 9_999)
		#expect(result.values.count == 10_000)
		#expect(result.values.first == 1000)
		#expect(result.values.last == 10_999)
		// 1000 + 1001 + … + 10999
		#expect(result.sum == 59_995_000)
		print("d14 cascade: 10k cells in \(String(format: "%.2f", elapsed * 1000)) ms")
	}

	@Test("number formatting is a spreadsheet's, not a float dump")
	func numberFormat() {
		#expect(GridNumberFormat.string(from: 0) == "0")
		#expect(GridNumberFormat.string(from: -0.0) == "0")
		#expect(GridNumberFormat.string(from: 42) == "42")
		#expect(GridNumberFormat.string(from: -1.5) == "-1.5")
		#expect(GridNumberFormat.string(from: 0.1 + 0.2) == "0.3")
		#expect(GridNumberFormat.string(from: 1.0 / 3.0) == "0.333333333333")
		#expect(GridNumberFormat.string(from: 1e-7) == "0.0000001")
		#expect(GridNumberFormat.string(from: 1e12) == "1E+12")
		#expect(GridNumberFormat.string(from: 1234567890123) == "1.23456789012E+12")
	}
}
