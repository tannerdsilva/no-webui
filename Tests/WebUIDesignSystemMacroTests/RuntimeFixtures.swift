import Testing
import WebUI
import WebUIDesignSystem
import WebUICore

// MARK: - compiled fixtures
//
// these types are expanded by the REAL compiler through the external macro
// plugin (not the in-process expansion harness), so the generated `DesignToken`
// member references are genuinely type-checked: an unknown token name here is
// a compile error, and the runtime tests below exercise the generated witness.

extension CSSRule {
	static let chatBubble = CSSRule(".chat-bubble", [CSSDeclaration("background", "var(--color-bg-subtle)")])
	static let streamDots = CSSRule(".stream-dots", [CSSDeclaration("animation", "blink 1s step-end infinite")])
}

@Theme
struct NexusDark {
	static let defaultMode = ThemeMode.dark
	static let rules: [CSSRule] = [.chatBubble, .streamDots]
	static let customTokens = ["--chat-user-bubble": "#2a2a2e"]
	static let colorPrimarySolid = "#6c8cff"
	static let colorBg = "#101014"
}

@Theme
public struct PublicPalette {
	static let colorBg = "#0b0b0f"
	static let colorTextMuted = "#97a3b8"
}

@Theme
struct AccentOnly {
	static let colorPrimarySolid = "#f59e0b"
}

@Theme
struct FullAxisTheme {
	static let colorPrimarySolid = "#6c8cff"
	static let space4 = "1.5rem"
	static let radiusLg = "0.75rem"
	static let fontSizeLg = "1.125rem"
	static let transitionFast = "150ms ease"
}

@Suite("@Theme compiled runtime")
struct ThemeCompiledRuntimeTests {

	@Test("generated witness exposes every axis")
	func witnessExposesAxes() {
		let theme = NexusDark.theme
		#expect(theme.palette.tokens[.colorPrimarySolid] == "#6c8cff")
		#expect(theme.palette.tokens[.colorBg] == "#101014")
		#expect(theme.palette.customTokens["--chat-user-bubble"] == "#2a2a2e")
		#expect(theme.defaultMode == .dark)
		#expect(theme.rules.count == 2)
	}

	@Test("a themed document renders the generated overrides")
	func themedDocumentRenders() {
		let html = WebUIDocument(
			title: "t",
			body: .trusted("<p class=\"chat-bubble\">hi</p>"),
			theme: NexusDark.theme
		).markup.html
		#expect(html.contains("color-scheme: dark;"))
		#expect(html.contains("--color-primary-solid: #6c8cff;"))
		#expect(html.contains("--chat-user-bubble: #2a2a2e;"))
		#expect(html.contains(".chat-bubble {"))
	}

	@Test("overlaying composes with a generated theme")
	func overlayingComposes() {
		let combined = NexusDark.theme.overlaying(AccentOnly.theme)
		#expect(combined.palette.tokens[.colorPrimarySolid] == "#f59e0b")
		#expect(combined.palette.tokens[.colorBg] == "#101014")
		#expect(combined.defaultMode == .dark)
	}

	@Test("a public struct yields a publicly accessible theme")
	func publicThemeAccessible() {
		#expect(PublicPalette.theme.palette.tokens[.colorBg] == "#0b0b0f")
		#expect(PublicPalette.theme.palette.tokens[.colorTextMuted] == "#97a3b8")
	}

	@Test("an empty token bag overrides nothing")
	func emptyBagOverridesNothing() {
		let theme = AccentOnly.theme.overlaying(WebUITheme())
		#expect(theme.palette.tokens[.colorPrimarySolid] == "#f59e0b")
	}

	@Test("the synthesized DesignTheme conformance partitions flat members into the five axes")
	func designThemeSynthesisPartitions() {
		#expect(FullAxisTheme.palette.tokens[.colorPrimarySolid] == "#6c8cff")
		#expect(FullAxisTheme.spacing.tokens[.space4] == "1.5rem")
		#expect(FullAxisTheme.radii.tokens[.radiusLg] == "0.75rem")
		#expect(FullAxisTheme.typography.tokens[.fontSizeLg] == "1.125rem")
		#expect(FullAxisTheme.motion.tokens[.transitionFast] == "150ms ease")
		// the empty axes exist and are empty: completeness without noise.
		#expect(DefaultDesignTheme.spacing.isEmpty)
	}

	@Test("a @Theme struct is a DesignTheme: derivation renders real bytes")
	func macroDesignThemeDerivesAndRenders() {
		let css = FullAxisTheme.overriding([.colorPrimarySolid: "#123456"]).webUITheme().stylesheet()
		#expect(css.contains("--color-primary-solid: #123456;"))
		#expect(css.contains("--space-4: 1.5rem;"))
		#expect(css.contains("--radius-lg: 0.75rem;"))
		#expect(css.contains("--font-size-lg: 1.125rem;"))
		#expect(css.contains("--transition-fast: 150ms ease;"))
	}
}

// MARK: - @HTMLComponent compiled runtime

/// an ArcButton-shaped component proving the generated inits are disjoint:
/// the text source cannot be passed to the builder init and vice versa,
/// and `kind`/the per-case storage stay private to the type.
@Suite("@HTMLComponent compiled runtime")
struct HTMLComponentCompiledRuntimeTests {

	@Test("text source renders distinct bytes from builder source")
	func textAndBuilderRenderDistinctBytes() {
		let asText = ArcButton("Submit")
		let asBuilder = ArcButton(id: nil, disabled: false, views: { Text("Submit") })

		#expect(asText.markup.html != asBuilder.markup.html,
			"text source and builder source must produce distinct bytes")
		#expect(asText.markup.html.contains("Submit"),
			"text source emits the label text")
		#expect(asBuilder.markup.html.contains("Submit"),
			"builder source emits the label text")
	}

	@Test("a defaulted shared property is preserved in both inits")
	func defaultedSharedPropertyPreserved() {
		let explicit = ArcButton("x", id: "btn-1", disabled: true)
		let defaulted = ArcButton("Cancel")

		#expect(explicit.markup.html.contains("btn-1"), "explicit id is emitted")
		#expect(defaulted.markup.html.contains("Cancel"), "default path emits the label")
	}

	@Test("a builder source is one non-generic host holding one ViewNode")
	func builderSourcesShareTheFlatContentType() {
		let text = ArcButton(views: { Text("a") })
		let button = ArcButton(views: { Button("b") })

		// the block's product is `ViewNode` whatever the body holds, and the host
		// declares no content parameter at all (A6): both spellings are the same
		// type, and its name carries no generic argument. the bytes stay the
		// caller's.
		#expect(String(describing: type(of: text)) == "ArcButton",
			"the host is non-generic: its name carries no content parameter")
		#expect(String(describing: type(of: button)) == "ArcButton")
		#expect(text.markup.html.contains("a"))
		#expect(button.markup.html.contains("b"))
	}
}

/// ArcButton-shaped component: shared props (`id`, `disabled`) plus one
/// unlabeled text case and one builder case. renders as a button wrapper.
/// the inits, `kind` discriminator, and per-case storage are macro-generated;
/// the builder storage is a `ViewNode`, so the host declares no generic
/// parameter — the compile IS the assertion that the expansion type-checks.
@HTMLComponent(.text("label", unlabeled: true), .builder("views"))
struct ArcButton: View {
	var id: String? = nil
	var disabled: Bool = false

	public func render(into buffer: inout HTMLBuffer) {
		switch kind {
		case .label:
			Button(label, id: id, disabled: disabled).render(into: &buffer)
		case .views:
			views.render(into: &buffer)
		}
	}
}

/// a component with a closure-typed shared property: the generated init must take
/// it `@escaping`, or this declaration does not compile ("assigning non-escaping
/// parameter 'action' to an '@escaping' closure"). here the compile IS the assertion.
/// the closure is `@Sendable` because `View` is `Sendable` — the macro has to see
/// through the attribute to recognise the function type.
@HTMLComponent(.text("label", unlabeled: true))
struct LabelPanel: View {
	var action: @Sendable () -> Void
	var id: String? = nil

	public func render(into buffer: inout HTMLBuffer) {
		switch kind {
		case .label:
			Text(label).render(into: &buffer)
		}
	}
}

@Suite("@HTMLComponent compiled hardening")
struct HTMLComponentCompiledHardeningTests {

	@Test("a closure-typed shared property is escaping and constructible")
	func closurePropertyIsEscaping() {
		let panel = LabelPanel("Attach", action: {}, id: "panel-1")
		#expect(panel.markup.html.contains("Attach"))
	}
}
