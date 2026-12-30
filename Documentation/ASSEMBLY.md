# Assembly

how the package assembles and verifies itself, stage by stage. source of truth
for the project tooling. see also `Documentation/ARCHITECTURE.md` for the
runtime architecture and `designer/README.md` for the designer-facing workflow.

## tooling surface — one table

every developer action is a single command. there are no shell scripts.

| task | command | sandbox |
|---|---|---|
| build (embeds assets) | `swift build` | — |
| unit tests | `swift test` | — |
| host the smoke/demo server on :9123 | `swift package --disable-sandbox plugin dev serve` | disabled (bind requires it) |
| host the auth demo on :9091 | `swift run WebUIExample --auth` | — |
| smoke gate (server + checks + teardown) | `swift package --disable-sandbox plugin gate smoke` | disabled |
| full-stack gate (server + live WS round-trips + teardown) | `swift package --disable-sandbox plugin gate fullstack-smoke` | disabled |
| release gate (islands → release build → budget → kernel freeze → probes → both smoke gates, on `.build/release-gate`) | `swift package --disable-sandbox plugin gate release` | disabled |
| watch loop (rebuild + restart on source change; `--islands none\|all\|Product,...` also cross-builds `--no-strip` islands into its own `wasm/` scratch and broadcasts a dev-reload frame, `--cycles N` counts build+serve rounds, `--dry-run` prints the plan) | `swift package --disable-sandbox plugin dev watch` | disabled |
| browser gate (playwright layout, self-contained) | `node designer/browser-smoke.mjs` | none (not a plugin) |
| port probe | `swift package plugin dev probe [port]` | on |
| regenerate showcase into designer/previews/ | `swift package plugin showcase --allow-writing-to-package-directory` | on (write permission) |
| ad-hoc showcase to any path | `swift package plugin showcase --output <path> --allow-writing-to-package-directory` | on |
| cross-build the capability islands | `swift package --disable-sandbox plugin wasm-island [--all] [--product X] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]…` | disabled |
| shipped-surface budget | `swift package plugin budget [--build-root <dir>] [--strict]` | on (read-only) |
| svg icon tooling (generate/lint/list/stats/render-preview) | `swift run WebUITool icons <verb> --manifest designer/icons/icon-manifest.json …` | on |

## stage 1 — asset embedding (build time, automatic)

`WebUIBuildPlugin` (build tool plugin) runs `WebUITool assets` during every
`swift build`. the canonical inputs live in `designer/assets/`:
`design-system.css`, the single kernel source (`webui-kernel.js`), the feature
shards (`engine/features/*.js` selected by `client-features.txt`),
`webui-anchor-fallback.js`, `webui-shell.js`, `webui-abi-surface.js`,
`webui-abi-link.js`, `webui-worker.js`, the lazily fetched `webui-dev-hud.js`, and
`page-scopes.txt`. the outputs are target-sensitive: `WebUIDesignSystem` gets
the generated catalogs (`DesignTokens+Generated.swift`,
`SheetClass+Generated.swift`, `PageScope+Generated.swift`), while `WebUI` (and
any other target) gets the embedded assets (`Assets+Generated.swift`,
`ClientFeatureNames+Generated.swift`, `ClientAssets+Generated.swift`) in the
plugin work directory (under `.build/`, gitignored). `DesignToken` stays
reachable from the wasm-clean client build, and the server-bound target embeds
the assets themselves. the same invocation emits the pruned per-page
stylesheet shards from `designer/assets/page-scopes.txt`.

to update assets: edit the files in `designer/assets/`, then `swift build`
(any plugin/gate invocation that builds `WebUI` also picks them up).

the kernel freeze (`Sources/WebUIBuild/KernelFreeze.swift`, manifest
`designer/assets/engine/kernel-freeze.json`) declares **15 roles** over the
shipped js: `kernel` (`designer/assets/webui-kernel.js`), `anchor-fallback`,
`surface`, `link`, `worker`, `shell`, `dev-hud`, the seven feature shards
(`feature-islands`, `feature-extensions`, `feature-upload` and the four deferred
live shards `feature-a11y-ext` → `engine/features/a11y-ext.js`,
`feature-dnd` → `engine/features/dnd.js`, `feature-selection` →
`engine/features/selection.js`, `feature-split` →
`engine/features/split.js`), and `passkeys`. the five frozen surfaces are the
kernel, anchor-fallback, surface, link and worker. the checked-in manifest is
measured (`state: "measured"`, schema 2, 15 rows, the full `/ui/*.js` route
table and the minifier source hash), so `verify` runs every check — disk hashes,
the unknown-file scan over every role path, routes, aggregate ceilings and the
minifier hash — on every build; `Documentation/KERNEL.md` documents the freeze
ceremony, the aggregate fold and the re-emit command.

the tool also *composes* what ships. the served sheet is the layer order
statement, then the layout primitives wrapped in `@layer webui.utilities`, then
the working sheet — which is itself wrapped in `@layer webui` in the source, so
the working file the dev preview links behaves exactly like the served bytes.
unlayered css (the app's own sheet, `rawStyles`, the theme sheet) outranks both
layers by cascade origin. and the payloads are prose-free by construction:
`WebUIWire.ProseGuard` scans the runtime, engine, shell and minified sheet and
fails the build naming file, line and text — the first law, enforced where the
payloads are fixed. `--used-tokens <path> [--guard-css <path>]` optionally prunes
the sheet's `:root` surface to the reachable set (T9), recording the counts in the
build manifest; omitted, the sheet ships whole.

## stage 1b — svg icon generation (build time, automatic)

`WebUIBuildPlugin` (build tool plugin, applied to the `WebUI` target) runs the
icon half (`WebUITool icons generate`) during every `swift build`.
it reads `designer/icons/icon-manifest.json` — the canonical icon catalog — and
generates `IconLibrary.swift` into the plugin work directory (under `.build/`,
gitignored): the `IconName` enum (618 glyphs), the `WebUIIcons` catalog table,
and the category enum, consumed by `WebUIIcon` / `WebUIIconCustom`.

the generator is deterministic (same manifest → same bytes), so the build
plugin's output never drifts from the manifest and produces no spurious diffs.
the same tool backs the standalone `WebUITool icons` verbs (`lint` for a gate
check, `list` for discovery, `stats` for the payload report, `render-preview`
for the visual QA page). to update the catalog: edit
`designer/icons/icon-manifest.json`, run
`swift run WebUITool icons lint --manifest designer/icons/icon-manifest.json`,
then `swift build`. see `Documentation/ICONS.md`.

## stage 2 — unit verification

`swift test` — 5,817 executed tests across 6 target runs (0 failures under
`WEBUI_STRICT_TESTS=1`; 5,818 `@Test` lines) in six test targets: `WebUITests`,
`WebUIServerTests`, `WebUIAuthTests`, `WebUIWorkspaceTests`, `WebUIBuildTests`,
`WebUIDesignSystemMacroTests`, covering views, modifiers, event
routing, sanitization, the svg icon catalog + api, design-system components,
web-ui hardening (url sanitization, escaping, the icon allowlist, the json
nesting cap), the `ConnectionGate`, the `WebUIAuth` authentication
foundation (tokens, cookies, stores, Argon2id, throttles, single-use csrf),
the `WebUIAuth` webauthn ceremonies (strict cbor + cose parsing,
authenticator data, the two ceremonies, the rawdog ES256 verifier, the
credential/challenge stores, the views and the js bridge),
plus end-to-end ceremony tests that boot the real auth server over raw
sockets (session-gated upgrade, render-token ws binding, byte-complete
delivery, accept-time connection cap).

### `Hardening/Red_R*` test files — crosswalk

every `Tests/<target>/Hardening/Red_R*_Tests.swift` file is a red-first
reproducer kept as the regression pin for the defect it names (22 files: 13 in
`WebUITests`, 5 in `WebUIServerTests`, 2 in `WebUIAuthTests`, 1 in
`WebUIBuildTests`, 1 in `WebUIWorkspaceTests`). each subject below is read from
that file's own header comment; the `R` number is the hardening opportunity id.

| file | target | subject (from the file's header) |
|---|---|---|
| `Hardening/Red_R01_Tests.swift` | `WebUITests` | `system-dark-prefers-color-scheme` — the stylesheet must resolve the engine's verbatim `data-theme="system"` |
| `Hardening/Red_R02_Tests.swift` | `WebUITests` | debounced-input flush bypasses `sendFrame`, so the frame carries no `renderToken` |
| `Hardening/Red_R03_Tests.swift` | `WebUITests` | consumer skill teaches a hand-rolled NIO host instead of `WebApp` / `@WebSceneBuilder` |
| `Hardening/Red_R04_Tests.swift` | `WebUIServerTests` | `fragment-handler-registration` — a component mounted by a patch routes its first click |
| `Hardening/Red_R06_Tests.swift` | `WebUITests` | `style-literal-css-vocab` — `StyleDecl.raw`, public `HTMLBuffer.finish()`, the `CSSProperty` census |
| `Hardening/Red_R08_Tests.swift` | `WebUIServerTests` | `region-policy-redirect-reload` — a vanished region patches the nearest tracked ancestor, never a redirect-reload |
| `Hardening/Red_R09_Tests.swift` | `WebUITests` | `a11y-keyboard-runtime` — the keymap runtime must not fire inside editable targets |
| `Hardening/Red_R11_Tests.swift` | `WebUITests` | `styled-fold-ruleless-class` — a chained `.styled` composite ships a class token with no rule |
| `Hardening/Red_R12_Tests.swift` | `WebUIServerTests` | `websocket-upgrade-request-identity` — the `/ws` authorizer sees the upgrade's cookies |
| `Hardening/Red_R13_Tests.swift` | `WebUITests` | `lightbox-datasheet-css-drift` — dead `.lightbox__prev`/`.lightbox__next` rules and `.lightbox__close` painting |
| `Hardening/Red_R14_Tests.swift` | `WebUITests` | `docs-stale-deleted-types` — gate-owned docs and skills still name deleted types and event modifiers |
| `Hardening/Red_R22_Tests.swift` | `WebUIServerTests` | `page-region-document-attributes` — a refresh that moves `<html lang dir>` delivers a document frame first |
| `Hardening/Red_R23_Tests.swift` | `WebUIAuthTests` | `token-budget-prune` — expired pending reservations must release their issuer's outstanding budget |
| `Hardening/Red_R24_Tests.swift` | `WebUIBuildTests` | `wasm-island-consumer-audit` — `auditExports` must follow `.target` edges in the package graph |
| `Hardening/Red_R26_Tests.swift` | `WebUITests` | `checkbox-value-vs-checked` — the engine sends `{value, checked}` on a checkbox change |
| `Hardening/Red_R27_Tests.swift` | `WebUIWorkspaceTests` | `clipboard-empty-field-coercion` — an empty tsv field clears the cell instead of writing `.text("")` |
| `Hardening/Red_R32_Tests.swift` | `WebUIAuthTests` | `passkey-button-consumer-surface` — `PasskeyButton.body` must emit one wrapping root |
| `Hardening/Red_R36_Tests.swift` | `WebUIServerTests` | `csp-response-header-missing` — an `.html` response echoes the resolved policy as a `Content-Security-Policy` header |
| `Hardening/Red_R38_Tests.swift` | `WebUITests` | `island-consumer-doc-path` — `ISLANDS.md` must describe the consumer path for an out-of-repo package |
| `Hardening/Red_R40_Tests.swift` | `WebUITests` | `split-view-narrow-collapse` — `WebUISplitView` collapses a pane at 375px and uses generated attribute tokens |
| `Hardening/Red_R44_Tests.swift` | `WebUITests` | `raw-send-funnel` — `sendFrame` is the only producer of an event frame (debounced flush, `popstate`) |
| `Hardening/Red_R45_Tests.swift` | `WebUITests` | `fragment-op-isolation` — per-op patch isolation and the wrapper-id post-condition |

## stage 3 — the server

`dev serve` hosts the `WebUISmokeTest` server (the full NIO HTTP + WebSocket stack,
the interactive counter/progress/echo demo page) as a child process, binding and
listening on :9123. the command-plugin sandbox forbids `bind()` — even with the
local network permission — so the subcommand is run with the sandbox disabled.
`dev serve` keeps running until Ctrl+C (SIGINT/SIGTERM are forwarded to the
child, leaving no orphans).

note: a running plugin invocation holds the package `.build` lock for its whole
run, so `dev serve` cannot run concurrently with other `swift package` commands.
run it standalone, then Ctrl+C before the next invocation.

## stage 3b — the auth demo (opt-in)

`swift run WebUIExample --auth` hosts the login-gated interactive demo on :9091
(no plugin, no sandbox — it is a plain executable). sign in with `admin` /
`password`.

what it demonstrates:

- a runtime-free login page (native form POST per AD-1 of
  `Documentation/AUTH_SESSIONS.md`) with a synchronizer CSRF token, hardened
  CSP, and `X-Frame-Options`
- M0 `WebUIAuth` machinery end to end: `SessionToken` (rawdog entropy only,
  SHA-256 hashed at rest), the in-memory session store, cookie parse/build,
  `PasswordVerifier` Argon2id with dummy-hash equalization and a
  `constantTimeEquals` username compare, `AuthContext`
- the interactive dashboard (counter / progress / echo, optimistic reset) with
  a per-session router; the WebSocket upgrade refuses foreign/no-origin
  handshakes and, per event, checks the session is still valid — after logout
  or expiry an open socket is redirected to `/login` and closed
- CSRF-protected POST logout

the demo applies the full M2 hardening: the Argon2 concurrency cap
(`AsyncSemaphore` + dedicated pool) so the login endpoint is not a
CPU/memory flood amplifier, per-ip + per-account throttles, single-use
login tokens with per-issuer outstanding budgets, a connection gate with
bare-connect admission, idle socket reaping, per-session state containers
(bounded, purged by the sweep and on logout), and a 60 s maintenance sweep
(session purge, throttle/token-store pruning, router + state cleanup).
per-identity session caps are a deployment policy — the store holds every
live session until expiry, so hosts that need caps enforce them at login
(e.g. invalidating older sessions via `listSessions` / `invalidateAll`).
the auth demo has no plugin gate — the `gate smoke`/`gate fullstack-smoke`/
`browser-smoke` gates cover the framework reference page only, and are
untouched by it.

## stage 4 — deployment gates

the gates are self-contained single commands: each spawns the server via
`context.tool(named:)`, runs its checks, and tears the server down on every
path. they cannot target a server hosted by another plugin invocation (the
lock above), so hosting and checking happen inside one invocation.

| gate | what it proves |
|---|---|
| `gate smoke` | served asset bytes == `designer/assets/` source; page-structure signatures; self-containment; CSP |
| `gate fullstack-smoke` | live WebSocket round-trips (ping/pong, click/echo, DOM patch via FragmentUpdate) driven through node |
| `gate release` | the whole release ladder in one command: `wasm-island --all` → `swift build -c release` → `plugin budget` → `smoke` + `fullstack-smoke`, every rung on the separate `.build/release-gate` scratch (the invocation holds `.build`); the budget rung passes `--build-root <scratch> --strict` |
| `browser-smoke` (node) | real-layout invariants in headless Chromium (playwright), screenshot to `.smoke/browser.png`; not a plugin verb because chromium cannot run inside the plugin sandbox |
| the client-runtime probe suite (node) | `kernel-freeze-probe`, `https-default-ws-probe`, `morph-probe`, `fragment-restore-probe`, `overlay-positioning-probe`, `behaviour-probe`, `dialog-probe`, `keyboard-toast-probe`, `engine-contract-probe`, `sanitizer-probe`, `runtime-bounds-probe`, `dom-apply-scope-probe`, `opfs-trim-probe`, `bundle-probe`, `shell-offline-probe` (dual-engine where noted in `Documentation/ARCHITECTURE.md`), plus `engine-shard-smoke` and `engine-load-smoke` |
| `phase1`–`phase5` (node) | the five desktop vertical proofs: shell/tier, Canva, 3-tab offline, sheets, editor/IME |
| `media-pipeline-probe`, `extension-rpc-probe`, `a11y-desktop-audit`, `webgl2-probe` (node) | upload/range/CSP, sandboxed RPC, canvas a11y mirrors + dev watch, GLES3/fallback |

all gates exit non-zero on the first failure.

## stage order in practice

```
edit designer/assets/*        →  swift build (stage 1)      →  swift test (stage 2)
edit designer/icons/*.json    →  swift build (stage 1b)
→  dev serve (stage 3, optional interactive)  →  gate smoke + gate fullstack-smoke + browser-smoke (stage 4)
→  showcase  (regenerated reference page)
```

## blocks (p6)

`WebUIBlocks` is a library product of standalone page scaffolds; the
`WebUIShowcase` executable serves one of them per process (``--block <name>``,
default ``index``) on :9093.

the plan proposed routing them on the showcase server at ``/blocks/<name>``. that
would have required changing ``WebUIServer.Render`` (``@Sendable () throws -> String``,
no request argument) — a pinned public API — so the server takes ``--block`` and
serves that page at ``/`` instead. ``WebUIServer`` now also offers a
request-aware render closure type — ``WebUIServer.RequestRender``
(``@Sendable (WebUIServerRequest) async throws -> String``), used by
``Router.page`` — which removes that constraint for a future revision, and the
``--block`` arrangement stands. the exit gate is satisfied more strongly this
way: a block is served with no showcase dependency at all, and the index page
links every block.

evidence gate: ``node designer/blocks-sweep.mjs`` (spawns the server per block,
sweeps 320/768/1440 in both themes, asserts no horizontal overflow and that each
block renders the parts it claims, writes ``.smoke/blocks-<date>/``).

blocks compose the existing class surface only; the pins assert that every class
a block emits exists in the sheet, which is what caught the orphan
``chart__axis-label--x``.

## local state (gitignored)

everything below is working state, never committed, and disposable — the build
and the gates recreate it. nothing here is needed to compile, test, or serve the
package: a fresh clone with an empty tree builds from scratch.

| path | written by | rough size | clear with |
|---|---|---|---|
| `.build/` | `swift build` / `swift test` — products, dependency checkouts, and the plugin outputs (`Assets+Generated.swift`, `ClientFeatureNames+Generated.swift`, `ClientAssets+Generated.swift`, `IconLibrary.swift`, `DesignTokens+Generated.swift`, `SheetClass+Generated.swift`, `PageScope+Generated.swift`) | a release build lands around 3–4 GB, dominated by the swift-syntax checkout | `swift package clean`, or `rm -rf .build` for a from-scratch build |
| `.build/swift-package-audit/` | the external audit toolchain's ephemeral scratch build root, one per run | transient | the toolchain sweeps it itself; `rm -rf .build` also clears it |
| `.build-audit/` | a **legacy** name for that same audit scratch root — removed 2026-09-29 | was 1.3 GB | already gone; an older checkout can `rm -rf .build-audit` |
| `.smoke/` | every gate run writes dated evidence (`blocks-<date>/`, `rtl-<date>/`, `chart-mobile-<date>/`, screenshots) | tens of MB, growing per run | `rm -rf .smoke` — it is evidence, not input |
| `.audit/` | nothing in this repo — leftover output of older ad-hoc design audits | ~7 MB | `rm -rf .audit` |
| `.hermes/` | agent session plans and notes | small | `rm -rf .hermes` (loses the plan history) |

the convention: **audit and gate tooling leaves no persistent build state.** a
tool that needs scratch space uses `.build/<tool>-scratch/` and clears it on
exit; anything that outlives a run is listed above and is safe to delete.

`designer/previews/screenshots/` is deliberately *not* in that category: those
PNGs are tracked and regenerated by `designer/capture-previews.mjs`, so the
`.gitignore` rule for the path governs only newly generated files.
