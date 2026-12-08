#!/usr/bin/env node
// designer/generic-link-offline-probe.mjs — the N2b-2 gate.
//
// The claim: `designer/assets/webui-abi-link.js` carries the durable half of the
// link ABI, and the durability is real — an append survives a page reload.
//
//   channel 10 (`logReplay`)  u32 BE request | u32 BE origin | u32 BE length | the record's opaque bytes
//   channel 11 (`blobReply`)  u32 BE request | u8 ok | u32 BE length | the reply's bytes
//
// The log is a coalesced IndexedDB store (`webui-link` v1, store `log`,
// autoIncrement keys, records `{origin, bytes, at}`): `logAppend` only queues and
// arms a 500 ms timer, the timer writes the whole batch in ONE readwrite
// transaction, and `logReplay` walks one cursor in ascending key order. The blob
// relay posts OPFS messages at the unified `webui-worker.js` with no `init`, keyed
// by the caller's `request`.
//
// The return values, since a cursor read cannot be counted synchronously:
// `logAppend` answers 1 when the record is queued (0 with no IndexedDB);
// `logReplay` answers 1 while its read is in flight (0 with no IndexedDB) and
// reports the record count through the sink, not through its answer — the request
// is echoed in every channel-10 payload so a reader can correlate the stream;
// `logCount()` answers a Promise of the stored count; `logClear()` a Promise of 1
// or 0; `blobPut`/`blobGet`/`blobTrim` answer 1 when posted and 0 when no worker
// could be spawned, with the outcome on channel 11.
//
// The probe is self-contained: a stdlib `http` server on an ephemeral port serves
// `designer/assets/webui-abi-link.js`, `designer/assets/webui-worker.js` and a
// blank page, so nothing but `playwright` is needed and both engines run against
// the same bytes.
//
// What each browser must show:
//   1. three `logAppend` calls (origins 1/2/3, bytes [1], [2,2], [3,3,3]) answer 1
//      and are still buffered at 200 ms — `logCount()` is 0, which is what proves
//      the coalescing rather than a per-call write. after 800 ms, one flush:
//      `logCount()` is 3.
//   2. a reload, a re-join, and `logReplay(request, sink)` delivers exactly three
//      channel-10 payloads in append order, each decoding to its u32 BE request,
//      origin and length plus its exact bytes. this is the offline-persistence
//      proof: IndexedDB outlived the page.
//   3. `logClear()` answers 1 and `logCount()` is 0.
//   4. blob round-trip: `blobPut(41, "probe-blob", bytes, sink)` answers a
//      channel-11 payload with u32 BE 41 and `ok === 1`; `blobGet(42, ...)` answers
//      channel 11 with request 42, `ok === 1` and byte-identical bytes. a browser
//      whose worker reports `navigator.storage.getDirectory` unavailable prints
//      `SKIP (capability: OPFS)` with the worker's reason — never a silent pass.
//   5. with `indexedDB` removed by an init script, `logAppend` answers 0 and throws
//      nothing (the documented degrade).
//   6. zero page errors, and `GENERIC LINK OFFLINE PROBE PASS`.
//
// Not re-proven here: the "zero-request SW reload" half of the plan's N2b
// sentence. The service worker and its offline shell are
// `phase3-multiplayer-offline-gate.mjs`'s subject and already green; this probe
// proves the log's own durability across a reload.
//
// Usage: node designer/generic-link-offline-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const LINK_PATH = join(ROOT, "designer", "assets", "webui-abi-link.js");
const WORKER_PATH = join(ROOT, "designer", "assets", "webui-worker.js");
const ROOM = "probe";
const COALESCE_MS = 500;
const BUFFER_CHECK_MS = 200;
const FLUSH_WAIT_MS = 800;
const REPLAY_WAIT_MS = 1500;
const BLOB_WAIT_MS = 20000;
const MEMBERS = [
  "join", "send", "logAppend", "logReplay", "logCount", "logClear",
  "blobPut", "blobGet", "blobTrim", "leave", "role", "stats",
];
const RECORDS = [
  { request: 1, origin: 1, bytes: [1] },
  { request: 2, origin: 2, bytes: [2, 2] },
  { request: 3, origin: 3, bytes: [3, 3, 3] },
];
const BLOB_BYTES = [9, 8, 7, 6, 5, 4, 0, 255, 32, 1];

let pass = 0;
let fail = 0;
let skipped = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const skip = (name, detail) => {
  skipped++;
  console.log(`  SKIP (capability: ${name})${detail ? " — " + detail : ""}`);
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function sameBytes(left, right) {
  if (!Array.isArray(left) || !Array.isArray(right) || left.length !== right.length) { return false; }
  return left.every((value, index) => value === right[index]);
}

function u32be(bytes, offset = 0) {
  if (!Array.isArray(bytes) || bytes.length < offset + 4) { return null; }
  return (((bytes[offset] << 24) | (bytes[offset + 1] << 16)
    | (bytes[offset + 2] << 8) | bytes[offset + 3]) >>> 0);
}

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>generic link offline probe</title></head>
<body>
<p id="state">ready</p>
<script src="/ui/webui-abi-link.js"></script>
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
    if (url === "/ui/webui-abi-link.js") {
      send(200, "text/javascript; charset=utf-8", readFileSync(LINK_PATH));
      return;
    }
    if (url === "/ui/webui-worker.js") {
      send(200, "text/javascript; charset=utf-8", readFileSync(WORKER_PATH));
      return;
    }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

// an own-property getter shadows the interface attribute, and the prototype patch
// covers a browser that installs `indexedDB` there instead. every step is guarded
// because a browser that exposes it as non-configurable must degrade to a FAIL
// with `hasIdb` printed, not a probe crash.
const NO_INDEXEDDB = `(() => {
  const hide = function () { return undefined; };
  try { delete window.indexedDB; } catch (error) { }
  try { delete Window.prototype.indexedDB; } catch (error) { }
  try { Object.defineProperty(window, "indexedDB", { get: hide, configurable: true }); } catch (error) { }
  try { Object.defineProperty(Window.prototype, "indexedDB", { get: hide, configurable: true }); } catch (error) { }
})();`;

// the OPFS capability answer comes from inside a worker, because that is where the
// store actually lives — the main thread's `navigator.storage` says nothing about
// whether a worker can mint a sync access handle. the probe worker is a blob URL so
// it can report `getDirectory()`'s own outcome instead of an error name inferred
// from the unified worker; it is terminated immediately, and the shim's worker is
// the only long-lived one.
const OPFS_CAPABILITY_SOURCE = `self.onmessage = async function () {
  const report = { getDirectory: "absent", locks: typeof navigator.locks, call: "not attempted", access: "not attempted" };
  if (!(typeof navigator.storage === "object" && navigator.storage)) { self.postMessage(report); return; }
  report.getDirectory = typeof navigator.storage.getDirectory;
  if (report.getDirectory !== "function") { self.postMessage(report); return; }
  try {
    const root = await navigator.storage.getDirectory();
    report.call = "ok";
    try {
      const file = await root.getFileHandle("__webui_link_capability__", { create: true });
      try {
        const access = await file.createSyncAccessHandle();
        report.access = "ok";
        access.close();
      } catch (error) { report.access = String(error && error.name ? error.name + ": " + error.message : error); }
      try { await root.removeEntry("__webui_link_capability__"); } catch (error) { }
    } catch (error) { report.access = String(error && error.name ? error.name + ": " + error.message : error); }
  } catch (error) {
    report.call = String(error && error.name ? error.name + ": " + error.message : error);
  }
  self.postMessage(report);
};`;

const OPFS_CAPABILITY = async (source) => {
  if (typeof Worker !== "function") { return { worker: false }; }
  let url;
  try {
    url = URL.createObjectURL(new Blob([source], { type: "text/javascript" }));
  } catch (error) {
    return { worker: false, error: String(error && error.message ? error.message : error) };
  }
  const worker = new Worker(url);
  return new Promise((resolve) => {
    const finish = (value) => {
      clearTimeout(timer);
      try { worker.terminate(); } catch (error) { }
      try { URL.revokeObjectURL(url); } catch (error) { }
      resolve(value);
    };
    const timer = setTimeout(() => finish({ worker: true, timeout: true }), 5000);
    worker.onmessage = (event) => finish({ worker: true, ...(event.data || {}) });
    worker.onerror = (event) => finish({ worker: true, error: String((event && event.message) || "worker error") });
    worker.postMessage(null);
  });
};

function opfsReason(capability) {
  if (!capability.worker) return "no Worker constructor in the page";
  if (capability.error) return `the capability worker failed: ${capability.error}`;
  if (capability.timeout) return "the capability worker did not answer in 5000 ms";
  if (capability.getDirectory !== "function") return `navigator.storage.getDirectory is ${capability.getDirectory}`;
  if (capability.call !== "ok") return `navigator.storage.getDirectory() -> ${capability.call}`;
  return `createSyncAccessHandle() -> ${capability.access}`;
}

async function waitForCount(page, expected, ms) {
  const deadline = Date.now() + ms;
  let count = -1;
  while (Date.now() < deadline) {
    count = await page.evaluate(() => window.WebUIABILink.logCount());
    if (count === expected) { return count; }
    await sleep(50);
  }
  return count;
}

async function runBlob(page) {
  return page.evaluate((payload) => new Promise((resolve) => {
    const api = window.WebUIABILink;
    const frames = [];
    const verdicts = {};
    let done = false;
    let getRequested = false;
    const finish = (timedOut) => {
      if (done) { return; }
      done = true;
      clearTimeout(timer);
      resolve({ verdicts, frames, timedOut: !!timedOut });
    };
    const timer = setTimeout(() => finish(true), 20000);
    const sink = (channel, bytes) => {
      frames.push({ channel, bytes: Array.from(bytes) });
      if (!getRequested) {
        getRequested = true;
        verdicts.get = api.blobGet(42, "probe-blob", sink);
      }
      if (frames.length >= 2) { finish(false); }
    };
    verdicts.put = api.blobPut(41, "probe-blob", new Uint8Array(payload), sink);
  }), BLOB_BYTES);
}

async function runOne(engineName, launcher, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 58 - engineName.length))}`);
  const browser = await launcher.launch();
  const before = { pass, fail, skipped };
  const pageErrors = [];
  try {
    const context = await browser.newContext();
    const page = await context.newPage();
    page.setDefaultTimeout(30000);
    page.on("pageerror", (error) => pageErrors.push(`main: ${error.message}`));
    page.on("crash", () => pageErrors.push("main: page crashed"));
    await page.goto(origin + "/", { waitUntil: "load" });

    const members = await page.evaluate((names) => {
      const api = window.WebUIABILink;
      return {
        shim: !!api,
        missing: api ? names.filter((name) => typeof api[name] !== "function") : names,
      };
    }, MEMBERS);
    if (!members.shim) {
      bad("window.WebUIABILink is absent after loading /ui/webui-abi-link.js");
      return;
    }
    if (members.missing.length === 0) {
      ok(`window.WebUIABILink exposes all ${MEMBERS.length} named members`);
    } else {
      bad(`window.WebUIABILink is missing members: ${members.missing.join(", ")}`);
      return;
    }

    // 1. append + coalescing
    const appended = await page.evaluate((records) => {
      const api = window.WebUIABILink;
      const joined = api.join("probe", 1, () => { });
      const verdicts = records.map((record) => api.logAppend(
        record.request, record.origin, new Uint8Array(record.bytes),
      ));
      return { joined, verdicts };
    }, RECORDS);
    if (appended.joined === 1) ok(`join answered 1 (room "${ROOM}")`);
    else skip("navigator.locks/BroadcastChannel", `join answered ${JSON.stringify(appended.joined)} — the log is transport-independent`);
    if (appended.verdicts.every((verdict) => verdict === 1)) {
      ok(`logAppend answered 1 for all ${RECORDS.length} records`);
    } else {
      bad(`logAppend answered ${JSON.stringify(appended.verdicts)}, expected 1 for each`);
      return;
    }

    await sleep(BUFFER_CHECK_MS);
    const buffered = await page.evaluate(() => window.WebUIABILink.logCount());
    if (buffered === 0) {
      ok(`buffered: logCount() is 0 at ${BUFFER_CHECK_MS} ms — nothing is written before the ${COALESCE_MS} ms coalesce`);
    } else {
      bad(`logCount() is ${buffered} at ${BUFFER_CHECK_MS} ms, expected 0: the append was not buffered`);
    }

    await sleep(FLUSH_WAIT_MS - BUFFER_CHECK_MS);
    const flushed = await waitForCount(page, RECORDS.length, 3000);
    if (flushed === RECORDS.length) {
      ok(`one coalesced flush: logCount() is ${flushed} after ${FLUSH_WAIT_MS} ms (+ settle)`);
    } else {
      bad(`logCount() is ${flushed} after ${FLUSH_WAIT_MS} ms (+ settle), expected ${RECORDS.length}`);
      return;
    }

    // 2. the reload proves durability
    await page.reload({ waitUntil: "load" });
    const replay = await page.evaluate((ms) => new Promise((resolve) => {
      const api = window.WebUIABILink;
      const frames = [];
      api.join("probe", 1, () => { });
      const verdict = api.logReplay(77, (channel, bytes) => {
        frames.push({ channel, bytes: Array.from(bytes) });
      });
      setTimeout(() => resolve({ verdict, frames }), ms);
    }), REPLAY_WAIT_MS);

    if (replay.verdict !== 1) {
      bad(`logReplay answered ${JSON.stringify(replay.verdict)} after the reload, expected 1 (the read is in flight)`);
    } else if (replay.frames.length !== RECORDS.length) {
      bad(`logReplay delivered ${replay.frames.length} payload(s) after the reload, expected ${RECORDS.length}`
        + ` — IndexedDB did not survive the reload`);
    } else if (!replay.frames.every((frame) => frame.channel === 10)) {
      bad(`logReplay delivered channels [${replay.frames.map((frame) => frame.channel).join(",")}], expected 10`);
    } else {
      ok(`reload: logReplay delivered exactly ${RECORDS.length} channel-10 payloads in append order`);
      let mismatch = null;
      RECORDS.forEach((record, index) => {
        const frame = replay.frames[index];
        const request = u32be(frame.bytes, 0);
        const origin = u32be(frame.bytes, 4);
        const length = u32be(frame.bytes, 8);
        const body = frame.bytes.slice(12, 12 + length);
        if (request !== 77) {
          mismatch = mismatch || `payload ${index} echoes request ${request}, expected 77`;
        } else if (origin !== record.origin) {
          mismatch = mismatch || `payload ${index} decodes u32 BE origin ${origin}, expected ${record.origin}`;
        } else if (length !== record.bytes.length || !sameBytes(body, record.bytes)) {
          mismatch = mismatch || `payload ${index} body is ${JSON.stringify(body)}, expected ${JSON.stringify(record.bytes)}`;
        }
      });
      if (mismatch) {
        bad(mismatch);
      } else {
        ok(`each payload is u32 BE request + origin + length + the exact bytes: `
          + RECORDS.map((record) => `${record.origin}:${JSON.stringify(record.bytes)}`).join(" "));
      }
    }

    // 3. clear
    const cleared = await page.evaluate(async () => {
      const api = window.WebUIABILink;
      const verdict = await api.logClear();
      return { verdict, count: await api.logCount() };
    });
    if (cleared.verdict === 1 && cleared.count === 0) {
      ok("logClear() answered 1 and logCount() is 0");
    } else {
      bad(`logClear() answered ${JSON.stringify(cleared.verdict)} and logCount() is ${cleared.count}, expected 1 and 0`);
    }

    // 4. blob round-trip
    const capability = await page.evaluate(OPFS_CAPABILITY, OPFS_CAPABILITY_SOURCE);
    if (!(capability.worker && !capability.error && !capability.timeout
      && capability.call === "ok" && capability.access === "ok")) {
      skip("OPFS", opfsReason(capability));
    } else {
      ok(`OPFS in a worker: getDirectory() ok, createSyncAccessHandle() ok (navigator.locks ${capability.locks})`);
      const blob = await runBlob(page);
      const putFrame = blob.frames[0];
      const getFrame = blob.frames[1];
      if (blob.timedOut) {
        bad(`the blob relay answered ${blob.frames.length} of 2 payloads in ${BLOB_WAIT_MS} ms`
          + ` (put ${JSON.stringify(blob.verdicts.put)}, get ${JSON.stringify(blob.verdicts.get)})`);
      } else if (blob.verdicts.put !== 1 || blob.verdicts.get !== 1) {
        bad(`blobPut answered ${JSON.stringify(blob.verdicts.put)} and blobGet ${JSON.stringify(blob.verdicts.get)}, expected 1 and 1`);
      } else if (!putFrame || putFrame.channel !== 11 || u32be(putFrame.bytes, 0) !== 41 || putFrame.bytes[4] !== 1) {
        bad(`the put reply is ${JSON.stringify(putFrame && putFrame.bytes)}, expected channel 11, u32 BE 41, ok 1`);
      } else if (putFrame.bytes.length !== 9 || u32be(putFrame.bytes, 5) !== 0) {
        bad(`the put reply carries ${putFrame.bytes.length - 9} byte(s) after the length word, expected 0`);
      } else if (!getFrame || getFrame.channel !== 11 || u32be(getFrame.bytes, 0) !== 42 || getFrame.bytes[4] !== 1) {
        bad(`the get reply is ${JSON.stringify(getFrame && getFrame.bytes)}, expected channel 11, u32 BE 42, ok 1`);
      } else if (u32be(getFrame.bytes, 5) !== BLOB_BYTES.length
        || !sameBytes(getFrame.bytes.slice(9, 9 + u32be(getFrame.bytes, 5)), BLOB_BYTES)) {
        bad(`the get reply body is ${JSON.stringify(getFrame.bytes.slice(9))}, expected ${JSON.stringify(BLOB_BYTES)}`);
      } else {
        ok("blobPut(41) → channel 11, u32 BE 41, ok 1, no bytes");
        ok(`blobGet(42) → channel 11, u32 BE 42, ok 1, ${BLOB_BYTES.length} byte-identical bytes`);
      }
    }

    // 5. the documented degrade: no IndexedDB
    const bare = await browser.newContext();
    await bare.addInitScript(NO_INDEXEDDB);
    const barePage = await bare.newPage();
    barePage.on("pageerror", (error) => pageErrors.push(`no-indexeddb: ${error.message}`));
    await barePage.goto(origin + "/", { waitUntil: "load" });
    const degraded = await barePage.evaluate(() => {
      const api = window.WebUIABILink;
      let threw = null;
      let verdict = null;
      try {
        verdict = api.logAppend(5, 1, new Uint8Array([1]));
      } catch (error) {
        threw = String(error && error.message ? error.message : error);
      }
      return { verdict, threw, hasIdb: typeof indexedDB };
    });
    if (degraded.hasIdb !== "undefined") {
      bad(`the init script could not remove indexedDB (typeof indexedDB is "${degraded.hasIdb}"), so the degrade was not exercised`);
    } else if (degraded.threw !== null) {
      bad(`logAppend threw with IndexedDB removed: ${degraded.threw}`);
    } else if (degraded.verdict !== 0) {
      bad(`logAppend answered ${JSON.stringify(degraded.verdict)} with IndexedDB removed, expected 0`);
    } else {
      ok("logAppend with IndexedDB removed answers 0 and throws nothing");
    }
    await bare.close();

    // 6. errors
    if (pageErrors.length === 0) ok("zero uncaught page errors");
    else bad(`page errors: ${pageErrors.join(" | ")}`);
  } catch (error) {
    bad(`unexpected: ${error && error.message ? error.message : error}`);
  } finally {
    try { await browser.close(); } catch (error) { }
    const localPass = pass - before.pass;
    const localFail = fail - before.fail;
    const localSkip = skipped - before.skipped;
    if (localFail === 0) {
      console.log(`  ${engineName.toUpperCase()} ${localSkip
        ? `PASS (${localPass} assertions, ${localSkip} skipped)`
        : `PASS (${localPass} assertions)`}`);
    } else {
      console.log(`  ${engineName.toUpperCase()} FAIL (${localPass} passed, ${localFail} failed)`);
    }
  }
}

async function main() {
  console.log("=== generic link offline probe (webui-abi-link.js + webui-worker.js) ===");
  console.log(`link: designer/assets/webui-abi-link.js (${readFileSync(LINK_PATH).length} B)`);
  console.log(`worker: designer/assets/webui-worker.js (${readFileSync(WORKER_PATH).length} B)`);
  const server = serve();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  console.log(`server: ${origin} (ephemeral port, stdlib http)`);
  try {
    await runOne("chromium", chromium, origin);
    await runOne("webkit", webkit, origin);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
  console.log(`\n${pass} passed, ${fail} failed, ${skipped} skipped`);
  if (fail === 0 && skipped === 0) {
    console.log("GENERIC LINK OFFLINE PROBE PASS");
    process.exitCode = 0;
  } else if (fail === 0) {
    console.log("GENERIC LINK OFFLINE PROBE PASS (with capability skips)");
    process.exitCode = 0;
  } else {
    console.log("GENERIC LINK OFFLINE PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();
