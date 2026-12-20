#!/usr/bin/env node
// designer/opfs-trim-probe.mjs — the WA-19 OPFS trim() gate.
//
// drives the real OPFS store in `designer/assets/webui-worker.js` through the
// same Dedicated-Worker path the engine uses (`new Worker('/ui/webui-worker.js')`)
// and proves the trim() contract:
//   1. a small budget is honoured (`trim` sets and applies it);
//   2. three puts evict oldest-first one-by-one, the newest entry is kept;
//   3. `get` refreshes LRU order (and `put` refreshes an existing id);
//   4. a single oversized entry is retained by the put that wrote it and
//      reports `over: true`;
//   5. a failing `removeEntry` leaves `used` unchanged, does not loop, and
//      lets the next candidate be tried;
//   6. trim stops as soon as `used <= BUDGET` — no over-eviction.
//
// self-contained: a stdlib `http` server serves the worker on an ephemeral
// port, then chromium and webkit are driven against it. an engine without the
// worker OPFS capability is reported `SKIP (capability)` with the reason, never
// silently passed.
//
// Usage: node designer/opfs-trim-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const WORKER_PATH = join(ROOT, "designer", "assets", "webui-worker.js");
const WORKER_SOURCE = readFileSync(WORKER_PATH, "utf8");
const ANSWER_MS = 20000;

// the delete-failure scenario serves the real worker behind a one-line prelude
// that makes removeEntry('df-fail.bin') reject. nothing in the worker changes:
// this is the only way to drive its failure branch from a browser.
const FAIL_PRELUDE =
  "(function () {\n" +
  "  var proto = self.FileSystemDirectoryHandle && self.FileSystemDirectoryHandle.prototype;\n" +
  "  if (!proto || typeof proto.removeEntry !== 'function') { return; }\n" +
  "  var original = proto.removeEntry;\n" +
  "  proto.removeEntry = function (name) {\n" +
  "    if (String(name) === 'df-fail.bin') {\n" +
  "      return Promise.reject(new DOMException('simulated delete failure', 'InvalidModificationError'));\n" +
  "    }\n" +
  "    return original.call(this, name);\n" +
  "  };\n" +
  "})();\n";

const SCENARIOS = [
  "small_budget",
  "three_puts_oldest_evicted",
  "get_refreshes_lru",
  "single_oversized_retained",
  "delete_failure",
  "no_over_eviction",
];

let pass = 0;
let fail = 0;
let skipped = 0;

function check(condition, label) {
  if (condition) {
    pass++;
    console.log(`    PASS ${label}`);
  } else {
    fail++;
    console.log(`    FAIL ${label}`);
  }
}

function withTimeout(promise, label, ms = ANSWER_MS) {
  let timer;
  const guard = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${label}: no answer in ${ms} ms`)), ms);
  });
  return Promise.race([promise, guard]).finally(() => clearTimeout(timer));
}

function pickTrim(reply) {
  return { t: reply.t, evicted: reply.evicted, total: reply.total, over: reply.over };
}

function idsOf(stats) {
  return (stats.ids || []).map((row) => row.id).sort();
}

function rowOf(stats, id) {
  return (stats.ids || []).find((row) => row.id === id) || null;
}

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>opfs trim probe</title></head>
<body><p id="state">booting</p>
<script>
var worker = null;
var pending = {};
var nextId = 1;
var workerErrors = [];
window.probe = {
  boot: function (url) {
    worker = new Worker(url);
    worker.onerror = function (event) {
      workerErrors.push(String((event && event.message) || 'worker error'));
    };
    worker.onmessage = function (event) {
      var reply = event.data || {};
      var waiter = pending[reply.request];
      if (!waiter) { return; }
      delete pending[reply.request];
      waiter(reply);
    };
    return true;
  },
  send: function (message, transfer) {
    var id = nextId++;
    message.request = id;
    return new Promise(function (resolve) {
      pending[id] = resolve;
      worker.postMessage(message, transfer || []);
    });
  },
  errors: function () { return workerErrors.slice(); },
  putSize: function (id, size) {
    var buffer = new ArrayBuffer(size);
    new Uint8Array(buffer).fill(65);
    return window.probe.send({ t: 'put', id: id, bytes: buffer, size: size }, [buffer]);
  },
  get: function (id) {
    return window.probe.send({ t: 'get', id: id }).then(function (reply) {
      return { t: reply.t, id: reply.id, size: reply.size, total: reply.total, error: reply.error || null };
    });
  },
  stats: function () { return window.probe.send({ t: 'stats' }); },
  trim: function (budget) {
    var message = { t: 'trim' };
    if (typeof budget === 'number') { message.budget = budget; }
    return window.probe.send(message);
  },
  clear: function () { return window.probe.send({ t: 'clear' }); }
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
      send(200, "text/javascript; charset=utf-8", WORKER_SOURCE);
      return;
    }
    if (url === "/fail/webui-worker.js") {
      send(200, "text/javascript; charset=utf-8", FAIL_PRELUDE + WORKER_SOURCE);
      return;
    }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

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
        "    var handle = await root.getFileHandle('trim-capability-probe.bin', { create: true });" +
        "    if (typeof handle.createSyncAccessHandle !== 'function') {" +
        "      out.reason = 'createSyncAccessHandle is missing in a worker';" +
        "    } else {" +
        "      var access = await handle.createSyncAccessHandle();" +
        "      access.close();" +
        "      await root.removeEntry('trim-capability-probe.bin');" +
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

async function openScenario(browser, origin, workerURL) {
  const context = await browser.newContext();
  const page = await context.newPage();
  page.setDefaultTimeout(30000);
  const pageErrors = [];
  page.on("pageerror", (error) => pageErrors.push(error.message));
  page.on("crash", () => pageErrors.push("page crashed"));
  await page.goto(origin + "/", { waitUntil: "load" });
  await withTimeout(page.evaluate((url) => window.probe.boot(url), workerURL), "worker boot");
  return { context, page, pageErrors };
}

async function putSize(page, id, size) {
  return await withTimeout(
    page.evaluate(([id, size]) => window.probe.putSize(id, size), [id, size]),
    `put ${id}`
  );
}

async function getEntry(page, id) {
  return await withTimeout(page.evaluate((id) => window.probe.get(id), id), `get ${id}`);
}

async function stats(page) {
  return await withTimeout(page.evaluate(() => window.probe.stats()), "stats");
}

async function trim(page, budget) {
  return await withTimeout(
    page.evaluate((budget) => window.probe.trim(budget === null ? undefined : budget), budget),
    "trim"
  );
}

async function clear(page) {
  return await withTimeout(page.evaluate(() => window.probe.clear()), "clear");
}

async function scenarioSmallBudget(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/ui/webui-worker.js");
  try {
    const applied = await trim(page, 64);
    check(
      applied.t === "trim" && applied.evicted === 0 && applied.total === 0 && applied.over === false,
      `trim sets a small budget 64 with no entries: ${JSON.stringify(pickTrim(applied))}`
    );
    const empty = await stats(page);
    check(
      empty.budget === 64 && empty.entries === 0 && empty.total === 0 && empty.over === false,
      `stats reflects budget 64 and over=false: ${JSON.stringify({ entries: empty.entries, total: empty.total, budget: empty.budget, over: empty.over })}`
    );
    const put = await putSize(page, "sb-a", 32);
    check(
      put.t === "put" && put.written === 32 && put.total === 32,
      `put 32 B fits budget 64: written=${put.written} total=${put.total}`
    );
    const after = await stats(page);
    check(
      after.entries === 1 && after.total === 32 && after.budget === 64 && after.over === false && idsOf(after).join(",") === "sb-a",
      `stats after put: ${JSON.stringify({ entries: after.entries, total: after.total, over: after.over, ids: idsOf(after) })}`
    );
    await clear(page);
    const cleared = await stats(page);
    check(cleared.entries === 0 && cleared.total === 0 && cleared.over === false, "clear empties the store");
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

async function scenarioThreePuts(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/ui/webui-worker.js");
  try {
    await trim(page, 60);
    const p1 = await putSize(page, "tp-a", 30);
    let s = await stats(page);
    check(
      p1.t === "put" && p1.written === 30 && p1.total === 30 && s.entries === 1 && idsOf(s).join(",") === "tp-a" && s.over === false,
      `put 1: total=${p1.total} ids=${idsOf(s).join(",")}`
    );
    const p2 = await putSize(page, "tp-b", 30);
    s = await stats(page);
    check(
      p2.total === 60 && s.entries === 2 && idsOf(s).join(",") === "tp-a,tp-b" && s.total === 60 && s.over === false,
      `put 2: total=${p2.total} ids=${idsOf(s).join(",")} over=${s.over}`
    );
    const p3 = await putSize(page, "tp-c", 30);
    s = await stats(page);
    check(p3.total === 60, `put 3 evicted exactly the oldest (total=${p3.total})`);
    check(
      s.entries === 2 && idsOf(s).join(",") === "tp-b,tp-c" && s.total === 60 && s.over === false,
      `after 3rd put: oldest tp-a evicted, newest tp-c kept, ids=${idsOf(s).join(",")} total=${s.total}`
    );
    const p4 = await putSize(page, "tp-d", 30);
    s = await stats(page);
    check(p4.total === 60, `put 4 evicted exactly the next-oldest (total=${p4.total})`);
    check(
      s.entries === 2 && idsOf(s).join(",") === "tp-c,tp-d" && s.total === 60,
      `after 4th put: tp-b evicted, newest tp-d kept, ids=${idsOf(s).join(",")} total=${s.total}`
    );
    const shrunk = await trim(page, 35);
    s = await stats(page);
    check(
      shrunk.t === "trim" && shrunk.evicted === 1 && shrunk.total === 30 && shrunk.over === false,
      `explicit trim to 35 evicts one entry: ${JSON.stringify(pickTrim(shrunk))}`
    );
    check(
      s.entries === 1 && idsOf(s).join(",") === "tp-d" && s.total === 30 && s.over === false,
      `newest tp-d survives the shrink: ids=${idsOf(s).join(",")} total=${s.total}`
    );
    const got = await getEntry(page, "tp-d");
    check(got.t === "get" && got.size === 30 && got.error === null, `newest tp-d readable: size=${got.size}`);
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

async function scenarioGetRefreshesLru(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/ui/webui-worker.js");
  try {
    await trim(page, 60);
    await putSize(page, "lru-a", 30);
    await putSize(page, "lru-b", 30);
    const got = await getEntry(page, "lru-a");
    check(got.t === "get" && got.size === 30 && got.error === null, `get lru-a returns ${got.size} B`);
    const before = await stats(page);
    const rowA = rowOf(before, "lru-a");
    const rowB = rowOf(before, "lru-b");
    check(
      rowA !== null && rowB !== null && rowA.at > rowB.at,
      `get refreshed lru-a's at (a=${rowA && rowA.at} b=${rowB && rowB.at})`
    );
    const p3 = await putSize(page, "lru-c", 30);
    const after = await stats(page);
    check(
      p3.total === 60 && after.entries === 2 && idsOf(after).join(",") === "lru-a,lru-c" && after.total === 60,
      `put lru-c evicted the least-recently-used lru-b, kept refreshed lru-a: ids=${idsOf(after).join(",")} total=${after.total}`
    );
    check(rowOf(after, "lru-b") === null && rowOf(after, "lru-a") !== null, "lru-b is gone, lru-a is retained");

    // put also refreshes at and a rewrite does not double-count bytes.
    await clear(page);
    await trim(page, 60);
    await putSize(page, "pr-a", 30);
    await putSize(page, "pr-b", 30);
    const rewrite = await putSize(page, "pr-a", 30);
    const mid = await stats(page);
    check(
      rewrite.total === 60 && mid.entries === 2 && mid.total === 60,
      `rewriting pr-a keeps total 60 (no double count): total=${mid.total} entries=${mid.entries}`
    );
    const midA = rowOf(mid, "pr-a");
    const midB = rowOf(mid, "pr-b");
    check(
      midA !== null && midB !== null && midA.at > midB.at,
      `put refreshed pr-a's at (a=${midA && midA.at} b=${midB && midB.at})`
    );
    const p = await putSize(page, "pr-c", 30);
    const final = await stats(page);
    check(
      p.total === 60 && final.entries === 2 && idsOf(final).join(",") === "pr-a,pr-c" && final.total === 60,
      `put pr-c evicted pr-b, kept refreshed pr-a: ids=${idsOf(final).join(",")} total=${final.total}`
    );
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

async function scenarioSingleOversized(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/ui/webui-worker.js");
  try {
    await trim(page, 50);
    const put = await putSize(page, "big-1", 100);
    check(
      put.t === "put" && put.written === 100 && put.total === 100,
      `put retained a 100 B file under budget 50: written=${put.written} total=${put.total}`
    );
    const s = await stats(page);
    check(
      s.entries === 1 && idsOf(s).join(",") === "big-1" && s.total === 100 && s.budget === 50 && s.over === true,
      `stats reports the single oversized entry with over=true: ${JSON.stringify({ entries: s.entries, total: s.total, budget: s.budget, over: s.over })}`
    );
    const got = await getEntry(page, "big-1");
    check(got.t === "get" && got.size === 100 && got.error === null, `oversized file is still readable: size=${got.size}`);
    const explicit = await trim(page, null);
    check(
      explicit.t === "trim" && explicit.evicted === 1 && explicit.total === 0 && explicit.over === false,
      `explicit trim (no keepId) drops the oversized entry: ${JSON.stringify(pickTrim(explicit))}`
    );
    const end = await stats(page);
    check(end.entries === 0 && end.total === 0 && end.over === false, "store is empty after the explicit trim");
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

async function scenarioDeleteFailure(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/fail/webui-worker.js");
  try {
    await trim(page, 1000);
    const f1 = await putSize(page, "df-fail", 30);
    const f2 = await putSize(page, "df-ok", 30);
    check(f1.total === 30 && f2.total === 60, `setup puts total 60 (df-fail=${f1.total}, df-ok=${f2.total})`);
    const shrunk = await trim(page, 40);
    check(
      shrunk.t === "trim" && shrunk.evicted === 1 && shrunk.total === 30 && shrunk.over === false,
      `delete failure: failed entry not counted, used not subtracted, next candidate evicted: ${JSON.stringify(pickTrim(shrunk))}`
    );
    const s = await stats(page);
    const sum = (s.ids || []).reduce((total, row) => total + row.size, 0);
    check(
      s.entries === 1 && idsOf(s).join(",") === "df-fail" && s.total === 30 && s.over === false && sum === 30,
      `stats consistent after partial failure: entries=${s.entries} ids=${idsOf(s).join(",")} total=${s.total} sum=${sum} over=${s.over}`
    );
    const onlyFailure = await trim(page, 20);
    check(
      onlyFailure.t === "trim" && onlyFailure.evicted === 0 && onlyFailure.total === 30 && onlyFailure.over === true,
      `a lone failing entry terminates without eviction and reports over=true: ${JSON.stringify(pickTrim(onlyFailure))}`
    );
    const s2 = await stats(page);
    check(
      s2.entries === 1 && s2.total === 30 && s2.budget === 20 && s2.over === true,
      `stats after lone failure: entries=${s2.entries} total=${s2.total} budget=${s2.budget} over=${s2.over}`
    );
    const got = await getEntry(page, "df-fail");
    check(got.t === "get" && got.size === 30 && got.error === null, `failing entry's bytes were never lost: size=${got.size}`);
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

async function scenarioNoOverEviction(browser, origin) {
  const { context, page, pageErrors } = await openScenario(browser, origin, origin + "/ui/webui-worker.js");
  try {
    await trim(page, 100);
    const a = await putSize(page, "ov-a", 50);
    const b = await putSize(page, "ov-b", 50);
    const atBudget = await stats(page);
    check(
      a.total === 50 && b.total === 100 && atBudget.entries === 2 && atBudget.total === 100 && atBudget.over === false,
      `two 50 B puts fill budget 100 exactly with over=false (total=${atBudget.total}, over=${atBudget.over})`
    );
    const under = await trim(page, null);
    check(
      under.t === "trim" && under.evicted === 0 && under.total === 100 && under.over === false,
      `trim at exactly BUDGET evicts nothing: ${JSON.stringify(pickTrim(under))}`
    );
    const c = await putSize(page, "ov-c", 10);
    const s = await stats(page);
    check(
      c.total === 60 && s.entries === 2 && idsOf(s).join(",") === "ov-b,ov-c" && s.total === 60 && s.over === false,
      `put ov-c evicted only ov-a and stopped at 60 <= 100 (ids=${idsOf(s).join(",")}, total=${s.total})`
    );
    check(
      rowOf(s, "ov-b") !== null && rowOf(s, "ov-c") !== null && rowOf(s, "ov-a") === null,
      "no over-eviction: both ov-b and ov-c survive"
    );
    const quiet = await trim(page, null);
    check(
      quiet.t === "trim" && quiet.evicted === 0 && quiet.total === 60 && quiet.over === false,
      `trim under budget is a no-op: ${JSON.stringify(pickTrim(quiet))}`
    );
    check(pageErrors.length === 0, `no page errors (${pageErrors.join(" | ") || "none"})`);
  } finally {
    await context.close();
  }
}

const SCENARIO_FUNCTIONS = {
  small_budget: scenarioSmallBudget,
  three_puts_oldest_evicted: scenarioThreePuts,
  get_refreshes_lru: scenarioGetRefreshesLru,
  single_oversized_retained: scenarioSingleOversized,
  delete_failure: scenarioDeleteFailure,
  no_over_eviction: scenarioNoOverEviction,
};

async function runEngine(engineName, launcher, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 60 - engineName.length))}`);
  const browser = await launcher.launch();
  const results = {};
  try {
    const capability = await opfsCapability(browser, origin);
    if (!capability.ok) {
      skipped++;
      console.log(`  SKIP (capability) ${engineName}: ${capability.reason}`);
      for (const name of SCENARIOS) {
        results[name] = { status: "skip", reason: capability.reason };
      }
      return results;
    }
    console.log(`  OPFS capability: ${capability.reason}`);
    for (const name of SCENARIOS) {
      const before = { pass, fail };
      console.log(`  ── scenario ${name}`);
      try {
        await SCENARIO_FUNCTIONS[name](browser, origin);
      } catch (error) {
        fail++;
        console.log(`    FAIL unexpected: ${error && error.message ? error.message : error}`);
      }
      const localPass = pass - before.pass;
      const localFail = fail - before.fail;
      const status = localFail === 0 ? "pass" : "fail";
      results[name] = { status, assertions: localPass, failed: localFail };
      console.log(`  SCENARIO ${name}: ${status.toUpperCase()} (${localPass} passed, ${localFail} failed)`);
    }
  } finally {
    try { await browser.close(); } catch (error) { }
  }
  return results;
}

let server = null;

async function main() {
  console.log("=== OPFS trim probe (webui-worker.js) ===");
  console.log(`worker: designer/assets/webui-worker.js (${WORKER_SOURCE.length} B)`);
  server = serve();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  console.log(`server: ${origin} (ephemeral port, stdlib http)`);

  const summary = {};
  try {
    summary.chromium = await runEngine("chromium", chromium, origin);
    summary.webkit = await runEngine("webkit", webkit, origin);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }

  console.log("\n=== summary ===");
  for (const [engine, results] of Object.entries(summary)) {
    for (const [name, result] of Object.entries(results)) {
      const detail = result.status === "skip" ? `SKIP (capability: ${result.reason})` : `${result.status.toUpperCase()} (${result.assertions} passed, ${result.failed} failed)`;
      console.log(`  ${engine}.${name}: ${detail}`);
    }
  }
  console.log(`\n${pass} passed, ${fail} failed, ${skipped} skipped`);
  if (fail === 0) {
    console.log("OPFS TRIM PROBE PASS");
    process.exitCode = 0;
  } else {
    console.log("OPFS TRIM PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();
process.exit(process.exitCode === 0 ? 0 : 1);
