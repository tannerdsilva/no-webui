import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem

// U19 — the Form and Comms composites derive their child ids from one root
// identity instead of spelling `"<id>-suffix"`.
//
// a readable root keeps every byte the 1.x renderer emitted (`id: "tag"` still
// renders `tag-remove`), because a page that named its control by string already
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

	// MARK: - otp

	@Test func otpCellsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIOTP(length: 3, value: [1], id: site, onChange: { _ in .fragments([]) }))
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
			WebUIOTP(length: 2, id: site, onChange: { _ in .fragments([FragmentUpdate(id: "probe", html: "hit")]) }).markup.html
		}
		let cell = site.token.child("cell").child(1).domID
		#expect(html.contains("data-component-id=\"\(cell)\""), "got: \(html)")
		let outcome = await router.dispatch(EventData(component: ComponentID(domID: cell)!, event: .input))
		#expect(outcome.wireMessages.count == 1, "the folded cell id must reach the handler")
	}

	// MARK: - rating

	@Test func ratingReadableRootKeepsTheLegacySuffix() {
		let html = rendered(WebUIRating(4, id: "r", onChange: { _ in .fragments([]) }))
		#expect(attributes("id", in: html) == (1...5).map { "r-star-\($0)" }, "got: \(html)")
	}

	@Test func ratingStarsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIRating(3, max: 5, id: site, onChange: { _ in .fragments([]) }))
		let stars = (1...5).map { site.token.child("star").child($0).domID }
		#expect(attributes("id", in: html) == stars, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
	}

	// MARK: - multi select

	@Test func multiSelectOptionsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIMultiSelect(options: [.init("A"), .init("B")], id: site, onChange: { _ in .fragments([]) }))
		let options = (0..<2).map { site.token.child("opt").child($0).domID }
		#expect(attributes("id", in: html) == options, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
	}

	@Test func multiSelectRootWiresWithNoCallerID() {
		let html = renderedWired(WebUIMultiSelect(options: [.init("A"), .init("B")], onChange: { _ in .fragments([]) }))
		let root = attribute("data-component-id", in: html) ?? ""
		#expect(root.hasPrefix("i-"), "got: \(html)")
		#expect(attributes("id", in: html).allSatisfy { $0.hasPrefix("i-") })
	}

	// MARK: - inline edit

	@Test func inlineEditRootSaveAndCancelFoldOneToken() {
		let site = ElementID()
		let html = renderedWired(WebUIInlineEdit("v", state: .editing, id: site, onSave: { _ in .fragments([]) }))
		let save = site.token.child("save").domID
		let cancel = site.token.child("cancel").domID
		#expect(attribute("id", in: html) == site.domID, "the root keeps the declared identity: \(html)")
		// the save is the editing form's submit: the wiring pair rides the form,
		// the check is its submit control and the cancel a native reset.
		#expect(html.contains("<form data-component-id=\"\(save)\" data-event=\"submit\">"), "got: \(html)")
		#expect(html.contains("inline-edit__check\" type=\"submit\" id=\"\(save)\""), "got: \(html)")
		#expect(html.contains("inline-edit__pencil\" type=\"reset\" id=\"\(cancel)\""), "got: \(html)")
		#expect(Set([site.domID, save, cancel]).count == 3, "root, save and cancel are three ids")
	}

	// MARK: - tag & chip input

	@Test func tagRemoveFoldsTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUITag("beta", removable: true, id: site, onRemove: { _ in .fragments([]) }))
		#expect(attributes("id", in: html) == [site.token.child("remove").domID], "got: \(html)")
	}

	@Test func chipInputRemoveButtonsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIChipInput(chips: ["a", "b"], id: site, onChange: { _ in .fragments([]) }))
		let chips = (0..<2).map { site.token.child("chip").child($0).domID }
		#expect(attributes("id", in: html) == chips, "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID)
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
		let html = renderedWired(WebUIMention(options: [.init("Dana", handle: "@dana")], id: site, onSelect: { _ in .fragments([]) }))
		#expect(attributes("id", in: html) == [site.token.child("option").child(0).domID], "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.domID)
	}

	@Test func reactionsFoldTheDeclaredToken() {
		let site = ElementID()
		let html = renderedWired(WebUIReactions(reactions: [.init("👍", count: 2)], id: site, onChange: { _ in .fragments([]) }))
		#expect(attributes("id", in: html) == [site.token.child("r").child(0).domID], "got: \(html)")
		#expect(attribute("data-component-id", in: html) == site.domID)
	}

	// MARK: - the mint is per declaration

	@Test func autoMintedIDsAreDistinctPerComponent() {
		let multiSelect = renderedWired(WebUIMultiSelect(options: [.init("A")], onChange: { _ in .fragments([]) }))
		let otp = renderedWired(WebUIOTP(length: 2, onChange: { _ in .fragments([]) }))
		let multiSelectID = attribute("id", in: multiSelect) ?? ""
		let otpID = attribute("id", in: otp) ?? ""
		#expect(multiSelectID.hasPrefix("i-") && otpID.hasPrefix("i-"), "got: \(multiSelectID) / \(otpID)")
		#expect(multiSelectID != otpID, "two declarations must not share one minted token")
	}

	// MARK: - banner

	/// the banner's typed door names the strip itself: the root renders the
	/// target's minted spelling, and the dismissal hands that same identity back
	/// as the `me` a patch addresses.
	@Test func bannerTypedRootSpellsTheDeclaredIdentity() {
		let site = ElementID()
		let html = renderedWired(WebUIBanner(message: "Saved", target: site).onDismiss { _, _ in [] })
		#expect(attribute("id", in: html) == site.domID, "the root spells the declared identity: \(html)")
		#expect(attribute("data-component-id", in: html) == ComponentID(IDToken(rawHash: 0)).value, "the close button is the routed control: \(html)")
		#expect(!html.contains(site.domID + "-close"), "the dismissal names no readable suffix: \(html)")
	}

	// MARK: - message scroller

	@Test func messageScrollerTakesStructuralChildren() {
		let nodes = rendered(WebUIMessageScroller(content: [Text("first").viewNode, Text("second").viewNode]))
		#expect(nodes.contains(">secondfirst</div>"), "children stay in reverse dom order: \(nodes)")
	}

	// MARK: - stat card

	/// one `DOMTarget` names the card: the dom id, the routing id and the
	/// handler registration are one symbol, and `selected` announces the
	/// pressed state the card used to spell by hand.
	@Test func statCardTargetSpellsOneIdentityAndPressedState() {
		let site = ElementID()
		let html = renderedWired(WebUIStatCard("Users", value: "12", delta: "+4", selected: true, trend: .up, target: site, onTap: { _ in .fragments([]) }))
		#expect(attributes("id", in: html) == [site.domID], "one id, the target's: \(html)")
		#expect(attribute("data-component-id", in: html) == site.token.domID, "the button routes under the same token: \(html)")
		#expect(html.contains("aria-pressed=\"true\""), "selected announces its state: \(html)")
		#expect(html.contains("stat-card stat-card--accent"), "selected carries the accent ring: \(html)")
		#expect(html.contains("delta delta--up"), "the typed trend colours the delta: \(html)")
	}

	/// the typed door without a handler still names the card once and keeps
	/// the inert div bytes otherwise.
	@Test func statCardTargetWithoutHandlerIsInert() {
		let site = ElementID()
		let html = rendered(WebUIStatCard("Users", value: "12", selected: true, trend: .up, target: site))
		#expect(attributes("id", in: html) == [site.domID], "got: \(html)")
		#expect(attributes("data-component-id", in: html).isEmpty, "no handler, no wire: \(html)")
		#expect(html.contains("aria-pressed=\"true\""), "got: \(html)")
		#expect(!html.contains("<button"), "no onTap keeps the div: \(html)")
	}

	/// the typed trend's flat direction has its own muted delta class.
	@Test func statCardTypedTrendMapsFlat() {
		let html = rendered(WebUIStatCard("CPU", value: "40", delta: "steady", trend: .flat))
		#expect(html.contains("stat-card__delta delta delta--flat"), "got: \(html)")
		#expect(!html.contains("aria-pressed"), "an unselected inert card is not a toggle: \(html)")
	}

	/// the typed target routes the click under its own token.
	@Test func statCardTargetRoutesTheRegisteredHandler() async {
		let site = ElementID()
		let router = EventRouter()
		let seen = Mutex<Int>(0)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			WebUIStatCard("Users", value: "12", target: site, onTap: { _ in
				seen.withLock { $0 += 1 }
				return .refresh
			}).markup.html
		}
		#expect(html.contains("data-component-id=\"\(site.token.domID)\" data-event=\"click\""), "got: \(html)")
		let outcome = await router.dispatch(EventData(component: ComponentID(site.token), event: .click))
		#expect(seen.withLock { $0 } == 1)
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
	}

	/// the strip lays its cards out on the sheet's grid and names the group.
	@Test func statStripRendersTheLabeledGrid() {
		let html = rendered(WebUIStatStrip("Key metrics") {
			WebUIStatCard("A", value: "1")
			WebUIStatCard("B", value: "2")
		})
		#expect(html.hasPrefix("<div class=\"grid grid--4\" aria-label=\"Key metrics\">"), "got: \(html)")
		#expect(html.contains("stat-card__value\">1</div>"), "got: \(html)")
	}

	// MARK: - text editor

	/// the form-ready editor's change handler receives the posted value and its
	/// outcome is the one the handler answered.
	@Test func textEditorOutcomeHandlerRoutesItsValue() async {
		let router = EventRouter()
		let seen = Mutex<String>("")
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			TextEditor("draft", id: "te", name: "notes", onChange: { event in
				seen.withLock { $0 = event.value ?? "" }
				return .refresh
			}).markup.html
		}
		#expect(html.hasPrefix("<textarea class=\"textarea\" id=\"te\" name=\"notes\" rows=\"4\" data-component-id=\"\(ComponentID(seed: "te").value)\" data-event=\"input\">"), "got: \(html)")
		let outcome = await router.dispatch(EventData(
			component: ComponentID(seed: "te"),
			event: .input,
			data: ["value": .string("typed")]
		))
		#expect(seen.withLock { $0 } == "typed")
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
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
