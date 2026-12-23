import Testing
import WebUI
import WebUIWire

// `U16` gives the core overlays and form controls a typed identity.
//
// five promises, pinned here:
//
// 1. every typed door spells the id its symbol renders — a `DOMTarget`'s
//    `idToken`, a declaration-site `ElementID`'s `domID` — and every string
//    door keeps the bytes it shipped before the door existed.
// 2. `Dialog` derives one title identity from its overlay's symbol, hands it to
//    the content closure, and names it in the card's `aria-labelledby`, so the
//    heading and the reference cannot drift — including inside a render scope,
//    where the overlay's own id folds and the derived title does not.
// 3. `DrawerToggleButton` speaks the native invoker pair from one symbol:
//    `commandfor` names the drawer's `<dialog data-dialog>` and
//    `command="show-modal"` opens it modally, beside its own `id` and the
//    `aria-controls` relationship (WA-16 retired the `data-drawer-toggle`
//    marker). `DrawerScrim` ships no toggle marker and no control relationship,
//    because it is `aria-hidden` and a modal drawer's backdrop is `::backdrop`.
// 4. a routing pair is settled from the same symbol as the element it sits on:
//    `Menu` retargets an id-less control to its root, and `Toggle`/`Switch`
//    route under the input's own identity.
// 5. the auto-minted doors (`Dialog()` with no overlay, `Popover(focusReturn:)`,
//    `Canvas(width:height:)`) mint the identity the framework owns and render
//    the same `i-<8 base36>` spelling every `DOMTarget` renders.

// MARK: - fixtures

/// the dom targets a page declares: one per control under test.
@IDScope
private enum ControlTarget {
	case dialog
	case drawer
	case popover
	case opener
	case menu
	case toggle
	case surface
	case drop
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
private func isMintedID(_ value: String?) -> Bool {
	guard let value, value.hasPrefix("i-"), value.count == 10 else { return false }
	return value.dropFirst(2).allSatisfy { ("0"..."9").contains($0) || ("a"..."z").contains($0) }
}

// MARK: - the suite

@Suite("typed core controls")
struct TypedCoreControlsTests {

	// MARK: - Dialog

	@Test("the dialog string door keeps its bytes")
	func dialogStringDoorIsUnchanged() {
		let html = Dialog(titleID: "t1") { Text("body") }.markup.html
		#expect(
			html == "<div id=\"modal-overlay\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"t1\">body</div></div>",
			"the string door's bytes moved: \(html)"
		)
	}

	@Test("a dialog target names the overlay and derives the title pair")
	func dialogTargetDerivesTheTitle() {
		let root = ControlTarget.dialog
		let title = Dialog.Title(root: root)
		let html = Dialog(id: root) { heading in
			Element(.h2, [.id(heading)]) { Text("Confirm") }
		}.markup.html

		#expect(
			html == "<div id=\"\(root.idToken)\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"\(title.idToken)\"><h2 id=\"\(title.idToken)\">Confirm</h2></div></div>",
			"the typed dialog bytes moved: \(html)"
		)
		// the title is a derived identity, not the overlay's own id
		#expect(title.idToken != root.idToken)
		#expect(isMintedID(title.idToken))
	}

	@Test("two dialog roots derive two title ids from one declaration")
	func dialogTitlesFollowTheirRoots() {
		#expect(Dialog.Title(root: ControlTarget.dialog).idToken != Dialog.Title(root: ControlTarget.drawer).idToken)
		// and a root derives the same title on every render
		#expect(Dialog.Title(root: ControlTarget.dialog).idToken == Dialog.Title(root: ControlTarget.dialog).idToken)
	}

	@Test("a dialog ElementID folds its overlay and keeps the pair together")
	func dialogElementIDFoldsInAScope() {
		let overlay = ElementID()
		let title = Dialog.Title(root: overlay)
		let view = Dialog(id: overlay) { heading in
			Element(.h2, [.id(heading)]) { Text("T") }
		}

		// at the root the declaration renders itself, and the pair names it
		let plain = view.markup.html
		#expect(plain == "<div id=\"\(overlay.domID)\"><div role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"\(title.idToken)\"><h2 id=\"\(title.idToken)\">T</h2></div></div>", "got: \(plain)")

		// inside a scope the overlay's id folds with the scope; the derived title
		// is absolute, so the heading and the reference still agree
		let scope = IDToken.root.child(9)
		let scoped = view.viewNode.idScope(9).markup.html
		let folded = scope.scoped(overlay).domID
		#expect(folded != overlay.domID, "the scope did not fold the overlay id: \(folded)")
		#expect(attributeValues(of: "id", in: scoped) == [folded, title.idToken], "got: \(scoped)")
		#expect(attribute("aria-labelledby", in: scoped) == title.idToken, "got: \(scoped)")
	}

	@Test("the overlay-less dialog mints its title pair")
	func dialogMintsItsTitleWithoutAnOverlay() {
		let html = Dialog { heading in
			Element(.h2, [.id(heading)]) { Text("T") }
		}.markup.html

		// no placement id: the overlay is the bare div a styled modal takes
		#expect(!html.contains("<div id="), "an overlay id shipped from the minting door: \(html)")
		let labelled = attribute("aria-labelledby", in: html)
		let heading = attribute("id", in: html)
		#expect(isMintedID(labelled), "the minted title is not an i- spelling: \(html)")
		#expect(labelled == heading, "the title heading and its reference drifted: \(html)")
	}

	// MARK: - Drawer

	@Test("the drawer string doors keep their bytes")
	func drawerStringDoorsAreUnchanged() {
		let toggle = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open menu").markup.html
		#expect(
			toggle == "<button type=\"button\" commandfor=\"nav\" command=\"show-modal\" aria-expanded=\"false\" aria-label=\"Open menu\">Menu</button>",
			"the string toggle moved: \(toggle)"
		)
		let scrim = DrawerScrim(target: "nav").markup.html
		#expect(scrim == "<div aria-hidden=\"true\"></div>", "the string scrim moved: \(scrim)")
	}

	@Test("one drawer target names the toggle's id, its controls and its invoker target")
	func drawerToggleSpeaksThreeAttributes() {
		let root = ControlTarget.drawer
		let own = root.token.child("drawer.toggle").domID
		let html = DrawerToggleButton("Menu", target: root, ariaLabel: "Open menu").markup.html

		#expect(
			html == "<button type=\"button\" id=\"\(own)\" commandfor=\"\(root.idToken)\" command=\"show-modal\" aria-controls=\"\(root.idToken)\" aria-expanded=\"false\" aria-label=\"Open menu\">Menu</button>",
			"the typed toggle bytes moved: \(html)"
		)
		#expect(attributeValues(of: "aria-controls", in: html) == attributeValues(of: "commandfor", in: html))
		#expect(attributeValues(of: "commandfor", in: html) == [root.idToken])
		#expect(attributeValues(of: "command", in: html) == ["show-modal"])
		#expect(!html.contains("data-drawer-toggle"), "the retired marker shipped: \(html)")
	}

	@Test("a drawer named by a declaration site folds one symbol into all three")
	func drawerToggleFromAnElementID() {
		let root = ElementID()
		let html = DrawerToggleButton("Menu", target: root, ariaLabel: "Open menu", expanded: true).markup.html

		#expect(attributeValues(of: "commandfor", in: html) == [root.domID], "got: \(html)")
		#expect(attributeValues(of: "aria-controls", in: html) == [root.domID], "got: \(html)")
		#expect(attributeValues(of: "id", in: html) == [root.token.child("drawer.toggle").domID], "got: \(html)")
		#expect(html.contains("aria-expanded=\"true\""), "got: \(html)")
	}

	@Test("the scrim speaks no marker and no control relationship")
	func drawerScrimFromATarget() {
		let html = DrawerScrim(target: ControlTarget.drawer).markup.html
		#expect(
			html == "<div aria-hidden=\"true\"></div>",
			"the typed scrim bytes moved: \(html)"
		)
		// a hidden backdrop is not a control: no aria-controls on it
		#expect(!html.contains("aria-controls"), "the scrim claimed a control relationship: \(html)")
		#expect(!html.contains("data-drawer-toggle"), "the retired scrim marker shipped: \(html)")
	}

	@Test("a scrim named by a declaration site speaks its id and hidden state")
	func drawerScrimFromAnElementID() {
		let root = ElementID()
		let html = DrawerScrim(id: "sc", target: root).markup.html
		#expect(
			html == "<div id=\"sc\" aria-hidden=\"true\"></div>",
			"the typed scrim bytes moved: \(html)"
		)
	}

	// MARK: - Popover

	@Test("a popover root and its focus return are two typed identities")
	func popoverRootAndFocusReturn() {
		let html = Popover(
			root: ControlTarget.popover,
			openSerial: 1,
			focusReturn: FocusReturn(id: ControlTarget.opener)
		) {
			Text("tip")
		}.markup.html

		#expect(
			html == "<div id=\"\(ControlTarget.popover.idToken)\" popover data-popover data-focus-return=\"\(ControlTarget.opener.idToken)\">tip</div>",
			"the typed popover bytes moved: \(html)"
		)
	}

	@Test("the focus-return door mints the layer's own root")
	func popoverMintsItsRootFromTheTrigger() {
		let html = Popover(focusReturn: ControlTarget.opener, openSerial: 1) { Text("tip") }.markup.html
		#expect(attributeValues(of: "data-focus-return", in: html) == [ControlTarget.opener.idToken], "got: \(html)")
		#expect(isMintedID(attribute("id", in: html)), "the minted root is not an i- spelling: \(html)")
		#expect(html.contains(" popover data-popover data-focus-return=\""), "the server-open marker moved: \(html)")
		#expect(html.hasSuffix("\">tip</div>"), "the open panel's root moved: \(html)")
	}

	@Test("the popover string door keeps its bytes")
	func popoverStringDoorIsUnchanged() {
		let html = Popover(id: "p1", class: ClassName("pop"), openSerial: 2, focusReturn: "opener") {
			Text("body")
		}.markup.html
		#expect(
			html == "<div class=\"pop\" id=\"p1\" popover data-popover data-focus-return=\"opener\">body</div>",
			"the string door's bytes moved: \(html)"
		)
	}

	@Test("an ElementID popover root folds into the render scope")
	func popoverElementIDFoldsInAScope() {
		let root = ElementID()
		let view = Popover(root: root, openSerial: 1) { Text("body") }
		#expect(attribute("id", in: view.markup.html) == root.domID, "got: \(view.markup.html)")
		let scoped = view.viewNode.idScope(11).markup.html
		#expect(attribute("id", in: scoped) == IDToken.root.child(11).scoped(root).domID, "got: \(scoped)")
	}

	// MARK: - Menu

	@Test("a menu root retargets an id-less control to its own symbol")
	func menuRetargetsTheControl() {
		let control = ControlBinding(event: .click, outcome: { _ in .refresh })
		let html = Menu(root: ControlTarget.menu, openSerial: 4, control: control) { Text("body") }.markup.html

		#expect(
			html == "<div id=\"\(ControlTarget.menu.idToken)\" popover data-popover data-component-id=\"\(ControlTarget.menu.idToken)\" data-event=\"click\" role=\"menu\" data-roving>body</div>",
			"the typed menu bytes moved: \(html)"
		)
	}

	@Test("a control that already names a component keeps it")
	func menuKeepsAnExplicitComponent() {
		let control = ControlBinding(id: ComponentID(seed: "elsewhere"), event: .click, outcome: { _ in .refresh })
		let html = Menu(root: ControlTarget.menu, control: control) { Text("body") }.markup.html
		#expect(attributeValues(of: "data-component-id", in: html) == [ComponentID(seed: "elsewhere").value], "got: \(html)")
		#expect(attributeValues(of: "id", in: html) == [ControlTarget.menu.idToken], "got: \(html)")
	}

	@Test("the menu string door keeps its bytes and its minted pair")
	func menuStringDoorIsUnchanged() {
		#expect(Menu { Text("body") }.markup.html == "<div role=\"menu\" data-roving>body</div>")
		#expect(Menu(openSerial: 3) { Text("body") }.markup.html == "<div popover data-popover role=\"menu\" data-roving>body</div>")
	}

	@Test("a menu named by a declaration site routes under it at the root")
	func menuElementIDRoot() {
		let root = ElementID()
		let control = ControlBinding(event: .click, outcome: { _ in .refresh })
		let html = Menu(root: root, control: control) { Text("body") }.markup.html
		#expect(attributeValues(of: "id", in: html) == [root.domID], "got: \(html)")
		#expect(attributeValues(of: "data-component-id", in: html) == [root.domID], "got: \(html)")
	}

	// MARK: - Switch and Toggle

	@Test("the switch string door keeps its bytes")
	func switchStringDoorIsUnchanged() {
		let html = Toggle(id: "s1", isOn: true, value: "on", ariaLabel: "Notify").markup.html
		#expect(
			html == "<label><input type=\"checkbox\" id=\"s1\" checked value=\"on\" aria-label=\"Notify\" data-no-restore><span><span></span></span></label>",
			"the string door's bytes moved: \(html)"
		)
	}

	@Test("a switch target names the input and its routing pair")
	func switchTargetNamesTheInput() {
		let root = ControlTarget.toggle
		let html = Toggle(id: root, isOn: false, onChange: { _ in }).markup.html
		#expect(attributeValues(of: "id", in: html) == [root.idToken], "got: \(html)")
		#expect(attributeValues(of: "data-component-id", in: html) == [root.idToken], "got: \(html)")
		#expect(html.hasPrefix("<label><input type=\"checkbox\" id=\"\(root.idToken)\""), "got: \(html)")
	}

	@Test("a toggle target lands on the switch input")
	func toggleTargetNamesTheInput() {
		let root = ControlTarget.toggle
		// the headless door names no classes: `.toggleStyle(.switch)` selects the
		// shape, and a styled switch passes its own class slots
		let html = Toggle(id: root, isOn: true, ariaLabel: "Notify", onChange: { _ in })
			.toggleStyle(.switch)
			.markup.html
		#expect(
			html == "<label><input type=\"checkbox\" id=\"\(root.idToken)\" checked aria-label=\"Notify\" data-no-restore data-component-id=\"\(root.idToken)\" data-event=\"change\"><span><span></span></span></label>",
			"the typed toggle bytes moved: \(html)"
		)
	}

	@Test("a toggle ElementID folds the input and keeps the binding")
	func toggleElementIDFoldsInAScope() {
		let input = ElementID()
		let view = Toggle(id: input, isOn: false, onChange: { _ in }).toggleStyle(.switch).viewNode
		let scope = IDToken.root.child(12)
		let html = view.idScope(12).markup.html
		#expect(attributeValues(of: "id", in: html) == [scope.scoped(input).domID], "got: \(html)")
		// the binding keeps the declaration the router registered
		#expect(attributeValues(of: "data-component-id", in: html) == [input.domID], "got: \(html)")
	}

	// MARK: - Canvas

	@Test("a canvas target and an ElementID both spell the surface id")
	func canvasTypedDoors() {
		#expect(
			Canvas(id: ControlTarget.surface, width: 640, height: 480).markup.html
				== "<canvas id=\"\(ControlTarget.surface.idToken)\" width=\"640\" height=\"480\">"
		)
		let local = ElementID()
		#expect(
			Canvas(id: local, width: 1, height: 2).markup.html == "<canvas id=\"\(local.domID)\" width=\"1\" height=\"2\">"
		)
		// the string door is verbatim
		#expect(Canvas(id: "game", width: 640, height: 480).markup.html == "<canvas id=\"game\" width=\"640\" height=\"480\">")
	}

	@Test("the unnamed canvas mints its own id")
	func canvasMintsAnID() {
		let html = Canvas(width: 10, height: 20).markup.html
		#expect(isMintedID(attribute("id", in: html)), "the minted canvas id is not an i- spelling: \(html)")
		#expect(html.hasSuffix("\" width=\"10\" height=\"20\">"), "got: \(html)")
		#expect(Canvas(width: 10, height: 20).markup.html == html, "a re-render minted a different id")
	}

	// MARK: - UploadZone

	@Test("an upload zone target names the root and its routing pair")
	func uploadZoneTargetNamesThePair() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let root = ControlTarget.drop
		let html = RenderContext.$current.withValue(context) {
			UploadZone(root: root, destination: .attachments, route: "/upload", onComplete: { _ in }) {
				Text("body")
			}.markup.html
		}

		#expect(
			html == "<div id=\"\(root.idToken)\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\" data-component-id=\"\(root.idToken)\" data-event=\"upload-complete\">body<input type=\"file\" hidden></div>",
			"the typed zone bytes moved: \(html)"
		)
		#expect(router.handlerCount == 1, "the zone registered \(router.handlerCount) handlers")
	}

	@Test("the upload zone string door keeps its bytes")
	func uploadZoneStringDoorIsUnchanged() {
		let html = UploadZone(destination: .attachments, route: "/upload") { Text("body") }.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\">body<input type=\"file\" hidden></div>",
			"the string door's bytes moved: \(html)"
		)
	}

	@Test("an upload zone named by a declaration site routes under the declaration")
	func uploadZoneElementIDRoot() {
		let root = ElementID()
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			UploadZone(root: root, destination: .attachments, route: "/upload", onComplete: { _ in }) {
				Text("body")
			}.markup.html
		}

		#expect(attributeValues(of: "id", in: html) == [root.domID], "got: \(html)")
		#expect(attributeValues(of: "data-component-id", in: html) == [root.domID], "got: \(html)")
		#expect(router.handlerCount == 1, "the zone registered \(router.handlerCount) handlers")
	}
}
