#!/usr/bin/env node
// designer/opfs-trim-probe.mjs — the WA-19 / WA-HR2-fix OPFS + IDB bounds gate,
// extended for the WA-23 fallback-probe suite.
//
// drives the real OPFS store in `designer/assets/webui-worker.js` through the
// same Dedicated-Worker path the engine uses (`new Worker('/ui/webui-worker.js')`)
// and the real `navigator.storage.getDirectory()` of a persistent browser
// context (webkit's OPFS only exists in a persistent profile here, so both
// engines are driven through `launchPersistentContext`), plus the link shim's
// IndexedDB byte log. Scenarios:
//
//  1. small_budget — a small budget is honoured;
//  2. three_puts_oldest_evicted — eviction is oldest-first and LRU-correct;
//  3. get_refreshes_lru — get/put refresh the recency clock;
//  4. single_oversized_retained — the writer's entry is kept, over=true;
//  5. delete_failure — a failed removeEntry keeps used, tries the next;
//  6. no_over_eviction — trim stops at used <= BUDGET;
//  7. keepid_skipped_once — keepId is skipped once and the queue continues,
//     reporting over=true when only the kept entry remains;
//  8. rebuild_last_modified — a fresh worker rebuilds `at` from
//     file.lastModified, trims oldest-first by that stamp, seeds its touch
//     clock past the newest file;
//  9. orphan_tmp_cleanup — `*.bin.tmp` orphans are removed on rebuild, other
//     files are ignored and kept;
// 10. put_temp_rename_rebuild — put writes a temp file and renames it (or
//     rewrites the target), leaves no temp behind, and a new worker's index
//     rebuild sees the entry;
// 11. rejected_access_handle — a rejected createSyncAccessHandle answers
//     `{t:'error'}` and the prior blob stays intact (no data loss);
// 12. idb_log_cap_rows — the in-memory queue cap (512 rows) and the stored-row
//     prune both drop the oldest rows;
// 13. idb_log_cap_bytes — the 4 MiB stored-byte cap prunes oldest-first and the
//     pending queue cap does too;
// 14. drain_delete_after_write — the link's drain writes each row to the
//     socket and deletes it only after a successful write (a throwing send
//     leaves that row queued; a later drain delivers and deletes it).
//
// every page asserts zero console errors and zero page errors; there is no DOM
// layout under test (375/1280 are not applicable to the worker/IDB surfaces).
//
// Usage: node designer/opfs-trim-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const WORKER_PATH = join(ROOT, "designer", "assets", "webui-worker.js");
const WORKER_SOURCE = readFileSync(WORKER_PATH, "utf8");
const LINK_PATH = join(ROOT, "designer", "assets", "webui-abi-link.js");
const LINK_SOURCE = readFileSync(LINK_PATH, "utf8");
const ANSWER_MS = 20000;
const LOG_MAX_ROWS = 512;
const LOG_MAX_BYTES = 4194304;
const ORIGIN_LINK_URL = "/ui/webui-abi-link.js";
const LOG_DB = "webui-link";
const LOG_STORE = "log";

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

// a spec-compat move wrapper for the worker's `file.move(target)` call: WebKit
// 26.5 exposes FileSystemFileHandle.move but only accepts the two-argument
// form `move(destinationDirectory, newName)`, so the one-argument rename the
// worker issues throws TypeError('Not enough arguments') there. the trim /
// rebuild scenarios run this wrapper so the worker's store semantics are under
// test on both engines; `shipped_worker_put` drives the unpatched worker and
// fails where the one-argument call is unsupported.
const COMPAT_PRELUDE =
  "(function () {\n" +
  "  var proto = self.FileSystemFileHandle && self.FileSystemFileHandle.prototype;\n" +
  "  if (!proto || typeof proto.move !== 'function') { return; }\n" +
  "  var original = proto.move;\n" +
  "  proto.move = function (name, options) {\n" +
  "    if (arguments.length >= 2) { return original.apply(this, arguments); }\n" +
  "    var self = this;\n" +
  "    return Promise.resolve().then(function () {\n" +
  "      return original.call(self, name, options);\n" +
  "    }).catch(function (error) {\n" +
  "      if (error && error.name === 'TypeError') {\n" +
  "        return navigator.storage.getDirectory().then(function (root) {\n" +
  "          return original.call(self, root, String(name));\n" +
  "        });\n" +
  "      }\n" +
  "      throw error;\n" +
  "    });\n" +
  "  };\n" +
  "})();\n";

// records every put's temp→target rename through the real move() door.
const MOVE_PRELUDE =
  "(function () {\n" +
  "  var proto = self.FileSystemFileHandle && self.FileSystemFileHandle.prototype;\n" +
  "  if (!proto || typeof proto.move !== 'function') { return; }\n" +
  "  var original = proto.move;\n" +
  "  proto.move = function (target) {\n" +
  "    try { self.postMessage({ t: 'probe-move', from: String(this.name || ''), to: String((target && target.name) || target) }); } catch (e) { }\n" +
  "    return original.apply(this, arguments);\n" +
  "  };\n" +
  "})();\n";

// rejects createSyncAccessHandle for the temp name a put('bad') creates.
const FAIL_HANDLE_PRELUDE =
  "(function () {\n" +
  "  var proto = self.FileSystemFileHandle && self.FileSystemFileHandle.prototype;\n" +
  "  if (!proto || typeof proto.createSyncAccessHandle !== 'function') { return; }\n" +
  "  var original = proto.createSyncAccessHandle;\n" +
  "  proto.createSyncAccessHandle = function () {\n" +
  "    if (String(this.name || '') === 'bad.bin.tmp') {\n" +
  "      return Promise.reject(new DOMException('simulated access-handle failure', 'NotAllowedError'));\n" +
  "    }\n" +
  "    return original.call(this);\n" +
  "  };\n" +
  "})();\n";

// a controllable fake socket for the link's drain path: send #N throws when
// __fakeFailAt === N, so a write failure can be injected exactly.
const FAKE_WS =
  "window.__fakeSent = []; window.__fakeFailAt = 0; window.__fakeSendCount = 0;\n" +
  "(function () {\n" +
  "  function FakeWebSocket(url) {\n" +
  "    this.url = url; this.readyState = 1; this.binaryType = '';\n" +
  "    this.onopen = null; this.onmessage = null; this.onclose = null; this.onerror = null;\n" +
  "    var self = this;\n" +
  "    setTimeout(function () { if (typeof self.onopen === 'function') { self.onopen(); } }, 0);\n" +
  "  }\n" +
  "  FakeWebSocket.CONNECTING = 0; FakeWebSocket.OPEN = 1; FakeWebSocket.CLOSING = 2; FakeWebSocket.CLOSED = 3;\n" +
  "  FakeWebSocket.prototype.send = function (data) {\n" +
  "    window.__fakeSendCount += 1;\n" +
  "    if (window.__fakeFailAt && window.__fakeSendCount === window.__fakeFailAt) {\n" +
  "      throw new Error('simulated send failure');\n" +
  "    }\n" +
  "    var view = data instanceof Uint8Array ? data : new Uint8Array(data);\n" +
  "    window.__fakeSent.push({ bytes: view.length, lane: view[1], kind: view[2] });\n" +
  "  };\n" +
  "  FakeWebSocket.prototype.close = function () { this.readyState = 3; };\n" +
  "  window.WebSocket = FakeWebSocket;\n" +
  "})();\n";

const SCENARIOS = [
  "small_budget",
  "three_puts_oldest_evicted",
  "get_refreshes_lru",
  "single_oversized_retained",
  "delete_failure",
  "no_over_eviction",
  "keepid_skipped_once",
  "rebuild_last_modified",
  "orphan_tmp_cleanup",
  "put_temp_rename_rebuild",
  "shipped_worker_put",
  "rejected_access_handle",
  "idb_log_cap_rows",
  "idb_log_cap_bytes",
  "drain_delete_after_write",
];

let pass = 0;
let fail = 0;
let skipped = 0;
let consoleErrorCount = 0;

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
var collected = [];
var nextId = 1;
var workerErrors = [];
function opfsNames() {
  return navigator.storage.getDirectory().then(function (root) {
    var out = [];
    var iterator = root.values();
    function step() {
      return iterator.next().then(function (result) {
        if (result.done) { return out.sort(); }
        out.push(result.value.name);
        return step();
      });
    }
    return step();
  });
}
window.probe = {
  boot: function (url) {
    worker = new Worker(url);
    worker.onerror = function (event) {
      workerErrors.push(String((event && event.message) || 'worker error'));
    };
    worker.onmessage = function (event) {
      var reply = event.data || {};
      collected.push(reply);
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
  messages: function () { return collected.slice(); },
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
  clear: function () { return window.probe.send({ t: 'clear' }); },
  opfsNames: opfsNames,
  opfsFiles: function () {
    return navigator.storage.getDirectory().then(function (root) {
      var out = [];
      var iterator = root.values();
      function step() {
        return iterator.next().then(function (result) {
          if (result.done) { return out; }
          var handle = result.value;
          var name = handle && handle.name ? String(handle.name) : '';
          if (name.slice(-4) !== '.bin') { out.push({ name: name, kind: 'other' }); return step(); }
          return handle.getFile().then(function (file) {
            out.push({ name: name, kind: 'bin', size: file.size, lastModified: file.lastModified });
            return step();
          }, function (e) {
            out.push({ name: name, kind: 'bin', size: -1, lastModified: 0, error: String(e && e.name) });
            return step();
          });
        });
      }
      return step();
    });
  },
  writeOpfs: function (name, size, fill) {
    return navigator.storage.getDirectory().then(function (root) {
      return root.getFileHandle(name, { create: true }).then(function (handle) {
        return handle.createWritable().then(function (writer) {
          var buffer = new Uint8Array(size);
          buffer.fill(typeof fill === 'number' ? fill : 65);
          return writer.write(buffer).then(function () { return writer.close(); }).then(function () {
            return handle.getFile();
          }).then(function (file) { return { name: name, size: file.size, lastModified: file.lastModified }; });
        });
      });
    });
  },
  readOpfs: function (name) {
    return navigator.storage.getDirectory().then(function (root) {
      return root.getFileHandle(name).then(function (handle) { return handle.getFile(); }).then(function (file) {
        return file.arrayBuffer().then(function (buffer) {
          var view = new Uint8Array(buffer);
          return { name: name, size: view.length, first: view.length ? view[0] : -1, last: view.length ? view[view.length - 1] : -1 };
        });
      });
    });
  },
  removeOpfs: function (name) {
    return navigator.storage.getDirectory().then(function (root) {
      return root.removeEntry(name).catch(function () { return null; });
    });
  },
  clearOpfs: function () {
    return navigator.storage.getDirectory().then(function (root) {
      return opfsNames().then(function (names) {
        return Promise.all(names.map(function (name) {
          return root.removeEntry(name).catch(function () { });
        })).then(function () { return true; });
      });
    });
  },
  deleteIdb: function (name) {
    return new Promise(function (resolve) {
      try {
        var request = indexedDB.deleteDatabase(name);
        request.onsuccess = function () { resolve(true); };
        request.onerror = function () { resolve(false); };
        request.onblocked = function () { resolve(false); };
      } catch (e) { resolve(false); }
    });
  },
  reset: function () {
    return window.probe.clearOpfs().then(function () { return window.probe.deleteIdb('webui-link'); });
  },
  idbRows: function () {
    return new Promise(function (resolve) {
      var request = indexedDB.open('webui-link', 1);
      request.onupgradeneeded = function () {
        var db = request.result;
        if (db && !db.objectStoreNames.contains('log')) { db.createObjectStore('log', { autoIncrement: true }); }
      };
      request.onsuccess = function () { resolve(request.result); };
      request.onerror = function () { resolve(null); };
    }).then(function (db) {
      if (!db) { return []; }
      return new Promise(function (resolve) {
        var rows = [];
        try {
          var transaction = db.transaction('log', 'readonly');
          var cursor = transaction.objectStore('log').openCursor();
          cursor.onsuccess = function () {
            var row = cursor.result;
            if (!row) { resolve(rows); return; }
            var record = row.value || {};
            var bytes = record.bytes ? record.bytes : [];
            var marker = bytes.length >= 2 ? (bytes[0] + (bytes[1] << 8)) : -1;
            rows.push({ key: row.primaryKey, bytes: bytes.length, marker: marker });
            row.continue();
          };
          cursor.onerror = function () { resolve(rows); };
        } catch (e) { resolve(rows); }
      });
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
    if (url === "/ui/webui-worker.js") { send(200, "text/javascript; charset=utf-8", WORKER_SOURCE); return; }
    if (url === "/compat/webui-worker.js") { send(200, "text/javascript; charset=utf-8", COMPAT_PRELUDE + WORKER_SOURCE); return; }
    if (url === ORIGIN_LINK_URL) { send(200, "text/javascript; charset=utf-8", LINK_SOURCE); return; }
    if (url === "/fail/webui-worker.js") { send(200, "text/javascript; charset=utf-8", FAIL_PRELUDE + COMPAT_PRELUDE + WORKER_SOURCE); return; }
    if (url === "/rename/webui-worker.js") { send(200, "text/javascript; charset=utf-8", COMPAT_PRELUDE + MOVE_PRELUDE + WORKER_SOURCE); return; }
    if (url === "/failhandle/webui-worker.js") { send(200, "text/javascript; charset=utf-8", FAIL_HANDLE_PRELUDE + COMPAT_PRELUDE + WORKER_SOURCE); return; }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

async function opfsCapability(context, origin) {
  const page = await context.newPage();
  try {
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
        "      out.reason = 'navigator.storage.getDirectory + createSyncAccessHandle (persistent context)';" +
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
    await page.close();
  }
}

async function openScenario(context, origin, workerURL, opts = {}) {
  const page = await context.newPage();
  page.setDefaultTimeout(30000);
  const pageErrors = [];
  const consoleErrors = [];
  page.on("pageerror", (error) => pageErrors.push(error.message));
  page.on("console", (message) => { if (message.type() === "error") { consoleErrors.push(message.text()); } });
  page.on("crash", () => pageErrors.push("page crashed"));
  await page.goto(origin + "/", { waitUntil: "load" });
  if (opts.reset !== false) {
    await withTimeout(page.evaluate(() => window.probe.reset()), "reset storage");
  }
  if (workerURL) {
    await withTimeout(page.evaluate((url) => window.probe.boot(url), workerURL), "worker boot");
  }
  return { page, pageErrors, consoleErrors };
}

function assertClean(pageErrors, consoleErrors, label) {
  check(pageErrors.length === 0, `${label}: no page errors (${pageErrors.join(" | ") || "none"})`);
  check(consoleErrors.length === 0, `${label}: no console errors (${consoleErrors.slice(0, 3).join(" | ") || "none"})`);
  consoleErrorCount += consoleErrors.length;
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
async function opfsFiles(page) {
  return await withTimeout(page.evaluate(() => window.probe.opfsFiles()), "opfsFiles");
}
async function opfsNames(page) {
  return await withTimeout(page.evaluate(() => window.probe.opfsNames()), "opfsNames");
}
async function waitFor(predicate, label, ms = 8000) {
  const started = Date.now();
  for (;;) {
    const value = await predicate();
    if (value) { return true; }
    if (Date.now() - started > ms) { throw new Error(`${label}: timed out after ${ms} ms`); }
    await new Promise((resolve) => setTimeout(resolve, 80));
  }
}

// MARK: - existing worker scenarios

async function scenarioSmallBudget(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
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
    assertClean(pageErrors, consoleErrors, "small_budget");
  } finally {
    await page.close();
  }
}

async function scenarioThreePuts(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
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
    assertClean(pageErrors, consoleErrors, "three_puts_oldest_evicted");
  } finally {
    await page.close();
  }
}

async function scenarioGetRefreshesLru(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
  try {
    await trim(page, 60);
    await putSize(page, "lru-a", 30);
    await putSize(page, "lru-b", 30);
    const got = await getEntry(page, "lru-a");
    check(got.t === "get" && got.size === 30 && got.error === null, `get lru-a returns ${got.size} B`);
    const before = await stats(page);
    const rowA = rowOf(before, "lru-a");
    const rowB = rowOf(before, "lru-b");
    check(rowA !== null && rowB !== null && rowA.at > rowB.at, `get refreshed lru-a's at (a=${rowA && rowA.at} b=${rowB && rowB.at})`);
    const p3 = await putSize(page, "lru-c", 30);
    const after = await stats(page);
    check(
      p3.total === 60 && after.entries === 2 && idsOf(after).join(",") === "lru-a,lru-c" && after.total === 60,
      `put lru-c evicted the least-recently-used lru-b, kept refreshed lru-a: ids=${idsOf(after).join(",")} total=${after.total}`
    );
    check(rowOf(after, "lru-b") === null && rowOf(after, "lru-a") !== null, "lru-b is gone, lru-a is retained");

    await clear(page);
    await trim(page, 60);
    await putSize(page, "pr-a", 30);
    await putSize(page, "pr-b", 30);
    const rewrite = await putSize(page, "pr-a", 30);
    const mid = await stats(page);
    check(rewrite.total === 60 && mid.entries === 2 && mid.total === 60, `rewriting pr-a keeps total 60 (no double count): total=${mid.total} entries=${mid.entries}`);
    const midA = rowOf(mid, "pr-a");
    const midB = rowOf(mid, "pr-b");
    check(midA !== null && midB !== null && midA.at > midB.at, `put refreshed pr-a's at (a=${midA && midA.at} b=${midB && midB.at})`);
    const p = await putSize(page, "pr-c", 30);
    const final = await stats(page);
    check(
      p.total === 60 && final.entries === 2 && idsOf(final).join(",") === "pr-a,pr-c" && final.total === 60,
      `put pr-c evicted pr-b, kept refreshed pr-a: ids=${idsOf(final).join(",")} total=${final.total}`
    );
    assertClean(pageErrors, consoleErrors, "get_refreshes_lru");
  } finally {
    await page.close();
  }
}

async function scenarioSingleOversized(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
  try {
    await trim(page, 50);
    const put = await putSize(page, "big-1", 100);
    check(put.t === "put" && put.written === 100 && put.total === 100, `put retained a 100 B file under budget 50: written=${put.written} total=${put.total}`);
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
    assertClean(pageErrors, consoleErrors, "single_oversized_retained");
  } finally {
    await page.close();
  }
}

async function scenarioDeleteFailure(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/fail/webui-worker.js");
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
    assertClean(pageErrors, consoleErrors, "delete_failure");
  } finally {
    await page.close();
  }
}

async function scenarioNoOverEviction(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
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
    check(rowOf(s, "ov-b") !== null && rowOf(s, "ov-c") !== null && rowOf(s, "ov-a") === null, "no over-eviction: both ov-b and ov-c survive");
    const quiet = await trim(page, null);
    check(
      quiet.t === "trim" && quiet.evicted === 0 && quiet.total === 60 && quiet.over === false,
      `trim under budget is a no-op: ${JSON.stringify(pickTrim(quiet))}`
    );
    assertClean(pageErrors, consoleErrors, "no_over_eviction");
  } finally {
    await page.close();
  }
}

// MARK: - new WA-23 scenarios

async function scenarioKeepIdSkippedOnce(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/compat/webui-worker.js");
  try {
    await trim(page, 40);
    await putSize(page, "ka", 10);
    await putSize(page, "kb", 30);
    const put = await putSize(page, "kc", 50); // used 90 -> trim keepId=kc: evict ka, kb; skip kc
    const s = await stats(page);
    check(
      put.t === "put" && put.written === 50 && put.total === 50,
      `put kc 50 retains the just-written entry over budget 40: total=${put.total}`
    );
    check(
      s.entries === 1 && idsOf(s).join(",") === "kc" && s.total === 50 && s.over === true,
      `keepId kc skipped once while the queue continued (evicted ka and kb): ids=${idsOf(s).join(",")} total=${s.total} over=${s.over}`
    );
    const got = await getEntry(page, "kc");
    check(got.t === "get" && got.size === 50 && got.error === null, `kept kc is readable: size=${got.size}`);
    const names = await opfsNames(page);
    check(names.join(",") === "kc.bin", `OPFS holds only the kept entry: ${names.join(",")}`);
    assertClean(pageErrors, consoleErrors, "keepid_skipped_once");
  } finally {
    await page.close();
  }
}

async function scenarioRebuildLastModified(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, null);
  try {
    // write the three files with a measurable lastModified gap (webkit rounds
    // file.lastModified to whole seconds, so wait past the next second).
    const written = [];
    for (const [name, size] of [["lm-a.bin", 30], ["lm-b.bin", 30], ["lm-c.bin", 30]]) {
      const rec = await page.evaluate(([n, s]) => window.probe.writeOpfs(n, s), [name, size]);
      written.push(rec);
      await page.waitForTimeout(1150);
    }
    const stamps = written.map((rec) => rec.lastModified);
    check(stamps[0] > 0 && stamps[1] > stamps[0] && stamps[2] > stamps[1], `three writes have increasing lastModified (${stamps.join(" < ")})`);

    await withTimeout(page.evaluate((url) => window.probe.boot(url), origin + "/compat/webui-worker.js"), "worker boot");
    const s = await stats(page);
    check(s.entries === 3 && s.total === 90, `a fresh worker rebuilds all three files: entries=${s.entries} total=${s.total}`);
    const okA = rowOf(s, "lm-a") && rowOf(s, "lm-a").at === stamps[0];
    const okB = rowOf(s, "lm-b") && rowOf(s, "lm-b").at === stamps[1];
    const okC = rowOf(s, "lm-c") && rowOf(s, "lm-c").at === stamps[2];
    check(okA && okB && okC, `rebuild stamps at === file.lastModified (${JSON.stringify(s.ids)})`);
    check(
      rowOf(s, "lm-a").at < rowOf(s, "lm-b").at && rowOf(s, "lm-b").at < rowOf(s, "lm-c").at,
      "rebuilt at values preserve the lastModified oldest→newest order"
    );

    // put lm-d under the default budget: its at is the touch clock, seeded past
    // the newest rebuilt stamp.
    await putSize(page, "lm-d", 10);
    const withD = await stats(page);
    const rowC = rowOf(withD, "lm-c");
    const rowD = rowOf(withD, "lm-d");
    check(rowC && rowD && rowD.at > rowC.at, `the touch clock is seeded past the newest rebuilt stamp (c=${rowC && rowC.at}, d=${rowD && rowD.at})`);

    const shrunk = await trim(page, 30);
    const after = await stats(page);
    check(
      shrunk.t === "trim" && shrunk.evicted === 3 && shrunk.total === 10 && shrunk.over === false,
      `trim evicts the three lastModified-oldest files and keeps the newest: ${JSON.stringify(pickTrim(shrunk))}`
    );
    check(idsOf(after).join(",") === "lm-d" && after.total === 10, `the newest (lm-d) survives: ids=${idsOf(after).join(",")} total=${after.total}`);
    assertClean(pageErrors, consoleErrors, "rebuild_last_modified");
  } finally {
    await page.close();
  }
}

async function scenarioOrphanTmpCleanup(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, null);
  try {
    await page.evaluate(() => window.probe.writeOpfs("orphan.bin.tmp", 40));
    await page.evaluate(() => window.probe.writeOpfs("keep.bin", 10));
    await page.evaluate(() => window.probe.writeOpfs("note.txt", 5));
    const before = await opfsNames(page);
    check(before.includes("orphan.bin.tmp"), `seed: orphan.bin.tmp exists before rebuild (${before.join(",")})`);

    await withTimeout(page.evaluate((url) => window.probe.boot(url), origin + "/compat/webui-worker.js"), "worker boot");
    const s = await stats(page);
    const names = await opfsNames(page);
    check(s.entries === 1 && idsOf(s).join(",") === "keep" && s.total === 10, `rebuild ignores non-.bin files and counts only keep.bin: ids=${idsOf(s).join(",")} total=${s.total}`);
    check(!names.includes("orphan.bin.tmp"), `orphan *.bin.tmp removed on rebuild: ${names.join(",")}`);
    check(names.includes("keep.bin") && names.includes("note.txt"), `other files are left alone: ${names.join(",")}`);
    assertClean(pageErrors, consoleErrors, "orphan_tmp_cleanup");
  } finally {
    await page.close();
  }
}

async function scenarioPutTempRenameRebuild(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/rename/webui-worker.js");
  let second = null;
  try {
    const hasMove = await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      const handle = await root.getFileHandle("move-capability-probe.bin", { create: true });
      const flag = typeof handle.move === "function";
      await root.removeEntry("move-capability-probe.bin").catch(() => { });
      return flag;
    });
    const put = await putSize(page, "pr1", 40);
    check(put.t === "put" && put.written === 40 && put.total === 40, `put pr1 writes 40 B: ${JSON.stringify({ written: put.written, total: put.total })}`);
    const messages = await withTimeout(page.evaluate(() => window.probe.messages()), "messages");
    const moves = messages.filter((m) => m && m.t === "probe-move");
    if (hasMove) {
      const renamed = moves.some((m) => m.from === "pr1.bin.tmp" && m.to === "pr1.bin");
      check(renamed, `put uses temp + rename (move pr1.bin.tmp → pr1.bin): ${JSON.stringify(moves)}`);
    } else {
      check(moves.length === 0, `host lacks FileSystemFileHandle.move; put took the rewrite fallback with no rename (${moves.length} moves)`);
    }
    const names = await opfsNames(page);
    check(names.join(",") === "pr1.bin", `OPFS holds pr1.bin and no pr1.bin.tmp: ${names.join(",")}`);
    const files = await opfsFiles(page);
    const pr1File = files.find((f) => f.name === "pr1.bin");
    check(pr1File && pr1File.size === 40, `pr1.bin is 40 B on disk: ${JSON.stringify(pr1File)}`);

    // a second worker (fresh page in the same persistent context) rebuilds the
    // index from root.values() + file.lastModified.
    second = await openScenario(context, origin, null, { reset: false });
    // do not reset storage: this scenario wants the persisted pr1.bin.
    await withTimeout(second.page.evaluate((url) => window.probe.boot(url), origin + "/compat/webui-worker.js"), "second worker boot");
    const rebuilt = await stats(second.page);
    const files2 = await opfsFiles(second.page);
    const pr1Second = files2.find((f) => f.name === "pr1.bin");
    const row = rowOf(rebuilt, "pr1");
    check(row !== null && row.size === 40 && rebuilt.entries === 1 && rebuilt.total === 40, `a new worker's index rebuild sees pr1 at 40 B: entries=${rebuilt.entries} total=${rebuilt.total}`);
    check(row !== null && pr1Second && row.at === pr1Second.lastModified, `rebuilt at equals pr1.bin's lastModified (${row && row.at} == ${pr1Second && pr1Second.lastModified})`);
    assertClean(pageErrors, consoleErrors, "put_temp_rename_rebuild");
    assertClean(second.pageErrors, second.consoleErrors, "put_temp_rename_rebuild (rebuild page)");
  } finally {
    if (second) { await second.page.close(); }
    await page.close();
  }
}

async function scenarioRejectedAccessHandle(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, null);
  try {
    const seeded = await page.evaluate(() => window.probe.writeOpfs("bad.bin", 30, 66)); // 30 B of 'B'
    check(seeded.size === 30, `seed: bad.bin exists at 30 B (fill 66)`);
    await withTimeout(page.evaluate((url) => window.probe.boot(url), origin + "/failhandle/webui-worker.js"), "worker boot");
    const before = await stats(page);
    check(before.entries === 1 && idsOf(before).join(",") === "bad" && before.total === 30, `rebuild sees the prior blob: ids=${idsOf(before).join(",")} total=${before.total}`);

    const rejected = await putSize(page, "bad", 60);
    check(
      rejected.t === "error" && typeof rejected.error === "string" && rejected.error.length > 0,
      `a rejected createSyncAccessHandle answers {t:'error'}: ${JSON.stringify(rejected)}`
    );
    const after = await stats(page);
    check(after.entries === 1 && idsOf(after).join(",") === "bad" && after.total === 30 && after.over === false, `index is unchanged after the failure: entries=${after.entries} total=${after.total}`);
    const got = await getEntry(page, "bad");
    check(got.t === "get" && got.size === 30 && got.error === null, `the prior blob is still readable through the worker: size=${got.size}`);
    const raw = await page.evaluate(() => window.probe.readOpfs("bad.bin"));
    check(raw.size === 30 && raw.first === 66 && raw.last === 66, `the prior blob's bytes are intact on disk: ${JSON.stringify(raw)}`);
    const names = await opfsNames(page);
    check(names.join(",") === "bad.bin", `no bad.bin.tmp left behind after the rejected put: ${names.join(",")}`);
    assertClean(pageErrors, consoleErrors, "rejected_access_handle");
  } finally {
    await page.close();
  }
}

// MARK: - link shim (IndexedDB byte log)

async function openLinkPage(context, origin, withFakeSocket) {
  const page = await context.newPage();
  page.setDefaultTimeout(30000);
  const pageErrors = [];
  const consoleErrors = [];
  page.on("pageerror", (error) => pageErrors.push(error.message));
  page.on("console", (message) => { if (message.type() === "error") { consoleErrors.push(message.text()); } });
  await page.goto(origin + "/", { waitUntil: "load" });
  await withTimeout(page.evaluate(() => window.probe.reset()), "reset storage");
  if (withFakeSocket) { await page.addScriptTag({ content: FAKE_WS }); }
  await page.addScriptTag({ url: origin + ORIGIN_LINK_URL });
  const loaded = await page.evaluate(() => !!(window.WebUIABILink && typeof window.WebUIABILink.logAppend === "function"));
  if (!loaded) { throw new Error("WebUIABILink did not load"); }
  return { page, pageErrors, consoleErrors };
}

async function appendLogRows(page, count, size, start = 0) {
  return await page.evaluate(([count, size, start]) => {
    var made = [];
    for (var i = 0; i < count; i++) {
      var bytes = new Uint8Array(size);
      bytes.fill(65 + (i % 26));
      var marker = start + i;
      bytes[0] = marker & 255;
      bytes[1] = (marker >> 8) & 255;
      made.push(bytes);
    }
    var accepted = 0;
    for (var j = 0; j < count; j++) {
      accepted += window.WebUIABILink.logAppend(j + 1, 1, made[j], null) ? 1 : 0;
    }
    return accepted;
  }, [count, size, start]);
}

async function logCount(page) {
  return await withTimeout(page.evaluate(() => window.WebUIABILink.logCount()), "logCount");
}

async function idbRows(page) {
  return await withTimeout(page.evaluate(() => window.probe.idbRows()), "idbRows");
}

async function scenarioIdbLogCapRows(context, origin) {
  const { page, pageErrors, consoleErrors } = await openLinkPage(context, origin, false);
  try {
    const acceptedQueue = await appendLogRows(page, 520, 8, 0);
    check(acceptedQueue === 520, `logAppend accepted 520 rows into the pending queue: ${acceptedQueue}`);
    await waitFor(async () => (await logCount(page)) === LOG_MAX_ROWS, "queue cap flush", 8000);
    let rows = await idbRows(page);
    check(rows.length === LOG_MAX_ROWS, `the 512-row queue cap drops the oldest pending rows: count=${rows.length}`);
    check(rows.length ? rows[0].marker === 8 && rows[rows.length - 1].marker === 519 : false, `the dropped rows are the first 8 (markers 8..519, got ${rows.length ? rows[0].marker : "none"}..${rows.length ? rows[rows.length - 1].marker : "none"})`);

    await page.evaluate(() => window.WebUIABILink.logClear());
    await waitFor(async () => (await logCount(page)) === 0, "logClear", 5000);
    await appendLogRows(page, 300, 8, 0);
    await waitFor(async () => (await logCount(page)) === 300, "first 300 flush", 8000);
    await appendLogRows(page, 300, 8, 300);
    await waitFor(async () => (await logCount(page)) === LOG_MAX_ROWS, "pruned count", 8000);
    rows = await idbRows(page);
    check(rows.length === LOG_MAX_ROWS, `the stored-row prune trims 600 rows to 512: count=${rows.length}`);
    check(rows.length ? rows[0].marker === 88 : false, `pruneLog deletes the 88 oldest stored rows (first marker ${rows.length ? rows[0].marker : "none"} == 88)`);
    check(rows.length ? rows[rows.length - 1].marker === 599 : false, `the newest row (marker 599) survives (last marker ${rows.length ? rows[rows.length - 1].marker : "none"})`);
    assertClean(pageErrors, consoleErrors, "idb_log_cap_rows");
  } finally {
    await page.close();
  }
}

async function scenarioIdbLogCapBytes(context, origin) {
  const { page, pageErrors, consoleErrors } = await openLinkPage(context, origin, false);
  try {
    await page.evaluate(() => window.WebUIABILink.logClear());
    await appendLogRows(page, 3, 800000, 0);
    await waitFor(async () => (await logCount(page)) === 3, "first 3 big rows", 12000);
    await appendLogRows(page, 3, 800000, 3);
    await waitFor(async () => {
      const n = await logCount(page);
      return n === 5;
    }, "byte prune", 12000);
    let rows = await idbRows(page);
    const total = rows.reduce((sum, row) => sum + row.bytes, 0);
    check(rows.length === 5, `the 4 MiB stored-byte cap prunes 6×800k rows to 5: count=${rows.length} total=${total}`);
    check(total <= LOG_MAX_BYTES && total > 0, `stored bytes stay within the 4 MiB cap: total=${total} <= ${LOG_MAX_BYTES}`);
    check(rows.length ? rows[0].marker === 1 && rows[rows.length - 1].marker === 5 : false, `the oldest row (marker 0) was pruned first: survivors ${rows.length ? rows[0].marker : "none"}..${rows.length ? rows[rows.length - 1].marker : "none"}`);

    // the pending queue cap: 6 × 900k = 5.4 MB in one tick drops the oldest
    // pending rows to <= 4 MiB (4 rows = 3.6 MB) before the flush; the store's
    // prune then evicts the older rows so only the 4 newest survive.
    await appendLogRows(page, 6, 900000, 6);
    await waitFor(async () => (await logCount(page)) === 4, "queue byte cap", 15000);
    rows = await idbRows(page);
    const total2 = rows.reduce((sum, row) => sum + row.bytes, 0);
    check(rows.length === 4, `the 4 MiB pending-queue cap + stored prune leave 4×900k rows: count=${rows.length}`);
    check(total2 === 3600000 && total2 <= LOG_MAX_BYTES, `the surviving bytes are exactly 3,600,000 <= 4,194,304: ${total2}`);
    check(rows.length ? rows[0].marker === 8 && rows[rows.length - 1].marker === 11 : false, `the batch's first two markers (6,7) were capped and the older rows pruned: survivors ${rows.length ? rows[0].marker : "none"}..${rows.length ? rows[rows.length - 1].marker : "none"}`);
    assertClean(pageErrors, consoleErrors, "idb_log_cap_bytes");
  } finally {
    await page.close();
  }
}

async function scenarioDrainDeleteAfterWrite(context, origin) {
  const { page, pageErrors, consoleErrors } = await openLinkPage(context, origin, true);
  try {
    await page.evaluate(() => window.WebUIABILink.logClear());
    await appendLogRows(page, 3, 8);
    await waitFor(async () => (await logCount(page)) === 3, "seed 3 rows", 8000);

    // send #1 is the hello frame; send #2 is row 1 (ok); send #3 is row 2 (throws).
    await page.evaluate(() => { window.__fakeSent = []; window.__fakeSendCount = 0; window.__fakeFailAt = 3; });
    await page.evaluate(() => window.WebUIABILink.join("wa23-probe", 1, null));
    await waitFor(async () => (await logCount(page)) === 2, "partial drain (2 rows stay)", 8000);
    const partial = await page.evaluate(() => ({ sent: window.__fakeSent.slice(), count: window.__fakeSendCount }));
    const rowFramesPartial = partial.sent.filter((f) => f.bytes === 16 + 8).length;
    check(rowFramesPartial === 1, `drain wrote row 1 (24 B frame) then stopped on the throwing send: row frames=${rowFramesPartial}`);
    check(partial.sent.length === 2, `hello + one row frame were sent before the failure: sent=${JSON.stringify(partial.sent)}`);
    check((await logCount(page)) === 2, `the failed-write row and the row after it were not deleted: count=${await logCount(page)}`);

    // clear the failure and re-join: the remaining 2 rows drain and delete.
    await page.evaluate(() => window.WebUIABILink.leave());
    await page.evaluate(() => { window.__fakeFailAt = 0; window.__fakeSent = []; window.__fakeSendCount = 0; });
    await page.evaluate(() => window.WebUIABILink.join("wa23-probe", 1, null));
    await waitFor(async () => (await logCount(page)) === 0, "full drain", 8000);
    const final = await page.evaluate(() => ({ sent: window.__fakeSent.slice(), count: window.__fakeSendCount }));
    const rowFramesFinal = final.sent.filter((f) => f.bytes === 16 + 8).length;
    check((await logCount(page)) === 0, `the second drain delivers and deletes the remaining 2 rows: count=${await logCount(page)}`);
    check(rowFramesFinal === 2, `exactly the 2 remaining row frames were written: row frames=${rowFramesFinal}`);
    check(final.sent.filter((f) => f.bytes === 20).length === 1, `one 20 B hello frame preceded the rows: ${JSON.stringify(final.sent)}`);
    await page.evaluate(() => window.WebUIABILink.leave());
    assertClean(pageErrors, consoleErrors, "drain_delete_after_write");
  } finally {
    await page.close();
  }
}

// the unpatched shipped worker: on webkit 26.5 `file.move(target)` (one arg)
// throws TypeError('Not enough arguments'), so put reports written=-1 and
// leaves the `.bin.tmp`. this scenario is the cross-engine finding, not a
// harness gap — chromium passes it.
async function scenarioShippedWorkerPut(context, origin) {
  const { page, pageErrors, consoleErrors } = await openScenario(context, origin, origin + "/ui/webui-worker.js");
  try {
    const hasMove = await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      const handle = await root.getFileHandle("move-capability-probe.bin", { create: true });
      const flag = typeof handle.move === "function";
      await root.removeEntry("move-capability-probe.bin").catch(() => { });
      return flag;
    });
    const put = await putSize(page, "mv1", 32);
    check(
      put.t === "put" && put.written === 32 && put.total === 32,
      `shipped worker put writes 32 B (hasMove=${hasMove}, written=${put.written}, total=${put.total})`
    );
    const names = await opfsNames(page);
    const files = await opfsFiles(page);
    const target = files.find((f) => f.name === "mv1.bin");
    check(names.join(",") === "mv1.bin" && !!target && target.size === 32, `shipped worker leaves mv1.bin (32 B) and no temp: ${names.join(",")}`);
    const got = await getEntry(page, "mv1");
    check(got.t === "get" && got.size === 32 && got.error === null, `shipped worker reads the blob back: size=${got.size} error=${got.error}`);
    assertClean(pageErrors, consoleErrors, "shipped_worker_put");
  } finally {
    await page.close();
  }
}

const SCENARIO_FUNCTIONS = {
  small_budget: scenarioSmallBudget,
  three_puts_oldest_evicted: scenarioThreePuts,
  get_refreshes_lru: scenarioGetRefreshesLru,
  single_oversized_retained: scenarioSingleOversized,
  delete_failure: scenarioDeleteFailure,
  no_over_eviction: scenarioNoOverEviction,
  keepid_skipped_once: scenarioKeepIdSkippedOnce,
  rebuild_last_modified: scenarioRebuildLastModified,
  orphan_tmp_cleanup: scenarioOrphanTmpCleanup,
  put_temp_rename_rebuild: scenarioPutTempRenameRebuild,
  shipped_worker_put: scenarioShippedWorkerPut,
  rejected_access_handle: scenarioRejectedAccessHandle,
  idb_log_cap_rows: scenarioIdbLogCapRows,
  idb_log_cap_bytes: scenarioIdbLogCapBytes,
  drain_delete_after_write: scenarioDrainDeleteAfterWrite,
};

async function runEngine(engineName, launcher, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 60 - engineName.length))}`);
  const profile = mkdtempSync(join(tmpdir(), `wa23-opfs-${engineName}-`));
  let context = null;
  const results = {};
  try {
    // webkit exposes OPFS only in a persistent profile on this host; driving
    // both engines through one persistent context keeps the harness identical.
    context = await launcher.launchPersistentContext(profile, {
      headless: true,
      viewport: { width: 1280, height: 720 },
    });
    const capability = await opfsCapability(context, origin);
    if (!capability.ok) {
      skipped++;
      console.log(`  SKIP (capability) ${engineName}: ${capability.reason}`);
      for (const name of SCENARIOS) { results[name] = { status: "skip", reason: capability.reason }; }
      return results;
    }
    console.log(`  OPFS capability: ${capability.reason}`);
    for (const name of SCENARIOS) {
      const before = { pass, fail };
      console.log(`  ── scenario ${name}`);
      try {
        await SCENARIO_FUNCTIONS[name](context, origin);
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
    try { if (context) { await context.close(); } } catch (error) { }
    try { rmSync(profile, { recursive: true, force: true }); } catch (error) { }
  }
  return results;
}

let server = null;

async function main() {
  console.log("=== OPFS trim probe (webui-worker.js + webui-abi-link.js) ===");
  console.log(`worker: designer/assets/webui-worker.js (${WORKER_SOURCE.length} B)`);
  console.log(`link:   designer/assets/webui-abi-link.js (${LINK_SOURCE.length} B)`);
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
  if (consoleErrorCount !== 0) {
    console.log("OPFS TRIM PROBE FAIL (console errors)");
    process.exitCode = 1;
  } else if (fail === 0) {
    console.log("OPFS TRIM PROBE PASS");
    process.exitCode = 0;
  } else {
    console.log("OPFS TRIM PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();
process.exit(process.exitCode === 0 ? 0 : 1);
