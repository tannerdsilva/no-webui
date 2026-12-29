#!/usr/bin/env node
// designer/ios-resume-probe.mjs — the iOS resume / stale-token recovery gate (14.2.0).
//
// an iOS Safari tab that is backgrounded wakes up with a socket the OS may
// already have dropped, and a tab suspended past the idle grace (or across a
// deploy) comes back to a `/ws` that answers 403 forever. the 14.2.0 kernel
// listens for `visibilitychange` and `pageshow` and recovers: a dead socket
// dials at once instead of waiting out the backoff, a half-open socket is
// proved with a ping and a 4 s pong deadline, and two refused opens while the
// server is up (a `HEAD /ui/webui-kernel.js` below 500) reload the page once,
// on a 15 s sessionStorage cooldown.
//
// the probe is self-contained: a stdlib http server on `--port` (default 9420)
// serves the real `designer/assets/webui-kernel.js` beside a page whose
// `<meta name="webui-config">` names a fake socket, and a scripted `WebSocket`
// stands in for the network so each state (OPEN, dropped, refused) is driven
// deterministically. both WebKit and Chromium must show:
//
//   A. visibilitychange on a dropped socket dials immediately — a new socket
//      appears in well under the 500 ms backoff floor.
//   B. a half-open socket (OPEN, never answers) sends a ping on resume and is
//      replaced within 6 s, no sooner than the 4 s pong deadline.
//   C. two refused opens with `HEAD /ui/webui-kernel.js` answering 200 produce
//      exactly one page reload, with exactly one HEAD probe.
//   D. a second round of refusals inside the 15 s cooldown reloads nothing.
//
// usage: node designer/ios-resume-probe.mjs [--port 9420]   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = readFileSync(join(ROOT, "designer", "assets", "webui-kernel.js"));
const args = process.argv.slice(2);
const portFlag = args.indexOf("--port");

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const check = (name, condition, detail) => {
	if (condition) { ok(`${name}${detail ? " — " + detail : ""}`); }
	else { bad(`${name}${detail ? " — " + detail : ""}`); }
};
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// the scripted socket: `window.__wsMode` is 'manual' (the test drives open and
// close) or 'refuse' (every constructor closes without ever opening).
const FAKE_SOCKET = `(() => {
  window.__ws = { count: 0, sent: [], events: [] };
  function FakeWS(url) {
    this.url = url;
    this.readyState = 0;
    this.binaryType = "";
    this.onopen = null;
    this.onclose = null;
    this.onmessage = null;
    this.onerror = null;
    window.__ws.count += 1;
    this.index = window.__ws.count;
    window.__ws.last = this;
    window.__ws.events.push("construct:" + this.index);
    if (window.__wsMode === "refuse") {
      const self = this;
      setTimeout(function () {
        self.readyState = 3;
        window.__ws.events.push("refused:" + self.index);
        if (self.onclose) self.onclose({ code: 1006 });
      }, 5);
    }
  }
  FakeWS.CONNECTING = 0;
  FakeWS.OPEN = 1;
  FakeWS.CLOSING = 2;
  FakeWS.CLOSED = 3;
  FakeWS.prototype.send = function (payload) {
    window.__ws.sent.push(String(payload));
    window.__ws.events.push("send:" + String(payload).slice(0, 24));
  };
  FakeWS.prototype.close = function () {
    this.readyState = 3;
    if (this.onclose) this.onclose({ code: 1000 });
  };
  Object.defineProperty(window, "WebSocket", { value: FakeWS, writable: true, configurable: true });
  window.__open = function () {
    const socket = window.__ws.last;
    socket.readyState = 1;
    window.__ws.events.push("open:" + socket.index);
    if (socket.onopen) socket.onopen({});
  };
  window.__drop = function () {
    const socket = window.__ws.last;
    socket.readyState = 3;
    window.__ws.events.push("drop:" + socket.index);
    if (socket.onclose) socket.onclose({ code: 1006 });
  };
  window.__resume = function () {
    window.__ws.events.push("resume");
    document.dispatchEvent(new Event("visibilitychange"));
  };
})();`;

function pageHTML() {
	return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>ios resume probe</title>
<script>
  (function () {
    var params = new URLSearchParams(location.search);
    window.__wsMode = params.get("mode") || "manual";
    var cfg = {
      wsUrl: "ws://probe.invalid/ws",
      wsReconnect: true,
      wsMaxReconnectDelay: Number(params.get("max") || "30000"),
      renderToken: "probe-token",
      logLevel: "warn"
    };
    var meta = document.createElement("meta");
    meta.name = "webui-config";
    meta.setAttribute("content", JSON.stringify(cfg));
    document.head.appendChild(meta);
  })();
</script>
</head><body>
<script src="/ui/webui-kernel.js"></script>
</body></html>`;
}

function startServer(port) {
	const stats = { pageLoads: 0, headProbes: 0 };
	const server = createServer((request, response) => {
		const url = (request.url || "/").split("?")[0];
		if (url === "/ui/webui-kernel.js") {
			if (request.method === "HEAD") {
				stats.headProbes += 1;
				response.writeHead(200, { "Content-Type": "application/javascript", "Cache-Control": "no-store" });
				response.end();
				return;
			}
			response.writeHead(200, { "Content-Type": "application/javascript", "Cache-Control": "no-store" });
			response.end(KERNEL);
			return;
		}
		if (url === "/") {
			stats.pageLoads += 1;
			response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
			response.end(pageHTML());
			return;
		}
		response.writeHead(404, { "Content-Type": "text/plain" });
		response.end("not found");
	});
	return new Promise((resolve, reject) => {
		server.once("error", reject);
		server.listen(port, "127.0.0.1", () => resolve({ server, stats, port }));
	});
}

async function newPage(browser, base, path) {
	const context = await browser.newContext();
	const page = await context.newPage();
	const errors = [];
	page.on("pageerror", (error) => errors.push(String(error)));
	page.on("console", (message) => {
		if (message.type() === "error") { errors.push(message.text()); }
	});
	await page.addInitScript(FAKE_SOCKET);
	await page.goto(base + path, { waitUntil: "load" });
	return { context, page, errors };
}

async function waitForSocketCount(page, expected, timeoutMs) {
	const deadline = Date.now() + timeoutMs;
	while (Date.now() < deadline) {
		const count = await page.evaluate(() => (window.__ws ? window.__ws.count : 0));
		if (count >= expected) return { ok: true, count };
		await sleep(25);
	}
	const count = await page.evaluate(() => (window.__ws ? window.__ws.count : 0));
	return { ok: false, count };
}

async function scenarioA(browser, base, label) {
	console.log(`\n  [${label}] A — visibilitychange dials immediately`);
	const { context, page, errors } = await newPage(browser, base, "/");
	try {
		const first = await waitForSocketCount(page, 1, 3000);
		check(`${label} A1: the kernel opens a socket on boot`, first.ok, `count=${first.count}`);
		if (!first.ok) return;
		await page.evaluate(() => window.__open());
		await page.evaluate(() => {
			window.__drop();
			window.__resumeAt = Date.now();
			window.__resume();
		});
		const second = await waitForSocketCount(page, 2, 400);
		const elapsed = await page.evaluate(() => Date.now() - window.__resumeAt);
		check(
			`${label} A2: a dropped socket redials inside the backoff floor`,
			second.ok && elapsed < 400,
			`count=${second.count} elapsed=${elapsed}ms`
		);
		check(`${label} A3: zero page errors`, errors.length === 0, errors.join(" | "));
	} finally {
		await context.close();
	}
}

async function scenarioB(browser, base, label) {
	console.log(`\n  [${label}] B — a half-open socket is proved and replaced within 6 s`);
	const { context, page, errors } = await newPage(browser, base, "/");
	try {
		const first = await waitForSocketCount(page, 1, 3000);
		check(`${label} B1: the kernel opens a socket on boot`, first.ok, `count=${first.count}`);
		if (!first.ok) return;
		await page.evaluate(() => window.__open());
		await page.evaluate(() => {
			window.__ws.sent = [];
			window.__resumeAt = Date.now();
			window.__resume();
		});
		await sleep(120);
		const pings = await page.evaluate(() => window.__ws.sent.filter((s) => s.indexOf('"type":"ping"') !== -1).length);
		check(`${label} B2: resume pings the open socket`, pings >= 1, `pings=${pings}`);
		const second = await waitForSocketCount(page, 2, 6500);
		const elapsed = await page.evaluate(() => Date.now() - window.__resumeAt);
		check(
			`${label} B3: the dead pipe is replaced inside 6 s`,
			second.ok && elapsed <= 6000,
			`count=${second.count} elapsed=${elapsed}ms`
		);
		check(
			`${label} B4: and not before the 4 s pong deadline`,
			elapsed >= 3500,
			`elapsed=${elapsed}ms`
		);
		check(`${label} B5: zero page errors`, errors.length === 0, errors.join(" | "));
	} finally {
		await context.close();
	}
}

async function scenarioC(browser, base, stats, label) {
	console.log(`\n  [${label}] C/D — two refused opens reload once, cooldown stops the loop`);
	const loadsBefore = stats.pageLoads;
	const probesBefore = stats.headProbes;
	const { context, page, errors } = await newPage(browser, base, "/?mode=refuse");
	try {
		let reloaded = false;
		const deadline = Date.now() + 8000;
		while (Date.now() < deadline) {
			if (stats.pageLoads >= loadsBefore + 2) { reloaded = true; break; }
			await sleep(50);
		}
		check(
			`${label} C1: two refused opens reload the page exactly once`,
			reloaded && stats.pageLoads === loadsBefore + 2,
			`loads=${stats.pageLoads - loadsBefore}`
		);
		check(
			`${label} C2: the reload is gated on one HEAD kernel probe`,
			stats.headProbes === probesBefore + 1,
			`headProbes=${stats.headProbes - probesBefore}`
		);
		// the reloaded page refuses twice more; the 15 s cooldown must hold.
		await sleep(3000);
		check(
			`${label} D1: a second refusal round inside the cooldown does not reload`,
			stats.pageLoads === loadsBefore + 2,
			`loads=${stats.pageLoads - loadsBefore}`
		);
		check(
			`${label} D2: and does not probe the server again`,
			stats.headProbes === probesBefore + 1,
			`headProbes=${stats.headProbes - probesBefore}`
		);
		check(`${label} D3: zero page errors`, errors.length === 0, errors.join(" | "));
	} finally {
		await context.close();
	}
}

async function runEngine(launcher, name, base, stats) {
	console.log(`\n== ${name} ==`);
	const browser = await launcher.launch({ headless: true });
	try {
		await scenarioA(browser, base, name);
		await scenarioB(browser, base, name);
		await scenarioC(browser, base, stats, name);
	} finally {
		await browser.close();
	}
}

const port = portFlag !== -1 && args[portFlag + 1] ? Number(args[portFlag + 1]) : 9420;
const { server, stats } = await startServer(port);
const base = `http://127.0.0.1:${port}`;

try {
	await runEngine(webkit, "webkit", base, stats);
	await runEngine(chromium, "chromium", base, stats);
} catch (error) {
	fail += 1;
	console.log(`  FAIL probe aborted: ${error && error.stack ? error.stack : error}`);
} finally {
	await new Promise((resolve) => server.close(resolve));
}

console.log(`\n${pass} passed, ${fail} failed`);
if (fail > 0) {
	console.log("IOS_RESUME_PROBE_FAILED");
	process.exit(1);
}
console.log("IOS_RESUME_PROBE_OK");
