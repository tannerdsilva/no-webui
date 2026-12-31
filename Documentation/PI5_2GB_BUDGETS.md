# 2 GB Raspberry Pi 5 budgets

this document reproduces the §0.2 hard-budget table for the **2 GB raspberry pi 5**
floor, names the enforcement mechanism and — where one exists today — the gate
that measures each row, and records the baseline measured at `06b9eb9` plus the
first readings from `designer/perf-gate.mjs`. a row with no gate yet is marked
`enforced by <slice>`: nothing in this table reads as already-measured when it is
not.

> **not measured on a board.** no physical raspberry pi 5 reading exists in this
> repository. `designer/pi5-board-gate.mjs` is the procedure that closes the gap;
> until a maintainer runs it on a board and commits the record, the board columns
> below read `not measured`, and every number this document calls measured was
> measured on arm64 macOS.

## the floor

a **2 GB raspberry pi 5** (`BCM2712`: 4× Cortex-A76 @ 2.4 GHz, VideoCore VII GPU
with OpenGL ES 3.1 / Vulkan 1.2 via Mesa V3D, **2,048 MiB unified LPDDR4X-4267**
shared across linux kernel, compositor, cpu and gpu framebuffers/textures,
frequently booting from microSD) is the non-negotiable deployment floor for
**both** client and server.

the invariants that drive the architecture:

- **unified 2 GB ram.** gpu textures, canvas 2d backing stores, chromium's gpu
  process, v8 heaps, wasm32 linear memory, the linux page cache and (co-hosted)
  the swift server all draw from the same 2,048 MiB pool.
- **wasm32 linear memory never shrinks.** once `memory.grow()` commits pages, the
  os never reclaims them until the wasm instance/worker terminates.
  the `.islands` module (`designer/assets/engine/features/islands.js`) starts
  each island at **2 MiB** (1 MiB on the constrained tier), grows in 256 KiB
  steps and quarantines above 64 MiB (`ISLAND_MEMORY_START` /
  `ISLAND_MEMORY_CEILING`); four islands commit 8 MiB
  before painting a pixel, and that commitment is not returned mid-session.
- **no reliable webgpu on rpi os chromium.** VideoCore VII on Mesa V3D supports
  hardware-accelerated Skia Canvas 2D and OpenGL ES 3.1 / WebGL2 (`≤ 4096×4096`
  textures), **not** production WebGPU. software WebGL (`SwiftShader`/`llvmpipe`)
  drops below 3 fps on Cortex-A76 and is detected and bypassed in favor of
  Canvas 2D.
- **v8 isolate cost per web worker.** each worker allocates ~15–25 MiB of v8
  isolate overhead plus its own wasm memory; the cap is **≤ 1** lazy background
  compute worker, idle-terminated after 30 s to return its memory to the os.
- **microSD flash write amplification.** flushing IndexedDB or a server WAL on
  every 16 ms pointer drag or keystroke stalls I/O queues and wears out SD cards;
  writes coalesce over 500–1,000 ms windows.
- **build host mandatory.** `swift-syntax` peak compile ram already OOMs 4 GB pis
  (`Documentation/DEPLOYMENT_PI5.md`); on 2 GB native builds are forbidden —
  cross-compile static linux `aarch64` server binaries and Embedded WASM modules
  on the build host and deploy artifacts only.

## the hard budgets (§0.2, verbatim)

| Deployment Role | Subsystem | Hard Ceiling | Steady Target | Enforcement Mechanism |
|---|---|---|---|---|
| **Server-Only (2 GB Pi 5)** | Total Swift process RSS (`WebUIServer` + `DocumentHub` + `Auth`) | **≤ 350 MiB** | **≤ 128 MiB** | `WebUIServerConfig.pi5_2GB` preset + bounded room cache + streaming uploads |
| Server-Only | Concurrent Argon2id KDFs (`Argon2Parameters.interactive`, 19 MiB each) | **1 permit (19 MiB)** | 19 MiB transient | `BoundedPasswordVerifier(permits: 1, executor: PasswordThreadPoolService(numberOfThreads: 1).executor)` |
| Server-Only | Open sockets / render sessions / WS frame cap | **64 sockets / 128 sessions / 128 KiB frame** | < 10 MiB buffers | `ConnectionGate`, `EventRouter` LRU, NIO frame decoder `1009` close |
| Server-Only | Per-socket outbound ring buffer | **256 KiB (or 64 frames)** | < 16 KiB | Presence coalescing (1 slot/peer) + slow-consumer disconnect |
| Server-Only | Active room memory cache | **≤ 64 MiB total** | < 24 MiB | Idle rooms flush binary snapshot + WAL to disk after 60 s and evict RAM |
| Server-Only | Buffered HTTP POST vs. Streaming Upload | **256 KiB buffered / 64 KiB stream chunk** | 64 KiB per upload | `UploadRoute` streams chunks directly to disk/store; zero whole-file RAM buffering |
| **Client-Only (2 GB Pi 5 Chromium)** | Whole app tab (JS heap + Wasm + DOM + Canvas + GPU + Worker) | **≤ 192 MiB** | **≤ 96 MiB** | Playwright Chromium CDP `Memory` + V8/Wasm telemetry gate (`perf-gate.mjs`) |
| Client-Only | Wasm32 linear memory (single Workspace Kernel) | **≤ 64 MiB hard** | **≤ 24–32 MiB** | Dynamic allocator, zero bitmaps in Wasm RAM, fix `ensureIslandMemory` (1–2 MiB start) |
| Client-Only | Decoded `ImageBitmap` / GPU texture LRU cache (JS handle table) | **≤ 32 MiB decoded RGBA** | **≤ 16 MiB** | Explicit `BrowserHandle` LRU calling `imageBitmap.close()` on eviction |
| Client-Only | Offscreen Canvas/Tile cache (VideoCore VII VRAM) | **≤ 16 tiles × 512×512 (16 MiB)** | **≤ 8 tiles (8 MiB)** | DPR capped `min(dpr, 2.0)` (1.0x @ 1080p = 8 MiB backbuffer); evict on `visibilitychange` |
| Client-Only | Background Web Workers | **≤ 1 lazy worker** | **0 idle** | Spawned on demand for heavy formula/export/filter; `.terminate()` after 30 s idle |
| Client-Only | Live DOM nodes in viewport | **≤ 1,500 nodes** | **≤ 600 nodes** | Strict 1D/2D viewport virtualization for lists > 100 items / grids > 50 rows |
| Client-Only | Frame time @ 1080p on Cortex-A76 (60fps = 16.6 ms) | **p99 ≤ 16.6 ms** | **p95 ≤ 10 ms; 0% CPU idle** | On-demand dirty-rect rAF (no idle spin), batched binary Display List, zero per-frame JS allocs |
| Client-Only | Client storage (IndexedDB + OPFS) & SD-card wear | **≤ 128 MiB OPFS LRU; ≥ 500 ms write coalesce** | < 32 MiB | Coalesce op-log writes every 500 ms–1 s (never per-pointermove); `storage.estimate()` guard |
| **Co-Hosted (Client + Server on SAME 2 GB Pi 5)** | Combined allocation (Kernel/Wayland 400 + Chromium 650 + App Tab 160 + Swift Server 96 + Caddy 40) | **≤ 1,450 MiB total** | **≤ 1,350 MiB** | Leaves **≥ 600 MiB** for Linux page cache & transient spikes without swap thrash |

the adaptive constrained tier (`data-perf-tier="constrained|full"`) is not a
budget row but part of §0.2: at boot the engine inspects
`navigator.deviceMemory <= 2` and `navigator.hardwareConcurrency <= 4` and
stamps `data-perf-tier` on `<html>` (`designer/assets/webui-kernel.js`); the
constrained tier drops `backdrop-filter: blur(...)` and the shadow tokens in the
sheet and clamps DPR to 2 in the surface shim; the 16-tile `TilePool` and
32-MiB `BitmapLRU` caps are unconditional. it is `enforced by D4`; no gate
measures the tier selection today.

## enforcement and gate status, row by row

"today" in the table below is `06b9eb9`, the baseline this document was written
against; the table is kept as provenance, not as a claim about 8.0. at the 8.0
closeout the mechanisms named "enforced by \<slice\>" have landed:

| budget row | mechanism at 8.0 | gate at 8.0 |
|---|---|---|
| server rss ≤ 350 MiB (≤ 128 MiB steady) | `WebUIServerConfig.pi5_2GB` pins 64 sockets / 128 sessions / 128 KiB frames / 256 KiB-64 frame ring / 64 MiB room cache; `ChunkedUploadConfig.pi5_2GB` pins 4 × 256 MiB uploads | no board reading yet; `designer/pi5-board-gate.mjs` reads `/proc/<pid>/status` `VmRSS`/`VmHWM`/`Threads` when run on a board (`plugin budget` measures artifact bytes, not process rss) |
| argon2id 1 permit (19 MiB) | `BoundedPasswordVerifier(permits: 1, executor: passwordService.executor)` beside `let passwordService = PasswordThreadPoolService(numberOfThreads: 1)` is the documented 2 GB deployment shape (`DEPLOYMENT_PI5.md`) | no board KDF latency measurement |
| 64 sockets / 128 sessions / 128 KiB frame | `ConnectionGate`, `EventRouter` LRU, `maxFrameSize`/`maxBinaryFrameSize` in the preset | `BinaryWebSocketTests` + `gate smoke`/`fullstack-smoke` |
| per-socket outbound ring 256 KiB / 64 frames | `OutboundRing` coalesces presence and evicts a wedged socket (`1011`) | `BinaryWebSocketTests` |
| room cache ≤ 64 MiB | `RoomDirectory` evicts idle rooms to `DiskWALStore` after 60 s | `RoomLifecycleTests` |
| 256 KiB buffered POST / 64 KiB stream chunk | `ChunkedUploadStore` streams 64 KiB `PATCH` slices; buffered bodies stay under `maxBodyBytes` | `ChunkedUploadAndRangeTests` + `media-pipeline-probe` 71/0 |
| client tab ≤ 192 MiB | no whole-tab gate; js heap is measured by `perf-gate.mjs` | `perf-gate.mjs` (js heap only); `pi5-board-gate.mjs` records `JSHeapUsedSize` + `Memory.getDOMCounters` on a board |
| wasm32 linear memory ≤ 64 MiB | 2 MiB start / 1 MiB constrained, 256 KiB growth, 64 MiB quarantine ceiling | `wasm-kernel-probe`, `phase2`/`phase3` wasm readings |
| bitmap/texture LRU ≤ 32 MiB | `BitmapLRU` strict byte accounting + `imageBitmap.close()` | `CanvasTests` |
| tile cache ≤ 16 × 512² | `TilePool` | `CanvasTests` |
| ≤ 1 lazy worker | one `webui-worker.js` carries chunked compute and coalesced OPFS in a single isolate (`N3a`; the sync/OPFS pair is deleted), idle-reaped at 30 s | `phase4` (worker target gone after idle) |
| live dom nodes ≤ 1,500 | viewport virtualizers in the workspace engines | `perf-gate.mjs`, `phase1`/`phase4` |
| frame p99 ≤ 16.6 ms | Canvas 2D/WebGL2 display lists + coalesced pointer | `phase1`–`phase5` (macOS, throttled); `pi5-board-gate.mjs` rAF p50/p95/p99 on a board |
| OPFS ≤ 128 MiB LRU, ≥ 500 ms coalesce | `webui-worker.js` LRU + the link shim's coalesced IndexedDB log | `generic-link-offline-probe` |
| co-hosted ≤ 1,450 MiB | no combined measurement | none — board sign-off owed; `pi5-board-gate.mjs` records the server and tab halves, not the kernel/compositor/Caddy total |

**no physical Pi 5 reading is recorded anywhere in this repository.** every
timing and memory row above that has a gate was measured on arm64 macOS (Apple
silicon), usually under Chromium `--cpu-throttle=4`; the Pi 5 numbers remain
projected. see `DEPLOYMENT_PI5.md` → "measured vs projected".

the historical table follows.

| budget row | enforcement today | gate today |
|---|---|---|
| server rss ≤ 350 MiB (≤ 128 MiB steady) | `WebUIServerConfig` exposes `maxConnections`, `maxSessions`, `maxHandlers`, `readIdleSeconds`, `maxBodyBytes`, `maxFrameSize`; there is **no** `pi5_2GB` preset and no rss measurement. `enforced by D9` (preset); measured by `D22` hardware sign-off | none |
| argon2id 1 permit (19 MiB) | `BoundedPasswordVerifier(permits:)` and `PasswordThreadPoolService(numberOfThreads:)` exist; the 1-permit value is deployment configuration, not a preset. `enforced by D9`/`D22` deployment preset | none |
| 64 sockets / 128 sessions / 128 KiB frame | `ConnectionGate` bounds accepted sockets at admission (`maxConnections`), `EventRouter` evicts LRU past `maxSessions`, `maxFrameSize` defaults 256 KiB. the 64/128/128 KiB values and the `1009` refusal are not enforced today — `enforced by D9` | none |
| per-socket outbound ring 256 KiB / 64 frames | no ring today: text-only websocket transport, global `broadcast` and single-session `refresh`. `enforced by D9` | none |
| room cache ≤ 64 MiB | no rooms today. `enforced by D11` (idle WAL/snapshot eviction after 60 s) | none |
| 256 KiB buffered POST / 64 KiB stream chunk | `maxBodyBytes` defaults 1 MiB and the body is buffered whole; no streaming route. `enforced by D18` | none |
| client tab ≤ 192 MiB (≤ 96 MiB steady) | no whole-tab measurement today. `perf-gate.mjs` measures the js heap only, which is one component of the tab. whole-tab `enforced by D22` hardware sign-off | `designer/perf-gate.mjs` measures `JSHeapUsedSize` ≤ 64 MiB (the wasm/bitmap/gpu components are not in that metric) |
| wasm32 linear memory ≤ 64 MiB (24–32 steady) | engine pre-grows 8 MiB per island today; no wasm-memory measurement. `enforced by D6` (dynamic allocator, 1–2 MiB start); measured by `D8`/`D22` | none |
| bitmap/texture LRU ≤ 32 MiB | no bitmap cache today. `enforced by D6`/`D7` (`BrowserHandle` LRU + `imageBitmap.close()`) | none |
| tile cache ≤ 16 × 512×512 | no tile cache today. `enforced by D8` | none |
| ≤ 1 lazy worker | no worker today. `enforced by D14` (1-worker formulas); `D22` hardware sign-off | none |
| live dom nodes ≤ 1,500 (≤ 600 steady) | `designer/perf-gate.mjs` measures `document.getElementsByTagName("*").length` on the `WebUISmokeTest` page: **564** at `06b9eb9`. app-page virtualization `enforced by D13`/`D14` | `designer/perf-gate.mjs` (`≤ 1,500` elements, smoke page) |
| frame p99 ≤ 16.6 ms (p95 ≤ 10 ms) | no frame-time gate today. `enforced by D8` (`p95`/`p99` under cpu throttle) and `D22` hardware sign-off | none |
| OPFS ≤ 128 MiB LRU, ≥ 500 ms write coalesce | `webui-shell.js` caches two static urls; no IndexedDB/OPFS writer, no coalescing. `enforced by D12` | none |
| co-hosted ≤ 1,450 MiB total | no combined client + server measurement. `enforced by D22` hardware sign-off | none |

## the board gate (`designer/pi5-board-gate.mjs`)

`designer/pi5-board-gate.mjs` is the physical telemetry harness. it runs on the
workstation and drives the board over `ssh`; nothing is installed on the board
except the sampler script it writes to `/tmp/webui-pi5-gate/sampler.mjs`. node 22
on both ends (the CDP client is the global `WebSocket`), no npm, no playwright.

### two modes

| mode | what it does | exit |
|---|---|---|
| `--dry-run` (the default with no `--host`) | validates the harness locally — node ≥ 22, `ssh` on `PATH`, the wasm artifacts and the seven JS surfaces present, and the exact serialized sampler runs its `--plan` — then prints the ssh shape, the `/proc` fields, the CDP calls, the frame method and the JSON schema. measures nothing. | `0` only if every locally checkable prerequisite holds |
| `--host user@pi5` | measures the board: server rss, tab memory + dom, frame percentiles. prints one JSON record and writes `designer/pi5-board-<timestamp>.json`. | `0` measured · `2` ssh unreachable · `3` a requested metric was skipped |

### what each metric means

- **server rss** — the `/proc/<pid>/status` field `VmRSS` (resident set in KiB:
  the kernel's accounting for that process, shared pages included, so it is
  comparable to the `≤ 350 MiB` / `≤ 128 MiB` rows for the Swift process alone,
  not to the whole board). `VmHWM` is the peak high-water mark and `Threads` the
  thread count. `VmRSS` is sampled at 1 Hz for `--duration` seconds; the record
  keeps before/after plus min/median/max.
- **tab memory and dom** — CDP `Performance.getMetrics` → `JSHeapUsedSize`, and
  `Memory.getDOMCounters` → `documents`, `nodes`, `jsEventListeners`. the JS heap
  is **one component** of the `≤ 192 MiB` whole-tab budget: wasm linear memory,
  GPU textures, canvas backing stores and worker isolates are outside it. the
  DOM node count is elements **and** text nodes, so it is not the `≤ 1,500`
  element count `perf-gate.mjs` asserts.
- **frame times** — a `requestAnimationFrame` delta array over 600 frames (601
  rAF callbacks), sorted ascending, nearest-rank percentiles
  (`index = ceil(p·n) − 1`): p50/p95/p99 plus max. the default launch is
  `--headless=new`, whose rAF cadence is the renderer's, not the VideoCore VII
  compositor's; pass `--headed` on a board with a display for the compositor
  path, and the record names the mode.

### the command a maintainer runs on the board

```bash
# once, on the board: node 22 and chromium present, the server already listening
ssh user@pi5 'node --version && command -v chromium'

# from the workstation, in the repo:
node designer/pi5-board-gate.mjs --dry-run
node designer/pi5-board-gate.mjs --host user@pi5 --port 9123 --duration 60
```

the pid is discovered from `ss -ltnp` on `--port` (fallback
`lsof -tiTCP:<port> -sTCP:LISTEN`), so the gate measures the server actually
serving that port rather than a pid guessed from its name; `--pid` overrides the
lookup. `--url` points at a page other than `/`, `--ssh-port` selects a non-22
ssh port, and `--tab-timeout` (seconds, default 180) bounds the tab phase. the
`--duration` window should be at least as long as the tab phase, since the rss
samples stop when it ends even if the tab phase runs on.

### the JSON record

```
{
  "schema": "webui.pi5-board-gate/1",
  "timestamp": "<ISO-8601 UTC>",
  "host": "<user@host>",
  "board": {
    "kernel": "<uname -srm>",
    "node": "<node --version on the board>",
    "memTotalMiB": "<integer, /proc/meminfo MemTotal / 1024>",
    "chromium": "<absolute chromium path, or null>",
    "chromiumVersion": "<chromium --version output, or null>"
  },
  "server": {
    "pid": "<integer>",
    "port": "<integer>",
    "samples": "<integer, 1 Hz VmRSS samples during the window>",
    "rssKb": { "before": "<integer>", "min": "<integer>", "median": "<integer>", "max": "<integer>", "after": "<integer>" },
    "vmHWMKb": { "before": "<integer>", "after": "<integer>" },
    "threads": { "before": "<integer>", "after": "<integer>" }
  },
  "tab": {
    "jsHeapUsedSizeB": "<integer, Performance.getMetrics>",
    "dom": { "documents": "<integer>", "nodes": "<integer>", "jsEventListeners": "<integer>" },
    "targets": "<integer, Target.getTargets length>",
    "mode": "headless|headed"
  },
  "frames": {
    "count": "<integer, 600 when the window completes>",
    "p50Ms": "<number>", "p95Ms": "<number>", "p99Ms": "<number>", "maxMs": "<number>",
    "method": "requestAnimationFrame delta array, sorted, nearest-rank percentiles"
  },
  "status": "measured|partial",
  "skipped": ["<reason>", "..."]
}
```

a missing metric is `null` and named in `skipped`; the run prints `SKIP (reason)`
and exits `3`. nothing is ever filled in: a skipped server rss leaves
`"server": null` and a failed CDP attach leaves `"tab": null` / `"frames": null`
with the CDP reason in `skipped`. the record is written under `designer/` and is
not git-ignored — commit it only when it is a real board reading you intend to
cite.

### board readings

| metric | ceiling | board reading |
|---|---|---|
| server `VmRSS`, steady | ≤ 128 MiB | `not measured` |
| server `VmRSS`, hard | ≤ 350 MiB | `not measured` |
| tab `JSHeapUsedSize` (one component of the whole-tab row) | — | `not measured` |
| tab DOM nodes (`Memory.getDOMCounters`, elements + text) | — | `not measured` |
| frame p95 @1080p | ≤ 10 ms | `not measured` |
| frame p99 @1080p | ≤ 16.6 ms | `not measured` |

every row above reads `not measured` because no `--host` run has been made
against a pi 5. the harness is the procedure, not the reading; the columns move
only when a maintainer runs it on a board and commits the record.

## baseline at `06b9eb9`

measured on this host at commit `06b9eb9` (`master`, clean tree).

### build

```
swift build
Build complete! (4.84 sec)
```

the 4.84 s is an incremental build. build time is not a gate; it is recorded
because the plan's §0 quoted a cold-ish 13.89 s and a later reader should know
which number they are comparing against.

### test

`swift test` exits `0`. ten test executables run:

| run | tests |
|---|---|
| 1 | 6 |
| 2 | 2173 |
| 3 | 65 |
| 4 | 232 |
| 5 | 10 |
| 6 | 84 |
| 7 | 105 |
| 8 | 21 |
| 9 | 75 |
| 10 | 22 |
| **total** | **2,793** |

`grep -rc '@Test' Tests/` sums to **2,796** hits. the 3-hit gap is three prose
mentions of `@Test` in comments, not declarations. the three files that held them
(`CeremonyParityTests.swift`, `HostTests.swift` and `StateTests.swift`) then lived
in the `WebUIHostTests` and `WebUIStateTests` targets — both targets were deleted
later, so those files cannot be re-read at this tree
(`CeremonyParityTests.swift` now lives under `Tests/WebUIServerTests/`). per target,
`WebUIHostTests` declares 86 and runs 84; `WebUIStateTests` declares 66 and runs
65; every other target
matches exactly. the 21 `.enabled(if:)` traits all evaluated true on this host,
and the five `.disabled(` hits in `Tests/` are `.disabled()` view-modifier calls,
not disabled traits. so the count is 2,796 grep hits − 3 prose mentions =
**2,793 executed**, and the declared count is not "fixed" to match a quote.

at this tree the same recipe reads **5,978 `@Test` lines / 5,977 executed tests**
across six target runs under `WEBUI_STRICT_TESTS=1` — 316 + 4,206 + 640 + 139 + 321 +
355 = 5,977, 0 failures; the one non-declaration line is the comment at
`Tests/WebUIServerTests/CeremonyParityTests.swift:11`.

### shipped-surface budget

`swift package plugin budget` → `PASS — every shipped surface is within its
pinned ceiling.`

```
── webui shipped-surface budget ─────────────────────────────────
  surface          raw      gzip  verdict     source            pinned
  engine         82603     18900  ok/ok       served            raw≤82700 gz≤19000
  engineExt      43676      9979  ok/ok       served            raw≤43700 gz≤10000
  sheet         325938     45647  ok/ok       served            raw≤335000 gz≤49500
  shell           1514       539  ok/ok       served            raw≤1700 gz≤650
  webui-assets.json/ProbeAsset        32        52  ok          manifest          unpinned
  webui-assets.json/PasskeysJS      5590      1861  ok          manifest          raw≤12000
  WebUIValidateIsland.wasm    359860         —  ok                            per-file ≤ 400000
  WebUIWidthProbeIsland.wasm    352225         —  ok                            per-file ≤ 400000
  WebUIChartIsland.wasm    675862         —  ok                            per-file ≤ 700000
  WebUICounterIsland.wasm    383978         —  ok                            per-file ≤ 400000
─────────────────────────────────────────────────────────────────
```

these are the `06b9eb9` bytes. the current artifact table is under **shipped
surfaces at `70052d3`** below.

### perf gate, first readings

`node designer/perf-gate.mjs` → PASS, exit `0`:

```
=== 2 GB pi 5 client budget gate ===
host: arm64 macOS workstation — proxy for a 2 GB pi 5, not the pi 5 itself
  PASS server ready on :9124 (nonce-identified, not a stale process)
  PASS rAF instrument live (one forced frame moved the counter 0 -> 1)
  PASS dom nodes: 564 ≤ 1500
  PASS idle rAF delta: 0 over 2000 ms idle (settle 1500 ms)
  PASS js heap: 1870060 B (1.78 MiB) ≤ 67108864 B (64 MiB), GC forced: yes
  INFO cpu throttle: requested rate 4, observed 2.60x (18 ms -> 47 ms; not a calibrated 4x)
PERF GATE PASS
  PASS port 9124 free after teardown
```

the three measurements are defined literally:

1. **dom nodes** — `document.getElementsByTagName("*").length` after a 1,500 ms
   settle (the settle opens after every declared island region reached a terminal
   state). measured **564** elements. for reference, CDP's `Nodes` performance
   metric (elements + text nodes) read **1,046** on the same page — also under
   `1,500`, but the gate uses the element count its definition names.
2. **idle rAF callbacks** — `page.addInitScript` wraps
   `window.requestAnimationFrame` in a counting pass-through before any page
   script runs. a forced frame proves the counter is live, then a **2,000 ms**
   window with no input and no navigation is sampled on both sides. delta
   **0**. the engine only schedules rAF for pointer-move coalescing and selection
   quotes, so a quiet page schedules none.
3. **js heap** — CDP `Performance.enable` + `Performance.getMetrics` on the page
   session, `JSHeapUsedSize` = **1,870,060 B (1.78 MiB)** ≤ **67,108,864 B
   (64 MiB)**, sampled after `HeapProfiler.collectGarbage` (gc forced: yes). a
   separate probe confirmed this metric equals `Runtime.getHeapUsage.usedSize`
   exactly and that the cdp session sees the page's own dom (564 elements), so the
   reading is the page's heap and not an empty target's.

the cpu throttle is evidence, not a gate: `Emulation.setCPUThrottlingRate
{rate: 4}` produced an observed **2.60x** slowdown on a fixed 30,000,000-iteration
workload (18 ms → 47 ms). repeated runs read 2.59x, 2.60x and 2.72x, so rate 4 is
~2.6x on this host, never a calibrated 4x.

### negative control

`node designer/perf-gate.mjs --self-test` serves a synthetic page built to
violate all three ceilings and exits **1** with every criterion reported failed:

```
=== perf gate self-test: deliberately bad synthetic page ===
serving > 1500 nodes + a rAF loop + heap ballast on :9125 ...
  FAIL dom nodes: 1607 > 1500
  FAIL idle rAF delta: 89 over 2000 ms idle (settle 1500 ms) — expected 0
  FAIL js heap: 149609516 B (142.68 MiB) > 67108864 B (64 MiB), GC forced: yes
  (settle 1500 ms, idle window 2000 ms, gc forced: yes)
SELF-TEST PASS — the gate reported all 3 criteria as failed on a page that violates all 3
```

if any criterion passes on that page the self-test exits `2` instead: a criterion
that cannot fail is blind, not green.

## shipped surfaces at `70052d3` (wave-3 base)

re-measured with `swift package plugin budget` on this host; the island rows
are the stripped artifacts under
`.build/out/Products/Release-webassembly-wasm32/` at `70052d3` and the pin
columns are `WebUIBudgetPlugin`'s; the JS rows are the asset tool's
served-byte measurement. these are **build artifacts** — what a client
downloads and what the wasm loader maps — not board readings. this table is a
measurement, so re-run the gate rather than trusting it.

### capability islands (stripped wasm)

| artifact | raw | pinned | headroom |
|---|---:|---:|---:|
| `WebUICanvaWorkspaceIsland.wasm` | 563,602 | 563,700 | 98 |
| `WebUIWorkspacesIsland.wasm` | 669,802 | 674,600 | 4,798 |
| `WebUISignatureIsland.wasm` | 454,349 | 454,900 | 551 |
| `WebUIEditorIsland.wasm` | 698,819 | 702,700 | 3,881 |
| `WebUIChartIsland.wasm` | 700,840 | 707,000 | 6,160 |
| `WebUICounterIsland.wasm` | 411,088 | 414,300 | 3,212 |
| `WebUIValidateIsland.wasm` | 384,028 | 400,000 | 15,972 |
| `WebUIWidthProbeIsland.wasm` | 376,998 | 400,000 | 23,002 |

the two tight rows are the canva workspace (98 B under its pin) and the
signature island (551 B): neither has room for a new field without a budget
decision.

### the JS surfaces (the Hard JS Boundary)

re-measured with `swift package plugin budget` (the pins
are the plugin's; the flat `webui-engine.js` and `webui-engine-ext.js` are deleted —
`/ui/webui-engine.js` is a zero-duplication alias of the kernel). the kernel, sheet
and whole-js rows below are re-measured 2026-12-29 at the wave-3A base (`2beb5cdc`);
the other rows are unchanged since the post-r2 R3-PIN re-freeze (2026-12-26,
`ce646c5c`):

| surface | raw | gzip | brotli | pinned |
|---|---:|---:|---:|---|
| `webui-kernel.js` | 116,505 | 30,059 | 26,107 | raw ≤ 117,700 · gz ≤ 30,400 · br ≤ 26,400 |
| `webui-anchor-fallback.js` | 3,381 | 1,503 | 1,326 | raw ≤ 3,500 · gz ≤ 1,700 · br ≤ 1,500 |
| `webui-shell.js` | 3,560 | 1,172 | 1,018 | raw ≤ 3,700 · gz ≤ 1,300 · br ≤ 1,200 |
| `webui-abi-surface.js` | 54,642 | 15,275 | 13,592 | raw ≤ 55,200 · gz ≤ 15,500 · br ≤ 13,800 |
| `webui-abi-link.js` | 16,054 | 4,429 | 3,974 | raw ≤ 16,300 · gz ≤ 4,600 · br ≤ 4,100 |
| `webui-worker.js` | 8,245 | 2,547 | 2,281 | raw ≤ 8,400 · gz ≤ 2,700 · br ≤ 2,400 |
| `webui-dev-hud.js` | 8,754 | 3,192 | 2,822 | raw ≤ 8,900 · gz ≤ 3,300 · br ≤ 3,000 |
| **whole-js aggregate** | **303,623** | **84,677** | **74,435** | **15 members + installer 508/221/171 · raw ≤ 306,700 · gz ≤ 85,600 · br ≤ 75,200** |

the aggregate is the **whole-js fold** (WA-21): the 7 surfaces + the 7
non-retired client modules + passkeys (served == source, not minified) + the
shard installer overhead (508 raw / 221 gz / 171 br) = **15 members**, folded to
303,623 raw / 84,677 gz / 74,435 br; the ceilings are 306,700 raw / 85,600 gz /
75,200 br. it is not the kernel freeze's aggregate: `KernelFreeze` folds the same
15 members at their bare sizes (plus the same 508/221/171 B installer) to
302,791 / 84,412 / 74,199 — 832 B raw lower, because the budget measures the
seven feature shards inside their `ClientAssets` envelopes (`KERNEL.md`,
"budget vs freeze"). the old 363,700 / 73,300 pair was the seven-surface-only arithmetic and
is gone. every pinned row follows the headroom policy **smallest hundred at or
above `max(measured + 100, ceil(1%))`** and the plugin enforces that equality on
every measured row (D-B5-1/D-B5-2/D-B5-4/D-B5-5); the one waived row is the
single-bundle union ceiling (1,346,331 B, bounded by the 1,350,000 B round bound).

the sheet (`design-system.css`, 255,749 raw / 38,388 gz / 30,716 br as served —
minified from a 318,641-byte working file by the whitespace-collapsing minifier,
with the dark media token rule derived from the authored `[data-theme="dark"]`
rules — pinned raw ≤ 258,400 / gz ≤ 38,800 / br ≤ 31,100) is served alongside them but
is not one of the seven: the boundary counts JS files. a document that opts into
`.styleSharding(.automatic)` links a render-time pruned shard instead (the
representative blocks dashboard: 40,458 raw, 84.2% pruned; the consumer-shard row
 is pinned 40,458 ≤ 40,900, gz/br n/a — a declared sheet serves identity; the
session's fragments are guarded server-side with a `data-webui-shard-fallback`
full-sheet link once per session).

the build-time page shards (`designer/assets/page-scopes.txt`, one pruned sheet per
scope) are pinned raw/gz/br: the shared page ceiling is 39,100 / 7,800 / 6,900
(heaviest by raw `blocks-sidebar-*`: 38,670 / 7,594 / 6,704; gz/br maxima
`blocks-dashboard`: 7,698 / 6,766) and the showcase shard ceiling
is 99,900 / 16,600 / 14,200 (showcase: 98,829 / 16,405 / 14,031). the page shards
carry the same flat + keyed literal family table as the render-time door
(`CSSRulePruner.runtimeUsedClasses(declaring:)`). a test
recomposes the served sheet from the working file and prunes every scope to re-derive
these numbers (`BudgetAggregateTests.servedSheetAndPageShardsReproduceThePins`).

the single-worker row is now literal: `webui-worker.js` carries both the chunked
compute and the coalesced OPFS access in **one** lazy isolate. the
`webui-abi-sync.js` / `webui-abi-sync-opfs.js` pair is deleted (`N3a`), so the
`≤ 1` worker ceiling no longer depends on which feature a page touches.

## what this host is not

this baseline was measured on an **arm64 macOS workstation**, not a 2 GB
raspberry pi 5. the gate is a proxy, and the real pi 5 run is owed.

what the proxy does not cover:

- **js heap is not the whole tab.** the `≤ 192 MiB` tab budget includes wasm
  linear memory, gpu textures, canvas backing stores, the chromium gpu process and
  workers; `JSHeapUsedSize` sees none of those.
- **headless chromium on apple silicon is not rpi os chromium on VideoCore VII.**
  there is no unified-memory pressure, no Mesa V3D, and no software-WebGL
  (`SwiftShader`/`llvmpipe`) fallback path in the measurement.
- **the dom count is the framework's own smoke fixture**, not a workspace page
  with a virtualized grid or document. the `≤ 600` steady target and the app-page
  ceiling are `D13`/`D14` work, not this gate's.
- **cpu throttle rate 4 is not a calibrated 4x** (~2.6x observed here). the three
  budget assertions are not timing-sensitive, so the throttle is recorded as
  evidence only.
- **the board gate has never run on a board.** `designer/pi5-board-gate.mjs`
  exists and its `--dry-run` passes on this host, but no `--host` run has been
  made against a pi 5: server `VmRSS`/`VmHWM`/`Threads`, tab `JSHeapUsedSize`
  and frame p50/p95/p99 all remain `not measured`. even when it is run it does
  not measure whole-tab memory (wasm linear memory, GPU textures, canvas stores,
  workers), the co-hosted total (kernel/compositor/Caddy), argon2id latency,
  OPFS size, or worker count. the real board reading is still owed by `D22`.

## post-r2 remediation: backend before → after (R5-P3, arm64 macOS, uncontended)

measured by `Tests/WebUIServerTests/Pi5EfficiencyBenchTests.swift` at the R3-PIN
head (`ce646c5c`) against the R0-P1 baseline at `f26c6728`
(`.hermes/hardening-runs/20261226-post-r2-remediation/benchmarks/{baseline-ddd0408e,after}.json`).
median (p95) of the stated iterations; one uncontended run per side on this host
— the board banner above still applies: these are arm64 macOS numbers, not a
board reading.

| path | baseline | after | change |
|---|---|---|---|
| `TableBehaviour.order(rowCells:)` 250 rows | 0.286 ms (p95 0.302) | 0.060 ms (0.064) | 4.8× faster |
| `TableBehaviour.order(rowCells:)` 1,000 rows | 1.106 ms (1.145) | 0.247 ms (0.281) | 4.5× faster |
| `TableBehaviour.order(rowCells:)` 5,000 rows | 6.678 ms (6.751) | 1.334 ms (1.400) | 5.0× faster |
| `TableSort.orderedIndices` 250 rows | 0.060 ms | 0.061 ms | same |
| `TableSort.orderedIndices` 1,000 rows | 0.260 ms | 0.248 ms | 4.6% faster |
| `TableSort.orderedIndices` 5,000 rows | 2.345 ms | 1.337 ms | 1.75× faster |
| `FilterPanel.input(_:labels:)` 500 items × 500 keystrokes | 280.3 µs (p95 344.1; input 187.0, step 93.2) | 117.3 µs (148.9; input 58.8, step 58.4) | 2.4× faster |
| 64-session shard fan-out (4 × ~8 KB, 50 frames) | 33.40 ms (json encode 518 µs; lock hold 0.21 µs) | 32.96 ms (513 µs; 0.21 µs) | same — the bench times the per-session guard + encode, not the grouped `Runner.broadcast` path (covered by `ShardGuardTests`) |
| declared-sheet cache, 1,000 distinct 8-class sets | RSS delta 53.8 MB; cold prune 47.1 ms | RSS delta 3.2 MB; cold prune 47.3 ms | 16.8× less RSS (LRU cap 64) |
| steady-state 50-class `stylesheetURL(declaring:)` | 66.0 µs | 66.8 µs | same (memoised lookup) |
| `@StyleScope` `writeStyles(into:)` degraded scope (`.gridColumns(.adaptive)` + `.color(.primaryStrong)`) | 3.167 µs | 0.042 µs (now compile-time folded, 164 B) | 75× faster (folded scope 0.042 µs unchanged, 99 B) |
| constrained-tier `startViewTransitionCalls` (chromium 390×844, deviceMemory 2 / 4 cores) | 1 | 0 | view transition skipped on the constrained tier |
| constrained-tier `JSHeapUsedSize` / DOM nodes | 2,160,920 B / 3,102 | 2,157,140 B / 3,102 | same |

the table's before/after is a single uncontended capture per side; `Pi5EfficiencyBenchTests`
also holds the hard invariants the optimisations landed — declared-sheet cache
bound (`declaredSheetCount() <= 64`), `pi5_2GB` `maxBodyBytes == 262_144`, the
`@StyleScope` compile-time parity, and the shard-guard single-fallback rule.

## how to run

```bash
swift test
swift package plugin budget
node designer/perf-gate.mjs
node designer/perf-gate.mjs --self-test
node designer/pi5-board-gate.mjs --dry-run
node designer/pi5-board-gate.mjs --host user@pi5 --port 9123 --duration 60
```

the perf gate builds, serves `WebUISmokeTest` on `:9124` with a
`WEBUI_SMOKE_NONCE` identity, drives headless chromium, and tears its child down
(the gate fails if `:9124` is still open afterwards). `:9123` belongs to
`designer/browser-smoke.mjs` and `:9125` is the self-test's synthetic page, so no
two gates can collide. `--self-test` exits non-zero on purpose — it proves the
gate's failure direction.

the board gate is the only entry that leaves this host: `--dry-run` is a local
self-check and the gate this repository can run today; the `--host` form needs a
pi 5 with node 22, chromium, `/proc`, and the server already listening on the
port (`serve` uses `:9123`, so start it there or pass `--port`). its record is
written under `designer/` and is only meaningful when it came from a board.
