import Testing
import WebUI
import WebUIWire

// the typed identifier doors `U07` lands on the attribute register.
//
// five promises, pinned here:
//
// 1. `ElementAttribute` carries the identity as a concrete `IDToken` or
//    `ElementID` — never an existential — and renders the same `id=` / `for=` /
//    `data-testid` bytes the string doors render.
// 2. an anchor's id is its fragment slug, rendered verbatim: the token doors
//    keep the rendered spelling rather than assuming the opaque one.
// 3. an id-bearing typed door settles the stable identity exactly like `.id`,
//    so a typed id is the id the arena reports and a patch can target.
// 4. `Aria`'s identity doors name `aria-labelledby` / `aria-describedby` /
//    `aria-controls` with that same rendered id.
// 5. the behavior and drag-drop doors mint the client-facing spelling from a
//    `StorageKey` / `DragGroup` conformance instead of trusting a string.

// MARK: - the typed byte door

/// the typed attribute door's bytes, as text — the string-free spelling of the
/// pair `render()` builds. the identity assertions below keep the `render()`
/// expectation and compare the byte door beside it.
private func typedAttributeText(_ value: some HTMLAttributeWritable) -> String {
	var bytes: [UInt8] = []
	value.writeAttribute(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

// MARK: - fixtures

/// a typed dom-id scope of the shape a page declares.
@IDScope
private enum PanelTarget {
	case panel
	case rows
}

/// a declaration-site id, minted once for the whole suite.
private let localID = ElementID()

/// a readable anchor: its id is its slug, never its token.
private let typographyAnchor = AnchorTarget("typography")

/// an anchor scope that is not a dom target, so the `.anchor(_:)` factory is
/// exercised through the protocol rather than through `AnchorTarget`'s double
/// conformance.
private struct SectionScope: AnchorScope {
	let fragmentSlug: String
}

/// a raw-value board name, so a `DragGroup` conformance is one word.
private enum BoardGroup: String, DragGroup {
	case board
}

/// a raw-value storage key, so a `StorageKey` conformance is one word.
private enum ComposerKey: String, StorageKey {
	case composer
}

/// a raw-value test hook, the shape a smoke gate addresses.
private enum GateHook: String, TestHook {
	case increment = "btn-inc"
}

// MARK: - helpers

/// the complete attribute text one case ships: `serializeAttr` emits the
/// leading space, so the joined form splices straight into an opening tag.
private func text(_ attribute: ElementAttribute) -> String {
	attribute.parsed().map(serializeAttr).joined()
}

/// one view's served html, through the arena the server uses.
private func markup(_ view: some View) -> String { view.markup.html }

/// a compile probe: the value is `Sendable`, so the payloads it carries are.
private func requiringSendable<T: Sendable>(_ value: T) -> T { value }

@Suite("typed identifier attributes")
struct TypedIdentifierAttributesTests {

	// MARK: - ElementAttribute identity doors

	@Test("the token and element-id doors render the id spelling")
	func idDoorsRenderTheSpelling() {
		let token = PanelTarget.panel.token

		#expect(text(.idToken(token)) == " id=\"\(token.domID)\"")
		#expect(text(.scopedID(localID)) == " id=\"\(localID.domID)\"")
		#expect(text(.id(PanelTarget.panel)) == " id=\"\(PanelTarget.panel.idToken)\"")
		#expect(text(.id(localID)) == " id=\"\(localID.domID)\"")

		// the string door is untouched: same bytes, still verbatim.
		#expect(text(.id("legacy-id")) == " id=\"legacy-id\"")
	}

	@Test("an anchor is its slug, not its opaque token")
	func anchorDoorRendersTheSlug() {
		#expect(typographyAnchor.idToken == "typography")
		#expect(text(.anchor(typographyAnchor)) == " id=\"typography\"")
		#expect(text(.anchor(typographyAnchor)) != " id=\"\(typographyAnchor.token.domID)\"")
		#expect(text(.anchorID("typography")) == text(.anchor(typographyAnchor)))

		// the factory takes the protocol, so a readable scope that is not a
		// dom target is still a first-class id source.
		#expect(text(.anchor(SectionScope(fragmentSlug: "section-two"))) == " id=\"section-two\"")
	}

	@Test("the for doors render the label reference")
	func forDoorsRenderTheReference() {
		let token = PanelTarget.rows.token

		#expect(text(.forToken(token)) == " for=\"\(token.domID)\"")
		#expect(text(.scopedFor(localID)) == " for=\"\(localID.domID)\"")
		#expect(text(.for(localID)) == " for=\"\(localID.domID)\"")
		#expect(text(.for(PanelTarget.rows)) == " for=\"\(PanelTarget.rows.idToken)\"")
		#expect(text(.for("legacy-for")) == " for=\"legacy-for\"")

		// an anchor reference is the slug, so a label and its anchor agree.
		#expect(text(.for(typographyAnchor)) == " for=\"typography\"")
	}

	@Test("the test hook door ships data-testid beside the opaque id")
	func testHookDoor() {
		#expect(text(.testHook(GateHook.increment)) == " data-testid=\"btn-inc\"")
		#expect(text(.testHook("raw-hook")) == " data-testid=\"raw-hook\"")

		// both attributes ride one element: the hook stays readable while the
		// id stays opaque, which is the whole point of the pair.
		let token = PanelTarget.panel.token
		let html = markup(Element(.div, [.idToken(token), .testHook(GateHook.increment)]) { Text("x") })
		#expect(html == "<div id=\"\(token.domID)\" data-testid=\"btn-inc\">x</div>", "got: \(html)")
	}

	@Test("a typed id settles the stable identity the string door settles")
	func typedIDIsTheStableIdentity() {
		let token = PanelTarget.panel.token
		let byToken = Element(.div, [.idToken(token)]) { Text("x") }
		let byScoped = Element(.div, [.scopedID(localID)]) { Text("x") }

		#expect(byToken.viewNode.stableID == token.domID)
		#expect(byScoped.viewNode.stableID == localID.domID)
		#expect(markup(byToken) == "<div id=\"\(token.domID)\">x</div>")
	}

	@Test("a typed id and a string id fold to one attribute, first wins")
	func typedIDMergesWithTheStringDoor() {
		let token = PanelTarget.panel.token

		let typedFirst = markup(Element(.div, [.idToken(token), .id("legacy-id")]) { Text("x") })
		#expect(typedFirst == "<div id=\"\(token.domID)\">x</div>", "got: \(typedFirst)")

		let stringFirst = markup(Element(.div, [.id("legacy-id"), .scopedID(localID)]) { Text("x") })
		#expect(stringFirst == "<div id=\"legacy-id\">x</div>", "got: \(stringFirst)")
	}

	@Test("a batch bag settles a typed id as its stable identity")
	func batchBagTypedID() {
		let token = PanelTarget.rows.token
		let settled = Div { Text("x") }.attributes([.idToken(token)])

		#expect(settled.stableID == token.domID)
		#expect(markup(settled) == "<div id=\"\(token.domID)\">x</div>")

		// a root that already names an id shadows the batch's typed id: the
		// typed door does not get to steal an identity the root already ships.
		let rooted = Div(id: "root-id") { Text("x") }.attributes([.idToken(token)])
		#expect(rooted.stableID == "root-id")
		#expect(markup(rooted) == "<div id=\"root-id\">x</div>")

		// an anchor settles its readable slug, not its opaque token.
		let anchor = Element(.div, [.anchor(typographyAnchor)]) { Text("x") }
		#expect(anchor.viewNode.stableID == "typography")
		#expect(markup(anchor) == "<div id=\"typography\">x</div>")
	}

	// MARK: - Aria identity doors

	@Test("the aria token doors name the cross-reference")
	func ariaTokenDoors() {
		let token = PanelTarget.panel.token

		#expect(Aria.labelledbyToken(token).key == "aria-labelledby")
		#expect(Aria.describedbyToken(token).key == "aria-describedby")
		#expect(Aria.controlsToken(token).key == "aria-controls")
		#expect(Aria.labelledbyToken(token).value == token.domID)
		#expect(Aria.labelledbyToken(token).render() == " aria-labelledby=\"\(token.domID)\"")
		#expect(typedAttributeText(Aria.labelledbyToken(token)) == " aria-labelledby=\"\(token.domID)\"")
	}

	@Test("the aria scoped doors carry a declaration-site id")
	func ariaScopedDoors() {
		#expect(Aria.labelledbyScoped(localID).render() == " aria-labelledby=\"\(localID.domID)\"")
		#expect(typedAttributeText(Aria.labelledbyScoped(localID)) == " aria-labelledby=\"\(localID.domID)\"")
		#expect(Aria.describedbyScoped(localID).render() == " aria-describedby=\"\(localID.domID)\"")
		#expect(typedAttributeText(Aria.describedbyScoped(localID)) == " aria-describedby=\"\(localID.domID)\"")
		#expect(Aria.controlsScoped(localID).render() == " aria-controls=\"\(localID.domID)\"")
		#expect(typedAttributeText(Aria.controlsScoped(localID)) == " aria-controls=\"\(localID.domID)\"")
	}

	@Test("the aria factories use the rendered id")
	func ariaFactories() {
		let target = PanelTarget.panel

		#expect(Aria.labelledby(target) == Aria.labelledby(target.idToken))
		#expect(Aria.describedby(target).render() == Aria.describedbyToken(target.token).render())
		#expect(Aria.controls(target).render() == Aria.controlsToken(target.token).render())
		#expect(Aria.labelledby(localID) == Aria.labelledbyScoped(localID))
		#expect(Aria.describedby(localID) == Aria.describedbyScoped(localID))
		#expect(Aria.controls(localID) == Aria.controlsScoped(localID))

		// an anchor's rendered id is its slug, so the factory follows it.
		#expect(Aria.labelledby(typographyAnchor) == Aria.labelledby("typography"))
	}

	// MARK: - BehaviorModifiers identity doors

	@Test("the typed focus and navigation doors spell the string doors' bytes")
	func behaviorIdentityDoors() {
		let target = PanelTarget.rows
		let local = ElementID()

		#expect(markup(Div { Text("x") }.focusReturn(target)) == "<div data-focus-return=\"\(target.idToken)\">x</div>")
		#expect(markup(Div { Text("x") }.focusReturn(local)) == "<div data-focus-return=\"\(local.domID)\">x</div>")
		#expect(markup(Div { Text("x") }.focusInto(target)) == "<div data-focus-into=\"\(target.idToken)\">x</div>")
		#expect(markup(Div { Text("x") }.focusInto(local)) == "<div data-focus-into=\"\(local.domID)\">x</div>")
		#expect(markup(Div { Text("x") }.drawerToggle(target)) == "<div data-drawer-toggle=\"\(target.idToken)\">x</div>")
		#expect(markup(Div { Text("x") }.drawerToggle(local)) == "<div data-drawer-toggle=\"\(local.domID)\">x</div>")
		#expect(markup(Div { Text("x") }.skipTarget(target)) == "<div data-skip-to=\"\(target.idToken)\">x</div>")
		#expect(markup(Div { Text("x") }.skipTarget(local)) == "<div data-skip-to=\"\(local.domID)\">x</div>")
		#expect(markup(Div { Text("x") }.scrollTo(target)) == "<div data-scroll-to=\"\(target.idToken)\">x</div>")
		#expect(markup(Div { Text("x") }.scrollTo(local)) == "<div data-scroll-to=\"\(local.domID)\">x</div>")

		// the string doors keep their bytes: the typed doors sit beside them.
		#expect(markup(Div { Text("x") }.skipTarget("legacy")) == "<div data-skip-to=\"legacy\">x</div>")
		#expect(markup(Div { Text("x") }.focusReturn(target)) == markup(Div { Text("x") }.focusReturn(target.idToken)))
	}

	@Test("the behavior primitives take the typed identity too")
	func behaviorPrimitiveIdentityDoors() {
		let target = PanelTarget.rows
		let local = ElementID()

		#expect(FocusReturn(id: target).id == target.idToken)
		#expect(FocusReturn(id: local).id == local.domID)
		#expect(FocusInto(id: target).id == target.idToken)
		#expect(FocusInto(id: local).id == local.domID)
		#expect(DrawerToggle(drawerID: target).drawerID == target.idToken)
		#expect(DrawerToggle(drawerID: local).drawerID == local.domID)
		#expect(SkipTarget(id: target).id == target.idToken)
		#expect(SkipTarget(id: local).id == local.domID)
		#expect(ScrollTo(id: target).id == target.idToken)
		#expect(ScrollTo(id: local).id == local.domID)

		// the primitive spells the bytes the modifier door spells.
		#expect(ScrollTo(id: target).attribute().serializedAttribute == " data-scroll-to=\"\(target.idToken)\"")

		// the string doors keep their bytes, including the defaulted form.
		#expect(FocusReturn().id == "")
		#expect(SkipTarget(id: "legacy").id == "legacy")
	}

	@Test("a storage-key door mints the client-facing key")
	func storageKeyDoors() {
		let key = ComposerKey.composer

		#expect(key.storageName.hasPrefix("sk-"))
		#expect(key.storageName == StorageKeyName("composer").storageName)

		#expect(markup(Div { Text("x") }.scrollKey(key)) == "<div data-scroll-key=\"\(key.storageName)\">x</div>")
		#expect(markup(Div { Text("x") }.scrollKey(key)) == markup(Div { Text("x") }.scrollKey(key.storageName)))
		#expect(markup(Div { Text("x") }.draft(id: key, seed: "hello")) == "<div data-draft-id=\"\(key.storageName)\" data-draft-value=\"hello\">x</div>")
		#expect(markup(Div { Text("x") }.draft(id: key)) == "<div data-draft-id=\"\(key.storageName)\">x</div>")

		// the primitive doors agree with the modifier doors.
		#expect(ScrollKey(key: key).key == key.storageName)
		#expect(DraftIdentity(key: key).key == key.storageName)
	}

	// MARK: - DragDrop identity doors

	@Test("a drag group door mints the board name")
	func dragGroupDoors() {
		let group = BoardGroup.board

		#expect(group.groupName.hasPrefix("dg-"))
		#expect(group.groupName == DragGroupName("board").groupName)
		#expect(DragSource(group: group).group == group.groupName)
		#expect(DropTarget(group: group).group == group.groupName)
		#expect(DragSource(group: group).attribute().serializedAttribute == " data-drag-source=\"\(group.groupName)\"")
		#expect(DropTarget(group: group).attribute().serializedAttribute == " data-drop-target=\"\(group.groupName)\"")
	}

	@Test("the drop-order and reorder doors take the input's identity")
	func orderInputDoors() {
		let target = PanelTarget.rows
		let local = ElementID()

		// the canonical doors: a dom target and a declaration-site id both
		// arrive as the input's own identity, and the attribute carries it.
		#expect(DropOrderInput(target: target).inputID == target.idToken)
		#expect(DropOrderInput(target: local).inputID == local.domID)
		#expect(DropOrderInput(target: target).attribute().serializedAttribute == " data-drop-input=\"\(target.idToken)\"")

		#expect(Reorder(target: target).inputID == target.idToken)
		#expect(Reorder(target: local).inputID == local.domID)
		#expect(Reorder(inputID: "legacy").inputID == "legacy")
		#expect(Reorder(target: target).attribute().serializedAttribute == " data-reorder=\"\(target.idToken)\"")
	}

	// MARK: - no stored existentials

	@Test("a typed case stores a concrete identity, not an existential")
	func typedPayloadsAreConcrete() {
		let token = PanelTarget.panel.token
		let attribute = requiringSendable(ElementAttribute.idToken(token))

		guard case .idToken(let carried) = attribute else {
			Issue.record("`.idToken` did not carry a token")
			return
		}
		#expect(carried == token)
		#expect(MemoryLayout.size(ofValue: carried) == MemoryLayout<IDToken>.size)

		guard case .scopedID(let carriedLocal) = ElementAttribute.scopedID(localID) else {
			Issue.record("`.scopedID` did not carry an element id")
			return
		}
		#expect(carriedLocal == localID)
		#expect(MemoryLayout.size(ofValue: carriedLocal) == 8)

		guard case .controlsScoped(let carriedAria) = Aria.controlsScoped(localID) else {
			Issue.record("`.controlsScoped` did not carry an element id")
			return
		}
		#expect(carriedAria == localID)
	}
}
