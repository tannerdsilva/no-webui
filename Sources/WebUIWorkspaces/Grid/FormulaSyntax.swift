// the formula language: tokens, the ast, the lexer and the parser (d14).
//
// the grammar is a spreadsheet's, pruned to what a lazy engine can evaluate
// without a locale or a date system:
//
//     expression  comparison
//     comparison  concat (("="|"<>"|"<"|"<="|">"|">=") concat)*
//     concat      additive ("&" additive)*
//     additive    multiplicative (("+"|"-") multiplicative)*
//     multiplic.  power (("*"|"/") power)*
//     power       unary ("^" power)?              right-associative
//     unary       ("-"|"+") unary | postfix
//     postfix     primary ("%")?
//     primary     number | text | reference (":" reference)? | name "(" args ")" | "(" expression ")" | TRUE | FALSE
//
// ranges are a primary, not an operator: `A1:B2` is one node, so a function
// receives the block it needs instead of a pair of points it must re-infer.
//
// every failure is a ``FormulaParseError`` with a character offset. the offset
// is what the sheet's status line shows, so the parser never throws a bare
// `nil` a caller cannot explain.

// MARK: - operators

/// a prefix operator.
public enum UnaryOperator: UInt8, Sendable, Hashable {
	/// unary plus; a no-op that still coerces.
	case plus = 0
	/// unary minus.
	case minus = 1
	/// the postfix percent sign: `50%` is `0.5`.
	case percent = 2

	/// the source spelling.
	public var spelling: String {
		switch self {
			case .plus: return "+"
			case .minus: return "-"
			case .percent: return "%"
		}
	}
}

/// an infix operator.
public enum BinaryOperator: UInt8, Sendable, Hashable {
	/// `+`.
	case add = 0
	/// `-`.
	case subtract = 1
	/// `*`.
	case multiply = 2
	/// `/`.
	case divide = 3
	/// `^`, integer exponents only (documented in ``FormulaEvaluator``).
	case power = 4
	/// `&`, text concatenation.
	case concatenate = 5
	/// `=`.
	case equal = 6
	/// `<>`.
	case notEqual = 7
	/// `<`.
	case less = 8
	/// `<=`.
	case lessEqual = 9
	/// `>`.
	case greater = 10
	/// `>=`.
	case greaterEqual = 11

	/// the source spelling.
	public var spelling: String {
		switch self {
			case .add: return "+"
			case .subtract: return "-"
			case .multiply: return "*"
			case .divide: return "/"
			case .power: return "^"
			case .concatenate: return "&"
			case .equal: return "="
			case .notEqual: return "<>"
			case .less: return "<"
			case .lessEqual: return "<="
			case .greater: return ">"
			case .greaterEqual: return ">="
		}
	}
}

// MARK: - the ast

/// one formula expression.
///
/// the recursive cases are indirect: a binary node's payload is a
/// compiler-managed box, so `add(lhs, rhs)` does not have infinite inline
/// size. the public type is a value — no identity, no reference semantics.
public indirect enum FormulaExpr: Sendable, Hashable {
	/// a numeric literal.
	case number(Double)
	/// a text literal (quotes already unescaped).
	case text(String)
	/// a boolean literal.
	case boolean(Bool)
	/// one cell.
	case reference(CellReference)
	/// a rectangular block.
	case range(CellReference, CellReference)
	/// a prefix operator.
	case unary(UnaryOperator, FormulaExpr)
	/// an infix operator.
	case binary(BinaryOperator, FormulaExpr, FormulaExpr)
	/// a function call; the name is upper-cased by the parser.
	case call(String, [FormulaExpr])
	/// a bare name that is not a call (`SUM` with no parentheses); the
	/// evaluator answers `#NAME?`.
	case name(String)

	/// every cell and block the expression reads, flattened to addresses.
	///
	/// the graph needs the dependency set without walking the ast a second
	/// time; a block contributes each of its addresses, which is why the
	/// caller can bound the expansion.
	public func referencedAddresses(limit: Int = 65_536) -> [CellAddress] {
		var result: [CellAddress] = []
		collectReferences(into: &result, limit: limit)
		return result
	}

	private func collectReferences(into result: inout [CellAddress], limit: Int) {
		switch self {
			case .reference(let reference):
				result.append(reference.address)
			case .range(let start, let end):
				let range = CellRange(start: start.address, end: end.address)
				guard range.count <= limit else { return }
				result.append(contentsOf: range.addresses())
			case .unary(_, let operand):
				operand.collectReferences(into: &result, limit: limit)
			case .binary(_, let lhs, let rhs):
				lhs.collectReferences(into: &result, limit: limit)
				rhs.collectReferences(into: &result, limit: limit)
			case .call(_, let arguments):
				for argument in arguments { argument.collectReferences(into: &result, limit: limit) }
			case .number, .text, .boolean, .name:
				break
		}
	}
}

// MARK: - errors

/// a formula the lexer or parser refused.
public struct FormulaParseError: Error, Sendable, Equatable, CustomStringConvertible {
	/// the character offset the failure was found at.
	public let offset: Int
	/// the human-readable reason.
	public let message: String

	public init(offset: Int, message: String) {
		self.offset = offset
		self.message = message
	}

	public var description: String { message + " at " + String(offset) }
}

// MARK: - tokens

/// one lexical token.
enum FormulaToken: Sendable, Equatable {
	case number(Double)
	case text(String)
	case reference(CellReference)
	case identifier(String)
	case plus
	case minus
	case star
	case slash
	case caret
	case percent
	case ampersand
	case equal
	case notEqual
	case less
	case lessEqual
	case greater
	case greaterEqual
	case leftParen
	case rightParen
	case comma
	case colon
	case end
}

// MARK: - the lexer

/// turns formula source into tokens. ascii operators, unicode text.
struct FormulaLexer {
	private let characters: [Character]
	private var index = 0

	init(_ source: String) {
		characters = Array(source)
	}

	mutating func tokenize() throws -> [FormulaToken] {
		var tokens: [FormulaToken] = []
		while true {
			let token = try next()
			tokens.append(token)
			if token == .end { return tokens }
		}
	}

	private mutating func next() throws -> FormulaToken {
		skipWhitespace()
		guard index < characters.count else { return .end }
		let character = characters[index]
		switch character {
			case "+": index += 1; return .plus
			case "-": index += 1; return .minus
			case "*": index += 1; return .star
			case "/": index += 1; return .slash
			case "^": index += 1; return .caret
			case "%": index += 1; return .percent
			case "&": index += 1; return .ampersand
			case "(": index += 1; return .leftParen
			case ")": index += 1; return .rightParen
			case ",": index += 1; return .comma
			case ":": index += 1; return .colon
			case "=": index += 1; return .equal
			case "<":
				index += 1
				if index < characters.count, characters[index] == ">" { index += 1; return .notEqual }
				if index < characters.count, characters[index] == "=" { index += 1; return .lessEqual }
				return .less
			case ">":
				index += 1
				if index < characters.count, characters[index] == "=" { index += 1; return .greaterEqual }
				return .greater
			case "\"":
				return try text()
			case "$":
				return try reference()
			default:
				if character.isNumber || (character == "." && index + 1 < characters.count && characters[index + 1].isNumber) {
					return try number()
				}
				if character.isLetter {
					return try identifierOrReference()
				}
				throw FormulaParseError(offset: index, message: "unexpected character '" + String(character) + "'")
		}
	}

	private mutating func skipWhitespace() {
		while index < characters.count, characters[index] == " " || characters[index] == "\t" || characters[index] == "\n" || characters[index] == "\r" {
			index += 1
		}
	}

	private mutating func number() throws -> FormulaToken {
		let start = index
		while index < characters.count, characters[index].isNumber { index += 1 }
		if index < characters.count, characters[index] == "." {
			index += 1
			while index < characters.count, characters[index].isNumber { index += 1 }
		}
		if index < characters.count, characters[index] == "e" || characters[index] == "E" {
			let exponentStart = index
			index += 1
			if index < characters.count, characters[index] == "+" || characters[index] == "-" { index += 1 }
			let digitStart = index
			while index < characters.count, characters[index].isNumber { index += 1 }
			if digitStart == index { index = exponentStart }
		}
		let text = String(characters[start..<index])
		guard let value = Double(text) else {
			throw FormulaParseError(offset: start, message: "invalid number '" + text + "'")
		}
		return .number(value)
	}

	private mutating func text() throws -> FormulaToken {
		let start = index
		index += 1
		var value = ""
		while index < characters.count {
			let character = characters[index]
			if character == "\"" {
				if index + 1 < characters.count, characters[index + 1] == "\"" {
					value.append("\"")
					index += 2
					continue
				}
				index += 1
				return .text(value)
			}
			value.append(character)
			index += 1
		}
		throw FormulaParseError(offset: start, message: "unterminated text literal")
	}

	private mutating func reference() throws -> FormulaToken {
		let start = index
		index += 1
		guard let reference = readReferenceBody(columnAbsolute: true) else {
			throw FormulaParseError(offset: start, message: "invalid reference")
		}
		return .reference(reference)
	}

	private mutating func identifierOrReference() throws -> FormulaToken {
		let start = index
		var letters = ""
		while index < characters.count, characters[index].isLetter {
			letters.append(characters[index])
			index += 1
		}
		// a letter run followed by a digit (or `$` + digit) is a cell reference
		let next = index < characters.count ? characters[index] : "\0"
		if next.isNumber || (next == "$" && index + 1 < characters.count && characters[index + 1].isNumber) {
			index = start
			guard let reference = readReferenceBody(columnAbsolute: false) else {
				throw FormulaParseError(offset: start, message: "invalid reference")
			}
			return .reference(reference)
		}
		return .identifier(letters.uppercased())
	}

	/// read `letters [ "$" ] digits`, with the leading `$` already consumed
	/// when `columnAbsolute` is true.
	private mutating func readReferenceBody(columnAbsolute: Bool) -> CellReference? {
		let letterStart = index
		while index < characters.count, characters[index].isLetter { index += 1 }
		guard index > letterStart else { return nil }
		let column = CellAddress.columnIndex(String(characters[letterStart..<index]))
		guard let column else { return nil }
		var rowAbsolute = false
		if index < characters.count, characters[index] == "$" {
			rowAbsolute = true
			index += 1
		}
		let digitStart = index
		while index < characters.count, characters[index].isNumber { index += 1 }
		guard index > digitStart, let rowNumber = Int(String(characters[digitStart..<index])), rowNumber >= 1 else {
			return nil
		}
		return CellReference(address: CellAddress(row: rowNumber - 1, column: column),
			columnAbsolute: columnAbsolute, rowAbsolute: rowAbsolute)
	}
}

// MARK: - the parser

/// precedence-climbing parser over ``FormulaToken``.
struct FormulaParser {

	/// the deepest nesting the parser will descend to before refusing a
	/// formula; bounded so a pathological formula cannot overflow the wasm
	/// client's small stack.
	public static let maxDepth = 128

	private let tokens: [FormulaToken]
	private var index = 0

	init(_ tokens: [FormulaToken]) {
		self.tokens = tokens
	}

	/// parse a complete formula; `nil`-free or it throws.
	static func parse(_ source: String) throws -> FormulaExpr {
		var lexer = FormulaLexer(source)
		let tokens = try lexer.tokenize()
		var parser = FormulaParser(tokens)
		// a leading `=` is the spelling a cell editor shows; the store keeps
		// the source without it, but accepting both keeps a pasted `=A1+1`
		// working.
		if parser.peek() == .equal { parser.index += 1 }
		let expression = try parser.expression()
		guard parser.peek() == .end else {
			throw FormulaParseError(offset: parser.index, message: "unexpected token after expression")
		}
		return expression
	}

	private func peek() -> FormulaToken? {
		index < tokens.count ? tokens[index] : nil
	}

	private mutating func match(_ token: FormulaToken) -> Bool {
		guard peek() == token else { return false }
		index += 1
		return true
	}

	/// refuse to descend past ``maxDepth``; the offset is the parser's
	/// current token, so the status line points at the deep nest.
	private func checkDepth(_ depth: Int) throws {
		if depth >= Self.maxDepth {
			throw FormulaParseError(offset: index, message: "formula nesting exceeds maximum depth (\(Self.maxDepth))")
		}
	}

	private mutating func expression(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		return try comparison(depth: depth + 1)
	}

	private mutating func comparison(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		var left = try concatenation(depth: depth + 1)
		while let token = peek() {
			let op: BinaryOperator
			switch token {
				case .equal: op = .equal
				case .notEqual: op = .notEqual
				case .less: op = .less
				case .lessEqual: op = .lessEqual
				case .greater: op = .greater
				case .greaterEqual: op = .greaterEqual
				default: return left
			}
			index += 1
			let right = try concatenation(depth: depth + 1)
			left = .binary(op, left, right)
		}
		return left
	}

	private mutating func concatenation(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		var left = try additive(depth: depth + 1)
		while peek() == .ampersand {
			index += 1
			let right = try additive(depth: depth + 1)
			left = .binary(.concatenate, left, right)
		}
		return left
	}

	private mutating func additive(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		var left = try multiplicative(depth: depth + 1)
		while let token = peek(), token == .plus || token == .minus {
			index += 1
			let right = try multiplicative(depth: depth + 1)
			left = .binary(token == .plus ? .add : .subtract, left, right)
		}
		return left
	}

	private mutating func multiplicative(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		var left = try power(depth: depth + 1)
		while let token = peek(), token == .star || token == .slash {
			index += 1
			let right = try power(depth: depth + 1)
			left = .binary(token == .star ? .multiply : .divide, left, right)
		}
		return left
	}

	private mutating func power(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		let base = try unary(depth: depth + 1)
		if peek() == .caret {
			index += 1
			let exponent = try power(depth: depth + 1)
			return .binary(.power, base, exponent)
		}
		return base
	}

	private mutating func unary(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		if peek() == .minus {
			index += 1
			return .unary(.minus, try unary(depth: depth + 1))
		}
		if peek() == .plus {
			index += 1
			return .unary(.plus, try unary(depth: depth + 1))
		}
		return try postfix(depth: depth + 1)
	}

	private mutating func postfix(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		var value = try primary(depth: depth + 1)
		while peek() == .percent {
			index += 1
			value = .unary(.percent, value)
		}
		return value
	}

	private mutating func primary(depth: Int = 0) throws -> FormulaExpr {
		try checkDepth(depth)
		guard let token = peek() else {
			throw FormulaParseError(offset: index, message: "unexpected end of formula")
		}
		switch token {
			case .number(let value):
				index += 1
				return .number(value)
			case .text(let value):
				index += 1
				return .text(value)
			case .reference(let reference):
				index += 1
				if peek() == .colon {
					index += 1
					guard case .reference(let end)? = peek() else {
						throw FormulaParseError(offset: index, message: "expected a reference after ':'")
					}
					index += 1
					return .range(reference, end)
				}
				return .reference(reference)
			case .identifier(let name):
				index += 1
				if peek() == .leftParen {
					index += 1
					var arguments: [FormulaExpr] = []
					if peek() != .rightParen {
						while true {
							arguments.append(try expression(depth: depth + 1))
							if peek() == .comma { index += 1; continue }
							break
						}
					}
					guard match(.rightParen) else {
						throw FormulaParseError(offset: index, message: "expected ')' after arguments")
					}
					return .call(name, arguments)
				}
				if name == "TRUE" { return .boolean(true) }
				if name == "FALSE" { return .boolean(false) }
				return .name(name)
			case .leftParen:
				index += 1
				let value = try expression(depth: depth + 1)
				guard match(.rightParen) else {
					throw FormulaParseError(offset: index, message: "expected ')'")
				}
				return value
			default:
				throw FormulaParseError(offset: index, message: "unexpected token")
		}
	}
}
