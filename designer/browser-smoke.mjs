#!/usr/bin/env node
// designer/browser-smoke.mjs — browser-level deployment smoke test.
//
// Builds (if needed) and starts the WebUISmokeTest server on :9123, loads the
// deployed page in headless Chromium via Playwright, and asserts the visual
// invariants that the CSS-layer checks can't see (real layout + runtime JS):
//   - progress fills are left-anchored in their groove (not centered)
//   - % labels sit at the track's right edge and are visible
//   - the page is self-contained (no external asset requests)
//   - no uncaught console errors / failed resource loads
// Writes a full-page screenshot to .smoke/browser.png. Exits non-zero on failure.
//
// Usage: node designer/browser-smoke.mjs
//   (self-contained: builds the server, serves on :9123, checks in headless
//    Chromium, screenshots to .smoke/browser.png, tears down. not a plugin
//    verb — headless Chromium cannot run inside the plugin sandbox.)

import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, statSync } from "node:fs";
import { randomUUID } from "node:crypto";
import http from "node:http";
import { tmpdir, homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliDecompressSync, gunzipSync } from "node:zlib";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9123;
const BASE = `http://127.0.0.1:${PORT}`;

let pass = 0;
let fail = 0;
let skip = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
// a named skip-with-reason, not a failure: the engine's degrade path is a
// DOCUMENTED contract, so a clone that has not run `plugin wasm-island` yet
// exercises it honestly — the gate reports the condition, not a red herring.
const skipWithReason = (m) => { skip++; console.log(`  SKIP ${m}`); };

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    const p = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
    let out = "";
    p.stdout?.on("data", (d) => (out += d));
    p.stderr?.on("data", (d) => (out += d));
    p.on("close", (code) => resolve({ code, out }));
  });
}


async function waitForServer(base, nonce, tries = 40) {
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

const binPath = await (async () => {
  // Build first so the binary is current.
  const built = await run("swift", ["build"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-400));
    bad("swift build");
    process.exit(1);
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  return join(shown.out.trim(), "WebUISmokeTest");
})();


console.log("=== browser smoke test ===");
console.log("starting server ...");
const nonce = randomUUID();
let server = null;
// hard teardown on every exit path (including crashes from piped output):
// the gate's own spawned server must never outlive the gate and poison
// :9123 for the next run.
process.on("exit", () => { if (server) { try { server.kill("SIGKILL"); } catch {} } });
server = spawn(binPath, [], { cwd: ROOT, stdio: ["ignore", "ignore", "ignore"], env: { ...process.env, WEBUI_SMOKE_NONCE: nonce } });
const up = await waitForServer(BASE, nonce);
if (!up) {
  bad("server did not become ready with the gate's own identity (kill any WebUISmokeTest holding :9123 and re-run)");
  process.exit(1);
}
ok("server ready");

const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
const page = await context.newPage();

const consoleErrors = [];
const failedRequests = [];
// urls whose 404 the response handler classified as the documented absent-island
// degrade path; chromium also reports those fetches as requestfailed
// (net::ERR_ABORTED), so the failed-requests check exempts the same urls.
const degradedURLs = new Set();
let expectedIsland404s = 0;
// how many times the validate artifact was fetched (the engine caches by
// name, so two mounting regions share one fetch — counted, not assumed).
let validateFetchCount = 0;
let validateFetchStatus = null;
let validateFetchDegrade = false;
// the typed island's artifact presence, for the same degrade branch.
let chartFetchDegrade = false;
// the interactive island's artifact: the fetch the W7 gate pins to the
// content-hashed `immutable` route (status + cache header + url shape).
let counterFetchStatus = null;
let counterFetchHashed = false;
let counterFetchImmutable = false;
let counterFetchURL = null;
let counterFetchDegrade = false;
page.on("console", (m) => {
  if (m.type() === "error") consoleErrors.push(m.text());
});
page.on("requestfailed", (r) => failedRequests.push(r.url()));
page.on("response", (r) => {
  const url = r.url();
  // the three smoke fixture capabilities (counter, validate, width-probe) ship
  // in one `smoke` bundle artifact; a page resolves each member name to the
  // bundle's content-hashed route, so the bundle fetch is the one that carries
  // the validate and counter answers. the per-island routes stay valid on
  // clones that still publish separate artifacts.
  const bundleArtifact = /\/__assets\/webui-smoke[.-]/i.test(url);
  if (bundleArtifact || /\/__assets\/webui-validate[.-]/i.test(url)) {
    validateFetchCount++;
    validateFetchStatus = r.status();
    // an absent artifact 404s into the engine's documented degrade path —
    // expected on a clone that has not run `plugin wasm-island`, not a
    // failed resource load. the island assertions below branch on it.
    if (r.status() === 404) { validateFetchDegrade = true; degradedURLs.add(url); }
    else if (r.status() >= 400) failedRequests.push(`${r.status()} ${url}`);
    if (!bundleArtifact) return;
  }
  if (bundleArtifact || /\/__assets\/webui-counter[.-]/i.test(url)) {
    counterFetchStatus = r.status();
    counterFetchURL = url;
    // the route the engine asks for when the page publishes `islandURLs`:
    // `/__assets/webui-<artifact>.<sha8>.wasm`, served `immutable` — the
    // bundle's hashed route for a member, the island's own for a standalone.
    counterFetchHashed = /\/__assets\/webui-(?:counter|smoke)\.[0-9a-f]{8}\.wasm$/.test(new URL(url).pathname);
    counterFetchImmutable = /immutable/i.test(r.headers()["cache-control"] ?? "");
    if (r.status() === 404) { counterFetchDegrade = true; degradedURLs.add(url); }
    else if (r.status() >= 400) failedRequests.push(`${r.status()} ${url}`);
    return;
  }
  if (/\/__assets\/webui-chart[.-]/i.test(r.url())) {
    if (r.status() === 404) { chartFetchDegrade = true; degradedURLs.add(r.url()); }
    else if (r.status() >= 400) failedRequests.push(`${r.status()} ${r.url()}`);
    return;
  }
  // an absent island artifact is the engine's documented degrade path, so its
  // 404 is counted as expected rather than a failed resource load.
  const degradedArtifact = /never-built|typed-greet|webui-(validate|width-probe|chart|counter|smoke)[.-]/i.test(r.url());
  if (r.status() >= 400 && !/favicon/i.test(r.url()) && !(r.status() === 404 && degradedArtifact)) failedRequests.push(`${r.status()} ${r.url()}`);
  if (r.status() === 404 && degradedArtifact) { expectedIsland404s++; degradedURLs.add(r.url()); }
});

// the page's websocket frames, observed by playwright from OUTSIDE the page —
// never by patching `WebSocket` inside it. a post-boot hook misses the engine's
// own onmessage assignment, and a pre-boot hook perturbs the page it measures.
const wsFrames = [];
page.on("websocket", (ws) => {
  ws.on("framesent", (f) => wsFrames.push(String(f.payload)));
});

await page.goto(BASE + "/", { waitUntil: "domcontentloaded" });
await page.waitForTimeout(600);

// 1. Progress fills left-anchored, labels at the right edge + visible.
const progress = await page.evaluate(() =>
  Array.from(document.querySelectorAll('.progress[role="progressbar"]')).map((b) => {
    const r = b.getBoundingClientRect();
    const bar = b.querySelector(".progress__bar");
    const br = bar.getBoundingClientRect();
    const label = b.querySelector(".progress__label");
    const lr = label ? label.getBoundingClientRect() : null;
    return {
      value: b.getAttribute("aria-valuenow"),
      fillX: Math.round(br.left - r.left),
      labelRightGap: lr ? Math.round(r.right - lr.right) : null,
      labelVisible: lr ? lr.width > 0 && lr.height > 0 : null,
    };
  })
);

const allLeftAnchored = progress.length > 0 && progress.every((p) => p.fillX <= 4);
if (allLeftAnchored) ok(`progress fills left-anchored (${progress.length} bars)`);
else bad(`progress fills NOT left-anchored: ${JSON.stringify(progress)}`);

const labelsRight = progress.every((p) => p.labelRightGap === null || p.labelRightGap <= 4);
if (labelsRight) ok("progress % labels anchored to track right edge");
else bad("progress % labels not at track right edge");

const labelsVisible = progress.every((p) => p.labelVisible !== false);
if (labelsVisible) ok("progress % labels visible (not clipped)");
else bad("progress % labels clipped/hidden");

// 2. Self-containment: no external http(s) asset requests.
const externalAssets = await page.evaluate(() => {
  const refs = [];
  document.querySelectorAll("link[href], script[src], img[src], source[src]").forEach((el) => {
    const v = el.getAttribute("href") || el.getAttribute("src");
    if (v && !/^data:|^blob:|^#/.test(v)) refs.push(v);
  });
  return refs.filter((v) => /^https?:/i.test(v));
});
if (externalAssets.length === 0) ok("page is self-contained (no external asset refs)");
else bad(`page references external assets: ${JSON.stringify(externalAssets)}`);

// 3. No uncaught console errors / failed resource loads.
// The WebUI runtime always attempts a WebSocket handshake for event routing;
// the smoke server has no live backend, so a ws:// 404 is expected noise.
// Filter only that; any other console error is a real failure.
const isExpectedWs = (t) => /websocket|ws:\/\//i.test(t) && /handshake|connection to|404|unexpected response/i.test(t);
const isGenericResource404 = (t) => /Failed to load resource/.test(t) && /404/.test(t);
const realErrors = consoleErrors.filter((t) =>
  !isExpectedWs(t) && !/favicon/i.test(t) && !(isGenericResource404(t) && expectedIsland404s > 0)
);
if (realErrors.length === 0) ok("no uncaught console errors (ws:// handshake noise filtered)");
else bad(`console errors: ${JSON.stringify(realErrors)}`);
const hardFailedRequests = failedRequests.filter((url) => !degradedURLs.has(url));
if (hardFailedRequests.length === 0) ok("no failed resource loads");
else bad(`failed requests: ${JSON.stringify(hardFailedRequests)}`);

// ── D19: the pruned sheet is style-identical to the full sheet ────────────
//
// the page declares its own reachability (the smoke page prunes the sheet to
// the classes its markup carries), so a browser is the only place the claim can
// be checked: every element's *computed* style — including ::before/::after —
// must be identical under the pruned shard and under the full sheet. swapping
// the link's href keeps the sheet in the same cascade position, so a difference
// here is a rule the prune wrongly dropped, not a cascade-order artefact.
//
// animations are pinned off first: a spinner mid-rotation would differ between
// two snapshots of the *same* sheet, which would fail the check for the wrong
// reason.
await page.addStyleTag({
  content: "*,*::before,*::after{animation:none!important;transition:none!important}",
});

const sheetHref = await page.evaluate(() => {
  const link = document.querySelector('link[rel="stylesheet"][href*="/__assets/css"]');
  return link ? link.getAttribute("href") : null;
});
if (sheetHref && sheetHref !== "/__assets/css") {
  ok(`page links a pruned sheet shard (${sheetHref.slice(0, 32)}…)`);
} else {
  bad(`page did not link a pruned shard (href=${sheetHref})`);
}

const snapshotStyles = () =>
  page.evaluate(() => {
    const pseudo = (el, which) => {
      const ps = getComputedStyle(el, which);
      return ["content", "display", "background-color", "border-top-color", "width", "height", "transform", "font-size"]
        .map((p) => ps.getPropertyValue(p))
        .join("|");
    };
    return Array.from(document.querySelectorAll("body, body *")).map((el) => {
      const cs = getComputedStyle(el);
      const values = [];
      for (let i = 0; i < cs.length; i++) values.push(cs.getPropertyValue(cs[i]));
      return {
        tag: `${el.tagName}${el.id ? "#" + el.id : ""}`,
        cls: typeof el.className === "string" ? el.className : "",
        style: values.join("|"),
        before: pseudo(el, "::before"),
        after: pseudo(el, "::after"),
      };
    });
  });

const rootTokens = () =>
  page.evaluate(() =>
    ["--color-primary-500", "--color-neutral-900", "--space-4", "--radius-md", "--shadow-lg", "--font-sans"]
      .map((n) => `${n}=${getComputedStyle(document.documentElement).getPropertyValue(n).trim()}`)
  );

const swapSheet = (href) =>
  page.evaluate(
    (h) =>
      new Promise((resolve) => {
        const link = document.querySelector('link[rel="stylesheet"][href*="/__assets/css"]');
        if (!link) return resolve(false);
        link.addEventListener("load", () => resolve(true), { once: true });
        link.addEventListener("error", () => resolve(false), { once: true });
        link.setAttribute("href", h);
      }),
    href
  );

const prunedStyles = await snapshotStyles();
const prunedTokens = await rootTokens();
const swapped = await swapSheet("/__assets/css");
await page.waitForTimeout(150);
const fullStyles = await snapshotStyles();
const fullTokens = await rootTokens();

if (swapped) ok("full sheet loaded in place of the pruned shard");
else bad("the full sheet did not load for the equivalence check");

if (prunedStyles.length === fullStyles.length && prunedStyles.length > 50) {
  ok(`pruned and full sheets cover the same ${prunedStyles.length} elements`);
} else {
  bad(`element count differs: pruned ${prunedStyles.length} vs full ${fullStyles.length}`);
}

const styleDiffs = [];
for (let i = 0; i < Math.min(prunedStyles.length, fullStyles.length); i++) {
  const a = prunedStyles[i];
  const b = fullStyles[i];
  if (a.style !== b.style || a.before !== b.before || a.after !== b.after) {
    styleDiffs.push(`${a.tag}.${a.cls.slice(0, 40)}`);
  }
}
if (styleDiffs.length === 0 && prunedStyles.length === fullStyles.length) {
  ok("computed styles are identical under the pruned sheet and the full sheet");
} else {
  bad(`computed styles differ on ${styleDiffs.length} element(s): ${JSON.stringify(styleDiffs.slice(0, 5))}`);
}

if (prunedTokens.join(",") === fullTokens.join(",") && !prunedTokens.every((t) => t.endsWith("="))) {
  ok("every probed :root token resolves identically under the pruned sheet");
} else {
  bad(`token probe differs: pruned ${JSON.stringify(prunedTokens)} vs full ${JSON.stringify(fullTokens)}`);
}

// restore the served sheet so the rest of the gate drives the page as a client
// receives it, not the full fallback this check swapped in.
await swapSheet(sheetHref);
await page.waitForTimeout(100);

// ── D19: brotli pre-compression, negotiated before gzip ───────────────────
//
// node's http client does not decompress, so the assertions are on real octets:
// the served br body must decode to exactly the identity body, and gzip must
// still work for a client that asks for it.
function rawGet(path, acceptEncoding) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      { host: "127.0.0.1", port: PORT, path, method: "GET", headers: { "accept-encoding": acceptEncoding } },
      (res) => {
        const chunks = [];
        res.on("data", (c) => chunks.push(c));
        res.on("end", () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks) }));
      }
    );
    req.on("error", reject);
    req.end();
  });
}

// the *build-declared* sheet is the one with pre-compressed variants: a shard
// a page declares at render time is pruned on the server, where there is no
// compressor (compression is a build step). so the byte-level claims are made
// against `/__assets/css` — the full sheet the build compressed — and the
// page's own shard is checked separately for its cache/type contract.
if (sheetHref && sheetHref !== "/__assets/css") {
  const own = await rawGet(sheetHref, "identity");
  if (own.status === 200 && own.headers["cache-control"]?.includes("immutable") &&
      own.headers["content-type"] === "text/css; charset=utf-8") {
    ok(`page shard is served immutable as css (${own.body.length} bytes)`);
  } else {
    bad(`page shard contract wrong: ${own.status} ${own.headers["cache-control"]} ${own.headers["content-type"]}`);
  }

  const identity = await rawGet("/__assets/css", "identity");
  const gzip = await rawGet("/__assets/css", "gzip");
  const br = await rawGet("/__assets/css", "br, gzip");

  if (identity.status === 200 && !identity.headers["content-encoding"]) {
    ok("sheet identity variant carries no Content-Encoding");
  } else {
    bad(`sheet identity variant: ${identity.status} ${identity.headers["content-encoding"]}`);
  }
  if (gzip.headers["content-encoding"] === "gzip" && gunzipSync(gzip.body).equals(identity.body)) {
    ok(`gzip still works: ${gzip.body.length} bytes decode to the ${identity.body.length}-byte sheet`);
  } else {
    bad(`gzip variant wrong: ${gzip.headers["content-encoding"]} ${gzip.body.length} bytes`);
  }
  if (br.headers["content-encoding"] === "br" && brotliDecompressSync(br.body).equals(identity.body)) {
    ok(`br decodes to the same sheet (${br.body.length} bytes vs ${gzip.body.length} gzip)`);
  } else {
    bad(`br variant wrong: ${br.headers["content-encoding"]} ${br.body.length} bytes`);
  }
  if (br.body.length < gzip.body.length) ok("br is smaller than gzip for the sheet");
  else bad(`br (${br.body.length}) is not smaller than gzip (${gzip.body.length})`);
  if ((br.headers["vary"] || "").includes("Accept-Encoding")) ok("Vary: Accept-Encoding on the sheet");
  else bad(`missing Vary on the sheet: ${br.headers["vary"]}`);

  const engineIdentity = await rawGet("/ui/webui-engine.js", "identity");
  const engineBr = await rawGet("/ui/webui-engine.js", "br");
  if (engineBr.headers["content-encoding"] === "br" && brotliDecompressSync(engineBr.body).equals(engineIdentity.body)) {
    ok(`engine br decodes to the served engine (${engineBr.body.length} bytes)`);
  } else {
    bad(`engine br variant wrong: ${engineBr.headers["content-encoding"]} ${engineBr.body.length} bytes`);
  }
}

// Screenshot for visual reference.
const shotDir = join(ROOT, ".smoke");
await page.screenshot({ path: join(shotDir, "browser.png"), fullPage: true });
console.log(`  screenshot -> ${join(shotDir, "browser.png")}`);

// 4. Optimistic path in a real browser. + twice (server-confirmed) takes the
// counter to 2. then prove the optimistic layer deterministically:
//   (a) a click patches the DOM to the predicted value in the same
//       synchronous turn — before any server round-trip can land,
//   (b) an unconfirmed optimistic patch rolls back to last-known-good after
//       the settle window (drive the patcher directly, no live traffic).
await page.click('[data-testid="btn-inc"]');
await page.waitForTimeout(150);
await page.click('[data-testid="btn-inc"]');
await page.waitForTimeout(150);
const readCounter = () => page.evaluate(() => document.querySelector('[data-testid="counter-value"]')?.textContent.trim() ?? "");
let counterText = await readCounter();
if (counterText === "2") ok("counter confirmed to 2 via real WS round-trips");
else bad(`counter did not reach 2: ${JSON.stringify(counterText)}`);

const sameTurn = await page.evaluate(() => {
  document.querySelector('[data-testid="btn-reset"]').click();
  const immediately = document.querySelector('[data-testid="counter-value"]').textContent.trim();
  return { immediately };
});
if (sameTurn.immediately === "0") ok("click patched DOM to the predicted 0 in the same synchronous turn (before any server confirmation)");
else bad(`same-turn read was not the prediction: ${JSON.stringify(sameTurn)}`);

await page.waitForTimeout(200);
// a default patch rides a view transition when the engine allows one, so its DOM
// write lands inside the transition callback — a frame later, not in the calling
// turn (webui-engine.js `wantsTransition`). every other same-turn read in this
// gate asserts that precondition first: the reduced-motion probe at #6 emulates
// it, the policy probes pass `transition: false` or an off-region. this one did
// not, so it read the *pre-patch* value on a host with Reduce Motion disabled
// and passed only where the ambient OS setting happened to make the patch
// synchronous. assert both paths explicitly instead of inheriting whichever one
// the machine picks.
const chamberPatch = await page.evaluate((runName) => {
  const inst = window[runName]._getInstance();
  // the region's real (minted) id is the patch target; the hook stays beside it
  // so a later read names the same element the render shipped.
  const counterID = document.querySelector('[data-testid="counter-value"]').id;
  const frag = (n, extra) => Object.assign({
    id: counterID,
    html: `<div id="${counterID}" data-testid="counter-value" class="counter-value" role="status"><span>${n}</span></div>`,
  }, extra);
  // (a) the synchronous path, named rather than inherited
  inst.patch([frag(9, { transition: false })]);
  const immediate = document.querySelector('[data-testid="counter-value"]').textContent.trim();
  return { immediate };
}, "WebUIEngine");
if (chamberPatch.immediate === "9") ok("runtime applies an authoritative fragment patch (counter -> 9, synchronous path)");
else bad(`chamber patch failed: ${JSON.stringify(chamberPatch)}`);

// (b) the transition path: emitted with no refusal, it must land too — in the
// transition callback where the engine allows one, synchronously otherwise.
const chamberDeferred = await page.evaluate(async (runName) => {
  const inst = window[runName]._getInstance();
  const counterID = document.querySelector('[data-testid="counter-value"]').id;
  inst.patch([{
    id: counterID,
    html: `<div id="${counterID}" data-testid="counter-value" class="counter-value" role="status"><span>11</span></div>`,
  }]);
  const read = () => document.querySelector('[data-testid="counter-value"]').textContent.trim();
  const first = read();
  for (let i = 0; i < 90 && read() !== "11"; i++) {
    await new Promise((r) => requestAnimationFrame(r));
  }
  return { first, settled: read() };
}, "WebUIEngine");
if (chamberDeferred.settled === "11") ok("a default patch lands too (transition path)");
else bad(`default patch never landed: ${JSON.stringify(chamberDeferred)}`);

// 5. Save/restore hardening: a scrollable element inside a patched fragment
// keeps its scroll position across a replacement that leaves its inner html
// unchanged. the kernel's restoreInputStateIn re-applies a scroller's offset
// only while the server's new inner html matches the captured one — a changed
// fragment starts at the top by contract (fragment-restore-probe.mjs §12 pins
// both directions). the patch carries transition:false so the replace and its
// restore run in the calling turn, like the policy probes above.
const scrollProbe = await page.evaluate((runName) => {
  const holder = document.createElement("div");
  holder.id = "scroll-probe";
  holder.style.cssText = "overflow:auto;height:40px;width:200px;";
  const inner = '<div style="height:200px">a<br>b<br>c</div>';
  holder.innerHTML = inner;
  document.body.appendChild(holder);
  holder.scrollTop = 30;
  const before = holder.scrollTop;
  const inst = window[runName]._getInstance();
  const root = 'id="scroll-probe" style="overflow:auto;height:40px;width:200px"';
  inst.patch([{ id: "scroll-probe", html: `<div ${root}>${inner}</div>`, transition: false }]);
  const after = document.getElementById("scroll-probe").scrollTop;
  inst.patch([{ id: "scroll-probe", html: `<div ${root}><div style="height:200px">x<br>y<br>z</div></div>`, transition: false }]);
  const afterChange = document.getElementById("scroll-probe").scrollTop;
  document.getElementById("scroll-probe").remove();
  return { before, after, afterChange };
}, "WebUIEngine");
if (scrollProbe.before === 30 && scrollProbe.after === 30) ok("scroll position survives a fragment patch");
else bad(`scroll not preserved across patch: ${JSON.stringify(scrollProbe)}`);
if (scrollProbe.afterChange === 0) ok("a changed fragment starts at the top (scroll is not inherited across a content change)");
else bad(`scroll was inherited across a content change: ${JSON.stringify(scrollProbe)}`);

// 6. SVG event routing (SVG-safe runtime walk + targetId dispatch): the
// standalone inline `<svg>` control carries `data-component-id` +
// `data-event="click"`, so clicking it must route over the websocket to the
// server-owned tap counter and patch the `smoke-svg-out` readout. the chart
// beside it is a client-local island now (probed below), so this is the
// independent witness that SVG clicks still cross the wire.
const readSVGOut = () => page.evaluate(() => document.querySelector('[data-testid="smoke-svg-out"]')?.textContent.trim() ?? null);
const svgControl = await page.$('[data-testid="smoke-svg-control"]');
if (svgControl) {
	const framesBeforeSVG = wsFrames.length;
	await svgControl.click();
	let svgOut = null;
	for (let i = 0; i < 40; i++) {
		await page.waitForTimeout(50);
		svgOut = await readSVGOut();
		if (svgOut === "1") break;
	}
	const svgFrames = wsFrames.slice(framesBeforeSVG).filter((f) => !/"type"\s*:\s*"ping"/.test(f));
	if (svgOut === "1" && svgFrames.length >= 1) {
		ok("inline svg control click → WS frame → server patch (SVG routing intact)");
	} else if (svgOut === "1") {
		bad("inline svg control click patched the readout but sent no websocket frame");
	} else {
		bad(`inline svg control click did not patch the readout: ${JSON.stringify({ svgOut, frames: svgFrames.slice(0, 3) })}`);
	}
} else {
	bad('inline svg control [data-testid="smoke-svg-control"] not found in DOM');
}

// 6b. Capability islands (engine mode only): a declared validate island mounts
// from the lazily fetched wasm module (same Swift, no round trip); an absent
// capability degrades to unmapped while the page stays fully interactive.
await page.waitForSelector('[data-webui-island="validate"][data-webui-island-state]', { timeout: 15000 }).catch(() => {});
await page.waitForTimeout(200);
const islandState = await page.evaluate(() => ({
  validate: document.querySelector('[data-webui-island="validate"]')?.getAttribute("data-webui-island-state") ?? null,
  never: document.querySelector('[data-webui-island="never-built"]')?.getAttribute("data-webui-island-state") ?? null,
  text: document.querySelector('[data-webui-island="validate"]')?.textContent ?? "",
}));
if (islandState.validate === "mounted" && islandState.text.includes("at least 4 characters")) {
  ok(`validate island mounted from lazy wasm (${islandState.text.trim()})`);
} else if (validateFetchDegrade && islandState.validate === "unmapped") {
  skipWithReason("validate island DEGRADED to the server-rendered page (artifact absent — run `plugin wasm-island` to exercise the mounted path)");
} else {
  bad(`validate island not mounted: ${JSON.stringify(islandState)}`);
}
if (islandState.never === "unmapped") ok("absent capability island degrades to unmapped (page stays server-rendered)");
else bad(`degrade island state: ${JSON.stringify(islandState.never)}`);
await page.fill('[data-island-input]', "hello@example.com");
await page.waitForTimeout(350);
const islandAfter = await page.evaluate(() => document.querySelector('[data-webui-island="validate"]')?.textContent ?? "");
if (islandAfter.includes("valid")) ok("island re-validated on input from the module (no round trip)");
else if (validateFetchDegrade && islandAfter.trim() === "") skipWithReason("island re-validation needs the mounted module — the degrade path keeps the server-rendered region (artifact absent)");
else bad(`island did not re-validate: ${JSON.stringify(islandAfter)}`);

// 6b-bis. typed capability islands (W3.6): a region declared through
// `IslandView` wires its own capability — `WebUIDocument` folds the name
// into the emitted config and the engine's lazy fetch mounts exactly ONE
// fetch of the validate artifact for BOTH regions (the module cache is
// shared, counted not assumed). a typed capability with no artifact degrades
// to the region's server-rendered fallback (`unmapped`, fallback text intact)
// while the rest of the page stays fully interactive.
const typed = await page.evaluate(() => {
  const mount = (testid, name) => {
    const el = document.querySelector(`[data-testid="${testid}"] [data-webui-island="${name}"]`);
    return el ? { state: el.getAttribute("data-webui-island-state"), text: el.textContent } : null;
  };
  return {
    typedRegion: mount("island-typed", "validate"),
    greetRegion: mount("island-greet", "typed-greet"),
    granted: document.querySelector('meta[name="webui-config"]')?.getAttribute("content") ?? "",
  };
});
if (typed.typedRegion && typed.typedRegion.state === "mounted" && typed.typedRegion.text.trim() === "valid") {
  ok("typed IslandView<SmokeValidateIsland> mounts the existing artifact and renders its region");
} else if (validateFetchDegrade && typed.typedRegion && typed.typedRegion.state === "unmapped" && typed.typedRegion.text.trim() === "valid") {
  skipWithReason("typed validate region DEGRADED to its server-rendered fallback (byte-identical by contract — artifact absent)");
} else {
  bad(`typed validate region: ${JSON.stringify(typed.typedRegion)}`);
}
if (validateFetchCount === 1 && validateFetchStatus === 200) {
  ok(`validate wasm artifact fetched exactly ONCE (${validateFetchStatus}) though both regions mount from it`);
} else if (validateFetchDegrade) {
  skipWithReason(`validate artifact fetches: ${validateFetchCount} (status ${validateFetchStatus}) — the mounted-path pin (exactly 1 × 200) does not apply while the artifact is absent`);
} else {
  bad(`validate artifact fetches: ${validateFetchCount} (status ${validateFetchStatus}) — expected exactly 1 × 200`);
}
if (typed.greetRegion && typed.greetRegion.state === "unmapped" && typed.greetRegion.text.trim() === "hello, world")
  ok("typed region with no artifact degrades to its server-rendered fallback (unmapped, fallback text intact)");
else bad(`typed degrade region: ${JSON.stringify(typed.greetRegion)}`);
if (typed.granted.includes("typed-greet") && typed.granted.includes("validate"))
  ok("the emitted webui-config grants the declared capabilities (declaration is the wiring)");
else bad(`webui-config capabilities: ${JSON.stringify(typed.granted)}`);

// 6b-ter. the resizable island (wasm-applogic-improve): the region mounts
// from the width-probe artifact at the measured container width, re-renders
// when the viewport resizes (the engine's ResizeObserver loop, coalesced),
// leaves a non-flagged region untouched, and survives a fragment patch that
// replaces its wrapper (refreshIslandRegions) — staying mounted at the
// current width instead of regressing to the server fallback.
const readProbe = () => page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-width"] [data-webui-island="width-probe"]');
  const inner = el ? el.querySelector("[data-probe-width]") : null;
  return el ? {
    state: el.getAttribute("data-webui-island-state") ?? null,
    probe: inner ? inner.getAttribute("data-probe-width") : null,
    text: inner ? inner.textContent : (el.textContent ?? ""),
  } : null;
});
await page.waitForSelector('[data-testid="island-width"] [data-webui-island-state]', { timeout: 15000 }).catch(() => {});
await page.waitForTimeout(300);
const probeInitial = await readProbe();
if (probeInitial && probeInitial.state === "mounted" && probeInitial.probe !== "nil" && Number(probeInitial.probe) > 0) {
  ok(`resizable island mounted at the measured width (${probeInitial.probe}px)`);
} else if (validateFetchDegrade && probeInitial && probeInitial.state === "unmapped" && probeInitial.probe === "nil") {
  skipWithReason("resizable island DEGRADED to the server-rendered fallback (width-probe artifact absent — run `plugin wasm-island --product WebUIWidthProbeIsland`)");
} else {
  bad(`resizable island did not mount at a measured width: ${JSON.stringify(probeInitial)}`);
}

// tag a non-flagged region so the resize loop's blast radius is measurable:
// it must be the SAME node afterwards (never re-rendered).
await page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-typed"] [data-webui-island="validate"]');
  if (el) el.__untouchedTag = "keep";
});
const beforeResizeWidth = probeInitial?.probe;
await page.setViewportSize({ width: 760, height: 900 });
await page.waitForTimeout(500);
const probeResized = await readProbe();
const nonFlaggedAfterResize = await page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-typed"] [data-webui-island="validate"]');
  return el ? { sameNode: el.__untouchedTag === "keep", state: el.getAttribute("data-webui-island-state") } : null;
});
if (probeInitial && probeResized && probeResized.state === "mounted" &&
    probeResized.probe !== beforeResizeWidth && Number(probeResized.probe) > 0) {
  ok(`resizable island re-rendered on viewport resize (${beforeResizeWidth}px -> ${probeResized.probe}px)`);
} else if (validateFetchDegrade && probeInitial?.state === "unmapped") {
  skipWithReason("resize re-render needs the mounted module — the degrade path keeps the server-rendered region");
} else {
  bad(`resizable island did not follow the resize: ${JSON.stringify({ before: probeInitial, after: probeResized })}`);
}
// the assertion separates "the node was replaced" (the actual bug this probe
// exists to catch) from "the region is unmapped", which is the documented
// degrade path when the validate artifact is absent — the neighbouring probes
// all tolerate it, and reporting it as "touched" sent the reader hunting a
// resize-loop bug that did not exist.
if (!nonFlaggedAfterResize) {
  bad("resize probe lost the non-flagged region entirely");
} else if (!nonFlaggedAfterResize.sameNode) {
  bad(`resize loop re-rendered a non-flagged region (node replaced): ${JSON.stringify(nonFlaggedAfterResize)}`);
} else if (nonFlaggedAfterResize.state === "mounted") {
  ok("non-resizable island region untouched by the resize loop (same node, still mounted)");
} else if (validateFetchDegrade && nonFlaggedAfterResize.state === "unmapped") {
  ok("non-resizable island region untouched by the resize loop (same node; unmapped — validate artifact absent)");
} else {
  bad(`non-flagged region left in an unexpected state: ${JSON.stringify(nonFlaggedAfterResize)}`);
}
await page.setViewportSize({ width: 1280, height: 900 });
await page.waitForTimeout(500);

// same-width settle: the memoized width makes the observer a no-op, so the
// region node survives (identity tag) and its marker holds.
const stableA = await page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-width"] [data-webui-island="width-probe"]');
  if (!el) return null;
  el.__stableTag = "keep";
  const inner = el.querySelector("[data-probe-width]");
  return inner ? inner.getAttribute("data-probe-width") : null;
});
await page.waitForTimeout(400);
const stableB = await page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-width"] [data-webui-island="width-probe"]');
  if (!el) return null;
  const inner = el.querySelector("[data-probe-width]");
  return { width: inner ? inner.getAttribute("data-probe-width") : null, sameNode: el.__stableTag === "keep" };
});
if (stableA && stableB && stableB.width === stableA && stableB.sameNode) {
  ok("same-width settle does not re-render the resizable island (width memo holds)");
} else if (validateFetchDegrade && probeInitial?.state === "unmapped") {
  skipWithReason("width-memo assertion needs the mounted module (artifact absent)");
} else {
  bad(`same-width settle re-rendered or lost the region: ${JSON.stringify({ stableA, stableB })}`);
}

// the patch path: the Re-render control replaces the region wrapper over the
// websocket; the engine must re-mount from the cached module at the CURRENT
// width, not leave the server fallback (`probe="nil"`).
await page.click('[data-testid="btn-island-rerender"]');
await page.waitForTimeout(700);
const probePatched = await readProbe();
if (probeInitial && probePatched && probePatched.state === "mounted" &&
    probePatched.probe !== "nil" && Number(probePatched.probe) > 0) {
  ok(`patched island region re-mounted from the cached module at the current width (${probePatched.probe}px)`);
} else if (validateFetchDegrade && probeInitial?.state === "unmapped") {
  skipWithReason("patch re-mount needs the mounted module — the degrade path keeps the server-rendered fallback");
} else {
  bad(`patched island region not re-mounted: ${JSON.stringify(probePatched)}`);
}

// 6b-quater. the typed island (arc b): the args attribute is a base64 binary
// frame (`{"frame":"…"}`), not a json input object — the engine passes it
// through untouched and the module decodes typed bytes. the chart region
// mounts at the measured width, re-renders on resize like any flagged region,
// and its output survives the fragment sanitizer.
const readChart = () => page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-chart"] [data-webui-island="chart"]');
  const inner = el ? el.querySelector("[data-chart-width]") : null;
  return el ? {
    state: el.getAttribute("data-webui-island-state") ?? null,
    width: inner ? inner.getAttribute("data-chart-width") : null,
    // only the bars; a hover tip is also a <rect>, inside .chart__tip
    bars: el.querySelectorAll("rect.chart__bar").length,
    scripts: el.querySelectorAll("script").length,
    args: el.getAttribute("data-webui-args") ?? null,
  } : null;
});
await page.waitForSelector('[data-testid="island-chart"] [data-webui-island-state]', { timeout: 15000 }).catch(() => {});
await page.waitForTimeout(300);
const chartInitial = await readChart();
if (chartInitial && chartInitial.state === "mounted" &&
    Number(chartInitial.width) > 0 && chartInitial.bars === 5 && chartInitial.scripts === 0) {
  ok(`typed island mounted from a binary frame at the measured width (${chartInitial.width}px, ${chartInitial.bars} bars, sanitized)`);
} else if (chartFetchDegrade && chartInitial && chartInitial.state === "unmapped") {
  skipWithReason("typed island DEGRADED to the server-rendered fallback (chart artifact absent — run `plugin wasm-island --product WebUIChartIsland`)");
} else {
  bad(`typed island did not mount: ${JSON.stringify(chartInitial)}`);
}
if (chartInitial && chartInitial.args && chartInitial.args.indexOf('{"frame":"V1VJ') === 0) {
  ok("typed region args carry a versioned frame (magic WUI1, base64 armor)");
} else if (chartInitial) {
  bad(`typed region args are not a frame: ${chartInitial.args}`);
}

await page.setViewportSize({ width: 700, height: 900 });
await page.waitForTimeout(500);
const chartResized = await readChart();
if (chartInitial && chartResized && chartResized.state === "mounted" &&
    chartResized.width !== chartInitial.width && chartResized.bars === 5) {
  ok(`typed island re-rendered on resize (${chartInitial.width}px -> ${chartResized.width}px)`);
} else if (chartFetchDegrade && chartInitial?.state === "unmapped") {
  skipWithReason("typed resize re-render needs the mounted module (artifact absent)");
} else {
  bad(`typed island did not follow the resize: ${JSON.stringify({ before: chartInitial, after: chartResized })}`);
}
await page.setViewportSize({ width: 1280, height: 900 });
await page.waitForTimeout(500);

// 6b-quater-bis. the chart island is interactive as well as resizable: a bar
// click reduces the selected category inside the artifact and patches the
// region with NO websocket frame. the frame window is the click -> DOM update
// interval, pings filtered, exactly as the counter probe below measures it.
const readChartSelection = () => page.evaluate(() => {
  const region = document.querySelector('[data-testid="island-chart"] [data-webui-island="chart"]');
  let bar = null;
  let selected = false;
  let width = null;
  if (region) {
    bar = region.querySelector("rect.chart__bar");
    selected = !!region.querySelector(".chart__selection");
    const marker = region.querySelector("[data-chart-width]");
    width = marker ? marker.getAttribute("data-chart-width") : null;
  }
  return region ? {
    state: region.getAttribute("data-webui-island-state") ?? null,
    selected,
    action: bar ? bar.getAttribute("data-island-action") : null,
    width,
  } : null;
});
await page.waitForTimeout(300);
const chartBeforeClick = await readChartSelection();
if (chartBeforeClick && chartBeforeClick.state === "mounted" &&
    chartBeforeClick.action && chartBeforeClick.action.startsWith("chart-select~") &&
    !chartBeforeClick.selected) {
  ok(`chart island bars carry their local category action (${chartBeforeClick.action}, no selection yet)`);
} else if (chartFetchDegrade && chartBeforeClick && chartBeforeClick.state === "unmapped") {
  skipWithReason("chart bar-click selection needs the mounted module (artifact absent — run `plugin wasm-island --product WebUIChartIsland`)");
} else {
  bad(`chart island did not expose a selectable bar: ${JSON.stringify(chartBeforeClick)}`);
}

// a bar's centre is covered by the selection line once it is selected (the
// line is painted last), and a real user clicks the bar's body, not its 1px
// centre. click near the leading edge so the bar itself receives the event.
const clickFirstChartBar = async () => {
  await page.locator('[data-testid="island-chart"] rect.chart__bar').first().click({ position: { x: 8, y: 20 } });
};
const framesBeforeChartClick = wsFrames.length;
await clickFirstChartBar();
let chartAfterClick = chartBeforeClick;
for (let i = 0; i < 40; i++) {
  await page.waitForTimeout(50);
  chartAfterClick = await readChartSelection();
  if (chartAfterClick && chartAfterClick.selected) break;
}
if (chartBeforeClick && chartAfterClick && chartAfterClick.state === "mounted" && chartAfterClick.selected) {
  ok(`chart bar click painted .chart__selection locally (zero websocket, width ${chartAfterClick.width}px)`);
} else if (chartFetchDegrade && chartBeforeClick?.state === "unmapped") {
  skipWithReason("chart local selection needs the mounted module (artifact absent)");
} else {
  bad(`chart bar click did not select locally: ${JSON.stringify({ before: chartBeforeClick, after: chartAfterClick })}`);
}
let chartFramesInWindow = wsFrames.slice(framesBeforeChartClick)
  .filter((f) => !/"type"\s*:\s*"ping"/.test(f));
if (chartBeforeClick && chartAfterClick && chartAfterClick.selected && chartFramesInWindow.length === 0) {
  ok("chart bar click sent 0 websocket frames (window: click -> selected DOM)");
} else if (chartBeforeClick?.state === "unmapped") {
  skipWithReason("chart zero-frame assertion needs the mounted module");
} else {
  bad(`chart bar click sent ${chartFramesInWindow.length} websocket frame(s): ${JSON.stringify(chartFramesInWindow.slice(0, 3))}`);
}

// a second click on the same bar toggles the selection off, still locally.
const framesBeforeChartDeselect = wsFrames.length;
await clickFirstChartBar();
let chartAfterDeselect = chartAfterClick;
for (let i = 0; i < 40; i++) {
  await page.waitForTimeout(50);
  chartAfterDeselect = await readChartSelection();
  if (chartAfterDeselect && !chartAfterDeselect.selected) break;
}
if (chartAfterClick && chartAfterDeselect && chartAfterDeselect.state === "mounted" && !chartAfterDeselect.selected) {
  ok("a repeat chart bar click cleared .chart__selection locally");
} else if (chartBeforeClick?.state === "unmapped") {
  skipWithReason("chart deselect needs the mounted module");
} else {
  bad(`chart bar click did not toggle off: ${JSON.stringify({ before: chartAfterClick, after: chartAfterDeselect })}`);
}
const chartFramesAfterDeselect = wsFrames.slice(framesBeforeChartDeselect)
  .filter((f) => !/"type"\s*:\s*"ping"/.test(f));
if (chartAfterDeselect && !chartAfterDeselect.selected && chartFramesAfterDeselect.length === 0) {
  ok("chart deselect sent 0 websocket frames");
} else if (chartBeforeClick?.state === "unmapped") {
  skipWithReason("chart deselect zero-frame assertion needs the mounted module");
} else {
  bad(`chart deselect sent ${chartFramesAfterDeselect.length} websocket frame(s): ${JSON.stringify(chartFramesAfterDeselect.slice(0, 3))}`);
}

// 6b-quater-ter. the default-mounted chart island (W2-2): a plain
// `Chart(...)` in the smoke page mounts the same resizable chart island —
// `[data-testid="smoke-chart-anchor"]` carries a `[data-webui-island="chart"]`
// region with a WUI1 v2 frame, re-renders at the measured container width, and
// selects a bar locally with 0 websocket frames.
const readSmokeChart = () => page.evaluate(() => {
  const anchor = document.querySelector('[data-testid="smoke-chart-anchor"]');
  const el = anchor ? anchor.querySelector('[data-webui-island="chart"]') : null;
  if (!el) return null;
  const marker = el.querySelector("[data-chart-width]");
  const bar = el.querySelector("rect.chart__bar");
  return {
    state: el.getAttribute("data-webui-island-state") ?? null,
    width: marker ? marker.getAttribute("data-chart-width") : null,
    bars: el.querySelectorAll("rect.chart__bar").length,
    selected: !!el.querySelector(".chart__selection"),
    action: bar ? bar.getAttribute("data-island-action") : null,
    args: el.getAttribute("data-webui-args") ?? null,
  };
});
await page.waitForSelector('[data-testid="smoke-chart-anchor"] [data-webui-island-state]', { timeout: 15000 }).catch(() => {});
await page.waitForTimeout(300);
const smokeChartInitial = await readSmokeChart();
if (smokeChartInitial && smokeChartInitial.state === "mounted" &&
    Number(smokeChartInitial.width) > 0 && smokeChartInitial.bars === 6 &&
    smokeChartInitial.args && smokeChartInitial.args.indexOf('{"frame":"V1VJ') === 0) {
  ok(`default Chart(...) mounted as the resizable chart island (${smokeChartInitial.width}px, ${smokeChartInitial.bars} bars, WUI1 v2 frame)`);
} else if (chartFetchDegrade && smokeChartInitial && smokeChartInitial.state === "unmapped") {
  skipWithReason("default Chart island DEGRADED to its server fallback (chart artifact absent)");
} else {
  bad(`default Chart did not mount as the chart island: ${JSON.stringify(smokeChartInitial)}`);
}

await page.setViewportSize({ width: 700, height: 900 });
await page.waitForTimeout(500);
const smokeChartResized = await readSmokeChart();
if (smokeChartInitial && smokeChartResized && smokeChartResized.state === "mounted" &&
    smokeChartResized.width !== smokeChartInitial.width && smokeChartResized.bars === 6) {
  ok(`default chart island re-rendered on resize (${smokeChartInitial.width}px -> ${smokeChartResized.width}px)`);
} else if (chartFetchDegrade && smokeChartInitial?.state === "unmapped") {
  skipWithReason("default chart island resize needs the mounted module");
} else {
  bad(`default chart island did not follow the resize: ${JSON.stringify({ before: smokeChartInitial, after: smokeChartResized })}`);
}
await page.setViewportSize({ width: 1280, height: 900 });
await page.waitForTimeout(500);

const smokeChartBefore = await readSmokeChart();
if (smokeChartBefore && smokeChartBefore.state === "mounted" &&
    smokeChartBefore.action && smokeChartBefore.action.startsWith("chart-select~x~") && !smokeChartBefore.selected) {
  ok(`default chart island bars carry their local category action (${smokeChartBefore.action}, no selection yet)`);
} else if (chartFetchDegrade && smokeChartBefore && smokeChartBefore.state === "unmapped") {
  skipWithReason("default chart local selection needs the mounted module");
} else {
  bad(`default chart island did not expose a selectable bar: ${JSON.stringify(smokeChartBefore)}`);
}

const smokeFramesBefore = wsFrames.length;
await page.locator('[data-testid="smoke-chart-anchor"] rect.chart__bar').first().click({ position: { x: 8, y: 20 } });
let smokeChartAfter = smokeChartBefore;
for (let i = 0; i < 40; i++) {
  await page.waitForTimeout(50);
  smokeChartAfter = await readSmokeChart();
  if (smokeChartAfter && smokeChartAfter.selected) break;
}
if (smokeChartBefore && smokeChartAfter && smokeChartAfter.state === "mounted" && smokeChartAfter.selected) {
  ok(`default chart bar click painted .chart__selection locally (zero websocket, width ${smokeChartAfter.width}px)`);
} else if (chartFetchDegrade && smokeChartBefore?.state === "unmapped") {
  skipWithReason("default chart local selection needs the mounted module");
} else {
  bad(`default chart bar click did not select locally: ${JSON.stringify({ before: smokeChartBefore, after: smokeChartAfter })}`);
}
const smokeFramesInWindow = wsFrames.slice(smokeFramesBefore)
  .filter((f) => !/"type"\s*:\s*"ping"/.test(f));
if (smokeChartBefore && smokeChartAfter && smokeChartAfter.selected && smokeFramesInWindow.length === 0) {
  ok("default chart bar click sent 0 websocket frames (window: click -> selected DOM)");
} else if (smokeChartBefore?.state === "unmapped") {
  skipWithReason("default chart zero-frame assertion needs the mounted module");
} else {
  bad(`default chart bar click sent ${smokeFramesInWindow.length} websocket frame(s): ${JSON.stringify(smokeFramesInWindow.slice(0, 3))}`);
}

// 6b-quinquies. the interactive island (W7): a click on the region's
// `[data-island-action]` control reduces its state inside the artifact and
// patches the region — NO websocket frame. the frames are observed from
// outside the page by the websocket hook registered above (before `goto`), and
// the assertion is scoped to the window between the click and the DOM update:
// the page's own socket exists for the other probes, and its 30 s ping is the
// only other frame it ever sends — filtered by name, so a heartbeat cannot
// mask or fail a click frame.
const readIslandCounter = () => page.evaluate(() => {
  const el = document.querySelector('[data-testid="island-counter"] [data-webui-island="counter"]');
  const msg = el ? el.querySelector(".island__msg") : null;
  const control = el ? el.querySelector("[data-island-action]") : null;
  return el ? {
    state: el.getAttribute("data-webui-island-state") ?? null,
    text: msg ? msg.textContent : null,
    action: control ? control.getAttribute("data-island-action") : null,
    componentIds: el.querySelectorAll("[data-component-id]").length,
  } : null;
});
await page.waitForSelector('[data-testid="island-counter"] [data-webui-island-state]', { timeout: 15000 }).catch(() => {});
await page.waitForTimeout(300);
const counterBefore = await readIslandCounter();
if (counterBefore && counterBefore.state === "mounted" &&
    counterBefore.text === "count 0" && counterBefore.action === "counter~increment") {
  ok(`interactive island mounted with its local action control (${counterBefore.text}, ${counterBefore.action})`);
} else if (counterFetchDegrade && counterBefore && counterBefore.state === "unmapped") {
  skipWithReason("interactive island DEGRADED to the server-rendered fallback (counter artifact absent — run `plugin wasm-island --all`)");
} else {
  bad(`interactive island did not mount: ${JSON.stringify(counterBefore)}`);
}
if (counterBefore && counterBefore.componentIds === 0) {
  ok("interactive island control carries no data-component-id (the 27-component pin cannot move)");
} else if (counterBefore) {
  bad(`interactive island minted a routed component: ${JSON.stringify(counterBefore)}`);
}

const framesBeforeClick = wsFrames.length;
await page.click('[data-testid="island-counter"] [data-island-action="counter~increment"]');
let counterAfter = counterBefore;
for (let i = 0; i < 40; i++) {
  await page.waitForTimeout(50);
  counterAfter = await readIslandCounter();
  if (counterAfter && counterBefore && counterAfter.text !== counterBefore.text) break;
}
const framesInWindow = wsFrames.slice(framesBeforeClick)
  .filter((f) => !/"type"\s*:\s*"ping"/.test(f));
if (counterBefore && counterAfter && counterAfter.state === "mounted" && counterAfter.text === "count 1") {
  ok(`click reduced the island's local state and patched the DOM (${counterBefore.text} -> ${counterAfter.text})`);
} else if (counterFetchDegrade && counterBefore?.state === "unmapped") {
  skipWithReason("interactive-island increment needs the mounted module — the degrade path keeps the server-rendered fallback (artifact absent)");
} else {
  bad(`interactive island did not increment locally: ${JSON.stringify({ before: counterBefore, after: counterAfter })}`);
}
if (framesInWindow.length === 0) {
  ok(`interactive island click sent 0 websocket frames (window: click -> DOM update; ${wsFrames.length} frame(s) total on the page, pings excluded)`);
} else {
  bad(`interactive island click sent ${framesInWindow.length} websocket frame(s): ${JSON.stringify(framesInWindow.slice(0, 3))}`);
}
if (counterFetchStatus === 200 && counterFetchHashed && counterFetchImmutable) {
  ok(`counter artifact served 200 immutable from the content-hashed url (${counterFetchURL})`);
} else if (counterFetchDegrade) {
  skipWithReason("counter artifact fetch degraded (run `plugin wasm-island --all` to exercise the immutable route)");
} else {
  bad(`counter artifact fetch was not 200 immutable hashed: ${JSON.stringify({ status: counterFetchStatus, hashed: counterFetchHashed, immutable: counterFetchImmutable, url: counterFetchURL })}`);
}

// 6c. Progressive capability (p4, engine mode): offline shell service worker
// registers from the declared capability, claims, and controls a reload; view
// transitions API is present and the reduced-motion guard keeps patches fast.
await page.waitForTimeout(600);
const swState = await page.evaluate(async () => {
  if (!('serviceWorker' in navigator)) { return { supported: false }; }
  const reg = await navigator.serviceWorker.getRegistration();
  return { supported: true, registered: !!reg, active: !!(reg && reg.active) };
});
if (!swState.supported) ok("service worker not supported here (offline shell skipped cleanly)");
else if (swState.registered && swState.active) ok("offline shell service worker registered + active");
else bad(`service worker state: ${JSON.stringify(swState)}`);
await page.reload({ waitUntil: "domcontentloaded" });
await page.waitForTimeout(500);
const controlled = await page.evaluate(() => !!navigator.serviceWorker.controller);
if (controlled) ok("reloaded page is controlled by the shell (cache-first shell path active)");
else bad("reloaded page not controlled by the shell");
const vtx = await page.evaluate(() => ({
  api: typeof document.startViewTransition === 'function',
  reduced: matchMedia('(prefers-reduced-motion: reduce)').matches,
}));
if (vtx.api) ok("view transitions API present (engine wraps authoritative patches)");
else bad("view transitions API missing");
await page.emulateMedia({ reducedMotion: 'reduce' });
const vtPatch = await page.evaluate(() => {
  const inst = window.WebUIEngine._getInstance();
  const counterID = document.querySelector('[data-testid="counter-value"]').id;
  if (inst && inst.patch) {
    inst.patch([{ id: counterID, html: `<div id="${counterID}" data-testid="counter-value" class="counter-value" role="status"><span>7</span></div>` }]);
  }
  return document.querySelector('[data-testid="counter-value"]')?.textContent.trim() ?? "";
});
await page.emulateMedia({ reducedMotion: null });
if (vtPatch === "7") ok("patches apply under prefers-reduced-motion (guard path)");
else bad(`reduced-motion patch failed: ${JSON.stringify(vtPatch)}`);

// 6c-bis. transition policy: hot patches must not start overlapping view
// transitions, a consumer can refuse the animation per fragment or per region,
// and refusal never blocks the patch (it applies synchronously). measured
// pre-change: every authoritative patch animated, so a token stream cross-faded
// the whole page at token rate; and a refused patch could be clobbered by an
// older patch's deferred animation callback.
{
  const policy = await page.evaluate(async () => {
    const inst = window.WebUIEngine._getInstance();
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    let vt = 0;
    const orig = document.startViewTransition.bind(document);
    document.startViewTransition = (cb) => { vt++; return orig(cb); };
    // the minted id is the patch target; the hook rides in the replacement so
    // every read below names the element the same way the render does.
    const counterID = document.querySelector('[data-testid="counter-value"]').id;
    const html = (n) => '<div id="' + counterID + '" data-testid="counter-value" class="counter-value" role="status"><span>' + n + '</span></div>';
    const text = () => document.querySelector('[data-testid="counter-value"]').textContent.trim();
    await sleep(300);

    // (a) instrument check: an allowed patch animates exactly once
    inst.patch([{ id: counterID, html: html(21) }]);
    await sleep(350);
    const afterAllowed = vt;

    // (b) per-fragment refusal: applies synchronously, does not animate
    inst.patch([{ id: counterID, html: html(22), transition: false }]);
    const flagImmediate = text();
    await sleep(350);
    const afterFlag = vt;

    // (c) region refusal: applies synchronously, does not animate
    const host = document.querySelector('[data-testid="counter-value"]').parentElement;
    host.setAttribute("data-webui-transition", "off");
    inst.patch([{ id: counterID, html: html(23) }]);
    const regionImmediate = text();
    await sleep(350);
    const afterRegion = vt;
    host.removeAttribute("data-webui-transition");

    // (d) never overlap: two rapid patches animate once, no clobber from the
    // first patch's deferred callback; the latest value must win
    inst.patch([{ id: counterID, html: html(24) }]);
    inst.patch([{ id: counterID, html: html(25) }]);
    await sleep(350);
    const afterOverlap = vt;

    document.startViewTransition = orig;
    return { afterAllowed, afterFlag, afterRegion, afterOverlap, flagImmediate, regionImmediate, text: text() };
  });
  if (policy.afterAllowed === 1) ok("an allowed patch animates exactly once (instrument check)");
  else bad(`allowed patch transitions: ${policy.afterAllowed} (expected 1)`);
  if (policy.afterFlag === 1 && policy.flagImmediate === "22") ok("per-fragment transition:false applies synchronously without animating");
  else bad(`flag-refused patch: transitions ${policy.afterFlag} (expected 1 total), immediate ${JSON.stringify(policy.flagImmediate)} (expected 22)`);
  if (policy.afterRegion === 1 && policy.regionImmediate === "23") ok('data-webui-transition="off" region applies synchronously without animating');
  else bad(`region-refused patch: transitions ${policy.afterRegion} (expected 1 total), immediate ${JSON.stringify(policy.regionImmediate)} (expected 23)`);
  if (policy.afterOverlap === 2) ok("overlapping patches animate once (second applies unanimated)");
  else bad(`overlap transitions: ${policy.afterOverlap} (expected 2 total)`);
  if (policy.text === "25") ok("no clobber: the latest patch wins against the earlier patch's deferred callback");
  else bad(`counter after policy probes: ${JSON.stringify(policy.text)} (expected 25)`);
}

// 6c-ter. details open state is user state: a replace patch must not close a
// row the user opened (nor re-open one they closed). captured per stable key
// (id / data-webui-key / name) and re-applied after the swap. the clean-morph
// contract compares the live state against the last SERVER value the engine
// recorded for the control (`__webuiServer`), and a server-rendered <details>
// has no defaultValue to fall back to — so one morph pass with the same server
// markup stamps the baseline (closed) first, the setup fragment-restore-probe.mjs
// §12 uses before it toggles the reader's state.
{
  const detailsState = await page.evaluate(async () => {
    const inst = window.WebUIEngine._getInstance();
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    const html = '<div id="details-probe"><details class="probe-details" id="probe-a"><summary>a</summary><div>body</div></details><details class="probe-details" id="probe-b"><summary>b</summary><div>body2</div></details></div>';
    const htmlOpen = '<div id="details-probe"><details class="probe-details" id="probe-a" open><summary>a</summary><div>body</div></details><details class="probe-details" id="probe-b"><summary>b</summary><div>body2</div></details></div>';
    const host = document.createElement("div");
    host.innerHTML = html;
    document.body.appendChild(host.firstChild);
    const a = () => document.getElementById("probe-a");
    const b = () => document.getElementById("probe-b");
    // stamp the server baseline (both rows closed) synchronously
    inst.patch([{ id: "details-probe", op: "morph", html, transition: false }]);
    a().open = true;
    await sleep(120);
    inst.patch([{ id: "details-probe", html }]);
    await sleep(120);
    const afterReplace = { aOpen: a().open, bOpen: b().open };
    // the server now sends probe-a open: the reader's closed state must win
    inst.patch([{ id: "details-probe", html: htmlOpen }]);
    await sleep(120);
    a().open = false;
    await sleep(120);
    inst.patch([{ id: "details-probe", html: htmlOpen }]);
    await sleep(120);
    const afterClose = { aOpen: a().open, bOpen: b().open };
    a().open = true;
    await sleep(120);
    inst.patch([{ id: "details-probe", html: '<div id="details-probe"><details class="probe-details" id="probe-b"><summary>b</summary><div>body2</div></details></div>' }]);
    await sleep(120);
    const afterDrop = { count: document.querySelectorAll("#details-probe details").length, bOpen: b() ? b().open : null };
    document.getElementById("details-probe").remove();
    return { afterReplace, afterClose, afterDrop };
  });
  if (detailsState.afterReplace.aOpen === true && detailsState.afterReplace.bOpen === false) ok("an open details survives a replace patch; a closed sibling stays closed");
  else bad(`details open state across patch: ${JSON.stringify(detailsState.afterReplace)}`);
  if (detailsState.afterClose.aOpen === false) ok("a user-closed details stays closed across a patch whose server markup is open");
  else bad(`closed details re-opened: ${JSON.stringify(detailsState.afterClose)}`);
  if (detailsState.afterDrop.count === 1 && detailsState.afterDrop.bOpen === false) ok("a dropped details row loses its captured state without crashing the patch");
  else bad(`dropped-row handling: ${JSON.stringify(detailsState.afterDrop)}`);
}

// 6c-quater. patch ops: append inserts one subtree (anchor honored, idempotent
// by the child's own id), text writes the target's text content — both apply
// synchronously and neither animates.
{
  const ops = await page.evaluate(async () => {
    const inst = window.WebUIEngine._getInstance();
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    let vt = 0;
    const orig = document.startViewTransition.bind(document);
    document.startViewTransition = (cb) => { vt++; return orig(cb); };
    const host = document.createElement("div");
    host.id = "ops-probe";
    host.innerHTML = '<div id="ops-list"><span id="ops-last">end</span></div><span id="ops-text"></span>';
    document.body.appendChild(host);
    await sleep(60);

    inst.patch([{ id: "ops-list", op: "append", html: '<span id="ops-new">new</span>', before: "ops-last" }]);
    const afterAppend = { order: Array.from(document.querySelectorAll("#ops-list > *")).map((e) => e.id), count: document.querySelectorAll("#ops-list > *").length };
    inst.patch([{ id: "ops-list", op: "append", html: '<span id="ops-new">new</span>' }]);
    const afterRepeat = document.querySelectorAll("#ops-new").length;
    inst.patch([{ id: "ops-list", op: "append", html: '<span id="ops-tail">tail</span>' }]);
    const afterTail = Array.from(document.querySelectorAll("#ops-list > *")).map((e) => e.id);

    inst.patch([{ id: "ops-text", op: "text", text: "streamed tokens" }]);
    const textValue = document.getElementById("ops-text").textContent;
    // steady-state writes must be pure characterData: no element churn at all
    let textAdds = 0, textRemoves = 0, textChars = 0;
    const textObs = new MutationObserver((muts) => {
      for (const m of muts) {
        if (m.type === "childList") { textAdds += m.addedNodes.length; textRemoves += m.removedNodes.length; }
        else if (m.type === "characterData") { textChars++; }
      }
    });
    textObs.observe(document.getElementById("ops-text"), { childList: true, characterData: true, subtree: true });
    inst.patch([{ id: "ops-text", op: "text", text: "streamed tokens 2" }]);
    inst.patch([{ id: "ops-text", op: "text", text: "streamed tokens 3" }]);
    await sleep(30);
    textObs.disconnect();
    const textValue2 = document.getElementById("ops-text").textContent;
    const vts = vt;

    document.startViewTransition = orig;
    host.remove();
    return { afterAppend, afterRepeat, afterTail, textValue, textValue2, textAdds, textRemoves, textChars, vts };
  });
  if (ops.afterAppend.order.join(",") === "ops-new,ops-last" && ops.afterAppend.count === 2) ok("append inserts one child before the anchor");
  else bad(`append before-anchor: ${JSON.stringify(ops.afterAppend)}`);
  if (ops.afterRepeat === 1) ok("append is idempotent by child id (repeat skipped)");
  else bad(`append repeat count: ${ops.afterRepeat} (expected 1)`);
  if (ops.afterTail.join(",") === "ops-new,ops-last,ops-tail") ok("anchorless append lands at the end");
  else bad(`append tail order: ${JSON.stringify(ops.afterTail)}`);
  if (ops.textValue === "streamed tokens" && ops.textValue2 === "streamed tokens 3") ok("text op writes the target's text content");
  else bad(`text op values: ${JSON.stringify([ops.textValue, ops.textValue2])}`);
  if (ops.textAdds === 0 && ops.textRemoves === 0 && ops.textChars === 2) ok("steady-state text writes are pure characterData (zero element churn)");
  else bad(`text write churn: +${ops.textAdds}/-${ops.textRemoves}, charData ${ops.textChars} (expected 0/0/2)`);
  if (ops.vts === 0) ok("append and text ops never start a view transition");
  else bad(`op transitions: ${ops.vts} (expected 0)`);
}

// 6d. reconnect indicator (engine mode): the framework status chip exists
// hidden, appears on transport disconnect, clears on reconnect. its visibility
// is engine-owned (an inline display write), so both states must hold with
// every stylesheet disabled — a sheet-less page that showed a permanently
// visible "reconnecting…" chip is the failure this measures.
await page.waitForTimeout(200);
const stat0 = await page.evaluate(() => {
  const el = document.querySelector('.engine-status');
  return {
    present: !!el,
    visible: !!(el && el.classList.contains('engine-status--visible')),
    inline: el ? el.style.display : null,
  };
});
if (stat0.present && !stat0.visible) ok("engine status chip present + hidden by default");
else bad(`status chip state: ${JSON.stringify(stat0)}`);
if (stat0.inline === 'none') ok("chip hidden by its own inline display (independent of any sheet)");
else bad(`chip inline display: ${JSON.stringify(stat0.inline)}`);

// sheet-less probe: disable every stylesheet link, then drive a disconnect.
// the chip must appear (inline-flex), report the truth, and clear on reconnect
// — all without a single css rule in play.
const disabledSheets = await page.evaluate(() => {
  const links = [...document.querySelectorAll('link[rel="stylesheet"]')];
  links.forEach((l) => { l.disabled = true; });
  return links.length;
});
await page.evaluate(() => document.dispatchEvent(new CustomEvent('webui:disconnected', { detail: {} })));
await page.waitForTimeout(700);
const sheetless = await page.evaluate(() => {
  const el = document.querySelector('.engine-status');
  if (!el) return null;
  return { display: getComputedStyle(el).display, inline: el.style.display, text: el.textContent.trim() };
});
if (sheetless && sheetless.display === 'inline-flex') ok(`chip appears on disconnect with ${disabledSheets} sheet link(s) disabled (engine-owned visibility)`);
else bad(`sheet-less disconnect state: ${JSON.stringify(sheetless)}`);
if (sheetless && sheetless.text.indexOf('reconnecting') === 0) ok("chip text is truthful while disconnected");
else bad(`chip text while disconnected: ${JSON.stringify(sheetless && sheetless.text)}`);
const vis1 = await page.evaluate(() => !!document.querySelector('.engine-status--visible'));
if (vis1) ok("status chip appears on transport disconnect");
else bad("status chip did not appear on disconnect");
await page.evaluate(() => document.dispatchEvent(new CustomEvent('webui:connected', { detail: {} })));
await page.waitForTimeout(150);
const hiddenAgain = await page.evaluate(() => {
  const el = document.querySelector('.engine-status');
  if (!el) return null;
  return { display: getComputedStyle(el).display, inline: el.style.display, text: el.textContent.trim() };
});
if (hiddenAgain && hiddenAgain.display === 'none') ok("chip clears with every stylesheet still disabled (inline display, not css)");
else bad(`sheet-less reconnect state: ${JSON.stringify(hiddenAgain)}`);
if (hiddenAgain && hiddenAgain.text === 'connected') ok("chip text follows the socket state when connected");
else bad(`chip text when connected: ${JSON.stringify(hiddenAgain && hiddenAgain.text)}`);
const vis2 = await page.evaluate(() => !!document.querySelector('.engine-status--visible'));
if (!vis2) ok("status chip clears on reconnect");
else bad("status chip did not clear on reconnect");
await page.evaluate(() => { document.querySelectorAll('link[rel="stylesheet"]').forEach((l) => { l.disabled = false; }); });


{
    const esc = await browser.newPage();
    await esc.goto(`${BASE}/`, { waitUntil: "load" });
    const escErrors = [];
    esc.on("pageerror", (e) => escErrors.push(String(e)));
    await esc.waitForTimeout(300);
    // native dialog contract: an opener holds focus, a server patch replaces a
    // slot with a <dialog data-dialog>, and the bridge promotes it with
    // showModal. engine mode presses Escape (native cancel -> close) and focus
    // returns to the opener.
    await esc.evaluate(() => {
      const opener = document.createElement("button");
      opener.id = "esc-opener";
      opener.textContent = "open";
      document.body.appendChild(opener);
      const slot = document.createElement("div");
      slot.id = "esc-slot";
      document.body.appendChild(slot);
      opener.focus();
      window.WebUIEngine._getInstance().patch([{
        id: "esc-slot",
        html: '<dialog class="lightbox lightbox--modal" data-dialog aria-label="esc dialog"><button type="button">close</button></dialog>',
      }], null, true);
    });
    await esc.waitForTimeout(150);
    const escOpen = await esc.evaluate(() => {
      const d = document.getElementById("esc-slot");
      let modal = false;
      try { modal = !!(d && d.matches(":modal")); } catch (e) { modal = false; }
      return { tag: d && d.tagName, open: d && d.open, modal };
    });
    if (escOpen.tag === "DIALOG" && escOpen.open === true && escOpen.modal === true) ok("a patched dialog opens as a native modal (showModal + :modal)");
    else bad(`dialog open state: ${JSON.stringify(escOpen)} (expected an open :modal dialog)`);
      await esc.keyboard.press("Escape");
    await esc.waitForTimeout(150);
    const escState = await esc.evaluate(() => {
      const d = document.getElementById("esc-slot");
      return { open: d && d.open, focus: document.activeElement && document.activeElement.id };
    });
    if (escState.open === false) ok("Escape closes the native dialog (cancel -> close)");
    else bad(`dialog after Escape: open=${JSON.stringify(escState.open)} (expected false)`);
    if (escState.focus === "esc-opener") ok("native dialog close returns focus to the opener");
    else bad(`focus after close: ${JSON.stringify(escState.focus)} (expected esc-opener)`);
    if (escErrors.length === 0) ok("Escape probe has no page errors");
    else bad(`Escape probe page errors: ${JSON.stringify(escErrors)}`);
    await esc.close();
}

// 4b. focus return by opener hook across a SERVER round trip: the fixture's
//     dialog is opened by a button and closed by a handler that answers with a
//     patch removing it, so focus has to come back to
//     [data-testid="fx-dialog-open"] with no Escape and no client-side close.
//     this is the server-driven twin of the Escape block above.
{
    const dlg = await browser.newPage();
    const dlgErrors = [];
    dlg.on("pageerror", (e) => dlgErrors.push(String(e)));
    await dlg.goto(`${BASE}/behaviour`, { waitUntil: "load" });
    await dlg.waitForTimeout(500);
    await dlg.click('[data-testid="fx-dialog-open"]');
    await dlg.waitForFunction(() => !!document.querySelector('[data-testid="fx-dialog"]'), null, { timeout: 5000 }).catch(() => {});
    const opened = await dlg.evaluate(() => !!document.querySelector('[data-testid="fx-dialog"]'));
    await dlg.focus('[data-testid="fx-dialog-field"]');
    const parked = await dlg.evaluate(() => document.activeElement?.dataset?.testid ?? null);
    await dlg.evaluate(() => document.querySelector('[data-testid="fx-dialog-close"]').click());
    await dlg.waitForFunction(() => !document.querySelector('[data-testid="fx-dialog"]'), null, { timeout: 5000 }).catch(() => {});
    await dlg.waitForTimeout(100);
    const closed = await dlg.evaluate(() => ({
        dialog: !!document.querySelector('[data-testid="fx-dialog"]'),
        focus: document.activeElement?.dataset?.testid ?? null,
    }));
    if (opened && parked === "fx-dialog-field" && !closed.dialog && closed.focus === "fx-dialog-open") {
        ok("a dialog closed by a server patch returns focus to its opener (round trip, not Escape)");
    } else {
        bad(`round-trip dialog: opened=${opened} parked=${JSON.stringify(parked)} after=${JSON.stringify(closed)}`);
    }
    if (dlgErrors.length === 0) ok("round-trip dialog probe has no page errors");
    else bad(`round-trip dialog page errors: ${JSON.stringify(dlgErrors)}`);
    await dlg.close();
}

// 5. cascade layers: unlayered consumer css outranks the sheet by intent, not by
//    specificity. the probe picks its pair out of the *served* bytes — a framework
//    rule whose selector carries more than one class part — so it cannot pass by
//    finding a rule a plain single-class override would have beaten anyway.
{
  const candidate = await page.evaluate(async () => {
    const link = document.querySelector('link[rel="stylesheet"][href*="/__assets/css"]');
    if (!link) return { error: "no deployed sheet link" };
    const css = await (await fetch(link.href)).text();
    if (!css.startsWith("@layer webui, webui.utilities;")) return { error: "the sheet is not layered" };
    const lengthProps = ["gap", "row-gap", "column-gap", "padding", "padding-top", "padding-inline-start",
      "margin", "margin-top", "margin-bottom", "border-radius", "font-size", "width", "min-width",
      "max-width", "height", "min-height", "top", "left", "inset", "border-width", "outline-offset"];
    const blocks = css.match(/[^{}]+\{[^{}]*\}/g) || [];
    for (const block of blocks) {
      const open = block.indexOf("{");
      const sel = block.slice(0, open).trim();
      if (sel.startsWith("@")) continue;
      const classes = (sel.match(/\.[A-Za-z0-9_-]+/g) || []).map((s) => s.slice(1));
      const elements = (sel.replace(/[#.\[][^\s>+~,]*/g, "").match(/[a-zA-Z][a-zA-Z0-9-]*/g) || []).length;
      if (classes.length < 2 && !(classes.length === 1 && elements > 0)) continue;
      const target = classes[classes.length - 1];
      if (!target) continue;
      const el = document.querySelector("." + CSS.escape(target));
      if (!el) continue;
      const body = block.slice(open + 1);
      for (const prop of lengthProps) {
        const m = body.match(new RegExp("(?:^|;)\\s*" + prop + "\\s*:\\s*([^;]+)"));
        if (!m) continue;
        if (!/\d(px|rem|em)\b/.test(m[1])) continue;
        const before = getComputedStyle(el).getPropertyValue(prop).trim();
        if (!before) continue;
        return { selector: sel.replace(/\s+/g, " ").slice(0, 64), target, prop, before, classParts: classes.length };
      }
    }
    return { error: "no multi-class rule with a length property whose target is on the page" };
  });
  if (candidate.error) {
    bad(`layers probe: ${candidate.error}`);
  } else {
    // the consumer's own rule: single class, unlayered, added after the sheet.
    // a constructable stylesheet — not a `<style>` tag — so the page's csp cannot
    // make this probe pass or fail for the wrong reason.
    const applied = await page.evaluate(({ target, prop }) => {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(`.${target} { ${prop}: 37px; }`);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      const el = document.querySelector("." + CSS.escape(target));
      return getComputedStyle(el).getPropertyValue(prop).trim();
    }, candidate);
    if (applied === "37px") {
      ok(`unlayered consumer css beats a ${candidate.classParts}-class framework rule (${candidate.selector} → .${candidate.target} ${candidate.prop}, was ${candidate.before})`);
    } else {
      bad(`layers: consumer override lost — ${candidate.prop} = ${applied} (framework rule ${candidate.selector})`);
    }
  }
}

// 6. Wave 2: a SAME-ROUTE popstate must not be reported as a navigation. the
//    engine used to send `navigate` on every popstate, including a same-document
//    history change that reports the page it is already on — a whole page-region
//    re-render for a change that is not a navigation. the assertion here is an
//    ABSENCE, so three things are proven first: the frame recorder is live, the
//    traversal really did fire `popstate`, and only then does "0 navigate frames"
//    mean the guard worked rather than the probe being blind.
{
  const isFrame = (type) => (p) => new RegExp(`"type"\\s*:\\s*"${type}"`).test(p);

  const beforeClick = wsFrames.length;
  await page.click('[data-testid="btn-inc"]');
  await page.waitForTimeout(500);
  const clickFrames = wsFrames.slice(beforeClick).filter(isFrame("event"));
  if (clickFrames.length > 0) ok(`ws frame recorder is live (a click produced ${clickFrames.length} event frame(s))`);
  else bad("ws frame recorder saw no event frame for a click — the instrument is blind, so the guard assertion below would be vacuous");

  const beforePop = wsFrames.length;
  await page.evaluate(() => {
    window.__popstates = 0;
    window.addEventListener("popstate", () => { window.__popstates += 1; });
    // a same-document traversal to the CURRENT route: push a duplicate entry and
    // go back. this fires `popstate` and reports the page it is already on —
    // exactly the shape the engine used to forward as a navigation.
    history.pushState({}, "", location.pathname + location.search);
    history.back();
  });
  await page.waitForTimeout(600);
  const popstates = await page.evaluate(() => window.__popstates);
  const navigates = wsFrames.slice(beforePop).filter(isFrame("navigate"));

  if (popstates < 1) {
    bad(`popstate precondition: the same-route traversal did not fire popstate (${popstates}) — probe precondition failed, not a guard verdict`);
  } else if (navigates.length === 0) {
    ok("a same-route popstate is not reported as a navigation (popstate fired, 0 navigate frames sent)");
  } else {
    bad(`a same-route popstate sent ${navigates.length} navigate frame(s) — the same-route guard is not suppressing it: ${navigates[0].slice(0, 100)}`);
  }
}

// 7. S7: the upload contract — the engine's XHR transport, its own tray, and
//    the three inputs that feed one route, driven on `/behaviour` (the fixture
//    page; the `/` page's 27-component pin is not touched).
//
//    what this group cannot own natively is named where it is claimed:
//      - paste: a synthesized `ClipboardEvent` carrying a `File`. a real paste
//        needs a clipboard grant the headless context does not have, so the
//        NATIVE clipboard path is a manual pass per browser.
//      - directory drop: headless Chromium cannot hand an OS directory to
//        `DataTransfer`, so the entry tree is synthesized and the engine's own
//        recursive walk (`createReader().readEntries()`) runs over it. the
//        native OS-directory path is the same manual pass. if the platform
//        refuses the synthesized entry, this is `[SKIP]` with the reason —
//        never a pass.
//    everything else (both destinations, the route echo, the limit, cancel,
//    the tray in both themes) runs against the real route.
{
  const UP = `${BASE}/behaviour`;
  const uploadPage = await browser.newPage();
  const trayRows = () => uploadPage.evaluate(() => Array.from(document.querySelectorAll("[data-webui-upload-tray] [data-webui-upload-state]")).map((row) => ({
    state: row.getAttribute("data-webui-upload-state"),
    name: (row.querySelector(".upload-tray__name") || {}).textContent || "",
    status: (row.querySelector(".upload-tray__status") || {}).textContent || "",
  })));
  const waitRow = (name, state, timeout = 10000) => uploadPage.waitForFunction(({ n, s }) => {
    const rows = document.querySelectorAll("[data-webui-upload-tray] [data-webui-upload-state]");
    for (const row of rows) {
      const label = row.querySelector(".upload-tray__name");
      if (label && label.textContent === n && row.getAttribute("data-webui-upload-state") === s) return true;
    }
    return false;
  }, { n: name, s: state }, { timeout });

  const uploadErrors = [];
  uploadPage.on("console", (m) => { if (m.type() === "error") uploadErrors.push(m.text()); });
  await uploadPage.goto(UP, { waitUntil: "load" });
  await uploadPage.waitForTimeout(700);

  // record the state transitions the engine writes, so "it showed progress"
  // is a measured transition and not a lucky snapshot.
  await uploadPage.evaluate(() => {
    window.__uploadStates = [];
    const note = () => {
      document.querySelectorAll("[data-webui-upload-state]").forEach((row) => {
        const v = row.getAttribute("data-webui-upload-state");
        if (window.__uploadStates.indexOf(v) === -1) window.__uploadStates.push(v);
      });
    };
    new MutationObserver(note).observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ["data-webui-upload-state"] });
  });

  // (a) the picker: a real file, the real route, .refresh back into the region.
  // the upload zones are addressed by their stable .fx-upload-zone class in
  // DOM order (a, b, c), with the dropzone element its first child: the
  // fixture's component ids are minted `i-…` now. the picker input lives in
  // the dropzone child; paste/drop events must target it, not the wrapper.
  const zoneA = uploadPage.locator(".fx-upload-zone").nth(0).locator("input[type=file]");
  const zoneB = uploadPage.locator(".fx-upload-zone").nth(1).locator("input[type=file]");
  await zoneA.setInputFiles({ name: "note.txt", mimeType: "text/plain", buffer: Buffer.from("hello upload\n") });
  try {
    await waitRow("note.txt", "done");
    ok("upload (picker): the tray row reached done via the engine's XHR transport");
  } catch { bad(`upload (picker): no done row for note.txt — rows: ${JSON.stringify(await trayRows())}`); }

  // the bar animates to 100% after the state flips to done; poll for the
  // settled width instead of sampling once (one sample caught the transition's
  // first frame and read 0% — a timing flake, not an engine defect).
  await uploadPage.waitForFunction(() => {
    const tray = document.querySelector("[data-webui-upload-tray]");
    if (!tray) return false;
    const row = Array.from(tray.querySelectorAll("[data-webui-upload-state]")).find((r) => (r.querySelector(".upload-tray__name") || {}).textContent === "note.txt");
    if (!row) return false;
    const bar = row.querySelector(".upload-tray__bar");
    const track = row.querySelector(".upload-tray__track");
    if (!bar || !track) return false;
    const br = bar.getBoundingClientRect();
    const tr = track.getBoundingClientRect();
    return tr.width > 0 && br.width / tr.width >= 0.99;
  }, null, { timeout: 3000 }).catch(() => {});

  const trayShape = await uploadPage.evaluate(() => {
    const tray = document.querySelector("[data-webui-upload-tray]");
    if (!tray) return { tray: false };
    const row = Array.from(tray.querySelectorAll("[data-webui-upload-state]")).find((r) => (r.querySelector(".upload-tray__name") || {}).textContent === "note.txt");
    if (!row) return { tray: true, row: false };
    const bar = row.querySelector(".upload-tray__bar");
    const track = row.querySelector(".upload-tray__track");
    const br = bar ? bar.getBoundingClientRect() : null;
    const tr = track ? track.getBoundingClientRect() : null;
    return {
      tray: true, row: true,
      hasTrack: !!track, hasBar: !!bar,
      fill: br && tr && tr.width > 0 ? Math.round((br.width / tr.width) * 100) : null,
      states: window.__uploadStates,
    };
  });
  if (trayShape.tray && trayShape.row && trayShape.hasTrack && trayShape.hasBar) {
    ok("upload (tray): the engine mounted a tray with a row, a track and a progress bar");
  } else bad(`upload (tray): tray DOM incomplete — ${JSON.stringify(trayShape)}`);
  if (trayShape.fill !== null && trayShape.fill >= 99) ok(`upload (tray): the progress bar filled to ${trayShape.fill}% of its track on success`);
  else bad(`upload (tray): progress bar did not fill — ${JSON.stringify(trayShape.fill)}`);
  if (trayShape.states && trayShape.states.indexOf("uploading") !== -1 && trayShape.states.indexOf("done") !== -1) {
    ok(`upload (tray): state transitions observed — ${trayShape.states.join(" → ")}`);
  } else bad(`upload (tray): expected uploading → done, saw ${JSON.stringify(trayShape.states)}`);

  const echoedA = await uploadPage.waitForFunction(() => {
    const el = document.querySelector('[data-testid="upload-out-a"]');
    return el && /path=attachments\/note\.txt/.test(el.textContent) ? el.textContent.trim() : false;
  }, null, { timeout: 8000 }).then((h) => h.jsonValue()).catch(() => null);
  if (echoedA && /name=note\.txt/.test(echoedA) && /bytes=13/.test(echoedA)) {
    ok(`upload (refresh): .refresh patched the region with the route's echoed composed path — ${echoedA}`);
  } else bad(`upload (refresh): region did not carry path=attachments/note.txt + name/bytes — ${JSON.stringify(echoedA)}`);

  // (b) two destinations: the same transport, two typed values, two echoes.
  await zoneB.setInputFiles({ name: "docs.txt", mimeType: "text/plain", buffer: Buffer.from("into the folder\n") });
  try { await waitRow("docs.txt", "done"); } catch { bad(`upload (destination): no done row for docs.txt — ${JSON.stringify(await trayRows())}`); }
  const twoPaths = await uploadPage.waitForFunction(() => {
    const a = document.querySelector('[data-testid="upload-out-a"]');
    const b = document.querySelector('[data-testid="upload-out-b"]');
    if (!a || !b) return false;
    if (!/path=docs\/docs\.txt/.test(b.textContent)) return false;
    return { a: a.textContent.trim(), b: b.textContent.trim() };
  }, null, { timeout: 8000 }).then((h) => h.jsonValue()).catch(() => null);
  if (twoPaths && /path=attachments\/note\.txt/.test(twoPaths.a) && /path=docs\/docs\.txt/.test(twoPaths.b)) {
    ok("upload (destination): two zones sent two composed X-Upload-Path values (attachments/note.txt vs docs/docs.txt)");
  } else bad(`upload (destination): the echoed composed paths did not differ — ${JSON.stringify(twoPaths)}`);

  // (b2) the name template: one templated zone, the SAME file name twice, two
  //      distinct composed paths. the template resolves BEFORE composition, so
  //      the second upload cannot land on the first one's name; the timestamp
  //      token is asserted as a 13-digit epoch, since its exact value moves.
  const zoneC = uploadPage.locator(".fx-upload-zone").nth(2).locator("input[type=file]");
  const templateAttr = await uploadPage.evaluate(() => {
    const zones = document.querySelectorAll(".fx-upload-zone .dropzone");
    const a = zones[0];
    const c = zones[2];
    return {
      plain: a ? a.hasAttribute("data-upload-name-template") : null,
      templated: c ? c.getAttribute("data-upload-name-template") : null,
      into: c ? c.getAttribute("data-upload-into") : null,
    };
  });
  if (templateAttr.plain === false && templateAttr.templated === "{name}-{seq}-{ts}.{ext}" && templateAttr.into === "docs") {
    ok("upload (template): only the templated zone carries data-upload-name-template, and its destination is the relative directory docs");
  } else bad(`upload (template): attribute wiring wrong — ${JSON.stringify(templateAttr)}`);

  await zoneC.setInputFiles({ name: "note.txt", mimeType: "text/plain", buffer: Buffer.from("same name, first\n") });
  const firstTemplated = await uploadPage.waitForFunction(() => {
    const el = document.querySelector('[data-testid="upload-out-c1"]');
    return el && /path=docs\/note-1-\d{13}\.txt/.test(el.textContent) ? el.textContent.trim() : false;
  }, null, { timeout: 8000 }).then((h) => h.jsonValue()).catch(() => null);
  if (firstTemplated && /name=note-1-\d{13}\.txt/.test(firstTemplated)) {
    ok(`upload (template): the same name resolved to a distinct first path — ${firstTemplated}`);
  } else bad(`upload (template): first templated upload did not compose docs/note-1-<ts>.txt — ${JSON.stringify(firstTemplated)}`);

  await zoneC.setInputFiles({ name: "note.txt", mimeType: "text/plain", buffer: Buffer.from("same name, second\n") });
  const secondTemplated = await uploadPage.waitForFunction(() => {
    const el = document.querySelector('[data-testid="upload-out-c2"]');
    return el && /path=docs\/note-2-\d{13}\.txt/.test(el.textContent) ? el.textContent.trim() : false;
  }, null, { timeout: 8000 }).then((h) => h.jsonValue()).catch(() => null);
  if (secondTemplated && /name=note-2-\d{13}\.txt/.test(secondTemplated) && firstTemplated && secondTemplated !== firstTemplated) {
    ok(`upload (template): the second upload of the SAME name composed a distinct path — ${secondTemplated}`);
  } else bad(`upload (template): second templated upload did not compose docs/note-2-<ts>.txt — ${JSON.stringify(secondTemplated)}`);

  // (c) paste: a synthesized clipboard image (the native path is a manual pass).
  const paste = await uploadPage.evaluate(() => {
    const zone = document.querySelectorAll(".fx-upload-zone .dropzone")[0];
    if (!zone) return { ok: false, why: "no zone" };
    const dt = new DataTransfer();
    dt.items.add(new File([new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10])], "paste.png", { type: "image/png" }));
    const event = new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true });
    if (!event.clipboardData || !event.clipboardData.files || !event.clipboardData.files.length) {
      return { ok: false, why: "ClipboardEvent.clipboardData is not settable in this browser" };
    }
    const prevented = !zone.dispatchEvent(event);
    return { ok: true, prevented };
  });
  if (!paste.ok) {
    skipWithReason(`upload (paste): ${paste.why} — the native clipboard path is a manual pass`);
  } else {
    try {
      await waitRow("paste.png", "done");
      ok("upload (paste): a clipboard image uploads through the same route (synthesized ClipboardEvent; native clipboard is a manual pass)");
    } catch { bad(`upload (paste): no done row for paste.png — ${JSON.stringify(await trayRows())}`); }
    // the row reaching "done" means the XHR finished; the server's .refresh
    // patch is a separate frame. poll the settled region rather than sampling
    // one frame, or the previous upload's echo reads as this one's.
    const pasteEcho = await uploadPage.waitForFunction(() => {
      const el = document.querySelector('[data-testid="upload-out-a"]');
      return el && /name=paste\.png/.test(el.textContent) ? el.textContent.trim() : false;
    }, null, { timeout: 8000 }).then((h) => h.jsonValue()).catch(() => null);
    if (pasteEcho) ok("upload (paste): the route received the pasted file's name");
    else bad(`upload (paste): the region did not carry name=paste.png — ${JSON.stringify(await uploadPage.evaluate(() => (document.querySelector('[data-testid="upload-out-a"]') || {}).textContent || ""))}`);
    if (paste.prevented === true) ok("upload (paste): a files-only clipboard is consumed (preventDefault ran)");
    else bad("upload (paste): preventDefault did not run on a files-only clipboard");
  }

  // (c2) paste carrying text AND an image: the image uploads, the text is left
  //      to the browser. `dispatchEvent` returns false when a listener called
  //      preventDefault — the measured bit this rule turns on.
  const pasteText = await uploadPage.evaluate(() => {
    const zone = document.querySelectorAll(".fx-upload-zone .dropzone")[0];
    if (!zone) return { ok: false, why: "no zone" };
    const dt = new DataTransfer();
    dt.setData("text/plain", "caption text");
    dt.items.add(new File([new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10])], "caption.png", { type: "image/png" }));
    const event = new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true });
    if (!event.clipboardData || !event.clipboardData.files || !event.clipboardData.files.length) {
      return { ok: false, why: "ClipboardEvent.clipboardData is not settable in this browser" };
    }
    const types = Array.from(event.clipboardData.types || []);
    const prevented = !zone.dispatchEvent(event);
    return { ok: true, prevented, types };
  });
  if (!pasteText.ok) {
    skipWithReason(`upload (paste + text): ${pasteText.why} — the native clipboard path is a manual pass`);
  } else {
    try {
      await waitRow("caption.png", "done");
      ok("upload (paste + text): the image still uploads when the clipboard also carries text/plain");
    } catch { bad(`upload (paste + text): no done row for caption.png — ${JSON.stringify(await trayRows())}`); }
    if (pasteText.prevented === false) {
      ok(`upload (paste + text): the paste was not consumed, so the browser inserts the text (clipboard types: ${pasteText.types.join(", ")})`);
    } else bad(`upload (paste + text): preventDefault ran on a clipboard that carried text/plain — types: ${JSON.stringify(pasteText.types)}`);
  }

  // (d) directory drop: the recursive walk, over a synthesized entry tree.
  //     `DataTransferItem` hands back a fresh wrapper per access, so the entry
  //     is installed on the prototype for exactly one dispatch and restored.
  const dirDrop = await uploadPage.evaluate(() => {
    const zone = document.querySelectorAll(".fx-upload-zone .dropzone")[1];
    if (!zone) return { ok: false, why: "no zone" };
    const dt = new DataTransfer();
    dt.items.add(new File(["leaf"], "leaf.txt", { type: "text/plain" }));
    const item = dt.items[0];
    if (!item) return { ok: false, why: "DataTransfer refused the item" };
    if (typeof item.webkitGetAsEntry !== "function") {
      return { ok: false, why: "this browser has no webkitGetAsEntry" };
    }
    const fileEntry = (name, text) => ({
      isFile: true, isDirectory: false, name,
      file: (cb) => cb(new File([text], name, { type: "text/plain" })),
    });
    const dirEntry = (name, kids) => ({
      isFile: false, isDirectory: true, name,
      createReader: () => {
        let served = false;
        return { readEntries: (cb) => { if (served) { cb([]); } else { served = true; cb(kids); } } };
      },
    });
    const tree = dirEntry("bundle", [fileEntry("a.txt", "aaa"), dirEntry("nested", [fileEntry("b.txt", "bb")])]);
    const proto = Object.getPrototypeOf(item);
    const original = proto.webkitGetAsEntry;
    try {
      proto.webkitGetAsEntry = function () { return tree; };
    } catch (e) {
      return { ok: false, why: `DataTransferItem.prototype refused the override (${e})` };
    }
    try {
      zone.dispatchEvent(new DragEvent("drop", { dataTransfer: dt, bubbles: true, cancelable: true }));
    } finally {
      proto.webkitGetAsEntry = original;
    }
    return { ok: true, restored: proto.webkitGetAsEntry === original };
  });
  if (!dirDrop.ok) {
    skipWithReason(`upload (directory drop): ${dirDrop.why} — the native OS-directory path is a manual pass`);
  } else {
    if (!dirDrop.restored) bad("upload (directory drop): the prototype override was not restored");
    let walked = true;
    for (const name of ["a.txt", "b.txt"]) {
      try { await waitRow(name, "done", 8000); } catch { walked = false; bad(`upload (directory drop): the recursive walk never uploaded ${name}`); }
    }
    if (walked) ok("upload (directory drop): webkitGetAsEntry walked a directory recursively (a.txt + nested/b.txt; synthesized tree, native path is a manual pass)");
  }

  // (e) the limit stays server-owned: a file over the route's limit carries the
  //     server's own text into the tray, and no success row appears.
  await zoneA.setInputFiles({ name: "too-big.bin", mimeType: "application/octet-stream", buffer: Buffer.alloc(100000) });
  let limitRow = null;
  try {
    await waitRow("too-big.bin", "error", 10000);
    limitRow = (await trayRows()).find((r) => r.name === "too-big.bin") || null;
  } catch { limitRow = null; }
  if (limitRow && /413|too large/i.test(limitRow.status)) {
    ok(`upload (limit): the server's refusal rendered in the tray — "${limitRow.status.slice(0, 72)}"`);
  } else bad(`upload (limit): expected the server's 413 text in an error row — ${JSON.stringify(limitRow)}`);
  const limitDone = (await trayRows()).filter((r) => r.name === "too-big.bin" && r.state === "done").length;
  if (limitDone === 0) ok("upload (limit): no success row for the oversized file");
  else bad("upload (limit): an oversized file produced a success row");

  // (f) cancel: hold the request off the wire, start a large upload, cancel it.
  await uploadPage.route("**/upload/contract", async (route) => {
    await new Promise((r) => setTimeout(r, 4000));
    try { await route.abort(); } catch {}
  });
  await zoneA.setInputFiles({ name: "huge.bin", mimeType: "application/octet-stream", buffer: Buffer.alloc(8 * 1024 * 1024) });
  let cancelRow = null;
  try {
    await waitRow("huge.bin", "uploading", 8000);
    const clicked = await uploadPage.evaluate(() => {
      const rows = document.querySelectorAll("[data-webui-upload-tray] [data-webui-upload-state]");
      for (const row of rows) {
        const label = row.querySelector(".upload-tray__name");
        if (label && label.textContent === "huge.bin") {
          const btn = row.querySelector(".upload-tray__cancel");
          if (btn) { btn.click(); return true; }
        }
      }
      return false;
    });
    if (!clicked) bad("upload (cancel): the uploading row had no cancel control");
    await waitRow("huge.bin", "cancelled", 8000);
    cancelRow = (await trayRows()).find((r) => r.name === "huge.bin") || null;
  } catch { cancelRow = null; }
  await uploadPage.unroute("**/upload/contract");
  if (cancelRow && cancelRow.state === "cancelled") ok("upload (cancel): cancel aborted the in-flight upload and the row reads cancelled");
  else bad(`upload (cancel): the row never reached cancelled — ${JSON.stringify(cancelRow)}`);

  // (g) the tray in both themes: token colours, opaque, and legible.
  const contrast = (a, b) => {
    const lum = ({ r, g, b: bb }) => {
      const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
      return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(bb);
    };
    const l1 = lum(a), l2 = lum(b);
    return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
  };
  const parse = (s) => {
    const m = /rgba?\(([^)]+)\)/.exec(s || "");
    if (!m) return null;
    const p = m[1].split(",").map((v) => Number(v.trim()));
    return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 };
  };
  const readTray = () => uploadPage.evaluate(() => {
    const tray = document.querySelector("[data-webui-upload-tray]");
    if (!tray) return null;
    const row = tray.querySelector(".upload-tray__row");
    const name = tray.querySelector(".upload-tray__name");
    return {
      theme: document.documentElement.getAttribute("data-theme"),
      trayBg: getComputedStyle(tray).backgroundColor,
      rowBg: row ? getComputedStyle(row).backgroundColor : null,
      nameColor: name ? getComputedStyle(name).color : getComputedStyle(tray).color,
      bodyBg: getComputedStyle(document.body).backgroundColor,
    };
  });

  const themes = {};
  for (const [mode, button] of [["dark", '[data-testid="theme-dark"]'], ["light", '[data-testid="theme-light"]']]) {
    await uploadPage.click(button);
    await uploadPage.waitForTimeout(250);
    const read = await readTray();
    themes[mode] = read;
    const bg = parse(read && read.trayBg), fg = parse(read && read.nameColor);
    if (bg && fg && bg.a === 1 && fg.a > 0) {
      const ratio = contrast(bg, fg);
      if (ratio >= 4.5) ok(`upload (tray/${mode}): tray background opaque and text legible (contrast ${ratio.toFixed(1)}:1)`);
      else bad(`upload (tray/${mode}): text contrast ${ratio.toFixed(1)}:1 is below 4.5:1 — ${JSON.stringify(read)}`);
    } else bad(`upload (tray/${mode}): tray has no opaque background or no text colour — ${JSON.stringify(read)}`);
  }
  if (themes.dark && themes.light && themes.dark.trayBg !== themes.light.trayBg && themes.dark.nameColor !== themes.light.nameColor) {
    ok(`upload (tray): both themes resolve — dark ${themes.dark.trayBg}/${themes.dark.nameColor}, light ${themes.light.trayBg}/${themes.light.nameColor}`);
  } else bad(`upload (tray): the two themes did not resolve to different token colours — ${JSON.stringify(themes)}`);

  // the 413 the limit case provokes is Chromium's own resource log, not a page
  // error: filter it, then assert nothing else was logged.
  const realUploadErrors = uploadErrors.filter((t) => !/413|Failed to load resource/i.test(t));
  if (realUploadErrors.length === 0) ok("upload: no page errors across the upload group (413 resource log filtered)");
  else bad(`upload: page errors — ${JSON.stringify(realUploadErrors.slice(0, 3))}`);

  await uploadPage.close();
}

// 8. c6: the typed-action container. a descendant control carries only
//    `data-action="family~verb~slot"` and registers nothing, so the click
//    bubbles to the container; the engine resolves the nearest `[data-action]`
//    strictly inside the container's boundary into `actionKey`, and the
//    container's `.onAction` decodes it into a typed value and answers
//    `.refresh`. the readout below the rows is server state, so a changed
//    readout is proof the whole frame — attribute, resolution, decode,
//    round trip — travelled; a client-side echo could not move it.
{
  const ACT = `${BASE}/behaviour`;
  const actPage = await browser.newPage();
  const actErrors = [];
  const actFrames = [];
  actPage.on("pageerror", (e) => actErrors.push(String(e)));
  // the frames the page sent, observed from outside it — the diagnostic that
  // tells "the engine never resolved the key" (no actionKey on the frame)
  // apart from "the key arrived and the round trip failed".
  actPage.on("websocket", (ws) => {
    ws.on("framesent", (f) => actFrames.push(String(f.payload)));
  });
  await actPage.goto(ACT, { waitUntil: "load" });
  await actPage.waitForTimeout(400);

  const readReadout = () => actPage.evaluate(() => document.querySelector('[data-testid="fx-action-readout"]')?.textContent ?? null);
  const initialAction = await readReadout();
  await actPage.click('[data-action="fx-menu~pick~row-2"]');
  await actPage
    .waitForFunction(() => document.querySelector('[data-testid="fx-action-readout"]')?.textContent === "row-2", null, { timeout: 5000 })
    .catch(() => {});
  const finalAction = await readReadout();
  const actionFrames = actFrames.filter((p) => /"type"\s*:\s*"event"/.test(p) && /fx-action-menu/.test(p)).slice(-3);
  if (initialAction === "(none)" && finalAction === "row-2" && actErrors.length === 0) {
    ok(`a descendant data-action resolves to actionKey and the typed container round-trips (readout "(none)" → "row-2", ${actionFrames.length} frame(s) seen)`);
  } else {
    bad(`typed action: readout "${initialAction}" → ${JSON.stringify(finalAction)} (expected "(none)" → "row-2"); page errors: ${JSON.stringify(actErrors)}; frames: ${JSON.stringify(actionFrames)}`);
  }
  await actPage.close();
}

// 9. H7: the headless primitives on `/behaviour`, asserted as REAL computed
//    semantics rather than bytes. each primitive's whole contract is its aria
//    role and the engine's marker, so every read below is an attribute, a
//    `tabIndex`, or an `id` resolution on the live DOM after the bind pass —
//    never a substring of the served html. the fixture renders the region
//    `hidden` (the retired dismiss stack used to count an always-open popover
//    as a layer; the WA-11 engine keeps no layers and the panel is not a native
//    `popover` element), which is exactly why the roving row polls: the bind
//    pass still stamps the tab stop on an unreachable subtree.
{
  const HP = `${BASE}/behaviour`;
  const hp = await browser.newPage();
  const hpErrors = [];
  hp.on("pageerror", (e) => hpErrors.push(String(e)));
  await hp.goto(HP, { waitUntil: "load" });
  await hp.waitForTimeout(500);

  // (a) the dialog card: the role, the modal promise, a label that resolves to
  //     text, and a focus target that exists in the document. the overlay takes
  //     only the minted id and carries no hook, but the dialog's own field does
  //     (`hx-dialog-field`) and the card is that field's closest `[role]` — so
  //     the hook still anchors the exact card the old wrapper id reached.
  const dialog = await hp.evaluate(() => {
    const field = document.querySelector('[data-testid="hx-dialog-field"]');
    const card = field ? field.closest('[role="dialog"]') : null;
    if (!card) return { card: false };
    const labelID = card.getAttribute("aria-labelledby");
    const label = labelID ? document.getElementById(labelID) : null;
    const into = card.getAttribute("data-focus-into");
    return {
      card: true,
      modal: card.getAttribute("aria-modal"),
      labelID,
      labelText: label ? (label.textContent || "").trim() : "",
      into,
      intoExists: !!(into && document.getElementById(into)),
    };
  });
  if (dialog.card && dialog.modal === "true" && dialog.labelText.length > 0 && dialog.intoExists) {
    ok(`headless dialog: role=dialog, aria-modal=true, aria-labelledby resolves to #${dialog.labelID} ("${dialog.labelText}"), data-focus-into names #${dialog.into}`);
  } else {
    bad(`headless dialog: ${JSON.stringify(dialog)}`);
  }

  // (b) the menu: the role, the roving marker, and exactly one tab stop after
  //     the bind pass — polled, never a single sample.
  const menuShape = await hp.evaluate(() => {
    const menu = document.querySelector('[data-testid="hx-menu"]');
    if (!menu) return { menu: false };
    return {
      menu: true,
      role: menu.getAttribute("role"),
      roving: menu.hasAttribute("data-roving"),
      stops: menu.querySelectorAll('[tabindex="0"]').length,
    };
  });
  if (menuShape.menu && menuShape.role === "menu" && menuShape.roving) {
    ok(`headless menu: role=menu carries data-roving (${menuShape.stops} tab stop(s) before the poll)`);
  } else {
    bad(`headless menu: ${JSON.stringify(menuShape)}`);
  }
  let menuStops = -1;
  try {
    await hp.waitForFunction(
      () => document.querySelector('[data-testid="hx-menu"]')?.querySelectorAll('[tabindex="0"]').length === 1,
      null,
      { timeout: 5000 },
    );
    menuStops = await hp.evaluate(() => document.querySelector('[data-testid="hx-menu"]').querySelectorAll('[tabindex="0"]').length);
  } catch {
    menuStops = await hp.evaluate(() => document.querySelector('[data-testid="hx-menu"]')?.querySelectorAll('[tabindex="0"]').length ?? -1);
  }
  if (menuStops === 1) ok('headless menu: the bind pass left exactly one roving tab stop (tabindex="0"), the rest -1');
  else bad(`headless menu: ${menuStops} descendant(s) carry tabindex="0" (expected exactly 1)`);

  // (c) the switch: a checked checkbox, the no-restore marker, and the
  //     accessible name it advertises. the hook lands on the primitive's label
  //     wrapper, so the checkbox is the input inside it — the same element the
  //     old `#hx-switch` id named.
  const sw = await hp.evaluate(() => {
    const root = document.querySelector('[data-testid="hx-switch"]');
    const input = root ? root.querySelector("input") : null;
    if (!input) return { input: false };
    return {
      input: true,
      checkbox: input.matches('input[type="checkbox"]'),
      checked: input.checked === true,
      noRestore: input.hasAttribute("data-no-restore"),
      name: input.getAttribute("aria-label"),
    };
  });
  if (sw.input && sw.checkbox && sw.checked && sw.noRestore && sw.name === "Headless switch") {
    ok('headless switch: the checkbox is checked, carries data-no-restore, and its accessible name is "Headless switch"');
  } else {
    bad(`headless switch: ${JSON.stringify(sw)}`);
  }

  // (d) the upload zone: the button role, the keyboard tab stop, the hidden
  //     picker the engine looks up, and both transport attributes.
  const up = await hp.evaluate(() => {
    const zone = document.querySelector('[data-testid="hx-upload"]');
    if (!zone) return { zone: false };
    return {
      zone: true,
      role: zone.getAttribute("role"),
      tabindex: zone.getAttribute("tabindex"),
      picker: !!zone.querySelector('input[type="file"]'),
      into: zone.getAttribute("data-upload-into"),
      to: zone.getAttribute("data-upload-to"),
    };
  });
  if (up.zone && up.role === "button" && up.tabindex === "0" && up.picker && up.into === "attachments" && up.to === "/upload") {
    ok(`headless upload: role=button, tabindex="0", the file input inside it, data-upload-into="${up.into}" and data-upload-to="${up.to}"`);
  } else {
    bad(`headless upload: ${JSON.stringify(up)}`);
  }

  // (e) zero unrequested classes: every root a primitive owns is class-free —
  //     the six the gate names, plus the drawer's second control (the scrim).
  const classes = await hp.evaluate(() => {
    // the dialog's own root is the card its field hook anchors (the overlay
    // ships only a minted id); every other root carries its own hook.
    const field = document.querySelector('[data-testid="hx-dialog-field"]');
    const roots = [{ hook: "hx-dialog", el: field ? field.closest('[role="dialog"]') : null }];
    for (const hook of ["hx-menu", "hx-switch", "hx-popover", "hx-upload", "hx-drawer-toggle", "hx-drawer-scrim"]) {
      roots.push({ hook, el: document.querySelector(`[data-testid="${hook}"]`) });
    }
    return roots.map(({ hook, el }) => ({ hook, found: !!el, className: el ? el.className : null }));
  });
  const classed = classes.filter((c) => !c.found || c.className !== "");
  if (classed.length === 0) {
    ok(`headless primitives: zero unrequested classes on all ${classes.length} roots (${classes.map((c) => `[data-testid="${c.hook}"]`).join(", ")})`);
  } else {
    bad(`headless primitives: classed roots — ${JSON.stringify(classed)}`);
  }

  if (hpErrors.length === 0) ok("headless primitives: no page errors");
  else bad(`headless primitives: page errors — ${JSON.stringify(hpErrors.slice(0, 3))}`);

  await hp.close();
}

await browser.close();
server.kill();

console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
if (fail > 0) {
  console.log("BROWSER SMOKE FAIL");
  process.exit(1);
}
console.log(skip > 0 ? "BROWSER SMOKE PASS (with skips — absent-artifact degrade paths exercised; run `plugin wasm-island` for full coverage)" : "BROWSER SMOKE PASS");
process.exit(0);
