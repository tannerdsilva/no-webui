import Testing
import WebUI
import WebUIDesignSystem

// C4 §2.8 + S-B07: `modal: true` renders a native `<dialog>` — the browser
// supplies `role="dialog"`, `aria-modal`, Escape, focus containment, the inert
// background and `::backdrop`, and the kernel's `data-dialog` driver promotes
// it with `showModal()`. the default keeps the exact `<div>` bytes it always
// shipped.

@Suite("lightbox modal door")
struct LightboxModalTests {

	@Test("default lightbox carries no modal class and keeps its dialog roles")
	func defaultHasNoModalClass() {
		let html = WebUILightbox(image: "/i.png", caption: "Cap", count: "1/3").markup.html
		#expect(html == #"""
		<div class="lightbox" role="dialog" aria-modal="true"><div class="lightbox__stage"><img class="lightbox__img" src="/i.png" alt="Cap"></div><div class="lightbox__toolbar"><div class="lightbox__counter">1/3</div><button class="lightbox__tool" aria-label="Previous">‹</button><button class="lightbox__tool" aria-label="Next">›</button><button class="lightbox__close" aria-label="Close">×</button></div><div class="lightbox__caption">Cap</div></div>
		"""#, "got: \(html)")
		#expect(!html.contains("lightbox--modal"))
		#expect(!html.contains("<dialog"))
	}

	@Test("modal: true renders a native dialog with data-dialog and the localized aria-label")
	func modalRendersNativeDialog() {
		let html = WebUILightbox(image: "/i.png", modal: true).markup.html
		#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Image viewer\">"), "got: \(html)")
		#expect(!html.contains("role=\"dialog\""), "the native dialog supplies the role: \(html)")
		#expect(!html.contains("aria-modal"), "the native dialog supplies aria-modal: \(html)")
		#expect(html.hasSuffix("</dialog>"), "got: \(html)")
		// no onNavigate: close is a zero-js `<form method="dialog">` control.
		#expect(html.contains("<form method=\"dialog\"><button class=\"lightbox__close\" aria-label=\"Close\">×</button></form>"), "got: \(html)")
	}

	@Test("the id init accepts modal:")
	func idInitAcceptsModal() {
		let html = WebUILightbox(image: "/i.png", modal: true, id: "lb").markup.html
		#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Image viewer\" data-dialog-close=\"lb-close\">"), "got: \(html)")
		#expect(html.contains("id=\"lb-prev\""), "got: \(html)")
		#expect(html.contains("id=\"lb-next\""), "got: \(html)")
		#expect(html.contains("id=\"lb-close\""), "got: \(html)")
	}

	@Test("the DOMTarget init accepts modal:")
	func domTargetInitAcceptsModal() {
		let target = MintedDOMTarget("lb")
		let html = WebUILightbox(image: "/i.png", modal: true, target: target).markup.html
		#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Image viewer\" data-dialog-close=\"\(target.token.child("close").domID)\">"), "got: \(html)")
		#expect(html.contains("id=\"\(target.token.child("prev").domID)\""), "got: \(html)")
	}

	@Test("the ElementID init accepts modal:")
	func elementIDInitAcceptsModal() {
		let target = ElementID()
		let html = WebUILightbox(image: "/i.png", modal: true, target: target).markup.html
		#expect(html.hasPrefix("<dialog class=\"lightbox lightbox--modal\" data-dialog aria-label=\"Image viewer\" data-dialog-close=\"\(target.token.child("close").domID)\">"), "got: \(html)")
		#expect(html.contains("id=\"\(target.token.child("close").domID)\""), "got: \(html)")
	}
}
