import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// MARK: - content-addressed theme sheets
//
// The theme used to be inlined into every page, so it rode every navigation and grew with the
// scheme count (the plan's B7). Serving it from a content-addressed url is what makes it
// cacheable — and the address is computed from the bytes, so the url a page links and the url a
// server serves cannot disagree.

private let palette = ThemePalette(tokens: [.colorBg: "#FFFFFF"])
private let aTheme = WebUITheme(palette: palette)
private let otherTheme = WebUITheme(palette: ThemePalette(tokens: [.colorBg: "#000000"]))

private enum SampleTheme: DesignTheme {
	static var palette: ThemePalette {
		ThemePalette(tokens: [.colorBg: "#FFFFFF", .colorText: "#111111"])
	}
	static var spacing: TokenOverrides { .empty }
	static var radii: TokenOverrides { .empty }
	static var typography: TokenOverrides { .empty }
	static var motion: TokenOverrides { .empty }
}

private let lightDarkPairTheme = WebUITheme(
	palette: ThemePalette(
		tokens: [.colorBg: "#FFFFFF", .colorText: "#111111"],
		customTokens: ["--font-sans": "Inter, sans-serif"]
	),
	dark: ThemePalette(
		tokens: [.colorBg: "#101014", .colorText: "#F2F2F2"],
		customTokens: ["--font-sans": "Inter, serif"]
	),
	defaultMode: .light
)

private enum SheetCatalog: ThemeCatalog {
	static var all: [any WebUIThemeProvider.Type] { [One.self] }
	static var defaultTheme: any WebUIThemeProvider.Type { One.self }
	struct One: WebUIThemeProvider {
		static let themeID = "one"
		static var theme: WebUITheme { aTheme }
	}
}

@Suite("ThemeSheet")
struct ThemeSheetTests {

	@Test("the url is content-addressed: stable for the same bytes, new for new bytes")
	func contentAddress() {
		let a = ThemeSheet(css: aTheme.stylesheet(scope: .attribute(id: "x")))
		let b = ThemeSheet(css: aTheme.stylesheet(scope: .attribute(id: "x")))
		let c = ThemeSheet(css: otherTheme.stylesheet(scope: .attribute(id: "x")))
		#expect(a.url == b.url, "identical bytes must address identically")
		#expect(a.url != c.url, "a rebuilt sheet must be a NEW url, or a cache can never be invalidated")
		#expect(a.url.hasPrefix("/__assets/theme."))
	}

	@Test("renders a catalog, and reports emptiness")
	func rendersCatalog() {
		let sheet = ThemeSheet(catalog: SheetCatalog.self)
		#expect(!sheet.isEmpty)
		#expect(sheet.css.contains(#"[data-scheme="one"]"#))
		#expect(ThemeSheet(css: "").isEmpty)
	}

	@Test("the document LINKS the sheet instead of inlining it")
	func documentLinks() {
		let sheet = ThemeSheet(css: "/*x*/")
		let html = WebUIDocument(
			title: "t", body: { Raw(.trusted("<p>x</p>")) }, theme: aTheme, themeStylesheetURL: sheet.url
		).markup.html
		#expect(html.contains("href=\"\(sheet.url)\"") || html.contains(sheet.url))
		// nothing from the theme is inlined: that is the whole point of linking it.
		#expect(!html.contains("--color-bg: #FFFFFF;"),
			"a linked theme sheet must not also be inlined")
	}

	@Test("without a url the theme is still inlined — unchanged behaviour")
	func inlineRemains() {
		let html = WebUIDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }, theme: aTheme).markup.html
		#expect(html.contains("--color-bg: #FFFFFF;"))
	}

	@Test("the theme link comes AFTER the base sheet link, or the base would win")
	func linkOrder() {
		let sheet = ThemeSheet(css: "/*x*/")
		let html = WebUIDocument(
			title: "t", body: { Raw(.trusted("<p>x</p>")) }, theme: aTheme, themeStylesheetURL: sheet.url
		).markup.html
		guard let base = html.range(of: "href=\"\(DesignSystemAssets.stylesheetURL)\""),
			  let theme = html.range(of: sheet.url) else {
			Issue.record("both links must be present"); return
		}
		#expect(base.lowerBound < theme.lowerBound)
	}

	// MARK: - ThemeSheetCompression

	@Test("light-dark compression folds token pairs into one root block and ships zero comments")
	func lightDarkCompression() {
		let sheet = ThemeSheet(theme: lightDarkPairTheme, compression: .lightDark)
		#expect(sheet.css.hasPrefix(":root{color-scheme:light dark;"), "got: \(sheet.css)")
		#expect(sheet.css.contains("--color-bg:light-dark(#FFFFFF,#101014)"), "got: \(sheet.css)")
		#expect(sheet.css.contains("--color-text:light-dark(#111111,#F2F2F2)"), "got: \(sheet.css)")
		#expect(ProseGuard.findings(in: sheet.css, language: .css).isEmpty)
	}

	@Test("light-dark compression falls back cleanly on comma-containing values")
	func lightDarkCommaFallback() {
		let sheet = ThemeSheet(theme: lightDarkPairTheme, compression: .lightDark)
		#expect(!sheet.css.contains("light-dark(Inter"), "a comma value must not be folded into light-dark(): \(sheet.css)")
		#expect(sheet.css.contains("--font-sans:Inter, sans-serif"), "got: \(sheet.css)")
		let darkMedia = sheet.css.range(of: "@media (prefers-color-scheme:dark)")
		#expect(darkMedia != nil, "the unfurlable dark pair must ride the dark media pass: \(sheet.css)")
		if let darkMedia {
			let tail = String(sheet.css[darkMedia.upperBound...])
			#expect(tail.contains("--font-sans:Inter, serif"), "got: \(tail)")
		}
		#expect(ProseGuard.findings(in: sheet.css, language: .css).isEmpty)
	}

	@Test("a DesignTheme sheet renders light-dark() without a dark palette and keeps .none byte-identical")
	func themeInitCompression() {
		let folded = ThemeSheet(theme: SampleTheme.self, mode: .light, compression: .lightDark)
		#expect(folded.css.contains(":root{color-scheme:light dark;"), "got: \(folded.css)")
		#expect(folded.css.contains("--color-bg:#FFFFFF"), "got: \(folded.css)")
		#expect(ProseGuard.findings(in: folded.css, language: .css).isEmpty)

		let authored = ThemeSheet(theme: SampleTheme.self, mode: .light, compression: .none)
		let legacy = ThemeSheet(css: WebUITheme(mode: .light, theme: SampleTheme.self).stylesheet())
		#expect(authored.css == legacy.css, ".none must stay the 15.0.0 spelling")
		#expect(authored.url == legacy.url)
	}

	@Test("minified compression is the authored sheet through minifyCSS")
	func minifiedCompression() {
		let authored = ThemeSheet(theme: lightDarkPairTheme, compression: .none)
		let minified = ThemeSheet(theme: lightDarkPairTheme, compression: .minified)
		#expect(minified.css == minifyCSS(authored.css))
		#expect(minified.css.count < authored.css.count)
	}
}
