---
name: no-webui
description: Work on the no-webui framework itself (maintainer) — repo layout, swift build/test, the five command-plugin verbs (dev/gate/showcase/budget/wasm-island), asset embedding + icon pipeline, generated files, security invariants, house style, and maintainer pitfalls. For building an APP that uses the public API, load webui-design-system instead.
version: 1.4.0
author: Tanner D'silva, Hermes Agent
license: MIT
platforms: [macos]
metadata:
  hermes:
    tags: [no-webui, swiftui-for-web, webui, swift, design-system, maintainer, internal]
    related_skills: [webui-design-system, agent-chat-ui]
---

# no-webui — developing the framework (maintainer)

This skill is for **working on the no-webui Swift package itself**: building it,
running its gates, editing its designer assets/icons, and fixing the framework.
If you're building an **app** that composes no-webui's public API (an agent
host, a dashboard, a demo), load **`webui-design-system`** — this is the
internal skill, and the consumer-facing guidance lives there (plus the repo's
`AGENTS.md` and `Documentation/*`, which are canonical).

## Repo layout (one Package.swift)

One manifest, **14 library products / 44 targets**. Re-measure rather than
trust; the authoritative numbers come from the tool itself:

```bash
swift package describe --type json | python3 -c \
  'import json,sys,collections as c; d=json.load(sys.stdin); print(len(d["targets"]), "targets", len(d["products"]), "products"); print(c.Counter(t["type"] for t in d["targets"]))'
```

- **Library products (14):** `WebUI` (the core: view protocol, primitives,
  layouts, modifiers), `WebUIDesignSystem` (the nexus design system: tokens +
  components), `WebUIChart`, `WebUIAuth`, `WebUIServer`, `WebUIHost`,
  `WebUIBuild`, `WebUIBlocks`, `WebUIWire` (the foundation-free wire leaf — the
  shared core, the markup DSL, the attribute model, the island contract),
  `WebUICanvas`, `WebUICanvaWorkspace`, `WebUIWorkspaces`, `WebUISync`,
  `WebUIClientRuntime` (the wasi entry harness: island artifacts' shared
  `webui_*` export surface, not a monolith client).
- **Executables:** `WebUIExample` (:9090 demo; `--auth` is the auth demo on
  :9091), `WebUIProbe` (`--styled` / `--cascade` / `--event-deck` / `bench`),
  `WebUIShowcase` (the static generator, `--serve` for the live server on
  :9092, `--block <name>` for one standalone block), `WebUISmokeTest` (the
  interactive page the smoke gates drive), `WebUITool` (the asset/icon/wasm
  tool the build plugs invoke), and the `*Island` products.
- **Plugins:** `WebUIBuildPlugin`, `WebUIEmbedPlugin` (build tools),
  `WebUIDevPlugin`, `WebUIGatePlugin`, `WebUIShowcasePlugin`,
  `WebUIBudgetPlugin`, `WebUIIslandPlugin` (command plugins).
- **`designer/`** — the design system's working dir: `assets/design-system.css`
  + `assets/webui-engine.js` (the client runtime, read at build time),
  `icons/icon-manifest.json`, `previews/` (regenerated artifacts), and the
  `*.mjs` node gates.

## Build & test

```bash
swift build                  # build-tool plugins regenerate the generated sources
swift test --no-parallel      # the always-on gate (asserts embedded css/js == designer/assets sources)
swift run WebUIExample        # example server on :9090
```

**The test count is measured, never asserted.** Re-count instead of trusting a
number in this file:

```bash
grep -rho '@Test' Tests/ | wc -l     # @Test DECLARATIONS
swift test --no-parallel 2>&1 | grep -oE 'Test run with [0-9]+ tests' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s"s executed"}'
```

Swift Testing prints one summary line per test target, so the second command
sums six of them. At 13.0 the tree carries **4,231 `@Test` declarations**
(measured); the executed count comes from the second command and is not 1:1
with the declaration count. Quote either only with the recipe, because it rots.

The wasm products need the official swift 6.4 wasm SDK via the **swiftly shim**
(the Xcode frontend cannot read the sdk's prebuilt modules and lacks
`swift-autolink-extract`). Do *not* `source ~/.swiftly/env.sh` in a spawn
context — that is PATH-order-dependent; the `wasm-island` verb resolves the
toolchain itself. Full stage map: `Documentation/ASSEMBLY.md`.

## Plugin verbs (command plugins)

There are **five custom verbs**, and the rest are *subcommands* of two of them.
SwiftPM's command capability carries exactly one verb per plugin and
`performCommand` never receives the invoking verb, so `dev` and `gate`
dispatch from their first argument.

| verb | run | what it does |
|---|---|---|
| `dev serve` | `swift package --disable-sandbox plugin dev serve [--port 9123]` | hosts the `WebUISmokeTest` server (Ctrl+C stops it) |
| `dev showcase-serve` | `swift package --disable-sandbox plugin dev showcase-serve [--port 9092]` | hosts the live swift-generated showcase |
| `dev probe` | `swift package plugin dev probe [port]` | connect-based port check (no sandbox flag) |
| `dev watch` | `swift package --disable-sandbox plugin dev watch [--port N] [--product P] [--scratch DIR] [--cycles N] [--interval-ms N] [--timeout S] [--islands none\|all\|Product,…] [--dry-run]` | rebuild-and-reload loop that keeps a server up across edits |
| `gate smoke` | `swift package --disable-sandbox plugin gate smoke` | self-contained gate: spawns the server, checks served-asset byte integrity + page signatures + CSP + the pinned interactive-component count, tears down |
| `gate fullstack-smoke` | `swift package --disable-sandbox plugin gate fullstack-smoke` | live WS round-trips (click/echo/redirect/optimistic) via a node driver |
| `gate release` | `swift package --disable-sandbox plugin gate release` | the whole release rung list (build → test → budget → smoke → fullstack-smoke …) |
| `showcase` | `swift package plugin showcase --allow-writing-to-package-directory [--output <path>]` | regenerates `designer/previews/showcase.html` |
| `budget` | `swift package plugin budget` | fails when any shipped surface (engine, design-system sheet, shell, island artifact) exceeds its pinned size ceiling. read-only, no sandbox flag |
| `wasm-island` | `swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--sdk <name>] [--output <dir>] [--no-strip]` | cross-builds island products with the wasm SDK into the isolated `.build/wasm-island-scratch/<sdk>/<plain\|abi>` root, gzips each, audits the dependency graph / symbols / export surface, strips name table + DWARF unless `--no-strip`, and writes `.build/wasm-islands/IslandsManifest.json` |

- **`--disable-sandbox` is mandatory for anything that binds**
  (`dev serve`, `dev showcase-serve`, `dev watch`, `gate …`, `wasm-island`).
  The command-plugin sandbox forbids `listen()` — `bind()` fails with `EPERM`
  even with the local-network permission (which is outbound-only).
  `dev probe` and `budget` need no flag; `showcase` needs the
  `--allow-writing-to-package-directory` approval flag instead.
- `serve`, `smoke`, `fullstack-smoke`, `probe`, `showcase-serve` are **not**
  top-level verbs — they are `dev`/`gate` subcommands. Confirm the live list
  with `swift package plugin --list` before writing a command down.
- **The `.build` lock:** a running plugin invocation holds the package `.build`
  lock for its whole run, so never run a gate while `dev serve` (or any plugin)
  is up, and never expect a client-style plugin to query a server owned by
  another invocation.

## Asset embedding

- Edit `designer/assets/design-system.css` / `webui-engine.js`, then
  `swift build` — `WebUIBuildPlugin` (a build tool plugin, runs automatically)
  regenerates five generated sources: `Assets+Generated.swift` and
  `IconLibrary.swift` into the `WebUI` target's plugin output, and
  **`DesignTokens+Generated.swift` plus `SheetClass+Generated.swift` and
  `PageScope+Generated.swift`** into `WebUIDesignSystem`'s.
- `swift build` prints the measured asset facts every run — the CSS byte count,
  every JS payload's byte count, the token count (`(174 tokens)`), the sheet
  class census and the page scope count. **Read them there; never copy a
  number into prose.** A mismatch between the printed size and
  `designer/assets/*` is the fastest way to spot a stale generated source.
- `designer/previews/designer-preview.html` links the sheet directly (live
  preview, no build step).
- `designer/previews/showcase.html` is a **generated** artifact — regenerate it
  (`showcase` verb), never hand-edit. Its live equivalent is
  `WebUIShowcase --serve` (renders the same page from Swift per request).

## Icon pipeline

- `designer/icons/icon-manifest.json` (name, category, title, tags, viewBox,
  inner svg geometry) → the build-tool plugin regenerates `IconLibrary.swift` →
  `IconName` cases. `swift build` prints the icon count (`generated 618 icons`).
- `WebUITool` is the catalog tool — note the `icons` subcommand:

  ```bash
  swift run WebUITool icons lint           --manifest designer/icons/icon-manifest.json
  swift run WebUITool icons list           --manifest designer/icons/icon-manifest.json --category actions
  swift run WebUITool icons stats          --manifest designer/icons/icon-manifest.json
  swift run WebUITool icons render-preview --manifest designer/icons/icon-manifest.json --output designer/previews/icons-preview.html
  ```

  Its other subcommands are `assets` and `wasm`. See `Documentation/ICONS.md`.
- `IconSanitizer.sanitize()` is a parse-and-reemit allowlist for custom icons
  (only geometry elements + presentation attributes re-emit).

## Generated files (never hand-edited)

`Assets+Generated.swift`, `IconLibrary.swift`, `DesignTokens+Generated.swift`,
`SheetClass+Generated.swift`, `PageScope+Generated.swift` live under
`.build/plugins/outputs/…` (gitignored) and are regenerated by `swift build`.
If a build fails on a plugin error, check `designer/assets/` still contains both
css/js files.

## Security invariants (never weaken)

CSP with per-document nonce; `sanitizeURL()` blocks `javascript:`/`data:`/
`vbscript:`; runtime HTML sanitization (strips `<script>`, `on*`, unsafe
`href`/`src`/`action`/`xlink:href` on real parsed nodes); prototype-pollution
guard in `State.set()`; `htmlEscape` on all emitted attributes; stateless
HMAC-SHA256 CSRF tokens (single-use pre-auth via `SingleUseTokenStore` with
`maxOutstandingPerKey`); `Mutex`-backed state; growth caps (`EventRouter`
`maxHandlers` 10,000, `ObserverList.maxObservers`); SVG icon sanitization
allowlist; bounded wire parsing (`JSONValue.maxNestingDepth` 128); websocket
render binding (per-render token). The detailed table is in
`Documentation/ARCHITECTURE.md`.

## House style for contributions

- **No-prefix BEM classes** (`.button`, `.button--primary`, `.card`,
  `.list__item`); `br-` appears only in keyframe names.
- **Token-only values** in component CSS; tokens single-sourced in the CSS
  (`design-system.css` is the vocabulary's source of truth — the Swift
  `WebUITheme`/`@Theme` surface is the *typed* way to restate them, not a second
  palette to keep in sync).
- **Cascade layers.** the sheet ships in `@layer webui, webui.utilities`, so
  *unlayered* css always wins: an app's own sheet, `rawStyles`, and the theme sheet
  outrank the framework by origin. restyling a component needs no `!important` and
  no matching specificity.
- **Comments**: `design-system.css` may carry designer notes (the build minifies
  them away); the served payloads — the minified sheet, the runtime, the engine,
  the shell — are comment-free, and `ProseGuard` fails the build if one appears.
  comments otherwise live in Swift and `Documentation/*.md`.
- **Dark mode** is engine-driven: the sheet's dark rules are re-keyed on
  `[data-theme="dark"]` and a pre-paint prelude applies the stored choice before
  first paint (the prelude is inline and carries the render nonce — the page's CSP
  names it). design and verify both themes.
- **Icons, never emoji**; each icon slot needs an explicit CSS box.

## Maintainer pitfalls

- **The `:not()` form-control reset out-specifies component classes.** The
  reset `input:not(.input):not(…):not(…)` (specificity 0,9,1) overrides a plain
  `.input`/`.search-field__input` padding — exclude the component class from the
  reset chain and verify the computed style.
- **`.fill()` vs `.stretch()`**: `fill()` = `flex:1` (grows); `stretch()` = full
  cross-axis without growing. `stretch()` for fixed-width sidebars/rails,
  `fill()` for the region that should consume the rest.
- **Stale binaries:** `swift build --target` refreshes
  `.build/<triple>/debug/<Name>-tool`, not `.build/debug/<Name>`; a running
  server keeps serving the old page until restarted after a full `swift build`.
- **`Logger` methods take `Logger.Message`**, not `String`; prefer unconditional
  `Logger.warning()` over `#if DEBUG` for security-relevant warnings.
- **The smoke gate pins the interactive count with `==`.** `WebUIGatePlugin`
  asserts exactly **27** `data-component-id` attributes on the smoke page
  (6 auto-minted — 3 counter + 2 progress + 1 echo — plus the column menu, 12
  routed table controls, 6 routed chart bars, the island re-render button and
  the upload form). Add or remove an interactive component there and you must
  update the pin in `Plugins/WebUIGatePlugin/WebUIGatePlugin.swift`. Count it
  off the served page rather than trusting this sentence:
  `curl -s http://127.0.0.1:9123/ | grep -o 'data-component-id=' | wc -l`.
  The fullstack driver's check is tolerant (`>=`), so only the strict pin bites.
- **A rendered artifact showing something the source lacks = stale artifact** —
  regenerate the showcase, don't hand-edit; don't treat it as a framework bug.

## Verification — the fourteen-gate ladder plus the byte pin

Every change ships on all fourteen rungs, run in order. Each gate hosts its own
server and tears it down — never run one while `dev serve` or another gate is up
(the `.build` lock forbids concurrency). **Every rung prints its own count; this
file deliberately quotes none of them except the two source pins below, because
a copied number is a number that rots.** Read the count off the run.

1. `swift build` — the build-tool plugins regenerate `Assets+Generated.swift`,
   `IconLibrary.swift`, `DesignTokens+Generated.swift`,
   `SheetClass+Generated.swift`, `PageScope+Generated.swift`.
2. `swift test --no-parallel` — the unit/contract gate (see *Build & test* for
   the re-count).
3. `swift package --disable-sandbox plugin gate smoke` — served bytes, page
   signatures, CSP, and the **27** pinned interactive components.
4. `swift package --disable-sandbox plugin gate fullstack-smoke` — live WS
   round-trips (click/echo/redirect/optimistic).
5. `node designer/browser-smoke.mjs` — real-DOM layout gate, headless
   Chromium.
6. `node designer/showcase-ws-smoke.mjs` — stable-id dispatch gate against
   the showcase server (a raw client, never patches the runtime).
7. `node designer/blocks-sweep.mjs` — every standalone block at
   320/768/1440, both themes, no overflow.
8. `node designer/chart-mobile-audit.mjs` — chart text ≥ 11px and fully
   visible plots across six viewports × both themes.
9. `node designer/rtl-audit.mjs` — both directions × both themes × three
   widths, mirrored-order assertions against an ltr control.
10. `node designer/acceptance-demo.mjs` — the four acceptance routes (dashboard,
    click round-trip, form POST, file upload) end to end.
11. `node designer/event-deck-probe.mjs` — every deck event through a real
    browser (layer A) and the probe's own socket (layer B).
12. `node designer/a11y-audit.mjs` — the six-rule accessibility gate over raw
    http (with a self-test that the rules fire).
13. `node designer/cascade-probe.mjs` — a host `StyleSheet` wins the cascade
    by origin with zero `!important`.
14. `node designer/theme-default-probe.mjs` + `engine-theme-default-probe.mjs`
    — the typed-theme and engine theme-default contracts on computed style.

Plus the **byte pin**: the showcase artifact renders **176,238 bytes**; a
docs-only change must not move it (asserted in-process by the showcase byte-pin
suite). Re-measure with
`wc -c < designer/previews/showcase.html` after a `showcase` regeneration.

- After a CSS/component change, regenerate the showcase and confirm it shows
  the change in **both** light and dark.
- `swift package plugin budget` before shipping any asset or JS edit.

## Canonical docs

`AGENTS.md` is authoritative for build/test/verbs/pitfalls; `Documentation/*`
covers `ASSEMBLY.md` (stage map), `API.md`, `DESIGN_SYSTEM.md`, `CHARTS.md`,
`ICONS.md`, `ISLANDS.md`, `ARCHITECTURE.md`. **Consumers** of the public API →
`webui-design-system`.
