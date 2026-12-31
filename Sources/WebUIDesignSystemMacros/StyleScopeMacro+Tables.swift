import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - the value tables

extension StyleDeclFold {

	/// the value vocabularies, mirrored from `WebUIWire`: `StyleDecl.swift`'s
	/// closed enums, `Tokens.swift`'s design tokens, and `Style.swift`'s scales.
	enum Tables {
	/// `StyleState`'s case spellings, mirrored from the enum's raw values.
	static let styleState: [String: String] = [
		"hover": "hover",
		"focus": "focus",
		"focusWithin": "focus-within",
		"focusVisible": "focus-visible",
		"active": "active",
		"disabled": "disabled",
		"checked": "checked",
		"invalid": "invalid",
		"placeholderShown": "placeholder-shown",
		"firstChild": "first-child",
		"lastChild": "last-child"
	]

	static let displayValue: [String: String] = [
		"block": "block",
		"flex": "flex",
		"grid": "grid",
		"inline": "inline",
		"inlineBlock": "inline-block",
		"inlineFlex": "inline-flex",
		"none": "none",
		"webkitBox": "-webkit-box"
	]

	static let flexDirectionValue: [String: String] = [
		"row": "row",
		"rowReverse": "row-reverse",
		"column": "column",
		"columnReverse": "column-reverse"
	]

	static let flexWrapValue: [String: String] = [
		"nowrap": "nowrap",
		"wrap": "wrap",
		"wrapReverse": "wrap-reverse"
	]

	static let alignItemsValue: [String: String] = [
		"stretch": "stretch",
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"baseline": "baseline",
		"start": "start",
		"end": "end"
	]

	static let alignSelfValue: [String: String] = [
		"auto": "auto",
		"stretch": "stretch",
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"baseline": "baseline"
	]

	static let justifyContentValue: [String: String] = [
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"spaceBetween": "space-between",
		"spaceAround": "space-around",
		"spaceEvenly": "space-evenly"
	]

	static let overflowValue: [String: String] = [
		"visible": "visible",
		"hidden": "hidden",
		"auto": "auto",
		"scroll": "scroll",
		"clip": "clip"
	]

	static let textAlignValue: [String: String] = [
		"left": "left",
		"center": "center",
		"right": "right",
		"justify": "justify",
		"start": "start",
		"end": "end"
	]

	static let positionValue: [String: String] = [
		"relative": "relative",
		"absolute": "absolute",
		"fixed": "fixed",
		"sticky": "sticky"
	]

	static let fontStyleValue: [String: String] = [
		"normal": "normal",
		"italic": "italic",
		"oblique": "oblique"
	]

	static let userSelectValue: [String: String] = [
		"auto": "auto",
		"none": "none",
		"text": "text",
		"all": "all",
		"contain": "contain"
	]

	static let boxOrientValue: [String: String] = [
		"vertical": "vertical",
		"horizontal": "horizontal"
	]

	static let cursorValue: [String: String] = [
		"auto": "auto",
		"default": "default",
		"pointer": "pointer",
		"text": "text",
		"cell": "cell",
		"crosshair": "crosshair",
		"move": "move",
		"grab": "grab",
		"grabbing": "grabbing",
		"notAllowed": "not-allowed"
	]

	static let touchActionValue: [String: String] = [
		"auto": "auto",
		"none": "none",
		"manipulation": "manipulation",
		"panX": "pan-x",
		"panY": "pan-y",
		"panLeft": "pan-left",
		"panRight": "pan-right",
		"panUp": "pan-up",
		"panDown": "pan-down",
		"pinchZoom": "pinch-zoom"
	]

	static let whiteSpaceValue: [String: String] = [
		"normal": "normal",
		"nowrap": "nowrap",
		"pre": "pre",
		"preWrap": "pre-wrap",
		"preLine": "pre-line",
		"breakSpaces": "break-spaces"
	]

	static let edge: [String: String] = [
		"top": "top",
		"right": "right",
		"bottom": "bottom",
		"left": "left"
	]

	// MARK: round-2 vocabularies

	static let textTransformValue: [String: String] = [
		"none": "none",
		"capitalize": "capitalize",
		"uppercase": "uppercase",
		"lowercase": "lowercase"
	]

	static let boxSizingValue: [String: String] = [
		"contentBox": "content-box",
		"borderBox": "border-box"
	]

	static let fontVariantNumericValue: [String: String] = [
		"normal": "normal",
		"tabularNums": "tabular-nums",
		"liningNums": "lining-nums",
		"oldstyleNums": "oldstyle-nums",
		"slashedZero": "slashed-zero",
		"diagonalFractions": "diagonal-fractions"
	]

	static let wordBreakValue: [String: String] = [
		"normal": "normal",
		"breakAll": "break-all",
		"keepAll": "keep-all",
		"breakWord": "break-word"
	]

	static let overflowWrapValue: [String: String] = [
		"normal": "normal",
		"breakWord": "break-word",
		"anywhere": "anywhere"
	]

	static let textOverflowValue: [String: String] = [
		"clip": "clip",
		"ellipsis": "ellipsis"
	]

	static let textDecorationValue: [String: String] = [
		"none": "none",
		"underline": "underline",
		"lineThrough": "line-through",
		"overline": "overline"
	]

	static let objectFitValue: [String: String] = [
		"contain": "contain",
		"cover": "cover",
		"fill": "fill",
		"none": "none",
		"scaleDown": "scale-down"
	]

	static let pointerEventsValue: [String: String] = [
		"auto": "auto",
		"none": "none"
	]

	static let borderStyleValue: [String: String] = [
		"none": "none",
		"solid": "solid",
		"dashed": "dashed",
		"dotted": "dotted"
	]

	static let placeItemsValue: [String: String] = [
		"normal": "normal",
		"stretch": "stretch",
		"center": "center",
		"start": "start",
		"end": "end"
	]

	static let gridRepeat: [String: String] = [
		"autoFit": "auto-fit",
		"autoFill": "auto-fill"
	]

	static let colorSpace: [String: String] = [
		"srgb": "srgb"
	]

	/// `AppearanceValue`'s case spellings, mirrored from `Style.swift`.
	static let appearanceValue: [String: String] = [
		"none": "none",
		"auto": "auto",
		"textfield": "textfield",
		"menulistButton": "menulist-button"
	]

	/// `ColorSchemeValue`'s case spellings, mirrored from `Style.swift`.
	static let colorSchemeValue: [String: String] = [
		"normal": "normal",
		"light": "light",
		"dark": "dark",
		"lightDark": "light dark"
	]

	/// `CSSProperty`'s name table. `.custom(_:)` carries its own name, and
	/// ``cssProperty(_:)`` reads it from the call rather than from here.
	static let cssProperty: [String: String] = [
		"backgroundColor": "background-color",
		"color": "color",
		"fontSize": "font-size",
		"fontWeight": "font-weight",
		"fontFamily": "font-family",
		"textAlign": "text-align",
		"padding": "padding",
		"margin": "margin",
		"width": "width",
		"height": "height",
		"minWidth": "min-width",
		"minHeight": "min-height",
		"maxWidth": "max-width",
		"display": "display",
		"flex": "flex",
		"flexDirection": "flex-direction",
		"flexWrap": "flex-wrap",
		"border": "border",
		"borderRadius": "border-radius",
		"borderColor": "border-color",
		"boxShadow": "box-shadow",
		"gap": "gap",
		"alignItems": "align-items",
		"placeItems": "place-items",
		"overflow": "overflow",
		"overflowX": "overflow-x",
		"overflowY": "overflow-y",
		"gridTemplateColumns": "grid-template-columns",
		"lineHeight": "line-height",
		"whiteSpace": "white-space",
		"textTransform": "text-transform",
		"letterSpacing": "letter-spacing",
		"boxSizing": "box-sizing",
		"marginTop": "margin-top",
		"marginRight": "margin-right",
		"marginBottom": "margin-bottom",
		"marginLeft": "margin-left",
		"paddingTop": "padding-top",
		"paddingRight": "padding-right",
		"paddingBottom": "padding-bottom",
		"paddingLeft": "padding-left",
		"font": "font",
		"fontVariantNumeric": "font-variant-numeric",
		"wordBreak": "word-break",
		"overflowWrap": "overflow-wrap",
		"textOverflow": "text-overflow",
		"textDecoration": "text-decoration",
		"objectFit": "object-fit",
		"pointerEvents": "pointer-events",
		"aspectRatio": "aspect-ratio",
		"borderCollapse": "border-collapse",
		"resize": "resize",
		"filter": "filter",
		"transition": "transition",
		"backgroundImage": "background-image",
		"outlineOffset": "outline-offset",
		"transform": "transform",
		"opacity": "opacity",
		"background": "background"
	]

	/// the steps `design-system.css` declares as their own `--space-N` custom
	/// property. `Space.writeCSS` emits exactly these as `var(--space-N)` and
	/// every other step as `calc(var(--space-1) * N)`, so the fold mirrors the
	/// one numeric vocabulary instead of the retired named tokens.
	static let spaceSteps: [String: String] = [
		"0": "var(--space-0)",
		"1": "var(--space-1)",
		"2": "var(--space-2)",
		"3": "var(--space-3)",
		"4": "var(--space-4)",
		"5": "var(--space-5)",
		"6": "var(--space-6)",
		"8": "var(--space-8)",
		"10": "var(--space-10)",
		"12": "var(--space-12)",
		"16": "var(--space-16)",
		"20": "var(--space-20)",
		"24": "var(--space-24)"
	]

	static let color: [String: String] = [
		"primary": "var(--color-primary-500)",
		"primarySolid": "var(--color-primary-solid)",
		"onPrimarySolid": "var(--color-on-primary-solid)",
		"text": "var(--color-text)",
		"textMuted": "var(--color-text-muted)",
		"textFaint": "var(--color-text-faint)",
		"onColor": "var(--color-on-color)",
		"border": "var(--color-border)",
		"borderStrong": "var(--color-border-strong)",
		"background": "var(--color-bg)",
		"backgroundRaised": "var(--color-bg-raised)",
		"backgroundInset": "var(--color-bg-inset)",
		"backgroundSubtle": "var(--color-bg-subtle)",
		"success": "var(--color-success)",
		"warning": "var(--color-warning)",
		"danger": "var(--color-danger)",
		"info": "var(--color-info)",
		// the thirteen host-only roles (`ColorToken`'s `#if !hasFeature(Embedded)`
		// cases): every role the host sheet declares, so a host catalog folds.
		"primarySoft": "var(--color-primary-soft)",
		"primaryStrong": "var(--color-primary-strong)",
		"successSoft": "var(--color-success-soft)",
		"successStrong": "var(--color-success-strong)",
		"warningSoft": "var(--color-warning-soft)",
		"warningStrong": "var(--color-warning-strong)",
		"dangerSoft": "var(--color-danger-soft)",
		"dangerStrong": "var(--color-danger-strong)",
		"infoSoft": "var(--color-info-soft)",
		"infoStrong": "var(--color-info-strong)",
		"textSecondary": "var(--color-text-secondary)",
		"white": "var(--color-white)",
		"surface": "var(--color-surface)"
	]

	static let radius: [String: String] = [
		"none": "var(--radius-none)",
		"sm": "var(--radius-sm)",
		"md": "var(--radius-md)",
		"lg": "var(--radius-lg)",
		"xl": "var(--radius-xl)",
		"xxl": "var(--radius-2xl)",
		"full": "var(--radius-full)",
		"button": "var(--radius-button)",
		"input": "var(--radius-input)",
		"card": "var(--radius-card)",
		"elevated": "var(--radius-elevated)"
	]

	static let shadow: [String: String] = [
		"sm": "var(--shadow-sm)",
		"md": "var(--shadow-md)",
		"lg": "var(--shadow-lg)",
		"xl": "var(--shadow-xl)"
	]

	static let fontSize: [String: String] = [
		"xxs": "var(--font-size-2xs)",
		"xs": "var(--font-size-xs)",
		"sm": "var(--font-size-sm)",
		"md": "var(--font-size-md)",
		"base": "var(--font-size-base)",
		"lg": "var(--font-size-lg)",
		"xl": "var(--font-size-xl)",
		"xxl": "var(--font-size-2xl)",
		"xxxl": "var(--font-size-3xl)",
		"huge": "var(--font-size-4xl)",
		"display": "var(--font-size-5xl)"
	]

	static let fontWeight: [String: String] = [
		"normal": "var(--font-weight-normal)",
		"medium": "var(--font-weight-medium)",
		"semibold": "var(--font-weight-semibold)",
		"bold": "var(--font-weight-bold)"
	]

	static let fontFamily: [String: String] = [
		"sans": "var(--font-sans)",
		"mono": "var(--font-mono)",
		"display": "var(--font-display)"
	]
	}

}
