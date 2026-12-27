import WebUI
import WebUIWire

// MARK: - server table + filter behaviour
//
// the server side of the table sort/filter and the filter-panel (combo/palette)
// contracts. the retired `designer/assets/engine/features/table.js` and
// `filter.js` shards owned these consequences client-side; this file is the
// typed replacement — pure value transforms the page's outcome handlers call,
// plus a patch door over the one fragment path (``BehaviourPatch``).
//
// every type here is `public`: a consumer imports `WebUIServer` and names the
// sort, filter, panel and patch doors directly (the WA-15 contract).
//
// two rules hold the whole slice together:
//
//   1. the server owns the state. a header click, a typed query, a template
//      select, a clear, an arrow step and the panel's open/closed state are
//      all server values (``TableBehaviour`` / ``FilterPanel``); the handler
//      mutates the page's store and answers a fragment patch.
//   2. the patch keeps focus. the patch replaces a region whose controls carry
//      stable ids (`id` is the clean morph's first control key), so the
//      focused filter field survives the replacement with its caret — the
//      WA-13 clean morph's contract, not a client-side restore.
//
// the semantics mirror the retired shards: numeric-aware cell compare with a
// case-insensitive text fallback, one-click ascending/descending toggle, a
// case-insensitive substring filter, the `prefix|source` token form with its
// last-token-before-the-caret scope, the `{value}` template write-back, the
// ArrowDown/ArrowUp wraparound highlight and the Enter selection.

// MARK: - table sort

/// the table sort direction, and the `aria-sort` value its active header carries.
public enum TableSortDirection: String, Sendable, Hashable {
	/// ascending order (`aria-sort="ascending"`).
	case ascending
	/// descending order (`aria-sort="descending"`).
	case descending

	/// the `aria-sort` value the active header renders.
	public var ariaSort: String { rawValue }
}

/// the active sort of a server-rendered table: the column and the direction.
public struct TableSortState: Sendable, Hashable {
	/// the sorted column index.
	public let column: Int
	/// the sort direction.
	public let direction: TableSortDirection

	/// a sort state for `column`, ascending unless `direction` says otherwise.
	public init(column: Int, direction: TableSortDirection = .ascending) {
		self.column = column
		self.direction = direction
	}

	/// one header click: a column that is already ascending flips to descending;
	/// every other click (a new column, or an unsorted table) selects ascending.
	/// the rule is the retired shard's: `aria-sort` ascending is the one state
	/// that toggles down, so one click is one toggle and nothing else moves.
	public func toggled(column: Int) -> TableSortState {
		if self.column == column, direction == .ascending {
			return TableSortState(column: column, direction: .descending)
		}
		return TableSortState(column: column, direction: .ascending)
	}
}

/// the pure sort comparison and ordering the table contract is built on.
public enum TableSort {
	/// the numeric reading of a cell: commas and whitespace stripped, then a
	/// finite double; anything else is nil. mirrors the engine host's `num`.
	public static func numeric(_ text: String) -> Double? {
		// fast path: none of the stripped separators present means the compacted
		// text is the input itself, so parse it without building a copy.
		var needsCompaction = false
		for byte in text.utf8 {
			if byte == 0x2C || byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
				needsCompaction = true
				break
			}
		}
		if !needsCompaction {
			guard !text.isEmpty, let value = Double(text), value.isFinite else { return nil }
			return value
		}
		var compact = ""
		for scalar in text.unicodeScalars {
			if scalar == "," || scalar == " " || scalar.value == 0x09 || scalar == "\n" || scalar == "\r" { continue }
			compact.unicodeScalars.append(scalar)
		}
		guard !compact.isEmpty, let value = Double(compact), value.isFinite else { return nil }
		return value
	}

	/// the cell text for one column: trimmed, the empty string for a missing cell.
	public static func cell(_ cells: [String], _ column: Int) -> String {
		guard column >= 0, column < cells.count else { return "" }
		return trimmed(cells[column])
	}

	/// one row's pre-extracted comparison key: its numeric reading (parsed once)
	/// and, when the cell is not numeric, its lowercased utf-8 bytes (built
	/// once). a numeric cell skips the byte array: the numeric comparison never
	/// reads it, and the mixed numeric-vs-text fallback materialises it on
	/// demand (`bytes`). extracting one key per row makes an ordering O(N)
	/// numeric parses and lowercasings instead of O(N log N) of each at compare
	/// time.
	private struct SortKey {
		let numeric: Double?
		let text: String
		let lowercased: [UInt8]?

		/// the lowercased utf-8 bytes: the precomputed array, or the on-demand
		/// lowercasing of a numeric cell compared against text.
		var bytes: [UInt8] { lowercased ?? lowercasedBytes(text) }
	}

	/// the comparison key for one cell text.
	private static func key(for text: String) -> SortKey {
		let value = numeric(text)
		return SortKey(
			numeric: value,
			text: text,
			lowercased: value == nil ? lowercasedBytes(text) : nil
		)
	}

	/// the lowercased utf-8 bytes of `text`, byte-for-byte the same as
	/// `Array(text.lowercased().utf8)`: ascii is folded in one pass without an
	/// intermediate `String`, non-ascii falls back to `lowercased()`.
	private static func lowercasedBytes(_ text: String) -> [UInt8] {
		var bytes = [UInt8]()
		bytes.reserveCapacity(text.utf8.count)
		for byte in text.utf8 {
			if byte >= 0x80 { return Array(text.lowercased().utf8) }
			bytes.append(byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte)
		}
		return bytes
	}

	/// the comparison key: two numeric cells compare numerically, any other
	/// pair compares case-insensitively by utf-8 byte order.
	public static func compare(_ left: String, _ right: String) -> Int {
		compare(key(for: left), key(for: right))
	}

	/// the comparison of two pre-extracted keys: the same rule as ``compare(_:_:)``.
	private static func compare(_ left: SortKey, _ right: SortKey) -> Int {
		if let l = left.numeric, let r = right.numeric {
			if l < r { return -1 }
			if l > r { return 1 }
			return 0
		}
		let a = left.bytes
		let b = right.bytes
		let shared = min(a.count, b.count)
		for index in 0..<shared where a[index] != b[index] {
			return a[index] < b[index] ? -1 : 1
		}
		if a.count == b.count { return 0 }
		return a.count < b.count ? -1 : 1
	}

	/// the index order for `rowCells` sorted by `column`: stable — a tie (or a
	/// missing cell) keeps the incoming order.
	public static func orderedIndices(rowCells: [[String]], column: Int, direction: TableSortDirection) -> [Int] {
		orderedIndices(rowCells: rowCells, column: column, direction: direction, restrictingTo: nil)
	}

	/// the index order for `rowCells` (or just the `visible` subset) sorted by
	/// `column`, extracting every row's key once up front.
	static func orderedIndices(
		rowCells: [[String]],
		column: Int,
		direction: TableSortDirection,
		restrictingTo visible: [Int]?
	) -> [Int] {
		var keys = [SortKey]()
		keys.reserveCapacity(rowCells.count)
		for cells in rowCells {
			keys.append(key(for: cell(cells, column)))
		}
		var order = visible ?? Array(rowCells.indices)
		let ascending = direction == .ascending
		order.sort { left, right in
			let result = compare(keys[left], keys[right])
			if result == 0 { return left < right }
			return ascending ? result < 0 : result > 0
		}
		return order
	}

	/// the rows re-ordered by `column` (see ``orderedIndices``).
	public static func ordered<Row>(_ rows: [Row], cells: (Row) -> [String], column: Int, direction: TableSortDirection) -> [Row] {
		let order = orderedIndices(rowCells: rows.map(cells), column: column, direction: direction)
		return order.map { rows[$0] }
	}

	/// surrounding spaces and tabs removed, without Foundation.
	static func trimmed(_ text: String) -> String {
		var start = text.unicodeScalars.startIndex
		var end = text.unicodeScalars.endIndex
		while start < end, isSpace(text.unicodeScalars[start]) { start = text.unicodeScalars.index(after: start) }
		while end > start {
			let before = text.unicodeScalars.index(before: end)
			guard isSpace(text.unicodeScalars[before]) else { break }
			end = before
		}
		return String(text.unicodeScalars[start..<end])
	}

	static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
		scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
	}
}

// MARK: - table filter

/// the pure row filter: a case-insensitive substring match over the row's text.
public enum TableFilter {
	/// a row's searchable text: its cells joined by a single space.
	public static func rowText(_ cells: [String]) -> String {
		cells.map(TableSort.trimmed).joined(separator: " ")
	}

	/// whether a row matches: an empty query matches every row; otherwise the
	/// lowercased row text contains the lowercased query.
	public static func matches(rowText: String, query: String) -> Bool {
		let needle = query.lowercased()
		return needle.isEmpty || rowText.lowercased().contains(needle)
	}

	/// the rows a query keeps, in their incoming order.
	public static func visibleIndices(rowTexts: [String], query: String) -> [Int] {
		let needle = query.lowercased()
		if needle.isEmpty { return Array(rowTexts.indices) }
		var visible = [Int]()
		visible.reserveCapacity(rowTexts.count)
		for index in rowTexts.indices where rowTexts[index].lowercased().contains(needle) {
			visible.append(index)
		}
		return visible
	}
}

// MARK: - the table contract

/// one server-rendered table's behaviour: the active sort and the filter query.
///
/// a page holds one value in its store, hands header clicks to ``sortClick(column:)``
/// and the filter field's input events to ``filter(_:)``, and renders from
/// ``ariaSort(column:)`` / ``order(rowCells:)`` / ``isHidden(rowCells:)``.
public struct TableBehaviour: Sendable, Hashable {
	public var sort: TableSortState?
	public var query: String

	/// a table state with an optional active sort and an empty query.
	public init(sort: TableSortState? = nil, query: String = "") {
		self.sort = sort
		self.query = query
	}

	/// one header click: the next sort state (the active column's `aria-sort`).
	@discardableResult
	public mutating func sortClick(column: Int) -> TableSortState {
		let next = sort?.toggled(column: column) ?? TableSortState(column: column)
		sort = next
		return next
	}

	/// the filter field's value changed.
	public mutating func filter(_ value: String) {
		query = value
	}

	/// the `aria-sort` a header renders: the active column's direction, nil for
	/// every other header (the inactive headers carry no attribute).
	public func ariaSort(column: Int) -> String? {
		guard let sort, sort.column == column else { return nil }
		return sort.direction.ariaSort
	}

	/// whether a row is filtered out of the rendered table: the server renders
	/// it with `hidden`, the same visibility the retired shard's `row.hidden`
	/// write produced.
	public func isHidden(rowCells: [String]) -> Bool {
		!TableFilter.matches(rowText: TableFilter.rowText(rowCells), query: query)
	}

	/// the index order the server renders: the query's visible rows in their
	/// incoming order, then sorted by the active column when there is one.
	public func order(rowCells: [[String]]) -> [Int] {
		let visible: [Int]
		if query.isEmpty {
			// an empty query keeps every row: skip building each row's text.
			visible = Array(rowCells.indices)
		} else {
			let texts = rowCells.map(TableFilter.rowText)
			visible = TableFilter.visibleIndices(rowTexts: texts, query: query)
		}
		guard let sort else { return visible }
		return TableSort.orderedIndices(
			rowCells: rowCells,
			column: sort.column,
			direction: sort.direction,
			restrictingTo: visible
		)
	}

	/// the rows the server renders (filtered, then sorted).
	public func orderedRows<Row>(_ rows: [Row], cells: (Row) -> [String]) -> [Row] {
		order(rowCells: rows.map(cells)).map { rows[$0] }
	}

	/// the rows kept in place with `hidden` (the filtered-out rows), sorted into
	/// the rendered order so a visible row and its hidden neighbour never swap.
	public func renderedCells(_ rowCells: [[String]]) -> [(cells: [String], hidden: Bool)] {
		// every index `order` returns already matched the filter (or the query is
		// empty), so each kept row is visible without re-scanning its text.
		order(rowCells: rowCells).map { (rowCells[$0], false) }
	}
}

// MARK: - filter panel (combo / palette)

/// one filter-panel region's server behaviour: the source field's value, the
/// token prefix, the write-back template and the highlight.
///
/// the value form is the whole-field form (`prefix == ""`): the query is the
/// lowercased value. the token form (`prefix != ""`, the `prefix|source`
/// spelling) scopes the query to the last whitespace-delimited token before the
/// caret, minus the prefix, and is open only while that token starts with the
/// prefix.
///
/// the wire carries the field's value on an `input` event and the key on a
/// `keydown` event — never a selection offset. an explicit `caret` is therefore
/// honoured when a handler has one (a server-side model), and `nil` reads the
/// end of the value.
public struct FilterPanel: Sendable, Hashable {
	/// the token prefix (`"/"` for a slash palette, `""` for the whole-value form).
	public let prefix: String
	/// the write-back template; `{value}` is the item's trimmed text. `nil` is a
	/// read-only list (no insert).
	public let template: String?
	/// strip the typed token run before the insert (the retired `data-filter-clear`).
	public let clearsQuery: Bool
	/// the source field's current value.
	public var value: String
	/// the caret offset; `nil` reads the end of ``value``.
	public var caret: Int?
	/// the highlighted item's index into the item list.
	public var highlight: Int?
	/// whether the panel is open.
	public var isOpen: Bool

	/// a panel state: the token form's prefix and template, its write-back
	/// flags, and the source field's value, caret, highlight and open state.
	public init(
		prefix: String = "",
		template: String? = nil,
		clearsQuery: Bool = false,
		value: String = "",
		caret: Int? = nil,
		highlight: Int? = nil,
		isOpen: Bool = false
	) {
		self.prefix = prefix
		self.template = template
		self.clearsQuery = clearsQuery
		self.value = value
		self.caret = caret
		self.highlight = highlight
		self.isOpen = isOpen
	}

	/// split a filter-list value into its token prefix and source selector:
	/// `prefix|source` when a `|` is present, else the whole value is the source
	/// and the prefix is empty.
	public static func split(_ raw: String) -> (prefix: String, source: String) {
		guard let bar = raw.firstIndex(of: "|") else { return ("", raw) }
		return (String(raw[raw.startIndex..<bar]), String(raw[raw.index(after: bar)...]))
	}

	/// the explicit caret clamped to the value, or the value's end.
	public var resolvedCaret: Int {
		let count = value.count
		guard let caret else { return count }
		return max(0, min(caret, count))
	}

	/// the last whitespace-delimited run before the caret.
	public var token: String {
		let caretIndex = value.index(value.startIndex, offsetBy: resolvedCaret)
		var start = caretIndex
		while start > value.startIndex {
			let before = value.index(before: start)
			let character = value[before]
			if character == " " || character == "\u{09}" || character == "\n" || character == "\r" { break }
			start = before
		}
		return String(value[start..<caretIndex])
	}

	/// whether the token form is gated: a region with no prefix is always gated;
	/// with a prefix, the token at the caret must start with it.
	public var gated: Bool {
		prefix.isEmpty || token.hasPrefix(prefix)
	}

	/// the lowercased query: the gated token minus the prefix for a token form,
	/// the whole lowercased value for the whole-value form, and empty for a
	/// token form that is not gated.
	public var query: String {
		if prefix.isEmpty { return value.lowercased() }
		let token = self.token
		guard token.hasPrefix(prefix) else { return "" }
		return String(token.dropFirst(prefix.count)).lowercased()
	}

	/// the item indices a query keeps, in their incoming order.
	public func visible(labels: [String]) -> [Int] {
		let needle = query
		if needle.isEmpty { return Array(labels.indices) }
		var shown = [Int]()
		shown.reserveCapacity(labels.count)
		for index in labels.indices where labels[index].lowercased().contains(needle) {
			shown.append(index)
		}
		return shown
	}

	/// re-read the open state from the token form's gate.
	public mutating func syncOpen() {
		guard !prefix.isEmpty else { return }
		isOpen = gated
	}

	/// the input event: records the value, applies the token gate, keeps a
	/// still-visible highlight or moves it to the first visible item, and
	/// answers the visible indices.
	@discardableResult
	public mutating func input(_ value: String, labels: [String]) -> [Int] {
		self.value = value
		caret = nil
		let shown = visible(labels: labels)
		if prefix.isEmpty {
			isOpen = true
			highlight = nil
		} else {
			syncOpen()
			if isOpen {
				if let current = highlight, shown.contains(current) {
					highlight = current
				} else {
					highlight = shown.first
				}
			} else {
				highlight = nil
			}
		}
		return shown
	}

	/// ArrowDown/ArrowUp: step the highlight over the visible items, wrapping;
	/// with no highlight, down lands on the first visible item and up on the last.
	public mutating func step(_ delta: Int, labels: [String]) {
		guard isOpen else { return }
		let shown = visible(labels: labels)
		guard !shown.isEmpty else { return }
		let at = highlight.flatMap { shown.firstIndex(of: $0) }
		let next: Int
		if let at {
			let count = shown.count
			next = ((at + delta) % count + count) % count
		} else {
			next = delta > 0 ? 0 : shown.count - 1
		}
		highlight = shown[next]
	}

	/// the first visible highlight: the current one while it is still visible,
	/// else the first visible item (nil when nothing is visible).
	public func firstVisible(_ labels: [String], keeping current: Int?) -> Int? {
		let shown = visible(labels: labels)
		if let current, shown.contains(current) { return current }
		return shown.first
	}

	/// the template insert, without mutating: `{value}` in the template is the
	/// item's trimmed text, every occurrence replaced; when the region clears
	/// the query or uses a token prefix, the run of non-whitespace before the
	/// caret is stripped first. the caret lands after the inserted text.
	public func insertion(
		item: String,
		in sourceValue: String? = nil,
		caret sourceCaret: Int? = nil
	) -> (value: String, caret: Int) {
		guard let template else { return (sourceValue ?? value, sourceCaret ?? resolvedCaret) }
		let current = sourceValue ?? value
		let offset = sourceValue == nil && sourceCaret == nil
			? resolvedCaret
			: max(0, min(sourceCaret ?? current.count, current.count))
		let head = String(current.prefix(offset))
		let tail = String(current.dropFirst(offset))
		let stripped = (clearsQuery || !prefix.isEmpty) ? FilterPanel.stripTrailingRun(head) : head
		let text = TableSort.trimmed(item)
		let added = FilterPanel.filled(template, with: text)
		let next = stripped + added + tail
		return (next, stripped.count + added.count)
	}

	/// the template with every `{value}` occurrence replaced by `text` (the
	/// item's trimmed label), without Foundation.
	static func filled(_ template: String, with text: String) -> String {
		let marker = Array("{value}")
		let source = Array(template)
		var out = ""
		var index = 0
		while index < source.count {
			if index + marker.count <= source.count, Array(source[index..<(index + marker.count)]) == marker {
				out += text
				index += marker.count
			} else {
				out.append(source[index])
				index += 1
			}
		}
		return out
	}

	/// select an item: insert it (see ``insertion(item:in:caret:)``) and close
	/// the panel. answers the source field's new value and caret.
	@discardableResult
	public mutating func select(item: String, labels: [String]) -> (value: String, caret: Int) {
		_ = labels
		let result = insertion(item: item)
		value = result.value
		caret = result.caret
		isOpen = false
		highlight = nil
		return result
	}

	/// the Enter selection: the highlighted item while the panel is open, else nil.
	public var highlightedSelection: Int? {
		isOpen ? highlight : nil
	}

	/// Escape: close the panel and drop the highlight.
	public mutating func dismiss() {
		isOpen = false
		highlight = nil
	}

	/// the server-open marker a panel renders while the panel is open: the native
	/// popover's `data-popover` (the retired `data-open` token's replacement), nil
	/// while closed. the boot popover bridge calls `showPopover()` on it.
	public var openMarker: String? { isOpen ? "data-popover" : nil }

	/// the run of non-whitespace ending `head` removed (the token the reader was
	/// typing), without Foundation.
	static func stripTrailingRun(_ head: String) -> String {
		var end = head.endIndex
		while end > head.startIndex {
			let before = head.index(before: end)
			let character = head[before]
			if character == " " || character == "\t" || character == "\n" || character == "\r" { break }
			end = before
		}
		return String(head[head.startIndex..<end])
	}
}

// MARK: - the patch door

/// the fragment patch a table/filter handler answers.
///
/// every answer replaces a region whose controls carry stable ids, so the clean
/// morph matches the focused filter field by `id` and keeps it focused with its
/// caret: focus survives the patch without any client script (WA-13).
public enum BehaviourPatch {
	/// replace the region named by a typed target.
	public static func replace(_ target: some DOMTarget, @ViewBuilder content: () -> ViewNode) -> HandlerOutcome {
		.fragments([FragmentUpdate(FragmentPatch.replace(target, content: content))])
	}

	/// replace the region named by its id.
	public static func replace(_ id: String, @ViewBuilder content: () -> ViewNode) -> HandlerOutcome {
		.fragments([FragmentUpdate.replace(id, content: content)])
	}
}