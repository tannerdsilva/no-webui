import WebUI

// MARK: WebUI Kanban
/// a column-based kanban board.
///
/// the board is a CSS grid (`repeat(auto-fit, minmax(min(16rem, 100%), 1fr))`):
/// columns sit in one row on a wide viewport and stack on a narrow one.
///
/// with an `id` (or a `reorderInputID`) the board arms the engine's reorder and
/// cross-column drag consequences: each column is an id-bearing reorder item,
/// each column body names the board's minted ``DragGroup``, each card is a
/// draggable id-bearing item, and the hidden `order`/`cards` inputs receive the
/// arrangement. a caller-supplied `Column.id` / `Card.id` is the rendered id and
/// therefore the id reported in `Order`; a nil one falls back to the minted
/// token dom id. with neither the board is inert — no drag attribute, no card
/// ids, nothing that promises a move the page cannot deliver.
///
/// `onReorder(_:)` wires the board's declared `reorder` event: the kernel
/// dispatches it after a drop with the written arrangement, the component
/// decodes it into an `Order`, and the closure receives the board's `ElementRef`
/// plus that `Order`.
///
/// `onMove(_:)` adds a built-in, server-rendered keyboard Move menu to every
/// card: a native `<details>` disclosure using the sheet's existing menu and
/// button classes (44 px touch targets, zero new JavaScript) with one entry per
/// other column. choosing an entry dispatches a click to the server, which
/// hands the handler a ``MoveIntent`` naming the card, the column it left and
/// the column it should land in. drag-and-drop `onReorder` is untouched when
/// both are attached.
public struct WebUIKanban: View {
    public struct Card: Sendable {
        public let id: String?
        public let title: String
        public let meta: String
        public let tags: [String]
        public let wip: Bool
        /// when set, the card title renders as a link `<a href>`.
        public let href: String?
        /// the wired click handler attached to the card root.
        public let onSelect: OutcomeHandler?
        /// `id` is the card's rendered id (and the id reported in `Order.cards`);
        /// `nil` mints one from the board identity. note `id:` sits second, so
        /// the meta label is required when passing meta/tags/wip.
        public init(_ title: String, id: String? = nil, meta: String = "", tags: [String] = [], wip: Bool = false, href: String? = nil, onSelect: OutcomeHandler? = nil) {
            self.id = id; self.title = title; self.meta = meta; self.tags = tags; self.wip = wip
            self.href = href; self.onSelect = onSelect
        }
    }
    public struct Column: Sendable {
        public let id: String?
        public let title: String
        public let cards: [Card]
        /// `id` is the column's rendered id (and the id reported in `Order.columns`);
        /// `nil` mints one from the board identity.
        public init(_ title: String, id: String? = nil, cards: [Card]) {
            self.id = id; self.title = title; self.cards = cards
        }
    }
    /// the arrangement a reorder reports: the column ids in order and, per
    /// column body id, the card ids in that body.
    ///
    /// read placements back by **column id** through ``cardsByColumnID`` or
    /// ``orderedCardIDs(byColumnID:)`` — the column id is the caller's
    /// ``Column/id`` (or the board's minted column id), never the board's
    /// internal column-body DOM id, so a consumer never re-derives a minted
    /// token path. the body-id-keyed ``cards`` dictionary stays for source
    /// compatibility.
    public struct Order: Sendable, Equatable {
        public let columns: [String]
        public let cards: [String: [String]]
        /// per column id (the ids in the board's ``columns`` as rendered), the
        /// card ids that column's body reported. the board fills this at its
        /// own `onReorder` door, where it knows the body ids it minted; a
        /// manually decoded ``init(event:)`` order leaves it empty.
        public let cardsByColumnID: [String: [String]]
        public init(columns: [String], cards: [String: [String]], cardsByColumnID: [String: [String]] = [:]) {
            self.columns = columns; self.cards = cards; self.cardsByColumnID = cardsByColumnID
        }
        /// the card ids that landed in the column named by `columnID` (the
        /// caller's ``Column/id``), or `[]` when the payload carried none.
        public func orderedCardIDs(byColumnID columnID: String) -> [String] {
            cardsByColumnID[columnID] ?? []
        }
        /// decode the kernel's `reorder` payload: `data["order"]` is the array
        /// of column ids, `data["cards"]` the object of body id → card id array.
        public init?(event: EventData) {
            guard let decoded = Order.decode(event) else { return nil }
            self.init(columns: decoded.columns, cards: decoded.cards)
        }
        /// decode a `reorder` payload and resolve the body-id keyed `cards`
        /// back onto the rendered column ids, so ``cardsByColumnID`` reads
        /// without the consumer naming the board's internal body-id token.
        init?(event: EventData, bodyToColumnID: [String: String]) {
            guard let decoded = Order.decode(event) else { return nil }
            var byColumn: [String: [String]] = [:]
            for (bodyID, ids) in decoded.cards {
                if let columnID = bodyToColumnID[bodyID] { byColumn[columnID] = ids }
            }
            self.init(columns: decoded.columns, cards: decoded.cards, cardsByColumnID: byColumn)
        }
        private static func decode(_ event: EventData) -> (columns: [String], cards: [String: [String]])? {
            guard case .array(let rawColumns)? = event.data["order"] else { return nil }
            var columns: [String] = []
            columns.reserveCapacity(rawColumns.count)
            for item in rawColumns {
                guard case .string(let column) = item else { return nil }
                columns.append(column)
            }
            var cards: [String: [String]] = [:]
            if let rawCards = event.data["cards"] {
                guard case .object(let object) = rawCards else { return nil }
                for (body, value) in object {
                    guard case .array(let items) = value else { return nil }
                    var ids: [String] = []
                    ids.reserveCapacity(items.count)
                    for item in items {
                        guard case .string(let card) = item else { return nil }
                        ids.append(card)
                    }
                    cards[body] = ids
                }
            }
            return (columns, cards)
        }
    }
    /// a request from a card's built-in keyboard Move menu: the card id, the
    /// column it currently sits in, the column it should land in, and the
    /// affordance that asked for the move (the built-in menu reports
    /// ``menuReason``).
    public struct MoveIntent: Sendable, Equatable, Hashable, CustomStringConvertible {
        /// the rendered id of the card being moved.
        public let cardID: String
        /// the rendered id of the column the card currently sits in.
        public let fromColumnID: String
        /// the rendered id of the column the card should land in.
        public let toColumnID: String
        /// why the move was asked for; the built-in keyboard Move menu reports
        /// ``menuReason``.
        public let reason: String

        /// the reason the built-in keyboard Move menu reports.
        public static let menuReason = "move-menu"

        /// a move of `cardID` from `fromColumnID` to `toColumnID`; `reason`
        /// defaults to ``menuReason``.
        public init(cardID: String, fromColumnID: String, toColumnID: String, reason: String = MoveIntent.menuReason) {
            self.cardID = cardID; self.fromColumnID = fromColumnID
            self.toColumnID = toColumnID; self.reason = reason
        }

        /// `cardID:fromColumnID->toColumnID (reason)`.
        public var description: String { "\(cardID):\(fromColumnID)->\(toColumnID) (\(reason))" }
    }
    /// the typed reorder handler: the board's own `ElementRef` and the new order.
    public typealias ReorderHandler = @Sendable (_ me: ElementRef, _ order: Order) async throws -> HandlerOutcome
    /// the typed move handler: one ``MoveIntent`` from a card's keyboard Move menu.
    public typealias MoveHandler = @Sendable (_ intent: MoveIntent) async throws -> HandlerOutcome

    public let columns: [Column]
    /// stable board id. when set (or when `reorderInputID` is, or `onReorder` /
    /// `onMove` is) the board emits `data-reorder` and a hidden input the new
    /// column order is written into.
    public let id: String?
    /// the hidden input the engine writes the dragged order into. `nil` mints one
    /// at a declaration site — the reorder target and the input's own `id=` are
    /// then one ``ElementID``, so the pair cannot drift. with no id, no input id
    /// and no `onReorder`, the board is inert.
    public let reorderInputID: String?
    /// the wired reorder handler, when `onReorder(_:)` was called.
    private let reorderHandler: ReorderHandler?
    /// the wired move handler, when `onMove(_:)` was called.
    private let moveHandler: MoveHandler?

    public init(columns: [Column], id: String? = nil, reorderInputID: String? = nil) {
        self.init(columns: columns, id: id, reorderInputID: reorderInputID, reorderHandler: nil, moveHandler: nil)
    }

    private init(columns: [Column], id: String?, reorderInputID: String?, reorderHandler: ReorderHandler?, moveHandler: MoveHandler?) {
        self.columns = columns; self.id = id; self.reorderInputID = reorderInputID
        self.reorderHandler = reorderHandler; self.moveHandler = moveHandler
    }

    /// attach a typed reorder handler: the board registers one `reorder` event
    /// on its own root and hands the decoded `Order` to `handler`.
    public func onReorder(_ handler: @escaping ReorderHandler) -> WebUIKanban {
        WebUIKanban(columns: columns, id: id, reorderInputID: reorderInputID,
                    reorderHandler: handler, moveHandler: moveHandler)
    }

    /// attach a move handler: every card renders a built-in accessible keyboard
    /// Move menu — a collapsed native `<details>` disclosure of the sheet's
    /// menu and button classes — and choosing a destination hands `handler` a
    /// ``MoveIntent``. the board's drag-and-drop `onReorder` is preserved.
    public func onMove(_ handler: @escaping MoveHandler) -> WebUIKanban {
        WebUIKanban(columns: columns, id: id, reorderInputID: reorderInputID,
                    reorderHandler: reorderHandler, moveHandler: handler)
    }

    /// one board's minted identity: the root every child token derives from, the
    /// drag group its bodies name, and the two hidden inputs the engine writes.
    private struct Board: Sendable {
        let identity: DataIdentity
        let group: DragGroupName?
        /// the minted order input, when the caller named no id of its own.
        let order: ElementID?
        /// the caller's own order input id, when they named one.
        let inputID: String?
        /// the minted cards input the arrangement lands in.
        let cards: ElementID
        /// the `ElementRef` an `onReorder` handler receives.
        let ref: ElementRef

        /// whether this board writes an order at all.
        var reorders: Bool { order != nil || inputID != nil }
    }

    /// this board's identity for one render.
    private var board: Board {
        let named: String? = (id?.isEmpty ?? true) ? nil : id
        let callerInput: String? = (reorderInputID?.isEmpty ?? true) ? nil : reorderInputID
        let wired = reorderHandler != nil || moveHandler != nil
        // an `ElementID` hashes its declaration site, so both minted inputs name
        // the salt they carried in `WebUIExtrasData.swift` (`#fileID` line 477 /
        // line 487): splitting the type into its own file must not re-mint the
        // `i-…` ids of the hidden `order`/`cards` inputs and drift pinned bytes.
        let order: ElementID? = (callerInput == nil && (named != nil || wired))
            ? ElementID(file: "WebUIDesignSystem/WebUIExtrasData.swift", line: 477, column: 92) : nil
        let identity = DataIdentity(named, domain: "kanban")
        let group: DragGroupName? = named.map { DragGroupName($0) }
            ?? (wired ? DragGroupName(identity.token.domID) : nil)
        let ref: ElementRef = named.map { ElementRef.stable($0) } ?? ElementRef(token: identity.token)
        return Board(
            identity: identity,
            group: group,
            order: order,
            inputID: callerInput,
            cards: ElementID(file: "WebUIDesignSystem/WebUIExtrasData.swift", line: 487, column: 29),
            ref: ref
        )
    }

    /// the rendered id of the column at `index`: the caller's ``Column/id`` or
    /// the board's minted column id.
    private func renderedColumnID(at index: Int, board: Board) -> String {
        let caller = (columns[index].id?.isEmpty ?? true) ? nil : columns[index].id
        return caller ?? board.identity.token.child("kanban.column").child(index).domID
    }

    /// the rendered id of the card at `column`/`index`: the caller's ``Card/id``
    /// or the board's minted card id.
    private func renderedCardID(_ card: Card, column: Int, index: Int, board: Board) -> String {
        let caller = (card.id?.isEmpty ?? true) ? nil : card.id
        return caller ?? board.identity.token.child("kanban.card").child(column).child(index).domID
    }

    /// the rendered body id → column id map the board's own handler uses to
    /// resolve a drop back onto the column ids a consumer knows. the body and
    /// column ids are the same ones `columnNode` mints below.
    private func bodyToColumnIDs(for board: Board) -> [String: String] {
        var map: [String: String] = [:]
        for index in columns.indices {
            let columnID = renderedColumnID(at: index, board: board)
            let bodyID = board.identity.token.child("kanban.body").child(index).domID
            map[bodyID] = columnID
        }
        return map
    }

    public var body: some View {
        let board = self.board
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.kanban)]
        if let id, !id.isEmpty {
            attributes.append(.id(id))
        } else {
            attributes.append(.idToken(board.identity.token))
        }
        if let order = board.order {
            attributes.append(.behavior(Reorder(target: order)))
        } else if let inputID = board.inputID {
            attributes.append(.behavior(Reorder(inputID: inputID)))
        }
        if let handler = reorderHandler {
            let ref = board.ref
            let outcome: OutcomeHandler = { event in
                guard let order = Order(event: event, bodyToColumnID: bodyToColumnIDs(for: board)) else { return .fragments([]) }
                return try await handler(ref, order)
            }
            if let id, !id.isEmpty {
                attributes += wiredControlAttributeList(id: id, event: .custom("reorder"), outcome: outcome)
            } else {
                attributes += wiredControlAttributeList(token: board.identity.token, event: .custom("reorder"), outcome: outcome)
            }
        }
        return Group {
            Element(.div, attributes) {
                columns.enumerated().map { columnNode($0.element, index: $0.offset, board: board) }
            }
            if let order = board.order {
                VoidElement(.input, [
                    .idToken(order.token),
                    .type("hidden"),
                    .name("order"),
                    .value(""),
                ])
            } else if let inputID = board.inputID {
                VoidElement(.input, [
                    .id(inputID),
                    .type("hidden"),
                    .name("order"),
                    .value(""),
                ])
            }
            if board.group != nil {
                VoidElement(.input, [
                    .idToken(board.cards.token),
                    .type("hidden"),
                    .name("cards"),
                    .value(""),
                ])
            }
        }
    }

    /// one column: its structural id (caller's or minted), header count, then
    /// the drag-enabled body.
    private func columnNode(_ column: Column, index: Int, board: Board) -> ViewNode {
        var columnAttributes: [ElementAttribute] = [.sheetClass(SheetClass.kanbanColumn)]
        var bodyAttributes: [ElementAttribute] = [.sheetClass(SheetClass.kanbanBody)]
        if board.reorders {
            columnAttributes.append(.id(renderedColumnID(at: index, board: board)))
        }
        if let group = board.group {
            bodyAttributes.append(.idToken(board.identity.token.child("kanban.body").child(index)))
            bodyAttributes.append(.behavior(DragSource(group: group)))
            bodyAttributes.append(.behavior(DropTarget(group: group)))
            bodyAttributes.append(.behavior(DropOrderInput(target: board.cards)))
        }
        return Element(.div, columnAttributes) {
            Element(.div, [.sheetClass(SheetClass.kanbanHeader)]) {
                Text(column.title)
                Element(.span, [.sheetClass(SheetClass.kanbanCount)]) { Text(String(column.cards.count)) }
            }
            Element(.div, bodyAttributes) {
                column.cards.enumerated().map { cardNode($0.element, column: index, index: $0.offset, board: board) }
            }
        }.viewNode
    }

    /// one card: its id (caller's or minted), the drag flag, the tag strip, the
    /// meta foot and — when `onMove(_:)` is attached — its built-in keyboard
    /// Move menu.
    private func cardNode(_ card: Card, column: Int, index: Int, board: Board) -> ViewNode {
        let wipClass = card.wip ? " " + SheetClass.kanbanCardWip.css : ""
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.kanbanCard.css + wipClass)),
        ]
        let cardID = renderedCardID(card, column: column, index: index, board: board)
        let callerCardID = (card.id?.isEmpty ?? true) ? nil : card.id
        if board.group != nil {
            attributes.append(.id(cardID))
            attributes.append(.draggable(true))
        }
        if let onSelect = card.onSelect {
            if let callerCardID {
                attributes += wiredControlAttributeList(id: callerCardID, event: .click, outcome: onSelect)
            } else {
                let token = board.identity.token.child("kanban.card").child(column).child(index)
                attributes += wiredControlAttributeList(token: token, event: .click, outcome: onSelect)
            }
        }
        // a selectable card with no link is a button: without role and
        // tabindex it is a clickable div that no keyboard or assistive
        // technology can reach.
        if card.onSelect != nil && card.href == nil {
            attributes.append(.role(.button))
            attributes.append(.tabindex(0))
        }
        let moveHandler = self.moveHandler
        return Element(.div, attributes) {
            if let href = card.href {
                Element(.a, [.href(href)]) { Text(card.title) }
            } else {
                Text(card.title)
            }
            if !card.tags.isEmpty {
                Element(.div, [.sheetClass(SheetClass.kanbanCardTags)]) {
                    card.tags.enumerated().map { tagIndex, tag in
                        let variant = [SheetClass.kanbanCardTagBlue, .kanbanCardTagAmber, .kanbanCardTagViolet][tagIndex % 3]
                        return Element(.span, [.class(ClassName(SheetClass.kanbanCardTag.css + " " + variant.css))]) { Text(tag) }
                    }
                }
            }
            if !card.meta.isEmpty {
                Element(.div, [.sheetClass(SheetClass.kanbanCardFoot)]) {
                    Element(.span, [.sheetClass(SheetClass.kanbanCardMeta)]) { Text(card.meta) }
                }
            }
            if let moveHandler, columns.count > 1 {
                moveMenu(card, cardID: cardID, column: column, index: index, board: board, handler: moveHandler)
            }
        }.viewNode
    }

    /// the built-in keyboard Move menu for one card: a collapsed native
    /// `<details>` whose summary and entries wear the sheet's existing button
    /// and menu classes. every entry is a server-wired click handing the move
    /// handler one ``MoveIntent`` for another column on this board, so a
    /// keyboard or switch reader can move a card without dragging.
    private func moveMenu(_ card: Card, cardID: String, column: Int, index: Int, board: Board, handler: @escaping MoveHandler) -> ViewNode {
        let fromColumnID = renderedColumnID(at: column, board: board)
        let label = "Move \(card.title)"
        return Element(.details, [.sheetClass(SheetClass.menu)]) {
            Element(.summary, [
                .class(ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css)),
                .aria([.label(label)]),
            ]) { Text("Move") }
            Element(.div, [
                .sheetClass(SheetClass.menuPanel),
                .role(.menu),
                .aria([.label(label)]),
            ]) {
                columns.indices.filter { $0 != column }.map { target in
                    let targetID = renderedColumnID(at: target, board: board)
                    let intent = MoveIntent(cardID: cardID, fromColumnID: fromColumnID, toColumnID: targetID)
                    let token = board.identity.token.child("kanban.card").child(column).child(index)
                        .child("kanban.move").child(target)
                    var item: [ElementAttribute] = [
                        .class(ClassName(
                            SheetClass.menuItem.css + " " + SheetClass.button.css + " " + SheetClass.buttonGhost.css
                        )),
                        .type("button"),
                        .role(.menuitem),
                        .aria([.label("Move \(card.title) to \(columns[target].title)")]),
                    ]
                    item += wiredControlAttributeList(token: token, event: .click, outcome: { _ in
                        try await handler(intent)
                    })
                    return Element(.button, item) { Text("Move to \(columns[target].title)") }
                }
            }
        }.viewNode
    }
}
