import Logging
import WebUI

// MARK: - Typed interactive handlers

/// sort-header click: `(me, column)` — `me` is the table root (`ElementRef`),
/// `column` the clicked column index. the handler decides the next sort state.
public typealias TableSortHandler = @Sendable (ElementRef, Int) async throws -> HandlerOutcome

/// select-all checkbox click: `(me)` — handler decides the new selection set.
public typealias TableSelectAllHandler = @Sendable (ElementRef) async throws -> HandlerOutcome

/// per-row select checkbox click: `(me, rowID)` — the row identity is the
/// caller's own type, so a handler cannot receive a row the table does not hold.
public typealias TableSelectRowHandler<RowID: Hashable & Sendable> = @Sendable (ElementRef, RowID) async throws -> HandlerOutcome

/// expand/collapse button click: `(me, rowID)` — typed like
/// ``TableSelectRowHandler``.
public typealias TableExpandHandler<RowID: Hashable & Sendable> = @Sendable (ElementRef, RowID) async throws -> HandlerOutcome

/// the table's warning funnel: a generic type cannot hold a static stored
/// property, so the one logger lives at file scope.
private let webuiTableLog = Logger(label: "webui.table")

// MARK: - derived control identity

/// the string-suffix door for a derived control id.
///
/// ``ExtrasIdentity`` names an indexed child by slot; a routed control is
/// sometimes named by a caller-derived *spelling* instead — a table row's
/// rendered id, a tab's rendered id — which has no slot to fold. the readable
/// arm keeps the 1.x suffix byte for byte, and the token arm folds the
/// spelling's mint as a salt, so neither arm concatenates a free-hand string.
extension ExtrasIdentity {
	/// the child spelled `suffix` — one path segment below this identity.
	func child(spelling suffix: String) -> ExtrasIdentity {
		switch self {
			case .readable(let id): return .readable(id + "-" + suffix)
			case .token(let token): return .token(token.child(MintedDOMTarget(suffix).token.hash))
		}
	}
}

// MARK: - WebUI Table
/// a data table with typed column alignment, an optional empty state and the per-row controls a routed page needs.
///
/// the row identity is the caller's own type (`RowID`): `rowIds`,
/// `selectedRows`, `expandedRows`, `rowDetails` and every typed row handler
/// speak it, so a table cannot be handed a selection set that names a row it
/// does not render. the derived control ids (`{id}-select-{row}`,
/// `{id}-expand-{row}`) spell ``renderedID(_:)``'s readable form of the row,
/// which is the row's own string for a `String` row identity.
public struct WebUITable<RowID: Hashable & Sendable>: View {
	/// Per-column cell alignment. `.trailing` maps to the `.num` class
	/// (right-aligned + tabular numerals, the numeric-column convention).
	public enum Alignment: Sendable {
		case leading
		case center
		case trailing
	}

	/// Compact empty state rendered inside the table body when `rows` is
	/// empty. Distinct from the standalone `WebUIEmptyState` card: it sits in
	/// a colspan row so the table frame stays visible with no data.
	public struct EmptyState: Sendable {
		public let icon: IconName
		public let title: String
		public let message: String

		public init(icon: IconName = .inbox, title: String, message: String) {
			self.icon = icon
			self.title = title
			self.message = message
		}
	}

	public let headers: [String]
	/// // erased: rows are runtime-heterogeneous data — an array of rows, each an
	/// array of mixed cell views built from a data model. no builder block
	/// describes that shape. N19 site.
	public let rows: [[any View]]
	public let striped: Bool
	public let hoverable: Bool
	public let compact: Bool
	public let responsive: Bool
	public let wrapped: Bool
	public let alignments: [Alignment]
	/// // erased: paired with `rows` — the footer is a plain array the caller
	/// assembles beside its rows, and `nil` (absent) is distinct from `[]`.
	/// N19 site.
	public let footer: [any View]?
	public let emptyState: EmptyState?

	/// Sort direction for the active column.
	public enum SortDirection: String, Sendable {
		case ascending
		case descending
	}

	/// Stable element id for the outermost rendered element (the `.table-wrap`
	/// div when `wrapped`, otherwise the `<table>` tag). Interactive tables
	/// re-emit themselves as `FragmentUpdate(id:)` patches and register typed
	/// handlers (`onSort`/`onSelectAll`/`onSelect`/`onToggleExpand`) under
	/// stable control ids derived from this value (`{id}-sort-{col}`,
	/// `{id}-select-all`, `{id}-select-{rowId}`, `{id}-expand-{rowId}`).
	public let id: String?
	/// Column indices that may be clicked to sort (emit `.sort` affordance).
	public let sortableColumns: Set<Int>
	/// columns removed from the render entirely, by index into `headers`. the
	/// host owns this set (it is a view of the host's state), which is how the
	/// table stays server-rendered: a visibility toggle mutates host state and
	/// re-renders, rather than hiding cells in the client.
	public let hiddenColumns: Set<Int>
	/// The active sort (column + direction), rendered with `aria-sort`.
	public let sort: (column: Int, direction: SortDirection)?
	/// Render a select-all + per-row selection control (server is source of
	/// truth; `selectedRows` must be re-passed on each re-render).
	public let selectable: Bool
	/// Row identifiers, parallel to `rows`; required when `selectable` or
	/// `rowDetails` is used.
	public let rowIds: [RowID]
	/// Currently selected row ids (renders `tr--selected`).
	public let selectedRows: Set<RowID>
	/// Currently expanded row ids (renders the detail row, rotates the icon).
	public let expandedRows: Set<RowID>
	/// Per-row expanded detail content, keyed by row id.
	public let rowDetails: [RowID: any View]?
	/// an accessible name for the table itself, emitted as `aria-label` on the
	/// `<table>` when present. `nil` (the default) adds no attribute, so the
	/// bytes are unchanged for every existing call site.
	public let label: String?

	/// sorted-column click; `nil` renders sort headers statically (no routing).
	public var onSort: TableSortHandler?
	/// select-all click; `nil` renders the checkbox statically.
	public var onSelectAll: TableSelectAllHandler?
	/// per-row select click; `nil` renders row checkboxes statically.
	public var onSelect: TableSelectRowHandler<RowID>?
	/// expand/collapse click; `nil` renders expand buttons statically.
	public var onToggleExpand: TableExpandHandler<RowID>?
	/// the readable `data-testid` prefix for the table's derived controls.
	///
	/// a gate addresses a derived control (`{id}-sort-{column}`,
	/// `{id}-select-all`, `{id}-expand-{row}`) by a name, but the id that
	/// routes it is minted from the caller's identity. the hook is the
	/// readable half: each derived control ships
	/// `data-testid="<hook>-sort-<column>"` and friends beside its opaque id.
	public let hookPrefix: String?

	public init(
		headers: [String],
		rows: [[any View]],          // erased: runtime-heterogeneous rows (see `rows`)
		striped: Bool = true,
		hoverable: Bool = true,
		compact: Bool = false,
		responsive: Bool = false,
		wrapped: Bool = false,
		alignments: [Alignment] = [],
		footer: [any View]? = nil,   // erased: paired with `rows` (see `footer`)
		emptyState: EmptyState? = nil,
		id: String? = nil,
		sortableColumns: Set<Int> = [],
		hiddenColumns: Set<Int> = [],
		sort: (column: Int, direction: SortDirection)? = nil,
		selectable: Bool = false,
		rowIds: [RowID] = [],
		selectedRows: Set<RowID> = [],
		expandedRows: Set<RowID> = [],
		rowDetails: [RowID: any View]? = nil,
		label: String? = nil,
		hook: (any TestHook)? = nil
	) {
		self.headers = headers
		self.rows = rows
		self.striped = striped
		self.hoverable = hoverable
		self.compact = compact
		self.responsive = responsive
		self.wrapped = wrapped
		self.alignments = alignments
		self.footer = footer
		self.emptyState = emptyState
		self.id = id
		self.sortableColumns = sortableColumns
		self.hiddenColumns = hiddenColumns
		self.sort = sort
		self.selectable = selectable
		self.rowIds = rowIds
		self.selectedRows = selectedRows
		self.expandedRows = expandedRows
		self.rowDetails = rowDetails
		self.label = label
		self.hookPrefix = hook?.testID
		self.onSort = nil
		self.onSelectAll = nil
		self.onSelect = nil
		self.onToggleExpand = nil
	}

	/// the active sort header's class: the sort affordance, its active marker
	/// and — descending — the arrow flip, each from the sheet's own tokens.
	private static func activeSortClass(_ direction: SortDirection) -> String {
		switch direction {
			case .ascending:
				return SheetClass.sort.css + " " + SheetClass.sortActive.css
			case .descending:
				return SheetClass.sort.css + " " + SheetClass.sortActive.css + " " + SheetClass.sortDesc.css
		}
	}

	public var body: some View {
		var classes = "table"
		if striped { classes += " table--striped" }
		if hoverable { classes += " table--hoverable" }
		if compact { classes += " table--compact" }
		if responsive { classes += " table--responsive" }

		// interactive geometry
		let base = id ?? "webui-table"
		// one identity roots every routed control: the caller's id keeps its
		// readable spelling (each child spells the 1.x suffix byte for byte),
		// and the fallback names the table itself. the `id=` attribute, the
		// `data-component-id` pair and the registered handler all read this
		// one value, so a control cannot route somewhere it does not render.
		let controls = ExtrasIdentity.readable(base)
		let hasSelect = selectable && !rows.isEmpty && rowIds.count == rows.count
		let hasExpand = !(rowDetails?.isEmpty ?? true) && !rows.isEmpty
		let visibleColumnCount = headers.indices.filter { !hiddenColumns.contains($0) }.count
		let totalColumns = visibleColumnCount + (hasSelect ? 1 : 0) + (hasExpand ? 1 : 0)

		let interactiveWanted = onSort != nil || onSelectAll != nil || onSelect != nil || onToggleExpand != nil
		if interactiveWanted, id == nil {
			webuiTableLog.warning("WebUITable: typed handlers require a stable `id:` for routing; rendering controls statically.")
		}

		let sortArrow = InlineSVG(
			head: "<svg class=\"sort__arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
			tail: "><path d=\"M2 6.5L5 3.5l3 3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
		).viewNode
		let expandIcon = InlineSVG(
			head: "<svg class=\"table__expand-icon\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
			tail: "><path d=\"M3.5 2.5L6.5 5l-3 2.5\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
		).viewNode

		func alignmentClass(_ index: Int) -> String? {
			guard index < alignments.count else { return nil }
			switch alignments[index] {
			case .leading: return nil
			case .center: return "align-center"
			case .trailing: return "num"
			}
		}

		var tableAttributes: [ElementAttribute] = []
		if let id { tableAttributes.append(.id(id)) }
		tableAttributes.append(.class(ClassName(classes)))
		// the sheet has no `.sr-only` rule to hide a <caption> with, so the
		// table's own name rides `aria-label` — no new class, no sheet move.
		if let label, !label.isEmpty { tableAttributes.append(.aria([.label(label)])) }
		if let hookPrefix { tableAttributes.append(.testHook(hookPrefix)) }

		var sections: [ViewNode] = []
		if !headers.isEmpty {
			var cells: [ViewNode] = []
			if hasSelect {
				// the select-all state is the intersection of what is selected
				// with the rows this render actually shows: a selection set
				// carrying ids from other pages must not read as "all selected".
				// a table with no row ids cannot be all-selected, so it reads
				// "false".
				let pageSelected = rowIds.filter { selectedRows.contains($0) }
				let state: String
				if rowIds.isEmpty { state = "false" }
				else if pageSelected.count == rowIds.count { state = "true" }
				else if pageSelected.isEmpty { state = "false" }
				else { state = "mixed" }
				let selectAllID = controls.child("select-all")
				var spanAttributes: [ElementAttribute] = [
					.sheetClass(SheetClass.tableSelect),
					selectAllID.idAttribute,
					.role(.checkbox),
					.aria([.checked(AriaChecked(rawValue: state) ?? .no), .label(RenderContext.currentStrings.selectAllRows)]),
					.tabindex(0),
					NativePrimitiveAttributes.keyActivate.elementAttribute,
				]
				if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-select-all")) }
				cells.append(Element(.th, [.class("table__select-col align-center"), .scope(.col)]) {
					Element(.span, spanAttributes) { EmptyView() }
				}.viewNode)
			}
			if hasExpand {
				cells.append(Element(.th, [.sheetClass(SheetClass.tableExpandCol), .aria([.hidden(.yes)])]) { EmptyView() }.viewNode)
			}
			for (i, h) in headers.enumerated() where !hiddenColumns.contains(i) {
				let align = alignmentClass(i)
				let sortPrefix = (align.map { "\($0) " } ?? "") + "sort-cell"
				let sortID = controls.child("sort", i)
				if let sort, sort.column == i {
					let aria = sort.direction == .ascending ? "ascending" : "descending"
					var spanAttributes: [ElementAttribute] = [
						.class(ClassName(Self.activeSortClass(sort.direction))),
						sortID.idAttribute,
						.role(.button),
						.tabindex(0),
						NativePrimitiveAttributes.keyActivate.elementAttribute,
					]
					if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-sort-\(i)")) }
					cells.append(Element(.th, [.class(ClassName(sortPrefix)), .aria([.sort(AriaSort(rawValue: aria) ?? .none)])]) {
						Element(.span, spanAttributes) {
							Text(h)
							sortArrow
						}
					}.viewNode)
				} else if sortableColumns.contains(i) {
					var spanAttributes: [ElementAttribute] = [
						.sheetClass(SheetClass.sort),
						sortID.idAttribute,
						.role(.button),
						.tabindex(0),
						NativePrimitiveAttributes.keyActivate.elementAttribute,
					]
					if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-sort-\(i)")) }
					cells.append(Element(.th, [.class(ClassName(sortPrefix))]) {
						Element(.span, spanAttributes) {
							Text(h)
							sortArrow
						}
					}.viewNode)
				} else if let a = align {
					cells.append(Element(.th, [.class(ClassName(a))]) { Text(h) }.viewNode)
				} else {
					cells.append(Element(.th) { Text(h) }.viewNode)
				}
			}
			sections.append(Element(.thead) { Element(.tr) { cells } }.viewNode)
		}

		var rowsOut: [ViewNode] = []
		if rows.isEmpty, let empty = emptyState {
			let colspan = totalColumns > 0 ? totalColumns : 1
			rowsOut.append(Element(.tr) {
				Element(.td, [.colspan(colspan), .sheetClass(SheetClass.tableEmpty)]) {
					Element(.div, [.class("table__empty-icon fill-slot")]) {
						WebUIIcon(empty.icon, size: .slot)
					}
					Element(.div, [.sheetClass(SheetClass.tableEmptyTitle)]) { Text(empty.title) }
					if !empty.message.isEmpty {
						Element(.div, [.sheetClass(SheetClass.tableEmptyMessage)]) { Text(empty.message) }
					}
				}
			}.viewNode)
		} else {
			for (rowIndex, row) in rows.enumerated() {
				let rowID = rowIndex < rowIds.count ? rowIds[rowIndex] : nil
				let rowIDSuffix = rowIndex < rowIds.count ? renderedID(rowIds[rowIndex]) : "row-\(rowIndex)"
				let selected = rowID.map { selectedRows.contains($0) } ?? false
				let expanded = rowID.map { expandedRows.contains($0) } ?? false
				let trClass = [
					selected ? "tr--selected" : nil,
					expanded ? "tr--expanded" : nil,
				].compactMap { $0 }.joined(separator: " ")
				var rowAttributes: [ElementAttribute] = []
				if !trClass.isEmpty { rowAttributes.append(.class(ClassName(trClass))) }
				var cells: [ViewNode] = []
				if hasSelect {
					let selectID = controls.child("select").child(spelling: rowIDSuffix)
					var spanAttributes: [ElementAttribute] = [
						.sheetClass(SheetClass.tableSelect),
						selectID.idAttribute,
						.role(.checkbox),
						.aria([.checked(selected ? .yes : .no), .label(RenderContext.currentStrings.selectRow(rowIDSuffix))]),
						.tabindex(0),
						NativePrimitiveAttributes.keyActivate.elementAttribute,
					]
					if let hookPrefix { spanAttributes.append(.testHook("\(hookPrefix)-select-\(rowIDSuffix)")) }
					cells.append(Element(.td, [.class("table__select-col align-center")]) {
						Element(.span, spanAttributes) { EmptyView() }
					}.viewNode)
				}
				if hasExpand {
					let canExpand = rowID.map { rowDetails?[$0] != nil } ?? false
					let expandID = controls.child("expand").child(spelling: rowIDSuffix)
					var buttonAttributes: [ElementAttribute] = [
						.type("button"),
						.sheetClass(SheetClass.tableExpandBtn),
						expandID.idAttribute,
					]
					if let hookPrefix { buttonAttributes.append(.testHook("\(hookPrefix)-expand-\(rowIDSuffix)")) }
					if canExpand {
						buttonAttributes.append(.aria([.expanded(expanded ? .yes : .no), .label(RenderContext.currentStrings.expandRow(rowIDSuffix))]))
					} else {
						buttonAttributes.append(.aria([.disabled(true)]))
						buttonAttributes.append(.flag(.disabled))
						buttonAttributes.append(.aria([.label(RenderContext.currentStrings.expandRow(rowIDSuffix))]))
					}
					cells.append(Element(.td, [.sheetClass(SheetClass.tableExpandCol)]) {
						Element(.button, buttonAttributes) { expandIcon }
					}.viewNode)
				}
				for (i, cell) in row.enumerated() where !hiddenColumns.contains(i) {
					var cellAttributes: [ElementAttribute] = []
					if responsive, i < headers.count {
						cellAttributes.append(.data(name: "label", value: headers[i]))
					}
					if let a = alignmentClass(i) {
						cellAttributes.append(.class(ClassName(a)))
					}
					cells.append(Element(.td, cellAttributes) { cell.viewNode }.viewNode)
				}
				rowsOut.append(Element(.tr, rowAttributes) { cells }.viewNode)
				if hasExpand, expanded, let rowID, let detail = rowDetails?[rowID] {
					rowsOut.append(Element(.tr, [.sheetClass(SheetClass.tableDetailRow)]) {
						Element(.td, [.colspan(totalColumns)]) {
							Element(.div, [.sheetClass(SheetClass.tableDetail)]) { detail.viewNode }
						}
					}.viewNode)
				}
			}
		}
		sections.append(Element(.tbody) { rowsOut }.viewNode)
		if let footer {
			var cells: [ViewNode] = []
			for (i, cell) in footer.enumerated() {
				if let a = alignmentClass(i) {
					cells.append(Element(.td, [.class(ClassName(a))]) { cell.viewNode }.viewNode)
				} else {
					cells.append(Element(.td) { cell.viewNode }.viewNode)
				}
			}
			sections.append(Element(.tfoot) { Element(.tr) { cells } }.viewNode)
		}

		// `me` is the ref the typed handlers receive; the table root carries
		// the caller's stable `id`, so `me.update(...)` patches the table in
		// place and re-emitted fragments carry identical routing ids.
		let rootBinding: ControlBinding? = {
			guard let id, hasSelect || hasExpand || onSort != nil || onSelectAll != nil
				|| onSelect != nil || onToggleExpand != nil else { return nil }
			let root = ExtrasIdentity.readable(id)
			let sortPrefix = root.child("sort").spelling + "-"
			let selectPrefix = root.child("select").spelling + "-"
			let expandPrefix = root.child("expand").spelling + "-"
			let selectAllSpelling = root.child("select-all").spelling
			let me = ElementRef.stable(id)
			return ControlBinding(id: ComponentID(seed: id), event: .click, outcome: { event in
				guard let target = event.targetID else { return .fragments([]) }
				if target == selectAllSpelling, let onSelectAll { return try await onSelectAll(me) }
				if target.hasPrefix(selectPrefix), let onSelect,
				   let row = Self.rowID(rendering: String(target.dropFirst(selectPrefix.count)), in: rowIds) {
					return try await onSelect(me, row)
				}
				if target.hasPrefix(expandPrefix), let onToggleExpand,
				   let row = Self.rowID(rendering: String(target.dropFirst(expandPrefix.count)), in: rowIds) {
					return try await onToggleExpand(me, row)
				}
				if target.hasPrefix(sortPrefix), let column = Int(target.dropFirst(sortPrefix.count)), let onSort {
					return try await onSort(me, column)
				}
				return .fragments([])
			})
		}()
		let table = Element(.table, tableAttributes, control: rootBinding) { sections }.viewNode
		if wrapped {
			return Element(.div, [.sheetClass(SheetClass.tableWrap)]) { table }.viewNode
		}
		return table
	}

	/// the row whose rendered spelling matches `spelling` — the inverse of the
	/// derived control ids `{id}-select-{row}` / `{id}-expand-{row}`.
	private static func rowID(rendering spelling: String, in rowIds: [RowID]) -> RowID? {
		rowIds.first { renderedID($0) == spelling }
	}
}

// MARK: - WebUITable typed handlers

public extension WebUITable {
	/// attach a sorted-column click handler. `me` references the table root
	/// element; the receiver decides the next sort state.
	func onSort(_ handler: @escaping TableSortHandler) -> Self {
		var copy = self
		copy.onSort = handler
		return copy
	}

	/// attach a select-all click handler. `me` references the table root.
	func onSelectAll(_ handler: @escaping TableSelectAllHandler) -> Self {
		var copy = self
		copy.onSelectAll = handler
		return copy
	}

	/// attach a per-row select handler; receives the clicked row id.
	func onSelect(_ handler: @escaping TableSelectRowHandler<RowID>) -> Self {
		var copy = self
		copy.onSelect = handler
		return copy
	}

	/// attach an expand/collapse handler; receives the toggled row id.
	func onToggleExpand(_ handler: @escaping TableExpandHandler<RowID>) -> Self {
		var copy = self
		copy.onToggleExpand = handler
		return copy
	}
}
