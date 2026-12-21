import WebUI
import WebUIWorkspaces

/// the cell-click handler a sheet table answers with: `me` is the table root,
/// `address` the clicked cell.
public typealias SheetCellSelectHandler = @Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome

/// a server-rendered interactive grid view over a ``SheetSession``.
///
/// when a handler is attached every cell carries a token id derived from the
/// table's root token (`IDToken(seed: id)`), so each cell is a patch region
/// under the default elementID policy; a selection move ships the two moved
/// cells instead of the whole table. the root div keeps the readable
/// `id="{id}"` and one `ControlBinding` whose closure decodes `event.targetId`
/// through the render-time target map — no per-cell registration, no prefix
/// parsing. the markup is a `role="grid"` table: body rows carry
/// `aria-rowindex`, cells carry `role="gridcell"`, `aria-selected` and the
/// active cell the `sheet__cell--selected` class.
public struct WebUISheetTable: View {
	public let id: String
	public let session: SheetSession
	public let rows: Range<Int>
	public let columns: Range<Int>
	/// the highlighted cell; `nil` uses `session.model.selection.anchor`.
	public let selected: CellAddress?
	/// the grid's accessible name (`aria-label` on the `role="grid"` table);
	/// `nil` or empty adds no attribute.
	public let label: String?
	public var onSelect: SheetCellSelectHandler?

	public init(
		id: String,
		session: SheetSession,
		rows: Range<Int>,
		columns: Range<Int>,
		selected: CellAddress? = nil,
		label: String? = nil
	) {
		self.id = id
		self.session = session
		self.rows = rows
		self.columns = columns
		self.selected = selected
		self.label = label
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
		let root = IDToken(seed: id)
		// the token cell id → address map the click dispatch reads; built at
		// render time so a target that was not rendered cannot name a cell.
		var cellTargets: [String: CellAddress] = [:]

		var headerCells: [ViewNode] = [Element(.th) { Text("#") }.viewNode]
		for column in columnWindow {
			headerCells.append(Element(.th, [.scope(.col)]) { Text(CellAddress.columnLabel(column)) }.viewNode)
		}

		var bodyRows: [ViewNode] = []
		for row in rowWindow {
			// the row carries its one-based grid index; no moving class lives on
			// the row, so a selection move changes only the two moved cells.
			let rowAttributes: [ElementAttribute] = [.aria([.rowindex(row + 1)])]
			var cells: [ViewNode] = [Element(.th, [.scope(.row)]) { Text(String(row + 1)) }.viewNode]
			for column in columnWindow {
				let address = CellAddress(row: row, column: column)
				let value = session.model.engine.value(at: address)
				var cellAttributes: [ElementAttribute] = [.data(name: "ref", value: address.a1)]
				if value.isNumeric {
					cellAttributes.append(.sheetClass(SheetClass.num))
				}
				if address == active {
					cellAttributes.append(.sheetClass(SheetClass.sheetCellSelected))
				}
				cellAttributes.append(.role(.gridcell))
				cellAttributes.append(.aria([.selected(address == active ? .yes : .no)]))
				if handler != nil {
					let token = root.child("cell").child(row).child(column)
					cellAttributes.append(.idToken(token))
					cellTargets[token.domID] = address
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

		let targets = cellTargets
		let binding = handler.map { h in
			ControlBinding(id: ComponentID(seed: id), event: .click, outcome: { event in
				guard let target = event.targetID, let address = targets[target] else {
					return .fragments([])
				}
				return try await h(ElementRef.stable(id), address)
			})
		}

		var tableAttributes: [ElementAttribute] = [
			.sheetClass(SheetClass.table),
			.sheetClass(SheetClass.tableHoverable),
			.role(.grid),
		]
		if let label, !label.isEmpty {
			tableAttributes.append(.aria([.label(label)]))
		}
		let table = Element(.table, tableAttributes) {
			Element(.thead) { Element(.tr) { headerCells } }
			Element(.tbody) { bodyRows }
		}

		return Element(.div, [.sheetClass(SheetClass.tableWrap), .id(id)], control: binding) {
			table
		}
	}
}
