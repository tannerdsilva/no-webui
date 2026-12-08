#!/usr/bin/env node
// designer/generic-surface-worker-probe.mjs — the N2a-1 gate.
//
// The claim: ONE Dedicated Worker (`/ui/webui-worker.js`) is the whole
// off-main-thread surface — the legacy `webui_sheet_call` JSON compute door,
// the new generic `webui_worker_exec` binary compute door, and the OPFS blob
// store all answer from the same isolate. Nothing here spawns a second worker.
//
// The probe is self-contained: it serves `designer/assets/webui-worker.js` and
// the built workspaces artifact from a stdlib `http` server on an ephemeral
// port, then drives both Playwright engines against it. No Swift server, no
// npm install, no shell.
//
// What each browser must show:
//   1. `{kind:'init', url}` → `{kind:'ready'}` (the wasm instantiates with
//      stub imports and `_start` runs).
//   2. one legacy `{kind:'call', id, request}` → `{kind:'error', id, message}`:
//      N3c deleted the last per-app compute door, so the legacy JSON entry
//      names its replacement instead of answering a result.
//   3. one `{kind:'exec', id, bytes}` (binary form). The workspaces artifact now
//      installs `ClientABI.workerHook` through `SheetSession`'s `WorkerCompute`,
//      so the door runs the cascade and answers a binary reply
//      (`evaluated u32 | count u32 | sum f64 | count × f64`, big-endian) — never
//      a JSON fall-through.
//   4. OPFS: `put` → `get` (byte-identical) → `stats` (total > 0) → `trim`
//      (over-budget eviction) → `clear` → `stats` (total 0). A browser without
//      `navigator.storage.getDirectory`/`createSyncAccessHandle` in a worker is
//      reported `SKIP (capability)` with the capability named — never a silent
//      pass.
//   5. exactly ONE worker exists. Chromium counts the browser's own worker
//      targets (CDP `Target.getTargets`, `type === 'worker'`) — the same
//      observable `phase4-sheets-gate.mjs` uses. WebKit exposes no dedicated-
//      worker enumeration through Playwright, so it counts `new Worker(...)`
//      constructions through an init-script patch: one construction is one
//      isolate, a second spawn (the failure mode this gate exists for) reads 2.
//
// Usage: node designer/generic-surface-worker-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const WORKER_PATH = join(ROOT, "designer", "assets", "webui-worker.js");

// the brief names `.build/wasm-islands/…`; the `wasm-island` verb writes the
// artifact to `.build/out/Products/Release-webassembly-wasm32/…`. accept both,
// prefer the brief's path if it ever starts existing, and say which one served.
const WASM_CANDIDATES = [
  join(ROOT, ".build", "wasm-islands", "WebUIWorkspacesIsland.wasm"),
  join(ROOT, ".build", "out", "Products", "Release-webassembly-wasm32", "WebUIWorkspacesIsland.wasm"),
];

const PAYLOAD_A = "webui-opfs-probe-payload-alpha";
const PAYLOAD_B = "webui-opfs-probe-payload-beta";
const ANSWER_MS = 20000;

let pass = 0;
let fail = 0;
let skipped = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const skip = (m) => { skipped++; console.log(`  SKIP (capability) ${m}`); };

// a worker that stops answering must fail the gate, never hang it.
function withTimeout(promise, label, ms = ANSWER_MS) {
  let timer;
  const guard = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${label}: no answer in ${ms} ms`)), ms);
  });
  return Promise.race([promise, guard]).finally(() => clearTimeout(timer));
}

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>generic surface worker probe</title></head>
<body><p id="state">booting</p>
<script>
var worker = null;
var ready = null;
var pending = {};
var nextId = 1;
window.probeErrors = [];
window.probe = {
  boot: function (url) {
    worker = new Worker('/ui/webui-worker.js');
    worker.onerror = function (event) {
      window.probeErrors.push(String((event && event.message) || 'worker error'));
    };
    worker.onmessage = function (event) {
      var reply = event.data || {};
      if (reply.kind === 'ready' || reply.kind === 'failed') {
        var resolve = ready;
        ready = null;
        if (resolve) { resolve({ kind: reply.kind, message: reply.message || null }); }
        return;
      }
      var waiter = pending[reply.kind ? reply.id : reply.request];
      if (!waiter) { return; }
      delete pending[reply.kind ? reply.id : reply.request];
      waiter(reply);
    };
    return new Promise(function (resolve) {
      ready = resolve;
      worker.postMessage({ kind: 'init', url: url });
    });
  },
  send: function (message, transfer) {
    var id = nextId++;
    if (message.kind) { message.id = 'c' + id; } else { message.request = id; }
    return new Promise(function (resolve) {
      pending[message.kind ? message.id : message.request] = resolve;
      worker.postMessage(message, transfer || []);
    });
  }
};
</script>
</body></html>`;
}

function serve() {
  const server = createServer((request, response) => {
    const url = (request.url || "/").split("?")[0];
    const send = (status, type, body) => {
      response.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store" });
      response.end(body);
    };
    if (url === "/") { send(200, "text/html; charset=utf-8", pageHTML()); return; }
    if (url === "/ui/webui-worker.js") {
      send(200, "text/javascript; charset=utf-8", readFileSync(WORKER_PATH));
      return;
    }
    if (url === "/wasm/workspaces.wasm") {
      send(200, "application/wasm", readFileSync(server.wasmPath));
      return;
    }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

// the init-script patch that counts worker constructions in both engines. it is
// the WebKit verdict (no worker-target enumeration) and a cross-check in
// Chromium, where the CDP target list is the authoritative count.
function installWorkerCounter() {
  const Native = window.Worker;
  window.__workerConstructs = 0;
  const Wrapped = function (...args) {
    window.__workerConstructs++;
    return new Native(...args);
  };
  Wrapped.prototype = Native.prototype;
  window.Worker = Wrapped;
}

async function workerTargets(browser) {
  const session = await browser.newBrowserCDPSession();
  try {
    const { targetInfos } = await session.send("Target.getTargets");
    return targetInfos.filter((t) => t.type === "worker");
  } finally {
    await session.detach();
  }
}

// ask a throwaway Dedicated Worker of this origin whether OPFS is usable at
// all. its context is closed before the measured page opens, so it never counts
// against the one-worker assertion. the answer names the capability that is
// missing (or the engine's own error) — an OPFS-less engine is reported
// `SKIP (capability)`, never silently passed.
async function opfsCapability(browser, origin) {
  const context = await browser.newContext();
  try {
    const page = await context.newPage();
    await page.goto(origin + "/", { waitUntil: "load" });
    return await withTimeout(page.evaluate(async () => {
      const source = "self.onmessage = async function () {" +
        "var out = {};" +
        "try {" +
        "  if (!self.navigator || !navigator.storage || typeof navigator.storage.getDirectory !== 'function') {" +
        "    out.reason = 'navigator.storage.getDirectory is missing';" +
        "  } else {" +
        "    var root = await navigator.storage.getDirectory();" +
        "    var handle = await root.getFileHandle('capability-probe.bin', { create: true });" +
        "    if (typeof handle.createSyncAccessHandle !== 'function') {" +
        "      out.reason = 'createSyncAccessHandle is missing in a worker';" +
        "    } else {" +
        "      var access = await handle.createSyncAccessHandle();" +
        "      access.close();" +
        "      await root.removeEntry('capability-probe.bin');" +
        "      out.ok = true;" +
        "      out.reason = 'navigator.storage.getDirectory + createSyncAccessHandle';" +
        "    }" +
        "  }" +
        "} catch (error) {" +
        "  out.reason = 'navigator.storage.getDirectory failed: ' + String((error && error.name) || error) + ': ' + String((error && error.message) || '');" +
        "}" +
        "self.postMessage(out); };";
      const url = URL.createObjectURL(new Blob([source], { type: "text/javascript" }));
      const worker = new Worker(url);
      return new Promise((resolve) => {
        const timer = setTimeout(() => resolve({ reason: "createSyncAccessHandle: no answer in 10 s" }), 10000);
        worker.onmessage = (event) => { clearTimeout(timer); resolve(event.data || { reason: "no capability answer" }); };
        worker.onerror = (event) => {
          clearTimeout(timer);
          resolve({ reason: "worker error: " + String((event && event.message) || "") });
        };
        worker.postMessage(1);
      });
    }), "opfs capability");
  } finally {
    await context.close();
  }
}

async function runOne(engineName, launcher, wasmURL, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 58 - engineName.length))}`);
  const browser = await launcher.launch();
  const local = { pass, fail, skipped };
  try {
    const capability = await opfsCapability(browser, origin);
    if (capability.ok) console.log(`  OPFS capability: ${capability.reason}`);
    else console.log(`  OPFS capability: unavailable (${capability.reason})`);

    const context = await browser.newContext();
    await context.addInitScript(installWorkerCounter);
    const page = await context.newPage();
    page.setDefaultTimeout(30000);
    const pageErrors = [];
    page.on("pageerror", (error) => pageErrors.push(error.message));
    page.on("crash", () => pageErrors.push("page crashed"));
    await page.goto(origin + "/", { waitUntil: "load" });

    // 1. init → ready
    const boot = await withTimeout(page.evaluate((url) => window.probe.boot(url), wasmURL), "init");
    if (boot.kind === "ready") ok("init → ready (wasm instantiated, _start ran)");
    else bad(`init → ${boot.kind}: ${boot.message}`);

    // 2. the legacy JSON door is gone, and says so
    const call = await page.evaluate(async () => {
      const reply = await window.probe.send({ kind: "call", id: "legacy", request: JSON.stringify({ op: "stats" }) });
      return { kind: reply.kind, message: reply.message || null, output: reply.output === undefined ? null : reply.output };
    });
    if (call.kind === "error" && /deleted/.test(String(call.message)) && call.output === null) {
      ok("the legacy JSON compute door answered its removal, not a result");
    } else {
      bad(`legacy call answered ${call.kind}: ${JSON.stringify(call.message)} output=${JSON.stringify(call.output)}`);
    }

    // 3. the generic exec door — the workspaces island's WorkerCompute is wired now
    const exec = await page.evaluate(async () => {
      const buffer = new ArrayBuffer(12);
      const view = new DataView(buffer);
      view.setUint32(0, 3, false);
      view.setFloat64(4, 1000, false);
      const reply = await window.probe.send({ kind: "exec", id: "exec-binary", bytes: buffer }, [buffer]);
      return {
        kind: reply.kind,
        message: reply.message || null,
        bytes: reply.bytes ? Array.from(new Uint8Array(reply.bytes)) : null,
        ms: reply.ms,
      };
    });
    if (exec.kind !== "result" || !exec.bytes) {
      bad(`exec answered kind=${exec.kind} message=${JSON.stringify(exec.message)} — expected a binary result`);
    } else if (exec.bytes.length >= 1 && exec.bytes[0] === 0x7b) {
      bad(`exec returned a JSON object (${JSON.stringify(exec.bytes.slice(0, 8))}), not the binary answer`);
    } else if (exec.bytes.length !== 16 + 3 * 8) {
      bad(`exec answered ${exec.bytes.length} bytes, expected 16 + 3*8`);
    } else {
      const reply = new DataView(new Uint8Array(exec.bytes).buffer);
      const evaluated = reply.getUint32(0, false);
      const count = reply.getUint32(4, false);
      const sum = reply.getFloat64(8, false);
      if (evaluated !== 2 || count !== 3 || sum !== 3003) {
        bad(`exec answer decoded evaluated=${evaluated} count=${count} sum=${sum}, expected 2/3/3003`);
      } else {
        ok(`exec (binary) ran WorkerCompute: evaluated=${evaluated}, count=${count}, sum=${sum}, ${exec.bytes.length} bytes, ${Number(exec.ms).toFixed(2)} ms`);
      }
    }

    // 4. OPFS in the same isolate
    if (!capability.ok) {
      skip(`${engineName}: OPFS put/get/stats/trim/clear (${capability.reason})`);
    } else {
      const putA = await withTimeout(page.evaluate(async (text) => {
        const buffer = new TextEncoder().encode(text).buffer;
        const reply = await window.probe.send(
          { t: "put", id: "alpha", bytes: buffer, size: buffer.byteLength },
          [buffer]
        );
        return { t: reply.t, id: reply.id, size: reply.size, written: reply.written, total: reply.total, error: reply.error || null };
      }, PAYLOAD_A), "OPFS put");
      if (putA.t === "put" && putA.written === putA.size && putA.total > 0) {
        ok(`OPFS put wrote ${putA.written} B (total ${putA.total})`);
      } else bad(`OPFS put answered ${JSON.stringify(putA)}`);

      const got = await withTimeout(page.evaluate(async () => {
        const reply = await window.probe.send({ t: "get", id: "alpha" });
        return {
          t: reply.t,
          size: reply.size,
          total: reply.total,
          error: reply.error || null,
          hex: reply.bytes ? Array.from(new Uint8Array(reply.bytes)) : null,
        };
      }), "OPFS get");
      const expected = Array.from(Buffer.from(PAYLOAD_A, "utf8"));
      const identical = got.hex !== null && got.hex.length === expected.length && got.hex.every((b, i) => b === expected[i]);
      if (got.t === "get" && identical) ok(`OPFS get returned the ${got.size} B payload byte-identically`);
      else bad(`OPFS get did not round-trip (t=${got.t} size=${got.size} error=${got.error} hex=${got.hex && got.hex.length})`);

      const stats = await withTimeout(page.evaluate(async () => {
        const reply = await window.probe.send({ t: "stats" });
        return { t: reply.t, entries: reply.entries, total: reply.total, budget: reply.budget, ids: reply.ids };
      }), "OPFS stats");
      if (stats.t === "stats" && stats.total > 0 && stats.entries >= 1 && Array.isArray(stats.ids)) {
        ok(`OPFS stats reports ${stats.entries} entr(y/ies), total ${stats.total} B, budget ${stats.budget}`);
      } else bad(`OPFS stats answered ${JSON.stringify(stats)}`);

      const trim = await withTimeout(page.evaluate(async () => {
        const reply = await window.probe.send({ t: "trim" });
        return { t: reply.t, evicted: reply.evicted, total: reply.total };
      }), "OPFS trim");
      if (trim.t === "trim" && trim.evicted === 0 && trim.total > 0) ok("OPFS trim under budget evicted nothing");
      else bad(`OPFS trim under budget answered ${JSON.stringify(trim)}`);

      const putB = await withTimeout(page.evaluate(async (text) => {
        const buffer = new TextEncoder().encode(text).buffer;
        const reply = await window.probe.send(
          { t: "put", id: "beta", bytes: buffer, size: buffer.byteLength },
          [buffer]
        );
        return { t: reply.t, written: reply.written, total: reply.total };
      }, PAYLOAD_B), "OPFS put (second)");
      if (putB.t === "put" && putB.total > 0) ok(`OPFS put added a second entry (total ${putB.total})`);
      else bad(`OPFS second put answered ${JSON.stringify(putB)}`);

      const evict = await withTimeout(page.evaluate(async () => {
        const reply = await window.probe.send({ t: "trim", budget: 8 });
        return { t: reply.t, evicted: reply.evicted, total: reply.total };
      }), "OPFS trim over budget");
      if (evict.t === "trim" && evict.evicted >= 1 && evict.total === 0) {
        ok(`OPFS trim over budget evicted ${evict.evicted} entr(y/ies) down to ${evict.total} B`);
      } else bad(`OPFS over-budget trim answered ${JSON.stringify(evict)}`);

      const cleared = await withTimeout(page.evaluate(async () => {
        const reply = await window.probe.send({ t: "clear" });
        const after = await window.probe.send({ t: "stats" });
        return { t: reply.t, total: reply.total, after: { entries: after.entries, total: after.total } };
      }), "OPFS clear");
      if (cleared.t === "clear" && cleared.total === 0) ok("OPFS clear reported total 0");
      else bad(`OPFS clear answered ${JSON.stringify(cleared)}`);
      if (cleared.after.entries === 0 && cleared.after.total === 0) ok("OPFS stats after clear reports 0 entries, total 0");
      else bad(`OPFS stats after clear answered ${JSON.stringify(cleared.after)}`);
    }

    // 5. exactly one worker
    const constructs = await withTimeout(page.evaluate(() => window.__workerConstructs), "worker count");
    if (engineName === "chromium") {
      const targets = await workerTargets(browser);
      if (targets.length === 1) ok("exactly one worker target (CDP Target.getTargets, type=worker)");
      else bad(`${targets.length} worker targets live: ${targets.map((t) => t.url).join(", ")}`);
      if (constructs === 1) ok(`one Worker construction recorded (${constructs})`);
      else bad(`${constructs} Worker constructions recorded`);
    } else {
      if (constructs === 1) ok("exactly one worker (init-script Worker-construction counter; WebKit exposes no worker-target list)");
      else bad(`${constructs} Worker constructions recorded — a second isolate spawned`);
    }

    const errors = pageErrors.filter((m) => !/WebSocket|ws:\/\/|net::ERR|Failed to load resource/i.test(m));
    const probeErrors = await page.evaluate(() => window.probeErrors);
    if (errors.length === 0 && probeErrors.length === 0) ok("no uncaught page or worker errors");
    else bad(`page errors: ${errors.concat(probeErrors).join(" | ")}`);
  } catch (error) {
    bad(`unexpected: ${error && error.message ? error.message : error}`);
  } finally {
    try { await browser.close(); } catch (error) { }
    const localPass = pass - local.pass;
    const localFail = fail - local.fail;
    const localSkip = skipped - local.skipped;
    if (localFail === 0) {
      console.log(`  ${engineName.toUpperCase()} ${localSkip ? `PASS (${localPass} assertions, ${localSkip} skipped)` : `PASS (${localPass} assertions)`}`);
    } else {
      console.log(`  ${engineName.toUpperCase()} FAIL (${localPass} passed, ${localFail} failed)`);
    }
  }
}

let server = null;

async function main() {
  console.log("=== generic surface worker probe (unified compute + OPFS isolate) ===");
  const wasmPath = WASM_CANDIDATES.find((candidate) => existsSync(candidate));
  if (!wasmPath) {
    bad("no workspaces wasm artifact — build one with `swift package --disable-sandbox plugin wasm-island --all`");
    console.log("  looked for:\n    " + WASM_CANDIDATES.join("\n    "));
    console.log("\nGENERIC WORKER PROBE FAIL");
    process.exitCode = 1;
    return;
  }
  const workerBytes = readFileSync(WORKER_PATH).length;
  console.log(`worker: designer/assets/webui-worker.js (${workerBytes} B)`);
  console.log(`wasm:   ${wasmPath.replace(ROOT + "/", "")}`);

  server = serve();
  server.wasmPath = wasmPath;
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  console.log(`server: ${origin} (ephemeral port, stdlib http)`);

  try {
    await runOne("chromium", chromium, `${origin}/wasm/workspaces.wasm`, origin);
    await runOne("webkit", webkit, `${origin}/wasm/workspaces.wasm`, origin);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }

  console.log(`\n${pass} passed, ${fail} failed, ${skipped} skipped`);
  if (fail === 0) {
    console.log("GENERIC WORKER PROBE PASS");
    process.exitCode = 0;
  } else {
    console.log("GENERIC WORKER PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();
process.exit(process.exitCode === 0 ? 0 : 1);
