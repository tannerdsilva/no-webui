# Design notes

Decisions that were made on the strength of a measurement, with the measurement
written down. An undocumented trade is the thing these notes exist to remove.

---

## Typed view trees: `TupleView` vs `[any View]` erasure

**Status:** adopted (W2.5, measured 2026-10-09). Migrate containers one per task,
each behind the byte gate. **Completed 2026-10-25** — all 26 container primitives
and `ForEach` migrated in two slices; see the follow-up at the end of this note
for the measurement W2.5 was missing.

**Superseded by 5.0 (LP1):** the typed tuple builder (`TupleView`,
`OptionalView`, `EitherView`, `RepeatedView`, `ErasedViews`, `ElementGroup`) was
retired for the flat `ViewNode` arena. this note stays as the measurement record
of the 4.x design, not as current api — see `Documentation/MIGRATION_5_0.md`.

### The question

Every container in the framework took `@ViewBuilder content: () -> [any View]`:
each child was boxed into an existential and appended to an array before anyone
could render it. `Sources/` carried 110 sites spelling `[any View]`. The claim in
the architecture notes was "a typed view tree" — and the erasure made that claim
false. Either the typing was worth paying for, or the claim had to go.

### The method

A throwaway branch added a second result builder (`TypedViewBuilder`) and used it
for **one** container, `VStack`. Every other container kept the erasure builder,
which is what makes the migration incremental: two builders never contend in one
overload set, so a container can switch on its own.

- children became a pack: `buildBlock<each C: View>(_ component: repeat each C) -> TupleView<repeat each C>`
- the one erasure left is `buildArray` — a `for` loop's element type is a value,
  not a position — and `[any View]` is made a `View` so a loop's output can sit
  beside typed siblings
- `if`/`else` arms of different types held as `ConditionalContent<T, F>`, and
  `Optional: View where Wrapped: View` for `if` without `else`

Two findings came out of writing it, both recorded because both are the kind of
thing that costs a day to rediscover:

1. **Declaring any `buildExpression` suppresses the identity path.** A builder
   with only `buildExpression([any View])` turns every plain `Heading(…)` into
   `cannot convert value of type 'Heading' to expected argument type '[any View]'`.
   The fix is one generic rule: `buildExpression<V: View>(_ expression: V) -> V`.
2. **SwiftUI's ten-child ladder is a wall, not boilerplate.** The first attempt
   capped at ten and this tree has a 28-child block in the showcase. Variadic
   generics (`repeat each`) remove the cap in a single overload, so the prototype
   carries no ladder at all.

### The numbers

Measured on an Apple Silicon Mac, 2026-10-09. Baseline is the committed tree;
prototype is the same tree plus the typed `VStack`. Both release builds used a
fresh build path (`.build/rb-base`, `.build/rb-proto`) so the build time is a
clean full build.

| metric | erasure (baseline) | typed (prototype) | delta | criterion | met |
|---|---|---|---|---|---|
| clean `swift build -c release` | 162.802 s | 161.679 s | −0.69 % | ≤ +25 % | yes |
| `WebUIShowcase` binary | 12 543 104 B | 12 745 472 B | +1.61 % | ≤ +5 % | yes |
| render p50, 200 iterations | 2.227 ms | 2.216 ms | −0.49 % | ≤ +2 % | yes |
| emitted page bytes | 167 300 | 167 300 | identical | identical | yes |

Render time is the median of three runs each (baseline 2.182 / 2.227 / 2.239 ms;
prototype 2.216 / 2.213 / 2.274 ms). The difference is inside run-to-run noise:
**the typed tree is not faster.** What it buys is the compile-time guarantee the
architecture notes already claim, at a 1.6 % binary cost and no measurable runtime
cost. That is the trade, stated rather than assumed.

The 167 300-byte page was also diffed pre/post: identical once the framework's own
volatile fields are masked (the CSRF token, and a `data-optimistic` key-order
non-determinism that two runs of one binary also exhibit).

### Reproducing it

The harness is a `--bench-render N` mode added to `Sources/WebUIShowcase/main.swift`
on the throwaway branch: warm once, then time N renders of `renderShowcase()` and
print p50/p95/min plus the byte count. Twelve lines; re-add if a container
migration needs a render-cost gate of its own.

### What follows

`ARCHITECTURE.md` may keep the "typed view tree" claim. Containers migrate one per
task — each carrying the byte gate and the four criteria above — rather than in one
all-or-nothing pass.

---

## Follow-up (2026-10-25): the erasure that actually cost

**Status:** shipped. 26 container primitives plus `ForEach`.

### What W2.5 missed

The prototype typed **one container** and measured **the showcase page**. On that
corpus the erasure is free, so the note concluded "the typed tree is not faster"
and proposed migrating containers one per task. That framing is what stalled the
arc: the cost was never at literal arity.

The cost is **per element**. Measured on a 2000-row render (release, the same
trees, byte-identical output):

| shape | before | after | gain |
|---|---:|---:|---:|
| 2000-row list, per row | 366 ns | **165 ns** | **2.21×** |
| 10000-row list | 3.674 ms | **1.639 ms** | **2.24×** |
| 12 heterogeneous literal children | 3.9 µs | 2.1 µs | 1.86× |
| showcase page (168 671 B) | — | — | unchanged |

Two things follow. `ForEach`'s per-element `[any View]` was the expensive site and
it is invisible on a literal-heavy page — the page measurement could not have
found it. And typing *containers* alone buys ~1.9× on a tree too small for the
page to notice, which is why W2.5 saw noise.

### The rule the split settles on

`[any View]` has exactly one capability the typed tuple lacks: it can answer
`count`, `isEmpty`, `enumerated`. So the array is granted only to the types that
inspect arity — the design-system components (20+ sites) — and withdrawn from
everything that only forwards children. Two builders, chosen by the parameter's
attribute; a call site never names one:

- `@ViewBuilder` → `[any View]` (components).
- `@ElementBuilder` → `TupleView` / `OptionalView` / `EitherView` /
  `RepeatedView` / `ErasedViews` (primitives, `ForEach`).

`Group` keeps its name and loses its array: it is now the typed no-wrapper
grouper, and `ElementGroup` is how a setup-time walk (the chart resolving marks)
sees through the combinators.

### The four criteria, re-run

| metric | before | after | delta | criterion | met |
|---|---|---|---|---|---|
| clean `swift build -c release` | 181.11 s | 183.42 s | +1.28 % | ≤ +25 % | yes |
| `WebUIShowcase` binary | 13 406 512 B | 13 728 448 B | +2.40 % | ≤ +5 % | yes |
| row render (2000) | 0.731 ms | 0.331 ms | −54.8 % | — | yes |
| emitted page bytes | 168 671 | 168 671 | identical | identical | yes |

Both builds were cold, in fresh copies (`.build` absent), same toolchain.

### What the migration actually cost

Not call-site churn: all 54 `ForEach` sites and all 442 container closures
compiled unchanged. Packs absorb any arity, so `Div { a; b }` never had to wrap.
The real work was four things the note did not anticipate:

1. **The builder must be a superset.** A block whose expression is an array
   (`Div { someArray }`) needs `buildExpression` overloads for `[C]` and
   `[any View]`, or every such site fails. `[any View]` becomes `ErasedViews`.
2. **`TupleView` is not free.** Wrapping a single child in a tuple cost ~30 ns/row
   (12 %) until a single-element `buildBlock<C: View>(_ c: C) -> C` overload
   skipped the wrapper for the dominant one-view body.
3. **A runtime type walk breaks.** `Chart.resolve` found marks with `as? Group`;
   once elements became tuples, every mark vanished. `ElementGroup` is the fix,
   and it is now the protocol a walk should use.
4. **`<li>` is per child.** `UnorderedList`/`OrderedList` genuinely need the
   child set, so they walk `ElementGroup` at render time — the one place the old
   array semantics had to be reproduced deliberately rather than inherited.

Naming: the prototype's `TypedViewBuilder` was never committed. The shipped name
is `ElementBuilder` — HTML's own word, and it keeps "views" for the erased
collection and "elements" for the typed tree.

### Reproducing it

`~/.hermes/profiles/swift-dev/cache/scratch/pack-probe` (a path-dependency probe,
not in this repo): `swift run -c release probe` renders the same six trees through
the framework, a hand-written generic `ForEach`, a hand-written generic `Div`, and
a pack-based `VStack`, asserting byte identity before timing.

---

## The element layer: a half-typed element, a closed tag, text-only primitives

**Status:** shipped in 4.0.0 (measured 2026-11-21). `Tag` is a struct,
`ElementAttribute` a 37-case bag, `Element`/`VoidElement` the structural
constructors, and one serializer serves all three render paths.

### the question

three defects, each measured at `3.2.0`:

| defect | measurement | what it cost |
|---|---|---|
| the element was half-typed | `Element` carried exactly `tag`, `className`, `id`; every other attribute went through `.attribute(String, String)` | `colspan` had no typed emitter anywhere; `role` and `style` were reachable only through modifiers or the design system's string builders |
| the tag vocabulary was closed | `Tag` was a 32-case enum; `Tag(rawValue: "details")` returned nil | 65 content elements were unreachable; a consumer hand-rolled a local `El` (arc's 16 `El(` sites and 8 forced components) |
| the primitives were text-only | `Heading`/`Paragraph`/`Label`/`Link`/`Button` took `String` text, while their tags were excluded from `Tag` | `<label class="switch">` around spans, `<a>` around a span, `<button>` with builder content, `<details>`/`<summary>` were unreachable through either door |

the three compound: a typed element that cannot carry `colspan` is a
class/id wrapper with an untyped escape hatch, and a tag catalog that omits the
tags whose dedicated types are less expressive forces every consumer down to
`beginElement`.

### the decision

`Tag` becomes an open, validated value type — a struct with static tokens, not
an enum with a `custom` case, because a `custom` case would break leading-dot
inference and the exhaustive shape. 97 tokens cover every html content element
the framework frames; `Tag("details")` covers the long tail; `Tag.custom("my-widget")`
is the audited door for a custom element name. document-level tags
(`html`, `head`, `body`, `title`, `meta`, `link`, `base`, `script`, `style`,
`noscript`) stay out because `HTMLDocument` owns that assembly;
scripting/embedding tags (`iframe`, `object`, `embed`, `param`, `template`,
`slot`) stay out because they need `TrustedMarkup`; `svg` stays out because it
is a different namespace (D1).

`Tag(rawValue:)` traps on an invalid name rather than returning nil. the
protocol initializer cannot fail, and a silently invalid tag is worse than a
loud trap; `Tag.isValidElementName`/`Tag.isCustomElementName` are the testable
surfaces.

`ElementAttribute` is the closed vocabulary (37 cases — the 36-case inventory
plus `.accept(String)` for `Input`). `.custom(name:value:)` is the one audited
door out of it; its name grammar is `[a-zA-Z_:][-a-zA-Z0-9_:.]*`, an invalid
name traps, and the name escapes too. a key typo is therefore a compile error
or a loud failure, never a silently shipped attribute.

`Element` takes the bag; `VoidElement` is the nine-tag shape with no closing tag
and no children. the split is a precondition at construction, not a convention:
`Element(.img)` traps and `VoidElement(.div)` traps.

### the compile probe

run on Swift 6.4.2 (swiftlang-6.4.2.1.9), arm64-apple-macosx27.0.0, with
`swiftc -swift-version 6 -O main.swift -o probe && ./probe`; exit 0. the probe's
job was to prove the load-bearing shapes compile before the layer existed:

```
tbody: <tbody>ab</tbody>
td: <td colspan="5">x</td>
strong: <strong class="x" style="margin: 0 0 12px;">x</strong>
details: <details open><summary>s</summary></details>
img: <img src="/a.png" alt="a">
tuple: <div>ab</div>
either: <div>yes</div>
loop: <ul>ab</ul>
custom: my-widget false
valid: true true false false false false
all: 39 void: true false
```

`all: 39` is the probe's subset, not the production catalog; the catalog test
pins 97. the `valid` row accepts `div`/`details`/`my-widget` and refuses
`DIV`/`""`/`1div`/`my widget`. the `strong` row is the byte delta a migrating
consumer must re-baseline: the canonical style spelling is
`margin: 0 0 12px;`, not the hand-written `margin:0 0 12px`.

### the attribute-order and merge rules

measured, not assumed — `ElementTests` and `VoidElementTests` pin each row:

| case | rule | bytes |
|---|---|---|
| convenience door | the bag is built `id` then `class`, whatever the parameter order | `<section id="s1" class="card">` |
| bag door | the caller's order | `[.class("b"), .id("i")]` → `<div class="b" id="i">` |
| modifier contribution | appended after the base bag | `….attribute("data-z", "1")` → `… data-z="1">` |
| duplicate `class` | append + dedupe, first position kept | `[.class("a"), .class("b")]` → `class="a b"` |
| duplicate `style` | declarations append in order | `margin: 0; padding: 1px;` |
| duplicate other key | first value wins | `[.id("a"), .id("b")]` → `id="a"` |
| a modifier's other key | replaces the base value in place (later intent wins) | `id="a"` + `.id("b")` → `id="b"` |
| presence flag | bare, never `open=""` | `<details open>` |

the merge lives in one place: `mergeAttributes(base:incoming:)` in
`WebUISharedCore/Attributes.swift`. a key that already exists keeps its first
position; a duplicated `class` appends its names (skipping ones already
present); a duplicated `style` appends its declarations; any other duplicated
key keeps its first value, because the browser drops the rest and shipping them
would be a dead attribute. an incoming non-class/style key replaces the base
value in place; an incoming key the base does not have appends.

### the one serializer

```
ElementAttribute.parsed() -> [ParsedAttr] -> mergeAttributes -> serializeAttr -> String
```

`parsed()` is the escaping door: every case hands `serializeAttr` an already
escaped value. `serializeAttr` emits the leading space and re-emits the value
verbatim — it never re-escapes, so an already-escaped value cannot
double-escape, and every branch has to escape at its own door instead.
`.aria([Aria])` and `.wire(Wire)` expand by parsing text their own surfaces
already escaped, so the pair round-trips without double-escaping. `.href`/`.src`
sanitize first; a rejected url returns no attribute at all.

`Element.render` folds its own bag (`incoming: []`), serializes, and hands the
text to `beginElement`; with no modifier contribution the buffer re-emits that
text verbatim. with a contribution, `endOpenTag` re-runs
`parseAttributeString` → `mergeAttributes` → `serializeAttr` over base +
incoming. one serializer, three doors: the typed bag, the string primitives and
the buffer's modifier contributions all end at `serializeAttr`.

### what it cost

- frozen surface 5,567 → 5,693 (+128 added, 2 removed, net +126 across the
  element-layer slices; the 32 old `Tag` case names survive as static tokens
  under identical symbol strings).
- `Element.className` and `Element.id` are the two removals inside that delta;
  `Element.attributes` and the bag initializer replace them.
- the primitives stayed byte-identical through the parity tests (E4–E6); the
  `.style` canonicalization is the one declared byte delta, and it belongs to
  the consumer's golden, not the framework's.

### reproducing it

`~/.hermes/profiles/swift-dev/cache/scratch/elementprobe` (outside this repo):
the probe above, plus `swift test --filter TagTests` / `ElementAttributeTests` /
`ElementTests` / `VoidElementTests` for the shipped contract.