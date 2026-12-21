#!/usr/bin/env node
// designer/dialog-probe.mjs — the native <dialog> data-dialog driver contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server): a modal
// <dialog data-dialog> fixture mounts, the kernel's data-dialog behavior
// remembers the opener and calls showModal(), and the browser owns Escape,
// focus containment, the inert background and ::backdrop (native showModal does
// NOT lock viewport scroll — see the note below).
//
// Matrix (per engine):
//   (a) on mount the dialog is open as a modal (showModal, :modal)
//   (b) Escape closes it (native cancel -> close)
//   (c) a backdrop click (a click whose target is the dialog itself) closes it
//   (d) focus returns to the opener after close
//   (e) the close event sends one frame: type=event, component=lb,
//       data.targetId="lb-close"
//   (f) the background is inert while the modal is open (a programmatic focus
//       on the opener is refused and a real pointer click at the opener's
//       position never reaches it). note: native showModal() does NOT lock
//       viewport scroll — measured: a wheel over the backdrop scrolls the page
//       in both chromium and webkit — so the driver does not claim a scroll
//       lock the browser lacks.
//
// Usage: node designer/dialog-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = join(ROOT, "designer", "assets", "webui-kernel.js");
const engine = readFileSync(KERNEL, "utf8");

// a deterministic websocket seam: the engine's ws client talks to a fake that
// records every sent frame, so the close-event frame is assertable without a
// listening socket.
const FAKE_WS = `
window.__webuiSent = [];
(function () {
  function FakeWebSocket(url) {
    this.url = url;
    this.readyState = 1;
    this.binaryType = '';
    this.onopen = null;
    this.onmessage = null;
    this.onclose = null;
    this.onerror = null;
    var self = this;
    setTimeout(function () { if (typeof self.onopen === 'function') { self.onopen(); } }, 0);
  }
  FakeWebSocket.CONNECTING = 0;
  FakeWebSocket.OPEN = 1;
  FakeWebSocket.CLOSING = 2;
  FakeWebSocket.CLOSED = 3;
  FakeWebSocket.prototype.send = function (data) {
    if (typeof data === 'string') {
      try { window.__webuiSent.push(JSON.parse(data)); } catch (e) { }
    }
  };
  FakeWebSocket.prototype.close = function () { this.readyState = 3; };
  window.WebSocket = FakeWebSocket;
})();
`;

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'>`;

// the fixture is the modal WebUILightbox markup the component renders (with a
// wired identity, so the close event is dispatched) plus an opener button and
// a tall body so a wheel over the backdrop is measurable (it scrolls: native
// showModal keeps the page scrollable, so the probe does not assert a lock).
const BODY = `
<button id="opener" type="button">Open</button>
<dialog class="lightbox lightbox--modal" data-dialog data-component-id="lb" data-event="click" data-dialog-close="lb-close" aria-label="Viewer"><div class="lightbox__stage"><img alt="viewer"></div></dialog>
<div id="spacer" style="height:3000px"></div>
`;

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) {
    pass++;
    console.log(`    PASS ${name}`);
  } else {
    fail++;
    console.log(`    FAIL ${name}${detail ? " — " + detail : ""}`);
  }
};

async function openPage(browser, body) {
  const context = await browser.newContext();
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  await page.setContent(`<!doctype html><html><head>${HEAD}</head><body>${body || BODY}</body></html>`);
  if (!body) {
    // the opener is focused before the engine mounts, so the driver records it.
    await page.evaluate(() => document.getElementById("opener").focus());
  }
  await page.addScriptTag({ content: FAKE_WS });
  await page.addScriptTag({ content: engine });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 10000 }
  );
  return { page, context, pageErrors };
}

const eventFrames = (page) =>
  page.evaluate(() => (window.__webuiSent || []).filter((m) => m && m.type === "event"));

const closeFrameMatches = (frames) =>
  frames.length === 1 &&
  frames[0].component === "lb" &&
  frames[0].event === "click" &&
  frames[0].data &&
  frames[0].data.targetId === "lb-close";

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    // (a) mount opens the dialog as a modal.
    const run = await openPage(browser);
    let state = await run.page.evaluate(() => {
      const d = document.querySelector("dialog[data-dialog]");
      let modal = false;
      try { modal = d.matches(":modal"); } catch (e) { modal = false; }
      return { open: d.open, modal, focused: d.contains(document.activeElement) };
    });
    check("mount opens the dialog as a modal", state.open === true && state.modal === true, JSON.stringify(state));
    check("showModal moves focus into the dialog", state.focused === true, JSON.stringify(state));

    // (f) the inert background: focus on the opener is refused while modal.
    const focusRefused = await run.page.evaluate(() => {
      const opener = document.getElementById("opener");
      opener.focus();
      const d = document.querySelector("dialog[data-dialog]");
      return {
        focusedOpener: document.activeElement === opener,
        inside: d.contains(document.activeElement),
        open: d.open,
      };
    });
    check(
      "background focus is refused while the modal is open",
      focusRefused.open === true && focusRefused.focusedOpener === false && focusRefused.inside === true,
      JSON.stringify(focusRefused)
    );

    // (b) Escape closes natively, (d) focus returns, (e) one close frame.
    await run.page.keyboard.press("Escape");
    await run.page.waitForFunction("!document.querySelector('dialog[data-dialog]').open", null, { timeout: 5000 }).catch(() => {});
    state = await run.page.evaluate(() => ({
      open: document.querySelector("dialog[data-dialog]").open,
      active: document.activeElement && document.activeElement.id,
    }));
    check("Escape closes the dialog", state.open === false, JSON.stringify(state));
    await run.page.waitForTimeout(50);
    const escapedFrames = await eventFrames(run.page);
    check("close event sends the declared event with targetId=lb-close", closeFrameMatches(escapedFrames), JSON.stringify(escapedFrames));
    check("focus returns to the opener after Escape", state.active === "opener", JSON.stringify(state));
    check("no page errors in the escape run", run.pageErrors.length === 0, run.pageErrors.join("; "));
    await run.context.close();

    // (c) backdrop click closes the dialog and sends the same close frame.
    const backdrop = await openPage(browser);
    await backdrop.page.evaluate(() => window.__webuiSent.length = 0);
    const box = await backdrop.page.evaluate(() => {
      const r = document.querySelector("dialog[data-dialog]").getBoundingClientRect();
      return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, w: window.innerWidth, h: window.innerHeight };
    });
    // click a point on the backdrop, outside the dialog box.
    const target = box.left > 4 ? { x: 2, y: 2 } : { x: Math.min(box.w - 2, box.right + 4), y: Math.min(box.h - 2, box.bottom + 4) };
    await backdrop.page.mouse.click(target.x, target.y);
    await backdrop.page.waitForFunction("!document.querySelector('dialog[data-dialog]').open", null, { timeout: 5000 }).catch(() => {});
    await backdrop.page.waitForTimeout(50);
    state = await backdrop.page.evaluate(() => ({
      open: document.querySelector("dialog[data-dialog]").open,
      active: document.activeElement && document.activeElement.id,
    }));
    const backdropFrames = await eventFrames(backdrop.page);
    check("backdrop click closes the dialog", state.open === false, JSON.stringify(state));
    check("backdrop close sends the declared event with targetId=lb-close", closeFrameMatches(backdropFrames), JSON.stringify(backdropFrames));
    check("focus returns to the opener after backdrop close", state.active === "opener", JSON.stringify(state));
    check("no page errors in the backdrop run", backdrop.pageErrors.length === 0, backdrop.pageErrors.join("; "));
    await backdrop.context.close();

    // (f) pointer inertness: a real click at the opener's position is
    // intercepted by the modal's top layer — the opener never hears it — and
    // the click lands on the backdrop, which closes the dialog.
    const inertRun = await openPage(browser);
    await inertRun.page.evaluate(() => {
      window.__openerClicks = 0;
      document.getElementById("opener").addEventListener("click", () => { window.__openerClicks++; });
    });
    const openerBox = await inertRun.page.evaluate(() => {
      const r = document.getElementById("opener").getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    });
    await inertRun.page.mouse.click(openerBox.x, openerBox.y);
    await inertRun.page.waitForTimeout(120);
    const inert = await inertRun.page.evaluate(() => ({
      clicks: window.__openerClicks,
      open: document.querySelector("dialog[data-dialog]").open,
    }));
    check("a pointer click at the opener position never reaches the opener", inert.clicks === 0, JSON.stringify(inert));
    await inertRun.context.close();

    // a click inside the dialog content must not close it.
    const inner = await openPage(browser);
    await inner.page.evaluate(() => window.__webuiSent.length = 0);
    await inner.page.click("dialog[data-dialog] .lightbox__stage img", { force: true });
    await inner.page.waitForTimeout(80);
    state = await inner.page.evaluate(() => ({ open: document.querySelector("dialog[data-dialog]").open }));
    const innerFrames = await eventFrames(inner.page);
    const innerClosed = innerFrames.some((f) => f.data && f.data.targetId === "lb-close");
    check(
      "a click inside the dialog leaves it open and sends no close frame",
      state.open === true && !innerClosed,
      JSON.stringify({ state, innerFrames })
    );
    await inner.context.close();

    // the zero-js close: a bare `<form method="dialog">` button closes the
    // dialog natively with no component wiring (the `onNavigate == nil` shape).
    const zero = await openPage(browser, `
<dialog id="zero" class="lightbox lightbox--modal" data-dialog aria-label="Viewer"><div class="lightbox__stage"></div><form method="dialog"><button class="lightbox__close" aria-label="Close">×</button></form></dialog>
`);
    const zeroOpen = await zero.page.evaluate(() => document.getElementById("zero").open);
    await zero.page.click("#zero .lightbox__close");
    await zero.page.waitForFunction("!document.getElementById('zero').open", null, { timeout: 5000 }).catch(() => {});
    const zeroState = await zero.page.evaluate(() => ({ open: document.getElementById("zero").open }));
    check("form method=dialog close works with no component wiring", zeroOpen === true && zeroState.open === false, JSON.stringify({ zeroOpen, zeroState }));
    await zero.context.close();
  } finally {
    await browser.close();
  }
}

try {
  await runSuite(chromium, "chromium");
  await runSuite(webkit, "webkit");
} catch (error) {
  fail++;
  console.error("PROBE ERROR", error && error.stack ? error.stack : error);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
