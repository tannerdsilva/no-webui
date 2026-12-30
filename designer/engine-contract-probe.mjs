#!/usr/bin/env node
// designer/engine-contract-probe.mjs — the dual-engine (chromium + webkit) Wave-2 contract gate.
//
// one probe, twelve contract areas, parameterized by BROWSER=chromium|webkit:
//
//   1. input-token     a debounced input coalesces to ONE frame after the debounce settles,
//                      and that frame carries the page's render token (the server echoes it).
//   2. file-restore    a selected input[type=file] survives a patch of its enclosing region, and
//                      the restore pass (which skips file inputs) never throws or clobbers.
//   3. checkbox        a checkbox/Toggle sends EventData.checked; the server echoes it; the box
//                      keeps its state, on and off.
//   4. dark-mode       emulated OS dark mode (prefers-color-scheme) resolves the dark tokens on a
//                      page without data-theme (mode "system" -> resolved data-theme light/dark);
//                      explicit data-theme="light" wins over the media query.
//   5. follow-reverse  a flex-direction:column-reverse data-follow scroller stays pinned at its
//                      visual end when a new row arrives and detaches when scrolled away.
//   6. modal           a native <dialog data-dialog> boots through showModal()
//                      (open + :modal), the browser owns the focus trap and the
//                      inert background, Escape (cancel) closes and reports the
//                      declared event with the opener focus returned, a backdrop
//                      click closes the same way, a server-open <dialog open>
//                      and a patch-added dialog are promoted by the bridge, the
//                      retired .modal-overlay trap is absent from the served
//                      kernel bytes, and the forced fallback (showModal absent)
//                      renders the dialog open and non-modal with no trap.
//   7. keymap          a keymap binding declines inside an <input>/<textarea> unless the binding
//                      opts in with ignoresEditable: true; outside an editable target it fires.
//   8. navigate        a same-origin link click pushStates, ships a navigate frame, and swaps the
//                      page region in place; a control on the navigated page still routes.
//   9. wrapper-id      a replacement whose root id disagrees with the patch target is re-stamped
//                      to the wrapper id and a control inside it still routes.
//  10. island-404      an island whose .wasm artifact is a 404 settle to the degrade state
//                      (data-webui-island-state="unmapped") with zero pageerror and no hung request.
//  11. shard-gating     a core-only page fetches 0 client-shard bytes and 0 island bytes; the
//                      feature page /behaviour fetches exactly one shard (4 modules) and zero ext.
//  12. multi-event      a data-events="click,input" container receives both, and the opt-in
//                      data-drop-passthrough routes a nested drop to its ancestor container.
//
// self-contained: spawns the built WebUISmokeTest on :9133 with a nonce (resolved through
// `swift build --show-bin-path`, building once when the binary is absent). it drives real pages
// (/, /behaviour) and inline fixture pages served from the same origin with the REAL engine bytes
// (/ui/webui-engine.js), the REAL sheet (/__assets/css) and the REAL client shard
// (/__assets/client.<tag>.js). inline fixtures replace window.WebSocket with a recording socket
// so the probe itself is the server for echo / update frames; nothing is mocked in the engine.
//
// `[SKIP]` is reserved for an environmental gap; it is never a pass.
//
// usage: BROWSER=chromium|webkit node designer/engine-contract-probe.mjs   (default chromium)
//        WEBUI_CONTRACT_PORT overrides 9133.

import { spawn } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const ENGINE = (process.env.BROWSER || "chromium").trim().toLowerCase();
const PORT = Number(process.env.WEBUI_CONTRACT_PORT || 9133);
const BASE = `http://127.0.0.1:${PORT}`;

let pass = 0;
let fail = 0;
let skip = 0;
const perArea = new Map();
const areaOf = (area) => {
  if (!perArea.has(area)) perArea.set(area, { pass: 0, fail: 0 });
  return perArea.get(area);
};
const ok = (area, message) => {
  pass++;
  areaOf(area).pass++;
  console.log(`  PASS [${area}] ${message}`);
};
const bad = (area, message) => {
  fail++;
  areaOf(area).fail++;
  console.log(`  FAIL [${area}] ${message}`);
};
const check = (area, condition, okMessage, badMessage) => {
  if (condition) ok(area, okMessage);
  else bad(area, badMessage);
};
const skipWithReason = (area, message) => {
  skip++;
  areaOf(area);
  console.log(`  SKIP [${area}] ${message}`);
};

// ---------------------------------------------------------------------------
// the fixture document builder + the inline fixture pages
// ---------------------------------------------------------------------------

function fixtureDocument({ body, config = {}, htmlAttributes = "", head = "", style = "" }) {
  const resolved = {
    wsUrl: `ws://127.0.0.1:${PORT}/ws`,
    wsReconnect: false,
    logLevel: "warn",
    ...config,
  };
  const attrs = htmlAttributes ? ` ${htmlAttributes}` : "";
  const styleTag = style ? `\n<style>\n${style}\n</style>` : "";
  return `<!doctype html>
<html lang="en"${attrs}>
<head>
<meta charset="utf-8">
${head}<meta name="webui-config" content='${JSON.stringify(resolved)}'>
<script src="/ui/webui-engine.js"></script>${styleTag}
</head>
<body>
${body}
</body>
</html>`;
}

const fileRegionHTML = (echo) =>
  `<div id="fr-wrap"><input id="fr-file" type="file" name="attachment"><input id="fr-text" type="text" name="note" value="server"><p id="fr-echo">${echo}</p></div>`;

const followRow = (n) => `<div class="rev-row" id="rev-row-${n}">row ${n}</div>`;
const followRows = (count) => Array.from({ length: count }, (_, i) => followRow(i + 1)).join("");

// every inline fixture is served at /__contract/<name> on the real server's origin, so the
// engine, sheet and shard resolve from the server the probe spawned.
const FIXTURES = {
  "/__contract/file": fixtureDocument({
    body: fileRegionHTML("idle"),
  }),
  "/__contract/checkbox": fixtureDocument({
    body: `<div id="cb-wrap"><label><input id="cb" type="checkbox" name="flag" value="on" data-component-id="cb-comp" data-event="change"> Flag</label><p id="cb-echo">server: none</p></div>`,
  }),
  "/__contract/theme-plain": fixtureDocument({
    head: '<link rel="stylesheet" href="/__assets/css">\n',
    body: `<p id="theme-probe">theme</p>`,
  }),
  "/__contract/theme-light": fixtureDocument({
    htmlAttributes: 'data-theme="light"',
    head: '<link rel="stylesheet" href="/__assets/css">\n',
    body: `<p id="theme-probe">theme</p>`,
  }),
  "/__contract/theme-dark": fixtureDocument({
    htmlAttributes: 'data-theme="dark"',
    head: '<link rel="stylesheet" href="/__assets/css">\n',
    body: `<p id="theme-probe">theme</p>`,
  }),
  "/__contract/follow": fixtureDocument({
    body: `<div id="rev" data-follow>${followRows(12)}</div>`,
    style: `#rev { display: flex; flex-direction: column-reverse; overflow-y: auto; height: 120px; border: 1px solid #999; }\n.rev-row { flex: none; height: 30px; }`,
  }),
  "/__contract/modal": fixtureDocument({
    body: `<button id="opener" type="button">Open</button>
<button id="outside-btn" type="button">outside</button>
<dialog id="modal" class="contract-dialog" data-dialog data-component-id="modal-close" data-event="click" data-dialog-close="m-close" aria-label="contract dialog">
  <button id="m-first" type="button">first</button>
  <input id="m-mid" type="text" value="mid">
  <button id="m-close" type="button">Close</button>
</dialog>
<div id="modal-slot"></div>
<script>document.getElementById("opener").focus();</script>`,
  }),
  "/__contract/modal-open": fixtureDocument({
    body: `<button id="opener" type="button">Open</button>
<dialog id="modal" class="contract-dialog" data-dialog open data-component-id="modal-open" data-event="click" data-dialog-close="m-close" aria-label="server-open dialog">
  <button id="m-first" type="button">first</button>
</dialog>
<script>document.getElementById("opener").focus();</script>`,
  }),
  "/__contract/modal-backdrop": fixtureDocument({
    body: `<button id="opener" type="button">Open</button>
<dialog id="modal" class="contract-dialog" data-dialog data-component-id="modal-backdrop" data-event="click" aria-label="backdrop dialog">
  <button id="m-first" type="button">first</button>
</dialog>
<script>document.getElementById("opener").focus();</script>`,
  }),
  "/__contract/modal-fallback": fixtureDocument({
    body: `<button id="opener" type="button">Open</button>
<button id="outside-btn" type="button">outside</button>
<dialog id="modal" class="contract-dialog" data-dialog aria-label="fallback dialog">
  <button id="m-first" type="button">first</button>
  <button id="m-close" type="button">Close</button>
</dialog>
<script>delete HTMLDialogElement.prototype.showModal;
document.getElementById("opener").focus();</script>`,
  }),
  "/__contract/keymap": fixtureDocument({
    config: {
      platform: "linux",
      // 'k' is default-guarded (declines in an editable target); 'j' opts in.
      keymap: [
        { key: "k", action: "strike", component: "km" },
        { key: "j", action: "strike-optin", component: "km", ignoresEditable: true },
      ],
    },
    body: `<input id="field" type="text">
<textarea id="area"></textarea>
<button id="plain" type="button">plain</button>`,
  }),
  "/__contract/wrapper": fixtureDocument({
    body: `<div id="wrap" data-component-id="comp-a"><button id="btn" type="button" data-component-id="btn-a" data-event="click">Click A</button><p id="wrap-echo">v1</p></div>`,
  }),
  "/__contract/multi": fixtureDocument({
    body: `<div id="multi" data-component-id="multi-comp" data-events="click,input">
  <input id="multi-input" type="text" name="q" value="">
  <button id="multi-btn" type="button">Go</button>
</div>
<div id="outer" data-component-id="outer-comp" data-events="dragover,drop" data-drop-passthrough>
  <div id="inner" data-component-id="inner-comp" data-event="click"><button id="inner-btn" type="button">inner</button></div>
</div>
<div id="nopass" data-component-id="nopass-comp" data-events="dragover,drop">
  <div id="inner2" data-component-id="inner2-comp" data-event="click"><button id="inner2-btn" type="button">inner2</button></div>
</div>`,
  }),
  // a core-only page: every token is a core attribute (data-event, data-component-id,
  // data-theme-choice, data-webui-state); no attribute resolves to a feature above .core.
  "/__contract/core-only": fixtureDocument({
    body: `<div id="core-only" data-component-id="core-comp">
  <button id="core-btn" type="button" data-event="click" data-theme-choice="dark">dark</button>
  <span data-webui-state>state</span>
</div>`,
  }),
};

// the client shard /behaviour's body declares: the four live modules in bit
// order (WA-12 deleted the anchor shard, WA-15 the filter and table shards,
// WA-16 the forms shard).
const BEHAVIOUR_SHARD_MODULES = ["a11y-ext", "dnd", "selection", "upload"];

// ---------------------------------------------------------------------------
// the recording socket the inline fixtures boot with
// ---------------------------------------------------------------------------

const FAKE_SOCKET = () => {
  window.__frames = [];
  window.__sockets = [];
  function FakeSocket(url) {
    this.url = url;
    this.readyState = 0;
    const socket = this;
    window.__sockets.push(this);
    setTimeout(() => {
      socket.readyState = 1;
      if (socket.onopen) socket.onopen({});
    }, 0);
  }
  FakeSocket.prototype.send = function (data) {
    let frame;
    try {
      frame = JSON.parse(String(data));
    } catch (error) {
      frame = { raw: String(data) };
    }
    window.__frames.push(frame);
  };
  FakeSocket.prototype.close = function () {
    this.readyState = 3;
  };
  FakeSocket.CONNECTING = 0;
  FakeSocket.OPEN = 1;
  FakeSocket.CLOSING = 2;
  FakeSocket.CLOSED = 3;
  window.WebSocket = FakeSocket;
  window.__deliver = function (message) {
    const socket = window.__sockets[window.__sockets.length - 1];
    if (socket && socket.onmessage) {
      socket.onmessage({ data: typeof message === "string" ? message : JSON.stringify(message) });
    }
  };
};

// ---------------------------------------------------------------------------
// small page helpers
// ---------------------------------------------------------------------------

const framesOf = (page) => page.evaluate(() => window.__frames.map((frame) => ({ ...frame })));
const clearFrames = (page) => page.evaluate(() => {
  window.__frames.length = 0;
});
// deliver one server frame (update / redirect / ...) over the recording socket.
const deliver = (page, message) => page.evaluate((payload) => window.__deliver(payload), message);
// the engine's synchronous patch door (the optimistic path): applyFragments runs before/after hooks.
const patchSync = (page, fragments) => page.evaluate((updates) => window.WebUIEngine._getInstance().patch(updates, null, true), fragments);

async function waitForEngine(page) {
  await page.waitForFunction(() => {
    const live = window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance();
    return !!live;
  }, null, { timeout: 10000 });
}

async function waitForConnected(page) {
  await page.waitForFunction(() => {
    const live = window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance();
    return !!(live && live.wsClient && live.wsClient.isConnected());
  }, null, { timeout: 10000 });
}

// poll a page-side predicate that returns `{ ok, ...observed }` until it holds.
async function poll(page, predicate, arg = undefined, tries = 80) {
  let last = null;
  for (let i = 0; i < tries; i++) {
    last = await page.evaluate(predicate, arg);
    if (last && last.ok) return last;
    await page.waitForTimeout(50);
  }
  return last;
}

function trackPage(page) {
  const record = { pageErrors: [], consoleWarnings: [], consoleErrors: [], requests: [], responses: [] };
  page.on("pageerror", (error) => record.pageErrors.push(String(error)));
  page.on("console", (message) => {
    if (message.type() === "warning") record.consoleWarnings.push(message.text());
    if (message.type() === "error") record.consoleErrors.push(message.text());
  });
  page.on("request", (request) => record.requests.push(request.url()));
  page.on("response", (response) => record.responses.push({ url: response.url(), status: response.status() }));
  return record;
}

// each real-page area gets its own browser context: the smoke page declares the
// `offline` capability, so its engine registers the /ui/webui-shell.js service worker
// (scope /), and a shared context's worker would intercept every later navigation —
// the probe would measure the shell's cached answer instead of the server's page.
async function withRealContext(browser, run) {
  const context = await browser.newContext({ viewport: { width: 1200, height: 800 } });
  try {
    return await run(context);
  } finally {
    await context.close().catch(() => {});
  }
}

async function openStubPage(stubContext, name, { colorScheme } = {}) {
  const page = await stubContext.newPage();
  const record = trackPage(page);
  await page.route(/\/__contract\//, (route) => {
    const path = new URL(route.request().url()).pathname;
    const html = FIXTURES[path];
    if (!html) return route.fulfill({ status: 404, contentType: "text/plain", body: "no fixture" });
    return route.fulfill({ status: 200, contentType: "text/html; charset=utf-8", body: html });
  });
  if (colorScheme) await page.emulateMedia({ colorScheme });
  await page.goto(`${BASE}/__contract/${name}`, { waitUntil: "load" });
  await waitForEngine(page);
  return { page, record };
}

const parseFrame = (raw) => {
  try {
    return JSON.parse(raw);
  } catch (error) {
    return { raw };
  }
};

// ---------------------------------------------------------------------------
// the server spawn (nonce-matched child, torn down hard)
// ---------------------------------------------------------------------------

function run(cmd, args) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
    let out = "";
    let err = "";
    child.stdout.on("data", (chunk) => (out += chunk));
    child.stderr.on("data", (chunk) => (err += chunk));
    child.on("close", (code) => resolve({ code, out, err }));
  });
}

async function smokeServerBinary() {
  // the gate warms `.build/debug` with `swift build --build-tests`; only a cold checkout builds here.
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const line = shown.out
    .split("\n")
    .map((entry) => entry.trim())
    .filter(Boolean)
    .pop();
  if (shown.code !== 0 || !line) return null;
  const candidate = join(line, "WebUISmokeTest");
  if (existsSync(candidate)) return candidate;
  const built = await run("swift", ["build"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-800));
    console.log(built.err.slice(-800));
    return null;
  }
  return existsSync(candidate) ? candidate : null;
}

let server = null;
async function stopServer() {
  if (!server || server.exitCode !== null) return;
  server.kill("SIGTERM");
  const deadline = Date.now() + 3000;
  while (server.exitCode === null && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  if (server.exitCode === null) {
    server.kill("SIGKILL");
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
}

async function somethingServing() {
  try {
    const response = await fetch(BASE + "/", { signal: AbortSignal.timeout(1500) });
    return response.status > 0;
  } catch (error) {
    return false;
  }
}

async function waitForServer(base, nonce, tries = 120) {
  for (let i = 0; i < tries; i++) {
    if (server && server.exitCode !== null) return false;
    try {
      const response = await fetch(base + "/");
      if (response.ok && response.headers.get("x-webui-smoke-nonce") === nonce) return true;
    } catch (error) {
      // not listening yet
    }
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return false;
}

// ---------------------------------------------------------------------------
// area 1 — debounced token input (the real smoke page, the real socket)
// ---------------------------------------------------------------------------

const areaInputToken = (browser) => withRealContext(browser, areaInputTokenPage);

async function areaInputTokenPage(realContext) {
  const area = "input-token";
  const page = await realContext.newPage();
  const sent = [];
  const received = [];
  const pageErrors = [];
  page.on("websocket", (socket) => {
    socket.on("framesent", (event) => sent.push(String(event.payload)));
    socket.on("framereceived", (event) => received.push(String(event.payload)));
  });
  page.on("pageerror", (error) => pageErrors.push(String(error)));
  await page.goto(BASE + "/", { waitUntil: "load" });
  await waitForConnected(page);
  await page.waitForTimeout(200);
  const token = await page.evaluate(() => JSON.parse(document.querySelector('meta[name="webui-config"]').getAttribute("content")).renderToken);
  if (!token) {
    bad(area, "the smoke page published no renderToken in its webui-config meta");
    await page.close();
    return;
  }
  // the debounce is not an attribute: every `input` event on a component is debounced by the
  // delegator's debounceInput (default 300 ms). the echo field is the page's real fixture.
  sent.length = 0;
  const field = page.locator('[data-testid="echo-input"] input');
  await field.click();
  await page.keyboard.type("contract", { delay: 30 });
  const echoed = await page.waitForFunction(() => {
    const out = document.querySelector('[data-testid="echo-out"]');
    return !!out && (out.textContent || "").trim() === "contract";
  }, null, { timeout: 5000 }).then(() => true).catch(() => false);
  // beyond the 300 ms debounce window: a per-keystroke leak would have shown up by now.
  await page.waitForTimeout(700);
  const frames = sent.map(parseFrame);
  const inputFrames = frames.filter((frame) => frame && frame.type === "event" && frame.event === "input");
  const eventFrames = frames.filter((frame) => frame && frame.type === "event");
  check(area, inputFrames.length === 1,
    "8 keystrokes coalesced into exactly 1 debounced input frame (not 8)",
    `observed ${inputFrames.length} input frame(s) from 8 keystrokes — expected exactly 1 coalesced frame`);
  check(area, eventFrames.length === 1,
    "the whole typing burst emitted 1 event frame in total",
    `observed ${eventFrames.length} event frame(s) from the burst — expected 1`);
  const frame = inputFrames[0] || {};
  check(area, frame.token === token,
    `the debounced input frame carries the page render token (${String(token).slice(0, 6)}…)`,
    `observed token ${JSON.stringify(frame.token)} on the input frame — expected the page render token ${JSON.stringify(token)}`);
  check(area, !!frame.data && frame.data.value === "contract",
    'the debounced frame carries the final field value "contract"',
    `observed data ${JSON.stringify(frame.data)} — expected value "contract"`);
  const echoText = await page.evaluate(() => (document.querySelector('[data-testid="echo-out"]')?.textContent || "").trim());
  check(area, echoed && echoText === "contract",
    `the server accepted the token and echoed the value into echo-out ("${echoText}")`,
    `echo-out read ${JSON.stringify(echoText)} after the round trip — the server did not answer the debounced frame`);
  const tokenErrors = received.filter((raw) => raw.includes('"code":"token"'));
  check(area, tokenErrors.length === 0,
    "no token-rejection frame came back over the socket",
    `observed ${tokenErrors.length} token error frame(s): ${tokenErrors.join(" | ")}`);
  // a later keystroke after the debounce settles is its own single, token-stamped frame.
  sent.length = 0;
  await page.keyboard.press("End");
  await page.keyboard.type("2", { delay: 10 });
  const echoedAgain = await page.waitForFunction(() => {
    const out = document.querySelector('[data-testid="echo-out"]');
    return !!out && (out.textContent || "").trim() === "contract2";
  }, null, { timeout: 5000 }).then(() => true).catch(() => false);
  await page.waitForTimeout(600);
  const second = sent.map(parseFrame).filter((entry) => entry && entry.type === "event" && entry.event === "input");
  check(area, second.length === 1 && echoedAgain && second[0].token === token,
    "a later keystroke debounces to its own single frame, also carrying the render token",
    `observed ${second.length} frame(s) (echoed=${echoedAgain}, token=${JSON.stringify(second[0] && second[0].token)}) — expected 1 token-stamped frame`);
  check(area, pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 2 — file-input restore survival
// ---------------------------------------------------------------------------

async function areaFileRestore(stubContext) {
  const area = "file-restore";
  const { page, record } = await openStubPage(stubContext, "file");
  await page.setInputFiles("#fr-file", {
    name: "note.txt",
    mimeType: "text/plain",
    buffer: Buffer.from("hello-file"),
  });
  const selected = await page.evaluate(() => {
    const el = document.getElementById("fr-file");
    return { count: el ? el.files.length : -1, name: el && el.files[0] ? el.files[0].name : null };
  });
  check(area, selected.count === 1 && selected.name === "note.txt",
    `a file is selected on input[type=file] (${selected.name}, ${selected.count} file)`,
    `setInputFiles did not land: ${JSON.stringify(selected)}`);

  // (a) a morph patch of the enclosing region keeps the file input node and its selection.
  await patchSync(page, [{ id: "fr-wrap", op: "morph", html: fileRegionHTML("morphed") }]);
  const morphed = await poll(page, () => {
    const el = document.getElementById("fr-file");
    const echo = document.getElementById("fr-echo");
    const observed = {
      count: el ? el.files.length : -1,
      name: el && el.files[0] ? el.files[0].name : null,
      size: el && el.files[0] ? el.files[0].size : -1,
      echo: echo ? echo.textContent : null,
    };
    return { ok: observed.echo === "morphed", ...observed };
  });
  check(area, morphed.count === 1 && morphed.name === "note.txt" && morphed.size === 10,
    `the selected file survived a morph patch of the enclosing region (${morphed.name}, ${morphed.size} B)`,
    `the morph patch clobbered the selection: observed ${JSON.stringify(morphed)} — expected note.txt (10 B)`);
  check(area, morphed.echo === "morphed",
    `the morph patch applied (echo "${morphed.echo}")`,
    `the morph patch did not apply: echo ${JSON.stringify(morphed.echo)} — expected "morphed"`);

  // (b) a replace of the enclosing region runs the restore pass without throwing or clobbering:
  // 50-state-restore skips input[type=file] in save AND restore, so el.value is never written
  // on a file input and the rest of the restore pass (the typed text) still runs.
  await page.fill("#fr-text", "typed-by-user");
  await patchSync(page, [{ id: "fr-wrap", op: "replace", html: fileRegionHTML("replaced") }]);
  const replaced = await poll(page, () => {
    const echo = document.getElementById("fr-echo");
    const text = document.getElementById("fr-text");
    const observed = {
      echo: echo ? echo.textContent : null,
      text: text ? text.value : null,
      file: !!document.getElementById("fr-file"),
    };
    return { ok: observed.echo === "replaced", ...observed };
  });
  check(area, replaced.echo === "replaced" && replaced.text === "typed-by-user" && replaced.file,
    `a replace of the enclosing region applied and the restore pass kept the typed text ("${replaced.text}") — the file skip did not abort it`,
    `replace/restore was wrong: ${JSON.stringify(replaced)} — expected echo "replaced", text "typed-by-user", file input present`);
  const restoreWarnings = record.consoleWarnings.filter((warning) => /Could not restore value|InvalidStateError|FileList/i.test(warning));
  check(area, restoreWarnings.length === 0,
    "the restore pass logged no file-input failure",
    `restore logged: ${restoreWarnings.join(" | ")}`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 3 — checkbox round-trip (EventData.checked)
// ---------------------------------------------------------------------------

async function areaCheckbox(stubContext) {
  const area = "checkbox";
  const { page, record } = await openStubPage(stubContext, "checkbox");
  await clearFrames(page);
  await page.locator("#cb").click();
  await poll(page, () => ({ ok: window.__frames.some((frame) => frame.type === "event" && frame.event === "change") }));
  const first = (await framesOf(page)).filter((frame) => frame.type === "event" && frame.event === "change");
  check(area, first.length === 1 && first[0].component === "cb-comp",
    "clicking the checkbox sent one change frame for cb-comp",
    `observed ${first.length} change frame(s): ${JSON.stringify(first)} — expected one for cb-comp`);
  const firstData = (first[0] && first[0].data) || {};
  check(area, firstData.checked === true && firstData.value === "on",
    'the change frame carries EventData.checked = true (value "on")',
    `observed checked=${JSON.stringify(firstData.checked)} value=${JSON.stringify(firstData.value)} — expected checked true, value "on"`);
  await deliver(page, { type: "update", fragments: [{ id: "cb-echo", html: `<p id="cb-echo">server: checked=${firstData.checked}</p>` }] });
  const afterFirst = await poll(page, () => {
    const checkbox = document.getElementById("cb");
    const echo = document.getElementById("cb-echo");
    const observed = { checked: checkbox ? checkbox.checked : null, echo: echo ? echo.textContent : null };
    return { ok: observed.checked === true && observed.echo === "server: checked=true", ...observed };
  });
  check(area, afterFirst.checked === true && afterFirst.echo === "server: checked=true",
    'after the server echo patch the box stays checked and the readout says "server: checked=true"',
    `observed ${JSON.stringify(afterFirst)} — expected checked true and echo "server: checked=true"`);

  await clearFrames(page);
  await page.locator("#cb").click();
  await poll(page, () => ({ ok: window.__frames.some((frame) => frame.type === "event" && frame.event === "change") }));
  const second = (await framesOf(page)).filter((frame) => frame.type === "event" && frame.event === "change");
  const secondData = (second[0] && second[0].data) || {};
  check(area, second.length === 1 && secondData.checked === false && secondData.value === "on",
    "the second toggle sends checked = false",
    `observed ${second.length} change frame(s) with data ${JSON.stringify(secondData)} — expected one with checked false, value "on"`);
  await deliver(page, { type: "update", fragments: [{ id: "cb-echo", html: `<p id="cb-echo">server: checked=${secondData.checked}</p>` }] });
  const afterSecond = await poll(page, () => {
    const checkbox = document.getElementById("cb");
    const echo = document.getElementById("cb-echo");
    const observed = { checked: checkbox ? checkbox.checked : null, echo: echo ? echo.textContent : null };
    return { ok: observed.checked === false && observed.echo === "server: checked=false", ...observed };
  });
  check(area, afterSecond.checked === false && afterSecond.echo === "server: checked=false",
    'after the second echo patch the box is unchecked and the readout says "server: checked=false"',
    `observed ${JSON.stringify(afterSecond)} — expected checked false and echo "server: checked=false"`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 4 — emulated OS dark mode
// ---------------------------------------------------------------------------

async function readTheme(page) {
  return page.evaluate(() => {
    const root = document.documentElement;
    return {
      theme: root.getAttribute("data-theme"),
      // BEHAVIOUR.md: `data-theme` is the RESOLVED theme (light or dark);
      // `data-theme-mode` carries the stored preference (light/dark/system).
      mode: root.getAttribute("data-theme-mode"),
      colorScheme: getComputedStyle(root).colorScheme,
      background: getComputedStyle(document.body).backgroundColor,
      color: getComputedStyle(document.body).color,
    };
  });
}

function rgbLuminance(text) {
  const parts = String(text).match(/[0-9.]+/g) || [];
  const channels = parts.slice(0, 3).map(Number);
  if (channels.length < 3 || channels.some((value) => Number.isNaN(value))) return null;
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

async function areaDarkMode(stubContext) {
  const area = "dark-mode";
  const plainLight = await openStubPage(stubContext, "theme-plain", { colorScheme: "light" });
  const light = await readTheme(plainLight.page);
  await plainLight.page.close();
  const plainDark = await openStubPage(stubContext, "theme-plain", { colorScheme: "dark" });
  const dark = await readTheme(plainDark.page);
  await plainDark.page.close();
  const explicitLight = await openStubPage(stubContext, "theme-light", { colorScheme: "dark" });
  const forcedLight = await readTheme(explicitLight.page);
  await explicitLight.page.close();
  const explicitDark = await openStubPage(stubContext, "theme-dark", { colorScheme: "light" });
  const forcedDark = await readTheme(explicitDark.page);
  await explicitDark.page.close();

  // the theme contract (Documentation/BEHAVIOUR.md, "theme attributes split"):
  // `data-theme` is the RESOLVED theme (`light` or `dark`) and `data-theme-mode`
  // carries the preference (`light`, `dark` or `system`). a page with no stored
  // choice boots to mode "system" and resolves it against prefers-color-scheme.
  check(area,
    light.mode === "system" && dark.mode === "system"
      && light.theme === "light" && dark.theme === "dark",
    'a page without data-theme boots to data-theme-mode="system" on both emulated schemes and resolves data-theme to the OS preference (light/dark)',
    `observed light data-theme=${JSON.stringify(light.theme)} mode=${JSON.stringify(light.mode)} dark data-theme=${JSON.stringify(dark.theme)} mode=${JSON.stringify(dark.mode)} — expected mode "system" and resolved theme light/dark (Documentation/BEHAVIOUR.md: data-theme is the resolved theme, data-theme-mode the preference)`);
  check(area, /dark/.test(dark.colorScheme),
    `emulated OS dark mode resolves :root color-scheme to include dark (${dark.colorScheme})`,
    `emulated dark produced color-scheme ${JSON.stringify(dark.colorScheme)} — expected it to include "dark"`);
  const lightLuminance = rgbLuminance(light.background);
  const darkLuminance = rgbLuminance(dark.background);
  check(area,
    dark.background !== light.background && dark.color !== light.color
      && lightLuminance !== null && darkLuminance !== null && darkLuminance < lightLuminance,
    `dark tokens change the computed background (${light.background} -> ${dark.background}) and text (${light.color} -> ${dark.color}); the dark surface is darker`,
    `observed light bg=${light.background} text=${light.color} vs dark bg=${dark.background} text=${dark.color} — expected a darker background and a different text colour under the dark media block`);
  check(area,
    forcedLight.theme === "light" && !/dark/.test(forcedLight.colorScheme) && forcedLight.background === light.background,
    `explicit data-theme="light" wins over the dark media query (color-scheme ${forcedLight.colorScheme}, bg ${forcedLight.background})`,
    `explicit light under emulated dark observed ${JSON.stringify(forcedLight)} — expected data-theme "light", color-scheme not dark, background ${light.background}`);
  check(area, forcedDark.theme === "dark" && forcedDark.background === dark.background,
    `explicit data-theme="dark" wins over the light media query (bg ${forcedDark.background})`,
    `explicit dark under emulated light observed ${JSON.stringify(forcedDark)} — expected background ${dark.background}`);
  const errors = [
    ...plainLight.record.pageErrors,
    ...plainDark.record.pageErrors,
    ...explicitLight.record.pageErrors,
    ...explicitDark.record.pageErrors,
  ];
  check(area, errors.length === 0, "no uncaught page errors", `observed page errors: ${errors.join(" | ")}`);
}

// ---------------------------------------------------------------------------
// area 5 — column-reverse data-follow
// ---------------------------------------------------------------------------

async function readFollow(page) {
  return page.evaluate(() => {
    const el = document.getElementById("rev");
    const rect = el.getBoundingClientRect();
    const visible = Array.from(el.children)
      .filter((child) => {
        const box = child.getBoundingClientRect();
        return box.bottom > rect.top + 1 && box.top < rect.bottom - 1;
      })
      .map((child) => child.id);
    return {
      scrollTop: el.scrollTop,
      scrollHeight: el.scrollHeight,
      clientHeight: el.clientHeight,
      flexDirection: getComputedStyle(el).flexDirection,
      state: el.getAttribute("data-follow-state"),
      rows: el.children.length,
      first: el.children.length ? el.children[0].id : null,
      visible,
    };
  });
}

async function areaFollowReverse(stubContext) {
  const area = "follow-reverse";
  const { page, record } = await openStubPage(stubContext, "follow");
  const initial = await readFollow(page);
  check(area, initial.flexDirection === "column-reverse" && initial.scrollHeight > initial.clientHeight,
    `the fixture is a scrollable column-reverse scroller (flexDirection ${initial.flexDirection}, ${initial.scrollHeight} > ${initial.clientHeight})`,
    `the scroller geometry is wrong: ${JSON.stringify(initial)}`);
  check(area, initial.scrollTop === 0 && initial.state === null && initial.visible.includes("rev-row-1"),
    "at boot the scroller sits at its visual end (scrollTop 0, first row visible, no data-follow-state)",
    `at boot observed scrollTop=${initial.scrollTop} state=${JSON.stringify(initial.state)} visible=${JSON.stringify(initial.visible)} — expected scrollTop 0, no state, rev-row-1 visible`);

  // a new row arrives at the visual end: a column-reverse list's main-start is the bottom, so
  // the new row is prepended before the current first child.
  await patchSync(page, [{ id: "rev", op: "append", before: "rev-row-1", html: followRow(13) }]);
  const pinned = await poll(page, () => {
    const el = document.getElementById("rev");
    const rect = el.getBoundingClientRect();
    const row = document.getElementById("rev-row-13");
    const box = row ? row.getBoundingClientRect() : null;
    const inView = !!box && box.bottom > rect.top + 1 && box.top < rect.bottom - 1;
    return {
      ok: el.children.length === 13 && inView,
      scrollTop: el.scrollTop,
      state: el.getAttribute("data-follow-state"),
      rows: el.children.length,
      inView,
    };
  });
  check(area, pinned.scrollTop <= 24 && pinned.state === null && pinned.rows === 13 && pinned.inView,
    `a new row arriving while pinned stays in view at the visual end (scrollTop ${pinned.scrollTop}, rev-row-13 visible, no state)`,
    `a new row while pinned observed scrollTop=${pinned.scrollTop} state=${JSON.stringify(pinned.state)} rows=${pinned.rows} newRowVisible=${pinned.inView} — expected scrollTop <= 24 and rev-row-13 visible`);

  // scroll away from the visual end: blink and webkit both report a NEGATIVE scrollTop for a
  // column-reverse scroller, so the distance from the end is -scrollTop.
  await page.evaluate(() => {
    const el = document.getElementById("rev");
    el.scrollTop = -80;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(120);
  const away = await readFollow(page);
  check(area, away.state === "away",
    'scrolling away from the visual end writes data-follow-state="away"',
    `scrolled away (scrollTop ${away.scrollTop}) but observed data-follow-state=${JSON.stringify(away.state)} — expected "away"`);

  await patchSync(page, [{ id: "rev", op: "append", before: "rev-row-13", html: followRow(14) }]);
  await page.waitForTimeout(150);
  const awayPatch = await readFollow(page);
  check(area, awayPatch.scrollTop <= -56 && awayPatch.state === "away",
    `a patch while detached leaves the reader where they were (scrollTop ${awayPatch.scrollTop}, state "away")`,
    `a patch while detached moved the scroller from scrollTop ${away.scrollTop} to ${awayPatch.scrollTop} (state ${JSON.stringify(awayPatch.state)}) — expected scrollTop <= -56 and state "away"`);

  // re-pin: back at the visual end, the next arriving row stays pinned again.
  await page.evaluate(() => {
    const el = document.getElementById("rev");
    el.scrollTop = 0;
    el.dispatchEvent(new Event("scroll"));
  });
  await page.waitForTimeout(80);
  await patchSync(page, [{ id: "rev", op: "append", before: "rev-row-14", html: followRow(15) }]);
  const repinned = await poll(page, () => {
    const el = document.getElementById("rev");
    const rect = el.getBoundingClientRect();
    const row = document.getElementById("rev-row-15");
    const box = row ? row.getBoundingClientRect() : null;
    const inView = !!box && box.bottom > rect.top + 1 && box.top < rect.bottom - 1;
    return {
      ok: el.children.length === 15 && inView,
      scrollTop: el.scrollTop,
      state: el.getAttribute("data-follow-state"),
      rows: el.children.length,
      inView,
    };
  });
  check(area, repinned.scrollTop <= 24 && repinned.state === null && repinned.inView,
    `scrolling back to the visual end re-pins; the next new row stays in view (scrollTop ${repinned.scrollTop})`,
    `after returning to the visual end observed scrollTop=${repinned.scrollTop} state=${JSON.stringify(repinned.state)} newRowVisible=${repinned.inView} — expected scrollTop <= 24, no state, rev-row-15 visible`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 6 — native <dialog> bridge: showModal promotion, Escape/cancel, scrim
// close, opener focus return and the forced fallback when showModal is absent.
// the hand-rolled .modal-overlay focus trap is retired; the browser owns the
// focus containment, the inert background and ::backdrop.
// ---------------------------------------------------------------------------

async function activeId(page) {
  return page.evaluate(() => (document.activeElement && document.activeElement.id) || null);
}

async function areaModal(stubContext) {
  const area = "modal";

  // (1) a <dialog data-dialog> boots through showModal (open + :modal).
  const boot = await openStubPage(stubContext, "modal");
  const opened = await boot.page.evaluate(() => {
    const d = document.getElementById("modal");
    let modal = false;
    try { modal = d.matches(":modal"); } catch (e) { modal = false; }
    return {
      open: d.open,
      attr: d.hasAttribute("open"),
      modal,
      inside: d.contains(document.activeElement),
      active: (document.activeElement && document.activeElement.id) || null,
    };
  });
  check(area, opened.open === true && opened.attr === true && opened.modal === true,
    "a data-dialog boots through showModal (open + :modal)",
    `observed ${JSON.stringify(opened)} — expected open, the open attribute and :modal`);
  check(area, opened.inside === true,
    "showModal moves focus into the dialog",
    `observed activeElement ${JSON.stringify(opened.active)} — expected a focusable inside the dialog`);

  // the browser makes the rest inert while the modal is open.
  const inert = await boot.page.evaluate(() => {
    const opener = document.getElementById("opener");
    opener.focus();
    const d = document.getElementById("modal");
    return { focusedOpener: document.activeElement === opener, inside: d.contains(document.activeElement) };
  });
  check(area, !inert.focusedOpener && inert.inside,
    "the background is inert while the modal is open (opener focus refused)",
    `observed ${JSON.stringify(inert)} — expected the opener focus refused and focus still inside`);

  // the retired hand-rolled trap is gone from the served kernel bytes.
  const served = await boot.page.evaluate(async () => {
    const text = await (await fetch("/ui/webui-engine.js")).text();
    const traps = ["modal-overlay", "modalFocus", "modalDeclared", "restoreModalFocus", "focusablesIn", "declaredReturnIn"];
    return { bytes: text.length, hits: traps.filter((token) => text.includes(token)), showModal: text.includes("showModal") };
  });
  check(area, served.hits.length === 0,
    `the served kernel (${served.bytes} bytes) carries none of the retired modal trap`,
    `observed retired trap tokens in the served kernel: ${JSON.stringify(served.hits)}`);
  check(area, served.showModal === true,
    "the served kernel still carries the native showModal promotion",
    `observed showModal=${served.showModal} in the served kernel`);

  // Escape -> native cancel -> close; the declared event fires once; focus returns.
  await clearFrames(boot.page);
  await boot.page.keyboard.press("Escape");
  await poll(boot.page, () => ({ ok: !document.getElementById("modal").open && window.__frames.some((frame) => frame.type === "event") }));
  await boot.page.waitForTimeout(60);
  const escaped = await boot.page.evaluate(() => ({
    open: document.getElementById("modal").open,
    active: (document.activeElement && document.activeElement.id) || null,
  }));
  const closeFrames = (await framesOf(boot.page)).filter((frame) => frame.type === "event" && frame.component === "modal-close");
  check(area, escaped.open === false,
    "Escape closes the native dialog (cancel -> close)",
    `observed open=${escaped.open} after Escape — expected the dialog closed`);
  check(area, closeFrames.length === 1 && closeFrames[0].event === "click" &&
    closeFrames[0].data && closeFrames[0].data.targetId === "m-close",
    "the close event is reported once as the declared event with the data-dialog-close target",
    `observed frames ${JSON.stringify(closeFrames)} — expected one click frame with targetId "m-close"`);
  check(area, escaped.active === "opener",
    "focus returns to the opener after the close",
    `observed activeElement ${JSON.stringify(escaped.active)} — expected "opener"`);

  // a dialog introduced by a server patch is promoted by the post-patch sweep.
  await patchSync(boot.page, [{
    id: "modal-slot",
    html: '<dialog class="contract-dialog" data-dialog data-component-id="modal-patch" data-event="click" aria-label="patched dialog"><button id="p-first" type="button">first</button></dialog>',
  }]);
  await boot.page.waitForTimeout(60);
  const patched = await boot.page.evaluate(() => {
    const d = document.getElementById("modal-slot");
    let modal = false;
    try { modal = d && d.matches(":modal"); } catch (e) { modal = false; }
    return { tag: d && d.tagName, open: d && d.open, modal };
  });
  check(area, patched.tag === "DIALOG" && patched.open === true && patched.modal === true,
    "a patch-added data-dialog is promoted by the post-patch sweep (open + :modal)",
    `observed ${JSON.stringify(patched)} — expected the patched dialog open as a modal`);
  await boot.page.keyboard.press("Escape");
  await boot.page.waitForTimeout(80);
  const patchedClosed = await boot.page.evaluate(() => ({
    open: document.getElementById("modal-slot").open,
    active: (document.activeElement && document.activeElement.id) || null,
  }));
  check(area, patchedClosed.open === false && patchedClosed.active === "opener",
    "Escape closes the patched dialog and focus returns to the opener",
    `observed ${JSON.stringify(patchedClosed)} — expected closed with #opener focused`);
  check(area, boot.record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${boot.record.pageErrors.join(" | ")}`);
  await boot.page.close();

  // (2) a server-open <dialog data-dialog open> presence is promoted, not left non-modal.
  const serverOpen = await openStubPage(stubContext, "modal-open");
  const promoted = await serverOpen.page.evaluate(() => {
    const d = document.getElementById("modal");
    let modal = false;
    try { modal = d.matches(":modal"); } catch (e) { modal = false; }
    return { open: d.open, modal, inside: d.contains(document.activeElement) };
  });
  check(area, promoted.open === true && promoted.modal === true,
    "the server-open attribute is promoted with showModal (open + :modal)",
    `observed ${JSON.stringify(promoted)} — expected the open presence promoted to a modal`);
  await clearFrames(serverOpen.page);
  await serverOpen.page.keyboard.press("Escape");
  await serverOpen.page.waitForTimeout(80);
  const serverClosed = await serverOpen.page.evaluate(() => ({
    open: document.getElementById("modal").open,
    active: (document.activeElement && document.activeElement.id) || null,
    frames: window.__frames.filter((frame) => frame.type === "event"),
  }));
  check(area, serverClosed.open === false && serverClosed.active === "opener" &&
    serverClosed.frames.length === 1 && serverClosed.frames[0].component === "modal-open" &&
    serverClosed.frames[0].data && serverClosed.frames[0].data.targetId === "m-close",
    "Escape closes the promoted dialog, reports one event and returns focus to the opener",
    `observed ${JSON.stringify(serverClosed)} — expected closed, one modal-open frame (m-close) and #opener focused`);
  check(area, serverOpen.record.pageErrors.length === 0, "no uncaught page errors (server-open)", `observed page errors: ${serverOpen.record.pageErrors.join(" | ")}`);
  await serverOpen.page.close();

  // (3) a backdrop (scrim) click closes the dialog and reports the same event.
  const backdrop = await openStubPage(stubContext, "modal-backdrop");
  await clearFrames(backdrop.page);
  const box = await backdrop.page.evaluate(() => {
    const r = document.getElementById("modal").getBoundingClientRect();
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, w: window.innerWidth, h: window.innerHeight };
  });
  const target = box.left > 4 ? { x: 2, y: 2 } : { x: Math.min(box.w - 2, box.right + 4), y: Math.min(box.h - 2, box.bottom + 4) };
  await backdrop.page.mouse.click(target.x, target.y);
  await backdrop.page.waitForTimeout(100);
  const scrim = await backdrop.page.evaluate(() => ({
    open: document.getElementById("modal").open,
    active: (document.activeElement && document.activeElement.id) || null,
    frames: window.__frames.filter((frame) => frame.type === "event"),
  }));
  check(area, scrim.open === false,
    "a scrim click (the dialog is the click target) closes the dialog",
    `observed open=${scrim.open} after clicking the backdrop at ${JSON.stringify(target)} — expected closed`);
  check(area, scrim.active === "opener",
    "focus returns to the opener after the scrim close",
    `observed activeElement ${JSON.stringify(scrim.active)} — expected "opener"`);
  check(area, scrim.frames.length === 1 && scrim.frames[0].component === "modal-backdrop",
    "the scrim close reports one declared event",
    `observed frames ${JSON.stringify(scrim.frames)} — expected one modal-backdrop frame`);
  check(area, backdrop.record.pageErrors.length === 0, "no uncaught page errors (backdrop)", `observed page errors: ${backdrop.record.pageErrors.join(" | ")}`);
  await backdrop.page.close();

  // (4) forced fallback: with showModal absent the dialog renders open and
  // non-modal and no hand-rolled focus trap returns.
  const fallback = await openStubPage(stubContext, "modal-fallback");
  const degraded = await fallback.page.evaluate(() => {
    const d = document.getElementById("modal");
    let modal = true;
    try { modal = d.matches(":modal"); } catch (e) { modal = true; }
    return {
      showModal: typeof d.showModal,
      open: d.open,
      attr: d.hasAttribute("open"),
      modal,
    };
  });
  check(area, degraded.showModal === "undefined" && degraded.open === true && degraded.attr === true && degraded.modal === false,
    "forced fallback: the dialog renders open and non-modal with no showModal",
    `observed ${JSON.stringify(degraded)} — expected showModal undefined, the open attribute present and :modal false`);
  await fallback.page.locator("#m-first").focus();
  await fallback.page.keyboard.press("Tab");
  await fallback.page.keyboard.press("Tab");
  const tabbed = await fallback.page.evaluate(() => {
    const d = document.getElementById("modal");
    return {
      active: (document.activeElement && document.activeElement.id) || null,
      tag: document.activeElement && document.activeElement.tagName,
      inside: d.contains(document.activeElement),
    };
  });
  check(area, tabbed.active !== "m-first" && tabbed.active !== "m-close",
    "forced fallback: no hand-rolled tab trap (Tab does not cycle the dialog controls)",
    `observed activeElement ${JSON.stringify(tabbed)} after two Tabs — a hand-rolled trap would cycle back to m-first/m-close`);
  check(area, fallback.record.pageErrors.length === 0, "no uncaught page errors (fallback)", `observed page errors: ${fallback.record.pageErrors.join(" | ")}`);
  await fallback.page.close();
}

// ---------------------------------------------------------------------------
// area 7 — keymap typing inside inputs
// ---------------------------------------------------------------------------

async function areaKeymap(stubContext) {
  const area = "keymap";
  const { page, record } = await openStubPage(stubContext, "keymap");
  const keyFrames = async () => (await framesOf(page)).filter((frame) => frame.type === "event" && frame.event === "keymap");

  await clearFrames(page);
  await page.locator("#field").focus();
  await page.keyboard.type("kj");
  await page.waitForTimeout(120);
  const inInput = await keyFrames();
  const inputValue = await page.inputValue("#field");
  check(area, inInput.length === 1 && inInput[0].data && inInput[0].data.action === "strike-optin",
    "typing in an <input> fired only the ignoresEditable:true binding (action strike-optin)",
    `observed ${inInput.length} keymap frame(s) in <input>: ${JSON.stringify(inInput.map((frame) => frame.data && frame.data.action))} — expected only "strike-optin" (the default binding declines in an editable target)`);
  check(area, inputValue === "k",
    'the guarded key typed normally into the input ("k") and the opt-in key was prevented',
    `observed input value ${JSON.stringify(inputValue)} — expected "k" (k typed, j claimed by the opt-in binding)`);

  await clearFrames(page);
  await page.locator("#area").focus();
  await page.keyboard.type("kj");
  await page.waitForTimeout(120);
  const inArea = await keyFrames();
  const areaValue = await page.inputValue("#area");
  check(area, inArea.length === 1 && inArea[0].data && inArea[0].data.action === "strike-optin" && areaValue === "k",
    'the same guard holds in a <textarea> (value "k", one opt-in frame)',
    `observed textarea frames ${JSON.stringify(inArea.map((frame) => frame.data && frame.data.action))} value ${JSON.stringify(areaValue)} — expected one "strike-optin" frame and value "k"`);

  await clearFrames(page);
  await page.locator("#plain").focus();
  await page.keyboard.press("k");
  await page.waitForTimeout(100);
  const outsideK = await keyFrames();
  check(area, outsideK.length === 1 && outsideK[0].data && outsideK[0].data.action === "strike" && outsideK[0].component === "km",
    "outside an editable target the default binding fires (action strike on km)",
    `observed outside frames ${JSON.stringify(outsideK)} — expected one keymap frame with action "strike" for km`);
  await clearFrames(page);
  await page.keyboard.press("j");
  await page.waitForTimeout(100);
  const outsideJ = await keyFrames();
  check(area, outsideJ.length === 1 && outsideJ[0].data && outsideJ[0].data.action === "strike-optin",
    "outside an editable target the opt-in binding fires too (action strike-optin)",
    `observed outside frames ${JSON.stringify(outsideJ)} — expected one keymap frame with action "strike-optin"`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 8 — navigate (router.interceptLink + server page-region swap)
// ---------------------------------------------------------------------------

const areaNavigate = (browser) => withRealContext(browser, areaNavigatePage);

async function areaNavigatePage(realContext) {
  const area = "navigate";
  const page = await realContext.newPage();
  const sent = [];
  const received = [];
  const pageErrors = [];
  page.on("websocket", (socket) => {
    socket.on("framesent", (event) => sent.push(String(event.payload)));
    socket.on("framereceived", (event) => received.push(String(event.payload)));
  });
  page.on("pageerror", (error) => pageErrors.push(String(error)));
  await page.goto(BASE + "/behaviour", { waitUntil: "load" });
  await waitForConnected(page);
  await page.waitForTimeout(700);
  await page.evaluate(() => {
    window.__navMarker = "kept";
  });
  // a wired control binds the socket to the page's render session (the navigate frame's
  // session is the socket's last token-bearing frame, and a navigate frame has no token binding).
  const rowsBefore = await page.evaluate(() => document.querySelectorAll(".fx-item").length);
  await page.locator('[data-testid="patch"]').click({ timeout: 8000 });
  await page.waitForFunction((before) => document.querySelectorAll(".fx-item").length > before, rowsBefore, { timeout: 6000 }).catch(() => {});
  const rowsAfterClick = await page.evaluate(() => document.querySelectorAll(".fx-item").length);
  check(area, rowsAfterClick > rowsBefore,
    `a wired control on /behaviour works before navigating (feed rows ${rowsBefore} -> ${rowsAfterClick})`,
    `the pre-navigate Grow feed click did not grow rows (${rowsBefore} -> ${rowsAfterClick})`);
  const regionId = await page.evaluate(() => {
    const region = document.querySelector("body > div[id]");
    return region ? region.id : null;
  });

  await page.evaluate(() => {
    const link = document.createElement("a");
    link.id = "contract-nav";
    link.href = "/behaviour?bare=reader";
    link.textContent = "reader";
    document.body.appendChild(link);
  });
  sent.length = 0;
  received.length = 0;
  await page.locator("#contract-nav").click({ timeout: 8000 });
  const arrived = await page.waitForFunction(() => location.pathname === "/behaviour" && location.search === "?bare=reader"
    && !!document.querySelector('[data-testid="reader"]') && !document.querySelector('[data-testid="patch"]'), null, { timeout: 7000 })
    .then(() => true).catch(() => false);
  const state1 = await page.evaluate(() => ({
    path: location.pathname + location.search,
    reader: !!document.querySelector('[data-testid="reader"]'),
    patch: !!document.querySelector('[data-testid="patch"]'),
    region: (document.querySelector("body > div[id]") || {}).id || null,
    marker: window.__navMarker,
    heading: (document.querySelector("h1") || {}).textContent || null,
  }));
  const navFrames = sent.map(parseFrame).filter((frame) => frame && frame.type === "navigate");
  const updates = received.map(parseFrame).filter((frame) => frame && Array.isArray(frame.fragments));
  const redirects = received.map(parseFrame).filter((frame) => frame && frame.type === "redirect");
  check(area, navFrames.length === 1 && navFrames[0].url === "/behaviour?bare=reader",
    "clicking a same-origin link sent one navigate frame for /behaviour?bare=reader",
    `observed navigate frames ${JSON.stringify(navFrames)} — expected one for /behaviour?bare=reader`);
  check(area, arrived && state1.reader && !state1.patch,
    `the server answered with a page-region swap: reader content present, behaviour fixture gone (h1 "${String(state1.heading).trim()}")`,
    `after navigate observed ${JSON.stringify(state1)} — expected the reader content swapped in without a reload`);
  check(area, state1.marker === "kept" && state1.region === regionId && regionId !== null,
    `the swap was an in-place patch: pushState + page-region replace (same region id ${regionId}, window marker survived — no reload)`,
    `observed marker=${JSON.stringify(state1.marker)} region=${JSON.stringify(state1.region)} (was ${JSON.stringify(regionId)}) — expected the same region id and the window marker preserved`);
  check(area, updates.length >= 1 && redirects.length === 0,
    `the navigate answer was an update frame (${updates.length}), not a redirect`,
    `observed ${updates.length} update frame(s) and ${redirects.length} redirect frame(s) — expected an update and no redirect`);

  // navigate back to the full fixture, then route a control on the new page.
  await page.evaluate(() => {
    document.getElementById("contract-nav").setAttribute("href", "/behaviour");
  });
  sent.length = 0;
  received.length = 0;
  await page.locator("#contract-nav").click({ timeout: 8000 });
  const back = await page.waitForFunction(() => location.pathname === "/behaviour" && location.search === ""
    && !!document.querySelector('[data-testid="patch"]')
    && (document.querySelector("h1")?.textContent || "").trim() === "Behavior fixture", null, { timeout: 7000 })
    .then(() => true).catch(() => false);
  const state2 = await page.evaluate(() => ({
    path: location.pathname + location.search,
    patch: !!document.querySelector('[data-testid="patch"]'),
    heading: (document.querySelector("h1") || {}).textContent || null,
    marker: window.__navMarker,
    rows: document.querySelectorAll(".fx-item").length,
  }));
  check(area, back && state2.patch && state2.marker === "kept",
    `navigating back swaps the full fixture in place (${state2.path}, "${String(state2.heading).trim()}", ${state2.rows} feed rows, marker kept)`,
    `after navigating back observed ${JSON.stringify(state2)} — expected the behaviour fixture with the marker kept`);
  const rowsBeforePost = state2.rows;
  await page.locator('[data-testid="patch"]').click({ timeout: 8000 });
  const grew = await page.waitForFunction((before) => document.querySelectorAll(".fx-item").length > before, rowsBeforePost, { timeout: 6000 })
    .then(() => true).catch(() => false);
  const rowsAfterPost = await page.evaluate(() => document.querySelectorAll(".fx-item").length);
  const tokenErrors = received.map(parseFrame).filter((frame) => frame && frame.type === "error" && frame.code === "token");
  check(area, grew && rowsAfterPost > rowsBeforePost,
    `a control on the navigated page routes: Grow feed grew ${rowsBeforePost} -> ${rowsAfterPost} rows after two navigates`,
    `the post-navigate Grow feed click did not route (rows ${rowsBeforePost} -> ${rowsAfterPost}) — registrations were lost across navigate`);
  check(area, tokenErrors.length === 0,
    "no token-rejection frame came back after the navigate",
    `observed token error frame(s): ${JSON.stringify(tokenErrors)}`);
  check(area, pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 9 — wrapper-id guard
// ---------------------------------------------------------------------------

async function areaWrapperId(stubContext) {
  const area = "wrapper-id";
  const { page, record } = await openStubPage(stubContext, "wrapper");
  await clearFrames(page);
  await page.locator("#btn").click();
  await poll(page, () => ({ ok: window.__frames.some((frame) => frame.type === "event" && frame.event === "click") }));
  const first = (await framesOf(page)).filter((frame) => frame.type === "event" && frame.event === "click");
  check(area, first.length === 1 && first[0].component === "btn-a",
    "the pre-patch control routes (click on btn-a)",
    `observed pre-patch click frames ${JSON.stringify(first)} — expected one click for btn-a`);
  // a replacement whose root id disagrees with the patch target: the patcher re-stamps the id.
  await deliver(page, {
    type: "update",
    fragments: [{
      id: "wrap",
      html: '<div id="wrong-root" data-component-id="comp-a"><button id="btn2" type="button" data-component-id="btn-b" data-event="click">Click B</button><p id="wrap-echo">v2</p></div>',
    }],
  });
  const after = await poll(page, () => {
    const target = document.getElementById("wrap");
    const echo = document.getElementById("wrap-echo");
    const observed = {
      target: !!target,
      targetId: target ? target.id : null,
      wrongRoot: !!document.getElementById("wrong-root"),
      anchor: target ? target.getAttribute("data-component-id") : null,
      echo: echo ? echo.textContent : null,
    };
    return { ok: observed.target && observed.targetId === "wrap" && !observed.wrongRoot && observed.echo === "v2", ...observed };
  });
  check(area, after.target && after.targetId === "wrap" && !after.wrongRoot,
    "the replacement root was re-stamped to the wrapper id (#wrap) and the wrong id is absent",
    `observed ${JSON.stringify(after)} — expected #wrap present, #wrong-root absent, #wrap id "wrap"`);
  check(area, after.anchor === "comp-a" && after.echo === "v2",
    `the wrapper's routing anchor survived and the replacement applied (echo "${after.echo}")`,
    `observed anchor=${JSON.stringify(after.anchor)} echo=${JSON.stringify(after.echo)} — expected "comp-a" and "v2"`);
  await clearFrames(page);
  await page.locator("#btn2").click();
  await poll(page, () => ({ ok: window.__frames.some((frame) => frame.type === "event" && frame.event === "click") }));
  const second = (await framesOf(page)).filter((frame) => frame.type === "event" && frame.event === "click");
  check(area, second.length === 1 && second[0].component === "btn-b",
    "a control inside the replaced fragment still routes after the patch (click on btn-b)",
    `observed post-patch click frames ${JSON.stringify(second)} — expected one click for btn-b`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 10 — island 404 settle (the real smoke page's never-built island)
// ---------------------------------------------------------------------------

const areaIsland404 = (browser) => withRealContext(browser, areaIsland404Page);

async function areaIsland404Page(realContext) {
  const area = "island-404";
  const page = await realContext.newPage();
  const record = trackPage(page);
  await page.addInitScript(() => {
    window.__unhandled = [];
    window.addEventListener("unhandledrejection", (event) => {
      window.__unhandled.push(String((event.reason && event.reason.message) || event.reason));
    });
  });
  await page.goto(BASE + "/", { waitUntil: "load" });
  const settled = await page.waitForFunction(() => {
    const region = document.querySelector('[data-webui-island="never-built"]');
    return !!region && region.getAttribute("data-webui-island-state") === "unmapped";
  }, null, { timeout: 10000 }).then(() => true).catch(() => false);
  await page.waitForFunction(() => {
    const counter = document.querySelector('[data-webui-island="counter"]');
    return !!counter && counter.getAttribute("data-webui-island-state") === "mounted";
  }, null, { timeout: 8000 }).catch(() => {});
  const networkIdle = await page.waitForLoadState("networkidle", { timeout: 8000 }).then(() => true).catch(() => false);
  const state = await page.evaluate(() => {
    const region = document.querySelector('[data-webui-island="never-built"]');
    const counter = document.querySelector('[data-webui-island="counter"]');
    return {
      found: !!region,
      islandState: region ? region.getAttribute("data-webui-island-state") : null,
      args: region ? region.getAttribute("data-webui-args") : null,
      connected: region ? region.isConnected : false,
      counter: counter ? counter.getAttribute("data-webui-island-state") : null,
      ready: document.readyState,
      unhandled: window.__unhandled.slice(),
    };
  });
  const missing = record.responses.filter((response) => response.url.includes("webui-never-built.wasm"));
  const status404 = missing.some((response) => response.status === 404);
  const warnings = record.consoleWarnings.filter((warning) => warning.includes("never-built"));
  // the sibling-island mount assertion needs the built counter artifact
  // (`.build/out/Products/Release-webassembly-wasm32/`, gitignored): on a clean
  // tree the smoke bundle 404s and the counter region takes its documented
  // "unmapped" degrade — an environmental gap, not a pass, so it is a SKIP with
  // the artifact present/absent state asserted in both directions.
  const counterArtifact = record.responses.filter((response) =>
    /\/__assets\/webui-(?:counter|smoke)[.-]/i.test(response.url));
  const counterArtifactPresent = counterArtifact.some((response) => response.status === 200);
  check(area, status404,
    `the never-built island artifact was requested and answered 404 (${missing.map((response) => response.status).join(",")})`,
    `observed never-built responses ${JSON.stringify(missing)} — expected a 404 for /__assets/webui-never-built.wasm`);
  check(area, settled && state.islandState === "unmapped",
    'the island settled to the documented degrade state (data-webui-island-state="unmapped") without hanging',
    `observed island state ${JSON.stringify(state.islandState)} (settled=${settled}) — expected "unmapped" after the 404`);
  check(area, warnings.some((warning) => warning.includes("unavailable") && warning.includes("island fetch 404")),
    "the engine logged the documented degrade warning: island never-built unavailable (island fetch 404)",
    `observed never-built warnings ${JSON.stringify(warnings)} — expected "island never-built unavailable (island fetch 404)"`);
  check(area, state.connected && state.args === "{}",
    'the server-rendered region stays in the DOM intact (connected, data-webui-args="{}")',
    `observed connected=${state.connected} args=${JSON.stringify(state.args)} — expected the region intact`);
  check(area, networkIdle && state.ready === "complete",
    "the page reached networkidle/complete — no hung request after the 404",
    `observed networkIdle=${networkIdle} readyState=${JSON.stringify(state.ready)} — expected networkidle and complete`);
  if (counterArtifactPresent) {
    check(area, state.counter === "mounted",
      'the other islands on the page still mounted (counter state "mounted")',
      `observed counter island state ${JSON.stringify(state.counter)} — expected "mounted" (the 404 settle must not break sibling islands)`);
  } else if (state.counter === "unmapped") {
    skipWithReason(area, 'the sibling-island mount check needs the built counter artifact (run `plugin wasm-island --all`); the absent artifact degraded the sibling counter to "unmapped" as documented');
  } else {
    bad(area, `observed counter island state ${JSON.stringify(state.counter)} — expected "mounted" (counter artifact present) or the documented "unmapped" degrade (artifact absent)`);
  }
  check(area, record.pageErrors.length === 0 && state.unhandled.length === 0,
    "zero uncaught pageerror and zero unhandledrejection",
    `observed pageErrors=${JSON.stringify(record.pageErrors)} unhandled=${JSON.stringify(state.unhandled)}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// area 11 — feature-shard gating
// ---------------------------------------------------------------------------

const areaShardGating = (browser) => withRealContext(browser, areaShardGatingPage);

async function areaShardGatingPage(realContext) {
  const area = "shard-gating";

  // (a) a core-only page: no shard script, no client-shard bytes, no island bytes.
  const corePage = await realContext.newPage();
  const coreRecord = trackPage(corePage);
  await corePage.route(/\/__contract\/core-only/, (route) => route.fulfill({
    status: 200,
    contentType: "text/html; charset=utf-8",
    body: FIXTURES["/__contract/core-only"],
  }));
  await corePage.goto(BASE + "/__contract/core-only", { waitUntil: "load" });
  await waitForEngine(corePage);
  await corePage.waitForTimeout(600);
  const coreDom = await corePage.evaluate(() => ({
    booted: !!(window.WebUIEngine && window.WebUIEngine._getInstance()),
    shardScripts: document.querySelectorAll("script[data-webui-client]").length,
    clientScripts: Array.from(document.scripts).filter((script) => /\/__assets\/client\./.test(script.src || "")).length,
  }));
  const coreShardHits = coreRecord.responses.filter((response) => /\/__assets\/client\.[^/]*\.js/.test(response.url));
  const coreWasmHits = coreRecord.responses.filter((response) => /\.wasm(\?|$)/.test(response.url));
  const coreExtHits = coreRecord.requests.filter((url) => url.includes("/ui/webui-engine-ext.js"));
  check(area, coreShardHits.length === 0 && coreDom.shardScripts === 0 && coreDom.clientScripts === 0,
    "a core-only page fetched 0 client-shard bytes (0 /__assets/client.* requests, 0 data-webui-client scripts)",
    `core-only page observed shard responses ${JSON.stringify(coreShardHits)}, data-webui-client scripts ${coreDom.shardScripts}, client scripts ${coreDom.clientScripts} — expected zero`);
  check(area, coreWasmHits.length === 0,
    "the core-only page fetched 0 island (.wasm) bytes",
    `core-only page observed wasm responses ${JSON.stringify(coreWasmHits)} — expected zero`);
  check(area, coreExtHits.length === 0 && coreDom.booted,
    "the core-only page booted the real engine with zero /ui/webui-engine-ext.js requests",
    `core-only page observed ext requests ${JSON.stringify(coreExtHits)}, booted=${coreDom.booted} — expected the engine booted with no ext request`);
  await corePage.close();

  // (b) the feature page /behaviour: exactly one 200 shard carrying the seven declared modules.
  const featurePage = await realContext.newPage();
  const featureRecord = trackPage(featurePage);
  const shardResponses = [];
  featurePage.on("response", (response) => {
    if (/\/__assets\/client\.[0-9a-f]{8}\.js$/.test(response.url())) shardResponses.push(response);
  });
  await featurePage.goto(BASE + "/behaviour", { waitUntil: "load" });
  await waitForEngine(featurePage);
  await featurePage.waitForTimeout(800);
  const featureDom = await featurePage.evaluate(() => ({
    shardScripts: Array.from(document.querySelectorAll("script[data-webui-client]")).map((script) => script.getAttribute("src")),
    extInstalled: typeof window.WebUIEngineExt,
    modules: Object.keys(window.WebUIEngineExtModules || {}).sort(),
  }));
  const extFeatureHits = featureRecord.requests.filter((url) => url.includes("/ui/webui-engine-ext.js"));
  let shardBytes = 0;
  let shardModules = [];
  let tagMatches = false;
  const shardUrl = shardResponses.length === 1 ? shardResponses[0].url() : "";
  if (shardResponses.length === 1 && shardResponses[0].status() === 200) {
    try {
      const body = await shardResponses[0].body();
      const text = body.toString("utf8");
      shardBytes = body.length;
      shardModules = [...new Set([...text.matchAll(/window\.WebUIEngineExtModules\["([^"]+)"\]=function\(host\)/g)].map((match) => match[1]))].sort();
      const tag = shardUrl.slice(shardUrl.lastIndexOf(".") - 8, shardUrl.lastIndexOf("."));
      tagMatches = createHash("sha256").update(body).digest("hex").slice(0, 8) === tag;
    } catch (error) {
      bad(area, `the /behaviour shard body could not be read: ${error.message}`);
    }
  }
  check(area, shardResponses.length === 1 && shardResponses[0].status() === 200 && shardBytes > 0,
    `the feature page /behaviour linked exactly one client shard (${shardUrl}, 200, ${shardBytes} B)`,
    `observed ${shardResponses.length} shard response(s) ${JSON.stringify(shardResponses.map((response) => [response.status(), response.url()]))} (${shardBytes} B) — expected exactly one 200 /__assets/client.<tag>.js`);
  check(area, tagMatches,
    "the shard url tag is the first 8 hex of sha256 over its bytes (content-addressed)",
    `the shard url tag does not match the sha256 prefix of its ${shardBytes} B body (url ${JSON.stringify(shardUrl)})`);
  check(area, JSON.stringify(shardModules) === JSON.stringify(BEHAVIOUR_SHARD_MODULES),
    `the shard carries the 5 declared modules (${shardModules.join(", ")})`,
    `observed shard modules ${JSON.stringify(shardModules)} — expected ${JSON.stringify(BEHAVIOUR_SHARD_MODULES)}`);
  check(area, extFeatureHits.length === 0 && featureDom.shardScripts.length === 1,
    "the feature page requested /ui/webui-engine-ext.js zero times and links one data-webui-client script",
    `observed ext requests ${JSON.stringify(extFeatureHits)}, data-webui-client scripts ${JSON.stringify(featureDom.shardScripts)} — expected zero ext requests and one shard script`);
  check(area, featureDom.extInstalled === "object" && JSON.stringify(featureDom.modules) === JSON.stringify(BEHAVIOUR_SHARD_MODULES),
    "the shard installed at boot (window.WebUIEngineExt is live and all 5 modules registered)",
    `observed WebUIEngineExt=${featureDom.extInstalled} modules=${JSON.stringify(featureDom.modules)} — expected the installer and the 5 modules`);
  check(area, featureRecord.pageErrors.length === 0, "no uncaught page errors on either page",
    `observed feature page errors: ${featureRecord.pageErrors.join(" | ")}`);
  await featurePage.close();
}

// ---------------------------------------------------------------------------
// area 12 — multi-event data-events + opt-in drop passthrough
// ---------------------------------------------------------------------------

async function areaMultiEvent(stubContext) {
  const area = "multi-event";
  const { page, record } = await openStubPage(stubContext, "multi");
  await clearFrames(page);
  await page.locator("#multi-btn").click();
  await page.locator("#multi-input").focus();
  await page.keyboard.type("ab", { delay: 20 });
  await page.waitForTimeout(550);
  const frames = await framesOf(page);
  const clicks = frames.filter((frame) => frame.type === "event" && frame.event === "click" && frame.component === "multi-comp");
  const inputs = frames.filter((frame) => frame.type === "event" && frame.event === "input" && frame.component === "multi-comp");
  check(area, clicks.length === 1 && clicks[0].data && clicks[0].data.targetId === "multi-btn",
    'a data-events="click,input" container received the click (targetId multi-btn)',
    `observed click frames for multi-comp: ${JSON.stringify(clicks)} — expected one click with targetId "multi-btn"`);
  check(area, inputs.length === 1 && inputs[0].data && inputs[0].data.value === "ab",
    'the same container received the debounced input (value "ab")',
    `observed input frames for multi-comp: ${JSON.stringify(inputs)} — expected one with value "ab"`);

  // opt-in drop passthrough: a drop on a nested component whose own spec declines drop routes
  // to the ancestor component carrying data-drop-passthrough; without it the drop goes nowhere.
  const drop = await page.evaluate(() => {
    const dispatchDrop = (id) => {
      const before = window.__frames.length;
      const target = document.getElementById(id);
      const event = new Event("drop", { bubbles: true, cancelable: true });
      let transfer = null;
      try {
        transfer = new DataTransfer();
      } catch (error) {
        transfer = null;
      }
      Object.defineProperty(event, "dataTransfer", { value: transfer, configurable: true });
      target.dispatchEvent(event);
      return window.__frames.slice(before).filter((frame) => frame.type === "event" && frame.event === "drop");
    };
    return { passthrough: dispatchDrop("inner"), blocked: dispatchDrop("inner2") };
  });
  check(area, drop.passthrough.length === 1 && drop.passthrough[0].component === "outer-comp",
    "a drop on a nested component routed to the data-drop-passthrough container (outer-comp)",
    `observed drop frames on #inner: ${JSON.stringify(drop.passthrough)} — expected one drop for outer-comp`);
  check(area, drop.blocked.length === 0,
    "without the opt-in the same drop on a nested component sends no frame",
    `observed drop frames on #inner2: ${JSON.stringify(drop.blocked)} — expected zero (no data-drop-passthrough ancestor)`);
  check(area, record.pageErrors.length === 0, "no uncaught page errors", `observed page errors: ${record.pageErrors.join(" | ")}`);
  await page.close();
}

// ---------------------------------------------------------------------------
// main: precondition, server, browser, contexts, the twelve areas, teardown
// ---------------------------------------------------------------------------

console.log(`=== engine contract probe: ${ENGINE} ===`);

const launcher = ENGINE === "webkit" ? webkit : ENGINE === "chromium" ? chromium : null;
if (!launcher) {
  bad("boot", `unknown BROWSER=${JSON.stringify(ENGINE)} — expected "chromium" or "webkit"`);
  console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
  process.exit(1);
}

if (await somethingServing()) {
  bad("boot", `probe precondition: something is already serving :${PORT} — a stale server would invalidate this probe; kill it and re-run`);
  console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
  process.exit(1);
}

const binPath = await smokeServerBinary();
if (!binPath) {
  bad("boot", "the WebUISmokeTest binary could not be located or built (run `swift build --build-tests` first)");
  console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
  process.exit(1);
}

const nonce = randomUUID();
process.on("exit", () => {
  if (server && server.exitCode === null) {
    try {
      server.kill("SIGKILL");
    } catch (error) {
      // already gone
    }
  }
});
server = spawn(binPath, ["--port", String(PORT)], {
  cwd: ROOT,
  stdio: ["ignore", "ignore", "ignore"],
  env: { ...process.env, WEBUI_SMOKE_NONCE: nonce },
});
const ready = await waitForServer(BASE, nonce);
if (!ready) {
  bad("boot", `server did not become ready with the probe's own identity on :${PORT} (kill any WebUISmokeTest holding :${PORT} and re-run)`);
  await stopServer();
  console.log(`\n=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
  process.exit(1);
}
ok("boot", `server ready on :${PORT} (nonce-matched child)`);

let browser = null;
let stubContext = null;
try {
  browser = await launcher.launch();
  console.log(`  engine: ${ENGINE} ${browser.version()}`);
  stubContext = await browser.newContext({ viewport: { width: 1200, height: 800 } });
  await stubContext.addInitScript(FAKE_SOCKET);

  const areas = [
    ["input-token", () => areaInputToken(browser)],
    ["file-restore", () => areaFileRestore(stubContext)],
    ["checkbox", () => areaCheckbox(stubContext)],
    ["dark-mode", () => areaDarkMode(stubContext)],
    ["follow-reverse", () => areaFollowReverse(stubContext)],
    ["modal", () => areaModal(stubContext)],
    ["keymap", () => areaKeymap(stubContext)],
    ["navigate", () => areaNavigate(browser)],
    ["wrapper-id", () => areaWrapperId(stubContext)],
    ["island-404", () => areaIsland404(browser)],
    ["shard-gating", () => areaShardGating(browser)],
    ["multi-event", () => areaMultiEvent(stubContext)],
  ];
  for (const [area, runArea] of areas) {
    try {
      await runArea();
    } catch (error) {
      bad(area, `threw: ${error && error.stack ? error.stack.split("\n")[0] : error}`);
    }
  }
} catch (error) {
  bad("boot", `probe harness failed: ${error && error.stack ? error.stack.split("\n")[0] : error}`);
} finally {
  if (browser) await browser.close().catch(() => {});
  await stopServer();
}

console.log("");
console.log(`=== summary: ${pass} passed, ${fail} failed${skip > 0 ? `, ${skip} skipped` : ""} ===`);
for (const [area, counts] of perArea) {
  console.log(`  area ${area}: ${counts.pass} pass, ${counts.fail} fail`);
}
console.log(fail === 0 ? `ENGINE CONTRACT PROBE PASS (${ENGINE})` : `ENGINE CONTRACT PROBE FAIL (${ENGINE})`);
process.exitCode = fail === 0 ? 0 : 1;
