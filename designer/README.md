# WebUI — Designer Sandbox

Welcome. This is where you edit the CSS and JS for the WebUI component library.
Everything here is plain HTML, CSS, and JavaScript — no build tools, no
terminal, no Swift code.

## What you need

- **A text editor** (VS Code, Sublime Text, Cursor — anything)
- **A browser** (Chrome, Safari, Firefox — open the preview file)

That's it. No npm install. No dev server. No build step.

## How it works

```
no-webui/
├── designer/                    ← YOU ARE HERE — your workspace
│   ├── assets/
│   │   ├── design-system.css    ← THE file you edit (8,100+ lines)
│   │   ├── engine/              ← the modular client runtime (core/ + features/)
│   │   └── webui-shell.js       ← the offline shell
│   ├── icons/
│   │   └── icon-manifest.json   ← the svg icon catalog (618 glyphs, edit to add)
│   ├── previews/
│   │   ├── designer-preview.html  ← OPEN THIS IN YOUR BROWSER
│   │   ├── showcase.html        ← full generated reference page
│   │   └── icons-preview.html   ← icon visual QA page (all glyphs, 3 sizes, both themes)
│   └── README.md                ← this file
├── Sources/                     ← Swift source (you don't touch this)
│   ├── WebUI/                   ← framework code
│   └── WebUITool/               ← the build-time toolset (assets / icons / wasm)
└── ...                          ← other project files
```

### Your workflow

```
1. EDIT   designer/assets/design-system.css   (or designer/assets/webui-kernel.js / designer/assets/engine/features/*.js)
2. SAVE   the file
3. RELOAD designer/previews/designer-preview.html  in your browser
```

Changes appear instantly. No server, no terminal, no waiting.

### When you're done

The build system reads directly from `designer/assets/`. There is no sync step.
When anyone runs `swift build`, it automatically picks up your latest changes
from this directory and embeds them into the framework as compiled-in assets.

### Icons

The svg icon catalog lives in `designer/icons/icon-manifest.json`. to add or
edit an icon:

1. EDIT `designer/icons/icon-manifest.json` (name, category, title, tags,
   `viewBox`, and the inner svg geometry — copy from a licensed 24×24 stroke set).
2. Lint it: `swift run WebUITool icons lint --manifest designer/icons/icon-manifest.json`
3. `swift build` — the `WebUIBuildPlugin` regenerates `IconLibrary.swift`; the
   new case appears on `IconName`.
4. Preview it: `swift run WebUITool icons render-preview --manifest designer/icons/icon-manifest.json --output designer/previews/icons-preview.html`
   then open `designer/previews/icons-preview.html` (light + dark via your OS
   theme).
5. `swift test` — the catalog-integrity suite proves it wired up.

full guide: `Documentation/ICONS.md`.

To see your work in the real framework, the developer runs these commands
(all single commands, no scripts):

```bash
swift package --disable-sandbox plugin dev serve             # host the real server on :9123
swift package --disable-sandbox plugin gate smoke            # asset-integrity + page-structure gate
swift package --disable-sandbox plugin gate fullstack-smoke  # live WebSocket round-trip gate
node designer/browser-smoke.mjs                              # headless-Chromium layout gate
node designer/a11y-audit.mjs                                 # six-rule accessibility gate (raw http, no browser)
swift package plugin showcase --allow-writing-to-package-directory  # refresh showcase.html
```

- `dev serve` keeps the live server up (the interactive counter / progress / echo
  demo page on http://127.0.0.1:9123). Ctrl+C stops it.
- `gate smoke` proves the CSS/JS the server serves are **byte-identical** to
  `designer/assets/`, that the page is self-contained, and that every visual
  fix survived into the deployed HTML.
- `gate fullstack-smoke` goes further — it drives **live events over the wire**
  (a click, a keystroke) and asserts the DOM patches back correctly. this
  catches event-routing bugs a static check can't.
- `browser-smoke` loads the page in headless Chromium and asserts real-layout
  invariants (left-anchored fills, label placement, no console errors). you
  need `node` + `playwright` for this one; it writes a screenshot to
  `.smoke/browser.png`.
- `a11y-audit` fetches the showcase and every block over raw http and runs the
  same six rules the Swift `A11yAudit` applies (button/image/control names,
  heading order, role-required aria): the framework's pages must ship zero
  findings. no browser, no screenshots, nothing patched.
- `showcase` regenerates `previews/showcase.html` — the full reference page —
  from the current Swift sources and embedded assets.

if you need a port check, there's a probe too:
`swift package plugin dev probe 9123`.

> why do `dev serve`/`gate smoke`/`gate fullstack-smoke` need `--disable-sandbox`? package
> plugins run in a sandbox that forbids binding a listening port (even with the
> network permission, which is outbound-only). the flag lifts the sandbox for
> that one invocation, which is what lets the server bind and listen. if you
> see `server did not become ready — run with --disable-sandbox`, that's the
> missing flag.

## The probe catalog — all 62 `designer/*.mjs` files

Every node script in `designer/` is listed here, grouped by tier. `ls designer/*.mjs | wc -l`
must print 62; if it prints anything else this table is stale. the tiers are:

1. **release-gate probes (15)** — the tree-only probes the release ladder runs.
   `swift package --disable-sandbox plugin gate release` executes the probe rung
   (the fourteen listed first below, in order) plus the `fullstack-smoke` step.
   they load the shipped sources from the working tree or serve them from their own
   stdlib server, so they never run `swift build` and cannot block on the package lock.
2. **domain / phase gates (24)** — the browser gates and phase proofs that spawn a built
   debug binary (`WebUISmokeTest` / `WebUIShowcase` / `WebUIExample` / `WebUIProbe`) or
   read a build product. run them from a normal root (see `Documentation/KERNEL.md`);
   some need the island `.wasm` artifacts (`plugin wasm-island --all`) and degrade with a
   named `SKIP` when those gitignored artifacts are absent.
3. **targeted feature probes (19)** — one feature, one contract, self-contained fixtures.
4. **preview / capture utilities (4)** — screenshots, fixture generation and measurement;
   no pass/fail.

### tier 1 — release-gate probes (15)

| probe | what it proves |
|---|---|
| `engine-load-smoke.mjs` | the kernel source loads in a tiny DOM; init + destroy |
| `engine-shard-smoke.mjs` | core ↔ client-shard install (core-only and core + shards) |
| `morph-probe.mjs` | clean-morph matrix, controlKey ladder, sanitizer strip during morph (chromium + webkit) |
| `fragment-restore-probe.mjs` | scroll / focus / form / details state across a patch; dialog + popover Escape; forced fallbacks |
| `dialog-probe.mjs` | native `<dialog data-dialog>` bridge: showModal promotion, Escape, focus return |
| `sanitizer-probe.mjs` | fragment sanitizer hostile corpus (chromium + webkit) |
| `dom-apply-scope-probe.mjs` | region-scoped `dom_apply`: foreign/outside ids refused, own region applies |
| `keyboard-toast-probe.mjs` | keymap + toast-expire kernel hooks |
| `opfs-trim-probe.mjs` | worker OPFS/IDB bounds: trim/LRU/rebuild, put temp+rename, byte log |
| `shell-offline-probe.mjs` | offline shell service worker install / precache / stamp |
| `runtime-bounds-probe.mjs` | decoder bounds + worker error replies; skips its wasm-artifact section until `plugin wasm-island` has run |
| `surface-decoder-probe.mjs` | zero-browser conformance suite for `webui-abi-surface.js` (WDL1 validate, VRAM release, per-frame allocation) |
| `ios-resume-probe.mjs` | iOS resume / stale-token recovery: visibilitychange dial, ping pong deadline, reload cooldown |
| `generic-link-probe.mjs` | `webui-abi-link.js` transport: leader election, WUI2 frames, BroadcastChannel relay |
| `fullstack-smoke.mjs` | live WebSocket round-trips against the spawned smoke server (click / echo / redirect / optimistic) — the ladder's `fullstack-smoke` step |

### tier 2 — domain / phase gates (24)

| probe | what it proves |
|---|---|
| `browser-smoke.mjs` | headless-Chromium layout + interaction gate for the smoke page (computed styles under the pruned shard, optimistic patch, scroll/details state, uploads, dialog, status chip); the island paths SKIP when the built `.wasm` artifacts are absent |
| `engine-contract-probe.mjs` | twelve contract areas in chromium/webkit: input token, file restore, checkbox, dark mode, follow-reverse, modal, keymap, navigate, wrapper-id, island-404 settle, shard gating, multi-event |
| `behaviour-probe.mjs` | the served-page behaviour dispatch matrix |
| `bundle-probe.mjs` | island bundle loader + shadow resolution (chromium + webkit) |
| `kernel-freeze-probe.mjs` | served kernel == recomputed minified kernel, the `/ui/*.js` route table, retired partial route 404s |
| `overlay-positioning-probe.mjs` | native CSS anchor + frozen fallback driver at 375 / 1280 |
| `theme-default-probe.mjs` | typed-theme contract on computed style (real demo host) |
| `engine-theme-default-probe.mjs` | engine theme-default contract: server-rendered attrs vs stored choice |
| `https-default-ws-probe.mjs` | default config (no `wsUrl`) over `https://webui.test`: wss upgrade 101 + connected engine; throwing `WebSocket` does not abort init |
| `a11y-audit.mjs` | six-rule accessibility gate over raw http (mirrors `Sources/WebUI/A11y.swift`) |
| `a11y-desktop-audit.mjs` | canvas-surface accessibility: the desktop workspace's accessible tree |
| `blocks-sweep.mjs` | every block scaffold at 320 / 768 / 1440, both themes, no overflow |
| `chart-mobile-audit.mjs` | chart text ≥ 11 px across six viewports × both themes |
| `rtl-audit.mjs` | both directions × both themes × three widths |
| `showcase-ws-smoke.mjs` | stable-id dispatch gate (raw client: one event frame → one update frame) |
| `shutdown-gate.mjs` | a server with a connected page exits on SIGTERM (no orphans) |
| `acceptance-demo.mjs` | dashboard + click round-trip + form POST + file upload against `WebUIExample` |
| `perf-gate.mjs` | 2 GB Pi 5 client budget ceilings (heap / DOM / frame deltas) on the smoke page |
| `pi5-board-gate.mjs` | physical 2 GB Pi 5 telemetry harness: `--dry-run` validates the harness and prints the plan; `--host user@pi5` measures the board |
| `phase1-desktop-gate.mjs` | phase-1 (D4) desktop workspace shell proof |
| `phase2-canva-gate.mjs` | phase-2 (D8) Canvas-2D + ten-thousand-shape editing proof |
| `phase3-multiplayer-offline-gate.mjs` | phase-3 (D12/N3a) collaborative replica + offline proof |
| `phase4-sheets-gate.mjs` | phase-4 (D14/N3b) unified canvas spreadsheet proof |
| `phase5-editor-gate.mjs` | phase-5 (D16/N3c) DocsLite `InteractiveIsland` proof |

### tier 3 — targeted feature probes (19)

| probe | what it proves |
|---|---|
| `app-shell-probe.mjs` | `WebUIAppShell` landmark frame contract against the pinned full-shell markup |
| `cascade-probe.mjs` | a host `StyleSheet` wins the cascade by origin, zero `!important` (`WebUIProbe --cascade`) |
| `chart-ticks-probe.mjs` | S-B15 chart / accent-delta gate: tick overlap, accent delta (chromium + webkit) |
| `constrained-tier-probe.mjs` | constrained-tier kernel stamp + no view transitions under mocked 2 GB device memory |
| `desktop-input-probe.mjs` | D2 desktop-input pipeline gate (pointer / keyboard over a fixture page) |
| `event-deck-probe.mjs` | W4.1 event deck: every deck event end-to-end over a real socket |
| `extension-rpc-probe.mjs` | D20 iframe extension RPC: source-verified hello, granted methods, CSP / DOM intact |
| `forms-a11y-probe.mjs` | S-B10 labelled-field + passkey-root contract |
| `generic-link-offline-probe.mjs` | N2b-2 durable link log / blob reply across a reload |
| `generic-surface-probe.mjs` | N2a-2 generic surface shim (WDL1 flush, renderNow, export doors) |
| `generic-surface-worker-probe.mjs` | N2a-1 one dedicated worker (`/ui/webui-worker.js`) serves the surface |
| `glove-api-probe.mjs` | G2-STATE-DIAG live glove-API probe (auth demo + smoke server, sequentially) |
| `layout-reorder-probe.mjs` | S-B09 layout + reorder op contract |
| `media-pipeline-probe.mjs` | D18 chunked upload + resume, File System Access save, frame-origin policy |
| `passkey-smoke.mjs` | P8 passkey browser gate against the built auth demo |
| `table-keyboard-probe.mjs` | S-B13 `WebUITable` keyboard contract |
| `url-smoke.mjs` | shared `url-payloads.json` fixture vs the kernel's url policy (a swift-side pin mirrors the spans) |
| `wasm-kernel-probe.mjs` | D6 binary-DOM wasm kernel probe — **not in the release rung yet**: its synthetic module applies a `dom_apply` stream at `_start` against ids outside the calling module's mounted region, which the region-scoped `dom_apply` contract refuses (`Documentation/BEHAVIOUR.md` "the binary `dom_apply` applier"); its fixture predates that hardening and needs reworking before it can be wired |
| `webgl2-probe.mjs` | D17 WebGL2 instanced renderer proof |

### tier 4 — preview / capture utilities (4)

| utility | what it does |
|---|---|
| `capture-previews.mjs` | full-page light + dark screenshots of the compiled previews from the build-emitted served sheet (`--check`, `--verify-url`) |
| `capture-smoke.mjs` | full-size light + dark screenshots of the live smoke page at 2×, theme flip verified |
| `passkey-fixtures.mjs` | generates the committed webauthn fixtures (fixed localhost origin + CDP virtual authenticator) |
| `root-attachment-probe.mjs` | measures the per-element cost of `:root`-attached tokens on a live URL (ad-hoc numbers, no pass/fail) |

## What's in the CSS file

The `design-system.css` file contains everything that controls how components
look. It's organized into sections:

| Section | What it controls |
|---|---|
| Design tokens (176) | Colors, fonts, spacing, shadows, radii — the foundation |
| Reset & base | Box-sizing, body defaults, focus styles |
| Button | All button variants, sizes, states |
| Input | All input states (default, error, success, disabled) |
| Card | Elevated, outlined, flat, interactive variants |
| Badge | All badge variants, sizes, dot indicator |
| Alert | Info, success, warning, danger variants |
| Tabs | Tab bar and tab items |
| Breadcrumb | Trail, separators, ellipsis collapse |
| Pagination | Page list, prev/next, ellipsis, rows-per-page select |
| Tree | Recursive rows, carets, open/closed children |
| Progress | All sizes, striped fill |
| Avatar | All sizes, initials display |
| Skeleton | Text, title, avatar, card variants |
| Stat | KPI card, trend arrow, sparkline |
| Timeline | Event rows, status dots |
| Toast | Info, success, warning, danger variants |
| Modal | Modal overlay and content |
| Chip | All chip variants |
| Spinner | All spinner sizes |
| Table | Striped/hoverable/compact variants, sort headers, select + expand controls, `.num` numeric column, `.table-wrap` scroll container |
| Description List | Two-column `dl.list--desc` |
| Tooltip | Tooltip positions |
| Empty State | Empty state layout |
| WebUI compat | Additional classes for Swift component compatibility |

## Naming convention (BEM)

Every CSS class follows this pattern:

```
.component               → the component block
.component--variant      → a variant or state
.component__element      → a child part of the component
```

**Examples:**

```css
.button                    /* the button component */
.button--primary           /* primary variant */
.button--sm                /* small size */
.button__label             /* the label inside a button */

.card                      /* the card component */
.card--elevated            /* elevated variant */
.card__body                /* the card body */
```

**Rules:**
- One underscore level max (`__` for elements)
- Two hyphens for modifiers (`--`)
- Multiple modifiers can stack: `class="button button--primary button--md"`
- Never use inline `style` attributes in production components

## Design tokens — the most important rule

**Never use raw CSS values.** Always reference a design token:

```css
/* ✅ CORRECT — uses tokens */
.my-class {
  color: var(--color-primary);
  padding: var(--space-4);
  font-size: var(--font-size-base);
  border-radius: var(--radius-md);
  box-shadow: var(--shadow-sm);
}

/* ❌ WRONG — raw values will be rejected */
.my-class {
  color: #3b82f6;
  padding: 16px;
  font-size: 16px;
  border-radius: 6px;
}
```

The preview page has a complete visual reference of all available tokens —
open `previews/designer-preview.html` and scroll through the color palette,
spacing scale, typography, shadows, and radii sections.

## If you want to add a new component

1. Add the CSS classes to `assets/design-system.css` following BEM convention
2. Add a demo to `previews/designer-preview.html` so you can see it
3. Tell Tanner — they'll create the corresponding Swift view struct

## What NOT to do

- **Don't edit files outside `designer/`** — the Swift source code is in `Sources/`
- **Don't add npm packages or external CSS/JS** — everything must be self-contained
- **Don't change the BEM convention** — the Swift code depends on it
- **Don't use raw color/spacing values** — always use `var(--token)`
- **Don't add inline styles in production components** — use CSS classes
- **Don't worry about the JS files** — they handle event routing and rarely need changes
