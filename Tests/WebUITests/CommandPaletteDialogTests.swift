import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// the S-B08 command-palette contract: the results panel is a listbox the
// filter resolves, every command row is an option the kernel's
// `data-key-activate` hook turns into a click (which the event delegator
// dispatches with the row's own id as `data.targetId`), and the input names
// itself and asks the engine to focus it on appear.
//
// these tests read emitted markup — the bytes the client receives. the browser
// half is `designer/keyboard-toast-probe.mjs`.

private func paletteHTML(_ view: WebUICommandPalette) -> String { view.markup.html }
private func palettePick(_ event: EventData) async -> HandlerOutcome { .fragments([]) }

@IDScope
enum PaletteTarget {
	case finder
}

@Suite("command palette keyboard door")
struct CommandPaletteDialogTests {

	// MARK: - results panel

	@Test("the results panel is a roving listbox with no retired filter-panel marker")
	func resultsPanelIsAListbox() {
		let html = paletteHTML(WebUICommandPalette(commands: [.init("Open", group: "File")]))
		#expect(html.contains("<div class=\"command-palette__results\" data-roving role=\"listbox\">"),
			"the results container must carry the roving group and the listbox role: \(html)")
		#expect(!html.contains("data-filter-panel"), "the retired filter panel marker shipped: \(html)")
		#expect(html.components(separatedBy: "role=\"listbox\"").count == 2, "exactly one listbox: \(html)")
	}

	// MARK: - command rows

	@Test("every command row is an option the key-activate hook can click")
	func rowsAreActivateOptions() {
		let html = paletteHTML(WebUICommandPalette(
			commands: [.init("Open", group: "File"), .init("Close", group: "File")],
			id: "cp", onSelect: palettePick
		))
		for index in 0..<2 {
			let row = "<div class=\"command-palette__item\" id=\"cp-cmd-\(index)\" tabindex=\"-1\" role=\"option\" aria-selected=\"false\" data-key-activate>"
			#expect(html.contains(row), "row \(index) is missing its option attributes: \(html)")
		}
		#expect(html.components(separatedBy: "data-key-activate").count == 3, "both rows carry the hook: \(html)")
		#expect(html.components(separatedBy: "role=\"option\"").count == 3, "both rows are options: \(html)")
		#expect(html.components(separatedBy: "aria-selected=\"false\"").count == 3, "both rows start unselected: \(html)")
		#expect(html.components(separatedBy: "tabindex=\"-1\"").count == 3, "the rows stay out of the tab order (roving owns it): \(html)")
	}

	@Test("an identity-less palette still marks its rows as options")
	func rowsWithoutIdentityCarryNoIDs() {
		let html = paletteHTML(WebUICommandPalette(commands: [.init("Open", group: "File")]))
		#expect(html.contains("<div class=\"command-palette__item\" tabindex=\"-1\" role=\"option\" aria-selected=\"false\" data-key-activate>"),
			"a row without an identity keeps the option attributes and spells no id: \(html)")
		#expect(!html.contains("data-component-id"), "no handler, no wiring: \(html)")
	}

	// MARK: - the input

	@Test("the input is labelled from its placeholder and asks for focus on appear")
	func inputIsLabelledAndFocused() {
		let html = paletteHTML(WebUICommandPalette(commands: [.init("Open", group: "File")], placeholder: "Type"))
		#expect(html.contains("<input type=\"text\" placeholder=\"Type\" aria-label=\"Type\" data-focus-on-appear>"),
			"the input carries its placeholder as the accessible name and the focus hook: \(html)")
		#expect(!html.contains("data-focus-on-appear=\"\""), "the focus hook is a bare presence attribute: \(html)")
	}

	@Test("an empty placeholder falls back to the localized type-a-command label")
	func emptyPlaceholderFallsBackToLocalizedLabel() {
		let html = paletteHTML(WebUICommandPalette(commands: [.init("Open", group: "File")], placeholder: ""))
		let label = RenderContext.currentStrings.typeACommand
		#expect(html.contains("aria-label=\"\(label)\""), "expected the localized label \(label): \(html)")
		#expect(html.contains("placeholder=\"\""), "the placeholder itself stays empty: \(html)")
	}

	// MARK: - the wiring that must survive

	@Test("the root keeps its dialog and wired identity on a native popover panel")
	func rootKeepsItsWiring() {
		let html = paletteHTML(WebUICommandPalette(
			commands: [.init("Open", group: "File")], id: "cp", onSelect: palettePick
		))
		#expect(html.contains("<div class=\"command-palette\" data-component-id=\"\(ComponentID(seed: "cp").value)\" data-event=\"click\" data-events=\"click,input\" popover data-popover role=\"dialog\" aria-modal=\"true\">"),
			"the root's wiring pair, popover panel and markers must be unchanged: \(html)")
		#expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
		#expect(!html.contains("data-filter-list"), "the retired filter marker shipped: \(html)")
	}

	// MARK: - focus at open (WA-11b finding, fixed in WA-16)

	@Test("the popover bridge hands focus to the panel's focus-on-appear control after showPopover()")
	func popoverBridgeFocusesAfterShow() throws {
		// the bind pass runs while the panel is still hidden (a hidden field
		// cannot take focus), so the popover bridge runs the pass again right
		// after `showPopover()` — the fix that lands focus on the palette input.
		let root = FrozenSurface.packageRoot()
		let boot = try String(
			contentsOf: root.appendingPathComponent("designer/assets/engine/core/00-boot-config.js"),
			encoding: .utf8
		)
		#expect(boot.contains("el.querySelectorAll('[data-focus-on-appear]')"), "the popover bridge lost the focus-on-appear scan")
		#expect(boot.contains("el.showPopover(); focusPanel(el)"), "the focus pass must run right after showPopover()")
		#expect(boot.contains("live.closest('[contenteditable]')"), "the no-yank guard is missing")
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("focusPanel"), "the served kernel lost the popover focus pass")
		#expect(kernel.contains("[data-focus-on-appear]"), "the served kernel lost the focus-on-appear selector")
		#expect(kernel.contains("showPopover();focusPanel("), "the minified kernel must call the focus pass after showPopover()")
		// the palette input is the control the pass lands on, inside the panel.
		let html = paletteHTML(WebUICommandPalette(commands: [.init("Open", group: "File")], placeholder: "Type"))
		#expect(html.contains(" popover data-popover ") && html.contains("data-focus-on-appear>"),
			"the palette root is a native popover panel and its input carries the focus hook: \(html)")
	}

	@Test("a typed target folds the panel's row ids and keeps every attribute")
	func typedTargetFoldsRowIDs() {
		let html = paletteHTML(WebUICommandPalette(
			commands: [.init("Open", group: "File"), .init("About", group: "Help")],
			target: PaletteTarget.finder,
			onSelect: palettePick
		))
		let base = PaletteTarget.finder.token
		#expect(html.contains("data-component-id=\"\(base.domID)\""), "the target names the root: \(html)")
		#expect(html.contains("id=\"\(base.child("cmd").child(0).domID)\" tabindex=\"-1\" role=\"option\" aria-selected=\"false\" data-key-activate>"),
			"row 0 folds out of the target and keeps the option attributes: \(html)")
		#expect(html.contains("id=\"\(base.child("cmd").child(1).domID)\""), "row 1 folds out of the target: \(html)")
		#expect(html.contains("data-roving role=\"listbox\""), "the panel attributes survive the typed door: \(html)")
		#expect(html.contains("id=\"\(base.child("input").domID)\""), "the query field folds out of the target: \(html)")
	}
}
