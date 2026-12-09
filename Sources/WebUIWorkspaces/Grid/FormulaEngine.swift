import WebUIWire

// the lazy formula engine (d14).
//
// three pieces live here: the evaluator (a pure function from an ast and a
// value source to a value), the formula graph (the dirty dag), and the engine
// that ties the graph to a ``SparseCellStore``.
//
// the graph is dirty-driven, not recompute-everything: writing a value marks
// its transitive dependents dirty, and ``FormulaEngine/evaluateDirty()``
// topologically orders *only the dirty set* before evaluating it once. that is
// what makes a ten-thousand-cell chain one linear pass rather than ten
// thousand nested recomputations, and what lets the sheet leave evaluation to
// a worker while the main thread keeps scrolling.
//
// a cycle is not a trap and not a stack overflow: kahn's algorithm leaves the
// cyclic nodes (and everything downstream of them) unemitted, and those cells
// take ``FormulaError/cycle``. the engine reports how many, so a caller can
// show a status rather than guess.

// MARK: - FormulaContext

/// where a formula reads its cell values.
public protocol FormulaContext {
	/// the current value at `address`; an unwritten cell is `.empty`.
	func value(at address: CellAddress) -> CellValue
}

// MARK: - FormulaEvaluator

/// evaluates one ``FormulaExpr`` against a ``FormulaContext``.
///
/// the evaluator is a value-producing pure function: no clock, no allocation
/// beyond the strings a text result needs, and no recursion across cells
/// (dependency order is the graph's job). `^` is deliberately integer-exponent
/// only — a spreadsheet's useful exponents are integral, and the embedded
/// wasm stdlib has no `pow`; the fractional case answers `#NUM!` rather than
/// quietly rounding.
public enum FormulaEvaluator {

	/// evaluate `expression` with `context` as the cell reader.
	public static func evaluate(_ expression: FormulaExpr, in context: some FormulaContext) -> CellValue {
		switch evaluateOperand(expression, in: context) {
			case .scalar(let value): return value
			case .list: return .error(.value)
		}
	}

	/// one evaluation's value: a scalar, or the cells a range produced.
	enum Operand {
		case scalar(CellValue)
		case list([CellValue])

		var scalarValue: CellValue {
			switch self {
				case .scalar(let value): return value
				case .list: return .error(.value)
			}
		}

		var errorValue: FormulaError? {
			switch self {
				case .scalar(let value): return value.errorValue
				case .list(let values):
					for value in values {
						if let error = value.errorValue { return error }
					}
					return nil
			}
		}

		/// the scalars a range or a scalar contributes to an aggregate.
		var flattened: [CellValue] {
			switch self {
				case .scalar(let value): return [value]
				case .list(let values): return values
			}
		}
	}

	static func evaluateOperand(_ expression: FormulaExpr, in context: some FormulaContext) -> Operand {
		switch expression {
			case .number(let value):
				return .scalar(.number(value))
			case .text(let value):
				return .scalar(.text(value))
			case .boolean(let value):
				return .scalar(.boolean(value))
			case .reference(let reference):
				return .scalar(context.value(at: reference.address))
			case .range(let start, let end):
				let range = CellRange(start: start.address, end: end.address)
				guard range.count <= 65_536 else { return .scalar(.error(.reference)) }
				return .list(range.addresses().map { context.value(at: $0) })
			case .name:
				return .scalar(.error(.name))
			case .unary(let op, let operand):
				return unary(op, evaluateOperand(operand, in: context))
			case .binary(let op, let lhs, let rhs):
				return binary(op, evaluateOperand(lhs, in: context), evaluateOperand(rhs, in: context))
			case .call(let name, let arguments):
				return call(name, arguments, in: context)
		}
	}

	// MARK: - operators

	static func unary(_ op: UnaryOperator, _ operand: Operand) -> Operand {
		if let error = operand.errorValue { return .scalar(.error(error)) }
		switch op {
			case .plus:
				guard let value = number(operand) else { return .scalar(.error(.value)) }
				return .scalar(.number(value))
			case .minus:
				guard let value = number(operand) else { return .scalar(.error(.value)) }
				return .scalar(.number(-value))
			case .percent:
				guard let value = number(operand) else { return .scalar(.error(.value)) }
				return .scalar(.number(value / 100))
		}
	}

	static func binary(_ op: BinaryOperator, _ lhs: Operand, _ rhs: Operand) -> Operand {
		if let error = lhs.errorValue ?? rhs.errorValue { return .scalar(.error(error)) }
		switch op {
			case .add, .subtract, .multiply, .divide, .power:
				guard let left = number(lhs), let right = number(rhs) else { return .scalar(.error(.value)) }
				switch op {
					case .add: return .scalar(.number(left + right))
					case .subtract: return .scalar(.number(left - right))
					case .multiply: return .scalar(.number(left * right))
					case .divide:
						guard right != 0 else { return .scalar(.error(.divideByZero)) }
						return .scalar(.number(left / right))
					default:
						guard let value = integerPower(left, right) else { return .scalar(.error(.number)) }
						return .scalar(.number(value))
				}
			case .concatenate:
				guard let left = textValue(lhs), let right = textValue(rhs) else { return .scalar(.error(.value)) }
				return .scalar(.text(left + right))
			case .equal, .notEqual, .less, .lessEqual, .greater, .greaterEqual:
				return compare(op, lhs, rhs)
		}
	}

	static func compare(_ op: BinaryOperator, _ lhs: Operand, _ rhs: Operand) -> Operand {
		let left = lhs.scalarValue
		let right = rhs.scalarValue
		// numbers, booleans and empty cells compare numerically (an empty cell
		// is zero, so `=A1=0` is TRUE for a blank A1). two texts compare as
		// text; a mixed pair is #VALUE! rather than an invented ordering.
		let leftNumeric = isNumericScalar(left)
		let rightNumeric = isNumericScalar(right)
		if leftNumeric || rightNumeric {
			guard leftNumeric, rightNumeric else { return .scalar(.error(.value)) }
			return .scalar(.boolean(apply(op, left.numberValue ?? 0, right.numberValue ?? 0)))
		}
		guard let leftText = left.textValue, let rightText = right.textValue else {
			return .scalar(.error(.value))
		}
		switch op {
			case .equal: return .scalar(.boolean(leftText == rightText))
			case .notEqual: return .scalar(.boolean(leftText != rightText))
			case .less: return .scalar(.boolean(leftText < rightText))
			case .lessEqual: return .scalar(.boolean(leftText <= rightText))
			case .greater: return .scalar(.boolean(leftText > rightText))
			case .greaterEqual: return .scalar(.boolean(leftText >= rightText))
			default: return .scalar(.error(.value))
		}
	}

	private static func isNumericScalar(_ value: CellValue) -> Bool {
		switch value {
			case .number, .boolean, .empty: return true
			default: return false
		}
	}

	private static func apply(_ op: BinaryOperator, _ left: Double, _ right: Double) -> Bool {
		switch op {
			case .equal: return left == right
			case .notEqual: return left != right
			case .less: return left < right
			case .lessEqual: return left <= right
			case .greater: return left > right
			case .greaterEqual: return left >= right
			default: return false
		}
	}

	// MARK: - functions

	static func call(_ name: String, _ arguments: [FormulaExpr], in context: some FormulaContext) -> Operand {
		switch name {
			case "IF":
				guard arguments.count == 2 || arguments.count == 3 else { return .scalar(.error(.arity)) }
				let condition = evaluateOperand(arguments[0], in: context)
				if let error = condition.errorValue { return .scalar(.error(error)) }
				let truth = boolean(condition)
				if truth == nil { return .scalar(.error(.value)) }
				if truth == true {
					return evaluateOperand(arguments[1], in: context)
				}
				return arguments.count == 3 ? evaluateOperand(arguments[2], in: context) : .scalar(.boolean(false))
			default:
				break
		}

		var operands: [Operand] = []
		operands.reserveCapacity(arguments.count)
		for argument in arguments {
			operands.append(evaluateOperand(argument, in: context))
		}
		for operand in operands {
			if let error = operand.errorValue { return .scalar(.error(error)) }
		}

		switch name {
			case "SUM":
				var total = 0.0
				for value in operands.flatMap({ $0.flattened }) {
					if let number = coercedNumber(value) { total += number }
				}
				return .scalar(.number(total))
			case "AVERAGE":
				var total = 0.0
				var count = 0
				for value in operands.flatMap({ $0.flattened }) {
					if let number = coercedNumber(value) { total += number; count += 1 }
				}
				guard count > 0 else { return .scalar(.error(.divideByZero)) }
				return .scalar(.number(total / Double(count)))
			case "MIN", "MAX":
				var result: Double?
				for value in operands.flatMap({ $0.flattened }) {
					guard let number = coercedNumber(value) else { continue }
					if let current = result {
						result = name == "MIN" ? Swift.min(current, number) : Swift.max(current, number)
					} else {
						result = number
					}
				}
				return .scalar(.number(result ?? 0))
			case "COUNT":
				var count = 0
				for value in operands.flatMap({ $0.flattened }) where value.isNumeric { count += 1 }
				return .scalar(.number(Double(count)))
			case "COUNTA":
				var count = 0
				for value in operands.flatMap({ $0.flattened }) where value != .empty { count += 1 }
				return .scalar(.number(Double(count)))
			case "ABS":
				guard operands.count == 1, let value = number(operands[0]) else { return .scalar(.error(.arity)) }
				return .scalar(.number(abs(value)))
			case "SQRT":
				guard operands.count == 1, let value = number(operands[0]) else { return .scalar(.error(.arity)) }
				guard value >= 0 else { return .scalar(.error(.number)) }
				return .scalar(.number(squareRoot(value)))
			case "ROUND":
				guard operands.count == 2, let value = number(operands[0]), let digits = number(operands[1]) else {
					return .scalar(.error(.arity))
				}
				return .scalar(.number(round(value, digits: Int(digits.rounded()))))
			case "LEN":
				guard operands.count == 1, let text = textValue(operands[0]) else { return .scalar(.error(.arity)) }
				return .scalar(.number(Double(text.count)))
			case "CONCAT", "CONCATENATE":
				var text = ""
				for operand in operands {
					for value in operand.flattened {
						guard let piece = value.textValue else { return .scalar(.error(.value)) }
						text += piece
					}
				}
				return .scalar(.text(text))
			default:
				return .scalar(.error(.name))
		}
	}

	// MARK: - coercions

	/// a value an aggregate consumes: numbers, booleans, and a numeric string
	/// (excel's direct-argument coercion); other text is ignored.
	static func coercedNumber(_ value: CellValue) -> Double? {
		switch value {
			case .number(let number): return number
			case .boolean(let flag): return flag ? 1 : 0
			case .text(let text): return Double(text)
			default: return nil
		}
	}

	/// a scalar operand as a number; an empty cell is zero and a numeric
	/// string coerces (`="2"+1` is 3).
	static func number(_ operand: Operand) -> Double? {
		switch operand {
			case .list: return nil
			case .scalar(let value):
				if case .empty = value { return 0 }
				return value.numberValue
		}
	}

	/// a scalar operand as text for `&` and `CONCAT`.
	static func textValue(_ operand: Operand) -> String? {
		switch operand {
			case .list: return nil
			case .scalar(let value): return value.textValue
		}
	}

	/// an operand's truth value; `nil` when it has none.
	static func boolean(_ operand: Operand) -> Bool? {
		switch operand {
			case .list: return nil
			case .scalar(let value):
				switch value {
					case .empty: return false
					case .boolean(let flag): return flag
					case .number(let number): return number != 0
					case .text(let text):
						if text == "TRUE" { return true }
						if text == "FALSE" { return false }
						if let number = Double(text) { return number != 0 }
						return nil
					case .error: return nil
				}
		}
	}

	/// `base ^ exponent` for an integral exponent in `-1024...1024`.
	static func integerPower(_ base: Double, _ exponent: Double) -> Double? {
		guard exponent.isFinite, exponent.rounded() == exponent, exponent >= -1024, exponent <= 1024 else {
			return nil
		}
		var remaining = Int(exponent.magnitude)
		var factor = base
		var result = 1.0
		while remaining > 0 {
			if remaining & 1 == 1 { result *= factor }
			factor *= factor
			remaining >>= 1
		}
		return exponent < 0 ? 1 / result : result
	}

	/// newton's method, through the wire leaf's one implementation; the
	/// embedded stdlib has no `sqrt` for `Double`. the evaluator's domain rule
	/// is unchanged: a non-positive argument is 0 (`SQRT(0)` is 0 and a
	/// negative has no sheet value), so the wire function's `NaN` answer never
	/// reaches a cell.
	static func squareRoot(_ value: Double) -> Double {
		guard value > 0 else { return 0 }
		return WebUIMath.squareRoot(value)
	}

	/// excel's round-half-away-from-zero, to `digits` decimal places.
	static func round(_ value: Double, digits: Int) -> Double {
		let clamped = Swift.max(-12, Swift.min(12, digits))
		var factor = 1.0
		for _ in 0..<Swift.abs(clamped) { factor *= 10 }
		let scaled = clamped >= 0 ? value * factor : value / factor
		let rounded = scaled.rounded(.toNearestOrAwayFromZero)
		return clamped >= 0 ? rounded / factor : rounded * factor
	}
}

// MARK: - FormulaGraph

/// the dependency graph and dirty set behind ``FormulaEngine``.
public struct FormulaGraph: Sendable {

	/// what one drain produced.
	public struct Drain: Sendable {
		/// the dirty cells in a valid evaluation order.
		public let order: [CellAddress]
		/// the cells kahn could not emit: in a cycle, or downstream of one.
		public let cyclic: [CellAddress]
	}

	private var expressions: [CellAddress: FormulaExpr]
	private var sources: [CellAddress: String]
	private var dependencies: [CellAddress: [CellAddress]]
	private var dependents: [CellAddress: [CellAddress]]
	private var dirty: Set<CellAddress>

	/// an empty graph.
	public init() {
		expressions = [:]
		sources = [:]
		dependencies = [:]
		dependents = [:]
		dirty = []
	}

	/// how many cells carry a formula.
	public var formulaCount: Int { expressions.count }

	/// how many cells are waiting for an evaluation.
	public var dirtyCount: Int { dirty.count }

	/// whether `address` carries a formula.
	public func hasFormula(at address: CellAddress) -> Bool {
		expressions[address] != nil
	}

	/// the stored source (without `=`), or `nil` for a literal cell.
	public func source(at address: CellAddress) -> String? {
		sources[address]
	}

	/// the parsed expression, or `nil`.
	public func expression(at address: CellAddress) -> FormulaExpr? {
		expressions[address]
	}

	/// the cells `address` reads.
	public func dependenciesOf(_ address: CellAddress) -> [CellAddress] {
		dependencies[address] ?? []
	}

	/// the cells that read `address`.
	public func dependentsOf(_ address: CellAddress) -> [CellAddress] {
		dependents[address] ?? []
	}

	/// install `source` as `address`'s formula and dirty it plus its
	/// transitive dependents.
	///
	/// the old edges are removed before the new ones are installed, so editing
	/// `=A1` to `=B1` stops A1 from waking this cell.
	public mutating func setFormula(_ source: String, at address: CellAddress, markDirty: Bool = true) throws {
		let expression = try FormulaParser.parse(source)
		removeEdges(for: address)
		expressions[address] = expression
		sources[address] = source.hasPrefix("=") ? String(source.dropFirst()) : source
		let references = expression.referencedAddresses()
		var unique: [CellAddress] = []
		var seen: Set<CellAddress> = []
		for reference in references {
			if seen.insert(reference).inserted { unique.append(reference) }
		}
		dependencies[address] = unique
		for dependency in unique {
			dependents[dependency, default: []].append(address)
		}
		if markDirty { self.markDirty(address) }
	}

	/// drop `address`'s formula and edges; its dependents still recompute.
	public mutating func removeFormula(at address: CellAddress) {
		guard expressions.removeValue(forKey: address) != nil else { return }
		sources.removeValue(forKey: address)
		removeEdges(for: address)
		dirty.remove(address)
		markDependentsDirty(of: address)
	}

	/// mark `address` and everything that (transitively) reads it dirty.
	public mutating func markDirty(_ address: CellAddress) {
		var stack = [address]
		while let current = stack.popLast() {
			if !dirty.insert(current).inserted { continue }
			stack.append(contentsOf: dependents[current] ?? [])
		}
	}

	/// mark everything that reads `address` dirty, but not `address` itself.
	public mutating func markDependentsDirty(of address: CellAddress) {
		var stack = dependents[address] ?? []
		while let current = stack.popLast() {
			if !dirty.insert(current).inserted { continue }
			stack.append(contentsOf: dependents[current] ?? [])
		}
	}

	/// take the dirty set and return it in topological order.
	///
	/// kahn's algorithm over the dirty subgraph. the heap keeps the order
	/// deterministic (row-major ready set) without sorting on every step, and
	/// the leftover nodes are exactly the ones a cycle can reach.
	public mutating func drain() -> Drain {
		guard !dirty.isEmpty else { return Drain(order: [], cyclic: []) }
		var inDegree: [CellAddress: Int] = [:]
		inDegree.reserveCapacity(dirty.count)
		for address in dirty {
			var degree = 0
			for dependency in dependencies[address] ?? [] where dirty.contains(dependency) {
				degree += 1
			}
			inDegree[address] = degree
		}

		var ready = AddressHeap()
		for (address, degree) in inDegree where degree == 0 { ready.push(address) }
		var order: [CellAddress] = []
		order.reserveCapacity(dirty.count)
		while let address = ready.pop() {
			order.append(address)
			for dependent in dependents[address] ?? [] where dirty.contains(dependent) {
				guard var degree = inDegree[dependent] else { continue }
				degree -= 1
				inDegree[dependent] = degree
				if degree == 0 { ready.push(dependent) }
			}
		}
		let emitted = Set(order)
		let cyclic = dirty.subtracting(emitted).sorted()
		dirty.removeAll(keepingCapacity: true)
		return Drain(order: order, cyclic: cyclic)
	}

	/// drop every formula and edge.
	public mutating func removeAll() {
		expressions.removeAll()
		sources.removeAll()
		dependencies.removeAll()
		dependents.removeAll()
		dirty.removeAll()
	}


	private mutating func removeEdges(for address: CellAddress) {
		for dependency in dependencies[address] ?? [] {
			guard var readers = dependents[dependency] else { continue }
			readers.removeAll { $0 == address }
			if readers.isEmpty { dependents.removeValue(forKey: dependency) } else { dependents[dependency] = readers }
		}
		dependencies.removeValue(forKey: address)
	}
}

/// a tiny binary min-heap of addresses, ordered row-major.
struct AddressHeap {
	private var storage: [CellAddress] = []

	mutating func push(_ address: CellAddress) {
		storage.append(address)
		var index = storage.count - 1
		while index > 0 {
			let parent = (index - 1) / 2
			guard storage[index] < storage[parent] else { break }
			storage.swapAt(index, parent)
			index = parent
		}
	}

	mutating func pop() -> CellAddress? {
		guard let first = storage.first else { return nil }
		let last = storage.removeLast()
		if !storage.isEmpty {
			storage[0] = last
			var index = 0
			while true {
				let left = index * 2 + 1
				let right = left + 1
				var smallest = index
				if left < storage.count, storage[left] < storage[smallest] { smallest = left }
				if right < storage.count, storage[right] < storage[smallest] { smallest = right }
				if smallest == index { break }
				storage.swapAt(index, smallest)
				index = smallest
			}
		}
		return first
	}
}

// MARK: - FormulaEngine

/// a sparse store plus the graph that keeps its formula values current.
public struct FormulaEngine: Sendable, FormulaContext {

	/// the value store, addressed exactly as the sheet addresses cells.
	public var store: SparseCellStore
	/// the dependency graph.
	public private(set) var graph: FormulaGraph
	/// the cumulative number of cells evaluated by ``evaluateDirty()``.
	public private(set) var evaluationCount: Int
	/// the cell count of the most recent drain.
	public private(set) var lastEvaluationCount: Int
	/// the cycle count of the most recent drain.
	public private(set) var lastCycleCount: Int

	/// a sheet of `rows` × `columns` cells with no allocation.
	public init(rows: Int, columns: Int) {
		store = SparseCellStore(rows: rows, columns: columns)
		graph = FormulaGraph()
		evaluationCount = 0
		lastEvaluationCount = 0
		lastCycleCount = 0
	}

	/// the current value at `address`.
	public func value(at address: CellAddress) -> CellValue {
		store.value(row: address.row, column: address.column)
	}

	/// the formula source at `address`, or `nil`.
	public func formulaSource(at address: CellAddress) -> String? {
		store.cell(row: address.row, column: address.column)?.formula
	}

	/// whether any formula is waiting for evaluation.
	public var isDirty: Bool { graph.dirtyCount > 0 }

	/// write a literal value and dirty the cells that read it.
	public mutating func setValue(_ value: CellValue, at address: CellAddress) {
		guard store.set(SparseCellStore.Cell(value: value, formula: nil), row: address.row, column: address.column) else { return }
		graph.removeFormula(at: address)
		graph.markDependentsDirty(of: address)
	}

	/// install a formula, keeping the cell's last value until the next drain.
	///
	/// a formula that does not parse is *stored* as its source with
	/// ``FormulaError/value``: refusing the entry would let one bad paste abort
	/// a whole block, and the user cannot fix a cell the sheet would not keep.
	@discardableResult
	public mutating func setFormula(_ source: String, at address: CellAddress, markDirty: Bool = true) -> FormulaParseError? {
		guard address.row >= 0, address.row < store.rows, address.column >= 0, address.column < store.columns else {
			return FormulaParseError(offset: 0, message: "reference outside the sheet")
		}
		do {
			try graph.setFormula(source, at: address, markDirty: markDirty)
			let current = store.cell(row: address.row, column: address.column)?.value ?? .empty
			store.set(SparseCellStore.Cell(value: current, formula: normalized(source)), row: address.row, column: address.column)
			return nil
		} catch {
			let parseError = error as? FormulaParseError ?? FormulaParseError(offset: 0, message: "invalid formula")
			graph.removeFormula(at: address)
			store.set(SparseCellStore.Cell(value: .error(.value), formula: normalized(source)),
				row: address.row, column: address.column)
			graph.markDependentsDirty(of: address)
			return parseError
		}
	}


	/// clear a cell: its value, its formula and its edges.
	public mutating func removeCell(at address: CellAddress) {
		graph.removeFormula(at: address)
		store.set(nil, row: address.row, column: address.column)
		graph.markDependentsDirty(of: address)
	}

	/// evaluate every dirty cell once, in dependency order.
	///
	/// the drain is the only work: a clean sheet costs one dictionary check,
	/// and a dirty chain costs its own length. cyclic cells (and their
	/// downstream readers) become ``FormulaError/cycle`` and are counted in
	/// ``lastCycleCount``.
	@discardableResult
	public mutating func evaluateDirty() -> Int {
		let drain = graph.drain()
		var evaluated = 0
		for address in drain.cyclic {
			store.setValue(.error(.cycle), row: address.row, column: address.column)
			evaluated += 1
		}
		for address in drain.order {
			guard let expression = graph.expression(at: address) else { continue }
			let value = FormulaEvaluator.evaluate(expression, in: self)
			store.setValue(value, row: address.row, column: address.column)
			evaluated += 1
		}
		lastEvaluationCount = evaluated
		lastCycleCount = drain.cyclic.count
		evaluationCount += evaluated
		return evaluated
	}

	/// the normalised source: no leading `=`, never empty.
	private func normalized(_ source: String) -> String {
		source.hasPrefix("=") ? String(source.dropFirst()) : source
	}
}
