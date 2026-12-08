import Foundation
import Testing
import WebUICanvas
import WebUIWire
import WebUIWorkspaces

// the d21 accessibility shadow trees.
//
// the claim is arithmetic, so the tests are arithmetic too: the mirror's rows
// and cells are the resolved frame's rows and columns, its aria indices are the
// frame's indices plus one (ARIA is one-based), and the text in each cell is
// the text the renderer drew. a mirror that silently dropped a row, or a
// scrolled frame whose mirror kept the old window, fails here rather than in a
// browser.

@Suite("d21 accessibility mirrors")
struct A11yMirrorTests {

	private func seededSheet() -> SheetModel {
		var model = SheetModel(rows: SheetsLite.rows, columns: SheetsLite.columns)
		SheetsLite.seed(&model)
		return model
	}

	// MARK: - grid

	@Test("the grid mirror's window is the resolved frame's window")
	func gridWindowMatchesFrame() {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let counts = GridA11yMirror.windowCounts(frame)
		let mirror = GridA11yMirror.mirror(frame, label: "SheetsLite spreadsheet", selection: model.selection)

		#expect(mirror.root.role == .grid)
		#expect(mirror.root.rowCount == SheetsLite.rows)
		#expect(mirror.root.columnCount == SheetsLite.columns)
		#expect(mirror.root.children.count == counts.rows)
		#expect(counts.cells == counts.rows * counts.columns)
		for (index, row) in mirror.root.children.enumerated() {
			#expect(row.role == .row)
			#expect(row.row == frame.rows[index].index + 1)
			#expect(row.children.count == counts.columns)
			for (columnIndex, cell) in row.children.enumerated() {
				#expect(cell.role == .gridcell)
				#expect(cell.column == frame.columns[columnIndex].index + 1)
			}
		}
		// the text is the renderer's text, not a second lookup
		for cell in frame.cells {
			let row = mirror.root.children.first { $0.row == cell.row + 1 }
			let mirrored = row?.children.first { $0.column == cell.column + 1 }
			#expect(mirrored?.text == cell.text)
		}
		print("d21 grid mirror: \(counts.rows) rows × \(counts.columns) columns = \(counts.cells) cells, \(counts.populated) populated")
	}

	@Test("scrolling moves the mirror's window with the canvas")
	func gridWindowFollowsScroll() {
		var model = seededSheet()
		model.scrollTo(row: 500_000)
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, selection: model.selection)
		let firstDataRow = frame.rows.first { !$0.frozen }
		#expect(firstDataRow != nil)
		#expect(mirror.root.children.contains { $0.row == (firstDataRow?.index ?? -1) + 1 })
		#expect(!mirror.root.children.contains { $0.row == 2 })
		print("d21 scrolled mirror: first row aria-rowindex \(firstDataRow.map { $0.index + 1 } ?? -1), \(mirror.root.children.count) rows")
	}

	@Test("the selection's anchor is the mirror's active cell")
	func gridActiveCell() {
		var model = seededSheet()
		model.selection.select(CellAddress(row: 3, column: 0))
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, selection: model.selection)
		#expect(mirror.activeKey == "r4c1")
		let active = mirror.root.children
			.flatMap { $0.children }
			.filter { $0.active }
		#expect(active.count == 1)
		#expect(active.first?.column == 1)
		#expect(active.first?.text == "R-003")
	}

	@Test("the grid fallback markup carries the aria row/column vocabulary")
	func gridMarkup() {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let markup = GridA11yMirror.mirror(frame, label: "SheetsLite spreadsheet", selection: model.selection).markup
		#expect(markup.contains("role=\"grid\""))
		#expect(markup.contains("aria-rowcount=\"1000000\""))
		#expect(markup.contains("aria-colcount=\"100\""))
		#expect(markup.contains("aria-rowindex=\"1\""))
		#expect(markup.contains("aria-colindex=\"1\""))
		#expect(markup.contains("aria-hidden=\"false\""))
		#expect(markup.contains(">Region<"))
		#expect(markup.contains("aria-activedescendant="))
	}

	@Test("cell text is escaped in the fallback markup and quoted in the flush json")
	func gridEscaping() {
		var model = SheetModel(rows: 8, columns: 4)
		model.engine.setValue(.text("<script>alert(\"x\")</script>"), at: CellAddress(row: 0, column: 0))
		let frame = model.resolve(width: 400, height: 200)
		let mirror = GridA11yMirror.mirror(frame)
		#expect(!mirror.markup.contains("<script>"))
		#expect(mirror.markup.contains("&lt;script&gt;"))
		// the json payload is applied with textContent, never innerHTML, so it
		// may carry the literal text; the markup is the escaping surface.
		let parsed = try? JSONValue.parse(mirror.json)
		var roundTripped = false
		if case .object(let root)? = parsed, case .array(let rows)? = root["children"],
			case .object(let firstRow)? = rows.first, case .array(let cells)? = firstRow["children"],
			case .object(let firstCell)? = cells.first, case .string(let text)? = firstCell["text"] {
			roundTripped = text == "<script>alert(\"x\")</script>"
		}
		#expect(roundTripped)
	}

	// MARK: - document

	@Test("the document mirror exposes headings, paragraphs, a list and the code block")
	func documentRoles() {
		let document = DocsLite.seedDocument()
		let snapshot = document.snapshot()
		let mirror = DocA11yMirror.mirror(snapshot, label: "DocsLite editor")
		#expect(mirror.root.role == .document)
		#expect(mirror.root.children.count == snapshot.blocks.count - 2) // three list items fold into one list
		let roles = mirror.root.children.map { $0.role }
		#expect(roles.filter { $0 == .heading }.count == 2)
		#expect(roles.filter { $0 == .paragraph }.count == 3)
		#expect(roles.filter { $0 == .list }.count == 1)
		#expect(roles.filter { $0 == .listItem }.count == 0) // nested inside the list
		#expect(roles.filter { $0 == .blockquote }.count == 1)
		#expect(roles.filter { $0 == .code }.count == 1)
		let list = mirror.root.children.first { $0.role == .list }
		#expect(list?.children.count == 3)
		#expect(list?.children.allSatisfy { $0.role == .listItem } == true)
		let headings = mirror.root.children.filter { $0.role == .heading }
		#expect(headings.compactMap(\.level) == [1, 2])
		#expect(mirror.root.children.first?.children.isEmpty == false)
		print("d21 document mirror: \(mirror.root.children.count) blocks, \(mirror.root.children.flatMap { $0.children }.count) inline runs")
	}

	@Test("inline runs keep their marks as separate text nodes")
	func documentInlineRuns() {
		let document = DocsLite.seedDocument()
		let snapshot = document.snapshot()
		let mirror = DocA11yMirror.mirror(snapshot)
		var runs: [CanvasA11yMirror.Node] = []
		func collect(_ node: CanvasA11yMirror.Node) {
			if node.role == .text { runs.append(node) }
			for child in node.children { collect(child) }
		}
		for block in mirror.root.children { collect(block) }
		#expect(!runs.isEmpty)
		#expect(runs.allSatisfy { $0.role == .text })
		#expect(runs.contains { $0.text == "never round-trips" })
		#expect(runs.contains { $0.text == "DocStep" })
		let markup = mirror.markup
		#expect(markup.contains("role=\"document\""))
		#expect(markup.contains("role=\"heading\""))
		#expect(markup.contains("aria-level=\"1\""))
		#expect(markup.contains("role=\"paragraph\""))
		#expect(markup.contains("role=\"text\""))
	}

	@Test("heading levels map one-to-one")
	func headingLevels() {
		#expect(DocA11yMirror.headingLevel(.heading1) == 1)
		#expect(DocA11yMirror.headingLevel(.heading6) == 6)
		#expect(DocA11yMirror.headingLevel(.paragraph) == 1)
	}
}
