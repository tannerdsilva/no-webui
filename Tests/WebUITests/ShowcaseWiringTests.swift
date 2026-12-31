import Testing
import WebUI
import WebUIDesignSystem
import WebUIBlocks

// the showcase artifact's byte count, pinned in one place. this is the single
// constant for the whole repo's showcase byte gate — it must never be
// duplicated in another file. `Documentation/STABILITY.md` documents when it
// may move: a legitimate change to the served page's byte count, justified in
// the commit that updates it here. the gate asserts the byte COUNT, never a
// hash of the raw bytes: `JSONValue.serialize()` emits object keys by direct
// dictionary iteration and swift dictionary order is per-process randomized,
// so the raw bytes are not stable run-to-run — only their count is.
//
// 169,558 -> 169,659 (2.7.0, slice S4): +101 bytes, all of it behavior
// attributes on components the showcase already demos — five ` data-dismiss`
// on the toast roots (65), ` data-scroll-to` on the back-to-top button (15),
// and ` data-follow="bottom"` on the live chat scroller (21). no element,
// class, or text changed; `Tests/WebUITests/Fixtures/showcase.normalized.html`
// records the same three insertions.
//
// 169,659 -> 176,591 (chart C5): +6,932 bytes, the 12 showcase charts moving
// onto the `WebUIChartSpec` emitter. every chart now carries: a `<thead>` on its
// screen-reader table (5 cells x 12), a `<title>` plus a `.chart__tip` group per
// data mark (tooltips are on by default again, so each bar/point/sector/radial
// ring ships its hover text), a legend swatch per series, and fully resolved
// path coordinates (two decimals) instead of the legacy renderer's rounded
// integer shortcuts. no non-chart element changed; the mobile audit (77/77) and
// the recorded render snapshot move with this pin.
// 176,533 -> 176,443 (11.0, slice U25): −90 bytes, all of it the identity
// sweep. every label↔input pair the forms and event demos render is a
// `LabeledField` now (the label's `for=` and the control's `id=` are one
// minted `ElementID`, shorter than the readable `demo-*` pair it replaced),
// and the live demos' patch regions are `@IDScope` targets instead of spelled
// ids. no element, class, or visible text changed.
// 176,443 -> 175,069 (12.0, slice R07): −1,374 bytes, the showcase folding all
// 168 deprecated call sites onto the base core API. the whole catalogue section
// moved from the design system's twins to `Button`/`ProgressView`/`Dialog`/
// `Divider`/`Menu`/`TabView`/`NavigationStack`/`List`/`ControlGroup`, and the
// modifiers section from string style doors to typed ones (`.padding(_:
// Space)`, `.font(_: TextStyle)`, `.background(_: ColorToken)`), so its
// inline `style="padding:16px"` attributes became one harvested `w-…` class
// plus a rule in `@layer host`. the retired `button--md` step is the sheet's
// restated default (`min-height` is already on `.button`), so dropping it is
// visually inert; the chip row is four routed `Toggle`s now, which is the one
// place the page gained controls (see `renderTimeControls`).
// 175,103 -> 172,029 (13.0, slice B14): −3,074 bytes, the stacks' gaps moving
// from an inline `style="gap:<n>px;"` to a typed `Style` rule. every
// `VStack`/`HStack` on the page names one `w-…` token instead of a 13-byte
// inline declaration, and the rule it names is harvested once per distinct gap
// into `@layer host`; the alignment class is a compile-time literal now. no
// element, text, or control changed.
// 172,029 -> 173,126 (major hardening W1-I04): +1,097 bytes, every
// `data-component-id` on the page now spells the minted `i-<8 base36>` form
// (a seeded identity's spelling is 10 bytes; the readable ids it replaced were
// shorter). no element, text, or control changed — the ids only.
// 173,126 -> 172,697 (major hardening W3-I08, C1 §4.2): −429 bytes, the table
// collapsing from ten per-control wiring pairs to one root binding on
// `<table>` (seeded `demo-interactive`) whose row controls keep only their
// derived `id=` attributes, plus the pagination `<nav>` root gaining
// `id="demo-pagination"` while its per-control pairs stay. no visible text
// changed — the routing attributes only.
// 172,697 -> 172,037 (major hardening S-B09): −660 bytes, the stack default
// flipping from `align-flex-start` to `align-stretch` (every default `VStack`
// on the page: 220 × 3 shorter bytes). `VStack(alignment: .leading)` is the
// explicit opt-in and is unchanged; no element, text, or control changed.
// 172,037 -> 172,537 (major hardening S-B10): +500 bytes, `LabeledField`
// defaulting to the `div class="field"` wrapper around its label/control pair
// (20 fields × 25 bytes = `<div class="field">` + `</div>`). the label class
// stays on the `<label>` and the `for=`/`id=` pair is unchanged.
// 172,537 -> 172,783 (major hardening S-B13): +246 bytes — the interactive
// demo table's three sort header spans gaining `role="button" tabindex="0"
// data-key-activate` (+45 each), its select-all and three row checkbox spans
// gaining `data-key-activate` (+18 each), the two titled `WebUICard`s in the
// anatomy demo switching `<div>` to `<section>` (+8 each), and the showcase
// `WebUIPanel` gaining `aria-label="Workspace"` (+23). no visible text
// changed — semantics only.
// 172,783 -> 172,827 (major hardening G-B04 veto fix): +44 bytes, every
// titled `WebUICard` `<section>` gaining `aria-label` from its title (the same
// named-landmark contract as `WebUIPanel`). no visible text changed —
// semantics only.
//
// 172,827 → 172,736 (WA-11b): the toast, banner and attachment roots dropped
// the retired `data-dismiss` marker (the toast's close control keeps its own).
//
// 172,736 → 187,888 (16.0, W2-2 chart-island-default): +15,152 bytes, `Chart`
// becoming island-by-default. each of the 12 showcase charts now mounts the
// resizable chart island — a `<div data-webui-island="chart"
// data-webui-island-resize="true" data-webui-args='{"frame":"V1VJ…"}'>` region
// around the fallback figure, an `<div class="island-chart"
// data-chart-width="…">` width marker, and one `data-island-action="chart-select~…"`
// per data mark (client-local selection). no non-chart element changed and
// every figure's own bytes are unchanged.
private let showcaseBytePin = 187888

// pins the showcase's live interactive surface. if a wiring migration (like
// the WebUIButton onTap flip, or a component dropping its typed handler)
// leaves a demo presentational again, this fails. the showcase previously had
// no such pin — the smoke page is a different surface with its own count.
@Suite(.serialized)
struct ShowcaseWiringTests {
	@Test func showcaseInteractiveControlsAreWired() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			ShowcasePage(state: ShowcaseState()).markup.html
		}

		// stable control ids: typed self-wired controls (WebUIButton onTap,
		// WebUITabs onSelect, typed handlers, tree, modal) emit their
		// caller-chosen id seed in data-component-id. the table is ONE root
		// binding now (C1 §4.2): `<table>` carries `data-component-id` seeded
		// from `demo-interactive` + `data-event="click"`, and its row controls
		// (`sort-0`, `select-all`, `select-web`, …) keep only their derived `id`
		// attributes. pagination keeps per-control wiring pairs for prev/next/
		// pages/rows, while its root `<nav>` gains `id="demo-pagination"`.
		let expectedIds: [String] = [
			"btn-decrement", "btn-increment",
			"content-tabs-tab-info", "content-tabs-tab-stats", "content-tabs-tab-log",
			"demo-interactive",
			"demo-pagination-prev", "demo-pagination-next",
			"demo-pagination-page-1", "demo-pagination-page-2", "demo-pagination-page-4",
			"demo-pagination-page-5", "demo-pagination-page-6", "demo-pagination-page-11",
			"demo-pagination-page-12", "demo-pagination-rows",
			"demo-tree", "modal-close",
			"column-menu",
		]
		for id in expectedIds {
			#expect(html.contains("data-component-id=\"\(ComponentID(seed: id).value)\""), "missing wiring for \(id)")
		}

		// the table's row controls are routing targets, not component roots: each
		// carries its derived readable `id=` and routes through the table root's
		// single handler via `targetId`.
		let tableTargets: [String] = [
			"demo-interactive-sort-0", "demo-interactive-sort-1", "demo-interactive-sort-2",
			"demo-interactive-select-all",
			"demo-interactive-select-web", "demo-interactive-select-api", "demo-interactive-select-search",
			"demo-interactive-expand-web", "demo-interactive-expand-api", "demo-interactive-expand-search",
		]
		for target in tableTargets {
			#expect(html.contains("id=\"\(target)\""), "missing table row target \(target)")
		}

		// the pagination nav root carries the caller id (C8 §3.2).
		#expect(html.contains("id=\"demo-pagination\""))

		// modifier-wired demos mint their component ids at render (cN) — pin
		// the DOM anchor + the emitted event declaration instead.
		#expect(html.contains("id=\"btn-reset\""))
		#expect(html.contains("id=\"echo-form\""))
		#expect(html.contains("data-event=\"submit\""))
		#expect(html.contains("id=\"preview-input\""))
		#expect(html.contains("data-event=\"input\""))

		// exact pins: every wired control emits one data-component-id and
		// registers one handler at page build. dump the counts on drift.
		//
		// render-time controls are the ones minted as `cN` rather than carrying a
		// caller id: btn-reset, echo-form, preview-input, toast-dismiss,
		// modal-dismiss, banner-dismiss (p1 sweep), chat-form and the
		// attachment remove (p2), the card/item/scroll-top demo buttons (p3),
		// theme toggle, engine status, the two alert dismiss buttons, and the
		// four filter chips (R07: `ControlGroup { Toggle(…).toggleStyle(.button) }`
		// wires every chip under a minted id, where the retired group was static).
		let renderTimeControls = 14
		let emitted = html.components(separatedBy: "data-component-id=").count - 1
		#expect(emitted == expectedIds.count + renderTimeControls,
			"data-component-id count drifted: \(emitted)")
		#expect(router.handlerCount == expectedIds.count + renderTimeControls,
			"handler count drifted: \(router.handlerCount)")
	}

	// the showcase byte pin: the exact artifact `swift run WebUIShowcase
	// --generate` produces, rendered in-process through the same path
	// (`RenderContext.$current` snapshot + `WebUIDocument(title:body:
	// includeRuntime:false)`), asserted to be `showcaseBytePin` bytes.
	// drift here is a regression or a deliberate change — the latter is a
	// justified update to the single constant above, not a silent pass.
	@Test func showcaseArtifactByteCountIsPinned() {
		let snapshot = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			ShowcasePage(state: ShowcaseState()).markup.html
		}
		let doc = WebUIDocument(title: "WebUI Showcase", body: { Raw(.trusted(snapshot)) }, includeRuntime: false)
		let html = doc.markup.html
		#expect(html.utf8.count == showcaseBytePin,
			"showcase artifact drifted: \(html.utf8.count) bytes, pinned \(showcaseBytePin). a legitimate move is one justified commit updating this single constant.")
	}
}
