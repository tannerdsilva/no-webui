import Testing
import WebUI
import WebUIDesignSystem

// C4 §2.4: a `WebUIDocument` threads `scheme` and the resolved theme mode onto
// `<html>` (`data-scheme` / `data-theme`), and binds its localization fields
// (`strings` / `locale` / `direction` / `dir`) into the body walk through
// `RenderContext.documentLocalized` plus `RenderContext.current?.adopt(_:)`.

/// a primitive view: its bytes are written during the document's render walk,
/// so it observes the document-level localization binding.
private struct LocalizedProbe: View {
	func render(into buffer: inout HTMLBuffer) {
		let strings = RenderContext.currentStrings
		let bound = RenderContext.documentLocalized
		buffer.append(
			"<probe data-dismiss=\"\(strings.dismiss)\" data-locale=\"\(bound?.locale ?? "ambient")\" data-direction=\"\(bound?.direction.rawValue ?? "ambient")\"></probe>"
		)
	}
}

/// the `<html …>` open tag of a rendered document.
private func htmlOpenTag(_ html: String) -> String {
	guard let start = html.range(of: "<html"),
		  let end = html.range(of: ">", range: start.upperBound..<html.endIndex)
	else { return "" }
	return String(html[start.lowerBound..<end.upperBound])
}

@Suite("DocumentLocalization")
struct DocumentLocalizationTests {

	// MARK: - data-scheme

	@Test("data-scheme is emitted only when non-empty and is html-escaped")
	func dataSchemeEmission() {
		let escaped = WebUIDocument(
			title: "t",
			body: { Text("x") },
			includeRuntime: false,
			stylesheetURL: nil,
			scheme: "a\"b<c>&d"
		)
		#expect(escaped.scheme == "a\"b<c>&d")
		let tag = htmlOpenTag(escaped.markup.html)
		#expect(tag.contains("data-scheme=\"a&quot;b&lt;c&gt;&amp;d\""), "got: \(tag)")

		let empty = WebUIDocument(
			title: "t",
			body: { Text("x") },
			includeRuntime: false,
			stylesheetURL: nil,
			scheme: ""
		).markup.html
		#expect(!htmlOpenTag(empty).contains("data-scheme"), "an empty scheme must emit no attribute")

		let none = WebUIDocument(
			title: "t",
			body: { Text("x") },
			includeRuntime: false,
			stylesheetURL: nil
		).markup.html
		#expect(!htmlOpenTag(none).contains("data-scheme"))
	}

	// MARK: - documentThemeMode

	@Test("documentThemeMode maps light/dark always and automatic only with a pinned scheme")
	func documentThemeModeMapping() {
		func openTag(_ scheme: String?, _ mode: ThemeMode) -> String {
			htmlOpenTag(
				WebUIDocument(
					title: "t",
					body: { Text("x") },
					includeRuntime: false,
					theme: WebUITheme(defaultMode: mode),
					stylesheetURL: nil,
					scheme: scheme
				).markup.html
			)
		}

		#expect(openTag(nil, .light).contains("data-theme=\"light\""))
		#expect(openTag(nil, .dark).contains("data-theme=\"dark\""))
		// `.automatic` with no scheme emits nothing
		#expect(!openTag(nil, .automatic).contains("data-theme="))
		// `.automatic` with a pinned scheme needs `data-theme="system"` before script runs
		#expect(openTag("nebula", .automatic).contains("data-theme=\"system\""))

		let lightWithScheme = openTag("nebula", .light)
		#expect(lightWithScheme.contains("data-scheme=\"nebula\""))
		#expect(lightWithScheme.contains("data-theme=\"light\""))
		let darkWithScheme = openTag("nebula", .dark)
		#expect(darkWithScheme.contains("data-scheme=\"nebula\""))
		#expect(darkWithScheme.contains("data-theme=\"dark\""))
	}

	// MARK: - the document's localization binding

	@Test("a body view reads the document's catalog and direction")
	func bodyViewReadsDocumentCatalogAndDirection() {
		let document = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			locale: "ar-SA",
			strings: .arabic,
			direction: .rtl,
			includeRuntime: false,
			stylesheetURL: nil
		)
		let html = document.markup.html
		#expect(html.contains("data-dismiss=\"\(WebUIStrings.arabic.dismiss)\""), "got: \(html)")
		#expect(html.contains("data-locale=\"ar-SA\""))
		#expect(html.contains("data-direction=\"rtl\""))
		let tag = htmlOpenTag(html)
		#expect(tag.contains("lang=\"ar-SA\""))
		#expect(tag.contains("dir=\"rtl\""))
		// the binding is scoped to the walk
		#expect(RenderContext.documentLocalized == nil)
	}

	@Test("a document setting none inherits an ambient localized context without overriding it")
	func unlocalizedDocumentInheritsAmbientContext() {
		let ambient = WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl)
		let context = RenderContext(router: EventRouter(), localized: ambient)
		let document = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			includeRuntime: false,
			stylesheetURL: nil
		)
		let html = RenderContext.$current.withValue(context) {
			document.markup.html
		}
		#expect(html.contains("data-dismiss=\"\(WebUIStrings.arabic.dismiss)\""), "got: \(html)")
		#expect(html.contains("data-locale=\"ambient\""), "the document must not bind its own override")
		#expect(html.contains("data-direction=\"ambient\""), "the document must not bind its own override")
		#expect(RenderContext.documentLocalized == nil)
	}

	@Test("each localization field alone binds the document catalog")
	func eachFieldAloneBinds() {
		let stringsOnly = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			strings: .arabic,
			includeRuntime: false,
			stylesheetURL: nil
		).markup.html
		#expect(stringsOnly.contains("data-dismiss=\"\(WebUIStrings.arabic.dismiss)\""))
		#expect(stringsOnly.contains("data-locale=\"en\""))
		#expect(stringsOnly.contains("data-direction=\"ltr\""))

		let directionOnly = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			locale: "ar",
			direction: .rtl,
			includeRuntime: false,
			stylesheetURL: nil
		).markup.html
		#expect(directionOnly.contains("data-dismiss=\"Dismiss\""), "a document that sets no catalog keeps english")
		#expect(directionOnly.contains("data-locale=\"ar\""))
		#expect(directionOnly.contains("data-direction=\"rtl\""))
	}

	@Test("typed direction wins over dir, and locale wins over lang")
	func typedDirectionAndLocaleWin() {
		let document = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			lang: "fr",
			locale: "ar-SA",
			strings: .arabic,
			dir: "ltr",
			direction: .rtl,
			includeRuntime: false,
			stylesheetURL: nil
		)
		let html = document.markup.html
		let tag = htmlOpenTag(html)
		#expect(tag.contains("lang=\"ar-SA\""))
		#expect(tag.contains("dir=\"rtl\""))
		#expect(html.contains("data-locale=\"ar-SA\""))
		#expect(html.contains("data-direction=\"rtl\""))
	}

	@Test("a raw dir resolves into the bound direction and lang supplies the locale")
	func rawDirAndLangResolve() {
		let document = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			lang: "he",
			dir: "RTL",
			includeRuntime: false,
			stylesheetURL: nil
		)
		let html = document.markup.html
		let tag = htmlOpenTag(html)
		#expect(tag.contains("lang=\"he\""))
		#expect(tag.contains("dir=\"rtl\""))
		#expect(html.contains("data-locale=\"he\""))
		#expect(html.contains("data-direction=\"rtl\""))
	}

	// MARK: - adopt

	@Test("a render inside a context records the catalog in the router session store")
	func renderAdoptsCatalogIntoRouterStore() {
		let router = EventRouter()
		let session = RenderSessionID("doc-locale-adopt")
		let context = RenderContext(router: router, session: session)
		let document = WebUIDocument(
			title: "t",
			body: { LocalizedProbe() },
			locale: "ar-SA",
			strings: .arabic,
			direction: .rtl,
			includeRuntime: false,
			stylesheetURL: nil
		)
		_ = RenderContext.$current.withValue(context) {
			document.markup.html
		}
		let resumed = RenderContext.resuming(router, session: session)
		#expect(resumed.localized.locale == "ar-SA")
		#expect(resumed.localized.direction == .rtl)
		#expect(resumed.localized.strings.dismiss == WebUIStrings.arabic.dismiss)
	}

	// MARK: - scheme round-trip

	@Test("scheme round-trips through both public WebUIDocument inits")
	func schemeRoundTripsThroughBothPublicInits() {
		let builder = WebUIDocument(
			title: "t",
			body: { Text("x") },
			includeRuntime: false,
			stylesheetURL: nil,
			scheme: "nebula"
		)
		let typed = WebUIDocument(
			body: Div { Text("x") }.viewNode,
			title: "t",
			includeRuntime: false,
			stylesheetURL: nil,
			scheme: "nebula"
		)
		#expect(builder.scheme == "nebula")
		#expect(typed.scheme == "nebula")
		#expect(htmlOpenTag(builder.markup.html).contains("data-scheme=\"nebula\""))
		#expect(htmlOpenTag(typed.markup.html).contains("data-scheme=\"nebula\""))
		#expect(WebUIDocument(title: "t", body: { Text("x") }).scheme == nil)
	}
}
