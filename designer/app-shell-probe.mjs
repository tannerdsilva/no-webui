#!/usr/bin/env node
// designer/app-shell-probe.mjs — the WebUIAppShell landmark frame contract.
//
// The shell is a pure Swift render (no engine, no server): the probe injects
// the shipped `design-system.css` working sheet as a <style> block and the
// exact markup `WebUIAppShell` renders for the full-shell fixture pinned in
// `Tests/WebUITests/WebUIAppShellTests.swift` (the `fullShellExactBytes` case:
// brand Acme, a Docs link, a "Body" main, a "© Acme" footer), then measures the
// browser's behaviour.
//
// Matrix (per engine):
//   (a) the skip link is the first focusable element (one Tab — Alt+Tab on
//       WebKit/macOS, Safari's tab-to-links gesture — lands on it)
//   (b) it is visually hidden until focused (off-screen bounding box, computed
//       transform) and visible on focus (transform none, on-screen box)
//   (c) Enter on the skip link moves focus to `#main` (tabindex="-1")
//   (d) landmark roles resolve: banner, named navigation "Primary", main,
//       contentinfo — each finds the shell's element
//   (e) header/nav/main/footer are visible and inside `.app-shell`
//
// Usage: node designer/app-shell-probe.mjs
//        (runs chromium + webkit; exit 1 on failure)

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SHEET = readFileSync(join(ROOT, "designer", "assets", "design-system.css"), "utf8");

// the exact bytes of WebUIAppShell("Acme", navigation: Docs link, footer: © Acme) { Body }
const SHELL =
  '<div class="app-shell"><a class="skip-link" href="#main">Skip to content</a>' +
  '<header class="app-shell__header"><span class="app-shell__brand">Acme</span>' +
  '<nav class="app-shell__nav" aria-label="Primary"><a href="/docs">Docs</a></nav></header>' +
  '<main id="main" class="app-shell__main" tabindex="-1">Body</main>' +
  '<footer class="app-shell__footer">© Acme</footer></div>';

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

async function openPage(browser) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await context.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(e.message));
  await page.setContent(
    `<!doctype html><html lang="en"><head><meta charset="utf-8"><style>${SHEET}</style></head><body>${SHELL}</body></html>`
  );
  await page.waitForTimeout(50);
  return { page, context, pageErrors };
}

const skipState = (page) =>
  page.evaluate(() => {
    const el = document.querySelector(".skip-link");
    const rect = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    return {
      active: document.activeElement === el,
      activeTag: document.activeElement && document.activeElement.tagName,
      activeId: document.activeElement && document.activeElement.id,
      transform: cs.transform,
      visibility: cs.visibility,
      display: cs.display,
      rect: { top: rect.top, bottom: rect.bottom, left: rect.left, right: rect.right, width: rect.width, height: rect.height },
      scrollY: window.scrollY,
    };
  });

async function runSuite(browserType, name) {
  console.log(`\n=== ${name} (${browserType.name()}) ===`);
  // WebKit on macOS (Safari's default) skips links on a plain Tab and reaches
  // them with Option+Tab (Playwright's "Alt+Tab"); chromium tabs to links
  // directly. both are the engine's real keyboard-navigation gesture.
  const tabKey = browserType.name() === "webkit" ? "Alt+Tab" : "Tab";
  const browser = await browserType.launch();
  try {
    const { page, context, pageErrors } = await openPage(browser);

    // (b) hidden before focus: translated off-screen, in the layout but not in the viewport.
    let state = await skipState(page);
    check(
      "skip link is off-screen before focus",
      state.transform !== "none" && state.rect.bottom <= 0 && state.visibility !== "hidden" && state.display !== "none",
      JSON.stringify(state)
    );

    // (a) the first keyboard stop is the skip link (the first focusable element).
    await page.keyboard.press(tabKey);
    state = await skipState(page);
    check(`the first Tab stop (${tabKey}) lands on the skip link`, state.active === true && state.activeTag === "A", JSON.stringify(state));

    // (b) visible on focus: transform none, box in the viewport.
    check(
      "skip link becomes visible on focus",
      state.transform === "none" && state.rect.top >= 0 && state.rect.bottom > 0 && state.rect.width > 0 && state.rect.height > 0,
      JSON.stringify(state)
    );

    // (c) Enter moves focus to #main.
    await page.keyboard.press("Enter");
    await page.waitForTimeout(80);
    const afterEnter = await page.evaluate(() => {
      const main = document.getElementById("main");
      return {
        activeId: document.activeElement && document.activeElement.id,
        activeTag: document.activeElement && document.activeElement.tagName,
        mainTabindex: main.getAttribute("tabindex"),
        hasFocus: document.activeElement === main,
        hash: window.location.hash,
      };
    });
    check(
      "Enter on the skip link moves focus to #main",
      afterEnter.hasFocus === true && afterEnter.activeId === "main" && afterEnter.mainTabindex === "-1",
      JSON.stringify(afterEnter)
    );

    // (d) landmark roles resolve.
    const bannerCount = await page.getByRole("banner").count();
    const navCount = await page.getByRole("navigation", { name: "Primary" }).count();
    const mainCount = await page.getByRole("main").count();
    const contentinfoCount = await page.getByRole("contentinfo").count();
    check("getByRole('banner') finds the header", bannerCount === 1, `count=${bannerCount}`);
    check("getByRole('navigation', { name: 'Primary' }) finds the nav", navCount === 1, `count=${navCount}`);
    check("getByRole('main') finds main", mainCount === 1, `count=${mainCount}`);
    check("getByRole('contentinfo') finds the footer", contentinfoCount === 1, `count=${contentinfoCount}`);

    // (e) the four landmarks are visible and inside .app-shell.
    const layout = await page.evaluate(() => {
      const shell = document.querySelector(".app-shell");
      const parts = [".app-shell__header", ".app-shell__nav", ".app-shell__main", ".app-shell__footer"].map((sel) => {
        const el = document.querySelector(sel);
        const r = el.getBoundingClientRect();
        const cs = getComputedStyle(el);
        return {
          sel,
          inside: shell.contains(el),
          visible: r.width > 0 && r.height > 0 && cs.display !== "none" && cs.visibility !== "hidden" && r.bottom > 0 && r.top < window.innerHeight,
          rect: { top: r.top, bottom: r.bottom, width: r.width, height: r.height },
        };
      });
      const shellRect = shell.getBoundingClientRect();
      return { parts, shellHeight: shellRect.height, viewportHeight: window.innerHeight };
    });
    for (const part of layout.parts) {
      check(`${part.sel} is visible and inside .app-shell`, part.inside && part.visible, JSON.stringify(part));
    }
    check(
      "the shell fills at least the viewport height",
      layout.shellHeight >= layout.viewportHeight,
      JSON.stringify({ shellHeight: layout.shellHeight, viewportHeight: layout.viewportHeight })
    );

    check("no page errors", pageErrors.length === 0, pageErrors.join("; "));
    await context.close();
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
