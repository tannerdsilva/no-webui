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
private func directoryEntryNames(_ path: String) -> [String] {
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
private func posixFileSize(_ path: String) -> Int? {
    guard let info = posixStat(path) else { return nil }
    return Int(info.st_size)
}

/// file modification date via `stat(2)`, or `nil` when the path is missing.
private func posixModificationDate(_ path: String) -> Date? {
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
private func posixFileExists(_ path: String) -> Bool {
    return posixStat(path) != nil
}


/// a shipped-surface budget breach is a gate failure, never a warning — the
/// numbers below are the reason "it is very fast" is a checked property rather
/// than a memory (plan d12 / E2).
struct BudgetError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// one pinned ceiling for a shipped surface.
private struct Ceiling {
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
private struct ClientModuleCeiling {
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

@main
struct WebUIBudgetPlugin: CommandPlugin {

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
    /// `NEXT_ARCHITECTURE.md` §5 quotes the sheet at "~40 kb gz" and 308,930 served bytes;
    /// measured are 44,991 gz and 321,262. those doc figures are stale.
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
    private static let ceilings: [Ceiling] = [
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
        Ceiling(surface: "kernel", label: "webui-kernel.js", raw: 115_500, gz: 29_800, br: 25_900, measuredRaw: 114_343, measuredGz: 29_461, measuredBr: 25_601),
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
        Ceiling(surface: "sheet", label: "design-system.css", raw: 256_600, gz: 38_400, br: 30_800, measuredRaw: 254_041, measuredGz: 37_948, measuredBr: 30_420),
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
    private static let jsAggregateRaw = 304_500
    private static let jsAggregateGzip = 85_000
    private static let jsAggregateBrotli = 74_700
    /// the measured whole-js fold the three aggregate ceilings are `headroomPin` of
    /// (D-B5-5: the row-policy check compares the pinned columns against it; D-B5-6
    /// added the gzip column's ceiling and breach path).
    private static let jsAggregateMeasured = (raw: 301_461, gz: 84_079, br: 73_929)
    /// the fold's member count: 7 surfaces + 7 non-retired client modules + passkeys.
    private static let jsAggregateMembers = 15
    /// the shard installer's overhead (`KernelFreeze.installerOverhead*`), held here so
    /// the fold cannot drop it silently; the manifest's `shardInstaller` row is held to
    /// the same three numbers.
    private static let jsInstallerOverhead = (raw: 508, gz: 221, br: 171)
    /// the one javascript asset outside `designer/assets/`: its embed manifest carries
    /// no `minify` flag, so it ships as its source bytes (WA-HR3 M4).
    private static let passkeysSource = "Sources/WebUIAuth/Assets/passkeys.js"
    private static let passkeysType = "PasskeysJS"
    private static let jsAggregateSurfaces: Set<String> = [
        "kernel", "anchorFallback", "shell", "worker", "surface", "link", "devHUD",
    ]

    /// WA-HR3 L1 headroom policy: a ceiling is the smallest hundred at or above
    /// `max(measured + 100, ceil(1% of measured))` — never a one-token window (the old
    /// "smallest hundred strictly above" rule left ~1..99 B of headroom on every row).
    private static func headroomPin(_ measured: Int) -> Int {
        let floor = max(measured + 100, (measured * 101 + 99) / 100)
        return ((floor + 99) / 100) * 100
    }

    /// the whole-js fold accumulator: each member adds its raw/gz/br; a member without
    /// a compressed size is counted as missing so the aggregate can refuse it in strict
    /// mode instead of degrading its verdict to `n/a` (WA-HR3 M5).
    private struct JsFold {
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
    private static let clientModuleCeilings: [ClientModuleCeiling] = [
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
    /// the floor is the smallest island — the width probe, whose closure is the
    /// shared leaf/runtime plus the fixtures module and its own executable module,
    /// all pinned at 0 allowance. the floor *is* the definition: measured 310,652,
    /// ceiling `headroomPin(310,652)` (313,800, WA-HR3 L1), so the width probe's
    /// computed ceiling equals the floor.
    private static let islandFloorMeasured = 310_652
    private static let islandFloorCeiling = 313_800

    /// per-module allowances, re-pinned 2026-12-23 (WA-25, WA-HR3 L1) to
    /// `headroomPin` of each module's measured delta over the floor (310,652 B):
    /// the smallest hundred at or above max(delta + 100, ceil(1% of delta)). an
    /// artifact's computed ceiling is the floor ceiling plus the pins of the deduped
    /// closure modules (`islandBudget`).
    ///
    ///   module                        measured delta over the floor            pin
    ///   WebUIChartSpec                chart 649,305 − 310,652 = 338,653     342,100
    ///   WebUIWorkspaces               workspaces 614,740 − 310,652 = 304,088 307,200
    ///   WebUICanvaWorkspace           canva 513,923 − 310,652 = 203,271     205,400
    ///   WebUISignaturePad             signature 393,790 − 310,652 = 83,138  84,000
    ///   WebUICounterIsland            counter 354,565 − 310,652 = 43,913    44,400
    ///   WebUIValidateIsland           validate 353,145 − 310,652 = 42,493   43,000
    ///   WebUIEditorIsland             editor 650,610 − workspaces 614,740 = 35,870  36,300
    ///   the remaining closure modules carry a measured delta of 0 and stay in the
    ///   table so it is fail-closed: an unlisted closure module breaches naming it.
    ///   `WebUISmokeFeatures` (C6-B) is the smoke bundle's feature module: its bytes are
    ///   not separable from the one bundle artifact, so the row is 0 and the 478,800
    ///   override is what the gate judges the bundle by.
    private static let islandModuleAllowances: [String: Int] = [
        // chart 649,305 − floor 310,652 = 338,653 -> headroomPin
        "WebUIChartSpec": 342_100,
        // workspaces 614,740 − floor 310,652 = 304,088 -> headroomPin
        "WebUIWorkspaces": 307_200,
        // canva 513,923 − floor 310,652 = 203,271 -> headroomPin
        "WebUICanvaWorkspace": 205_400,
        // signature 393,790 − floor 310,652 = 83,138 -> headroomPin
        "WebUISignaturePad": 84_000,
        // counter 354,565 − floor 310,652 = 43,913 -> headroomPin
        "WebUICounterIsland": 44_400,
        // validate 353,145 − floor 310,652 = 42,493 -> headroomPin
        "WebUIValidateIsland": 43_000,
        // editor 650,610 − workspaces 614,740 = 35,870 (editor links WebUIWorkspaces,
        // whose allowance carries the rest of the delta) -> headroomPin
        "WebUIEditorIsland": 36_300,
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
    /// `WebUIChartIsland.wasm` — re-pinned 2026-12-05 (`C6`): the chart island now links the
    /// one unified engine (`WebUIChartSpec`: nine mark families, ticks/label formats, legend,
    /// screen-reader tables, the `WUI1` codec) instead of the 92-line toy renderer the 400,000
    /// pin was measured against. measured 675,862 stripped / 254,716 gz. the ceiling is not a
    /// design target — it is the runtime floor plus the engine: `WebUICounterIsland`, whose
    /// application code is a single counter, strips to 383,962 B, so the embedded runtime and
    /// island harness alone consume 96% of the old pin and no real chart engine could fit.
    /// set ~3.6% above the measured artifact, which still catches the build-mode regressions
    /// this gate exists for (one such regression once produced a 7,168,189 B island).
    private static let islandCeilings: [String: Int] = [
        // re-pinned 2026-12-23 (WA-25, WA-HR3 L1): measured 649,305 -> headroomPin 655,800 (+6,495).
        "WebUIChartIsland.wasm": 655_800,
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
        "WebUICounterIsland.wasm": 358_200,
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
        "WebUICanvaWorkspaceIsland.wasm": 519_100,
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
        "WebUIWorkspacesIsland.wasm": 620_900,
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
        "WebUIEditorIsland.wasm": 657_200,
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
        "WebUISignatureIsland.wasm": 397_800,
        // `WebUISmokeBundle.wasm` — the in-repo bundle fixture (C4-G, extended by
        // C4-K-fix): one artifact hosting counter, width-probe, validate and the
        // smoke DOM-action feature (union grant [domOps], closure modules
        // WebUIIslandFixtures: 0 and WebUISmokeFeatures: 0 — C6-B added the
        // feature module's allowance row so the closure reports no unknown
        // module, so the computed ceiling is floor-only 313,800 = floor 313,800 +
        // WebUIIslandFixtures 0 + WebUISmokeFeatures 0 while the artifact itself
        // is larger). measured 474,024 B stripped / 195,116 B gz at the
        // WA-HR2-fix rebuild (base HEAD); re-pinned 2026-12-23 (WA-25, WA-HR3 L1)
        // to headroomPin(474,041) = 478,800 (+4,759).
        "WebUISmokeBundle.wasm": 478_800,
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
    private static let singleBundleCeiling = 1_346_331

    /// the round bound the plan/journal quotes for the same ceiling (`~1.35 MB
    /// measured union`, wave-c journal §DX-2); the exact pin sits at or below it.
    private static let singleBundleRoundBound = 1_350_000

    /// the slot-09 `SpecAppBundle` reproof (C5-C-fix, `d63cb23`): measured
    /// stripped 818,277 B / 300,257 B gz, 4 members (beam-curve, chart, load-step,
    /// section-spec), 1 first-load wasm fetch, −54.3% raw vs the 4 standalone
    /// artifacts at the current lib (1,792,232 B) and −60.8% vs the old-lib
    /// baseline (2,085,829 B). the reproof lives in the run dir
    /// (`scratch/C5-C/reproof`, `replies/C5-C-fix.json`) and is NOT re-buildable
    /// in-repo — there is no `SpecAppBundle` target in this package — so the row
    /// is pinned as constants with provenance and printed on every run.
    private static let singleBundleReproofArtifact = "SpecAppBundle.wasm"
    private static let singleBundleReproofMeasured = 818_277
    private static let singleBundleReproofGzip = 300_257
    private static let singleBundleReproofMembers = 4
    private static let singleBundleReproofFetches = 1
    private static let singleBundleReproofBefore = 1_792_232
    private static let singleBundleBaseline = 2_085_829
    private static let singleBundleReproofDeltaPercent = -54.3
    private static let singleBundleReproofBaselineDeltaPercent = -60.8

    /// the budget of one artifact: the floor ceiling plus the allowances of the
    /// capability modules its closure declares (deduped), or the per-artifact override
    /// when one is pinned. `ceiling` is nil when a closure module has no allowance entry
    /// and no override covers the artifact — the fail-closed case the report names.
    private struct ArtifactBudget {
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
    private static func islandBudget(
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
    private static let builtInSharedModules: Set<String> = [
        "WebUIWire", "WebUIClientRuntime", "WebUICanvas", "WebUISync", "WebUIDesignSystemMacros",
    ]

    /// the package-root `webui-islands.json` shared modules (`schema: 1`), if present.
    /// a malformed file contributes nothing — the island plugin refuses it at build
    /// time, and an unknown module on the budget side still fails closed.
    private static func declaredSharedModules(in packageDir: URL) -> [String] {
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
    private static func declaredAllowances(in packageDir: URL) -> [String: Int] {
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
    private static func isProductTargetName(_ name: String) -> Bool {
        name.hasSuffix("Island") || name.hasSuffix("Bundle")
    }

    /// every module name reachable from `root` through `.target` and `.product`
    /// dependency edges. mirrors `WebUIIslandPlugin.moduleClosure(of:)`.
    private static func moduleClosure(of root: Target) -> Set<String> {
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
    private static func budgetClosureModules(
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

    // MARK: - the build root and the islands manifest (WA-HR3 HIGH 2 / M2 / M3)

    /// where the budget reads what it grades.
    ///
    /// `scratch` is the swiftpm scratch root (`--build-root` /
    /// `WEBUI_BUDGET_BUILD_ROOT`, default `<packageDir>/.build`; `--scratch-path` is
    /// swiftpm's own option and is not a budget-plugin flag, WA-HR3 L10): the build-tool
    /// plugin outputs (`AssetsManifest.json`, `EmbedReceipt.json`) live under its
    /// `plugins/outputs` tree, so a release gate that builds with
    /// `--scratch-path .build/release-gate` must pass that root or the budget grades a
    /// different build's numbers. the wasm-island plugin writes its record and artifacts
    /// to the canonical `<packageDir>/.build` regardless of the scratch path
    /// (`plugin wasm-island` ignores `--scratch-path` for its own outputs), so the island
    /// root is the package's own `.build`.
    private struct Roots {
        let packageDir: URL
        let scratch: URL
        var outputs: URL { scratch.appendingPathComponent("plugins").appendingPathComponent("outputs") }
        var islandRoot: URL { packageDir.appendingPathComponent(".build") }
        var islandDir: URL {
            islandRoot
                .appendingPathComponent("out")
                .appendingPathComponent("Products")
                .appendingPathComponent("Release-webassembly-wasm32")
        }
        var islandsManifest: URL {
            islandRoot.appendingPathComponent("wasm-islands").appendingPathComponent("IslandsManifest.json")
        }
    }

    /// one `islands[]`/`bundles[]` entry from `.build/wasm-islands/IslandsManifest.json`.
    private struct ManifestArtifact {
        let kind: String
        let name: String
        let product: String
        /// the recorded package-relative artifact path (held to the out dir, M3).
        let artifact: String
        let bytes: Int
        let members: [String]
    }

    /// the islands manifest's `islands[]` and `bundles[]`, read in full. an absent
    /// manifest yields empty lists and no error (the caller turns the absence into a
    /// breach when the package has Island/Bundle targets); a present-but-unreadable or
    /// malformed one yields an error string (fail-closed: its entries must not be
    /// silently dropped and the artifacts judged as islands).
    private static func islandsManifest(at url: URL) -> (islands: [ManifestArtifact], bundles: [ManifestArtifact], error: String?) {
        guard posixFileExists(url.path) else { return ([], [], nil) }
        guard let data = FileManager.default.contents(atPath: url.path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let schema = root["schema"] as? Int, schema >= 1, schema <= 2,
              let rawIslands = root["islands"] as? [[String: Any]]
        else {
            return ([], [], "IslandsManifest.json: unreadable or not a schema-1/2 manifest at \(url.path)")
        }
        func entries(_ raw: [[String: Any]], kind: String) -> (values: [ManifestArtifact], error: String?) {
            var values: [ManifestArtifact] = []
            for entry in raw {
                guard let product = entry["product"] as? String, !product.isEmpty,
                      let artifact = entry["artifact"] as? String, !artifact.isEmpty,
                      let bytes = entry["bytes"] as? Int
                else {
                    return ([], "IslandsManifest.json: a \(kind)s[] entry names no product/artifact/bytes")
                }
                values.append(ManifestArtifact(
                    kind: kind,
                    name: entry["name"] as? String ?? product,
                    product: product,
                    artifact: artifact,
                    bytes: bytes,
                    members: entry["members"] as? [String] ?? []
                ))
            }
            return (values, nil)
        }
        let islands = entries(rawIslands, kind: "island")
        if let error = islands.error { return ([], [], error) }
        guard schema >= 2 else { return (islands.values, [], nil) }
        guard let rawBundles = root["bundles"] as? [[String: Any]] else {
            return ([], [], "IslandsManifest.json: schema \(schema) carries no bundles[] array at \(url.path)")
        }
        let bundles = entries(rawBundles, kind: "bundle")
        if let error = bundles.error { return ([], [], error) }
        return (islands.values, bundles.values, nil)
    }

    /// the scope names `designer/assets/page-scopes.txt` declares — the build's shard
    /// vocabulary. the budget cannot import `WebUIBuild`'s `CSSScopeFile`, so it reads
    /// the same `name: class …` grammar: a top-level line that is neither blank nor a
    /// comment, split at its first colon.
    private static func pageScopeNames(in assets: URL) -> [String] {
        let url = assets.appendingPathComponent("page-scopes.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var names: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let first = line.first, first != "#", first != " ", first != "\t" else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            names.append(name)
        }
        return names
    }

    /// the capability name an island product derives (`WebUICanvaWorkspaceIsland` →
    /// `canva-workspace`) — mirrors `WebUIIslandPlugin.derivedName(for:suffix:)`, which
    /// the budget plugin cannot import (a separate executable target).
    private static func capabilityName(for product: String) -> String {
        var base = product
        if base.hasPrefix("WebUI") { base.removeFirst("WebUI".count) }
        if base.hasSuffix("Island") { base.removeLast("Island".count) }
        guard !base.isEmpty else { return product.lowercased() }
        let characters = Array(base)
        var output = ""
        for (index, character) in characters.enumerated() {
            if character.isUppercase, index > 0 {
                let previous = characters[index - 1]
                let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                    output.append("-")
                }
            }
            output.append(character.lowercased())
        }
        return output
    }

    /// artifacts the architecture has retired. if one is still on disk it is a stale
    /// build product, not a shipped surface — reported so nobody ships it by accident,
    /// but not a breach (it cannot ship: `.build/out` is gitignored).
    /// `NEXT_ARCHITECTURE.md` §3 records the monolith as dropped from the default path;
    /// this list is where that decision becomes operational.
    private static let retiredArtifacts: Set<String> = ["WebUIClient.wasm"]

    /// per-scope ceilings for the pruned sheets (D19). every shipped page scope
    /// gets its own row AND its own ceiling: an average over the blocks family
    /// would let one heavy page hide, which is the exact failure this section is
    /// for.
    ///
    /// measured 2026-12-07 on this tree, from the asset tool's manifest:
    /// the numbers include the BEM *family* closure: declaring `button` keeps
    /// `button--danger` and `button__icon`, because a mounted component (and a
    /// client-toggled state token) emits those without the page's markup naming
    /// them.
    ///
    ///   showcase            127,269 raw / 20,262 gz / 16,844 br  (453 classes)
    ///   blocks-index         26,925 / 6,019 / 5,210   (10 classes)
    ///   blocks-dashboard     36,815 / 7,542 / 6,532   (48)
    ///   blocks-login         27,908 / 6,174 / 5,346   (14)
    ///   blocks-signup        27,908 / 6,174 / 5,346   (20)
    ///   blocks-sidebar-*     34,560 / 7,077 / 6,165   (44)
    ///   blocks-patterns      33,813 / 7,019 / 6,095   (35)
    ///
    /// the showcase demos a third of the sheet, so it carries its own pin; every
    /// other page is pinned at the blocks family's largest measurement + ~8%.
    /// re-pinned 2026-12-18 (wave 2, W2-I24): the W2 dark/responsive and
    /// extraction churn moved the heaviest non-showcase shard (`blocks-dashboard`,
    /// 48 classes) to 39,450 raw / 7,604 gz / 6,586 br (base 1aade53, from the
    /// asset tool's manifest). the shared page pin moves to the smallest hundred
    /// strictly above the heaviest measurement.
    /// re-pinned 2026-12-21 (round 2, S-B15): the accent delta tokens + rules
    /// (`--color-success-on-accent` / `--color-danger-on-accent`,
    /// `.stat-card--accent .delta--up/down`) land in `blocks-dashboard` through
    /// the `stat` BEM family closure: measured 39,477 raw / 7,611 gz / 6,612 br.
    /// raw and gz stay under their pins; br moves to the next hundred (6,700,
    /// +1.5% headroom).
    /// re-pinned 2026-12-23 (round 2, WA-11b): the native popover/dialog rules
    /// (`[popover]` reset + `:popover-open` + `::backdrop`, the drawer's modal
    /// dialog rules) land in `blocks-dashboard` through its 48-class closure:
    /// measured 39,900 raw / 7,708 gz / 6,684 br. the shared page pin moves to
    /// the smallest hundred strictly above each heaviest measurement (raw
    /// 40,000, gz 7,800; br stays 6,700).
    /// re-pinned 2026-12-23 (round 2, WA-12): the css anchor positioning block
    /// (30 attribute-gated rules, kept by every shard because a class-less
    /// selector is always reachable) lands in every page shard; the heaviest
    /// (`blocks-dashboard`, 48 classes) measures 43,268 raw / 8,196 gz / 7,031
    /// br. the shared page pin moves to the smallest hundred strictly above each
    /// measurement — raw 43,300, gz 8,200, br 7,100.
    /// re-pinned 2026-12-23 (round 2, WA-16): the native autogrow css hook
    /// (`textarea[data-autogrow] { field-sizing: content }`) lands in the
    /// `blocks-dashboard` shard (it renders a textarea); measured 43,316 raw /
    /// 8,219 gz / 7,066 br. the shared page pin moves to the smallest hundred
    /// strictly above each measurement — raw 43,400, gz 8,300; br holds 7,100.
    /// re-pinned 2026-12-23 (round 2, WA-21, WA-HR3 L1 headroom policy): measured
    /// 43,213 raw / 8,193 gz / 7,014 br (blocks-dashboard) -> headroomPin 43,700
    /// (+487) / 8,300 (+107) / 7,200 (+186).
    /// re-pinned 2026-12-24 (round 2, D-C2): the whitespace-collapsing minifier
    /// shrinks every shard with the sheet. measured on this tree, from the asset
    /// tool's manifest: showcase 117,799 raw / 18,625 gz / 15,783 br; the heaviest
    /// non-showcase shard (`blocks-dashboard`, 48 classes) 40,184 raw / 7,838 gz /
    /// 6,795 br -> headroomPin (showcase) 119,000 / 18,900 / 16,000, headroomPin
    /// (page) 40,600 / 8,000 / 6,900.
    /// re-measured 2026-12-24 (round 2, D-C3): the dark-pass derivation and the
    /// duplicate-selector merge move no shard — `.tooltip-container` is in no
    /// scope's class closure, and the derived media pass is pruned by the same
    /// reachability test as its `[data-theme="dark"]` source. every row is the D-C2
    /// measurement unchanged; the pins hold.
    /// re-measured 2026-12-24 (round 2, D-C3-fix): the media block no longer ships
    /// the 56 component mirrors, so every shard that reaches a dark component rule
    /// shrinks: showcase 113,866 raw / 18,362 gz / 15,534 br; the heaviest
    /// non-showcase shard (`blocks-dashboard`, 48 classes) 39,543 raw / 7,787 gz /
    /// 6,726 br -> headroomPin (showcase) 115,100 / 18,600 / 15,700, headroomPin
    /// (page) 40,000 / 7,900 / 6,900. the measurements are carried beside the pins
    /// (D-B5-5) for the row-policy check and re-derived by
    /// `BudgetAggregateTests.servedSheetAndPageShardsReproduceThePins`.
    /// re-measured 2026-12-25 (round 2, D-FIX-H2 — the pruner's class-exact
    /// reachability, no BEM stem closure): every build-time page shard shrinks
    /// 17–25% because the prune keeps only the rules the scope's own classes
    /// name. showcase 93,107 raw / 15,422 gz / 13,235 br -> headroomPin 94,100 /
    /// 15,600 / 13,400. the heaviest non-showcase shard is now `blocks-patterns`
    /// by raw (28,879) and `blocks-sidebar-*` by gz/br (5,965 / 5,245): the
    /// carried measurement is the per-column maximum (28,879 raw / 5,965 gz /
    /// 5,245 br) -> headroomPin 29,200 / 6,100 / 5,400, and every page row stays
    /// under each column ceiling (blocks-dashboard 27,281 / 5,842 / 5,143).
    /// re-measured 2026-12-25 (round 2, D-FIX-H3 — the literal family table on
    /// the build-time page shards too): every page shard now carries the flat
    /// runtime classes and the keyed families whose witness its scope declares,
    /// so the page shards grow 4–10 KB. showcase 97,720 raw / 16,054 gz / 13,779
    /// br -> headroomPin 98,700 / 16,300 / 14,000. the heaviest non-showcase
    /// shard by raw is `blocks-sidebar-*` (37,561) and by gz/br `blocks-dashboard`
    /// (7,383 / 6,489): the carried measurement is the per-column maximum
    /// (37,561 raw / 7,383 gz / 6,489 br) -> headroomPin 38,000 / 7,500 / 6,600,
    /// and every page row stays under each column ceiling.
    /// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN): the app-shell sidebar
    /// classes moved showcase to 97,862 / 16,076 / 13,768 -> headroomPin 98,900 /
    /// 16,300 / 14,000, and the page maxima (blocks-sidebar-* raw,
    /// blocks-dashboard gz/br) to 37,703 / 7,404 / 6,509 -> 38,100 / 7,600 /
    /// 6,700.
    private static let showcaseShardMeasured = (raw: 97_862, gz: 16_076, br: 13_768)
    private static let pageShardMeasured = (raw: 37_703, gz: 7_404, br: 6_509)
    private static let showcaseShardCeiling = (raw: 98_900, gz: 16_300, br: 14_000)
    private static let pageShardCeiling = (raw: 38_100, gz: 7_600, br: 6_700)

    /// the ceiling that applies to one page shard, by scope name.
    private static func shardCeiling(for scope: String) -> (raw: Int, gz: Int, br: Int) {
        scope == "showcase" ? showcaseShardCeiling : pageShardCeiling
    }

    /// the consumer / declared shard row (D-C4/D-C6): the sheet a page that opted
    /// into `.styleSharding(.automatic)` links at render time.
    ///
    /// `WebUIAssetTool` prunes the build-time page shards that `AssetsManifest.json`
    /// records (`served.shards`). a render-time declaration is pruned in the process,
    /// memoised per class set and registered under its content address — it never
    /// reaches the manifest, so this row cannot be read from the manifest the way the
    /// page-shard rows are. its measured value is the representative blocks-dashboard
    /// measurement that `Tests/WebUITests/StyleShardingTests.swift` re-derives from
    /// the live render on every run (the render-time prune unions
    /// `HTMLClassValidator.engineClasses`, which is why it is heavier than the
    /// build-time `blocks-dashboard` row); a growth trips that test pin first and
    /// leaves this row breaching until the constant and its ceiling are re-pinned.
    ///
    /// the runtime ships no compressed twin — the framework compresses at build time
    /// by design, and a declared sheet has no build pass — so the row is raw-only and
    /// reports gzip/brotli `n/a` rather than inventing a compressed number.
    ///
    /// measured 2026-12-24 (round 2, D-C4 via StyleShardingTests, this tree):
    /// blocks-dashboard `.styleSharding(.automatic)` = 41,771 raw of the 252,661 full
    /// sheet (83.5% pruned, one `/__assets/css.<tag>` link, 0 fallbacks) -> headroomPin
    /// 42,200 (+429).
    /// re-pinned 2026-12-25 (round 2, D-FIX-G1 — the runtime-state class union):
    /// `DesignSystemAssets.runtimeStateClasses` (tr--selected, tr--expanded,
    /// empty-state, fill-slot, icon) joins every declared-sheet prune, so the
    /// representative shard carries the table's state rules and the zero-row
    /// empty state (the guard no longer ships the full-sheet fallback on the
    /// first select / expand / zero-row search). measured = 43,338 raw of the
    /// 252,661 full sheet (82.8% pruned, +1,567) -> headroomPin 43,800 (+462;
    /// the 1% term, 434 B, dominates the +100 B floor).
    /// re-measured 2026-12-25 (round 2, D-FIX-H2 — the class-exact pruner, the
    /// flat runtime-state table and the keyed `table`/`avatar-stack` families):
    /// the stem closure is gone, so the representative dashboard shard drops the
    /// whole BEM families its declaration cannot name and keeps only the classes
    /// it declares plus the explicit runtime-state table (the dashboard declares
    /// `table`, so it carries the keyed table family too).
    /// measured = 34,647 raw of the 252,661 full sheet (86.3% pruned) ->
    /// headroomPin 35,000 (+353; the 1% term, 347 B, dominates the +100 floor).
    /// re-measured 2026-12-25 (round 2, D-FIX-H3 — the literal family table):
    /// the flat set grows to 31 tokens (the inline-edit cycle and the accordion's
    /// appearances) and the dashboard's resting witnesses (card, chart, grid,
    /// num, stat, table) carry their keyed families, while the table family adds
    /// its literal prop variants. measured = 39,263 raw of the 252,661 full sheet
    /// (84.5% pruned) -> headroomPin 39,700 (+437; the 1% term, 393 B, dominates
    /// the +100 floor). the +4,616 delta over H2 is flat +2,004, keyed families
    /// +1,749 and table family growth +863.
    /// re-measured 2026-12-25 (round 2, D-FIX-H4 — the `.modal` native-dialog css
    /// rules): the consumer shard is unchanged at 39,263 raw (the dashboard
    /// declares no `.modal`), against the 252,767 full sheet (84.5% pruned).
    private static let consumerShardName = "consumer-shard"
    /// re-measured 2026-12-27 (14.1.0 API fit, G3-PIN): the sheet growth moved
    /// the representative dashboard shard 39,376 -> 39,405 -> headroomPin 39,800.
    private static let consumerShardMeasured = 39_405
    private static let consumerShardCeiling = 39_800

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
        "WebUIChartSpec": 338_653,
        "WebUIWorkspaces": 304_088,
        "WebUICanvaWorkspace": 203_271,
        "WebUISignaturePad": 83_138,
        "WebUICounterIsland": 43_913,
        "WebUIValidateIsland": 42_493,
        "WebUIEditorIsland": 35_870,
    ]

    /// the artifact measurements the override pins are `headroomPin` of (mirrors
    /// `IslandBudgetModel.measuredIslandsAtHead` + `measuredBundlesAtHead`).
    private static let islandMeasuredOverrides: [String: Int] = [
        "WebUIChartIsland.wasm": 649_305,
        "WebUICounterIsland.wasm": 354_565,
        "WebUICanvaWorkspaceIsland.wasm": 513_923,
        "WebUIWorkspacesIsland.wasm": 614_740,
        "WebUIEditorIsland.wasm": 650_610,
        "WebUISignatureIsland.wasm": 393_790,
        "WebUISmokeBundle.wasm": 474_024,
    ]

    /// the row-policy breaches: every measured row's pinned ceiling must equal
    /// `headroomPin(measured)`. called on every run; a drift is a breach naming the row.
    private static func rowPolicyBreaches() -> [String] {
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
    private static func consumerShardBreaches(raw: Int, ceiling: Int) -> [String] {
        var breaches: [String] = []
        if raw > ceiling {
            breaches.append("consumer shard \(consumerShardName): \(raw) raw bytes > \(ceiling) pinned")
        }
        if ceiling != headroomPin(raw) {
            breaches.append("consumer shard \(consumerShardName): ceiling \(ceiling) is not headroomPin(\(raw)) = \(headroomPin(raw)) — re-pin to the headroom policy")
        }
        return breaches
    }

    func performCommand(context: PluginContext, arguments: [String]) async throws {
        let packageDir = context.package.directoryURL
        let assets = packageDir
            .appendingPathComponent("designer")
            .appendingPathComponent("assets")

        // the build root (WA-HR3 HIGH 2 / L10): `--build-root` /
        // `WEBUI_BUDGET_BUILD_ROOT` name the swiftpm scratch the build wrote its plugin
        // outputs under; the release gate passes the scratch it built with and `--strict`.
        // `--scratch-path` is swiftpm's own option, not this plugin's: it is not accepted
        // here (a forwarded one throws as an unknown argument rather than silently
        // grading `<pkg>/.build`).
        var scratchArgument: String?
        var strict = ProcessInfo.processInfo.environment["WEBUI_BUDGET_STRICT"] == "1"
        var argumentIndex = 0
        while argumentIndex < arguments.count {
            let argument = arguments[argumentIndex]
            switch argument {
            case "--build-root":
                argumentIndex += 1
                guard argumentIndex < arguments.count, !arguments[argumentIndex].isEmpty else {
                    throw BudgetError("\(argument) needs a directory")
                }
                scratchArgument = arguments[argumentIndex]
            case "--strict":
                strict = true
            default:
                throw BudgetError("unknown budget argument '\(argument)' — usage: plugin budget [--build-root <dir>] [--strict]")
            }
            argumentIndex += 1
        }
        if let fromEnvironment = ProcessInfo.processInfo.environment["WEBUI_BUDGET_BUILD_ROOT"],
           !fromEnvironment.isEmpty, scratchArgument == nil {
            scratchArgument = fromEnvironment
        }
        let scratch: URL
        if let scratchArgument {
            scratch = scratchArgument.hasPrefix("/")
                ? URL(fileURLWithPath: scratchArgument).standardizedFileURL
                : packageDir.appendingPathComponent(scratchArgument).standardizedFileURL
        } else {
            scratch = packageDir.appendingPathComponent(".build").standardizedFileURL
        }
        let roots = Roots(packageDir: packageDir, scratch: scratch)

        let manifest = Self.servedManifest(roots: roots)
        var breaches: [String] = []
        breaches.append(contentsOf: Self.rowPolicyBreaches())
        if manifest == nil && strict {
            breaches.append("strict: no AssetsManifest.json under \(roots.outputs.path) — refusing to grade a build with no served manifest (check the build root: --build-root / WEBUI_BUDGET_BUILD_ROOT)")
        }
        var rows: [(String, String, Int, String, String, String, String)] = []
        var fold = JsFold()

        for ceiling in Self.ceilings {
            var raw: Int
            var gz: Int?
            var br: Int?
            var source: String

            if let served = manifest?.surfaces[ceiling.surface] {
                guard let servedRaw = served["raw"] else {
                    breaches.append("\(ceiling.surface): served row in AssetsManifest.json carries no raw byte count")
                    continue
                }
                raw = servedRaw
                gz = (served["gz"] ?? 0) > 0 ? served["gz"] : nil
                br = (served["br"] ?? 0) > 0 ? served["br"] : nil
                source = "served"
            } else {
                // no manifest yet (nothing built, or the tool predates it): measure the
                // working file. it is LARGER than what ships, so this is conservative —
                // and the row says so, because a proxy silently mistaken for the real
                // number is how the first pin went wrong.
                let url = assets.appendingPathComponent(ceiling.label)
                guard let data = FileManager.default.contents(atPath: url.path) else {
                    breaches.append("\(ceiling.label): missing at \(url.path)")
                    continue
                }
                raw = data.count
                gz = gzipSize(of: url)
                br = brotliSize(of: url)
                source = "working*"
            }
            // WA-HR3 M5: a pinned row with no compressed measurement must not silently
            // disable the compressed columns — strict mode breaches.
            if gz == nil || br == nil {
                let missing = [gz == nil ? "gz" : nil, br == nil ? "br" : nil].compactMap { $0 }
                if strict {
                    breaches.append("\(ceiling.surface): no \(missing.joined(separator: "/")) measurement — every pinned row carries gz and br in strict mode (M5)")
                }
            }

            if raw > ceiling.raw {
                breaches.append("\(ceiling.surface): \(raw) raw bytes > \(ceiling.raw) pinned")
            }
            var gzVerdict = "—"
            if let gz, let limit = ceiling.gz {
                gzVerdict = gz <= limit ? "ok" : "OVER"
                if gzVerdict == "OVER" {
                    breaches.append("\(ceiling.surface): \(gz) gzip bytes > \(limit) pinned")
                }
            }
            var brVerdict = "—"
            if let br, let limit = ceiling.br {
                brVerdict = br <= limit ? "ok" : "OVER"
                if brVerdict == "OVER" {
                    breaches.append("\(ceiling.surface): \(br) brotli bytes > \(limit) pinned")
                }
            }
            // the whole-js fold counts the seven JS surfaces, whether the row came
            // from the manifest or from the working file.
            if Self.jsAggregateSurfaces.contains(ceiling.surface) {
                fold.add(raw: raw, gz: gz, br: br)
            }
            let rawVerdict = raw <= ceiling.raw ? "ok" : "OVER"
            rows.append((
                ceiling.surface,
                "\(rawVerdict)/\(gzVerdict)/\(brVerdict)",
                raw,
                gz.map(String.init) ?? "n/a",
                br.map(String.init) ?? "n/a",
                source,
                "raw≤\(ceiling.raw) gz≤\(ceiling.gz.map(String.init) ?? "-") br≤\(ceiling.br.map(String.init) ?? "-")"
            ))
        }

        // per-client-module rows (C2 G7): the generated client fragments the server
        // serves as content-addressed shards. each carries its own ceiling so one heavy
        // module cannot hide inside a family average. the pinned table is the ceiling
        // vocabulary; the manifest's `clientModules` keys are the shipped set — a key
        // with no pinned row breaches (WA-HR3 L2) and a live pinned module missing from
        // the manifest breaches (M2).
        var clientRows: [(String, String, Int, String, String, String, String)] = []
        if let manifest {
            let recorded = Set(manifest.clientModules.keys)
            for name in recorded.sorted() where !Self.clientModuleCeilings.contains(where: { $0.name == name }) {
                breaches.append("client module \(name): in AssetsManifest.json clientModules with no pinned ceiling row")
            }
            for ceiling in Self.clientModuleCeilings where ceiling.raw > 0 && !recorded.contains(ceiling.name) {
                breaches.append("client module \(ceiling.name): live module missing from AssetsManifest.json clientModules")
            }
            for name in manifest.retiredModules where !name.isEmpty {
                breaches.append("client module \(name): reported retired but the build still emitted it")
            }
        }
        for ceiling in Self.clientModuleCeilings {
            var raw: Int
            var gz: Int?
            var br: Int?
            var source: String
            if let served = manifest?.clientModules[ceiling.name] {
                guard let servedRaw = served["raw"] else {
                    breaches.append("client module \(ceiling.name): served row carries no raw byte count")
                    continue
                }
                raw = servedRaw
                gz = (served["gz"] ?? 0) > 0 ? served["gz"] : nil
                br = (served["br"] ?? 0) > 0 ? served["br"] : nil
                source = "served"
                if gz == nil || br == nil {
                    let missing = [gz == nil ? "gz" : nil, br == nil ? "br" : nil].compactMap { $0 }
                    if strict {
                        breaches.append("client module \(ceiling.name): no \(missing.joined(separator: "/")) measurement (M5)")
                    }
                }
            } else if ceiling.raw == 0 {
                // a retired module row (zero ceiling): the fragment file is gone
                // and the manifest omits it — zero bytes is the pinned state
                // (WA-12 retired the anchor shard this way).
                raw = 0
                gz = nil
                br = nil
                source = "retired"
            } else if let wrapped = Self.wrappedClientFragment(name: ceiling.name, assets: assets) {
                // the manifest is absent: measure the wrapped fragment the tool
                // would generate (strip the `// attrs:` line, apply the envelope).
                raw = wrapped.utf8.count
                gz = compressedSize(of: wrapped, kind: .gzip)
                br = compressedSize(of: wrapped, kind: .brotli)
                source = "wrapped*"
            } else {
                breaches.append("client module \(ceiling.name): missing at \(assets.appendingPathComponent("engine/features/\(ceiling.name).js").path)")
                continue
            }
            let rawVerdict = raw <= ceiling.raw ? "ok" : "OVER"
            if rawVerdict == "OVER" {
                breaches.append("client module \(ceiling.name): \(raw) raw bytes > \(ceiling.raw) pinned")
            }
            var gzVerdict = "—"
            if let gz, let limit = ceiling.gz {
                gzVerdict = gz <= limit ? "ok" : "OVER"
                if gzVerdict == "OVER" {
                    breaches.append("client module \(ceiling.name): \(gz) gzip bytes > \(limit) pinned")
                }
            }
            var brVerdict = "—"
            if let br, let limit = ceiling.br {
                brVerdict = br <= limit ? "ok" : "OVER"
                if brVerdict == "OVER" {
                    breaches.append("client module \(ceiling.name): \(br) brotli bytes > \(limit) pinned")
                }
            }
            // the whole-js fold counts the non-retired modules (a retired zero row
            // carries no bytes and is not a member).
            if ceiling.raw > 0 {
                fold.add(raw: raw, gz: gz, br: br)
            }
            clientRows.append((
                "client:\(ceiling.name)",
                "\(rawVerdict)/\(gzVerdict)/\(brVerdict)",
                raw,
                gz.map(String.init) ?? "n/a",
                br.map(String.init) ?? "n/a",
                source,
                "raw≤\(ceiling.raw) gz≤\(ceiling.gz.map(String.init) ?? "-") br≤\(ceiling.br.map(String.init) ?? "-")"
            ))
        }

        // the passkeys asset (WA-HR3 M4): its embed manifest carries no `minify` flag, so
        // the served bytes ARE its source bytes. the budget measures the source and holds
        // the embed receipt to it — a receipt whose raw/gz disagree means the
        // served-vs-source contract moved and the fold (and KernelFreeze) must re-pin.
        var passkeys: (raw: Int, gz: Int?, br: Int?)? = nil
        let passkeysURL = packageDir.appendingPathComponent(Self.passkeysSource)
        if let data = FileManager.default.contents(atPath: passkeysURL.path) {
            passkeys = (raw: data.count, gz: gzipSize(of: passkeysURL), br: brotliSize(of: passkeysURL))
            fold.add(raw: data.count, gz: passkeys?.gz, br: passkeys?.br)
        } else {
            breaches.append("\(Self.passkeysSource): missing at \(passkeysURL.path)")
        }

        // the whole-js aggregate: the Hard JS Boundary's whole-surface ratchet. a file
        // inside its own row still trips this one, which is the point. the fold is the 7
        // surfaces + the non-retired client modules + passkeys + the shard installer
        // overhead (WA-HR3 M1); a missing member or a member without a compressed
        // measurement is a breach in strict mode rather than a quietly smaller fold or a
        // `n/a` verdict (M5).
        //
        // WA-HR3 L11: the non-strict quick path never stays silent about what it skipped —
        // each skipped check appends a loud STALE/N-A note the report prints.
        var nonStrictNotes: [String] = []
        if !strict {
            nonStrictNotes.append("STALE-NOT-CHECKED: staleness (a manifest input newer than AssetsManifest.json, a deleted source, a shard-set mismatch) is only checked in strict mode — pass --strict")
        }
        var installer = Self.jsInstallerOverhead
        if let recorded = manifest?.installer {
            if recorded["raw"] != Self.jsInstallerOverhead.raw
                || recorded["gz"] != Self.jsInstallerOverhead.gz
                || recorded["br"] != Self.jsInstallerOverhead.br {
                breaches.append(
                    "js aggregate: AssetsManifest.json shardInstaller \(recorded["raw"] ?? 0)/\(recorded["gz"] ?? 0)/\(recorded["br"] ?? 0) != pinned \(Self.jsInstallerOverhead.raw)/\(Self.jsInstallerOverhead.gz)/\(Self.jsInstallerOverhead.br) — re-pin the fold"
                )
            }
            installer = (
                raw: recorded["raw"] ?? Self.jsInstallerOverhead.raw,
                gz: recorded["gz"] ?? Self.jsInstallerOverhead.gz,
                br: recorded["br"] ?? Self.jsInstallerOverhead.br
            )
        } else if strict {
            breaches.append("js aggregate: AssetsManifest.json carries no shardInstaller row — the installer overhead cannot be folded (rebuild)")
        } else {
            nonStrictNotes.append("N-A: AssetsManifest.json carries no shardInstaller row — folding the pinned \(Self.jsInstallerOverhead.raw)/\(Self.jsInstallerOverhead.gz)/\(Self.jsInstallerOverhead.br) instead (rebuild or run --strict)")
        }
        let aggregateRaw = fold.raw + installer.raw
        let aggregateGzip = fold.gz + installer.gz
        let aggregateBrotli = fold.br + installer.br
        if fold.members != Self.jsAggregateMembers {
            breaches.append(
                "js aggregate: \(fold.members) member(s) folded, expected \(Self.jsAggregateMembers) (7 surfaces + 7 client modules + passkeys)"
            )
        }
        if fold.gzMissing > 0 && strict {
            breaches.append("js aggregate: \(fold.gzMissing) member(s) carry no gzip measurement")
        } else if fold.gzMissing > 0 {
            nonStrictNotes.append("N-A: \(fold.gzMissing) member(s) carry no gzip measurement — the aggregate gzip column reads n/a (install gzip/brotli, rebuild or run --strict)")
        }
        if fold.brMissing > 0 && strict {
            breaches.append("js aggregate: \(fold.brMissing) member(s) carry no brotli measurement")
        } else if fold.brMissing > 0 {
            nonStrictNotes.append("N-A: \(fold.brMissing) member(s) carry no brotli measurement — the aggregate brotli column reads n/a (install gzip/brotli, rebuild or run --strict)")
        }
        let aggregateRawVerdict = aggregateRaw <= Self.jsAggregateRaw ? "ok" : "OVER"
        if aggregateRaw > Self.jsAggregateRaw {
            breaches.append(
                "js aggregate: \(fold.members) members + installer, \(aggregateRaw) raw bytes > \(Self.jsAggregateRaw) pinned"
            )
        }
        let aggregateGzipVerdict: String
        if fold.gzMissing > 0 {
            aggregateGzipVerdict = "n/a"
        } else if aggregateGzip <= Self.jsAggregateGzip {
            aggregateGzipVerdict = "ok"
        } else {
            aggregateGzipVerdict = "OVER"
            breaches.append(
                "js aggregate: \(fold.members) members + installer, \(aggregateGzip) gzip bytes > \(Self.jsAggregateGzip) pinned"
            )
        }
        let aggregateBrotliVerdict: String
        if fold.brMissing > 0 {
            aggregateBrotliVerdict = "n/a"
        } else if aggregateBrotli <= Self.jsAggregateBrotli {
            aggregateBrotliVerdict = "ok"
        } else {
            aggregateBrotliVerdict = "OVER"
            breaches.append(
                "js aggregate: \(aggregateBrotli) brotli bytes > \(Self.jsAggregateBrotli) pinned"
            )
        }
        rows.append((
            "js total",
            "\(aggregateRawVerdict)/\(aggregateGzipVerdict)/\(aggregateBrotliVerdict)",
            aggregateRaw,
            fold.gzMissing == 0 ? String(aggregateGzip) : "n/a",
            fold.brMissing == 0 ? String(aggregateBrotli) : "n/a",
            "whole-js",
            "\(fold.members) members + installer \(installer.raw) · raw≤\(Self.jsAggregateRaw) gz≤\(Self.jsAggregateGzip) br≤\(Self.jsAggregateBrotli)"
        ))

        // consumer manifests: one row per entry the embed plugin declared, with the manifest's
        // own pins. a breach here is defense in depth — the build that produced the receipt
        // would already have failed — but the row is what makes a consumer's bytes visible
        // next to the framework's own. an unreadable/malformed receipt is a breach (M2),
        // not a silently dropped row.
        var consumerRows: [(String, String, Int, String, String, String, String)] = []
        var passkeysReceipt: (raw: Int, gz: Int)?
        let receiptFiles = Self.embedReceipts(roots: roots)
        if receiptFiles.isEmpty {
            breaches.append("no EmbedReceipt.json under \(roots.outputs.path) — expected at least the WebUIAuth passkeys receipt (build first, or pass --build-root <the scratch the build used>)")
        }
        for receiptFile in receiptFiles {
            guard
                let data = FileManager.default.contents(atPath: receiptFile.path),
                let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let embedded = root["embedded"] as? [[String: Any]]
            else {
                breaches.append("\(receiptFile.path): unreadable or malformed EmbedReceipt.json")
                continue
            }
            let manifestPath = root["manifest"] as? String ?? ""
            let label = manifestPath.isEmpty
                ? "webui-assets.json"
                : URL(fileURLWithPath: manifestPath).lastPathComponent
            for entry in embedded {
                guard let type = entry["type"] as? String, let raw = entry["raw"] as? Int else {
                    breaches.append("\(receiptFile.path): an embedded entry carries no type/raw")
                    continue
                }
                let gz = entry["gz"] as? Int ?? 0
                if type == Self.passkeysType { passkeysReceipt = (raw: raw, gz: gz) }
                var verdict = "ok"
                let rawCeiling = entry["ceilingBytes"] as? Int
                let gzipCeiling = entry["ceilingGzipBytes"] as? Int
                // D-B5-7: a receipt entry with no ceiling is fail-closed — every
                // embedded (receipt-emitting) asset must carry its raw pin; an
                // entry with a measured compressed twin must carry its gzip pin too.
                if let ceiling = rawCeiling {
                    if raw > ceiling {
                        verdict = "OVER"
                        breaches.append("\(label)/\(type): \(raw) raw bytes > \(ceiling) pinned")
                    }
                } else {
                    verdict = "OVER"
                    breaches.append("\(label)/\(type): embed receipt carries no ceilingBytes — every embedded asset must pin a raw ceiling (D-B5-7)")
                }
                if let ceiling = gzipCeiling {
                    if gz > ceiling {
                        verdict = "OVER"
                        breaches.append("\(label)/\(type): \(gz) gzip bytes > \(ceiling) pinned")
                    }
                } else if gz > 0 {
                    verdict = "OVER"
                    breaches.append("\(label)/\(type): embed receipt carries no ceilingGzipBytes — a compressed asset must pin a gzip ceiling (D-B5-7)")
                }
                let pinned = [
                    rawCeiling.map { "raw≤\($0)" },
                    gzipCeiling.map { "gz≤\($0)" },
                ].compactMap { $0 }.joined(separator: " ")
                consumerRows.append((
                    "\(label)/\(type)",
                    verdict,
                    raw,
                    gz > 0 ? String(gz) : "n/a",
                    "—",
                    "manifest",
                    pinned.isEmpty ? "unpinned" : pinned
                ))
            }
        }
        // the passkeys receipt must exist and agree with the measured source (M4).
        if let receipt = passkeysReceipt {
            if let passkeys {
                if receipt.raw != passkeys.raw {
                    breaches.append("\(Self.passkeysType): EmbedReceipt raw \(receipt.raw) != source \(passkeys.raw) — passkeys ships as its source bytes (M4); the embed minify contract moved and KernelFreeze/the fold must re-pin")
                }
                if receipt.gz > 0, let gz = passkeys.gz, receipt.gz != gz {
                    breaches.append("\(Self.passkeysType): EmbedReceipt gz \(receipt.gz) != source gz \(gz) — passkeys ships as its source bytes (M4)")
                }
            }
        } else if !receiptFiles.isEmpty {
            breaches.append("\(Self.passkeysType): no embed receipt carries it (expected the WebUIAuth EmbedReceipt.json from Sources/WebUIAuth/Assets/webui-assets.json)")
        }

        // islands and bundles (WA-HR3 M2/M3): the expected set is one artifact per
        // Island/Bundle target in the package manifest (9 at HEAD: 8 islands + the smoke
        // bundle). a missing manifest entry, a missing artifact, a missing manifest
        // record or an unbudgeted artifact is a breach, and a manifest artifact must
        // resolve to the budgeted out dir (the resolved path, not the basename).
        let islandDir = roots.islandDir
        let shared = Self.builtInSharedModules.union(Self.declaredSharedModules(in: packageDir))
        // the built-in allowance table plus any consumer `webui-islands.json`
        // `allowances` rows (a built-in pin wins — the file cannot weaken a repo pin).
        let allowances = Self.islandModuleAllowances.merging(
            Self.declaredAllowances(in: packageDir),
            uniquingKeysWith: { builtIn, _ in builtIn }
        )
        let artifacts = Self.islandsManifest(at: roots.islandsManifest)
        if let error = artifacts.error {
            breaches.append(error)
        }
        let islandProducts = context.package.targets.filter { $0.name.hasSuffix("Island") }.map(\.name).sorted()
        let bundleProducts = context.package.targets.filter { $0.name.hasSuffix("Bundle") }.map(\.name).sorted()
        if (!islandProducts.isEmpty || !bundleProducts.isEmpty)
            && artifacts.islands.isEmpty && artifacts.bundles.isEmpty && artifacts.error == nil {
            breaches.append("IslandsManifest.json: no manifest at \(roots.islandsManifest.path) — run `swift package --disable-sandbox plugin wasm-island --all`")
        }
        // a standalone island entry is shadowed (dropped from islands[]) when a bundle
        // member owns its capability name — the bundle's member row answers that name.
        // its artifact stays on disk and is budgeted per island, so the manifest may omit
        // the islands[] entry; anything else without an islands[] entry is a breach.
        let bundleMembers = Set(artifacts.bundles.flatMap(\.members))
        for product in islandProducts {
            guard !artifacts.islands.contains(where: { $0.product == product }) else { continue }
            let name = Self.capabilityName(for: product)
            if bundleMembers.contains(name) { continue }
            breaches.append("island \(product): no islands[] entry in IslandsManifest.json (and no bundle member shadows '\(name)')")
        }
        for product in bundleProducts where !artifacts.bundles.contains(where: { $0.product == product }) {
            breaches.append("bundle \(product): no bundles[] entry in IslandsManifest.json")
        }
        for entry in artifacts.islands where !islandProducts.contains(entry.product) {
            breaches.append("island \(entry.product): named by IslandsManifest.json but no Island target in the package")
        }
        for entry in artifacts.bundles where !bundleProducts.contains(entry.product) {
            breaches.append("bundle \(entry.product): named by IslandsManifest.json but no Bundle target in the package")
        }
        // the manifest record held to disk: the artifact's resolved path must be exactly
        // `<islandDir>/<product>.wasm` and its recorded byte count must match the file.
        for entry in artifacts.islands + artifacts.bundles {
            let expectedName = "\(entry.product).wasm"
            let expectedURL = islandDir.appendingPathComponent(expectedName).standardizedFileURL
            let resolved: URL
            if entry.artifact.hasPrefix("/") {
                resolved = URL(fileURLWithPath: entry.artifact).standardizedFileURL
            } else {
                resolved = packageDir.appendingPathComponent(entry.artifact).standardizedFileURL
            }
            guard resolved.path == expectedURL.path else {
                breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): artifact '\(entry.artifact)' resolves to \(resolved.path), not the budgeted \(expectedURL.path)")
                continue
            }
            guard let size = posixFileSize(expectedURL.path) else {
                breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): artifact \(expectedName) is not on disk at \(expectedURL.path)")
                continue
            }
            if size != entry.bytes {
                breaches.append("IslandsManifest.json \(entry.kind) \(entry.product): record says \(entry.bytes) bytes, \(expectedName) is \(size) — stale manifest record")
            }
        }
        let entriesOnDisk = directoryEntryNames(islandDir.path)
        var onDiskByName: [String: URL] = [:]
        for name in entriesOnDisk where name.hasSuffix(".wasm") {
            onDiskByName[name] = islandDir.appendingPathComponent(name)
        }
        let bundleByProduct = Dictionary(uniqueKeysWithValues: artifacts.bundles.map { ($0.product, $0) })
        var expectedNames: Set<String> = []
        for product in islandProducts { expectedNames.insert("\(product).wasm") }
        for product in bundleProducts { expectedNames.insert("\(product).wasm") }
        var islandRows: [(String, Int, String, String)] = []
        var bundleRows: [(String, Int, String, String)] = []
        for name in expectedNames.sorted() {
            let product = String(name.dropLast(".wasm".count))
            let isBundle = product.hasSuffix("Bundle")
            guard let url = onDiskByName[name],
                  let size = posixFileSize(url.path) else {
                breaches.append("\(isBundle ? "bundle" : "island") \(product): expected artifact \(name) missing from \(islandDir.path) — run `swift package --disable-sandbox plugin wasm-island --all`")
                if isBundle {
                    bundleRows.append((name, 0, "MISSING", "expected Bundle target artifact \(name)"))
                } else {
                    islandRows.append((name, 0, "MISSING", "expected Island target artifact \(name)"))
                }
                continue
            }
            let budget = Self.islandBudget(
                product: product,
                artifact: name,
                package: context.package,
                shared: shared,
                allowances: allowances
            )
            // the single-bundle ceiling: every Bundle artifact is held to it beside its
            // per-artifact pin — the tighter of the two applies (mirrors
            // IslandBudgetModel.bundleCeiling). an island never takes the cap.
            let singleBundleCap: Int? = isBundle ? Self.singleBundleCeiling : nil
            let verdict: String
            if let ceiling = budget.ceiling {
                let applies = min(ceiling, singleBundleCap ?? ceiling)
                if size <= applies {
                    verdict = "ok"
                } else {
                    verdict = "OVER"
                    if size > ceiling {
                        breaches.append("\(name): \(size) > \(ceiling) pinned (\(budget.pinned))")
                    }
                    if let singleBundleCap, size > singleBundleCap {
                        breaches.append("\(name): \(size) > \(singleBundleCap) single-bundle ceiling (wave-c ratified; ISLANDS §12.7)")
                    }
                }
            } else {
                verdict = "UNPINNED"
                breaches.append(
                    "\(name): closure module(s) \(budget.unknownModules.joined(separator: ", ")) have no allowance entry and no islandCeilings override"
                )
            }
            if isBundle {
                let entry = bundleByProduct[product]
                let members = entry?.members ?? []
                let memberText = members.isEmpty ? "" : " · members: \(members.joined(separator: ", "))"
                let bundleName = entry?.name ?? product
                bundleRows.append((name, size, verdict, budget.pinned + " · bundle \(bundleName)" + memberText + " · single-bundle ≤ \(Self.singleBundleCeiling)"))
            } else {
                islandRows.append((name, size, verdict, budget.pinned))
            }
        }
        // artifacts in the out dir the package does not declare: a retired build product
        // is reported (stale), anything else is an unbudgeted artifact — a breach.
        for name in onDiskByName.keys.sorted() where !expectedNames.contains(name) {
            let size = onDiskByName[name].flatMap { posixFileSize($0.path) } ?? 0
            if Self.retiredArtifacts.contains(name) {
                islandRows.append((name, size, "stale", "retired by NEXT_ARCHITECTURE.md §3"))
            } else {
                breaches.append("\(name): artifact in \(islandDir.path) has no Island/Bundle target in the package — unbudgeted artifact (delete it or add its product)")
                islandRows.append((name, size, "UNBUDGETED", "no product target"))
            }
        }

        // page shards (D19): the pruned sheets, each held to its own ceiling.
        // a page that grew a component shows up as its own row and its own
        // breach — never as a bump in a family average. the expected set is the scope
        // list `designer/assets/page-scopes.txt` declares (WA-HR3 M2): a manifest that
        // lost a shard, or carries one the scope file does not declare, is a breach.
        var shardRows: [(String, String, Int, String, String, Int, String)] = []
        let engineRaw = manifest?.surfaces["kernel"]?["raw"] ?? 0
        let engineExtRaw = manifest?.surfaces["anchorFallback"]?["raw"] ?? 0
        let expectedScopes = Self.pageScopeNames(in: assets)
        if expectedScopes.isEmpty {
            breaches.append("designer/assets/page-scopes.txt: missing or declares no scopes — the page-shard set cannot be asserted")
        }
        if let manifest {
            let recordedScopes = manifest.shards.map(\.name)
            for name in expectedScopes where !recordedScopes.contains(name) {
                breaches.append("page shard \(name): declared by page-scopes.txt but missing from AssetsManifest.json shards[]")
            }
            for name in recordedScopes where !expectedScopes.contains(name) {
                breaches.append("page shard \(name): in AssetsManifest.json shards[] but not declared by page-scopes.txt")
            }
        }
        for shard in manifest?.shards ?? [] {
            let ceiling = Self.shardCeiling(for: shard.name)
            var verdicts: [String] = []
            if shard.gz == 0 || shard.br == 0 {
                let missing = [shard.gz == 0 ? "gz" : nil, shard.br == 0 ? "br" : nil].compactMap { $0 }
                if strict {
                    breaches.append("page shard \(shard.name): no \(missing.joined(separator: "/")) measurement (M5)")
                }
            }
            if shard.raw > ceiling.raw {
                verdicts.append("raw")
                breaches.append("shard \(shard.name): \(shard.raw) raw bytes > \(ceiling.raw) pinned")
            }
            if shard.gz > 0, shard.gz > ceiling.gz {
                verdicts.append("gzip")
                breaches.append("shard \(shard.name): \(shard.gz) gzip bytes > \(ceiling.gz) pinned")
            }
            if shard.br > 0, shard.br > ceiling.br {
                verdicts.append("br")
                breaches.append("shard \(shard.name): \(shard.br) brotli bytes > \(ceiling.br) pinned")
            }
            let verdict = verdicts.isEmpty ? "ok" : "OVER(\(verdicts.joined(separator: ",")))"
            shardRows.append((
                shard.name,
                verdict,
                shard.raw,
                shard.gz > 0 ? String(shard.gz) : "n/a",
                shard.br > 0 ? String(shard.br) : "n/a",
                // what a page's FIRST load costs: its own sheet plus the boot
                // engine and the extension asset. the three are already pinned
                // separately, so this column is the per-page total the plan asks
                // for, not a second ceiling on the same bytes.
                shard.raw + engineRaw + engineExtRaw,
                "raw≤\(ceiling.raw) gz≤\(ceiling.gz) br≤\(ceiling.br) (\(shard.classes) classes)"
            ))
        }

        // the consumer shard row (D-C6): the render-time `.styleSharding(.automatic)`
        // sheet. raw only — a declared sheet serves identity (gzip/brotli nil), so
        // both compressed columns read `n/a` and no compressed ceiling is pinned.
        // the row is appended whatever the manifest state: its measured value is a
        // pinned constant re-derived by StyleShardingTests, not a manifest row.
        let consumerBreaches = Self.consumerShardBreaches(
            raw: Self.consumerShardMeasured,
            ceiling: Self.consumerShardCeiling
        )
        breaches.append(contentsOf: consumerBreaches)
        let consumerVerdict: String
        if Self.consumerShardMeasured > Self.consumerShardCeiling {
            consumerVerdict = "OVER(raw)"
        } else if consumerBreaches.isEmpty {
            consumerVerdict = "ok"
        } else {
            consumerVerdict = "PIN"
        }
        shardRows.append((
            Self.consumerShardName,
            consumerVerdict,
            Self.consumerShardMeasured,
            "n/a",
            "n/a",
            Self.consumerShardMeasured + engineRaw + engineExtRaw,
            "raw≤\(Self.consumerShardCeiling) gz n/a br n/a (render-time .automatic, blocks-dashboard)"
        ))

        // staleness (WA-HR3 M2): AssetsManifest.json records the package-relative inputs
        // it was built from. in strict/release mode a missing input, a source newer than
        // the manifest, or a feature shard the manifest does not record is a breach — a
        // deleted or edited source must not grade against an old record.
        if strict, let manifest {
            if manifest.inputs.isEmpty {
                breaches.append("\(manifest.path): carries no inputs[] — the manifest predates the staleness record (rebuild)")
            }
            let expectedInputs = Self.ceilings.map { "designer/assets/\($0.label)" }
                + [
                    "designer/assets/design-system.css",
                    "designer/assets/client-features.txt",
                    "designer/assets/page-scopes.txt",
                ]
            for path in expectedInputs where !manifest.inputs.contains(path) {
                breaches.append("\(manifest.path): inputs[] omits \(path) — the staleness record does not cover every build input")
            }
            let manifestDate = manifest.modified ?? .distantPast
            for path in manifest.inputs {
                let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : packageDir.appendingPathComponent(path)
                guard let modified = posixModificationDate(url.path) else {
                    breaches.append("manifest input \(path): missing on disk — the served manifest is stale (rebuild)")
                    continue
                }
                if modified > manifestDate {
                    breaches.append("manifest input \(path): newer than AssetsManifest.json — stale manifest (rebuild)")
                }
            }
            let featureDir = assets.appendingPathComponent("engine/features")
            let onDiskFeatures = directoryEntryNames(featureDir.path)
                .filter { $0.hasSuffix(".js") }
                .map { String($0.dropLast(3)) }
                .sorted()
            let recordedFeatures = manifest.clientModules.keys.sorted()
            if onDiskFeatures != recordedFeatures {
                breaches.append("designer/assets/engine/features: shards on disk \(onDiskFeatures) != AssetsManifest.json clientModules \(recordedFeatures) — stale manifest (rebuild)")
            }
        }

        // report. plain concatenation — never `String(format:)` with `%s`, because a
        // Swift String is not a C string and passing one is undefined behaviour (it
        // segfaulted this plugin on its first run).
        func pad(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
        }
        func padLeft(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
        }

        print("── webui shipped-surface budget ─────────────────────────────────")
        print("  build root: \(roots.scratch.path) · islands: \(roots.islandDir.path)\(strict ? " · strict" : "")")
        for note in nonStrictNotes {
            print("  note: " + note)
        }
        print("  " + pad("surface", 10) + padLeft("raw", 10) + padLeft("gzip", 10)
              + padLeft("brotli", 10) + "  " + pad("verdict", 14) + pad("source", 18) + "pinned")
        for (surface, verdict, raw, gz, br, source, pinned) in rows {
            print("  " + pad(surface, 10) + padLeft(String(raw), 10) + padLeft(gz, 10)
                  + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
        }
        if !clientRows.isEmpty {
            print("── client modules (feature-sharded scripts, per-module ceilings) ─")
            for (surface, verdict, raw, gz, br, source, pinned) in clientRows {
                print("  " + pad(surface, 10) + padLeft(String(raw), 10) + padLeft(gz, 10)
                      + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
            }
        }
        for (surface, verdict, raw, gz, br, source, pinned) in consumerRows {
            print("  " + pad(surface, 28) + padLeft(String(raw), 10) + padLeft(gz, 10)
                  + padLeft(br, 10) + "  " + pad(verdict, 14) + pad(source, 18) + pinned)
        }
        if islandRows.isEmpty {
            print("  islands: none expected (no Island target in the package manifest)")
        } else {
            for (name, size, verdict, pinned) in islandRows {
                print("  " + pad(name, 10) + padLeft(String(size), 10) + padLeft("—", 10)
                      + padLeft("—", 10) + "  " + pad(verdict, 14) + pad("", 18)
                      + "per-file " + pinned)
            }
        }
        if bundleRows.isEmpty {
            print("  bundles: none expected (no Bundle target in the package manifest)")
        } else {
            print("── bundles (one artifact, several capability members; deduped allowances) ─")
            for (name, size, verdict, pinned) in bundleRows {
                print("  " + pad(name, 10) + padLeft(String(size), 10) + padLeft("—", 10)
                      + padLeft("—", 10) + "  " + pad(verdict, 14) + pad("", 18)
                      + "per-bundle " + pinned)
            }
        }
        // the single-bundle ceiling row (wave-c ratified): printed on every run beside
        // the island/bundle rows so the app-bundle budget is always visible. the
        // slot-09 SpecAppBundle reproof is a pinned constant with provenance (the
        // reproof lives in the run dir, not this package); the row self-checks the
        // pin against the ceiling and the ceiling against the plan's round bound.
        var singleBundleVerdict = "ok"
        if Self.singleBundleReproofMeasured > Self.singleBundleCeiling {
            singleBundleVerdict = "OVER"
            breaches.append("\(Self.singleBundleReproofArtifact): pinned reproof \(Self.singleBundleReproofMeasured) > \(Self.singleBundleCeiling) single-bundle ceiling")
        } else if Self.singleBundleCeiling > Self.singleBundleRoundBound {
            singleBundleVerdict = "PIN"
            breaches.append("single-bundle ceiling \(Self.singleBundleCeiling) > \(Self.singleBundleRoundBound) round bound (wave-c journal §DX-2 ~1.35 MB)")
        }
        print("── single-bundle ceiling (wave-c ratified; one artifact per app bundle) ─")
        let singleBundlePinned = "app-bundle ≤ \(Self.singleBundleCeiling) (round bound \(Self.singleBundleRoundBound))"
            + " · \(Self.singleBundleReproofFetches) fetch"
            + " · \(Self.singleBundleReproofMembers) members"
        let singleBundleDeltas = " · \(Self.singleBundleReproofDeltaPercent)% vs \(Self.singleBundleReproofBefore)"
            + " · \(Self.singleBundleReproofBaselineDeltaPercent)% vs \(Self.singleBundleBaseline)"
            + " · pinned constant (run-dir reproof C5-C-fix d63cb23; not re-buildable in-repo)"
        let singleBundleRow = "  " + pad(Self.singleBundleReproofArtifact, 10)
            + padLeft(String(Self.singleBundleReproofMeasured), 10)
            + padLeft(String(Self.singleBundleReproofGzip), 10)
            + padLeft("—", 10)
            + "  " + pad(singleBundleVerdict, 14) + pad("slot-09 reproof", 18)
            + singleBundlePinned + singleBundleDeltas
        print(singleBundleRow)
        if !shardRows.isEmpty {
            print("── page shards (css pruned to each page's declared classes) ────")
            print("  " + pad("page", 24) + padLeft("raw", 10) + padLeft("gzip", 10)
                  + padLeft("brotli", 10) + padLeft("page+js", 10) + "  " + pad("verdict", 8) + "pinned")
            for (name, verdict, raw, gz, br, total, pinned) in shardRows {
                print("  " + pad(name, 24) + padLeft(String(raw), 10) + padLeft(gz, 10)
                      + padLeft(br, 10) + padLeft(String(total), 10) + "  " + pad(verdict, 8) + pinned)
            }
            print("  page+js = the page's own sheet + the shared engine + the extension asset,")
            print("  i.e. what a first load of that page transfers before compression.")
            print("  consumer-shard = the render-time .styleSharding(.automatic) page shard")
            print("  (blocks-dashboard); served identity, so gzip/brotli read n/a.")
        }
        print("─────────────────────────────────────────────────────────────────")
        if manifest == nil {
            print("source `working*` = measured from the working file because no")
            print("  AssetsManifest.json was found; those numbers are LARGER than what ships.")
            print("  run `swift build` to produce it and re-run this gate.")
        }
        if clientRows.contains(where: { $0.5 == "wrapped*" }) {
            print("source `wrapped*` = the wrapped feature module fragment measured from")
            print("  the working file because no AssetsManifest.json was found.")
        }
        if islandRows.contains(where: { $0.2 == "stale" }) {
            let names = islandRows.filter { $0.2 == "stale" }.map(\.0).joined(separator: ", ")
            print("stale: \(names) — retired by NEXT_ARCHITECTURE.md §3. not shipped (.build/out is")
            print("       gitignored); delete .build/out/Products/Release-webassembly-wasm32/ to clear.")
        }

        guard breaches.isEmpty else {
            throw BudgetError("budget breached:\n" + breaches.map { "  • \($0)" }.joined(separator: "\n"))
        }
        print("budget: PASS — every shipped surface is within its pinned ceiling.")
    }

    // MARK: - client module fragments (fallback measurement)

    /// the wrapped client module the asset tool generates for one feature file:
    /// strip the single leading `// attrs: …` line and wrap the body in the
    /// frozen module envelope. nil when the file is missing or malformed.
    private static func wrappedClientFragment(name: String, assets: URL) -> String? {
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
    private enum Compressor { case gzip, brotli }

    /// compressed size of an in-memory payload: write it to a temp file the
    /// existing gzip/brotli helpers can read, and remove it after.
    private func compressedSize(of text: String, kind: Compressor) -> Int? {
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

    // MARK: - the served manifest

    /// one pruned page sheet as the build recorded it.
    private struct ServedShard {
        let name: String
        let classes: Int
        let raw: Int
        let gz: Int
        let br: Int
    }

    /// the `served` block `WebUIAssetTool` wrote: per-surface byte rows plus the
    /// page shards. split out because `shards` is an array, and a naive
    /// `[String: [String: Int]]` cast over the whole block silently fails — which
    /// would drop the gate back to measuring working files without saying so.
    private struct ServedManifest {
        /// the manifest file the numbers came from (named in breaches).
        var path: String
        /// the manifest's modification date — the build stamp the staleness check reads.
        var modified: Date?
        var surfaces: [String: [String: Int]]
        /// the generated client fragments (`served.clientModules`),
        /// keyed by feature-module name (`a11y-ext`, `islands`, …).
        var clientModules: [String: [String: Int]]
        /// `served.retiredModules` — a retired module must ship no bytes.
        var retiredModules: [String]
        /// `served.shardInstaller` — the installer overhead the whole-js fold adds.
        var installer: [String: Int]?
        var shards: [ServedShard]
        /// the package-relative inputs the build read (`inputs`), for the staleness check.
        var inputs: [String]
    }

    /// `WebUIAssetTool` writes the served byte counts next to the generated assets, which
    /// live in a plugin-work path whose hash SwiftPM owns. found by walking the known
    /// shape under the build root's `plugins/outputs` rather than guessing the hash.
    private static func servedManifest(roots: Roots) -> ServedManifest? {
        let outputs = roots.outputs
        for packageName in directoryEntryNames(outputs.path) {
            let package = outputs.appendingPathComponent(packageName)
            for targetName in directoryEntryNames(package.path) {
                let target = package.appendingPathComponent(targetName)
                let manifest = target
                    .appendingPathComponent("destination")
                    .appendingPathComponent("WebUIBuildPlugin")
                    .appendingPathComponent("AssetsManifest.json")
                guard let data = FileManager.default.contents(atPath: manifest.path),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let served = root["served"] as? [String: Any]
                else { continue }
                var surfaces: [String: [String: Int]] = [:]
                for (key, value) in served {
                    // `clientModules` is a nested map and `shards` an array — neither is a
                    // single surface row.
                    guard key != "clientModules", key != "shards", key != "retiredModules",
                          key != "shardInstaller", key != "tokens" else { continue }
                    guard let row = value as? [String: Any] else { continue }
                    var numbers: [String: Int] = [:]
                    for (field, raw) in row {
                        if let number = raw as? Int { numbers[field] = number }
                    }
                    surfaces[key] = numbers
                }
                var clientModules: [String: [String: Int]] = [:]
                if let modules = served["clientModules"] as? [String: Any] {
                    for (name, value) in modules {
                        guard let row = value as? [String: Any] else { continue }
                        var numbers: [String: Int] = [:]
                        for (field, raw) in row {
                            if let number = raw as? Int { numbers[field] = number }
                        }
                        clientModules[name] = numbers
                    }
                }
                var installer: [String: Int]?
                if let row = served["shardInstaller"] as? [String: Any] {
                    var numbers: [String: Int] = [:]
                    for (field, raw) in row {
                        if let number = raw as? Int { numbers[field] = number }
                    }
                    installer = numbers
                }
                var shards: [ServedShard] = []
                for entry in (served["shards"] as? [[String: Any]]) ?? [] {
                    shards.append(ServedShard(
                        name: entry["name"] as? String ?? "?",
                        classes: entry["classes"] as? Int ?? 0,
                        raw: entry["raw"] as? Int ?? 0,
                        gz: entry["gz"] as? Int ?? 0,
                        br: entry["br"] as? Int ?? 0
                    ))
                }
                let modified = posixModificationDate(manifest.path)
                return ServedManifest(
                    path: manifest.path,
                    modified: modified,
                    surfaces: surfaces,
                    clientModules: clientModules,
                    retiredModules: served["retiredModules"] as? [String] ?? [],
                    installer: installer,
                    shards: shards,
                    inputs: (root["inputs"] as? [String]) ?? []
                )
            }
        }
        return nil
    }

    /// brotli byte count for a file — the `working*` fallback's third column.
    /// `nil` when the host has no `brotli`; the raw ceilings still enforce.
    private func brotliSize(of url: URL) -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["brotli", "-q", "11", "-c", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { return nil }
        return data.count
    }

    /// every `EmbedReceipt.json` the embed plugin wrote — found by walking the known
    /// plugin-output shape under the build root rather than guessing the package hash
    /// swiftpm owns.
    private static func embedReceipts(roots: Roots) -> [URL] {
        let outputs = roots.outputs
        var found: [URL] = []
        for packageName in directoryEntryNames(outputs.path) {
            let package = outputs.appendingPathComponent(packageName)
            for targetName in directoryEntryNames(package.path) {
                let target = package.appendingPathComponent(targetName)
                let receipt = target
                    .appendingPathComponent("destination")
                    .appendingPathComponent("WebUIEmbedPlugin")
                    .appendingPathComponent("EmbedReceipt.json")
                if posixFileExists(receipt.path) {
                    found.append(receipt)
                }
            }
        }
        return found
    }

    /// gzip byte count for a file, or nil when `gzip` is unavailable. the plugin sandbox
    /// permits spawning; if it does not, the compressed column degrades to `n/a` and only
    /// the raw ceilings are enforced rather than the gate lying.
    private func gzipSize(of url: URL) -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["gzip", "-n", "-9", "-c", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return data.count
    }
}