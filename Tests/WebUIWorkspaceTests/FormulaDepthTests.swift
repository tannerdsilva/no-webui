import Testing
@testable import WebUIWorkspaces

// W1-1: the formula parser and evaluator bound their recursion so a
// pathological formula cannot overflow the wasm client's small stack.

/// a context that answers every cell as empty; the depth tests only need a
/// context to satisfy the evaluator's signature.
private struct EmptyFormulaContext: FormulaContext {
	func value(at address: CellAddress) -> CellValue { .empty }
}

@Suite("FormulaDepthTests")
struct FormulaDepthTests {

	/// parse `source` on a detached stack and return the parse error, if any.
	private func parseError(_ source: String) async -> FormulaParseError? {
		await Task.detached {
			do {
				_ = try FormulaParser.parse(source)
				return nil
			} catch let error as FormulaParseError {
				return error
			} catch {
				return FormulaParseError(offset: -1, message: "unexpected error")
			}
		}.value
	}

	@Test func parserRefusesDeepParenNesting() async {
		let source = String(repeating: "(", count: 500) + "1" + String(repeating: ")", count: 500)
		let error = await parseError(source)
		#expect(error != nil)
		#expect(error?.message.contains("formula nesting exceeds maximum depth") == true)
		#expect(error?.message.contains("\(FormulaParser.maxDepth)") == true)
	}

	@Test func parserRefusesDeepUnaryNegation() async {
		let source = String(repeating: "-", count: 500) + "1"
		let error = await parseError(source)
		#expect(error != nil)
		#expect(error?.message.contains("formula nesting exceeds maximum depth") == true)
	}

	@Test func parserRefusesDeepPowerChain() async {
		let source = "1" + String(repeating: "^1", count: 500)
		let error = await parseError(source)
		#expect(error != nil)
		#expect(error?.message.contains("formula nesting exceeds maximum depth") == true)
	}

	@Test func parserAllowsShallowNesting() async {
		let source = String(repeating: "(", count: 10) + "1" + String(repeating: ")", count: 10)
		let error = await parseError(source)
		#expect(error == nil)
	}

	@Test func evaluatorRefusesDeepAST() async {
		var expression: FormulaExpr = .number(1)
		for _ in 0..<129 { expression = .unary(.minus, expression) }
		let value = await Task.detached {
			FormulaEvaluator.evaluate(expression, in: EmptyFormulaContext())
		}.value
		#expect(value == .error(.value))
	}

	@Test func evaluatorAllowsShallowAST() async {
		var expression: FormulaExpr = .number(1)
		for _ in 0..<100 { expression = .unary(.minus, expression) }
		let value = await Task.detached {
			FormulaEvaluator.evaluate(expression, in: EmptyFormulaContext())
		}.value
		#expect(value == .number(1))
	}
}
