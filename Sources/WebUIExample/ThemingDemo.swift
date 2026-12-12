import WebUI
import WebUIDesignSystem

// W5.4 — the theming demo. three design tokens overridden through the typed
// path (`.overriding([...])`, W5.1), one host-defined component with its own
// `StyleSheet` in the `host` layer (W5.3), and the same demo page shipped in
// both themes. the whole demo is this file plus three routes in main.swift:
// zero edits to `designer/assets/design-system.css`, zero `!important`.
//
// the browser gate (designer/theme-default-probe.mjs) proves all of it on
// computed style, against `/theme-default` as the control.

// MARK: - the three typed token overrides (a)

/// the demo's theme: exactly THREE design tokens, moved through the typed
/// `.overriding([...])` path — never by hand-written css. light and dark
/// override the SAME three token names to different values, so "three
/// tokens" stays true while the demo ships both themes. every other token
/// keeps the framework's value (the gate's control asserts that).
enum ThemeDemoTokens {
	/// a teal accent replaces the framework's indigo; a warm paper canvas;
	/// hairline borders warmed to match.
	static let light = DefaultDesignTheme.overriding([
		.colorPrimarySolid: "#0d9488",
		.colorBg: "#faf9f7",
		.colorBorder: "#e7e2da",
	], mode: .light)

	/// the same three names, tuned for a dark canvas.
	static let dark = DefaultDesignTheme.overriding([
		.colorPrimarySolid: "#2dd4bf",
		.colorBg: "#0b1120",
		.colorBorder: "#334155",
	], mode: .dark)
}

// MARK: - the demo's identity vocabulary

/// every dom region the demo page renders, one declaration per element the
/// theme gate measures.
///
/// the id an element ships is its minted token (`i-<8 base36>`); the readable
/// name the gate selects by is the matching ``ThemeHook``.
@IDScope
enum ThemeRegion {
	/// the host component's frame.
	case callout
	/// the card under it.
	case card
	/// the primary button.
	case button
	/// the theme label.
	case mode
}

/// the readable `data-testid` names the theme gate measures.
///
/// the callout and its title keep the legacy spellings as hooks, so the gate's
/// selector stays readable while the ids stay minted.
enum ThemeHook: String, TestHook {
	/// the host component's frame.
	case callout = "theme-callout"
	/// its title.
	case calloutTitle = "theme-callout-title"
	/// the primary button.
	case button = "theme-button"
	/// the card under it.
	case card = "theme-card"
	/// the theme label.
	case mode = "theme-mode"
}

// MARK: - the demo's class vocabulary

/// the demo's class tokens.
///
/// neither the design sheet nor the generated `SheetClass` catalog declares
/// them, so they are named once here and referenced by token: the callout's
/// three are the selectors ``ThemeDemoStyle/sheet`` styles, and the shell's
/// four are the page's own rules (``ThemeDemoShell``).
enum ThemeDemoClass: String, Sendable, CSSClass {
	/// the page banner: a markup hook the page's own rules never style.
	case header = "theme-demo__header"
	/// the host component's frame.
	case callout = "theme-callout"
	/// its title.
	case calloutTitle = "theme-callout__title"
	/// its body copy.
	case calloutBody = "theme-callout__body"
}

// MARK: - the host component (b)

/// the demo's one custom component: a callout banner. a plain `View` on the
/// markup side; its look comes entirely from ``ThemeDemoStyle/sheet`` — a
/// host-layer ``StyleSheet`` using the W5.3 public artifact — and it reads
/// the theme through the SAME `var(--...)` tokens the framework components
/// read, so the three overrides restyle it for free, in both themes.
struct ThemeDemoCallout: View {
	let title: String
	let text: String

	func render(into buffer: inout HTMLBuffer) {
		// `role="note"` has no `AriaRole` case, so it rides the audited custom
		// door; the three classes are the sheet's selectors, by token.
		Element(.aside, [
			.class(ClassName(ThemeDemoClass.callout)),
			.id(ThemeRegion.callout),
			.testHook(ThemeHook.callout),
			.custom(name: "role", value: "note"),
		]) {
			Element(.h2, [
				.class(ClassName(ThemeDemoClass.calloutTitle)),
				.testHook(ThemeHook.calloutTitle),
			]) { Text(title) }
			Element(.p, [.class(ClassName(ThemeDemoClass.calloutBody))]) { Text(text) }
		}.render(into: &buffer)
	}
}

// MARK: - the host StyleSheet (b)

/// the callout's own sheet: `.host` layer, so it wins the cascade over the
/// framework by origin — equal-or-lower specificity, zero `!important` —
/// exactly the guarantee a framework component gets. geometry is owned here
/// (the 3px border, the radius); anything that should follow the theme is a
/// `var(--...)` reference.
enum ThemeDemoStyle {
	static let sheet = StyleSheet(name: "theme-demo-callout", layer: .host) {
		CSSRule(".theme-callout", [
			CSSDeclaration("background", "var(--color-bg-raised, #ffffff)"),
			CSSDeclaration("border", "3px solid var(--color-primary-solid)"),
			CSSDeclaration("border-radius", "var(--radius-xl)"),
			CSSDeclaration("padding", "var(--space-4)"),
		])
		CSSRule(".theme-callout__title", [
			CSSDeclaration("color", "var(--color-primary-solid)"),
			CSSDeclaration("font-size", "var(--font-size-lg)"),
			CSSDeclaration("margin", "0 0 var(--space-2)"),
		])
		CSSRule(".theme-callout__body", [
			CSSDeclaration("margin", "0"),
			CSSDeclaration("color", "var(--color-text-secondary)"),
		])
	}
}

// MARK: - the demo page's shell (c)

/// the demo page's own shell: four rules the design sheet does not declare.
///
/// the page scopes them as `Style` values, so the class token on each element
/// and the rule in the document's `@layer host` block arrive together. the
/// declarations are the ones the page-scoped css string carried, in order, and
/// every one is token-referencing and `!important`-free like every other demo
/// byte.
enum ThemeDemoShell: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [page, headerText, tokens, row] }

	/// the page frame: the same column as every other demo, a narrower measure.
	static let page = Style(decls(
		.maxWidth(.px(960)),
		.raw(.margin, "0 auto"),
		.padding(.eight),
		.display(.flex),
		.raw(.flexDirection, "column"),
		.raw(.gap, "var(--space-5)")
	))

	/// the banner's caption.
	static let headerText = Style(decls(
		.color(.textMuted),
		.margin(.zero)
	))

	/// the token list under the card.
	static let tokens = Style(decls(
		.raw(.fontFamily, "var(--font-mono)"),
		.fontSize(.sm),
		.raw(.color, "var(--color-text-secondary)")
	))

	/// the button row.
	static let row = Style(decls(
		.display(.flex),
		.alignItems(.center),
		.raw(.gap, "var(--space-3)")
	))
}

/// the declarations of one style — the audited `StyleDecl/raw(_:_:)` door, as an
/// array element. every value is a literal in this file, so a dropped
/// declaration is a mistake here rather than a caller's input.
private func decls(_ entries: StyleDecl?...) -> [StyleDecl] {
	entries.compactMap { $0 }
}

// MARK: - the demo pages (c)

/// the theming demo page: the same body served under three themes, so the
/// only variable between routes is the `WebUIDocument`'s `theme`.
enum ThemeDemo {
	/// the label each route renders so the gate can tell which theme is
	/// which — the `data-testid` hooks it measures (`theme-callout`,
	/// `theme-button`, `theme-card`) are identical on every route.
	static func body(label: String) -> ViewNode {
		Div {
			Header(class: ClassName(ThemeDemoClass.header)) {
				Heading("The theming demo", level: .h1)
				Paragraph("three tokens overridden via .overriding([...]) and one host component with its own StyleSheet — the same page in both themes, plus the unthemed default.")
					.styled(ThemeDemoShell.headerText)
			}
			ThemeDemoCallout(
				title: "a host component, styled by its own StyleSheet",
				text: "this callout is a View with no inline styles: the border, radius, padding and title colour all come from the host layer — and the border and title read --color-primary-solid, so the theme overrides restyle it for free."
			)
			WebUICard(elevation: .outlined, id: ThemeRegion.card, title: "what the theme moved") {
				Div {
					Text("--color-primary-solid · --color-bg · --color-border — nothing else changed.")
				}
				.styled(ThemeDemoShell.tokens)
			}
			.testHook(ThemeHook.card)
			Div {
				Button("primary button", id: ThemeRegion.button, type: .button)
					.buttonStyle(.primary)
					.testHook(ThemeHook.button)
				Span { Text("this page ships theme: ") }
				Span { Element(.strong, [.id(ThemeRegion.mode), .testHook(ThemeHook.mode)]) { Text(label) } }
			}
			.styled(ThemeDemoShell.row)
		}
		.styled(ThemeDemoShell.page)
		.styleScope(ThemeDemoShell.self)
	}

	/// one demo page under one theme. `nil` is `.standard` — a host that
	/// never themes gets exactly the framework's own look (the gate's
	/// control), because an empty theme renders nothing.
	static func document(mode: ThemeMode?) -> WebUIDocument {
		let theme: WebUITheme
		let label: String
		switch mode {
			case .light?:
				theme = ThemeDemoTokens.light.webUITheme()
				label = "light"
			case .dark?:
				theme = ThemeDemoTokens.dark.webUITheme()
				label = "dark"
			default:
				theme = .standard
				label = "default (never themed)"
		}
		return WebUIDocument(
			body: body(label: label),
			title: "Theming demo · " + label,
			theme: theme,
			styleSheets: [ThemeDemoStyle.sheet]
		)
	}
}
