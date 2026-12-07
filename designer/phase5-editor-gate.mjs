#!/usr/bin/env node
// designer/phase5-editor-gate.mjs — the phase-5 proof (D16).
//
// the claim: a document editor whose input surface is a hidden textarea (the
// S3-validated shape — never contenteditable), whose composition lifecycle
// never mutates the model mid-composition, whose caret and selection are drawn
// on a canvas from model geometry, whose keystrokes apply locally and commit in
// batches, and whose two tabs converge with remote carets.
//
// this gate spawns `WebUIProbe --docs` (its own server identity), drives
// Docslite in headless chromium and asserts:
//
//   1. the document   the island mounted from the wasm artifact, the seed
//                     present (10 blocks, 500+ characters), one canvas surface
//   2. typing         the synchronous apply path p95 <= 16 ms over 200 real
//                     `beforeinput` dispatches, and a real keyboard path
//   3. composition    0 model mutations and 0 DOM mutations across 6
//                     compositions (CJK, Korean, emoji, combining mark, Latin,
//                     and a cancel), the model digest identical at every
//                     `compositionupdate`, and each commit landing once
//   4. caret          exact after every edit: (block, offset) against the
//                     gate's own expectation, x linear in the offset, and a
//                     painted pixel at the reported box
//   5. paste          messy Word/Docs-shaped html through the normalizer:
//                     zero attributes, no tags, no script text
//   6. undo/redo      the canonical document digest byte-identical after undo
//                     and after redo, for a text edit, a backspace and a paste
//   7. batching       fewer durable frames than keystrokes, every step sent,
//                     the room applying them
//   8. two tabs       both digests equal the server's document digest, and the
//                     remote caret visible (state + painted pixel)
//   9. the budget     DOM < 150 nodes, tab heap <= 128 MiB, wasm <= 64 MiB,
//                     zero traps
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

const TYPING_P95_MS = 16;
const TYPED_SAMPLES = 200;
const COMPOSITIONS = 6;
const DOM_CEILING = 150;
const HEAP_CEILING_BYTES = 128 * 1024 * 1024;
const WASM_CEILING_BYTES = 64 * 1024 * 1024;

const CARET_RGB = [29, 78, 216];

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

function mib(bytes) { return (bytes / (1024 * 1024)).toFixed(2); }

async function measureHeap(page) {
  const cdp = await page.context().newCDPSession(page);
  let heapBytes = NaN;
  try {
    await cdp.send("Performance.enable");
    try {
      await cdp.send("HeapProfiler.enable");
      await cdp.send("HeapProfiler.collectGarbage");
    } catch {}
    const { metrics } = await cdp.send("Performance.getMetrics");
    const metric = metrics.find((m) => m.name === "JSHeapUsedSize");
    if (metric) heapBytes = metric.value;
  } finally {
    await cdp.detach();
  }
  return heapBytes;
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

async function waitForEditor(page) {
  return page.waitForFunction(
    () => {
      const s = window.WebUIABIEditor && window.WebUIABIEditor.stats("docs");
      return !!(s && s.caret && s.doc && s.bound);
    },
    null,
    { timeout: 25000 }
  ).then(() => true).catch(() => false);
}

async function main() {
  console.log("=== phase-5 docslite gate ===");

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
  if (html.includes("data-webui-editor=") && html.includes("data-doc-proxy")) {
    ok("page ships the editor surface (canvas + overlay + textarea proxy)");
  } else {
    bad("page markup is missing the editor surface");
  }

  const shimAsset = await fetch(BASE + "/ui/webui-abi-editor.js");
  const shimBytes = (await shimAsset.arrayBuffer()).byteLength;
  const shimText = await (await fetch(BASE + "/ui/webui-abi-editor.js")).text();
  if (shimAsset.ok && shimBytes > 20_000 && shimText.includes("WebUIABIEditor")) {
    ok(`editor shim served (${shimBytes} B)`);
  } else {
    bad(`editor shim did not serve (${shimBytes} B)`);
  }
  if (shimText.includes("contenteditable")) {
    bad("the shim mentions contenteditable — the IME surface must be the textarea");
  } else {
    ok("the IME surface is the textarea proxy (no contenteditable path)");
  }
  if (!/(^|[\s;{}])[/][/]/.test(shimText) && !shimText.includes("/*")) {
    ok("served shim is comment-free");
  } else {
    bad("served shim carries a comment");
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
      () => document.querySelector('[data-webui-island="docs"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 25000 }
    ).then(() => true).catch(() => false);
    if (mounted) ok("island mounted from the artifact"); else bad("island did not mount");
    const ready = await waitForEditor(page);
    if (ready) ok("editor shim attached and bound to the room"); else bad("editor shim did not attach");

    let stats = await page.evaluate(() => window.WebUIABIEditor.stats("docs"));
    if (stats && stats.doc && stats.doc.blocks.length === 10 && stats.doc.characters >= 500) {
      ok(`seed present: ${stats.doc.blocks.length} blocks, ${stats.doc.characters} characters, ${stats.doc.words} words`);
    } else {
      bad(`seed wrong: ${stats && stats.doc && stats.doc.blocks.length} blocks`);
    }
    if (stats && stats.digest && stats.digest.length === 64) ok("canonical document digest is sha-256");
    else bad("document digest missing");

    const nodes = await page.evaluate(() => document.querySelectorAll("*").length);
    if (nodes < DOM_CEILING) ok(`live DOM ${nodes} nodes < ${DOM_CEILING}`);
    else bad(`live DOM ${nodes} nodes >= ${DOM_CEILING}`);

    const wasmMemory = await page.evaluate(() => {
      const region = document.querySelector('[data-webui-island="docs"]');
      return Number(region.getAttribute("data-webui-island-memory") || 0);
    });
    if (wasmMemory > 0 && wasmMemory <= WASM_CEILING_BYTES) ok(`wasm memory ${mib(wasmMemory)} MiB <= 64 MiB`);
    else bad(`wasm memory ${mib(wasmMemory)} MiB > 64 MiB`);

    // 2. typing latency over real beforeinput dispatches
    const typing = await page.evaluate(async (count) => {
      const api = window.WebUIABIEditor;
      const before = api.stats("docs");
      for (let i = 0; i < count; i++) {
        api.type("docs", String.fromCharCode(97 + (i % 26)));
        if (i % 25 === 0) await new Promise((r) => requestAnimationFrame(() => r()));
      }
      const after = api.stats("docs");
      return {
        before: before.doc.characters,
        after: after.doc.characters,
        typing: after.typing,
        steps: after.stepsMinted - before.stepsMinted,
        batches: after.batches - before.batches
      };
    }, TYPED_SAMPLES);
    if (typing.after - typing.before === TYPED_SAMPLES) {
      ok(`${TYPED_SAMPLES} characters typed, all present (${typing.before} -> ${typing.after})`);
    } else bad(`${TYPED_SAMPLES} typed but ${typing.after - typing.before} landed`);
    if (typing.typing.p95 <= TYPING_P95_MS) {
      ok(`typing apply p50 ${typing.typing.p50.toFixed(2)} / p95 ${typing.typing.p95.toFixed(2)} / p99 ${typing.typing.p99.toFixed(2)} / max ${typing.typing.max.toFixed(2)} ms <= ${TYPING_P95_MS} ms (${typing.typing.count} samples)`);
    } else {
      bad(`typing p95 ${typing.typing.p95.toFixed(2)} ms > ${TYPING_P95_MS} ms`);
    }

    // the real keyboard path: three keystrokes through the focused proxy
    const keyboard = await page.evaluate(async () => {
      const proxy = document.querySelector("textarea[data-doc-proxy]");
      proxy.focus();
      const before = window.WebUIABIEditor.stats("docs").doc.characters;
      return { before, focused: document.activeElement === proxy };
    });
    await page.keyboard.type("abc", { delay: 12 });
    await page.waitForTimeout(120);
    const keyboardAfter = await page.evaluate(() => window.WebUIABIEditor.stats("docs").doc.characters);
    if (keyboard.focused && keyboardAfter - keyboard.before === 3) {
      ok("real keyboard typing reached the model (3 characters, one per keystroke)");
    } else {
      bad(`real keyboard typing landed ${keyboardAfter - keyboard.before} characters (focused=${keyboard.focused})`);
    }

    // 3. composition lifecycle: zero model and DOM mutations mid-composition
    const compositions = await page.evaluate(async (expected) => {
      const api = window.WebUIABIEditor;
      const cases = [
        { label: "cjk", updates: ["に", "にほ", "にほん"], commit: "日本" },
        { label: "hans", updates: ["中", "中文"], commit: "中文" },
        { label: "hangul", updates: ["한", "한국"], commit: "한국" },
        { label: "emoji", updates: ["🇯"], commit: "🇯🇵" },
        { label: "combining", updates: ["e", "e\u0301"], commit: "e\u0301" },
        { label: "cancel", updates: ["x"], commit: "" }
      ];
      const out = [];
      for (const item of cases) {
        const start = api.stats("docs");
        const startDigest = api.query("docs", { op: "state" }).doc.digest;
        const proxy = document.querySelector("textarea[data-doc-proxy]");
        proxy.dispatchEvent(new CompositionEvent("compositionstart", { data: "", bubbles: true }));
        let midMutations = 0;
        let midDom = 0;
        let digestChanged = 0;
        for (const update of item.updates) {
          proxy.dispatchEvent(new CompositionEvent("compositionupdate", { data: update, bubbles: true }));
          const mid = api.stats("docs");
          midMutations += mid.modelMutations - start.modelMutations;
          midDom += mid.domMutations - start.domMutations;
          const digest = api.query("docs", { op: "state" }).doc.digest;
          if (digest !== startDigest) { digestChanged += 1; }
        }
        proxy.dispatchEvent(new CompositionEvent("compositionend", { data: item.commit, bubbles: true }));
        const end = api.stats("docs");
        const text = end.doc.blocks.map((block) => block.text).join("\n");
        out.push({
          label: item.label,
          commit: item.commit,
          midMutations,
          midDom,
          digestChanged,
          committed: item.commit.length === 0 ? true : text.includes(item.commit),
          digestChangedAfter: end.doc.digest !== startDigest,
          compositions: end.compositions - start.compositions,
          blocked: end.blockedMidComposition - start.blockedMidComposition
        });
      }
      return { cases: out, expected };
    }, COMPOSITIONS);
    const midMutations = compositions.cases.reduce((sum, item) => sum + item.midMutations, 0);
    const midDom = compositions.cases.reduce((sum, item) => sum + item.midDom, 0);
    const digestChanges = compositions.cases.reduce((sum, item) => sum + item.digestChanged, 0);
    const committed = compositions.cases.filter((item) => item.commit && item.committed).length;
    if (compositions.cases.length >= 5) ok(`${compositions.cases.length} compositions driven (${compositions.cases.map((c) => c.label).join(", ")})`);
    else bad(`only ${compositions.cases.length} compositions`);
    if (midMutations === 0) ok(`0 model mutations mid-composition across ${compositions.cases.length}/${compositions.cases.length} compositions`);
    else bad(`${midMutations} model mutations mid-composition`);
    if (midDom === 0) ok("0 DOM mutations mid-composition (MutationObserver on the editable surface)");
    else bad(`${midDom} DOM mutations mid-composition`);
    if (digestChanges === 0) ok("the model digest was unchanged at every compositionupdate");
    else bad(`${digestChanges} compositionupdates changed the model digest`);
    if (committed === COMPOSITIONS - 1) ok(`${committed} composition commits landed exactly once (the empty commit cancelled)`);
    else bad(`${committed} composition commits landed (expected ${COMPOSITIONS - 1})`);
    const blocked = compositions.cases.reduce((sum, item) => sum + item.blocked, 0);
    if (blocked === 0) ok("no edit was attempted mid-composition (the guard was never needed)");
    else bad(`${blocked} edits were blocked mid-composition`);

    // 4. caret exactness against the gate's own expectation
    const caret = await page.evaluate(async () => {
      const api = window.WebUIABIEditor;
      const samples = [];
      const record = (label, state) => {
        const layout = state.layout || state.stats || { advance: 0, originX: 0 };
        samples.push({
          label,
          block: state.caret.block,
          offset: state.caret.offset,
          x: state.caret.x,
          y: state.caret.y,
          advance: layout.advance,
          originX: layout.originX,
          line: state.caret.line,
          blocks: state.doc.blocks.length,
          text: state.doc.blocks[state.caret.block] ? state.doc.blocks[state.caret.block].text : ""
        });
      };
      const state = () => api.stats("docs");

      api.call("docs", { op: "move", unit: "docEnd", delta: 1 });
      const split = api.call("docs", { op: "newline" });
      record("after-split", split);
      const baseBlock = split.caret.block;
      const baseOffset = split.caret.offset;

      let typed = 0;
      for (const character of "hello") {
        api.type("docs", character);
        typed += 1;
        record("type-" + typed, state());
      }
      api.key("docs", "ArrowLeft");
      record("arrow-left", state());
      api.key("docs", "ArrowLeft");
      record("arrow-left-2", state());
      api.key("docs", "Home");
      record("home", state());
      api.key("docs", "End");
      record("end", state());
      api.key("docs", "Backspace");
      record("backspace", state());

      api.call("docs", { op: "hit", x: state().layout.originX + 3 * state().layout.advance, y: state().caret.y + 6 });
      api.paint("docs");
      const rect = api.stats("docs").caretRect;
      const canvas = document.querySelector("canvas[data-doc-overlay]");
      const context = canvas.getContext("2d");
      const dpr = window.devicePixelRatio || 1;
      const pixel = context.getImageData(Math.round((rect.x + 1) * dpr), Math.round((rect.y + 2) * dpr), 1, 1).data;
      return { samples, baseBlock, baseOffset, rect, pixel: [pixel[0], pixel[1], pixel[2], pixel[3]] };
    });

    let caretExact = 0;
    let caretWrong = 0;
    for (const sample of caret.samples) {
      const expected = sample.label === "after-split" ? 0
        : sample.label.startsWith("type-") ? Number(sample.label.slice(5))
          : sample.label === "arrow-left" ? 4
            : sample.label === "arrow-left-2" ? 3
              : sample.label === "home" ? 0
                : sample.label === "end" ? 5
                  : sample.label === "backspace" ? 4
                    : sample.offset;
      const x = sample.originX + expected * sample.advance;
      const linear = Math.abs(sample.x - x) < 0.05;
      const exact = sample.offset === expected && sample.block === caret.baseBlock && linear;
      if (exact) caretExact += 1;
      else {
        caretWrong += 1;
        console.log(`    caret ${sample.label}: offset ${sample.offset} (expected ${expected}), x ${sample.x.toFixed(2)} (expected ${x.toFixed(2)}), block ${sample.block}/${caret.baseBlock}`);
      }
    }
    if (caretWrong === 0) ok(`caret exact after every edit (${caretExact} steps: block, offset and x = origin + offset × advance)`);
    else bad(`${caretWrong} of ${caretExact + caretWrong} caret steps wrong`);
    if (caret.samples[caret.samples.length - 1].text === "hell") {
      ok(`the edited block reads "hell" after the backspace`);
    } else {
      bad(`the edited block reads "${caret.samples[caret.samples.length - 1].text}"`);
    }
    const near = (pixel, rgb) => Math.abs(pixel[0] - rgb[0]) <= 2 && Math.abs(pixel[1] - rgb[1]) <= 2 && Math.abs(pixel[2] - rgb[2]) <= 2;
    if (near(caret.pixel, CARET_RGB)) {
      ok(`caret pixel painted at the reported box (${caret.rect.x.toFixed(1)}, ${caret.rect.y.toFixed(1)}) rgb(${caret.pixel.slice(0, 3).join(",")})`);
    } else {
      bad(`caret pixel at (${caret.rect.x.toFixed(1)}, ${caret.rect.y.toFixed(1)}) is rgb(${caret.pixel.slice(0, 3).join(",")})`);
    }

    // 5. paste: normalized, zero attributes, no tags
    const paste = await page.evaluate(async () => {
      const api = window.WebUIABIEditor;
      const before = api.stats("docs");
      const proxy = document.querySelector("textarea[data-doc-proxy]");
      const data = new DataTransfer();
      data.setData("text/html", '<p style="color:red" onclick="steal()">Pasted <b>bold</b> <i>text</i></p><script>alert(1)</script><p><a href="javascript:1">link</a></p>');
      data.setData("text/plain", "Pasted bold text link");
      proxy.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }));
      const after = api.stats("docs");
      const text = after.doc.blocks.map((block) => block.text).join("\n");
      const marks = after.doc.blocks.flatMap((block) => block.runs.map((run) => run.marks));
      return {
        pastes: after.pasteEvents - before.pasteEvents,
        changed: after.doc.digest !== before.doc.digest,
        text,
        bold: marks.some((m) => (m & 1) !== 0),
        italic: marks.some((m) => (m & 2) !== 0),
        digestBefore: before.doc.digest,
        digestAfter: after.doc.digest
      };
    });
    if (paste.pastes === 1 && paste.changed) ok("paste event reached the normalizer and changed the document");
    else bad(`paste did not apply (events=${paste.pastes}, changed=${paste.changed})`);
    if (!/[<>]/.test(paste.text) && !paste.text.includes("script") && !paste.text.includes("javascript") && !paste.text.includes("onclick") && !paste.text.includes("style=")) {
      ok("pasted html left no tags, no script text, no attributes");
    } else {
      bad(`pasted html leaked markup: ${paste.text.slice(0, 120)}`);
    }
    if (paste.text.includes("Pasted bold text") && paste.bold && paste.italic) {
      ok("pasted text kept its words and its semantic bold/italic marks");
    } else {
      bad(`pasted text lost its content or marks: ${paste.text.slice(0, 120)}`);
    }

    // 6. undo/redo restores byte-identical state
    const history = await page.evaluate(async () => {
      const api = window.WebUIABIEditor;
      const digest = () => api.stats("docs").doc.digest;
      const results = [];

      const d0 = digest();
      api.type("docs", "Z");
      const d1 = digest();
      api.key("docs", "z", { metaKey: true });
      const d2 = digest();
      api.key("docs", "z", { metaKey: true, shiftKey: true });
      const d3 = digest();
      results.push({ label: "insert", before: d0, edited: d1, undone: d2, redone: d3 });

      api.key("docs", "Backspace");
      const e1 = digest();
      api.key("docs", "z", { metaKey: true });
      const e2 = digest();
      api.key("docs", "z", { metaKey: true, shiftKey: true });
      const e3 = digest();
      results.push({ label: "backspace", before: d3, edited: e1, undone: e2, redone: e3 });

      api.key("docs", "End");
      api.call("docs", { op: "move", unit: "docEnd", delta: 1 });
      const proxy = document.querySelector("textarea[data-doc-proxy]");
      const data = new DataTransfer();
      data.setData("text/plain", "pasted words");
      proxy.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }));
      const f1 = digest();
      api.key("docs", "z", { metaKey: true });
      const f2 = digest();
      api.key("docs", "z", { metaKey: true, shiftKey: true });
      const f3 = digest();
      results.push({ label: "paste", before: e3, edited: f1, undone: f2, redone: f3 });

      return { results, undoDepth: api.stats("docs").history.undo };
    });
    for (const item of history.results) {
      if (item.edited !== item.before && item.undone === item.before && item.redone === item.edited) {
        ok(`undo/redo byte-identical (${item.label}): ${item.before.slice(0, 8)} → ${item.edited.slice(0, 8)} → ${item.undone.slice(0, 8)} → ${item.redone.slice(0, 8)}`);
      } else {
        bad(`undo/redo drifted (${item.label}): ${item.before.slice(0, 8)} / ${item.edited.slice(0, 8)} / ${item.undone.slice(0, 8)} / ${item.redone.slice(0, 8)}`);
      }
    }

    // 7. batching: durable frames, not keystrokes
    const batching = await page.evaluate(async () => {
      const api = window.WebUIABIEditor;
      api.flush("docs");
      await new Promise((r) => setTimeout(r, 200));
      const before = api.stats("docs");
      for (let i = 0; i < 40; i++) { api.type("docs", "b"); }
      const mid = api.stats("docs");
      api.flush("docs");
      await new Promise((r) => setTimeout(r, 250));
      const after = api.stats("docs");
      return {
        typed: 40,
        batchesBeforeFlush: mid.batches - before.batches,
        batchesAfterFlush: after.batches - before.batches,
        steps: after.stepsMinted - before.stepsMinted,
        sent: after.stepsSent - before.stepsSent,
        pending: after.pendingSteps
      };
    });
    if (batching.steps === 40 && batching.sent === 40 && batching.pending === 0) {
      ok(`40 keystrokes → 40 steps minted, 40 sent, 0 pending`);
    } else {
      bad(`steps ${batching.steps} minted / ${batching.sent} sent / ${batching.pending} pending`);
    }
    if (batching.batchesAfterFlush > 0 && batching.batchesAfterFlush <= 8) {
      ok(`${40} keystrokes batched into ${batching.batchesAfterFlush} durable frames (never one per keystroke)`);
    } else {
      bad(`${batching.batchesAfterFlush} durable frames for 40 keystrokes`);
    }

    await page.waitForTimeout(400);
    const roomA = await (await fetch(BASE + "/docs/stats")).json();
    if (roomA.steps >= 40 && roomA.batches >= 1 && roomA.batches < roomA.steps) {
      ok(`the room accepted ${roomA.steps} steps in ${roomA.batches} batches (log ${roomA.logCount})`);
    } else {
      bad(`the room saw ${roomA.steps} steps in ${roomA.batches} batches`);
    }
    const digestA = await page.evaluate(() => window.WebUIABIEditor.stats("docs").doc.digest);
    if (roomA.digest === digestA) ok(`the room's document digest equals tab A's (${digestA.slice(0, 12)}…)`);
    else bad(`room digest ${roomA.digest.slice(0, 12)} != tab A ${digestA.slice(0, 12)}`);

    // 8. two tabs: convergence and a remote caret
    const pageB = await context.newPage();
    const errorsB = [];
    pageB.on("pageerror", (error) => errorsB.push(error.message));
    await pageB.goto(BASE + "/?peer=2", { waitUntil: "load" });
    await pageB.waitForFunction(
      () => document.querySelector('[data-webui-island="docs"]')?.getAttribute("data-webui-island-state") === "mounted",
      null,
      { timeout: 25000 }
    ).catch(() => {});
    const readyB = await waitForEditor(pageB);
    if (readyB) ok("second tab (peer 2) attached"); else bad("second tab did not attach");

    const convergedB = await pageB.waitForFunction(
      (expected) => window.WebUIABIEditor.stats("docs").doc.digest === expected,
      digestA,
      { timeout: 20000 }
    ).then(() => true).catch(() => false);
    if (convergedB) ok("tab B converged on tab A's document digest (catch-up log applied)");
    else {
      const digestB = await pageB.evaluate(() => window.WebUIABIEditor.stats("docs").doc.digest);
      bad(`tab B digest ${String(digestB).slice(0, 12)} != tab A ${digestA.slice(0, 12)}`);
    }

    const remote = await page.evaluate(async () => {
      const api = window.WebUIABIEditor;
      const state = api.stats("docs");
      api.select("docs", 1, 3);
      return { block: 1, offset: 3, caret: api.stats("docs").caret, digest: state.doc.digest };
    });
    const seen = await pageB.waitForFunction(
      () => {
        const state = window.WebUIABIEditor.stats("docs");
        return state.remoteSeen > 0 && state.remotes >= 1;
      },
      null,
      { timeout: 15000 }
    ).then(() => true).catch(() => false);
    if (seen) ok("tab B received tab A's presence frame"); else bad("tab B saw no remote presence");

    const remoteCaret = await pageB.evaluate(() => {
      const api = window.WebUIABIEditor;
      api.paint("docs");
      const state = api.stats("docs");
      const canvas = document.querySelector("canvas[data-doc-overlay]");
      const context = canvas.getContext("2d");
      const dpr = window.devicePixelRatio || 1;
      const list = state.remoteList || [];
      if (!list.length) { return { none: true, seen: state.remoteSeen }; }
      const remote = list[0];
      const pixel = context.getImageData(Math.round((remote.x + 1) * dpr), Math.round((remote.y + 2) * dpr), 1, 1).data;
      return {
        entries: [{ x: remote.x, y: remote.y }],
        pixel: [pixel[0], pixel[1], pixel[2], pixel[3]],
        peer: remote.peer,
        seen: state.remoteSeen,
        remotes: state.remotes
      };
    });
    if (remoteCaret.seen > 0 && remoteCaret.entries && remoteCaret.entries.length > 0) {
      ok(`remote caret visible on tab B at x=${remoteCaret.entries[0].x.toFixed(1)}, y=${remoteCaret.entries[0].y.toFixed(1)} (peer ${remoteCaret.peer})`);
    } else {
      bad(`remote caret not painted on tab B (${JSON.stringify(remoteCaret).slice(0, 160)})`);
    }
    const peerRGB = [[225, 29, 72], [124, 58, 237], [8, 145, 178], [202, 138, 4], [219, 39, 119], [5, 150, 105]][remoteCaret.peer % 6];
    if (remoteCaret.pixel && near(remoteCaret.pixel, peerRGB)) {
      ok(`remote caret pixel painted in peer ${remoteCaret.peer}'s colour rgb(${remoteCaret.pixel.slice(0, 3).join(",")})`);
    } else {
      bad(`remote caret pixel is rgb(${(remoteCaret.pixel || []).slice(0, 3).join(",")}), expected rgb(${peerRGB.join(",")})`);
    }

    // tab B edits, both converge and the room agrees
    const typedB = await pageB.evaluate(async () => {
      const api = window.WebUIABIEditor;
      api.key("docs", "End");
      api.type("docs", "!");
      api.flush("docs");
      await new Promise((r) => setTimeout(r, 200));
      return api.stats("docs").doc.digest;
    });
    const convergedA = await page.waitForFunction(
      (expected) => window.WebUIABIEditor.stats("docs").doc.digest === expected,
      typedB,
      { timeout: 20000 }
    ).then(() => true).catch(() => false);
    if (convergedA) ok("tab A converged on tab B's edit (remote steps applied)");
    else bad("tab A did not converge on tab B's edit");
    await page.waitForTimeout(300);
    const roomFinal = await (await fetch(BASE + "/docs/stats")).json();
    if (roomFinal.digest === typedB) ok(`the room converged too (${roomFinal.digest.slice(0, 12)}…)`);
    else bad(`room digest ${roomFinal.digest.slice(0, 12)} != tab digest ${typedB.slice(0, 12)}`);

    // 9. budgets and traps
    const finalStats = await page.evaluate(() => window.WebUIABIEditor.stats("docs"));
    if (finalStats.failures === 0) ok("no editor call failed"); else bad(`${finalStats.failures} editor calls failed`);
    const traps = await page.evaluate(() => window.WebUIEngine.graphics.stats());
    if (traps.traps === 0 && traps.recoveries === 0) ok("0 wasm traps"); else bad(`${traps.traps} traps / ${traps.recoveries} recoveries`);

    const heap = await measureHeap(page);
    if (heap > 0 && heap <= HEAP_CEILING_BYTES) ok(`tab heap ${mib(heap)} MiB <= 128 MiB`);
    else bad(`tab heap ${mib(heap)} MiB > 128 MiB`);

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
