// SheetsLite: the d14 proof document (d14).
//
// one sheet, a million rows by a hundred columns, a frozen header row and a
// frozen first column, a 200-row live table whose totals and statuses are
// formulas, and the F column reserved for the ten-thousand-cell cascade the
// worker computes. the body is markup — ten nodes — and every cell after
// mount is a display-list primitive, not a DOM node.
//
// the seed is here, in the library, rather than in the island, for the same
// reason CanvaLite's body is: the server-rendered fallback and the mounted
// artifact must be the same document, and a test can seed the same sheet
// without a browser.

import WebUICanvas
import WebUIWire

// MARK: - SheetsLite

/// the proof sheet's document, seed and chrome.
public enum SheetsLite {

	/// the island's capability name and asset alias stem.
	public static let islandName = "workspaces"

	/// the sheet's address space.
	public static let rows = 1_000_000
	/// the sheet's address space.
	public static let columns = 100

	/// how many table rows the seed populates with formulas.
	public static let tableRows = 200

	// MARK: - seeding

	/// seed the demo table: a header, `tableRows` rows of literals, and two
	/// formulas per row (a total and a status).
	///
	/// the formulas are real graph edges, so editing a Units cell recomputes
	/// its row's Total and Status through the same dirty dag the worker uses.
	/// they are evaluated inline at seed time because four hundred cells is
	/// well under the session's inline threshold — the worker is for cascades,
	/// not for every keystroke.
	public static func seed(_ model: inout SheetModel, tableRows: Int = tableRows) {
		var geometry = model.geometry
		geometry.columnWidths = [0: 150, 1: 96, 2: 104, 3: 128, 4: 116, 5: 120]
		geometry.frozenRows = 1
		geometry.frozenColumns = 1
		model.geometry = geometry

		let headers = ["Region", "Units", "Price", "Total", "Status", "Chain"]
		for (column, title) in headers.enumerated() {
			model.engine.setValue(.text(title), at: CellAddress(row: 0, column: column))
		}

		for row in 1...max(1, tableRows) {
			let units = Double(5 + (row * 37) % 97)
			let price = 9.5 + Double(row % 23) * 2.5
			model.engine.setValue(.text("R-" + padded(row)), at: CellAddress(row: row, column: 0))
			model.engine.setValue(.number(units), at: CellAddress(row: row, column: 1))
			model.engine.setValue(.number(price), at: CellAddress(row: row, column: 2))
			model.engine.setFormula("=B\(row + 1)*C\(row + 1)", at: CellAddress(row: row, column: 3))
			model.engine.setFormula("=IF(D\(row + 1)>1500,\"OK\",\"REVIEW\")", at: CellAddress(row: row, column: 4))
		}
		model.engine.evaluateDirty()
		model.selection.select(CellAddress(row: 1, column: 0))
		model.setScroll(rowPixels: 0, columnPixels: 0)
	}

	/// `7` → `007`; a stable three-digit row label.
	private static func padded(_ value: Int) -> String {
		var text = String(value)
		while text.count < 3 { text = "0" + text }
		return text
	}

	// MARK: - the document

	/// the region body: a toolbar, the canvas surface and a status line.
	///
	/// ten elements, one of them the canvas. the sheet's 1M rows exist only in
	/// the display list.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		let config = SheetsLiteConfig.decode(input)
		return Div(class: "sheet") {
			Div(class: "sheet__bar") {
				Element(.span, [.class(ClassName("sheet__title"))]) { Text("SheetsLite") }
				Element(.span, [
					.class(ClassName("sheet__meta")),
					.custom(name: "data-sheet-rows", value: String(config.rows)),
					.custom(name: "data-sheet-columns", value: String(config.columns)),
				]) { Text(rowsLabel(config.rows) + " × " + String(config.columns) + " columns") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "scroll-top"),
					.type("button"),
				]) { Text("Top") }
				Element(.button, [
					.class(ClassName("button button--ghost button--sm")),
					.custom(name: "data-gfx-action", value: "scroll-bottom"),
					.type("button"),
				]) { Text("Bottom") }
			}
			Div(class: "sheet__surface") {
				Element(.canvas, [
					.class(ClassName("sheet__canvas")),
					.data(name: "webui-gfx", value: "sheet"),
					.custom(name: "data-gfx-island", value: islandName),
					.tabindex(0),
					.role(.img),
					.aria([.label("SheetsLite spreadsheet, one million rows")]),
				])
			}
			Div(class: "sheet__status") {
				Element(.span, [
					.class(ClassName("sheet__stat")),
					.custom(name: "data-sheet-status", value: "ready"),
				]) { Text("scroll · select · copy") }
				Element(.span, [.class(ClassName("sheet__hint"))]) {
					Text("frozen header · 1,000,000 rows · lazy formula worker")
				}
			}
		}.viewNode
	}

	/// `1000000` → `1,000,000` without a locale formatter.
	static func rowsLabel(_ rows: Int) -> String {
		var digits = Array(String(max(0, rows)))
		var grouped: [Character] = []
		while digits.count > 3 {
			let tail = digits.suffix(3)
			digits.removeLast(3)
			grouped.insert(contentsOf: [","] + Array(tail), at: 0)
		}
		return String(digits) + String(grouped)
	}
}

// MARK: - SheetsLiteConfig

/// the mount input's address space.
public struct SheetsLiteConfig: Sendable {
	/// the requested rows (clamped to the proof sheet's ceiling).
	public var rows: Int
	/// the requested columns.
	public var columns: Int

	public init(rows: Int = SheetsLite.rows, columns: Int = SheetsLite.columns) {
		self.rows = max(1, min(rows, SheetsLite.rows))
		self.columns = max(1, min(columns, SheetsLite.columns))
	}

	/// decode `{"rows":…,"columns":…}`; a malformed input keeps the defaults.
	public static func decode(_ input: String) -> SheetsLiteConfig {
		guard let root = try? JSONValue.parse(input), case .object(let object) = root else {
			return SheetsLiteConfig()
		}
		var config = SheetsLiteConfig()
		if case .number(let rows)? = object["rows"] { config.rows = max(1, min(Int(rows), SheetsLite.rows)) }
		if case .number(let columns)? = object["columns"] { config.columns = max(1, min(Int(columns), SheetsLite.columns)) }
		return config
	}
}
