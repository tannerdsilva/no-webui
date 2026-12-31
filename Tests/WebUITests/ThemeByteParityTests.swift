import Testing
import WebUI
import WebUIDesignSystem

// MARK: - theme byte parity

/// The theme sheet is served bytes, so its spelling is pinned here twice:
///
/// - every fixture renders the same text through the string door
///   (``WebUITheme/stylesheet(scope:)``) and the streamed door
///   (``WebUITheme/writeStylesheet(scope:into:)``), which is what keeps the two
///   one implementation rather than two that agree by inspection;
/// - the composite shapes are pinned byte for byte against the spelling the
///   string door emitted before it was re-derived from the streamed bytes, so a
///   whitespace, ordering or separator change fails loudly instead of shipping.
///
/// `ThemeScope` selects `:root` or a `data-scheme` x `data-theme` block; both are
/// covered because the attribute scope is the sheet a theme catalog serves.

// MARK: - fixtures

private enum ParityFixtures {
	static let standard = WebUITheme()

	static let modeDark = WebUITheme(defaultMode: .dark)

	static let tokens = WebUITheme(tokens: [.colorPrimarySolid: "#6c8cff", .colorBg: "#0b0b0f"])

	static let full = WebUITheme(
		palette: ThemePalette(
			tokens: [.colorText: "#111111", .colorBg: "#FFFFFF"],
			customTokens: ["--chat-user-bubble": "#2a2a2e", "--chat-ai-bubble": "var(--color-neutral-900)"]
		),
		dark: ThemePalette(tokens: [.colorBg: "#101014"], customTokens: ["--chat-user-bubble": "#1a1a1e"]),
		defaultMode: .light,
		rules: [
			CSSRule(".user-bubble", [
				.custom(.custom("background"), .authored("var(--chat-user-bubble)")),
				.cornerRadius(.lg),
			]),
			CSSRule(".ai-bubble", [.color(.text)]),
		],
		aliases: [TokenAlias("--bg", .colorBg), TokenAlias("--fg", .colorText)]
	)

	static let darkOnly = WebUITheme(dark: ThemePalette(tokens: [.colorBg: "#000"]))

	static let aliasOnly = WebUITheme(aliases: [TokenAlias("--surface", .colorBg)])

	static let rulesOnly = WebUITheme(rules: [CSSRule(".x", [.custom(.custom("a"), .authored("b"))])])

	static let all: [(name: String, theme: WebUITheme)] = [
		("standard", standard),
		("mode-dark", modeDark),
		("tokens", tokens),
		("full", full),
		("dark-only", darkOnly),
		("alias-only", aliasOnly),
		("rules-only", rulesOnly),
	]
}

private enum ParityCatalog: ThemeCatalog {
	static var all: [any WebUIThemeProvider.Type] { [Alpha.self, Beta.self] }
	static var defaultTheme: any WebUIThemeProvider.Type { Alpha.self }

	struct Alpha: WebUIThemeProvider {
		static let themeID = "alpha"
		static var theme: WebUITheme {
			WebUITheme(
				palette: ThemePalette(
					tokens: [.colorBg: "#FFFFFF", .colorText: "#111111", .colorPrimarySolid: "#7A4F00"],
					customTokens: ["--chat-bubble": "#fafafa"]
				),
				dark: ThemePalette(tokens: [.colorBg: "#101014", .colorText: "#F2F2F2"]),
				defaultMode: .light,
				rules: [CSSRule(".alpha", [.color(.text)])],
				aliases: [TokenAlias("--bg", .colorBg)]
			)
		}
	}

	struct Beta: WebUIThemeProvider {
		static let themeID = "beta"
		static var theme: WebUITheme { WebUITheme(palette: ThemePalette(tokens: [.colorBg: "#000000"])) }
	}
}

// MARK: - the doors agree

@Suite("ThemeByteParity")
struct ThemeByteParityTests {

	private static let scopes: [(name: String, scope: ThemeScope)] = [
		("root", .root),
		("attribute", .attribute(id: "alpha")),
	]

	@Test("the streamed bytes and the string door emit the same css")
	func streamedBytesMatchTheStringDoor() {
		for fixture in ParityFixtures.all {
			for scope in Self.scopes {
				var bytes: [UInt8] = []
				fixture.theme.writeStylesheet(scope: scope.scope, into: &bytes)
				#expect(
					String(decoding: bytes, as: UTF8.self) == fixture.theme.stylesheet(scope: scope.scope),
					"\(fixture.name).\(scope.name) drifted between the two doors"
				)
			}
		}
	}

	@Test("writeCSS is the .root scope of the same sheet")
	func writeCSSIsTheRootScope() {
		for fixture in ParityFixtures.all {
			var bytes: [UInt8] = []
			fixture.theme.writeCSS(into: &bytes)
			#expect(String(decoding: bytes, as: UTF8.self) == fixture.theme.stylesheet(scope: .root))
		}
	}

	@Test("an empty theme streams no bytes at all")
	func standardStreamsNothing() {
		for scope in Self.scopes {
			var bytes: [UInt8] = []
			WebUITheme.standard.writeStylesheet(scope: scope.scope, into: &bytes)
			#expect(bytes.isEmpty, "a .standard theme must contribute no \(scope.name) bytes")
		}
	}

	@Test("a streamed sheet appends to the caller's buffer, never replacing it")
	func streamingAppends() {
		var bytes: [UInt8] = Array("<style>".utf8)
		ParityFixtures.tokens.writeStylesheet(into: &bytes)
		#expect(String(decoding: bytes, as: UTF8.self) == "<style>" + ParityFixtures.tokens.stylesheet())
	}

	@Test("the root sheet is byte-stable")
	func rootSheetBytes() {
		#expect(ParityFixtures.full.stylesheet() == rootGolden)
	}

	@Test("the attribute-scoped sheet is byte-stable")
	func attributeSheetBytes() {
		#expect(ParityFixtures.full.stylesheet(scope: .attribute(id: "alpha")) == attributeGolden)
	}

	@Test("a catalog renders one scoped sheet, byte for byte")
	func catalogSheetBytes() {
		#expect(ParityCatalog.stylesheet() == catalogGolden)
	}

	@Test("compression .none is the 15.0.0 sheet and .minified is minifyCSS of it")
	func compressionParity() {
		for fixture in ParityFixtures.all {
			for scope in Self.scopes {
				let authored = fixture.theme.stylesheet(scope: scope.scope)
				#expect(fixture.theme.stylesheet(scope: scope.scope, compression: .none) == authored)
				#expect(fixture.theme.stylesheet(scope: scope.scope, compression: .minified) == minifyCSS(authored))
				let folded = fixture.theme.stylesheet(scope: scope.scope, compression: .lightDark)
				#expect(ProseGuard.findings(in: folded, language: .css).isEmpty)
				#expect(folded == fixture.theme.stylesheet(scope: scope.scope, compression: .lightDark))
			}
		}
	}
}

// MARK: - the document assembly

/// the document joins the parts with a blank line; the streamed block a
/// `WebUIDocument` builds must therefore equal the part list it replaced.
@Suite("ThemeByteParity(WebUIDocument)")
struct ThemeByteParityDocumentTests {

	/// the css inside the page's single `<style>` element.
	private static func styleBlock(_ html: String) -> String? {
		guard let open = html.range(of: "<style>\n"), let close = html.range(of: "\n</style>") else {
			return nil
		}
		return String(html[open.upperBound..<close.lowerBound])
	}

	@Test("an inlined page joins the design sheet, the harvest and the theme")
	func inlinedPageJoinsInOrder() {
		let document = WebUIDocument(
			body: Div { Text("x") }.padding(4),
			title: "parity",
			includeRuntime: false,
			theme: ParityFixtures.full,
			stylesheetURL: nil
		)
		let html = document.markup.html
		let compiled = document.harvestedManifest.compiledStyles.css
		#expect(!compiled.isEmpty, "the walk harvested no styles, so this page proves nothing")
		let expected = [WebUIDocument.minifiedDesignStyles, compiled, ParityFixtures.full.stylesheet()]
			.joined(separator: "\n\n")
		let block = Self.styleBlock(html)
		#expect(block != nil, "the page carries no style block")
		#expect(block == expected, "the inline sheet block drifted from the part join")
	}

	@Test("a linked page joins the harvest and the theme")
	func linkedPageJoinsHarvestAndTheme() {
		let document = WebUIDocument(
			body: Div { Text("x") }.padding(4),
			title: "parity",
			includeRuntime: false,
			theme: ParityFixtures.full
		)
		let html = document.markup.html
		let compiled = document.harvestedManifest.compiledStyles.css
		#expect(!compiled.isEmpty)
		let expected = [compiled, ParityFixtures.full.stylesheet()].joined(separator: "\n\n")
		#expect(Self.styleBlock(html) == expected, "the linked page's inline block drifted from the part join")
	}

	@Test("a linked theme sheet keeps the theme bytes out of the page")
	func linkedThemeSheetIsNotInlined() {
		let document = WebUIDocument(
			body: Div { Text("x") }.padding(4),
			title: "parity",
			includeRuntime: false,
			theme: ParityFixtures.full,
			themeStylesheetURL: "/__assets/theme.abc"
		)
		let html = document.markup.html
		#expect(!html.contains("--chat-user-bubble: #2a2a2e;"), "the theme rode the page it linked")
		#expect(Self.styleBlock(html) == document.harvestedManifest.compiledStyles.css)
	}

	@Test("a standard theme leaves the page's css untouched")
	func standardThemeAddsNoBytes() {
		let plain = WebUIDocument(
			body: Div { Text("x") }.padding(4),
			title: "parity",
			includeRuntime: false,
			stylesheetURL: nil
		)
		let themed = WebUIDocument(
			body: Div { Text("x") }.padding(4),
			title: "parity",
			includeRuntime: false,
			theme: .standard,
			stylesheetURL: nil
		)
		#expect(Self.styleBlock(plain.markup.html) == Self.styleBlock(themed.markup.html))
		#expect(Self.styleBlock(plain.markup.html)?.hasSuffix("\n\n" + plain.harvestedManifest.compiledStyles.css) == true)
	}
}

// MARK: - goldens
//
// captured from the string door before it was re-derived from the streamed
// bytes; the literals sit at the left margin so the raw string carries them
// unchanged.
//
// the `.root` golden carries the dual dark selector (C4 §2.1): an explicit
// `:root[data-theme="dark"]` block and a `@media (prefers-color-scheme: dark)`
// pass scoped to `:root:not([data-theme="light"])`, both carrying the dark
// palette alone.

private let rootGolden = #"""
:root {
  color-scheme: light;
  --color-bg: #FFFFFF;
  --color-text: #111111;
  --chat-ai-bubble: var(--color-neutral-900);
  --chat-user-bubble: #2a2a2e;
  --bg: var(--color-bg);
  --fg: var(--color-text);
}

:root[data-theme="dark"] {
  --color-bg: #101014;
  --chat-user-bubble: #1a1a1e;
}

@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --color-bg: #101014;
    --chat-user-bubble: #1a1a1e;
  }
}

.user-bubble {
  background: var(--chat-user-bubble);
  border-radius: var(--radius-lg);
}

.ai-bubble {
  color: var(--color-text);
}
"""#

private let attributeGolden = #"""
:root[data-scheme="alpha"][data-theme="light"] {
  color-scheme: light;
  --color-bg: #FFFFFF;
  --color-text: #111111;
  --chat-ai-bubble: var(--color-neutral-900);
  --chat-user-bubble: #2a2a2e;
  --bg: var(--color-bg);
  --fg: var(--color-text);
}

:root[data-scheme="alpha"][data-theme="system"] {
  color-scheme: light;
  --color-bg: #FFFFFF;
  --color-text: #111111;
  --chat-ai-bubble: var(--color-neutral-900);
  --chat-user-bubble: #2a2a2e;
  --bg: var(--color-bg);
  --fg: var(--color-text);
}

:root[data-scheme="alpha"][data-theme="dark"] {
  color-scheme: dark;
  --color-bg: #101014;
  --chat-user-bubble: #1a1a1e;
  --bg: var(--color-bg);
  --fg: var(--color-text);
}

@media (prefers-color-scheme: dark) {
  :root[data-scheme="alpha"][data-theme="system"] {
    color-scheme: dark;
    --color-bg: #101014;
    --chat-user-bubble: #1a1a1e;
    --bg: var(--color-bg);
    --fg: var(--color-text);
  }
}

.user-bubble {
  background: var(--chat-user-bubble);
  border-radius: var(--radius-lg);
}

.ai-bubble {
  color: var(--color-text);
}
"""#

private let catalogGolden = #"""
:root[data-scheme="alpha"][data-theme="light"] {
  color-scheme: light;
  --color-bg: #FFFFFF;
  --color-primary-solid: #7A4F00;
  --color-text: #111111;
  --chat-bubble: #fafafa;
  --bg: var(--color-bg);
}

:root[data-scheme="alpha"][data-theme="system"] {
  color-scheme: light;
  --color-bg: #FFFFFF;
  --color-primary-solid: #7A4F00;
  --color-text: #111111;
  --chat-bubble: #fafafa;
  --bg: var(--color-bg);
}

:root[data-scheme="alpha"][data-theme="dark"] {
  color-scheme: dark;
  --color-bg: #101014;
  --color-text: #F2F2F2;
  --bg: var(--color-bg);
}

@media (prefers-color-scheme: dark) {
  :root[data-scheme="alpha"][data-theme="system"] {
    color-scheme: dark;
    --color-bg: #101014;
    --color-text: #F2F2F2;
    --bg: var(--color-bg);
  }
}

.alpha {
  color: var(--color-text);
}

:root[data-scheme="beta"][data-theme="light"] {
  --color-bg: #000000;
}

:root[data-scheme="beta"][data-theme="system"] {
  --color-bg: #000000;
}
"""#
