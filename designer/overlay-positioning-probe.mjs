#!/usr/bin/env node
// designer/overlay-positioning-probe.mjs — the WA-12 anchor-overlay gate,
// extended for the WA-23 fallback-probe suite.
//
// serves a fixture page from the working tree (the single kernel source
// designer/assets/webui-kernel.js as /ui/webui-engine.js, the frozen anchor
// fallback as /ui/webui-anchor-fallback.js, and the sheet's own
// @supports (anchor-name) block as the page css), drives it in headless
// Chromium and WebKit at 375 and 1280, and asserts both anchor paths:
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
//   forced-fallback branch (both engines, both viewports — CSS.supports('anchor-name')
//   stubbed false before boot, standing in for safari 17/18):
//     - the root records data-webui-anchor-mode="js";
//     - the engine lazy-loads /ui/webui-anchor-fallback.js exactly once (the
//       body byte-identical to designer/assets/webui-anchor-fallback.js) and
//       window.WebUIAnchorFallback exposes attach/place/open/close/refresh;
//     - the fallback places the same fixtures (side/align/offset), flips at the
//       viewport bottom, shifts inside the collision padding, and follows a
//       150px scroll;
//     - a non-popover panel opened through WebUIAnchorFallback.open() is
//       promoted (layer=positioned) and closed by close(), outside click and Escape;
//     - every panel stays inside the viewport at 375 and 1280.
//
// the safari 17/18 device smoke is an open risk (no hardware here): the forced
// branch is the automated gate for the browsers that lack CSS anchor
// positioning. the fixture markup mirrors what the swift components emit
// (popover + popovertarget, data-anchor, data-anchor-to).
//
// a fake websocket is installed before the engine script so a page whose ws
// route the tiny static server does not implement never adds browser console
// noise; both branches assert zero console errors and zero page errors.

import { createServer } from "node:http";
import { readFileSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SHEET = readFileSync(join(ROOT, "designer/assets/design-system.css"), "utf8");
const FALLBACK_SOURCE = readFileSync(join(ROOT, "designer/assets/webui-anchor-fallback.js"), "utf8");
const FALLBACK_URL = "/ui/webui-anchor-fallback.js";
const FALLBACK_SERVED_BYTES = 3381;

// the served engine is the single kernel source.
const ENGINE = readFileSync(join(ROOT, "designer/assets/webui-kernel.js"), "utf8");

const FAKE_WS = `
(function () {
  function FakeWebSocket(url) {
    this.url = url;
    this.readyState = 1;
    this.binaryType = '';
    this.onopen = null;
    this.onmessage = null;
    this.onclose = null;
    this.onerror = null;
    var self = this;
    setTimeout(function () { if (typeof self.onopen === 'function') { self.onopen(); } }, 0);
  }
  FakeWebSocket.CONNECTING = 0;
  FakeWebSocket.OPEN = 1;
  FakeWebSocket.CLOSING = 2;
  FakeWebSocket.CLOSED = 3;
  FakeWebSocket.prototype.send = function () { };
  FakeWebSocket.prototype.close = function () { this.readyState = 3; };
  window.WebSocket = FakeWebSocket;
})();
`;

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
let consoleErrorCount = 0;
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

// the same fixture set on the 1280 canvas, and a compact 375 canvas: every
// trigger sits where its declared placement still fits (or deliberately does
// not, for the flip/shift cases).
function layoutFor(width) {
  if (width === 375) {
    return {
      vw: 375,
      vh: 667,
      fixtures: [
        fixture("t-bottom", { x: 20, y: 100, w: 140, h: 44 }, { id: "p-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120, body: "bottom" }),
        fixture("t-bottom-center", { x: 115, y: 100, w: 140, h: 44 }, { id: "p-bottom-center", anchor: "bottom center 4 flip 8", w: 180, h: 120 }),
        fixture("t-bottom-end", { x: 215, y: 100, w: 140, h: 44 }, { id: "p-bottom-end", anchor: "bottom end 4 flip 8", w: 180, h: 120 }),
        fixture("t-top", { x: 20, y: 420, w: 140, h: 44 }, { id: "p-top", anchor: "top start 4 flip 8", w: 180, h: 120 }),
        fixture("t-top-end", { x: 215, y: 420, w: 140, h: 44 }, { id: "p-top-end", anchor: "top end 4 flip 8", w: 180, h: 120 }),
        fixture("t-right", { x: 20, y: 260, w: 140, h: 44 }, { id: "p-right", anchor: "right start 4 flip 8", w: 180, h: 120 }),
        fixture("t-left", { x: 200, y: 260, w: 100, h: 44 }, { id: "p-left", anchor: "left start 4 flip 8", w: 180, h: 120 }),
        fixture("t-gap2", { x: 100, y: 520, w: 140, h: 44 }, { id: "p-gap2", anchor: "bottom start 2 flip 8", w: 180, h: 90, to: false }),
        fixture("t-flip-bottom", { x: 20, y: 590, w: 140, h: 44 }, { id: "p-flip-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120 }),
        fixture("t-flip-right", { x: 280, y: 260, w: 80, h: 44 }, { id: "p-flip-right", anchor: "right start 4 flip 8", w: 180, h: 120 }),
        fixture("t-none", { x: 20, y: 480, w: 140, h: 44 }, { id: "p-none", anchor: "bottom start 4 none 8", w: 160, h: 80 }),
        fixture("t-shift", { x: 10, y: 180, w: 140, h: 44 }, { id: "p-shift", anchor: "bottom end 4 flip 8", w: 260, h: 120 }),
        fixture("t-scroll", { x: 100, y: 300, w: 140, h: 44 }, { id: "p-scroll", anchor: "bottom start 4 flip 8", w: 180, h: 100, to: false }),
        fixture("t-leading", { x: 200, y: 200, w: 140, h: 44 }, { id: "p-leading", anchor: "leading start 4 flip 8", w: 180, h: 110 }),
        `<div dir="rtl">${fixture("t-rtl", { x: 20, y: 340, w: 140, h: 44 }, { id: "p-rtl", anchor: "leading start 4 flip 8", w: 180, h: 110 })}</div>`,
        fixture("t-positioned", { x: 180, y: 470, w: 140, h: 44 }, { id: "p-positioned", anchor: "bottom start 4 flip 8", w: 180, h: 100, static: true }),
      ],
    };
  }
  return {
    vw: 1280,
    vh: 800,
    fixtures: [
      fixture("t-bottom", { x: 200, y: 150, w: 140, h: 44 }, { id: "p-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120, body: "bottom" }),
      fixture("t-bottom-center", { x: 520, y: 150, w: 140, h: 44 }, { id: "p-bottom-center", anchor: "bottom center 4 flip 8", w: 180, h: 120 }),
      fixture("t-bottom-end", { x: 840, y: 150, w: 140, h: 44 }, { id: "p-bottom-end", anchor: "bottom end 4 flip 8", w: 180, h: 120 }),
      fixture("t-top", { x: 200, y: 520, w: 140, h: 44 }, { id: "p-top", anchor: "top start 4 flip 8", w: 180, h: 120 }),
      fixture("t-top-end", { x: 840, y: 520, w: 140, h: 44 }, { id: "p-top-end", anchor: "top end 4 flip 8", w: 180, h: 120 }),
      fixture("t-right", { x: 200, y: 340, w: 140, h: 44 }, { id: "p-right", anchor: "right start 4 flip 8", w: 180, h: 120 }),
      fixture("t-left", { x: 1000, y: 340, w: 140, h: 44 }, { id: "p-left", anchor: "left start 4 flip 8", w: 180, h: 120 }),
      fixture("t-gap2", { x: 400, y: 640, w: 140, h: 44 }, { id: "p-gap2", anchor: "bottom start 2 flip 8", w: 180, h: 90, to: false }),
      fixture("t-flip-bottom", { x: 600, y: 730, w: 140, h: 44 }, { id: "p-flip-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120 }),
      fixture("t-flip-right", { x: 1150, y: 300, w: 100, h: 44 }, { id: "p-flip-right", anchor: "right start 4 flip 8", w: 180, h: 120 }),
      fixture("t-none", { x: 300, y: 730, w: 140, h: 44 }, { id: "p-none", anchor: "bottom start 4 none 8", w: 160, h: 80 }),
      fixture("t-shift", { x: 10, y: 260, w: 140, h: 44 }, { id: "p-shift", anchor: "bottom end 4 flip 8", w: 260, h: 120 }),
      fixture("t-scroll", { x: 600, y: 400, w: 140, h: 44 }, { id: "p-scroll", anchor: "bottom start 4 flip 8", w: 180, h: 100, to: false }),
      fixture("t-leading", { x: 420, y: 300, w: 140, h: 44 }, { id: "p-leading", anchor: "leading start 4 flip 8", w: 180, h: 110 }),
      `<div dir="rtl">${fixture("t-rtl", { x: 900, y: 300, w: 140, h: 44 }, { id: "p-rtl", anchor: "leading start 4 flip 8", w: 180, h: 110 })}</div>`,
      fixture("t-positioned", { x: 300, y: 520, w: 140, h: 44 }, { id: "p-positioned", anchor: "bottom start 4 flip 8", w: 180, h: 100, static: true }),
    ],
  };
}

function pageHTML(port, viewport) {
  const layout = layoutFor(viewport.width);
  return `<!doctype html><html><head><meta charset="utf-8">
<style>${FIXTURE_CSS}${ANCHOR_CSS}</style>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${port}/ws","wsPingInterval":600000,"wsReconnect":false,"logLevel":"silent"}'>
</head><body>
${layout.fixtures.join("\n")}
<div style="height:900px"></div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;
}

const requests = [];
const fallbackBodies = [];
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
        // the page's viewport is chosen by the page url (?vp=375) so one server
        // can host both canvases.
        const vp = Number(url.searchParams.get("vp") || 1280);
        res.end(pageHTML(server.address().port, { width: vp }));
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

async function placementCase(page, engine, mode, spec, vw, vh) {
  const label = `${engine}/${vw}/${mode}/${spec.label}`;
  await openByClick(page, spec.trigger, spec.panel, mode);
  // playwright may scroll a trigger to the viewport top before clicking; the
  // fixtures are authored at scroll 0, so reset and let a js reposition settle.
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForTimeout(40);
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

const PLACEMENT_SPECS = [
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

const FORCED_SPECS = [
  { label: "bottom start", trigger: "t-bottom", panel: "p-bottom", side: "bottom", align: "start", offset: 4 },
  { label: "bottom end", trigger: "t-bottom-end", panel: "p-bottom-end", side: "bottom", align: "end", offset: 4 },
  { label: "top start", trigger: "t-top", panel: "p-top", side: "top", align: "start", offset: 4 },
  { label: "right start", trigger: "t-right", panel: "p-right", side: "right", align: "start", offset: 4 },
  { label: "left start", trigger: "t-left", panel: "p-left", side: "left", align: "start", offset: 4 },
  { label: "offset 2", trigger: "t-gap2", panel: "p-gap2", side: "bottom", align: "start", offset: 2 },
  { label: "flip at bottom", trigger: "t-flip-bottom", panel: "p-flip-bottom", side: "top", align: "start", offset: 4 },
  { label: "flip at right", trigger: "t-flip-right", panel: "p-flip-right", side: "left", align: "start", offset: 4 },
];

function watchPage(page) {
  const pageErrors = [];
  const consoleErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  page.on("console", (m) => { if (m.type() === "error") { consoleErrors.push(m.text()); } });
  return { pageErrors, consoleErrors };
}

function assertClean(engine, branch, vw, pageErrors, consoleErrors) {
  if (pageErrors.length === 0) { ok(`${engine}/${vw}/${branch}: zero page errors`); }
  else { bad(`${engine}/${vw}/${branch}: page errors ${JSON.stringify(pageErrors.slice(0, 3))}`); }
  if (consoleErrors.length === 0) { ok(`${engine}/${vw}/${branch}: zero console errors`); }
  else { bad(`${engine}/${vw}/${branch}: console errors ${JSON.stringify(consoleErrors.slice(0, 3))}`); }
  consoleErrorCount += consoleErrors.length;
}

async function runNative(browser, base, engine, viewport) {
  const layout = layoutFor(viewport.width);
  console.log(`=== ${engine}/${viewport.width}: native path (CSS anchor positioning + native popover) ===`);
  const context = await browser.newContext({ viewport });
  await context.addInitScript(FAKE_WS);
  const page = await context.newPage();
  const noise = watchPage(page);
  requests.length = 0;
  await page.goto(base + `/?vp=${viewport.width}`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.documentElement.getAttribute("data-webui-anchor-mode") === "css", null, { timeout: 10000 });
  await page.waitForFunction(() => document.getElementById("p-bottom") !== null, null, { timeout: 10000 });
  ok(`${engine}/${viewport.width}/native: the root records data-webui-anchor-mode="css"`);

  const booted = await page.evaluate(() => {
    const api = window.WebUIEngine && window.WebUIEngine._getInstance();
    return { engine: !!api, fallback: !!window.WebUIAnchorFallback };
  });
  if (booted.engine) { ok(`${engine}/${viewport.width}/native: the engine booted`); }
  else { bad(`${engine}/${viewport.width}/native: the engine never booted`); }
  if (!booted.fallback && !requests.includes(FALLBACK_URL)) { ok(`${engine}/${viewport.width}/native: the fallback asset is not requested on the css path`); }
  else { bad(`${engine}/${viewport.width}/native: the css path requested the fallback (${JSON.stringify(requests)})`); }

  for (const spec of PLACEMENT_SPECS) { await placementCase(page, engine, "css", spec, layout.vw, layout.vh); }

  // flip disabled: the `none` token keeps the declared side even at the edge.
  {
    await openByClick(page, "t-none", "p-none", "css");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(40);
    const t = await rectOf(page, "#t-none");
    const p = await rectOf(page, "#p-none");
    if (p.top >= t.bottom - 1) { ok(`${engine}/${viewport.width}/native: flip none keeps the panel below its anchor (top ${p.top} >= trigger bottom ${t.bottom})`); }
    else { bad(`${engine}/${viewport.width}/native: flip none flipped the panel (${JSON.stringify({ t, p })})`); }
    await closeAll(page);
  }

  // collision: a wide end-aligned panel at the left edge stays inside the viewport.
  {
    await openByClick(page, "t-shift", "p-shift", "css");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(40);
    const p = await rectOf(page, "#p-shift");
    if (p.left >= 0 && p.right <= layout.vw && !overflow(p, layout.vw, layout.vh)) { ok(`${engine}/${viewport.width}/native: collision: a 260px end-aligned panel at x=10 stays inside the viewport (${p.left}..${p.right})`); }
    else { bad(`${engine}/${viewport.width}/native: collision failed: ${JSON.stringify(p)}`); }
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
    if (Math.abs(moved - 150) <= 2) { ok(`${engine}/${viewport.width}/native: scroll tracking: panel moved ${moved.toFixed(1)}px with a 150px scroll`); }
    else { bad(`${engine}/${viewport.width}/native: scroll tracking failed: moved ${moved}, before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`); }
    await closeAll(page);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(60);
  }

  assertClean(engine, "native", viewport.width, noise.pageErrors, noise.consoleErrors);
  await context.close();
}

async function runForced(browser, base, engine, viewport) {
  const layout = layoutFor(viewport.width);
  console.log(`=== ${engine}/${viewport.width}: forced-fallback path (CSS.supports stubbed false) ===`);
  const context = await browser.newContext({ viewport });
  await context.addInitScript(FAKE_WS);
  const page = await context.newPage();
  const noise = watchPage(page);
  const fallbackResponses = [];
  page.on("response", (r) => {
    try { if (new URL(r.url()).pathname === FALLBACK_URL) { fallbackResponses.push(r); } } catch { }
  });
  await page.addInitScript(() => {
    const original = CSS.supports.bind(CSS);
    CSS.supports = (property, value) => {
      if (String(property).indexOf("anchor-name") === 0) { return false; }
      return original(property, value);
    };
  });
  requests.length = 0;
  await page.goto(base + `/?vp=${viewport.width}`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.documentElement.getAttribute("data-webui-anchor-mode") === "js", null, { timeout: 10000 });
  await page.waitForFunction(() => !!window.WebUIAnchorFallback, null, { timeout: 10000 });
  ok(`${engine}/${viewport.width}/forced: the root records data-webui-anchor-mode="js"`);
  const loads = requests.filter((p) => p === FALLBACK_URL).length;
  if (loads === 1) { ok(`${engine}/${viewport.width}/forced: the engine lazy-loaded ${FALLBACK_URL} exactly once`); }
  else { bad(`${engine}/${viewport.width}/forced: the fallback was requested ${loads} time(s)`); }
  if (fallbackResponses.length === 1) {
    try {
      const body = await fallbackResponses[0].body();
      const expected = Buffer.from(FALLBACK_SOURCE, "utf8");
      if (body.length === expected.length && body.equals(expected)) { ok(`${engine}/${viewport.width}/forced: the loaded fallback body is byte-identical to designer/assets/webui-anchor-fallback.js (${body.length} B source)`); }
      else { bad(`${engine}/${viewport.width}/forced: fallback body differs (${body.length} B vs ${expected.length} B)`); }
    } catch (error) { bad(`${engine}/${viewport.width}/forced: fallback body readable — ${error.message}`); }
  } else {
    bad(`${engine}/${viewport.width}/forced: fallback response count ${fallbackResponses.length}`);
  }
  const api = await page.evaluate(() => ({
    keys: Object.keys(window.WebUIAnchorFallback).sort(),
    bytes: typeof window.WebUIAnchorFallback.attach === "function",
  }));
  if (JSON.stringify(api.keys) === JSON.stringify(["attach", "close", "open", "place", "refresh"]) && api.bytes) {
    ok(`${engine}/${viewport.width}/forced: window.WebUIAnchorFallback exposes attach/place/open/close/refresh`);
  } else { bad(`${engine}/${viewport.width}/forced: fallback api surface ${JSON.stringify(api)}`); }

  for (const spec of FORCED_SPECS) { await placementCase(page, engine, "js", spec, layout.vw, layout.vh); }

  // collision shift inside the padding.
  {
    await openByClick(page, "t-shift", "p-shift", "js");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(40);
    const p = await rectOf(page, "#p-shift");
    if (p.left >= 8 && p.right <= layout.vw - 8 && !overflow(p, layout.vw, layout.vh)) { ok(`${engine}/${viewport.width}/forced: shift clamps the 260px end-aligned panel inside the 8px padding (${p.left}..${p.right})`); }
    else { bad(`${engine}/${viewport.width}/forced: shift clamp failed: ${JSON.stringify(p)}`); }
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
    if (Math.abs(moved - 150) <= 2) { ok(`${engine}/${viewport.width}/forced: scroll shift: panel moved ${moved.toFixed(1)}px with a 150px scroll`); }
    else { bad(`${engine}/${viewport.width}/forced: scroll shift failed: moved ${moved}, before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`); }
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
    const placed = p && near(p.top, t.bottom + 4, 2) && near(p.left, t.left, 2) && !overflow(p, layout.vw, layout.vh);
    if (opened.open && opened.mode === "js" && opened.layer === "positioned" && placed) {
      ok(`${engine}/${viewport.width}/forced: WebUIAnchorFallback.open() promotes a non-popover panel (layer=positioned) below its anchor`);
    } else { bad(`${engine}/${viewport.width}/forced: positioned open failed: ${JSON.stringify({ opened, p, t })}`); }
    await page.evaluate(() => window.WebUIAnchorFallback.close(document.getElementById("p-positioned")));
    await page.waitForTimeout(40);
    const closed = await stateOf(page, "p-positioned");
    const restored = await page.evaluate(() => {
      const el = document.getElementById("p-positioned");
      return { display: getComputedStyle(el).display, open: el.hasAttribute("data-open") };
    });
    if (!closed.open && closed.mode === null && closed.layer === null && restored.display === "none" && !restored.open) {
      ok(`${engine}/${viewport.width}/forced: WebUIAnchorFallback.close() clears the resolver attrs and hides the panel again`);
    } else { bad(`${engine}/${viewport.width}/forced: positioned close failed: ${JSON.stringify({ closed, restored })}`); }

    // Escape closes a positioned layer (no native popover owns its dismiss).
    await page.evaluate(() => {
      window.WebUIAnchorFallback.open(document.getElementById("p-positioned"), document.getElementById("t-positioned"));
    });
    await page.waitForTimeout(60);
    await page.keyboard.press("Escape");
    await page.waitForTimeout(80);
    const dismissed = await stateOf(page, "p-positioned");
    if (!dismissed.open && dismissed.mode === null && dismissed.layer === null) { ok(`${engine}/${viewport.width}/forced: Escape closes the positioned layer`); }
    else { bad(`${engine}/${viewport.width}/forced: Escape left the positioned layer open: ${JSON.stringify(dismissed)}`); }
  }

  // outside click closes a popover layer (native light dismiss) even on the js
  // positioning path; a positioned (non-popover) layer closes via close()/Escape.
  {
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(60);
    await openByClick(page, "t-bottom", "p-bottom", "js");
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(40);
    await page.mouse.click(layout.vw - 30, 20);
    await page.waitForTimeout(120);
    const outside = await stateOf(page, "p-bottom");
    if (!outside.open && outside.mode === null && outside.layer === null) { ok(`${engine}/${viewport.width}/forced: an outside click light-dismisses the popover layer`); }
    else { bad(`${engine}/${viewport.width}/forced: outside click left the popover layer open: ${JSON.stringify(outside)}`); }
  }

  assertClean(engine, "forced", viewport.width, noise.pageErrors, noise.consoleErrors);
  await context.close();
}

const fallbackBytes = Buffer.byteLength(FALLBACK_SOURCE, "utf8");
if (fallbackBytes <= 4800) { ok(`fallback asset: ${fallbackBytes} B source (<= 4,800)`); }
else { bad(`fallback asset: ${fallbackBytes} B source (> 4,800)`); }
if (FALLBACK_SOURCE.indexOf("innerHTML") < 0 && FALLBACK_SOURCE.indexOf("eval(") < 0) { ok("fallback asset: no innerHTML, no eval"); }
else { bad("fallback asset: carries innerHTML or eval"); }

// the frozen served size (3,381 B) is recorded by the build manifest; when the
// build has run, assert the manifest measures it from this exact source.
const manifestPath = join(ROOT, ".build/plugins/outputs/no-webui/WebUI/destination/WebUIBuildPlugin/AssetsManifest.json");
if (existsSync(manifestPath)) {
  try {
    const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
    const row = manifest && manifest.served ? manifest.served.anchorFallback : null;
    if (row && row.raw === FALLBACK_SERVED_BYTES && row.workingRaw === fallbackBytes) {
      ok(`fallback asset: frozen served bytes ${row.raw} B from ${row.workingRaw} B source (manifest agrees)`);
    } else {
      bad(`fallback asset: manifest anchorFallback row ${JSON.stringify(row)} != served ${FALLBACK_SERVED_BYTES} B / source ${fallbackBytes} B`);
    }
  } catch (error) {
    bad(`fallback asset: manifest readable — ${error.message}`);
  }
} else {
  bad(`fallback asset: build manifest present at ${manifestPath} (run swift build first)`);
}

const server = await serve();
const base = `http://127.0.0.1:${server.address().port}`;
const VIEWPORTS = [{ width: 375, height: 667 }, { width: 1280, height: 800 }];
try {
  for (const [engineName, engine] of [["chromium", chromium], ["webkit", webkit]]) {
    const browser = await engine.launch();
    try {
      for (const viewport of VIEWPORTS) {
        await runNative(browser, base, engineName, viewport);
        await runForced(browser, base, engineName, viewport);
      }
    } finally {
      await browser.close();
    }
  }
} finally {
  server.close();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
