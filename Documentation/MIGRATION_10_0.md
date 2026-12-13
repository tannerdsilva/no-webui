# Migrating from 9.x to 10.0

10.0 is the compile-time-surface release: styles, sheet class names, dom
identity, form fields, content-security-policy directives and fragment patches
become Swift value types, and the design system's class vocabulary is generated
from the shipped sheet. every addition is additive — a 9.x page compiles, and its
served bytes do not move until it takes a new door — so migration is door by
door, never a flag day.

this guide is the consumer contract. the framework's own measured evidence is in
`Documentation/ARCHITECTURE.md` and `Documentation/DESIGN_SYSTEM.md`; this file
names only what a caller should change and why.

**11.0 supersedes part of this guide.** read
`Documentation/MIGRATION_11_0.md` beside it. in short: `DOMTarget`'s identity is
now the 8-byte `IDToken` and its rendered spelling moved from `id-` + 8 digits of
the whole hash to `i-` + 8 digits of the low 41 bits — both halves change;
`@IDScope`/`@AnchorScope` and `ElementID` are the authoring doors; `FormField`
carries a minted `id`/`for` token beside its readable `wireName`; `StyleDecl` has
64 typed factories rather than 49; a `StyleRuleBranch` can carry its **own**
declaration list via `.scoped(_:declarations:)`, so the media-only override §2.4
calls inexpressible **is** expressible; `SurfacePalette` gives the canvas the
sheet's colours; and four types were renamed (`WebUIHostInput`,
`CanvasTextAlignment`, `SelectionAnchor`, `ToneEmphasis`). the two deferred items
this guide names that have since landed are the media-only override (§2.4) and the
multipart file subscript (§5.3); `DocsLite.styles` and the canva pages'
`rawStyles` are gone (§8).

**13.0 changes two spellings this guide uses.** `SpaceToken` is deleted and the
spacing vocabulary is numeric — `.four` is `4`, and a step is 4px — so the
`StyleVar`/`StyleDecl` and `.padding` samples below are shown with the numeric
step; `CSSDeclaration` is a bridge that `CSSRule` still accepts, with `[StyleDecl]`
as the canonical declaration list. read `Documentation/MIGRATION_13_0.md` for the
`px / 4` table and everything else that moved.

## 1. the short version

| area | 9.x | 10.0 |
|---|---|---|
| a page-scoped rule | `rawStyles: ["…"]` strings, or a named class in `styles` | a `Style` folded onto the element by `.styled(_:)`, its catalog declared by a `StyleScope` conformer |
| a sheet class | `class: ClassName("button--primary")` | `.sheetClass(SheetClass.buttonPrimary)`, or `[.sheetClass(…)]` in an element bag |
| a control appearance | `"button button--ghost button--sm"` copy-paste | `.buttonStyle(.ghost).controlSize(.sm)` over `ControlClass` |
| a dom id a patch names | `id: "panel"` spelled on both ends | a `DOMTarget` declaration: `.region(PageRegion.panel)` and `FragmentPatch.replace(PageRegion.panel) { … }` |
| a form field | `name: "email"` on the input, `values["email"]` in the handler | `FormField<EmailAddress>`, `Input(field:)`, `Label(_:for:)`, `field.decode(values)` |
| a csp | a hand-concatenated header string | `ContentSecurityPolicy` + `typedContentSecurityPolicy:` |
| a fragment answer | `FragmentUpdate(id:html:)` | `FragmentPatch` + `HandlerOutcome.patch(_:)`, or `FragmentUpdate(_:)` |
| the document body | a pre-rendered `UnsafeMarkup` | a `@ViewBuilder body:` — the string door is deprecated |
| a typed head | `head:` strings | `head: [HeadItem]` (`HeadItem` is `HeadContent.Node`) |
| an island's styles | rules in the mounting page's `rawStyles` | `typealias Styles = …` (`StyleScope`) on the island |

no new import is needed for the wire vocabulary: `WebUI` re-exports
`WebUIWire`, and every type below is named by `import WebUI` alone. the one
exception is `SheetClass`, which is generated into `WebUIDesignSystem`.

## 2. styles: from class strings to a compiled rule

### 2.1 one style, and its declarations

a `Style` is a flat list of typed declarations plus the scoped branches they
ride. it is addressed by a hash of its own canonical css bytes, so two `Style`
values built from the same declarations in different files are one rule.

```swift
let card = Style([
    .padding(.five),
    .backgroundColor(.backgroundRaised),
    .cornerRadius(.card),
])
```

`Style` exposes `declarations: [StyleDecl]`, `branches: [StyleRuleBranch]` and
`token: StyleToken`. the token's `cssClass` is `w-` plus eight base36 digits;
the compiler emits the rule under exactly that class.

a `StyleDecl` comes from one of 49 typed factories (colour, typography,
spacing, box model, layout, borders and elevation, effects, overflow, custom
properties), from `set(_:_:)` for a typed custom property, or from the audited
`raw(_:_:)`:

```swift
let auto = StyleDecl.raw(.margin, "0 auto")   // StyleDecl?
```

`raw` is failable on purpose: it returns `nil` — never a sanitised value — when
the property is not a css name or the value carries `{`, `}`, `;`, `/*` or
`</style`. a `nil` is a refused declaration, and a caller that ignores it ships
a style with one fewer declaration. the property argument is a `CSSProperty`, not
a string; its 21 named cases cover what the framework emits, and
`.custom("…")` is the spelling for the rest.

a custom property whose value type is part of its name is a `StyleVar`:

```swift
let gutter = StyleVar<Space>("gutter")
let declaration = StyleDecl.set(gutter, 4)   // --v-<8 base36>: var(--space-4);
```

the name is minted from the declaration site's `file`, `line` and key, so two
sites cannot collide and a host render and a wasm re-render agree without
exchanging a string.

### 2.2 folding a style onto an element

`.styled(_:)` is the one door that writes both halves of a style: the class on
the element, and the rule in the document's `@layer host` block.

```swift
Div { Text("panel") }
    .styled(CardStyle.card)

Text("Save")
    .padding(.five)
    .styled(CardStyle.card)   // one rule: the padding plus the card declarations
```

- a chain of `.styled` calls on one element **merges into one rule**: the
  declarations concatenate in call order and the class token is re-minted, so
  `.padding(.five).styled(CardStyle.card)` is one class carrying both
  declarations.
- a style that carries branches never merges. its `:hover` or `@media` branch
  would then apply to declarations the caller did not scope, so the second style
  stacks as its own rule.
- `.styled` is also an `ElementAttribute` case, for a bag built by hand:
  `[.styled(CardStyle.card)]`.

### 2.3 a catalog, for branches a page did not take

a component, page or island declares every style it can render across all its
branches on a type conforming to `StyleScope`:

```swift
enum CardStyle: StyleScope {
    static let card = Style([
        .padding(.five),
        .backgroundColor(.backgroundRaised),
        .cornerRadius(.card),
    ])

    static var allStyles: [Style] { [card] }
}
```

the catalog rides the page body through `.styleScope(_:)`:

```swift
Div { … }
    .styleScope(CardStyle.self)
```

`allStyles` is static because the catalog is a compile-time fact about the
type, not a run-time collection: a hydrated wasm island addresses classes the
first response already carried, so the host document has to ship the rules for
branches the server's render did not take today.

**the catalog is a sibling, not a wrapper.** `.styleScope` attaches the catalog
*beside* the node it is called on; it never makes the catalog the node's root.
that is deliberate and load-bearing. a catalog *wrapping* content settles through
a `rawRender` closure, and the non-harvesting render path behind that closure
records no rules — so the class ships with no rule behind it. as a sibling, the
element keeps its own root and any later attribute (`.class`, `.id`, a control
binding) still lands in place. `ViewStyleModifiers.swift` carries the full
argument, and two guard tests pin the shape.

`EmptyStyleScope` is the "no styles of my own" spelling, and the default for an
island's `Styles` associated type.

### 2.4 branches, and the one thing this model cannot express

`StyleRuleBranch` cases are `.state(_:)` (a `StyleState` — `hover`, `focus`,
`focus-within`, `focus-visible`, `active`, `disabled`, `checked`, `invalid`,
`placeholder-shown`, `first-child`, `last-child`), `.child(_:)`,
`.descendant(_:)` (each taking a `SelectorTarget`), `.media(_:)` and
`.container(_:)` (each taking a query string), and `.scoped(_:declarations:)`
(a branch that carries its own declaration list — see below).

```swift
let narrow = Style(
    [.padding(4)],
    branches: [.media("(max-width: 720px)")]
)
```

**a branch carries a selector scope and, in one case, its own declarations.**
`StyleCompiler` emits the style's own declarations as the base rule and re-emits
the *same* declarations inside every plain branch, so a `.media` branch alone
cannot narrow or widen what the base rule declared.

the exception is `.scoped(_:declarations:)`, which carries its own list: the base
rule ships the style's declarations and the branch ships only the delta. an
override that applies only inside a media query **is** expressible as a `Style`
now:

```swift
let narrow = Style(
    [],
    branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(4)])]
)
```

the smoke page's `SmokeStyle.pageNarrow` is the worked example — a base-less style
whose ≤720px gutter rides one `.scoped` branch, named beside `page` on the page
element and live in the served bytes. a `Style` still cannot carry an at-rule
(`@keyframes`, `@font-face`); those stay in the sheet or in `rawStyles`.

a query carrying `{`, `}`, `;`, `/*` or `</style` is dropped by the compiler
rather than rewritten: the branch ships no bytes, and the style still ships its
base rule.

`SelectorTarget` is a value, not a string: `.any`, `.tag(_:)`, `.style(_:)`,
`.sheet(_:)` (a `SheetClassToken`) and `.attribute(_:)` (an
`AttributeSelector` built by `.present`, `.equals`, `.includes`, `.prefix`,
`.suffix`, `.substring` or `.dashMatch`).

### 2.5 the one inline door

`.dynamicStyle(_:_:)` writes one declaration into the element's `style=`
attribute:

```swift
Div { … }.dynamicStyle(.width, "calc(100% - 2rem)")
```

use it for a value no class can name — a measured pixel offset, a percentage
from data, a `calc()` a caller composed. it is the deliberate escape hatch, and
keeping it explicit is what lets a reader assume every *other* style modifier
folds into a harvested rule; the byte-pinned inline doors are the table below.

the fold/inline split is not uniform, and the split is byte-pinned:

| folds into a `Style` | stays inline |
|---|---|
| `.padding()` / `.padding(_: Space)` | `.padding(_: SpacingAxis, _:)`, edge padding longhands |
| `.background(_: ColorToken)` | `.background(_: String)` (deprecated) |
| `.foregroundStyle(_: ColorToken)` | `.foregroundColor(_:)` (deprecated) |
| `.font(_: TextStyle)` / `.font(_:weight:)` | `.font(size:weight:)` (deprecated), `.fontWeight(_:)`, `.bold()`, `.italic()`, `.monospaced()` |
| `.cornerRadius(_: RadiusToken)` | `.cornerRadius(_: String)` |
| `.shadow(_: ShadowToken)` / `.shadow(color:radius:x:y:)` | `.blur(radius:)`, `.tint(_:)`, `.clipShape(_:)` |
| `.styled(_:)` | `.dynamicStyle(_:_:)` |

## 3. sheet classes: the generated catalog

### 3.1 `SheetClass`

the build tool parses `designer/assets/design-system.css` and emits
`SheetClass+Generated.swift` into `WebUIDesignSystem`: **1,795** class selectors,
one `@inlinable public static var` each, in first-appearance order. the struct is
`SheetClassToken, Sendable, Hashable`; `.css` is the class name as the sheet
spells it, and `.cssClass` is the protocol member.

```swift
Element(.div, [.sheetClass(SheetClass.card)]).viewNode
Text("Save").sheetClass(SheetClass.buttonPrimary)
```

`SheetClass.buttonPrimary.css == "button--primary"`. the count is pinned by
`SheetClassCodegenTests` (`allCount == 1795`); both `allCount` and `allTokens()`
are `package`, so a test target that cannot import `WebUIDesignSystem` reads the
sheet's tokens through its own parser instead.

`SheetClassToken` (the protocol) and `CSSClass` (a plain class token) live in
`WebUIWire`. a component that only needs a class *name* conforms to `CSSClass`;
a type that names a class the sheet declares conforms to `SheetClassToken`.

### 3.2 control roles

`ControlClass` is the closed 17-token control vocabulary (`button`,
`button--primary`, … `ring`), with `.cssClass` and `.bitIndex`. `ControlClassSet`
is a `UInt32` `OptionSet` of those tokens — 4 bytes, no heap allocation, which
matters because a render subtree inherits two of them.

the control doors take the vocabularies, not strings:

```swift
Element(.button, [.buttonType(.button)]) { Text("Save") }
    .buttonStyle(.ghost)
    .controlSize(.sm)
```

`.buttonStyle(_:)`, `.toggleStyle(_:)`, `.pickerStyle(_:)` and
`.progressViewStyle(_:)` contribute the style's `controlClasses`.
`.controlSize(_:)` emits `button--sm` or `button--lg`; `.md` is the sheet's
default and `.xl` has no control rule, so both emit **nothing** — a class no
rule styles is precisely the defect this vocabulary removed. `ControlSize` is
one type again (`WebUIWire.ControlSize`, typealiased in `WebUIDesignSystem`), so
a component and a modifier agree on `.sm`/`.md`/`.lg`/`.xl`.

### 3.3 where `SheetClass` is reachable

`SheetClass` lives in `WebUIDesignSystem`, and three targets cannot import it:
`WebUICanvaWorkspace`, `WebUISignaturePad` and `WebUIWorkspaces` (the dependency
edge would be a cycle or would break embedded legality). the first two carry a
file-local `enum …: String, CSSClass` vocabulary; `WebUIWorkspaces` expresses its
classes as `StyleScope` catalogs of `Style` (`SheetsStyle`, `DocsStyle`). the
island targets point their `Styles` at the same vocabularies:

```swift
enum CanvaStyle: StyleScope {
    enum Class: String, Sendable, Hashable, CSSClass {
        case root = "canva"
        case toolbar = "canva__toolbar"
    }

    static var allStyles: [Style] { [] }
}
```

the "one generated catalog" story is therefore true for `WebUI`, `WebUIBlocks`,
`WebUIExample` and their siblings — not for the three targets above. a file-local
enum is the sanctioned spelling there, not a workaround to hide.

### 3.4 the harvest flag

a document has to know whether the body emitted a design-system class before it
can decide whether the sheet is missing. the render walk reads that off the
attribute bag (`DocumentManifest.usesDesignSystem`). `.sheetClass` is the
preferred typed door, and the walk treats it as the flag's own meaning; `.class`
tokens are still checked against `ControlClass` for an older caller. (a wave-3
bug had the walk matching `.class` only, so the *preferred* door silently
dropped the flag; the fix is in `RenderArena.harvestClasses` and pinned by
tests.)

## 4. identity: `DOMTarget`, `.region` and `FragmentPatch`

### 4.1 one declaration for one id

a `DOMTarget` names the id a fragment patch replaces, an aria attribute points
at, and an in-page anchor deep-links to:

```swift
enum PageRegion: String, DOMTarget {
    case panel = "panel"
    case results = "results"
}
```

an enum with `String` raw values gets `idToken` for free: the value is hashed
with `StyleHash` and rendered as `i-` plus eight base36 digits of the low 41 bits.
10.0 spelled the same declaration `id-` plus eight digits of the whole 64-bit
hash, so **both halves move** — `case panel` rendered `id-h7xtx83y` and renders
`i-2osqbuby`. re-pin any selector, snapshot or expected byte that names a target's
id; the token is still deterministic and obfuscated, so the same declaration
renders the same id on every pass and no page can come to depend on a readable
spelling.

- `MintedDOMTarget("row-\(i)")` mints from a non-enum seed (a loop index, a
  route segment); the seed is hashed, never rendered.
- `AnchorTarget("typography")` is the readable exception: its `idToken` is the
  slug, because a url fragment must be able to name it without decoding.

the view doors that write one:

```swift
Div { … }.region(PageRegion.panel)      // the patchable id
Div { … }.anchor(AnchorTarget("faq"))   // the #fragment id
```

a hand-built bag uses `[.id(PageRegion.panel)]`. there is no `.id(DOMTarget)`
view modifier — `.region` and `.anchor` are the two spellings, and the
distinction is the point: a minted identity is not a link target.

`FieldID` remains the string-backed id for a form field's element (it conforms
to `ExpressibleByStringLiteral`); it is the door `Label(for:)` and the control
markers use, not a `DOMTarget`. `DataKey<Value: StyleValue>` is the typed
`data-*` key: `.data(DataKey<Space>("gap"), 4)` writes the value's
canonical css text.

### 4.2 a typed patch

`FragmentPatch` is the typed spelling of one wire frame: which target to touch,
how, and the `ViewNode` to render into it.

```swift
let patch = FragmentPatch.replace(PageRegion.results) {
    Div { Text("fresh") }
}
```

the cases are `.replace`, `.morph`, `.append`, `.text` and `.remove`; each
factory over `some DOMTarget` erases the target to its `idToken` at the call
door, because the wire leaf that stores the payload cannot hold an existential
(it builds for wasm32-wasi). the stored cases carry `targetToken: String`, so a
patch value is embedded-clean and `targetToken` is public.

`FragmentUpdate(_:)` is the bridge onto the socket frame, and it renders the
content exactly once, through the same arena walk the page took:

```swift
let frame = FragmentUpdate(patch)
```

`FragmentUpdate` also gained typed-target statics —
`FragmentUpdate.append(_:html:before:transition:)`, `.text(_:value:transition:)`,
`.morph(_:html:transition:)` and `.remove(_:)` — while the string-id factories
(`append(id:html:…)`, `.remove(id:)`, …) stay for the gate-pinned ids.

a handler answers with one through `WebUIServer`'s `HandlerOutcome` extension:

```swift
import WebUIServer

func answer() -> HandlerOutcome {
    .patch(.replace(PageRegion.results) { Div { Text("fresh") } })
}
```

`HandlerOutcome.patch(_:)` serializes through `FragmentUpdate(_:)`, so it
produces the frame a hand-built `FragmentUpdate(id:html:)` produces. it is a
factory, not an enum case: the outcome vocabulary still carries frames, and the
patch's content is materialized when the handler answers. `ElementRef.target(_:)`
builds the ref for an element that carries a compile-time target, and
`ElementRef.patch(_:)` retargets a patch to the ref's own element.

## 5. forms: `FormField` and the typed control doors

### 5.1 a field is a declaration

```swift
enum SignupField {
    static let email = FormField<EmailAddress>("email")
    static let age = FormField<Int>("age")
}
```

`FormField<Value: FormFieldValue>` carries a wire name and a value type.
`FormFieldValue` is the round-trip contract: `defaultInputKind` and a static
`decodeFormValue(_:) -> Self?`. the framework conforms `String`, `Int`,
`Double`, `Bool`, `EmailAddress`, `Password` and `UploadedFile` (the last in
`WebUI`); a consumer type conforms by spelling the same two members.

`EmailAddress` and `Password` are shape checks, not deliverability checks:
`EmailAddress` requires one `@`, text on both sides, a dotted domain and no
whitespace; `Password` requires non-empty, at most 1,024 bytes and no line
breaks, and its `description` is redacted.

### 5.2 the control doors

```swift
Label("Email", for: SignupField.email)
Input(SignupField.email, placeholder: "you@example.com", required: true)
```

`Input(field:)` takes the field's `wireName` and the `InputKind` its value type
declares, and maps `InputKind → InputType` internally. `type:` overrides the
element's own `InputType`, which is a superset of `InputKind` (it can say
`radio`, `range`, `submit`; a value type cannot). `.inputType(.textarea)` is a
programmer error and traps: a textarea is an element, not a `type=` token.

`InputKind` has 12 cases (`text`, `number`, `checkbox`, `email`, `password`,
`file`, `hidden`, `search`, `tel`, `url`, `date`, `textarea`); `MIMEType` has
12; `FormEncoding` has 3 (`urlencoded`, `multipart`, `plainText`).

a form posts to a typed route under a typed encoding:

```swift
struct SignupPath: StaticRoutePath { static let pattern: PathPattern = "/signup" }

Form(to: SignupPath(), encoding: .urlencoded) {
    Label("Email", for: SignupField.email)
    Input(SignupField.email, required: true)
}
```

the typed door always emits `enctype` (the default is `urlencoded`); the string
door emits it only when asked, and the two are byte-identical once the string
door is given the same encoding. the typed `Form` still has no `class:`
parameter and no `id:` — wrap it or use the string door when those bytes are
required.

### 5.3 reading a posted form

```swift
func handle(_ values: FormValues) {
    guard let email = SignupField.email.decode(values) else { return }
    _ = email.rawValue
}
```

`FormField.decode(_ values: FormValues)` is in the wire leaf. importing
`WebUIServer` adds the subscript twin, `values[SignupField.email]`, which runs
the same decode. a string key still resolves to the string-keyed subscript, so
the typed door is additive.

`MultipartForm[FormField<UploadedFile>]` was **not** spellable at 10.0 — the
multipart subscript was deferred. it landed in 11.0: `UploadedFile` conforms to
`FormFieldValue`, so `form[Field.avatar]` and `form.files(Field.avatar)` read an
upload through the declaration the control rendered, and the string doors
`MultipartForm.file(_:)` / `.files(_:)` stay underneath. at 10.0 the file doors
were `MultipartForm.file(_:)` / `.files(_:)` against `files: [MultipartPart]`,
with `form.values[field]` for a text field.

## 6. content security policy

`ContentSecurityPolicy` is a directive → sources map with one renderer. the
render order is `CSPDirective.allCases` order, so two policies naming the same
directives produce byte-identical strings however they were built.

```swift
let policy = ContentSecurityPolicy([
    .defaultSrc: [.selfSource],
    .scriptSrc: [.selfSource],
    .styleSrc: [.selfSource, .unsafeInline],
    .imgSrc: [.selfSource, .scheme("data:")],
])

let page = HTMLDocument(
    title: "Signup",
    body: { SignupForm() },
    typedContentSecurityPolicy: policy
)
```

- `typedContentSecurityPolicy:` is the typed twin of the `contentSecurityPolicy:
  String?` parameter, and it wins when both are set. nothing merges
  into it: `contentSecurityPolicyExtras` and
  `contentSecurityPolicyCapabilities` apply to the string door only.
- a nonce passed to `render(nonce:)` is appended to `script-src` (created first
  when absent); a nonce carrying whitespace, a quote or a semicolon is ignored,
  because the csp grammar has no quoting to escape.
- an empty policy renders as the empty string and the document emits no meta,
  exactly as an empty string policy does.
- `add(_:to:)`, `remove(_:)`, the `subscript` and `names(_:)` are the mutation
  doors; a source-less fetch directive is skipped, a source-less
  `upgrade-insecure-requests` is kept (its presence is its meaning).

## 7. document assembly: the typed body and the harvest

the `@ViewBuilder body:` initializer is the spelling every in-tree page uses;
the `body: UnsafeMarkup` door is deprecated and forwards to the same storage.

```swift
HTMLDocument(title: "Panel") {
    PanelPage()
}
```

one walk renders a typed body: `ViewNode.render(into:harvesting:)` writes the
bytes and fills a `DocumentManifest` with what it wrote — `styles` (deduped by
token, first-seen cascade order), `compiledStyles` (one `CompiledStyleSheet`
built once at the end of the walk), `islands` (`IslandDescriptor` values,
first-seen mount order) and the `usesIcons` / `usesDesignSystem` flags. nothing
downstream re-reads the rendered bytes. a pre-rendered body has no walk, so it
has no manifest and is passed through verbatim.

`StyleCompiler.compile(_:layer:)` is pure and synchronous: it dedupes by
`StyleToken`, keeps first-seen order, emits the layer order statement and one
`@layer host` block, and returns `CompiledStyleSheet.empty` when the input
names no rule. `CascadeLayer` cases are `.webui`, `.utilities`
(`webui.utilities`) and `.host`; `CascadeLayer.orderStatement` is
`@layer webui, webui.utilities, host;`.

a typed head is a list of `HeadItem` (`HeadContent.Node`), and `head:` has **no
default** on that initializer so it never competes with the string door:

```swift
let head: [HeadItem] = HeadContent.charset().nodes

HTMLDocument(title: "Panel", body: { PanelPage() }, head: head)
```

`islandMount` nodes record an `IslandDescriptor` (name, entry URL, capability
set, resize flag) instead of an html attribute scan, and `IslandDescriptor.assetURL(for:)`
is the engine's lazy-fetch path (`/__assets/webui-<name>.wasm`).

an island declares its style catalog through the `Styles` associated type:

```swift
struct Sparkline: Island {
    static let name = "sparkline"
    typealias Styles = SparklineStyle
    static func body(_ input: String, width: Int?) -> ViewNode { … }
}
```

`IslandView` reads `I.Styles.allStyles` once and wraps the mount node in a
`styleScope` catalog, so the host document ships every rule the artifact might
address.

## 8. what is deferred — do not migrate onto it yet

these were considered for 10.0 and are **not** in the shipped surface. a 9.x
spelling of each is still the correct one:

- **generic component ids.** `WebUITable<RowID>`, `WebUITabBar<ID>`,
  `WebUITree<ID>`, `WebUIMenu<ActionID>` and `TabView<ID>` are not generic. the
  conversion needs every call site on one commit (the call sites live in
  `WebUIBlocks`, `WebUISmokeTest`, `WebUIProbe` and `WebUITests`), so it is its
  own slice after the sweep. string ids on those components stay.
- **`[any View]` on six public component surfaces.** `WebUITable.rows`/`.footer`/
  `.rowDetails`, `WebUIPanel.actions`, `WebUIItem.actions`,
  `WebUICarousel.slides` and `WebUIMessageScroller.children` still take
  `[any View]`. (the primitive `Table.rows` is `[[ViewNode]]`, with an
  `[[any View]]` door that maps each cell to its node.) passing an array of
  views is still legal.
- **`event.targetID.split(separator: "-")`** in the smoke page and the showcase:
  removing it needs the generic menu above.
- **nine string-id `FragmentUpdate` calls** on gate-pinned ids. the wire leaf
  has no literal-token `DOMTarget` (tokens are opaque by construction), so typing
  them would renumber ids the smoke and browser gates address.
- **`.custom(name: "style", …)`** at the sites that carry it: the typed `.styled`
  door emits `prop: value;` (space and trailing semicolon) while those sites'
  pinned bytes are `prop:value`. converting moves served bytes for no
  behavioural gain.
- **`rawStyles` on the canva pages.** the canva pages were converted onto
  `.styled(...)` and their `.canva*` rules moved out of `rawStyles` — the last
  cross-target `rawStyles` use in the tree is gone. nothing to migrate; a canva
  page composes its region from `Style` catalogs like every other page.
- **`DocsLite.styles`** is deleted. it was a public empty `[String]` door with
  zero readers; it no longer exists, so do not adopt it.
- **at-rules** in a `Style` (`@keyframes`, `@font-face`). still inexpressible;
  they stay in the sheet or `rawStyles`. (media-only overrides *are* expressible
  now — a branch carries its own declaration list via
  `.scoped(_:declarations:)`, §2.4.)
- **`MultipartForm[FormField<UploadedFile>]`** (§5.3) — **landed in 11.0**, because
  `UploadedFile` conforms to `FormFieldValue` now. the typed subscript and
  `files(_:)` read an upload through the declaration the control rendered.

## 9. migration checklist

1. replace `rawStyles: ["…"]` page rules with `Style` values on a `StyleScope`
   and `.styled` / `.styleScope`; keep media-only overrides and at-rules in
   `rawStyles`.
2. replace `ClassName("sheet-token")` with `.sheetClass(SheetClass.…)` where the
   target can import `WebUIDesignSystem`, and with a file-local
   `enum …: CSSClass` where it cannot.
3. replace `"button button--ghost"` strings with `.buttonStyle(.ghost)` and
   `.controlSize(…)`.
4. replace paired id strings with one `DOMTarget` declaration, `.region`/
   `.anchor` on the element and `FragmentPatch` in the handler.
5. replace `name:`/`values["…"]` with `FormField`, `Input(field:)`,
   `Label(_:for:)` and `field.decode(values)`; keep `MultipartForm.file(_:)`
   for uploads.
6. move a hand-built csp string to `ContentSecurityPolicy` +
   `typedContentSecurityPolicy:`; keep extras/capabilities on the string door.
7. move a page body to the `@ViewBuilder body:` initializer and a typed head to
   `head: [HeadItem]`; read `DocumentManifest` instead of scanning bytes.
8. give an island a `typealias Styles = …` if it renders page-scoped rules.
9. run the browser gate: served bytes and interactive ids are pinned, and a
   class that loses its rule is a silent visual regression no compiler sees.
