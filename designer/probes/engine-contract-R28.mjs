#!/usr/bin/env node
// designer/probes/engine-contract-R28.mjs — data-follow column-reverse contract probe.
//
// defect at base bb63333: data-follow computes the bottom gap as
// scrollHeight - scrollTop - clientHeight (webui-engine.js:3260-3262) and
// treats gap <= 24 as "at the end" (:3358, :3364, :3581); restore writes
// el.scrollTop = el.scrollHeight (:3365, :3368, :3544). in a
// flex-direction: column-reverse scroller the visual bottom is scrollTop === 0
// and the scroll range is negative ([-max, 0]) in both Chromium and WebKit, so
// gap is never <= 24: the scroller is always classified away, the scroll
// listener stamps data-follow-state="away" while resting at the visual bottom,
// and a patch while following marks the scroller away instead of sticking.
//
// the probe is self-contained: a stdlib http server on :9328 serves the real
// designer/assets/webui-engine.js and one fixture page (no Swift server).
// run in either engine:
//   BROWSER=chromium node designer/probes/engine-contract-R28.mjs < /dev/null
//   BROWSER=webkit   node designer/probes/engine-contract-R28.mjs < /dev/null
//
// expected after W2-I07 (contracts/C2-ratified.md §4.1; C2.md §I4
// direction-aware data-follow): a column-reverse [data-follow] scroller is at
// the end when its reversed-axis distance from the visual bottom is <= 24, and
// the memo write (capture), the scroll listener and restore share that
// predicate:
//   1. resting at scrollTop 0 (the visual bottom) is at the end — no away;
//   2. within 24 px of the visual bottom is still at the end;
//   3. scrolled to the far end of the reversed axis (-max) is away;
//   4. returning to the visual bottom clears the away state;
//   5. a patch at the visual bottom keeps following (no away, scrollTop 0);
//   6. a patch within 24 px restores the reversed-axis bottom (scrollTop 0);
//   7. a patch while away leaves the scroller away;
//   8. a normal column [data-follow] scroller keeps its base behaviour.

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const PORT = 9328;
const BASE = `http://127.0.0.1:${PORT}`;
const BROWSER = (process.env.BROWSER || "chromium").toLowerCase();
if (BROWSER !== "chromium" && BROWSER !== "webkit") {
  console.error(`R28: unknown BROWSER=${BROWSER} (use chromium|webkit)`);
  process.exit(2);
}
const launcher = BROWSER === "webkit" ? webkit : chromium;

const ENGINE = readFileSync(join(ROOT, "designer", "assets", "webui-engine.js"), "utf8");
const ROWS = (prefix, count) => {
  let out = "";
  for (let i = 0; i < count; i++) {
    out += `<div class="row">${prefix} ${i}</div>`;
  }
  return out;
};
const PAGE = `<!doctype html><html><head>
<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:${PORT}/ws","wsReconnect":false,"logLevel":"critical"}'>
<style>
.box { height: 200px; width: 300px; overflow-y: auto; border: 1px solid #999; }
.row { flex: 0 0 30px; }
#log { display: flex; flex-direction: column-reverse; }
#plain { display: flex; flex-direction: column; }
</style>
</head><body>
<div id="log" class="box" data-follow>${ROWS("log", 30)}</div>
<div id="plain" class="box" data-follow>${ROWS("plain", 30)}</div>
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

// set scrollTop on #id, fire the scroll listener, and snapshot the scroller
const scrollAndDispatch = (id, top) =>
  page.evaluate(
    ({ id, top }) => {
      const el = document.getElementById(id);
      el.scrollTop = top;
      el.dispatchEvent(new Event("scroll"));
      return {
        scrollTop: el.scrollTop,
        scrollHeight: el.scrollHeight,
        clientHeight: el.clientHeight,
        flexDirection: getComputedStyle(el).flexDirection,
        followState: el.getAttribute("data-follow-state"),
      };
    },
    { id, top }
  );

// append one row through the engine's patch path (capture -> op -> restore)
const appendRow = (id, text) =>
  page.evaluate(
    ({ id, text }) => {
      const fragments = [
        { id, op: "append", html: `<div class="row">${text}</div>` },
      ];
      try {
        window.WebUIEngine._getInstance().patch(fragments, null, true);
      } catch (e) {
        return { threw: true, message: String((e && e.message) || e) };
      }
      const el = document.getElementById(id);
      return {
        threw: false,
        message: null,
        scrollTop: el.scrollTop,
        scrollHeight: el.scrollHeight,
        clientHeight: el.clientHeight,
        followState: el.getAttribute("data-follow-state"),
      };
    },
    { id, text }
  );

const stateText = (state) => {
  const parts = [
    `scrollTop=${state.scrollTop}`,
    `max=${state.scrollHeight - state.clientHeight}`,
    `state=${JSON.stringify(state.followState)}`,
  ];
  if (state.flexDirection) {
    parts.push(`flexDirection=${state.flexDirection}`);
  }
  return parts.join(" ");
};

let exitCode = 1;
try {
  await page.goto(`${BASE}/`, { waitUntil: "load" });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 15000 }
  );
  await page.waitForFunction(
    "!!(document.getElementById('log') && document.getElementById('log').__webuiBound && document.getElementById('log').__webuiBound['data-follow'] && document.getElementById('plain') && document.getElementById('plain').__webuiBound && document.getElementById('plain').__webuiBound['data-follow'])",
    null,
    { timeout: 15000 }
  );

  // ---- fixture preconditions ----
  const fixture = await page.evaluate(() => {
    const info = (id) => {
      const el = document.getElementById(id);
      const cs = getComputedStyle(el);
      return {
        flexDirection: cs.flexDirection,
        overflowY: cs.overflowY,
        scrollHeight: el.scrollHeight,
        clientHeight: el.clientHeight,
        bound: !!(el.__webuiBound && el.__webuiBound["data-follow"]),
      };
    };
    return { log: info("log"), plain: info("plain") };
  });
  check(
    "fixture precondition: #log is a bound column-reverse scroller that overflows",
    fixture.log.bound &&
      fixture.log.flexDirection === "column-reverse" &&
      fixture.log.scrollHeight - fixture.log.clientHeight > 24,
    JSON.stringify(fixture.log)
  );
  check(
    "fixture precondition: #plain is a bound column scroller that overflows",
    fixture.plain.bound &&
      fixture.plain.flexDirection === "column" &&
      fixture.plain.scrollHeight - fixture.plain.clientHeight > 24,
    JSON.stringify(fixture.plain)
  );

  // the reversed axis: scrollTop rests at 0 (visual bottom) and only goes
  // negative; #plain goes positive toward its bottom
  const axis = await page.evaluate(() => {
    const logEl = document.getElementById("log");
    const plainEl = document.getElementById("plain");
    logEl.scrollTop = 100000;
    const logForward = logEl.scrollTop;
    logEl.scrollTop = -100000;
    const logBackward = logEl.scrollTop;
    logEl.scrollTop = 0;
    plainEl.scrollTop = 100000;
    const plainForward = plainEl.scrollTop;
    plainEl.scrollTop = 0;
    return {
      logForward,
      logBackward,
      logMax: logEl.scrollHeight - logEl.clientHeight,
      plainForward,
      plainMax: plainEl.scrollHeight - plainEl.clientHeight,
    };
  });
  check(
    "fixture precondition: #log scroll range is the reversed axis [-max, 0]",
    axis.logForward === 0 &&
      axis.logBackward === -axis.logMax &&
      axis.logMax > 24,
    `forward=${axis.logForward} backward=${axis.logBackward} max=${axis.logMax}`
  );
  check(
    "fixture precondition: #plain scroll range is the normal axis [0, max]",
    axis.plainForward === axis.plainMax && axis.plainMax > 24,
    `forward=${axis.plainForward} max=${axis.plainMax}`
  );

  // ---- control: normal column keeps its base behaviour ----
  const plainBottom = await scrollAndDispatch("plain", 100000);
  check(
    "control: #plain at its bottom is at the end (no away state)",
    plainBottom.followState !== "away",
    stateText(plainBottom)
  );

  const plainAway = await scrollAndDispatch("plain", 0);
  check(
    "control: #plain scrolled away is marked away",
    plainAway.followState === "away",
    stateText(plainAway)
  );

  const plainPatch = await scrollAndDispatch("plain", 100000);
  const plainAfter = await appendRow("plain", "new-plain");
  check(
    "control: #plain follows across a patch at its bottom",
    plainPatch.followState !== "away" &&
      !plainAfter.threw &&
      plainAfter.followState !== "away" &&
      plainAfter.scrollTop === plainAfter.scrollHeight - plainAfter.clientHeight,
    plainAfter.threw ? plainAfter.message : stateText(plainAfter)
  );

  // ---- defect: column-reverse at the visual bottom ----
  const logBottom = await scrollAndDispatch("log", 0);
  check(
    "column-reverse scroller at its visual bottom (scrollTop 0) is not marked away",
    logBottom.followState !== "away",
    stateText(logBottom)
  );

  const logNearBottom = await scrollAndDispatch("log", -10);
  check(
    "column-reverse scroller within 24px of its visual bottom (scrollTop -10) is not marked away",
    logNearBottom.followState !== "away",
    stateText(logNearBottom)
  );

  const logAway = await scrollAndDispatch("log", -100000);
  check(
    "column-reverse scroller scrolled away along the reversed axis is marked away",
    logAway.scrollTop === -(logAway.scrollHeight - logAway.clientHeight) &&
      logAway.followState === "away",
    stateText(logAway)
  );

  const logReturn = await scrollAndDispatch("log", 0);
  check(
    "column-reverse scroller returning to its visual bottom clears the away state",
    logReturn.followState !== "away",
    stateText(logReturn)
  );

  // ---- defect: following across a patch ----
  await scrollAndDispatch("log", 0);
  const logAfterBottomPatch = await appendRow("log", "new-log-bottom");
  check(
    "column-reverse scroller follows across a patch while at its visual bottom",
    !logAfterBottomPatch.threw &&
      logAfterBottomPatch.followState !== "away" &&
      logAfterBottomPatch.scrollTop === 0,
    logAfterBottomPatch.threw ? logAfterBottomPatch.message : stateText(logAfterBottomPatch)
  );

  const logNear = await scrollAndDispatch("log", -5);
  const logAfterNearPatch = await appendRow("log", "new-log-near");
  check(
    "column-reverse patch within 24px of the visual bottom restores scrollTop 0",
    logNear.followState !== "away" &&
      !logAfterNearPatch.threw &&
      logAfterNearPatch.followState !== "away" &&
      logAfterNearPatch.scrollTop === 0,
    logAfterNearPatch.threw ? logAfterNearPatch.message : stateText(logAfterNearPatch)
  );

  const logAwayForPatch = await scrollAndDispatch("log", -100000);
  const logAfterAwayPatch = await appendRow("log", "new-log-away");
  check(
    "column-reverse patch while away leaves the scroller away and off the bottom",
    logAwayForPatch.followState === "away" &&
      !logAfterAwayPatch.threw &&
      logAfterAwayPatch.followState === "away" &&
      logAfterAwayPatch.scrollTop !== 0,
    logAfterAwayPatch.threw ? logAfterAwayPatch.message : stateText(logAfterAwayPatch)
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

console.log(`\nR28 data-follow-column-reverse (${BROWSER}): ${pass} passed, ${fail} failed`);
process.exit(exitCode);
