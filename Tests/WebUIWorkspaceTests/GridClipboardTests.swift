import Testing
import WebUIWire
import WebUIWorkspaces

// excel-compatible tabular text, both directions.

@Suite("d14 GridClipboard")
struct GridClipboardTests {

	@Test("tsv quotes only what needs it")
	func tsvQuoting() {
		let rows: [[String]] = [
			["a", "b", "c"],
			["tab\there", "line\nbreak", "quote\"inside"],
			["plain", "", " spaced "]
		]
		let text = GridClipboard.encode(rows, as: .tsv)
		#expect(text == "a\tb\tc\n\"tab\there\"\t\"line\nbreak\"\t\"quote\"\"inside\"\nplain\t\t spaced ")
		#expect(GridClipboard.parseTSV(text) == rows)
	}

	@Test("csv round-trips commas, quotes and newlines")
	func csvRoundTrip() {
		let rows: [[String]] = [
			["name", "note", "value"],
			["a,b", "he said \"hi\"", "3"],
			["c", "two\nlines", "4"]
		]
		let text = GridClipboard.encode(rows, as: .csv)
		#expect(text == "name,note,value\n\"a,b\",\"he said \"\"hi\"\"\",3\nc,\"two\nlines\",4")
		#expect(GridClipboard.parseCSV(text) == rows)
	}

	@Test("a trailing row break does not create an empty row")
	func trailingBreak() {
		#expect(GridClipboard.parseTSV("a\tb\n") == [["a", "b"]])
		#expect(GridClipboard.parseCSV("1,2\r\n") == [["1", "2"]])
		#expect(GridClipboard.parseTSV("") == [])
		#expect(GridClipboard.parseTSV("\n") == [[""]])
	}

	@Test("crlf is one row break and cr alone is one too")
	func lineEndings() {
		#expect(GridClipboard.parseTSV("a\r\nb\rc") == [["a"], ["b"], ["c"]])
	}

	@Test("pasted fields coerce like excel")
	func typedFields() {
		#expect(GridClipboard.value(for: "=A1+1").formula == "A1+1")
		#expect(GridClipboard.value(for: "42").value == .number(42))
		#expect(GridClipboard.value(for: "-1.5e2").value == .number(-150))
		#expect(GridClipboard.value(for: "TRUE").value == .boolean(true))
		#expect(GridClipboard.value(for: "FALSE").value == .boolean(false))
		#expect(GridClipboard.value(for: "'=literal").value == .text("=literal"))
		#expect(GridClipboard.value(for: "hello").value == .text("hello"))
		#expect(GridClipboard.value(for: "").value == .empty)
	}

	@Test("non-finite numeric spellings stay text")
	func nonFiniteSpellingsStayText() {
		#expect(GridClipboard.value(for: "inf").value == .text("inf"))
		#expect(GridClipboard.value(for: "nan").value == .text("nan"))
		#expect(GridClipboard.value(for: "1e999").value == .text("1e999"))
		#expect(GridClipboard.value(for: "inf").formula == nil)
	}

	@Test("a blank field is absence and a lone apostrophe is empty text")
	func emptyFieldRoundTrip() {
		#expect(GridClipboard.value(for: "").value == .empty)
		#expect(GridClipboard.value(for: "").formula == nil)
		#expect(GridClipboard.value(for: "'").value == .text(""))
		#expect(GridClipboard.value(for: "'").formula == nil)
		let text = GridClipboard.encode([["", "'"]], as: .tsv)
		#expect(Array(text.utf8) == [9, 39])
		let parsed = GridClipboard.parseTSV(text)
		#expect(parsed == [["", "'"]])
		#expect(GridClipboard.value(for: parsed[0][0]).value == .empty)
		#expect(GridClipboard.value(for: parsed[0][1]).value == .text(""))
	}

	@Test("a stored cell copies its formula source")
	func formulaSources() {
		let cells: [[SparseCellStore.Cell]] = [[
			SparseCellStore.Cell(value: .number(3), formula: "A1+2"),
			SparseCellStore.Cell(value: .text("x"))
		]]
		#expect(GridClipboard.encode(cells, as: .tsv) == "=A1+2\tx")
	}

	@Test("a quoted newline survives an encode/parse round trip through the sheet")
	func sheetRoundTrip() {
		var session = SheetSession(rows: 100, columns: 10)
		let request = """
		{"op":"paste","row":2,"column":1,"text":"1\\t\\"two\\nlines\\"\\t=SUM(A1:A2)\\n4\\t5\\t6"}
		"""
		let response = session.handleCall(request)
		#expect(!response.contains("\"error\""))
		let copied = session.handleCall("{\"op\":\"tsv\",\"row\":2,\"column\":1,\"rows\":2,\"columns\":3}")
		#expect(copied.contains("two\\nlines") || copied.contains("two\nlines"))
		let parsed = try? JSONValue.parse(copied)
		if case .object(let object)? = parsed, case .string(let text)? = object["text"] {
			#expect(GridClipboard.parseTSV(text)[1] == ["4", "5", "6"])
		} else {
			Issue.record("no text in clipboard response: \(copied)")
		}
	}
}