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

private func tapHandler(_ event: EventData) async -> [FragmentUpdate] { [] }
private func inputHandler(_ event: EventData) async -> [FragmentUpdate] { [] }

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
			onSelect: tapHandler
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
		let html = markup(WebUIBottomNav(items: [.init("A", icon: .star)], id: "bn", onSelect: tapHandler))
		#expect(html.contains("data-component-id=\"bn\" data-event=\"click\""), "got: \(html)")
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
			onChange: tapHandler
		))
		let base = NavTarget.primary.token
		#expect(html.contains("data-component-id=\"\(base.domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("opt").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("opt").child(1).domID)\""), "got: \(html)")
		#expect(!html.contains("primary-opt-0"))
	}

	@Test("combo box: the string door keeps its spelling")
	func comboBoxStringDoor() {
		let html = markup(WebUIComboBox(placeholder: "Type", options: [.init("A")], id: "cb", onChange: tapHandler))
		#expect(html.contains("data-component-id=\"cb\""), "got: \(html)")
		#expect(html.contains("id=\"cb-opt-0\""), "got: \(html)")
	}

	// MARK: - command palette

	@Test("command palette: a typed target folds every command row")
	func commandPaletteTypedTarget() {
		let html = markup(WebUICommandPalette(
			commands: [.init("Open", group: "File"), .init("Close", group: "File"), .init("About", group: "Help")],
			target: NavTarget.secondary,
			onSelect: tapHandler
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
			onSelect: tapHandler
		))
		#expect(html.contains("data-component-id=\"cp\""), "got: \(html)")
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
		let html = markup(WebUISearchField(placeholder: "Filter", target: NavTarget.primary, onInput: inputHandler))
		#expect(html.contains("data-component-id=\"\(NavTarget.primary.token.domID)\" data-event=\"input\""), "got: \(html)")
	}

	@Test("search field: no id with a handler mints one for the render")
	func searchFieldMintsARoutingKey() {
		let html = rendered(WebUISearchField(placeholder: "Filter", onInput: inputHandler), EventRouter())
		#expect(html.contains("data-component-id=\"e"), "a render-context field should mint: \(html)")
		#expect(html.contains("data-event=\"input\""))
	}

	// MARK: - composer

	@Test("composer: one caller id names the form, the box rotates")
	func composerMintsAFreshBoxIDPerRender() {
		let router = EventRouter()
		let first = rendered(WebUIComposer(placeholder: "Say", id: "comp", onSubmit: tapHandler), router)
		let second = rendered(WebUIComposer(placeholder: "Say", id: "comp", onSubmit: tapHandler), router)
		#expect(first.contains("<form class=\"composer\" id=\"comp\""), "got: \(first)")
		#expect(first.contains("data-component-id=\"comp\" data-event=\"submit\""), "got: \(first)")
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
		let html = rendered(WebUIComposer(placeholder: "Say", target: NavTarget.secondary, inputID: "box", onSubmit: tapHandler), EventRouter())
		let base = NavTarget.secondary.token
		#expect(html.contains("id=\"\(base.domID)\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"submit\""), "got: \(html)")
		#expect(html.contains("id=\"box\""), "got: \(html)")
	}

	@Test("composer: a named id and box id keep the pinned bytes")
	func composerNamedIDs() {
		let html = rendered(
			WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: tapHandler, onAttach: tapHandler),
			EventRouter()
		)
		#expect(html.contains("<form class=\"composer\" id=\"comp\" data-component-id=\"comp\" data-event=\"submit\">"), "got: \(html)")
		#expect(html.contains("<textarea class=\"composer__textarea\" id=\"i1\" name=\"message\" rows=\"1\" placeholder=\"Say\">"), "got: \(html)")
		#expect(html.contains("data-component-id=\"comp-attach\""), "got: \(html)")
	}

	// MARK: - the overlay doors

	@Test("split button: a typed target folds both segments")
	func splitButtonTypedTarget() {
		let html = rendered(WebUISplitButton("Save", target: NavTarget.primary, onSelect: tapHandler), EventRouter())
		let base = NavTarget.primary.token
		#expect(html.contains("id=\"\(base.child("main").domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("caret").domID)\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(base.domID)\" data-event=\"click\""), "got: \(html)")
	}

	@Test("split button: the string door keeps its spelling")
	func splitButtonStringDoor() {
		let html = rendered(WebUISplitButton("Save", id: "sb", onSelect: tapHandler), EventRouter())
		#expect(html.contains("id=\"sb-main\""), "got: \(html)")
		#expect(html.contains("id=\"sb-caret\""), "got: \(html)")
	}

	@Test("accordion: a typed target folds the item headers")
	func accordionTypedTarget() {
		let html = rendered(
			WebUIAccordion(
				items: [.init("One", open: true) { Text("body") }, .init("Two") { Text("b2") }],
				target: NavTarget.primary,
				onToggle: tapHandler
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
				onSelect: tapHandler
			),
			EventRouter()
		)
		let base = NavTarget.secondary.token
		#expect(html.contains("id=\"\(base.child("item").child(0).domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("cancel").domID)\""), "got: \(html)")
	}

	@Test("drawer: a typed target names the root, the scrim and the close control")
	func drawerTypedTarget() {
		let html = rendered(
			WebUIDrawer(title: "T", target: NavTarget.secondary, onDismiss: tapHandler) { Text("body") },
			EventRouter()
		)
		let base = NavTarget.secondary.token
		#expect(html.contains("id=\"\(base.domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(base.child("close").domID)\""), "got: \(html)")
		#expect(html.contains("data-drawer-toggle=\"\(base.domID)\""), "got: \(html)")
		#expect(!html.contains("secondary-close"), "a typed root spells no readable suffix: \(html)")
	}

	// MARK: - the retired class literal

	@Test("menu: the submenu panel carries its sheet class")
	func menuSubmenuSheetClass() {
		let html = markup(WebUIMenu<String>(items: [.init("Sub", submenuItems: [.init("Inner")])], id: "m"))
		#expect(html.contains("class=\"menu menu__panel menu--submenu\""), "got: \(html)")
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
	@available(*, deprecated, message: "literal-door parity probe: the legacy literal still spells itself")
	func turnRegionReplacesTheLiteral() {
		#expect(RegionID("live-turn-text").rawValue == "live-turn-text")
		#expect(RegionID(WebUITurnRegion.text).rawValue != "live-turn-text")
	}

	@Test("scope: two enums with the same case name mint different tokens")
	func scopesDoNotCollide() {
		#expect(NavTarget.primary.token != NavScopeTarget.primary.token)
		#expect(NavTarget.primary.token.domID != NavScopeTarget.primary.token.domID)
	}
}
