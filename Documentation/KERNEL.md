# the kernel freeze

the kernel freeze is the hard gate on every javascript surface the framework ships.
one checked-in manifest, `designer/assets/engine/kernel-freeze.json`, pins each shipped
file's role, whether it is frozen, its source and served sha-256 and byte counts, its
gzip and brotli sizes, the frozen export surface, the minifier that measured it, and the
complete `/ui/*.js` route table; `Sources/WebUIBuild/KernelFreeze.swift` recomputes what
it can from disk and refuses any drift.

the checked-in manifest is **measured** (`state: "measured"`, schema 2, 15 rows). a build
verifies it on every `swift build` through the `WebUITool assets` hook, and the release
ladder runs `KernelFreezeTests` as its own rung. the `placeholder` state stays in the
checker as a schema-only contract (no rows, empty minifier hash); it is not the checked-in
manifest any more.

## the shipped set — 15 roles

`frozen` rows cannot move without the ceremony: their served bytes are recomputed through
`JSMinify.minify` and compared to `servedSha256`, and their export list must equal the
frozen surface. `ratcheted` rows are still hashed and still counted in the aggregate, but
their ceiling is what bites; their export list is empty.

| role | path | class | source | served | gzip | brotli | source sha-256 | served sha-256 |
|---|---|---|---:|---:|---:|---:|---|---|
| `passkeys` | `Sources/WebUIAuth/Assets/passkeys.js` | ratcheted | 5,583 | 5,583 | 1,862 | 1,594 | `334fbeb80b4c…` | `334fbeb80b4c…` |
| `feature-a11y-ext` | `designer/assets/engine/features/a11y-ext.js` | ratcheted | 7,231 | 5,463 | 1,929 | 1,689 | `ca352dc21243…` | `1a20179115f7…` |
| `feature-dnd` | `designer/assets/engine/features/dnd.js` | ratcheted | 2,532 | 1,640 | 681 | 554 | `13a69a94da16…` | `8093d46dd100…` |
| `feature-extensions` | `designer/assets/engine/features/extensions.js` | ratcheted | 16,985 | 12,652 | 3,895 | 3,457 | `169a3fc698e8…` | `0452c4ff27fc…` |
| `feature-islands` | `designer/assets/engine/features/islands.js` | ratcheted | 52,696 | 41,242 | 9,411 | 8,469 | `f690ba1373fb…` | `f5a7b79a2c8d…` |
| `feature-selection` | `designer/assets/engine/features/selection.js` | ratcheted | 6,258 | 4,947 | 1,603 | 1,351 | `91a73cd69c1a…` | `4d4bd8dea838…` |
| `feature-split` | `designer/assets/engine/features/split.js` | ratcheted | 5,676 | 4,043 | 1,323 | 1,152 | `7e8f09fd9c00…` | `386da0df2032…` |
| `feature-upload` | `designer/assets/engine/features/upload.js` | ratcheted | 22,048 | 15,572 | 5,310 | 4,642 | `641dca3395d1…` | `944f432c3021…` |
| `link` | `designer/assets/webui-abi-link.js` | frozen | 21,291 | 16,054 | 4,429 | 3,974 | `5655482a9ba2…` | `a4208cf2c72d…` |
| `surface` | `designer/assets/webui-abi-surface.js` | frozen | 65,347 | 54,642 | 15,275 | 13,592 | `44a9c59f9de7…` | `85c1dcd43b4a…` |
| `anchor-fallback` | `designer/assets/webui-anchor-fallback.js` | frozen | 3,434 | 3,381 | 1,503 | 1,326 | `8b70f9a60a98…` | `e55bfc8031f2…` |
| `dev-hud` | `designer/assets/webui-dev-hud.js` | ratcheted | 11,306 | 8,754 | 3,192 | 2,822 | `afeb000320bb…` | `919f5e935bc7…` |
| `kernel` | `designer/assets/webui-kernel.js` | frozen | 158,209 | 116,505 | 30,059 | 26,107 | `8bd474866763…` | `c226040bda87…` |
| `shell` | `designer/assets/webui-shell.js` | ratcheted | 4,434 | 3,560 | 1,172 | 1,018 | `0043b808ad27…` | `a190a93ed0e4…` |
| `worker` | `designer/assets/webui-worker.js` | frozen | 10,074 | 8,245 | 2,547 | 2,281 | `c50ea1354726…` | `041d6c71a35a…` |

the five frozen drivers are `kernel`, `anchor-fallback`, `surface`, `link` and `worker`;
their frozen export surfaces are:

| role | frozen exports |
|---|---|
| `kernel` | `WebUIEngine`, `WebUIEngineExt`, `WebUIEngineExtModules`, `WebUIEngineHost`, `WebUIEngineIslands`, `ws_send_binary` |
| `anchor-fallback` | `WebUIAnchorFallback` |
| `surface` | `WebUIABISurface`, `WebUIEngineGfx` |
| `link` | `WebUIABILink` |
| `worker` | (none — its contract is its message protocol; a leaked global is refused) |

the unknown-file scan walks every `.js` under `designer/assets/**` plus the passkeys
asset, so the 15 roles cover every shipped javascript file: zero undeclared files at this
tree.

`passkeys` ships as its source bytes — `Sources/WebUIAuth/Assets/webui-assets.json`
carries no `minify` flag for `PasskeysJS`, so served == source (WA-HR3 M4). every other
row serves `JSMinify.minify(source)`.

## the aggregate

the manifest records the sum of the 15 rows plus the shard installer's overhead (508 raw
/ 221 gzip / 171 brotli — the installer text `ClientAssets.assemble` joins the active
modules with):

| column | measured fold | ceiling | headroom |
|---|---:|---:|---:|
| served (raw) | 302,791 | 305,900 | +3,109 |
| gzip | 84,412 | 85,300 | +888 |
| brotli | 74,199 | 75,000 | +801 |

the ceilings are pinned in code (`KernelFreeze.ceilingBytes/GzipBytes/BrotliBytes`) and
mirrored into the manifest, which `verify` refuses if it disagrees with the code. they
were re-pinned at WA-22 from the placeholder values 231,000 / 67,200 / 59,200 (about 30%
below the role fold) to the measured fold with the WA-HR3 L1 headroom policy: the
smallest hundred at or above `max(measured + 100, ceil(1% of measured))`. the previous
"smallest hundred strictly above" rule left ~1..99 B of headroom on every row.

round 2 grew the fold twice — **D-C5-fix** (the kernel's shard-guard fallback stylesheet
link) added +419 raw / +124 gz / +140 br (298,457 → 298,876 raw), and **D-C9-fix** (the
kernel's fallback-link hoist into `document.head`) added +946 raw / +200 gz / +187 br
(298,876 → 299,822 raw) — and the ceilings were re-pinned with the same policy:
`headroomPin(299,822 / 83,597 / 73,530)` = 302,900 / 84,500 / 74,300. `verify` enforces
`ceiling == headroomPin(measured fold)` for all three columns (an equality, not an
additive window) and refuses a ceiling held tighter or looser than the policy or past
the code pin. the checked-in manifest is canonical data; its slice attribution lives in
the `KernelFreeze.swift` source comment, not in the json.

post-r2 remediation added **R4-K** (constrained-tier view-transition guard,
`warnUnwiredControl` exemptions, multi-event focus normalisation, `upload.js` `sha256`
forwarding): +383 raw / +74 gz / +59 br (299,822 → 300,205 raw), re-pinned with the same
policy: `headroomPin(300,205 / 83,671 / 73,589)` = 303,300 / 84,600 / 74,400.

14.1.0 added **G1-UPLOAD** (the upload shard's custom-header forwarding,
`data-upload-headers`): +303 raw / +104 gz / +81 br (300,205 → 300,508 raw), re-pinned
`headroomPin(300,508 / 83,775 / 73,670)` = 303,600 / 84,700 / 74,500. 14.1.1 fixed the
https default socket in the kernel (`createWSClient.connect` derives `wss://` from
`location.protocol === 'https:'` and guards `new WebSocket` so a bad URL never aborts
`init()`): +121 raw / +39 gz / +23 br (300,508 → 300,629 raw), re-pinned
`headroomPin(300,629 / 83,814 / 73,693)` = 303,700 / 84,700 / 74,500.

14.2.0 added the kernel's iOS resume and stale-token recovery (`visibilitychange` /
`pageshow` fast reconnect, the 4 s resume-pong deadline and `reloadWhenServerReachable`
— 2 refused opens, 15 s cooldown): +2,162 raw / +598 gz / +506 br (300,629 → 302,791
raw), re-pinned `headroomPin(302,791 / 84,412 / 74,199)` = 305,900 / 85,300 / 75,000.
the checked-in manifest and the code constants carry the same fold and ceilings.

## the minifier

the manifest pins the minifier two ways:

- `minifierVersion` — the semantic output version, `jsmin/1` (`JSMinify.version`); bump it
  when the emitted bytes for a fixed input can change;
- `minifierSha256` — the sha-256 of the whole minifier source file,
  `Sources/WebUIBuild/JSMinify.swift` (`KernelFreeze.minifierSourcePath`), currently
  `1935b33a6a6f55bd4579dbac58bba110a3fa854fdecab669a661b391176808a5`. the whole file is
  hashed, not an extracted function: an edit to the scanner or the emitter changes the
  digest, and so does a comment edit — re-emit after any change to that file.

schema 2 added `minifierSha256`; a schema 1 manifest is refused (`unsupportedSchema`).

## the routes

`KernelFreeze.routes` is the complete `/ui/*.js` route table the server answers — nine
routes over eight routed rows (the kernel answers two, one canonical and one alias):

| url | row basename | answered by |
|---|---|---|
| `/ui/webui-kernel.js` | `webui-kernel.js` | `AssetRoutes.swift` (canonical) |
| `/ui/webui-engine.js` | `webui-kernel.js` | `AssetRoutes.swift` (compatibility alias, same cached bytes) |
| `/ui/webui-anchor-fallback.js` | `webui-anchor-fallback.js` | `AssetRoutes.swift` |
| `/ui/webui-abi-surface.js` | `webui-abi-surface.js` | `AssetRoutes.swift` |
| `/ui/webui-abi-link.js` | `webui-abi-link.js` | `AssetRoutes.swift` |
| `/ui/webui-worker.js` | `webui-worker.js` | `AssetRoutes.swift` |
| `/ui/webui-shell.js` | `webui-shell.js` | `AssetRoutes.swift` (dynamic precache manifest) |
| `/ui/webui-dev-hud.js` | `webui-dev-hud.js` | `AssetRoutes.swift` |
| `/ui/passkeys.js` | `passkeys.js` | host-registered `PasskeysJS` (`PasskeyRuntime.scriptPath`) |

the seven feature shards are **not** individually routed: `ClientAssets` assembles a
page's selected modules plus the installer into one content-addressed shard served by the
`/__assets/client.<tag>.js` prefix route (`AssetRoutes.swift`). `Role.hasOwnRoute` is
false for them (`KernelFreeze.clientShardRoutePrefix = "/__assets/client."`), and
`KernelFreezeTests.routeTableMatchesServerSource` pins every declared route against the
route source and the passkeys path in both directions: each pinned `/ui/*.js` route must
be an `AssetRoutes.exact` row (or the host-registered passkeys path), and a regex scan of
`AssetRoutes.swift` for `.exact("/ui/*.js")` must equal `KernelFreeze.routes` minus
passkeys (WA-HR3 L4). an alias never adds to the aggregate.

## the ceremony — re-measure and re-freeze

`KernelFreeze.emit` is the one writer, gated behind `WEBUI_KERNEL_FREEZE_EMIT=1`:

```bash
env WEBUI_KERNEL_FREEZE_EMIT=1 swift run WebUITool assets \
  --write-kernel-manifest designer/assets/engine/kernel-freeze.json
```

run it from the package root in a normal build root (never inside a running gate or other
`swift package` invocation, which hold the `.build` lock). it measures all 15 roles
(source bytes, `JSMinify.minify` served bytes, `gzip -n -9`, `brotli -q 11`), hashes the
minifier source, sums the aggregate with the installer overhead and writes canonical json:
sorted keys (utf-8 byte order), two-space indent, rows sorted by path, export arrays
sorted, one trailing newline. a re-emit that changes no bytes produces no diff; a
hand-shuffled manifest is refused with the first drifting line.

when a frozen payload is intended to change:

1. edit the source; if exports, routes or wire ops changed, bump
   `KernelFreeze.kernelVersion` (`webui-kernel/1` → next); if `JSMinify.swift` changed,
   bump `JSMinify.version` when the emitted bytes can change;
2. re-emit the manifest with the command above and review the row diff (hash, bytes,
   compressed sizes);
3. if the aggregate fold crosses a pinned ceiling, re-pin the three constants in
   `KernelFreeze.swift` with the headroom policy — never a one-token window, and record
   the measured fold and the new headroom in the constant's comment;
4. run `KernelFreezeTests` (the checked-in manifest verifies against the tree and a fresh
   measure equals it byte-for-byte);
5. if the change moved public API, regenerate `Documentation/frozen-surface.symbols` with
   `FROZEN_SURFACE_EMIT=1 swift test --filter FrozenSurfaceTests` in the same commit.

## what verify refuses

`KernelFreeze.verify(root:)` parses the manifest, checks canonical form, duplicate
paths/roles, `minifierVersion`, `kernelVersion`, each row's role/path binding, frozen
flag and frozen export list, then (for a measured manifest) the minifier source hash,
every frozen role's presence, the unknown-file scan, every row's source/served sha-256
and byte counts against disk, each row's gzip/brotli sizes recomputed from the served
bytes, the route table, the aggregate arithmetic and the ceilings.
the `Failure` cases that name a row or file:

- `sourceHashMismatch`, `servedHashMismatch`, `sourceBytesMismatch`,
  `servedBytesMismatch`, `compressedBytesMismatch` — a row's disk hash, byte count or
  compressed size drifted (`path`, expected, actual, plus the ceremony hint); the
  compressed columns are recomputed with the same `gzip`/`brotli` `measure` runs, so a
  re-canonicalized manifest with understated `gzipBytes`/`brotliBytes` is refused;
- `unknownFile` — a `.js` under `designer/assets/**` or the passkeys asset has no row;
- `missingFile` — a row names a file that is not on disk; `retiredFilePresent` — a
  retired zero row reappeared;
- `minifierHashMismatch` — `Sources/WebUIBuild/JSMinify.swift` no longer matches
  `minifierSha256`; `minifierVersionMismatch` — `JSMinify.version` moved;
- `kernelVersionMismatch` — the manifest's contract version disagrees with code;
- `routeTargetMissing` — a route names no measured row basename;
- `routeMissing` — a pinned `/ui/*.js` route is absent from the manifest;
- `routeUnknown` — the manifest declares a route outside the pinned table;
- `rowHasNoRoute` — a row that owns a route is covered by none;
- `aggregateMismatch` — the aggregate does not equal the rows plus installer overhead;
- `ceilingMismatch` — the manifest's ceilings differ from the pinned code constants;
- `ceilingExceeded` — the measured fold is over a pinned ceiling;
- `exportMismatch` — a frozen driver's export list drifted from the static contract;
- `nonCanonical` — the bytes are not the canonical render (with the drifting line);
- `malformedJSON` / `malformedManifest` / `unsupportedSchema` / `duplicatePath` /
  `duplicateRole` / `unknownRole` / `unsafePath` / `missingRole` /
  `frozenFlagMismatch` / `unreadable` / `minifyFailed` / `compressionUnavailable` —
  structural refusals.

a placeholder manifest short-circuits after the structural checks with a note; the
checked-in manifest is measured, so every check above runs on every build.

## budget vs freeze

the budget plugin and the freeze measure the shipped javascript on two different shapes,
and both stay green:

| fold | members | raw | gzip | brotli | ceiling |
|---|---|---:|---:|---:|---|
| budget whole-js (`WebUIBudgetPlugin`) | 7 surfaces + 7 live client modules + passkeys + installer | 303,623 | 84,677 | 74,435 | 306,700 raw / 85,600 gzip / 75,200 brotli |
| freeze aggregate (`KernelFreeze`) | 15 rows + installer (508/221/171) | 302,791 | 84,412 | 74,199 | 305,900 / 85,300 / 75,000 |

the 832 B difference (+265 gz / +236 br) is the seven feature-shard envelopes: the budget measures the
wrapped `window.WebUIEngineExtModules["<name>"]=function(host){…}` fragment `ClientAssets`
actually ships, while the freeze measures each bare `engine/features/*.js` file through
`JSMinify`. the budget owns per-surface ceilings (kernel, anchor fallback, worker, the
client modules, the sheet), the island artifacts and the page shards; the freeze owns the
served and source hashes, the export surfaces, the route table, the minifier hash and its
own aggregate ceilings.

## the release rungs

`swift package --disable-sandbox plugin gate release [--scratch .build/release-gate]`
runs its ladder in order in the scratch root, stopping at the first failure:

1. `wasm-island --all` — cross-build the island artifacts;
2. `release build` — `swift build -c release` in the scratch root;
3. `budget` — `plugin budget --build-root <scratch> --strict` (grades the scratch the
   ladder built, not `.build`; strict refuses a nil manifest, a missing compressed column
   or a missing artifact). the island artifacts are the one exception: `plugin wasm-island`
   writes them to the package's own `.build` regardless of the scratch path
   (`Roots.islandRoot`), so the budget reads `IslandsManifest.json` and the `.wasm` files
   from `<package>/.build` even when `--build-root` names another scratch;
4. `kernel freeze` — `swift test --filter KernelFreezeTests` in the scratch root: the
   checked-in measured manifest is verified against the tree (canonical bytes, 15 rows,
   disk hashes, unknown-file scan, routes, minifier hash, aggregate ceilings, and a fresh
   measure equals the checked-in bytes);
5. `probes` — the tree-only node probe suite, in-process, 14 probes:
   `engine-load-smoke`, `engine-shard-smoke`, `morph-probe`, `fragment-restore-probe`,
   `dialog-probe`, `sanitizer-probe`, `dom-apply-scope-probe`, `keyboard-toast-probe`,
   `opfs-trim-probe`, `shell-offline-probe`, `runtime-bounds-probe`,
   `surface-decoder-probe`, `ios-resume-probe`, `generic-link-probe` (`designer/README.md`
   catalogues all 62 `designer/*.mjs` probes). each reads the working tree or serves
   its own fixture, so none runs `swift build` or touches `.build/debug` — a probe that
   did would block on the package lock `gate release` holds for its whole run;
6. `smoke` — the in-process smoke gate (served-asset byte integrity, page signatures,
   CSP, interactive count, bundle artifact);
7. `fullstack-smoke` — the live websocket round-trips via
   `designer/fullstack-smoke.mjs`.

rungs 6 and 7 are in-process and take no scratch: `generatedKernelBytes` /
`generatedBodyPayload` read `<package>/.build/plugins/outputs` and the smoke server is
the invoking invocation's `WebUISmokeTest` tool, so those two rungs observe the invoking
debug `.build`, not the release scratch (WA-HR3 L9); only rungs 2-4 touch the release
scratch. the budget rung reads the islands from `<package>/.build` as above.

the probes that need the debug smoke server or a build product — `kernel-freeze-probe`,
`https-default-ws-probe`, `behaviour-probe`, `bundle-probe` and
`overlay-positioning-probe` (it reads `AssetsManifest.json` under
`.build/plugins/outputs`) — run outside the ladder from a normal root with a warm debug
build:

```bash
swift build
node designer/kernel-freeze-probe.mjs
node designer/https-default-ws-probe.mjs
node designer/behaviour-probe.mjs
node designer/bundle-probe.mjs
node designer/overlay-positioning-probe.mjs
```

`kernel-freeze-probe` compares the served `/ui/webui-kernel.js` and `/ui/webui-engine.js`
bytes to a fresh recompute of `designer/assets/webui-kernel.js` and the build manifest's
`raw`/`workingRaw` row; it does not read `kernel-freeze.json`.

`https-default-ws-probe` boots the smoke server behind an ephemeral-cert HTTPS proxy on
the non-loopback host `webui.test`, loads the default-config page (no `wsUrl`) and
requires the `wss://webui.test:<port>/ws` upgrade the server answers 101, a connected
engine and zero socket/mixed-content errors; a second fixture whose config names an
insecure `ws://` URL on the same https origin proves a throwing `new WebSocket` never
aborts `init`.

## deferred and open items

- **deferred feature shards:** `feature-a11y-ext`, `feature-dnd`, `feature-selection` and
  `feature-split` are the four capability shards whose wasm migration was deferred
  (WA-17/18). their files are live and shipped, so they are ratcheted rows with empty
  export lists and no route of their own; when the migration lands, the files are deleted
  and the rows become retired zero rows. the deleted `anchor`, `filter`, `table` and
  `forms` shards are **budget client-module rows** with explicit zero ceilings
  (`clientModuleCeilings`), not freeze rows — `KernelFreeze.Role` has no case for them
  (they were never frozen drivers); the budget's zero row plus the census's deleted-shard
  assertion are what refuse a reappearance.
- **passkeys ships raw:** served == source (5,583 B, no minify flag) — the freeze records
  what ships; adding `minify: true` later would move the row and the whole-js fold.
- **bare-shard freeze fold:** the freeze aggregate is 832 B below the budget's whole-js
  fold because it measures the bare feature shard files, not their `ClientAssets`
  envelopes; both ceilings are pinned and both gates run.
- **minifier hash granularity:** the whole `JSMinify.swift` file is hashed, so a comment
  edit requires the re-emit ceremony even when the emitted bytes are unchanged.

## 14.2.0 — iOS resume and stale-token recovery

`visibilitychange` / `pageshow` trigger an immediate reconnect (or a 4 s
resume-pong probe of an open socket) and `reloadWhenServerReachable` reloads once
after two refused opens when `HEAD /ui/webui-kernel.js` answers below 500, guarded
by a 15 s `sessionStorage` cooldown.
