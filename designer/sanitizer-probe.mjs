#!/usr/bin/env node
// designer/sanitizer-probe.mjs — the engine sanitizer's hostile corpus in a real browser.
//
// The engine is loaded from the regenerated single kernel input
// (designer/assets/webui-kernel.js) into a blank page (no server) and every
// hostile shape is driven through the real doors:
//
//   A. fragmentPatcher.sanitize(payload, el) — the shared element/attribute
//      policy: script in any namespace, iframe/object/embed/base/meta/link and
//      a <style> element (html or svg namespace) removed with their subtree,
//      srcdoc/on*/ping stripped, unsafe URL attrs (href/src/action/formaction/
//      xlink:href/srcset/poster/background/dynsrc) blanked, inline style
//      url(javascript|vbscript) dropped.
//   B. the morph path: sanitized nodes are cloned into the live DOM (the
//      morphChildren cloneNode(true) path) and must neither survive as
//      forbidden nodes nor execute (window.__xss stays unset).
//   C. dom_apply ops 1 (replace), 2 (append), 4 (morph), 5 (setAttr),
//      7 (setStyle), 8 (toggleClass) through fragmentPatcher.binary.
//   D. applyBinding 'attr' (data-bind-attr) and 'style' (data-bind-style) from
//      a server state frame: onclick / javascript: href / srcdoc / a style
//      url() refused, a safe attribute and safe style still apply.
//   E. JS decoder parity: toggleClass force > 2, invalid UTF-8, id over 256
//      bytes (measured in bytes, not UTF-16 chars) and a frame over 1 MiB are
//      all refused as malformed.
//
// Usage: node designer/sanitizer-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const KERNEL = join(ROOT, "designer", "assets", "webui-kernel.js");
const engine = readFileSync(KERNEL, "utf8");

const FAKE_WS = `
window.__webuiSent = [];
window.__sockets = [];
(function () {
  function FakeWebSocket(url) {
    this.url = url;
    this.readyState = 1;
    this.binaryType = '';
    this.onopen = null;
    this.onmessage = null;
    this.onclose = null;
    this.onerror = null;
    window.__sockets.push(this);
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
window.__pushState = function (path, value) {
  var msg = JSON.stringify({ type: 'state', path: path, value: value });
  for (var i = 0; i < window.__sockets.length; i++) {
    var s = window.__sockets[i];
    if (s && typeof s.onmessage === 'function') { s.onmessage({ data: msg }); }
  }
};
`;

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45999/ws","logLevel":"critical"}'>`;

const BODY = `
<div id="reg" data-webui-transition="off"><p id="inner">base</p></div>
<div id="list" data-webui-transition="off"></div>
<a id="attr" href="#ok">x</a>
<div id="styled">s</div>
<button id="bind-onclick" data-bind-attr="onclick:pwnOn" type="button">go</button>
<a id="bind-href" data-bind-attr="href:pwnHref">link</a>
<iframe id="bind-srcdoc" data-bind-attr="srcdoc:pwnSrc"></iframe>
<span id="bind-safe" data-bind-attr="title:safeTitle">t</span>
<img id="bind-srcset" data-bind-attr="srcset:pwnSrcset" src="x">
<div id="bind-style" data-bind-style="background-image:pwnStyle">s</div>
<div id="mount"></div>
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

// page-side helpers: hostile payload inspection, dom_apply frame builder.
const HELPERS = `
window.__resetXss = function () { window.__xss = undefined; };
window.__hostile = function (payload, live) {
  var inst = window.WebUIEngine._getInstance();
  var pat = inst.fragmentPatcher;
  var target = document.getElementById('reg');
  var frag = pat.sanitize(payload, target);
  var box = document.createElement('div');
  box.appendChild(frag);
  var tags = [];
  var attrs = [];
  function collect(root, prefix) {
    var els = root.querySelectorAll('*');
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      tags.push(prefix + el.localName);
      var list = Array.prototype.slice.call(el.attributes);
      for (var j = 0; j < list.length; j++) { attrs.push(prefix + el.localName + ':' + list[j].name.toLowerCase()); }
    }
  }
  collect(box, '');
  var templates = box.querySelectorAll('template');
  for (var t = 0; t < templates.length; t++) { collect(templates[t].content, 'template>'); }
  var html = box.innerHTML;
  if (live !== false) {
    // the morph path clones incoming subtrees into the live document; clone
    // every sanitized node the same way.
    var mount = document.getElementById('mount');
    mount.innerHTML = '';
    var clone = document.createElement('div');
    clone.setAttribute('data-probe-clone', '1');
    var kids = Array.prototype.slice.call(box.childNodes);
    for (var k = 0; k < kids.length; k++) { clone.appendChild(kids[k].cloneNode(true)); }
    mount.appendChild(clone);
  }
  return { html: html, tags: tags, attrs: attrs };
};
window.__opFrame = function (entries) {
  var enc = new TextEncoder();
  var body = [];
  function u8(v) { body.push(v & 255); }
  function u16(v) { body.push(v & 255, (v >> 8) & 255); }
  function u32(v) { body.push(v & 255, (v >>> 8) & 255, (v >>> 16) & 255, (v >>> 24) & 255); }
  function str16(s) { var b = enc.encode(s); u16(b.length); for (var i = 0; i < b.length; i++) { body.push(b[i]); } }
  function str32(s) { var b = enc.encode(s); u32(b.length); for (var i = 0; i < b.length; i++) { body.push(b[i]); } }
  for (var e = 0; e < entries.length; e++) {
    var op = entries[e];
    u8(op.code);
    str16(op.id);
    if (op.code === 1 || op.code === 4) { str32(op.html); }
    else if (op.code === 2) {
      str32(op.html);
      if (op.before === undefined || op.before === null) { u16(65535); } else { str16(op.before); }
    } else if (op.code === 5 || op.code === 7) { str16(op.name); str32(op.value); }
    else if (op.code === 8) { str16(op.name); u8(op.force === undefined ? 2 : op.force); }
    else if (op.code === 11) { }
    else { throw new Error('opFrame: unsupported code ' + op.code); }
  }
  var out = new Uint8Array(3 + body.length);
  out[0] = 1;
  out[1] = entries.length & 255;
  out[2] = (entries.length >> 8) & 255;
  out.set(body, 3);
  return Array.from(out);
};
window.__binary = function (bytes) {
  var inst = window.WebUIEngine._getInstance();
  return inst.fragmentPatcher.binary(new Uint8Array(bytes));
};
window.__rawBinary = function () {
  var inst = window.WebUIEngine._getInstance();
  return inst.fragmentPatcher.binary(new Uint8Array(1048577));
};
`;

async function openPage(browser) {
  const context = await browser.newContext();
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  page.on("dialog", (d) => d.dismiss().catch(() => {}));
  await page.setContent(`<!doctype html><html><head>${HEAD}</head><body>${BODY}</body></html>`);
  await page.addScriptTag({ content: FAKE_WS });
  await page.addScriptTag({ content: engine });
  await page.addScriptTag({ content: HELPERS });
  await page.waitForFunction(
    "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
    null,
    { timeout: 10000 }
  );
  return { page, context, pageErrors };
}

const has = (list, needle) => list.indexOf(needle) !== -1;

// A. the hostile corpus through sanitizeFragment + the clone/append path.
const CORPUS = [
  {
    name: "html script",
    payload: `<script>window.__xss="html-script"</script>`,
    forbiddenTags: ["script"],
  },
  {
    name: "svg-namespace script",
    payload: `<svg><script>window.__xss="svg-clone"</script></svg>`,
    forbiddenTags: ["script"],
  },
  {
    name: "mathml-namespace script",
    payload: `<math><script>window.__xss="mathml"</script></math>`,
    forbiddenTags: ["script"],
  },
  {
    name: "template script",
    payload: `<template><script>window.__xss="template"</script></template>`,
    forbiddenTags: ["script", "template>script"],
  },
  {
    name: "iframe srcdoc",
    payload: `<iframe srcdoc="<script>parent.__xss='srcdoc'</script>"></iframe>`,
    forbiddenTags: ["iframe"],
    forbiddenAttrSubstrings: ["srcdoc"],
  },
  {
    name: "object data",
    payload: `<object data="data:text/html,<script>parent.__xss='object-data'</script>"></object>`,
    forbiddenTags: ["object"],
  },
  {
    name: "embed",
    payload: `<embed src="data:text/html,<script>parent.__xss='embed'</script>">`,
    forbiddenTags: ["embed"],
  },
  {
    name: "base href",
    payload: `<base href="https://evil.example/">`,
    forbiddenTags: ["base"],
  },
  {
    name: "meta refresh",
    payload: `<meta http-equiv="refresh" content="0;url=https://evil.example/">`,
    forbiddenTags: ["meta"],
    live: false,
  },
  {
    name: "link stylesheet",
    payload: `<link rel="stylesheet" href="https://evil.example/x.css">`,
    forbiddenTags: ["link"],
  },
  {
    name: "on* attributes",
    payload: `<div onclick="window.__xss='onclick'" onmouseover="window.__xss='over'">x</div>`,
    forbiddenAttrSubstrings: [":onclick", ":onmouseover"],
  },
  {
    name: "on* attribute uppercase",
    payload: `<div ONCLICK="window.__xss='upper'">x</div>`,
    forbiddenAttrSubstrings: [":onclick"],
  },
  {
    name: "javascript href",
    payload: `<a href="javascript:void(window.__xss='href')">x</a>`,
    expectAttrValue: { tag: "a", attr: "href", value: "" },
  },
  {
    name: "data img src",
    payload: `<img src="data:text/html,<script>parent.__xss='img'</script>">`,
    expectAttrValue: { tag: "img", attr: "src", value: "" },
  },
  {
    name: "vbscript href",
    payload: `<a href="vbscript:msgbox(1)">x</a>`,
    expectAttrValue: { tag: "a", attr: "href", value: "" },
  },
  {
    name: "form action and formaction",
    payload: `<form action="javascript:void(window.__xss='action')"><button formaction="javascript:void(window.__xss='formaction')">s</button></form>`,
    expectAttrValue: { tag: "form", attr: "action", value: "" },
  },
  {
    name: "svg xlink:href",
    payload: `<svg><a xlink:href="javascript:void(window.__xss='xlink')"><text>x</text></a></svg>`,
    expectAttrValue: { tag: "a", attr: "xlink:href", value: "" },
  },
  {
    name: "inline style url javascript",
    payload: `<div style="background:url(javascript:alert(1))">x</div>`,
    forbiddenAttrSubstrings: [":style"],
  },
  {
    name: "inline style url vbscript",
    payload: `<div style="background:url(vbscript:msgbox(1))">x</div>`,
    forbiddenAttrSubstrings: [":style"],
  },
  {
    name: "style element",
    payload: `<style>#styled{background-color:rgb(255,0,0)}</style>`,
    forbiddenTags: ["style"],
  },
  {
    name: "svg-namespace style",
    payload: `<svg><style>#styled{background-color:rgb(0,255,0)}</style></svg>`,
    forbiddenTags: ["style"],
  },
  {
    name: "style element import",
    payload: `<style>@import url(https://evil.example/x.css);</style>`,
    forbiddenTags: ["style"],
  },
  {
    name: "img srcset javascript",
    payload: `<img src="x" srcset="javascript:window.__xss='srcset'">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset candidate list javascript",
    payload: `<img src="x" srcset="x.png 1x, javascript:window.__xss='srcset' 2x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset tab-prefixed javascript",
    payload: `<img src="x" srcset="\tjavascript:window.__xss='srcset-tab' 1x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset lf-prefixed javascript",
    payload: `<img src="x" srcset="\njavascript:window.__xss='srcset-lf' 1x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset cr-prefixed javascript",
    payload: `<img src="x" srcset="\rjavascript:window.__xss='srcset-cr' 1x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset ff-prefixed javascript",
    payload: `<img src="x" srcset="\fjavascript:window.__xss='srcset-ff' 1x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset tab-prefixed candidate list javascript",
    payload: `<img src="x" srcset="x.png 1x,\tjavascript:window.__xss='srcset-list' 2x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset tab-prefixed data candidate",
    payload: `<img src="x" srcset="\tdata:text/html,<b>srcset-data</b> 1x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "" },
  },
  {
    name: "img srcset safe candidate list (positive control)",
    payload: `<img src="x" srcset="a.png 1x, b.png 2x">`,
    expectAttrValue: { tag: "img", attr: "srcset", value: "a.png 1x, b.png 2x" },
  },
  {
    name: "video poster javascript",
    payload: `<video poster="javascript:window.__xss='poster'"></video>`,
    expectAttrValue: { tag: "video", attr: "poster", value: "" },
  },
  {
    name: "a ping beacon",
    payload: `<a href="/ok" ping="https://evil.example/track">x</a>`,
    forbiddenAttrSubstrings: [":ping"],
  },
  // every <link> that is not the shard guard's exact stylesheet link is refused.
  {
    name: "link preload stylesheet path",
    payload: `<link rel="preload" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link icon stylesheet path",
    payload: `<link rel="icon" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link preconnect",
    payload: `<link rel="preconnect" href="https://evil.example/">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link prefetch stylesheet path",
    payload: `<link rel="prefetch" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link alternate stylesheet path",
    payload: `<link rel="alternate" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link import stylesheet path",
    payload: `<link rel="import" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet multi-token rel",
    payload: `<link rel="stylesheet preload" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet protocol-relative",
    payload: `<link rel="stylesheet" href="//evil.example/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet https",
    payload: `<link rel="stylesheet" href="https://evil.example/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet http",
    payload: `<link rel="stylesheet" href="http://evil.example/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet data url",
    payload: `<link rel="stylesheet" href="data:text/css,body{color:red}">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet javascript url",
    payload: `<link rel="stylesheet" href="javascript:window.__xss='link'">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet other path",
    payload: `<link rel="stylesheet" href="/__assets/other.css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet query suffix",
    payload: `<link rel="stylesheet" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa?v=1">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet fragment suffix",
    payload: `<link rel="stylesheet" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa#x">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet uppercase hex",
    payload: `<link rel="stylesheet" href="/__assets/css.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet short hex",
    payload: `<link rel="stylesheet" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet long hex",
    payload: `<link rel="stylesheet" href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet missing rel",
    payload: `<link href="/__assets/css.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">`,
    forbiddenTags: ["link"],
  },
  {
    name: "link stylesheet missing href",
    payload: `<link rel="stylesheet">`,
    forbiddenTags: ["link"],
  },
];

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    // ---------- A. the hostile corpus through sanitize + clone/append ----------
    const base = await openPage(browser);
    const baseURI = await base.page.evaluate(() => document.baseURI);

    for (const item of CORPUS) {
      const result = await base.page.evaluate(
        ([payload, live]) => {
          window.__resetXss();
          const out = window.__hostile(payload, live);
          return out;
        },
        [item.payload, item.live]
      );
      await base.page.waitForTimeout(40);
      const xss = await base.page.evaluate(() => window.__xss);
      const badTag = (item.forbiddenTags || []).filter((tag) => has(result.tags, tag));
      const badAttr = (item.forbiddenAttrSubstrings || []).filter(
        (needle) => result.attrs.some((entry) => entry.indexOf(needle) !== -1)
      );
      check(
        `${item.name}: forbidden nodes/attrs removed`,
        badTag.length === 0 && badAttr.length === 0,
        JSON.stringify({ badTag, badAttr, tags: result.tags, attrs: result.attrs, html: result.html })
      );
      if (item.expectAttrValue) {
        const actual = await base.page.evaluate(
          ([tag, attr]) => {
            const el = document.querySelector('#mount ' + tag);
            return el ? el.getAttribute(attr) : null;
          },
          [item.expectAttrValue.tag, item.expectAttrValue.attr]
        );
        check(
          `${item.name}: ${item.expectAttrValue.attr} blanked to "${item.expectAttrValue.value}"`,
          actual === item.expectAttrValue.value,
          JSON.stringify({ actual })
        );
      }
      check(`${item.name}: window.__xss never set`, xss === undefined, JSON.stringify({ xss }));
    }

    // no <style> payload installed a stylesheet or a document-wide rule
    const sheetState = await base.page.evaluate(() => ({
      sheets: document.styleSheets.length,
      bg: getComputedStyle(document.getElementById("styled")).backgroundColor,
    }));
    check(
      "style element: no stylesheet installed and #styled unstyled",
      sheetState.sheets === 0 && sheetState.bg !== "rgb(255, 0, 0)" && sheetState.bg !== "rgb(0, 255, 0)",
      JSON.stringify(sheetState)
    );

    const baseAfter = await base.page.evaluate(() => document.baseURI);
    check("base href: document.baseURI unchanged", baseAfter === baseURI, JSON.stringify({ baseURI, baseAfter }));

    // positive control: a safe style/attribute survives the sanitizer
    const safe = await base.page.evaluate(() => {
      window.__hostile('<div id="safe" title="t" style="color: red"><p>ok</p></div>', true);
      const el = document.querySelector('#mount [id="safe"]');
      return { style: el ? el.getAttribute('style') : null, title: el ? el.getAttribute('title') : null };
    });
    check("safe markup survives: style and title kept", safe.style === "color: red" && safe.title === "t", JSON.stringify(safe));
    await base.context.close();

    // ---------- B. the morph path (islandMorphInto) ----------
    const morphRun = await openPage(browser);
    await morphRun.page.evaluate(() => {
      window.__resetXss();
      const pat = window.WebUIEngine._getInstance().fragmentPatcher;
      const reg = document.getElementById('reg');
      pat.morphInto(reg, '<div id="reg"><svg><script>window.__xss="morph-svg"</script></svg><img src="x" onerror="window.__xss=\'morph-onerror\'"><p id="inner">morphed</p></div>');
    });
    await morphRun.page.waitForTimeout(60);
    const morphState = await morphRun.page.evaluate(() => ({
      scripts: document.querySelectorAll('#reg script').length,
      handlers: document.querySelectorAll('#reg [onerror]').length,
      text: (document.getElementById('inner') || {}).textContent,
      xss: window.__xss,
    }));
    check(
      "morph path: svg script + onerror removed, content morphed, no script ran",
      morphState.scripts === 0 && morphState.handlers === 0 && morphState.text === "morphed" && morphState.xss === undefined,
      JSON.stringify(morphState)
    );

    // the fragment patch (replace) path
    await morphRun.page.evaluate(() => {
      window.__resetXss();
      const pat = window.WebUIEngine._getInstance().fragmentPatcher;
      pat.patch([{ id: "reg", html: '<div id="reg"><svg><script>window.__xss="patch-svg"</script></svg><iframe srcdoc="<script>parent.__xss=\'patch-srcdoc\'</script>"></iframe><p id="inner">patched</p></div>' }], null, true);
    });
    await morphRun.page.waitForTimeout(60);
    const patchState = await morphRun.page.evaluate(() => ({
      scripts: document.querySelectorAll('#reg script, #reg iframe').length,
      text: (document.getElementById('inner') || {}).textContent,
      xss: window.__xss,
    }));
    check(
      "patch replace: svg script + iframe srcdoc removed, content patched, no script ran",
      patchState.scripts === 0 && patchState.text === "patched" && patchState.xss === undefined,
      JSON.stringify(patchState)
    );
    await morphRun.context.close();

    // ---------- C. dom_apply ops 1 / 2 / 4 / 5 / 7 / 8 through binary ----------
    const applyRun = await openPage(browser);
    const apply = async (entries) =>
      applyRun.page.evaluate((list) => window.__binary(window.__opFrame(list)), entries);

    await applyRun.page.evaluate(() => window.__resetXss());
    let r = await apply([{ code: 1, id: "reg", html: '<div id="reg"><svg><script>window.__xss="op1-svg"</script></svg><p id="inner">op1</p></div>' }]);
    await applyRun.page.waitForTimeout(60);
    let st = await applyRun.page.evaluate(() => ({
      scripts: document.querySelectorAll('#reg script').length,
      text: (document.getElementById('inner') || {}).textContent,
      xss: window.__xss,
    }));
    check("dom_apply op 1 replace: svg script removed, applied, no script ran",
      r.applied === 1 && r.malformed === false && st.scripts === 0 && st.text === "op1" && st.xss === undefined,
      JSON.stringify({ r, st }));

    r = await apply([{ code: 2, id: "list", html: '<iframe srcdoc="<script>parent.__xss=\'op2-srcdoc\'</script>"></iframe>' }]);
    await applyRun.page.waitForTimeout(60);
    st = await applyRun.page.evaluate(() => ({
      kids: document.querySelectorAll('#list iframe').length,
      xss: window.__xss,
    }));
    check("dom_apply op 2 append: iframe srcdoc removed and refused (empty fragment)",
      r.malformed === false && r.refused === 1 && st.kids === 0 && st.xss === undefined,
      JSON.stringify({ r, st }));

    await applyRun.page.evaluate(() => window.__resetXss());
    r = await apply([{ code: 1, id: "reg", html: '<div id="reg"><style>#styled{background-color:rgb(1,2,3)}</style><p id="inner">op1style</p></div>' }]);
    await applyRun.page.waitForTimeout(40);
    st = await applyRun.page.evaluate(() => ({
      styles: document.querySelectorAll('#reg style').length,
      sheets: document.styleSheets.length,
      bg: getComputedStyle(document.getElementById('styled')).backgroundColor,
      text: (document.getElementById('inner') || {}).textContent,
      xss: window.__xss,
    }));
    check("dom_apply op 1 replace: style element stripped, no document CSS applied",
      r.applied === 1 && r.malformed === false && st.styles === 0 && st.sheets === 0
        && st.text === "op1style" && st.bg !== "rgb(1, 2, 3)" && st.xss === undefined,
      JSON.stringify({ r, st }));

    r = await apply([{ code: 2, id: "list", html: '<iframe srcdoc="x"></iframe><span id="app">hi</span>' }]);
    await applyRun.page.waitForTimeout(60);
    st = await applyRun.page.evaluate(() => ({
      iframes: document.querySelectorAll('#list iframe').length,
      app: (document.getElementById('app') || {}).textContent,
      xss: window.__xss,
    }));
    check("dom_apply op 2 append (mixed): iframe stripped, safe node appended",
      r.applied === 1 && r.malformed === false && st.iframes === 0 && st.app === "hi" && st.xss === undefined,
      JSON.stringify({ r, st }));

    await applyRun.page.evaluate(() => window.__resetXss());
    r = await apply([{ code: 4, id: "reg", html: '<div id="reg"><math><script>window.__xss="op4-math"</script></math><p id="inner">op4</p></div>' }]);
    await applyRun.page.waitForTimeout(60);
    st = await applyRun.page.evaluate(() => ({
      scripts: document.querySelectorAll('#reg script').length,
      text: (document.getElementById('inner') || {}).textContent,
      xss: window.__xss,
    }));
    check("dom_apply op 4 morph: mathml script removed, applied, no script ran",
      r.applied === 1 && r.malformed === false && st.scripts === 0 && st.text === "op4" && st.xss === undefined,
      JSON.stringify({ r, st }));

    // op 5 setAttr refusals + the safe control. `unchanged` is the attribute
    // value before the refused write: null when the attribute was absent, "#ok"
    // for the existing href.
    const attrOps = [
      { op: { code: 5, id: "attr", name: "onclick", value: "window.__xss='op5-on'" }, label: "onclick", unchanged: null },
      { op: { code: 5, id: "attr", name: "href", value: "javascript:void(window.__xss='op5-href')" }, label: "javascript href", unchanged: "#ok" },
      { op: { code: 5, id: "attr", name: "srcdoc", value: "<script>parent.__xss='op5-src'</script>" }, label: "srcdoc", unchanged: null },
      { op: { code: 5, id: "attr", name: "style", value: "background:url(javascript:alert(1))" }, label: "style url", unchanged: null },
      { op: { code: 5, id: "attr", name: "srcset", value: "\tjavascript:window.__xss='op5-srcset' 1x" }, label: "tab srcset", unchanged: null },
    ];
    for (const entry of attrOps) {
      const res = await apply([entry.op]);
      await applyRun.page.waitForTimeout(20);
      const attr = await applyRun.page.evaluate((attrName) => {
        const el = document.getElementById('attr');
        return { has: el.hasAttribute(attrName), value: el.getAttribute(attrName) };
      }, entry.op.name);
      check(`dom_apply op 5 setAttr refused ${entry.label}`,
        res.refused === 1 && res.malformed === false && attr.value === entry.unchanged,
        JSON.stringify({ res, attr, expected: entry.unchanged }));
    }
    r = await apply([{ code: 5, id: "attr", name: "title", value: "ok" }]);
    st = await applyRun.page.evaluate(() => document.getElementById('attr').getAttribute('title'));
    check("dom_apply op 5 setAttr applies a safe attribute", r.applied === 1 && st === "ok", JSON.stringify({ r, st }));

    // op 7 setStyle refusal + safe control
    r = await apply([{ code: 7, id: "styled", name: "background-image", value: "url(javascript:alert(1))" }]);
    st = await applyRun.page.evaluate(() => document.getElementById('styled').style.backgroundImage);
    check("dom_apply op 7 setStyle refused url(javascript:)", r.refused === 1 && st === "", JSON.stringify({ r, st }));
    r = await apply([{ code: 7, id: "styled", name: "color", value: "red" }]);
    st = await applyRun.page.evaluate(() => document.getElementById('styled').style.color);
    check("dom_apply op 7 setStyle applies a safe value", r.applied === 1 && st === "red", JSON.stringify({ r, st }));

    // op 8 toggleClass force out of range is malformed (JS decoder parity)
    r = await apply([{ code: 8, id: "styled", name: "c", force: 3 }]);
    check("dom_apply op 8 toggleClass force 3 refused as malformed", r.malformed === true && r.applied === 0, JSON.stringify(r));
    r = await apply([{ code: 8, id: "styled", name: "c", force: 2 }]);
    check("dom_apply op 8 toggleClass force 2 (toggle) applies", r.malformed === false && r.applied === 1, JSON.stringify(r));

    // ---------- E. decoder parity (raw frames) ----------
    const parity = await applyRun.page.evaluate(() => {
      function frame(bytes) { return window.__binary(bytes); }
      return {
        force3: frame([1, 1, 0, 8, 2, 0, 0x69, 0x64, 1, 0, 0x63, 3]),
        force255: frame([1, 1, 0, 8, 2, 0, 0x69, 0x64, 1, 0, 0x63, 255]),
        invalidUtf8: frame([1, 1, 0, 8, 2, 0, 0xC3, 0x28, 1, 0, 0x63, 2]),
        // an id of 200 two-byte chars is 400 utf-8 bytes: the 256 limit is in bytes
        longId: frame([1, 1, 0, 11, 0x90, 0x01].concat(
          Array.from({ length: 400 }, (_, i) => (i % 2 === 0 ? 0xC3 : 0xA9)))),
        oversized: window.__rawBinary(),
      };
    });
    check("decoder: toggleClass force 3 malformed", parity.force3.malformed === true, JSON.stringify(parity.force3));
    check("decoder: toggleClass force 255 malformed", parity.force255.malformed === true, JSON.stringify(parity.force255));
    check("decoder: invalid utf-8 id malformed", parity.invalidUtf8.malformed === true, JSON.stringify(parity.invalidUtf8));
    check("decoder: id over 256 utf-8 bytes malformed (bytes, not chars)", parity.longId.malformed === true, JSON.stringify(parity.longId));
    check("decoder: frame over 1 MiB malformed", parity.oversized.malformed === true, JSON.stringify(parity.oversized));

    // ---------- D. applyBinding attr + style from a state frame ----------
    await applyRun.page.evaluate(() => {
      window.__resetXss();
      window.__pushState("pwnOn", "window.__xss='onclick'");
      window.__pushState("pwnHref", "javascript:void(window.__xss='href')");
      window.__pushState("pwnSrc", "<script>parent.__xss='srcdoc'</script>");
      window.__pushState("pwnSrcset", "\tjavascript:window.__xss='bind-srcset' 1x");
      window.__pushState("safeTitle", "ok");
      window.__pushState("pwnStyle", "url(javascript:alert(1))");
    });
    await applyRun.page.waitForTimeout(60);
    const bindState = await applyRun.page.evaluate(() => {
      const btn = document.getElementById('bind-onclick');
      const link = document.getElementById('bind-href');
      const frameEl = document.getElementById('bind-srcdoc');
      const srcsetEl = document.getElementById('bind-srcset');
      const safe = document.getElementById('bind-safe');
      const styled = document.getElementById('bind-style');
      btn.click();
      return {
        onclick: btn.getAttribute('onclick'),
        href: link.getAttribute('href'),
        srcdoc: frameEl.getAttribute('srcdoc'),
        srcset: srcsetEl.getAttribute('srcset'),
        title: safe.getAttribute('title'),
        style: styled.style.backgroundImage,
        xss: window.__xss,
      };
    });
    await applyRun.page.waitForTimeout(40);
    const bindXss = await applyRun.page.evaluate(() => window.__xss);
    check("applyBinding attr: onclick from state refused", bindState.onclick === null, JSON.stringify(bindState));
    check("applyBinding attr: javascript href from state refused", bindState.href === null, JSON.stringify(bindState));
    check("applyBinding attr: srcdoc from state refused", bindState.srcdoc === null, JSON.stringify(bindState));
    check("applyBinding attr: tab-prefixed srcset from state refused", bindState.srcset === null, JSON.stringify(bindState));
    check("applyBinding attr: safe title from state applies (positive control)", bindState.title === "ok", JSON.stringify(bindState));
    check("applyBinding style: url(javascript:) from state refused", bindState.style === "", JSON.stringify(bindState));
    check("applyBinding attr: no handler ran", bindXss === undefined && bindState.xss === undefined, JSON.stringify({ bindState, bindXss }));

    await applyRun.page.evaluate(() => {
      window.__pushState("pwnStyle", "linear-gradient(rgb(1, 2, 3), rgb(4, 5, 6))");
    });
    await applyRun.page.waitForTimeout(40);
    const bindStyleSafe = await applyRun.page.evaluate(
      () => document.getElementById("bind-style").style.backgroundImage
    );
    check(
      "applyBinding style: a safe value from state applies (positive control)",
      bindStyleSafe.indexOf("linear-gradient") === 0,
      JSON.stringify({ bindStyleSafe })
    );

    check("no page errors", applyRun.pageErrors.length === 0, applyRun.pageErrors.join("; "));
    await applyRun.context.close();

    // ---------- F. the shard guard's fallback <link> (the one admitted link shape) ----------
    // the server guard emits content-addressed same-origin stylesheet links; the
    // kernel admits exactly that shape and refuses every other <link>. this run
    // serves a real same-origin page so the browser actually fetches and applies
    // the sheet the link names.
    const shardHref = "/__assets/css." + "a".repeat(64);
    const fallbackLink = '<link rel="stylesheet" href="' + shardHref + '" data-webui-shard-fallback>';
    const shardCss = "#shard-fallback-target,.shard-fallback-target{color:rgb(1,2,3)}";
    const fallbackBody =
      BODY + '<a id="bind-css-href" data-bind-attr="href:cssHref">css</a>';
    const fRequests = [];
    const fServer = createServer((req, res) => {
      fRequests.push(req.url);
      if (req.url === shardHref) {
        res.writeHead(200, { "content-type": "text/css" });
        res.end(shardCss);
        return;
      }
      if (req.url === "/") {
        res.writeHead(200, { "content-type": "text/html" });
        res.end(`<!doctype html><html><head>${HEAD}</head><body>${fallbackBody}</body></html>`);
        return;
      }
      res.writeHead(404, { "content-type": "text/plain" });
      res.end("not found");
    });
    await new Promise((resolve) => fServer.listen(0, "127.0.0.1", resolve));
    const fBase = `http://127.0.0.1:${fServer.address().port}`;
    const fContext = await browser.newContext();
    const fPage = await fContext.newPage();
    const fPageErrors = [];
    fPage.on("pageerror", (e) => fPageErrors.push(e.message));
    fPage.on("dialog", (d) => d.dismiss().catch(() => {}));
    try {
      await fPage.goto(fBase + "/", { waitUntil: "domcontentloaded" });
      await fPage.addScriptTag({ content: FAKE_WS });
      await fPage.addScriptTag({ content: engine });
      await fPage.addScriptTag({ content: HELPERS });
      await fPage.waitForFunction(
        "!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())",
        null,
        { timeout: 10000 }
      );

      const fallbackSanitized = await fPage.evaluate(([link]) => {
        const pat = window.WebUIEngine._getInstance().fragmentPatcher;
        const reg = document.getElementById("reg");
        const frag = pat.sanitize('<div id="reg">' + link + '<p id="inner">f1</p></div>', reg);
        const box = document.createElement("div");
        box.appendChild(frag);
        const found = box.querySelector("link");
        return {
          links: box.querySelectorAll("link").length,
          rel: found ? found.getAttribute("rel") : null,
          href: found ? found.getAttribute("href") : null,
          marker: found ? found.hasAttribute("data-webui-shard-fallback") : false,
        };
      }, [fallbackLink]);
      check(
        "fallback link: the guard's exact link survives sanitizeFragment (rel/href/marker kept)",
        fallbackSanitized.links === 1 && fallbackSanitized.rel === "stylesheet"
          && fallbackSanitized.href === shardHref && fallbackSanitized.marker,
        JSON.stringify(fallbackSanitized)
      );

      const fallbackMarkup =
        '<div id="reg">' + fallbackLink +
        '<span id="shard-fallback-target" class="shard-fallback-target">t</span></div>';
      // the kernel hoists the guard's link out of the region into document.head
      // (D-C9-H1): the region keeps no link and head holds exactly one, so a
      // later region patch cannot strip it.
      const readFallback = (href) => ({
        regionLinks: document.querySelectorAll("#reg link[data-webui-shard-fallback]").length,
        headLinks: document.head.querySelectorAll("link[data-webui-shard-fallback]").length,
        allLinks: document.querySelectorAll("link[data-webui-shard-fallback]").length,
        sheets: Array.from(document.styleSheets).filter((s) => (s.href || "").indexOf(href) !== -1).length,
        color: getComputedStyle(document.getElementById("shard-fallback-target")).color,
      });

      // morph path (islandMorphInto)
      await fPage.evaluate(([markup]) => {
        window.WebUIEngine._getInstance().fragmentPatcher.morphInto(document.getElementById("reg"), markup);
      }, [fallbackMarkup]);
      await fPage.waitForFunction(
        (href) => Array.from(document.styleSheets).some((s) => (s.href || "").indexOf(href) !== -1),
        shardHref,
        { timeout: 4000 }
      ).catch(() => {});
      await fPage.waitForTimeout(80);
      const morphFallback = await fPage.evaluate(readFallback, shardHref);
      check(
        "fallback link: morph path hoists it to head, the browser fetches the sheet and the class resolves",
        morphFallback.regionLinks === 0 && morphFallback.headLinks === 1
          && morphFallback.sheets >= 1 && morphFallback.color === "rgb(1, 2, 3)",
        JSON.stringify(morphFallback)
      );

      // dom_apply op 1 (replace)
      await fPage.evaluate(([markup]) => {
        const html = markup.slice('<div id="reg">'.length, -'</div>'.length);
        window.__binary(window.__opFrame([{ code: 1, id: "reg", html: '<div id="reg">' + html + '</div>' }]));
      }, [fallbackMarkup]);
      await fPage.waitForTimeout(200);
      const applyFallback = await fPage.evaluate(readFallback, shardHref);
      check(
        "fallback link: dom_apply op 1 keeps one hoisted head link (no duplicate) and the sheet stays applied",
        applyFallback.regionLinks === 0 && applyFallback.headLinks === 1
          && applyFallback.sheets >= 1 && applyFallback.color === "rgb(1, 2, 3)",
        JSON.stringify(applyFallback)
      );

      // patch replace path
      await fPage.evaluate(([markup]) => {
        window.WebUIEngine._getInstance().fragmentPatcher.patch([{ id: "reg", html: markup }], null, true);
      }, [fallbackMarkup]);
      await fPage.waitForTimeout(200);
      const patchFallback = await fPage.evaluate(readFallback, shardHref);
      check(
        "fallback link: patch replace keeps one hoisted head link (no duplicate) and the sheet stays applied",
        patchFallback.regionLinks === 0 && patchFallback.headLinks === 1
          && patchFallback.sheets >= 1 && patchFallback.color === "rgb(1, 2, 3)",
        JSON.stringify(patchFallback)
      );

      // the next patch to the same region carries no link (the guard sends it
      // once per session): the hoisted head link must survive and keep styling.
      const followUpMarkup =
        '<div id="reg"><span id="shard-fallback-target" class="shard-fallback-target">t</span></div>';
      await fPage.evaluate(([markup]) => {
        window.WebUIEngine._getInstance().fragmentPatcher.patch([{ id: "reg", html: markup }], null, true);
      }, [followUpMarkup]);
      await fPage.waitForTimeout(200);
      const persistFallback = await fPage.evaluate(readFallback, shardHref);
      check(
        "fallback link: a later region patch without the link leaves the hoisted head link and the sheet applied",
        persistFallback.regionLinks === 0 && persistFallback.headLinks === 1
          && persistFallback.sheets >= 1 && persistFallback.color === "rgb(1, 2, 3)",
        JSON.stringify(persistFallback)
      );

      // a class-op miss rides as a setAttr class op plus a link-only append
      // companion (D-C9-L3): the append hoists the link (deduped) and the op
      // applies the class.
      const followUpMorph =
        '<div id="reg"><span id="shard-fallback-target" class="shard-fallback-target">t</span></div>';
      await fPage.evaluate(([markup]) => {
        window.WebUIEngine._getInstance().fragmentPatcher.morphInto(document.getElementById("reg"), markup);
      }, [followUpMorph]);
      await fPage.waitForTimeout(120);
      const classOp = await fPage.evaluate(([href]) => {
        const link = '<link rel="stylesheet" href="' + href + '" data-webui-shard-fallback>';
        window.WebUIEngine._getInstance().fragmentPatcher.patch([
          { id: "reg", html: "", op: "setAttr", name: "class", value: "shard-fallback-target" },
          { id: "reg", html: link, op: "append" },
        ]);
        return {
          regionLinks: document.querySelectorAll("#reg link[data-webui-shard-fallback]").length,
          headLinks: document.head.querySelectorAll("link[data-webui-shard-fallback]").length,
          className: document.getElementById("reg").className,
          sheets: Array.from(document.styleSheets).filter((s) => (s.href || "").indexOf(href) !== -1).length,
        };
      }, [shardHref]);
      await fPage.waitForTimeout(120);
      check(
        "fallback link: a setAttr class op plus a link-only append companion hoists once and applies the class",
        classOp.regionLinks === 0 && classOp.headLinks === 1
          && classOp.className.indexOf("shard-fallback-target") !== -1 && classOp.sheets >= 1,
        JSON.stringify(classOp)
      );

      // hostile link shapes through the morph path are stripped, 0 <link>, no new request
      const hostileLinks = CORPUS.filter((item) => item.payload.startsWith("<link")).map((item) => item.payload);
      const hostileResult = await fPage.evaluate(([markup]) => {
        window.WebUIEngine._getInstance().fragmentPatcher.morphInto(document.getElementById("reg"), markup);
        return {
          links: document.querySelectorAll("#reg link").length,
          text: (document.getElementById("inner") || {}).textContent,
        };
      }, ['<div id="reg">' + hostileLinks.join("") + '<p id="inner">hostile-links</p></div>']);
      await fPage.waitForTimeout(80);
      check(
        "fallback link: hostile <link> shapes are stripped through the morph path (0 link)",
        hostileResult.links === 0 && hostileResult.text === "hostile-links",
        JSON.stringify(hostileResult)
      );
      // the probe body carries `<img src="x">`, so "/x" (the markup's own image)
      // is expected beside the page and the guard's sheet.
      const unexpectedRequests = fRequests.filter((url) => url !== "/" && url !== "/x" && url !== shardHref);
      check(
        "fallback link: only the page and the guard's content-addressed sheet were requested",
        unexpectedRequests.length === 0,
        JSON.stringify({ fRequests, unexpectedRequests })
      );

      // applyBinding attr path: the state-driven href uses the shared value guard;
      // the safe content-addressed href binds and javascript: is refused.
      await fPage.evaluate(([href]) => {
        window.__pushState("cssHref", href);
        window.__pushState("pwnHref", "javascript:void(window.__xss='bound-href')");
      }, [shardHref]);
      await fPage.waitForTimeout(80);
      const bound = await fPage.evaluate(() => ({
        cssHref: document.getElementById("bind-css-href").getAttribute("href"),
        pwnHref: document.getElementById("bind-href").getAttribute("href"),
        xss: window.__xss,
      }));
      check(
        "fallback link: applyBinding attr binds a safe content-addressed href and refuses javascript:",
        bound.cssHref === shardHref && bound.pwnHref === null && bound.xss === undefined,
        JSON.stringify(bound)
      );

      check("no page errors in the shard fallback run", fPageErrors.length === 0, fPageErrors.join("; "));
    } finally {
      await fContext.close();
      await new Promise((resolve) => fServer.close(resolve));
    }

    // the other runs must be page-error free too
    check("no page errors in the morph run", morphRun.pageErrors.length === 0, morphRun.pageErrors.join("; "));
    check("no page errors in the sanitize run", base.pageErrors.length === 0, base.pageErrors.join("; "));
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
