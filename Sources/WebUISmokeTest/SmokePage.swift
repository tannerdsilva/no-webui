import Foundation
import WebUI
import WebUIDesignSystem
import WebUIChart
import WebUIChartSpec
import WebUIIslandFixtures
import WebUIWire
import WebUIServer

// the smoke page itself: state, the interactive surfaces, and the page
// assembly. the page is a `SceneStatefulPage` rendered from a `Binding<SmokeState>`
// — a control mutates the store through the binding and answers with the
// fragment the wire has always carried. the document is the scene's own
// (`document(_:_:)`), so the render token, the capability list and the pruned
// sheet URL are folded at exactly the seam the gates read.

// MARK: - Shared state

/// the smoke page's whole remembered state, as one value.
///
/// value semantics are the point: the page body receives only what the store
/// holds, and a control's write is a key-path commit through the render pass's
/// binding — there is no second writer and no lock in this file.
struct SmokeState: Sendable {
	var count = 0
	var progress = 0.25
	var echo = ""
	/// interactive table demo (server is the source of truth)
	var tableSortColumn = 0
	var tableSortAsc = true
	var tableSelected: Set<String> = []
	var tableExpanded: Set<String> = []
	/// interactive chart demo (chart selection: click a bar → server re-renders)
	var hiddenColumns: Set<Int> = []
	var chartSelected: String? = nil
}

// MARK: - Interactive table demo data

/// the base direction for the page: `WEBUI_DIR=rtl` renders every surface
/// mirrored, which is how the interactive page gets an rtl pass.
let smokeDir = ProcessInfo.processInfo.environment["WEBUI_DIR"]

let smokeTableRecords: [(id: String, name: String, region: String, ms: Int, detail: String)] = [
	("web", "web", "us-east-1", 42, "8 instances · 99.98% SLA · canary 10% to v2.14"),
	("api", "api", "eu-west-2", 18, "4 instances · 99.95% SLA · zero-downtime deploys"),
	("search", "search", "us-west-2", 61, "12 shards · 99.9% SLA · 3 warm nodes"),
	("auth", "auth", "ap-south-1", 9, "3 instances · 100% SLA · hardware-backed keys"),
]

/// the column menu's patch target.
///
/// one declaration names both the `id` the menu root ships and the id the
/// fragment replaces, so the two cannot drift. it is the page's one minted
/// identity: every other id here is addressed by a gate (`#counter-value`, the
/// table's `<id>-sort-*` controls, `#btn-island-rerender`), which pins its
/// literal spelling, and a `DOMTarget` token is opaque by construction.
enum SmokeColumnMenu: String, DOMTarget {
	/// the menu panel the column list lives in.
	case panel = "smoke-column-menu"
}

/// the column-visibility control for the smoke table: a plain `WebUIMenu`
/// dispatched by `targetId` (the container-handler pattern), whose effect is
/// page state. the handler re-emits the menu (check marks) and the table
/// (which stops emitting the hidden column) — the p4 surface, on the page the
/// full-stack gate drives.
func smokeColumnMenuHTML(_ state: Binding<SmokeState>) -> String {
	let columns = ["Name", "Region", "p95"]
	let hidden = state.hiddenColumns.wrappedValue
	return WebUIMenu(
		items: columns.enumerated().map { index, name in
			WebUIMenu.Item(
				name,
				icon: hidden.contains(index) ? .xCircle : .checkCircle
			)
		},
		id: SmokeColumnMenu.panel.idToken,
		onSelect: { event in
			// `WebUIMenu` self-wires each item as `<id>-item-<index>` and hands
			// the clicked one back as `targetId`; the index is the frame's last
			// slot. the typed generic menu the plan names would decode this into
			// the item type, but that is a `WebUIDesignSystem` change (the
			// deprecated component owns the suffix), not a page one.
			guard let raw = event.targetID,
			      let last = raw.split(separator: "-").last,
			      let index = Int(last) else { return [] }
			var next = state.hiddenColumns.wrappedValue
			if next.contains(index) {
				next.remove(index)
			} else {
				next.insert(index)
			}
			state.hiddenColumns.wrappedValue = next
			return [
				FragmentUpdate(FragmentPatch.replace(SmokeColumnMenu.panel) {
					Raw(.trusted(smokeColumnMenuHTML(state)))
				}),
				FragmentUpdate(id: "interactive-table", html: interactiveTableHTML(state)),
			]
		},
		header: "Columns",
		panel: true
	).markup.html
}

func interactiveTableHTML(_ state: Binding<SmokeState>) -> String {
	let snapshot = state.wrappedValue
	let col = snapshot.tableSortColumn
	let asc = snapshot.tableSortAsc
	let sorted = smokeTableRecords.sorted { a, b in
		let less: Bool
		switch col {
		case 1: less = a.region.localizedCaseInsensitiveCompare(b.region) == .orderedAscending
		case 2: less = a.ms < b.ms
		default: less = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
		}
		return asc ? less : !less
	}
	let rows = sorted.map { (rec: (id: String, name: String, region: String, ms: Int, detail: String)) in
		[Text(rec.name), Text(rec.region), Text("\(rec.ms) ms")]
	}
	let details = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, Text($0.detail)) })

	// Typed handlers: the table self-wires each control as a routed component
	// under its stable id ({id}-sort-{col} / -select-all / -select-{rowId} /
	// -expand-{rowId}). `me` references the table root, so the handler can
	// re-render the table in place with zero id strings. The fullstack driver
	// drives these same controls over the WS by their component ids.
	return WebUITable(
		headers: ["Name", "Region", "p95"],
		rows: rows,
		alignments: [.leading, .leading, .trailing],
		id: "interactive-table",
		sortableColumns: [0, 1, 2],
		hiddenColumns: snapshot.hiddenColumns,
		sort: (col, asc ? .ascending : .descending),
		selectable: true,
		rowIds: sorted.map { $0.id },
		selectedRows: snapshot.tableSelected,
		expandedRows: snapshot.tableExpanded,
		rowDetails: details
	)
	.onSort { me, column in
		var next = state.wrappedValue
		if next.tableSortColumn == column { next.tableSortAsc.toggle() }
		else { next.tableSortColumn = column; next.tableSortAsc = true }
		state.wrappedValue = next
		return [me.replace(with: interactiveTableHTML(state))]
	}
	.onSelectAll { me in
		var next = state.wrappedValue
		if next.tableSelected.count == smokeTableRecords.count { next.tableSelected = [] }
		else { next.tableSelected = Set(smokeTableRecords.map { $0.id }) }
		state.wrappedValue = next
		return [me.replace(with: interactiveTableHTML(state))]
	}
	.onSelect { me, rowID in
		var next = state.wrappedValue
		if next.tableSelected.contains(rowID) { next.tableSelected.remove(rowID) }
		else { next.tableSelected.insert(rowID) }
		state.wrappedValue = next
		return [me.replace(with: interactiveTableHTML(state))]
	}
	.onToggleExpand { me, rowID in
		var next = state.wrappedValue
		if next.tableExpanded.contains(rowID) { next.tableExpanded.remove(rowID) }
		else { next.tableExpanded.insert(rowID) }
		state.wrappedValue = next
		return [me.replace(with: interactiveTableHTML(state))]
	}
	.markup.html
}

// MARK: - Display-element views (stable ids, no event handlers)
//
// each region is a typed view: the page body renders it directly, and a
// control's handler hands the same view's bytes to the fragment it answers
// with — one definition, so the served page and its patch cannot drift.

func counterValueView(_ n: Int) -> some View {
	Element(
		.div,
		[.id("counter-value"), .role(.status)]
	) {
		Span { Text("\(n)") }
	}
	.styled(SmokeStyle.counterValue)
}

func counterValueHTML(_ n: Int) -> String {
	counterValueView(n).markup.html
}

func progressValueView(_ value: Double) -> some View {
	Div(id: "progress-value") {
		WebUIProgress(value: value, tone: .primary, showLabel: true, size: .md)
	}
}

func progressValueHTML(_ value: Double) -> String {
	progressValueView(value).markup.html
}

func echoOutView(_ text: String) -> some View {
	Element(
		.div,
		[.id("echo-out"), .role(.status)]
	) {
		Span { Text(text) }
			.sheetClass(SmokeClass.echoText)
			.styled(SmokeStyle.echoText)
	}
	.styled(SmokeStyle.echoOut)
}

func echoOutHTML(_ text: String) -> String {
	echoOutView(text).markup.html
}

// MARK: - Interactive chart demo data

let smokeChartData: [(month: String, product: String, sales: Double)] = [
	("Jan", "Atlas", 12), ("Jan", "Boreas", 8),
	("Feb", "Atlas", 20), ("Feb", "Boreas", 15),
	("Mar", "Atlas", 16), ("Mar", "Boreas", 24),
]

func smokeChartHTML(_ state: Binding<SmokeState>) -> String {
	Chart(smokeChartData) { d in
		.bar(x: .value("Month", d.month), y: .value("Sales", d.sales), stacking: .unstacked)
			.foregroundStyle(by: d.product)
	}
		.chartID("smoke-chart")
		.chartTitle("Quarterly sales by product")
		.chartAccessibilityLabel("Bar chart of quarterly sales by product")
		.chartYScale(.linear(domain: 0...28))
		.chartXSelection(state.chartSelected.wrappedValue.map { Plottable.category($0) })
		.onSelectMark { me, category in
			var next = state.wrappedValue
			next.chartSelected = (next.chartSelected == category) ? nil : category
			state.wrappedValue = next
			return [me.replace(with: smokeChartHTML(state))]
		}
		.markup.html
}

// MARK: - The page's own style catalog

/// the declarations a ``Style`` carries, with a rejected `raw` value dropped.
///
/// the file-local collector the style catalog is written in, so a rule reads as
/// the declaration list it is. `raw` answers `nil` for a value that would end the
/// declaration or escape the style element; the render check on this page counts
/// the compiled declarations, so a dropped one is a failure, never a silent loss.
private func decls(_ entries: StyleDecl?...) -> [StyleDecl] { entries.compactMap { $0 } }

/// the smoke page's own class vocabulary: the tokens the shipped sheet does not
/// declare.
///
/// the target sees the generated `SheetClass` catalog (it imports
/// `WebUIDesignSystem`), so every class the sheet *does* declare goes through
/// that door; these five are the page's, spelled once here. conformance is the
/// declaration: `CSSClass` supplies `token` from the raw value, and
/// `SheetClassToken` supplies the same string through the sheet-token door.
enum SmokeClass: String, Sendable, CSSClass, SheetClassToken {
	/// the island chip's rule-bearing variant class.
	case islandValidate = "island--validate"
	/// the island chip's message line.
	case islandMessage = "island__msg"
	/// the table card's column-menu row.
	case columns = "smoke__columns"
	/// the island card's input row.
	case islandRow = "smoke__island-row"
	/// the echoed text's class token.
	///
	/// the rule behind it is ``SmokeStyle/echoText``; the token stays because the
	/// smoke gate asserts the served page carries it ("live input echo
	/// rendered"), so it is a hook the gate addresses — the same shape
	/// `AuthDemo`'s `LoginClass.form` keeps for `passkey-smoke.mjs`.
	case echoText = "echo-out__text"

	/// the same token through the sheet-token door.
	var cssClass: String { rawValue }
}

/// the smoke page's own styles, co-located with the page that renders them.
///
/// none of these classes is declared by the shipped sheet, so the page scopes
/// them: each ``Style`` is a class token (`.w-<8 base36>`) on the element and a
/// rule in the document's `@layer host` block, both arriving through
/// ``View/styled(_:)``. the declarations are the ones the page-scoped `<style>`
/// block carried, in the order it carried them — only the selector moved, from a
/// named class to the style's own token.
///
/// the catalog rides the page body (``View/styleScope(_:)``), so the document's
/// own render walk harvests it: a style a branch did not take today still ships
/// its rule.
enum SmokeStyle: StyleScope {
	/// every style the page can render, in the order the old block listed them.
	static var allStyles: [Style] {
		[
			page, pageNarrow, header, headerTitle, subtitle, content, card, cardHeading,
			actions, counterValue, echoOut, echoText, tableWrap, chart, hint,
		]
	}

	/// the page frame: one centred column, bounded and spaced by tokens.
	static let page = Style(decls(
		.maxWidth(.rem(56)),
		.raw(.margin, "0 auto"),
		.raw(.padding, "var(--space-8) var(--space-6) var(--space-10)")
	))

	/// the page frame at phone width: the narrower gutter, as a media-only
	/// override.
	///
	/// no base declarations on purpose — the padding belongs to the query. a
	/// ``Style`` with an empty base list ships no class rule, and
	/// ``StyleRuleBranch/scoped(_:declarations:)`` carries the delta inside
	/// `@media`, so this style is the override the vocabulary could not express
	/// before: the page element names it beside ``page`` and, because the branch
	/// rule follows the base rule in `@layer host`, the gutter wins at ≤720px
	/// without restating the desktop frame at every other width.
	static let pageNarrow = Style(
		[],
		branches: [.scoped(.media("(max-width: 720px)"), declarations: decls(.raw(.padding, "var(--space-6) var(--space-4) var(--space-8)")))]
	)

	/// the banner above the cards.
	static let header = Style(decls(
		.margin(.bottom, .six)
	))

	/// the banner's title.
	static let headerTitle = Style(decls(
		.fontSize(.xxl),
		.raw(.fontWeight, "700"),
		.raw(.custom("letter-spacing"), "-0.02em"),
		.raw(.custom("line-height"), "1.15")
	))

	/// the banner's caption.
	static let subtitle = Style(decls(
		.margin(.top, .two),
		.color(.textMuted),
		.fontSize(.sm)
	))

	/// the content column: one grid of cards.
	static let content = Style(decls(
		.display(.grid),
		.raw(.gap, "var(--space-5)")
	))

	/// one card's own padding, on the card element the grid spaces.
	static let card = Style(decls(
		.padding(.five)
	))

	/// a card's title.
	///
	/// declared and addressed by no element, deliberately: the selector it
	/// replaced (`.smoke__content > .card > h3`) stopped matching when the card
	/// grew its `card__body` wrapper, so these headings have always rendered with
	/// the sheet's own `h3` rule. keeping the declarations preserves what the
	/// block shipped; naming a token would style the page for the first time.
	static let cardHeading = Style(decls(
		.fontSize(.sm),
		.raw(.fontWeight, "600"),
		.color(.textMuted),
		.raw(.custom("text-transform"), "uppercase"),
		.raw(.custom("letter-spacing"), "0.04em"),
		.margin(.bottom, .four)
	))

	/// a row of controls.
	static let actions = Style(decls(
		.display(.flex),
		.raw(.gap, "var(--space-2)"),
		.margin(.top, .four)
	))

	/// the live count: digits that do not shimmy as they change.
	static let counterValue = Style(decls(
		.fontSize(.xxxl),
		.raw(.fontWeight, "700"),
		.raw(.custom("font-variant-numeric"), "tabular-nums"),
		.raw(.custom("line-height"), "1.1"),
		.margin(.bottom, .one)
	))

	/// the echoed input line.
	static let echoOut = Style(decls(
		.margin(.top, .three),
		.fontSize(.sm),
		.color(.textMuted),
		.minHeight(.em(1.4))
	))

	/// the echoed text itself.
	static let echoText = Style(decls(
		.color(.text),
		.fontFamily(.mono)
	))

	/// the interactive table's scroll wrap: the sheet's own class plus the one
	/// offset the page adds.
	static let tableWrap = Style(decls(
		.margin(.top, .two)
	))

	/// the routed chart's region.
	static let chart = Style(decls(
		.margin(.top, .one)
	))

	/// a card's caption line.
	static let hint = Style(decls(
		.margin(.top, .three),
		.fontSize(.xs),
		.color(.textFaint)
	))
}

// MARK: - Capability islands
//
// the conformers below are the *fixtures themselves*, not smoke-local copies:
// `IslandView` mounts `WidthProbeIsland`/`ChartIsland`/`CounterIsland` from
// the modules their artifacts are built from, so the server-rendered fallback
// and the wasm mount are one `body` by construction. `SmokeValidateIsland`
// stays local because the validate artifact's region is the rules envelope,
// which the generic string mount does not carry.

/// the typed surface behind `island-typed`: a `validate` region mounted through
/// `IslandView` so `WebUIDocument` grants the capability from the declaration
/// alone and the raw region above shares the same single fetch.
///
/// its `{"input":…}` mount envelope carries no validation rules, so the mounted
/// chip is the vacuous `valid` — the rule-bearing envelope stays with the
/// hand-rolled region.
enum SmokeValidateIsland: Island {
	static let name = "validate"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Element(
			.div,
			[
				.sheetClass(SheetClass.island),
				.sheetClass(SmokeClass.islandValidate),
				.sheetClass(SheetClass.islandOk),
				.role(.status),
			]
		) {
			Element(.span, [.sheetClass(SheetClass.islandDot)])
			Element(.span, [.sheetClass(SmokeClass.islandMessage)]) { Text("valid") }
		}.viewNode
	}
}

/// the typed surface behind `island-greet`: a capability with no artifact, so
/// the engine attempts the lazy fetch once, fails cleanly, and the region
/// keeps its server-rendered fallback — the same swift a wasm build of this
/// island would have shipped.
enum SmokeGreetIsland: Island {
	static let name = "typed-greet"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Element(.span, [.sheetClass(SmokeClass.islandMessage)]) { Text("hello, \(input)") }.viewNode
	}
}

// MARK: - The handler-only seam

/// registers outcome handlers into the ambient render pass without emitting
/// markup.
///
/// this is the typed twin of what every `.onClick`/`.control` modifier does
/// under the hood (`RenderContext.register`), for the one control whose markup
/// is fixed and whose id must not appear in the page: the reserved
/// `redirect-test` component the fullstack driver dispatches to. the view
/// renders zero bytes, so the served DOM (and the 27-component pin) is
/// unchanged.
struct RenderPassHandlers: View {
	let registrations: [(ComponentID, OutcomeHandler)]

	func render(into buffer: inout HTMLBuffer) {
		guard var context = RenderContext.current else { return }
		for (id, handler) in registrations {
			context.register(outcome: handler, for: id)
		}
	}
}

// MARK: - The page

/// the smoke page as a stateful scene: a pure function of ``SmokeState``
/// rendered from the pass's binding.
struct SmokePage: SceneStatefulPage {
	typealias State = SmokeState

	/// the page's state belongs to the process, not to one tab: the gates load
	/// the page, then drive the socket the load minted, and a shared store is
	/// the single-room shape the fixture has always had.
	static let store = Store(SmokeState())

	func initialState() -> SmokeState { SmokeState() }

	/// the document a scene wraps the rendered body in. built from the render's
	/// own token (never the app's stamp — this host's page has always carried
	/// exactly `renderToken` + the capability list + the island table).
	///
	/// the body travels as a node, not as bytes: the document materializes it
	/// itself, so the same walk that writes the page harvests the ``SmokeStyle``
	/// catalog into one `@layer host` block and mints the ids this load
	/// registers.
	static func document(_ body: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
		let config = RuntimeConfig(
			renderToken: runtime.renderToken,
			capabilities: ["validate", "never-built", "offline"],
			// the generated island table, as a consumer's host would publish it:
			// the engine fetches `/__assets/webui-<name>.<sha8>.wasm` (immutable)
			// instead of revalidating the alias on every boot.
			islandURLs: WebUIIslandAssets.urls
		)
		return WebUIDocument(
			body: body,
			title: "Design System Full-Stack Smoke Test",
			clientMode: ClientBoot(config: config),
			dir: smokeDir,
			// this page declares its own reachability (D19): the sheet is pruned
			// to the classes the body actually carries, so the browser gate can
			// prove pruned-vs-full equivalence on a real page. the engine's own
			// class vocabulary is part of every declaration
			// (`DesignSystemAssets.stylesheetURL(declaring:)` unions it), so the
			// status chip and upload tray keep their rules.
			stylesheetURL: DesignSystemAssets.stylesheetURL(declaring: sheetClasses(in: body))
		)
	}

	/// the class tokens the body carries, from one census render.
	///
	/// the census is a byte scan (`HTMLClassValidator`), so the body has to
	/// materialize for it — and materializing is what mints a `data-component-id`
	/// and registers its handler. running it under a scratch context (its own
	/// router, its own session) keeps that cost off this load's mint counters:
	/// the ids a page ships are the ids its load registered, so the census's ids
	/// are discarded with the context that minted them.
	private static func sheetClasses(in body: ViewNode) -> Set<String> {
		let scratch = RenderContext(router: EventRouter())
		let markup = RenderContext.$current.withValue(scratch) { body.markup.html }
		return HTMLClassValidator.classes(in: markup)
	}

	@ViewBuilder
	func body(_ state: Binding<SmokeState>) -> some View {
		Div {
			// the reserved component the fullstack driver dispatches to: a handler
			// on the router (not a branch in a dispatch loop), so a `redirect-test`
			// event still answers `{type:redirect,url:'/',replace:true}`. it renders
			// no markup, so the interactive-component count is untouched.
			RenderPassHandlers(registrations: [
				(ComponentID("redirect-test"), { @Sendable _ in .redirect(to: "/", replace: true) }),
			])
			Header {
				Heading("Design System — Full-Stack Smoke Test", level: .h1)
					.styled(SmokeStyle.headerTitle)
				Div {
					Text("Live event routing: click / type → WebSocket → Swift EventRouter → fragment patch → DOM.")
				}
				.styled(SmokeStyle.subtitle)
			}
			.styled(SmokeStyle.header)
			Main {
				// Counter card
				WebUICard(elevation: .elevated) {
					Heading("Counter", level: .h3)
					counterValueView(state.count.wrappedValue)
					Div {
						WebUIButton("−", appearance: .secondary, size: .md, id: "btn-dec")
							.onFragments(.click) { _ in
								let next = state.count.wrappedValue - 1
								state.count.wrappedValue = next
								return [FragmentUpdate(id: "counter-value", html: counterValueHTML(next))]
							}
						WebUIButton("+", appearance: .primary, size: .md, id: "btn-inc")
							.onFragments(.click) { _ in
								let next = state.count.wrappedValue + 1
								state.count.wrappedValue = next
								return [FragmentUpdate(id: "counter-value", html: counterValueHTML(next))]
							}
						WebUIButton("Reset", appearance: .ghost, size: .sm, id: "btn-reset")
							.onOptimisticClick(
								predict: { [FragmentUpdate(id: "counter-value", html: counterValueHTML(0))] },
								perform: { _ in
									state.count.wrappedValue = 0
									return [FragmentUpdate(id: "counter-value", html: counterValueHTML(0))]
								}
							)
					}
					.styled(SmokeStyle.actions)
				}
					.styled(SmokeStyle.card)
				// Progress card
				WebUICard(elevation: .outlined) {
					Heading("Progress", level: .h3)
					progressValueView(state.progress.wrappedValue)
					Div {
						WebUIButton("−10%", appearance: .secondary, size: .sm, id: "btn-pdec")
							.onFragments(.click) { _ in
								let next = max(0, state.progress.wrappedValue - 0.1)
								state.progress.wrappedValue = next
								return [FragmentUpdate(id: "progress-value", html: progressValueHTML(next))]
							}
						WebUIButton("+10%", appearance: .primary, size: .sm, id: "btn-pinc")
							.onFragments(.click) { _ in
								let next = min(1, state.progress.wrappedValue + 0.1)
								state.progress.wrappedValue = next
								return [FragmentUpdate(id: "progress-value", html: progressValueHTML(next))]
							}
					}
					.styled(SmokeStyle.actions)
				}
					.styled(SmokeStyle.card)
				// Echo card
				WebUICard(elevation: .flat) {
					Heading("Echo (input → server → DOM)", level: .h3)
					WebUIInput(placeholder: "Type something…", id: "echo-input", label: "Input", helpText: "Round-trips over the WebSocket.")
						.onFragments(.input) { event in
							let next = event.value ?? ""
							state.echo.wrappedValue = next
							return [FragmentUpdate(id: "echo-out", html: echoOutHTML(next))]
						}
					echoOutView(state.echo.wrappedValue)
				}
					.styled(SmokeStyle.card)
				// Interactive table card — sortable · selectable · expandable.
				// The persistent .table-wrap div carries the STABLE routing anchor
				// (data-component-id="interactive-table"); the inner element is
				// re-patched wholesale on every state change. One container handler
				// dispatches on event.data.targetId — the server is the source of
				// truth for sort, selection and expansion.
				WebUICard(elevation: .outlined) {
					Heading("Table (sort · select · expand)", level: .h3)
					Div {
						Raw(.trusted(smokeColumnMenuHTML(state)))
						Div {
							Text("Use the Columns menu to hide one - the server owns the state.")
						}
						.styled(SmokeStyle.hint)
					}
					.sheetClass(SmokeClass.columns)
					Div(id: "interactive-table-anchor") {
						Raw(.trusted(interactiveTableHTML(state)))
					}
					.sheetClass(SheetClass.tableWrap)
					.styled(SmokeStyle.tableWrap)
				}
					.styled(SmokeStyle.card)
				// Interactive chart card — WebUIChart bar chart; clicking a
				// bar routes through the runtime (SVG-safe parentNode walk)
				// to the container handler, which toggles the x-selection
				// and re-renders the figure (server is the source of truth).
				// The stable #smoke-chart-anchor div carries the routing
				// anchor (data-component-id="smoke-chart") and is NEVER
				// patched; the inner figure is re-patched in place by its own
				// id (the runtime replaces the element the fragment names).
				WebUICard(elevation: .elevated) {
					Heading("Chart (bars · selection)", level: .h3)
					Div(id: "smoke-chart-anchor") {
						Raw(.trusted(smokeChartHTML(state)))
					}
					.styled(SmokeStyle.chart)
					Div {
						Text("Click a bar to toggle its selection.")
					}
					.styled(SmokeStyle.hint)
				}
					.styled(SmokeStyle.card)
				// p5 surface: the polar marks and the gradient fill, shown so the
				// preview reflects the whole chart library. static — no handlers,
				// so no data-component-id and the interactive-count pin is
				// unaffected by this card (the routed chart is the one above).
				WebUICard(elevation: .elevated) {
					Heading("Charts (radar · radial · gradient)", level: .h3)
					Div {
						Chart([
							.radar([("speed", 8), ("reliability", 6), ("cost", 4), ("support", 7), ("reach", 5)], series: "eu")
								.foregroundStyle(by: "eu"),
							.radar([("speed", 5), ("reliability", 9), ("cost", 7), ("support", 3), ("reach", 8)], series: "us")
								.foregroundStyle(by: "us"),
						])
						.chartTitle("Radar")
						.chartHeight(260)
						.chartAspectRatio(1)
						Chart([
							.radial(value: 72, of: 100, series: "cpu")
								.foregroundStyle(by: "cpu"),
						])
						.chartTitle("Radial gauge")
						.chartHeight(260)
						.chartAspectRatio(1)
						.chartLegend(LegendConfig(position: .hidden))
					}
					.sheetClass(SheetClass.grid)
					.sheetClass(SheetClass.grid2)
					Chart(Array([12.0, 18.0, 15.0, 24.0, 31.0, 27.0, 38.0].enumerated().map { (x: Double($0.offset + 1), y: $0.element) })) { p in
						[
							.area(x: .value("Week", p.x), y: .value("Requests", p.y), gradient: .fade(.c3))
								.foregroundStyle(by: "requests"),
							.line(x: .value("Week", p.x), y: .value("Requests", p.y), interpolation: .catmullRom)
								.foregroundStyle(by: "requests"),
						]
					}
					.chartTitle("Area with a gradient fill")
					.chartHeight(240)
					.chartLegend(LegendConfig(position: .hidden))
				}
					.styled(SmokeStyle.card)
				// p7 surface: the zero-js long tail. the entries carry no href, so
				// they render as plain rows — nothing interactive, nothing to wire.
				WebUICard(elevation: .elevated) {
					Heading("Carousel · Menubar (no client script)", level: .h3)
					WebUIMenubar(items: [
						WebUIMenubar.Item("File", entries: [.init("New"), .init("Open"), .init("Export")]),
						WebUIMenubar.Item("View", entries: [.init("Zoom in"), .init("Zoom out"), .init("Reset")]),
						WebUIMenubar.Item("Help", entries: [.init("Shortcuts")]),
					], id: "smoke-menubar")
					WebUICarousel(id: "smoke-carousel", label: "Smoke slides", slides: [
						VStack(alignment: .leading, spacing: 8) {
							Heading("Scroll-snap", level: .h3)
							Paragraph("Focus the track and press the arrow keys — it scrolls natively, with no script.")
						}
						.padding(16),
						VStack(alignment: .leading, spacing: 8) {
							Heading("Dots are anchors", level: .h3)
							Paragraph("They jump to a slide; tracking the current one would need script, so it is not claimed.")
						}
						.padding(16),
						])
				}
					.styled(SmokeStyle.card)
				WebUICard(elevation: .elevated) {
					Heading("Island validation (same Swift in wasm)", level: .h3)
					Div {
						Text("Type a value: ")
						VoidElement(
						.input,
						[
							.id("island-input"),
							.data(name: "island-input", value: "island-validate"),
							.sheetClass(SheetClass.input),
							.type("text"),
							.value("a"),
						]
					)
					}
					.sheetClass(SmokeClass.islandRow)
					Raw(.trusted("<div id=\"island-validate\" data-webui-island=\"validate\" data-webui-args='{\"value\":\"a\",\"rules\":[{\"rule\":\"required\"},{\"rule\":\"minLength\",\"arg\":4}]}'></div>"))
					Raw(.trusted("<div id=\"island-never\" data-webui-island=\"never-built\" data-webui-args='{}'></div>"))
				// W3.6 — the typed capability surface: these two regions are
				// declared, not hand-wired. `WebUIDocument` collects their
				// names out of the body and folds them into the emitted
				// config, so the engine grants + fetches + mounts with no
				// manual `capabilities` entry. `island-typed` shares the
				// existing `validate` artifact with the raw region above
				// (one fetch serves both — the smoke gate counts); its
				// `{"input":…}` mount envelope carries no validation rules,
				// so the mounted chip is the vacuous `valid`, while the
				// rule-bearing envelope stays with the raw region.
				Div(id: "island-typed") {
					IslandView(SmokeValidateIsland.self, input: "a")
				}
				// `typed-greet` has no artifact: the engine attempts the lazy
				// fetch once, fails, and the region keeps its server-rendered
				// fallback — the same swift a wasm build would have shipped.
				Div(id: "island-greet") {
					IslandView(SmokeGreetIsland.self, input: "world")
				}
				// the resizable region: `data-webui-island-resize` makes the
				// engine re-render it at the measured container width on
				// mount and on every resize. the wrapper carries the id the
				// patch-harness control below replaces. the mounted type is
				// the fixture the `width-probe` artifact is built from.
				Div(id: "island-width") {
					IslandView(WidthProbeIsland.self, input: "width probe")
				}
				// the typed region: the args attribute carries a base64
				// frame instead of json, which the engine passes through
				// untouched — the resize loop re-invokes it exactly like any
				// other resizable region. `data-chart-width` is the browser
				// gate's witness that the marker followed the measurement,
				// and the mark clicks are client-local (`interactive: true`):
				// no websocket frame, no server handler.
				Div(id: "island-chart") {
					IslandView(
						ChartIsland.self,
						input: .bars(title: "quarterly", values: [3, 7, 2, 9, 5], interactive: true)
					)
				}
				// the interactive region (W7): its control carries
				// `data-island-action` and nothing else, so a click reduces
				// the count inside the artifact and patches the region with
				// no websocket frame. the browser gate asserts exactly that.
				Div(id: "island-counter") {
					IslandView(CounterIsland.self, input: "0")
				}
					Div {
						WebUIButton("Re-render island", appearance: .secondary, size: .sm, id: "btn-island-rerender")
							.onFragments(.click) { _ in
								let region = IslandView(WidthProbeIsland.self, input: "width probe").markup.html
								return [FragmentUpdate(id: "island-width", html: "<div id=\"island-width\">" + region + "</div>")]
							}
					}
					.styled(SmokeStyle.actions)
					Div {
						Text("The chip above is composed by a lazily loaded wasm island (no round trip).")
					}
					.styled(SmokeStyle.hint)
				}
					.styled(SmokeStyle.card)
				// File upload card — the post with a real action ships NATIVELY
				// (the browser's own multipart encoder, exact bytes, no JS),
				// even though the form is a wired component: the engine's
				// submit guard lets a real-action + method=post form with a
				// file input through (plan w3.3, G5). the fullstack gate
				// drives it with playwright setInputFiles and asserts the
				// server received exactly what it uploaded.
				WebUICard(elevation: .outlined) {
					Heading("File upload (real POST)", level: .h3)
					Div {
						Text("A file input inside a wired component submits natively; the server echoes the exact bytes back.")
					}
					.styled(SmokeStyle.hint)
					Form(action: "/upload", method: .post, enctype: "multipart/form-data") {
						Input(name: "file", type: .file, accept: "application/octet-stream")
						Div {
							Input(type: .submit, value: "Upload")
						}
						.styled(SmokeStyle.actions)
					}
					.onFragments(.submit) { _ in [] }
				}
					.styled(SmokeStyle.card)
			}
		}
		.styled(SmokeStyle.page)
		.styled(SmokeStyle.pageNarrow)
		.styleScope(SmokeStyle.self)
	}
}
