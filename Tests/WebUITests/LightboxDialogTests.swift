import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// S-B07: the native `<dialog>` lightbox contract — aria-label precedence,
// `data-dialog-close` target spelling, the zero-js `<form method="dialog">`
// close wrapper versus the wired close button, the still-wired prev/next
// tools, the `imageViewer` string and the dialog css block.

private func lightboxOutcome(_ event: EventData) async -> HandlerOutcome { .fragments([]) }

private func lightboxSheet() throws -> String {
	try String(
		contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
}

@Suite("lightbox dialog door")
struct LightboxDialogTests {

	// MARK: - aria-label precedence

	@Test("aria-label falls back label → caption → imageViewer")
	func ariaLabelPrecedence() {
		let labeled = WebUILightbox(image: "/i.png", caption: "Cap", label: "Gallery", modal: true).markup.html
		#expect(labeled.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Gallery\">"), "got: \(labeled)")

		let captioned = WebUILightbox(image: "/i.png", caption: "Cap", modal: true).markup.html
		#expect(captioned.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Cap\">"), "got: \(captioned)")
		// the caption still renders as the caption div.
		#expect(captioned.contains("<div class=\"lightbox__caption\">Cap</div>"), "got: \(captioned)")

		let bare = WebUILightbox(image: "/i.png", modal: true).markup.html
		#expect(bare.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Image viewer\">"), "got: \(bare)")
	}

	@Test("aria-label and the tool labels resolve through the render locale")
	func ariaLabelIsLocalized() {
		RenderContext.$documentLocalized.withValue(WebUILocalization(strings: .arabic, locale: "ar", direction: .rtl)) {
			let html = WebUILightbox(image: "/i.png", modal: true).markup.html
			#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"\(WebUIStrings.arabic.imageViewer)\">"), "got: \(html)")
			#expect(html.contains("aria-label=\"\(WebUIStrings.arabic.previous)\""), "got: \(html)")
			#expect(html.contains("aria-label=\"\(WebUIStrings.arabic.next)\""), "got: \(html)")
			#expect(html.contains("aria-label=\"\(WebUIStrings.arabic.close)\""), "got: \(html)")
		}
	}

	// MARK: - data-dialog-close spelling

	@Test("data-dialog-close names the close child id in each identity spelling")
	func dataDialogCloseSpelling() {
		let legacy = WebUILightbox(image: "/i.png", modal: true, id: "lb").markup.html
		#expect(legacy.contains("data-dialog-close=\"lb-close\""), "got: \(legacy)")

		let minted = MintedDOMTarget("lb")
		let typed = WebUILightbox(image: "/i.png", modal: true, target: minted).markup.html
		#expect(typed.contains("data-dialog-close=\"\(minted.token.child("close").domID)\""), "got: \(typed)")

		let element = ElementID()
		let scoped = WebUILightbox(image: "/i.png", modal: true, target: element).markup.html
		#expect(scoped.contains("data-dialog-close=\"\(element.token.child("close").domID)\""), "got: \(scoped)")
	}

	@Test("a modal without an identity emits no data-dialog-close")
	func noIdentityNoCloseAttribute() {
		let html = WebUILightbox(image: "/i.png", modal: true).markup.html
		#expect(!html.contains("data-dialog-close"), "got: \(html)")
	}

	// MARK: - close control

	@Test("no onNavigate: the close control is a zero-js form method=dialog wrapper")
	func closeIsFormMethodDialogWithoutHandler() {
		let html = WebUILightbox(image: "/i.png", modal: true, id: "lb").markup.html
		#expect(html.contains("<form method=\"dialog\"><button class=\"lightbox__close\" id=\"lb-close\" aria-label=\"Close\">×</button></form>"), "got: \(html)")
		#expect(!html.contains("data-event"), "no handler, no routing pair: \(html)")
	}

	@Test("onNavigate: the close control is the wired button and the dialog routes clicks")
	func closeIsWiredWithHandler() {
		let html = WebUILightbox(image: "/i.png", modal: true, id: "lb", onNavigate: lightboxOutcome).markup.html
		let component = ComponentID(seed: "lb").value
		#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-component-id=\"\(component)\" data-event=\"click\" data-dialog aria-label=\"Image viewer\" data-dialog-close=\"lb-close\">"), "got: \(html)")
		#expect(!html.contains("<form method=\"dialog\">"), "the wired close needs no form wrapper: \(html)")
		#expect(html.contains("<button class=\"lightbox__close\" id=\"lb-close\" aria-label=\"Close\">×</button>"), "got: \(html)")
		#expect(html.contains("data-dialog-close=\"lb-close\""), "got: \(html)")
	}

	@Test("prev/next stay wired buttons in both branches")
	func prevNextStayWired() {
		let withHandler = WebUILightbox(image: "/i.png", modal: true, id: "lb", onNavigate: lightboxOutcome).markup.html
		#expect(withHandler.contains("<button class=\"lightbox__tool\" id=\"lb-prev\" aria-label=\"Previous\">‹</button>"), "got: \(withHandler)")
		#expect(withHandler.contains("<button class=\"lightbox__tool\" id=\"lb-next\" aria-label=\"Next\">›</button>"), "got: \(withHandler)")

		let withoutHandler = WebUILightbox(image: "/i.png", modal: true, id: "lb").markup.html
		#expect(withoutHandler.contains("<button class=\"lightbox__tool\" id=\"lb-prev\" aria-label=\"Previous\">‹</button>"), "got: \(withoutHandler)")
		#expect(withoutHandler.contains("<button class=\"lightbox__tool\" id=\"lb-next\" aria-label=\"Next\">›</button>"), "got: \(withoutHandler)")
	}

	@Test("the non-modal lightbox keeps its div root and dialog roles")
	func nonModalKeepsDivRoot() {
		let html = WebUILightbox(image: "/i.png", caption: "Cap", id: "lb", onNavigate: lightboxOutcome).markup.html
		#expect(html.hasPrefix("<div class=\"lightbox\" data-component-id=\""), "got: \(html)")
		#expect(html.contains(" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
		#expect(!html.contains("<dialog"), "got: \(html)")
		#expect(!html.contains("<form method=\"dialog\">"), "got: \(html)")
	}

	// MARK: - strings

	@Test("WebUIStrings.imageViewer carries the English default and an Arabic translation")
	func imageViewerString() {
		#expect(WebUIStrings.english.imageViewer == "Image viewer")
		#expect(WebUIStrings.arabic.imageViewer == "عارض الصور")
		#expect(WebUIStrings.arabic.imageViewer != WebUIStrings.english.imageViewer)
	}

	// MARK: - css

	@Test("the sheet carries the dialog counter fix, the open reset and the backdrop rule")
	func sheetCarriesTheDialogRules() throws {
		let css = try lightboxSheet()
		let compact = css.filter { !$0.isWhitespace }
		#expect(compact.contains(".lightbox__counter{position:static;margin-inline-start:auto;font-size:var(--font-size-xs);color:var(--color-neutral-400);font-variant-numeric:tabular-nums;}"), "the counter rule moved out of the flex toolbar")
		#expect(!compact.contains(".lightbox__counter{position:absolute"), "the counter must not stay absolutely positioned")
		#expect(compact.contains(".lightbox--modal[open],.lightbox--modal:modal{width:100%;height:100%;max-width:none;max-height:none;margin:0;border:0;padding:0;}"), "missing the open full-viewport reset")
		#expect(compact.contains(".lightbox--modal::backdrop{background:rgba(0,0,0,0.8);}"), "missing the backdrop rule")
		#expect(compact.contains("body:has(dialog[open]){overflow:hidden;}"), "missing the open-dialog scroll lock")
		#expect(!compact.contains(".lightbox__image"), "the dead legacy image rule must be gone")
		#expect(!compact.contains(".lightbox__nav"), "the dead legacy nav rules must be gone")
		#expect(!compact.contains(".lightbox__count{"), "the dead legacy count rule must be gone")
	}
}
