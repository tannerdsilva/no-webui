#!/usr/bin/env node
// engine-load-smoke.mjs — fast runtime load check for the assembled core engine.
//
// the served /ui/webui-engine.js is the lexicographic concatenation of
// designer/assets/engine/core/*.js. syntax checking a single partial is not
// meaningful (the outer IIFE spans the tree), so this probe assembles the nine
// partials the way WebUITool does, evaluates the script inside a tiny DOM stub,
// and requires that:
//   - evaluation completes without throwing (no unresolved load-time names),
//   - window.WebUIEngine exposes init/destroy/on/sanitize,
//   - init() completes without throwing and leaves a live instance,
//   - destroy() completes without throwing.
// exit 0 on success, non-zero with the thrown error on failure.
//
// usage: node designer/engine-load-smoke.mjs

import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const CORE = join(ROOT, "designer", "assets", "engine", "core");

const files = readdirSync(CORE).filter((f) => f.endsWith(".js")).sort();
const expected = [
	"00-boot-config.js",
	"10-theme.js",
	"20-ws-transport.js",
	"30-event-delegator.js",
	"40-fragment-patcher.js",
	"50-state-restore.js",
	"60-router-state.js",
	"70-a11y-core.js",
	"80-core-behaviors.js",
];
if (JSON.stringify(files) !== JSON.stringify(expected)) {
	console.error(`FAIL core partial set changed: ${JSON.stringify(files)}`);
	process.exit(1);
}
const source = files.map((f) => readFileSync(join(CORE, f), "utf8")).join("\n");

const noop = () => {};
const mkEl = () => ({
	setAttribute: noop,
	getAttribute: () => null,
	removeAttribute: noop,
	hasAttribute: () => false,
	addEventListener: noop,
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
	addEventListener: noop,
	removeEventListener: noop,
	CustomEvent: function () {},
	MutationObserver: function () { this.observe = noop; this.disconnect = noop; },
	setTimeout: () => 0,
	clearTimeout: noop,
	setInterval: () => 0,
	clearInterval: noop,
	URL,
	WebSocket: function () { this.readyState = 0; this.send = noop; this.close = noop; },
	document: {
		readyState: "complete",
		documentElement: docEl,
		body: mkEl(),
		head: { appendChild: noop },
		querySelector: () => null,
		querySelectorAll: () => [],
		addEventListener: noop,
		removeEventListener: noop,
		dispatchEvent: noop,
		getElementById: () => null,
		createElement: () => mkEl(),
		createTextNode: () => ({}),
		contains: () => false,
	},
};
sandbox.window = sandbox;
sandbox.globalThis = sandbox;

try {
	vm.runInNewContext(source, sandbox, { filename: "webui-engine.js" });
} catch (e) {
	console.error(`FAIL assembled core threw at load: ${e && e.stack ? e.stack.split("\n").slice(0, 4).join("\n") : e}`);
	process.exit(1);
}
const engine = sandbox.window.WebUIEngine;
if (!engine || typeof engine.init !== "function" || typeof engine.destroy !== "function" || typeof engine.on !== "object" || typeof engine.sanitize !== "function") {
	console.error("FAIL window.WebUIEngine is missing init/destroy/on/sanitize");
	process.exit(1);
}
console.log("PASS assembled core evaluates (9 partials, one scope)");
try {
	engine.init({ logLevel: "silent", wsUrl: "ws://127.0.0.1:1/ws" });
} catch (e) {
	console.error(`FAIL WebUIEngine.init threw: ${e && e.stack ? e.stack.split("\n").slice(0, 6).join("\n") : e}`);
	process.exit(1);
}
const inst = typeof engine._getInstance === "function" ? engine._getInstance() : null;
if (!inst || !inst.wsClient || !inst.fragmentPatcher || !inst.behaviors || !inst.stateStore) {
	console.error("FAIL WebUIEngine.init left no live instance");
	process.exit(1);
}
console.log("PASS WebUIEngine.init completes and exposes a live instance");
try {
	engine.destroy();
} catch (e) {
	console.error(`FAIL WebUIEngine.destroy threw: ${e && e.stack ? e.stack.split("\n").slice(0, 6).join("\n") : e}`);
	process.exit(1);
}
console.log("PASS WebUIEngine.destroy completes");
process.exit(0);
