import Testing
import WebUI
import WebUIDesignSystem

// C4 §2.8: `WebUILightbox.modal` adds the full-screen dialog class after the
// base class; the default keeps the exact bytes it always shipped.

@Suite("lightbox modal door")
struct LightboxModalTests {

	@Test("default lightbox carries no modal class and keeps its dialog roles")
	func defaultHasNoModalClass() {
		let html = WebUILightbox(image: "/i.png", caption: "Cap", count: "1/3").markup.html
		#expect(html.hasPrefix("<div class=\"lightbox\" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
		#expect(!html.contains("lightbox--modal"))
	}

	@Test("modal: true appends lightbox--modal after the base class")
	func modalAppendsClassAfterBase() {
		let html = WebUILightbox(image: "/i.png", modal: true).markup.html
		#expect(html.hasPrefix("<div class=\"lightbox lightbox--modal\" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
	}

	@Test("the id init accepts modal:")
	func idInitAcceptsModal() {
		let html = WebUILightbox(image: "/i.png", modal: true, id: "lb").markup.html
		#expect(html.hasPrefix("<div class=\"lightbox lightbox--modal\" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
		#expect(html.contains("id=\"lb-prev\""), "got: \(html)")
		#expect(html.contains("id=\"lb-next\""), "got: \(html)")
		#expect(html.contains("id=\"lb-close\""), "got: \(html)")
	}

	@Test("the DOMTarget init accepts modal:")
	func domTargetInitAcceptsModal() {
		let target = MintedDOMTarget("lb")
		let html = WebUILightbox(image: "/i.png", modal: true, target: target).markup.html
		#expect(html.hasPrefix("<div class=\"lightbox lightbox--modal\" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
		#expect(html.contains("id=\"\(target.token.child("prev").domID)\""), "got: \(html)")
	}

	@Test("the ElementID init accepts modal:")
	func elementIDInitAcceptsModal() {
		let target = ElementID()
		let html = WebUILightbox(image: "/i.png", modal: true, target: target).markup.html
		#expect(html.hasPrefix("<div class=\"lightbox lightbox--modal\" role=\"dialog\" aria-modal=\"true\">"), "got: \(html)")
		#expect(html.contains("id=\"\(target.token.child("close").domID)\""), "got: \(html)")
	}
}
