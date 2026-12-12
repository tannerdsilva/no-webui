import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// U19 — the Form and Comms composites derive their child ids from one root
// identity instead of spelling `"<id>-suffix"`.
//
// a readable root keeps every byte the 1.x renderer emitted (`id: "sl"` still
// renders `sl-input`), because a page that named its control by string already
// addresses those ids. a structural root — an `ElementID` a declaration site
// minted, or the token a handler mints when the caller named no id — folds the
// root's 8-byte token into every child, so no child id is a string the
// component assembled, and an element's dom id, its routing id and its handler
// registration are one declaration.
//
// the byte pins for the readable door live in `DesignSystemDataFormFaceliftTests`
// and `WebUIExtrasTests`; this suite pins the structural door and the readable
// suffix it must not disturb.

private func rendered(_ view: some View) -> String {
	view.markup.html
}

private func renderedWired(_ view: @autoclosure () -> some View) -> String {
	let router = EventRouter()
	let context = RenderContext(router: router)
	return RenderContext.$current.withValue(context) { view().markup.html }
}

/// every `name="…"` value in `html`, in document order.
///
/// the needle carries the leading space so `id` never matches the tail of
/// `data-component-id`.
private func attributes(_ name: String, in html: String) -> [String] {
	var values: [String] = []
	var rest = Substring(html)
	let needle = " " + name + "=\""
	while let start = rest.range(of: needle) {
		let tail = rest[start.upperBound...]
		guard let end = tail.firstIndex(of: "\"") else { break }
		values.append(String(tail[..<end]))
		rest = tail[end...]
	}
	return values
}

/// the first `name="…"` value in `html`.
private func attribute(_ name: String, in html: String) -> String? {
	attributes(name, in: html).first
}

@Suite struct DesignSystemFormCommsIdentityTests {

	// MARK: - slider

	@Test func sliderReadableRootKeepsTheLegacySuffix() {
		let html = rendered(WebUISlider(50, id: "sl", onChange: { _ in [] }))
		#expect(attribute("id", in: html) == "sl-input", "got: \(html)")
		#expect(attribute("data-component-id", in: html) == "sl-input")
		#expect(attribute("data-event", in: html) == "input")
	}

	@Test func sliderTypedRootFoldsTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUISlider(50, id: site, onChange: { _ in [] }))
		let expected = site.token.child("input").domID
		#expect(attribute("id", in: html) == expected, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == expected)
		#expect(!html.contains(site.domID + "-input"), "a token root spells no readable suffix: \(html)")
	}

	@Test func sliderWiresWithNoCallerID() {
		let html = renderedWired(WebUISlider(50, onChange: { _ in [] }))
		let id = attribute("id", in: html) ?? ""
		#expect(id.hasPrefix("i-"), "the handler mints the input's identity: \(html)")
		#expect(attribute("data-component-id", in: html) == id)
		#expect(attribute("data-event", in: html) == "input")
	}

	// MARK: - otp

	@Test func otpCellsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIOTP(length: 3, value: [1], id: site, onChange: { _ in [] }))
		let expected = (0..<3).map { site.token.child("cell").child($0).domID }
		#expect(attributes("id", in: html) == expected, "got: \(html)")
		#expect(attributes("data-component-id", in: html) == expected)
		#expect(Set(expected).count == 3, "one cell per slot: \(expected)")
	}

	@Test func otpStaticRenderEmitsNoIDs() {
		let html = rendered(WebUIOTP(length: 2))
		#expect(attributes("id", in: html).isEmpty, "an id-less static render keeps its bytes: \(html)")
		#expect(attributes("data-component-id", in: html).isEmpty)
	}

	@Test func aFoldedCellIDRoutesTheRegisteredHandler() async {
		let site = ElementID()
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			WebUIOTP(length: 2, id: site, onChange: { _ in [FragmentUpdate(id: "probe", html: "hit")] }).markup.html
		}
		let cell = site.token.child("cell").child(1).domID
		#expect(html.contains("data-component-id=\"\(cell)\""), "got: \(html)")
		let outcome = await router.dispatch(EventData(component: ComponentID(cell), event: .input))
		#expect(outcome.wireMessages.count == 1, "the folded cell id must reach the handler")
	}

	// MARK: - rating

	@Test func ratingReadableRootKeepsTheLegacySuffix() {
		let html = rendered(WebUIRating(4, id: "r", onChange: { _ in [] }))
		#expect(attributes("id", in: html) == (1...5).map { "r-star-\($0)" }, "got: \(html)")
	}

	@Test func ratingStarsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIRating(3, max: 5, id: site, onChange: { _ in [] }))
		let stars = (1...5).map { site.token.child("star").child($0).domID }
		#expect(attributes("id", in: html) == stars, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
	}

	// MARK: - multi select

	@Test func multiSelectOptionsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIMultiSelect(options: [.init("A"), .init("B")], id: site, onChange: { _ in [] }))
		let options = (0..<2).map { site.token.child("opt").child($0).domID }
		#expect(attributes("id", in: html) == options, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
	}

	@Test func multiSelectRootWiresWithNoCallerID() {
		let html = renderedWired(WebUIMultiSelect(options: [.init("A"), .init("B")], onChange: { _ in [] }))
		let root = attribute("data-component-id", in: html) ?? ""
		#expect(root.hasPrefix("i-"), "got: \(html)")
		#expect(attributes("id", in: html).allSatisfy { $0.hasPrefix("i-") })
	}

	// MARK: - inline edit

	@Test func inlineEditRootSaveAndCancelFoldOneToken() {
		let site = ElementID()
		let html = renderedWired(WebUIInlineEdit("v", state: .editing, id: site, onSave: { _ in [] }))
		let save = site.token.child("save").domID
		let cancel = site.token.child("cancel").domID
		#expect(attribute("id", in: html) == site.domID, "the root keeps the declared identity: \(html)")
		#expect(html.contains("id=\"\(save)\" data-component-id=\"\(save)\" data-event=\"click\""), "got: \(html)")
		#expect(html.contains("id=\"\(cancel)\""), "got: \(html)")
		#expect(Set([site.domID, save, cancel]).count == 3, "root, save and cancel are three ids")
	}

	// MARK: - tag & chip input

	@Test func tagRemoveFoldsTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUITag("beta", removable: true, id: site, onRemove: { _ in [] }))
		#expect(attributes("id", in: html) == [site.token.child("remove").domID], "got: \(html)")
	}

	@Test func chipInputRemoveButtonsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIChipInput(chips: ["a", "b"], id: site, onChange: { _ in [] }))
		let chips = (0..<2).map { site.token.child("chip").child($0).domID }
		#expect(attributes("id", in: html) == chips, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
	}

	@Test func toggleGroupChipsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIToggleGroup(options: [.init("a", "A", selected: true), .init("b", "B")],
		                                           id: site, onToggle: { _ in [] }))
		let chips = (0..<2).map { site.token.child("opt").child($0).domID }
		#expect(attribute("id", in: html) == site.domID, "got: \(html)")
		#expect(html.contains("id=\"\(chips[0])\""), "got: \(html)")
		#expect(html.contains("id=\"\(chips[1])\""), "got: \(html)")
	}

	// MARK: - toggle

	@Test func toggleInputFoldsTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIToggle("x", id: site, onChange: { _ in [] }))
		let expected = site.token.child("input").domID
		#expect(attribute("id", in: html) == expected, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == expected)
		#expect(attribute("data-event", in: html) == "change")
	}

	// MARK: - card input

	@Test func cardInputWiresItsLabelPairsWhenNamed() {
		let site = ElementID()
		let html = rendered(WebUICardInput(number: "4242", holder: "AB", id: site))
		let labels = attributes("for", in: html)
		let fields = attributes("id", in: html)
		#expect(labels == fields, "each label names its own field: \(html)")
		#expect(labels == [site.token.child("number").domID, site.token.child("holder").domID], "got: \(labels)")
	}

	@Test func cardInputWithoutAnIdentityKeepsItsBytes() {
		let html = rendered(WebUICardInput(number: "4242", holder: "AB", brand: .visa))
		#expect(attributes("for", in: html).isEmpty, "got: \(html)")
		#expect(attributes("id", in: html).isEmpty)
	}

	// MARK: - comms

	@Test func mentionOptionsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIMention(options: [.init("Dana", handle: "@dana")], id: site, onSelect: { _ in [] }))
		#expect(attributes("id", in: html) == [site.token.child("option").child(0).domID], "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.domID)
	}

	@Test func reactionsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIReactions(reactions: [.init("👍", count: 2)], id: site, onChange: { _ in [] }))
		#expect(attributes("id", in: html) == [site.token.child("r").child(0).domID], "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.domID)
	}

	// MARK: - the mint is per declaration

	@Test func autoMintedIDsAreDistinctPerComponent() {
		let slider = renderedWired(WebUISlider(50, onChange: { _ in [] }))
		let otp = renderedWired(WebUIOTP(length: 2, onChange: { _ in [] }))
		let sliderID = attribute("id", in: slider) ?? ""
		let otpID = attribute("id", in: otp) ?? ""
		#expect(sliderID.hasPrefix("i-") && otpID.hasPrefix("i-"), "got: \(sliderID) / \(otpID)")
		#expect(sliderID != otpID, "two declarations must not share one minted token")
	}

	// MARK: - banner

	/// the banner's typed door names the strip itself: the root renders the
	/// target's minted spelling, and the dismissal hands that same identity back
	/// as the `me` a patch addresses.
	@Test func bannerTypedRootSpellsTheDeclaredIdentity() {
		let site = ElementID()
		let html = renderedWired(WebUIBanner(message: "Saved", target: site).onDismiss { _, _ in [] })
		#expect(attribute("id", in: html) == site.domID, "the root spells the declared identity: \(html)")
		#expect(attribute("data-component-id", in: html) == "c0", "the close button is the routed control: \(html)")
		#expect(!html.contains(site.domID + "-close"), "the dismissal names no readable suffix: \(html)")
	}

	// MARK: - message scroller

	@Test func messageScrollerTakesStructuralChildren() {
		let nodes = rendered(WebUIMessageScroller(content: [Text("first").viewNode, Text("second").viewNode]))
		let erased = rendered(WebUIMessageScroller(content: [Text("first"), Text("second")]))
		#expect(nodes == erased, "both doors render one byte stream")
		#expect(nodes.contains(">secondfirst</div>"), "children stay in reverse dom order: \(nodes)")
	}

	// MARK: - the source census

	@Test func noSourceFileSpellsAnInterpolatedChildID() throws {
		let root = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()	// DesignSystemFormCommsIdentityTests.swift
			.deletingLastPathComponent()	// WebUITests
			.deletingLastPathComponent()	// Tests
		for path in [
			"Sources/WebUIDesignSystem/WebUIExtrasForm.swift",
			"Sources/WebUIDesignSystem/WebUIExtrasCommsState.swift",
			"Sources/WebUIDesignSystem/WebUIExtrasNavOverlay.swift",
		] {
			let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
			#expect(!text.contains(#"\(id)-"#), "\(path) still interpolates a child id")
			#expect(!text.contains(#"\($0)-"#), "\(path) still interpolates a child id")
			#expect(!text.contains(#"id: ""#), "\(path) still spells a child id literal")
		}
	}
}
