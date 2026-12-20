#!/usr/bin/env node
// designer/shell-offline-probe.mjs — the WA-27 offline shell / precache gate.
//
// the claim: the service worker `designer/assets/webui-shell.js` (v3) installs
// a complete, verified precache from the served bytes, cleans up a stale
// `webui-shell-v2-*` cache on activate, and boots the page from cache with the
// network off — with no request to the retired `/ui/webui-engine-ext.js`.
//
// the probe is self-contained: a stdlib `http` server on an ephemeral port
// serves the shell with a content-hashed precache manifest substituted for the
// marker (the same substitution `WebUIServer.shellSource()` performs), the
// kernel at both its canonical `/ui/webui-kernel.js` route and the
// zero-duplication `/ui/webui-engine.js` alias, the anchor fallback, the
// surface/link/worker shims, `/__assets/css` and a page that registers the
// worker. every asset URL is hashed over the exact bytes served, so a mismatch
// fails the worker's install and the probe times out.
//
// what each engine (chromium, webkit) must show:
//   1. a stale `webui-shell-v2-stale` cache exists before registration and is
//      deleted on activate; the active cache name starts `webui-shell-v3-`.
//   2. every manifest URL fetched 200, the server saw zero 404s, and the
//      retired `/ui/webui-engine-ext.js` was requested zero times.
//   3. the cache holds every manifest URL plus `/`, each cached asset's sha-256
//      equals the manifest hash, and the shell serves it marked
//      `X-WebUI-Served-By: webui-sw-v3`.
//   4. the page reloads offline from cache: the anchor-fallback global is
//      present, the kernel is fetchable from cache, and the server saw no new
//      request during the offline reload.
//   5. zero page errors, `SHELL OFFLINE PROBE PASS`.
//
// usage: node designer/shell-offline-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const ASSETS = join(ROOT, "designer", "assets");
const SHELL_SOURCE = readFileSync(join(ASSETS, "webui-shell.js"), "utf8");
const CSS_BYTES = Buffer.from(":root{--webui-shell-probe:1}\n", "utf8");
const ASSET_FILES = {
  "/ui/webui-kernel.js": join(ASSETS, "webui-kernel.js"),
  "/ui/webui-anchor-fallback.js": join(ASSETS, "webui-anchor-fallback.js"),
  "/ui/webui-abi-surface.js": join(ASSETS, "webui-abi-surface.js"),
  "/ui/webui-abi-link.js": join(ASSETS, "webui-abi-link.js"),
  "/ui/webui-worker.js": join(ASSETS, "webui-worker.js"),
};
const STALE_CACHE = "webui-shell-v2-stale";

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };

const sha256 = (buffer) => createHash("sha256").update(buffer).digest("hex");
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function assetBytes(pathname) {
  if (pathname === "/__assets/css") { return CSS_BYTES; }
  if (pathname === "/ui/webui-engine.js") { return readFileSync(ASSET_FILES["/ui/webui-kernel.js"]); }
  return readFileSync(ASSET_FILES[pathname]);
}

function precacheEntries() {
  const urls = [
    "/ui/webui-kernel.js",
    "/ui/webui-engine.js",
    "/ui/webui-anchor-fallback.js",
    "/ui/webui-abi-surface.js",
    "/ui/webui-abi-link.js",
    "/ui/webui-worker.js",
    "/__assets/css",
  ];
  return urls.map((pathname) => ({ u: pathname, h: sha256(assetBytes(pathname)) }));
}

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>shell offline probe</title></head>
<body>
<p id="state">ready</p>
<script src="/ui/webui-anchor-fallback.js"></script>
<script>
window.__staleSeeded = false;
(async () => {
  try {
    const stale = await caches.open(${JSON.stringify(STALE_CACHE)});
    await stale.put('/stale', new Response('old bytes', { headers: { 'Content-Type': 'text/plain' } }));
    window.__staleSeeded = true;
  } catch (error) {
    window.__staleError = String(error);
  }
  try {
    await navigator.serviceWorker.register('/ui/webui-shell.js', { scope: '/' });
  } catch (error) {
    window.__registerError = String(error);
  }
})();
</script>
</body></html>`;
}

function startServer() {
  const manifest = precacheEntries();
  const shell = SHELL_SOURCE.replace('"__WEBUI_PRECACHE__"', JSON.stringify(manifest));
  const log = [];
  const state = { offline: false, offlineAttempts: 0 };
  const server = createServer((request, response) => {
    const pathname = (request.url || "/").split("?")[0];
    const record = (status) => log.push({ pathname, status });
    if (state.offline) {
      state.offlineAttempts++;
      log.push({ pathname, status: 0 });
      request.socket.destroy();
      return;
    }
    if (pathname === "/") {
      record(200);
      response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
      response.end(pageHTML());
      return;
    }
    if (pathname === "/ui/webui-shell.js") {
      record(200);
      response.writeHead(200, {
        "Content-Type": "text/javascript; charset=utf-8",
        "Cache-Control": "no-cache",
        "Service-Worker-Allowed": "/",
      });
      response.end(shell);
      return;
    }
    if (pathname === "/__assets/css") {
      record(200);
      response.writeHead(200, { "Content-Type": "text/css; charset=utf-8", "Cache-Control": "no-store" });
      response.end(CSS_BYTES);
      return;
    }
    if (pathname === "/ui/webui-engine.js" || Object.prototype.hasOwnProperty.call(ASSET_FILES, pathname)) {
      record(200);
      response.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "no-store" });
      response.end(assetBytes(pathname));
      return;
    }
    record(404);
    response.writeHead(404, { "Content-Type": "text/plain" });
    response.end("not found");
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const address = server.address();
      resolve({ server, port: address.port, manifest, shell, log, state });
    });
  });
}

async function waitFor(label, check, timeoutMs = 15000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const value = await Promise.race([
      Promise.resolve(check()).catch(() => null),
      sleep(2000).then(() => null),
    ]);
    if (value) { return value; }
    await sleep(100);
  }
  return null;
}

async function probeEngine(name, browserType) {
  console.log(`\n--- ${name} ---`);
  const { server, port, manifest, shell, log, state } = await startServer();
  const base = `http://127.0.0.1:${port}`;
  const browser = await browserType.launch();
  const pageErrors = [];
  try {
    const manifestMatch = shell.match(/var PRECACHE\s*=\s*(\[.*?\]);/s);
    let parsed = [];
    try { parsed = manifestMatch ? JSON.parse(manifestMatch[1]) : []; } catch { parsed = []; }
    if (parsed.length === manifest.length && !parsed.some((entry) => entry.u === "/ui/webui-engine-ext.js")) {
      ok(`served shell v3 manifest carries ${parsed.length} content-hashed entries, no webui-engine-ext.js`);
    } else {
      bad(`served shell manifest unexpected: ${JSON.stringify(parsed.map((entry) => entry.u))}`);
    }
    if (shell.includes("webui-shell-v3-") && !shell.includes("webui-shell-v2-")) {
      ok("served shell cache name is webui-shell-v3-*");
    } else {
      bad("served shell cache name is not v3");
    }

    const context = await browser.newContext();
    const page = await context.newPage();
    page.on("pageerror", (error) => pageErrors.push(String(error)));
    await page.goto(base + "/", { waitUntil: "domcontentloaded" });

    const ready = await waitFor("service worker ready", () => page.evaluate(async () => {
      if (!("serviceWorker" in navigator)) { return null; }
      if (window.__registerError) { return { error: window.__registerError }; }
      const registration = await navigator.serviceWorker.getRegistration();
      if (!registration) { return null; }
      const worker = registration.active || registration.installing || registration.waiting;
      if (!worker) { return null; }
      return worker.state === "activated" ? { state: worker.state } : null;
    }));
    if (!ready) { bad("service worker never became active"); return; }
    if (ready.error) { bad(`service worker registration failed: ${ready.error}`); return; }
    ok("service worker registered and active");

    const seeded = await page.evaluate(() => window.__staleSeeded === true);
    if (seeded) ok(`stale cache ${STALE_CACHE} seeded before registration`);
    else bad(`stale cache ${STALE_CACHE} could not be seeded`);

    const keys = await waitFor("stale cache cleanup", () => page.evaluate(async (stale) => {
      const list = await caches.keys();
      return list.includes(stale) ? null : list;
    }, STALE_CACHE));
    if (keys) {
      const v3 = keys.filter((key) => key.startsWith("webui-shell-v3-"));
      if (v3.length === 1 && !keys.includes(STALE_CACHE)) {
        ok(`activate removed stale ${STALE_CACHE}; active cache is ${v3[0]}`);
      } else {
        bad(`cache keys unexpected: ${JSON.stringify(keys)}`);
      }
    } else {
      bad(`stale cache ${STALE_CACHE} was not removed on activate`);
    }

    const cacheReport = await page.evaluate(async (entries) => {
      const names = await caches.keys();
      const name = names.find((key) => key.startsWith("webui-shell-v3-"));
      if (!name) { return { error: "no v3 cache" }; }
      const cache = await caches.open(name);
      const keys = await cache.keys();
      const urls = keys.map((request) => new URL(request.url).pathname).sort();
      const mismatches = [];
      for (const entry of entries) {
        const response = await cache.match(entry.u);
        if (!response) { mismatches.push(`${entry.u}: missing`); continue; }
        const bytes = await response.arrayBuffer();
        const digest = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)))
          .map((value) => (value < 16 ? "0" : "") + value.toString(16)).join("");
        if (digest !== entry.h) { mismatches.push(`${entry.u}: hash mismatch`); }
      }
      const pageCached = await cache.match("/");
      const headers = {};
      try {
        const live = await fetch("/ui/webui-kernel.js");
        headers.servedBy = live.headers.get("X-WebUI-Served-By");
      } catch (error) {
        headers.error = String(error);
      }
      return { name, urls, mismatches, pageCached: !!pageCached, headers };
    }, manifest);
    if (cacheReport.error) {
      bad(`cache inspection failed: ${cacheReport.error}`);
    } else {
      const expected = [...manifest.map((entry) => entry.u), "/"].sort();
      const missing = expected.filter((url) => !cacheReport.urls.includes(url));
      if (missing.length === 0 && cacheReport.mismatches.length === 0) {
        ok(`cache ${cacheReport.name} holds all ${expected.length} entries (page + manifest) with matching sha-256`);
      } else {
        bad(`cache entries wrong: missing ${JSON.stringify(missing)} mismatches ${JSON.stringify(cacheReport.mismatches)}`);
      }
      if (cacheReport.pageCached) ok("the navigation page is cached at /");
      else bad("the navigation page is not cached at /");
      if (cacheReport.headers.servedBy === "webui-sw-v3") {
        ok("cached response is served marked X-WebUI-Served-By: webui-sw-v3");
      } else {
        bad(`served-by header unexpected: ${JSON.stringify(cacheReport.headers)}`);
      }
    }

    const fetched = new Set(log.filter((entry) => entry.status === 200).map((entry) => entry.pathname));
    const missingFetch = manifest.map((entry) => entry.u).filter((url) => !fetched.has(url));
    if (missingFetch.length === 0) {
      ok(`every manifest url fetched 200 (${manifest.length} urls)`);
    } else {
      bad(`manifest urls never fetched 200: ${JSON.stringify(missingFetch)}`);
    }
    const notFound = log.filter((entry) => entry.status === 404);
    if (notFound.length === 0) ok("server answered zero 404s");
    else bad(`server answered 404 for ${JSON.stringify(notFound.map((entry) => entry.pathname))}`);
    const extRequests = log.filter((entry) => entry.pathname === "/ui/webui-engine-ext.js");
    if (extRequests.length === 0) ok("retired /ui/webui-engine-ext.js requested zero times");
    else bad(`retired /ui/webui-engine-ext.js requested ${extRequests.length} time(s)`);

    const controlled = await page.evaluate(() => !!navigator.serviceWorker.controller);
    if (controlled) ok("page is controlled by the shell worker");
    else bad("page is not controlled by the shell worker");

    const requestsBeforeOffline = log.length;
    // simulate the network going away at the server, not just the browser:
    // every arrival while offline is counted and refused (socket reset). the
    // service worker must answer the reload entirely from cache.
    state.offline = true;
    await page.reload({ waitUntil: "domcontentloaded" });
    const offlineState = await waitFor("offline boot", () => page.evaluate(async () => {
      const fallback = window.WebUIAnchorFallback;
      let kernelBytes = 0;
      try {
        const response = await fetch("/ui/webui-abi-surface.js");
        kernelBytes = (await response.arrayBuffer()).byteLength;
      } catch (error) {
        return null;
      }
      return { fallback: !!fallback, kernelBytes };
    }), 10000);
    if (offlineState && offlineState.fallback && offlineState.kernelBytes > 0) {
      ok(`offline reload booted from cache (anchor fallback global present, shim served ${offlineState.kernelBytes} B)`);
    } else {
      bad(`offline reload failed: ${JSON.stringify(offlineState)}`);
    }
    await sleep(300);
    if (log.length === requestsBeforeOffline && state.offlineAttempts === 0) {
      ok("the offline reload made zero server requests");
    } else {
      bad(`the offline reload reached the server ${log.length - requestsBeforeOffline} time(s) (${state.offlineAttempts} refused)`);
    }
    state.offline = false;

    if (pageErrors.length === 0) ok("zero page errors");
    else bad(`page errors: ${JSON.stringify(pageErrors)}`);
  } finally {
    await browser.close();
    await new Promise((resolve) => server.close(resolve));
  }
}

console.log("=== shell offline probe (webui-shell.js v3) ===");
for (const [name, browserType] of [["chromium", chromium], ["webkit", webkit]]) {
  try {
    await probeEngine(name, browserType);
  } catch (error) {
    bad(`${name} probe threw: ${error && error.stack ? error.stack : error}`);
  }
}
console.log(`\n${pass} passed, ${fail} failed`);
if (fail > 0) {
  console.log("SHELL OFFLINE PROBE FAIL");
  process.exitCode = 1;
} else {
  console.log("SHELL OFFLINE PROBE PASS");
}
