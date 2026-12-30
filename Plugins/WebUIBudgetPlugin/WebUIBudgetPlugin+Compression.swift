import Foundation
import PackagePlugin
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// directory entry names via POSIX `opendir`/`readdir`. the Foundation `contentsOfDirectory(at: URL,
/// includingPropertiesForKeys:)` form walks CFURL/CoreServices volume lookups that stall inside the
/// macOS command-plugin sandbox; plain entry names (no `URL`s, no `ResourceValues`) never take that path.
/// callers append names to a base URL themselves; `.` and `..` are filtered out.
func directoryEntryNames(_ path: String) -> [String] {
	guard let dir = opendir(path) else { return [] }
	defer { closedir(dir) }
	var names: [String] = []
	while let entry = readdir(dir) {
		var raw = entry.pointee.d_name
		let name = withUnsafeBytes(of: &raw) { bytes in
			String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
		}
		if name == "." || name == ".." { continue }
		names.append(name)
	}
	return names
}

/// POSIX `stat(2)` — the Foundation metadata APIs (`attributesOfItem(atPath:)`,
/// `resourceValues(forKeys:)`, `fileExists(atPath:)`) all reach CoreServices volume lookups
/// (`FileIDTreeGetAndLockVolumeEntryForDeviceID` → `connectToCoreServicesD`) that stall inside
/// the macOS command-plugin sandbox, so the budget reads size/mtime/existence through libc.
private func posixStat(_ path: String) -> stat? {
	var info = stat()
	return path.withCString { stat($0, &info) } == 0 ? info : nil
}

/// file byte count via `stat(2)`, or `nil` when the path is missing.
func posixFileSize(_ path: String) -> Int? {
	guard let info = posixStat(path) else { return nil }
	return Int(info.st_size)
}

/// file modification date via `stat(2)`, or `nil` when the path is missing.
func posixModificationDate(_ path: String) -> Date? {
	guard let info = posixStat(path) else { return nil }
	#if canImport(Darwin)
	let seconds = info.st_mtimespec.tv_sec
	let nanos = info.st_mtimespec.tv_nsec
	#else
	let seconds = info.st_mtim.tv_sec
	let nanos = info.st_mtim.tv_nsec
	#endif
	return Date(timeIntervalSince1970: TimeInterval(seconds) + Double(nanos) / 1_000_000_000)
}

/// existence via `stat(2)` — never Foundation's `fileExists`.
func posixFileExists(_ path: String) -> Bool {
	return posixStat(path) != nil
}


/// a shipped-surface budget breach is a gate failure, never a warning — the
/// numbers below are the reason "it is very fast" is a checked property rather

extension WebUIBudgetPlugin {
	/// ceilings carry roughly 5-15% headroom over the measured value: loose enough to
	/// absorb a copy edit, tight enough that a structural regression trips them. every
	/// number names the measurement it came from so the next person can tell drift from
	/// noise rather than guessing.
	///
	/// measured 2026-09-29 (post-compression), verified against a live WebUIExample and
	/// reported by the asset tool's manifest:
	///   engine  42,440 raw / 10,547 gz
	///   sheet  321,262 SERVED (minified) / 44,991 gz   [working file is 346,163]
	///   shell    1,514 raw /    554 gz
	///   island 164,447 stripped (WebUIValidateIsland)  [doc: "164 kb" — matches]
	///
	/// re-pinned 2026-09-30: the engine grew 1,678 raw bytes across three deliberate commits
	/// (client-owned theme switching, `on.afterPatch`/`on.ready`, `htmlAttributes` + the
	/// server-rendered scheme stop being stripped), tripping this gate — which is what it is
	/// for. measured 44,118 raw / 10,898 gz, so the gzip pin holds (the additions compress
	/// well: raw +4%, gz +3%) and only the raw ceiling moves.
	///
	/// re-pinned 2026-10-12: the engine grew to 58,372 raw / 14,022 gz served (measured
	/// from the asset tool's manifest on this tree) — the events-deck/continuum work landed
	/// after the 2026-09-30 pin and tripped this gate, which is what it is for (the dev
	/// lane's `0be8d23` records the same pattern as "trip #4"). the ceilings move to
	/// 63,000 / 15,200 (~8% headroom); sheet, shell and island hold unchanged:
	///   sheet  322,381 SERVED / 45,152 gz  (≤ 335,000 / 49,500)
	///   shell    1,514 raw   /    539 gz   (≤   1,700 /    650)
	///   island 164,705 stripped            (≤ 200,000)
	///
	/// the sheet's `raw` is the MINIFIED size, not the working file: the two differ by
	/// ~8% and a budget on the wrong number is a false sense of safety. this plugin
	/// learned that the hard way — its first pin was taken from the working file's gzip
	/// and failed immediately.
	///
	/// an earlier design doc quoted the sheet at "~40 kb gz" and 308,930 served bytes;
	/// measured are 44,991 gz and 321,262. those doc figures were stale.
	///
	/// the theming work (T8/T9) will add tokens and therefore grow the sheet, which should
	/// trip this gate and force a deliberate re-pin rather than a silent drift.
	///
	/// re-pinned 2026-11-06: the engine grew to 63,426 raw / 15,086 gz (fragment
	/// input-state scoping + `data-no-restore`, `b249bd7` — probe-tested in
	/// `designer/fragment-restore-probe.mjs`). the 2026-10-12 raw pin had shipped with
	/// only 12 bytes of headroom, so the next deliberate change was always going to trip
	/// it. ceilings move to 68,500 / 16,300 (~8% headroom again); sheet, shell and island
	/// hold unchanged.
	///
	/// re-pinned 2026-11-12 (S3, the behavior dispatch table — two assets):
	///
	/// the table cost 20,165 bytes and put the engine at 84,041 raw / 19,639 gz, i.e.
	/// 12,041 over the plan's 72,000 fork trigger and 4,041 over even the absolute
	/// 80,000 ceiling. §19.2's remedy — the interaction consequences move behind one
	/// fetch-once door — is what shipped: `designer/assets/webui-engine-ext.js` carries
	/// `data-reorder`, `data-copy` (+ the toast), `data-table-enhance` (+ its filter
	/// input), `data-skip-to`, `data-reltime`, `data-started`, `data-inline-edit`,
	/// `data-roving`, `data-scrollspy`, `data-autogrow`, `data-submit-on-enter`,
	/// `data-clear-on-submit`, `data-clamp`, with the helpers only they use and the
	/// document-level listeners and tickers they own. The patch-survival core —
	/// `data-follow`, `data-scroll-key`, `data-scroll-to`, `data-draft-id`,
	/// `data-focus-return`, `data-dismiss`, `data-preserve-open`, `data-theme-choice` —
	/// stays in the engine and applies before the first paint.
	///
	/// measured on this tree, from the asset tool's manifest (`served`):
	///   engine      72,649 raw / 17,196 gz   (≤ 74,500 / 18,600 — 1,851 raw headroom)
	///   engine-ext  14,118 raw /  3,762 gz   (≤ 14,700 /  3,950 —   582 raw headroom)
	///
	/// re-measured 2026-11-12 (S4, view wiring — ceilings hold, neither tripped):
	/// the engine's `data-scroll-to` binder gained the empty-value branch that
	/// reads the document top (+214 raw), and the extension gained
	/// `data-filter-list` (+526 raw: the region's input filters its
	/// `[role=option]`/`[role=menuitem]`/`.command-palette__item` items). both
	/// surfaces stay inside their S3 pins, so the pins do not move; the next
	/// deliberate change to either is what trips them.
	///
	/// re-pinned 2026-11-12 (S7, the upload transport):
	///
	/// the extension grew 7,544 raw / 1,716 gz — the engine's XHR transport,
	/// the tray it owns, the paste and `webkitGetAsEntry` directory inputs, and
	/// the typed `upload-complete` frame. measured on this tree, from the asset
	/// tool's manifest (`served`):
	///   engine      72,649 raw / 17,196 gz   (≤ 74,500 / 18,600 — unchanged: the
	///                                          transport reads the main asset's
	///                                          `RuntimeConfig.renderToken` and
	///                                          `wsClient.send` through its public
	///                                          `_getInstance()` door, so main did
	///                                          not grow a byte)
	///   engine-ext  23,199 raw /  5,861 gz   (≤ 23,200 /  5,900 — re-pinned:
	///                                          2.11.0's composed upload path +
	///                                          name template cost 1,320 raw)
	///   sheet      325,063 raw / 45,486 gz   (≤ 335,000 / 49,500 — hold: the
	///                                          tray's 11 rules cost 1,639 bytes and
	///                                          the existing ceiling still carries
	///                                          its ~3% headroom)
	///
	/// the arithmetic does not reach 72,000: the moved binders and helpers are 12,605
	/// bytes, the boot loader that fetches the extension is 1,1xx bytes of new code, and
	/// the engine's own scaffolding drops ~230 — so 84,041 − 12,605 + ~1,1xx ≈ 72,4xx.
	/// §19.2 priced the extension as "~50 internal lines" and did not carry that loader.
	/// `data-theme-choice`'s binder (137 bytes) stays with the theme prelude it calls:
	/// moving it would leave the extension reading a `press` seam main owns, i.e. a
	/// broken binder rather than a smaller engine. the 74,500 pin is measured +2 kb and
	/// still under the plan's 80,000 absolute ceiling.
	///
	/// re-pinned 2026-11-13 (the arc overlay-elimination program, Phase 4 — focus
	/// return by opener id + T26):
	///
	/// the engine gained the opener memo (a click, or `Enter`/`Space`, on a
	/// `[data-focus-return]` element records the id it names, keyed by the element's
	/// own id — strings only, so the record outlives the element), the removal pass
	/// that runs after `applyAll`/`syncFollow` and hands focus back when a recorded id
	/// no longer resolves (the "closed by a server round-trip" path, not Escape), and
	/// T26's one-condition fix: a focused `BUTTON` is no longer classified as form
	/// state for the `focus:<id>` branch, so a button replaced by its own region patch
	/// is restored by id like any other non-input. measured on this tree, from the
	/// asset tool's manifest (`served`):
	///   engine      75,707 raw / 17,691 gz   (was pinned 74,500 / 18,600; the raw
	///                                         ceiling carried 360 bytes of headroom,
	///                                         so this phase tripped it by design)
	///   engine-ext  23,199 raw /  5,861 gz   (≤ 23,200 / 5,900 — unchanged: this phase
	///                                         touches no extension binder)
	///   sheet      325,063 raw / 45,486 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// the ceilings move to the smallest hundred strictly above the measured value —
	/// 75,800 / 17,700 (93 raw bytes of headroom, never padded) — and stay under the
	/// journal's 80,000 absolute engine cap.
	///   engine      76,007 raw / 17,757 gz   (after the follow-up: the removal
	///                                         hook now runs for an empty-fragment
	///                                         removal, and the removal pass skips a
	///                                         reader who moved focus mid-round-trip)
	///
	/// re-pinned 2026-11-13 (same phase, follow-up commit): the two corrections above
	/// measured 76,007 / 17,757, so the ceilings move to 76,100 / 17,800 (93 raw bytes
	/// of headroom, never padded), still under the 80,000 absolute cap.
	///
	/// re-pinned 2026-11-13 (Phase 5A — the filter source and its write-back):
	///
	/// the extension gained the external-source lookup (`data-filter-list` as a selector
	/// or a bare id), the three-behavior write-back (`data-filter-insert`,
	/// `data-filter-template`, `data-filter-clear`), the selection path (a click, or
	/// `Enter` on a focused item, resolving a template against the item's trimmed text
	/// and writing it at the target's caret), and the combo's `data-open` state.
	/// measured on this tree, from the asset tool's manifest (`served`):
	///   engine      76,092 raw / 17,771 gz   (≤ 76,100 / 17,800 — holds: the one
	///                                         `closeLayer` branch is 85 bytes and the
	///                                         existing pin carried 93 of headroom, so
	///                                         8 bytes remain)
	///   engine-ext  26,232 raw /  6,433 gz   (was pinned 23,200 / 5,900; +3,033 raw:
	///                                         the source lookup, the three-behavior
	///                                         write-back and the panel's open state)
	///   sheet      325,123 raw / 45,495 gz   (≤ 335,000 / 49,500 — holds: the two
	///                                         `.combo__panel` lines cost 60 bytes)
	/// the ext ceilings move to the smallest hundred strictly above the measurement —
	/// 26,300 / 6,500 (68 raw bytes of headroom, never padded).
	///
	/// re-pinned 2026-11-13 (Phase 5B — the drawer's open state and the dismiss arming):
	///
	/// the engine gained the arming rule (`data-dismiss` registers only while its
	/// `data-open` holder is open: the layer registry, the single `data-open`
	/// MutationObserver, the drawer-root lookup that arms a rail panel, the
	/// unregister-on-close pass) and `closeLayer`'s ancestor branch. the extension
	/// gained the `data-drawer-toggle` binder (flip, panel focus with a
	/// `tabindex="-1"` fallback, focus return through the root's observer, the
	/// 860px guard). measured on this tree, from the asset tool's manifest (`served`):
	///   engine      78,456 raw / 18,255 gz   (was pinned 76,100 / 17,800; +2,364 raw
	///                                         and +484 gz: the arming pass is the
	///                                         engine's first registry mutation path)
	///   engine-ext  28,219 raw /  6,859 gz   (was pinned 26,300 / 6,500; +1,987 raw)
	///   sheet      325,766 raw / 45,622 gz   (≤ 335,000 / 49,500 — holds: the scrim
	///                                         rule and the 860px block cost 643 bytes)
	/// both raw ceilings move to the smallest hundred strictly above the measurement —
	/// 78,500 / 18,300 and 28,300 / 6,900 — and the engine stays under the journal's
	/// 80,000 absolute cap (1,500 bytes of raw headroom).
	///
	/// re-pinned 2026-11-13 (Phase 6 — the seeded draft and its precedence rule):
	///
	/// the engine gained `DraftSeed`'s client half: the capture-time draft memo (one
	/// query beside the follow loop, recording each `[data-draft-id]` element's
	/// identity by id) and the restore-time `syncDrafts()` pass. the pass runs after
	/// `applyAll`, `syncFollow` and the removal pass — i.e. after `replaceElement`'s
	/// `saveInputState` → `replaceChild` → `restoreInputState` has already written the
	/// old fragment's value over the new render — which is why the ordering is
	/// load-bearing: an identity change writes the seed (the server wins) and rewrites
	/// `webui-draft:<identity>`, while the same identity leaves the reader's keystrokes
	/// and the store alone. measured on this tree, from the asset tool's manifest
	/// (`served`):
	///   engine      79,587 raw / 18,446 gz   (was pinned 78,500 / 18,300; +1,131 raw
	///                                         and +191 gz)
	///   engine-ext  28,219 raw /  6,859 gz   (≤ 28,300 / 6,900 — unchanged: this phase
	///                                         touches no extension binder)
	///   sheet      325,766 raw / 45,622 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// both engine ceilings move to the smallest hundred strictly above the measurement —
	/// 79,600 / 18,500 (13 raw bytes of headroom, never padded) — and stay under the
	/// journal's 80,000 absolute engine cap (413 bytes of raw headroom).
	///
	/// re-pinned 2026-11-13 (Phase 7 — submit-on-enter modes and the IME rule):
	///
	/// the extension's submit binder gained the value-carrying modes and the IME
	/// guard: an early return on `isComposing`/`keyCode === 229`, the mode read,
	/// and the three branches (`plain` = Enter, `meta` = Meta/Ctrl+Enter, empty =
	/// the legacy single-line rule). the theme selected-state contract (Phase 8)
	/// is doc + probe only and adds no bytes. measured on this tree, from the
	/// asset tool's manifest (`served`):
	///   engine      79,587 raw / 18,446 gz   (≤ 79,600 / 18,500 — unchanged)
	///   engine-ext  28,558 raw /  6,935 gz   (was pinned 28,300 / 6,900; +339 raw
	///                                         and +76 gz)
	///   sheet      325,766 raw / 45,622 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// both extension ceilings move to the smallest hundred strictly above the
	/// measurement — 28,600 / 7,000 (42 raw bytes of headroom, never padded).
	///
	/// re-pinned 2026-11-14 (3.1.0 — the four behaviors a consumer's last client
	/// overlay needs):
	///
	/// the extension gained `FilterList(token:)`'s prefix-gated branch (the
	/// `prefix|source` split, the caret-token read with the end-of-field
	/// fallback, the gate that reconciles `data-open` on input/focus/selection
	/// changes, and the token-stripping write-back), the two focus binders
	/// (`data-focus-into`, `data-focus-on-appear`), the draft-store removal in
	/// `onDocSubmit`, and `data-copy`'s `<summary>` guard. the engine did not
	/// grow a byte: `onDocSubmit` lives in the extension, so the draft fix costs
	/// the main asset nothing. measured on this tree, from the asset tool's
	/// manifest (`served`):
	///   engine      79,587 raw / 18,446 gz   (≤ 79,600 / 18,500 — unchanged)
	///   engine-ext  31,027 raw /  7,362 gz   (was pinned 28,600 / 7,000;
	///                                         +2,469 raw / +427 gz)
	///   sheet      325,766 raw / 45,622 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// both extension ceilings move to the smallest hundred strictly above the
	/// measurement — 31,100 / 7,400 (73 raw / 38 gz of headroom, never padded).
	///
	/// re-pinned 2026-11-15 (3.1.1 — the five focus/roving/copy contracts):
	///
	/// the extension gained `rovingKids`' reachability filter (a kid inside a
	/// collapsed bucket is no longer a tab stop), `FocusInto`/`data-skip-to`'s
	/// intrinsic-focusability guard, and the token palette's keyboard half (the
	/// highlight, its `aria-activedescendant`, the arrow walk and the Enter
	/// that stops the submit); `data-copy` reports a refused write instead of
	/// claiming success. the engine gained `restoreModalFocus`'s declaration
	/// precedence (the id the close control names wins over the pre-dialog
	/// memory, which is the fallback) and keeps that memory until the overlay
	/// is actually gone. measured on this tree, from the asset tool's manifest
	/// (`served`):
	///   engine      80,120 raw / 18,534 gz   (was pinned 79,600 / 18,500;
	///                                         +533 raw / +88 gz)
	///   engine-ext  34,531 raw /  8,073 gz   (was pinned 31,100 / 7,400;
	///                                         +3,504 raw / +711 gz)
	///   sheet      325,798 raw / 45,635 gz   (≤ 335,000 / 49,500 — unchanged;
	///                                         +32 raw is the one added selector)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// both the engine's and the extension's ceilings move to the smallest
	/// hundred strictly above the measurement — 80,200 / 18,600 and
	/// 34,600 / 8,100 (80 raw / 66 gz and 69 raw / 27 gz of headroom).
	///
	/// re-pinned 2026-11-15 (3.2.0 L2 — the upload drag affordance):
	///
	/// the extension's upload binder paints `data-upload-active` while a drag
	/// is over a zone (a related-target-aware dragenter/dragleave depth, with
	/// drop and a document-level `dragend` clearing it); the main engine did
	/// not change. the sheet gained the one `[data-upload-active]` rule and
	/// its note. measured on this tree, from the asset tool's manifest
	/// (`served`):
	///   engine      80,120 raw / 18,534 gz   (≤ 80,200 / 18,600 — unchanged)
	///   engine-ext  35,408 raw /  8,256 gz   (was pinned 34,600 / 8,100;
	///                                         +877 raw / +183 gz)
	///   sheet      325,938 raw / 45,647 gz   (≤ 335,000 / 49,500 — unchanged;
	///                                         +140 raw is the rule and its note)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// the extension's ceilings move to the smallest hundred strictly above the
	/// measurement — 35,500 / 8,300 (92 raw / 44 gz of headroom).
	///
	/// re-pinned 2026-11-15 (3.2.0 L4 — the trigger toggle for a server-armed
	/// popover):
	///
	/// the extension closes a server-armed dismissible popover when its own
	/// trigger is clicked again, and suppresses that click so the consumer's
	/// one-render latch cannot re-arm: a capture-phase click on `document`
	/// resolves the activated control, matches it against the opener recorded
	/// on each open `[data-open][data-dismiss]` layer (a mutation observer
	/// attributes an open to the click that preceded it, by node, id or
	/// component id), then removes `data-open`, prevents the default and stops
	/// immediate propagation. Escape and the outside-click pass stay the
	/// engine's, a click on a different trigger is never swallowed, and a
	/// nested control carrying its own component id is never mistaken for the
	/// opener. the main engine did not change. measured on this tree, from the
	/// asset tool's manifest (`served`):
	///   engine      80,120 raw / 18,534 gz   (≤ 80,200 / 18,600 — unchanged)
	///   engine-ext  38,627 raw /  8,939 gz   (was pinned 35,500 / 8,300;
	///                                         +3,219 raw / +683 gz)
	///   sheet      325,938 raw / 45,647 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// the extension's ceilings move to the smallest hundred strictly above the
	/// measurement — 38,700 / 9,000 (73 raw / 61 gz of headroom).
	/// re-pinned 2026-11-30 (5.0 pre-run gate repair — a program allowance for the
	/// two planned engine slices):
	///
	/// the engine sat at 80,120 raw / 18,534 gz against 80,200 / 18,600 — 80 raw and
	/// 66 gz of headroom, so the next deliberate change was guaranteed to trip the
	/// gate twice: LP2 `C6` (~10 lines resolving the closest `[data-action]` inside a
	/// wired container) and LP6 `W4` (~25 lines routing `[data-island-action]` into
	/// `webui_dispatch_event`). neither slice text carried a re-pin, so the plan's
	/// `budget` gate was unsatisfiable as written.
	///
	/// this pin is a forward ALLOWANCE, not a measurement: the engine's own density is
	/// 33 B/line across 2,334 lines, and the island-hosting block — the closest existing
	/// analogue to the two additions — runs 42 B/line, so 35 planned lines price at
	/// ~1,470 B (2,940 B at double density). the allowance is 2,580 raw / 766 gz
	/// (82,700 / 19,300), i.e. the measured plan plus a long-line/integration margin,
	/// and every engine slice reports its actual delta against it. `W8` re-pins down to
	/// the smallest hundred strictly above the then-measured value, restoring the
	/// never-padded rule this comment documents.
	///
	/// re-pinned 2026-12-02 (`W8`): measured 82,603 raw / 18,900 gz after `W4`+`W6`.
	/// the raw pin stands at 82,700 (the smallest hundred strictly above — 97 B of
	/// headroom); gz tightens 19,300 → 19,000, which is the same rule applied to the
	/// gz measurement.
	///
	/// re-pinned 2026-12-02 (`U1`, `SelectionQuote`): the extension gained the
	/// `[data-selection-quote]` binder — a floating pill over a selection wholly
	/// inside a marked region, dispatching `{payload: <text>}` to that region's
	/// component. measured 43,676 raw / 9,979 gz, so both ceilings move to the
	/// smallest hundred strictly above (43,700 / 10,000 — 24 raw / 21 gz of
	/// headroom). the shipped file stays comment-free: the contract is
	/// `Documentation/BEHAVIOUR.md`'s row, never prose in the client bytes.
	///
	/// re-pinned 2026-12-06 (`D1` — keyed morph, surgical FragmentOps and client
	/// signal bindings):
	///
	/// the engine gained `FragmentOp` v2's client half: `morphElement` (a keyed
	/// child reconciliation with an O(n log n) LIS reorder, and atomic subtrees
	/// for `<video>`/`<canvas>`/`<audio>`/`<iframe>`/`<object>`/`<embed>`), the
	/// seven surgical ops (`setAttr`, `removeAttr`, `setStyle`, `toggleClass`,
	/// `setProp`, `reorder`, `remove`) carrying the same sanitizer guards the
	/// fragment path carries, and the four `data-bind-*` binders wired to the
	/// existing state store — a `State.set` updates bound nodes in place, with
	/// no fragment patch and no re-render. the state store's prototype guard was
	/// repaired in the same slice: the old `{ '__proto__': true }` deny list
	/// never became an own property (an object literal's `__proto__` key is a
	/// prototype setter), so the path reached `Object.prototype`; the deny list
	/// is an array and both maps are null-prototype now. measured on this tree,
	/// from the asset tool's manifest (`served`):
	///   engine      96,173 raw / 21,690 gz   (was pinned 82,700 / 19,000;
	///                                         +13,570 raw / +2,790 gz)
	///   engine-ext  43,676 raw /  9,979 gz   (≤ 43,700 / 10,000 — unchanged)
	///   sheet      325,938 raw / 45,647 gz   (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz   (≤   1,700 /    650 — unchanged)
	/// both ceilings move to the smallest hundred strictly above the measurement —
	/// 96,200 / 21,700 (27 raw / 10 gz of headroom).
	/// re-pinned 2026-12-06 (`D2` — modifier clicks, declarative keymap,
	/// multi-mime clipboard and cross-container drag):
	///
	/// the engine gained the synchronous keymap matcher (`platformIsMac`,
	/// `keymapMods`, `keymapMatch`) and the claim path that calls
	/// `preventDefault()` before queueing the frame, the click payload's
	/// modifier flags, and the keydown payload's `code`/`repeat`/`isComposing`.
	/// the extension gained the `ClipboardItem` multi-mime path and the
	/// `data-drag-source`/`data-drop-target` behaviours (drop line, edge
	/// auto-scroll, arrangement input). measured on this tree, from the asset
	/// tool's manifest (`served`):
	///   engine      100,322 raw / 22,571 gz   (was pinned 96,200 / 21,700;
	///                                          +4,122 raw / +871 gz)
	///   engine-ext   52,733 raw / 11,740 gz   (was pinned 43,700 / 10,000;
	///                                          +9,033 raw / +1,740 gz)
	///   sheet      325,938 raw / 45,647 gz    (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz    (≤   1,700 /    650 — unchanged)
	/// both ceilings move to the smallest hundred strictly above the
	/// measurement — 100,400 / 22,600 and 52,800 / 11,800.
	/// re-pinned 2026-12-06 (`D3` — client-side anchor positioning, Top-Layer
	/// overlays and zero-round-trip cascading menus):
	///
	/// the extension gained the anchor engine: the declared `data-anchor`
	/// resolver (CSS `anchor-name`/`position-anchor`/`position-area` with
	/// `flip-block`/`flip-inline` try-fallbacks, plus a JS flip/shift resolver
	/// and rAF scroll/resize tracking for the unsupported path), native
	/// `popover="manual"` Top-Layer promotion with an explicit positioned
	/// fallback, the click toggle (`data-overlay-trigger`) that suppresses the
	/// frame dispatch, the cursor context menu (`data-overlay-context`), the
	/// hover group (`data-overlay-hover`), cascading submenus with the safe
	/// triangle (`data-submenu-for`), and the menu keyboard contract
	/// (typeahead, arrows, Home/End, ArrowRight/ArrowLeft, Escape + focus
	/// return). measured on this tree, from the asset tool's manifest
	/// (`served`):
	///   engine      100,322 raw / 22,571 gz   (≤ 100,400 / 22,600 — unchanged)
	///   engine-ext   73,804 raw / 15,849 gz   (was pinned 52,800 / 11,800;
	///                                          +21,071 raw / +4,049 gz)
	///   sheet      325,938 raw / 45,647 gz    (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz    (≤   1,700 /    650 — unchanged)
	/// the extension's ceilings move to the smallest hundred strictly above the
	/// measurement — 73,900 / 15,900. the slice text's "~2.5 KB" was an
	/// estimate; the safe triangle, typeahead, two positioning paths and the
	/// three other entry points are more code than that, so the pin follows the
	/// measurement rather than the estimate.
	/// re-pinned 2026-12-06 (`D4` — split-view workspace shell, constrained
	/// perf tier and scoped wasm csp):
	///
	/// the engine gained the boot-time perf-tier decision (`deviceMemory <= 2 ||
	/// hardwareConcurrency <= 4` stamps `data-perf-tier="constrained"` on
	/// `<html>` before the body parses, exposed as `WebUIEngine.perfTier`). the
	/// extension gained the split-pane binder: pointer-capture drag, arrow-key
	/// resize (±16 px), Home/End to the constraints, double-click reset, the
	/// sash's collapse toggle and `localStorage` persistence. the sheet gained
	/// the split-view / dock / tab-bar / status-bar rules and the constrained
	/// tier's effect removals. measured on this tree, from the asset tool's
	/// manifest (`served`):
	///   engine      100,819 raw / 22,735 gz   (was pinned 100,400 / 22,600;
	///                                          +419 raw / +135 gz)
	///   engine-ext   79,009 raw / 16,875 gz   (was pinned 73,900 / 15,900;
	///                                          +5,109 raw / +975 gz)
	///   sheet      332,094 raw / 46,493 gz    (≤ 335,000 / 49,500 — unchanged:
	///                                          the new rules cost 6,156 raw)
	///   shell        1,514 raw /    539 gz    (≤   1,700 /    650 — unchanged)
	/// the two engine ceilings move to the smallest hundred strictly above the
	/// measurement — 100,900 / 22,800 and 79,100 / 16,900.
	/// re-pinned 2026-12-06 (`D6` — engine kernel host, BinaryDOMOp, trap
	/// recovery, morph-based island patches and the 8 MiB pre-grow removal):
	///
	/// the engine gained the capability-kernel host (`webui_boot`/`webui_frame`/
	/// `webui_event`/`webui_pump`/`webui_alloc`/`webui_free`/`webui_alloc_table`
	/// detection, the rAF frame loop, the frame-buffer resolution through
	/// `webui_frame_ptr` then the allocation table), the real host imports for
	/// `webui_core` (`now_ms`, `timer_after_ms`, `cancel_timer`, `dom_apply`) and
	/// `webui_dom` (`apply_ops`, `measure_rect`, `set_focus`, `set_cursor`), the
	/// BinaryDOMOp decoder/applier over the `FragmentOp` v2 vocabulary, the
	/// RuntimeError quarantine + re-instantiation path around every wasm entry,
	/// the 1–2 MiB start floor with the 64 MiB host ceiling (replacing the 8 MiB
	/// per-island pre-grow), and `islandPatch`'s move to the D1 morph machinery
	/// with contenteditable caret capture beside the existing input/textarea
	/// save/restore. measured on this tree, from the asset tool's manifest
	/// (`served`):
	///   engine      128,110 raw / 27,892 gz   (was pinned 100,900 / 22,800;
	///                                          +27,210 raw / +5,192 gz)
	///   engine-ext   79,009 raw / 16,875 gz   (≤ 79,100 / 16,900 — unchanged)
	///   sheet      332,094 raw / 46,493 gz    (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz    (≤   1,700 /    650 — unchanged)
	/// the engine's ceilings move to the smallest hundred strictly above the
	/// measurement — 128,200 / 27,900 (90 raw / 8 gz of headroom).
	/// re-pinned 2026-12-06 (`D9` — WUI2 binary framing, the engine's binary
	/// lane router and the `ws_send_binary`/`webui_io.send_binary` doors):
	///
	/// the engine gained `ws.binaryType = 'arraybuffer'`, the binary branch
	/// that precedes the json parse, `readWUI2Header` (a DataView read of the
	/// 16-byte big-endian header, no json), `deliverBinaryToKernels` (the
	/// frame bytes copied into a live kernel's linear memory through
	/// `webui_alloc` + `webui_event`), the presence/control/binary DOM events,
	/// `sendBinary` (header + payload → one arraybuffer frame), its offline
	/// queue, and the `webui_io.send_binary` host import. measured on this
	/// tree, from the asset tool's manifest (`served`):
	///   engine      135,609 raw / 29,434 gz   (was pinned 130,100 / 28,300;
	///                                          +5,509 raw / +1,542 gz)
	///   engine-ext   79,009 raw / 16,875 gz   (≤ 79,100 / 16,900 — unchanged)
	///   sheet      332,142 raw / 46,518 gz    (≤ 335,000 / 49,500 — unchanged)
	///   shell        1,514 raw /    539 gz    (≤   1,700 /    650 — unchanged)
	/// the engine's ceilings move to the smallest hundred strictly above the
	/// measurement — 135,700 / 29,500.
	/// re-pinned 2026-12-07 (`D12` — the offline sync shim, SW v2 and the
	/// canvalite collaboration layer):
	///
	/// the engine gained `loadSync` — the lazy door that fetches
	/// `webui-abi-sync.js` only for a page whose runtime names `.sync`/`.storage`
	/// or that carries a `[data-webui-sync]` region. the shell was replaced by
	/// service-worker v2 (a content-hashed precache manifest, a marker header
	/// and an install that verifies every entry's sha-256), so its pin moves.
	/// measured on this tree, from the asset tool's manifest (`served`):
	///   engine      136,526 raw / 29,578 gz   (was pinned 135,700 / 29,500)
	///   shell         4,434 raw /  1,331 gz   (was pinned   1,700 /    650)
	///   sync         36,011 raw /  8,482 gz   (new: the collaboration shim)
	///   syncOPFS      4,363 raw /  1,326 gz   (new: the OPFS writer worker)
	///   engine-ext   79,009 raw / 16,875 gz   (≤ 79,100 / 16,900 — unchanged)
	///   sheet       332,142 raw / 46,518 gz   (≤ 335,000 / 49,500 — unchanged)
	///   gfx          31,785 raw /  6,989 gz   (≤ 31,800 / 7,100 — unchanged)
	/// every ceiling is the smallest hundred strictly above the measurement.
	/// re-pinned 2026-12-07 (`D13` — the virtual list's recycled slot pool):
	///
	/// the extension gained `data-virtual-list` — the binder that recycles row
	/// shells on scroll (slot-keyed nodes reused, `data-virtual-index` and any
	/// `[data-virtual-label]` text updated in place) and maps the capped 15M-px
	/// sizer back to the full logical list. measured on this tree:
	///   engine-ext   82,603 raw / 17,738 gz   (was pinned 79,100 / 16,900;
	///                                          +3,594 raw / +863 gz)
	/// both ceilings move to the smallest hundred strictly above — 82,700 / 17,800.
	/// re-pinned 2026-12-07 (`D18` — chunked uploads and the file pickers):
	///
	/// the extension gained the resumable chunked uploader (`uploadChunked`, its
	/// `hashFile` sha-256 over the file, the pause/resume state, the retry and
	/// re-init path) and the File System Access doors (`data-webui-save`'s
	/// picker-then-fetch write through `createWritable`, `data-webui-open`'s
	/// picker-to-drop-zone handoff) with the anchor-download and file-input
	/// fallbacks. the engine did not change. measured on this tree:
	///   engine-ext   97,393 raw / 21,578 gz   (was pinned 82,700 / 17,800;
	///                                          +14,693 raw / +3,778 gz)
	/// both ceilings move to the smallest hundred strictly above — 97,400 / 21,600.
	/// re-pinned 2026-12-07 (`D20` — the sandboxed extension host):
	///
	/// the extension gained `createExtensionHost`: the `[data-webui-extension]`
	/// scanner, the sandbox-token refusal (no `allow-same-origin`, no top
	/// navigation, no popups), the opaque-origin hello assertion, the
	/// `MessageChannel` mint with a per-document id, the closed three-method
	/// allowlist (`readDocument`/`writeSelection`/`notify`), the bounded
	/// request/id/payload validation, cancellation with a reply, the per-slot
	/// denial counter and the `window.WebUIExtensions` stats door. the engine
	/// gained the public `sanitize` door (`WebUIEngine.sanitize`) so extension
	/// markup runs through the one fragment sanitizer rather than a second one.
	/// measured on this tree, from the asset tool's manifest (`served`):
	///   engine      148,715 raw / 32,107 gz   (was pinned 148,600 / 32,100;
	///                                          +115 raw / +14 gz)
	///   engine-ext  113,653 raw / 25,356 gz   (was pinned  97,400 / 21,600;
	///                                          +16,253 raw / +3,778 gz)
	/// the ceilings move to the smallest hundred strictly above — 148,800 /
	/// 32,200 and 113,700 / 25,400 — with brotli at 27,400 (measured 27,326)
	/// and 21,900 (measured 21,812).

	// MARK: - client module fragments (fallback measurement)

	/// the wrapped client module the asset tool generates for one feature file:
	/// strip the single leading `// attrs: …` line and wrap the body in the
	/// frozen module envelope. nil when the file is missing or malformed.
	static func wrappedClientFragment(name: String, assets: URL) -> String? {
		let url = assets
			.appendingPathComponent("engine")
			.appendingPathComponent("features")
			.appendingPathComponent("\(name).js")
		guard let data = FileManager.default.contents(atPath: url.path),
			  let source = String(data: data, encoding: .utf8),
			  let newline = source.firstIndex(of: "\n") else { return nil }
		let firstLine = String(source[source.startIndex..<newline])
		guard firstLine.hasPrefix("// attrs:") else { return nil }
		let body = String(source[source.index(after: newline)...])
		return "window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\n"
			+ "window.WebUIEngineExtModules[\"\(name)\"]=function(host){\n"
			+ body
			+ "\n};\n"
	}

	/// which compressor a fallback measurement runs.
	enum Compressor { case gzip, brotli }

	/// compressed size of an in-memory payload: write it to a temp file the
	/// existing gzip/brotli helpers can read, and remove it after.
	func compressedSize(of text: String, kind: Compressor) -> Int? {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-budget-\(UUID().uuidString).js")
		defer { try? FileManager.default.removeItem(at: url) }
		do {
			try text.write(to: url, atomically: true, encoding: .utf8)
		} catch {
			return nil
		}
		switch kind {
		case .gzip: return gzipSize(of: url)
		case .brotli: return brotliSize(of: url)
		}
	}
}
