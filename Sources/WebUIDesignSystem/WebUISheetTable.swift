import WebUI
import WebUIWorkspaces

/// the cell-click handler a sheet table answers with: `me` is the table root,
/// `address` the clicked cell.
public typealias SheetCellSelectHandler = @Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome

/// a server-rendered interactive grid view over a ``SheetSession``.
///
/// one region id roots the table: the root div carries `id="{id}"` and one
/// `ControlBinding` decodes the clicked cell's `targetId` into a ``CellAddress``
/// — no per-cell registration, no per-cell fragment region.
public struct WebUISheetTable: View {
	public let id: String
	public let session: SheetSession
	public let rows: Range<Int>
	public let columns: Range<Int>
	/// the highlighted cell; `nil` uses `session.model.selection.anchor`.
	public let selected: CellAddress?
	public var onSelect: SheetCellSelectHandler?

	public init(
		id: String,
		session: SheetSession,
		rows: Range<Int>,
		columns: Range<Int>,
		selected: CellAddress? = nil
	) {
		self.id = id
		self.session = session
		self.rows = rows
		self.columns = columns
		self.selected = selected
		self.onSelect = nil
	}

	/// the fluent handler door (same shape as `WebUITable.onSelect`).
	public func onSelect(_ handler: @escaping SheetCellSelectHandler) -> Self {
		var copy = self
		copy.onSelect = handler
		return copy
	}

	public var body: some View {
		let active = selected ?? session.model.selection.anchor
		let geometry = session.model.geometry
		let rowWindow = rows.clamped(to: 0..<Swift.max(0, geometry.rows))
		let columnWindow = columns.clamped(to: 0..<Swift.max(0, geometry.columns))
		let handler = onSelect
		let binding = handler.map { h in
			ControlBinding(id: ComponentID(seed: id), event: .click, outcome: { event in
				guard let target = event.targetID, let address = self.address(rendering: target) else {
					return .fragments([])
				}
				return try await h(ElementRef.stable(id), address)
			})
		}

		var headerCells: [ViewNode] = [Element(.th) { Text("#") }.viewNode]
		for column in columnWindow {
			headerCells.append(Element(.th, [.scope(.col)]) { Text(CellAddress.columnLabel(column)) }.viewNode)
		}

		var bodyRows: [ViewNode] = []
		for row in rowWindow {
			var rowAttributes: [ElementAttribute] = []
			if active.row == row {
				rowAttributes.append(.sheetClass(SheetClass.trSelected))
			}
			var cells: [ViewNode] = [Element(.th, [.scope(.row)]) { Text(String(row + 1)) }.viewNode]
			for column in columnWindow {
				let address = CellAddress(row: row, column: column)
				let value = session.model.engine.value(at: address)
				var cellAttributes: [ElementAttribute] = [.data(name: "ref", value: address.a1)]
				if value.isNumeric {
					cellAttributes.append(.sheetClass(SheetClass.num))
				}
				if address == active {
					cellAttributes.append(.aria([.selected(.yes)]))
				}
				if handler != nil {
					let cellID = "\(id)-cell-\(address.a1)"
					cellAttributes.append(.id(cellID))
				}
				let text = value.displayText
				cells.append(Element(.td, cellAttributes) {
					if !text.isEmpty {
						Text(text)
					}
				}.viewNode)
			}
			bodyRows.append(Element(.tr, rowAttributes) { cells }.viewNode)
		}

		let table = Element(.table, [.sheetClass(SheetClass.table), .sheetClass(SheetClass.tableHoverable)]) {
			Element(.thead) { Element(.tr) { headerCells } }
			Element(.tbody) { bodyRows }
		}

		return Element(.div, [.sheetClass(SheetClass.tableWrap), .id(id)], control: binding) {
			table
		}
	}

	/// decode a clicked `targetId` into the cell it names, `nil` for any other
	/// target or a cell outside the sheet.
	private func address(rendering target: String) -> CellAddress? {
		let prefix = id + "-cell-"
		guard target.hasPrefix(prefix) else { return nil }
		guard let address = CellAddress(a1: String(target.dropFirst(prefix.count))) else { return nil }
		let geometry = session.model.geometry
		guard address.row >= 0, address.row < geometry.rows,
			address.column >= 0, address.column < geometry.columns else { return nil }
		return address
	}
}
