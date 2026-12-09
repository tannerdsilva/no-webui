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

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName("calendar"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onChange) }
        return Element(.div, attributes) {
            Element(.div, [.class(ClassName("calendar__header"))]) {
                Element(.div, [.class(ClassName("calendar__month"))]) { Text(month) }
                Element(.div, [.class(ClassName("calendar__nav"))]) {
                    Element(.button, [.aria([.label(RenderContext.currentStrings.previous)])]) { Text("‹") }
                    Element(.button, [.aria([.label(RenderContext.currentStrings.next)])]) { Text("›") }
                    Element(.button, [.class(ClassName("calendar__today"))]) {
                        Text(RenderContext.currentStrings.today)
                    }
                }
            }
            Element(.div, [.class(ClassName("calendar__grid"))]) {
                weekdays.map { weekday in Element(.div, [.class(ClassName("calendar__weekday"))]) { Text(weekday) } }
                days.enumerated().map { dayNode($0.element, index: $0.offset) }
            }
        }
    }

    /// one day cell: the modifier classes in the order the sheet appends them,
    /// then the routed child id, then the number and its event dots.
    private func dayNode(_ day: Day, index: Int) -> ViewNode {
        var classes = "calendar__day"
        if day.muted { classes += " calendar__day--muted" }
        if day.selected { classes += " calendar__day--selected" }
        if day.today { classes += " calendar__day--today" }
        if day.inRange { classes += " calendar__day--range" }
        if day.events > 0 { classes += " calendar__day--event" }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let id { attributes.append(.id("\(id)-day-\(index)")) }
        return Element(.button, attributes) {
            Text(String(day.num))
            if day.events > 0 {
                Element(.span, [.class(ClassName("calendar__events"))]) {
                    (0..<Swift.min(day.events, 3)).map { _ in
                        Element(.i, [.class(ClassName("calendar__event-dot"))])
                    }
                }
            }
        }.viewNode
    }
}

// MARK: WebUI Date Picker
/// a compact day-grid date picker.
@available(*, deprecated, message: "use DatePicker(month:weekdays:days:id:onChange:)")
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

    public var body: some View {
        DatePicker(
            month: month,
            weekdays: weekdays,
            days: days.map {
                DatePicker.Day(
                    $0.num,
                    muted: $0.muted,
                    disabled: $0.disabled,
                    selected: $0.selected,
                    today: $0.today,
                    rangeStart: $0.rangeStart,
                    rangeEnd: $0.rangeEnd,
                    inRange: $0.inRange
                )
            },
            id: id,
            onChange: onChange
        )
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

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName("tz-picker"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onSelect) }
        return Element(.div, attributes) {
            Element(.div, [.class(ClassName("tz-picker__search"))]) {
                VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.findTimezone)])
            }
            Element(.div, [.class(ClassName("tz-picker__list"))]) {
                entries.enumerated().map { index, entry in
                    var row: [ElementAttribute] = [
                        .class(ClassName("tz" + (entry.selected ? " tz--selected" : ""))),
                    ]
                    if let id { row.append(.id("\(id)-tz-\(index)")) }
                    return Element(.div, row) {
                        Element(.span, [.class(ClassName("tz__city"))]) { Text(entry.city) }
                        Element(.span, [.class(ClassName("tz__offset"))]) { Text(entry.offset) }
                    }
                }
            }
        }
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

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName("country-picker"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onSelect) }
        return Element(.div, attributes) {
            Element(.div, [.class(ClassName("country-picker__search"))]) {
                VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.searchCountries)])
            }
            Element(.div, [.class(ClassName("country-picker__list"))]) {
                entries.enumerated().map { index, entry in
                    var row: [ElementAttribute] = [.class(ClassName("country-picker__row"))]
                    if let id { row.append(.id("\(id)-row-\(index)")) }
                    return Element(.div, row) {
                        Element(.span, [.class(ClassName("country-picker__flag"))]) { Text(entry.flag) }
                        Element(.span, [.class(ClassName("country-picker__name"))]) { Text(entry.name) }
                        Element(.span, [.class(ClassName("country-picker__code"))]) { Text(entry.code) }
                        Element(.span, [.class(ClassName("country-picker__offset"))]) { Text(entry.offset) }
                    }
                }
            }
        }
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

    public var body: some View {
        Element(.div, [.class(ClassName("gantt"))]) {
            Element(.div, [.class(ClassName("gantt__header"))]) {
                Element(.div, [.class(ClassName("gantt__label-col"))]) {
                    Text(RenderContext.currentStrings.tasks)
                }
                Element(.div, [.class(ClassName("gantt__week"))])
            }
            rows.map { row in
                Element(.div, [.class(ClassName("gantt__row"))]) {
                    Element(.div, [.class(ClassName("gantt__label-col gantt__label"))]) { Text(row.label) }
                    Element(.div, [.class(ClassName("gantt__track"))]) {
                        row.bars.map { bar in
                            let stateClass = bar.state.map { Self.classFor($0) } ?? ""
                            return Element(.div, [
                                .class(ClassName("gantt__bar \(stateClass)")),
                                .custom(name: "style", value: "margin-left:\(bar.start * 10)%;width:\(bar.span)px"),
                            ]) {
                                Element(.span, [.class(ClassName("gantt__bar-label"))]) { Text(bar.label) }
                            }
                        }
                    }
                }
            }
        }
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

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName("kanban"))]
        if let id { attributes.append(.id(id)) }
        if let orderInputID { attributes.append(.behavior(Reorder(inputID: orderInputID))) }
        return Group {
            Element(.div, attributes) {
                columns.enumerated().map { columnNode($0.element, index: $0.offset) }
            }
            if let orderInputID {
                VoidElement(.input, [
                    .id(orderInputID),
                    .type("hidden"),
                    .name("order"),
                    .value(""),
                ])
            }
            if let cardInputID {
                VoidElement(.input, [
                    .id(cardInputID),
                    .type("hidden"),
                    .name("cards"),
                    .value(""),
                ])
            }
        }
    }

    /// one column: its reorder id, its header count, then the drag-enabled body.
    private func columnNode(_ column: Column, index: Int) -> ViewNode {
        var columnAttributes: [ElementAttribute] = [.class(ClassName("kanban__column"))]
        if let orderInputID { columnAttributes.append(.id("\(orderInputID)-col-\(index)")) }
        var bodyAttributes: [ElementAttribute] = [.class(ClassName("kanban__body"))]
        if let dragGroup { bodyAttributes.append(.id("\(dragGroup)-body-\(index)")) }
        if let dragGroup, let cardInputID {
            bodyAttributes.append(.behavior(DragSource(group: dragGroup)))
            bodyAttributes.append(.behavior(DropTarget(group: dragGroup)))
            bodyAttributes.append(.behavior(DropOrderInput(inputID: cardInputID)))
        }
        return Element(.div, columnAttributes) {
            Element(.div, [.class(ClassName("kanban__header"))]) {
                Text(column.title)
                Element(.span, [.class(ClassName("kanban__count"))]) { Text(String(column.cards.count)) }
            }
            Element(.div, bodyAttributes) {
                column.cards.enumerated().map { cardNode($0.element, column: index, index: $0.offset) }
            }
        }.viewNode
    }

    /// one card: its per-board id, the drag flag, the tag strip and the meta foot.
    private func cardNode(_ card: Card, column: Int, index: Int) -> ViewNode {
        var attributes: [ElementAttribute] = [
            .class(ClassName("kanban__card" + (card.wip ? " kanban__card--wip" : ""))),
        ]
        if let dragGroup { attributes.append(.id("\(dragGroup)-card-\(column)-\(index)")) }
        if dragGroup != nil { attributes.append(.draggable(true)) }
        return Element(.div, attributes) {
            Text(card.title)
            if !card.tags.isEmpty {
                Element(.div, [.class(ClassName("kanban__card-tags"))]) {
                    card.tags.enumerated().map { tagIndex, tag in
                        let variant = ["kanban__card-tag--blue", "kanban__card-tag--amber", "kanban__card-tag--violet"][tagIndex % 3]
                        return Element(.span, [.class(ClassName("kanban__card-tag \(variant)"))]) { Text(tag) }
                    }
                }
            }
            if !card.meta.isEmpty {
                Element(.div, [.class(ClassName("kanban__card-foot"))]) {
                    Element(.span, [.class(ClassName("kanban__card-meta"))]) { Text(card.meta) }
                }
            }
        }.viewNode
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

    public var body: some View {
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
        let source = model.engine.formulaSource(at: active)
        let formulaText = source.map { "=" + $0 } ?? model.engine.value(at: active).displayText

        /// one preview cell: the engine's evaluated text and its class ladder.
        func cellNode(row: Int, column: Int) -> ViewNode {
            let address = CellAddress(row: row, column: column)
            let value = model.engine.value(at: address)
            let isFormula = model.engine.formulaSource(at: address) != nil
            var classes = "sheet__cell"
            if value.isNumeric { classes += " sheet__cell--num" }
            if isFormula { classes += " sheet__cell--formula" }
            if address == active { classes += " sheet__cell--selected" }
            return Element(.div, [
                .class(ClassName(classes)),
                .data(name: "ref", value: address.a1),
            ]) {
                Text(value.displayText)
            }.viewNode
        }

        /// one grid row: its row head, then the four preview cells.
        func rowNode(_ row: Int) -> ViewNode {
            Group {
                Element(.span, [.class(ClassName("sheet__rowhead"))]) { Text(String(row + 1)) }
                (0..<Self.previewColumns).map { cellNode(row: row, column: $0) }
            }.viewNode
        }

        return Element(.div, [.class(ClassName("sheet"))]) {
            Element(.div, [.class(ClassName("sheet__formula"))]) {
                Element(.span, [.class(ClassName("sheet__cellref"))]) { Text(active.a1) }
                Element(.span, [.class(ClassName("sheet__fx"))]) { Text("fx") }
                Element(.span, [.class(ClassName("sheet__formula-input"))]) { Text(formulaText) }
            }
            Element(.div, [.class(ClassName("sheet__grid"))]) {
                Element(.span, [.class(ClassName("sheet__corner"))])
                (0..<Self.previewColumns).map { column in
                    Element(.span, [.class(ClassName("sheet__colhead"))]) {
                        Text(CellAddress.columnLabel(column))
                    }
                }
                (0..<rows).map { rowNode($0) }
            }
        }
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

    public var body: some View {
        Element(.div, [.class(ClassName("json-tree"))]) {
            nodes.map { treeNode($0) }
        }
    }

    /// one node: the open modifier, the row (toggle glyph, key, punct, leaf) and
    /// the nested children block when the node has any.
    private func treeNode(_ node: Node) -> ViewNode {
        let openClass = node.open ? " json-tree__node--open" : ""
        return Element(.div, [.class(ClassName("json-tree__node\(openClass)"))]) {
            Element(.div, [.class(ClassName("json-tree__row"))]) {
                if !node.children.isEmpty {
                    Element(.span, [.class(ClassName("json-tree__toggle"))])
                }
                Element(.span, [.class(ClassName("json-tree__key"))]) { Text(node.key) }
                Element(.span, [.class(ClassName("json-tree__punct"))]) { Text(": ") }
                if node.children.isEmpty {
                    Element(.span, [.class(ClassName(Self.classFor(node.type)))]) { Text(node.value) }
                }
            }
            if !node.children.isEmpty {
                Element(.div, [.class(ClassName("json-tree__children"))]) {
                    node.children.map { treeNode($0) }
                }
            }
        }.viewNode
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

    public var body: some View {
        Element(.div, [.class(ClassName("diff"))]) {
            Element(.div, [.class(ClassName("diff__header"))]) {
                Element(.span, [.class(ClassName("diff__file"))]) { Text(file) }
                if !stats.isEmpty {
                    Element(.span, [.class(ClassName("diff__stats"))]) { Text(stats) }
                }
            }
            lines.map { line in
                Element(.div, [.class(ClassName("diff__line" + Self.classFor(line.kind)))]) {
                    Element(.span, [.class(ClassName("diff__lineno"))]) { Text(String(line.num)) }
                    Element(.span, [.class(ClassName("diff__content"))]) { Text(line.text) }
                }
            }
        }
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

    public var body: some View {
        Element(.div, [.class(ClassName("terminal"))]) {
            Element(.div, [.class(ClassName("terminal__bar"))]) {
                Element(.span, [.class(ClassName("terminal__dot terminal__dot--r"))])
                Element(.span, [.class(ClassName("terminal__dot terminal__dot--y"))])
                Element(.span, [.class(ClassName("terminal__dot terminal__dot--g"))])
                Element(.span, [.class(ClassName("terminal__title"))]) { Text(title) }
            }
            Element(.div, [.class(ClassName("terminal__body"))]) {
                lines.map { line in
                    Element(.div, [.class(ClassName("terminal__line" + Self.classFor(line.kind)))]) {
                        Text(line.text)
                    }
                }
                Element(.div, [.class(ClassName("terminal__line"))]) {
                    Element(.span, [.class(ClassName("terminal__prompt"))]) { Text("$ ") }
                    Element(.span, [.class(ClassName("terminal__cmd"))])
                }
            }
        }
    }
}

// MARK: WebUI Code Block
/// a code block with a language bar.
public struct WebUICodeBlock: View {
    public let language: String
    public let code: String
    public init(_ code: String, language: String = "swift") { self.code = code; self.language = language }

    public var body: some View {
        Element(.div, [.class(ClassName("codeblock"))]) {
            Element(.div, [.class(ClassName("codeblock__bar"))]) {
                Element(.span, [.class(ClassName("codeblock__lang"))]) { Text(language) }
                Element(.button, [
                    .class(ClassName("code__copy")),
                    .aria([.label(RenderContext.currentStrings.copyLabel)]),
                ]) {
                    Text(RenderContext.currentStrings.copy)
                }
            }
            Element(.pre, [.class(ClassName("codeblock__code"))]) {
                Element(.code) { Text(code) }
            }
        }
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

    public var body: some View {
        Element(.div, [.class(ClassName("masonry"))]) {
            items.map { item in
                Element(.div, [.class(ClassName("masonry__item" + (item.accent ? " masonry__item--accent" : "")))]) {
                    Element(.div, [.class(ClassName("masonry__title"))]) { Text(item.title) }
                    if !item.meta.isEmpty {
                        Element(.div, [.class(ClassName("masonry__meta"))]) { Text(item.meta) }
                    }
                }
            }
        }
    }
}
