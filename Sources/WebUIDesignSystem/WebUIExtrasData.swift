import WebUI
import WebUIWorkspaces

// ============================================================================
// MARK: - Data & rich display extras
// ============================================================================

// MARK: WebUI Calendar
/// a month grid calendar with selectable/today/event days.
public struct WebUICalendar: View {
    public struct Day: Sendable {
        public let num: Int
        public let muted: Bool
        public let selected: Bool
        public let today: Bool
        public let inRange: Bool
        public let events: Int
        public init(_ num: Int, muted: Bool = false, selected: Bool = false, today: Bool = false,
                    inRange: Bool = false, events: Int = 0) {
            self.num = num; self.muted = muted; self.selected = selected; self.today = today
            self.inRange = inRange; self.events = events
        }
    }
    public let month: String
    public let weekdays: [String]
    public let days: [Day]
    /// stable component id — the routing anchor; also prefixes child day ids.
    public let id: String?
    public let onChange: EventHandler?
    public init(month: String, weekdays: [String] = ["S", "M", "T", "W", "T", "F", "S"], days: [Day],
                id: String? = nil, onChange: EventHandler? = nil) {
        self.month = month; self.weekdays = weekdays; self.days = days
        self.id = id; self.onChange = onChange
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attrs = id.map { wiredControlAttributes(id: $0, event: .click, handler: onChange) } ?? ""
        var html = "<div class=\"calendar\"\(attrs)>"
        html += "<div class=\"calendar__header\">"
        html += "<div class=\"calendar__month\">\(htmlEscape(month))</div>"
        html += "<div class=\"calendar__nav\"><button" + Aria.label(RenderContext.currentStrings.previous).render() + ">‹</button><button" + Aria.label(RenderContext.currentStrings.next).render() + ">›</button><button class=\"calendar__today\">\(RenderContext.currentStrings.today)</button></div>"
        html += "</div>"
        html += "<div class=\"calendar__grid\">"
        for wd in weekdays { html += "<div class=\"calendar__weekday\">\(htmlEscape(wd))</div>" }
        for (i, day) in days.enumerated() {
            var cls = "calendar__day"
            if day.muted { cls += " calendar__day--muted" }
            if day.selected { cls += " calendar__day--selected" }
            if day.today { cls += " calendar__day--today" }
            if day.inRange { cls += " calendar__day--range" }
            if day.events > 0 { cls += " calendar__day--event" }
            let dayID = id.map { " id=\"\(htmlEscape($0))-day-\(i)\"" } ?? ""
            html += "<button class=\"\(cls)\"\(dayID)>\(day.num)"
            if day.events > 0 {
                html += "<span class=\"calendar__events\">"
                for _ in 0..<min(day.events, 3) { html += "<i class=\"calendar__event-dot\"></i>" }
                html += "</span>"
            }
            html += "</button>"
        }
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI Date Picker
/// a compact day-grid date picker.
public struct WebUIDatePicker: View {
    public struct Day: Sendable {
        public let num: Int
        public let muted: Bool
        public let disabled: Bool
        public let selected: Bool
        public let today: Bool
        public let rangeStart: Bool
        public let rangeEnd: Bool
        public let inRange: Bool
        public init(_ num: Int, muted: Bool = false, disabled: Bool = false, selected: Bool = false,
                    today: Bool = false, rangeStart: Bool = false, rangeEnd: Bool = false, inRange: Bool = false) {
            self.num = num; self.muted = muted; self.disabled = disabled; self.selected = selected
            self.today = today; self.rangeStart = rangeStart; self.rangeEnd = rangeEnd; self.inRange = inRange
        }
    }
    public let month: String
    public let weekdays: [String]
    public let days: [Day]
    /// stable component id — the routing anchor; also prefixes child day ids.
    public let id: String?
    public let onChange: EventHandler?
    public init(month: String, weekdays: [String] = ["S", "M", "T", "W", "T", "F", "S"], days: [Day],
                id: String? = nil, onChange: EventHandler? = nil) {
        self.month = month; self.weekdays = weekdays; self.days = days
        self.id = id; self.onChange = onChange
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attrs = id.map { wiredControlAttributes(id: $0, event: .click, handler: onChange) } ?? ""
        var html = "<div class=\"date-picker\"\(attrs)>"
        html += "<div class=\"date-picker__header\"><button class=\"date-picker__nav\"" + Aria.label(RenderContext.currentStrings.previous).render() + ">‹</button>"
        html += "<div class=\"date-picker__month\">\(htmlEscape(month))</div>"
        html += "<button class=\"date-picker__nav\"" + Aria.label(RenderContext.currentStrings.next).render() + ">›</button></div>"
        html += "<div class=\"date-picker__grid\">"
        for wd in weekdays { html += "<div class=\"date-picker__weekday\">\(htmlEscape(wd))</div>" }
        for (i, day) in days.enumerated() {
            var cls = "date-picker__day"
            if day.muted { cls += " date-picker__day--muted" }
            if day.disabled { cls += " date-picker__day--disabled" }
            if day.selected { cls += " date-picker__day--selected" }
            if day.today { cls += " date-picker__day--today" }
            if day.rangeStart { cls += " date-picker__day--range-start" }
            if day.rangeEnd { cls += " date-picker__day--range-end" }
            if day.inRange { cls += " date-picker__day--in-range" }
            let dayID = id.map { " id=\"\(htmlEscape($0))-day-\(i)\"" } ?? ""
            html += "<button class=\"\(cls)\"\(dayID)\(day.disabled ? " disabled" : "")>\(day.num)</button>"
        }
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI TimeZone Picker
/// a searchable timezone list.
public struct WebUITimeZonePicker: View {
    public struct Entry: Sendable { public let city: String; public let offset: String; public let selected: Bool
        public init(_ city: String, offset: String, selected: Bool = false) { self.city = city; self.offset = offset; self.selected = selected } }
    public let entries: [Entry]
    /// stable component id — the routing anchor; also prefixes child entry ids.
    public let id: String?
    public let onSelect: EventHandler?
    public init(entries: [Entry], id: String? = nil, onSelect: EventHandler? = nil) {
        self.entries = entries; self.id = id; self.onSelect = onSelect
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attrs = id.map { wiredControlAttributes(id: $0, event: .click, handler: onSelect) } ?? ""
        var html = "<div class=\"tz-picker\"\(attrs)>"
        html += "<div class=\"tz-picker__search\"><input type=\"search\" placeholder=\"\(RenderContext.currentStrings.findTimezone)\"></div>"
        html += "<div class=\"tz-picker__list\">"
        for (i, e) in entries.enumerated() {
            let entryID = id.map { " id=\"\(htmlEscape($0))-tz-\(i)\"" } ?? ""
            html += "<div class=\"tz\(e.selected ? " tz--selected" : "")\"\(entryID)><span class=\"tz__city\">\(htmlEscape(e.city))</span><span class=\"tz__offset\">\(htmlEscape(e.offset))</span></div>"
        }
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI Country Picker
/// a searchable country list with flag/code/offset.
public struct WebUICountryPicker: View {
    public struct Entry: Sendable { public let flag: String; public let name: String; public let code: String; public let offset: String
        public init(flag: String, name: String, code: String, offset: String) { self.flag = flag; self.name = name; self.code = code; self.offset = offset } }
    public let entries: [Entry]
    /// stable component id — the routing anchor; also prefixes child row ids.
    public let id: String?
    public let onSelect: EventHandler?
    public init(entries: [Entry], id: String? = nil, onSelect: EventHandler? = nil) {
        self.entries = entries; self.id = id; self.onSelect = onSelect
    }

    public func render(into buffer: inout HTMLBuffer) {
        let attrs = id.map { wiredControlAttributes(id: $0, event: .click, handler: onSelect) } ?? ""
        var html = "<div class=\"country-picker\"\(attrs)>"
        html += "<div class=\"country-picker__search\"><input type=\"search\" placeholder=\"\(RenderContext.currentStrings.searchCountries)\"></div>"
        html += "<div class=\"country-picker__list\">"
        for (i, e) in entries.enumerated() {
            let rowID = id.map { " id=\"\(htmlEscape($0))-row-\(i)\"" } ?? ""
            html += "<div class=\"country-picker__row\"\(rowID)><span class=\"country-picker__flag\">\(htmlEscape(e.flag))</span>"
            html += "<span class=\"country-picker__name\">\(htmlEscape(e.name))</span>"
            html += "<span class=\"country-picker__code\">\(htmlEscape(e.code))</span>"
            html += "<span class=\"country-picker__offset\">\(htmlEscape(e.offset))</span></div>"
        }
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI Gantt
/// a timeline gantt view with task bars.
public struct WebUIGantt: View {
    public struct Bar: Sendable { public let label: String; public let start: Int; public let span: Int; public let state: GanttBarState?
        public init(_ label: String, start: Int, span: Int, state: GanttBarState? = nil) { self.label = label; self.start = start; self.span = span; self.state = state } }
    public struct Row: Sendable { public let label: String; public let bars: [Bar]
        public init(_ label: String, bars: [Bar]) { self.label = label; self.bars = bars } }
    public let rows: [Row]
    public init(rows: [Row]) { self.rows = rows }

    /// this component's own class for a shared bar state — the sheet ships these
    /// three fragments; `nil` is the unstyled bar the 1.x empty default rendered.
    private static func classFor(_ state: GanttBarState) -> String {
        switch state {
            case .active: return "gantt__bar--active"
            case .done: return "gantt__bar--done"
            case .warn: return "gantt__bar--warn"
        }
    }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"gantt\">"
        html += "<div class=\"gantt__header\"><div class=\"gantt__label-col\">\(RenderContext.currentStrings.tasks)</div><div class=\"gantt__week\"></div></div>"
        for row in rows {
            html += "<div class=\"gantt__row\"><div class=\"gantt__label-col gantt__label\">\(htmlEscape(row.label))</div><div class=\"gantt__track\">"
            for bar in row.bars {
                let stateClass = bar.state.map { Self.classFor($0) } ?? ""
                html += "<div class=\"gantt__bar \(stateClass)\" style=\"margin-left:\(bar.start * 10)%;width:\(bar.span)px\"><span class=\"gantt__bar-label\">\(htmlEscape(bar.label))</span></div>"
            }
            html += "</div></div>"
        }
        html += "</div>"
        buffer.append(html)
    }
}

// MARK: WebUI Kanban
/// a column-based kanban board.
public struct WebUIKanban: View {
    public struct Card: Sendable { public let title: String; public let meta: String; public let tags: [String]; public let wip: Bool
        public init(_ title: String, meta: String = "", tags: [String] = [], wip: Bool = false) { self.title = title; self.meta = meta; self.tags = tags; self.wip = wip } }
    public struct Column: Sendable { public let title: String; public let cards: [Card]
        public init(_ title: String, cards: [Card]) { self.title = title; self.cards = cards } }
    public let columns: [Column]
    /// stable board id. when set (or when `reorderInputID` is) the board emits
    /// `data-reorder` and a hidden input the new column order is written into.
    /// the board's id-bearing direct children are the reorder items, so each
    /// column gets `id == "<orderInputID>-col-<index>"` — without ids the
    /// engine has nothing to reorder and the drag writes an empty order.
    ///
    /// the same id arms cross-column card drag: every column body becomes a
    /// `data-drag-source` + `data-drop-target` for the board's group, each card
    /// gets an id and `draggable="true"`, and the engine writes the whole
    /// arrangement (`{"<body-id>": ["<card-id>", …]}`) into the hidden
    /// `"<id>-cards"` input after a drop. with no id the board is inert — no
    /// drag attributes, no card ids, nothing that promises a move the page
    /// cannot deliver.
    public let id: String?
    /// the hidden input the engine writes the dragged order into. `nil` derives
    /// `"<id>-order"` from `id`; with neither, the board is inert — no attribute,
    /// no input, nothing that promises a reorder the page cannot deliver.
    public let reorderInputID: String?

    public init(columns: [Column], id: String? = nil, reorderInputID: String? = nil) {
        self.columns = columns; self.id = id; self.reorderInputID = reorderInputID
    }

    /// the hidden input's id, or `nil` when the board names neither.
    private var orderInputID: String? {
        if let reorderInputID, !reorderInputID.isEmpty { return reorderInputID }
        if let id, !id.isEmpty { return "\(id)-order" }
        return nil
    }

    /// the drag group and its order input; both `nil` when the board has no id.
    private var dragGroup: String? {
        guard let id, !id.isEmpty else { return nil }
        return id
    }

    private var cardInputID: String? {
        dragGroup.map { "\($0)-cards" }
    }

    /// ` id="<escaped>"`, the one spelling of an id attribute.
    private static func idAttribute(_ value: String) -> String {
        " id=\"" + htmlEscape(value) + "\""
    }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"kanban\""
        if let id { html += " id=\"\(htmlEscape(id))\"" }
        if let orderInputID { html += Reorder(inputID: orderInputID).serializedAttribute }
        html += ">"
        for (index, column) in columns.enumerated() {
            let columnID = orderInputID.map { Self.idAttribute("\($0)-col-\(index)") } ?? ""
            let bodyID = dragGroup.map { Self.idAttribute("\($0)-body-\(index)") } ?? ""
            var dragAttributes = ""
            if let dragGroup, let cardInputID {
                dragAttributes += DragSource(group: dragGroup).attribute().serializedAttribute
                dragAttributes += DropTarget(group: dragGroup).attribute().serializedAttribute
                dragAttributes += DropOrderInput(inputID: cardInputID).attribute().serializedAttribute
            }
            html += "<div class=\"kanban__column\"\(columnID)><div class=\"kanban__header\">\(htmlEscape(column.title))<span class=\"kanban__count\">\(column.cards.count)</span></div><div class=\"kanban__body\"\(bodyID)\(dragAttributes)>"
            for (cardIndex, card) in column.cards.enumerated() {
                let cardID = dragGroup.map { Self.idAttribute("\($0)-card-\(index)-\(cardIndex)") } ?? ""
                let dragAttribute = dragGroup == nil ? "" : " draggable=\"true\""
                html += "<div class=\"kanban__card\(card.wip ? " kanban__card--wip" : "")\"\(cardID)\(dragAttribute)>\(htmlEscape(card.title))"
                if !card.tags.isEmpty {
                    html += "<div class=\"kanban__card-tags\">"
                    for (i, tag) in card.tags.enumerated() {
                        let variant = ["kanban__card-tag--blue", "kanban__card-tag--amber", "kanban__card-tag--violet"][i % 3]
                        html += "<span class=\"kanban__card-tag \(variant)\">\(htmlEscape(tag))</span>"
                    }
                    html += "</div>"
                }
                if !card.meta.isEmpty { html += "<div class=\"kanban__card-foot\"><span class=\"kanban__card-meta\">\(htmlEscape(card.meta))</span></div>" }
                html += "</div>"
            }
            html += "</div></div>"
        }
        html += "</div>"
        if let orderInputID {
            html += "<input id=\"\(htmlEscape(orderInputID))\" type=\"hidden\" name=\"order\" value=\"\">"
        }
        if let cardInputID {
            html += "<input id=\"\(htmlEscape(cardInputID))\" type=\"hidden\" name=\"cards\" value=\"\">"
        }
        buffer.append(html)
    }
}

// MARK: WebUI Data Sheet
/// a spreadsheet-style grid with a formula bar, rendered from the real grid
/// engine (d14).
///
/// the cells no longer paint a static mockup: each one is seeded into a
/// ``SheetModel``, formulas go through the lexer/parser and the dirty dag, and
/// the markup shows the engine's evaluated values. the visible window is the
/// resolved frame's first rows — a server preview, not the million-row canvas
/// surface (which is the `SheetsLite` island). a formula cell carries
/// `.sheet__cell--formula` and the formula bar shows its source, so what the
/// reader sees and what the engine computed cannot disagree.
public struct WebUIDataSheet: View {
    /// how many rows the server preview shows.
    public static let previewRows = 14
    /// how many data columns the preview shows (the stylesheet's five-column
    /// grid is the gutter plus these four).
    public static let previewColumns = 4

    public struct Cell: Sendable { public let ref: String; public let value: String; public let num: Bool; public let selected: Bool
        public init(_ ref: String, _ value: String, num: Bool = false, selected: Bool = false) { self.ref = ref; self.value = value; self.num = num; self.selected = selected } }
    public let cells: [Cell]
    public init(cells: [Cell]) { self.cells = cells }

    public func render(into buffer: inout HTMLBuffer) {
        var model = SheetModel(rows: min(64, max(Self.previewRows + 1, 24)), columns: 8)
        model.geometry.frozenRows = 0
        model.geometry.frozenColumns = 0
        var selected: CellAddress?
        var highestRow = 0
        for cell in cells {
            guard let address = CellAddress(a1: cell.ref) else { continue }
            highestRow = max(highestRow, address.row)
            if cell.value.hasPrefix("=") {
                model.engine.setFormula(cell.value, at: address)
            } else if cell.num, let number = Double(cell.value) {
                model.engine.setValue(.number(number), at: address)
            } else {
                model.engine.setValue(.text(cell.value), at: address)
            }
            if cell.selected { selected = address }
        }
        model.engine.evaluateDirty()
        let active = selected ?? CellAddress(row: 0, column: 0)
        model.selection.select(active)

        let rows = min(24, max(Self.previewRows, highestRow + 1))
        var html = "<div class=\"sheet\">"
        html += "<div class=\"sheet__formula\"><span class=\"sheet__cellref\">\(active.a1)</span>"
        html += "<span class=\"sheet__fx\">fx</span>"
        let source = model.engine.formulaSource(at: active)
        let formulaText = source.map { "=" + $0 } ?? model.engine.value(at: active).displayText
        html += "<span class=\"sheet__formula-input\">\(htmlEscape(formulaText))</span></div>"
        html += "<div class=\"sheet__grid\">"
        html += "<span class=\"sheet__corner\"></span>"
        for column in 0..<Self.previewColumns {
            html += "<span class=\"sheet__colhead\">\(CellAddress.columnLabel(column))</span>"
        }
        for row in 0..<rows {
            html += "<span class=\"sheet__rowhead\">\(row + 1)</span>"
            for column in 0..<Self.previewColumns {
                let address = CellAddress(row: row, column: column)
                let value = model.engine.value(at: address)
                let isFormula = model.engine.formulaSource(at: address) != nil
                var classes = "sheet__cell"
                if value.isNumeric { classes += " sheet__cell--num" }
                if isFormula { classes += " sheet__cell--formula" }
                if address == active { classes += " sheet__cell--selected" }
                html += "<div class=\"\(classes)\" data-ref=\"\(address.a1)\">\(htmlEscape(value.displayText))</div>"
            }
        }
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI Json Tree
/// a collapsible JSON viewer.
public struct WebUIJsonTree: View {
    public struct Node: Sendable { public let key: String; public let value: String; public let type: JsonNodeType; public let open: Bool; public let children: [Node]
        public init(_ key: String, value: String, type: JsonNodeType = .string, open: Bool = false, children: [Node] = []) { self.key = key; self.value = value; self.type = type; self.open = open; self.children = children } }
    public let nodes: [Node]
    public init(nodes: [Node]) { self.nodes = nodes }

    /// this component's own class for a shared leaf type — the sheet's four leaf
    /// fragments, which is also why there is no `object`/`array` case to map.
    private static func classFor(_ type: JsonNodeType) -> String {
        switch type {
            case .string: return "json-tree__str"
            case .number: return "json-tree__num"
            case .boolean: return "json-tree__bool"
            case .null: return "json-tree__null"
        }
    }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"json-tree\">"
        for node in nodes { html += renderNode(node) }
        html += "</div>"
        buffer.append(html)
    }

    private func renderNode(_ node: Node) -> String {
        let openClass = node.open ? " json-tree__node--open" : ""
        var html = "<div class=\"json-tree__node\(openClass)\">"
        html += "<div class=\"json-tree__row\">"
        if !node.children.isEmpty { html += "<span class=\"json-tree__toggle\"></span>" }
        html += "<span class=\"json-tree__key\">\(htmlEscape(node.key))</span><span class=\"json-tree__punct\">: </span>"
        if node.children.isEmpty {
            html += "<span class=\"\(Self.classFor(node.type))\">\(htmlEscape(node.value))</span>"
        }
        html += "</div>"
        if !node.children.isEmpty {
            html += "<div class=\"json-tree__children\">"
            for child in node.children { html += renderNode(child) }
            html += "</div>"
        }
        html += "</div>"
        return html
    }
}

// MARK: WebUI Diff
/// a unified diff view.
public struct WebUIDiff: View {
    public struct Line: Sendable { public let kind: DiffLineKind; public let num: Int; public let text: String
        public init(_ kind: DiffLineKind, num: Int, text: String) { self.kind = kind; self.num = num; self.text = text } }
    public let file: String
    public let stats: String
    public let lines: [Line]
    public init(file: String, stats: String = "", lines: [Line]) { self.file = file; self.stats = stats; self.lines = lines }

    /// this component's own class for a shared line kind — same four bytes,
    /// `context` included (the 1.x `default:` branch).
    private static func classFor(_ kind: DiffLineKind) -> String {
        switch kind {
            case .context: return " diff__line--ctx"
            case .added: return " diff__line--add"
            case .removed: return " diff__line--del"
            case .header: return " diff__line--hunk"
        }
    }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"diff\">"
        html += "<div class=\"diff__header\"><span class=\"diff__file\">\(htmlEscape(file))</span>"
        if !stats.isEmpty { html += "<span class=\"diff__stats\">\(htmlEscape(stats))</span>" }
        html += "</div>"
        for line in lines {
            let cls = "diff__line" + Self.classFor(line.kind)
            html += "<div class=\"\(cls)\"><span class=\"diff__lineno\">\(line.num)</span><span class=\"diff__content\">\(htmlEscape(line.text))</span></div>"
        }
        html += "</div>"
        buffer.append(html)
    }
}

// MARK: WebUI Terminal
/// a terminal window with a title bar and output lines.
public struct WebUITerminal: View {
    public struct Line: Sendable { public let kind: TerminalLineKind; public let text: String
        public init(_ kind: TerminalLineKind, text: String) { self.kind = kind; self.text = text } }
    public let title: String
    public let lines: [Line]
    public init(title: String = "terminal", lines: [Line]) { self.title = title; self.lines = lines }

    /// this component's own class for a shared line kind — `plain` is the empty
    /// fragment the 1.x `default:` branch rendered.
    private static func classFor(_ kind: TerminalLineKind) -> String {
        switch kind {
            case .plain: return ""
            case .ok: return " terminal__line--ok"
            case .warn: return " terminal__line--warn"
            case .error: return " terminal__line--err"
        }
    }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"terminal\">"
        html += "<div class=\"terminal__bar\"><span class=\"terminal__dot terminal__dot--r\"></span><span class=\"terminal__dot terminal__dot--y\"></span><span class=\"terminal__dot terminal__dot--g\"></span><span class=\"terminal__title\">\(htmlEscape(title))</span></div>"
        html += "<div class=\"terminal__body\">"
        for line in lines {
            let cls = "terminal__line" + Self.classFor(line.kind)
            html += "<div class=\"\(cls)\">\(htmlEscape(line.text))</div>"
        }
        html += "<div class=\"terminal__line\"><span class=\"terminal__prompt\">$ </span><span class=\"terminal__cmd\"></span></div>"
        html += "</div></div>"
        buffer.append(html)
    }
}

// MARK: WebUI Code Block
/// a code block with a language bar.
public struct WebUICodeBlock: View {
    public let language: String
    public let code: String
    public init(_ code: String, language: String = "swift") { self.code = code; self.language = language }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"codeblock\">"
        html += "<div class=\"codeblock__bar\"><span class=\"codeblock__lang\">\(htmlEscape(language))</span><button class=\"code__copy\"" + Aria.label(RenderContext.currentStrings.copyLabel).render() + ">\(RenderContext.currentStrings.copy)</button></div>"
        html += "<pre class=\"codeblock__code\"><code>\(htmlEscape(code))</code></pre>"
        html += "</div>"
        buffer.append(html)
    }
}

// MARK: WebUI Bar Chart

// MARK: WebUI Line Chart

// MARK: WebUI Donut

// MARK: WebUI Masonry
/// a masonry grid of media/content cards.
public struct WebUIMasonry: View {
    public struct Item: Sendable { public let title: String; public let meta: String; public let accent: Bool
        public init(_ title: String, meta: String = "", accent: Bool = false) { self.title = title; self.meta = meta; self.accent = accent } }
    public let items: [Item]
    public init(items: [Item]) { self.items = items }

    public func render(into buffer: inout HTMLBuffer) {
        var html = "<div class=\"masonry\">"
        for item in items {
            html += "<div class=\"masonry__item\(item.accent ? " masonry__item--accent" : "")\">"
            html += "<div class=\"masonry__title\">\(htmlEscape(item.title))</div>"
            if !item.meta.isEmpty { html += "<div class=\"masonry__meta\">\(htmlEscape(item.meta))</div>" }
            html += "</div>"
        }
        html += "</div>"
        buffer.append(html)
    }
}

