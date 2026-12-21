import Testing
import WebUI
import WebUIDesignSystem

// the S-B09 split-view presentation contract.
//
// `SplitPresentation` adds `.workspace`: the same two-pane shell with the
// card chrome dropped (no border/radius, flex fill, transparent background) and
// a mobile stack at `48rem` so both panes stay usable at 375px. `.card` (and
// the default) keeps today's exact bytes.

private func splitHTML(_ view: some View) -> String { view.markup.html }

/// the shipped sheet's css with comments and whitespace removed, so a rule's
/// exact declarations are assertable regardless of the working file's layout.
private func compactSheet() -> String {
	let css = WebUIAssets.css
		.replacing(/(?s)\/\*.*?\*\//, with: "")
		.replacing(/\s+/, with: "")
	return css
}

@Suite("SplitWorkspaceTests")
struct SplitWorkspaceTests {

	@Test("default presentation is card and emits no workspace class")
	func defaultPresentationIsCard() {
		let html = splitHTML(WebUISplitView(ratio: 0.4) { Text("lead") } trailing: { Text("trail") })
		#expect(html.contains("class=\"split-view split-view--horizontal\""))
		#expect(!html.contains("split-view--workspace"))
	}

	@Test("explicit .card is byte-identical to the default")
	func explicitCardMatchesDefault() {
		let plain = splitHTML(WebUISplitView(ratio: 0.4) { Text("lead") } trailing: { Text("trail") })
		let card = splitHTML(WebUISplitView(ratio: 0.4, presentation: .card) { Text("lead") } trailing: { Text("trail") })
		#expect(plain == card)
	}

	@Test("workspace presentation adds the workspace class after the orientation class")
	func workspacePresentationHorizontal() {
		let html = splitHTML(WebUISplitView(ratio: 0.4, presentation: .workspace, id: "ws") {
			Text("lead")
		} trailing: {
			Text("trail")
		})
		#expect(html.contains("class=\"split-view split-view--horizontal split-view--workspace\" id=\"ws\""))
		#expect(html.contains("class=\"split-view__pane split-view__pane--leading\">lead</div>"))
		#expect(html.contains("class=\"split-view__pane split-view__pane--trailing\">trail</div>"))
		#expect(html.contains("class=\"split-view__sash\""))
	}

	@Test("workspace presentation composes with the storage-key init and vertical orientation")
	func workspaceStorageKeyInit() {
		let html = splitHTML(WebUISplitView(
			orientation: .vertical,
			ratio: 0.3,
			minimum: 0.1,
			maximum: 0.9,
			storageKey: StorageKeyName("k"),
			collapsible: .leading,
			presentation: .workspace,
			id: "sv"
		) {
			Text("lead")
		} trailing: {
			Text("trail")
		})
		#expect(html.contains("class=\"split-view split-view--vertical split-view--workspace\" id=\"sv\""))
		#expect(html.contains("class=\"split-view__grip\" data-split-grip"))
		#expect(html.contains("class=\"split-view__collapse\" data-split-collapse=\"leading\""))
	}

	@Test("pane and sash classes stay pinned")
	func paneAndSashClasses() {
		let html = splitHTML(WebUISplitView(presentation: .workspace) { Text("a") } trailing: { Text("b") })
		#expect(html.contains("split-view__pane split-view__pane--leading"))
		#expect(html.contains("split-view__pane split-view__pane--trailing"))
		#expect(html.contains("split-view__sash"))
		#expect(html.contains("split-view__grip\" data-split-grip"))
	}

	@Test("the shipped sheet carries the workspace, mobile-stack, kanban-grid, wrap and pagination rules")
	func sheetCarriesTheSBo9Rules() {
		let css = compactSheet()
		#expect(css.contains(".split-view--workspace{border:0;border-radius:0;flex:110;height:100%;min-height:0;background:transparent;}"),
			"split-view--workspace rule missing")
		#expect(css.contains("@media(max-width:48rem){.split-view--horizontal{flex-direction:column;}.split-view--horizontal>.split-view__pane{flex:11auto;}.split-view--horizontal>.split-view__sash{width:auto;height:var(--space-2);cursor:row-resize;}}"),
			"the 48rem split stack block is missing")
		#expect(css.contains(".kanban{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(16rem,100%),1fr));gap:var(--space-3);width:100%;"),
			"the kanban grid rule is missing")
		#expect(!css.contains(".kanban{display:flex"), "the old flex kanban rule survived")
		#expect(css.contains(".hstack.flex-wrap{flex-wrap:wrap;}"), "hstack.flex-wrap rule missing")
		#expect(css.contains(".pagination{display:inline-flex;align-items:center;flex-wrap:wrap;"), "pagination flex-wrap missing")
		#expect(css.contains(".vstack.align-stretch{align-items:stretch;}"), "vstack.align-stretch rule missing")
	}
}
