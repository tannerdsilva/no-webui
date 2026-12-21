#!/usr/bin/env node
// designer/chart-ticks-probe.mjs  the S-B15 chart / accent-delta browser gate.
//
// self-contained (no server, page.setContent with pinned svg fixtures) and run
// on both engines — chromium + webkit. it asserts three things:
//
//   (a) a 12-category banded x axis with tickCount: 8 and long labels: the
//       rendered x tick <text> bounding boxes do not overlap horizontally, and
//       the request thinned to at most the collision stride's labels.
//   (b) a donut whose centre total is 124800: the compacted centre text
//       "124.8k" fits inside the hole (text bbox width <= hole diameter).
//   (c) the computed colour of `.stat-card--accent .delta--down` equals
//       --color-danger-on-accent (#fecaca) and of `.stat-card--accent
//       .delta--up` equals --color-success-on-accent (#a7f3d0), in light and
//       under [data-theme="dark"], with the shipped sheet injected as <style>.
//
// the two svg fixtures are pinned copies of what ChartSVGEmitter emits for the
// specs ChartLayoutTests pins ("a requested x tickCount never bypasses the
// banded collision stride" and "the tick and donut probe fixtures match the
// emitter's pinned markup"): 12 categories "Very long 1".."Very long 12" at
// width 490 with tickCount 8 (id tick-probe); sectors 60_000 / 64_800 at
// innerRadius 0.55 (id donut-probe). if the emitter output moves, update the
// fixture in both places.
//
// usage: node designer/chart-ticks-probe.mjs
// exits 1 on any failure; prints PASS / FAIL lines per engine.

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SHEET = readFileSync(join(ROOT, "designer/assets/design-system.css"), "utf8");

const TICKS_FIXTURE = "<figure class=\"chart\" id=\"tick-probe\" style=\"--chart-w:490px\" role=\"img\" aria-label=\"Chart with 12 marks\"><div class=\"chart__plot\"><svg class=\"chart__svg\" viewBox=\"0 0 490 320\" width=\"490\" height=\"320\" role=\"presentation\"><line class=\"chart__grid\" x1=\"44\" y1=\"280\" x2=\"474\" y2=\"280\"/><line class=\"chart__grid\" x1=\"44\" y1=\"171.67\" x2=\"474\" y2=\"171.67\"/><line class=\"chart__grid\" x1=\"44\" y1=\"63.33\" x2=\"474\" y2=\"63.33\"/><line class=\"chart__grid chart__grid--v\" x1=\"59.42\" y1=\"20\" x2=\"59.42\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"95.71\" y1=\"20\" x2=\"95.71\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"132\" y1=\"20\" x2=\"132\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"168.28\" y1=\"20\" x2=\"168.28\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"204.57\" y1=\"20\" x2=\"204.57\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"240.86\" y1=\"20\" x2=\"240.86\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"277.14\" y1=\"20\" x2=\"277.14\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"313.43\" y1=\"20\" x2=\"313.43\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"349.72\" y1=\"20\" x2=\"349.72\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"386\" y1=\"20\" x2=\"386\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"422.29\" y1=\"20\" x2=\"422.29\" y2=\"280\"/><line class=\"chart__grid chart__grid--v\" x1=\"458.58\" y1=\"20\" x2=\"458.58\" y2=\"280\"/><line class=\"chart__baseline\" x1=\"44\" y1=\"280\" x2=\"474\" y2=\"280\"/><g><title>V: 1</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 1\" x=\"45.81\" y=\"258.33\" width=\"27.22\" height=\"21.67\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"38.12\" y=\"228.33\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"59.42\" y=\"242.33\" text-anchor=\"middle\">V: 1</text></g></g><g><title>V: 2</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 2\" x=\"82.1\" y=\"236.67\" width=\"27.22\" height=\"43.33\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"74.41\" y=\"206.67\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"95.71\" y=\"220.67\" text-anchor=\"middle\">V: 2</text></g></g><g><title>V: 3</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 3\" x=\"118.39\" y=\"215\" width=\"27.22\" height=\"65\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"110.7\" y=\"185\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"132\" y=\"199\" text-anchor=\"middle\">V: 3</text></g></g><g><title>V: 4</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 4\" x=\"154.68\" y=\"193.33\" width=\"27.22\" height=\"86.67\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"146.98\" y=\"163.33\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"168.28\" y=\"177.33\" text-anchor=\"middle\">V: 4</text></g></g><g><title>V: 5</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 5\" x=\"190.96\" y=\"171.67\" width=\"27.22\" height=\"108.33\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"183.27\" y=\"141.67\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"204.57\" y=\"155.67\" text-anchor=\"middle\">V: 5</text></g></g><g><title>V: 6</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 6\" x=\"227.25\" y=\"150\" width=\"27.22\" height=\"130\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"219.56\" y=\"120\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"240.86\" y=\"134\" text-anchor=\"middle\">V: 6</text></g></g><g><title>V: 7</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 7\" x=\"263.54\" y=\"128.33\" width=\"27.22\" height=\"151.67\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"255.84\" y=\"98.33\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"277.14\" y=\"112.33\" text-anchor=\"middle\">V: 7</text></g></g><g><title>V: 8</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 8\" x=\"299.82\" y=\"106.67\" width=\"27.22\" height=\"173.33\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"292.13\" y=\"76.67\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"313.43\" y=\"90.67\" text-anchor=\"middle\">V: 8</text></g></g><g><title>V: 9</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 9\" x=\"336.11\" y=\"85\" width=\"27.22\" height=\"195\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"328.42\" y=\"55\" width=\"42.6\" height=\"20\" rx=\"4\"/><text x=\"349.72\" y=\"69\" text-anchor=\"middle\">V: 9</text></g></g><g><title>V: 10</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 10\" x=\"372.4\" y=\"63.33\" width=\"27.22\" height=\"216.67\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"361.38\" y=\"33.33\" width=\"49.25\" height=\"20\" rx=\"4\"/><text x=\"386\" y=\"47.33\" text-anchor=\"middle\">V: 10</text></g></g><g><title>V: 11</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 11\" x=\"408.68\" y=\"41.67\" width=\"27.22\" height=\"238.33\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"397.67\" y=\"11.67\" width=\"49.25\" height=\"20\" rx=\"4\"/><text x=\"422.29\" y=\"25.67\" text-anchor=\"middle\">V: 11</text></g></g><g><title>V: 12</title><rect class=\"chart__mark chart__c1 chart__bar\" id=\"tick-probe-mark-Very long 12\" x=\"444.97\" y=\"20\" width=\"27.22\" height=\"260\" rx=\"0\"/><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"433.95\" y=\"-10\" width=\"49.25\" height=\"20\" rx=\"4\"/><text x=\"458.58\" y=\"4\" text-anchor=\"middle\">V: 12</text></g></g><text class=\"chart__axis-label chart__axis-label--x\" x=\"59.42\" y=\"296\" text-anchor=\"middle\">Very long 1</text><text class=\"chart__axis-label chart__axis-label--x\" x=\"204.57\" y=\"296\" text-anchor=\"middle\">Very long 5</text><text class=\"chart__axis-label chart__axis-label--x\" x=\"349.72\" y=\"296\" text-anchor=\"middle\">Very long 9</text><text class=\"chart__axis-label\" x=\"38\" y=\"283\" text-anchor=\"end\">0</text><text class=\"chart__axis-label\" x=\"38\" y=\"174.67\" text-anchor=\"end\">5</text><text class=\"chart__axis-label\" x=\"38\" y=\"66.33\" text-anchor=\"end\">10</text></svg></div><table class=\"chart__sr\" role=\"presentation\"><caption>Chart data</caption><thead><tr><th scope=\"col\">Category</th><th scope=\"col\">Value</th></tr></thead><tbody><tr><th scope=\"row\">Very long 1</th><td>1</td></tr><tr><th scope=\"row\">Very long 2</th><td>2</td></tr><tr><th scope=\"row\">Very long 3</th><td>3</td></tr><tr><th scope=\"row\">Very long 4</th><td>4</td></tr><tr><th scope=\"row\">Very long 5</th><td>5</td></tr><tr><th scope=\"row\">Very long 6</th><td>6</td></tr><tr><th scope=\"row\">Very long 7</th><td>7</td></tr><tr><th scope=\"row\">Very long 8</th><td>8</td></tr><tr><th scope=\"row\">Very long 9</th><td>9</td></tr><tr><th scope=\"row\">Very long 10</th><td>10</td></tr><tr><th scope=\"row\">Very long 11</th><td>11</td></tr><tr><th scope=\"row\">Very long 12</th><td>12</td></tr></tbody></table></figure>";
const DONUT_FIXTURE = "<figure class=\"chart chart--pie\" id=\"donut-probe\" style=\"--chart-w:640px\" role=\"img\" aria-label=\"Chart with 2 marks\"><div class=\"chart__plot\"><svg class=\"chart__svg\" viewBox=\"0 0 640 320\" width=\"640\" height=\"320\" role=\"presentation\"><g class=\"chart__mark chart__c1 chart__sector\" id=\"donut-probe-mark-0\"><title>A: 48%</title><path d=\"M320,12 A148,148 0 0 1 337.84,306.92 L329.81,240.81 A81.4,81.4 0 0 0 320,78.6 Z\"/></g><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"406.54\" y=\"123.07\" width=\"55.9\" height=\"20\" rx=\"4\"/><text x=\"434.49\" y=\"137.07\" text-anchor=\"middle\">A: 48%</text></g><g class=\"chart__mark chart__c2 chart__sector\" id=\"donut-probe-mark-1\"><title>B: 52%</title><path d=\"M337.84,306.92 A148,148 0 1 1 320,12 L320,78.6 A81.4,81.4 0 1 0 329.81,240.81 Z\"/></g><g class=\"chart__tip\" aria-hidden=\"true\"><rect x=\"177.56\" y=\"136.93\" width=\"55.9\" height=\"20\" rx=\"4\"/><text x=\"205.51\" y=\"150.93\" text-anchor=\"middle\">B: 52%</text></g></svg></div><figcaption class=\"chart__legend chart__legend--bottom\"><span class=\"chart__legend-item\"><span class=\"chart__swatch chart__c1\"></span>A</span><span class=\"chart__legend-item\"><span class=\"chart__swatch chart__c2\"></span>B</span></figcaption><figcaption class=\"chart__donut-center\"><span class=\"chart__donut-value\">124.8k</span><span class=\"chart__donut-label\">Total</span></figcaption><table class=\"chart__sr\" role=\"presentation\"><caption>Chart data</caption><thead><tr><th scope=\"col\">Category</th><th scope=\"col\">Value</th><th scope=\"col\">Share</th></tr></thead><tbody><tr><th scope=\"row\">A</th><td>60k</td><td>48%</td></tr><tr><th scope=\"row\">B</th><td>64.8k</td><td>52%</td></tr></tbody></table></figure>";

const html = (body) =>
  `<!doctype html><html><head><meta charset="utf-8"><style>${SHEET}</style></head><body>${body}</body></html>`;

function hexToRgb(hex) {
  const h = hex.replace("#", "");
  return `rgb(${parseInt(h.slice(0, 2), 16)}, ${parseInt(h.slice(2, 4), 16)}, ${parseInt(h.slice(4, 6), 16)})`;
}

async function runEngine(name, launcher) {
  let pass = 0;
  let fail = 0;
  const ok = (m) => { pass++; console.log(`  PASS [${name}] ${m}`); };
  const bad = (m) => { fail++; console.log(`  FAIL [${name}] ${m}`); };

  const browser = await launcher.launch();
  const page = await browser.newPage({ viewport: { width: 900, height: 1200 } });

  // (a) banded x ticks: no horizontal overlap with tickCount: 8.
  await page.setContent(html(`<div style="width:490px">${TICKS_FIXTURE}</div>`));
  const ticks = await page.evaluate(() => {
    const labels = [...document.querySelectorAll("figure#tick-probe .chart__axis-label--x")];
    return labels.map((el) => {
      const r = el.getBoundingClientRect();
      return { text: el.textContent, left: r.left, right: r.right };
    });
  });
  if (ticks.length < 2) {
    bad(`banded ticks: expected thinned x labels, got ${ticks.length}`);
  } else {
    ticks.sort((a, b) => a.left - b.left);
    let overlaps = 0;
    for (let i = 0; i + 1 < ticks.length; i++) {
      if (ticks[i].right > ticks[i + 1].left + 0.5) { overlaps++; }
    }
    const texts = ticks.map((t) => t.text).join(", ");
    if (overlaps === 0) { ok(`banded ticks: ${ticks.length} labels (${texts}) do not overlap`); }
    else { bad(`banded ticks: ${overlaps} overlapping label pair(s) in (${texts})`); }
    if (ticks.length <= 3) { ok(`banded ticks: tickCount 8 thinned to ${ticks.length} labels`); }
    else { bad(`banded ticks: tickCount 8 left ${ticks.length} labels (expected <= 3)`); }
  }

  // (b) donut centre 124.8k fits inside the hole.
  await page.setContent(html(`<div style="width:640px">${DONUT_FIXTURE}</div>`));
  const donut = await page.evaluate(() => {
    const value = document.querySelector("figure#donut-probe .chart__donut-value");
    const svg = document.querySelector("figure#donut-probe svg");
    if (!value || !svg) { return null; }
    const vr = value.getBoundingClientRect();
    const sr = svg.getBoundingClientRect();
    const vb = (svg.getAttribute("viewBox") || "").trim().split(/\s+/).map(Number);
    return {
      text: value.textContent,
      textWidth: vr.width,
      svgWidth: sr.width,
      viewBoxWidth: vb[2] || sr.width,
    };
  });
  if (!donut) {
    bad("donut centre: fixture elements missing");
  } else {
    // the fixture's inner radius is 81.4 in viewBox units (path `A81.4,81.4`).
    const holeDiameter = 2 * 81.4 * (donut.svgWidth / donut.viewBoxWidth);
    if (donut.text === "124.8k") { ok(`donut centre: text is "${donut.text}"`); }
    else { bad(`donut centre: text is "${donut.text}" (expected "124.8k")`); }
    if (donut.textWidth <= holeDiameter) {
      ok(`donut centre: text width ${donut.textWidth.toFixed(1)}px <= hole diameter ${holeDiameter.toFixed(1)}px`);
    } else {
      bad(`donut centre: text width ${donut.textWidth.toFixed(1)}px exceeds hole diameter ${holeDiameter.toFixed(1)}px`);
    }
  }

  // (c) accent delta computed colours in light and dark.
  const card = `<div class="stat-card stat-card--accent" style="width:320px;padding:24px">` +
    `<span class="delta delta--up" id="up">▲ 4%</span> ` +
    `<span class="delta delta--down" id="down">▼ 3%</span></div>`;
  await page.setContent(html(card));
  const light = await page.evaluate(() => ({
    up: getComputedStyle(document.getElementById("up")).color,
    down: getComputedStyle(document.getElementById("down")).color,
  }));
  const successRgb = hexToRgb("#a7f3d0");
  const dangerRgb = hexToRgb("#fecaca");
  if (light.up === successRgb) { ok(`accent delta: light .delta--up = ${light.up}`); }
  else { bad(`accent delta: light .delta--up = ${light.up} (expected ${successRgb})`); }
  if (light.down === dangerRgb) { ok(`accent delta: light .delta--down = ${light.down}`); }
  else { bad(`accent delta: light .delta--down = ${light.down} (expected ${dangerRgb})`); }

  await page.evaluate(() => { document.documentElement.setAttribute("data-theme", "dark"); });
  const dark = await page.evaluate(() => ({
    up: getComputedStyle(document.getElementById("up")).color,
    down: getComputedStyle(document.getElementById("down")).color,
  }));
  if (dark.up === successRgb) { ok(`accent delta: dark .delta--up = ${dark.up}`); }
  else { bad(`accent delta: dark .delta--up = ${dark.up} (expected ${successRgb})`); }
  if (dark.down === dangerRgb) { ok(`accent delta: dark .delta--down = ${dark.down}`); }
  else { bad(`accent delta: dark .delta--down = ${dark.down} (expected ${dangerRgb})`); }

  await browser.close();
  return { pass, fail };
}

const engines = [["chromium", chromium], ["webkit", webkit]];
let totalFail = 0;
for (const [name, launcher] of engines) {
  try {
    const { pass, fail } = await runEngine(name, launcher);
    totalFail += fail;
    console.log(`CHART TICKS PROBE ${name}: ${fail === 0 ? "PASS" : "FAIL"} (${pass} pass, ${fail} fail)`);
  } catch (error) {
    totalFail += 1;
    console.log(`  FAIL [${name}] ${error && error.message ? error.message : String(error)}`);
    console.log(`CHART TICKS PROBE ${name}: FAIL (0 pass, 1 fail)`);
  }
}
process.exit(totalFail === 0 ? 0 : 1);
