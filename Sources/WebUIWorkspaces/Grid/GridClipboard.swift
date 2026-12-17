// excel-compatible tabular text in and out (d14).
//
// the clipboard's contract is the one a user checks by pasting into excel:
// cells in a row separated by a tab (or a comma for csv), rows by a newline,
// and any cell that itself contains a separator, a quote or a newline wrapped
// in double quotes with its quotes doubled. the parser is the exact inverse —
// including the case that matters most in practice, a quoted cell holding a
// newline, which a naive `split("\n")` destroys.
//
// the encoder writes a formula cell as its source (`=A1+1`), not its value:
// that is what excel puts on the clipboard for a copied range, and it is what
// makes a copy/paste round-trip preserve the document rather than flattening
// it to numbers.
//
// neither direction uses Foundation: the scanner is a character state machine
// and the number test is `Double.init(String)`, both stdlib.

// MARK: - GridClipboard

/// the sheet's tabular text codec.
public enum GridClipboard {

	/// one delimiter set: a field separator and a row separator.
	public enum Format: Sendable {
		/// tab-separated, `\n` rows — excel's clipboard format.
		case tsv
		/// comma-separated, `\n` rows — rfc 4180's shape.
		case csv

		/// the field separator.
		public var delimiter: Character {
			switch self {
				case .tsv: return "\t"
				case .csv: return ","
			}
		}
	}

	// MARK: - encoding

	/// encode a block of display strings.
	public static func encode(_ rows: [[String]], as format: Format) -> String {
		var lines: [String] = []
		lines.reserveCapacity(rows.count)
		for row in rows {
			var fields: [String] = []
			fields.reserveCapacity(row.count)
			for field in row { fields.append(quote(field, delimiter: format.delimiter)) }
			lines.append(fields.joined(separator: String(format.delimiter)))
		}
		return lines.joined(separator: "\n")
	}

	/// encode a block of values through ``CellValue/displayText``.
	public static func encode(_ rows: [[CellValue]], as format: Format) -> String {
		encode(rows.map { row in row.map { $0.displayText } }, as: format)
	}

	/// encode a block of stored cells: a formula cell as `=source`, a literal
	/// as its displayed value.
	public static func encode(_ cells: [[SparseCellStore.Cell]], as format: Format) -> String {
		encode(cells.map { row in
			row.map { cell in
				if let formula = cell.formula { return "=" + formula }
				return cell.value.displayText
			}
		}, as: format)
	}

	/// wrap one field when it needs it.
	///
	/// a field is quoted when it contains the delimiter, a quote, a carriage
	/// return or a newline. an empty field needs no quotes.
	public static func quote(_ field: String, delimiter: Character) -> String {
		let needsQuoting = field.contains(delimiter) || field.contains("\"")
			|| field.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" })
		guard needsQuoting else { return field }
		var escaped = "\""
		for character in field {
			if character == "\"" { escaped.append("\"") }
			escaped.append(character)
		}
		escaped.append("\"")
		return escaped
	}

	// MARK: - decoding

	/// parse tab-separated text into raw field strings.
	public static func parseTSV(_ text: String) -> [[String]] {
		parse(text, delimiter: "\t")
	}

	/// parse comma-separated text into raw field strings.
	public static func parseCSV(_ text: String) -> [[String]] {
		parse(text, delimiter: ",")
	}

	/// parse `text`, splitting fields on `delimiter` and rows on an unquoted
	/// newline (a `\r\n` pair counts once).
	///
	/// quoting is the inverse of ``quote(_:delimiter:)``: inside quotes a
	/// doubled quote is one quote and every other character is literal. a
	/// trailing row break does not produce a final empty row, so
	/// `"a\tb\n"` parses as one row — the shape a copy from excel actually
	/// leaves on the clipboard.
	public static func parse(_ text: String, delimiter: Character) -> [[String]] {
		var rows: [[String]] = []
		var row: [String] = []
		var field = ""
		var quoted = false
		var index = text.startIndex
		var sawField = false

		func endField() {
			row.append(field)
			field = ""
			sawField = true
		}
		func endRow() {
			endField()
			rows.append(row)
			row = []
			sawField = false
		}

		while index < text.endIndex {
			let character = text[index]
			if quoted {
				if character == "\"" {
					let next = text.index(after: index)
					if next < text.endIndex, text[next] == "\"" {
						field.append("\"")
						index = text.index(after: next)
						continue
					}
					quoted = false
					index = text.index(after: index)
					continue
				}
				field.append(character)
				index = text.index(after: index)
				continue
			}
			switch character {
				case "\"":
					quoted = true
					sawField = true
					index = text.index(after: index)
				case delimiter:
					endField()
					index = text.index(after: index)
				case "\n":
					endRow()
					index = text.index(after: index)
				case "\r\n":
					// swift folds cr+lf into one grapheme, so the pair arrives
					// as a single Character and must be one row break.
					endRow()
					index = text.index(after: index)
				case "\r":
					let next = text.index(after: index)
					if next < text.endIndex, text[next] == "\n" { index = next }
					endRow()
					index = text.index(after: index)
				default:
					field.append(character)
					sawField = true
					index = text.index(after: index)
			}
		}
		if sawField || !field.isEmpty || !row.isEmpty {
			endField()
			rows.append(row)
		}
		return rows
	}

	// MARK: - typed cells

	/// the value a pasted field denotes.
	///
	/// an empty field denotes no value (`.empty`); a field beginning with `=`
	/// is a formula (kept as source, evaluated by the engine); a leading
	/// apostrophe forces text (so `"'"` spells explicit empty text); a finite
	/// number is a number; `TRUE`/`FALSE` are booleans; everything else is
	/// text. this is the coercion excel applies on paste, minus locale.
	public static func value(for field: String) -> (value: CellValue, formula: String?) {
		if field.isEmpty { return (.empty, nil) }
		if field.hasPrefix("=") {
			return (.empty, String(field.dropFirst()))
		}
		if field.hasPrefix("'") {
			return (.text(String(field.dropFirst())), nil)
		}
		if let number = Double(field), number.isFinite {
			return (.number(number), nil)
		}
		if field == "TRUE" { return (.boolean(true), nil) }
		if field == "FALSE" { return (.boolean(false), nil) }
		return (.text(field), nil)
	}
}
