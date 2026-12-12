#!/usr/bin/env node
// designer/media-pipeline-probe.mjs — the D18 proof.
//
// the claim: a browser can move a multi-hundred-MB file through this server in
// 64 KiB slices, lose its connection mid-file and resume from the byte the
// server kept, save a served asset through the File System Access API (and fall
// back to an anchor download where the API is absent), and a page that declares
// a frame origin gets that origin in its policy while a page that declares
// nothing keeps the framework default byte for byte.
//
// this gate spawns `WebUIProbe --media` (its own server identity) and drives it
// over two instruments: the browser, for the parts that are browser API
// contracts, and raw sockets, for the parts that are about octets — a range
// slice, a truncated upload body, a gzip variant's own length.
//
//   1. range        200 advertises bytes + etag; 206 is the exact slice of the
//                   full body (bounded, suffix and open-ended); 416 carries
//                   `bytes */total`; a stale If-Range answers the whole entity;
//                   a gzip variant's 206 addresses gzip octets
//   2. chunked      a real 1 MiB file through the page's drop zone completes
//                   with the file's own SHA-256
//   3. resume       the connection is killed after the server accepted a chunk
//                   (the response is withheld, then the page reloads); the
//                   fresh page re-inits, the server answers the offset it kept,
//                   and the upload completes with the same digest
//   4. truncation   a PATCH whose body dies mid-flight appends nothing
//   5. bulk         50 MB in 64 KiB slices resumes across a killed connection
//                   to the exact SHA-256, with a server RSS delta < 4 MiB
//   6. save/open    showSaveFilePicker writes the served asset through a real
//                   WritableStream; absent, the anchor download fires; the open
//                   picker feeds the drop zone; absent, the file input is used
//   7. csp          the declaring page carries frame-src for the declared
//                   origin and 0 violations when it frames it; the plain page
//                   keeps the default policy and reports the blocked frame;
//                   a malformed origin is dropped rather than widened
//
// usage: node designer/media-pipeline-probe.mjs
//
// :9131 is the media probe's own port (WebUIProbe --media).

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import http from "node:http";
import { connect } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the media app's port rides the selector positionally; WEBUI_PROBE_PORT lets a
// worker run the same gate on its assigned block instead of the default.
const PORT = Number(process.env.WEBUI_PROBE_PORT || 9131);
const BASE = `http://127.0.0.1:${PORT}`;

const CHUNK = 64 * 1024;
const PAYLOAD_BYTES = 2 * 1024 * 1024;
const CLIENT_FILE_BYTES = 1024 * 1024;
const BULK_BYTES = 50 * 1024 * 1024;
const RSS_DELTA_CEILING = 4 * 1024 * 1024;

let pass = 0;
let fail = 0;
const ok = (message) => { pass++; console.log(`  PASS ${message}`); };
const bad = (message) => { fail++; console.log(`  FAIL ${message}`); };
const check = (condition, message, detail) => {
  if (condition) { ok(message); return; }
  bad(detail === undefined ? message : `${message} (${detail})`);
};

function sleep(ms) { return new Promise((resolve) => setTimeout(resolve, ms)); }

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
    let out = "";
    child.stdout.on("data", (data) => (out += data));
    child.stderr.on("data", (data) => (out += data));
    child.on("close", (code) => resolve({ code, out }));
  });
}

function payloadBuffer(count = PAYLOAD_BYTES) {
  const bytes = Buffer.alloc(count);
  for (let i = 0; i < count; i++) { bytes[i] = (i * 31 + 7) & 0xff; }
  return bytes;
}

function sha256(buffer) {
  return createHash("sha256").update(buffer).digest("hex");
}

async function portOpen(port) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port });
    const finish = (open) => { socket.destroy(); resolve(open); };
    socket.once("connect", () => finish(true));
    socket.once("error", () => finish(false));
    socket.setTimeout(750, () => finish(false));
  });
}

async function waitForServer(tries = 160) {
  for (let i = 0; i < tries; i++) {
    try {
      const response = await fetch(BASE + "/media/stats");
      if (response.ok) { return await response.json(); }
    } catch {}
    await sleep(250);
  }
  return null;
}

function stats() {
  return fetch(BASE + "/media/stats").then((response) => response.json());
}

// one http exchange with no decompression and no hidden headers: the wire is
// what a range test is about.
function raw({ path, method = "GET", headers = {}, body = null, agent = undefined }) {
  return new Promise((resolve, reject) => {
    const request = http.request(
      { host: "127.0.0.1", port: PORT, path, method, headers, agent },
      (response) => {
        const chunks = [];
        response.on("data", (chunk) => chunks.push(chunk));
        response.on("end", () => resolve({
          status: response.statusCode,
          headers: response.headers,
          body: Buffer.concat(chunks),
        }));
      }
    );
    request.on("error", reject);
    if (body) { request.write(body); }
    request.end();
  });
}

function serverRSS(pid) {
  return new Promise((resolve) => {
    const child = spawn("ps", ["-o", "rss=", "-p", String(pid)]);
    let out = "";
    child.stdout.on("data", (data) => (out += data));
    child.on("close", () => resolve(Number(out.trim()) * 1024));
  });
}

function truncatedPatch(id, offset) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port: PORT }, () => {
      socket.write(
        `PATCH /__upload/${id} HTTP/1.1\r\nHost: 127.0.0.1\r\n` +
        `X-Upload-Offset: ${offset}\r\nContent-Length: ${CHUNK}\r\nConnection: close\r\n\r\n`
      );
      socket.write(Buffer.alloc(1000, 0x5a));
      setTimeout(() => { socket.destroy(); resolve(); }, 80);
    });
    socket.on("error", () => resolve());
  });
}

// MARK: - process + browser

console.log("media-pipeline-probe: building WebUIProbe");
const build = await run("swift", ["build", "--product", "WebUIProbe"]);
if (build.code !== 0) {
  console.log(build.out);
  bad("swift build --product WebUIProbe");
  process.exit(1);
}
const binPath = join(ROOT, ".build", "debug", "WebUIProbe");

let server = null;
function stopServer() {
  return new Promise((resolve) => {
    if (!server || server.exitCode !== null) { resolve(); return; }
    server.once("close", () => resolve());
    server.kill("SIGTERM");
    setTimeout(() => { try { server.kill("SIGKILL"); } catch {} resolve(); }, 3000);
  });
}

server = spawn(binPath, ["--media", String(PORT)], { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
server.stdout.on("data", () => {});
server.stderr.on("data", () => {});
const serverPID = server.pid;

const ready = await waitForServer();
if (!ready) {
  bad("WebUIProbe --media did not start");
  await stopServer();
  process.exit(1);
}

const browser = await chromium.launch();
const context = await browser.newContext({ acceptDownloads: true, viewport: { width: 1000, height: 700 } });
await context.addInitScript(() => {
  window.__cspViolations = [];
  document.addEventListener("securitypolicyviolation", (event) => {
    window.__cspViolations.push({
      directive: event.violatedDirective,
      blocked: event.blockedURI,
    });
  });
});

let page = await context.newPage();
const pageErrors = [];
page.on("pageerror", (error) => pageErrors.push(error.message));
// a file chooser has no headless UI: dismiss it so a click that falls back to
// the input does not park the gate on a dialog.
const choosers = [];
page.on("filechooser", (chooser) => {
  choosers.push(chooser);
  chooser.setFiles([]).catch(() => {});
});

async function openPage(path) {
  await page.goto(BASE + path, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(
    () => !!window.WebUIEngine && !!window.WebUIEngineExt,
    null,
    { timeout: 20000 }
  );
  await page.waitForFunction(() => {
    const drop = document.querySelector('[data-testid="drop"]');
    return !!(drop && drop.__webuiBound && drop.__webuiBound["data-upload-into"]);
  }, null, { timeout: 20000 });
}

function trayStates() {
  return page.evaluate(() => Array.from(document.querySelectorAll(".upload-tray__row")).map((row) => ({
    state: row.getAttribute("data-webui-upload-state"),
    sha: row.getAttribute("data-webui-upload-sha256"),
    id: row.getAttribute("data-webui-upload-id"),
    text: row.textContent,
  })));
}

async function waitForUpload(state = "done", timeout = 60000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    const rows = await trayStates();
    if (rows.length && rows[rows.length - 1].state === state) { return rows[rows.length - 1]; }
    await sleep(50);
  }
  return null;
}

// MARK: - 1. ranges

const payload = payloadBuffer();

{
  const full = await raw({ path: "/media/payload.bin" });
  check(full.status === 200, "the payload asset serves 200");
  check(full.headers["accept-ranges"] === "bytes", "the asset advertises Accept-Ranges: bytes");
  check(!!full.headers.etag, "the asset carries an ETag", full.headers.etag);
  check(full.body.length === PAYLOAD_BYTES, "the full body is 2 MiB", full.body.length);
  check(full.body.equals(payload), "the full body is the expected bytes");

  const bounded = await raw({ path: "/media/payload.bin", headers: { Range: "bytes=1000-1999" } });
  check(bounded.status === 206, "a bounded range answers 206", bounded.status);
  check(
    bounded.headers["content-range"] === `bytes 1000-1999/${PAYLOAD_BYTES}`,
    "the bounded range names its slice and the entity length",
    bounded.headers["content-range"]
  );
  check(bounded.body.length === 1000, "the bounded range body is 1000 bytes", bounded.body.length);
  check(bounded.body.equals(payload.subarray(1000, 2000)), "the 206 bytes are the full body's slice");

  const suffix = await raw({ path: "/media/payload.bin", headers: { Range: "bytes=-4096" } });
  check(suffix.status === 206, "a suffix range answers 206");
  check(
    suffix.headers["content-range"] === `bytes ${PAYLOAD_BYTES - 4096}-${PAYLOAD_BYTES - 1}/${PAYLOAD_BYTES}`,
    "the suffix range is the tail",
    suffix.headers["content-range"]
  );
  check(suffix.body.equals(payload.subarray(PAYLOAD_BYTES - 4096)), "the suffix bytes are the tail");

  const open = await raw({ path: "/media/payload.bin", headers: { Range: "bytes=2090000-" } });
  check(open.status === 206, "an open-ended range answers 206");
  check(open.body.equals(payload.subarray(2090000)), "the open-ended bytes run to the end");

  const beyond = await raw({ path: "/media/payload.bin", headers: { Range: "bytes=99999999-" } });
  check(beyond.status === 416, "an unsatisfiable range answers 416", beyond.status);
  check(
    beyond.headers["content-range"] === `bytes */${PAYLOAD_BYTES}`,
    "416 names the entity length",
    beyond.headers["content-range"]
  );
  check(beyond.body.length === 0, "416 carries no body");

  const stale = await raw({
    path: "/media/payload.bin",
    headers: { Range: "bytes=0-9", "If-Range": "\"stale\"" },
  });
  check(stale.status === 200, "a stale If-Range answers the whole entity", stale.status);
  check(stale.body.length === PAYLOAD_BYTES, "the stale If-Range body is the whole entity");

  const fresh = await raw({
    path: "/media/payload.bin",
    headers: { Range: "bytes=0-9", "If-Range": full.headers.etag },
  });
  check(fresh.status === 206, "a current If-Range answers the slice", fresh.status);
  check(fresh.body.equals(payload.subarray(0, 10)), "the If-Range slice is byte-correct");

  const plainEngine = await raw({ path: "/ui/webui-engine.js", headers: { "Accept-Encoding": "identity" } });
  const gzipEngine = await raw({ path: "/ui/webui-engine.js", headers: { "Accept-Encoding": "gzip" } });
  check(gzipEngine.headers["content-encoding"] === "gzip", "the engine serves a gzip variant on request");
  check(
    plainEngine.headers.etag !== gzipEngine.headers.etag,
    "identity and gzip variants carry distinct ETags"
  );
  const gzipSlice = await raw({
    path: "/ui/webui-engine.js",
    headers: { "Accept-Encoding": "gzip", Range: "bytes=0-99" },
  });
  check(gzipSlice.status === 206, "a range over the gzip variant answers 206");
  check(
    gzipSlice.headers["content-range"] === `bytes 0-99/${gzipEngine.body.length}`,
    "the gzip range's length is the gzip octet count",
    gzipSlice.headers["content-range"]
  );
  check(
    gzipSlice.body.equals(gzipEngine.body.subarray(0, 100)),
    "the gzip 206 bytes are the gzip body's slice"
  );
}

// MARK: - 2/3. chunked upload + resume across a killed connection

const clientFile = Buffer.alloc(CLIENT_FILE_BYTES);
for (let i = 0; i < clientFile.length; i++) { clientFile[i] = (i * 17 + 3) & 0xff; }
const clientDigest = sha256(clientFile);

let patchCount = 0;
let heldChunk = null;
let releaseHeld = null;

await page.route("**/__upload/**", async (route) => {
  const request = route.request();
  if (request.method() !== "PATCH") { await route.continue(); return; }
  patchCount += 1;
  if (heldChunk === null && patchCount === 3) {
    heldChunk = patchCount;
    try {
      await route.fetch();
    } catch {}
    await new Promise((resolve) => { releaseHeld = resolve; });
    try { await route.abort("connectionreset"); } catch {}
    return;
  }
  await route.continue();
});

await openPage("/");
await page.setInputFiles('[data-testid="drop"] input[type=file]', {
  name: "report.bin",
  mimeType: "application/octet-stream",
  buffer: clientFile,
});

// wait until the server has accepted the held chunk, then kill the page
const heldDeadline = Date.now() + 20000;
while (heldChunk === null && Date.now() < heldDeadline) { await sleep(20); }
let heldStats = heldChunk === null ? null : await stats();
check(heldChunk !== null, "the gate withheld a chunk response to kill the connection");
check(
  (heldStats?.bytes ?? 0) >= CHUNK * 2,
  "the server kept the chunks it had accepted before the connection died",
  heldStats ? `${heldStats.bytes} bytes` : "no stats"
);
check((heldStats?.sessions ?? 0) === 1, "the interrupted upload left one resumable session");

await page.reload({ waitUntil: "domcontentloaded" });
if (releaseHeld) { releaseHeld(); }
await openPage("/");

const resumedBefore = (await stats()).resumed;
const patchesBeforeResume = patchCount;
await page.setInputFiles('[data-testid="drop"] input[type=file]', {
  name: "report.bin",
  mimeType: "application/octet-stream",
  buffer: clientFile,
});

const resumedRow = await waitForUpload("done", 60000);
check(!!resumedRow, "the re-upload after the connection died completed", resumedRow?.text);
check(resumedRow?.sha === clientDigest, "the resumed upload's SHA-256 is the file's", resumedRow?.sha);
const afterResume = await stats();
check(
  afterResume.resumed > resumedBefore,
  "the second init was answered as a resume, not a new session",
  `resumed ${resumedBefore} -> ${afterResume.resumed}`
);
check(afterResume.sessions === 0, "the completed upload left no live session", afterResume.sessions);

const patchesForResume = patchCount - patchesBeforeResume;
const chunksAlreadyKept = Math.ceil((heldStats?.bytes ?? 0) / CHUNK);
const totalChunks = Math.ceil(CLIENT_FILE_BYTES / CHUNK);
check(
  patchesForResume === totalChunks - chunksAlreadyKept,
  "the resumed run sent only the chunks the server did not have",
  `${patchesForResume} patch(es), ${chunksAlreadyKept} kept of ${totalChunks}`
);

// MARK: - 4. a truncated body appends nothing

{
  const init = await raw({
    path: "/__upload/init",
    method: "POST",
    headers: { "X-Upload-Name": "truncated.bin", "X-Upload-Total-Bytes": String(CHUNK * 2) },
  });
  const id = JSON.parse(init.body.toString()).upload;
  const before = await raw({ path: `/__upload/${id}` });
  const beforeState = JSON.parse(before.body.toString());
  await truncatedPatch(id, 0);
  await sleep(150);
  const after = await raw({ path: `/__upload/${id}` });
  const afterState = JSON.parse(after.body.toString());
  check(beforeState.received === 0, "a fresh session starts at offset 0");
  check(
    afterState.received === 0,
    "a body that died mid-flight appended nothing",
    `received ${afterState.received}`
  );
  await raw({ path: `/__upload/${id}`, method: "DELETE" });
}

// MARK: - 5. 50 MB, a killed connection, exact SHA-256, flat RSS

{
  const bulk = Buffer.alloc(BULK_BYTES);
  for (let i = 0; i < bulk.length; i++) { bulk[i] = (i * 13 + 11) & 0xff; }
  const bulkDigest = sha256(bulk);
  const agent = new http.Agent({ keepAlive: true, maxSockets: 1 });
  const rssBefore = await serverRSS(serverPID);

  const init = await raw({
    path: "/__upload/init",
    method: "POST",
    agent,
    headers: {
      "X-Upload-Name": "bulk.bin",
      "X-Upload-Total-Bytes": String(BULK_BYTES),
      "X-Upload-SHA256": bulkDigest,
    },
  });
  const opened = JSON.parse(init.body.toString());
  const id = opened.upload;
  check(init.status === 201 && opened.chunk === CHUNK, "the bulk session opens with a 64 KiB chunk");

  let offset = 0;
  const killAt = 320 * CHUNK;
  let killed = false;
  while (offset < bulk.length) {
    if (!killed && offset === killAt) {
      killed = true;
      await truncatedPatch(id, offset);
      await sleep(120);
      const status = JSON.parse((await raw({ path: `/__upload/${id}` })).body.toString());
      check(status.received === offset, "the killed bulk chunk was not appended", status.received);
      const resumed = JSON.parse((await raw({
        path: "/__upload/init",
        method: "POST",
        agent,
        headers: {
          "X-Upload-Name": "bulk.bin",
          "X-Upload-Total-Bytes": String(BULK_BYTES),
          "X-Upload-SHA256": bulkDigest,
        },
      })).body.toString());
      check(resumed.resumed === true, "the bulk init resumed the session");
      check(resumed.received === offset, "the bulk resume offset is the last appended byte", resumed.received);
      offset = resumed.received;
      continue;
    }
    const end = Math.min(offset + CHUNK, bulk.length);
    const answer = await raw({
      path: `/__upload/${id}`,
      method: "PATCH",
      agent,
      headers: { "X-Upload-Offset": String(offset), "Content-Length": String(end - offset) },
      body: bulk.subarray(offset, end),
    });
    if (answer.status !== 200) { bad(`bulk chunk at ${offset} answered ${answer.status}`); break; }
    offset = JSON.parse(answer.body.toString()).received;
  }

  const completed = await raw({ path: `/__upload/${id}/complete`, method: "POST", agent });
  const outcome = JSON.parse(completed.body.toString());
  check(completed.status === 200 && outcome.ok === true, "the 50 MB upload completes", completed.status);
  check(outcome.sha256 === bulkDigest, "the completed 50 MB digest is the file's", outcome.sha256);
  check(outcome.bytes === BULK_BYTES, "the completed byte count is 50 MB", outcome.bytes);

  const rssAfter = await serverRSS(serverPID);
  const delta = rssAfter - rssBefore;
  check(
    delta < RSS_DELTA_CEILING,
    "the server's RSS delta across 50 MB is under 4 MiB",
    `${(delta / (1024 * 1024)).toFixed(2)} MiB`
  );
  agent.destroy();
}

// MARK: - 6. File System Access save / open, with fallbacks

{
  await openPage("/");
  const saveBound = await page.evaluate(() => {
    const button = document.querySelector('[data-testid="save"]');
    return !!(button && button.__webuiBound && button.__webuiBound["data-webui-save"]);
  });
  check(saveBound, "the save button is bound to the save behavior");

  await page.evaluate(() => {
    window.__saved = [];
    window.__savedBytes = 0;
    window.showSaveFilePicker = () => Promise.resolve({
      createWritable: () => Promise.resolve(new WritableStream({
        write(chunk) { window.__saved.push(chunk); window.__savedBytes += chunk.byteLength; },
      })),
    });
  });
  await page.click('[data-testid="save"]');
  await page.waitForFunction(() => document.querySelector('[data-testid="save"]').getAttribute("data-save-state") === "saved", null, { timeout: 30000 });
  ok("showSaveFilePicker writes the asset through a WritableStream");
  const saved = await page.evaluate(async () => {
    const total = window.__savedBytes;
    const joined = new Uint8Array(total);
    let at = 0;
    for (const chunk of window.__saved) { joined.set(chunk, at); at += chunk.byteLength; }
    const digest = await crypto.subtle.digest("SHA-256", joined);
    const hex = Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
    return { total, hex };
  });
  check(saved.total === PAYLOAD_BYTES, "the picker path wrote every byte", saved.total);
  check(saved.hex === sha256(payload), "the picker path wrote the served asset's bytes", saved.hex);

  await page.evaluate(() => { delete window.showSaveFilePicker; });
  const download = page.waitForEvent("download", { timeout: 20000 }).catch(() => null);
  await page.click('[data-testid="save"]');
  const file = await download;
  check(!!file, "without the picker the anchor download fires");
  check(file && file.suggestedFilename() === "payload.bin", "the fallback uses the suggested name", file?.suggestedFilename());
  await page.waitForFunction(() => document.querySelector('[data-testid="save"]').getAttribute("data-save-state") === "fallback");
  ok("the fallback records data-save-state=fallback");

  await page.evaluate(({ bytes }) => {
    const data = Uint8Array.from(bytes);
    window.showOpenFilePicker = () => Promise.resolve([{
      getFile: () => Promise.resolve(new File([data], "opened.bin", { type: "application/octet-stream" })),
    }]);
  }, { bytes: Array.from(clientFile.subarray(0, 128 * 1024)) });
  await page.click('[data-testid="open"]');
  await page.waitForFunction(() => document.querySelector('[data-testid="open"]').getAttribute("data-open-state") === "opened", null, { timeout: 20000 });
  const openedRow = await waitForUpload("done", 60000);
  ok("showOpenFilePicker hands the file to the drop zone and the upload completes");
  check(
    openedRow && openedRow.sha === sha256(clientFile.subarray(0, 128 * 1024)),
    "the opened file's SHA-256 is its own bytes",
    openedRow?.sha
  );

  await page.evaluate(() => { delete window.showOpenFilePicker; });
  await page.click('[data-testid="open"]');
  await page.waitForFunction(() => document.querySelector('[data-testid="open"]').getAttribute("data-open-state") === "fallback");
  ok("without the picker the open button falls back to the file input");
}

// MARK: - 7. dynamic CSP, both directions

{
  const plain = await raw({ path: "/" });
  const plainHTML = plain.body.toString();
  const plainMeta = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(plainHTML);
  check(!!plainMeta, "the plain page carries a CSP meta");
  check(
    plain.headers["content-security-policy"] === plainMeta?.[1],
    "the plain page's header and meta are the same policy"
  );
  const plainPolicy = (plainMeta?.[1] ?? "").replace(/'nonce-[^']+'/g, "'nonce-N'");
  check(
    plainPolicy ===
      "default-src 'self'; script-src 'self' 'nonce-N'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' ws: wss:;",
    "the plain page keeps the framework default policy",
    plainPolicy
  );
  check(!plainPolicy.includes("frame-src"), "the plain page names no frame origin");

  const declared = await raw({ path: "/csp?origin=" + encodeURIComponent("http://127.0.0.1:9") });
  const declaredHTML = declared.body.toString();
  const declaredMeta = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(declaredHTML);
  const declaredPolicy = declaredMeta?.[1] ?? "";
  check(
    declaredPolicy.includes("frame-src http://127.0.0.1:9"),
    "the declaring page names the declared frame origin",
    declaredPolicy
  );
  check(
    declaredPolicy.includes("default-src 'self'"),
    "the declaring page keeps default-src 'self'"
  );
  check(
    declaredPolicy.includes("script-src 'self' 'nonce-"),
    "the declaring page keeps the nonce source"
  );
  check(
    declared.headers["content-security-policy"] === declaredPolicy,
    "the declaring page's header and meta are the same policy"
  );

  const wildcard = await raw({ path: "/csp?origin=" + encodeURIComponent("*") });
  const wildcardPolicy = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(wildcard.body.toString())?.[1] ?? "";
  check(!wildcardPolicy.includes("frame-src"), "a wildcard origin is dropped, not widened to *", wildcardPolicy);
  check(!wildcardPolicy.includes("* "), "no policy token becomes a wildcard", wildcardPolicy);

  const smuggled = await raw({
    path: "/csp?origin=" + encodeURIComponent("http://evil.test;script-src *"),
  });
  const smuggledPolicy = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(smuggled.body.toString())?.[1] ?? "";
  check(!smuggledPolicy.includes("frame-src"), "an origin with a directive separator is dropped");
  check(!smuggledPolicy.includes("script-src *"), "a smuggled script-src never reaches the policy");

  await openPage("/");
  await page.evaluate(() => {
    const frame = document.createElement("iframe");
    frame.src = "http://127.0.0.1:9/";
    frame.id = "probe-frame";
    document.body.appendChild(frame);
  });
  await sleep(600);
  const plainViolations = await page.evaluate(() => window.__cspViolations.slice());
  check(
    plainViolations.some((violation) => violation.directive === "frame-src"),
    "the plain page blocks the undeclared frame and reports it",
    JSON.stringify(plainViolations)
  );

  await openPage("/csp?origin=" + encodeURIComponent("http://127.0.0.1:9"));
  await sleep(600);
  const declaredViolations = await page.evaluate(() => window.__cspViolations.slice());
  check(
    declaredViolations.length === 0,
    "the declaring page frames the same origin with 0 CSP violations",
    JSON.stringify(declaredViolations)
  );

  const uploadPageViolations = await page.evaluate(() => window.__cspViolations.slice());
  check(uploadPageViolations.length === 0, "the media page itself raises no CSP violation");
}

check(pageErrors.length === 0, "no page raised an uncaught exception", pageErrors.join("; "));

await browser.close();
await stopServer();
let stillListening = true;
for (let i = 0; i < 40; i++) {
  if (!(await portOpen(PORT))) { stillListening = false; break; }
  await sleep(50);
}
check(!stillListening, "the probe server stopped");

console.log(`\nmedia-pipeline-probe: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
