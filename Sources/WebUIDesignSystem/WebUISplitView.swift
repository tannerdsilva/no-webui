import WebUI

// MARK: - SplitView

/// two panes and a draggable sash: the workspace's resizable division.
///
/// the initial ratio ships as `--split-ratio` (a percentage) and
/// `data-split-ratio`; the engine's `data-split-pane` binder owns pointer
/// drag, keyboard resize (arrows move the sash 16 px, Home/End go to the
/// constraints), double-click reset, and `localStorage` persistence under
/// `webui-split:<storageKey>`. the server renders the initial ratio and the
/// client may restore a stored one — no script in the page itself.
///
/// `collapsible` adds one toggle to the sash: it collapses the named pane to
/// zero width and restores the ratio it had. the pane stays in the DOM (and
/// its `aria-expanded` toggle stays reachable on the sash).
public struct WebUISplitView: View {
	public enum Orientation: String, Sendable {
		case horizontal
		case vertical
	}

	/// which pane the sash's toggle collapses.
	public enum Collapsible: String, Sendable {
		case leading
		case trailing
	}

	public let orientation: Orientation
	/// initial ratio of the leading pane, `0...1`.
	public let ratio: Double
	/// smallest leading ratio the sash may reach, `0...1`.
	public let minimum: Double
	/// largest leading ratio the sash may reach, `0...1`.
	public let maximum: Double
	/// `localStorage` key suffix; `nil` disables persistence.
	public let storageKey: String?
	public let collapsible: Collapsible?
	public let id: String?
	public let leading: ViewNode
	public let trailing: ViewNode

	public init(
		orientation: Orientation = .horizontal,
		ratio: Double = 0.5,
		minimum: Double = 0.2,
		maximum: Double = 0.8,
		storageKey: String? = nil,
		collapsible: Collapsible? = nil,
		id: String? = nil,
		@ViewBuilder leading: () -> ViewNode,
		@ViewBuilder trailing: () -> ViewNode
	) {
		// a ratio outside its own constraints is not a usable pane: clamp the
		// constraints first (a caller may pass them inverted), then the ratio.
		let low = Swift.min(Swift.max(minimum, 0), 1)
		let high = Swift.min(Swift.max(maximum, low), 1)
		self.orientation = orientation
		self.ratio = Swift.min(Swift.max(ratio, low), high)
		self.minimum = low
		self.maximum = high
		self.storageKey = storageKey
		self.collapsible = collapsible
		self.id = id
		self.leading = leading()
		self.trailing = trailing()
	}

	public var body: some View {
		let percent = Int((ratio * 100).rounded())
		let low = Int((minimum * 100).rounded())
		let high = Int((maximum * 100).rounded())
		// the sheet declares the vertical variant only; `split-view--horizontal`
		// is unstyled debt with no generated token, so it keeps its spelling.
		var root: [ElementAttribute] = [.sheetClass(SheetClass.splitView)]
		if orientation == .vertical {
			root.append(.sheetClass(SheetClass.splitViewVertical))
		} else {
			root.append(.class(ClassName("split-view--horizontal")))
		}
		if let id { root.append(.id(id)) }
		root.append(.behavior(name: "data-split-pane", value: ""))
		root.append(.data(name: "split-orientation", value: orientation.rawValue))
		root.append(.data(name: "split-ratio", value: String(percent)))
		root.append(.data(name: "split-default", value: String(percent)))
		root.append(.data(name: "split-min", value: String(low)))
		root.append(.data(name: "split-max", value: String(high)))
		if let storageKey { root.append(.data(name: "split-storage", value: storageKey)) }
		// `style` is carried verbatim: the declaration has no `; ` pair spelling.
		root.append(.custom(name: "style", value: "--split-ratio:\(percent)"))

		// the grip's aria run is role-first, then the five pairs in source order.
		let grip: [ElementAttribute] = [
			.sheetClass(SheetClass.splitViewGrip),
			.behavior(name: "data-split-grip", value: ""),
			.role(.separator),
			.aria([
				.label("Resize panes"),
				.orientation(orientation == .horizontal ? .vertical : .horizontal),
				.valuemin(low),
				.valuemax(high),
				.valuenow(percent),
			]),
			.tabindex(0),
		]

		// the sash's children are built outside the builder: the collapse
		// button's bag is assembled conditionally, and a builder block admits
		// view expressions, not attribute mutation.
		var sashChildren: [ViewNode] = [Element(.div, grip) { EmptyView() }.viewNode]
		if let collapsible {
			var collapse: [ElementAttribute] = [
				.type("button"),
				.sheetClass(SheetClass.splitViewCollapse),
				.data(name: "split-collapse", value: collapsible.rawValue),
			]
			collapse.append(.aria([.expanded(.yes), .label("Collapse \(collapsible.rawValue) pane")]))
			sashChildren.append(Element(.button, collapse) {
				WebUIIcon(.chevronLeft, size: .small)
			}.viewNode)
		}

		return Element(.div, root) {
			Element(.div, [.sheetClass(SheetClass.splitViewPane), .sheetClass(SheetClass.splitViewPaneLeading)]) {
				leading
			}
			Element(.div, [.sheetClass(SheetClass.splitViewSash)]) {
				.group(sashChildren)
			}
			Element(.div, [.sheetClass(SheetClass.splitViewPane), .sheetClass(SheetClass.splitViewPaneTrailing)]) {
				trailing
			}
		}
	}
}

// MARK: - DockLayout

/// a desktop workspace shell: a leading rail of dock apps beside the main
/// region. the rail is navigation (buttons carrying `data-dock-app` and
/// `aria-current` on the selected app); the workspace is the caller's column,
/// which is where a ``WebUITabBar``, a ``WebUISplitView`` and a
/// ``WebUIStatusBar`` compose.
public struct WebUIDockLayout: View {
	public struct DockApp: Sendable, Equatable {
		public let id: String
		public let label: String
		public let icon: IconName
		public let selected: Bool

		public init(id: String, label: String, icon: IconName, selected: Bool = false) {
			self.id = id
			self.label = label
			self.icon = icon
			self.selected = selected
		}
	}

	public let apps: [DockApp]
	public let label: String
	public let id: String?
	public let content: ViewNode

	public init(
		apps: [DockApp],
		label: String = "Dock",
		id: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.apps = apps
		self.label = label
		self.id = id
		self.content = content()
	}

	public var body: some View {
		var root: [ElementAttribute] = [.sheetClass(SheetClass.dockLayout)]
		if let id { root.append(.id(id)) }
		let rail: [ElementAttribute] = [
			.sheetClass(SheetClass.dockLayoutRail),
			.role(.navigation),
			.aria([.label(label)]),
		]
		var appNodes: [ViewNode] = []
		for app in apps {
			var button: [ElementAttribute] = [
				.type("button"),
				.sheetClass(SheetClass.dockLayoutApp),
				.data(name: "dock-app", value: app.id),
				.aria([.label(app.label)]),
			]
			if app.selected { button.append(.sheetClass(SheetClass.dockLayoutAppActive)) }
			if app.selected { button.append(.aria([.current(.page)])) }
			appNodes.append(Element(.button, button) {
				WebUIIcon(app.icon, size: .medium)
			}.viewNode)
		}
		return Element(.div, root) {
			Element(.nav, rail) {
				.group(appNodes)
			}
			Element(.div, [.sheetClass(SheetClass.dockLayoutWorkspace)]) {
				content
			}
		}
	}
}

// MARK: - TabBar

/// a desktop tab strip: one row of tabs with exactly one active, an optional
/// close affordance, and the same typed `onSelect` door ``WebUITabs`` uses.
/// this is the window chrome's strip (denser, edge-to-edge); the content tabs
/// inside a panel remain ``WebUITabs``.
@available(*, deprecated, message: "use TabView(tabs:activeTab:id:onSelect:) for content tabs; the window strip keeps its own renderer")
public struct WebUITabBar: View {
	public struct Tab: Sendable, Equatable {
		public let id: String
		public let title: String
		public let closable: Bool

		public init(id: String, title: String, closable: Bool = false) {
			self.id = id
			self.title = title
			self.closable = closable
		}
	}

	public let tabs: [Tab]
	public let active: String
	public let id: String?
	/// tab-switch handler. receives `(me, tabID)` — `me` is the tablist root
	/// ref (the stable `id`), `tabID` the clicked tab's id. `nil` (default)
	/// renders the strip statically with no routing attributes.
	public var onSelect: (@Sendable (ElementRef, String) async -> [FragmentUpdate])?

	public init(
		tabs: [Tab],
		active: String,
		id: String? = nil,
		onSelect: (@Sendable (ElementRef, String) async -> [FragmentUpdate])? = nil
	) {
		self.tabs = tabs
		self.active = active
		self.id = id
		self.onSelect = onSelect
	}

	public var body: some View {
		let base = id
		let wired = onSelect != nil && base != nil
		let me = base.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-tab-bar")
		var root: [ElementAttribute] = [.sheetClass(SheetClass.tabBar)]
		if let id { root.append(.id(id)) }
		root.append(.role(.tablist))
		root.append(.aria([.label("Open tabs")]))
		var tabNodes: [ViewNode] = []
		for tab in tabs {
			let isActive = tab.id == active
			var attrs: [ElementAttribute] = [
				.sheetClass(SheetClass.tabBarTab),
				.data(name: "tab", value: tab.id),
				.role(.tab),
				.aria([.selected(isActive ? .yes : .no)]),
			]
			if isActive { attrs.append(.sheetClass(SheetClass.tabBarTabActive)) }
			if let base { attrs.append(.id("\(base)-\(tab.id)")) }
			if wired, let onSelect, let base {
				let handler = onSelect
				let tabID = tab.id
				attrs.append(contentsOf: wiredControlAttributeList(id: "\(base)-\(tabID)", handler: { _ in await handler(me, tabID) }))
			}
			tabNodes.append(Element(.button, attrs) {
				Element(.span, [.class(ClassName("tab-bar__title"))]) { Text(tab.title) }
				if tab.closable {
					Element(.span, [.sheetClass(SheetClass.tabBarClose)]) {
						WebUIIcon(.x, size: .small)
					}
				}
			}.viewNode)
		}
		return Element(.nav, root) {
			.group(tabNodes)
		}
	}
}

@available(*, deprecated, message: "use TabView(tabs:activeTab:id:onSelect:)")
public extension WebUITabBar {
	/// attach a tab-switch handler (fluent form; same drill as ``WebUITabs``).
	func onSelect(_ handler: @escaping @Sendable (ElementRef, String) async -> [FragmentUpdate]) -> Self {
		var copy = self
		copy.onSelect = handler
		return copy
	}
}

// MARK: - StatusBar

/// the window's bottom edge: a row of small labelled values (connection,
/// position, encoding, clock). an item's `id` names its value span, so a
/// handler can re-render one value without re-rendering the bar.
public struct WebUIStatusBar: View {
	public struct Item: Sendable, Equatable {
		public let label: String
		public let value: String?
		public let icon: IconName?
		public let id: String?

		public init(label: String, value: String? = nil, icon: IconName? = nil, id: String? = nil) {
			self.label = label
			self.value = value
			self.icon = icon
			self.id = id
		}
	}

	public let items: [Item]
	public let id: String?

	public init(items: [Item], id: String? = nil) {
		self.items = items
		self.id = id
	}

	public var body: some View {
		var root: [ElementAttribute] = [.sheetClass(SheetClass.statusBar)]
		if let id { root.append(.id(id)) }
		root.append(.aria([.label("Status")]))
		var itemNodes: [ViewNode] = []
		for item in items {
			var valueAttrs: [ElementAttribute] = [.sheetClass(SheetClass.statusBarValue)]
			if let itemID = item.id { valueAttrs.append(.id(itemID)) }
			itemNodes.append(Element(.span, [.sheetClass(SheetClass.statusBarItem)]) {
				if let icon = item.icon {
					WebUIIcon(icon, size: .small)
				}
				Element(.span, [.sheetClass(SheetClass.statusBarLabel)]) { Text(item.label) }
				if let value = item.value {
					Element(.span, valueAttrs) { Text(value) }
				}
			}.viewNode)
		}
		return Element(.footer, root) {
			.group(itemNodes)
		}
	}
}
