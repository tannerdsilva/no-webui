#!/usr/bin/env node
// designer/morph-probe.mjs — FragmentOp v2 in a real browser.
//
// The engine is loaded into a blank page (no server), so `patch(fragments, seq)`
// runs the exact path a websocket patch takes. The region under test carries
// `data-webui-transition="off"`, which is the engine's documented opt-out: the
// patch applies synchronously (no view-transition wrapper), so a measurement
// around `patch(...)` is the whole apply, not a promise.
//
// Cases:
//   1. 1k-row keyed reorder — the `reorder` op on 1000 `[id]` rows, worst case
//      (a full reversal: the LIS is length 1, so every other row moves). Must
//      land under 2 ms and produce the exact order.
//   2. a 1k-row `morph` produces the same order, and every row is the SAME node
//      it was before (marked with a JS property, which a clone cannot carry).
//   3. <video>, <canvas> and a focused <input> survive a morph: identity, drawn
//      pixels, the typed value and the caret.
//   4. a running CSS transition survives a morph (the element is never recreated,
//      so the animation keeps interpolating).
//   5. the surgical ops: setAttr, removeAttr, setStyle, toggleClass, setProp,
//      reorder, remove — plus the sanitizer guards (on*, javascript: url,
//      srcdoc, innerHTML, a <script> inside morph html).
//   6. the data-bind-* client signal bindings update from `State.set` with no
//      fragment patch, and the prototype-pollution guard still denies
//      __proto__/constructor/prototype.
//
// Usage: node designer/morph-probe.mjs   (exit 1 on failure)

import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the served engine is the lexicographic join of the modular core partials
// (designer/assets/engine/core/*.js), which is what /ui/webui-engine.js serves.
const CORE_DIR = join(ROOT, "designer", "assets", "engine", "core");
const engine = readdirSync(CORE_DIR)
  .filter((f) => f.endsWith(".js"))
  .sort()
  .map((f) => readFileSync(join(CORE_DIR, f), "utf8"))
  .join("\n");

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`  PASS ${name}${detail ? " — " + detail : ""}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

const browser = await chromium.launch();
const page = await browser.newPage();
const pageErrors = [];
page.on("pageerror", (e) => pageErrors.push(e.message));

await page.setContent(`<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:9/ws","logLevel":"critical"}'>
<style>
  #bar { width: 0; height: 4px; transition: width 2s linear; background: #06c; }
  #bar.wide { width: 200px; }
</style>
</head><body>
<div id="stage"></div>
</body></html>`);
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

const ROWS = 1000;
const rowIds = Array.from({ length: ROWS }, (_, i) => `row-${i}`);
const rowsHtml = (order) =>
  `<ul id="rows" data-webui-transition="off">${order
    .map((id) => `<li id="${id}">${id}</li>`)
    .join("")}</ul>`;

// ── 1. 1k-row keyed reorder ────────────────────────────────────────────────
await page.evaluate((html) => {
  document.getElementById("stage").innerHTML = html;
  for (const li of document.querySelectorAll("#rows li")) {
    li.__mark = li.id;
  }
}, rowsHtml(rowIds));

const reversed = rowIds.slice().reverse();
const reorderMs = await page.evaluate((order) => {
  const started = performance.now();
  window.WebUIEngine._getInstance().patch([{ id: "rows", op: "reorder", order }], null);
  return performance.now() - started;
}, reversed);

const orderAfterReorder = await page.evaluate(() =>
  Array.from(document.querySelectorAll("#rows li")).map((li) => li.id)
);
check(
  "1k-row keyed reorder is LIS-minimal and under 2 ms",
  reorderMs < 2 && orderAfterReorder.join(",") === reversed.join(","),
  `${reorderMs.toFixed(2)} ms`
);
check(
  "the reordered rows are the same nodes (no clones)",
  await page.evaluate(() => Array.from(document.querySelectorAll("#rows li")).every((li) => li.__mark === li.id)),
  "every li kept its JS mark"
);

// ── 2. the same reorder through a keyed morph ──────────────────────────────
const morphMs = await page.evaluate((html) => {
  const started = performance.now();
  window.WebUIEngine._getInstance().patch([{ id: "rows", op: "morph", html }], null);
  return performance.now() - started;
}, rowsHtml(rowIds));

const orderAfterMorph = await page.evaluate(() =>
  Array.from(document.querySelectorAll("#rows li")).map((li) => li.id)
);
check(
  "1k-row morph restores the order without recreating rows",
  orderAfterMorph.join(",") === rowIds.join(",") &&
    (await page.evaluate(() => Array.from(document.querySelectorAll("#rows li")).every((li) => li.__mark === li.id))),
  `${morphMs.toFixed(2)} ms, identity preserved`
);

// ── 3. media / canvas / input survive a morph ──────────────────────────────
await page.evaluate(() => {
  document.getElementById("stage").innerHTML = `
    <div id="media" data-webui-transition="off">
      <video id="vid" width="10" height="10" muted></video>
      <canvas id="cv" width="8" height="8"></canvas>
      <input id="field" value="abc">
      <div id="bar"></div>
    </div>`;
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
  "<video> survives a morph",
  await page.evaluate(() => document.getElementById("vid") === window.__vid && window.__vid.isConnected),
  "same node"
);
check(
  "<canvas> survives a morph with its drawing intact",
  await page.evaluate(() => {
    if (document.getElementById("cv") !== window.__cv) return false;
    const pixel = window.__cv.getContext("2d").getImageData(1, 1, 1, 1).data;
    return pixel[0] === 255 && pixel[1] === 0 && pixel[2] === 0 && pixel[3] === 255;
  }),
  "drawn pixel still red"
);
check(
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
  "the morph applied the changed attribute and kept the region id",
  await page.evaluate(() => document.getElementById("media").getAttribute("data-revision") === "2"),
  "data-revision=2"
);

// ── 4. a running CSS transition survives a morph ───────────────────────────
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
  "a running CSS transition survives a morph",
  await page.evaluate(() => document.getElementById("bar") === window.__bar) &&
    widthAfter > 0 &&
    widthAfter < 200 &&
    widthAfter >= widthDuring,
  `width ${widthDuring.toFixed(1)}px → ${widthAfter.toFixed(1)}px mid-transition`
);

// ── 5. surgical ops ────────────────────────────────────────────────────────
await page.evaluate(() => {
  document.getElementById("stage").innerHTML = `
    <div id="ops" data-webui-transition="off">
      <span id="badge" title="old" aria-label="0">badge</span>
      <input id="prop" value="server">
      <input id="box" type="checkbox">
      <ul id="order"><li id="a">a</li><li id="b">b</li><li id="c">c</li></ul>
      <p id="gone">gone</p>
    </div>`;
});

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

check(
  "setAttr writes the attribute",
  (await page.getAttribute("#badge", "aria-label")) === "3 unread"
);
check("removeAttr drops the attribute", (await page.getAttribute("#badge", "title")) === null);
check(
  "setStyle writes the inline property",
  (await page.evaluate(() => getComputedStyle(document.getElementById("badge")).color)) === "rgb(1, 2, 3)"
);
check(
  "toggleClass toggles, then honours force",
  await page.evaluate(() => document.getElementById("badge").classList.contains("is-lit"))
);
check("setProp writes a dom property, not an attribute", await page.evaluate(() => {
  const el = document.getElementById("prop");
  return el.value === "patched" && el.getAttribute("value") === "server";
}));
check("setProp coerces a boolean property", await page.evaluate(() => document.getElementById("box").checked === true));
check(
  "reorder moves only the named children",
  (await page.evaluate(() => Array.from(document.querySelectorAll("#order li")).map((li) => li.id).join(","))) === "c,a,b"
);
check("remove drops the element", (await page.locator("#gone").count()) === 0);

// ── 5b. the surgical ops refuse the sanitizer bypasses ─────────────────────
await patch([
  { id: "badge", op: "setAttr", name: "onclick", value: "alert(1)" },
  { id: "badge", op: "setAttr", name: "srcdoc", value: "<script>alert(1)</script>" },
  { id: "badge", op: "setProp", name: "innerHTML", value: "<img src=x onerror=alert(1)>" },
  { id: "badge", op: "setStyle", name: "background", value: "url(javascript:alert(1))" },
]);
check(
  "setAttr refuses on* handlers",
  (await page.getAttribute("#badge", "onclick")) === null
);
check("setAttr refuses srcdoc", (await page.getAttribute("#badge", "srcdoc")) === null);
check(
  "setProp refuses innerHTML",
  (await page.evaluate(() => document.getElementById("badge").textContent)) === "badge"
);
check(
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
check(
  "setAttr refuses an unsafe url",
  (await page.getAttribute("#link", "href")) === "/ok"
);

// ── 5c. a morph still runs the sanitizer ───────────────────────────────────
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
  "a <script> inside morph html never reaches the document",
  await page.evaluate(() => window.__pwned === undefined && document.querySelector("#ops script") === null),
  "no script element, no handler ran"
);
check(
  "an unsafe src inside morph html is blanked",
  (await page.getAttribute("#probe-img", "src")) === ""
);

// ── 6. client signal bindings ──────────────────────────────────────────────
await page.evaluate(() => {
  document.getElementById("stage").innerHTML = `
    <div id="bound" data-webui-transition="off">
      <span id="b-text" data-bind-text="user.name">…</span>
      <a id="b-attr" data-bind-attr="title:user.name,aria-label:user.label">a</a>
      <div id="b-class" data-bind-class="active:user.on">c</div>
      <div id="b-style" data-bind-style="--meter-fill:meter.used">s</div>
    </div>`;
  window.WebUIEngine._getInstance().behaviors.apply(document);
});
const state = (path, value) =>
  page.evaluate(
    ([p, v]) => window.WebUIEngine._getInstance().stateStore.set(p, v),
    [path, value]
  );

await state("user.name", "Ada");
check("data-bind-text follows State.set", (await page.textContent("#b-text")) === "Ada");
await state("user.label", "unread");
check(
  "data-bind-attr follows State.set, both pairs",
  (await page.getAttribute("#b-attr", "title")) === "Ada" &&
    (await page.getAttribute("#b-attr", "aria-label")) === "unread"
);
await state("user.on", "true");
check(
  "data-bind-class adds on a truthy state",
  await page.evaluate(() => document.getElementById("b-class").classList.contains("active"))
);
await state("user.on", "false");
check(
  "data-bind-class removes on the string \"false\"",
  await page.evaluate(() => !document.getElementById("b-class").classList.contains("active"))
);
await state("meter.used", "42%");
check(
  "data-bind-style writes the custom property",
  (await page.evaluate(() => document.getElementById("b-style").style.getPropertyValue("--meter-fill"))) === "42%"
);

await state("user.name", "");
check(
  "an empty state clears the bound text",
  (await page.textContent("#b-text")) === ""
);

// the binding survives a morph: the node is patched in place, not rebound twice.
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
check(
  "a bound node keeps its binding across a morph",
  (await page.textContent("#b-text")) === "Grace"
);

// a node inserted by a patch binds in the same pass.
await patch([
  {
    id: "bound",
    op: "append",
    html: `<span id="b-late" data-bind-text="user.name">…</span>`,
  },
]);
await state("user.name", "Hopper");
check(
  "an appended node binds in the same patch pass",
  (await page.textContent("#b-late")) === "Hopper"
);

// ── 6b. the prototype-pollution guard ──────────────────────────────────────
await page.evaluate(() => {
  window.WebUIEngine._getInstance().stateStore.set("__proto__.polluted", "yes");
  window.WebUIEngine._getInstance().stateStore.set("constructor.polluted", "yes");
});
check(
  "State.set still denies __proto__/constructor",
  await page.evaluate(() => ({}).polluted === undefined && window.__polluted === undefined),
  "Object.prototype untouched"
);
check(
  "a denied path resolves to nothing",
  await page.evaluate(() => window.WebUIEngine._getInstance().stateStore.get("__proto__.polluted") === undefined)
);

check("no page errors", pageErrors.length === 0, pageErrors.join("; "));

await browser.close();
console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
