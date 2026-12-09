#!/usr/bin/env node
// designer/phase2-canva-gate.mjs — the phase-2 proof (D8).
//
// the claim: a real canvas 2d pipeline and a ten-thousand-shape editing
// workspace. this gate spawns `WebUIProbe --canva` (its own server identity),
// drives CanvaLite in headless chromium under a 4x cpu throttle, and asserts:
//
//   1. the document   the mounted region reports 10,000 shapes, and the first
//                     full-document frame carried ≥ 200 kb of WDL1 (10k prims)
//   2. frame times    p95 ≤ 10 ms and p99 ≤ 16.6 ms, measured by the shim's
//                     own interpreter ring under Emulation.setCPUThrottlingRate 4
//   3. idle rAF       0 callbacks in a 600 ms window once the scene is clean
//   4. tab heap       ≤ 128 MiB (CDP JSHeapUsedSize after a forced GC)
//   5. wasm memory    ≤ 48 MiB (the canva module's linear memory)
//   6. exports        a valid PNG (signature + IHDR) and a valid SVG from the
//                     full-scene export path — through the unified door: the
//                     island action arms `host.exportSurface`, the host answers
//                     on `.fileReply`, and the region carries the bytes as
//                     base64 in the DOM. the signature pad's PNG too.
//   7. trap recovery  a real wasm trap, then the engine re-instantiates and the
//                     next pointer frame paints again
//   8. the surface    served bytes carry no JSON parse on the display path
//
// usage: node designer/phase2-canva-gate.mjs
//
// :9127 is deliberate: browser-smoke owns :9123, perf-gate :9124, fullstack
// its own port, phase1-desktop :9126. a gate never collides with another
// gate's server.

import { spawn } from "node:child_process";
import { connect } from "node:net";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 9127;
const BASE = `http://127.0.0.1:${PORT}`;

const P95_CEILING_MS = 10;
const P99_CEILING_MS = 16.6;
const HEAP_CEILING_BYTES = 128 * 1024 * 1024;
const WASM_CEILING_BYTES = 48 * 1024 * 1024;
const SETTLE_MS = 1500;
const THROTTLE = 4;

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };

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

async function waitForServer(nonce, tries = 80) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(BASE + "/");
      const body = await r.text();
      if (r.ok && body.includes(`webui-canva-nonce" content="${nonce}"`)) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

async function measureHeap(page) {
  const cdp = await page.context().newCDPSession(page);
  let gcForced = false;
  let heapBytes = NaN;
  try {
    await cdp.send("Performance.enable");
    try {
      await cdp.send("HeapProfiler.enable");
      await cdp.send("HeapProfiler.collectGarbage");
      gcForced = true;
    } catch {}
    const { metrics } = await cdp.send("Performance.getMetrics");
    const metric = metrics.find((m) => m.name === "JSHeapUsedSize");
    if (metric) heapBytes = metric.value;
  } finally {
    await cdp.detach();
  }
  return { heapBytes, gcForced };
}

function mib(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
}

function pngInfo(bytes) {
  if (!bytes || bytes.length < 33) return null;
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (let i = 0; i < 8; i++) if (bytes[i] !== signature[i]) return null;
  const chunk = String.fromCharCode(bytes[12], bytes[13], bytes[14], bytes[15]);
  if (chunk !== "IHDR") return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  return { width: view.getUint32(16), height: view.getUint32(20), bytes: bytes.length };
}

// a synthetic stylus move with pressure and tilt, coalesced into one frame.
async function penStroke(page, selector, points) {
  await page.evaluate(({ sel, pts }) => {
    const canvas = document.querySelector(sel);
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const fire = (type, point, pressure) => {
      canvas.dispatchEvent(new PointerEvent(type, {
        bubbles: true, cancelable: true, composed: true,
        pointerId: 41, pointerType: "pen", isPrimary: true,
        clientX: rect.left + point.x, clientY: rect.top + point.y,
        pressure, tiltX: 12, tiltY: -6, buttons: type === "pointerup" ? 0 : 1,
      }));
    };
    fire("pointerdown", pts[0], pts[0].pressure);
    for (let i = 1; i < pts.length; i++) fire("pointermove", pts[i], pts[i].pressure);
    fire("pointerup", pts[pts.length - 1], pts[pts.length - 1].pressure);
  }, { sel: selector, pts: points });
}

// the island stores an export's bytes when the host answers on `.fileReply`, and
// the region carries them on its next dispatch — the island's body is the patch
// payload, and a host event's render writes no frame. the probe therefore nudges
// the region with one of its own controls until the attribute appears, which is
// the same click a person would make; nothing here reads a javascript global.
async function waitForRegionBytes(page, selector, nudge, timeoutMs = 30000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const value = await page.evaluate((sel) => {
      const el = document.querySelector(sel);
      if (!el) return null;
      return {
        b64: el.getAttribute("data-bytes"),
        total: Number(el.getAttribute("data-bytes-total") || 0),
        truncated: el.getAttribute("data-truncated") === "true",
      };
    }, selector).catch(() => null);
    if (value && value.b64) return value;
    if (nudge) await page.click(nudge).catch(() => {});
    await page.waitForTimeout(400);
  }
  return null;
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

async function main() {
  console.log("=== phase-2 canvalite gate ===");
  console.log("host: arm64 macOS workstation under Emulation.setCPUThrottlingRate 4");

  const built = await run("swift", ["build", "--product", "WebUIProbe"]);
  if (built.code !== 0) {
    console.log(built.out.slice(-600));
    bad("swift build --product WebUIProbe");
    console.log("PHASE 2 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  const shown = await run("swift", ["build", "--show-bin-path"]);
  const binPath = join(shown.out.trim(), "WebUIProbe");

  const nonce = randomUUID();
  server = spawn(binPath, ["--canva", String(PORT)], {
    cwd: ROOT,
    stdio: ["ignore", "ignore", "ignore"],
    env: { ...process.env, WEBUI_CANVA_NONCE: nonce },
  });
  if (!(await waitForServer(nonce))) {
    bad(`server did not become ready on :${PORT} with the gate's own identity`);
    console.log("PHASE 2 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  ok(`server ready on :${PORT} (nonce-identified)`);

  const artifacts = await (async () => {
    const r = await fetch(BASE + "/");
    const body = await r.text();
    return {
      canva: body.includes('webui-canva-artifact" content="present"'),
      signature: body.includes('webui-signature-artifact" content="present"'),
    };
  })();
  if (artifacts.canva) ok("canva wasm artifact present (plugin wasm-island has run)");
  else {
    bad("canva wasm artifact absent — run `swift package --disable-sandbox plugin wasm-island --all` first");
    console.log("PHASE 2 GATE FAIL");
    process.exitCode = 1;
    return;
  }
  if (artifacts.signature) ok("signature wasm artifact present (the pad mounts as a capability island)");
  else {
    bad("signature wasm artifact absent — run `swift package --disable-sandbox plugin wasm-island --all` first");
    console.log("PHASE 2 GATE FAIL");
    process.exitCode = 1;
    return;
  }

  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await context.newPage();
    page.on("pageerror", (error) => console.log(`  (pageerror: ${error.message})`));
    await page.goto(BASE + "/", { waitUntil: "load" });

    await page.waitForFunction(() => window.WebUIEngine && window.WebUIEngineGfx, null, { timeout: 20000 })
      .catch(() => {});
    await page.waitForFunction(() => {
      const region = document.querySelector('[data-webui-island="canva-workspace"]');
      return region && region.getAttribute("data-webui-island-state") === "mounted";
    }, null, { timeout: 20000 }).catch(() => {});
    await page.waitForTimeout(SETTLE_MS);

    // the surface shim is the one graphics/input asset the engine loads (N3c
    // deleted `webui-abi-gfx.js`, so the claim follows the file that replaced
    // it: the served bytes, and no json parse on the display path).
    const shimBytes = await page.evaluate(async () => {
      const response = await fetch("/ui/webui-abi-surface.js");
      return (await response.text()).length;
    });
    ok(`surface shim served: ${shimBytes} bytes`);
    const noJSON = await page.evaluate(async () => {
      const text = await (await fetch("/ui/webui-abi-surface.js")).text();
      // the claim is about the display path (the WDL1 walk), not the whole shim:
      // D21's a11y mirror parses its own JSON payload on a separate door.
      const start = text.indexOf("function replay");
      const end = text.indexOf("function retain");
      const display = start >= 0 && end > start ? text.slice(start, end) : text;
      return !display.includes("JSON.parse") && !display.includes("JSON.stringify");
    });
    if (noJSON) ok("surface shim has no JSON parse on the display path");
    else bad("surface shim decodes JSON on the display path");

    const mounted = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="canva-workspace"]');
      const canvas = document.querySelector('[data-webui-island="canva-workspace"] canvas[data-webui-gfx]');
      return {
        state: region ? region.getAttribute("data-webui-island-state") : null,
        shapes: region ? region.querySelector("[data-canva-shapes]")?.getAttribute("data-canva-shapes") : null,
        canvas: canvas ? { width: canvas.width, height: canvas.height } : null,
        gfx: !!window.WebUIEngineGfx,
        engine: !!window.WebUIEngine,
      };
    });
    if (mounted.state === "mounted") ok(`island mounted (${mounted.canvas?.width}×${mounted.canvas?.height} canvas)`);
    else bad(`island state: ${mounted.state} (expected mounted)`);
    if (mounted.shapes === "10000") ok("document reports 10,000 shapes");
    else bad(`document reports ${mounted.shapes} shapes (expected 10000)`);

    const initial = await page.evaluate(() => window.WebUIEngineGfx.stats("canva-workspace"));
    console.log(`  initial full-document frame: ${initial.max.toFixed(2)} ms (unthrottled, ${initial.maxPrimitives} prims)`);
    if (initial.frames > 0) ok(`first frame painted (${initial.frames} frame(s), ${initial.primitives} prims)`);
    else bad("no frame painted");
    if (initial.maxBytes >= 200000) ok(`full-document frame: ${initial.maxBytes} WDL1 bytes (10k primitives)`);
    else bad(`full-document frame only ${initial.maxBytes} bytes`);
    if (initial.maxPrimitives >= 10000) ok(`interpreter drew ${initial.maxPrimitives} primitives in one frame`);
    else bad(`interpreter drew only ${initial.maxPrimitives} primitives in its largest frame`);
    if (initial.memoryBytes > 0 && initial.memoryBytes <= WASM_CEILING_BYTES) {
      ok(`wasm memory: ${mib(initial.memoryBytes)} MiB ≤ ${mib(WASM_CEILING_BYTES)} MiB`);
    } else bad(`wasm memory: ${mib(initial.memoryBytes)} MiB`);

    // ── the image door, at the page level ───────────────────────────────
    // the canva scene decodes no images, so the handle table is exercised the
    // way the surface probe exercises it — a 2×2 png through
    // `WebUIABISurface.imageDecode` — but against the page's own mounted module
    // rather than a probe harness, and its answer is read off the module's own
    // event channel (15) instead of a capture global.
    //
    // the shim's image door reads the *active* module's memory, and a flush is
    // what names it: one canva action re-renders the workspace, so the pointer
    // the probe allocates in the canva module is the pointer the door reads.
    await page.click('[data-gfx-action="tool-select"]').catch(() => {});
    await page.waitForTimeout(200);
    const images = await page.evaluate(async () => {
      const mod = window.WebUIEngine && window.WebUIEngine.graphics
        ? window.WebUIEngine.graphics.module("canva-workspace")
        : null;
      if (!mod || !mod.exports || typeof mod.exports.webui_alloc !== "function") {
        return { error: "no mounted module" };
      }
      if (typeof createImageBitmap !== "function") { return { error: "no createImageBitmap" }; }
      const canvas = new OffscreenCanvas(2, 2);
      const context = canvas.getContext("2d");
      context.fillStyle = "#ff00ff";
      context.fillRect(0, 0, 2, 2);
      const png = new Uint8Array(await (await canvas.convertToBlob({ type: "image/png" })).arrayBuffer());
      const pointer = mod.exports.webui_alloc(png.length);
      if (!pointer) { return { error: "no allocation" }; }
      new Uint8Array(mod.exports.memory.buffer, pointer, png.length).set(png);
      const before = window.WebUIABISurface.bitmapStats();
      const accepted = window.WebUIABISurface.imageDecode(41, pointer, png.length);
      let after = before;
      for (let i = 0; i < 40; i++) {
        await new Promise((resolve) => setTimeout(resolve, 50));
        after = window.WebUIABISurface.bitmapStats();
        if (after.created > before.created) break;
      }
      mod.exports.webui_free(pointer);
      return { accepted, before, after, bytes: png.length };
    });
    if (images.error) bad(`image door unavailable: ${images.error}`);
    else {
      if (images.accepted === 1) ok(`imageDecode accepted a ${images.bytes} B png at the page level`);
      else bad(`imageDecode answered ${JSON.stringify(images.accepted)}`);
      // a 2×2 RGBA bitmap is exactly 16 B, so the table's byte count is the
      // decoded image's own size — the handle-reply evidence, at the page level.
      if (images.after.created > images.before.created && images.after.count === 1 && images.after.bytes === 16) {
        ok(`ImageBitmap handles created: ${images.after.created} (${images.after.bytes} B held, 2×2)`);
      } else bad(`bitmap table after decode: ${JSON.stringify(images.after)}`);
      // the release door closes the handle. the id is the shim's own counter, so
      // the probe walks it rather than reconstructing it from a reply frame (a
      // wasm module's exports object is not writable, so the channel cannot be
      // hooked from the page).
      const released = await page.evaluate(() => {
        for (let id = 1; id <= 16; id++) {
          const verdict = window.WebUIABISurface.releaseHandle(2, id);
          if (verdict === 1) return { id, verdict, stats: window.WebUIABISurface.bitmapStats() };
        }
        return { id: 0, verdict: 0, stats: window.WebUIABISurface.bitmapStats() };
      });
      if (released.verdict === 1 && released.stats.count === 0 && released.stats.closed > images.before.closed) {
        ok(`ImageBitmap close() on release: handle ${released.id}, ${released.stats.closed} closed, table empty`);
      } else bad(`releaseHandle answered ${JSON.stringify(released)}`);
    }

    // the interpreter's bytes must land as pixels, not just as a byte count.
    const paintedPixels = await page.evaluate(() => {
      const canvas = document.querySelector('[data-webui-island="canva-workspace"] canvas');
      const context = canvas.getContext("2d");
      const data = context.getImageData(0, 0, Math.min(canvas.width, 480), Math.min(canvas.height, 320)).data;
      let ink = 0;
      for (let i = 0; i < data.length; i += 4) {
        if (data[i] < 240 || data[i + 1] < 238 || data[i + 2] < 232) ink++;
      }
      return ink;
    });
    if (paintedPixels > 1000) ok(`canvas pixels painted: ${paintedPixels} non-background samples`);
    else bad(`canvas looks blank (${paintedPixels} non-background samples)`);

    // ── the cpu throttle ────────────────────────────────────────────────
    const cdp = await context.newCDPSession(page);
    await cdp.send("Emulation.setCPUThrottlingRate", { rate: THROTTLE });
    ok(`cpu throttled ${THROTTLE}×`);

    await page.evaluate(() => window.WebUIEngineGfx.resetStats());

    // pan: press on the canvas and drag a long way.
    const box = await page.locator('[data-webui-island="canva-workspace"] canvas').boundingBox();
    const cx = box.x + box.width / 2;
    const cy = box.y + box.height / 2;
    await page.mouse.move(cx, cy);
    await page.mouse.down();
    for (let i = 1; i <= 40; i++) {
      await page.mouse.move(cx + i * 9, cy + i * 4, { steps: 1 });
      await page.waitForTimeout(12);
    }
    await page.mouse.up();

    // pinch: ctrl+wheel is the trackpad gesture the shim reads.
    for (let i = 0; i < 8; i++) {
      await page.evaluate(() => {
        const canvas = document.querySelector('[data-webui-island="canva-workspace"] canvas');
        const rect = canvas.getBoundingClientRect();
        canvas.dispatchEvent(new WheelEvent("wheel", {
          bubbles: true, cancelable: true, ctrlKey: true, deltaY: -18,
          clientX: rect.left + rect.width * 0.6, clientY: rect.top + rect.height * 0.4,
        }));
      });
      await page.waitForTimeout(20);
    }

    // zoom out: positive deltaY is the trackpad pinch-out direction, so the
    // measured window includes a frame with ~1,000 visible shapes, not just the
    // handful a 1:1 viewport shows.
    for (let i = 0; i < 9; i++) {
      await page.evaluate(() => {
        const canvas = document.querySelector('[data-webui-island="canva-workspace"] canvas');
        const rect = canvas.getBoundingClientRect();
        canvas.dispatchEvent(new WheelEvent("wheel", {
          bubbles: true, cancelable: true, ctrlKey: true, deltaY: 30,
          clientX: rect.left + rect.width * 0.5, clientY: rect.top + rect.height * 0.5,
        }));
      });
      await page.waitForTimeout(20);
    }

    // marquee: a drag that starts on empty canvas (top-left corner).
    await page.mouse.move(box.x + 30, box.y + 30);
    await page.mouse.down();
    for (let i = 1; i <= 12; i++) {
      await page.mouse.move(box.x + 30 + i * 18, box.y + 30 + i * 12, { steps: 1 });
      await page.waitForTimeout(14);
    }
    await page.mouse.up();

    // drag a shape: press near the canvas center after the pan.
    await page.mouse.move(cx, cy);
    await page.mouse.down();
    for (let i = 1; i <= 14; i++) {
      await page.mouse.move(cx + i * 7, cy - i * 5, { steps: 1 });
      await page.waitForTimeout(12);
    }
    await page.mouse.up();

    // freehand with a stylus: coalesced, pressure-bearing samples.
    await page.evaluate(() => {
      const button = document.querySelector('[data-gfx-action="tool-pen"]');
      if (button) button.click();
    });
    await penStroke(page, '[data-webui-island="canva-workspace"] canvas', [
      { x: 120, y: 160, pressure: 0.25 },
      { x: 150, y: 170, pressure: 0.45 },
      { x: 180, y: 150, pressure: 0.7 },
      { x: 210, y: 185, pressure: 0.95 },
      { x: 240, y: 160, pressure: 0.6 },
    ]);
    await page.waitForTimeout(120);

    const stats = await page.evaluate(() => window.WebUIEngineGfx.stats("canva-workspace"));
    console.log(`  frame ms: p50 ${stats.p50.toFixed(2)} · p95 ${stats.p95.toFixed(2)} · p99 ${stats.p99.toFixed(2)} · max ${stats.max.toFixed(2)} (${stats.frames} frames, ${stats.primitives} prims, ${stats.bytes} bytes)`);
    if (stats.p95 <= P95_CEILING_MS) ok(`p95 ${stats.p95.toFixed(2)} ms ≤ ${P95_CEILING_MS} ms`);
    else bad(`p95 ${stats.p95.toFixed(2)} ms > ${P95_CEILING_MS} ms`);
    if (stats.p99 <= P99_CEILING_MS) ok(`p99 ${stats.p99.toFixed(2)} ms ≤ ${P99_CEILING_MS} ms`);
    else bad(`p99 ${stats.p99.toFixed(2)} ms > ${P99_CEILING_MS} ms`);

    // ── idle: no rAF once the scene is clean ────────────────────────────
    await page.waitForTimeout(700);
    const idle = await page.evaluate(async () => {
      let count = 0;
      const stacks = [];
      const original = window.requestAnimationFrame;
      window.requestAnimationFrame = function (callback) {
        count++;
        if (stacks.length < 3) { stacks.push((new Error().stack || "").split("\n").slice(1, 4).join(" | ")); }
        return original.call(window, callback);
      };
      await new Promise((resolve) => setTimeout(resolve, 600));
      window.requestAnimationFrame = original;
      return { count, stacks };
    });
    if (idle.count === 0) ok("idle rAF: 0 callbacks in 600 ms");
    else {
      bad(`idle rAF: ${idle.count} callbacks in 600 ms`);
      console.log(`  (raf callers: ${idle.stacks.join(" // ")})`);
    }

    // ── heap ────────────────────────────────────────────────────────────
    const heap = await measureHeap(page);
    if (heap.heapBytes <= HEAP_CEILING_BYTES) {
      ok(`tab heap: ${mib(heap.heapBytes)} MiB ≤ ${mib(HEAP_CEILING_BYTES)} MiB${heap.gcForced ? "" : " (no forced GC)"}`);
    } else bad(`tab heap: ${mib(heap.heapBytes)} MiB > ${mib(HEAP_CEILING_BYTES)} MiB`);

    // ── exports (through the unified door) ──────────────────────────────
    // the click dispatches the island's own `canva~export-png` action; the
    // reducer arms the export, the render hands it to `host.exportSurface`, the
    // host answers on `.fileReply`, and the region carries the bytes as base64.
    // no javascript global is read or written.
    await page.click('[data-gfx-action="export-png"]');
    const pngExport = await waitForRegionBytes(
      page,
      '[data-webui-island="canva-workspace"] [data-canva-export="png"]',
      '[data-gfx-action="tool-select"]'
    );
    if (!pngExport) bad("png export produced nothing (no [data-canva-export=png] in the region)");
    else {
      const pngBytes = Uint8Array.from(Buffer.from(pngExport.b64, "base64"));
      const png = pngInfo(pngBytes);
      if (png) {
        ok(`png export: ${png.width}×${png.height}, ${pngExport.total} bytes total (signature + IHDR valid, ${pngBytes.length} carried${pngExport.truncated ? " as a prefix" : ""})`);
      } else bad("png export is not a valid png");
      // a blank export is a few hundred bytes; the full-document raster at
      // 1600×1000 is ~160 kb. the total is the length the host returned, so this
      // is the "it exported the document, not the viewport" assertion.
      if (pngExport.total >= 40000) ok(`png export carried the full document: ${pngExport.total} bytes ≥ 40000`);
      else bad(`png export carried only ${pngExport.total} bytes — that is not a full-document raster`);
    }

    await page.click('[data-gfx-action="export-svg"]');
    const svgExport = await waitForRegionBytes(
      page,
      '[data-webui-island="canva-workspace"] [data-canva-export="svg"]',
      '[data-gfx-action="tool-select"]'
    );
    if (!svgExport) bad("svg export produced nothing (no [data-canva-export=svg] in the region)");
    else {
      const svg = Buffer.from(svgExport.b64, "base64").toString("utf8");
      const rects = (svg.match(/<rect/g) || []).length;
      // the payload is a prefix when the whole document cannot ride one frame,
      // so the assertion is the prologue and the rects in what is carried — the
      // closing tag is past the prefix on a ten-thousand-shape document.
      if (svg.startsWith("<svg") && rects > 0) {
        ok(`svg export: ${svgExport.total} bytes total, ${rects} rects in the carried prefix${svgExport.truncated ? " (prefix)" : ""}`);
      } else bad("svg export is not valid svg");
      // one rect per shape at ~120 bytes: a full-document export is well past
      // half a megabyte, a viewport frame is not.
      if (svgExport.total >= 500000) ok(`svg export carried the full document: ${svgExport.total} bytes ≥ 500000`);
      else bad(`svg export carried only ${svgExport.total} bytes — that is not the ten-thousand-rect document`);
    }

    // ── the signature pad, mounted as its own capability island ─────────
    const signatureMounted = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="signature"]');
      const canvas = region ? region.querySelector("canvas[data-webui-gfx]") : null;
      return {
        state: region ? region.getAttribute("data-webui-island-state") : null,
        canvas: canvas ? { width: canvas.width, height: canvas.height } : null,
      };
    });
    if (signatureMounted.state === "mounted") {
      ok(`signature island mounted (${signatureMounted.canvas?.width}×${signatureMounted.canvas?.height} canvas)`);
    } else bad(`signature island state: ${signatureMounted.state} (expected mounted)`);
    await penStroke(page, '[data-webui-island="signature"] canvas[data-webui-gfx]', [
      { x: 40, y: 60, pressure: 0.2 },
      { x: 90, y: 80, pressure: 0.5 },
      { x: 140, y: 50, pressure: 0.8 },
      { x: 190, y: 90, pressure: 1.0 },
    ]);
    await page.waitForTimeout(250);
    const signatureInk = await page.evaluate(() => {
      const canvas = document.querySelector('[data-webui-island="signature"] canvas[data-webui-gfx]');
      const context = canvas.getContext("2d");
      const data = context.getImageData(0, 0, canvas.width, canvas.height).data;
      // the surface is painted opaque (alpha:false), so the blank check is the
      // ink's colour against the documented #f7f6f2 background — not the alpha.
      let ink = 0;
      for (let i = 0; i < data.length; i += 4) {
        if (data[i] < 240 || data[i + 1] < 238 || data[i + 2] < 232) ink++;
      }
      return ink;
    });
    if (signatureInk > 100) ok(`signature stroke painted: ${signatureInk} ink pixels`);
    else bad(`signature canvas is blank (${signatureInk} ink pixels)`);

    await page.click('[data-gfx-action="signature-export"]');
    const signature = await waitForRegionBytes(
      page,
      '[data-webui-island="signature"] [data-signature-export="png"]',
      '[data-island-action="signature~undo"]'
    );
    if (!signature) bad("signature export produced nothing (no [data-signature-export=png] in the region)");
    else {
      const pngBytes = Uint8Array.from(Buffer.from(signature.b64, "base64"));
      const png = pngInfo(pngBytes);
      if (png) ok(`signature png: ${png.width}×${png.height}, ${png.bytes} bytes`);
      else bad("signature export is not a valid png");
      if (png && png.width === 520 && png.height === 128) ok("signature png is the pad's own size (520×128)");
      else bad(`signature png measured ${png ? `${png.width}×${png.height}` : "nothing"} (expected 520×128)`);
    }

    // ── trap recovery ───────────────────────────────────────────────────
    const before = await page.evaluate(() => window.WebUIEngineGfx.stats("canva-workspace"));
    await page.evaluate(() => window.WebUIEngineGfx.injectTrap("canva-workspace"));
    const recovered = await page.waitForFunction(() => {
      const gfx = window.WebUIEngineGfx.stats("canva-workspace");
      const engine = window.WebUIEngine.graphics.stats();
      return gfx.recoveries >= 1 && engine.recoveries >= 1;
    }, null, { timeout: 15000 }).then(() => true).catch(() => false);
    if (recovered) ok("trap: engine re-instantiated the module");
    else bad("trap: recovery did not run");
    await page.waitForFunction(() => {
      const region = document.querySelector('[data-webui-island="canva-workspace"]');
      return region && region.getAttribute("data-webui-island-state") === "mounted";
    }, null, { timeout: 10000 }).catch(() => {});
    await page.mouse.move(cx, cy);
    await page.mouse.move(cx + 24, cy + 12, { steps: 4 });
    await page.waitForTimeout(300);
    const after = await page.evaluate(() => window.WebUIEngineGfx.stats("canva-workspace"));
    if (after.frames > 0 && after.attached) ok(`trap recovery green (${after.frames} frames after re-instantiation)`);
    else bad(`trap recovery left the canvas unpainted (frames ${after.frames}, attached ${after.attached})`);
    if (after.traps >= 1) ok(`traps counted: ${after.traps}, recoveries ${after.recoveries}`);
    else bad("trap was not counted");

    console.log(`  final: ${pass} passed, ${fail} failed`);
    console.log(fail === 0 ? "PHASE 2 GATE PASS" : "PHASE 2 GATE FAIL");
    process.exitCode = fail === 0 ? 0 : 1;
  } catch (error) {
    bad(`gate threw: ${error && error.message ? error.message : error}`);
    console.log("PHASE 2 GATE FAIL");
    process.exitCode = 1;
  } finally {
    await browser.close();
    await stopServer();
  }
}

main();
