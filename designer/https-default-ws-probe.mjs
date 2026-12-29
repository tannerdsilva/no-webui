#!/usr/bin/env node
// designer/https-default-ws-probe.mjs — the https default-socket gate (14.1.1).
//
// the engine's default socket URL used to be `'ws://' + location.host + '/ws'`
// whatever the page's scheme, so an https page (pmsys.escalante.golf) threw a
// mixed-content error inside `createWSClient.connect` at boot: the link router
// changed the URL and no frame ever reached the server. this probe boots the
// real smoke server behind an HTTPS proxy on a non-loopback hostname
// (`webui.test`) and requires:
//
//   1. the served page's `webui-config` meta carries no `wsUrl` — the kernel's
//      own scheme derivation is what is under test;
//   2. a `wss://webui.test:<port>/ws` upgrade reaches the proxy and the server
//      answers 101, the engine reports a connected socket, and the page logs
//      zero page or console errors;
//   3. a page whose config names an insecure `ws://` URL on the same https
//      origin still finishes `init` (a throwing `new WebSocket` never aborts
//      boot), with zero page errors.
//
// the probe needs `openssl` (an ephemeral self-signed cert for `webui.test`),
// the debug `WebUISmokeTest` binary and the playwright chromium.
//
// usage: node designer/https-default-ws-probe.mjs   (exit 1 on failure)

import { spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import http from "node:http";
import https from "node:https";
import net from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const HOST = "webui.test";

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const check = (name, condition, detail) => {
	if (condition) { ok(`${name}${detail ? " — " + detail : ""}`); }
	else { bad(`${name}${detail ? " — " + detail : ""}`); }
};

function run(command, args) {
	return spawnSync(command, args, { cwd: ROOT, encoding: "utf8", maxBuffer: 16 * 1024 * 1024 });
}

function freePort() {
	return new Promise((resolve, reject) => {
		const probe = net.createServer();
		probe.once("error", reject);
		probe.listen(0, "127.0.0.1", () => {
			const port = probe.address().port;
			probe.close(() => resolve(port));
		});
	});
}

// the build binary (the brief runs `swift build` once before the probes; a
// missing binary is built here rather than failing the probe on a fresh clone).
function ensureBuilt(productPath, product) {
	if (existsSync(productPath)) { return productPath; }
	console.log(`  building ${product} ...`);
	const built = run("swift", ["build", "--product", product]);
	if (built.status !== 0) { console.log((built.stdout + built.stderr).slice(-800)); }
	return existsSync(productPath) ? productPath : null;
}

const serverBinary = ensureBuilt(join(ROOT, ".build", "debug", "WebUISmokeTest"), "WebUISmokeTest");
if (!serverBinary) {
	console.log("  FAIL WebUISmokeTest binary is available");
	console.log("\n0 passed, 1 failed");
	process.exit(1);
}

// an ephemeral self-signed cert for the non-loopback test hostname.
const certDir = mkdtempSync(join(tmpdir(), "webui-https-ws-probe-"));
const keyPath = join(certDir, "key.pem");
const certPath = join(certDir, "cert.pem");
const openssl = run("openssl", [
	"req", "-x509", "-newkey", "rsa:2048", "-nodes",
	"-keyout", keyPath, "-out", certPath, "-days", "1",
	"-subj", `/CN=${HOST}`, "-addext", `subjectAltName=DNS:${HOST}`,
]);
if (openssl.status !== 0 || !existsSync(keyPath) || !existsSync(certPath)) {
	rmSync(certDir, { recursive: true, force: true });
	console.log("  FAIL openssl can mint an ephemeral cert — " + (openssl.stderr || openssl.error || "").toString().slice(0, 300));
	console.log("\n0 passed, 1 failed");
	process.exit(1);
}

const smokePort = await freePort();
const proxyPort = await freePort();
const ORIGIN = `https://${HOST}:${proxyPort}`;
const SMOKE = `http://127.0.0.1:${smokePort}`;

const upgrades = [];

// the HTTPS front door: forwards plain requests to the smoke server and relays
// websocket upgrades over raw TCP so the 101 is visible to the probe.
const proxy = https.createServer({ key: readFileSync(keyPath), cert: readFileSync(certPath) }, (req, res) => {
	if (req.url === "/__probe/bad-ws") {
		const config = JSON.stringify({ wsUrl: `ws://${HOST}:${proxyPort}/ws`, wsReconnect: false, logLevel: "silent" });
		res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
		res.end(`<!doctype html><html><head><meta name="webui-config" content='${config}'></head>`
			+ `<body><div id="probe" data-webui-transition="off"><p>insecure socket</p></div><script src="/ui/webui-kernel.js"></script></body></html>`);
		return;
	}
	const upstream = http.request({
		host: "127.0.0.1",
		port: smokePort,
		path: req.url,
		method: req.method,
		headers: { ...req.headers, "x-forwarded-proto": "https" },
	}, (up) => {
		res.writeHead(up.statusCode, up.headers);
		up.pipe(res);
	});
	upstream.on("error", () => { try { res.writeHead(502); res.end("proxy error"); } catch { } });
	req.pipe(upstream);
});

proxy.on("upgrade", (req, clientSocket, head) => {
	const record = { url: req.url, host: req.headers.host || "", encrypted: req.socket.encrypted === true, status: null };
	upgrades.push(record);
	const upstream = net.connect(smokePort, "127.0.0.1", () => {
		const lines = [`${req.method} ${req.url} HTTP/1.1`];
		for (let i = 0; i < req.rawHeaders.length; i += 2) {
			lines.push(`${req.rawHeaders[i]}: ${req.rawHeaders[i + 1]}`);
		}
		upstream.write(lines.join("\r\n") + "\r\n\r\n");
		if (head && head.length) { upstream.write(head); }
		upstream.pipe(clientSocket);
		clientSocket.pipe(upstream);
	});
	let sawStatus = false;
	upstream.on("data", (chunk) => {
		if (sawStatus) { return; }
		sawStatus = true;
		const match = /^HTTP\/1\.[01] (\d{3})/.exec(chunk.toString("latin1"));
		if (match) { record.status = Number(match[1]); }
	});
	const close = () => { upstream.destroy(); clientSocket.destroy(); };
	upstream.on("error", close);
	clientSocket.on("error", close);
});

await new Promise((resolve) => proxy.listen(proxyPort, "127.0.0.1", resolve));

const nonce = randomUUID();
const server = spawn(serverBinary, ["--port", String(smokePort)], {
	cwd: ROOT,
	stdio: ["ignore", "ignore", "ignore"],
	env: { ...process.env, WEBUI_SMOKE_NONCE: nonce },
});
let serverAlive = true;
const killServer = () => { if (serverAlive) { try { server.kill("SIGKILL"); } catch { } serverAlive = false; } };
const cleanup = () => {
	killServer();
	try { proxy.close(); } catch { }
	try { rmSync(certDir, { recursive: true, force: true }); } catch { }
};
process.on("exit", cleanup);
process.on("SIGINT", () => { cleanup(); process.exit(130); });

async function waitForServer() {
	for (let i = 0; i < 80; i++) {
		try {
			const r = await fetch(SMOKE + "/");
			if (r.ok && r.headers.get("x-webui-smoke-nonce") === nonce) { return true; }
		} catch { }
		await new Promise((resolve) => setTimeout(resolve, 250));
	}
	return false;
}

console.log("=== https default-socket probe ===");
let browser = null;
try {
	if (!(await waitForServer())) {
		bad(`smoke server became ready on :${smokePort} with the probe's own nonce`);
		throw new Error("server not ready");
	}
	ok(`smoke server ready on :${smokePort} (nonce-matched child)`);

	browser = await chromium.launch({
		args: ["--no-sandbox", `--host-resolver-rules=MAP ${HOST} 127.0.0.1`],
	});

	// MARK: - 1. the real page over https on a non-loopback origin, default config

	const context = await browser.newContext({ ignoreHTTPSErrors: true, viewport: { width: 1280, height: 900 } });
	const page = await context.newPage();
	const pageErrors = [];
	const consoleErrors = [];
	const failedResponses = [];
	page.on("pageerror", (error) => pageErrors.push(error.message));
	page.on("response", (r) => { if (r.status() >= 400) { failedResponses.push(`${r.status()} ${r.url()}`); } });
	page.on("console", (message) => { if (message.type() === "error") { consoleErrors.push(message.text()); } });

	const response = await page.goto(ORIGIN + "/", { waitUntil: "domcontentloaded", timeout: 20000 });
	check("GET https://webui.test:<port>/ answers 200", response !== null && response.status() === 200, `status ${response ? response.status() : "none"}`);

	let connected = false;
	try {
		await page.waitForFunction(() => {
			const api = window.WebUIEngine;
			const instance = api && api._getInstance ? api._getInstance() : null;
			return !!(instance && instance.wsClient && instance.wsClient.isConnected && instance.wsClient.isConnected());
		}, null, { timeout: 10000 });
		connected = true;
	} catch { }

	// give a broken boot its moment to surface as a page error.
	await page.waitForTimeout(250);

	const state = await page.evaluate(() => {
		const meta = document.querySelector('meta[name="webui-config"]');
		const api = window.WebUIEngine;
		const instance = api && api._getInstance ? api._getInstance() : null;
		return {
			protocol: location.protocol,
			hostname: location.hostname,
			host: location.host,
			meta: meta ? meta.getAttribute("content") : null,
			engine: !!instance,
			connected: !!(instance && instance.wsClient && instance.wsClient.isConnected && instance.wsClient.isConnected()),
		};
	});

	let config = null;
	try { config = state.meta ? JSON.parse(state.meta) : null; } catch { }
	check(
		"the page is served from an https non-localhost origin",
		state.protocol === "https:" && state.hostname === HOST && state.hostname !== "localhost" && state.hostname !== "127.0.0.1",
		`${state.protocol}//${state.host}`
	);
	check(
		"the page's webui-config meta carries no wsUrl — the kernel derives the default",
		config !== null && !Object.prototype.hasOwnProperty.call(config, "wsUrl"),
		state.meta ? state.meta.slice(0, 120) : "(no meta)"
	);
	check(
		"the engine boots and reports a connected socket over https",
		state.engine && state.connected && connected,
		JSON.stringify({ engine: state.engine, connected: state.connected })
	);
	const wsUpgrade = upgrades[0];
	check(
		"the proxy received a wss:// upgrade for /ws and the server answered 101",
		!!wsUpgrade && wsUpgrade.url === "/ws" && wsUpgrade.encrypted && wsUpgrade.status === 101,
		wsUpgrade ? JSON.stringify(wsUpgrade) : "no upgrade observed"
	);
	check(
		"the upgrade Host is the https origin's host (the default URL used location.host)",
		!!wsUpgrade && wsUpgrade.host === state.host,
		wsUpgrade ? `${wsUpgrade.host} vs ${state.host}` : "no upgrade observed"
	);
	check("zero page errors on the default-config https boot", pageErrors.length === 0, pageErrors.join("; ") || "none");
	const socketConsoleErrors = consoleErrors.filter((text) => /websocket|insecure|mixed content/i.test(text));
	check(
		"zero console errors naming WebSocket, insecure or mixed content",
		socketConsoleErrors.length === 0,
		socketConsoleErrors.slice(0, 3).join(" | ") || "none"
	);
	// a fresh clone carries no wasm island artifacts; their 404s are the engine's
	// documented degrade path and nothing else may be logged as a console error.
	const otherConsoleErrors = consoleErrors.filter((text) => !/websocket|insecure|mixed content/i.test(text));
	const onlyMissingIslands = otherConsoleErrors.every((text) => /Failed to load resource: the server responded with a status of 404/.test(text))
		&& failedResponses.every((line) => /\/__assets\/webui-[^/]+\.wasm$/.test(line));
	check(
		"any remaining console errors are only the documented missing-island 404 degrade path",
		onlyMissingIslands,
		onlyMissingIslands
			? `${otherConsoleErrors.length} island 404(s)`
			: `${otherConsoleErrors.join(" | ")} [${failedResponses.join(", ")}]`
	);
	await context.close();

	// MARK: - 2. a throwing WebSocket constructor never aborts init

	const badContext = await browser.newContext({ ignoreHTTPSErrors: true, viewport: { width: 1280, height: 900 } });
	const badPage = await badContext.newPage();
	const badErrors = [];
	badPage.on("pageerror", (error) => badErrors.push(error.message));
	await badPage.goto(ORIGIN + "/__probe/bad-ws", { waitUntil: "domcontentloaded", timeout: 20000 });
	await badPage.waitForFunction(
		"!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
		null,
		{ timeout: 5000 }
	).catch(() => { });
	await badPage.waitForTimeout(250);
	const badState = await badPage.evaluate(() => {
		const meta = document.querySelector('meta[name="webui-config"]');
		const api = window.WebUIEngine;
		const instance = api && api._getInstance ? api._getInstance() : null;
		return {
			protocol: location.protocol,
			meta: meta ? meta.getAttribute("content") : null,
			engine: !!instance,
			patch: !!(instance && typeof instance.patch === "function"),
		};
	});
	check(
		"the guarded-constructor page really names an insecure ws:// URL on https",
		badState.protocol === "https:" && typeof badState.meta === "string" && badState.meta.includes("ws://"),
		badState.meta ? badState.meta.slice(0, 120) : "(no meta)"
	);
	check(
		"a throwing new WebSocket() does not abort init (instance + patch survive)",
		badState.engine && badState.patch,
		JSON.stringify({ engine: badState.engine, patch: badState.patch })
	);
	check("zero page errors when the socket constructor throws", badErrors.length === 0, badErrors.join("; ") || "none");
	await badContext.close();
} catch (error) {
	fail++;
	console.log(`  FAIL probe error — ${error && error.stack ? error.stack : error}`);
} finally {
	if (browser) { try { await browser.close(); } catch { } }
	cleanup();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exitCode = fail === 0 ? 0 : 1;
