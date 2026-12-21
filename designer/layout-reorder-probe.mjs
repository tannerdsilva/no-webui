#!/usr/bin/env node
// designer/layout-reorder-probe.mjs — the S-B09 layout + reorder contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server) with the
// shipped sheet (designer/assets/design-system.css) injected as a <style>,
// plus the two layout base rules the asset tool prepends at build time
// (LayoutStyles: `.vstack{display:flex;flex-direction:column}` and
// `.hstack{display:flex;flex-direction:row}`). A fake WebSocket installed
// before the engine script records every sent frame.
//
// Matrix (per engine):
//   (a) .kanban is a CSS grid: three columns share one row at 1280 and stack
//       into one track at 375 (computed display/grid-template-columns and
//       bounding boxes).
//   (b) .split-view--horizontal.split-view--workspace at 375 is a column
//       (panes stacked, both visible, no horizontal overflow / topbar clip).
//   (c) dragging a kanban card across columns with synthetic HTML5 DnD writes
//       the hidden cards input ({"<body-id>":["<card-id>",…]}) and the order
//       input (column ids), and a wired board sends one reorder frame with
//       order + cards.
//   (d) .hstack.flex-wrap wraps its children at 375 (bounding boxes).
//
// Usage: node designer/layout-reorder-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = join(ROOT, "designer", "assets", "webui-kernel.js");
const SHEET = join(ROOT, "designer", "assets", "design-system.css");
const engine = readFileSync(KERNEL, "utf8");
const sheet = readFileSync(SHEET, "utf8");

const LAYOUT_BASE = `.vstack{display:flex;flex-direction:column;}.hstack{display:flex;flex-direction:row;}`;

const FAKE_WS = `
window.__webuiSent = [];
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
  FakeWebSocket.prototype.send = function (data) {
    if (typeof data === 'string') {
      try { window.__webuiSent.push(JSON.parse(data)); } catch (e) { }
    }
  };
  FakeWebSocket.prototype.close = function () { this.readyState = 3; };
  window.WebSocket = FakeWebSocket;
})();
`;

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'><style>${LAYOUT_BASE}</style><style>${sheet}</style>`;

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`    PASS ${name}`);
  } else {
    fail++;
    console.log(`    FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

async function openPage(browser, body, viewport) {
  const context = await browser.newContext({ viewport: viewport || { width: 1280, height: 800 } });
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  await page.setContent(`<!doctype html><html><head>${HEAD}</head><body>${body}</body></html>`);
  await page.addScriptTag({ content: FAKE_WS });
  await page.addScriptTag({ content: engine });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 10000 }
  );
  await page.waitForTimeout(60);
  return { page, context, pageErrors };
}

const eventFrames = (page) =>
  page.evaluate(() => (window.__webuiSent || []).filter((m) => m && m.type === "event"));

const KANBAN_BODY = `
<div class="kanban" id="board" data-reorder="ord" data-component-id="board-comp" data-event="reorder">
  <div class="kanban__column" id="todo">
    <div class="kanban__header">Todo<span class="kanban__count">2</span></div>
    <div class="kanban__body" id="body-todo" data-drag-source="dg-probe" data-drop-target="dg-probe" data-drop-input="cards-input">
      <div class="kanban__card" id="c1" draggable="true">One</div>
      <div class="kanban__card" id="c2" draggable="true">Two</div>
    </div>
  </div>
  <div class="kanban__column" id="doing">
    <div class="kanban__header">Doing<span class="kanban__count">0</span></div>
    <div class="kanban__body" id="body-doing" data-drag-source="dg-probe" data-drop-target="dg-probe" data-drop-input="cards-input"></div>
  </div>
  <div class="kanban__column" id="done">
    <div class="kanban__header">Done<span class="kanban__count">1</span></div>
    <div class="kanban__body" id="body-done" data-drag-source="dg-probe" data-drop-target="dg-probe" data-drop-input="cards-input">
      <div class="kanban__card" id="c3" draggable="true">Three</div>
    </div>
  </div>
</div>
<input id="ord" type="hidden" name="order" value="">
<input id="cards-input" type="hidden" name="cards" value="">
`;

const SPLIT_BODY = `
<div class="split-view split-view--horizontal split-view--workspace" id="split" style="--split-ratio:40">
  <div class="split-view__pane split-view__pane--leading">
    <div id="topbar" style="min-height:40px;background:#eef2ff">topbar</div>
    <div style="min-height:120px">leading pane</div>
  </div>
  <div class="split-view__sash"></div>
  <div class="split-view__pane split-view__pane--trailing">
    <div style="min-height:120px">trailing pane</div>
  </div>
</div>
`;

const WRAP_BODY = `
<div class="hstack align-center flex-wrap" id="wrap" style="gap:8px">
  <span class="chip" style="flex:none;width:100px;height:24px;background:#ccc"></span>
  <span class="chip" style="flex:none;width:100px;height:24px;background:#ccc"></span>
  <span class="chip" style="flex:none;width:100px;height:24px;background:#ccc"></span>
  <span class="chip" style="flex:none;width:100px;height:24px;background:#ccc"></span>
</div>
`;

const kanbanLayout = (page) =>
  page.evaluate(() => {
    const root = document.getElementById("board");
    const style = window.getComputedStyle(root);
    const columns = Array.from(root.querySelectorAll(".kanban__column")).map((c) => {
      const r = c.getBoundingClientRect();
      return { top: r.top, left: r.left, width: r.width, height: r.height };
    });
    return { display: style.display, tracks: style.gridTemplateColumns, columns };
  });

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    // (a) kanban: one row at 1280.
    const wide = await openPage(browser, KANBAN_BODY, { width: 1280, height: 800 });
    const wideLayout = await kanbanLayout(wide.page);
    const wideTops = wideLayout.columns.map((c) => Math.round(c.top));
    const wideLefts = wideLayout.columns.map((c) => Math.round(c.left));
    check(
      "kanban: display is grid at 1280",
      wideLayout.display === "grid",
      JSON.stringify(wideLayout.display)
    );
    check(
      "kanban: three columns share one row at 1280",
      wideLayout.columns.length === 3 &&
        wideTops.every((t) => Math.abs(t - wideTops[0]) <= 1) &&
        wideLefts[0] < wideLefts[1] && wideLefts[1] < wideLefts[2],
      JSON.stringify(wideLayout)
    );
    check(
      "kanban: grid-template-columns resolves to three tracks at 1280",
      wideLayout.tracks.split(" ").filter((t) => t && t !== "0px").length === 3,
      JSON.stringify(wideLayout.tracks)
    );
    check("kanban wide: no page errors", wide.pageErrors.length === 0, wide.pageErrors.join("; "));
    await wide.context.close();

    // (a) kanban: stacked at 375.
    const narrow = await openPage(browser, KANBAN_BODY, { width: 375, height: 800 });
    const narrowLayout = await kanbanLayout(narrow.page);
    const narrowTops = narrowLayout.columns.map((c) => Math.round(c.top));
    const narrowLefts = narrowLayout.columns.map((c) => Math.round(c.left));
    check(
      "kanban: columns stack into one track at 375",
      narrowLayout.columns.length === 3 &&
        narrowLefts.every((l) => Math.abs(l - narrowLefts[0]) <= 1) &&
        narrowTops[0] < narrowTops[1] && narrowTops[1] < narrowTops[2],
      JSON.stringify(narrowLayout)
    );
    check(
      "kanban: grid-template-columns resolves to one track at 375",
      narrowLayout.tracks.split(" ").filter((t) => t && t !== "0px").length === 1,
      JSON.stringify(narrowLayout.tracks)
    );
    check("kanban narrow: no page errors", narrow.pageErrors.length === 0, narrow.pageErrors.join("; "));
    await narrow.context.close();

    // (b) split-view horizontal workspace: column at 375, panes stacked, no clip.
    const split = await openPage(browser, SPLIT_BODY, { width: 375, height: 800 });
    const splitState = await split.page.evaluate(() => {
      const root = document.getElementById("split");
      const leading = root.querySelector(".split-view__pane--leading").getBoundingClientRect();
      const trailing = root.querySelector(".split-view__pane--trailing").getBoundingClientRect();
      const topbar = document.getElementById("topbar").getBoundingClientRect();
      return {
        flexDirection: window.getComputedStyle(root).flexDirection,
        leading: { top: leading.top, bottom: leading.bottom, height: leading.height },
        trailing: { top: trailing.top, bottom: trailing.bottom, height: trailing.height },
        topbarRight: topbar.right,
        scrollWidth: document.documentElement.scrollWidth,
        innerWidth: window.innerWidth,
      };
    });
    check(
      "split: .split-view--horizontal is a column at 375",
      splitState.flexDirection === "column",
      JSON.stringify(splitState)
    );
    check(
      "split: both panes are visible and stacked at 375",
      splitState.leading.height > 0 &&
        splitState.trailing.height > 0 &&
        splitState.leading.bottom <= splitState.trailing.top + 1,
      JSON.stringify(splitState)
    );
    check(
      "split: the topbar is not clipped at 375",
      splitState.scrollWidth <= splitState.innerWidth &&
        splitState.topbarRight <= splitState.innerWidth + 1,
      JSON.stringify(splitState)
    );
    check("split: no page errors", split.pageErrors.length === 0, split.pageErrors.join("; "));
    await split.context.close();

    // (c) drag a kanban card across columns.
    const drag = await openPage(browser, KANBAN_BODY, { width: 1280, height: 800 });
    const dragResult = await drag.page.evaluate(() => {
      const card = document.getElementById("c1");
      const target = document.getElementById("body-done");
      const dataTransfer = new DataTransfer();
      card.dispatchEvent(new DragEvent("dragstart", { bubbles: true, cancelable: true, dataTransfer }));
      const rect = target.getBoundingClientRect();
      const x = rect.left + rect.width / 2;
      const y = rect.bottom - 2;
      target.dispatchEvent(new DragEvent("dragover", { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      target.dispatchEvent(new DragEvent("drop", { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      card.dispatchEvent(new DragEvent("dragend", { bubbles: true, cancelable: true, dataTransfer }));
      return {
        orderValue: document.getElementById("ord").value,
        cardsValue: document.getElementById("cards-input").value,
        movedIntoDone: document.getElementById("body-done").contains(card),
      };
    });
    let parsedCards = null;
    try { parsedCards = JSON.parse(dragResult.cardsValue); } catch (e) { parsedCards = null; }
    check(
      "kanban drag: the card moves into the target column",
      dragResult.movedIntoDone === true,
      JSON.stringify(dragResult)
    );
    check(
      "kanban drag: the hidden order input holds the column ids",
      dragResult.orderValue === "todo,doing,done",
      JSON.stringify(dragResult.orderValue)
    );
    check(
      "kanban drag: the hidden cards input holds the arrangement map",
      parsedCards !== null &&
        Array.isArray(parsedCards["body-todo"]) &&
        parsedCards["body-todo"].includes("c2") &&
        !parsedCards["body-todo"].includes("c1") &&
        Array.isArray(parsedCards["body-done"]) &&
        parsedCards["body-done"].includes("c3") &&
        parsedCards["body-done"].includes("c1"),
      dragResult.cardsValue
    );
    const frames = await eventFrames(drag.page);
    const reorderFrames = frames.filter((f) => f.component === "board-comp" && f.event === "reorder");
    const frame = reorderFrames[0];
    const frameOrder = frame && frame.data ? JSON.stringify(frame.data.order) : "";
    const expectedOrder = JSON.stringify(["todo", "doing", "done"]);
    const canonical = (value) => {
      if (Array.isArray(value)) return value.map(canonical);
      if (value && typeof value === "object") {
        const out = {};
        for (const key of Object.keys(value).sort()) out[key] = canonical(value[key]);
        return out;
      }
      return value;
    };
    const sameCards =
      frame && frame.data && parsedCards &&
      JSON.stringify(canonical(frame.data.cards)) === JSON.stringify(canonical(parsedCards));
    check(
      "kanban drag: a wired board sends one reorder frame with order + cards",
      reorderFrames.length === 1 && frameOrder === expectedOrder && sameCards,
      JSON.stringify(frames)
    );
    check("kanban drag: no page errors", drag.pageErrors.length === 0, drag.pageErrors.join("; "));
    await drag.context.close();

    // (d) hstack.flex-wrap wraps at 375.
    const wrap = await openPage(browser, WRAP_BODY, { width: 375, height: 600 });
    const wrapState = await wrap.page.evaluate(() => {
      const root = document.getElementById("wrap");
      const kids = Array.from(root.querySelectorAll(".chip")).map((k) => {
        const r = k.getBoundingClientRect();
        return { top: Math.round(r.top), left: Math.round(r.left), right: Math.round(r.right) };
      });
      return {
        flexWrap: window.getComputedStyle(root).flexWrap,
        kids,
        scrollWidth: document.documentElement.scrollWidth,
        innerWidth: window.innerWidth,
      };
    });
    const distinctTops = new Set(wrapState.kids.map((k) => k.top)).size;
    check(
      "hstack.flex-wrap: computed flex-wrap is wrap at 375",
      wrapState.flexWrap === "wrap",
      JSON.stringify(wrapState)
    );
    check(
      "hstack.flex-wrap: children wrap onto multiple lines within the viewport at 375",
      wrapState.kids.length === 4 &&
        distinctTops > 1 &&
        wrapState.kids.every((k) => k.right <= wrapState.innerWidth + 1) &&
        wrapState.scrollWidth <= wrapState.innerWidth,
      JSON.stringify(wrapState)
    );
    check("hstack wrap: no page errors", wrap.pageErrors.length === 0, wrap.pageErrors.join("; "));
    await wrap.context.close();
  } finally {
    await browser.close();
  }
}

try {
  await runSuite(chromium, "chromium");
  await runSuite(webkit, "webkit");
} catch (error) {
  fail++;
  console.error("PROBE ERROR", error && error.stack ? error.stack : error);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
