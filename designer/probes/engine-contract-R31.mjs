#!/usr/bin/env node
// designer/probes/engine-contract-R31.mjs — island-404-fetch-pending contract probe.
//
// defect at base bb63333: loadIsland (webui-engine.js:2989-3003) throws on a
// non-OK response without consuming or cancelling the body:
//   .then(function (response) {
//     if (!response.ok) { throw new Error('island fetch ' + response.status); }
//     return response;
//   })
// the response stream is left untouched (response.bodyUsed stays false), so a
// 404 wasm artifact with a content-length body never completes in the browser
// network stack: the request stays in flight in Chromium and WebKit, no
// requestfinished fires, and a networkidle wait never settles. the rejection
// path already clears islandLoading[name] (:3043), so a later region for the
// same island does retry — the clear is not the defect.
//
// the probe is self-contained: a stdlib http server on :9331 serves the real
// designer/assets/webui-engine.js, one fixture page whose island artifact URL
// answers 404, and a control page with no island region (no Swift server).
// run in either engine:
//   BROWSER=chromium node designer/probes/engine-contract-R31.mjs < /dev/null
//   BROWSER=webkit   node designer/probes/engine-contract-R31.mjs < /dev/null
//
// expected after W2-I09 (contracts/C2-ratified.md §I5; C2.md §I5 clean island
// 404 & retry hygiene): loadIsland cancels or drains the body of a non-OK
// response before throwing, and the rejection path keeps clearing
// islandLoading[name]:
//   1. the 404 island region still settles unmapped and the server markup
//      survives (unchanged degrade path);
//   2. the non-OK response body is drained or cancelled (stream disturbed);
//   3. the 404 wasm request finishes in the browser network stack;
//   4. networkidle settles after the failed island fetch;
//   5. a later region for the same island issues a fresh fetch (retry);
//   6. control: networkidle settles on a page with no island region.

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const PORT = 9331;
const BASE = `http://127.0.0.1:${PORT}`;
const BROWSER = (process.env.BROWSER || "chromium").toLowerCase();
if (BROWSER !== "chromium" && BROWSER !== "webkit") {
  console.error(`R31: unknown BROWSER=${BROWSER} (use chromium|webkit)`);
  process.exit(2);
}
const launcher = BROWSER === "webkit" ? webkit : chromium;

const ENGINE = readFileSync(join(ROOT, "designer", "assets", "webui-engine.js"), "utf8");
const WASM_PATH = "/__assets/webui-missing.wasm";
// the body WebUIServer answers a missing route with (Router.swift:458)
const NOT_FOUND_BODY = "not found";

// fetch wrapper installed before the engine script: keeps the Response objects
// loadIsland receives so the probe can read response.bodyUsed after settle
const RECORDER = `<script>
window.__r31 = { responses: [] };
(function () {
  var orig = window.fetch.bind(window);
  window.fetch = function (input, init) {
    return orig(input, init).then(function (res) {
      window.__r31.responses.push(res);
      return res;
    });
  };
})();
</script>`;

const CONFIG = JSON.stringify({
  wsUrl: `ws://127.0.0.1:${PORT}/ws`,
  wsReconnect: false,
  logLevel: "critical",
  capabilities: ["missing"],
  islandURLs: { missing: WASM_PATH },
});

const PAGE = `<!doctype html><html><head>
<meta name="webui-config" content='${CONFIG}'>
${RECORDER}
</head><body>
<div id="region" data-webui-island="missing">server rendered</div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;

const CONTROL_PAGE = `<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${PORT}/ws","wsReconnect":false,"logLevel":"critical"}'>
</head><body>
<div id="plain">no island here</div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`  PASS ${name}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

let wasmHits = 0;
const server = createServer((request, response) => {
  const url = (request.url || "/").split("?")[0];
  if (url === "/ui/webui-engine.js") {
    response.writeHead(200, { "content-type": "text/javascript; charset=utf-8" });
    response.end(ENGINE);
    return;
  }
  if (url === "/" || url === "/index.html") {
    response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    response.end(PAGE);
    return;
  }
  if (url === "/control") {
    response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    response.end(CONTROL_PAGE);
    return;
  }
  if (url === WASM_PATH) {
    wasmHits++;
    response.writeHead(404, {
      "content-type": "text/plain; charset=utf-8",
      "content-length": String(Buffer.byteLength(NOT_FOUND_BODY)),
    });
    response.end(NOT_FOUND_BODY);
    return;
  }
  response.writeHead(404, { "content-type": "text/plain" });
  response.end("not found");
});

await new Promise((resolve, reject) => {
  server.once("error", reject);
  server.listen(PORT, "127.0.0.1", resolve);
});

const browser = await launcher.launch();
const page = await browser.newPage();
const pageErrors = [];
page.on("pageerror", (e) => pageErrors.push(e.message));

// network bookkeeping for the 404 artifact URL, observed from outside the page
const wasmEvents = [];
const wasmInflight = new Set();
const track = (request) => (request.url() || "").split("?")[0] === `${BASE}${WASM_PATH}`;
page.on("request", (request) => {
  if (!track(request)) return;
  wasmEvents.push("request");
  wasmInflight.add(request);
});
page.on("response", (response) => {
  if (!track(response.request())) return;
  wasmEvents.push(`response:${response.status()}`);
});
page.on("requestfinished", (request) => {
  if (!track(request)) return;
  wasmEvents.push("requestfinished");
  wasmInflight.delete(request);
});
page.on("requestfailed", (request) => {
  if (!track(request)) return;
  wasmEvents.push(`requestfailed:${request.failure() ? request.failure().errorText : "?"}`);
  wasmInflight.delete(request);
});

const waitForWasmSettle = async (timeoutMs) => {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (wasmInflight.size === 0 && wasmEvents.includes("request")) return true;
    await page.waitForTimeout(50);
  }
  return wasmInflight.size === 0 && wasmEvents.includes("request");
};

let exitCode = 1;
try {
  await page.goto(`${BASE}/`, { waitUntil: "load" });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 15000 }
  );
  await page.waitForFunction(
    "document.getElementById('region') && document.getElementById('region').getAttribute('data-webui-island-state') === 'unmapped'",
    null,
    { timeout: 15000 }
  );

  // ---- 1. the failed island still degrades to the server markup ----
  const settled = await page.evaluate(() => {
    const el = document.getElementById("region");
    const responses = window.__r31.responses.map((r) => ({
      status: r.status,
      ok: r.ok,
      bodyUsed: r.bodyUsed,
      hasBody: !!r.body,
      url: r.url,
    }));
    return {
      state: el ? el.getAttribute("data-webui-island-state") : null,
      text: el ? el.textContent.trim() : null,
      responses,
    };
  });
  check(
    "fixture precondition: the 404 island region settles unmapped with the server text intact",
    settled.state === "unmapped" && settled.text === "server rendered",
    `state=${JSON.stringify(settled.state)} text=${JSON.stringify(settled.text)}`
  );
  check(
    "fixture precondition: loadIsland fetched the configured artifact URL and saw the 404",
    settled.responses.length === 1 &&
      settled.responses[0].status === 404 &&
      settled.responses[0].ok === false &&
      settled.responses[0].hasBody === true,
    JSON.stringify(settled.responses)
  );

  // ---- 2. the defect: the non-OK response body is never drained or cancelled ----
  const bodyUsed = settled.responses.length ? settled.responses[0].bodyUsed : null;
  check(
    "the non-OK 404 response body is drained or cancelled (fetch stream disturbed)",
    bodyUsed === true,
    `response.bodyUsed=${JSON.stringify(bodyUsed)}`
  );

  // ---- 3. the 404 request never finishes in the network stack ----
  const networkSettled = await waitForWasmSettle(2500);
  check(
    "the 404 wasm request finishes in the browser network stack",
    networkSettled && wasmEvents.some((e) => e === "requestfinished" || e.startsWith("requestfailed")),
    `events=${JSON.stringify(wasmEvents)} inflight=${wasmInflight.size}`
  );

  // ---- 4. networkidle settles after the failed island fetch ----
  let idle = true;
  let idleError = "";
  try {
    await page.waitForLoadState("networkidle", { timeout: 3000 });
  } catch (e) {
    idle = false;
    idleError = String((e && e.message) || e).split("\n")[0];
  }
  check(
    "networkidle settles after the failed island fetch",
    idle,
    idle ? "" : `timed out; events=${JSON.stringify(wasmEvents)} ${idleError}`
  );

  // ---- 5. retry hygiene: a later region for the same island fetches again ----
  const hitsBeforeRetry = wasmHits;
  const retryPatch = await page.evaluate(() => {
    try {
      window.WebUIEngine._getInstance().patch(
        [{ id: "region", op: "append", html: '<div id="region2" data-webui-island="missing">second</div>' }],
        null,
        true
      );
      return { threw: false, message: null };
    } catch (e) {
      return { threw: true, message: String((e && e.message) || e) };
    }
  });
  await page
    .waitForFunction(
      "!!(document.getElementById('region2') && document.getElementById('region2').getAttribute('data-webui-island-state') === 'unmapped')",
      null,
      { timeout: 15000 }
    )
    .catch(() => {});
  const retry = await page.evaluate(() => ({
    state: document.getElementById("region2")
      ? document.getElementById("region2").getAttribute("data-webui-island-state")
      : null,
    responses: window.__r31.responses.length,
  }));
  check(
    "a later region for the same island issues a fresh fetch (islandLoading cleared on rejection)",
    !retryPatch.threw &&
      retry.state === "unmapped" &&
      wasmHits - hitsBeforeRetry >= 1 &&
      retry.responses >= 2,
    retryPatch.threw
      ? retryPatch.message
      : `hits delta=${wasmHits - hitsBeforeRetry} state=${JSON.stringify(retry.state)} responses=${retry.responses}`
  );

  check("no page errors", pageErrors.length === 0, pageErrors.join("; "));

  // ---- 6. control: the harness's networkidle measure settles without an island ----
  const control = await browser.newPage();
  const controlErrors = [];
  control.on("pageerror", (e) => controlErrors.push(e.message));
  try {
    await control.goto(`${BASE}/control`, { waitUntil: "load" });
    let controlIdle = true;
    try {
      await control.waitForLoadState("networkidle", { timeout: 3000 });
    } catch (e) {
      controlIdle = false;
    }
    check(
      "control: networkidle settles on a page with no island region",
      controlIdle && controlErrors.length === 0,
      controlIdle ? controlErrors.join("; ") : "networkidle timed out without any island"
    );
  } finally {
    await control.close();
  }

  exitCode = fail === 0 ? 0 : 1;
} catch (error) {
  fail++;
  console.log(`  FAIL probe setup — ${error && error.message ? error.message : String(error)}`);
  exitCode = 1;
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}

console.log(`\nR31 island-404-fetch-pending (${BROWSER}): ${pass} passed, ${fail} failed`);
process.exit(exitCode);
