import Testing
import WebUI
import WebUIDesignSystem

// MARK: - the host stylesheet contract (NW-1, NW-6)
//
// the failure this file pins, measured on the arc-agent consumer: a page that
// renders framework icons but links only its own chrome sheet. every `svg.icon`
// resolves `width:auto` to its container, so the glyphs rendered at 240-718 px
// where 10.9-19 px was intended (`.lr-name svg` 22x, `.detail-title svg` 38x).
//
// the repair is a *fallback*: `WebUIIcon` now emits the size it already carries
// (`IconSize.em`) as presentation attributes. presentation attributes sit at
// specificity 0 in the author origin, so every existing css rule — the
// `.icon--*` sizing, consumer overrides, `.fill-slot > svg.icon { width:100% }`
// — still wins. an icon can no longer render at container width on a page that
// forgot a stylesheet.

@Suite("host stylesheet contract")
struct HostStylesheetContractTests {

	@Test("an icon carries a fallback size without any stylesheet")
	func iconCarriesFallbackSize() {
		let html = WebUIIcon(.check, size: .large).markup.html
		#expect(html.contains("width=\"1.25em\""), "no fallback width: \(html)")
		#expect(html.contains("height=\"1.25em\""), "no fallback height: \(html)")
		#expect(html.contains("class=\"icon icon--lg\""), "the class contract must survive")
	}

	@Test("every non-slot size emits its own em dimensions")
	func sizeTable() {
		let expected: [(IconSize, String)] = [
			(.small, "0.75em"), (.medium, "1em"), (.large, "1.25em"), (.extraLarge, "1.5em"),
		]
		for (size, em) in expected {
			let html = WebUIIcon(.check, size: size).markup.html
			#expect(
				html.contains("width=\"\(em)\" height=\"\(em)\""),
				"\(size) should emit \(em) twice: \(html)"
			)
		}
	}

	@Test("slot icons stay container-sized")
	func slotIconEmitsNoDimension() {
		let html = WebUIIcon(.check, size: .slot).markup.html
		// ` width="` is space-anchored so the root `stroke-width="2"` never matches
		#expect(!html.contains(" width=\""), "a slot icon must not name its own width")
		#expect(!html.contains(" height=\""), "a slot icon must not name its own height")
	}

	@Test("a custom icon carries the fallback too")
	func customIconCarriesFallback() {
		let html = WebUIIconCustom(name: "ok", body: "<path d=\"M1 1h10\"/>", size: .small).markup.html
		#expect(html.contains("width=\"0.75em\" height=\"0.75em\""), "no fallback on custom geometry: \(html)")
	}

	@Test("iconSize retargets the fallback dimensions with the class")
	func iconSizeRetargetsDimensions() {
		// the modifier is part of the size contract: a retargeted class with a
		// stale attribute is exactly the mismatch the fallback exists to bound.
		let shrunk = WebUIIcon(.heart).iconSize(.small).markup.html
		#expect(shrunk.contains("class=\"icon icon--sm\""))
		#expect(shrunk.contains("width=\"0.75em\" height=\"0.75em\""), "stale fallback: \(shrunk)")
		#expect(!shrunk.contains("width=\"1em\""), "the old size lingers: \(shrunk)")

		let slotted = WebUIIcon(.heart, size: .large).iconSize(.slot).markup.html
		#expect(!slotted.contains(" width=\"") && !slotted.contains(" height=\""), "slot keeps no dimension: \(slotted)")

		let grown = WebUIIcon(.heart, size: .slot).iconSize(.large).markup.html
		#expect(grown.contains("width=\"1.25em\" height=\"1.25em\""), "no dimension added: \(grown)")
	}

	@Test("the fallback is a presentation attribute, never a style attribute")
	func fallbackIsAPresentationAttribute() {
		// the property the repair relies on: specificity 0 loses to every rule.
		// a `style="width:…"` would win against them and break consumer css.
		let html = WebUIIcon(.check, size: .large).markup.html
		#expect(html.contains("\"0 0 24 24\" width=\"1.25em\" height=\"1.25em\" fill=\"none\""), "unexpected emission shape: \(html)")
		#expect(!html.contains("style=\""), "a style attribute outranks author css")
	}

	@Test("a core document with no stylesheet still renders bounded icons (the shipped bug)")
	func coreDocumentWithoutSheetKeepsIconsBounded() {
		// the exact configuration that shipped broken: a core `HTMLDocument`
		// whose body carries framework icons and no `stylesheetURL`. this is the
		// test whose absence let 55 oversized glyphs reach a live page.
		let body = WebUIIcon(.search, size: .small).markup.html
			+ WebUIIcon(.trash, size: .large).markup.html
			+ VStack(spacing: 2) { Text("hi"); WebUIIcon(.inbox, size: .extraLarge) }.markup.html
		let doc = HTMLDocument(title: "no sheet", body: { Raw(.trusted(body)) }).markup.html
		let icons = doc.components(separatedBy: "<svg class=\"icon").count - 1
		let bounded = doc.components(separatedBy: "\"0 0 24 24\" width=\"").count - 1
		#expect(icons == 3, "expected 3 icons in the fixture, saw \(icons)")
		#expect(bounded == icons, "\(icons - bounded) icon(s) could size to their container")
	}
}

// MARK: - the engine's own DOM (NW-2, NW-2b, NW-3)
//
// the engine injects a status chip on every boot, and both its visibility and
// its text lived only in the design-system sheet: a page that never links the
// sheet showed a permanently visible "reconnecting…" chip on a healthy socket.
// the engine now owns both — the hidden default rides an inline cssom write (a
// `<style>` injection needs `style-src 'unsafe-inline'`, which a strict host
// policy may not grant; cssom writes are not csp-governed), and
// `updateStatusMirrors` keeps the chip text equal to the real socket state.

@Suite("engine status chip contract")
struct EngineStatusChipContractTests {

	private static let injectedClasses = [
		"engine-status", "engine-status--visible", "engine-status__dot", "engine-status__text",
	]

	@Test("every class the engine injects is defined by the shipped sheet")
	func injectedClassesAreDefined() {
		let defined = HTMLClassValidator.definedClasses()
		for name in Self.injectedClasses {
			#expect(defined.contains(name), "\(name) is emitted by the engine but defined by no stylesheet")
		}
	}

	@Test("the engine owns the chip's visibility, so it stays hidden without any sheet")
	func chipVisibilityIsEngineOwned() {
		let engine = WebUIAssets.kernel
		// hidden at creation, before any stylesheet has a say
		#expect(engine.contains("_statusEl.style.display='none'"), "the chip is not hidden by the engine itself")
		// shown on disconnect, hidden again on reconnect — by cssom
		#expect(engine.contains("_statusEl.style.display='inline-flex'"))
		#expect(!engine.contains("<style>"), "an injected sheet needs style-src unsafe-inline, which a host may not grant")
		#expect(!engine.contains("createElement('style')"), "cssom writes are not csp-governed; an injected sheet is")
		// the class toggles the browser gate drives stay intact
		#expect(engine.contains("_statusEl.className='engine-status engine-status--visible'"))
	}

	@Test("the chip text tracks the state, so it can never contradict the socket")
	func chipTextTracksState() {
		let engine = WebUIAssets.kernel
		#expect(engine.contains("_statusText"), "the chip text node is not tracked")
		#expect(engine.contains("_statusText.textContent=state==='connected'?'connected':'reconnecting\\u2026'"))
	}
}

// MARK: - document-level stylesheet diagnostics (NW-4)
//
// `head:` renders *before* the base sheet, so a host that puts its own sheet
// there and never wires `stylesheetURL:` gets framework markup with no
// component css — and no signal. measured on the arc-agent consumer: 209-233
// framework icons plus a permanent status chip, with nothing in the page or
// the log to say why. `render()` now reports both misconfigurations; the
// diagnostics are a pure function, so hosts and tests can assert what a
// document will report without capturing the logger.

@Suite("document stylesheet diagnostics")
struct DocumentStylesheetDiagnosticTests {

	@Test("a head-supplied sheet without a base sheet is reported")
	func headSheetWithoutBase() {
		let found = HTMLDocument.diagnostics(
			body: "<p>x</p>",
			head: "<link rel=\"stylesheet\" href=\"/ui/style.css\">",
			stylesheetURL: nil
		)
		#expect(found == [.headStylesheetWithoutBaseStylesheet])
		// the single-quoted spelling is the same trap
		#expect(
			HTMLDocument.diagnostics(body: "<p>x</p>", head: "<link rel='stylesheet' href='/x'>", stylesheetURL: nil)
				== [.headStylesheetWithoutBaseStylesheet]
		)
	}

	@Test("framework icon markup without a base sheet is reported")
	func markupWithoutBase() {
		let found = HTMLDocument.diagnostics(body: WebUIIcon(.check).markup.html, head: "", stylesheetURL: nil)
		#expect(found == [.frameworkMarkupWithoutStylesheet])
	}

	@Test("both misconfigurations report together")
	func bothReport() {
		let found = HTMLDocument.diagnostics(
			body: WebUIIcon(.check).markup.html,
			head: "<link rel=\"stylesheet\" href=\"/ui/style.css\">",
			stylesheetURL: nil
		)
		#expect(Set(found) == Set([.headStylesheetWithoutBaseStylesheet, .frameworkMarkupWithoutStylesheet]))
	}

	@Test("a wired document is quiet")
	func wiredIsQuiet() {
		#expect(
			HTMLDocument.diagnostics(
				body: WebUIIcon(.check).markup.html,
				head: "<link rel=\"stylesheet\" href=\"/ui/style.css\">",
				stylesheetURL: "/__assets/css.abc"
			).isEmpty
		)
	}

	@Test("a document that inlines the component sheet is quiet")
	func inlineModeIsQuiet() {
		// the design-system document's inline mode (`stylesheetURL: nil`) carries
		// the sheet in `rawStyles`; that is a supplied sheet, not a missing one.
		#expect(
			HTMLDocument.diagnostics(
				body: WebUIIcon(.check).markup.html,
				head: "",
				stylesheetURL: nil,
				inlinedComponentStyles: true
			).isEmpty
		)
		let doc = WebUIDocument(title: "inline", body: { WebUIIcon(.check) }, stylesheetURL: nil).markup.html
		#expect(doc.contains("--color-primary-500"), "the fixture must carry the inlined sheet")
	}

	@Test("an intentional sheetless document is quiet")
	func intentionalOmissionIsQuiet() {
		#expect(
			HTMLDocument.diagnostics(
				body: WebUIIcon(.check).markup.html,
				head: "<link rel=\"stylesheet\" href=\"/ui/style.css\">",
				stylesheetURL: nil,
				linksFrameworkSheet: false
			).isEmpty
		)
	}

	@Test("the default keeps both stylesheet warnings on")
	func defaultLinksFrameworkSheetWarns() {
		let found = HTMLDocument.diagnostics(
			body: WebUIIcon(.check).markup.html,
			head: "<link rel=\"stylesheet\" href=\"/ui/style.css\">",
			stylesheetURL: nil
		)
		#expect(Set(found) == Set([.headStylesheetWithoutBaseStylesheet, .frameworkMarkupWithoutStylesheet]))
	}

	@Test("a sheetless render still carries its declared head link and prints no warning")
	func sheetlessRenderKeepsDeclaredHeadLink() {
		let markup = HTMLDocument(
			title: "print",
			body: .rendered(WebUIIcon(.check).markup.html),
			bodyNode: nil,
			head: "<link rel=\"stylesheet\" href=\"/ui/print.css\">",
			stylesheetURL: nil,
			themeStylesheetURL: nil,
			linksFrameworkSheet: false
		).markup
		#expect(markup.html.contains("<link rel=\"stylesheet\" href=\"/ui/print.css\">"))
		#expect(!markup.html.contains(HTMLDocumentDiagnostic.frameworkMarkupWithoutStylesheet.message))
	}

	@Test("the warnings are log-only: the served bytes carry no diagnostic prose")
	func warningsDoNotChangeThePayload() {
		let html = HTMLDocument(title: "t", body: { WebUIIcon(.check) }).markup.html
		#expect(html.contains("<svg class=\"icon"), "the fixture must exercise the warning path")
		#expect(!html.contains("stylesheetURL:"), "diagnostic prose reached the served bytes")
		#expect(!html.contains(HTMLDocumentDiagnostic.frameworkMarkupWithoutStylesheet.message))
	}
}

// MARK: - document theme attributes and client feature shards (W2-I17)

@Suite("document theme attributes and client shards")
struct DocumentClientFeatureTests {

	@Test("a scheme and theme mode land on the html element")
	func schemeAndThemeModeLandOnHtml() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			scheme: "midnight",
			themeMode: .dark
		).markup.html
		#expect(html.contains("<html lang=\"en\" data-scheme=\"midnight\" data-theme=\"dark\">"))
	}

	@Test("an empty scheme and a nil mode emit nothing and stay byte-identical")
	func emptySchemeAndNilModeEmitNothing() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			scheme: ""
		).markup.html
		#expect(html.contains("<html lang=\"en\">"))
		#expect(!html.contains(" data-scheme"))
		#expect(!html.contains(" data-theme"))
	}

	@Test("a scheme value is html-escaped")
	func schemeIsEscaped() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			scheme: "a\"b"
		).markup.html
		#expect(html.contains("data-scheme=\"a&quot;b\""))
	}

	@Test("a body declaring a feature links its shard before the config meta and the engine")
	func featureShardPrecedesMetaAndEngine() throws {
		let shardTag = ClientAssets.scriptTag(for: [.upload])
		#expect(!shardTag.isEmpty, "the upload feature must assemble a shard")
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<div data-upload-into=\"zone\"></div>")) }
		).markup.html
		let shardRange = try #require(html.range(of: shardTag))
		let metaRange = try #require(html.range(of: "<meta name=\"webui-config\""))
		let engineRange = try #require(html.range(of: "<script src=\"/ui/webui-engine.js\"></script>"))
		#expect(shardRange.lowerBound < metaRange.lowerBound)
		#expect(metaRange.lowerBound < engineRange.lowerBound)

		// the retired anchor bit (WA-12) ships zero bytes: an anchor-only body
		// resolves the bit and links no shard at all.
		#expect(ClientAssets.scriptTag(for: [.anchor]).isEmpty)
		let anchorOnly = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<div data-anchor=\"#x\">x</div>")) }
		).markup.html
		#expect(!anchorOnly.contains("data-webui-client"))
	}

	@Test("a plain body links only the engine and no client shard")
	func plainBodyLinksOnlyTheEngine() {
		let html = HTMLDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }).markup.html
		#expect(html.components(separatedBy: "<script src=\"/ui/webui-engine.js\"></script>").count - 1 == 1)
		#expect(!html.contains("data-webui-client"))
	}
}