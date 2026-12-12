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

import WebUIWire

// MARK: - WidthProbeIslandClass

/// the width probe's class tokens.
///
/// `island` is the chip frame the design-system sheet declares;
/// `island--width-probe` is the region's own marker, which the sheet does not
/// style. an island artifact links only the wire leaf and cannot see the design
/// system's generated `SheetClass` catalog, so the fixture names the two tokens
/// it writes itself.
enum WidthProbeIslandClass: String, Sendable, CSSClass {
	/// the chip frame the sheet styles.
	case island
	/// the region marker the probe's fixture carries.
	case widthProbe = "island--width-probe"
}

/// the resizable width probe: input text plus the measured container width.
public enum WidthProbeIsland: Island {
	public static let name = "width-probe"

	/// the probe's identity as a value: the grant, the engine's lazy-fetch url
	/// for it, and the resize flag the contract this product documents turns
	/// on. one declaration, so a host's `IslandMount` and the artifact's own
	/// grant cannot disagree.
	public static let handle = IslandHandle(name: name, resizes: true)

	/// the region renders the shipped sheet's frame plus its own marker, so it
	/// declares no ``Style`` of its own and the host document ships no
	/// `@layer host` rule for it.
	public typealias Styles = EmptyStyleScope

	/// the engine watches this region's container and re-renders on resize.
	public static var resizes: Bool { true }

	/// the measured width as a stable attribute, `nil` before any layout has
	/// happened — the server always renders that case.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		let widthText = width.map(String.init) ?? "nil"
		return Element(
			.div,
			[
				.class(ClassName(
					ClassName(WidthProbeIslandClass.island),
					ClassName(WidthProbeIslandClass.widthProbe)
				)),
				.data(name: "probe-width", value: widthText),
			]
		) {
			Span(class: "island__msg") {
				Text("\(input) — width \(widthText)px")
			}
		}.viewNode
	}
}
