import Foundation
import PackagePlugin
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension WebUIBudgetPlugin {
	/// a capability island is a per-capability artifact; the ceiling is per file, and a
	/// missing artifact for an Island/Bundle target is a breach (WA-HR3 M2 — the host
	/// build may degrade an absent island to an empty table, but the budget gate must not
	/// report PASS over a build that produced none).
	///
	/// the flat 400,000 per-file ceiling this replaces could not express "the floor
	/// got leaner, the capability got bigger": it judged the chart engine and the
	/// width probe by the same number. the model is now floor + allowance — an
	/// artifact's ceiling is `islandFloorCeiling` + Σ allowances of the capability
	/// modules its closure declares (`islandModuleAllowances`), deduped for a bundle's
	/// member set. a closure module with no allowance entry and no `islandCeilings`
	/// override is a breach naming the module (fail-closed). the pure arithmetic and
	/// the canonical tables live in `Sources/WebUIBuild/IslandBudgetModel.swift`; this
	/// plugin is a separate executable and cannot import the library, so it carries
	/// the same numbers, pinned entry-for-entry by
	/// `Tests/WebUIBuildTests/IslandBudgetPluginPinsTests.swift`.
	///
	/// bundle artifacts are read from the manifest's `bundles[]` and reported in their
	/// own section: a present-but-unreadable manifest or an entry without
	/// product/artifact/bytes is a breach (fail-closed). the expected set is one artifact
	/// per Island/Bundle target in the package manifest, so an absent manifest, an
	/// absent artifact or a manifest entry that is not on disk is a breach (WA-HR3 M2);
	/// a bundle's closure drops
	/// every product module (bundle glue is not a capability module) and sums its
	/// member capability modules deduped; the bundle row adds
	/// `· bundle <name> · members: <…> · single-bundle ≤ <ceiling>`.
	///
	/// the **single-bundle ceiling** (wave-c ratified, 1,346,331 B) caps every Bundle
	/// artifact beside its per-artifact pin (`min(per-artifact, single-bundle)`), and
	/// its own row prints on every run with the pinned slot-09 `SpecAppBundle` reproof
	/// (818,277 B / 300,257 gz, 1 fetch, 4 members — a run-dir measurement pinned as a
	/// constant, not a repo artifact). a consumer bundle whose closure links a module
	/// the allowance table does not name computes UNPINNED unless the package declares
	/// it in `webui-islands.json` `allowances` (schema 1, additive; a built-in pin wins).
	///
	/// measured 2026-12-23 at the WA-HR2-fix rebuild (eight shipped stripped
	/// islands, schema-2 manifest with bundles: []): canva 513,923 · chart
	/// 649,305 · counter 354,565 · editor 650,610 · signature 393,790 ·
	/// validate 353,145 · width-probe 310,652 · workspaces 614,740 ·
	/// total 3,840,730; smoke bundle 474,024.
	///
	/// re-pinned 2026-12-29 (B3A post-cleanup rebuild, after Wave 1–3A): canva
	/// 517,630 · chart 653,387 · counter 352,879 · editor 653,757 · signature
	/// 400,134 · validate 353,480 · width-probe 310,891 · workspaces 618,080 ·
	/// total 3,860,238; smoke bundle 475,485. the floor is the width probe:
	/// `headroomPin(310,891)` = 314,000.
	///
	/// re-pinned 2026-12-29 (B3A post-cleanup rebuild, after Wave 1–3A): canva
	/// 517,630 · chart 653,387 · counter 352,879 · editor 653,757 · signature
	/// 400,134 · validate 353,480 · width-probe 310,891 · workspaces 618,080 ·
	/// total 3,860,238; smoke bundle 475,485. the floor is the width probe:
	/// `headroomPin(310,891)` = 314,000.
	///
	/// re-pinned 2026-12-31 (16.0.0: W1-2 CSP additions +16 B per artifact): canva
	/// 517,683 · chart 663,773 · counter 352,895 · editor 653,794 · signature
	/// 400,150 · validate 353,496 · width-probe 310,907 · workspaces 618,135 ·
	/// total 3,875,829; smoke bundle 475,501. the floor is the width probe:
	/// `headroomPin(310,907)` = 314,100.
	///
	/// the floor is the smallest island — the width probe, whose closure is the
	/// shared leaf/runtime plus the fixtures module and its own executable module,
	/// all pinned at 0 allowance. the floor *is* the definition: re-measured
	/// 310,907 at the 16.0.0 rebuild (310,891 at the 2026-12-29 B3A re-pin),
	/// ceiling `headroomPin(310,907)` = 314,100 (314,000 at B3A), so the width
	/// probe's computed ceiling equals the floor.
	static let islandFloorMeasured = 310_907
	static let islandFloorCeiling = 314_100

	/// per-module allowances, re-pinned 2026-12-23 (WA-25, WA-HR3 L1) to
	/// `headroomPin` of each module's measured delta over the floor (310,907 B at
	/// the 2026-12-31 16.0.0 re-pin):
	/// the smallest hundred at or above max(delta + 100, ceil(1% of delta)). an
	/// artifact's computed ceiling is the floor ceiling plus the pins of the deduped
	/// closure modules (`islandBudget`).
	///
	///   module                        measured delta over the floor            pin
	///   WebUIChartSpec                chart 663,773 − 310,907 = 352,866     356,400
	///   WebUIWorkspaces               workspaces 618,135 − 310,907 = 307,228 310,400
	///   WebUICanvaWorkspace           canva 517,683 − 310,907 = 206,776     208,900
	///   WebUISignaturePad             signature 400,150 − 310,907 = 89,243  90,200
	///   WebUICounterIsland            counter 352,895 − 310,907 = 41,988    42,500
	///   WebUIValidateIsland           validate 353,496 − 310,907 = 42,589   43,100
	///   WebUIEditorIsland             editor 653,794 − workspaces 618,135 = 35,659  36,100
	///   the remaining closure modules carry a measured delta of 0 and stay in the
	///   table so it is fail-closed: an unlisted closure module breaches naming it.
	///   `WebUISmokeFeatures` (C6-B) is the smoke bundle's feature module: its bytes are
	///   not separable from the one bundle artifact, so the row is 0 and the 478,800
	///   override is what the gate judges the bundle by.
	static let islandModuleAllowances: [String: Int] = [
		// chart 663,773 − floor 310,907 = 352,866 -> headroomPin
		"WebUIChartSpec": 356_400,
		// workspaces 618,135 − floor 310,907 = 307,228 -> headroomPin
		"WebUIWorkspaces": 310_400,
		// canva 517,683 − floor 310,907 = 206,776 -> headroomPin
		"WebUICanvaWorkspace": 208_900,
		// signature 400,150 − floor 310,907 = 89,243 -> headroomPin
		"WebUISignaturePad": 90_200,
		// counter 352,895 − floor 310,907 = 41,988 -> headroomPin
		"WebUICounterIsland": 42_500,
		// validate 353,496 − floor 310,907 = 42,589 -> headroomPin
		"WebUIValidateIsland": 43_100,
		// editor 653,794 − workspaces 618,135 = 35,659 (editor links WebUIWorkspaces,
		// whose allowance carries the rest of the delta) -> headroomPin
		"WebUIEditorIsland": 36_100,
		// the fixtures module owns the width-probe body the floor is measured from
		// (measured delta 0); the counter/validate fixture bodies dead-strip per
		// product and their deltas ride the product executable modules above.
		"WebUIIslandFixtures": 0,
		// the smoke bundle's feature module (C6-B): not separable from the one
		// bundle artifact, so a 0 row keeps the closure fail-closed and the
		// 478,800 override stays the ceiling (computed 313,800 = floor + 0 + 0).
		"WebUISmokeFeatures": 0,
		// product modules whose own code is the floor itself or is inside the
		// capability-module measurement above: named so the table stays fail-closed.
		"WebUIWidthProbeIsland": 0,
		"WebUIChartIsland": 0,
		"WebUICanvaWorkspaceIsland": 0,
		"WebUISignatureIsland": 0,
		"WebUIWorkspacesIsland": 0,
	]

	/// per-artifact island ceilings — the overrides of the floor + allowance model,
	/// each naming the measurement that moved it. an entry here wins over the computed
	/// ceiling (`islandBudget`); re-pinned at C6-B from the HEAD d63cb23 measurements.
	///
	/// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): every override is `headroomPin` of
	/// the rebuilt measurement: chart 655,800 · counter 358,100 · canva 519,000 ·
	/// workspaces 620,900 · editor 657,100 · signature 397,700 · smoke bundle
	/// 478,800. validate 356,800 and width-probe 313,800 carry no override
	/// (computed only).
	///
	/// re-pinned 2026-12-29 (B3A post-cleanup rebuild): chart 660,000 · counter
	/// 356,500 · canva 522,900 · workspaces 624,300 · editor 660,300 · signature
	/// 404,200 · smoke bundle 480,300. validate 357,100 and width-probe 314,000
	/// carry no override (computed only).
	///
	/// re-pinned 2026-12-31 (16.0.0 all-islands rebuild): chart 670,500 · counter
	/// 356,500 · canva 522,900 · workspaces 624,400 · editor 660,400 · signature
	/// 404,200 · smoke bundle 480,300. validate 357,200 and width-probe 314,100
	/// carry no override (computed only).
	///
	/// re-pinned 2026-12-29 (B3A post-cleanup rebuild): chart 660,000 · counter
	/// 356,500 · canva 522,900 · workspaces 624,300 · editor 660,300 · signature
	/// 404,200 · smoke bundle 480,300. validate 357,100 and width-probe 314,000
	/// carry no override (computed only).
	///
	/// re-pinned 2026-12-31 (16.0.0 all-islands rebuild): chart 670,500 · counter
	/// 356,500 · canva 522,900 · workspaces 624,400 · editor 660,400 · signature
	/// 404,200 · smoke bundle 480,300. validate 357,200 and width-probe 314,100
	/// carry no override (computed only).
	///
	/// `WebUIChartIsland.wasm` — re-pinned 2026-12-05 (`C6`): the chart island now links the
	/// one unified engine (`WebUIChartSpec`: nine mark families, ticks/label formats, legend,
	/// screen-reader tables, the `WUI1` codec) instead of the 92-line toy renderer the 400,000
	/// pin was measured against. measured 675,862 stripped / 254,716 gz. the ceiling is not a
	/// design target — it is the runtime floor plus the engine: `WebUICounterIsland`, whose
	/// application code is a single counter, strips to 383,962 B, so the embedded runtime and
	/// island harness alone consume 96% of the old pin and no real chart engine could fit.
	/// set ~3.6% above the measured artifact, which still catches the build-mode regressions
	/// this gate exists for (one such regression once produced a 7,168,189 B island).
	static let islandCeilings: [String: Int] = [
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 649,305 -> headroomPin 655,800 (+6,495).
		// re-pinned 2026-12-29 (B3A): measured 653,387 -> headroomPin 660,000 (+6,613).
		// re-pinned 2026-12-31 (W1-1 v2 chart spec: axis-aware selection, dynamic y-gutter,
		// anonymous hits, markHook wire): measured 663,773 -> headroomPin 670,500 (+6,727).
		// the +10,370 B delta is new chart logic, not host-only code (lean-symbol audit
		// clean); reclamation lever: a literal fast path in IslandChartWiring's action
		// encoding and a precomputed per-axis selection label.
		"WebUIChartIsland.wasm": 670_500,
		// re-measured 2026-12-10 (10.0 compile-time surface): the workspace/component
		// css no longer rides page-side `rawStyles` strings — it is a `StyleScope`
		// catalog (`static var allStyles: [Style]`) compiled into the artifact, and the
		// class tokens are `Style`/`SheetClass` values instead of literals. that moves
		// bytes from the host page onto the island, which is the trade the typed
		// surface buys; no cheaper shape exists without a design change (the catalog
		// could ride a page-hosted sheet instead of the artifact — recorded as the
		// reclamation lever in the 10.0 ledger §8.19). ceilings move to the smallest
		// hundred strictly above the measurement, per this gate's own rule.
				// +341 B from the `.styled(Style)` harvest case in `RenderArena` (the attribute
		// door now records its style, so the rule ships); every island links the wire leaf,
		// so every artifact moved by the same amount.
				// re-measured 2026-12-10 (debt sweep A-D): `A` threads the harvest through rawRender
		// (a `RawRenderSite` payload in the wire leaf, +~400 B in every island), and `D` moved
		// CanvaStyle's seven Styles into `allStyles`, so the workspace's catalog now compiles
		// into its island (+40,662 B) instead of riding the probe page's `rawStyles`. the css
		// moved from the host onto the artifact; nothing was added. ceilings move to the
		// smallest hundred strictly above the measurement, per this gate's own rule.
		// 11.0 wave 0 (U01/U03) added `IDToken`, `ElementID`, `TestHook`,
		// `IslandHandle`, `SurfacePalette`, `StorageKey` and `DragGroup` to the wire leaf
		// (+50-130 B per artifact); wave 1 (U07, U09-U12) then closed the attribute/ARIA/
		// behaviour/patch doors onto those types, seeded island entries from `IslandHandle`,
		// and moved the canvas/workspace paint off hardcoded literals onto `SurfacePalette`
		// (+~6.4 KB per artifact, every island links the leaf and the client runtime).
		// ceilings move to the smallest hundred strictly above the measurement per this
		// gate's own rule; `U13`'s `#if !hasFeature(Embedded)` `StyleCompiler`/
		// `DocumentManifest` dead-strip is the reclamation lever, and the wave-2 barrier
		// re-measures.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 354,565 -> headroomPin 358,200 (+3,635).
		// re-pinned 2026-12-29 (B3A): measured 352,879 -> headroomPin 356,500 (+3,621).
		"WebUICounterIsland.wasm": 356_500,
		// `WebUICanvaWorkspaceIsland.wasm` — measured 2026-12-08 (N3a): the
		// ten-thousand-shape workspace moved onto the unified `InteractiveIsland`
		// door (HostEvent decode, HostSink render, per-shape pose stamp, WUI2 link
		// outbox) and strips to 477,439 B. the S5 gate of 471,040 assumed the
		// minimal unified wrapper (466,239 B) plus 4,801 B of features; the full
		// feature set actually costs 16,953 B (pointer/wheel/key/resize, the action
		// vocabulary, the pose codec + HLC + digest, undo/gesture, region markup).
		// re-opened to 480,000 B on that measurement with a 2,561 B reserve for
		// N4a's WebUIWire consolidation, which touches every island. the Pi 5
		// budgets constrain linear memory and RSS, not artifact bytes; the Hard JS
		// Boundary ceilings are untouched by this row. recorded in plan §2.
		//
		// re-measured 2026-12-08 (N3c-fix): the export moved onto the unified door
		// (`host.exportSurface` arms the capture, `.fileReply` stores the bytes,
		// the region carries them base64) and the toolbar's controls gained the
		// island-action id that makes a click reach swift at all. measured
		// 481,996 B: 2,701 B of capture bookkeeping + 1,750 B of DOM evidence
		// (base64 548 B, the rest the five attributes). the pin's 2,561 B N4a
		// reserve could not absorb it, and with the evidence attributes removed
		// entirely the artifact is still 480,246 B — i.e. the old pin was already
		// breached by the *capture* half of a required feature, not by padding.
		// the ceiling is the smallest hundred strictly above the measurement.
				// re-measured 2026-12-10 (10.0 compile-time surface): the workspace/component
		// css no longer rides page-side `rawStyles` strings — it is a `StyleScope`
		// catalog (`static var allStyles: [Style]`) compiled into the artifact, and the
		// class tokens are `Style`/`SheetClass` values instead of literals. that moves
		// bytes from the host page onto the island, which is the trade the typed
		// surface buys; no cheaper shape exists without a design change (the catalog
		// could ride a page-hosted sheet instead of the artifact — recorded as the
		// reclamation lever in the 10.0 ledger §8.19). ceilings move to the smallest
		// hundred strictly above the measurement, per this gate's own rule.
				// +341 B from the `.styled(Style)` harvest case in `RenderArena` (the attribute
		// door now records its style, so the rule ships); every island links the wire leaf,
		// so every artifact moved by the same amount.
				// re-measured 2026-12-10 (debt sweep A-D): `A` threads the harvest through rawRender
		// (a `RawRenderSite` payload in the wire leaf, +~400 B in every island), and `D` moved
		// CanvaStyle's seven Styles into `allStyles`, so the workspace's catalog now compiles
		// into its island (+40,662 B) instead of riding the probe page's `rawStyles`. the css
		// moved from the host onto the artifact; nothing was added. ceilings move to the
		// smallest hundred strictly above the measurement, per this gate's own rule.
		//
		// re-measured 2026-12-18 (wave 1, W1-M03): fresh cross-build at `8350796` strips to
		// 562,507 B against the 560,600 pin — the prior 560,505 B reading was the stale
		// pre-wave-1 artifact carried through chunks 2–9; a fresh `wasm-island` build
		// reproduces 562,507 B. delta +2,002 B over `bb63333`, attributed by measuring the
		// island per wave-1 commit: i06 (`86ca7a4`, typed `StyleDecl`/`CSSProperty`/
		// `CSSLength`) +2,555 B, i03 (`3c9b649`, index-salted loops + `Select.noRestore()`)
		// +757 B, i02 (`ccf0f6a`) +115 B, i09 (`6019e3a`) +16 B, i11 (`c4b0e8a`) +16 B,
		// i04 (`20a19c8`, token-only `ComponentID`/`RegionID`) −1,457 B.
		// the reclaim lever: the wave-1 typed-style additions are host-only — no island
		// target references `TextTransformValue`, `BoxSizingValue`, `GridTrack`/
		// `GridTemplate`, the seven new `StyleDecl` cases, their factories or switch arms.
		// gating them under `#if !hasFeature(Embedded)` in `Sources/WebUIWire/StyleDecl.swift`
		// (leaving `raw`/`rawIfValid` ungated because `WebUIWorkspaces` calls them) strips to
		// 560,565 B — 1,942 B reclaimed, still the smallest hundred strictly above the
		// measurement. all 8 islands rebuild with their export/import audits unchanged.
		// re-measured 2026-12-18 (wave 3, W3-M02): fresh cross-build at `9beaf99` strips to
		// 563,602 B against the 560,600 pin; every island links the wire leaf, and the only
		// wave-2/wave-3 commit touching `Sources/WebUIWire` is i02 (`6a269ef`: region-policy
		// default + `DiffExclusion` + document attributes, +3,002 B over the 560,565 B
		// wave-1 reclaim reading). ceilings move to the smallest hundred strictly above the
		// measurement, per this gate's own rule.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 513,923 -> headroomPin 519,100 (+5,177).
		// re-pinned 2026-12-29 (B3A): measured 517,630 -> headroomPin 522,900 (+5,270).
		"WebUICanvaWorkspaceIsland.wasm": 522_900,
		// `WebUIWorkspacesIsland.wasm` — re-measured 2026-12-08 (N3b): the
		// million-row grid moved onto the unified `InteractiveIsland` +
		// `WorkerCompute` door. the artifact now links `HostEvent`'s decode,
		// the `InteractiveRegionTable` per-region state table and the sheet's
		// product conformance (chord table, clipboard doors, binary cascade
		// codec). its state is the small `SheetState` reference wrapper, which
		// keeps the table's per-dispatch copy pointer-sized: the artifact went
		// from 602,187 B to 596,498 B when the wrapper landed. measured
		// 596,566 B / 239,500 B gz (the +68 B since is the chord-table retry).
		// plan §corrections: "the owning slice must raise that per-file pin to
		// the measured minimum and record the number" — the ceiling is the
		// smallest hundred strictly above the measurement, as N3a did for
		// CanvaLite (471,040 → 480,000).
				// re-measured 2026-12-10 (10.0 compile-time surface): the workspace/component
		// css no longer rides page-side `rawStyles` strings — it is a `StyleScope`
		// catalog (`static var allStyles: [Style]`) compiled into the artifact, and the
		// class tokens are `Style`/`SheetClass` values instead of literals. that moves
		// bytes from the host page onto the island, which is the trade the typed
		// surface buys; no cheaper shape exists without a design change (the catalog
		// could ride a page-hosted sheet instead of the artifact — recorded as the
		// reclamation lever in the 10.0 ledger §8.19). ceilings move to the smallest
		// hundred strictly above the measurement, per this gate's own rule.
				// +341 B from the `.styled(Style)` harvest case in `RenderArena` (the attribute
		// door now records its style, so the rule ships); every island links the wire leaf,
		// so every artifact moved by the same amount.
				// re-measured 2026-12-10 (debt sweep A-D): `A` threads the harvest through rawRender
		// (a `RawRenderSite` payload in the wire leaf, +~400 B in every island), and `D` moved
		// CanvaStyle's seven Styles into `allStyles`, so the workspace's catalog now compiles
		// into its island (+40,662 B) instead of riding the probe page's `rawStyles`. the css
		// moved from the host onto the artifact; nothing was added. ceilings move to the
		// smallest hundred strictly above the measurement, per this gate's own rule.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 614,740 -> headroomPin 620,900 (+6,160).
		// re-pinned 2026-12-29 (B3A): measured 618,080 -> headroomPin 624,300 (+6,220).
		"WebUIWorkspacesIsland.wasm": 624_400,
		// `WebUIEditorIsland.wasm` — re-measured 2026-12-07 (d21): the document
		// editor gained the accessibility mirror (blocks, inline runs and the
		// `a11y_flush` call beside every paint) and strips to 632,034 B /
		// 247,991 B gz. the ceiling is the smallest hundred above the
		// measurement.
				// re-measured 2026-12-10 (10.0 compile-time surface): the workspace/component
		// css no longer rides page-side `rawStyles` strings — it is a `StyleScope`
		// catalog (`static var allStyles: [Style]`) compiled into the artifact, and the
		// class tokens are `Style`/`SheetClass` values instead of literals. that moves
		// bytes from the host page onto the island, which is the trade the typed
		// surface buys; no cheaper shape exists without a design change (the catalog
		// could ride a page-hosted sheet instead of the artifact — recorded as the
		// reclamation lever in the 10.0 ledger §8.19). ceilings move to the smallest
		// hundred strictly above the measurement, per this gate's own rule.
				// +341 B from the `.styled(Style)` harvest case in `RenderArena` (the attribute
		// door now records its style, so the rule ships); every island links the wire leaf,
		// so every artifact moved by the same amount.
				// re-measured 2026-12-10 (debt sweep A-D): `A` threads the harvest through rawRender
		// (a `RawRenderSite` payload in the wire leaf, +~400 B in every island), and `D` moved
		// CanvaStyle's seven Styles into `allStyles`, so the workspace's catalog now compiles
		// into its island (+40,662 B) instead of riding the probe page's `rawStyles`. the css
		// moved from the host onto the artifact; nothing was added. ceilings move to the
		// smallest hundred strictly above the measurement, per this gate's own rule.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 650,610 -> headroomPin
		// 657,200 (+6,590; the computed floor + allowance ceiling is 657,300 — floor
		// 313,800 + WebUIWorkspaces 307,200 + WebUIEditorIsland 36,300 — because both
		// allowances round up, so the override is the tighter pin).
		// re-pinned 2026-12-29 (B3A): measured 653,757 -> headroomPin 660,300
		// (+6,543; computed 314,000 + 310,300 + 36,100 = 660,400).
		"WebUIEditorIsland.wasm": 660_400,
		// `WebUISignatureIsland.wasm` — measured 2026-12-08 (N3c-fix): the pad
		// became a real capability product. its capability module is
		// `WebUISignatureIsland`'s library half (`WebUISignaturePad`: the state
		// machine, the stroke display list, the region markup), linked with
		// `WebUICanvas` + `WebUIWire`, so the artifact sits where the runtime
		// floor is (~382 kb for a counter) plus the pad's own ~42 kb. the S5
		// island pin of 400,000 assumed the lean static shape; that number is
		// now the *default* row and this one is the measurement. strips to
		// 423,715 B / 177,998 B gz — the ceiling is the smallest hundred strictly
		// above, as N3a did for CanvaLite.
				// re-measured 2026-12-10 (10.0 compile-time surface): the workspace/component
		// css no longer rides page-side `rawStyles` strings — it is a `StyleScope`
		// catalog (`static var allStyles: [Style]`) compiled into the artifact, and the
		// class tokens are `Style`/`SheetClass` values instead of literals. that moves
		// bytes from the host page onto the island, which is the trade the typed
		// surface buys; no cheaper shape exists without a design change (the catalog
		// could ride a page-hosted sheet instead of the artifact — recorded as the
		// reclamation lever in the 10.0 ledger §8.19). ceilings move to the smallest
		// hundred strictly above the measurement, per this gate's own rule.
				// +341 B from the `.styled(Style)` harvest case in `RenderArena` (the attribute
		// door now records its style, so the rule ships); every island links the wire leaf,
		// so every artifact moved by the same amount.
				// re-measured 2026-12-10 (debt sweep A-D): `A` threads the harvest through rawRender
		// (a `RawRenderSite` payload in the wire leaf, +~400 B in every island), and `D` moved
		// CanvaStyle's seven Styles into `allStyles`, so the workspace's catalog now compiles
		// into its island (+40,662 B) instead of riding the probe page's `rawStyles`. the css
		// moved from the host onto the artifact; nothing was added. ceilings move to the
		// smallest hundred strictly above the measurement, per this gate's own rule.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 393,790 -> headroomPin 397,800 (+4,010).
		// re-pinned 2026-12-29 (B3A): measured 400,134 -> headroomPin 404,200 (+4,066).
		"WebUISignatureIsland.wasm": 404_200,
		// `WebUISmokeBundle.wasm` — the in-repo bundle fixture (C4-G, extended by
		// C4-K-fix): one artifact hosting counter, width-probe, validate and the
		// smoke DOM-action feature (union grant [domOps], closure modules
		// WebUIIslandFixtures: 0 and WebUISmokeFeatures: 0 — C6-B added the
		// feature module's allowance row so the closure reports no unknown
		// module, so the computed ceiling is floor-only 313,800 = floor 313,800 +
		// WebUIIslandFixtures 0 + WebUISmokeFeatures 0 while the artifact itself
		// is larger). measured 475,501 B stripped / 195,324 B gz at the 16.0.0
		// (all-islands) rebuild; re-pinned to headroomPin(475,501) = 480,300
		// (+4,799). the 2026-12-29 B3A reading was 475,485 B / 195,307 B gz.
		"WebUISmokeBundle.wasm": 480_300,
	]

	/// the budget of one artifact: the floor ceiling plus the allowances of the
	/// capability modules its closure declares (deduped), or the per-artifact override
	/// when one is pinned. `ceiling` is nil when a closure module has no allowance entry
	/// and no override covers the artifact — the fail-closed case the report names.
	struct ArtifactBudget {
		let unknownModules: [String]
		/// `floor <floorCeiling> + <module> <pin> …`
		let components: String
		let computedCeiling: Int
		let override: Int?
		let ceiling: Int?

		/// the report's pinned column: the effective ceiling and its components.
		var pinned: String {
			if let override {
				return "≤ \(override) override (computed \(computedCeiling) = \(components))"
			}
			if let ceiling {
				return "≤ \(ceiling) = \(components)"
			}
			return "UNPINNED — no allowance: \(unknownModules.joined(separator: ", ")) (\(components))"
		}
	}

	/// the budget of one artifact over its deduped closure modules.
	///
	/// `allowances` is the built-in allowance table merged with any consumer
	/// `webui-islands.json` `allowances` (built-in pins win — a declaration cannot
	/// weaken a repo pin).
	static func islandBudget(
		product: String,
		artifact: String,
		package: Package,
		shared: Set<String>,
		allowances: [String: Int]
	) -> ArtifactBudget {
		let modules = budgetClosureModules(product: product, package: package, shared: shared)
		var unknown: [String] = []
		var components = "floor \(islandFloorCeiling)"
		var total = islandFloorCeiling
		for module in modules {
			if let pin = allowances[module] {
				total += pin
				components += " + \(module) \(pin)"
			} else {
				unknown.append(module)
				components += " + \(module) unknown"
			}
		}
		let override = islandCeilings[artifact]
		let ceiling: Int?
		if let override {
			ceiling = override
		} else if unknown.isEmpty {
			ceiling = total
		} else {
			ceiling = nil
		}
		return ArtifactBudget(
			unknownModules: unknown,
			components: components,
			computedCeiling: total,
			override: override,
			ceiling: ceiling
		)
	}

	// MARK: - capability closure (the shape the island plugin audits)

	/// the built-in shared layer every island and bundle links — mirrors
	/// `WebUIIslandPlugin.builtInSharedModules`; the budget plugin is a separate
	/// executable and cannot import the island plugin, so the list is carried here and
	/// pinned by `IslandBudgetPluginPinsTests`.
	static let builtInSharedModules: Set<String> = [
		"WebUIWire", "WebUIClientRuntime", "WebUICanvas", "WebUISync", "WebUIDesignSystemMacros",
	]

	/// the package-root `webui-islands.json` shared modules (`schema: 1`), if present.
	/// a malformed file contributes nothing — the island plugin refuses it at build
	/// time, and an unknown module on the budget side still fails closed.
	static func declaredSharedModules(in packageDir: URL) -> [String] {
		let url = packageDir.appendingPathComponent("webui-islands.json")
		guard posixFileExists(url.path),
			  let data = FileManager.default.contents(atPath: url.path),
			  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let schema = root["schema"] as? Int, schema == 1
		else { return [] }
		return (root["sharedModules"] as? [String]) ?? []
	}

	/// the closure allowances a consumer package may declare in the same package-root
	/// `webui-islands.json` (schema 1, additive key `allowances`: `{"Module": <pin>}`).
	/// the door exists for a consumer bundle whose closure links a capability module
	/// the built-in table does not name (a consumer's own `SpecCapabilities`): the
	/// budget merges these rows over `islandModuleAllowances` and a built-in pin wins
	/// for its module, so the declaration cannot weaken a repo pin. a malformed entry
	/// (non-integer, negative, empty name) is ignored — its module stays unknown and
	/// fails closed as UNPINNED. the island plugin's decoder ignores unknown keys, so
	/// the same file stays valid for both plugins.
	static func declaredAllowances(in packageDir: URL) -> [String: Int] {
		let url = packageDir.appendingPathComponent("webui-islands.json")
		guard posixFileExists(url.path),
			  let data = FileManager.default.contents(atPath: url.path),
			  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let schema = root["schema"] as? Int, schema == 1,
			  let raw = root["allowances"] as? [String: Any]
		else { return [:] }
		var allowances: [String: Int] = [:]
		for (module, value) in raw {
			guard !module.isEmpty, let pin = value as? Int, pin >= 0 else { continue }
			allowances[module] = pin
		}
		return allowances
	}

	/// a product target is either an island or a bundle: an owner, never a capability
	/// module. mirrors `WebUIIslandPlugin.isProductTargetName`.
	static func isProductTargetName(_ name: String) -> Bool {
		name.hasSuffix("Island") || name.hasSuffix("Bundle")
	}

	/// every module name reachable from `root` through `.target` and `.product`
	/// dependency edges. mirrors `WebUIIslandPlugin.moduleClosure(of:)`.
	static func moduleClosure(of root: Target) -> Set<String> {
		var seen: Set<String> = []
		var stack: [Target] = [root]
		while let current = stack.popLast() {
			guard seen.insert(current.name).inserted else { continue }
			for dependency in current.dependencies {
				switch dependency {
				case .target(let target):
					stack.append(target)
				case .product(let product):
					stack.append(contentsOf: product.targets)
				@unknown default:
					break
				}
			}
		}
		return seen
	}

	/// the closure modules a product's budget sums allowances over: `closure(product)`
	/// kept to this package's targets, minus the shared layer, deduped and sorted.
	///
	///   - an island keeps its own executable module (its own island code is real bytes:
	///     counter, validate and editor carry measurable deltas over the floor)
	///   - a bundle drops every product module: its own module is the bundle glue, not a
	///     capability, and no other product module can be linked into it
	static func budgetClosureModules(
		product: String,
		package: Package,
		shared: Set<String>
	) -> [String] {
		guard let target = package.targets.first(where: { $0.name == product }) else { return [] }
		let rootNames = Set(package.targets.map(\.name))
		let productNames = Set(package.targets.filter { isProductTargetName($0.name) }.map(\.name))
		var modules = moduleClosure(of: target).intersection(rootNames).subtracting(shared)
		if product.hasSuffix("Bundle") {
			modules.subtract(productNames)
		} else {
			modules.subtract(productNames.subtracting([product]))
		}
		return modules.sorted()
	}

	// MARK: - the row-policy check (D-B5-5)

	/// every row that carries a measured constant pins its ceiling to
	/// `headroomPin(measured)` — the equality is enforced here, not assumed, so a
	/// hand-edited or future row that is looser or tighter than the headroom policy
	/// breaches naming the row.
	///
	/// rows that legitimately deviate carry a named waiver instead of a silent skip:
	/// the single-bundle ceiling is a wave-c ratified union ceiling (1,346,331 B,
	/// held at or below the 1,350,000 B round bound), not a headroomPin of the
	/// slot-09 818,277 B reproof. the retired zero client-module rows carry no
	/// measured constant (`ceiling 0` means the fragment must emit zero bytes) and
	/// are skipped; every other measured row (eight surfaces incl. sheet raw/gz/br,
	/// seven live client modules, the page and showcase shard ceilings, the
	/// consumer-shard row, the whole-js aggregate raw/gz/br, the island floor,
	/// seven allowance deltas and seven artifact overrides) is checked.
	private static let policyWaivers: [String: String] = [
		"single-bundle": "wave-c ratified union ceiling (1,346,331 ≤ 1,350,000 round bound), not headroomPin(818,277 reproof)",
	]

	/// the measured deltas the allowance pins are `headroomPin` of (mirrors
	/// `IslandBudgetModel.allowances`; pinned by IslandBudgetPluginPinsTests).
	private static let islandModuleMeasuredDeltas: [String: Int] = [
		"WebUIChartSpec": 352_866,
		"WebUIWorkspaces": 307_228,
		"WebUICanvaWorkspace": 206_776,
		"WebUISignaturePad": 89_243,
		"WebUICounterIsland": 41_988,
		"WebUIValidateIsland": 42_589,
		"WebUIEditorIsland": 35_659,
	]

	/// the artifact measurements the override pins are `headroomPin` of (mirrors
	/// `IslandBudgetModel.measuredIslandsAtHead` + `measuredBundlesAtHead`).
	private static let islandMeasuredOverrides: [String: Int] = [
		"WebUIChartIsland.wasm": 663_773,
		"WebUICounterIsland.wasm": 352_895,
		"WebUICanvaWorkspaceIsland.wasm": 517_683,
		"WebUIWorkspacesIsland.wasm": 618_135,
		"WebUIEditorIsland.wasm": 653_794,
		"WebUISignatureIsland.wasm": 400_150,
		"WebUISmokeBundle.wasm": 475_501,
	]

	/// the row-policy breaches: every measured row's pinned ceiling must equal
	/// `headroomPin(measured)`. called on every run; a drift is a breach naming the row.
	static func rowPolicyBreaches() -> [String] {
		var breaches: [String] = []
		func check(_ row: String, measured: Int, pinned: Int, column: String = "") {
			guard policyWaivers[row] == nil else { return }
			let expected = headroomPin(measured)
			guard pinned == expected else {
				let suffix = column.isEmpty ? "" : " \(column)"
				breaches.append(
					"row policy \(row)\(suffix): ceiling \(pinned) is not headroomPin(\(measured)) = \(expected) — re-pin to the headroom policy"
				)
				return
			}
		}
		for ceiling in ceilings {
			check(ceiling.surface, measured: ceiling.measuredRaw, pinned: ceiling.raw, column: "raw")
			if let pinned = ceiling.gz { check(ceiling.surface, measured: ceiling.measuredGz, pinned: pinned, column: "gz") }
			if let pinned = ceiling.br { check(ceiling.surface, measured: ceiling.measuredBr, pinned: pinned, column: "br") }
		}
		for module in clientModuleCeilings where module.raw > 0 {
			check("client:\(module.name)", measured: module.measuredRaw, pinned: module.raw, column: "raw")
			if let pinned = module.gz { check("client:\(module.name)", measured: module.measuredGz, pinned: pinned, column: "gz") }
			if let pinned = module.br { check("client:\(module.name)", measured: module.measuredBr, pinned: pinned, column: "br") }
		}
		check("pageShard", measured: pageShardMeasured.raw, pinned: pageShardCeiling.raw, column: "raw")
		check("pageShard", measured: pageShardMeasured.gz, pinned: pageShardCeiling.gz, column: "gz")
		check("pageShard", measured: pageShardMeasured.br, pinned: pageShardCeiling.br, column: "br")
		check("showcaseShard", measured: showcaseShardMeasured.raw, pinned: showcaseShardCeiling.raw, column: "raw")
		check("showcaseShard", measured: showcaseShardMeasured.gz, pinned: showcaseShardCeiling.gz, column: "gz")
		check("showcaseShard", measured: showcaseShardMeasured.br, pinned: showcaseShardCeiling.br, column: "br")
		check("jsAggregate", measured: jsAggregateMeasured.raw, pinned: jsAggregateRaw, column: "raw")
		check("jsAggregate", measured: jsAggregateMeasured.gz, pinned: jsAggregateGzip, column: "gz")
		check("jsAggregate", measured: jsAggregateMeasured.br, pinned: jsAggregateBrotli, column: "br")
		check("islandFloor", measured: islandFloorMeasured, pinned: islandFloorCeiling)
		for (module, delta) in islandModuleMeasuredDeltas.sorted(by: { $0.key < $1.key }) {
			if let pinned = islandModuleAllowances[module] {
				check("allowance:\(module)", measured: delta, pinned: pinned)
			}
		}
		for (artifact, measured) in islandMeasuredOverrides.sorted(by: { $0.key < $1.key }) {
			if let pinned = islandCeilings[artifact] {
				check("override:\(artifact)", measured: measured, pinned: pinned)
			}
		}
		check("single-bundle", measured: singleBundleReproofMeasured, pinned: singleBundleCeiling)
		return breaches
	}

	/// the consumer-shard breaches for its pinned measurement: a raw shard heavier
	/// than its ceiling, or a ceiling that is not the `headroomPin` of its
	/// measurement (the never-padded policy every other re-pinned row obeys).
	static func consumerShardBreaches(raw: Int, ceiling: Int) -> [String] {
		var breaches: [String] = []
		if raw > ceiling {
			breaches.append("consumer shard \(consumerShardName): \(raw) raw bytes > \(ceiling) pinned")
		}
		if ceiling != headroomPin(raw) {
			breaches.append("consumer shard \(consumerShardName): ceiling \(ceiling) is not headroomPin(\(raw)) = \(headroomPin(raw)) — re-pin to the headroom policy")
		}
		return breaches
	}
}
