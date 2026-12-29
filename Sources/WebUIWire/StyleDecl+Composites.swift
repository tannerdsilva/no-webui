// MARK: - Composite value types

#if !hasFeature(Embedded)
/// how a repeated grid track tiles: the two `repeat()` keywords.
public enum GridRepeat: String, Sendable, Hashable {
	/// `auto-fit` — collapse the empty tracks.
	case autoFit = "auto-fit"
	/// `auto-fill` — keep the empty tracks as they are.
	case autoFill = "auto-fill"
}

extension GridRepeat: CSSWritable {
	/// append the keyword's css text.
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

/// one `grid-template-columns` track.
public enum GridTrack: Sendable, Hashable {
	case auto
	case minContent, maxContent
	case px(Int)
	case percent(Double)
	case fr(Double)
	/// a root-relative track: `.rem(7.5)` -> `7.5rem`.
	case rem(Double)
	/// a font-relative track: `.em(2)` -> `2em`.
	case em(Double)
	/// any typed length: `.length(.px(4))` -> `4px`, so the clamp form
	/// `.length(.custom("min(320px, 100%)"))` is a track too.
	case length(CSSLength)
	indirect case minmax(GridTrack, GridTrack)
	indirect case repeatCount(Int, GridTrack)
	/// `repeat(auto-fit|auto-fill, <track>)` — the responsive tile.
	indirect case repeated(GridRepeat, GridTrack)

	/// `writeCSS` is the only emitter; `cssText` decodes its bytes.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension GridTrack: CSSWritable {
	/// append the track's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
			case .auto:
				writeStatic("auto", into: &buffer)
			case .minContent:
				writeStatic("min-content", into: &buffer)
			case .maxContent:
				writeStatic("max-content", into: &buffer)
			case .px(let value):
				writeCSSInt(value, into: &buffer)
				writeStatic("px", into: &buffer)
			case .percent(let value):
				writeCSSDouble(value, into: &buffer)
				buffer.append(UInt8(ascii: "%"))
			case .fr(let value):
				writeCSSDouble(value, into: &buffer)
				writeStatic("fr", into: &buffer)
			case .rem(let value):
				writeCSSDouble(value, into: &buffer)
				writeStatic("rem", into: &buffer)
			case .em(let value):
				writeCSSDouble(value, into: &buffer)
				writeStatic("em", into: &buffer)
			case .length(let length):
				length.writeCSS(into: &buffer)
			case .minmax(let start, let end):
				writeStatic("minmax(", into: &buffer)
				start.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ","))
				end.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .repeatCount(let count, let track):
				writeStatic("repeat(", into: &buffer)
				writeCSSInt(count, into: &buffer)
				buffer.append(UInt8(ascii: ","))
				track.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .repeated(let repeatMode, let track):
				writeStatic("repeat(", into: &buffer)
				repeatMode.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ","))
				track.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ")"))
		}
	}
}

/// a `grid-template-columns` value: space-separated tracks.
public struct GridTemplate: Sendable, Hashable {
	public let tracks: [GridTrack]

	public init(_ tracks: [GridTrack]) {
		self.tracks = tracks
	}

	/// the responsive tile the sheet's grid rules spell:
	/// `repeat(auto-fit|auto-fill, minmax(min(<minimum>px, 100%), <maximum>fr))`.
	///
	/// the `min(<minimum>px, 100%)` clamp is **always** emitted: a track can
	/// then never be wider than the column it fills, so a 320px minimum cannot
	/// overflow a 375px viewport. `fill` picks `auto-fill` (keep the empty
	/// tracks) over the default `auto-fit` (collapse them); `maximum` is the
	/// `fr` factor, printed through the one double formatter so `1` is `1fr`.
	public static func adaptive(minimum: Int, maximum: Double = 1, fill: Bool = false) -> GridTemplate {
		precondition(minimum > 0, "adaptive grid minimum must be positive")
		precondition(maximum.isFinite && maximum > 0, "adaptive grid maximum must be positive and finite")
		return GridTemplate([
			.repeated(
				fill ? .autoFill : .autoFit,
				.minmax(.length(.custom("min(\(minimum)px, 100%)")), .fr(maximum))
			)
		])
	}

	/// the css text for the template, built from one byte pass.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension GridTemplate: CSSWritable {
	/// append the tracks joined by one space.
	public func writeCSS(into buffer: inout [UInt8]) {
		var first = true
		for track in tracks {
			if !first { buffer.append(UInt8(ascii: " ")) }
			track.writeCSS(into: &buffer)
			first = false
		}
	}
}

#endif

/// one `flex` shorthand: grow, shrink and basis, in css's argument order.
public struct FlexShorthand: Sendable, Hashable {
	/// the grow factor.
	public let grow: UInt16
	/// the shrink factor.
	public let shrink: UInt16
	/// the basis length.
	public let basis: CSSLength

	/// one shorthand from its three parts; css's initial values are the defaults.
	public init(grow: UInt16 = 0, shrink: UInt16 = 1, basis: CSSLength = .auto) {
		self.grow = grow
		self.shrink = shrink
		self.basis = basis
	}

	/// the css text: `<grow> <shrink> <basis>`.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// `1 1 0%` — grow into the remaining space, shrink below content size, no basis.
	public static let fill = FlexShorthand(grow: 1, shrink: 1, basis: .percent(0))
}

extension FlexShorthand: CSSWritable {
	/// append `<grow> <shrink> <basis>`.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeCSSInt(Int(grow), into: &buffer)
		buffer.append(UInt8(ascii: " "))
		writeCSSInt(Int(shrink), into: &buffer)
		buffer.append(UInt8(ascii: " "))
		basis.writeCSS(into: &buffer)
	}
}

/// one `border` width: a sheet step or an explicit pixel count.
public enum BorderWidth: Sendable, Hashable {
	/// `var(--border-width)` — the sheet's hairline.
	case hairline
	/// `var(--border-width-2)` — the sheet's second step.
	case thick
	/// an explicit `Int` pixel width.
	case px(Int)

	/// the css text for the width.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension BorderWidth: CSSWritable {
	/// append the width's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .hairline:
			writeStatic("var(--border-width)", into: &buffer)
		case .thick:
			writeStatic("var(--border-width-2)", into: &buffer)
		case .px(let value):
			writeCSSInt(value, into: &buffer)
			writeStatic("px", into: &buffer)
		}
	}
}

/// one css `transform` function, as the value type the transform property takes.
public enum TransformValue: Sendable, Hashable {
	/// `none`.
	case none
	/// `translate(<x>, <y>)`.
	case translate(CSSLength, CSSLength)
	/// `translateX(<x>)`.
	case translateX(CSSLength)
	/// `translateY(<y>)`.
	case translateY(CSSLength)
	/// `scale(<factor>)`.
	case scale(Double)
	/// `rotate(<degrees>deg)`.
	case rotate(Double)

	/// the css text for the transform.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension TransformValue: CSSWritable {
	/// append the transform's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .none:
			writeStatic("none", into: &buffer)
		case .translate(let x, let y):
			writeStatic("translate(", into: &buffer)
			x.writeCSS(into: &buffer)
			writeStatic(", ", into: &buffer)
			y.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .translateX(let x):
			writeStatic("translateX(", into: &buffer)
			x.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .translateY(let y):
			writeStatic("translateY(", into: &buffer)
			y.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .scale(let factor):
			writeStatic("scale(", into: &buffer)
			writeCSSDouble(factor, into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .rotate(let degrees):
			writeStatic("rotate(", into: &buffer)
			writeCSSDouble(degrees, into: &buffer)
			writeStatic("deg)", into: &buffer)
		}
	}
}

/// one css `clip-path` value.
public enum ClipPathValue: Sendable, Hashable {
	/// `circle(<radius>)`.
	case circle(CSSLength)
	/// `ellipse(<radiusX> <radiusY>)`.
	case ellipse(CSSLength, CSSLength)
	/// `inset(0 round var(--radius-…))` — a rounded rectangle at a sheet step.
	case inset(round: RadiusToken)

	/// the css text for the shape.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension ClipPathValue: CSSWritable {
	/// append the shape's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .circle(let radius):
			writeStatic("circle(", into: &buffer)
			radius.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .ellipse(let radiusX, let radiusY):
			writeStatic("ellipse(", into: &buffer)
			radiusX.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: " "))
			radiusY.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .inset(let token):
			writeStatic("inset(0 round ", into: &buffer)
			token.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		}
	}
}

/// the css `outline` values the framework emits.
public enum OutlineValue: Sendable, Hashable {
	/// `none`.
	case none
	/// `<width> solid var(--color-…);`.
	case solid(BorderWidth, ColorToken)
#if !hasFeature(Embedded)
	/// `<width> dashed <colour>;` — the dashed focus ring, in a typed colour.
	///
	/// indirect, so `OutlineValue` stays inside the 24-byte `StyleDecl` budget
	/// its non-indirect ``StyleDecl/outlineValue(_:)`` payload rides in.
	indirect case dashed(BorderWidth, CSSColor)
#endif

	/// the css text for the outline.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(48)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension OutlineValue: CSSWritable {
	/// append the outline's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .none:
			writeStatic("none", into: &buffer)
		case .solid(let width, let color):
			width.writeCSS(into: &buffer)
			writeStatic(" solid ", into: &buffer)
			color.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
		case .dashed(let width, let color):
			width.writeCSS(into: &buffer)
			writeStatic(" dashed ", into: &buffer)
			color.writeCSS(into: &buffer)
#endif
		}
	}
}
