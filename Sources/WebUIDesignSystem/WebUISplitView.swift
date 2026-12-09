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

	public func render(into buffer: inout HTMLBuffer) {
		let percent = Int((ratio * 100).rounded())
		let low = Int((minimum * 100).rounded())
		let high = Int((maximum * 100).rounded())
		// spelled as literals, not composed from the raw value: the sheet's
		// orphan ratchet reads emitter tokens in swift source, and a composed
		// name is invisible to it.
		let orientationClass = orientation == .vertical ? "split-view split-view--vertical" : "split-view split-view--horizontal"

		var html = "<div class=\"\(orientationClass)\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += " data-split-pane"
		html += " data-split-orientation=\"\(orientation.rawValue)\""
		html += " data-split-ratio=\"\(percent)\""
		html += " data-split-default=\"\(percent)\""
		html += " data-split-min=\"\(low)\""
		html += " data-split-max=\"\(high)\""
		if let storageKey { html += " data-split-storage=\"\(htmlEscape(storageKey))\"" }
		html += " style=\"--split-ratio:\(percent)\">"
		html += "<div class=\"split-view__pane split-view__pane--leading\">"
		buffer.append(html)
		leading.render(into: &buffer)
		buffer.append("</div>")

		var sash = "<div class=\"split-view__sash\">"
		sash += "<div class=\"split-view__grip\" data-split-grip"
		sash += Aria.attributes(
			[
				.label("Resize panes"),
				.orientation(orientation == .horizontal ? .vertical : .horizontal),
				.valuemin(low),
				.valuemax(high),
				.valuenow(percent),
			],
			role: .separator
		)
		sash += " tabindex=\"0\"></div>"
		if let collapsible {
			sash += "<button type=\"button\" class=\"split-view__collapse\""
			sash += " data-split-collapse=\"\(collapsible.rawValue)\""
			sash += Aria.expanded(.yes).render()
			sash += " aria-label=\"Collapse \(collapsible.rawValue) pane\">"
			sash += WebUIIcon(.chevronLeft, size: .small).markup.html
			sash += "</button>"
		}
		sash += "</div>"
		buffer.append(sash)

		buffer.append("<div class=\"split-view__pane split-view__pane--trailing\">")
		trailing.render(into: &buffer)
		buffer.append("</div></div>")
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

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<div class=\"dock-layout\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += ">"
		html += "<nav class=\"dock-layout__rail\""
		html += Aria.attributes([.label(label)], role: .navigation)
		html += ">"
		for app in apps {
			html += "<button type=\"button\" class=\"dock-layout__app"
			html += app.selected ? " dock-layout__app--active" : ""
			html += "\" data-dock-app=\"\(htmlEscape(app.id))\""
			html += Aria.attributes(
				[.label(app.label)] + (app.selected ? [.current(.page)] : []),
				role: nil
			)
			html += ">"
			html += WebUIIcon(app.icon, size: .medium).markup.html
			html += "</button>"
		}
		html += "</nav>"
		html += "<div class=\"dock-layout__workspace\">"
		buffer.append(html)
		content.render(into: &buffer)
		buffer.append("</div></div>")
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

	public func render(into buffer: inout HTMLBuffer) {
		let base = id
		let wired = onSelect != nil && base != nil
		let me = base.map { ElementRef.stable($0) } ?? ElementRef.stable("webui-tab-bar")
		var html = "<nav class=\"tab-bar\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += Aria.attributes([.label("Open tabs")], role: .tablist)
		html += ">"
		for tab in tabs {
			let isActive = tab.id == active
			html += "<button class=\"tab-bar__tab"
			html += isActive ? " tab-bar__tab--active" : ""
			html += "\" data-tab=\"\(htmlEscape(tab.id))\""
			html += Aria.attributes([.selected(isActive ? .yes : .no)], role: .tab)
			if let base { html += " id=\"\(htmlEscape(base))-\(htmlEscape(tab.id))\"" }
			if wired, let onSelect, let base {
				let handler = onSelect
				let tabID = tab.id
				html += wiredControlAttributes(id: "\(base)-\(tabID)", handler: { _ in await handler(me, tabID) })
			}
			html += "><span class=\"tab-bar__title\">\(htmlEscape(tab.title))</span>"
			if tab.closable {
				html += "<span class=\"tab-bar__close\">"
				html += WebUIIcon(.x, size: .small).markup.html
				html += "</span>"
			}
			html += "</button>"
		}
		html += "</nav>"
		buffer.append(html)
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

	public func render(into buffer: inout HTMLBuffer) {
		var html = "<footer class=\"status-bar\""
		if let id { html += " id=\"\(htmlEscape(id))\"" }
		html += Aria.attributes([.label("Status")], role: nil)
		html += ">"
		for item in items {
			html += "<span class=\"status-bar__item\">"
			if let icon = item.icon {
				html += WebUIIcon(icon, size: .small).markup.html
			}
			html += "<span class=\"status-bar__label\">\(htmlEscape(item.label))</span>"
			if let value = item.value {
				html += "<span class=\"status-bar__value\""
				if let itemID = item.id { html += " id=\"\(htmlEscape(itemID))\"" }
				html += ">\(htmlEscape(value))</span>"
			}
			html += "</span>"
		}
		html += "</footer>"
		buffer.append(html)
	}
}
