#!/usr/bin/env node
// designer/pi5-board-gate.mjs — physical 2 GB raspberry pi 5 board telemetry (N5c).
//
// no board reading exists in this repository: every memory and frame number in
// Documentation/PI5_2GB_BUDGETS.md was measured on an arm64 macOS workstation.
// this gate is the procedure that closes that gap. it runs on the workstation
// and drives a board over ssh; nothing is installed on the board except a
// sampler script it writes to /tmp/webui-pi5-gate/sampler.mjs.
//
// modes
//   --dry-run          (default with no --host) validate the harness locally and
//                      print the exact plan: the ssh shape, the /proc fields,
//                      the CDP calls, the frame-percentile method, the JSON
//                      schema. exit 0 only if every locally checkable
//                      prerequisite holds.
//   --host user@pi5    measure the board:
//                        1. /proc/<pid>/status VmRSS / VmHWM / Threads before
//                           and after the load window, VmRSS sampled at 1 Hz;
//                           report min / median / max.
//                        2. a chromium tab driven over CDP: Target.getTargets,
//                           Memory.getDOMCounters, Performance.getMetrics ->
//                           JSHeapUsedSize.
//                        3. 600 requestAnimationFrame deltas, sorted,
//                           nearest-rank p50 / p95 / p99.
//                      print one JSON record and write it to
//                      designer/pi5-board-<timestamp>.json.
//
// honesty rules: a metric that cannot be read is null and named in `skipped`;
// the run prints SKIP (reason) and exits 3. this file never synthesises a
// number. exit codes: 0 measured, 1 dry-run failure, 2 ssh unreachable,
// 3 a requested metric was skipped.
//
// stdlib only (node 22 provides the global WebSocket the CDP client needs).
// no npm, no playwright: the sampler copied to the board is this file's own
// remoteSampler function serialised with toString(), so the script that runs
// there is the script validated here.

import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const DESIGNER = join(ROOT, "designer");
const WASM_DIR = join(ROOT, ".build/out/Products/Release-webassembly-wasm32");
const CORE_DIR = join(DESIGNER, "assets/engine/core");
const FEATURE_DIR = join(DESIGNER, "assets/engine/features");
const REQUIRED_NODE_MAJOR = 22;
const FRAME_COUNT = 600;
const SCHEMA_ID = "webui.pi5-board-gate/1";

// the shipped JS surfaces the Hard JS Boundary counts (design-system.css is
// the sheet, not one of them). the engine surface is the assembled core
// partials (designer/assets/engine/core/*.js, joined as /ui/webui-engine.js)
// and the behavior surface is the feature modules (designer/assets/engine/
// features/*.js, shipped inside the content-addressed client shard); the flat
// webui-engine.js / webui-engine-ext.js files are retired. the dry run reports
// the raw sum it can compute here.
const JS_SURFACES = [
  "webui-shell.js",
  "webui-abi-surface.js",
  "webui-abi-link.js",
  "webui-worker.js",
  "webui-dev-hud.js",
];

// the record the real mode writes. printed by the dry run, reproduced verbatim
// in Documentation/PI5_2GB_BUDGETS.md; a missing reading is null, never 0.
const SCHEMA = {
  schema: SCHEMA_ID,
  timestamp: "<ISO-8601 UTC>",
  host: "<user@host>",
  board: {
    kernel: "<uname -srm>",
    node: "<node --version on the board>",
    memTotalMiB: "<integer, /proc/meminfo MemTotal / 1024>",
    chromium: "<absolute chromium path, or null>",
    chromiumVersion: "<chromium --version output, or null>",
  },
  server: {
    pid: "<integer>",
    port: "<integer>",
    samples: "<integer, 1 Hz VmRSS samples during the window>",
    rssKb: {
      before: "<integer>",
      min: "<integer>",
      median: "<integer>",
      max: "<integer>",
      after: "<integer>",
    },
    vmHWMKb: { before: "<integer>", after: "<integer>" },
    threads: { before: "<integer>", after: "<integer>" },
  },
  tab: {
    jsHeapUsedSizeB: "<integer, Performance.getMetrics>",
    dom: {
      documents: "<integer, Memory.getDOMCounters>",
      nodes: "<integer>",
      jsEventListeners: "<integer>",
    },
    targets: "<integer, Target.getTargets length>",
    mode: "headless|headed",
  },
  frames: {
    count: "<integer, 600 when the window completes>",
    p50Ms: "<number>",
    p95Ms: "<number>",
    p99Ms: "<number>",
    maxMs: "<number>",
    method: "requestAnimationFrame delta array, sorted, nearest-rank percentiles",
  },
  status: "measured|partial",
  skipped: ["<reason>", "..."],
};

const USAGE = `usage:
  node designer/pi5-board-gate.mjs --dry-run
  node designer/pi5-board-gate.mjs --host user@pi5 [options]

options:
  --host user@host    board to measure; absent means --dry-run
  --port 9123         server port on the board (default 9123)
  --url URL           page to open (default http://127.0.0.1:<port>/)
  --pid PID           server pid; default: discover the listener on --port via ss/lsof
  --duration 60       seconds to sample server VmRSS at 1 Hz (default 60)
  --frames 600        rAF deltas to collect (default 600)
  --tab-timeout 180   seconds the tab phase may take (default 180)
  --headed            windowed chromium instead of --headless=new (needs a display)
  --ssh-port N        ssh port (default: ssh's own default 22)
  --dry-run           validate the harness and print the plan; measures nothing
  --help              this text

exit codes: 0 measured, 1 dry-run failure, 2 ssh unreachable,
            3 a requested metric was skipped (the record is still written)
`;

// ---------------------------------------------------------------------------
// argument parsing

function parseArgs(argv) {
  const options = {
    host: null,
    port: 9123,
    url: null,
    pid: null,
    duration: 60,
    frames: FRAME_COUNT,
    tabTimeout: 180,
    headed: false,
    sshPort: null,
    dryRun: false,
    help: false,
  };
  const integer = (flag, value) => {
    const number = Number(value);
    if (!Number.isInteger(number) || number <= 0) {
      throw new Error(`${flag} needs a positive integer, got ${JSON.stringify(value)}`);
    }
    return number;
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--host") options.host = argv[++i];
    else if (arg === "--port") options.port = integer("--port", argv[++i]);
    else if (arg === "--url") options.url = argv[++i];
    else if (arg === "--pid") options.pid = integer("--pid", argv[++i]);
    else if (arg === "--duration") options.duration = integer("--duration", argv[++i]);
    else if (arg === "--frames") options.frames = integer("--frames", argv[++i]);
    else if (arg === "--tab-timeout") options.tabTimeout = integer("--tab-timeout", argv[++i]);
    else if (arg === "--ssh-port") options.sshPort = integer("--ssh-port", argv[++i]);
    else if (arg === "--headed") options.headed = true;
    else if (arg === "--dry-run") options.dryRun = true;
    else if (arg === "--help" || arg === "-h") options.help = true;
    else throw new Error(`unknown argument: ${arg}`);
  }
  if (!options.url) options.url = `http://127.0.0.1:${options.port}/`;
  if (!options.host) options.dryRun = true;
  return options;
}

// ---------------------------------------------------------------------------
// shell + ssh plumbing

// one argv element, quoted for the remote shell. every command this gate sends
// is built through this, so a value can never split into a second command.
function shq(value) {
  return `'${String(value).replace(/'/g, `'\\''`)}'`;
}

function run(command, args, { timeoutMs = 15000 } = {}) {
  return new Promise((resolve) => {
    const child = spawn(command, args, { stdio: ["pipe", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, timeoutMs);
    child.stdout.on("data", (chunk) => (stdout += chunk));
    child.stderr.on("data", (chunk) => (stderr += chunk));
    child.on("error", (error) => {
      clearTimeout(timer);
      resolve({ code: -1, stdout, stderr: stderr + String(error) });
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({ code: timedOut ? -2 : code, stdout, stderr, timedOut });
    });
    child.stdin.end();
  });
}

function sshArgs(options, remoteCommand) {
  const args = [
    "-o", "BatchMode=yes",
    "-o", "ConnectTimeout=10",
    "-o", "ServerAliveInterval=15",
  ];
  if (options.sshPort) args.push("-p", String(options.sshPort));
  args.push(options.host, remoteCommand);
  return args;
}

function sshRun(options, remoteCommand, timeoutMs = 15000) {
  return run("ssh", sshArgs(options, remoteCommand), { timeoutMs });
}

function firstLine(text) {
  return (text || "").trim().split("\n")[0] || "(no output)";
}

// ---------------------------------------------------------------------------
// the remote sampler. serialised with toString() and copied to the board, so
// it must not close over anything in this module: every helper lives inside.

async function remoteSampler(argv) {
  const { spawn, spawnSync } = await import("node:child_process");
  const { mkdtemp, readFile, rm } = await import("node:fs/promises");
  const { tmpdir } = await import("node:os");
  const { join } = await import("node:path");

  const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  const round = (value) => Math.round(value * 100) / 100;
  const percentile = (sorted, p) =>
    sorted[Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1))];

  const options = {
    url: "http://127.0.0.1:9123/",
    frames: 600,
    timeoutSeconds: 180,
    settleMs: 1500,
    headed: false,
    plan: false,
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--url") options.url = argv[++i];
    else if (arg === "--frames") options.frames = Number(argv[++i]);
    else if (arg === "--timeout") options.timeoutSeconds = Number(argv[++i]);
    else if (arg === "--settle") options.settleMs = Number(argv[++i]);
    else if (arg === "--headed") options.headed = true;
    else if (arg === "--plan") options.plan = true;
    else throw new Error("unknown sampler argument: " + arg);
  }
  if (!Number.isInteger(options.frames) || options.frames < 2) {
    throw new Error("--frames must be an integer >= 2");
  }
  if (!Number.isFinite(options.timeoutSeconds) || options.timeoutSeconds <= 0) {
    throw new Error("--timeout must be a positive number of seconds");
  }
  const mode = options.headed ? "headed" : "headless";
  const plan = [
    "chromium " + (options.headed ? "(windowed)" : "--headless=new"),
    "--remote-debugging-port=0 --user-data-dir=<tmp>",
    "-> Target.getTargets",
    "-> Target.createTarget(about:blank)",
    "-> Target.attachToTarget(flatten: true)",
    "-> Page.enable / Page.navigate(" + options.url + ") / Page.loadEventFired",
    "-> Runtime.evaluate(" + options.frames + " requestAnimationFrame deltas)",
    "-> Performance.enable / Performance.getMetrics(JSHeapUsedSize)",
    "-> Memory.getDOMCounters(documents, nodes, jsEventListeners)",
    "-> Browser.close",
  ].join(" ");
  if (options.plan) {
    process.stdout.write("remote sampler plan: " + plan + "\n");
    return;
  }

  const candidates = ["chromium", "chromium-browser", "google-chrome", "google-chrome-stable"];
  let chromium = null;
  for (const candidate of candidates) {
    const found = spawnSync("sh", ["-c", "command -v " + candidate], { encoding: "utf8" });
    if (found.status === 0 && (found.stdout || "").trim()) {
      chromium = found.stdout.trim().split("\n")[0];
      break;
    }
  }
  if (!chromium) {
    throw new Error("no chromium binary on PATH (tried " + candidates.join(", ") + ")");
  }
  const versionRun = spawnSync(chromium, ["--version"], { encoding: "utf8", timeout: 10000 });
  const chromiumVersion = ((versionRun.stdout || "") + (versionRun.stderr || "")).trim();

  const profile = await mkdtemp(join(tmpdir(), "webui-pi5-cdp-"));
  const flags = [
    options.headed ? "--start-maximized" : "--headless=new",
    "--remote-debugging-port=0",
    "--user-data-dir=" + profile,
    "--no-first-run",
    "--no-default-browser-check",
    "--disable-dev-shm-usage",
    "--disable-background-timer-throttling",
    "--disable-renderer-backgrounding",
    "--disable-backgrounding-occluded-windows",
    "--window-size=1920,1080",
    "about:blank",
  ];
  const child = spawn(chromium, flags, { stdio: ["ignore", "ignore", "pipe"] });
  let stderr = "";
  child.stderr.on("data", (chunk) => {
    stderr += chunk;
    if (stderr.length > 8192) stderr = stderr.slice(-8192);
  });

  let socket = null;
  try {
    // --remote-debugging-port=0 writes the chosen port to DevToolsActivePort
    // (line 1 port, line 2 browser websocket path) inside the profile dir.
    let endpoint = null;
    const startupDeadline = Date.now() + 20000;
    while (Date.now() < startupDeadline) {
      if (child.exitCode !== null) {
        throw new Error("chromium exited before CDP became ready (status " + child.exitCode + "): " + firstLine(stderr));
      }
      try {
        const text = await readFile(join(profile, "DevToolsActivePort"), "utf8");
        const lines = text.split("\n");
        if (lines[0] && lines[1]) {
          endpoint = "ws://127.0.0.1:" + lines[0].trim() + lines[1].trim();
          break;
        }
      } catch (error) {
        // not written yet
      }
      await sleep(200);
    }
    if (!endpoint) {
      throw new Error("chromium did not open a CDP endpoint within 20 s: " + firstLine(stderr));
    }

    socket = new WebSocket(endpoint);
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("CDP websocket open timed out")), 10000);
      socket.addEventListener("open", () => {
        clearTimeout(timer);
        resolve();
      }, { once: true });
      socket.addEventListener("error", () => {
        clearTimeout(timer);
        reject(new Error("CDP websocket failed to open at " + endpoint));
      }, { once: true });
    });

    const pending = new Map();
    const waiters = new Map();
    let nextId = 0;
    socket.addEventListener("message", (event) => {
      let message;
      try {
        message = JSON.parse(event.data);
      } catch (error) {
        return;
      }
      if (message.id !== undefined && pending.has(message.id)) {
        const waiter = pending.get(message.id);
        pending.delete(message.id);
        clearTimeout(waiter.timer);
        if (message.error) waiter.reject(new Error(message.error.message || "CDP error"));
        else waiter.resolve(message.result || {});
        return;
      }
      if (message.method && waiters.has(message.method)) {
        for (const waiter of waiters.get(message.method).splice(0)) waiter(message.params || {});
      }
    });

    const send = (method, params, sessionId, timeoutMs) => {
      const id = ++nextId;
      const payload = { id, method, params: params || {} };
      if (sessionId) payload.sessionId = sessionId;
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          pending.delete(id);
          reject(new Error("CDP timeout: " + method));
        }, timeoutMs || 30000);
        pending.set(id, { resolve, reject, timer });
        socket.send(JSON.stringify(payload));
      });
    };
    const once = (method, timeoutMs) =>
      new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error("timed out waiting for " + method)), timeoutMs || 30000);
        const list = waiters.get(method) || [];
        list.push((params) => {
          clearTimeout(timer);
          resolve(params);
        });
        waiters.set(method, list);
      });

    const targets = await send("Target.getTargets");
    const created = await send("Target.createTarget", { url: "about:blank" });
    const attached = await send("Target.attachToTarget", { targetId: created.targetId, flatten: true });
    const sessionId = attached.sessionId;
    if (!sessionId) throw new Error("Target.attachToTarget returned no sessionId");

    await send("Page.enable", {}, sessionId);
    const loaded = once("Page.loadEventFired", 45000);
    const navigation = await send("Page.navigate", { url: options.url }, sessionId);
    if (navigation.errorText) throw new Error("Page.navigate failed: " + navigation.errorText);
    await loaded;
    await sleep(options.settleMs);

    await send("Performance.enable", {}, sessionId);
    const frameBudgetMs = Math.max(1000, Math.round(options.timeoutSeconds * 1000));
    const expression = [
      "new Promise(function (resolve, reject) {",
      "  var deltas = [];",
      "  var last = 0;",
      "  var deadline = performance.now() + " + frameBudgetMs + ";",
      "  function tick(t) {",
      "    if (last > 0) { deltas.push(t - last); }",
      "    last = t;",
      "    if (deltas.length >= " + options.frames + ") { resolve(deltas); return; }",
      "    if (performance.now() > deadline) {",
      "      reject(new Error('frame window not completed: ' + deltas.length + ' of " + options.frames + " frames in " + options.timeoutSeconds + " s'));",
      "      return;",
      "    }",
      "    requestAnimationFrame(tick);",
      "  }",
      "  requestAnimationFrame(tick);",
      "})",
    ].join("\n");
    const evaluation = await send(
      "Runtime.evaluate",
      { expression, awaitPromise: true, returnByValue: true },
      sessionId,
      frameBudgetMs + 15000,
    );
    if (evaluation.exceptionDetails) {
      const details = evaluation.exceptionDetails;
      throw new Error("rAF sampler failed: " + (details.exception && details.exception.description ? details.exception.description : details.text));
    }
    const deltas = evaluation.result && evaluation.result.value;
    if (!Array.isArray(deltas) || deltas.length === 0) {
      throw new Error("rAF sampler returned no frame deltas");
    }
    const sorted = deltas.slice().sort((a, b) => a - b);

    const metrics = await send("Performance.getMetrics", {}, sessionId);
    const heapMetric = (metrics.metrics || []).find((metric) => metric.name === "JSHeapUsedSize");
    const dom = await send("Memory.getDOMCounters", {}, sessionId);

    const record = {
      ok: true,
      chromium,
      chromiumVersion,
      mode,
      targets: (targets.targetInfos || []).length,
      tab: {
        jsHeapUsedSizeB: heapMetric ? heapMetric.value : null,
        dom: {
          documents: dom.documents,
          nodes: dom.nodes,
          jsEventListeners: dom.jsEventListeners,
        },
      },
      frames: {
        count: sorted.length,
        p50Ms: round(percentile(sorted, 0.5)),
        p95Ms: round(percentile(sorted, 0.95)),
        p99Ms: round(percentile(sorted, 0.99)),
        maxMs: round(sorted[sorted.length - 1]),
      },
      skipped: heapMetric ? [] : ["Performance.getMetrics did not report JSHeapUsedSize"],
    };
    process.stdout.write("##PI5SAMPLE## " + JSON.stringify(record) + "\n");
    try {
      await send("Browser.close", {}, undefined, 5000);
    } catch (error) {
      // the browser closing before it answers is the success path
    }
  } finally {
    if (socket) {
      try {
        socket.close();
      } catch (error) {
        // already closed
      }
    }
    const exited = new Promise((resolve) => child.once("exit", resolve));
    try {
      child.kill("SIGTERM");
    } catch (error) {
      // already gone
    }
    await Promise.race([exited, sleep(5000)]);
    if (child.exitCode === null) {
      try {
        child.kill("SIGKILL");
      } catch (error) {
        // already gone
      }
    }
    await rm(profile, { recursive: true, force: true }).catch(() => {});
  }
}

// the exact source copied to the board: the function above, invoked, with its
// failures converted into a marker line the workstation can name.
const REMOTE_SOURCE = [
  "(" + remoteSampler.toString() + ")(process.argv.slice(2)).catch((error) => {",
  '  process.stdout.write("##PI5SKIP## " + JSON.stringify({ reason: String((error && error.message) || error) }) + "\\n");',
  "  process.exit(3);",
  "});",
  "",
].join("\n");

// ---------------------------------------------------------------------------
// dry run

function inspectArtifacts() {
  let wasm = [];
  try {
    wasm = readdirSync(WASM_DIR)
      .filter((name) => name.endsWith(".wasm"))
      .sort()
      .map((name) => ({ name, bytes: statSync(join(WASM_DIR, name)).size }));
  } catch (error) {
    wasm = [];
  }
  const js = JS_SURFACES.map((name) => {
    const path = join(DESIGNER, "assets", name);
    return { name, bytes: existsSync(path) ? statSync(path).size : null };
  });
  const coreNames = existsSync(CORE_DIR) ? readdirSync(CORE_DIR).filter((n) => n.endsWith(".js")).sort() : [];
  const coreTexts = coreNames.map((name) => readFileSync(join(CORE_DIR, name), "utf8"));
  for (let i = 0; i < coreNames.length; i++) {
    js.push({ name: `engine/core/${coreNames[i]}`, bytes: Buffer.byteLength(coreTexts[i], "utf8") });
  }
  const featureNames = existsSync(FEATURE_DIR) ? readdirSync(FEATURE_DIR).filter((n) => n.endsWith(".js")).sort() : [];
  for (const name of featureNames) {
    js.push({ name: `engine/features/${name}`, bytes: Buffer.byteLength(readFileSync(join(FEATURE_DIR, name), "utf8"), "utf8") });
  }
  const engineBytes = coreTexts.length ? Buffer.byteLength(coreTexts.join("\n"), "utf8") : null;
  return { wasm, js, engineBytes };
}

function bytes(value) {
  return value === null ? "MISSING" : `${value.toLocaleString("en-US")} B`;
}

async function dryRun(options) {
  let failures = 0;
  const check = (label, detail, ok) => {
    if (!ok) failures++;
    console.log(`  ${ok ? "PASS" : "FAIL"} ${label}${detail ? ` — ${detail}` : ""}`);
  };
  const info = (label, detail) => console.log(`  INFO ${label}${detail ? ` — ${detail}` : ""}`);

  console.log("=== pi 5 board gate — dry run (nothing is measured) ===");
  console.log(`gate: designer/pi5-board-gate.mjs · schema ${SCHEMA_ID}`);
  console.log(`host: ${options.host ? options.host : "<not given: --dry-run is the default>"}`);

  const major = Number(process.versions.node.split(".")[0]);
  check(`node ${process.versions.node} ≥ ${REQUIRED_NODE_MAJOR}`, "global WebSocket + node: imports", major >= REQUIRED_NODE_MAJOR);

  const ssh = spawnSync("sh", ["-c", "command -v ssh"], { encoding: "utf8" });
  check("ssh on PATH", "the real mode drives the board through ssh", ssh.status === 0 && (ssh.stdout || "").trim() !== "");

  const artifacts = inspectArtifacts();
  check(
    "wasm island artifacts present",
    artifacts.wasm.length > 0
      ? `${artifacts.wasm.length} files in .build/out/Products/Release-webassembly-wasm32`
      : "run: swift package --disable-sandbox plugin wasm-island",
    artifacts.wasm.length > 0,
  );
  const missingJs = artifacts.js.filter((row) => row.bytes === null);
  check(
    "shipped JS surfaces present",
    missingJs.length === 0 ? `${artifacts.js.length} files, ${bytes(artifacts.js.reduce((sum, row) => sum + (row.bytes || 0), 0))} raw` : missingJs.map((row) => row.name).join(", "),
    missingJs.length === 0 && artifacts.engineBytes !== null,
  );
  for (const row of artifacts.wasm) info(`artifact ${row.name}`, bytes(row.bytes));
  info("engine core (assembled partials)", bytes(artifacts.engineBytes));

  // prove the exact script the real mode copies is a runnable module: write the
  // serialised source to a scratch dir and run its --plan mode.
  const scratch = mkdtempSync(join(tmpdir(), "pi5-board-gate-"));
  const samplerPath = join(scratch, "sampler.mjs");
  writeFileSync(samplerPath, REMOTE_SOURCE);
  const planRun = spawnSync(process.execPath, [samplerPath, "--plan"], { encoding: "utf8", timeout: 15000 });
  const planOut = (planRun.stdout || "").trim();
  check(
    `remote sampler (${REMOTE_SOURCE.length.toLocaleString("en-US")} B serialised) runs --plan`,
    planRun.status === 0 && planOut.includes("remote sampler plan:")
      ? firstLine(planOut)
      : firstLine(planRun.stderr) || `exit ${planRun.status}`,
    planRun.status === 0 && planOut.includes("remote sampler plan:"),
  );
  rmSync(scratch, { recursive: true, force: true });

  console.log("");
  console.log("plan:");
  console.log(`  1. ssh shape`);
  console.log(`       ssh ${["-o BatchMode=yes", "-o ConnectTimeout=10", "-o ServerAliveInterval=15", options.sshPort ? `-p ${options.sshPort}` : "[--ssh-port n]", "<host>", "<command>"].join(" ")}`);
  console.log(`     one argv element for <command>; every value inside it goes through shq()`);
  console.log(`  2. board probe`);
  console.log(`       uname -srm · node --version · /proc/meminfo MemTotal · command -v chromium|chromium-browser|google-chrome[-stable]`);
  console.log(`     a board without /proc or node fails loudly; chromium absent skips the tab metrics only`);
  console.log(`  3. server pid`);
  console.log(`       ss -ltnp | grep ':<port>' -> pid=(\\d+)  (fallback: lsof -tiTCP:<port> -sTCP:LISTEN), or --pid`);
  console.log(`  4. server rss`);
  console.log(`       read /proc/<pid>/status fields: VmRSS (kB), VmHWM (kB), Threads`);
  console.log(`       before, then VmRSS at 1 Hz for --duration ${options.duration} s, then after; report min/median/max`);
  console.log(`  5. copy the sampler`);
  console.log(`       base64 -> /tmp/webui-pi5-gate/sampler.mjs on the board; nothing else is installed there`);
  console.log(`  6. cdp calls, in order`);
  console.log(`       Target.getTargets                    -> target count`);
  console.log(`       Target.createTarget {about:blank}`);
  console.log(`       Target.attachToTarget {flatten:true} -> sessionId`);
  console.log(`       Page.enable / Page.navigate ${options.url} / Page.loadEventFired`);
  console.log(`       Runtime.evaluate                   -> ${options.frames} rAF deltas`);
  console.log(`       Performance.enable + Performance.getMetrics -> JSHeapUsedSize`);
  console.log(`       Memory.getDOMCounters              -> documents, nodes, jsEventListeners`);
  console.log(`       Browser.close`);
  console.log(`  7. frame percentiles`);
  console.log(`       ${options.frames} requestAnimationFrame deltas (${options.frames + 1} rAF callbacks), sorted ascending,`);
  console.log(`       nearest-rank p50/p95/p99 (index = ceil(p*n)-1), plus max`);
  console.log(`  8. record`);
  console.log(`       one JSON line on stdout + designer/pi5-board-<timestamp>.json; a missing metric is null + SKIP (reason)`);
  console.log("");
  console.log("output schema:");
  console.log(JSON.stringify(SCHEMA, null, 2));
  console.log("");
  if (failures > 0) {
    console.log(`PI5 BOARD GATE DRY-RUN FAIL — ${failures} prerequisite(s) unsatisfied`);
    process.exitCode = 1;
    return;
  }
  console.log("PI5 BOARD GATE DRY-RUN PASS");
}

// ---------------------------------------------------------------------------
// real mode

function parseStatus(text) {
  const values = { rssKb: null, vmHWMKb: null, threads: null };
  for (const line of (text || "").split("\n")) {
    const match = /^(VmRSS|VmHWM|Threads):\s+(\d+)/.exec(line.trim());
    if (!match) continue;
    if (match[1] === "VmRSS") values.rssKb = Number(match[2]);
    else if (match[1] === "VmHWM") values.vmHWMKb = Number(match[2]);
    else values.threads = Number(match[2]);
  }
  return values;
}

function median(values) {
  if (!values.length) return null;
  const sorted = values.slice().sort((a, b) => a - b);
  const middle = sorted.length >> 1;
  return sorted.length % 2 ? sorted[middle] : Math.round((sorted[middle - 1] + sorted[middle]) / 2);
}

function statusReadCommand(pid) {
  return `awk '/^VmRSS:|^VmHWM:|^Threads:/ {printf "%s %s\\n", $1, $2}' /proc/${pid}/status`;
}

function rssLoopCommand(pid, duration) {
  const samples = duration + 1;
  return [
    `i=0; n=${samples}`,
    `while [ "$i" -lt "$n" ]; do`,
    `  awk '/^VmRSS:|^VmHWM:|^Threads:/ {printf "%s %s\\n", $1, $2}' /proc/${pid}/status`,
    `  i=$((i+1))`,
    `  [ "$i" -lt "$n" ] && sleep 1`,
    "done",
  ].join("\n");
}

function pidDiscoveryCommand(port) {
  return [
    'pid=""',
    "if command -v ss >/dev/null 2>&1; then",
    `  pid=$(ss -ltnp 2>/dev/null | grep -E ':${port}([[:space:]]|$)' | head -1 | sed -n 's/.*pid=\\([0-9]*\\).*/\\1/p')`,
    "fi",
    'if [ -z "$pid" ] && command -v lsof >/dev/null 2>&1; then',
    `  pid=$(lsof -tiTCP:${port} -sTCP:LISTEN 2>/dev/null | head -1)`,
    "fi",
    'if [ -n "$pid" ]; then echo "pid=$pid"; else echo NO_LISTENER; fi',
  ].join("\n");
}

function probeCommand() {
  return [
    "printf 'kernel='; uname -srm 2>/dev/null || echo unknown",
    "printf 'node='; node --version 2>/dev/null || echo MISSING",
    "printf 'memTotalKb='; awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo MISSING",
    "printf 'proc='; [ -r /proc/self/status ] && echo ok || echo MISSING",
    "printf 'chromium='; (command -v chromium || command -v chromium-browser || command -v google-chrome || command -v google-chrome-stable || echo MISSING)",
  ].join("\n");
}

function parseProbe(text) {
  const values = {};
  for (const line of (text || "").split("\n")) {
    const match = /^(kernel|node|memTotalKb|proc|chromium)=(.*)$/.exec(line.trim());
    if (match) values[match[1]] = match[2].trim();
  }
  return values;
}

async function boardRun(options) {
  const skipped = [];
  const record = {
    schema: SCHEMA_ID,
    timestamp: new Date().toISOString(),
    host: options.host,
    board: { kernel: null, node: null, memTotalMiB: null, chromium: null, chromiumVersion: null },
    server: null,
    tab: null,
    frames: null,
    status: "partial",
    skipped,
  };

  console.log("=== pi 5 board gate ===");
  console.log(`board: ${options.host} · port ${options.port} · page ${options.url}`);

  const probeRun = await sshRun(options, probeCommand(), 30000);
  if (probeRun.code !== 0) {
    const why = probeRun.timedOut
      ? `ssh timed out after 30 s`
      : `ssh ${options.host} failed (exit ${probeRun.code}): ${firstLine(probeRun.stderr)}`;
    console.log(`SKIP (${why})`);
    process.exitCode = 2;
    return;
  }
  const probe = parseProbe(probeRun.stdout);
  record.board.kernel = probe.kernel || null;
  record.board.node = probe.node || null;
  record.board.memTotalMiB = probe.memTotalKb && probe.memTotalKb !== "MISSING" ? Math.round(Number(probe.memTotalKb) / 1024) : null;
  record.board.chromium = probe.chromium && probe.chromium !== "MISSING" ? probe.chromium : null;
  console.log(`board: ${record.board.kernel || "unknown kernel"} · node ${record.board.node || "MISSING"} · ${record.board.memTotalMiB ?? "?"} MiB`);

  if (probe.node === "MISSING") skipped.push("board node: no `node` on PATH — the copied sampler cannot run");
  if (probe.proc === "MISSING") skipped.push("board /proc: /proc/self/status is unreadable — no rss sampling");

  // server pid + rss
  let pid = options.pid;
  if (!pid && probe.proc !== "MISSING") {
    const discovered = await sshRun(options, pidDiscoveryCommand(options.port), 15000);
    if (discovered.code === 0) {
      const match = /pid=(\d+)/.exec(discovered.stdout || "") || /^\s*(\d+)\s*$/m.exec(discovered.stdout || "");
      if (match) pid = Number(match[1]);
    }
  }
  const rss = { before: { rssKb: null, vmHWMKb: null, threads: null }, after: { rssKb: null, vmHWMKb: null, threads: null }, samples: [] };
  if (!pid) {
    skipped.push(`server pid: no listener on port ${options.port} and no --pid — start the server on the board or pass --pid`);
  } else if (probe.proc === "MISSING") {
    // already skipped above
  } else {
    console.log(`server: pid ${pid} on :${options.port}`);
    const before = await sshRun(options, statusReadCommand(pid), 15000);
    if (before.code !== 0 || !/VmRSS:/.test(before.stdout || "")) {
      skipped.push(`server rss: /proc/${pid}/status unreadable (${firstLine(before.stderr)})`);
    } else {
      rss.before = parseStatus(before.stdout);
    }

    // the 1 Hz loop runs while the tab phase runs: one ssh process for the
    // whole window, so 60 seconds of samples are not 60 ssh handshakes.
    const loop = sshRun(options, rssLoopCommand(pid, options.duration), (options.duration + 45) * 1000);
    const tabResult = await runSampler(options);
    const loopRun = await loop;
    if (loopRun.code !== 0 && !(loopRun.stdout || "").includes("VmRSS:")) {
      skipped.push(`server rss: sampling loop failed (${firstLine(loopRun.stderr)})`);
    } else {
      rss.samples = (loopRun.stdout || "")
        .split("\n")
        .map((line) => parseStatus(line).rssKb)
        .filter((value) => value !== null);
    }
    const after = await sshRun(options, statusReadCommand(pid), 15000);
    if (after.code === 0 && /VmRSS:/.test(after.stdout || "")) rss.after = parseStatus(after.stdout);

    if (rss.samples.length > 0 || rss.before.rssKb !== null) {
      record.server = {
        pid,
        port: options.port,
        samples: rss.samples.length,
        rssKb: {
          before: rss.before.rssKb,
          min: rss.samples.length ? Math.min(...rss.samples) : null,
          median: median(rss.samples),
          max: rss.samples.length ? Math.max(...rss.samples) : null,
          after: rss.after.rssKb,
        },
        vmHWMKb: { before: rss.before.vmHWMKb, after: rss.after.vmHWMKb },
        threads: { before: rss.before.threads, after: rss.after.threads },
      };
    }
    return finishRun(record, skipped, tabResult);
  }

  // no pid: the tab metrics are still worth collecting, so run the sampler.
  const tabResult = await runSampler(options);
  return finishRun(record, skipped, tabResult);
}

async function runSampler(options) {
  const payload = Buffer.from(REMOTE_SOURCE, "utf8").toString("base64");
  const command = [
    "mkdir -p /tmp/webui-pi5-gate",
    `printf %s ${shq(payload)} | base64 -d > /tmp/webui-pi5-gate/sampler.mjs`,
    `node /tmp/webui-pi5-gate/sampler.mjs --url ${shq(options.url)} --frames ${options.frames} --timeout ${options.tabTimeout} --settle 1500${options.headed ? " --headed" : ""}`,
  ].join(" && ");
  const runResult = await sshRun(options, command, (options.tabTimeout + 90) * 1000);
  let sample = null;
  let skip = null;
  for (const line of (runResult.stdout || "").split("\n")) {
    if (line.startsWith("##PI5SAMPLE## ")) {
      try {
        sample = JSON.parse(line.slice("##PI5SAMPLE## ".length));
      } catch (error) {
        skip = `tab: sampler record was not JSON (${firstLine(line)})`;
      }
    } else if (line.startsWith("##PI5SKIP## ")) {
      try {
        skip = JSON.parse(line.slice("##PI5SKIP## ".length)).reason;
      } catch (error) {
        skip = line.slice("##PI5SKIP## ".length);
      }
    }
  }
  if (!sample && !skip) {
    skip = runResult.timedOut
      ? `tab: sampler timed out after ${options.tabTimeout + 90} s`
      : `tab: sampler produced no record (exit ${runResult.code}): ${firstLine(runResult.stderr)}`;
  }
  return { sample, skip };
}

function finishRun(record, skipped, tabResult) {
  const payload = tabResult.sample;
  if (tabResult.skip) skipped.push(tabResult.skip);
  if (payload && payload.tab && payload.frames) {
    record.board.chromium = record.board.chromium || payload.chromium || null;
    record.board.chromiumVersion = payload.chromiumVersion || null;
    record.tab = {
      jsHeapUsedSizeB: payload.tab.jsHeapUsedSizeB ?? null,
      dom: {
        documents: payload.tab.dom.documents ?? null,
        nodes: payload.tab.dom.nodes ?? null,
        jsEventListeners: payload.tab.dom.jsEventListeners ?? null,
      },
      targets: payload.targets ?? null,
      mode: payload.mode ?? null,
    };
    record.frames = {
      count: payload.frames.count,
      p50Ms: payload.frames.p50Ms,
      p95Ms: payload.frames.p95Ms,
      p99Ms: payload.frames.p99Ms,
      maxMs: payload.frames.maxMs,
      method: "requestAnimationFrame delta array, sorted, nearest-rank percentiles",
    };
    for (const reason of payload.skipped || []) skipped.push(`tab: ${reason}`);
  }

  record.status = skipped.length === 0 ? "measured" : "partial";
  record.skipped = skipped;

  console.log("");
  if (record.server) {
    const rss = record.server.rssKb;
    console.log(`server pid ${record.server.pid}: VmRSS before ${rss.before ?? "?"} / min ${rss.min ?? "?"} / median ${rss.median ?? "?"} / max ${rss.max ?? "?"} / after ${rss.after ?? "?"} KiB over ${record.server.samples} samples`);
    console.log(`server peak (VmHWM): ${record.server.vmHWMKb.before ?? "?"} -> ${record.server.vmHWMKb.after ?? "?"} KiB, threads ${record.server.threads.before ?? "?"} -> ${record.server.threads.after ?? "?"}`);
  } else {
    console.log("server: not measured");
  }
  if (record.tab) {
    console.log(`tab: JSHeapUsedSize ${record.tab.jsHeapUsedSizeB?.toLocaleString("en-US") ?? "?"} B, DOM ${record.tab.dom.nodes} nodes / ${record.tab.dom.documents} documents / ${record.tab.dom.jsEventListeners} listeners, ${record.tab.targets} targets, ${record.tab.mode}`);
  } else {
    console.log("tab: not measured");
  }
  if (record.frames) {
    console.log(`frames: ${record.frames.count} rAF deltas, p50 ${record.frames.p50Ms} ms, p95 ${record.frames.p95Ms} ms, p99 ${record.frames.p99Ms} ms, max ${record.frames.maxMs} ms`);
  } else {
    console.log("frames: not measured");
  }
  for (const reason of skipped) console.log(`SKIP (${reason})`);

  const stamp = new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d+Z$/, "Z");
  const recordPath = join(DESIGNER, `pi5-board-${stamp}.json`);
  writeFileSync(recordPath, JSON.stringify(record, null, 2) + "\n");
  console.log(`record: ${recordPath}`);
  console.log(JSON.stringify(record));
  console.log(record.status === "measured" ? "PI5 BOARD GATE MEASURED" : "PI5 BOARD GATE PARTIAL — see SKIP reasons");
  process.exitCode = record.status === "measured" ? 0 : 3;
}

// ---------------------------------------------------------------------------

async function main() {
  let options;
  try {
    options = parseArgs(process.argv.slice(2));
  } catch (error) {
    console.error(String((error && error.message) || error));
    console.error(USAGE);
    process.exitCode = 1;
    return;
  }
  if (options.help) {
    console.log(USAGE);
    return;
  }
  if (options.dryRun) {
    await dryRun(options);
    return;
  }
  await boardRun(options);
}

await main();
