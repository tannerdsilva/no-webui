import Testing
import WebUI
import WebUIServer
import WebUIDesignSystem
import WebUIWorkspaces

// the region claims, measured: a selection move on a 14 × 6 sheet table ships
// the moved cells instead of the whole table, and a data-sheet tab switch
// ships its single root region instead of per-cell fragments.
//
// measured on the fixtures below (14 × 6 wired sheet, 14 × 4 data sheet):
//   sheet table   static 7 106 B / wired 8 500 B (the whole table)
//   same-row move 2 cell fragments, 205 B
//   cross-row move (row 0 → row 1) 2 cell fragments, 205 B
//   data sheet    root 4 016 B; new tab switch 1 root fragment, 4 016 B
//   old shape     per-cell regions: 57 fragments (56 cells + root), 8 890 B
//                 (56 cell fragments alone: 3 978 B)

private func wiredSheet(_ session: SheetSession, selected: CellAddress) -> String {
	let router = EventRouter()
	let context = RenderContext(router: router)
	return RenderContext.$current.withValue(context) {
		WebUISheetTable(id: "grid", session: session, rows: 0..<14, columns: 0..<6, selected: selected)
			.onSelect { _, _ in .fragments([]) }
			.markup.html
	}
}

private func wideSession() -> SheetSession {
	var session = SheetSession(rows: 14, columns: 6)
	for row in 0..<14 {
		for column in 0..<6 {
			session.model.engine.setValue(.text("value-r\(row)-c\(column)"), at: CellAddress(row: row, column: column))
		}
	}
	session.model.selection.select(CellAddress(row: 0, column: 0))
	return session
}

private func shippedBytes(_ patch: RenderPatch) -> Int {
	patch.changed.reduce(0) { $0 + $1.html.utf8.count }
}

private func tableHTML(cells: [WebUIDataSheet.Cell]) -> String {
	WebUIDataSheet(cells: cells).markup.html
}

/// the pre-slice sheet markup: the same bytes with each cell's `sheet.cell`
/// token id back on the cell div, so the old diff can be measured beside the new.
private func withSheetCellIDs(_ html: String) -> String {
	let root = IDToken.root.child("data-sheet")
	var out = html
	for row in 0..<14 {
		for column in 0..<4 {
			let a1 = CellAddress(row: row, column: column).a1
			let token = root.child("sheet.cell").child(row).child(column).domID
			out = out.replacingOccurrences(
				of: "data-ref=\"\(a1)\"",
				with: "id=\"\(token)\" data-ref=\"\(a1)\""
			)
		}
	}
	return out
}

private func tabCells(_ prefix: String) -> [WebUIDataSheet.Cell] {
	(0..<14).flatMap { row in
		(0..<4).map { column in
			WebUIDataSheet.Cell(CellAddress(row: row, column: column).a1, "\(prefix)-\(row)c\(column)", num: column == 1, selected: row == 0 && column == 0)
		}
	}
}

private func occurrences(of needle: String, in haystack: String) -> Int {
	haystack.components(separatedBy: needle).count - 1
}

@Suite struct SheetRegionsTests {

	@Test("sheet table: a selection move ships only the two changed cells, not the 14 × 6 table")
	func sheetTableSelectionPatch() throws {
		let session = wideSession()
		let first = wiredSheet(session, selected: CellAddress(row: 0, column: 0))
		let staticHTML = WebUISheetTable(id: "grid", session: session, rows: 0..<14, columns: 0..<6)
			.markup.html
		let firstSnap = RenderSnapshot.derived(fromMarkup: first)

		// same-row move: the active cell's class/aria moves on two cells
		let sameRow = wiredSheet(session, selected: CellAddress(row: 0, column: 1))
		let samePatch = RenderDiffer(previous: firstSnap.baseline)
			.patch(RenderSnapshot.derived(fromMarkup: sameRow))

		// cross-row move (anchor row 0 → row 1): the active cell's class/aria
		// moves on A1 and A2, and nothing else in the table moves
		let nextRow = wiredSheet(session, selected: CellAddress(row: 1, column: 0))
		let rowPatch = RenderDiffer(previous: firstSnap.baseline)
			.patch(RenderSnapshot.derived(fromMarkup: nextRow))

		let root = IDToken(seed: "grid")

		#expect(!samePatch.isFullPage)
		#expect(samePatch.changed.count == 2, "measured \(samePatch.changed.count) fragments")
		#expect(Set(samePatch.changed.map(\.id)) == [
			root.child("cell").child(0).child(0).domID,
			root.child("cell").child(0).child(1).domID,
		])
		#expect(shippedBytes(samePatch) <= 2048, "measured \(shippedBytes(samePatch)) B")

		#expect(!rowPatch.isFullPage)
		#expect(rowPatch.changed.count == 2, "measured \(rowPatch.changed.count) fragments")
		#expect(Set(rowPatch.changed.map(\.id)) == [
			root.child("cell").child(0).child(0).domID,
			root.child("cell").child(1).child(0).domID,
		])
		#expect(shippedBytes(rowPatch) <= 2048, "measured \(shippedBytes(rowPatch)) B")
		// the whole 14 × 6 table is the fallback this replaced
		#expect(shippedBytes(rowPatch) * 5 < first.utf8.count)
		#expect(staticHTML.utf8.count > 5 * shippedBytes(rowPatch))
	}

	@Test("data sheet: a tab switch ships the single root region and no cell ids")
	func dataSheetTabSwitchPatch() throws {
		let root = IDToken.root.child("data-sheet")
		let a = tableHTML(cells: tabCells("tab-a"))
		let b = tableHTML(cells: tabCells("tab-b"))

		#expect(!a.contains(root.child("sheet.cell").child(0).child(0).domID))
		#expect(a.contains("data-ref=\"A1\""))
		#expect(occurrences(of: "data-ref=\"", in: a) == 56)
		#expect(occurrences(of: "id=\"i-", in: a) == 1)

		let snapA = RenderSnapshot.derived(fromMarkup: a)
		let snapB = RenderSnapshot.derived(fromMarkup: b)
		let patch = RenderDiffer(previous: snapA.baseline).patch(snapB)

		#expect(!patch.isFullPage)
		#expect(patch.changed.count == 1)
		#expect(patch.changed.first?.id == root.domID)
		#expect(patch.changed.first?.html == b)
		#expect(shippedBytes(patch) == b.utf8.count)

		// the old shape (cells as regions) measured under the finest policy it
		// needed to ship per-cell fragments: 56 cell fragments + the root.
		let finest = RegionPolicy(coverage: .finest)
		let oldA = RenderSnapshot.derived(fromMarkup: withSheetCellIDs(a), policy: finest)
		let oldB = RenderSnapshot.derived(fromMarkup: withSheetCellIDs(b), policy: finest)
		let oldPatch = RenderDiffer(previous: oldA.baseline, policy: finest).patch(oldB)
		let cellFragments = oldPatch.changed.filter { $0.id != root.domID }
		#expect(cellFragments.count == 56, "measured \(cellFragments.count) cell fragments")
		#expect(shippedBytes(oldPatch) > shippedBytes(patch))
	}
}
