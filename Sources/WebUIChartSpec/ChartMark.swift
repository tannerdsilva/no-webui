// MARK: - the mark vocabulary
//
// one mark is one plotted visual element: a discriminated geometry payload
// plus universal visual metadata. the payload is a closed nine-case enum, not
// a struct of twenty-eight optionals — `.sector` cannot carry an
// `interpolation`, `.rule` cannot carry a `gradient`, and a chart author
// learns the legal options from the factory's signature rather than from a
// renderer's silence.
//
// the marks are constructed through static factories on ``ChartMark``
// (`.bar(...)`, `.line(...)`, …, the same dot-shorthand idiom the design
// system's `ElementAttribute` uses) and there is no chart result builder:
// multi-mark compositions are plain `[ChartMark]` arrays, so an array
// literal, a `map`, and a `for` loop all compose without a builder's
// grammar.

// MARK: - MarkExtent

/// one axis's extent for a cartesian mark: a single position, or a closed
/// range between two positions (a floating bar, a heatmap cell, an error
/// band).
public enum MarkExtent: Sendable, Hashable {
	/// a single position on the axis.
	case value(PlottableValue)
	/// a closed interval on the axis.
	case range(start: PlottableValue, end: PlottableValue)
}

// MARK: - BarMarkSpec

/// whether a bar grows vertically or horizontally.
public enum BarOrientation: Sendable, Hashable {
	/// the bar's magnitude is on `y`; its band is on `x`.
	case vertical
	/// the bar's magnitude is on `x`; its band is on `y`.
	case horizontal
}

/// a bar's geometry: one band extent and one magnitude extent.
///
/// the magnitude extent is a ``MarkExtent`` because a bar is either pinned to
/// the scale's baseline (`.value`) or floating between two bounds (`.range`);
/// the band extent is one too, so a horizontal floating bar
/// (`xStart … xEnd` on a band `y`) needs no second shape.
public struct BarMarkSpec: Sendable, Hashable {
	public var orientation: BarOrientation
	/// the horizontal extent: the band when vertical, the magnitude when horizontal.
	public var x: MarkExtent
	/// the vertical extent: the magnitude when vertical, the band when horizontal.
	public var y: MarkExtent
	/// the bar's thickness within its band (width when vertical, height when horizontal).
	public var width: MarkDimension
	public var stacking: MarkStackingMethod
	public var cornerRadius: Double
}

// MARK: - LineMarkSpec

/// a connected series line, with an optional inline symbol per point.
public struct LineMarkSpec: Sendable, Hashable {
	public var x: PlottableValue
	public var y: PlottableValue
	public var interpolation: InterpolationMethod
	public var lineStyle: ChartLineStyle
	public var symbol: ChartSymbolShape
	public var symbolSize: Double
}

// MARK: - AreaMarkSpec

/// a filled band: baseline-pinned, stacked, or a range between two y bounds.
public struct AreaMarkSpec: Sendable, Hashable {
	public var x: PlottableValue
	/// the fill's vertical extent: `.value` for a baseline area, `.range` for a band.
	public var y: MarkExtent
	public var interpolation: InterpolationMethod
	public var stacking: MarkStackingMethod
	/// a two-or-more-stop fill gradient; `nil` is the flat ``MarkStyle/color``.
	public var gradient: ChartGradient?
	public var symbol: ChartSymbolShape
	public var symbolSize: Double
}

// MARK: - PointMarkSpec

/// a scatter or bubble point.
public struct PointMarkSpec: Sendable, Hashable {
	public var x: PlottableValue
	public var y: PlottableValue
	public var symbol: ChartSymbolShape
	/// the glyph's radius in viewbox units.
	public var size: Double
}

// MARK: - RectMarkSpec

/// a heatmap cell: a band × band category cell, a mixed cell, or a continuous
/// interval rectangle.
public struct RectMarkSpec: Sendable, Hashable {
	public var x: MarkExtent
	public var y: MarkExtent
	/// the cell's magnitude in `0…1`, when the fill encodes one; `nil` is a solid fill.
	public var intensity: Double?
	public var cornerRadius: Double
}

// MARK: - RuleMarkSpec

/// a rule's extent: a full-plot reference line, or a bounded segment (an error
/// bar / whisker).
public enum RuleLine: Sendable, Hashable {
	/// a horizontal line across the plot at `y`.
	case horizontal(y: PlottableValue)
	/// a horizontal segment at `y`, bounded on `x`.
	case horizontalSegment(y: PlottableValue, xStart: PlottableValue, xEnd: PlottableValue)
	/// a vertical line across the plot at `x`.
	case vertical(x: PlottableValue)
	/// a vertical segment at `x`, bounded on `y`.
	case verticalSegment(x: PlottableValue, yStart: PlottableValue, yEnd: PlottableValue)
}

/// a reference line or bounded segment, styled.
public struct RuleMarkSpec: Sendable, Hashable {
	public var line: RuleLine
	public var lineStyle: ChartLineStyle
}

// MARK: - SectorMarkSpec

/// a polar pie or donut sector.
public struct SectorMarkSpec: Sendable, Hashable {
	/// the sector's angular magnitude.
	public var angle: PlottableValue
	/// the sector's legend/label text.
	public var category: String
	/// a per-mark donut hole (`0…1`); `nil` inherits the chart's inner radius.
	public var innerRadiusRatio: Double?
	/// a per-mark gap between sectors, in degrees; `nil` inherits the chart's inset.
	public var angularInset: Double?
}

// MARK: - radar & radial

/// one spoke of a radar mark: its axis label and that axis's value.
///
/// a struct rather than the tuple array the first draft carried: a tuple is
/// neither `Hashable` nor `Equatable`, and the payload must be both.
public struct RadarAxisValue: Sendable, Hashable {
	public var label: String
	public var value: Double

	public init(label: String, value: Double) {
		self.label = label
		self.value = value
	}
}

/// a concentric radial gauge arc.
public struct RadialMarkSpec: Sendable, Hashable {
	/// the arc's magnitude.
	public var value: Double
	/// the arc's denominator.
	public var total: Double
}

// MARK: - ChartMarkPayload

/// the closed set of mark geometries.
///
/// nine cases, each carrying exactly the options its geometry defines —
/// exhaustively switched by the layout, the wire, and the emitter, so a tenth
/// case is a compile error at every consumer rather than a silent no-op.
public enum ChartMarkPayload: Sendable, Hashable {
	case bar(BarMarkSpec)
	case line(LineMarkSpec)
	case area(AreaMarkSpec)
	case point(PointMarkSpec)
	case rect(RectMarkSpec)
	case rule(RuleMarkSpec)
	case sector(SectorMarkSpec)
	/// a spider polygon's spoke values, in clockwise order from 12 o'clock.
	case radar([RadarAxisValue])
	case radial(RadialMarkSpec)
}

// MARK: - ChartMark

/// one plotted mark: its geometry payload plus its universal visual metadata.
///
/// construct with a static factory; the factory's parameters are the only
/// options that geometry has. universal metadata chains afterwards:
///
/// ```swift
/// ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 42))
///     .foregroundStyle(.c2)
///     .opacity(0.8)
/// ```
public struct ChartMark: Sendable, Hashable {
	public var payload: ChartMarkPayload
	public var style: MarkStyle

	public init(payload: ChartMarkPayload, style: MarkStyle = MarkStyle()) {
		self.payload = payload
		self.style = style
	}

	// MARK: bar

	/// a bar from the baseline, vertical by default.
	///
	/// the orientation is inferred: a categorical `y` with a numeric or
	/// timestamp `x` is a horizontal bar (the band runs down the y axis), and
	/// every other pairing is vertical.
	public static func bar(
		x: PlottableValue,
		y: PlottableValue,
		width: MarkDimension = .automatic,
		stacking: MarkStackingMethod = .stacked,
		cornerRadius: Double = 0
	) -> ChartMark {
		let horizontal = y.value.scaleKind == .categorical && x.value.scaleKind != .categorical
		return ChartMark(payload: .bar(BarMarkSpec(
			orientation: horizontal ? .horizontal : .vertical,
			x: .value(x),
			y: .value(y),
			width: width,
			stacking: stacking,
			cornerRadius: cornerRadius
		)))
	}

	/// a vertical floating bar between `yStart` and `yEnd` (waterfall step, iqr
	/// box, min–max span).
	public static func bar(
		x: PlottableValue,
		yStart: PlottableValue,
		yEnd: PlottableValue,
		width: MarkDimension = .automatic,
		cornerRadius: Double = 0
	) -> ChartMark {
		ChartMark(payload: .bar(BarMarkSpec(
			orientation: .vertical,
			x: .value(x),
			y: .range(start: yStart, end: yEnd),
			width: width,
			stacking: .unstacked,
			cornerRadius: cornerRadius
		)))
	}

	/// a horizontal floating bar between `xStart` and `xEnd` on a `y` band.
	public static func bar(
		xStart: PlottableValue,
		xEnd: PlottableValue,
		y: PlottableValue,
		height: MarkDimension = .automatic,
		cornerRadius: Double = 0
	) -> ChartMark {
		ChartMark(payload: .bar(BarMarkSpec(
			orientation: .horizontal,
			x: .range(start: xStart, end: xEnd),
			y: .value(y),
			width: height,
			stacking: .unstacked,
			cornerRadius: cornerRadius
		)))
	}

	// MARK: line

	/// a connected series line.
	public static func line(
		x: PlottableValue,
		y: PlottableValue,
		interpolation: InterpolationMethod = .linear,
		lineStyle: ChartLineStyle = .default,
		symbol: ChartSymbolShape = .none,
		symbolSize: Double = 3.5
	) -> ChartMark {
		ChartMark(payload: .line(LineMarkSpec(
			x: x,
			y: y,
			interpolation: interpolation,
			lineStyle: lineStyle,
			symbol: symbol,
			symbolSize: symbolSize
		)))
	}

	// MARK: area

	/// a baseline-filled, stacked, or normalized area.
	public static func area(
		x: PlottableValue,
		y: PlottableValue,
		interpolation: InterpolationMethod = .linear,
		stacking: MarkStackingMethod = .unstacked,
		gradient: ChartGradient? = nil,
		symbol: ChartSymbolShape = .none,
		symbolSize: Double = 3.5
	) -> ChartMark {
		ChartMark(payload: .area(AreaMarkSpec(
			x: x,
			y: .value(y),
			interpolation: interpolation,
			stacking: stacking,
			gradient: gradient,
			symbol: symbol,
			symbolSize: symbolSize
		)))
	}

	/// a ranged confidence / error band between `yStart` and `yEnd`.
	public static func area(
		x: PlottableValue,
		yStart: PlottableValue,
		yEnd: PlottableValue,
		interpolation: InterpolationMethod = .linear,
		gradient: ChartGradient? = nil
	) -> ChartMark {
		ChartMark(payload: .area(AreaMarkSpec(
			x: x,
			y: .range(start: yStart, end: yEnd),
			interpolation: interpolation,
			stacking: .unstacked,
			gradient: gradient,
			symbol: .none,
			symbolSize: 3.5
		)))
	}

	// MARK: point

	/// a scatter point, or a sized bubble when `size` is large.
	public static func point(
		x: PlottableValue,
		y: PlottableValue,
		symbol: ChartSymbolShape = .circle,
		size: Double = 3.5
	) -> ChartMark {
		ChartMark(payload: .point(PointMarkSpec(x: x, y: y, symbol: symbol, size: size)))
	}

	// MARK: rect

	/// a heatmap cell at one band × band position (or a band × value cell).
	public static func rect(
		x: PlottableValue,
		y: PlottableValue,
		intensity: Double? = nil,
		cornerRadius: Double = 0
	) -> ChartMark {
		ChartMark(payload: .rect(RectMarkSpec(
			x: .value(x),
			y: .value(y),
			intensity: intensity,
			cornerRadius: cornerRadius
		)))
	}

	/// a continuous 2d interval rectangle.
	public static func rect(
		xStart: PlottableValue,
		xEnd: PlottableValue,
		yStart: PlottableValue,
		yEnd: PlottableValue,
		intensity: Double? = nil,
		cornerRadius: Double = 0
	) -> ChartMark {
		ChartMark(payload: .rect(RectMarkSpec(
			x: .range(start: xStart, end: xEnd),
			y: .range(start: yStart, end: yEnd),
			intensity: intensity,
			cornerRadius: cornerRadius
		)))
	}

	// MARK: rule

	/// a horizontal reference line at `y`, or a bounded segment when both
	/// `xStart` and `xEnd` are given.
	public static func rule(
		y: PlottableValue,
		xStart: PlottableValue? = nil,
		xEnd: PlottableValue? = nil,
		lineStyle: ChartLineStyle = .default
	) -> ChartMark {
		let line: RuleLine
		if let xStart, let xEnd {
			line = .horizontalSegment(y: y, xStart: xStart, xEnd: xEnd)
		} else {
			line = .horizontal(y: y)
		}
		return ChartMark(payload: .rule(RuleMarkSpec(line: line, lineStyle: lineStyle)))
	}

	/// a vertical reference line at `x`, or a bounded segment when both
	/// `yStart` and `yEnd` are given.
	public static func rule(
		x: PlottableValue,
		yStart: PlottableValue? = nil,
		yEnd: PlottableValue? = nil,
		lineStyle: ChartLineStyle = .default
	) -> ChartMark {
		let line: RuleLine
		if let yStart, let yEnd {
			line = .verticalSegment(x: x, yStart: yStart, yEnd: yEnd)
		} else {
			line = .vertical(x: x)
		}
		return ChartMark(payload: .rule(RuleMarkSpec(line: line, lineStyle: lineStyle)))
	}

	// MARK: sector

	/// a polar pie or donut sector.
	public static func sector(
		angle: PlottableValue,
		category: String,
		innerRadiusRatio: Double? = nil,
		angularInset: Double? = nil
	) -> ChartMark {
		ChartMark(payload: .sector(SectorMarkSpec(
			angle: angle,
			category: category,
			innerRadiusRatio: innerRadiusRatio,
			angularInset: angularInset
		)))
	}

	// MARK: radar

	/// a spider polygon over labelled axes, one series.
	public static func radar(_ axes: [RadarAxisValue], series: String? = nil) -> ChartMark {
		var mark = ChartMark(payload: .radar(axes))
		mark.style.series = series
		return mark
	}

	/// the tuple convenience: `[("speed", 8), ("cost", 4)]` stores as
	/// ``RadarAxisValue`` so the payload stays `Hashable`.
	public static func radar(_ axes: [(label: String, value: Double)], series: String? = nil) -> ChartMark {
		radar(axes.map { RadarAxisValue(label: $0.label, value: $0.value) }, series: series)
	}

	// MARK: radial

	/// a concentric radial gauge arc.
	public static func radial(value: Double, of total: Double = 100, series: String? = nil) -> ChartMark {
		var mark = ChartMark(payload: .radial(RadialMarkSpec(value: value, total: total)))
		mark.style.series = series
		return mark
	}

	// MARK: universal metadata

	/// set the mark's fill/stroke color.
	public consuming func foregroundStyle(_ color: ChartColor) -> ChartMark {
		var copy = self
		copy.style.color = color
		return copy
	}

	/// assign the mark to a series — the grouping key a legend and the
	/// chart's foreground scale read.
	public consuming func foregroundStyle(by series: String) -> ChartMark {
		var copy = self
		copy.style.series = series
		return copy
	}

	/// set the mark's opacity (`0…1`).
	public consuming func opacity(_ value: Double) -> ChartMark {
		var copy = self
		copy.style.opacity = value
		return copy
	}

	/// attach an inline text label to the mark.
	public consuming func annotation(
		_ text: String,
		position: AnnotationPosition = .automatic
	) -> ChartMark {
		var copy = self
		copy.style.annotation = ChartAnnotation(text: text, position: position)
		return copy
	}

	/// set the mark's tooltip text explicitly (the hover tip otherwise derives
	/// from the mark's display value).
	public consuming func tooltip(_ text: String) -> ChartMark {
		var copy = self
		copy.style.tooltip = text
		return copy
	}
}
