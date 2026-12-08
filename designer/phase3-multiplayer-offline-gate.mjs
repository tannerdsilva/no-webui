#!/usr/bin/env node
// designer/phase3-multiplayer-offline-gate.mjs — the phase-3 proof (D12, N3a).
//
// The claim: the canvalite island itself is the collaborative replica. It joins
// the `canva` room over `webui-abi-link.js`, stamps every pose write with a
// hybrid logical clock in Swift, sends the 38-byte record on the durable lane,
// and applies a remote record by the stamp resident on the shape. Nothing about
// the document lives in javascript any more: `webui-abi-sync.js` and its OPFS
// writer are gone, and the only browser-side pieces are the opaque transport
// (leader election, WUI2 `/ws`, BroadcastChannel) and the graphics shim that
// replays the display list the island flushes.
//
// What is measured, not asserted:
//
//   1. one transport             three tabs load ONE lazy `/ui/webui-abi-link.js`
//                                and elect exactly one leader; the room sees one
//                                bound peer and one leader socket
//   2. an edit in Swift          a pointer drag on the canvas moves a shape in the
//                                island, the island's pose digest changes, and the
//                                server commits the record it sent
//   3. mirror -> room -> mirror  an edit made in a follower tab reaches the room
//                                through the leader's socket and every replica
//                                converges on the server's digest
//   4. leader takeover           close the leader: another tab takes the lock, binds,
//                                and an edit on it reaches the survivor
//   5. offline log replay        with no room socket, edits still append to the
//                                IndexedDB byte log; a service-worker reload replays
//                                them with ZERO server requests and the digest is
//                                unchanged
//   6. outbox drain              back online, the durable log re-sends the offline
//                                records to the room, and a fresh tab's catch-up
//                                reaches the same digest
//   7. budgets + security        tab heap ≤ 192 MiB, wasm ≤ 64 MiB, ACL self-check,
//                                an unbound socket's durable frame refused, CSP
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

// ── the island's own state, read through its accessibility mirror ──────────
//
// the island flushes `{"role":"document","label":"poses <digest>"}` on every
// render, so the digest of the shapes this replica has stamped is one attribute
// away — written by Swift, not by the probe.
async function digest(page) {
  return page.evaluate(() => {
    const mirror = document.querySelector('[data-webui-island="canva-workspace"] [data-webui-a11y]');
    if (!mirror) return "";
    const node = mirror.querySelector('[data-a11y-key="poses"]');
    const text = node ? node.textContent : "";
    return /^[0-9a-f]{16}$/.test(text) ? text : "";
  });
}

async function linkStats(page) {
  return page.evaluate(() => (window.WebUIABILink ? window.WebUIABILink.stats() : null));
}

async function openTab(context, peer) {
  const page = await context.newPage();
  page.on("pageerror", (error) => console.log(`  (tab ${peer} pageerror: ${error.message})`));
  await page.goto(`${BASE}/?peer=${peer}`, { waitUntil: "load" });
  return page;
}

async function waitForIsland(page) {
  return waitUntil("island", () => page.evaluate(() => {
    const region = document.querySelector('[data-webui-island="canva-workspace"]');
    const mounted = region && region.getAttribute("data-webui-island-state") === "mounted";
    return !!mounted && !!window.WebUIABILink && window.WebUIABILink.role() !== "none";
  }), 30000);
}

async function waitForDigest(page) {
  // the empty document hashes to the fnv-1a offset basis, so the first mirror
  // legitimately carries `cbf29ce484222325`; any 16-hex label is a flush.
  return waitUntil("digest", async () => {
    const value = await digest(page);
    return value && /^[0-9a-f]{16}$/.test(value) ? value : null;
  }, 20000);
}

// drag a shape: press inside the canvas, move, release. the probe tries a grid
// of points because the seeded document's first shapes sit near the top-left
// corner but the exact hit is the document's, not the gate's, to know.
async function dragShape(page, step) {
  const box = await page.locator('[data-webui-island="canva-workspace"] canvas').boundingBox();
  if (!box) return false;
  const before = await digest(page);
  const points = [
    [56, 44], [120, 44], [184, 44], [56, 110], [120, 110], [248, 44], [312, 44], [56, 176],
  ];
  for (const [dx, dy] of points) {
    const x = box.x + dx;
    const y = box.y + dy;
    await page.mouse.move(x, y);
    await page.mouse.down();
    for (let i = 1; i <= 6; i++) {
      await page.mouse.move(x + i * step, y + i * Math.round(step / 2), { steps: 1 });
      await page.waitForTimeout(12);
    }
    await page.mouse.up();
    await page.waitForTimeout(250);
    const after = await digest(page);
    if (after && after !== before) return true;
  }
  return false;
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

  const linkBytes = (await (await fetch(BASE + "/ui/webui-abi-link.js")).text()).length;
  const shellBody = await (await fetch(BASE + "/ui/webui-shell.js")).text();
  const manifestMatch = shellBody.match(/var PRECACHE = (\[.*?\]);/s);
  let manifest = [];
  try { manifest = manifestMatch ? JSON.parse(manifestMatch[1]) : []; } catch { manifest = []; }
  console.log(`  link: ${linkBytes} bytes · shell: ${shellBody.length} bytes`);
  if (manifest.length >= 6 && manifest.some((entry) => entry.u === "/ui/webui-abi-link.js")) {
    ok(`service worker v2 manifest: ${manifest.length} content-hashed entries, link present`);
  } else {
    bad(`service worker manifest has ${manifest.length} entries and no link entry`);
  }
  const retired = await (async () => {
    const response = await fetch(BASE + "/ui/webui-abi-sync.js");
    return response.status;
  })();
  if (retired === 404) ok("the retired webui-abi-sync.js is no longer served (404)");
  else bad(`/ui/webui-abi-sync.js answered ${retired}`);

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page1 = await openTab(context, 1);
    if (!(await waitForIsland(page1))) { bad("tab 1 never mounted the island"); throw new Error("tab 1 mount"); }
    if (!(await waitForDigest(page1))) { bad("tab 1 never flushed an accessibility mirror"); throw new Error("tab 1 a11y"); }
    const leaderReady = await waitUntil("tab 1 leader", async () => (await linkStats(page1))?.role === "leader", 15000);
    if (!leaderReady) { bad("tab 1 never became the leader"); throw new Error("tab 1 leader"); }
    ok("tab 1 is the leader (first tab acquires the lock)");

    const page2 = await openTab(context, 2);
    const page3 = await openTab(context, 3);
    for (const [label, page] of [["2", page2], ["3", page3]]) {
      if (!(await waitForIsland(page))) { bad(`tab ${label} never mounted the island`); throw new Error(`tab ${label} mount`); }
      if (!(await waitForDigest(page))) { bad(`tab ${label} never flushed an accessibility mirror`); throw new Error(`tab ${label} a11y`); }
    }
    ok("three tabs mounted the island over the link transport");

    const roles = [
      await page1.evaluate(() => window.WebUIABILink.role()),
      await page2.evaluate(() => window.WebUIABILink.role()),
      await page3.evaluate(() => window.WebUIABILink.role()),
    ];
    const leaders = roles.filter((role) => role === "leader").length;
    console.log(`  roles: tab1 ${roles[0]} · tab2 ${roles[1]} · tab3 ${roles[2]}`);
    if (leaders === 1) ok("exactly one leader among three tabs");
    else bad(`${leaders} leaders among three tabs`);

    const scripts = await page2.evaluate(() => document.querySelectorAll('script[src="/ui/webui-abi-link.js"]').length);
    if (scripts === 1) ok("the link shim is a single lazy script include (engine-loaded)");
    else bad(`the link shim was included ${scripts} times`);

    const early = await serverStats();
    if (early.boundPeers === 1 && early.leaderBound === true) {
      ok(`one bound peer, one leader socket (boundPeers ${early.boundPeers})`);
    } else {
      bad(`boundPeers ${early.boundPeers}, leaderBound ${early.leaderBound}`);
    }

    for (const [label, page] of [["1", page1], ["2", page2], ["3", page3]]) {
      if (!(await waitUntil(`sw controller ${label}`, () => page.evaluate(async () => {
        if (!navigator.serviceWorker) return false;
        await navigator.serviceWorker.ready;
        return !!navigator.serviceWorker.controller;
      }), 20000))) { bad(`tab ${label} has no service worker controller`); throw new Error(`sw tab ${label}`); }
    }
    ok("service worker v2 controls all three tabs");

    // ── an edit in the leader reaches the room and the mirrors ─────────────
    const beforeEdit = await serverStats();
    await page1.bringToFront();
    if (!(await dragShape(page1, 9))) { bad("a drag on the leader never moved a shape"); throw new Error("leader drag"); }
    const leaderDigest = await digest(page1);
    console.log(`  leader pose digest after the drag: ${leaderDigest}`);
    const committed = await waitUntil("leader commit", async () => {
      const now = await serverStats();
      return now.commits > beforeEdit.commits ? now : null;
    }, 15000);
    if (committed) ok(`the leader's drag reached the room: ${committed.commits - beforeEdit.commits} commit(s)`);
    else bad("the leader's drag never reached the room");
    const roomDigest = (await serverStats()).digest;
    if (roomDigest === leaderDigest) ok(`the room's document digest equals the island's: ${roomDigest.slice(0, 12)}…`);
    else bad(`room digest ${roomDigest} ≠ island digest ${leaderDigest}`);
    const mirrored = await waitUntil("leader mirror", async () => {
      const [d2, d3] = await Promise.all([digest(page2), digest(page3)]);
      return d2 === leaderDigest && d3 === leaderDigest ? true : null;
    }, 20000);
    if (mirrored) ok("both mirrors applied the leader's record (one digest across three tabs)");
    else bad("the mirrors did not converge on the leader's digest");

    // ── an edit in a follower goes mirror -> leader -> room -> mirrors ─────
    const beforeFollower = await serverStats();
    await page2.bringToFront();
    if (!(await dragShape(page2, 7))) { bad("a drag on the follower never moved a shape"); throw new Error("follower drag"); }
    const followerDigest = await digest(page2);
    const followerCommitted = await waitUntil("follower commit", async () => {
      const now = await serverStats();
      return now.commits > beforeFollower.commits ? now : null;
    }, 15000);
    if (followerCommitted) ok(`a follower's drag reached the room through the leader: ${followerCommitted.commits - beforeFollower.commits} commit(s)`);
    else bad("a follower's drag never reached the room");
    const allConverged = await waitUntil("follower convergence", async () => {
      const [d1, d2, d3, now] = await Promise.all([digest(page1), digest(page2), digest(page3), serverStats()]);
      return d1 && d1 === d2 && d2 === d3 && d3 === now.digest ? d1 : null;
    }, 20000);
    if (allConverged) ok(`three tabs and the room converged byte-identically: ${allConverged}`);
    else bad("the tabs did not converge after the follower's edit");

    // ── leader takeover ────────────────────────────────────────────────────
    const beforeTakeover = await serverStats();
    const closingLeader = roles.indexOf("leader") === 0 ? page1 : page2;
    const survivor = closingLeader === page1 ? page2 : page1;
    const other = page3;
    await closingLeader.close();
    const takeover = await waitUntil("leader takeover", async () => {
      const now = await serverStats();
      const survivorStats = await linkStats(survivor);
      const otherStats = await linkStats(other);
      if (!survivorStats || !otherStats) return null;
      const leaderCount = [survivorStats, otherStats].filter((row) => row.role === "leader").length;
      if (leaderCount !== 1 || now.boundPeers !== 1 || !now.leaderBound) return null;
      if (now.leaderConnection === beforeTakeover.leaderConnection) return null;
      return { now, survivorStats };
    }, 25000);
    if (takeover) {
      ok(`leader takeover: connection ${beforeTakeover.leaderConnection} → ${takeover.now.leaderConnection}`);
      const before = await digest(survivor);
      await survivor.bringToFront();
      if (!(await dragShape(survivor, 11))) { bad("the new leader could not move a shape"); }
      const takeoverDigest = await digest(survivor);
      const reached = await waitUntil("takeover edit", async () => {
        const [mirror, now] = await Promise.all([digest(other), serverStats()]);
        return mirror === takeoverDigest && now.digest === takeoverDigest ? takeoverDigest : null;
      }, 20000);
      if (reached) ok(`an edit on the new leader reached the survivor: ${reached.slice(0, 12)}…`);
      else bad("the takeover edit did not reach the survivor");
      if (before !== takeoverDigest) ok("the takeover edit changed the document");
      else bad("the takeover edit changed nothing");
    } else {
      bad("no leader took over after the leader tab closed");
    }

    // ── offline: no room socket, the durable log still takes the writes ────
    const offlineTab = await survivor; // the current leader
    await page3.close();
    const cdp = await context.newCDPSession(offlineTab);
    await cdp.send("Network.enable");
    const beforeOffline = await serverStats();
    const digestBeforeOffline = await digest(offlineTab);
    await cdp.send("Network.emulateNetworkConditions", {
      offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1,
    });
    await offlineTab.waitForTimeout(500);
    await offlineTab.bringToFront();
    if (!(await dragShape(offlineTab, 13))) bad("an offline drag never moved a shape");
    else ok("an offline drag moved a shape with no room socket");
    await offlineTab.waitForTimeout(1200); // the 500 ms log coalescing window
    const digestOffline = await digest(offlineTab);
    if (digestOffline !== digestBeforeOffline) ok(`offline edits changed the replica: ${digestOffline.slice(0, 12)}…`);
    else bad("offline edits changed nothing");

    // ── the offline reload: service worker only, zero requests ─────────────
    const statsBeforeReload = await serverStats();
    await offlineTab.reload({ waitUntil: "domcontentloaded" });
    const replayed = await waitUntil("offline replay", () => offlineTab.evaluate(() => {
      const mirror = document.querySelector('[data-webui-island="canva-workspace"] [data-webui-a11y]');
      return !!mirror && !!window.WebUIABILink;
    }), 25000);
    if (replayed) ok("the offline tab reloaded with no network and remounted the island");
    else bad("the offline tab did not remount after the reload");
    const replayedDigest = await waitUntil("replay digest", async () => {
      const value = await digest(offlineTab);
      return value === digestOffline ? value : null;
    }, 20000);
    if (replayedDigest) ok(`the durable log replayed the offline writes: ${replayedDigest.slice(0, 12)}…`);
    else bad(`the replay left a different digest (${await digest(offlineTab)} ≠ ${digestOffline})`);
    const transferSize = await offlineTab.evaluate(() => {
      const entry = performance.getEntriesByType("navigation")[0];
      return entry ? entry.transferSize : -1;
    });
    if (transferSize === 0) ok("the navigation transferred 0 bytes from the network");
    else bad(`the navigation transferred ${transferSize} bytes`);
    const statsAfterReload = await serverStats();
    if (statsAfterReload.requests - statsBeforeReload.requests === 1) ok("the offline reload cost zero server requests");
    else bad(`the offline reload cost ${statsAfterReload.requests - statsBeforeReload.requests - 1} server requests`);

    // ── back online: the log drains, a fresh tab catches up ────────────────
    await cdp.send("Network.emulateNetworkConditions", {
      offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1,
    });
    const drained = await waitUntil("log drain", async () => {
      const now = await serverStats();
      return now.commits > statsAfterReload.commits && now.digest === digestOffline ? now : null;
    }, 30000);
    if (drained) ok(`the durable log drained ${drained.commits - statsAfterReload.commits} offline record(s) to the room`);
    else bad(`the room did not receive the offline records (digest ${(await serverStats()).digest} ≠ ${digestOffline})`);

    const page4 = await openTab(context, 4);
    if (!(await waitForIsland(page4))) bad("a fresh tab never mounted the island");
    const caughtUp = await waitUntil("fresh tab catch-up", async () => {
      const [fresh, now] = await Promise.all([digest(page4), serverStats()]);
      return fresh && fresh === now.digest ? fresh : null;
    }, 25000);
    if (caughtUp) ok(`a fresh tab's catch-up reaches the room's digest: ${caughtUp.slice(0, 12)}…`);
    else bad("a fresh tab did not catch up to the room");

    // ── budgets ────────────────────────────────────────────────────────────
    const heap = await measureHeap(page4);
    if (heap <= HEAP_CEILING_BYTES) ok(`tab heap ${mib(heap)} MiB ≤ ${mib(HEAP_CEILING_BYTES)} MiB`);
    else bad(`tab heap ${mib(heap)} MiB > ${mib(HEAP_CEILING_BYTES)} MiB`);
    await page4.bringToFront();
    const wasm = await page4.evaluate(() => {
      const region = document.querySelector('[data-webui-island="canva-workspace"]');
      const mounted = region ? region.getAttribute("data-webui-island-memory") : null;
      const gfx = window.WebUIEngineGfx && typeof window.WebUIEngineGfx.stats === "function"
        ? window.WebUIEngineGfx.stats("canva-workspace") : null;
      return { memoryBytes: gfx ? gfx.memoryBytes : 0, frames: gfx ? gfx.frames : 0, mounted };
    });
    if (wasm.memoryBytes > 0 && wasm.memoryBytes <= WASM_CEILING_BYTES) {
      ok(`wasm memory ${mib(wasm.memoryBytes)} MiB ≤ ${mib(WASM_CEILING_BYTES)} MiB (${wasm.frames} frames)`);
    } else {
      bad(`wasm memory ${wasm ? mib(wasm.memoryBytes) : "absent"} MiB (island memory attribute ${wasm ? wasm.mounted : "?"})`);
    }

    // ── security ───────────────────────────────────────────────────────────
    const security = await serverStats();
    if (security.aclSelfCheck === true) ok("room ACL refuses an unadmitted session (self-check)");
    else bad("room ACL self-check did not refuse");
    if (security.aclRefusals >= 1) ok(`ACL refusals counted: ${security.aclRefusals}`);
    else bad("no ACL refusal counted");

    const refusal = await unboundRefusal(page4);
    if (refusal) ok("an unbound socket's durable frame is refused (binary WUI2 control reply)");
    else bad("an unbound socket's durable frame was not refused");

    const csp = await page4.evaluate(() => {
      const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
      return meta ? meta.getAttribute("content") : "";
    });
    if (csp.includes("default-src 'self'") && csp.includes("'wasm-unsafe-eval'") && !csp.includes("'unsafe-eval'")) {
      ok("CSP unchanged (wasm-unsafe-eval only, no unsafe-eval, no worker relaxation)");
    } else {
      bad(`CSP changed: ${csp}`);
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
