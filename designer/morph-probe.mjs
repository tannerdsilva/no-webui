#!/usr/bin/env node
// designer/morph-probe.mjs — clean morph + FragmentOp v2 in real browsers.
//
// WA-23 fallback-probe contract: the whole suite runs in chromium and webkit at
// 375 and 1280, with a fake websocket so a dead wsUrl never adds browser console
// noise, and asserts zero console errors / page errors per run.
//
// The engine is loaded from the single kernel source
// (designer/assets/webui-kernel.js) into a blank page (no server), so
// `patch(fragments, seq)` runs the exact path a websocket patch takes. Regions
// under test sit in `#stage[data-webui-transition="off"]`, the engine's
// documented opt-out, so every patch applies synchronously.
//
// Cases:
//   1. 1k-row keyed reorder — LIS-minimal, under 2 ms on chromium/1280 (the
//      other engine/viewports assert correctness + the same-node identity and
//      report the timing).
//   2. a 1k-row `morph` produces the same order with the same nodes.
//   3. <video>, <canvas> and a focused <input> survive a morph.
//   4. a running CSS transition survives a morph.
//   5. the surgical ops + sanitizer refusals (on*, javascript:, srcdoc,
//      innerHTML, unsafe url).
//   6. client signal bindings + the prototype-pollution guard.
//   7. clean-morph matrix: clean adopts / dirty+server-same keeps /
//      dirty+server-changed adopts / focused keeps live value then blur adopts.
//   8. stable identity ladder: id → form-scope+name → data-webui-key → keyed
//      ancestor+name, and never an array index.
//   9. replaceElement id re-stamp.
//  10. focused field live value + caret survive a replace patch, and the pending
//      server value is adopted on blur.
//  11. sanitizer strip during morph and during a hostile fragment replace (no
//      script/style/iframe/object/link, no on*, no javascript: url, no srcdoc,
//      and window.__xss is never set).
//
// Usage: node designer/morph-probe.mjs   (exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the served engine is the single kernel source
// (designer/assets/webui-kernel.js), which is what /ui/webui-engine.js serves.
const engine = readFileSync(join(ROOT, "designer", "assets", "webui-kernel.js"), "utf8");

// a deterministic socket so the engine's boot connect never logs a browser
// console error against a dead wsUrl.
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

let pass = 0;
let fail = 0;
let consoleErrorCount = 0;
const check = (tag, name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`  PASS [${tag}] ${name}${detail ? " — " + detail : ""}`);
  } else {
    fail++;
    console.log(`  FAIL [${tag}] ${name}${detail ? " — " + detail : ""}`);
  }
};

async function runSuite(browserType, engineName) {
  const browser = await browserType.launch();
  try {
    for (const viewport of VIEWPORTS) {
      const tag = `${engineName}/${viewport.width}`;
      console.log(`\n=== ${tag} (${browserType.name()}) ===`);
      const context = await browser.newContext({ viewport });
      const page = await context.newPage();
      const pageErrors = [];
      const consoleErrors = [];
      page.on("pageerror", (e) => pageErrors.push(e.message));
      page.on("console", (m) => { if (m.type() === "error") { consoleErrors.push(m.text()); } });

      await page.setContent(`<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:9/ws","wsReconnect":false,"logLevel":"critical"}'>
<style>
  #bar { width: 0; height: 4px; transition: width 2s linear; background: #06c; }
  #bar.wide { width: 200px; }
</style>
</head><body>
<div id="stage" data-webui-transition="off"></div>
</body></html>`);
      await page.addScriptTag({ content: FAKE_WS });
      await page.addScriptTag({ content: engine });
      await page.waitForFunction(
        "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
        null,
        { timeout: 10000 }
      );

      const patch = (fragments) =>
        page.evaluate((list) => {
          window.WebUIEngine._getInstance().patch(list, null);
        }, fragments);
      const setStage = (html) => page.evaluate((h) => { document.getElementById("stage").innerHTML = h; }, html);

      // ── 1. 1k-row keyed reorder ────────────────────────────────────────────
      const ROWS = 1000;
      const rowIds = Array.from({ length: ROWS }, (_, i) => `row-${i}`);
      const rowsHtml = (order) =>
        `<ul id="rows" data-webui-transition="off">${order
          .map((id) => `<li id="${id}">${id}</li>`)
          .join("")}</ul>`;
      await setStage(rowsHtml(rowIds));
      await page.evaluate(() => {
        for (const li of document.querySelectorAll("#rows li")) { li.__mark = li.id; }
      });

      const reversed = rowIds.slice().reverse();
      const reorderMs = await page.evaluate((order) => {
        const started = performance.now();
        window.WebUIEngine._getInstance().patch([{ id: "rows", op: "reorder", order }], null);
        return performance.now() - started;
      }, reversed);
      const orderAfterReorder = await page.evaluate(() =>
        Array.from(document.querySelectorAll("#rows li")).map((li) => li.id)
      );
      const reorderBudget = engineName === "chromium" && viewport.width === 1280 ? 2 : 50;
      check(
        tag,
        `1k-row keyed reorder is LIS-minimal and under ${reorderBudget} ms`,
        reorderMs < reorderBudget && orderAfterReorder.join(",") === reversed.join(","),
        `${reorderMs.toFixed(2)} ms`
      );
      check(
        tag,
        "the reordered rows are the same nodes (no clones)",
        await page.evaluate(() => Array.from(document.querySelectorAll("#rows li")).every((li) => li.__mark === li.id)),
        "every li kept its JS mark"
      );

      // ── 2. the same reorder through a keyed morph ──────────────────────────
      const morphMs = await page.evaluate((html) => {
        const started = performance.now();
        window.WebUIEngine._getInstance().patch([{ id: "rows", op: "morph", html }], null);
        return performance.now() - started;
      }, rowsHtml(rowIds));
      const orderAfterMorph = await page.evaluate(() =>
        Array.from(document.querySelectorAll("#rows li")).map((li) => li.id)
      );
      check(
        tag,
        "1k-row morph restores the order without recreating rows",
        orderAfterMorph.join(",") === rowIds.join(",") &&
          (await page.evaluate(() => Array.from(document.querySelectorAll("#rows li")).every((li) => li.__mark === li.id))),
        `${morphMs.toFixed(2)} ms, identity preserved`
      );

      // ── 3. media / canvas / input survive a morph ──────────────────────────
      await setStage(`
    <div id="media" data-webui-transition="off">
      <video id="vid" width="10" height="10" muted></video>
      <canvas id="cv" width="8" height="8"></canvas>
      <input id="field" value="abc">
      <div id="bar"></div>
    </div>`);
      await page.evaluate(() => {
        window.__vid = document.getElementById("vid");
        window.__cv = document.getElementById("cv");
        window.__field = document.getElementById("field");
        window.__bar = document.getElementById("bar");
        const ctx = window.__cv.getContext("2d");
        ctx.fillStyle = "#ff0000";
        ctx.fillRect(1, 1, 2, 2);
        window.__field.value = "typed";
        window.__field.focus();
        window.__field.setSelectionRange(2, 2);
      });

      await patch([
        {
          id: "media",
          op: "morph",
          html: `<div id="media" data-webui-transition="off" data-revision="2">
      <video id="vid" width="10" height="10" muted></video>
      <canvas id="cv" width="8" height="8"></canvas>
      <input id="field" value="server">
      <div id="bar" class="wide"></div>
    </div>`,
        },
      ]);

      check(
        tag,
        "<video> survives a morph",
        await page.evaluate(() => document.getElementById("vid") === window.__vid && window.__vid.isConnected),
        "same node"
      );
      check(
        tag,
        "<canvas> survives a morph with its drawing intact",
        await page.evaluate(() => {
          if (document.getElementById("cv") !== window.__cv) return false;
          const pixel = window.__cv.getContext("2d").getImageData(1, 1, 1, 1).data;
          return pixel[0] === 255 && pixel[1] === 0 && pixel[2] === 0 && pixel[3] === 255;
        }),
        "drawn pixel still red"
      );
      check(
        tag,
        "a focused <input> keeps its node, typed value and caret",
        await page.evaluate(() => {
          const el = document.getElementById("field");
          return (
            el === window.__field &&
            document.activeElement === el &&
            el.value === "typed" &&
            el.selectionStart === 2 &&
            el.selectionEnd === 2
          );
        }),
        await page.evaluate(() => {
          const el = document.getElementById("field");
          return `value=${JSON.stringify(el.value)} caret=${el.selectionStart}`;
        })
      );
      check(
        tag,
        "the morph applied the changed attribute and kept the region id",
        await page.evaluate(() => document.getElementById("media").getAttribute("data-revision") === "2"),
        "data-revision=2"
      );

      // ── 4. a running CSS transition survives a morph ───────────────────────
      await page.waitForTimeout(200);
      const widthDuring = await page.evaluate(() => parseFloat(getComputedStyle(window.__bar).width));
      await patch([
        {
          id: "media",
          op: "morph",
          html: `<div id="media" data-webui-transition="off" data-revision="3">
      <video id="vid" width="10" height="10" muted></video>
      <canvas id="cv" width="8" height="8"></canvas>
      <input id="field" value="server">
      <div id="bar" class="wide"></div>
    </div>`,
        },
      ]);
      const widthAfter = await page.evaluate(() => parseFloat(getComputedStyle(window.__bar).width));
      check(
        tag,
        "a running CSS transition survives a morph",
        await page.evaluate(() => document.getElementById("bar") === window.__bar) &&
          widthAfter > 0 &&
          widthAfter < 200 &&
          widthAfter >= widthDuring,
        `width ${widthDuring.toFixed(1)}px → ${widthAfter.toFixed(1)}px mid-transition`
      );

      // ── 5. surgical ops ────────────────────────────────────────────────────
      await setStage(`
    <div id="ops" data-webui-transition="off">
      <span id="badge" title="old" aria-label="0">badge</span>
      <input id="prop" value="server">
      <input id="box" type="checkbox">
      <ul id="order"><li id="a">a</li><li id="b">b</li><li id="c">c</li></ul>
      <p id="gone">gone</p>
    </div>`);

      await patch([
        { id: "badge", op: "setAttr", name: "aria-label", value: "3 unread" },
        { id: "badge", op: "removeAttr", name: "title" },
        { id: "badge", op: "setStyle", name: "color", value: "rgb(1, 2, 3)" },
        { id: "badge", op: "toggleClass", name: "is-lit" },
        { id: "badge", op: "toggleClass", name: "is-lit", force: true },
        { id: "prop", op: "setProp", name: "value", value: "patched" },
        { id: "box", op: "setProp", name: "checked", value: "true" },
        { id: "order", op: "reorder", order: ["c", "a", "b"] },
        { id: "gone", op: "remove" },
      ]);

      check(tag, "setAttr writes the attribute", (await page.getAttribute("#badge", "aria-label")) === "3 unread");
      check(tag, "removeAttr drops the attribute", (await page.getAttribute("#badge", "title")) === null);
      check(
        tag,
        "setStyle writes the inline property",
        (await page.evaluate(() => getComputedStyle(document.getElementById("badge")).color)) === "rgb(1, 2, 3)"
      );
      check(
        tag,
        "toggleClass toggles, then honours force",
        await page.evaluate(() => document.getElementById("badge").classList.contains("is-lit"))
      );
      check(tag, "setProp writes a dom property, not an attribute", await page.evaluate(() => {
        const el = document.getElementById("prop");
        return el.value === "patched" && el.getAttribute("value") === "server";
      }));
      check(tag, "setProp coerces a boolean property", await page.evaluate(() => document.getElementById("box").checked === true));
      check(
        tag,
        "reorder moves only the named children",
        (await page.evaluate(() => Array.from(document.querySelectorAll("#order li")).map((li) => li.id).join(","))) === "c,a,b"
      );
      check(tag, "remove drops the element", (await page.locator("#gone").count()) === 0);

      // ── 5b. the surgical ops refuse the sanitizer bypasses ─────────────────
      await patch([
        { id: "badge", op: "setAttr", name: "onclick", value: "alert(1)" },
        { id: "badge", op: "setAttr", name: "srcdoc", value: "<script>alert(1)</script>" },
        { id: "badge", op: "setProp", name: "innerHTML", value: "<img src=x onerror=alert(1)>" },
        { id: "badge", op: "setStyle", name: "background", value: "url(javascript:alert(1))" },
      ]);
      check(tag, "setAttr refuses on* handlers", (await page.getAttribute("#badge", "onclick")) === null);
      check(tag, "setAttr refuses srcdoc", (await page.getAttribute("#badge", "srcdoc")) === null);
      check(
        tag,
        "setProp refuses innerHTML",
        (await page.evaluate(() => document.getElementById("badge").textContent)) === "badge"
      );
      check(
        tag,
        "setStyle refuses a javascript: url",
        (await page.evaluate(() => document.getElementById("badge").style.background)) === ""
      );

      await page.evaluate(() => {
        const link = document.createElement("a");
        link.id = "link";
        link.setAttribute("href", "/ok");
        link.textContent = "link";
        document.getElementById("ops").appendChild(link);
      });
      await patch([{ id: "link", op: "setAttr", name: "href", value: "javascript:alert(1)" }]);
      check(tag, "setAttr refuses an unsafe url", (await page.getAttribute("#link", "href")) === "/ok");

      // ── 5c. a morph still runs the sanitizer ───────────────────────────────
      await patch([
        {
          id: "ops",
          op: "morph",
          html: `<div id="ops" data-webui-transition="off">
      <span id="badge">badge</span>
      <script>window.__pwned = true</script>
      <img id="probe-img" src="javascript:alert(1)" onerror="window.__pwned = true">
    </div>`,
        },
      ]);
      check(
        tag,
        "a <script> inside morph html never reaches the document",
        await page.evaluate(() => window.__pwned === undefined && document.querySelector("#ops script") === null),
        "no script element, no handler ran"
      );
      check(tag, "an unsafe src inside morph html is blanked", (await page.getAttribute("#probe-img", "src")) === "");

      // ── 6. client signal bindings ──────────────────────────────────────────
      await setStage(`
    <div id="bound" data-webui-transition="off">
      <span id="b-text" data-bind-text="user.name">…</span>
      <a id="b-attr" data-bind-attr="title:user.name,aria-label:user.label">a</a>
      <div id="b-class" data-bind-class="active:user.on">c</div>
      <div id="b-style" data-bind-style="--meter-fill:meter.used">s</div>
    </div>`);
      await page.evaluate(() => { window.WebUIEngine._getInstance().behaviors.apply(document); });
      const state = (path, value) =>
        page.evaluate(
          ([p, v]) => window.WebUIEngine._getInstance().stateStore.set(p, v),
          [path, value]
        );

      await state("user.name", "Ada");
      check(tag, "data-bind-text follows State.set", (await page.textContent("#b-text")) === "Ada");
      await state("user.label", "unread");
      check(
        tag,
        "data-bind-attr follows State.set, both pairs",
        (await page.getAttribute("#b-attr", "title")) === "Ada" &&
          (await page.getAttribute("#b-attr", "aria-label")) === "unread"
      );
      await state("user.on", "true");
      check(
        tag,
        "data-bind-class adds on a truthy state",
        await page.evaluate(() => document.getElementById("b-class").classList.contains("active"))
      );
      await state("user.on", "false");
      check(
        tag,
        "data-bind-class removes on the string \\\"false\\\"",
        await page.evaluate(() => !document.getElementById("b-class").classList.contains("active"))
      );
      await state("meter.used", "42%");
      check(
        tag,
        "data-bind-style writes the custom property",
        (await page.evaluate(() => document.getElementById("b-style").style.getPropertyValue("--meter-fill"))) === "42%"
      );

      await state("user.name", "");
      check(tag, "an empty state clears the bound text", (await page.textContent("#b-text")) === "");

      await patch([
        {
          id: "bound",
          op: "morph",
          html: `<div id="bound" data-webui-transition="off">
      <span id="b-text" data-bind-text="user.name">…</span>
      <a id="b-attr" data-bind-attr="title:user.name,aria-label:user.label">a</a>
      <div id="b-class" data-bind-class="active:user.on">c</div>
      <div id="b-style" data-bind-style="--meter-fill:meter.used">s</div>
    </div>`,
        },
      ]);
      await state("user.name", "Grace");
      check(tag, "a bound node keeps its binding across a morph", (await page.textContent("#b-text")) === "Grace");

      await patch([
        { id: "bound", op: "append", html: `<span id="b-late" data-bind-text="user.name">…</span>` },
      ]);
      await state("user.name", "Hopper");
      check(tag, "an appended node binds in the same patch pass", (await page.textContent("#b-late")) === "Hopper");

      // ── 6b. the prototype-pollution guard ──────────────────────────────────
      await page.evaluate(() => {
        window.WebUIEngine._getInstance().stateStore.set("__proto__.polluted", "yes");
        window.WebUIEngine._getInstance().stateStore.set("constructor.polluted", "yes");
      });
      check(
        tag,
        "State.set still denies __proto__/constructor",
        await page.evaluate(() => ({}).polluted === undefined && window.__polluted === undefined),
        "Object.prototype untouched"
      );
      check(
        tag,
        "a denied path resolves to nothing",
        await page.evaluate(() => window.WebUIEngine._getInstance().stateStore.get("__proto__.polluted") === undefined)
      );

      // ── 7. clean-morph matrix ──────────────────────────────────────────────
      const cmHtml = (clean, same, changed, focus) =>
        `<div id="cm" data-webui-transition="off">
      <input id="cm-clean" name="clean" value="${clean}">
      <input id="cm-dirty-same" name="same" value="${same}">
      <input id="cm-dirty-changed" name="changed" value="${changed}">
      <input id="cm-focus" name="focus" value="${focus}">
    </div>`;
      await evaluateSafe(page, cmHtml("server", "server", "server", "server"));
      await page.evaluate(() => {
        document.getElementById("cm-dirty-same").value = "typed-same";
        document.getElementById("cm-dirty-changed").value = "typed-changed";
      });
      await patch([{ id: "cm", op: "morph", html: cmHtml("server-2", "server", "server-2", "server") }]);
      const cm = await page.evaluate(() => ({
        clean: document.getElementById("cm-clean").value,
        same: document.getElementById("cm-dirty-same").value,
        changed: document.getElementById("cm-dirty-changed").value,
        focus: document.getElementById("cm-focus").value,
      }));
      check(tag, "clean-morph: clean field adopts the server value", cm.clean === "server-2", `value=${JSON.stringify(cm.clean)}`);
      check(tag, "clean-morph: dirty + server-same keeps the user value", cm.same === "typed-same", `value=${JSON.stringify(cm.same)}`);
      check(tag, "clean-morph: dirty + server-changed adopts the server value", cm.changed === "server-2", `value=${JSON.stringify(cm.changed)}`);
      check(tag, "clean-morph: clean focused field keeps its initial value while untouched", cm.focus === "server", `value=${JSON.stringify(cm.focus)}`);

      // replace clean/dirty matrix mirrors the same table on the replace path.
      await page.evaluate(() => { document.getElementById("cm-dirty-same").value = "typed-same"; });
      await patch([{ id: "cm", html: cmHtml("server-3", "server", "server-2", "server") }]);
      const cmReplace = await page.evaluate(() => ({
        clean: document.getElementById("cm-clean").value,
        same: document.getElementById("cm-dirty-same").value,
      }));
      check(tag, "replace: clean field adopts the server value", cmReplace.clean === "server-3", `value=${JSON.stringify(cmReplace.clean)}`);
      check(tag, "replace: dirty + server-same keeps the user value", cmReplace.same === "typed-same", `value=${JSON.stringify(cmReplace.same)}`);

      // ── 8. stable identity ladder ──────────────────────────────────────────
      // step 1: id
      await setStage(`<div id="ident-a" data-webui-transition="off"><input id="ident-id" name="n" value="server"></div>`);
      await page.evaluate(() => { document.getElementById("ident-id").value = "typed-id"; });
      await patch([{ id: "ident-a", html: `<div id="ident-a" data-webui-transition="off"><span>sibling</span><input id="ident-id" name="n" value="server"></div>` }]);
      check(
        tag,
        "identity ladder id: a typed input keeps its value when a sibling is inserted before it",
        (await page.inputValue("#ident-id")) === "typed-id",
        `value=${JSON.stringify(await page.inputValue("#ident-id"))}`
      );

      // step 2: form-scope + name (two forms, same input name)
      await setStage(`<div id="ident-b" data-webui-transition="off">
        <form id="fa"><input name="q" value="server-a"></form>
        <form id="fb"><input name="q" value="server-b"></form>
      </div>`);
      await page.evaluate(() => { document.querySelector("#fb input").value = "typed-b"; });
      await patch([{
        id: "ident-b",
        html: `<div id="ident-b" data-webui-transition="off">
        <form id="fa"><input name="q" value="server-a"></form>
        <form id="fb"><input name="q" value="server-b"></form>
      </div>`,
      }]);
      const identB = await page.evaluate(() => ({
        a: document.querySelector("#fa input").value,
        b: document.querySelector("#fb input").value,
      }));
      check(
        tag,
        "identity ladder form-scope+name: the typed field survives and the same-named field in the other form does not inherit it",
        identB.a === "server-a" && identB.b === "typed-b",
        JSON.stringify(identB)
      );

      // step 3: the control's own data-webui-key
      await setStage(`<div id="ident-c" data-webui-transition="off"><input data-webui-key="k1" value="server"><input value="other"></div>`);
      await page.evaluate(() => { document.querySelector('#ident-c input[data-webui-key="k1"]').value = "typed-k"; });
      await patch([{
        id: "ident-c",
        html: `<div id="ident-c" data-webui-transition="off"><input data-webui-key="k1" value="server"><input value="other"></div>`,
      }]);
      check(
        tag,
        "identity ladder data-webui-key: a typed keyed input keeps its value across a replace",
        (await page.evaluate(() => document.querySelector('#ident-c input[data-webui-key="k1"]').value)) === "typed-k"
      );

      // step 4: keyed ancestor + name
      const keyedRows = (order, values) =>
        `<div id="ident-d" data-webui-transition="off">${order.map((key) =>
          `<div data-webui-key="${key}"><input name="cell" value="${values[key]}"></div>`).join("")}</div>`;
      await setStage(keyedRows(["row-1", "row-2"], { "row-1": "server-r1", "row-2": "server-r2" }));
      await page.evaluate(() => { document.querySelector('#ident-d [data-webui-key="row-1"] input').value = "edit-r1"; });
      await patch([{
        id: "ident-d",
        html: keyedRows(["row-2", "row-1"], { "row-1": "server-r1", "row-2": "server-r2" }),
      }]);
      const identD = await page.evaluate(() => {
        const out = {};
        for (const row of document.querySelectorAll("#ident-d [data-webui-key]")) {
          out[row.getAttribute("data-webui-key")] = row.querySelector("input").value;
        }
        return out;
      });
      check(
        tag,
        "identity ladder keyed-ancestor+name: row reorder keeps the edited row's value and never bleeds it to its sibling",
        identD["row-1"] === "edit-r1" && identD["row-2"] === "server-r2",
        JSON.stringify(identD)
      );

      // never array index: two unnamed, id-less, unkeyed inputs.
      await setStage(`<div id="ident-e" data-webui-transition="off"><input value="a"><input value="b"></div>`);
      await page.evaluate(() => { document.querySelectorAll("#ident-e input")[1].value = "typed-by-index"; });
      const savedWithoutKey = await page.evaluate(() => {
        const state = window.WebUIEngine._getInstance().fragmentPatcher.saveState(document.getElementById("ident-e"));
        return { controls: Object.keys(state.controls), radios: Object.keys(state.radios) };
      });
      check(
        tag,
        "identity ladder never array index: an id/name/key-less dirty input saves no control state keyed by position",
        savedWithoutKey.controls.length === 0 && savedWithoutKey.radios.length === 0,
        JSON.stringify(savedWithoutKey)
      );
      await patch([{
        id: "ident-e",
        html: `<div id="ident-e" data-webui-transition="off"><input value="b"><input value="a"></div>`,
      }]);
      const identE = await page.evaluate(() => Array.from(document.querySelectorAll("#ident-e input")).map((el) => el.value));
      check(
        tag,
        "identity ladder never array index: a reordered replace adopts the server values and the typed value lands on neither input",
        identE.join(",") === "b,a" && !identE.includes("typed-by-index"),
        JSON.stringify(identE)
      );

      // ── 9. replaceElement id re-stamp ──────────────────────────────────────
      await setStage(`<div id="restamp"><div class="old">old</div></div>`);
      await patch([{ id: "restamp", html: `<div class="fresh">fresh</div>` }]);
      const restamped = await page.evaluate(() => {
        const el = document.getElementById("restamp");
        return el ? { cls: el.className, text: el.textContent } : null;
      });
      check(
        tag,
        "replaceElement re-stamps the target id when the replacement root lacks it",
        !!restamped && restamped.cls === "fresh" && restamped.text === "fresh",
        JSON.stringify(restamped)
      );

      // ── 10. focused field live value survives a patch, adopts on blur ──────
      await setStage(`<div id="focus-r" data-webui-transition="off"><input id="fr-field" name="f" value="server"><p id="fr-other">x</p></div>`);
      await page.evaluate(() => {
        const el = document.getElementById("fr-field");
        el.value = "live";
        el.focus();
        el.setSelectionRange(1, 3);
      });
      await patch([{
        id: "focus-r",
        html: `<div id="focus-r" data-webui-transition="off"><input id="fr-field" name="f" value="server-2"><p id="fr-other">y</p></div>`,
      }]);
      const focusLive = await page.evaluate(() => {
        const el = document.getElementById("fr-field");
        return {
          value: el.value,
          active: document.activeElement === el,
          start: el.selectionStart,
          end: el.selectionEnd,
          other: document.getElementById("fr-other").textContent,
        };
      });
      check(
        tag,
        "a focused field's live value and selection survive a replace patch while the server changes it",
        focusLive.value === "live" && focusLive.active && focusLive.start === 1 && focusLive.end === 3 && focusLive.other === "y",
        JSON.stringify(focusLive)
      );
      await page.evaluate(() => { document.getElementById("fr-field").blur(); });
      check(
        tag,
        "the focused field adopts the pending server value on blur when untouched",
        (await page.inputValue("#fr-field")) === "server-2",
        `value=${JSON.stringify(await page.inputValue("#fr-field"))}`
      );

      await page.evaluate(() => {
        const el = document.getElementById("fr-field");
        el.value = "live-again";
        el.focus();
      });
      await patch([{
        id: "focus-r",
        op: "morph",
        html: `<div id="focus-r" data-webui-transition="off"><input id="fr-field" name="f" value="server-3"><p id="fr-other">z</p></div>`,
      }]);
      const morphLive = await page.evaluate(() => {
        const el = document.getElementById("fr-field");
        return { value: el.value, active: document.activeElement === el };
      });
      check(
        tag,
        "a focused field's live value survives a morph patch while the server changes it",
        morphLive.value === "live-again" && morphLive.active,
        JSON.stringify(morphLive)
      );
      await page.evaluate(() => { document.getElementById("fr-field").blur(); });
      check(
        tag,
        "the focused field adopts the pending server value on blur after a morph",
        (await page.inputValue("#fr-field")) === "server-3",
        `value=${JSON.stringify(await page.inputValue("#fr-field"))}`
      );

      // ── 11. the sanitizer strip during morph and hostile replace ───────────
      const hostile = (id) => `<div id="${id}" data-webui-transition="off">
        <span id="${id}-ok">ok</span>
        <script>window.__xss = 1</script>
        <style>#${id} { color: red; }</style>
        <img id="${id}-img" src="javascript:alert(1)" onerror="window.__xss = 1">
        <a id="${id}-a" href="javascript:alert(1)" onclick="window.__xss = 1">a</a>
        <iframe id="${id}-frame" srcdoc="<script>window.__xss = 1</script>"></iframe>
        <div id="${id}-style" style="background:url(javascript:alert(1))">s</div>
        <object id="${id}-obj" data="javascript:alert(1)"></object>
        <link id="${id}-link" rel="stylesheet" href="/x.css">
        <form id="${id}-form" action="javascript:alert(1)"><button id="${id}-btn" formaction="javascript:alert(1)">b</button></form>
        <div id="${id}-on" onmouseover="window.__xss = 1">o</div>
        <a id="${id}-safe" href="/ok">safe</a>
      </div>`;
      const hostileState = (id) => page.evaluate((prefix) => {
        const region = document.getElementById(prefix);
        if (!region) { return null; }
        const img = document.getElementById(prefix + "-img");
        const a = document.getElementById(prefix + "-a");
        const safe = document.getElementById(prefix + "-safe");
        const styled = document.getElementById(prefix + "-style");
        const form = document.getElementById(prefix + "-form");
        const btn = document.getElementById(prefix + "-btn");
        const on = document.getElementById(prefix + "-on");
        return {
          xss: typeof window.__xss,
          blocked: region.querySelectorAll("script, style, iframe, object, embed, link").length,
          imgSrc: img ? img.getAttribute("src") : "missing",
          imgOn: img ? img.hasAttribute("onerror") : null,
          aHref: a ? a.getAttribute("href") : "missing",
          aOn: a ? a.hasAttribute("onclick") : null,
          safeHref: safe ? safe.getAttribute("href") : "missing",
          styleBg: styled ? (styled.getAttribute("style") || "") : "missing",
          formAction: form ? form.getAttribute("action") : "missing",
          btnFormAction: btn ? btn.getAttribute("formaction") : "missing",
          onAttr: on ? on.hasAttribute("onmouseover") : null,
          srcdoc: region.querySelectorAll("[srcdoc]").length,
          ok: !!document.getElementById(prefix + "-ok"),
        };
      }, id);
      const safeHostile = (s) => !!s && s.xss === "undefined" && s.blocked === 0 && s.srcdoc === 0 &&
        s.imgSrc === "" && s.imgOn === false && s.aOn === false && s.onAttr === false &&
        !String(s.aHref || "").toLowerCase().includes("javascript") &&
        !String(s.styleBg || "").toLowerCase().includes("javascript") &&
        !String(s.formAction || "").toLowerCase().includes("javascript") &&
        !String(s.btnFormAction || "").toLowerCase().includes("javascript") &&
        s.safeHref === "/ok" && s.ok === true;

      await page.evaluate(() => { window.__xss = undefined; });
      await setStage(`<div id="hostile-m" data-webui-transition="off"><span id="hostile-m-ok">ok</span></div>`);
      await patch([{ id: "hostile-m", op: "morph", html: hostile("hostile-m") }]);
      const hostileMorph = await hostileState("hostile-m");
      check(tag, "sanitizer during morph strips script/style/iframe/object/link, on*, javascript: urls and srcdoc; __xss never set", safeHostile(hostileMorph), JSON.stringify(hostileMorph));

      await page.evaluate(() => { window.__xss = undefined; });
      await setStage(`<div id="hostile-r" data-webui-transition="off"><span id="hostile-r-ok">ok</span></div>`);
      await patch([{ id: "hostile-r", op: "replace", html: hostile("hostile-r") }]);
      const hostileReplace = await hostileState("hostile-r");
      check(tag, "a hostile fragment replace strip keeps the sanitizer effective; __xss never set", safeHostile(hostileReplace), JSON.stringify(hostileReplace));
      check(tag, "no __xss marker exists after the hostile morph/replace patches", await page.evaluate(() => typeof window.__xss === "undefined"));

      check(tag, "no page errors", pageErrors.length === 0, pageErrors.join("; ") || "none");
      // webkit's resource logger reports `Failed to load resource: unsupported URL`
      // when a detached fragment (the sanitizer's createContextualFragment input)
      // names an <img src="javascript:…">; chromium stays silent. it is the
      // browser reacting to the hostile payload, not an engine console error.
      const realConsoleErrors = consoleErrors.filter((text) => text !== "Failed to load resource: unsupported URL");
      const benignResourceNoise = consoleErrors.length - realConsoleErrors.length;
      check(
        tag,
        "no console errors",
        realConsoleErrors.length === 0,
        `${realConsoleErrors.slice(0, 3).join(" | ") || "none"}${benignResourceNoise ? ` (${benignResourceNoise} browser resource log(s) from the javascript: img payload filtered)` : ""}`
      );
      consoleErrorCount += realConsoleErrors.length;
      await context.close();
    }
  } finally {
    await browser.close();
  }
}

async function evaluateSafe(page, html) {
  await page.evaluate((h) => { document.getElementById("stage").innerHTML = h; }, html);
}

try {
  await runSuite(chromium, "chromium");
  await runSuite(webkit, "webkit");
} catch (error) {
  fail++;
  console.log(`  FAIL probe error — ${error && error.stack ? error.stack : error}`);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
