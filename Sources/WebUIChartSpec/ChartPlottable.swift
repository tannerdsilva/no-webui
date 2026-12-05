// MARK: - the chart data grammar
//
// a chart's data space is three statically disjoint kinds of datum: a
// quantitative number, a utc epoch timestamp, and a category label. keeping
// them as cases of one enum (rather than a `Double` that sometimes means
// seconds since 1970 and sometimes seconds since 2001) is what makes a
// `UInt64` count and a timestamp unassignable to each other: a value either
// carries its unit or it does not compile.
//
// `ChartPlottable` is the projection port: any numeric type, `String`, a
// `ChartEpoch`, or a consumer's own `RawRepresentable`-String domain enum
// (``Quarter``, ``Region``, …) plots through one generic factory,
// ``PlottableValue/value(_:_:)``, with zero `.rawValue` boilerplate at the
// call site.
//
// this target is foundation-free and logging-free by construction: it imports
// nothing, so a chart model can compile into an embedded wasm island and a
// host renderer alike.

// MARK: - Plottable

/// the scale family a datum implies when no explicit scale is configured.
public enum ChartScaleKind: Sendable, Hashable {
	/// a continuous quantitative axis (counts, ratios, money).
	case linear
	/// a continuous utc-epoch-seconds axis.
	case timestamp
	/// a discrete band axis (one band per distinct label).
	case categorical
}

/// one plotted coordinate on one chart dimension.
///
/// the cases are deliberately not interchangeable: `.number` is a
/// quantitative magnitude, `.timestamp` is utc epoch seconds (the house
/// convention, distinct from a count), and `.category` is a discrete label.
/// the axis a mark lands on reads ``scaleKind`` unless ``ChartSpec``'s
/// configuration pins something else.
public enum Plottable: Sendable, Hashable {
	/// a quantitative magnitude.
	case number(Double)
	/// utc epoch seconds (seconds since 1970-01-01T00:00:00Z).
	case timestamp(UInt64)
	/// a discrete category label.
	case category(String)

	/// the scale this datum implies.
	public var scaleKind: ChartScaleKind {
		switch self {
		case .number: return .linear
		case .timestamp: return .timestamp
		case .category: return .categorical
		}
	}

	/// the datum projected into the continuous numeric space a scale maps, or
	/// `nil` for a category (bands are ordered by first appearance instead).
	public var numericValue: Double? {
		switch self {
		case .number(let value): return value
		case .timestamp(let seconds): return Double(seconds)
		case .category: return nil
		}
	}

}

// MARK: - ChartEpoch

/// a utc epoch timestamp in whole seconds, as a type distinct from every other
/// `UInt64` in the chart pipeline.
///
/// the wrapper exists so a chart author cannot pass a count where a date was
/// meant (or the reverse): ``Plottable/timestamp(_:)`` is reachable only
/// through this type, ``PlottableValue/epoch(_:_:)``, or an explicit
/// ``Plottable/timestamp(_:)`` spelling.
public struct ChartEpoch: Sendable, Hashable, Comparable {
	/// seconds since 1970-01-01T00:00:00Z.
	public let seconds: UInt64

	public init(_ seconds: UInt64) {
		self.seconds = seconds
	}

	public static func < (lhs: ChartEpoch, rhs: ChartEpoch) -> Bool {
		lhs.seconds < rhs.seconds
	}
}

// MARK: - ChartPlottable

/// a value that can be plotted on a chart axis.
///
/// conformances ship for every standard numeric type, `String`, and
/// ``ChartEpoch``; a consumer domain enum gets one for free by declaring
/// `RawRepresentable` with a `String` raw value:
///
/// ```swift
/// enum Quarter: String, ChartPlottable { case q1, q2, q3, q4 }
/// ```
public protocol ChartPlottable: Sendable {
	/// this value projected into the chart's data space.
	var plottable: Plottable { get }
}

extension Double: ChartPlottable {}
extension Float: ChartPlottable {}
extension Int: ChartPlottable {}
extension Int64: ChartPlottable {}
extension Int32: ChartPlottable {}
extension UInt: ChartPlottable {}
extension UInt64: ChartPlottable {}
extension UInt32: ChartPlottable {}
extension String: ChartPlottable {}

extension ChartPlottable where Self: BinaryFloatingPoint {
	public var plottable: Plottable { .number(Double(self)) }
}

extension ChartPlottable where Self: BinaryInteger {
	public var plottable: Plottable { .number(Double(self)) }
}

extension ChartPlottable where Self: RawRepresentable, RawValue == String {
	public var plottable: Plottable { .category(rawValue) }
}

extension String {
	/// a string plots as a category.
	public var plottable: Plottable { .category(self) }
}

extension ChartEpoch: ChartPlottable {
	/// an epoch plots as a timestamp, never as a count.
	public var plottable: Plottable { .timestamp(seconds) }
}

// MARK: - PlottableValue

/// a labelled datum — the argument every mark position takes.
///
/// the label names the axis (``PlottableValue`` for `x` and `y` on the same
/// mark carry different labels: `"month"` and `"sales"`), and is what a tick,
/// a tooltip, or a legend reads for a human-facing name.
public struct PlottableValue: Sendable, Hashable {
	/// the axis this value belongs to, in human terms.
	public let label: String
	/// the datum itself.
	public let value: Plottable

	public init(label: String, value: Plottable) {
		self.label = label
		self.value = value
	}

	/// project any ``ChartPlottable`` into a labelled datum.
	public static func value<P: ChartPlottable>(_ label: String, _ value: P) -> PlottableValue {
		PlottableValue(label: label, value: value.plottable)
	}

	/// a utc epoch-seconds datum. the factory exists so a timestamp never
	/// travels through the numeric generic by accident.
	public static func epoch(_ label: String, _ seconds: UInt64) -> PlottableValue {
		PlottableValue(label: label, value: .timestamp(seconds))
	}

	/// a utc epoch-seconds datum from an explicit ``ChartEpoch``.
	public static func epoch(_ label: String, _ epoch: ChartEpoch) -> PlottableValue {
		PlottableValue(label: label, value: .timestamp(epoch.seconds))
	}
}
