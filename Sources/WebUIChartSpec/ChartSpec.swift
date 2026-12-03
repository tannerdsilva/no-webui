// MARK: - the chart-spec proof type
//
// the first typed payload: a chart series that compiles into an island. it is
// deliberately *variable-length* — a title and an arbitrary number of values —
// because that is where string marshaling actually costs (a json number array
// is ~4x the bytes and a parse; a length-prefixed f64 run is neither).
//
// the codec is `@IslandPayload`'s, generated at compile time from these two
// stored properties. the layout it writes is the one `IslandCodec.swift`
// documents and the one this type hand-rolled through 5.0's W2: big-endian,
// `String` = u16 utf-8 byte count + bytes, `[Double]` = u16 count + each
// value's u64 bit pattern (so NaN payloads survive round trips). both counts
// clamp at UInt16.max; a title cut mid-scalar fails the strict decode on the
// island, which lands on the server-rendered fallback — the safe degrade, never
// a crash. `IslandCodecTests.chartSpecWireLayout` pins a known value's exact
// bytes independently of the macro, so the wire cannot drift with the
// generator.

import WebUIIslandWire
import WebUIMarkup
import WebUISharedCore

@IslandPayload
public struct ChartSpec: Sendable, Equatable {
	public var title: String
	public var values: [Double]

	public init(title: String, values: [Double]) {
		self.title = title
		self.values = values
	}
}

// MARK: - the shared chart renderer

/// the render logic both sides run: the host for the region fallback
/// (`width: nil`) and the wasm module for the mount and every resize
/// re-render.
///
/// the `figure`/`figcaption` frame is the markup DSL; the `svg` subtree is one
/// `Raw` node because the leaf's `Tag` vocabulary deliberately excludes `svg`
/// (an svg subtree is markup its author vouches for, not a typed element). no
/// floating-point library calls — coordinates are integer truncations, so the
/// embedded link needs nothing beyond the core runtime.
public enum ChartSpecIsland: Island {
	public static let name = "chart"

	/// the engine re-renders this region at the measured container width.
	public static var resizes: Bool { true }

	public static func body(_ spec: ChartSpec, width: Int?) -> ViewNode {
		let canvasWidth = max(160, min(width ?? 320, 4096))
		let canvasHeight = 120
		let bottom = 8
		let plotHeight = canvasHeight - bottom - 8
		let count = spec.values.count
		let maxValue = spec.values.max() ?? 0
		var svg = "<svg viewBox=\"0 0 \(canvasWidth) \(canvasHeight)\" width=\"100%\" height=\"\(canvasHeight)\" role=\"img\">"
		if count > 0, maxValue > 0 {
			let slot = Double(canvasWidth) / Double(count)
			let barWidth = max(2, Int(slot * 0.72))
			for (index, value) in spec.values.enumerated() {
				let ratio = max(0, min(1, value / maxValue))
				let height = Int(Double(plotHeight) * ratio)
				let x = Int(Double(index) * slot) + max(0, (Int(slot) - barWidth) / 2)
				let y = canvasHeight - bottom - height
				svg += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(barWidth)\" height=\"\(height)\" fill=\"currentColor\"/>"
			}
		}
		svg += "</svg>"
		return Element(
			.figure,
			[
				.class(ClassName("island-chart")),
				.data(name: "chart-width", value: "\(canvasWidth)"),
			]
		) {
			Raw(UnsafeMarkup.trusted(svg)).viewNode
			if !spec.title.isEmpty {
				Element(.figcaption) {
					Text(spec.title)
				}.viewNode
			}
		}.viewNode
	}

	/// the string door, for a caller that already holds markup: the host's
	/// fallback and the region contract are byte-identical to `body`'s output.
	public static func render(_ spec: ChartSpec, width: Int?) -> String {
		body(spec, width: width).markup.html
	}
}
