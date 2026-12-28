#!/usr/bin/env node
// designer/passkey-smoke.mjs — the passkey browser gate (plan P8).
//
// builds the auth demo, spawns the BUILT binary on its own port band (:9094 by
// default, WEBUI_GATE_PORT to move it — never `swift run`, which holds the
// package build lock), and drives a complete passkey round trip in headless
// Chromium against a CDP virtual authenticator:
//
//   password login -> enroll -> sign out -> passkey sign in -> sign out ->
//   passkey sign in again
//
// the second sign-in is the point: the ceremony's challenges are single-use,
// so a second assertion against the same stored credential proves the
// challenge store is replay-free.
//
// the rp id is `localhost`, so every url here is http://localhost:<PORT> —
// chromium refuses an ip literal as an rp id. the demo's GET /login answers
// 429 past five outstanding renders (a pinned anti-stockpile contract), so the
// readiness probe and the flow load the page as few times as possible and the
// gate fails if a 429 ever appears.
//
// usage: node designer/passkey-smoke.mjs
//   self-contained: builds, serves, drives, tears down. exits non-zero on any
//   failure. not a plugin verb — headless Chromium cannot run inside the
//   plugin sandbox.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
// the gate's own port band. the default is the band the gate has always used;
// WEBUI_GATE_PORT moves it, so a worker confined to a port block can run the
// gate without editing it. the rp id is `localhost`, so the origin (and the
// ceremony's origin check) derives from this one number.
const PORT = Number(process.env.WEBUI_GATE_PORT ?? 9094);
const ORIGIN = `http://localhost:${PORT}`;
const BINARY = join(ROOT, ".build", "out", "Products", "Debug", "WebUIExample");
const LOGIN = `${ORIGIN}/login`;
const SETTINGS = `${ORIGIN}/settings/passkeys`;

let checks = 0;
let failures = 0;
const pass = (message) => {
	checks++;
	console.log(`  PASS ${message}`);
};
const fail = (message) => {
	failures++;
	console.log(`  FAIL ${message}`);
};
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const firstLine = (error) => String((error && error.message) || error).split("\n")[0];

/// a failed `must` step: the flow below it cannot run, so it unwinds.
class GateStep extends Error {}

/// run one named check; a throw prints FAIL and unwinds the flow.
async function must(label, body) {
	try {
		const detail = await body();
		pass(detail ? `${label} — ${detail}` : label);
	} catch (error) {
		fail(`${label} — ${firstLine(error)}`);
		throw new GateStep(label);
	}
}

/// poll a predicate to a deadline. a navigation destroys the execution
/// context mid-probe, so a throw is retried rather than reported — the last
/// observed value rides the timeout message.
async function pollUntil(label, predicate, timeoutMs = 15000, intervalMs = 100) {
	const deadline = Date.now() + timeoutMs;
	let last = null;
	while (Date.now() < deadline) {
		try {
			const value = await predicate();
			if (value) return value;
			last = value;
		} catch (error) {
			last = firstLine(error);
		}
		await sleep(intervalMs);
	}
	throw new Error(`${label} did not settle within ${timeoutMs}ms (last: ${JSON.stringify(last)})`);
}

/// a tcp connect: proves the process is listening without spending a render
/// of the throttled login page.
function portOpen(port) {
	return new Promise((resolve) => {
		const socket = connect({ host: "127.0.0.1", port });
		let settled = false;
		const done = (open) => {
			if (settled) return;
			settled = true;
			socket.destroy();
			resolve(open);
		};
		socket.once("connect", () => done(true));
		socket.once("error", () => done(false));
		socket.setTimeout(750, () => done(false));
	});
}

function run(command, args) {
	return new Promise((resolve) => {
		const child = spawn(command, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
		let output = "";
		child.stdout.on("data", (chunk) => (output += chunk));
		child.stderr.on("data", (chunk) => (output += chunk));
		child.on("close", (code) => resolve({ code, output }));
	});
}

console.log("=== passkey smoke (P8) ===");

// MARK: - build

// a PLAIN build: `--build-tests` leaves the executable copy stale.
console.log("building ...");
const build = await run("swift", ["build"]);
if (build.code !== 0) {
	console.log(build.output.slice(-2000));
	fail("swift build");
	console.log(`\nPASSKEY SMOKE FAIL (${checks} checks passed, ${failures} failed)`);
	process.exit(1);
}
pass("swift build (plain build refreshes the executable copy)");

// MARK: - spawn

if (await portOpen(PORT)) {
	fail(`port ${PORT} is already in use — stop the listener (lsof -nP -iTCP:${PORT} -sTCP:LISTEN) and re-run`);
	console.log(`\nPASSKEY SMOKE FAIL (${checks} checks passed, ${failures} failed)`);
	process.exit(1);
}

let server = null;
let serverExit = null;
let serverLog = "";
const noteOutput = (chunk) => {
	serverLog = (serverLog + chunk).slice(-4096);
};
// hard teardown on every exit path: the gate's own server must never outlive
// the gate and poison :9094 for the next run.
process.on("exit", () => {
	if (server && server.exitCode === null && server.signalCode === null) {
		try {
			server.kill("SIGKILL");
		} catch {}
	}
});

server = spawn(BINARY, ["--auth", String(PORT)], { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
server.stdout.on("data", noteOutput);
server.stderr.on("data", noteOutput);
server.on("exit", (code, signal) => {
	serverExit = { code, signal };
});

async function stopServer() {
	if (!server) return;
	const stopped = () => server.exitCode !== null || server.signalCode !== null;
	if (stopped()) return;
	server.kill("SIGTERM");
	let deadline = Date.now() + 5000;
	while (Date.now() < deadline && !stopped()) await sleep(50);
	if (!stopped()) {
		try {
			server.kill("SIGKILL");
		} catch {}
		deadline = Date.now() + 5000;
		while (Date.now() < deadline && !stopped()) await sleep(50);
	}
}

// poll the listening port (free), then probe the login page once — the demo's
// render budget is a contract, so the readiness loop must not spend it.
async function waitForLogin() {
	const deadline = Date.now() + 30000;
	while (Date.now() < deadline) {
		if (serverExit) {
			throw new Error(`the demo exited before answering (${JSON.stringify(serverExit)}): ${serverLog.slice(-600)}`);
		}
		if (await portOpen(PORT)) {
			try {
				const response = await fetch(LOGIN);
				return { status: response.status, body: await response.text() };
			} catch {
				// the socket is up but the app is not answering yet — retry
			}
		}
		await sleep(100);
	}
	throw new Error(`the demo did not answer ${LOGIN} within 30s: ${serverLog.slice(-600)}`);
}

let readiness = null;
try {
	readiness = await waitForLogin();
} catch (error) {
	fail(`the server did not become ready — ${firstLine(error)}`);
	console.log(`\nPASSKEY SMOKE FAIL (${checks} checks passed, ${failures} failed)`);
	process.exit(1);
}

if (
	readiness.status !== 200 ||
	!readiness.body.includes('data-webui-passkey="signin"') ||
	!readiness.body.includes('data-webui-passkey-autofill="signin"')
) {
	fail(`GET /login did not answer with both passkey controls (status ${readiness.status}, ${readiness.body.length} bytes)`);
	await stopServer();
	console.log(`\nPASSKEY SMOKE FAIL (${checks} checks passed, ${failures} failed)`);
	process.exit(1);
}
pass(`server ready on ${ORIGIN} — /login carries the passkey button and the autofill field`);

// MARK: - browser

let browser = null;
let context = null;
let page = null;
let cdp = null;
let authenticatorId = null;
let enrollment = null;
const pageErrors = [];
const consoleErrors = [];
const throttled = [];

try {
	browser = await chromium.launch();
	context = await browser.newContext();
	page = await context.newPage();
	cdp = await context.newCDPSession(page);

	page.on("pageerror", (error) => pageErrors.push(String(error)));
	page.on("console", (message) => {
		if (message.type() !== "error") return;
		consoleErrors.push({ text: message.text(), url: (message.location() || {}).url || "" });
	});
	page.on("response", (response) => {
		if (response.status() === 429) throttled.push(response.url());
	});

	const dashboardIdentity = () =>
		page.evaluate(() => {
			const text = document.body.innerText;
			return text.includes("signed in as admin") && text.includes("roles: admin, member");
		});

	const dashboardReady = async () => {
		// never a single sample: the redirect lands on a page the engine boots
		await page.waitForURL((url) => new URL(url).pathname === "/", { timeout: 15000 });
		await pollUntil("the dashboard identity text", dashboardIdentity, 15000);
	};

	const storedCredentials = async () => {
		const { credentials } = await cdp.send("WebAuthn.getCredentials", { authenticatorId });
		return credentials;
	};

	await must("virtual authenticator added", async () => {
		await cdp.send("WebAuthn.enable");
		const added = await cdp.send("WebAuthn.addVirtualAuthenticator", {
			options: {
				protocol: "ctap2",
				transport: "internal",
				hasResidentKey: true,
				hasUserVerification: true,
				isUserVerified: true,
				automaticPresenceSimulation: true,
			},
		});
		authenticatorId = added.authenticatorId;
		return `ctap2/internal, ${authenticatorId.slice(0, 8)}…`;
	});

	await must("password login redirects to the dashboard", async () => {
		await page.goto(LOGIN, { waitUntil: "domcontentloaded" });
		// by label, exact and case-sensitive: the login controls carry minted
		// ids, and the label's `for=` and the input's `id=` come from one typed
		// field — a resolved accessible name is the proof the pair still agrees.
		// `exact: true` keeps the match to the visible `Username` label, since
		// the passkey autofill input is now named after its `username` placeholder.
		await page.getByLabel("Username", { exact: true }).fill("admin");
		await page.getByLabel("Password", { exact: true }).fill("password");
		await Promise.all([
			page.waitForURL((url) => new URL(url).pathname === "/", { timeout: 15000 }),
			page.click('[data-testid="login-submit"]'),
		]);
		return `POST /login -> ${new URL(page.url()).pathname}`;
	});

	await must("dashboard shows the session identity", async () => {
		await dashboardReady();
		const text = await page.evaluate(() => {
			const node = document.querySelector('[data-testid="app-session"]');
			if (!node) return "";
			return (node.firstChild?.textContent ?? node.textContent ?? "").trim();
		});
		return JSON.stringify(text);
	});

	await must("enrollment page reached", async () => {
		const response = await page.goto(SETTINGS, { waitUntil: "domcontentloaded" });
		if (!response || response.status() !== 200) throw new Error(`GET /settings/passkeys ${response && response.status()}`);
		await page.waitForSelector('[data-webui-passkey="register"]', { timeout: 5000 });
		return `GET /settings/passkeys ${response.status()} with the register control`;
	});

	await must("registering a passkey stored exactly one credential and reloaded the page", async () => {
		await page.evaluate(() => {
			window.__passkeySmokeMark = "before-register";
		});
		await page.click('[data-webui-passkey="register"]');
		enrollment = await pollUntil(
			"a stored credential",
			async () => {
				const credentials = await storedCredentials();
				return credentials.length === 1 ? credentials[0] : null;
			},
			20000,
		);
		// the finish route answers {"ok":true,"redirect":"/settings/passkeys"};
		// assigning the same path is a fresh document, so the marker is gone.
		await pollUntil(
			"the enrollment redirect",
			() =>
				page.evaluate(
					() => window.__passkeySmokeMark === undefined && location.pathname === "/settings/passkeys",
				),
			15000,
		);
		return `credential ${String(enrollment.credentialId).slice(0, 8)}…, page settled on /settings/passkeys`;
	});

	await must("the enrollment page's back link returned to the dashboard", async () => {
		// the settings page carries no sign-out control — only this link — so the
		// round trip leaves through the dashboard's own logout form.
		await Promise.all([
			page.waitForURL((url) => new URL(url).pathname === "/", { timeout: 15000 }),
			page.click('[data-testid="passkey-back"] a'),
		]);
		await dashboardReady();
		return `GET / -> ${JSON.stringify(new URL(page.url()).pathname)}`;
	});

	await must("sign-out #1 returned to /login", async () => {
		await Promise.all([
			page.waitForURL((url) => new URL(url).pathname === "/login", { timeout: 15000 }),
			page.click('[data-testid="logout-submit"]'),
		]);
		return page.url();
	});

	await must("/login shows both the passkey button and the autofill field", async () => {
		await page.waitForSelector('[data-webui-passkey="signin"]', { timeout: 5000 });
		await page.waitForSelector('[data-webui-passkey-autofill="signin"]', { timeout: 5000 });
		const shape = await page.evaluate(() => ({
			button: document.querySelector('[data-webui-passkey="signin"]')?.textContent?.trim() ?? "",
			autofill: document.querySelector('[data-webui-passkey-autofill="signin"]')?.getAttribute("autocomplete") ?? "",
		}));
		if (shape.autofill !== "username webauthn") throw new Error(`autocomplete is ${JSON.stringify(shape.autofill)}`);
		return `button ${JSON.stringify(shape.button)}, autocomplete ${JSON.stringify(shape.autofill)}`;
	});

	await must("passkey sign-in #1 reached the dashboard as admin", async () => {
		await page.click('[data-webui-passkey="signin"]');
		await dashboardReady();
		return "assertion accepted, identity rendered";
	});

	await must("sign-out #2 returned to /login", async () => {
		await Promise.all([
			page.waitForURL((url) => new URL(url).pathname === "/login", { timeout: 15000 }),
			page.click('[data-testid="logout-submit"]'),
		]);
		return page.url();
	});

	await must("passkey sign-in #2 reached the dashboard again (challenge replay-free)", async () => {
		await page.waitForSelector('[data-webui-passkey="signin"]', { timeout: 5000 });
		await page.click('[data-webui-passkey="signin"]');
		await dashboardReady();
		return "a second assertion against the same credential was accepted";
	});

	await must("the authenticator holds exactly one credential", async () => {
		const credentials = await storedCredentials();
		if (credentials.length !== 1) throw new Error(`${credentials.length} credentials stored`);
		return `1 credential for rp ${JSON.stringify(credentials[0].rpId)}`;
	});

	await must("the signature counter advanced across the two assertions", async () => {
		const credentials = await storedCredentials();
		const stored = credentials[0];
		const before = Number(enrollment && enrollment.signCount);
		const after = Number(stored && stored.signCount);
		if (stored && stored.userVerified === false) throw new Error("the stored credential is not user-verified");
		if (!Number.isFinite(before) || !Number.isFinite(after)) {
			throw new Error(`sign count not reported (before ${JSON.stringify(before)}, after ${JSON.stringify(after)})`);
		}
		if (after <= before) throw new Error(`sign count did not move (${before} -> ${after})`);
		const verified = typeof stored.userVerified === "boolean" ? stored.userVerified : "not reported by cdp";
		return `${before} -> ${after}, userVerified ${JSON.stringify(verified)}`;
	});
} catch (error) {
	if (!(error instanceof GateStep)) {
		fail(`unexpected — ${firstLine(error)}`);
		if (serverLog) console.log(`  server log tail: ${serverLog.slice(-600)}`);
	}
} finally {
	try {
		await browser?.close();
	} catch {}
	await stopServer();
}

// MARK: - teardown + error budget

const released = await pollUntil("the demo's port to be released", async () => !(await portOpen(PORT)), 5000)
	.then(() => true)
	.catch(() => false);
if (released) pass(`port ${PORT} released after teardown (no orphan process)`);
else fail(`port ${PORT} still accepts connections after teardown — an orphan process holds it`);

if (pageErrors.length === 0) pass("no uncaught page errors");
else fail(`uncaught page errors: ${JSON.stringify(pageErrors.slice(0, 3))}`);

// a missing favicon is a resource log, not a page error; anything else is real
const realConsoleErrors = consoleErrors.filter((entry) => !/favicon/i.test(entry.url) && !/favicon/i.test(entry.text));
if (realConsoleErrors.length === 0) {
	pass(`no console errors (${consoleErrors.length} favicon resource log(s) filtered)`);
} else {
	fail(`console errors: ${JSON.stringify(realConsoleErrors.slice(0, 3))}`);
}

if (throttled.length === 0) pass("the demo's login render budget was never exhausted (no 429)");
else fail(`the demo answered 429 ${throttled.length} time(s): ${JSON.stringify(throttled.slice(0, 3))}`);

console.log("");
if (failures > 0) {
	console.log(`PASSKEY SMOKE FAIL (${checks} checks passed, ${failures} failed)`);
	process.exit(1);
}
console.log(`PASSKEY SMOKE PASS (${checks} checks)`);
process.exit(0);
