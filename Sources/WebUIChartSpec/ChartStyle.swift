// MARK: - the chart style vocabulary
//
// everything a mark's *appearance* carries, typed. a color is a
// ``ChartColor`` — a palette slot or a semantic token from the design
// system's vocabulary — never a free-form css string, so a chart can neither
// name a custom property that does not exist nor smuggle markup into an svg
// attribute. the leaf that owns the token enums (``WebUISharedCore``) is the
// one dependency this file takes.

import WebUISharedCore

// MARK: - ChartColor

/// a mark or series color, addressed through the design system's vocabulary.
public enum ChartColor: Sendable, Hashable {
	/// the layout's automatic palette choice (series index → slot).
	case automatic
	/// one of the eight chart series slots (`--color-chart-1` … `--color-chart-8`).
	case slot(ChartColorSlot)
	/// a semantic design-system token (`--color-primary-500`, `--color-danger`, …).
	case token(ColorToken)

	public static let c1 = ChartColor.slot(.c1)
	public static let c2 = ChartColor.slot(.c2)
	public static let c3 = ChartColor.slot(.c3)
	public static let c4 = ChartColor.slot(.c4)
	public static let c5 = ChartColor.slot(.c5)
	public static let c6 = ChartColor.slot(.c6)
	public static let c7 = ChartColor.slot(.c7)
	public static let c8 = ChartColor.slot(.c8)

	public static let primary = ChartColor.token(.primary)
	public static let success = ChartColor.token(.success)
	public static let warning = ChartColor.token(.warning)
	public static let danger = ChartColor.token(.danger)
	public static let info = ChartColor.token(.info)
	public static let text = ChartColor.token(.text)
	public static let textMuted = ChartColor.token(.textMuted)
	public static let textFaint = ChartColor.token(.textFaint)
	public static let border = ChartColor.token(.border)

	/// the css `var(--…)` expression an svg `fill`/`stroke` carries.
	///
	/// `automatic` resolves against the caller-provided fallback slot, which is
	/// how a layout turns "no color given" into the next palette slot without
	/// threading a separate state.
	public func cssExpression(fallbackSlot: ChartColorSlot = .c1) -> String {
		switch self {
		case .automatic: return "var(\(fallbackSlot.cssVariable))"
		case .slot(let slot): return "var(\(slot.cssVariable))"
		case .token(let token): return "var(\(token.cssVariable))"
		}
	}
}

// MARK: - ChartLineStyle

/// a stroked line's width and dash pattern (viewbox units).
public struct ChartLineStyle: Sendable, Hashable {
	/// stroke width in viewbox units.
	public var width: Double
	/// dash lengths, alternating on/off; empty is a solid stroke.
	public var dash: [Double]

	public init(width: Double = 2, dash: [Double] = []) {
		self.width = width
		self.dash = dash
	}

	public static let `default` = ChartLineStyle()
}

// MARK: - mark geometry options

/// the glyph a point mark draws at each datum.
public enum ChartSymbolShape: Sendable, Hashable {
	case circle
	case square
	case triangle
	case diamond
	case cross
	case asterisk
	/// no glyph — a line or area that carries no inline points.
	case none
}

/// how a line or area joins consecutive points.
public enum InterpolationMethod: Sendable, Hashable {
	/// straight segments.
	case linear
	/// a smooth spline through every point (catmull-rom).
	case catmullRom
	/// a spline that never overshoots the data (monotone cubic).
	case monotone
	/// a cardinal spline with an explicit tension.
	case cardinal(Double)
	/// a step that leaves each point horizontally.
	case stepStart
	/// a step that arrives at each point horizontally.
	case stepEnd
}

/// how marks that share a band combine.
public enum MarkStackingMethod: Sendable, Hashable {
	/// stack magnitudes from the baseline.
	case stacked
	/// stack and rescale each band to 100%.
	case normalized
	/// stack centered on an internal baseline (streamgraph).
	case centered
	/// draw each mark from the baseline on its own.
	case unstacked
}

/// how wide a bar or tall a horizontal bar is within its band.
public enum MarkDimension: Sendable, Hashable {
	/// a proportion of the band (`0…1`).
	case ratio(Double)
	/// a fixed width in viewbox units.
	case fixed(Double)
	/// fit the band, less its gap.
	case automatic
}

// MARK: - annotation

/// where an annotation's text sits relative to the mark it names.
public enum AnnotationPosition: Sendable, Hashable {
	case automatic
	case top
	case bottom
	case leading
	case trailing
	/// centered on the mark itself.
	case overlay
}

/// one label attached to a mark, with the position it prefers.
public struct ChartAnnotation: Sendable, Hashable {
	public var text: String
	public var position: AnnotationPosition

	public init(text: String, position: AnnotationPosition = .automatic) {
		self.text = text
		self.position = position
	}
}

// MARK: - gradient

/// one stop of a fill gradient: a typed color and its opacity.
public struct ChartGradientStop: Sendable, Hashable {
	public var color: ChartColor
	/// `0…1`; `0` is fully transparent.
	public var opacity: Double

	public init(color: ChartColor, opacity: Double = 1) {
		self.color = color
		self.opacity = opacity
	}
}

/// a fill gradient for area and sector marks.
///
/// stops are typed colors, so a gradient definition can never carry a css
/// expression the design system does not own.
public struct ChartGradient: Sendable, Hashable {
	public var stops: [ChartGradientStop]

	public init(_ stops: [ChartGradientStop]) {
		self.stops = stops
	}

	/// a flat gradient over `colors`, every stop fully opaque.
	public init(colors: [ChartColor]) {
		self.stops = colors.map { ChartGradientStop(color: $0) }
	}

	/// a two-stop fade of one color: opaque at the top, transparent at the base.
	public static func fade(_ color: ChartColor = .automatic) -> ChartGradient {
		ChartGradient([
			ChartGradientStop(color: color, opacity: 1),
			ChartGradientStop(color: color, opacity: 0),
		])
	}
}

// MARK: - MarkStyle

/// the visual metadata every mark carries, independent of its geometry.
///
/// mark-specific options (an area's gradient, a line's interpolation, a bar's
/// corner radius) live on the factory that accepts them; this struct is the
/// universal half that chains onto any ``ChartMark``.
public struct MarkStyle: Sendable, Hashable {
	/// the mark's fill/stroke color.
	public var color: ChartColor
	/// the series this mark belongs to, when styled by series.
	public var series: String?
	/// `0…1`; `1` is fully opaque.
	public var opacity: Double
	/// an optional inline label.
	public var annotation: ChartAnnotation?
	/// explicit tooltip text; `nil` falls back to the mark's display value.
	public var tooltip: String?

	public init(
		color: ChartColor = .automatic,
		series: String? = nil,
		opacity: Double = 1,
		annotation: ChartAnnotation? = nil,
		tooltip: String? = nil
	) {
		self.color = color
		self.series = series
		self.opacity = opacity
		self.annotation = annotation
		self.tooltip = tooltip
	}
}
