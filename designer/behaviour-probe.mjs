#!/usr/bin/env node
// designer/behaviour-probe.mjs — the behavior dispatch table's browser gate.
//
// Self-contained like `browser-smoke.mjs`: builds if needed, spawns
// `.build/debug/WebUISmokeTest --port 9124` with a nonce, waits for THAT
// process, drives `/behaviour` in headless Chromium, tears down hard.
//
// Every assertion names the attribute it measures. The page is driven through
// real DOM events and the real websocket — the runtime is never patched, and
// the probe's only in-page writes are user gestures (focus, fill, key presses,
// synthetic drag events) plus observers it installs to count dispatches.
//
// `[SKIP] <reason>` is reserved for environmental gaps (no clipboard grant on
// this host, no chromium). It is never a pass.
//
// Usage: node designer/behaviour-probe.mjs

import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the port is overridable so concurrent workers can each host their own child;
// 9124 is the probe's historic default.
const PORT = Number(process.env.WEBUI_PROBE_PORT || 9124);
const BASE = `http://127.0.0.1:${PORT}`;

let pass = 0;
let fail = 0;
let skip = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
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

async function waitForServer(base, nonce, tries = 60) {
  // the identity header rides the responder-wrapped root alias, not the page
  // scenes: `/behaviour` is a `WebSceneItem.page` and carries no response
  // headers of its own. polling `/` still proves the process answering is THIS
  // child, because one process serves every route.
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(base + "/");
      if (r.ok && r.headers.get("x-webui-smoke-nonce") === nonce) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

const binPath = await (async () => {
  const built = await run("swift", ["build"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-600));
    bad("swift build");
    process.exit(1);
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  return join(shown.out.trim(), "WebUISmokeTest");
})();

console.log("=== behaviour probe ===");
const nonce = randomUUID();
let server = null;
process.on("exit", () => { if (server) { try { server.kill("SIGKILL"); } catch {} } });
server = spawn(binPath, ["--port", String(PORT)], {
  cwd: ROOT,
  stdio: ["ignore", "ignore", "ignore"],
  env: { ...process.env, WEBUI_SMOKE_NONCE: nonce },
});
if (!(await waitForServer(BASE, nonce))) {
  bad("server did not become ready with the probe's own identity (kill any WebUISmokeTest holding :9124 and re-run)");
  process.exit(1);
}
ok("server ready on :9124 (nonce-matched child)");

const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1200, height: 800 } });
let clipboardGranted = true;
try {
  await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: BASE });
} catch {
  clipboardGranted = false;
}

// the fixture's element ids are minted tokens (`i-<8 base36>`); every element a
// check addresses carries its readable hook as `data-testid`, so a selector
// names the hook and an identity assertion reads the hook back off the element.
// `H` builds a selector in this file; `H`/`byHook`/`hookOf` are re-declared in
// the page by FIXTURE_HOOKS, because an evaluate() body cannot close over this
// module's scope.
const H = (hook) => `[data-testid="${hook}"]`;
const FIXTURE_HOOKS = `
  window.H = (hook) => '[data-testid="' + hook + '"]';
  window.byHook = (hook) => document.querySelector(window.H(hook));
  window.hookOf = (el) => (el ? el.getAttribute("data-testid") : null);
  window.draftKey = (hook) => "webui-draft:" + (window.byHook(hook)?.getAttribute("data-draft-id") || "");
`;

await context.addInitScript(FIXTURE_HOOKS);
const page = await context.newPage();

const pageErrors = [];
const consoleErrors = [];
page.on("pageerror", (e) => pageErrors.push(String(e)));
page.on("console", (m) => { if (m.type() === "error") consoleErrors.push(m.text()); });

// the client feature shard is the behavior surface now: the served document
// links one `/__assets/client.<tag>.js` script ahead of the engine, and the
// flat `/ui/webui-engine-ext.js` is neither served nor requested. the first
// assertion reads the shard request; the reload in §21 is a second load and is
// deliberately not re-counted.
const extRequests = [];
const shardResponses = [];
page.on("request", (r) => {
  if (r.url().includes("/ui/webui-engine-ext.js")) extRequests.push(r.url());
});
page.on("response", (r) => {
  if (/\/__assets\/client\.[0-9a-f]{8}\.js/.test(r.url())) shardResponses.push({ url: r.url(), status: r.status() });
});

// the real socket, observed. §24 reads the whole-page refresh's `update`
// fragment from this collector rather than from any runtime hook: the frames
// here are the bytes the server actually sent.
const wsFrames = [];
const wsSent = [];
page.on("websocket", (ws) => ws.on("framereceived", (e) => {
  wsFrames.push(typeof e.payload === "string" ? e.payload : e.payload.toString("utf8"));
}));
page.on("websocket", (ws) => ws.on("framesent", (e) => {
  wsSent.push(typeof e.payload === "string" ? e.payload : e.payload.toString("utf8"));
}));

await page.goto(BASE + "/behaviour", { waitUntil: "domcontentloaded" });
await page.waitForTimeout(700);

// ---------------------------------------------------------------------------
// 0. the client shard: one linked script at boot, 200, carrying the module
//    envelopes, and zero requests to the retired flat ext url.
// ---------------------------------------------------------------------------
{
  for (let i = 0; i < 20 && shardResponses.length === 0; i++) await page.waitForTimeout(100);
  const once = shardResponses.length === 1;
  const served = shardResponses[0]?.status === 200;
  const legacy = extRequests.length === 0;
  let modules = null;
  let bytes = null;
  if (once && served) {
    const response = await fetch(shardResponses[0].url);
    const body = Buffer.from(await response.arrayBuffer());
    bytes = body.length;
    modules = [...new Set([...body.toString("utf8").matchAll(/window\.WebUIEngineExtModules\["([^"]+)"\]=function\(host\)/g)].map((m) => m[1]))];
  }
  if (once && served && legacy && modules && modules.length > 0) {
    ok(`the page links one client shard (${shardResponses[0].url}, 200, ${bytes} B, modules: ${modules.join(", ")}) and requests /ui/webui-engine-ext.js zero times`);
  } else {
    bad(`client shard boot fetch was ${JSON.stringify(shardResponses)} — expected one 200 shard (legacy ext requests ${JSON.stringify(extRequests)}, modules ${JSON.stringify(modules)})`);
  }
}

const $ = (sel) => page.evaluate((s) => {
  const el = document.querySelector(s);
  return el ? { text: (el.textContent || "").trim(), value: el.value ?? null, attrs: Array.from(el.attributes).map((a) => a.name + "=" + a.value) } : null;
}, sel);
const attr = (sel, name) => page.evaluate(([s, n]) => {
  const el = document.querySelector(s);
  return el ? el.getAttribute(n) : null;
}, [sel, name]);
const exists = (sel) => page.evaluate((s) => !!document.querySelector(s), sel);

// a page-side predicate polled to a deadline: a filter, a class flip or a
// hidden-attribute write lands on the engine's own schedule, so one sample is
// a race, never a measurement. the predicate returns `{ ok, ... }`.
async function settled(predicate, arg = undefined, tries = 40) {
  let last = null;
  for (let i = 0; i < tries; i++) {
    last = await page.evaluate(predicate, arg);
    if (last && last.ok) return last;
    await page.waitForTimeout(50);
  }
  return last;
}

// ---------------------------------------------------------------------------
// 1. data-reltime — the §22.9 ladder, painted from the ms epoch.
// ---------------------------------------------------------------------------
{
  const labels = await page.evaluate(() => ["rel-1", "rel-2", "rel-3", "rel-4", "rel-5"]
    .map((id) => (byHook(id)?.textContent || "").trim()));
  const expect = [
    ["1m", "a diff under 60 s paints 1m"],
    ["5m", "a diff under 60 min paints floor(diff/60s)m"],
    ["3h", "a diff under 24 h paints floor(diff/1h)h"],
    ["2d", "calendar days under 7 paint max(days,1)d"],
    ["Jan 1, 20", "an older stamp paints Mon D and appends , YY when the year differs"],
  ];
  expect.forEach(([want, why], i) => {
    if (labels[i] === want) ok(`data-reltime: ${why} (${labels[i]})`);
    else bad(`data-reltime: ${why} — got ${JSON.stringify(labels[i])}, expected ${JSON.stringify(want)}`);
  });
}

// ---------------------------------------------------------------------------
// 2. data-started — floor(s/60):SS, one tick a second, data-elapsed on mount.
// ---------------------------------------------------------------------------
{
  const first = await $ (H("elapsed"));
  const hasElapsed = await page.evaluate(() => byHook("elapsed")?.hasAttribute("data-elapsed") ?? false);
  if (/^2:0\d$|^2:[1-5]\d$/.test(first.text)) ok(`data-started: paints floor(s/60):SS from the epoch (${first.text})`);
  else bad(`data-started: painted ${JSON.stringify(first.text)}, expected floor(s/60):SS around 2:05`);
  if (hasElapsed) ok("data-elapsed: presence is set on mount (engine-written)");
  else bad("data-elapsed: the engine did not write the presence attribute");
  await page.waitForTimeout(1250);
  const second = await $ (H("elapsed"));
  if (second.text !== first.text && /^\d+:\d\d$/.test(second.text)) ok(`data-started: ticks once a second (${first.text} -> ${second.text})`);
  else bad(`data-started: did not tick (${first.text} -> ${second.text})`);
}

// ---------------------------------------------------------------------------
// 3. data-autogrow — the native css hook (WA-16): `textarea[data-autogrow]`
//    carries `field-sizing: content` in the sheet, so the browser grows the
//    field with its content; no client JS writes a height. the server rows
//    fallback (`Autogrow.rows`) is covered by the WebUIServer tests.
// ---------------------------------------------------------------------------
{
  const before = await page.evaluate(() => byHook("grow").getBoundingClientRect().height);
  await page.fill(H("grow"), "line 1\nline 2\nline 3\nline 4\nline 5\nline 6");
  await page.waitForTimeout(160);
  const after = await page.evaluate(() => byHook("grow").getBoundingClientRect().height);
  const sizing = await page.evaluate(() => typeof CSS !== "undefined" && typeof CSS.supports === "function" && CSS.supports("field-sizing: content"));
  if (sizing && after > before + 10) ok(`data-autogrow: the css hook grows the textarea with its content (${Math.round(before)}px -> ${Math.round(after)}px)`);
  else if (!sizing) skipWithReason(`data-autogrow: this engine has no field-sizing; the server rows fallback covers it (${Math.round(before)}px -> ${Math.round(after)}px)`);
  else bad(`data-autogrow: the css hook did not grow the field (${Math.round(before)}px -> ${Math.round(after)}px)`);
  const heightWrite = await page.evaluate(() => byHook("grow").style.height);
  if (heightWrite === "" || heightWrite === "auto") ok("data-autogrow: no client JS writes an inline height on the textarea");
  else bad(`data-autogrow: an inline height was written: ${JSON.stringify(heightWrite)}`);
}

// ---------------------------------------------------------------------------
// 4. data-clamp — min,max enforced on change and blur.
// ---------------------------------------------------------------------------
{
  await page.fill(H("clamp"), "99");
  await page.evaluate(() => byHook("clamp").blur());
  await page.waitForTimeout(80);
  const high = await page.evaluate(() => byHook("clamp").value);
  await page.fill(H("clamp"), "-5");
  await page.evaluate(() => byHook("clamp").dispatchEvent(new Event("change", { bubbles: true })));
  await page.waitForTimeout(80);
  const low = await page.evaluate(() => byHook("clamp").value);
  if (high === "10") ok("data-clamp: a value above max is clamped on blur (99 -> 10)");
  else bad(`data-clamp: blur clamp produced ${JSON.stringify(high)}, expected "10"`);
  if (low === "1") ok("data-clamp: a value below min is clamped on change (-5 -> 1)");
  else bad(`data-clamp: change clamp produced ${JSON.stringify(low)}, expected "1"`);
}

// ---------------------------------------------------------------------------
// 5. data-roving — one tab stop for the group, arrows move focus.
// ---------------------------------------------------------------------------
{
  const initial = await page.evaluate(() => ["rov-1", "rov-2", "rov-3"].map((id) => byHook(id).getAttribute("tabindex")));
  await page.focus(H("rov-1"));
  await page.keyboard.press("ArrowDown");
  await page.waitForTimeout(80);
  const moved = await page.evaluate(() => ({
    active: hookOf(document.activeElement),
    tabs: ["rov-1", "rov-2", "rov-3"].map((id) => byHook(id).getAttribute("tabindex")),
  }));
  if (initial[0] === "0" && initial[1] === "-1" && initial[2] === "-1") ok("data-roving: the group is one tab stop at mount (0,-1,-1)");
  else bad(`data-roving: initial tabindex was ${JSON.stringify(initial)}, expected ["0","-1","-1"]`);
  if (moved.active === "rov-2" && moved.tabs[1] === "0" && moved.tabs[0] === "-1") ok("data-roving: ArrowDown moves focus and the tab stop with it");
  else bad(`data-roving: ArrowDown left ${JSON.stringify(moved)}`);
}

// ---------------------------------------------------------------------------
// 5b. data-roving across a COLLAPSED bucket — the group's one tab stop must be
//     a kid a reader can reach. the tab stop is parked inside bucket 1 (arrow
//     keys), the reader collapses that bucket, and the re-bind patch re-renders
//     the region with bucket 1 closed: `[tabindex="0"]` must land on the first
//     kid in an OPEN bucket, not on kids[0] of the raw query, and Tab must
//     actually reach the group. (a closed `details` still reports a full-size
//     box for its content in this build — `content-visibility: hidden` — so the
//     witness is focus, not geometry.)
// ---------------------------------------------------------------------------
{
  const buckets = () => page.evaluate(() => {
    const kids = ["rov-k1", "rov-k2", "rov-k3", "rov-k4"].map((id) => byHook(id));
    const stops = kids.filter((k) => k && k.getAttribute("tabindex") === "0");
    return {
      tabs: kids.map((k) => (k ? k.getAttribute("tabindex") : null)),
      stops: stops.map((k) => hookOf(k)),
      open1: byHook("fx-bucket-1")?.open ?? null,
      active: hookOf(document.activeElement),
      rebinds: (byHook("fx-roving-state")?.textContent || "").trim(),
    };
  });
  const start = await buckets();
  if (start.tabs[0] === "0" && start.stops.join(",") === "rov-k1" && start.open1 === true) {
    ok(`data-roving: two open buckets are one tab stop at mount (${JSON.stringify(start.tabs)})`);
  } else {
    bad(`data-roving buckets: at mount ${JSON.stringify(start)}`);
  }

  await page.focus(H("rov-k1"));
  await page.keyboard.press("ArrowDown");
  await page.waitForTimeout(80);
  const parked = await buckets();
  if (parked.tabs.join(",") === "-1,0,-1,-1") ok("data-roving: the tab stop moves into the bucket (ArrowDown parks it on #rov-k2)");
  else bad(`data-roving buckets: ArrowDown left ${JSON.stringify(parked)}`);

  // the reader collapses the bucket holding the tab stop — a native details
  // toggle, so the collapse is a gesture, not a probe-side write.
  await page.click(H("fx-bucket-1-sum"));
  await page.waitForTimeout(120);
  const collapsed = await buckets();
  if (collapsed.open1 === false && collapsed.stops.join(",") === "rov-k2") {
    ok("data-roving: collapsing bucket 1 leaves the stale tab stop inside it (#rov-k2) — the state the re-bind must repair");
  } else {
    bad(`data-roving buckets: after the collapse ${JSON.stringify(collapsed)}`);
  }

  await page.click(H("fx-roving-rebind"));
  const rebased = await settled(() => {
    const kids = ["rov-k1", "rov-k2", "rov-k3", "rov-k4"].map((id) => byHook(id));
    const stops = kids.filter((k) => k && k.getAttribute("tabindex") === "0");
    return {
      ok: kids.every((k) => !!k) && stops.length === 1 && hookOf(stops[0]) === "rov-k3",
      tabs: kids.map((k) => (k ? k.getAttribute("tabindex") : null)),
      stamped: kids.every((k) => k && k.hasAttribute("tabindex")),
      stops: stops.map((k) => hookOf(k)),
      open1: byHook("fx-bucket-1")?.open ?? null,
    };
  });
  if (rebased?.ok && rebased.stamped) {
    ok(`data-roving: after the re-bind the one tab stop is the first kid in an OPEN bucket (${rebased.stops.join(",")}; tabs ${JSON.stringify(rebased.tabs)})`);
  } else {
    bad(`data-roving: the re-bound group left ${JSON.stringify(rebased)} — expected one tab stop on #rov-k3 and an explicit stamp on every kid`);
  }

  // the end-to-end witness: a real Tab from bucket 2's summary — the control
  // immediately before the open bucket's rows — lands on the group's tab stop.
  // with the stop on a kid inside the closed bucket nothing in the group is
  // tabbable and the browser leaves the whole list.
  await page.focus(H("fx-bucket-2-sum"));
  await page.keyboard.press("Tab");
  await page.waitForTimeout(120);
  const tabbed = await buckets();
  if (tabbed.active === "rov-k3") {
    ok("data-roving: Tab from bucket 2's summary reaches the re-bound tab stop (#rov-k3) — the collapsed list is still keyboard-reachable");
  } else {
    bad(`data-roving: Tab from bucket 2's summary landed on ${JSON.stringify(tabbed.active)}, expected "rov-k3" — the list is unreachable`);
  }

  // and the arrows walk the rendered kids only: from the tab stop down to k4.
  if (rebased?.ok) {
    await page.focus(H("rov-k3"));
    await page.keyboard.press("ArrowDown");
    await page.waitForTimeout(80);
    const walked = await buckets();
    if (walked.stops.join(",") === "rov-k4") ok("data-roving: the arrow keys walk the open bucket only (k3 -> k4)");
    else bad(`data-roving buckets: ArrowDown after the re-bind left ${JSON.stringify(walked)}`);
  }
}

// ---------------------------------------------------------------------------
// 6. the server table (WA-15) — sort (numeric vs text) + aria-sort, and the
//    filter field. the server owns the order: a header click and a typed query
//    are wired events, and the answer is a fragment patch of the table region
//    whose filter field keeps its stable id (focus survives the patch). the
//    retired `table.js` shard's markers are gone.
// ---------------------------------------------------------------------------
{
  const read = () => page.evaluate(() => ({
    rows: Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r)),
    sorts: ["th-name", "th-size"].map((id) => byHook(id).getAttribute("aria-sort")),
    marker: byHook("table-region")?.hasAttribute("data-table-enhance") ?? null,
    fieldMarker: byHook("table-filter")?.hasAttribute("data-table-filter") ?? null,
    wired: byHook("table-filter")?.getAttribute("data-event") === "input",
  }));
  const start = await read();
  if (start.marker === false && start.fieldMarker === false && start.wired) {
    ok("server table: no retired table marker ships and the filter field is a wired server input");
  } else {
    bad(`server table: the table/filter wiring was ${JSON.stringify(start)}`);
  }

  await page.click(H("th-size"));
  const asc = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r));
    const sorts = ["th-name", "th-size"].map((id) => byHook(id).getAttribute("aria-sort"));
    return { ok: rows.join(",") === "row-a,row-b,row-c" && sorts[1] === "ascending", rows, sorts };
  });
  if (asc?.ok) ok("server table: a header click sorts numerically ascending and the patch marks aria-sort (3,20,100)");
  else bad(`server table: ascending sort produced ${JSON.stringify(asc)}`);

  await page.click(H("th-size"));
  const desc = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r));
    const sorts = ["th-name", "th-size"].map((id) => byHook(id).getAttribute("aria-sort"));
    return { ok: rows.join(",") === "row-c,row-b,row-a" && sorts[1] === "descending", rows, sorts };
  });
  if (desc?.ok) ok("server table: the next click toggles to descending (one toggle per click)");
  else bad(`server table: descending sort produced ${JSON.stringify(desc)}`);

  await page.click(H("th-name"));
  const byName = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r));
    const sorts = ["th-name", "th-size"].map((id) => byHook(id).getAttribute("aria-sort"));
    return { ok: rows.join(",") === "row-a,row-b,row-c" && sorts[0] === "ascending" && sorts[1] === null, rows, sorts };
  });
  if (byName?.ok) ok("server table: a text column sorts by its cell text and moves aria-sort to that header");
  else bad(`server table: text sort produced ${JSON.stringify(byName)}`);

  await page.fill(H("table-filter"), "bet");
  const filtered = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r));
    const focused = document.activeElement && document.activeElement.getAttribute("data-testid") === "table-filter";
    return { ok: rows.join(",") === "row-b", rows, focused };
  });
  if (filtered?.ok) ok("server table: typing in the filter field sends the query and the patch keeps only the matching row");
  else bad(`server table: the filter left ${JSON.stringify(filtered)}, expected ["row-b"]`);
  if (filtered?.focused) ok("server table: the clean morph keeps focus in the filter field across the patch");
  else bad(`server table: focus left the filter field after the patch (${JSON.stringify(filtered)})`);

  await page.fill(H("table-filter"), "");
  const restored = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-table")} tbody tr`)).map((r) => hookOf(r));
    return { ok: rows.length === 3, rows };
  });
  if (restored?.ok) ok("server table: clearing the query restores every row");
  else bad(`server table: clearing the query left ${JSON.stringify(restored)}`);
}

// ---------------------------------------------------------------------------
// 7. data-copy — clipboard + the engine-owned toast.
// ---------------------------------------------------------------------------
if (!clipboardGranted) {
  skipWithReason("data-copy: this host refused the clipboard permission grant — the write path is unexercised (not a pass)");
} else {
  await page.bringToFront();
  await page.click(H("copy-text"));
  await page.waitForTimeout(150);
  let clip = null;
  try { clip = await page.evaluate(() => navigator.clipboard.readText()); } catch { clip = null; }
  const toast = await $ ("[data-webui-toast]");
  if (clip === "pinned text") ok("data-copy: click writes the attribute value to the clipboard");
  else bad(`data-copy: clipboard held ${JSON.stringify(clip)}, expected "pinned text"`);
  if (toast && toast.text === "Copied") ok("data-copy: the engine-owned toast shows Copied");
  else bad(`data-copy: toast was ${JSON.stringify(toast)}`);
  await page.click(H("copy-empty"));
  await page.waitForTimeout(150);
  let clip2 = null;
  try { clip2 = await page.evaluate(() => navigator.clipboard.readText()); } catch { clip2 = null; }
  if (clip2 === "Copy me") ok("data-copy: an empty value copies the element's own text");
  else bad(`data-copy: empty-value copy put ${JSON.stringify(clip2)} on the clipboard`);
  // a copy control inside a <summary>: the activation is the copy, not the
  // disclosure. without the guard the click also toggles the details.
  await page.click(H("copy-in-summary"));
  await page.waitForTimeout(200);
  const inSummary = await page.evaluate(async () => {
    let clip = null;
    try { clip = await navigator.clipboard.readText(); } catch { clip = null; }
    return { clip, open: byHook("fx-copy-details").open };
  });
  if (inSummary.clip === "in summary" && inSummary.open === false) {
    ok("data-copy: a copy control inside a <summary> copies and does not toggle the disclosure");
  } else {
    bad(`data-copy in a summary: ${JSON.stringify(inSummary)}`);
  }

  await page.waitForTimeout(2100);
  if (!(await exists("[data-webui-toast]"))) ok("data-copy: the toast is removed after 2 s");
  else bad("data-copy: the toast outlived its 2 s window");
}

// ---------------------------------------------------------------------------
// 7b. data-copy when the write FAILS. a rejecting `navigator.clipboard.writeText`
//     (and a missing API whose legacy path also refuses) must toast the
//     failure, not `Copied` — the 3.1.0 release called this unprovokable; the
//     injection below is what makes it provokable. the clipboard is restored
//     afterwards so the copy path itself is re-measured, not assumed.
// ---------------------------------------------------------------------------
{
  const toastText = () => page.evaluate(() => (document.querySelector("[data-webui-toast]")?.textContent || "").trim());

  await page.evaluate(() => {
    Object.defineProperty(navigator, "clipboard", {
      configurable: true,
      get: () => ({ writeText: () => Promise.reject(new Error("denied by the probe")) }),
    });
  });
  await page.click(H("copy-fail"));
  await page.waitForTimeout(300);
  const refused = await toastText();
  if (refused === "Copy failed") {
    ok('data-copy: a rejecting clipboard.writeText toasts the FAILURE ("Copy failed"), not Copied');
  } else {
    bad(`data-copy: the rejected write toasted ${JSON.stringify(refused)}, expected "Copy failed"`);
  }

  // no clipboard API at all, and the legacy execCommand refuses too — the shape
  // of a host where nothing can copy.
  await page.evaluate(() => {
    Object.defineProperty(navigator, "clipboard", { configurable: true, get: () => undefined });
    document.execCommand = () => false;
  });
  await page.click(H("copy-nocb"));
  await page.waitForTimeout(300);
  const absent = await toastText();
  if (absent === "Copy failed") {
    ok('data-copy: a missing navigator.clipboard (and a refusing legacy path) toasts the FAILURE, not Copied');
  } else {
    bad(`data-copy: the missing-API copy toasted ${JSON.stringify(absent)}, expected "Copy failed"`);
  }

  await page.evaluate(() => { delete navigator.clipboard; delete document.execCommand; });
  if (clipboardGranted) {
    await page.click(H("copy-text"));
    await page.waitForTimeout(200);
    const restored = await page.evaluate(async () => {
      let clip = null;
      try { clip = await navigator.clipboard.readText(); } catch { clip = null; }
      return { clip, toast: (document.querySelector("[data-webui-toast]")?.textContent || "").trim() };
    });
    if (restored.clip === "pinned text" && restored.toast === "Copied") {
      ok("data-copy: with the clipboard restored, the same control copies and toasts Copied again (the failure path is not a regression)");
    } else {
      bad(`data-copy: after restoring the clipboard ${JSON.stringify(restored)}`);
    }
  }
}

// ---------------------------------------------------------------------------
// 8. data-reorder — synthetic drag reorders, writes the id list, fires change.
// ---------------------------------------------------------------------------
{
  await page.evaluate(() => {
    window.__orderChanges = 0;
    byHook("order-input").addEventListener("change", () => { window.__orderChanges++; });
  });
  const dropped = await page.evaluate(() => {
    const dt = new DataTransfer();
    const a = byHook("item-a");
    const c = byHook("item-c");
    a.dispatchEvent(new DragEvent("dragstart", { bubbles: true, cancelable: true, dataTransfer: dt }));
    const r = c.getBoundingClientRect();
    const opts = { bubbles: true, cancelable: true, dataTransfer: dt, clientY: r.bottom - 1 };
    c.dispatchEvent(new DragEvent("dragover", opts));
    c.dispatchEvent(new DragEvent("drop", opts));
    return {
      order: Array.from(document.querySelectorAll(`${H("reorder")} > li`)).map((li) => hookOf(li)),
      value: byHook("order-input").value.split(",").filter(Boolean)
        .map((id) => hookOf(document.getElementById(id)) || id).join(","),
      changes: window.__orderChanges,
    };
  });
  if (dropped.order.join(",") === "item-b,item-c,item-a") ok("data-reorder: a drop reorders the id-bearing children");
  else bad(`data-reorder: DOM order after drop was ${JSON.stringify(dropped.order)}`);
  if (dropped.value === "item-b,item-c,item-a") ok("data-reorder: the hidden input receives the comma-joined id list");
  else bad(`data-reorder: hidden input held ${JSON.stringify(dropped.value)}`);
  if (dropped.changes >= 1) ok("data-reorder: change is dispatched on that input");
  else bad("data-reorder: no change event was dispatched on the hidden input");
}

// ---------------------------------------------------------------------------
// 9. data-skip-to — focus moves to the target, tabindex added, no navigation.
// ---------------------------------------------------------------------------
{
  await page.click(H("skip"));
  await page.waitForTimeout(150);
  const state = await page.evaluate(() => ({
    active: hookOf(document.activeElement),
    tabindex: byHook("skip-target").getAttribute("tabindex"),
    hash: location.hash,
  }));
  if (state.active === "skip-target") ok("data-skip-to: click moves real focus to the target");
  else bad(`data-skip-to: focus landed on ${JSON.stringify(state.active)}`);
  if (state.tabindex === "-1") ok("data-skip-to: tabindex=-1 is added when the target has none");
  else bad(`data-skip-to: tabindex was ${JSON.stringify(state.tabindex)}`);
  if (state.hash !== H("skip-target")) ok("data-skip-to: the anchor navigation is prevented (the engine owns the move)");
  else bad("data-skip-to: the hash navigation was not prevented");
}

// ---------------------------------------------------------------------------
// 10. data-scroll-to — smooth scroll into view + the 1.4 s flash.
// ---------------------------------------------------------------------------
{
  const started = Date.now();
  await page.click(H("to-target"));
  const flashed = await page.evaluate(() => byHook("scroll-target").hasAttribute("data-scroll-flash"));
  // smooth scroll duration grows with the distance, and this fixture keeps
  // growing: poll the settled position instead of sampling one frame.
  const near = await page.waitForFunction(() => {
    const r = byHook("scroll-target").getBoundingClientRect();
    return Math.abs(r.top) < 400;
  }, null, { timeout: 3000 }).then(() => true).catch(() => false);
  const cleared = await page.waitForFunction(() => !byHook("scroll-target").hasAttribute("data-scroll-flash"), null, { timeout: 4000 }).then(() => true).catch(() => false);
  if (flashed) ok("data-scroll-to: click sets data-scroll-flash on the target");
  else bad("data-scroll-to: data-scroll-flash was not set");
  if (near) ok("data-scroll-to: the target is scrolled into view");
  else bad("data-scroll-to: the target never came into view");
  if (cleared) ok("data-scroll-to: the flash is removed after 1400 ms");
  else bad("data-scroll-to: the flash was still set after 1.7 s");
}

// ---------------------------------------------------------------------------
// 10b. data-scroll-to with an empty value — the document top. dispatched from
//      the bottom of the page by script, because a playwright click would
//      scroll the button into view first and pass on its own.
// ---------------------------------------------------------------------------
{
  await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
  await page.waitForTimeout(120);
  const from = await page.evaluate(() => window.scrollY);
  await page.evaluate(() => {
    byHook("to-top").dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
  });
  await page.waitForTimeout(2000);
  const at = await page.evaluate(() => window.scrollY);
  if (from > 800 && at < 80) ok(`data-scroll-to: an empty value scrolls the document to the top (${Math.round(from)}px -> ${Math.round(at)}px)`);
  else bad(`data-scroll-to: the empty value did not reach the document top (${Math.round(from)}px -> ${Math.round(at)}px)`);
}

// ---------------------------------------------------------------------------
// 10c. the combo panel (WA-15) — the real `WebUIComboBox` markup. the panel is
//      a native popover opened by the chevron's `popovertarget`, the browser
//      owns light dismiss and Escape, and the server filters the options from
//      the field's input event. no `data-filter-list`, no `data-open`.
// ---------------------------------------------------------------------------
{
  const wiring = await page.evaluate(() => {
    const region = document.querySelector(`${H("fx-filter")} .combo`);
    const panel = region ? region.querySelector(".combo__panel") : null;
    const options = region ? Array.from(region.querySelectorAll(".combo__option")) : [];
    const trigger = region ? region.querySelector(".combo__input .dropdown__chevron") : null;
    return {
      region: !!region,
      filterMarker: region ? region.hasAttribute("data-filter-list") : true,
      openMarker: panel ? panel.hasAttribute("data-open") : null,
      popover: panel ? panel.hasAttribute("popover") : false,
      roving: panel ? panel.hasAttribute("data-roving") : false,
      dismiss: panel ? panel.hasAttribute("data-dismiss") : null,
      triggerTarget: trigger ? trigger.getAttribute("popovertarget") : null,
      panelID: panel ? panel.id : null,
      open: panel ? panel.matches(":popover-open") : null,
      display: panel ? getComputedStyle(panel).display : null,
      tabindex: options.map((o) => o.getAttribute("tabindex")),
      role: options.map((o) => o.getAttribute("role")),
      tabStops: options.filter((o) => o.getAttribute("tabindex") === "0").length,
    };
  });
  const native = wiring.region && !wiring.filterMarker && wiring.popover && wiring.roving && !wiring.dismiss &&
    wiring.triggerTarget !== null && wiring.triggerTarget === wiring.panelID &&
    wiring.open === false && wiring.display === "none";
  if (native) ok("combo: the panel is a native popover with the chevron trigger, closed at load — no retired filter or open marker");
  else bad(`combo: the native popover wiring was ${JSON.stringify(wiring)}`);
  if (wiring.role.every((r) => r === "option") && wiring.tabStops === 1 && wiring.tabindex.filter((t) => t === "0").length === 1) {
    ok("data-roving: the combo panel carries the roving group and left exactly one tab stop");
  } else {
    bad(`data-roving on the combo panel was ${JSON.stringify(wiring)}`);
  }

  await page.click(`${H("fx-filter")} .combo .dropdown__chevron`);
  const opened = await settled(() => {
    const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
    return { ok: !!panel && panel.matches(":popover-open") && panel.getClientRects().length > 0,
      open: panel ? panel.matches(":popover-open") : null };
  });
  if (opened?.ok) ok("combo: the chevron's popovertarget opens the native panel");
  else bad(`combo: the trigger did not open the panel: ${JSON.stringify(opened)}`);

  await page.fill(`${H("fx-filter")} .combo input`, "BET");
  const filtered = await settled(() => {
    const options = Array.from(document.querySelectorAll(`${H("fx-filter")} .combo__option`))
      .map((o) => (o.textContent || "").trim());
    return { ok: options.join(",") === "beta", options };
  });
  if (filtered?.ok) ok(`combo: the server filters the options from the field's input event (visible ${JSON.stringify(filtered.options)})`);
  else bad(`combo: filtering left ${JSON.stringify(filtered)}`);

  await page.fill(`${H("fx-filter")} .combo input`, "");
  const restored = await settled(() => {
    const options = Array.from(document.querySelectorAll(`${H("fx-filter")} .combo__option`))
      .map((o) => (o.textContent || "").trim());
    return { ok: options.join(",") === "alpha,beta,gamma", options };
  });
  if (restored?.ok) ok("combo: clearing the input restores every option");
  else bad(`combo: clearing the input left ${JSON.stringify(restored)}`);
}

// ---------------------------------------------------------------------------
// 10d. the external-source filter panel (WA-15) — the query lives in a
//      composer outside the list; the server owns the filtering and the
//      `{value} ` template write-back. the retired `data-filter-*` markers are
//      gone: the composer is a wired input and each item is a wired button.
// ---------------------------------------------------------------------------
{
  const wiring = await page.evaluate(() => {
    const box = byHook("fx-composer");
    const el = byHook("fx-palette");
    const items = el ? Array.from(el.querySelectorAll("[role=menuitem]")) : [];
    return {
      composerWired: !!box && box.getAttribute("data-event") === "input" && box.hasAttribute("data-component-id"),
      markers: el ? ["data-filter-list", "data-filter-insert", "data-filter-template", "data-filter-clear"].filter((a) => el.hasAttribute(a)) : ["missing"],
      items: items.map((i) => (i.textContent || "").trim()),
      wiredItems: items.filter((i) => i.hasAttribute("data-component-id") && i.getAttribute("data-event") === "click").length,
    };
  });
  const wired = wiring.composerWired && wiring.markers.length === 0 &&
    wiring.items.join(",") === "hello,help,world" && wiring.wiredItems === 3;
  if (wired) {
    ok(`filter panel: the composer carries the input wire, the three items are wired click controls and no retired filter marker ships`);
  } else {
    bad(`filter panel source/write-back wiring was ${JSON.stringify(wiring)}`);
  }

  // typing in the composer filters the palette's items on the server.
  await page.fill(H("fx-composer"), "hel");
  const filtered = await settled(() => {
    const items = Array.from(document.querySelectorAll(`${H("fx-palette")} [role=menuitem]`));
    const visible = items.map((i) => (i.textContent || "").trim());
    return { ok: visible.join(",") === "hello,help", visible };
  });
  if (filtered && filtered.ok) {
    ok(`filter panel: typing in the external source filters the items on the server (visible ${filtered.visible.join(",")})`);
  } else {
    bad(`filter panel: the external source left ${JSON.stringify(filtered)}`);
  }

  // a click selects: the server strips the typed run and inserts the template
  // at the end of the value it received (the wire carries the value, not a
  // caret offset).
  await page.click(H("fx-item-help"));
  const clicked = await settled(() => {
    const box = byHook("fx-composer");
    return { ok: box.value === "help ", value: box.value };
  });
  if (clicked && clicked.ok) {
    ok(`filter panel: a click writes "${clicked.value}" — the typed run stripped, the template inserted`);
  } else {
    bad(`filter panel: after the click the composer read ${JSON.stringify(clicked)}, expected "help "`);
  }

  // Enter on a focused item selects it too (the item is a real button, and the
  // keydown routes to the same server handler as the click).
  await page.fill(H("fx-composer"), "wor");
  await settled(() => {
    const items = Array.from(document.querySelectorAll(`${H("fx-palette")} [role=menuitem]`))
      .map((i) => (i.textContent || "").trim());
    return { ok: items.join(",") === "world", items };
  });
  await page.focus(H("fx-item-world"));
  await page.keyboard.press("Enter");
  const entered = await settled(() => {
    const box = byHook("fx-composer");
    return { ok: box.value === "world ", value: box.value };
  });
  if (entered && entered.ok) ok(`filter panel: Enter on a focused item writes it back ("${entered.value}")`);
  else bad(`filter panel: Enter left the composer at ${JSON.stringify(entered)}, expected "world "`);
}

// ---------------------------------------------------------------------------
// 10g. the token-form filter panel (WA-15) — a composer slash menu. the query
//      is the last whitespace-delimited token of the field with `/` stripped,
//      the server opens the native popover panel (its `data-popover` marker is
//      the boot bridge's server-open signal) only while that token starts with
//      `/`, and a selection replaces the whole token — prefix included.
// ---------------------------------------------------------------------------
{
  const wiring = await page.evaluate(() => {
    const el = byHook("fx-slash");
    const panel = el ? el.querySelector(".combo__panel") : null;
    const box = byHook("fx-slash-composer");
    return {
      markers: el ? ["data-filter-list", "data-filter-insert", "data-filter-template", "data-filter-clear"].filter((a) => el.hasAttribute(a)) : ["missing"],
      popover: panel ? panel.hasAttribute("popover") : false,
      openAtLoad: panel ? panel.matches(":popover-open") : null,
      wired: !!box && box.getAttribute("data-event") === "input",
    };
  });
  if (wiring.markers.length === 0 && wiring.popover && wiring.openAtLoad === false && wiring.wired) {
    ok("filter panel token: no retired marker ships, the panel is a native popover closed at load and the composer is a wired input");
  } else {
    bad(`filter panel token wiring was ${JSON.stringify(wiring)}`);
  }

  // one page-side read of the whole slash-menu state, polled to a deadline.
  const slash = async (want, tries = 40) => {
    let last = null;
    for (let i = 0; i < tries; i++) {
      last = await page.evaluate(() => {
        const panel = document.querySelector(`${H("fx-slash")} .combo__panel`);
        const box = byHook("fx-slash-composer");
        const items = Array.from(document.querySelectorAll(`${H("fx-slash")} .combo__option`));
        return {
          open: !!panel && panel.matches(":popover-open"),
          marker: !!panel && panel.hasAttribute("data-popover"),
          display: panel ? getComputedStyle(panel).display : null,
          visible: items.map((i) => (i.textContent || "").trim()),
          value: box.value,
        };
      });
      const openOK = want.open === undefined || want.open === last.open;
      const visibleOK = want.visible === undefined || want.visible.join(",") === last.visible.join(",");
      const valueOK = want.value === undefined || want.value === last.value;
      if (openOK && visibleOK && valueOK) return { ok: true, ...last };
      await page.waitForTimeout(50);
    }
    return { ok: false, ...last };
  };

  // a token without the prefix is not a query: closed, and every item visible.
  await page.fill(H("fx-slash-composer"), "hel");
  const ungated = await slash({ open: false, visible: ["hello", "help", "world"] });
  if (ungated.ok && ungated.display === "none") ok("filter panel token: a token without the prefix leaves the panel closed and every item visible");
  else bad(`filter panel token: "hel" left ${JSON.stringify(ungated)}`);

  // the prefix gates, the server opens the native panel and filters on "hel".
  await page.fill(H("fx-slash-composer"), "/hel");
  const gated = await slash({ open: true, visible: ["hello", "help"] });
  if (gated.ok && gated.display === "block" && gated.marker) ok(`filter panel token: "/hel" opens the native panel (data-popover) and filters on "hel" (visible ${gated.visible.join(",")})`);
  else bad(`filter panel token: "/hel" left ${JSON.stringify(gated)}`);

  // an earlier token is not the query: the LAST token is.
  await page.fill(H("fx-slash-composer"), "hello /wor");
  const lastToken = await slash({ open: true, visible: ["world"] });
  if (lastToken.ok) ok('filter panel token: "hello /wor" queries the last token, not the whole field');
  else bad(`filter panel token: "hello /wor" left ${JSON.stringify(lastToken)}`);

  // a bare prefix is an empty query, which still opens.
  await page.fill(H("fx-slash-composer"), "/");
  const barePrefix = await slash({ open: true, visible: ["hello", "help", "world"] });
  if (barePrefix.ok) ok("filter panel token: a bare prefix opens the panel with every item visible (the query is empty)");
  else bad(`filter panel token: "/" left ${JSON.stringify(barePrefix)}`);

  // a later token without the prefix closes it again — the field's last token is the scope.
  await page.fill(H("fx-slash-composer"), "/hel x");
  const later = await slash({ open: false, visible: ["hello", "help", "world"] });
  if (later.ok) ok('filter panel token: "/hel x" is closed — the last token ends in "x", which has no prefix');
  else bad(`filter panel token: "/hel x" left ${JSON.stringify(later)}`);

  // a selection replaces the whole token — prefix included.
  await page.fill(H("fx-slash-composer"), "/hel");
  await settled(() => {
    const panel = document.querySelector(`${H("fx-slash")} .combo__panel`);
    return { ok: !!panel && panel.matches(":popover-open") };
  });
  await page.click(H("fx-slash-hello"));
  const inserted = await slash({ open: false, value: "hello " });
  if (inserted.ok) ok(`filter panel token: the selection replaced the whole token ("${inserted.value}")`);
  else bad(`filter panel token: the click wrote ${JSON.stringify(inserted)}, expected "hello "`);

  // the same write-back from a token at the end of the field: no prefix survives.
  await page.fill(H("fx-slash-composer"), "hello /wor");
  await settled(() => {
    const items = Array.from(document.querySelectorAll(`${H("fx-slash")} .combo__option`))
      .map((i) => (i.textContent || "").trim());
    return { ok: items.join(",") === "world", items };
  });
  await page.click(H("fx-slash-world"));
  const replaced = await slash({ open: false, value: "hello world " });
  if (replaced.ok) ok(`filter panel token: "${replaced.value}" — the prefix went with the token, and the panel closed`);
  else bad(`filter panel token: the end-of-field click wrote ${JSON.stringify(replaced)}, expected "hello world "`);
}


// ---------------------------------------------------------------------------
// 10h. the token form inside a form — the server KEYBOARD contract. while the
//      panel is open and a row is highlighted, Enter in the source field
//      selects the highlighted row on the server and the submit the
//      submit-on-enter hook fires for that key is consumed; ArrowDown/ArrowUp
//      move the highlight. the echo `#fx-slash2-out` is the counter-evidence:
//      it stays at 0 through the selection and moves only for a plain Enter.
// ---------------------------------------------------------------------------
{
  const menu = () => page.evaluate(() => {
    const panel = document.querySelector(`${H("fx-slash2")} .combo__panel`);
    const box = byHook("fx-slash2-composer");
    const rows = Array.from(document.querySelectorAll(`${H("fx-slash2")} .combo__option`));
    const lit = rows.filter((r) => r.hasAttribute("data-highlight"));
    const active = box.getAttribute("aria-activedescendant");
    return {
      open: !!panel && panel.matches(":popover-open"),
      visible: rows.map((r) => (r.textContent || "").trim()),
      lit: lit.map((r) => hookOf(r)),
      activeDescendant: active ? hookOf(document.getElementById(active)) : null,
      value: box.value,
      out: (byHook("fx-slash2-out")?.textContent || "").trim(),
    };
  });

  await page.fill(H("fx-slash2-composer"), "/hel");
  const opened = await settled(() => {
    const panel = document.querySelector(`${H("fx-slash2")} .combo__panel`);
    const rows = Array.from(document.querySelectorAll(`${H("fx-slash2")} .combo__option`));
    const lit = rows.filter((r) => r.hasAttribute("data-highlight"));
    const box = byHook("fx-slash2-composer");
    const active = box.getAttribute("aria-activedescendant");
    return {
      ok: !!panel && panel.matches(":popover-open") && lit.length === 1 && hookOf(lit[0]) === "fx-slash2-hello" &&
        active !== null && hookOf(document.getElementById(active)) === "fx-slash2-hello",
      open: !!panel && panel.matches(":popover-open"),
      visible: rows.map((r) => (r.textContent || "").trim()),
      lit: lit.map((r) => hookOf(r)),
      activeDescendant: active ? hookOf(document.getElementById(active)) : null,
    };
  });
  if (opened?.ok) {
    ok(`filter panel token: the server opens the panel with its first matching row highlighted (${JSON.stringify(opened.lit)}, aria-activedescendant=${JSON.stringify(opened.activeDescendant)})`);
  } else {
    bad(`filter panel token: "/hel" left ${JSON.stringify(opened)} — expected one highlighted row (#fx-slash2-hello)`);
  }

  await page.focus(H("fx-slash2-composer"));
  await page.keyboard.press("ArrowDown");
  const down = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-slash2")} .combo__option`));
    const lit = rows.filter((r) => r.hasAttribute("data-highlight")).map((r) => hookOf(r));
    const box = byHook("fx-slash2-composer");
    const active = box.getAttribute("aria-activedescendant");
    return { ok: lit.join(",") === "fx-slash2-help" && active !== null && hookOf(document.getElementById(active)) === "fx-slash2-help", lit, active: active ? hookOf(document.getElementById(active)) : null };
  });
  if (down?.ok) ok("filter panel token: ArrowDown sends the key and the server moves the highlight to the next row (#fx-slash2-help)");
  else bad(`filter panel token: ArrowDown from the field left ${JSON.stringify(down)}`);

  await page.keyboard.press("ArrowUp");
  const up = await settled(() => {
    const rows = Array.from(document.querySelectorAll(`${H("fx-slash2")} .combo__option`));
    const lit = rows.filter((r) => r.hasAttribute("data-highlight")).map((r) => hookOf(r));
    const box = byHook("fx-slash2-composer");
    const active = box.getAttribute("aria-activedescendant");
    return { ok: lit.join(",") === "fx-slash2-hello" && active !== null && hookOf(document.getElementById(active)) === "fx-slash2-hello", lit };
  });
  if (up?.ok) ok("filter panel token: ArrowUp moves it back (#fx-slash2-hello)");
  else bad(`filter panel token: ArrowUp from the field left ${JSON.stringify(up)}`);

  // Enter selects the highlighted row; the submit frame the hook fires for
  // that key is consumed by the selection, so the echo stays at 0. the field
  // is still focused, so the clean morph keeps the typed value until blur and
  // then adopts the server's selection (WA-13's focused-typing rule).
  await page.keyboard.press("Enter");
  const closed = await settled(() => {
    const panel = document.querySelector(`${H("fx-slash2")} .combo__panel`);
    const out = (byHook("fx-slash2-out")?.textContent || "").trim();
    return { ok: !(panel && panel.matches(":popover-open")) && out === "submits: 0", out };
  });
  await page.evaluate(() => document.activeElement && document.activeElement.blur());
  const selected = await settled(() => {
    const box = byHook("fx-slash2-composer");
    const out = (byHook("fx-slash2-out")?.textContent || "").trim();
    return {
      ok: box.value === "hello " && out === "submits: 0",
      value: box.value,
      out,
    };
  });
  if (selected?.ok && closed?.ok) {
    ok('filter panel token: Enter selected the highlighted row ("hello ") and the form did NOT submit (submits: 0)');
  } else {
    bad(`filter panel token: Enter in the field left ${JSON.stringify({ selected, closed })} — expected value "hello ", submits: 0`);
  }

  // and the same field still submits when nothing is highlighted: the consumed
  // Enter is the panel's, not a broken form.
  await page.fill(H("fx-slash2-composer"), "plain text");
  await page.keyboard.press("Enter");
  const submitted = await settled(() => {
    const out = (byHook("fx-slash2-out")?.textContent || "").trim();
    return { ok: out === "submits: 1", out };
  });
  if (submitted?.ok) ok("filter panel token: with the panel closed, Enter in the same field submits as before (submits: 1)");
  else bad(`filter panel token: the plain Enter left ${JSON.stringify(submitted)} — the form must still submit`);
}

// ---------------------------------------------------------------------------
// 10e. the combo's native open state — the panel is a native popover (WA-15
//      retired the filter shard's `data-open`). the chevron's `popovertarget`
//      opens it, Escape and an outside click close it, and a fresh page whose
//      first gesture is the trigger opens it exactly the same way.
// ---------------------------------------------------------------------------
{
  await page.click(`${H("fx-filter")} .combo .dropdown__chevron`);
  const opened = await settled(() => {
    const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
    return { ok: !!panel && panel.matches(":popover-open") && panel.getClientRects().length > 0,
      open: panel ? panel.matches(":popover-open") : null, display: panel ? getComputedStyle(panel).display : null };
  });
  if (opened && opened.ok) ok("native popover: the trigger opens the combo panel (attribute state, panel on screen)");
  else bad(`native popover: the trigger left the combo panel ${JSON.stringify(opened)}`);

  await page.keyboard.press("Escape");
  const escaped = await settled(() => {
    const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
    return { ok: !!panel && !panel.matches(":popover-open") && getComputedStyle(panel).display === "none",
      open: panel ? panel.matches(":popover-open") : null, display: panel ? getComputedStyle(panel).display : null };
  });
  if (escaped && escaped.ok) ok("native popover: Escape closes the combo panel");
  else bad(`native popover: Escape left ${JSON.stringify(escaped)}, expected the panel closed`);

  await page.click(`${H("fx-filter")} .combo .dropdown__chevron`);
  await settled(() => {
    const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
    return { ok: !!panel && panel.matches(":popover-open") };
  });
  await page.click(`${H("roving")} button`);
  const dismissed = await settled(() => {
    const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
    return { ok: !!panel && !panel.matches(":popover-open"), open: panel ? panel.matches(":popover-open") : null };
  });
  if (dismissed && dismissed.ok) ok("native popover: a click outside closes the combo panel (light dismiss)");
  else bad(`native popover: an outside click left the panel ${JSON.stringify(dismissed)}`);

  // a fresh page whose FIRST gesture is the trigger opens the same way.
  const freshPage = await context.newPage();
  await freshPage.goto(BASE + "/behaviour", { waitUntil: "domcontentloaded" });
  await freshPage.waitForTimeout(900);
  await freshPage.click(`${H("fx-filter")} .combo .dropdown__chevron`);
  const freshPoll = async (wantOpen) => {
    for (let i = 0; i < 40; i++) {
      const open = await freshPage.evaluate(() => {
        const panel = document.querySelector(`${H("fx-filter")} .combo__panel`);
        return !!panel && panel.matches(":popover-open");
      });
      if (open === wantOpen) return { ok: true, open };
      await freshPage.waitForTimeout(50);
    }
    return { ok: false, open: !wantOpen };
  };
  const freshOpen = await freshPoll(true);
  await freshPage.keyboard.press("Escape");
  const freshClosed = await freshPoll(false);
  if (freshOpen?.ok && freshClosed?.ok) {
    ok("native popover: on a fresh page the trigger opens the combo panel and Escape closes it");
  } else {
    bad(`native popover: the fresh-page combo left ${JSON.stringify({ freshOpen, freshClosed })}`);
  }
  await freshPage.close();
}

// ---------------------------------------------------------------------------
// 10f. the drawer is a native modal <dialog> (the real `Drawer` component). the
//      open control is a server control: its click re-renders the page with the
//      `<dialog data-dialog>`, and the WA-10 bridge promotes it with showModal().
//      the browser owns the top layer, the inert background, Escape, the
//      backdrop and focus restore; the close control is a `form method="dialog"`
//      submit, and Escape, the backdrop and the close control all fire the one
//      declared close event whose handler removes the drawer.
// ---------------------------------------------------------------------------
{
  const drawerPage = await context.newPage();
  const drawerErrors = [];
  drawerPage.on("pageerror", (e) => drawerErrors.push(String(e)));
  await drawerPage.setViewportSize({ width: 600, height: 800 });
  await drawerPage.goto(BASE + "/behaviour?drawer=1", { waitUntil: "domcontentloaded" });
  await drawerPage.waitForTimeout(900);

  // a drawer-page predicate polled to a deadline — the server round trip lands
  // the patch on its own schedule, so one sample is a race.
  const drawerSettled = async (predicate, tries = 60) => {
    let last = null;
    for (let i = 0; i < tries; i++) {
      last = await drawerPage.evaluate(predicate);
      if (last && last.ok) return last;
      await drawerPage.waitForTimeout(50);
    }
    return last;
  };
  const drawerRead = () => drawerPage.evaluate(() => {
    const dialog = byHook("fx-drawer");
    const active = document.activeElement;
    return {
      present: !!dialog,
      state: (byHook("fx-drawer-state")?.textContent || "").trim(),
      focus: hookOf(active) || null,
      modals: document.querySelectorAll("dialog:modal").length,
    };
  });

  const atLoad = await drawerRead();
  if (!atLoad.present && atLoad.state === "drawer: closed") {
    ok("drawer: closed at load — the Drawer renders only while the server state is open (no <dialog> in the page)");
  } else {
    bad(`drawer: at load the drawer was ${JSON.stringify(atLoad)}`);
  }

  await drawerPage.click(H("fx-drawer-open"));
  const opened = await drawerSettled(() => {
    const dialog = byHook("fx-drawer");
    if (!dialog) { return { ok: false, present: false } }
    const panel = dialog.querySelector(".drawer__panel");
    const active = document.activeElement;
    const rect = dialog.getBoundingClientRect();
    let hit = null;
    if (rect.width > 0 && rect.height > 0) {
      hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    }
    const form = dialog.querySelector('form[method="dialog"]');
    const closeButton = form ? form.querySelector('button[type="submit"]') : null;
    return {
      ok: dialog.tagName === "DIALOG" && dialog.hasAttribute("data-dialog") && dialog.open === true &&
        dialog.matches(":modal") && !!panel && dialog.contains(active) &&
        !!hit && (hit === dialog || dialog.contains(hit)) &&
        !!closeButton && dialog.getAttribute("data-dialog-close") === (closeButton.id || "") &&
        !dialog.hasAttribute("data-open") && !dialog.hasAttribute("data-dismiss"),
      tag: dialog.tagName,
      dataDialog: dialog.hasAttribute("data-dialog"),
      open: dialog.open,
      modal: dialog.matches(":modal"),
      panel: !!panel,
      focus: active ? (active.id || active.tagName) : null,
      inside: !!panel && panel.contains(active),
      topLayer: !!hit && (hit === dialog || dialog.contains(hit)),
      closeTarget: dialog.getAttribute("data-dialog-close"),
      closeButton: closeButton ? closeButton.id : null,
      form: !!form,
      declared: dialog.getAttribute("data-component-id") || null,
      state: (byHook("fx-drawer-state")?.textContent || "").trim(),
    };
  });
  if (opened && opened.ok && opened.state === "drawer: open") {
    ok(`drawer: the open control renders a native modal <dialog data-dialog> in the top layer (:modal, focus inside on ${opened.focus}, close target ${opened.closeTarget} = the form method=dialog submit, declared close event on the dialog)`);
  } else {
    bad(`drawer: the opened drawer was ${JSON.stringify(opened)}`);
  }

  // Escape: the browser cancels the dialog, the bridge maps close onto the
  // declared event, the server removes the drawer and focus returns to the
  // open control.
  await drawerPage.keyboard.press("Escape");
  const byEscape = await drawerSettled(() => ({
    ok: !byHook("fx-drawer") && document.querySelectorAll("dialog:modal").length === 0 &&
      (byHook("fx-drawer-state")?.textContent || "").trim() === "drawer: closed" &&
      hookOf(document.activeElement) === "fx-drawer-open",
    present: !!byHook("fx-drawer"),
    modals: document.querySelectorAll("dialog:modal").length,
    state: (byHook("fx-drawer-state")?.textContent || "").trim(),
    focus: hookOf(document.activeElement) || null,
  }));
  if (byEscape && byEscape.ok) ok("drawer: Escape closes the native dialog, the declared event removes the drawer, and focus returns to the open control");
  else bad(`drawer: Escape left ${JSON.stringify(byEscape)}`);

  // the close control: a form method=dialog submit — the browser closes the
  // dialog, the close event fires the same declared event.
  await drawerPage.click(H("fx-drawer-open"));
  await drawerSettled(() => ({ ok: !!byHook("fx-drawer") && byHook("fx-drawer").matches(":modal") }));
  await drawerPage.click(`${H("fx-drawer")} .drawer__close`);
  const byClose = await drawerSettled(() => ({
    ok: !byHook("fx-drawer") && document.querySelectorAll("dialog:modal").length === 0 &&
      (byHook("fx-drawer-state")?.textContent || "").trim() === "drawer: closed" &&
      hookOf(document.activeElement) === "fx-drawer-open",
    present: !!byHook("fx-drawer"),
    state: (byHook("fx-drawer-state")?.textContent || "").trim(),
    focus: hookOf(document.activeElement) || null,
  }));
  if (byClose && byClose.ok) ok("drawer: the form method=dialog close control closes the dialog, sends the declared event, and returns focus to the open control");
  else bad(`drawer: the close control left ${JSON.stringify(byClose)}`);

  // a click on the backdrop (the ::backdrop) targets the dialog itself: the
  // bridge calls close(), the close event carries the declared event. the
  // dialog must be laid out before (5,5) hit-tests to it, so settle on the hit.
  await drawerPage.click(H("fx-drawer-open"));
  await drawerSettled(() => {
    const dialog = byHook("fx-drawer");
    if (!dialog || !dialog.matches(":modal")) { return { ok: false } }
    const hit = document.elementFromPoint(5, 5);
    return { ok: !!hit && hit === dialog, hit: hit ? hit.tagName : null };
  });
  await drawerPage.mouse.click(5, 5);
  const byBackdrop = await drawerSettled(() => ({
    ok: !byHook("fx-drawer") && document.querySelectorAll("dialog:modal").length === 0 &&
      (byHook("fx-drawer-state")?.textContent || "").trim() === "drawer: closed" &&
      hookOf(document.activeElement) === "fx-drawer-open",
    present: !!byHook("fx-drawer"),
    state: (byHook("fx-drawer-state")?.textContent || "").trim(),
    focus: hookOf(document.activeElement) || null,
  }));
  if (byBackdrop && byBackdrop.ok) ok("drawer: a backdrop click closes the dialog, sends the declared event, and returns focus to the open control");
  else bad(`drawer: the backdrop click left ${JSON.stringify(byBackdrop)}`);

  // the native invoker door (WA-16): an always-rendered Drawer beside a
  // DrawerToggleButton without onOpen — the toggle's commandfor makes the
  // dialog command-managed, so it is closed at load, the invoker opens it
  // modally, Escape closes it, the declared close event bumps the server
  // readout, and focus returns to the invoker.
  const nativeAtLoad = await drawerPage.evaluate(() => {
    const dialog = byHook("fx-native-drawer");
    const toggle = byHook("fx-native-drawer-open");
    return {
      present: !!dialog,
      open: dialog ? dialog.open : null,
      modal: dialog ? dialog.matches(":modal") : null,
      toggle: !!toggle,
      commandfor: toggle ? toggle.getAttribute("commandfor") : null,
      command: toggle ? toggle.getAttribute("command") : null,
      dialogID: dialog ? dialog.id : null,
      wired: toggle ? !!toggle.getAttribute("data-component-id") : null,
    };
  });
  if (nativeAtLoad.present && nativeAtLoad.toggle && nativeAtLoad.open === false && nativeAtLoad.modal === false &&
      nativeAtLoad.command === "show-modal" && nativeAtLoad.commandfor === nativeAtLoad.dialogID && nativeAtLoad.wired === false) {
    ok("drawer toggle: the always-rendered drawer is command-managed and closed at load (commandfor names the dialog, command=show-modal, no wired click)");
  } else {
    bad(`drawer toggle: at load ${JSON.stringify(nativeAtLoad)}`);
  }

  await drawerPage.click(H("fx-native-drawer-open"));
  const nativeOpened = await drawerSettled(() => {
    const dialog = byHook("fx-native-drawer");
    if (!dialog) { return { ok: false } }
    const active = document.activeElement;
    return {
      ok: dialog.open === true && dialog.matches(":modal") && dialog.contains(active),
      open: dialog.open,
      modal: dialog.matches(":modal"),
      focus: active ? (active.id || active.tagName) : null,
      inside: dialog.contains(active),
    };
  });
  if (nativeOpened && nativeOpened.ok) ok(`drawer toggle: clicking the invoker opens the drawer modally with focus inside (${nativeOpened.focus})`);
  else bad(`drawer toggle: click produced ${JSON.stringify(nativeOpened)}`);

  await drawerPage.keyboard.press("Escape");
  const nativeClosed = await drawerSettled(() => {
    const dialog = byHook("fx-native-drawer");
    const count = (byHook("fx-native-drawer-state")?.textContent || "").trim();
    return {
      ok: !!dialog && dialog.open === false && !dialog.matches(":modal") && count === "native closes: 1" &&
        hookOf(document.activeElement) === "fx-native-drawer-open",
      open: dialog ? dialog.open : null,
      state: count,
      focus: hookOf(document.activeElement) || null,
      present: !!dialog,
    };
  });
  if (nativeClosed && nativeClosed.ok) ok("drawer toggle: Escape closes the dialog, the declared close event reaches the server, and focus returns to the invoker");
  else bad(`drawer toggle: Escape left ${JSON.stringify(nativeClosed)}`);

  // two native popover panels: the patch lands layer b server-open and removes
  // layer a's server-open marker, so the bridge shows the marked one and hides
  // the panel it opened whose marker is gone.
  await drawerPage.evaluate(() => byHook("open-a").click());
  const panelA = await drawerSettled(() => {
    const a = byHook("layer-a");
    return {
      ok: !!a && a.matches(":popover-open") && !a.hasAttribute("data-open") && !a.hasAttribute("data-dismiss"),
      present: !!a,
      open: !!a && a.matches(":popover-open"),
      popover: !!a && a.hasAttribute("popover"),
    };
  });
  if (panelA && panelA.ok) ok("popover: a server-open panel (bare data-popover) is shown by the boot bridge after the patch (:popover-open, native popover)");
  else bad(`popover: the patched panel A was ${JSON.stringify(panelA)}`);

  await drawerPage.evaluate(() => byHook("open-b").click());
  const twoPanels = await drawerSettled(() => {
    const a = byHook("layer-a");
    const b = byHook("layer-b");
    return {
      ok: !!a && !!b && b.matches(":popover-open") && !a.matches(":popover-open") && a.hasAttribute("popover"),
      a: !!a && a.matches(":popover-open"),
      b: !!b && b.matches(":popover-open"),
    };
  });
  if (twoPanels && twoPanels.ok) ok("popover: the bridge shows the newly marked panel and hides the one it opened whose server-open marker is gone (the panel keeps its popover attribute)");
  else bad(`popover: the two-panel patch left ${JSON.stringify(twoPanels)}`);

  await drawerPage.keyboard.press("Escape");
  await drawerPage.waitForTimeout(250);
  const afterEscape = await drawerPage.evaluate(() => ({
    a: !!byHook("layer-a") && byHook("layer-a").matches(":popover-open"),
    b: !!byHook("layer-b") && byHook("layer-b").matches(":popover-open"),
    open: document.querySelectorAll(":popover-open").length,
  }));
  if (!afterEscape.a && !afterEscape.b && afterEscape.open === 0) {
    ok("popover: Escape closes the open native popover panel (no layer stack, no data-open)");
  } else {
    bad(`popover: Escape left ${JSON.stringify(afterEscape)}`);
  }
  await drawerPage.evaluate(() => { const control = byHook("close-b"); if (control) { control.click(); } });
  await drawerPage.waitForTimeout(350);
  await drawerPage.evaluate(() => { const control = byHook("close-a"); if (control) { control.click(); } });
  await drawerPage.waitForTimeout(400);

  if (drawerErrors.length === 0) ok("drawer: no uncaught page exceptions while driving the native dialog");
  else bad(`drawer: uncaught page exceptions while driving the native dialog: ${drawerErrors.join(" | ")}`);
  await drawerPage.close();
}


// ---------------------------------------------------------------------------
// 11. data-scrollspy — the section in view marks its own anchor.
// ---------------------------------------------------------------------------
{
  // the page scrolls smooth (the sheet's default), so a fixed wait samples
  // mid-animation: poll the marker to a deadline instead of reading one frame.
  await page.evaluate(() => byHook("sec-c").scrollIntoView({ block: "start" }));
  const atC = await settled(() => ({
    ok: byHook("spy-link-c").getAttribute("aria-current") === "true" &&
      byHook("spy-link-a").getAttribute("aria-current") === null,
    cur: ["spy-link-a", "spy-link-b", "spy-link-c"].map((id) => byHook(id).getAttribute("aria-current")),
    y: Math.round(window.scrollY),
    tops: ["sec-a", "sec-b", "sec-c"].map((id) => Math.round(byHook(id).getBoundingClientRect().top)),
  }));
  await page.evaluate(() => byHook("sec-a").scrollIntoView({ block: "start" }));
  const atA = await settled(() => {
    const cur = ["spy-link-a", "spy-link-b", "spy-link-c"].map((id) => byHook(id).getAttribute("aria-current"));
    return { ok: cur[0] === "true" && cur[2] === null, cur, y: Math.round(window.scrollY) };
  });
  if (atC && atC.ok) ok("data-scrollspy: the section in view marks its anchor aria-current=true");
  else bad(`data-scrollspy: at section C the anchors were ${JSON.stringify(atC)}`);
  if (atA && atA.ok) ok("data-scrollspy: scrolling back moves the current marker (the old one is cleared)");
  else bad(`data-scrollspy: at section A the anchors were ${JSON.stringify(atA)}`);
}

// ---------------------------------------------------------------------------
// 12. inline edit — server phases (WA-16): the edit control asks the server to
//     enter editing; the patch renders the root with `data-editing` and the
//     editing input with `data-focus-on-appear` (focus lands in it, caret at
//     the end); the cancel is a native reset; the save is the editing form's
//     submit (the value rides the named field).
// ---------------------------------------------------------------------------
{
  await page.click(H("inline-edit"));
  const entered = await settled(() => {
    const root = byHook("inline");
    const input = document.querySelector(`${H("inline")} input`);
    const active = document.activeElement;
    return {
      ok: !!root && root.hasAttribute("data-editing") && !!input && active === input && input.value === "untitled",
      editing: root ? root.hasAttribute("data-editing") : null,
      active: active ? (active.id || active.tagName) : null,
      value: input ? input.value : null,
      focusMarker: input ? input.hasAttribute("data-focus-on-appear") : null,
      form: !!document.querySelector(`${H("inline")} form[data-component-id]`),
    };
  });
  if (entered && entered.ok && entered.focusMarker && entered.form) {
    ok("inline edit: the edit control enters the server editing phase (data-editing, the editing form, the input focused with the committed value)");
  } else {
    bad(`inline edit: entry produced ${JSON.stringify(entered)}`);
  }

  await page.fill(`${H("inline")} input`, "renamed by the probe");
  await page.click(`${H("inline")} button[type="reset"]`);
  const reset = await page.evaluate(() => ({ value: document.querySelector('[data-testid="inline"] input')?.value ?? null }));
  if (reset.value === "untitled") ok("inline edit: the cancel control is a native reset (the draft returns to the committed value with no round trip)");
  else bad(`inline edit: cancel left ${JSON.stringify(reset)}`);

  await page.fill(`${H("inline")} input`, "renamed by the probe");
  await page.keyboard.press("Enter");
  const saved = await settled(() => {
    const root = byHook("inline");
    const text = (byHook("inline-saved")?.textContent || "").trim();
    return {
      ok: !!root && !root.hasAttribute("data-editing") && text.includes("renamed by the probe"),
      editing: root ? root.hasAttribute("data-editing") : null,
      text,
      inputPresent: !!document.querySelector('[data-testid="inline"] input'),
    };
  });
  if (saved && saved.ok && !saved.inputPresent) {
    ok("inline edit: the editing form's submit saves through the server and the patch drops data-editing");
  } else {
    bad(`inline edit: submit produced ${JSON.stringify(saved)}`);
  }
}

// ---------------------------------------------------------------------------
// 13. submit-on-enter + server clear on submit (WA-16): Enter submits the
//     single-line control (the core hook); the submit clears the marked field
//     server-side — the patch renders it under a fresh control key with
//     `data-focus-on-appear`, so the focused field adopts the empty value and
//     keeps focus.
// ---------------------------------------------------------------------------
{
  await page.click(H("submit-input"));
  await page.keyboard.type("hello");
  await page.keyboard.press("Enter");
  const submitted = await settled(() => {
    const box = byHook("submit-input");
    const out = (byHook("submit-out")?.textContent || "").trim();
    const active = document.activeElement;
    return {
      ok: !!box && out.includes("hello") && box.value === "" && box.id !== "fx-submit-input" && active === box,
      out,
      value: box ? box.value : null,
      id: box ? box.id : null,
      focusMarker: box ? box.hasAttribute("data-focus-on-appear") : null,
      active: active ? (active.id || active.tagName) : null,
    };
  });
  if (submitted && submitted.ok && submitted.focusMarker) {
    ok("data-submit-on-enter: Enter in a single-line input submits its form (server echoed q)");
    ok("data-clear-on-submit: the server clears the control under a fresh identity and focus returns to it (data-focus-on-appear)");
  } else if (submitted && submitted.out.includes("hello") && submitted.value === "") {
    ok("data-submit-on-enter: Enter in a single-line input submits its form (server echoed q)");
    bad(`data-clear-on-submit: the cleared control lost its fresh identity or focus: ${JSON.stringify(submitted)}`);
  } else {
    bad(`data-submit-on-enter: the form did not submit — ${JSON.stringify(submitted)}`);
  }

  await page.click(H("submit-area"));
  await page.keyboard.type("line one");
  await page.keyboard.press("Enter");
  await page.keyboard.type("line two");
  await page.waitForTimeout(200);
  const area = await page.evaluate(() => ({
    value: byHook("submit-area").value,
    out: (byHook("submit-out")?.textContent || "").trim(),
  }));
  if (area.value.includes("\n") && area.out.includes("hello")) ok("data-submit-on-enter: a textarea is exempt (Enter inserts a newline, no submit)");
  else bad(`data-submit-on-enter: textarea exemption failed — ${JSON.stringify(area)}`);

  await page.click(H("submit-exempt"));
  await page.keyboard.type("keep");
  await page.keyboard.press("Enter");
  await page.waitForTimeout(300);
  const exempt = await page.evaluate(() => ({
    value: byHook("submit-exempt").value,
    out: (byHook("submit-out")?.textContent || "").trim(),
  }));
  if (exempt.value === "keep" && exempt.out.includes("hello")) ok('data-submit-on-enter: data-prevent-enter="false" exempts the control');
  else bad(`data-submit-on-enter: prevent-enter exemption failed — ${JSON.stringify(exempt)}`);

  await page.click(H("submit-plain"));
  await page.keyboard.type("plain line");
  await page.keyboard.press("Enter");
  const plainSubmitted = await settled(() => {
    const value = byHook("submit-plain").value;
    const out = (byHook("submit-out")?.textContent || "").trim();
    return { ok: out.includes("plain line") && value === "plain line", value, out };
  });
  if (plainSubmitted?.ok) ok('data-submit-on-enter="plain": Enter submits the textarea (server echoed the field)');
  else bad(`data-submit-on-enter="plain": Enter did not submit — ${JSON.stringify(plainSubmitted)}`);

  await page.keyboard.press("Shift+Enter");
  await page.keyboard.type("second line");
  const plainShift = await settled(() => {
    const value = byHook("submit-plain").value;
    const out = (byHook("submit-out")?.textContent || "").trim();
    return { ok: value.includes("\n") && value.includes("second line") && !out.includes("second line"), value, out };
  });
  if (plainShift?.ok) ok('data-submit-on-enter="plain": Shift+Enter inserts a newline instead of submitting');
  else bad(`data-submit-on-enter="plain": Shift+Enter produced ${JSON.stringify(plainShift)}`);

  const beforeIme = await page.evaluate(() => (byHook("submit-out")?.textContent || "").trim());
  await page.evaluate(() => {
    const el = byHook("submit-plain");
    el.focus();
    el.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", isComposing: true, bubbles: true, cancelable: true }));
  });
  await page.waitForTimeout(500);
  const afterIme = await page.evaluate(() => (byHook("submit-out")?.textContent || "").trim());
  if (afterIme === beforeIme) ok("data-submit-on-enter: an Enter during IME composition (isComposing) does not submit");
  else bad(`data-submit-on-enter: the IME-guarded Enter submitted — ${JSON.stringify({ beforeIme, afterIme })}`);

  const beforeMeta = await page.evaluate(() => (byHook("submit-meta-out")?.textContent || "").trim());
  await page.click(H("submit-meta"));
  await page.keyboard.type("meta line");
  await page.keyboard.press("Enter");
  const metaPlain = await settled((before) => {
    const value = byHook("submit-meta").value;
    const out = (byHook("submit-meta-out")?.textContent || "").trim();
    return { ok: value.includes("\n") && value.includes("meta line") && out === before, value, out };
  }, beforeMeta);
  if (metaPlain?.ok) ok('data-submit-on-enter="meta": plain Enter inserts a newline and does not submit');
  else bad(`data-submit-on-enter="meta": plain Enter produced ${JSON.stringify(metaPlain)}`);

  await page.keyboard.press("Meta+Enter");
  const metaSubmitted = await settled(() => {
    const out = (byHook("submit-meta-out")?.textContent || "").trim();
    return { ok: out.includes("meta line"), out };
  });
  if (metaSubmitted?.ok) ok('data-submit-on-enter="meta": Meta+Enter submits the textarea (server echoed the field)');
  else bad(`data-submit-on-enter="meta": Meta+Enter did not submit — ${JSON.stringify(metaSubmitted)}`);
}

// ---------------------------------------------------------------------------
// 13b. server clear on submit (WA-16) — the draft behavior was retired in
//      WA-13: a control that still carries `data-draft-id` from the vocabulary
//      writes NO sessionStorage draft entry. a successful submit clears the
//      control server-side (`FormSubmission`): the replacing patch renders it
//      under a fresh control key with `data-focus-on-appear`, so the focused
//      control adopts the empty value and keeps focus; typing again works and
//      still stores nothing.
// ---------------------------------------------------------------------------
{
  await page.click(H("fx-clear-input"));
  await page.keyboard.type("submit me");
  const typed = await page.evaluate(() => {
    let store = "throw";
    try { store = sessionStorage.getItem(draftKey("fx-clear-input")); } catch { store = "throw"; }
    return { value: byHook("fx-clear-input")?.value ?? null, store };
  });
  if (typed.value === "submit me" && typed.store === null) ok("draft retired: typing persists in the control and writes no webui-draft store key before the submit");
  else bad(`draft retired: the clear control held ${JSON.stringify(typed)} before the submit`);

  await page.keyboard.press("Enter");
  const cleared = await settled(() => {
    const box = byHook("fx-clear-input");
    const out = (byHook("fx-clear-out")?.textContent || "").trim();
    let store = "throw";
    try { store = sessionStorage.getItem(draftKey("fx-clear-input")); } catch { store = "throw"; }
    const active = document.activeElement;
    return {
      ok: !!box && out.includes("submit me") && box.value === "" && store === null &&
        box.id !== "fx-clear-input" && box.hasAttribute("data-focus-on-appear") && active === box,
      out, value: box ? box.value : null, store,
      id: box ? box.id : null,
      focusMarker: box ? box.hasAttribute("data-focus-on-appear") : null,
      active: active ? (active.id || active.tagName) : null,
    };
  });
  if (cleared?.ok) ok("data-clear-on-submit: the server cleared the control under a fresh identity, focus returned to it, and no draft entry exists");
  else bad(`data-clear-on-submit: after the submit ${JSON.stringify(cleared)}`);

  // the control still accepts typing, and the retired draft store stays empty.
  await page.click(H("fx-clear-input"));
  await page.keyboard.type("again");
  const again = await settled(() => {
    const box = byHook("fx-clear-input");
    let store = "throw";
    try { store = sessionStorage.getItem(draftKey("fx-clear-input")); } catch { store = "throw"; }
    return { ok: box?.value === "again" && store === null, store, value: box?.value ?? null };
  });
  if (again?.ok) ok("draft retired: typing after the submit lands in the control and writes no webui-draft store key");
  else bad(`draft retired: after typing "again" the control held ${JSON.stringify(again)}`);
}


// the native popover probe scaffold: a `<button popovertarget>` and its
// `<div popover>` panel inside a 1px `overflow:hidden` clip box, which a
// top-layer element escapes. built in the page because the smoke fixture still
// renders the retired markup, and rebuilt after the §21 reload.
const ensurePopProbe = (target) => target.evaluate(() => {
  if (document.getElementById("pop-probe-host")) { return true; }
  const host = document.createElement("div");
  host.id = "pop-probe-host";
  host.style.cssText = "position:fixed;left:8px;top:8px;width:1px;height:1px;overflow:hidden;";
  for (const [triggerID, panelID, label] of [
    ["pop-probe-trigger", "pop-probe-panel", "a"],
    ["pop-probe-trigger-b", "pop-probe-panel-b", "b"],
  ]) {
    const box = document.createElement("div");
    box.style.cssText = "width:1px;height:1px;overflow:hidden;";
    const trigger = document.createElement("button");
    trigger.id = triggerID;
    trigger.type = "button";
    trigger.setAttribute("popovertarget", panelID);
    trigger.textContent = "open probe popover " + label;
    const panel = document.createElement("div");
    panel.id = panelID;
    panel.setAttribute("popover", "");
    panel.textContent = "probe popover " + label + " body";
    box.appendChild(trigger);
    box.appendChild(panel);
    host.appendChild(box);
  }
  const sync = document.createElement("div");
  sync.id = "pop-probe-sync";
  sync.style.cssText = "position:fixed;left:8px;bottom:8px;width:1px;height:1px;overflow:hidden;";
  host.appendChild(sync);
  document.body.appendChild(host);
  return true;
});
const popRead = (target, panelID) => target.evaluate((id) => {
  const panel = document.getElementById(id);
  if (!panel) { return { exists: false, open: false, dataOpen: false, topLayer: false, hit: null }; }
  const rect = panel.getBoundingClientRect();
  let hit = null;
  let topLayer = false;
  if (rect.width > 0 && rect.height > 0) {
    hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    topLayer = !!hit && (hit === panel || panel.contains(hit));
  }
  return {
    exists: true,
    open: panel.matches(":popover-open"),
    dataOpen: panel.hasAttribute("data-open"),
    topLayer,
    hit: hit ? (hit.id || hit.tagName) : null,
  };
}, panelID);
const popTrigger = (target, triggerID) => target.evaluate((id) => {
  const trigger = document.getElementById(id);
  if (trigger) { trigger.click(); }
  return !!trigger;
}, triggerID);

// ---------------------------------------------------------------------------
// 14. native popover — the real `Popover` component and the `.popover`
//     modifier. the server-open state is the bare `data-popover` marker on a
//     `popover` panel: the boot bridge maps it onto showPopover() after the
//     patch, and the browser owns the top layer, light dismiss and Escape. the
//     modifier's wrapped trigger carries `popovertarget="<panel-id>"`.
// ---------------------------------------------------------------------------
{
  // the Popover component: a closed panel is a native `popover` with no marker
  // (the browser hides it) and no retired `data-open`.
  const closed = await page.evaluate(() => {
    const panel = byHook("fx-pop-panel-a");
    return {
      present: !!panel,
      popover: !!panel && panel.hasAttribute("popover"),
      marker: !!panel && panel.hasAttribute("data-popover"),
      open: !!panel && panel.matches(":popover-open"),
      dataOpen: !!panel && panel.hasAttribute("data-open"),
      dataDismiss: !!panel && panel.hasAttribute("data-dismiss"),
    };
  });
  if (closed.present && closed.popover && !closed.marker && !closed.open && !closed.dataOpen && !closed.dataDismiss) {
    ok("popover: the closed Popover component is a native `popover` panel with no server-open marker (browser-hidden, no data-open, no data-dismiss)");
  } else {
    bad(`popover: the closed Popover component was ${JSON.stringify(closed)}`);
  }

  await page.evaluate(() => byHook("fx-pop-trigger-a").click());
  const opened = await settled(() => {
    const panel = byHook("fx-pop-panel-a");
    if (!panel) { return { ok: false } }
    const rect = panel.getBoundingClientRect();
    let hit = null;
    if (rect.width > 0 && rect.height > 0) {
      hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    }
    return {
      ok: panel.matches(":popover-open") && panel.hasAttribute("data-popover") &&
        !!hit && (hit === panel || panel.contains(hit)) && !panel.hasAttribute("data-open"),
      open: panel.matches(":popover-open"),
      marker: panel.hasAttribute("data-popover"),
      topLayer: !!hit && (hit === panel || panel.contains(hit)),
      hit: hit ? (hit.id || hit.tagName) : null,
    };
  });
  if (opened && opened.ok) ok("popover: the Popover component's data-popover marker is shown by the boot bridge after the patch (:popover-open, top layer)");
  else bad(`popover: the server-open Popover panel was ${JSON.stringify(opened)}`);

  // light dismiss: a click outside the open panel (the reset puts an unpositioned
  // popover at the viewport's top-left corner, so click the opposite corner)
  await page.mouse.click(1150, 750);
  await page.waitForTimeout(200);
  const dismissed = await page.evaluate(() => {
    const panel = byHook("fx-pop-panel-a");
    return { open: !!panel && panel.matches(":popover-open") };
  });
  if (opened && opened.open && !dismissed.open) ok("popover: a click outside the open Popover panel light-dismisses it (native)");
  else bad(`popover: the outside click left ${JSON.stringify(dismissed)}`);

  // Escape: re-open through the server latch, then Escape closes it natively
  await page.evaluate(() => byHook("fx-pop-trigger-a").click());
  const reopened = await settled(() => {
    const panel = byHook("fx-pop-panel-a");
    return { ok: !!panel && panel.matches(":popover-open"), open: !!panel && panel.matches(":popover-open") };
  });
  await page.keyboard.press("Escape");
  await page.waitForTimeout(250);
  const escaped = await page.evaluate(() => {
    const panel = byHook("fx-pop-panel-a");
    return { open: !!panel && panel.matches(":popover-open") };
  });
  if (reopened && reopened.open && !escaped.open) ok("popover: Escape closes the open Popover panel (native)");
  else bad(`popover: Escape left reopened=${JSON.stringify(reopened)} escaped=${JSON.stringify(escaped)}`);

  // the fixture's own close control re-renders the slot with both panels shut,
  // so the server-open marker leaves the markup (a later patch must not re-show it).
  await page.evaluate(() => byHook("fx-pop-close").click());
  const cleared = await settled(() => {
    const panel = byHook("fx-pop-panel-a");
    return {
      ok: !!panel && !panel.hasAttribute("data-popover") && !panel.matches(":popover-open"),
      marker: !!panel && panel.hasAttribute("data-popover"),
      open: !!panel && panel.matches(":popover-open"),
    };
  });
  if (cleared && cleared.ok) ok("popover: the server render without the marker leaves the panel shut and unmarked (no stale data-popover)");
  else bad(`popover: the cleared marker panel was ${JSON.stringify(cleared)}`);

  // the .popover modifier on its own variant: open at load (the bare
  // data-popover marker), the trigger's popovertarget names the panel, and the
  // trigger toggles it natively.
  const modPage = await context.newPage();
  const modErrors = [];
  modPage.on("pageerror", (e) => modErrors.push(String(e)));
  await modPage.goto(BASE + "/behaviour?popover=1", { waitUntil: "domcontentloaded" });
  await modPage.waitForTimeout(900);
  const modifier = await modPage.evaluate(() => {
    const trigger = byHook("fx-native-trigger");
    const target = trigger ? trigger.getAttribute("popovertarget") : null;
    const panel = target ? document.getElementById(target) : null;
    const rect = panel ? panel.getBoundingClientRect() : null;
    let hit = null;
    if (rect && rect.width > 0 && rect.height > 0) {
      hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    }
    return {
      trigger: !!trigger,
      target,
      panel: !!panel,
      className: panel ? panel.className : null,
      popover: !!panel && panel.hasAttribute("popover"),
      marker: !!panel && panel.hasAttribute("data-popover"),
      open: !!panel && panel.matches(":popover-open"),
      topLayer: !!hit && (hit === panel || panel.contains(hit)),
      dataDismiss: !!panel && panel.hasAttribute("data-dismiss"),
    };
  });
  if (modifier.trigger && modifier.target && modifier.panel && modifier.className === "popover" &&
      modifier.popover && modifier.marker && modifier.open && modifier.topLayer && !modifier.dataDismiss) {
    ok(`popover: the .popover modifier's trigger names its panel (popovertarget=${modifier.target}) and the data-popover panel is open in the top layer at boot`);
  } else {
    bad(`popover: the .popover modifier fixture was ${JSON.stringify(modifier)}`);
  }
  await modPage.click(H("fx-native-trigger"));
  await modPage.waitForTimeout(200);
  const toggledOff = await modPage.evaluate((id) => {
    const panel = document.getElementById(id);
    return !!panel && panel.matches(":popover-open");
  }, modifier.target || "");
  await modPage.click(H("fx-native-trigger"));
  await modPage.waitForTimeout(200);
  const toggledOn = await modPage.evaluate((id) => {
    const panel = document.getElementById(id);
    return !!panel && panel.matches(":popover-open");
  }, modifier.target || "");
  if (!toggledOff && toggledOn) ok("popover: the modifier's popovertarget trigger toggles the panel natively (click closes, click opens)");
  else bad(`popover: the trigger toggle left off=${JSON.stringify(toggledOff)} on=${JSON.stringify(toggledOn)}`);
  if (modErrors.length === 0) ok("popover: no page errors on the native popover variant");
  else bad(`popover: page errors on the native popover variant — ${JSON.stringify(modErrors.slice(0, 3))}`);
  await modPage.close();
}


// ---------------------------------------------------------------------------
// 15. data-preserve-open — the open state is the reader's, across a patch.
// ---------------------------------------------------------------------------
{
  await page.evaluate(() => { byHook("feed-more").open = true; });
  await page.waitForTimeout(80);
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const stillOpen = await page.evaluate(() => byHook("feed-more")?.open ?? null);
  await page.evaluate(() => { byHook("feed-more").open = false; });
  await page.waitForTimeout(80);
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const stillClosed = await page.evaluate(() => byHook("feed-more")?.open ?? null);
  if (stillOpen === true) ok("data-preserve-open: an open <details> stays open across a patch");
  else bad(`data-preserve-open: open state after the patch was ${JSON.stringify(stillOpen)}`);
  if (stillClosed === false) ok("data-preserve-open: a reader-closed <details> stays closed across a patch");
  else bad(`data-preserve-open: closed state after the patch was ${JSON.stringify(stillClosed)}`);
}

// ---------------------------------------------------------------------------
// 16. data-scroll-key — the offset follows the key, not the element id.
// ---------------------------------------------------------------------------
{
  const before = await page.evaluate(() => {
    const el = document.querySelector(`${H("feed")} [data-scroll-key]`);
    el.scrollTop = 40;
    return { id: el.id, top: el.scrollTop };
  });
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const after = await page.evaluate(() => {
    const el = document.querySelector(`${H("feed")} [data-scroll-key]`);
    return { id: el.id, top: el.scrollTop };
  });
  if (before.top === 40 && after.top === 40 && after.id !== before.id) {
    ok(`data-scroll-key: the offset is restored across a patch to a different element id (${before.id} -> ${after.id})`);
  } else {
    bad(`data-scroll-key: offset was ${before.top} on ${before.id}, then ${after.top} on ${after.id}`);
  }
}

// ---------------------------------------------------------------------------
// 17. data-follow — pinned at the bottom, released when the reader scrolls up,
//     re-stuck at the bottom; data-follow="off" does nothing.
// ---------------------------------------------------------------------------
{
  const atBottom = () => page.evaluate(() => {
    const el = byHook("feed");
    return el.scrollHeight - el.scrollTop - el.clientHeight;
  });
  await page.evaluate(() => {
    const el = byHook("feed");
    el.scrollTop = el.scrollHeight;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(120);
  const stuckState = await page.evaluate(() => byHook("feed").getAttribute("data-follow-state"));
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const gap = await atBottom();
  if (stuckState === null && gap <= 24) ok(`data-follow: a patch from the bottom stays at the bottom (gap ${gap}px <= 24)`);
  else bad(`data-follow: after the patch the gap was ${gap}px (state ${JSON.stringify(stuckState)})`);

  await page.evaluate(() => {
    const el = byHook("feed");
    el.scrollTop = 0;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(120);
  const away = await page.evaluate(() => byHook("feed").getAttribute("data-follow-state"));
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const awayAfter = await page.evaluate(() => ({
    state: byHook("feed").getAttribute("data-follow-state"),
    top: byHook("feed").scrollTop,
  }));
  if (away === "away") ok('data-follow-state: a reader scroll-up releases the pin (data-follow-state="away")');
  else bad(`data-follow-state: release produced ${JSON.stringify(away)}`);
  if (awayAfter.state === "away" && awayAfter.top <= 24) ok("data-follow: a patch while detached does not yank the reader back to the bottom");
  else bad(`data-follow: detached patch produced ${JSON.stringify(awayAfter)}`);

  const offState = await page.evaluate(() => {
    const el = byHook("follow-off");
    el.scrollTop = 0;
    el.dispatchEvent(new Event("scroll"));
    return el.getAttribute("data-follow-state");
  });
  if (offState === null) ok('data-follow="off": the region is never bound (no follow state is written)');
  else bad(`data-follow="off": the engine wrote ${JSON.stringify(offState)}`);

  // the second patch kind: a streamed-text delta on the feed's tail. nothing is
  // replaced, so the old bind-time memo could never see it; capture runs on
  // every patch kind and syncFollow applies the pass after the ops land.
  await page.evaluate(() => {
    const el = byHook("feed");
    el.scrollTop = el.scrollHeight;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(150);
  await page.evaluate(() => byHook("stream").click());
  await page.waitForTimeout(450);
  await page.evaluate(() => byHook("stream").click());
  await page.waitForTimeout(450);
  const streamed = await page.evaluate(() => {
    const el = byHook("feed");
    return {
      gap: el.scrollHeight - el.scrollTop - el.clientHeight,
      state: el.getAttribute("data-follow-state"),
      lines: (byHook("feed-tail")?.textContent || "").split("\n").length,
    };
  });
  if (streamed.gap <= 24 && streamed.state === null && streamed.lines === 2) {
    ok(`data-follow: two streamed text deltas from the bottom stay pinned (gap ${streamed.gap}px, no data-follow-state, ${streamed.lines} lines)`);
  } else {
    bad(`data-follow: streamed deltas from the bottom produced ${JSON.stringify(streamed)}`);
  }

  await page.evaluate(() => {
    const el = byHook("feed");
    el.scrollTop = 0;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(150);
  await page.evaluate(() => byHook("stream").click());
  await page.waitForTimeout(450);
  const awayText = await page.evaluate(() => ({
    state: byHook("feed").getAttribute("data-follow-state"),
    top: byHook("feed").scrollTop,
  }));
  if (awayText.state === "away" && awayText.top <= 24) {
    ok(`data-follow-state: a streamed text delta while the reader is up does not yank it (top ${awayText.top}px, state "away")`);
  } else {
    bad(`data-follow-state: a streamed text delta while detached produced ${JSON.stringify(awayText)}`);
  }
}

// ---------------------------------------------------------------------------
// 17b. data-reading-keys — the keyboard drives the scroller, and a layer's
//      Escape wins before the reader's return to the live tail.
// ---------------------------------------------------------------------------
{
  await page.focus(H("reader"));
  const focused = await page.evaluate(() => hookOf(document.activeElement));
  await page.keyboard.press("End");
  await page.waitForTimeout(150);
  const atEnd = await page.evaluate(() => {
    const el = byHook("reader");
    return { top: el.scrollTop, max: el.scrollHeight - el.clientHeight };
  });
  if (focused === "reader" && atEnd.max > 0 && atEnd.top >= atEnd.max - 2) {
    ok(`data-reading-keys: End scrolls the focused region to the bottom (${atEnd.top}/${atEnd.max})`);
  } else {
    bad(`data-reading-keys: focus ${JSON.stringify(focused)}, End left ${JSON.stringify(atEnd)}`);
  }

  await page.keyboard.press("Home");
  await page.waitForTimeout(150);
  const atHome = await page.evaluate(() => byHook("reader").scrollTop);
  if (atHome === 0) ok("data-reading-keys: Home scrolls it back to the top");
  else bad(`data-reading-keys: Home left scrollTop ${atHome}`);

  await page.evaluate(() => { const el = byHook("reader"); el.scrollTop = el.scrollHeight; });
  const fromEnd = await page.evaluate(() => byHook("reader").scrollTop);
  await page.keyboard.press("PageUp");
  await page.waitForTimeout(150);
  const afterPageUp = await page.evaluate(() => byHook("reader").scrollTop);
  await page.keyboard.press("ArrowUp");
  await page.waitForTimeout(150);
  const afterArrow = await page.evaluate(() => byHook("reader").scrollTop);
  if (afterPageUp < fromEnd && afterArrow < afterPageUp) {
    ok(`data-reading-keys: PageUp and ArrowUp scroll the region up (${fromEnd} -> ${afterPageUp} -> ${afterArrow})`);
  } else {
    bad(`data-reading-keys: PageUp/ArrowUp produced ${fromEnd} -> ${afterPageUp} -> ${afterArrow}`);
  }

  // a native popover's Escape is the reader's first intent: open the real
  // Popover component through the server latch (its bare data-popover marker
  // has the bridge show it), keep focus on the reader, then press Escape. the
  // browser closes the popover and the reader must not move (the binder's
  // Escape guard asks `:popover-open`, not a layer list).
  await page.evaluate(() => byHook("fx-pop-trigger-a").click());
  await settled(() => {
    const panel = byHook("fx-pop-panel-a");
    return { ok: !!panel && panel.matches(":popover-open") };
  });
  await page.focus(H("reader"));
  await page.waitForTimeout(150);
  const beforeLayer = await page.evaluate(() => {
    const el = byHook("reader");
    el.scrollTop = 40;
    const panel = byHook("fx-pop-panel-a");
    return { top: el.scrollTop, open: !!panel && panel.matches(":popover-open") };
  });
  await page.keyboard.press("Escape");
  await page.waitForTimeout(250);
  const afterLayer = await page.evaluate(() => {
    const panel = byHook("fx-pop-panel-a");
    return { top: byHook("reader").scrollTop, open: !!panel && panel.matches(":popover-open") };
  });
  if (beforeLayer.open && !afterLayer.open && afterLayer.top === beforeLayer.top) {
    ok("data-reading-keys: with a native popover open, Escape closes the popover and does NOT move the reader");
  } else {
    bad(`data-reading-keys: popover Escape produced before ${JSON.stringify(beforeLayer)}, after ${JSON.stringify(afterLayer)}`);
  }
  // clear the server-open marker so a later patch does not re-show the panel
  await page.evaluate(() => { const control = byHook("fx-pop-close"); if (control) { control.click(); } });
  await settled(() => {
    const panel = byHook("fx-pop-panel-a");
    return { ok: !!panel && !panel.hasAttribute("data-popover") };
  });

  // the popover is closed now. this pins the consequence: with no native
  // popover on screen, the next Escape reaches the reader and returns it to
  // the live tail — the no-layer branch, on the main page, not only on `bare`.
  await page.keyboard.press("Escape");
  await page.waitForTimeout(300);
  const afterNoLayer = await page.evaluate(() => ({
    top: byHook("reader").scrollTop,
    max: byHook("reader").scrollHeight - byHook("reader").clientHeight,
    live: document.querySelectorAll(":popover-open").length,
  }));
  if (afterNoLayer.live === 0 && afterNoLayer.max > 0 && afterNoLayer.top >= afterNoLayer.max - 2) {
    ok(`data-reading-keys: with no popover on screen, Escape returns the reader to the live tail (${afterNoLayer.top}/${afterNoLayer.max})`);
  } else {
    bad(`data-reading-keys: the no-layer Escape on the main page left ${JSON.stringify(afterNoLayer)}`);
  }

  const barePage = await context.newPage();
  await barePage.goto(BASE + "/behaviour?bare=reader", { waitUntil: "domcontentloaded" });
  await barePage.waitForTimeout(700);
  await barePage.focus(H("reader"));
  const bareBefore = await barePage.evaluate(() => {
    const el = byHook("reader");
    el.scrollTop = 40;
    return {
      top: el.scrollTop,
      max: el.scrollHeight - el.clientHeight,
      layers: document.querySelectorAll(":popover-open").length,
    };
  });
  await barePage.keyboard.press("Escape");
  await barePage.waitForTimeout(200);
  const bareAfter = await barePage.evaluate(() => {
    const el = byHook("reader");
    return { top: el.scrollTop, max: el.scrollHeight - el.clientHeight };
  });
  if (bareBefore.layers === 0 && bareBefore.max > 0 && bareAfter.top >= bareAfter.max - 2) {
    ok(`data-reading-keys: with no layer open, Escape returns the reader to the live tail (${bareAfter.top}/${bareAfter.max})`);
  } else {
    bad(`data-reading-keys: the no-layer Escape left ${JSON.stringify({ before: bareBefore, after: bareAfter })}`);
  }
  await barePage.close();
}

// ---------------------------------------------------------------------------
// 18. data-focus-return — focus lost with the replaced region comes back to
//     the declared id.
// ---------------------------------------------------------------------------
{
  await page.focus(H("feed-link"));
  const had = await page.evaluate(() => hookOf(document.activeElement));
  await page.evaluate(() => byHook("patch").click());
  await page.waitForTimeout(450);
  const now = await page.evaluate(() => hookOf(document.activeElement));
  if (had === "feed-link" && now === "panel-search") ok("data-focus-return: focus inside a replaced region returns to the declared id");
  else bad(`data-focus-return: focus was ${JSON.stringify(had)} then ${JSON.stringify(now)}, expected feed-link then panel-search`);
}

// ---------------------------------------------------------------------------
// 18b. data-focus-return by opener id — a dialog opened from a button and
//      closed by a SERVER round trip (not Escape) returns focus to the opener.
//      focus is parked on a field inside the dialog first, so the restore is
//      the removal pass's work and not the still-present-element shortcut.
// ---------------------------------------------------------------------------
{
  await page.click(H("fx-dialog-open"));
  await page.waitForFunction(() => !!byHook("fx-dialog"), null, { timeout: 4000 }).catch(() => {});
  const opened = await page.evaluate(() => ({
    dialog: !!byHook("fx-dialog"),
    state: (byHook("fx-dialog-state")?.textContent || "").trim(),
  }));
  if (opened.dialog && opened.state === "dialog: open") {
    ok("focus return by id: the opener's click round-tripped and the server rendered the dialog region");
  } else {
    bad(`focus return by id: after the open click ${JSON.stringify(opened)}`);
  }

  await page.focus(H("fx-dialog-field"));
  const parked = await page.evaluate(() => hookOf(document.activeElement));
  await page.evaluate(() => byHook("fx-dialog-close").click());
  await page.waitForFunction(() => !byHook("fx-dialog"), null, { timeout: 4000 }).catch(() => {});
  await page.waitForTimeout(80);
  const closed = await page.evaluate(() => ({
    dialog: !!byHook("fx-dialog"),
    state: (byHook("fx-dialog-state")?.textContent || "").trim(),
    focus: hookOf(document.activeElement),
  }));
  if (parked === "fx-dialog-field" && !closed.dialog && closed.state === "dialog: closed" && closed.focus === "fx-dialog-open") {
    ok("focus return by id: the server's patch removed the dialog and focus came back to the opener (#fx-dialog-open)");
  } else {
    bad(`focus return by id: parked ${JSON.stringify(parked)}, after the close ${JSON.stringify(closed)}`);
  }
}

// ---------------------------------------------------------------------------
// 18c. T26 — a focused button whose own click replaces the region holding it
//      keeps focus by id (the button records `focus:<id>`, not form state).
// ---------------------------------------------------------------------------
{
  const before = await page.evaluate(() => ({
    text: (byHook("fx-t26")?.textContent || "").trim(),
    focus: hookOf(document.activeElement),
  }));
  await page.click(H("fx-t26"));
  await page.waitForFunction(() => (byHook("t26-out")?.textContent || "").trim() === "t26: 1", null, { timeout: 4000 }).catch(() => {});
  await page.waitForTimeout(80);
  const after = await page.evaluate(() => ({
    text: (byHook("fx-t26")?.textContent || "").trim(),
    out: (byHook("t26-out")?.textContent || "").trim(),
    focus: hookOf(document.activeElement),
  }));
  if (before.text === "Replace me (render 0)" && after.out === "t26: 1" && after.focus === "fx-t26") {
    ok("T26: a focused button replaced by its own region patch keeps focus by id (#fx-t26)");
  } else {
    bad(`T26: before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`);
  }
}

// ---------------------------------------------------------------------------
// 18d. an EMPTY-FRAGMENT close — the patch targets the dialog itself, so the
//      frame carries no changed node; the removal pass must still run.
// ---------------------------------------------------------------------------
{
  await page.click(H("fx-dialog2-open"));
  await page.waitForFunction(() => !!byHook("fx-dialog2"), null, { timeout: 4000 }).catch(() => {});
  const opened = await page.evaluate(() => !!byHook("fx-dialog2"));
  await page.focus(H("fx-dialog2-field"));
  const parked = await page.evaluate(() => hookOf(document.activeElement));
  await page.evaluate(() => byHook("fx-dialog2-close").click());
  await page.waitForFunction(() => !byHook("fx-dialog2"), null, { timeout: 4000 }).catch(() => {});
  await page.waitForTimeout(80);
  const after = await page.evaluate(() => ({
    dialog: !!byHook("fx-dialog2"),
    focus: hookOf(document.activeElement),
  }));
  if (opened && parked === "fx-dialog2-field" && !after.dialog && after.focus === "fx-dialog2-open") {
    ok("focus return by id: a dialog removed by an EMPTY fragment still returns focus to the opener");
  } else {
    bad(`focus return by empty fragment: opened ${opened}, parked ${JSON.stringify(parked)}, after ${JSON.stringify(after)}`);
  }
}

// ---------------------------------------------------------------------------
// 18e. focus the reader moved while the round trip was in flight is not stolen
//      by the removal pass.
// ---------------------------------------------------------------------------
{
  await page.click(H("fx-dialog-open"));
  await page.waitForFunction(() => !!byHook("fx-dialog"), null, { timeout: 4000 }).catch(() => {});
  await page.focus(H("fx-dialog-close"));
  await page.evaluate(() => {
    byHook("fx-dialog-close").click();
    byHook("reader").focus();
  });
  await page.waitForFunction(() => !byHook("fx-dialog"), null, { timeout: 4000 }).catch(() => {});
  await page.waitForTimeout(80);
  const focus = await page.evaluate(() => hookOf(document.activeElement));
  if (focus === "reader") ok("focus return by id: focus moved before the patch lands is not stolen");
  else bad(`focus theft: activeElement after the patch was ${JSON.stringify(focus)} (expected reader)`);
}

// ---------------------------------------------------------------------------
// 18i. native dialog focus return — the bridge restores the opener on Escape
//      (native cancel/close) and when a patch removes an open dialog; a wired
//      close control that DECLARES `data-focus-return` wins while its target
//      exists (the 80 restore path), and the opener memory is the fallback when
//      the declared id names nothing in the page.
// ---------------------------------------------------------------------------
{
  const open = async (id) => {
    await page.focus(H(id));
    await page.keyboard.press("Enter");
    await page.waitForFunction(() => !!byHook("fx-modal"), null, { timeout: 4000 }).catch(() => {});
    await page.waitForFunction(() => { const d = byHook("fx-modal"); return !!d && d.open; }, null, { timeout: 4000 }).catch(() => {});
    await page.focus(H("fx-modal-field"));
    return page.evaluate(() => hookOf(document.activeElement));
  };
  const settleFocus = async (want) => {
    return settled((expected) => {
      const dialog = !!byHook("fx-modal");
      const focus = hookOf(document.activeElement);
      return { ok: !dialog && focus === expected, dialog, focus };
    }, want);
  };

  // Escape: the native cancel closes; the bridge restores the opener.
  const parkedA = await open("fx-modal-open");
  await page.keyboard.press("Escape");
  const afterEsc = await settleFocus("fx-modal-open");
  if (parkedA === "fx-modal-field" && afterEsc.ok) {
    ok("native dialog: Escape closes and the opener memory holds (#fx-modal-open)");
  } else {
    bad(`native dialog: parked ${JSON.stringify(parkedA)}, after Escape ${JSON.stringify(afterEsc)} — expected the opener #fx-modal-open`);
  }

  // a wired close control declaring a live target: the declaration wins.
  const parkedB = await open("fx-modal-open");
  await page.click(H("fx-modal-close"));
  const afterDecl = await settleFocus("fx-modal-return");
  if (parkedB === "fx-modal-field" && afterDecl.ok) {
    ok("native dialog: a close control's FocusReturn declaration wins over the opener memory (#fx-modal-return)");
  } else {
    bad(`native dialog: parked ${JSON.stringify(parkedB)}, after close ${JSON.stringify(afterDecl)} — expected the declared #fx-modal-return`);
  }

  // the declaration names an id nothing renders: the opener memory is the fallback.
  const parkedC = await open("fx-modal-open-gone");
  await page.click(H("fx-modal-close"));
  const afterGone = await settleFocus("fx-modal-open-gone");
  if (parkedC === "fx-modal-field" && afterGone.ok) {
    ok("native dialog: a dead declaration falls back to the opener memory (#fx-modal-open-gone)");
  } else {
    bad(`native dialog: parked ${JSON.stringify(parkedC)}, after close with a dead declaration ${JSON.stringify(afterGone)} — expected the memory #fx-modal-open-gone`);
  }
}

// ---------------------------------------------------------------------------
// 18f. data-focus-into — a region a patch inserts focuses the id it names, but
//      only while the live focus is vacant or OUTSIDE the region; the empty
//      value focuses the region itself through the tabindex the binder adds.
// ---------------------------------------------------------------------------
{
  await page.click(H("fx-into-open"));
  const named = await settled(() => {
    const dialog = byHook("fx-into-dialog");
    return {
      ok: !!dialog && hookOf(document.activeElement) === "fx-into-confirm",
      dialog: !!dialog, active: hookOf(document.activeElement),
    };
  });
  if (named?.ok) ok("data-focus-into: the patch-inserted confirm focuses the field it names (#fx-into-confirm)");
  else bad(`data-focus-into: after the open patch ${JSON.stringify(named)}`);

  // an outer live field does not stop it — that is the "outside the region"
  // half. the trigger click is synthetic so the gesture itself moves no focus.
  await page.focus(H("fx-appear-other"));
  const held = await page.evaluate(() => hookOf(document.activeElement));
  await page.evaluate(() => byHook("fx-into-self-open").click());
  const self = await settled(() => {
    const box = byHook("fx-into-self");
    return {
      ok: !!box && hookOf(document.activeElement) === "fx-into-self" && box.getAttribute("tabindex") === "-1",
      active: hookOf(document.activeElement), tabindex: box ? box.getAttribute("tabindex") : null,
    };
  });
  if (held === "fx-appear-other" && self?.ok) ok("data-focus-into: the empty value focuses the region itself, and a live field outside it does not win");
  else bad(`data-focus-into: the empty value left ${JSON.stringify({ held, self })}`);

  // closing is the ordinary removal path: no binder fires and nothing is left.
  await page.evaluate(() => byHook("fx-into-self-close").click());
  const gone = await settled(() => ({ ok: !byHook("fx-into-self"), present: !!byHook("fx-into-self") }));
  if (gone?.ok) ok("data-focus-into: closing removes the region through the ordinary patch path (no binder left behind)");
  else bad(`data-focus-into: after the close ${JSON.stringify(gone)}`);

  // a target that is focusable on its own keeps its own tab order: the binder
  // focuses it and stamps nothing. stamping `tabindex="-1"` here is what took a
  // button out of the tab order and forced consumers to re-add `tabindex="0"`.
  await page.evaluate(() => byHook("fx-into-focusable-open").click());
  const native = await settled(() => {
    const button = byHook("fx-into-button");
    return {
      ok: !!button && hookOf(document.activeElement) === "fx-into-button",
      active: hookOf(document.activeElement),
      tabindex: button ? button.getAttribute("tabindex") : "absent",
      has: button ? button.hasAttribute("tabindex") : null,
    };
  });
  if (native?.ok && native.has === false) {
    ok("data-focus-into: a natively focusable target is focused and gets NO tabindex stamp (button keeps its own tab order)");
  } else {
    bad(`data-focus-into: the button target came back ${JSON.stringify(native)} — expected focus on #fx-into-button and no tabindex attribute`);
  }
  await page.evaluate(() => byHook("fx-into-button").click());
  await page.waitForFunction(() => !byHook("fx-into-focusable"), null, { timeout: 4000 }).catch(() => {});
}

// ---------------------------------------------------------------------------
// 18g. data-focus-on-appear — the `+` control patches the composer into a slot;
//      with nothing holding focus it takes it and puts the caret at the end, and
//      with a live field elsewhere it declines.
// ---------------------------------------------------------------------------
{
  await page.evaluate(() => { if (document.activeElement && document.activeElement.blur) document.activeElement.blur(); });
  await page.evaluate(() => byHook("fx-appear-add").click());
  const appeared = await settled(() => {
    const box = byHook("fx-appear-composer");
    return {
      ok: !!box && hookOf(document.activeElement) === "fx-appear-composer" && box.selectionStart === box.value.length,
      active: hookOf(document.activeElement), caret: box ? box.selectionStart : null, value: box ? box.value : null,
    };
  });
  if (appeared?.ok) ok(`data-focus-on-appear: the patch-inserted composer takes focus with the caret at the end (${appeared.caret}/${appeared.value.length})`);
  else bad(`data-focus-on-appear: after the + patch ${JSON.stringify(appeared)}`);

  // the slot is replaced again with a live field outside it: no yank.
  await page.focus(H("fx-appear-other"));
  await page.keyboard.type("keep me");
  await page.evaluate(() => byHook("fx-appear-add").click());
  await page.waitForTimeout(500);
  const kept = await page.evaluate(() => ({
    active: hookOf(document.activeElement),
    value: byHook("fx-appear-other").value,
    composer: !!byHook("fx-appear-composer"),
  }));
  if (kept.active === "fx-appear-other" && kept.value === "keep me" && kept.composer) ok("data-focus-on-appear: a live field keeps focus and its text across the patch (no yank)");
  else bad(`data-focus-on-appear: the live field lost ${JSON.stringify(kept)}`);
}

// ---------------------------------------------------------------------------
// 18h. the boot half of both binders, on pages where the boot focus is
//      unambiguous: `?boot=appear` renders the marker at load (caret at the
//      end), `?boot=keep` has a live field inside a focus-into region, focused
//      by `autofocus` before the extension binds (never yank).
// ---------------------------------------------------------------------------
{
  const bootPage = await context.newPage();
  const bootErrors = [];
  bootPage.on("pageerror", (e) => bootErrors.push(String(e)));
  await bootPage.goto(BASE + "/behaviour?boot=appear", { waitUntil: "domcontentloaded" });
  await bootPage.waitForTimeout(900);
  const booted = await bootPage.evaluate(() => {
    const box = byHook("fx-boot-composer");
    return { active: hookOf(document.activeElement), caret: box ? box.selectionStart : null, length: box ? box.value.length : null };
  });
  if (booted.active === "fx-boot-composer" && booted.caret === booted.length && booted.length === 9) {
    ok(`data-focus-on-appear: a composer already rendered at boot takes focus with the caret at the end (${booted.caret}/${booted.length})`);
  } else {
    bad(`data-focus-on-appear at boot: ${JSON.stringify(booted)}`);
  }
  if (bootErrors.length === 0) ok("data-focus-on-appear: no uncaught page exceptions on the boot page");
  else bad(`data-focus-on-appear boot page errors: ${JSON.stringify(bootErrors)}`);
  await bootPage.close();

  // the live-field race: the client shard is a blocking head script in the
  // modular world, so the pre-bind window is the document's own start — an
  // init script parks the caret inside the region on DOMContentLoaded BEFORE
  // the engine's listener runs its bind pass. a binder that focused its target
  // unconditionally would yank it; the guard is meant to leave it alone. the
  // shard route stays held so the page is still mid-load when it arrives.
  const keepPage = await context.newPage();
  await keepPage.route("**/__assets/client.*.js", async (route) => {
    await new Promise((r) => setTimeout(r, 1500));
    await route.continue();
  });
  await keepPage.addInitScript(() => {
    document.addEventListener("DOMContentLoaded", () => {
      const el = document.querySelector('[data-testid="fx-into-keep-a"]');
      if (el) el.focus();
    });
  });
  await keepPage.goto(BASE + "/behaviour?boot=keep", { waitUntil: "domcontentloaded" });
  const parked = await keepPage.evaluate(() => hookOf(document.activeElement));
  await keepPage.waitForTimeout(1200);
  const keep = await keepPage.evaluate(() => ({
    active: hookOf(document.activeElement),
    a: byHook("fx-into-keep-a")?.value ?? null,
    targetTabindex: byHook("fx-into-keep-b")?.getAttribute("tabindex") ?? null,
    extLoaded: typeof window.WebUIEngineExt === "object",
  }));
  if (parked === "fx-into-keep-a" && keep.active === "fx-into-keep-a" && keep.a === "live" && keep.targetTabindex === null && keep.extLoaded) {
    ok("data-focus-into: a live field inside the region keeps focus when the extension binds (the binder never yanks)");
  } else {
    bad(`data-focus-into with a live field at bind: parked ${JSON.stringify(parked)}, ${JSON.stringify(keep)}`);
  }
  await keepPage.close();
}


// ---------------------------------------------------------------------------
// 19. data-theme-choice — wave A's split: `<html data-theme>` is the RESOLVED
//     theme (light/dark), `<html data-theme-mode>` is the PREFERENCE
//     (system/light/dark). aria-pressed is the preference selection contract:
//     exactly one true, matching data-theme-mode, at load and after every press.
// ---------------------------------------------------------------------------
{
  const themeSelected = () => {
    const buttons = Array.from(document.querySelectorAll("[data-theme-choice]"));
    const pressed = buttons.filter((b) => b.getAttribute("aria-pressed") === "true");
    const theme = document.documentElement.getAttribute("data-theme");
    const mode = document.documentElement.getAttribute("data-theme-mode");
    const resolved = theme === "light" || theme === "dark";
    return {
      ok: pressed.length === 1 && pressed[0].getAttribute("data-theme-choice") === mode && resolved
        && (mode === "system" || theme === mode),
      total: buttons.length,
      pressed: pressed.map((b) => b.getAttribute("data-theme-choice")),
      theme,
      mode,
    };
  };
  const atLoad = await settled(themeSelected);
  if (atLoad?.ok) ok(`data-theme-choice: exactly one aria-pressed="true" at load and it matches data-theme-mode (${atLoad.pressed[0]} -> mode ${atLoad.mode}, resolved ${atLoad.theme})`);
  else bad(`data-theme-choice: the load state was ${JSON.stringify(atLoad)} — expected exactly one pressed button matching data-theme-mode and a resolved data-theme`);

  await page.click(H("theme-dark"));
  await page.waitForTimeout(150);
  const dark = await page.evaluate(() => ({
    theme: document.documentElement.getAttribute("data-theme"),
    mode: document.documentElement.getAttribute("data-theme-mode"),
    pressed: [byHook("theme-dark").getAttribute("aria-pressed"), byHook("theme-light").getAttribute("aria-pressed")],
  }));
  const darkSelected = await settled(themeSelected);
  if (dark.mode === "dark" && dark.theme === "dark" && dark.pressed[0] === "true" && dark.pressed[1] === "false") ok("data-theme-choice: the choice applies to the preference and resolves data-theme (existing path)");
  else bad(`data-theme-choice: dark produced ${JSON.stringify(dark)}`);
  if (darkSelected?.ok && darkSelected.theme === "dark" && darkSelected.mode === "dark") ok('data-theme-choice: exactly one aria-pressed="true" after the dark press, matching data-theme-mode=dark and data-theme=dark');
  else bad(`data-theme-choice: the dark press left ${JSON.stringify(darkSelected)}`);

  await page.click(H("theme-light"));
  await page.waitForTimeout(150);
  const light = await page.evaluate(() => ({
    theme: document.documentElement.getAttribute("data-theme"),
    mode: document.documentElement.getAttribute("data-theme-mode"),
  }));
  if (light.mode === "light" && light.theme === "light") ok("data-theme-choice: the second choice applies to the preference and resolves data-theme too");
  else bad(`data-theme-choice: light produced ${JSON.stringify(light)}`);
  const lightSelected = await settled(themeSelected);
  if (lightSelected?.ok && lightSelected.theme === "light" && lightSelected.mode === "light") ok('data-theme-choice: exactly one aria-pressed="true" after the light press, matching data-theme-mode=light and data-theme=light');
  else bad(`data-theme-choice: the light press left ${JSON.stringify(lightSelected)}`);

  await page.click(H("theme-system"));
  await page.waitForTimeout(150);
  const system = await settled(themeSelected);
  if (system?.ok && system.mode === "system" && (system.theme === "light" || system.theme === "dark")) ok(`data-theme-choice: the system preference restores data-theme-mode=system and resolves data-theme=${system.theme}`);
  else bad(`data-theme-choice: the system press left ${JSON.stringify(system)}`);
}

// ---------------------------------------------------------------------------
// 20. island inertness — a behavior inside [data-webui-island] is never bound.
// ---------------------------------------------------------------------------
{
  const island = await page.evaluate(() => {
    const region = byHook("fx-island");
    const inner = byHook("island-follow");
    inner.scrollTop = 0;
    inner.dispatchEvent(new Event("scroll"));
    const control = byHook("feed");
    control.scrollTop = 0;
    control.dispatchEvent(new Event("scroll"));
    return {
      state: region.getAttribute("data-webui-island-state"),
      inside: !!inner.closest("[data-webui-island]"),
      islandState: inner.getAttribute("data-follow-state"),
      controlState: control.getAttribute("data-follow-state"),
    };
  });
  if (island.inside && island.islandState === null) ok("data-follow inside [data-webui-island]: no consequence runs (islands are behavior-free)");
  else bad(`island inertness: ${JSON.stringify(island)}`);
  if (island.controlState === "away") ok("island inertness control: the same scroll on a page region does write data-follow-state");
  else bad(`island inertness control failed (the probe would pass vacuously): ${JSON.stringify(island)}`);
}

// ---------------------------------------------------------------------------
// 21. draft behavior retired in WA-13: an unsubmitted value is NOT restored
//     across a reload and no `webui-draft:` sessionStorage key is written.
// ---------------------------------------------------------------------------
{
  await page.fill(H("draft"), "hello draft");
  await page.waitForTimeout(120);
  await page.reload({ waitUntil: "domcontentloaded" });
  await page.waitForTimeout(700);
  const restored = await page.evaluate(() => {
    let store = "throw";
    try { store = sessionStorage.getItem(draftKey("draft")); } catch { store = "throw"; }
    return { value: byHook("draft")?.value ?? null, store };
  });
  if (restored.value === "" && restored.store === null) ok("draft retired: an unsubmitted value is not restored after a reload and no webui-draft store key is written");
  else bad(`draft retired: after the reload the field read ${JSON.stringify(restored)} — expected "" and no store key`);
}

// ---------------------------------------------------------------------------
// 21b. HandlerOutcome.refresh — a `.control` whose handler returns `.refresh`:
//      the server re-renders the page in the dispatch session, diffs it against
//      the session's baseline, ships the outermost region whose bytes moved
//      (under the Wave-3 default policy — elementID identity, coarse coverage —
//      that is the page-region wrapper around the body, so a node outside the
//      changed section is recreated), and the engine's afterPatch funnel
//      restores the reader's state inside it. the wire shape is an in-place
//      `update` frame with the moved bytes — never a document load.
// ---------------------------------------------------------------------------
{
  // the reader's state, every bit of it INSIDE the region the refresh replaces.
  await page.fill(H("refresh-draft"), "draft survives a refresh");
  await page.evaluate(() => {
    document.querySelector(`${H("fx-refresh-region")} [data-scroll-key]`).scrollTop = 30;
    byHook("refresh-link").focus();
    window.__refreshSurvives = 1;
  });
  await page.waitForTimeout(150);
  const before = await page.evaluate(() => {
    const thread = document.querySelector(`${H("fx-refresh-region")} [data-scroll-key]`);
    return {
      count: (byHook("refresh-count")?.textContent || "").trim(),
      focus: hookOf(document.activeElement),
      scroll: thread ? thread.scrollTop : null,
      draft: byHook("refresh-draft")?.value ?? null,
    };
  });

  // a programmatic click: it fires the delegated handler without moving focus,
  // so the focus-return assertion below is about the patch, not about the click.
  const refreshFrameStart = wsFrames.length;
  await page.evaluate(() => byHook("refresh").click());
  await page.waitForTimeout(800);

  const after = await page.evaluate(() => {
    const thread = document.querySelector(`${H("fx-refresh-region")} [data-scroll-key]`);
    return {
      count: (byHook("refresh-count")?.textContent || "").trim(),
      focus: hookOf(document.activeElement),
      scroll: thread ? thread.scrollTop : null,
      draft: byHook("refresh-draft")?.value ?? null,
      marker: window.__refreshSurvives,
      region: !!byHook("fx-refresh-region"),
    };
  });

  // the answer's wire shape: an `update` frame whose fragments carry the moved
  // bytes. that is what separates a region patch from a document load; whether
  // a node outside the changed section kept its identity is a function of the
  // active RegionPolicy (coarse ships the outermost tracked region).
  let refreshUpdate = false;
  for (let f = refreshFrameStart; f < wsFrames.length; f++) {
    let msg;
    try { msg = JSON.parse(wsFrames[f]); } catch (e) { continue; }
    const frags = msg && Array.isArray(msg.fragments) ? msg.fragments : null;
    if (frags && frags.some((x) => x && typeof x.html === "string" && x.html.includes("refreshes: 1"))) {
      refreshUpdate = true;
      break;
    }
  }

  if (before.count === "refreshes: 0" && after.count === "refreshes: 1" && after.region) {
    ok("refresh: a .control returning .refresh re-rendered the page and patched the region carrying the new state");
  } else {
    bad(`refresh: region count went ${JSON.stringify(before.count)} -> ${JSON.stringify(after.count)} (region present: ${after.region})`);
  }
  if (refreshUpdate && after.marker === 1) {
    ok("refresh: the update was a region patch, not a document load (an update frame carried the moved bytes and page state survived)");
  } else {
    bad(`refresh: expected a region patch; update frame=${refreshUpdate}, page state=${after.marker}`);
  }
  if (before.focus === "refresh-link" && after.focus === "refresh-search") {
    ok("refresh: focus inside a data-focus-return region survives the refresh (restored to the declared id)");
  } else {
    bad(`refresh: focus was ${JSON.stringify(before.focus)} then ${JSON.stringify(after.focus)}`);
  }
  if (before.scroll === 30 && after.scroll === 30) {
    ok("refresh: a data-scroll-key offset survives the refresh (the region was replaced, the offset came back)");
  } else {
    bad(`refresh: data-scroll-key offset was ${JSON.stringify(before.scroll)} then ${JSON.stringify(after.scroll)}`);
  }
  if (before.draft === "draft survives a refresh" && after.draft === before.draft) {
    ok("refresh: a field's typed value survives the refresh patch (the replaced field was repopulated)");
  } else {
    bad(`refresh: field value was ${JSON.stringify(before.draft)} then ${JSON.stringify(after.draft)}`);
  }
}

// ---------------------------------------------------------------------------
// 21c. the seeded control after WA-13 — the server-rendered `value` is the
//      field's state: no draft sync runs, no `webui-draft:` sessionStorage key
//      is written, an identity change shows the server's new seed, and the same
//      identity re-rendered keeps the reader's keystrokes through the patch.
// ---------------------------------------------------------------------------
{
  const draftValue = () => page.evaluate(() => byHook("fx-seed")?.value ?? null);
  const stored = (key) => page.evaluate((k) => {
    try { return sessionStorage.getItem("webui-draft:" + k); } catch { return null; }
  }, key);
  const settled = async (expected, timeout = 4000) => {
    const deadline = Date.now() + timeout;
    for (;;) {
      if ((await draftValue()) === expected) return true;
      if (Date.now() > deadline) return false;
      await page.waitForTimeout(50);
    }
  };

  const seedIdentity = () => page.evaluate(() => {
    const el = byHook("fx-seed");
    const state = (byHook("fx-seed-state")?.textContent || "").trim();
    return {
      key: el?.getAttribute("data-draft-id") ?? null,
      name: (/identity: ([ab])/.exec(state) || [])[1] ?? null,
    };
  });
  const start = await page.evaluate(() => {
    const el = byHook("fx-seed");
    return {
      value: el?.value ?? null,
      identity: el?.getAttribute("data-draft-id") ?? null,
      seed: el?.getAttribute("data-draft-value") ?? null,
    };
  });
  if (start.value === "server-a" && !!start.identity && start.seed === "server-a") {
    ok("clean morph (draft retired): the control carries an identity and a seed, and starts at the server's text");
  } else {
    bad(`clean morph (draft retired): the fixture field read ${JSON.stringify(start)}`);
  }

  await page.fill(H("fx-seed"), "typed-a");
  await page.waitForTimeout(120);
  const storedA = await stored(start.identity);
  const nameA = (await seedIdentity()).name;
  if (storedA === null && nameA === "a") ok("draft retired: typing under identity a writes no webui-draft store key");
  else bad(`draft retired: identity ${JSON.stringify(nameA)} held ${JSON.stringify(storedA)} after typing — expected null`);

  await page.click(H("fx-seed-switch"));
  const switched = await settled("server-b");
  const afterSwitch = await page.evaluate(() => {
    const el = byHook("fx-seed");
    return { value: el?.value ?? null, identity: el?.getAttribute("data-draft-id") ?? null };
  });
  const nameB = (await seedIdentity()).name;
  if (switched && nameB === "b") {
    ok('clean morph (draft retired): an identity change renders the server\'s seed ("server-b"), not the typed value');
  } else {
    bad(`clean morph (draft retired): after the switch to identity b the field read ${JSON.stringify(afterSwitch)} (deadline ${switched})`);
  }
  if (afterSwitch.value !== "typed-a") ok("clean morph (draft retired): the old identity's typed text did not leak into the new identity");
  else bad("clean morph (draft retired): the old identity's typed value survived the identity change");
  const storedB = await stored(afterSwitch.identity);
  if (storedB === null) ok("draft retired: the identity switch writes no webui-draft store key");
  else bad(`draft retired: identity b's key held ${JSON.stringify(storedB)} after the switch — expected null`);

  await page.fill(H("fx-seed"), "typed-b");
  await page.waitForTimeout(120);
  await page.click(H("fx-seed-repatch"));
  const repatched = await settled("typed-b");
  const afterRepatch = await page.evaluate(() => ({
    value: byHook("fx-seed")?.value ?? null,
    identity: byHook("fx-seed")?.getAttribute("data-draft-id") ?? null,
    state: (byHook("fx-seed-state")?.textContent || "").trim(),
  }));
  const nameAfterRepatch = (await seedIdentity()).name;
  if (repatched && nameAfterRepatch === "b" && /identity: b/.test(afterRepatch.state)) {
    ok("clean morph (draft retired): the same identity re-rendered keeps the reader's keystrokes (typed-b survived the patch)");
  } else {
    bad(`clean morph (draft retired): after the same-identity re-patch the field read ${JSON.stringify(afterRepatch)} (deadline ${repatched})`);
  }

  await page.click(H("fx-seed-switch"));
  const switchedBack = await settled("server-a");
  const storedBackA = await stored(start.identity);
  if (switchedBack && storedBackA === null && (await draftValue()) === "server-a") {
    ok("draft retired: switching back renders the server seed (server-a) and writes no webui-draft store key");
  } else {
    bad(`draft retired: switching back read ${JSON.stringify(await draftValue())}, identity a's key held ${JSON.stringify(storedBackA)} (deadline ${switchedBack})`);
  }
}

// ---------------------------------------------------------------------------
// 22. data-reltime repaints on its 60 s tick (the last assertion: it waits).
//     the tick is a 60 s interval from shard load, so the label is read until
//     it moves (up to two ticks) rather than after one fixed 61 s wait — the
//     phase between the read and the interval fire is what decides a fixed
//     wait, not the repaint.
// ---------------------------------------------------------------------------
{
  const before = await page.evaluate(() => (byHook("rel-2")?.textContent || "").trim());
  let after = before;
  const deadline = Date.now() + 125000;
  while (Date.now() < deadline && after === before) {
    await page.waitForTimeout(2000);
    after = await page.evaluate(() => (byHook("rel-2")?.textContent || "").trim());
  }
  if (/^\d+m$/.test(before) && /^\d+m$/.test(after) && after !== before) {
    ok(`data-reltime: the label repaints on the 60 s tick (${before} -> ${after})`);
  } else {
    bad(`data-reltime: no repaint in 125 s (${JSON.stringify(before)} -> ${JSON.stringify(after)})`);
  }
}

// ---------------------------------------------------------------------------
// 22b. data-selection-quote — a selection inside the region raises the pill,
//      and activating it sends {payload: <text>} to the region's component.
// ---------------------------------------------------------------------------
{
  const phrase = "quick brown fox";
  // `scroll-behavior: smooth` is the sheet's, so an instant scroll is asked for
  // explicitly: a smooth one is still in flight when the selection is made, and
  // the engine hides the pill on the next scroll event.
  await page.evaluate(() => byHook("fx-sq-text")?.scrollIntoView({ block: "center", behavior: "instant" }));
  await page.waitForTimeout(120);
  const from = wsSent.length;
  // the fixture's component ids are minted (`i-<8 base36>` now); the selection
  // attribute carries the minted id, so read the expected component off it.
  const sqComponent = await page.evaluate(() => {
    const el = byHook("fx-sq-text");
    const raw = el ? el.getAttribute("data-selection-quote") || "" : "";
    return raw.split("|")[0];
  });
  const selected = await page.evaluate((text) => {
    const root = byHook("fx-sq-text");
    const node = root && root.firstChild;
    if (!node) { return null; }
    const at = (node.textContent || "").indexOf(text);
    if (at < 0) { return null; }
    const range = document.createRange();
    range.setStart(node, at);
    range.setEnd(node, at + text.length);
    const sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
    document.dispatchEvent(new Event("selectionchange"));
    return sel.toString();
  }, phrase);
  const pill = await settled(() => {
    const el = document.querySelector(".selected-text-reply-btn.visible");
    return { ok: !!el && (el.textContent || "").trim() === "Reply with Section", label: el ? el.textContent : null };
  });
  if (!/^i-[0-9a-z]+$/.test(sqComponent || "")) {
    bad(`data-selection-quote: the region's component id is not a minted token (${JSON.stringify(sqComponent)})`);
  } else if (!selected) {
    bad("data-selection-quote: the fixture region or its phrase is missing");
  } else if (!pill?.ok) {
    bad(`data-selection-quote: no visible pill after selecting inside the region (${JSON.stringify(pill)})`);
  } else {
    ok("data-selection-quote: a selection wholly inside the region raises the pill with the attribute's label");
    await page.click(".selected-text-reply-btn.visible");
    let sent = null;
    for (let i = 0; i < 40 && !sent; i++) {
      for (let f = from; f < wsSent.length; f++) {
        let msg = null;
        try { msg = JSON.parse(wsSent[f]); } catch (e) { continue; }
        if (msg && msg.type === "event" && msg.component === sqComponent &&
            msg.data && msg.data.payload === selected) { sent = msg; break; }
      }
      if (!sent) { await page.waitForTimeout(50); }
    }
    if (sent) ok(`data-selection-quote: activation sent {component: ${sqComponent} (minted), payload: ${JSON.stringify(selected)}}`);
    else bad(`data-selection-quote: the click sent no matching frame for minted component ${sqComponent} (${wsSent.length - from} frame(s) sent)`);
    const gone = await settled(() => ({ ok: !document.querySelector(".selected-text-reply-btn.visible") }), undefined, 10);
    if (gone?.ok) ok("data-selection-quote: activation hides the pill");
    else bad("data-selection-quote: the pill stayed visible after activation");
  }
}

// ---------------------------------------------------------------------------
// 23. runtime hygiene: no uncaught exceptions, no unexpected console errors.
// ---------------------------------------------------------------------------
{
  const unexpected = consoleErrors.filter((t) =>
    !/behaviour-island\.wasm/.test(t) && !/Failed to load resource/.test(t) && !/websocket|ws:\/\//i.test(t)
  );
  if (pageErrors.length === 0) ok("no uncaught page exceptions while driving every consequence");
  else bad(`page exceptions: ${JSON.stringify(pageErrors)}`);
  if (unexpected.length === 0) ok("no unexpected console errors (the island 404 degrade and ws handshake noise filtered)");
  else bad(`unexpected console errors: ${JSON.stringify(unexpected.slice(0, 5))}`);
}

// ---------------------------------------------------------------------------
// 24. the documented degrade: abort the client shard request and the page
//     keeps its core consequences. a fresh context, so this page's error
//     budget is its own — no uncaught exception, the shard fetch fails, the
//     core still writes data-follow-state, and the feature consequences stay
//     inert. (the old runtime logged "behavior extension unavailable" from its
//     async loadExt path; the modular engine emits a blocking head script, so
//     the failure surfaces as the aborted shard request and no engine warning.)
// ---------------------------------------------------------------------------
{
  const degraded = await browser.newContext({ viewport: { width: 1200, height: 800 } });
  await degraded.addInitScript(FIXTURE_HOOKS);
  await degraded.route("**/__assets/client.*.js", (route) => route.abort());
  const degradedPage = await degraded.newPage();
  const degradedErrors = [];
  const shardFailures = [];
  degradedPage.on("pageerror", (e) => degradedErrors.push(String(e)));
  degradedPage.on("requestfailed", (r) => { if (/\/__assets\/client\.[0-9a-f]{8}\.js/.test(r.url())) shardFailures.push(r.url()); });
  await degradedPage.goto(BASE + "/behaviour", { waitUntil: "domcontentloaded" });
  await degradedPage.waitForTimeout(900);
  const state = await degradedPage.evaluate(() => {
    const feed = byHook("feed");
    feed.scrollTop = 0;
    feed.dispatchEvent(new Event("scroll"));
    return {
      follow: feed.getAttribute("data-follow-state"),
      reltime: (byHook("rel-1")?.textContent || "").trim(),
      roving: byHook("rov-1").getAttribute("tabindex"),
    };
  });
  const aborted = shardFailures.length === 1;
  const coreWorks = state.follow === "away";
  const extInert = state.reltime === "-" && state.roving === null;
  if (degradedErrors.length === 0 && aborted && coreWorks && extInert) {
    ok(`client shard aborted: no uncaught errors, one failed shard request, data-follow still writes data-follow-state="${state.follow}", and data-reltime/data-roving stay inert (${JSON.stringify(state.reltime)}, tabindex ${JSON.stringify(state.roving)})`);
  } else {
    bad(`the degrade path failed — errors ${JSON.stringify(degradedErrors)}, aborted ${JSON.stringify(shardFailures)}, follow ${JSON.stringify(state.follow)}, reltime ${JSON.stringify(state.reltime)}, roving-tabindex ${JSON.stringify(state.roving)}`);
  }
  await degraded.close();
}

// ---------------------------------------------------------------------------
// 25. the residue proof page: every §20 row, zero consumer JavaScript.
// ---------------------------------------------------------------------------
{
  const residueHTML = await (await fetch(BASE + "/residue")).text();
  const scriptTags = [...residueHTML.matchAll(/<script\b[^>]*>/g)].map((m) => m[0]);
  // the framework-owned client shard is a served asset now: a data-webui-client
  // shard script is not consumer JavaScript — its attributes come from framework
  // behavior marks on the page. any other src-less/non-nonce script still fails.
  const shardTags = scriptTags.filter((s) => /src="\/__assets\/client\.[0-9a-f]{8}\.js"/.test(s) && /data-webui-client/.test(s));
  const foreign = scriptTags.filter((s) => !/src="\/ui\//.test(s) && !/nonce=/.test(s) && !shardTags.includes(s));
  const wiredInPage = /addEventListener\s*\(/.test(residueHTML);
  if (foreign.length === 0 && !wiredInPage && shardTags.length <= 1) {
    ok(`residue page carries no consumer script (${scriptTags.length} script tag(s): ${shardTags.length} framework shard + engine + the nonce'd prelude only)`);
  } else {
    bad(`residue page carries consumer script: foreign=${JSON.stringify(foreign)} wiredInPage=${wiredInPage} shards=${shardTags.length}`);
  }

  const residue = await browser.newContext({
    viewport: { width: 1200, height: 800 },
    permissions: ["clipboard-read", "clipboard-write"],
  });
  await residue.addInitScript(FIXTURE_HOOKS);
  const rp = await residue.newPage();
  const residueErrors = [];
  rp.on("pageerror", (e) => residueErrors.push(String(e)));
  await rp.goto(BASE + "/residue", { waitUntil: "domcontentloaded" });
  await rp.waitForTimeout(700);

  // outline: a server-rendered anchor scrolls and flashes.
  await rp.locator(`${H("res-outline")} a`).nth(1).click();
  const flashed = await rp.evaluate(() => byHook("res-sec-2")?.hasAttribute("data-scroll-flash") === true);
  await rp.waitForTimeout(600);
  const jumped = await rp.evaluate(() => Math.abs(byHook("res-sec-2").getBoundingClientRect().top) < 220);
  if (jumped && flashed) ok("residue/outline: the anchor scrolled the section into view and flashed it");
  else bad(`residue/outline: jumped=${jumped} flashed=${flashed}`);

  // rename: inline edit + native submit + .refresh.
  await rp.fill(H("res-name-input"), "renamed plan");
  await rp.click(H("res-rename-save"));
  await rp.waitForFunction(() => (byHook("res-rename-value")?.textContent || "").includes("renamed plan"), null, { timeout: 4000 }).catch(() => {});
  const namePatched = await rp.evaluate(() => (byHook("res-rename-value")?.textContent || "").includes("renamed plan"));
  if (namePatched) ok("residue/rename: the inline edit saved and .refresh patched the region with the new name");
  else bad("residue/rename: the refreshed region did not carry the new name");

  // card rename: the same shape on a second region.
  await rp.fill(H("res-card-input"), "ship it now");
  await rp.click(H("res-card-save"));
  await rp.waitForFunction(() => (byHook("res-card-value")?.textContent || "").includes("ship it now"), null, { timeout: 4000 }).catch(() => {});
  const cardPatched = await rp.evaluate(() => (byHook("res-card-value")?.textContent || "").includes("ship it now"));
  if (cardPatched) ok("residue/card: the card rename round-tripped through .refresh");
  else bad("residue/card: the card region did not carry the new title");

  // session menus: the server-rendered DismissStack menus. the engine's dismiss
  // stack retired in WA-11 (no layer list, no Escape/outside-click ordering), so
  // Escape leaves both menus in place; each menu's own close control still
  // routes its close event and patches the menu out.
  await rp.click(H("res-open-a"));
  await rp.waitForTimeout(250);
  await rp.click(H("res-open-b"));
  await rp.waitForTimeout(250);
  await rp.keyboard.press("Escape");
  await rp.waitForTimeout(300);
  const afterFirst = await rp.evaluate(() => ({
    a: !!byHook("res-menu-a"),
    b: !!byHook("res-menu-b"),
    popovers: document.querySelectorAll(":popover-open").length,
  }));
  await rp.keyboard.press("Escape");
  await rp.waitForTimeout(300);
  const afterSecond = await rp.evaluate(() => ({
    a: !!byHook("res-menu-a"),
    b: !!byHook("res-menu-b"),
  }));
  await rp.click(H("res-menu-a-close"));
  await rp.waitForTimeout(350);
  await rp.click(H("res-menu-b-close"));
  await rp.waitForTimeout(350);
  const closedByControls = await rp.evaluate(() => ({
    a: !!byHook("res-menu-a"),
    b: !!byHook("res-menu-b"),
  }));
  if (afterFirst.a && afterFirst.b && afterFirst.popovers === 0 && afterSecond.a && afterSecond.b &&
      !closedByControls.a && !closedByControls.b) {
    ok("residue/menus: Escape leaves the DismissStack menus in place (no layer stack) and each menu's own close control patches it out");
  } else {
    bad(`residue/menus: after first ${JSON.stringify(afterFirst)}, after second ${JSON.stringify(afterSecond)}, after controls ${JSON.stringify(closedByControls)}`);
  }

  // disclosures: native details toggle, and open state survives a refresh.
  await rp.click(`${H("res-chip")} > summary`);
  await rp.waitForTimeout(150);
  const chipOpen = await rp.evaluate(() => byHook("res-chip").open === true);
  await rp.fill(H("res-name-input"), "renamed again");
  await rp.click(H("res-rename-save"));
  await rp.waitForTimeout(700);
  const chipAfterPatch = await rp.evaluate(() => byHook("res-chip").open === true);
  await rp.click(`${H("res-group")} > summary`);
  await rp.click(`${H("res-skills")} > summary`);
  await rp.waitForTimeout(150);
  const othersOpen = await rp.evaluate(() => byHook("res-group").open === true && byHook("res-skills").open === true);
  if (chipOpen && chipAfterPatch && othersOpen) {
    ok("residue/disclosure: the chip, session group and skill category toggle, and an open disclosure survives a refresh patch");
  } else {
    bad(`residue/disclosure: chipOpen=${chipOpen} afterPatch=${chipAfterPatch} others=${othersOpen}`);
  }

  // copy halves: data-copy writes the clipboard and the engine shows its toast.
  await rp.click(H("res-copy-btn"));
  await rp.waitForTimeout(400);
  const copied = await rp.evaluate(() => navigator.clipboard.readText().catch(() => ""));
  const toast = await rp.evaluate(() => (document.querySelector("[data-webui-toast]")?.textContent || "").trim());
  if (copied === "echo hello" && /Copied/i.test(toast)) {
    ok("residue/copy: data-copy wrote the clipboard and the engine's toast reported it");
  } else {
    bad(`residue/copy: clipboard=${JSON.stringify(copied)} toast=${JSON.stringify(toast)}`);
  }

  if (residueErrors.length === 0) ok("residue: no uncaught page errors while driving every row");
  else bad(`residue page errors: ${JSON.stringify(residueErrors)}`);
  await residue.close();
}

// ---------------------------------------------------------------------------
// §24. upload drag-active: the drag state is the framework's, the styling the
//      consumer's. a drag over the zone paints `data-upload-active`, and the
//      mark clears on dragleave (a nested-child leave included), drop, and
//      dragend — which fires on the drag SOURCE, not the zone.
// ---------------------------------------------------------------------------
{
  const zoneSel = `${H("fx-upload")} [data-upload-into]`;
  const zones = await page.evaluate((sel) => document.querySelectorAll(sel).length, zoneSel);
  if (zones >= 3) ok(`upload/drag-active: the fixture renders ${zones} zones carrying data-upload-into`);
  else bad(`upload/drag-active: expected the three fixture zones, found ${zones} [data-upload-into] under #fx-upload`);

  const drag = await page.evaluate((sel) => {
    const zone = document.querySelector(sel);
    if (!zone) { return { error: "no zone" }; }
    const title = zone.querySelector(".file-drop__title");
    if (!title) { return { error: "no nested child to leave through" }; }
    const fire = (target, type, related) => {
      const event = new DragEvent(type, {
        bubbles: true, cancelable: true, composed: true,
        dataTransfer: new DataTransfer(), relatedTarget: related || null
      });
      target.dispatchEvent(event);
      return event;
    };
    const marked = () => zone.hasAttribute("data-upload-active");
    const out = {};

    // a drag arrives from outside: dragenter then dragover, and the zone's
    // dragover must stay preventDefault'ed (the affordance is additive).
    fire(zone, "dragenter", null);
    const over = fire(zone, "dragover", null);
    out.enterMarked = marked();
    out.enterValue = zone.getAttribute("data-upload-active");
    out.overPrevented = over.defaultPrevented;

    // the pointer moves from the zone onto its own title: dragenter on the
    // child (related target inside), dragleave on the zone (related target the
    // child), dragleave on the child (related target back in the zone). a
    // binder that clears on every dragleave flickers the affordance here.
    fire(title, "dragenter", zone);
    fire(zone, "dragleave", title);
    fire(title, "dragleave", zone);
    out.nestedKept = marked();

    // the pointer leaves the zone for good: related target outside.
    fire(zone, "dragleave", document.body);
    out.leftCleared = !marked();

    // re-enter, then drop with an empty DataTransfer.
    fire(zone, "dragenter", null);
    out.reEntered = marked();
    const drop = fire(zone, "drop", null);
    out.dropCleared = !marked();
    out.dropPrevented = drop.defaultPrevented;

    // re-enter, then a dragend that fires on the drag SOURCE and bubbles to
    // document — the zone never hears it directly.
    fire(zone, "dragenter", null);
    out.reEnteredForEnd = marked();
    document.dispatchEvent(new DragEvent("dragend", { bubbles: true }));
    out.docEndCleared = !marked();

    // and a dragend that lands on the zone itself.
    fire(zone, "dragenter", null);
    fire(zone, "dragend", null);
    out.zoneEndCleared = !marked();

    out.residual = marked();
    return out;
  }, zoneSel);

  if (drag && drag.enterMarked && drag.enterValue === "" && drag.overPrevented) {
    ok("upload/drag-active: dragenter+dragover on the zone paints data-upload-active and dragover stays preventDefault'ed");
  } else {
    bad(`upload/drag-active: after dragenter+dragover the mark is ${JSON.stringify(drag)}`);
  }
  if (drag && drag.nestedKept) ok("upload/drag-active: a dragleave on a nested child with a related target inside the zone keeps the mark");
  else bad(`upload/drag-active: the nested-child dragleave cleared the mark (${JSON.stringify(drag)})`);
  if (drag && drag.leftCleared) ok("upload/drag-active: a dragleave whose related target is outside the zone clears the mark");
  else bad(`upload/drag-active: a dragleave out of the zone left the mark (${JSON.stringify(drag)})`);
  if (drag && drag.reEntered && drag.dropCleared && drag.dropPrevented) {
    ok("upload/drag-active: drop with an empty DataTransfer clears the mark and stays preventDefault'ed");
  } else {
    bad(`upload/drag-active: drop did not clear the mark (${JSON.stringify(drag)})`);
  }
  if (drag && drag.reEnteredForEnd && drag.docEndCleared) {
    ok("upload/drag-active: a document-level dragend (the real drag source's) clears the mark");
  } else {
    bad(`upload/drag-active: a document-level dragend left the mark (${JSON.stringify(drag)})`);
  }
  if (drag && drag.zoneEndCleared && !drag.residual) {
    ok("upload/drag-active: a dragend on the zone itself clears the mark and leaves no residue");
  } else {
    bad(`upload/drag-active: a zone dragend left the mark (${JSON.stringify(drag)})`);
  }
}

// ---------------------------------------------------------------------------
// 24. the whole-page refresh fragment carries no <head>. a `.refresh` whose
//     changed bytes sit OUTSIDE every region cannot be a region patch, so the
//     server ships the page region instead — and that payload is the document
//     WITHOUT its `<head>` element. a fragment is parsed in the context of the
//     element it replaces, so the head's nodes would otherwise arrive as body
//     siblings of the region (the charset/viewport metas, the csp meta, the
//     styles and the engine script), which is exactly the string surgery this
//     removes from a consumer. the served document keeps its head: only the
//     fragment drops it.
// ---------------------------------------------------------------------------
{
  const countBefore = await page.evaluate(() => (byHook("page-refresh-count")?.textContent || "").trim());
  // the page region's id is minted now: discover it from the served document
  // (the body's first element is the region wrapper) instead of pinning a
  // readable name the fixture no longer renders.
  const regionID = await page.evaluate(() => document.body.firstElementChild?.id || "");
  const from = wsFrames.length;
  await page.evaluate(() => byHook("page-refresh").click());

  // the frame this click caused — scanned from `from`, so an earlier row's
  // frame can never satisfy the row.
  let fragment = null;
  for (let i = 0; i < 40 && fragment === null; i++) {
    await page.waitForTimeout(100);
    for (let f = from; f < wsFrames.length; f++) {
      let msg;
      try { msg = JSON.parse(wsFrames[f]); } catch (e) { continue; }
      const frags = msg && Array.isArray(msg.fragments) ? msg.fragments : [];
      const hit = frags.find((x) => x && x.id === regionID && typeof x.html === "string");
      if (hit) { fragment = hit.html; break; }
    }
  }

  // the applied consequence: replacing #webui-page with a head-carrying
  // fragment puts the head's first node in its place, so the region element
  // would vanish and the page-level counter would never move.
  let applied = null;
  for (let i = 0; i < 40; i++) {
    applied = await page.evaluate((rid) => ({
      regions: rid ? document.querySelectorAll(`[id="${rid}"]`).length : 0,
      count: (byHook("page-refresh-count")?.textContent || "").trim(),
    }), regionID);
    if (applied.regions === 1 && applied.count !== countBefore) break;
    await page.waitForTimeout(100);
  }

  if (fragment === null) {
    bad(`page-refresh: the click produced no #webui-page fragment within 4s — the whole-page branch was never reached (${wsFrames.length - from} frame(s), ${JSON.stringify(countBefore)} → ${JSON.stringify(applied && applied.count)})`);
  } else if (!fragment.includes(`id="${regionID}"`)) {
    bad(`page-refresh: the page-region fragment is not a document render: ${JSON.stringify(fragment.slice(0, 200))}`);
  } else {
    const headAt = fragment.toLowerCase().indexOf("<head");
    if (headAt >= 0) {
      bad(`page-refresh: the #webui-page fragment still carries <head at byte ${headAt}: ${JSON.stringify(fragment.slice(Math.max(0, headAt - 40), headAt + 160))}`);
    } else if (!(applied && applied.regions === 1 && applied.count !== countBefore)) {
      bad(`page-refresh: the head-less fragment did not apply — #webui-page × ${applied && applied.regions}, ${JSON.stringify(countBefore)} → ${JSON.stringify(applied && applied.count)}`);
    } else {
      ok("refresh/page: a whole-page .refresh ships a #webui-page fragment that carries no <head> element");
    }
  }

  // full navigation is untouched: a plain GET still serves the document with
  // its head, so nothing a first load needs went missing.
  const served = await (await fetch(BASE + "/behaviour")).text();
  if (served.includes("<head>") && served.includes("</head>") && regionID && served.includes(`id="${regionID}"`)) {
    ok("refresh/page: the HTTP whole-document render still carries its <head> — only the fragment drops it");
  } else {
    bad(`refresh/page: the served document lost its head or its page region: ${JSON.stringify(served.slice(0, 200))}`);
  }
}

// ---------------------------------------------------------------------------
// 25. native popover: the server-state boot sync. the kernel's popover bridge
//     watches the `data-popover` marker (bare on the panel, or `=<panel-id>` on
//     another element) and maps it onto `showPopover()`/`hidePopover()` on boot
//     and on every after-patch sweep; a panel the bridge never opened is left
//     alone, and a missing `showPopover` degrades without throwing. the retired
//     machinery (layer stack, data-dismiss registry, data-open observer) is gone
//     from the served kernel.
// ---------------------------------------------------------------------------
{
  const kernel = await page.evaluate(async () => {
    const res = await fetch("/ui/webui-kernel.js");
    return { status: res.status, text: await res.text() };
  });
  const retired = ["popoverWatch", "onPopoverMutation", "scanOpened", "openPopoverLayers",
    "openerPending", "OPENER_TTL", "onDocClick", "onPopoverClick", "topLayer", "closeLayer",
    "dismissGate", "dismissEls", "MutationObserver", "data-open"];
  const present = retired.filter((token) => kernel.text.includes(token));
  if (kernel.status === 200 && present.length === 0 && kernel.text.includes("showPopover") && kernel.text.includes("data-popover")) {
    ok(`popover: the served kernel carries the native boot sync (showPopover + data-popover) and none of the retired machinery (${kernel.text.length} B)`);
  } else {
    bad(`popover: the served kernel still carries retired machinery: ${JSON.stringify({ status: kernel.status, present })}`);
  }

  await ensurePopProbe(page);
  await page.evaluate(() => {
    const sync = document.getElementById("pop-probe-sync");
    function panel(id, bare) {
      const el = document.createElement("div");
      el.id = id;
      el.setAttribute("popover", "manual");
      if (bare) { el.setAttribute("data-popover", ""); }
      el.textContent = "server state " + id;
      return el;
    }
    function marker(id, panelID) {
      const el = document.createElement("span");
      el.id = id;
      el.setAttribute("data-popover", panelID);
      return el;
    }
    sync.appendChild(panel("pop-sync-bare", true));
    sync.appendChild(panel("pop-sync-named", false));
    sync.appendChild(marker("pop-sync-named-marker", "pop-sync-named"));
    return true;
  });
  const patchNow = async () => {
    await page.evaluate(() => { const control = byHook("patch"); if (control) { control.click(); } });
    await page.waitForTimeout(500);
  };
  const syncRead = (id) => page.evaluate((panelID) => {
    const el = document.getElementById(panelID);
    return { exists: !!el, open: !!el && el.matches(":popover-open"), marker: !!el && el.hasAttribute("data-popover") };
  }, id);

  await patchNow();
  const bare = await syncRead("pop-sync-bare");
  if (bare.exists && bare.open && bare.marker) {
    ok("popover: an after-patch sweep opens a panel carrying the bare data-popover server-state marker (showPopover)");
  } else {
    bad(`popover: the bare marker panel after a patch was ${JSON.stringify(bare)}`);
  }

  const named = await syncRead("pop-sync-named");
  if (named.exists && named.open && !named.marker) {
    ok('popover: a data-popover="<panel-id>" marker on another element opens the paired panel (showPopover)');
  } else {
    bad(`popover: the paired-id marker left ${JSON.stringify(named)}`);
  }

  await page.evaluate(() => {
    const el = document.getElementById("pop-sync-bare");
    if (el) { el.removeAttribute("data-popover"); }
    return true;
  });
  await patchNow();
  const cleared = await syncRead("pop-sync-bare");
  if (bare.open && !cleared.open) {
    ok("popover: removing the marker and patching hides the panel the bridge opened (hidePopover)");
  } else {
    bad(`popover: the cleared marker left ${JSON.stringify(cleared)}`);
  }

  await page.evaluate(() => {
    const a = document.getElementById("pop-sync-named");
    if (a) { a.removeAttribute("data-popover"); a.id = "pop-sync-gone"; }
    const m = document.getElementById("pop-sync-named-marker");
    if (m) { m.removeAttribute("data-popover"); }
    return true;
  });
  await patchNow();

  // two auto popovers share one group: opening the second closes the first.
  await popTrigger(page, "pop-probe-trigger");
  await page.waitForTimeout(150);
  await popTrigger(page, "pop-probe-trigger-b");
  await page.waitForTimeout(200);
  const groupA = await popRead(page, "pop-probe-panel");
  const groupB = await popRead(page, "pop-probe-panel-b");
  if (!groupA.open && groupB.open) {
    ok("popover: two auto popovers share one group — opening the second closes the first (native mutual exclusion)");
  } else {
    bad(`popover: the auto group left a=${JSON.stringify(groupA)} b=${JSON.stringify(groupB)}`);
  }

  // forced fallback: a panel whose showPopover/hidePopover are missing must not
  // throw, must stay closed, and must keep its marker for CSS.
  await page.evaluate(() => {
    const sync = document.getElementById("pop-probe-sync");
    const el = document.createElement("div");
    el.id = "pop-sync-fallback";
    el.setAttribute("popover", "manual");
    el.setAttribute("data-popover", "");
    el.textContent = "fallback";
    el.showPopover = undefined;
    el.hidePopover = undefined;
    sync.appendChild(el);
    return true;
  });
  const errorsBefore = pageErrors.length;
  await patchNow();
  const fallback = await page.evaluate(() => {
    const el = document.getElementById("pop-sync-fallback");
    return { exists: !!el, open: !!el && el.matches(":popover-open"), marker: !!el && el.hasAttribute("data-popover") };
  });
  if (fallback.exists && !fallback.open && fallback.marker && pageErrors.length === errorsBefore) {
    ok("popover: forced fallback — without showPopover/hidePopover the bridge does nothing, never throws, and leaves the data-popover marker for CSS");
  } else {
    bad(`popover: the forced fallback left ${JSON.stringify(fallback)} (new page errors: ${JSON.stringify(pageErrors.slice(errorsBefore))})`);
  }
}

await browser.close();
server.kill();

console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
if (fail > 0) {
  console.log("BEHAVIOUR PROBE FAIL");
  process.exit(1);
}
console.log(skip > 0 ? "BEHAVIOUR PROBE PASS (with skips — an environmental gap was reported, never a pass)" : "BEHAVIOUR PROBE PASS");
process.exit(0);
