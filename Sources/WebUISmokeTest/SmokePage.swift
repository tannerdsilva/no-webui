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

// MARK: - The page's identity vocabulary

/// every dom region the smoke page renders, one declaration per element a
/// patch or a gate addresses.
///
/// the id an element ships is its minted token (`i-<8 base36>`); the readable
/// name a gate selects by is the matching ``SmokeHook``. both halves come from
/// a declaration, so neither can drift onto a spelling a handler invents.
@IDScope
enum SmokeRegion {
	/// the counter's value span.
	case counterValue
	/// the progress readout.
	case progressValue
	/// the echo demo's answer.
	case echoOut
	/// the echo input (routed `.input`).
	case echoInput
	/// the interactive table root.
	case interactiveTable
	/// the persistent div the interactive table is re-patched inside.
	case interactiveTableAnchor
	/// the column-visibility menu panel.
	case columnMenu
	/// the chart's stable anchor div.
	case chartAnchor
	/// the decrement button.
	case btnDec
	/// the increment button.
	case btnInc
	/// the reset button.
	case btnReset
	/// the progress decrement button.
	case btnPdec
	/// the progress increment button.
	case btnPinc
	/// the island re-render button.
	case btnIslandRerender
	/// the raw validate island's input.
	case islandInput
	/// the raw rule-bearing validate region.
	case islandValidate
	/// the never-built island region.
	case islandNever
	/// the typed validate island region.
	case islandTyped
	/// the typed greet island region.
	case islandGreet
	/// the resizable width-probe region.
	case islandWidth
	/// the chart island region.
	case islandChart
	/// the counter island region.
	case islandCounter
	/// the carousel demo.
	case smokeCarousel
	/// the menubar demo.
	case smokeMenubar
	/// the glove showcase's calendar region (the anchor its nav patches).
	case gloveCalendar
	/// the glove showcase's stat-card region (the anchor a tap patches).
	case gloveStatCard
	/// the tappable stat card's routing key.
	case gloveStatTap
	/// the glove showcase's reset control.
	case gloveReset
	/// the glove showcase's drop-zone region.
	case gloveDropZone
	/// the drop zone's routing key.
	case gloveUpload
	/// the standalone inline-svg control (routed click over the websocket).
	case smokeSVGControl
	/// the inline-svg control's tap counter readout.
	case smokeSVGOut
}

/// the readable `data-testid` names the smoke and full-stack gates address.
///
/// the pinned contract: these are the exact legacy id spellings the page
/// shipped, now carried by `data-testid` beside each element's opaque id, so a
/// gate's selector stays readable while the id stays minted.
enum SmokeHook: String, TestHook {
	/// the counter's value span.
	case counterValue = "counter-value"
	/// the increment button.
	case btnInc = "btn-inc"
	/// the decrement button.
	case btnDec = "btn-dec"
	/// the reset button.
	case btnReset = "btn-reset"
	/// the progress increment button.
	case btnPinc = "btn-pinc"
	/// the progress decrement button.
	case btnPdec = "btn-pdec"
	/// the progress readout.
	case progressValue = "progress-value"
	/// the echo input.
	case echoInput = "echo-input"
	/// the echo answer.
	case echoOut = "echo-out"
	/// the interactive table root (and the prefix of its derived controls).
	case interactiveTable = "interactive-table"
	/// the div the interactive table is re-patched inside.
	case interactiveTableAnchor = "interactive-table-anchor"
	/// the first sortable header (and the prefix of the `-sort-<n>` family).
	case interactiveTableSort = "interactive-table-sort"
	/// the select-all checkbox control.
	case interactiveTableSelectAll = "interactive-table-select-all"
	/// the expand control prefix (`interactive-table-expand-<row>`).
	case interactiveTableExpand = "interactive-table-expand"
	/// the chart's stable anchor.
	case smokeChartAnchor = "smoke-chart-anchor"
	/// the chart's mark prefix (`smoke-chart-mark-<label>`).
	case smokeChartMark = "smoke-chart-mark"
	/// the island re-render button.
	case btnIslandRerender = "btn-island-rerender"
	/// the width-probe island region.
	case islandWidth = "island-width"
	/// the counter island region.
	case islandCounter = "island-counter"
	/// the chart island region.
	case islandChart = "island-chart"
	/// the typed greet island region.
	case islandGreet = "island-greet"
	/// the typed validate island region.
	case islandTyped = "island-typed"
	/// the carousel demo.
	case smokeCarousel = "smoke-carousel"
	/// the menubar demo.
	case smokeMenubar = "smoke-menubar"
	/// the glove showcase's calendar region.
	case gloveCalendar = "glove-calendar"
	/// the glove showcase's stat-card region.
	case gloveStatCard = "glove-stat-card"
	/// the glove showcase's reset control.
	case gloveReset = "glove-reset"
	/// the glove showcase's drop-zone region.
	case gloveDropZone = "glove-drop-zone"
	/// the standalone inline-svg control (routed click over the websocket).
	case smokeSVGControl = "smoke-svg-control"
	/// the inline-svg control's tap counter readout.
	case smokeSVGOut = "smoke-svg-out"
}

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
	var tableSortColumn: SmokeColumn = .name
	var tableSortAsc = true
	var tableSelected: Set<SmokeRow> = []
	var tableExpanded: Set<SmokeRow> = []
	var hiddenColumns: Set<SmokeColumn> = []
	/// the inline-svg control's routed click count (server-owned).
	var smokeSVGTaps = 0
	/// glove showcase: months from the demo's today month (december 2026).
	var gloveMonthOffset = 0
	/// glove showcase: how many times the stat card has been tapped.
	var gloveTaps = 0
}

// MARK: - Interactive table demo data

/// the base direction for the page: `WEBUI_DIR=rtl` renders every surface
/// mirrored, which is how the interactive page gets an rtl pass.
let smokeDir = ProcessInfo.processInfo.environment["WEBUI_DIR"]

/// the interactive table's row vocabulary.
enum SmokeRow: String, Hashable, Sendable, CaseIterable, CustomStringConvertible {
	case web
	case api
	case search
	case auth

	var description: String { rawValue }
}

/// the interactive table's column vocabulary: the sort key and the
/// column-visibility key are the same declaration.
enum SmokeColumn: String, Hashable, Sendable, CaseIterable {
	case name = "Name"
	case region = "Region"
	case p95 = "p95"

	/// the index the table's sort/hidden sets speak.
	var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

let smokeTableRecords: [(id: SmokeRow, name: String, region: String, ms: Int, detail: String)] = [
	(.web, "web", "us-east-1", 42, "8 instances · 99.98% SLA · canary 10% to v2.14"),
	(.api, "api", "eu-west-2", 18, "4 instances · 99.95% SLA · zero-downtime deploys"),
	(.search, "search", "us-west-2", 61, "12 shards · 99.9% SLA · 3 warm nodes"),
	(.auth, "auth", "ap-south-1", 9, "3 instances · 100% SLA · hardware-backed keys"),
]

/// the column-visibility control for the smoke table: a typed menu whose items
/// declare the column they toggle, so the handler receives a `SmokeColumn` and
/// never parses a `targetId`.
func smokeColumnMenuHTML(_ state: Binding<SmokeState>) -> String {
	let hidden = state.hiddenColumns.wrappedValue
	return Menu(
		items: SmokeColumn.allCases.map { column in
			MenuItem<SmokeColumn>(
				column.rawValue,
				icon: hidden.contains(column) ? .xCircle : .checkCircle,
				action: column
			)
		},
		target: SmokeRegion.columnMenu,
		header: "Columns",
		panel: true,
		style: .menu,
		onSelect: { _, column in
			var next = state.hiddenColumns.wrappedValue
			if next.contains(column) {
				next.remove(column)
			} else {
				next.insert(column)
			}
			state.hiddenColumns.wrappedValue = next
			return [
				FragmentUpdate(FragmentPatch.replace(SmokeRegion.columnMenu) {
					Raw(.trusted(smokeColumnMenuHTML(state)))
				}),
				FragmentUpdate(FragmentPatch.replace(SmokeRegion.interactiveTable) {
					Raw(.trusted(interactiveTableHTML(state)))
				}),
			]
		}
	).markup.html
}

func interactiveTableHTML(_ state: Binding<SmokeState>) -> String {
	let snapshot = state.wrappedValue
	let col = snapshot.tableSortColumn
	let asc = snapshot.tableSortAsc
	let sorted = smokeTableRecords.sorted { a, b in
		let less: Bool
		switch col {
		case .region: less = a.region.localizedCaseInsensitiveCompare(b.region) == .orderedAscending
		case .p95: less = a.ms < b.ms
		case .name: less = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
		}
		return asc ? less : !less
	}
	let rows = sorted.map { (rec: (id: SmokeRow, name: String, region: String, ms: Int, detail: String)) in
		[Text(rec.name), Text(rec.region), Text("\(rec.ms) ms")]
	}
	let details = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, Text($0.detail)) })

	// Typed handlers: the table self-wires each control as a routed component
	// under its stable id ({id}-sort-{col} / -select-all / -select-{rowId} /
	// -expand-{rowId}). `me` references the table root, so the handler can
	// re-render the table in place with zero id strings. The fullstack driver
	// drives these same controls over the WS by their test hooks.
	return WebUITable<SmokeRow>(
		headers: SmokeColumn.allCases.map(\.rawValue),
		rows: rows,
		alignments: [.leading, .leading, .trailing],
		id: SmokeRegion.interactiveTable.idToken,
		sortableColumns: [0, 1, 2],
		hiddenColumns: Set(snapshot.hiddenColumns.map(\.index)),
		sort: (col.index, asc ? .ascending : .descending),
		selectable: true,
		rowIds: sorted.map { $0.id },
		selectedRows: snapshot.tableSelected,
		expandedRows: snapshot.tableExpanded,
		rowDetails: details,
		hook: SmokeHook.interactiveTable
	)
	.onSort { me, column in
		var next = state.wrappedValue
		let picked = SmokeColumn.allCases[column]
		if next.tableSortColumn == picked { next.tableSortAsc.toggle() }
		else { next.tableSortColumn = picked; next.tableSortAsc = true }
		state.wrappedValue = next
		return .fragments([me.replace(with: interactiveTableHTML(state))])
	}
	.onSelectAll { me in
		var next = state.wrappedValue
		if next.tableSelected.count == smokeTableRecords.count { next.tableSelected = [] }
		else { next.tableSelected = Set(smokeTableRecords.map { $0.id }) }
		state.wrappedValue = next
		return .fragments([me.replace(with: interactiveTableHTML(state))])
	}
	.onSelect { me, rowID in
		var next = state.wrappedValue
		if next.tableSelected.contains(rowID) { next.tableSelected.remove(rowID) }
		else { next.tableSelected.insert(rowID) }
		state.wrappedValue = next
		return .fragments([me.replace(with: interactiveTableHTML(state))])
	}
	.onToggleExpand { me, rowID in
		var next = state.wrappedValue
		if next.tableExpanded.contains(rowID) { next.tableExpanded.remove(rowID) }
		else { next.tableExpanded.insert(rowID) }
		state.wrappedValue = next
		return .fragments([me.replace(with: interactiveTableHTML(state))])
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
		[.id(SmokeRegion.counterValue), .role(.status), .testHook(SmokeHook.counterValue)]
	) {
		Span { Text("\(n)") }
	}
	.styled(SmokeStyle.counterValue)
}

func counterValueHTML(_ n: Int) -> String {
	counterValueView(n).markup.html
}

func progressValueView(_ value: Double) -> some View {
	Div(id: SmokeRegion.progressValue) {
		ProgressView(value: value, tone: .primary, showLabel: true, size: .md)
	}
	.testHook(SmokeHook.progressValue)
}

func progressValueHTML(_ value: Double) -> String {
	progressValueView(value).markup.html
}

func echoOutView(_ text: String) -> some View {
	Element(
		.div,
		[.id(SmokeRegion.echoOut), .role(.status), .testHook(SmokeHook.echoOut)]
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

func smokeChartHTML() -> String {
	Chart(smokeChartData) { d in
		.bar(x: .value("Month", d.month), y: .value("Sales", d.sales), stacking: .unstacked)
			.foregroundStyle(by: d.product)
	}
		.chartID("smoke-chart")
		.chartTitle("Quarterly sales by product")
		.chartAccessibilityLabel("Bar chart of quarterly sales by product")
		.chartYScale(.linear(domain: 0...28))
		// the gate addresses the bars by hook, not by id: every mark ships
		// `data-testid` beside a minted `i-…` id. the chart is island-by-default:
		// the region re-lays at the measured width and a bar click toggles the
		// selection client-locally with no websocket frame.
		.chartMarkHook(SmokeHook.smokeChartMark)
		.markup.html
}

/// the standalone inline-svg control: one `<svg>` element whose click routes
/// over the websocket to `smokeSVGTaps`, proving SVG event routing stays wired
/// independently of the chart island's client-local selection.
func smokeSVGControlHTML(_ state: Binding<SmokeState>) -> String {
	let svg = "<svg data-testid=\"\(SmokeHook.smokeSVGControl.testID)\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" role=\"img\" aria-label=\"SVG control\"><rect x=\"2\" y=\"2\" width=\"20\" height=\"20\" rx=\"4\"/></svg>"
	return Raw(.trusted(svg))
		.control(id: SmokeRegion.smokeSVGControl.idToken) { _ in
			state.smokeSVGTaps.wrappedValue += 1
			return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.smokeSVGOut) {
				Div(id: SmokeRegion.smokeSVGOut.idToken) {
					Text("\(state.smokeSVGTaps.wrappedValue)")
				}
				.testHook(SmokeHook.smokeSVGOut)
			})])
		}
		.markup.html
}

// MARK: - The glove showcase's live surfaces
//
// the four Wave 1 doors on one compact card: the shell's sidebar slot, a wired
// calendar header nav, a tappable stat card and a drop zone carrying its own
// request headers. each handler answers with the region it owns, rendered by
// the same helper the page body renders, so the loaded bytes and the patched
// bytes cannot drift.

/// the month labels the glove calendar walks through.
let smokeGloveMonths = [
	"January", "February", "March", "April", "May", "June",
	"July", "August", "September", "October", "November", "December",
]

/// the calendar's label and day grid at `offset` months from december 2026 —
/// the month its `today` button answers with.
func smokeGloveMonth(_ offset: Int) -> (label: String, days: [WebUICalendar.Day]) {
	let december2026 = 2026 * 12 + 11
	let total = december2026 + offset
	let year = total >= 0 ? total / 12 : (total - 11) / 12
	let month = total - year * 12
	let days = (1...28).map { day in
		WebUICalendar.Day(day, today: offset == 0 && day == 27)
	}
	return ("\(smokeGloveMonths[month]) \(year)", days)
}

/// the glove calendar's markup: a `WebUICalendar(onNavigate:)` whose header nav
/// is live — previous, next and today each route back here, move the month and
/// re-render the region the page anchors.
func gloveCalendarHTML(_ state: Binding<SmokeState>) -> String {
	let month = smokeGloveMonth(state.gloveMonthOffset.wrappedValue)
	return WebUICalendar(
		month: month.label,
		days: month.days,
		onNavigate: { nav in
			var offset = state.gloveMonthOffset.wrappedValue
			switch nav {
			case .previous: offset -= 1
			case .next: offset += 1
			case .today: offset = 0
			}
			state.gloveMonthOffset.wrappedValue = offset
			return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.gloveCalendar) {
				Div(id: SmokeRegion.gloveCalendar.idToken) {
					Raw(.trusted(gloveCalendarHTML(state)))
				}
				.testHook(SmokeHook.gloveCalendar)
			})])
		},
		onSelectDay: { _, _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.gloveCalendar) {
				Div(id: SmokeRegion.gloveCalendar.idToken) {
					Raw(.trusted(gloveCalendarHTML(state)))
				}
				.testHook(SmokeHook.gloveCalendar)
			})])
		}
	).markup.html
}

/// the glove stat card's markup: a `WebUIStatCard(onTap:)` that counts its own
/// taps — the click routes under `gloveStatTap` and re-renders the region.
func gloveStatCardHTML(_ state: Binding<SmokeState>) -> String {
	let taps = state.gloveTaps.wrappedValue
	return WebUIStatCard(
		"Glove taps",
		value: "\(taps)",
		delta: "+1 per tap",
		trend: "up",
		id: SmokeRegion.gloveStatTap.idToken,
		onTap: { _ in
			state.gloveTaps.wrappedValue = taps + 1
			return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.gloveStatCard) {
				Div(id: SmokeRegion.gloveStatCard.idToken) {
					Raw(.trusted(gloveStatCardHTML(state)))
				}
				.testHook(SmokeHook.gloveStatCard)
			})])
		},
		ariaLabel: "Glove taps: \(taps)"
	).markup.html
}

/// the glove drop zone's markup: a `WebUIDropZone(headers:)` whose custom header
/// bag rides `data-upload-headers`, wired under `gloveUpload` for the engine's
/// `upload-complete` event.
func gloveDropZoneHTML() -> String {
	WebUIDropZone(
		"Drop a file here",
		hint: "The custom headers ride the upload request.",
		destination: .attachments,
		route: "/upload",
		id: SmokeRegion.gloveUpload.idToken,
		headers: ["X-WebUI-Showcase": "glove", "X-WebUI-Tier": "smoke"],
		onComplete: { _ in .refresh }
	).markup.html
}

// MARK: - The page's own style catalog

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
///
/// conformance and catalog both come from `@StyleScope`: the macro emits
/// `allStyles` as this enum's members in declaration order — the order the old
/// page-scoped block listed them — plus the ``StyleScope/writeStyles(into:)``
/// byte door. every member is a closed `Style([...])` literal — `pageNarrow`'s
/// `@media` branch and `gloveControl`'s `:hover`/`:focus-visible`/`@media`
/// branches included — so the macro folds the whole sheet at compile time and
/// the scope emits no fallback note; the folded bytes are the ones the runtime
/// ``StyleCompiler`` writes, so the served sheet does not move.
@StyleScope
enum SmokeStyle {
	/// the page frame: one centred column, bounded and spaced by tokens.
	static let page = Style([
		.maxWidth(.rem(56)),
		.raw(.margin, "0 auto"),
		.raw(.padding, "var(--space-8) var(--space-6) var(--space-10)")
	])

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
		branches: [.scoped(.media("(max-width: 720px)"), declarations: [.raw(.padding, "var(--space-6) var(--space-4) var(--space-8)")])]
	)

	/// the banner above the cards.
	static let header = Style([
		.margin(.bottom, 6)
	])

	/// the banner's title.
	static let headerTitle = Style([
		.fontSize(.xxl),
		.raw(.fontWeight, "700"),
		.raw(.custom("letter-spacing"), "-0.02em"),
		.raw(.custom("line-height"), "1.15")
	])

	/// the banner's caption.
	static let subtitle = Style([
		.margin(.top, 2),
		.color(.textMuted),
		.fontSize(.sm)
	])

	/// the content column: one grid of cards.
	static let content = Style([
		.display(.grid),
		.raw(.gap, "var(--space-5)")
	])

	/// one card's own padding, on the card element the grid spaces.
	static let card = Style([
		.padding(5)
	])

	/// a card's title.
	///
	/// declared and addressed by no element, deliberately: the selector it
	/// replaced (`.smoke__content > .card > h3`) stopped matching when the card
	/// grew its `card__body` wrapper, so these headings have always rendered with
	/// the sheet's own `h3` rule. keeping the declarations preserves what the
	/// block shipped; naming a token would style the page for the first time.
	static let cardHeading = Style([
		.fontSize(.sm),
		.raw(.fontWeight, "600"),
		.color(.textMuted),
		.raw(.custom("text-transform"), "uppercase"),
		.raw(.custom("letter-spacing"), "0.04em"),
		.margin(.bottom, 4)
	])

	/// a row of controls.
	static let actions = Style([
		.display(.flex),
		.raw(.gap, "var(--space-2)"),
		.margin(.top, 4)
	])

	/// the live count: digits that do not shimmy as they change.
	static let counterValue = Style([
		.fontSize(.xxxl),
		.raw(.fontWeight, "700"),
		.raw(.custom("font-variant-numeric"), "tabular-nums"),
		.raw(.custom("line-height"), "1.1"),
		.margin(.bottom, 1)
	])

	/// the echoed input line.
	static let echoOut = Style([
		.margin(.top, 3),
		.fontSize(.sm),
		.color(.textMuted),
		.minHeight(.em(1.4))
	])

	/// the echoed text itself.
	static let echoText = Style([
		.color(.text),
		.fontFamily(.mono)
	])

	/// the interactive table's scroll wrap: the sheet's own class plus the one
	/// offset the page adds.
	static let tableWrap = Style([
		.margin(.top, 2)
	])

	/// the routed chart's region.
	static let chart = Style([
		.margin(.top, 1)
	])

	/// a card's caption line.
	static let hint = Style([
		.margin(.top, 3),
		.fontSize(.xs),
		.color(.textFaint)
	])

	/// the glove showcase's control: the hover lift, the focus-visible ring and
	/// the phone-width delta the macro folds from its branches at compile time.
	///
	/// a `.styled(…)` chain ending in `.control(id:)` settles on the arena node
	/// itself, so the rule is harvested and no raw-render site is opened.
	static let gloveControl = Style(
		[
			.display(.inlineFlex),
			.raw(.custom("cursor"), "pointer"),
			.raw(.custom("user-select"), "none")
		],
		branches: [
			.scoped(.state(.hover), declarations: [.raw(.custom("text-decoration"), "underline")]),
			.scoped(.state(.focusVisible), declarations: [.raw(.custom("outline"), "2px solid var(--color-primary)")]),
			.scoped(.media("(max-width: 720px)"), declarations: [.raw(.custom("font-size"), "0.9em")])
		]
	)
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
			//
			// the hand-rolled raw `validate` region above mounts the artifact
			// over an EMPTY fallback, so the failing-rules state class the
			// artifact renders at mount (`.island--error`) never enters the
			// first-paint census; declare it explicitly so the pruned shard
			// carries the state rule the mounted chip flips to (the typed
			// `SmokeValidateIsland` fallback declares the ok state and the two
			// shared span classes).
			stylesheetURL: DesignSystemAssets.stylesheetURL(
				declaring: sheetClasses(in: body).union([SheetClass.islandError.cssClass])
			)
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
				(ComponentID(seed: "redirect-test"), { @Sendable _ in .redirect(to: "/", replace: true) }),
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
						Button("−", id: SmokeRegion.btnDec, type: .button)
							.buttonStyle(.secondary)
							.controlSize(.md)
							.testHook(SmokeHook.btnDec)
							.on(.click, id: SmokeRegion.btnDec.idToken) { _ in
								let next = state.count.wrappedValue - 1
								state.count.wrappedValue = next
								return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.counterValue) { Raw(.trusted(counterValueHTML(next))) })])
							}
						Button("+", id: SmokeRegion.btnInc, type: .button)
							.buttonStyle(.primary)
							.controlSize(.md)
							.testHook(SmokeHook.btnInc)
							.on(.click, id: SmokeRegion.btnInc.idToken) { _ in
								let next = state.count.wrappedValue + 1
								state.count.wrappedValue = next
								return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.counterValue) { Raw(.trusted(counterValueHTML(next))) })])
							}
						Button("Reset", id: SmokeRegion.btnReset, type: .button)
							.buttonStyle(.ghost)
							.controlSize(.sm)
							.testHook(SmokeHook.btnReset)
							.onOptimisticClick(
								predict: { [FragmentUpdate(FragmentPatch.replace(SmokeRegion.counterValue) { Raw(.trusted(counterValueHTML(0))) })] },
								perform: { _ in
									state.count.wrappedValue = 0
									return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.counterValue) { Raw(.trusted(counterValueHTML(0))) })])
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
						Button("−10%", id: SmokeRegion.btnPdec, type: .button)
							.buttonStyle(.secondary)
							.controlSize(.sm)
							.testHook(SmokeHook.btnPdec)
							.on(.click, id: SmokeRegion.btnPdec.idToken) { _ in
								let next = max(0, state.progress.wrappedValue - 0.1)
								state.progress.wrappedValue = next
								return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.progressValue) { Raw(.trusted(progressValueHTML(next))) })])
							}
						Button("+10%", id: SmokeRegion.btnPinc, type: .button)
							.buttonStyle(.primary)
							.controlSize(.sm)
							.testHook(SmokeHook.btnPinc)
							.on(.click, id: SmokeRegion.btnPinc.idToken) { _ in
								let next = min(1, state.progress.wrappedValue + 0.1)
								state.progress.wrappedValue = next
								return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.progressValue) { Raw(.trusted(progressValueHTML(next))) })])
							}
					}
					.styled(SmokeStyle.actions)
				}
					.styled(SmokeStyle.card)
				// Echo card
				WebUICard(elevation: .flat) {
					Heading("Echo (input → server → DOM)", level: .h3)
					// the labelled row is the control: the hook and the routing
					// pair settle on the row's own element, the same element the
					// retired input put them on, and the label's `for=` names the
					// field's token so the two cannot disagree.
					LabeledContent(label: "Input", controlID: SmokeRegion.echoInput.idToken, helper: "Round-trips over the WebSocket.") {
						TextField("Type something…", id: SmokeRegion.echoInput, type: .text)
					}
					.testHook(SmokeHook.echoInput)
					.on(.input, id: SmokeRegion.echoInput.idToken) { event in
						let next = event.value ?? ""
						state.echo.wrappedValue = next
						return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.echoOut) { Raw(.trusted(echoOutHTML(next))) })])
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
					Div(id: SmokeRegion.interactiveTableAnchor) {
						Raw(.trusted(interactiveTableHTML(state)))
					}
					.sheetClass(SheetClass.tableWrap)
					.styled(SmokeStyle.tableWrap)
					.testHook(SmokeHook.interactiveTableAnchor)
				}
					.styled(SmokeStyle.card)
				// Chart card — a plain `Chart(...)`, island-by-default: the
				// region re-lays at the measured width and a bar click toggles
				// the selection client-locally (no websocket frame). beside it
				// sits the standalone inline-svg control whose click routes
				// over the websocket, so SVG event routing stays gated.
				WebUICard(elevation: .elevated) {
					Heading("Chart (bars · selection)", level: .h3)
					Div(id: SmokeRegion.chartAnchor) {
						Raw(.trusted(smokeChartHTML()))
					}
					.styled(SmokeStyle.chart)
					.testHook(SmokeHook.smokeChartAnchor)
					Div {
						Raw(.trusted(smokeSVGControlHTML(state)))
					}
					Div(id: SmokeRegion.smokeSVGOut) {
						Text("\(state.smokeSVGTaps.wrappedValue)")
					}
					.testHook(SmokeHook.smokeSVGOut)
					Div {
						Text("Click a bar to toggle its selection locally; click the svg control to route a click to the server.")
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
					], id: SmokeRegion.smokeMenubar.idToken).testHook(SmokeHook.smokeMenubar)
					WebUICarousel(id: SmokeRegion.smokeCarousel.idToken, label: "Smoke slides", slides: [
						VStack(alignment: .leading, spacing: 2) {
							Heading("Scroll-snap", level: .h3)
							Paragraph("Focus the track and press the arrow keys — it scrolls natively, with no script.")
						}
						.padding(4).viewNode,
						VStack(alignment: .leading, spacing: 2) {
							Heading("Dots are anchors", level: .h3)
							Paragraph("They jump to a slide; tracking the current one would need script, so it is not claimed.")
						}
						.padding(4).viewNode,
						])
						.testHook(SmokeHook.smokeCarousel)
				}
					.styled(SmokeStyle.card)
				WebUICard(elevation: .elevated) {
					Heading("Island validation (same Swift in wasm)", level: .h3)
					Div {
						Text("Type a value: ")
						VoidElement(
						.input,
						[
							.id(SmokeRegion.islandInput),
							.data(name: "island-input", value: SmokeRegion.islandValidate.idToken),
							.sheetClass(SheetClass.input),
							.type("text"),
							.value("a"),
						]
					)
					}
					.sheetClass(SmokeClass.islandRow)
					Element(.div, [
						.id(SmokeRegion.islandValidate),
						.data(name: "webui-island", value: "validate"),
						.data(name: "webui-args", value: "{\"value\":\"a\",\"rules\":[{\"rule\":\"required\"},{\"rule\":\"minLength\",\"arg\":4}]}"),
					]) { EmptyView() }
					Element(.div, [
						.id(SmokeRegion.islandNever),
						.data(name: "webui-island", value: "never-built"),
						.data(name: "webui-args", value: "{}"),
					]) { EmptyView() }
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
				Div(id: SmokeRegion.islandTyped) {
					IslandView(SmokeValidateIsland.self, input: "a")
				}
				.testHook(SmokeHook.islandTyped)
				// `typed-greet` has no artifact: the engine attempts the lazy
				// fetch once, fails, and the region keeps its server-rendered
				// fallback — the same swift a wasm build would have shipped.
				Div(id: SmokeRegion.islandGreet) {
					IslandView(SmokeGreetIsland.self, input: "world")
				}
				.testHook(SmokeHook.islandGreet)
				// the resizable region: `data-webui-island-resize` makes the
				// engine re-render it at the measured container width on
				// mount and on every resize. the wrapper carries the id the
				// patch-harness control below replaces. the mounted type is
				// the fixture the `width-probe` artifact is built from.
				Div(id: SmokeRegion.islandWidth) {
					IslandView(WidthProbeIsland.self, input: "width probe")
				}
				.testHook(SmokeHook.islandWidth)
				// the typed region: the args attribute carries a base64
				// frame instead of json, which the engine passes through
				// untouched — the resize loop re-invokes it exactly like any
				// other resizable region. `data-chart-width` is the browser
				// gate's witness that the marker followed the measurement,
				// and the mark clicks are client-local (`interactive: true`):
				// no websocket frame, no server handler.
				Div(id: SmokeRegion.islandChart) {
					IslandView(
						ChartIsland.self,
						input: .bars(title: "quarterly", values: [3, 7, 2, 9, 5], interactive: true)
					)
				}
				.testHook(SmokeHook.islandChart)
				// the interactive region (W7): its control carries
				// `data-island-action` and nothing else, so a click reduces
				// the count inside the artifact and patches the region with
				// no websocket frame. the browser gate asserts exactly that.
				Div(id: SmokeRegion.islandCounter) {
					IslandView(CounterIsland.self, input: "0")
				}
				.testHook(SmokeHook.islandCounter)
					Div {
						Button("Re-render island", id: SmokeRegion.btnIslandRerender, type: .button)
							.buttonStyle(.secondary)
							.controlSize(.sm)
							.testHook(SmokeHook.btnIslandRerender)
							.on(.click, id: SmokeRegion.btnIslandRerender.idToken) { _ in
								let region = IslandView(WidthProbeIsland.self, input: "width probe").markup.html
								// the engine's `replace` swaps the *element*, so the
								// content re-renders the wrapper (with the hook the
								// gate reads) around the fresh region markup.
								return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.islandWidth) {
									Div(id: SmokeRegion.islandWidth.idToken) {
										Raw(.trusted(region))
									}
									.testHook(SmokeHook.islandWidth)
								})])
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
					.on(.submit) { _ in .fragments([]) }
				}
					.styled(SmokeStyle.card)
				// Glove showcase card — the Wave 1 public doors on one compact
				// surface: the shell's sidebar slot, a live calendar header nav,
				// a tappable stat card, a styled `.control` reset and a
				// header-bearing drop zone. each handler answers with the region
				// it owns, so every one of them is wired on the served page.
				WebUICard(elevation: .elevated) {
					Heading("Glove showcase (shell · calendar · stat card · drop zone)", level: .h3)
					WebUIAppShell(
						"Glove showcase",
						sidebar: {
							VStack(alignment: .leading, spacing: 2) {
								Heading("Sidebar", level: .h3)
								Text("The shell's sidebar slot.")
							}
						},
						content: {
							VStack(alignment: .leading, spacing: 3) {
								Div {
									Text("Prev / next / today move the month — the server owns it.")
								}
								.styled(SmokeStyle.hint)
								Div(id: SmokeRegion.gloveCalendar) {
									Raw(.trusted(gloveCalendarHTML(state)))
								}
								.testHook(SmokeHook.gloveCalendar)
								Div(id: SmokeRegion.gloveStatCard) {
									Raw(.trusted(gloveStatCardHTML(state)))
								}
								.testHook(SmokeHook.gloveStatCard)
								Div {
									Text("Reset tap count")
								}
								.styled(SmokeStyle.gloveControl)
								.control(id: SmokeRegion.gloveReset.idToken) { _ in
									state.gloveTaps.wrappedValue = 0
									return .fragments([FragmentUpdate(FragmentPatch.replace(SmokeRegion.gloveStatCard) {
										Div(id: SmokeRegion.gloveStatCard.idToken) {
											Raw(.trusted(gloveStatCardHTML(state)))
										}
										.testHook(SmokeHook.gloveStatCard)
									})])
								}
								.testHook(SmokeHook.gloveReset)
								Div(id: SmokeRegion.gloveDropZone) {
									Raw(.trusted(gloveDropZoneHTML()))
								}
								.testHook(SmokeHook.gloveDropZone)
							}
						}
					)
				}
					.styled(SmokeStyle.card)
			}
		}
		.styled(SmokeStyle.page)
		.styled(SmokeStyle.pageNarrow)
		.styleScope(SmokeStyle.self)
	}
}
