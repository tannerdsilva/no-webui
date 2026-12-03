// MARK: - width-probe capability island
//
// the reference conformer for the resizable contract: the same swift renders the
// server-side fallback (width nil) and the wasm mount (measured width), and the
// region carries a stable `data-probe-width` marker so a gate can assert a
// re-render by reading one attribute.
//
// the body is the `ViewNode` DSL, not a hand-built string: the host mount
// (`IslandView`) and the artifact (`IslandEntry.run`) both call `body`, so the
// first paint and every resize render are the same bytes by construction. the
// engine's args envelope is decoded once, by the shared entry harness.

import WebUIIslandWire
import WebUIMarkup

/// the resizable width probe: input text plus the measured container width.
public enum WidthProbeIsland: Island {
	public static let name = "width-probe"

	/// the engine watches this region's container and re-renders on resize.
	public static var resizes: Bool { true }

	/// the measured width as a stable attribute, `nil` before any layout has
	/// happened — the server always renders that case.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		let widthText = width.map(String.init) ?? "nil"
		return Element(
			.div,
			[
				.class(ClassName("island island--width-probe")),
				.data(name: "probe-width", value: widthText),
			]
		) {
			Span(class: "island__msg") {
				Text("\(input) — width \(widthText)px")
			}
		}.viewNode
	}
}
