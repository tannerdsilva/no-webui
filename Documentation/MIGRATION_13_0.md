# Migrating to 13.0 — the string-free release

13.0 takes the strings out of the render path. a style declaration is a closed
sum whose cases carry typed values and no `String`; a spacing step is a number
instead of a named case; a stack's gap is a typed rule addressed by a class
instead of an inline `style=` declaration; a host's style catalog can be folded
to bytes at compile time. it deletes two types outright — `SpaceToken` and
`CSSDeclaration` — and both are unrecoverable.

what that bought, measured:

| fact | value |
|---|---|
| frozen surface | **11,278 symbols across 12 modules** — 11,059 at 12.0 (+219) |
| `DesignToken` cases / `:root` custom properties | 174 |
| public `WebUI*` structs in `WebUIDesignSystem` | 96 |
| tests | **4,231 `@Test` declarations** across 6 test targets |
| `StyleDecl` factories | **67** `static func` across **58** names |
| showcase render, typed document door | **173,574 B** |
| showcase render, pinned `markup` artifact | **172,029 B** (−3,074 from 175,103; `showcaseBytePin`) |
| showcase bench, release | **32,872 allocations** and 5.1–5.5 ms per render |

## how to read this guide

every **before** block is a 12.0 spelling. most of them do **not** compile at
13.0 — that is the point — and where one still does (§3's bridge) the block says
so. every **after** block compiles against this tree: each one was written to a
scratch file and typechecked with `swiftc -typecheck` against the built modules,
and the run is recorded in §11. a backticked symbol named as live was grepped in
`Sources/` before commit.

the two names this release is about:

| name | 12.0 | 13.0 |
|---|---|---|
| `SpaceToken` | a 12-case enum of spacing steps, `.four` … `.twentyFour` | **deleted**; `Space` is a `UInt16` step count |
| `CSSDeclaration` | the `(property, value)` string pair a `CSSRule` took | **deleted**; `CSSRule` takes `[StyleDecl]`, and a pair the vocabulary cannot name goes through `StyleDecl.raw(_:_:)` |

## 1. `SpaceToken` → numeric `Space`

`Space` is one `UInt16` of steps: `4` is `var(--space-4)`, `7` is
`calc(var(--space-1) * 7)`. the sheet declares thirteen steps
(`0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24`) as their own custom property, so
those render as a named property and every other step renders as a multiple of
the base unit — still typed, still one value, no string a call site can
mistype. `Space.isSheetStep` is the list, `Space.cssText` the emitter.

the twelve retired cases map one to one:

| retired (12.0) | 13.0 | renders |
|---|---|---|
| `.one` | `1` | `var(--space-1)` |
| `.two` | `2` | `var(--space-2)` |
| `.three` | `3` | `var(--space-3)` |
| `.four` | `4` | `var(--space-4)` |
| `.five` | `5` | `var(--space-5)` |
| `.six` | `6` | `var(--space-6)` |
| `.eight` | `8` | `var(--space-8)` |
| `.ten` | `10` | `var(--space-10)` |
| `.twelve` | `12` | `var(--space-12)` |
| `.sixteen` | `16` | `var(--space-16)` |
| `.twenty` | `20` | `var(--space-20)` |
| `.twentyFour` | `24` | `var(--space-24)` |

a step is **4px**: the sheet declares `--space-1: 0.25rem` and
`--space-4: 1rem`, so at a 16px root the conversion a migrating call site needs
is `px / 4`:

| px (12.0 `Int`) | steps (13.0 `Space`) | css |
|---|---|---|
| `0` | `0` | `var(--space-0)` |
| `4` | `1` | `var(--space-1)` |
| `8` | `2` | `var(--space-2)` |
| `12` | `3` | `var(--space-3)` |
| `16` | `4` | `var(--space-4)` |
| `20` | `5` | `var(--space-5)` |
| `24` | `6` | `var(--space-6)` |
| `32` | `8` | `var(--space-8)` |
| `40` | `10` | `var(--space-10)` |
| `48` | `12` | `var(--space-12)` |
| `64` | `16` | `var(--space-16)` |
| `80` | `20` | `var(--space-20)` |
| `96` | `24` | `var(--space-24)` |

two consequences a mechanical rewrite gets wrong:

- **a step is not a pixel.** `4` and `4px` are different lengths (`1rem` vs
  `4px`), and `Space`'s literal door means the compiler accepts the number
  either way — the value decides. an off-scale step such as `7` is legal and
  renders `calc(var(--space-1) * 7)`, i.e. 28px, but it renders off the sheet's
  named scale.
- **`SpaceToken` was `CaseIterable`; `Space` is not.** a loop over
  `SpaceToken.allCases` has no replacement on the numeric type: iterate the
  thirteen steps as numbers (`for step: UInt16 in [0, 1, 2, 3, 4, 5, 6, 8, 10,
  12, 16, 20, 24]`), or iterate the `Space` values a page actually uses.

for a length that is not a multiple of 4px, use the `CSSLength` door rather than
inventing a step: `CSSLength.px(10)` is `10px`.

```swift
// 12.0 — does not compile at 13.0
Text("hi").padding(.four)
Text("hi").padding(.top, .four)
Text("hi").padding(.horizontal, .four)
let gutter = StyleVar<SpaceToken>("gutter")
let declaration = StyleDecl.set(gutter, .four)
```

```swift
// 13.0
import WebUI
import WebUIWire

// one step: 4 renders `var(--space-4)`, 7 renders `calc(var(--space-1) * 7)`
let step = Space(4)
let offScale = Space(7)
let literal: Space = 4

// the three all-round / edge / axis doors
let all = Text("x").padding(4)
let edge = Text("x").padding(.top, 4)
let axis = Text("x").padding(.horizontal, 4)

// a length the step scale cannot name: the CSSLength door
let px = Text("x").padding(.top, .px(10))
let pair = Text("x").padding(vertical: .px(10), horizontal: .px(16))

// a typed custom property over the numeric step
let gutter = StyleVar<Space>("gutter")
let declaration = StyleDecl.set(gutter, 4)

// the same step as a declaration and as a rule
let gap: StyleDecl = .gap(4)
let rule = CSSRule(".card", [.padding(4), .gap(2)])
```

an all-round padding that is not on the 4px grid keeps the typed door through
`.style(_:_:)`, which writes one inline declaration:
`.style(.padding, .px(10))` → `style="padding:10px"`.

`.padding()` with no argument still means step `4` (`var(--space-4)`), and the
edge and axis doors still default to it: `.padding(.top)` is
`.padding(.top, 4)`.

## 2. `VStack`/`HStack(spacing:)`

the stacks took a pixel `Int` and wrote it inline. they now take a `Space` step
(default `2`, i.e. `var(--space-2)` = 8px), store the gap as a typed
`StyleDecl`, and emit a **harvested rule** instead: the element names one
`w-<8 base36>` class and the declaration lands in `@layer host`.

| | 12.0 | 13.0 |
|---|---|---|
| initializer | `spacing: Int = 8` | `spacing: Space = 2`, plus `spacing: CSSLength` |
| stored property | `spacing: Int` | `gap: StyleDecl` |
| gap on the wire | `style="gap:8px;"` | `class="vstack align-flex-start w-hzggehd5"` |
| alignment class | `align-` + a `cssValue` string, built per render | a compile-time `StaticString` literal per case |

the served bytes for `VStack(spacing: 2)`:

```html
<div class="vstack align-flex-start w-hzggehd5">…</div>
```

and the rule the page folds for it:

```css
.w-hzggehd5{gap:var(--space-2);}
```

`spacing: 4` is `w-etcz5l67` / `.w-etcz5l67{gap:var(--space-4);}`; an off-scale
step keeps its own rule — `spacing: 7` is `w-jgfgi0t9` /
`.w-jgfgi0t9{gap:calc(var(--space-1) * 7);}`.

```swift
// 12.0 — does not compile at 13.0
VStack(alignment: .leading, spacing: 16) {
    Text("title")
    Text("body")
}
```

```swift
// 13.0
import WebUI
import WebUIWire

// the default: 2 steps = `var(--space-2)` = 0.5rem = 8px
let page = VStack(spacing: 2) {
    Text("title")
    Text("body")
}

// a gap the step scale cannot name: the CSSLength door
let tight = HStack(alignment: .center, spacing: .px(2)) {
    Text("a")
    Text("b")
}

// the stored property is a typed declaration, not an Int
let gap: StyleDecl = page.gap
let alignment: HorizontalAlignment = page.alignment

// the gap is a harvested rule, so the element names one class and no inline style
let html = page.markup.html
```

three things to watch:

- **an integer literal silently changed meaning.** `VStack(spacing: 16)` still
  compiles — `16` binds to `Space` — and now means 64px, not 16px. every stack
  call site needs the `px / 4` conversion from §1, not just the ones the
  compiler rejects.
- **`Grid` did not move.** `Grid(columns:spacing:)` still takes `spacing: Int`
  and still writes `gap:<n>px;` inline. a page can therefore hold
  `VStack(spacing: 16)` (64px) and `Grid(spacing: 16)` (16px) side by side; the
  asymmetry is deliberate — the grid's gap shares one inline declaration with
  its `grid-template-columns` — and it is the reason the conversion must be done
  per site rather than per file.
- **the one shipped site that needed a real pixel value** is the showcase's
  token swatch, `VStack(spacing: .px(2))` in `ShowcasePage.swift`: 2 steps would
  have been 8px, and the swatch's gap is 2px. that is the shape of the fix for
  every call site whose `Int` was not a multiple of 4.

## 3. `CSSDeclaration` → `StyleDecl`

`CSSRule(_:_:)` takes `[StyleDecl]`. `CSSKeyframes` takes
`[(String, [StyleDecl])]` and `CSSFontFace` takes `[StyleDecl]`. a declaration
stores no `String`: it is a closed sum with one case per property the framework
emits, 17 bytes of payload in a 24-byte stride, and it writes its own utf8 bytes
through `writeCSS(into:)`. `property` and `value` still exist, but they are
*projections* of that byte pass, kept for readers that name a declaration as
text.

```swift
// 12.0
CSSRule(".chat-bubble", [CSSDeclaration("border-radius", "8px")])
```

```swift
// 13.0
import WebUI
import WebUIWire

// one rule from typed declarations
let rule = CSSRule(".chat-bubble", [
    .cornerRadius(.lg),
    .padding(4),
    .background(.backgroundRaised),
])

// the sheet those rules compile into
let sheet = CSSStylesheet([rule])

// a keyframe stop takes the same declaration list
let fade = CSSKeyframes("fade", [("from", [.opacity(0)]), ("to", [.opacity(1)])])
```

the pair type is **gone**, and that is the difference between this guide and a
deprecation note: `CSSDeclaration`, its `[CSSDeclaration]` overload of
`CSSRule(_:_:)`, the `StyleDecl == CSSDeclaration` bridge, its `Codable`
conformance, and the last internal caller (`TokenOverrides.declarations()` in
`Sources/WebUIDesignSystem/ThemeProtocol.swift`) retired in the same slice. a
12.0 block that spells a pair does not compile:

```swift
// 12.0 — does not compile in 13.0
CSSRule(".chat-bubble", [CSSDeclaration("border-radius", "8px")])
```

`StyleDecl.raw(_:_:)` is the audited replacement for a pair the typed vocabulary
cannot express. it is failable: the value is validated, and a structural escape
(`;`, `{`, `}`, `</style`) yields `nil` so the caller decides, rather than a
declaration that would corrupt the sheet.

```swift
// 13.0 — a pair the closed vocabulary cannot name, through the validating door
import WebUIWire

if let declaration = StyleDecl.raw(.custom("scroll-snap-align"), "center") {
    let sheet = CSSStylesheet([CSSRule(".chat-snap", [declaration])])
    _ = sheet
}
```

## 4. `RawCSSValue` and the host-only literal door

`RawCSSValue` is the one raw escape hatch, and it has two authoring doors plus
one unchecked initializer:

| door | where | behaviour |
|---|---|---|
| `= "…"` (`ExpressibleByStringLiteral`) | **host builds only** | stores the literal's bytes unchanged; the audit is the reader's, at the literal |
| `RawCSSValue.authored(_:)` | host **and** embedded | stores the text unchanged, exactly like the literal door |
| `RawCSSValue(validating:)` | host **and** embedded | `nil` when the text carries `;`, `{`, `}` or `</style` (any casing) |
| `isValid` | both | the same verdict for bytes that came in through any door |

the literal conformance lives behind `#if !hasFeature(Embedded)`: embedded
Swift marks `ExpressibleByStringLiteral`'s `StringLiteralType` unavailable, and
`WebUIWire` is the leaf the wasm islands compile. an island therefore authors
through `authored(_:)` or `validating(_:)` — the two doors that exist on both
sides.

```swift
// 13.0
import WebUI
import WebUIWire

// host-only: the compile-time authored literal door
let literal: RawCSSValue = "1 1 0%"

// the door an embedded build calls instead
let authored = RawCSSValue.authored("1 1 0%")

// the validated door: nil, never a rewritten value
let accepted: RawCSSValue? = RawCSSValue(validating: "1fr 1fr")
let refused: RawCSSValue? = RawCSSValue(validating: "8px; color: red")

// a declaration from text the vocabulary does not name
let flex = StyleDecl.custom(.custom("flex"), authored)

// the audited door: nil when the property or the value is not safe to ship
let audited: StyleDecl? = StyleDecl.raw(.custom("flex"), "1 1 0%")

// the verdict on bytes that came in through any door
let isValid = authored.isValid
```

`StyleDecl.raw(_:_:)` is stricter than the validating door: it also refuses a
property that is not a css name and a value carrying `/*`. it returns `nil`
rather than a sanitised value — a dropped declaration is visible to the caller,
a rewritten one would be a silent lie about what the sheet ships.

## 5. `@StyleScope`

12.0 hand-wrote the conformance:

```swift
// 12.0 — still legal at 13.0, and still the runtime path
enum CardStyle: StyleScope {
    static let card = Style([.display(.flex), .gap(2)])
    static var allStyles: [Style] { [card] }
}
```

13.0 adds a macro. `@StyleScope` (declared in `WebUIWire`, so `import WebUI`
reaches it; the implementation is the `WebUIDesignSystemMacros` target) writes
the two things a scope needs and a host would otherwise hand-roll — `allStyles`,
the members in declaration order, and `writeStyles(into:)`, the compiled
`@layer` sheet as a byte sink — and, when every member is a closed `Style([...])`
literal over the typed vocabulary, folds the whole sheet at compile time.

```swift
// 13.0
import WebUI
import WebUIDesignSystem

@StyleScope
public enum CardStyle {
    public static let card = Style([.display(.flex), .gap(2)])
    public static let title = Style([.fontSize(.lg), .fontWeight(.semibold)])
}

// the two witnesses the macro writes
let all: [Style] = CardStyle.allStyles
var bytes: [UInt8] = []
CardStyle.writeStyles(into: &bytes)

// a page ships the scope's sheet beside its body
let page = Text("hi").styleScope(CardStyle.self)
```

a host that already declares either name keeps its own — the role emits only
what the enum does not spell, so a hand-written `allStyles` (a filtered catalog,
say) is never duplicated.

### the scope must be `internal` or wider

**`@StyleScope` cannot be applied to a `private` enum.** the extension role
emits `extension X: StyleScope {}` with no access modifier (Swift forbids one on
an extension that declares a conformance), and the synthesised witnesses carry
the type's own access level, so a `private` host produces:

```
error: property 'allStyles' must be as accessible as its enclosing type
       because it matches a requirement in protocol 'StyleScope'
error: method 'writeStyles(into:)' must be as accessible as its enclosing type
       because it matches a requirement in protocol 'StyleScope'
```

write the scope `internal` (no modifier) or `public`. a scope a page uses and no
other target names wants the default `internal`, not `private`.

### the fold reads closed literals only

the compile-time path requires **every** member to be a closed `Style([...])`
literal. a member that is composed at run time — a variadic helper
(`Style(decls(.display(.flex), .gap(2)))`), a computed `static var`, or a style
that carries branches — degrades the **whole scope** to
`StyleCompiler.write(allStyles, into: &buffer)` and reports one compile-time
**note**, never an error:

```
note: @StyleScope 'CardStyle' takes the runtime style compiler: member 'card' could not fold 'decls(.display(.flex), .gap(2))'
```

the note names the scope, the member and the exact sub-expression that stopped
the fold, so the fix is where the note points. the fallback ships the **same bytes**; it costs one sheet compile at run time
instead of an append of pre-folded bytes. so a note in the build log is a
performance signal, not a correctness problem — and if the note matters, spell
the member as the literal the fold can read.

two smaller limits of the fold, both of which fall back rather than guess:

- a member's style may not carry branches; `.state(.hover)` and friends send the
  scope to the compiler, because a branch's selector text is part of the style's
  token.
- a `raw` declaration folds only when its value is a single-segment string
  literal with no escape; anything else falls back.

## 6. `HTMLAttributeWritable` for a custom `AttributeRepresentable`

`AttributeRepresentable` is `Sendable, HTMLAttributeWritable`. the two
requirements a conformer writes are still `static var name: String` and
`var value: String`; `writeAttribute(into:)` has a default that spells
` name="value"` (or the bare ` name` when the value is empty) through the same
escaping sink, so a conformer that does nothing new compiles and emits exactly
the bytes it emitted before.

```swift
// 13.0
import WebUI
import WebUIWire

/// a custom attribute: the name is a compile-time constant, the value is escaped on the way out.
struct DataStepAttribute: AttributeRepresentable {
    static let name = "data-step"

    let steps: Int

    var value: String { "\(steps)" }
}

/// a custom behaviour: it names the consequence, the attribute derives from the value.
struct DataStep: Behavior {
    let steps: Int

    func attribute() -> DataStepAttribute { DataStepAttribute(steps: steps) }
}

// the default `writeAttribute(into:)` spells ` data-step="4"` from name + value
let element = Element(.div, [.behavior(DataStep(steps: 4))]) { Text("x") }
```

override it only when the attribute is hot enough to want the allocation-free
shape — the framework's own conformers all do:

```swift
// 13.0 — the byte-wise shape
import WebUI
import WebUIWire

struct DataStepsBytesAttribute: AttributeRepresentable {
    static let name = "data-steps"

    let steps: Int

    var value: String { "\(steps)" }

    func writeAttribute(into buffer: inout [UInt8]) {
        buffer.append(UInt8(ascii: " "))
        buffer.append(contentsOf: Self.name.utf8)
        buffer.append(UInt8(ascii: "="))
        buffer.append(UInt8(ascii: "\""))
        buffer.append(contentsOf: value.utf8)
        buffer.append(UInt8(ascii: "\""))
    }
}
```

`writeAttributeName(into:)` and `writeAttributeNameAndValue(_:into:)` — the
helpers `WebUIWire`'s own conformers use — are internal to the module, so a
conformance outside `WebUIWire` spells the bytes itself, and a value it writes
must go through `writeEscapedAttributeBytes(_:into:)` (public) rather than into
the buffer raw.

## 7. `Style.overriding(_:)` and `Style[property:]`

two doors for the style you already have, so an override does not mean rebuilding
the declaration list:

```swift
// 13.0
import WebUI
import WebUIWire

let base = Style([.display(.flex), .gap(2), .padding(4)])

// override in place: the slot the original declaration held
let wide = base.overriding(.gap(4))

// a property the style does not declare yet is appended
let bordered = base.overriding(.border(.hairline, color: .border))

// read a declaration back by the css property it names
let padding: StyleDecl? = base[property: .padding]

// the token is a hash of the content, so an override mints a new one
let moved = wide.token != base.token
```

`overriding` replaces **in place**: a declaration's position is part of the
cascade a reader reasons about (`display` before `flex-direction`, a shorthand
before the longhand that overrides it), so the override keeps the slot and only
a property the style does not declare gets appended. the subscript matches on
the *emitted* property name, so `base[property: .width]` also finds a raw
`.custom(.custom("width"), …)` — name identity is the css truth, not the case a
declaration happens to be.

## 8. the measured bench

`WebUIProbe bench` renders the hydration smoke view and the full showcase
through the document's typed body door — the same walk the servers run — and
reports wall time, rendered bytes, allocation events and peak RSS.

```bash
swift build -c release --product WebUIProbe
.build/release/WebUIProbe bench
```

release, macOS arm64, four consecutive runs on this tree (the first reads cold,
the three after it are warm):

| page | bytes | µs/render | best µs | allocs/render |
|---|---|---|---|---|
| smoke (hydration view) | 1,897 | 36–38 warm (99.5 cold) | 35 | 234 |
| showcase (full page) | 173,574 | 5,202–5,482 warm (5,060 cold) | 4,914 | **32,872** |

reading the table:

- **allocs/render is the stable number** — 32,872 on every run, and the figure
  the allocation gate reads. µs/render moves ~8% between runs on one host, so
  compare like with like: same machine, same build configuration, same page.
- **the bench's `bytes` is not the pinned artifact.** the bench renders through
  the typed document door, so it counts the `@layer host` rules the page folds
  (173,574 B). `showcaseBytePin` in `ShowcaseWiringTests` measures the
  `ShowcasePage.markup` door and pins **172,029 B** — 175,103 before the stack
  gaps moved from an inline declaration to a typed rule (−3,074 B).
- **a debug build is not comparable.** the same bench on a debug build of this
  tree reports 334,417 allocations and ~25,768 µs for the showcase. the numbers
  above are release numbers.

what moved, in mechanism terms:

- the stack gap: the showcase page's stacks (132 call sites) each used to build
  its `Style` on every `viewNode` access. `StackGapStyles` mints one style per
  sheet step once and every stack of that step shares it — 2,130 allocations per
  render reclaimed on this page, the figure recorded in
  `Sources/WebUIWire/Layouts.swift`.
- the style catalog: `@StyleScope` folds a closed catalog to a byte literal, so
  a scope's sheet is an append instead of a declaration walk and a re-fold.
- the page: −3,074 B, because a stack's gap went from an inline declaration per
  element (13 bytes, the pin's own count) to one class token plus one shared
  rule.

## 9. `ElementID` mints from the declaration site

`ElementID` derives its id from `#fileID`, `#line` and `#column` of the
declaration that minted it, so **moving a declaration changes every id below
it in the same file** — the ids are stable across processes and renders, not
across edits. a gate or a stored id that must survive a refactor names an id
explicitly (`MintedDOMTarget`, `RegionID`, `id:`) rather than relying on a
declaration-site mint.

## 10. the two byte sinks

every shipped surface writes bytes; nothing assembles a `String` on the way out.
the two protocols are the contract a custom type joins:

| protocol | requirement | who conforms |
|---|---|---|
| `CSSWritable` | `writeCSS(into buffer: inout [UInt8])` | `StyleDecl`, `Space`, `CSSLength`, every value vocabulary, `Style`, `CSSRule`, `CSSStylesheet`, `CSSMediaQuery`, `CSSKeyframes`, `RawCSSValue` |
| `HTMLAttributeWritable` | `writeAttribute(into buffer: inout [UInt8])` | every `AttributeRepresentable` (the default is derived), plus `Aria` and `AriaRole` |

`CSSWritable` also carries `foldCSSHash(into:)`, the no-`String` fold a style
token is minted from: its input is exactly the bytes `writeCSS` writes, so a
token minted from a value and a token minted from the value's text agree.

## 11. how this guide was verified

- **every after block compiled.** each one was written to a scratch file and
  typechecked against this tree's built modules:

  ```bash
  swiftc -typecheck -I .build/debug \
      -Xcc -fmodule-map-file=.build/out/Intermediates.noindex/GeneratedModuleMaps/CRAW.modulemap \
      …   # one -Xcc -fmodule-map-file= per generated map (74 of them)
      -load-plugin-executable .build/debug/WebUIDesignSystemMacros#WebUIDesignSystemMacros \
      snippet.swift
  ```

  the macro plugin is loaded for §5; the clang module maps are what `import
  WebUI` needs, because `WebUIWire` reaches rawdog's C leaves. ten snippet
  files for this guide's blocks (the hand-written scope in §5 included, since it
  still compiles), ten clean exits — 22 files and 22 clean exits in the same
  run, counting the blocks added to `README.md`, `Documentation/LAYOUTS.md`,
  `Documentation/API.md`, `Documentation/DESIGN_SYSTEM.md` and
  `Documentation/MIGRATION_10_0.md`.
- **every before block was checked against the 12.0 tree**, not paraphrased:
  `SpaceToken`'s twelve cases and `StyleDecl`'s string-pair storage come from
  `5037106^` and `5211c40^`, and the `VStack` before block is that commit's
  `spacing: Int` initializer and its `style="gap:\(spacing)px;"` attribute.
- **the class tokens in §2 are the compiler's**, not computed by hand: the
  `@StyleScope` expansion of `Style([.gap(2)])` prints
  `.w-hzggehd5{gap:var(--space-2);}` in its `writeStyles` body.
- **the bench numbers are measured** with the two commands in §8; a debug build
  of the same tree and the two doors of the showcase page are called out above
  so no two different numbers get read as one.
- **every backticked symbol named as live was grepped in `Sources/`**, and the
  counts in the table at the top are measured, not carried over: `tokenCount` =
  174, 96 public `WebUI*` structs, 4,231 `@Test` declarations, 67 factories
  across 58 names, 11,278 symbol lines in `Documentation/frozen-surface.symbols`.
