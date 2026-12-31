// MARK: - the chart capability island
//
// the client half of the chart pipeline, and the reason the two-phase split
// exists: ``ChartSpec`` travels to the browser as a `WUI1` binary frame, the
// artifact decodes it without a json parse, and every region re-lays the plot
// at the width a `ResizeObserver` measured. selection is client-local: a mark
// click carries `data-island-action="chart-select~<axis>~<category>"`, the
// reducer toggles the selected category on that axis, and the region re-paints
// with no websocket frame and no server round trip.
//
// the same `body` runs on the server for the region's first paint (width
// `nil`, so the declaration's own aspect ratio decides the canvas) and inside
// `WebUIChartIsland.wasm` for the mount and every resize — one renderer, one
// grammar, one emitter, so the fallback and the mounted region cannot drift.
//
// this file is foundation-free and logging-free by construction.

import WebUIWire

// MARK: - ChartIslandState

/// the per-region state a mounted chart island holds.
///
/// the declaration and the one client-owned bit: which datum the user has
/// selected, on which axis. the selection is seeded from the spec's own
/// ``ChartConfig/selection``, so a page can ship a chart pre-selected and the
/// first click toggles it off.
public struct ChartIslandState: Sendable, Equatable {
	/// the chart declaration the region was mounted with.
	public var spec: ChartSpec
	/// the full axis + datum selection; preserves `.y` on horizontal bars.
	public var selection: SelectionConfig?

	/// the selected category label, when ``selection`` addresses a category.
	public var selectedCategory: String? {
		get {
			guard case .category(let label)? = selection?.value else { return nil }
			return label
		}
		set {
			if let newValue {
				selection = SelectionConfig(axis: selection?.axis ?? .x, value: .category(newValue))
			} else {
				selection = nil
			}
		}
	}

	/// seed the state from `selection`, else from the declaration's own
	/// ``ChartConfig/selection``.
	public init(spec: ChartSpec, selection: SelectionConfig? = nil) {
		self.spec = spec
		self.selection = selection ?? spec.config.selection
	}

	/// the category-only door: a category selection on the x axis, else none.
	public init(spec: ChartSpec, selectedCategory: String?) {
		self.spec = spec
		if let selectedCategory {
			self.selection = SelectionConfig(axis: .x, value: .category(selectedCategory))
		} else {
			self.selection = nil
		}
	}
}

// MARK: - ChartIslandAction

/// a client-local mark click: `data-island-action="chart-select~<axis>~<category>"`.
///
/// the payload is the mark's axis and category — a bar's band, a sector's
/// label, a radar spoke's axis — escaped by ``ActionPart`` exactly as a
/// server-routed control's would be, so the attribute an island writes and the
/// frame its reducer decodes cannot disagree. a legacy one-part frame
/// (`chart-select~<category>`) decodes as an x-axis selection.
public struct ChartIslandAction: DecodableAction, Equatable {
	public static let family = "chart-select"

	/// the axis the clicked mark's category lives on.
	public let axis: ChartAxis
	/// the clicked mark's category.
	public let category: String

	public init(axis: ChartAxis = .x, category: String) {
		self.axis = axis
		self.category = category
	}

	/// the encoder half: the axis slot, then the category slot.
	public var parts: [ActionPart] {
		[ActionPart(axis == .x ? "x" : "y"), ActionPart(category)]
	}

	public init?(parts: [ActionPart]) {
		if parts.count == 2, let rawAxis = parts[0].decoded, let category = parts[1].decoded {
			switch rawAxis {
			case "x": self.axis = .x
			case "y": self.axis = .y
			default: return nil
			}
			self.category = category
			return
		}
		if parts.count == 1, let category = parts[0].decoded {
			self.axis = .x
			self.category = category
			return
		}
		return nil
	}
}

// MARK: - ChartIslandClass

/// the chart region's own class token.
///
/// the design-system sheet declares no rule for it, so it is not a control role
/// and no generated `SheetClass` token exists in the wire leaf an island may
/// import. it is the region's own hook, spelled once: the width the figure was
/// laid out for rides `data-chart-width` beside it.
private enum ChartIslandClass: String, Sendable, CSSClass {
	/// the figure wrapper the chart svg renders inside.
	case figure = "island-chart"
}

// MARK: - ChartIsland

/// the unified chart capability island (`name == "chart"`).
///
/// `resizes == true`: the engine re-invokes the region renderer at every
/// measured container width, and the layout solver re-flows the plot at that
/// width instead of scaling a fixed svg. `reduce` is the whole client state
/// machine — select a category on an axis, or deselect it on a repeat click.
public enum ChartIsland: InteractiveIsland {
	public typealias Input = ChartSpec
	public typealias State = ChartIslandState
	public typealias Action = ChartIslandAction

	public static let name = "chart"

	/// schema `2`: the `WUI1` frame carries the config's `markHook` and the
	/// default island selection flipped on. a schema-1 artifact refuses a v2
	/// frame and a v2 artifact refuses a v1 frame, so a stale pair falls back
	/// to the server-rendered region instead of reading a moved layout.
	public static var schemaVersion: UInt16 { 2 }

	/// this island takes ``Island/handle``'s derived door rather than a stored
	/// copy: `name` and `resizes` below are the whole identity, so a page mounts
	/// `ChartIsland.handle` from them and the artifact spends no bytes on a
	/// second declaration (its pinned ceiling has none to spare — see the
	/// `budget` verb).

	/// the engine watches this region's container and re-renders on resize.
	public static var resizes: Bool { true }

	public static func initialState(from input: ChartSpec) -> ChartIslandState {
		ChartIslandState(spec: input)
	}

	/// toggle the clicked category on its axis: the same axis and category
	/// clears the selection, a different axis or category replaces it.
	public static func reduce(_ state: inout ChartIslandState, action: ChartIslandAction) {
		if state.selection?.axis == action.axis,
			case .category(let current)? = state.selection?.value,
			current == action.category
		{
			state.selection = nil
		} else {
			state.selection = SelectionConfig(axis: action.axis, value: .category(action.category))
		}
	}

	public static func body(_ state: ChartIslandState, width: Int?) -> ViewNode {
		var active = state.spec
		active.config.selection = state.selection
		let resolved = active.resolve(widthOverride: width)
		let figure: ViewNode
		if active.config.enablesIslandSelection {
			figure = ChartSVGEmitter.render(
				resolved,
				id: active.id,
				ariaLabel: active.ariaLabel,
				markHook: active.config.markHook,
				wiring: IslandChartWiring()
			)
		} else {
			figure = ChartSVGEmitter.render(
				resolved,
				id: active.id,
				ariaLabel: active.ariaLabel,
				markHook: active.config.markHook,
				wiring: StaticChartWiring()
			)
		}
		// the region publishes the width it laid out for. the stylesheet reads
		// `--chart-w` off the figure; the attribute is the browser gates' and a
		// page author's witness that the re-render followed the measurement.
		return Element(
			.div,
			[
				.class(ClassName(ChartIslandClass.figure)),
				.data(name: "chart-width", value: "\(Int(resolved.metrics.width))"),
			]
		) {
			figure.viewNode
		}.viewNode
	}
}
