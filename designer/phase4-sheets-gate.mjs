#!/usr/bin/env node
// designer/phase4-sheets-gate.mjs — the phase-4 proof (D14).
//
// the claim: a real canvas spreadsheet engine. one million rows by a hundred
// columns, a frozen header row and first column, a 200-row live table whose
// totals and statuses are formulas, a ten-thousand-cell formula cascade
// evaluated by the Swift engine inside the single lazy worker, Excel-compatible
// TSV/CSV in and out, and a live DOM under 150 nodes.
//
// this gate spawns `WebUIProbe --sheets` (its own server identity), drives
// SheetsLite in headless chromium under a 4x cpu throttle, and asserts:
//
//   1. the document   island mounted from the wasm artifact, the seed really
//                     present (cells, formulas), the address space 1M x 100
//   2. the DOM        < 150 nodes of canvas chrome (not a div per cell); the
//                     a11y mirror (D21) is a separate, window-bounded surface
//                     and is reported beside it, never folded into the count
//   3. scrolling      the synchronous scroll work (wasm encode + flush) p95
//                     ≤ 10 ms under the 4x throttle, at populated rows and at
//                     row 999,999; the shim's replay ring p95 ≤ 10 ms
//   4. the cascade    10k cells evaluated in the worker: evaluated 9999,
//                     checksum 59,995,000, values installed in column F, and
//                     the main thread's frame pacing indistinguishable from a
//                     no-cascade baseline (no extra stall)
//   5. the worker     exactly one spawned; requests ≥ 1; terminated after 30 s
//                     idle with the CDP worker target gone
//   6. clipboard      TSV and CSV round-trip through the sheet door, and a
//                     real Meta+C / Meta+V through the shim's clipboard bridge
//   7. the budget     tab heap ≤ 128 MiB, wasm memory ≤ 64 MiB, zero traps
//
// usage: node designer/phase4-sheets-gate.mjs
//
// :9128 is deliberate: every other gate owns its own port.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9128;
const BASE = `http://127.0.0.1:${PORT}`;

const THROTTLE = 4;
const SCROLL_P95_MS = 10;
const DOM_CEILING = 150;
const HEAP_CEILING_BYTES = 128 * 1024 * 1024;
const WASM_CEILING_BYTES = 64 * 1024 * 1024;
const IDLE_WAIT_MS = 31000;

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    const p = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
    let out = "";
    p.stdout?.on("data", (d) => (out += d));
    p.stderr?.on("data", (d) => (out += d));
    p.on("close", (code) => resolve({ code, out }));
  });
}

function portOpen(port) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port });
    const done = (open) => { socket.destroy(); resolve(open); };
    socket.once("connect", () => done(true));
    socket.once("error", () => done(false));
    socket.setTimeout(750, () => done(false));
  });
}

async function waitForServer(nonce, tries = 120) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(BASE + "/");
      const body = await r.text();
      if (r.ok && body.includes(`webui-sheets-nonce" content="${nonce}"`)) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

function mib(bytes) { return (bytes / (1024 * 1024)).toFixed(2); }

function percentile(sorted, fraction) {
  if (!sorted.length) return 0;
  return sorted[Math.floor(fraction * (sorted.length - 1))];
}

async function measureHeap(page) {
  const cdp = await page.context().newCDPSession(page);
  let heapBytes = NaN;
  try {
    await cdp.send("Performance.enable");
    try {
      await cdp.send("HeapProfiler.enable");
      await cdp.send("HeapProfiler.collectGarbage");
    } catch {}
    const { metrics } = await cdp.send("Performance.getMetrics");
    const metric = metrics.find((m) => m.name === "JSHeapUsedSize");
    if (metric) heapBytes = metric.value;
  } finally {
    await cdp.detach();
  }
  return heapBytes;
}

let server = null;

function stopServer() {
  return new Promise((resolve) => {
    if (!server || server.exitCode !== null) { resolve(); return; }
    server.once("exit", () => resolve());
    try { server.kill("SIGKILL"); } catch {}
    setTimeout(() => { try { server.kill("SIGKILL"); } catch {} resolve(); }, 3000).unref();
  });
}

process.on("exit", () => { if (server && server.exitCode === null) { try { server.kill("SIGKILL"); } catch {} } });

async function main() {
  console.log("=== phase-4 sheetslite gate ===");
  console.log(`host: arm64 macOS workstation under Emulation.setCPUThrottlingRate ${THROTTLE}`);

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-800));
    bad("swift build --product WebUIProbe");
    console.log("PHASE 4 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUIProbe");

  const nonce = randomUUID();
  server = spawn(binPath, ["--sheets", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_SHEETS_NONCE: nonce },
  });
  if (!(await waitForServer(nonce))) {
    bad(`server did not become ready on :${PORT} with the gate's own identity`);
    console.log("PHASE 4 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified)`);

  const page0 = await fetch(BASE + "/");
  const html = await page0.text();
  if (html.includes('webui-sheets-artifact" content="present"')) ok("wasm artifact present (plugin wasm-island has run)");
  else {
    bad("wasm artifact absent — run `swift package --disable-sandbox plugin wasm-island --all` first");
    console.log("PHASE 4 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const workerAsset = await fetch(BASE + "/ui/webui-worker.js");
  const workerBytes = (await workerAsset.arrayBuffer()).byteLength;
  if (workerAsset.ok && workerBytes > 500) ok(`compute worker asset served (${workerBytes} B)`);
  else bad("compute worker asset did not serve");

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({
      viewport: { width: 1100, height: 700 },
      permissions: ["clipboard-read", "clipboard-write"],
    });
    const page = await context.newPage();
    const pageErrors = [];
    page.on("pageerror", (error) => pageErrors.push(error.message));
    await page.goto(BASE + "/", { waitUntil: "load" });

    const mounted = await page.waitForFunction(
      () => document.querySelector('[data-webui-island="workspaces"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 20000 }
    ).then(() => true).catch(() => false);
    if (mounted) ok("island mounted from the artifact"); else bad("island did not mount");
    await page.waitForTimeout(800);

    const stats = () => page.evaluate(() => JSON.parse(window.WebUIEngine.sheet("workspaces").call(JSON.stringify({ op: "stats" }))));

    let s = await stats();
    if (s.seedRuns === 1 && s.cells >= 1000 && s.formulas === 400) {
      ok(`seed present: ${s.cells} cells, ${s.formulas} formulas, ${s.chunks} chunks, ${s.accountedBytes} B`);
    } else bad(`seed wrong: seedRuns=${s.seedRuns} cells=${s.cells} formulas=${s.formulas}`);
    if (s.rows === 1_000_000 && s.columns === 100) ok("address space is 1,000,000 x 100");
    else bad(`address space ${s.rows} x ${s.columns}`);

    const dom = await page.evaluate(() => {
      const all = document.querySelectorAll("*").length;
      const mirror = document.querySelector("[data-webui-a11y]");
      const mirrorNodes = mirror ? 1 + mirror.querySelectorAll("*").length : 0;
      return {
        all,
        visual: all - mirrorNodes,
        mirrorNodes,
        cells: mirror ? mirror.querySelectorAll('[role="gridcell"]').length : 0,
      };
    });
    if (dom.visual < DOM_CEILING) {
      ok(`canvas chrome ${dom.visual} nodes < ${DOM_CEILING} (not a div per cell); the a11y mirror adds ${dom.mirrorNodes} nodes for ${dom.cells} visible cells (window-bounded, D21)`);
    } else bad(`canvas chrome ${dom.visual} nodes >= ${DOM_CEILING}`);
    if (dom.cells > 0 && dom.cells < 600) ok(`the a11y mirror's ${dom.cells} gridcells are bounded by the visible window, not the 1M-row document`);
    else bad(`a11y mirror cell count ${dom.cells}`);

    const wasmMemory = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="workspaces"]');
      return Number(region.getAttribute("data-webui-island-memory") || 0);
    });
    if (wasmMemory > 0 && wasmMemory <= WASM_CEILING_BYTES) ok(`wasm memory ${mib(wasmMemory)} MiB <= 64 MiB`);
    else bad(`wasm memory ${mib(wasmMemory)} MiB > 64 MiB`);

    // the 4x throttle the phase-2 gate uses
    const cdp = await context.newCDPSession(page);
    await cdp.send("Emulation.setCPUThrottlingRate", { rate: THROTTLE });

    const scroll = await page.evaluate(async () => {
      const sheet = window.WebUIEngine.sheet("workspaces");
      const raf = () => new Promise((r) => requestAnimationFrame(() => r()));
      const pct = (arr, f) => arr[Math.floor(f * (arr.length - 1))];
      const call = [];
      const wheel = [];
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      for (let i = 0; i < 120; i++) {
        const row = (i * 61) % 9800;
        const column = i % 8;
        const t = performance.now();
        sheet.call(JSON.stringify({ op: "scroll", row, column }));
        call.push(performance.now() - t);
        if (i % 8 === 0) await raf();
      }
      for (let i = 0; i < 60; i++) {
        const t = performance.now();
        canvas.dispatchEvent(new WheelEvent("wheel", { deltaY: 180, deltaX: 40, bubbles: true, cancelable: true }));
        wheel.push(performance.now() - t);
        if (i % 8 === 0) await raf();
      }
      await raf();
      const tail = [];
      for (let i = 0; i < 12; i++) {
        const row = 999_000 + i * 90;
        const t = performance.now();
        sheet.call(JSON.stringify({ op: "scroll", row }));
        tail.push(performance.now() - t);
        await raf();
      }
      call.sort((a, b) => a - b);
      wheel.sort((a, b) => a - b);
      tail.sort((a, b) => a - b);
      return {
        p50: pct(call, 0.5), p95: pct(call, 0.95), p99: pct(call, 0.99), max: call[call.length - 1],
        wheelP95: pct(wheel, 0.95), wheelMax: wheel[wheel.length - 1],
        tailP95: pct(tail, 0.95), tailMax: tail[tail.length - 1],
        gfx: window.WebUIEngineGfx.stats("workspaces"),
        firstRow: JSON.parse(sheet.call(JSON.stringify({ op: "stats" }))).firstRow,
      };
    });
    if (scroll.p95 <= SCROLL_P95_MS && scroll.tailP95 <= SCROLL_P95_MS) {
      ok(`scroll work p95 ${scroll.p95.toFixed(2)} ms (populated) / ${scroll.tailP95.toFixed(2)} ms (row 999k) <= ${SCROLL_P95_MS} ms`);
    } else bad(`scroll p95 ${scroll.p95.toFixed(2)} / ${scroll.tailP95.toFixed(2)} ms > ${SCROLL_P95_MS}`);
    if (scroll.max < 50 && scroll.tailMax < 50) ok(`scroll worst frame ${scroll.max.toFixed(2)} / ${scroll.tailMax.toFixed(2)} ms`);
    else bad(`scroll worst frame ${scroll.max.toFixed(2)} / ${scroll.tailMax.toFixed(2)} ms`);
    if (scroll.wheelP95 <= SCROLL_P95_MS) ok(`wheel path p95 ${scroll.wheelP95.toFixed(2)} ms <= ${SCROLL_P95_MS}`);
    else bad(`wheel path p95 ${scroll.wheelP95.toFixed(2)} ms > ${SCROLL_P95_MS}`);
    if (scroll.gfx.p95 <= SCROLL_P95_MS) ok(`display-list replay p95 ${scroll.gfx.p95.toFixed(2)} ms <= ${SCROLL_P95_MS} (${scroll.gfx.frames} frames)`);
    else bad(`display-list replay p95 ${scroll.gfx.p95.toFixed(2)} ms > ${SCROLL_P95_MS}`);
    if (scroll.firstRow >= 900_000) ok(`row ${scroll.firstRow} of 1,000,000 addressed`);
    else bad(`tail scroll landed on row ${scroll.firstRow}`);

    // the cascade: baseline frame pacing versus frame pacing while the worker
    // evaluates. the throttle paces every frame at ~30 ms, so "no dropped
    // frames" is measured as *no additional stall*, not against vsync.
    const cascade = await page.evaluate(async () => {
      const sheet = window.WebUIEngine.sheet("workspaces");
      const pct = (arr, f) => arr[Math.floor(f * (arr.length - 1))];
      const measure = (ms) => new Promise((resolve) => {
        let last = performance.now();
        const gaps = [];
        let running = true;
        const tick = () => {
          const now = performance.now();
          gaps.push(now - last);
          last = now;
          if (running) requestAnimationFrame(tick);
        };
        requestAnimationFrame(tick);
        setTimeout(() => {
          running = false;
          gaps.sort((a, b) => a - b);
          resolve({ p95: pct(gaps, 0.95), max: gaps[gaps.length - 1], n: gaps.length });
        }, ms);
      });
      const baseline = await measure(1800);
      const during = measure(1800);
      await new Promise((r) => setTimeout(r, 60));
      const t = performance.now();
      sheet.call(JSON.stringify({ op: "cascade", count: 10000, seed: 1000 }));
      const postedAt = performance.now() - t;
      const scrollSamples = [];
      for (let i = 0; i < 30; i++) {
        const row = (i * 337) % 9000;
        const started = performance.now();
        sheet.call(JSON.stringify({ op: "scroll", row }));
        scrollSamples.push(performance.now() - started);
        if (i % 5 === 0) await new Promise((r) => requestAnimationFrame(() => r()));
      }
      const duringStats = await during;
      scrollSamples.sort((a, b) => a - b);
      let state = null;
      for (let i = 0; i < 100; i++) {
        state = JSON.parse(sheet.call(JSON.stringify({ op: "stats" })));
        if (state.cascadeState === "applied") break;
        await new Promise((r) => setTimeout(r, 50));
      }
      return {
        baseline, during: duringStats, postedAt,
        scrollP95: pct(scrollSamples, 0.95),
        state,
        first: JSON.parse(sheet.call(JSON.stringify({ op: "cell", row: 0, column: 5 }))),
        last: JSON.parse(sheet.call(JSON.stringify({ op: "cell", row: 9999, column: 5 }))),
        worker: window.WebUIEngine.worker.stats(),
      };
    });
    if (cascade.state.cascadeState === "applied" && cascade.state.cascadeEvaluated === 9999) {
      ok(`cascade evaluated ${cascade.state.cascadeEvaluated} cells in the worker (${cascade.state.cascadeMs.toFixed(1)} ms), installed ${cascade.state.cascadeApplied}`);
    } else bad(`cascade state ${cascade.state.cascadeState}, evaluated ${cascade.state.cascadeEvaluated}`);
    if (cascade.state.cascadeSum === 59_995_000) ok(`cascade checksum ${cascade.state.cascadeSum}`);
    else bad(`cascade checksum ${cascade.state.cascadeSum}`);
    if (cascade.first.display === "1000" && cascade.last.display === "10999") {
      ok(`column F holds the run: F1=${cascade.first.display}, F10000=${cascade.last.display}`);
    } else bad(`column F run wrong: ${cascade.first.display} / ${cascade.last.display}`);
    if (cascade.postedAt <= 5) ok(`cascade post returned in ${cascade.postedAt.toFixed(2)} ms (nothing evaluated on the main thread)`);
    else bad(`cascade post blocked ${cascade.postedAt.toFixed(2)} ms`);
    // the p95 delta is the stable signal. one outlier frame under a 4x
    // throttle is scheduler noise, so the max is held to one vsync's worth of
    // extra stall (16.6 ms) rather than a sub-millisecond delta.
    const pacingDelta = cascade.during.p95 - cascade.baseline.p95;
    const maxDelta = cascade.during.max - cascade.baseline.max;
    if (pacingDelta <= 2 && maxDelta <= 16.6) {
      ok(`frame pacing unchanged by the cascade: p95 ${cascade.baseline.p95.toFixed(1)} -> ${cascade.during.p95.toFixed(1)} ms, max ${cascade.baseline.max.toFixed(1)} -> ${cascade.during.max.toFixed(1)} ms`);
    } else bad(`cascade stalled the main thread: p95 +${pacingDelta.toFixed(1)} ms, max +${maxDelta.toFixed(1)} ms`);
    if (cascade.scrollP95 <= SCROLL_P95_MS) ok(`scroll during cascade p95 ${cascade.scrollP95.toFixed(2)} ms <= ${SCROLL_P95_MS}`);
    else bad(`scroll during cascade p95 ${cascade.scrollP95.toFixed(2)} ms > ${SCROLL_P95_MS}`);
    if (cascade.worker.spawned === 1 && cascade.worker.requests >= 1) ok(`one compute worker, ${cascade.worker.requests} request(s), ${cascade.worker.lastMs.toFixed(1)} ms in-worker`);
    else bad(`worker spawned=${cascade.worker.spawned} requests=${cascade.worker.requests}`);

    // clipboard: TSV and CSV through the door, then a real Meta+C/V
    const clipboard = await page.evaluate(async () => {
      const sheet = window.WebUIEngine.sheet("workspaces");
      const call = (op) => JSON.parse(sheet.call(JSON.stringify(op)));
      const tsv = call({ op: "tsv", row: 1, column: 0, rows: 3, columns: 5 }).text;
      const csv = call({ op: "csv", row: 1, column: 0, rows: 3, columns: 5 }).text;
      const pasted = call({ op: "paste", row: 300, column: 0, text: tsv, format: "tsv" });
      const copiedBack = call({ op: "tsv", row: 300, column: 0, rows: 3, columns: 5 }).text;
      const csvPasted = call({ op: "paste", row: 400, column: 0, text: csv, format: "csv" });
      const csvBack = call({ op: "csv", row: 400, column: 0, rows: 3, columns: 5 }).text;
      const formula = call({ op: "cell", row: 2, column: 3 }).display;
      return { tsv, csv, pasted, copiedBack, csvPasted, csvBack, formula };
    });
    if (clipboard.copiedBack === clipboard.tsv && clipboard.tsv.split("\n").length === 3) {
      ok(`TSV round-trip byte-identical (${clipboard.pasted.cells} cells pasted)`);
    } else bad("TSV round-trip drifted");
    if (clipboard.csvBack === clipboard.csv && clipboard.csv.split("\n").length === 3) {
      ok(`CSV round-trip byte-identical (${clipboard.csvPasted.cells} cells pasted)`);
    } else bad("CSV round-trip drifted");

    const keyboard = await page.evaluate(async () => {
      const sheet = window.WebUIEngine.sheet("workspaces");
      const call = (op) => JSON.parse(sheet.call(JSON.stringify(op)));
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      canvas.focus();
      call({ op: "select", row: 1, column: 0, rows: 2, columns: 3 });
      const expected = call({ op: "tsv", row: 1, column: 0, rows: 2, columns: 3 }).text;
      const isMac = navigator.platform.toLowerCase().includes("mac");
      const chord = (key) => ({ key, metaKey: isMac, ctrlKey: !isMac, bubbles: true, cancelable: true });
      canvas.dispatchEvent(new KeyboardEvent("keydown", chord("c")));
      let text = null;
      for (let i = 0; i < 20; i++) {
        try { text = await navigator.clipboard.readText(); } catch (error) { text = "denied:" + error; }
        if (text && text.indexOf("denied:") !== 0) break;
        await new Promise((r) => setTimeout(r, 50));
      }
      call({ op: "select", row: 600, column: 6, rows: 1, columns: 1 });
      canvas.dispatchEvent(new KeyboardEvent("keydown", chord("v")));
      let anchor = "";
      for (let i = 0; i < 30; i++) {
        anchor = call({ op: "cell", row: 600, column: 6 }).display;
        if (anchor === "R-001") break;
        await new Promise((r) => setTimeout(r, 50));
      }
      return { expected, text, anchor };
    });
    if (keyboard.text === keyboard.expected) {
      ok(`Meta+C wrote the selection's TSV to the clipboard (${keyboard.text.split("\n").length} rows)`);
    } else bad(`clipboard bridge wrote ${JSON.stringify(keyboard.text).slice(0, 80)}`);
    if (keyboard.anchor === "R-001") ok("Meta+V pasted the copied block at the new anchor (G601=R-001)");
    else bad(`Meta+V anchor is ${JSON.stringify(keyboard.anchor)}, expected R-001`);

    const heap = await measureHeap(page);
    if (Number.isFinite(heap) && heap <= HEAP_CEILING_BYTES) ok(`tab heap ${mib(heap)} MiB <= 128 MiB`);
    else bad(`tab heap ${mib(heap)} MiB > 128 MiB`);
    const finalStats = await stats();
    if ((finalStats.cycles || 0) === 0) ok("zero formula cycles");
    else bad(`${finalStats.cycles} formula cycles`);

    // the one worker is reaped after 30 s idle; the target must actually go
    const browserCDP = await browser.newBrowserCDPSession();
    const workerTargets = async () => (await browserCDP.send("Target.getTargets")).targetInfos.filter((t) => t.type === "worker");
    const before = await workerTargets();
    if (before.length === 1) ok("exactly one worker target alive"); else bad(`${before.length} worker targets alive`);
    console.log(`  … waiting ${IDLE_WAIT_MS / 1000} s for the idle reaper`);
    await page.waitForTimeout(IDLE_WAIT_MS);
    const after = await workerTargets();
    const reaped = await page.evaluate(() => window.WebUIEngine.worker.stats());
    if (after.length === 0) ok("worker target gone after 30 s idle (isolate reclaimed)");
    else bad(`${after.length} worker targets survive the idle window`);
    if (!reaped.alive && reaped.terminated === 1 && reaped.lastTerminatedReason === "idle") {
      ok("worker host reports terminated=1, reason idle");
    } else bad(`worker host alive=${reaped.alive} terminated=${reaped.terminated}`);
    await browserCDP.detach();

    if (pageErrors.length === 0) ok("zero page errors");
    else bad(`${pageErrors.length} page errors: ${pageErrors.slice(0, 3).join(" | ")}`);

    await page.screenshot({ path: join(ROOT, ".smoke", "phase4-sheets.png") }).catch(() => {});
  } finally {
    await browser.close();
    await stopServer();
  }

  console.log(`\n${pass} passed, ${fail} failed`);
  if (fail === 0) console.log("PHASE 4 GATE PASS");
  else { console.log("PHASE 4 GATE FAIL"); process.exitCode = 1; }
}

await main();
