# Vision pass: WCAG contrast audit + guardrail lock-in

Method from the 2026-08 intense vision pass ("make it look as exquisite as
possible"). The sharp-geometry/serif redesign direction itself read as a
coherent aesthetic and was kept; the pass found 7 genuine WCAG AA failures
that screenshots alone would have under-reported. Everything here is
re-runnable and token-driven — no hardcoded colors.

## 1. Deterministic audit before touching anything

Extract the tokens and compute WCAG ratios for every fg/bg pair, light AND
dark, in one script. Far more reliable than eyeballing:

- Light scope: the main `:root { … }` block.
- Dark scope: the remap in `:root[data-theme="dark"]` (tokens it does not
  redefine inherit from `:root`). the `@media (prefers-color-scheme: dark)`
  `:root:not([data-theme="light"])` block is derived from that token block at
  build time and carries the same dark token declarations only (no component
  overrides), so auditing the `[data-theme="dark"]` block covers the OS-dark
  media path for tokens.
- `resolve()` any `var(--x)` chains; parse `#hex`, `#hex3`, `rgb()/rgba()`.
  Literal colors in the pair list stay literals — the resolver is for
  tokens only (see the harness-artifact list below).

WCAG math:

```python
def luminance(rgb):
    r, g, b = (v / 255 for v in rgb)
    f = lambda v: v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)

def ratio(fg, bg):
    la, lb = luminance(fg), luminance(bg)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)   # AA body text needs >= 4.5
```

Audit every pair that matters: all solid button variants (fg on fill),
`a` + `.button--link` (on white AND page bg), badges (fg on their soft
fill), alerts (text on soft fill), body/muted/faint/placeholder text,
progress labels. **Both themes** — the dark remap inverts the treatment
(bright fills, dark ink) and is where most of the failures live.

### Translucent fills must be composited

Dark soft fills are `rgba(tint, 0.15)` over the raised surface
(`--color-bg-raised`, `#0c111c` in the dark remap). Testing the fg against
`rgba(…,0)` (black) or against the raw tint both give false results:

```python
bg = tuple(round(tint[i] * 0.15 + card[i] * 0.85) for i in range(3))
```

In a browser harness, "walk ancestors, composite alpha-on-alpha bottom-up"
(the naive first pass reports ~1.2 for soft badges that are really 5.7–8.5
once composited — a harness artifact, not a defect).

More browser-harness artifacts (2026-08-22 re-audit pass):

- In a `page.evaluate` audit, only `--token` names go through the
  computed-style resolver; raw literals (`#ffffff`, `rgba(...)`) must be
  parsed directly. Feeding a hex literal through the token resolver returns
  `''` → false `UNPARSED` / `1.0x FAIL` rows that look like real defects.
- Test solid-button labels against their **fill** token
  (`--color-on-primary-solid` on `--color-primary-solid`, `#fff` on
  `--color-danger-strong`, dark `--color-on-color` on the bright fills) —
  never against the page background. A pass that pairs the label against
  `--color-bg` reports "primary 1.06 FAIL" — an artifact, not a defect.
- `page.evaluate` cannot close over harness-side variables: pass anything
  the page-side function needs as an argument, or it throws
  `ReferenceError` (a `bgName` referenced but not passed).

## 2. Choosing fix values

Pick the lightest/darkest passing value to preserve the intended hierarchy
(faint must stay visibly lighter than muted):

- Light solid buttons: use the semantic `-strong` fill for white labels
  (`--color-success-strong` passes; plain `--color-success` does not). White
  on `--color-danger` already passes.
- Text tokens: darken to the lightest passing shade, and keep
  `--color-text-faint` distinct from `--color-text-muted` (`faint` is
  guardrail-pinned ≥ 4.5 on its light/dark surfaces).
- Dark solid buttons: bright fill + **dark ink** (`--color-on-color`),
  matching primary's inverted treatment — never white on a bright fill.
- Dark links: `--color-primary-400` on the raised surface; light
  `primary-600` is too dim on the dark bg.
- Badge fills keep their tint; fix the fg token instead (dark
  `badge--primary` needs `primary-400`, not the deep ink).

## 3. Cascade pitfall (bit us once — verify computed style, not just tokens)

`design-system.css` authors its dark pass once: the `:root[data-theme="dark"]`
block re-keys the dark tokens and every component override (its
`@media (prefers-color-scheme: dark)` sibling is a stub the build fills with the
derived `:root:not([data-theme="light"])` **token rule only** — no component
mirrors). the solid-button ink override lives in that one authored block, with
two-class selectors:

```css
[data-theme="dark"] .button.button--success { color: var(--color-on-color); }
```

The two-class form is deliberate: the base `.button--success` /
`.button--warning` rules sit earlier in the sheet, but a
single-class dark rule still loses to any equal-specificity base rule added
later — and the first pass shipped a single-class override that the token
audit passed while the live computed style stayed `rgb(255,255,255)`. General
rule: for component overrides inside the dark block, use two-class selectors and
confirm with a computed-style re-measure, not just the token audit. a page with
the kernel resolves OS dark to `data-theme="dark"` before paint and gets these
component overrides; an `includeRuntime: false` page under OS dark gets the dark
tokens only.

## 4. Guardrail tests (make the tuning checkable)

The pass is not done when the CSS is fixed — it's done when the fix can't
silently regress. Tests in `Tests/WebUITests/DeploymentIntegrityTests.swift`
compute real WCAG ratios from the embedded CSS tokens (they already cover
light solid buttons, faint text light+dark, dark solid buttons, dark tint-ink
pairs and alert/banner close glyphs). Shape:

```swift,illustrative="test excerpt — Swift Testing assertions, compiled by Tests/WebUITests/DeploymentIntegrityTests.swift"
func wcagLuminance(_ hex: String) -> Double { /* sRGB linearization */ }
func wcagRatio(_ a: String, _ b: String) -> Double { /* (hi+.05)/(lo+.05) */ }
func cssTokenValue(_ name: String, in css: String) -> String? {
    // first "--name:" occurrence, value up to ";" or newline
}

@Test("faint text and links meet WCAG AA on their surfaces (light + dark)")
func faintAndLinkContrast() {
    let css = WebUIAssets.css
    #expect(wcagRatio(cssTokenValue("color-text-faint", in: css) ?? "000000",
                      cssTokenValue("color-bg", in: css) ?? "ffffff") >= 4.5)
    let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
    let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
    #expect(wcagRatio(cssTokenValue("color-text-faint", in: dark) ?? "000000",
                      cssTokenValue("color-bg-raised", in: dark) ?? "000000") >= 4.5)
}
```

For dark-theme assertions, slice the CSS at `:root[data-theme="dark"]` and read
tokens from that slice (the remap wins there). Include an
**override-presence** assertion (e.g. `dark.contains(".button.button--success")`)
so someone deleting the override fails loudly instead of regressing
silently.

```swift
import Foundation

enum ContrastDarkOverrideCheck {
    static func darkCSS(from css: String) -> String {
        let start = css.range(of: ":root[data-theme=\"dark\"]")
        return start.map { String(css[$0.lowerBound...]) } ?? css
    }

    static func hasSuccessOverride(_ css: String) -> Bool {
        darkCSS(from: css).contains(".button.button--success")
    }
}
```

## 5. Verification loop

1. `swift build` (full — re-links the executable; `--target` builds skip
   the link step, see SKILL.md pitfalls) → regenerate the showcase with
   `swift package plugin showcase --allow-writing-to-package-directory`
   (writes `designer/previews/showcase.html` with the new embedded CSS).
2. Re-run the deterministic token audit → every pair ≥ 4.5 in both themes.
3. Live browser check: computed-style contrast on the rendered page
   (verifies the cascade actually applied), plus fresh light+dark
   screenshots for the eye.
4. All gates: `swift test` (includes the guardrails) +
   `swift package --disable-sandbox plugin gate smoke` +
   `swift package --disable-sandbox plugin gate fullstack-smoke`.
5. Commit CSS + tests + regenerated showcase together.
