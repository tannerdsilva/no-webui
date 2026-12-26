#!/usr/bin/env node
// designer/constrained-tier-probe.mjs — constrained-tier client probe (R0-P1).
//
// spawns the showcase server on WEBUI_PROBE_PORT (default 9136), opens the page
// in chromium with navigator.deviceMemory = 2 and navigator.hardwareConcurrency
// = 4 mocked before any page script runs, asserts the kernel stamped
// data-perf-tier="constrained", clicks the showcase counter increment (a live
// websocket `replace` patch) and counts every document.startViewTransition
// invocation the kernel makes while applying that patch. records the document's
// DOM node count and the CDP Performance.getMetrics JSHeapUsedSize.
//
// at this base the kernel calls startViewTransition regardless of PERF_TIER
// (finding P-F6), so the baseline reports startViewTransitionCalls > 0.
//
// modes:
//   --report-only   print one JSON object to stdout and exit 0 always
//   (default)       strict: exit non-zero when startViewTransitionCalls !== 0 or
//                   any assertion fails (R4-K later flips the check to === 0)
//
// the server binary may be overridden with WEBUI_PROBE_SERVER; the port with
// WEBUI_PROBE_PORT.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = Number(process.env.WEBUI_PROBE_PORT || 9136);
const BASE = `http://127.0.0.1:${PORT}`;
const SERVER = process.env.WEBUI_PROBE_SERVER ?? join(ROOT, ".build/debug/WebUIShowcase");
const REPORT_ONLY = process.argv.slice(2).includes("--report-only");
const VIEWPORT = { width: 390, height: 844 };

function portOpen(port) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port });
    const done = (open) => {
      socket.destroy();
      resolve(open);
    };
    socket.once("connect", () => done(true));
    socket.once("error", () => done(false));
    socket.setTimeout(750, () => done(false));
  });
}

async function waitForUrl(url, tries = 80) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(url);
      if (r.ok) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

async function waitForPortClosed(port, tries = 40) {
  for (let i = 0; i < tries; i++) {
    if (!(await portOpen(port))) return true;
    await new Promise((r) => setTimeout(r, 100));
  }
  return false;
}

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
    process.exit(REPORT_ONLY ? 0 : 1);
  });
}

const failures = [];
const report = {
  schema: "webui.constrained-tier-probe/1",
  mode: REPORT_ONLY ? "report-only" : "strict",
  port: PORT,
  url: `${BASE}/`,
  expectedPerfTier: "constrained",
  perfTier: null,
  startViewTransitionCalls: null,
  domNodeCount: null,
  jsHeapUsedSize: null,
  heapMetric: "CDP Performance.getMetrics JSHeapUsedSize",
  viewport: VIEWPORT,
  chromiumVersion: null,
  patch: null,
  failures,
};

let browser = null;

try {
  if (await portOpen(PORT)) {
    throw new Error(`port ${PORT} is already in use; set WEBUI_PROBE_PORT to a free port`);
  }
  let serverLog = "";
  server = spawn(SERVER, ["--serve", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "pipe", "pipe"],
  });
  server.stdout.on("data", (d) => (serverLog += d));
  server.stderr.on("data", (d) => (serverLog += d));

  if (!(await waitForUrl(`${BASE}/`))) {
    throw new Error(`server did not answer on ${BASE}/ — ${serverLog.slice(-300)}`);
  }
  const pageResponse = await fetch(`${BASE}/`);
  const pageBody = await pageResponse.text();
  if (!pageBody.includes("WebUI Showcase")) {
    throw new Error(`port ${PORT} is not serving the showcase page`);
  }

  browser = await chromium.launch();
  report.chromiumVersion = browser.version();
  const context = await browser.newContext({ viewport: VIEWPORT });
  const page = await context.newPage();

  // runs before any page script: the kernel's boot-time tier decision sees the
  // mocked navigator, and startViewTransition is spied while still calling the
  // original so the page behaves normally.
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "deviceMemory", {
      get: () => 2,
      configurable: true,
    });
    Object.defineProperty(navigator, "hardwareConcurrency", {
      get: () => 4,
      configurable: true,
    });
    window.__webuiStartViewTransitionCalls = 0;
    const original = document.startViewTransition || Document.prototype.startViewTransition;
    if (typeof original === "function") {
      Object.defineProperty(document, "startViewTransition", {
        configurable: true,
        writable: true,
        value: function (callback) {
          window.__webuiStartViewTransitionCalls += 1;
          return original.call(document, callback);
        },
      });
    }
  });

  await page.goto(`${BASE}/`, { waitUntil: "load", timeout: 30000 });
  await page.waitForFunction(
    () => document.documentElement.getAttribute("data-perf-tier") !== null,
    null,
    { timeout: 15000 }
  );
  await page.waitForFunction(
    () => !!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance()),
    null,
    { timeout: 15000 }
  );

  report.perfTier = await page.evaluate(() =>
    document.documentElement.getAttribute("data-perf-tier")
  );
  if (report.perfTier !== "constrained") {
    failures.push(`data-perf-tier was ${JSON.stringify(report.perfTier)}, expected "constrained"`);
  }

  // the live patch: the showcase counter's increment button answers a server
  // `replace` fragment for #counter-value. retry the click until the counter
  // text moves (the websocket may still be connecting on the first click).
  const counterBefore = await page.evaluate(() => {
    const el = document.getElementById("counter-value");
    return el ? el.textContent.trim() : null;
  });
  if (counterBefore === null) {
    failures.push("no #counter-value element on the showcase page");
  } else {
    let counterAfter = counterBefore;
    for (let attempt = 0; attempt < 8 && counterAfter === counterBefore; attempt++) {
      await page.evaluate(() => {
        const buttons = Array.from(document.querySelectorAll('button[data-event="click"]'));
        const increment = buttons.find((b) => b.textContent.trim() === "+");
        if (increment) increment.click();
      });
      try {
        await page.waitForFunction(
          (before) => {
            const el = document.getElementById("counter-value");
            return !!el && el.textContent.trim() !== before;
          },
          counterBefore,
          { timeout: 1500 }
        );
      } catch {}
      counterAfter = await page.evaluate(() => {
        const el = document.getElementById("counter-value");
        return el ? el.textContent.trim() : null;
      });
    }
    report.patch = {
      trigger: 'button[data-event="click"] with text "+"',
      region: "#counter-value",
      before: counterBefore,
      after: counterAfter,
      applied: counterAfter !== counterBefore,
    };
    if (counterAfter === counterBefore) {
      failures.push("the increment click did not apply a live replace patch to #counter-value");
    }
    // give the applied batch's transition call a beat to land
    await page.waitForTimeout(200);
  }

  report.startViewTransitionCalls = await page.evaluate(
    () => window.__webuiStartViewTransitionCalls ?? 0
  );
  report.domNodeCount = await page.evaluate(() => document.querySelectorAll("*").length);

  const cdp = await context.newCDPSession(page);
  await cdp.send("Performance.enable");
  const { metrics } = await cdp.send("Performance.getMetrics");
  const heap = metrics.find((m) => m.name === "JSHeapUsedSize");
  report.jsHeapUsedSize = heap ? heap.value : null;
  if (report.jsHeapUsedSize === null) {
    failures.push("CDP Performance.getMetrics reported no JSHeapUsedSize");
  }
  await cdp.detach();

  await context.close();
  await browser.close();
  browser = null;
  await stopServer();
} catch (error) {
  failures.push(String(error && error.message ? error.message : error));
  if (browser) {
    try {
      await browser.close();
    } catch {}
  }
  await stopServer();
}

console.log(JSON.stringify(report));
process.exit(REPORT_ONLY ? 0 : failures.length > 0 || report.startViewTransitionCalls !== 0 ? 1 : 0);
