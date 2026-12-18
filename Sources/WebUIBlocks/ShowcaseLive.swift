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
//
// every identity the live demos carry is a declaration below: the content
// tabs, the table rows, the file tree and the regions a patch replaces. no
// handler parses a `targetId` and no page spells a region id at a call site.

// MARK: typed demo identities

/// the live demos' region identities: the ones ``ShowcaseRegion`` (the page's
/// own vocabulary) does not declare.
///
/// the raw value is the readable id the live demo has always rendered, and
/// `idToken` renders it verbatim — the showcase's byte pin is a published
/// artifact, so the declaration moves onto an identity without the spelling
/// moving with it.
@IDScope
enum LiveRegion: String {
	/// the content tab strip: the element a tab switch patches in place.
	case contentTabs = "content-tabs"

	var idToken: String { rawValue }
}

/// the content tab strip's vocabulary: the raw values are the readable ids the
/// live demo has always rendered, and `description` makes the generic
/// ``TabView``'s derived ids spell them verbatim.
package enum ShowcaseTab: String, Hashable, Sendable, CustomStringConvertible {
	case info = "tab-info"
	case stats = "tab-stats"
	case log = "tab-log"

	package var description: String { rawValue }
}

/// the interactive table's row vocabulary.
package enum ServiceRow: String, Hashable, Sendable, CustomStringConvertible {
	case web
	case api
	case search

	package var description: String { rawValue }
}

/// the file tree's node vocabulary.
package enum TreeItem: String, Hashable, Sendable, CustomStringConvertible {
	case src
	case main
	case ui
	case view
	case state
	case tests
	case smoke

	package var description: String { rawValue }
}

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
	package var activeTab = ShowcaseTab.info
	package var tableSortColumn: Int? = 2
	package var tableSortAscending = false
	package var tableSelected: Set<ServiceRow> = [.search]
	package var tableExpanded: Set<ServiceRow> = [.web]
	package var page = 5
	package var rowsPerPage = 25
	package var treeExpanded: Set<TreeItem> = [.src, .ui]
	package var treeSelected: TreeItem? = .view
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

	var tableSort: (column: Int, direction: WebUITable<ServiceRow>.SortDirection)? {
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

/// the counter's value span — the element the decrement/increment buttons patch.
func counterValue(_ value: Int) -> some View {
	Span(id: ShowcaseRegion.counterValue, class: ClassName(SheetClass.counterNumber.css)) { Text("\(value)") }
}

/// the echo demo's answer, escaped by `Text`.
func echoResult(_ text: String) -> some View {
	Div(id: ShowcaseRegion.echoResult) { Text(text) }
}

/// the live preview's answer.
func previewOutput(_ text: String) -> some View {
	Span(id: ShowcaseRegion.previewOutput) { Text(text) }
}

/// the tab panel body for one tab id.
func tabContent(_ tab: ShowcaseTab) -> some View {
	let body: String
	switch tab {
	case .stats:
		body = "Statistics tab content — routed from the server on every switch."
	case .log:
		body = "Log tab content — routed from the server on every switch."
	case .info:
		body = "Information tab content. Click other tabs to switch."
	}
	// re-emits the same anchored container the page renders initially: the
	// fragment patch replaces the element whose id matches, so the anchor and
	// its class must be carried by the patched html itself.
	return Div(id: ShowcaseRegion.tabContent, class: ClassName(SheetClass.tabContentBox.css)) { Paragraph(body) }
}

func contentTabs(_ door: ShowcaseStateDoor) -> some View {
	TabView<ShowcaseTab>(
		tabs: [
			TabView.Tab(id: .info, label: "Info"),
			TabView.Tab(id: .stats, label: "Stats"),
			TabView.Tab(id: .log, label: "Log"),
		],
		activeTab: door.state.activeTab,
		id: LiveRegion.contentTabs.idToken,
		onSelect: { me, tabID in
			let next = door.commit { $0.activeTab = tabID }
			return [
				me.update(contentTabs(next)),
				FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.tabContent) {
					tabContent(tabID)
				}),
			]
		}
	)
}

/// the live chat demo: a bottom-anchored scroller over the server-held lines,
/// with a typing indicator pinned at the newest edge. the scroller reverses its
/// children internally, so this list stays chronological.
func liveChat(_ state: ShowcaseState) -> WebUIMessageScroller {
	// a runtime list of mixed bubble/marker/indicator views: the scroller
	// reverses its children, so the caller assembles the array rather than a
	// typed block — each element is materialized as the node it renders as.
	var lines: [ViewNode] = [WebUIMarker("Live session").viewNode]
	for line in state.chat {
		lines.append(
			WebUIChatBubble(
				line.text,
				side: line.side == "sent" ? .sent : .received,
				time: line.time,
				receipt: line.side == "sent" ? .delivered : nil
			).viewNode
		)
	}
	lines.append(WebUITypingIndicator(inline: true).viewNode)
	return WebUIMessageScroller(
		height: "22rem",
		id: ShowcaseRegion.liveChat.idToken,
		ariaLabel: "Live conversation",
		content: lines
	)
}

/// the column-visibility control for the interactive table demo. each item
/// declares the column index it toggles, so the menu's typed `onSelect` hands
/// the handler a column — never a `targetId` suffix.
///
/// the root is named by its rendered id rather than by the typed `DOMTarget`
/// door: the showcase's ids are the readable spellings the published artifact
/// pins (`column-menu`, `column-menu-item-N`), and the typed door derives row
/// ids from the token's hash instead.
func columnMenu(_ door: ShowcaseStateDoor) -> some View {
	let columns = ["Service", "Region", "p95"]
	return Menu(
		items: columns.enumerated().map { index, name in
			MenuItem<Int>(
				name,
				icon: door.state.hiddenColumns.contains(index) ? .xCircle : .checkCircle,
				action: index
			)
		},
		id: ShowcaseRegion.columnMenu.idToken,
		header: "Columns",
		panel: true,
		style: .menu,
		onSelect: { _, index in
			let next = door.commit { state in
				if state.hiddenColumns.contains(index) {
					state.hiddenColumns.remove(index)
				} else {
					state.hiddenColumns.insert(index)
				}
			}
			return [
				FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.columnMenu) {
					columnMenu(next)
				}),
				FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.interactiveTable) {
					interactiveTable(next)
				}),
			]
		}
	)
}

func interactiveTable(_ door: ShowcaseStateDoor) -> some View {
	WebUITable<ServiceRow>(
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
		id: ShowcaseRegion.interactiveTable.idToken,
		sortableColumns: [0, 1, 2],
		hiddenColumns: door.state.hiddenColumns,
		sort: door.state.tableSort,
		selectable: true,
		rowIds: [.web, .api, .search],
		selectedRows: door.state.tableSelected,
		expandedRows: door.state.tableExpanded,
		rowDetails: [
			.web: Text("8 instances · 99.98% SLA · canary 10% to v2.14"),
			.api: Text("4 instances · 99.95% SLA · zero-downtime deploys"),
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
		return .fragments([me.update(interactiveTable(next))])
	}
	.onSelectAll { me in
		let next = door.commit { state in
			state.tableSelected = state.tableSelected.count == 3 ? [] : [.web, .api, .search]
		}
		return .fragments([me.update(interactiveTable(next))])
	}
	.onSelect { me, rowID in
		let next = door.commit { state in
			if state.tableSelected.contains(rowID) {
				state.tableSelected.remove(rowID)
			} else {
				state.tableSelected.insert(rowID)
			}
		}
		return .fragments([me.update(interactiveTable(next))])
	}
	.onToggleExpand { me, rowID in
		let next = door.commit { state in
			if state.tableExpanded.contains(rowID) {
				state.tableExpanded.remove(rowID)
			} else {
				state.tableExpanded.insert(rowID)
			}
		}
		return .fragments([me.update(interactiveTable(next))])
	}
}

/// the pagination demo: the pagination element is its own patch target, so no
/// wrapper may repeat its id (the 10.x page shipped two `demo-pagination`
/// ids — the wrapper and the nav — and a patch addressed the wrong one).
func paginationDemo(_ door: ShowcaseStateDoor) -> some View {
	WebUIPagination(
		page: door.state.page,
		pages: 12,
		id: ShowcaseRegion.pagination.idToken,
		rowsPerPage: door.state.rowsPerPage,
		rowsPerPageOptions: [10, 25, 50, 100]
	)
	.onPageChange { me, page in
		let next = door.commit { $0.page = page }
		return .fragments([me.update(paginationDemo(next))])
	}
	.onRowsPerPageChange { me, size in
		let next = door.commit { state in
			state.rowsPerPage = size
			state.page = 1
		}
		return .fragments([me.update(paginationDemo(next))])
	}
}

// MARK: - tree demo

// the showcase tree's node graph, shared by render + toggle routing.
private let showcaseTreeNodes: [WebUITree<TreeItem>.Node] = [
	WebUITree.Node(id: .src, label: "src", icon: .folder, children: [
		WebUITree.Node(id: .main, label: "main.swift", icon: .fileText),
		WebUITree.Node(id: .ui, label: "ui", icon: .folder, children: [
			WebUITree.Node(id: .view, label: "view.swift", icon: .fileText),
			WebUITree.Node(id: .state, label: "state.swift", icon: .fileText),
		]),
	]),
	WebUITree.Node(id: .tests, label: "tests", icon: .folder, children: [
		WebUITree.Node(id: .smoke, label: "smoke.swift", icon: .fileText),
	]),
]

private func treeNodeHasChildren(_ item: TreeItem) -> Bool {
	func find(_ nodes: [WebUITree<TreeItem>.Node]) -> Bool {
		for node in nodes {
			if node.id == item { return !(node.children?.isEmpty ?? true) }
			if let children = node.children, find(children) { return true }
		}
		return false
	}
	return find(showcaseTreeNodes)
}

func treeDemo(_ door: ShowcaseStateDoor) -> some View {
	WebUITree<TreeItem>(
		nodes: showcaseTreeNodes,
		id: ShowcaseRegion.tree.idToken,
		expanded: door.state.treeExpanded,
		selected: door.state.treeSelected,
		onToggle: { _, item in
			let next = door.commit { state in
				if treeNodeHasChildren(item) {
					if state.treeExpanded.contains(item) {
						state.treeExpanded.remove(item)
					} else {
						state.treeExpanded.insert(item)
					}
				} else {
					state.treeSelected = item
				}
			}
			return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.tree) {
				treeDemo(next)
			})])
		}
	)
}
