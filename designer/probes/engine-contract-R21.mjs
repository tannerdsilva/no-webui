#!/usr/bin/env node
// designer/probes/engine-contract-R21.mjs — fragment-replace-wrapper-id contract probe.
//
// Defect at base bb63333: replaceElement(id, html) swaps the target region for
// the sanitized fragment root and never checks that the replacement root
// carries id === id. A replace whose root omits the wrapper id silently drops
// the region id: document.getElementById(id) becomes null, the post-condition
// check in applyFragments sees no node, and later fragments targeting #id hit
// "Element not found" forever.
//
// The probe is self-contained: a stdlib http server on :9321 serves the real
// designer/assets/webui-kernel.js and one fixture page (no Swift server).
// Run in either engine:
//   BROWSER=chromium node designer/probes/engine-contract-R21.mjs < /dev/null
//   BROWSER=webkit   node designer/probes/engine-contract-R21.mjs < /dev/null
//
// Expected after W2-I03 (contracts/C1-ratified.md §5 wrapper-id post-condition):
//   1. a replace whose root omits id=id still yields a root with id === id
//      (re-stamped) and the replacement content is in place;
//   2. a warning naming the id is logged once per id (not on every replace);
//   3. a later patch targeting #id still applies;
//   4. a replace whose root already carries id=id works with no warning;
//   5. a second region id gets the same re-stamp guard.

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const PORT = 9321;
const BASE = `http://127.0.0.1:${PORT}`;
const BROWSER = (process.env.BROWSER || "chromium").toLowerCase();
if (BROWSER !== "chromium" && BROWSER !== "webkit") {
  console.error(`R21: unknown BROWSER=${BROWSER} (use chromium|webkit)`);
  process.exit(2);
}
const launcher = BROWSER === "webkit" ? webkit : chromium;

const ENGINE = readFileSync(join(ROOT, "designer", "assets", "webui-kernel.js"), "utf8");
const PAGE = `<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${PORT}/ws","wsReconnect":false,"logLevel":"warn"}'>
</head><body>
<div id="region" class="region"><span id="label">before</span></div>
<div id="second"><p>second-before</p></div>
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
const warnings = [];
page.on("pageerror", (e) => pageErrors.push(e.message));
page.on("console", (msg) => {
  const type = msg.type();
  if (type === "warning" || type === "warn") {
    warnings.push(msg.text());
  }
});

const warningsFor = (id) => warnings.filter((text) => text.includes(id)).length;

const replaceAndSnapshot = async (id, html) => {
  const before = warningsFor(id);
  const result = await page.evaluate(
    ({ id, html }) => {
      const fragments = [{ id, op: "replace", html }];
      try {
        window.WebUIEngine._getInstance().patch(fragments, null, true);
      } catch (e) {
        return { threw: true, message: String((e && e.message) || e) };
      }
      const el = document.getElementById(id);
      return {
        threw: false,
        message: null,
        found: !!el,
        tag: el ? el.tagName : null,
        id: el ? el.id : null,
        className: el ? el.className : null,
        text: el ? el.textContent : null,
        html: el ? el.outerHTML : null,
      };
    },
    { id, html }
  );
  result.newWarnings = warningsFor(id) - before;
  return result;
};

let exitCode = 1;
try {
  await page.goto(`${BASE}/`, { waitUntil: "load" });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 15000 }
  );

  const fixture = await page.evaluate(() => {
    const region = document.getElementById("region");
    const second = document.getElementById("second");
    return {
      region: !!region && region.tagName === "DIV",
      second: !!second && second.tagName === "DIV",
    };
  });
  check(
    "fixture precondition: #region and #second wrappers exist",
    fixture.region && fixture.second,
    JSON.stringify(fixture)
  );

  // control: a replace whose root already carries id=id applies cleanly, no warning
  const kept = await replaceAndSnapshot("region", '<div id="region" class="kept">kept</div>');
  check(
    "control: replace preserving id keeps the wrapper and applies content",
    !kept.threw && kept.found && kept.id === "region" && kept.text === "kept",
    `found=${kept.found} id=${JSON.stringify(kept.id)} text=${JSON.stringify(kept.text)}`
  );
  check(
    "control: replace preserving id logs no wrapper warning",
    kept.newWarnings === 0,
    `warnings=${kept.newWarnings}`
  );

  // defect: replacement root omits id="region"
  const bare = await replaceAndSnapshot("region", '<section class="unwrapped">after</section>');
  check(
    "replace with an id-less root leaves a wrapper addressable by #region",
    !bare.threw && bare.found,
    bare.threw ? bare.message : `document.getElementById(\"region\")=null outerHTML=${JSON.stringify(bare.html)}`
  );
  check(
    "replacement root carries id === region (re-stamped)",
    !bare.threw && bare.id === "region",
    `tag=${bare.tag} id=${JSON.stringify(bare.id)}`
  );
  check(
    "replacement content is applied on the wrapper",
    !bare.threw && bare.tag === "SECTION" && bare.className === "unwrapped" && bare.text === "after",
    `tag=${bare.tag} class=${JSON.stringify(bare.className)} text=${JSON.stringify(bare.text)}`
  );
  check(
    "replace with an id-less root logs a warning naming the id",
    bare.newWarnings >= 1,
    `warnings naming region=${bare.newWarnings}`
  );

  // repeat on the same id: re-stamped again, warning only once per id
  const again = await replaceAndSnapshot("region", '<section class="unwrapped-again">next</section>');
  check(
    "repeat id-less replace re-stamps id === region",
    !again.threw && again.id === "region" && again.text === "next",
    `found=${again.found} id=${JSON.stringify(again.id)} text=${JSON.stringify(again.text)}`
  );
  check(
    "warning is logged once per id (no repeat on second replace)",
    again.newWarnings === 0,
    `warnings naming region on repeat=${again.newWarnings}`
  );

  // follow-up patch targeting #region still applies
  const followup = await page.evaluate(() => {
    try {
      window.WebUIEngine._getInstance().patch([{ id: "region", op: "text", text: "followup" }], null, true);
    } catch (e) {
      return { threw: true, message: String((e && e.message) || e), text: null, found: false };
    }
    const el = document.getElementById("region");
    return { threw: false, message: null, found: !!el, text: el ? el.textContent : null };
  });
  check(
    "a later patch targeting #region still applies",
    !followup.threw && followup.found && followup.text === "followup",
    `found=${followup.found} text=${JSON.stringify(followup.text)}`
  );

  // second region id gets its own re-stamp guard and its own once-per-id warning
  const second = await replaceAndSnapshot("second", '<article class="bare">two</article>');
  check(
    "second region id is re-stamped independently",
    !second.threw && second.found && second.id === "second" && second.text === "two",
    `found=${second.found} id=${JSON.stringify(second.id)} text=${JSON.stringify(second.text)}`
  );
  check(
    "second id logs its own wrapper warning once",
    second.newWarnings === 1,
    `warnings naming second=${second.newWarnings}`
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

console.log(`\nR21 fragment-replace-wrapper-id (${BROWSER}): ${pass} passed, ${fail} failed`);
process.exit(exitCode);
