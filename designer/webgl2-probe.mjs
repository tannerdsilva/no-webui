#!/usr/bin/env node
// designer/webgl2-probe.mjs — the D17 proof.
//
// the claim: a real chromium gles3 backend renders the encoder's instanced
// stream, inside the VideoCore VII profile, and degrades to the canvas 2d
// display list when the browser reports a software renderer.
//
// the frames are not re-implemented in javascript: `WebUIProbe
// --webgl2-fixtures` prints the real `WebGL2Encoder` bytes (base64) plus the
// encoder's own draw-call and instance counts, and this probe feeds them to
// the served shim exactly as the wasm graphics hostcall would.
//
//   1. shaders      the shim's glsl es 3.00 pair compiles and links, and a
//                   gles3-only scan finds no es 3.1 / compute surface
//   2. profile      the frame header matches GraphicsCapabilityProfile
//                   .videoCoreVII, and the live context's limits are at
//                   least that profile
//   3. pixels       solids, a translated instance, two textures and a
//                   scissor render at known coordinates
//   4. batching     4097 instances decode to 2 instanced draw calls
//   5. enforcement  three corrupted frames are rejected with typed codes
//   6. fallback     a forced swiftshader renderer selects canvas 2d, draws
//                   the same pixels, and never creates a target gl context
//   7. context lost WEBGL_lose_context hands the retained frame to a 2d
//                   fallback surface with the same pixels
//
// usage: node designer/webgl2-probe.mjs

import { spawn } from "node:child_process";
import { readFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PAGE_WIDTH = 420;
const PAGE_HEIGHT = 240;

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const check = (condition, message) => (condition ? ok(message) : bad(message));

function run(cmd, args) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
    let out = "";
    child.stdout.on("data", (data) => (out += data));
    child.stderr.on("data", (data) => (out += data));
    child.on("close", (code) => resolve({ code, out }));
  });
}

function near(actual, expected, tolerance = 2) {
  if (!actual || actual.length < 3) return false;
  return Math.abs(actual[0] - expected[0]) <= tolerance
    && Math.abs(actual[1] - expected[1]) <= tolerance
    && Math.abs(actual[2] - expected[2]) <= tolerance;
}

function shaderBodies(source) {
  const bodies = [];
  const re = /`#version 300 es([\s\S]*?)`/g;
  let match;
  while ((match = re.exec(source))) bodies.push("#version 300 es" + match[1]);
  return bodies;
}

function gles3Only(source) {
  const problems = [];
  if (!/^#version 300 es/m.test(source)) problems.push("missing #version 300 es");
  if (/#version\s+310/.test(source)) problems.push("es 3.1 version");
  for (const token of ["gl_WorkGroup", "imageStore", "atomicAdd", "sampler2D uTex[", "textureLod", "#extension", "local_size"]) {
    if (source.includes(token)) problems.push(token);
  }
  return problems;
}

const HTML = `<!doctype html><html><head><meta charset="utf-8"><style>
html,body{margin:0;background:#f7f6f2}
.island{position:relative;width:${PAGE_WIDTH}px;height:${PAGE_HEIGHT}px}
canvas{display:block;width:${PAGE_WIDTH}px;height:${PAGE_HEIGHT}px;touch-action:none}
</style></head><body>
<div class="island" data-webui-island="probe">
<canvas data-webui-gfx="webgl2" data-gfx-island="probe" width="${PAGE_WIDTH}" height="${PAGE_HEIGHT}"></canvas>
</div>
</body></html>`;

const SHIM = await readFile(join(ROOT, "designer/assets/webui-abi-surface.js"), "utf8");

async function openPage(browser, frames) {
  const page = await browser.newPage({ viewport: { width: 900, height: 600 }, deviceScaleFactor: 1 });
  page.__errors = [];
  page.on("console", (message) => {
    if (message.type() === "error") console.log(`  page error: ${message.text()}`);
  });
  page.on("pageerror", (error) => {
    page.__errors.push(error.message);
    console.log(`  page exception: ${error.message}`);
  });
  await page.setContent(HTML);
  await page.addScriptTag({ content: SHIM });
  await page.evaluate(({ payload }) => {
    const memory = new WebAssembly.Memory({ initial: 512 });
    const mod = { name: "probe", dead: false, exports: { memory } };
    window.WebUIEngine = { graphics: { module: function () { return mod; } } };
    const framesByName = {};
    for (const frame of payload.frames) framesByName[frame.name] = frame;
    window.__gfxProbe = {
      load(name) {
        const frame = framesByName[name];
        const bytes = Uint8Array.from(atob(frame.base64), (c) => c.charCodeAt(0));
        new Uint8Array(memory.buffer, 8, bytes.length).set(bytes);
        return { accepted: window.WebUIEngineGfx.flush(mod, 8, bytes.length), frame };
      },
      loadRaw(bytes) {
        new Uint8Array(memory.buffer, 8, bytes.length).set(bytes);
        return window.WebUIEngineGfx.flush(mod, 8, bytes.length);
      },
      frameBytes(name) {
        return Array.from(Uint8Array.from(atob(framesByName[name].base64), (c) => c.charCodeAt(0)));
      },
      sample(x, y) { return window.WebUIEngineGfx.sample("probe", x, y); },
      stats() { return window.WebUIEngineGfx.stats("probe"); },
      info() { return window.WebUIEngineGfx.glInfo("probe"); },
      loseContext() {
        const canvas = document.querySelector("canvas[data-webui-gfx]");
        const gl = canvas.getContext("webgl2");
        const extension = gl && gl.getExtension("WEBGL_lose_context");
        if (extension) extension.loseContext();
        return !!extension;
      }
    };
  }, { payload: frames });
  await page.evaluate(() => window.WebUIEngineGfx.attachAll());
  return page;
}

function corrupt(bytes, mutate) {
  const copy = Uint8Array.from(bytes);
  mutate(new DataView(copy.buffer, copy.byteOffset, copy.byteLength));
  return copy;
}

// ---------------------------------------------------------------- hardware

console.log("webgl2-probe: building WebUIProbe");
const build = await run("swift", ["build", "--product", "WebUIProbe"]);
if (build.code !== 0) {
  console.log(build.out);
  bad("swift build --product WebUIProbe");
  process.exit(1);
}
const binPath = (await run("swift", ["build", "--show-bin-path"])).out.trim();
const fixturesRun = await run(join(binPath, "WebUIProbe"), ["--webgl2-fixtures"]);
if (fixturesRun.code !== 0) {
  console.log(fixturesRun.out);
  bad("WebUIProbe --webgl2-fixtures");
  process.exit(1);
}
const fixtures = JSON.parse(fixturesRun.out);
const frameByName = Object.fromEntries(fixtures.frames.map((frame) => [frame.name, frame]));

const hardwareArgs = process.platform === "darwin" ? ["--use-angle=metal"] : [];
const hardware = await chromium.launch({ headless: true, args: hardwareArgs });
const page = await openPage(hardware, fixtures);

const info = await page.evaluate(() => window.__gfxProbe.info());
const stats = await page.evaluate(() => window.__gfxProbe.stats());

check(fixtures.profile.maxTextureSize === 4096
  && fixtures.profile.maxTextureUnits === 16
  && fixtures.profile.maxSamples === 4
  && fixtures.profile.maxUniformVectors === 256
  && fixtures.profile.supportsInstancing === true
  && fixtures.profile.supportsCompute === false,
"fixture profile is VideoCore VII (4096 px / 16 units / 4 samples / 256 vectors, instanced, no compute)");

check(fixtures.header.length === 48
  && fixtures.header.startsWith("57474c32020340000400")
  && fixtures.profile.instanceStride === 64,
"frame header pins WGL2 v2, 64-byte instances, 4-vertex quads");

check(info.backend === "webgl2" && !info.software,
  `hardware renderer selected webgl2 (${info.renderer})`);
check(info.profile.maxTextureSize === 4096 && info.profile.maxTextureUnits === 16
  && info.profile.maxSamples === 4 && info.profile.maxUniformVectors === 256,
  "shim enforces the same VideoCore VII limits as the encoder");
check(info.linked && !info.log,
  "gles3 shader pair compiled and linked");
// the shim exposes `linked`/`log`, not its GLSL sources: the gles3-only scan
// runs over the shipped source (both template literals live in it) instead of
// over a field the surface shim deliberately does not publish.
const shaderProblems = shaderBodies(SHIM).flatMap(gles3Only);
check(shaderProblems.length === 0,
  `shaders are gles3-only${shaderProblems.length ? ` (${shaderProblems.join(", ")})` : ""}`);
check(info.limits.maxTextureSize >= 4096
  && info.limits.maxTextureUnits >= 16
  && info.limits.maxUniformVectors >= 256
  && info.limits.maxSamples >= 4,
  `live limits cover the profile (tex ${info.limits.maxTextureSize}, units ${info.limits.maxTextureUnits}, `
  + `vectors ${info.limits.maxUniformVectors}, samples ${info.limits.maxSamples})`);

const primitives = await page.evaluate(() => window.__gfxProbe.load("primitives"));
check(primitives.accepted === 1, "primitives frame accepted");
await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const afterPrimitives = await page.evaluate(() => window.__gfxProbe.stats());
check(afterPrimitives.drawCalls === primitives.frame.drawCalls
  && afterPrimitives.instances === primitives.frame.instances,
  `decoded ${afterPrimitives.drawCalls} draw calls / ${afterPrimitives.instances} instances `
  + `(encoder said ${primitives.frame.drawCalls}/${primitives.frame.instances})`);

const pixels = [
  [10, 10, [220, 30, 30], "solid red"],
  [110, 10, [30, 60, 220], "solid blue"],
  [210, 110, [20, 180, 40], "translated green"],
  [5, 150, [240, 200, 20], "clipped yellow"],
  [150, 150, [247, 246, 242], "background outside the scissor"],
];
let verified = 0;
for (const [x, y, expected, label] of pixels) {
  const sample = await page.evaluate(({ x, y }) => window.__gfxProbe.sample(x, y), { x, y });
  if (near(sample, expected)) verified++;
  else bad(`${label} at (${x},${y}) = ${sample} expected ${expected}`);
}
const imageSample = await page.evaluate(() => window.__gfxProbe.sample(320, 20));
check(imageSample && !near(imageSample, [247, 246, 242], 4),
  `textured instance renders a bitmap pixel (${imageSample})`);
check(verified === pixels.length, `pixels verified ${verified}/${pixels.length}`);

const many = await page.evaluate(() => window.__gfxProbe.load("many"));
await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const afterMany = await page.evaluate(() => window.__gfxProbe.stats());
check(many.accepted === 1 && afterMany.drawCalls === 2 && afterMany.instances === 4097,
  `batch split: 4097 instances -> ${afterMany.drawCalls} instanced draws`);

const primitivesBytes = Uint8Array.from(await page.evaluate(() => window.__gfxProbe.frameBytes("primitives")));
const oversized = corrupt(primitivesBytes, (view) => view.setUint16(12, 8192, true));
const overBatch = corrupt(primitivesBytes, (view) => view.setUint16(10, 4097, true));
const overUnits = corrupt(primitivesBytes, (view) => view.setUint16(16, 17, true));
const rejections = [];
for (const [bytes, expected] of [[oversized, "profile.texture-size"], [overBatch, "profile.instance-batch"], [overUnits, "profile.texture-units"]]) {
  const result = await page.evaluate(({ payload }) => {
    const bytes = Uint8Array.from(payload);
    const accepted = window.__gfxProbe.loadRaw(bytes);
    return { accepted, stats: window.__gfxProbe.stats() };
  }, { payload: Array.from(bytes) });
  rejections.push(result.stats.lastReject);
  check(result.accepted === 0 && result.stats.lastReject === expected,
    `rejected ${expected} (accepted=${result.accepted})`);
}
check(rejections.length === 3, "profile enforcement raised 3 typed rejections");

const alpha = await page.evaluate(() => window.__gfxProbe.load("alpha"));
const alphaPixel = await page.evaluate(() => window.__gfxProbe.sample(25, 25));
const alphaWhite = await page.evaluate(() => window.__gfxProbe.sample(75, 25));
check(alpha.accepted === 1 && near(alphaPixel, [127, 127, 127], 3) && near(alphaWhite, [255, 255, 255]),
  `alpha blend 50% black over white = ${alphaPixel}`);

// context loss, on the hardware path
await page.evaluate(() => window.__gfxProbe.load("primitives"));
await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const lost = await page.evaluate(() => window.__gfxProbe.loseContext());
await page.waitForTimeout(60);
const afterLoss = await page.evaluate(() => window.__gfxProbe.stats());
const lossPixel = await page.evaluate(() => window.__gfxProbe.sample(210, 110));
check(lost && afterLoss.backend === "canvas2d" && afterLoss.fallback === "context-lost",
  `context lost -> canvas 2d fallback (${afterLoss.fallback})`);
check(near(lossPixel, [20, 180, 40]), `fallback surface repainted the retained frame (${lossPixel})`);
check(page.__errors.length === 0, `hardware page raised no exceptions (${page.__errors.length})`);

await hardware.close();

// ---------------------------------------------------------------- software

const software = await chromium.launch({ headless: true, args: ["--use-angle=swiftshader"] });
const softPage = await openPage(software, fixtures);
const softInfo = await softPage.evaluate(() => window.__gfxProbe.info());
const softStats = await softPage.evaluate(() => window.__gfxProbe.stats());
check(softInfo.software === true && softInfo.backend === "canvas2d",
  `software renderer detected (${softInfo.renderer})`);
check(softStats.fallback === "software-renderer",
  `fallback decided before any target gl context (${softStats.fallback})`);
check(softInfo.contexts === 0, `no target webgl2 context created (${softInfo.contexts})`);

const softPrimitives = await softPage.evaluate(() => window.__gfxProbe.load("primitives"));
const softPixels = [];
for (const [x, y] of pixels.map(([px, py]) => [px, py])) {
  softPixels.push(await softPage.evaluate(({ x, y }) => window.__gfxProbe.sample(x, y), { x, y }));
}
const softMatches = pixels.filter(([, , expected], index) => near(softPixels[index], expected)).length;
const softImage = await softPage.evaluate(() => window.__gfxProbe.sample(320, 20));
check(softPrimitives.accepted === 1 && softMatches === pixels.length,
  `canvas 2d fallback drew the same frame (${softMatches}/${pixels.length} pixels)`);
check(softImage && Math.abs(softImage[0] - imageSample[0]) <= 3
  && Math.abs(softImage[1] - imageSample[1]) <= 3
  && Math.abs(softImage[2] - imageSample[2]) <= 3,
  `fallback texture matches the gl path (gl ${imageSample} / 2d ${softImage})`);
check(softPage.__errors.length === 0, `software page raised no exceptions (${softPage.__errors.length})`);

await software.close();

// ---------------------------------------------------------------- report

console.log("");
console.log(`webgl2-probe: renderer=${info.renderer}`);
console.log(`webgl2-probe: draws=${afterMany.drawCalls} instances=${afterMany.instances} `
  + `pixels=${verified}/${pixels.length} textures=${imageSample ? "ok" : "missing"} `
  + `rejections=${rejections.length} fallback=${softStats.fallback} contextLost=${afterLoss.fallback}`);
console.log(`webgl2-probe: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
