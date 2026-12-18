#!/usr/bin/env node
// designer/wasm-kernel-probe.mjs — the D6 gate.
//
// Drives the real modular engine (designer/assets/engine/core/*.js joined as
// /ui/webui-engine.js, plus the islands client shard assembled from
// designer/assets/engine/features/islands.js) in headless Chromium against two
// synthetic wasm artifacts built in this file:
//
//   1. `probe-island` — the ordinary interactive-island wire (the five widget
//      exports + `webui_dispatch_event`). Its frame carries an `<input>`, a
//      count and two `data-island-action` buttons. The probe types into the
//      input, re-renders the region ten times through the local action path,
//      and asserts focus, caret and value survive every patch — the D1 morph
//      machinery now backs `islandPatch`.
//
//   2. `probe-kernel` — a capability-bearing kernel: `webui_boot`,
//      `webui_frame`, `webui_event`, `webui_pump`, `webui_alloc`, `webui_free`,
//      `webui_alloc_table`. It imports `webui_core.now_ms`,
//      `webui_core.dom_apply` and `webui_dom.apply_ops`. It deliberately omits
//      `webui_frame_ptr`, so the engine must resolve each frame through the
//      allocation table — the D5 kernel ABI's own frame locator. At `_start` it
//      applies two BinaryDOMOp streams (one valid, one hostile) and records the
//      host's applied/refused counts. Each frame it renders a pending/resolved
//      state word from a host-clock continuation drained by `webui_pump()`; a
//      `T` event arms a one-shot `unreachable`, which the engine must recover
//      from by re-instantiating and continuing rAF.
//
// BinaryDOMOp wire format (little-endian):
//   u8  version = 1
//   u16 opCount
//   per op: u8 opcode, u16 idLen + id, then the payload:
//     1 replace    u32 htmlLen + html
//     2 append     u32 htmlLen + html, u16 beforeLen (0xffff = none) + before
//     3 text       u32 textLen + text
//     4 morph      u32 htmlLen + html
//     5 setAttr    u16 nameLen + name, u32 valueLen + value
//     6 removeAttr u16 nameLen + name
//     7 setStyle   u16 nameLen + name, u32 valueLen + value
//     8 toggleClass u16 nameLen + name, u8 force (0 remove, 1 add, 2 toggle)
//     9 setProp    u16 nameLen + name, u32 valueLen + value
//    10 reorder    u16 count, count x (u16 idLen + id)
//    11 remove     (no payload)
// The op vocabulary is `FragmentOp` v2 and every op goes through the engine's
// existing surgical functions, so the sanitizer rules (`on*`, `srcdoc`, unsafe
// urls, the `setProp` allow-list) are the same ones a websocket patch obeys.
//
// Usage: node designer/wasm-kernel-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const CORE_DIR = join(ROOT, "designer/assets/engine/core");
const FEATURE_DIR = join(ROOT, "designer/assets/engine/features");
// the served engine is the lexicographic join of the modular core partials.
const ENGINE = readdirSync(CORE_DIR)
  .filter((f) => f.endsWith(".js"))
  .sort()
  .map((f) => readFileSync(join(CORE_DIR, f), "utf8"))
  .join("\n");

// one client shard for the features this fixture page declares: each feature
// module body (after its single `// attrs:` line) in the WebUITool envelope,
// then the installer the engine invokes at boot. the content address is the
// first 8 hex of sha256 over the shard bytes, as ClientAssets mints it.
function assembleShard(keys) {
  const fragments = keys.map((key) => {
    const source = readFileSync(join(FEATURE_DIR, `${key}.js`), "utf8");
    const body = source.slice(source.indexOf("\n") + 1);
    return `window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\nwindow.WebUIEngineExtModules["${key}"]=function(host){\n${body}\n};\n`;
  });
  const installs = keys
    .map((key) => `if(window.WebUIEngineExtModules["${key}"]){stops.push(window.WebUIEngineExtModules["${key}"](host));}`)
    .join("\n");
  const installer = `window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n${installs}\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]==="function"){stops[i]();}}};}};`;
  return { js: fragments.concat(installer).join("\n") };
}
const SHARD = assembleShard(["islands"]);
const SHARD_TAG = createHash("sha256").update(SHARD.js).digest("hex").slice(0, 8);
const SHARD_URL = `/__assets/client.${SHARD_TAG}.js`;


let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`  PASS ${name}${detail ? " — " + detail : ""}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

// MARK: - a minimal wasm encoder
//
// Only the sections and instructions the two probe artifacts need. Every
// function body is written as an explicit instruction list so the bytes are
// reviewable here rather than hidden in a blob.

function uleb(n) {
  const out = [];
  n >>>= 0;
  do {
    let byte = n & 0x7f;
    n >>>= 7;
    if (n) byte |= 0x80;
    out.push(byte);
  } while (n);
  return out;
}

function sleb(n) {
  const out = [];
  n |= 0;
  for (;;) {
    const byte = n & 0x7f;
    n >>= 7;
    if ((n === 0 && (byte & 0x40) === 0) || (n === -1 && (byte & 0x40) !== 0)) {
      out.push(byte);
      return out;
    }
    out.push(byte | 0x80);
  }
}

function cat(...chunks) {
  const out = [];
  for (const chunk of chunks) {
    if (chunk instanceof Uint8Array) out.push(...chunk);
    else if (Array.isArray(chunk)) out.push(...chunk);
    else out.push(chunk);
  }
  return Uint8Array.from(out);
}

function utf8(text) {
  return new TextEncoder().encode(text);
}

function name(text) {
  const bytes = utf8(text);
  return cat(uleb(bytes.length), bytes);
}

function section(id, payload) {
  return cat([id], uleb(payload.length), payload);
}

function functype(params, results) {
  return cat([0x60], uleb(params.length), params, uleb(results.length), results);
}

const I32 = 0x7f;

const op = {
  i32Const: (n) => cat([0x41], sleb(n)),
  localGet: (i) => cat([0x20], uleb(i)),
  localSet: (i) => cat([0x21], uleb(i)),
  globalGet: (i) => cat([0x23], uleb(i)),
  globalSet: (i) => cat([0x24], uleb(i)),
  add: [0x6a],
  sub: [0x6b],
  and: [0x71],
  eq: [0x46],
  ne: [0x47],
  ltS: [0x48],
  gtS: [0x4a],
  geS: [0x4e],
  remU: [0x70],
  load8u: [0x2d, 0x00, 0x00],
  store8: [0x3a, 0x00, 0x00],
  call: (i) => cat([0x10], uleb(i)),
  ifEmpty: [0x04, 0x40],
  elseEmpty: [0x05],
  end: [0x0b],
  block: [0x02, 0x40],
  loop: [0x03, 0x40],
  br: (depth) => cat([0x0c], uleb(depth)),
  brIf: (depth) => cat([0x0d], uleb(depth)),
  ret: [0x0f],
  unreachable: [0x00],
  drop: [0x1a],
  select: [0x1b],
  memoryGrow: [0x40, 0x00],
};

function body(locals, instrs) {
  return cat(uleb(locals.length), ...locals.map((group) => cat(uleb(group.count), [group.type])), instrs, [0x0b]);
}

function buildModule(spec) {
  const sections = [];
  sections.push(section(1, cat(uleb(spec.types.length), ...spec.types)));
  if (spec.imports.length) {
    sections.push(section(2, cat(uleb(spec.imports.length), ...spec.imports.map((entry) =>
      cat(name(entry.module), name(entry.field), [0x00], uleb(entry.type))))));
  }
  sections.push(section(3, cat(uleb(spec.functions.length), ...spec.functions.map((fn) => uleb(fn.type)))));
  sections.push(section(5, cat(uleb(1), [spec.memory.max ? 0x01 : 0x00], uleb(spec.memory.min), spec.memory.max ? uleb(spec.memory.max) : [])));
  sections.push(section(6, cat(uleb(spec.globals.length), ...spec.globals.map((global) =>
    cat([I32, global.mutable ? 0x01 : 0x00], op.i32Const(global.init), [0x0b])))));
  sections.push(section(7, cat(uleb(spec.exports.length), ...spec.exports.map((entry) =>
    cat(name(entry.name), [entry.kind], uleb(entry.index))))));
  sections.push(section(10, cat(uleb(spec.functions.length), ...spec.functions.map((fn) =>
    cat(uleb(fn.body.length), fn.body)))));
  if (spec.data.length) {
    sections.push(section(11, cat(uleb(spec.data.length), ...spec.data.map((segment) =>
      cat([0x00], op.i32Const(segment.offset), [0x0b], uleb(segment.bytes.length), segment.bytes)))));
  }
  return cat([0x00, 0x61, 0x73, 0x6d], [0x01, 0x00, 0x00, 0x00], ...sections);
}

// MARK: - the interactive island artifact

const ISLAND_PREFIX = '<div class="probe-island"><input id="probe-input" type="text" autocomplete="off"><span id="probe-count">';
const ISLAND_SUFFIX = '</span><div id="probe-scroll" style="height:20px;overflow:auto"><div style="height:200px">scroll</div></div><div id="probe-edit" contenteditable="true">edit me</div><button type="button" data-island-action="probe~inc" id="probe-inc">+1</button><button type="button" data-island-action="probe~trap" id="probe-island-trap">trap</button></div>';
const ISLAND_INPUT = 1024;
const ISLAND_FRAME = 131072;
const ISLAND_PREFIX_PTR = 196608;
const ISLAND_SUFFIX_PTR = 197632;

function buildIslandModule() {
  const prefixBytes = utf8(ISLAND_PREFIX);
  const suffixBytes = utf8(ISLAND_SUFFIX);

  // 0: copy(dst, src, len)
  const copy = body([{ count: 1, type: I32 }], cat(
    op.i32Const(0), op.localSet(3),
    op.block,
      op.loop,
        op.localGet(3), op.localGet(2), op.geS, op.brIf(1),
        op.localGet(0), op.localGet(3), op.add,
        op.localGet(1), op.localGet(3), op.add, op.load8u,
        op.store8,
        op.localGet(3), op.i32Const(1), op.add, op.localSet(3),
        op.br(0),
      op.end,
    op.end,
  ));

  // 5: write_frame()
  // the one-shot trap arms here, so both the render door and the dispatch door
  // hit the same `unreachable`.
  const writeFrame = body([], cat(
    op.globalGet(1), op.i32Const(0), op.ne, op.ifEmpty,
      op.i32Const(0), op.globalSet(1), op.unreachable,
    op.end,
    op.i32Const(ISLAND_FRAME), op.i32Const(ISLAND_PREFIX_PTR), op.i32Const(prefixBytes.length), op.call(4),
    op.i32Const(ISLAND_FRAME + prefixBytes.length), op.i32Const(0x30), op.globalGet(0), op.i32Const(10), op.remU, op.add, op.store8,
    op.i32Const(ISLAND_FRAME + prefixBytes.length + 1), op.i32Const(ISLAND_SUFFIX_PTR), op.i32Const(suffixBytes.length), op.call(4),
    op.i32Const(prefixBytes.length + 1 + suffixBytes.length), op.globalSet(2),
  ));

  // 6: render_region(ptr, len) -> i32
  const renderRegion = body([], cat(
    op.call(5),
    op.i32Const(ISLAND_FRAME),
  ));

  // 7: dispatch_event(ptr, len) -> i32
  // scans the json payload for '~', reads the following byte ('i' or 't'),
  // increments the count or arms the one-shot trap, then re-renders.
  const dispatchEvent = body([{ count: 3, type: I32 }], cat(
    op.localGet(1), op.i32Const(0), op.gtS, op.ifEmpty,
      op.i32Const(0), op.localSet(2),
      op.i32Const(0), op.localSet(3),
      op.block,
        op.loop,
          op.localGet(2), op.localGet(1), op.geS, op.brIf(1),
          op.localGet(0), op.localGet(2), op.add, op.load8u, op.localSet(4),
          op.localGet(4), op.i32Const(0x7e), op.eq, op.ifEmpty,
            op.localGet(2), op.i32Const(1), op.add, op.localGet(1), op.ltS, op.ifEmpty,
              op.localGet(0), op.localGet(2), op.add, op.i32Const(1), op.add, op.load8u, op.localSet(3),
            op.end,
            op.br(2),
          op.end,
          op.localGet(2), op.i32Const(1), op.add, op.localSet(2),
          op.br(0),
        op.end,
      op.end,
      op.localGet(3), op.i32Const(0x74), op.eq, op.ifEmpty,
        op.i32Const(1), op.globalSet(1),
      op.end,
      op.localGet(3), op.i32Const(0x69), op.eq, op.ifEmpty,
        op.globalGet(0), op.i32Const(1), op.add, op.globalSet(0),
        op.globalGet(0), op.i32Const(10), op.geS, op.ifEmpty,
          op.globalGet(0), op.i32Const(10), op.sub, op.globalSet(0),
        op.end,
      op.end,
    op.end,
    op.call(5),
    op.i32Const(ISLAND_FRAME),
  ));

  return buildModule({
    types: [
      functype([], [I32]),            // t0
      functype([I32, I32], [I32]),    // t1
      functype([I32, I32, I32], []),  // t2
      functype([], []),               // t3
    ],
    imports: [],
    functions: [
      { type: 0, body: body([], op.i32Const(ISLAND_INPUT)) },        // 0 input_ptr
      { type: 0, body: body([], op.i32Const(ISLAND_FRAME)) },        // 1 frame_ptr
      { type: 0, body: body([], op.globalGet(2)) },                  // 2 frame_len
      { type: 3, body: body([], cat()) },                            // 3 _start
      { type: 2, body: copy },                                       // 4 copy
      { type: 3, body: writeFrame },                                 // 5 write_frame
      { type: 1, body: renderRegion },                               // 6 render_region
      { type: 1, body: dispatchEvent },                              // 7 dispatch_event
    ],
    memory: { min: 4, max: 1024 },
    globals: [
      { mutable: true, init: 0 },   // 0 count
      { mutable: true, init: 0 },   // 1 trapNext
      { mutable: true, init: 0 },   // 2 frameLen
    ],
    exports: [
      { name: "memory", kind: 0x02, index: 0 },
      { name: "_start", kind: 0x00, index: 3 },
      { name: "webui_input_ptr", kind: 0x00, index: 0 },
      { name: "webui_frame_ptr", kind: 0x00, index: 1 },
      { name: "webui_frame_len", kind: 0x00, index: 2 },
      { name: "webui_render_region", kind: 0x00, index: 6 },
      { name: "webui_dispatch_event", kind: 0x00, index: 7 },
    ],
    data: [
      { offset: ISLAND_PREFIX_PTR, bytes: prefixBytes },
      { offset: ISLAND_SUFFIX_PTR, bytes: suffixBytes },
    ],
  });
}

// MARK: - BinaryDOMOp encoder

function encodeOps(ops) {
  const parts = [1];
  parts.push(...uleb16(ops.length));
  for (const entry of ops) {
    parts.push(entry.code);
    pushStr16(parts, entry.id);
    if (entry.code === 1 || entry.code === 2 || entry.code === 4) {
      pushStr32(parts, entry.html);
      if (entry.code === 2) {
        if (entry.before == null) parts.push(...uleb16(0xffff));
        else pushStr16(parts, entry.before);
      }
    } else if (entry.code === 3) {
      pushStr32(parts, entry.text);
    } else if (entry.code === 5 || entry.code === 7 || entry.code === 9) {
      pushStr16(parts, entry.name);
      pushStr32(parts, entry.value);
    } else if (entry.code === 6) {
      pushStr16(parts, entry.name);
    } else if (entry.code === 8) {
      pushStr16(parts, entry.name);
      parts.push(entry.force == null ? 2 : entry.force ? 1 : 0);
    } else if (entry.code === 10) {
      parts.push(...uleb16(entry.order.length));
      for (const id of entry.order) pushStr16(parts, id);
    }
  }
  return Uint8Array.from(parts);
}

function uleb16(n) {
  return [n & 0xff, (n >>> 8) & 0xff];
}

function uleb32(n) {
  return [n & 0xff, (n >>> 8) & 0xff, (n >>> 16) & 0xff, (n >>> 24) & 0xff];
}

function pushStr16(parts, text) {
  const bytes = utf8(text);
  parts.push(...uleb16(bytes.length), ...bytes);
}

function pushStr32(parts, text) {
  const bytes = utf8(text);
  parts.push(...uleb32(bytes.length), ...bytes);
}

// MARK: - the capability kernel artifact

const K_PREFIX = '<div class="probe-kernel"><input id="kernel-input" type="text" autocomplete="off"><span id="kernel-state">';
const K_PENDING = "pending";
const K_RESOLVED = "resolved";
const K_SUFFIX_PRE = '</span> <span id="kernel-frame">';
const K_SUFFIX_POST = '</span><button type="button" data-island-action="T" id="kernel-trap">trap</button></div>';
const K_PREFIX_PTR = 1024;
const K_PENDING_PTR = 2048;
const K_RESOLVED_PTR = 2100;
const K_SUFFIX_PRE_PTR = 2200;
const K_SUFFIX_POST_PTR = 2300;
const K_OPS_PTR = 3000;
const K_BAD_PTR = 3600;
const K_FRAME = 16384;
const K_TABLE = 65536;

const GOOD_OPS = encodeOps([
  { code: 5, id: "probe-target", name: "data-binary", value: "applied" },
  { code: 8, id: "probe-target", name: "binary-ok", force: 1 },
  { code: 7, id: "probe-target", name: "outline-color", value: "rgb(10, 20, 30)" },
  { code: 3, id: "probe-text", text: "binary text" },
  { code: 4, id: "probe-morph", html: '<div id="probe-morph"><span id="probe-morph-child">morphed</span></div>' },
  { code: 9, id: "probe-prop", name: "textContent", value: "prop text" },
  { code: 10, id: "probe-order", order: ["probe-order-b", "probe-order-a"] },
  { code: 2, id: "probe-append", html: '<span id="probe-appended">appended</span>', before: null },
  { code: 11, id: "probe-remove" },
]);

const BAD_OPS = encodeOps([
  { code: 5, id: "probe-target", name: "onclick", value: "alert(1)" },
  { code: 5, id: "probe-target", name: "href", value: "javascript:alert(1)" },
  { code: 9, id: "probe-target", name: "innerHTML", value: "<script>alert(1)</script>" },
  { code: 7, id: "probe-target", name: "background-image", value: "url(javascript:alert(1))" },
]);

function buildKernelModule() {
  const prefixBytes = utf8(K_PREFIX);
  const pendingBytes = utf8(K_PENDING);
  const resolvedBytes = utf8(K_RESOLVED);
  const suffixPreBytes = utf8(K_SUFFIX_PRE);
  const suffixPostBytes = utf8(K_SUFFIX_POST);

  // 12: copy(dst, src, len)
  const copy = body([{ count: 1, type: I32 }], cat(
    op.i32Const(0), op.localSet(3),
    op.block,
      op.loop,
        op.localGet(3), op.localGet(2), op.geS, op.brIf(1),
        op.localGet(0), op.localGet(3), op.add,
        op.localGet(1), op.localGet(3), op.add, op.load8u,
        op.store8,
        op.localGet(3), op.i32Const(1), op.add, op.localSet(3),
        op.br(0),
      op.end,
    op.end,
  ));

  // 13: write_frame()
  const writeFrame = body([], cat(
    op.i32Const(K_FRAME), op.i32Const(K_PREFIX_PTR), op.i32Const(prefixBytes.length), op.call(12),
    op.i32Const(K_FRAME + prefixBytes.length),
    op.i32Const(K_RESOLVED_PTR), op.i32Const(K_PENDING_PTR), op.globalGet(1), op.select,
    op.i32Const(resolvedBytes.length), op.i32Const(pendingBytes.length), op.globalGet(1), op.select,
    op.call(12),
    op.i32Const(K_FRAME + prefixBytes.length),
    op.i32Const(resolvedBytes.length), op.i32Const(pendingBytes.length), op.globalGet(1), op.select, op.add,
    op.i32Const(K_SUFFIX_PRE_PTR), op.i32Const(suffixPreBytes.length), op.call(12),
    op.i32Const(K_FRAME + prefixBytes.length),
    op.i32Const(resolvedBytes.length), op.i32Const(pendingBytes.length), op.globalGet(1), op.select, op.add,
    op.i32Const(suffixPreBytes.length), op.add,
    op.i32Const(0x30), op.globalGet(2), op.i32Const(10), op.remU, op.add, op.store8,
    op.i32Const(K_FRAME + prefixBytes.length),
    op.i32Const(resolvedBytes.length), op.i32Const(pendingBytes.length), op.globalGet(1), op.select, op.add,
    op.i32Const(suffixPreBytes.length + 1), op.add,
    op.i32Const(K_SUFFIX_POST_PTR), op.i32Const(suffixPostBytes.length), op.call(12),
    op.i32Const(prefixBytes.length),
    op.i32Const(resolvedBytes.length), op.i32Const(pendingBytes.length), op.globalGet(1), op.select, op.add,
    op.i32Const(suffixPreBytes.length + 1 + suffixPostBytes.length), op.add,
    op.globalSet(5),
  ));

  // 3: webui_boot() -> 1
  const boot = body([], op.i32Const(1));

  // 4: webui_frame(tick) -> i32
  // the resolved flag is owned by `webui_pump`: a frame never flips it, so the
  // state word can only move to "resolved" through the pump door.
  const frame = body([], cat(
    op.globalGet(3), op.i32Const(0), op.ne, op.ifEmpty,
      op.i32Const(0), op.globalSet(3), op.unreachable,
    op.end,
    op.globalGet(2), op.i32Const(1), op.add, op.globalSet(2),
    op.call(13),
    op.globalGet(5),
  ));

  // 5: webui_pump() -> i32
  const pump = body([], cat(
    op.globalGet(1), op.i32Const(0), op.eq, op.ifEmpty,
      op.call(0), op.globalGet(0), op.sub, op.i32Const(40), op.geS, op.ifEmpty,
        op.i32Const(1), op.globalSet(1),
        op.i32Const(1), op.ret,
      op.end,
    op.end,
    op.i32Const(0),
  ));

  // 6: webui_event(ptr, len) -> i32
  const event = body([{ count: 1, type: I32 }], cat(
    op.localGet(1), op.i32Const(0), op.gtS, op.ifEmpty,
      op.localGet(0), op.load8u, op.localSet(2),
      op.localGet(2), op.i32Const(0x54), op.eq, op.ifEmpty,
        op.i32Const(1), op.globalSet(3),
      op.end,
      op.localGet(2), op.i32Const(0x47), op.eq, op.ifEmpty,
        op.i32Const(96), op.memoryGrow, op.drop,
      op.end,
      op.localGet(2), op.i32Const(0x58), op.eq, op.ifEmpty,
        op.i32Const(2000), op.memoryGrow, op.drop,
      op.end,
    op.end,
    op.i32Const(0),
  ));

  // 7: webui_alloc(len) -> i32
  const alloc = body([{ count: 1, type: I32 }], cat(
    op.globalGet(4), op.localSet(1),
    op.globalGet(4), op.localGet(0), op.i32Const(7), op.add, op.i32Const(-8), op.and, op.add, op.globalSet(4),
    op.localGet(1),
  ));

  // 8: webui_free(ptr)
  const free = body([], cat());

  // 9: webui_alloc_table() -> i32
  const allocTable = body([], op.i32Const(K_TABLE));

  // 10: webui_frame_ptr() -> i32
  const framePtr = body([], op.i32Const(K_FRAME));

  // 11: _start()
  const start = body([], cat(
    op.call(0), op.globalSet(0),
    op.i32Const(K_OPS_PTR), op.i32Const(GOOD_OPS.length), op.call(1), op.globalSet(6),
    op.i32Const(K_BAD_PTR), op.i32Const(BAD_OPS.length), op.call(2), op.globalSet(7),
    op.call(13),
  ));

  const tableBytes = cat(uleb32(1), uleb32(K_FRAME), uleb32(65536));

  return buildModule({
    types: [
      functype([], [I32]),            // t0
      functype([I32], [I32]),         // t1
      functype([I32, I32], [I32]),    // t2
      functype([I32], []),            // t3
      functype([], []),               // t4
      functype([I32, I32, I32], []),  // t5
    ],
    imports: [
      { module: "webui_core", field: "now_ms", type: 0 },
      { module: "webui_core", field: "dom_apply", type: 2 },
      { module: "webui_dom", field: "apply_ops", type: 2 },
    ],
    functions: [
      { type: 0, body: boot },          // 3
      { type: 1, body: frame },         // 4
      { type: 0, body: pump },          // 5
      { type: 2, body: event },         // 6
      { type: 1, body: alloc },         // 7
      { type: 3, body: free },          // 8
      { type: 0, body: allocTable },    // 9
      { type: 0, body: framePtr },      // 10
      { type: 4, body: start },         // 11
      { type: 5, body: copy },          // 12
      { type: 4, body: writeFrame },    // 13
    ],
    memory: { min: 2, max: 4096 },
    globals: [
      { mutable: true, init: 0 },    // 0 bootMs
      { mutable: true, init: 0 },    // 1 resolved
      { mutable: true, init: 0 },    // 2 frameCount
      { mutable: true, init: 0 },    // 3 trapNext
      { mutable: true, init: 8192 }, // 4 heap
      { mutable: true, init: 0 },    // 5 frameLen
      { mutable: true, init: 0 },    // 6 domGood
      { mutable: true, init: 0 },    // 7 domBad
    ],
    exports: [
      { name: "memory", kind: 0x02, index: 0 },
      { name: "_start", kind: 0x00, index: 11 },
      { name: "webui_boot", kind: 0x00, index: 3 },
      { name: "webui_frame", kind: 0x00, index: 4 },
      { name: "webui_event", kind: 0x00, index: 6 },
      { name: "webui_pump", kind: 0x00, index: 5 },
      { name: "webui_alloc", kind: 0x00, index: 7 },
      { name: "webui_free", kind: 0x00, index: 8 },
      { name: "webui_alloc_table", kind: 0x00, index: 9 },
    ],
    data: [
      { offset: K_PREFIX_PTR, bytes: prefixBytes },
      { offset: K_PENDING_PTR, bytes: pendingBytes },
      { offset: K_RESOLVED_PTR, bytes: resolvedBytes },
      { offset: K_SUFFIX_PRE_PTR, bytes: suffixPreBytes },
      { offset: K_SUFFIX_POST_PTR, bytes: suffixPostBytes },
      { offset: K_OPS_PTR, bytes: GOOD_OPS },
      { offset: K_BAD_PTR, bytes: BAD_OPS },
      { offset: K_TABLE, bytes: tableBytes },
    ],
  });
}

const islandBytes = buildIslandModule();
const kernelBytes = buildKernelModule();

for (const [label, bytes] of [["probe-island", islandBytes], ["probe-kernel", kernelBytes]]) {
  if (!WebAssembly.validate(bytes)) {
    console.log(`  FAIL ${label} module bytes do not validate`);
    process.exit(1);
  }
}

// MARK: - a page that mounts both artifacts

function pageHTML(port) {
  const config = {
    wsUrl: `ws://127.0.0.1:${port}/ws`,
    logLevel: "warn",
    capabilities: ["probe-island", "probe-kernel"],
    islandURLs: {
      "probe-island": "/__assets/webui-probe-island.wasm",
      "probe-kernel": "/__assets/webui-probe-kernel.wasm",
    },
  };
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<script src="${SHARD_URL}" data-webui-client></script>
<meta name="webui-config" content='${JSON.stringify(config)}'>
<title>wasm kernel probe</title>
</head>
<body>
<div id="probe-target" class="probe-target">target</div>
<div id="probe-text">original</div>
<div id="probe-morph"><span id="probe-morph-child">original</span></div>
<div id="probe-prop">original</div>
<div id="probe-order"><span id="probe-order-a">a</span><span id="probe-order-b">b</span></div>
<div id="probe-append"></div>
<div id="probe-remove">remove me</div>
<div id="probe-island" data-webui-island="probe-island" data-webui-args='{}'></div>
<div id="kernel-region" data-webui-island="probe-kernel" data-webui-args='{}'></div>
<script src="/ui/webui-engine.js"></script>
</body>
</html>`;
}

// MARK: - server + browser

const server = createServer((request, response) => {
  const url = request.url.split("?")[0];
  if (url === "/") {
    const body = pageHTML(server.address().port);
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
    response.end(body);
    return;
  }
  if (url === "/ui/webui-engine.js") {
    response.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "no-store" });
    response.end(ENGINE);
    return;
  }
  if (url === SHARD_URL) {
    response.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "no-store" });
    response.end(SHARD.js);
    return;
  }
  if (url === "/__assets/webui-probe-island.wasm") {
    response.writeHead(200, { "Content-Type": "application/wasm", "Cache-Control": "no-store" });
    response.end(Buffer.from(islandBytes));
    return;
  }
  if (url === "/__assets/webui-probe-kernel.wasm") {
    response.writeHead(200, { "Content-Type": "application/wasm", "Cache-Control": "no-store" });
    response.end(Buffer.from(kernelBytes));
    return;
  }
  response.writeHead(404, { "Content-Type": "text/plain" });
  response.end("not found");
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const port = server.address().port;
const base = `http://127.0.0.1:${port}`;

console.log("=== wasm kernel probe ===");

const browser = await chromium.launch();
const page = await browser.newPage();
const pageErrors = [];
page.on("pageerror", (error) => pageErrors.push(error.message));
page.on("console", (message) => {
  if (message.type() === "error") pageErrors.push(message.text());
});

await page.goto(base + "/", { waitUntil: "load" });

// raw module memory: the artifact's own declared initial size, before the host
// applies its start floor. both must be well under the 4 MiB probe bound.
const rawMemory = await page.evaluate(async () => {
  const stub = () => 0;
  const island = await WebAssembly.instantiate(await (await fetch("/__assets/webui-probe-island.wasm")).arrayBuffer(), {});
  const kernel = await WebAssembly.instantiate(await (await fetch("/__assets/webui-probe-kernel.wasm")).arrayBuffer(), {
    webui_core: { now_ms: stub, dom_apply: stub },
    webui_dom: { apply_ops: stub },
  });
  return {
    island: island.instance.exports.memory.buffer.byteLength,
    kernel: kernel.instance.exports.memory.buffer.byteLength,
  };
});
check("raw island module initial memory <= 4 MiB", rawMemory.island <= 4 * 1024 * 1024, `${rawMemory.island} bytes`);
check("raw kernel module initial memory <= 4 MiB", rawMemory.kernel <= 4 * 1024 * 1024, `${rawMemory.kernel} bytes`);

await page.waitForFunction(() => {
  const island = document.getElementById("probe-island");
  const kernel = document.getElementById("kernel-region");
  return island && kernel &&
    island.getAttribute("data-webui-island-state") === "mounted" &&
    kernel.getAttribute("data-webui-island-state") === "mounted";
}, null, { timeout: 10000 }).catch(() => {});

const mounted = await page.evaluate(() => ({
  island: document.getElementById("probe-island")?.getAttribute("data-webui-island-state"),
  kernel: document.getElementById("kernel-region")?.getAttribute("data-webui-island-state"),
  islandMemory: Number(document.getElementById("probe-island")?.getAttribute("data-webui-island-memory") || 0),
  kernelMemory: Number(document.getElementById("kernel-region")?.getAttribute("data-webui-island-memory") || 0),
  start: window.WebUIEngine.kernelStats().start,
  ceiling: window.WebUIEngine.kernelStats().ceiling,
}));
check("interactive island mounted", mounted.island === "mounted", `state=${mounted.island}`);
check("capability kernel mounted", mounted.kernel === "mounted", `state=${mounted.kernel}`);
check("host start floor is 1-2 MiB", mounted.start === 1048576 || mounted.start === 2097152, `${mounted.start} bytes`);
check("host ceiling is 64 MiB", mounted.ceiling === 64 * 1024 * 1024, `${mounted.ceiling} bytes`);
check("island memory after instantiate <= 4 MiB", mounted.islandMemory > 0 && mounted.islandMemory <= 4 * 1024 * 1024, `${mounted.islandMemory} bytes`);
check("kernel memory after instantiate <= 4 MiB", mounted.kernelMemory > 0 && mounted.kernelMemory <= 4 * 1024 * 1024, `${mounted.kernelMemory} bytes`);

// MARK: - BinaryDOMOp
//
// the kernel's `_start` applied the valid stream through `webui_core.dom_apply`
// and the hostile stream through `webui_dom.apply_ops`. the host's own counters
// say how many ops it accepted and refused; the DOM says the accepted ones
// landed and the refused ones did not.

const binary = await page.evaluate(() => {
  const stats = window.WebUIEngine.kernelStats();
  const target = document.getElementById("probe-target");
  const order = document.getElementById("probe-order");
  return {
    domApply: stats.domApply,
    domRefused: stats.domRefused,
    dataBinary: target.getAttribute("data-binary"),
    className: target.className,
    outline: target.style.outlineColor,
    onclick: target.getAttribute("onclick"),
    href: target.getAttribute("href"),
    text: document.getElementById("probe-text").textContent,
    morphChild: document.getElementById("probe-morph-child")?.textContent,
    prop: document.getElementById("probe-prop").textContent,
    order: Array.from(order.children).map((child) => child.id),
    appended: !!document.getElementById("probe-appended"),
    removed: !!document.getElementById("probe-remove"),
  };
});
check("BinaryDOMOp accepted every valid op", binary.domApply >= 9, `applied=${binary.domApply}`);
check("BinaryDOMOp refused every hostile op", binary.domRefused >= 4, `refused=${binary.domRefused}`);
check("setAttr landed", binary.dataBinary === "applied", `data-binary=${binary.dataBinary}`);
check("toggleClass landed", binary.className.split(/\s+/).includes("binary-ok"), `class=${binary.className}`);
check("setStyle landed", binary.outline === "rgb(10, 20, 30)", `outline-color=${binary.outline}`);
check("text landed", binary.text === "binary text", `text=${binary.text}`);
check("morph landed", binary.morphChild === "morphed", `child=${binary.morphChild}`);
check("setProp landed", binary.prop === "prop text", `textContent=${binary.prop}`);
check("reorder landed", binary.order.join(",") === "probe-order-b,probe-order-a", binary.order.join(","));
check("append landed", binary.appended);
check("remove landed", !binary.removed);
check("hostile on* attribute refused", binary.onclick === null, `onclick=${binary.onclick}`);
check("hostile javascript: url refused", binary.href === null, `href=${binary.href}`);

// MARK: - InteractiveIsland morph + focus/caret survival

const islandFocus = await page.evaluate(async () => {
  const region = document.getElementById("probe-island");
  const input = document.getElementById("probe-input");
  const scroller = document.getElementById("probe-scroll");
  input.focus();
  input.value = "hello";
  input.setSelectionRange(2, 2);
  scroller.scrollTop = 40;
  let lostFocus = 0;
  let lostCaret = 0;
  let lostValue = 0;
  let lostScroll = 0;
  for (let i = 0; i < 10; i++) {
    document.getElementById("probe-inc").click();
    await new Promise((resolve) => setTimeout(resolve, 12));
    if (document.activeElement !== input) lostFocus++;
    if (input.selectionStart !== 2 || input.selectionEnd !== 2) lostCaret++;
    if (input.value !== "hello") lostValue++;
    if (scroller.scrollTop !== 40) lostScroll++;
  }
  return {
    lostFocus,
    lostCaret,
    lostValue,
    lostScroll,
    count: document.getElementById("probe-count")?.textContent,
    active: document.activeElement?.id,
    sameInput: document.getElementById("probe-input") === input,
  };
});
check("InteractiveIsland: 0 lost focus across 10 patches", islandFocus.lostFocus === 0, `lost=${islandFocus.lostFocus}`);
check("InteractiveIsland: 0 lost caret across 10 patches", islandFocus.lostCaret === 0, `lost=${islandFocus.lostCaret}`);
check("InteractiveIsland: 0 lost value across 10 patches", islandFocus.lostValue === 0, `lost=${islandFocus.lostValue}`);
check("InteractiveIsland: 0 lost scroll across 10 patches", islandFocus.lostScroll === 0, `lost=${islandFocus.lostScroll}`);
check("InteractiveIsland: input node identity preserved", islandFocus.sameInput);
check("InteractiveIsland: count advanced to 0 (10 increments wrap at 10)", islandFocus.count === "0", `count=${islandFocus.count}`);

const islandEditable = await page.evaluate(async () => {
  const edit = document.getElementById("probe-edit");
  edit.focus();
  const text = edit.firstChild;
  const range = document.createRange();
  range.setStart(text, 3);
  range.collapse(true);
  const selection = window.getSelection();
  selection.removeAllRanges();
  selection.addRange(range);
  let lostFocus = 0;
  let lostCaret = 0;
  for (let i = 0; i < 5; i++) {
    document.getElementById("probe-inc").click();
    await new Promise((resolve) => setTimeout(resolve, 12));
    if (document.activeElement !== edit) lostFocus++;
    const active = window.getSelection();
    if (!active || active.rangeCount === 0) { lostCaret++; continue; }
    const current = active.getRangeAt(0);
    const prefix = current.cloneRange();
    prefix.selectNodeContents(edit);
    prefix.setEnd(current.startContainer, current.startOffset);
    if (prefix.toString().length !== 3) lostCaret++;
  }
  return { lostFocus, lostCaret, active: document.activeElement?.id };
});
check("InteractiveIsland: 0 lost focus on contenteditable across 5 patches", islandEditable.lostFocus === 0, `lost=${islandEditable.lostFocus}`);
check("InteractiveIsland: 0 lost caret on contenteditable across 5 patches", islandEditable.lostCaret === 0, `lost=${islandEditable.lostCaret}`);

// MARK: - kernel frames + webui_pump async continuation

const firstKernelFrame = await page.evaluate(() => document.getElementById("kernel-frame")?.textContent);
const framesChanged = await page.waitForFunction((first) => {
  const el = document.getElementById("kernel-frame");
  return el && el.textContent !== first;
}, firstKernelFrame, { timeout: 3000 }).then(() => true).catch(() => false);
check("kernel rAF frames keep rendering", framesChanged, `${firstKernelFrame} -> ${await page.evaluate(() => document.getElementById("kernel-frame")?.textContent)}`);

const kernelFrames = await page.evaluate(async () => {
  const region = document.getElementById("kernel-region");
  const input = document.getElementById("kernel-input");
  input.focus();
  input.value = "kernel";
  input.setSelectionRange(3, 3);
  const firstFrame = document.getElementById("kernel-frame").textContent;
  await new Promise((resolve) => setTimeout(resolve, 450));
  return {
    firstFrame,
    laterFrame: document.getElementById("kernel-frame").textContent,
    state: document.getElementById("kernel-state").textContent,
    pumpDrained: Number(region.getAttribute("data-webui-pump-drained") || 0),
    active: document.activeElement?.id,
    selectionStart: input.selectionStart,
    selectionEnd: input.selectionEnd,
    value: input.value,
    sameInput: document.getElementById("kernel-input") === input,
  };
});
check("webui_pump drained the host-clock continuation", kernelFrames.state === "resolved", `state=${kernelFrames.state}`);
check("webui_pump drained count observable", kernelFrames.pumpDrained >= 1, `drained=${kernelFrames.pumpDrained}`);
check("kernel frames preserve focus", kernelFrames.active === "kernel-input", `active=${kernelFrames.active}`);
check("kernel frames preserve caret", kernelFrames.selectionStart === 3 && kernelFrames.selectionEnd === 3, `${kernelFrames.selectionStart}-${kernelFrames.selectionEnd}`);
check("kernel frames preserve value", kernelFrames.value === "kernel", `value=${kernelFrames.value}`);
check("kernel input node identity preserved", kernelFrames.sameInput);

// MARK: - trap recovery: kernel
//
// the `T` event arms a one-shot `unreachable` inside the next `webui_frame`.
// the engine must quarantine the poisoned instance, re-instantiate the same
// module, re-run `_start`, and keep the rAF loop alive.

const kernelTrap = await page.evaluate(async () => {
  const before = window.WebUIEngine.kernelStats();
  const region = document.getElementById("kernel-region");
  const input = document.getElementById("kernel-input");
  const frameBefore = document.getElementById("kernel-frame").textContent;
  document.getElementById("kernel-trap").click();
  await new Promise((resolve) => setTimeout(resolve, 350));
  const frameAfter = document.getElementById("kernel-frame").textContent;
  await new Promise((resolve) => setTimeout(resolve, 250));
  return {
    trapsBefore: before.traps,
    traps: window.WebUIEngine.kernelStats().traps,
    recoveries: window.WebUIEngine.kernelStats().recoveries,
    frameBefore,
    frameAfter,
    frameLater: document.getElementById("kernel-frame").textContent,
    state: region.getAttribute("data-webui-island-state"),
    active: document.activeElement?.id,
    value: document.getElementById("kernel-input")?.value,
    sameInput: document.getElementById("kernel-input") === input,
  };
});
check("kernel trap raised a WebAssembly.RuntimeError", kernelTrap.traps > kernelTrap.trapsBefore, `traps=${kernelTrap.traps}`);
check("kernel instance re-instantiated", kernelTrap.recoveries >= 1, `recoveries=${kernelTrap.recoveries}`);
check("kernel region still mounted after recovery", kernelTrap.state === "mounted", `state=${kernelTrap.state}`);
check("kernel rAF continued after recovery", kernelTrap.frameLater !== kernelTrap.frameAfter || kernelTrap.frameAfter !== kernelTrap.frameBefore, `${kernelTrap.frameBefore} -> ${kernelTrap.frameAfter} -> ${kernelTrap.frameLater}`);
check("kernel focus survived recovery", kernelTrap.active === "kernel-input", `active=${kernelTrap.active}`);
check("kernel value survived recovery", kernelTrap.value === "kernel", `value=${kernelTrap.value}`);

// MARK: - trap recovery: interactive island

const islandTrap = await page.evaluate(async () => {
  const before = window.WebUIEngine.kernelStats();
  const region = document.getElementById("probe-island");
  const input = document.getElementById("probe-input");
  input.focus();
  input.setSelectionRange(2, 2);
  document.getElementById("probe-island-trap").click();
  await new Promise((resolve) => setTimeout(resolve, 400));
  const after = window.WebUIEngine.kernelStats();
  return {
    recoveriesBefore: before.recoveries,
    recoveries: after.recoveries,
    trapsBefore: before.traps,
    traps: after.traps,
    state: region.getAttribute("data-webui-island-state"),
    count: document.getElementById("probe-count")?.textContent,
    active: document.activeElement?.id,
    value: document.getElementById("probe-input")?.value,
    selectionStart: document.getElementById("probe-input")?.selectionStart,
  };
});
check("interactive island trap raised a RuntimeError", islandTrap.traps > islandTrap.trapsBefore, `${islandTrap.trapsBefore} -> ${islandTrap.traps}`);
check("interactive island re-instantiated", islandTrap.recoveries > islandTrap.recoveriesBefore, `${islandTrap.recoveriesBefore} -> ${islandTrap.recoveries}`);
check("interactive island remounted after recovery", islandTrap.state === "mounted", `state=${islandTrap.state}`);
check("interactive island re-rendered from args (count reset to 0)", islandTrap.count === "0", `count=${islandTrap.count}`);
check("interactive island focus survived recovery", islandTrap.active === "probe-input", `active=${islandTrap.active}`);
check("interactive island caret survived recovery", islandTrap.selectionStart === 2, `selectionStart=${islandTrap.selectionStart}`);
check("interactive island value survived recovery", islandTrap.value === "hello", `value=${islandTrap.value}`);

// MARK: - on-demand growth + the 64 MiB ceiling
//
// `G` grows the kernel's own memory by 6 MiB; the host tracks the new size and
// keeps driving. `X` grows it past the host ceiling; the engine must stop
// driving the region rather than let one kernel hold 100+ MiB.

const growth = await page.evaluate(async () => {
  const region = document.getElementById("kernel-region");
  const before = Number(region.getAttribute("data-webui-island-memory") || 0);
  const button = document.createElement("button");
  button.setAttribute("data-island-action", "G");
  button.id = "kernel-grow";
  document.querySelector(".probe-kernel").appendChild(button);
  button.click();
  await new Promise((resolve) => setTimeout(resolve, 200));
  const after = Number(region.getAttribute("data-webui-island-memory") || 0);
  const stateAfterGrow = region.getAttribute("data-webui-island-state");
  return { before, after, stateAfterGrow };
});
check("kernel memory grew on demand", growth.after > growth.before, `${growth.before} -> ${growth.after} bytes`);
check("grown kernel stays under the 64 MiB ceiling", growth.after <= 64 * 1024 * 1024, `${growth.after} bytes`);
check("grown kernel keeps rendering", growth.stateAfterGrow === "mounted", `state=${growth.stateAfterGrow}`);

const ceiling = await page.evaluate(async () => {
  const region = document.getElementById("kernel-region");
  const button = document.createElement("button");
  button.setAttribute("data-island-action", "X");
  button.id = "kernel-over";
  document.querySelector(".probe-kernel").appendChild(button);
  button.click();
  await new Promise((resolve) => setTimeout(resolve, 300));
  return {
    state: region.getAttribute("data-webui-island-state"),
    memory: Number(region.getAttribute("data-webui-island-memory") || 0),
  };
});
check("kernel past the 64 MiB ceiling is quarantined", ceiling.state === "unmapped", `state=${ceiling.state} memory=${ceiling.memory}`);

// MARK: - the constrained tier's lower memory bound
//
// a 2 GB / 2-core device is the tier the perf gate pins. the engine must start
// each island at 1 MiB there rather than the full tier's 2 MiB.

const constrainedPage = await browser.newPage();
await constrainedPage.addInitScript(() => {
  Object.defineProperty(navigator, "deviceMemory", { configurable: true, get: () => 2 });
  Object.defineProperty(navigator, "hardwareConcurrency", { configurable: true, get: () => 2 });
});
await constrainedPage.goto(base + "/", { waitUntil: "load" });
await constrainedPage.waitForFunction(() => {
  const island = document.getElementById("probe-island");
  return island && island.getAttribute("data-webui-island-state") === "mounted";
}, null, { timeout: 10000 }).catch(() => {});
const constrained = await constrainedPage.evaluate(() => ({
  tier: window.WebUIEngine.perfTier,
  start: window.WebUIEngine.kernelStats().start,
  memory: Number(document.getElementById("probe-island")?.getAttribute("data-webui-island-memory") || 0),
}));
check(
  "constrained tier starts islands at the 1 MiB lower bound",
  constrained.tier === "constrained" && constrained.start === 1048576 && constrained.memory === 1048576,
  `tier=${constrained.tier} start=${constrained.start} memory=${constrained.memory}`
);
await constrainedPage.close();

// MARK: - page health

const errors = pageErrors.filter((message) => !/WebSocket|ws:\/\/|net::ERR|Failed to load resource/i.test(message));
check("no uncaught page errors", errors.length === 0, errors.join(" | "));

await browser.close();
await new Promise((resolve) => server.close(resolve));

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
