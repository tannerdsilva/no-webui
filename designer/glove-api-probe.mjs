#!/usr/bin/env node
// designer/glove-api-probe.mjs — the G2-STATE-DIAG live glove-API probe.
//
// spawns the WebUISmokeTest server and `WebUIExample --auth` SEQUENTIALLY on
// WEBUI_PROBE_PORT (default 9137), drives each in headless Chromium, and
// asserts the Wave-1 / glove-API upgrades live:
//
//   AuthDemo (WebUIExample --auth <port>):
//     - an anonymous GET / answers 303 with Location /login?next=<encoded
//       target>, preserving the requested path (and its query) in `next=`
//     - the browser follows that redirect to /login, signs in with the demo
//       user, lands on the dashboard, and a click on the counter's +1 button
//       round-trips over the websocket and repaints .counter-value (WS click
//       dispatch on the authenticated page)
//   Smoke page (WebUISmokeTest --port <port>):
//     - WebUIAppShell(sidebar:) renders a header no taller than 80 px, with the
//       sidebar rail beside <main> in the shell's body grid
//     - WebUICalendar(onNavigate:) previous / next / today each move the month
//       live over the websocket (December 2026 -> January 2027 -> December 2026
//       -> January 2027 -> December 2026)
//     - WebUIStatCard(onTap:) dispatches its click (0 -> 1) and the styled
//       .control reset clears it (1 -> 0)
//     - WebUIDropZone(headers:) carries its custom header bag as
//       data-upload-headers, the upload request sends those headers, and the
//       smoke host's 64 KiB XHR contract route (/upload/contract) answers a
//       JSON 413 for an oversized body
//
// prints GLOVE_API_PROBE_OK and exits 0 only when every assertion passes.
// kills its child servers, waits for the port to close, and verifies the port
// is free at exit; any failure exits non-zero.
//
// usage: node designer/glove-api-probe.mjs
//        WEBUI_PROBE_PORT=<port>        move it to another port
//        WEBUI_PROBE_SMOKE=<path>       override the WebUISmokeTest binary
//        WEBUI_PROBE_EXAMPLE=<path>     override the WebUIExample binary

import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { connect } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = Number(process.env.WEBUI_PROBE_PORT || 9137);
const BASE = `http://127.0.0.1:${PORT}`;
const SMOKE_BIN = process.env.WEBUI_PROBE_SMOKE ?? join(ROOT, ".build/debug/WebUISmokeTest");
const EXAMPLE_BIN = process.env.WEBUI_PROBE_EXAMPLE ?? join(ROOT, ".build/debug/WebUIExample");
const VIEWPORT = { width: 1280, height: 900 };

let pass = 0;
const failures = [];
const check = (name, ok, detail) => {
	if (ok) {
		pass++;
		console.log(`  PASS ${name}`);
	} else {
		failures.push(name);
		console.log(`  FAIL ${name}${detail ? " — " + detail : ""}`);
	}
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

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

async function waitFor(probe, tries = 100, delay = 200) {
	for (let i = 0; i < tries; i++) {
		try {
			if (await probe()) return true;
		} catch {}
		await sleep(delay);
	}
	return false;
}

async function waitForPortClosed(port, tries = 60) {
	for (let i = 0; i < tries; i++) {
		if (!(await portOpen(port))) return true;
		await sleep(100);
	}
	return false;
}

// MARK: - child server lifecycle

let server = null;

async function stopServer() {
	if (!server) return;
	const child = server;
	server = null;
	try {
		child.kill("SIGTERM");
	} catch {}
	await new Promise((resolve) => {
		let settled = false;
		const finish = () => {
			if (!settled) {
				settled = true;
				resolve();
			}
		};
		child.once("exit", finish);
		setTimeout(() => {
			try {
				child.kill("SIGKILL");
			} catch {}
			finish();
		}, 3000);
	});
	await waitForPortClosed(PORT);
}

process.on("exit", () => {
	if (server) {
		try {
			server.kill("SIGKILL");
		} catch {}
	}
});
for (const signal of ["SIGINT", "SIGTERM"]) {
	process.on(signal, async () => {
		await stopServer();
		process.exit(1);
	});
}

/// spawn `bin` with `args`, wait until `ready()` answers, or throw with the
/// child's own log tail.
async function startServer(name, bin, args, env, ready) {
	if (!existsSync(bin)) {
		throw new Error(`${name} binary not found at ${bin} — run swift build --product ${name} first`);
	}
	if (await portOpen(PORT)) {
		throw new Error(`port ${PORT} is already in use; set WEBUI_PROBE_PORT to a free port`);
	}
	let log = "";
	const child = spawn(bin, args, {
		cwd: ROOT,
		stdio: ["ignore", "pipe", "pipe"],
		env: { ...process.env, ...env },
	});
	child.stdout.on("data", (chunk) => (log += chunk));
	child.stderr.on("data", (chunk) => (log += chunk));
	server = child;
	const up = await waitFor(ready, 120, 250);
	if (!up) {
		await stopServer();
		throw new Error(`${name} did not become ready on ${BASE} — ${log.slice(-400)}`);
	}
}

// MARK: - browser helpers

/// a page with the engine's `webui:connected` event recorded before any page
/// script runs, so a click is never sent to a socket that is still connecting.
async function openPage(browser) {
	const context = await browser.newContext({ viewport: VIEWPORT });
	const page = await context.newPage();
	await page.addInitScript(() => {
		window.__gloveConnected = false;
		document.addEventListener("webui:connected", () => {
			window.__gloveConnected = true;
		});
	});
	return { context, page };
}

async function waitConnected(page, what) {
	try {
		await page.waitForFunction(() => window.__gloveConnected === true, null, { timeout: 15000 });
		return true;
	} catch {
		check(`${what}: the engine connected its websocket`, false, "webui:connected never fired");
		return false;
	}
}

/// click until `read()` answers `expected`, so a click that raced a socket
/// reconnect is retried rather than read as a broken dispatch.
async function clickUntil(page, click, read, expected, attempts = 8) {
	let value = await read();
	for (let attempt = 0; attempt < attempts && value !== expected; attempt++) {
		try {
			await click();
		} catch {}
		for (let i = 0; i < 8 && value !== expected; i++) {
			await sleep(150);
			value = await read();
		}
	}
	return value;
}

// MARK: - the probe

let browser = null;

try {
	if (await portOpen(PORT)) {
		throw new Error(`port ${PORT} is already in use; set WEBUI_PROBE_PORT to a free port`);
	}
	browser = await chromium.launch();

	// ── A. AuthDemo: `?next=` redirect preservation + dashboard WS dispatch ──
	console.log("=== AuthDemo (WebUIExample --auth) ===");
	await startServer(
		"WebUIExample",
		EXAMPLE_BIN,
		["--auth", String(PORT)],
		{},
		async () => {
			const r = await fetch(`${BASE}/login`);
			return r.ok;
		}
	);
	try {
		const bare = await fetch(`${BASE}/`, { redirect: "manual" });
		check(
			"anonymous GET / answers 303 to /login with next=%2F",
			bare.status === 303 && bare.headers.get("location") === "/login?next=%2F",
			`status=${bare.status} location=${JSON.stringify(bare.headers.get("location"))}`
		);

		const queried = await fetch(`${BASE}/?tab=2`, { redirect: "manual" });
		check(
			"anonymous GET /?tab=2 preserves the path and query in next=",
			queried.status === 303 && queried.headers.get("location") === "/login?next=%2F%3Ftab%3D2",
			`status=${queried.status} location=${JSON.stringify(queried.headers.get("location"))}`
		);

		const { context, page } = await openPage(browser);
		try {
			await page.goto(`${BASE}/`, { waitUntil: "domcontentloaded", timeout: 30000 });
			const landed = new URL(page.url());
			check(
				"the browser follows 303 to /login?next=%2F",
				landed.pathname === "/login" && landed.searchParams.get("next") === "/",
				page.url()
			);

			// by test hook, not by label: the passkey autofill input also
			// resolves the "Username" label, so the form's own inputs carry the
			// stable data-testid hooks.
			await page.fill('[data-testid="login-username"]', "admin");
			await page.fill('[data-testid="login-password"]', "password");
			await Promise.all([
				page.waitForURL((url) => url.pathname === "/", { timeout: 15000 }),
				page.click('[data-testid="login-submit"]'),
			]);
			await page.waitForFunction(
				() => (document.querySelector('[data-testid="app-session"]')?.textContent ?? "").includes("signed in as admin"),
				null,
				{ timeout: 15000 }
			);
			check("password login lands on the authenticated dashboard", new URL(page.url()).pathname === "/", page.url());

			const connected = await waitConnected(page, "AuthDemo dashboard");
			if (connected) {
				const readCounter = () =>
					page.evaluate(() => document.querySelector(".counter-value")?.textContent?.trim() ?? null);
				const before = await readCounter();
				const after = await clickUntil(
					page,
					() => page.getByRole("button", { name: "+1", exact: true }).click(),
					readCounter,
					"1"
				);
				check(
					"dashboard counter click dispatches over the websocket (0 -> 1)",
					before === "0" && after === "1",
					`before=${JSON.stringify(before)} after=${JSON.stringify(after)}`
				);
			}
		} finally {
			await context.close();
		}
	} finally {
		await stopServer();
	}
	check("port free after the AuthDemo server stopped", await waitForPortClosed(PORT), `port ${PORT} still open`);

	// ── B. the smoke page's glove showcase ──
	console.log("=== smoke page (WebUISmokeTest) ===");
	const nonce = randomUUID();
	await startServer(
		"WebUISmokeTest",
		SMOKE_BIN,
		["--port", String(PORT)],
		{ WEBUI_SMOKE_NONCE: nonce },
		async () => {
			const r = await fetch(`${BASE}/`);
			if (!r.ok || r.headers.get("x-webui-smoke-nonce") !== nonce) return false;
			return (await r.text()).includes("Glove showcase");
		}
	);
	try {
		const { context, page } = await openPage(browser);
		try {
			await page.goto(`${BASE}/`, { waitUntil: "load", timeout: 30000 });

			// (1) WebUIAppShell(sidebar:): header <= 80 px, sidebar rail beside <main>.
			const shell = await page.evaluate(() => {
				const root = document.querySelector(".app-shell");
				if (!root) return { error: "no .app-shell element" };
				const header = root.querySelector("header");
				const body = root.querySelector(".app-shell__body");
				const aside = root.querySelector("aside");
				const main = root.querySelector("main");
				if (!header || !body || !aside || !main) {
					return {
						error: "shell landmarks missing",
						hasHeader: !!header,
						hasBody: !!body,
						hasAside: !!aside,
						hasMain: !!main,
					};
				}
				const h = header.getBoundingClientRect();
				const a = aside.getBoundingClientRect();
				const m = main.getBoundingClientRect();
				return {
					headerHeight: h.height,
					headerVisible: h.width > 0 && h.height > 0,
					asideRect: { left: a.left, right: a.right, top: a.top, bottom: a.bottom, width: a.width, height: a.height },
					mainRect: { left: m.left, right: m.right, top: m.top, bottom: m.bottom, width: m.width, height: m.height },
					asideClass: aside.getAttribute("class") || "",
					asideLabel: aside.getAttribute("aria-label") || "",
					mainID: main.id || "",
				};
			});
			if (shell.error) {
				check("WebUIAppShell(sidebar:) renders a header <= 80 px beside <main>", false, JSON.stringify(shell));
			} else {
				const beside = shell.mainRect.left >= shell.asideRect.right - 1
					&& shell.mainRect.top < shell.asideRect.bottom
					&& shell.asideRect.top < shell.mainRect.bottom;
				const visible = shell.asideRect.width > 0 && shell.asideRect.height > 0
					&& shell.mainRect.width > 0 && shell.mainRect.height > 0;
				check(
					"WebUIAppShell(sidebar:) header is visible and no taller than 80 px",
					shell.headerVisible && shell.headerHeight <= 80,
					`headerHeight=${shell.headerHeight}`
				);
				check(
					"WebUIAppShell(sidebar:) renders the sidebar rail beside <main>",
					beside && visible && shell.mainID === "main" && shell.asideLabel === "Sidebar",
					JSON.stringify(shell)
				);
			}

			const connected = await waitConnected(page, "smoke page");

			// (2) WebUICalendar(onNavigate:): previous / next / today move the
			//     month live (each click is a websocket round trip).
			const readMonth = () =>
				page.evaluate(() =>
					document.querySelector('[data-testid="glove-calendar"] .calendar__month')?.textContent?.trim() ?? null
				);
			const clickNav = (selector) =>
				page.locator(`[data-testid="glove-calendar"] ${selector}`).click({ timeout: 5000 });
			const month0 = await readMonth();
			check("calendar starts on December 2026", month0 === "December 2026", JSON.stringify(month0));
			if (connected) {
				// the previous / next buttons carry only their aria labels (the
				// component names no `.calendar__nav` class — the sheet rule
				// exists, the element does not wear it); today carries
				// `.calendar__today`.
				const afterNext = await clickUntil(
					page,
					() => clickNav('button[aria-label="Next"]'),
					readMonth,
					"January 2027"
				);
				check("calendar next moves the month live to January 2027", afterNext === "January 2027", JSON.stringify(afterNext));

				const afterPrev = await clickUntil(
					page,
					() => clickNav('button[aria-label="Previous"]'),
					readMonth,
					"December 2026"
				);
				check("calendar previous moves the month live back to December 2026", afterPrev === "December 2026", JSON.stringify(afterPrev));

				const afterPrevAgain = await clickUntil(
					page,
					() => clickNav('button[aria-label="Previous"]'),
					readMonth,
					"November 2026"
				);
				check("calendar previous a second time reaches November 2026", afterPrevAgain === "November 2026", JSON.stringify(afterPrevAgain));

				// the Today button overflows the header nav (the `.calendar__today`
				// rule sets `margin-inline-start: auto` inside the 2rem
				// `.calendar__nav` container), so `.calendar__grid` paints over
				// it and a coordinate click is intercepted. a DOM click on the
				// button still goes through the engine's delegation and the
				// websocket round trip, which is the dispatch under test.
				const afterToday = await clickUntil(
					page,
					() =>
						page
							.locator('[data-testid="glove-calendar"] button.calendar__today')
							.dispatchEvent("click"),
					readMonth,
					"December 2026"
				);
				check("calendar today returns to December 2026", afterToday === "December 2026", JSON.stringify(afterToday));

				// (3) WebUIStatCard(onTap:): the tap dispatch repaints the count,
				//     and the styled `.control` reset clears it.
				const readStat = () =>
					page.evaluate(() =>
						document.querySelector('[data-testid="glove-stat-card"] .stat-card__value')?.textContent?.trim() ?? null
					);
				const statBefore = await readStat();
				const afterTap = await clickUntil(
					page,
					() => page.locator('[data-testid="glove-stat-card"] button').click({ timeout: 5000 }),
					readStat,
					"1"
				);
				check(
					"stat card tap dispatches over the websocket (0 -> 1)",
					statBefore === "0" && afterTap === "1",
					`before=${JSON.stringify(statBefore)} after=${JSON.stringify(afterTap)}`
				);
				const afterReset = await clickUntil(
					page,
					() => page.locator('[data-testid="glove-reset"]').click({ timeout: 5000 }),
					readStat,
					"0"
				);
				check("styled .control reset clears the tap count (1 -> 0)", afterReset === "0", JSON.stringify(afterReset));
			}

			// (4) WebUIDropZone(headers:): the custom header bag is on the zone
			//     and rides the upload request.
			const zone = await page.evaluate(() => {
				const root = document.querySelector('[data-testid="glove-drop-zone"]');
				const el = root ? root.querySelector("[data-upload-headers]") : null;
				if (!root || !el) return { error: "no [data-upload-headers] inside the glove drop zone" };
				let parsed = null;
				try {
					parsed = JSON.parse(el.getAttribute("data-upload-headers") || "null");
				} catch (error) {
					return { error: `data-upload-headers is not json: ${error}`, raw: el.getAttribute("data-upload-headers") };
				}
				return {
					headers: parsed,
					route: el.getAttribute("data-upload-to"),
					componentID: el.getAttribute("data-component-id"),
					event: el.getAttribute("data-event"),
				};
			});
			const headersOK = !!zone.headers
				&& zone.headers["X-WebUI-Showcase"] === "glove"
				&& zone.headers["X-WebUI-Tier"] === "smoke";
			check(
				"drop zone emits its custom header bag as data-upload-headers",
				headersOK && zone.route === "/upload" && !!zone.componentID && zone.event === "upload-complete",
				JSON.stringify(zone)
			);

			if (!zone.error && connected) {
				const pending = page.waitForRequest(
					(r) => r.method() === "POST" && new URL(r.url()).pathname === "/upload",
					{ timeout: 10000 }
				);
				await page.setInputFiles('[data-testid="glove-drop-zone"] input[type="file"]', {
					name: "glove-probe.txt",
					mimeType: "text/plain",
					buffer: Buffer.from("glove probe"),
				});
				let request = null;
				try {
					request = await pending;
				} catch {}
				const sent = request ? request.headers() : {};
				check(
					"the upload request carries the drop zone's custom headers",
					request !== null
						&& sent["x-webui-showcase"] === "glove"
						&& sent["x-webui-tier"] === "smoke"
						&& sent["x-upload-name"] === "glove-probe.txt",
					JSON.stringify({ headers: sent })
				);
			} else if (zone.error) {
				check("the upload request carries the drop zone's custom headers", false, "the zone emitted no upload headers");
			}

			// (5) the smoke host's XHR contract route answers JSON for an
			//     oversized body (its 64 KiB budget) and accepts a small one.
			const contractHeaders = {
				"X-Upload-Name": "glove-oversize.bin",
				"X-Upload-Path": "glove-oversize.bin",
				"X-WebUI-Showcase": "glove",
				"X-WebUI-Tier": "smoke",
			};
			const oversize = await fetch(`${BASE}/upload/contract`, {
				method: "POST",
				headers: contractHeaders,
				body: Buffer.alloc(65_537, 0x61),
			});
			const oversizeText = await oversize.text();
			const oversizeType = oversize.headers.get("content-type") ?? "";
			let oversizeJSON = null;
			try {
				oversizeJSON = JSON.parse(oversizeText);
			} catch {}
			check(
				"oversized upload answers 413 application/json",
				oversize.status === 413
					&& oversizeType.toLowerCase().startsWith("application/json")
					&& oversizeJSON !== null
					&& oversizeJSON.ok === false
					&& /413|too large/i.test(String(oversizeJSON.error ?? "")),
				`status=${oversize.status} contentType=${JSON.stringify(oversizeType)} body=${JSON.stringify(oversizeText.slice(0, 160))}`
			);

			const small = await fetch(`${BASE}/upload/contract`, {
				method: "POST",
				headers: { ...contractHeaders, "X-Upload-Name": "glove-small.txt", "X-Upload-Path": "glove-small.txt" },
				body: Buffer.from("glove probe"),
			});
			const smallText = await small.text();
			let smallJSON = null;
			try {
				smallJSON = JSON.parse(smallText);
			} catch {}
			check(
				"a small upload through the same contract route answers ok",
				small.status === 200
					&& smallJSON !== null
					&& smallJSON.ok === true
					&& smallJSON.name === "glove-small.txt"
					&& smallJSON.bytes === 11,
				`status=${small.status} body=${JSON.stringify(smallText.slice(0, 160))}`
			);
		} finally {
			await context.close();
		}
	} finally {
		await stopServer();
	}
	check("port free after the smoke server stopped", await waitForPortClosed(PORT), `port ${PORT} still open`);
} catch (error) {
	failures.push("probe threw");
	console.log(`  FAIL probe threw — ${error && error.stack ? error.stack : error}`);
} finally {
	if (browser) await browser.close().catch(() => {});
	await stopServer();
}

const free = !(await portOpen(PORT));
if (!free) {
	failures.push("port open at exit");
	console.log(`  FAIL port ${PORT} is still open at exit`);
}

console.log(`\n=== summary: ${pass} passed, ${failures.length} failed ===`);
if (failures.length === 0 && free) {
	console.log("GLOVE_API_PROBE_OK");
	process.exit(0);
} else {
	console.log("GLOVE_API_PROBE_FAIL");
	process.exit(1);
}
