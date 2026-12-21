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
}
