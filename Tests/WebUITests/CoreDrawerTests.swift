import Testing
import WebUI
import WebUIWire

// `Drawer` is the drawer surface the two controls beside it address: a native
// modal `<dialog data-dialog>`, the aria contract, and the header / content /
// footer blocks a sheet styles.
//
// seven promises, pinned here:
//
// 1. the three doors settle one identity — a `DOMTarget`'s `idToken`, a
//    declaration-site `ElementID`'s `domID`, or the caller's string — and the
//    root id, the close target id and the title's id are all spelled from it.
// 2. the surface is a native modal dialog: the root is a `<dialog>` carrying
//    `data-dialog` (the WA-10 bridge calls `showModal()`), and — when there is
//    a title and an identity — an `aria-labelledby` reference that names the id
//    the title block renders. the browser owns the dialog role and modality.
// 3. the close control closes: a `form method="dialog"` submit, and — when
//    `onDismiss` is wired — the dialog itself carries the routing pair that
//    delivers Escape, a backdrop click and the close control to the same
//    server event.
// 4. the footer block exists only when the footer block yielded content.
// 5. `DrawerScrim(target:)` and `DrawerToggleButton(target:)` built from the
//    drawer's own target resolve to the id the surface renders.
// 6. the primitive is zero-css: the default carries no class, and an explicit
//    one lands on the root and nowhere else.
// 7. a `DrawerStyle` names one class per rendered block — panel, header, title,
//    close, content, footer — and nothing else: `.plain` is byte-equal to the
//    class-free default, a named slot marks the page as using the design
//    system, and a slot the caller left nil emits no attribute at all.
//
// every byte expectation compares whole documents: a reordered attribute, a
// lost marker or a stray wrapper is a failure rather than a detail.

// MARK: - fixtures

/// the drawer roots a page declares.
@IDScope
private enum DrawerTarget {
	case filters
	case rail
}

/// counts the handler invocations a routed click produced.
private actor DismissalProbe {
	private(set) var count = 0
	func record() { count += 1 }
}

// MARK: - helpers

/// every value one attribute name carries in a document, in document order.
///
/// the needle is ` name="`, so `aria-labelledby=` never answers for `id=`.
private func attributeValues(of name: String, in html: String) -> [String] {
	let needle = Array(" \(name)=\"".utf8)
	let bytes = Array(html.utf8)
	guard !needle.isEmpty, bytes.count >= needle.count else { return [] }
	var values: [String] = []
	var index = 0
	while index <= bytes.count - needle.count {
		var matched = true
		for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
			matched = false
			break
		}
		guard matched else {
			index += 1
			continue
		}
		let start = index + needle.count
		var end = start
		while end < bytes.count, bytes[end] != UInt8(ascii: "\"") { end += 1 }
		values.append(String(decoding: bytes[start..<end], as: UTF8.self))
		index = end + 1
	}
	return values
}

/// the first value one attribute name carries.
private func attribute(_ name: String, in html: String) -> String? {
	attributeValues(of: name, in: html).first
}

/// the minted spelling every element id, component id and aria reference shares.
private func isMintedID(_ value: String) -> Bool {
	guard value.hasPrefix("i-"), value.count == 10 else { return false }
	return value.dropFirst(2).allSatisfy { ("0"..."9").contains($0) || ("a"..."z").contains($0) }
}

// MARK: - the suite

@Suite("core drawer")
struct CoreDrawerTests {

	// MARK: - the three doors

	@Test("a drawer with no identity renders the bare panel")
	func stringDoorWithoutAnIdentity() {
		let html = Drawer { Text("body") }.markup.html
		#expect(
			html == "<dialog data-dialog><div><div>body</div></div></dialog>",
			"the bare drawer bytes moved: \(html)"
		)
		// no close control: a marker with no root to resolve would be a dead address
		#expect(!html.contains("data-drawer-toggle"), "a scrim shipped with no drawer root to address: \(html)")
		#expect(!html.contains("class="), "a class attribute shipped on the default drawer: \(html)")
		#expect(!html.contains("<button"), "a close control shipped with nothing to address: \(html)")
		#expect(!html.contains("data-dialog-close"), "a close target shipped with nothing to name: \(html)")
	}

	@Test("the caller-spelled door keeps the `<id>-<slot>` child spelling")
	func stringDoorPinsTheChildIDs() {
		let html = Drawer(id: "d1", title: "Filters") { Text("body") }.markup.html
		#expect(
			html == "<dialog id=\"d1\" data-dialog data-dialog-close=\"d1-close\" aria-labelledby=\"d1-title\"><div tabindex=\"-1\"><div><div id=\"d1-title\">Filters</div><form method=\"dialog\"><button type=\"submit\" id=\"d1-close\" aria-label=\"Close\">×</button></form></div><div>body</div></div></dialog>",
			"the string drawer bytes moved: \(html)"
		)
	}

	@Test("a dom target names the root and every marker aimed at it")
	func typedDoorSettlesOneIdentity() {
		let root = DrawerTarget.filters
		let closeID = root.token.child("drawer.close").domID
		let html = Drawer(target: root) { Text("body") }.markup.html
		#expect(
			html == "<dialog id=\"\(root.idToken)\" data-dialog data-dialog-close=\"\(closeID)\"><div tabindex=\"-1\"><div>body</div></div></dialog>",
			"the typed drawer bytes moved: \(html)"
		)
		#expect(isMintedID(root.idToken), "the target's id is not the minted spelling: \(root.idToken)")
	}

	@Test("a declaration site names the root by its token's spelling")
	func elementIDDoor() {
		let root = ElementID()
		let html = Drawer(target: root) { Text("body") }.markup.html
		#expect(attributeValues(of: "id", in: html) == [root.domID], "got: \(html)")
		#expect(attributeValues(of: "data-dialog-close", in: html) == [root.token.child("drawer.close").domID], "got: \(html)")
		#expect(attributeValues(of: "tabindex", in: html) == ["-1"], "the panel is not the focus target: \(html)")
	}

	// MARK: - the aria contract

	@Test("the surface is a native modal dialog and its title reference names the title block")
	func ariaContract() {
		let root = DrawerTarget.rail
		let titleID = root.token.child("drawer.title").domID
		let html = Drawer(target: root, title: "Filters") { Text("body") }.markup.html

		#expect(html.hasPrefix("<dialog "), "the root is not a native <dialog>: \(html)")
		#expect(html.contains(" data-dialog>") || html.contains(" data-dialog "), "the dialog lacks the driver marker: \(html)")
		#expect(attributeValues(of: "aria-labelledby", in: html) == [titleID], "got: \(html)")
		#expect(html.contains("<div id=\"\(titleID)\">Filters</div>"), "the title block did not render the referenced id: \(html)")
		#expect(!html.contains("role=\"dialog\""), "a native <dialog> needs no role attribute: \(html)")
		#expect(!html.contains("aria-modal"), "a native modal dialog needs no aria-modal attribute: \(html)")
	}

	@Test("a title with no identity ships no reference it cannot honour")
	func titleWithoutIdentity() {
		let html = Drawer(id: nil, title: "Filters") { Text("body") }.markup.html
		#expect(!html.contains("aria-labelledby"), "a reference shipped with nothing to name: \(html)")
		#expect(html.contains(">Filters</div>"), "the title block went missing: \(html)")
		#expect(attributeValues(of: "id", in: html).isEmpty, "an id shipped from a drawer with no identity: \(html)")
		#expect(!html.contains("<button"), "a close control shipped with nothing to address: \(html)")
	}

	// MARK: - the close control

	@Test("the close control routes its click to onDismiss")
	func closeRoutesToOnDismiss() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let probe = DismissalProbe()

		let html = RenderContext.$current.withValue(context) {
			Drawer(id: "d1", onDismiss: { _ in
				await probe.record()
				return .fragments([])
			}) {
				Text("body")
			}.markup.html
		}

		#expect(attributeValues(of: "data-component-id", in: html) == [ComponentID(seed: "d1-close").value], "got: \(html)")
		#expect(attributeValues(of: "data-event", in: html) == ["click"], "got: \(html)")
		#expect(html.hasPrefix("<dialog id=\"d1\" data-dialog data-dialog-close=\"d1-close\" data-component-id="),
			"the declared close event must ride the dialog so Escape and the backdrop map onto it: \(html)")
		#expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
		#expect(html.contains("<form method=\"dialog\"><button type=\"submit\" class=") || html.contains("<form method=\"dialog\"><button type=\"submit\" id=\"d1-close\""),
			"the close control is a form method=dialog submit: \(html)")

		let updates = await router.handle(EventData(component: ComponentID(seed: "d1-close"), event: "click", data: [:]))
		#expect(updates.isEmpty)
		let fired = await probe.count
		#expect(fired == 1, "the routed click did not reach onDismiss exactly once, got \(fired)")
	}

	@Test("a dismissal with no identity renders no close control")
	func dismissalNeedsAnIdentity() {
		let html = Drawer(onDismiss: { _ in .fragments([]) }) { Text("body") }.markup.html
		#expect(
			html == "<dialog data-dialog><div><div>body</div></div></dialog>",
			"an untitled, identity-less drawer grew a control: \(html)"
		)
	}

	// MARK: - the footer block

	@Test("the footer block exists only when the footer yielded content")
	func footerPresence() {
		let without = Drawer(id: "d1") { Text("body") }.markup.html
		let empty = Drawer(id: "d1") { Text("body") } footer: { .empty }.markup.html
		let present = Drawer(id: "d1") { Text("body") } footer: { Text("actions").viewNode }.markup.html

		#expect(
			without == "<dialog id=\"d1\" data-dialog data-dialog-close=\"d1-close\"><div tabindex=\"-1\"><div>body</div></div></dialog>",
			"the footer-less drawer bytes moved: \(without)"
		)
		#expect(empty == without, "an empty footer block left a wrapper behind: \(empty)")
		#expect(
			present == "<dialog id=\"d1\" data-dialog data-dialog-close=\"d1-close\"><div tabindex=\"-1\"><div>body</div><div>actions</div></div></dialog>",
			"the footer block did not land after the content: \(present)"
		)
	}

	// MARK: - pairing with the two controls

	@Test("the scrim and the toggle built from the drawer's target address the drawer")
	func controlsPairWithTheDrawer() {
		let root = DrawerTarget.rail
		let drawer = Drawer(target: root) { Text("body") }.markup.html
		let scrim = DrawerScrim(target: root).markup.html
		let toggle = DrawerToggleButton("Open", target: root, ariaLabel: "Open the drawer").markup.html

		let drawerID = attribute("id", in: drawer) ?? "<missing>"
		#expect(drawerID == root.idToken, "the drawer root moved: \(drawer)")
		// the toggle is the drawer's native invoker: commandfor names the dialog.
		#expect(attributeValues(of: "commandfor", in: toggle) == [drawerID], "the toggle addresses another drawer: \(toggle)")
		#expect(attributeValues(of: "command", in: toggle) == ["show-modal"], "the toggle does not open the dialog modally: \(toggle)")
		#expect(attributeValues(of: "aria-controls", in: toggle) == [drawerID], "the toggle controls another drawer: \(toggle)")
		#expect(!toggle.contains("data-drawer-toggle"), "the retired marker shipped on the toggle: \(toggle)")
		// the scrim's toggle marker is retired: a modal drawer's backdrop is ::backdrop.
		#expect(!scrim.contains("data-drawer-toggle"), "the retired marker shipped on the scrim: \(scrim)")
	}

	// MARK: - the two toggle doors

	@Test("the default toggle is a native invoker and carries no wired click")
	func toggleNativeInvokerCarriesNoWiring() {
		let root = DrawerTarget.rail
		let html = DrawerToggleButton("Open", target: root, ariaLabel: "Open the drawer").markup.html
		#expect(html.contains("commandfor=\"\(root.idToken)\" command=\"show-modal\""), "the invoker pair moved: \(html)")
		#expect(html.contains("aria-controls=\"\(root.idToken)\""), "the control relationship moved: \(html)")
		#expect(!html.contains("data-component-id"), "a native invoker ships no wired click: \(html)")
		#expect(!html.contains("data-event"), "a native invoker ships no wired click: \(html)")
	}

	@Test("a toggle with onOpen is a wired click control, symmetric with Drawer(onDismiss:)")
	func toggleOnOpenRoutesItsClick() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let probe = DismissalProbe()
		let root = DrawerTarget.rail

		let html = RenderContext.$current.withValue(context) {
			DrawerToggleButton("Open", id: "open-rail", target: root, ariaLabel: "Open the drawer", onOpen: { _ in
				await probe.record()
				return .refresh
			}).markup.html
		}
		#expect(html.contains("id=\"open-rail\""), "the caller's id lands on the toggle: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "open-rail").value)\" data-event=\"click\""),
			"the onOpen door wires the click: \(html)")
		#expect(html.contains("aria-controls=\"\(root.idToken)\""), "the control relationship survives: \(html)")
		#expect(!html.contains("commandfor"), "a wired toggle is not a native invoker: \(html)")
		#expect(!html.contains("data-drawer-toggle"), "the retired marker shipped: \(html)")

		let updates = await router.handle(EventData(component: ComponentID(seed: "open-rail"), event: "click", data: [:]))
		#expect(updates.isEmpty, "the handler answers .refresh (no fragment frame)")
		let fired = await probe.count
		#expect(fired == 1, "the routed click did not reach onOpen exactly once, got \(fired)")
	}

	@Test("the string door derives a wired identity when onOpen is given without an id")
	func toggleOnOpenDerivesRoutingIdentity() {
		let html = DrawerToggleButton("Open", target: "nav", ariaLabel: "Open the drawer", onOpen: { _ in .refresh }).markup.html
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "nav-drawer.toggle").value)\" data-event=\"click\""),
			"the derived routing identity is the target's toggle child: \(html)")
		#expect(!html.contains("commandfor"), "a wired toggle is not a native invoker: \(html)")
	}

	// MARK: - zero css opinion

	@Test("an explicit class lands on the root and nowhere else")
	func classLandsOnTheRoot() {
		let html = Drawer(id: "d1", title: "Filters", class: .init("sheet-drawer")) { Text("body") }.markup.html
		#expect(attributeValues(of: "class", in: html) == ["sheet-drawer"], "got: \(html)")
		#expect(html.hasPrefix("<dialog class=\"sheet-drawer\" id=\"d1\""), "the class is not the root's first attribute: \(html)")
	}

	// MARK: - the style door

	/// the sheet's own drawer words, spelled here rather than imported: this
	/// suite pins the primitive, and the design system's `.drawer` preset is the
	/// fixture page's proof.
	private static let sheetStyle = DrawerStyle(
		panel: "drawer__panel",
		header: "drawer__header",
		title: "drawer__title",
		close: "drawer__close",
		content: "drawer__content",
		footer: "drawer__footer",
		scrim: "drawer__scrim"
	)

	@Test("a style names one class per block, and no block twice")
	func styleNamesOneClassPerBlock() {
		let html = Drawer(
			id: "d1",
			title: "Filters",
			class: ClassName("drawer drawer--right"),
			style: Self.sheetStyle
		) {
			Text("body")
		} footer: {
			Text("actions").viewNode
		}.markup.html

		#expect(
			html == "<dialog class=\"drawer drawer--right\" id=\"d1\" data-dialog data-dialog-close=\"d1-close\" aria-labelledby=\"d1-title\"><div class=\"drawer__panel\" tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\" id=\"d1-title\">Filters</div><form method=\"dialog\"><button type=\"submit\" class=\"drawer__close\" id=\"d1-close\" aria-label=\"Close\">×</button></form></div><div class=\"drawer__content\">body</div><div class=\"drawer__footer\">actions</div></div></dialog>",
			"the styled drawer bytes moved: \(html)"
		)
		// the census the structure depends on: one class attribute per block, in
		// document order, and none on any other element. the scrim is the
		// browser's ::backdrop now, so no scrim block renders.
		#expect(
			attributeValues(of: "class", in: html) == [
				"drawer drawer--right",
				"drawer__panel",
				"drawer__header",
				"drawer__title",
				"drawer__close",
				"drawer__content",
				"drawer__footer",
			],
			"the class bag did not land one word per block: \(html)"
		)
	}

	@Test("the style is plain by default, and .plain names no slot")
	func plainIsTheDefault() {
		let bare = Drawer(id: "d1", title: "Filters") { Text("body") }.markup.html
		let explicit = Drawer(id: "d1", title: "Filters", style: .plain) { Text("body") }.markup.html
		#expect(bare == explicit, "an explicit .plain moved the bytes: \(explicit)")
		#expect(!bare.contains("class="), "the plain drawer grew a class: \(bare)")
	}

	@Test("a slot the caller left nil emits no attribute on its block")
	func unnamedSlotsStayClassFree() {
		let html = Drawer(id: "d1", title: "Filters", style: DrawerStyle(panel: "drawer__panel")) {
			Text("body")
		}.markup.html
		#expect(attributeValues(of: "class", in: html) == ["drawer__panel"], "got: \(html)")
		// the unnamed blocks are still there — only their class is absent.
		#expect(
			html.contains("<form method=\"dialog\"><button type=\"submit\" id=\"d1-close\" aria-label=\"Close\">"),
			"the class-free close control moved: \(html)"
		)
		#expect(html.contains("<div><div id=\"d1-title\">Filters</div>"), "the class-free header moved: \(html)")
		#expect(!html.contains("data-drawer-toggle"), "the retired scrim marker shipped: \(html)")
	}

	@Test("a named slot marks the page as using the design system")
	func styleMarksTheDesignSystem() {
		// `.class(ClassName(…))` would produce the same bytes and drop the flag,
		// because a sheet component name is not in the wire leaf's control
		// census: only the `.sheetClass` door marks `usesDesignSystem`.
		var panelStyle: DocumentManifest? = DocumentManifest()
		var panelBuffer = HTMLBuffer()
		Drawer(id: "d1", style: DrawerStyle(panel: "drawer__panel")) { Text("body") }
			.viewNode.render(into: &panelBuffer, harvesting: &panelStyle)
		#expect(panelStyle?.usesDesignSystem == true, "the panel slot did not mark the page")

		// the header slot rides the same door: it is a block of the surface too.
		var headerStyle: DocumentManifest? = DocumentManifest()
		var headerBuffer = HTMLBuffer()
		Drawer(id: "d1", title: "t", style: DrawerStyle(header: "drawer__header")) { Text("body") }
			.viewNode.render(into: &headerBuffer, harvesting: &headerStyle)
		#expect(headerStyle?.usesDesignSystem == true, "the header slot did not mark the page")

		// and the plain drawer marks nothing: the primitive stays sheet-agnostic.
		var plainManifest: DocumentManifest? = DocumentManifest()
		var plainBuffer = HTMLBuffer()
		Drawer(id: "d1", title: "Filters") { Text("body") }
			.viewNode.render(into: &plainBuffer, harvesting: &plainManifest)
		#expect(plainManifest?.usesDesignSystem == false, "the plain drawer claimed framework markup")
	}

	// MARK: - escaping

	@Test("a hostile id and title stay inert")
	func hostileInputEscapes() {
		let html = Drawer(id: "d\" onload=\"x", title: "<t>&") { Text("&") }.markup.html
		#expect(!html.contains("onload=\"x\""), "an id escaped its attribute: \(html)")
		#expect(html.contains("id=\"d&quot; onload=&quot;x\""), "the id did not escape: \(html)")
		#expect(html.contains("&lt;t&gt;&amp;"), "the title did not escape: \(html)")
	}
}
