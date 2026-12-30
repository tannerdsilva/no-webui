import Logging

// MARK: - Typography Tokens

/// one weight of the type scale, from thin to black, with `.custom` for a value the scale does not name.
public enum FontWeight: Sendable {
	case thin
	case light
	case normal
	case medium
	case semibold
	case bold
	case extraBold
	case black
	case custom(String)

	public var rawValue: String {
		switch self {
		case .thin:     return "100"
		case .light:    return "200"
		case .normal:   return "400"
		case .medium:   return "500"
		case .semibold: return "600"
		case .bold:     return "700"
		case .extraBold: return "800"
		case .black:    return "900"
		case .custom(let v): return v
		}
	}
}

/// the horizontal alignment of a text block, as the css values it emits.
public enum TextAlignment: String, Sendable {
	case left = "left"
	case center = "center"
	case right = "right"
	case justify = "justify"
}

// MARK: - Box Model Sides

/// one axis of the box model.
///
/// not named `Axis`: `WebUIDesignSystemCore` already declares a public `Axis`
/// with exactly these two cases, and every consumer that imports both `WebUI`
/// and `WebUIDesignSystem` would then have to qualify every bare `Axis` — the
/// repo's own `StateFamilyTests`/`DeprecatedVocabularyTests` are such files and
/// failed to compile with "ambiguous use of 'Axis'". a second spelling of the
/// same concept is the defect this vocabulary is meant to remove, so the
/// framework's box-model axis carries its own name.
public enum SpacingAxis: Sendable, Hashable, CaseIterable { case horizontal, vertical }

// MARK: - SwiftUI Alignment
//
// the two-axis placement a frame and an overlay take. SwiftUI spells it with
// eight points around a centre; the CSS it lands on has two vocabularies —
// flex alignment (`align-items` across the cross axis, `justify-content` along
// the main one) and absolute insets — so the enum carries both readings and
// neither modifier invents its own.

/// where content sits inside its frame: the eight points around the centre, as SwiftUI names them.
public enum Alignment: Sendable, Hashable, CaseIterable {
	case center
	case top
	case bottom
	case leading
	case trailing
	case topLeading
	case topTrailing
	case bottomLeading
	case bottomTrailing

	/// the flex cross-axis value (`align-items`) for this placement.
	public var alignItems: String {
		switch self {
		case .top, .topLeading, .topTrailing: return "flex-start"
		case .bottom, .bottomLeading, .bottomTrailing: return "flex-end"
		case .center, .leading, .trailing: return "center"
		}
	}

	/// the flex main-axis value (`justify-content`) for this placement.
	public var justifyContent: String {
		switch self {
		case .leading, .topLeading, .bottomLeading: return "flex-start"
		case .trailing, .topTrailing, .bottomTrailing: return "flex-end"
		case .center, .top, .bottom: return "center"
		}
	}
}

// MARK: - SwiftUI typography
//
// the sheet's type scale is one dimensional (`--font-size-2xs` … `--font-size-5xl`)
// and SwiftUI's text styles are eleven named sizes; the mapping below is the
// nearest step on that scale, kept in the enum so a call site names a style and
// the sheet keeps owning the numbers.
//
// | style       | size token        | extra declaration                      |
// | ----------- | ----------------- | -------------------------------------- |
// | largeTitle  | --font-size-5xl   | —                                      |
// | title       | --font-size-4xl   | —                                      |
// | title2      | --font-size-3xl   | —                                      |
// | title3      | --font-size-2xl   | —                                      |
// | headline    | --font-size-xl    | font-weight: var(--font-weight-semibold) |
// | body        | --font-size-base  | —                                      |
// | callout     | --font-size-base  | —                                      |
// | subheadline | --font-size-sm    | —                                      |
// | caption     | --font-size-xs    | —                                      |
// | monospaced  | --font-size-base  | font-family: var(--font-mono)          |
//
// callout and body share a step: the sheet has no size between 1rem and
// 0.875rem, and collapsing them keeps the order (body ≥ callout > subheadline)
// that a reader sees rather than inventing a token the sheet does not define.

/// one of SwiftUI's named text styles, mapped onto the sheet's `--font-size-*` / `--font-weight-*` steps.
public enum TextStyle: Sendable, Hashable, CaseIterable {
	case largeTitle
	case title
	case title2
	case title3
	case headline
	case subheadline
	case body
	case callout
	case caption
	case monospaced

	/// the `--font-size-*` custom property this style renders at.
	public var fontSizeVariable: String {
		switch self {
		case .largeTitle: return "--font-size-5xl"
		case .title: return "--font-size-4xl"
		case .title2: return "--font-size-3xl"
		case .title3: return "--font-size-2xl"
		case .headline: return "--font-size-xl"
		case .subheadline: return "--font-size-sm"
		case .body, .callout, .monospaced: return "--font-size-base"
		case .caption: return "--font-size-xs"
		}
	}

	/// the `--font-weight-*` step this style carries, when it carries one.
	public var fontWeightVariable: String? {
		switch self {
		case .headline: return "--font-weight-semibold"
		default: return nil
		}
	}

	/// the `--font-*` family this style carries, when it is a face rather than a size.
	public var fontFamilyVariable: String? {
		switch self {
		case .monospaced: return "--font-mono"
		default: return nil
		}
	}

	/// the size step as the ``FontSizeToken`` the variable name spells.
	///
	/// the string above and this token are the same step; the token is what a
	/// harvested rule needs, because a declaration takes a typed value.
	public var sizeToken: FontSizeToken {
		switch self {
		case .largeTitle: return .display
		case .title: return .huge
		case .title2: return .xxxl
		case .title3: return .xxl
		case .headline: return .xl
		case .subheadline: return .sm
		case .body, .callout, .monospaced: return .base
		case .caption: return .xs
		}
	}

	/// the weight step this style carries, as the token the variable names.
	public var weightToken: FontWeightToken? {
		switch self {
		case .headline: return .semibold
		default: return nil
		}
	}

	/// the family this style carries, as the token the variable names.
	public var familyToken: FontFamilyToken? {
		switch self {
		case .monospaced: return .mono
		default: return nil
		}
	}
}

// MARK: - Static Single-Token Style Tables
//
// a modifier that takes one token settles exactly one declaration, so the
// `Style` it builds is a function of that token — a constant. each table below
// mints its styles once, at first use: one `Style` per token, its class token
// already folded from the declaration bytes. the modifier returns the stored
// value, so a call allocates no declaration array and runs no hash pass.
//
// a token the table does not cover still settles correctly — an off-scale
// spacing step has no sheet property to pre-fold — it just pays the one-off
// build the table exists to skip.

/// the pre-hashed `Style` for each single-token modifier.
enum SingleTokenStyles {
	/// the thirteen steps `designer/assets/design-system.css` declares
	/// (`--space-0` through `--space-24`) — the scale `Space.isSheetStep` names.
	private static let sheetSpaceSteps: [UInt16] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24]

	/// `padding: var(--space-N);`, one entry per sheet step.
	static let paddings: [Space: Style] = {
		var table: [Space: Style] = [:]
		table.reserveCapacity(sheetSpaceSteps.count)
		for steps in sheetSpaceSteps {
			let space = Space(steps)
			table[space] = Style([.padding(space)])
		}
		return table
	}()

	/// `color: var(--color-…);`, one entry per semantic colour.
	static let foregrounds: [ColorToken: Style] =
		Dictionary(uniqueKeysWithValues: ColorToken.allCases.map { ($0, Style([.color($0)])) })

	/// `background-color: var(--color-…);`, one entry per semantic colour.
	static let backgrounds: [ColorToken: Style] =
		Dictionary(uniqueKeysWithValues: ColorToken.allCases.map { ($0, Style([.backgroundColor($0)])) })

	/// `border-radius: var(--radius-…);`, one entry per sheet radius.
	static let corners: [RadiusToken: Style] =
		Dictionary(uniqueKeysWithValues: RadiusToken.allCases.map { ($0, Style([.cornerRadius($0)])) })

	/// a named text style's size (and weight or family) tokens, one rule.
	static let fonts: [TextStyle: Style] =
		Dictionary(uniqueKeysWithValues: TextStyle.allCases.map { ($0, fontStyle($0)) })

	/// `padding: var(--space-N);` — the pre-folded style for a sheet step.
	static func padding(_ space: Space) -> Style {
		paddings[space] ?? Style([.padding(space)])
	}

	/// `color: var(--color-…);` — the pre-folded style for a colour token.
	static func foreground(_ token: ColorToken) -> Style {
		foregrounds[token] ?? Style([.color(token)])
	}

	/// `background-color: var(--color-…);`
	static func background(_ token: ColorToken) -> Style {
		backgrounds[token] ?? Style([.backgroundColor(token)])
	}

	/// `border-radius: var(--radius-…);`
	static func cornerRadius(_ token: RadiusToken) -> Style {
		corners[token] ?? Style([.cornerRadius(token)])
	}

	/// the rule a named text style settles.
	static func font(_ style: TextStyle) -> Style {
		fonts[style] ?? fontStyle(style)
	}

	/// the declarations a named text style builds from scratch — the table's mint.
	private static func fontStyle(_ style: TextStyle) -> Style {
		var declarations: [StyleDecl] = [.fontSize(style.sizeToken)]
		if let weight = style.weightToken { declarations.append(.fontWeight(weight)) }
		if let family = style.familyToken { declarations.append(.fontFamily(family)) }
		return Style(declarations)
	}
}
