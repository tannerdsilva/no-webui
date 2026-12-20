#!/usr/bin/env node
// designer/probes/engine-contract-R20.mjs — file-input-restore-throw contract probe.
//
// Defect at base bb63333: saveInputState records el.value for an
// input[type=file] that holds a selected file (a fake path like
// "C:\\fakepath\\upload.txt"). replaceElement restores into the incoming
// fragment via restoreInputState -> restoreInputStateIn, which does an
// unguarded `el.value = saved.value`. Assigning a non-empty value to a file
// input throws InvalidStateError, the exception unwinds applyFragments before
// the remaining fragments and before runHooks(afterPatchHooks), so later
// fragments in the same patch are dropped and after-patch hooks never run.
//
// The probe is self-contained: a stdlib http server on :9320 serves the real
// designer/assets/webui-kernel.js and one fixture page (no Swift server).
// Run in either engine:
//   BROWSER=chromium node designer/probes/engine-contract-R20.mjs < /dev/null
//   BROWSER=webkit   node designer/probes/engine-contract-R20.mjs < /dev/null
//
// Expected after W2-I04 (contracts/C1-ratified.md §5 file-safe restore):
//   1. a patch replacing a region whose file input has a file does not throw;
//   2. afterPatchHooks still run;
//   3. a later fragment in the same patch still applies;
//   4. the restore pass keeps walking past the file input (text input state
//      survives) and the file input is skipped.

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const PORT = 9320;
const BASE = `http://127.0.0.1:${PORT}`;
const BROWSER = (process.env.BROWSER || "chromium").toLowerCase();
if (BROWSER !== "chromium" && BROWSER !== "webkit") {
  console.error(`R20: unknown BROWSER=${BROWSER} (use chromium|webkit)`);
  process.exit(2);
}
const launcher = BROWSER === "webkit" ? webkit : chromium;

const ENGINE = readFileSync(join(ROOT, "designer", "assets", "webui-kernel.js"), "utf8");
const PAGE = `<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${PORT}/ws","wsReconnect":false,"logLevel":"critical"}'>
</head><body>
<div id="region"><form id="upload">
<input id="file" type="file" name="doc">
<input id="title" type="text" name="title" value="server">
</form></div>
<div id="later">before</div>
<script src="/ui/webui-engine.js"></script>
</body></html>`;

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`  PASS ${name}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

const server = createServer((request, response) => {
  const url = (request.url || "/").split("?")[0];
  if (url === "/ui/webui-engine.js") {
    response.writeHead(200, { "content-type": "text/javascript; charset=utf-8" });
    response.end(ENGINE);
    return;
  }
  if (url === "/" || url === "/index.html") {
    response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    response.end(PAGE);
    return;
  }
  response.writeHead(404, { "content-type": "text/plain" });
  response.end("not found");
});

await new Promise((resolve, reject) => {
  server.once("error", reject);
  server.listen(PORT, "127.0.0.1", resolve);
});

const browser = await launcher.launch();
const page = await browser.newPage();
const pageErrors = [];
page.on("pageerror", (e) => pageErrors.push(e.message));

let exitCode = 1;
try {
  await page.goto(`${BASE}/`, { waitUntil: "load" });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 15000 }
  );

  await page.locator("#file").setInputFiles({
    name: "upload.txt",
    mimeType: "text/plain",
    buffer: Buffer.from("hello"),
  });
  const selected = await page.evaluate(() => {
    const el = document.getElementById("file");
    return { value: el.value, count: el.files ? el.files.length : -1 };
  });
  check(
    "fixture precondition: file input holds a selected file",
    selected.count === 1 && selected.value.length > 0,
    `files=${selected.count} value=${JSON.stringify(selected.value)}`
  );

  await page.evaluate(() => {
    document.getElementById("title").value = "typed-by-user";
    window.__r20AfterPatch = 0;
    window.WebUIEngine.on.afterPatch(function () {
      window.__r20AfterPatch++;
    });
  });

  const result = await page.evaluate(() => {
    const fragments = [
      {
        id: "region",
        html:
          '<div id="region"><form id="upload">' +
          '<input id="file" type="file" name="doc">' +
          '<input id="title" type="text" name="title" value="server">' +
          "</form></div>",
      },
      { id: "later", op: "text", text: "after" },
    ];
    try {
      window.WebUIEngine._getInstance().patch(fragments, null, true);
      return { threw: false, name: null, message: null };
    } catch (e) {
      return { threw: true, name: (e && e.name) || "Error", message: String((e && e.message) || e) };
    }
  });

  check(
    "patch over a region holding a file input does not throw",
    !result.threw,
    result.threw ? `${result.name}: ${result.message}` : ""
  );

  const observed = await page.evaluate(() => {
    const fileEl = document.getElementById("file");
    const titleEl = document.getElementById("title");
    const laterEl = document.getElementById("later");
    return {
      afterPatch: window.__r20AfterPatch,
      later: laterEl ? laterEl.textContent : null,
      title: titleEl ? titleEl.value : null,
      fileValue: fileEl ? fileEl.value : null,
      fileCount: fileEl && fileEl.files ? fileEl.files.length : -1,
    };
  });

  check(
    "afterPatchHooks run despite the file input restore step",
    observed.afterPatch >= 1,
    `afterPatch calls=${observed.afterPatch}`
  );
  check(
    "a later fragment in the same patch still applies",
    observed.later === "after",
    `#later=${JSON.stringify(observed.later)}`
  );
  check(
    "restore pass keeps walking past the file input (text state survives)",
    observed.title === "typed-by-user",
    `#title=${JSON.stringify(observed.title)}`
  );
  check(
    "the file input is skipped by restore (no files, no value)",
    observed.fileCount === 0 && observed.fileValue === "",
    `files=${observed.fileCount} value=${JSON.stringify(observed.fileValue)}`
  );
  check("no page errors", pageErrors.length === 0, pageErrors.join("; "));

  exitCode = fail === 0 ? 0 : 1;
} catch (error) {
  fail++;
  console.log(`  FAIL probe setup — ${error && error.message ? error.message : String(error)}`);
  exitCode = 1;
} finally {
  await browser.close();
  await new Promise((resolve) => server.close(resolve));
}

console.log(`\nR20 file-input-restore-throw (${BROWSER}): ${pass} passed, ${fail} failed`);
process.exit(exitCode);
