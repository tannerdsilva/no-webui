#!/usr/bin/env node
// designer/surface-decoder-probe.mjs — the G09 gate.
//
// A ZERO-BROWSER conformance suite for the shipped surface shim
// (`designer/assets/webui-abi-surface.js`). No Playwright, no http server, no
// npm install: this file installs a fake global environment (`window`,
// `document`, a canvas + CanvasRenderingContext2D pair, a WebGL2 context, a
// real `WebAssembly.Memory`) and then evaluates the real shipped asset with
// `new Function`. Every assertion travels a door the shim actually exports:
//
//   flush(mod, ptr, len)      — the display-list door the engine's import
//                               table calls (WDL1 validate, offset-0 pointer)
//   renderNow(name)           — drawFrame directly (background-clear skip)
//   surfaceExport(...)        — arm an export, then flush (SVG OP_TEXT, lazy
//                               SVG build on the PNG/WebP path)
//   releaseHandle(2, id)      — releaseImage (GL texture drop)
//   imageDecode(...)          — createImageBitmap LRU (evictImages drop)
//   glInfo(name)              — GL observer (`textureBytes`, shader deletes)
//   attachAll()               — target construction (constrained-tier DPR)
//   keymapRegister(ptr, len)  — readBytes at offset 0
//
// and two instruments in the fake environment measure the hot path: a counting
// `DataView` (0 allocations per WDL frame) and a counting `TextDecoder`
// (buildSVG must not run during a PNG export).
//
// The defects it names, by plan id:
//   F02  no WDL1 validation (version / truncation / unterminated / opcode)
//   F03  renderCanvasWGL clip replacement nests saves instead of replacing
//   F11  `!pointer` rejects a valid frame at offset 0
//   F18  VRAM: shaders + glWhite + per-image textures never freed; no
//        visibilitychange eviction; constrained tier ignores the DPR cap;
//        buildSVG truncates at OP_TEXT; SVG built during PNG export
//   F19  per-frame allocations: a DataView per drawFrame, a closure per replay
//
// Usage: node designer/surface-decoder-probe.mjs   (exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SURFACE_PATH = join(ROOT, "designer", "assets", "webui-abi-surface.js");
const SOURCE = readFileSync(SURFACE_PATH, "utf8");

const RawDataView = globalThis.DataView;
const RawTextDecoder = globalThis.TextDecoder;

const BACKGROUND = "#f7f6f2";
const CH_ACTION = 8, CH_RESIZE = 6, CH_FILE = 14, CH_IMAGE = 15;

const counters = { dataViews: 0, decodes: 0 };

// ---------------------------------------------------------------- byte builder
class Bytes {
  constructor() { this.a = []; }
  u8(v) { this.a.push(v & 255); return this; }
  u16(v) { this.a.push(v & 255, (v >> 8) & 255); return this; }
  u32(v) { this.a.push(v & 255, (v >>> 8) & 255, (v >>> 16) & 255, (v >>> 24) & 255); return this; }
  f32(v) {
    const s = new RawDataView(new ArrayBuffer(4));
    s.setFloat32(0, v, true);
    for (let i = 0; i < 4; i++) { this.a.push(s.getUint8(i)); }
    return this;
  }
  get length() { return this.a.length; }
  bytes() { return Uint8Array.from(this.a); }
}

const OP = { END: 0, SAVE: 1, RESTORE: 2, TRANSFORM: 3, CLIP: 4, FILL: 5, IMAGE: 6, TEXT: 7 };

// a WDL1 frame: 8-byte header, the ops, then OP_END unless `end: false`.
function wdl(ops, opts = {}) {
  const b = new Bytes();
  b.u8(0x57).u8(0x44).u8(0x4C).u8(0x31);          // "WDL1"
  b.u8(opts.version === undefined ? 1 : opts.version);
  b.u8(opts.flags === undefined ? 0 : opts.flags);
  b.u8(0).u8(0);
  for (const op of ops) { op(b); }
  if (opts.end !== false) { b.u8(OP.END); }
  return b.bytes();
}

const fill = (x, y, w, h, r, g, bl, a) => (b) => b.u8(OP.FILL).f32(x).f32(y).f32(w).f32(h).u8(r).u8(g).u8(bl).u8(a);
const text = (x, y, size, align, r, g, bl, a, s) => (b) => {
  const enc = new TextEncoder().encode(s);
  b.u8(OP.TEXT).f32(x).f32(y).f32(size).u8(align).u8(r).u8(g).u8(bl).u8(a).u16(enc.length);
  for (const byte of enc) { b.a.push(byte); }
  return b;
};

// a WGL2 frame: 24-byte header, then scissor / image / batch ops, then WGL_END.
function wgl2(ops, opts = {}) {
  const b = new Bytes();
  b.u8(0x57).u8(0x47).u8(0x4C).u8(0x32);          // "WGL2"
  b.u8(2).u8(3);                                   // version, flags (bits 0|1)
  b.u16(64);                                       // instance stride
  b.u16(4);                                        // quad
  b.u16(opts.maxInstances || 1024);
  b.u16(opts.maxTexture || 2048);
  b.u16(opts.maxSamples || 4);
  b.u16(opts.maxUnits || 8);
  b.u16(128);                                      // max uniform vectors
  b.u16(0).u16(0);                                 // reserved -> 24-byte header
  for (const op of ops) { op(b); }
  b.u8(0);
  return b.bytes();
}
const scissor = (on, x, y, w, h) => (b) => b.u8(0x13).u8(on ? 1 : 0).f32(x).f32(y).f32(w).f32(h);
const glImage = (slot, id) => (b) => b.u8(0x18).u16(slot).u32(id);
const glBatch = (slot, flags, count) => (b) => {
  b.u8(0x20).u16(slot).u16(flags).u32(count);
  for (let i = 0; i < count; i++) {
    b.f32(1).f32(0).f32(0).f32(1).f32(0).f32(0);   // a, b, tx, c, d, ty
    b.f32(0).f32(0).f32(10).f32(10);                // x, y, w, h
    b.u8(255).u8(0).u8(0).u8(255);                  // r, g, b, a
    b.f32(0).f32(0).f32(1).f32(1);                  // u0, v0, u1, v1
    b.u32(0);                                       // pad to the 64-byte stride
  }
  return b;
};

// ------------------------------------------------------------------- fake DOM
function makeElement(tag) {
  const el = {
    tagName: String(tag).toUpperCase(), children: [], parentNode: null, style: {},
    className: "", id: "", _text: "", attributes: {},
    setAttribute(k, v) { el.attributes[k] = String(v); },
    getAttribute(k) { return k in el.attributes ? el.attributes[k] : null; },
    removeAttribute(k) { delete el.attributes[k]; },
    hasAttribute(k) { return k in el.attributes; },
    appendChild(c) { el.children.push(c); c.parentNode = el; return c; },
    insertBefore(c) { el.children.push(c); c.parentNode = el; return c; },
    removeChild(c) { const i = el.children.indexOf(c); if (i >= 0) { el.children.splice(i, 1); } c.parentNode = null; return c; },
    addEventListener() {}, removeEventListener() {}, focus() {}, blur() {}, click() {},
    closest() { return null; }, contains() { return false; },
    querySelector() { return null; }, querySelectorAll() { return []; },
    get firstChild() { return el.children[0] || null; },
    set textContent(v) { el._text = String(v); }, get textContent() { return el._text; },
  };
  return el;
}

// a CanvasRenderingContext2D fake that MODELS the clip stack, so a nested save
// (the F03 defect) is visible as a different effective clip, not just a count.
function make2D(canvas) {
  const calls = [], clips = [];
  let stack = [], current = null, pending = null;
  const intersect = (a, b) => {
    if (!a) { return { x: b.x, y: b.y, w: b.w, h: b.h }; }
    const x = Math.max(a.x, b.x), y = Math.max(a.y, b.y);
    const right = Math.min(a.x + a.w, b.x + b.w), bottom = Math.min(a.y + a.h, b.y + b.h);
    return { x, y, w: Math.max(0, right - x), h: Math.max(0, bottom - y) };
  };
  const ctx = {
    canvas, calls, clips, _stack: () => stack.slice(),
    fillStyle: "#000", globalAlpha: 1, font: "10px sans-serif",
    textAlign: "start", textBaseline: "alphabetic",
    setTransform(a) { calls.push(["setTransform", a]); },
    save() { calls.push(["save"]); stack.push(current); },
    restore() { calls.push(["restore"]); current = stack.length ? stack.pop() : null; },
    beginPath() { calls.push(["beginPath"]); },
    rect(x, y, w, h) { calls.push(["rect", x, y, w, h]); pending = { x, y, w, h }; },
    clip() { calls.push(["clip"]); current = intersect(current, pending); clips.push({ depth: stack.length, clip: current }); },
    fillRect(x, y, w, h) { calls.push(["fillRect", ctx.fillStyle, x, y, w, h]); },
    drawImage() { calls.push(["drawImage"]); },
    fillText(t, x, y) { calls.push(["fillText", t, x, y]); },
    measureText(t) { return { width: String(t).length * 8, actualBoundingBoxAscent: 8, actualBoundingBoxDescent: 2 }; },
    getImageData() { return { data: new Uint8ClampedArray([0, 0, 0, 255]) }; },
  };
  return ctx;
}

function makeGL2(opts = {}) {
  const calls = [];
  let nextTexture = 0;
  const gl = {
    calls,
    VERTEX_SHADER: 0x8B31, FRAGMENT_SHADER: 0x8B30, LINK_STATUS: 0x8B82, COMPILE_STATUS: 0x8B81,
    ARRAY_BUFFER: 0x8892, TEXTURE_2D: 0x0DE1, RGBA: 0x1908, UNSIGNED_BYTE: 0x1401, FLOAT: 0x1406,
    TRIANGLE_STRIP: 0x0005, SCISSOR_TEST: 0x0C11, BLEND: 0x0BE2,
    SRC_ALPHA: 0x0302, ONE_MINUS_SRC_ALPHA: 0x0303, COLOR_BUFFER_BIT: 0x4000, TEXTURE0: 0x84C0,
    STREAM_DRAW: 0x88E0, TEXTURE_MIN_FILTER: 0x2801, TEXTURE_MAG_FILTER: 0x2800,
    TEXTURE_WRAP_S: 0x2802, TEXTURE_WRAP_T: 0x2803, NEAREST: 0x2600, LINEAR: 0x2601,
    CLAMP_TO_EDGE: 0x812F, UNPACK_PREMULTIPLY_ALPHA_WEBGL: 0x9240,
    RENDERER: 0x1F01, MAX_TEXTURE_SIZE: 0x0D33, MAX_TEXTURE_IMAGE_UNITS: 0x8872,
    MAX_SAMPLES: 0x8D57, MAX_VERTEX_UNIFORM_VECTORS: 0x8DFB,
    createShader(type) { calls.push(["createShader", type]); return { kind: "shader", type }; },
    shaderSource() {}, compileShader() {}, createProgram() { return { kind: "program" }; },
    attachShader() {}, linkProgram() {},
    getProgramParameter() { return !opts.linkFails; }, getShaderParameter() { return true; },
    getShaderInfoLog() { return ""; }, getProgramInfoLog() { return ""; },
    deleteShader(s) { calls.push(["deleteShader", s && s.type]); },
    deleteProgram() { calls.push(["deleteProgram"]); },
    createBuffer() { return { kind: "buffer" }; }, createVertexArray() { return { kind: "vao" }; },
    bindVertexArray() {}, bindBuffer() {}, enableVertexAttribArray() {},
    vertexAttribPointer() {}, vertexAttribDivisor() {},
    createTexture() { const t = { kind: "texture", id: ++nextTexture }; calls.push(["createTexture", t.id]); return t; },
    bindTexture() {}, texImage2D() {}, texParameteri() {}, pixelStorei() {}, activeTexture() {},
    deleteTexture(t) { calls.push(["deleteTexture", t ? t.id : null]); },
    getUniformLocation(program, name) { return { kind: "uniform", name }; },
    viewport() {}, disable() {}, enable() {}, clearColor() {}, clear() {}, blendFunc() {},
    useProgram() {}, uniform1i() {}, uniform2f(u, w, h) { calls.push(["uniform2f", u && u.name, w, h]); },
    scissor() {}, drawArraysInstanced() {},
    bufferData(target, data) { calls.push(["bufferData", data.byteLength]); },
    bufferSubData(target, offset, data) { calls.push(["bufferSubData", data.byteLength]); },
    getParameter(p) { return p === gl.RENDERER ? "Fake GL 1.0" : 4096; },
    getExtension() { return null; },
    readPixels() {},
  };
  return gl;
}

function makeCanvas(opts = {}) {
  const canvas = makeElement("canvas");
  canvas.width = 0;
  canvas.height = 0;
  canvas.clientWidth = opts.clientWidth === undefined ? 300 : opts.clientWidth;
  canvas.clientHeight = opts.clientHeight === undefined ? 150 : opts.clientHeight;
  canvas.attributes["data-webui-gfx"] = opts.gfx || "canvas2d";
  if (opts.name) { canvas.attributes["data-gfx-island"] = opts.name; }
  canvas.getContext = (type) => {
    if (type === "webgl2") {
      if (opts.noGL) { return null; }
      if (!canvas.__gl2) { canvas.__gl2 = makeGL2({ linkFails: !!opts.linkFails }); }
      return canvas.__gl2;
    }
    if (!canvas.__ctx2d) { canvas.__ctx2d = make2D(canvas); }
    return canvas.__ctx2d;
  };
  canvas.setPointerCapture = () => {};
  canvas.releasePointerCapture = () => {};
  canvas.getBoundingClientRect = () => ({ left: 0, top: 0, width: canvas.clientWidth, height: canvas.clientHeight });
  return canvas;
}

function makeDocument() {
  const listeners = {};
  const doc = {
    hidden: false, head: null, body: makeElement("body"), activeElement: null,
    canvases: [], perfTier: null,
    documentElement: { getAttribute: (name) => (name === "data-perf-tier" ? doc.perfTier : null) },
    addEventListener(type, fn) { (listeners[type] = listeners[type] || []).push(fn); },
    removeEventListener(type, fn) {
      const list = listeners[type] || [], at = list.indexOf(fn);
      if (at >= 0) { list.splice(at, 1); }
    },
    dispatch(type, event) { for (const fn of (listeners[type] || []).slice()) { fn(event || { type }); } },
    listenerCount(type) { return (listeners[type] || []).length; },
    querySelectorAll(selector) { return String(selector).indexOf("canvas") >= 0 ? doc.canvases.slice() : []; },
    querySelector(selector) { const all = doc.querySelectorAll(selector); return all.length ? all[0] : null; },
    createElement(tag) { return String(tag) === "canvas" ? makeCanvas() : makeElement(tag); },
  };
  return doc;
}

function makeModule(name) {
  const memory = new WebAssembly.Memory({ initial: 4 });
  const events = [];
  let bump = 1 << 16;
  return {
    name, events, memory,
    exports: {
      memory,
      webui_alloc(n) { const p = bump; bump += (n + 16) & ~15; return p; },
      webui_free() {},
      webui_event(channel, pointer, length) {
        events.push({ channel, bytes: new Uint8Array(memory.buffer.slice(pointer, pointer + length)) });
      },
    },
  };
}

// ------------------------------------------------------------ global install
const doc = makeDocument();
const modules = {};
const win = {
  devicePixelRatio: 1,
  requestAnimationFrame(cb) { (win.__raf = win.__raf || []).push(cb); return win.__raf.length; },
  cancelAnimationFrame() {},
  WebUIEngine: {
    graphics: {
      module: (name) => modules[name] || null,
      recover: () => Promise.resolve(null),
    },
  },
};

globalThis.window = win;
globalThis.document = doc;
globalThis.DataView = class CountingDataView extends RawDataView {
  constructor(...args) { super(...args); counters.dataViews++; }
};
globalThis.TextDecoder = class CountingTextDecoder extends RawTextDecoder {
  decode(...args) { counters.decodes++; return super.decode(...args); }
};
globalThis.OffscreenCanvas = class FakeOffscreenCanvas {
  constructor(width, height) { this.width = width; this.height = height; }
  getContext() { return make2D(this); }
  convertToBlob(options) {
    return Promise.resolve({ type: options && options.type, arrayBuffer: () => Promise.resolve(new ArrayBuffer(4)) });
  }
};
const bitmapSizes = [];
globalThis.createImageBitmap = () => {
  const size = bitmapSizes.length ? bitmapSizes.shift() : { width: 2, height: 2 };
  return Promise.resolve({ width: size.width, height: size.height, closed: false, close() { this.closed = true; } });
};

new Function(SOURCE)();

const gfx = win.WebUIABISurface;
const tick = () => new Promise((resolve) => setTimeout(resolve, 0));

// ------------------------------------------------------------------ harness
let passed = 0;
const failures = [];

function check(id, name, fn) {
  try {
    const value = fn();
    if (value && typeof value.then === "function") { throw new Error("use `acheck` for async assertions"); }
    passed++;
    console.log(`ok   ${id} ${name}`);
  } catch (error) {
    failures.push(`${id} ${name}: ${error.message}`);
    console.log(`FAIL ${id} ${name}: ${error.message}`);
  }
}

async function acheck(id, name, fn) {
  try {
    await fn();
    passed++;
    console.log(`ok   ${id} ${name}`);
  } catch (error) {
    failures.push(`${id} ${name}: ${error.message}`);
    console.log(`FAIL ${id} ${name}: ${error.message}`);
  }
}

function assert(condition, message) { if (!condition) { throw new Error(message); } }
function eq(actual, expected, what) {
  if (actual !== expected) { throw new Error(`${what}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`); }
}

function attach(name, opts = {}) {
  const canvas = makeCanvas(Object.assign({ name }, opts));
  doc.canvases.push(canvas);
  const mod = makeModule(name);
  modules[name] = mod;
  gfx.attachAll();
  return { canvas, mod, name };
}

function reset() {
  gfx.detachAll();
  doc.canvases.length = 0;
  for (const key of Object.keys(modules)) { delete modules[key]; }
  doc.perfTier = null;
  win.devicePixelRatio = 1;
  win.__webuiSurfaceExport = undefined;
}

function write(mod, pointer, bytes) { new Uint8Array(mod.memory.buffer, pointer, bytes.length).set(bytes); }

// the handle the shim reported on CH_IMAGE (big-endian: u32 request, u8 ok,
// u32 handle, u32 width, u32 height), so the frame names the live bitmap.
function imageHandle(mod, request) {
  const reply = mod.events.filter((event) => event.channel === CH_IMAGE).pop();
  if (!reply) { throw new Error("no CH_IMAGE reply for request " + request); }
  const b = reply.bytes;
  const id = (b[5] << 24) | (b[6] << 16) | (b[7] << 8) | b[8];
  const got = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
  if (got !== request) { throw new Error("CH_IMAGE reply is for request " + got + ", not " + request); }
  if (!b[4]) { throw new Error("CH_IMAGE reply reports a decode failure"); }
  if (!id) { throw new Error("CH_IMAGE reply carries handle 0"); }
  return id;
}

// the shim replies on `activeModule`, which `flush` is what sets: prime a
// target with an empty WDL1 frame before driving any reply-bearing door.
function prime(target) {
  const frame = wdl([]);
  write(target.mod, 0, frame);
  return gfx.flush(target.mod, 0, frame.length);
}

function drainRaf() {
  const queue = win.__raf || [];
  win.__raf = [];
  for (const cb of queue) { cb(0); }
}

// ------------------------------------------------------------------- the gate
const NAME = "probe";

async function main() {

// F02 — WDL1 header validation.
{
  reset();
  const { mod } = attach(NAME);

  check("F02", "WDL1 version 9 rejects with wdl.version", () => {
    const frame = wdl([fill(0, 0, 10, 10, 255, 0, 0, 255)], { version: 9 });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 0, "flush return");
    eq(gfx.stats(NAME).lastReject, "wdl.version", "lastReject");
  });

  check("F02", "WDL1 unterminated stream rejects with wdl.unterminated", () => {
    const frame = wdl([fill(0, 0, 10, 10, 255, 0, 0, 255)], { end: false });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 0, "flush return");
    eq(gfx.stats(NAME).lastReject, "wdl.unterminated", "lastReject");
  });

  for (const [opcode, label] of [[OP.TRANSFORM, "OP_TRANSFORM"], [OP.CLIP, "OP_CLIP"],
    [OP.FILL, "OP_FILL"], [OP.IMAGE, "OP_IMAGE"], [OP.TEXT, "OP_TEXT"]]) {
    check("F02", `truncated ${label} (0x0${opcode}) rejects without throwing`, () => {
      const frame = wdl([(b) => b.u8(opcode)], { end: false });
      write(mod, 4096, frame);
      eq(gfx.flush(mod, 4096, frame.length), 0, "flush return");
      assert(gfx.stats(NAME).lastReject, "lastReject was not set");
    });
  }

  check("F02", "OP_TEXT whose textLen overruns the frame rejects", () => {
    const frame = wdl([(b) => b.u8(OP.TEXT).f32(0).f32(0).f32(16).u8(0).u8(0).u8(0).u8(0).u8(255).u16(9)], { end: false });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 0, "flush return");
    assert(gfx.stats(NAME).lastReject, "lastReject was not set");
  });

  check("F02", "unknown WDL1 opcode rejects with wdl.opcode", () => {
    const frame = wdl([(b) => b.u8(0x7F)], { end: false });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 0, "flush return");
    eq(gfx.stats(NAME).lastReject, "wdl.opcode", "lastReject");
  });
}

// F11 — a valid frame at offset 0.
{
  reset();
  const { mod } = attach(NAME);

  check("F11", "valid WDL1 frame at pointer 0 flushes (returns 1)", () => {
    const frame = wdl([]);
    write(mod, 0, frame);
    eq(gfx.flush(mod, 0, frame.length), 1, "flush return at offset 0");
    eq(gfx.stats(NAME).bytes, frame.length, "retained bytes");
  });

  check("F11", "negative pointer still rejects", () => {
    eq(gfx.flush(mod, -1, 64), 0, "flush return at pointer -1");
  });

  check("F11", "readBytes at offset 0 reads (keymapRegister returns 1)", () => {
    const spec = new TextEncoder().encode('{"chords":[{"key":"k"}]}');
    write(mod, 0, spec);
    eq(gfx.keymapRegister(0, spec.length), 1, "keymapRegister at offset 0");
  });
}

// F03 — the WGL fallback clip must REPLACE, not nest.
{
  reset();
  const A = 200, B = 50;
  const { canvas, mod } = attach(NAME, { gfx: "canvas2d" });
  const context = canvas.getContext("2d");

  check("F03", "clip A -> B -> A widens back to A (200x200)", () => {
    const frame = wgl2([scissor(true, 0, 0, A, A), scissor(true, 0, 0, B, B), scissor(true, 0, 0, A, A)]);
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 1, "WGL2 frame accepted");
    gfx.renderNow(NAME);
    eq(context.clips.length, 3, "clip calls observed");
    const last = context.clips[2];
    eq(last.clip.w, A, "effective clip width after A->B->A");
    eq(last.clip.h, A, "effective clip height after A->B->A");
    eq(last.depth, 1, "save depth at the third clip");
    const saves = context.calls.filter((c) => c[0] === "save").length;
    const restores = context.calls.filter((c) => c[0] === "restore").length;
    eq(saves - restores, 0, "balanced save/restore at the end of the walk");
    assert(saves === 3, `expected 3 saves (one per clip-on), got ${saves}`);
  });

  check("F03", "clip off releases the clip (save/restore balanced)", () => {
    context.calls.length = 0;
    context.clips.length = 0;
    const frame = wgl2([scissor(true, 0, 0, A, A), scissor(false, 0, 0, 0, 0)]);
    write(mod, 4096, frame);
    gfx.flush(mod, 4096, frame.length);
    gfx.renderNow(NAME);
    const saves = context.calls.filter((c) => c[0] === "save").length;
    const restores = context.calls.filter((c) => c[0] === "restore").length;
    eq(saves, 1, "saves");
    eq(restores, 1, "restores");
  });
}

// F19 — the opaqueBackground flag skips the redundant 1080p clear.
{
  reset();
  const { canvas, mod } = attach(NAME, { gfx: "canvas2d" });
  const context = canvas.getContext("2d");
  const backgroundFills = () => context.calls.filter((c) => c[0] === "fillRect" && c[1] === BACKGROUND).length;

  check("F19", "flags bit 0 (opaqueBackground) skips the background clear", () => {
    const frame = wdl([fill(0, 0, 10, 10, 255, 0, 0, 255)], { flags: 1 });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 1, "flush return");
    context.calls.length = 0;
    gfx.renderNow(NAME);
    eq(backgroundFills(), 0, "background fillRects on an opaque frame");
    eq(context.calls.filter((c) => c[0] === "fillRect" && c[1] === "rgb(255,0,0)").length, 1, "the frame's own fill");
  });

  check("F19", "flags 0 still clears with BACKGROUND", () => {
    const frame = wdl([fill(0, 0, 10, 10, 255, 0, 0, 255)], { flags: 0 });
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 1, "flush return");
    context.calls.length = 0;
    gfx.renderNow(NAME);
    eq(backgroundFills(), 1, "background fillRects on a transparent frame");
  });

  check("F19", "a WDL frame render allocates zero DataViews", () => {
    counters.dataViews = 0;
    for (let i = 0; i < 20; i++) { gfx.renderNow(NAME); }
    eq(counters.dataViews, 0, "DataView allocations across 20 drawFrame calls");
  });
}

// F19 — the colour cache is bounded (512 distinct colours resets it).
{
  reset();
  const { mod } = attach(NAME, { gfx: "canvas2d" });
  check("F19", "600 distinct fill colours replay without throwing", () => {
    const ops = [];
    for (let i = 0; i < 600; i++) { ops.push(fill(0, 0, 4, 4, i & 255, (i >> 2) & 255, (i >> 4) & 255, 255)); }
    const frame = wdl(ops);
    write(mod, 4096, frame);
    eq(gfx.flush(mod, 4096, frame.length), 1, "flush return");
    drainRaf();
    eq(gfx.stats(NAME).primitives, 600, "primitives replayed");
  });
}

// F18 — SVG export: OP_TEXT must not truncate the stream; SVG is lazy on PNG.
{
  reset();
  const { mod } = attach(NAME, { gfx: "canvas2d" });

  check("F18", "buildSVG renders OP_TEXT + a trailing OP_FILL without truncating", () => {
    const label = "a<b&c";
    const frame = wdl([text(4, 8, 16, 0, 0, 0, 0, 255, label), fill(20, 20, 40, 40, 0, 128, 255, 255)]);
    write(mod, 4096, frame);
    eq(gfx.surfaceExport(0, 2, 320, 200), 1, "surfaceExport armed");
    eq(gfx.flush(mod, 4096, frame.length), 1, "flush return");
    const record = win.__webuiSurfaceExport;
    assert(record && typeof record.svg === "string", "window.__webuiSurfaceExport.svg missing");
    assert(record.svg.indexOf("<text") >= 0, `no <text> element in ${record.svg.slice(0, 120)}`);
    assert(record.svg.indexOf("a&lt;b&amp;c") >= 0, "text was not escaped");
    assert(record.svg.indexOf("<rect") >= 0, "the trailing OP_FILL was dropped");
    eq(record.width, 320, "export width");
    eq(record.height, 200, "export height");
  });

  await acheck("F18", "PNG export does not build the SVG (one decode, not two)", async () => {
    reset();
    const { mod: m2 } = attach(NAME, { gfx: "canvas2d" });
    bitmapSizes.length = 0;
    const frame = wdl([text(4, 8, 16, 0, 0, 0, 0, 255, "hello"), fill(20, 20, 40, 40, 0, 128, 255, 255)]);
    write(m2, 4096, frame);
    eq(gfx.surfaceExport(7, 0, 64, 64), 1, "surfaceExport armed");
    counters.decodes = 0;
    eq(gfx.flush(m2, 4096, frame.length), 1, "flush return");
    await tick();
    await tick();
    const file = m2.events.filter((event) => event.channel === CH_FILE);
    eq(file.length, 1, "CH_FILE reply frames");
    const reply = file[0].bytes;
    eq((reply[0] << 24) | (reply[1] << 16) | (reply[2] << 8) | reply[3], 7, "reply request id");
    eq(counters.decodes, 1, "TextDecoder.decode calls (replay only; buildSVG must not run)");
  });
}

// F18 — VRAM: shaders, glWhite, and per-image textures must be freed.
{
  reset();
  const { canvas } = attach(NAME, { gfx: "webgl2" });

  check("F18", "makeGL deletes both shaders after a successful link", () => {
    const gl = canvas.getContext("webgl2");
    eq(gl.calls.filter((c) => c[0] === "deleteShader").length, 2, "deleteShader calls");
  });

  reset();
  const failing = attach(NAME, { gfx: "webgl2", linkFails: true });

  check("F18", "makeGL deletes both shaders on link failure too", () => {
    const gl = failing.canvas.getContext("webgl2");
    eq(gl.calls.filter((c) => c[0] === "deleteShader").length, 2, "deleteShader calls on failure");
    eq(gl.calls.filter((c) => c[0] === "deleteProgram").length, 1, "deleteProgram calls on failure");
    eq(gfx.glInfo(NAME).fallback, "context-unavailable", "fallback reason");
  });

  reset();
  const live = attach(NAME, { gfx: "webgl2" });
  const gl = live.canvas.getContext("webgl2");

  check("F18", "releaseGL deletes the white texture", () => {
    assert(gl.calls.some((c) => c[0] === "createTexture"), "no GL texture was created");
    const white = gl.calls.filter((c) => c[0] === "createTexture")[0][1];
    gfx.detachAll();
    assert(gl.calls.some((c) => c[0] === "deleteTexture" && c[1] === white), "the white texture was not deleted on release");
  });
}

// F18 — texture bookkeeping through the exported observers.
{
  reset();
  bitmapSizes.length = 0;
  bitmapSizes.push({ width: 2, height: 2 });
  const { mod } = attach(NAME, { gfx: "canvas2d" });

  check("F18", "glInfo reports textureBytes", () => {
    attach("gl", { gfx: "webgl2" });
    const info = gfx.glInfo("gl");
    assert(info && typeof info.textureBytes === "number", "glInfo().textureBytes is not a number");
    eq(info.textureBytes, 0, "initial texture bytes");
  });

  await acheck("F18", "releaseHandle(2, id) drops the matching glTextures entry", async () => {
    reset();
    bitmapSizes.length = 0;
    bitmapSizes.push({ width: 2, height: 2 });
    const target = attach("gl", { gfx: "webgl2" });
    const gl = target.canvas.getContext("webgl2");
    eq(prime(target), 1, "primed activeModule");
    const png = new Uint8Array([0x89, 0x50, 0x4E, 0x47]);
    write(target.mod, 4096, png);
    eq(gfx.imageDecode(1, 4096, png.length), 1, "imageDecode accepted");
    await tick();
    eq(gfx.bitmapStats().count, 1, "decoded bitmaps");
    const id = imageHandle(target.mod, 1);
    const frame = wgl2([glImage(1, id), glBatch(1, 1, 1)]);
    write(target.mod, 8192, frame);
    eq(gfx.flush(target.mod, 8192, frame.length), 1, "WGL2 frame accepted");
    drainRaf();
    eq(gfx.glInfo("gl").textureBytes, 16, "texture bytes after the textured batch");
    assert(gl.calls.some((c) => c[0] === "uniform2f" && c[1] === "uTexSize" && c[2] === 2 && c[3] === 2), "uTexSize was not set from the scalars");
    const created = gl.calls.filter((c) => c[0] === "createTexture").length;
    eq(gfx.flush(target.mod, 8192, frame.length), 1, "second flush accepted");
    drainRaf();
    eq(gl.calls.filter((c) => c[0] === "createTexture").length, created, "the texture was re-created instead of reused");
    const textureId = gl.calls.filter((c) => c[0] === "createTexture")[created - 1][1];
    eq(gfx.releaseHandle(2, id), 1, "releaseHandle return");
    eq(gfx.glInfo("gl").textureBytes, 0, "texture bytes after release");
    assert(gl.calls.some((c) => c[0] === "deleteTexture" && c[1] === textureId), "the per-image texture was not deleted");
    eq(gfx.bitmapStats().count, 0, "decoded bitmaps after release");
  });

  await acheck("F18", "evictImages drops the GL texture of the evicted bitmap", async () => {
    reset();
    bitmapSizes.length = 0;
    bitmapSizes.push({ width: 2, height: 2 });
    const target = attach("gl", { gfx: "webgl2" });
    const gl = target.canvas.getContext("webgl2");
    eq(prime(target), 1, "primed activeModule");
    const png = new Uint8Array([0x89, 0x50, 0x4E, 0x47]);
    write(target.mod, 4096, png);
    eq(gfx.imageDecode(1, 4096, png.length), 1, "first imageDecode");
    await tick();
    const id = imageHandle(target.mod, 1);
    const frame = wgl2([glImage(1, id), glBatch(1, 1, 1)]);
    write(target.mod, 8192, frame);
    eq(gfx.flush(target.mod, 8192, frame.length), 1, "WGL2 frame accepted");
    drainRaf();
    eq(gfx.glInfo("gl").textureBytes, 16, "texture bytes before eviction");
    const textureId = gl.calls.filter((c) => c[0] === "createTexture").pop()[1];
    bitmapSizes.push({ width: 4096, height: 4096 });
    eq(gfx.imageDecode(2, 4096, png.length), 1, "oversized imageDecode");
    await tick();
    eq(gfx.glInfo("gl").textureBytes, 0, "texture bytes after eviction");
    assert(gl.calls.some((c) => c[0] === "deleteTexture" && c[1] === textureId), "the evicted bitmap's texture survived");
  });
}

// F18 — visibilitychange evicts every live GL texture.
{
  reset();
  bitmapSizes.length = 0;
  bitmapSizes.push({ width: 2, height: 2 });

  await acheck("F18", "visibilitychange (hidden) empties glTextures", async () => {
    const target = attach("gl", { gfx: "webgl2" });
    const gl = target.canvas.getContext("webgl2");
    eq(prime(target), 1, "primed activeModule");
    const png = new Uint8Array([0x89, 0x50, 0x4E, 0x47]);
    write(target.mod, 4096, png);
    eq(gfx.imageDecode(1, 4096, png.length), 1, "imageDecode");
    await tick();
    const id = imageHandle(target.mod, 1);
    const frame = wgl2([glImage(1, id), glBatch(1, 1, 1)]);
    write(target.mod, 8192, frame);
    eq(gfx.flush(target.mod, 8192, frame.length), 1, "WGL2 frame accepted");
    drainRaf();
    eq(gfx.glInfo("gl").textureBytes, 16, "texture bytes before hiding");
    doc.hidden = true;
    doc.dispatch("visibilitychange");
    eq(gfx.glInfo("gl").textureBytes, 0, "texture bytes after hiding");
    eq(gl.calls.filter((c) => c[0] === "deleteTexture").length >= 1, true, "no texture was deleted");
    doc.hidden = false;
    doc.dispatch("visibilitychange");
    eq(gfx.glInfo("gl").textureBytes, 0, "a visible document does not restore textures");
  });
}

// F18 — constrained-tier DPR cap.
{
  reset();
  doc.perfTier = "constrained";
  win.devicePixelRatio = 3;
  const { canvas, mod } = attach(NAME, { gfx: "canvas2d", clientWidth: 300, clientHeight: 150 });

  check("F18", 'data-perf-tier="constrained" caps dpr 3 -> 2', () => {
    eq(canvas.width, 600, "canvas backing width");
    eq(canvas.height, 300, "canvas backing height");
    const frames = mod.events.filter((event) => event.channel === CH_RESIZE);
    eq(frames.length, 1, "CH_RESIZE frames");
    const view = new RawDataView(frames[0].bytes.buffer, frames[0].bytes.byteOffset, frames[0].bytes.byteLength);
    eq(view.getUint32(0, false), 300, "resize frame css width");
    eq(view.getFloat32(8, false), 2, "resize frame dpr");
  });

  check("F18", "an unconstrained tier keeps dpr 3", () => {
    reset();
    doc.perfTier = null;
    win.devicePixelRatio = 3;
    const plain = attach("plain", { gfx: "canvas2d", clientWidth: 300, clientHeight: 150 });
    eq(plain.canvas.width, 900, "canvas backing width");
    const frames = plain.mod.events.filter((event) => event.channel === CH_RESIZE);
    const view = new RawDataView(frames[0].bytes.buffer, frames[0].bytes.byteOffset, frames[0].bytes.byteLength);
    eq(view.getFloat32(8, false), 3, "resize frame dpr");
  });
}

}

// ------------------------------------------------------------------- summary
await main();
reset();
const total = passed + failures.length;
if (failures.length) {
  console.log(`\nFAIL ${failures.length}/${total} assertions`);
  for (const failure of failures) { console.log(`  - ${failure}`); }
  process.exit(1);
}
console.log(`\nPASS ${passed}/${total} assertions — surface decoder conformance`);
