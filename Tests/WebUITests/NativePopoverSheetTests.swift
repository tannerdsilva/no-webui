import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// WA-11b: the native popover/dialog css the component migration relies on.
//
// the sheet resets the UA popover box, paints the open state (`:popover-open`)
// and dims the page behind a modal drawer (`::backdrop`); the drawer is a modal
// `<dialog>` now, so the old `[data-open]` off-canvas rules are gone and the
// `.popover` class the `.popover(isPresented:)` modifier emits still exists.

private func nativeSheet() throws -> String {
	try String(
		contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
}

@Suite("native popover sheet rules")
struct NativePopoverSheetTests {

	@Test("the sheet resets the UA popover box and paints the open state")
	func popoverResetAndOpenState() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		#expect(compact.contains("[popover]{margin:0;padding:var(--space-3);border:var(--border-width)solidvar(--color-border);border-radius:var(--radius-lg);background:var(--color-bg-raised);color:var(--color-text);box-shadow:var(--shadow-lg);}"),
			"the [popover] reset moved")
		#expect(compact.contains(":where([popover]:popover-open){display:block;}"), "the open-state display rule is missing")
		#expect(compact.contains(":popover-open{z-index:var(--z-modal);}"), "the top-layer z rule is missing")
		#expect(compact.contains("[popover]::backdrop{background:"), "the popover backdrop rule is missing")
	}

	@Test("a drawer is a modal dialog with a backdrop, not an off-canvas data-open layer")
	func drawerModalDialogRules() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		#expect(compact.contains(".drawer[open],.drawer:modal{"), "the drawer's native [open]/:modal rules are missing")
		#expect(compact.contains(".drawer::backdrop{background:"), "the drawer's ::backdrop scrim rule is missing")
		#expect(compact.contains(".drawer[open].drawer--right.drawer__panel,.drawer:modal.drawer--right.drawer__panel{margin-inline-start:auto;}"),
			"the right-edge alignment rule is missing")
		#expect(!compact.contains(".drawer[data-open]"), "the retired data-open drawer rules must be gone")
	}

	@Test("the sheet ships the .modal native-dialog variant and its backdrop scrim")
	func modalCardNativeDialogVariant() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		#expect(compact.contains(".modal[open],.modal:modal{position:fixed;inset:0;margin:auto;}"),
			"the modal card's native [open]/:modal centring rule is missing")
		#expect(compact.contains(".modal::backdrop{background:rgba(0,0,0,0.45);}"),
			"the modal card's ::backdrop scrim rule is missing")
		#expect(!compact.contains(".modal{position:fixed"), "the base .modal rule must stay relative")
	}

	@Test("the .popover class the modifier emits is still declared")
	func popoverClassStillDeclared() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		#expect(compact.contains(".popover{"), "the .popover class the modifier's panel carries is gone")
		#expect(compact.contains(".popover__close"), "the .popover__close rule is gone")
	}

	@Test("the command palette restores the centering the popover reset zeroes")
	func commandPaletteCenteredAsPopover() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		#expect(compact.contains(".command-palette{width:min(30rem,92vw);max-width:100%;margin:auto;"), "the palette lost its popover centering")
	}

	@Test("the sheet keeps the narrow-viewport fixes and the view-transition hit-test reset")
	func narrowViewportAndViewTransitionRules() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		// a narrow card must not push the inline-edit input past its column
		#expect(compact.contains(".inline-edit__input{min-width:min(12rem,100%);width:100%;}"),
			"the inline-edit input lost its viewport-bounded width")
		#expect(compact.contains(".inline-edit__editing{display:flex;flex-wrap:wrap;align-items:center;gap:var(--space-2);}"),
			"the inline-edit editing row must wrap")
		// the vertical wizard draws its own connector; the horizontal ::before line is noise there
		#expect(compact.contains(".wizard--vertical.wizard__step:not(:first-child)::before{display:none;}"),
			"the vertical wizard must drop the horizontal step connector")
		// the chart keeps its 92% compression floor: chart-mobile-audit pins painted
		// text >= 11px and forbids shrinking below 92% of --chart-w (narrow plots
		// pan through the .chart__plot scroller instead of compressing further).
		#expect(compact.contains("min-width:calc(var(--chart-w,0px)*0.92);"),
			"the chart svg lost its 92% compression floor")
		#expect(!compact.contains("min-width:min(calc(var(--chart-w,0px)*0.92),100%)"),
			"the chart svg must not shrink below the chart-mobile-audit 92% floor")
		// the view-transition pseudo-element tree is a hit-test surface unless it is told not to be
		#expect(compact.contains("::view-transition{pointer-events:none;}"),
			"the view-transition root lost its pointer-events reset")
	}

	@Test("the anchor rules sit behind the @supports and mode gates so the fallback is never fought")
	func anchorRulesAreGatedForTheFallback() throws {
		let compact = try nativeSheet().filter { !$0.isWhitespace }
		// the native anchor block is @supports-gated and every positioning rule
		// keys on the panel's data-webui-anchor-mode="css" (the kernel bridge
		// writes it only on the css branch), so the frozen fallback's inline
		// geometry (mode="js") is never overridden by the sheet.
		#expect(compact.contains("@supports(anchor-name:--webui-anchor){"))
		#expect(compact.contains("[data-webui-anchor-mode=\"css\"][data-anchor]{position:fixed;inset:auto;margin:0;position-anchor:--webui-anchor;position-try-fallbacks:"))
		#expect(compact.contains("position-anchor:--webui-anchor"))
		#expect(compact.contains("anchor-name:--webui-anchor"))
		#expect(!compact.contains("[data-webui-anchor-mode=\"js\"][data-anchor]{position"))
	}
}
