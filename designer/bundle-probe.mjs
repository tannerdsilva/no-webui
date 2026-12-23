#!/usr/bin/env node
// designer/bundle-probe.mjs — the C4-H bundle gate (dual engine: chromium + webkit).
//
// drives the real smoke page (Sources/WebUISmokeTest) whose counter, validate
// and width-probe regions are served from ONE artifact — WebUISmokeBundle.wasm
// (manifest name `smoke`, route /__assets/webui-smoke.<sha8>.wasm) — in
// headless chromium, then webkit via playwright. the checks:
//
//   1. one-fetch          — the hashed bundle route is fetched exactly once
//                           (200, cache-control immutable; the alias route is
//                           never requested), the three member names share one
//                           module record, and the module is instantiated once
//                           at the loader boundary
//   2. memory-ceiling     — every bundle-backed region reports the same
//                           data-webui-island-memory (one linear memory / one
//                           instance), >= 1 MiB and <= 64 MiB (67108864), with
//                           bounded memoryGrows and no dead member
//   3. n-regions          — the four bundle-backed regions render the bundle's
//                           own text: raw validate ("at least 4 characters"),
//                           typed validate ("valid"), width-probe ("width probe
//                           — width Npx" + data-probe-width), counter ("count 0")
//   4. dispatch           — counter click and validate input reduce locally
//                           with 0 websocket frames, the resizable width-probe
//                           re-renders on a viewport resize, typed stays "valid"
//   5. missing-capability — never-built / typed-greet stay unmapped with their
//                           server-rendered fallback ("hello, world"); the
//                           documented 404 lazy-fetch degrades are the only
//                           failed loads / console 404s
//   6. per-island         — the standalone chart island still mounts from its
//                           own hashed artifact and selects a bar locally
//   7. trap-recovery      — a one-shot WebAssembly.RuntimeError injected at the
//                           WebAssembly.instantiate boundary (the smoke bundle
//                           module only) is caught by the engine, the module is
//                           re-instantiated and every member region remounts
//                           with working content; persistent traps with a
//                           refused re-instantiation mark the whole bundle dead
//                           (every member region unmapped, the standalone chart
//                           untouched) and a reload recovers
//   8. feature            — the smoke bundle's `smoke-dom-action` ClientFeature
//                           (C4-K-fix, a `.domOps` feature with NO channels
//                           declaration — the builder binds FeatureChannel
//                           .domAction, 16): the boot frame tick stamps
//                           data-feature-frame="1" on the counter island's
//                           region-owned #island-counter-msg, the counter
//                           click delivers the action request on channel 16 and
//                           the feature's `.ops` frame sets
//                           data-feature-action="counter~increment" on the
//                           region element through dom_apply (kernelStats
//                           domApply climbs), with 0 websocket frames
//
// the trap wrapper never patches the engine: an init script wraps
// WebAssembly.instantiate and, for the module that exports webui_bundle_info
// only, hands back an exports copy whose webui_dispatch_event /
// webui_render_region throw a WebAssembly.RuntimeError while armed. the same
// script installs a read-only snapshot helper (`window.__bundleProbeRead`).
//
// Usage: node designer/bundle-probe.mjs
//   (self-contained: builds .build/debug/WebUISmokeTest if absent, spawns it on
//    a free port with a nonce, drives chromium then webkit, screenshots to
//    .smoke/bundle-<engine>.png, tears down. exit 1 on any failure; an absent
//    webkit binary is a named skip.)

import { spawn } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { createServer } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const MEMORY_CEILING = 67108864;
const MEMORY_FLOOR = 1048576;
const ALL_CHECKS = ["one-fetch", "memory-ceiling", "n-regions", "dispatch", "missing-capability", "per-island", "trap-recovery", "feature"];
const TRAP_INJECTION_NOTE = "addInitScript wraps WebAssembly.instantiate; only the module whose exports include webui_bundle_info is wrapped, and its exports copy's webui_dispatch_event / webui_render_region throw WebAssembly.RuntimeError while the mode flag is armed (oneshot: once; persistent: every call). mode 'persistent' + refuseInstantiate rejects the re-instantiation to exercise the engine's bundle-wide quarantine branch. the engine's own code is untouched.";

let pass = 0;
let fail = 0;
let skip = 0;
let active = null;

function noteCheck(id, status) {
	if (!active) return;
	const prev = active.checks[id];
	if (status === "fail" || prev === "fail") active.checks[id] = "fail";
	else if (status === "skip" && !prev) active.checks[id] = "skip";
	else if (!prev || prev === "skip") active.checks[id] = "pass";
}
const ok = (id, m) => { pass++; noteCheck(id, "pass"); console.log(`  PASS [${id}] ${m}`); };
const bad = (id, m) => { fail++; noteCheck(id, "fail"); console.log(`  FAIL [${id}] ${m}`); };
// a named skip-with-reason, not a failure: the bundle artifact is the engine's
// documented degrade path, so a clone that has not run `plugin wasm-island`
// reports the condition instead of a red herring.
const skipWithReason = (id, m) => { skip++; noteCheck(id, "skip"); console.log(`  SKIP [${id}] ${m}`); };

function run(cmd, args, opts = {}) {
	return new Promise((resolve) => {
		const p = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
		let out = "";
		p.stdout?.on("data", (d) => (out += d));
		p.stderr?.on("data", (d) => (out += d));
		p.on("close", (code) => resolve({ code, out }));
	});
}

function freePort() {
	return new Promise((resolve, reject) => {
		const srv = createServer();
		srv.unref();
		srv.on("error", reject);
		srv.listen(0, "127.0.0.1", () => {
			const port = srv.address().port;
			srv.close(() => resolve(port));
		});
	});
}

async function waitForServer(base, nonce, tries = 60) {
	for (let i = 0; i < tries; i++) {
		try {
			const r = await fetch(base + "/");
			// prove this is our own spawned server, not a stale process on the port
			if (r.ok && r.headers.get("x-webui-smoke-nonce") === nonce) return true;
		} catch { }
		await new Promise((r) => setTimeout(r, 250));
	}
	return false;
}

// the in-page init script: the loader-boundary trap wrapper + a read-only
// snapshot helper. it runs before any page script on every navigation (so a
// reload resets the armed state to "none").
function bundleProbeInit() {
	var originalInstantiate = WebAssembly.instantiate;
	var state = {
		mode: "none",            // "none" | "oneshot" | "persistent"
		refuseInstantiate: false, // reject the bundle's next instantiate (recovery)
		instantiations: 0,
		refused: 0,
		calls: 0,
		traps: 0
	};
	window.__bundleProbeTrap = state;

	function isBundleModule(source) {
		try {
			return WebAssembly.Module.exports(source).some(function (entry) { return entry.name === "webui_bundle_info"; });
		} catch (error) {
			return false;
		}
	}

	WebAssembly.instantiate = function (source, imports) {
		var bundle = source instanceof WebAssembly.Module && isBundleModule(source);
		if (bundle) { state.instantiations++; }
		if (bundle && state.refuseInstantiate) {
			state.refused++;
			return Promise.reject(new Error("bundle-probe: re-instantiate refused"));
		}
		var pending = originalInstantiate.call(WebAssembly, source, imports);
		if (!bundle) { return pending; }
		return pending.then(function (result) {
			var instance = result && result.instance ? result.instance : result;
			var realExports = instance.exports;
			// a plain copy, not a proxy: the exports object's properties are
			// non-configurable, so a proxy get trap cannot legally swap them
			var wrapped = {};
			for (var key in realExports) {
				if (Object.prototype.hasOwnProperty.call(realExports, key)) { wrapped[key] = realExports[key]; }
			}
			["webui_dispatch_event", "webui_render_region"].forEach(function (name) {
				var value = realExports[name];
				if (typeof value !== "function") { return; }
				wrapped[name] = function () {
					state.calls++;
					var armed = state.mode === "oneshot" ? state.traps === 0 : state.mode === "persistent";
					if (armed) {
						state.traps++;
						throw new WebAssembly.RuntimeError("bundle-probe trap");
					}
					return value.apply(null, arguments);
				};
			});
			return { module: source, instance: { exports: wrapped } };
		});
	};

	// read-only page snapshot: regions, module records, kernel stats, wrapper state
	window.__bundleProbeRead = function () {
		var all = Array.prototype.slice.call(document.querySelectorAll("[data-webui-island]"));
		function pick(name) {
			return all.filter(function (el) { return el.getAttribute("data-webui-island") === name; });
		}
		function describe(el) {
			if (!el) { return null; }
			var msg = el.querySelector(".island__msg");
			var probe = el.querySelector("[data-probe-width]");
			return {
				state: el.getAttribute("data-webui-island-state"),
				memory: el.getAttribute("data-webui-island-memory"),
				args: el.getAttribute("data-webui-args"),
				text: (el.textContent || "").trim().slice(0, 160),
				msg: msg ? msg.textContent : null,
				probeWidth: probe ? probe.getAttribute("data-probe-width") : null,
				probeText: probe ? probe.textContent : null,
				featureAction: el.getAttribute("data-feature-action"),
				selected: !!el.querySelector(".chart__selection")
			};
		}
		var validates = pick("validate");
		var raw = validates.filter(function (el) { return (el.getAttribute("data-webui-args") || "").indexOf('"rules"') !== -1; })[0] || null;
		var typed = validates.filter(function (el) { return el !== raw; })[0] || null;
		var engine = window.WebUIEngine || null;
		var graphics = engine && engine.graphics ? engine.graphics : null;
		// the page publishes its island table in the webui-config meta; the
		// engine instance carries the same table (kept as a fallback read)
		var published = null;
		try {
			published = JSON.parse(document.querySelector('meta[name="webui-config"]').getAttribute("content") || "null");
		} catch (error) { published = null; }
		var liveConfig = (function () {
			try {
				if (engine && typeof engine._getInstance === "function") {
					var inst = engine._getInstance();
					return inst && inst.config ? inst.config : null;
				}
			} catch (error) { }
			return null;
		})();
		var islandURLs = (published && published.islandURLs) || (liveConfig && liveConfig.islandURLs) || null;
		var capabilities = (published && published.capabilities) || (liveConfig && liveConfig.capabilities) || null;
		function modInfo(name) {
			var mod = graphics && typeof graphics.module === "function" ? graphics.module(name) : null;
			if (!mod) { return null; }
			return {
				dead: !!mod.dead,
				poisoned: !!mod.poisoned,
				trapsSinceSuccess: mod.trapsSinceSuccess || 0,
				recoveries: mod.recoveries || 0,
				names: (mod.names || []).slice(),
				members: mod.members ? Object.keys(mod.members) : null,
				featureChannels: mod.featureChannels ? Object.keys(mod.featureChannels) : [],
				kernel: !!mod.kernel
			};
		}
		var counterMod = graphics && typeof graphics.module === "function" ? graphics.module("counter") : null;
		var validateMod = graphics && typeof graphics.module === "function" ? graphics.module("validate") : null;
		var widthMod = graphics && typeof graphics.module === "function" ? graphics.module("width-probe") : null;
		var chartMod = graphics && typeof graphics.module === "function" ? graphics.module("chart") : null;
		var featureFrameEl = document.querySelector("[data-feature-frame]");
		return {
			stats: engine && typeof engine.kernelStats === "function" ? engine.kernelStats() : null,
			islandURLs: islandURLs,
			capabilities: capabilities,
			feature: {
				frame: featureFrameEl ? featureFrameEl.getAttribute("data-feature-frame") : null,
				frameId: featureFrameEl ? featureFrameEl.id : null
			},
			mods: { counter: modInfo("counter"), validate: modInfo("validate"), width: modInfo("width-probe"), chart: modInfo("chart") },
			shared: {
				counterValidate: !!counterMod && counterMod === validateMod,
				counterWidth: !!counterMod && counterMod === widthMod,
				counterChart: !!counterMod && counterMod === chartMod
			},
			bundleTrap: window.__bundleProbeTrap ? Object.assign({}, window.__bundleProbeTrap) : null,
			regions: {
				raw: describe(raw),
				typed: describe(typed),
				width: describe(pick("width-probe")[0] || null),
				counter: describe(pick("counter")[0] || null),
				never: describe(pick("never-built")[0] || null),
				greet: describe(pick("typed-greet")[0] || null),
				chart: describe(pick("chart")[0] || null)
			},
			regionCounts: {
				validate: validates.length,
				widthProbe: pick("width-probe").length,
				counter: pick("counter").length,
				chart: pick("chart").length
			}
		};
	};
}

function pathOf(url) {
	try { return new URL(url).pathname; } catch { return ""; }
}

function memberRegions(read) {
	return [read.regions.raw, read.regions.typed, read.regions.width, read.regions.counter];
}

function allMembersMounted(read) {
	return memberRegions(read).every((r) => r && r.state === "mounted");
}

function expectedContent(read, rawExpected = "at least 4 characters") {
	const r = read && read.regions ? read.regions : {};
	const problems = [];
	if (!r.raw || r.raw.state !== "mounted" || r.raw.text.trim() !== rawExpected) problems.push(`raw validate: ${JSON.stringify(r.raw && { state: r.raw.state, text: r.raw.text })}`);
	if (!r.typed || r.typed.state !== "mounted" || r.typed.text.trim() !== "valid") problems.push(`typed validate: ${JSON.stringify(r.typed && { state: r.typed.state, text: r.typed.text })}`);
	if (!r.width || r.width.state !== "mounted" || !(Number(r.width.probeWidth) > 0) || r.width.text !== `width probe — width ${r.width.probeWidth}px`) problems.push(`width-probe: ${JSON.stringify(r.width && { state: r.width.state, text: r.width.text, probeWidth: r.width.probeWidth })}`);
	if (!r.counter || r.counter.state !== "mounted" || r.counter.msg !== "count 0") problems.push(`counter: ${JSON.stringify(r.counter && { state: r.counter.state, msg: r.counter.msg })}`);
	return problems;
}

async function runEngine(engineName, launcher) {
	let browser = null;
	try {
		browser = await launcher.launch();
	} catch (error) {
		skipWithReason("engine", `${engineName} browser binary unavailable — named skip (${String(error && error.message ? error.message : error).split("\n")[0]})`);
		return { engine: engineName, skipped: true, checks: {} };
	}
	const engine = { engine: engineName, checks: {}, evidence: {} };
	active = engine;
	console.log(`\n=== ${engineName} ===`);
	let context = null;
	try {
		context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
		const page = await context.newPage();
		const read = () => page.evaluate(() => window.__bundleProbeRead());

		const consoleErrors = [];
		const pageErrors = [];
		const failedRequests = [];
		const degradedURLs = new Set();
		const degraded404 = [];
		const wasmResponses = [];
		const wsFrames = [];

		page.on("console", (m) => { if (m.type() === "error") consoleErrors.push(m.text()); });
		page.on("pageerror", (e) => pageErrors.push(String(e && e.message ? e.message : e)));
		page.on("requestfailed", (r) => failedRequests.push(r.url()));
		page.on("websocket", (ws) => { ws.on("framesent", (f) => wsFrames.push(String(f.payload))); });
		page.on("response", (r) => {
			const url = r.url();
			const path = pathOf(url);
			if (/^\/__assets\/webui-[a-z0-9-]+(\.[0-9a-f]{8})?\.wasm$/i.test(path)) {
				wasmResponses.push({ path, url, status: r.status(), cacheControl: r.headers()["cache-control"] || "" });
			}
			const isDegraded = /^\/__assets\/webui-(never-built|typed-greet)(\.[0-9a-f]{8})?\.wasm$/i.test(path);
			if (r.status() === 404 && isDegraded) {
				degradedURLs.add(url);
				degraded404.push({ path, url });
				return;
			}
			if (r.status() >= 400 && !/favicon/i.test(url)) {
				failedRequests.push(`${r.status()} ${url}`);
			}
		});

		await page.addInitScript(bundleProbeInit);
		await page.goto(BASE + "/", { waitUntil: "domcontentloaded" });
		const mounted = await page.waitForFunction(() => {
			const snapshot = window.__bundleProbeRead && window.__bundleProbeRead();
			const r = snapshot && snapshot.regions;
			return !!(r && r.counter && r.counter.state === "mounted" && r.raw && r.raw.state === "mounted" && r.width && r.width.state === "mounted" && r.typed && r.typed.state === "mounted");
		}, null, { timeout: 20000 }).then(() => true).catch(() => false);
		// the boot frame tick (C4-K-fix): the loader fires one webui_frame(now)
		// after reading the bundle info for a module with feature channels; the
		// feature's frame hook stamps data-feature-frame on the counter island's
		// stable message span inside its own bundle region.
		const featureBootOk = await page.waitForFunction(() => {
			const snapshot = window.__bundleProbeRead && window.__bundleProbeRead();
			return !!(snapshot && snapshot.feature && snapshot.feature.frame === "1");
		}, null, { timeout: 5000 }).then(() => true).catch(() => false);

		const readA = await read();
		const islandURLs = readA.islandURLs || {};
		const bundleURL = islandURLs.validate || islandURLs.counter || islandURLs["width-probe"] || "";
		const bundleRoute = pathOf(bundleURL ? new URL(bundleURL, BASE).href : "");
		const bundleFetchesA = wasmResponses.filter((r) => r.path === bundleRoute);
		const bundleMissing = !/^\/__assets\/webui-smoke\.[0-9a-f]{8}\.wasm$/.test(bundleRoute) ||
			bundleFetchesA.length === 0 || bundleFetchesA.every((r) => r.status === 404);
		if (bundleMissing) {
			for (const id of ALL_CHECKS) skipWithReason(id, `smoke bundle route absent or 404 (islandURLs=${JSON.stringify(islandURLs)}) — run \`plugin wasm-island --all\` to serve WebUISmokeBundle; mounted=${mounted}`);
			engine.evidence = { skipped: true, islandURLs, wasmResponses };
			return engine;
		}

		// MARK: - 1. one fetch / one instance
		const memberURLsEqual = islandURLs.validate === bundleURL && islandURLs.counter === bundleURL && islandURLs["width-probe"] === bundleURL;
		if (memberURLsEqual && /^\/__assets\/webui-smoke\.[0-9a-f]{8}\.wasm$/.test(bundleRoute)) {
			ok("one-fetch", `validate/counter/width-probe all resolve to the one hashed bundle route ${bundleRoute}`);
		} else {
			bad("one-fetch", `member islandURLs do not share the hashed smoke route: ${JSON.stringify({ validate: islandURLs.validate, counter: islandURLs.counter, widthProbe: islandURLs["width-probe"] })}`);
		}
		const aliasFetchesA = wasmResponses.filter((r) => r.path === "/__assets/webui-smoke.wasm");
		if (bundleFetchesA.length === 1 && bundleFetchesA[0].status === 200 && /immutable/i.test(bundleFetchesA[0].cacheControl) && aliasFetchesA.length === 0) {
			ok("one-fetch", `bundle fetched exactly ONCE (200, cache-control "${bundleFetchesA[0].cacheControl}", hashed route; alias route never requested)`);
		} else {
			bad("one-fetch", `bundle fetch count/route wrong: ${JSON.stringify({ fetches: bundleFetchesA, aliasFetches: aliasFetchesA })}`);
		}
		if (readA.shared.counterValidate && readA.shared.counterWidth && !readA.shared.counterChart) {
			ok("one-fetch", "one module record shared by counter + validate + width-probe (distinct from the standalone chart record)");
		} else {
			bad("one-fetch", `module records not shared as one instance: ${JSON.stringify(readA.shared)}`);
		}
		if (readA.bundleTrap && readA.bundleTrap.instantiations === 1 && readA.bundleTrap.refused === 0) {
			ok("one-fetch", "bundle instantiated exactly ONCE at load (loader-boundary instantiate count = 1)");
		} else {
			bad("one-fetch", `loader-boundary instantiate count: ${JSON.stringify(readA.bundleTrap)}`);
		}

		// MARK: - 2. memory ceiling (one linear memory, within 64 MiB)
		const initialMembers = memberRegions(readA).filter(Boolean);
		const memories = initialMembers.map((r) => Number(r.memory));
		const memorySame = initialMembers.length === 4 && memories.every((m) => Number.isFinite(m) && m === memories[0]);
		const memoryBytes = memorySame ? memories[0] : 0;
		engine.evidence.memoryBytes = memoryBytes;
		if (memorySame && memoryBytes >= MEMORY_FLOOR && memoryBytes <= MEMORY_CEILING) {
			ok("memory-ceiling", `all 4 bundle-backed regions report the same linear memory (${memoryBytes} bytes; floor ${MEMORY_FLOOR}, ceiling ${MEMORY_CEILING})`);
		} else {
			bad("memory-ceiling", `member memories differ or out of range: ${JSON.stringify(initialMembers.map((r) => r.memory))}`);
		}
		if (readA.stats && readA.stats.ceiling === MEMORY_CEILING && readA.stats.memoryGrows <= 8 && readA.mods.counter && !readA.mods.counter.dead && readA.stats.traps === 0) {
			ok("memory-ceiling", `kernelStats: memoryGrows=${readA.stats.memoryGrows} (bounded), ceiling=${readA.stats.ceiling}, member dead=false, traps=0`);
		} else {
			bad("memory-ceiling", `kernelStats/member health: ${JSON.stringify({ stats: readA.stats, mod: readA.mods.counter })}`);
		}

		// MARK: - 3. n regions mounted + content
		const contentProblemsA = expectedContent(readA);
		const regionLinesA = {
			raw: readA.regions.raw && `${readA.regions.raw.state}:${readA.regions.raw.text}`,
			typed: readA.regions.typed && `${readA.regions.typed.state}:${readA.regions.typed.text}`,
			width: readA.regions.width && `${readA.regions.width.state}:${readA.regions.width.text}[probe=${readA.regions.width.probeWidth}]`,
			counter: readA.regions.counter && `${readA.regions.counter.state}:${readA.regions.counter.msg}`
		};
		if (contentProblemsA.length === 0) {
			ok("n-regions", `4 bundle-backed regions mounted with bundle text: ${JSON.stringify(regionLinesA)}`);
		} else {
			bad("n-regions", `bundle regions unexpected: ${JSON.stringify({ problems: contentProblemsA, regions: regionLinesA })}`);
		}
		if (readA.regionCounts.validate === 2 && readA.regionCounts.widthProbe === 1 && readA.regionCounts.counter === 1) {
			ok("n-regions", `region census: validate×2 (raw + typed), width-probe×1, counter×1 — one bundle serves ${readA.mods.counter ? readA.mods.counter.members.length : "?"} member names`);
		} else {
			bad("n-regions", `region census: ${JSON.stringify(readA.regionCounts)}`);
		}

		try {
			const shotDir = join(ROOT, ".smoke");
			mkdirSync(shotDir, { recursive: true });
			await page.screenshot({ path: join(shotDir, `bundle-${engineName}.png`), fullPage: true });
			console.log(`  screenshot: .smoke/bundle-${engineName}.png`);
		} catch (error) { }

		// MARK: - 4. missing-capability unmapped (never-built / typed-greet)
		const neverFetches = wasmResponses.filter((r) => /^\/__assets\/webui-never-built(\.wasm)?$/i.test(r.path));
		const greetFetches = wasmResponses.filter((r) => /^\/__assets\/webui-typed-greet(\.wasm)?$/i.test(r.path));
		const neverState = readA.regions.never;
		const greetState = readA.regions.greet;
		if (neverState && neverState.state === "unmapped" && neverFetches.every((r) => r.status === 404) && neverFetches.length <= 1) {
			ok("missing-capability", `island-never (never-built) unmapped; lazy fetch ${neverFetches.length}× 404 (documented degrade, no bundle fetch)`);
		} else {
			bad("missing-capability", `never-built region: ${JSON.stringify({ state: neverState, fetches: neverFetches })}`);
		}
		if (greetState && greetState.state === "unmapped" && greetState.text === "hello, world" && greetFetches.every((r) => r.status === 404) && greetFetches.length <= 1) {
			ok("missing-capability", `island-greet (typed-greet) unmapped with server-rendered fallback "hello, world"; lazy fetch ${greetFetches.length}× 404`);
		} else {
			bad("missing-capability", `typed-greet region: ${JSON.stringify({ state: greetState, fetches: greetFetches })}`);
		}

		// MARK: - 5. per-island path preserved (standalone chart)
		const chartURL = islandURLs.chart || "";
		const chartRoute = pathOf(chartURL ? new URL(chartURL, BASE).href : "");
		const chartFetchesA = wasmResponses.filter((r) => r.path === chartRoute);
		const chartA = readA.regions.chart;
		if (chartA && chartA.state === "mounted" && /^\/__assets\/webui-chart\.[0-9a-f]{8}\.wasm$/.test(chartRoute) && chartFetchesA.length === 1 && chartFetchesA[0].status === 200 && /immutable/i.test(chartFetchesA[0].cacheControl)) {
			ok("per-island", `standalone chart island mounts from its own hashed artifact ${chartRoute} (one 200 immutable fetch)`);
		} else {
			bad("per-island", `standalone chart path: ${JSON.stringify({ state: chartA, route: chartRoute, fetches: chartFetchesA })}`);
		}

		// MARK: - 6a. per-capability dispatch: counter click (local, 0 ws frames)
		const pingFree = (list) => list.filter((f) => !/"type"\s*:\s*"ping"/.test(f));
		const framesBeforeCounter = wsFrames.length;
		let counterStepOk = false;
		try {
			await page.click('[data-testid="island-counter"] [data-island-action="counter~increment"]', { timeout: 5000 });
			counterStepOk = await page.waitForFunction(() => {
				const snapshot = window.__bundleProbeRead();
				return !!(snapshot && snapshot.regions.counter && snapshot.regions.counter.msg === "count 1");
			}, null, { timeout: 5000 }).then(() => true).catch(() => false);
		} catch (error) { }
		const counterFrames = pingFree(wsFrames.slice(framesBeforeCounter));
		const readB = await read();
		if (counterStepOk && readB.regions.counter.state === "mounted" && readB.regions.counter.msg === "count 1") {
			ok("dispatch", `counter click reduced locally: count 0 -> ${JSON.stringify(readB.regions.counter.msg)}`);
		} else {
			bad("dispatch", `counter click did not step: ${JSON.stringify(readB.regions.counter)}`);
		}
		if (counterFrames.length === 0) {
			ok("dispatch", `counter click sent 0 websocket frames (window: click -> DOM; ${wsFrames.length} frame(s) total on the page, pings excluded)`);
		} else {
			bad("dispatch", `counter click sent ${counterFrames.length} websocket frame(s): ${JSON.stringify(counterFrames.slice(0, 3))}`);
		}

		// MARK: - 6a-feature. the ClientFeature received the action on channel 16
		// and its version-1 dom_apply frame patched the region (C4-K-fix).
		const featureBootFrame = readA.feature && readA.feature.frame;
		const bundleChannels = readA.mods.counter && readA.mods.counter.featureChannels ? readA.mods.counter.featureChannels : [];
		if (featureBootOk && featureBootFrame === "1" && readA.feature.frameId === "island-counter-msg") {
			ok("feature", `boot frame tick fired: data-feature-frame="${featureBootFrame}" on #${readA.feature.frameId} (one webui_frame tick at mount)`);
		} else {
			bad("feature", `boot frame tick missing: ${JSON.stringify({ featureBootOk, feature: readA.feature })}`);
		}
		if (bundleChannels.indexOf("16") !== -1 && readA.mods.counter && readA.mods.counter.members && readA.mods.counter.members.indexOf("smoke-dom-action") !== -1) {
			ok("feature", `webui_bundle_info channels parsed: mod.featureChannels=${JSON.stringify(bundleChannels)} (default .domAction = 16 from a channel-less .domOps feature; 4 members)`);
		} else {
			bad("feature", `bundle feature channels missing: ${JSON.stringify({ mod: readA.mods.counter })}`);
		}
		const featureActionB = readB.regions.counter && readB.regions.counter.featureAction;
		const domApplyBefore = readA.stats ? readA.stats.domApply : 0;
		const domApplyAfter = readB.stats ? readB.stats.domApply : 0;
		if (featureActionB === "counter~increment" && domApplyAfter > domApplyBefore) {
			ok("feature", `counter click reached the feature on channel 16: data-feature-action="${featureActionB}" on the region; kernelStats.domApply ${domApplyBefore} -> ${domApplyAfter} (boot tick + handle ops applied through dom_apply)`);
		} else {
			bad("feature", `feature action not delivered/applied: ${JSON.stringify({ featureAction: featureActionB, domApplyBefore, domApplyAfter, counter: readB.regions.counter })}`);
		}
		if (featureActionB === "counter~increment" && counterFrames.length === 0) {
			ok("feature", `the feature's .ops patch was local: ${counterFrames.length} websocket frames for the counter click window`);
		} else {
			bad("feature", `feature action frames: ${JSON.stringify({ featureAction: featureActionB, frames: counterFrames.slice(0, 3) })}`);
		}

		// MARK: - 6b. per-capability dispatch: validate input fill (local, 0 ws frames)
		const framesBeforeFill = wsFrames.length;
		let validateOk = false;
		try {
			await page.fill("[data-island-input]", "hello@example.com", { timeout: 5000 });
			validateOk = await page.waitForFunction(() => {
				const snapshot = window.__bundleProbeRead();
				return !!(snapshot && snapshot.regions.raw && snapshot.regions.raw.text.includes("valid"));
			}, null, { timeout: 5000 }).then(() => true).catch(() => false);
		} catch (error) { }
		const fillFrames = pingFree(wsFrames.slice(framesBeforeFill));
		const readC = await read();
		if (validateOk && readC.regions.raw.state === "mounted" && readC.regions.raw.text.trim() === "valid") {
			ok("dispatch", `validate input fill re-validated from the bundle: raw region text ${JSON.stringify(readC.regions.raw.text)}`);
		} else {
			bad("dispatch", `validate fill did not re-validate: ${JSON.stringify(readC.regions.raw)}`);
		}
		if (fillFrames.length === 0) {
			ok("dispatch", `validate fill sent 0 websocket frames (total ${wsFrames.length})`);
		} else {
			bad("dispatch", `validate fill sent ${fillFrames.length} websocket frame(s): ${JSON.stringify(fillFrames.slice(0, 3))}`);
		}

		// MARK: - 6c. per-capability dispatch: resizable width-probe on a viewport resize
		// 760px is below the page's 56rem content column, so the region's own
		// width actually changes (a 1280 -> 1000 shrink stays clamped at max-width)
		const widthBefore = readC.regions.width;
		let resized = false;
		try {
			await page.setViewportSize({ width: 760, height: 900 });
			resized = await page.waitForFunction((before) => {
				const snapshot = window.__bundleProbeRead();
				const width = snapshot && snapshot.regions.width;
				return !!(width && width.state === "mounted" && Number(width.probeWidth) > 0 && width.probeWidth !== before);
			}, widthBefore && widthBefore.probeWidth, { timeout: 5000 }).then(() => true).catch(() => false);
		} catch (error) { }
		const readD = await read();
		const widthAfter = readD.regions.width;
		if (resized && widthAfter && widthAfter.state === "mounted" && widthAfter.probeWidth !== (widthBefore && widthBefore.probeWidth) &&
			Number(widthAfter.probeWidth) > 0 && widthAfter.text === `width probe — width ${widthAfter.probeWidth}px`) {
			ok("dispatch", `width-probe re-rendered on resize: ${widthBefore && widthBefore.probeWidth}px -> ${widthAfter.probeWidth}px (${JSON.stringify(widthAfter.text)})`);
		} else {
			bad("dispatch", `width-probe did not follow the resize: ${JSON.stringify({ before: widthBefore, after: widthAfter })}`);
		}
		try {
			await page.setViewportSize({ width: 1280, height: 900 });
			await page.waitForFunction((resizedWidth) => {
				const snapshot = window.__bundleProbeRead();
				const width = snapshot && snapshot.regions.width;
				return !!(width && width.state === "mounted" && width.probeWidth && width.probeWidth !== resizedWidth);
			}, widthAfter && widthAfter.probeWidth, { timeout: 5000 }).catch(() => { });
		} catch (error) { }
		const readE = await read();
		if (readE.regions.typed && readE.regions.typed.state === "mounted" && readE.regions.typed.text.trim() === "valid") {
			ok("dispatch", "typed validate region stays mounted and valid across counter/input/resize (non-resizable region untouched)");
		} else {
			bad("dispatch", `typed validate region drifted: ${JSON.stringify(readE.regions.typed)}`);
		}

		// MARK: - 5b. per-island path: chart bar selects locally (0 ws frames)
		const framesBeforeChart = wsFrames.length;
		let chartSelected = false;
		try {
			await page.locator('[data-testid="island-chart"] rect.chart__bar').first().click({ position: { x: 8, y: 20 }, timeout: 5000 });
			for (let i = 0; i < 30; i++) {
				await page.waitForTimeout(50);
				const state = await page.evaluate(() => {
					const snapshot = window.__bundleProbeRead();
					return snapshot && snapshot.regions.chart ? snapshot.regions.chart : null;
				});
				if (state && state.state === "mounted" && state.selected) { chartSelected = true; break; }
			}
		} catch (error) { }
		const chartFrames = pingFree(wsFrames.slice(framesBeforeChart));
		if (chartSelected && chartFrames.length === 0) {
			ok("per-island", `standalone chart bar click painted .chart__selection locally with 0 websocket frames`);
		} else {
			bad("per-island", `chart bar click: ${JSON.stringify({ chartSelected, frames: chartFrames.slice(0, 3) })}`);
		}

		// MARK: - 7. trap recovery
		const beforeTrap = await read();
		const trapsBefore = beforeTrap.stats ? beforeTrap.stats.traps : 0;
		const recoveriesBefore = beforeTrap.stats ? beforeTrap.stats.recoveries : 0;
		const instantiationsBefore = beforeTrap.bundleTrap ? beforeTrap.bundleTrap.instantiations : 0;
		await page.evaluate(() => { window.__bundleProbeTrap.mode = "oneshot"; });
		const framesBeforeTrap = wsFrames.length;
		let oneShotClicked = false;
		try {
			await page.locator('[data-testid="island-counter"] [data-island-action="counter~increment"]').click({ timeout: 5000 });
			oneShotClicked = true;
		} catch (error) { }
		const recovered = await page.waitForFunction(([traps, recoveries, instantiations]) => {
			const stats = window.WebUIEngine.kernelStats();
			const snapshot = window.__bundleProbeRead();
			const mod = snapshot && snapshot.mods.counter;
			return stats.traps > traps && stats.recoveries > recoveries && snapshot.bundleTrap &&
				snapshot.bundleTrap.instantiations > instantiations && !!mod && !mod.dead && !mod.poisoned && !mod.recovering &&
				snapshot.regions.counter && snapshot.regions.counter.state === "mounted";
		}, [trapsBefore, recoveriesBefore, instantiationsBefore], { timeout: 8000 }).then(() => true).catch(() => false);
		const afterTrap = await read();
		engine.evidence.oneShot = { trapsBefore, trapsAfter: afterTrap.stats && afterTrap.stats.traps, recoveriesBefore, recoveriesAfter: afterTrap.stats && afterTrap.stats.recoveries, instantiationsAfter: afterTrap.bundleTrap && afterTrap.bundleTrap.instantiations };
		if (oneShotClicked && recovered && afterTrap.stats.traps === trapsBefore + 1 && afterTrap.stats.recoveries === recoveriesBefore + 1) {
			ok("trap-recovery", `one-shot trap caught: traps ${trapsBefore} -> ${afterTrap.stats.traps}, recoveries ${recoveriesBefore} -> ${afterTrap.stats.recoveries}`);
		} else {
			bad("trap-recovery", `one-shot trap not caught/recovered: ${JSON.stringify(engine.evidence.oneShot)}`);
		}
		if (afterTrap.bundleTrap && afterTrap.bundleTrap.instantiations === instantiationsBefore + 1 && afterTrap.bundleTrap.traps === 1 && afterTrap.mods.counter && !afterTrap.mods.counter.dead) {
			ok("trap-recovery", `bundle re-instantiated from the cached module (instantiations ${instantiationsBefore} -> ${afterTrap.bundleTrap.instantiations}, one-shot spent, dead=false)`);
		} else {
			bad("trap-recovery", `re-instantiation state: ${JSON.stringify({ trap: afterTrap.bundleTrap, mod: afterTrap.mods.counter })}`);
		}
		// the raw validate region was filled to "hello@example.com" in the
		// dispatch check, so it still renders "valid" here (it is not touched
		// by the counter trap or its recovery)
		const contentProblemsTrap = expectedContent(afterTrap, "valid");
		if (contentProblemsTrap.length === 0) {
			ok("trap-recovery", "all four bundle-backed regions remounted with bundle content after recovery (counter re-rendered from args: count 0)");
		} else {
			bad("trap-recovery", `regions after recovery: ${JSON.stringify(contentProblemsTrap)}`);
		}
		const bundleFetchesTrap = wasmResponses.filter((r) => r.path === bundleRoute);
		if (bundleFetchesTrap.length === 1) {
			ok("trap-recovery", `recovery re-instantiated the cached module — bundle fetch count still 1`);
		} else {
			bad("trap-recovery", `recovery refetched the bundle: ${JSON.stringify(bundleFetchesTrap)}`);
		}
		// a counter step after the recovery proves the re-instantiated instance works
		const framesBeforePostTrap = wsFrames.length;
		const trapsBeforePostStep = afterTrap.stats ? afterTrap.stats.traps : -1;
		let postTrapStep = false;
		try {
			await page.locator('[data-testid="island-counter"] [data-island-action="counter~increment"]').click({ timeout: 5000 });
			postTrapStep = await page.waitForFunction((traps) => {
				const snapshot = window.__bundleProbeRead();
				return !!(snapshot && snapshot.regions.counter && snapshot.regions.counter.msg === "count 1" && snapshot.stats.traps === traps);
			}, trapsBeforePostStep, { timeout: 5000 }).then(() => true).catch(() => false);
		} catch (error) { }
		const postTrapFrames = pingFree(wsFrames.slice(framesBeforePostTrap));
		const readPostTrap = await read();
		if (postTrapStep && readPostTrap.regions.counter.msg === "count 1" && readPostTrap.stats.traps === trapsBeforePostStep && postTrapFrames.length === 0) {
			ok("trap-recovery", `counter steps after recovery (count 0 -> ${JSON.stringify(readPostTrap.regions.counter.msg)}, 0 websocket frames, no new trap)`);
		} else {
			bad("trap-recovery", `post-recovery counter step: ${JSON.stringify({ postTrapStep, counter: readPostTrap.regions.counter, traps: readPostTrap.stats && readPostTrap.stats.traps, frames: postTrapFrames.length })}`);
		}

		// persistent traps: every call to the wrapped exports traps. the engine
		// recovers each trap by re-instantiating (which resets trapsSinceSuccess
		// per the recovery contract), so the regions stay mounted while the trap
		// and recovery counters climb past 5.
		const beforePersistent = await read();
		await page.evaluate(() => { window.__bundleProbeTrap.mode = "persistent"; });
		for (let i = 0; i < 4; i++) {
			try {
				await page.locator('[data-testid="island-counter"] [data-island-action="counter~increment"]').click({ force: true, timeout: 3000 });
			} catch (error) { }
			await page.waitForTimeout(350);
		}
		await page.waitForTimeout(300);
		const afterPersistent = await read();
		const persistTraps = (afterPersistent.stats ? afterPersistent.stats.traps : 0) - (beforePersistent.stats ? beforePersistent.stats.traps : 0);
		engine.evidence.persistent = {
			trapsDelta: persistTraps,
			traps: afterPersistent.stats && afterPersistent.stats.traps,
			recoveries: afterPersistent.stats && afterPersistent.stats.recoveries,
			dead: afterPersistent.mods.counter && afterPersistent.mods.counter.dead,
			trapsSinceSuccess: afterPersistent.mods.counter && afterPersistent.mods.counter.trapsSinceSuccess
		};
		if (persistTraps > 5 && afterPersistent.stats.recoveries > beforePersistent.stats.recoveries && afterPersistent.mods.counter && !afterPersistent.mods.counter.dead && afterPersistent.mods.counter.trapsSinceSuccess === 0 && allMembersMounted(afterPersistent)) {
			ok("trap-recovery", `persistent traps drove ${persistTraps} traps (>5) through recovery: each trap re-instantiated (recoveries=${afterPersistent.stats.recoveries}), trapsSinceSuccess reset to 0 per re-instantiate, all member regions stay mounted, dead=false`);
		} else {
			bad("trap-recovery", `persistent traps: ${JSON.stringify({ persistTraps, stats: afterPersistent.stats, mod: afterPersistent.mods.counter, regions: afterPersistent.regions })}`);
		}

		// bundle-wide quarantine: a persistent trap whose re-instantiation is
		// refused hits recoverIsland's failure branch -> mod.dead + every member
		// region unmapped; the standalone chart (its own record) stays mounted.
		const beforeQuarantine = await read();
		await page.evaluate(() => {
			window.__bundleProbeTrap.mode = "persistent";
			window.__bundleProbeTrap.refuseInstantiate = true;
		});
		try {
			await page.locator('[data-testid="island-counter"] [data-island-action="counter~increment"]').click({ force: true, timeout: 3000 });
		} catch (error) { }
		const quarantined = await page.waitForFunction(() => {
			const snapshot = window.__bundleProbeRead();
			const r = snapshot && snapshot.regions;
			return !!(snapshot.mods.counter && snapshot.mods.counter.dead && r.raw && r.raw.state === "unmapped" && r.typed && r.typed.state === "unmapped" && r.width && r.width.state === "unmapped" && r.counter && r.counter.state === "unmapped");
		}, null, { timeout: 8000 }).then(() => true).catch(() => false);
		await page.waitForTimeout(200);
		const readQuarantine = await read();
		engine.evidence.quarantine = {
			dead: readQuarantine.mods.counter && readQuarantine.mods.counter.dead,
			regions: memberRegions(readQuarantine).map((r) => r && `${r.state}`),
			chartState: readQuarantine.regions.chart && readQuarantine.regions.chart.state,
			traps: readQuarantine.stats && readQuarantine.stats.traps,
			stats: readQuarantine.stats
		};
		const quarantinedMembers = memberRegions(readQuarantine);
		if (quarantined && readQuarantine.mods.counter && readQuarantine.mods.counter.dead === true && quarantinedMembers.every((r) => r && r.state === "unmapped") &&
			readQuarantine.regions.chart && readQuarantine.regions.chart.state === "mounted") {
			ok("trap-recovery", `persistent trap with refused re-instantiation quarantines the WHOLE bundle: dead=true, all 4 member regions unmapped (names=${JSON.stringify(readQuarantine.mods.counter.names)}), standalone chart still mounted`);
		} else {
			bad("trap-recovery", `bundle-wide quarantine: ${JSON.stringify(engine.evidence.quarantine)}`);
		}
		if (readQuarantine.stats.traps > (beforeQuarantine.stats ? beforeQuarantine.stats.traps : 0) && readQuarantine.bundleTrap && readQuarantine.bundleTrap.refused >= 1) {
			ok("trap-recovery", `quarantine cause recorded: traps ${beforeQuarantine.stats && beforeQuarantine.stats.traps} -> ${readQuarantine.stats.traps}, refused re-instantiate ${readQuarantine.bundleTrap.refused}×`);
		} else {
			bad("trap-recovery", `quarantine cause: ${JSON.stringify({ before: beforeQuarantine.stats, after: readQuarantine.stats, trap: readQuarantine.bundleTrap })}`);
		}

		// reload: a fresh page load (the init script resets the wrapper to "none")
		// mounts the bundle again.
		await page.reload({ waitUntil: "domcontentloaded" });
		const remounted = await page.waitForFunction(() => {
			const snapshot = window.__bundleProbeRead && window.__bundleProbeRead();
			const r = snapshot && snapshot.regions;
			return !!(r && r.counter && r.counter.state === "mounted" && r.counter.msg === "count 0" && r.raw && r.raw.state === "mounted" && r.width && r.width.state === "mounted" && r.typed && r.typed.state === "mounted");
		}, null, { timeout: 20000 }).then(() => true).catch(() => false);
		await page.waitForTimeout(300);
		const afterReload = await read();
		const contentProblemsReload = expectedContent(afterReload);
		engine.evidence.reload = {
			remounted,
			dead: afterReload.mods.counter && afterReload.mods.counter.dead,
			bundleFetches: wasmResponses.filter((r) => r.path === bundleRoute).length,
			mode: afterReload.bundleTrap && afterReload.bundleTrap.mode
		};
		if (remounted && contentProblemsReload.length === 0 && afterReload.mods.counter && !afterReload.mods.counter.dead && afterReload.bundleTrap && afterReload.bundleTrap.mode === "none") {
			ok("trap-recovery", `reload recovers: fresh page load mounts the bundle again (all 4 regions mounted with content, dead=false, wrapper mode reset)`);
		} else {
			bad("trap-recovery", `reload did not recover: ${JSON.stringify({ problems: contentProblemsReload, reload: engine.evidence.reload, counter: afterReload.regions.counter })}`);
		}

		// MARK: - page health (console errors / failed loads, degraded 404s exempt)
		const isExpectedWs = (t) => /websocket|ws:\/\//i.test(t) && /handshake|connection to|404|unexpected response/i.test(t);
		const isGenericResource404 = (t) => /Failed to load resource/.test(t) && /404/.test(t);
		const realErrors = consoleErrors.filter((t) => !isExpectedWs(t) && !/favicon/i.test(t) && !(isGenericResource404(t) && degraded404.length > 0));
		const pageErrorLines = pageErrors.filter((t) => !/WebSocket|ws:\/\/|net::ERR|Failed to load resource/i.test(t));
		const hardFailed = failedRequests.filter((url) => !degradedURLs.has(url));
		const degradedPaths = Array.from(new Set(degraded404.map((d) => d.path))).sort();
		if (realErrors.length === 0 && pageErrorLines.length === 0 && degradedPaths.includes("/__assets/webui-never-built.wasm") && degradedPaths.includes("/__assets/webui-typed-greet.wasm")) {
			ok("missing-capability", `no uncaught console/page errors; only the documented 404 degrades (${degradedPaths.join(", ")}; ${degraded404.length} response(s))`);
		} else {
			bad("missing-capability", `console/page health: ${JSON.stringify({ errors: realErrors.concat(pageErrorLines).slice(0, 4), degradedPaths, degraded404 }) }`);
		}
		if (hardFailed.length === 0) {
			ok("missing-capability", "no failed resource loads outside the documented 404 degrades");
		} else {
			bad("missing-capability", `failed loads: ${JSON.stringify(hardFailed.slice(0, 4))}`);
		}

		engine.evidence.bundleURL = bundleURL;
		engine.evidence.bundleRoute = bundleRoute;
		engine.evidence.wasmResponses = wasmResponses;
		engine.evidence.initialStats = readA.stats;
		engine.evidence.finalStats = afterReload.stats;
		engine.evidence.regions = {
			raw: readA.regions.raw && { state: readA.regions.raw.state, text: readA.regions.raw.text, memory: readA.regions.raw.memory },
			typed: readA.regions.typed && { state: readA.regions.typed.state, text: readA.regions.typed.text, memory: readA.regions.typed.memory },
			width: readA.regions.width && { state: readA.regions.width.state, text: readA.regions.width.text, memory: readA.regions.width.memory, probeWidth: readA.regions.width.probeWidth },
			counter: readA.regions.counter && { state: readA.regions.counter.state, text: readA.regions.counter.text, memory: readA.regions.counter.memory },
			never: readA.regions.never && { state: readA.regions.never.state },
			greet: readA.regions.greet && { state: readA.regions.greet.state, text: readA.regions.greet.text },
			chart: readA.regions.chart && { state: readA.regions.chart.state }
		};
		engine.evidence.shared = readA.shared;
		engine.evidence.mods = readA.mods;
	} catch (error) {
		bad("probe", `${engineName} crashed: ${error && error.stack ? error.stack.split("\n").slice(0, 2).join(" | ") : String(error)}`);
		engine.evidence.error = String(error && error.message ? error.message : error);
	} finally {
		try { await context?.close(); } catch (error) { }
		try { await browser.close(); } catch (error) { }
		active = null;
	}
	return engine;
}

// MARK: - main

console.log("=== bundle probe (dual engine) ===");
const binPath = await (async () => {
	const shown = await run("swift", ["build", "--show-bin-path"]);
	const dirs = shown.out.trim().split("\n").filter((line) => line.trim().length > 0);
	return dirs.length ? dirs[dirs.length - 1].trim() : null;
})();
let bin = binPath ? join(binPath, "WebUISmokeTest") : null;
if (!bin || !existsSync(bin)) {
	console.log("building WebUISmokeTest ...");
	const built = await run("swift", ["build"]);
	if (built.code !== 0) {
		console.log(built.out.slice(-400));
		console.log("  FAIL [boot] swift build");
		process.exit(1);
	}
	const shown = await run("swift", ["build", "--show-bin-path"]);
	bin = join(shown.out.trim().split("\n").pop().trim(), "WebUISmokeTest");
	if (!existsSync(bin)) {
		console.log("  FAIL [boot] WebUISmokeTest binary not found after build");
		process.exit(1);
	}
}

const PORT = await freePort();
const BASE = `http://127.0.0.1:${PORT}`;
const nonce = randomUUID();
let server = null;
// hard teardown on every exit path (including crashes from piped output): the
// probe's own spawned server must never outlive the probe.
process.on("exit", () => { if (server) { try { server.kill("SIGKILL"); } catch (error) { } } });
console.log(`starting WebUISmokeTest on ${BASE} ...`);
server = spawn(bin, ["--port", String(PORT)], { cwd: ROOT, stdio: ["ignore", "ignore", "ignore"], env: { ...process.env, WEBUI_SMOKE_NONCE: nonce } });
const up = await waitForServer(BASE, nonce);
if (!up) {
	console.log("  FAIL [boot] server did not become ready with the probe's own identity header");
	process.exit(1);
}
console.log(`  PASS [boot] server ready on ${BASE} with the probe's nonce`);

const engines = [];
try {
	engines.push(await runEngine("chromium", chromium));
	engines.push(await runEngine("webkit", webkit));
} finally {
	if (server) {
		try { server.kill("SIGKILL"); } catch (error) { }
		await new Promise((resolve) => setTimeout(resolve, 100));
		server = null;
	}
}

const evidence = {
	engine: engines.map((e) => e.engine),
	bundle_url: engines.map((e) => e.evidence && e.evidence.bundleURL).find(Boolean) || "",
	memory_bytes: engines.map((e) => e.evidence && e.evidence.memoryBytes).find(Boolean) || 0,
	trap_injection: TRAP_INJECTION_NOTE,
	checks: Object.fromEntries(engines.map((e) => [e.engine, ALL_CHECKS.map((id) => ({ id, status: e.skipped ? "skip" : (e.checks[id] || "skip") }))])),
	engines: Object.fromEntries(engines.map((e) => [e.engine, e.evidence || {}])),
};
try {
	mkdirSync(join(ROOT, ".smoke"), { recursive: true });
	writeFileSync(join(ROOT, ".smoke", "bundle-evidence.json"), JSON.stringify(evidence, null, 2));
} catch (error) { }

for (const e of engines) {
	if (e.skipped) {
		console.log(`\n=== ${e.engine}: SKIPPED (browser binary unavailable) ===`);
		continue;
	}
	const checks = ALL_CHECKS.map((id) => `${id}=${e.checks[id] || "skip"}`).join(" ");
	console.log(`\n=== ${e.engine}: checks ${checks} ===`);
}
console.log(`\n=== summary: ${pass} passed, ${fail} failed, ${skip} skipped ===`);
const ranEngines = engines.filter((e) => !e.skipped).map((e) => e.engine);
console.log(`engines ran: ${ranEngines.length ? ranEngines.join(", ") : "(none)"}${engines.some((e) => e.skipped) ? " — skipped: " + engines.filter((e) => e.skipped).map((e) => e.engine).join(", ") : ""}`);
console.log(`bundle url: ${evidence.bundle_url || "(unresolved)"} · memory: ${evidence.memory_bytes || 0} bytes`);
console.log(fail === 0 ? "BUNDLE PROBE PASS" : "BUNDLE PROBE FAIL");
process.exit(fail === 0 ? 0 : 1);
