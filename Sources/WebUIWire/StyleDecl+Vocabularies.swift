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

#endif
