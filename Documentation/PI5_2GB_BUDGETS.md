# 2 GB Raspberry Pi 5 budgets

this document reproduces the §0.2 hard-budget table for the **2 GB raspberry pi 5**
floor, names the enforcement mechanism and — where one exists today — the gate
that measures each row, and records the baseline measured at `06b9eb9` plus the
first readings from `designer/perf-gate.mjs`. a row with no gate yet is marked
`enforced by <slice>`: nothing in this table reads as already-measured when it is
not.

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
  `webui-engine.js` pre-grows **8 MiB per island** today (`ensureIslandMemory`) —
  four islands burn 32 MiB before painting a pixel (`D6` removes it).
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
| Server-Only | Concurrent Argon2id KDFs (`Argon2Parameters.interactive`, 19 MiB each) | **1 permit (19 MiB)** | 19 MiB transient | `BoundedPasswordVerifier(permits: 1, executor: PasswordThreadPoolService(numberOfThreads: 1))` |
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

the adaptive constrained tier (`data-perf-tier="constrained"`) is not a budget
row but part of §0.2: at boot the engine inspects `navigator.deviceMemory <= 2`,
`navigator.hardwareConcurrency <= 4` and the WebGL renderer string
(`SwiftShader`/`llvmpipe`), then selects Canvas 2D over software WebGL, disables
`backdrop-filter: blur(...)` and multi-pass shadows, clamps DPR during drags, and
enforces the 1-worker / 16-tile / 32-MiB bitmap caps. it is `enforced by D4`; no
gate measures the tier selection today.

## enforcement and gate status, row by row

"today" in the table below is `06b9eb9`, the baseline this document was written
against; the table is kept as provenance, not as a claim about 8.0. at the 8.0
closeout the mechanisms named "enforced by \<slice\>" have landed:

| budget row | mechanism at 8.0 | gate at 8.0 |
|---|---|---|
| server rss ≤ 350 MiB (≤ 128 MiB steady) | `WebUIServerConfig.pi5_2GB` pins 64 sockets / 128 sessions / 128 KiB frames / 256 KiB-64 frame ring / 64 MiB room cache; `ChunkedUploadConfig.pi5_2GB` pins 4 × 256 MiB uploads | no board rss measurement; `plugin budget` measures artifact bytes, not process rss |
| argon2id 1 permit (19 MiB) | `BoundedPasswordVerifier(permits: 1, executor: PasswordThreadPoolService(numberOfThreads: 1))` is the documented 2 GB deployment shape (`DEPLOYMENT_PI5.md`) | no board KDF latency measurement |
| 64 sockets / 128 sessions / 128 KiB frame | `ConnectionGate`, `EventRouter` LRU, `maxFrameSize`/`maxBinaryFrameSize` in the preset | `BinaryWebSocketTests` + `gate smoke`/`fullstack-smoke` |
| per-socket outbound ring 256 KiB / 64 frames | `OutboundRing` coalesces presence and evicts a wedged socket (`1011`) | `BinaryWebSocketTests` |
| room cache ≤ 64 MiB | `RoomDirectory` evicts idle rooms to `DiskWALStore` after 60 s | `RoomLifecycleTests` |
| 256 KiB buffered POST / 64 KiB stream chunk | `ChunkedUploadStore` streams 64 KiB `PATCH` slices; buffered bodies stay under `maxBodyBytes` | `ChunkedUploadAndRangeTests` + `media-pipeline-probe` 71/0 |
| client tab ≤ 192 MiB | no whole-tab gate; js heap is measured by `perf-gate.mjs` | `perf-gate.mjs` (js heap only) |
| wasm32 linear memory ≤ 64 MiB | 2 MiB start / 1 MiB constrained, 256 KiB growth, 64 MiB quarantine ceiling | `wasm-kernel-probe`, `phase2`/`phase3` wasm readings |
| bitmap/texture LRU ≤ 32 MiB | `BitmapLRU` strict byte accounting + `imageBitmap.close()` | `CanvasTests` |
| tile cache ≤ 16 × 512² | `TilePool` | `CanvasTests` |
| ≤ 1 lazy worker | one `webui-worker.js`, idle-reaped at 30 s | `phase4` (worker target gone after idle) |
| live dom nodes ≤ 1,500 | viewport virtualizers in the workspace engines | `perf-gate.mjs`, `phase1`/`phase4` |
| frame p99 ≤ 16.6 ms | Canvas 2D/WebGL2 display lists + coalesced pointer | `phase1`–`phase5` (macOS, throttled) |
| OPFS ≤ 128 MiB LRU, ≥ 500 ms coalesce | `webui-worker.js` LRU + the link shim's coalesced IndexedDB log | `generic-link-offline-probe` |
| co-hosted ≤ 1,450 MiB | no combined measurement | none — board sign-off owed |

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
mentions of `@Test` in comments, not declarations:
`Tests/WebUIHostTests/CeremonyParityTests.swift:12`,
`Tests/WebUIHostTests/HostTests.swift:5`, and
`Tests/WebUIStateTests/StateTests.swift:5`. per target, `WebUIHostTests` declares
86 and runs 84; `WebUIStateTests` declares 66 and runs 65; every other target
matches exactly. the 21 `.enabled(if:)` traits all evaluated true on this host,
and the five `.disabled(` hits in `Tests/` are `.disabled()` view-modifier calls,
not disabled traits. so the count is 2,796 grep hits − 3 prose mentions =
**2,793 executed**, and the declared count is not "fixed" to match a quote.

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
- **nothing measures rss, wasm memory, bitmap/tile caches, worker count, frame
  p99, OPFS size, or the co-hosted total yet.** those rows stay `enforced by
  <slice>` until their gate lands, and the real board reading is recorded by
  `D22`.

## how to run

```bash
swift test
swift package plugin budget
node designer/perf-gate.mjs
node designer/perf-gate.mjs --self-test
```

the perf gate builds, serves `WebUISmokeTest` on `:9124` with a
`WEBUI_SMOKE_NONCE` identity, drives headless chromium, and tears its child down
(the gate fails if `:9124` is still open afterwards). `:9123` belongs to
`designer/browser-smoke.mjs` and `:9125` is the self-test's synthetic page, so no
two gates can collide. `--self-test` exits non-zero on purpose — it proves the
gate's failure direction.
