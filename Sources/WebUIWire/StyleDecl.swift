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


#if !hasFeature(Embedded)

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
	/// `order: <n>;`
	case orderNumber(Int)
	/// `appearance: …;`
	case appearanceValue(AppearanceValue)
	/// `grid-column: …;`
	indirect case gridColumnLines(GridLineValue)
	/// `grid-row: …;`
	indirect case gridRowLines(GridLineValue)
	/// `columns: <n>;`
	case columnsCount(Int)
	/// `color-scheme: …;`
	case colorSchemeValue(ColorSchemeValue)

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
			case .orderNumber:
				writeStatic("order", into: &buffer)
			case .appearanceValue:
				writeStatic("appearance", into: &buffer)
			case .gridColumnLines:
				writeStatic("grid-column", into: &buffer)
			case .gridRowLines:
				writeStatic("grid-row", into: &buffer)
			case .columnsCount:
				writeStatic("columns", into: &buffer)
			case .colorSchemeValue:
				writeStatic("color-scheme", into: &buffer)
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
			case .orderNumber(let value), .columnsCount(let value):
				writeCSSInt(value, into: &buffer)
			case .appearanceValue(let value):
				value.writeCSS(into: &buffer)
			case .gridColumnLines(let value), .gridRowLines(let value):
				value.writeCSS(into: &buffer)
			case .colorSchemeValue(let value):
				value.writeCSS(into: &buffer)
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
