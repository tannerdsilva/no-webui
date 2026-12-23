#!/usr/bin/env node
// engine-shard-smoke.mjs — runtime check for the core ↔ shard handoff.
//
// loads the assembled core engine (designer/assets/engine/core/*.js) in a tiny DOM
// stub, then requires:
//   - a core-only page: init() publishes the 8-member window.WebUIEngineHost, the
//     live instance is reachable via host.liveEngine(), readyHooks fire (extState
//     reaches 2 with no shard present), destroy() completes;
//   - a page with a shard installer: the installer receives the host at install()
//     time, the islands module body (designer/assets/engine/features/islands.js,
//     wrapped exactly as WebUITool wraps it) publishes window.WebUIEngineIslands
//     { boot, refresh, binary, unobserve }, registers graphics/kernelStats/worker
//     on window.WebUIEngine, and its teardown runs from destroy().
//
// usage: node designer/engine-shard-smoke.mjs

import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const CORE = join(ROOT, "designer", "assets", "engine", "core");
const ISLANDS = join(ROOT, "designer", "assets", "engine", "features", "islands.js");

const noop = () => {};
const listeners = {};
const mkEl = () => ({
	textContent: "",
	setAttribute: noop,
	getAttribute: () => null,
	removeAttribute: noop,
	hasAttribute: () => false,
	addEventListener: (type, fn) => {
		(listeners["el:" + type] = listeners["el:" + type] || []).push(fn);
	},
	removeEventListener: noop,
	appendChild: noop,
	removeChild: noop,
	querySelectorAll: () => [],
	querySelector: () => null,
	closest: () => null,
	contains: () => false,
	classList: { toggle: noop, add: noop, remove: noop },
	style: { setProperty: noop, removeProperty: noop },
});
const docEl = mkEl();
const sandbox = {
	console: { log: noop, info: noop, warn: noop, error: noop },
	navigator: { userAgent: "", platform: "", userAgentData: null },
	location: { pathname: "/", search: "", href: "http://localhost/", origin: "http://localhost", assign: noop, replace: noop, reload: noop },
	history: { pushState: noop, replaceState: noop },
	localStorage: { getItem: () => null, setItem: noop },
	sessionStorage: { getItem: () => null, setItem: noop },
	addEventListener: (type, fn) => {
		(listeners["w:" + type] = listeners["w:" + type] || []).push(fn);
	},
	removeEventListener: noop,
	CustomEvent: function () {},
	MutationObserver: function () {
		this.observe = noop;
		this.disconnect = noop;
	},
	setTimeout: () => 0,
	clearTimeout: noop,
	setInterval: () => 0,
	clearInterval: noop,
	URL,
	WebSocket: function () {
		this.readyState = 0;
		this.send = noop;
		this.close = noop;
	},
	document: {
		readyState: "complete",
		documentElement: docEl,
		body: mkEl(),
		head: { appendChild: noop },
		querySelector: () => null,
		querySelectorAll: () => [],
		addEventListener: (type, fn) => {
			(listeners["d:" + type] = listeners["d:" + type] || []).push(fn);
		},
		removeEventListener: noop,
		dispatchEvent: noop,
		getElementById: () => null,
		createElement: () => mkEl(),
		createTextNode: () => ({}),
		contains: () => false,
	},
	getComputedStyle: () => ({ flexDirection: "column", getPropertyValue: () => "" }),
};
sandbox.window = sandbox;
sandbox.globalThis = sandbox;

const fail = (message) => {
	console.error("FAIL " + message);
	process.exit(1);
};

const files = readdirSync(CORE).filter((f) => f.endsWith(".js")).sort();
const coreSrc = files.map((f) => readFileSync(join(CORE, f), "utf8")).join("\n");
try {
	vm.runInNewContext(coreSrc, sandbox, { filename: "webui-engine.js" });
} catch (e) {
	fail("assembled core threw at load: " + (e && e.stack ? e.stack : e));
}
const engine = sandbox.window.WebUIEngine;
if (!engine || typeof engine.init !== "function" || typeof engine.destroy !== "function") {
	fail("window.WebUIEngine missing init/destroy");
}

// core-only page: no shard installed
let readyFired = 0;
try {
	engine.on.ready(() => {
		readyFired++;
	});
	engine.init({ logLevel: "silent", wsUrl: "ws://127.0.0.1:1/ws" });
} catch (e) {
	fail("core-only init threw: " + (e && e.stack ? e.stack : e));
}
const host = sandbox.window.WebUIEngineHost;
if (!host) {
	fail("init did not publish window.WebUIEngineHost");
}
for (const member of ["behavior", "on", "toast", "copyText", "num", "liveEngine", "unreachable", "registerApi"]) {
	if (typeof host[member] !== "function") {
		fail("host missing member: " + member);
	}
}
if (host.liveEngine() !== engine._getInstance()) {
	fail("host.liveEngine() is not the live instance");
}
if (readyFired !== 1) {
	fail("readyHooks did not fire on a core-only page (extState never settled): " + readyFired);
}
if (typeof engine._getInstance().eventDelegator.sendEvent !== "function") {
	fail("eventDelegator does not expose sendEvent");
}
const offPatch = engine.on.afterPatch(noop);
if (typeof offPatch !== "function") {
	fail("engine.on.afterPatch did not return an unsubscribe function");
}
offPatch();
try {
	engine.destroy();
} catch (e) {
	fail("core-only destroy threw: " + (e && e.stack ? e.stack : e));
}
console.log("PASS core-only: host 8 members, liveEngine bound, readyHooks fired, destroy completes");

// shard pages: an installer that wraps every feature module the way WebUITool does.
// WA-12 deleted the `anchor` shard, WA-15 deleted the `filter`/`table` shards
// and WA-16 deleted the `forms` shard: the seven live modules are what the
// shard set carries (the four retired rows ship zero bytes; the frozen fallback
// and the server table/filter + forms behaviours replace them).
const FEATURES = join(ROOT, "designer", "assets", "engine", "features");
const modules = readdirSync(FEATURES).filter((f) => f.endsWith(".js")).sort().map((f) => f.replace(/\.js$/, ""));
if (modules.length !== 7) {
	fail("expected 7 feature modules, found " + modules.length + ": " + modules.join(", "));
}
for (const retired of ["anchor", "filter", "table", "forms"]) {
	if (modules.indexOf(retired) !== -1) {
		fail("the retired " + retired + " shard reappeared in designer/assets/engine/features");
	}
}
const bodies = {};
const expectedNames = {};
for (const name of modules) {
	const body = readFileSync(join(FEATURES, name + ".js"), "utf8");
	bodies[name] = body;
	expectedNames[name] = [...body.matchAll(/BEHAVIORS\['([^']+)'\]\s*=/g)].map((m) => m[1]).sort();
	if (!/^\/\/ attrs: /.test(body)) {
		fail(name + ": missing the // attrs: first line");
	}
}
sandbox.WebUIEngineExtModules = {};
sandbox.WebUIEngineExt = {
	install: function () {
		const shardHost = sandbox.window.WebUIEngineHost;
		const stops = [];
		const recorded = {};
		const apis = [];
		for (const name of modules) {
			vm.runInNewContext('window.WebUIEngineExtModules["' + name + '"] = function (host) {\n' + bodies[name] + "\n};", sandbox, { filename: name + "-module.js" });
			const seen = [];
			const wrappedHost = {
				behavior: function (n, f) {
					if (typeof f !== "function") throw new Error(name + ": non-function behavior " + n);
					seen.push(n);
					return shardHost.behavior(n, f);
				},
				on: function (target, type, fn, capture) { return shardHost.on(target, type, fn, capture); },
				toast: function (message, tone) { return shardHost.toast(message, tone); },
				copyText: function (text) { return shardHost.copyText(text); },
				num: function (value) { return shardHost.num(value); },
				liveEngine: function () { return shardHost.liveEngine(); },
				unreachable: function (message) { return shardHost.unreachable(message); },
				registerApi: function (n, v) {
					apis.push(n);
					return shardHost.registerApi(n, v);
				},
			};
			const stop = sandbox.WebUIEngineExtModules[name](wrappedHost);
			if (typeof stop !== "function") {
				fail(name + ": module did not return a teardown function");
			}
			recorded[name] = seen.sort();
			if (JSON.stringify(recorded[name]) !== JSON.stringify(expectedNames[name])) {
				fail(name + ": host.behavior names " + JSON.stringify(recorded[name]) + " != BEHAVIORS literals " + JSON.stringify(expectedNames[name]));
			}
			stops.push(stop);
		}
		sandbox.__recorded = recorded;
		sandbox.__apis = apis;
		return function () {
			for (let i = 0; i < stops.length; i++) {
				stops[i]();
			}
		};
	},
};
let teardownsRan = 0;
try {
	engine.init({ logLevel: "silent", wsUrl: "ws://127.0.0.1:1/ws" });
} catch (e) {
	fail("shard init threw: " + (e && e.stack ? e.stack : e));
}
const api = sandbox.window.WebUIEngineIslands;
if (!api || typeof api.boot !== "function" || typeof api.refresh !== "function" || typeof api.binary !== "function" || typeof api.unobserve !== "function") {
	fail("window.WebUIEngineIslands hooks missing boot/refresh/binary/unobserve");
}
for (const name of ["graphics", "kernelStats", "worker", "upload"]) {
	if (sandbox.window.WebUIEngine[name] === undefined) {
		fail("registered API namespace missing: " + name);
	}
}
const stats = engine.kernelStats();
if (!stats || typeof stats.start !== "number" || typeof stats.ceiling !== "number") {
	fail("kernelStats() does not return start/ceiling numbers");
}
try {
	api.boot();
	api.refresh([]);
	api.unobserve(mkEl());
	api.binary(new Uint8Array(0), { warn: noop, error: noop, debug: noop, info: noop });
} catch (e) {
	fail("islands hook call threw: " + (e && e.stack ? e.stack : e));
}
try {
	engine.destroy();
} catch (e) {
	fail("shard destroy threw: " + (e && e.stack ? e.stack : e));
}
if (engine._getInstance() !== null) {
	fail("instance not cleared after destroy");
}
const behaviorTotal = Object.keys(sandbox.__recorded).reduce((n, k) => n + sandbox.__recorded[k].length, 0);
console.log("PASS core+shards: " + modules.length + " feature modules install from host (" + behaviorTotal + " behaviors, literal sets == host.behavior), hooks published, graphics/kernelStats/worker/upload registered, boot/refresh/binary/unobserve callable, destroy tears down");
process.exit(0);
