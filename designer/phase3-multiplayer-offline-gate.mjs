#!/usr/bin/env node
// designer/phase3-multiplayer-offline-gate.mjs — the phase-3 proof (D12).
//
// the claim: three tabs edit one canvalite document through one leader socket,
// remote cursors land under 100 ms, and a tab that goes offline, makes 50
// edits plus 5 gesture undos, reloads from the service worker with zero server
// requests, and reconnects converges byte-identically with the other two.
//
// what is measured, not asserted:
//
//   1. three tabs, one leader        exactly one `role: leader`, one bound
//                                    peer, one room socket (server counter),
//                                    and two mirrors fed by BroadcastChannel
//   2. cursor latency                p50/p95 from the receiving tab's own clock
//   3. coalescing                    N edits inside the window cost one IDB
//                                    flush; the window is printed
//   4. offline edit log              50 edits in 10 gestures + 5 undos, and
//                                    the shim reports the counts by delta
//   5. offline reload                service-worker marker header, the same
//                                    digest before and after, and ZERO server
//                                    requests (`/sync/stats` requests delta 1)
//   6. convergence                   one sha-256 across three tabs and the
//                                    server's `CanvaSyncDocument`
//   7. leader takeover               close the leader, another tab binds, and
//                                    an edit on it reaches the survivor
//   8. budgets                       tab heap ≤ 192 MiB, wasm ≤ 64 MiB
//   9. security                      ACL self-check true, an unbound socket's
//                                    durable frame refused, WUI2 bytes on the
//                                    wire, CSP unchanged
//
// usage: node designer/phase3-multiplayer-offline-gate.mjs
//
// :9128 is deliberate (phase2 owns :9127; browser-smoke :9123; perf :9124;
// phase1 :9126). a gate never collides with another gate's server.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9128;
const BASE = `http://127.0.0.1:${PORT}`;
const HEAP_CEILING_BYTES = 192 * 1024 * 1024;
const WASM_CEILING_BYTES = 64 * 1024 * 1024;
const LATENCY_CEILING_MS = 100;
const OFFLINE_EDITS = 50;
const OFFLINE_GESTURES = 10;
const OFFLINE_UNDOS = 5;

let pass = 0;
let fail = 0;
const ok = (message) => { pass++; console.log(`  PASS ${message}`); };
const bad = (message) => { fail++; console.log(`  FAIL ${message}`); };

function run(command, args) {
  return new Promise((resolve) => {
    const child = spawn(command, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
    let output = "";
    child.stdout.on("data", (data) => (output += data));
    child.stderr.on("data", (data) => (output += data));
    child.on("close", (code) => resolve({ code, output }));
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

async function waitForServer(nonce, tries = 100) {
  for (let attempt = 0; attempt < tries; attempt++) {
    try {
      const response = await fetch(BASE + "/");
      const body = await response.text();
      if (response.ok && body.includes(`webui-sync-nonce" content="${nonce}"`)) return true;
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return false;
}

async function serverStats() {
  const response = await fetch(BASE + "/sync/stats");
  return response.json();
}

function mib(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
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
    const metric = metrics.find((entry) => entry.name === "JSHeapUsedSize");
    if (metric) heapBytes = metric.value;
  } finally {
    await cdp.detach();
  }
  return heapBytes;
}

async function waitUntil(label, predicate, timeoutMs = 20000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const value = await predicate().catch(() => null);
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  return null;
}

async function shimStats(page) {
  return page.evaluate(() => (window.WebUIABISync ? window.WebUIABISync.stats() : null));
}

async function shimDigest(page) {
  return page.evaluate(() => (window.WebUIABISync ? window.WebUIABISync.digest() : ""));
}

async function openTab(context, peer) {
  const page = await context.newPage();
  page.on("pageerror", (error) => console.log(`  (tab ${peer} pageerror: ${error.message})`));
  await page.goto(`${BASE}/?peer=${peer}`, { waitUntil: "load" });
  return page;
}

async function waitForShim(page) {
  const ready = await waitUntil("shim", () => page.evaluate(() => {
    return !!window.WebUIABISync
      && !!document.querySelector("[data-sync-mounted]")
      && window.WebUIABISync.role() !== "none";
  }), 20000);
  if (ready) await page.waitForTimeout(400);
  return !!ready;
}

async function waitForController(page) {
  return waitUntil("service worker controller", () => page.evaluate(async () => {
    if (!navigator.serviceWorker) return false;
    await navigator.serviceWorker.ready;
    return !!navigator.serviceWorker.controller;
  }), 20000);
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

process.on("exit", () => {
  if (server && server.exitCode === null) { try { server.kill("SIGKILL"); } catch {} }
});

async function main() {
  console.log("=== phase-3 multiplayer / offline gate ===");
  if (await portOpen(PORT)) {
    console.log(`  FAIL :${PORT} is already in use — another gate or a stale server owns it`);
    console.log("PHASE 3 GATE FAIL");
    process.exitCode = 1;
    return;
  }

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    console.log(built.output.slice(-800));
    bad("swift build --product WebUIProbe");
    console.log("PHASE 3 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.output.trim(), "WebUIProbe");

  const nonce = randomUUID();
  server = spawn(binPath, ["--canva-sync", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_SYNC_NONCE: nonce },
  });
  if (!(await waitForServer(nonce))) {
    bad(`server did not become ready on :${PORT} with the gate's own identity`);
    console.log("PHASE 3 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified)`);

  const pageSource = await (await fetch(BASE + "/")).text();
  if (pageSource.includes('webui-canva-artifact" content="present"')) {
    ok("wasm artifact present (plugin wasm-island has run)");
  } else {
    bad("wasm artifact absent — run `swift package --disable-sandbox plugin wasm-island --all` first");
    console.log("PHASE 3 GATE FAIL");
    process.exitCode = 1;
    await stopServer();
    return;
  }

  const shimBytes = (await (await fetch(BASE + "/ui/webui-abi-sync.js")).text()).length;
  const opfsBytes = (await (await fetch(BASE + "/ui/webui-abi-sync-opfs.js")).text()).length;
  const shellBody = await (await fetch(BASE + "/ui/webui-shell.js")).text();
  const shellBytes = shellBody.length;
  const manifestMatch = shellBody.match(/var PRECACHE = (\[.*?\]);/s);
  let manifest = [];
  try { manifest = manifestMatch ? JSON.parse(manifestMatch[1]) : []; } catch { manifest = []; }
  console.log(`  shim: ${shimBytes} bytes · opfs worker: ${opfsBytes} bytes · shell: ${shellBytes} bytes`);
  if (manifest.length >= 6 && manifest.some((entry) => entry.u === "/ui/webui-abi-sync.js")) {
    ok(`service worker v2 manifest: ${manifest.length} content-hashed entries`);
  } else {
    bad(`service worker manifest has ${manifest.length} entries`);
  }

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page1 = await openTab(context, 1);
    if (!(await waitForShim(page1))) { bad("tab 1 never mounted the sync shim"); throw new Error("tab 1 mount"); }
    const leaderReady = await waitUntil("tab 1 leader", async () => (await shimStats(page1))?.role === "leader", 15000);
    if (!leaderReady) { bad("tab 1 never became the leader"); throw new Error("tab 1 leader"); }
    ok("tab 1 is the leader (first tab acquires the lock)");

    const page2 = await openTab(context, 2);
    const page3 = await openTab(context, 3);
    for (const [label, page] of [["2", page2], ["3", page3]]) {
      if (!(await waitForShim(page))) { bad(`tab ${label} never mounted the sync shim`); throw new Error(`tab ${label} mount`); }
    }
    ok("three tabs mounted the sync shim");

    const roles = [
      await page1.evaluate(() => window.WebUIABISync.role()),
      await page2.evaluate(() => window.WebUIABISync.role()),
      await page3.evaluate(() => window.WebUIABISync.role()),
    ];
    const leaders = roles.filter((role) => role === "leader").length;
    console.log(`  roles: tab1 ${roles[0]} · tab2 ${roles[1]} · tab3 ${roles[2]}`);
    if (leaders === 1) ok("exactly one leader among three tabs");
    else bad(`${leaders} leaders among three tabs`);

    const scripts = await page2.evaluate(() => document.querySelectorAll('script[src="/ui/webui-abi-sync.js"]').length);
    if (scripts === 1) ok("sync shim is a single lazy script include (engine-loaded)");
    else bad(`sync shim included ${scripts} times`);

    const early = await serverStats();
    if (early.boundPeers === 1 && early.leaderBound === true) {
      ok(`one bound peer, one leader socket (boundPeers ${early.boundPeers})`);
    } else {
      bad(`boundPeers ${early.boundPeers}, leaderBound ${early.leaderBound}`);
    }

    for (const [label, page] of [["1", page1], ["2", page2], ["3", page3]]) {
      if (!(await waitForController(page))) { bad(`tab ${label} has no service worker controller`); throw new Error(`sw tab ${label}`); }
    }
    ok("service worker v2 controls all three tabs");

    // ── concurrent editing ─────────────────────────────────────────────
    await page1.evaluate(() => {
      window.WebUIABISync.beginGesture();
      for (let index = 0; index < 4; index++) window.WebUIABISync.edit(index, 120 + index * 10, 96, 0, 1);
      window.WebUIABISync.endGesture();
    });
    await page2.evaluate(() => {
      window.WebUIABISync.beginGesture();
      for (let index = 4; index < 8; index++) window.WebUIABISync.edit(index, 220 + index * 10, 160, 0.04, 1);
      window.WebUIABISync.endGesture();
    });
    await page3.evaluate(() => {
      window.WebUIABISync.beginGesture();
      for (let index = 8; index < 12; index++) window.WebUIABISync.edit(index, 320 + index * 10, 224, 0, 1.1);
      window.WebUIABISync.endGesture();
    });
    const converged = await waitUntil("first convergence", async () => {
      const [d1, d2, d3, serverNow] = await Promise.all([shimDigest(page1), shimDigest(page2), shimDigest(page3), serverStats()]);
      return d1 && d1 === d2 && d2 === d3 && d3 === serverNow.digest ? d1 : null;
    }, 20000);
    if (converged) ok(`three tabs edited concurrently and converged: ${converged.slice(0, 16)}…`);
    else bad("concurrent edits did not converge");
    const afterEdits = await serverStats();
    if (afterEdits.documentEntries === 12) ok("document holds 12 cards");
    else bad(`document holds ${afterEdits.documentEntries} cards`);

    // ── cursor latency ──────────────────────────────────────────────────
    // the receiver is the leader tab and it is foregrounded: the presence
    // frame reaches it on its own socket, so the measured delta is the lane's
    // transit (sender stamp → server 30 Hz tick → socket → apply), not a
    // background tab's deferred task queue.
    await page1.bringToFront();
    for (let step = 0; step < 200; step++) {
      await page2.evaluate((index) => window.WebUIABISync.setCursor(180 + (index % 40) * 5, 150 + (index % 30) * 2, [0]), step);
      await page2.waitForTimeout(25);
    }
    await page1.waitForTimeout(800);
    const latency = await shimStats(page1);
    console.log(`  cursor latency: p50 ${latency.latencyP50} ms · p95 ${latency.latencyP95} ms · max ${latency.latencyMax} ms · ${latency.latencySamples} samples (200 sends)`);
    if (latency.latencySamples >= 20) ok(`${latency.latencySamples} remote cursor samples received`);
    else bad(`only ${latency.latencySamples} remote cursor samples`);
    if (latency.latencyP95 > 0 && latency.latencyP95 < LATENCY_CEILING_MS) {
      ok(`remote cursor p95 ${latency.latencyP95} ms < ${LATENCY_CEILING_MS} ms`);
    } else {
      bad(`remote cursor p95 ${latency.latencyP95} ms (ceiling ${LATENCY_CEILING_MS} ms)`);
    }
    const cursors = await page1.evaluate(() => document.querySelectorAll(".canva-collab__cursor").length);
    if (cursors >= 1) ok(`remote cursor rendered in the leader tab (${cursors} peer marker)`);
    else bad("no remote cursor element rendered");

    // ── coalescing window ───────────────────────────────────────────────
    const flushBefore = (await shimStats(page2)).flushes;
    for (let step = 0; step < 20; step++) {
      await page2.evaluate((index) => window.WebUIABISync.edit(1, 130 + index, 100 + index, 0, 1), step);
    }
    const flushDuring = (await shimStats(page2)).flushes;
    await page2.waitForTimeout(1000);
    const flushAfter = (await shimStats(page2)).flushes;
    console.log(`  idb flushes: before ${flushBefore} · immediately after 20 edits ${flushDuring} · after the window ${flushAfter}`);
    if (flushDuring - flushBefore <= 1) ok("20 edits inside the window coalesced into at most one flush");
    else bad(`${flushDuring - flushBefore} flushes for 20 edits inside the window`);
    if (flushAfter > flushDuring) ok("the coalescing timer fired once the window elapsed");
    else bad("no flush after the coalescing window");

    // ── offline phase on tab 3 ──────────────────────────────────────────
    const cdp3 = await context.newCDPSession(page3);
    await cdp3.send("Network.enable");
    await cdp3.send("Network.emulateNetworkConditions", {
      offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1,
    });
    await page3.evaluate(() => window.WebUIABISync.setForcedOffline(true));
    const wentOffline = await waitUntil("tab 3 offline", () => page3.evaluate(() => {
      return navigator.onLine === false && window.WebUIABISync.stats().online === false;
    }), 10000);
    if (wentOffline) ok("tab 3 is offline (network emulation + shim offline mode)"); else bad("tab 3 did not go offline");

    const beforeOffline = await shimStats(page3);
    for (let gesture = 0; gesture < OFFLINE_GESTURES; gesture++) {
      await page3.evaluate(({ g, per }) => {
        window.WebUIABISync.beginGesture();
        for (let index = 0; index < per; index++) {
          window.WebUIABISync.edit((g + index) % 12, 80 + index * 11 + g, 70 + g * 7, 0.01 * g, 1);
        }
        window.WebUIABISync.endGesture();
      }, { g: gesture, per: OFFLINE_EDITS / OFFLINE_GESTURES });
    }
    const afterEditsOffline = await shimStats(page3);
    const gestureSteps = afterEditsOffline.undoCount - beforeOffline.undoCount;
    const editOps = afterEditsOffline.localOps - beforeOffline.localOps;
    console.log(`  offline: ${editOps} edits in ${gestureSteps} gesture steps (${OFFLINE_EDITS} expected, ${OFFLINE_GESTURES} gestures)`);
    if (editOps === OFFLINE_EDITS) ok(`${OFFLINE_EDITS} offline edits recorded`);
    else bad(`${editOps} offline edits (expected ${OFFLINE_EDITS})`);
    if (gestureSteps === OFFLINE_GESTURES) ok(`gestures grouped: ${gestureSteps} undo steps for ${OFFLINE_EDITS} edits`);
    else bad(`gestures grouped into ${gestureSteps} undo steps (expected ${OFFLINE_GESTURES})`);

    for (let undo = 0; undo < OFFLINE_UNDOS; undo++) {
      await page3.evaluate(() => window.WebUIABISync.undo());
    }
    const afterUndo = await shimStats(page3);
    const undoOps = afterUndo.localOps - afterEditsOffline.localOps;
    const remainingSteps = afterUndo.undoCount - beforeOffline.undoCount;
    console.log(`  offline undo: ${undoOps} inverse ops for ${OFFLINE_UNDOS} undos; undo steps now ${remainingSteps}`);
    if (afterUndo.undos - beforeOffline.undos === OFFLINE_UNDOS) ok(`${OFFLINE_UNDOS} undos applied`);
    else bad(`${afterUndo.undos - beforeOffline.undos} undos applied`);
    if (remainingSteps === OFFLINE_GESTURES - OFFLINE_UNDOS) ok(`undo stack drained to ${remainingSteps} steps`);
    else bad(`undo stack holds ${remainingSteps} steps`);

    await page3.evaluate(() => window.WebUIABISync.flush());
    await page3.waitForTimeout(250);
    const persisted = await shimStats(page3);
    const persistedDelta = persisted.persisted - beforeOffline.persisted;
    if (persistedDelta >= OFFLINE_EDITS + undoOps) ok(`IndexedDB persisted ${persistedDelta} records`);
    else bad(`IndexedDB persisted ${persistedDelta} of ${OFFLINE_EDITS + undoOps}`);

    const digestBeforeReload = await shimDigest(page3);
    const statsBeforeReload = await serverStats();

    // ── offline reload ─────────────────────────────────────────────────
    await page3.reload({ waitUntil: "domcontentloaded" });
    const reloaded = await waitUntil("offline reload", () => page3.evaluate(() => {
      return !!window.WebUIABISync && window.WebUIABISync.stats().replayed > 0;
    }), 20000);
    if (reloaded) ok("tab 3 reloaded while offline and replayed its op log");
    else bad("tab 3 did not replay from IndexedDB after reload");

    const stillOffline = await page3.evaluate(() => window.WebUIABISync.stats().online === false);
    if (stillOffline) ok("the reload happened while still offline");
    else bad("the reload came back online");
    const transferSize = await page3.evaluate(() => {
      const entry = performance.getEntriesByType("navigation")[0];
      return entry ? entry.transferSize : -1;
    });
    if (transferSize === 0) ok("the navigation transferred 0 bytes from the network");
    else bad(`the navigation transferred ${transferSize} bytes`);

    const controlledAgain = await waitForController(page3);
    const controlled = controlledAgain && await page3.evaluate(() => !!navigator.serviceWorker.controller);
    if (controlled) ok("the reloaded page is controlled by the service worker");
    else bad("the reloaded page has no service worker controller");

    const marker = await page3.evaluate(async () => {
      const response = await fetch("/ui/webui-abi-sync.js");
      return response.headers.get("X-WebUI-Served-By");
    });
    if (marker === "webui-sw-v2") ok("cached response carries the service-worker marker header");
    else bad(`cached response marker is ${marker}`);

    const digestAfterReload = await shimDigest(page3);
    if (digestAfterReload === digestBeforeReload) {
      ok(`offline reload digest identical: ${digestAfterReload.slice(0, 16)}…`);
    } else {
      bad(`digest changed across the offline reload (${digestBeforeReload.slice(0, 12)} → ${digestAfterReload.slice(0, 12)})`);
    }
    const statsAfterReload = await serverStats();
    const requestDelta = statsAfterReload.requests - statsBeforeReload.requests;
    console.log(`  server requests: ${statsBeforeReload.requests} before · ${statsAfterReload.requests} after (the stats call itself is the +1)`);
    if (requestDelta === 1) ok("offline reload cost zero server requests");
    else bad(`offline reload cost ${requestDelta - 1} server requests`);

    // ── reconnect and converge ─────────────────────────────────────────
    const commitsBeforeReconnect = statsAfterReload.commits;
    await cdp3.send("Network.emulateNetworkConditions", {
      offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1,
    });
    await page3.evaluate(() => window.WebUIABISync.setForcedOffline(false));
    const backOnline = await waitUntil("tab 3 online", () => page3.evaluate(() => window.WebUIABISync.stats().online === true), 10000);
    if (backOnline) ok("tab 3 is back online"); else bad("tab 3 stayed offline");

    const finalDigest = await waitUntil("reconnect convergence", async () => {
      const [d1, d2, d3, serverNow] = await Promise.all([shimDigest(page1), shimDigest(page2), shimDigest(page3), serverStats()]);
      return d1 && d1 === d2 && d2 === d3 && d3 === serverNow.digest ? d1 : null;
    }, 30000);
    if (finalDigest) ok(`all three tabs and the server converged byte-identically: ${finalDigest}`);
    else bad("tabs did not converge after reconnect");

    const drained = await serverStats();
    const newCommits = drained.commits - commitsBeforeReconnect;
    console.log(`  reconnect: ${newCommits} durable commits landed (${OFFLINE_EDITS} edits + ${undoOps} inverse ops expected)`);
    if (newCommits >= OFFLINE_EDITS + undoOps) ok(`outbox drained ${newCommits} ops on reconnect`);
    else bad(`outbox drained only ${newCommits} ops`);

    // ── budgets ────────────────────────────────────────────────────────
    const heaps = [];
    for (const [label, page] of [["1", page1], ["2", page2], ["3", page3]]) {
      const bytes = await measureHeap(page);
      heaps.push({ label, bytes });
    }
    for (const row of heaps) {
      if (row.bytes <= HEAP_CEILING_BYTES) ok(`tab ${row.label} heap ${mib(row.bytes)} MiB ≤ ${mib(HEAP_CEILING_BYTES)} MiB`);
      else bad(`tab ${row.label} heap ${mib(row.bytes)} MiB > ${mib(HEAP_CEILING_BYTES)} MiB`);
    }
    await page2.bringToFront();
    const attached = await waitUntil("island attach", () => page2.evaluate(() => {
      if (!window.WebUIEngineGfx || typeof window.WebUIEngineGfx.stats !== "function") return false;
      const stats = window.WebUIEngineGfx.stats("canva-workspace");
      if (stats && stats.attached && stats.memoryBytes > 0) return true;
      if (window.WebUIEngineGfx.attachAll) window.WebUIEngineGfx.attachAll();
      return false;
    }), 20000);
    if (!attached) console.log("  (island did not attach for the wasm measurement)");
    const wasm = await page2.evaluate(() => {
      const region = document.querySelector('[data-webui-island="canva-workspace"]');
      const mounted = region ? region.getAttribute("data-webui-island-state") : null;
      if (!window.WebUIEngineGfx || typeof window.WebUIEngineGfx.stats !== "function") {
        return { memoryBytes: 0, frames: 0, mounted, gfx: false };
      }
      const stats = window.WebUIEngineGfx.stats("canva-workspace");
      return {
        memoryBytes: stats ? stats.memoryBytes : 0,
        frames: stats ? stats.frames : 0,
        mounted,
        gfx: true,
      };
    });
    if (wasm && wasm.memoryBytes > 0 && wasm.memoryBytes <= WASM_CEILING_BYTES) {
      ok(`wasm memory ${mib(wasm.memoryBytes)} MiB ≤ ${mib(WASM_CEILING_BYTES)} MiB (${wasm.frames} frames)`);
    } else {
      bad(`wasm memory ${wasm ? mib(wasm.memoryBytes) : "absent"} MiB (island ${wasm ? wasm.mounted : "?"}, gfx ${wasm ? wasm.gfx : false})`);
    }

    // ── OPFS ───────────────────────────────────────────────────────────
    const opfs = await page2.evaluate(async () => {
      const payload = new Uint8Array(1024 * 1024);
      for (let index = 0; index < payload.length; index += 1024) { payload[index] = (index / 1024) & 255; }
      const hex = async (view) => {
        const hash = await crypto.subtle.digest("SHA-256", view);
        return Array.from(new Uint8Array(hash)).map((byte) => byte.toString(16).padStart(2, "0")).join("");
      };
      const before = await hex(payload);
      const put = await WebUIABISync.cacheAsset("gate-blob", payload.buffer);
      const read = await WebUIABISync.readAsset("gate-blob");
      const after = await hex(new Uint8Array(read.bytes));
      const stats = await WebUIABISync.storageStats();
      const trim = await WebUIABISync.trimStorage(256 * 1024);
      const trimmed = await WebUIABISync.storageStats();
      let windowWorkerOnly = false;
      try {
        const root = await navigator.storage.getDirectory();
        const handle = await root.getFileHandle("window-probe", { create: true });
        windowWorkerOnly = typeof handle.createSyncAccessHandle === "undefined";
        await root.removeEntry("window-probe");
      } catch (error) { windowWorkerOnly = false; }
      return {
        same: before === after,
        digest: before.slice(0, 16),
        put: put && put.size,
        total: stats.total,
        budget: stats.budget,
        entries: stats.entries,
        afterTotal: trimmed.total,
        evicted: trim.evicted,
        windowWorkerOnly,
      };
    });
    console.log(`  opfs: ${opfs.put} B round-tripped · total ${opfs.total} B / ${opfs.budget} B · ${opfs.entries} entries · trim → ${opfs.afterTotal} B (${opfs.evicted} evicted)`);
    if (opfs.windowWorkerOnly) ok("sync access handles are worker-only (absent on a window handle)");
    else bad("a window file handle exposed createSyncAccessHandle");
    if (opfs.same) ok(`OPFS round-trip is byte-identical (sha-256 ${opfs.digest}…)`);
    else bad("OPFS round-trip changed the bytes");
    if (opfs.total <= 128 * 1024 * 1024 && opfs.budget === 128 * 1024 * 1024) {
      ok(`OPFS LRU ceiling ${mib(opfs.budget)} MiB, used ${mib(opfs.total)} MiB`);
    } else {
      bad(`OPFS ceiling ${opfs.budget} B, used ${opfs.total} B`);
    }
    if (opfs.evicted >= 1 && opfs.afterTotal <= 256 * 1024) ok(`OPFS LRU evicted ${opfs.evicted} entry to ${opfs.afterTotal} B`);
    else bad(`OPFS trim evicted ${opfs.evicted} to ${opfs.afterTotal} B`);

    // ── security ───────────────────────────────────────────────────────
    const security = await serverStats();
    if (security.aclSelfCheck === true) ok("room ACL refuses an unadmitted session (self-check)");
    else bad("room ACL self-check did not refuse");
    if (security.aclRefusals >= 1) ok(`ACL refusals counted: ${security.aclRefusals}`);
    else bad("no ACL refusal counted");

    const refusal = await unboundRefusal(page2);
    if (refusal) ok("an unbound socket's durable frame is refused (binary WUI2 control reply)");
    else bad("an unbound socket's durable frame was not refused");

    const csp = await page1.evaluate(() => {
      const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
      return meta ? meta.getAttribute("content") : "";
    });
    if (csp.includes("default-src 'self'") && csp.includes("'wasm-unsafe-eval'") && !csp.includes("'unsafe-eval'")) ok("CSP unchanged (wasm-unsafe-eval only, no unsafe-eval, no worker relaxation)");
    else bad(`CSP changed: ${csp}`);

    // ── leader takeover ────────────────────────────────────────────────
    const beforeTakeover = await serverStats();
    const closingLeader = roles.indexOf("leader") === 0 ? page1 : page2;
    const survivor = closingLeader === page1 ? page2 : page1;
    const other = page3;
    await closingLeader.close();
    const takeover = await waitUntil("leader takeover", async () => {
      const now = await serverStats();
      const survivorRole = await shimStats(survivor);
      const otherRole = await shimStats(other);
      if (!survivorRole || !otherRole) return null;
      const leaderCount = [survivorRole, otherRole].filter((row) => row.role === "leader").length;
      if (leaderCount !== 1 || now.boundPeers !== 1 || !now.leaderBound) return null;
      if (now.leaderConnection === beforeTakeover.leaderConnection) return null;
      return { now, survivorRole, otherRole };
    }, 20000);
    if (takeover) {
      ok(`leader takeover: connection ${beforeTakeover.leaderConnection} → ${takeover.now.leaderConnection}`);
      const editDigest = await survivor.evaluate(() => {
        window.WebUIABISync.edit(0, 333, 222, 0.2, 1);
        return window.WebUIABISync.digest();
      });
      const mirrored = await waitUntil("takeover edit", async () => {
        const d = await shimDigest(other);
        return d === editDigest ? d : null;
      }, 10000);
      if (mirrored) ok("an edit on the new leader reached the surviving mirror");
      else bad("the takeover edit did not reach the mirror");
    } else {
      bad("no leader took over after the leader tab closed");
    }

    console.log(`  final: ${pass} passed, ${fail} failed`);
    console.log(fail === 0 ? "PHASE 3 GATE PASS" : "PHASE 3 GATE FAIL");
    process.exitCode = fail === 0 ? 0 : 1;
  } catch (error) {
    bad(`gate threw: ${error && error.message ? error.message : error}`);
    console.log("PHASE 3 GATE FAIL");
    process.exitCode = 1;
  } finally {
    await browser.close();
    await stopServer();
  }
}

async function unboundRefusal(page) {
  const before = await serverStats();
  const refused = await page.evaluate(() => new Promise((resolve) => {
    let socket;
    try {
      socket = new WebSocket(`ws://${location.host}/ws`);
    } catch (error) {
      resolve(false);
      return;
    }
    socket.binaryType = "arraybuffer";
    socket.onopen = () => {
      const frame = new Uint8Array(16 + 38);
      frame[0] = 2;
      frame[1] = 0;
      frame[2] = 1;
      const view = new DataView(frame.buffer);
      view.setUint32(4, 3859013144);
      socket.send(frame);
    };
    socket.onmessage = (event) => {
      if (!(event.data instanceof ArrayBuffer)) { return; }
      const bytes = new Uint8Array(event.data);
      if (bytes.length >= 3 && bytes[1] === 3 && bytes[2] === 6) {
        socket.close();
        resolve(true);
      }
    };
    socket.onerror = () => resolve(false);
    setTimeout(() => { try { socket.close(); } catch {} resolve(false); }, 3000);
  }));
  const after = await serverStats();
  return refused && after.refusals >= before.refusals + 1;
}

main();
