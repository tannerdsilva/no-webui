#!/usr/bin/env node
// designer/desktop-input-probe.mjs — the D2 desktop-input gate.
//
// Serves a fixture page from a tiny node server, loads the REAL modular engine
// bytes (designer/assets/engine/core/*.js joined as /ui/webui-engine.js) plus
// the client shard assembled from designer/assets/engine/features/*.js
// (/__assets/client.<tag>.js), and drives real browser input in headless
// Chromium:
//
//   - a Shift/Cmd/Ctrl-click on a wired component is DELIVERED with its
//     modifier flags; a modified click on a native <a href> keeps the browser
//     default (the only surviving bailout);
//   - Mod+S / Mod+Z / Tab are claimed by the declarative keymap: preventDefault
//     runs in the same keydown task (observed by a window-level listener that
//     sees defaultPrevented after the engine's document handler), and the frame
//     carries the action;
//   - an IME composition keydown (isComposing) matches nothing and is not
//     prevented;
//   - the keydown payload carries code/repeat/isComposing;
//   - data-copy writes a multi-mime ClipboardItem (text/plain + text/html) and
//     the paste payload exposes every text/* type;
//   - a Kanban card drags across columns: the card lands in the target body,
//     the hidden arrangement input carries the whole board, the drop line is
//     gone, and holding at a scrollable column's edge auto-scrolls it.
//
// The Kanban markup is the contract WebUIKanban renders for
// `WebUIKanban(columns:id:)`; KeymapAndInputTests pins the same attribute and
// id shape on the real Swift render.
//
// usage: node designer/desktop-input-probe.mjs
//   self-contained: node server on :39100, headless Chromium, teardown.

import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 39100;
const BASE = `http://127.0.0.1:${PORT}`;

let pass = 0;
let fail = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };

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
const SHARD = assembleShard(["dnd"]);
const SHARD_TAG = createHash("sha256").update(SHARD.js).digest("hex").slice(0, 8);
const SHARD_URL = `/__assets/client.${SHARD_TAG}.js`;


// the board WebUIKanban(columns:id:) renders for this fixture: column ids are
// `<id>-order-col-<i>`, bodies `<id>-body-<i>`, cards `<id>-card-<col>-<n>`.
function kanbanMarkup() {
  const columns = [
    { title: "Todo", cards: ["A", "B"] },
    { title: "Doing", cards: ["C"] },
    { title: "Done", cards: Array.from({ length: 12 }, (_, i) => `T${i}`), scroll: true },
  ];
  let html = '<div class="kanban" id="board" data-reorder="board-order">';
  columns.forEach((column, index) => {
    html += `<div class="kanban__column" id="board-order-col-${index}">`;
    html += `<div class="kanban__header">${column.title}<span class="kanban__count">${column.cards.length}</span></div>`;
    html += `<div class="kanban__body" id="board-body-${index}" data-drag-source="board" data-drop-target="board" data-drop-input="board-cards"`;
    if (column.scroll) html += ' style="max-height:120px;overflow-y:auto"';
    html += ">";
    column.cards.forEach((card, cardIndex) => {
      html += `<div class="kanban__card" id="board-card-${index}-${cardIndex}" draggable="true">${card}</div>`;
    });
    html += "</div></div>";
  });
  html += "</div>";
  html += '<input id="board-order" type="hidden" name="order" value="">';
  html += '<input id="board-cards" type="hidden" name="cards" value="">';
  return html;
}

const CONFIG = {
  wsUrl: `ws://127.0.0.1:${PORT}/ws`,
  wsReconnect: false,
  logLevel: "silent",
  platform: "macos",
  // the modular keymap carries an editable-target guard (W2-I06): a binding
  // fires inside an <input> only when it opts in with ignoresEditable: true,
  // and this fixture drives its chords from the key-field input.
  keymap: [
    { key: "s", mods: ["primary"], action: "save", component: "editor", ignoresEditable: true },
    { key: "z", mods: ["primary"], action: "undo", component: "editor", ignoresEditable: true },
    { key: "Tab", action: "next", component: "nav", ignoresEditable: true },
  ],
};

const FIXTURE = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<script src="${SHARD_URL}" data-webui-client></script>
<meta name="webui-config" content='${JSON.stringify(CONFIG)}'>
<script src="/ui/webui-engine.js"></script>
<style>
  body { font: 14px/1.4 system-ui, sans-serif; margin: 24px; }
  .kanban { display: flex; gap: 12px; align-items: flex-start; }
  .kanban__column { width: 200px; }
  .kanban__body { min-height: 120px; border: 1px solid #bbb; padding: 4px; background: #fafafa; }
  .kanban__card { margin: 4px 0; padding: 6px; border: 1px solid #888; background: #fff; }
  #native-link { display: inline-block; margin-left: 12px; }
  #key-field { margin-left: 12px; }
</style>
</head>
<body>
<button id="mod-btn" data-component-id="mod" data-event="click">Mod click</button>
<a id="native-link" href="/native-target" data-component-id="link" data-event="click">Native link</a>
<input id="key-field" data-component-id="keys" data-event="keydown">
<button id="copy-btn" data-copy="hello" data-copy-rich="text/html|&lt;b&gt;hello&lt;/b&gt;">Copy</button>
${kanbanMarkup()}
</body>
</html>`;

const server = createServer((req, res) => {
  const path = (req.url || "/").split("?")[0];
  if (path === "/ui/webui-engine.js") {
    res.writeHead(200, { "content-type": "application/javascript" });
    res.end(ENGINE);
    return;
  }
  if (path === SHARD_URL) {
    res.writeHead(200, { "content-type": "application/javascript" });
    res.end(SHARD.js);
    return;
  }
  if (path === "/native-target") {
    res.writeHead(200, { "content-type": "text/html" });
    res.end("<!doctype html><title>native</title><p id=\"native-target\">native</p>");
    return;
  }
  res.writeHead(200, { "content-type": "text/html" });
  res.end(FIXTURE);
});

function listen() {
  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(PORT, "127.0.0.1", resolve);
  });
}

async function main() {
  try {
    await listen();
  } catch (e) {
    bad(`node server could not bind :${PORT} (${e.message})`);
    return;
  }
  ok(`fixture server ready on :${PORT} (real engine assets)`);

  let browser = null;
  try {
    browser = await chromium.launch();
  } catch (e) {
    bad(`chromium launch failed: ${e.message}`);
    return;
  }
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: BASE });
  await context.addInitScript(() => {
    window.__frames = [];
    window.__keyLog = [];
    window.addEventListener("keydown", (event) => {
      window.__keyLog.push({
        key: event.key,
        code: event.code,
        prevented: event.defaultPrevented,
        composing: event.isComposing,
      });
    }, false);
    function FakeSocket(url) {
      this.url = url;
      this.readyState = 0;
      const self = this;
      setTimeout(() => {
        self.readyState = 1;
        if (self.onopen) self.onopen({});
      }, 0);
    }
    FakeSocket.prototype.send = function (data) {
      try { window.__frames.push(JSON.parse(String(data))); }
      catch (e) { window.__frames.push({ raw: String(data) }); }
    };
    FakeSocket.prototype.close = function () { this.readyState = 3; };
    FakeSocket.CONNECTING = 0;
    FakeSocket.OPEN = 1;
    FakeSocket.CLOSING = 2;
    FakeSocket.CLOSED = 3;
    window.WebSocket = FakeSocket;
  });

  const page = await context.newPage();
  await page.goto(BASE + "/", { waitUntil: "domcontentloaded" });
  await page.waitForTimeout(400);
  await page.mouse.move(8, 8);

  const booted = await page.evaluate(() => !!window.WebUIEngine && !!window.WebUIEngine._getInstance());
  if (!booted) { bad("the engine did not boot from the webui-config meta"); await browser.close(); server.close(); return; }
  ok("engine booted from the served page");

  // the extension settles at boot; wait for its bind pass to mark the source.
  await page.waitForFunction(() => {
    const el = document.querySelector('[data-drag-source]');
    return !!(el && el.__webuiBound && el.__webuiBound['data-drag-source']);
  }, null, { timeout: 8000 }).catch(() => {});
  const extBound = await page.evaluate(() => {
    const el = document.querySelector('[data-drag-source]');
    return !!(el && el.__webuiBound && el.__webuiBound['data-drag-source']);
  });
  if (extBound) ok("the behavior extension installed and bound data-drag-source");
  else bad("the behavior extension did not bind data-drag-source (boot or fetch failed)");

  const frames = () => page.evaluate(() => window.__frames.slice());
  const clearFrames = () => page.evaluate(() => { window.__frames.length = 0; });

  // ---- modifier clicks ----
  async function clickWith(modifier, label) {
    await clearFrames();
    await page.locator("#mod-btn").click({ modifiers: [modifier] });
    await page.waitForTimeout(80);
    const list = await frames();
    const frame = list.find((f) => f.type === "event" && f.component === "mod" && f.event === "click");
    if (!frame) { bad(`${label}-click was not delivered (no click frame)`); return; }
    const key = modifier === "Meta" ? "metaKey" : modifier === "Control" ? "ctrlKey" : "shiftKey";
    if (frame.data && frame.data[key] === true) ok(`${label}-click delivered with ${key}=true`);
    else bad(`${label}-click frame is missing ${key}: ${JSON.stringify(frame.data)}`);
  }
  await clickWith("Shift", "Shift");
  await clickWith("Meta", "Cmd");
  // macOS turns a real Ctrl-click into a context click, so drive the modifier
  // delivery synthetically: the assertion is that the engine's old bailout no
  // longer swallows a ctrl-modified click on a wired component.
  const ctrlClick = await page.evaluate(() => {
    const btn = document.getElementById("mod-btn");
    const before = window.__frames.length;
    btn.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, ctrlKey: true }));
    const frame = window.__frames.slice(before).find((f) => f.type === "event" && f.component === "mod" && f.event === "click");
    return frame ? frame.data : null;
  });
  if (ctrlClick && ctrlClick.ctrlKey === true) ok("Ctrl-click delivered with ctrlKey=true (synthetic: macOS maps real Ctrl-click to a context click)");
  else bad(`Ctrl-click was not delivered with its modifier: ${JSON.stringify(ctrlClick)}`);

  // ---- the native-link bailout survives only for a real href ----
  const linkShift = await page.evaluate(() => {
    const link = document.getElementById("native-link");
    const before = window.__frames.length;
    const event = new MouseEvent("click", { bubbles: true, cancelable: true, shiftKey: true });
    const notPrevented = link.dispatchEvent(event);
    return { notPrevented, dispatched: window.__frames.length !== before };
  });
  if (linkShift.notPrevented && !linkShift.dispatched) ok("Shift-click on a native <a href> keeps the browser default and sends no frame");
  else bad(`the native-link modifier bailout is wrong: ${JSON.stringify(linkShift)}`);

  const linkPlain = await page.evaluate(() => {
    const link = document.getElementById("native-link");
    const before = window.__frames.length;
    const event = new MouseEvent("click", { bubbles: true, cancelable: true });
    const notPrevented = link.dispatchEvent(event);
    return { notPrevented, dispatched: window.__frames.length !== before };
  });
  if (!linkPlain.notPrevented && linkPlain.dispatched) ok("a plain click on the same native link is prevented and delivered");
  else bad(`the plain native-link click is wrong: ${JSON.stringify(linkPlain)}`);

  // ---- the declarative keymap ----
  await page.locator("#key-field").focus();
  async function pressChord(combo, action, label) {
    await clearFrames();
    await page.keyboard.press(combo);
    await page.waitForTimeout(80);
    const list = await frames();
    const frame = list.find((f) => f.type === "event" && f.event === "keymap" && f.data && f.data.action === action);
    const log = await page.evaluate(() => window.__keyLog.slice(-1)[0] || null);
    if (frame && log && log.prevented === true) {
      ok(`${label}: prevented synchronously in the keydown task and sent action "${action}"`);
    } else {
      bad(`${label}: prevented=${log && log.prevented}, frame=${JSON.stringify(frame || null)}`);
    }
    return frame;
  }
  const saveFrame = await pressChord("Meta+s", "save", "Mod+S");
  if (saveFrame && saveFrame.component === "editor" && saveFrame.data.key === "s" && saveFrame.data.code === "KeyS") {
    ok("the keymap frame carries the action, key and physical code");
  } else {
    bad(`the keymap frame shape is wrong: ${JSON.stringify(saveFrame)}`);
  }
  await pressChord("Meta+z", "undo", "Mod+Z");

  await clearFrames();
  await page.keyboard.press("Tab");
  await page.waitForTimeout(80);
  const tabFrame = (await frames()).find((f) => f.type === "event" && f.event === "keymap" && f.data && f.data.action === "next");
  const tabLog = await page.evaluate(() => window.__keyLog.slice(-1)[0] || null);
  const tabFocus = await page.evaluate(() => document.activeElement && document.activeElement.id);
  if (tabFrame && tabLog && tabLog.prevented === true && tabFocus === "key-field") {
    ok("Tab: prevented synchronously, focus did not move, action \"next\" sent");
  } else {
    bad(`Tab: prevented=${tabLog && tabLog.prevented}, focus=${tabFocus}, frame=${JSON.stringify(tabFrame || null)}`);
  }

  // ---- IME composition ----
  await clearFrames();
  const ime = await page.evaluate(() => {
    const field = document.getElementById("key-field");
    const before = window.__frames.length;
    const event = new KeyboardEvent("keydown", {
      key: "s", code: "KeyS", metaKey: true, isComposing: true,
      bubbles: true, cancelable: true,
    });
    const notPrevented = field.dispatchEvent(event);
    return { notPrevented, sent: window.__frames.length !== before };
  });
  if (ime.notPrevented && !ime.sent) ok("an IME composition keydown matches no chord and is not prevented");
  else bad(`the IME guard is wrong: ${JSON.stringify(ime)}`);

  // ---- keydown payload fields ----
  await page.locator("#key-field").focus();
  await clearFrames();
  await page.keyboard.press("a");
  await page.waitForTimeout(80);
  const keyFrame = (await frames()).find((f) => f.type === "event" && f.component === "keys" && f.event === "keydown");
  if (keyFrame && keyFrame.data.code === "KeyA" && keyFrame.data.repeat === false && keyFrame.data.isComposing === false) {
    ok("a keydown frame carries code, repeat and isComposing");
  } else {
    bad(`the keydown payload is missing the new fields: ${JSON.stringify(keyFrame && keyFrame.data)}`);
  }
  const repeatFrame = await page.evaluate(() => {
    const field = document.getElementById("key-field");
    const before = window.__frames.length;
    const event = new KeyboardEvent("keydown", { key: "a", code: "KeyA", repeat: true, bubbles: true, cancelable: true });
    field.dispatchEvent(event);
    return window.__frames.length > before;
  });
  await page.waitForTimeout(50);
  const repeated = (await frames()).find((f) => f.type === "event" && f.event === "keydown" && f.data && f.data.repeat === true);
  if (repeatFrame && repeated) ok("an auto-repeat keydown reports repeat=true");
  else bad("the auto-repeat keydown did not report repeat=true");

  // ---- multi-mime clipboard ----
  await page.locator("#copy-btn").click();
  await page.waitForTimeout(250);
  const toast = await page.evaluate(() => {
    const el = document.querySelector("[data-webui-toast]");
    return el ? el.textContent : null;
  });
  if (toast === "Copied") ok("the multi-mime copy reports Copied");
  else bad(`the copy toast read ${JSON.stringify(toast)}`);
  const clipboard = await page.evaluate(async () => {
    const items = await navigator.clipboard.read();
    const out = [];
    for (const item of items) {
      const entry = {};
      for (const type of item.types) {
        const blob = await item.getType(type);
        entry[type] = await blob.text();
      }
      out.push(entry);
    }
    return out;
  });
  const plain = clipboard.map((e) => e["text/plain"]).find((v) => typeof v === "string");
  const html = clipboard.map((e) => e["text/html"]).find((v) => typeof v === "string");
  if (plain === "hello" && typeof html === "string" && html.includes("<b>hello</b>")) {
    ok(`ClipboardItem carried text/plain + text/html (${clipboard.length} item(s))`);
  } else {
    bad(`the clipboard matrix is wrong: ${JSON.stringify(clipboard)}`);
  }

  // ---- cross-container drag ----
  async function dragCard(fromID, toSelector, edgeY) {
    const from = await page.locator(`#${fromID}`).boundingBox();
    const to = await page.locator(toSelector).boundingBox();
    if (!from || !to) return { error: "missing box" };
    await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
    await page.mouse.down();
    await page.mouse.move(from.x + from.width / 2 + 12, from.y + from.height / 2 + 12, { steps: 6 });
    await page.mouse.move(to.x + to.width / 2, edgeY === undefined ? to.y + to.height / 2 : to.y + edgeY, { steps: 14 });
    await page.waitForTimeout(80);
    const during = await page.evaluate(() => ({
      line: !!document.querySelector(".webui-drop-line"),
      active: !!document.querySelector("[data-drop-active]"),
      dragging: !!document.querySelector("[data-dragging]"),
    }));
    return { during, to, finish: async () => { await page.mouse.up(); await page.waitForTimeout(120); } };
  }

  await clearFrames();
  const drag = await dragCard("board-card-0-0", "#board-body-1");
  if (drag.during && drag.during.line && drag.during.active && drag.during.dragging) {
    ok("dragover paints the drop line, marks the target and the dragged card");
  } else {
    bad(`the drag affordances are wrong: ${JSON.stringify(drag.during)}`);
  }
  if (drag.finish) await drag.finish();
  const dropped = await page.evaluate(() => {
    const card = document.getElementById("board-card-0-0");
    const input = document.getElementById("board-cards");
    let map = null;
    try { map = JSON.parse(input.value); } catch (e) { map = null; }
    return {
      parent: card && card.parentElement ? card.parentElement.id : null,
      map,
      line: !!document.querySelector(".webui-drop-line"),
      dragging: card ? card.hasAttribute("data-dragging") : null,
      active: !!document.querySelector("[data-drop-active]"),
    };
  });
  const movedTo = dropped.map && dropped.map["board-body-1"] ? dropped.map["board-body-1"].includes("board-card-0-0") : false;
  const leftFrom = dropped.map && dropped.map["board-body-0"] ? !dropped.map["board-body-0"].includes("board-card-0-0") : false;
  if (dropped.parent === "board-body-1" && movedTo && leftFrom && !dropped.line && !dropped.dragging && !dropped.active) {
    ok("the card moved across columns and the arrangement input carries the whole board");
  } else {
    bad(`the cross-column drop is wrong: ${JSON.stringify(dropped)}`);
  }

  // ---- edge auto-scroll ----
  const scrollDrag = await dragCard("board-card-1-0", "#board-body-2", 116);
  const scrollDuring = await page.evaluate(() => document.getElementById("board-body-2").scrollTop);
  if (scrollDuring > 0) ok(`holding at the scrollable column's bottom edge auto-scrolled it (scrollTop=${scrollDuring})`);
  else bad(`edge auto-scroll did not move the column (scrollTop=${scrollDuring})`);
  if (scrollDrag.finish) {
    // a stationary pointer at the edge scrolls, but Chromium's hit test can
    // outlive the last dragover; nudge back into the column before releasing,
    // the way a reader does after scrolling to the drop point.
    await page.mouse.move(scrollDrag.to.x + scrollDrag.to.width / 2, scrollDrag.to.y + 60, { steps: 4 });
    await page.waitForTimeout(60);
    await scrollDrag.finish();
  }
  const afterScrollDrop = await page.evaluate(() => {
    const card = document.getElementById("board-card-1-0");
    return card && card.parentElement ? card.parentElement.id : null;
  });
  if (afterScrollDrop === "board-body-2") ok("the scrolled card dropped into the scrolled column");
  else bad(`the scrolled drop landed in ${afterScrollDrop}`);

  await browser.close();
}

await main();
server.close();
console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
