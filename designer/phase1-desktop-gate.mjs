#!/usr/bin/env node
// designer/phase1-desktop-gate.mjs — the phase-1 proof (D4).
//
// the phase-1 claim is a desktop workspace shell that fits the 2 GB pi 5
// client budget: a dock + tabs + nested split panes + status bar, rendered by
// `WebUIProbe --desktop`, stays under the perf gate's ceilings and its shell
// behaviors work in a real browser. this gate drives that page and asserts:
//
//   1. live dom nodes   ≤ 1,500   document.getElementsByTagName("*").length
//   2. js heap          ≤ 64 MiB  CDP Performance.getMetrics JSHeapUsedSize,
//                                 sampled after a forced HeapProfiler GC
//   3. perf tier        constrained   navigator spoofed to deviceMemory 2 /
//                                 hardwareConcurrency 4; the engine must stamp
//                                 data-perf-tier="constrained" and expose it
//                                 as WebUIEngine.perfTier
//   4. constrained css  the toolbar's backdrop-filter and the card's elevation
//                                 shadow are both computed as `none`
//   5. pointer resize   a drag on the outer sash moves the pane ratio
//   6. keyboard resize  ArrowLeft/Right move it 16 px; Home/End hit the
//                                 min/max constraints; a double-click resets
//   7. persistence      the ratio survives a reload from localStorage
//                                 (`webui-split:<data-split-storage>`)
//   8. scoped csp       this page declares no island, so its policy carries
//                                 no `'wasm-unsafe-eval'`
//   9. interactive      the routed Sync button round-trips over the websocket
//                                 and re-renders the status-bar value
//
// usage:
//   node designer/phase1-desktop-gate.mjs              builds, serves :9126,
//                                                      measures, exits 0/1
//   node designer/phase1-desktop-gate.mjs --self-test  serves the same page
//                                                      with a HIGH-end navigator
//                                                      spoof and asserts the
//                                                      constrained-tier checks
//                                                      FAIL (exit 1). if they
//                                                      pass, the tier instrument
//                                                      is blind (exit 2).
//
// :9126 is deliberate: browser-smoke owns :9123, perf-gate :9124 (self-test
// :9125), fullstack-smoke its own port. a gate never collides with another
// gate's server.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9126;
const BASE = `http://127.0.0.1:${PORT}`;

const DOM_NODE_CEILING = 1500;
const HEAP_CEILING_BYTES = 64 * 1024 * 1024;
const SETTLE_MS = 1500;
// the page mints its storage keys (`StorageKey`: a prefix plus eight base36
// digits), so the seed the page declares never reaches the browser. the gate
// reads the spelling off `data-split-storage` and pins its shape rather than
// hardcoding one — the key the page wrote is the key the checks read.
const STORAGE_KEY_SHAPE = /^sk-[0-9a-z]{8}$/;
// every id on the page is opaque; the gate addresses the opt-in hooks.
const OUTER_SPLIT = '[data-testid="desk-split"]';
const OUTER_GRIP = '[data-testid="desk-split"] > .split-view__sash > .split-view__grip';

const SELF_TEST = process.argv.slice(2).includes("--self-test");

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

async function waitForServer(nonce, tries = 60) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(BASE + "/");
      const body = await r.text();
      // prove this is our own spawned server, not a stale process on the port
      if (r.ok && body.includes(`webui-desktop-nonce" content="${nonce}"`)) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

// the navigator spoof runs before any page script, so the engine's boot-time
// tier decision sees it. `configurable: true` keeps a reload path clean.
async function installNavigatorSpoof(page, { memory, cores }) {
  await page.addInitScript(({ memory, cores }) => {
    Object.defineProperty(navigator, "deviceMemory", { get: () => memory, configurable: true });
    Object.defineProperty(navigator, "hardwareConcurrency", { get: () => cores, configurable: true });
  }, { memory, cores });
}

async function readTierState(page) {
  return page.evaluate(() => {
    const toolbar = document.querySelector('[data-testid="desk-toolbar"]');
    const card = document.querySelector('[data-testid="desk-card"]');
    return {
      tier: document.documentElement.getAttribute("data-perf-tier"),
      engineTier: window.WebUIEngine ? window.WebUIEngine.perfTier : null,
      backdrop: toolbar ? getComputedStyle(toolbar).backdropFilter : null,
      shadow: card ? getComputedStyle(card).boxShadow : null,
    };
  });
}

// the minted key the split view wrote: `data-split-storage` is the browser's
// slot name, so the persistence checks read the page's own spelling.
async function readStorageKey(page) {
  return page.evaluate((sel) => {
    const el = document.querySelector(sel);
    return el ? el.getAttribute("data-split-storage") : null;
  }, OUTER_SPLIT);
}

async function readRatio(page, selector = OUTER_SPLIT) {
  return page.evaluate((sel) => {
    const el = document.querySelector(sel);
    if (!el) return null;
    return {
      ratio: Number(el.getAttribute("data-split-ratio")),
      valueNow: Number(el.querySelector("[data-split-grip]")?.getAttribute("aria-valuenow")),
      leadingWidth: el.querySelector(".split-view__pane--leading")?.getBoundingClientRect().width ?? null,
    };
  }, selector);
}

async function readCSP(page) {
  return page.evaluate(() => {
    const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
    return meta ? meta.getAttribute("content") : null;
  });
}

async function measureHeap(page) {
  const cdp = await page.context().newCDPSession(page);
  let gcForced = false;
  let heapBytes = NaN;
  try {
    await cdp.send("Performance.enable");
    try {
      await cdp.send("HeapProfiler.enable");
      await cdp.send("HeapProfiler.collectGarbage");
      gcForced = true;
    } catch {
      // collectGarbage is optional: measure without it and say so.
    }
    const { metrics } = await cdp.send("Performance.getMetrics");
    const metric = metrics.find((m) => m.name === "JSHeapUsedSize");
    if (metric) heapBytes = metric.value;
  } finally {
    await cdp.detach();
  }
  return { heapBytes, gcForced };
}

function mib(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
}

// the constrained-tier direction. returns the failure list so the self-test can
// assert the same instrument reports failure on a full-tier navigator.
async function checkConstrainedTier(page) {
  const state = await readTierState(page);
  const failures = [];
  if (state.tier === "constrained") ok(`data-perf-tier: ${state.tier}`);
  else { bad(`data-perf-tier: ${state.tier} (expected constrained)`); failures.push("tier"); }

  if (state.engineTier === "constrained") ok(`WebUIEngine.perfTier: ${state.engineTier}`);
  else { bad(`WebUIEngine.perfTier: ${state.engineTier} (expected constrained)`); failures.push("engineTier"); }

  if (state.backdrop === "none") ok(`constrained css: toolbar backdrop-filter = ${state.backdrop}`);
  else { bad(`constrained css: toolbar backdrop-filter = ${state.backdrop} (expected none)`); failures.push("backdrop"); }

  if (state.shadow === "none") ok(`constrained css: card elevation shadow = ${state.shadow}`);
  else { bad(`constrained css: card elevation shadow = ${state.shadow} (expected none)`); failures.push("shadow"); }

  return failures;
}

async function runSelfTest() {
  console.log("=== phase-1 desktop gate self-test: HIGH-end navigator spoof ===");
  console.log("the constrained-tier checks must FAIL on a page the tier does not claim ...");

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    bad("swift build --product WebUIProbe");
    console.log(built.out.slice(-400));
    return 2;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUIProbe");

  const nonce = randomUUID();
  const server = spawn(binPath, ["--desktop", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_DESKTOP_NONCE: nonce },
  });
  const browser = await chromium.launch();
  try {
    if (!(await waitForServer(nonce))) {
      bad(`server did not become ready on :${PORT}`);
      return 2;
    }
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const page = await context.newPage();
    await installNavigatorSpoof(page, { memory: 8, cores: 8 });
    await page.goto(BASE + "/", { waitUntil: "load" });
    await page.waitForTimeout(SETTLE_MS);

    const failures = await checkConstrainedTier(page);
    const state = await readTierState(page);
    console.log(`  (tier ${state.tier}, backdrop ${state.backdrop}, shadow ${state.shadow})`);

    if (failures.length === 4) {
      console.log("SELF-TEST PASS — the tier instrument reported all 4 constrained checks as failed on a full-tier page");
      // non-zero on purpose: --self-test proves the gate's failure direction.
      return 1;
    }
    console.log(`SELF-TEST FAIL — only ${failures.length}/4 constrained checks failed; a check that passed here is blind: ${JSON.stringify(failures)}`);
    return 2;
  } finally {
    await browser.close();
    try { server.kill("SIGKILL"); } catch {}
  }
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
  if (SELF_TEST) {
    process.exitCode = await runSelfTest();
    return;
  }

  console.log("=== phase-1 desktop workspace gate ===");
  console.log("host: arm64 macOS workstation — proxy for a 2 GB pi 5, not the pi 5 itself");

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-400));
    bad("swift build --product WebUIProbe");
    console.log("PHASE 1 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUIProbe");

  const nonce = randomUUID();
  server = spawn(binPath, ["--desktop", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_DESKTOP_NONCE: nonce },
  });
  if (!(await waitForServer(nonce))) {
    bad(`server did not become ready on :${PORT} with the gate's own identity (kill any WebUIProbe holding :${PORT} and re-run)`);
    console.log("PHASE 1 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified, not a stale process)`);

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const page = await context.newPage();
    await installNavigatorSpoof(page, { memory: 2, cores: 4 });
    await page.goto(BASE + "/", { waitUntil: "load" });

    // the engine stamps the tier before the body paints; wait for the boot to
    // settle (islands: none here, but the engine still applies behaviors).
    await page.waitForFunction(() => window.WebUIEngine && window.WebUIEngine.perfTier, null, { timeout: 10000 }).catch(() => {});
    await page.waitForTimeout(SETTLE_MS);

    const tierFailures = await checkConstrainedTier(page);

    const domNodes = await page.evaluate(() => document.getElementsByTagName("*").length);
    if (domNodes <= DOM_NODE_CEILING) ok(`dom nodes: ${domNodes} ≤ ${DOM_NODE_CEILING}`);
    else { bad(`dom nodes: ${domNodes} > ${DOM_NODE_CEILING}`); tierFailures.push("dom"); }

    const heap = await measureHeap(page);
    if (Number.isFinite(heap.heapBytes) && heap.heapBytes <= HEAP_CEILING_BYTES) {
      ok(`js heap: ${heap.heapBytes} B (${mib(heap.heapBytes)} MiB) ≤ 64 MiB, GC forced: ${heap.gcForced ? "yes" : "no"}`);
    } else {
      bad(`js heap: ${Number.isFinite(heap.heapBytes) ? `${heap.heapBytes} B (${mib(heap.heapBytes)} MiB)` : "unreadable"} > 64 MiB, GC forced: ${heap.gcForced ? "yes" : "no"}`);
      tierFailures.push("heap");
    }

    const csp = await readCSP(page);
    if (csp && !csp.includes("wasm-unsafe-eval")) ok("scoped csp: this SSR page carries no 'wasm-unsafe-eval'");
    else { bad(`scoped csp: policy ${csp === null ? "missing" : "carries 'wasm-unsafe-eval'"}`); tierFailures.push("csp"); }

    // ── pointer resize ──
    const before = await readRatio(page);
    const gripBox = await page.locator(OUTER_GRIP).boundingBox();
    if (!before || !gripBox) {
      bad("pointer resize: split view or sash missing");
      tierFailures.push("pointer");
    } else {
      const cx = gripBox.x + gripBox.width / 2;
      const cy = gripBox.y + gripBox.height / 2;
      await page.mouse.move(cx, cy);
      await page.mouse.down();
      await page.mouse.move(cx + 140, cy, { steps: 6 });
      await page.mouse.up();
      await page.waitForTimeout(100);
      const after = await readRatio(page);
      const moved = after && after.ratio > before.ratio + 2;
      const grew = after && before.leadingWidth !== null && after.leadingWidth > before.leadingWidth + 40;
      if (moved && grew) {
        ok(`pointer resize: ratio ${before.ratio}% → ${after.ratio}% (leading pane ${Math.round(before.leadingWidth)} px → ${Math.round(after.leadingWidth)} px)`);
      } else {
        bad(`pointer resize: ratio ${before.ratio}% → ${after && after.ratio}%, pane ${before.leadingWidth} px → ${after && after.leadingWidth} px`);
        tierFailures.push("pointer");
      }
    }

    // ── keyboard resize ──
    await page.locator(OUTER_GRIP).focus();
    const keyBefore = await readRatio(page);
    await page.keyboard.press("ArrowLeft");
    await page.keyboard.press("ArrowLeft");
    await page.waitForTimeout(100);
    const keyAfter = await readRatio(page);
    if (keyAfter && keyAfter.ratio < keyBefore.ratio) {
      ok(`keyboard resize: ArrowLeft ×2 moved ${keyBefore.ratio}% → ${keyAfter.ratio}%`);
    } else {
      bad(`keyboard resize: ArrowLeft ×2 did not move the ratio (${keyBefore.ratio}% → ${keyAfter && keyAfter.ratio}%)`);
      tierFailures.push("keyboard");
    }

    await page.keyboard.press("Home");
    await page.waitForTimeout(80);
    const atMin = await readRatio(page);
    if (atMin && atMin.ratio === 18) ok(`keyboard Home: ratio ${atMin.ratio}% = min constraint`);
    else { bad(`keyboard Home: ratio ${atMin && atMin.ratio}% (expected 18)`); tierFailures.push("home"); }

    await page.keyboard.press("End");
    await page.waitForTimeout(80);
    const atMax = await readRatio(page);
    if (atMax && atMax.ratio === 50) ok(`keyboard End: ratio ${atMax.ratio}% = max constraint`);
    else { bad(`keyboard End: ratio ${atMax && atMax.ratio}% (expected 50)`); tierFailures.push("end"); }

    // ── double-click reset ──
    await page.locator(OUTER_GRIP).dblclick();
    await page.waitForTimeout(120);
    const reset = await readRatio(page);
    if (reset && reset.ratio === 28) ok(`double-click reset: ratio ${reset.ratio}% = default`);
    else { bad(`double-click reset: ratio ${reset && reset.ratio}% (expected 28)`); tierFailures.push("reset"); }

    // ── persistence ──
    const storageSuffix = await readStorageKey(page);
    if (storageSuffix !== null && STORAGE_KEY_SHAPE.test(storageSuffix)) {
      ok(`data-split-storage: ${storageSuffix} (minted, opaque)`);
    } else {
      bad(`data-split-storage: ${storageSuffix} (expected a minted storage key)`);
      tierFailures.push("persist-key");
    }
    const storageKey = `webui-split:${storageSuffix}`;
    const stored = await page.evaluate((key) => {
      try { return window.localStorage.getItem(key); } catch { return null; }
    }, storageKey);
    if (stored !== null && Number(stored) === reset.ratio) {
      ok(`persistence: ${storageKey} = ${stored}`);
    } else {
      bad(`persistence: ${storageKey} = ${stored} (ratio ${reset && reset.ratio})`);
      tierFailures.push("persist-write");
    }

    await page.reload({ waitUntil: "load" });
    await page.waitForFunction(() => window.WebUIEngine && window.WebUIEngine.perfTier, null, { timeout: 10000 }).catch(() => {});
    await page.waitForTimeout(600);
    const restored = await readRatio(page);
    if (restored && Number(stored) === restored.ratio) {
      ok(`persistence survives reload: ratio ${restored.ratio}%`);
    } else {
      bad(`persistence survives reload: ratio ${restored && restored.ratio}% (stored ${stored})`);
      tierFailures.push("persist-reload");
    }

    // ── interactive control ──
    const SYNC_STATE = '[data-testid="desk-sync-state"]';
    const beforeSync = await page.textContent(SYNC_STATE).catch(() => null);
    await page.click('[data-testid="desk-sync"]');
    const synced = await page.waitForFunction(
      (prior) => {
        const el = document.querySelector('[data-testid="desk-sync-state"]');
        return el && el.textContent !== prior && el.textContent.startsWith("synced");
      },
      beforeSync,
      { timeout: 8000 }
    ).then(() => true).catch(() => false);
    if (synced) {
      const afterSync = await page.textContent(SYNC_STATE);
      ok(`interactive control: Sync round-tripped (${beforeSync} → ${afterSync})`);
    } else {
      bad("interactive control: Sync did not re-render the status-bar value over the websocket");
      tierFailures.push("interactive");
    }

    if (tierFailures.length === 0) {
      console.log("PHASE 1 GATE PASS");
      process.exitCode = 0;
      return;
    }
    console.log(`PHASE 1 GATE FAIL — ${tierFailures.length} criterion(s): ${tierFailures.join(", ")}`);
    process.exitCode = 1;
    return;
  } finally {
    await browser.close();
  }
}

try {
  await main();
} finally {
  await stopServer();
  if (!SELF_TEST) {
    const stillOpen = await portOpen(PORT);
    if (stillOpen) {
      console.log(`  FAIL port ${PORT} is still open after teardown — a server outlived the gate`);
      process.exitCode = 1;
    } else {
      console.log(`  PASS port ${PORT} free after teardown`);
    }
  }
}
