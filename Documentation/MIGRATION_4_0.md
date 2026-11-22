# Migrating to 4.0

the 4.0.0 release makes the typed element the general authoring path. this
guide is the consumer-side migration: what broke, the six steps, the byte
deltas a golden must re-baseline, and arc-agent's before/after as the worked
example. the reference contract is `Documentation/API.md` → **Element
authoring**; the rationale is `Documentation/DESIGN_NOTES.md` → **the element
layer**.

## what broke

| change | before | after | what it breaks |
|---|---|---|---|
| `Tag` is a struct | `enum Tag: String` with 32 cases | `struct Tag` with 97 static tokens, `Tag("details")`, `Tag.custom("my-widget")` | an exhaustive switch over `Tag`; code that relied on `Tag(rawValue:)` returning nil |
| `Tag(rawValue:)` validates | returned nil for an unknown name | delegates to `Tag(_:)`; an invalid name traps | `if Tag(rawValue: x) != nil` probes |
| `Element` carries a bag | `tag`, `className`, `id` | `tag`, `attributes: [ElementAttribute]`, `content` | reading `element.className` / `element.id` |
| `Element` refuses void tags | `Element` always emitted a closing tag (there was no void path) | `Element(.img)` traps; use `VoidElement(.img)` | a 4.0-era `Element(.img)` call; any void tag through `Element` |
| `VoidElement` is new | — | the nine void tags, no closing tag, no children | nothing — additive |
| `ElementAttribute` is new | — | the 37-case typed attribute bag | nothing — additive |

frozen-surface delta: **5,567 at `3.2.0` → 5,693 at the 4.0.0 candidate**
(+128 added, 2 removed — a net +126 across the element-layer slices; the 32
old `Tag` case names survive as static tokens under identical symbol strings).
`Element.className` and `Element.id` are the two removals inside that delta.
E11 regenerates `Documentation/frozen-surface.symbols` and re-asserts the count
at the tag.

## the six steps

1. **Replace `Tag(rawValue:)`.** `Tag(rawValue: "x")` becomes `Tag("x")` or a
   static token (`Tag.details`). an invalid name now traps instead of returning
   nil; if the old code guarded on nil, replace the guard with
   `Tag.isValidElementName(x)` (or `Tag.isCustomElementName(x)` for a custom
   element name).
2. **Keep the convenience door, or move to the bag.** `Element(.tag, class: …,
   id: …)` compiles unchanged and emits the same bytes (`id` then `class`).
   `Element(.tag, [.class(…), .id(…)])` emits in your order — use it when the
   order matters.
3. **Replace a local `El`.** `El("td", [("colspan", "5")], …)` becomes
   `Element(.td, [.colspan(5)]) { … }`.
4. **Replace a raw void element.** `El("img", …)` becomes
   `VoidElement(.img, […])`.
5. **Prefer the typed style.** `.attribute("style", "margin:0")` becomes
   `.style(.margin, "0")` where the canonical `margin: 0;` is acceptable;
   otherwise keep `.attribute` until the golden is re-baselined. `.style`
   canonicalizes to `prop: value;` — the one deliberate byte delta.
6. **Replace `Element(.img)`.** `Element` traps on a void tag; use
   `VoidElement(.img)` (or `VoidElement(.input, […])`). this applies to code
   written against a 4.0 candidate — at `3.2.0` the void tags were not in
   `Tag`, so no such call existed.

## the byte deltas to re-baseline

| source | old bytes | new bytes | cause |
|---|---|---|---|
| `.attribute("style", "margin:0 0 12px")` | `style="margin:0 0 12px"` | `style="margin: 0 0 12px;"` | `.style` canonicalization: one space after the colon, one trailing semicolon |
| two `style` contributions | last one wins | declarations append in order | the merge rule: `margin: 0; padding: 1px;` |
| a void element through `Element` | no path at `3.2.0` (`Tag` named no void element) | `<img …>` via `VoidElement`, no closing tag | the void split |
| attribute order | hand-built per site | bag order, then modifier contributions | the order contract in `API.md` |

the attribute-order contract, stated once: the base bag emits in its given
order (the convenience door builds `id` then `class`); modifier contributions
append after it; `class`/`style` merge into their first occurrence; a duplicate
non-class/style key inside the bag keeps its first value; a modifier's
non-class/style key replaces the base value in place.

## arc's before and after

arc-agent's insights page carried 16 `El(` sites and eight components forced
off the typed path. the mapping is the worked example for the six steps:

| before | after |
|---|---|
| `El("tr", [], …)` | `Element(.tr) { … }` |
| `El("td", [("class", "ins-t-name")], …)` | `Element(.td, class: "ins-t-name") { … }` |
| `El("td", [("colspan", "5")], …)` | `Element(.td, [.colspan(5)]) { … }` |
| `El("div", [("class", "ins-table-wrap")], …)` | `Element(.div, class: "ins-table-wrap") { … }` |
| `El("table", [("class", "ins-table")], …)` | `Element(.table, class: "ins-table") { … }` |
| `El("h3", [("style", "margin:0 0 12px")], …)` | `Element(.h3, [.style(.custom("margin"), "0 0 12px")]) { … }` → `style="margin: 0 0 12px;"` (declared delta) |
| `El("img", …)` | `VoidElement(.img, […])` |
| `FieldLabel`: `beginElement("label")` + class | `Element(.label, class: cls) { content }` |
| `FormLabel`: `beginElement("label")` + `for` | `Element(.label, [.for(target)]) { content }` |
| `ArcDisclosure`: `beginElement("details")` + `open`, then `beginElement("summary")` | `Element(.details, [.flag(.open)]) { Element(.summary, [.class(…)]) { … } … }` |
| `ArcButton`: `beginElement("button")` + type/class/wire | `Element(.button, [.type(…), .class(…), .wire(…)]) { content }` |
| `ArcSwitch`: `beginElement("label")` + two spans + `voidElement("input")` | `Element(.label, class: .switch) { Element(.span, class: .track) {}; Element(.span, class: .knob) {}; VoidElement(.input, […]) }` |
| `PanelNavRow`: `beginElement("a")` + href/class/wire | `Element(.a, [.href(href), .class(…), .wire(…)]) { Element(.span, …) { … } }` |
| `ArcRing`: `WebUIIconCustom` / `TrustedMarkup(.icon)` | unchanged — svg stays on the icon/trusted path (D1) |

the local `El` is deleted after the mapping: it escaped values but not keys,
and `ElementAttribute` closes that hole — the one caller-supplied key
(`.custom(name:value:)`) is validated against `[a-zA-Z_:][-a-zA-Z0-9_:.]*` and
escaped at the same door.

## verifying the migration

```sh
swift build
swift test
grep -rn '\bEl(' Sources   # expect 0 once the local escape hatch is gone
```

a consumer that keeps its own goldens re-baselines only the rows in **the byte
deltas** table; the primitives themselves stayed byte-identical across the
element-layer slices, so an unchanged primitive's golden should not move.
