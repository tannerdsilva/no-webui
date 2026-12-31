#if !hasFeature(Embedded)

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

	/// `order: <n>;` — the flex/grid item order, negative allowed.
	public static func order(_ value: Int) -> StyleDecl {
		.orderNumber(value)
	}

	/// `appearance: …;` — the platform-control chrome switch.
	public static func appearance(_ value: AppearanceValue) -> StyleDecl {
		.appearanceValue(value)
	}

	/// `grid-column: …;` — one grid column placement.
	public static func gridColumn(_ value: GridLineValue) -> StyleDecl {
		.gridColumnLines(value)
	}

	/// `grid-row: …;` — one grid row placement.
	public static func gridRow(_ value: GridLineValue) -> StyleDecl {
		.gridRowLines(value)
	}

	/// `columns: <n>;` — the multi-column count.
	public static func columns(_ count: Int) -> StyleDecl {
		.columnsCount(count)
	}

	/// `color-scheme: …;` — the element's scheme declaration.
	public static func colorScheme(_ value: ColorSchemeValue) -> StyleDecl {
		.colorSchemeValue(value)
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

#endif
