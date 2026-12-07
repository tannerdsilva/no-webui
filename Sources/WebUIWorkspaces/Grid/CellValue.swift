// the grid's value vocabulary (d14).
//
// a cell holds one of five things: nothing, a number, text, a boolean, or a
// formula error. the enum is the whole type system a spreadsheet needs, and
// every consumer — the renderer, the clipboard, the formula evaluator — reads
// it through ``displayText`` so a value cannot look like one thing in a cell
// and another thing on the clipboard.
//
// number formatting is hand-written rather than `String(format:)`: the grid is
// embedded-wasm-clean and Foundation-free, and "0.1 + 0.2 shows 0.3" is a
// spreadsheet's most-observed behaviour, not a locale concern.

// MARK: - FormulaError

/// the errors a formula can produce, with their excel spellings.
public enum FormulaError: UInt8, Sendable, Hashable, CaseIterable {
	/// division by zero.
	case divideByZero = 0
	/// an operand of the wrong type.
	case value = 1
	/// a reference outside the sheet, or a malformed one.
	case reference = 2
	/// an unknown function or name.
	case name = 3
	/// a numeric operation with no number (overflow, sqrt of a negative).
	case number = 4
	/// a dependency cycle.
	case cycle = 5
	/// too many arguments for a function.
	case arity = 6

	/// the excel display string.
	public var displayText: String {
		switch self {
			case .divideByZero: return "#DIV/0!"
			case .value: return "#VALUE!"
			case .reference: return "#REF!"
			case .name: return "#NAME?"
			case .number: return "#NUM!"
			case .cycle: return "#CYCLE!"
			case .arity: return "#N/A"
		}
	}
}

// MARK: - CellValue

/// what one cell holds.
public enum CellValue: Sendable, Hashable {
	/// no value: the cell is empty.
	case empty
	/// a number.
	case number(Double)
	/// a text string.
	case text(String)
	/// a boolean.
	case boolean(Bool)
	/// an error.
	case error(FormulaError)

	/// the string a cell, a clipboard and a formula bar all display.
	public var displayText: String {
		switch self {
			case .empty: return ""
			case .number(let value): return GridNumberFormat.string(from: value)
			case .text(let value): return value
			case .boolean(let value): return value ? "TRUE" : "FALSE"
			case .error(let error): return error.displayText
		}
	}

	/// the value as a number, if it can be one.
	///
	/// booleans coerce (`TRUE` is 1 in arithmetic), and a numeric string
	/// coerces so `="2"+1` is 3 — both are excel's rules, not leniency for
	/// its own sake.
	public var numberValue: Double? {
		switch self {
			case .number(let value): return value
			case .boolean(let value): return value ? 1 : 0
			case .text(let value): return Double(value)
			default: return nil
		}
	}

	/// whether a renderer should right-align the value.
	public var isNumeric: Bool {
		switch self {
			case .number, .boolean: return true
			default: return false
		}
	}

	/// the value as text for concatenation; errors stay errors.
	public var textValue: String? {
		switch self {
			case .empty: return ""
			case .number(let value): return GridNumberFormat.string(from: value)
			case .text(let value): return value
			case .boolean(let value): return value ? "TRUE" : "FALSE"
			case .error: return nil
		}
	}

	/// the error this value carries, if any.
	public var errorValue: FormulaError? {
		if case .error(let error) = self { return error }
		return nil
	}
}

// MARK: - GridNumberFormat

/// the "general" number format: up to 12 significant digits, trailing zeros
/// trimmed, plain decimal inside a spreadsheet's normal range and scientific
/// notation outside it.
public enum GridNumberFormat {
	/// the number of significant digits the formatter keeps.
	public static let significantDigits = 12

	/// format `value` the way a cell shows it.
	public static func string(from value: Double) -> String {
		guard value.isFinite else { return FormulaError.number.displayText }
		if value == 0 { return "0" }
		let negative = value < 0
		let magnitude = abs(value)

		// normalise to [1, 10) and remember the base-10 exponent
		var exponent = 0
		var scaled = magnitude
		while scaled >= 10 {
			scaled /= 10
			exponent += 1
		}
		while scaled < 1 {
			scaled *= 10
			exponent -= 1
		}

		var digits = UInt64((scaled * GridNumberFormat.powerOfTen(significantDigits - 1)).rounded())
		// rounding 9.999… upward can carry into a new digit
		if digits >= UInt64(GridNumberFormat.powerOfTen(significantDigits)) {
			digits /= 10
			exponent += 1
		}
		var digitText = String(digits)
		if digitText.count < significantDigits {
			digitText = String(repeating: "0", count: significantDigits - digitText.count) + digitText
		}

		// scientific notation outside the range a general-format cell shows
		if exponent >= 12 || exponent <= -10 {
			var mantissa = String(digitText.prefix(1))
			var fraction = String(digitText.dropFirst())
			while fraction.hasSuffix("0") { fraction.removeLast() }
			if !fraction.isEmpty { mantissa += "." + fraction }
			let sign = exponent < 0 ? "-" : "+"
			let absolute = exponent < 0 ? -exponent : exponent
			return (negative ? "-" : "") + mantissa + "E" + sign + String(absolute)
		}

		let point = exponent + 1
		var plain: String
		if point <= 0 {
			plain = "0." + String(repeating: "0", count: -point) + digitText
		} else if point >= digitText.count {
			plain = digitText + String(repeating: "0", count: point - digitText.count)
		} else {
			let split = digitText.index(digitText.startIndex, offsetBy: point)
			plain = String(digitText[..<split]) + "." + String(digitText[split...])
		}
		if plain.contains(".") {
			while plain.hasSuffix("0") { plain.removeLast() }
			if plain.hasSuffix(".") { plain.removeLast() }
		}
		return (negative ? "-" : "") + plain
	}

	/// `10^n` for a small non-negative `n`, without a `pow` call.
	private static func powerOfTen(_ exponent: Int) -> Double {
		var value = 1.0
		var remaining = exponent
		while remaining > 0 {
			value *= 10
			remaining -= 1
		}
		return value
	}
}
