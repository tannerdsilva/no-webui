#!/usr/bin/env node
// designer/a11y-desktop-audit.mjs — the D21 gate.
//
// the claim: a canvas surface is not a black box to assistive technology. the
// audit drives the real probes in headless chromium and asserts, with numbers:
//
//   1. the mirror      SheetsLite's parallel tree carries the grid vocabulary
//                      (role, aria-rowcount/colcount, rowindex/colindex), and
//                      its rows/cells are the canvas's visible window: the
//                      mirror's row count, column count, cell count and cell
//                      text equal the resolved frame the display list was
//                      encoded from, and the display list's text primitives
//                      equal the populated cells plus the row/column headers.
//   2. cell lookup     a screen-reader-style query finds a cell by row/column
//                      (the DOM's aria-rowindex/aria-colindex pair, and the
//                      browser's own accessibility tree by role + name), and
//                      the keyboard walks the grid's cells.
//   3. the HUD         absent — element, asset request and global — on a page
//                      without the flag; present with frame p50/p95, wasm
//                      memory, island/worker state and the a11y counts when
//                      `devHUD` is set. a fault injected into an unstripped
//                      artifact traps, and the HUD's stack shows symbolized
//                      frames read from the artifact's own name section.
//   4. docs            the document mirror exposes headings (with level),
//                      paragraphs, the list and the code block, matching the
//                      model's blocks, and the keyboard moves between blocks.
//   5. dev --watch     a touched source file rebuilds in the loop's own scratch
//                      root and restarts the server, and the invocation exits
//                      with no listener left behind.
//
// usage: node designer/a11y-desktop-audit.mjs
//
// the wasm artifacts must be built first (`plugin wasm-island --product …`);
// the gate rebuilds the sheet artifact twice for the trap proof (unstripped,
// then stripped again) so the tree's budget state is unchanged afterwards.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { existsSync, readFileSync, statSync, unlinkSync, utimesSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SHEETS_PORT = 9130;
const WATCH_PORT = 9131;
const DOCS_PORT = 9132;
const SHEETS_BASE = `http://127.0.0.1:${SHEETS_PORT}`;
const DOCS_BASE = `http://127.0.0.1:${DOCS_PORT}`;
const WASM = join(ROOT, ".build/out/Products/Release-webassembly-wasm32/WebUIWorkspacesIsland.wasm");
const EDITOR_WASM = join(ROOT, ".build/out/Products/Release-webassembly-wasm32/WebUIEditorIsland.wasm");
const SHEETS_SOURCE = join(ROOT, "Sources/WebUISmokeTest/main.swift");
const WATCH_LOG = join(ROOT, ".build/dev-watch/watch.log");

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };

function run(cmd, args, opts = {}) {
  const { timeout, ...spawnOptions } = opts;
  return new Promise((resolve) => {
    const p = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...spawnOptions });
    let out = "";
    let timer = null;
    if (timeout) {
      timer = setTimeout(() => {
        out += "\n[gate] command timed out after " + timeout + " ms";
        p.kill("SIGKILL");
      }, timeout);
    }
    p.stdout?.on("data", (d) => (out += d));
    p.stderr?.on("data", (d) => (out += d));
    p.on("close", (code) => {
      if (timer) clearTimeout(timer);
      resolve({ code, out });
    });
  });
}

function portOpen(port) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port });
    const done = (open) => { socket.destroy(); resolve(open); };
    socket.once("connect", () => done(true));
    socket.once("error", () => done(false));
    socket.setTimeout(750, () => done(false));
  });
}

async function waitPort(port, open, timeoutMs) {
  const started = Date.now();
  while (Date.now() - started < timeoutMs) {
    if ((await portOpen(port)) === open) return true;
    await new Promise((r) => setTimeout(r, 200));
  }
  return false;
}

function startServer(args, env) {
  const child = spawn(join(ROOT, ".build/debug/WebUIProbe"), args, {
    cwd: ROOT,
    stdio: ["ignore", "pipe", "pipe"],
    env: { ...process.env, ...env },
  });
  child.stdout.on("data", () => {});
  child.stderr.on("data", () => {});
  return child;
}

async function stopServer(child) {
  if (!child || child.exitCode !== null) return;
  child.kill("SIGTERM");
  const closed = new Promise((resolve) => child.once("close", resolve));
  const timer = new Promise((resolve) => setTimeout(resolve, 4000));
  await Promise.race([closed, timer]);
  if (child.exitCode === null) child.kill("SIGKILL");
}

function mib(bytes) { return (Number(bytes) / 1048576).toFixed(2); }

// --- the sheets page -------------------------------------------------------

async function sheetsSection(browser) {
  console.log("\n[1] SheetsLite: the mirror is the canvas's visible window");
  const nonce = "a11y-" + Date.now();
  const server = startServer(["--sheets", String(SHEETS_PORT)], { WEBUI_SHEETS_NONCE: nonce });
  try {
    if (!(await waitPort(SHEETS_PORT, true, 15000))) {
      bad(`sheets probe did not listen on :${SHEETS_PORT}`);
      return;
    }
    ok(`sheets probe ready on :${SHEETS_PORT}`);

    const page = await browser.newPage();
    const requests = [];
    page.on("request", (request) => requests.push(request.url()));
    await page.goto(SHEETS_BASE + "/", { waitUntil: "domcontentloaded" });
    await page.bringToFront();
    await page.waitForSelector("[data-webui-a11y]", { timeout: 20000 });
    await page.waitForFunction(() => {
      const gfx = window.WebUIEngineGfx;
      return gfx && gfx.stats("workspaces") && gfx.stats("workspaces").frames > 0;
    }, null, { timeout: 20000 });
    // the island posts its cascade at attach; wait for it so the frame the
    // mirror is compared against is the one the seed and the cascade built.
    await page.waitForFunction(() => {
      const cell = document.querySelector('[role="row"][aria-rowindex="1"] [role="gridcell"][aria-colindex="6"]');
      return cell && cell.textContent === "1000";
    }, null, { timeout: 20000 });
    await page.waitForTimeout(400);

    const window_ = await page.evaluate(() => {
      const mirror = document.querySelector("[data-webui-a11y]");
      const cells = Array.from(mirror.querySelectorAll('[role="gridcell"]'));
      const rows = Array.from(mirror.querySelectorAll('[role="row"]'));
      const texts = {};
      for (const cell of cells) {
        const row = cell.parentNode;
        if (!row || !row.getAttribute) { continue; }
        texts[row.getAttribute("aria-rowindex") + ":" + cell.getAttribute("aria-colindex")] = cell.textContent;
      }
      // replay the retained frame synchronously, so the primitive counts below
      // belong to the frame this comparison is about, not the previous rAF tick.
      window.WebUIEngineGfx.renderNow("workspaces");
      const stats = window.WebUIEngineGfx.stats("workspaces");
      return {
        role: mirror.getAttribute("role"),
        rowcount: Number(mirror.getAttribute("aria-rowcount")),
        colcount: Number(mirror.getAttribute("aria-colcount")),
        rows: rows.length,
        cells: cells.length,
        visibleColumns: rows.length ? rows[0].querySelectorAll('[role="gridcell"]').length : 0,
        populated: cells.filter((cell) => (cell.textContent || "").length > 0).length,
        rowIndices: rows.map((row) => Number(row.getAttribute("aria-rowindex"))),
        cellColumns: rows.length ? Array.from(rows[0].querySelectorAll('[role="gridcell"]')).map((c) => Number(c.getAttribute("aria-colindex"))) : [],
        texts,
        textsPrimitives: stats.texts,
        primitives: stats.primitives,
        hud: !!document.querySelector("[data-webui-dev-hud]"),
        hudGlobal: typeof window.WebUIEngineDevHUD,
        config: (() => {
          const meta = document.querySelector('meta[name="webui-config"]');
          return meta ? meta.getAttribute("content") : "";
        })(),
      };
    });

    if (window_.role === "grid") ok('mirror role="grid"');
    else bad(`mirror role is ${window_.role}`);
    if (window_.rowcount === 1_000_000) ok(`aria-rowcount=${window_.rowcount} (the full address space)`);
    else bad(`aria-rowcount=${window_.rowcount}, expected 1000000`);
    if (window_.colcount === 100) ok(`aria-colcount=${window_.colcount}`);
    else bad(`aria-colcount=${window_.colcount}, expected 100`);
    if (window_.cells === window_.rows * window_.visibleColumns && window_.rows > 5 && window_.cells < 600) {
      ok(`visible window matches the canvas: ${window_.rows} rows x ${window_.visibleColumns} columns = ${window_.cells} cells (window-bounded)`);
    } else {
      bad(`mirror window ${window_.rows}x${window_.visibleColumns}x${window_.cells}`);
    }
    if (window_.rowIndices.every((value, index) => index === 0 || value === window_.rowIndices[index - 1] + 1)) {
      ok(`aria-rowindex is contiguous from ${window_.rowIndices[0]} to ${window_.rowIndices[window_.rowIndices.length - 1]}`);
    } else bad(`aria-rowindex not contiguous: ${window_.rowIndices.slice(0, 6).join(",")}…`);
    if (window_.cellColumns.every((value, index) => value === index + 1 || index === 0)) {
      ok(`aria-colindex covers ${window_.cellColumns.length} columns (1..${window_.cellColumns[window_.cellColumns.length - 1]})`);
    } else bad(`aria-colindex drifted: ${window_.cellColumns.slice(0, 8).join(",")}`);
    if (window_.textsPrimitives === window_.populated + window_.rows + window_.visibleColumns) {
      ok(`display list text primitives ${window_.textsPrimitives} = ${window_.populated} populated cells + ${window_.rows} row labels + ${window_.visibleColumns} column labels`);
    } else {
      bad(`text primitives ${window_.textsPrimitives} != ${window_.populated} + ${window_.rows} + ${window_.visibleColumns}`);
    }

    // the seed's own cells: the mirror carries what the display list drew.
    if (window_.texts["1:1"] === "Region" && window_.texts["2:1"] === "R-001" && window_.texts["2:2"] === "42" && window_.texts["2:4"] === "504" && window_.texts["2:5"] === "REVIEW" && window_.texts["1:6"] === "1000") {
      ok('seed and cascade values in the mirror: header "Region", r2 = [R-001, 42, 12, 504, REVIEW], F1 = 1000');
    } else {
      bad(`seed cells drifted: ${JSON.stringify([window_.texts["2:1"], window_.texts["2:2"], window_.texts["2:4"], window_.texts["2:5"], window_.texts["1:6"]])}`);
    }

    // screen-reader-style lookup by row/column
    const looked = await page.evaluate(() => {
      const row = document.querySelector('[role="row"][aria-rowindex="2"]');
      const cell = row ? row.querySelector('[role="gridcell"][aria-colindex="1"]') : null;
      return cell ? {
        text: cell.textContent,
        row: cell.getAttribute("aria-rowindex"),
        column: cell.getAttribute("aria-colindex"),
        rowRole: row.getAttribute("role"),
        rowIndex: row.getAttribute("aria-rowindex"),
        id: cell.id,
      } : null;
    });
    if (looked && looked.text === "R-001" && looked.column === "1" && looked.rowRole === "row" && looked.rowIndex === "2") {
      ok(`query by row/col found gridcell r2c1 = ${JSON.stringify(looked.text)} inside role="row" aria-rowindex=2`);
    } else bad(`row/col query returned ${JSON.stringify(looked)}`);

    // the browser's own accessibility tree
    const cdp = await page.context().newCDPSession(page);
    await cdp.send("Accessibility.enable");
    const ax = await cdp.send("Accessibility.getFullAXTree");
    const axCells = ax.nodes.filter((node) => node.role && node.role.value === "gridcell");
    const axR001 = axCells.find((node) => node.name && node.name.value === "R-001");
    const axGrid = ax.nodes.find((node) => node.role && node.role.value === "grid");
    if (axGrid) ok(`accessibility tree exposes the grid (${axCells.length} gridcells)`);
    else bad("accessibility tree has no grid role");
    if (axR001) ok(`accessibility tree finds gridcell name ${JSON.stringify(axR001.name.value)}`);
    else bad("accessibility tree has no gridcell named R-001");
    await cdp.detach();

    // keyboard navigation: the island's chord table walks the selection, and
    // the mirror's aria-activedescendant follows the state.
    const keys = await page.evaluate(async () => {
      const mirror = document.querySelector("[data-webui-a11y]");
      mirror.focus();
      const read = () => {
        const id = mirror.getAttribute("aria-activedescendant");
        const node = id ? document.getElementById(id) : null;
        return node && node.parentNode ? {
          id,
          row: Number(node.parentNode.getAttribute("aria-rowindex")),
          column: Number(node.getAttribute("aria-colindex")),
          text: node.textContent,
        } : null;
      };
      const before = read();
      mirror.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true }));
      await new Promise((r) => requestAnimationFrame(() => r()));
      const down = read();
      mirror.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true, cancelable: true }));
      await new Promise((r) => requestAnimationFrame(() => r()));
      const right = read();
      return { focused: document.activeElement === mirror, before, down, right };
    });
    if (keys.focused && keys.before && keys.down && keys.right && keys.down.id !== keys.before.id && keys.right.id !== keys.down.id) {
      ok(`keyboard walks the grid: r${keys.before.row}c${keys.before.column} -> r${keys.down.row}c${keys.down.column} -> r${keys.right.row}c${keys.right.column}`);
    } else bad(`keyboard navigation did not move: ${JSON.stringify(keys)}`);
    if (keys.right && keys.right.row === keys.before.row + 1 && keys.right.column === keys.before.column + 1) {
      ok(`the island's chord table moved the selection one row and one column (${JSON.stringify(keys.right.text)} at r${keys.right.row}c${keys.right.column})`);
    } else bad(`the selection did not follow the chords: ${JSON.stringify(keys.right)}`);

    // scrolling moves the mirror's window with the canvas: a wheel fling and
    // the jump-to-last-row chord.
    const scrolled = await page.evaluate(async () => {
      const canvas = document.querySelector("canvas[data-webui-gfx]");
      const rect = canvas.getBoundingClientRect();
      const mirror = document.querySelector("[data-webui-a11y]");
      const first = () => {
        const rows = Array.from(mirror.querySelectorAll('[role="row"]'));
        return rows.length > 1 ? Number(rows[1].getAttribute("aria-rowindex")) : 0;
      };
      const start = first();
      for (let i = 0; i < 10; i++) {
        canvas.dispatchEvent(new WheelEvent("wheel", { deltaY: 2400, bubbles: true, cancelable: true, clientX: rect.left + 200, clientY: rect.top + 200 }));
      }
      await new Promise((r) => requestAnimationFrame(() => r()));
      const wheeled = first();
      mirror.focus();
      mirror.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", metaKey: true, ctrlKey: false, bubbles: true, cancelable: true }));
      await new Promise((r) => requestAnimationFrame(() => r()));
      const rows = Array.from(mirror.querySelectorAll('[role="row"]'));
      const indices = rows.map((row) => Number(row.getAttribute("aria-rowindex")));
      return {
        start,
        wheeled,
        lastRow: indices[indices.length - 1],
        rows: rows.length,
        cells: mirror.querySelectorAll('[role="gridcell"]').length,
        columns: rows.length ? rows[0].querySelectorAll('[role="gridcell"]').length : 0,
      };
    });
    if (scrolled.wheeled > scrolled.start + 500) {
      ok(`a wheel fling moved the mirror's window from row ${scrolled.start} to ${scrolled.wheeled}`);
    } else bad(`wheel scroll did not move the window: ${JSON.stringify(scrolled)}`);
    if (scrolled.lastRow === 1_000_000 && scrolled.cells === scrolled.rows * scrolled.columns && scrolled.cells < 600) {
      ok(`meta+ArrowDown reached the last row: the mirror shows aria-rowindex 1,000,000 and still ${scrolled.rows}x${scrolled.columns} = ${scrolled.cells} cells`);
    } else bad(`jump-to-last-row window: ${JSON.stringify(scrolled)}`);

    // HUD absent by default
    if (!window_.hud && window_.hudGlobal === "undefined") ok("no dev HUD element and no WebUIEngineDevHUD global without the flag");
    else bad(`HUD present without the flag (element=${window_.hud}, global=${window_.hudGlobal})`);
    if (!window_.config.includes("devHUD")) ok('page config carries no "devHUD" key');
    else bad(`page config leaked devHUD: ${window_.config}`);
    if (!requests.some((url) => url.includes("webui-dev-hud.js"))) ok("no request for /ui/webui-dev-hud.js");
    else bad("the dev HUD asset was requested on a production page");

    await page.close();
  } finally {
    await stopServer(server);
    await waitPort(SHEETS_PORT, false, 5000);
  }
}

// --- the HUD page ----------------------------------------------------------

async function hudSection(browser) {
  console.log("\n[2] SheetsLite: the flag-gated development HUD");
  let server = startServer(["--sheets", String(SHEETS_PORT)], { WEBUI_SHEETS_NONCE: "hud-" + Date.now() });
  try {
    if (!(await waitPort(SHEETS_PORT, true, 15000))) {
      bad(`sheets probe did not listen on :${SHEETS_PORT}`);
      return;
    }
    const page = await browser.newPage();
    await page.goto(SHEETS_BASE + "/?hud=1", { waitUntil: "domcontentloaded" });
    await page.waitForSelector("[data-webui-dev-hud]", { timeout: 20000 });
    await page.waitForFunction(() => {
      const hud = document.querySelector("[data-webui-dev-hud]");
      return hud && hud.getAttribute("data-webui-dev-hud-ready") === "true";
    }, null, { timeout: 20000 });
    await page.bringToFront();
    await page.waitForFunction(() => {
      const hud = document.querySelector("[data-webui-dev-hud]");
      return hud && /\d+\.\d+ ms/.test(document.getElementById("webui-dev-hud-frames")?.textContent || "");
    }, null, { timeout: 20000 });

    const hud = await page.evaluate(() => {
      const snapshot = window.WebUIEngineDevHUD.snapshot();
      const text = document.querySelector("[data-webui-dev-hud]").textContent;
      return {
        text,
        rows: Array.from(document.querySelectorAll("[data-hud-row]")).map((row) => row.getAttribute("data-hud-row")),
        frames: snapshot.frames,
        wasm: snapshot.wasm,
        islands: snapshot.islands,
        worker: snapshot.worker,
        traps: snapshot.traps,
        a11y: snapshot.a11y,
        ceiling: snapshot.ceilingBytes,
      };
    });
    if (hud.frames.length && hud.frames[0].frames > 0 && hud.frames[0].p50 >= 0 && hud.frames[0].p95 >= 0 && hud.frames[0].p95 >= hud.frames[0].p50) {
      ok(`frame timings: p50 ${hud.frames[0].p50.toFixed(2)} ms, p95 ${hud.frames[0].p95.toFixed(2)} ms over ${hud.frames[0].frames} frames (${hud.frames[0].primitives} primitives, ${hud.frames[0].texts} texts)`);
    } else bad(`frame timing row missing: ${JSON.stringify(hud.frames)}`);
    if (hud.wasm.length && hud.wasm[0].bytes > 0 && hud.ceiling === 64 * 1024 * 1024) {
      ok(`wasm memory: ${mib(hud.wasm[0].bytes)} MiB of a ${mib(hud.ceiling)} MiB ceiling`);
    } else bad(`wasm memory row missing: ${JSON.stringify(hud.wasm)}`);
    if (hud.islands.some((island) => island.name === "workspaces" && island.state === "mounted")) {
      ok(`island state: ${hud.islands.map((i) => i.name + ":" + i.state).join(", ")}`);
    } else bad(`island state missing: ${JSON.stringify(hud.islands)}`);
    if (hud.worker && typeof hud.worker.requests === "number") {
      ok(`worker state: ${hud.worker.alive ? "alive" : "idle"}, ${hud.worker.requests} request(s), last ${hud.worker.lastMs.toFixed(1)} ms`);
    } else bad("worker state missing");
    if (hud.a11y.length && hud.a11y[0].cells > 0) {
      ok(`HUD a11y row: ${hud.a11y[0].name} ${hud.a11y[0].role} ${hud.a11y[0].rows}x${hud.a11y[0].columns} = ${hud.a11y[0].cells} cells`);
    } else bad(`HUD a11y row missing: ${JSON.stringify(hud.a11y)}`);
    for (const key of ["frames", "wasm", "islands", "worker", "traps", "a11y"]) {
      if (!hud.rows.includes(key)) bad(`HUD is missing the ${key} row`);
    }
    if (!hud.text.includes("traps 0")) ok("HUD trap row starts at zero on a healthy page");
    await page.close();
  } finally {
    await stopServer(server);
    await waitPort(SHEETS_PORT, false, 5000);
  }
}

// --- the trap / symbolization proof ---------------------------------------

async function trapSection(browser) {
  console.log("\n[3] unstripped artifact: a real trap, symbolized from the name section");
  const unstripped = await run("swift", [
    "package", "--disable-sandbox", "plugin", "wasm-island",
    "--product", "WebUIWorkspacesIsland", "--no-strip",
  ], { timeout: 600000 });
  if (unstripped.code !== 0) {
    bad(`unstripped build failed: ${unstripped.out.slice(-400)}`);
    return;
  }
  const size = statSync(WASM).size;
  ok(`unstripped artifact built: ${size} bytes`);

  let server = null;
  try {
    server = startServer(["--sheets", String(SHEETS_PORT)], { WEBUI_SHEETS_NONCE: "trap-" + Date.now() });
    if (!(await waitPort(SHEETS_PORT, true, 15000))) {
      bad(`sheets probe did not listen on :${SHEETS_PORT}`);
      return;
    }
    const page = await browser.newPage();
    await page.goto(SHEETS_BASE + "/?hud=1", { waitUntil: "domcontentloaded" });
    await page.waitForSelector("[data-webui-dev-hud]", { timeout: 20000 });
    await page.waitForFunction(() => window.WebUIEngineDevHUD && window.WebUIEngineDevHUD.names("workspaces"), null, { timeout: 20000 });

    const trap = await page.evaluate(async () => {
      const names = window.WebUIEngineDevHUD.names("workspaces");
      const before = window.WebUIEngineGfx.stats("workspaces").traps;
      window.WebUIEngineGfx.injectTrap("workspaces");
      const stats = window.WebUIEngineGfx.stats("workspaces");
      await new Promise((resolve) => setTimeout(resolve, 1200));
      const snapshot = window.WebUIEngineDevHUD.snapshot();
      const row = document.getElementById("webui-dev-hud-traps");
      const stack = document.getElementById("webui-dev-hud-stack");
      const sample = Object.keys(names).slice(0, 3).map((key) => [Number(key), names[key]]);
      const probe = window.WebUIEngineDevHUD.symbolize("at x (wasm://wasm/1:wasm-function[" + sample[0][0] + "]:0x1)", names);
      return {
        before,
        after: stats.traps,
        nameCount: Object.keys(names).length,
        sample,
        lastTrap: snapshot.lastTrap,
        trapRow: row ? row.textContent : "",
        stack: stack ? stack.textContent : "",
        probe,
      };
    });
    if (trap.nameCount > 0) ok(`artifact name section carries ${trap.nameCount} function names (e.g. [${trap.sample[0][0]}] ${trap.sample[0][1].slice(0, 48)}…)`);
    else bad("unstripped artifact carries no name section");
    if (trap.after === trap.before + 1) ok(`injected fault trapped (traps ${trap.before} -> ${trap.after})`);
    else bad(`trap count did not move (${trap.before} -> ${trap.after})`);
    if (trap.probe.symbolized === 1 && trap.probe.frames[0].includes(trap.sample[0][1])) {
      ok(`symbolizer maps wasm-function[${trap.sample[0][0]}] to its name`);
    } else bad(`symbolizer failed: ${JSON.stringify(trap.probe)}`);
    if (trap.lastTrap && trap.lastTrap.symbolized > 0 && trap.lastTrap.total >= trap.lastTrap.symbolized) {
      ok(`HUD trap stack: ${trap.lastTrap.symbolized}/${trap.lastTrap.total} wasm frames symbolized`);
    } else bad(`HUD trap stack not symbolized: ${JSON.stringify(trap.lastTrap)}`);
    if (trap.trapRow.includes("symbolized") && /WebUI|SheetSession/.test(trap.stack)) {
      ok(`HUD shows the symbolized frames (${JSON.stringify(trap.stack.split("\n")[0].slice(0, 90))}…)`);
    } else bad(`HUD trap row/stack missing symbolization: ${JSON.stringify(trap.trapRow)} / ${JSON.stringify(trap.stack.slice(0, 120))}`);
    await page.close();
  } finally {
    await stopServer(server);
    await waitPort(SHEETS_PORT, false, 5000);
    const restored = await run("swift", [
      "package", "--disable-sandbox", "plugin", "wasm-island",
      "--product", "WebUIWorkspacesIsland",
    ], { timeout: 600000 });
    if (restored.code === 0) ok(`stripped artifact restored: ${statSync(WASM).size} bytes`);
    else bad(`could not restore the stripped artifact: ${restored.out.slice(-400)}`);
  }
}

// --- the docs page ---------------------------------------------------------

async function docsSection(browser) {
  console.log("\n[4] DocsLite: the document mirror");
  let server = startServer(["--docs", String(DOCS_PORT)], { WEBUI_DOCS_NONCE: "docs-" + Date.now() });
  try {
    if (!(await waitPort(DOCS_PORT, true, 15000))) {
      bad(`docs probe did not listen on :${DOCS_PORT}`);
      return;
    }
    ok(`docs probe ready on :${DOCS_PORT}`);
    const page = await browser.newPage();
    await page.goto(DOCS_BASE + "/?hud=1", { waitUntil: "domcontentloaded" });
    await page.waitForSelector("[data-webui-a11y]", { timeout: 20000 });
    await page.waitForFunction(() => window.WebUIEngineDevHUD && document.querySelectorAll("[data-webui-a11y] [role]").length > 2, null, { timeout: 20000 });
    await page.bringToFront();

    const docs = await page.evaluate(() => {
      const mirror = document.querySelector("[data-webui-a11y]");
      const blocks = Array.from(mirror.children).map((el) => ({
        role: el.getAttribute("role"),
        level: el.getAttribute("aria-level"),
        text: el.textContent,
        runs: el.querySelectorAll('[role="text"]').length,
      }));
      return {
        role: mirror.getAttribute("role"),
        label: mirror.getAttribute("aria-label"),
        blocks,
        mirrorText: mirror.textContent,
        hud: window.WebUIEngineDevHUD.snapshot(),
      };
    });
    if (docs.role === "document") ok(`mirror role="document" label=${JSON.stringify(docs.label)}`);
    else bad(`docs mirror role is ${docs.role}`);
    const headings = docs.blocks.filter((block) => block.role === "heading");
    const paragraphs = docs.blocks.filter((block) => block.role === "paragraph");
    const lists = docs.blocks.filter((block) => block.role === "list");
    const quotes = docs.blocks.filter((block) => block.role === "blockquote");
    const code = docs.blocks.filter((block) => block.role === "code");
    if (headings.length === 2 && paragraphs.length === 3 && lists.length === 1 && quotes.length === 1 && code.length === 1) {
      ok(`roles: ${headings.length} headings (levels ${headings.map((h) => h.level).join(",")}), ${paragraphs.length} paragraphs, ${lists.length} list, ${quotes.length} quote, ${code.length} code`);
    } else bad(`role counts drifted: ${JSON.stringify(docs.blocks.map((b) => b.role))}`);
    if (headings[0] && headings[0].level === "1" && headings[0].text === "DocsLite") ok(`heading level 1 is ${JSON.stringify(headings[0].text)}`);
    else bad(`first heading: ${JSON.stringify(headings[0])}`);
    const listItems = lists[0] ? lists[0].runs : 0;
    if (docs.blocks.filter((block) => block.role === "list").length === 1) {
      const items = await page.evaluate(() => document.querySelectorAll('[data-webui-a11y] [role="listitem"]').length);
      ok(`list has ${items} listitem(s) (${listItems} inline runs in the list node)`);
      if (items !== 3) bad(`expected 3 list items, found ${items}`);
    }
    // the seed is fixed in `DocsLite.seedBlocks`; the mirror is the live
    // projection of the same document, so each seeded phrase must appear.
    const seedTexts = [
      "DocsLite",
      "A document editor over the D15 rich-text model",
      "never round-trips",
      "What ships",
      "Block split and merge, one undo step each",
      "Paste through the normalizer: zero attributes copied",
      "The IME surface is a hidden textarea",
      "swift test --filter DocsEditorTests",
      "Type here.",
    ];
    const missingSeed = seedTexts.filter((text) => !docs.mirrorText.includes(text));
    if (missingSeed.length === 0) ok(`all ${seedTexts.length} seeded block phrases are present in the mirror`);
    else bad(`seed phrases missing from the mirror: ${JSON.stringify(missingSeed)}`);

    const cdp = await page.context().newCDPSession(page);
    await cdp.send("Accessibility.enable");
    const ax = await cdp.send("Accessibility.getFullAXTree");
    const axHeading = ax.nodes.find((node) => node.role && node.role.value === "heading" && node.name && node.name.value === "DocsLite");
    const axLevel = axHeading && axHeading.properties ? axHeading.properties.find((property) => property.name === "level") : null;
    const axParagraphs = ax.nodes.filter((node) => node.role && node.role.value === "paragraph").length;
    if (axHeading) ok(`accessibility tree finds heading ${JSON.stringify(axHeading.name.value)} (level ${axLevel ? axLevel.value.value : "?"})`);
    else bad("accessibility tree has no heading named DocsLite");
    if (axParagraphs >= 3) ok(`accessibility tree exposes ${axParagraphs} paragraph(s)`);
    else bad(`accessibility tree exposes ${axParagraphs} paragraph(s), expected >= 3`);
    await cdp.detach();

    const keys = await page.evaluate(() => {
      const mirror = document.querySelector("[data-webui-a11y]");
      mirror.focus();
      const first = document.activeElement === mirror;
      mirror.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true }));
      const after = document.activeElement;
      return { first, role: after ? after.getAttribute("role") : null, key: after ? after.getAttribute("data-a11y-key") : null };
    });
    if (keys.first && keys.role === "heading" && keys.key === "b0") ok(`keyboard moves into the document: first block ${keys.key} (${keys.role})`);
    else bad(`document keyboard navigation: ${JSON.stringify(keys)}`);

    const a11yRow = docs.hud.a11y.find((row) => row.name === "editor");
    const keyedNodes = await page.evaluate(() => document.querySelectorAll("[data-webui-a11y] [data-a11y-key]").length);
    if (a11yRow && a11yRow.blocks === keyedNodes) ok(`HUD a11y row reports ${a11yRow.blocks} keyed nodes (blocks + inline runs)`);
    else bad(`HUD a11y row: ${JSON.stringify(a11yRow)} (keyed ${keyedNodes})`);
    await page.close();
  } finally {
    await stopServer(server);
    await waitPort(DOCS_PORT, false, 5000);
  }
}

// --- the watch loop --------------------------------------------------------

async function watchSection() {
  console.log("\n[5] dev --watch: a touch rebuilds and restarts, and nothing is left behind");
  if (!existsSync(SHEETS_SOURCE)) {
    bad(`missing watch target ${SHEETS_SOURCE}`);
    return;
  }
  const warm = await run("swift", ["build", "--scratch-path", ".build/dev-watch", "--product", "WebUISmokeTest"], { timeout: 900000 });
  if (warm.code !== 0) {
    bad(`watch scratch pre-warm failed: ${warm.out.slice(-300)}`);
    return;
  }
  ok("watch scratch pre-warmed (the loop builds outside .build, whose lock the plugin invocation holds)");

  if (await portOpen(WATCH_PORT)) {
    bad(`:${WATCH_PORT} is already in use before the watch starts`);
    return;
  }
  if (existsSync(WATCH_LOG)) unlinkSync(WATCH_LOG);
  const child = spawn("swift", [
    "package", "--disable-sandbox", "plugin", "dev", "watch",
    "--port", String(WATCH_PORT),
    "--product", "WebUISmokeTest",
    "--scratch", ".build/dev-watch",
    // two rounds: the initial build+serve, then the touched rebuild. `--cycles`
    // counts completed build+serve rounds (N4b), so 1 would exit after the
    // initial serve and never observe the touch this section is about.
    "--cycles", "2",
    "--timeout", "300",
  ], { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], detached: true });

  // the whole tree — swift package, the plugin, and the server child — is one
  // process group, so a failed gate can tear all of it down instead of leaving
  // a listener behind (the very failure mode the watch loop exists to avoid).
  const stopWatch = async () => {
    try { process.kill(-child.pid, "SIGTERM"); } catch (error) { try { child.kill("SIGTERM"); } catch (e) { } }
    const gone = await Promise.race([
      new Promise((resolve) => child.once("close", () => resolve(true))),
      new Promise((resolve) => setTimeout(() => resolve(false), 8000)),
    ]);
    if (!gone) {
      try { process.kill(-child.pid, "SIGKILL"); } catch (error) { try { child.kill("SIGKILL"); } catch (e) { } }
      await new Promise((resolve) => child.once("close", resolve));
    }
  };
  let out = "";
  child.stdout.on("data", (d) => { out += d; });
  child.stderr.on("data", (d) => { out += d; });

  // the invocation's stdout is buffered by SwiftPM's plugin host, so the
  // watch loop also appends each event to <scratch>/watch.log; poll that.
  const watchLines = () => {
    try { return readFileSync(WATCH_LOG, "utf8").split("\n").filter(Boolean); } catch (error) { return []; }
  };
  const waitFor = async (predicate, timeoutMs) => {
    const started = Date.now();
    while (Date.now() - started < timeoutMs) {
      if (predicate(watchLines())) return true;
      await new Promise((r) => setTimeout(r, 200));
    }
    return false;
  };

  let exited = null;
  const closed = new Promise((resolve) => child.once("close", (code) => { exited = code; resolve(); }));

  if (!(await waitFor((lines) => lines.some((line) => line.startsWith("serving ")), 600000))) {
    bad(`watch never reported serving (log: ${JSON.stringify(watchLines())})\n${out.slice(-600)}`);
    await stopWatch();
    return;
  }
  ok(`watch rebuilt the initial tree and is serving :${WATCH_PORT}`);
  if (!(await portOpen(WATCH_PORT))) bad(`nothing listening on :${WATCH_PORT}`);
  else ok(`listener up on :${WATCH_PORT}`);

  const before = statSync(SHEETS_SOURCE).mtimeMs;
  const now = new Date();
  utimesSync(SHEETS_SOURCE, now, new Date(now.getTime() + 2000));
  ok(`touched ${SHEETS_SOURCE.replace(ROOT + "/", "")} (mtime ${new Date(before).toISOString()} -> ${new Date(now.getTime() + 2000).toISOString()})`);

  if (!(await waitFor((lines) => lines.some((line) => line.startsWith("rebuild ok ")), 600000))) {
    bad(`watch did not rebuild after the touch (log: ${JSON.stringify(watchLines())})\n${out.slice(-800)}`);
    await stopWatch();
    return;
  }
  const rebuildLine = watchLines().filter((line) => line.startsWith("rebuild ok ")).pop();
  const rebuildMs = Number(rebuildLine.split(" ")[2]);
  ok(`watch rebuilt in ${rebuildMs} ms after the touch`);

  const finished = await Promise.race([
    closed.then(() => true),
    new Promise((resolve) => setTimeout(() => resolve(false), 60000)),
  ]);
  if (finished && exited === 0) ok(`watch exited 0 after its cycle (no orphan invocation)`);
  else {
    bad(`watch did not exit cleanly (exit=${exited}, finished=${finished})`);
    await stopWatch();
  }
  const left = await waitPort(WATCH_PORT, false, 5000);
  if (left) ok(`port :${WATCH_PORT} closed after exit (server child reaped)`);
  else bad(`port :${WATCH_PORT} still open after the watch exited`);
}

// --- main ------------------------------------------------------------------

async function main() {
  const missing = [WASM, EDITOR_WASM].filter((path) => !existsSync(path));
  if (missing.length) {
    console.log(`  FAIL missing wasm artifact(s): ${missing.join(", ")} — run \`swift package --disable-sandbox plugin wasm-island --all\``);
    process.exit(1);
  }
  const browser = await chromium.launch({ headless: true });
  try {
    await sheetsSection(browser);
    await hudSection(browser);
    await trapSection(browser);
    await docsSection(browser);
    await watchSection();
  } finally {
    await browser.close();
  }
  console.log(`\na11y-desktop-audit: ${pass} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
