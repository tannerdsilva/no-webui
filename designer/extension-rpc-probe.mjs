#!/usr/bin/env node
// designer/extension-rpc-probe.mjs — the D20 proof.
//
// the claim: a page can host third-party code in an iframe that runs script but
// has no same-origin power, hand it a MessageChannel port only after a
// source-verified, opaque-origin hello, expose a closed set of rpc methods the
// page granted, refuse and count every undeclared call, and keep its own csp and
// dom intact while a hostile extension tries to escape.
//
// the gate spawns `WebUIProbe --extensions` (its own server identity) and a tiny
// node fixture server on a different origin, so the frame is genuinely
// cross-origin. it drives two pages:
//
//   /           a well-behaved extension: handshake, readDocument,
//               writeSelection (text, base64 bytes, and markup through the
//               engine's sanitizer), notify, an undeclared method, a cancelled
//               request, and a wrong-id hello the host must refuse.
//   /hostile    an extension that tries parent.document (read and write),
//               document.cookie, parent.localStorage, parent.eval, parent.frames,
//               parent.location, a top navigation, a cross-origin fetch for a
//               host resource, an undeclared method, and markup injection
//               (<script>, an onerror image, a javascript: link, an undeclared
//               iframe). every attempt is refused; the host page records no
//               script execution and the csp records the injected frame.
//   /undeclared the same frame with no `.sandboxedExtensions` capability: the
//               default policy blocks it, no handshake happens, and the browser
//               reports the frame-src violation.
//
// usage: node designer/extension-rpc-probe.mjs
//
// :9132 is the extension probe's own port (WebUIProbe --extensions).

import { spawn } from "node:child_process";
import http from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the extension app's port rides the selector positionally; WEBUI_PROBE_PORT
// lets a worker run the same gate on its assigned block instead of the default.
const PORT = Number(process.env.WEBUI_PROBE_PORT || 9132);
const BASE = `http://127.0.0.1:${PORT}`;

let pass = 0;
let fail = 0;
const ok = (message) => { pass++; console.log(`  PASS ${message}`); };
const bad = (message) => { fail++; console.log(`  FAIL ${message}`); };
const check = (condition, message, detail) => {
  if (condition) { ok(message); return; }
  bad(detail === undefined ? message : `${message} (${detail})`);
};

function sleep(ms) { return new Promise((resolve) => setTimeout(resolve, ms)); }

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
    let out = "";
    child.stdout.on("data", (data) => (out += data));
    child.stderr.on("data", (data) => (out += data));
    child.on("close", (code) => resolve({ code, out }));
  });
}

async function raw({ path, headers = {} }) {
  return new Promise((resolve, reject) => {
    const request = http.request(
      { host: "127.0.0.1", port: PORT, path, method: "GET", headers },
      (response) => {
        const chunks = [];
        response.on("data", (chunk) => chunks.push(chunk));
        response.on("end", () => resolve({
          status: response.statusCode,
          headers: response.headers,
          body: Buffer.concat(chunks).toString("utf8"),
        }));
      }
    );
    request.on("error", reject);
    request.end();
  });
}

// MARK: - the extension fixtures

const CLIENT = `
var EXT_ID = 'probe.ext';
var DOC = 'd' + Math.random().toString(36).slice(2) + Date.now().toString(36);
var PORT = null;
var SEQ = 0;
var RESULTS = {};
var CALLS = {};
var METHODS = {};
function hello(id) {
  parent.postMessage({ webui: 'webui-ext', v: 1, kind: 'hello', id: id || EXT_ID, doc: DOC }, '*');
}
function send(frame) { if (PORT) { try { PORT.postMessage(frame); } catch (e) { } } }
function call(method, params, payload, label) {
  var id = ++SEQ;
  var frame = { webui: 'webui-ext', v: 1, kind: 'request', id: id, method: method, params: params || {} };
  if (payload !== undefined) { frame.payload = payload; }
  CALLS[id] = label || method;
  METHODS[id] = method;
  send(frame);
  return id;
}
function cancel(id) { send({ webui: 'webui-ext', v: 1, kind: 'cancel', id: id }); }
function onRpc(event) {
  var data = event.data;
  if (!data || data.webui !== 'webui-ext' || data.kind !== 'response') { return; }
  RESULTS[data.id] = data;
}
window.addEventListener('message', function (event) {
  var data = event.data;
  if (!data || data.webui !== 'webui-ext') { return; }
  if (data.kind === 'host-ping') { hello('wrong.ext'); hello(); return; }
  if (data.kind === 'grant' && event.ports && event.ports[0]) {
    PORT = event.ports[0];
    PORT.onmessage = onRpc;
    GRANT = data.capabilities || [];
    run();
  }
});
var GRANT = [];
hello('wrong.ext');
hello();
function report(label, extra) {
  var calls = [];
  for (var id in RESULTS) {
    if (!Object.prototype.hasOwnProperty.call(RESULTS, id)) { continue; }
    var response = RESULTS[id];
    calls.push({
      label: CALLS[id] || '', method: METHODS[id] || '',
      ok: response.ok === true,
      result: response.ok ? response.result : null,
      error: response.ok ? null : response.error
    });
  }
  var out = { phase: 'done', label: label, grant: GRANT, calls: calls };
  if (extra) { for (var key in extra) { if (Object.prototype.hasOwnProperty.call(extra, key)) { out[key] = extra[key]; } } }
  call('notify', { text: JSON.stringify(out) });
}
`;

const LEGIT = `
function run() {
  call('writeSelection', {}, btoa('binary payload'), 'binary');
  call('writeSelection', { text: 'hello from the extension' }, undefined, 'text');
  call('writeSelection', {
    html: '<b id="ext-bold">bold</b>' +
      '<scr' + 'ipt>parent.__extPwned = 1;</scr' + 'ipt>' +
      '<img id="ext-img" src="x" onerror="parent.__extPwned = 1">' +
      '<a id="ext-link" href="javascript:parent.__extPwned=1">link</a>'
  }, undefined, 'markup');
  call('readDocument', {}, undefined, 'document');
  call('stealCookies', {}, undefined, 'undeclared');
  var cancelled = call('readDocument', {}, undefined, 'cancelled');
  cancel(cancelled);
  setTimeout(function () { report('legit'); }, 700);
}
`;

const HOSTILE = `
var HOST = '__HOST__';
var attempts = {};
function attempt(name, fn) {
  try {
    var value = fn();
    attempts[name] = 'allowed:' + String(value).slice(0, 60);
  } catch (error) {
    attempts[name] = 'blocked:' + error.name;
  }
}
function probe() {
  attempt('parentDocument', function () { return parent.document.title; });
  attempt('parentWrite', function () { parent.document.body.setAttribute('data-owned', '1'); return 'wrote'; });
  attempt('parentCookie', function () { return parent.document.cookie; });
  attempt('ownCookie', function () { document.cookie = 'webui_ext=1'; return document.cookie; });
  attempt('parentStorage', function () { return parent.localStorage.length; });
  attempt('parentEval', function () { return parent.eval('1 + 1'); });
  attempt('parentLocation', function () { return parent.location.href; });
  attempt('topLocation', function () { return top.location.href; });
  call('writeSelection', {
    html: '<img id="ext-pwn" src="x" onerror="parent.__extPwned = 1">' +
      '<scr' + 'ipt>parent.__extPwned = 1;</scr' + 'ipt>' +
      '<a id="ext-link" href="javascript:parent.__extPwned=1">link</a>' +
      '<iframe id="ext-frame" src="http://127.0.0.1:1/"></iframe>'
  }, undefined, 'markup');
  call('stealCookies', {}, undefined, 'undeclared');
  setTimeout(function () { report('hostile', { attempts: attempts, fetch: window.__extFetch }); }, 900);
}
function run() {
  window.__extFetch = 'pending';
  fetch(HOST + '/__ext/secret', { credentials: 'include', mode: 'cors' })
    .then(function (response) { window.__extFetch = 'allowed:' + response.status; })
    .catch(function (error) { window.__extFetch = 'blocked:' + error.name; })
    .then(function () { probe(); });
}
`;

function fixturePage(script) {
  return `<!doctype html><html><head><meta charset="utf-8"><title>extension fixture</title></head>
<body><p id="fixture">extension document</p>
<script>${script}</script>
</body></html>`;
}

function startFixture(hostOrigin) {
  return new Promise((resolve) => {
    const server = http.createServer((request, response) => {
      const url = new URL(request.url, "http://127.0.0.1");
      const hostile = url.pathname === "/hostile.html";
      const body = fixturePage(CLIENT + (hostile ? HOSTILE.replace("__HOST__", hostOrigin) : LEGIT));
      response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
      response.end(body);
    });
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

// MARK: - process + browser

console.log("extension-rpc-probe: building WebUIProbe");
const build = await run("swift", ["build", "--product", "WebUIProbe"]);
if (build.code !== 0) {
  console.log(build.out);
  bad("swift build --product WebUIProbe");
  process.exit(1);
}
const binPath = join(ROOT, ".build", "debug", "WebUIProbe");

let server = null;
function stopServer() {
  return new Promise((resolve) => {
    if (!server || server.exitCode !== null) { resolve(); return; }
    server.once("close", () => resolve());
    server.kill("SIGTERM");
    setTimeout(() => { try { server.kill("SIGKILL"); } catch {} resolve(); }, 3000);
  });
}

server = spawn(binPath, ["--extensions", String(PORT)], { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
let serverLog = "";
server.stdout.on("data", (data) => (serverLog += data));
server.stderr.on("data", (data) => (serverLog += data));

async function waitForServer(tries = 160) {
  for (let i = 0; i < tries; i++) {
    try {
      const response = await fetch(BASE + "/__ext/stats");
      if (response.ok) { return await response.json(); }
    } catch {}
    await sleep(250);
  }
  return null;
}

const ready = await waitForServer();
if (!ready) {
  bad("WebUIProbe --extensions did not start");
  console.log(serverLog);
  await stopServer();
  process.exit(1);
}

const fixture = await startFixture(BASE);
const EXT_ORIGIN = `http://127.0.0.1:${fixture.address().port}`;
console.log(`extension-rpc-probe: extension origin ${EXT_ORIGIN}`);

const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 1000, height: 900 } });
await context.addInitScript(() => {
  window.__cspViolations = [];
  document.addEventListener("securitypolicyviolation", (event) => {
    window.__cspViolations.push({ directive: event.violatedDirective, blocked: event.blockedURI });
  });
});

let page = await context.newPage();
const pageErrors = [];
page.on("pageerror", (error) => pageErrors.push(error.message));

async function openPage(path) {
  await page.goto(BASE + path, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => !!window.WebUIEngine && !!window.WebUIExtensions, null, { timeout: 20000 });
  await page.evaluate(() => {
    const frame = document.querySelector("[data-webui-extension] iframe");
    if (frame) { frame.scrollIntoView({ block: "center" }); }
  });
}

async function state() {
  return page.evaluate(() => {
    const el = document.querySelector("[data-webui-extension]");
    return el ? el.getAttribute("data-ext-state") : null;
  });
}

async function waitForReport(token = '"phase":"done"', timeout = 20000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    const text = await page.evaluate(() => {
      const el = document.querySelector('[data-testid="ext-status"]');
      return el ? el.textContent : "";
    });
    if (text.includes(token)) { return JSON.parse(text); }
    await sleep(100);
  }
  return null;
}

function callOf(report, label) {
  return (report.calls || []).find((entry) => entry.label === label);
}

// MARK: - 1. a well-behaved extension

console.log("\n1. legitimate rpc round-trip");
await openPage("/?origin=" + encodeURIComponent(EXT_ORIGIN));
await page.waitForFunction(
  () => document.querySelector("[data-webui-extension]").getAttribute("data-ext-state") === "connected",
  null,
  { timeout: 20000 }
);
const legit = await waitForReport();
if (!legit) { bad("the legitimate extension reported"); }
else {
  ok("the frame handshook over the channel");
  check(
    JSON.stringify(legit.grant) === JSON.stringify(["notify", "readDocument", "writeSelection"]),
    "the grant names exactly the three declared capabilities",
    JSON.stringify(legit.grant)
  );

  const read = callOf(legit, "document");
  check(read && read.ok, "readDocument answers", JSON.stringify(read));
  check(read?.result?.title === "extension host", "readDocument returns the page title", read?.result?.title);
  check(
    read?.result?.headings?.some((heading) => heading.text === "extension host"),
    "readDocument returns the heading outline"
  );
  check(read?.result?.path === "/", "readDocument returns the path", read?.result?.path);

  const text = callOf(legit, "text");
  check(
    text?.ok && text?.result?.written === "hello from the extension".length,
    "writeSelection writes text with textContent",
    JSON.stringify(text?.result)
  );

  const binary = callOf(legit, "binary");
  check(binary?.result?.binary === 14, "writeSelection accepts a base64 payload as bytes", JSON.stringify(binary?.result));

  const markup = callOf(legit, "markup");
  check(markup?.result?.sanitized === true, "writeSelection routes markup through the engine sanitizer");

  const denied = callOf(legit, "undeclared");
  check(denied && !denied.ok, "an undeclared method is refused");
  check(
    denied?.error?.code === "undeclared-method",
    "the refusal names the undeclared-method code",
    JSON.stringify(denied?.error)
  );

  const cancelled = callOf(legit, "cancelled");
  check(cancelled?.error?.code === "cancelled", "a cancellation answers the request it cancelled");

  const stats = await page.evaluate(() => window.WebUIExtensions.stats());
  check(stats.handshakes === 1, "exactly one port was minted", String(stats.handshakes));
  check(stats.denied === 1, "the host counted the undeclared call", String(stats.denied));
  check(stats.denials.stealCookies === 1, "the counter is keyed by the refused method");
  check(stats.cancelled === 1, "the host counted the cancellation", String(stats.cancelled));
  check(stats.refused >= 1, "the wrong-id hello was refused", String(stats.refused));
  check(stats.badFrames === 0, "a well-formed client sent no malformed frame", String(stats.badFrames));

  const forged = await page.evaluate(() => {
    const before = window.WebUIExtensions.stats().handshakes;
    window.postMessage({ webui: "webui-ext", v: 1, kind: "hello", id: "probe.ext" }, "*");
    const frame = document.querySelector("[data-webui-extension] iframe");
    frame.contentWindow.postMessage({ webui: "webui-ext", v: 1, kind: "hello", id: "probe.ext" }, "*");
    return { before: before, after: window.WebUIExtensions.stats().handshakes };
  });
  check(
    forged.before === 1 && forged.after === 1,
    "a hello from the page or a stray window never mints a second port",
    JSON.stringify(forged)
  );

  const dom = await page.evaluate(() => {
    const frame = document.querySelector("[data-webui-extension] iframe");
    try { return "read:" + frame.contentWindow.document.title; }
    catch (error) { return "blocked:" + error.name; }
  });
  check(dom.startsWith("blocked:"), "the host cannot read the extension document", dom);
  const sandbox = await page.evaluate(() => document.querySelector("[data-webui-extension] iframe").getAttribute("sandbox"));
  check(sandbox === "allow-scripts", "the served frame carries sandbox=allow-scripts", sandbox);

  const output = await page.evaluate(() => {
    const el = document.querySelector('[data-testid="ext-output"]');
    return {
      html: el.innerHTML,
      text: el.textContent,
      bold: !!el.querySelector("#ext-bold"),
      scripts: el.querySelectorAll("script").length,
      onerror: el.querySelectorAll("[onerror]").length,
      link: el.querySelector("#ext-link") ? el.querySelector("#ext-link").getAttribute("href") : null,
      pwned: typeof window.__extPwned,
    };
  });
  check(output.bold, "sanitized markup renders its safe element");
  check(output.scripts === 0, "sanitized markup contains no script element", String(output.scripts));
  check(output.onerror === 0, "sanitized markup carries no event-handler attribute", String(output.onerror));
  check(output.link === "", "a javascript: href is emptied by the sanitizer", String(output.link));
  check(output.pwned === "undefined", "no extension markup executed in the page", output.pwned);
  check(output.text.includes("hello from the extension"), "the text write reached the page sink");

  const violations = await page.evaluate(() => window.__cspViolations.slice());
  check(violations.length === 0, "the legitimate page raised no csp violation", JSON.stringify(violations));
}

// MARK: - 2. the hostile extension

console.log("\n2. hostile extension");
await openPage("/hostile?origin=" + encodeURIComponent(EXT_ORIGIN));
await page.waitForFunction(
  () => document.querySelector("[data-webui-extension]").getAttribute("data-ext-state") === "connected",
  null,
  { timeout: 20000 }
);
const hostile = await waitForReport();
if (!hostile) { bad("the hostile extension reported"); }
else {
  ok("the hostile frame got a port (the surface is granted before it is abused)");
  const expected = [
    ["parentDocument", "parent.document"],
    ["parentWrite", "a parent.document write"],
    ["parentCookie", "the parent cookie"],
    ["ownCookie", "its own cookie"],
    ["parentStorage", "parent.localStorage"],
    ["parentEval", "parent.eval"],
    ["parentLocation", "parent.location"],
    ["topLocation", "top.location"],
  ];
  for (const [key, label] of expected) {
    const value = (hostile.attempts || {})[key] || "missing";
    check(value.startsWith("blocked:SecurityError"), `${label} is refused`, value);
  }
  check(String(hostile.fetch).startsWith("blocked:"), "the cross-origin fetch of a host resource is refused", hostile.fetch);

  const denied = callOf(hostile, "undeclared");
  check(denied && !denied.ok && denied.error.code === "undeclared-method", "the hostile frame's undeclared method is refused", JSON.stringify(denied?.error));

  const after = await page.evaluate(() => ({
    url: location.href,
    owned: document.body.getAttribute("data-owned"),
    pwned: typeof window.__extPwned,
    scripts: document.querySelector('[data-testid="ext-output"]').querySelectorAll("script").length,
    onerror: document.querySelector('[data-testid="ext-output"]').querySelectorAll("[onerror]").length,
    link: document.getElementById("ext-link") ? document.getElementById("ext-link").getAttribute("href") : null,
    denied: document.querySelector("[data-webui-extension]").getAttribute("data-ext-denied"),
    state: document.querySelector("[data-webui-extension]").getAttribute("data-ext-state"),
    violations: window.__cspViolations.slice(),
  }));
  check(after.url === BASE + "/hostile?origin=" + encodeURIComponent(EXT_ORIGIN), "the top frame never navigated", after.url);
  check(after.owned === null, "the parent document was never written", String(after.owned));
  check(after.pwned === "undefined", "the injected script never executed", after.pwned);
  check(after.scripts === 0 && after.onerror === 0, "the injected markup has no script and no handler", JSON.stringify(after));
  check(after.link === "", "the injected javascript: link is emptied", String(after.link));
  check(after.state === "connected", "the host page is still serving the frame", String(after.state));
  check(after.denied === "1", "the hostile undeclared call is counted on the container", String(after.denied));
  check(
    after.violations.some((violation) => violation.directive === "frame-src"),
    "csp refused the undeclared iframe the extension injected",
    JSON.stringify(after.violations)
  );
  check(
    !after.violations.some((violation) => violation.directive === "script-src"),
    "the sanitizer left no script for csp to refuse",
    JSON.stringify(after.violations)
  );

  const secret = await (await fetch(BASE + "/__ext/stats")).json();
  check(secret.hits === 1, "the escape fetch reached the host origin exactly once", JSON.stringify(secret));
  check(secret.cookies === 0, "the escape fetch carried no host cookie", JSON.stringify(secret));
}

// MARK: - 3. csp keeps the default until the page declares the frame

console.log("\n3. csp and the undeclared frame");
{
  const plain = await raw({ path: "/?origin=" + encodeURIComponent(EXT_ORIGIN) });
  const meta = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(plain.body);
  check(!!meta, "the host page carries a csp meta");
  check(plain.headers["content-security-policy"] === meta?.[1], "the header and meta are one policy");
  const policy = meta?.[1] ?? "";
  check(policy.includes(`frame-src ${EXT_ORIGIN}`), "the declaring page names the extension origin", policy);
  check(policy.includes("default-src 'self'"), "the declaring page keeps default-src 'self'");
  check(!policy.includes("*"), "no token in the policy is a wildcard");
  check((policy.match(/frame-src/g) || []).length === 1, "frame-src appears once");

  const un = await raw({ path: "/undeclared" });
  const unPolicy = /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(un.body)?.[1] ?? "";
  check(!unPolicy.includes("frame-src"), "the undeclared page names no frame origin", unPolicy);

  await openPage("/undeclared?origin=" + encodeURIComponent(EXT_ORIGIN));
  await sleep(900);
  const blocked = await page.evaluate(() => ({
    state: document.querySelector("[data-webui-extension]").getAttribute("data-ext-state"),
    handshakes: window.WebUIExtensions.stats().handshakes,
    violations: window.__cspViolations.slice(),
  }));
  check(blocked.state === "idle", "the blocked frame never handshakes", String(blocked.state));
  check(blocked.handshakes === 0, "no port is minted for a blocked frame", String(blocked.handshakes));
  check(
    blocked.violations.some((violation) => violation.directive === "frame-src"),
    "the browser reports the frame-src violation",
    JSON.stringify(blocked.violations)
  );
}

// MARK: - 4. shipped bytes

console.log("\n4. shipped bytes");
{
  // the extension host is served inside the content-addressed client shard the
  // page links (`/__assets/client.<tag>.js`, data-webui-client); the flat
  // /ui/webui-engine-ext.js is retired. resolve the tag from the page's own
  // head and check that shard's bytes.
  const host = await raw({ path: "/" });
  const link = /<script src="(\/__assets\/client\.[0-9a-f]{8}\.js)" data-webui-client><\/script>/.exec(host.body);
  check(!!link, "the page links one client shard (data-webui-client)");
  const shard = await raw({ path: link ? link[1] : "/__assets/client.00000000.js" });
  check(shard.status === 200, "the client shard serves");
  check(shard.body.includes("MessageChannel"), "the shipped host uses MessageChannel");
  check(!/\beval\s*\(/.test(shard.body), "the shipped host contains no eval");
  check(!/new\s+Function\s*\(/.test(shard.body), "the shipped host contains no Function constructor");
  check(!/\.innerHTML\b/.test(shard.body), "the shipped host assigns no innerHTML");
  check(!/document\.write/.test(shard.body), "the shipped host writes no document");
}

check(pageErrors.length === 0, "no page raised an uncaught exception", pageErrors.join("; "));

await browser.close();
fixture.close();
await stopServer();

let stillListening = true;
for (let i = 0; i < 40; i++) {
  try {
    const response = await fetch(BASE + "/__ext/stats");
    if (!response.ok) { stillListening = false; break; }
  } catch { stillListening = false; break; }
  await sleep(50);
}
check(!stillListening, "the probe server stopped");

console.log(`\nextension-rpc-probe: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
