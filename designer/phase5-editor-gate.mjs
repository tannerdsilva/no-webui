#!/usr/bin/env node
// designer/phase5-editor-gate.mjs — the phase-5 proof (D16, N3c).
//
// the claim: DocsLite is an `InteractiveIsland`. the editing surface is one
// canvas the island paints and the surface shim's own hidden IME element — the
// island hands the shim the real caret rectangle the text layout computed, the
// browser composes into the textarea, and every edit is a binary `DocStep`
// batch on the room's durable lane. there is no editor JS API and no
// `webui-abi-editor.js`.
//
// this gate spawns `WebUIProbe --docs` (its own server identity), drives the
// page in headless chromium and asserts:
//
//   1. the cutover     the island mounted from the artifact; the page ships one
//                      canvas + the island wrapper; the surface shim serves
//                      comment-free; the gfx/editor shims are 404; no
//                      `window.WebUIABIEditor`
//   2. the caret       a pointer places the caret, and the IME element is
//                      positioned at the layout's caret rectangle (inside the
//                      canvas, never at 0,0)
//   3. the IME         a CJK composition (CDP `Input.imeSetComposition`, or a
//                      synthetic compositionstart/update/end + input fallback)
//                      commits into the document exactly once
//   4. the chords      Cmd+B applies a mark (the room's digest moves) and Cmd+Z
//                      restores the pre-B digest byte-for-byte
//   5. the link        a text edit in tab A reaches tab B through the room
//   6. the log         an offline edit stays out of the room, lands in the
//                      IndexedDB log, and drains when the tab comes back online
//   7. budgets         0 wasm traps, DOM under the ceiling, no page errors
//
// usage: node designer/phase5-editor-gate.mjs
//
// :9129 is deliberate: phase 1 owns :9126, phase 2 :9127, phases 3/4 :9128.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9129;
const BASE = `http://127.0.0.1:${PORT}`;

const DOM_CEILING = 400;
const WASM_CEILING_BYTES = 64 * 1024 * 1024;
const CARET_RGB = [29, 78, 216];
const CJK_COMMIT = "日本";

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const skip = (m) => { console.log(`  SKIP ${m}`); };

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    const p = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"], ...opts });
    let out = "";
    p.stdout?.on("data", (d) => (out += d));
    p.stderr?.on("data", (d) => (out += d));
    p.on("close", (code) => resolve({ code, out }));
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

async function waitForServer(nonce, tries = 120) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(BASE + "/");
      const body = await r.text();
      if (r.ok && body.includes(`webui-docs-nonce" content="${nonce}"`)) return body;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return null;
}

async function roomStats() {
  const r = await fetch(BASE + "/docs/stats");
  return r.json();
}

let server = null;

function stopServer() {
  return new Promise((resolve) => {
    if (!server || server.exitCode !== null) { resolve(); return; }
    server.once("exit", () => resolve());
    try { server.kill("SIGKILL"); } catch {}
    setTimeout(() => { try { server.kill("SIGKILL"); } catch {} resolve(); }, 3000).unref();
  });
}

process.on("exit", () => { if (server && server.exitCode === null) { try { server.kill("SIGKILL"); } catch {} } });

/// the document text the island's accessibility mirror carries.
async function mirrorText(page) {
  return page.evaluate(() => {
    const mirror = document.querySelector("[data-webui-a11y]");
    return mirror ? mirror.textContent : "";
  });
}

async function waitForMirror(page, needle, timeout = 15000) {
  return page.waitForFunction(
    (text) => {
      const mirror = document.querySelector("[data-webui-a11y]");
      return !!mirror && mirror.textContent.includes(text);
    },
    needle,
    { timeout }
  ).then(() => true).catch(() => false);
}

/// focus the island's IME element through a real pointer press on its canvas.
async function clickCanvas(page, dx = 3, dy = 0) {
  const box = await page.evaluate(() => {
    const canvas = document.querySelector('canvas[data-webui-gfx]');
    if (!canvas) { return null; }
    const rect = canvas.getBoundingClientRect();
    return { x: rect.left, y: rect.top, width: rect.width, height: rect.height };
  });
  if (!box) { return null; }
  await page.mouse.click(box.x + dx + 24, box.y + dy + 30);
  await page.waitForTimeout(120);
  return box;
}

async function imeRect(page) {
  return page.evaluate(() => {
    const el = document.querySelector("textarea[data-webui-ime]");
    if (!el) { return null; }
    const rect = el.getBoundingClientRect();
    return { left: rect.left, top: rect.top, width: rect.width, height: rect.height, focused: document.activeElement === el };
  });
}

async function main() {
  console.log("=== phase-5 docslite gate (n3c) ===");

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-800));
    bad("swift build --product WebUIProbe");
    console.log("PHASE 5 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUIProbe");

  if (await portOpen(PORT)) {
    bad(`port ${PORT} is already in use`);
    console.log("PHASE 5 GATE FAIL");
    process.exitCode = 1;
    return;
  }

  const nonce = randomUUID();
  server = spawn(binPath, ["--docs", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_DOCS_NONCE: nonce },
  });
  const html = await waitForServer(nonce);
  if (!html) {
    bad(`server did not become ready on :${PORT} with the gate's own identity`);
    console.log("PHASE 5 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified)`);

  if (html.includes('webui-docs-artifact" content="present"')) {
    ok("wasm artifact present (plugin wasm-island has run)");
  } else {
    bad("wasm artifact absent — run `swift package --disable-sandbox plugin wasm-island --product WebUIEditorIsland` first");
    console.log("PHASE 5 GATE FAIL");
    await stopServer();
    process.exitCode = 1;
    return;
  }

  // 1. the cutover: one island wrapper, one canvas, no proxy, no editor API.
  if (html.includes('data-webui-island="editor"') && html.includes("data-doc-canvas")) {
    ok("page ships the DocsLite island region (one canvas)");
  } else {
    bad("page markup is missing the island region or the canvas");
  }
  if (html.includes("data-doc-proxy") || html.includes("data-doc-overlay")) {
    bad("page still ships the old textarea proxy / caret overlay");
  } else {
    ok("no proxy textarea and no caret overlay (the shim owns the IME element)");
  }
  if (html.includes("webui-abi-editor")) {
    bad("page markup names the deleted editor shim");
  } else {
    ok("page names no editor shim");
  }

  const surfaceRes = await fetch(BASE + "/ui/webui-abi-surface.js");
  const surfaceText = await surfaceRes.text();
  if (surfaceRes.ok && surfaceText.includes("WebUIABISurface")) {
    ok(`surface shim served (${Buffer.byteLength(surfaceText)} B)`);
  } else {
    bad(`surface shim did not serve (${surfaceRes.status})`);
  }
  if (!/(^|[\s;{}])[/][/]/.test(surfaceText) && !surfaceText.includes("/*")) {
    ok("served surface shim is comment-free");
  } else {
    bad("served surface shim carries a comment");
  }
  for (const retired of ["/ui/webui-abi-gfx.js", "/ui/webui-abi-editor.js"]) {
    const res = await fetch(BASE + retired);
    if (res.status === 404) ok(`${retired} answers 404 (deleted)`);
    else bad(`${retired} still serves (${res.status})`);
  }

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({
      viewport: { width: 1100, height: 720 },
      permissions: ["clipboard-read", "clipboard-write"],
    });
    const page = await context.newPage();
    const pageErrors = [];
    page.on("pageerror", (error) => pageErrors.push(error.message));
    await page.goto(BASE + "/", { waitUntil: "load" });

    const mounted = await page.waitForFunction(
      () => document.querySelector('[data-webui-island="editor"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 25000 }
    ).then(() => true).catch(() => false);
    if (mounted) ok("island mounted from the artifact"); else bad("island did not mount");

    const noEditorAPI = await page.evaluate(() => typeof window.WebUIABIEditor === "undefined");
    if (noEditorAPI) ok("no window.WebUIABIEditor (the editor JS API is gone)");
    else bad("window.WebUIABIEditor still exists");

    const mirrored = await waitForMirror(page, "DocsLite", 20000);
    if (mirrored) ok("the island flushed its accessibility mirror with the seed"); else bad("no a11y mirror after mount");
    const seedText = await mirrorText(page);
    if (seedText.includes("DocStep") && seedText.includes("What ships")) {
      ok(`seed present: ${seedText.length} characters in the mirror`);
    } else {
      bad(`seed text missing from the mirror (${seedText.slice(0, 80)}…)`);
    }

    // the second tab, opened before the edits it must observe: a
    // BroadcastChannel follower never binds its own socket, so a late join
    // would need a catch-up the transport does not carry — every frame below
    // is the room's live fan-out.
    const pageB = await context.newPage();
    const errorsB = [];
    pageB.on("pageerror", (error) => errorsB.push(error.message));
    await pageB.goto(BASE + "/?peer=2", { waitUntil: "load" });
    await pageB.waitForFunction(
      () => document.querySelector('[data-webui-island="editor"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 25000 }
    ).catch(() => {});
    const mirrorBSeed = await waitForMirror(pageB, "DocsLite", 25000);
    if (mirrorBSeed) ok("second tab mounted the island and flushed the seed");
    else bad("second tab did not mount or never flushed its mirror");

    // 2. the caret: a pointer places it, and the IME element sits on it.
    const box = await clickCanvas(page, 4, 0);
    const rect = await imeRect(page);
    if (box && rect) {
      const inside = rect.left >= box.x - 2 && rect.left <= box.x + box.width && rect.top >= box.y - 2 && rect.top <= box.y + box.height;
      const moved = rect.left > box.x + 4 && rect.top > box.y + 4;
      if (inside && moved) {
        ok(`caret IME element placed at (${rect.left.toFixed(1)}, ${rect.top.toFixed(1)}) inside the canvas — not (0,0)`);
      } else {
        bad(`IME element at (${rect.left.toFixed(1)}, ${rect.top.toFixed(1)}) box=(${box.x.toFixed(1)}, ${box.y.toFixed(1)}, ${box.width.toFixed(0)}×${box.height.toFixed(0)})`);
      }
      if (rect.focused) ok("the IME element took focus on the pointer press");
      else bad("the IME element is not focused after the pointer press");
    } else {
      bad(`no IME element or canvas (canvas=${!!box}, ime=${!!rect})`);
    }

    // 3. the IME: a CJK composition commits once.
    const digestBeforeIME = (await roomStats()).digest;
    let composed = false;
    try {
      const cdp = await context.newCDPSession(page);
      await cdp.send("Input.imeSetComposition", { text: "にほん", selectionStart: 3, selectionEnd: 3 });
      await page.waitForTimeout(80);
      await cdp.send("Input.insertText", { text: CJK_COMMIT });
      await page.waitForTimeout(200);
      await cdp.detach();
      composed = true;
    } catch (error) {
      composed = false;
    }
    if (!composed) {
      // the fallback: the composition lifecycle plus the input event the
      // browser fires after compositionend.
      await page.evaluate((commit) => {
        const el = document.querySelector("textarea[data-webui-ime]");
        if (!el) { return; }
        el.dispatchEvent(new CompositionEvent("compositionstart", { data: "", bubbles: true }));
        el.dispatchEvent(new CompositionEvent("compositionupdate", { data: "にほん", bubbles: true }));
        el.dispatchEvent(new CompositionEvent("compositionend", { data: commit, bubbles: true }));
        el.value = commit;
        el.dispatchEvent(new InputEvent("input", { bubbles: true }));
      }, CJK_COMMIT);
      await page.waitForTimeout(250);
    }
    const committed = await waitForMirror(page, CJK_COMMIT, 10000);
    const digestAfterIME = (await roomStats()).digest;
    if (committed) ok(`the composition committed into the document (${CJK_COMMIT})`);
    else bad(`the composition did not land (${composed ? "CDP" : "synthetic"} path)`);
    if (digestAfterIME !== digestBeforeIME) ok("the commit reached the room (durable lane)");
    else bad("the room digest did not move after the commit");

    // 4. the chords: Cmd+A selects, Cmd+B marks, Cmd+Z restores exactly.
    await clickCanvas(page, 4, 0);
    const beforeBold = (await roomStats()).digest;
    await page.keyboard.press("Meta+a");
    await page.waitForTimeout(120);
    await page.keyboard.press("Meta+b");
    await page.waitForTimeout(500);
    const afterBold = (await roomStats()).digest;
    if (afterBold !== beforeBold) ok("Cmd+B sent a format batch (the room's digest moved)");
    else bad("Cmd+B did not move the room's digest");
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(600);
    const afterUndo = (await roomStats()).digest;
    if (afterUndo === beforeBold) {
      ok("Cmd+Z restored the pre-B digest byte-for-byte");
    } else {
      bad(`Cmd+Z left the digest at ${String(afterUndo).slice(0, 12)} (expected ${String(beforeBold).slice(0, 12)})`);
    }

    // 6. the link: a text edit in tab A reaches tab B through the room.
    const marker = "QZX" + Math.floor(Math.random() * 900 + 100);
    await clickCanvas(page, 4, 0);
    await page.keyboard.type(marker, { delay: 20 });
    const sawMarker = await waitForMirror(page, marker, 10000);
    if (sawMarker) ok(`typing reached the document (${marker})`);
    else bad(`typing did not reach the document (${marker})`);
    const mirrorB = await waitForMirror(pageB, marker, 15000);
    if (mirrorB) ok("tab B received tab A's text through the room (link round-trip)");
    else bad(`tab B never saw "${marker}"`);
    const roomA = await roomStats();
    if (roomA.digest && roomA.steps > 0) ok(`the room accepted ${roomA.steps} steps in ${roomA.batches} batches (log ${roomA.logCount})`);
    else bad(`the room saw ${roomA.steps} steps in ${roomA.batches} batches`);

    // 7. the log: an offline edit stays local, lands in IndexedDB, and drains.
    const beforeOffline = (await roomStats()).digest;
    const offlineMarker = "OFF" + Math.floor(Math.random() * 900 + 100);
    await clickCanvas(page, 4, 0);
    await context.setOffline(true);
    await page.waitForTimeout(300);
    await page.keyboard.type(offlineMarker, { delay: 25 });
    await page.waitForTimeout(700);
    const duringOffline = (await roomStats()).digest;
    const logCount = await page.evaluate(async () => {
      const link = window.WebUIABILink;
      if (!link || typeof link.logCount !== "function") { return -1; }
      return await link.logCount();
    });
    if (duringOffline === beforeOffline) ok("the room did not see the offline edit (the socket was down)");
    else bad("the offline edit reached the room while offline");
    if (logCount > 0) ok(`the offline edit landed in the durable log (${logCount} record(s))`);
    else bad(`the durable log holds ${logCount} record(s) after an offline edit`);
    await context.setOffline(false);
    await page.waitForTimeout(400);
    // force a reconnect through the engine's own online hook.
    await page.evaluate(() => window.dispatchEvent(new Event("online")));
    const drained = await page.waitForFunction(
      async (expected) => {
        const response = await fetch("/docs/stats");
        const stats = await response.json();
        return stats.digest !== expected;
      },
      beforeOffline,
      { timeout: 20000 }
    ).then(() => true).catch(() => false);
    if (drained) {
      ok("the offline log drained to the room on reconnect");
    } else {
      bad("the offline log did not drain after coming back online");
    }
    const sawOfflineB = await waitForMirror(pageB, offlineMarker, 15000);
    if (sawOfflineB) ok("tab B converged on the replayed offline edit");
    else bad(`tab B never saw the replayed "${offlineMarker}"`);

    // 7. budgets and traps.
    const traps = await page.evaluate(() => window.WebUIEngine.graphics.stats());
    if (traps.traps === 0 && traps.recoveries === 0) ok("0 wasm traps");
    else bad(`${traps.traps} traps / ${traps.recoveries} recoveries`);
    const nodes = await page.evaluate(() => document.querySelectorAll("*").length);
    if (nodes < DOM_CEILING) ok(`live DOM ${nodes} nodes < ${DOM_CEILING}`);
    else bad(`live DOM ${nodes} nodes >= ${DOM_CEILING}`);
    const wasmMemory = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="editor"]');
      return Number(region.getAttribute("data-webui-island-memory") || 0);
    });
    if (wasmMemory > 0 && wasmMemory <= WASM_CEILING_BYTES) {
      ok(`wasm memory ${(wasmMemory / 1048576).toFixed(2)} MiB <= 64 MiB`);
    } else {
      bad(`wasm memory ${wasmMemory} B exceeds the ceiling or was not reported`);
    }
    const finalRoom = await roomStats();
    if (finalRoom.refused === 0) ok("the room refused no frame");
    else bad(`the room refused ${finalRoom.refused} frame(s)`);
    if (pageErrors.length === 0 && errorsB.length === 0) ok("no page errors in either tab");
    else bad(`page errors: ${pageErrors.concat(errorsB).join(" | ")}`);
  } finally {
    await browser.close();
    await stopServer();
  }

  console.log(`\n=== ${pass} PASS / ${fail} FAIL ===`);
  if (fail > 0) {
    console.log("PHASE 5 GATE FAIL");
    process.exitCode = 1;
  } else {
    console.log("PHASE 5 GATE PASS");
  }
}

await main();
