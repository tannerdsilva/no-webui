import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem

// `R02` opens the core menu to typed items.
//
// seven promises, pinned here:
//
// 1. `Menu(items:target:onSelect:)` renders the root bytes the `Menu { ... }`
//    doors render — `class`, `id`, `data-open`, the role, the dismiss marker —
//    plus one `button role="menuitem"` per row; `roving` defaults to `false`
//    (the marker the retired `WebUIMenu` shipped) and the three `Menu { ... }`
//    initializers keep the bytes they shipped and stay roving.
// 2. row ids derive from the root's token (`<root>.child("menu.item").child(i)`),
//    so two menus never collide, a re-render keeps them, and no row id is
//    interpolated.
// 3. a click delivers the typed `ActionID` the row declared and the root's own
//    `ElementRef`, through one handler on the root.
// 4. icon, shortcut, disabled, destructive and separator each render their
//    marker, and a row that separates does not consume its neighbour's index.
// 5. both call shapes agree: inferred `MenuItem("…", action: .case)` and explicit
//    `MenuItem<Action>("…", action:)`, including the empty list that needs its
//    element type spelled.
// 6. the menu-level and per-row chrome the retired `WebUIMenu` carried — header,
//    search row, panel treatment, placement, cursor marker, extra class, avatar,
//    hint, active, section, divider, submenu and nested rows, plus an action a
//    row may decline to declare — reaches the same door through ``MenuStyle``,
//    and `.menu` renders the sheet's own words in the retired order.
// 7. every ``MenuStyle`` slot is emitted through `.sheetClass`, so a styled menu
//    marks the page `DocumentManifest.usesDesignSystem` — the fact the
//    framework-markup diagnostic reads — while a plain style marks nothing and
//    the bytes stay the sheet's own.

// MARK: - fixtures

/// the dom targets a page declares: one per menu under test.
@IDScope
private enum MenuTarget {
	case columns
	case actions
}

/// the typed actions the item doors carry.
private enum Column: String, Hashable, Sendable {
	case service
	case region
	case p95
}

/// the mailbox a handler fills: the action and the ref each click delivered.
private actor MenuDelivery<Action: Sendable> {
	private(set) var actions: [Action] = []
	private(set) var refs: [ElementRef] = []

	func record(_ action: Action, _ ref: ElementRef) {
		actions.append(action)
		refs.append(ref)
	}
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

/// the fragment count an outcome carries, or `nil` for any other answer.
private func fragmentCount(_ outcome: HandlerOutcome) -> Int? {
	guard case .fragments(let updates) = outcome else { return nil }
	return updates.count
}

/// the row id the item door mints for row `index` under `root`.
private func rowID(_ root: some DOMTarget, _ index: Int) -> String {
	rowID(root.token, index)
}

/// the row id the item door mints for row `index` under a token.
private func rowID(_ token: IDToken, _ index: Int) -> String {
	token.child("menu.item").child(index).domID
}

// MARK: - the suite

@Suite("core menu items")
struct CoreMenuItemsTests {

	// MARK: - rendering

	@Test("the item door renders a menuitem per row")
	func itemDoorRendersRows() {
		let root = MenuTarget.columns
		let html = Menu(
			items: [
				MenuItem("Service", action: Column.service),
				MenuItem("Region", action: Column.region),
			],
			target: root
		).markup.html

		#expect(
			html == "<div id=\"\(root.idToken)\" role=\"menu\">"
				+ "<button type=\"button\" id=\"\(rowID(root, 0))\" role=\"menuitem\"><span>Service</span></button>"
				+ "<button type=\"button\" id=\"\(rowID(root, 1))\" role=\"menuitem\"><span>Region</span></button>"
				+ "</div>",
			"the item door's bytes moved: \(html)"
		)
		// the row ids are the same `i-<8 base36>` spelling every typed id renders
		#expect(isMintedID(rowID(root, 0)), "a row id is not an i- spelling: \(rowID(root, 0))")
	}

	@Test("class and openSerial reach the root in the row-less order")
	func rootParametersAreUnchanged() {
		let root = MenuTarget.actions
		let html = Menu(
			items: [MenuItem("A", action: Column.service)],
			target: root,
			class: ClassName("menu"),
			openSerial: 2
		).markup.html

		#expect(
			html.hasPrefix(
				"<div class=\"menu\" id=\"\(root.idToken)\" data-open=\"2\" role=\"menu\" data-dismiss>"
			),
			"the item door moved the root's emit order: \(html)"
		)
	}

	@Test("the items door ships no roving marker unless the caller asks for one")
	func itemsDoorDefaultsToNoRoving() {
		let quiet = Menu(
			items: [MenuItem("A", action: Column.service)],
			target: MenuTarget.columns
		).markup.html
		#expect(
			quiet == "<div id=\"\(MenuTarget.columns.idToken)\" role=\"menu\">"
				+ "<button type=\"button\" id=\"\(rowID(MenuTarget.columns, 0))\" role=\"menuitem\"><span>A</span></button></div>",
			"the items door shipped a roving marker the retired WebUIMenu never carried: \(quiet)"
		)

		// the override settles into the root, where the content doors put it
		let roving = Menu(
			items: [MenuItem("A", action: Column.service)],
			target: MenuTarget.columns,
			roving: true
		).markup.html
		#expect(
			roving.hasPrefix("<div id=\"\(MenuTarget.columns.idToken)\" role=\"menu\" data-roving>"),
			"roving: true did not reach the root: \(roving)"
		)

		// every item door threads it: the string door's default and override
		#expect(
			Menu(items: [MenuItem("A", action: Column.service)], id: "m")
				.markup.html.hasPrefix("<div id=\"m\" role=\"menu\">"),
			"the string door shipped a roving marker"
		)
		#expect(
			Menu(items: [MenuItem("A", action: Column.service)], id: "m", roving: true)
				.markup.html.hasPrefix("<div id=\"m\" role=\"menu\" data-roving>"),
			"the string door dropped roving: true"
		)
	}

	@Test("the row-less doors keep the bytes they shipped")
	func rowlessDoorsAreUnchanged() {
		#expect(
			Menu { Text("body") }.markup.html == "<div role=\"menu\" data-roving>body</div>",
			"the plain door moved"
		)
		#expect(
			Menu(openSerial: 3) { Text("body") }.markup.html
				== "<div data-open=\"3\" role=\"menu\" data-roving data-dismiss>body</div>",
			"the open plain door moved"
		)
		#expect(
			Menu(root: MenuTarget.actions) { Text("body") }.markup.html
				== "<div id=\"\(MenuTarget.actions.idToken)\" role=\"menu\" data-roving>body</div>",
			"the typed content door moved"
		)
	}

	@Test("a row with no identity ships no row ids")
	func unidentifiedRowsShipNoIDs() {
		let html = Menu(items: [MenuItem("A", action: Column.service)]).markup.html
		#expect(
			html == "<div role=\"menu\"><button type=\"button\" role=\"menuitem\"><span>A</span></button></div>",
			"an unidentified menu shipped a row id: \(html)"
		)
	}

	// MARK: - row chrome

	@Test("a row renders its glyph, label and key hint in order")
	func rowChrome() {
		let html = Menu(
			items: [MenuItem("Settings", shortcut: "⌘,", icon: .settings, action: Column.region)],
			target: MenuTarget.actions
		).markup.html

		#expect(html.contains("<svg class=\"icon icon--sm\""), "the glyph did not render: \(html)")
		#expect(
			html.contains("</svg></span><span>Settings</span><span>⌘,</span>"),
			"the glyph, label and key-hint order moved: \(html)"
		)
		#expect(
			html.contains("<span><svg class=\"icon icon--sm\""),
			"a plain style dropped the glyph wrapper: \(html)"
		)
	}

	@Test("a disabled row cannot fire and a destructive row says so")
	func rowTreatments() {
		let html = Menu(
			items: [MenuItem("Delete", disabled: true, destructive: true, action: Column.p95)],
			target: MenuTarget.actions
		).markup.html

		#expect(
			html.contains(" role=\"menuitem\" data-destructive=\"true\" disabled>"),
			"the disabled/destructive markers moved: \(html)"
		)
	}

	@Test("a separator renders a rule above its row without moving the next id")
	func rowSeparator() {
		let root = MenuTarget.columns
		let html = Menu(
			items: [
				MenuItem("Service", action: Column.service),
				MenuItem("Region", separator: true, action: Column.region),
			],
			target: root
		).markup.html

		#expect(
			html.contains("<div role=\"separator\"></div><button type=\"button\" id=\"\(rowID(root, 1))\""),
			"the rule did not precede its row with the row's own index: \(html)"
		)
	}

	// MARK: - routing

	@Test("a click delivers the declared action and the root's ref")
	func rowClickRoutesTheDeclaration() async {
		let router = EventRouter()
		let root = MenuTarget.columns
		let delivery = MenuDelivery<Column>()
		let menu = Menu(
			items: [
				MenuItem("Service", action: Column.service),
				MenuItem("Region", action: Column.region),
			],
			target: root,
			onSelect: { ref, column in
				await delivery.record(column, ref)
				return []
			}
		)
		_ = RenderContext.$current.withValue(RenderContext(router: router)) { menu.markup.html }
		#expect(router.handlerCount == 1, "the item door registered \(router.handlerCount) handlers")

		let outcome = await router.dispatch(
			EventData(
				component: ComponentID(root.idToken),
				event: .click,
				data: ["targetId": .string(rowID(root, 1))]
			)
		)

		#expect(await delivery.actions == [.region], "the handler did not receive the row's declaration")
		#expect(await delivery.refs == [ElementRef.target(root)], "the handler did not receive the root's ref")
		#expect(fragmentCount(outcome) == 0, "a handler that answered with [] did not answer with zero fragments")
	}

	@Test("a click that names no row answers with no fragments")
	func rowClickMissAnswersWithNothing() async {
		let router = EventRouter()
		let root = MenuTarget.actions
		let delivery = MenuDelivery<Column>()
		let menu = Menu(
			items: [MenuItem("Service", action: Column.service)],
			target: root,
			onSelect: { ref, column in
				await delivery.record(column, ref)
				return []
			}
		)
		_ = RenderContext.$current.withValue(RenderContext(router: router)) { menu.markup.html }

		let foreign = await router.dispatch(
			EventData(component: ComponentID(root.idToken), event: .click, data: ["targetId": .string("elsewhere")])
		)
		#expect(fragmentCount(foreign) == 0, "a foreign target answered with fragments")

		// a click on the root itself carries no targetId at all
		let bare = await router.dispatch(EventData(component: ComponentID(root.idToken), event: .click))
		#expect(fragmentCount(bare) == 0, "a bare root click answered with fragments")
		#expect(await delivery.actions.isEmpty, "an unrouted click reached the handler")
	}

	@Test("a disabled row does not fire even when its id reaches the router")
	func disabledRowDoesNotFire() async {
		let router = EventRouter()
		let root = MenuTarget.actions
		let delivery = MenuDelivery<Column>()
		let menu = Menu(
			items: [MenuItem("Delete", disabled: true, action: Column.p95)],
			target: root,
			onSelect: { ref, column in
				await delivery.record(column, ref)
				return []
			}
		)
		_ = RenderContext.$current.withValue(RenderContext(router: router)) { menu.markup.html }

		let outcome = await router.dispatch(
			EventData(component: ComponentID(root.idToken), event: .click, data: ["targetId": .string(rowID(root, 0))])
		)
		#expect(fragmentCount(outcome) == 0, "a disabled row answered with fragments")
		#expect(await delivery.actions.isEmpty, "a disabled row reached the handler")
	}

	@Test("a menu with no handler registers nothing and ships no pair")
	func noHandlerShipsNoPair() {
		let root = MenuTarget.columns
		let html = Menu(items: [MenuItem("Service", action: Column.service)], target: root).markup.html
		#expect(attribute("data-component-id", in: html) == nil, "a handler-less menu shipped a routing pair: \(html)")
	}

	// MARK: - identities

	@Test("a declaration-site root derives its rows from its token")
	func elementIDDoor() {
		let root = ElementID()
		let html = Menu(
			items: [MenuItem("A", action: Column.service)],
			target: root,
			onSelect: { _, _ in [] }
		).markup.html

		#expect(attributeValues(of: "id", in: html) == [root.domID, rowID(root.token, 0)], "got: \(html)")
		#expect(attribute("data-component-id", in: html) == root.domID, "got: \(html)")
	}

	@Test("the string door keeps the legacy row spelling")
	func stringDoorKeepsLegacyIDs() {
		let html = Menu(
			items: [
				MenuItem("Service", action: Column.service),
				MenuItem("Region", action: Column.region),
			],
			id: "columns"
		).markup.html

		#expect(
			attributeValues(of: "id", in: html) == ["columns", "columns-item-0", "columns-item-1"],
			"the legacy row spelling moved: \(html)"
		)
	}

	@Test("two menus derive distinct row ids and a re-render keeps them")
	func rowIDsAreDistinctAndStable() {
		let one = Menu(items: [MenuItem("A", action: Column.service)], target: MenuTarget.columns).markup.html
		let other = Menu(items: [MenuItem("A", action: Column.service)], target: MenuTarget.actions).markup.html

		#expect(one != other, "two menus on one page rendered one id")
		#expect(one.contains("id=\"\(rowID(MenuTarget.columns, 0))\""), "got: \(one)")
		#expect(!other.contains("id=\"\(rowID(MenuTarget.columns, 0))\""), "the second menu reused the first's row id: \(other)")
		#expect(
			Menu(items: [MenuItem("A", action: Column.service)], target: MenuTarget.columns).markup.html == one,
			"a re-render minted a different row id"
		)
	}

	// MARK: - call shapes

	@Test("an inferred action type and an explicit one spell one door")
	func bothCallShapesAgree() {
		let inferred = Menu(
			items: [MenuItem("Service", action: Column.service)],
			target: MenuTarget.columns
		).markup.html
		let explicit = Menu(
			items: [MenuItem<Column>("Service", action: Column.service)],
			target: MenuTarget.columns
		).markup.html
		#expect(inferred == explicit, "the two call shapes disagree:\n\(inferred)\n\(explicit)")

		// an empty list needs its element type spelled: nothing at the call
		// constrains `ActionID` when no row carries one
		let empty = Menu(items: [] as [MenuItem<Column>], target: MenuTarget.columns).markup.html
		#expect(
			empty == "<div id=\"\(MenuTarget.columns.idToken)\" role=\"menu\"></div>",
			"the empty list door moved: \(empty)"
		)
	}

	// MARK: - chrome parity

	@Test("the sheet style renders the retired chrome, byte for byte")
	func sheetStyleMatchesRetiredChrome() {
		let html = Menu(
			items: [
				MenuItem("Cut", shortcut: "Cmd X", avatar: "AB", hint: "hint", active: true, action: Column.service),
				MenuItem("Div", separator: true, action: Column.region),
			],
			id: "m",
			header: "H",
			search: "Find",
			panel: true,
			style: .menu
		).markup.html

		#expect(
			html == "<div class=\"menu menu__panel\" id=\"m\" role=\"menu\">"
				+ "<div class=\"menu__header\">H</div>"
				+ "<div class=\"menu__search\"><input type=\"search\" placeholder=\"Find\" aria-label=\"Find\"></div>"
				+ "<button class=\"menu__item menu__item--active\" type=\"button\" id=\"m-item-0\" role=\"menuitem\">"
				+ "<span class=\"menu__avatar\"><span class=\"avatar avatar--initials avatar--sm\">AB</span></span>"
				+ "<span class=\"menu__label\">Cut</span><span class=\"menu__hint\">hint</span>"
				+ "<span class=\"menu__shortcut\">Cmd X</span></button>"
				+ "<div class=\"menu__divider\" role=\"separator\"></div>"
				+ "<button class=\"menu__item\" type=\"button\" id=\"m-item-1\" role=\"menuitem\">"
				+ "<span class=\"menu__label\">Div</span></button></div>",
			"the sheet chrome moved: \(html)"
		)
	}

	@Test("a styled menu marks the page as design-system markup")
	func sheetStyleMarksThePage() {
		// a page with no stylesheet: the framework-markup diagnostic reads the
		// walk's flag, so the door that writes a sheet class has to set it. the
		// bytes are the same either way — `.class` and `.sheetClass` both spell
		// `class=` — so the flag is the only observable difference.
		let styled = Menu(
			items: [MenuItem("Cut", shortcut: "Cmd X", action: Column.service)],
			id: "m",
			header: "H",
			search: "Find",
			panel: true,
			style: .menu
		)
		let page = WebUIDocument(title: "menu", body: { styled }, stylesheetURL: nil)
		#expect(
			page.harvestedManifest.usesDesignSystem,
			"a styled core menu did not mark the page design-system markup: \(styled.markup.html)"
		)

		// the plain style names no class, so it marks nothing: the flag is the
		// style's, not the menu's.
		let plain = Menu(items: [MenuItem("Cut", action: Column.service)], id: "p")
		let bare = WebUIDocument(title: "menu", body: { plain }, stylesheetURL: nil)
		#expect(
			!bare.harvestedManifest.usesDesignSystem,
			"a plain menu marked the page design-system markup: \(plain.markup.html)"
		)
	}

	@Test("the default style names no class at all")
	func plainStyleEmitsNoClass() {
		let html = Menu(
			items: [MenuItem("A", shortcut: "K", avatar: "AB", hint: "hint", separator: true, section: "S", action: Column.service)],
			id: "m",
			header: "H",
			search: "Find"
		).markup.html
		#expect(!html.contains("class="), "a plain style shipped a class attribute: \(html)")
	}

	@Test("a declared placement rides after the root's own bag")
	func placementRidesAfterTheRootBag() {
		let placed = Menu(
			items: [MenuItem("A", action: Column.service)],
			id: "pm",
			placement: AnchorPlacement(side: .right, align: .end, offset: 2, flip: false, collisionPadding: 16)
		).markup.html
		#expect(
			placed == "<div id=\"pm\" role=\"menu\" data-anchor=\"right end 2 none 16\">"
				+ "<button type=\"button\" id=\"pm-item-0\" role=\"menuitem\"><span>A</span></button></div>",
			"the anchor pair did not land after the root's bag: \(placed)"
		)

		let cursor = Menu(
			items: [MenuItem("Copy", action: Column.service)],
			id: "ctx",
			placement: AnchorPlacement(side: .bottom, align: .start, offset: 2),
			cursor: true,
			extraClass: ClassName("context-menu")
		).markup.html
		#expect(
			cursor.hasPrefix("<div class=\"context-menu\" id=\"ctx\" role=\"menu\""
				+ " data-anchor=\"bottom start 2 flip 8\" data-anchor-cursor=\"\">"),
			"the cursor marker moved: \(cursor)"
		)
	}

	@Test("a nested row opens a panel that names it and anchors right")
	func nestedRowsRenderTheirPanel() {
		let html = Menu(
			items: [
				MenuItem("File", submenu: true, submenuItems: [
					MenuItem("New", action: Column.region),
				], action: Column.service),
			],
			id: "m",
			style: .menu
		).markup.html

		#expect(
			html == "<div class=\"menu\" id=\"m\" role=\"menu\">"
				+ "<button class=\"menu__item menu__item--has-sub\" type=\"button\" id=\"m-item-0\" role=\"menuitem\""
				+ " aria-haspopup=\"menu\" aria-expanded=\"false\"><span class=\"menu__label\">File</span></button>"
				+ "<div class=\"menu menu__panel menu--submenu\" id=\"m-sub-0\" role=\"menu\""
				+ " data-submenu-for=\"m-item-0\" data-anchor=\"right start 0 flip 8\">"
				+ "<button class=\"menu__item\" type=\"button\" id=\"m-sub-0-item-0\" role=\"menuitem\">"
				+ "<span class=\"menu__label\">New</span></button></div></div>",
			"the nested panel moved: \(html)"
		)
	}

	@Test("a click inside a nested panel delivers that row's declaration")
	func nestedRowRoutes() async {
		let router = EventRouter()
		let delivery = MenuDelivery<Column>()
		let menu = Menu(
			items: [MenuItem("File", submenuItems: [MenuItem("New", action: Column.region)], action: Column.service)],
			id: "m",
			onSelect: { ref, column in
				await delivery.record(column, ref)
				return []
			}
		)
		_ = RenderContext.$current.withValue(RenderContext(router: router)) { menu.markup.html }

		let outcome = await router.dispatch(
			EventData(component: ComponentID("m"), event: .click, data: ["targetId": .string("m-sub-0-item-0")])
		)
		#expect(await delivery.actions == [.region], "a nested row did not deliver its declaration")
		#expect(await delivery.refs == [ElementRef.stable("m")], "a nested row delivered another ref")
		#expect(fragmentCount(outcome) == 0, "a nested row answered with fragments")
	}

	@Test("a row that declares no action renders but never routes")
	func decorativeRowDoesNotRoute() async {
		let router = EventRouter()
		let delivery = MenuDelivery<Column>()
		let menu = Menu(
			items: [MenuItem<Column>("Columns", hint: "decorative")],
			id: "m",
			onSelect: { ref, column in
				await delivery.record(column, ref)
				return []
			}
		)
		_ = RenderContext.$current.withValue(RenderContext(router: router)) { menu.markup.html }

		let outcome = await router.dispatch(
			EventData(component: ComponentID("m"), event: .click, data: ["targetId": .string("m-item-0")])
		)
		#expect(fragmentCount(outcome) == 0, "a row with no action answered with fragments")
		#expect(await delivery.actions.isEmpty, "a row with no action reached the handler")
	}

	@Test("the design system supplies the sheet's own vocabulary")
	func designSystemSuppliesTheSheetVocabulary() {
		let style = MenuStyle.menu
		#expect(style.root == ClassName(SheetClass.menu.css))
		#expect(style.panel == ClassName(SheetClass.menuPanel.css))
		#expect(style.header == ClassName(SheetClass.menuHeader.css))
		#expect(style.search == ClassName(SheetClass.menuSearch.css))
		#expect(style.item == ClassName(SheetClass.menuItem.css))
		#expect(style.itemDanger == ClassName(SheetClass.menuItemDanger.css))
		#expect(style.itemActive == ClassName(SheetClass.menuItemActive.css))
		#expect(style.itemHasSub == ClassName(SheetClass.menuItemHasSub.css))
		#expect(style.itemLabel == ClassName(SheetClass.menuLabel.css))
		#expect(style.itemHint == ClassName(SheetClass.menuHint.css))
		#expect(style.itemShortcut == ClassName(SheetClass.menuShortcut.css))
		#expect(style.itemAvatar == ClassName(SheetClass.menuAvatar.css))
		#expect(style.avatarChip == ClassName("avatar avatar--initials avatar--sm"))
		#expect(style.itemIcon == ClassName(SheetClass.menuIcon.css))
		#expect(style.section == ClassName(SheetClass.menuSection.css))
		#expect(style.divider == ClassName(SheetClass.menuDivider.css))
		#expect(style.submenu == ClassName(SheetClass.menuSubmenu.css))
	}
}
