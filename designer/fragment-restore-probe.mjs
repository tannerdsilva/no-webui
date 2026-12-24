#!/usr/bin/env node
// designer/fragment-restore-probe.mjs — clean morph input-state contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server): a patch with
// the region opted out of view transitions applies synchronously, so the exact
// decision-table path a websocket patch takes runs in a real browser.
//
// Matrix:
//   1. cross-form swap — server value survives a form identity change.
//   2. dirty + server unchanged — user value survives (replace and morph).
//   3. dirty + server changed — server wins (slot 11 tab-switch / export case).
//   4. focused — live value/selection/caret kept; pending server value adopted
//      on blur when untouched, user value kept when typed after the patch.
//   5. IME composition — composition is never interrupted.
//   6. file inputs — selection survives morph; replace never throws.
//   7. checkbox — focused/dirty/server-change states.
//   8. radio group — identity by form+name+value; group-level server wins when
//      no focused/dirty radio in the group.
//   9. select-multiple / single select.
//  10. contenteditable — text + caret + dirty/server-change.
//  11. data-no-restore — server wins for replace and morph.
//  12. details open + scroll preservation.
//  13. optimistic rollback.
//  14. slot 11 fixture — keyed rows with unnamed inputs, inline-edit row shift.
//  15. replaceElement id re-stamp + warn once.
//  16. theme hooks — resolved data-theme + data-theme-mode preference.
//
// Usage: node designer/fragment-restore-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = join(ROOT, "designer", "assets", "webui-kernel.js");
const engine = readFileSync(KERNEL, "utf8");

let themeBody = "<p>theme</p>";
const themeServer = createServer((req, res) => {
  if (req.url === "/kernel.js") {
    res.writeHead(200, { "content-type": "application/javascript; charset=utf-8" });
    res.end(engine);
    return;
  }
  res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
  res.end(`<!doctype html><html><head>${BASE_HEAD}<script src="/kernel.js"></script></head><body>${themeBody}</body></html>`);
});
await new Promise((resolve) => themeServer.listen(0, "127.0.0.1", resolve));
const THEME_URL = `http://127.0.0.1:${themeServer.address().port}/`;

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

const BASE_HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'>`;

// a deterministic socket so the boot connect against a dead wsUrl never adds
// browser console noise (chromium/webkit log a failed WebSocket as an error).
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

const VIEWPORTS = [{ width: 375, height: 667 }, { width: 1280, height: 800 }];
let ACTIVE_VIEWPORT = { width: 1280, height: 800 };
let consoleErrorCount = 0;

async function openPage(browser, body, opts = {}) {
  const context = await browser.newContext({
    colorScheme: opts.colorScheme || "light",
    viewport: opts.viewport || ACTIVE_VIEWPORT,
  });
  if (opts.initScript) {
    await context.addInitScript({ content: opts.initScript });
  }
  if (opts.storage) {
    await context.addInitScript((entries) => {
      for (const [k, v] of Object.entries(entries)) localStorage.setItem(k, v);
    }, opts.storage);
  }
  const page = await context.newPage();
  const pageErrors = [];
  const consoleErrors = [];
  const warnings = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  page.on("console", (msg) => {
    if (msg.type() === "warning") { warnings.push(msg.text()); }
    if (msg.type() === "error") { consoleErrors.push(msg.text()); }
  });
  const logLevel = opts.logLevel || "critical";
  await page.setContent(`<!doctype html><html><head>
${BASE_HEAD.replace('"logLevel":"critical"', `"logLevel":"${logLevel}"`)}
</head><body>${body}</body></html>`);
  if (opts.focus) {
    await page.evaluate((id) => {
      const el = document.getElementById(id);
      if (el && typeof el.focus === "function") { el.focus(); }
    }, opts.focus);
  }
  await page.addScriptTag({ content: FAKE_WS });
  await page.addScriptTag({ content: engine });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 10000 }
  );
  return { page, context, pageErrors, warnings, consoleErrors };
}

const patch = (page, fragments, optimistic) =>
  page.evaluate(
    ([list, opt]) => window.WebUIEngine._getInstance().patch(list, null, opt),
    [fragments, optimistic === true]
  );

const setValue = (page, selector, value) =>
  page.evaluate(
    ([sel, val]) => {
      const el = document.querySelector(sel);
      el.value = val;
    },
    [selector, value]
  );

const getValue = (page, selector) => page.inputValue(selector);

const region = (id, inner) =>
  `<div id="${id}" data-webui-transition="off">${inner}</div>`;

async function runSuite(browserType, name, viewport) {
  ACTIVE_VIEWPORT = viewport || ACTIVE_VIEWPORT;
  console.log(`\n=== ${name} (${browserType.name()}) ${ACTIVE_VIEWPORT.width}x${ACTIVE_VIEWPORT.height} ===`);
  const browser = await browserType.launch();
  try {
    const { page, pageErrors, consoleErrors, context } = await openPage(browser, region("region", ""));
    const close = async () => { await context.close(); };

    // 1. cross-form swap keeps the incoming form's server value.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="add-form"><input id="title" name="title" value=""></form>';
    });
    await patch(page, [{ id: "region", html: region("region", '<form id="edit-form"><input id="title" name="title" value="prefilled"></form>') }]);
    check("cross-form swap keeps the server value", (await getValue(page, "#edit-form input")) === "prefilled");

    // 2. dirty + server unchanged keeps the user value (replace and morph).
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="f"><input id="name" name="name" value="server"></form>';
      document.getElementById("name").value = "typed";
    });
    await patch(page, [{ id: "region", html: region("region", '<form id="f"><input id="name" name="name" value="server"></form>') }]);
    check("dirty + server unchanged keeps user value on replace", (await getValue(page, "#name")) === "typed");
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="f"><input id="name" name="name" value="server"></form>') }]);
    check("dirty + server unchanged keeps user value on morph", (await getValue(page, "#name")) === "typed");

    // 3. dirty + server changed: server wins.
    await page.evaluate(() => { document.getElementById("name").value = "typed-again"; });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="f"><input id="name" name="name" value="server-2"></form>') }]);
    check("dirty + server changed: server wins on morph", (await getValue(page, "#name")) === "server-2");
    await page.evaluate(() => { document.getElementById("name").value = "typed-again"; });
    await patch(page, [{ id: "region", html: region("region", '<form id="f"><input id="name" name="name" value="server-3"></form>') }]);
    check("dirty + server changed: server wins on replace", (await getValue(page, "#name")) === "server-3");

    // 4. focused keeps value/selection; blur adopts pending when untouched.
    await page.evaluate(() => {
      const el = document.getElementById("name");
      el.value = "typed-here";
      el.focus();
      el.setSelectionRange(2, 4);
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="f"><input id="name" name="name" value="server-4"></form>') }]);
    let focusedState = await page.evaluate(() => {
      const el = document.getElementById("name");
      return { value: el.value, start: el.selectionStart, end: el.selectionEnd, active: document.activeElement === el };
    });
    check(
      "focused keeps live value and selection while server changes",
      focusedState.value === "typed-here" && focusedState.start === 2 && focusedState.end === 4 && focusedState.active,
      JSON.stringify(focusedState)
    );
    await page.evaluate(() => document.getElementById("name").blur());
    check("focused blur without edits adopts pendingServerValue", (await getValue(page, "#name")) === "server-4");

    await page.evaluate(() => {
      const el = document.getElementById("name");
      el.value = "typed-5";
      el.focus();
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="f"><input id="name" name="name" value="server-5"></form>') }]);
    await page.evaluate(() => { document.getElementById("name").value = "typed-5-more"; document.getElementById("name").blur(); });
    check("focused blur after user typed keeps user value", (await getValue(page, "#name")) === "typed-5-more");

    // 5. IME composition is never interrupted.
    await page.evaluate(() => {
      const el = document.getElementById("name");
      el.value = "server-6";
      el.dispatchEvent(new Event("blur"));
      el.value = "ni";
      el.focus();
      el.dispatchEvent(new CompositionEvent("compositionstart", { bubbles: true }));
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="f"><input id="name" name="name" value="server-6b"></form>') }]);
    let composing = await page.evaluate(() => {
      const el = document.getElementById("name");
      return { value: el.value, active: document.activeElement === el };
    });
    check("IME composition is not interrupted by a server change", composing.value === "ni" && composing.active, JSON.stringify(composing));
    await page.evaluate(() => {
      const el = document.getElementById("name");
      el.dispatchEvent(new CompositionEvent("compositionend", { bubbles: true }));
      el.value = "ni-hao";
      el.blur();
    });
    check("IME commit after composition survives blur", (await getValue(page, "#name")) === "ni-hao");

    // 6. file input selection survives morph; replace never throws.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<input id="fr-file" type="file" name="attachment"><input id="fr-text" name="note" value="server"><p id="fr-echo">idle</p>';
    });
    await page.setInputFiles("#fr-file", { name: "note.txt", mimeType: "text/plain", buffer: Buffer.from("hello-file") });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<input id="fr-file" type="file" name="attachment"><input id="fr-text" name="note" value="server"><p id="fr-echo">morphed</p>') }]);
    let fileState = await page.evaluate(() => {
      const el = document.getElementById("fr-file");
      return { count: el.files.length, name: el.files[0] && el.files[0].name, echo: document.getElementById("fr-echo").textContent };
    });
    check("file selection survives morph", fileState.count === 1 && fileState.name === "note.txt" && fileState.echo === "morphed", JSON.stringify(fileState));
    await page.evaluate(() => { document.getElementById("fr-text").value = "typed-by-user"; });
    await patch(page, [{ id: "region", html: region("region", '<input id="fr-file" type="file" name="attachment"><input id="fr-text" name="note" value="server"><p id="fr-echo">replaced</p>') }]);
    let fileReplace = await page.evaluate(() => {
      const text = document.getElementById("fr-text");
      return { text: text.value, echo: document.getElementById("fr-echo").textContent, file: !!document.getElementById("fr-file") };
    });
    check("replace around a file input restores typed text without throwing", fileReplace.text === "typed-by-user" && fileReplace.echo === "replaced" && fileReplace.file, JSON.stringify(fileReplace));

    // 7. checkbox focused/dirty/server-change.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="cf"><input id="cb" type="checkbox" name="agree"></form>';
    });
    await page.evaluate(() => { document.getElementById("cb").checked = true; });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="cf"><input id="cb" type="checkbox" name="agree"></form>') }]);
    check("checkbox dirty + server unchanged keeps checked", await page.evaluate(() => document.getElementById("cb").checked));
    await page.evaluate(() => { document.getElementById("cb").checked = false; document.getElementById("cb").focus(); });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="cf"><input id="cb" type="checkbox" name="agree" checked></form>') }]);
    check("checkbox focused keeps live checked", await page.evaluate(() => !document.getElementById("cb").checked));
    await page.evaluate(() => { document.getElementById("cb").blur(); });
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="cf"><input id="cb" type="checkbox" name="agree"></form>';
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="cf"><input id="cb" type="checkbox" name="agree" checked></form>') }]);
    check("checkbox clean adopts server checked", await page.evaluate(() => document.getElementById("cb").checked));

    // 8. radio group identity + group-level server wins.
    const radioHtml = (checkedValue) =>
      region("region", `<form id="rf">` +
        ["a", "b", "c"].map((v) => `<input id="r${v}" type="radio" name="choice" value="${v}"${checkedValue === v ? " checked" : ""}>`).join("") +
        `</form>`);
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="rf"><input id="ra" type="radio" name="choice" value="a" checked><input id="rb" type="radio" name="choice" value="b"><input id="rc" type="radio" name="choice" value="c"></form>';
    });
    await patch(page, [{ id: "region", op: "morph", html: radioHtml("b") }]);
    check("radio group clean adopts server selection", await page.evaluate(() => document.getElementById("rb").checked && !document.getElementById("ra").checked));
    await page.evaluate(() => { document.getElementById("rc").click(); });
    await patch(page, [{ id: "region", op: "morph", html: radioHtml("a") }]);
    check(
      "radio group with dirty radio keeps user selection",
      await page.evaluate(() => document.getElementById("rc").checked && !document.getElementById("ra").checked),
      await page.evaluate(() => ({ a: document.getElementById("ra").checked, c: document.getElementById("rc").checked }))
    );
    await page.evaluate(() => { document.getElementById("ra").checked = true; document.getElementById("ra").focus(); });
    await patch(page, [{ id: "region", op: "morph", html: radioHtml("b") }]);
    check("radio group with focused radio keeps live selection", await page.evaluate(() => document.getElementById("ra").checked));
    await page.evaluate(() => { document.getElementById("ra").blur(); });

    // 9. select multiple / single.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<select id="ms" name="ms" multiple><option value="a" selected>a</option><option value="b">b</option><option value="c">c</option></select>' +
        '<select id="ss" name="ss"><option value="x">x</option><option value="y">y</option></select>';
    });
    await page.evaluate(() => {
      const sel = document.getElementById("ms");
      sel.options[0].selected = true;
      sel.options[2].selected = true;
    });
    await patch(page, [{
      id: "region",
      op: "morph",
      html: region("region",
        '<select id="ms" name="ms" multiple><option value="a" selected>a</option><option value="b" selected>b</option><option value="c">c</option></select>' +
        '<select id="ss" name="ss"><option value="x">x</option><option value="y" selected>y</option></select>')
    }]);
    let selState = await page.evaluate(() => ({
      multi: Array.from(document.getElementById("ms").selectedOptions).map((o) => o.value).sort(),
      single: document.getElementById("ss").value
    }));
    check("select-multiple dirty + server changed: server wins", selState.multi.join(",") === "a,b", JSON.stringify(selState));
    check("single select clean adopts server value", selState.single === "y");
    await page.evaluate(() => {
      const sel = document.getElementById("ms");
      for (const o of sel.options) o.selected = o.value === "c";
    });
    await patch(page, [{
      id: "region",
      op: "morph",
      html: region("region",
        '<select id="ms" name="ms" multiple><option value="a" selected>a</option><option value="b" selected>b</option><option value="c">c</option></select>' +
        '<select id="ss" name="ss"><option value="x">x</option><option value="y" selected>y</option></select>')
    }]);
    check(
      "select-multiple dirty + server unchanged keeps user selection",
      await page.evaluate(() => Array.from(document.getElementById("ms").selectedOptions).map((o) => o.value).join(",") === "c")
    );

    // 10. contenteditable focused caret + dirty/server-change.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<div id="ce" contenteditable="true">server</div>';
      const el = document.getElementById("ce");
      el.focus();
      const range = document.createRange();
      range.setStart(el.firstChild, 3);
      range.collapse(true);
      const sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<div id="ce" contenteditable="true">server-2</div>') }]);
    let ceState = await page.evaluate(() => {
      const el = document.getElementById("ce");
      const sel = window.getSelection();
      return { text: el.textContent, caret: sel.anchorOffset, active: document.activeElement === el };
    });
    check("contenteditable focused keeps text and caret", ceState.text === "server" && ceState.caret === 3 && ceState.active, JSON.stringify(ceState));
    await page.evaluate(() => document.getElementById("ce").blur());
    check("contenteditable blur untouched adopts pending", await page.evaluate(() => document.getElementById("ce").textContent === "server-2"));
    await page.evaluate(() => {
      const el = document.getElementById("ce");
      el.textContent = "user edit";
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<div id="ce" contenteditable="true">server-3</div>') }]);
    check("contenteditable dirty + server changed: server wins", await page.evaluate(() => document.getElementById("ce").textContent === "server-3"));
    await page.evaluate(() => { document.getElementById("ce").textContent = "user keep"; });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<div id="ce" contenteditable="true">server-3</div>') }]);
    check("contenteditable dirty + server unchanged keeps user text", await page.evaluate(() => document.getElementById("ce").textContent === "user keep"));

    // 11. data-no-restore.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<input id="nr" name="nr" value="server" data-no-restore><input id="nr2" name="nr2" value="server" data-no-restore>';
      document.getElementById("nr").value = "typed";
      document.getElementById("nr2").value = "typed";
    });
    await patch(page, [{ id: "region", html: region("region", '<input id="nr" name="nr" value="server-2" data-no-restore><input id="nr2" name="nr2" value="server" data-no-restore>') }]);
    check("data-no-restore lets server win on replace", (await getValue(page, "#nr")) === "server-2");
    await page.evaluate(() => { document.getElementById("nr2").value = "typed"; });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<input id="nr" name="nr" value="server-2" data-no-restore><input id="nr2" name="nr2" value="server-2" data-no-restore>') }]);
    check("data-no-restore lets server win on morph", (await getValue(page, "#nr2")) === "server-2");

    // 12. details open + scroll preservation.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<details id="det" open><summary>s</summary>body</details>' +
        '<div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">alpha</div></div>';
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<details id="det" open><summary>s</summary>body</details><div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">alpha</div></div>') }]);
    await page.evaluate(() => {
      document.getElementById("det").open = false;
      const sc = document.getElementById("scroller");
      sc.scrollTop = 30;
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<details id="det" open><summary>s</summary>body</details><div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">alpha</div></div>') }]);
    let detailState = await page.evaluate(() => ({
      open: document.getElementById("det").open,
      scroll: document.getElementById("scroller").scrollTop
    }));
    check("details user-toggled open preserved when server unchanged", detailState.open === false, JSON.stringify(detailState));
    check("scroll position preserved across morph", detailState.scroll === 30, JSON.stringify(detailState));
    await patch(page, [{ id: "region", html: region("region", '<details id="det" open><summary>s</summary>body</details><div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">alpha</div></div>') }]);
    check("scroll position restored across replace when content unchanged", await page.evaluate(() => document.getElementById("scroller").scrollTop === 30));
    await patch(page, [{ id: "region", html: region("region", '<details id="det" open><summary>s</summary>body</details><div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">beta</div></div>') }]);
    check("scroll position not restored when server content changed", await page.evaluate(() => document.getElementById("scroller").scrollTop === 0));
    await page.evaluate(() => { document.getElementById("det").open = false; });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<details id="det"><summary>s</summary>body</details><div id="scroller" data-scroll-key="list" style="height:40px;overflow:auto"><div style="height:200px">beta</div></div>') }]);
    check("clean details adopts server change", await page.evaluate(() => !document.getElementById("det").open));

    // 13. optimistic rollback.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML =
        '<form id="of"><input id="of1" name="of1" value="server"><input id="of2" name="of2" value="server"></form>';
      const el = document.getElementById("of1");
      el.value = "typed";
      el.focus();
      document.getElementById("of2").value = "typed2";
    });
    await page.evaluate(() => window.WebUIEngine._getInstance().fragmentPatcher.setSettle(60));
    await page.evaluate(() => {
      window.WebUIEngine._getInstance().patch(
        [{ id: "region", op: "morph", html: '<div id="region" data-webui-transition="off"><form id="of"><input id="of1" name="of1" value="server-opt"><input id="of2" name="of2" value="server"></form></div>' }],
        null,
        true
      );
    });
    check("optimistic patch keeps focused and dirty values", await page.evaluate(() => document.getElementById("of1").value === "typed" && document.getElementById("of2").value === "typed2"));
    await page.waitForTimeout(250);
    let rollbackState = await page.evaluate(() => {
      const a = document.getElementById("of1");
      const b = document.getElementById("of2");
      return { a: a.value, b: b.value, focused: document.activeElement === a };
    });
    check("optimistic rollback restores old html and keeps live typed values", rollbackState.a === "typed" && rollbackState.b === "typed2", JSON.stringify(rollbackState));

    // 14. slot 11 fixture — keyed rows, unnamed inputs, inline-edit row shift.
    const rowsHtml = (order, values) =>
      `<table><tbody id="rows" data-webui-transition="off">` +
      order.map((r) => `<tr data-webui-key="${r}"><td><input name="cell" value="${values[r]}"></td></tr>`).join("") +
      `</tbody></table>`;
    await page.evaluate((html) => {
      document.getElementById("region").innerHTML = html;
    }, rowsHtml(["row-1", "row-2", "row-3"], { "row-1": "server-r1", "row-2": "server-r2", "row-3": "server-r3" }));
    await page.evaluate(() => {
      const input = document.querySelector('tr[data-webui-key="row-1"] input');
      input.value = "edit-r1";
    });
    await patch(page, [{
      id: "rows",
      op: "morph",
      html: `<tbody id="rows" data-webui-transition="off">` +
        ["row-2", "row-1", "row-3"].map((r) => `<tr data-webui-key="${r}"><td><input name="cell" value="${{ "row-1": "server-r1", "row-2": "server-r2", "row-3": "server-r3" }[r]}"></td></tr>`).join("") +
        `</tbody>`
    }]);
    let slot11 = await page.evaluate(() => {
      const out = {};
      for (const tr of document.querySelectorAll('tr[data-webui-key]')) {
        out[tr.getAttribute("data-webui-key")] = tr.querySelector("input").value;
      }
      return out;
    });
    check(
      "slot 11 inline-edit row shift keeps the edited row and never bleeds siblings",
      slot11["row-1"] === "edit-r1" && slot11["row-2"] === "server-r2" && slot11["row-3"] === "server-r3",
      JSON.stringify(slot11)
    );
    await patch(page, [{
      id: "rows",
      op: "morph",
      html: `<tbody id="rows" data-webui-transition="off">` +
        ["row-1", "row-2", "row-3"].map((r) => `<tr data-webui-key="${r}"><td><input name="cell" value="${r === "row-1" ? "server-r1-new" : { "row-2": "server-r2", "row-3": "server-r3" }[r]}"></td></tr>`).join("") +
        `</tbody>`
    }]);
    check(
      "slot 11 server change on the edited row wins",
      await page.evaluate(() => document.querySelector('tr[data-webui-key="row-1"] input').value === "server-r1-new")
    );

    // 15. non-form focus survives a patch (tabindex + button).
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<div id="tab-m" tabindex="0">focusable</div>';
      document.getElementById("tab-m").focus();
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<div id="tab-m" tabindex="0">focusable</div>') }]);
    check("non-form [tabindex] focus survives a morph", await page.evaluate(() => document.activeElement && document.activeElement.id === "tab-m"));
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<div id="tab-r" tabindex="0">focusable</div>';
      document.getElementById("tab-r").focus();
    });
    await patch(page, [{ id: "region", html: region("region", '<div id="tab-r" tabindex="0">focusable</div>') }]);
    check("non-form [tabindex] focus survives a replace", await page.evaluate(() => document.activeElement && document.activeElement.id === "tab-r"));
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<button id="btn-r" type="button">go</button>';
      document.getElementById("btn-r").focus();
    });
    await patch(page, [{ id: "region", html: region("region", '<button id="btn-r" type="button">go</button>') }]);
    check("a focused button's focus survives a replace by id", await page.evaluate(() => document.activeElement && document.activeElement.id === "btn-r"));

    // 16. the region root's own scroll survives a patch.
    const scrollRootHtml = '<div id="region" data-webui-transition="off" style="height:60px;overflow:auto"><div style="height:140px">tall</div></div>';
    await page.evaluate(() => {
      const r = document.getElementById("region");
      r.setAttribute("style", "height:60px;overflow:auto");
      r.innerHTML = '<div style="height:140px">tall</div>';
      r.scrollTop = 25;
    });
    await patch(page, [{ id: "region", op: "morph", html: scrollRootHtml }]);
    check("the region root's scroll position survives a morph", await page.evaluate(() => document.getElementById("region").scrollTop === 25), await page.evaluate(() => `top=${document.getElementById("region").scrollTop}`));
    await page.evaluate(() => { document.getElementById("region").scrollTop = 25; });
    await patch(page, [{ id: "region", html: scrollRootHtml }]);
    check("the region root's scroll position survives an unchanged replace", await page.evaluate(() => document.getElementById("region").scrollTop === 25), await page.evaluate(() => `top=${document.getElementById("region").scrollTop}`));
    await page.evaluate(() => { const r = document.getElementById("region"); r.removeAttribute("style"); r.innerHTML = ""; });

    // 17. a focused field keeps its live value while a clean sibling adopts.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<form id="pair"><input id="p-a" name="a" value="server-a"><input id="p-b" name="b" value="server-b"><input id="p-c" type="checkbox" name="c"></form>';
      const a = document.getElementById("p-a");
      a.value = "typed-a";
      a.focus();
      a.setSelectionRange(1, 1);
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="pair"><input id="p-a" name="a" value="server-a2"><input id="p-b" name="b" value="server-b2"><input id="p-c" type="checkbox" name="c" checked></form>') }]);
    const pair = await page.evaluate(() => ({
      a: document.getElementById("p-a").value,
      b: document.getElementById("p-b").value,
      c: document.getElementById("p-c").checked,
      checkedAttr: document.getElementById("p-c").hasAttribute("checked"),
      active: document.activeElement && document.activeElement.id,
      caret: document.getElementById("p-a").selectionStart,
    }));
    check(
      "focused field keeps its live value + caret while a clean sibling adopts the server value and checked state",
      pair.a === "typed-a" && pair.b === "server-b2" && pair.c === true && pair.active === "p-a" && pair.caret === 1,
      JSON.stringify(pair)
    );

    // 18. focused data-no-restore: the server value wins immediately.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<form id="nrf"><input id="nr-focus" name="nr-f" value="server" data-no-restore></form>';
      const el = document.getElementById("nr-focus");
      el.value = "typed";
      el.focus();
    });
    await patch(page, [{ id: "region", op: "morph", html: region("region", '<form id="nrf"><input id="nr-focus" name="nr-f" value="server-focus" data-no-restore></form>') }]);
    check("focused data-no-restore lets the server value win on morph", (await getValue(page, "#nr-focus")) === "server-focus", await getValue(page, "#nr-focus"));
    await page.evaluate(() => {
      const el = document.getElementById("nr-focus");
      el.value = "typed";
      el.focus();
    });
    await patch(page, [{ id: "region", html: region("region", '<form id="nrf"><input id="nr-focus" name="nr-f" value="server-focus2" data-no-restore></form>') }]);
    check("data-no-restore lets the server value win on replace even while focused", (await getValue(page, "#nr-focus")) === "server-focus2", await getValue(page, "#nr-focus"));

    // 19. data-focus-return: removing the focused holder returns focus to the id it names.
    const focusReturnBody = '<button id="fr-opener" type="button">open</button><div id="fr-holder" data-focus-return="fr-opener"><button id="fr-inner" type="button">inner</button></div>';
    for (const op of ["morph", "replace"]) {
      await page.evaluate((html) => {
        document.getElementById("region").innerHTML = html;
        document.getElementById("fr-inner").focus();
      }, focusReturnBody);
      await patch(page, [{ id: "region", op, html: region("region", '<button id="fr-opener" type="button">open</button><p id="fr-done">done</p>') }]);
      check(
        `data-focus-return: removing the focused holder returns focus to its declared id (${op})`,
        await page.evaluate(() => document.activeElement && document.activeElement.id === "fr-opener"),
        await page.evaluate(() => `active=${document.activeElement && document.activeElement.id}`)
      );
    }

    // 20. data-focus-return by opener id: click activation records the opener.
    await page.evaluate(() => {
      document.getElementById("region").innerHTML = '<button id="rt-target" type="button">target</button><div id="rt-holder" data-focus-return="rt-target"><button id="rt-btn" type="button">close</button></div>';
    });
    await page.click("#rt-btn");
    await patch(page, [{ id: "region", html: region("region", '<button id="rt-target" type="button">target</button><p id="rt-gone">gone</p>') }]);
    check(
      "data-focus-return by opener id: click activation records the opener and its removal returns focus",
      await page.evaluate(() => document.activeElement && document.activeElement.id === "rt-target"),
      await page.evaluate(() => `active=${document.activeElement && document.activeElement.id}`)
    );

    check("no page errors in main suite", pageErrors.length === 0, pageErrors.join("; "));
    check("no console errors in main suite", consoleErrors.length === 0, consoleErrors.slice(0, 3).join(" | ") || "none");
    consoleErrorCount += consoleErrors.length;
    await close();

    // 15. replaceElement id re-stamp + warn once.
    const warnRun = await openPage(browser, region("restamp", '<div class="old">old</div>'), { logLevel: "warn" });
    await patch(warnRun.page, [{ id: "restamp", html: '<div class="fresh">fresh</div>' }]);
    let restamped = await warnRun.page.evaluate(() => {
      const el = document.getElementById("restamp");
      return el ? { cls: el.className, text: el.textContent } : null;
    });
    check("replaceElement re-stamps the target id when the root lacks it", !!restamped && restamped.cls === "fresh" && restamped.text === "fresh", JSON.stringify(restamped));
    await patch(warnRun.page, [{ id: "restamp", html: '<div class="fresh">fresh2</div>' }]);
    const restampWarnings = warnRun.warnings.filter((w) => w.includes("lacked id=") && w.includes("#restamp"));
    check("replaceElement id re-stamp warns once", restampWarnings.length === 1, `got ${restampWarnings.length}: ${restampWarnings.join(" | ")}`);
    check("no page errors in restamp page", warnRun.pageErrors.length === 0, warnRun.pageErrors.join("; "));
    check("no console errors in restamp page", warnRun.consoleErrors.length === 0, warnRun.consoleErrors.slice(0, 3).join(" | ") || "none");
    consoleErrorCount += warnRun.consoleErrors.length;
    await warnRun.context.close();

    // 17. native dialog bridge: Escape / backdrop / opener restore.
    {
      const dlgBody = `<button id="dlg-opener" type="button">Open</button>
<dialog id="dlg" data-dialog aria-label="Viewer"><button id="dlg-inner" type="button">inner</button></dialog>`;
      const run = await openPage(browser, dlgBody, { focus: "dlg-opener" });
      const opened = await run.page.evaluate(() => {
        const d = document.getElementById("dlg");
        let modal = false;
        try { modal = d.matches(":modal"); } catch (e) { }
        return { open: d.open, modal };
      });
      check("dialog bridge: data-dialog opens the modal on mount", opened.open && opened.modal, JSON.stringify(opened));
      await run.page.keyboard.press("Escape");
      await run.page.waitForFunction(() => !document.getElementById("dlg").open, null, { timeout: 5000 }).catch(() => { });
      await run.page.waitForTimeout(60);
      const escState = await run.page.evaluate(() => ({ open: document.getElementById("dlg").open, active: document.activeElement && document.activeElement.id }));
      check("dialog bridge: Escape closes the modal and returns focus to the opener", !escState.open && escState.active === "dlg-opener", JSON.stringify(escState));
      check("dialog bridge (Escape): zero console/page errors", run.consoleErrors.length === 0 && run.pageErrors.length === 0, JSON.stringify({ console: run.consoleErrors, page: run.pageErrors }));
      consoleErrorCount += run.consoleErrors.length;
      await run.context.close();

      const back = await openPage(browser, dlgBody, { focus: "dlg-opener" });
      const box = await back.page.evaluate(() => {
        const r = document.getElementById("dlg").getBoundingClientRect();
        return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, w: window.innerWidth, h: window.innerHeight };
      });
      const pt = box.left > 4 && box.top > 4 ? { x: 2, y: 2 } : { x: Math.min(box.w - 2, box.right + 4), y: Math.min(box.h - 2, box.bottom + 4) };
      await back.page.mouse.click(pt.x, pt.y);
      await back.page.waitForFunction(() => !document.getElementById("dlg").open, null, { timeout: 5000 }).catch(() => { });
      await back.page.waitForTimeout(60);
      const backState = await back.page.evaluate(() => ({ open: document.getElementById("dlg").open, active: document.activeElement && document.activeElement.id }));
      check("dialog bridge: a backdrop click closes the modal and returns focus to the opener", !backState.open && backState.active === "dlg-opener", JSON.stringify({ backState, box, pt }));
      check("dialog bridge (backdrop): zero console/page errors", back.consoleErrors.length === 0 && back.pageErrors.length === 0, JSON.stringify({ console: back.consoleErrors, page: back.pageErrors }));
      consoleErrorCount += back.consoleErrors.length;
      await back.context.close();

      // a dialog removed by a server patch: the bridge's opener record restores focus.
      const rem = await openPage(browser, `<button id="drm-opener" type="button">Open</button><div id="drm-region" data-webui-transition="off"><dialog id="drm-dlg" data-dialog><button id="drm-inner" type="button">inner</button></dialog></div>`, { focus: "drm-opener" });
      const beforeRem = await rem.page.evaluate(() => ({ open: document.getElementById("drm-dlg").open }));
      await rem.page.evaluate(() => { document.getElementById("drm-inner").focus(); });
      await patch(rem.page, [{ id: "drm-region", html: '<div id="drm-region" data-webui-transition="off"><p id="drm-done">closed</p></div>' }]);
      await rem.page.waitForTimeout(100);
      const remState = await rem.page.evaluate(() => ({ dlg: !!document.getElementById("drm-dlg"), active: document.activeElement && document.activeElement.id }));
      check("dialog bridge: a dialog removed by a patch returns focus to its opener", beforeRem.open && !remState.dlg && remState.active === "drm-opener", JSON.stringify({ beforeRem, remState }));
      check("dialog bridge (removed): zero console/page errors", rem.consoleErrors.length === 0 && rem.pageErrors.length === 0, JSON.stringify({ console: rem.consoleErrors, page: rem.pageErrors }));
      consoleErrorCount += rem.consoleErrors.length;
      await rem.context.close();
    }

    // 18. native popover bridge: Escape + opener restore, server-close hide.
    {
      const pop = await openPage(browser, `<button id="pop-trigger" popovertarget="pop-panel" type="button">Open</button><div id="pop-panel" popover><button id="pop-inner" type="button">inside</button></div>`);
      await pop.page.click("#pop-trigger");
      await pop.page.waitForFunction(() => document.getElementById("pop-panel").matches(":popover-open"), null, { timeout: 5000 }).catch(() => { });
      const popOpen = await pop.page.evaluate(() => document.getElementById("pop-panel").matches(":popover-open"));
      await pop.page.evaluate(() => { document.getElementById("pop-inner").focus(); });
      await pop.page.keyboard.press("Escape");
      await pop.page.waitForTimeout(140);
      const popState = await pop.page.evaluate(() => {
        const p = document.getElementById("pop-panel");
        let open = false;
        try { open = p.matches(":popover-open"); } catch (e) { }
        return { open, active: document.activeElement && document.activeElement.id };
      });
      check("popover bridge: the native popover opens on its invoker and Escape closes it", popOpen && !popState.open, JSON.stringify({ popOpen, popState }));
      if (browserType.name() === "chromium") {
        check("popover bridge: Escape returns focus to the popover invoker (chromium native behavior)", popState.active === "pop-trigger", JSON.stringify(popState));
      } else {
        // webkit closes the popover on Escape but leaves focus on body rather
        // than the invoker; the documented contract hands Escape/focus to the
        // browser, so the suite asserts the closed panel no longer owns focus.
        check("popover bridge: Escape leaves focus outside the closed popover (webkit does not restore the invoker)", popState.active !== "pop-inner" && popState.active !== "pop-panel", JSON.stringify(popState));
      }
      check("popover bridge (native): zero console/page errors", pop.consoleErrors.length === 0 && pop.pageErrors.length === 0, JSON.stringify({ console: pop.consoleErrors, page: pop.pageErrors }));
      consoleErrorCount += pop.consoleErrors.length;
      await pop.context.close();

      // the server-open marker: boot sync opens; removing the marker hides it.
      const srv = await openPage(browser, `<div id="sp-region" data-webui-transition="off"><div id="sp-panel" popover data-popover><button id="sp-inner" type="button">in</button></div></div>`);
      const srvOpen = await srv.page.evaluate(() => document.getElementById("sp-panel").matches(":popover-open"));
      await patch(srv.page, [{ id: "sp-panel", op: "removeAttr", name: "data-popover" }]);
      await srv.page.waitForTimeout(120);
      const srvClosed = await srv.page.evaluate(() => {
        const p = document.getElementById("sp-panel");
        let open = false;
        try { open = p.matches(":popover-open"); } catch (e) { }
        return { open, present: !!p };
      });
      check("popover bridge: boot sync opens a data-popover panel and removing the marker hides it", srvOpen && srvClosed.present && !srvClosed.open, JSON.stringify({ srvOpen, srvClosed }));
      check("popover bridge (server marker): zero console/page errors", srv.consoleErrors.length === 0 && srv.pageErrors.length === 0, JSON.stringify({ console: srv.consoleErrors, page: srv.pageErrors }));
      consoleErrorCount += srv.consoleErrors.length;
      await srv.context.close();

      // the popover's data-focus-return opener restore: a patch that removes the
      // panel returns focus to the declared opener id.
      const fpr = await openPage(browser, `<button id="pop-return" type="button">return</button><div id="fpr-region" data-webui-transition="off"><div id="fpr-panel" popover data-popover data-focus-return="pop-return"><button id="fpr-inner" type="button">inside</button></div></div>`);
      const fprOpen = await fpr.page.evaluate(() => document.getElementById("fpr-panel").matches(":popover-open"));
      await fpr.page.evaluate(() => { document.getElementById("fpr-inner").focus(); });
      await patch(fpr.page, [{ id: "fpr-region", html: '<div id="fpr-region" data-webui-transition="off"><p id="fpr-done">closed</p></div>' }]);
      await fpr.page.waitForTimeout(100);
      const fprState = await fpr.page.evaluate(() => ({ panel: !!document.getElementById("fpr-panel"), active: document.activeElement && document.activeElement.id }));
      check("popover close: a data-focus-return panel removed by a patch returns focus to its declared opener", fprOpen && !fprState.panel && fprState.active === "pop-return", JSON.stringify({ fprOpen, fprState }));
      check("popover bridge (focus-return): zero console/page errors", fpr.consoleErrors.length === 0 && fpr.pageErrors.length === 0, JSON.stringify({ console: fpr.consoleErrors, page: fpr.pageErrors }));
      consoleErrorCount += fpr.consoleErrors.length;
      await fpr.context.close();
    }

    // 19. forced-fallback branch (native dialog/popover doors absent).
    {
      const init = `(function () {
        try { HTMLDialogElement.prototype.showModal = undefined; } catch (e) { }
        try { delete HTMLDialogElement.prototype.showModal; } catch (e) { }
        try { delete HTMLElement.prototype.showPopover; } catch (e) { }
        try { HTMLElement.prototype.showPopover = undefined; HTMLElement.prototype.hidePopover = undefined; } catch (e) { }
      })();`;
      const fb = await openPage(browser, `<button id="fb-opener" type="button">Open</button><dialog id="fb-dlg" data-dialog><p>fb</p></dialog><div id="fb-pop" popover data-popover>panel</div>`, { initScript: init });
      const fbState = await fb.page.evaluate(() => {
        const d = document.getElementById("fb-dlg");
        const p = document.getElementById("fb-pop");
        let modal = false;
        try { modal = d.matches(":modal"); } catch (e) { }
        let popOpen = false;
        try { popOpen = p.matches(":popover-open"); } catch (e) { }
        return {
          open: d.open,
          modal,
          popOpen,
          showModal: typeof HTMLDialogElement.prototype.showModal,
          showPopover: typeof HTMLElement.prototype.showPopover,
        };
      });
      check("forced fallback: with showModal absent the dialog opens through the open attribute (not :modal)", fbState.open === true && fbState.modal === false && fbState.showModal !== "function", JSON.stringify(fbState));
      check("forced fallback: with showPopover absent the popover bridge degrades without throwing (panel stays closed)", fbState.popOpen === false && fbState.showPopover !== "function", JSON.stringify(fbState));
      await fb.page.evaluate(() => { document.getElementById("fb-dlg").close(); });
      await fb.page.waitForTimeout(60);
      const fbClosed = await fb.page.evaluate(() => ({ open: document.getElementById("fb-dlg").open }));
      check("forced fallback: the open-attribute dialog closes cleanly", fbClosed.open === false, JSON.stringify(fbClosed));
      check("forced fallback (dialog/popover): zero console/page errors", fb.consoleErrors.length === 0 && fb.pageErrors.length === 0, JSON.stringify({ console: fb.consoleErrors, page: fb.pageErrors }));
      consoleErrorCount += fb.consoleErrors.length;
      await fb.context.close();
    }

    // 20. theme hooks — resolved data-theme + data-theme-mode preference.
    async function themePage(body, colorScheme, storage) {
      themeBody = body;
      const context = await browser.newContext({ colorScheme, viewport: ACTIVE_VIEWPORT });
      await context.addInitScript({ content: FAKE_WS });
      if (storage) {
        await context.addInitScript((entries) => {
          for (const [k, v] of Object.entries(entries)) localStorage.setItem(k, v);
        }, storage);
      }
      const page = await context.newPage();
      const errors = [];
      const consoleErrors = [];
      page.on("pageerror", (e) => errors.push(e.message));
      page.on("console", (msg) => { if (msg.type() === "error") consoleErrors.push(msg.text()); });
      await page.goto(THEME_URL, { waitUntil: "load" });
      await page.waitForFunction(
        "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
        null,
        { timeout: 10000 }
      );
      return { page, context, errors, consoleErrors };
    }
    const darkRun = await themePage(
      '<button id="light-btn" data-theme-choice="light">light</button><button id="dark-btn" data-theme-choice="dark">dark</button>',
      "dark",
      null
    );
    let themeState = await darkRun.page.evaluate(() => ({
      theme: document.documentElement.getAttribute("data-theme"),
      mode: document.documentElement.getAttribute("data-theme-mode")
    }));
    check("theme resolves system under OS dark to data-theme=dark", themeState.theme === "dark" && themeState.mode === "system", JSON.stringify(themeState));
    await darkRun.page.click("#light-btn");
    themeState = await darkRun.page.evaluate(() => ({
      theme: document.documentElement.getAttribute("data-theme"),
      mode: document.documentElement.getAttribute("data-theme-mode"),
      stored: localStorage.getItem("webui-theme"),
      pressed: document.getElementById("light-btn").getAttribute("aria-pressed")
    }));
    check(
      "theme choice flips resolved data-theme and records data-theme-mode",
      themeState.theme === "light" && themeState.mode === "light" && themeState.stored === "light" && themeState.pressed === "true",
      JSON.stringify(themeState)
    );
    check("no page errors in theme page", darkRun.errors.length === 0, darkRun.errors.join("; "));
    check("no console errors in theme page", darkRun.consoleErrors.length === 0, darkRun.consoleErrors.slice(0, 3).join(" | ") || "none");
    consoleErrorCount += darkRun.consoleErrors.length;
    await darkRun.context.close();

    const lightRun = await themePage("<p>x</p>", "light", { "webui-theme": "dark" });
    themeState = await lightRun.page.evaluate(() => ({
      theme: document.documentElement.getAttribute("data-theme"),
      mode: document.documentElement.getAttribute("data-theme-mode")
    }));
    check("stored preference wins: data-theme=dark, data-theme-mode=dark", themeState.theme === "dark" && themeState.mode === "dark", JSON.stringify(themeState));
    check("no console errors in the stored-preference theme page", lightRun.consoleErrors.length === 0 && lightRun.errors.length === 0, JSON.stringify({ console: lightRun.consoleErrors, page: lightRun.errors }));
    consoleErrorCount += lightRun.consoleErrors.length;
    await lightRun.context.close();
  } finally {
    await browser.close();
  }
}

try {
  for (const viewport of VIEWPORTS) {
    await runSuite(chromium, `chromium/${viewport.width}`, viewport);
    await runSuite(webkit, `webkit/${viewport.width}`, viewport);
  }
} catch (error) {
  fail++;
  console.error("PROBE ERROR", error && error.stack ? error.stack : error);
} finally {
  themeServer.close();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
