#!/usr/bin/env node
// designer/dom-apply-scope-probe.mjs — the region-scoped dom_apply gate (WA-HR2-fix M1/M2).
//
// the engine is loaded from designer/assets/webui-kernel.js into a blank page
// with two [data-webui-island] regions and a page wrapper, then the dom_apply
// applier is driven with a region scope (the door islandDomApply passes):
//
//   1. ids outside the calling module's mounted regions are refused: the page
//      wrapper, an outer element, another island's region and the region root
//      itself (remove/replace/morph).
//   2. own-region ops still apply: descendants and non-destructive ops on the
//      region root itself (the smoke feature's setAttr on its region).
//   3. unscoped fragmentPatcher.binary keeps document-wide resolution (the raw
//      primitive), proving the scope is the door's.
//   4. M2: invalid attribute/style names are refused as malformed by the
//      decoder; a per-op throw refuses that op, keeps applying the rest and
//      does not escape dom_apply.
//   5. F2: a nested [data-webui-island] region that is not in the scope (a
//      foreign module's nested region, a same-name nested region, another
//      island's root) refuses its root and every descendant; own-region ops
//      still apply.
//
// Usage: node designer/dom-apply-scope-probe.mjs   (chromium + webkit; exit 1 on failure)

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium, webkit } from 'playwright';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const engine = readFileSync(join(ROOT, 'designer', 'assets', 'webui-kernel.js'), 'utf8');

const HEAD = `<meta name="webui-config" content='{"wsUrl":"ws://127.0.0.1:45998/ws","logLevel":"critical"}'>`;
const BODY = `
<div id="page">
  <div id="outer"><p id="outside">o</p></div>
  <div data-webui-island="probe" id="probe-region">
    <div id="inner"><span id="leaf">x</span></div>
    <p id="ttext">t</p>
    <div id="list"><i id="c1">1</i><i id="c2">2</i></div>
    <div data-webui-island="nested" id="nested-region"><p id="nested-leaf">n</p></div>
    <div data-webui-island="probe" id="nested-probe"><p id="nested-probe-leaf">q</p></div>
  </div>
  <div data-webui-island="other" id="other-region"><p id="foreign">f</p></div>
</div>
`;

const FAKE_WS = `
window.__sockets = [];
(function () {
  function FakeWebSocket(url) { this.url = url; this.readyState = 1; window.__sockets.push(this); setTimeout(function () { if (typeof this.onopen === 'function') { this.onopen(); } }.bind(this), 0); }
  FakeWebSocket.OPEN = 1;
  FakeWebSocket.prototype.send = function () {};
  FakeWebSocket.prototype.close = function () { this.readyState = 3; };
  window.WebSocket = FakeWebSocket;
})();
`;

const HELPERS = `
window.__frame = function (entries) {
  var enc = new TextEncoder();
  var body = [];
  function u8(v) { body.push(v & 255); }
  function u16(v) { body.push(v & 255, (v >> 8) & 255); }
  function u32(v) { body.push(v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >>> 24) & 255); }
  function str16(s) { var b = enc.encode(s); u16(b.length); for (var i = 0; i < b.length; i++) { body.push(b[i]); } }
  function str32(s) { var b = enc.encode(s); u32(b.length); for (var i = 0; i < b.length; i++) { body.push(b[i]); } }
  for (var e = 0; e < entries.length; e++) {
    var op = entries[e];
    u8(op.code);
    str16(op.id);
    if (op.code === 1 || op.code === 4) { str32(op.html); }
    else if (op.code === 2) { str32(op.html); if (op.before === undefined || op.before === null) { u16(65535); } else { str16(op.before); } }
    else if (op.code === 3) { str32(op.text); }
    else if (op.code === 5 || op.code === 7 || op.code === 9) { str16(op.name); str32(op.value); }
    else if (op.code === 6) { str16(op.name); }
    else if (op.code === 8) { str16(op.name); u8(op.force === undefined ? 2 : op.force); }
    else if (op.code === 10) { u16(op.order.length); for (var k = 0; k < op.order.length; k++) { str16(op.order[k]); } }
    else if (op.code === 11) { }
    else { throw new Error('__frame: unsupported code ' + op.code); }
  }
  var out = new Uint8Array(3 + body.length);
  out[0] = 1;
  out[1] = entries.length & 255;
  out[2] = (entries.length >> 8) & 255;
  out.set(body, 3);
  return Array.from(out);
};
window.__scoped = function (entries, roots) {
  var inst = window.WebUIEngine._getInstance();
  var scope = (roots || []).map(function (id) { return document.getElementById(id); });
  return inst.fragmentPatcher.binary(new Uint8Array(window.__frame(entries)), scope);
};
window.__raw = function (entries) {
  var inst = window.WebUIEngine._getInstance();
  return inst.fragmentPatcher.binary(new Uint8Array(window.__frame(entries)));
};
`;

let pass = 0;
let fail = 0;
const check = (name, ok, detail) => {
  if (ok) { pass++; console.log(`    PASS ${name}`); }
  else { fail++; console.log(`    FAIL ${name}${detail ? ' — ' + detail : ''}`); }
};

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  const browser = await browserType.launch();
  try {
    const context = await browser.newContext();
    const page = await context.newPage();
    const pageErrors = [];
    page.on('pageerror', (e) => pageErrors.push(e.message));
    await page.setContent(`<!doctype html><html><head>${HEAD}</head><body>${BODY}</body></html>`);
    await page.addScriptTag({ content: FAKE_WS });
    await page.addScriptTag({ content: engine });
    await page.addScriptTag({ content: HELPERS });
    await page.waitForFunction("!!(window.WebUIEngine && window.WebUIEngine._getInstance && window.WebUIEngine._getInstance())", null, { timeout: 10000 });

    const r = await page.evaluate(() => {
      const out = {};
      const roots = ['probe-region'];
      const exists = (id) => !!document.getElementById(id);
      const attr = (id, n) => { const el = document.getElementById(id); return el ? el.getAttribute(n) : null; };
      const text = (id) => { const el = document.getElementById(id); return el ? el.textContent : null; };

      // M1: external ids refused
      out.removePage = window.__scoped([{ code: 11, id: 'page' }], roots);
      out.pageExists = exists('page');
      out.removeOuter = window.__scoped([{ code: 11, id: 'outer' }], roots);
      out.outerExists = exists('outer');
      out.removeForeign = window.__scoped([{ code: 11, id: 'foreign' }], roots);
      out.foreignExists = exists('foreign');
      out.removeRoot = window.__scoped([{ code: 11, id: 'probe-region' }], roots);
      out.rootExists = exists('probe-region');
      out.replaceRoot = window.__scoped([{ code: 1, id: 'probe-region', html: '<div></div>' }], roots);
      out.morphRoot = window.__scoped([{ code: 4, id: 'probe-region', html: '<div data-webui-island="probe" id="probe-region"></div>' }], roots);
      out.setAttrOutside = window.__scoped([{ code: 5, id: 'outside', name: 'title', value: 'nope' }], roots);
      out.outsideTitle = attr('outside', 'title');

      // M1/F2: a nested foreign [data-webui-island] region inside the scope root is
      // outside the scope — its root, its descendants and another island root all
      // refuse, whether the nested region names another island or the same one.
      out.removeNestedRegion = window.__scoped([{ code: 11, id: 'nested-region' }], roots);
      out.nestedRegionExists = exists('nested-region');
      out.replaceNestedRegion = window.__scoped([{ code: 1, id: 'nested-region', html: '<div></div>' }], roots);
      out.morphNestedRegion = window.__scoped([{ code: 4, id: 'nested-region', html: '<div data-webui-island="nested" id="nested-region"></div>' }], roots);
      out.setAttrNestedLeaf = window.__scoped([{ code: 5, id: 'nested-leaf', name: 'title', value: 'nope' }], roots);
      out.nestedLeafTitle = attr('nested-leaf', 'title');
      out.removeNestedLeaf = window.__scoped([{ code: 11, id: 'nested-leaf' }], roots);
      out.nestedLeafExists = exists('nested-leaf');
      out.textNestedLeaf = window.__scoped([{ code: 3, id: 'nested-leaf', text: 'nope' }], roots);
      out.nestedLeafText = text('nested-leaf');
      out.removeNestedProbe = window.__scoped([{ code: 11, id: 'nested-probe' }], roots);
      out.nestedProbeExists = exists('nested-probe');
      out.setAttrNestedProbeLeaf = window.__scoped([{ code: 5, id: 'nested-probe-leaf', name: 'title', value: 'nope' }], roots);
      out.nestedProbeLeafTitle = attr('nested-probe-leaf', 'title');
      out.removeOtherRegion = window.__scoped([{ code: 11, id: 'other-region' }], roots);
      out.otherRegionExists = exists('other-region');
      out.replaceOtherRegion = window.__scoped([{ code: 1, id: 'other-region', html: '<div></div>' }], roots);
      out.setAttrOtherRegion = window.__scoped([{ code: 5, id: 'other-region', name: 'title', value: 'nope' }], roots);
      out.otherRegionTitle = attr('other-region', 'title');

      // M1: an empty scope refuses everything
      out.emptyScope = window.__scoped([{ code: 5, id: 'leaf', name: 'title', value: 'nope' }], []);

      // M1: own-region ops still apply (root non-destructive + descendant + replace descendant)
      out.setAttrRoot = window.__scoped([{ code: 5, id: 'probe-region', name: 'data-feature-action', value: 'counter~increment' }], roots);
      out.rootAction = attr('probe-region', 'data-feature-action');
      out.setAttrLeaf = window.__scoped([{ code: 5, id: 'leaf', name: 'title', value: 'ok' }], roots);
      out.leafTitle = attr('leaf', 'title');
      out.replaceLeaf = window.__scoped([{ code: 1, id: 'leaf', html: '<em id="leaf">y</em>' }], roots);
      out.leafText = text('leaf');
      out.textInner = window.__scoped([{ code: 3, id: 'ttext', text: 'updated' }], roots);
      out.innerText = text('ttext');

      // the raw primitive stays document-wide
      out.rawOutside = window.__raw([{ code: 5, id: 'outside', name: 'title', value: 'raw-ok' }]);
      out.rawOutsideTitle = attr('outside', 'title');

      // M2: invalid names are refused as malformed by the decoder
      out.badAttrEmpty = window.__scoped([{ code: 5, id: 'leaf', name: '', value: 'v' }], roots);
      out.badAttrSpace = window.__scoped([{ code: 5, id: 'leaf', name: 'a b', value: 'v' }], roots);
      out.badRemoveAttr = window.__scoped([{ code: 6, id: 'leaf', name: 'a b' }], roots);
      out.badStyleEmpty = window.__scoped([{ code: 7, id: 'leaf', name: '', value: 'red' }], roots);
      out.badStyleSpace = window.__scoped([{ code: 7, id: 'leaf', name: 'a b', value: 'red' }], roots);
      out.goodStyle = window.__scoped([{ code: 7, id: 'leaf', name: 'color', value: 'red' }], roots);
      out.leafColor = document.getElementById('leaf') ? document.getElementById('leaf').style.color : '';

      // M2: a per-op throw refuses that op, applies the rest, and does not escape
      const original = Element.prototype.setAttribute;
      Element.prototype.setAttribute = function (n, v) {
        if (String(n) === 'boom-attr') { throw new DOMException('boom', 'InvalidCharacterError'); }
        return original.call(this, n, v);
      };
      out.throws = window.__scoped([
        { code: 5, id: 'leaf', name: 'boom-attr', value: 'v' },
        { code: 3, id: 'leaf', text: 'after-throw' },
      ], roots);
      Element.prototype.setAttribute = original;
      out.afterThrowText = text('leaf');

      out.removeInner = window.__scoped([{ code: 11, id: 'inner' }], roots);
      out.innerExists = exists('inner');

      return out;
    });

    check('scoped: remove(page) is refused and the page stays', r.removePage.applied === 0 && r.removePage.refused === 1 && r.pageExists, JSON.stringify(r.removePage));
    check('scoped: remove(outer) is refused', r.removeOuter.applied === 0 && r.outerExists, JSON.stringify(r.removeOuter));
    check('scoped: remove(another island region) is refused', r.removeForeign.applied === 0 && r.foreignExists, JSON.stringify(r.removeForeign));
    check('scoped: remove(own region root) is refused', r.removeRoot.applied === 0 && r.rootExists, JSON.stringify(r.removeRoot));
    check('scoped: replace(own region root) is refused', r.replaceRoot.applied === 0 && r.replaceRoot.refused === 1, JSON.stringify(r.replaceRoot));
    check('scoped: morph(own region root) is refused', r.morphRoot.applied === 0 && r.morphRoot.refused === 1, JSON.stringify(r.morphRoot));
    check('scoped: setAttr on an outside id is refused', r.setAttrOutside.applied === 0 && r.outsideTitle === null, JSON.stringify({ r: r.setAttrOutside, title: r.outsideTitle }));
    check('F2: remove on a nested foreign region root is refused', r.removeNestedRegion.applied === 0 && r.removeNestedRegion.refused === 1 && r.nestedRegionExists, JSON.stringify({ r: r.removeNestedRegion, exists: r.nestedRegionExists }));
    check('F2: replace on a nested foreign region root is refused', r.replaceNestedRegion.applied === 0 && r.replaceNestedRegion.refused === 1, JSON.stringify(r.replaceNestedRegion));
    check('F2: morph on a nested foreign region root is refused', r.morphNestedRegion.applied === 0 && r.morphNestedRegion.refused === 1, JSON.stringify(r.morphNestedRegion));
    check('F2: setAttr on a nested foreign region descendant is refused', r.setAttrNestedLeaf.applied === 0 && r.nestedLeafTitle === null, JSON.stringify({ r: r.setAttrNestedLeaf, title: r.nestedLeafTitle }));
    check('F2: remove on a nested foreign region descendant is refused', r.removeNestedLeaf.applied === 0 && r.nestedLeafExists, JSON.stringify({ r: r.removeNestedLeaf, exists: r.nestedLeafExists }));
    check('F2: text on a nested foreign region descendant is refused', r.textNestedLeaf.applied === 0 && r.nestedLeafText === 'n', JSON.stringify({ r: r.textNestedLeaf, text: r.nestedLeafText }));
    check('F2: remove on a nested same-name region root is refused', r.removeNestedProbe.applied === 0 && r.nestedProbeExists, JSON.stringify({ r: r.removeNestedProbe, exists: r.nestedProbeExists }));
    check('F2: setAttr on a nested same-name region descendant is refused', r.setAttrNestedProbeLeaf.applied === 0 && r.nestedProbeLeafTitle === null, JSON.stringify({ r: r.setAttrNestedProbeLeaf, title: r.nestedProbeLeafTitle }));
    check('F2: remove on another island region root is refused', r.removeOtherRegion.applied === 0 && r.otherRegionExists, JSON.stringify({ r: r.removeOtherRegion, exists: r.otherRegionExists }));
    check('F2: replace on another island region root is refused', r.replaceOtherRegion.applied === 0 && r.replaceOtherRegion.refused === 1, JSON.stringify(r.replaceOtherRegion));
    check('F2: setAttr on another island region root is refused', r.setAttrOtherRegion.applied === 0 && r.otherRegionTitle === null, JSON.stringify({ r: r.setAttrOtherRegion, title: r.otherRegionTitle }));
    check('scoped: an empty scope refuses every op', r.emptyScope.applied === 0 && r.emptyScope.refused === 1, JSON.stringify(r.emptyScope));
    check('scoped: setAttr on the own region root applies (smoke feature path)', r.setAttrRoot.applied === 1 && r.rootAction === 'counter~increment', JSON.stringify({ r: r.setAttrRoot, action: r.rootAction }));
    check('scoped: setAttr on an own-region descendant applies', r.setAttrLeaf.applied === 1 && r.leafTitle === 'ok', JSON.stringify({ r: r.setAttrLeaf, title: r.leafTitle }));
    check('scoped: replace on an own-region descendant applies', r.replaceLeaf.applied === 1 && r.leafText === 'y', JSON.stringify({ r: r.replaceLeaf, text: r.leafText }));
    check('scoped: text on an own-region descendant applies', r.textInner.applied === 1 && r.innerText === 'updated', JSON.stringify({ r: r.textInner, text: r.innerText }));
    check('scoped: remove on an own-region descendant applies', r.removeInner.applied === 1 && !r.innerExists, JSON.stringify(r.removeInner));
    check('raw: fragmentPatcher.binary without a scope stays document-wide', r.rawOutside.applied === 1 && r.rawOutsideTitle === 'raw-ok', JSON.stringify({ r: r.rawOutside, title: r.rawOutsideTitle }));
    check('M2: empty attr name is malformed', r.badAttrEmpty.malformed === true && r.badAttrEmpty.applied === 0, JSON.stringify(r.badAttrEmpty));
    check('M2: whitespace attr name is malformed', r.badAttrSpace.malformed === true && r.badAttrSpace.applied === 0, JSON.stringify(r.badAttrSpace));
    check('M2: removeAttr whitespace name is malformed', r.badRemoveAttr.malformed === true, JSON.stringify(r.badRemoveAttr));
    check('M2: empty style name is malformed', r.badStyleEmpty.malformed === true, JSON.stringify(r.badStyleEmpty));
    check('M2: whitespace style name is malformed', r.badStyleSpace.malformed === true, JSON.stringify(r.badStyleSpace));
    check('M2: a valid style name still applies', r.goodStyle.applied === 1 && r.leafColor === 'red', JSON.stringify({ r: r.goodStyle, color: r.leafColor }));
    check('M2: a per-op throw refuses that op and applies the rest', r.throws.malformed === false && r.throws.applied === 1 && r.throws.refused === 1 && r.afterThrowText === 'after-throw', JSON.stringify({ r: r.throws, text: r.afterThrowText }));
    check('no page errors', pageErrors.length === 0, pageErrors.join('; '));
    await context.close();
  } finally {
    await browser.close();
  }
}

try {
  await runSuite(chromium, 'chromium');
  await runSuite(webkit, 'webkit');
} catch (error) {
  fail++;
  console.error('PROBE ERROR', error && error.stack ? error.stack : error);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
