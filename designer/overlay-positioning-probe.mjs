#!/usr/bin/env node
// designer/overlay-positioning-probe.mjs — the D3 anchor-overlay gate.
//
// serves a fixture page from the working tree (the real modular engine core
// concatenated as /ui/webui-engine.js and the client shard assembled from
// designer/assets/engine/features/anchor.js), drives it in headless Chromium,
// and asserts:
//
//   - every declared placement opens on the declared side/alignment, inside
//     the viewport, and outside its overflow:hidden ancestor's clip;
//   - the top-layer path is the native popover path when the browser supports
//     it (and the positioned fallback is explicit, never silent);
//   - CSS anchor positioning is the strategy when supported, and the JS
//     flip/shift/scroll fallback resolves the same declarations when it is not;
//   - submenus open on hover and survive a diagonal safe-triangle traversal;
//   - typeahead, arrow keys, Home/End, ArrowRight/ArrowLeft and Escape work;
//   - the WebSocket observes ZERO frames across open/close/hover/navigation.
//
// the fixture markup mirrors what the swift components emit (data-anchor,
// data-overlay-trigger, data-overlay-open-class, data-submenu-for). the swift
// side's bytes are pinned by Tests/WebUITests/AnchorOverlayTests.swift; this
// gate owns the resolver.

import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const CORE_DIR = join(ROOT, "designer/assets/engine/core");
const FEATURE_DIR = join(ROOT, "designer/assets/engine/features");
// the served engine is the lexicographic join of the modular core partials.
const ENGINE = readdirSync(CORE_DIR)
  .filter((f) => f.endsWith(".js"))
  .sort()
  .map((f) => readFileSync(join(CORE_DIR, f), "utf8"))
  .join("\n");

// one client shard for the features this fixture page declares: each feature
// module body (after its single `// attrs:` line) in the WebUITool envelope,
// then the installer the engine invokes at boot. the content address is the
// first 8 hex of sha256 over the shard bytes, as ClientAssets mints it.
function assembleShard(keys) {
  const fragments = keys.map((key) => {
    const source = readFileSync(join(FEATURE_DIR, `${key}.js`), "utf8");
    const body = source.slice(source.indexOf("\n") + 1);
    return `window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\nwindow.WebUIEngineExtModules["${key}"]=function(host){\n${body}\n};\n`;
  });
  const installs = keys
    .map((key) => `if(window.WebUIEngineExtModules["${key}"]){stops.push(window.WebUIEngineExtModules["${key}"](host));}`)
    .join("\n");
  const installer = `window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n${installs}\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]==="function"){stops[i]();}}};}};`;
  return { js: fragments.concat(installer).join("\n") };
}
const SHARD = assembleShard(["anchor"]);
const SHARD_TAG = createHash("sha256").update(SHARD.js).digest("hex").slice(0, 8);
const SHARD_URL = `/__assets/client.${SHARD_TAG}.js`;


let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const near = (a, b, tol = 1.5) => Math.abs(a - b) <= tol;

// one clipper per fixture: overflow:hidden, sized to the trigger, so a panel
// that is NOT promoted would be clipped and elementFromPoint would prove it.
function fixture(id, trigger, panel, extra = "") {
  return `<div class="clip" id="${id}-clip" style="left:${trigger.x}px;top:${trigger.y}px;width:${trigger.w}px;height:${trigger.h}px">
    <button id="${id}" data-overlay-trigger="${panel.id}" data-component-id="${id}" data-event="click"
            aria-haspopup="menu" aria-expanded="false" aria-controls="${panel.id}"
            style="width:100%;height:100%">${id}</button>
    <div id="${panel.id}" data-anchor="${panel.anchor}" role="${panel.role || "menu"}"
         ${panel.attrs || ""} style="width:${panel.w}px;height:${panel.h}px;padding:0;border:0;background:#fff">${panel.body}</div>
  </div>${extra}`;
}

function pageHTML(port) {
  const items = (ids, wired) => ids.map((id) =>
    `<button role="menuitem" id="${id}"${wired ? ` data-component-id="${id}" data-event="click"` : ""}>${id.replace(/^.*?-/, "").replace(/^\w/, (c) => c.toUpperCase())}</button>`
  ).join("");

  return `<!doctype html><html><head><meta charset="utf-8">
<script src="${SHARD_URL}" data-webui-client></script>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${port}/ws","wsPingInterval":600000,"wsReconnect":false,"logLevel":"silent"}'>
<style>
  html,body { margin:0; padding:0; font:13px/1.3 -apple-system, sans-serif; }
  body { min-height:1600px; }
  .clip { position:absolute; overflow:hidden; }
  [data-anchor] { position:absolute; }
  [role=menu] { display:flex; flex-direction:column; }
  button { font:inherit; }
</style></head><body>
${fixture("t-bottom", { x: 200, y: 150, w: 140, h: 44 },
  { id: "p-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120, body: items(["pb-one", "pb-two"], true) })}
${fixture("t-bottom-center", { x: 520, y: 150, w: 140, h: 44 },
  { id: "p-bottom-center", anchor: "bottom center 4 flip 8", w: 180, h: 120, body: items(["pc-one"], false) })}
${fixture("t-bottom-end", { x: 840, y: 150, w: 140, h: 44 },
  { id: "p-bottom-end", anchor: "bottom end 4 flip 8", w: 180, h: 120, body: items(["pe-one"], false) })}
${fixture("t-top", { x: 200, y: 520, w: 140, h: 44 },
  { id: "p-top", anchor: "top start 4 flip 8", w: 180, h: 120, body: items(["pt-one"], false) })}
${fixture("t-top-end", { x: 840, y: 520, w: 140, h: 44 },
  { id: "p-top-end", anchor: "top end 4 flip 8", w: 180, h: 120, body: items(["pte-one"], false) })}
${fixture("t-right", { x: 200, y: 340, w: 140, h: 44 },
  { id: "p-right", anchor: "right start 4 flip 8", w: 180, h: 120, body: items(["pr-one"], false) })}
${fixture("t-left", { x: 1000, y: 340, w: 140, h: 44 },
  { id: "p-left", anchor: "left start 4 flip 8", w: 180, h: 120, body: items(["pl-one"], false) })}
${fixture("t-flip-bottom", { x: 600, y: 730, w: 140, h: 44 },
  { id: "p-flip-bottom", anchor: "bottom start 4 flip 8", w: 180, h: 120, body: items(["pf-one"], false) })}
${fixture("t-flip-right", { x: 1150, y: 300, w: 100, h: 44 },
  { id: "p-flip-right", anchor: "right start 4 flip 8", w: 180, h: 120, body: items(["pfr-one"], false) })}
${fixture("t-shift", { x: 10, y: 260, w: 140, h: 44 },
  { id: "p-shift", anchor: "bottom end 4 flip 8", w: 260, h: 120, body: items(["ps-one"], false) })}
${fixture("t-scroll", { x: 600, y: 400, w: 140, h: 44 },
  { id: "p-scroll", anchor: "bottom start 4 flip 8", w: 180, h: 100, body: items(["psc-one"], false) })}
${fixture("t-cascade", { x: 300, y: 120, w: 140, h: 44 },
  { id: "m-cascade", anchor: "bottom start 4 flip 8", w: 220, h: 200, role: "menu",
    body: `<button role="menuitem" id="m-apple" data-component-id="m-apple" data-event="click">Apple</button>
           <button role="menuitem" id="m-banana" data-component-id="m-banana" data-event="click">Banana</button>
           <button role="menuitem" id="m-cherry" data-component-id="m-cherry" data-event="click">Cherry</button>
           <button role="menuitem" id="m-more" data-component-id="m-more" data-event="click"
                   aria-haspopup="menu" aria-expanded="false">More</button>
           <div id="m-cascade-sub" data-submenu-for="m-more" data-anchor="right start 0 flip 8" role="menu"
                style="width:160px;height:110px;padding:0;border:0;background:#fff">
             <button role="menuitem" id="m-deep" data-component-id="m-deep" data-event="click">Deep</button>
             <button role="menuitem" id="m-leaf" data-component-id="m-leaf" data-event="click">Leaf</button>
           </div>` })}
<div class="clip" id="tip-clip" style="left:760px;top:420px;width:120px;height:40px">
  <button id="t-tip" data-overlay-hover="p-tip" style="width:100%;height:100%">hover me</button>
  <div id="p-tip" data-anchor="top center 6 flip 8" role="tooltip" style="width:150px;height:44px;padding:0;border:0;background:#fff">tooltip body</div>
</div>
<div id="ctx-region" data-overlay-context="p-ctx" data-component-id="ctx-region" data-event="contextmenu"
     style="position:absolute;left:900px;top:560px;width:220px;height:120px;background:#eee">right-click here</div>
<div id="p-ctx" data-anchor="bottom start 2 flip 8" data-anchor-cursor="" role="menu"
     style="width:150px;height:90px;padding:0;border:0;background:#fff">
  <button role="menuitem" id="ctx-copy" data-component-id="ctx-copy" data-event="click">Copy</button>
</div>
<div class="clip" id="oc-clip" style="left:200px;top:620px;width:140px;height:44px">
  <div class="dropdown" style="position:relative;width:100%;height:100%">
    <button id="t-open-class" data-overlay-trigger="p-open-class" data-component-id="t-open-class" data-event="click"
            aria-haspopup="menu" aria-expanded="false" aria-controls="p-open-class" style="width:100%;height:100%">open class</button>
    <div id="p-open-class" data-anchor="bottom start 4 flip 8" data-overlay-open-class="dropdown--open" role="menu"
         style="width:160px;height:80px;padding:0;border:0;background:#fff">
      <button role="menuitem" id="oc-one" data-component-id="oc-one" data-event="click">One</button>
    </div>
  </div>
</div>
<div style="height:700px"></div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;
}

function serve() {
  return new Promise((resolve) => {
    const server = createServer((req, res) => {
      const url = new URL(req.url, "http://127.0.0.1");
      if (url.pathname === "/ui/webui-engine.js") {
        res.writeHead(200, { "content-type": "text/javascript" });
        res.end(ENGINE);
        return;
      }
      if (url.pathname === SHARD_URL) {
        res.writeHead(200, { "content-type": "text/javascript" });
        res.end(SHARD.js);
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

async function openFixture(page, id, panelID) {
  await page.click(`#${id}`);
  await page.waitForTimeout(80);
  return page.evaluate(({ p, t }) => {
    const el = document.getElementById(p);
    return {
      open: el.hasAttribute("data-open"),
      layer: el.getAttribute("data-webui-layer"),
      mode: el.getAttribute("data-webui-anchor-mode"),
      popoverOpen: el.matches(":popover-open"),
      expanded: document.getElementById(t)?.getAttribute("aria-expanded") ?? null,
    };
  }, { p: panelID, t: id });
}

async function closeAll(page) {
  await page.keyboard.press("Escape");
  await page.waitForTimeout(80);
}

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

async function placementCase(page, triggerID, panelID, side, align, vw, vh, label) {
  const state = await openFixture(page, triggerID, panelID);
  const t = await rectOf(page, `#${triggerID}`);
  const p = await rectOf(page, `#${panelID}`);
  const clip = await clippedAt(page, panelID);
  const problems = [];
  if (!state.open) { problems.push("not open"); }
  if (state.layer !== "popover") { problems.push(`layer=${state.layer}`); }
  if (state.mode !== "css") { problems.push(`mode=${state.mode}`); }
  if (!state.popoverOpen) { problems.push("not :popover-open"); }
  if (state.expanded !== "true") { problems.push(`aria-expanded=${state.expanded}`); }
  if (!p) { problems.push("no rect"); }
  else {
    if (overflow(p, vw, vh)) { problems.push(`overflow ${JSON.stringify(p)}`); }
    if (clip.clipped) { problems.push(`clipped at ${clip.x},${clip.y} -> ${clip.hit}`); }
    const gap = side === "bottom" ? p.top - t.bottom : side === "top" ? t.top - p.bottom
      : side === "right" ? p.left - t.right : t.left - p.right;
    if (!near(gap, 4, 2)) { problems.push(`offset ${gap}`); }
    if (side === "bottom" && p.top < t.bottom - 1) { problems.push("not below"); }
    if (side === "top" && p.bottom > t.top + 1) { problems.push("not above"); }
    if (side === "right" && p.left < t.right - 1) { problems.push("not right"); }
    if (side === "left" && p.right > t.left + 1) { problems.push("not left"); }
    if (side === "bottom" || side === "top") {
      if (align === "start" && !near(p.left, t.left, 2)) { problems.push(`align start ${p.left} vs ${t.left}`); }
      if (align === "end" && !near(p.right, t.right, 2)) { problems.push(`align end ${p.right} vs ${t.right}`); }
      if (align === "center" && !near((p.left + p.right) / 2, (t.left + t.right) / 2, 2)) { problems.push("align center"); }
    } else {
      if (align === "start" && !near(p.top, t.top, 2)) { problems.push(`align start ${p.top} vs ${t.top}`); }
      if (align === "end" && !near(p.bottom, t.bottom, 2)) { problems.push(`align end ${p.bottom} vs ${t.bottom}`); }
      if (align === "center" && !near((p.top + p.bottom) / 2, (t.top + t.bottom) / 2, 2)) { problems.push("align center"); }
    }
  }
  if (problems.length) { bad(`${label}: ${problems.join("; ")}`); }
  else { ok(`${label}: side=${side} align=${align} offset=4, 0 overflow, 0 clip, layer=popover, strategy=css`); }
  await closeAll(page);
  const after = await page.evaluate(({ t, p }) => ({
    expanded: document.getElementById(t)?.getAttribute("aria-expanded"),
    open: document.getElementById(p)?.hasAttribute("data-open"),
    layer: document.getElementById(p)?.getAttribute("data-webui-layer"),
  }), { t: triggerID, p: panelID });
  if (after.expanded === "false" && !after.open && after.layer === null) {
    ok(`${label}: Escape closes the layer and returns aria-expanded to false`);
  } else {
    bad(`${label}: close state ${JSON.stringify(after)}`);
  }
}

async function runSupported(browser, base) {
  console.log("=== supported path (CSS anchor + native popover) ===");
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await context.newPage();
  const frames = [];
  await page.routeWebSocket("**/ws", (ws) => { ws.onMessage((m) => frames.push(String(m))); });
  await page.goto(base + "/", { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.getElementById("p-bottom")?.style.display === "none", null, { timeout: 10000 });
  ok("engine + extension booted and bound the fixture (placed panels closed)");
  await page.waitForFunction(() => {
    const inst = window.WebUIEngine && window.WebUIEngine._getInstance();
    return !!(inst && inst.wsClient && inst.wsClient.isConnected && inst.wsClient.isConnected());
  }, null, { timeout: 10000 }).catch(() => {});
  const live = await page.evaluate(() => {
    const inst = window.WebUIEngine && window.WebUIEngine._getInstance();
    return !!(inst && inst.wsClient && inst.wsClient.isConnected && inst.wsClient.isConnected());
  });
  if (live) { ok("the WebSocket is live, so the 0-frame assertion is not vacuous"); }
  else { bad("the WebSocket never connected — the 0-frame assertion would be vacuous"); }

  const vw = 1280;
  const vh = 800;
  await placementCase(page, "t-bottom", "p-bottom", "bottom", "start", vw, vh, "bottom start");
  await placementCase(page, "t-bottom-center", "p-bottom-center", "bottom", "center", vw, vh, "bottom center");
  await placementCase(page, "t-bottom-end", "p-bottom-end", "bottom", "end", vw, vh, "bottom end");
  await placementCase(page, "t-top", "p-top", "top", "start", vw, vh, "top start");
  await placementCase(page, "t-top-end", "p-top-end", "top", "end", vw, vh, "top end");
  await placementCase(page, "t-right", "p-right", "right", "start", vw, vh, "right start");
  await placementCase(page, "t-left", "p-left", "left", "start", vw, vh, "left start");

  // the wrapper-class contract a dropdown's paint keys on.
  {
    await page.click("#t-open-class");
    await page.waitForTimeout(100);
    const opened = await page.evaluate(() => ({
      cls: document.getElementById("t-open-class").parentElement.classList.contains("dropdown--open"),
      open: document.getElementById("p-open-class").hasAttribute("data-open"),
      layer: document.getElementById("p-open-class").getAttribute("data-webui-layer"),
    }));
    if (opened.cls && opened.open && opened.layer === "popover") {
      ok("dropdown open class: the wrapper gains dropdown--open while the placed panel is open");
    } else { bad(`dropdown open class: ${JSON.stringify(opened)}`); }
    await closeAll(page);
    const closed = await page.evaluate(() => ({
      cls: document.getElementById("t-open-class").parentElement.classList.contains("dropdown--open"),
      open: document.getElementById("p-open-class").hasAttribute("data-open"),
    }));
    if (!closed.cls && !closed.open) { ok("dropdown open class: the wrapper loses it on close"); }
    else { bad(`dropdown open class on close: ${JSON.stringify(closed)}`); }
  }

  // flip: a bottom placement at the viewport's bottom edge resolves to top.
  {
    const state = await openFixture(page, "t-flip-bottom", "p-flip-bottom");
    const t = await rectOf(page, "#t-flip-bottom");
    const p = await rectOf(page, "#p-flip-bottom");
    const clip = await clippedAt(page, "p-flip-bottom");
    const good = state.mode === "css" && state.layer === "popover" && p.bottom <= t.top + 1 && !overflow(p, vw, vh) && !clip.clipped;
    if (good) { ok(`flip-block: bottom at y=${t.bottom} resolved above the trigger (panel bottom ${p.bottom} <= trigger top ${t.top}), 0 overflow, 0 clip`); }
    else { bad(`flip-block failed: ${JSON.stringify({ state, t, p, clip })}`); }
    await closeAll(page);
  }

  // flip-inline: a right placement at the viewport's right edge resolves left.
  {
    const state = await openFixture(page, "t-flip-right", "p-flip-right");
    const t = await rectOf(page, "#t-flip-right");
    const p = await rectOf(page, "#p-flip-right");
    const good = state.mode === "css" && p.right <= t.left + 1 && !overflow(p, vw, vh);
    if (good) { ok(`flip-inline: right at x=${t.right} resolved left of the trigger (panel right ${p.right} <= trigger left ${t.left}), 0 overflow`); }
    else { bad(`flip-inline failed: ${JSON.stringify({ state, t, p })}`); }
    await closeAll(page);
  }

  // shift/flip-inline for an over-wide end-aligned panel at the left edge.
  {
    const state = await openFixture(page, "t-shift", "p-shift");
    const p = await rectOf(page, "#p-shift");
    const good = state.mode === "css" && p.left >= 8 && p.right <= vw - 8 && !overflow(p, vw, vh);
    if (good) { ok(`collision shift: a 260px end-aligned panel at x=10 stays inside padding (left ${p.left}, right ${p.right})`); }
    else { bad(`collision shift failed: ${JSON.stringify({ state, p })}`); }
    await closeAll(page);
  }

  // scroll tracking: the panel follows its anchor while the page scrolls.
  {
    await openFixture(page, "t-scroll", "p-scroll");
    const before = await rectOf(page, "#p-scroll");
    await page.evaluate(() => window.scrollBy(0, 150));
    await page.waitForTimeout(120);
    const after = await rectOf(page, "#p-scroll");
    const moved = before.top - after.top;
    const good = Math.abs(moved - 150) <= 2;
    if (good) { ok(`scroll tracking: panel moved ${moved.toFixed(1)}px with a 150px scroll (CSS anchor keeps it tethered)`); }
    else { bad(`scroll tracking failed: moved ${moved}, before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`); }
    await closeAll(page);
  }

  // safe triangle: hover the submenu item, travel diagonally into the panel,
  // the submenu survives; leave the corridor and it closes.
  {
    await page.click("#t-cascade");
    await page.waitForTimeout(120);
    const item = await rectOf(page, "#m-more");
    await page.mouse.move(item.left + item.w - 6, item.top + item.h / 2);
    await page.waitForTimeout(260);
    const opened = await page.evaluate(() => document.getElementById("m-cascade-sub").hasAttribute("data-open"));
    if (opened) { ok("cascade: hovering a submenu item opens its nested panel"); }
    else { bad("cascade: hover did not open the submenu"); }

    const sub = await rectOf(page, "#m-cascade-sub");
    const startX = item.left + item.w - 6;
    const startY = item.top + item.h / 2;
    const endX = sub.left + 12;
    const endY = sub.top + sub.h / 2;
    for (let i = 1; i <= 10; i++) {
      await page.mouse.move(startX + (endX - startX) * i / 10, startY + (endY - startY) * i / 10);
      await page.waitForTimeout(20);
    }
    await page.waitForTimeout(320);
    const survived = await page.evaluate(() => document.getElementById("m-cascade-sub").hasAttribute("data-open"));
    if (survived) { ok("cascade: diagonal travel through the safe triangle keeps the submenu open"); }
    else { bad("cascade: the safe triangle dismissed the submenu on diagonal travel"); }

    await page.mouse.move(20, 700);
    await page.waitForTimeout(420);
    const closed = await page.evaluate(() => !document.getElementById("m-cascade-sub").hasAttribute("data-open"));
    if (closed) { ok("cascade: leaving the corridor closes the submenu"); }
    else { bad("cascade: the submenu stayed open after the pointer left the corridor"); }

    await closeAll(page);
  }

  // keyboard: typeahead, arrows, Home/End, ArrowRight/ArrowLeft, Escape.
  {
    await page.click("#t-cascade");
    await page.waitForTimeout(120);
    const focused = await page.evaluate(() => document.activeElement?.id === "m-cascade");
    if (focused) { ok("keyboard: opening a menu focuses the menu root"); }
    else { bad(`keyboard: focus was ${await page.evaluate(() => document.activeElement?.id || document.activeElement?.tagName)}`); }

    await page.keyboard.press("b");
    await page.waitForTimeout(40);
    const typed = await page.evaluate(() => ({
      active: document.getElementById("m-cascade").getAttribute("aria-activedescendant"),
      marked: document.querySelectorAll("#m-cascade [data-active]").length,
    }));
    if (typed.active === "m-banana" && typed.marked === 1) { ok("typeahead: \"b\" selects Banana and sets aria-activedescendant"); }
    else { bad(`typeahead: ${JSON.stringify(typed)}`); }

    await page.keyboard.press("ArrowDown");
    const down = await page.evaluate(() => document.getElementById("m-cascade").getAttribute("aria-activedescendant"));
    if (down === "m-cherry") { ok("ArrowDown moves the active item to Cherry"); }
    else { bad(`ArrowDown left ${down}`); }

    await page.keyboard.press("ArrowUp");
    const up = await page.evaluate(() => document.getElementById("m-cascade").getAttribute("aria-activedescendant"));
    if (up === "m-banana") { ok("ArrowUp moves the active item back to Banana"); }
    else { bad(`ArrowUp left ${up}`); }

    await page.keyboard.press("Home");
    const home = await page.evaluate(() => document.getElementById("m-cascade").getAttribute("aria-activedescendant"));
    if (home === "m-apple") { ok("Home jumps to the first item"); }
    else { bad(`Home left ${home}`); }

    await page.keyboard.press("End");
    const end = await page.evaluate(() => document.getElementById("m-cascade").getAttribute("aria-activedescendant"));
    if (end === "m-more") { ok("End jumps to the last item (the submenu item)"); }
    else { bad(`End left ${end}`); }

    await page.keyboard.press("ArrowRight");
    await page.waitForTimeout(120);
    const subFocused = await page.evaluate(() => ({
      open: document.getElementById("m-cascade-sub").hasAttribute("data-open"),
      active: document.getElementById("m-cascade-sub").getAttribute("aria-activedescendant"),
      focus: document.activeElement?.id,
      expanded: document.getElementById("m-more").getAttribute("aria-expanded"),
    }));
    if (subFocused.open && subFocused.active === "m-deep" && subFocused.focus === "m-cascade-sub" && subFocused.expanded === "true") {
      ok("ArrowRight opens the submenu, focuses it, activates Deep and sets aria-expanded");
    } else { bad(`ArrowRight: ${JSON.stringify(subFocused)}`); }

    await page.keyboard.press("ArrowLeft");
    await page.waitForTimeout(120);
    const back = await page.evaluate(() => ({
      open: document.getElementById("m-cascade-sub").hasAttribute("data-open"),
      active: document.getElementById("m-cascade").getAttribute("aria-activedescendant"),
      expanded: document.getElementById("m-more").getAttribute("aria-expanded"),
    }));
    if (!back.open && back.active === "m-more" && back.expanded === "false") { ok("ArrowLeft closes the submenu and returns the active item to its parent"); }
    else { bad(`ArrowLeft: ${JSON.stringify(back)}`); }

    await page.keyboard.press("Escape");
    await page.waitForTimeout(120);
    const escaped = await page.evaluate(() => ({
      open: document.getElementById("m-cascade").hasAttribute("data-open"),
      focus: document.activeElement?.id,
      expanded: document.getElementById("t-cascade").getAttribute("aria-expanded"),
    }));
    if (!escaped.open && escaped.focus === "t-cascade" && escaped.expanded === "false") {
      ok("Escape closes the menu and returns focus to the trigger");
    } else { bad(`Escape: ${JSON.stringify(escaped)}`); }
  }

  // hover group: show on hover, survive travel into the panel, hide on leave.
  {
    const tip = await rectOf(page, "#t-tip");
    await page.mouse.move(tip.left + tip.w / 2, tip.top + tip.h / 2);
    await page.waitForTimeout(220);
    const shown = await page.evaluate(() => document.getElementById("p-tip").hasAttribute("data-open"));
    if (shown) { ok("hover group: hovering the trigger opens the tooltip panel"); }
    else { bad("hover group: hover did not open the panel"); }
    const panel = await rectOf(page, "#p-tip");
    await page.mouse.move(panel.left + panel.w / 2, panel.top + panel.h / 2);
    await page.waitForTimeout(240);
    const held = await page.evaluate(() => document.getElementById("p-tip").hasAttribute("data-open"));
    if (held) { ok("hover group: travel from the trigger into the panel keeps it open"); }
    else { bad("hover group: the panel closed while the pointer was over it"); }
    await page.mouse.move(20, 700);
    await page.waitForTimeout(320);
    const hidden = await page.evaluate(() => !document.getElementById("p-tip").hasAttribute("data-open"));
    if (hidden) { ok("hover group: leaving both halves hides the panel"); }
    else { bad("hover group: the panel stayed open after the pointer left"); }
  }

  // cursor context menu: right-click opens at the pointer, top layer, cursor mode.
  {
    const region = await rectOf(page, "#ctx-region");
    const cx = region.left + 40;
    const cy = region.top + 30;
    await page.mouse.click(cx, cy, { button: "right" });
    await page.waitForTimeout(120);
    const state = await page.evaluate(() => {
      const el = document.getElementById("p-ctx");
      return {
        open: el.hasAttribute("data-open"),
        mode: el.getAttribute("data-webui-anchor-mode"),
        layer: el.getAttribute("data-webui-layer"),
        popoverOpen: el.matches(":popover-open"),
        rect: (() => { const r = el.getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom }; })(),
      };
    });
    const anchored = near(state.rect.left, cx + 2, 2) && near(state.rect.top, cy + 2, 2);
    const inside = state.rect.left >= 0 && state.rect.top >= 0 && state.rect.right <= vw && state.rect.bottom <= vh;
    if (state.open && state.mode === "cursor" && state.layer === "popover" && state.popoverOpen && anchored && inside) {
      ok(`cursor context menu: opens at (${cx},${cy}) + 2px offset, top layer, 0 overflow`);
    } else { bad(`cursor context menu: ${JSON.stringify(state)} expected anchor at ${cx + 2},${cy + 2}`); }
    await closeAll(page);
  }

  if (frames.length === 0) {
    ok("WebSocket observed 0 frames across open/close/hover/navigation (a wired trigger and wired menu items prove the suppression)");
  } else {
    bad(`WebSocket observed ${frames.length} frame(s): ${JSON.stringify(frames.slice(0, 4))}`);
  }
  await context.close();
}

async function runFallback(browser, base, mode) {
  console.log(`=== fallback path (${mode}) ===`);
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await context.newPage();
  if (mode === "js") {
    await page.addInitScript(() => {
      const original = CSS.supports.bind(CSS);
      CSS.supports = (property, value) => {
        if (String(property).indexOf("anchor-name") === 0) { return false; }
        return original(property, value);
      };
    });
  } else {
    await page.addInitScript(() => {
      delete HTMLElement.prototype.showPopover;
      delete HTMLElement.prototype.hidePopover;
      delete Element.prototype.showPopover;
      delete Element.prototype.hidePopover;
    });
  }
  await page.goto(base + "/", { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => document.getElementById("p-bottom")?.style.display === "none", null, { timeout: 10000 });

  const t = await rectOf(page, "#t-bottom");
  await page.click("#t-bottom");
  await page.waitForTimeout(120);
  const state = await page.evaluate(() => {
    const el = document.getElementById("p-bottom");
    return {
      open: el.hasAttribute("data-open"),
      mode: el.getAttribute("data-webui-anchor-mode"),
      layer: el.getAttribute("data-webui-layer"),
      popoverOpen: el.matches(":popover-open"),
      rect: (() => { const r = el.getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom }; })(),
    };
  });
  const p = state.rect;
  const inside = p.left >= 0 && p.top >= 0 && p.right <= 1280 && p.bottom <= 800;
  const placed = near(p.top, t.bottom + 4, 2) && near(p.left, t.left, 2);
  if (mode === "js") {
    if (state.open && state.mode === "js" && state.layer === "popover" && state.popoverOpen && inside && placed) {
      ok("CSS anchor unsupported: the JS flip/shift resolver took over explicitly (mode=js, geometry identical)");
    } else { bad(`JS fallback: ${JSON.stringify({ state, t })}`); }
  } else {
    if (state.open && state.layer === "positioned" && !state.popoverOpen && inside && placed) {
      ok("popover unsupported: the positioned fallback is explicit (layer=positioned) and still resolves the placement");
    } else { bad(`positioned fallback: ${JSON.stringify({ state, t })}`); }
  }

  // scroll tracking on the JS path too.
  if (mode === "js") {
    await closeAll(page);
    await page.click("#t-scroll");
    await page.waitForTimeout(100);
    const before = await rectOf(page, "#p-scroll");
    await page.evaluate(() => window.scrollBy(0, 150));
    await page.waitForTimeout(150);
    const after = await rectOf(page, "#p-scroll");
    const moved = before.top - after.top;
    if (Math.abs(moved - 150) <= 2) { ok(`JS fallback scroll tracking: panel moved ${moved.toFixed(1)}px with a 150px scroll`); }
    else { bad(`JS fallback scroll tracking failed: moved ${moved}`); }
  }
  await context.close();
}

const server = await serve();
const base = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch();
try {
  await runSupported(browser, base);
  await runFallback(browser, base, "js");
  await runFallback(browser, base, "no-popover");
} finally {
  await browser.close();
  server.close();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
