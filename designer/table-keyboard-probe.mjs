#!/usr/bin/env node
// designer/table-keyboard-probe.mjs — the S-B13 WebUITable keyboard contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server), with the
// shipped sheet (designer/assets/design-system.css) injected as a <style>. A
// fake WebSocket installed before the engine script records every sent frame.
//
// The fixture is the markup `WebUITable` renders for a wired, sortable,
// selectable table (component id "tbl", sortable columns 0 and 1, column 1
// active ascending, selectable rows a and b, one plain non-sortable th). Its
// sort header spans and checkbox spans carry role + tabindex="0" +
// `data-key-activate`; the frozen kernel hook activates `[data-key-activate]`
// on Enter/Space through the click path.
//
// Matrix (per engine):
//   (a) Enter and Space on the sort header span `tbl-sort-0` each send exactly
//       one `event` frame with component=tbl, event=click, targetId=tbl-sort-0;
//   (b) Enter on the active sort header span `tbl-sort-1` sends one with
//       targetId=tbl-sort-1;
//   (c) Enter and Space on the select-all checkbox span `tbl-select-all` each
//       send one with targetId=tbl-select-all;
//   (d) Enter and Space on the row checkbox span `tbl-select-a` each send one
//       with targetId=tbl-select-a;
//   (e) a keydown on the plain `<th>` (no data-key-activate) sends nothing.
//
// Usage: node designer/table-keyboard-probe.mjs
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

// a deterministic websocket seam: the engine's ws client talks to a fake that
// records every sent frame.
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

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'><style>${sheet}</style>`;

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

async function openPage(browser, body) {
  const context = await browser.newContext({ viewport: { width: 1000, height: 700 } });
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
  return { page, context, pageErrors };
}

const eventFrames = (page) =>
  page.evaluate(() => (window.__webuiSent || []).filter((m) => m && m.type === "event"));

const clearSent = (page) => page.evaluate(() => { window.__webuiSent.length = 0; });

const clickFrameMatches = (frames, component, targetId) =>
  frames.length === 1 &&
  frames[0].component === component &&
  frames[0].event === "click" &&
  frames[0].data &&
  frames[0].data.targetId === targetId;

const ARROW = `<svg class="sort__arrow" viewBox="0 0 10 10" width="10" height="10" fill="none" aria-hidden="true"><path d="M2 6.5L5 3.5l3 3" stroke="currentColor" stroke-width="1.5" stroke-linecap="butt" stroke-linejoin="miter"/></svg>`;

// the exact bytes `WebUITable` emits for a wired sortable + selectable table
// (component id "tbl"), with the routing pair spelled readably.
const TABLE_BODY = `
<table id="tbl" class="table table--striped table--hoverable" data-component-id="tbl" data-event="click">
  <thead>
    <tr>
      <th class="table__select-col align-center" scope="col"><span class="table__select" id="tbl-select-all" role="checkbox" aria-checked="false" aria-label="Select all rows" tabindex="0" data-key-activate></span></th>
      <th class="sort-cell"><span class="sort" id="tbl-sort-0" role="button" tabindex="0" data-key-activate>Name${ARROW}</span></th>
      <th class="sort-cell" aria-sort="ascending"><span class="sort sort--active" id="tbl-sort-1" role="button" tabindex="0" data-key-activate>Age${ARROW}</span></th>
      <th id="plain-th">Status</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td class="table__select-col align-center"><span class="table__select" id="tbl-select-a" role="checkbox" aria-checked="false" aria-label="Select row a" tabindex="0" data-key-activate></span></td>
      <td>Alice</td>
      <td>1</td>
      <td>Active</td>
    </tr>
    <tr>
      <td class="table__select-col align-center"><span class="table__select" id="tbl-select-b" role="checkbox" aria-checked="false" aria-label="Select row b" tabindex="0" data-key-activate></span></td>
      <td>Bob</td>
      <td>2</td>
      <td>Idle</td>
    </tr>
  </tbody>
</table>
`;

async function pressOn(page, selector, key) {
  await clearSent(page);
  await page.focus(selector);
  await page.keyboard.press(key);
  await page.waitForTimeout(80);
  return eventFrames(page);
}

async function tableChecks(browser) {
  const run = await openPage(browser, TABLE_BODY);
  const page = run.page;

  // sanity: the fixture's controls are focusable and carry the hook
  const fixture = await page.evaluate(() => {
    const ids = ["tbl-sort-0", "tbl-sort-1", "tbl-select-all", "tbl-select-a"];
    return ids.map((id) => {
      const el = document.getElementById(id);
      return {
        id,
        present: !!el,
        keyActivate: !!(el && el.hasAttribute("data-key-activate")),
        role: el && el.getAttribute("role"),
        tabindex: el && el.getAttribute("tabindex"),
      };
    });
  });
  check(
    "fixture: sort header and checkbox spans are role'd, tabindex=0 and data-key-activate",
    fixture.every(
      (f) => f.present && f.keyActivate && f.tabindex === "0" && (f.role === "button" || f.role === "checkbox")
    ),
    JSON.stringify(fixture)
  );

  // (a) sort header span: Enter and Space.
  let frames = await pressOn(page, "#tbl-sort-0", "Enter");
  check(
    "sort header: Enter on #tbl-sort-0 sends one click event with targetId=tbl-sort-0",
    clickFrameMatches(frames, "tbl", "tbl-sort-0"),
    JSON.stringify(frames)
  );
  frames = await pressOn(page, "#tbl-sort-0", "Space");
  check(
    "sort header: Space on #tbl-sort-0 sends one click event with targetId=tbl-sort-0",
    clickFrameMatches(frames, "tbl", "tbl-sort-0"),
    JSON.stringify(frames)
  );

  // (b) the active sort header span.
  frames = await pressOn(page, "#tbl-sort-1", "Enter");
  check(
    "active sort header: Enter on #tbl-sort-1 sends one click event with targetId=tbl-sort-1",
    clickFrameMatches(frames, "tbl", "tbl-sort-1"),
    JSON.stringify(frames)
  );

  // (c) select-all checkbox span.
  frames = await pressOn(page, "#tbl-select-all", "Enter");
  check(
    "select-all: Enter on #tbl-select-all sends one click event with targetId=tbl-select-all",
    clickFrameMatches(frames, "tbl", "tbl-select-all"),
    JSON.stringify(frames)
  );
  frames = await pressOn(page, "#tbl-select-all", "Space");
  check(
    "select-all: Space on #tbl-select-all sends one click event with targetId=tbl-select-all",
    clickFrameMatches(frames, "tbl", "tbl-select-all"),
    JSON.stringify(frames)
  );

  // (d) row checkbox span.
  frames = await pressOn(page, "#tbl-select-a", "Enter");
  check(
    "row checkbox: Enter on #tbl-select-a sends one click event with targetId=tbl-select-a",
    clickFrameMatches(frames, "tbl", "tbl-select-a"),
    JSON.stringify(frames)
  );
  frames = await pressOn(page, "#tbl-select-a", "Space");
  check(
    "row checkbox: Space on #tbl-select-a sends one click event with targetId=tbl-select-a",
    clickFrameMatches(frames, "tbl", "tbl-select-a"),
    JSON.stringify(frames)
  );

  // (e) a plain <th> has no hook: a keydown on it sends nothing.
  await clearSent(page);
  await page.evaluate(() => {
    const el = document.getElementById("plain-th");
    el.focus();
    el.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true }));
    el.dispatchEvent(new KeyboardEvent("keydown", { key: " ", bubbles: true, cancelable: true }));
  });
  await page.waitForTimeout(80);
  const plainFrames = await eventFrames(page);
  check(
    "plain th: Enter/Space on a <th> without data-key-activate sends nothing",
    plainFrames.length === 0,
    JSON.stringify(plainFrames)
  );

  check("table: no page errors", run.pageErrors.length === 0, run.pageErrors.join("; "));
  await run.context.close();
}

const engines = [
  ["chromium", chromium],
  ["webkit", webkit],
];

let engineFailures = 0;
for (const [name, browserType] of engines) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const before = { pass, fail };
  let browser;
  try {
    browser = await browserType.launch();
    await tableChecks(browser);
  } catch (error) {
    fail++;
    engineFailures++;
    console.error("PROBE ERROR", error && error.stack ? error.stack : error);
  } finally {
    if (browser) await browser.close();
  }
  console.log(`--- ${name}: ${pass - before.pass} passed, ${fail - before.fail} failed ---`);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 && engineFailures === 0 ? 0 : 1);
