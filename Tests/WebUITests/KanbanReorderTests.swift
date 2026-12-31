import Testing
import Synchronization
import WebUI
import WebUIDesignSystem

// the S-B09 kanban reorder contract: caller vs minted ids, `Order` decoding
// from the kernel's `reorder` event payload, and the `onReorder` registration
// (a `reorder` event on the board's own root handing the handler an
// `ElementRef` + `Order`).

private func boardHTML(_ view: some View) -> String { view.markup.html }

private func htmlAttribute(_ name: String, in html: String) -> String? {
	let needle = " " + name + "=\""
	guard let start = html.range(of: needle) else { return nil }
	let tail = html[start.upperBound...]
	guard let end = tail.firstIndex(of: "\"") else { return nil }
	return String(tail[..<end])
}

/// every `data-component-id` value in markup order.
private func componentIDs(in html: String) -> [String] {
	var ids: [String] = []
	var search = html.startIndex
	while let start = html.range(of: "data-component-id=\"", range: search..<html.endIndex) {
		let rest = html[start.upperBound...]
		guard let end = rest.firstIndex(of: "\"") else { break }
		ids.append(String(rest[..<end]))
		search = end
	}
	return ids
}

@Suite("KanbanReorderTests")
struct KanbanReorderTests {

	// MARK: - Order decode

	@Test("Order decodes the reorder payload's order array and cards object")
	func orderDecodesFromEventData() throws {
		let event = EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: [
				"order": .array([.string("todo"), .string("done")]),
				"cards": .object([
					"body-a": .array([.string("c1"), .string("c2")]),
					"body-b": .array([.string("c3")]),
				]),
			]
		)
		let order = try #require(WebUIKanban.Order(event: event))
		#expect(order == WebUIKanban.Order(columns: ["todo", "done"], cards: ["body-a": ["c1", "c2"], "body-b": ["c3"]]))
	}

	@Test("Order decodes a payload with no cards object as empty cards")
	func orderDecodesWithoutCards() throws {
		let event = EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: ["order": .array([.string("only")])]
		)
		let order = try #require(WebUIKanban.Order(event: event))
		#expect(order == WebUIKanban.Order(columns: ["only"], cards: [:]))
	}

	@Test("Order rejects a payload without a well-formed order array")
	func orderRejectsMalformedPayload() {
		let missing = EventData(component: ComponentID(seed: "board"), event: .custom("reorder"), data: [:])
		#expect(WebUIKanban.Order(event: missing) == nil)
		let notArray = EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: ["order": .string("todo,done")]
		)
		#expect(WebUIKanban.Order(event: notArray) == nil)
		let nonString = EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: ["order": .array([.number(1)])]
		)
		#expect(WebUIKanban.Order(event: nonString) == nil)
		let badCards = EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: ["order": .array([.string("todo")]), "cards": .string("nope")]
		)
		#expect(WebUIKanban.Order(event: badCards) == nil)
	}

	// MARK: - ids

	@Test("caller column and card ids are the rendered ids")
	func callerIDsAreRendered() {
		let html = boardHTML(WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1"), .init("B", id: "c2")]),
				.init("Done", id: "done", cards: []),
			],
			id: "board"
		))
		#expect(html.contains("class=\"kanban__column\" id=\"todo\""), "\(html)")
		#expect(html.contains("class=\"kanban__column\" id=\"done\""), "\(html)")
		#expect(html.contains("class=\"kanban__card\" id=\"c1\" draggable=\"true\""), "\(html)")
		#expect(html.contains("class=\"kanban__card\" id=\"c2\" draggable=\"true\""), "\(html)")
	}

	@Test("nil ids fall back to the board's minted token ids")
	func mintedIDsWhenNil() throws {
		let html = boardHTML(WebUIKanban(
			columns: [.init("Todo", cards: [.init("A")])],
			id: "board"
		))
		let token = MintedDOMTarget("board").token
		#expect(html.contains("id=\"\(token.child("kanban.column").child(0).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.card").child(0).child(0).domID)\""))
		let orderAttr = try #require(htmlAttribute("data-reorder", in: html))
		#expect(html.contains("<input id=\"\(orderAttr)\" type=\"hidden\" name=\"order\" value=\"\">"))
	}

	// MARK: - column-id placement read-back

	@Test("a drop's placement reads back by column id without the internal body token")
	func orderReadsByColumnID() async throws {
		let router = EventRouter()
		let seen = Mutex<WebUIKanban.Order?>(nil)
		let board = WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: [.init("B", id: "c2")]),
			],
			id: "board"
		).onReorder { _, order in
			seen.withLock { $0 = order }
			return .fragments([])
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		// read the two column-body ids off the rendered markup exactly as the
		// kernel does — the test never spells the internal token path.
		let bodyIDs = Self.kanbanBodyIDs(in: html)
		#expect(bodyIDs.count == 2, "two column bodies: \(html)")
		// the kernel reports the cards per body: c2 moved onto the first column.
		_ = await router.dispatch(EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: [
				"order": .array([.string("todo"), .string("done")]),
				"cards": .object([
					bodyIDs[0]: .array([.string("c2")]),
					bodyIDs[1]: .array([.string("c1")]),
				]),
			]
		))
		let order = try #require(seen.withLock { $0 })
		#expect(order.orderedCardIDs(byColumnID: "todo") == ["c2"])
		#expect(order.orderedCardIDs(byColumnID: "done") == ["c1"])
		#expect(order.cardsByColumnID == ["todo": ["c2"], "done": ["c1"]])
		#expect(order.orderedCardIDs(byColumnID: "missing").isEmpty)
		// the body-id dictionary stays for source compatibility.
		#expect(order.cards == [bodyIDs[0]: ["c2"], bodyIDs[1]: ["c1"]])
	}

	/// the `id` attribute of every `kanban__body` element, in markup order.
	private static func kanbanBodyIDs(in html: String) -> [String] {
		var ids: [String] = []
		var search = html.startIndex
		while let start = html.range(of: "class=\"kanban__body\" id=\"", range: search..<html.endIndex) {
			let rest = html[start.upperBound...]
			guard let end = rest.firstIndex(of: "\"") else { break }
			ids.append(String(rest[..<end]))
			search = end
		}
		return ids
	}

	// MARK: - onReorder wiring

	@Test("onReorder registers a reorder event on the board and hands the handler an ElementRef + Order")
	func onReorderRegistersAndDispatches() async throws {
		let router = EventRouter()
		let seen = Mutex<(ElementRef, WebUIKanban.Order)?>(nil)
		let board = WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: []),
			],
			id: "board"
		).onReorder { me, order in
			seen.withLock { $0 = (me, order) }
			return .refresh
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "board").value)\""), "\(html)")
		#expect(html.contains("data-event=\"reorder\""), "\(html)")
		#expect(router.handlerCount == 1)

		let outcome = await router.dispatch(EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: [
				"order": .array([.string("done"), .string("todo")]),
				"cards": .object(["body": .array([.string("c1")])]),
			]
		))
		let captured = try #require(seen.withLock { $0 })
		#expect(captured.0 == ElementRef.stable("board"))
		#expect(captured.1 == WebUIKanban.Order(columns: ["done", "todo"], cards: ["body": ["c1"]]))
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
	}

	@Test("onReorder on an unnamed board wires the minted root token and arms drag")
	func onReorderWithoutBoardIDUsesToken() async throws {
		let router = EventRouter()
		let seen = Mutex<ElementRef?>(nil)
		let board = WebUIKanban(columns: [.init("Todo", cards: [.init("A")])]).onReorder { me, _ in
			seen.withLock { $0 = me }
			return .fragments([])
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		let token = IDToken.root.child("kanban")
		#expect(html.contains("data-component-id=\"\(token.domID)\""), "\(html)")
		#expect(html.contains("data-event=\"reorder\""), "\(html)")
		#expect(html.contains("data-reorder=\""), "the board mints an order input: \(html)")
		#expect(html.contains("data-drag-source=\"dg-"), "the board arms drag: \(html)")
		#expect(html.contains("draggable=\"true\""))
		#expect(router.handlerCount == 1)

		_ = await router.dispatch(EventData(
			component: ComponentID(token),
			event: .custom("reorder"),
			data: ["order": .array([]), "cards": .object([:])]
		))
		#expect(seen.withLock { $0 } == ElementRef(token: token))
	}

	@Test("without onReorder the board emits today's bytes and registers no reorder event")
	func withoutOnReorderIsUnchanged() {
		let router = EventRouter()
		let board = WebUIKanban(columns: [.init("Todo", id: "todo", cards: [.init("A", id: "c1")])], id: "board")
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		#expect(html.hasPrefix("<div class=\"kanban\" id=\"board\" data-reorder=\""), "\(html)")
		#expect(!html.contains("data-event=\"reorder\""), "no reorder event without a handler: \(html)")
		#expect(!html.contains("data-component-id="), "no component id without a handler: \(html)")
		#expect(router.handlerCount == 0)
	}

	// MARK: - MoveIntent and the keyboard Move menu

	@Test("MoveIntent names the card, source and target columns, and defaults its reason")
	func moveIntentShape() {
		let intent = WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "done")
		#expect(intent.cardID == "c1")
		#expect(intent.fromColumnID == "todo")
		#expect(intent.toColumnID == "done")
		#expect(intent.reason == WebUIKanban.MoveIntent.menuReason)
		#expect(intent == WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "done", reason: "move-menu"))
		#expect(intent != WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "done", reason: "keyboard"))
		#expect(intent.description == "c1:todo->done (move-menu)")
	}

	@Test("onMove renders a native keyboard Move menu per card with the sheet's menu and button classes")
	func onMoveRendersMoveMenus() {
		let router = EventRouter()
		let board = WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: [.init("B", id: "c2")]),
			],
			id: "board"
		).onMove { _ in .refresh }
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}

		// one disclosure per card, its summary a sheet button with the card in its name
		#expect(html.contains("<details class=\"menu\"><summary class=\"button button--ghost\" aria-label=\"Move A\">Move</summary>"), "\(html)")
		#expect(html.contains("<details class=\"menu\"><summary class=\"button button--ghost\" aria-label=\"Move B\">Move</summary>"), "\(html)")
		// the menu panel is a menu role named for the card
		#expect(html.contains("<div class=\"menu__panel\" role=\"menu\" aria-label=\"Move A\">"), "\(html)")
		// every entry is a menuitem button wearing the button class (the 44 px coarse target) and the menu row class
		#expect(html.contains("class=\"menu__item button button--ghost\" type=\"button\" role=\"menuitem\" aria-label=\"Move A to Done\""), "\(html)")
		#expect(html.contains("class=\"menu__item button button--ghost\" type=\"button\" role=\"menuitem\" aria-label=\"Move B to Todo\""), "\(html)")
		#expect(html.contains(">Move to Done</button>"), "\(html)")
		#expect(html.contains(">Move to Todo</button>"), "\(html)")
		// no inline styles are introduced
		#expect(!html.contains("style="), "\(html)")
		// drag-and-drop wiring is still armed
		#expect(html.contains("data-reorder=\"i-"), "\(html)")
		#expect(html.contains("draggable=\"true\""), "\(html)")
		#expect(html.contains("data-drag-source=\"dg-"), "\(html)")
		#expect(router.handlerCount == 2)

		// a board without onMove renders no Move menu
		let plain = boardHTML(WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: [.init("B", id: "c2")]),
			],
			id: "board"
		))
		#expect(!plain.contains("<details"), "\(plain)")
		#expect(!plain.contains("role=\"menuitem\""), "\(plain)")
	}

	@Test("a one-column board renders no Move menu even with onMove")
	func onMoveSingleColumnHasNoMenu() {
		let router = EventRouter()
		let board = WebUIKanban(
			columns: [.init("Todo", id: "todo", cards: [.init("A", id: "c1")])],
			id: "board"
		).onMove { _ in .refresh }
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		#expect(!html.contains("<details"), "\(html)")
		#expect(!html.contains("menuitem"), "\(html)")
		#expect(router.handlerCount == 0)
	}

	@Test("choosing a Move menu entry hands the handler a MoveIntent for that card and target column")
	func onMoveDispatchesMoveIntent() async throws {
		let router = EventRouter()
		let seen = Mutex<[WebUIKanban.MoveIntent]>([])
		let board = WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: [.init("B", id: "c2")]),
				.init("Hold", id: "hold", cards: []),
			],
			id: "board"
		).onMove { intent in
			seen.withLock { $0.append(intent) }
			return .refresh
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		let ids = componentIDs(in: html)
		// card A can move to Done and Hold; card B can move to Todo and Hold.
		#expect(ids.count == 4, "\(html)")
		#expect(router.handlerCount == 4)

		for id in ids {
			let component = try #require(ComponentID(domID: id))
			_ = await router.dispatch(EventData(component: component, event: .click, data: [:]))
		}
		let intents = seen.withLock { $0 }
		#expect(intents.contains(WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "done")))
		#expect(intents.contains(WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "hold")))
		#expect(intents.contains(WebUIKanban.MoveIntent(cardID: "c2", fromColumnID: "done", toColumnID: "todo")))
		#expect(intents.contains(WebUIKanban.MoveIntent(cardID: "c2", fromColumnID: "done", toColumnID: "hold")))
		#expect(intents.allSatisfy { $0.reason == WebUIKanban.MoveIntent.menuReason })
		#expect(intents.count == 4)
	}

	@Test("onMove reports the board's minted ids when the caller names no card or column ids")
	func onMoveReportsMintedIDs() async throws {
		let router = EventRouter()
		let seen = Mutex<WebUIKanban.MoveIntent?>(nil)
		let board = WebUIKanban(
			columns: [
				.init("Todo", cards: [.init("A")]),
				.init("Done", cards: []),
			],
			id: "board"
		).onMove { intent in
			seen.withLock { $0 = intent }
			return .refresh
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		let ids = componentIDs(in: html)
		#expect(ids.count == 1, "\(html)")
		let firstID = try #require(ids.first)
		let component = try #require(ComponentID(domID: firstID))
		_ = await router.dispatch(EventData(component: component, event: .click, data: [:]))

		let token = MintedDOMTarget("board").token
		let intent = try #require(seen.withLock { $0 })
		#expect(intent.cardID == token.child("kanban.card").child(0).child(0).domID)
		#expect(intent.fromColumnID == token.child("kanban.column").child(0).domID)
		#expect(intent.toColumnID == token.child("kanban.column").child(1).domID)
		#expect(intent.reason == WebUIKanban.MoveIntent.menuReason)
	}

	@Test("onMove preserves onReorder: both the Move menu and the drag reorder event are wired")
	func onMovePreservesOnReorder() async throws {
		let router = EventRouter()
		let moved = Mutex<WebUIKanban.MoveIntent?>(nil)
		let reordered = Mutex<WebUIKanban.Order?>(nil)
		let board = WebUIKanban(
			columns: [
				.init("Todo", id: "todo", cards: [.init("A", id: "c1")]),
				.init("Done", id: "done", cards: [.init("B", id: "c2")]),
			],
			id: "board"
		)
		.onReorder { _, order in
			reordered.withLock { $0 = order }
			return .refresh
		}
		.onMove { intent in
			moved.withLock { $0 = intent }
			return .refresh
		}
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			board.markup.html
		}
		#expect(html.contains("data-event=\"reorder\""), "\(html)")
		#expect(html.contains("<details class=\"menu\">"), "\(html)")
		#expect(html.contains("draggable=\"true\""), "\(html)")
		// one reorder handler plus one click control per card.
		#expect(router.handlerCount == 3)

		let orderOutcome = await router.dispatch(EventData(
			component: ComponentID(seed: "board"),
			event: .custom("reorder"),
			data: [
				"order": .array([.string("done"), .string("todo")]),
				"cards": .object(["body": .array([.string("c1")])]),
			]
		))
		if case .refresh = orderOutcome {} else {
			Issue.record("expected .refresh from reorder, got \(orderOutcome)")
		}
		#expect(reordered.withLock { $0 } == WebUIKanban.Order(columns: ["done", "todo"], cards: ["body": ["c1"]]))

		let moveIDs = componentIDs(in: html).filter { $0 != ComponentID(seed: "board").value }
		let moveID = try #require(moveIDs.first)
		let component = try #require(ComponentID(domID: moveID))
		_ = await router.dispatch(EventData(component: component, event: .click, data: [:]))
		#expect(moved.withLock { $0 } == WebUIKanban.MoveIntent(cardID: "c1", fromColumnID: "todo", toColumnID: "done"))
	}
}
