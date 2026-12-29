import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// S-B14: the `WebUIAppShell` landmark frame — the skip link is the first
// focusable element, the header carries the brand and an optional named nav,
// `main#main` is programmatically focusable, the footer is optional, and the
// new strings localize through the render locale.

private func appShellSheet() throws -> String {
	try String(
		contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
}

@Suite("WebUIAppShell")
struct WebUIAppShellTests {

	// MARK: - structure

	@Test("the shell renders the landmarks in order: skip link, header/nav, main, footer")
	func landmarkOrder() {
		let html = WebUIAppShell(
			"Acme",
			navigation: {
				Element(.a, [.href("/docs")]) { Text("Docs") }
			},
			footer: {
				Text("© Acme")
			}
		) {
			Text("Body")
		}.markup.html

		let skip = html.range(of: ##"<a class="skip-link" href="#main">Skip to content</a>"##)
		let header = html.range(of: #"<header class="app-shell__header">"#)
		let nav = html.range(of: #"<nav class="app-shell__nav" aria-label="Primary">"#)
		let main = html.range(of: #"<main id="main" class="app-shell__main" tabindex="-1">"#)
		let footer = html.range(of: #"<footer class="app-shell__footer">"#)
		#expect(skip != nil, "missing the skip link: \(html)")
		#expect(header != nil, "missing the header: \(html)")
		#expect(nav != nil, "missing the named nav: \(html)")
		#expect(main != nil, "missing main#main: \(html)")
		#expect(footer != nil, "missing the footer: \(html)")
		if let skip, let header, let nav, let main, let footer {
			#expect(skip.lowerBound < header.lowerBound, "skip link must precede the header: \(html)")
			#expect(header.lowerBound < nav.lowerBound, "the nav lives inside the header: \(html)")
			#expect(nav.lowerBound < main.lowerBound, "the nav must precede main: \(html)")
			#expect(main.lowerBound < footer.lowerBound, "main must precede the footer: \(html)")
		}
		#expect(html.hasPrefix(#"<div class="app-shell">"#), "root is div.app-shell: \(html)")
		#expect(html.hasSuffix("</div>"), "root closes the shell: \(html)")
	}

	@Test("the skip link is the first child of the shell root")
	func skipLinkIsFirst() {
		let html = WebUIAppShell("Acme") { Text("Body") }.markup.html
		#expect(html.hasPrefix(##"<div class="app-shell"><a class="skip-link" href="#main">Skip to content</a><header"##), "got: \(html)")
	}

	@Test("a bare shell renders brand + main only, with no nav or footer")
	func bareShellOmitsEmptyLandmarks() {
		let html = WebUIAppShell("Acme") { Text("Body") }.markup.html
		#expect(html == ##"<div class="app-shell"><a class="skip-link" href="#main">Skip to content</a><header class="app-shell__header"><span class="app-shell__brand">Acme</span></header><main id="main" class="app-shell__main" tabindex="-1">Body</main></div>"##, "got: \(html)")
		#expect(!html.contains("<nav"), "empty navigation must emit no nav landmark: \(html)")
		#expect(!html.contains("<footer"), "empty footer must emit no footer landmark: \(html)")
	}

	@Test("the full shell pins exact bytes")
	func fullShellExactBytes() {
		let html = WebUIAppShell(
			"Acme",
			navigation: {
				Element(.a, [.href("/docs")]) { Text("Docs") }
			},
			footer: {
				Text("© Acme")
			}
		) {
			Text("Body")
		}.markup.html
		#expect(html == ##"<div class="app-shell"><a class="skip-link" href="#main">Skip to content</a><header class="app-shell__header"><span class="app-shell__brand">Acme</span><nav class="app-shell__nav" aria-label="Primary"><a href="/docs">Docs</a></nav></header><main id="main" class="app-shell__main" tabindex="-1">Body</main><footer class="app-shell__footer">© Acme</footer></div>"##, "got: \(html)")
	}

	// MARK: - localization

	@Test("the strings carry the English default and an Arabic translation")
	func stringsCarryDefaultsAndArabic() {
		#expect(WebUIStrings.english.skipToContent == "Skip to content")
		#expect(WebUIStrings.english.primaryNavigation == "Primary")
		#expect(WebUIStrings.arabic.skipToContent == "تخطي إلى المحتوى")
		#expect(WebUIStrings.arabic.primaryNavigation == "التنقل الرئيسي")
		#expect(WebUIStrings.arabic.skipToContent != WebUIStrings.english.skipToContent)
	}

	@Test("the arabic catalog renders the arabic skip link and nav name")
	func arabicCatalogRendersArabicStrings() {
		RenderContext.$documentLocalized.withValue(WebUILocalization(strings: .arabic, locale: "ar", direction: .rtl)) {
			let html = WebUIAppShell(
				"Acme",
				navigation: { Element(.a, [.href("/docs")]) { Text("Docs") } }
			) {
				Text("Body")
			}.markup.html
			#expect(html.contains(##"<a class="skip-link" href="#main">\##(WebUIStrings.arabic.skipToContent)</a>"##), "got: \(html)")
			#expect(html.contains(#"<nav class="app-shell__nav" aria-label="\#(WebUIStrings.arabic.primaryNavigation)">"#), "got: \(html)")
			#expect(!html.contains("Skip to content"), "the English default must not leak: \(html)")
		}
	}

	// MARK: - css

	@Test("the sheet hides the skip link until focus and keeps a visible focus ring on main")
	func sheetCarriesTheShellRules() throws {
		let css = try appShellSheet()
		let compact = css.filter { !$0.isWhitespace }
		#expect(compact.contains(".app-shell{display:flex;flex-direction:column;min-height:100vh;}"), "missing the shell column")
		#expect(compact.contains(".app-shell__header{display:flex;flex-wrap:wrap;align-items:center;gap:var(--space-4);"), "missing the header flex row")
		#expect(compact.contains(".app-shell__brand{font-weight:var(--font-weight-semibold);}"), "missing the brand weight")
		#expect(compact.contains(".app-shell__nav{display:flex;flex-wrap:wrap;align-items:center;gap:var(--space-3);min-width:0;}"), "missing the nav flex row")
		#expect(compact.contains(".app-shell__main{flex:11auto;min-height:0;min-width:0;padding:var(--space-5);}"), "missing the main fill")
		#expect(compact.contains(".app-shell__main:focus-visible{outline:var(--border-width-2)solidvar(--color-focus);outline-offset:-2px;}"), "main must keep a visible focus ring")
		#expect(!compact.contains(".app-shell__main{outline:none"), "main must not remove its focus ring")
		#expect(compact.contains(".app-shell__footer{padding:var(--space-4)var(--space-5);border-top:var(--border-width)solidvar(--color-border);}"), "missing the footer rule")
		#expect(compact.contains(".skip-link{position:fixed;top:var(--space-2);inset-inline-start:var(--space-2);"), "missing the fixed skip link")
		#expect(compact.contains("transform:translateY(calc(-100%-1rem));"), "the skip link must be translated off-screen until focus")
		#expect(compact.contains(".skip-link:focus{transform:none;}"), "focus must bring the skip link on screen")
	}

	// MARK: - a11y

	@Test("the rendered shell audits clean")
	func shellAuditsClean() {
		let findings = A11yAudit.audit(WebUIAppShell(
			"Acme",
			navigation: { Element(.a, [.href("/docs")]) { Text("Docs") } },
			footer: { Text("© Acme") }
		) {
			Text("Body")
		})
		#expect(findings.isEmpty, "findings: \(findings)")
	}

	@Test("the bare shell audits clean too")
	func bareShellAuditsClean() {
		let findings = A11yAudit.audit(WebUIAppShell("Acme") { Text("Body") })
		#expect(findings.isEmpty, "findings: \(findings)")
	}

	// MARK: - header slot (G-B04 veto V2)

	@Test("the header slot renders beside the brand inside the header, before the nav")
	func headerSlotRendersInsideHeader() {
		let html = WebUIAppShell(
			"Acme",
			navigation: { Element(.a, [.href("/docs")]) { Text("Docs") } },
			header: {
				Element(.button, [.type("button")]) { Text("Theme") }
				Element(.span, [.class("tagline")]) { Text("studio") }
			}
		) {
			Text("Body")
		}.markup.html
		#expect(html.contains(#"<header class="app-shell__header"><span class="app-shell__brand">Acme</span><button type="button">Theme</button><span class="tagline">studio</span><nav class="app-shell__nav" aria-label="Primary">"#), "header slot order: \(html)")
		#expect(A11yAudit.audit(WebUIAppShell("Acme", header: { Element(.button, [.type("button")]) { Text("Theme") } }) { Text("Body") }).isEmpty)
	}

	// MARK: - sidebar slot (G1-SHELL-SIDEBAR)

	@Test("a sidebar renders as a named aside in a grid body beside main, never inside the header")
	func sidebarRendersAsideBesideMain() {
		let html = WebUIAppShell(
			"Acme",
			navigation: { Element(.a, [.href("/docs")]) { Text("Docs") } },
			footer: { Text("© Acme") },
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } }
		) {
			Text("Body")
		}.markup.html
		let aside = html.range(of: #"<aside class="app-shell__sidebar" aria-label="Sidebar">"#)
		let body = html.range(of: #"<div class="app-shell__body">"#)
		let main = html.range(of: #"<main id="main" class="app-shell__main" tabindex="-1">"#)
		let footer = html.range(of: #"<footer class="app-shell__footer">"#)
		let header = html.range(of: #"<header class="app-shell__header">"#)
		#expect(aside != nil, "missing the named aside: \(html)")
		#expect(body != nil, "missing the body grid: \(html)")
		#expect(main != nil, "missing main#main: \(html)")
		#expect(html.hasPrefix(#"<div class="app-shell app-shell--sidebar">"#), "root carries the sidebar modifier: \(html)")
		if let header, let body, let aside, let main, let footer {
			#expect(header.lowerBound < body.lowerBound, "the body grid follows the header: \(html)")
			#expect(body.lowerBound < aside.lowerBound, "the aside lives inside the body grid: \(html)")
			#expect(aside.lowerBound < main.lowerBound, "the rail precedes main: \(html)")
			#expect(main.lowerBound < footer.lowerBound, "main precedes the footer: \(html)")
			#expect(html[header.upperBound..<body.lowerBound].range(of: "Inbox") == nil, "the sidebar must not render inside the header: \(html)")
		}
		#expect(html.components(separatedBy: "<main").count == 2, "exactly one main landmark: \(html)")
	}

	@Test("the sidebar layout pins exact bytes")
	func sidebarLayoutExactBytes() {
		let html = WebUIAppShell(
			"Acme",
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } }
		) {
			Text("Body")
		}.markup.html
		#expect(html == ##"<div class="app-shell app-shell--sidebar"><a class="skip-link" href="#main">Skip to content</a><header class="app-shell__header"><span class="app-shell__brand">Acme</span></header><div class="app-shell__body"><aside class="app-shell__sidebar" aria-label="Sidebar"><a href="/inbox">Inbox</a></aside><main id="main" class="app-shell__main" tabindex="-1">Body</main></div></div>"##, "got: \(html)")
	}

	@Test("the sheet carries the sidebar grid and the mobile collapse rule")
	func sheetCarriesTheSidebarRules() throws {
		let css = try appShellSheet()
		let compact = css.filter { !$0.isWhitespace }
		#expect(compact.contains(".app-shell--sidebar{"), "missing the sidebar modifier")
		#expect(compact.contains(".app-shell__body{display:grid;grid-template-columns:minmax(14rem,16rem)minmax(0,1fr);flex:11auto;min-height:0;}"), "missing the body grid")
		#expect(compact.contains(".app-shell__sidebar{border-inline-end:var(--border-width)solidvar(--color-border);background:var(--color-bg-raised);padding:var(--space-4);min-width:0;}"), "missing the rail rule")
		#expect(compact.contains("@media(max-width:768px){.app-shell__body{grid-template-columns:minmax(0,1fr);}.app-shell__sidebar{border-inline-end:none;border-bottom:var(--border-width)solidvar(--color-border);padding:var(--space-3);}"), "missing the mobile collapse rule")
	}

	@Test("the sheet carries the content-first grid placement on both breakpoints")
	func sheetCarriesContentFirstRules() throws {
		let css = try appShellSheet()
		let compact = css.filter { !$0.isWhitespace }
		#expect(compact.contains(".app-shell--content-first.app-shell__sidebar{grid-column:1;grid-row:1;}"), "missing the desktop rail placement")
		#expect(compact.contains(".app-shell--content-first.app-shell__main{grid-column:2;grid-row:1;}"), "missing the desktop main placement")
		#expect(compact.contains(".app-shell--content-first.app-shell__sidebar{grid-column:1;grid-row:1;}.app-shell--content-first.app-shell__main{grid-column:1;grid-row:2;}"), "missing the stacked mobile placement")
	}

	@Test("contentFirst emits main before aside and marks the root")
	func contentFirstOrderExactBytes() {
		let html = WebUIAppShell(
			"Acme",
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } },
			sidebarOrder: .contentFirst
		) {
			Text("Body")
		}.markup.html
		#expect(html == ##"<div class="app-shell app-shell--sidebar app-shell--content-first"><a class="skip-link" href="#main">Skip to content</a><header class="app-shell__header"><span class="app-shell__brand">Acme</span></header><div class="app-shell__body"><main id="main" class="app-shell__main" tabindex="-1">Body</main><aside class="app-shell__sidebar" aria-label="Sidebar"><a href="/inbox">Inbox</a></aside></div></div>"##, "got: \(html)")
		#expect(html.range(of: "<main")!.lowerBound < html.range(of: "<aside")!.lowerBound, "main leads the DOM")
	}

	@Test("the default sidebarFirst order is unchanged and carries no content-first class")
	func sidebarFirstStaysDefault() {
		let html = WebUIAppShell(
			"Acme",
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } }
		) {
			Text("Body")
		}.markup.html
		#expect(!html.contains("app-shell--content-first"), "got: \(html)")
		#expect(html.range(of: "<aside")!.lowerBound < html.range(of: "<main")!.lowerBound, "aside still leads the DOM")
	}

	@Test("a contentFirst shell audits clean")
	func contentFirstShellAuditsClean() {
		let findings = A11yAudit.audit(WebUIAppShell(
			"Acme",
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } },
			sidebarOrder: .contentFirst
		) {
			Text("Body")
		})
		#expect(findings.isEmpty, "findings: \(findings)")
	}

	@Test("a sidebar shell audits clean")
	func sidebarShellAuditsClean() {
		let findings = A11yAudit.audit(WebUIAppShell(
			"Acme",
			navigation: { Element(.a, [.href("/docs")]) { Text("Docs") } },
			footer: { Text("© Acme") },
			sidebar: { Element(.a, [.href("/inbox")]) { Text("Inbox") } }
		) {
			Text("Body")
		})
		#expect(findings.isEmpty, "findings: \(findings)")
	}
}
