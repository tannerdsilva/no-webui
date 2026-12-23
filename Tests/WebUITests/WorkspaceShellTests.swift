import Testing
import WebUI
import WebUIDesignSystem

// MARK: - workspace shell components
//
// the phase-1 desktop shell: split view (pointer/keyboard resize + collapse),
// dock rail, tab strip and status bar. these pin the markup the engine's
// binders and the phase-1 gate read: `data-split-pane` / `data-split-grip`,
// `data-dock-app`, `role=tablist` + `aria-selected`, and the status bar's
// named value spans.
//
// the two item identities are the caller's types, so each fixture below is a
// small enum: the dock and the strip mint one structural token per slot, and
// the expectations derive the same token rather than pinning a readable id.

private enum DockFixture: String, Hashable, Sendable {
	case explorer
	case terminal
}

private enum TabFixture: String, Hashable, Sendable {
	case main
	case notes
}

private enum DesktopStorageFixture: String, StorageKey {
	case explorer = "desk-explorer"
}

/// a stand-in for a page's `@IDScope` region and its gate hook.
@IDScope
private enum StatusRegionFixture {
	case syncState
}

private enum StatusHookFixture: String, TestHook {
	case syncState = "desk-sync-state"
}

/// the structural token of slot `index` in the tab strip seeded by `root`.
private func tabToken(_ root: String, _ index: Int) -> String {
	MintedDOMTarget(root).token.child("tab").child(index).domID
}

/// the structural token of slot `index` in the dock rail seeded by `root`.
private func dockToken(_ root: String, _ index: Int) -> String {
	MintedDOMTarget(root).token.child("app").child(index).domID
}

@Suite("workspace shell")
struct WorkspaceShellTests {

	@Test("split view emits the pane ratio, constraints and the sash")
	func splitViewMarkup() {
		let html = WebUISplitView(
			ratio: 0.3,
			minimum: 0.2,
			maximum: 0.8,
			storageKey: StorageKeyName("desk-main"),
			collapsible: .leading,
			id: "split"
		) {
			Text("left")
		} trailing: {
			Text("right")
		}.markup.html

		#expect(html.contains("class=\"split-view split-view--horizontal\""))
		#expect(html.contains("id=\"split\""))
		#expect(html.contains("data-split-pane"))
		#expect(html.contains("data-split-orientation=\"horizontal\""))
		#expect(html.contains("data-split-ratio=\"30\""))
		#expect(html.contains("data-split-default=\"30\""))
		#expect(html.contains("data-split-min=\"20\""))
		#expect(html.contains("data-split-max=\"80\""))
		#expect(html.contains("data-split-storage=\"\(StorageKeyName("desk-main").storageName)\""))
		#expect(html.contains("style=\"--split-ratio:30\""))
		#expect(html.contains("class=\"split-view__pane split-view__pane--leading\""))
		#expect(html.contains("class=\"split-view__pane split-view__pane--trailing\""))
		#expect(html.contains("class=\"split-view__grip\" data-split-grip"))
		#expect(html.contains("role=\"separator\""))
		#expect(html.contains("aria-orientation=\"vertical\""))
		#expect(html.contains("aria-valuemin=\"20\""))
		#expect(html.contains("aria-valuemax=\"80\""))
		#expect(html.contains("aria-valuenow=\"30\""))
		#expect(html.contains("data-split-collapse=\"leading\""))
		#expect(html.contains("aria-expanded=\"true\""))
		#expect(html.contains("left"))
		#expect(html.contains("right"))
	}

	@Test("a typed storage key renders its minted spelling, never its seed")
	func splitViewStorageKeyIsMinted() {
		let key = StorageKeyName("desk-explorer")
		#expect(key.storageName.hasPrefix("sk-"))
		#expect(key.storageName.count == 11)

		let html = WebUISplitView(storageKey: DesktopStorageFixture.explorer) {
			Text("a")
		} trailing: {
			Text("b")
		}.markup.html
		#expect(html.contains("data-split-storage=\"\(DesktopStorageFixture.explorer.storageName)\""))
		#expect(!html.contains("desk-explorer"))

		// the mint is deterministic: two renders agree byte for byte.
		let again = WebUISplitView(storageKey: DesktopStorageFixture.explorer) {
			Text("a")
		} trailing: {
			Text("b")
		}.markup.html
		#expect(html == again)
	}

	@Test("vertical split flips the sash orientation and class")
	func splitViewVertical() {
		let html = WebUISplitView(orientation: .vertical, ratio: 0.6, minimum: 0.25, maximum: 0.75) {
			Text("top")
		} trailing: {
			Text("bottom")
		}.markup.html
		#expect(html.contains("class=\"split-view split-view--vertical\""))
		#expect(html.contains("data-split-orientation=\"vertical\""))
		#expect(html.contains("aria-orientation=\"horizontal\""))
		#expect(!html.contains("data-split-storage"))
	}

	@Test("ratio and constraints are clamped into a usable range")
	func splitViewClamping() {
		let high = WebUISplitView(ratio: 0.95, minimum: 0.2, maximum: 0.8) { Text("a") } trailing: { Text("b") }.markup.html
		#expect(high.contains("data-split-ratio=\"80\""))
		#expect(high.contains("style=\"--split-ratio:80\""))

		let low = WebUISplitView(ratio: 0.01, minimum: 0.2, maximum: 0.8) { Text("a") } trailing: { Text("b") }.markup.html
		#expect(low.contains("data-split-ratio=\"20\""))

		// an inverted pair collapses to its lower bound rather than emitting a
		// negative range the binder cannot honour
		let inverted = WebUISplitView(ratio: 0.5, minimum: 0.9, maximum: 0.1) { Text("a") } trailing: { Text("b") }.markup.html
		#expect(inverted.contains("data-split-min=\"90\""))
		#expect(inverted.contains("data-split-max=\"90\""))
		#expect(inverted.contains("data-split-ratio=\"90\""))
	}

	@Test("dock layout emits a navigation rail with the selected app marked")
	func dockLayoutMarkup() {
		let html = WebUIDockLayout<DockFixture>(
			apps: [
				.init(id: .explorer, label: "Explorer", icon: .folder, selected: true),
				.init(id: .terminal, label: "Terminal", icon: .terminal),
			],
			label: "Apps",
			id: "dock"
		) {
			Text("workspace")
		}.markup.html

		#expect(html.contains("class=\"dock-layout\" id=\"dock\""))
		#expect(html.contains("class=\"dock-layout__rail\" role=\"navigation\" aria-label=\"Apps\""))
		#expect(html.contains("data-dock-app=\"\(dockToken("dock", 0))\""))
		#expect(html.contains("dock-layout__app--active"))
		#expect(html.contains("aria-current=\"page\""))
		#expect(html.contains("data-dock-app=\"\(dockToken("dock", 1))\""))
		#expect(html.contains("class=\"dock-layout__workspace\""))
		#expect(html.contains("workspace"))
		// the app identity is typed: neither case's raw value reaches the page
		#expect(!html.contains("data-dock-app=\"explorer\""))
		#expect(!html.contains("data-dock-app=\"terminal\""))
	}

	@Test("tab bar emits one tablist with exactly one selected tab")
	func tabBarMarkup() {
		let html = TabView<TabFixture>(
			tabs: [
				.init(id: .main, label: "main.swift", closable: true),
				.init(id: .notes, label: "notes.md"),
			],
			activeTab: .main,
			id: "tabs"
		).tabViewStyle(.windowStrip).markup.html

		#expect(html.contains("class=\"tab-bar\" id=\"tabs\" role=\"tablist\" aria-label=\"Open tabs\""))
		#expect(html.contains("class=\"tab-bar__tab tab-bar__tab--active\" data-tab=\"\(tabToken("tabs", 0))\""))
		#expect(html.contains("aria-selected=\"true\""))
		#expect(html.contains("class=\"tab-bar__tab\" data-tab=\"\(tabToken("tabs", 1))\""))
		#expect(html.contains("aria-selected=\"false\""))
		#expect(html.contains("class=\"tab-bar__close\""))
		#expect(html.components(separatedBy: "role=\"tab\"").count == 3)
		// every tab's element id is its own structural token, not a readable
		// `{strip}-{tab}` concatenation
		#expect(html.contains("id=\"\(tabToken("tabs", 0))\""))
		#expect(html.contains("id=\"\(tabToken("tabs", 1))\""))
		#expect(!html.contains("id=\"tabs-main\""))
	}

	@Test("a wired tab bar routes each tab's structural token and hands back the typed id")
	func tabBarWiring() {
		let html = TabView<TabFixture>(
			tabs: [
				.init(id: .main, label: "main.swift"),
				.init(id: .notes, label: "notes.md"),
			],
			activeTab: .notes,
			id: "tabs",
			onSelect: { _, _ in [] }
		).tabViewStyle(.windowStrip).markup.html

		// the registration key and the emitted pair derive from one token, so
		// the routed attribute is the same spelling as the element's id
		#expect(html.contains("id=\"\(tabToken("tabs", 0))\" data-component-id=\"\(tabToken("tabs", 0))\" data-event=\"click\""))
		#expect(html.contains("id=\"\(tabToken("tabs", 1))\" data-component-id=\"\(tabToken("tabs", 1))\" data-event=\"click\""))
		#expect(html.contains("aria-selected=\"false\""))
		#expect(html.contains("aria-selected=\"true\""))
	}

	@Test("status bar emits labelled values and names the value spans")
	func statusBarMarkup() {
		let html = WebUIStatusBar(items: [
			.init(label: "engine", value: "connected", icon: .activity),
			.init(label: "sync", value: "idle", icon: .zap, id: "sync-state"),
			.init(label: "ln", value: "42, 18"),
		], id: "status").markup.html

		#expect(html.contains("class=\"status-bar\" id=\"status\" aria-label=\"Status\""))
		#expect(html.contains("<span class=\"status-bar__label\">engine</span>"))
		#expect(html.contains("<span class=\"status-bar__value\">connected</span>"))
		#expect(html.contains("id=\"sync-state\""))
		#expect(html.contains("<span class=\"status-bar__label\">ln</span>"))
	}

	@Test("a status item's region and hook are the patch target and the gate's name")
	func statusBarTypedRegion() {
		let html = WebUIStatusBar(items: [
			.init(
				label: "sync",
				value: "idle",
				icon: .zap,
				region: StatusRegionFixture.syncState,
				hook: StatusHookFixture.syncState
			),
		]).markup.html

		#expect(html.contains("<span class=\"status-bar__value\" id=\"\(StatusRegionFixture.syncState.idToken)\" data-testid=\"desk-sync-state\">idle</span>"))
		// the readable name appears once, as the hook: it is never the id.
		#expect(html.components(separatedBy: "desk-sync-state").count == 2)
	}


	@Test("tooltip is the css hover door: container names the bubble, no anchor marker")
	func tooltipWiring() {
		let html = WebUITooltip("Info", position: .right) { Text("Hover") }.markup.html
		#expect(html.contains("class=\"tooltip-container\" aria-describedby=\"tooltip-"))
		#expect(html.contains("class=\"tooltip tooltip--right\" id=\"tooltip-"))
		#expect(html.contains("role=\"tooltip\""))
		// the retired hover group's markers are gone: the sheet reveals the
		// bubble on hover/focus and nothing places or hides it by anchor.
		#expect(!html.contains("data-overlay-hover"), "the retired hover marker came back: \(html)")
		#expect(!html.contains("data-anchor"), "an anchor attribute came back on the tooltip: \(html)")
		// one panel id appears twice: the describedby grant and the bubble itself
		guard let idRange = html.range(of: #"aria-describedby="(tooltip-[0-9a-f]+)""#, options: .regularExpression) else {
			Issue.record("no aria-describedby emitted")
			return
		}
		let grant = String(html[idRange])
		let panelID = grant.split(separator: "\"").last.map(String.init) ?? ""
		#expect(html.contains("id=\"\(panelID)\""))
		#expect(html.contains("class=\"tooltip-container\" aria-describedby=\"\(panelID)\""))
	}

	@Test("tooltip ids are stable per content and distinct across content")
	func tooltipIDs() {
		func panelID(_ html: String) -> String {
			guard let range = html.range(
				of: #"aria-describedby="(tooltip-[0-9a-f]+)""#,
				options: .regularExpression
			) else { return "" }
			return String(html[range].split(separator: "\"").last ?? "")
		}
		// the trigger content is not the bubble's content: two tooltips with
		// the same label + position share one panel (the bubble text is the
		// same), while a different label gets a different panel.
		let a = panelID(WebUITooltip("Same") { Text("a") }.markup.html)
		let b = panelID(WebUITooltip("Same") { Text("b") }.markup.html)
		let c = panelID(WebUITooltip("Different") { Text("a") }.markup.html)
		#expect(!a.isEmpty)
		#expect(a == b)
		#expect(a != c)

		let named = WebUITooltip("Hint", id: "my-tip") { Text("a") }.markup.html
		#expect(named.contains("aria-describedby=\"my-tip\""))
		#expect(named.contains("id=\"my-tip\""))
	}
}
