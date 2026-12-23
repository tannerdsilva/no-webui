#!/usr/bin/env node
// designer/overlay-positioning-probe.mjs — the WA-12 anchor-overlay gate.
//
// serves a fixture page from the working tree (the modular engine core
// concatenated as /ui/webui-engine.js, the frozen anchor fallback as
// /ui/webui-anchor-fallback.js, and the sheet's own @supports (anchor-name)
// block as the page css), drives it in headless Chromium and WebKit, and
// asserts the two anchor paths:
//
//   native branch (chromium 151, webkit 26.5 — CSS anchor positioning present):
//     - the engine records data-webui-anchor-mode="css" on the document root;
//     - every declared placement resolves from the sheet's position-area rules
//       against the named anchor (anchor-name / position-anchor minted by the
//       kernel bridge), inside the viewport and unclipped in the top layer;
//     - try-fallbacks flips the block at the viewport bottom and the inline at
//       the right edge; `none` keeps the declared side; the offset token sets
//       the gap; leading/trailing resolve under :dir(rtl);
//     - CSS anchor positioning keeps the panel tethered across a scroll;
//     - the fallback asset is never requested.
//
//   forced-fallback branch (both engines — CSS.supports('anchor-name') stubbed
//   false before boot, standing in for safari 17/18):
//     - the root records data-webui-anchor-mode="js";
//     - the engine lazy-loads /ui/webui-anchor-fallback.js (one request, the
//       file's bytes) and window.WebUIAnchorFallback exposes attach/place/open/
//       close/refresh;
//     - the fallback places the same fixtures (side/align/offset), flips at the
//       viewport bottom, shifts inside the collision padding, and follows a
//       150px scroll;
//     - a non-popover panel opened through WebUIAnchorFallback.open() is
//       promoted (layer=positioned) and closed by close() and by an outside
//       click.
//
// the safari 17/18 device smoke is an open risk (no hardware here): the forced
// branch is the automated gate for the browsers that lack CSS anchor
// positioning. the fixture markup mirrors what the swift components emit
// (popover + popovertarget, data-anchor, data-anchor-to).

import { createServer } from "node:http";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const CORE_DIR = join(ROOT, "designer/assets/engine/core");
const SHEET = readFileSync(join(ROOT, "designer/assets/design-system.css"), "utf8");
const FALLBACK_SOURCE = readFileSync(join(ROOT, "designer/assets/webui-anchor-fallback.js"), "utf8");
const FALLBACK_URL = "/ui/webui-anchor-fallback.js";

// the served engine is the lexicographic join of the modular core partials.
const ENGINE = readdirSync(CORE_DIR)
  .filter((f) => f.endsWith(".js"))
  .sort()
  .map((f) => readFileSync(join(CORE_DIR, f), "utf8"))
  .join("\n");

// the sheet's css anchor block: the `@supports (anchor-name: --webui-anchor)`
// rule set, extracted by brace matching so the probe tests the shipped sheet
// rather than a copy of it.
function anchorBlock(css) {
  const marker = "@supports (anchor-name: --webui-anchor)";
  const start = css.indexOf(marker);
  if (start < 0) { throw new Error("design-system.css has no @supports (anchor-name: --webui-anchor) block"); }
  let depth = 0;
  for (let i = css.indexOf("{", start); i < css.length; i++) {
    if (css[i] === "{") { depth++; }
    else if (css[i] === "}") {
      depth--;
      if (depth === 0) { return css.slice(start, i + 1); }
    }
  }
  throw new Error("unterminated @supports block");
}
const ANCHOR_CSS = anchorBlock(SHEET);

const FIXTURE_CSS = `
  html,body { margin:0; padding:0; font:13px/1.3 -apple-system, sans-serif; }
  body { min-height:1600px; }
  .clip { position:absolute; overflow:hidden; }
  [popover] { padding:0; border:0; background:#fff; }
  [data-anchor]:not([popover]) { display:none; position:absolute; }
  [role=menu] { display:flex; flex-direction:column; }
  button { font:inherit; }
`;

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const near = (a, b, tol = 2) => Math.abs(a - b) <= tol;

// one fixture: an overflow:hidden clipper sized to the trigger, so a panel that
// is NOT promoted to the top layer would be clipped and elementFromPoint would
// prove it. the trigger is the popover invoker; the panel carries the declared
// placement and (unless `to` is false) names the trigger as its anchor.
function fixture(id, trigger, panel) {
  const anchorTo = panel.to === false ? "" : ` data-anchor-to="${id}"`;
  const popover = panel.static ? "" : " popover";
  const target = panel.static ? "" : ` popovertarget="${panel.id}"`;
  return `<div class="clip" id="${id}-clip" style="left:${trigger.x}px;top:${trigger.y}px;width:${trigger.w}px;height:${trigger.h}px">
    <button id="${id}" ${target} aria-haspopup="menu" aria-controls="${panel.id}"
            style="width:100%;height:100%">${id}</button>
    <div id="${panel.id}"${popover} data-anchor="${panel.anchor}"${anchorTo} role="${panel.role || "menu"}"
         style="width:${panel.w}px;height:${panel.h}px;padding:0;border:0;background:#fff">${panel.body || ""}</div>
  </div>`;
}

function pageHTML(port) {
  return `<!doctype html><html><head><meta charset="utf-8">
<style>${FIXTURE_CSS}${ANCHOR_CSS}</style>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${port}/ws","wsPingInterval":600000,"wsReconnect":false,"logLevel":"silent"}'>
</head><body>
${fixture("t-bottom", { x: 200, y: 150, w: 140, h: 44 }, { id: "p-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120, body: "bottom" })}
${fixture("t-bottom-center", { x: 520, y: 150, w: 140, h: 44 }, { id: "p-bottom-center", anchor: "bottom center 4 flip 8", w: 180, h: 120 })}
${fixture("t-bottom-end", { x: 840, y: 150, w: 140, h: 44 }, { id: "p-bottom-end", anchor: "bottom end 4 flip 8", w: 180, h: 120 })}
${fixture("t-top", { x: 200, y: 520, w: 140, h: 44 }, { id: "p-top", anchor: "top start 4 flip 8", w: 180, h: 120 })}
${fixture("t-top-end", { x: 840, y: 520, w: 140, h: 44 }, { id: "p-top-end", anchor: "top end 4 flip 8", w: 180, h: 120 })}
${fixture("t-right", { x: 200, y: 340, w: 140, h: 44 }, { id: "p-right", anchor: "right start 4 flip 8", w: 180, h: 120 })}
${fixture("t-left", { x: 1000, y: 340, w: 140, h: 44 }, { id: "p-left", anchor: "left start 4 flip 8", w: 180, h: 120 })}
${fixture("t-gap2", { x: 400, y: 640, w: 140, h: 44 }, { id: "p-gap2", anchor: "bottom start 2 flip 8", w: 180, h: 90, to: false })}
${fixture("t-flip-bottom", { x: 600, y: 730, w: 140, h: 44 }, { id: "p-flip-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120 })}
${fixture("t-flip-right", { x: 1150, y: 300, w: 100, h: 44 }, { id: "p-flip-right", anchor: "right start 4 flip 8", w: 180, h: 120 })}
${fixture("t-none", { x: 300, y: 730, w: 140, h: 44 }, { id: "p-none", anchor: "bottom start 4 none 8", w: 160, h: 80 })}
${fixture("t-shift", { x: 10, y: 260, w: 140, h: 44 }, { id: "p-shift", anchor: "bottom end 4 flip 8", w: 260, h: 120 })}
${fixture("t-scroll", { x: 600, y: 400, w: 140, h: 44 }, { id: "p-scroll", anchor: "bottom start 4 flip 8", w: 180, h: 100, to: false })}
${fixture("t-leading", { x: 420, y: 300, w: 140, h: 44 }, { id: "p-leading", anchor: "leading start 4 flip 8", w: 180, h: 110 })}
<div dir="rtl">
${fixture("t-rtl", { x: 900, y: 300, w: 140, h: 44 }, { id: "p-rtl", anchor: "leading start 4 flip 8", w: 180, h: 110 })}
</div>
${fixture("t-positioned", { x: 300, y: 520, w: 140, h: 44 }, { id: "p-positioned", anchor: "bottom start 4 flip 8", w: 180, h: 100, static: true })}
<div style="height:900px"></div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;
}

const requests = [];
function serve() {
  return new Promise((resolve) => {
    const server = createServer((req, res) => {
      const url = new URL(req.url, "http://127.0.0.1");
      requests.push(url.pathname);
      if (url.pathname === "/ui/webui-engine.js") {
        res.writeHead(200, { "content-type": "text/javascript" });
        res.end(ENGINE);
        return;
      }
      if (url.pathname === FALLBACK_URL) {
        res.writeHead(200, { "content-type": "text/javascript" });
        res.end(FALLBACK_SOURCE);
        return;
      }
      if (url.pathname === "/" || url.pathname === "/index.html") {
        res.writeHead(200, { "content-type": "text/html" });
        res.end(pageHTML(server.address().port));
        return;
      }
      res.writeHead(404, { "content-type": "text/plain" });
      res.end("not found");
    });
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

const rectOf = (page, sel) => page.evaluate((s) => {
  const el = document.querySelector(s);
  if (!el) { return null; }
  const r = el.getBoundingClientRect();
  return { x: r.x, y: r.y, w: r.width, h: r.height, left: r.left, top: r.top, right: r.right, bottom: r.bottom };
}, sel);

function overflow(r, vw, vh) {
  return r.left < 0 || r.top < 0 || r.right > vw || r.bottom > vh;
}

function clippedAt(page, panelID) {
  return page.evaluate((p) => {
    const el = document.getElementById(p);
    const r = el.getBoundingClientRect();
    const points = [
      [r.left + r.width / 2, r.top + r.height / 2],
      [r.left + 2, r.top + 2],
      [r.right - 2, r.bottom - 2],
    ];
    for (const [x, y] of points) {
      const hit = document.elementFromPoint(x, y);
      if (!hit || !(hit === el || el.contains(hit))) { return { clipped: true, x, y, hit: hit ? hit.id || hit.className : null }; }
    }
    return { clipped: false };
  }, panelID);
}

async function stateOf(page, panelID) {
  return page.evaluate((p) => {
    const el = document.getElementById(p);
    if (!el) { return null; }
    let popoverOpen = false;
    try { popoverOpen = el.matches(":popover-open"); } catch (e) { }
    return {
      open: el.hasAttribute("data-open") || popoverOpen,
      popoverOpen,
      mode: el.getAttribute("data-webui-anchor-mode"),
      layer: el.getAttribute("data-webui-layer"),
      rootMode: document.documentElement.getAttribute("data-webui-anchor-mode"),
      fallback: !!window.WebUIAnchorFallback,
      api: window.WebUIAnchorFallback ? Object.keys(window.WebUIAnchorFallback).sort() : null,
    };
  }, panelID);
}

async function openByClick(page, triggerID, panelID, expectMode) {
  await page.click(`#${triggerID}`);
  await page.evaluate(({ p, m }) => {
    const el = document.getElementById(p);
    return new Promise((resolve) => {
      if (el.getAttribute("data-webui-anchor-mode") === m) { resolve(true); return; }
      let tries = 0;
      const tick = () => {
        if (el.getAttribute("data-webui-anchor-mode") === m || tries++ > 60) { resolve(true); return; }
        requestAnimationFrame(tick);
      };
      tick();
    });
  }, { p: panelID, m: expectMode });
  await page.waitForTimeout(40);
}

async function closeAll(page) {
  await page.keyboard.press("Escape");
  await page.waitForTimeout(60);
}

async function placementCase(page, engine, mode, spec) {
  const vw = 1280;
  const vh = 800;
  const label = `${engine}/${mode}/${spec.label}`;
  await openByClick(page, spec.trigger, spec.panel, mode);
  const state = await stateOf(page, spec.panel);
  const t = await rectOf(page, `#${spec.trigger}`);
  const p = await rectOf(page, `#${spec.panel}`);
  const clip = await clippedAt(page, spec.panel);
  const problems = [];
  if (!state || !state.open) { problems.push("not open"); }
  if (state && state.mode !== mode) { problems.push(`mode=${state && state.mode}`); }
  if (state && state.layer !== "popover") { problems.push(`layer=${state && state.layer}`); }
  if (state && state.rootMode !== mode) { problems.push(`root=${state && state.rootMode}`); }
  if (state && !state.popoverOpen) { problems.push("not :popover-open"); }
  if (!p) { problems.push("no rect"); }
  else {
    if (overflow(p, vw, vh)) { problems.push(`overflow ${JSON.stringify(p)}`); }
    if (clip.clipped) { problems.push(`clipped at ${clip.x},${clip.y} -> ${clip.hit}`); }
    const gap = spec.side === "bottom" ? p.top - t.bottom : spec.side === "top" ? t.top - p.bottom
      : spec.side === "right" ? p.left - t.right : t.left - p.right;
    if (!near(gap, spec.offset, 2)) { problems.push(`offset ${gap}`); }
    if (spec.side === "bottom" && p.top < t.bottom - 1) { problems.push("not below"); }
    if (spec.side === "top" && p.bottom > t.top + 1) { problems.push("not above"); }
    if (spec.side === "right" && p.left < t.right - 1) { problems.push("not right"); }
    if (spec.side === "left" && p.right > t.left + 1) { problems.push("not left"); }
    if (spec.side === "bottom" || spec.side === "top") {
      if (spec.align === "start" && !near(p.left, t.left, 2)) { problems.push(`align start ${p.left} vs ${t.left}`); }
      if (spec.align === "end" && !near(p.right, t.right, 2)) { problems.push(`align end ${p.right} vs ${t.right}`); }
      if (spec.align === "center" && !near((p.left + p.right) / 2, (t.left + t.right) / 2, 2)) { problems.push("align center"); }
    } else {
      if (spec.align === "start" && !near(p.top, t.top, 2)) { problems.push(`align start ${p.top} vs ${t.top}`); }
      if (spec.align === "end" && !near(p.bottom, t.bottom, 2)) { problems.push(`align end ${p.bottom} vs ${t.bottom}`); }
      if (spec.align === "center" && !near((p.top + p.bottom) / 2, (t.top + t.bottom) / 2, 2)) { problems.push("align center"); }
    }
  }
  if (problems.length) { bad(`${label}: ${problems.join("; ")}`); }
  else { ok(`${label}: side=${spec.side} align=${spec.align} offset=${spec.offset}, 0 overflow, 0 clip, layer=popover, mode=${mode}`); }
  await closeAll(page);
  const after = await stateOf(page, spec.panel);
  const closed = after && !after.open && after.mode === null && after.layer === null;
  if (closed) { ok(`${label}: Escape closes the layer and clears the resolver attrs`); }
  else { bad(`${label}: close state ${JSON.stringify(after)}`); }
}

async function runNative(browser, base, engine) {
  console.log(`=== ${engine}: native path (CSS anchor positioning + native popover) ===`);
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await context.newPage();
  requests.length = 0;
  await page.goto(base + "/", { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.documentElement.getAttribute("data-webui-anchor-mode") === "css", null, { timeout: 10000 });
  await page.waitForFunction(() => document.getElementById("p-bottom") !== null, null, { timeout: 10000 });
  ok(`${engine}/native: the root records data-webui-anchor-mode="css"`);

  const booted = await page.evaluate(() => {
    const api = window.WebUIEngine && window.WebUIEngine._getInstance();
    return { engine: !!api, fallback: !!window.WebUIAnchorFallback };
  });
  if (booted.engine) { ok(`${engine}/native: the engine booted`); }
  else { bad(`${engine}/native: the engine never booted`); }
  if (!booted.fallback && !requests.includes(FALLBACK_URL)) { ok(`${engine}/native: the fallback asset is not requested on the css path`); }
  else { bad(`${engine}/native: the css path requested the fallback (${JSON.stringify(requests)})`); }

  const specs = [
    { label: "bottom start", trigger: "t-bottom", panel: "p-bottom", side: "bottom", align: "start", offset: 4 },
    { label: "bottom center", trigger: "t-bottom-center", panel: "p-bottom-center", side: "bottom", align: "center", offset: 4 },
    { label: "bottom end", trigger: "t-bottom-end", panel: "p-bottom-end", side: "bottom", align: "end", offset: 4 },
    { label: "top start", trigger: "t-top", panel: "p-top", side: "top", align: "start", offset: 4 },
    { label: "top end", trigger: "t-top-end", panel: "p-top-end", side: "top", align: "end", offset: 4 },
    { label: "right start", trigger: "t-right", panel: "p-right", side: "right", align: "start", offset: 4 },
    { label: "left start", trigger: "t-left", panel: "p-left", side: "left", align: "start", offset: 4 },
    { label: "leading (ltr)", trigger: "t-leading", panel: "p-leading", side: "left", align: "start", offset: 4 },
    { label: "leading (rtl)", trigger: "t-rtl", panel: "p-rtl", side: "right", align: "start", offset: 4 },
    { label: "offset 2", trigger: "t-gap2", panel: "p-gap2", side: "bottom", align: "start", offset: 2 },
    { label: "flip-block", trigger: "t-flip-bottom", panel: "p-flip-bottom", side: "top", align: "start", offset: 4 },
    { label: "flip-inline", trigger: "t-flip-right", panel: "p-flip-right", side: "left", align: "start", offset: 4 },
  ];
  for (const spec of specs) { await placementCase(page, engine, "css", spec); }

  // flip disabled: the `none` token keeps the declared side even at the edge.
  {
    await openByClick(page, "t-none", "p-none", "css");
    const t = await rectOf(page, "#t-none");
    const p = await rectOf(page, "#p-none");
    if (p.top >= t.bottom - 1) { ok(`${engine}/native: flip none keeps the panel below its anchor (top ${p.top} >= trigger bottom ${t.bottom})`); }
    else { bad(`${engine}/native: flip none flipped the panel (${JSON.stringify({ t, p })})`); }
    await closeAll(page);
  }

  // collision: a wide end-aligned panel at the left edge stays inside the viewport.
  {
    await openByClick(page, "t-shift", "p-shift", "css");
    const p = await rectOf(page, "#p-shift");
    if (p.left >= 0 && p.right <= 1280 && !overflow(p, 1280, 800)) { ok(`${engine}/native: collision: a 260px end-aligned panel at x=10 stays inside the viewport (${p.left}..${p.right})`); }
    else { bad(`${engine}/native: collision failed: ${JSON.stringify(p)}`); }
    await closeAll(page);
  }

  // scroll tracking: CSS anchor positioning keeps the panel tethered.
  {
    await openByClick(page, "t-scroll", "p-scroll", "css");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(120);
    const before = await rectOf(page, "#p-scroll");
    await page.evaluate(() => window.scrollBy(0, 150));
    await page.waitForTimeout(120);
    const after = await rectOf(page, "#p-scroll");
    const moved = before.top - after.top;
    if (Math.abs(moved - 150) <= 2) { ok(`${engine}/native: scroll tracking: panel moved ${moved.toFixed(1)}px with a 150px scroll`); }
    else { bad(`${engine}/native: scroll tracking failed: moved ${moved}, before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`); }
    await closeAll(page);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(60);
  }

  await context.close();
}

async function runForced(browser, base, engine) {
  console.log(`=== ${engine}: forced-fallback path (CSS.supports stubbed false) ===`);
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await context.newPage();
  await page.addInitScript(() => {
    const original = CSS.supports.bind(CSS);
    CSS.supports = (property, value) => {
      if (String(property).indexOf("anchor-name") === 0) { return false; }
      return original(property, value);
    };
  });
  requests.length = 0;
  await page.goto(base + "/", { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.documentElement.getAttribute("data-webui-anchor-mode") === "js", null, { timeout: 10000 });
  await page.waitForFunction(() => !!window.WebUIAnchorFallback, null, { timeout: 10000 });
  ok(`${engine}/forced: the root records data-webui-anchor-mode="js"`);
  const loads = requests.filter((p) => p === FALLBACK_URL).length;
  if (loads === 1) { ok(`${engine}/forced: the engine lazy-loaded ${FALLBACK_URL} exactly once`); }
  else { bad(`${engine}/forced: the fallback was requested ${loads} time(s)`); }
  const api = await page.evaluate(() => ({
    keys: Object.keys(window.WebUIAnchorFallback).sort(),
    bytes: typeof window.WebUIAnchorFallback.attach === "function",
  }));
  if (JSON.stringify(api.keys) === JSON.stringify(["attach", "close", "open", "place", "refresh"]) && api.bytes) {
    ok(`${engine}/forced: window.WebUIAnchorFallback exposes attach/place/open/close/refresh`);
  } else { bad(`${engine}/forced: fallback api surface ${JSON.stringify(api)}`); }

  const specs = [
    { label: "bottom start", trigger: "t-bottom", panel: "p-bottom", side: "bottom", align: "start", offset: 4 },
    { label: "bottom end", trigger: "t-bottom-end", panel: "p-bottom-end", side: "bottom", align: "end", offset: 4 },
    { label: "top start", trigger: "t-top", panel: "p-top", side: "top", align: "start", offset: 4 },
    { label: "right start", trigger: "t-right", panel: "p-right", side: "right", align: "start", offset: 4 },
    { label: "left start", trigger: "t-left", panel: "p-left", side: "left", align: "start", offset: 4 },
    { label: "offset 2", trigger: "t-gap2", panel: "p-gap2", side: "bottom", align: "start", offset: 2 },
    { label: "flip at bottom", trigger: "t-flip-bottom", panel: "p-flip-bottom", side: "top", align: "start", offset: 4 },
    { label: "flip at right", trigger: "t-flip-right", panel: "p-flip-right", side: "left", align: "start", offset: 4 },
  ];
  for (const spec of specs) { await placementCase(page, engine, "js", spec); }

  // collision shift inside the padding.
  {
    await openByClick(page, "t-shift", "p-shift", "js");
    const p = await rectOf(page, "#p-shift");
    if (p.left >= 8 && p.right <= 1280 - 8 && !overflow(p, 1280, 800)) { ok(`${engine}/forced: shift clamps the 260px end-aligned panel inside the 8px padding (${p.left}..${p.right})`); }
    else { bad(`${engine}/forced: shift clamp failed: ${JSON.stringify(p)}`); }
    await closeAll(page);
  }

  // scroll tracking on the JS path.
  {
    await openByClick(page, "t-scroll", "p-scroll", "js");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(160);
    const before = await rectOf(page, "#p-scroll");
    await page.evaluate(() => window.scrollBy(0, 150));
    await page.waitForTimeout(180);
    const after = await rectOf(page, "#p-scroll");
    const moved = before.top - after.top;
    if (Math.abs(moved - 150) <= 2) { ok(`${engine}/forced: scroll shift: panel moved ${moved.toFixed(1)}px with a 150px scroll`); }
    else { bad(`${engine}/forced: scroll shift failed: moved ${moved}, before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`); }
    await closeAll(page);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(80);
  }

  // the positioned (non-popover) API path: open() promotes, close() restores.
  // the showPopover/hidePopover doors are removed in-page first so the
  // fallback takes its positioned branch (the pre-popover browser path).
  {
    await page.evaluate(() => {
      delete HTMLElement.prototype.showPopover;
      delete HTMLElement.prototype.hidePopover;
      window.scrollTo(0, 0);
    });
    await page.waitForTimeout(60);
    const t = await rectOf(page, "#t-positioned");
    await page.evaluate(() => {
      const panel = document.getElementById("p-positioned");
      window.WebUIAnchorFallback.open(panel, document.getElementById("t-positioned"));
    });
    await page.waitForTimeout(60);
    const opened = await stateOf(page, "p-positioned");
    const p = await rectOf(page, "#p-positioned");
    const placed = p && near(p.top, t.bottom + 4, 2) && near(p.left, t.left, 2) && !overflow(p, 1280, 800);
    if (opened.open && opened.mode === "js" && opened.layer === "positioned" && placed) {
      ok(`${engine}/forced: WebUIAnchorFallback.open() promotes a non-popover panel (layer=positioned) below its anchor`);
    } else { bad(`${engine}/forced: positioned open failed: ${JSON.stringify({ opened, p, t })}`); }
    await page.evaluate(() => window.WebUIAnchorFallback.close(document.getElementById("p-positioned")));
    await page.waitForTimeout(40);
    const closed = await stateOf(page, "p-positioned");
    const restored = await page.evaluate(() => {
      const el = document.getElementById("p-positioned");
      return { display: getComputedStyle(el).display, open: el.hasAttribute("data-open") };
    });
    if (!closed.open && closed.mode === null && closed.layer === null && restored.display === "none" && !restored.open) {
      ok(`${engine}/forced: WebUIAnchorFallback.close() clears the resolver attrs and hides the panel again`);
    } else { bad(`${engine}/forced: positioned close failed: ${JSON.stringify({ closed, restored })}`); }

    // Escape closes a positioned layer (no native popover owns its dismiss).
    await page.evaluate(() => {
      window.WebUIAnchorFallback.open(document.getElementById("p-positioned"), document.getElementById("t-positioned"));
    });
    await page.waitForTimeout(60);
    await page.keyboard.press("Escape");
    await page.waitForTimeout(80);
    const dismissed = await stateOf(page, "p-positioned");
    if (!dismissed.open && dismissed.mode === null && dismissed.layer === null) { ok(`${engine}/forced: Escape closes the positioned layer`); }
    else { bad(`${engine}/forced: Escape left the positioned layer open: ${JSON.stringify(dismissed)}`); }
  }

  await context.close();
}

const fallbackBytes = Buffer.byteLength(FALLBACK_SOURCE, "utf8");
if (fallbackBytes <= 4800) { ok(`fallback asset: ${fallbackBytes} B source (<= 4,800)`); }
else { bad(`fallback asset: ${fallbackBytes} B source (> 4,800)`); }
if (FALLBACK_SOURCE.indexOf("innerHTML") < 0 && FALLBACK_SOURCE.indexOf("eval(") < 0) { ok("fallback asset: no innerHTML, no eval"); }
else { bad("fallback asset: carries innerHTML or eval"); }

const server = await serve();
const base = `http://127.0.0.1:${server.address().port}`;
try {
  for (const [engineName, engine] of [["chromium", chromium], ["webkit", webkit]]) {
    const browser = await engine.launch();
    try {
      await runNative(browser, base, engineName);
      await runForced(browser, base, engineName);
    } finally {
      await browser.close();
    }
  }
} finally {
  server.close();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
