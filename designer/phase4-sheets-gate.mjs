#!/usr/bin/env node
// designer/phase4-sheets-gate.mjs — the phase-4 proof (D14, rewritten in N3b).
//
// the claim: a real canvas spreadsheet engine running as a unified
// `InteractiveIsland` + `WorkerCompute` artifact. one million rows by a
// hundred columns, a frozen header row and first column, a 200-row live table
// whose totals and statuses are formulas, a ten-thousand-cell formula cascade
// evaluated by the Swift engine inside the single lazy worker, Excel-compatible
// TSV in and out, and a live DOM under 150 nodes.
//
// there is no `WebUIEngine.sheet(...)` door anymore: the island owns its
// selection, its clipboard and its display list, and every input is a real
// browser event. this gate spawns `WebUIProbe --sheets` (its own server
// identity) and drives SheetsLite in headless chromium under a 4x cpu
// throttle, asserting:
//
//   1. the document   island mounted from the wasm artifact; the a11y mirror
//                     carries the 1M x 100 address space and the seed's cells
//   2. the cascade    the attach frame posts one `webui_worker_exec` job, the
//                     worker (WebUIEngine.worker.stats().requests) evaluates
//                     it, and column F's computed run appears in the mirror
//                     (F1 = 1000 … F10000 = 10999 after a wheel scroll)
//   3. the DOM        < 150 nodes of canvas chrome (not a div per cell); the
//                     a11y mirror is a separate, window-bounded surface
//   4. scrolling      a wheel fling moves the mirror's window with the canvas
//                     and the display-list replay p95 stays ≤ 10 ms under the
//                     4x throttle
//   5. input          a real pointer drag selects a block, ArrowDown/Right walk
//                     the grid (the mirror's aria-activedescendant moves), and
//                     Meta+C / Meta+V round-trip the block through the browser
//                     clipboard
//   6. frame pacing   the cascade's frame pacing is indistinguishable from a
//                     quiet baseline (p95 delta ≤ 2.0 ms, as before)
//   7. the worker     exactly one spawned; requests ≥ 1; terminated after 30 s
//                     idle with the CDP worker target gone
//   8. the budget     tab heap ≤ 128 MiB, wasm memory ≤ 64 MiB, zero traps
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
const PACING_DELTA_MS = 2.0;
const DOM_CEILING = 150;
const HEAP_CEILING_BYTES = 128 * 1024 * 1024;
const WASM_CEILING_BYTES = 64 * 1024 * 1024;
const IDLE_WAIT_MS = 31000;

// the seed's geometry (SheetsLite.seed): a 64 px row-number gutter, a 30 px
// column header, 24 px rows, a 150 px frozen first column.
const GUTTER = 64;
const HEADER = 30;
const ROW_HEIGHT = 24;
const FROZEN_COLUMN = 150;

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

async function readMirror(page) {
  return page.evaluate(() => {
    const mirror = document.querySelector("[data-webui-a11y]");
    if (!mirror) return null;
    const rows = Array.from(mirror.querySelectorAll('[role="row"]'));
    const cells = Array.from(mirror.querySelectorAll('[role="gridcell"]'));
    const texts = {};
    for (const cell of cells) {
      const row = cell.parentNode;
      if (!row || !row.getAttribute) continue;
      const key = row.getAttribute("aria-rowindex") + ":" + cell.getAttribute("aria-colindex");
      texts[key] = cell.textContent;
    }
    const activeId = mirror.getAttribute("aria-activedescendant");
    const activeNode = activeId ? document.getElementById(activeId) : null;
    return {
      role: mirror.getAttribute("role"),
      rowcount: Number(mirror.getAttribute("aria-rowcount")),
      colcount: Number(mirror.getAttribute("aria-colcount")),
      rows: rows.length,
      cells: cells.length,
      visibleColumns: rows.length ? rows[0].querySelectorAll('[role="gridcell"]').length : 0,
      populated: cells.filter((cell) => (cell.textContent || "").length > 0).length,
      rowIndices: rows.map((row) => Number(row.getAttribute("aria-rowindex"))),
      firstRowIndex: rows.length ? Number(rows[0].getAttribute("aria-rowindex")) : 0,
      firstDataRow: rows.length > 1 ? Number(rows[1].getAttribute("aria-rowindex")) : 0,
      active: activeNode && activeNode.parentNode ? {
        text: activeNode.textContent,
        row: Number(activeNode.parentNode.getAttribute("aria-rowindex")),
        column: Number(activeNode.getAttribute("aria-colindex")),
      } : null,
      texts,
    };
  });
}

async function main() {
  console.log("=== phase-4 sheetslite gate (n3b) ===");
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
  if (/&quot;capabilities&quot;:\[&quot;workspaces&quot;,&quot;input&quot;\]/.test(html)) {
    ok("page grants the island and names .input (the surface shim)");
  } else bad("page runtime config does not name the workspaces island and the input grant");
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
    await page.bringToFront();

    const mounted = await page.waitForFunction(
      () => document.querySelector('[data-webui-island="workspaces"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 20000 }
    ).then(() => true).catch(() => false);
    if (mounted) ok("island mounted from the artifact"); else bad("island did not mount");

    const mirrored = await page.waitForSelector("[data-webui-a11y]", { timeout: 20000 }).then(() => true).catch(() => false);
    if (mirrored) ok("the island flushed its ARIA grid mirror"); else bad("no a11y mirror after mount");

    // the 4x throttle the phase-2 gate uses
    const cdp = await context.newCDPSession(page);
    await cdp.send("Emulation.setCPUThrottlingRate", { rate: THROTTLE });

    // frame pacing: the island posts its cascade on the first attach, so the
    // "during" window starts with the mirror's first paint; the baseline is a
    // quiet 1800 ms after the run has installed.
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
        resolve({
          p95: gaps.length ? gaps[Math.floor(0.95 * (gaps.length - 1))] : 0,
          max: gaps.length ? gaps[gaps.length - 1] : 0,
          n: gaps.length,
        });
      }, ms);
    });
    const cascadeApplied = () => page.waitForFunction(() => {
      const cell = document.querySelector('[role="row"][aria-rowindex="1"] [role="gridcell"][aria-colindex="6"]');
      return cell && cell.textContent === "1000";
    }, null, { timeout: 20000 }).then(() => true).catch(() => false);

    // the first load: wait for its cascade, then measure a quiet 1800 ms.
    const firstApplied = await cascadeApplied();
    if (firstApplied) ok("the worker's cascade installed: mirror F1 = 1000");
    else bad("column F never showed the cascade's first value (F1 != 1000)");
    const quiet = await page.evaluate(measure, 1800);

    // a reload posts a second cascade at the fresh mount; that window is the
    // "during" sample. the same page, throttle and viewport, so the p95 delta
    // is the cascade's cost and nothing else.
    await page.reload({ waitUntil: "load" });
    const mirrorAgain = await page.waitForSelector("[data-webui-a11y]", { timeout: 20000 }).then(() => true).catch(() => false);
    if (!mirrorAgain) bad("no a11y mirror after reload");
    const during = await page.evaluate(measure, 1800);
    const applied = await cascadeApplied();
    if (!applied) bad("the reloaded page's cascade never installed");
    const workerStats = await page.evaluate(() => window.WebUIEngine.worker.stats());
    if (workerStats.spawned === 1 && workerStats.requests >= 1 && workerStats.lastMs > 0) {
      ok(`one compute worker, ${workerStats.requests} request(s), ${workerStats.lastMs.toFixed(1)} ms in-worker`);
    } else bad(`worker spawned=${workerStats.spawned} requests=${workerStats.requests} lastMs=${workerStats.lastMs}`);

    const pacingDelta = during.p95 - quiet.p95;
    const maxDelta = during.max - quiet.max;
    if (pacingDelta <= PACING_DELTA_MS && maxDelta <= 16.6) {
      ok(`frame pacing unchanged by the cascade: p95 ${quiet.p95.toFixed(1)} -> ${during.p95.toFixed(1)} ms, max ${quiet.max.toFixed(1)} -> ${during.max.toFixed(1)} ms`);
    } else bad(`cascade stalled the main thread: p95 +${pacingDelta.toFixed(1)} ms, max +${maxDelta.toFixed(1)} ms`);

    // the document: address space, seed cells, and a DOM under 150 chrome nodes.
    const window_ = await readMirror(page);
    if (window_ && window_.role === "grid") ok('mirror role="grid"');
    else bad(`mirror role is ${window_ && window_.role}`);
    if (window_ && window_.rowcount === 1_000_000 && window_.colcount === 100) {
      ok(`mirror address space ${window_.rowcount.toLocaleString()} × ${window_.colcount}`);
    } else bad(`mirror address space ${window_ && window_.rowcount} × ${window_ && window_.colcount}`);
    if (window_ && window_.rows > 5 && window_.cells === window_.rows * window_.visibleColumns && window_.cells < 600) {
      ok(`visible window: ${window_.rows} rows × ${window_.visibleColumns} columns = ${window_.cells} cells (bounded, not the 1M-row document)`);
    } else bad(`mirror window ${window_ && window_.rows} rows / ${window_ && window_.cells} cells`);
    const seedCells = window_ ? window_.texts : {};
    if (seedCells["1:1"] === "Region" && seedCells["2:1"] === "R-001" && seedCells["2:2"] === "42" && seedCells["2:4"] === "504" && seedCells["2:5"] === "REVIEW") {
      ok(`seed present: header "Region", r2 = [R-001, 42, 12, 504, REVIEW]`);
    } else bad(`seed cells wrong: ${JSON.stringify([seedCells["2:1"], seedCells["2:2"], seedCells["2:4"], seedCells["2:5"]])}`);

    const dom = await page.evaluate(() => {
      const all = document.querySelectorAll("*").length;
      const mirror = document.querySelector("[data-webui-a11y]");
      const mirrorNodes = mirror ? 1 + mirror.querySelectorAll("*").length : 0;
      const stats = window.WebUIEngineGfx.stats("workspaces");
      return { all, visual: all - mirrorNodes, mirrorNodes, primitives: stats.primitives, texts: stats.texts };
    });
    if (dom.visual < DOM_CEILING) ok(`canvas chrome ${dom.visual} nodes < ${DOM_CEILING} (not a div per cell); the a11y mirror adds ${dom.mirrorNodes} nodes`);
    else bad(`canvas chrome ${dom.visual} nodes >= ${DOM_CEILING}`);
    if (window_ && dom.texts === window_.populated + window_.rows + window_.visibleColumns) {
      ok(`display list text primitives ${dom.texts} = ${window_.populated} populated cells + ${window_.rows} row labels + ${window_.visibleColumns} column labels`);
    } else bad(`text primitives ${dom.texts} != ${window_ && window_.populated} + ${window_ && window_.rows} + ${window_ && window_.visibleColumns}`);

    const wasmMemory = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="workspaces"]');
      return Number(region.getAttribute("data-webui-island-memory") || 0);
    });
    if (wasmMemory > 0 && wasmMemory <= WASM_CEILING_BYTES) ok(`wasm memory ${mib(wasmMemory)} MiB <= 64 MiB`);
    else bad(`wasm memory ${mib(wasmMemory)} MiB > 64 MiB`);

    // a real wheel fling: 2400 px per event is 100 rows. 99 events land the
    // window at row 9,901; one 2,352 px event puts row 9,999 (aria 10,000) at
    // the top, where the cascade's last value lives.
    const scroll = await page.evaluate(async () => {
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      const rect = canvas.getBoundingClientRect();
      const pct = (arr, f) => arr[Math.floor(f * (arr.length - 1))];
      const samples = [];
      const fling = (delta) => {
        const started = performance.now();
        canvas.dispatchEvent(new WheelEvent("wheel", {
          deltaY: delta, deltaX: 0, bubbles: true, cancelable: true,
          clientX: rect.left + 200, clientY: rect.top + 200,
        }));
        samples.push(performance.now() - started);
      };
      for (let i = 0; i < 99; i++) {
        fling(2400);
        if (i % 10 === 0) await new Promise((r) => requestAnimationFrame(() => r()));
      }
      fling(2352);
      await new Promise((r) => requestAnimationFrame(() => r()));
      samples.sort((a, b) => a - b);
      return { wheelP95: pct(samples, 0.95), wheelMax: samples[samples.length - 1], gfx: window.WebUIEngineGfx.stats("workspaces") };
    });
    if (scroll.wheelP95 <= SCROLL_P95_MS) ok(`wheel path p95 ${scroll.wheelP95.toFixed(2)} ms <= ${SCROLL_P95_MS}`);
    else bad(`wheel path p95 ${scroll.wheelP95.toFixed(2)} ms > ${SCROLL_P95_MS}`);
    if (scroll.gfx.p95 <= SCROLL_P95_MS) ok(`display-list replay p95 ${scroll.gfx.p95.toFixed(2)} ms <= ${SCROLL_P95_MS} (${scroll.gfx.frames} frames)`);
    else bad(`display-list replay p95 ${scroll.gfx.p95.toFixed(2)} ms > ${SCROLL_P95_MS}`);

    const tail = await readMirror(page);
    if (tail && tail.firstDataRow === 10_000) ok(`wheel fling landed on row ${tail.firstDataRow} of 1,000,000`);
    else bad(`wheel fling landed on row ${tail && tail.firstDataRow} (first ${tail && tail.firstRowIndex})`);
    if (tail && tail.texts["10000:6"] === "10999") ok("the cascade's last value is installed: mirror F10000 = 10999");
    else bad(`mirror F10000 is ${JSON.stringify(tail && tail.texts["10000:6"])}, expected 10999`);

    // back to the top, then a real pointer drag selects A2:B3.
    await page.evaluate(() => {
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      for (let i = 0; i < 120; i++) {
        canvas.dispatchEvent(new WheelEvent("wheel", { deltaY: -2400, bubbles: true, cancelable: true }));
      }
    });
    await page.waitForTimeout(300);
    await page.evaluate(() => {
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      canvas.scrollIntoView();
      canvas.focus();
    });
    const box = await page.evaluate(() => {
      const rect = document.querySelector("canvas[data-webui-gfx]").getBoundingClientRect();
      return { x: rect.left, y: rect.top };
    });
    const cellPoint = (row, column) => ({
      x: box.x + GUTTER + (column === 0 ? 20 : FROZEN_COLUMN + 20 + (column - 1) * 96),
      y: box.y + HEADER + ROW_HEIGHT * (row + 0.5),
    });
    const start = cellPoint(1, 0);
    const end = cellPoint(2, 1);
    await page.mouse.move(start.x, start.y);
    await page.mouse.down();
    await page.mouse.move(end.x, end.y, { steps: 4 });
    await page.mouse.up();
    await page.waitForTimeout(120);
    const dragged = await readMirror(page);
    if (dragged && dragged.active && dragged.active.row === 2 && dragged.active.column === 1 && dragged.active.text === "R-001") {
      ok(`pointer drag selected A2:B3 (mirror active cell r${dragged.active.row}c${dragged.active.column} = ${JSON.stringify(dragged.active.text)})`);
    } else bad(`pointer drag selected ${JSON.stringify(dragged && dragged.active)}`);

    // Meta+C writes the selection's TSV; the page reads it back from the browser.
    const isMac = await page.evaluate(() => navigator.platform.toLowerCase().includes("mac"));
    const chord = (key) => (isMac ? `Meta+${key}` : `Control+${key}`);
    // `navigator.clipboard.write` can land a tick after the chord returns; the
    // page reads it back, and a miss retries the chord (the write needs the
    // keydown's user activation).
    let clipboardText = null;
    for (let attempt = 0; attempt < 3 && clipboardText !== "R-001\t42\nR-002\t79"; attempt++) {
      await page.bringToFront();
      await page.keyboard.press(chord("c"));
      for (let i = 0; i < 12; i++) {
        clipboardText = await page.evaluate(() => navigator.clipboard.readText().catch((error) => "denied:" + error));
        if (typeof clipboardText === "string" && clipboardText === "R-001\t42\nR-002\t79") break;
        await page.waitForTimeout(60);
      }
    }
    if (clipboardText === "R-001\t42\nR-002\t79") {
      ok(`Meta+C wrote the selection's TSV to the browser clipboard (${JSON.stringify(clipboardText)})`);
    } else bad(`clipboard bridge wrote ${JSON.stringify(clipboardText)}`);

    // the keyboard chord moves the active cell: ArrowDown then ArrowRight.
    await page.keyboard.press("ArrowDown");
    await page.keyboard.press("ArrowRight");
    await page.waitForTimeout(150);
    const walked = await readMirror(page);
    if (walked && walked.active && walked.active.row === 3 && walked.active.column === 2) {
      ok(`keyboard chord walked the grid: active cell r${walked.active.row}c${walked.active.column}`);
    } else bad(`keyboard chord left the active cell at ${JSON.stringify(walked && walked.active)}`);

    // paste at a fresh anchor: the first scrolling row under a pointer press.
    await page.mouse.click(cellPoint(1, 2).x, cellPoint(1, 2).y);
    await page.waitForTimeout(80);
    const before = await readMirror(page);
    const pasteTarget = before ? before.rowIndices[1] : 2;
    await page.keyboard.press(chord("v"));
    let pasted = null;
    for (let i = 0; i < 20; i++) {
      const mirror = await readMirror(page);
      pasted = mirror ? mirror.texts[`${pasteTarget}:3`] : null;
      if (pasted === "R-001") break;
      await page.waitForTimeout(50);
    }
    if (pasted === "R-001") ok(`Meta+V pasted the copied block at row ${pasteTarget} (mirror C = R-001)`);
    else bad(`Meta+V anchor row ${pasteTarget} shows ${JSON.stringify(pasted)}, expected R-001`);

    // undo puts the cells back.
    await page.keyboard.press(chord("z"));
    await page.waitForTimeout(120);
    const undone = await readMirror(page);
    if (undone && undone.texts[`${pasteTarget}:3`] !== "R-001") ok(`Meta+Z undid the paste (row ${pasteTarget} C = ${JSON.stringify(undone.texts[`${pasteTarget}:3`])})`);
    else bad(`Meta+Z left the pasted block in place`);

    const heap = await measureHeap(page);
    if (Number.isFinite(heap) && heap <= HEAP_CEILING_BYTES) ok(`tab heap ${mib(heap)} MiB <= 128 MiB`);
    else bad(`tab heap ${mib(heap)} MiB > 128 MiB`);
    const traps = await page.evaluate(() => window.WebUIEngine.graphics.stats().traps);
    if (traps === 0) ok("zero wasm traps");
    else bad(`${traps} wasm traps`);

    // the one worker is reaped after 30 s idle; the target must actually go
    const browserCDP = await browser.newBrowserCDPSession();
    const workerTargets = async () => (await browserCDP.send("Target.getTargets")).targetInfos.filter((t) => t.type === "worker");
    const alive = await workerTargets();
    if (alive.length === 1) ok("exactly one worker target alive"); else bad(`${alive.length} worker targets alive`);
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
