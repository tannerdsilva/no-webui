// one typed css declaration.
//
// the vocabulary is the property enum the wire leaf already carries
// (`CSSProperty`) and a factory per property the framework actually emits, so a
// declaration site names a value type instead of a css string. the values are the
// closed enums below: `display: flex` is `.display(.flex)`, and a spelling the
// enum does not carry does not compile. `raw` is the one audited door for a
// property or value the vocabulary has not learned yet.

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

/// the css `outline` values the framework emits.
public enum OutlineValue: Sendable, Hashable {
	/// `none`.
	case none
	/// `<width> solid var(--color-…);`.
	case solid(BorderWidth, ColorToken)

	/// the css text for the outline.
	public var cssText: String {
		switch self {
		case .none:
			return "none"
		case .solid(let width, let color):
			return "\(width.cssText) solid \(color.cssText)"
		}
	}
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

// MARK: - Composite value types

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
	public var cssText: String { "\(grow) \(shrink) \(basis.cssText)" }

	/// `1 1 0%` — grow into the remaining space, shrink below content size, no basis.
	public static let fill = FlexShorthand(grow: 1, shrink: 1, basis: .percent(0))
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
		switch self {
		case .hairline:
			return "var(--border-width)"
		case .thick:
			return "var(--border-width-2)"
		case .px(let value):
			return "\(value)px"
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
		switch self {
		case .none:
			return "none"
		case .translate(let x, let y):
			return "translate(\(x.cssText), \(y.cssText))"
		case .translateX(let x):
			return "translateX(\(x.cssText))"
		case .translateY(let y):
			return "translateY(\(y.cssText))"
		case .scale(let factor):
			return "scale(\(StyleDecl.number(factor)))"
		case .rotate(let degrees):
			return "rotate(\(StyleDecl.number(degrees))deg)"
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
		switch self {
		case .circle(let radius):
			return "circle(\(radius.cssText))"
		case .ellipse(let radiusX, let radiusY):
			return "ellipse(\(radiusX.cssText) \(radiusY.cssText))"
		case .inset(let token):
			return "inset(0 round \(token.cssText))"
		}
	}
}

// MARK: - StyleDecl

/// one css declaration: a property name and its value, both already canonical.
///
/// the initializer is private, so a declaration comes from one of the typed
/// factories below or from ``raw(_:_:)``. that is the whole safety story: a
/// factory cannot build a value that escapes its property, and `raw` is the door
/// that checks.
public struct StyleDecl: Sendable, Hashable {
	/// the css property name.
	public let property: String
	/// the css value.
	public let value: String

	private init(_ property: String, _ value: String) {
		self.property = property
		self.value = value
	}

	// MARK: colour

	/// `background: var(--color-…);` — the shorthand, so a background image or
	/// gradient a raw rule already set is not silently reset to `none`.
	public static func background(_ color: ColorToken) -> StyleDecl {
		StyleDecl("background", color.cssText)
	}

	/// `background-color: var(--color-…);`
	public static func backgroundColor(_ color: ColorToken) -> StyleDecl {
		StyleDecl(CSSProperty.backgroundColor.rawValue, color.cssText)
	}

	/// `color: var(--color-…);`
	public static func color(_ color: ColorToken) -> StyleDecl {
		StyleDecl(CSSProperty.color.rawValue, color.cssText)
	}

	/// `accent-color: var(--color-…);` — the one declaration a browser tints a
	/// checked box, a range track and a caret from.
	public static func accentColor(_ color: ColorToken) -> StyleDecl {
		StyleDecl("accent-color", color.cssText)
	}

	// MARK: typography

	/// `font-size: var(--font-size-…);`
	public static func fontSize(_ token: FontSizeToken) -> StyleDecl {
		StyleDecl(CSSProperty.fontSize.rawValue, token.cssText)
	}

	/// `font-size: <length>;`
	public static func fontSize(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.fontSize.rawValue, length.cssText)
	}

	/// `font-weight: var(--font-weight-…);`
	public static func fontWeight(_ token: FontWeightToken) -> StyleDecl {
		StyleDecl(CSSProperty.fontWeight.rawValue, token.cssText)
	}

	/// `font-family: var(--font-…);`
	public static func fontFamily(_ token: FontFamilyToken) -> StyleDecl {
		StyleDecl(CSSProperty.fontFamily.rawValue, token.cssText)
	}

	/// `font-style: …;`
	public static func fontStyle(_ value: FontStyleValue) -> StyleDecl {
		StyleDecl("font-style", value.rawValue)
	}

	/// `text-align: …;`
	public static func textAlign(_ value: TextAlignValue) -> StyleDecl {
		StyleDecl(CSSProperty.textAlign.rawValue, value.rawValue)
	}

	// MARK: spacing

	/// `gap: var(--space-N);`
	public static func gap(_ space: SpaceToken) -> StyleDecl {
		StyleDecl(CSSProperty.gap.rawValue, space.cssText)
	}

	/// `padding: var(--space-N);`
	public static func padding(_ space: SpaceToken) -> StyleDecl {
		StyleDecl(CSSProperty.padding.rawValue, space.cssText)
	}

	/// `padding: <vertical> <horizontal>;`
	public static func padding(vertical: SpaceToken, horizontal: SpaceToken) -> StyleDecl {
		StyleDecl(CSSProperty.padding.rawValue, "\(vertical.cssText) \(horizontal.cssText)")
	}

	/// `padding: <length>;`
	public static func padding(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.padding.rawValue, length.cssText)
	}

	/// `padding-<edge>: var(--space-N);`
	public static func padding(_ edge: Edge, _ space: SpaceToken) -> StyleDecl {
		StyleDecl("padding-\(edge.cssName)", space.cssText)
	}

	/// `margin: var(--space-N);`
	public static func margin(_ space: SpaceToken) -> StyleDecl {
		StyleDecl(CSSProperty.margin.rawValue, space.cssText)
	}

	/// `margin: <length>;`
	public static func margin(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.margin.rawValue, length.cssText)
	}

	/// `margin-<edge>: var(--space-N);`
	public static func margin(_ edge: Edge, _ space: SpaceToken) -> StyleDecl {
		StyleDecl("margin-\(edge.cssName)", space.cssText)
	}

	/// `margin-inline-start: var(--space-N);`
	public static func marginInlineStart(_ space: SpaceToken) -> StyleDecl {
		StyleDecl("margin-inline-start", space.cssText)
	}

	/// `margin-inline-end: var(--space-N);`
	public static func marginInlineEnd(_ space: SpaceToken) -> StyleDecl {
		StyleDecl("margin-inline-end", space.cssText)
	}

	// MARK: box model

	/// `width: <length>;`
	public static func width(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.width.rawValue, length.cssText)
	}

	/// `height: <length>;`
	public static func height(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.height.rawValue, length.cssText)
	}

	/// `min-width: <length>;`
	public static func minWidth(_ length: CSSLength) -> StyleDecl {
		StyleDecl("min-width", length.cssText)
	}

	/// `min-height: <length>;`
	public static func minHeight(_ length: CSSLength) -> StyleDecl {
		StyleDecl("min-height", length.cssText)
	}

	/// `max-width: <length>;`
	public static func maxWidth(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.maxWidth.rawValue, length.cssText)
	}

	/// `max-height: <length>;`
	public static func maxHeight(_ length: CSSLength) -> StyleDecl {
		StyleDecl("max-height", length.cssText)
	}

	/// `top: <length>;`
	public static func top(_ length: CSSLength) -> StyleDecl {
		StyleDecl("top", length.cssText)
	}

	/// `right: <length>;`
	public static func right(_ length: CSSLength) -> StyleDecl {
		StyleDecl("right", length.cssText)
	}

	/// `bottom: <length>;`
	public static func bottom(_ length: CSSLength) -> StyleDecl {
		StyleDecl("bottom", length.cssText)
	}

	/// `left: <length>;`
	public static func left(_ length: CSSLength) -> StyleDecl {
		StyleDecl("left", length.cssText)
	}

	// MARK: layout

	/// `display: …;`
	public static func display(_ value: DisplayValue) -> StyleDecl {
		StyleDecl(CSSProperty.display.rawValue, value.rawValue)
	}

	/// `flex: <grow> <shrink> <basis>;`
	public static func flex(_ shorthand: FlexShorthand) -> StyleDecl {
		StyleDecl(CSSProperty.flex.rawValue, shorthand.cssText)
	}

	/// `flex-shrink: <factor>;`
	public static func flexShrink(_ factor: UInt16) -> StyleDecl {
		StyleDecl("flex-shrink", "\(factor)")
	}

	/// `flex-direction: …;`
	public static func flexDirection(_ value: FlexDirectionValue) -> StyleDecl {
		StyleDecl(CSSProperty.flexDirection.rawValue, value.rawValue)
	}

	/// `flex-wrap: …;`
	public static func flexWrap(_ value: FlexWrapValue) -> StyleDecl {
		StyleDecl("flex-wrap", value.rawValue)
	}

	/// `align-items: …;`
	public static func alignItems(_ value: AlignItemsValue) -> StyleDecl {
		StyleDecl(CSSProperty.alignItems.rawValue, value.rawValue)
	}

	/// `align-self: …;`
	public static func alignSelf(_ value: AlignSelfValue) -> StyleDecl {
		StyleDecl("align-self", value.rawValue)
	}

	/// `justify-content: …;`
	public static func justifyContent(_ value: JustifyContentValue) -> StyleDecl {
		StyleDecl("justify-content", value.rawValue)
	}

	/// `overflow: …;`
	public static func overflow(_ value: OverflowValue) -> StyleDecl {
		StyleDecl(CSSProperty.overflow.rawValue, value.rawValue)
	}

	/// `position: …;`
	public static func position(_ value: PositionValue) -> StyleDecl {
		StyleDecl("position", value.rawValue)
	}

	/// `z-index: <n>;`
	public static func zIndex(_ value: Int) -> StyleDecl {
		StyleDecl("z-index", "\(value)")
	}

	// MARK: borders, radii and elevation

	/// `border: <width> solid var(--color-…);`
	public static func border(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		StyleDecl(CSSProperty.border.rawValue, "\(width.cssText) solid \(color.cssText)")
	}

	/// `border-top: <width> solid var(--color-…);`
	public static func borderTop(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		StyleDecl("border-top", "\(width.cssText) solid \(color.cssText)")
	}

	/// `border-bottom: <width> solid var(--color-…);`
	public static func borderBottom(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		StyleDecl("border-bottom", "\(width.cssText) solid \(color.cssText)")
	}

	/// `border-inline-start: <width> solid var(--color-…);` — the logical edge
	/// that follows the writing direction, for a sidebar or a quote rule.
	public static func borderInlineStart(_ width: BorderWidth, color: ColorToken) -> StyleDecl {
		StyleDecl("border-inline-start", "\(width.cssText) solid \(color.cssText)")
	}

	/// `border-radius: var(--radius-…);`
	public static func cornerRadius(_ radius: RadiusToken) -> StyleDecl {
		StyleDecl(CSSProperty.borderRadius.rawValue, radius.cssText)
	}

	/// `border-radius: <length>;`
	public static func cornerRadius(_ length: CSSLength) -> StyleDecl {
		StyleDecl(CSSProperty.borderRadius.rawValue, length.cssText)
	}

	/// `box-shadow: var(--shadow-…);`
	public static func shadow(_ token: ShadowToken) -> StyleDecl {
		StyleDecl("box-shadow", token.cssText)
	}

	/// `box-shadow: <x> <y> <blur> var(--color-…);` — the sheet names no offset
	/// scale, so the three lengths are pixels and the colour is a token.
	public static func shadow(x: Int = 0, y: Int = 0, blur: Int = 4, color: ColorToken = .borderStrong) -> StyleDecl {
		StyleDecl("box-shadow", "\(x)px \(y)px \(blur)px \(color.cssText)")
	}

	/// `clip-path: …;`
	public static func clipPath(_ value: ClipPathValue) -> StyleDecl {
		StyleDecl("clip-path", value.cssText)
	}

	// MARK: effects and geometry

	/// `transform: …;`
	public static func transform(_ value: TransformValue) -> StyleDecl {
		StyleDecl("transform", value.cssText)
	}

	/// `translate: <x> <y>;` — the independent property, so it composes with
	/// ``scale(_:)`` and ``rotate(_:)`` on the same element.
	public static func translate(x: CSSLength, y: CSSLength) -> StyleDecl {
		StyleDecl("translate", "\(x.cssText) \(y.cssText)")
	}

	/// `scale: <factor>;`
	public static func scale(_ factor: Double) -> StyleDecl {
		StyleDecl("scale", number(factor))
	}

	/// `rotate: <degrees>deg;`
	public static func rotate(_ degrees: Double) -> StyleDecl {
		StyleDecl("rotate", "\(number(degrees))deg")
	}

	/// `opacity: <value>;` — clamped to `0...1`, because a value outside it is a
	/// state css cannot show.
	public static func opacity(_ value: Double) -> StyleDecl {
		let clamped = Swift.min(Swift.max(value, 0), 1)
		return StyleDecl("opacity", number(clamped))
	}

	/// `filter: blur(<radius>);`
	public static func blur(_ radius: CSSLength) -> StyleDecl {
		StyleDecl("filter", "blur(\(radius.cssText))")
	}

	// MARK: overflow control

	/// `-webkit-line-clamp: <n>;` — the line count of the clamp box.
	public static func lineClamp(_ lines: Int) -> StyleDecl {
		StyleDecl("-webkit-line-clamp", "\(lines)")
	}

	/// `-webkit-box-orient: …;` — the clamp box's axis.
	public static func boxOrient(_ value: BoxOrientValue) -> StyleDecl {
		StyleDecl("-webkit-box-orient", value.rawValue)
	}

	/// `user-select: …;`
	public static func userSelect(_ value: UserSelectValue) -> StyleDecl {
		StyleDecl("user-select", value.rawValue)
	}

	// MARK: interaction and text flow

	/// `cursor: …;`
	public static func cursor(_ value: CursorValue) -> StyleDecl {
		StyleDecl("cursor", value.rawValue)
	}

	/// `touch-action: …;`
	public static func touchAction(_ value: TouchActionValue) -> StyleDecl {
		StyleDecl("touch-action", value.rawValue)
	}

	/// `outline: …;`
	public static func outline(_ value: OutlineValue) -> StyleDecl {
		StyleDecl("outline", value.cssText)
	}

	/// `line-height: <factor>;`
	public static func lineHeight(_ value: Double) -> StyleDecl {
		StyleDecl("line-height", number(value))
	}

	/// `white-space: …;`
	public static func whiteSpace(_ value: WhiteSpaceValue) -> StyleDecl {
		StyleDecl("white-space", value.rawValue)
	}

	// MARK: custom properties

	/// `--v-<8 base36>: <value>;` — one typed custom-property write.
	///
	/// the name comes from the ``StyleVar``, so a value can only be written into
	/// the property its own type minted.
	public static func set<Value: StyleValue>(_ variable: StyleVar<Value>, _ value: Value) -> StyleDecl {
		StyleDecl(variable.cssName, value.cssText)
	}

	// MARK: the audited door

	/// the forbidden sequences a raw declaration value may not carry.
	///
	/// `{`, `}` and `;` would end the declaration or the rule; `/*` would open a
	/// comment that swallows the rest of the sheet; `</style` would close the
	/// document's style element from inside it.
	private static let forbiddenValueSequences = ["{", "}", ";", "/*", "</style"]

	/// one declaration from a property and a value the vocabulary does not name.
	///
	/// returns `nil` — never a sanitised value — when the property is not a css
	/// name or the value carries a sequence that ends a declaration or escapes the
	/// style element. a dropped declaration is visible to the caller; a rewritten
	/// one would be a silent lie about what the sheet ships.
	public static func raw(_ property: CSSProperty, _ value: String) -> StyleDecl? {
		let name = property.rawValue
		guard isValidPropertyName(name) else { return nil }
		guard !value.isEmpty else { return nil }
		let lowered = value.lowercased()
		for sequence in forbiddenValueSequences {
			if containsUTF8(value, sequence) || containsUTF8(lowered, sequence) { return nil }
		}
		return StyleDecl(name, value)
	}

	/// whether `name` is a css property name: letters, digits, `-` and `_`, with no
	/// leading digit and at least one thing that is not a dash.
	private static func isValidPropertyName(_ name: String) -> Bool {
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

	/// a double without a trailing `.0`: `1.0` prints `1`, not `1.0`.
	///
	/// `String(Double)` always prints a decimal point, so the trim is the whole
	/// difference between a value a designer wrote and one the compiler wrote.
	static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}
}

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
