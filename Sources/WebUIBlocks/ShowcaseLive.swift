import WebUI
import WebUIDesignSystem

// MARK: - ShowcaseState
//
// everything the live showcase remembers, as one value. the page renders from
// it, and a control's handler commits a mutation through the store binding the
// render pass installed — the server's committed state is the one source of
// truth, and the fragment a handler returns is rendered from the post-state.
//
// the 3.x shape was a hand-rolled `Mutex` class with thirteen per-field get/set
// pairs and an `appendChat` reaching for the lock. the value is a struct now:
// the scene's `Store<ShowcaseState>` owns the locking, and the page never sees
// a lock at all.

/// one line of the chat demo: which side it renders on, the text, and the label
/// the bubble shows as a timestamp.
package struct ChatLine: Sendable {
	package var side: String
	package var text: String
	package var time: String
}

package struct ShowcaseState: Sendable {
	package var count = 0
	package var echo = ""
	package var preview = ""
	package var activeTab = "tab-info"
	package var tableSortColumn: Int? = 2
	package var tableSortAscending = false
	package var tableSelected: Set<String> = ["search"]
	package var tableExpanded: Set<String> = ["web"]
	package var page = 5
	package var rowsPerPage = 25
	package var treeExpanded: Set<String> = ["src", "ui"]
	package var treeSelected: String? = "view"
	package var hiddenColumns: Set<Int> = []
	package var chat: [ChatLine] = [
		ChatLine(side: "received", text: "Deploy went out at 09:12.", time: "09:12"),
		ChatLine(side: "sent", text: "Watching the dashboards.", time: "09:13"),
		ChatLine(side: "received", text: "All green on my side.", time: "09:14"),
	]

	package init() {}

	/// append one outgoing line: the chat demo's server-side mutation.
	package mutating func appendChat(_ text: String) {
		chat.append(ChatLine(side: "sent", text: text, time: "just now"))
	}

	var tableSort: (column: Int, direction: WebUITable.SortDirection)? {
		tableSortColumn.map { ($0, tableSortAscending ? .ascending : .descending) }
	}
}

// MARK: - the state door

/// one render's door to the showcase state: the committed value this pass
/// renders from, and the store binding a handler writes through.
///
/// `binding` is the render pass's own `StateBinding` (the scene's
/// `Store<ShowcaseState>` installs it, through `StateRenderScope`), and nil
/// outside a state-bound render — a static artifact, a bare `.markup`. a commit
/// with no binding mutates a local copy, so the fragment a handler renders is
/// still post-state while nothing is stored: exactly what a page with no live
/// store means.
///
/// `commit` answers the post-state door rather than the raw value, so a
/// re-rendered fragment (`me.update(interactiveTable(door))`) renders from the
/// committed state and keeps the live write door for the next interaction.
package struct ShowcaseStateDoor: Sendable {
	package let state: ShowcaseState
	private let binding: StateBinding<ShowcaseState>?

	/// the door one render pass opens: the value it renders and the binding it
	/// finds in scope.
	package init(_ state: ShowcaseState) {
		self.state = state
		self.binding = StateRenderScope.binding(of: ShowcaseState.self)
	}

	private init(state: ShowcaseState, binding: StateBinding<ShowcaseState>?) {
		self.state = state
		self.binding = binding
	}

	/// commit a mutation and answer the post-state door.
	@discardableResult
	package func commit(_ body: @Sendable (inout ShowcaseState) -> Void) -> ShowcaseStateDoor {
		guard let binding else {
			var copy = state
			body(&copy)
			return ShowcaseStateDoor(state: copy, binding: nil)
		}
		binding.mutate(body)
		// the session's binding carries a reader, so the fragment renders the
		// committed value. a write-only binding (`Store.binding`, the door a
		// host hands its own controls) has none: the local copy is the
		// post-state, and the commit still landed.
		guard let read = binding.read else {
			var copy = state
			body(&copy)
			return ShowcaseStateDoor(state: copy, binding: binding)
		}
		return ShowcaseStateDoor(state: read(), binding: binding)
	}
}

// MARK: - live demo views
//
// the four patched regions are views, not hand-built html strings: a fragment's
// payload is `render` output whichever door produced it, and a typed view cannot
// drift from the element the page initially renders.

/// the counter's value span — the element `btn-decrement`/`btn-increment` patch.
func counterValue(_ value: Int) -> some View {
	Span(id: "counter-value", class: ClassName(SheetClass.counterNumber.css)) { Text("\(value)") }
}

/// the echo demo's answer, escaped by `Text`.
func echoResult(_ text: String) -> some View {
	Div(id: "echo-result") { Text(text) }
}

/// the live preview's answer.
func previewOutput(_ text: String) -> some View {
	Span(id: "preview-output") { Text(text) }
}

/// the tab panel body for one tab id.
func tabContent(_ tabID: String) -> some View {
	let body: String
	switch tabID {
	case "tab-stats":
		body = "Statistics tab content — routed from the server on every switch."
	case "tab-log":
		body = "Log tab content — routed from the server on every switch."
	default:
		body = "Information tab content. Click other tabs to switch."
	}
	// re-emits the same anchored container the page renders initially: the
	// fragment patch replaces the element whose id matches, so the anchor and
	// its class must be carried by the patched html itself.
	return Div(id: "tab-content", class: ClassName(SheetClass.tabContentBox.css)) { Paragraph(body) }
}

func contentTabs(_ door: ShowcaseStateDoor) -> TabView {
	TabView(
		tabs: [
			TabView.Tab(id: "tab-info", label: "Info"),
			TabView.Tab(id: "tab-stats", label: "Stats"),
			TabView.Tab(id: "tab-log", label: "Log"),
		],
		activeTab: door.state.activeTab,
		id: "content-tabs",
		onSelect: { me, tabID in
			let next = door.commit { $0.activeTab = tabID }
			return [
				me.update(contentTabs(next)),
				FragmentUpdate(id: "tab-content", html: tabContent(tabID).markup.html),
			]
		}
	)
}

/// the live chat demo: a bottom-anchored scroller over the server-held lines,
/// with a typing indicator pinned at the newest edge. the scroller reverses its
/// children internally, so this list stays chronological.
func liveChat(_ state: ShowcaseState) -> WebUIMessageScroller {
	// a runtime list of mixed bubble/marker/indicator views is exactly what the
	// erased door is for: the scroller reverses its children, so it takes the
	// array rather than a typed block.
	var lines: [any View] = [WebUIMarker("Live session")]
	for line in state.chat {
		lines.append(
			WebUIChatBubble(
				line.text,
				side: line.side == "sent" ? .sent : .received,
				time: line.time,
				receipt: line.side == "sent" ? .delivered : nil
			)
		)
	}
	lines.append(WebUITypingIndicator(inline: true))
	return WebUIMessageScroller(
		height: "22rem",
		id: "live-chat",
		ariaLabel: "Live conversation",
		content: lines
	)
}

/// the column-visibility control for the interactive table demo. it is a plain
/// `WebUIMenu` whose selection is dispatched by `targetId` — the container-handler
/// pattern — and whose effect is host state: toggling an index re-renders the menu
/// (for the check marks) and the table (which simply stops emitting that column).
func columnMenu(_ door: ShowcaseStateDoor) -> WebUIMenu {
	let columns = ["Service", "Region", "p95"]
	return WebUIMenu(
		items: columns.enumerated().map { index, name in
			WebUIMenu.Item(
				name,
				icon: door.state.hiddenColumns.contains(index) ? .xCircle : .checkCircle
			)
		},
		id: "column-menu",
		onSelect: { event in
			guard let raw = event.targetID,
			      let last = raw.split(separator: "-").last,
			      let index = Int(last) else { return [] }
			let next = door.commit { state in
				if state.hiddenColumns.contains(index) {
					state.hiddenColumns.remove(index)
				} else {
					state.hiddenColumns.insert(index)
				}
			}
			return [
				FragmentUpdate(id: "column-menu", html: columnMenu(next).markup.html),
				FragmentUpdate(id: "demo-interactive", html: interactiveTable(next).markup.html),
			]
		},
		header: "Columns",
		panel: true
	)
}

func interactiveTable(_ door: ShowcaseStateDoor) -> some View {
	WebUITable(
		headers: ["Service", "Region", "p95"],
		rows: [
			[Text("web"), Text("us-east-1"), Text("42 ms")],
			[Text("api"), Text("eu-west-2"), Text("18 ms")],
			[Text("search"), Text("us-west-2"), Text("61 ms")],
		],
		// not wrapped: the table element is the typed `me` patch target, so
		// the fragment re-emitted by `me.update` must be the same element
		// shape (a wrap div would nest on every patch).
		wrapped: false,
		alignments: [.leading, .leading, .trailing],
		id: "demo-interactive",
		sortableColumns: [0, 1, 2],
		hiddenColumns: door.state.hiddenColumns,
		sort: door.state.tableSort,
		selectable: true,
		rowIds: ["web", "api", "search"],
		selectedRows: door.state.tableSelected,
		expandedRows: door.state.tableExpanded,
		rowDetails: [
			"web": Text("8 instances · 99.98% SLA · canary 10% to v2.14"),
			"api": Text("4 instances · 99.95% SLA · zero-downtime deploys"),
		]
	)
	.onSort { me, column in
		let next = door.commit { state in
			if state.tableSortColumn == column {
				state.tableSortAscending.toggle()
			} else {
				state.tableSortColumn = column
				state.tableSortAscending = true
			}
		}
		return [me.update(interactiveTable(next))]
	}
	.onSelectAll { me in
		let next = door.commit { state in
			state.tableSelected = state.tableSelected.count == 3 ? [] : ["web", "api", "search"]
		}
		return [me.update(interactiveTable(next))]
	}
	.onSelect { me, rowID in
		let next = door.commit { state in
			if state.tableSelected.contains(rowID) {
				state.tableSelected.remove(rowID)
			} else {
				state.tableSelected.insert(rowID)
			}
		}
		return [me.update(interactiveTable(next))]
	}
	.onToggleExpand { me, rowID in
		let next = door.commit { state in
			if state.tableExpanded.contains(rowID) {
				state.tableExpanded.remove(rowID)
			} else {
				state.tableExpanded.insert(rowID)
			}
		}
		return [me.update(interactiveTable(next))]
	}
}

func paginationDemo(_ door: ShowcaseStateDoor) -> some View {
	Div(id: "demo-pagination") {
		WebUIPagination(
			page: door.state.page,
			pages: 12,
			id: "demo-pagination",
			rowsPerPage: door.state.rowsPerPage,
			rowsPerPageOptions: [10, 25, 50, 100]
		)
		.onPageChange { me, page in
			let next = door.commit { $0.page = page }
			return [me.update(paginationDemo(next))]
		}
		.onRowsPerPageChange { me, size in
			let next = door.commit { state in
				state.rowsPerPage = size
				state.page = 1
			}
			return [me.update(paginationDemo(next))]
		}
	}
}

// MARK: - tree demo

// the showcase tree's node graph, shared by render + toggle routing.
private let showcaseTreeNodes: [WebUITree.Node] = [
	WebUITree.Node(id: "src", label: "src", icon: .folder, children: [
		WebUITree.Node(id: "main", label: "main.swift", icon: .fileText),
		WebUITree.Node(id: "ui", label: "ui", icon: .folder, children: [
			WebUITree.Node(id: "view", label: "view.swift", icon: .fileText),
			WebUITree.Node(id: "state", label: "state.swift", icon: .fileText),
		]),
	]),
	WebUITree.Node(id: "tests", label: "tests", icon: .folder, children: [
		WebUITree.Node(id: "smoke", label: "smoke.swift", icon: .fileText),
	]),
]

private func treeNodeHasChildren(_ id: String) -> Bool {
	func find(_ nodes: [WebUITree.Node]) -> Bool {
		for node in nodes {
			if node.id == id { return !(node.children?.isEmpty ?? true) }
			if let children = node.children, find(children) { return true }
		}
		return false
	}
	return find(showcaseTreeNodes)
}

func treeDemo(_ door: ShowcaseStateDoor) -> WebUITree {
	WebUITree(
		nodes: showcaseTreeNodes,
		id: "demo-tree",
		expanded: door.state.treeExpanded,
		selected: door.state.treeSelected,
		onToggle: { event in
			let raw = event.targetID ?? ""
			let prefix = "demo-tree-node-"
			guard raw.hasPrefix(prefix) else { return [] }
			let nodeID = String(raw.dropFirst(prefix.count))
			let next = door.commit { state in
				if treeNodeHasChildren(nodeID) {
					if state.treeExpanded.contains(nodeID) {
						state.treeExpanded.remove(nodeID)
					} else {
						state.treeExpanded.insert(nodeID)
					}
				} else {
					state.treeSelected = nodeID
				}
			}
			return [FragmentUpdate(id: "demo-tree", html: treeDemo(next).markup.html)]
		}
	)
}
