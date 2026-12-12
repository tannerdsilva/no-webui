// MARK: - the chart capability island
//
// the client half of the chart pipeline, and the reason the two-phase split
// exists: ``ChartSpec`` travels to the browser as a `WUI1` binary frame, the
// artifact decodes it without a json parse, and every region re-lays the plot
// at the width a `ResizeObserver` measured. selection is client-local: a mark
// click carries `data-island-action="chart-select~<category>"`, the reducer
// toggles the selected category, and the region re-paints with no websocket
// frame and no server round trip.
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
/// the declaration and the one client-owned bit: which category the user has
/// selected. the selection is seeded from the spec's own
/// ``ChartConfig/selection`` when that is a category, so a page can ship a
/// chart pre-selected and the first click toggles it off.
public struct ChartIslandState: Sendable, Equatable {
	/// the chart declaration the region was mounted with.
	public var spec: ChartSpec
	/// the selected category; `nil` is no selection.
	public var selectedCategory: String?

	public init(spec: ChartSpec, selectedCategory: String? = nil) {
		self.spec = spec
		if let selectedCategory {
			self.selectedCategory = selectedCategory
		} else if case .category(let initial)? = spec.config.selection?.value {
			self.selectedCategory = initial
		} else {
			self.selectedCategory = nil
		}
	}
}

// MARK: - ChartIslandAction

/// a client-local mark click: `data-island-action="chart-select~<category>"`.
///
/// the payload is the mark's category — a bar's band, a sector's label, a
/// radar spoke's axis — escaped by ``ActionPart`` exactly as a server-routed
/// control's would be, so the attribute an island writes and the frame its
/// reducer decodes cannot disagree.
public struct ChartIslandAction: DecodableAction, Equatable {
	public static let family = "chart-select"

	/// the clicked mark's category.
	public let category: String

	public init(category: String) { self.category = category }

	/// the encoder half: the one slot this family writes.
	public var parts: [ActionPart] { [ActionPart(category)] }

	public init?(parts: [ActionPart]) {
		guard parts.count == 1, let category = parts[0].decoded else { return nil }
		self.category = category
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
/// machine — select a category, or deselect it on a repeat click.
public enum ChartIsland: InteractiveIsland {
	public typealias Input = ChartSpec
	public typealias State = ChartIslandState
	public typealias Action = ChartIslandAction

	public static let name = "chart"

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

	/// toggle the clicked category: a new category replaces the selection, the
	/// same category clears it.
	public static func reduce(_ state: inout ChartIslandState, action: ChartIslandAction) {
		if state.selectedCategory == action.category {
			state.selectedCategory = nil
		} else {
			state.selectedCategory = action.category
		}
	}

	public static func body(_ state: ChartIslandState, width: Int?) -> ViewNode {
		var active = state.spec
		if let selected = state.selectedCategory {
			active.config.selection = SelectionConfig(axis: .x, value: .category(selected))
		} else if state.spec.config.selection != nil {
			// a seeded selection was cleared by the reducer: the declaration's
			// own selection must not survive it.
			active.config.selection = nil
		}
		let resolved = active.resolve(widthOverride: width)
		let figure: ViewNode
		if active.config.enablesIslandSelection {
			figure = ChartSVGEmitter.render(
				resolved,
				id: active.id,
				ariaLabel: active.ariaLabel,
				wiring: IslandChartWiring()
			)
		} else {
			figure = ChartSVGEmitter.render(
				resolved,
				id: active.id,
				ariaLabel: active.ariaLabel,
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
