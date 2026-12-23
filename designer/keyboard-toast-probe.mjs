#!/usr/bin/env node
// designer/keyboard-toast-probe.mjs — the S-B08 kernel hook contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server), with the
// shipped sheet (designer/assets/design-system.css) injected as a <style> so
// the computed pointer-events/placement values are the real rules. A fake
// WebSocket installed before the engine script records every sent frame.
//
// Matrix (per engine):
//   (a) palette: the input takes focus on mount (data-focus-on-appear);
//       Enter on a focused [data-key-activate] row sends one event frame with
//       component=root and data.targetId=row; Space does too; a native
//       <button data-key-activate> still sends exactly one click (the hook
//       steps aside for native activation).
//   (b) data-submit-on-enter: "plain" submits on Enter and Shift+Enter inserts
//       a newline; "meta" submits on Control/Meta+Enter and plain Enter does
//       not; the bare attribute submits a single-line input on Enter (a form
//       with two fields and no submit button, so the implicit-submission rule
//       cannot explain the submit); data-prevent-enter="false" opts out.
//   (c) data-toast-expire: a toast with "80" is removed after ~80 ms; 0 and an
//       absent value arm no timer; a wired toast dispatches one close event
//       (component + data.targetId = the toast root id) before it is removed.
//   (d) .toast-stack is click-through: computed pointer-events none on the
//       stack and auto on its child, the stack is fixed; a click in the gap
//       between two toasts reaches a button underneath, a click on a toast
//       does not.
//   (e) the overlay doors (WA-G1-fix): the css tooltip hover door, the placed
//       dropdown's native popover, the fail-closed menu submenu (no nested
//       panel) and the fail-closed Dialog shell (no promotion).
//
// Usage: node designer/keyboard-toast-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = join(ROOT, "designer", "assets", "webui-kernel.js");
const SHEET = join(ROOT, "designer", "assets", "design-system.css");
const engine = readFileSync(KERNEL, "utf8");
const sheet = readFileSync(SHEET, "utf8");

// a deterministic websocket seam: the engine's ws client talks to a fake that
// records every sent frame.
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

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'><style>${sheet}</style>`;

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
  const context = await browser.newContext({ viewport: { width: 1000, height: 700 } });
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  await page.setContent(`<!doctype html><html><head>${HEAD}</head><body>${body}</body></html>`);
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

const clickFrameMatches = (frames, component, targetId) =>
  frames.length === 1 &&
  frames[0].component === component &&
  frames[0].event === "click" &&
  frames[0].data &&
  frames[0].data.targetId === targetId;

const PALETTE_BODY = `
<div class="command-palette" id="cp" data-component-id="cp" data-event="click" data-dismiss data-filter-list role="dialog" aria-modal="true">
  <div class="command-palette__input"><input id="cp-input" type="text" placeholder="Type" aria-label="Type" data-focus-on-appear></div>
  <div class="command-palette__results" data-roving data-filter-panel role="listbox">
    <div class="command-palette__group">
      <div class="command-palette__group-label">File</div>
      <div class="command-palette__item" id="cp-cmd-0" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">Open</span></div>
      <div class="command-palette__item" id="cp-cmd-1" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">Close</span></div>
    </div>
  </div>
</div>
`;

// (a) data-key-activate + data-focus-on-appear.
async function paletteChecks(browser) {
  const run = await openPage(browser, PALETTE_BODY);
  const focusState = await run.page.evaluate(() => ({
    active: document.activeElement && document.activeElement.id,
    isInput: document.activeElement === document.getElementById("cp-input"),
  }));
  check(
    "palette: the input takes focus on mount (data-focus-on-appear)",
    focusState.isInput === true && focusState.active === "cp-input",
    JSON.stringify(focusState)
  );

  await run.page.focus("#cp-cmd-0");
  await run.page.keyboard.press("Enter");
  await run.page.waitForTimeout(80);
  const enterFrames = await eventFrames(run.page);
  check(
    "palette: Enter on a [data-key-activate] row sends one click event with targetId=cp-cmd-0",
    clickFrameMatches(enterFrames, "cp", "cp-cmd-0"),
    JSON.stringify(enterFrames)
  );

  await run.page.evaluate(() => { window.__webuiSent.length = 0; });
  await run.page.focus("#cp-cmd-1");
  await run.page.keyboard.press("Space");
  await run.page.waitForTimeout(80);
  const spaceFrames = await eventFrames(run.page);
  check(
    "palette: Space on a [data-key-activate] row sends one click event with targetId=cp-cmd-1",
    clickFrameMatches(spaceFrames, "cp", "cp-cmd-1"),
    JSON.stringify(spaceFrames)
  );

  check("palette: no page errors", run.pageErrors.length === 0, run.pageErrors.join("; "));
  await run.context.close();

  // the palette as a native popover panel (WA-11b): the bind pass runs while
  // the panel is still hidden, so the bridge's focus pass after showPopover()
  // is what lands focus on the input (WA-16 fix).
  const popoverPalette = await openPage(browser, `
<div class="command-palette" id="cp" data-component-id="cp" data-event="click" data-events="click,input" popover data-popover role="dialog" aria-modal="true">
  <div class="command-palette__input"><input id="cp-input" type="text" placeholder="Type" aria-label="Type" data-focus-on-appear></div>
  <div class="command-palette__results" data-roving role="listbox">
    <div class="command-palette__item" id="cp-cmd-0" tabindex="-1" role="option" aria-selected="false" data-key-activate><span class="command-palette__item-label">Open</span></div>
  </div>
</div>
`);
  await popoverPalette.page.waitForTimeout(160);
  const popFocus = await popoverPalette.page.evaluate(() => ({
    open: document.getElementById("cp").matches(":popover-open"),
    active: document.activeElement && document.activeElement.id,
    isInput: document.activeElement === document.getElementById("cp-input"),
  }));
  check(
    "palette popover: the panel opens and its input takes focus at open (the bridge focus pass)",
    popFocus.open === true && popFocus.isInput === true && popFocus.active === "cp-input",
    JSON.stringify(popFocus)
  );
  check(
    "palette popover: no page errors",
    popoverPalette.pageErrors.length === 0,
    popoverPalette.pageErrors.join("; ")
  );
  await popoverPalette.context.close();

  // a native button already activates on Enter/Space: the hook must not double it.
  const native = await openPage(browser, `
<button id="nat" type="button" data-key-activate data-component-id="nb" data-event="click">go</button>
`);
  await native.page.focus("#nat");
  await native.page.keyboard.press("Enter");
  await native.page.waitForTimeout(80);
  const nativeEnter = await eventFrames(native.page);
  check(
    "native button: Enter sends exactly one click (the hook steps aside)",
    nativeEnter.length === 1 && nativeEnter[0].component === "nb",
    JSON.stringify(nativeEnter)
  );
  await native.page.evaluate(() => { window.__webuiSent.length = 0; });
  await native.page.keyboard.press("Space");
  await native.page.waitForTimeout(80);
  const nativeSpace = await eventFrames(native.page);
  check(
    "native button: Space sends exactly one click (the hook steps aside)",
    nativeSpace.length === 1 && nativeSpace[0].component === "nb",
    JSON.stringify(nativeSpace)
  );
  check("native button: no page errors", native.pageErrors.length === 0, native.pageErrors.join("; "));
  await native.context.close();

  // data-focus-on-appear's guard: a live field outside the element keeps focus
  // (no yank mid-typing); a focused button does not block the appear.
  const addAppear = () => {
    const el = document.createElement("div");
    el.id = "appear";
    el.tabIndex = -1;
    el.setAttribute("data-focus-on-appear", "");
    el.textContent = "appear";
    document.body.appendChild(el);
    window.WebUIEngine._getInstance().behaviors.apply(document);
    return { active: document.activeElement && document.activeElement.id };
  };
  const liveField = await openPage(browser, `<input id="live" type="text" value="keep me">`);
  await liveField.page.focus("#live");
  const liveValue = await liveField.page.evaluate(addAppear);
  check(
    "focus-on-appear: a live field outside keeps focus (no yank mid-typing)",
    liveValue.active === "live",
    JSON.stringify(liveValue)
  );
  await liveField.context.close();

  const fromButton = await openPage(browser, `<button id="trigger" type="button">open</button>`);
  await fromButton.page.focus("#trigger");
  const fromButtonState = await fromButton.page.evaluate(addAppear);
  check(
    "focus-on-appear: a focused button does not block the appear (the palette-from-a-button case)",
    fromButtonState.active === "appear",
    JSON.stringify(fromButtonState)
  );
  await fromButton.context.close();
}

// (b) data-submit-on-enter.
async function submitChecks(browser) {
  const armSubmitCounter = (page) =>
    page.evaluate(() => {
      window.__submits = 0;
      document.addEventListener(
        "submit",
        (e) => {
          window.__submits++;
          e.preventDefault();
        },
        true
      );
    });

  // plain: Enter submits, Shift+Enter inserts a newline.
  const plain = await openPage(browser, `
<form id="f1" class="composer" data-component-id="comp" data-event="submit">
  <textarea id="t-plain" name="message" data-submit-on-enter="plain"></textarea>
</form>`);
  await armSubmitCounter(plain.page);
  await plain.page.focus("#t-plain");
  await plain.page.keyboard.type("hello");
  await plain.page.keyboard.press("Enter");
  await plain.page.waitForTimeout(60);
  let state = await plain.page.evaluate(() => ({
    submits: window.__submits,
    value: document.getElementById("t-plain").value,
  }));
  check('submit-on-enter="plain": Enter submits the form', state.submits === 1, JSON.stringify(state));
  await plain.page.keyboard.press("Shift+Enter");
  await plain.page.keyboard.type("world");
  await plain.page.waitForTimeout(60);
  state = await plain.page.evaluate(() => ({
    submits: window.__submits,
    value: document.getElementById("t-plain").value,
  }));
  check(
    'submit-on-enter="plain": Shift+Enter inserts a newline and does not submit',
    state.submits === 1 && state.value === "hello\nworld",
    JSON.stringify(state)
  );
  check("submit-on-enter plain: no page errors", plain.pageErrors.length === 0, plain.pageErrors.join("; "));
  await plain.context.close();

  // meta: plain Enter inserts a newline; Control/Meta+Enter submits.
  const meta = await openPage(browser, `
<form id="f2" data-component-id="comp2" data-event="submit">
  <textarea id="t-meta" name="message" data-submit-on-enter="meta"></textarea>
</form>`);
  await armSubmitCounter(meta.page);
  await meta.page.focus("#t-meta");
  await meta.page.keyboard.type("hi");
  await meta.page.keyboard.press("Enter");
  await meta.page.waitForTimeout(60);
  state = await meta.page.evaluate(() => ({
    submits: window.__submits,
    value: document.getElementById("t-meta").value,
  }));
  check(
    'submit-on-enter="meta": plain Enter inserts a newline and does not submit',
    state.submits === 0 && state.value === "hi\n",
    JSON.stringify(state)
  );
  await meta.page.keyboard.press("Control+Enter");
  await meta.page.waitForTimeout(60);
  let submits = await meta.page.evaluate(() => window.__submits);
  check('submit-on-enter="meta": Control+Enter submits', submits === 1, `submits=${submits}`);
  await meta.page.keyboard.press("Meta+Enter");
  await meta.page.waitForTimeout(60);
  submits = await meta.page.evaluate(() => window.__submits);
  check('submit-on-enter="meta": Meta+Enter submits', submits === 2, `submits=${submits}`);
  check("submit-on-enter meta: no page errors", meta.pageErrors.length === 0, meta.pageErrors.join("; "));
  await meta.context.close();

  // the bare attribute on a single-line input. two fields and no submit button
  // so the browser's implicit-submission rule cannot fire without the hook.
  const bare = await openPage(browser, `
<form id="f3" data-component-id="comp3" data-event="submit">
  <input id="i-bare" type="text" data-submit-on-enter>
  <input id="i-other" type="text">
</form>`);
  await armSubmitCounter(bare.page);
  await bare.page.focus("#i-bare");
  await bare.page.keyboard.type("x");
  await bare.page.keyboard.press("Enter");
  await bare.page.waitForTimeout(60);
  submits = await bare.page.evaluate(() => window.__submits);
  check("submit-on-enter (bare): Enter on a single-line input submits", submits === 1, `submits=${submits}`);
  check("submit-on-enter bare: no page errors", bare.pageErrors.length === 0, bare.pageErrors.join("; "));
  await bare.context.close();

  // data-prevent-enter="false" opts out (and proves the baseline form does not
  // submit on Enter by itself).
  const optOut = await openPage(browser, `
<form id="f4" data-component-id="comp4" data-event="submit">
  <input id="i-off" type="text" data-submit-on-enter data-prevent-enter="false">
  <input id="i-other" type="text">
</form>`);
  await armSubmitCounter(optOut.page);
  await optOut.page.focus("#i-off");
  await optOut.page.keyboard.type("x");
  await optOut.page.keyboard.press("Enter");
  await optOut.page.waitForTimeout(80);
  submits = await optOut.page.evaluate(() => window.__submits);
  check(
    'submit-on-enter with data-prevent-enter="false": Enter does not submit',
    submits === 0,
    `submits=${submits}`
  );
  await optOut.context.close();
}

// (c) data-toast-expire.
async function toastChecks(browser) {
  const run = await openPage(browser, `
<div class="toast-stack toast-stack--top-trailing" aria-live="polite">
  <div id="toast-80" class="toast toast--info" data-dismiss role="alert" data-toast-expire="80">eighty</div>
  <div id="toast-zero" class="toast toast--info" data-dismiss role="alert" data-toast-expire="0">zero</div>
  <div id="toast-none" class="toast toast--info" data-dismiss role="alert">none</div>
</div>`);
  const atMount = await run.page.evaluate(() => ({
    eighty: !!document.getElementById("toast-80"),
    zero: !!document.getElementById("toast-zero"),
    none: !!document.getElementById("toast-none"),
  }));
  check(
    "toast-expire: every toast is present at mount",
    atMount.eighty && atMount.zero && atMount.none,
    JSON.stringify(atMount)
  );
  await run.page
    .waitForFunction("!document.getElementById('toast-80')", null, { timeout: 2000 })
    .catch(() => {});
  await run.page.waitForTimeout(250);
  const after = await run.page.evaluate(() => ({
    eighty: !!document.getElementById("toast-80"),
    zero: !!document.getElementById("toast-zero"),
    none: !!document.getElementById("toast-none"),
  }));
  check('toast-expire="80": the toast is gone after ~80 ms', after.eighty === false, JSON.stringify(after));
  check(
    "toast-expire: a 0 or absent value arms no timer",
    after.zero === true && after.none === true,
    JSON.stringify(after)
  );
  check("toast-expire: no page errors", run.pageErrors.length === 0, run.pageErrors.join("; "));
  await run.context.close();

  // a wired toast: one close event names the toast root, then the toast goes.
  const wired = await openPage(browser, `
<div id="wired" class="toast toast--info" data-dismiss role="alert" data-toast-expire="60"><button class="toast__close" data-dismiss data-component-id="c9" data-event="click" aria-label="Dismiss">&times;</button></div>`);
  await wired.page
    .waitForFunction("!document.getElementById('wired')", null, { timeout: 2000 })
    .catch(() => {});
  await wired.page.waitForTimeout(80);
  const gone = await wired.page.evaluate(() => !document.getElementById("wired"));
  const frames = await eventFrames(wired.page);
  check(
    "toast-expire: a wired toast sends one close event (component=c9, targetId=wired) and is removed",
    gone === true && clickFrameMatches(frames, "c9", "wired"),
    JSON.stringify({ gone, frames })
  );
  check("toast-expire wired: no page errors", wired.pageErrors.length === 0, wired.pageErrors.join("; "));
  await wired.context.close();
}

// (d) the stack never blocks what is behind it.
async function pointerChecks(browser) {
  const run = await openPage(browser, `
<button id="under" type="button" style="position:fixed;left:0;top:0;width:100vw;height:100vh;z-index:0">under</button>
<div class="toast-stack toast-stack--top-trailing" aria-live="polite">
  <div id="t1" class="toast toast--info" data-dismiss role="alert">one</div>
  <div id="t2" class="toast toast--info" data-dismiss role="alert">two</div>
</div>`);
  await run.page.evaluate(() => {
    window.__underClicks = 0;
    document.getElementById("under").addEventListener("click", () => { window.__underClicks++; });
  });
  const styles = await run.page.evaluate(() => {
    const stack = document.querySelector(".toast-stack");
    const toast = document.getElementById("t1");
    const style = getComputedStyle(stack);
    return {
      stack: style.pointerEvents,
      toast: getComputedStyle(toast).pointerEvents,
      position: style.position,
      zIndex: style.zIndex,
    };
  });
  check(
    ".toast-stack: computed pointer-events none on the stack, auto on the toast, fixed placement",
    styles.stack === "none" && styles.toast === "auto" && styles.position === "fixed",
    JSON.stringify(styles)
  );

  const geometry = await run.page.evaluate(() => {
    const a = document.getElementById("t1").getBoundingClientRect();
    const b = document.getElementById("t2").getBoundingClientRect();
    return {
      gap: b.top - a.bottom,
      gapX: a.left + a.width / 2,
      gapY: (a.bottom + b.top) / 2,
      toastX: a.left + a.width / 2,
      toastY: a.top + a.height / 2,
    };
  });
  check(".toast-stack: two stacked toasts leave a gap to click through", geometry.gap > 0, JSON.stringify(geometry));
  await run.page.mouse.click(geometry.gapX, geometry.gapY);
  await run.page.waitForTimeout(80);
  let underClicks = await run.page.evaluate(() => window.__underClicks);
  check(
    ".toast-stack: a click in the stack's gap reaches the button underneath",
    underClicks === 1,
    `underClicks=${underClicks}`
  );
  await run.page.mouse.click(geometry.toastX, geometry.toastY);
  await run.page.waitForTimeout(80);
  underClicks = await run.page.evaluate(() => window.__underClicks);
  check(
    ".toast-stack: a click on a toast stays on the toast (pointer-events auto)",
    underClicks === 1,
    `underClicks=${underClicks}`
  );
  check(".toast-stack: no page errors", run.pageErrors.length === 0, run.pageErrors.join("; "));
  await run.context.close();
}

// (e) the WA-G1-fix overlay doors: the component markup each swift door emits
//     is mounted verbatim and measured in the real DOM with the shipped sheet
//     and kernel.
//     - WebUITooltip (V1): the css hover door — the bubble has no anchor
//       attribute and reveals on hover and on keyboard focus inside the
//       container (opacity 0 -> 1).
//     - WebUIDropdown(placement:) (V2): the panel is a native popover the
//       trigger's `popovertarget` opens (`:popover-open`, painted), Escape
//       closes it, and the server-open `data-popover` state is shown at boot.
//     - Menu(items: submenuItems:) (V3): the nested panel is not in the tree —
//       one row child, no haspopup, no nested panel, no inline expansion.
//     - Dialog(overlayClass: "modal-overlay") (V5): the markup-only shell is
//       not promoted — no `<dialog data-dialog>`, no `:modal`.
const OVERLAY_DOOR_BODY = `
<div class="tooltip-container" id="tt" aria-describedby="tt-tip">
  <button id="tt-btn" type="button">Hover</button>
  <div class="tooltip tooltip--top" id="tt-tip" role="tooltip"><span class="tooltip__arrow"></span><span class="tooltip__text">Tip</span></div>
</div>
<div class="dropdown" id="dd-root">
  <button class="dropdown__trigger" id="dd" popovertarget="dd-panel" aria-haspopup="menu" aria-controls="dd-panel" aria-expanded="false">Options<span class="dropdown__chevron">\u25be</span></button>
  <div class="dropdown__panel" id="dd-panel" popover data-anchor="bottom start 4 flip 8"><button type="button">One</button></div>
</div>
<div class="dropdown dropdown--open" id="dd2-root">
  <button class="dropdown__trigger" id="dd2" popovertarget="dd2-panel" aria-haspopup="menu" aria-controls="dd2-panel" aria-expanded="true">Options<span class="dropdown__chevron">\u25be</span></button>
  <div class="dropdown__panel" id="dd2-panel" popover data-popover data-anchor="bottom start 4 flip 8"><button type="button">Two</button></div>
</div>
<div class="menu" id="mm" role="menu"><button class="menu__item" type="button" id="mm-item-0" role="menuitem"><span class="menu__label">File</span></button></div>
`;

const FAIL_CLOSED_DIALOG_BODY = `
<div class="modal-overlay" id="dlg"><div class="modal" role="dialog" aria-modal="true" aria-labelledby="dlg-title" data-focus-into="dlg-field"><h2 id="dlg-title">Confirm</h2><input id="dlg-field" type="text"></div></div>
`;

async function overlayDoorChecks(browser) {
  const run = await openPage(browser, OVERLAY_DOOR_BODY);
  const page = run.page;

  const readTooltip = () =>
    page.evaluate(() => {
      const el = document.getElementById("tt-tip");
      const style = getComputedStyle(el);
      return {
        opacity: Number(style.opacity),
        display: style.display,
        anchor: el.hasAttribute("data-anchor"),
        hoverMark: !!document.querySelector("[data-overlay-hover]"),
      };
    });
  const pollTooltipOpacity = async (want) => {
    let last = null;
    for (let i = 0; i < 40; i++) {
      last = await readTooltip();
      if (last.opacity === want) return { ok: true, ...last };
      await page.waitForTimeout(25);
    }
    return { ok: false, ...(last || {}) };
  };

  const atRest = await readTooltip();
  check(
    "tooltip css door: at rest the bubble is laid out, transparent and carries no anchor attribute",
    atRest.display !== "none" && atRest.opacity === 0 && atRest.anchor === false && atRest.hoverMark === false,
    JSON.stringify(atRest)
  );

  await page.hover("#tt-btn");
  const hovered = await pollTooltipOpacity(1);
  check("tooltip css door: hovering the content reveals the bubble (opacity 1)", hovered.ok === true, JSON.stringify(hovered));

  await page.mouse.move(950, 650);
  const away = await pollTooltipOpacity(0);
  check("tooltip css door: moving away hides the bubble again (opacity 0)", away.ok === true, JSON.stringify(away));

  await page.focus("#tt-btn");
  const focused = await pollTooltipOpacity(1);
  check("tooltip css door: keyboard focus inside the container reveals the bubble", focused.ok === true, JSON.stringify(focused));
  await page.evaluate(() => { document.activeElement && document.activeElement.blur(); });
  await pollTooltipOpacity(0);

  const serverOpen = await page.evaluate(() => {
    const panel = document.getElementById("dd2-panel");
    return {
      open: panel.matches(":popover-open"),
      display: getComputedStyle(panel).display,
      marker: panel.hasAttribute("data-popover"),
    };
  });
  check(
    "dropdown placement: the server-open panel is a native popover shown at boot (data-popover -> showPopover)",
    serverOpen.open === true && serverOpen.display === "block" && serverOpen.marker === true,
    JSON.stringify(serverOpen)
  );

  const beforeClick = await page.evaluate(() => {
    const panel = document.getElementById("dd-panel");
    const trigger = document.getElementById("dd");
    return {
      open: panel.matches(":popover-open"),
      display: getComputedStyle(panel).display,
      target: trigger.getAttribute("popovertarget"),
      popover: panel.hasAttribute("popover"),
    };
  });
  check(
    "dropdown placement: the closed panel is a native popover named by the trigger's popovertarget",
    beforeClick.open === false && beforeClick.display === "none" && beforeClick.target === "dd-panel" && beforeClick.popover === true,
    JSON.stringify(beforeClick)
  );

  await page.click("#dd");
  await page.waitForTimeout(150);
  const opened = await page.evaluate(() => {
    const panel = document.getElementById("dd-panel");
    const rect = panel.getBoundingClientRect();
    return {
      open: panel.matches(":popover-open"),
      display: getComputedStyle(panel).display,
      width: rect.width,
      height: rect.height,
      anchorMode: panel.getAttribute("data-webui-anchor-mode"),
    };
  });
  check(
    "dropdown placement: clicking the trigger opens the panel as a native popover (:popover-open, painted)",
    opened.open === true && opened.display === "block" && opened.width > 0 && opened.height > 0,
    JSON.stringify(opened)
  );

  await page.keyboard.press("Escape");
  await page.waitForTimeout(150);
  const closed = await page.evaluate(() => {
    const panel = document.getElementById("dd-panel");
    return { open: panel.matches(":popover-open"), display: getComputedStyle(panel).display };
  });
  check(
    "dropdown placement: Escape closes the panel (the browser owns the popover)",
    closed.open === false && closed.display === "none",
    JSON.stringify(closed)
  );

  const menu = await page.evaluate(() => {
    const root = document.getElementById("mm");
    const row = document.getElementById("mm-item-0");
    return {
      children: root.children.length,
      submenuPanels: document.querySelectorAll(".menu--submenu, [data-submenu-for]").length,
      hasPopup: root.querySelectorAll("[aria-haspopup]").length,
      popoverTarget: row.hasAttribute("popovertarget"),
      text: root.textContent.trim(),
    };
  });
  check(
    "menu submenu (fail-closed): one row child, no nested panel, no popup pair — no inline expansion",
    menu.children === 1 && menu.submenuPanels === 0 && menu.hasPopup === 0 && menu.popoverTarget === false && menu.text === "File",
    JSON.stringify(menu)
  );
  check("overlay doors: no page errors", run.pageErrors.length === 0, run.pageErrors.join("; "));
  await run.context.close();

  // V5: the markup-only Dialog shell is not promoted by the dialog bridge.
  const dlg = await openPage(browser, FAIL_CLOSED_DIALOG_BODY);
  await dlg.page.waitForTimeout(200);
  const shell = await dlg.page.evaluate(() => {
    const overlay = document.getElementById("dlg");
    const card = overlay.querySelector('[role="dialog"]');
    return {
      tag: overlay.tagName,
      dataDialog: overlay.hasAttribute("data-dialog"),
      dialogs: document.querySelectorAll("dialog").length,
      modal: document.querySelectorAll("dialog:modal").length,
      role: card ? card.getAttribute("role") : null,
      ariaModal: card ? card.getAttribute("aria-modal") : null,
      labelledby: card ? card.getAttribute("aria-labelledby") : null,
      focusInto: card ? card.getAttribute("data-focus-into") : null,
    };
  });
  check(
    "dialog (fail-closed): the markup-only overlay is a static div — no dialog promotion, no :modal — and the card keeps its aria contract",
    shell.tag === "DIV" && shell.dataDialog === false && shell.dialogs === 0 && shell.modal === 0 &&
      shell.role === "dialog" && shell.ariaModal === "true" && shell.labelledby === "dlg-title" && shell.focusInto === "dlg-field",
    JSON.stringify(shell)
  );
  check("dialog fail-closed: no page errors", dlg.pageErrors.length === 0, dlg.pageErrors.join("; "));
  await dlg.context.close();
}

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    await paletteChecks(browser);
    await submitChecks(browser);
    await toastChecks(browser);
    await pointerChecks(browser);
    await overlayDoorChecks(browser);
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
