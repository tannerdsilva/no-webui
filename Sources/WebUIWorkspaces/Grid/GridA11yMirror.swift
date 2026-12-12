import WebUICanvas
import WebUIWire

// the grid's accessibility shadow tree (d21).
//
// the million-row sheet has no cell in the DOM: every row is a display-list
// primitive, and the only element a screen reader can reach is the canvas.
// this builder turns the *resolved frame* — the exact value `GridRenderer`
// just encoded — into the parallel tree assistive tech reads: a `grid` with
// `aria-rowcount`/`aria-colcount`, one `row` per visible row carrying its
// one-based `aria-rowindex`, and one `gridcell` per visible cell carrying its
// one-based `aria-colindex` and the text the renderer drew.
//
// the window is the point. a row outside the frame is not in the mirror, and
// neither is it in the display list, so the two trees describe the same
// visible window by construction rather than by a second scroll calculation
// that could drift from the renderer's.

// MARK: - GridA11yMirror

/// the display-list consumer that mirrors a resolved grid frame.
public enum GridA11yMirror {

	/// the mirror of one frame.
	///
	/// - Parameters:
	///   - frame: the value the renderer encoded.
	///   - label: the grid's accessible name.
	///   - selection: the sheet's selection; its anchor is marked active so the
	///     client shim can point `aria-activedescendant` at the same cell the
	///     canvas draws the selection ring around.
	///   - token: the grid's typed identity. when given, the root's id is its
	///     `domID` and every row and cell derives a token from it, so the
	///     mirror's identities are stable across replicas and re-renders
	///     instead of being respelled from indices.
	public static func mirror(
		_ frame: ResolvedGridFrame,
		label: String = "Spreadsheet",
		selection: GridSelection? = nil,
		token: IDToken? = nil
	) -> CanvasA11yMirror {
		// one flat map keyed by `row << 20 | column` (columns are < 2^20): a
		// nested dictionary would allocate a sub-map per populated row, which
		// is measurable work on the scroll path this mirror sits beside.
		var texts: [Int: String] = [:]
		texts.reserveCapacity(frame.cells.count)
		for cell in frame.cells {
			texts[(cell.row << 20) | cell.column] = cell.text
		}

		let activeRow = selection.map { $0.anchor.row + 1 }
		let activeColumn = selection.map { $0.anchor.column + 1 }

		var rows: [CanvasA11yMirror.Node] = []
		rows.reserveCapacity(frame.rows.count)
		for row in frame.rows {
			let rowToken = token?.child(row.index)
			var cells: [CanvasA11yMirror.Node] = []
			cells.reserveCapacity(frame.columns.count)
			for column in frame.columns {
				let ariaRow = row.index + 1
				let ariaColumn = column.index + 1
				cells.append(CanvasA11yMirror.Node(
					role: .gridcell,
					text: texts[(row.index << 20) | column.index] ?? "",
					column: ariaColumn,
					active: ariaRow == activeRow && ariaColumn == activeColumn,
					key: "r\(ariaRow)c\(ariaColumn)",
					token: rowToken?.child(column.index)
				))
			}
			rows.append(CanvasA11yMirror.Node(role: .row, row: row.index + 1, token: rowToken, children: cells))
		}

		let root = CanvasA11yMirror.Node(
			role: .grid,
			label: label,
			rowCount: frame.contentRows,
			columnCount: frame.contentColumns,
			children: rows
		)
		return CanvasA11yMirror(root: root, token: token)
	}

	/// build the mirror and flush it beside the frame the renderer just sent.
	public static func flush(
		_ frame: ResolvedGridFrame,
		label: String = "Spreadsheet",
		selection: GridSelection? = nil,
		token: IDToken? = nil
	) {
		mirror(frame, label: label, selection: selection, token: token).flush()
	}

	/// the aria row/column counts of one frame, without building the tree —
	/// the arithmetic the audit gate compares against the mirror's DOM.
	public static func windowCounts(_ frame: ResolvedGridFrame) -> (rows: Int, columns: Int, cells: Int, populated: Int) {
		(rows: frame.rows.count, columns: frame.columns.count, cells: frame.rows.count * frame.columns.count, populated: frame.cells.count)
	}
}
