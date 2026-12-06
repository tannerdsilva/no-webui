#!/usr/bin/env node
// designer/perf-gate.mjs — the 2 GB raspberry pi 5 client budget gate (D0).
//
// the plan's §0.2 floor is a 2 GB pi 5: chromium, the engine and the capability
// islands share 2,048 MiB with the kernel, the compositor and (co-hosted) the
// swift server. this gate measures three client ceilings on the deployed
// WebUISmokeTest page in headless chromium:
//
//   1. live dom nodes  ≤ 1,500   document.getElementsByTagName("*").length
//   2. idle rAF calls  == 0      a counting pass-through over a 2,000 ms window
//                                with no input and no navigation
//   3. js heap         ≤ 64 MiB  CDP Performance.getMetrics JSHeapUsedSize,
//                                sampled after a forced HeapProfiler GC
//
// the three budgets are not timing-sensitive, so cpu throttle is evidence, not
// a gate: after the measurements the page is run under
// Emulation.setCPUThrottlingRate {rate: 4} and a fixed workload's observed
// slowdown is printed. rate 4 is NOT a calibrated 4x on this host (S1/S2 and
// this gate measure ~2x), so the factor is reported, never assumed.
//
// usage:
//   node designer/perf-gate.mjs              builds, serves :9124, measures, exits 0/1
//   node designer/perf-gate.mjs --self-test  serves a deliberately bad synthetic
//                                            page on :9125 and asserts every
//                                            criterion reports FAILURE (exit 1)
//
// --self-test is the negative control: a gate that has never failed has not been
// shown to measure anything, so this mode must report all three criteria as
// failed and exit non-zero. if a criterion passes on a page built to violate it,
// the self-test exits 2 — that is a blind instrument, not a passing gate.
//
// this host is an arm64 macOS workstation, not a 2 GB pi 5. the gate is a proxy
// for the client-side ceilings; the real pi 5 reading is owed (D22).
//
// :9124 is deliberate: designer/browser-smoke.mjs owns :9123, and a gate must
// never collide with another gate's server.

import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9124;
const SELF_TEST_PORT = 9125;
const BASE = `http://127.0.0.1:${PORT}`;

const DOM_NODE_CEILING = 1500;
const IDLE_RAF_CEILING = 0;
const HEAP_CEILING_BYTES = 64 * 1024 * 1024;
// how long the page is left alone after `load` (and after every island region
// reached a terminal state) before the dom count is taken and the idle window
// opens. islands mount asynchronously from their wasm artifacts, so a shorter
// settle measures a half-mounted page.
const SETTLE_MS = 1500;
// the idle window itself: no input, no navigation, only the page's own
// scheduling. the engine uses rAF for pointer-move coalescing and selection
// quotes, so a quiet page schedules none.
const IDLE_WINDOW_MS = 2000;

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

async function waitForServer(base, nonce, tries = 60) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(base + "/");
      // prove this is our own spawned server, not a stale process on the port
      if (r.ok && r.headers.get("x-webui-smoke-nonce") === nonce) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

// a counting pass-through over window.requestAnimationFrame. installed before
// any page script runs, so the engine's own scheduling is counted from boot.
async function installRafCounter(page) {
  await page.addInitScript(() => {
    const original = window.requestAnimationFrame.bind(window);
    window.__webuiPerfRafCount = 0;
    window.requestAnimationFrame = function (callback) {
      window.__webuiPerfRafCount += 1;
      return original(callback);
    };
  });
}

// prove the instrument is live before trusting a zero delta: schedule one frame
// of our own and require the counter to move. an absent or dead wrapper would
// otherwise read as "0 idle callbacks" forever.
async function checkRafInstrument(page) {
  return page.evaluate(async () => {
    if (typeof window.__webuiPerfRafCount !== "number") return { live: false, why: "counter missing" };
    const before = window.__webuiPerfRafCount;
    await new Promise((resolve) => window.requestAnimationFrame(resolve));
    const after = window.__webuiPerfRafCount;
    return { live: after > before, before, after };
  });
}

// settle, then the three measurements. returns the raw readings; the caller
// decides pass/fail so both the real gate and the self-test share one path.
async function measureBudgets(page) {
  await page.waitForTimeout(SETTLE_MS);

  const domNodes = await page.evaluate(() => document.getElementsByTagName("*").length);

  const rafStart = await page.evaluate(() => window.__webuiPerfRafCount);
  await page.waitForTimeout(IDLE_WINDOW_MS);
  const rafEnd = await page.evaluate(() => window.__webuiPerfRafCount);
  const idleRafDelta = rafEnd - rafStart;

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

  return { domNodes, idleRafDelta, rafStart, rafEnd, heapBytes, gcForced };
}

function mib(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
}

// report every criterion, never short-circuit: the self-test needs all three
// verdicts, and a failing gate should say exactly which ceilings broke.
function reportBudgets(m) {
  const failures = [];
  if (m.domNodes <= DOM_NODE_CEILING) ok(`dom nodes: ${m.domNodes} ≤ ${DOM_NODE_CEILING}`);
  else { bad(`dom nodes: ${m.domNodes} > ${DOM_NODE_CEILING}`); failures.push("dom"); }

  if (m.idleRafDelta === IDLE_RAF_CEILING) ok(`idle rAF delta: ${m.idleRafDelta} over ${IDLE_WINDOW_MS} ms idle (settle ${SETTLE_MS} ms)`);
  else { bad(`idle rAF delta: ${m.idleRafDelta} over ${IDLE_WINDOW_MS} ms idle (settle ${SETTLE_MS} ms) — expected ${IDLE_RAF_CEILING}`); failures.push("raf"); }

  if (Number.isFinite(m.heapBytes) && m.heapBytes <= HEAP_CEILING_BYTES) {
    ok(`js heap: ${m.heapBytes} B (${mib(m.heapBytes)} MiB) ≤ ${HEAP_CEILING_BYTES} B (64 MiB), GC forced: ${m.gcForced ? "yes" : "no"}`);
  } else {
    bad(`js heap: ${Number.isFinite(m.heapBytes) ? `${m.heapBytes} B (${mib(m.heapBytes)} MiB)` : "unreadable"} > ${HEAP_CEILING_BYTES} B (64 MiB), GC forced: ${m.gcForced ? "yes" : "no"}`);
    failures.push("heap");
  }
  return failures;
}

// a fixed arithmetic workload, timed in the page. run warm, then take the
// fastest of two samples on each side so a jit warm-up is not read as throttle.
async function cpuThrottleFactor(page) {
  const workload = () => page.evaluate(() => {
    const t0 = performance.now();
    let acc = 0;
    for (let i = 0; i < 30_000_000; i++) acc += Math.sqrt(i);
    return { ms: performance.now() - t0, acc };
  });
  const cdp = await page.context().newCDPSession(page);
  await workload();
  const base = Math.min((await workload()).ms, (await workload()).ms);
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: 4 });
  await workload();
  const throttled = Math.min((await workload()).ms, (await workload()).ms);
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: 1 });
  await cdp.detach();
  return { baseMs: base, throttledMs: throttled, factor: throttled / base };
}

// the synthetic page the negative control serves: > 1,500 nodes, a rAF loop
// that never stops, and a heap ballast of retained js arrays (array buffers
// would be external memory and invisible to JSHeapUsedSize).
function selfTestHtml() {
  return `<!doctype html>
<html><head><meta charset="utf-8"><title>perf-gate self-test</title></head>
<body>
<div id="bulk"></div>
<script>
  var bulk = document.getElementById("bulk");
  var frag = document.createDocumentFragment();
  for (var i = 0; i < 1600; i++) {
    var d = document.createElement("div");
    d.textContent = "node " + i;
    frag.appendChild(d);
  }
  bulk.appendChild(frag);

  window.__perfGateBallast = [];
  function spin() {
    window.requestAnimationFrame(spin);
  }
  window.requestAnimationFrame(spin);

  // 2 MiB of packed doubles per tick, retained: 70 ticks ≈ 140 MiB by the
  // time the heap sample lands (~3.5 s after load).
  setInterval(function () {
    if (window.__perfGateBallast.length < 120) {
      var a = new Array(262144);
      for (var j = 0; j < a.length; j++) a[j] = j * 0.5;
      window.__perfGateBallast.push(a);
    }
  }, 50);
</script>
</body></html>`;
}

function startSelfTestServer() {
  const html = selfTestHtml();
  const server = createServer((req, res) => {
    if (req.url === "/" || req.url === "/index.html") {
      res.writeHead(200, { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" });
      res.end(html);
    } else {
      res.writeHead(404, { "content-type": "text/plain" });
      res.end("not found");
    }
  });
  return new Promise((resolve) => server.listen(SELF_TEST_PORT, "127.0.0.1", () => resolve(server)));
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

async function runSelfTest() {
  console.log("=== perf gate self-test: deliberately bad synthetic page ===");
  console.log(`serving > ${DOM_NODE_CEILING} nodes + a rAF loop + heap ballast on :${SELF_TEST_PORT} ...`);
  const server = await startSelfTestServer();
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const page = await context.newPage();
    await installRafCounter(page);
    await page.goto(`http://127.0.0.1:${SELF_TEST_PORT}/`, { waitUntil: "load" });

    const instrument = await checkRafInstrument(page);
    if (!instrument.live) {
      bad(`rAF instrument is blind (${instrument.why ?? `${instrument.before} -> ${instrument.after}`}) — the self-test cannot prove the idle criterion`);
      return 2;
    }

    const m = await measureBudgets(page);
    const failures = reportBudgets(m);
    console.log(`  (settle ${SETTLE_MS} ms, idle window ${IDLE_WINDOW_MS} ms, gc forced: ${m.gcForced ? "yes" : "no"})`);

    if (failures.length === 3) {
      console.log("SELF-TEST PASS — the gate reported all 3 criteria as failed on a page that violates all 3");
      // non-zero on purpose: --self-test proves the gate's failure direction.
      return 1;
    }
    console.log(`SELF-TEST FAIL — only ${failures.length}/3 criteria failed; a criterion that passed here is blind: ${JSON.stringify(failures)}`);
    return 2;
  } finally {
    await browser.close();
    await new Promise((resolve) => server.close(resolve));
  }
}

let server = null;

function stopServer() {
  return new Promise((resolve) => {
    if (!server || server.exitCode !== null) { resolve(); return; }
    server.once("exit", () => resolve());
    try { server.kill("SIGKILL"); } catch {}
    // never let a wedged child hold the gate open.
    setTimeout(() => { try { server.kill("SIGKILL"); } catch {} resolve(); }, 3000).unref();
  });
}

// hard teardown on every exit path (including crashes from piped output): the
// gate's own spawned server must never outlive the gate and poison :9124.
process.on("exit", () => { if (server && server.exitCode === null) { try { server.kill("SIGKILL"); } catch {} } });

async function main() {
  if (SELF_TEST) {
    process.exitCode = await runSelfTest();
    return;
  }

  console.log("=== 2 GB pi 5 client budget gate ===");
  console.log("host: arm64 macOS workstation — proxy for a 2 GB pi 5, not the pi 5 itself");

  const built = await run("swift", ["build"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-400));
    bad("swift build");
    console.log("PERF GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUISmokeTest");

  const nonce = randomUUID();
  server = spawn(binPath, ["--port", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_SMOKE_NONCE: nonce },
  });
  const up = await waitForServer(BASE, nonce);
  if (!up) {
    bad(`server did not become ready on :${PORT} with the gate's own identity (kill any WebUISmokeTest holding :${PORT} and re-run)`);
    console.log("PERF GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified, not a stale process)`);

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const page = await context.newPage();
    await installRafCounter(page);
    await page.goto(BASE + "/", { waitUntil: "load" });

    // islands mount asynchronously from their artifacts; wait for every
    // declared region to reach a terminal state, then settle.
    await page.waitForFunction(() => {
      const regions = Array.from(document.querySelectorAll("[data-webui-island]"));
      return regions.every((el) => {
        const state = el.getAttribute("data-webui-island-state");
        return state === "mounted" || state === "unmapped" || state === "failed";
      });
    }, null, { timeout: 15000 }).catch(() => {});

    const instrument = await checkRafInstrument(page);
    if (!instrument.live) {
      bad(`rAF instrument is blind (${instrument.why ?? `${instrument.before} -> ${instrument.after}`}) — the idle criterion would be vacuous`);
      console.log("PERF GATE FAIL");
      process.exitCode = 1;
      return;
    }
    ok(`rAF instrument live (one forced frame moved the counter ${instrument.before} -> ${instrument.after})`);

    const m = await measureBudgets(page);
    const failures = reportBudgets(m);

    // evidence, not a gate: record the observed slowdown at requested rate 4.
    const throttle = await cpuThrottleFactor(page);
    console.log(`  INFO cpu throttle: requested rate 4, observed ${throttle.factor.toFixed(2)}x (${throttle.baseMs.toFixed(0)} ms -> ${throttle.throttledMs.toFixed(0)} ms; not a calibrated 4x)`);

    if (failures.length === 0) {
      console.log("PERF GATE PASS");
      process.exitCode = 0;
      return;
    }
    console.log(`PERF GATE FAIL — ${failures.length} criterion(s) over budget: ${failures.join(", ")}`);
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
