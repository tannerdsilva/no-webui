# Layouts

The layout primitives render as `<div>` elements with flexbox/grid CSS classes
from `LayoutStyles.complete` (shipped via the design system css). each layout
takes its own parameters — see per-section signatures below.

the `html` blocks show the rendered element structure: one line per child only
where a child is an element. the render puts no whitespace between children, so
two text children ship back to back; `…` marks an elided attribute or child.

## spacing: the stack gap is a rule, not an attribute

`VStack` and `HStack` take a numeric `Space` **step**, not a pixel count: a step
is 4px (`--space-1` is `0.25rem`), the default is `2` (8px), and the sheet
declares thirteen steps (`0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24`) as their
own custom property. any other step is still typed and renders as a multiple of
the base unit: `spacing: 7` is `calc(var(--space-1) * 7)` = 28px.

the gap is **not** written inline. the stack names one harvested class
(`w-` + eight base36) and the declaration rides that class's rule in
`@layer host`:

```css
.w-hzggehd5{gap:var(--space-2);}
```

so the showcase page's stacks — nine distinct gaps across 132 call sites — ship
nine rules and no `style=` attribute at all. `spacing: .px(10)` is the
`CSSLength` door for a gap the step scale cannot name; it is a rule too
(`.w-p0v1v849{gap:10px;}`), just not a scale step.

`Grid` did **not** move: `Grid(spacing:)` is still an `Int` in px, because its
gap shares one inline declaration with its `grid-template-columns`. a page can
therefore hold `VStack(spacing: 16)` (64px) beside `Grid(spacing: 16)` (16px) —
read the parameter, not the number.

## VStack

Stacks children vertically (column direction).

```swift
VStack(alignment: .center, spacing: 4) {
    Text("Item 1")
    Text("Item 2")
    Text("Item 3")
}
```

**Signature:** `VStack(alignment: HorizontalAlignment = .stretch, spacing: Space = 2, @ViewBuilder content:)`
— plus `VStack(alignment:spacing: CSSLength, content:)` for a gap the step scale
cannot name. the gap is stored as `gap: StyleDecl`.

**HTML output** (`spacing: 4`, so the rule is `.w-etcz5l67{gap:var(--space-4);}`):

```html
<div class="vstack align-center w-etcz5l67">
Item 1Item 2Item 3
</div>
```

`Text` renders escaped text and frames no element, and the stack adds no
whitespace between children, so the three texts sit back to back inside the two
newlines the render writes around the group. a child that needs to be an element
(`Div`, `Span`, a control) brings its own tags.

**CSS:** `display: flex; flex-direction: column` from the `.vstack` rule, and the
gap from the `w-…` rule the element names. `.vstack.align-stretch` declares
`align-items: stretch`.

**Alignment options:** `.stretch` (`align-stretch`, the default — a block child
fills the column instead of shrink-wrapping), `.leading` (`align-flex-start`),
`.center` (`align-center`), `.trailing` (`align-flex-end`) — horizontal alignment
of the children within the column. `VStack(alignment: .leading)` is the explicit
opt-in for a shrink-to-fit text column. the class is a compile-time
`StaticString`, one of four literals the type declares.

## HStack

Arranges children horizontally (row direction).

```swift
HStack(alignment: .center, spacing: 2) {
    Button("Save", type: .button).buttonStyle(.primary)
    Button("Cancel", type: .button).buttonStyle(.ghost)
}
```

**Signature:** `HStack(alignment: VerticalAlignment = .center, spacing: Space = 2, wraps: Bool = false, @ViewBuilder content:)`
— plus the `spacing: CSSLength` overload (both take `wraps:`). the alignment
options are `.top` (`align-flex-start`), `.center` (`align-center`) and
`.bottom` (`align-flex-end`), vertical alignment within the row. `wraps: true`
appends `flex-wrap` (`hstack align-X flex-wrap`), so the row wraps its children
onto new lines when they overflow; false keeps the single-line bytes.

**HTML output** (`spacing: 2`; each button's own class list is the style's, elided here):

```html
<div class="hstack align-center w-hzggehd5">
<button class="…" type="button">Save</button><button class="…" type="button">Cancel</button>
</div>
```

**CSS:** `display: flex; flex-direction: row` from `.hstack`, plus the gap rule.

## ZStack

Layers children on top of each other using a CSS grid overlay — every child
occupies the same grid cell (`grid-area: 1 / 1`, shipped by `LayoutStyles`),
so children paint in order and overlap.

```swift
ZStack {
    Image(src: "/background.jpg", alt: "Background")
    Text("Overlay text")
        .font(.title3, weight: .bold)
}
```

**Signature:** `ZStack(alignment: HorizontalAlignment = .center, verticalAlignment: VerticalAlignment = .center, @ViewBuilder content:)`

**HTML output:**

```html
<div class="zstack" style="display:grid;place-items:center center;">
<img src="/background.jpg" alt="Background">Overlay text
</div>
```

**CSS:** `display: grid; place-items: <h-align> <v-align>` (the `.zstack` rule
pair is `.zstack` + `.zstack > *`, both shipped in `LayoutStyles.complete`).
`alignment` and `verticalAlignment` control where children sit within the cell.
`ZStack` takes no spacing: it has no main axis to space.

## Spacer

Flexible space that pushes siblings apart.

```swift
HStack {
    Text("Left")
    Spacer()
    Text("Right")
}
```

**Signature:** `Spacer(minSize: Int = 0)`

**HTML output:**

```html
<div class="hstack align-center w-hzggehd5">
Left<div class="spacer" style="flex:1;min-width:0px;min-height:0px"></div>Right
</div>
```

**CSS:** `flex: 1` on the `.spacer` class; `minSize` sets a floor on
`min-width`/`min-height` so the gap cannot collapse to nothing. `minSize` is
**px**, like `Grid`'s spacing — it is a floor, not a design-system step.

## ScrollView

Creates a scrollable container.

```swift
ScrollView {
    VStack(spacing: 2) {
        for i in 1...50 {
            Text("Row \(i)")
        }
    }
}
```

**Signature:** `ScrollView(@ViewBuilder content:)` — takes only the content
builder. constrain dimensions on the children (or wrap in a sized `Div`) when
a bounded scroll box is needed.

**HTML output:**

```html
<div class="scrollview">
<div class="vstack align-flex-start w-hzggehd5">...</div>
</div>
```

**CSS:** `overflow: auto` on the `.scrollview` class.

## Grid

Creates a CSS Grid layout.

```swift
Grid(columns: .fraction(3), spacing: 16) {
    for i in 1...6 {
        WebUICard { Text("Item \(i)") }
    }
}
```

**Signature:** `Grid(columns: GridColumns = .fraction(2), spacing: Int = 16, @ViewBuilder content:)`
— `spacing` is **px**, inline, and not a `Space` step (see the note at the top).

**HTML output:**

```html
<div class="grid" style="display:grid;grid-template-columns:repeat(3, 1fr);gap:16px;">
<div class="card">…</div><div class="card">…</div>…
</div>
```

**CSS:** inline `display: grid; grid-template-columns: <columns.cssValue>; gap: <spacing>px`

**`GridColumns` cases:**

| Case | Emits |
|---|---|
| `.fixed(n)` | `repeat(n, minmax(0, 1fr))` — grid-safe equal tracks |
| `.fraction(n)` | `repeat(n, 1fr)` |
| `.minmax(a, b)` | `repeat(auto-fill, minmax(a, b))` |
| `.autoFill(n)` / `.autoFit(n)` | `repeat(auto-fill, minmax(npx, 1fr))` — n is the minimum track size in px |
| `.custom(String)` | passthrough |

## App shell — the sidebar layout

`WebUIAppShell` (`WebUIDesignSystem`) is the page-level layout frame; its
`sidebar:` slot is the rail beside the main column. the layout is a two-column
css grid on `.app-shell__body`:

```swift,illustrative="abridged-example"
WebUIAppShell(
    "Acme",
    navigation: { Link("Home", to: HomePath.self) },
    sidebar: { Link("Inbox", href: "/inbox") }
) {
    VStack(spacing: 4) { Text("body") }
}
```

**Signature:** `WebUIAppShell(_ brand: String, navigation:header:footer:sidebar:content:)`
— all five slots are defaulted `@ViewBuilder` closures except `_ brand` and
`content`; `sidebar:` is defaulted to `.empty`, so an existing four-slot call
compiles unchanged.

**HTML output** — with an empty `sidebar:` the body is the bare `<main>` (the
14.0.0 bytes); a non-empty `sidebar:` adds `app-shell--sidebar` to the root and
wraps the rail and the main column in the grid:

```html
<div class="app-shell app-shell--sidebar">
<a class="skip-link" href="#main">Skip to content</a>
<header class="app-shell__header">…</header>
<div class="app-shell__body">
<aside class="app-shell__sidebar" aria-label="Sidebar">…</aside>
<main id="main" class="app-shell__main" tabindex="-1">…</main>
</div>
</div>
```

**CSS:** `.app-shell--sidebar` keeps the column flow (`display: flex;
flex-direction: column`); `.app-shell__body` is `display: grid;
grid-template-columns: minmax(14rem, 16rem) minmax(0, 1fr); flex: 1 1 auto;
min-height: 0`, so the rail is a fixed-width track and the main column takes the
rest. `.app-shell__sidebar` is the raised surface with an inline-end border and
`padding: var(--space-4)`. below **768px** the body collapses to one column
(`minmax(0, 1fr)`) and the rail stacks above the main column with a bottom
border.

the generated `SheetClass` ids are `SheetClass.appShellSidebar`
(`app-shell--sidebar`), `SheetClass.appShellBody` (`app-shell__body`) and
`SheetClass.appShellSidebar2` (`app-shell__sidebar` — its BEM name flattens to
the same identifier as the modifier, so the sheet's first appearance keeps the
unsuffixed spelling and the rail element takes the `2`).

## Nesting

Layouts nest arbitrarily:

```swift
VStack(spacing: 6) {                                   // 24px
    HStack(alignment: .center, spacing: 4) {           // 16px
        WebUIAvatar(initials: "JD", size: .md)
        VStack(spacing: .px(2)) {                      // 2px: off the step scale
            Text("John Doe").font(.subheadline, weight: .semibold)
            Text("Online").foregroundStyle(.textMuted)
        }
        Spacer()
        WebUIBadge("Admin", tone: .primary)
    }

    // Content
    Grid(columns: .fraction(2), spacing: 16) {         // 16px, and px because it is a grid
        WebUICard { Text("Stats") }
        WebUICard { Text("Activity") }
    }

    // Footer
    HStack(spacing: 2) {                               // 8px
        Button("Save", type: .button).buttonStyle(.primary)
        Button("Cancel", type: .button).buttonStyle(.ghost)
    }
}
.padding(8)                                            // 32px: 8 steps of 4px
```

the comments are the conversion, not decoration: a stack's number is a step of
4px and a grid's is a pixel count. `Documentation/MIGRATION_13_0.md` carries the
whole `px / 4` table.

## 14.2.0 — content-first shell

`WebUIAppShell(sidebarOrder: .contentFirst)` emits `<main>` before `<aside>` and
`.app-shell--content-first` places the rail on the left grid track (stacked below
768 px), so a long rail no longer pushes the page out of the Tab order.
