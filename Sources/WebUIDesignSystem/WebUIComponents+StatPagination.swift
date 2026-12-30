import Logging
import WebUI

// MARK: - WebUI Stat
/// KPI / metric card: a label, a large tabular value, an optional
/// trend (direction + magnitude) and compare note, and an optional
/// sparkline. Renders the canonical `.stat` block.
public struct WebUIStat: View {

	public let label: String
	public let value: String
	public let size: ControlSize
	/// Trend magnitude text, e.g. "+4.2%" — renders with the up/down
	/// arrow when `trendDirection` is set.
	public let trend: String?
	public let trendDirection: WebUIDesignSystem.Trend?
	/// Small muted note beside the trend, e.g. "vs last week".
	public let compare: String?
	/// Normalized sparkline data points (any indexed series).
	public let spark: [Double]?

	/// this component's own class for a shared size — the sheet's bytes are
	/// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
	private static func classFor(_ size: ControlSize) -> String {
		switch size {
			case .sm: return "stat stat--sm"
			case .md: return "stat"
			case .lg: return "stat stat--lg"
			case .xl: return "stat stat--xl"
		}
	}

	public init(
		label: String,
		value: String,
		size: ControlSize = .md,
		trend: String? = nil,
		trendDirection: WebUIDesignSystem.Trend? = nil,
		compare: String? = nil,
		spark: [Double]? = nil
	) {
		self.label = label
		self.value = value
		self.size = size
		self.trend = trend
		self.trendDirection = trendDirection
		self.compare = compare
		self.spark = spark
	}

	public var body: some View {
		// the trend arrow is a raw svg fragment; the builder body carries only
		// views, so the path and class are decided before the element tree.
		// the shared Trend offers `flat`, which `WebUIStat` never did: it
		// forwards the component's own class pattern and a neutral rule glyph.
		let trendArrow: (svg: InlineSVG, token: SheetClass)?
		if let trendDirection {
			let path: String
			// the sheet declares no `stat__trend--flat` rule: the shared `Trend`
			// offers a direction this component never had, so it forwards the
			// pattern the way it always has.
			let token: SheetClass
			switch trendDirection {
				case .up: path = "M2 6.5L5 3.5l3 3"; token = SheetClass.statTrendUp
				case .down: path = "M2 3.5L5 6.5l3-3"; token = SheetClass.statTrendDown
				case .flat: path = "M2 5h6"; token = SheetClass("stat__trend--flat")
			}
			let svg = InlineSVG(
				head: "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\"",
				tail: "><path d=\"\(path)\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
			)
			trendArrow = (svg, token)
		} else {
			trendArrow = nil
		}

		return Element(.div, [.class(ClassName(Self.classFor(size)))]) {
			Element(.span, [.sheetClass(SheetClass.statLabel)]) { Text(label) }
			Element(.span, [.sheetClass(SheetClass.statValue)]) { Text(value) }
			if let trend, let trendArrow {
				Element(.span, [.sheetClass(SheetClass.statRow)]) {
					Element(.span, [.class(ClassName(SheetClass.statTrend.css + " " + trendArrow.token.css))]) {
						trendArrow.svg
						Text(trend)
					}
					if let compare {
						Element(.span, [.sheetClass(SheetClass.statCompare)]) { Text(compare) }
					}
				}
			} else if let compare {
				Element(.span, [.sheetClass(SheetClass.statCompare)]) { Text(compare) }
			}
			if let spark, spark.count >= 2 {
				Element(.span, [.sheetClass(SheetClass.statSpark)]) {
					sparklineSVG(spark)
				}
			}
		}
	}

	/// A 100×32 viewBox sparkline: the series as a polyline, with a soft
	/// area fill beneath (CSS carries the token colors).
	private func sparklineSVG(_ points: [Double]) -> InlineSVG {
		let (minV, maxV) = (points.min() ?? 0, points.max() ?? 1)
		let span = maxV - minV
		let h = 32.0
		let step = 100.0 / Double(points.count - 1)
		let coords = points.enumerated().map { (i, v) -> String in
			let x = Double(i) * step
			let y = span == 0 ? h / 2 : h - ((v - minV) / span) * h
			return webuiFixedPoint(x, places: 1) + "," + webuiFixedPoint(y, places: 1)
		}
		let line = coords.joined(separator: " ")
		let area = "\(coords.first ?? "0,16") \(line) 100,32 0,32"
		return InlineSVG(
			head: "<svg viewBox=\"0 0 100 32\" preserveAspectRatio=\"none\"",
			tail: "><polygon class=\"stat__spark-area\" points=\"\(area)\"/><polyline class=\"stat__spark-line\" points=\"\(line)\"/></svg>"
		)
	}
}

// MARK: - WebUI Pagination
/// Page navigation with prev/next controls, a windowed page-number list
/// (first, last, and a ±1 window around the current page, gaps
/// ellipsized), and an optional rows-per-page meta control.
/// Renders `.pagination`.
public struct WebUIPagination: View {
	public let page: Int
	public let pages: Int
	/// Stable id prefix for interactive use: `{id}-prev`, `{id}-next`,
	/// `{id}-page-{n}`, `{id}-rows`. Omit for a purely display pagination.
	public let id: String?
	/// Rows-per-page meta: current size + allowed sizes.
	public let rowsPerPage: Int?
	public let rowsPerPageOptions: [Int]
	/// page-change click (prev/next/number); `nil` renders the controls
	/// statically. receives `(me, targetPage)`.
	public var onPageChange: (@Sendable (ElementRef, Int) async throws -> HandlerOutcome)?
	/// rows-per-page select change (`.change` event); receives `(me, newSize)`.
	public var onRowsPerPageChange: (@Sendable (ElementRef, Int) async throws -> HandlerOutcome)?
	private static let log = Logger(label: "webui.pagination")

	public init(
		page: Int,
		pages: Int,
		id: String? = nil,
		rowsPerPage: Int? = nil,
		rowsPerPageOptions: [Int] = [10, 25, 50, 100]
	) {
		self.page = page
		self.pages = pages
		self.id = id
		self.rowsPerPage = rowsPerPage
		self.rowsPerPageOptions = rowsPerPageOptions
		self.onPageChange = nil
		self.onRowsPerPageChange = nil
	}

	public var body: some View {
		let page = max(1, page)
		let pages = max(1, pages)
		// one identity roots the pager's controls: the caller's id keeps its
		// readable spelling, and every control is a named child of it, so the
		// element's `id=`, the rows-per-page label's `for=` and the registered
		// handler all read the same value.
		let controls = id.map { ExtrasIdentity.readable($0) }

		let interactiveWanted = onPageChange != nil || onRowsPerPageChange != nil
		if interactiveWanted, id == nil {
			Self.log.warning("WebUIPagination: typed handlers require a stable `id:` for routing; rendering controls statically.")
		}
		let wired = interactiveWanted && id != nil
		let me = id.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-pagination")

		var children: [ViewNode] = []

		// previous-page control
		var prevHandler: OutcomeHandler? = nil
		if wired, let onPageChange {
			let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
			prevHandler = { _ in try await h(me, max(1, page - 1)) }
		}
		var prevAttributes: [ElementAttribute] = [.sheetClass(SheetClass.paginationBtn)]
		let prevIdentity = controls?.child("prev")
		if let prevIdentity { prevAttributes.append(prevIdentity.idAttribute) }
		prevAttributes.append(.type("button"))
		prevAttributes.append(.aria([.label(RenderContext.currentStrings.previousPage)]))
		if page <= 1 { prevAttributes.append(.flag(.disabled)) }
		if wired {
			prevAttributes.append(contentsOf: prevIdentity?.wiring(.click, prevHandler) ?? [])
		}
		children.append(Element(.button, prevAttributes) {
			TrustedMarkup("&#8249;", from: .other("entity"))
		}.viewNode)

		for item in pageWindow(page: page, pages: pages) {
			switch item {
			case .ellipsis:
				children.append(Element(.span, [.sheetClass(SheetClass.paginationEllipsis)]) { Text("…") }.viewNode)
			case .number(let n):
				let isActive = n == page
				let cls = isActive ? "pagination__btn pagination__btn--active" : "pagination__btn"
				var pageHandler: OutcomeHandler? = nil
				if wired, let onPageChange {
					let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
					pageHandler = { _ in try await h(me, n) }
				}
				var attributes: [ElementAttribute] = [.class(ClassName(cls))]
				let pageIdentity = controls?.child("page", n)
				if let pageIdentity { attributes.append(pageIdentity.idAttribute) }
				attributes.append(.type("button"))
				if isActive { attributes.append(.aria([.current(.page)])) }
				if wired {
					attributes.append(contentsOf: pageIdentity?.wiring(.click, pageHandler) ?? [])
				}
				children.append(Element(.button, attributes) { Text(String(n)) }.viewNode)
			}
		}

		// next-page control
		var nextHandler: OutcomeHandler? = nil
		if wired, let onPageChange {
			let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onPageChange
			nextHandler = { _ in try await h(me, min(pages, page + 1)) }
		}
		var nextAttributes: [ElementAttribute] = [.sheetClass(SheetClass.paginationBtn)]
		let nextIdentity = controls?.child("next")
		if let nextIdentity { nextAttributes.append(nextIdentity.idAttribute) }
		nextAttributes.append(.type("button"))
		nextAttributes.append(.aria([.label(RenderContext.currentStrings.nextPage)]))
		if page >= pages { nextAttributes.append(.flag(.disabled)) }
		if wired {
			nextAttributes.append(contentsOf: nextIdentity?.wiring(.click, nextHandler) ?? [])
		}
		children.append(Element(.button, nextAttributes) {
			TrustedMarkup("&#8250;", from: .other("entity"))
		}.viewNode)

		if let rowsPerPage {
			var rowsHandler: OutcomeHandler? = nil
			if wired, let onRowsPerPageChange {
				let h: @Sendable (ElementRef, Int) async throws -> HandlerOutcome = onRowsPerPageChange
				rowsHandler = { event in
					let raw = event.value ?? ""
					let size = Int(raw) ?? rowsPerPage
					return try await h(me, size)
				}
			}
			// the `ClassName` door, not `.sheetClass`: the arena's
			// `harvestClasses` reads only `.class` bags, and `select` is one of
			// the 17 `ControlClass` tokens that mark `usesDesignSystem`.
			var selectAttributes: [ElementAttribute] = [.class(ClassName(SheetClass.select.css))]
			let rowsIdentity = controls?.child("rows")
			if let rowsIdentity { selectAttributes.append(rowsIdentity.idAttribute) }
			if wired {
				selectAttributes.append(contentsOf: rowsIdentity?.wiring(.change, rowsHandler) ?? [])
			}
			var options: [ViewNode] = []
			for opt in rowsPerPageOptions {
				var optionAttributes: [ElementAttribute] = [.value(String(opt))]
				if opt == rowsPerPage { optionAttributes.append(.flag(.selected)) }
				options.append(Element(.option, optionAttributes) { Text(String(opt)) }.viewNode)
			}
			// the rows-per-page select is a form control: name it with an
			// explicit `for` when the control carries an id, or wrap the
			// control when it does not — either way the association is real.
			if let rowsIdentity {
				children.append(Element(.span, [.sheetClass(SheetClass.paginationMeta)]) {
					Element(.label, [.for(rowsIdentity.spelling)]) { Text(RenderContext.currentStrings.rowsPerPage) }
					Element(.select, selectAttributes) { options }
				}.viewNode)
			} else {
				children.append(Element(.span, [.sheetClass(SheetClass.paginationMeta)]) {
					Element(.label) {
						Text(RenderContext.currentStrings.rowsPerPage)
						Element(.select, selectAttributes) { options }
					}
				}.viewNode)
			}
		}

		var rootAttributes: [ElementAttribute] = [.sheetClass(SheetClass.pagination)]
		if let id { rootAttributes.append(.id(id)) }
		rootAttributes.append(.aria([.label(RenderContext.currentStrings.pagination)]))
		return Element(.nav, rootAttributes) { children }
	}

	private enum Item {
		case number(Int)
		case ellipsis
	}

	/// 1 … 4 5 6 … 12 style windowing: first + last always, ±1 around the
	/// current page, gaps collapsed to a single ellipsis.
	private func pageWindow(page: Int, pages: Int) -> [Item] {
		if pages <= 7 { return (1...pages).map { .number($0) } }
		var shown: Set<Int> = [1, 2, pages - 1, pages]
		for n in max(1, page - 1)...min(pages, page + 1) { shown.insert(n) }
		var items: [Item] = []
		var prev = 0
		for n in shown.sorted() {
			if n - prev > 1 { items.append(.ellipsis) }
			items.append(.number(n))
			prev = n
		}
		return items
	}
}

// MARK: - WebUIPagination typed handlers

public extension WebUIPagination {
	/// attach a page-change handler. `me` references the pagination root;
	/// the receiver decides the next page.
	func onPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async throws -> HandlerOutcome) -> Self {
		var copy = self
		copy.onPageChange = handler
		return copy
	}

	/// attach a rows-per-page change handler; receives the new size.
	func onRowsPerPageChange(_ handler: @escaping @Sendable (ElementRef, Int) async throws -> HandlerOutcome) -> Self {
		var copy = self
		copy.onRowsPerPageChange = handler
		return copy
	}
}

// MARK: - WebUI Timeline
/// A vertical (or horizontal) event timeline with status dots. Each event
/// can be plain, completed (filled dot + check), current (pulsing dot), or
/// error (danger dot). Renders `.timeline`.
public struct WebUITimeline: View {

	/// one timeline entry: its timestamp, title, optional detail and status.
	public struct Event: Sendable {
		public let time: String
		public let title: String
		public let desc: String?
		public let status: StepStatus

		public init(time: String, title: String, desc: String? = nil, status: StepStatus = .pending) {
			self.time = time
			self.title = title
			self.desc = desc
			self.status = status
		}
	}

	public let events: [Event]
	public let orientation: Axis

	/// this component's own class for a shared orientation — same two bytes.
	private static func classFor(_ orientation: Axis) -> String {
		switch orientation {
			case .vertical: return "timeline"
			case .horizontal: return "timeline timeline--horizontal"
		}
	}

	/// this component's own class for a shared step status — `pending` is the bare
	/// base the 1.x `plain` case rendered; `done` forwards the pattern.
	private static func classFor(_ status: StepStatus) -> String {
		// `timeline__event--done` has no rule in the sheet: the 1.x `done` case
		// forwarded the pattern, and the shared `StepStatus` keeps that door.
		switch status {
			case .pending: return ""
			case .current: return SheetClass.timelineEventCurrent.css
			case .completed: return SheetClass.timelineEventCompleted.css
			case .done: return SheetClass("timeline__event--done").css
			case .error: return SheetClass.timelineEventError.css
		}
	}

	public init(events: [Event], orientation: Axis = .vertical) {
		self.events = events
		self.orientation = orientation
	}

	public var body: some View {
		return Element(.div, [.class(ClassName(Self.classFor(orientation)))]) {
			for event in events {
				let statusClass = Self.classFor(event.status)
				let statusCls = statusClass.isEmpty ? "" : " \(statusClass)"
				Element(.div, [.class(ClassName(SheetClass.timelineEvent.css + statusCls))]) {
					Element(.span, [.sheetClass(SheetClass.timelineDot)]) { EmptyView() }
					Element(.span, [.sheetClass(SheetClass.timelineTime)]) { Text(event.time) }
					Element(.div, [.sheetClass(SheetClass.timelineTitle)]) { Text(event.title) }
					if let desc = event.desc {
						Element(.div, [.sheetClass(SheetClass.timelineDesc)]) { Text(desc) }
					}
				}
			}
		}
	}
}

// MARK: - WebUI Tree
/// A recursive node tree with rotating carets, leaf indicators, icons,
/// and row selection. Open/closed state and selection are rendered from
/// the passed-in state (server-driven, like the interactive table); row
/// elements carry stable `id`s when a base `id` is provided.
/// Renders `.tree`.
///
/// the node identity is the caller's own type (`ID`): `Node.id`, `expanded`,
/// `selected` and the typed toggle handler speak it, so an expansion set can
/// only name a node the tree renders. the row ids fold `{base}-node-{id}`
/// from ``renderedID(_:)``'s readable spelling.
public struct WebUITree<ID: Hashable & Sendable>: View {
	/// one tree node: its caller-typed identity, label, optional icon and children.
	public struct Node: Sendable {
		public let id: ID
		public let label: String
		public let icon: IconName?
		public let children: [Node]?

		public init(id: ID, label: String, icon: IconName? = nil, children: [Node]? = nil) {
			self.id = id
			self.label = label
			self.icon = icon
			self.children = children
		}
	}

	public let nodes: [Node]
	public let id: String?
	public let expanded: Set<ID>
	public let selected: ID?
	/// node toggle / select click: `(me, nodeID)` — the clicked row's typed
	/// identity, decoded from the rooted `{id}-node-{node}` control id, so a
	/// page never parses the suffix itself. `nil` renders the tree statically.
	public let onToggle: (@Sendable (ElementRef, ID) async throws -> HandlerOutcome)?

	public init(
		nodes: [Node],
		id: String? = nil,
		expanded: Set<ID> = [],
		selected: ID? = nil,
		onToggle: (@Sendable (ElementRef, ID) async throws -> HandlerOutcome)? = nil
	) {
		self.nodes = nodes
		self.id = id
		self.expanded = expanded
		self.selected = selected
		self.onToggle = onToggle
	}

	public var body: some View {
		let interactive = onToggle != nil && id != nil
		// every row is a child of one identity: `{id}` roots the tree, its
		// node group is `{id}-node`, and each row adds the node's rendered
		// spelling. the handler inverts exactly that fold, so the row it
		// dispatches for is the row the attribute named.
		let root = id.map { ExtrasIdentity.readable($0) }
		let nodeGroup = root.map { $0.child("node") }
		var attributes: [ElementAttribute] = [
			.class(ClassName(interactive ? "tree tree--interactive" : "tree")),
			.role(.tree),
		]
		if let root {
			attributes.append(root.idAttribute)
		}
		if let onToggle, let id = id, let root, let nodeGroup {
			// the container handler decodes the clicked row's control id back
			// into the typed node identity: every row id is rooted at this
			// tree's own id, so the suffix after `{id}-node-` is the node's
			// rendered spelling, and the node whose spelling matches is the
			// node the handler receives.
			let prefix = nodeGroup.spelling + "-"
			let handler: OutcomeHandler = { event in
				guard let target = event.targetID, target.hasPrefix(prefix) else { return .fragments([]) }
				let suffix = String(target.dropFirst(prefix.count))
				guard let node = Self.findNode(in: nodes, spelling: suffix) else { return .fragments([]) }
				return try await onToggle(ElementRef.stable(id), node.id)
			}
			attributes.append(contentsOf: root.wiring(.click, handler))
		}
		return Element(.div, attributes) {
			for node in nodes { renderNode(node, level: 1, interactive: interactive, nodeGroup: nodeGroup) }
		}
	}

	/// the node whose rendered spelling matches `spelling`, depth-first in
	/// render order — the inverse of the derived row id.
	private static func findNode(in nodes: [Node], spelling: String) -> Node? {
		for node in nodes {
			if renderedID(node.id) == spelling { return node }
			if let children = node.children, let found = findNode(in: children, spelling: spelling) {
				return found
			}
		}
		return nil
	}

	private func renderNode(_ node: Node, level: Int, interactive: Bool, nodeGroup: ExtrasIdentity?) -> ViewNode {
		let hasChildren = !(node.children?.isEmpty ?? true)
		let isOpen = hasChildren && expanded.contains(node.id)
		let nodeCls = isOpen ? "tree__node tree__node--open" : "tree__node"
		let rowCls = selected == node.id ? "tree__row tree__row--selected" : "tree__row"
		let caretCls = hasChildren ? "tree__caret" : "tree__caret tree__caret--leaf"

		var nodeAttributes: [ElementAttribute] = [.class(ClassName(nodeCls))]
		if hasChildren { nodeAttributes.append(.role(.group)) }

		var rowAttributes: [ElementAttribute] = [.class(ClassName(rowCls))]
		if let nodeGroup {
			rowAttributes.append(nodeGroup.child(spelling: renderedID(node.id)).idAttribute)
		}
		rowAttributes.append(.role(.treeitem))
		rowAttributes.append(.aria([.level(level)]))
		if hasChildren {
			rowAttributes.append(.aria([.expanded(isOpen ? .yes : .no)]))
		}
		if interactive {
			rowAttributes.append(.tabindex(0))
		}

		return Element(.div, nodeAttributes) {
			Element(.div, rowAttributes) {
				Element(.span, [.class(ClassName(caretCls))]) { EmptyView() }
				if let icon = node.icon {
					Element(.span, [.class("tree__icon fill-slot")]) { WebUIIcon(icon, size: .slot) }
				}
				Element(.span, [.sheetClass(SheetClass.treeLabel)]) { Text(node.label) }
			}
			if let children = node.children, !children.isEmpty {
				Element(.div, [.sheetClass(SheetClass.treeChildren)]) {
					for child in children { renderNode(child, level: level + 1, interactive: interactive, nodeGroup: nodeGroup) }
				}
			}
		}.viewNode
	}
}

// MARK: - WebUIPagination typed identity door

public extension WebUIPagination {
	/// the typed door: the id prefix every routed control is derived from is the
	/// identity's spelling, so no call site composes `-prev`, `-next`, `-page-N`.
	init(
		page: Int,
		pages: Int,
		id: some DOMTarget,
		rowsPerPage: Int? = nil,
		rowsPerPageOptions: [Int] = [10, 25, 50, 100]
	) {
		self.init(
			page: page,
			pages: pages,
			id: id.idToken,
			rowsPerPage: rowsPerPage,
			rowsPerPageOptions: rowsPerPageOptions
		)
	}

	/// the typed door for a declaration-site identity.
	init(
		page: Int,
		pages: Int,
		id: ElementID,
		rowsPerPage: Int? = nil,
		rowsPerPageOptions: [Int] = [10, 25, 50, 100]
	) {
		self.init(
			page: page,
			pages: pages,
			id: id.domID,
			rowsPerPage: rowsPerPage,
			rowsPerPageOptions: rowsPerPageOptions
		)
	}
}
