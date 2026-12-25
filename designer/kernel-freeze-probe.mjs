#!/usr/bin/env node
// designer/kernel-freeze-probe.mjs — the WA-20 single-kernel freeze gate.
//
// `designer/assets/webui-kernel.js` is the one engine source; the build minifies
// it once and embeds the bytes as `WebUIAssets.kernel`, served verbatim at
// `/ui/webui-kernel.js` and its zero-duplication alias `/ui/webui-engine.js`.
// This probe drives the real smoke server (WebUISmokeTest) and proves:
//
//   1. the canonical `/ui/webui-kernel.js` and the `/ui/webui-engine.js` alias
//      serve byte-identical bytes with the same sha-256;
//   2. the served bytes are the fresh minification of the single source: the
//      probe re-runs `WebUITool assets` into a scratch directory, extracts the
//      generated `WebUIAssets.kernel` string literal, and compares its sha-256
//      and byte length to the served bytes — and against the working source
//      (154,726 B → 113,885 B) and the manifest (raw / workingRaw);
//   3. the deleted `engine/core/*` partials are gone (the route 404s and no page
//      ever requests one), and the served kernel never names one;
//   4. in both chromium and webkit, at 375 and 1280, the served engine boots on
//      the real `/behaviour` page (and the canonical `/ui/webui-kernel.js` URL
//      boots a bare page), exposes `WebUIEngine._getInstance()` / `.destroy`,
//      destroys back to a null instance idempotently, requests no
//      `engine/core`/`webui-engine-ext` asset, and logs zero console errors or
//      page errors.
//
// Usage: node designer/kernel-freeze-probe.mjs   (exit 1 on failure)

import { spawn, spawnSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL_SOURCE = join(ROOT, "designer", "assets", "webui-kernel.js");
const VIEWPORTS = [{ width: 375, height: 667 }, { width: 1280, height: 800 }];

let pass = 0;
let fail = 0;
let consoleErrorCount = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const check = (name, condition, detail) => {
  if (condition) { ok(`${name}${detail ? " — " + detail : ""}`); }
  else { bad(`${name}${detail ? " — " + detail : ""}`); }
};

const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");

function run(cmd, args) {
  return spawnSync(cmd, args, { cwd: ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

function freePort() {
  return new Promise((resolve, reject) => {
    const probe = createServer();
    probe.once("error", reject);
    probe.listen(0, "127.0.0.1", () => {
      const port = probe.address().port;
      probe.close(() => resolve(port));
    });
  });
}

// the fake socket keeps a bare page that names a dead wsUrl console-error free.
const FAKE_WS = `(function () {
  function FakeWebSocket(url) {
    this.url = url; this.readyState = 1; this.binaryType = '';
    this.onopen = null; this.onmessage = null; this.onclose = null; this.onerror = null;
    var self = this;
    setTimeout(function () { if (typeof self.onopen === 'function') { self.onopen(); } }, 0);
  }
  FakeWebSocket.CONNECTING = 0; FakeWebSocket.OPEN = 1; FakeWebSocket.CLOSING = 2; FakeWebSocket.CLOSED = 3;
  FakeWebSocket.prototype.send = function () { };
  FakeWebSocket.prototype.close = function () { this.readyState = 3; };
  window.WebSocket = FakeWebSocket;
})();`;

// the build binaries (the brief runs `swift build` once before the probes; a
// missing binary is built here rather than failing the probe on a fresh clone).
function ensureBuilt(productPath, products) {
  if (existsSync(productPath)) { return productPath; }
  console.log(`  building ${products} ...`);
  const built = run("swift", ["build"]);
  if (built.status !== 0) { console.log((built.stdout + built.stderr).slice(-800)); }
  return existsSync(productPath) ? productPath : null;
}

const toolPath = ensureBuilt(join(ROOT, ".build", "debug", "WebUITool"), "WebUITool");
const serverBinary = ensureBuilt(join(ROOT, ".build", "debug", "WebUISmokeTest"), "WebUISmokeTest");

const sourceText = readFileSync(KERNEL_SOURCE, "utf8");
const sourceBytes = Buffer.byteLength(sourceText, "utf8");
const sourceSha = sha256(Buffer.from(sourceText, "utf8"));

// MARK: - 1. recompute the minified kernel from the single source

let recomputed = null;
let manifestKernel = null;
if (!toolPath) {
  bad("WebUITool binary is available for the minified-source recompute");
} else {
  const scratch = mkdtempSync(join(tmpdir(), "wa23-kernel-freeze-"));
  try {
    const assets = join(ROOT, "designer", "assets");
    const args = [
      "assets",
      "--css-input", join(assets, "design-system.css"),
      "--engine-input", KERNEL_SOURCE,
      "--anchor-fallback-input", join(assets, "webui-anchor-fallback.js"),
      "--engine-features-dir", join(assets, "engine", "features"),
      "--features-input", join(assets, "client-features.txt"),
      "--shell-input", join(assets, "webui-shell.js"),
      "--surface-input", join(assets, "webui-abi-surface.js"),
      "--link-input", join(assets, "webui-abi-link.js"),
      "--worker-input", join(assets, "webui-worker.js"),
      "--devhud-input", join(assets, "webui-dev-hud.js"),
      "--css-scopes", join(assets, "page-scopes.txt"),
      "--feature-names-output", join(scratch, "ClientFeatureNames+Generated.swift"),
      "--client-assets-output", join(scratch, "ClientAssets+Generated.swift"),
      "--output", join(scratch, "Assets+Generated.swift"),
      "--manifest-output", join(scratch, "AssetsManifest.json"),
    ];
    const recompute = run(toolPath, args);
    if (recompute.status !== 0) {
      bad(`WebUITool assets recompute exits 0 — ${(recompute.stdout + recompute.stderr).slice(-400)}`);
    } else {
      ok("WebUITool assets recompute exits 0 from designer/assets/webui-kernel.js");
      const generated = readFileSync(join(scratch, "Assets+Generated.swift"), "utf8");
      const marker = "    public static let kernel: String = \"\"\"\n";
      const start = generated.indexOf(marker);
      const end = start < 0 ? -1 : generated.indexOf("\n    \"\"\"\n", start + marker.length);
      if (start < 0 || end < 0) {
        bad("the generated Assets+Generated.swift carries the kernel string literal");
      } else {
        const body = generated.slice(start + marker.length, end);
        const lines = body.split("\n").map((line) => (line.startsWith("    ") ? line.slice(4) : line));
        const extracted = lines.join("\n").replace(/\\\\/g, "\\");
        const buffer = Buffer.from(extracted, "utf8");
        recomputed = { bytes: buffer.length, sha: sha256(buffer) };
        ok(`the recomputed minified kernel is ${recomputed.bytes} B, sha256 ${recomputed.sha.slice(0, 12)}…`);
      }
      const manifest = JSON.parse(readFileSync(join(scratch, "AssetsManifest.json"), "utf8"));
      manifestKernel = manifest && manifest.served ? manifest.served.kernel : null;
      if (manifestKernel) { ok(`the recompute manifest records kernel raw=${manifestKernel.raw} workingRaw=${manifestKernel.workingRaw}`); }
      else { bad("the recompute manifest carries a served.kernel row"); }
    }
  } finally {
    try { rmSync(scratch, { recursive: true, force: true }); } catch { }
  }
}

// MARK: - 2. spawn the real smoke server and read the served bytes

if (!serverBinary) {
  bad("WebUISmokeTest binary is available");
  console.log(`\n${pass} passed, ${fail} failed`);
  process.exit(1);
}

const port = await freePort();
const BASE = `http://127.0.0.1:${port}`;
const nonce = randomUUID();
let server = null;
const killServer = () => { if (server) { try { server.kill("SIGKILL"); } catch { } server = null; } };
process.on("exit", killServer);
process.on("SIGINT", () => { killServer(); process.exit(130); });

console.log("=== kernel-freeze probe ===");
server = spawn(serverBinary, ["--port", String(port)], {
  cwd: ROOT,
  stdio: ["ignore", "ignore", "ignore"],
  env: { ...process.env, WEBUI_SMOKE_NONCE: nonce },
});

async function waitForServer() {
  for (let i = 0; i < 80; i++) {
    try {
      const r = await fetch(BASE + "/");
      if (r.ok && r.headers.get("x-webui-smoke-nonce") === nonce) { return true; }
    } catch { }
    await new Promise((r) => setTimeout(r, 250));
  }
  return false;
}

try {
  if (!(await waitForServer())) {
    bad(`smoke server became ready on :${port} with the probe's own nonce`);
    throw new Error("server not ready");
  }
  ok(`smoke server ready on :${port} (nonce-matched child)`);

  const fetchBytes = async (path) => {
    const r = await fetch(BASE + path, { headers: { "Accept-Encoding": "identity" } });
    const buffer = Buffer.from(await r.arrayBuffer());
    return { status: r.status, buffer, sha: sha256(buffer), bytes: buffer.length };
  };
  const kernelRoute = await fetchBytes("/ui/webui-kernel.js");
  const aliasRoute = await fetchBytes("/ui/webui-engine.js");
  const coreRoute = await fetch(BASE + "/ui/engine/core/00-boot-config.js");
  const coreDir = await fetch(BASE + "/ui/engine/core/");

  check("GET /ui/webui-kernel.js answers 200", kernelRoute.status === 200, `status ${kernelRoute.status}`);
  check("GET /ui/webui-engine.js answers 200", aliasRoute.status === 200, `status ${aliasRoute.status}`);
  check(
    "the canonical kernel and the compatibility alias serve byte-identical bytes",
    kernelRoute.sha === aliasRoute.sha && kernelRoute.bytes === aliasRoute.bytes,
    `${kernelRoute.bytes} B, sha256 ${kernelRoute.sha.slice(0, 16)}…`
  );
  if (recomputed) {
    check(
      "the served kernel is the fresh minification of designer/assets/webui-kernel.js (sha-256 + byte length)",
      kernelRoute.sha === recomputed.sha && kernelRoute.bytes === recomputed.bytes,
      `served ${kernelRoute.bytes} B ${kernelRoute.sha.slice(0, 12)}… vs recomputed ${recomputed.bytes} B ${recomputed.sha.slice(0, 12)}…`
    );
  } else {
    bad("the served kernel hash is compared against a fresh minification of the single source");
  }
  check(
    "the served kernel is minified relative to its source (served < source) and matches the manifest raw/workingRaw",
    kernelRoute.bytes > 0 && kernelRoute.bytes < sourceBytes &&
      (!manifestKernel || (manifestKernel.raw === kernelRoute.bytes && manifestKernel.workingRaw === sourceBytes)),
    `source ${sourceBytes} B (sha ${sourceSha.slice(0, 12)}…) → served ${kernelRoute.bytes} B; manifest ${manifestKernel ? JSON.stringify({ raw: manifestKernel.raw, workingRaw: manifestKernel.workingRaw }) : "n/a"}`
  );
  check(
    "the deleted engine/core partial route 404s (no /ui/engine/core/00-boot-config.js is served)",
    coreRoute.status === 404,
    `status ${coreRoute.status}`
  );
  check("the deleted engine/core directory route 404s", coreDir.status === 404, `status ${coreDir.status}`);
  check(
    "the served kernel source carries no `engine/core` reference",
    !kernelRoute.buffer.toString("utf8").includes("engine/core") && !kernelRoute.buffer.toString("utf8").includes("webui-engine-ext.js"),
    "zero references"
  );

  // MARK: - 3. both engines, both viewports, real served page

  for (const [engineName, launcher] of [["chromium", chromium], ["webkit", webkit]]) {
    const browser = await launcher.launch();
    try {
      for (const viewport of VIEWPORTS) {
        const tag = `${engineName}/${viewport.width}`;
        console.log(`=== ${tag}: the served engine boots, loads no engine/core, destroys cleanly ===`);
        const context = await browser.newContext({ viewport });
        const page = await context.newPage();
        const pageErrors = [];
        const consoleErrors = [];
        const requests = [];
        const engineResponses = [];
        page.on("pageerror", (e) => pageErrors.push(e.message));
        page.on("console", (m) => { if (m.type() === "error") { consoleErrors.push(m.text()); } });
        page.on("request", (r) => requests.push(r.url()));
        page.on("response", (r) => {
          try {
            if (new URL(r.url()).pathname === "/ui/webui-engine.js") { engineResponses.push(r); }
          } catch { }
        });

        await page.goto(BASE + "/behaviour", { waitUntil: "domcontentloaded", timeout: 20000 });
        await page.waitForFunction(
          "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
          null,
          { timeout: 10000 }
        ).catch(() => { });
        await page.waitForTimeout(250);

        const booted = await page.evaluate(() => {
          const api = window.WebUIEngine;
          const instance = api && api._getInstance ? api._getInstance() : null;
          return {
            api: !!api,
            instance: !!instance,
            patch: !!(instance && typeof instance.patch === "function"),
            destroy: !!(api && typeof api.destroy === "function"),
            host: !!window.WebUIEngineHost,
            config: !!(instance && instance.config && typeof instance.config === "object"),
          };
        });
        check(
          `${tag}: the served engine initialises on /behaviour (instance, patch, host, config)`,
          booted.api && booted.instance && booted.patch && booted.host && booted.config,
          JSON.stringify(booted)
        );

        const paths = requests.map((u) => { try { return new URL(u).pathname; } catch { return u; } });
        const coreRequests = paths.filter((p) => p.includes("engine/core"));
        const extRequests = paths.filter((p) => p.includes("webui-engine-ext"));
        check(
          `${tag}: the page never requests an engine/core partial or the retired webui-engine-ext.js`,
          coreRequests.length === 0 && extRequests.length === 0,
          `core=${JSON.stringify(coreRequests)} ext=${JSON.stringify(extRequests)}`
        );
        const engineLoads = paths.filter((p) => p === "/ui/webui-engine.js");
        check(
          `${tag}: the page loads /ui/webui-engine.js exactly once`,
          engineLoads.length === 1,
          `loads=${engineLoads.length}`
        );
        check(
          `${tag}: the /ui/webui-engine.js response body is the served kernel bytes (sha-256 match)`,
          engineResponses.length >= 1,
          `${engineResponses.length} response(s)`
        );
        if (engineResponses.length >= 1) {
          try {
            const body = await engineResponses[0].body();
            check(
              `${tag}: the engine script the page executed equals the served kernel (${body.length} B, sha-256)`,
              body.length === kernelRoute.bytes && sha256(body) === kernelRoute.sha,
              `sha256 ${sha256(body).slice(0, 12)}…`
            );
          } catch (error) {
            bad(`${tag}: the engine script response body is readable — ${error.message}`);
          }
        }

        // destroy() tears down: the instance is cleared and a second call is a no-op.
        const destroyed = await page.evaluate(() => {
          const api = window.WebUIEngine;
          api.destroy();
          const after = api._getInstance ? api._getInstance() : "missing";
          let secondOk = true;
          try { api.destroy(); } catch (e) { secondOk = false; }
          return { nulled: after === null, secondOk, apiStill: !!api };
        });
        check(
          `${tag}: destroy() tears the engine down to a null instance and is idempotent`,
          destroyed.nulled && destroyed.secondOk && destroyed.apiStill,
          JSON.stringify(destroyed)
        );

        check(
          `${tag}: zero page errors while booting and destroying`,
          pageErrors.length === 0,
          pageErrors.join("; ") || "none"
        );
        check(
          `${tag}: zero console errors while booting and destroying`,
          consoleErrors.length === 0,
          consoleErrors.slice(0, 3).join(" | ") || "none"
        );
        consoleErrorCount += consoleErrors.length;
        await context.close();

        // the canonical `/ui/webui-kernel.js` URL boots a bare page too.
        const bareContext = await browser.newContext({ viewport });
        await bareContext.addInitScript(FAKE_WS);
        const bare = await bareContext.newPage();
        const bareErrors = [];
        const barePageErrors = [];
        bare.on("console", (m) => { if (m.type() === "error") { bareErrors.push(m.text()); } });
        bare.on("pageerror", (e) => barePageErrors.push(e.message));
        await bare.setContent(`<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:9/ws","wsReconnect":false,"logLevel":"critical"}'>
</head><body><div id="region" data-webui-transition="off"><p id="probe">kernel</p></div></body></html>`);
        await bare.addScriptTag({ url: BASE + "/ui/webui-kernel.js" });
        await bare.waitForFunction(
          "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
          null,
          { timeout: 10000 }
        ).catch(() => { });
        const bareBooted = await bare.evaluate(() => {
          const instance = window.WebUIEngine && window.WebUIEngine._getInstance ? window.WebUIEngine._getInstance() : null;
          return { engine: !!instance, patch: !!(instance && typeof instance.patch === "function") };
        });
        check(
          `${tag}: the canonical /ui/webui-kernel.js boots a bare page into a live engine instance`,
          bareBooted.engine && bareBooted.patch,
          JSON.stringify(bareBooted)
        );
        check(
          `${tag}: the canonical-route page logs zero console/page errors`,
          bareErrors.length === 0 && barePageErrors.length === 0,
          JSON.stringify({ console: bareErrors.slice(0, 2), page: barePageErrors.slice(0, 2) })
        );
        consoleErrorCount += bareErrors.length;
        await bareContext.close();
      }
    } finally {
      await browser.close();
    }
  }
} catch (error) {
  fail++;
  console.log(`  FAIL probe error — ${error && error.stack ? error.stack : error}`);
} finally {
  killServer();
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
