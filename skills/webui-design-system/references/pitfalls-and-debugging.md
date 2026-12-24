# Pitfalls & debugging (CSS cascade, Swift, tooling)

Deep gotchas that bite when editing no-webui. The layout ones (shrink-to-content,
stretch, full-height, collapse) are in `references/css-layout-shrink-stretch.md`.

## CSS cascade / selector pitfalls

- **Dark-mode component overrides can lose the cascade silently.** the sheet
  authors its dark rules once under `:root[data-theme="dark"]` (the token block
  plus every component override). the `@media (prefers-color-scheme: dark)`
  block is derived at build time and carries the **token rule only** — one
  `:root:not([data-theme="light"])` rule with `color-scheme: dark` and the dark
  token declarations, no component mirrors — so a component dark override lives
  in exactly one place. The solid-button ink overrides use two-class selectors
  (`.button.button--success`, `.button.button--warning`, `.button.button--danger`)
  because the base `.button--success`/`.button--warning` rules live earlier in
  the file; an equal-specificity override can still be beaten by any later base
  rule you add. Use two-class selectors and verify with a **computed-style
  re-measure**, not just the token audit. consequence: a page with the kernel
  resolves OS dark to `data-theme="dark"` before paint and gets the component
  overrides; an `includeRuntime: false` page under OS dark gets the dark tokens
  alone (non-token component tweaks keep their base declarations).
- **A `.styleSharding(.automatic)` shard only styles the classes it covers.**
  the shard is pruned to the rendered body's declared class set (plus the
  kernel's class vocabulary); a class a hand-written fragment adds later is not
  in `Sheet.classes` and renders unstyled until the fallback lands. the
  server-side shard guard (`Sources/WebUIServer/ShardGuard.swift`) catches that
  case for server-rendered fragments: on the first fragment naming a class the
  linked shard cannot style (but the full sheet can) it puts the full-sheet
  fallback `<link data-webui-shard-fallback>` into the fragment's root, once per
  session — the full sheet loads asynchronously, so the class is unstyled for a
  frame. a page that links the full sheet is never guarded; prefer
  `.styleSharding(.full)` (the default) when a region's markup is not known at
  render time.
- **Retired client tokens are inert.** `data-open` is written only by the frozen
  `webui-anchor-fallback.js` driver (a non-popover anchored layer) and
  `data-dismiss` survives only on the toast (the `data-toast-expire` fallback);
  no core kernel code reads either for new work, so hand-writing them does
  nothing — use the native primitives (`popover`, `<dialog data-dialog>`,
  `.onDismiss`) or a wired control.
- **`swift test` runs in parallel by default.** no serial flag is needed; the
  round-2 flake fix holds 5/5 green (a load-dependent `ArenaDepthTests` /
  `WireSeamTests` flake re-runs green).
- **Missing leading dot on a BEM modifier matches nothing.** `tbody tr--selected`
  is a *type selector* (custom element `<tr--selected>`), not a class —
  build passes, the state never styles. When a rule has no visual effect,
  check the computed style on the live element, not the CSS text.
- **Chained `.class()` merges (dedup) in call order** — `injectAttributes`
  appends class names onto the first `class` attribute, so
  `Div(class:"swatch"){…}.class("swatch-primary")` emits
  `class="swatch swatch-primary"` (repeats folded). One combined string works too:

```swift,body
let swatch = Div(class: "swatch swatch-primary") {
    Text("swatch")
}
```

- **Reset/base `:not()` chains out-specify component classes** — twelve `:not(…)`
  (0,12,1) beats `.input` (0,1,0). Exclude the component classes from the base
  rule (`:not(.input)`, `:not(.select)`, `:not(.search-field__input)`) and
  verify computed styles on RAW and classed controls after any reset edit.
- **`.progress` is flat markup** `<div class="progress"><div
  class="progress__bar" style="width:NN%">` — the bar IS the fill. Make
  `.progress` a relative block with per-size height; an absolutely-positioned
  `__bar` collapses to 0 height. Label clipping: `%` label sits in the 8px
  track — reserve a lane (`margin-top`) and absolutely place the label.
  Fill centering: the base rule is `flex-direction: column`, so `align-items:
  center` centers the fill HORIZONTALLY — use `flex-direction: row`.
- **`.zstack` needs `> * { grid-area: 1 / 1; }`** to overlap children (the
  framework emits `display:grid; place-items:center`, which otherwise stacks
  children in separate rows).
- **Dark mode must remap the primary tint scale (50–400) and
  `--color-primary-soft/-strong/-ring`** in the `:root[data-theme="dark"]` token
  block (the `@media` block's token rule is derived from it, so one authored
  remap covers both); the alias definitions must be in the MAIN `:root` (before
  the dark block) so the dark remap wins by source order.
- **Inputs and avatars emit wrapper markup** — `WebUIAvatar` emits
  `.avatar__status` (`Sources/WebUIDesignSystem/WebUIComponents.swift`); the
  sheet still declares `.input__label`/`.input-wrapper`/`.input__help` for host
  markup, but no shipped `WebUI*` component emits them now. Verify emitted
  classes against `Sources/WebUIDesignSystem/WebUIComponents.swift` before
  styling.
- **Runtime JS quote-bug class**: a sanitizer regex wrapped in single quotes
  broke the inlined script. "Unexpected token" + all demos dead ⇒ the embedded
  runtime didn't parse — `node --check` the extracted `<script>`.

## Swift / generated-HTML pitfalls

- **Swift labeled-argument order = declaration order.** Long inits fail with
  "argument X must precede argument Y" if the call site is out of order.
- **No nested string literals in ternaries inside interpolation** —
  `"<tr\(cond ? "" : " class=\"…\"")>"` breaks the parser (hit in
  `WebUIShell.swift`); compute the fragment into a `let` first.
- **`Optional` has no `.hasValue`** — use `opt != nil`.
- **Component `render(into:)` emits LITERAL `\(…)`/`\"` when the source has
  doubled backslashes.** `write_file`/`patch` do NOT double backslashes, so the
  doubling is authored. Symptom: the page shows raw `\(htmlEscape(item.label))`
  / `\"`. Guard: prefer multiline `"""` strings (no `"` escaping), or verify the
  served page has zero `htmlEscape` fragments.
- **Swift 6: a raw TAB byte (0x09) in a string literal is a parse error** —
  generators must use `\t` escapes. Byte-scan string literals for 0x09 if a
  tool edit suddenly fails to parse.
- **A consumer's config struct hides the app config behind a field** — a
  host's `Configuration` may expose the app config as `config.appConfig`
  (not `.model`/`.provider` directly), so writing `config.model.provider` is a
  compile error. Read the host's own config shape first.

## SwiftPM / server pitfalls

- **`swift build --target X` does not re-link executables** — after changing
  an executable target, use a full `swift build` and restart the server (or a
  running server keeps serving the old page).
- **Smoke-gate page assertions go stale when the served page changes** —
  update the assertions to match what the page emits (don't fix the page to
  match the test).
- **Never start a static server** (`python3 -m http.server`) — open the
  preview from disk directly.
- **A rendered artifact showing something the source lacks = stale artifact** —
  diff source vs artifact before touching code; regenerate the showcase, don't
  hand-edit.
- **Smoke gate vs running demo server (false PASS)** — `dev serve` and the gates
  share :9123 and the `.build` lock; never run a gate while `dev serve` is up.
- **All project tooling is command plugins** — there are no shell scripts under
  `designer/`; use the plugin verbs (`dev serve`, `dev probe`,
  `dev showcase-serve`, `dev watch`, `gate smoke`, `gate fullstack-smoke`,
  `gate release`, `showcase`, `wasm-island`, `budget`) or the `node designer/*.mjs`
  probes.
- **AGENTS.md is a maintainer instruction file** — consumer doc tasks do not
  edit it; framework maintainers own it.
