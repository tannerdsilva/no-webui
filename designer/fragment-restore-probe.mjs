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

async function openPage(browser, body, opts = {}) {
  const context = await browser.newContext({ colorScheme: opts.colorScheme || "light" });
  if (opts.storage) {
    await context.addInitScript((entries) => {
      for (const [k, v] of Object.entries(entries)) localStorage.setItem(k, v);
    }, opts.storage);
  }
  const page = await context.newPage();
  const pageErrors = [];
  const warnings = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  page.on("console", (msg) => { if (msg.type() === "warning") warnings.push(msg.text()); });
  const logLevel = opts.logLevel || "critical";
  await page.setContent(`<!doctype html><html><head>
${BASE_HEAD.replace('"logLevel":"critical"', `"logLevel":"${logLevel}"`)}
</head><body>${body}</body></html>`);
  await page.addScriptTag({ content: engine });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 10000 }
  );
  return { page, context, pageErrors, warnings };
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

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    const { page, pageErrors, context } = await openPage(browser, region("region", ""));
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

    check("no page errors in main suite", pageErrors.length === 0, pageErrors.join("; "));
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
    await warnRun.context.close();

    // 16. theme hooks — resolved data-theme + data-theme-mode preference.
    async function themePage(body, colorScheme, storage) {
      themeBody = body;
      const context = await browser.newContext({ colorScheme });
      if (storage) {
        await context.addInitScript((entries) => {
          for (const [k, v] of Object.entries(entries)) localStorage.setItem(k, v);
        }, storage);
      }
      const page = await context.newPage();
      const errors = [];
      page.on("pageerror", (e) => errors.push(e.message));
      await page.goto(THEME_URL, { waitUntil: "load" });
      await page.waitForFunction(
        "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
        null,
        { timeout: 10000 }
      );
      return { page, context, errors };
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
    await darkRun.context.close();

    const lightRun = await themePage("<p>x</p>", "light", { "webui-theme": "dark" });
    themeState = await lightRun.page.evaluate(() => ({
      theme: document.documentElement.getAttribute("data-theme"),
      mode: document.documentElement.getAttribute("data-theme-mode")
    }));
    check("stored preference wins: data-theme=dark, data-theme-mode=dark", themeState.theme === "dark" && themeState.mode === "dark", JSON.stringify(themeState));
    await lightRun.context.close();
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
} finally {
  themeServer.close();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
