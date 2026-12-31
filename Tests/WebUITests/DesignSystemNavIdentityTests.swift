import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// the typed-identity pins for the nav/overlay family (U21).
//
// two things are pinned here and nothing else:
//
// 1. a caller that holds a typed target spells no string, and every child id
//    folds out of that one 8-byte token — two children cannot share an id, and
//    a bar's items cannot drift from the bar they belong to.
// 2. the legacy string door keeps the exact bytes it has always emitted, so a
//    page that has not migrated renders identically while it waits for wave 5.

private func inputHandler(_ event: EventData) async -> [FragmentUpdate] { [] }
private func tapOutcome(_ event: EventData) async -> HandlerOutcome { .fragments([]) }
private func inputOutcome(_ event: EventData) async -> HandlerOutcome { .fragments([]) }

/// a page-level bar, the way a host declares one.
@IDScope
enum NavTarget {
	case primary
	case secondary
}

/// a second scope whose case names collide with ``NavTarget``: the tokens must
/// not, because the fold's seed carries the lexical type chain.
@IDScope
enum NavScopeTarget {
	case primary
}

@Suite("design-system nav identity")
struct DesignSystemNavIdentityTests {

	// MARK: - harness

	private func markup(_ view: some View) -> String { view.markup.html }

	private func rendered(_ view: some View, _ router: EventRouter) -> String {
		RenderContext.$current.withValue(RenderContext(router: router)) { view.markup.html }
	}

	/// the `id` the composer's textarea actually shipped.
	private static func textareaID(_ html: String) -> String? {
		guard let open = html.range(of: "<textarea") else { return nil }
		guard let tag = html[open.lowerBound...].split(separator: ">", maxSplits: 1).first else { return nil }
		guard let start = tag.range(of: "id=\"") else { return nil }
		let rest = tag[start.upperBound...]
		guard let end = rest.firstIndex(of: "\"") else { return nil }
		return String(rest[..<end])
	}

	/// the package root, from this file's location.
	private static var packageRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()	// WebUITests
			.deletingLastPathComponent()	// Tests
			.deletingLastPathComponent()	// the package root
	}

	// MARK: - bottom nav

	@Test("bottom nav: a typed target folds every item id")
	func bottomNavTypedTarget() {
		let html = markup(WebUIBottomNav(
			items: [.init("Home", icon: .star, active: true), .init("Other", icon: .x)],
			target: NavTarget.primary,
			onSelect: tapOutcome
		))
		let base = NavTarget.primary.token
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"click\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("item").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("item").child(1).domID)\""), "got: \(html)")
		#expect(base.child("item").child(0) != base.child("item").child(1))
		#expect(!html.contains("primary-item-0"))
	}

	@Test("bottom nav: the string door keeps its spelling")
	func bottomNavStringDoor() {
		let html = markup(WebUIBottomNav(items: [.init("A", icon: .star)], id: "bn", onSelect: tapOutcome))
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "bn").value)\" data-event=\"click\""), "got: \(html)")
		#expect(html.contains("id=\"bn-item-0\""), "got: \(html)")
	}

	@Test("bottom nav: two bars on one page never share an item id")
	func bottomNavTwoInstances() {
		let first = markup(WebUIBottomNav(items: [.init("A", icon: .star)], target: NavTarget.primary))
		let second = markup(WebUIBottomNav(items: [.init("A", icon: .star)], target: NavTarget.secondary))
		#expect(first.contains("id=\"\(NavTarget.primary.token.child("item").child(0).domID)\""))
		#expect(second.contains("id=\"\(NavTarget.secondary.token.child("item").child(0).domID)\""))
		#expect(first != second)
	}

	// MARK: - combo box

	@Test("combo box: a typed target folds every option id")
	func comboBoxTypedTarget() {
		let html = markup(WebUIComboBox(
			placeholder: "Type",
			options: [.init("A", selected: true), .init("B", value: "b")],
			target: NavTarget.primary,
			onChange: tapOutcome
		))
		let base = NavTarget.primary.token
		#expect(html.contains("data-component-id=\"\(base.domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("opt").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("opt").child(1).domID)\""), "got: \(html)")
		#expect(!html.contains("primary-opt-0"))
	}

	@Test("combo box: the string door keeps its spelling")
	func comboBoxStringDoor() {
		let html = markup(WebUIComboBox(placeholder: "Type", options: [.init("A")], id: "cb", onChange: tapOutcome))
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "cb").value)\""), "got: \(html)")
		#expect(html.contains("id=\"cb-opt-0\""), "got: \(html)")
	}

	// MARK: - command palette

	@Test("command palette: a typed target folds every command row")
	func commandPaletteTypedTarget() {
		let html = markup(WebUICommandPalette(
			commands: [.init("Open", group: "File"), .init("Close", group: "File"), .init("About", group: "Help")],
			target: NavTarget.secondary,
			onSelect: tapOutcome
		))
		let base = NavTarget.secondary.token
		#expect(html.contains("data-component-id=\"\(base.domID)\""), "got: \(html)")
		for index in 0..<3 {
			#expect(html.contains("id=\"\(base.child("cmd").child(index).domID)\""), "row \(index) missing: \(html)")
		}
		#expect(!html.contains("secondary-cmd-0"))
	}

	@Test("command palette: the string door keeps its spelling")
	func commandPaletteStringDoor() {
		let html = markup(WebUICommandPalette(
			commands: [.init("Open", group: "File")],
			id: "cp",
			onSelect: tapOutcome
		))
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "cp").value)\""), "got: \(html)")
		#expect(html.contains("id=\"cp-cmd-0\""), "got: \(html)")
	}

	// MARK: - search field

	@Test("search field: no id and no handler wires nothing")
	func searchFieldUnwired() {
		let html = markup(WebUISearchField(placeholder: "Filter"))
		#expect(!html.contains("data-component-id"), "got: \(html)")
		#expect(!html.contains("id=\""), "got: \(html)")
	}

	@Test("search field: a typed target is the routing key")
	func searchFieldTypedTarget() {
		let html = markup(WebUISearchField(placeholder: "Filter", target: NavTarget.primary, onInput: inputOutcome))
		#expect(html.contains("data-component-id=\"\(NavTarget.primary.token.domID)\" data-event=\"input\""), "got: \(html)")
	}

	@Test("search field: no id with a handler mints one for the render")
	func searchFieldMintsARoutingKey() {
		let html = rendered(WebUISearchField(placeholder: "Filter", onInput: inputOutcome), EventRouter())
		#expect(html.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "a render-context field should mint: \(html)")
		#expect(html.contains("data-event=\"input\""))
	}

	// MARK: - composer

	@Test("composer: one caller id names the form, the box rotates")
	func composerMintsAFreshBoxIDPerRender() {
		let router = EventRouter()
		let first = rendered(WebUIComposer(placeholder: "Say", id: "comp", onSubmit: tapOutcome), router)
		let second = rendered(WebUIComposer(placeholder: "Say", id: "comp", onSubmit: tapOutcome), router)
		#expect(first.contains("<form class=\"composer\" id=\"comp\""), "got: \(first)")
		#expect(first.contains("data-component-id=\"\(ComponentID(seed: "comp").value)\" data-event=\"submit\""), "got: \(first)")
		guard let firstBox = Self.textareaID(first), let secondBox = Self.textareaID(second) else {
			Issue.record("no textarea id in: \(first) / \(second)")
			return
		}
		#expect(!firstBox.isEmpty)
		#expect(firstBox != "comp")
		#expect(firstBox != secondBox, "a sent message would be restored: \(firstBox)")
	}

	@Test("composer: a typed target anchors the form without a string")
	func composerTypedTarget() {
		let html = rendered(WebUIComposer(placeholder: "Say", target: NavTarget.secondary, inputID: "box", onSubmit: tapOutcome), EventRouter())
		let base = NavTarget.secondary.token
		#expect(html.contains("id=\"\(base.domID)\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"submit\""), "got: \(html)")
		#expect(html.contains("id=\"box\""), "got: \(html)")
	}

	@Test("composer: a named id and box id keep the pinned bytes")
	func composerNamedIDs() {
		let html = rendered(
			WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: tapOutcome, onAttach: tapOutcome),
			EventRouter()
		)
		#expect(html.contains("<form class=\"composer\" id=\"comp\" data-component-id=\"\(ComponentID(seed: "comp").value)\" data-event=\"submit\">"), "got: \(html)")
		#expect(html.contains("<textarea class=\"composer__textarea\" id=\"i1\" name=\"message\" rows=\"1\" placeholder=\"Say\">"), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "comp-attach").value)\""), "got: \(html)")
	}

	// MARK: - the overlay doors

	@Test("split button: a typed target folds both segments")
	func splitButtonTypedTarget() {
		let html = rendered(WebUISplitButton("Save", target: NavTarget.primary, onSelect: tapOutcome), EventRouter())
		let base = NavTarget.primary.token
		#expect(html.contains("id=\"\(base.child("main").domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("caret").domID)\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"click\""), "got: \(html)")
	}

	@Test("split button: the string door keeps its spelling")
	func splitButtonStringDoor() {
		let html = rendered(WebUISplitButton("Save", id: "sb", onSelect: tapOutcome), EventRouter())
		#expect(html.contains("id=\"sb-main\""), "got: \(html)")
		#expect(html.contains("id=\"sb-caret\""), "got: \(html)")
	}

	@Test("accordion: a typed target folds the item headers")
	func accordionTypedTarget() {
		let html = rendered(
			WebUIAccordion(
				items: [.init("One", open: true) { Text("body") }, .init("Two") { Text("b2") }],
				target: NavTarget.primary,
				onToggle: tapOutcome
			),
			EventRouter()
		)
		let base = NavTarget.primary.token
		#expect(html.contains("id=\"\(base.child("item").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("item").child(1).domID)\""), "got: \(html)")
	}

	@Test("action sheet: a typed target folds the rows and the cancel row")
	func actionSheetTypedTarget() {
		let html = rendered(
			WebUIActionSheet(
				actions: [.init("Delete", destructive: true), .init("Keep")],
				target: NavTarget.secondary,
				onSelect: tapOutcome
			),
			EventRouter()
		)
		let base = NavTarget.secondary.token
		#expect(html.contains("id=\"\(base.child("item").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("cancel").domID)\""), "got: \(html)")
	}

	// MARK: - the retired class literal

	@Test("menu: a nested submenu renders no panel; the chevron flag keeps its class")
	func menuSubmenuSheetClass() {
		let nested = markup(Menu(items: [MenuItem<String>("Sub", submenuItems: [MenuItem<String>("Inner")])], id: "m", style: .menu))
		#expect(!nested.contains("menu--submenu"), "a nested panel shipped: \(nested)")
		#expect(!nested.contains("menu__item--has-sub"), "a nested-only row drew the submenu chevron: \(nested)")
		#expect(!nested.contains("Inner"), "a nested row shipped: \(nested)")
		let flagged = markup(Menu(items: [MenuItem<String>("Sub", submenu: true)], id: "m", style: .menu))
		#expect(flagged.contains("class=\"menu__item menu__item--has-sub\""), "the chevron flag lost its class: \(flagged)")
	}

	@Test("nav overlay: no ClassName string literal is left")
	func navOverlayCarriesNoClassNameLiteral() throws {
		let source = try String(
			contentsOf: Self.packageRoot.appending(path: "Sources/WebUIDesignSystem/WebUIExtrasNavOverlay.swift"),
			encoding: .utf8
		)
		#expect(!source.contains("ClassName(\""), "a raw ClassName literal came back")
	}

	// MARK: - turn regions

	@Test("turn: the region scope is a typed dom target")
	func turnRegionIsATypedTarget() {
		#expect(WebUITurnRegion.text.token.domID.hasPrefix("i-"))
		#expect(WebUITurnRegion.text.token.domID.count == 10)
		#expect(WebUITurnRegion.text.token != WebUITurnRegion.thinking.token)
		#expect(RegionID(WebUITurnRegion.text).rawValue == WebUITurnRegion.text.token.domID)
	}

	@Test("turn: the region no longer spells the legacy literal")
	func turnRegionReplacesTheLiteral() {
		#expect(RegionID(WebUITurnRegion.text).rawValue != "live-turn-text")
	}

	@Test("scope: two enums with the same case name mint different tokens")
	func scopesDoNotCollide() {
		#expect(NavTarget.primary.token != NavScopeTarget.primary.token)
		#expect(NavTarget.primary.token.domID != NavScopeTarget.primary.token.domID)
	}

	// MARK: - grouped nav, grouped sidebar, scrollspy anchors

	private enum NavAnchor: String, Hashable, Sendable, ScrollspyAnchor {
		case tasks
		var anchorLabel: String { "Tasks" }
	}

	@Test("bottom nav: the group landmark folds typed item ids and keeps real hrefs")
	func bottomNavGroupLandmarkTypedTarget() {
		let html = markup(WebUIBottomNav(
			items: [
				.init("Home", icon: .star, href: "/home", active: true),
				.init("Other", icon: .x, href: "/other"),
			],
			landmark: .group,
			target: NavTarget.primary,
			onSelect: tapOutcome
		))
		let base = NavTarget.primary.token
		#expect(html.hasPrefix("<div class=\"bottom-nav\""), "got: \(html)")
		#expect(html.contains("role=\"group\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"click\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("item").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("item").child(1).domID)\""), "got: \(html)")
		#expect(html.contains("href=\"/home\""), "got: \(html)")
		#expect(html.contains("aria-current=\"page\""), "got: \(html)")
	}

	@Test("sidebar: grouped sections render item ids and link hrefs")
	func sidebarGroupedSectionsRenderIDsAndHrefs() {
		let html = markup(WebUISidebar<String>(
			sections: [
				WebUISidebarSection(title: "Main", items: [
					.init(id: "home", label: "Home", icon: .star, href: "/home"),
					.init(id: "inbox", label: "Inbox", icon: .x),
				]),
			],
			activeID: "home",
			id: "side",
			onSelect: tapOutcome
		))
		#expect(html.contains("aria-current=\"page\" href=\"/home\""), "got: \(html)")
		#expect(html.contains("id=\"inbox\""), "got: \(html)")
		#expect(!html.contains("id=\"home\""), "a link row must not also carry a row id: \(html)")
	}

	@Test("scrollspy anchor: the section id is the readable slug, not a mint")
	func scrollspyAnchorSectionID() {
		let section = markup(Text("body").scrollSection(NavAnchor.tasks))
		#expect(section.hasPrefix("<section id=\"tasks\""), "got: \(section)")
	}
}
