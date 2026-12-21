#!/usr/bin/env node
// designer/forms-a11y-probe.mjs — the S-B10 labelled-field + passkey-root contract.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server) with the
// shipped sheet (designer/assets/design-system.css) injected as a <style>,
// plus the layout base rules the asset tool prepends at build time.
//
// The fixture is the exact markup the Swift views render for one labelled
// Input(field:), one labelled Select(field:) and one labelled PasskeyAutofill
// (ids minted by those declarations at S-B10):
//
//   <div class="field"><label for="i-935v8s4m">Email</label><input id="i-935v8s4m" …></div>
//   <div class="field"><label for="i-pg9v1qvi">Material</label><select id="i-pg9v1qvi" name="material">…</select></div>
//   <div class="passkey-autofill">…<label for="i-i5mjj1g9">Username</label><input id="i-i5mjj1g9" …>…</div>
//
// Matrix (per engine):
//   (a) every `<label for>` resolves to an existing control id — 0 dangling.
//   (b) clicking each label focuses the control it names (activeElement.id).
//   (c) the passkey-autofill root exists exactly once and wraps the label,
//       the input and the error paragraph.
//   (d) each LabeledField pair sits inside one `.field` wrapper.
//
// Usage: node designer/forms-a11y-probe.mjs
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

const LAYOUT_BASE = `.vstack{display:flex;flex-direction:column;}.hstack{display:flex;flex-direction:row;}`;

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

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'><style>${LAYOUT_BASE}</style><style>${sheet}</style>`;

const FORMS_BODY = `
<div class="vstack" id="forms">
  <div class="field"><label for="i-935v8s4m">Email</label><input id="i-935v8s4m" name="email" type="email" placeholder="you@example.com"></div>
  <div class="field"><label for="i-pg9v1qvi">Material</label><select id="i-pg9v1qvi" name="material"><option value="wood" selected>Wood</option><option value="steel">Steel</option></select></div>
  <div class="passkey-autofill"><script type="application/json" id="webui-passkey-b70cbe58-autofill">{"challenge":"qrurzQ","rpId":"example.com","timeout":60000,"userVerification":"required"}</script><label for="i-i5mjj1g9">Username</label><input id="i-i5mjj1g9" name="username" type="text" autocomplete="username webauthn" placeholder="username" data-webui-passkey-autofill="signin" data-endpoint="/login/passkey/finish" data-options="webui-passkey-b70cbe58-autofill" aria-describedby="i-dxr6u1m1"><p id="i-dxr6u1m1" class="webui-passkey-error" role="alert" hidden></p><script src="/ui/passkeys.js" defer></script></div>
</div>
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

async function openPage(browser, body, viewport) {
  const context = await browser.newContext({ viewport: viewport || { width: 1280, height: 800 } });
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
  await page.waitForTimeout(60);
  return { page, context, pageErrors };
}

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    const forms = await openPage(browser, FORMS_BODY);
    const page = forms.page;

    // (a) every label[for] names a live control.
    const audit = await page.evaluate(() => {
      const labels = Array.from(document.querySelectorAll("label[for]"));
      const pairs = labels.map((label) => {
        const ref = label.getAttribute("for");
        const control = ref ? document.getElementById(ref) : null;
        const tag = control ? control.tagName.toLowerCase() : null;
        return {
          text: (label.textContent || "").trim(),
          ref,
          exists: !!control,
          control: tag,
          controlIsLabelable: tag === "input" || tag === "select" || tag === "textarea",
          inField: !!label.closest(".field"),
        };
      });
      const dangling = pairs.filter((p) => !p.exists).map((p) => p.ref);
      const nonControl = pairs.filter((p) => p.exists && !p.controlIsLabelable).map((p) => p.ref);
      return { pairs, dangling, nonControl };
    });
    check(
      "labels: every <label for> resolves to an existing control (0 dangling)",
      audit.pairs.length === 3 && audit.dangling.length === 0,
      JSON.stringify(audit)
    );
    check(
      "labels: every <label for> names a labelable control (input/select/textarea)",
      audit.nonControl.length === 0 && audit.pairs.every((p) => p.controlIsLabelable),
      JSON.stringify(audit.pairs)
    );
    check(
      "field wrapper: both LabeledField pairs sit inside one .field each (static fixture markup, matching the Swift views)",
      audit.pairs.filter((p) => p.inField).length === 2,
      JSON.stringify(audit.pairs)
    );

    // (b) clicking each label focuses the control it names.
    for (const pair of audit.pairs) {
      await page.evaluate(() => { if (document.activeElement && document.activeElement.blur) { document.activeElement.blur(); } });
      await page.click(`label[for="${pair.ref}"]`);
      const focused = await page.evaluate(() => (document.activeElement && document.activeElement.id) || "");
      check(
        `label "${pair.text}" focuses its control ${pair.ref}`,
        focused === pair.ref,
        JSON.stringify({ expected: pair.ref, focused })
      );
    }

    // (c) the passkey autofill root exists exactly once and wraps its parts.
    const root = await page.evaluate(() => {
      const roots = Array.from(document.querySelectorAll(".passkey-autofill"));
      if (roots.length !== 1) {
        return { count: roots.length, wrapsLabel: false, wrapsInput: false, wrapsError: false, classes: "" };
      }
      const el = roots[0];
      return {
        count: roots.length,
        classes: el.getAttribute("class") || "",
        isDiv: el.tagName.toLowerCase() === "div",
        wrapsLabel: !!el.querySelector("label[for]"),
        wrapsInput: !!el.querySelector("input[data-webui-passkey-autofill]"),
        wrapsError: !!el.querySelector("p.webui-passkey-error[role=alert]"),
      };
    });
    check(
      "passkey: exactly one .passkey-autofill root element",
      root.count === 1 && root.isDiv !== false,
      JSON.stringify(root)
    );
    check(
      "passkey: the root wraps the label, the input and the error paragraph",
      root.wrapsLabel === true && root.wrapsInput === true && root.wrapsError === true,
      JSON.stringify(root)
    );
    check(
      "passkey: the root class list starts with passkey-autofill",
      typeof root.classes === "string" && root.classes.split(/\s+/)[0] === "passkey-autofill",
      JSON.stringify(root.classes)
    );

    check("forms: no page errors", forms.pageErrors.length === 0, forms.pageErrors.join("; "));
    await forms.context.close();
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
