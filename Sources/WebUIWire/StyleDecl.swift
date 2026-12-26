// one typed css declaration.
//
// the vocabulary is the property enum the wire leaf already carries
// (`CSSProperty`) and a factory per property the framework actually emits, so a
// declaration site names a value type instead of a css string. the values are the
// closed enums below: `display: flex` is `.display(.flex)`, and a spelling the
// enum does not carry does not compile. `raw` is the one audited door for a
// property or value the vocabulary has not learned yet.
//
// since B06 the type is a closed sum rather than a `(String, String)` pair: one
// case per property, each carrying the typed value and nothing else. a
// declaration stores no `String` — a token, a length, a space step, a number —
// and writes its own utf8 bytes through ``writeCSS(into:)``. the `property` and
// `value` strings are *projections* of that byte pass, kept because readers
// outside this file (and the `style` attribute door) still name them.

// MARK: - Value vocabularies

/// the css `display` values the framework emits.
public enum DisplayValue: String, Sendable, Hashable, CaseIterable {
	/// `block`.
	case block
	/// `flex`.
	case flex
	/// `grid`.
	case grid
	/// `inline`.
	case inline
	/// `inline-block`.
	case inlineBlock = "inline-block"
	/// `inline-flex`.
	case inlineFlex = "inline-flex"
	/// `none`.
	case none
	/// `-webkit-box` — the clamp box ``StyleDecl/lineClamp(_:)`` needs.
	case webkitBox = "-webkit-box"
}

/// the css `flex-direction` values.
public enum FlexDirectionValue: String, Sendable, Hashable, CaseIterable {
	case row
	case rowReverse = "row-reverse"
	case column
	case columnReverse = "column-reverse"
}

/// the css `flex-wrap` values.
public enum FlexWrapValue: String, Sendable, Hashable, CaseIterable {
	case nowrap
	case wrap
	case wrapReverse = "wrap-reverse"
}

/// the css `align-items` values.
public enum AlignItemsValue: String, Sendable, Hashable, CaseIterable {
	case stretch
	case flexStart = "flex-start"
	case flexEnd = "flex-end"
	case center
	case baseline
	case start
	case end
}

/// the css `align-self` values.
public enum AlignSelfValue: String, Sendable, Hashable, CaseIterable {
	case auto
	case stretch
	case flexStart = "flex-start"
	case flexEnd = "flex-end"
	case center
	case baseline
}

/// the css `justify-content` values.
public enum JustifyContentValue: String, Sendable, Hashable, CaseIterable {
	case flexStart = "flex-start"
	case flexEnd = "flex-end"
	case center
	case spaceBetween = "space-between"
	case spaceAround = "space-around"
	case spaceEvenly = "space-evenly"
}

/// the css `overflow` values.
public enum OverflowValue: String, Sendable, Hashable, CaseIterable {
	case visible
	case hidden
	case auto
	case scroll
	case clip
}

/// the css `text-align` values.
public enum TextAlignValue: String, Sendable, Hashable, CaseIterable {
	case left
	case center
	case right
	case justify
	case start
	case end
}

/// the css `position` values.
public enum PositionValue: String, Sendable, Hashable, CaseIterable {
	case relative
	case absolute
	case fixed
	case sticky
#if !hasFeature(Embedded)
	/// `static` — the initial value, spelled by a rule that resets a
	/// positioned element.
	///
	/// host-only: an island style catalog never resets `position`, and the
	/// raw-value entry would grow every island artifact that carries the
	/// vocabulary past its pinned byte ceiling (the B1 gate is 0 B delta).
	case `static`
#endif
}

/// the css `font-style` values.
public enum FontStyleValue: String, Sendable, Hashable, CaseIterable {
	case normal
	case italic
	case oblique
}

/// the css `user-select` values.
public enum UserSelectValue: String, Sendable, Hashable, CaseIterable {
	case auto
	case none
	case text
	case all
	case contain
}

/// the css `-webkit-box-orient` values a clamp box needs.
public enum BoxOrientValue: String, Sendable, Hashable, CaseIterable {
	case vertical
	case horizontal
}

/// the css `cursor` values the framework emits.
public enum CursorValue: String, Sendable, Hashable, CaseIterable {
	case auto
	case `default`
	case pointer
	case text
	case cell
	case crosshair
	case move
	case grab
	case grabbing
	case notAllowed = "not-allowed"
}

/// the css `touch-action` values.
public enum TouchActionValue: String, Sendable, Hashable, CaseIterable {
	case auto
	case none
	case manipulation
	case panX = "pan-x"
	case panY = "pan-y"
	case panLeft = "pan-left"
	case panRight = "pan-right"
	case panUp = "pan-up"
	case panDown = "pan-down"
	case pinchZoom = "pinch-zoom"
}

/// the css `white-space` values.
public enum WhiteSpaceValue: String, Sendable, Hashable, CaseIterable {
	case normal
	case nowrap
	case pre
	case preWrap = "pre-wrap"
	case preLine = "pre-line"
	case breakSpaces = "break-spaces"
}

#if !hasFeature(Embedded)
/// the css `text-transform` values.
public enum TextTransformValue: String, Sendable, Hashable, CaseIterable {
	case none
	case capitalize
	case uppercase
	case lowercase
}

/// the css `box-sizing` values.
public enum BoxSizingValue: String, Sendable, Hashable, CaseIterable {
	case contentBox = "content-box"
	case borderBox = "border-box"
}
#endif

// MARK: - the vocabularies' byte sinks
//
// a case's css text is its own raw value, written as bytes: no interpolation, no
// `String`, and the same bytes on every platform.

extension DisplayValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension FlexDirectionValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension FlexWrapValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension AlignItemsValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension AlignSelfValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension JustifyContentValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension OverflowValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension TextAlignValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension PositionValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension FontStyleValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension UserSelectValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension BoxOrientValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension CursorValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension TouchActionValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension WhiteSpaceValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

#if !hasFeature(Embedded)
extension TextTransformValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension BoxSizingValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}
#endif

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

#if !hasFeature(Embedded)

// MARK: - typography, text flow and effects vocabularies

/// the css `font-variant-numeric` values the framework emits.
public enum FontVariantNumericValue: String, Sendable, Hashable, CaseIterable {
	/// `normal`.
	case normal
	/// `tabular-nums` — fixed-width figures, so a counter does not jitter.
	case tabularNums = "tabular-nums"
	/// `lining-nums`.
	case liningNums = "lining-nums"
	/// `oldstyle-nums`.
	case oldstyleNums = "oldstyle-nums"
	/// `slashed-zero`.
	case slashedZero = "slashed-zero"
	/// `diagonal-fractions`.
	case diagonalFractions = "diagonal-fractions"
}

/// the css `word-break` values.
public enum WordBreakValue: String, Sendable, Hashable, CaseIterable {
	/// `normal`.
	case normal
	/// `break-all`.
	case breakAll = "break-all"
	/// `keep-all`.
	case keepAll = "keep-all"
	/// `break-word`.
	case breakWord = "break-word"
}

/// the css `overflow-wrap` values.
public enum OverflowWrapValue: String, Sendable, Hashable, CaseIterable {
	/// `normal`.
	case normal
	/// `break-word`.
	case breakWord = "break-word"
	/// `anywhere`.
	case anywhere
}

/// the css `text-overflow` values.
public enum TextOverflowValue: String, Sendable, Hashable, CaseIterable {
	/// `clip`.
	case clip
	/// `ellipsis`.
	case ellipsis
}

/// the css `text-decoration` values.
public enum TextDecorationValue: String, Sendable, Hashable, CaseIterable {
	/// `none`.
	case none
	/// `underline`.
	case underline
	/// `line-through`.
	case lineThrough = "line-through"
	/// `overline`.
	case overline
}

/// the css `object-fit` values.
public enum ObjectFitValue: String, Sendable, Hashable, CaseIterable {
	/// `contain`.
	case contain
	/// `cover`.
	case cover
	/// `fill`.
	case fill
	/// `none`.
	case none
	/// `scale-down`.
	case scaleDown = "scale-down"
}

/// the css `pointer-events` values.
public enum PointerEventsValue: String, Sendable, Hashable, CaseIterable {
	/// `auto`.
	case auto
	/// `none`.
	case none
}

/// the css `border-style` values a `border` shorthand names.
public enum BorderStyleValue: String, Sendable, Hashable, CaseIterable {
	/// `none`.
	case none
	/// `solid`.
	case solid
	/// `dashed`.
	case dashed
	/// `dotted`.
	case dotted
}

/// the css `place-items` values.
public enum PlaceItemsValue: String, Sendable, Hashable, CaseIterable {
	/// `normal`.
	case normal
	/// `stretch`.
	case stretch
	/// `center`.
	case center
	/// `start`.
	case start
	/// `end`.
	case end
}

/// the css `resize` values.
public enum ResizeValue: String, Sendable, Hashable, CaseIterable {
	/// `none`.
	case none
	/// `both`.
	case both
	/// `horizontal`.
	case horizontal
	/// `vertical`.
	case vertical
}

/// the css `border-collapse` values.
public enum BorderCollapseValue: String, Sendable, Hashable, CaseIterable {
	/// `collapse`.
	case collapse
	/// `separate`.
	case separate
}

/// the css easing keywords a `transition` may name.
public enum TransitionEasing: String, Sendable, Hashable, CaseIterable {
	/// `ease`.
	case ease
	/// `linear`.
	case linear
	/// `ease-in`.
	case easeIn = "ease-in"
	/// `ease-out`.
	case easeOut = "ease-out"
	/// `ease-in-out`.
	case easeInOut = "ease-in-out"
}

/// one css `filter` function, as the value the `filter` property takes.
public enum FilterValue: Sendable, Hashable {
	/// `blur(<length>)`.
	case blur(CSSLength)
	/// `brightness(<factor>)`.
	case brightness(Double)
	/// `saturate(<factor>)`.
	case saturate(Double)
	/// `contrast(<factor>)`.
	case contrast(Double)
	/// `grayscale(<factor>)`.
	case grayscale(Double)
	/// `opacity(<factor>)`.
	case opacity(Double)

	/// the css text for the filter function, built from one byte pass.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

/// one css `transition` entry: the property, its duration and its easing.
public struct Transition: Sendable, Hashable {
	/// the property the transition animates.
	public let property: CSSProperty
	/// the duration in milliseconds, emitted as `<durationMs>ms`.
	public let durationMs: Int
	/// the easing keyword.
	public let easing: TransitionEasing

	/// one transition entry; the easing defaults to `ease` and a negative
	/// duration clamps to `0` (a negative time is not a transition).
	public init(property: CSSProperty, durationMs: Int, easing: TransitionEasing = .ease) {
		self.property = property
		self.durationMs = Swift.max(durationMs, 0)
		self.easing = easing
	}

	/// the css text: `<property> <durationMs>ms <easing>`.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

/// one colour stop of a gradient: a colour and where it sits.
public struct CSSColorStop: Sendable, Hashable {
	/// the stop's colour.
	public let color: CSSColor
	/// where the colour sits, as a typed length; `nil` leaves the position to
	/// the gradient's own distribution (the first stop of the slot-08 radial
	/// gradient spells its colour alone).
	public let position: CSSLength?

	/// one stop from its colour and an optional position.
	public init(color: CSSColor, position: CSSLength? = nil) {
		self.color = color
		self.position = position
	}

	/// the css text: `<color>` or `<color> <position>`.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

/// one css `background-image` value.
public enum CSSImage: Sendable, Hashable {
	/// `none`.
	case none
	/// `linear-gradient(<angle>deg, <stop>, …)`.
	indirect case linear(angle: Double, stops: [CSSColorStop])
	/// `radial-gradient(<radiusX> <radiusY> at <centerX> <centerY>, <stop>, …)`.
	indirect case radial(
		radiusX: CSSLength,
		radiusY: CSSLength,
		centerX: CSSLength,
		centerY: CSSLength,
		stops: [CSSColorStop]
	)

	/// the css text for the image, built from one byte pass.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(64)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension FontVariantNumericValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension WordBreakValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension OverflowWrapValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension TextOverflowValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension TextDecorationValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension ObjectFitValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension PointerEventsValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension BorderStyleValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension PlaceItemsValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension ResizeValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension BorderCollapseValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension TransitionEasing: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension FilterValue: CSSWritable {
	/// append the filter function's css text.
	///
	/// every factor clamps to a finite non-negative value: `brightness(-1)` or
	/// `brightness(.nan)` is not a filter css can apply, so it becomes `0`.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
			case .blur(let radius):
				writeStatic("blur(", into: &buffer)
				radius.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .brightness(let factor):
				writeStatic("brightness(", into: &buffer)
				writeCSSDouble(clampedFilterFactor(factor), into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .saturate(let factor):
				writeStatic("saturate(", into: &buffer)
				writeCSSDouble(clampedFilterFactor(factor), into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .contrast(let factor):
				writeStatic("contrast(", into: &buffer)
				writeCSSDouble(clampedFilterFactor(factor), into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .grayscale(let factor):
				writeStatic("grayscale(", into: &buffer)
				writeCSSDouble(clampedFilterFactor(factor), into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .opacity(let factor):
				writeStatic("opacity(", into: &buffer)
				writeCSSDouble(clampedFilterFactor(factor), into: &buffer)
				buffer.append(UInt8(ascii: ")"))
		}
	}
}

/// a filter factor clamped to a finite non-negative number.
private func clampedFilterFactor(_ factor: Double) -> Double {
	guard factor.isFinite else { return 0 }
	return Swift.max(factor, 0)
}

extension Transition: CSSWritable {
	/// append `<property> <durationMs>ms <easing>`.
	public func writeCSS(into buffer: inout [UInt8]) {
		property.writeCSS(into: &buffer)
		buffer.append(UInt8(ascii: " "))
		writeCSSInt(durationMs, into: &buffer)
		writeStatic("ms ", into: &buffer)
		easing.writeCSS(into: &buffer)
	}
}

extension CSSColorStop: CSSWritable {
	/// append `<color>` or `<color> <position>`.
	public func writeCSS(into buffer: inout [UInt8]) {
		color.writeCSS(into: &buffer)
		if let position {
			buffer.append(UInt8(ascii: " "))
			position.writeCSS(into: &buffer)
		}
	}
}

extension CSSImage: CSSWritable {
	/// append the image's css text.
	///
	/// a gradient needs at least two stops to be a gradient; a shorter list is
	/// a programmer error rather than a css value that silently renders wrong.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
			case .none:
				writeStatic("none", into: &buffer)
			case .linear(let angle, let stops):
				precondition(stops.count >= 2, "linear-gradient needs at least two colour stops")
				writeStatic("linear-gradient(", into: &buffer)
				writeCSSDouble(angle, into: &buffer)
				writeStatic("deg", into: &buffer)
				for stop in stops {
					writeStatic(", ", into: &buffer)
					stop.writeCSS(into: &buffer)
				}
				buffer.append(UInt8(ascii: ")"))
			case .radial(let radiusX, let radiusY, let centerX, let centerY, let stops):
				precondition(stops.count >= 2, "radial-gradient needs at least two colour stops")
				writeStatic("radial-gradient(", into: &buffer)
				radiusX.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				radiusY.writeCSS(into: &buffer)
				writeStatic(" at ", into: &buffer)
				centerX.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				centerY.writeCSS(into: &buffer)
				for stop in stops {
					writeStatic(", ", into: &buffer)
					stop.writeCSS(into: &buffer)
				}
				buffer.append(UInt8(ascii: ")"))
		}
	}
}

// MARK: - StyleDecl

/// one css declaration, as a closed sum of typed cases.
///
/// one case per property the framework emits, each carrying the value type that
/// property takes — so `background` cannot be given a length and `opacity`
/// cannot be given a token. the case set is the vocabulary: a spelling it does
/// not carry does not compile, and ``custom(_:_:)`` is the one audited door for
/// text it has not learned.
///
/// the stride is the point (B06): the largest payload is a ``CSSLength``'s one
/// word, so a declaration is 17 bytes in a 24-byte stride and a declaration list
/// carries no `String`s at all. the cases that carry a composite value
/// (``flex(_:)``, ``transform(_:)``, ``clipPath(_:)``, ``translateLengths(x:y:)``,
/// ``shadowPixels(x:y:blur:color:)``) are `indirect`, so their payload is a
/// pointer like every other case's.
public enum StyleDecl: CSSWritable, Sendable, Hashable {
	// MARK: colour

	/// `background: var(--color-…);` — the shorthand.
	case backgroundToken(ColorToken)
	/// `background-color: var(--color-…);`
	case backgroundColorToken(ColorToken)
	/// `color: var(--color-…);`
	case colorToken(ColorToken)
	/// `accent-color: var(--color-…);`
	case accentColorToken(ColorToken)
#if !hasFeature(Embedded)
	/// `border-color: var(--color-…);`
	case borderColorToken(ColorToken)
	/// `background: <colour>;` — a typed colour value.
	indirect case backgroundValue(CSSColor)
	/// `background-color: <colour>;`
	indirect case backgroundColorValue(CSSColor)
	/// `color: <colour>;`
	indirect case colorValue(CSSColor)
	/// `border-color: <colour>;`
	indirect case borderColorValue(CSSColor)
#endif

	// MARK: typography

	/// `font-size: var(--font-size-…);`
	case fontSizeToken(FontSizeToken)
	/// `font-size: <length>;`
	case fontSizeLength(CSSLength)
	/// `font-weight: var(--font-weight-…);`
	case fontWeightToken(FontWeightToken)
	/// `font-weight: <n>;` — a numeric weight, `1...1000`.
	case fontWeightNumber(Int)
	/// `font-family: var(--font-…);`
	case fontFamilyToken(FontFamilyToken)
	/// `font-style: …;`
	case fontStyleValue(FontStyleValue)
	/// `text-align: …;`
	case textAlignValue(TextAlignValue)
#if !hasFeature(Embedded)
	/// `text-transform: …;`
	case textTransformValue(TextTransformValue)
	/// `letter-spacing: <length>;`
	case letterSpacingLength(CSSLength)
	/// `font-variant-numeric: …;`
	case fontVariantNumericValue(FontVariantNumericValue)
	/// `font-family: inherit;`
	case fontFamilyInherited
	/// `font: inherit;`
	case fontInherited
	/// `word-break: …;`
	case wordBreakValue(WordBreakValue)
	/// `overflow-wrap: …;`
	case overflowWrapValue(OverflowWrapValue)
	/// `text-overflow: …;`
	case textOverflowValue(TextOverflowValue)
	/// `text-decoration: …;`
	case textDecorationValue(TextDecorationValue)
	/// `object-fit: …;`
	case objectFitValue(ObjectFitValue)
	/// `pointer-events: …;`
	case pointerEventsValue(PointerEventsValue)
	/// `aspect-ratio: <ratio>;`
	case aspectRatioNumber(Double)
	/// `aspect-ratio: <width>/<height>;`
	indirect case aspectRatioFraction(width: Int, height: Int)
#endif

	// MARK: spacing

	/// `gap: var(--space-N);`
	case gapSpace(Space)
	/// `gap: <length>;`
	case gapLength(CSSLength)
	/// `padding: var(--space-N);`
	case paddingSpace(Space)
	/// `padding: <length>;`
	case paddingLength(CSSLength)
	/// `padding: <vertical> <horizontal>;`
	case paddingPair(vertical: Space, horizontal: Space)
	/// `padding: <vertical> <horizontal>;` — typed lengths, so `0 10px` is a
	/// declaration rather than a raw string.
	indirect case paddingPairLength(vertical: CSSLength, horizontal: CSSLength)
	/// `padding-<edge>: var(--space-N);`
	case paddingEdge(Edge, Space)
#if !hasFeature(Embedded)
	/// `padding-<edge>: <length>;`
	indirect case paddingEdgeLength(Edge, CSSLength)
#endif
	/// `margin: var(--space-N);`
	case marginSpace(Space)
	/// `margin: <length>;`
	case marginLength(CSSLength)
	/// `margin: <vertical> <horizontal>;` — typed lengths, so `0 auto` is a
	/// declaration rather than a raw string.
	indirect case marginPairLength(vertical: CSSLength, horizontal: CSSLength)
	/// `margin-<edge>: var(--space-N);`
	case marginEdge(Edge, Space)
#if !hasFeature(Embedded)
	/// `margin-<edge>: <length>;`
	indirect case marginEdgeLength(Edge, CSSLength)
#endif
	/// `margin-inline-start: var(--space-N);`
	case marginInlineStartSpace(Space)
	/// `margin-inline-end: var(--space-N);`
	case marginInlineEndSpace(Space)

	// MARK: box model

	/// `width: <length>;`
	case widthLength(CSSLength)
	/// `height: <length>;`
	case heightLength(CSSLength)
	/// `min-width: <length>;`
	case minWidthLength(CSSLength)
	/// `min-height: <length>;`
	case minHeightLength(CSSLength)
	/// `max-width: <length>;`
	case maxWidthLength(CSSLength)
	/// `max-height: <length>;`
	case maxHeightLength(CSSLength)
	/// `top: <length>;`
	case topLength(CSSLength)
	/// `right: <length>;`
	case rightLength(CSSLength)
	/// `bottom: <length>;`
	case bottomLength(CSSLength)
	/// `left: <length>;`
	case leftLength(CSSLength)
#if !hasFeature(Embedded)
	/// `box-sizing: …;`
	case boxSizingValue(BoxSizingValue)
#endif

	// MARK: layout

	/// `display: …;`
	case displayValue(DisplayValue)
#if !hasFeature(Embedded)
	/// `grid-template-columns: <tracks>;`
	indirect case gridTemplateColumnsTemplate(GridTemplate)
#endif
	/// `flex: <grow> <shrink> <basis>;`
	indirect case flexShorthand(FlexShorthand)
	/// `flex-shrink: <factor>;`
	case flexShrinkFactor(UInt16)
	/// `flex-direction: …;`
	case flexDirectionValue(FlexDirectionValue)
	/// `flex-wrap: …;`
	case flexWrapValue(FlexWrapValue)
	/// `align-items: …;`
	case alignItemsValue(AlignItemsValue)
	/// `align-self: …;`
	case alignSelfValue(AlignSelfValue)
	/// `justify-content: …;`
	case justifyContentValue(JustifyContentValue)
	/// `overflow: …;`
	case overflowValue(OverflowValue)
	/// `overflow-x: …;`
	case overflowXValue(OverflowValue)
	/// `overflow-y: …;`
	case overflowYValue(OverflowValue)
	/// `overflow: <x> <y>;`
	indirect case overflowPair(x: OverflowValue, y: OverflowValue)
	/// `place-items: …;`
	case placeItemsValue(PlaceItemsValue)
	/// `resize: …;`
	case resizeValue(ResizeValue)
	/// `border-collapse: …;`
	case borderCollapseValue(BorderCollapseValue)
	/// `position: …;`
	case positionValue(PositionValue)
	/// `z-index: <n>;`
	case zIndexNumber(Int)

	// MARK: borders, radii and elevation

	/// `border: <width> solid var(--color-…);`
	case borderLine(BorderWidth, ColorToken)
	/// `border-top: <width> solid var(--color-…);`
	case borderTopLine(BorderWidth, ColorToken)
	/// `border-bottom: <width> solid var(--color-…);`
	case borderBottomLine(BorderWidth, ColorToken)
	/// `border-inline-start: <width> solid var(--color-…);`
	case borderInlineStartLine(BorderWidth, ColorToken)
	/// `border: <width> <style> <colour>;`
	indirect case borderStyled(BorderWidth, BorderStyleValue, CSSColor)
	/// `border-<edge>: <width> <style> <colour>;`
	indirect case borderEdgeStyled(Edge, BorderWidth, BorderStyleValue, CSSColor)
	/// `border: none;`
	case borderNoneLine
	/// `outline-offset: <length>;`
	case outlineOffsetLength(CSSLength)
	/// `border-radius: var(--radius-…);`
	case cornerRadiusToken(RadiusToken)
	/// `border-radius: <length>;`
	case cornerRadiusLength(CSSLength)
	/// `box-shadow: var(--shadow-…);`
	case shadowToken(ShadowToken)
	/// `box-shadow: <x> <y> <blur> var(--color-…);`
	indirect case shadowPixels(x: Int, y: Int, blur: Int, color: ColorToken)
	/// `box-shadow: [inset ]<x>px <y>px <blur>px <spread>px <colour>;`
	indirect case shadowSpread(x: Int, y: Int, blur: Int, spread: Int, color: CSSColor, inset: Bool)
	/// `clip-path: …;`
	indirect case clipPathValue(ClipPathValue)

	// MARK: effects and geometry

	/// `transform: …;`
	indirect case transformValue(TransformValue)
	/// `translate: <x> <y>;` — the independent property.
	indirect case translateLengths(x: CSSLength, y: CSSLength)
	/// `scale: <factor>;`
	case scaleFactor(Double)
	/// `rotate: <degrees>deg;`
	case rotateDegrees(Double)
	/// `opacity: <value>;`
	case opacityNumber(Double)
	/// `filter: blur(<radius>);`
	case blurRadius(CSSLength)
	/// `filter: <filters>;` — comma-space separated filter functions.
	indirect case filterValues([FilterValue])
	/// `transition: <transitions>;` — comma-space separated entries.
	indirect case transitionValues([Transition])
	/// `background-image: <image>;`
	indirect case backgroundImageValue(CSSImage)

	// MARK: overflow control

	/// `-webkit-line-clamp: <n>;`
	case lineClampCount(Int)
	/// `-webkit-box-orient: …;`
	case boxOrientValue(BoxOrientValue)
	/// `user-select: …;`
	case userSelectValue(UserSelectValue)

	// MARK: interaction and text flow

	/// `cursor: …;`
	case cursorValue(CursorValue)
	/// `touch-action: …;`
	case touchActionValue(TouchActionValue)
	/// `outline: …;`
	case outlineValue(OutlineValue)
	/// `line-height: <factor>;`
	case lineHeightNumber(Double)
	/// `white-space: …;`
	case whiteSpaceValue(WhiteSpaceValue)

	// MARK: custom properties and the audited door

	/// one declaration from a property and a value the vocabulary does not name.
	case custom(CSSProperty, RawCSSValue)
	/// `--v-<8 base36>: <value>;` — one typed custom-property write.
	///
	/// the name is minted at run time by ``StyleVar``, so both halves are byte
	/// arrays rather than a `String` pair: the declaration still stores no
	/// `String`.
	case customProperty(name: [UInt8], value: [UInt8])
}

// MARK: - the factories
//
// the authoring door: one factory per property the framework emits, carrying the
// same signatures it carried before the sum type. each returns the case directly,
// so a declaration is one value with no intermediate `String`.

extension StyleDecl {
	// MARK: colour

	/// `background: var(--color-…);` — the shorthand, so a background image or
	/// gradient a raw rule already set is not silently reset to `none`.
	public static func background(_ color: ColorToken) -> StyleDecl {
		.backgroundToken(color)
	}

	/// `background-color: var(--color-…);`
	public static func backgroundColor(_ color: ColorToken) -> StyleDecl {
		.backgroundColorToken(color)
	}

	/// `color: var(--color-…);`
	public static func color(_ color: ColorToken) -> StyleDecl {
		.colorToken(color)
	}

	/// `accent-color: var(--color-…);` — the one declaration a browser tints a
	/// checked box, a range track and a caret from.
	public static func accentColor(_ color: ColorToken) -> StyleDecl {
		.accentColorToken(color)
	}

#if !hasFeature(Embedded)
	/// `border-color: var(--color-…);`
	public static func borderColor(_ color: ColorToken) -> StyleDecl {
		.borderColorToken(color)
	}

	/// `background: <colour>;` — a typed colour: a token, a hex, an `rgba()`,
	/// `transparent`, `inherit` or `current`.
	public static func background(_ color: CSSColor) -> StyleDecl {
		.backgroundValue(color)
	}

	/// `background-color: <colour>;` — a typed colour.
	public static func backgroundColor(_ color: CSSColor) -> StyleDecl {
		.backgroundColorValue(color)
	}

	/// `color: <colour>;` — a typed colour.
	public static func color(_ color: CSSColor) -> StyleDecl {
		.colorValue(color)
	}

	/// `border-color: <colour>;` — a typed colour.
	public static func borderColor(_ color: CSSColor) -> StyleDecl {
		.borderColorValue(color)
	}
#endif

	// MARK: typography

	/// `font-size: var(--font-size-…);`
	public static func fontSize(_ token: FontSizeToken) -> StyleDecl {
		.fontSizeToken(token)
	}

	/// `font-size: <length>;`
	public static func fontSize(_ length: CSSLength) -> StyleDecl {
		.fontSizeLength(length)
	}

	/// `font-weight: var(--font-weight-…);`
	public static func fontWeight(_ token: FontWeightToken) -> StyleDecl {
		.fontWeightToken(token)
	}

	/// `font-weight: <n>;` — the numeric door (`650`, a variable-font weight).
	///
	/// clamped to `1...1000` — the range css defines — the way ``opacity(_:)``
	/// clamps to `0...1`: a value outside it is a state css cannot show.
	public static func fontWeight(_ weight: Int) -> StyleDecl {
		.fontWeightNumber(Swift.min(Swift.max(weight, 1), 1000))
	}

	/// `font-family: var(--font-…);`
	public static func fontFamily(_ token: FontFamilyToken) -> StyleDecl {
		.fontFamilyToken(token)
	}

	/// `font-style: …;`
	public static func fontStyle(_ value: FontStyleValue) -> StyleDecl {
		.fontStyleValue(value)
	}

	/// `text-align: …;`
	public static func textAlign(_ value: TextAlignValue) -> StyleDecl {
		.textAlignValue(value)
	}

#if !hasFeature(Embedded)
	/// `text-transform: …;`
	public static func textTransform(_ value: TextTransformValue) -> StyleDecl {
		.textTransformValue(value)
	}

	/// `letter-spacing: <length>;`
	public static func letterSpacing(_ length: CSSLength) -> StyleDecl {
		.letterSpacingLength(length)
	}

	/// `font-variant-numeric: …;` — the `tabular-nums` door a counter needs so
	/// its digits do not jitter as they change.
	public static func fontVariantNumeric(_ value: FontVariantNumericValue) -> StyleDecl {
		.fontVariantNumericValue(value)
	}

	/// `font-family: inherit;` — the parent's family, whatever it is.
	public static func fontFamilyInherit() -> StyleDecl {
		.fontFamilyInherited
	}

	/// `font: inherit;` — the whole font shorthand, from the parent.
	public static func fontInherit() -> StyleDecl {
		.fontInherited
	}

	/// `word-break: …;`
	public static func wordBreak(_ value: WordBreakValue) -> StyleDecl {
		.wordBreakValue(value)
	}

	/// `overflow-wrap: …;`
	public static func overflowWrap(_ value: OverflowWrapValue) -> StyleDecl {
		.overflowWrapValue(value)
	}

	/// `text-overflow: …;`
	public static func textOverflow(_ value: TextOverflowValue) -> StyleDecl {
		.textOverflowValue(value)
	}

	/// `text-decoration: …;`
	public static func textDecoration(_ value: TextDecorationValue) -> StyleDecl {
		.textDecorationValue(value)
	}

	/// `object-fit: …;`
	public static func objectFit(_ value: ObjectFitValue) -> StyleDecl {
		.objectFitValue(value)
	}

	/// `pointer-events: …;`
	public static func pointerEvents(_ value: PointerEventsValue) -> StyleDecl {
		.pointerEventsValue(value)
	}

	/// `aspect-ratio: <ratio>;` — one number, e.g. `1.5`.
	///
	/// a ratio must be positive and finite: `0` or a negative ratio is not a
	/// size css can resolve, so it is a programmer error rather than a state.
	public static func aspectRatio(_ ratio: Double) -> StyleDecl {
		precondition(ratio.isFinite && ratio > 0, "aspectRatio must be positive and finite")
		return .aspectRatioNumber(ratio)
	}

	/// `aspect-ratio: <width>/<height>;` — the ratio the corpus spells `4/3`.
	public static func aspectRatio(width: Int, height: Int) -> StyleDecl {
		precondition(width > 0 && height > 0, "aspectRatio(width:height:) needs positive dimensions")
		return .aspectRatioFraction(width: width, height: height)
	}
#endif

	// MARK: spacing

	/// `gap: var(--space-N);` — the numeric step, including the off-scale ones.
	public static func gap(_ space: Space) -> StyleDecl {
		.gapSpace(space)
	}

	/// `gap: <length>;` — the door the step scale cannot name (`gap: 10px`).
	public static func gap(_ length: CSSLength) -> StyleDecl {
		.gapLength(length)
	}

	/// `padding: var(--space-N);` — the numeric step.
	public static func padding(_ space: Space) -> StyleDecl {
		.paddingSpace(space)
	}

	/// `padding: <vertical> <horizontal>;` — the numeric steps.
	public static func padding(vertical: Space, horizontal: Space) -> StyleDecl {
		.paddingPair(vertical: vertical, horizontal: horizontal)
	}

	/// `padding: <vertical> <horizontal>;` — typed lengths: `4px 10px`,
	/// `var(--space-2) 0`.
	public static func padding(vertical: CSSLength, horizontal: CSSLength) -> StyleDecl {
		.paddingPairLength(vertical: vertical, horizontal: horizontal)
	}

	/// `padding: <length>;`
	public static func padding(_ length: CSSLength) -> StyleDecl {
		.paddingLength(length)
	}

	/// `padding-<edge>: var(--space-N);` — the numeric step.
	public static func padding(_ edge: Edge, _ space: Space) -> StyleDecl {
		.paddingEdge(edge, space)
	}

#if !hasFeature(Embedded)
	/// `padding-<edge>: <length>;`
	public static func padding(_ edge: Edge, _ length: CSSLength) -> StyleDecl {
		.paddingEdgeLength(edge, length)
	}
#endif

	/// `margin: var(--space-N);` — the numeric step.
	public static func margin(_ space: Space) -> StyleDecl {
		.marginSpace(space)
	}

	/// `margin: <length>;`
	public static func margin(_ length: CSSLength) -> StyleDecl {
		.marginLength(length)
	}

	/// `margin: <vertical> <horizontal>;` — typed lengths, so the centred
	/// `.margin(vertical: .zero, horizontal: .auto)` is `margin: 0 auto;`.
	public static func margin(vertical: CSSLength, horizontal: CSSLength) -> StyleDecl {
		.marginPairLength(vertical: vertical, horizontal: horizontal)
	}

	/// `margin-<edge>: var(--space-N);` — the numeric step.
	public static func margin(_ edge: Edge, _ space: Space) -> StyleDecl {
		.marginEdge(edge, space)
	}

#if !hasFeature(Embedded)
	/// `margin-<edge>: <length>;`
	public static func margin(_ edge: Edge, _ length: CSSLength) -> StyleDecl {
		.marginEdgeLength(edge, length)
	}
#endif

	/// `margin-inline-start: var(--space-N);` — the numeric step.
	public static func marginInlineStart(_ space: Space) -> StyleDecl {
		.marginInlineStartSpace(space)
	}

	/// `margin-inline-end: var(--space-N);` — the numeric step.
	public static func marginInlineEnd(_ space: Space) -> StyleDecl {
		.marginInlineEndSpace(space)
	}

	// MARK: box model

	/// `width: <length>;`
	public static func width(_ length: CSSLength) -> StyleDecl {
		.widthLength(length)
	}

	/// `height: <length>;`
	public static func height(_ length: CSSLength) -> StyleDecl {
		.heightLength(length)
	}

	/// `min-width: <length>;`
	public static func minWidth(_ length: CSSLength) -> StyleDecl {
		.minWidthLength(length)
	}

	/// `min-height: <length>;`
	public static func minHeight(_ length: CSSLength) -> StyleDecl {
		.minHeightLength(length)
	}

	/// `max-width: <length>;`
	public static func maxWidth(_ length: CSSLength) -> StyleDecl {
		.maxWidthLength(length)
	}

	/// `max-height: <length>;`
	public static func maxHeight(_ length: CSSLength) -> StyleDecl {
		.maxHeightLength(length)
	}

	/// `top: <length>;`
	public static func top(_ length: CSSLength) -> StyleDecl {
		.topLength(length)
	}

	/// `right: <length>;`
	public static func right(_ length: CSSLength) -> StyleDecl {
		.rightLength(length)
	}

	/// `bottom: <length>;`
	public static func bottom(_ length: CSSLength) -> StyleDecl {
		.bottomLength(length)
	}

	/// `left: <length>;`
	public static func left(_ length: CSSLength) -> StyleDecl {
		.leftLength(length)
	}

#if !hasFeature(Embedded)
	/// `box-sizing: …;`
	public static func boxSizing(_ value: BoxSizingValue) -> StyleDecl {
		.boxSizingValue(value)
	}
#endif

	// MARK: layout

	/// `display: …;`
	public static func display(_ value: DisplayValue) -> StyleDecl {
		.displayValue(value)
	}

#if !hasFeature(Embedded)
	/// `grid-template-columns: <tracks>;`
	public static func gridTemplateColumns(_ template: GridTemplate) -> StyleDecl {
		.gridTemplateColumnsTemplate(template)
	}

	/// `grid-template-columns: <tracks>;` — the swiftui-grade spelling of
	/// ``gridTemplateColumns(_:)``; the two are one declaration.
	public static func gridColumns(_ template: GridTemplate) -> StyleDecl {
		.gridTemplateColumnsTemplate(template)
	}
#endif

	/// `flex: <grow> <shrink> <basis>;`
	public static func flex(_ shorthand: FlexShorthand) -> StyleDecl {
		.flexShorthand(shorthand)
	}

	/// `flex-shrink: <factor>;`
	public static func flexShrink(_ factor: UInt16) -> StyleDecl {
		.flexShrinkFactor(factor)
	}

	/// `flex-direction: …;`
	public static func flexDirection(_ value: FlexDirectionValue) -> StyleDecl {
		.flexDirectionValue(value)
	}

	/// `flex-wrap: …;`
	public static func flexWrap(_ value: FlexWrapValue) -> StyleDecl {
		.flexWrapValue(value)
	}

	/// `align-items: …;`
	public static func alignItems(_ value: AlignItemsValue) -> StyleDecl {
		.alignItemsValue(value)
	}

	/// `align-self: …;`
	public static func alignSelf(_ value: AlignSelfValue) -> StyleDecl {
		.alignSelfValue(value)
	}

	/// `justify-content: …;`
	public static func justifyContent(_ value: JustifyContentValue) -> StyleDecl {
		.justifyContentValue(value)
	}

	/// `overflow: …;`
	public static func overflow(_ value: OverflowValue) -> StyleDecl {
		.overflowValue(value)
	}

	/// `overflow-x: …;`
	public static func overflowX(_ value: OverflowValue) -> StyleDecl {
		.overflowXValue(value)
	}

	/// `overflow-y: …;`
	public static func overflowY(_ value: OverflowValue) -> StyleDecl {
		.overflowYValue(value)
	}

	/// `overflow: <x> <y>;` — the two-axis shorthand in one declaration.
	public static func overflow(x: OverflowValue, y: OverflowValue) -> StyleDecl {
		.overflowPair(x: x, y: y)
	}

	/// `place-items: …;`
	public static func placeItems(_ value: PlaceItemsValue) -> StyleDecl {
		.placeItemsValue(value)
	}

	/// `resize: …;`
	public static func resize(_ value: ResizeValue) -> StyleDecl {
		.resizeValue(value)
	}

	/// `border-collapse: …;`
	public static func borderCollapse(_ value: BorderCollapseValue) -> StyleDecl {
		.borderCollapseValue(value)
	}

	/// `position: …;`
	public static func position(_ value: PositionValue) -> StyleDecl {
		.positionValue(value)
	}

	/// `z-index: <n>;`
	public static func zIndex(_ value: Int) -> StyleDecl {
		.zIndexNumber(value)
	}

	// MARK: borders, radii and elevation

	/// `border: <width> solid var(--color-…);`
	public static func border(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		.borderLine(width, color)
	}

	/// `border-top: <width> solid var(--color-…);`
	public static func borderTop(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		.borderTopLine(width, color)
	}

	/// `border-bottom: <width> solid var(--color-…);`
	public static func borderBottom(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		.borderBottomLine(width, color)
	}

	/// `border-inline-start: <width> solid var(--color-…);` — the logical edge
	/// that follows the writing direction, for a sidebar or a quote rule.
	public static func borderInlineStart(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		.borderInlineStartLine(width, color)
	}

	/// `border: <width> <style> <colour>;` — the full shorthand: a width, one
	/// of the four border styles and a typed colour (`dashed`, `1px solid …`).
	public static func border(_ width: BorderWidth, _ style: BorderStyleValue, _ color: CSSColor) -> StyleDecl {
		.borderStyled(width, style, color)
	}

	/// `border-<edge>: <width> <style> <colour>;` — one physical side.
	public static func border(_ edge: Edge, _ width: BorderWidth, _ style: BorderStyleValue, _ color: CSSColor) -> StyleDecl {
		.borderEdgeStyled(edge, width, style, color)
	}

	/// `border: none;` — the shorthand that clears every side at once.
	public static func borderNone() -> StyleDecl {
		.borderNoneLine
	}

	/// `border-radius: var(--radius-…);`
	public static func cornerRadius(_ radius: RadiusToken) -> StyleDecl {
		.cornerRadiusToken(radius)
	}

	/// `border-radius: <length>;`
	public static func cornerRadius(_ length: CSSLength) -> StyleDecl {
		.cornerRadiusLength(length)
	}

	/// `box-shadow: var(--shadow-…);`
	public static func shadow(_ token: ShadowToken) -> StyleDecl {
		.shadowToken(token)
	}

	/// `box-shadow: <x> <y> <blur> var(--color-…);` — the sheet names no offset
	/// scale, so the three lengths are pixels and the colour is a token.
	public static func shadow(x: Int = 0, y: Int = 0, blur: Int = 4, color: ColorToken = .borderStrong) -> StyleDecl {
		.shadowPixels(x: x, y: y, blur: blur, color: color)
	}

	/// `box-shadow: [inset ]<x>px <y>px <blur>px <spread>px <colour>;` — the
	/// spread, inset and `CSSColor` doors the sheet's focus ring needs.
	///
	/// `spread` defaults to `0` and `color` (the `CSSColor` door) carries **no
	/// default**, so the three shorter doors (`shadow()`, `shadow(x:y:blur:color:)`,
	/// `shadow(_:)`) stay unambiguous: a call that names a `CSSColor` resolves
	/// here and nowhere else, and a call with neither `spread` nor a `CSSColor`
	/// resolves to the `ColorToken` overload.
	public static func shadow(
		x: Int = 0,
		y: Int = 0,
		blur: Int = 4,
		spread: Int = 0,
		color: CSSColor,
		inset: Bool = false
	) -> StyleDecl {
		.shadowSpread(x: x, y: y, blur: blur, spread: spread, color: color, inset: inset)
	}

	/// `clip-path: …;`
	public static func clipPath(_ value: ClipPathValue) -> StyleDecl {
		.clipPathValue(value)
	}

	// MARK: effects and geometry

	/// `transform: …;`
	public static func transform(_ value: TransformValue) -> StyleDecl {
		.transformValue(value)
	}

	/// `translate: <x> <y>;` — the independent property, so it composes with
	/// ``scale(_:)`` and ``rotate(_:)`` on the same element.
	public static func translate(x: CSSLength, y: CSSLength) -> StyleDecl {
		.translateLengths(x: x, y: y)
	}

	/// `scale: <factor>;`
	public static func scale(_ factor: Double) -> StyleDecl {
		.scaleFactor(factor)
	}

	/// `rotate: <degrees>deg;`
	public static func rotate(_ degrees: Double) -> StyleDecl {
		.rotateDegrees(degrees)
	}

	/// `opacity: <value>;` — clamped to `0...1`, because a value outside it is a
	/// state css cannot show.
	public static func opacity(_ value: Double) -> StyleDecl {
		.opacityNumber(Swift.min(Swift.max(value, 0), 1))
	}

	/// `filter: blur(<radius>);`
	public static func blur(_ radius: CSSLength) -> StyleDecl {
		.blurRadius(radius)
	}

	/// `filter: <filters>;` — the filter list, comma-space separated:
	/// `.filter([.brightness(1.06), .saturate(1.2)])` is
	/// `filter: brightness(1.06), saturate(1.2);`. an empty list is a
	/// programmer error — the declaration would carry no value at all.
	public static func filter(_ filters: [FilterValue]) -> StyleDecl {
		precondition(!filters.isEmpty, "filter needs at least one filter function")
		return .filterValues(filters)
	}

	/// `filter: <filter>;` — the one-filter convenience, so a single filter
	/// does not need the brackets: `.filter(.brightness(1.06))`.
	public static func filter(_ filter: FilterValue) -> StyleDecl {
		.filterValues([filter])
	}

	/// `transition: <transitions>;` — the transition list, comma-space
	/// separated. durations are milliseconds, so `150` emits `150ms`; an
	/// empty list is a programmer error.
	public static func transition(_ transitions: [Transition]) -> StyleDecl {
		precondition(!transitions.isEmpty, "transition needs at least one transition entry")
		return .transitionValues(transitions)
	}

	/// `background-image: <image>;` — a typed gradient or `none`.
	public static func backgroundImage(_ image: CSSImage) -> StyleDecl {
		.backgroundImageValue(image)
	}

	// MARK: overflow control

	/// `-webkit-line-clamp: <n>;` — the line count of the clamp box.
	public static func lineClamp(_ lines: Int) -> StyleDecl {
		.lineClampCount(lines)
	}

	/// `-webkit-box-orient: …;` — the clamp box's axis.
	public static func boxOrient(_ value: BoxOrientValue) -> StyleDecl {
		.boxOrientValue(value)
	}

	/// `user-select: …;`
	public static func userSelect(_ value: UserSelectValue) -> StyleDecl {
		.userSelectValue(value)
	}

	// MARK: interaction and text flow

	/// `cursor: …;`
	public static func cursor(_ value: CursorValue) -> StyleDecl {
		.cursorValue(value)
	}

	/// `touch-action: …;`
	public static func touchAction(_ value: TouchActionValue) -> StyleDecl {
		.touchActionValue(value)
	}

	/// `outline: …;`
	public static func outline(_ value: OutlineValue) -> StyleDecl {
		.outlineValue(value)
	}

	/// `outline-offset: <length>;` — the gap between a focus ring and the box.
	public static func outlineOffset(_ length: CSSLength) -> StyleDecl {
		.outlineOffsetLength(length)
	}

	/// `line-height: <factor>;`
	public static func lineHeight(_ value: Double) -> StyleDecl {
		.lineHeightNumber(value)
	}

	/// `white-space: …;`
	public static func whiteSpace(_ value: WhiteSpaceValue) -> StyleDecl {
		.whiteSpaceValue(value)
	}

	// MARK: custom properties

	/// `--v-<8 base36>: <value>;` — one typed custom-property write.
	///
	/// the name comes from the ``StyleVar``, so a value can only be written into
	/// the property its own type minted.
	public static func set<Value: StyleValue>(_ variable: StyleVar<Value>, _ value: Value) -> StyleDecl {
		var name: [UInt8] = []
		name.reserveCapacity(16)
		name.append(contentsOf: variable.cssName.utf8)
		return .customProperty(name: name, value: Array(value.cssText.utf8))
	}

	// MARK: the audited door

	/// the forbidden sequences a raw declaration value may not carry.
	///
	/// `{`, `}` and `;` would end the declaration or the rule; `/*` would open a
	/// comment that swallows the rest of the sheet; `</style` would close the
	/// document's style element from inside it.
	private static let forbiddenValueSequences = ["{", "}", ";", "/*", "</style"]

	/// the authored door: traps on an invalid property name, an empty value, or
	/// a value carrying `forbiddenValueSequences` (mirrors
	/// `ElementAttribute.custom`'s precondition).
	public static func raw(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = rawIfValid(property, value) else {
			preconditionFailure("StyleDecl.raw: invalid property name or unsafe value for \(property.rawValue)")
		}
		return declaration
	}

	/// one declaration from a property and a value the vocabulary does not name.
	///
	/// returns `nil` — never a sanitised value — when the property is not a css
	/// name or the value carries a sequence that ends a declaration or escapes the
	/// style element. a dropped declaration is visible to the caller; a rewritten
	/// one would be a silent lie about what the sheet ships.
	public static func rawIfValid(_ property: CSSProperty, _ value: String) -> StyleDecl? {
		guard isValidPropertyName(property.rawValue) else { return nil }
		guard !value.isEmpty else { return nil }
		let lowered = value.lowercased()
		for sequence in forbiddenValueSequences {
			if containsUTF8(value, sequence) || containsUTF8(lowered, sequence) { return nil }
		}
		return .custom(property, RawCSSValue.authored(value))
	}
}

// MARK: - emitting

extension StyleDecl {
	/// append `property:value;` — the canonical declaration bytes.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeProperty(into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeValue(into: &buffer)
		buffer.append(UInt8(ascii: ";"))
	}

	/// append the css property name.
	public func writeProperty(into buffer: inout [UInt8]) {
		switch self {
			case .backgroundToken:
				writeStatic("background", into: &buffer)
			case .backgroundColorToken:
				writeStatic("background-color", into: &buffer)
			case .colorToken:
				writeStatic("color", into: &buffer)
			case .accentColorToken:
				writeStatic("accent-color", into: &buffer)
#if !hasFeature(Embedded)
			case .borderColorToken, .borderColorValue:
				writeStatic("border-color", into: &buffer)
			case .backgroundValue:
				writeStatic("background", into: &buffer)
			case .backgroundColorValue:
				writeStatic("background-color", into: &buffer)
			case .colorValue:
				writeStatic("color", into: &buffer)
#endif
			case .fontSizeToken, .fontSizeLength:
				writeStatic("font-size", into: &buffer)
			case .fontWeightToken, .fontWeightNumber:
				writeStatic("font-weight", into: &buffer)
			case .fontFamilyToken:
				writeStatic("font-family", into: &buffer)
			case .fontStyleValue:
				writeStatic("font-style", into: &buffer)
			case .textAlignValue:
				writeStatic("text-align", into: &buffer)
#if !hasFeature(Embedded)
			case .textTransformValue:
				writeStatic("text-transform", into: &buffer)
			case .letterSpacingLength:
				writeStatic("letter-spacing", into: &buffer)
			case .fontVariantNumericValue:
				writeStatic("font-variant-numeric", into: &buffer)
			case .fontFamilyInherited:
				writeStatic("font-family", into: &buffer)
			case .fontInherited:
				writeStatic("font", into: &buffer)
			case .wordBreakValue:
				writeStatic("word-break", into: &buffer)
			case .overflowWrapValue:
				writeStatic("overflow-wrap", into: &buffer)
			case .textOverflowValue:
				writeStatic("text-overflow", into: &buffer)
			case .textDecorationValue:
				writeStatic("text-decoration", into: &buffer)
			case .objectFitValue:
				writeStatic("object-fit", into: &buffer)
			case .pointerEventsValue:
				writeStatic("pointer-events", into: &buffer)
			case .aspectRatioNumber, .aspectRatioFraction:
				writeStatic("aspect-ratio", into: &buffer)
#endif
			case .gapSpace, .gapLength:
				writeStatic("gap", into: &buffer)
			case .paddingSpace, .paddingLength, .paddingPair, .paddingPairLength:
				writeStatic("padding", into: &buffer)
			case .paddingEdge(let edge, _):
				writeStatic("padding-", into: &buffer)
				Self.writeEdge(edge, into: &buffer)
#if !hasFeature(Embedded)
			case .paddingEdgeLength(let edge, _):
				writeStatic("padding-", into: &buffer)
				Self.writeEdge(edge, into: &buffer)
#endif
			case .marginSpace, .marginLength, .marginPairLength:
				writeStatic("margin", into: &buffer)
			case .marginEdge(let edge, _):
				writeStatic("margin-", into: &buffer)
				Self.writeEdge(edge, into: &buffer)
#if !hasFeature(Embedded)
			case .marginEdgeLength(let edge, _):
				writeStatic("margin-", into: &buffer)
				Self.writeEdge(edge, into: &buffer)
#endif
			case .marginInlineStartSpace:
				writeStatic("margin-inline-start", into: &buffer)
			case .marginInlineEndSpace:
				writeStatic("margin-inline-end", into: &buffer)
			case .widthLength:
				writeStatic("width", into: &buffer)
			case .heightLength:
				writeStatic("height", into: &buffer)
			case .minWidthLength:
				writeStatic("min-width", into: &buffer)
			case .minHeightLength:
				writeStatic("min-height", into: &buffer)
			case .maxWidthLength:
				writeStatic("max-width", into: &buffer)
			case .maxHeightLength:
				writeStatic("max-height", into: &buffer)
			case .topLength:
				writeStatic("top", into: &buffer)
			case .rightLength:
				writeStatic("right", into: &buffer)
			case .bottomLength:
				writeStatic("bottom", into: &buffer)
			case .leftLength:
				writeStatic("left", into: &buffer)
#if !hasFeature(Embedded)
			case .boxSizingValue:
				writeStatic("box-sizing", into: &buffer)
#endif
			case .displayValue:
				writeStatic("display", into: &buffer)
#if !hasFeature(Embedded)
			case .gridTemplateColumnsTemplate:
				writeStatic("grid-template-columns", into: &buffer)
#endif
			case .flexShorthand:
				writeStatic("flex", into: &buffer)
			case .flexShrinkFactor:
				writeStatic("flex-shrink", into: &buffer)
			case .flexDirectionValue:
				writeStatic("flex-direction", into: &buffer)
			case .flexWrapValue:
				writeStatic("flex-wrap", into: &buffer)
			case .alignItemsValue:
				writeStatic("align-items", into: &buffer)
			case .alignSelfValue:
				writeStatic("align-self", into: &buffer)
			case .justifyContentValue:
				writeStatic("justify-content", into: &buffer)
			case .overflowValue:
				writeStatic("overflow", into: &buffer)
			case .overflowXValue:
				writeStatic("overflow-x", into: &buffer)
			case .overflowYValue:
				writeStatic("overflow-y", into: &buffer)
			case .overflowPair:
				writeStatic("overflow", into: &buffer)
			case .placeItemsValue:
				writeStatic("place-items", into: &buffer)
			case .resizeValue:
				writeStatic("resize", into: &buffer)
			case .borderCollapseValue:
				writeStatic("border-collapse", into: &buffer)
			case .positionValue:
				writeStatic("position", into: &buffer)
			case .zIndexNumber:
				writeStatic("z-index", into: &buffer)
			case .borderLine:
				writeStatic("border", into: &buffer)
			case .borderTopLine:
				writeStatic("border-top", into: &buffer)
			case .borderBottomLine:
				writeStatic("border-bottom", into: &buffer)
			case .borderInlineStartLine:
				writeStatic("border-inline-start", into: &buffer)
			case .borderStyled, .borderNoneLine:
				writeStatic("border", into: &buffer)
			case .borderEdgeStyled(let edge, _, _, _):
				writeStatic("border-", into: &buffer)
				Self.writeEdge(edge, into: &buffer)
			case .outlineOffsetLength:
				writeStatic("outline-offset", into: &buffer)
			case .cornerRadiusToken, .cornerRadiusLength:
				writeStatic("border-radius", into: &buffer)
			case .shadowToken, .shadowPixels, .shadowSpread:
				writeStatic("box-shadow", into: &buffer)
			case .clipPathValue:
				writeStatic("clip-path", into: &buffer)
			case .transformValue:
				writeStatic("transform", into: &buffer)
			case .translateLengths:
				writeStatic("translate", into: &buffer)
			case .scaleFactor:
				writeStatic("scale", into: &buffer)
			case .rotateDegrees:
				writeStatic("rotate", into: &buffer)
			case .opacityNumber:
				writeStatic("opacity", into: &buffer)
			case .blurRadius:
				writeStatic("filter", into: &buffer)
			case .filterValues:
				writeStatic("filter", into: &buffer)
			case .transitionValues:
				writeStatic("transition", into: &buffer)
			case .backgroundImageValue:
				writeStatic("background-image", into: &buffer)
			case .lineClampCount:
				writeStatic("-webkit-line-clamp", into: &buffer)
			case .boxOrientValue:
				writeStatic("-webkit-box-orient", into: &buffer)
			case .userSelectValue:
				writeStatic("user-select", into: &buffer)
			case .cursorValue:
				writeStatic("cursor", into: &buffer)
			case .touchActionValue:
				writeStatic("touch-action", into: &buffer)
			case .outlineValue:
				writeStatic("outline", into: &buffer)
			case .lineHeightNumber:
				writeStatic("line-height", into: &buffer)
			case .whiteSpaceValue:
				writeStatic("white-space", into: &buffer)
			case .custom(let name, _):
				name.writeCSS(into: &buffer)
			case .customProperty(let name, _):
				buffer.append(contentsOf: name)
		}
	}

	/// append the css value.
	public func writeValue(into buffer: inout [UInt8]) {
		switch self {
			case .backgroundToken(let color),
				.backgroundColorToken(let color),
				.colorToken(let color),
				.accentColorToken(let color):
				color.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
			case .borderColorToken(let color):
				color.writeCSS(into: &buffer)
			case .backgroundValue(let color),
				.backgroundColorValue(let color),
				.colorValue(let color),
				.borderColorValue(let color):
				color.writeCSS(into: &buffer)
#endif
			case .fontSizeToken(let token):
				token.writeCSS(into: &buffer)
			case .fontSizeLength(let length):
				length.writeCSS(into: &buffer)
			case .fontWeightToken(let token):
				token.writeCSS(into: &buffer)
			case .fontWeightNumber(let weight):
				writeCSSInt(weight, into: &buffer)
			case .fontFamilyToken(let token):
				token.writeCSS(into: &buffer)
			case .fontStyleValue(let value):
				value.writeCSS(into: &buffer)
			case .textAlignValue(let value):
				value.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
			case .textTransformValue(let value):
				value.writeCSS(into: &buffer)
			case .letterSpacingLength(let length):
				length.writeCSS(into: &buffer)
			case .fontVariantNumericValue(let value):
				value.writeCSS(into: &buffer)
			case .fontFamilyInherited, .fontInherited:
				writeStatic("inherit", into: &buffer)
			case .wordBreakValue(let value):
				value.writeCSS(into: &buffer)
			case .overflowWrapValue(let value):
				value.writeCSS(into: &buffer)
			case .textOverflowValue(let value):
				value.writeCSS(into: &buffer)
			case .textDecorationValue(let value):
				value.writeCSS(into: &buffer)
			case .objectFitValue(let value):
				value.writeCSS(into: &buffer)
			case .pointerEventsValue(let value):
				value.writeCSS(into: &buffer)
			case .aspectRatioNumber(let ratio):
				writeCSSDouble(ratio, into: &buffer)
			case .aspectRatioFraction(let width, let height):
				writeCSSInt(width, into: &buffer)
				buffer.append(UInt8(ascii: "/"))
				writeCSSInt(height, into: &buffer)
#endif
			case .gapSpace(let space):
				space.writeCSS(into: &buffer)
			case .gapLength(let length):
				length.writeCSS(into: &buffer)
			case .paddingSpace(let space):
				space.writeCSS(into: &buffer)
			case .paddingLength(let length):
				length.writeCSS(into: &buffer)
			case .paddingPair(let vertical, let horizontal):
				vertical.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				horizontal.writeCSS(into: &buffer)
			case .paddingPairLength(let vertical, let horizontal):
				vertical.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				horizontal.writeCSS(into: &buffer)
			case .paddingEdge(_, let space):
				space.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
			case .paddingEdgeLength(_, let length):
				length.writeCSS(into: &buffer)
#endif
			case .marginSpace(let space):
				space.writeCSS(into: &buffer)
			case .marginLength(let length):
				length.writeCSS(into: &buffer)
			case .marginPairLength(let vertical, let horizontal):
				vertical.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				horizontal.writeCSS(into: &buffer)
			case .marginEdge(_, let space):
				space.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
			case .marginEdgeLength(_, let length):
				length.writeCSS(into: &buffer)
#endif
			case .marginInlineStartSpace(let space):
				space.writeCSS(into: &buffer)
			case .marginInlineEndSpace(let space):
				space.writeCSS(into: &buffer)
			case .widthLength(let length),
				.heightLength(let length),
				.minWidthLength(let length),
				.minHeightLength(let length),
				.maxWidthLength(let length),
				.maxHeightLength(let length),
				.topLength(let length),
				.rightLength(let length),
				.bottomLength(let length),
				.leftLength(let length),
				.cornerRadiusLength(let length):
				length.writeCSS(into: &buffer)
			case .blurRadius(let radius):
				writeStatic("blur(", into: &buffer)
				radius.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: ")"))
			case .filterValues(let filters):
				var first = true
				for filter in filters {
					if !first { writeStatic(", ", into: &buffer) }
					filter.writeCSS(into: &buffer)
					first = false
				}
			case .transitionValues(let transitions):
				var first = true
				for transition in transitions {
					if !first { writeStatic(", ", into: &buffer) }
					transition.writeCSS(into: &buffer)
					first = false
				}
			case .backgroundImageValue(let image):
				image.writeCSS(into: &buffer)
			case .displayValue(let value):
				value.writeCSS(into: &buffer)
#if !hasFeature(Embedded)
			case .gridTemplateColumnsTemplate(let template):
				template.writeCSS(into: &buffer)
			case .boxSizingValue(let value):
				value.writeCSS(into: &buffer)
#endif
			case .flexShorthand(let shorthand):
				shorthand.writeCSS(into: &buffer)
			case .flexShrinkFactor(let factor):
				writeCSSInt(Int(factor), into: &buffer)
			case .flexDirectionValue(let value):
				value.writeCSS(into: &buffer)
			case .flexWrapValue(let value):
				value.writeCSS(into: &buffer)
			case .alignItemsValue(let value):
				value.writeCSS(into: &buffer)
			case .alignSelfValue(let value):
				value.writeCSS(into: &buffer)
			case .justifyContentValue(let value):
				value.writeCSS(into: &buffer)
			case .overflowValue(let value):
				value.writeCSS(into: &buffer)
			case .overflowXValue(let value):
				value.writeCSS(into: &buffer)
			case .overflowYValue(let value):
				value.writeCSS(into: &buffer)
			case .overflowPair(let x, let y):
				x.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				y.writeCSS(into: &buffer)
			case .placeItemsValue(let value):
				value.writeCSS(into: &buffer)
			case .resizeValue(let value):
				value.writeCSS(into: &buffer)
			case .borderCollapseValue(let value):
				value.writeCSS(into: &buffer)
			case .positionValue(let value):
				value.writeCSS(into: &buffer)
			case .zIndexNumber(let value):
				writeCSSInt(value, into: &buffer)
			case .borderLine(let width, let color),
				.borderTopLine(let width, let color),
				.borderBottomLine(let width, let color),
				.borderInlineStartLine(let width, let color):
				width.writeCSS(into: &buffer)
				writeStatic(" solid ", into: &buffer)
				color.writeCSS(into: &buffer)
			case .borderStyled(let width, let style, let color),
				.borderEdgeStyled(_, let width, let style, let color):
				width.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				style.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				color.writeCSS(into: &buffer)
			case .borderNoneLine:
				writeStatic("none", into: &buffer)
			case .outlineOffsetLength(let length):
				length.writeCSS(into: &buffer)
			case .cornerRadiusToken(let radius):
				radius.writeCSS(into: &buffer)
			case .shadowToken(let token):
				token.writeCSS(into: &buffer)
			case .shadowPixels(let x, let y, let blur, let color):
				writeCSSInt(x, into: &buffer)
				writeStatic("px ", into: &buffer)
				writeCSSInt(y, into: &buffer)
				writeStatic("px ", into: &buffer)
				writeCSSInt(blur, into: &buffer)
				writeStatic("px ", into: &buffer)
				color.writeCSS(into: &buffer)
			case .shadowSpread(let x, let y, let blur, let spread, let color, let inset):
				if inset { writeStatic("inset ", into: &buffer) }
				writeCSSInt(x, into: &buffer)
				writeStatic("px ", into: &buffer)
				writeCSSInt(y, into: &buffer)
				writeStatic("px ", into: &buffer)
				writeCSSInt(blur, into: &buffer)
				writeStatic("px ", into: &buffer)
				writeCSSInt(spread, into: &buffer)
				writeStatic("px ", into: &buffer)
				color.writeCSS(into: &buffer)
			case .clipPathValue(let value):
				value.writeCSS(into: &buffer)
			case .transformValue(let value):
				value.writeCSS(into: &buffer)
			case .translateLengths(let x, let y):
				x.writeCSS(into: &buffer)
				buffer.append(UInt8(ascii: " "))
				y.writeCSS(into: &buffer)
			case .scaleFactor(let factor):
				writeCSSDouble(factor, into: &buffer)
			case .rotateDegrees(let degrees):
				writeCSSDouble(degrees, into: &buffer)
				writeStatic("deg", into: &buffer)
			case .opacityNumber(let value):
				writeCSSDouble(value, into: &buffer)
			case .lineClampCount(let count):
				writeCSSInt(count, into: &buffer)
			case .boxOrientValue(let value):
				value.writeCSS(into: &buffer)
			case .userSelectValue(let value):
				value.writeCSS(into: &buffer)
			case .cursorValue(let value):
				value.writeCSS(into: &buffer)
			case .touchActionValue(let value):
				value.writeCSS(into: &buffer)
			case .outlineValue(let value):
				value.writeCSS(into: &buffer)
			case .lineHeightNumber(let value):
				writeCSSDouble(value, into: &buffer)
			case .whiteSpaceValue(let value):
				value.writeCSS(into: &buffer)
			case .custom(_, let value):
				value.writeCSS(into: &buffer)
			case .customProperty(_, let value):
				buffer.append(contentsOf: value)
		}
	}

	// MARK: projections

	/// the css property name, as a string.
	///
	/// a projection of ``writeProperty(into:)``, kept for the readers that name
	/// a declaration's property as text (`StyleRuleBranch`'s canonical text, the
	/// dynamic `style` attribute, probes). the byte door is the real emitter.
	public var property: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		writeProperty(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// the css value, as a string.
	///
	/// a projection of ``writeValue(into:)``, for the same readers.
	public var value: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeValue(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// the property this declaration names, as the typed vocabulary.
	///
	/// a case whose property the closed vocabulary spells answers that case; one
	/// it does not (`border-top`, `margin-inline-start`, `translate`) answers
	/// ``CSSProperty/custom(_:)`` with its own name, so every declaration has a
	/// typed property and none of them is a lie.
	public var cssProperty: CSSProperty {
		switch self {
			case .backgroundToken:
				return .background
#if !hasFeature(Embedded)
			case .backgroundValue:
				return .background
#endif
			case .backgroundColorToken, .backgroundColorValue:
				return .backgroundColor
			case .colorToken, .colorValue:
				return .color
#if !hasFeature(Embedded)
			case .borderColorToken, .borderColorValue:
				return .borderColor
#endif
			case .fontSizeToken, .fontSizeLength:
				return .fontSize
			case .fontWeightToken, .fontWeightNumber:
				return .fontWeight
			case .fontFamilyToken:
				return .fontFamily
			case .textAlignValue:
				return .textAlign
#if !hasFeature(Embedded)
			case .textTransformValue:
				return .textTransform
			case .letterSpacingLength:
				return .letterSpacing
			case .fontVariantNumericValue:
				return .fontVariantNumeric
			case .fontFamilyInherited:
				return .fontFamily
			case .fontInherited:
				return .font
			case .wordBreakValue:
				return .wordBreak
			case .overflowWrapValue:
				return .overflowWrap
			case .textOverflowValue:
				return .textOverflow
			case .textDecorationValue:
				return .textDecoration
			case .objectFitValue:
				return .objectFit
			case .pointerEventsValue:
				return .pointerEvents
			case .aspectRatioNumber, .aspectRatioFraction:
				return .aspectRatio
#endif
			case .paddingSpace, .paddingLength, .paddingPair, .paddingPairLength:
				return .padding
			case .paddingEdge(let edge, _):
#if hasFeature(Embedded)
				return .custom("padding-\(edge.cssName)")
#else
				return Self.paddingProperty(edge)
#endif
#if !hasFeature(Embedded)
			case .paddingEdgeLength(let edge, _):
				return Self.paddingProperty(edge)
#endif
			case .marginSpace, .marginLength, .marginPairLength:
				return .margin
			case .marginEdge(let edge, _):
#if hasFeature(Embedded)
				return .custom("margin-\(edge.cssName)")
#else
				return Self.marginProperty(edge)
#endif
#if !hasFeature(Embedded)
			case .marginEdgeLength(let edge, _):
				return Self.marginProperty(edge)
#endif
			case .widthLength:
				return .width
			case .heightLength:
				return .height
			case .minWidthLength:
				return .minWidth
			case .minHeightLength:
				return .minHeight
			case .maxWidthLength:
				return .maxWidth
#if !hasFeature(Embedded)
			case .boxSizingValue:
				return .boxSizing
#endif
			case .displayValue:
				return .display
#if !hasFeature(Embedded)
			case .gridTemplateColumnsTemplate:
				return .gridTemplateColumns
#endif
			case .flexShorthand:
				return .flex
			case .flexWrapValue:
				return .flexWrap
			case .flexDirectionValue:
				return .flexDirection
			case .borderLine, .borderStyled, .borderNoneLine:
				return .border
			case .borderEdgeStyled(let edge, _, _, _):
				return .custom("border-\(edge.cssName)")
			case .outlineOffsetLength:
				return .outlineOffset
			case .cornerRadiusToken, .cornerRadiusLength:
				return .borderRadius
			case .shadowToken, .shadowPixels, .shadowSpread:
				return .boxShadow
			case .gapSpace, .gapLength:
				return .gap
			case .alignItemsValue:
				return .alignItems
			case .overflowValue, .overflowPair:
				return .overflow
			case .overflowXValue:
				return .overflowX
			case .overflowYValue:
				return .overflowY
			case .placeItemsValue:
				return .placeItems
			case .resizeValue:
				return .resize
			case .borderCollapseValue:
				return .borderCollapse
			case .filterValues:
				return .filter
			case .transitionValues:
				return .transition
			case .backgroundImageValue:
				return .backgroundImage
			case .transformValue:
				return .transform
			case .opacityNumber:
				return .opacity
			case .lineHeightNumber:
				return .lineHeight
			case .whiteSpaceValue:
				return .whiteSpace
			case .custom(let name, _):
				return name
			default:
				return .custom(property)
		}
	}

#if !hasFeature(Embedded)
	/// the `padding-<edge>` case for an edge.
	private static func paddingProperty(_ edge: Edge) -> CSSProperty {
		switch edge {
			case .top: return .paddingTop
			case .right: return .paddingRight
			case .bottom: return .paddingBottom
			case .left: return .paddingLeft
		}
	}

	/// the `margin-<edge>` case for an edge.
	private static func marginProperty(_ edge: Edge) -> CSSProperty {
		switch edge {
			case .top: return .marginTop
			case .right: return .marginRight
			case .bottom: return .marginBottom
			case .left: return .marginLeft
		}
	}
#endif

	/// whether this declaration names `property`, compared by the emitted name.
	///
	/// name identity is the css truth: `.width(.px(4))` and a raw
	/// `.custom(.custom("width"), …)` name one property, and an override keyed on
	/// either must match both.
	public func names(_ property: CSSProperty) -> Bool {
		var mine: [UInt8] = []
		mine.reserveCapacity(24)
		writeProperty(into: &mine)
		var theirs: [UInt8] = []
		theirs.reserveCapacity(24)
		property.writeCSS(into: &theirs)
		return mine == theirs
	}

	/// whether this declaration and `other` name the same property.
	public func namesSameProperty(as other: StyleDecl) -> Bool {
		var mine: [UInt8] = []
		mine.reserveCapacity(24)
		writeProperty(into: &mine)
		var theirs: [UInt8] = []
		theirs.reserveCapacity(24)
		other.writeProperty(into: &theirs)
		return mine == theirs
	}

	// MARK: the token fold

	/// fold this declaration into `hash` exactly as the string fold did.
	///
	/// `Style`'s token is a content hash, and the convention it was minted under
	/// is four *terminated* segments per declaration — `property`, `:`, `value`,
	/// `;`, each closed by one `0xff` (`StyleHash/combine(_:)-(String)`). the fold
	/// here reproduces that byte stream from the typed case without building a
	/// `String`, so every class name the framework has ever served stays put.
	public func writeHash(into hash: inout StyleHash) {
		var scratch: [UInt8] = []
		scratch.reserveCapacity(32)

		writeProperty(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ":"))
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		writeValue(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ";"))
		hash.combine(scratch, terminator: 0xff)
	}
}

// MARK: - spelling

extension StyleDecl {
	/// a double without a trailing `.0`: `1.0` prints `1`, not `1.0`.
	///
	/// `String(Double)` always prints a decimal point, so the trim is the whole
	/// difference between a value a designer wrote and one the compiler wrote.
	/// this is the one place the framework spells a `Double`, and every byte
	/// emitter reads it, so the sheet and the token fold cannot disagree.
	static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}

	/// whether `name` is a css property name: letters, digits, `-` and `_`, with no
	/// leading digit and at least one thing that is not a dash.
	static func isValidPropertyName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		var isFirst = true
		var hasIdentCharacter = false
		for scalar in name.unicodeScalars {
			let code = scalar.value
			let isLetter = (code >= 97 && code <= 122) || (code >= 65 && code <= 90)
			let isDigit = code >= 48 && code <= 57
			let isDash = code == 45
			let isUnderscore = code == 95
			guard isLetter || isDigit || isDash || isUnderscore else { return false }
			// a declaration may not open with a digit; `-webkit-…` and `--custom` may
			// open with a dash.
			if isFirst, isDigit { return false }
			if isLetter || isDigit || isUnderscore { hasIdentCharacter = true }
			isFirst = false
		}
		return hasIdentCharacter
	}
}

// MARK: - Edge

extension StyleDecl {
	/// append a side's css name: `top`, `right`, `bottom`, `left`.
	@inline(__always)
	static func writeEdge(_ edge: Edge, into buffer: inout [UInt8]) {
		switch edge {
			case .top: writeStatic("top", into: &buffer)
			case .right: writeStatic("right", into: &buffer)
			case .bottom: writeStatic("bottom", into: &buffer)
			case .left: writeStatic("left", into: &buffer)
		}
	}
}

#else

// MARK: - StyleDecl (embedded)

/// one css declaration on the embedded build: the property and value bytes a
/// typed factory emits.
///
/// the host-facing ``StyleDecl`` enum (its full typed case set, projections and
/// audited raw door) is host surface; an island is size-bound and the
/// lean-symbol gate fails any artifact that names it. the embedded build keeps
/// the one shape the island style catalogs need — the canonical
/// `property:value;` byte pair — under a nominal type the gate does not claim,
/// and `StyleDecl` stays the source spelling through the typealias below.
public struct EmbeddedStyleDecl: CSSWritable, Sendable, Hashable {
	/// the css property name, as emitted bytes.
	let propertyBytes: [UInt8]
	/// the css value, as emitted bytes.
	let valueBytes: [UInt8]

	init(property: StaticString, value: [UInt8]) {
		self.propertyBytes = property.withUTF8Buffer { Array($0) }
		self.valueBytes = value
	}

	init(propertyBytes: [UInt8], valueBytes: [UInt8]) {
		self.propertyBytes = propertyBytes
		self.valueBytes = valueBytes
	}

	/// the emitted bytes of a typed value.
	static func emitted<V: CSSWritable>(_ value: V) -> [UInt8] {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		value.writeCSS(into: &bytes)
		return bytes
	}

	// MARK: colour

	public static func background(_ color: ColorToken) -> Self {
		Self(property: "background", value: emitted(color))
	}

	public static func color(_ color: ColorToken) -> Self {
		Self(property: "color", value: emitted(color))
	}

	// MARK: typography

	public static func fontSize(_ token: FontSizeToken) -> Self {
		Self(property: "font-size", value: emitted(token))
	}

	public static func fontWeight(_ token: FontWeightToken) -> Self {
		Self(property: "font-weight", value: emitted(token))
	}

	public static func fontFamily(_ token: FontFamilyToken) -> Self {
		Self(property: "font-family", value: emitted(token))
	}

	// MARK: spacing

	public static func gap(_ space: Space) -> Self {
		Self(property: "gap", value: emitted(space))
	}

	public static func gap(_ length: CSSLength) -> Self {
		Self(property: "gap", value: emitted(length))
	}

	public static func padding(_ space: Space) -> Self {
		Self(property: "padding", value: emitted(space))
	}

	public static func padding(vertical: Space, horizontal: Space) -> Self {
		var value: [UInt8] = []
		value.reserveCapacity(32)
		vertical.writeCSS(into: &value)
		value.append(UInt8(ascii: " "))
		horizontal.writeCSS(into: &value)
		return Self(property: "padding", value: value)
	}

	public static func marginInlineEnd(_ space: Space) -> Self {
		Self(property: "margin-inline-end", value: emitted(space))
	}

	public static func marginInlineStart(_ space: Space) -> Self {
		Self(property: "margin-inline-start", value: emitted(space))
	}

	// MARK: box model

	public static func width(_ length: CSSLength) -> Self {
		Self(property: "width", value: emitted(length))
	}

	public static func height(_ length: CSSLength) -> Self {
		Self(property: "height", value: emitted(length))
	}

	public static func minWidth(_ length: CSSLength) -> Self {
		Self(property: "min-width", value: emitted(length))
	}

	public static func minHeight(_ length: CSSLength) -> Self {
		Self(property: "min-height", value: emitted(length))
	}

	// MARK: layout

	public static func display(_ value: DisplayValue) -> Self {
		Self(property: "display", value: emitted(value))
	}

	public static func flex(_ shorthand: FlexShorthand) -> Self {
		Self(property: "flex", value: emitted(shorthand))
	}

	public static func flexDirection(_ value: FlexDirectionValue) -> Self {
		Self(property: "flex-direction", value: emitted(value))
	}

	public static func flexWrap(_ value: FlexWrapValue) -> Self {
		Self(property: "flex-wrap", value: emitted(value))
	}

	public static func alignItems(_ value: AlignItemsValue) -> Self {
		Self(property: "align-items", value: emitted(value))
	}

	public static func justifyContent(_ value: JustifyContentValue) -> Self {
		Self(property: "justify-content", value: emitted(value))
	}

	public static func overflow(_ value: OverflowValue) -> Self {
		Self(property: "overflow", value: emitted(value))
	}

	public static func position(_ value: PositionValue) -> Self {
		Self(property: "position", value: emitted(value))
	}

	// MARK: borders, radii and elevation

	static func borderValue(_ width: BorderWidth, _ color: ColorToken) -> [UInt8] {
		var value: [UInt8] = []
		value.reserveCapacity(48)
		width.writeCSS(into: &value)
		writeStatic(" solid ", into: &value)
		color.writeCSS(into: &value)
		return value
	}

	public static func border(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border", value: borderValue(width, color))
	}

	public static func borderTop(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border-top", value: borderValue(width, color))
	}

	public static func borderBottom(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border-bottom", value: borderValue(width, color))
	}

	public static func cornerRadius(_ radius: RadiusToken) -> Self {
		Self(property: "border-radius", value: emitted(radius))
	}

	// MARK: interaction and text flow

	public static func cursor(_ value: CursorValue) -> Self {
		Self(property: "cursor", value: emitted(value))
	}

	public static func touchAction(_ value: TouchActionValue) -> Self {
		Self(property: "touch-action", value: emitted(value))
	}

	public static func outline(_ value: OutlineValue) -> Self {
		Self(property: "outline", value: emitted(value))
	}

	// MARK: the audited door

	/// one declaration from a property and a value the vocabulary does not name.
	static func custom(_ property: CSSProperty, _ value: RawCSSValue) -> Self {
		Self(propertyBytes: Array(property.rawValue.utf8), valueBytes: emitted(value))
	}

	/// the authored door: traps on an invalid property name, an empty value, or
	/// a value carrying a structural escape.
	public static func raw(_ property: CSSProperty, _ value: String) -> Self {
		guard let declaration = rawIfValid(property, value) else {
			preconditionFailure("StyleDecl.raw: invalid property name or unsafe value for \(property.rawValue)")
		}
		return declaration
	}

	/// one declaration from a property and a value the vocabulary does not name,
	/// or `nil` when the name or value would end the declaration or the style
	/// element.
	public static func rawIfValid(_ property: CSSProperty, _ value: String) -> Self? {
		guard isValidPropertyName(property.rawValue) else { return nil }
		guard !value.isEmpty else { return nil }
		let lowered = value.lowercased()
		for sequence in ["{", "}", ";", "/*", "</style"] {
			if containsUTF8(value, sequence) || containsUTF8(lowered, sequence) { return nil }
		}
		return .custom(property, RawCSSValue.authored(value))
	}

	// MARK: emitting

	/// append `property:value;` — the canonical declaration bytes.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeProperty(into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeValue(into: &buffer)
		buffer.append(UInt8(ascii: ";"))
	}

	/// append the css property name.
	public func writeProperty(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: propertyBytes)
	}

	/// append the css value.
	public func writeValue(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: valueBytes)
	}

	/// whether this declaration names `property`, compared by the emitted name.
	public func names(_ property: CSSProperty) -> Bool {
		var theirs: [UInt8] = []
		theirs.reserveCapacity(24)
		property.writeCSS(into: &theirs)
		return propertyBytes == theirs
	}

	/// whether this declaration and `other` name the same property.
	public func namesSameProperty(as other: StyleDecl) -> Bool {
		propertyBytes == other.propertyBytes
	}

	/// fold this declaration into `hash` exactly as the string fold did: four
	/// terminated segments — `property`, `:`, `value`, `;`.
	public func writeHash(into hash: inout StyleHash) {
		var scratch: [UInt8] = []
		scratch.reserveCapacity(32)

		writeProperty(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ":"))
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		writeValue(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ";"))
		hash.combine(scratch, terminator: 0xff)
	}

	// MARK: spelling

	/// a double without a trailing `.0`: `1.0` prints `1`, not `1.0`.
	static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}

	/// whether `name` is a css property name: letters, digits, `-` and `_`, with
	/// no leading digit and at least one thing that is not a dash.
	static func isValidPropertyName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		var isFirst = true
		var hasIdentCharacter = false
		for scalar in name.unicodeScalars {
			let code = scalar.value
			let isLetter = (code >= 97 && code <= 122) || (code >= 65 && code <= 90)
			let isDigit = code >= 48 && code <= 57
			let isDash = code == 45
			let isUnderscore = code == 95
			guard isLetter || isDigit || isDash || isUnderscore else { return false }
			if isFirst, isDigit { return false }
			if isLetter || isDigit || isUnderscore { hasIdentCharacter = true }
			isFirst = false
		}
		return hasIdentCharacter
	}
}

/// the source spelling the wire leaf and the island style catalogs use.
public typealias StyleDecl = EmbeddedStyleDecl

#endif

// MARK: - scanning

/// whether `needle` occurs in `haystack`, scanned on the utf8 view.
///
/// embedded swift has no `String.contains(_ other: String)` overload — that one
/// is foundation's, and the wire leaf builds for wasm32-wasi with no foundation
/// (the island cross-build found a *variable* needle resolving to it, while a
/// literal resolves to the `Character` overload and compiles). the scan is
/// byte-wise, so a multi-byte or obfuscated needle behaves the same on every
/// platform.
func containsUTF8(_ haystack: String, _ needle: String) -> Bool {
	let n = Array(needle.utf8)
	guard !n.isEmpty else { return true }
	let h = Array(haystack.utf8)
	guard n.count <= h.count else { return false }
	var i = 0
	while i <= h.count - n.count {
		var j = 0
		while j < n.count, h[i + j] == n[j] { j += 1 }
		if j == n.count { return true }
		i += 1
	}
	return false
}
