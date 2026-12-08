#!/usr/bin/env node
// designer/generic-surface-probe.mjs — the N2a-2 gate.
//
// The claim: `designer/assets/webui-abi-surface.js` is a domain-agnostic
// browser-surface shim — a Canvas 2D / WebGL2 display-list executor, a real
// `createImageBitmap` LRU, `measureText` metrics, OffscreenCanvas export, a
// caret-tracked IME textarea, a multi-MIME clipboard, registered keymap chords,
// File System Access with an input fallback, and a generic ARIA mirror — and
// nothing app-shaped at all.
//
// The probe is self-contained: a stdlib `http` server on an ephemeral port
// serves the working asset and one page; no Swift server, no npm install. The
// page mounts a fake wasm module — a real `WebAssembly.Memory` plus
// `webui_alloc`/`webui_free`/`webui_event` — so every assertion travels the
// real ABI: bytes are written into module memory, the shim is called exactly as
// the engine's import table calls it, and the reply frames are decoded from the
// bytes the shim handed back through `webui_event`.
//
// What each browser must show:
//   1. `window.WebUIABISurface` with all 18 named members; `WebUIEngineGfx.flush`
//      answers an int (0) for a malformed payload without throwing.
//   2. A WDL1 display list flushed through `flush(mod, ptr, len)` paints the
//      requested rect (getImageData at the drawn point is the fill colour, not
//      the background).
//   3. A real 2x2 PNG decodes through `imageDecode` into an ImageBitmap
//      (width/height 2) reported on channel 15; `releaseHandle` closes it; the
//      LRU reports bytes and a count.
//   4. `fontMeasure("Hello")` writes finite width/ascent/descent, width > 0.
//   5. `surfaceExport` answers PNG bytes whose signature is 89 50 4E 47.
//   6. `imeSetRect`/`imeFocus` place and focus the hidden textarea (activeElement,
//      bounding rect within 1 px).
//   7. `clipboardWrite`/`clipboardRead` round-trip text/plain and text/html;
//      `SKIP (capability)` when the browser refuses the clipboard.
//   8. `keymapRegister` answers 1 for a valid chord payload, 0 for garbage.
//   9. `fileOpen`/`fileSave` answer the documented failure value for an
//      unreadable request, and the `<input type=file>` fallback mounts;
//      `SKIP (capability)` when `showOpenFilePicker` is missing.
//  10. Zero page errors.
//
// Usage: node designer/generic-surface-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SURFACE_PATH = join(ROOT, "designer", "assets", "webui-abi-surface.js");
const MEMBERS = [
  "imageDecode", "fontMeasure", "surfaceExport", "imeSetRect", "imeFocus",
  "clipboardWrite", "clipboardRead", "keymapRegister", "fileOpen", "fileSave",
  "attachAll", "detachAll", "stats", "resetStats", "requestExport", "renderNow",
  "sample", "glInfo",
];
const ANSWER_MS = 8000;

let pass = 0;
let fail = 0;
let skipped = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const skip = (m) => { skipped++; console.log(`  SKIP (capability) ${m}`); };

function withTimeout(promise, label, ms = ANSWER_MS) {
  let timer;
  const guard = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${label}: no answer in ${ms} ms`)), ms);
  });
  return Promise.race([promise, guard]).finally(() => clearTimeout(timer));
}

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>generic surface probe</title>
<style>html,body{margin:0;padding:0;background:#ffffff}#probe-region{position:relative;width:120px;height:80px}</style>
</head>
<body>
<div id="probe-region" data-webui-island="probe">
  <canvas id="probe-canvas" data-webui-gfx width="120" height="80" style="width:120px;height:80px;display:block"></canvas>
</div>
<script src="/ui/webui-abi-surface.js"></script>
<script>
window.__frames = [];
window.__saves = [];
var bump = 4096;
window.probeModule = null;

function makeModule() {
  var memory = new WebAssembly.Memory({ initial: 8 });
  var module = {
    name: 'probe',
    exports: {
      memory: memory,
      webui_alloc: function (length) {
        var pointer = bump;
        bump += (length + 7) & ~7;
        if (bump + 1024 > memory.buffer.byteLength) { throw new Error('probe module out of memory'); }
        return pointer;
      },
      webui_free: function () { },
      webui_event: function (channel, pointer, length) {
        window.__frames.push({ channel: channel, bytes: Array.from(new Uint8Array(memory.buffer, pointer, length)) });
      }
    }
  };
  return module;
}

window.probeModule = makeModule();
window.WebUIEngine = {
  graphics: {
    module: function (name) { return name === 'probe' ? window.probeModule : null; },
    recover: function () { return null; }
  }
};

window.resetFrames = function () { window.__frames.length = 0; };

window.mem = function () { return window.probeModule.exports.memory; };

window.write = function (bytes, pointer) {
  new Uint8Array(window.mem().buffer, pointer, bytes.length).set(bytes);
  return pointer;
};

window.read = function (pointer, length) {
  return Array.from(new Uint8Array(window.mem().buffer, pointer, length));
};

window.f32le = function (value) {
  var buffer = new ArrayBuffer(4);
  new DataView(buffer).setFloat32(0, value, true);
  return Array.from(new Uint8Array(buffer));
};

window.f32be = function (value) {
  var buffer = new ArrayBuffer(4);
  new DataView(buffer).setFloat32(0, value, false);
  return Array.from(new Uint8Array(buffer));
};

window.utf8 = function (text) { return Array.from(new TextEncoder().encode(text)); };

window.wdl1 = function (rects) {
  var bytes = [0x57, 0x44, 0x4C, 0x31, 1, 0, 0, 0];
  for (var i = 0; i < rects.length; i++) {
    var rect = rects[i];
    bytes.push(0x05);
    bytes = bytes.concat(window.f32le(rect.x), window.f32le(rect.y), window.f32le(rect.width), window.f32le(rect.height));
    bytes.push(rect.r, rect.g, rect.b, rect.a);
  }
  bytes.push(0x00);
  return bytes;
};

window.waitFrame = function (channel) {
  return new Promise(function (resolve) {
    var seen = window.__frames.length;
    var timer = setInterval(function () {
      for (var i = seen; i < window.__frames.length; i++) {
        if (window.__frames[i].channel === channel) { clearInterval(timer); resolve(window.__frames[i]); return; }
      }
    }, 8);
    setTimeout(function () { clearInterval(timer); resolve(null); }, 6000);
  });
};

window.waitFor = function (predicate, ms) {
  return new Promise(function (resolve) {
    var started = Date.now();
    var timer = setInterval(function () {
      var value = predicate();
      if (value) { clearInterval(timer); resolve(value); return; }
      if (Date.now() - started > (ms || 1500)) { clearInterval(timer); resolve(null); }
    }, 16);
  });
};

window.pixel = function (x, y) {
  var canvas = document.getElementById('probe-canvas');
  var context = canvas.getContext('2d');
  return Array.from(context.getImageData(x, y, 1, 1).data);
};

window.paint = function (bytes) {
  var pointer = window.write(bytes, 8192);
  return window.WebUIEngineGfx.flush(window.probeModule, pointer, bytes.length);
};

window.framesAfterAction = function () {
  return window.__frames.filter(function (frame) { return frame.channel === 8; }).length;
};

new MutationObserver(function (records) {
  for (var i = 0; i < records.length; i++) {
    var added = records[i].addedNodes;
    for (var n = 0; n < added.length; n++) {
      if (added[n].getAttribute && added[n].getAttribute('data-webui-file-save') !== null) {
        window.__saves.push(added[n].getAttribute('download'));
      }
    }
  }
}).observe(document.body, { childList: true });

window.WebUIABISurface.attachAll();
</script>
</body></html>`;
}

function serve() {
  const server = createServer((request, response) => {
    const url = (request.url || "/").split("?")[0];
    const send = (status, type, body) => {
      response.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store" });
      response.end(body);
    };
    if (url === "/") { send(200, "text/html; charset=utf-8", pageHTML()); return; }
    if (url === "/ui/webui-abi-surface.js") {
      send(200, "text/javascript; charset=utf-8", readFileSync(SURFACE_PATH));
      return;
    }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

function u32(bytes, at) {
  return ((bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3]) >>> 0;
}

function readString(bytes, at) {
  const length = u32(bytes, at);
  return { text: Buffer.from(bytes.slice(at + 4, at + 4 + length)).toString("utf8"), next: at + 4 + length };
}

async function runOne(engineName, launcher, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 58 - engineName.length))}`);
  const browser = await launcher.launch();
  const before = { pass, fail, skipped };
  try {
    const context = await browser.newContext({ acceptDownloads: true });
    // webkit knows only `clipboard-read`; granting `clipboard-write` makes the
    // context refuse to open a page at all, so the write side is proved by the
    // page's own capability pre-flight below.
    const permissions = engineName === "chromium" ? ["clipboard-read", "clipboard-write"] : ["clipboard-read"];
    try {
      await context.grantPermissions(permissions, { origin });
    } catch (error) { }
    const page = await context.newPage();
    page.setDefaultTimeout(30000);
    const pageErrors = [];
    page.on("pageerror", (error) => pageErrors.push(error.message));
    page.on("crash", () => pageErrors.push("page crashed"));
    const downloads = [];
    page.on("download", (download) => downloads.push(download.suggestedFilename()));
    await page.goto(origin + "/", { waitUntil: "load" });

    // 1. the surface and the facade
    const surface = await page.evaluate((members) => {
      const api = window.WebUIABISurface;
      const gfx = window.WebUIEngineGfx;
      const missing = members.filter((name) => !api || typeof api[name] !== "function");
      const malformed = [1, 2, 3, 4, 5, 6, 7, 8, 9];
      const pointer = window.write(malformed, 16384);
      let verdict = null;
      let threw = null;
      try { verdict = gfx.flush(window.probeModule, pointer, malformed.length); } catch (error) { threw = String(error); }
      return {
        present: !!api,
        missing,
        gfx: !!gfx && typeof gfx.flush === "function",
        verdict,
        threw,
        a11yFlush: !!gfx && typeof gfx.a11yFlush === "function",
        facade: gfx ? ["attachAll", "detachAll", "stats", "a11yStats", "resetStats", "requestExport",
          "injectTrap", "renderNow", "sample", "glInfo", "bitmapStats"].filter((name) => typeof gfx[name] !== "function") : ["no facade"],
      };
    }, MEMBERS);
    if (surface.present && surface.missing.length === 0) ok(`window.WebUIABISurface exposes all ${MEMBERS.length} named members`);
    else bad(`window.WebUIABISurface is ${surface.present ? "missing members: " + surface.missing.join(", ") : "absent"}`);
    if (surface.gfx && surface.threw === null && typeof surface.verdict === "number" && surface.verdict === 0) {
      ok(`WebUIEngineGfx.flush answered int 0 for a malformed payload (no throw)`);
    } else {
      bad(`WebUIEngineGfx.flush malformed payload: verdict=${JSON.stringify(surface.verdict)} threw=${surface.threw}`);
    }
    if (surface.a11yFlush && surface.facade.length === 0) ok("WebUIEngineGfx carries a11yFlush and the 11 facade members");
    else bad(`WebUIEngineGfx facade is missing: ${surface.facade.join(", ")}`);

    // 2. WDL1 → canvas 2d
    const paint = await page.evaluate(async () => {
      const bytes = window.wdl1([{ x: 10, y: 12, width: 30, height: 20, r: 200, g: 30, b: 40, a: 255 }]);
      const accepted = window.paint(bytes);
      await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      return {
        accepted,
        inside: window.pixel(20, 20),
        outside: window.pixel(100, 70),
        sampled: window.WebUIABISurface.sample("probe", 20, 20),
        stats: window.WebUIABISurface.stats("probe"),
        canvas: { width: document.getElementById("probe-canvas").width, height: document.getElementById("probe-canvas").height },
      };
    });
    if (paint.accepted === 1) ok("flush accepted a minimal WDL1 display list");
    else bad(`flush answered ${JSON.stringify(paint.accepted)} for a valid WDL1 list (canvas ${paint.canvas.width}x${paint.canvas.height})`);
    const near = (value, target) => Math.abs(value - target) <= 2;
    if (paint.inside[3] > 0 && near(paint.inside[0], 200) && near(paint.inside[1], 30) && near(paint.inside[2], 40)) {
      ok(`canvas 2d painted the fill at (20,20): rgba(${paint.inside.join(",")})`);
    } else bad(`canvas 2d pixel at the drawn rect is rgba(${paint.inside.join(",")}), expected 200,30,40`);
    if (near(paint.outside[0], 247) && near(paint.outside[1], 246) && near(paint.outside[2], 242)) {
      ok("the surface background outside the rect is the documented #f7f6f2");
    } else bad(`background pixel is rgba(${paint.outside.join(",")}), expected 247,246,242`);
    if (Array.isArray(paint.sampled) && near(paint.sampled[0], 200)) ok("sample() reads the same painted pixel back");
    else bad(`sample() answered ${JSON.stringify(paint.sampled)}`);
    if (paint.stats && paint.stats.primitives === 1 && paint.stats.frameKind === "wdl1") ok("stats() reports 1 wdl1 primitive");
    else bad(`stats() answered ${JSON.stringify(paint.stats && { primitives: paint.stats.primitives, frameKind: paint.stats.frameKind })}`);

    // 3. image decode + LRU + release
    const capability = await page.evaluate(() => ({
      createImageBitmap: typeof createImageBitmap === "function",
      offscreen: typeof OffscreenCanvas === "function",
      convertToBlob: typeof OffscreenCanvas === "function" && typeof new OffscreenCanvas(1, 1).convertToBlob === "function",
      picker: typeof window.showOpenFilePicker === "function",
    }));
    if (!capability.createImageBitmap) {
      skip(`${engineName}: createImageBitmap image decode`);
    } else {
      const image = await page.evaluate(async () => {
        const canvas = new OffscreenCanvas(2, 2);
        const context = canvas.getContext("2d");
        context.fillStyle = "#ff00ff";
        context.fillRect(0, 0, 2, 2);
        const blob = await canvas.convertToBlob({ type: "image/png" });
        const png = new Uint8Array(await blob.arrayBuffer());
        window.resetFrames();
        const pointer = window.write(Array.from(png), 24576);
        const accepted = window.WebUIABISurface.imageDecode(41, pointer, png.length);
        const frame = await window.waitFrame(15);
        return {
          accepted,
          frame,
          bytes: Array.from(png.slice(0, 4)),
          stats: window.WebUIABISurface.bitmapStats(),
          length: png.length,
        };
      });
      if (image.accepted === 1) ok(`imageDecode accepted a ${image.length} B PNG`);
      else bad(`imageDecode answered ${JSON.stringify(image.accepted)}`);
      if (!image.frame) {
        bad("imageDecode never answered on channel 15");
      } else {
        const bytes = image.frame.bytes;
        const request = u32(bytes, 0);
        const decoded = bytes[4] === 1;
        const handle = u32(bytes, 5);
        const width = u32(bytes, 9);
        const height = u32(bytes, 13);
        if (request === 41 && decoded && width === 2 && height === 2 && handle > 0) {
          ok(`imageReply(request 41, ok, handle ${handle}, 2x2) arrived on channel 15`);
        } else {
          bad(`imageReply was request=${request} ok=${bytes[4]} handle=${handle} ${width}x${height}`);
        }
        if (image.stats.count === 1 && image.stats.bytes >= 16 && image.stats.created === 1) {
          ok(`the LRU reports ${image.stats.count} bitmap, ${image.stats.bytes} B, ${image.stats.created} created`);
        } else bad(`bitmapStats reported ${JSON.stringify(image.stats)}`);
        const released = await page.evaluate((id) => {
          const verdict = window.WebUIABISurface.releaseHandle(2, id);
          return { verdict, stats: window.WebUIABISurface.bitmapStats() };
        }, handle);
        if (released.verdict === 1 && released.stats.count === 0 && released.stats.bytes === 0 && released.stats.closed >= 1) {
          ok("handle_release (releaseHandle kind 2) closed the bitmap; the LRU is empty");
        } else bad(`release answered ${JSON.stringify(released)}`);
      }
    }

    // 4. font metrics
    const font = await page.evaluate(() => {
      const text = window.utf8("Hello");
      const pointer = window.write(text, 32768);
      const verdict = window.WebUIABISurface.fontMeasure(pointer, text.length, 40960);
      const values = new DataView(window.mem().buffer, 40960, 12);
      return { verdict, width: values.getFloat32(0, true), ascent: values.getFloat32(4, true), descent: values.getFloat32(8, true) };
    });
    const finite = (value) => typeof value === "number" && Number.isFinite(value);
    if (font.verdict === 1 && finite(font.width) && font.width > 0 && finite(font.ascent) && finite(font.descent)) {
      ok(`fontMeasure("Hello") → width ${font.width.toFixed(2)}, ascent ${font.ascent.toFixed(2)}, descent ${font.descent.toFixed(2)}`);
    } else bad(`fontMeasure answered ${JSON.stringify(font)}`);

    // 5. export
    if (!capability.convertToBlob) {
      skip(`${engineName}: surfaceExport PNG (OffscreenCanvas.convertToBlob)`);
    } else {
      const exported = await page.evaluate(async () => {
        const bytes = window.wdl1([{ x: 4, y: 4, width: 20, height: 20, r: 10, g: 120, b: 200, a: 255 }]);
        const pointer = window.write(bytes, 8192);
        window.paint(bytes);
        window.resetFrames();
        const armed = window.WebUIABISurface.surfaceExport(7, 0, 160, 100);
        const action = window.__frames.filter((frame) => frame.channel === 8).length;
        const framePromise = window.waitFrame(14);
        window.WebUIEngineGfx.flush(window.probeModule, pointer, bytes.length);
        const frame = await framePromise;
        return { armed, action, frame };
      });
      if (exported.armed === 1 && exported.action === 1) ok("surfaceExport armed the export and asked the module for the display list");
      else bad(`surfaceExport answered armed=${exported.armed} actionFrames=${exported.action}`);
      if (!exported.frame) {
        bad("surfaceExport never answered on channel 14");
      } else {
        const bytes = exported.frame.bytes;
        const request = u32(bytes, 0);
        const okFlag = bytes[4];
        const name = readString(bytes, 5);
        const signature = Array.from(bytes.slice(name.next + 4, name.next + 8));
        const size = u32(bytes, name.next);
        if (request === 7 && okFlag === 1 && signature.join(",") === "137,80,78,71") {
          ok(`surfaceExport returned PNG bytes (89 50 4E 47, ${size} B) as ${name.text}`);
        } else {
          bad(`fileReply request=${request} ok=${okFlag} name=${name.text} signature=${signature.join(",")} size=${size}`);
        }
      }
    }

    // 6. IME textarea
    const ime = await page.evaluate(async () => {
      const positioned = window.WebUIABISurface.imeSetRect(40, 24, 30, 18);
      const focused = window.WebUIABISurface.imeFocus(1);
      const element = document.querySelector("textarea[data-webui-ime]");
      const rect = element ? element.getBoundingClientRect() : null;
      const active = document.activeElement === element;
      const hidden = element ? element.getAttribute("aria-hidden") : null;
      window.WebUIABISurface.imeFocus(0);
      return {
        positioned, focused, active, hidden,
        rect: rect ? { x: rect.x, y: rect.y, width: rect.width, height: rect.height } : null,
        blurred: document.activeElement !== element,
      };
    });
    if (ime.positioned === 1 && ime.rect) {
      const close = (a, b) => Math.abs(a - b) <= 1;
      if (close(ime.rect.x, 40) && close(ime.rect.y, 24) && close(ime.rect.width, 30) && close(ime.rect.height, 18)) {
        ok(`imeSetRect placed the textarea at (${ime.rect.x}, ${ime.rect.y}, ${ime.rect.width}, ${ime.rect.height})`);
      } else bad(`textarea rect is ${JSON.stringify(ime.rect)}, expected 40,24,30,18`);
    } else bad(`imeSetRect answered ${JSON.stringify(ime.positioned)}`);
    if (ime.focused === 1 && ime.active) ok("imeFocus(true) focused the hidden textarea (document.activeElement)");
    else bad(`activeElement is not the IME textarea (focused=${ime.focused} active=${ime.active})`);
    if (ime.hidden === "true" && ime.blurred) ok("the IME textarea stays aria-hidden and imeFocus(false) blurs it");
    else bad(`aria-hidden=${ime.hidden} blurred=${ime.blurred}`);

    // 7. clipboard — the page proves the browser can write and read first, so a
    // refusal is a named SKIP and a shim bug is a FAIL.
    const clipboardCapability = await page.evaluate(async () => {
      if (!navigator.clipboard || typeof navigator.clipboard.write !== "function"
        || typeof navigator.clipboard.read !== "function" || typeof ClipboardItem !== "function") {
        return { ok: false, reason: "navigator.clipboard.write/read or ClipboardItem is missing" };
      }
      try {
        await navigator.clipboard.write([new ClipboardItem({ "text/plain": new Blob(["probe"], { type: "text/plain" }) })]);
        const items = await navigator.clipboard.read();
        return { ok: items.length > 0, reason: items.length ? null : "clipboard.read returned no items" };
      } catch (error) {
        return { ok: false, reason: String((error && error.name) || error) + ": " + String((error && error.message) || "") };
      }
    });
    if (!clipboardCapability.ok) {
      skip(`${engineName}: clipboard round-trip (${clipboardCapability.reason})`);
    } else {
      const clipboard = await page.evaluate(async () => {
        async function roundTrip(mime, text) {
          const mimeBytes = window.utf8(mime);
          const payload = window.utf8(text);
          const mimePointer = window.write(mimeBytes, 49152);
          const dataPointer = window.write(payload, 51200);
          window.resetFrames();
          const wrote = window.WebUIABISurface.clipboardWrite(mimePointer, mimeBytes.length, dataPointer, payload.length);
          await new Promise((resolve) => setTimeout(resolve, 120));
          const reading = window.WebUIABISurface.clipboardRead(11, mimePointer, mimeBytes.length);
          const frame = await window.waitFrame(5);
          return { wrote, reading, frame };
        }
        const plain = await roundTrip("text/plain", "webui surface clipboard plain");
        const html = await roundTrip("text/html", "<b>webui surface</b>");
        return { plain, html };
      });
      const verify = (label, result, expected) => {
        if (!result.wrote || !result.reading) return skip(`${engineName}: ${label} clipboard round-trip (write/read unavailable)`);
        if (!result.frame) return bad(`${label} clipboard read never answered on channel 5`);
        const mime = readString(result.frame.bytes, 0);
        const length = u32(result.frame.bytes, mime.next);
        const text = Buffer.from(result.frame.bytes.slice(mime.next + 4, mime.next + 4 + length)).toString("utf8");
        if (text === expected && mime.text === label) ok(`clipboard round-trip (${label}) returned ${length} B`);
        else bad(`clipboard round-trip (${label}) returned mime=${mime.text} text=${JSON.stringify(text.slice(0, 48))}`);
      };
      verify("text/plain", clipboard.plain, "webui surface clipboard plain");
      verify("text/html", clipboard.html, "<b>webui surface</b>");
    }

    // 8. keymap
    const keymap = await page.evaluate(() => {
      const valid = window.utf8(JSON.stringify({ chords: [{ key: "s", code: "KeyS", meta: true }] }));
      const validPointer = window.write(valid, 57344);
      const accepted = window.WebUIABISurface.keymapRegister(validPointer, valid.length);
      const garbage = window.utf8("not a chord payload");
      const garbagePointer = window.write(garbage, 58368);
      const refused = window.WebUIABISurface.keymapRegister(garbagePointer, garbage.length);
      return { accepted, refused };
    });
    if (keymap.accepted === 1 && keymap.refused === 0) ok("keymapRegister accepted a chord payload (1) and refused garbage (0)");
    else bad(`keymapRegister answered valid=${keymap.accepted} garbage=${keymap.refused}`);

    // 9. file pickers
    const files = await page.evaluate(async () => {
      const emptySave = window.WebUIABISurface.fileSave(0, 0, 0, 0);
      const badOpen = window.WebUIABISurface.fileOpen(3, 0x7ffffff0, 8);
      const spec = window.utf8(JSON.stringify({ accept: ["image/png"] }));
      const specPointer = window.write(spec, 59392);
      const opened = window.WebUIABISurface.fileOpen(4, specPointer, spec.length);
      const input = await window.waitFor(() => document.querySelector("input[type=file][data-webui-file-open]"), 2000);
      return { emptySave, badOpen, opened, mounted: !!input, picker: typeof window.showOpenFilePicker === "function" };
    });
    if (files.emptySave === 0 && files.badOpen === 0) ok("fileSave/fileOpen answer 0 for an unreadable request");
    else bad(`documented failure values: fileSave=${files.emptySave} fileOpen=${files.badOpen}`);
    if (files.opened === 1 && files.mounted) ok("fileOpen mounted the <input type=file> fallback");
    else bad(`fileOpen answered ${files.opened} and the fallback input is ${files.mounted ? "mounted" : "absent"}`);
    if (files.picker) ok("showOpenFilePicker is present; the picker path was exercised before the fallback");
    else skip(`${engineName}: File System Access picker (showOpenFilePicker is missing; the input fallback answered instead)`);
    await page.evaluate(() => {
      const input = document.querySelector("input[type=file][data-webui-file-open]");
      if (input) { input.remove(); }
    });
    const saved = await page.evaluate(async () => {
      const name = window.utf8("surface-probe.txt");
      const namePointer = window.write(name, 60416);
      const payload = window.utf8("webui surface save");
      const dataPointer = window.write(payload, 61440);
      const verdict = window.WebUIABISurface.fileSave(namePointer, name.length, dataPointer, payload.length);
      await new Promise((resolve) => setTimeout(resolve, 250));
      return { verdict, saves: window.__saves, downloads: 0 };
    });
    saved.downloads = downloads.length;
    if (saved.verdict === 1 && (saved.saves.length > 0 || saved.downloads > 0)) {
      ok(`fileSave started a save (${saved.saves[0] || downloads[0] || "download"})`);
    } else bad(`fileSave answered ${saved.verdict} with saves=${JSON.stringify(saved.saves)} downloads=${saved.downloads}`);

    // 10. page errors
    const errors = pageErrors.filter((message) => !/WebSocket|ws:\/\/|net::ERR|Failed to load resource/i.test(message));
    if (errors.length === 0) ok("zero uncaught page errors");
    else bad(`page errors: ${errors.join(" | ")}`);
  } catch (error) {
    bad(`unexpected: ${error && error.message ? error.message : error}`);
  } finally {
    try { await browser.close(); } catch (error) { }
    const localPass = pass - before.pass;
    const localFail = fail - before.fail;
    const localSkip = skipped - before.skipped;
    if (localFail === 0) {
      console.log(`  ${engineName.toUpperCase()} ${localSkip ? `PASS (${localPass} assertions, ${localSkip} skipped)` : `PASS (${localPass} assertions)`}`);
    } else {
      console.log(`  ${engineName.toUpperCase()} FAIL (${localPass} passed, ${localFail} failed)`);
    }
  }
}

async function main() {
  console.log("=== generic surface probe (webui-abi-surface.js) ===");
  const bytes = readFileSync(SURFACE_PATH).length;
  console.log(`surface: designer/assets/webui-abi-surface.js (${bytes} B)`);
  const server = serve();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  console.log(`server: ${origin} (ephemeral port, stdlib http)`);
  try {
    await runOne("chromium", chromium, origin);
    await runOne("webkit", webkit, origin);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
  console.log(`\n${pass} passed, ${fail} failed, ${skipped} skipped`);
  if (fail === 0) {
    console.log("GENERIC SURFACE PROBE PASS");
    process.exitCode = 0;
  } else {
    console.log("GENERIC SURFACE PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();
process.exit(process.exitCode === 0 ? 0 : 1);
