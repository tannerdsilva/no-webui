import Logging
import WebUI
import WebUIWorkspaces

// ============================================================================
// MARK: - Data & rich display extras
// ============================================================================

// MARK: - Structural identity

/// the identity a data component's children derive from.
///
/// one token is the whole value. a component the caller named mints its token
/// from that readable id, so two calendars — or two boards — on one page keep
/// distinct child ids; a component the caller left unnamed falls back to the
/// domain token its own declaration names (the shape ``ChartRoot/automatic``
/// uses), so a child id is always a token derivation
/// (`root.child("calendar.day").child(index)`) and never a string folded from
/// another string.
struct DataIdentity: Sendable, Hashable {
    /// the 8-byte identity every child id derives from.
    let token: IDToken

    /// the identity for a component the caller may have named.
    ///
    /// `domain` names the component family, not one instance: it is folded only
    /// when the caller named no id, so an id-less component still derives a
    /// token from its own declaration instead of from a fallback string.
    init(_ id: String?, domain: StaticString) {
        if let id, !id.isEmpty {
            self.token = MintedDOMTarget(id).token
        } else {
            self.token = IDToken.root.child(domain)
        }
    }
}

// MARK: WebUI TimeZone Picker
/// a searchable timezone list.
public struct WebUITimeZonePicker: View {
    public struct Entry: Sendable { public let city: String; public let offset: String; public let selected: Bool
        public init(_ city: String, offset: String, selected: Bool = false) { self.city = city; self.offset = offset; self.selected = selected } }
    public let entries: [Entry]
    /// stable component id — the routing anchor; also seeds the entry ids.
    public let id: String?
    public let onSelect: OutcomeHandler?
    public init(entries: [Entry], id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.entries = entries; self.id = id; self.onSelect = onSelect
    }

    public var body: some View {
        let identity = DataIdentity(id, domain: "time-zone-picker")
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.tzPicker)]
        if let id {
            attributes += wiredControlAttributeList(id: id, event: .click, outcome: onSelect)
        } else {
            attributes.append(.idToken(identity.token))
        }
        return Element(.div, attributes) {
            Element(.div, [.sheetClass(SheetClass.tzPickerSearch)]) {
                VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.findTimezone)])
            }
            Element(.div, [.sheetClass(SheetClass.tzPickerList)]) {
                entries.enumerated().map { index, entry in
                    let selectedClass = entry.selected ? " " + SheetClass.tzSelected.css : ""
                    var row: [ElementAttribute] = [.class(ClassName(SheetClass.tz.css + selectedClass))]
                    row.append(.idToken(identity.token.child("time-zone-picker.entry").child(index)))
                    return Element(.div, row) {
                        Element(.span, [.sheetClass(SheetClass.tzCity)]) { Text(entry.city) }
                        Element(.span, [.sheetClass(SheetClass.tzOffset)]) { Text(entry.offset) }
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
    /// stable component id — the routing anchor; also seeds the row ids.
    public let id: String?
    public let onSelect: OutcomeHandler?
    public init(entries: [Entry], id: String? = nil, onSelect: OutcomeHandler? = nil) {
        self.entries = entries; self.id = id; self.onSelect = onSelect
    }

    public var body: some View {
        let identity = DataIdentity(id, domain: "country-picker")
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.countryPicker)]
        if let id {
            attributes += wiredControlAttributeList(id: id, event: .click, outcome: onSelect)
        } else {
            attributes.append(.idToken(identity.token))
        }
        return Element(.div, attributes) {
            Element(.div, [.sheetClass(SheetClass.countryPickerSearch)]) {
                VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.searchCountries)])
            }
            Element(.div, [.sheetClass(SheetClass.countryPickerList)]) {
                entries.enumerated().map { index, entry in
                    var row: [ElementAttribute] = [.sheetClass(SheetClass.countryPickerRow)]
                    row.append(.idToken(identity.token.child("country-picker.row").child(index)))
                    return Element(.div, row) {
                        Element(.span, [.sheetClass(SheetClass.countryPickerFlag)]) { Text(entry.flag) }
                        Element(.span, [.sheetClass(SheetClass.countryPickerName)]) { Text(entry.name) }
                        Element(.span, [.sheetClass(SheetClass.countryPickerCode)]) { Text(entry.code) }
                        Element(.span, [.sheetClass(SheetClass.countryPickerOffset)]) { Text(entry.offset) }
                    }
                }
            }
        }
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
///
/// presentational only: the sheet keeps one region — its root token id — and
/// the preview cells carry `data-ref` and their classes with no per-cell id,
/// so a tab switch or selection move ships the single root fragment.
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
        let identity = DataIdentity(nil, domain: "data-sheet")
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
            var classes = SheetClass.sheetCell.css
            if value.isNumeric { classes += " " + SheetClass.sheetCellNum.css }
            if isFormula { classes += " " + SheetClass.sheetCellFormula.css }
            if address == active { classes += " " + SheetClass.sheetCellSelected.css }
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
                Element(.span, [.sheetClass(SheetClass.sheetRowhead)]) { Text(String(row + 1)) }
                (0..<Self.previewColumns).map { cellNode(row: row, column: $0) }
            }.viewNode
        }

        return Element(.div, [.sheetClass(SheetClass.sheet), .idToken(identity.token)]) {
            Element(.div, [.sheetClass(SheetClass.sheetFormula)]) {
                Element(.span, [.sheetClass(SheetClass.sheetCellref)]) { Text(active.a1) }
                Element(.span, [.sheetClass(SheetClass.sheetFx)]) { Text("fx") }
                Element(.span, [.sheetClass(SheetClass.sheetFormulaInput)]) { Text(formulaText) }
            }
            Element(.div, [.sheetClass(SheetClass.sheetGrid)]) {
                Element(.span, [.sheetClass(SheetClass.sheetCorner)])
                (0..<Self.previewColumns).map { column in
                    Element(.span, [.sheetClass(SheetClass.sheetColhead)]) {
                        Text(CellAddress.columnLabel(column))
                    }
                }
                (0..<rows).map { rowNode($0) }
            }
        }
    }
}

// MARK: WebUI Json Tree
/// one toggle click: `me` is the tree root, `identity` the node's derived path.
public typealias JsonTreeToggleHandler = @Sendable (ElementRef, String) async throws -> HandlerOutcome

/// a collapsible JSON viewer.
public struct WebUIJsonTree: View {
    public struct Node: Sendable { public let key: String; public let value: String; public let type: JsonNodeType; public let open: Bool; public let children: [Node]
        public init(_ key: String, value: String, type: JsonNodeType = .string, open: Bool = false, children: [Node] = []) { self.key = key; self.value = value; self.type = type; self.open = open; self.children = children } }
    public let nodes: [Node]
    /// stable tree id; required for routing (same rule as `WebUIPagination`/`WebUITable`).
    public let id: String?
    public var onToggle: JsonTreeToggleHandler?
    private static let log = Logger(label: "webui.json-tree")

    public init(nodes: [Node], id: String? = nil) {
        self.nodes = nodes
        self.id = id
        self.onToggle = nil
    }

    /// attach the per-node toggle handler: `(me, identity)` where `me` is the
    /// tree root and `identity` the clicked node's derived path.
    public func onToggle(_ handler: @escaping JsonTreeToggleHandler) -> Self {
        var copy = self
        copy.onToggle = handler
        return copy
    }

    /// this component's own token for a shared leaf type — the sheet's four leaf
    /// fragments, which is also why there is no `object`/`array` case to map.
    private static func classFor(_ type: JsonNodeType) -> SheetClass {
        switch type {
            case .string: return .jsonTreeStr
            case .number: return .jsonTreeNum
            case .boolean: return .jsonTreeBool
            case .null: return .jsonTreeNull
        }
    }

    public var body: some View {
        // a handler without a stable id has nothing to route: warn once and
        // render the same static tree the unwired component renders.
        if onToggle != nil, id == nil {
            Self.log.warning("WebUIJsonTree: typed handlers require a stable `id:` for routing; rendering controls statically.")
        }
        let rootID: String? = (onToggle != nil && id != nil) ? id : nil
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.jsonTree)]
        var control: ControlBinding?
        if let rootID, let onToggle {
            attributes.append(.id(rootID))
            let prefix = rootID + "-toggle-"
            let handler: OutcomeHandler = { event in
                guard let target = event.targetID, target.hasPrefix(prefix) else { return .fragments([]) }
                return try await onToggle(ElementRef.stable(rootID), String(target.dropFirst(prefix.count)))
            }
            control = ControlBinding(id: ComponentID(seed: rootID), event: .click, outcome: handler)
        }
        return Element(.div, attributes, control: control) {
            nodes.enumerated().map { index, node in
                treeNode(node, identity: "\(node.key)[\(index)]", rootID: rootID)
            }
        }
    }

    /// one node: the open modifier, the row (toggle glyph, key, punct, leaf) and
    /// the nested children block when the node has any.
    ///
    /// `identity` is the node's derived path: `"<key>[<i>]"` at the root,
    /// `parent + "." + "<key>[<i>]"` below it. duplicate keys get distinct
    /// indices, and the path only ever reaches an `id=` attribute.
    private func treeNode(_ node: Node, identity: String, rootID: String?) -> ViewNode {
        let openClass = node.open ? " " + SheetClass.jsonTreeNodeOpen.css : ""
        return Element(.div, [.class(ClassName(SheetClass.jsonTreeNode.css + openClass))]) {
            Element(.div, [.sheetClass(SheetClass.jsonTreeRow)]) {
                if !node.children.isEmpty {
                    if let rootID {
                        let toggleID = "\(rootID)-toggle-\(identity)"
                        Element(.span, [
                            .sheetClass(SheetClass.jsonTreeToggle),
                            .id(toggleID),
                            .role(.button),
                            .tabindex(0),
                            .aria([.expanded(node.open ? .yes : .no), .label(node.key)]),
                        ])
                    } else {
                        Element(.span, [.sheetClass(SheetClass.jsonTreeToggle)])
                    }
                }
                Element(.span, [.sheetClass(SheetClass.jsonTreeKey)]) { Text(node.key) }
                Element(.span, [.sheetClass(SheetClass.jsonTreePunct)]) { Text(": ") }
                if node.children.isEmpty {
                    Element(.span, [.sheetClass(Self.classFor(node.type))]) { Text(node.value) }
                }
            }
            if !node.children.isEmpty {
                Element(.div, [.sheetClass(SheetClass.jsonTreeChildren)]) {
                    node.children.enumerated().map { index, child in
                        treeNode(child, identity: identity + "." + "\(child.key)[\(index)]", rootID: rootID)
                    }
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

    /// this component's own token for a shared line kind — `context` included
    /// (the 1.x `default:` branch).
    private static func classFor(_ kind: DiffLineKind) -> SheetClass {
        switch kind {
            case .context: return .diffLineCtx
            case .added: return .diffLineAdd
            case .removed: return .diffLineDel
            case .header: return .diffLineHunk
        }
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.diff)]) {
            Element(.div, [.sheetClass(SheetClass.diffHeader)]) {
                Element(.span, [.sheetClass(SheetClass.diffFile)]) { Text(file) }
                if !stats.isEmpty {
                    Element(.span, [.sheetClass(SheetClass.diffStats)]) { Text(stats) }
                }
            }
            lines.map { line in
                Element(.div, [.class(ClassName(SheetClass.diffLine.css + " " + Self.classFor(line.kind).css))]) {
                    Element(.span, [.sheetClass(SheetClass.diffLineno)]) { Text(String(line.num)) }
                    Element(.span, [.sheetClass(SheetClass.diffContent)]) { Text(line.text) }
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

    /// this component's own token for a shared line kind — `plain` is the empty
    /// fragment the 1.x `default:` branch rendered.
    private static func classFor(_ kind: TerminalLineKind) -> SheetClass? {
        switch kind {
            case .plain: return nil
            case .ok: return .terminalLineOk
            case .warn: return .terminalLineWarn
            case .error: return .terminalLineErr
        }
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.terminal)]) {
            Element(.div, [.sheetClass(SheetClass.terminalBar)]) {
                Element(.span, [.sheetClass(SheetClass.terminalDot), .sheetClass(SheetClass.terminalDotR)])
                Element(.span, [.sheetClass(SheetClass.terminalDot), .sheetClass(SheetClass.terminalDotY)])
                Element(.span, [.sheetClass(SheetClass.terminalDot), .sheetClass(SheetClass.terminalDotG)])
                Element(.span, [.sheetClass(SheetClass.terminalTitle)]) { Text(title) }
            }
            Element(.div, [.sheetClass(SheetClass.terminalBody)]) {
                lines.map { line in
                    let kindClass = Self.classFor(line.kind).map { " " + $0.css } ?? ""
                    return Element(.div, [.class(ClassName(SheetClass.terminalLine.css + kindClass))]) {
                        Text(line.text)
                    }
                }
                Element(.div, [.sheetClass(SheetClass.terminalLine)]) {
                    Element(.span, [.sheetClass(SheetClass.terminalPrompt)]) { Text("$ ") }
                    Element(.span, [.sheetClass(SheetClass.terminalCmd)])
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
        Element(.div, [.sheetClass(SheetClass.codeblock)]) {
            Element(.div, [.sheetClass(SheetClass.codeblockBar)]) {
                Element(.span, [.sheetClass(SheetClass.codeblockLang)]) { Text(language) }
                Element(.button, [
                    .sheetClass(SheetClass.codeCopy),
                    .aria([.label(RenderContext.currentStrings.copyLabel)]),
                ]) {
                    Text(RenderContext.currentStrings.copy)
                }
            }
            Element(.pre, [.sheetClass(SheetClass.codeblockCode)]) {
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
        Element(.div, [.sheetClass(SheetClass.masonry)]) {
            items.map { item in
                let accentClass = item.accent ? " " + SheetClass.masonryItemAccent.css : ""
                return Element(.div, [.class(ClassName(SheetClass.masonryItem.css + accentClass))]) {
                    Element(.div, [.sheetClass(SheetClass.masonryTitle)]) { Text(item.title) }
                    if !item.meta.isEmpty {
                        Element(.div, [.sheetClass(SheetClass.masonryMeta)]) { Text(item.meta) }
                    }
                }
            }
        }
    }
}

