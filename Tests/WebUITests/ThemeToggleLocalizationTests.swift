import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// the theme toggle's labels resolve through `RenderContext.currentStrings`
// (C4 §2.6). the english catalog is the shipped byte baseline; a host catalog
// relabels the group and the three options without moving any markup or
// attribute (C4 §2.5/§2.6).

/// a test localization: a custom catalog/locale/direction composed by the test.
private struct ThemeLocale: LocalizedEnvironment {
	var strings: WebUIStrings
	var locale: String
	var direction: Directionality

	init(strings: WebUIStrings = .english, locale: String = "en", direction: Directionality = .ltr) {
		self.strings = strings
		self.locale = locale
		self.direction = direction
	}
}

private func renderInLocale<V: View>(_ env: LocalizedEnvironment, _ build: () -> V) -> String {
	RenderContext.$current.withValue(RenderContext(router: EventRouter(), localized: env)) {
		build().markup.html
	}
}

@Suite struct ThemeToggleLocalizationTests {

	// MARK: - english defaults

	@Test func defaultEnglishLabelsAreTheShippedLiterals() {
		let strings = WebUIStrings.english
		#expect(strings.theme == "Theme")
		#expect(strings.themeSystem == "System")
		#expect(strings.themeLight == "Light")
		#expect(strings.themeDark == "Dark")
		// outside any render context the toggle renders the english catalog.
		#expect(RenderContext.currentStrings.theme == "Theme")
		let html = WebUIThemeToggle().markup.html
		#expect(html.contains("<div class=\"theme-toggle\" role=\"group\" aria-label=\"Theme\">"))
		#expect(html.contains("data-theme-choice=\"system\" aria-pressed=\"false\">System</button>"))
		#expect(html.contains("data-theme-choice=\"light\" aria-pressed=\"false\">Light</button>"))
		#expect(html.contains("data-theme-choice=\"dark\" aria-pressed=\"false\">Dark</button>"))
	}

	// MARK: - localized labels

	@Test func aLocalizedCatalogRelabelsTheOptionsWithoutMovingBytes() {
		var catalog = WebUIStrings.english
		catalog.theme = "Farbthema"
		catalog.themeSystem = "Systemwahl"
		catalog.themeLight = "Hell"
		catalog.themeDark = "Dunkel"
		let env = ThemeLocale(strings: catalog, locale: "de", direction: .ltr)
		let localized = renderInLocale(env) { WebUIThemeToggle() }
		#expect(localized.contains("aria-label=\"Farbthema\""))
		#expect(localized.contains("data-theme-choice=\"system\" aria-pressed=\"false\">Systemwahl</button>"))
		#expect(localized.contains("data-theme-choice=\"light\" aria-pressed=\"false\">Hell</button>"))
		#expect(localized.contains("data-theme-choice=\"dark\" aria-pressed=\"false\">Dunkel</button>"))
		#expect(!localized.contains(">System<"))
		#expect(!localized.contains(">Light<"))
		#expect(!localized.contains(">Dark<"))
		// swapping the four labels back to english restores the default bytes:
		// no element, attribute, or whitespace moved.
		let defaultHTML = WebUIThemeToggle().markup.html
		let swapped = localized
			.replacingOccurrences(of: "aria-label=\"Farbthema\"", with: "aria-label=\"Theme\"")
			.replacingOccurrences(of: ">Systemwahl<", with: ">System<")
			.replacingOccurrences(of: ">Hell<", with: ">Light<")
			.replacingOccurrences(of: ">Dunkel<", with: ">Dark<")
		#expect(swapped == defaultHTML)
	}

	@Test func theShippedArabicCatalogRendersArabicLabels() {
		let env = ThemeLocale(strings: .arabic, locale: "ar-SA", direction: .rtl)
		let html = renderInLocale(env) { WebUIThemeToggle() }
		#expect(html.contains("aria-label=\"المظهر\""))
		#expect(html.contains("data-theme-choice=\"system\" aria-pressed=\"false\">النظام</button>"))
		#expect(html.contains("data-theme-choice=\"light\" aria-pressed=\"false\">فاتح</button>"))
		#expect(html.contains("data-theme-choice=\"dark\" aria-pressed=\"false\">داكن</button>"))
	}
}
