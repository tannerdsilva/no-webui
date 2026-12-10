import WebUI

// MARK: - VirtualList

/// a list that renders only its visible window, however many rows it holds.
///
/// a million rows cannot exist as a million elements — the pi 5 ceiling is
/// 1,500 live nodes for the whole page — and they cannot exist as one
/// 28,000,000-px scroller either, because a browser stops addressing a css
/// height around 16,777,216 px. the view solves both with one geometry:
///
/// - the scroller's sizer is capped at `pageHeight` (15,000,000 px), and the
///   row layer is translated so the window the scrollbar names is the window
///   on screen. `VirtualViewport` owns that arithmetic; a 1,000,000-row list
///   is 28,000,000 logical px against a 15,000,000-px sizer, and the scrollbar
///   still walks the whole list continuously.
/// - only the rows intersecting the viewport, plus `overscan` on each side,
///   are emitted — about 36 rows for a 480-px viewport at 28 px per row, not
///   one million. the client's `data-virtual-list` binder then recycles those
///   row shells on scroll, updating `data-virtual-index` and any
///   `[data-virtual-label]` in place instead of recreating them.
///
/// the row content is the caller's: `row(index)` builds one row's nodes. when
/// `labelFormat` is given, each row also carries a `[data-virtual-label]`
/// span whose text the binder can renumber on the client (`{i}` is the
/// one-based row number, `{n}` the total), which is what makes a recycled
/// shell show the right row after a fast scroll. a row whose content depends
/// on more than its index should render a `[data-virtual-label]` of its own
/// and keep the rest index-invariant, or be re-rendered by a wired handler.
///
/// the component emits no class names and no css: the geometry is inline, so
/// it inherits the page's theme and never depends on the design-system sheet
/// for correctness.
@available(*, deprecated, message: "use LazyVStack(content:) for the windowed-render case; this geometry has no SwiftUI twin")
public struct WebUIVirtualList: View {
	/// the scroller's dom id, when the caller wants to address it.
	public let id: String?
	/// how many rows the list holds.
	public let itemCount: Int
	/// the uniform row height in px.
	public let itemHeight: Int
	/// how many rows of overscan sit on each side of the visible window.
	public let overscan: Int
	/// the scroller's height in px — the viewport the window is cut from.
	public let viewportHeight: Int
	/// the scroll sizer's css height ceiling.
	public let pageHeight: Int
	/// an optional row-label template (`{i}` = one-based row, `{n}` = total),
	/// re-applied by the client's slot pool.
	public let labelFormat: String?
	/// one row's nodes, by zero-based index.
	public let row: @Sendable (Int) -> ViewNode

	/// a virtualized list over `itemCount` uniform rows.
	public init(
		id: String? = nil,
		itemCount: Int,
		itemHeight: Int = 28,
		overscan: Int = 4,
		viewportHeight: Int = 480,
		pageHeight: Int = VirtualViewport.defaultPageHeight,
		labelFormat: String? = nil,
		@ViewBuilder row: @escaping @Sendable (Int) -> ViewNode
	) {
		self.id = id
		self.itemCount = max(0, itemCount)
		self.itemHeight = max(1, itemHeight)
		self.overscan = max(0, overscan)
		self.viewportHeight = max(1, viewportHeight)
		self.pageHeight = max(1, pageHeight)
		self.labelFormat = labelFormat
		self.row = row
	}

	public var body: some View {
		let viewport = VirtualViewport(
			itemHeight: itemHeight, overscan: overscan, pageHeight: pageHeight
		)
		let window = viewport.window(offset: 0, extent: viewportHeight, count: itemCount)
		// the scroller's bag is emitted in the exact order the string builder
		// wrote it: role, id, the four data counters, the optional format, style.
		// no class names and no sheet dependency — the geometry is inline, so
		// every style value is carried verbatim through `.custom` (the typed
		// `.style` door spells `property: value;`, which is different bytes).
		// `role="presentation"` takes the typed `.role` door. `list`, `listitem`
		// and `aria-posinset`/`aria-setsize` have no ``AriaRole``/``Aria`` case,
		// so they stay raw attributes rather than gaining a vocabulary here.
		var outer: [ElementAttribute] = [.custom(name: "role", value: "list")]
		if let id { outer.append(.id(id)) }
		outer.append(.behavior(name: "data-virtual-list", value: ""))
		outer.append(.data(name: "virtual-count", value: String(itemCount)))
		outer.append(.data(name: "virtual-item-height", value: String(itemHeight)))
		outer.append(.data(name: "virtual-overscan", value: String(overscan)))
		outer.append(.data(name: "virtual-page-height", value: String(pageHeight)))
		if let labelFormat { outer.append(.data(name: "virtual-format", value: labelFormat)) }
		outer.append(.custom(name: "style", value: "position:relative;height:\(viewportHeight)px;overflow-y:auto;overflow-x:hidden"))

		let sizer: [ElementAttribute] = [
			.role(.presentation),
			.behavior(name: "data-virtual-sizer", value: ""),
			.custom(name: "style", value: "position:relative;height:\(window.scroll.scrollHeight)px"),
		]
		let layer: [ElementAttribute] = [
			.role(.presentation),
			.behavior(name: "data-virtual-window", value: ""),
			.custom(name: "style", value: "position:absolute;left:0;right:0;top:0;transform:translateY(\(window.layerTop)px)"),
		]

		return Element(.div, outer) {
			Element(.div, sizer) {
				Element(.div, layer) {
					let first = window.range.lowerBound
					for index in window.range {
						let top = (index - first) * itemHeight
						let rowAttrs: [ElementAttribute] = [
							.behavior(name: "data-virtual-row", value: ""),
							.data(name: "virtual-index", value: String(index)),
							.custom(name: "role", value: "listitem"),
							.custom(name: "aria-posinset", value: String(index + 1)),
							.custom(name: "aria-setsize", value: String(itemCount)),
							.custom(name: "style", value: "position:absolute;left:0;right:0;top:0;height:\(itemHeight)px;transform:translateY(\(top)px)"),
						]
						Element(.div, rowAttrs) {
							row(index)
							if let labelFormat {
								Element(.span, [.behavior(name: "data-virtual-label", value: "")]) {
									Text(label(labelFormat, index: index))
								}
							}
						}
					}
				}
			}
		}
	}

	/// the server-side spelling of the label the client re-applies.
	private func label(_ format: String, index: Int) -> String {
		var result = ""
		result.reserveCapacity(format.count + 8)
		var cursor = format.startIndex
		while cursor < format.endIndex {
			if format[cursor] == "{" {
				let rest = format[cursor...]
				if rest.hasPrefix("{i}") {
					result += String(index + 1)
					cursor = format.index(cursor, offsetBy: 3)
					continue
				}
				if rest.hasPrefix("{n}") {
					result += String(itemCount)
					cursor = format.index(cursor, offsetBy: 3)
					continue
				}
			}
			result.append(format[cursor])
			cursor = format.index(after: cursor)
		}
		return result
	}
}
