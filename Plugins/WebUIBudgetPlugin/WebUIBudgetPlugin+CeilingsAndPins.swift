import Foundation
import PackagePlugin
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// than a memory (plan d12 / E2).
struct BudgetError: Error, CustomStringConvertible {
	let description: String
	init(_ description: String) { self.description = description }
}

/// one pinned ceiling for a shipped surface.
struct Ceiling {
	/// the key `WebUIAssetTool` writes into `AssetsManifest.json`.
	let surface: String
	/// the working file, measured only when no manifest is available.
	let label: String
	/// bytes as served (the minified sheet), or as written for the fallback.
	let raw: Int
	/// gzip bytes as served.
	let gz: Int?
	/// brotli bytes as served (D19). this is the number a `br`-capable client
	/// actually transfers, so it is the tightest column of the three.
	let br: Int?
	/// the served measurement the ceiling is `headroomPin` of (D-B5-5: the
	/// row-policy check compares every pinned column against it).
	let measuredRaw: Int
	let measuredGz: Int
	let measuredBr: Int
}

/// one pinned ceiling for a generated client module fragment: the eleven
/// feature modules `WebUIClientModules.fragments` carries and the server serves
/// as content-addressed client shards.
struct ClientModuleCeiling {
	/// the feature module name — the manifest's `clientModules` key
	/// (`a11y-ext`, `anchor`, …).
	let name: String
	let raw: Int
	let gz: Int?
	let br: Int?
	/// the served measurement the ceiling is `headroomPin` of (D-B5-5). a retired
	/// zero row carries no measurement and is skipped by the row-policy check.
	let measuredRaw: Int
	let measuredGz: Int
	let measuredBr: Int
}

extension WebUIBudgetPlugin {
	static let ceilings: [Ceiling] = [
		// re-pinned 2026-12-07 (d14): the engine gained the lazy compute-worker
		// host (`webui_io.worker_post`, the 30 s idle reaper, and the
		// `WebUIEngine.worker` / `WebUIEngine.sheet` doors) plus the sheet
		// clipboard bridge. measured 147,715 raw / 31,960 gz — the smallest
		// hundred strictly above.
		// re-pinned 2026-12-07 (d16): the engine gained `loadEditor`, the lazy
		// door that fetches `webui-abi-editor.js` only for a page carrying a
		// `[data-webui-editor]` surface. measured 148,575 raw / 32,073 gz —
		// the smallest hundred strictly above.
		// re-pinned 2026-12-07 (D21): the engine gained the `devHUD` boot door
		// (one comparison, then a lazy fetch of `/ui/webui-dev-hud.js`) and the
		// `webui_gfx.a11y_flush` host import the canvas shim answers. measured
		// 150,982 raw / 32,453 gz / 27,598 br — the smallest hundred above.
		// re-pinned 2026-12-07 (N1a): the engine gained the 28-call HostABI v2
		// host-import table (5 namespace buckets, the declared
		// `islandHostImportNames` mirror the parity test reads, the JS handle
		// table, the coalesced `request_frame` driver, the request-id worker
		// door) and lost the four per-app shim loaders, which collapsed into
		// one `loadShim` + four thin doors, plus the dead `webui_dom` bucket
		// and `islandSetCursor`. `webui_io.send_binary` stays: it is the
		// island→host WUI2 door a N2b consumer will use, and
		// `BinaryWebSocketTests` pins it. measured 152,922 raw / 33,139 gz /
		// 28,280 br — the smallest hundred strictly above.
		// re-pinned 2026-12-08 (N2b-1): the `webui_link` bucket's six doors can
		// no longer ride `abiDoor` — that door passes no module, so it cannot read
		// wasm memory. they now decode the room/id strings and payload bytes out
		// of the island's memory and copy a reply back through `webui_event`
		// (`islandLinkBytes`/`islandLinkString`/`islandLinkCall`/`islandLinkSink`),
		// so the opaque transport is usable from Swift at all. measured 154,531
		// raw / 33,358 gz / 28,414 br — the smallest hundred strictly above each.
		// this is the N2b-1 high-water mark, not a new floor: N3b's engine purge
		// (`sheetCall`, `bindSheetClipboard`, the `webui_sheet_call` door) is what
		// takes the engine to §0.3's ≤ 144,000.
		// re-pinned 2026-12-08 (N2b-2): the four `webui_link` adapters now pass the
		// calling module's `islandLinkSink(mod)` as the last argument, so a channel-10
		// (`logReplay`) or channel-11 (`blobReply`) answer reaches the island that
		// asked instead of the shim's own `window` — four 21-byte argument lists,
		// +84 raw. measured 154,615 raw / 33,361 gz / 28,417 br: both compressed
		// ceilings hold, so only the raw ceiling moves, to the smallest hundred
		// strictly above. still the N2b high-water mark; N3b's purge is what takes
		// the engine to §0.3's ≤ 144,000.
		// re-pinned 2026-12-08 (N3b): the engine's sheet hooks are gone — the
		// five `sheet*` functions + `sheetClipboardBound`/its call site, the
		// `sheet:` return member, `moduleString`, `workerDeliver`, the
		// `workerPump` loop, `bindSheetClipboard` and the whole JSON
		// `webui_sheet_call` path — and worker replies now ride channel 12
		// (`u32 BE request | u8 ok | u32 BE length | bytes`) through the
		// existing `islandLinkSink` alloc/copy/free path. measured on this
		// tree: 149,363 raw. the plan's N3b line of `≤148,000` assumed a
		// 5,833 B sheet block PLUS ~1.5 KB of worker-deliver code (7,333 B
		// deletable); the actual deletable set is 5,770 B **including**
		// `moduleString`/`workerDeliver`/`workerPump`, so even with zero new
		// code the floor would be 148,679.
		// re-pinned 2026-12-08 (N3c): the loader consolidation is the measured
		// −1,765 B (loadCanvasShim/loadEditor/loadSync/loadDevHUD → one generic
		// `loadShim` with three call sites), the a11y pending queue is gone
		// (the surface shim's attach already sends the resize that repaints),
		// and the runtime-dead `islandHostImportNames` declaration and
		// `shimStates` state machine are deleted (the parity test now reads the
		// import table itself). the two `.domOps` sub-doors with no consumer in
		// the tree (`dom_measure`, `dom_focus`) are declared stubs — their
		// Swift facades still exist and answer 0, exactly as an uninstalled
		// door does. measured 144,939 raw; the ceiling is the smallest hundred
		// strictly above it. the aggregate row below is the binding ceiling.
		// WA-05 (W3-C2-SERVE): the flat `webui-engine.js` is deleted; the row now
		// reads the served frozen kernel `webui-kernel.js` (WA-04's minified
		// input). the ceiling numbers are kept deliberately unchanged — WA-21
		// folds the engineExt row and re-pins the aggregate against the measured
		// kernel + client modules. reported for WA-21.
		// re-pinned 2026-12-23 (WA-12): the anchor capability check and the
		// anchor bridge (the css-branch anchor naming, the js branch's lazy
		// `/ui/webui-anchor-fallback.js` load) land in `00-boot-config.js`;
		// measured 107,446 raw / 27,790 gz / 24,259 br. ceilings move to the
		// smallest hundred strictly above each measurement — 107,500 / 27,800 /
		// 24,300.
		// re-pinned 2026-12-23 (WA-16): the dialog bridge gains the native
		// invoker commands (`commandfor`/`command="show-modal"`, the
		// command-managed promotion and the `showModal()` fallback) and the
		// popover bridge gains the focus-on-appear pass after `showPopover()`
		// (the `CommandPalette` focus fix); measured 109,278 raw / 28,233 gz /
		// 24,554 br. ceilings move to the smallest hundred strictly above each
		// measurement — 109,300 / 28,300 / 24,600.
		// re-pinned 2026-12-23 (WA-HR1-fix): the kernel gains the shared
		// sanitizer policy (HTML_BLOCKED_TAGS + tagRefused / attrNameRefused /
		// attrValueRefused, used by sanitizeFragment, setAttrOp and
		// applyBinding 'attr'), the shared STYLE_URL check on inline style
		// attributes, the 1 MiB frame cap and the id16 reader / strict utf-8 /
		// force<=2 refusals in the binary decoder; measured 110,051 raw /
		// 28,496 gz / 24,744 br. ceilings move to the smallest hundred strictly
		// above each measurement — 110,100 / 28,500 / 24,800.
		// re-pinned 2026-12-23 (WA-HR1-r-fix): the shared sanitizer policy gains
		// the `<style>` element denial (document-wide css), the srcset
		// candidate-list check plus poster/background/dynsrc in URL_ATTRS and
		// the `ping` name refusal, an own-key `hasOwnProperty` tag lookup, and
		// the applyBinding 'style' STYLE_URL guard; measured 112,301 raw /
		// 28,977 gz / 25,151 br. ceilings move to the smallest hundred strictly
		// above each measurement — 112,400 / 29,000 / 25,200.
		// re-pinned 2026-12-23 (WA-HR2-r-fix): `scopeAllows` refuses any element
		// whose nearest `[data-webui-island]` region is not in scope (a nested
		// foreign region root and its descendants); measured 112,490 raw /
		// 29,023 gz / 25,186 br. raw and gz move to the smallest hundred
		// strictly above each measurement — 112,500 / 29,100; br holds 25,200.
		// re-pinned 2026-12-23 (WA-HR1-r2-fix): `srcsetSafe` trims and splits
		// candidates on html ASCII whitespace ([tab LF FF CR space]) and fails
		// closed on an empty url token (the tab/LF/CR/FF-prefixed srcset
		// bypass); measured 112,520 raw / 29,037 gz / 25,207 br. ceilings move
		// to the smallest hundred strictly above each measurement —
		// 112,600 / 29,100 / 25,300.
		// re-pinned 2026-12-23 (WA-21, WA-HR3 L1 headroom policy): the tight rows
		// carry `headroomPin(measured)` = the smallest hundred at or above
		// max(measured + 100, ceil(1% of measured)), so no pin is a one-token
		// window. measured 112,520 raw / 29,037 gz / 25,207 br -> 113,700 (+1,180) /
		// 29,400 (+363) / 25,500 (+293).
		// re-pinned 2026-12-24 (round 2, D-C5-fix): the sanitizer admits the shard
		// guard's fallback stylesheet link (`shardLinkAllowed`/SHARD_LINK in
		// tagRefused: rel=stylesheet + href /^\/__assets\/css\.[0-9a-f]{64}$/, every
		// other <link> still refused); measured 112,939 raw / 29,161 gz / 25,347 br
		// -> headroomPin 114,100 (+1,161) / 29,500 (+339) / 25,700 (+353).
		// re-pinned 2026-12-24 (round 2, D-C9-fix): the fragment apply paths hoist
		// the guard's fallback link into document.head (`hoistShardFallback` in
		// replaceElement / appendChildFragment / morphElement / islandMorphInto) so
		// a later region patch cannot strip it; measured 113,885 raw / 29,361 gz /
		// 25,534 br -> headroomPin 115,100 (+1,215) / 29,700 (+339) / 25,800 (+266).
		// re-pinned 2026-12-28 (14.1.1 ws scheme fix): the kernel's
		// `createWSClient.connect` derives `wss://` on https and guards
		// `new WebSocket`; measured 114,343 raw / 29,461 gz / 25,601 br ->
		// headroomPin 115,500 (+1,157) / 29,800 (held) / 25,900 (held).
		Ceiling(surface: "kernel", label: "webui-kernel.js", raw: 117_700, gz: 30_400, br: 26_400, measuredRaw: 116_505, measuredGz: 30_059, measuredBr: 26_107),
		// WA-05: the retired flat `webui-engine-ext.js` row is renamed to the
		// anchor fallback row (its replacement) with the OLD numbers kept as a
		// loose stopgap — the 127 B placeholder passes trivially. WA-21 owns the
		// fold: drop this row and re-pin the aggregate + per-module ceilings.
		// re-pinned 2026-12-23 (WA-12): the frozen `webui-anchor-fallback.js`
		// replaces the placeholder with the real flip/shift/scroll driver;
		// measured 3,381 raw / 1,503 gz / 1,326 br (3,434 B source). ceilings
		// move to the smallest hundred strictly above each measurement —
		// 3,400 / 1,600 / 1,400 (the old engine-ext numbers are gone).
		// re-pinned 2026-12-23 (WA-21, WA-HR3 L1 headroom policy): measured 3,381 raw /
		// 1,503 gz / 1,326 br -> headroomPin 3,500 (+119) / 1,700 (+197) / 1,500 (+174).
		Ceiling(surface: "anchorFallback", label: "webui-anchor-fallback.js", raw: 3_500, gz: 1_700, br: 1_500, measuredRaw: 3_381, measuredGz: 1_503, measuredBr: 1_326),
		// re-pinned 2026-12-10 (debt sweep B): the sheet gained 40 rules for the
		// 33 selectors the Swift components emit and no rule declared
		// (`stepper--xl`, `progress--{neutral,secondary,xl}`, `ring--{neutral,
		// secondary,info,xl}`, `slider__input`, `slider--xl`, `toggle__label`,
		// `toggle--xl`, `otp--xl`, `validation__text`, `mfa__step--current`,
		// `multiselect__{placeholder,chevron}`, `multiselect__option--selected`,
		// `rating--xl`, `rating__star--filled`, `tag__label`,
		// `inline-edit__input--error`, `card-input__brand-icon--discover`,
		// `banner--{neutral,primary,secondary}`, `attachment--idle`, `delta--flat`,
		// `menu--submenu`, `tab-bar__title`, `split-view--horizontal`,
		// `segmented--md`, `kanban__card-tags`). measured 332,142 / 46,518 / 36,600
		// -> 335,144 / 47,127 / 36,927 served (+3,002 raw / +609 gz / +327 br for
		// 33 rules; the working file grew +6,784, of which the comments are
		// minified away). the raw and br pins carried no headroom left, so both
		// move to the smallest hundred strictly above the measurement; gz holds.
		// the showcase shard grew 127,269 -> 128,316 (+1,047) by the BEM family
		// closure and stays under its own 135,000 pin.
		// re-pinned 2026-12-18 (wave 2, W2-I24): W1-I17 extracted the showcase
		// chrome out of the shared sheet and the orphan purge dropped its dead
		// families, and W2-I23 added the prefers-color-scheme dark twins, the
		// lightbox cleanup and `--modal` while making responsive fixes. measured
		// on this tree (base 1aade53), from the asset tool's manifest (`served`):
		// 284,183 raw / 40,494 gz / 32,085 br. ceilings move to the smallest
		// hundred strictly above each measurement — 284,200 / 40,500 / 32,100.
		// re-pinned 2026-12-23 (WA-12): the css anchor positioning block
		// (`[data-webui-anchor-mode="css"][data-anchor]` base rule, the 24
		// position-area rules, the 6 gap rules, the `none` try-fallbacks rule
		// and the declarative anchor-name/anchor-scope rules) lands in the
		// sheet; measured 285,201 raw / 40,791 gz / 32,320 br. ceilings move to
		// the smallest hundred strictly above each measurement — 285,300 /
		// 40,800 / 32,400.
		// re-pinned 2026-12-23 (WA-16): the sheet gains the native autogrow
		// hook (`textarea[data-autogrow] { field-sizing: content }`); measured
		// 285,266 raw / 40,823 gz / 32,297 br. raw and br hold; gz moves to the
		// smallest hundred strictly above — 40,900.
		// re-pinned 2026-12-23 (WA-25, WA-HR3 L1 headroom policy): measured
		// 285,121 raw / 40,771 gz / 32,271 br -> headroomPin 288,000 (+2,879) /
		// 41,200 (+429) / 32,600 (+329).
		// re-pinned 2026-12-24 (round 2, D-C2): `minifyCSS` is a real
		// whitespace-collapsing minifier now (comments stripped, runs collapsed,
		// whitespace dropped around `{ } ; , > + ~` and a declaration's `:`,
		// block-final `;` stripped — strings, `url(…)`, `calc(…)`, custom
		// property values and a selector's `:hover` space preserved). the
		// working file is unchanged (321,964); measured 258,823 raw / 38,184 gz
		// / 30,591 br -> headroomPin 261,500 / 38,600 / 30,900.
		// re-pinned 2026-12-24 (round 2, D-C3): dark is authored once — the
		// working file keeps the `[data-theme="dark"]` rules and a
		// `@media (prefers-color-scheme: dark)` token stub, and the build derives
		// the media pass from them (`WebUIWire.expandDarkThemeRules`) before the
		// minify; the duplicate-selector merge folded the one adjacent identical
		// rule pair (`.tooltip-container .tooltip`). the derived pass mirrors the
		// explicit one byte for byte, so the served sheet moves only by the
		// merge (working 321,964 -> 313,480, served 258,823 -> 258,795): measured
		// 258,795 raw / 38,184 gz / 30,608 br -> headroomPin 261,400 / 38,600 /
		// 31,000. the page and showcase shards are unchanged (the merged rule is
		// in no scope's closure), so their pins hold.
		// (the br ceiling moves up 100 with the measurement: the compressed twin
		// grew 17 B over the merged rule's shorter selector — a compressor-window
		// effect, not a payload change; the raw pin still tightens 261,500 -> 261,400.)
		// re-pinned 2026-12-24 (round 2, D-C3-fix, plan R-4): the derived
		// `@media (prefers-color-scheme: dark)` block carries only the
		// `:root:not([data-theme="light"])` token rule (the 56 component mirrors do
		// not ship — the explicit `[data-theme="dark"]` component rules are the only
		// dark component overrides; a `includeRuntime: false` page under OS dark gets
		// the working file gains only the stub note (working
		// 313,480 -> 313,678), served 258,795 -> 252,661: measured 252,661 raw /
		// 37,741 gz / 30,254 br -> headroomPin 255,200 / 38,200 / 30,600.
		// re-pinned 2026-12-25 (round 2, D-FIX-H4 — the `.modal[open], .modal:modal`
		// native-dialog centring and `.modal::backdrop` scrim rules): the full sheet
		// gains the two rules (nothing else moves — the page shards, consumer shard
		// and whole-js fold are unchanged because no page scope declares `.modal`);
		// measured 252,767 raw / 37,768 gz / 30,294 br -> headroomPin 255,300 /
		// 38,200 / 30,600.
		// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN — the three app-shell
		// sidebar classes from G1-SHELL-SIDEBAR): measured 254,041 raw /
		// 37,948 gz / 30,420 br -> headroomPin 256,600 / 38,400 / 30,800.
		// re-pinned 2026-12-29 (B3A post-cleanup — the dead duplicate `@keyframes br-spin`
		// at :724 removed): measured 255,665 raw / 38,368 gz / 30,717 br -> headroomPin
		// 258,300 / 38,800 / 31,100 (ceilings hold).
		// re-pinned 2026-12-31 (W1-3 track-safe island region rules — `[data-webui-island]`
		// + `.island-chart`, +84 B raw): measured 255,749 raw / 38,388 gz / 30,716 br ->
		// headroomPin 258,400 / 38,800 / 31,100 (the 1% raw term crosses to the next hundred).
		Ceiling(surface: "sheet", label: "design-system.css", raw: 258_400, gz: 38_800, br: 31_100, measuredRaw: 255_749, measuredGz: 38_388, measuredBr: 30_716),
		// re-pinned 2026-12-24 (round 2, D-B5-2): the served measurement is
		// 3,560 raw / 1,172 gz / 1,018 br (the old pin was taken from the 4,434 B
		// source file) -> headroomPin 3,700 / 1,300 / 1,200.
		Ceiling(surface: "shell", label: "webui-shell.js", raw: 3_700, gz: 1_300, br: 1_200, measuredRaw: 3_560, measuredGz: 1_172, measuredBr: 1_018),
		// d8's canvas interpreter: measured 31,785 raw / 7,006 gz on this tree.
		// the smallest hundred strictly above the measurement — a lazy-loaded
		// asset whose whole point is that a non-graphics page never fetches it.
		// re-pinned 2026-12-07 (d14): the display list gained the text
		// primitive (`fillText`, opcode 0x07) a spreadsheet cannot exist
		// without. measured 32,878 raw / 7,290 gz.
		// re-pinned 2026-12-07 (d17): the shim gained the gles3 webgl2
		// backend — the shader pair, the 64-byte instance decoder, the
		// renderer probe, the swiftshader/llvmpipe fallback to the canvas 2d
		// replay, the context-lost handoff and the 32 MiB texture pool.
		// measured 56,734 raw / 12,122 gz — the smallest hundred above.
		// pages without a `data-webui-gfx="webgl2"` canvas never create a gl
		// context; pages that never draw never fetch this shard at all.
		// the domain-agnostic surface shim (N2a-2): one asset carrying the gfx
		// executor (WDL1/WGL2, the image LRU, export) plus the generic input
		// bridge (ime, clipboard, keymap, file pickers) — the pair that replaced
		// `webui-abi-gfx.js` + `webui-abi-editor.js` in N3c, both of which are
		// deleted now, so this is the only graphics/input surface the engine
		// loads. re-measured 2026-12-08 (N3c): the caret-IME door now offsets
		// the hidden textarea by the region canvas's box, and the
		// `window.WebUIEngineGfx` compatibility facade is an alias of
		// `window.WebUIABISurface` (one object, not two), and the alias kept the
		// old facade's `stats()` shape (`memoryBytes`, `maxPrimitives`), and it
		// regained the document-block keyboard navigation the old gfx shim had
		// (ArrowUp/Down/Home/End move DOM focus between `b<n>` nodes and emit
		// `a11y-active`; grid arrows ride the island's own chord table).
		// measured 61,883 raw / 15,862 gz / 13,867 br — the smallest hundred
		// strictly above each.
		// (the plan's ≤11,800 br row was the sum-of-ceilings arithmetic, not a
		// measurement: the shim carries more distinct code than either old file
		// and brotli-compresses at 22.4%, not gfx's 18.8%.)
		// re-pinned 2026-12-18 (wave-3 barrier F5): the canvas-2d fallback now
		// paints the gl path's 1x1 white fallback for a textured batch whose
		// image was never registered (+116 B); measured 65,347 raw / 16,706 gz /
		// 14,559 br — raw and gz to the smallest hundred above, br unchanged.
		// re-pinned 2026-12-24 (round 2, D-B5-2): the served measurement on this
		// tree is 54,642 raw / 15,275 gz / 13,592 br (the old pin tracked the
		// 65,347 B source file) -> headroomPin 55,200 / 15,500 / 13,800.
		Ceiling(surface: "surface", label: "webui-abi-surface.js", raw: 55_200, gz: 15_500, br: 13_800, measuredRaw: 54_642, measuredGz: 15_275, measuredBr: 13_592),
		// the leader-elected opaque transport (N2b-1): `navigator.locks` leader
		// election, WUI2 `/ws` framing and the `BroadcastChannel` relay. domain
		// agnostic by construction — no crdt, no hlc, no undo, no dom, no app
		// nouns. the plan's §0.3 post-n2b ceiling; measured below the pin.
		// re-pinned 2026-12-24 (round 2, D-B5-2): served 16,054 raw / 4,429 gz /
		// 3,974 br (the old pin was the plan §0.3 figure 18,000/4,700/4,400) ->
		// headroomPin 16,300 / 4,600 / 4,100.
		Ceiling(surface: "link", label: "webui-abi-link.js", raw: 16_300, gz: 4_600, br: 4_100, measuredRaw: 16_054, measuredGz: 4_429, measuredBr: 3_974),
		// the one lazy compute worker (d14): a static same-origin script so the
		// worker-src CSP stays 'self'. measured 3,325 raw / 1,113 gz.
		// re-pinned 2026-12-08 (N2a-1): it is now the ONE unified isolate — the
		// legacy `webui_sheet_call` json door, the generic `webui_worker_exec`
		// binary door (`u32 length` + raw bytes, transferred) and the opfs blob
		// store folded in from `webui-abi-sync-opfs.js` (128 MiB lru,
		// `navigator.locks`, sync access handles), all dispatching on `kind` then
		// `t`. measured 7,157 raw / 2,276 gz / 2,025 br. raw and br are the
		// smallest hundred strictly above the measurement (the plan's §0.3
		// post-N2a numbers); gz is pinned at §0.3's 2,600 allowance. the fold
		// retires a second worker isolate — `webui-abi-sync-opfs.js` and its
		// 4,363 B stay on disk only until N3a drops their last consumer.
		// re-pinned 2026-12-23 (WA-HR2-r-fix): `rebuild` stamps `at` from
		// `file.lastModified` (seeding the touch clock) and deletes orphan
		// `*.bin.tmp` files, and a put whose access handle rejects removes its
		// temp file; measured 7,758 raw / 2,422 gz / 2,165 br. every ceiling is
		// the smallest hundred strictly above its measurement — 7,800 / 2,500 /
		// 2,200.
		// re-pinned 2026-12-23 (WA-21, WA-HR3 L1 headroom policy): measured 7,758 raw /
		// 2,422 gz / 2,165 br -> headroomPin 7,900 (+142) / 2,600 (+178) / 2,300 (+135).
		// re-pinned 2026-12-23 (WA-23-fix): `renameTemp` makes the temp→target move
		// cross-engine (WebKit 26.5's `FileSystemFileHandle.move` only takes the
		// two-argument `move(directory, name)` form; one-arg throws TypeError). measured
		// 8,245 raw / 2,547 gz / 2,281 br -> headroomPin 8,400 (+155) / 2,700 (+153) /
		// 2,400 (+119).
		Ceiling(surface: "worker", label: "webui-worker.js", raw: 8_400, gz: 2_700, br: 2_400, measuredRaw: 8_245, measuredGz: 2_547, measuredBr: 2_281),
		// d21's development hud: fetched only by an engine whose runtime config
		// sets `devHUD`, so it is never part of a production page's bytes or
		// requests. measured on this tree: 11,226 raw / 3,478 gz / 3,042 br —
		// the smallest hundred strictly above each measurement.
		// re-pinned 2026-12-08 (N4b): the hud gained the `dev-reload` listener —
		// one line on `document` that reloads the page when `dev watch`
		// broadcasts the frame. measured 11,306 raw / 3,517 gz / 3,065 br; the
		// ceiling moves to 11,500 (the brief's ceiling for this slice) so the
		// next dev-only line has a hundred bytes of room. the matching engine
		// change is a *shrink*: the dispatcher's unknown-type arm now re-emits
		// the frame on `document` under its own type instead of logging it, 28
		// raw bytes less than before (144,698 / 31,584 / 27,030, all three pins
		// held). the aggregate moves 360,255 → 360,307, keeping 593 B of the
		// 645 B of raw headroom the boundary had. `0 B` of the hud still
		// reaches a production page.
		// re-pinned 2026-12-24 (round 2, D-B5-2): the served measurement is
		// 8,754 raw / 3,192 gz / 2,822 br (the old pin tracked the 11,306 B
		// source file) -> headroomPin 8,900 / 3,300 / 3,000.
		Ceiling(surface: "devHUD", label: "webui-dev-hud.js", raw: 8_900, gz: 3_300, br: 3_000, measuredRaw: 8_754, measuredGz: 3_192, measuredBr: 2_822),
	]

	/// the Hard JS Boundary's aggregate ratchet (Charter rule 4): the WHOLE shipped js
	/// — the seven JS surfaces + the non-retired client modules + the passkeys asset +
	/// the shard installer overhead. WA-HR3 M1 measured the old 7-surface-only fold
	/// (206,669 raw / 50,104 br) hiding 30.7% of the shipped js; the whole-js fold at
	/// HEAD f0e7a70 is:
	///   surfaces       206,669 raw / 57,030 gz / 50,104 br  (7 rows)
	///   client modules  86,042 raw / 24,301 gz / 21,460 br  (7 live modules)
	///   passkeys         5,583 raw /  1,862 gz /  1,594 br  (served == source, M4)
	///   installer          508 raw /    221 gz /    171 br
	///   fold           298,802 raw / 83,414 gz / 73,329 br  (15 members + installer)
	/// the ceilings are `headroomPin` of that fold: raw 301,800 (+2,998), br 74,100
	/// (+771). the old 363,700 / 73,300 pair was the seven-surface arithmetic.
	/// re-measured 2026-12-23 (WA-23-fix, the worker's cross-engine `renameTemp`):
	/// fold 299,289 raw / 83,539 gz / 73,445 br -> headroomPin 302,300 (+3,011) /
	/// 74,200 (+755).
	/// re-measured 2026-12-24 (round 2, D-C5-fix, the kernel's shard fallback link):
	/// fold 299,708 raw / 83,663 gz / 73,585 br -> headroomPin 302,800 (+3,092) /
	/// 74,400 (+815).
	/// re-measured 2026-12-24 (round 2, D-C9-fix, the kernel's fallback-link hoist
	/// to document.head): fold 300,654 raw / 83,863 gz / 73,772 br -> headroomPin
	/// 303,700 (+3,046) / 84,800 (+937 gz) / 74,600 (+828).
	/// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN — the upload shard's
	/// custom-header forwarding): fold 301,340 raw / 84,040 gz / 73,906 br ->
	/// headroomPin 304,400 (+3,060) / 84,900 (+860 gz) / 74,700 (+794).
	/// re-measured 2026-12-28 (14.1.1 ws scheme fix — the kernel's https wss
	/// default and guarded WebSocket constructor): fold 301,461 raw / 84,079 gz /
	/// 73,929 br -> headroomPin 304,500 (+3,039) / 85,000 (+921 gz) / 74,700 (+771).
	/// re-measured 2026-12-29 (14.2.0 ios resume — the kernel's `visibilitychange`/
	/// `pageshow` fast reconnect, 4 s resume-pong deadline and
	/// `reloadWhenServerReachable`): fold 303,623 raw / 84,677 gz / 74,435 br ->
	/// headroomPin 306,700 (+3,077) / 85,600 (+923 gz) / 75,200 (+765).
	static let jsAggregateRaw = 306_700
	static let jsAggregateGzip = 85_600
	static let jsAggregateBrotli = 75_200
	/// the measured whole-js fold the three aggregate ceilings are `headroomPin` of
	/// (D-B5-5: the row-policy check compares the pinned columns against it; D-B5-6
	/// added the gzip column's ceiling and breach path).
	static let jsAggregateMeasured = (raw: 303_623, gz: 84_677, br: 74_435)
	/// the fold's member count: 7 surfaces + 7 non-retired client modules + passkeys.
	static let jsAggregateMembers = 15
	/// the shard installer's overhead (`KernelFreeze.installerOverhead*`), held here so
	/// the fold cannot drop it silently; the manifest's `shardInstaller` row is held to
	/// the same three numbers.
	static let jsInstallerOverhead = (raw: 508, gz: 221, br: 171)
	/// the one javascript asset outside `designer/assets/`: its embed manifest carries
	/// no `minify` flag, so it ships as its source bytes (WA-HR3 M4).
	static let passkeysSource = "Sources/WebUIAuth/Assets/passkeys.js"
	static let passkeysType = "PasskeysJS"
	static let jsAggregateSurfaces: Set<String> = [
		"kernel", "anchorFallback", "shell", "worker", "surface", "link", "devHUD",
	]

	/// WA-HR3 L1 headroom policy: a ceiling is the smallest hundred at or above
	/// `max(measured + 100, ceil(1% of measured))` — never a one-token window (the old
	/// "smallest hundred strictly above" rule left ~1..99 B of headroom on every row).
	static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	/// the whole-js fold accumulator: each member adds its raw/gz/br; a member without
	/// a compressed size is counted as missing so the aggregate can refuse it in strict
	/// mode instead of degrading its verdict to `n/a` (WA-HR3 M5).
	struct JsFold {
		var raw = 0
		var gz = 0
		var br = 0
		var members = 0
		var gzMissing = 0
		var brMissing = 0
		mutating func add(raw: Int, gz: Int?, br: Int?) {
			self.raw += raw
			members += 1
			if let gz { self.gz += gz } else { gzMissing += 1 }
			if let br { self.br += br } else { brMissing += 1 }
		}
	}

	/// per-client-module ceilings (C2 G7): the eleven generated client
	/// fragments `WebUIClientModules.fragments` carries, served as content-
	/// addressed shards (`/__assets/client.<tag>.js`). measured on this tree
	/// 2026-12-24 (round 2, D-B5-1) from `served.clientModules` (raw / gz / br):
	///   a11y-ext   5,583 / 1,964 / 1,733    islands   41,361 / 9,440 / 8,496
	///   dnd        1,755 /   724 /   600    selection  5,068 / 1,642 / 1,377
	///   extensions 12,774 / 3,932 / 3,487   split      4,160 / 1,361 / 1,178
	///   upload    15,341 / 5,238 / 4,589
	/// (the four retired rows — anchor, filter, forms, table — ship zero bytes
	/// and keep an explicit zero ceiling so the fragment cannot reappear.)
	/// every live ceiling is `headroomPin` of its measurement (WA-HR3 L1: the
	/// smallest hundred at or above max(measured + 100, ceil(1% of measured)));
	/// D-B5-5's row-policy check enforces the equality for every row.
	/// the six rows below were re-pinned 2026-12-24 (round 2, D-B5-1) from the
	/// stale base-1aade53 pins to the served measurements -> headroomPin:
	///   a11y-ext 5,700 / 2,100 / 1,900; dnd 1,900 / 900 / 700;
	///   extensions 13,000 / 4,100 / 3,600; selection 5,200 / 1,800 / 1,500;
	///   split 4,300 / 1,500 / 1,300; upload 15,500 / 5,400 / 4,700.
	/// re-pinned 2026-12-22 (C4-K-fix): the islands driver gained the feature
	/// channel read (`webui_bundle_info` member `channels` → `mod.featureChannels`),
	/// the channel-16 action delivery (`islandDeliverFeatureAction`) and the boot
	/// frame tick (`islandBootFeatureFrame`); measured 38,212 raw / 9,018 gz /
	/// 8,130 br — raw and gz hold, brotli moves to the smallest hundred strictly
	/// above (8,200).
	/// re-pinned 2026-12-23 (C6-B): re-measured 38,212 raw / 9,018 gz / 8,130 br
	/// at HEAD d63cb23; every ceiling is the smallest hundred strictly above its
	/// measurement — the islands raw ceiling moves 43,300 -> 38,300 (43,300 was
	/// the base-1aade53 43,279 measurement), gz 9,100 and br 8,200 hold. the
	/// other rows keep their base-1aade53 measurements and ceilings.
	/// re-pinned 2026-12-23 (WA-HR2-fix): the islands driver gained the region
	/// scope for dom_apply (`islandRegionRoots` + the ceiling checks before and
	/// after `webui_alloc` in `islandLinkSink` / `deliverBinaryToKernels`), the
	/// inbound frame cap and the `islandRange` pointer guard; measured 41,235 raw
	/// / 9,407 gz / 8,469 br. every ceiling is the smallest hundred strictly
	/// above its measurement — 41,300 / 9,500 / 8,500.
	/// re-pinned 2026-12-23 (WA-HR2-r-fix): `islandLinkSink` caps channel 9 at
	/// 1 MiB and local 10/11/12 at the 64 MiB ceiling, and `islandRegionRoots`
	/// keeps only `data-webui-island-state="mounted"` regions; measured 41,361
	/// raw / 9,440 gz / 8,496 br. the raw ceiling moves to the smallest hundred
	/// strictly above its measurement — 41,400; gz 9,500 and br 8,500 hold.
	/// re-pinned 2026-12-23 (WA-21, WA-HR3 L1 headroom policy): 41,400 left 39 B raw
	/// and 8,500 left 4 B br; measured 41,361 raw / 9,440 gz / 8,496 br ->
	/// headroomPin 41,800 (+439) / 9,600 (+160) / 8,600 (+104).
	static let clientModuleCeilings: [ClientModuleCeiling] = [
		ClientModuleCeiling(name: "a11y-ext", raw: 5_700, gz: 2_100, br: 1_900, measuredRaw: 5_583, measuredGz: 1_964, measuredBr: 1_733),
		// retired 2026-12-23 (WA-12): the anchor shard is deleted; the row stays
		// as an explicit zero so the fragment cannot reappear silently (the
		// frozen `webui-anchor-fallback.js` is the anchorFallback surface row).
		ClientModuleCeiling(name: "anchor", raw: 0, gz: 0, br: 0, measuredRaw: 0, measuredGz: 0, measuredBr: 0),
		ClientModuleCeiling(name: "dnd", raw: 1_900, gz: 900, br: 700, measuredRaw: 1_755, measuredGz: 724, measuredBr: 600),
		ClientModuleCeiling(name: "extensions", raw: 13_000, gz: 4_100, br: 3_600, measuredRaw: 12_774, measuredGz: 3_932, measuredBr: 3_487),
		// retired 2026-12-23 (WA-15): the filter shard is deleted; the row stays
		// as an explicit zero so the fragment cannot reappear silently (the
		// server behaviour in Sources/WebUIServer/TableFilterBehaviour.swift owns
		// the filtering, the write-back and the panel open state).
		ClientModuleCeiling(name: "filter", raw: 0, gz: 0, br: 0, measuredRaw: 0, measuredGz: 0, measuredBr: 0),
		// retired 2026-12-23 (WA-16): the forms shard is deleted; the row stays
		// as an explicit zero so the fragment cannot reappear silently (the
		// server behaviour in Sources/WebUIServer/FormsBehaviour.swift owns
		// clear-on-submit, the inline-edit phases, the autogrow rows fallback
		// and the native drawer invoker).
		ClientModuleCeiling(name: "forms", raw: 0, gz: 0, br: 0, measuredRaw: 0, measuredGz: 0, measuredBr: 0),
		ClientModuleCeiling(name: "islands", raw: 41_800, gz: 9_600, br: 8_600, measuredRaw: 41_361, measuredGz: 9_440, measuredBr: 8_496),
		ClientModuleCeiling(name: "selection", raw: 5_200, gz: 1_800, br: 1_500, measuredRaw: 5_068, measuredGz: 1_642, measuredBr: 1_377),
		ClientModuleCeiling(name: "split", raw: 4_300, gz: 1_500, br: 1_300, measuredRaw: 4_160, measuredGz: 1_361, measuredBr: 1_178),
		// retired 2026-12-23 (WA-15): the table shard is deleted; the row stays
		// as an explicit zero so the fragment cannot reappear silently (the
		// server behaviour owns the sort and the row filter).
		ClientModuleCeiling(name: "table", raw: 0, gz: 0, br: 0, measuredRaw: 0, measuredGz: 0, measuredBr: 0),
		ClientModuleCeiling(name: "upload", raw: 15_800, gz: 5_500, br: 4_800, measuredRaw: 15_572, measuredGz: 5_310, measuredBr: 4_642),
	]

	// MARK: - the single-bundle (app bundle) ceiling

	/// the **single-bundle ceiling** — the wave-c ratified single-bundle ceiling
	/// (wave-d journal, "consuming wave c" 2; wave-c journal §1.10/§4.2): the
	/// measured-union ceiling for the 4-member slot-09 app bundle, 2,085,829 B
	/// separate → 1,346,331 B in one artifact (−35.5% raw). every Bundle artifact
	/// is judged by `min(per-artifact ceiling, singleBundleCeiling)`, so an app
	/// bundle cannot buy room past it with allowances; an island never takes the
	/// cap. mirrors `IslandBudgetModel.singleBundleCeiling` (pinned in
	/// `IslandBudgetPluginPinsTests`).
	static let singleBundleCeiling = 1_346_331

	/// the round bound the plan/journal quotes for the same ceiling (`~1.35 MB
	/// measured union`, wave-c journal §DX-2); the exact pin sits at or below it.
	static let singleBundleRoundBound = 1_350_000

	/// the slot-09 `SpecAppBundle` reproof (C5-C-fix, `d63cb23`): measured
	/// stripped 818,277 B / 300,257 B gz, 4 members (beam-curve, chart, load-step,
	/// section-spec), 1 first-load wasm fetch, −54.3% raw vs the 4 standalone
	/// artifacts at the current lib (1,792,232 B) and −60.8% vs the old-lib
	/// baseline (2,085,829 B). the reproof lives in the run dir
	/// (`scratch/C5-C/reproof`, `replies/C5-C-fix.json`) and is NOT re-buildable
	/// in-repo — there is no `SpecAppBundle` target in this package — so the row
	/// is pinned as constants with provenance and printed on every run.
	static let singleBundleReproofArtifact = "SpecAppBundle.wasm"
	static let singleBundleReproofMeasured = 818_277
	static let singleBundleReproofGzip = 300_257
	static let singleBundleReproofMembers = 4
	static let singleBundleReproofFetches = 1
	static let singleBundleReproofBefore = 1_792_232
	static let singleBundleBaseline = 2_085_829
	static let singleBundleReproofDeltaPercent = -54.3
	static let singleBundleReproofBaselineDeltaPercent = -60.8
}
