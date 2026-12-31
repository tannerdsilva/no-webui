#!/usr/bin/env node
// Full-stack deployment smoke test (live WS round-trip).
//
// Connects to the deployed server, verifies the WebSocket upgrade, then drives
// real events through the wire protocol the engine uses and asserts the
// Swift EventRouter patches the DOM via FragmentUpdate. This proves the whole
// stack (HTTP + WS upgrade + event routing + fragment rendering) deploys.
//
// The pinned TestHook contract names each control this driver addresses: a
// control is found by its `data-testid`, and the `data-component-id` it routes
// with plus the dom id a reply patches are read off that same element. This
// driver therefore never spells an `i-…` token and never depends on a readable
// id surviving a render.
//
// one component is the exception: the interactive table routes its derived
// controls through a single binding on the table root (`data-component-id` on
// the `<table>`), and each header/row control carries only its derived dom id
// beside the test hook. the driver dispatches to the root with the control's
// dom id as `targetId`, exactly as the engine does.

const argv = process.argv.slice(2);
const portIndex = argv.indexOf("--port");
const PORT = portIndex >= 0 && argv[portIndex + 1] ? Number(argv[portIndex + 1]) : 9123;
const BASE = `http://127.0.0.1:${PORT}`;
const WS = `ws://127.0.0.1:${PORT}/ws`;

import { createHash } from "node:crypto";

import { chromium } from "playwright";

let pass = 0, fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// 1. Page serves the full-stack app with event wiring + runtime bootstrap.
const html = await (await fetch(BASE + "/")).text();

// The served markup is the resolution table for the whole driver: a control's
// routed component id and a fragment target's dom id are both read from the
// element that carries the pinned test hook.
const tags = [...html.matchAll(/<[^>]*>/g)].map((m) => m[0]);
const attr = (tag, name) => {
  const m = tag && tag.match(new RegExp(`(?:^|\\s)${name}="([^"]*)"`));
  return m ? m[1] : null;
};
const hookTag = (testID) => tags.find((t) => attr(t, "data-testid") === testID) ?? null;
const componentOf = (testID) => attr(hookTag(testID), "data-component-id");
const targetOf = (testID) => attr(hookTag(testID), "id");
const obfuscated = (id) => typeof id === "string" && /^i-[0-9a-z]{8}(?:-|$)/.test(id);

// the Swift side mints a seeded component id as `ComponentID(seed:)`: IDToken
// folds the seed's utf8 bytes + a 0xff terminator through StyleHash (fnv-1a 64)
// and writes the low 41 bits as eight base36 digits behind `i-`. the reserved
// `redirect-test` component renders no markup, so the driver derives its routing
// id here instead of reading it off an element.
const PRIME_64 = 0x100000001b3n;
const OFFSET_64 = 0xcbf29ce484222325n;
const MASK_64 = (1n << 64n) - 1n;
const componentIDForSeed = (seed) => {
  let state = OFFSET_64;
  for (const byte of Buffer.from(seed, "utf8")) {
    state = ((state ^ BigInt(byte)) * PRIME_64) & MASK_64;
  }
  state = ((state ^ 0xffn) * PRIME_64) & MASK_64;
  let value = state & ((1n << 41n) - 1n);
  let out = "";
  for (let i = 0; i < 8; i++) {
    out = (value % 36n).toString(36) + out;
    value /= 36n;
  }
  return "i-" + out;
};

if (html.includes("Full-Stack Smoke Test")) ok("page serves full-stack design-system app");
else bad("page title wrong");
if (html.includes("data-component-id")) ok("event-delegation attributes present");
else bad("no data-component-id");
if (html.includes("/ui/webui-engine.js")) ok("engine client contract present (webui-engine.js)");
else bad("engine client contract missing");
if (html.includes("/ui/webui-engine.js")) ok("engine client contract present (webui-engine.js)");
else bad("engine client contract missing");
// the readable hook rides beside the minted id: the counter's `data-testid`
// names it, the id a reply patches is the opaque `i-<8 base36>` token.
if (hookTag("counter-value") && hookTag("echo-input") && obfuscated(targetOf("counter-value")))
  ok(`interactive view hooks present (data-testid beside opaque ids: counter-value → ${targetOf("counter-value")})`);
else bad(`interactive view hook/id contract missing (counter-value → ${targetOf("counter-value")})`);
if (html.includes("data-optimistic")) ok("optimistic prediction wired on served page");
else bad("no data-optimistic on served page");

// the typed per-control routing, resolved from the pinned TestHook names: the
// table ROOT carries the one routed component binding and each derived control
// carries its derived dom id beside its hook; the inline `<svg>` control carries
// its own routed component pair (the WS SVG click witness); the chart is an
// island by default — its marks carry a minted `i-…` id and their client-local
// `data-island-action` (`chart-select~<axis>~<category>`), never a routed
// `data-component-id`. no readable spelling is hard-coded.
const TABLE = targetOf("interactive-table");
const TABLE_COMPONENT = componentOf("interactive-table");
const TABLE_SORT_2 = targetOf("interactive-table-sort-2");
const TABLE_SELECT_ALL = targetOf("interactive-table-select-all");
const TABLE_SELECT_AUTH = targetOf("interactive-table-select-auth");
const TABLE_EXPAND_WEB = targetOf("interactive-table-expand-web");
const SVG_CONTROL = componentOf("smoke-svg-control");
const CHART_MARK_ID = targetOf("smoke-chart-mark-Jan-Atlas");
const CHART_MARK_COMPONENT = componentOf("smoke-chart-mark-Jan-Atlas");
const CHART_MARK_ACTION = attr(hookTag("smoke-chart-mark-Jan-Atlas"), "data-island-action");
if (obfuscated(TABLE) && obfuscated(TABLE_COMPONENT) &&
    [TABLE_SORT_2, TABLE_SELECT_ALL, TABLE_SELECT_AUTH, TABLE_EXPAND_WEB]
      .every((id) => obfuscated(id) && id.startsWith(TABLE + "-")) &&
    obfuscated(SVG_CONTROL) &&
    obfuscated(CHART_MARK_ID) && CHART_MARK_COMPONENT === null &&
    typeof CHART_MARK_ACTION === "string" && CHART_MARK_ACTION.startsWith("chart-select~x~"))
  ok("interactive controls resolved from their test hooks (table root component + derived targets, routed inline svg control, chart island mark id + client-local action)");
else bad(`interactive control resolution failed from the test-hook contract: ${JSON.stringify({ TABLE, TABLE_COMPONENT, TABLE_SORT_2, TABLE_SELECT_ALL, TABLE_SELECT_AUTH, TABLE_EXPAND_WEB, SVG_CONTROL, CHART_MARK_ID, CHART_MARK_COMPONENT, CHART_MARK_ACTION })}`);


// the page's render token, read out of the webui-config meta exactly as the
// engine reads it. the smoke host is token-bound (`requireRenderToken`), so a
// frame without the token is refused and the socket closed — which is the point:
// a stale page from a former session cannot drive this router.
let RENDER_TOKEN = null;
{
  const meta = html.match(/<meta name="webui-config" content="([^"]*)"/);
  if (meta) {
    try {
      const cfg = JSON.parse(
        meta[1].replace(/&quot;/g, '"').replace(/&lt;/g, "<")
          .replace(/&gt;/g, ">").replace(/&amp;/g, "&")
      );
      RENDER_TOKEN = cfg.renderToken || null;
    } catch (e) { /* unparseable config: treated as tokenless below */ }
  }
}
if (!RENDER_TOKEN) bad("served page carries no render token — a token-bound host would refuse every frame");

// 2. Real WebSocket — proves the upgrade + WS stack.
const messages = [];
const ws = new WebSocket(WS);
const opened = await new Promise((resolve) => {
  ws.onopen = () => resolve(true);
  ws.onerror = () => resolve(false);
  ws.onmessage = (e) => messages.push(JSON.parse(e.data));
  setTimeout(() => resolve(false), 5000);
});
if (opened) ok("WebSocket handshake succeeded (101 switching protocols)");
else { bad("WebSocket did not open"); process.exit(1); }
await sleep(150);

// 3. ping → pong
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "ping" }));
await sleep(250);
if (messages.some((m) => m.type === "pong")) ok("ping → pong round-trip");
else bad(`ping got no pong; got ${JSON.stringify(messages)}`);

// 4. The six counter/echo controls, each resolved from its pinned test hook.
const DEC = componentOf("btn-dec");
const INC = componentOf("btn-inc");
const RESET = componentOf("btn-reset");
const PDEC = componentOf("btn-pdec");
const PINC = componentOf("btn-pinc");
const ECHO = componentOf("echo-input");
const controls = [DEC, INC, RESET, PDEC, PINC, ECHO];
if (controls.every(Boolean)) ok(`resolved ${controls.length} counter/echo controls from their test hooks`);
else bad(`control resolution failed from the test hooks: ${JSON.stringify(controls)}`);

// the fragment targets a live reply patches: the dom ids behind the hooks, so
// an obfuscated `i-…` token is the thing asserted, never a readable spelling.
const COUNTER = targetOf("counter-value");
const PROGRESS = targetOf("progress-value");
const ECHO_OUT = targetOf("echo-out");

// Consume messages so each expectation matches the NEXT update, not a stale one.
let cursor = 0;
const expectUpdate = (targetId) =>
  new Promise((resolve) => {
    const t0 = Date.now();
    const check = () => {
      const hit = messages
        .slice(cursor)
        .find((m) => m.type === "update" && m.fragments?.some((f) => f.id === targetId));
      if (hit) {
        cursor = messages.indexOf(hit) + 1;
        return resolve(hit);
      }
      if (Date.now() - t0 > 2000) return resolve(null);
      setTimeout(check, 50);
    };
    check();
  });

// 5. Click + → counter 0 → 1
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: INC, event: "click", data: {} }));
let upd = await expectUpdate(COUNTER);
if (upd && upd.fragments[0].html.includes(">1<")) ok(`click + → counter-value (${COUNTER}) patched to 1`);
else bad(`+ did not patch counter: ${JSON.stringify(upd)}`);

// 6. Click + again → 2, then reset → 0
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: INC, event: "click", data: {} }));
upd = await expectUpdate(COUNTER);
if (upd && upd.fragments[0].html.includes(">2<")) ok(`click + again → counter-value (${COUNTER}) patched to 2`);
else bad(`+2 did not patch to 2: ${JSON.stringify(upd)}`);

ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: RESET, event: "click", data: {} }));
upd = await expectUpdate(COUNTER);
if (upd && upd.fragments[0].html.includes(">0<")) ok(`click Reset → counter-value (${COUNTER}) back to 0`);
else bad(`reset did not zero counter: ${JSON.stringify(upd)}`);

// 7. Progress +10% → re-renders #progress-value with a new progress bar
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: PINC, event: "click", data: {} }));
upd = await expectUpdate(PROGRESS);
if (upd && upd.fragments[0].html.includes('role="progressbar"')) ok(`click +10% → progress-value (${PROGRESS}) re-rendered`);
else bad(`+10% did not patch progress: ${JSON.stringify(upd)}`);

// 8. Echo: input event → server echoes value to #echo-out
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: ECHO, event: "input", data: { value: "hello webui" } }));
upd = await expectUpdate(ECHO_OUT);
if (upd && upd.fragments[0].html.includes("hello webui")) ok(`type 'hello webui' → echoed to echo-out (${ECHO_OUT}) over WS`);
else bad(`echo did not round-trip: ${JSON.stringify(upd)}`);

// 9. Redirect: the reserved server path emits {type:"redirect"} over the wire.
// its handler is registered under ComponentID(seed: "redirect-test") and
// renders no markup, so the driver derives the routing id from the seed.
const REDIRECT_COMPONENT = componentIDForSeed("redirect-test");
ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: REDIRECT_COMPONENT, event: "click", data: {} }));
const redirectHit = await new Promise((resolve) => {
  const t0 = Date.now();
  const check = () => {
    const hit = messages.slice(cursor).find((m) => m.type === "redirect");
    if (hit) { cursor = messages.indexOf(hit) + 1; return resolve(hit); }
    if (Date.now() - t0 > 2000) return resolve(null);
    setTimeout(check, 50);
  };
  check();
});
if (redirectHit && redirectHit.url === "/" && redirectHit.replace === true) ok("redirect-test → {type:redirect,url:'/',replace:true} on the wire");
else bad(`redirect-test did not emit a redirect frame: ${JSON.stringify(redirectHit)}`);

// 10. Interactive table — live sort / select / expand round-trips.
// The table root carries the one routed binding: the driver dispatches to the
// root's component id with the control's derived dom id as `targetId`, exactly
// as the engine does for a click inside the table boundary.
// the container's dom id is the fragment target every table reply patches.
const tblClick = (controlId) =>
  ws.send(JSON.stringify({ token: RENDER_TOKEN, type: "event", component: TABLE_COMPONENT, event: "click", data: { targetId: controlId } }));
const tblUpdate = () => expectUpdate(TABLE);
// ordered data-row names: per row the tds are [select, expand, name, region, p95];
// select/expand render empty text, so the 3rd cell is the primary name.
const rowNames = (html) => {
  const body = html.slice(html.indexOf("<tbody>"), html.indexOf("</tbody>"));
  return body
    .split("</tr>")
    .filter((c) => !c.includes("table__detail-row"))
    .map((c) => {
      const cells = c.match(/<td[^>]*>[\s\S]*?<\/td>/g) || [];
      return cells.map((x) => x.replace(/<[^>]+>/g, ""))[2] || "";
    })
    .filter(Boolean);
};

tblClick(TABLE_SORT_2);
let t = await tblUpdate();
if (t && obfuscated(TABLE) && t.fragments[0].html.includes('aria-sort="ascending"') && JSON.stringify(rowNames(t.fragments[0].html)) === JSON.stringify(["auth","api","web","search"])) ok(`table: click p95 header → sorted ascending (9<18<42<61) over WS, patching ${TABLE}`);
else bad(`table sort asc wrong: ${t ? JSON.stringify(rowNames(t.fragments[0].html)) : "no update"}`);

tblClick(TABLE_SORT_2);
t = await tblUpdate();
if (t && t.fragments[0].html.includes('aria-sort="descending"') && rowNames(t.fragments[0].html)[0] === "search") ok("table: click p95 again → toggled to descending (search first)");
else bad(`table sort desc wrong: ${t ? JSON.stringify(rowNames(t.fragments[0].html)) : "no update"}`);

tblClick(TABLE_SELECT_ALL);
t = await tblUpdate();
if (t && (t.fragments[0].html.match(/tr--selected/g) || []).length === 4) ok("table: select-all → 4 rows selected");
else bad(`select-all wrong: ${t ? (t.fragments[0].html.match(/tr--selected/g) || []).length : "no update"}`);

tblClick(TABLE_SELECT_AUTH);
t = await tblUpdate();
if (t && (t.fragments[0].html.match(/tr--selected/g) || []).length === 3) ok("table: deselect auth → 3 rows remain selected");
else bad(`deselect wrong: ${t ? (t.fragments[0].html.match(/tr--selected/g) || []).length : "no update"}`);

tblClick(TABLE_EXPAND_WEB);
t = await tblUpdate();
if (t && t.fragments[0].html.includes("table__detail-row") && t.fragments[0].html.includes("canary 10% to v2.14") && t.fragments[0].html.includes('aria-expanded="true"')) ok("table: expand web → detail row revealed");
else bad(`expand wrong: ${t ? t.fragments[0].html.includes("table__detail-row") ? "detail row missing content" : "no detail row" : "no update"}`);

tblClick(TABLE_EXPAND_WEB);
t = await tblUpdate();
if (t && !t.fragments[0].html.includes("table__detail-row")) ok("table: collapse web → detail row removed");
else bad(`collapse wrong: ${t ? "detail row still present" : "no update"}`);

ws.close();

// 11. Real file upload through the browser (plan w3.3, G5). the form ships
// with a real action + method=post + a file input and lives inside a wired
// component; the engine's submit guard lets it submit NATIVELY — the
// browser's own multipart encoder — and the server echoes the exact bytes.
// this probe also runs with JavaScript disabled: progressive enhancement
// means file upload works with zero JS.
const uploadFixture = Buffer.concat([
  Buffer.from("W3.3 upload probe\nline two\r\n\x00\x01\x02", "latin1"),
  Buffer.from([0x00, 0xff, 0x0d, 0x0a, 0x89, 0x50, 0x4e, 0x47]),
  Buffer.from("tail bytes\r\nwith crlf\nend", "latin1"),
]);

const uploadProbe = async (label, jsDisabled) => {
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ javaScriptEnabled: !jsDisabled });
    const page = await context.newPage();
    const nav = await page.goto(BASE + "/");
    if (!nav || nav.status() !== 200) {
      bad(`${label}: upload page did not load`);
      return;
    }
    const respPromise = page.waitForResponse(
      (r) => r.request().method() === "POST" && r.url().split("?")[0].endsWith("/upload")
    );
    await page.setInputFiles('input[name="file"]', {
      name: "w3.3-probe.bin",
      mimeType: "application/octet-stream",
      buffer: uploadFixture,
    });
    await page.click('form[action="/upload"] input[type="submit"]');
    const resp = await respPromise;
    const headers = resp.headers();
    const sentHash = createHash("sha256").update(uploadFixture).digest("hex");
    if (resp.status() === 200 && headers["x-upload-sha256"] === sentHash && headers["x-upload-name"] === "w3.3-probe.bin") {
      ok(`${label}: server received the EXACT uploaded bytes (${uploadFixture.length}, sha256 matched, filename=w3.3-probe.bin)`);
    } else {
      bad(`${label}: upload mismatch — status ${resp.status()}, server sha=${headers["x-upload-sha256"] || "?"} expected ${sentHash}, name=${headers["x-upload-name"] || "?"}`);
    }
  } catch (e) {
    bad(`${label}: upload probe threw: ${e.message}`);
  } finally {
    await browser.close();
  }
};

await uploadProbe("file upload (engine native submit)", false);
await uploadProbe("file upload with JavaScript disabled", true);

console.log(`\n=== summary: ${pass} passed, ${fail} failed ===`);
console.log(fail === 0 ? "FULL-STACK SMOKE PASS" : "FULL-STACK SMOKE FAIL");
process.exit(fail === 0 ? 0 : 1);
