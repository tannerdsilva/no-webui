# API Reference

## WebUI

### View Protocol

| Protocol | Requirement | Notes |
|---|---|---|
| `View` | `associatedtype Body: View = Never`, `var body: Body { get }`, `var viewNode: ViewNode { get }` | refines `BufferRendering` and `Sendable`. a view is one of two things: a **primitive** renders its own bytes (`render(into:)`) and has no body (`Body == Never`, `body` traps; the default `viewNode` bridges through one `rawRender` node, and an `ArenaBackedView` hands over its node directly); a **composition** returns another view from `body` and both `render(into:)` and `viewNode` forward to it. `viewNode` is a requirement, not an extension default — an opaque `some View` forwards only requirements, so a default would recurse into `body` |
| `BufferRendering` | `func render(into buffer: inout HTMLBuffer)` | the **sole requirement**: write these bytes into a shared render buffer. `markup: UnsafeMarkup` is the materializer: renders this value's bytes into an `UnsafeMarkup` the framework vouches for. `View` refines `BufferRendering`; `HTMLDocument` and `CSSStylesheet` conform `BufferRendering`; `WebUIDocument` is a `View` (so it reaches the same door) |
| `ViewModifier` | `func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer)` | the **sole requirement**: apply the modifier by writing into the render buffer — `buffer.mark`, contribute an attribute or register a handler, render the content, `settlePendingAttributes(from:)`. one implementation per modifier, and both doors are that behaviour |
| `ViewModifier` | `func apply(to html: String) -> String` | **derived extension in `ConcreteModifiers.swift`, not a requirement**: decorates already-finished html through the buffered door, so it agrees byte for byte with `injectAttributes(into:_:)` — the oracle `ModifierDecorateTests` checks it against. `ModifierContractPinTests` pins that only `IconSizeModifier` re-renders its content into a scratch buffer, and that `apply` is declared in exactly one place |
| `EmptyView` | `View` | renders nothing |

`HTMLBuffer` is the **low-level** render buffer: a `public` type whose public
surface is `init(capacity:)`, the `append`/`appendEscaped`/`appendBytes`/
`appendEscapedBytes` writers, the element writers (`beginElement`, `endOpenTag`,
`endElement`, `voidElement`), attribute writers (`addAttribute`,
`addAttributeValue`), `byteCount`, `hasPendingAttributes`, `bytes`, and
`finish()` (the rendered `String`); the modifier plumbing (`takePendingAttributes`,
`wrapSpan`) stays `package`, while `mark` and `settlePendingAttributes(from:)`
are public — a custom `ViewModifier` uses them, as the `ViewModifier` row above
shows.
it is the sink a custom view writes into from
`render(into:)`, not the way a page is composed: the typed element layer
(`Element`/`VoidElement`, see **Element authoring** below) is the authoring
path, and the primitives and design-system components render through it.
materializing a value is `value.markup.html` — the 1.x string-returning spelling
was deleted (no extension default exists). a custom view conforms by
implementing `render(into:)` (or by composing through `body`). see
`Documentation/MIGRATION_2_0.md` for the 2.0 flip.

the region-observation doors (`beginRegion(_:) -> Int`, `endRegion(_:from:)`,
`renderDigest -> RenderDigest`) are public on both builds, with one narrowing:
the host records each region's hash into the buffer's region store, while the
**embedded** build records no regions — `endRegion` keeps only the mark
precondition (`precondition(mark >= 0 && mark <= storage.count)`) and
`renderDigest` is `RenderDigest(regions: [:])`. no island reads a digest, so the
embedded no-op changes no rendered bytes. (`Documentation/ISLANDS.md` §9.)

### ViewBuilder

`@ViewBuilder` is the framework's one result builder, and its product is one
`ViewNode` — no matter how many children, branches or iterations the block
holds. the attribute lives on the parameter, so a call site never names it.
`ElementBuilder` was the deprecated alias for this builder; it was removed in
12.0 (`Documentation/MIGRATION_12_0.md` §6).

```swift,illustrative="type-signature excerpt — ViewBuilder declaration"
@resultBuilder
public enum ViewBuilder {
    public static func buildBlock(_ parts: ViewNode...) -> ViewNode
    public static func buildExpression<V: View>(_ view: V) -> ViewNode
    public static func buildExpression(_ node: ViewNode) -> ViewNode
    public static func buildExpression(_ nodes: [ViewNode]) -> ViewNode
    public static func buildExpression<V: View>(_ views: [V]) -> ViewNode
    public static func buildExpression(_ views: [any View]) -> ViewNode
    public static func buildOptional(_ node: ViewNode?) -> ViewNode
    public static func buildEither(first: ViewNode) -> ViewNode
    public static func buildEither(second: ViewNode) -> ViewNode
    public static func buildLimitedAvailability(_ node: ViewNode) -> ViewNode
    public static func buildArray(_ parts: [ViewNode]) -> ViewNode
}
```

a block is a group of nodes; `if` without `else` is an empty-scoped node; a `for`
loop is one group, one part per iteration. `[any View]` is still a legal
expression, so a caller who holds a runtime-heterogeneous list passes it as
itself — erasure is the caller's choice, made by holding the array, not a
builder product.

### ViewNode and the flat arena

```swift,illustrative="type-signature excerpt — ViewNode layout"
public protocol ArenaBackedView: View {
    var viewNode: ViewNode { get }     // this view's whole subtree, flat
}

public struct ViewNode: ArenaBackedView, Identified {
    public static let empty: ViewNode
    public var isEmpty: Bool
    public var stableID: String?
    public var viewNode: ViewNode     // itself

    public static func payload(_ value: some Sendable) -> ViewNode
    public static func tree<T>(root: T,
                               children: (T) -> [T],
                               wrap: (T, [ViewNode]) -> ViewNode) -> ViewNode
    public func payloads<T: Sendable>(_ type: T.Type) -> [T]
    public func render(into buffer: inout HTMLBuffer)
}
```

a `ViewNode` is **24 B in two stored properties**: a reference to a chunk of
arena nodes, and the `stableID` an `Identified` view asked to keep. copying one
shares its chunk; every settling door (`adding`) rewrites the chunk it touches
into a new one, so a derived node never changes the bytes an earlier node
renders.

`ViewNode.tree` builds a recursive domain value without recursing: `children` is
asked once per value when its frame is pushed, `wrap` once per value after its
children finished, receiving them in `children` order. the walk keeps one frame
per open level on the heap, so a 50,000-deep domain builds wherever a
50,000-deep render does. `payload(_:)` carries a value that renders no bytes
(a chart's marks) in render order; `payloads(_:)` walks a subtree for it.

the arena's structural promises — 24 B nodes, 200,000-deep build/render/teardown
on a 512 KB `Task.detached`, 100 chained modifiers at depth one — are measured
by `Tests/WebUITests/ArenaDepthTests.swift`, not asserted here. see
`Documentation/ARCHITECTURE.md` → **the flat render arena** for the mechanism,
and `Documentation/MIGRATION_5_0.md` for the consumer-side migration.

### Primitives

| Type | Initializer | Notes |
|---|---|---|
| `Text(_ content: String)` | escaped | plain text, html-escaped |
| `Raw(_ content: String)` | unescaped | escape hatch — content goes through verbatim |
| `Element` / `VoidElement` | `_ tag: Tag, class:id:content:` or `_ tag: Tag, _ attributes: [ElementAttribute]` | the typed element layer — see **Element authoring** below; `VoidElement` is the nine void tags, no closing tag, no children |
| `Div` / `Span` | `id:class:content:` | content containers, `@ViewBuilder` → `ViewNode` |
| `Button(_ label:, id:class:type:disabled:name:)` | escaped label | `ButtonType` = `.submit/.button/.reset` |
| `Input(id:name:placeholder:type:value:disabled:required:attributes:)` | escaped | `InputType` — 22 html input types |
| `Image(src:alt:class:loading:decoding:)` | sanitized src | `ImageLoading`/`ImageDecoding` enums |
| `Link(_ text:, href:class:target:rel:)` | sanitized href | `LinkTarget` enum, `LinkRel` option set |
| `Heading(_ text:, level:class:)` | escaped | `HeadingLevel` = `.h1`…`.h6` |
| `Paragraph`, `Label`, `TextArea`, `Select`, `Table`, `Form` | escaped | `SelectOption.value/label`; `Select(id:name:options:selected:class:ariaLabel:noRestore:onChange:)` takes `ariaLabel:` (emitted as `aria-label="…"` on the `<select>`) beside `noRestore:` and the value closure, with typed `Select(field:options:…)` and `Select(id: some DOMTarget, …)` doors |
| `ForEach` | `_ data: S, @ViewBuilder content: (S.Element) -> ViewNode` | renders each element of any `Sequence` (`Array`, `Range`, `Dictionary`, `ArraySlice`, `enumerated()`), one flat node per element with no wrapper; the body is non-escaping. non-generic, so the loop is actor-safe |
| `Group` | — | renders children without a wrapper; its node *is* its content's node, so nesting costs no depth |
| `WebUIIcon(_ name:, size:, title:)` | escaped title | inline svg from the generated `IconName` catalog; `currentColor` |
| `WebUIIconCustom(name:body:size:title:)` | sanitized body | caller-supplied svg geometry (see the WebUIIcon section) |
| `LabeledField(_ label:, labelClass:, class:, stacked:, file:line:column:, content:)` / `LabeledField(_ label:, field:, labelClass:, class:, stacked:, content:)` | escaped label | pairs the label's `for=` with the control id the closure receives (or the typed field's declaration-site id). `stacked: true` (default) wraps the pair in the sheet's `div.field`; `stacked: false` keeps the flat siblings. `class:` names the wrapper's own class list — it lands after the literal `.field` (`class="field row"`), and on a flat pair it wraps the siblings in a bare `div` carrying only that class |

every attribute parameter (`id`, `class`, `name`, `for`, `data-status`,
`Form.method`, …) is html-escaped before emission. url-valued parameters
(`Link.href`, `Image.src`, `Form.action`) pass through `sanitizeURL` first.

### LabelStyle

`Label` renders through `LabelStyle`, which is structural rather than a sheet
class: the style decides which halves render (the `leading` glyph and the
title), because no sheet token hides a child.

| Type | Description |
|---|---|
| `LabelStyle` | protocol (`Sendable`): `showsIcon: Bool`, `showsTitle: Bool` |
| `TitleAndIconLabelStyle` / `.titleAndIcon` | both the leading glyph and the title (the default) |
| `TitleOnlyLabelStyle` / `.titleOnly` | the title alone |
| `IconOnlyLabelStyle` / `.iconOnly` | the glyph alone |
| `Label.labelStyle(_ style: some LabelStyle) -> ViewNode` | applies the style structurally — builds the span holding the glyph and title, or returns whichever half the style keeps (`Text(text)` for title-only, the glyph node for icon-only, `.empty` when neither renders) |

`Label(_:systemImage:)` seeds the leading glyph from the generated `IconName`
catalog (`Label("Saved", systemImage: .check)`).

### Element authoring

`Element` and `VoidElement` are the general authoring path for an html element
no primitive or component covers. both take a `Tag` and a typed
`[ElementAttribute]` bag, and both render through the one attribute serializer
(`ARCHITECTURE.md`, "Element and the one attribute serializer"). a page composes
them directly; `HTMLBuffer` is the lower-level sink a custom view writes into.

#### `Tag` — an open, validated vocabulary

| door | example | rule |
|---|---|---|
| static token | `Tag.td`, `Tag.details`, `Tag.summary` | one per element in the 97-token catalog; leading-dot inference works at a call site (`Element(.td)`) |
| validated name | `Tag("details")` | the name must be a catalog token or a well-formed custom-element name; an invalid name traps (`precondition`) instead of returning nil |
| custom element | `Tag.custom("my-widget")` | the audited door: a hyphen, a lowercase first scalar, only `a-z`, `0-9`, `-`, `.`, `_`, never ending on `-`, `.`, `_` |
| protocol door | `Tag(rawValue: "div")` | delegates to `Tag("div")`; an invalid raw value traps |

`Tag.all` is the catalog (97 tokens, sorted), `Tag.contentElements` the same
names as a `Set<String>`, and `Tag.voidNames` the nine void names
(`area br col hr img input source track wbr`). `Tag.isVoid` answers whether a
tag has no closing tag and no children.

the 97 tokens:

```
address article aside footer header hgroup main nav section
blockquote dd div dl dt figcaption figure hr li menu ol p pre search ul
a abbr b bdi bdo br cite code data dfn em i kbd mark q rp rt ruby s samp
small span strong sub sup time u var wbr
del ins
area audio canvas img map picture source track video
caption col colgroup table tbody td tfoot th thead tr
button datalist fieldset form input label legend meter optgroup option
output progress select textarea
details dialog summary
h1 h2 h3 h4 h5 h6
```

excluded on purpose: document-level tags (`html`, `head`, `body`, `title`,
`meta`, `link`, `base`, `script`, `style`, `noscript`) belong to
`HTMLDocument`; scripting/embedding tags (`iframe`, `object`, `embed`, `param`,
`template`, `slot`) need `TrustedMarkup`; `svg` is a different namespace and
stays on the icon/trusted path.

#### `ElementAttribute` — the typed attribute bag

`ElementAttribute` has 53 cases: 37 carry the string/behavior vocabulary, 14 are the typed doors, and two are the audited doors (`.custom`, `.unsafeCustom`):

| group | cases |
|---|---|
| identity | `.id(String)`, `.class(ClassName)`, `.title(String)` |
| links and media | `.href(String)`, `.src(String)`, `.alt(String)`, `.rel(String)`, `.target(String)`, `.loading(String)` |
| form and label | `.type(String)`, `.name(String)`, `.value(String)`, `.placeholder(String)`, `.accept(String)`, `.rows(Int)`, `.min(String)`, `.max(String)`, `.step(String)`, `.maxlength(Int)`, `.inputmode(String)`, `.autocomplete(String)`, `.spellcheck(Bool)`, `.tabindex(Int)`, `.draggable(Bool)`, `.for(String)` |
| table | `.colspan(Int)`, `.rowspan(Int)`, `.scope(TableScope)` |
| aria and language | `.role(AriaRole)`, `.aria([Aria])`, `.lang(String)`, `.dir(Directionality)` |
| presence | `.flag(PresenceAttribute)` — emitted bare, no `=` |
| data and wiring | `.data(name: String, value: String)`, `.wire(Wire)` |
| behaviors | `.behavior(name: String, value: String)` — the behavior vocabulary's entry; build it through `.behavior(_:)` / `.attribute(_:)`, never by hand |
| inline style | `.style(CSSProperty, String)` — one inline declaration, the deliberate single-declaration door. host-only (`#if !hasFeature(Embedded)` — the embedded build has no `.style` case); its embedded-visible twin is the factory `ElementAttribute.inlineStyle(_ property: CSSProperty, _ length: CSSLength)` / `inlineStyle(_ pairs: [(CSSProperty, CSSLength)])`, which spells `<property>: <value>;` declarations through `.custom(name: "style", value:)` |
| typed identity | `.idToken(IDToken)`, `.scopedID(ElementID)`, `.forToken(IDToken)`, `.scopedFor(ElementID)`, `.scopedBehavior(name: String, local: ElementID)`, `.anchorID(String)`, `.testHook(String)` — no existential in the bag; the spelling derives at the render door |
| typed style | `.styled(Style)` — the class token, nothing inline; `.sheetClass(String)` — a sheet-declared class, stored resolved; `.styleToken(StyleToken)`; `.staticClass(StaticString)`; `.staticSheetClass(StaticString)` |
| typed control | `.inputType(InputKind)` — a `<input>`'s `type=`; `.buttonType(Button.ButtonType)` — a `<button>`'s |
| audited doors | `.custom(name: String, value: String)`, `.unsafeCustom(name: String, value: String)` |

the rules the cases share:

- `.styled` keeps the whole `Style`, not just its class string: the class token is
  the selector and the declarations are the rule, and a string spelling would
  throw the declarations away. `.sheetClass` stores the resolved spelling
  (`some SheetClassToken` is a factory parameter only), because a bag that rides
  an arena node carries no existential box.
- `.inputType(.textarea)` traps: `textarea` names an element, not a `type=`
  token. `.buttonType` takes `Button.ButtonType`, the vocabulary `Button`
  already declares.

- `.styled` keeps the whole rule: the class token is the selector and the
  declarations are the class body; the inline `.style` case (below) is the one
  deliberate single-declaration door.
- `.href`/`.src` pass `sanitizeURL` first and are escaped after; a rejected url
  contributes **no attribute at all** (an empty `href` would navigate to the
  current page, a different intent).
- `.flag` emits the bare name: `.flag(.open)` → `open`, never `open=""`.
- `.aria([Aria])` expands to its `aria-*` attributes; `.wire(Wire)` expands to
  `data-component-id` + `data-event`.
- `.data(name:value:)` composes its own `data-` prefix, so a data payload does
  not need `.custom`.
- `.behavior(name:value:)` is how a `Behavior` reaches markup: `name` is the
  behavior's `AttributeRepresentable.name` constant and `value` its `value`. an
  empty value is the bare form (`data-dismiss`, never `data-dismiss=""`), a
  non-empty one is quoted and escaped once by `parsed()`. the case is public —
  the second caller-supplied key after `.custom` — so it gets the same name
  grammar and the same key escaping.
- `.custom(name:value:)` is the door outside the vocabulary. its name must match
  `[a-zA-Z_:][-a-zA-Z0-9_:.]*` (an invalid name traps) and is escaped too; the
  value escapes at the same door. use it only for an attribute the vocabulary
  does not name — its call sites are counted as the audited census.
- `.unsafeCustom(name:value:)` is the second audited door, for a key that may be
  caller-derived: the *name* is held to the same grammar and **refused** (no
  attribute at all) rather than trapped, because escaping a value cannot stop a
  key containing a space from splitting the tag into a live second attribute.

two factories build the behavior cases:

| factory | takes | why two |
|---|---|---|
| `.behavior(_ behavior: some Behavior)` | a `Behavior` | the common door: `.behavior(DismissStack())`, `.behavior(FocusReturn(id: "btn"))` |
| `.attribute(_ attribute: some AttributeRepresentable)` | any `AttributeRepresentable` | a value that is not a behavior — `UploadDestination`, `UploadNameTemplate` — but still owns one attribute name |

two embedded-visible factories spell typed inline declarations: `ElementAttribute.inlineStyle(_ property: CSSProperty, _ length: CSSLength)` emits `style="<property>: <length>;"`, and `inlineStyle(_ pairs: [(CSSProperty, CSSLength)])` joins several in the order given, one space apart, in one `style` attribute. both route through `.custom(name: "style", value:)`, so one compiles in an island build and an uncalled call dead-strips.

`AttributeRepresentable.attributeText` and `Behavior.attributeText` (the
leading-space string form these factories replace) are **deprecated in 5.0.0
and removed in 6.0.0**. both bodies are now the package-internal
`serializedAttribute`, which is the same computation, so moving a caller onto
`.behavior(_:)` / `.attribute(_:)` / a flat modifier below is byte-identical.

#### `Element` and `VoidElement`

```swift,illustrative="type-signature excerpt — Element and VoidElement declarations"
public struct Element: ArenaBackedView {
    public let tag: Tag
    public let attributes: [ElementAttribute]
    public let control: ControlBinding?
    public let content: ViewNode

    public init(_ tag: Tag, class: ClassName? = nil, id: String? = nil,
                control: ControlBinding? = nil,
                @ViewBuilder content: () -> ViewNode)
    public init(_ tag: Tag, _ attributes: [ElementAttribute] = [],
                control: ControlBinding? = nil,
                @ViewBuilder content: () -> ViewNode = { .empty })
}

public struct VoidElement: ArenaBackedView {
    public let tag: Tag
    public let attributes: [ElementAttribute]
    public let control: ControlBinding?

    public init(_ tag: Tag, _ attributes: [ElementAttribute] = [], control: ControlBinding? = nil)
}
```

- `Element` refuses a void tag and `VoidElement` refuses a content tag; both are
  preconditions, so the two shapes cannot be confused silently.
- the convenience door (`class:`/`id:`) builds the bag in the pre-4.0 byte
  order — `id` first, then `class` — so every existing call site keeps its
  bytes. the parameter list reads `class:` then `id:`; the bag is `id` then
  `class`.
- `control:` binds one interaction to the element. it is recorded on the arena
  node, not wired at construction: the render walk resolves it against the pass
  in force — an unnamed binding mints an id and registers its handler inside a
  `RenderContext`, a binding with an explicit id registers under it and emits
  its pair on **every** render (inside a pass or not) — and folds
  `data-component-id`/`data-event` into the same open tag through the one
  serializer. outside a pass an unnamed binding contributes no attributes and
  logs one warning rather than minting an id the router does not know.
- the bag door emits in the caller's order.
- attribute order: the base bag order, then modifier contributions appended.
  `class`/`style` merge into their first occurrence; a duplicate
  non-class/style key inside the bag keeps its first value. a modifier's
  non-class/style key replaces the base value in place (the newer intent wins);
  a key the base bag does not have appends after it.
- every value is escaped at `parsed()`; `serializeAttr` re-emits it verbatim
  with one leading space. one serializer serves the typed bag, the primitives
  and the buffer's modifier contributions.
- children take `@ViewBuilder`, so every child — including a `for` loop's
  group and a caller's `[any View]` — becomes one node in the element's chunk.

```swift,body
// a table cell with a span
Element(.td, [.colspan(5)]) { Text("x") }
// <td colspan="5">x</td>

// a disclosure
Element(.details, [.flag(.open)]) {
    Element(.summary) { Text("s") }
}
// <details open><summary>s</summary></details>

// a void element: no closing tag, no children
VoidElement(.img, [.src("/a.png"), .alt("a")])
// <img src="/a.png" alt="a">

// a label bound to a control
Element(.label, [.for("x")]) { Text("Name") }
// <label for="x">Name</label>

// a link wrapping a span
Element(.a, [.href("/x"), .class("y")]) {
    Element(.span) { Text("x") }
}
// <a href="/x" class="y"><span>x</span></a>

// a button with builder content and routing
Element(.button, [.type("button"), .wire(Wire(ComponentID(seed: "save"), on: .click))]) {
    Text("Save")
}
// <button type="button" data-component-id="save" data-event="click">Save</button>

// the audited door
Element(.div, [.custom(name: "data-x", value: "1")]) { Text("x") }
// <div data-x="1">x</div>
```

`Link` keeps its unsafe-href fallback: a rejected href renders the text alone,
never an `<a>` with no href.

### Forms

`Form(action:method:id:class:csrfToken:content:)` renders a `<form>`. `method` is a
typed `FormMethod` — `.get`, `.post`, `.dialog` — defaulting to `.post`. the
raw-string spelling (`method: "post"`) is still accepted and still emits verbatim.

**the default does not work against `WebUIServer`.** the shipped server answers `GET`
only; every other method gets a `405` whose body points here. a
`<form method="post">` is correct only when the page runs the js runtime *and* the
form has an `.onSubmit` handler — the engine then intercepts the submit and sends an
event over the websocket instead of letting the browser post. with no render context
there is nothing to intercept, and the browser posts for real.

the framework warns **once per process** when it renders a `method="post"` form with no
render context, naming this section.

| you want | write |
|---|---|
| a live, server-handled form | `Form(action: "/save") { … }.onSubmit { … }`, served through `WebUIServer` |
| an ordinary navigation | `Form(action: "/search", method: .get) { … }` |
| a dialog closer | `Form(method: .dialog) { … }` inside a `<dialog>` |

real `POST` — bodies, uploads, redirect-after-post — lands in **W3**
(`CHANGELOG.md`). until then, `GET` plus websocket events is the supported path.

`csrfToken:` emits a hidden `_csrf` input; see **CSRF Protection** below.

10.0 adds the typed form doors on top of this: `FormField`/`FormFieldValue`,
`Input(field:)`, `Label(_:for:)` and `Form(to:method:encoding:csrfToken:content:)`
post to a `RoutePath` under a `FormEncoding`; 11.0 adds `LabeledField`,
`FormField.obfuscated(_:)` and the typed multipart file subscript. see **Typed
forms** under *the compile-time surface* below.

### Headless primitives

the semantic primitives (`Sources/WebUI/Headless/`, plus `Details` in
`Primitives.swift`) carry behaviour and aria, never appearance. every one of them
renders **zero classes** by default: the unclassed shape is a working control,
and a design system layers on top by passing its own `ClassName`s (or by
wrapping the primitive). all of them are non-generic `ArenaBackedView`s whose
`content` is `@ViewBuilder () -> ViewNode`, so they compose in a `ViewNode`
tree with no generic argument.

- **`Details`** — `Details(open: Bool = false, preserveOpen: Bool = false, attributes: [ElementAttribute] = [], summaryAttributes: [ElementAttribute] = [], summary: @ViewBuilder () -> ViewNode, content: @ViewBuilder () -> ViewNode)`. a native `<details>`/`<summary>`; `attributes` is the caller-ordered root bag (class, id, …) and `summaryAttributes` the summary's. `preserveOpen: true` emits `data-preserve-open`, the marker the engine uses to restore the reader's open state across a patch (meaningful only with an id).
- **`Dialog`** — `Dialog(id: String = "modal-overlay", titleID: String, overlayClass: ClassName? = nil, cardClass: ClassName? = nil, initialFocusID: String? = nil, content: …)`. an overlay `div` holding a card that carries `role="dialog"`, `aria-modal="true"` and `aria-labelledby="<titleID>"`; `initialFocusID` adds `data-focus-into`, the focus marker (the a11y-ext shard resolves it). the caller renders its own title (with that id) inside `content`. **it is markup-only**: the hand-rolled `.modal-overlay` trap (escape, focus containment, focus return) retired with the a11y core block, so an `overlayClass` naming `modal-overlay` logs one unconditional warning from `Dialog.init`. for a real modal use `WebUILightbox(…, modal: true)` or a native `<dialog data-dialog>` (the dialog bridge promotes it with `showModal()` and maps escape/backdrop/close onto one declared event); render it only while your state says open. the design-system card family also works directly as a native modal dialog: `<dialog class="modal">` — the sheet's `.modal[open], .modal:modal` rule centres the open dialog (`position: fixed; inset: 0; margin: auto`) and `.modal::backdrop` paints the scrim, so no host CSS is needed.
- **`Popover`** — `Popover(id: String? = nil, class: ClassName? = nil, openSerial: Int?, focusReturn: String? = nil, content: …)`. a native popover panel root: `<div popover …>` with the bare `data-popover` server-open marker while `openSerial` is non-nil (`nil` = closed, the browser hides the panel). the browser owns the top layer, light dismiss and Escape; the boot bridge calls `showPopover()` on the marker and `hidePopover()` when it leaves the markup, and a trigger elsewhere opens it with `popovertarget="<root-id>"`. `focusReturn` adds `data-focus-return`; `placement`/`anchorID` add `data-anchor`/`data-anchor-to`. no `data-open`, no dismiss marker. two server-open `auto` popovers light-dismiss each other — the native `popover` default is `auto`, so showing a second panel hides the first; a panel that must stay open beside another names `popover="manual"`.
- **`Menu`** — `Menu(id: String? = nil, class: ClassName? = nil, openSerial: Int? = nil, roving: Bool = true, content: …)`. the container a menu's items live in: `role="menu"` and — unless `roving: false` — `data-roving`, which leaves one tab stop for the whole group. with a serial the root is a native popover panel (`popover` + the bare `data-popover` server-open marker); with `nil` it is the static container a page renders in place (no `popover`, no marker). no `data-open`, no dismiss marker. the item door (`items: [MenuItem<ActionID>]`) renders `MenuItem.submenuItems` **fail-closed**: no nested panel ships (the cascade lived in the deleted anchor shard; the submenu door is the wasm client's, WA-17/WA-18), the row renders plain (no chevron class unless `submenu: true`, and no `aria-haspopup` pair), the nested rows stay out of the tree and the routing table, and `Menu` logs one unconditional warning naming the root. `cursor: true` emits nothing — the `data-anchor-cursor` marker had no reader and no sheet rule. `placement:` is overlay-only: `Menu(items:placement:)` appends `data-anchor` to the root whether or not `openSerial` is set, so with `openSerial: nil` the attribute lands on a plain `div` and is inert in the anchor bridge's css mode — a placed menu needs `openSerial` (the open panel is the native popover).
- **`Toggle`** — `Toggle(id: String? = nil, isOn: Bool, value: String? = nil, ariaLabel: String? = nil, disabled: Bool = false, labelClass: ClassName? = nil, trackClass: ClassName? = nil, knobClass: ClassName? = nil, inputClass: ClassName? = nil, noRestore: Bool = true, caption: ViewNode = .empty, captionLeading: Bool = false, control: ControlBinding? = nil, onChange: (@Sendable (Bool) async throws -> Void)? = nil).toggleStyle(.switch)`. the headless switch door: a `<label>` wrapping `<input type="checkbox">` plus a track/knob pair. the input carries `data-no-restore` by default (a patch must not put the reader's pre-patch state back over the state the round trip just delivered), and `onChange` receives the event's `checked` as a `Bool`, never the control's `value` string. `Switch` — the standalone type that carried this shape — was removed in 12.0; `Toggle` with `.toggleStyle(.switch)` is the sole canonical switch (`Documentation/MIGRATION_12_0.md` §4).
- **`DrawerToggleButton`** — `DrawerToggleButton(_ label: String, id: String? = nil, target: String, ariaLabel: String, expanded: Bool = false, class: ClassName? = nil, onOpen: OutcomeHandler? = nil)`. the drawer toggle, two doors: with `onOpen: nil` it is the **native invoker** — `type="button"`, `commandfor="<target>"`, `command="show-modal"`, `aria-expanded`, `aria-label` (plus `aria-controls` on the typed doors) — paired with an always-rendered `Drawer` (the WA-10 bridge treats a dialog a `[commandfor]` control names as command-managed: it stays closed until the invoker is clicked, a server-set `open` still promotes; focus return on close is the browser's and differs by engine — chromium returns focus to the `commandfor` invoker on Escape/close, webkit 26.5 closes the dialog but leaves focus on `body`, measured); with `onOpen:` it is the **server open door** (symmetric with `Drawer(onDismiss:)`) — a wired click (`data-component-id` + `data-event="click"`, `aria-expanded`, `aria-label`), and the page renders the `Drawer` only while its state says open (`if state.drawerOpen { Drawer(…) }`). `aria-expanded="false"` is spelled, never omitted. the retired `data-drawer-toggle` marker ships no longer.
- **`DrawerScrim`** — `DrawerScrim(id: String? = nil, target: String, class: ClassName? = nil)`. kept for source compatibility: it renders `id`, `class` and `aria-hidden="true"` and carries no toggle marker — a modal `Drawer`'s scrim is the browser's `::backdrop`.
- **`UploadZone`** — `UploadZone(id: String? = nil, class: ClassName? = nil, destination: UploadDestination, route: String, nameTemplate: UploadNameTemplate? = nil, onComplete: (@Sendable (UploadedFile) async throws -> Void)? = nil, content: …)`. a `role="button"` `div` with `tabindex="0"` and the hidden `input[type=file]` the engine's picker looks up. it owns `data-upload-into="<destination>"`, `data-upload-to="<route>"` and, when a template is passed, `data-upload-name-template`. `onComplete` fires on the engine's `upload-complete`.
- **`UploadedFile`** — `UploadedFile(name: String, path: String, bytes: Int, sha256: String? = nil)`. the receipt an `UploadZone` reports: the file's name, the landed path the route composed, the route's own byte count, and `sha256` — the receipt's hex digest when the engine echoed one (`nil` when the frame carried none).

`DisclosureGroup` (design system) is the worked example of layering: it renders
through `Details` with its class vocabulary and no behaviour of its own.

### Layouts

all twelve layouts are non-generic: `content` is `@ViewBuilder () -> ViewNode`.

| Type | Initializer | Output |
|---|---|---|
| `VStack` / `HStack` | `alignment:spacing:content:` — `spacing: Space` (default `2`) or `spacing: CSSLength`; `HStack` also takes `wraps: Bool = false` | `.vstack/.hstack align-X w-…` divs; `VStack` defaults to `alignment: .stretch` (`vstack align-stretch`, a block child fills the column; `.leading`/`.center`/`.trailing` are the explicit opt-ins); `HStack(wraps: true)` appends `flex-wrap`. the gap is a harvested `.w-…{gap:…}` rule, nothing inline |
| `ZStack` | `alignment:verticalAlignment:content:` | `.zstack` grid overlay — children overlap via `.zstack > *` (shipped in `LayoutStyles.complete`) |
| `Spacer(minSize:)` | — | `flex:1` div |
| `ScrollView` | — | `.scrollview` div |
| `Grid(columns:spacing:content:)` | `GridColumns` | inline `display:grid` |

`GridColumns` cases:

| Case | Emits |
|---|---|
| `.fixed(n)` | `repeat(n, minmax(0, 1fr))` — grid-safe equal tracks |
| `.fraction(n)` | `repeat(n, 1fr)` |
| `.minmax(a, b)` | `repeat(auto-fill, minmax(a, b))` |
| `.autoFill(n)` | `repeat(auto-fill, minmax(npx, 1fr))` — n is the minimum track size in px |
| `.autoFit(n)` | `repeat(auto-fit, minmax(npx, 1fr))` — n is the minimum track size in px |
| `.custom(String)` | passthrough |

### Modifiers

every method here is an extension on `View` and returns **`ViewNode`** — a chain
is a value, not a wrapper type. 42 pure-attribute doors settle their
contribution onto the node's first element with `ViewNode.adding`, so a
`padding` and a `font` and a `class` on one element stay one element at depth
one; the render-time doors — event, control, optimistic and icon-size — keep
their `ViewModifier` and cost one `.rawRender` node each. `ControlBinding` is
the value a render-time door carries (component id or `nil`, event, handler).
a behaviour is no longer a render-time door: `.behavior(_:)` and the flat
behaviour modifiers below append a typed `ElementAttribute` at depth one, the
same way a `padding` does.

the 10.0 doors fold a declaration into a harvested rule instead of writing
`style=`: `.styled(_:)` (one `Style`), `.styleScope(_:)` (a catalog),
`.sheetClass(_:)` (a sheet-declared class), `.controlSize(_:)`, `.region(_:)`,
`.anchor(_:)` and `.dynamicStyle(_:_:)` (the one deliberate inline door). see
**the 10.0 compile-time surface** below for the whole vocabulary.

| Method | Effect |
|---|---|
| `.font(_ style: TextStyle)` | the sheet's `--font-size-*` step (`.largeTitle`, `.title`, `.body`, …) as a harvested rule |
| `.font(_ style: TextStyle, weight: FontWeightToken)` | the step and its weight in one rule |
| `.fontWeight(_ weight: FontWeight)` | `font-weight` as a harvested rule |
| `.textAlign(_ alignment:)` | `style="text-align:..."` — accepts `TextAlignment` or `String` |
| `.foregroundStyle(_ token: ColorToken)` | `color: var(--color-...)` as a harvested rule |
| `.background(_ token: ColorToken)` | `background-color: var(--color-...)` as a harvested rule |
| `.padding(_ space: Space)` | `padding: var(--space-N)` as a harvested rule — a numeric step, never a pixel |
| `.padding(_ edge: Edge, _ space: Space = 4)` | one edge's padding |
| `.padding(_ axis: SpacingAxis, _ space: Space = 4)` | one axis's padding |
| `.frame(width:height:minWidth:maxWidth:minHeight:maxHeight:alignment:)` | inline size declarations, all `CSSLength?`; `alignment` is emitted only when it is not `.center` |
| `.width(_ length: CSSLength)` | `style="width:<length>"` — typed: `.px(300)`, `.percent(100)`, `.rem(2)`, `.var(...)`, `.custom("100vh")` |
| `.height(_ length: CSSLength)` | `style="height:<length>"` |
| `.cornerRadius(_ token: RadiusToken)` | `border-radius: var(--radius-...)` as a harvested rule |
| `.border(_ token: ColorToken, width: Int = 1)` | `border: <width>px solid var(--color-...)` as a harvested rule |
| `.style(_ property: CSSProperty, _ length: CSSLength)` | `style="<property>:<length>"` — one declaration whose value is a typed length. host-only (`#if !hasFeature(Embedded)` — not available in an island build) |
| `.styled(_ style: Style)` | the whole `Style` as one harvested class rule (the 10.0 door) |
| `.class(_ name: String)` | `class="..."` — **replaces** classes the view already emits (the later value wins in the attribute merge; `.class` on a `VStack`/`WebUICard` drops its `vstack`/`card__body` classes). wrap the view in `Div(class:)` to add one |
| `.disabled(_ condition: Bool = true)` | bare `disabled`; `false` returns the view unchanged. the same bytes as `.flag(.disabled, when:)` |
| `.hidden(_ condition: Bool = true)` | bare `hidden` — the html presence attribute, not `display:none` (that is `.showIf(_:)`) |
| `.readonly(_ condition: Bool = true)` | bare `readonly` — renders and submits, takes no edit |
| `.required(_ condition: Bool = true)` | bare `required` |
| `.checked(_ condition: Bool = true)` | bare `checked` — a checkbox's or radio's state |
| `.open(_ condition: Bool = true)` | bare `open` — `<details>`/`<dialog>` |
| `.ariaHidden(_ hidden: Bool = true)` | `aria-hidden="true"/"false"` — always carries a value, unlike the bare `hidden` |
| `.ariaExpanded(_ expanded: Bool)` | `aria-expanded="true"/"false"` — a disclosure's state |
| `.ariaCurrent(_ current: AriaCurrent, when condition: Bool = true)` | `aria-current="page"`/`"step"`/`"location"`/`"date"`/`"time"`/`"true"`, only when the condition holds |
| `.ariaLabel(_ label: String)` | `aria-label="<escaped>"` — the canonical one-attribute spelling (the same bytes as `.aria(.label(…))`), beside `.role(_ role: AriaRole)` and `.aria(_ attribute: Aria)` (one typed aria attribute, or a `[Aria]` list), all attached through the attribute merge |
| `.id(_ id: String)` | `id="..."` |
| `.attribute(_ key: String, _ value: String)` | emits `key="value"` on the root element (e.g. `data-prevent-enter="false"`); routes through `.custom`, so the name is checked against `[a-zA-Z_:][-a-zA-Z0-9_:.]*` and an invalid name traps |
| `.attributes(_ bag: [ElementAttribute])` | appends a whole typed bag in one COW pass (`ViewNode.adding(attributes:)`). an `.id` in the bag becomes `stableID` unless the root already names one — `mergeAttributes` ships the first occurrence, so the root's identity wins and the shadowed entry never moves it. an empty bag is the view itself: no copy, no wrapper |
| `.behavior(_ behavior: some Behavior)` | the behavior as its one typed attribute (`data-dismiss`, `data-follow="off"`, `data-focus-return="btn"`, …), bare when the value is empty. the same bytes as `[.behavior(…)]` in an `Element`/`VoidElement` bag |
| `.showIf(_ condition: Bool)` | `display:none` when false |
| `.onClick(id: String? = nil, perform:)` / `.onClick(id: String? = nil, outcome:)` | `data-component-id data-event="click"` — the `perform:` door takes a zero-arg `RefreshAction`, the `outcome:` door an `OutcomeHandler`; `id` defaults to the markup's `stableID`, else the render pass mints one |
| `.onChange(id: String? = nil, perform:)` / `.onInput(id: String? = nil, perform:)` | `data-component-id data-event="change"` / `"input"` — the value-carrying doors, handler receives the control's current `String`; the `outcome:` twins take an `OutcomeHandler` |
| `.onSubmit(id: String? = nil, perform:)` / `.onSubmit(id: String? = nil, outcome:)` | `data-component-id data-event="submit"` — `FormValues` in, the same outcome door |
| `.on(_ event: HTMLEvent, id: String? = nil, outcome:)` | one binding on any `HTMLEvent` (`HTMLEvent.custom("…")` for a non-vocabulary event); `.on(_ events: [HTMLEvent], …)` is the multi-event twin; `target:`/`token:`/`elementID:` overloads address by typed identity |
| `.onOptimisticClick(predict:perform:)` | click + `data-optimistic="{json prediction}"` — client patches before the round-trip, confirms on update, rolls back on timeout; `perform` is an `OutcomeHandler` (also `target:`/`token:`/`elementID:` overloads) |
| `.onDismiss(_ handler:)` | `Dismissible` views (`WebUIToast`, `WebUIBanner`, `WebUIAttachment`) — wires the close button as a routed component; handler receives `(ElementRef, EventData)` targeting the component's own root |
| `.control(id:on:perform:)` | a first-class stable-id control: emits `data-component-id`/`data-event` on **every** render — inside a `RenderContext` or not — and registers the `OutcomeHandler` only when a pass is present. the emission half is what a fragment re-rendered outside a pass needs (`.onClick(id:)` drops its pair there); `on:` defaults to `.click`; `control(target:on:perform:)`, `control(token:on:perform:)` and `control(elementID:on:perform:)` are the typed-identity doors |
| `.onTapGesture(perform:)` | touch/pen tap sugar for a `RefreshAction` |
| `.onSort(_:)` / `.onSelectAll(_:)` / `.onSelect(_:)` / `.onToggleExpand(_:)` | `WebUITable` typed handlers — self-wire each sort header / select-all / row-select / expand button as a routed component; receive typed payloads (`column`, `rowID`) + an `ElementRef` to the table root |
| `.onPageChange(_:)` / `.onRowsPerPageChange(_:)` | `WebUIPagination` typed handlers — prev/next/number buttons and the rows-per-page select are routed components; receive the computed page / parsed size + an `ElementRef` |
| `.chartStatic(_:)` / `.chartInteractive(_:)` / `.chartMarkHook(_:)` | `Chart` modifiers — `.chartStatic()` opts out of the island and renders only the server-side SVG figure; `.chartInteractive(false)` keeps the resizable island with static wiring (selection is on by default); `.chartMarkHook(_:)` names marks for a gate (`data-testid="<hook>-<label>"`, carried in the WUI1 v2 frame) |
| `.sheet(isPresented:content:)` / `.alert(_:isPresented:actions:message:)` | the server-rendered overlay pair (`.modal-overlay` + `.modal`) / alert panel; present exactly when the binding is true at render time |
| `.popover(isPresented:placement:content:)` | a native popover panel while the binding is true: the wrapped view's root carries `popovertarget` for the panel's minted id, and the panel is `<div class="popover" id popover data-popover>`. `placement: AnchorPlacement? = nil` adds `data-anchor` (the anchor bridge places the panel against the wrapped view, the same door `Popover(placement:)` takes); `nil` keeps the unanchored bytes with no placement attribute. the panel keeps `data-popover` while `isPresented` is true, so a native `popovertarget` click that hides it is re-shown by the next boot sync — closing for good is a state write that renders the binding false |

the string/int doors this table carried before 12.0 — `.font(size:weight:)`,
`.foregroundColor(_ color: String)`, `.backgroundColor(_ color: String)`,
`.padding(_ value: Int)`, `.cornerRadius(_ value: Int)`, the `.margin` family,
`.maxWidth`/`.minWidth`/`.minHeight` (both the `String` and `CSSLength`
overloads), `.display`, `.flex`, `.style(_ property: String, _ value: String)`,
`.border(_ border: String)`, `.classes` and `.addClass` — were removed in 12.0;
`Documentation/MIGRATION_12_0.md` §2 is the old-to-new mapping.

the 1.x handler-sugar family — `.onClick(_:)`, `.onSubmit(_:)`, `.onInput(_:)`,
`.onChange(_:)`, `.onFocus(_:)` … `.onMouseOut(_:)`, `.on(_:perform:)` and the
pointer/touch/drag/clipboard/wheel/scroll/misc/media deck — is **removed**
(6.0.0). the outcome-first doors in this table and in "the 5.0 control surface"
immediately below are the only registration path.

#### the 5.0 control surface

`RefreshAction` is the body of a 5.0 interactive control: nothing in, the page
re-renders out — `public typealias RefreshAction = @Sendable () async throws -> Void`.

| door | handler in | settles on the element |
|---|---|---|
| `.onClick(id:perform:)` / `.onClick(id:outcome:)` | `RefreshAction` / `OutcomeHandler` | one `ControlBinding`, `data-event="click"` |
| `.onChange(id:perform:)` / `.onInput(id:perform:)` | `@Sendable (String) async throws -> Void` | one value-carrying `ControlBinding` — the handler reads the control's current value |
| `.onSubmit(id:perform:)` | `@Sendable (FormValues) async throws -> Void` | one binding that hands the submitted field set to the handler |
| `.on(_:id:outcome:)` | `OutcomeHandler` | one binding on any `HTMLEvent` |

`id:` is `String? = nil` on every door: the binding routes under the caller's
id, else the id the markup already ships (`ViewNode.stableID`), else the render
pass mints one **at render time**. nothing mints at modifier-build time, so a
`Div(id: "btn") { … }.onClick { … }` needs no second spelling of `"btn"`.

`.control(id:on:perform:)` (and its `target:` / `token:` / `elementID:` twins)
folds one `ControlBinding` onto the view node's own render-arena element (the
flat arena in `Sources/WebUIWire/RenderArena.swift`) instead of wrapping the
content in a raw-render closure. the routed element is therefore the element
the view rendered — a `.styled(…)` chain ending in `.control(id:)` keeps its
rule harvestable and opens no raw-render site. the routing pair ships on every
render; the handler registers when a `RenderContext` is in force.

`Button` has four inits: a builder label with an inline `action:` (a
`RefreshAction`), a title with an `action:`, a title with no action (the
pre-5.0 submit spelling), and a builder label with no action. `routing:
ComponentID?` names the component the action routes under when the markup `id`
is not the identity the event should address; `nil` settles on `id`, else the
render pass mints.

the controls carry their own closure slots — one per tag, deliberately, because
a tag carries one `data-component-id`/`data-event` pair:

| control | closure | receives |
|---|---|---|
| `Input(onChange:)` | `@Sendable (String) -> Void` | the current value |
| `TextArea(onInput:)` | `@Sendable (String) -> Void` | the current value |
| `Select(onChange:)` | `@Sendable (String) -> Void` | the chosen value |
| `Form(onSubmit:)` | `@Sendable (FormValues) -> Void` | the submitted field set |

`FormValues` is the decoded urlencoded/multipart field set: `values["name"]`
(a string, or nil), `.string(_:)`, `.int(_:)`, `.bool(_:)`, `.all(_:)` for a
repeated key, and `.isEmpty`. `FieldID` is one identity for a field — its `id`,
its `name`, its stored-value key and its `#selector` — spelled `FieldID("cat-name")`
(no string-literal conformance); `Input(field:)`, `TextArea(field:)`,
`Select(field:)` and `Label(_:for:)` adopt it one token at a time.
`FormValues`' `FieldID` doors return non-optional values
(`values[field]` is `String`, `.bool(_:)` is `Bool`).

`DecodableAction` is an `Action` decodable from a frame's slots alone
(`init?(parts:)`; slot 0 is the verb by convention). the child emits its
identity with `.action(_:)` — one `data-action="family~verb~slots"` attribute,
registering nothing — and the container reads it:

| door | what it does |
|---|---|
| `.action(_ action: some DecodableAction)` | emits `data-action="<ActionKey.wireID>"`; the child registers nothing, so the click bubbles |
| `.onAction(A.self, id:on:outcome:)` | one container binding; decodes the event payload's `actionKey` into `A` and hands it to `@Sendable (A, EventData) async throws -> HandlerOutcome` |
| `.onAction(A.self, id:on:perform:)` | the same container, for a body answering `.refresh` |

a frame that does not decode — malformed, or another family's — answers with
`.fragments([])` and never reaches the handler.

**deprecated in 5.0.0, removed in 6.0.0:**

| removed door | replaced by | notes |
|---|---|---|
| the 1.x handler-sugar family (`.onClick(perform:)`, `.onSubmit(perform:)`, `.onInput(perform:)`, `.onChange(perform:)`, `.onFocus(perform:)`, `.onBlur(perform:)`, the key/mouse/focus spellings, the wave-4 deck, `.on(_:perform:)`) | the outcome-first doors above: `.onClick(id:perform:)`, `.onChange(id:perform:)`, `.on(_:id:outcome:)`, `.onAction(_:)`, or a `Button(action:)` | the fragment-only handler typealias `FragmentHandler` survives only for fallback storage and `register(fallback:for:)`; no control or component callback takes it |
| `controlAttributes(id:event:handler:)` and `controlAttributes(id:event:outcome:)` | `Element(_:control:)` (a `ControlBinding` on the element it belongs to), `.wire(_:)`, `.control(id:on:perform:)`, and the closure modifiers | in-package code calls `wiredControlAttributes(…)`, the byte-identical twin |
| `@Wired` / `@WireGroup` | render-time handlers: `.onClick(id:perform:)`, `.control(id:on:perform:)`, `.onAction(_:)` | **removed in 6.0.0** — the macros are gone; the render-time doors are the only registration path |

#### behaviour modifiers

one verb per behavior in `Documentation/BEHAVIOUR.md`, each returning `ViewNode`
with the typed attribute appended at depth one — no wrapper node, no string
splice, and the same bytes as the explicit `[.behavior(…)]` bag entry. a
presence behavior takes `Bool = true`; `false` returns the view **unchanged**
(no marker it did not ask for), and a `nil` id is the same no-op.

| method | emits |
|---|---|
| `.dismissible(layer: String = "", focusReturn: String? = nil)` | `data-dismiss`, plus `data-focus-return="<opener>"` when the opener id is non-nil. the wire-level door for a caller's own layer: the components migrated to native primitives (WA-11b) do not emit `data-dismiss` — a `popover` panel or a `<dialog data-dialog>` owns its close — and the engine's dismiss stack is retired |
| `.focusReturn(_ id: String?)` | `data-focus-return="<id>"` (`nil` is a no-op; `""` is the bare form — the element itself) |
| `.focusInto(_ id: String?)` | `data-focus-into="<id>"` (`nil` is a no-op; `""` is the region itself) |
| `.focusOnAppear(_ active: Bool = true)` | `data-focus-on-appear` |
| `.clipboard(_ text: String)` | `data-copy="<text>"` — an empty text copies the element's own text |
| `.drawerToggle(_ targetID: String)` | `data-drawer-toggle="<drawer root id>"` — the retired marker (WA-16); no client JS binds it, the door is `DrawerToggleButton` (`commandfor`/`command="show-modal"`); the server doors are `DrawerToggleInvoker`/`DrawerBehaviour` (`WebUIServer`, public) |
| `.roving(_ active: Bool = true)` | `data-roving` |
| `.skipTarget(_ id: String)` | `data-skip-to="<id>"` |
| `.scrollFollow(_ mode: ScrollFollowMode = .bottom)` | `data-follow="bottom"` / `"off"` — `.off` is a real value, not an absence |
| `.scrollKey(_ key: String)` | `data-scroll-key="<key>"` |
| `.scrollTo(_ id: String)` | `data-scroll-to="<id>"` — an empty id scrolls the document to the top |
| `.autogrow(_ active: Bool = true)` | `data-autogrow` — the native css hook (`textarea[data-autogrow] { field-sizing: content }`); the server `rows` fallback is `AutogrowContract.rows(for:minimum:maximum:)` (`WebUIServer`, public) |
| `.draft(id key: String, seed: String = "")` | `data-draft-id="<key>"`, plus `data-draft-value="<seed>"` only when the seed is non-empty. the retired marker (WA-13): the draft store and `webui-draft:` key are deleted and the shipped kernel reads neither attribute; the clean morph owns form-state preservation (`.noRestore()` is the opt-out) |
| `.submitOnEnter(_ mode: SubmitOnEnterMode = .plain)` | `data-submit-on-enter` (bare = `.legacy`), `="plain"`, `="meta"` |
| `.clearOnSubmit(_ active: Bool = true)` | `data-clear-on-submit` — the retired marker (WA-16); no client JS binds it — the server `FormSubmission` (`WebUIServer`, public) clears the field, `WebUIComposer(clearOnSubmit:)` is the typed door |
| `.numberClamp(min: Int, max: Int)` | `data-clamp="<min>,<max>"` |
| `.noRestore(_ active: Bool = true)` | `data-no-restore` — the morph's opt-out for a field it must leave out of its restore pass. not required for a server-owned field: the clean morph already adopts a changed server value for an unfocused control and keeps a focused control's typing |
| `.uploadZone(into: UploadDestination, to route: String, nameTemplate: UploadNameTemplate? = nil)` | `data-upload-into="<dir>"`, `data-upload-name-template="<template>"` when given, `data-upload-to="<route>"` — the dropzone's order |

the same set is expressible through the bag when a caller builds one:
`Element(.div, [.behavior(ScrollFollow(mode: .off)), .behavior(Roving())])`.

**inert legacy behaviour doors:** the `WebUIWire` conformers and modifiers `data-drawer-toggle` (`.drawerToggle`), `data-clear-on-submit` (`.clearOnSubmit`), `data-inline-edit`, `data-table-enhance`, `data-table-filter`, `data-filter-list`/`data-filter-insert`/`data-filter-template`/`data-filter-clear`, and `data-draft-id`/`data-draft-value` (`.draft(id:seed:)`) stay for source compatibility (the vocabulary is frozen) and still serialize, but no component emits them and no client JS reads them. the server doors below replace them.

#### server behaviour doors (`WebUIServer`, public)

the typed server doors the retired `table.js`/`filter.js`/`forms.js` shards became — pure `Sendable` values, no Foundation; a consumer imports `WebUIServer` and names them directly:

| type | contract |
|---|---|
| `TableSortDirection` / `TableSortState` | the active sort (`column`, `direction`, `toggled(column:)`) and its `aria-sort` spelling (`ariaSort`) |
| `TableSort` / `TableFilter` | the pure sort compare (`numeric`, `cell`, `compare`, `orderedIndices`, `ordered`) and row filter (`rowText`, `matches`, `visibleIndices`) |
| `TableBehaviour` | one table's server state: `sort`, `query`, `sortClick(column:)`, `filter(_:)`, `ariaSort(column:)`, `isHidden(rowCells:)`, `order(rowCells:)`, `orderedRows(_:cells:)`, `renderedCells(_:)` |
| `FilterPanel` | the combo/palette panel: `prefix`/`template`/`clearsQuery`, the state fields `value`/`caret`/`highlight`/`isOpen`, the token gate (`split(_:)`, `resolvedCaret`, `token`, `gated`, `query`), `visible(labels:)`, `input(_:labels:)`, `step(_:labels:)`, `firstVisible(_:keeping:)`, `select(item:labels:)`, `insertion(item:in:caret:)`, `highlightedSelection`, `syncOpen()`, `dismiss()`, `openMarker` (`"data-popover"` while open) |
| `BehaviourPatch` | the fragment answer: `BehaviourPatch.replace(_ id: String) { … }` and `BehaviourPatch.replace(_ target: some DOMTarget) { … }` both answer `HandlerOutcome` |
| `FormSubmission` | clear-on-submit: `clearOnSubmit`, `values`, `generation`, `submit(_:)`, `reset()`, `renderedID(_:field:)`, `refocuses(_:)`, `refocusMarker`, `clearedValue` |
| `InlineEditPhase` / `InlineEditBehaviour` | the edit cycle: `idle`/`editing`/`saved`, `beginEdit()`, `commit(_:)`, `cancel()`, `editingMarkerName`/`editingMarker` (`data-editing`), `draft`, `inputID(root:)`, `inputFocusMarker`, `focusesInput` |
| `AutogrowContract` | the autogrow css hook (`cssHook` = `data-autogrow`, `cssProperty`, `cssValue`) and the `rows` fallback (`lineCount(_:)`, `rows(for:minimum:maximum:)`) |
| `DrawerToggleInvoker` / `DrawerBehaviour` | the native invoker pair (`commandAttribute`, `commandName`, `openCommand`, `closeCommand`, `attributes(drawerID:)`) and the server open state (`isOpen`, `open()`, `close()`, `toggle()`, `openMarker`) — `attributes(drawerID:)` returns the raw `(name, value)` pair list (`commandfor`, `command`) for `.custom(name:value:)`; the invoker attributes have no typed `NativePrimitiveAttributes` case |
| `SubmitGate` | the submit-on-enter frame gate: `consume()`, `submit()`, `input()` |

`BehaviourPatch.replace(_ id: String)` and `FragmentPatch.replace(_ target: some DOMTarget)` are both reachable: the string form ships a `FragmentUpdate` by id, the typed form takes a `@IDScope` target (the door for a page with typed regions).

### Event Handling

| Type | Description |
|---|---|
| `EventData` | `{ component: ComponentID, event: HTMLEvent, data: [String: JSONValue] }` — **not** `[String: String]`. read flat fields through `event.string(_:)` / `event.number(_:)`; structured values (search terms, row ids) arrive as `JSONValue` and are read through it. `click` data carries `targetId` and `targetClass` of the clicked element |
| `HTMLEvent` | the DOM event vocabulary plus `.custom(String)` for a name it does not model; `rawValue` is the wire word and `init(rawValue:)` is total (an inbound frame naming a newer event is data to route, not a decode failure). base (`click`/`submit`/`input`/`change`), mouse, keyboard (`keydown`/`keyup`/`keypress`), `.keymap` (the engine's keymap frame: a `keydown` matched against the session's `Keymap` and dispatched under the binding's component — not a DOM event), focus, pointer, touch, drag & drop, clipboard, wheel/scroll, misc and media. every event attaches through `.on(_:id:outcome:)` |
| `HandlerOutcome` | what a handler answers with: `.fragments([FragmentUpdate])`, `.refresh`, `.redirect(to: String, replace: Bool)` (static `.redirect(to:)` pushes), `.navigate(to: String, replace: Bool)` (static `.navigate(to:)` pushes — in-place navigation: history updates, the engine asks the server to re-render the target through the navigate path, the socket stays open and the session's registrations are preserved), `.state(path: String, value: String)`, `.reload`, `.unchanged` (handled, no state/DOM mutation — nothing ships, and a wrapper's post-action such as the composer's clear-on-submit is suppressed; distinct from `.fragments([])`, which is silent on the wire but still a fragment answer), `.response(HTTPResponse)` (only a redirect body is expressible on a socket), `.fail(code: String, message: String, fallback: [FragmentUpdate])` (static `.fail(code:message:)`). `wireMessages` is the ordered frames it sends, `fragments` its fragment payload (`[]` for every other case), `navigates` true for redirect/reload/navigate, `isFailure` true for `.fail` |
| `OutcomeHandler` | `@Sendable (EventData) async throws -> HandlerOutcome` — a handler that can answer with a redirect, an in-place navigation, a client-state write, a reload or a failure, and may throw. a throw becomes a failure under `WebUIServerConfig.handlerFailurePolicy` (default `.notifyClient`, carrying the component's registered fallback); register a fallback with `register(fallback:for:)` to keep the control usable. register with `register(outcome:for:)` / `.control(id:on:perform:)`. `HandlerOutcome.refresh` re-renders the dispatch session's page and fans the diff out to its sockets — see "the refresh contract" below |
| `FragmentHandler` | `@Sendable (EventData) async -> [FragmentUpdate]` — the fragment-only shape kept for fallback storage and `register(fallback:for:)`; no control or component callback takes it |
| `HandlerFailurePolicy` | `.silent`, `.log`, `.notifyClient` — what the server does with a handler that failed (the router always emits the error to observers) |
| `RefreshAction` | `@Sendable () async throws -> Void` — the 5.0 body of an interactive control: nothing in, the page re-renders out. taken by `.onClick(id:perform:)`, `.onChange(id:perform:)`, `.onInput(id:perform:)`, `.onSubmit(id:perform:)` and `Button(action:)` |
| `FormValues` | the decoded urlencoded/multipart field set a submit carried: string/`Int`/`Bool` getters, `all(_:)` for a repeated key, and `FieldID` doors whose answers are non-optional (`values[field]` is `String`) |
| `FieldID` | one identity for a form field — the html `id`, the posted `name`, the stored-value key and `selector` — constructed as `FieldID("cat-name")`, so the typed and string spellings read the same |
| `DecodableAction` | an `Action` decodable from a `data-action` frame's slots alone (`init?(parts:)`). `.action(_:)` emits the child's identity; a container's `.onAction(A.self, id:on:outcome:)` decodes the payload's `actionKey` into it |
| `EventRouter` | routes events to registered handlers. `maxHandlers: Int` (default 10,000), `handlerCount: Int`. one router per render pass — call `reset()` before rendering a fresh page. `begin(_:preservingRegistrations:)` starts a render pass, resetting the session; `preservingRegistrations: true` keeps the handlers and fallbacks it already holds and restarts only the mint counters — the in-place re-render shape the server's `navigate` answer uses, so handlers a host registered outside a render pass survive it. the default (`false`) is the original reset. note the signature moved from `begin(_:)` to `begin(_:preservingRegistrations:)` (defaulted, so source-compatible) |
| `RenderContext` | `@TaskLocal` context providing component ID generation, element ID minting, and handler registration. carries the pass's `localized` catalog and its `principal: PagePrincipal` (anonymous by default); `RenderContext.resuming(_:session:)` reads both back from the router for a fragment render, so `@Environment(\.principal)` / `@Environment(\.locale)` inside a re-rendered view see what the page was rendered for |
| `ComponentID` | hashable id wrapper over the 8-byte `IDToken`: `init(_ token:)`, `init(seed:)`, `init(_ target: some DOMTarget)`, `init?(domID:)`, `value` (`token.domID`, what `data-component-id` writes and the router routes by) |
| `ElementRef.stable(_:)` | framework-facing factory for a ref to an element with a caller-chosen stable id (minted by typed component handlers for their root). callers should keep receiving refs rather than fabricating them |
| `ElementRef` | typed handle to a rendered element minted by the framework. `remove()` → empty-html fragment (the runtime removes the element), `replace(with:)` → outerHTML swap, `update(view)` → re-render from a `View`. no caller-supplied ids |
| `Dismissible` | protocol for views with a dismiss/remove affordance. `.onDismiss { me, _ in }` wires the close button to a routed component and receives the root `ElementRef` |
| `FragmentUpdate` | `{ id: String, html: String }` — DOM patch instruction. `html: ""` removes the element (pinned contract, see the engine's fragment patcher) |
| `ClassName` | a class token list. `ClassName("a b")` is the literal door; `ClassName(.a, .when(active, .b))` composes optional slots and drops the skipped ones; `ClassName.when(_:_:)` is the conditional slot itself (a `ClassName` token, or a `CSSClass` vocabulary case) |
| `CSSLength` | one typed css length: `.zero`, `.auto`, `.px(Int)`, `.pxDouble(Double)`, `.percent(Double)`, `.rem(Double)`, `.em(Double)`, `.dvh(Double)`, `.svh(Double)`, `.lvh(Double)`, `.var(CSSVariable)`, `.custom(String)`. `cssText` is its one emitter — a new case cannot drift the served bytes. the three viewport-height units are host-only (`#if !hasFeature(Embedded)`) |
| `Space` | one numeric spacing step: `4` → `var(--space-4)` on the sheet's thirteen-step scale, `7` → `calc(var(--space-1) * 7)` off it. `ExpressibleByIntegerLiteral` (its literal type is `UInt16`), `cssText`, `cssVariable`; a step is 4px (`--space-1` is `0.25rem`) |
| `HorizontalAlignment` | `.leading` (`flex-start`), `.center`, `.trailing` (`flex-end`), `.stretch` (`stretch`) — how a `VStack`'s children line up across its horizontal axis (and the `ZStack`'s horizontal placement). `VStack` defaults to `.stretch`; `.leading` is the explicit opt-in for a shrink-to-fit text column |
| `ColorToken` | nexus color tokens (`.primary`, `.text`, `.danger`, …) → `var(--color-...)`; 17 base roles plus 13 host-only roles (`.primarySoft`/`.primaryStrong`, the four `-soft`/`-strong` status pairs, `.textSecondary`, `.white`, `.surface`) carrying wire tags 17…29. note `--color-white` is the sheet's `--color-neutral-50` (`#f8fafc`), not `#fff` — a pure white stays `.hex("#fff")` |
| `FontWeight` | `.thin` … `.black`, `.custom(_:)` → numeric `font-weight` |
| `TextAlignment` | `.left`, `.center`, `.right`, `.justify` → `text-align` |
| `RuntimeConfig` | typing knobs for the js runtime — `wsUrl`, `wsReconnect`, reconnect/ping/pong/debounce/optimistic timings, `logLevel`, `renderToken`, `maxFrameBytes`, `islandURLs`, `platform`, `keymap`, `devHUD`, `buildStamp` |
| `ClientFeatures` | `public struct ClientFeatures: OptionSet, Sendable, Hashable` over `UInt16` (2-byte stride): one bit per js module cluster — `core`, `islands`, `extensions`, `upload`, `anchor`, `dnd`, `split`, `filter`, `selection`, `table`, `forms`, `a11yExt`, plus `.all`. the generated vocabulary comes from `designer/assets/client-features.txt` (the source of truth; a retired feature keeps its bit) |
| `ClientAttribute` | one generated value per client attribute token: `name: StaticString`, `feature: ClientFeatures` (one token, one owning feature). `View.client(_ attribute: ClientAttribute, value: String = "", when condition: Bool = true)` attaches it as a `.behavior(name:value:)` on the node at depth one — identical bytes to the bag entry (for example `ClientAttribute.splitPane`, `.splitOrientation`, `.splitRatio` on `WebUISplitView`). `AttributeRepresentable.clientFeature` is required, no default |
| `ClientFeatureTable` | the host-only lookup seam: `feature(forAttributeName:)` returns the owning `ClientFeatures` (a wasm-clean stub returning `[]` under Embedded); the generated `byAttribute` table is package. `ClientAssets.resolved(manifest:declared:bodyMarkup:)` unions the render walk's `DocumentManifest.features`, the document's `clientFeatures:` argument and a scan of the body's `data-*` tokens, always inserting `.core` and `.islands` when an island is mounted; the shard is served at `/__assets/client.<tag>.js` and linked as `<script src="…" data-webui-client></script>` (`ClientAssets.scriptTag(for:)` is `""` when the set selects no extra module) |

### Accessibility

the structural audit: six flat rules over rendered markup (`button-no-name`, `image-no-alt`, `control-no-label`, `interactive-no-name`, `heading-skip`, `role-missing-aria`), each finding `{rule, element, message}` (`A11yFinding`, `Equatable`, `Sendable`). the rule ids are the `A11yAudit.*` constants.

| API | Description |
|---|---|
| `A11yAudit.audit(_ html: String) -> [A11yFinding]` | parse the html into a tree and run the six rules over it |
| `A11yAudit.audit(_ view: some View) -> [A11yFinding]` | audit a view's own bytes: the view's `viewNode` renders through the arena walk into an `HTMLBuffer` with a fresh `DocumentManifest` (the harvesting pass a page render takes), so no `.markup.html` render is needed and an arena-backed view opens no raw-render site (the raw-render lost-styled-class warning cannot fire for it; a `Raw` payload inside the view still takes the raw-render bridge and reports an undeclared styled class as a page render would); the findings equal auditing its html |
| `A11yAudit.audit(_ node: ViewNode) -> [A11yFinding]` | the same over an already materialized node |
| `View.a11yAudit() -> [A11yFinding]` | convenience for `A11yAudit.audit(self)` — the view overload |

### Observability

| Type | Description |
|---|---|
| `ObservableEvent` | enum with 9 cases: viewRendered, eventReceived, eventHandled, fragmentSent, websocketConnected/Disconnected/Error, error, debug. the framework itself emits eventReceived, eventHandled, and debug (from `EventRouter`); the rest are extension points for adopters whose transport/render layer emits them |
| `ObserverList` | thread-safe collection (`Synchronization.Mutex`-backed, no Foundation) of `Observable` conformers. `maxObservers: Int` (default 100), identity-deduped registration, warning on cap rejection, strong retention until `remove(_:)` |
| `Logger.emit(_:observers:)` | logs an event and notifies observers |

### HTML Document

| Type | Parameters | Description |
|---|---|---|
| `HTMLDocument` | title, body, styles, rawStyles, styleSheets, contentSecurityPolicy, contentSecurityPolicyExtras, contentSecurityPolicyCapabilities, typedContentSecurityPolicy, includeRuntime, runtimeConfig, head, headContent, bodyAttributes, htmlAttributes, lang, dir, direction, clientMode, icon, themePrelude, preMinifiedStyles, stylesheetURL, themeStylesheetURL, inlinedComponentStyles, crossOriginIsolation, clientFeatures, scheme, themeMode, linksFrameworkSheet | complete HTML document with auto-generated CSP and nonce. `crossOriginIsolation: true` emits the COOP/COEP pair for a page that renders its own response. shipped css is minified by `minifyCSS` (comments stripped, whitespace collapsed — see the CSS section) unless `preMinifiedStyles: true` embeds the caller-provided combined sheet verbatim (used by `WebUIDocument`'s hoisted sheet) |
| `WebUIDocument` | the `HTMLDocument` parameters plus `theme: WebUITheme = .standard`, `pageScope: PageScope?`, `checkClasses: Bool = false`, `locale: String?`, `strings: WebUIStrings?`; `styleSharding: StyleSharding` is a stored field (`.full` on every init; the `.styleSharding(_:declaring:)` modifier sets `.automatic` and optional declared shard classes — see **sheet sharding** below); `stylesheetURL` defaults to `DesignSystemAssets.stylesheetURL`; `themeSheetIncludesAppStyles: Bool = false` and `inlineHarvestedStyles: Bool = true` are stored flags the modifiers above set | HTML document with the full design system css — the record sheet (layout rules + embedded css) is minified once into `WebUIDocument.minifiedDesignStyles` and embedded verbatim on every render (`preMinifiedStyles: true`), removing the old per-render minify of ~350 kb css (~11 ms in release → <0.01 ms). a host `StyleSheet` part of the inline `<style>` block is minified even on this pre-minified path (the readable `StyleSheet.writeCSS` form is never shipped). island artifact urls fold through `FrameworkIslands.urls` (content-addressed) before the island descriptor's alias url |

`contentSecurityPolicyExtras` is the seam for a host that needs one more directive than
the policy it would otherwise get: its directives are **merged per name** into the
effective policy (the nonce-aware default, or `contentSecurityPolicy` when that is set),
so an extra replaces the default's directive of the same name and everything else —
including the render nonce — is carried over. restating the whole policy instead names no
nonce source, and `HTMLDocument` then suppresses the pre-paint theme prelude rather than
emit an inline script the browser refuses.

`runtimeConfig` (a `RuntimeConfig?`) changes only the boot config: with a
non-empty config the page emits a `webui-config` meta carrying it; with no config
the meta carries `{}` and the engine boots with its defaults.

`RuntimeConfig` keys: `wsUrl`, `wsReconnect`, `wsMaxReconnectDelay`,
`wsPingInterval`, `wsPongTimeout`, `maxQueueSize`, `debounceInputMs`,
`debounceMaxWaitMs`, `optimisticSettleMs`, `logLevel`, `renderToken`,
`capabilities`, `persistence`, `islandURLs`, `platform`, `keymap`, and `devHUD`. the
`renderToken` (a per-render id minted by the server) is echoed back with every
websocket `event`/`ping` so a server that mints tokens can route each message
to the page's router and reject stale pages from other sessions — see
`WebSocketProtocol` and the auth docs. only keys that are set are emitted;
string values are hand-escaped into safe json string literals.

`capabilities` is the grade the engine checks before fetching an island
artifact (`/__assets/webui-<name>.wasm`): a capability not granted by a page
is never fetched. it is usually not set by hand — declaring an
`IslandView<I>` makes `WebUIDocument` collect `I.name` out of the body and
fold it into this list (see `Island`). `islandURLs` is its companion: a
`name → content-addressed path` map the engine prefers over the stable alias,
so a page that publishes it never revalidates a `.wasm`.

`stylesheetURL` and `themeStylesheetURL` are the two sheet slots, emitted in that
order *before* the inline `<style>`: the base sheet (the design-system component css)
first, then a sheet that must win collisions — same specificity, later source order,
which is why that slot exists rather than a `<link>` in `head:` (a `head` sheet
renders *before* the base sheet and silently loses the collisions).

`body` is a `@ViewBuilder` closure — `HTMLDocument(title:) { Text("Hello") }` —
the public door and the spelling every in-tree page uses. a typed body renders
through one fused walk (`ViewNode.render(into:harvesting:)`) that writes the
bytes and fills a `DocumentManifest`: the style catalogs it passed, the island
mounts it recorded and the framework-class flags. a pre-rendered body has no
walk and therefore no manifest; it is passed through verbatim.

**the hosted door: `WebUIDocument(hosted:title:includeRuntime:)`** (`WebUIHost`)
builds the design-system document for a `HostedDocument` — what a
`SessionPages.DocumentBuilder` receives. it keeps the manifest its render walk
harvested (`renderedBody`), the render token the socket binds with
(`RuntimeConfig(renderToken:)`) and the page's `WebUILocalization` (emitted as
`<html lang dir>` + the catalog), and `includeRuntime: false` ships neither the
client runtime nor a runtime config. a custom builder composes the usual
modifiers on top:
`{ doc in WebUIDocument(hosted: doc, title: "Member").theme(MyTheme.theme).styleSharding(.automatic).markup.html }`.
`WebUIDocument.harvestedManifest` reads the manifest back off an assembled
document.

a pre-rendered body that names a compiled `w-<8 base36>` style class while its
manifest records no styles lost its harvest (the `Raw(.trusted(…))` seam) and
ships unstyled rules: `WebUIDocument` answers that shape with a warning, issued
**once per process**, naming the missing manifest. a typed body or the hosted
door never triggers it — the manifest travels with the bytes.

`HTMLDocument` also takes `typedContentSecurityPolicy: ContentSecurityPolicy?`
(the twin of the string parameter, and the slot that wins when both are set) and
a separate initializer whose `head:` is `[HeadItem]` — `HeadItem` is
`HeadContent.Node`, so a `[HeadItem]` head and a `@HeadContentBuilder` head
carrying the same nodes produce identical bytes. that initializer requires
`head:` because the string door's `head: String = ""` would otherwise make
`HTMLDocument(body:)` ambiguous.

`HTMLDocument.diagnostics(body:head:stylesheetURL:inlinedComponentStyles:)` answers,
purely and without logging, which wiring misconfigurations apply to a document;
each render logs every diagnostic through the `webui.document` logger,
unconditionally rather than only in debug builds — the failure mode is silent
(markup renders "fine" while individual glyphs detonate):

| diagnostic | condition |
|---|---|
| `.headStylesheetWithoutBaseStylesheet` | `head:` carries a stylesheet link while `stylesheetURL:` is nil |
| `.frameworkMarkupWithoutStylesheet` | the body emits framework markup — the walk's `usesIcons`/`usesDesignSystem` on a typed body, a tokenized `class` scan on bytes — while `stylesheetURL:` is nil |

a host that inlined the component sheet itself (`rawStyles` carries
`DesignSystemAssets.minifiedCss`) sets `inlinedComponentStyles: true` to suppress the
missing-sheet diagnostics — `WebUIDocument`'s inline mode (`stylesheetURL: nil`) does
exactly that.

### Client Mode (wasm)

client-mode pages flip with one argument:

- `ClientBoot(config: RuntimeConfig? = nil)` — the boot configuration.
  `config` carries only-set `RuntimeConfig` knobs (transport knobs stay
  js-owned; behavior knobs ride the emitted `webui-config` meta).
  `ClientBoot.defaultCSP` is the policy (`'self'` + `'wasm-unsafe-eval'` for
  capability islands, never `'unsafe-inline'` in script-src).
  `ClientBoot.defaultEngineScriptURL` is `/ui/webui-engine.js`.
- `HTMLDocument(…, clientMode: ClientBoot?)` and
  `WebUIDocument(…, clientMode: ClientBoot?)` — `.none` (default) is
  byte-identical to legacy output; a boot emits the `webui-config` meta plus the
  engine script and suppresses the inline server runtime (an explicit
  `contentSecurityPolicy` still wins; `contentSecurityPolicyExtras` extends whichever
  policy applies without losing its nonce). the wasm *client* mode this parameter
  also described was deleted; wasm is per-page capability islands now.

### CSS

| Type | Description |
|---|---|
| `CSSRule(_ selector: String, _ declarations: [StyleDecl])` | a single CSS rule. the typed declaration list is the sole door; a raw property goes through `StyleDecl.raw(_:_:)` — see `Documentation/MIGRATION_13_0.md` §3 |
| `CSSStylesheet(_ rules: [CSSRule])` | a collection of rules, renders to a `<style>` block |
| `CSSMediaQuery`, `CSSKeyframes`, `CSSFontFace` | at-rule renderers (`CSSKeyframes` takes `[(String, [StyleDecl])]`, `CSSFontFace` takes `[StyleDecl]`) |
| `CSSWritable` | the byte sink: `writeCSS(into buffer: inout [UInt8])`. `StyleDecl`, `Space`, `CSSLength`, every value vocabulary, `Style`, `CSSRule`, `CSSStylesheet`, `CSSMediaQuery` and `CSSKeyframes` (not `CSSFontFace`) and `RawCSSValue` conform; `foldCSSHash(into:)` is the default token fold over exactly those bytes |
| `LayoutStyles` | layout sheet: `.vstack/.hstack/.zstack/.zstack > */.spacer/.scrollview/.grid` + spacing/alignment classes via `.complete` |
| `minifyCSS(_ css: String) -> String` | the sheet's one minifier: strips `/* */` comments (a dropped comment between two bytes that could re-tokenize as one unit — `red/**/blue`, `10/**/px`, `u/**/rl(`, `#ff/**/0000` — leaves one space; two sides that cannot fuse, `.a/**/.b`, get nothing), collapses every whitespace run to one space, drops the whitespace the grammar makes insignificant (around `{ } ; , > + ~`, before `)` / after `(`, after a declaration's `:` inside a declaration block only — a descendant-combinator space before a pseudo-class survives — and around `!` of `!important`), and strips a block-final `;`. kept (token boundaries intact — a prelude's internal spacing collapses like any other whitespace): quoted strings, unquoted `url(…)`, a custom property's value token spacing (`--foo: 1px 2px`), `calc()`/`min()`/`max()`/`clamp()` spaces around `+`/`-`, `var(--x)`, attribute selectors, `@supports`/`@keyframes` preludes, escapes and the `@layer` comma list. pure, deterministic, idempotent; applied to shipped page css and shared with the inline `<style>` writer through the package `minifyCSSBytes(_:)`. host-only (`#if !hasFeature(Embedded)`) and host **build tooling** (`WebUITool`, `WebUIBuild`, the asset emitter), not island-authoring API; an island artifact never links it |

the shipped sheet's dark pass is authored once: the explicit `[data-theme="dark"]`
rules carry the `:root[data-theme="dark"]` token block and every component
override, and the working file's `@media (prefers-color-scheme: dark)` block is a
stub that the build fills with one token rule derived by the package
`WebUIWire.expandDarkThemeRules` — `:root:not([data-theme="light"])` receiving the
dark token declarations plus `color-scheme: dark`. the 56 media component mirrors
do not ship: a page with the runtime resolves dark through `data-theme` and gets
the whole pass, while an `includeRuntime: false` page under OS dark gets the dark
tokens alone (token-driven colours resolve dark-correct; the non-token component
tweaks are absent). the derivation is a no-op unless the block is a clean stub:
one `:root:not([data-theme="light"])` rule whose body carries nothing but
`color-scheme: dark` (comments removed before the check; a body with any other
declaration or a custom property leaves the sheet unchanged rather than being
dropped), and the preludes compare after removing comments and whitespace with
the media prelude ascii case-insensitive. there is no public door here —
`expandDarkThemeRules` and `minifyCSSBytes` are package
(`Documentation/BEHAVIOUR.md`).

### Utilities

| Function | Description |
|---|---|
| `htmlEscape(_ string: String) -> String` | escape HTML special characters (&, <, >, ", ') |
| `Base64` | data-free rfc 4648 base64/base64url over `[UInt8]`: `encode`/`decode` (standard, `=` padding), `encodeURL`/`decodeURL` (url alphabet, no padding; decode tolerates missing padding, rejects invalid bytes) — replaces `Foundation.Data` base64 |
| `JSONValue` | data-free rfc 8259 json value: `parse(_ text:)` (strict; rejects trailing tokens, unescaped control chars, malformed numbers, lone surrogates, and container nesting beyond 128 via `JSONError.nestingTooDeep` — bounds the recursion depth of a wire frame), `serialize()` (compact, integral numbers without `.0`), `escapeString(_:)` — replaces `JSONEncoder`/`JSONDecoder`/`JSONSerialization` on `Data` |
| `WSIncoming(jsonText:)` / `WSIncoming(jsonBytes:)` | data-free decode of a `{"type":...}` client message (throws `WSMessageError.malformed`). `event` messages carry `component`, `event`, `data`, and an optional `token`; `ping` carries an optional `token` — the per-render ws binding id servers may mint and check (absent for servers that do not use it). the 128-container nesting cap (`JSONError.nestingTooDeep`) applies to this wire path; the Codable conformance decodes through the underlying decoder's own bounds (the shipped servers use the capped path) |
| `WSOutgoing.jsonText` / `jsonBytes` | compact data-free emission of a server message |
| `constantTimeEquals(_ lhs:, _ rhs:)` | constant-time equality over byte sequences (any `Sequence` of `UInt8`, e.g. `[UInt8]`) — no early exit on an equal-length input; used for MAC and token compares |
| `DesignSystemAssets.minifiedCss` | `WebUIAssets.css` minified once by `minifyCSS` (comments gone, whitespace collapsed) — what the reference servers serve on `/__assets/css`; the raw working file with designer notes never ships. `DesignSystemAssets.prewarm()` eagerly initialises both hoisted sheets at startup. `DesignSystemAssets.Sheet` is the servable sheet record (`tag`, `name`, `css`, `gzip`, `brotli`, `url`, `classes: Set<String>`, `fallbackURL`); `stylesheetURL(declaring:)` / `stylesheetURL(declaringClassesIn:)` prune the full sheet to the declared classes plus `HTMLClassValidator.engineClasses` plus the internal runtime table — `stylesheetURL(declaring:)` has a typed overload taking any `Sequence` of `SheetClassToken` (the generated `SheetClass` vocabulary) beside the `Set<String>` form, and `usedClasses(declaring:)` mirrors the same pair internally — `runtimeStateClasses` (31 flat tokens: `tr--selected`, `tr--expanded`, the `empty-state` family `empty-state`/`__icon`/`__title`/`__message`, `fill-slot`, `icon`, the `typing` family `typing`/`typing--inline`/`typing__dot`, the `validation` family `validation`/`--success`/`--warning`/`--error`/`__icon`/`__text`, the accordion appearances `accordion--card`/`accordion--ghost`, and the whole `inline-edit` cycle `inline-edit`/`--idle`/`--editing`/`--saved`/`--error`/`__value`/`__editing`/`__actions`/`__input`/`__input--error`/`__check`/`__pencil`) and the keyed `runtimeFamilyClasses` (43 witness keys: `table`/`table__row` → the table's row state, detail, expand/select siblings, literal prop variants and empty-row family; `avatar-stack` → the overlapping avatar roster; `button`, `badge`, `chart`, `stat`, `wizard`, `card`, `ring`, `tree`, `date-picker`, `tag`, … → the literal-emitted variant/state classes of that resting stem, paid only when the page declared the witness) — the classes the framework's components apply only after the first render or for a later prop/state, so a declared shard styles a table's selection/expansion, the zero-row empty state, a pushed empty state, a typing indicator, a validation message, a button `--success`, a badge tone/dot, a chart empty/area/line, a stat sparkline and the inline-edit cycle with no full-sheet fallback; one internal derivation (`usedClasses(declaring:)`) feeds the memo key and the prune; an empty declaration still prunes (structural + engine + flat runtime-state classes) instead of linking the full sheet |
| `ConnectionGate` | Mutex-backed admission counter for concurrent connections (`acquireConnectionSlot()` → `GatePass`/`activeCount`). the reference servers acquire it in the child channel initializer — before any request or upgrade negotiation — so bare connect-only sockets count toward `--max-connections` (default 256) and a connect-flood cannot sidestep the cap; the returned `GatePass` owns the slot, and dropping the last reference to it (on channel close) returns the slot |
| `injectAttributes(into html: String, _ attributes: String) -> String` | inject attributes into the first HTML tag |
| `sanitizeURL(_ url: String) -> String?` | nil for `javascript:`, `data:`, `vbscript:` — strips c0 controls and ascii whitespace first, matching the browser's URL parser, so padded/obfuscated schemes are caught too |
| `markdownToHTML(_ markdown: String) -> String` | minimal safe markdown subset: atx headings, bullet/numbered lists, `**bold**`, `*emphasis*`, `` `code` ``, `[label](url)` (url-sanitized). input is escaped before tokenizing; unpaired delimiters render literally |
| `highlightCode(_ code: String, language: String) -> String` | safe escape-only output — an honest stub until a real lexer lands; never emits raw code |
| `inlineSVG(viewBox:width:height:_ content: String) -> String` | create inline svg element |
| `attrIf(_ name: String, _ value: String, _ condition: Bool) -> String` | conditional HTML attribute |
| `classIf(_ className: String, _ condition: Bool) -> String` | conditional CSS class |

### CSRF Protection

| Method | Description |
|---|---|
| `CSRFProtection.generateSecret() throws -> String` | 32-byte random server secret; throws on entropy failure (no prng fallback) |
| `CSRFProtection.token(for:secret:maxAge:now:) throws -> String` | HMAC-SHA256 stateless token. `maxAge` and `now` are `Epoch` (unix seconds — the framework's one time representation); `now` is an injectable argument, not a stored clock, so a test pins expiry without sleeping. throws on entropy or signing failure |
| `CSRFProtection.validate(_:for:secret:now:) -> Bool` | validate token (signature + expiration); false on any failure, including signing errors — never co-signs an empty signature |
| `CSRFProtection.expiry(of:) -> Epoch?` | the embedded expiry of a well-formed token, or `nil` when it does not decode to `formID:expiry:nonce:signature` |

### Capability Islands

pure-Swift logic that compiles into a small standalone wasm module and is
fetched lazily by a page that declares the capability. the authoring contract is
`Documentation/ISLANDS.md`; the two protocols live in `WebUIWire`, which
`WebUI` re-exports, so `import WebUI` names all of it.

| Type | Members | Description |
|---|---|---|
| `Island` | `associatedtype Input`, `associatedtype Styles: StyleScope = EmptyStyleScope`, `static var name: String`, `static var resizes: Bool`, `static var argsStyle: IslandArgsStyle`, `static var handle: IslandHandle`, `static func body(_ input: Input, width: Int?) -> ViewNode` | the capability contract. `Input: IslandPayloadEncodable & IslandPayloadDecodable` defaults to `String`, and the default rides the engine's `{"input": …}` json envelope. `name` wires to the grant (`/__assets/webui-<name>.wasm` is fetched only for a granted name); `body` is the same Swift on both sides — it compiles into the wasm's `webui_render_region` export and runs server-side for the region's first-render fallback. `Styles` declares every rule the island can address, including branches only the hydrated artifact reaches. `argsStyle` (`.envelope` by default, or `.wholeArgs`) picks the mount door a bundle member uses — see the `IslandArgsStyle` row. `handle` is the identity as a value, derived from `name`/`capabilities`/`resizes` by default |
| `InteractiveIsland` | `associatedtype State: Sendable`, `associatedtype Action: DecodableAction`, `func initialState(from:) -> State`, `func reduce(_:action:)`, `func body(_ state: State, width: Int?) -> ViewNode` | a region that holds client-side state per region and steps it locally: `reduce` is the only mutation door, and a click tagged `.islandAction(_:)` reduces and re-paints that one region through the artifact's `webui_dispatch_event` export — no websocket frame, no server round trip |
| `IslandArgsStyle` | `.envelope` (default), `.wholeArgs` | how a bundle member's `data-webui-args` object maps onto a string island's `body` input: a single-island product picks the door with `IslandEntry.run` (which decodes the engine's `{"input", "width", "region"}` mount object) or `IslandEntry.runArgs` (the whole args object is the payload); the page's `data-webui-args` attribute itself is `{"input": <json string>}` for a string island (`IslandView<I>`, `islandArgsJSON`) and `{"frame": <base64>}` for a typed one. a bundle member has no per-product `main`, so the choice lives on the type (`static var argsStyle`) |
| `IslandView<I>` | `init(_ type: I.Type, input: String)` / `init(_ type: I.Type, input: I.Input)`, each with a static and an interactive overload | mounts the region; renders the engine's mount point (`data-webui-island="<I.name>"`, `data-webui-island-resize` when `I.resizes`, and an escaped `data-webui-args` envelope) plus the server-rendered fallback |
| `IslandMount` | `init(_ handle: IslandHandle, argsJSON: String, fallback: ViewNode)` | the handle-backed mount: the same region bytes as `IslandView<I>` (one shared emitter), for a page whose island conformance lives in a wasm-only target or that already holds an `IslandHandle`. `handle` supplies the grant, artifact url, hostcall capabilities and resize flag; the caller passes the escaped `data-webui-args` envelope (`{"input": <json string>}` for a string input, `{"frame": <base64>}` for a typed one) and the server-rendered first paint. the node is an `.islandMount`, so the document harvest records the descriptor and folds the name and url into the engine config exactly as the typed door does. the island's `Styles` catalog is the one thing a handle cannot see, so a handle-backed page scopes those styles itself |

declaring an `IslandView<I>` is the whole wiring: the mount records an
`IslandDescriptor` in the document's `DocumentManifest`, and `WebUIDocument`
folds the descriptor's name into the emitted `RuntimeConfig.capabilities`, so
the engine's existing lazy fetch grants and mounts the region with no manual
capabilities entry. an absent artifact
degrades to the fallback markup (`data-webui-island-state="unmapped"`).

11.0 makes that identity a value both ends share. `IslandHandle` carries the
grant, the artifact url, the hostcall capabilities and the resize flag;
`IslandDescriptor(handle:)` records the same four fields, so a page's grant and
its mount cannot drift; and `IslandHandle.componentID(region:)` folds the handle
with the engine's region key, which is what the `IslandEntry` runtime seeds a
region's event identity from (`I.handle.componentID(region:)` becomes the dispatched `EventData.component`).

| Type | Members | Description |
|---|---|---|
| `@IslandPayload` | attached macro on a struct | generates the payload codec from the stored properties (`IslandPayloadEncodable`/`IslandPayloadDecodable` plus the cursor pair), in the fixed big-endian layout `Documentation/ISLANDS.md` §4 documents. supported: `Bool`, the fixed-width integers, `Int`/`UInt`, `Double`, `String`, `[T]`, `T?`, a nested payload, an integer raw-value enum |
| `IslandWriter` / `IslandReader` | `writeUInt8…writeString`, `readUInt8…readElementCount`, `finish()` | the public bounds-checked big-endian cursors behind that macro. `IslandWriter()` with no destination *measures* the layout without writing |
| `IslandEnvelope` | `encode(_:)`, `decode(_:)`, `decodeMount(_:)`, `magic`, `version` | the versioned binary frame (`"WUI1"` + version + length + payload), base64-armored inside `{"frame": …}`. all-or-nothing: any header, version, length or payload mismatch is `nil`, and the region keeps its fallback |
| `IslandCodecError` | `reason`, `offset` | the typed decode failure (`truncated`, `invalidBool`, `invalidPresence`, `invalidUTF8`, `lengthExceedsRemaining`, `valueOutOfRange`, `invalidEnumCase`, `trailingBytes`) |

build every island product with
`swift package --disable-sandbox plugin wasm-island --all` — it cross-builds each
`*Island` target (and each `*Bundle` target, §12), gzips it, audits the
graph/symbols/exports and writes `.build/wasm-islands/IslandsManifest.json`; the
`WebUIEmbedPlugin` build tool then generates `WebUIIslandAssets` for every target that
depends on `WebUIServer`. see `Documentation/ISLANDS.md` §6 and
`Documentation/ARCHITECTURE.md` layer 5.

#### app bundles — `IslandBundle` and `ClientFeature` (`WebUIClientRuntime`)

an **app bundle** is one executable product (`*Bundle`) hosting several capability
members behind the same five wire exports: one artifact, one fetch, one instantiation,
one linear memory, N capabilities. `WebUI` does not re-export `WebUIClientRuntime`, so a
bundle product imports it directly. the authoring surface is one `@main` type (no
`main.swift`):

```swift,illustrative="bundle product imports the runtime; not host library-compilable"
import WebUIClientRuntime

@main
struct SpecAppBundle: IslandBundle {
	static var islands: IslandList {
		BeamCurveIsland.self
		ChartIsland.self
	}
}
```

| Type | Members | Description |
|---|---|---|
| `IslandBundle` | `@IslandBundleBuilder static var islands: IslandList`, `static var capabilities: ClientCapabilities`; extension `static func main()` | one artifact registering several members. `capabilities` defaults to the union of every member's grant (override it for a wider artifact grant); `main()` is `IslandEntry.run(Self.self)`, so `@main` needs no `main.swift`. `Island`/`InteractiveIsland`/`IslandBundle` are disjoint protocols, so the `IslandEntry.run` overloads stay unambiguous |
| `IslandList` / `IslandMember` | `IslandList.members: [IslandMember]`, `.empty`; `IslandMember.name`, `.resizes`, `.isInteractive`, `.grant`, `.channels: [FeatureChannel]`, `.isFeature` | the builder's product and the type-erased registration it holds; the render/dispatch/event/frame closures are `package` — a consumer reads the metadata and never builds a member by hand |
| `IslandBundleBuilder` | `buildExpression<I: Island>(_) where I.Input == String`, `buildExpression<I: Island, P: IslandPayloadEncodable & IslandPayloadDecodable>(_) where I.Input == P`, `buildExpression<I: InteractiveIsland>(_) where I.Input == String`, `buildExpression<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(_) where I.Input == P`, `buildExpression<F: ClientFeature>(_)`, `buildBlock`, `buildOptional`, `buildEither(first:)`, `buildEither(second:)`, `buildLimitedAvailability` | the result builder: each expression is an island or feature *type* (`CounterIsland.self`, `ChartIsland.self`, `TableSortFeature.self`). each island door has a string arm (`Input == String`: the `{input, width}` mount envelope) and a typed arm (the versioned `WUI1` frame is the whole input, decoded with `IslandEnvelope.decodeMount`; a bad frame renders empty); `String` satisfies the payload bound so the `== String` arm wins for a string island. a duplicate runtime name keeps the first declaration |
| `BundleRegistry` | `install(_:)`, `member(named:)`, `register(region:member:)` / `member(forRegion:)`, `register(channel: String, member:)` / `member(forChannel: String)`, `register(channel: FeatureChannel, member:)` / `member(forChannel: FeatureChannel)`, `register(channel: Int32, member:)` / `member(forChannel: Int32)`, `infoJSON` | the routing tables installed once by the bundle entry: member name → member, region → the member that last rendered it, and the event-channel tables (the feature table is consulted before the island walk). `infoJSON` is the compact deterministic `webui_bundle_info` payload (`{"schema":1,"islands":[{"name":…,"resizes":…,"grants":[…],"channels":[…]}]}`) |
| `IslandEntry.run<B: IslandBundle>(_:)` | static, `IslandEntry` extension | installs the bundle's members as the artifact's capability table; when the union grant is non-empty it installs the client ABI once and wires its event/frame hooks to `BundleRegistry`. on a host build this is a no-op |
| `IslandEntry.bundleRender` | `nonisolated(unsafe) static var bundleRender: ((String) -> String?)?`, `#if WEBUI_BUNDLE` | the runtime seam a bundle artifact answers `webui_render_region` with: the whole `{name, args, region}` envelope in, the named member's html out (`nil` for an unknown member). one of three `IslandEntry` statics beside the pre-existing `render: ((String) -> String)?` and `dispatch: ((_ region: String, _ action: String, _ value: String?) -> String?)?` — runtime seams installed by `IslandBundle.main()` / the bundle `run` overload, never consumer API (a bundle product assigns nothing by hand) |
| `FeatureChannel` (`WebUIWire`) | `RawRepresentable` over `Int32`, `Hashable`, `Sendable`: `rawValue`, `init(rawValue:)`, `static let domAction` (16), `static func custom(_ rawValue: Int32)` | the typed feature-channel vocabulary: `.domAction` is the first value past the engine's `EventChannel` 1…15 — the engine delivers every `data-island-action` dispatch on it to the region's bundle module after the island dispatch — and `.custom(_:)` is the escape hatch |
| `ClientFeature` | `static var name: String` (a `static let name = "…"` literal), `static var capabilities: ClientCapabilities` (default `[]`), `static var channels: [FeatureChannel]` (default `[]`), `static func handle(_:sink:) -> FeatureOutcome?`, `static func frame(_:sink:) -> FeatureOutcome?` (default `nil`) | a bundle member **without a region**, addressed by binary event channel (`webui_event`) and frame tick (`webui_frame`) rather than region; it never renders markup. the common case declares **no** channels: the builder binds a `.domOps` feature with an empty `channels` list to `[.domAction]` (16); an explicit list gets exactly those. add the type to an `IslandBundle.islands` list |
| `FeatureEvent` / `FeatureOutcome` | `FeatureEvent.channel: Int32`, `.featureChannel: FeatureChannel`, `.payload: [UInt8]` (owned copy), `.text: String` (lenient utf-8 via `IslandUTF8.decodeReplacingInvalid`), `.isEmpty`, `init(channel:payload:)`, `init(channel:pointer:length:)`; `FeatureOutcome.handled`, `.ops([DOMApplyOp])`, `.reply([UInt8])`, `.encodedOps: [UInt8]?` | one binary host event and a feature's answer: `.handled`/`nil` answer `0`, `.ops` encodes a version-1 `dom_apply` frame and hands it to `sink.applyDOMOps`, `.reply` writes bytes into the module frame buffer (the frame pointer on wasm; the byte count on a host build) |
| `DOMApply` / `DOMApplyOp` / `DOMApplyVersion` | `DOMApply.encode(_:version:) -> [UInt8]` (default `.v1`), `DOMApply.decode(_:)`; `DOMApplyOp` 14 cases | the `dom_apply` binary codec: v1 opcodes 1–11 (`replace`, `append`, `text`, `morph`, `setAttr`, `removeAttr`, `setStyle`, `toggleClass`, `setProp`, `reorder`, `remove`) and v2 12–14 (`focus`, `scroll`, `dispatch`); a v1 frame refuses a v2 opcode. the default encode version is `.v1` — the only version the engine's host decoder applies; the v2 opcodes are a documented deferral (the engine refuses a v2 frame as malformed, applying nothing) and stay reachable only through an explicit `version: .v2`. `ClientFeature`'s `.ops` always encodes v1, so a v2 opcode answers `0` through `.ops` (nothing applies, the sink is never called). `ops.encode(version:)` on `[DOMApplyOp]` is the same door |
| `IslandDispatchRequest` (`WebUIClientRuntime`) | `region`, `action`, `value: String?`; `init(region:action:value:)`, `init?(json:)`, `json` | the feature-decode door for a `dom_apply` dispatch frame: the region the action fired in (`""` for a single-region artifact), the action's wire identity (`ActionKey(wireID: request.action)` names it), and the control's `value` for an `input`/`change` (absent for a `click`). `init?(json:)` is all-or-nothing — a frame with no action or a non-string value is `nil` — and `json` re-emits the deterministic frame (keys sorted, an absent value omits the key) |
| `webui_bundle_info` | new wasm export, `#if WEBUI_BUNDLE` | writes `BundleRegistry.infoJSON` into the frame buffer and returns its pointer (`webui_frame_len` gives the length). each member carries its `channels` wire numbers (schema stays `1`, additive); compiled only for a bundle product; the export audit requires it exactly for a bundle artifact, and the engine loader reads it to learn the member set and `mod.featureChannels` (fail-closed: an unlisted requested name stays `unmapped`) |
| `IslandsManifest.Bundle` / `IslandsManifest.bundles` (`WebUIBuild`) | `Bundle.name`, `.product`, `.artifact`, `.bytes`, `.sha256`, `.gzip`, `.gzipBytes`, `.gzipSha256`, `.exports`, `.sdk`, `.stripped`, `.members`; `bundles: [Bundle]` | the schema-2 manifest's bundle record and list (`IslandsManifest.supportedSchema == 2`, reader accepts 1 and 2; `bundles` required on schema 2, refused on schema 1). one name owns one route across `islands ∪ every bundle's members`; `WebUIIslandAssets` emits one row per member sharing the bundle asset and the bundle's alias/route |

the full authoring, plugin/audit, loader, budget and probe contract is
`Documentation/ISLANDS.md` §12; the per-island → bundle migration is
`Documentation/MIGRATION_NEXT.md` §14.

## the compile-time surface (WebUIWire)

`WebUI` re-exports `WebUIWire`, so every type below is named by `import WebUI`.
the consumer migrations are `Documentation/MIGRATION_10_0.md` (styles, sheet
classes, the first `DOMTarget`/`FormField` surface) and
`Documentation/MIGRATION_11_0.md` (the unified typed identifier, the surface
palette, per-branch style declarations, the four renames and the island
seeding); this section is the reference for the landed spelling.

### Styles

| Type | Shape | Description |
|---|---|---|
| `Style` | `init(_ declarations: [StyleDecl], branches: [StyleRuleBranch] = [])`; `token`, `declarations`, `branches`, `overriding(_:) -> Style`, `merged(with:) -> Style`, `shrinkSafe -> Style`, `subscript(property:) -> StyleDecl?` | one declared style: a flat list of typed declarations plus the scopes they ride, addressed by a hash of its canonical css bytes. `overriding` replaces the declaration that names the same property **in place** (and appends one the style does not declare); `merged(with:)` applies that in-place rule for every declaration of the other style and appends unseen branches once; `shrinkSafe` drops declarations shadowed by a later declaration of the same property without touching shorthand/longhand pairs; the subscript reads a declaration back by the css property it names |
| `StyleDecl` | `property`, `value`, `cssProperty`; 106 cases and 115 public `static func` factories over 85 names, `set(_:_:)`, `raw(_ property: CSSProperty, _ value: String) -> StyleDecl`, `rawIfValid(_:_:) -> StyleDecl?`, `names(_:)`, `namesSameProperty(as:)` | one css declaration, as a closed sum with no `String` in it — one case per property, each carrying the typed value (stride ≤ 24 bytes, pinned by `ContractC5InvariantsTests`). **host-only** (`#if !hasFeature(Embedded)`): the embedded build compiles `EmbeddedStyleDecl` behind `typealias StyleDecl` — a `property:value;` byte pair with **38** public factories (`background`, `color`, `fontSize`, `fontWeight`, `fontFamily`, `gap(_: Space)`, `gap(_: CSSLength)`, `padding(_: Space)`, `padding(vertical:horizontal:)`, `marginInlineEnd`, `marginInlineStart`, `width`, `height`, `minWidth`, `minHeight`, `display`, `flex`, `flexDirection`, `flexWrap`, `alignItems`, `justifyContent`, `overflow`, `position`, `border`, `borderTop`, `borderBottom`, `cornerRadius`, `cursor`, `touchAction`, `outline`, `order`, `appearance`, `gridColumn`, `gridRow`, `columns`, `colorScheme`, `raw(.custom(…))`, `rawIfValid`) plus `names`/`namesSameProperty`/`writeHash`/`writeCSS` — against the host enum's 106 cases and 115 public factories. an island using a host factory fails the wasm build (see `Documentation/ISLANDS.md` §9). the factories are closed value vocabularies (`DisplayValue`, `FlexDirectionValue`, `FlexWrapValue`, `AlignItemsValue`, `AlignSelfValue`, `JustifyContentValue`, `OverflowValue`, `TextAlignValue`, `TextTransformValue`, `PositionValue`, `FontStyleValue`, `UserSelectValue`, `BoxOrientValue`, `BoxSizingValue`, `CursorValue`, `TouchActionValue`, `WhiteSpaceValue`, `FlexShorthand`, `BorderWidth`, `GridTemplate`, `TransformValue`, `ClipPathValue`, `OutlineValue`, `CSSColor`, `CSSColorSpace`, `FontVariantNumericValue`, `WordBreakValue`, `OverflowWrapValue`, `TextOverflowValue`, `TextDecorationValue`, `ObjectFitValue`, `PointerEventsValue`, `BorderStyleValue`, `PlaceItemsValue`, `ResizeValue`, `BorderCollapseValue`, `TransitionEasing`, `FilterValue`, `Transition`, `CSSColorStop`, `CSSImage`, `AppearanceValue`, `ColorSchemeValue`, `GridLineValue`); `property`/`value` are projections of `writeProperty(into:)`/`writeValue(into:)`; `rawIfValid` returns `nil` when the property is not a css name or the value carries `{`, `}`, `;`, `/*` or `</style` |
| `CSSProperty` | host: a 60-case `enum` naming every css property (`cssProperty` stays total); embedded: `public struct EmbeddedCSSProperty` behind `typealias CSSProperty` with `rawValue: String` and `static func custom(_:)` only | the property vocabulary a `StyleDecl`/`Transition` names. **host-only** enum (`#if !hasFeature(Embedded)`); the embedded twin is what an island's `StyleDecl.raw(.custom(…))` and typed catalogs see |
| `StyleToken` | `cssClass: String` (`w-` + 8 base36), `hash: UInt64` | the class a style's rule is addressed by; minted only by the style vocabulary |
| `StyleRuleBranch` | `.state(StyleState)`, `.child(SelectorTarget)`, `.descendant(SelectorTarget)`, `.media(String)` / `.media(_ query: MediaQuery)` (the typed door), `.container(String)`, `.scoped(_ scope: StyleRuleBranch, declarations: [StyleDecl])` | one scoped branch. the five plain cases carry a selector scope, **not** a declaration list: the compiler re-emits the style's own declarations inside every branch. `.scoped` carries its own list, which is how a media-only override ships the delta — the style then has no base rule, and its declarations fold into the branch's `canonicalText` so two overrides that differ only in a value mint different tokens |
| `SelectorTarget` | `.any`, `.tag(Tag)`, `.style(Style)`, `.sheet(_ token: some SheetClassToken)`, `.attribute(AttributeSelector)` | what a branch selects, as a value |
| `AttributeSelector` | `.present`, `.equals`, `.includes`, `.prefix`, `.suffix`, `.substring`, `.dashMatch`; `cssText` | one `[attr…]` selector |
| `MediaQuery` | `cssText`; `maxWidth(_ length: CSSLength)`, `minWidth(_ length: CSSLength)`, `.prefersColorSchemeDark`, `.prefersReducedMotion`, `and(_:_:)` | one media query as a typed value: the factories render the one spelling each condition has (`(max-width: 48rem)`, `(prefers-color-scheme: dark)`, two conditions joined with ` and `), so a breakpoint is a `CSSLength` and a hand-typed string cannot drop the rule on a typo. `StyleRuleBranch.media(_ query: MediaQuery)` forwards to the string case with `cssText`, so a branch built from a `MediaQuery` and one built from the same text are the same value; `.media(String)` stays for a query the factories do not name |
| `StyleScope` | `static var allStyles: [Style] { get }`, `static func writeStyles(into: inout [UInt8])` | a component, page or island's closed catalog — every style it can render across all its branches. the byte door has a default that compiles the catalog at run time; the `@StyleScope` macro (declared here, implemented in `WebUIDesignSystemMacros`) synthesizes both witnesses for an enum of `static let` styles and, for a member that is a closed `Style([...])` literal, folds the canonical css bytes and the `w-<8 base36>` class token at compile time — `branches:` included, for the `.state`, `.media`, `.container` and `.scoped` cases the fold mirrors (see **the `@StyleScope` fold** below). a member the fold cannot read (a helper call, a computed `static var`, a `.child`/`.descendant` branch, a factory the tables do not name) takes `StyleCompiler.write(_:layer:into:)` on its own with one compile-time note; the rest of the scope still folds |
| `EmptyStyleScope` | `allStyles == []` | the "no styles of my own" spelling, and an island's default |
| `RawCSSValue` | `bytes`, `isValid`, `authored(_:)`, `init?(validating:)` | the one raw escape hatch: an authored door that stores text unchanged (host **and** embedded), a validating door that returns `nil` on `;`, `{`, `}`, `/*`-style escapes or `</style`, and an `ExpressibleByStringLiteral` conformance that is **host-only** (`#if !hasFeature(Embedded)`) |
| `StyleCompiler` | `compile(_ styles: [Style], layer: CascadeLayer = .host) -> CompiledStyleSheet` | dedupes by `StyleToken`, keeps first-seen order, emits the layer order statement and one `@layer` block; empty input yields `.empty` |
| `CompiledStyleSheet` | `css`, `ruleCount`, `empty` | one compiled sheet; `ruleCount` counts class rules, not branch rules |
| `CascadeLayer` | `.webui`, `.utilities` (`webui.utilities`), `.host`; `orderStatement` | the cascade layers; `orderStatement` is `@layer webui, webui.utilities, host;` |
| `StyleVar<Value: StyleValue>` | `init(_ key: StaticString, file:line:)`, `cssName` (`--v-` + 8 base36) | a type-tagged custom property, minted per declaration site |
| `StyleValue` | `cssText` | the claim that a type has exactly one canonical css spelling; `CSSLength`, `Space`, `ColorToken`, `RadiusToken`, `ShadowToken`, `FontSizeToken`, `FontWeightToken`, `FontFamilyToken`, `CSSColor` and `HexColor` conform |
| `CSSColor` | `.token(ColorToken)`, `.hex(HexColor)`, `.rgba(r: Int, g: Int, b: Int, a: Double)`, `.mix(space: CSSColorSpace, color: CSSColor, percent: Double, with: CSSColor)`, `.transparent`, `.inherit`, `.current`; `cssText` | one typed colour value: a token renders `var(--color-…)`, a hex its canonical `#…`, `rgba(6, 9, 16, 0.72)` its `rgba()` call, `.mix(...)` a `color-mix(in srgb, <color> <n>%, <with>)`, `.transparent`/`.inherit` their keyword and `.current` `currentColor`. out-of-range values clamp at the byte sink (`rgba` channels `0...255`, alpha `0...1`, mix weight `0...100`). `.hex("#a5b4fc")` takes a string literal (validated through `HexColor`'s literal initializer); a runtime string is `.hex(HexColor(validating: runtimeString))`. host-only (`#if !hasFeature(Embedded)`). no static conveniences, so `.white`/`.surface` still name `ColorToken` and never collide |
| `CSSColorSpace` | `.srgb`; `rawValue`, `cssText` | the colour-interpolation space a `color-mix()` names (`in srgb`). host-only |
| `HexColor` | `init(stringLiteral:)` (`ExpressibleByStringLiteral`), `init?(validating text: String)`, `text`, `cssText` | one `#rgb` / `#rrggbb` / `#rrggbbaa` colour, validated once. an authored literal is validated when constructed and traps on an invalid value (the `StyleDecl.raw` treatment of authored text); a runtime string goes through the failable `init?(validating:)` — `#12`, `#gggggg`, `abc`, `#abcd` and a bare `#` are `nil`. the stored text is the canonical lowercase form, `#` included |
| `GridTrack` | `.auto`, `.minContent`, `.maxContent`, `.px(Int)`, `.percent(Double)`, `.fr(Double)`, `.rem(Double)`, `.em(Double)`, `.length(CSSLength)`, `.minmax(GridTrack, GridTrack)`, `.repeatCount(Int, GridTrack)`, `.repeated(GridRepeat, GridTrack)`; `cssText` | one `grid-template-columns` track. `rem`/`em`/`length`/`repeated` are host-only |
| `GridRepeat` | `.autoFit` (`auto-fit`), `.autoFill` (`auto-fill`); `rawValue`, `cssText` | the two `repeat()` tiling keywords |
| `GridTemplate` | `init(_ tracks: [GridTrack])`, `adaptive(minimum: Int, maximum: Double = 1, fill: Bool = false)`, `tracks`, `cssText` | a `grid-template-columns` value: space-separated tracks. `adaptive` emits `repeat(auto-fit\|auto-fill,minmax(min(<minimum>px, 100%),<maximum>fr))` — the `min(…, 100%)` clamp is always emitted, so a 320px minimum cannot overflow a 375px column |
| `FontVariantNumericValue` | `.normal`, `.tabularNums` (`tabular-nums`), `.liningNums`, `.oldstyleNums`, `.slashedZero`, `.diagonalFractions`; `rawValue`, `cssText` | the css `font-variant-numeric` values, host-only |
| `WordBreakValue` | `.normal`, `.breakAll` (`break-all`), `.keepAll`, `.breakWord` (`break-word`); `rawValue`, `cssText` | the css `word-break` values, host-only |
| `OverflowWrapValue` | `.normal`, `.breakWord` (`break-word`), `.anywhere`; `rawValue`, `cssText` | the css `overflow-wrap` values, host-only |
| `TextOverflowValue` | `.clip`, `.ellipsis`; `rawValue`, `cssText` | the css `text-overflow` values, host-only |
| `TextDecorationValue` | `.none`, `.underline`, `.lineThrough` (`line-through`), `.overline`; `rawValue`, `cssText` | the css `text-decoration` values, host-only |
| `ObjectFitValue` | `.contain`, `.cover`, `.fill`, `.none`, `.scaleDown` (`scale-down`); `rawValue`, `cssText` | the css `object-fit` values, host-only |
| `PointerEventsValue` | `.auto`, `.none`; `rawValue`, `cssText` | the css `pointer-events` values, host-only |
| `BorderStyleValue` | `.none`, `.solid`, `.dashed`, `.dotted`; `rawValue`, `cssText` | the css `border-style` values a `border` shorthand names, host-only |
| `PlaceItemsValue` | `.normal`, `.stretch`, `.center`, `.start`, `.end`; `rawValue`, `cssText` | the css `place-items` values, host-only |
| `ResizeValue` | `.none`, `.both`, `.horizontal`, `.vertical`; `rawValue`, `cssText` | the css `resize` values, host-only |
| `BorderCollapseValue` | `.collapse`, `.separate`; `rawValue`, `cssText` | the css `border-collapse` values, host-only |
| `TransitionEasing` | `.ease`, `.linear`, `.easeIn` (`ease-in`), `.easeOut` (`ease-out`), `.easeInOut` (`ease-in-out`); `rawValue`, `cssText` | the easing keywords a transition names, host-only |
| `FilterValue` | `.blur(CSSLength)`, `.brightness(Double)`, `.saturate(Double)`, `.contrast(Double)`, `.grayscale(Double)`, `.opacity(Double)`; `cssText` | one css `filter` function — `blur(4px)`, `brightness(1.06)`; host-only |
| `Transition` | `init(property: CSSProperty, durationMs: Int, easing: TransitionEasing = .ease)`, `property`, `durationMs`, `easing`, `cssText` | one `transition` entry: `<property> <durationMs>ms <easing>`. durations are milliseconds (the corpus `.15s` is `150ms`), so a duration is an integer and never a decimal string; a negative duration clamps to `0`. host-only |
| `CSSColorStop` | `init(color: CSSColor, position: CSSLength? = nil)`, `color`, `position`, `cssText` | one gradient colour stop: `<color>` or `<color> <position>`. host-only |
| `CSSImage` | `.none`, `.linear(angle: Double, stops: [CSSColorStop])`, `.radial(radiusX: CSSLength, radiusY: CSSLength, centerX: CSSLength, centerY: CSSLength, stops: [CSSColorStop])`; `cssText` | one `background-image` value: `none`, `linear-gradient(<angle>deg, …)` or `radial-gradient(<rx> <ry> at <cx> <cy>, …)`; a gradient needs at least two stops (a shorter list is a programmer error). host-only |

### the colour, track, length and weight doors

the declarations the sheet's raw rules needed, all typed and all host-only:

| factory | emits |
|---|---|
| `StyleDecl.gridColumns(_ template: GridTemplate)` | `grid-template-columns: <tracks>;` — the same declaration as `gridTemplateColumns(_:)` |
| `GridTemplate.adaptive(minimum: Int, maximum: Double = 1, fill: Bool = false)` | `repeat(auto-fit,minmax(min(<minimum>px, 100%),<maximum>fr))` (`auto-fill` when `fill` is true) |
| `StyleDecl.color(_ color: CSSColor)` / `.background(_:)` / `.backgroundColor(_:)` / `.borderColor(_:)` | `color` / `background` / `background-color` / `border-color` holding a `CSSColor`; the `ColorToken` overloads stay beside them, so `.color(.primary)` and `.color(.hex("#a5b4fc"))` both resolve |
| `StyleDecl.margin(vertical: CSSLength, horizontal: CSSLength)` | `margin: <vertical> <horizontal>;` — one declaration (`.zero` + `.auto` is `margin: 0 auto;`) |
| `StyleDecl.padding(vertical: CSSLength, horizontal: CSSLength)` | `padding: <vertical> <horizontal>;` — one declaration; the `Space` pair is unchanged |
| `StyleDecl.fontWeight(_ weight: Int)` | `font-weight: <n>;`, clamped to `1...1000` — the `opacity(_:)` convention |
| `StyleDecl.fontVariantNumeric(_ value: FontVariantNumericValue)` | `font-variant-numeric: <value>;` — `.tabularNums` is `tabular-nums` |
| `StyleDecl.fontFamilyInherit()` / `.fontInherit()` | `font-family: inherit;` / `font: inherit;` |
| `StyleDecl.wordBreak(_:)`, `.overflowWrap(_:)`, `.textOverflow(_:)`, `.textDecoration(_:)`, `.objectFit(_:)`, `.pointerEvents(_:)` | the keyword of each closed value enum: `word-break: break-all;`, `text-overflow: ellipsis;`, `object-fit: cover;`, … |
| `StyleDecl.overflowX(_:)` / `.overflowY(_:)` / `.overflow(x:y:)` | `overflow-x: …;` · `overflow-y: …;` · `overflow: <x> <y>;` (the one-value `overflow(_:)` is unchanged) |
| `StyleDecl.aspectRatio(_ ratio: Double)` / `.aspectRatio(width: Int, height: Int)` | `aspect-ratio: <ratio>;` · `aspect-ratio: <width>/<height>;` (`4/3`) |
| `StyleDecl.border(_ width: BorderWidth, _ style: BorderStyleValue, _ color: CSSColor)` and the existing `border(_ width: BorderWidth, color: ColorToken)` | `border: <width> <style> <colour>;` — the 3-arg door is positional; the older solid-token door keeps its `color:` label (`.border(.hairline, color: .danger)`) |
| `StyleDecl.border(_ edge: Edge, _ width: BorderWidth, _ style: BorderStyleValue, _ color: CSSColor)` | `border-<edge>: <width> <style> <colour>;` — the physical side (`border-top`, …) |
| `StyleDecl.borderNone()` | `border: none;` |
| `StyleDecl.outlineOffset(_ length: CSSLength)` | `outline-offset: <length>;`; `OutlineValue` gains `.dashed(BorderWidth, CSSColor)` → `<width> dashed <colour>` |
| `StyleDecl.shadow(x:y:blur:spread:color:inset:)` | `box-shadow: [inset ]<x>px <y>px <blur>px <spread>px <colour>;` — `spread` defaults to `0`; `color` (the `CSSColor` door) carries **no default**, so `shadow()`, `shadow(x:y:blur:color:)` and `shadow(_:)` stay unambiguous |
| `StyleDecl.placeItems(_:)`, `.resize(_:)`, `.borderCollapse(_:)` | `place-items: …;` · `resize: …;` · `border-collapse: …;` |
| `StyleDecl.filter(_ filters: [FilterValue])` / `filter(_ filter: FilterValue)` | `filter: <f1>, <f2>;` — comma-space separated, e.g. `filter: brightness(1.06), saturate(1.2);` the single-filter convenience drops the brackets; a negative or non-finite factor clamps to `0`, an empty list is a programmer error |
| `StyleDecl.transition(_ transitions: [Transition])` | `transition: <property> <ms>ms <easing>, …;` — `transition: transform 150ms ease, border-color 150ms ease;` |
| `StyleDecl.backgroundImage(_ image: CSSImage)` | `background-image: <image>;` — `none`, `linear-gradient(…)` or `radial-gradient(<rx> <ry> at <cx> <cy>, …)` |
| `View.monospacedDigit()` | swiftui's spelling: one folded `.fontVariantNumeric(.tabularNums)` declaration (`font-variant-numeric: tabular-nums;`) |

### the style-folding doors

| Door | On | Effect |
|---|---|---|
| `.styled(_ style: Style)` | `View`, `ViewNode` | the class token on the element **and** the rule in the sheet. a second `.styled` on the same element merges when the node is the single branchless catalog the first fold attached (declarations concatenate, token re-mints); otherwise it stacks a second catalog |
| `.styleScope(_ scope: some StyleScope.Type)` / `.styleScope(_ styles: [Style])` | `View`, `ViewNode` | attaches a catalog **beside** the node — the rules, no bytes, no class. wrapping would put the catalog at the root and the next attribute would hide the rules behind a raw-render closure |
| `.sheetClass(_ token: some SheetClassToken)` | `View`, `ViewNode` | one sheet-declared class, resolved to its spelling; no rule is harvested because the sheet declares it |
| `.sheetClasses(_ tokens: [String])` | `ViewNode` | the batch door behind `.sheetClass` |
| `.controlSize(_ size: ControlSize)` | `View`, `ViewNode` | `.sm` → `button--sm`, `.lg` → `button--lg`; `.md` and `.xl` emit **nothing** (the sheet declares no rule) |
| `.buttonStyle(_:)` / `.toggleStyle(_:)` / `.pickerStyle(_:)` / `.progressViewStyle(_:)` | `ViewNode` | the style's `controlClasses` |
| `.labelStyle(_ style: some LabelStyle)` | `Label` | structural, not a class: keeps the leading glyph and/or the title per `showsIcon`/`showsTitle` (see `LabelStyle` above) |
| `.buttonStyle(_ style: ButtonStyleToken)` | `View`, `ViewNode` | the concrete overload beside the opaque `some ButtonStyle` door, so a runtime choice infers: `.buttonStyle(active ? .primary : .secondary)` resolves the ternary against `ButtonStyleToken` (its `.when(_:else:)` and the `.primary`/`.secondary`/… statics) and emits the chosen style's control classes |
| `Binding.mutate(_:)` | `Binding<Value>` (`WebUIWire`) | read, mutate in place, write back in one commit: `var copy = wrappedValue; body(&copy); wrappedValue = copy` — replaces the `var next = state.wrappedValue; …; state.wrappedValue = next` pair, and a projected `$state.field.mutate { … }` still commits once |
| `.region(_ target: some DOMTarget)` | `View`, `ViewNode` | `id="<target.idToken>"` — the patchable identity |
| `.elementID(_ id: ElementID)` | `View`, `ViewNode` | `id="<id.domID>"`, folded into the render scope — a label/control pair's local identity |
| `.testHook(_ hook: some TestHook)` | `View`, `ViewNode` | `data-testid="<hook.testID>"` beside the opaque id |
| `.anchor(_ target: some AnchorScope)` | `View`, `ViewNode` | `id="<slug>"` — the readable `#fragment` identity |
| `.dynamicStyle(_ property: CSSProperty, _ value: String)` | `View`, `ViewNode` | one inline declaration: the deliberate escape hatch for a value no class can name. host-only (`#if !hasFeature(Embedded)` — not available in an island build) |

the style modifiers that fold are `.padding()`/`.padding(_: Space)`,
`.background(_: ColorToken)`, `.foregroundStyle(_: ColorToken)`,
`.font(_: TextStyle)`/`.font(_:weight:)`, `.cornerRadius(_: RadiusToken)` and
both `.shadow(…)` doors. `.padding(_: SpacingAxis, _:)`, the edge/axis padding
longhands, `.opacity`, `.fontWeight`, `.bold`, `.italic`, `.monospaced` and
`.width`/`.height` stay inline: their bytes are pinned.
`.styled` and `.sheetClass` are also `ElementAttribute` cases for an element bag
(`.region`/`.anchor` write `.id(target)`, and `.dynamicStyle` writes
`.style(_:_:)`).

### the `@StyleScope` fold

`@StyleScope` folds a member's sheet bytes at compile time when the member is a
closed `Style([...])` literal — declarations **and** a closed `branches:` list.
the fold mirrors `StyleCompiler.write(_:layer:into:)` byte for byte, so a folded
scope and a runtime-compiled one ship identical css and the same
`w-<8 base36>` class token:

| branch | folds |
|---|---|
| `.state(.hover)` / `.state(.focusVisible)` / any `StyleState` case | yes |
| `.media(MediaQuery.maxWidth(_:))` / `.minWidth(_:)` / `.prefersColorSchemeDark` / `.prefersReducedMotion` / `.and(_:_:)` | yes |
| `.media("…")` / `.container("…")` raw strings | yes (the query must be safe: no `{`, `}`, `;`, `/*`, `</style`, non-empty) |
| `.scoped(scope, declarations:)` (nested to any depth) | yes — the scope folds through the same table |
| `.child(_:)` / `.descendant(_:)` | no — the whole member falls back to the runtime compiler |

the partition is per member: every folded member lands in one static byte
append, and only the members the fold could not read emit
`_ = StyleCompiler.write([names], into: &buffer)` — so a scope of ten literals
and one helper call still folds ten. a scope whose members are all closed emits
no runtime call and **zero** compile-time notes; each dynamic member earns one
note naming the exact sub-expression that stopped its fold (never an error — the
runtime door ships the same rules, only slower).

### the generated class catalog

`SheetClass` is generated into `WebUIDesignSystem` from
`designer/assets/design-system.css`: **1,505** class selectors, one
`@inlinable public static var` each, in first-appearance order. the served
class set (`DesignSystemAssets.Sheet.classes`) is 1,517 — those 1,505 tokens
plus the 12 layout utility classes `LayoutStyles.complete` adds that the sheet
does not declare (9 `spacing-*` steps, `align-flex-start`, `scrollview`,
`spacer`).

| Type | Shape | Description |
|---|---|---|
| `SheetClass` | `css`, `cssClass`; `SheetClass.buttonPrimary`, `SheetClass.card`, … | one typed reference per class the shipped sheet declares. `buttonPrimary.css == "button--primary"`; a BEM name flattens (`card__header` → `cardHeader`) and a collision gets a numeric suffix. `allCount` / `allTokens()` are `package` |
| `SheetClassToken` | `cssClass: String` | a class token a stylesheet actually declares; a raw `String` never conforms. `ControlClass` conforms in the wire leaf, the generated `SheetClass` in the design system |
| `CSSClass` | `token: String` | the looser class-token protocol for a target that cannot import `WebUIDesignSystem` — `WebUICanvaWorkspace` and `WebUISignaturePad` carry file-local `enum …: String, CSSClass` vocabularies, and `WebUIWorkspaces` expresses its classes as `Style` catalogs (`SheetsStyle`, `DocsStyle`) |
| `ControlClass` | 17 cases, `cssClass`, `bitIndex` | the closed control-token vocabulary (`button`, `button--primary` … `ring`) |
| `ControlClassSet` | `OptionSet` over `UInt32`, 17 statics | the 4-byte set the render context inherits |

### Identity and fragments

| Type | Shape | Description |
|---|---|---|
| `DOMTarget` | `token: IDToken`, `idToken: String`; `token` comes from `@IDScope` (or a hand-written `token`), `idToken` defaults to `token.domID` | compile-time identity for a dom element. the 8-byte `token` is the identity; `idToken` is the spelling, defaulting to `token.domID` (`i-` + 8 base36) and overridden by `AnchorTarget` to its readable slug |
| `RegionID` | `token: IDToken`, `rawValue: String` (`token.domID`); `init(_ token: IDToken)`, `init(seed: String)`, `init(_ target: some DOMTarget)`, `init?(domID: String)` | the patchable-region identity the diff scan derives from an element's DOM `id` — token-only, 8 bytes; equality and hashing are over `token.domIdentity`. a readable id that is not a minted `i-<8 base36>` spelling is not a region (`RegionPolicy.excluded` is a `Set<RegionID>`) |
| `MintedDOMTarget` | `init(_ seed: String)` | a target minted from a non-enum seed; the seed is hashed, never rendered |
| `LiteralDOMTarget` | failable `init?(_ slug: String)`; `slug`, `idToken` (`slug` verbatim), `token` | the readable dom target: the slug the caller writes is the `id` the element renders (`[A-Za-z][A-Za-z0-9_:-]*`; `init?` answers `nil` for the empty string, a leading digit, whitespace, quotes or any non-ascii scalar). `.region(LiteralDOMTarget("notes")!)` emits `id="notes"` where a minted target emits `id="i-…"`; the 8-byte token is minted from the slug |
| `AnchorTarget` | `init(_ fragmentSlug: String)`, `fragmentSlug`, `token`, `idToken` | the readable in-page anchor: conforms to both `DOMTarget` and `AnchorScope`, and its `idToken` is the slug verbatim while its `token` is minted under an anchor-only salt. the text-selection anchor in `WebUIWorkspaces` is `SelectionAnchor` — a different type in a different module |
| `ElementAttribute.id(_ target: some DOMTarget)` | factory | `id="<token>"` in a bag; the view doors are `.region`/`.anchor` |
| `FragmentPatch` | `.replace`, `.morph`, `.append`, `.text`, `.remove` (stored cases carry `targetToken: String`); `targetToken`; typed static factories over `some DOMTarget` | one typed patch: which target, how, and the `ViewNode` to render into it. the payload is the token, not an existential, so the wire leaf stays embedded-clean |
| `FragmentUpdate(_ patch: FragmentPatch)` | init | bridges a patch onto the socket frame and renders its content exactly once, through the arena walk |
| `FragmentUpdate.append(_:html:before:transition:)`, `.text(_:value:transition:)`, `.morph(_:html:transition:)`, `.remove(_:)` | statics over `some DOMTarget` | the typed-target twins of the string-id factories |
| `HandlerOutcome.patch(_ patch: FragmentPatch)` | `WebUIServer` extension | a handler answer carrying one patch, serialized through `FragmentUpdate(_:)` |
| `ElementRef.target(_ target: some DOMTarget)` / `.patch(_:)` | factories | a ref to a target's element, and a patch retargeted to the ref's own element |
| `FieldID` | `init(_ rawValue: String)`, `rawValue`, `selector` | the string-backed id for a form field's element |
| `DataKey<Value: StyleValue>` | `init(_ name: String)` | a typed `data-*` key; `ElementAttribute.data(_:_:)` writes the value's canonical css text |
| `IDToken` | `hash: UInt64`, `domIdentity`, `domID` (`i-` + 8 base36), `child(_ salt: UInt64)`, `child(_ slot: Int)`, `child(_ label: StaticString)`; `init(rawHash:)`, `init(seed:)`, `init?(domID:)`; `root`, `scoped(_:)` | the 8-byte identity every typed identity resolves to: the `StyleHash` fnv-1a digest itself, so a token is identical on the host, in an embedded island and across runs. `init(rawHash:)` is public so a downstream `@IDScope` expansion and a consumer constant both mint one; `init?(domID:)` decodes only a minted `i-<8 base36>` spelling (readable ids are not tokens) |
| `ElementID` | `init(file:line:column:)`, `token`, `domID` | a *local pair* identity minted from the declaration site, for a label and the control it names. distinct from `DOMTarget`: two instances of a reused component must mint two ids |
| `AnchorScope` | `fragmentSlug: String` | the readable in-page anchor a `#fragment` names; `AnchorTarget` conforms, and `.anchor(_:)` takes `some AnchorScope` |
| `@IDScope` | `@attached(member, names: named(token))`, `@attached(extension, conformances: DOMTarget)` | a plain enum becomes a compile-time dom-id scope: one inline `IDToken(rawHash: 0x…)` arm per case (folded over `"<lexicalTypeChain>.<caseName>"`) plus the `DOMTarget` conformance. consumer-safe: the expansion uses the public `IDToken(rawHash:)`, so a downstream package compiles it unchanged (the external canary proves it) |
| `@AnchorScope` | `@attached(member, names: named(fragmentSlug))`, `@attached(extension, conformances: AnchorScope)` | a plain enum becomes a readable url-fragment scope: camelCase to kebab-case, or an explicit `String` raw value verbatim. no package-only limit — its expansion is string literals and a conformance |
| `TestHook` | `testID: String`; the `RawRepresentable` `String` default | the opt-in `data-testid` name a gate may depend on, shipped beside the opaque id. doors: `.testHook(_:)` on `View`/`ViewNode`, `ElementAttribute.testHook(_:)` |

### Typed forms

| Type | Shape | Description |
|---|---|---|
| `FormField<Value: FormFieldValue>` | `init(_ name: StaticString, file:line:)`, `init(wireName: String, file:line:)`, `obfuscated(_:file:line:)`; `wireName`, `token`, `inputKind`, `decode(_:)`, `decode(_ values:)` | one compile-checked field with **two** identities: `wireName` is the readable `name=` the browser posts and autofill reads, `token` is the obfuscated `id=`/`for=` pair minted from `(#fileID, #line, wireName)`. `obfuscated` mints the wire name too, as `f-` + 8 base36 |
| `FormFieldValue` | `static var defaultInputKind: InputKind`, `static func decodeFormValue(_ raw: String) -> Self?` | the round-trip contract. `String`, `Int`, `Double`, `Bool`, `EmailAddress`, `Password` and `UploadedFile` conform |
| `InputKind` | 12 cases (`text`, `number`, `checkbox`, `email`, `password`, `file`, `hidden`, `search`, `tel`, `url`, `date`, `textarea`) | the control kind a field renders as |
| `MIMEType` | 12 cases | the `accept=` vocabulary for a file field |
| `FormEncoding` | `.urlencoded`, `.multipart`, `.plainText` | a form's `enctype`, as its mime spelling |
| `EmailAddress` / `Password` | `init?(_ raw: String)`, `rawValue`/`secret` | the two wire value types: a shape check, never a deliverability check. `Password.description` is redacted |
| `Input(field:…)` | `init<V>(_ field: FormField<V>, placeholder:value:required:accept:type:)` / `init<V>(field: FormField<V>, placeholder:value:required:accept:type:)` (mirrors `Input(field: FieldID)`) | the field's `wireName` and kind, mapped to the element's `InputType`; `type:` overrides it. 15.1.0 adds `class:`/`ariaLabel:`/`style:` slots, `FormField<V> + Binding<V>` and `FieldID + Binding<String>` draft doors, and `outcome:` doors |
| `TextArea` / `Select` (draft and outcome doors) | `TextArea(_ field: FormField<V>, value: Binding<V>)`, `TextArea(field: FieldID, value: Binding<String>)`, stateless `TextArea(_ field:)` and `outcome:` doors; `Select(_ field: FormField<V>, options:selection: Binding<V>)`, `Select(field: FieldID, options:selection: Binding<String>)` and `outcome:` doors; `Select.noRestore()` | the same typed field identity on the multi-line and select controls; a draft binding writes the decoded value back and answers `.refresh`; an `outcome:` handler returns its own `HandlerOutcome`; `noRestore()` preserves a settled control across patch re-renders |
| `FieldScope` / `FieldValues` | `FieldScope.init(_ prefix:)`, `prefix`, `matches(_:)`; `FieldValues.clear(scope:)`, `subscript(bool:)`, `subscript(raw:)` | a UTF-8 byte-loop prefix scope for bulk field operations (empty scope matches all); the boolean subscript reads `true`/`1`/`on`/`yes` and `false`/`0`/`off`/`no` case-insensitively and writes `"true"`/`"false"`; the `raw:` subscript round-trips a `RawRepresentable where RawValue == String` |
| `Select(field:…)` | `init<V>(field: FormField<V>, options: [SelectOption], selected: String? = nil, class: ClassName? = nil, ariaLabel: String? = nil, noRestore: Bool = false, onChange: (@Sendable (String) -> Void)? = nil)` | the mirror of `Input(field:)`: `id` is the field's minted `idToken` and `name` the field's readable `wireName`, so a `LabeledField(_:field:)` over a select emits a bound `for=`/`id=` pair (no dangling reference) |
| `Label(_:for:)` | `init<V>(_ text: String, for field: FormField<V>, class:)` | a label bound to the same field's name |
| `LabeledField` | `init(_ label:labelClass:class:stacked:file:line:column:content:)` taking `(ElementID) -> ViewNode`; `init(_ label:field:labelClass:class:stacked:content:)`; `public let stacked: Bool` | the label/control pair minted once: the first initializer mints one `ElementID` and hands it to `content`, the second takes the field's own declaration-site identity. `stacked` defaults to `true` and wraps the pair in the sheet's `div class="field"` column (the label keeps `labelClass`; `for=`/`id=` are unchanged); `stacked: false` keeps the flat label-then-control siblings. `class:` names the wrapper's own class list: it lands after the literal `.field` (`class="field row"`), and a flat pair has no `.field` wrapper, so a `class:` there wraps the siblings in a bare `div` carrying only that class |
| `Form(to:…)` | `init(to route: some RoutePath, method:encoding:csrfToken:content:)` | posts to the route's own `href` under the encoding's mime spelling; always emits `enctype`. `RoutePath`/`StaticRoutePath`/`PathPattern` live in the wire leaf. `RouteValue: RoutePath` adds `init?(params:)` and `match(path:)` (percent-decodes captures, rejects `.`/`..`, decoded `/`, `\` and NUL) |
| `FormValues[field]` | `subscript<V>(_ field: FormField<V>) -> V?` (`WebUIWire`) | the same decode as `FormField.decode(_:)`, reached through the subscript a handler already reads. it lives in the wire leaf now (`Sources/WebUIWire/FormValues.swift`); `import WebUI` re-exports it, so the spelling is unchanged |
| `MultipartForm[field]` | `subscript(_ field: FormField<UploadedFile>) -> MultipartPart?`, `files(_ field:)` (`WebUIServer`) | the typed file door: forwards to `file(_:)`/`files(_:)` on the field's `wireName`, so an upload is read through the declaration the control rendered |

`MultipartForm[FormField<UploadedFile>]` is spellable: `UploadedFile` conforms to
`FormFieldValue` (its posted text is the chosen file's name), so the typed file
subscript works beside the string doors `MultipartForm.file(_:)` and `.files(_:)`.
a text field inside a multipart body is still read through `form.values[field]`.

### `CalendarDate` — the wire leaf's civil date (15.2.0)

| Type | Shape | Description |
|---|---|---|
| `CalendarDate` | `init?(year:month:day:)`, `init?(isoString:)`, `init?(daysSinceEpoch:)`; `daysSinceEpoch`, `year`/`month`/`day`, `weekday`, `isoString` (`description`), `days(to:)`, `addingDays(_:) -> CalendarDate?`, `isLeapYear(_:)`, `daysInMonth(_:year:)`, `.epoch`, `minimumYear`/`maximumYear`; `Sendable`, `Hashable`, `Comparable`, `CustomStringConvertible` | a proleptic-gregorian civil date stored as **one integer** — the day count since 1970-01-01 (day 0, `.epoch`) — so equality, hashing and ordering are the day count's own and every constructor converges on it. Foundation-free and wasm-clean (`Sources/WebUIWire/CalendarDate.swift`): no platform date type, no locale, no time zone, so a wasm island and the server derive the same date from the same integers. the band is years `0000...9999`: `init?(year:month:day:)` rejects an out-of-band year, a month outside `1...12` or a day past the month's own length (`2025-02-29` and `1900-02-29` are nil, `2000-02-29` and `2024-02-29` are not); `init?(isoString:)` accepts exactly ten ascii scalars `YYYY-MM-DD` (a timestamp, an unpadded field, surrounding whitespace or a non-ascii digit is rejected, and the parts still pass through `init(year:month:day:)`); `init?(daysSinceEpoch:)` rejects a count outside the band. `weekday` is `0` = Sunday through `6` = Saturday (`1970-01-01` is a thursday, 4); `days(to:)` is signed (`other - self`); `addingDays(_:)` answers nil when the result leaves the band or overflows. `isoString` is the zero-padded `YYYY-MM-DD` spelling and `description` is `isoString` |

### the 11.0 seam identities

the 10.0 surface typed what the render path names; 11.0 types what the *seam*
names. every one is a value, and every one keeps its wire form, so adopting a
type never moves a byte.

| Type | Shape | Description |
|---|---|---|
| `IslandHandle` | `name`, `assetURL`, `capabilities`, `resizes`, `isGrantable`; `init(name:assetURL:capabilities:resizes:)`, `assetURL(for:)`, `componentToken(region:)`, `componentID(region:)` | one capability island's identity as a value. `assetURL` defaults to `/__assets/webui-<name>.wasm`; `componentID(region:)` folds the handle with the engine's region key, so a region's event identity is a property of the declaration |
| `RoomID` | `rawValue`, `isEmpty`; `init(_:)`, `init(namespace:name:)` | one collaboration room: the scope a document's op log, subscribers and idle clock are keyed by. opaque on the wire |
| `RoomScope` | `static var namespace: String`, `var roomName: String`, `roomID` | the compile-time room vocabulary a workspace conforms to; `roomID` is `<namespace>:<name>`, so two `main` rooms cannot collide |
| `StorageKey` | `storageName`; `StorageKeyName` concrete | a client-side storage key, `sk-` + 8 base36. the mint is idempotent, so a page and an island derive the same key from the same seed |
| `DragGroup` | `groupName`; `DragGroupName` concrete | the board a draggable element belongs to, `dg-` + 8 base36 |
| `SubjectID` (`WebUIAuth`) | `rawValue`; `init(_:)` | the backend's stable identifier for one authenticated subject; `Identity.subjectID` is the typed door and `Identity.init(subject:roles:)` its twin |
| `UploadSessionID` (`WebUIServer`) | `value`; `init(_:)` | one resumable upload session — 16 random bytes as hex, unguessable by construction |
| `ExtensionID` (`WebUIServer`) | `value`; `init(_:)` | one page's extension manifest; the door keeps it from being confused with the title or the source url |
| `SSEEventID` (`WebUIServer`) | `value`; `init(_:)` | one server-sent event's `id:` line, which the client echoes as `Last-Event-ID` |
| `CSRFScope` (`WebUI`) | `scopeName`; the `RawRepresentable` `String` default | the form action a csrf token is bound to. `String` deliberately does **not** conform, so the string doors stay for an unmigrated caller without a raw string being silently accepted |
| `PageScope` (`WebUIDesignSystem`) | `name`; one static member per shipped page; `allCount` (`package`) | the build-generated page catalog from `designer/assets/page-scopes.txt`, so a page names `PageScope.blocksIndex` instead of the string `"blocks-index"`. distinct from `WebUIHost.PageScope`, the task-local the hosted render installs |

### the surface palette

a canvas frame's colours were hardcoded light-only `RGBA8` literals in every
renderer, so a dark page drew a light canvas. 11.0 resolves the same `ColorToken`
cases the dom styles are written against:

| Type | Shape | Description |
|---|---|---|
| `ThemeAppearance` | `.light`, `.dark`; `themeAttribute: String?`, `isDark` | the two appearances the sheet defines. `themeAttribute` is `nil` for light — the sheet spells it `:root`, so a renderer writes no attribute rather than `data-theme="light"` |
| `ColorToken.rgba(for:)` | `func rgba(for appearance: ThemeAppearance) -> RGBA8` | the token's resolved colour, pinned 1:1 to the sheet's `--color-*` declarations. both branches are exhaustive, so a new `ColorToken` case cannot be added without naming its dark value |
| `SurfacePalette` | `appearance`; `background`, `backgroundRaised`, `backgroundInset`, `border`, `borderStrong`, `text`, `textMuted`, `accent`; `init(appearance:)`, `color(_:)`, `translucent(_:alpha:)` | the eight surface colours one renderer draws with, resolved once per frame. a plain value — eight `RGBA8`s and the appearance, no references and no heap. `SurfacePaletteParityTests` parses `design-system.css` and pins the transcription |

### ContentSecurityPolicy

| Type | Shape | Description |
|---|---|---|
| `ContentSecurityPolicy` | `init()`, `init(_ directives: [CSPDirective: [CSPSource]])`; `subscript`, `add(_:to:)`, `remove(_:)`, `names(_:)`, `isEmpty`, `render(nonce:)`, `render(nonce:wasm:)` | a policy as typed directives and sources. the render order is `CSPDirective.allCases` order, so construction order never moves the bytes; a nonce is appended to `script-src`; `render(nonce:wasm: true)` folds `.wasmUnsafeEval` into `script-src` once (the typed `HTMLDocument` path passes `wasm:` automatically when the client mounts a wasm capability) |
| `CSPDirective` | 15 cases (`defaultSrc` … `upgradeInsecureRequests`) | the directive names, in canonical order |
| `CSPSource` | `.selfSource`, `.none`, `.unsafeInline`, `.unsafeEval`, `.wasmUnsafeEval`, `.strictDynamic`, `.nonce(String)`, `.scheme(String)`, `.host(String)` | one source; `rendered` is its policy token (`'wasm-unsafe-eval'` for `.wasmUnsafeEval`) |

`HTMLDocument(typedContentSecurityPolicy:)` is the consumer door; it wins over
the string policy and nothing merges into it.

### DocumentManifest and the harvest

| Type | Shape | Description |
|---|---|---|
| `DocumentManifest` | `styles: [Style]`, `compiledStyles: CompiledStyleSheet`, `islands: [IslandDescriptor]`, `usesIcons: Bool`, `usesDesignSystem: Bool`; `withoutStyles() -> DocumentManifest` | what one render walk recorded: styles deduped by token in first-seen cascade order, the compiled sheet, island mounts in first-seen order, and the two framework-markup flags; `withoutStyles()` drops the style half (styles, compiled sheet, token set) and keeps the islands/features/flags. **host-only** (`#if !hasFeature(Embedded)`) — the embedded build has no manifest type and the embedded walk takes none |
| `RenderedBody` | `markup: UnsafeMarkup`, `manifest: DocumentManifest`; `init(markup:manifest:)` (manifest defaults empty); `inPageRegion() -> RenderedBody` | one rendered body and the document facts the same walk harvested, in one value — the typed door a render pass (`HostedDocument.renderedBody`, a scene loop) hands its document. `UnsafeMarkup.trusted` is public, so this is a typed wrapper (the manifest travels with the bytes), not a capability. deliberately **not** a `View`: `WebUIDocument(rendered:)` reads the manifest this value carries while a `@ViewBuilder` body would drop it, so the rendered door is the one document spelling for a pre-rendered body; `inPageRegion()` wraps the bytes in `WebUIServer.pageRegion` unless they already carry it. host-gated beside the manifest it carries |
| `WebUIServer.strippingDuplicatePageRegion(in:)` | `static func strippingDuplicatePageRegion(in html: String) -> String` | collapses a duplicate page region — a body that already carries the `pageRegion` marker is returned as one region, so a delivered page ships exactly one. the helper behind `RenderedBody.inPageRegion()` and the stateful loop's region wrapper; a custom `DocumentBuilder` uses it when re-emitting a pre-rendered body |
| `ViewNode.render(into:harvesting:)` | `func render(into buffer: inout HTMLBuffer, harvesting manifest: inout DocumentManifest?)` | the fused walk: write the bytes and record what was written (styles, island mounts, flags). **host-only** (`#if !hasFeature(Embedded)`) — the embedded build takes no manifest at all: it has the non-harvesting `render(into:)` / `renderChunk`, and the harvesting overloads (`render(into:harvesting:)`, `render(into:seedScope:harvesting:)`, `renderChunk(harvesting:)`) exist only on the host, so there is no "`nil` manifest" wasm path to pass |
| `IslandDescriptor` | `init(name:entryURL:capabilities:resizes:)`; `assetURL(for:)` | one island mount: the grant name, the artifact url (defaults to `/__assets/webui-<name>.wasm`), the hostcall capability set and the resize flag. **host-only** (`#if !hasFeature(Embedded)`) |
| `Island.Styles` / `InteractiveIsland.Styles` | `associatedtype Styles: StyleScope = EmptyStyleScope` | the island's closed style catalog; `IslandView` reads it once and wraps the mount node in a `styleScope` catalog |

the walk is the replacement for the deleted bytes scans: `declaredIslandNames`
is gone, and the framework-markup diagnostic reads `usesIcons` /
`usesDesignSystem` instead of `body.contains("class=\"icon\")`. a
pre-rendered body never went through a walk, so the string `diagnostics(body:)`
door tokenizes the `class` attribute itself.

the raw-render lost-styled-class diagnostic (`RenderEnvironment.lostStyledClassInRawRender`,
warn-once as `raw-render-styled-class`) reports only a whole `class=` token of
the styled shape (`w-` + eight base36) that no rule recorded in the pass's
`DocumentManifest` declares — a class the site's own attribute bag harvests or
a catalog beside the subtree records is answered by the served sheet and does
not warn. with no manifest in flight (a plain `render(into:)` / `.markup`
render), the site's own attribute bag is the declared set; a token the bytes
name that neither declares still reports once. the verdict is taken at the end
of the walk, so a catalog recorded later in the same pass still answers a token
an earlier site wrote.

## WebUIDesignSystem

### WebUIDocument

`HTMLDocument` variant that ships the design system: the shared sheet
(`designer/assets/design-system.css`, 176 `:root` custom properties, wrapped in
`@layer webui, webui.utilities`) plus `LayoutStyles.complete`, minified once into
`DesignSystemAssets.minifiedCss` and linked (or inlined) as the content-addressed
`/__assets/css.<sha256>`. the served bytes carry no comments. see
`Documentation/DESIGN_SYSTEM.md` for the cascade, the token catalog, and the
theming surface.

because every framework rule is layered, **a page's own css wins without
specificity games**: `rawStyles`, an app stylesheet, and the theme sheet are
unlayered, so they outrank the framework by cascade origin — `!important` and
selector-weight escalation are never required.

`stylesheetURL` defaults to the content-addressed design-system sheet
(`DesignSystemAssets.stylesheetURL`), so a `WebUIDocument` page is styled out of
the box; core `HTMLDocument` defaults it to nil (it takes no design-system
dependency) — a host on the core path wires both sheets itself, and gets a
logged diagnostic when it does not. `themeStylesheetURL` is the slot for a host
sheet that must win collisions against the base.

accepts `theme: WebUITheme = .standard` — a themed document appends the theme's
css (`:root` overrides + app rules, unlayered) after the design sheet.
`.standard` (the default) contributes nothing and renders byte-identical to the
unthemed document.

accepts `checkClasses: Bool = false` — when true the rendered document is
scanned against the shipped sheet and every undefined class is routed through
`HTMLClassValidator.onUndefined` (a dev-time guardrail: a typo'd class
currently renders silently unstyled). see the `HTMLClassValidator` section
below for registering inline-styled class families (e.g. `chart__*`) and
allowlisting page-scoped classes.

also accepts `locale: String?`, `strings: WebUIStrings?` (the string catalog the
render binds into `RenderContext.localized` — the catalog carries the framework's
own accessible names, e.g. `imageViewer` for a modal `WebUILightbox` with no
label or caption, and `skipToContent`/`primaryNavigation` for the `WebUIAppShell`
skip link and nav landmark), `dir`/`direction` (the
`<html dir>` attribute), `pageScope: PageScope?` (the generated page catalog),
and `scheme: String?` (the `data-scheme` attribute for a scoped theme).

a stateful page sets its catalog per render instead: `StatefulPage.localization(for:)`
answers a `WebUILocalization?` from the state the loop is about to render, and
the loop installs it (`RenderContext.$documentLocalized` around the body walk and
the same catalog on the pass's `RenderContext.localized`) **before** the body
renders — so the first render already speaks the locale and no body-side
`withValue` wrapper is needed.

`WebUIDocument` also takes a rendered body: `init(title:runtimeConfig:includeRuntime:rendered:)`
(`title` defaults `"WebUI"`, `includeRuntime` `true`). `rendered` is a
`RenderedBody` — the bytes a render pass produced and the manifest its walk
harvested — installed verbatim as the body; `resolvedBody()` answers that
manifest, so `render(into:)` folds exactly what an equivalent `@ViewBuilder`
body document folds from its own walk: the compiled `@layer host` sheet, the
island mounts (capabilities, `islandURLs`, the `ClientBoot` fold and the
`'wasm-unsafe-eval'` grant that follows), and the style tokens `checkClasses`
treats as declared. a rendered-body document emits the same bytes as the
`@ViewBuilder` body document for the same body, and `harvestedManifest` reports
the manifest it was handed. `RenderedBody` is **not** a `View`:
`WebUIDocument(title:) { doc.renderedBody }` does not compile, so a builder
body can never wrap a pre-rendered body and silently drop its manifest — a
page region around a rendered body is `doc.renderedBody.inPageRegion()`.
a document that declares no locale/dir/direction of its own takes `<html lang
dir>` from the pass's catalog (`RenderContext.documentLocalized`: the leased
catalog of a `.viewStateful` scene, or `HostedDocument.localized` applied by
`plainDocument`/a rendered scene document), so `localization(for:)` is one call
for both the body and the document.

the canonical typed-body door is the lean 4-parameter init:

```swift,illustrative="type-signature excerpt — WebUIDocument lean initializer"
public init(
    title: String = "WebUI",
    runtimeConfig: RuntimeConfig? = nil,
    includeRuntime: Bool = true,
    @ViewBuilder body: () -> some View
)
```

the lean `ViewNode` door sits beside it — one body, no closure:

```swift,illustrative="type-signature excerpt — WebUIDocument ViewNode initializer"
public init(
    title: String = "WebUI",
    runtimeConfig: RuntimeConfig? = nil,
    includeRuntime: Bool = true,
    body: ViewNode
)
```

the node becomes the designated `bodyNode` exactly as the `@ViewBuilder` door stores
one, so a builder that already answers a `ViewNode` (a `ViewSceneDocument` closure, a
`ForEach` over data) hands it over without the 26-parameter forwarding initializer. the
two lean doors cannot meet at a call site: one takes a closure, the other a node.

every other document field is a copy-returning modifier — each answers a new
`WebUIDocument` with one field replaced, never mutating the receiver; a second
call for the same field replaces the first (list fields included: the last
`.stylesheets(…)` / `.rawStyles(…)` is what the page ships, so a repeat is
idempotent). `.locale` is the one call that sets three fields together; it
mirrors the typed `direction` into `dir`.

| modifier | field | note |
|---|---|---|
| `.theme(_:)` | `theme` | the inline theme sheet (`.standard` contributes nothing) |
| `.locale(_:strings:direction:)` | `locale` / `strings` / `direction` (+ `dir` when `direction` is given) | one call for the localization fields; a nil `direction` (the default) leaves the document's direction untouched, so `.dir("rtl").locale("fr")` keeps `rtl` |
| `.clientFeatures(_:)` | `clientFeatures` | explicit client feature bits, unioned with the body walk and manifest (see below) |
| `.stylesheets(_:)` | `styleSheets` | host sheets, emitted after the framework sheet and the theme; replaces |
| `.pageScope(_:)` | `pageScope` (+ `stylesheetURL`) | the typed scope wins; the sheet url becomes `DesignSystemAssets.stylesheetURL(for:)` |
| `.head(_:)` | `headContent` | typed `HeadContent`, rendered with the render nonce |
| `.head(raw:)` | `head` | raw `<head>` markup, verbatim (escape hatch) |
| `.contentSecurityPolicy(_: ContentSecurityPolicy)` | `typedContentSecurityPolicy` | typed policy, rendered with the render nonce (`policy.render(nonce:wasm:)`, the `wasm` flag auto-folded from the rendered body's wasm grants); wins over the string door |
| `.contentSecurityPolicy(raw:)` | `contentSecurityPolicy` | raw policy string (legacy door; labeled `raw:` so a string literal cannot pick it by accident) |
| `.bodyAttributes(_:)` | `bodyAttributes` | `<body>` attributes, verbatim |
| `.checkClasses(_:)` | `checkClasses` | dev-time undefined-class validation; the modifier's `enabled` defaults `true` (the document's stored default is `false`, so the lean init without the call stays off) |
| `.scheme(_:)` | `scheme` | `data-scheme` on `<html>` |
| `.themeStylesheet(_:includesAppStyles:)` | `themeStylesheetURL` (+ `themeSheetIncludesAppStyles`) | content-addressed theme sheet to LINK (skips the inline theme); `includesAppStyles: true` also omits the harvested inline styles — 0 B inline — while keeping the island manifest, capability grant, `.islands` shard and wasm CSP folded (use when a host stylesheet owns the page css) |
| `.inlineHarvestedStyles(_:)` | `inlineHarvestedStyles` | `false` suppresses the harvested inline styles unconditionally (the island/feature manifest is still folded) |
| `.rawStyles(_:)` | `rawStyles` | raw css payloads (replaces) |
| `.lang(_:)` | `lang` | `<html lang>` (the catalog locale wins when set) |
| `.dir(_:)` | `dir` | raw `<html dir>` (`ltr` / `rtl`); the typed direction wins |
| `.stylesheetURL(_:)` | `stylesheetURL` | clears a typed page scope; `nil` inlines the sheet |
| `.styleSharding(_:declaring:)` | `styleSharding` | how the page links the design-system sheet: `.full` (the default) links the content-addressed full sheet, unchanged; `.automatic` prunes the sheet to the classes the rendered body declares plus the engine vocabulary, the flat runtime-state classes and the keyed runtime-state families whose witness the body declared, registers the shard under its content address and links that shard alone (an explicit `.stylesheetURL(nil)` still inlines). `declaring:` (defaulted `[]`) names the design-system classes a fragment branch can put on screen without them appearing in the first paint — a dialog pane (`modal`, `modal__header`, `modal__body`), a drawer, a command palette, an accordion body — unioned into the body's declared classes before the prune; existing `.styleSharding(.automatic)` call sites compile unchanged. the typed overload takes any `Sequence` of `SheetClassToken` (the generated `SheetClass` vocabulary — `[SheetClass.modal, SheetClass.modalHeader]`, `Set<SheetClass>`) and forwards to the same implementation, so a misspelt class is a compile error instead of a silent full-sheet fallback; the `Set<String>` form stays for runtime-derived names |
| `.clientMode(_:)` | `clientMode` | the `ClientBoot` the engine boots with |
| `.contentSecurityPolicyExtras(_:)` | `contentSecurityPolicyExtras` | raw directives merged per name into the effective policy |
| `.contentSecurityPolicyCapabilities(_:)` | `contentSecurityPolicyCapabilities` | capabilities contributing their own directives |

`WebUIDocument(title:) { … }` and `WebUIDocument(title:, body:) { … }` both
resolve to the lean init (the legacy builder init has more defaulted parameters,
so the lean one wins the overload).

`clientFeatures` is a stored `ClientFeatures?` forwarded to
`HTMLDocument(clientFeatures:)`: the explicit bits are unioned with the
features the body walk and the rendered-body manifest harvest
(`ClientAssets.resolved`), so a deferred or fragment-rendered control's marker
does not have to be in the page's own walk. the union selects the content
addressed client shard (`ClientAssets.shard(for:)`), linked in the head beside
the config meta. a nil `clientFeatures` keeps the harvest-only behaviour.

**sheet sharding.** `StyleSharding` (`.full`, the default, and `.automatic`) is
the sheet's reachability door: every document init stores `.full`, so a document
that names nothing is byte-identical to before; `.styleSharding(.automatic)` —
the one door — prunes the sheet to the classes the rendered body declares
through `DesignSystemAssets.stylesheetURL(declaring:)`, registers that
shard under its content address and links it alone. `styleSharding(_:declaring:)`
takes an optional set of design-system classes that a fragment branch can put on
screen without them appearing in the first paint (a dialog pane — `modal`,
`modal__header`, `modal__body` — a drawer, a command palette, an accordion
body); they join the body's classes before the prune. the typed overload takes
any `Sequence` of `SheetClassToken` (e.g. `[SheetClass.modal, SheetClass.modalHeader]`
or `Set<SheetClass>`) and forwards to the same prune, so a misspelt class cannot
compile; the `Set<String>` overload stays for runtime-derived names. the used-class set is the
declared classes plus `HTMLClassValidator.engineClasses` plus the internal
runtime table: the flat `DesignSystemAssets.runtimeStateClasses` (31 tokens —
`tr--selected`, `tr--expanded`, the `empty-state` family
`empty-state`/`__icon`/`__title`/`__message`, `fill-slot`, `icon`, the `typing`
family `typing`/`typing--inline`/`typing__dot`, the `validation` family
`validation`/`--success`/`--warning`/`--error`/`__icon`/`__text`, the accordion
appearances `accordion--card`/`accordion--ghost` and the whole `inline-edit`
cycle) and the keyed `runtimeFamilyClasses` (43 witness keys: `table` and
`table__row` → the table's row state, detail, expand/select siblings, literal
prop variants and empty-row family; `avatar-stack` → the overlapping avatar
roster; `button`, `badge`, `chart`, `stat`, `wizard`, `card`, `ring`, `tree`,
`date-picker`, `tag`, … → the literal-emitted variant/state classes of that
resting stem, paid only when the declaration carries the witness). the
framework's own components apply those only after the first render or for a
later prop/state (a selected/expanded table row, the zero-row and pushed empty
state, an initially empty avatar stack, a typing indicator, a validation verdict,
a button `--success`, a badge tone/dot, a chart empty/area/line mark, a stat
sparkline, the inline-edit cycle), so every declared shard carries their rules
and the guard ships no full-sheet fallback when the state appears. one internal
derivation (`usedClasses(declaring:)`) feeds the memo key and the prune, so the
two can never disagree. the pruned
shard is memoised per declared class set, so a steady page pays one prune for
the process. the
sheet record behind it is `DesignSystemAssets.Sheet` — `tag` (the content address
that rides the url), `name`, `css`, `gzip`, `brotli`, `url`
(`/__assets/css.<tag>`), `classes: Set<String>` (the class vocabulary the sheet's
rules style, derived from the bytes at construction) and `fallbackURL` (the
content-addressed url of the full sheet, for the server-side guard that links it
when a fragment names a class the shard cannot style). the declared-sheet memo is
bounded at **64** entries (the package `defaultMaxDeclaredSheets`): admitting a
declaration past the bound evicts the least-recently-used declared shard from the
memo and the registry, and its tag then answers `nil` from `sheet(tag:)` — a stale
link falls back to the full sheet rather than the process growing without limit.
`fullSheet` and the build-time shards are pinned and never evicted. `DesignSystemAssets.sheet(tag:)`
answers the registered sheet for a `/__assets/css.<tag>` request (`nil` for an
unknown tag; the server falls back to the full sheet), `DesignSystemAssets.fullSheet`
and `.shards` are the build-time records, and `stylesheetURL(declaring:)` /
`stylesheetURL(declaringClassesIn:)` are the declare-and-get-url doors. an empty
declaration still prunes (structural + engine + flat runtime-state classes) rather
than linking the full sheet; the build-time page shards (`designer/assets/page-scopes.txt`)
prune through the same table: `CSSRulePruner.runtimeUsedClasses(declaring:)`
unions the scope's declared classes with the flat set and the keyed families its
witnesses name, so a build-time shard carries the same families a render-time
declaration would.

**class-exact reachability and the literal family table.** `CSSRulePruner` keeps
a rule when every class its selector names is reachable and drops the rest;
`Reachability` is class-exact — declaring `button` reaches the `button` rules
and nothing else (no BEM stem closure over `__` or `--`). `card` used keeps the
`.card` rules and the card literal family (`card--elevated`, …); `.card__title`
is kept only when `card__title` is declared (it is a resting SheetClass child
the framework does not literal-emit, so no family pulls it).
`Reachability.stems` / `stem(of:)` stay as the family-stem vocabulary for source
compatibility but `contains(_:)` no longer consults them. every literal-emitted
class token in `Sources/WebUIDesignSystem/*.swift` (141 tokens) is reachable
through the flat set or a keyed family whose witness is declared; the canonical
table lives in the wire leaf (`CSSRulePruner.runtimeFlatClasses` /
`runtimeFamilies`) so the build-time page shards and the render-time door share
one derivation, and the census in `StyleShardingTests` fails when a new literal
token is unclassified. the representative blocks-dashboard
`.automatic` shard prunes to 39,376 raw of the 253,515 full sheet (84.5%).

the server-side guard (`WebUIServer`, internal) records the shard a session's
document linked and, on the first fragment that names a class the shard cannot
style that the full sheet can (a `class` attribute or a `setAttr(name: "class")`
/ `toggleClass(name:)` op), inserts one `<link rel="stylesheet"
href="<Sheet.fallbackURL>" data-webui-shard-fallback>` as the first child of the
fragment's root — once per session (a class-op miss adds a link-only `.append`
companion fragment instead); a full-sheet page is never guarded and a tokenless
render records no guard state. the kernel's fragment sanitizer admits that link
(a `<link>` is allowed only with `rel="stylesheet"` and a content-addressed
`/__assets/css.<sha256>` href; every other `<link>` stays refused) and the kernel's
apply path (`replaceElement`, `appendChildFragment`, `morphElement`,
`islandMorphInto`) hoists it into `document.head` (once per href), so the link
lives in the head and no later patch to the region can strip it. `Sheet.classes`
decodes css escapes in selector class tokens (`sm\:flex` → `sm:flex`) and reads
`:is()`/`:where()` argument classes; a class inside `:not()`/`:has()` stays out of
the vocabulary.

the legacy 24-parameter builder init (`init(title:body:head:…scheme:)`) and
the `body: ViewNode` init (`init(body:title:…scheme:)`) are kept as documented
forwarding overloads so existing call sites keep compiling; the 4-parameter
lean init + the fluent modifiers is the spelling new code uses. they carry **no**
`@available(*, deprecated)` marker: the zero-legacy census
(`ZeroLegacySurfaceTests`) pins `Sources/` at zero deprecated declarations, and
`Documentation/MIGRATION_NEXT.md` names the legacy doors. the rendered-body init
(`init(title:runtimeConfig:includeRuntime:rendered:)`) chains the modifiers like
the lean init.

### HTMLClassValidator

dev-time guardrail for the string seam: answers "which classes on this html
are not defined in the shipped sheet".

| API | Role |
|---|---|
| `HTMLClassValidator.definedClasses(css:)` | every class selector the sheet declares (cached; explicit `css` bypasses the cache) |
| `HTMLClassValidator.undefinedClasses(in:extra:)` | class tokens on `class="…"` attributes that are neither in the sheet, nor matching a registered prefix, nor in `extra` |
| `HTMLClassValidator.report(html:extra:)` | run the scan and route each undefined class through `onUndefined` once; returns the report |
| `HTMLClassValidator.onUndefined` | `@Sendable (String) -> Void` hook hosts wire to their logger or a test assertion |
| `HTMLClassValidator.registerKnownPrefix(_:)` | mark a family as framework-defined (inline-styled, no sheet rules). the `chart__*` prefix is pre-registered |

### Theme

per-page (or per-scheme) custom aesthetics on top of the shipped design system,
without a fork of the framework css. the emitted theme css is **unlayered**: it
outranks the layered base sheet, and in turn loses to the app's own css.

| Type | Role |
|---|---|
| `DesignToken` | generated enum of the 176 `:root`-scoped tokens from `design-system.css` (the only custom properties a later `:root` override can restyle). **generated into the `WebUIDesignSystem` target** (`DesignTokens+Generated.swift`) so the client build can reference it without rawdog. case name = camelCased css name (`color-primary-solid` → `.colorPrimarySolid`), `rawValue` = the exact kebab name, `cssVariable` = `--<rawValue>`. component-scoped custom properties (`.btn { --btn-bg: … }`) are excluded by construction — restyle those via a theme's `rules`. |
| `ThemeMode` | `.automatic` / `.light` / `.dark`. a fixed mode emits `color-scheme:`; `.automatic` emits nothing and follows the OS. (renamed from `ColorScheme` — which is the name an app gives its *own* scheme type.) |
| `ThemePalette` | one mode's overrides: `tokens: [DesignToken: String]` + `customTokens: [String: String]` (app-invented `--name` keys). `.overlaying(_:)` merges per key. |
| `WebUITheme` | `palette`, `dark` (the dark override palette), `defaultMode`, `rules: [CSSRule]` (escape hatch, last resort), `aliases: [TokenAlias]`. `.standard` is the empty theme; `.overlaying(_:)` merges per palette; `stylesheet(scope:compression:)` renders deterministically (declarations sorted by css name, so the bytes are stable and cacheable; `compression` is `.none` by default, `.minified`, or `.lightDark` folding matching light/dark token pairs into `light-dark()`). |
| `ThemeSheetCompression` | `.none` / `.minified` / `.lightDark`; `ThemeSheet(theme:mode:compression:)`, `ThemeSheet(theme:compression:)` and the `DesignTheme` init take `compression:` | how a theme sheet is rendered: `.none` is byte-identical to 15.0.0, `.minified` runs the css minifier, `.lightDark` folds light/dark pairs into one `:root` block with `color-scheme: light dark` and `light-dark(…)` (comma-bearing pairs fall back to the media pass) and minifies |
| `ThemeScope` | `.root` (one theme on `:root`, the default) or `.attribute(id:)` (scoped to `:root[data-scheme="<id>"][data-theme="light\|dark"]`, so one page can ship every scheme). |
| `TokenAlias` | `TokenAlias("--bg", .colorBg)` — an app's own property name bound to a token; emits the indirection `--bg: var(--color-bg)`, so a token override updates every alias and a typo is a missing enum case. |
| `WebUIThemeProvider` | protocol with `static var theme: WebUITheme` plus identity (`themeID`/`themeLabel`/`themeSwatch`, all defaulted), so a hand-written conformer compiles for free. |
| `ThemeCatalog` | `static var all: [any WebUIThemeProvider.Type]` + `static var defaultTheme`, with `entries` / `stylesheet()` / `theme(for:)` rendering the whole set — what a client-side switcher renders from. |
| `@Theme` | attached macro: turns a struct of `static let` members into a `WebUIThemeProvider`. reserved members `palette`, `dark`, `defaultMode`, `rules`, `aliases`, `customTokens` map to the axes of `WebUITheme`; `base` comes from `@Theme(base:)`, which layers the declared overrides over another provider, per palette; every other `static let <name> = <value>` is a token override whose member name must be a `DesignToken` case (compile error otherwise). |
| `@Wired` | **deprecated** in 5.0.0, **removed** in 6.0.0 — peer marker (empty expansion) on an `async` handler func returning `[FragmentUpdate]`; the enclosing `@WireGroup` member macro read the markers and emitted one `router.register(...)` per handler, in declaration order, under `wireGroup_<name>(_ router:)`. duplicate id inside a group was a compile error; non-func, non-`async`, or wrong-return were diagnostics. replaced by the render-time doors (`.onClick(id:perform:)`, `.control(id:on:perform:)`, `.onAction(_:)`). |
| `@WireGroup` | **deprecated** in 5.0.0, **removed** in 6.0.0 — member macro generating one `wireGroup_<name>(_ router:)` registrar on the host (struct, class, or extension) from the `@Wired`-annotated func members it saw. group name must match `[a-z][a-z0-9_]*`; an empty group warned. one registration per annotated handler, declaration order. |
| `@HTMLComponent` | member macro on a `struct` that replaces the three-initializer + private `Content`-enum ceremony with one attribute declaration: one init per content case, every stored property a shared parameter (order and defaults preserved), computed properties skipped. every `.builder` case is stored as `ViewNode` and takes `@ViewBuilder <case>: () -> ViewNode`; the host declares no child-view generic (a leftover `<Views: View>` is a diagnostic with a fix-it). |

```swift
import WebUI
import WebUIDesignSystem

// the host's own base provider — any `WebUIThemeProvider`
@Theme
struct Nexus {
    static let colorPrimarySolid = "#0B7285"
}

// a scheme that layers its own overrides on top of it
@Theme(base: Nexus.self)
struct Poseidon {
    static let defaultMode = ThemeMode.dark
    static let customTokens = ["--chat-user-bubble": "#2a2a2e"]
    static let rules: [CSSRule] = [CSSRule(".chat-bubble", [.cornerRadius(.lg)])]
    static let aliases = [TokenAlias("--bg", .colorBg)]
}

let page = WebUIDocument(
    title: "My App",
    body: { VStack { Text("hello") } },
    theme: Poseidon.theme
)
```

a dynamic overlay rides on top of a static theme:

```swift
let userAccent = "#4f8cff"
let doc = WebUIDocument(
    title: "My App",
    body: { VStack { Text("hello") } },
    theme: Poseidon.theme.overlaying(
        WebUITheme(palette: ThemePalette(tokens: [.colorPrimarySolid: userAccent]))
    )
)
```

a scheme *set* ships as a catalog, and the catalog serializes to the client as
data (`WebUITheme`/`ThemePalette`/`ThemeEntry` are `Codable`):

```swift,illustrative="abridged excerpt — placeholder theme list"
enum SchemeCatalog: ThemeCatalog {
    static var all: [any WebUIThemeProvider.Type] { [Poseidon.self, …] }
    static var defaultTheme: any WebUIThemeProvider.Type { Poseidon.self }
}
```

`.standard` contributes nothing: a page themed `.standard` renders byte-identical
to an unthemed one. catalog integrity (unique ids, a default that is a member,
every `base` resolving) and the emitted scope shape are pinned by the theme
suites.

### Components

components are non-generic over content: content parameters take `@ViewBuilder` →
`ViewNode`, so `WebUICard { … }` has one type and `WebUICard<VStack<Text>>` is
not a spellable type any more (a few carry an id-type parameter: `List<ItemID>`,
`TabView<ID>`, `MenuItem<ActionID>`). the containers that used to be generic on
their content (`WebUICard`, `WebUITooltip`, `WebUIToastStack`, `WebUIHoverCard`,
`WebUIDropdown`, `WebUIPanel`) decide their has-content branches from
`!node.isEmpty` at init; the core controls (`Dialog`, `Drawer`, `Popover`,
`Menu`, `DisclosureGroup`, `LabeledContent`, `ControlGroup`, `List`) take
content the same way.
a per-child or reverse-order component still takes an explicit erased bag where
the data demands it: only `WebUITable` keeps `[any View]` parameters (`rows`,
`footer`, `rowDetails`), each marked `// erased: <reason>`; every other
collection door is `[ViewNode]` (`WebUIMessageScroller.content`,
`WebUICarousel.slides`, `WebUIPanel.actions`, `WebUIItem.actions`).

`@HTMLComponent` stores `private let <case>: ViewNode` per `.builder` case. a
host that still declares `<Content: View>` / `<Views: View>` is a diagnosed
error with the fix-it "remove the generic parameter clause and any `where`
clause" — see `Documentation/DESIGN_SYSTEM.md` and `Documentation/MIGRATION_5_0.md`.
the `@StyledElement` macro that generated a component's shape was retired in
12.0: a structured component is now a hand-written `View` over `Element`/`Div`
(§8 of `Documentation/MIGRATION_12_0.md`).

the core controls (12.0's canonical set):

| Component | Key Parameters |
|---|---|
| `Button` | title or `@ViewBuilder` label; `id`, `class`, `type` (`.button`/`.submit`/`.reset`), `disabled`, `name`, `routing`, `action` (typed `RefreshAction` — self-wires under `id`), or `outcome: OutcomeHandler` on the title and builder-label inits (handler's own `HandlerOutcome` returned as-is); styled with `.buttonStyle(.primary/.secondary/.outline/.ghost/.danger/.success/.warning)` and `.controlSize(.sm/.md/.lg)` |
| `TextField` | `_ prompt`, `value`/`text` (`Binding<String>`), `id`/`id: some DOMTarget`/`id: ElementID`, `type` (`InputType`), `disabled`, `class`, `control` |
| `SecureField` | as `TextField`, `type` defaults to `.password` |
| `Slider` | `value` (`Double` or `Binding<Double>`), `in: ClosedRange<Double>`, `step`, `id`, `disabled`, `onChange` |
| `Toggle` | `_ title, isOn: Binding<Bool>` or the headless slot door (`id`, `isOn`, `value`, `ariaLabel`, `disabled`, `labelClass`, `trackClass`, `knobClass`, `inputClass`, `noRestore`, `caption`, `control`, `onChange`); `.toggleStyle(.switch/.checkbox/.button)` |
| `Stepper` | `_ title`, `value`, `in:` (advisory range), `size`, `id`, `onChange` |
| `ProgressView` | `value` (0…1), `tone`, `showLabel`, `size`, `label`, `sublabel`, `indeterminate`, `ariaLabel`; `.progressViewStyle(.linear/.circular)` |
| `TabView` | `tabs: [Tab(id:label:closable:)]`, `activeTab`, `id`, `onSelect` (typed `(me, tabID)`), `.tabViewStyle(.content/.windowStrip)` |
| `Dialog` | `id`, `titleID` (or `id: some DOMTarget` and the derived `Title`), `overlayClass`, `cardClass`, `initialFocusID`, `content` |
| `Drawer` | `target: some DOMTarget` / `target: ElementID`, `title`, `class`, `style: DrawerStyle`, `onDismiss`, `content`, `footer` |
| `Popover` | `id`/`root:`, `class`, `openSerial`, `focusReturn`, `placement`, `anchorID`, `content` |
| `Menu` | the data door `items: [MenuItem<ActionID>]`, `target`, `class`, `openSerial`, `roving`, `header`, `search`, `panel`, `placement`, `cursor`, `extraClass`, `style: MenuStyle`, `onSelect`; or the container door `id`/`root`, `class`, `openSerial`, `roving`, `control`, `content` |
| `MenuItem` | label, action, icon, shortcut, disabled, avatar, hint, active, destructive, submenu, separator, section, submenuItems |
| `DisclosureGroup` | `_ summary`, `isExpanded`, `id`, `summaryClass`, `contentClass`, `content`; fluent `.onToggle(_ handler: @escaping OutcomeHandler)` wires the native `toggle` event under the disclosure's identity (no id mints one) |
| `ControlGroup` | `@ViewBuilder content` |
| `NavigationStack` | `brand`, `links: [Link]`, `sticky`, `search`, `mobileMenu`, `mobileMenuLabel`, `id`, `onNavigate`, `actions` |
| `LabeledContent` | `label`, `controlID`, `required`, `note`, `noteKind`, `count`, `helper`, `helperIsError`, `content` |
| `List` | `items: [Item(id:title:subtitle:meta:icon:)]`, `selectedID`, `id`, `onSelect` |
| `DatePicker` | `month`, `weekdays`, `days: [Day]`, `id`, `onChange` |
| `Divider` | — |

the design-system components that remain:

| Component | Key Parameters |
|---|---|
| `WebUICard` | elevation (.flat/.outlined/.elevated), interactive (Bool), horizontal, hover, compact, disabled, id, eyebrow, title, description, headingLevel (`HeadingLevel?`; renders the title on a real `<h2>`/`<h3>` with `card__title`), lead (`String?` → `<p class="card__desc">`), headerIcon, media, mediaBadge, text, footerMeta, content. a titled card (`title` non-empty) renders its root as `<section class="card …">`; an untitled card stays `<div>` |
| `WebUIPanel` | `title`, `subtitle: String? = nil`, `id: String? = nil`, `edge: PanelEdge = .leading`, `actions: [ViewNode] = []`, `content`. the root is `<section class="panel …">`; a non-empty `title` adds `aria-label="<title>"`, so the panel is a named region |
| `WebUISidebar` | `items: [WebUISidebarItem]`, `activeID: ItemID? = nil`, `id: String`, `style: .full/.rail`, `header: String? = nil`, `itemClass: ClassName? = nil`, `onSelect: OutcomeHandler? = nil`; grouped door `sections: [WebUISidebarSection<ItemID>]` (`WebUISidebarSection(title:items:)`) with `aria-current="page"` on the active row. the root is a `<nav class="sidebar">` landmark with its classes and routing intact |
| `WebUIBottomNav` | `items: [Item]`, `landmark: Landmark = .nav` (`.nav` → `<nav>`; `.group` → `<div class="bottom-nav" role="group">` with `aria-current="page"` on the active item), `id`/`target` and `onSelect`; `Item(_:icon:badge:href:active:)` takes a sanitized `href` (nil keeps `#`) |
| `WebUIToc` | `title`, `entries: [Entry]`, or `WebUIToc(title:anchors:active:)` over a `ScrollspyAnchor` list (`anchorLabel`, `fragmentSlug`); pair with `View.scrollSection(_:)` to render the matching `<section id>` |
| `WebUIStatCard` | `label`, `value`, `delta: String? = nil`, `trend: Trend?` (typed; `.flat` renders `delta--flat`), `accent`, `selected` (`aria-pressed` + accent ring), `id` / `target: some DOMTarget` / `target: ElementID`, `onTap`, `ariaLabel`; `WebUIStatStrip(_ label:id:columns:content:)` wraps a responsive row of cards |
| `WebUISectionList` | `_ title: String? = nil`, `headingLevel: HeadingLevel?`, `items: [Item]`, `empty: String`, `id`, `row: (Item) -> ViewNode`; renders the empty sentence iff `items` is empty |
| `FacetFilterBar` / `FilterFacet` | `FilterFacet(_ key:label:options:selected:anyLabel:)` (and single-select `selected: String?`), `options: [Option(_:label:)]`, `activeChips`; `FacetFilterBar(facets:id:label:activeLabel:clearLabel:onChange:onClear:)` with `ChangeHandler = @Sendable (ElementRef, String, String) async throws -> HandlerOutcome` |
| `WebUIAppShell` | `brand: String`, `navigation` (default empty), `header` (default empty), `footer` (default empty), `content`. the page-level landmark frame: `<div class="app-shell">` holds `<a class="skip-link" href="#main">` first (text `WebUIStrings.skipToContent`, default "Skip to content"), `<header class="app-shell__header">` with `<span class="app-shell__brand">`, the `header` slot's nodes (a tagline, a theme toggle, a locale switch — rendered after the brand, before the nav) and — only when `navigation` is non-empty — `<nav class="app-shell__nav" aria-label="…">` named `WebUIStrings.primaryNavigation` (default "Primary"), `<main id="main" class="app-shell__main" tabindex="-1">`, and — only when `footer` is non-empty — `<footer class="app-shell__footer">`. no javascript |
| `WebUIBadge` | text, tone, size, dot |
| `WebUIAvatar` | initials, size, src, status |
| `WebUISkeleton` | shape, width, height, count |
| `WebUIToast` | tone (.info/.success/.warning/.danger), message, id, dismissible, `expiresAfter: Duration?` — the toast root is not a dismiss layer; the close button carries `data-dismiss` (the `data-toast-expire` fallback selector); a non-nil `expiresAfter` emits `data-toast-expire="<ms>"` on the root (the duration is converted to whole milliseconds, clamping negative durations to 0), so the kernel's `data-toast-expire` driver dismisses the toast on its TTL |
| `WebUITable` | headers, rows ([[any View]]), striped, hoverable, compact, responsive, wrapped, alignments, footer, emptyState, id, `sortableColumns: Set<Int>`, `hiddenColumns: Set<Int>`, `sort: (column: Int, direction: SortDirection)?`, `selectable: Bool`, rowIds, `selectedRows: Set<String>`, `expandedRows: Set<String>`, rowDetails, `label: String? = nil` (emitted as `aria-label` on the `<table>`; `nil` adds nothing), hook — typed handlers `.onSort`/`.onSelectAll`/`.onSelect`/`.onToggleExpand` (routed per control). keyboard/aria: the select-all state is the **intersection** of `selectedRows` with `rowIds` (`true` when every rendered row is selected, `false` when none is or `rowIds` is empty, `mixed` otherwise — a selection set carrying ids from elsewhere never skews it); sortable header spans are `<span class="sort" role="button" tabindex="0" data-key-activate>` (the active one keeps its `sort--active` class and the `<th>` keeps `aria-sort`); the select-all and per-row checkbox spans keep `role="checkbox"`/`aria-checked`/`aria-label`/`tabindex="0"` and add `data-key-activate`, so Enter/Space on a focused control takes the same click path as a pointer (`designer/table-keyboard-probe.mjs`, chromium + webkit). the expand button is a native `<button>` |
| `WebUIEmptyState` | icon, title, message, `action: (label, id)?` (wired button), `linkAction: (label, href)?` (sanitized `<a class="button button--primary" href="…">`) |
| `WebUIToastStack` | `placement: ToastPlacement = .topTrailing`, `content` — the stack carries `toast-stack toast-stack--<rawValue>` and `aria-live="polite"`. `ToastPlacement` is `.topLeading`/`.topTrailing`/`.bottomLeading`/`.bottomTrailing`/`.inline` (raw values `top-leading`/`top-trailing`/`bottom-leading`/`bottom-trailing`/`inline`, `CaseIterable`); the four corner placements pin the stack fixed to that corner above the page (`--z-toast`), `inline` leaves it in flow. the sheet makes `.toast-stack` click-through (`pointer-events: none`) and each toast clickable (`> * { pointer-events: auto }`), so the stack never intercepts a control behind it |
| `WebUIComposer` | `placeholder`, `inputID`, `id`/`target: some DOMTarget`/`target: ElementID`, `disabled`, `ariaLabel`, `onSubmit`, `onAttach`, `clearOnSubmit`, `submitOnEnter: SubmitOnEnterMode? = nil`, `hint`. `clearOnSubmit: true` wraps the submit handler server-side: only a `.fragments(...)` answer gets the clear patch appended (the form re-rendered with a fresh box identity — `IDToken(seed: "webui-composer-cleared-<base>-<generation>")`, a new token per submit — plus `data-focus-on-appear`, so a sent message is never restored into the box and focus returns to it); `.unchanged` suppresses the clear and keeps the draft; any other outcome (`.state`, `.refresh`, …) returns verbatim with no clear and no warning, and no `data-clear-on-submit` marker ships. `submitOnEnter` ships the `SubmitOnEnter` behavior on the textarea (a form descendant, never the form root): `.legacy` is the bare `data-submit-on-enter` (Enter submits a single-line control, a textarea stays exempt), `.plain` is `data-submit-on-enter="plain"` (Enter sends, Shift+Enter inserts a newline), `.meta` is `data-submit-on-enter="meta"` (Meta/Ctrl+Enter sends); `nil` ships nothing |
| `WebUICommandPalette` | `commands: [Command(label:group:shortcut:)]`, `placeholder` (default `WebUIStrings.english.typeACommand`), `footer`, `id`/`target: some DOMTarget`/`target: ElementID`, `onSelect`. the root is a native popover panel (`popover` + the bare `data-popover` server-open marker), `role="dialog"` and `aria-modal="true"`; the browser owns the top layer, light dismiss and Escape; with an identity the root wires `click` + `input` (`data-events="click,input"`) so the server filters the commands (WA-15 retired the filter shard and its `data-filter-list`/`data-filter-panel` markers); the input is labelled from the placeholder (falling back to `RenderContext.currentStrings.typeACommand`), carries `data-focus-on-appear` — so it takes focus when the palette mounts or is patch-replaced — and a stable id (`<root>-input`) when the palette has an identity; the results container is `role="listbox"` with `data-roving`; every command row is `<div class="command-palette__item" id="<cmd id>" tabindex="-1" role="option" aria-selected="false" data-key-activate>`, so Enter/Space on a focused row synthesizes the click the root's declared event dispatches with `targetId` = the row id |
| `WebUITooltip` | text, position, content. the bubble is the sheet's css hover door: the container is the hover and focus surface (`.tooltip-container:hover .tooltip` / `:focus-within`), `aria-describedby` names the bubble, and the component emits no `data-anchor` and no engine marker (the anchor shard's hover group is retired) |
| `WebUIDropdown` | `trigger` (String) or a caller-rendered `trigger:` view + `panel:`, `id`, `onSelect`, `isOpen`, `placement: AnchorPlacement? = nil`. the plain door is server-driven (`dropdown--open` + `aria-expanded`); `placement:` is a native anchored popover: the panel carries `popover` + `<id>-panel` (or `webui-dropdown-panel`) + `data-anchor` (+ `data-popover` while `isOpen`), the trigger carries `popovertarget`, `aria-haspopup="menu"`, `aria-controls` and `aria-expanded`, and `onSelect` is not registered for the trigger. a caller-rendered trigger is verbatim: give it `NativePrimitiveAttributes.popoverTarget(panelID)` yourself. the id-less fallback panel id `webui-dropdown-panel` is shared: two id-less placed dropdowns on one page emit the same id (give each an `id`). |
| `WebUIComboBox` | `placeholder: String = ""`, `options: [Option]` (`Option(_ label: String, value: String? = nil, selected: Bool = false)`), `emptyMessage: String = WebUIStrings.english.noMatches`, `id: String?` / `target: some DOMTarget` / `target: ElementID`, `onChange: OutcomeHandler? = nil`. the options panel is a native `popover`: the chevron is its trigger (`popovertarget`), the browser owns light dismiss, Escape and the top layer, the field and the panel carry stable ids (`<root>-input`, `<root>-panel`), and an identity-bearing combo wires `click` + `input` (`data-events="click,input"`) on its root so the server filters the options; no `data-open` and no `data-filter-list` |
| `WebUIStat` | label, value, size (sm/md/lg), trend + trendDirection (up/down), compare, spark ([Double] → inline svg) |
| `WebUIPagination` | page, pages, id (stable control ids), rowsPerPage (+options) — windowed `…` list, `aria-current`. typed handlers `.onPageChange`/`.onRowsPerPageChange` (routed per button/select) |
| `WebUITimeline` | events (time/title/desc/status: plain/completed/current/error), orientation (vertical/horizontal) |
| `WebUITree` | nodes (recursive id/label/icon/children), id (row ids), expanded (Set), selected — CSS open/close, server-driven selection |
| `WebUIBreadcrumb` | items (label/href), current, slash, id, collapse, maxItems — ellipsis middle, `sanitizeURL` on hrefs |
| `WebUIDescriptionList` | [(term, detail)] → `<dl class="list--desc">` |
| `WebUISheetTable` | `id`, `session: SheetSession`, `rows: Range<Int>`, `columns: Range<Int>`, `selected: CellAddress?`, `label: String?` (default nil; `aria-label` on the `role="grid"` `<table>` when non-empty), `onSelect(_ handler: @escaping SheetCellSelectHandler)`. the root div carries the readable `id="<id>"` and one `ControlBinding`; when a handler is attached every `<td>` is a token region `IDToken(seed: id).child("cell").child(row).child(column)` (beside `data-ref="<A1>"`) and the closure decodes `event.targetID` through a render-time `[String: CellAddress]` target map — no prefix parsing, no per-cell registration. the table is `role="grid"` (typed `.role(.grid)`), body rows carry `aria-rowindex="<row+1>"` (typed `.aria([.rowindex])`; `Aria` also carries `.colindex(Int)` for `aria-colindex`), cells carry `role="gridcell"` with `aria-selected="true"` on the active cell and `"false"` on the rest (active cell class `sheet__cell--selected`); a selection move patches two cells (~205 B on a 14 × 6 sheet vs ~8.5 KB for the whole table). a static render (no handler) emits no per-cell ids. `SheetCellSelectHandler` is `@Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome`. `SheetSession` (`WebUIWorkspaces`) is the grid model/geometry/engine/selection it reads |
| `WebUIDataSheet` | `cells: [Cell(ref:value:num:selected:)]` — a presentational preview of the grid engine (formula bar, row/column heads, 14 × 4 preview cells). one region only: the root `<div class="sheet">` carries the domain token id (`IDToken.root.child("data-sheet")`); preview cells carry `data-ref="<A1>"` and their class ladder with no per-cell id, so a tab switch or selection move ships the single root fragment instead of per-cell fragments |
| `WebUISplitView` | `orientation: Orientation` (`.horizontal`/`.vertical`), `ratio`, `minimum`, `maximum`, `storageKey`, `collapsible: Collapsible?` (`.leading`/`.trailing`), `presentation: SplitPresentation = .card` (`.card`/`.workspace`; `.workspace` adds `split-view--workspace` — no border/radius, flex fill, transparent background), `id`, `leading`/`trailing` `@ViewBuilder` panes; emits the generated `ClientAttribute.split*` tokens (`.splitPane`, `.splitOrientation`, `.splitRatio`, `.splitDefault`, `.splitMin`, `.splitMax`, `.splitStorage`, `.splitGrip`, `.splitCollapse`) through `.behavior(name:value:)`. below `48rem` a horizontal split stacks (`.split-view--horizontal { flex-direction: column }`, panes `flex: 1 1 auto`, sash horizontal) |
| `WebUIKanban` | `columns: [Column]`, `id: String? = nil`, `reorderInputID: String? = nil`, `.onReorder(ReorderHandler)`. `Card(_ title: String, id: String? = nil, meta: String = "", tags: [String] = [], wip: Bool = false)`; `Column(_ title: String, id: String? = nil, cards: [Card])`; `Order(columns: [String], cards: [String: [String]], cardsByColumnID: [String: [String]] = [:])` (also `Order(event:)` decoding a `reorder` `EventData`'s `order`/`cards`); `ReorderHandler = @Sendable (_ me: ElementRef, _ order: Order) async throws -> HandlerOutcome`. a caller `Card.id`/`Column.id` is the rendered (and `Order`-reported) id; `nil` mints one from the board identity. `Order.cardsByColumnID` / `Order.orderedCardIDs(byColumnID:)` read a drop's placement back by **column id** (the caller's `Column.id`, or the board's minted column id) instead of the board's internal column-body DOM id — the board's own `onReorder` handler fills the map, so a consumer never re-derives a minted token path; the body-id-keyed `Order.cards` dictionary stays for source compatibility (an `Order(event:)` decoded by hand leaves `cardsByColumnID` empty). `onReorder` wires one `reorder` event on the board's own root; without it the board keeps the hidden `order`/`cards` inputs and drag attributes but registers no event. the board is a CSS grid (`repeat(auto-fit, minmax(min(16rem, 100%), 1fr))`), so columns auto-fit at 1280 and stack at 375. 15.2.0 adds `.onMove(_ handler: MoveHandler)` (`MoveHandler = @Sendable (_ intent: MoveIntent) async throws -> HandlerOutcome`) and `MoveIntent(cardID:fromColumnID:toColumnID:reason:)` (`reason` defaults to `MoveIntent.menuReason == "move-menu"`, `description` is `card:from->to (reason)`): every card renders a built-in keyboard Move menu — a collapsed native `<details>` (`menu` / `menu__panel` / `menu__item` / `button` / `button--ghost`) with one wired entry per other column (`<button type="button" role="menuitem">`, `Move <card> to <column>`, 44 px targets, no new JS/CSS, omitted on a one-column board) — and the drag-and-drop `onReorder` is preserved beside it |
| `WebUICalendar` | `month: String`, `weekdays: [String]`, `days: [Day]`, `id: String? = nil`, `onChange: OutcomeHandler? = nil`, `showNavigation: Bool = true`, `onNavigate: ((CalendarNav) async throws -> HandlerOutcome)? = nil`, `onSelectDay: ((Int, Day) async throws -> HandlerOutcome)? = nil`; 15.2.0 adds the date-carrying `init(anchor:month:weekdays:days:id:onChange:showNavigation:onNavigate:onSelectDay:)` (`month` defaults to `anchor.isoString`, the `(Day, Int)` select door) and `MonthAnchor` (`init?(date:)`, `init?(year:month:)`; `firstDay`, `year`, `month`, `dayCount`, `isoString` `YYYY-MM`, `date(_:)`, `contains(_:)`, `addingMonths(_:)`, `previous`/`next`, `dates`, `leadingBlankDays` = the first day's weekday, `0` = Sunday). `Day.date: CalendarDate?` renders `data-date="YYYY-MM-DD"` when set. the `(Int, Day)` select door and the plain `init(month:…)` keep their 15.1.0 bytes |
| `WebUIGantt` | `rows: [Row(label: String, bars: [Bar])]`, `range: Range? = nil`, `today: CalendarDate? = nil`; `Bar(_ label: String, start: Int, span: Int, state: GanttBarState? = nil)` or the date-bearing `Bar(_ label: String, start: CalendarDate, end: CalendarDate, state: GanttBarState? = nil)`. the percent door's `start` and `span` are **percent-of-track** (`Int`, `0…100`; out-of-range values clamp into `0…100` at emission), emitted as `margin-left:<start>%;width:<span>%` so a bar scales with its track. 15.2.0 adds `Range(start:end:)` (normalized `start <= end`; `days`, `dayCount`, `isoString` `YYYY-MM-DD/YYYY-MM-DD`, `contains(_:)`, `clamped(_:)`, `percent(of:)` in `0…100`), `Bar.dates: Range?`, `Bar.percents(in:)` (resolves a dated bar's `(start, span)` percents against a range, clipping at the edges; `(0, 0)` with no range), `Bar.plannedPace(on:)`, `todayPercent` and `plannedPace(of:)`. a `today` inside a `range` renders the `.gantt__today` marker (`aria-hidden`, `left:<percent>%`) |
| `WebUILightbox` | `image`, `caption`, `count`, `label`, `modal`, `id`/`target: some DOMTarget`/`target: ElementID`, `onNavigate`. `modal: false` (the default) renders the `<div role="dialog" aria-modal="true">` frame (the legacy bytes are kept for compatibility; it is not a browser-managed modal trap — use `modal: true` for a real modal); `modal: true` renders a native `<dialog class="lightbox lightbox--modal" data-dialog aria-label="…">` — the browser supplies the dialog role, aria-modal, Escape, focus containment, inert background, scroll lock and `::backdrop`, and the kernel's `data-dialog` driver calls `showModal()`, closes on a backdrop click, dispatches the declared event with `targetId = "<id>-close"` (from `data-dialog-close`) on `close` and restores focus to the opener. `aria-label` resolves `label` → `caption` → `WebUIStrings.imageViewer` (localized). with no `onNavigate` the close control is `<form method="dialog"><button class="lightbox__close" …>×</button></form>` (zero-js close); with `onNavigate` it is the wired close button and prev/next stay wired |
| `WebUIDropZone` | `_ title`, `hint: String = ""`, `hover: Bool = false`, `destination: UploadDestination = .attachments`, `route: String = "/upload"`, `id: String? = nil`, `nameTemplate: UploadNameTemplate? = nil`, `inputAttributes: [ElementAttribute] = [.custom(name: "style", value: "display:none")]`, `onComplete: OutcomeHandler? = nil`. composes over `UploadZone`. `id:` always reaches the zone — the root renders `id="<id>"` and the component id is seeded from it — with `onComplete` the outcome binding routes `upload-complete` under that id (no declared routing pair) and without one the zone declares `data-component-id`/`data-event="upload-complete"` under it. pair it with `UploadZone(onComplete:)`/`Route.dropZone` for the typed receipt |
| `WebUIInlineEdit` | `_ value`, `state: EditState = .idle`, `error: Bool = false`, `id: String?` / `id: ElementID`, `ariaLabel: String? = nil`, `onSave: InlineEditSaveHandler? = nil`. when `state == .editing` the input carries a stable identity: `id="<root>-input"` and `name="<root>-input"` (the root identity's `input` child: `<id>-input` for a readable id, the folded token's dom id for a typed door), or `name="inline-edit"` when the component is unnamed — so the engine's control-key pass restores each row's value by identity, not by position. `ariaLabel:` lands on the editing `<input>` as `aria-label` (the accessible name slot 04's editable rows need); nil emits no label and leaves the bytes unchanged |
| `WebUISegmentedControl` | `WebUISegmentedControl<ItemID: Hashable & Sendable>(items: [WebUISegmentedItem<ItemID>], selectedID: ItemID? = nil, id: String, size: WebUISegmentedControlSize? = nil, onSelect: OutcomeHandler? = nil)`. `WebUISegmentedItem(id:label:count:)`; `WebUISegmentedControlSize` is `.sm`/`.md`/`.lg`. a single-select segmented control: every option is a token region (`renderedID(item.id)`), `role="tab"` and `aria-selected`, and one click binding on the root dispatches on `event.data["targetId"]` to the single `onSelect` handler |
| `WebUIJsonTree` | `WebUIJsonTree(nodes: [Node], id: String? = nil)` with `Node(_ key:, value:, type: JsonNodeType = .string, open: Bool = false, children: [Node])`; `JsonNodeType` = `.string`/`.number`/`.boolean`/`.null`; `.onToggle(_ handler: JsonTreeToggleHandler)` where `JsonTreeToggleHandler = @Sendable (ElementRef, String) async throws -> HandlerOutcome` (`me` is the tree root, the string the clicked node's derived path `"<key>[<i>]"`). a handler without a stable `id:` warns once and renders the static tree; the toggle ids are `"<id>-toggle-<path>"` |
| `WebUIBell` | `WebUIBell(count: Int = 0, icon: IconName = .bell, id: String? = nil, onTap: OutcomeHandler? = nil)` — the notification bell button (`bell` + `bell__icon`), a `bell__badge` when `count > 0`, the accessible label resolved from the catalog's `notifications` string plus the unread count; `id:` + `onTap:` wire a click |
| `WebUIStatusBar` | `WebUIStatusBar(items: [Item], id: String? = nil)`; `Item(label:value:icon:id:)` or `Item(label:value:icon:region: some DOMTarget)` (and a `hook: some TestHook` door). the bottom row of small labelled values: an item's `id` names its `status-bar__value` span so one value can be patched without re-rendering the bar |
| `WebUIChatBubble` | `WebUIChatBubble(_ text: String, side: BubbleSide = .received, time: String? = nil, receipt: Receipt? = nil, reactions: [Reaction] = [], id: String? = nil)`. `BubbleSide` = `.sent`/`.received` (`chat__bubble--sent`/`--received`); `Receipt` = `.sent`/`.delivered`/`.read` (rendered only for `.sent`, with an accessible name); `Reaction(label:count:active:)`. a time, a receipt and reaction pills are optional |
| `WebUIReasoningBlock` | `WebUIReasoningBlock(_ reasoning: String)` — a collapsible `<details>`/`<summary>` reasoning transcript (`turn-reasoning`), the summary text from the catalog's `reasoning` string |
| `WebUIToolStep` | `WebUIToolStep(name: String, arguments: String = "", result: String = "", isError: Bool = false, meta: String? = nil)` — one executed tool (`turn-tool`, `turn-tool--error` when `isError`, `turn-tool__name`/`__args`/`__result`); `meta` renders after the name (e.g. `" · 120ms"`) |
| `WebUITurnSummary` | `WebUITurnSummary(_ text: String)` — the muted one-line turn summary (`turn-summary`). the per-turn regions a streamed turn writes are named by `WebUITurnRegion` (`@IDScope`: `.text`, `.thinking`) |

dismiss/remove/close buttons are wired click controls: `.onDismiss { me, _ in ... }`
wires the close button directly — `me` is an `ElementRef` to the component's own
root element (`me.remove()` removes it), no container handler or `targetClass`
matching needed. the toast's close control also carries `data-dismiss`, the
selector the engine's `data-toast-expire` fallback fires; the banner and
attachment close controls ship no static marker (without a handler they are
plain close affordances), and the modal `Drawer` closes through its
`form method="dialog"` submit.

## WebUICanvas

the canvas/GPU leaf. it imports `WebUIWire` only, so it compiles into an
embedded wasm artifact unchanged.

| Type | Members | Description |
|---|---|---|
| `GraphicsContext` | `save`/`restore`, path and fill/stroke ops | the synchronous drawing port; `DisplayListEncoder` and `WebGL2Encoder` implement it |
| `DisplayListEncoder` | `header(opaqueBackground:)`, op stream, `finish()`, sealing `flush()`, `capacity`/`reserveCapacity` | encodes one WDL1 frame (8-byte header + 7 ops) for the Canvas 2D interpreter; after `finish()` every mutator is a no-op |
| `DisplayListBuffer` | `encode(opaqueBackground:_:)`, `withSealedBytes` | a reusable display-list buffer: one allocation, capacity retained across frames, sealed deterministically by `encode` |
| `WebGL2Encoder` | `init(profile:)`, `finish()`/`flush()` | the GLES3-safe tier-2 sink; refuses a frame the profile cannot carry (`GraphicsCapabilityError`, `WebGL2EncodeError`) |
| `GraphicsCapabilityProfile` | `maxTextureSize`, `maxTextureUnits`, `maxSamples`, `maxUniformVectors`, `maxInstancesPerBatch`, `supportsInstancing`, `supportsCompute` | a floor, not a wish. `.videoCoreVII` is 4096 / 16 / 4 / 256 / 4096, instancing on, compute off. the five wire limits are `UInt16`, so a profile above 65,535 is a compile error instead of a `SIGTRAP` when the header is written |
| `SpatialIndex` | build, `update(id:rect:)`, `forEach`, `query(_:into:)`, marquee/frustum queries | flat-child MX-CIF quadtree (29 B node, no per-node `[Int]`) with O(log n) in-place updates and buffer-reusing queries; a non-finite rect is refused at the door |
| `CanvasCamera` | viewport (clamped `0...16_384`), zoom focal point, clamped DPR, `ZoomConstraint` (`.interactive` 0.05...64, `.positive` 1e-4...1e6), `export(viewport:zoom:offset:)` | pure-value 2D viewport transform; a hostile resize cannot explode the frustum, and export fitting is not clamped to the interactive zoom ceiling |
| `BitmapLRU` | `insert`/`touch`/`evict` keyed by `BrowserHandleKey(kind:id:)`, byte-exact cap, bounded eviction history | decoded-pixel cache; distinct host tables never collide or leak across kinds, and a long session's eviction history stays bounded |
| `TilePool` / `Tile` / `TileKey` | acquire/release, 16 × 512² | offscreen dirty-tile atlas |
| `CanvasA11yMirror` | `Node`, `Role`, `markup`, `json`, `flush` | a non-visual tree built from the same frame the renderer encoded; `GridA11yMirror`/`DocA11yMirror` build the two concrete shapes |
| `CanvasTextAlignment` | 3 cases | the `UInt8` text-alignment a `fillText` op carries; renamed from `TextAlignment` in 11.0 so it cannot shadow a style's text-alignment value |
| `SurfacePalette` (in `WebUIWire`) | `init(appearance:)`, `color(_:)`, `translucent(_:alpha:)` | the dom sheet's `--color-*` vocabulary resolved to the `RGBA8` bytes a canvas frame carries, per appearance. every renderer that used to hardcode light-only literals takes one of these by value |
| `CanvaSVG` | `init(scene:camera:chrome:palette:accessibilityLabel:)` (chrome, palette and label defaulted), `markup: UnsafeMarkup` | a `View` that renders `CanvaRenderer.svg(...)`'s markup verbatim: the typed door for a host page shipping a static svg of a canvas frame (`CanvaSVG(scene:camera:)` instead of `Raw(board())`). host-gated with the svg sink |

text is not in the WebGL2 backend yet: a glyph atlas is its own slice, so
`fillText` fails typed (`textUnsupported`) rather than silently dropping labels.
Canvas 2D remains the text-capable tier-1 path.

## WebUISync

pure-value CRDTs, embedded-wasm clean, foundation-free and value types only; it
depends on `WebUIWire` for the shared clock. the same code runs against the
server's ops and the browser's:

| Type | Description |
|---|---|
| `HLC` (`WebUIWire`) | 16-byte big-endian time-first hybrid logical clock (`epochSeconds: UInt64`, `counter: UInt32`, `peerID: UInt32`, `byteCount`, `zero`). it lives on the wire leaf, not here, because it is wire vocabulary: the server's durable room ops carry it in their WUI2 `durableOp` records and the browser wasm reads the same bytes with the same decoder. `next(peer:now:) -> HLC` mints the next stamp at wall time `now`: epoch = `max(now, epochSeconds)`, counter increments on the same epoch and resets to 0 on an advance, `peerID` = `peer` |
| `FractionalKey` | byte-string ordering key for O(1) list/card reorder (`successor()`, `between(_:_:)`, `minimum`) |
| `LWWMap` | last-writer-wins map with tombstones |
| `FugueSequence` | sequence CRDT with tombstones and deterministic traversal |
| `CycleFreeTree` | per-node LWW tree with a deterministic cycle resolution |
| `StateVector` | sorted big-endian peer vector |
| `EditHistory` / `EditRecord` / `UndoableDocument` | 200-step, transaction-grouped undo/redo that transforms inverses over remote ops |

`CRDTFuzzTests` drives 10,000 seeded trials across 5 peers with partition,
reorder, duplicate, reparent and undo; `undo`/`redo` tick the clock internally,
so a caller must advance its own clock past the returned stamps.

the server's durable room (`WebUIServer/Rooms`: `RoomDirectory`,
`RoomIngress`, `DiskWALStore`, `PresenceBeacon`, `WALThreadPoolService`,
`RoomAuthorizer`) is a `WebUIServer` concern, not a `WebUISync` one: it
persists and relays the 38-byte `durableOp` pose records (stamped with
`WebUIWire.HLC`) and fans WUI2 frames over `WebUIServerConfig.binaryIngress`.
`WebUISync` is the pure CRDT library `WebUIWorkspaces` links (document editing);
this API page's `WebUISync` section is that module, not the transport.

## WebUIWorkspaces

the grid and document engines, both pure and embedded-clean.

| Area | Types | Description |
|---|---|---|
| grid storage | `SparseCellStore`, `CellAddress`, `CellRange`, `CellReference`, `CellValue` | 64×16 chunked sparse store; a 1M×100 sheet allocates 0 B empty |
| formulas | `FormulaEngine`, `FormulaGraph`, `FormulaEvaluator`, `FormulaContext` | lexer/AST, Kahn dirty-DAG recalculation, cycle → `#CYCLE!` |
| grid view | `SheetModel`, `GridGeometry`, `GridScroll`, `GridClipboard`, `GridRenderer`, `WebUIDataSheet` | display-list grid, Excel TSV/CSV clipboard, engine-backed sheet |
| document | `RichTextDocument`, `BlockKind`, `Mark`, `MarkSet` (all in `Schema.swift`), `DocStep`, `DocTransaction`, `DocRange`, `DocSelection`, `AnchorPos`, `SelectionAnchor` | schema-validated rich text with invertible steps and left/right-gravity anchors. `SelectionAnchor` is the renamed text-selection anchor — the `AnchorTarget` name moved to `WebUIWire`'s link-fragment target in 11.0 |
| editing | `DocsEditor`, `DocEditModel`, `DocLayout`, `DocsLite` | `beforeinput`/IME bridge model, Canvas text proxy, DocsLite scaffold |
| paste | `PasteNormalizer`, `PasteResult`, `PasteBlock`, `PasteRun` | Word/Docs HTML → schema text + bold ranges |
| comments | `Comment`, `CommentThread`, `CommentStore`, `AnchoredRange` | anchored comments that survive concurrent edits |
| a11y | `GridA11yMirror`, `DocA11yMirror` | window-bounded mirror trees (rows × cells / blocks × runs) |

## WebUIChart

charts mount as the `chart` capability island by default (a `WUI1` v2 binary
frame in `data-webui-args`, painted client-side at every measured container
width with client-local mark selection), with a server-side inline-SVG figure
(`<figure class="chart">`) as the first paint and as the `.chartStatic()` path.
`WebUIChart` re-exports the pure chart engine `WebUIChartSpec`, so one import
names the grammar, the emitter, and the host view. see `Documentation/CHARTS.md`
for the full guide — marks, scales, selection, islands, theming — and
`Documentation/MIGRATION_NEXT.md` §16.0 for the chart-island cut.

```swift,illustrative="abridged chart excerpt — data model not shown"
import WebUIChart

Chart(sales) { d in
    .bar(x: .value("Month", d.month), y: .value("Sales", d.sales))
        .foregroundStyle(by: d.product)   // series → palette slot + legend
}
.chartTitle("Quarterly sales")
.chartID("sales")
.chartStatic()   // opt out of the island: server-side figure only
```

- **five doors:** `Chart()`, `Chart([.sector(…), …])`, `Chart(data) { d in .bar(…) }`,
  `Chart(data) { d in [.area(…), .line(…)] }`, `Chart(layers: …)` (variadic mark
  arrays), and `Chart(spec)`. there is no chart result builder: `ChartMark` is a
  value, not a `View`, so a mark cannot vanish inside a `VStack` and a `Div`
  cannot vanish inside a chart.
- **nine factories:** `.bar` (vertical, `yStart:yEnd:` floating,
  `xStart:xEnd:` horizontal-floating), `.line`, `.area` (baseline, stacked,
  `yStart:yEnd:` ranged), `.point`, `.rect` (heatmap cell or continuous
  interval), `.rule` (reference line or bounded segment), `.sector`, `.radar`,
  `.radial`. geometry options are factory parameters (`width:`, `stacking:`,
  `interpolation:`, `lineStyle:`, `symbol:`, `symbolSize:`, `gradient:`,
  `cornerRadius:`, `intensity:`, `innerRadiusRatio:`, `angularInset:`).
- **mark metadata:** `.foregroundStyle(_ color: ChartColor)` — `ChartColor` is
  `.automatic`, `.slot(_)` (`.c1 … .c8`), or `.token(_)` (`.primary`, `.danger`,
  …), never a CSS string — plus `.foregroundStyle(by: "series")`, `.opacity`,
  `.annotation(_:position:)`, `.tooltip(_:)`.
- **plottables:** `.value("label", Int|Double|String)`, `.epoch("label", UInt64)`
  (Unix seconds, a distinct type from a count), `yStart:`/`yEnd:` ranges,
  `ChartEpoch`, and any `RawRepresentable`-String domain enum via
  `ChartPlottable` (zero `.rawValue` at the call site).
- **configuration (the 20 `ChartConfigurable` modifiers):** `.chartTitle`,
  `.chartXScale`/`.chartYScale` (`.linear(domain:)`, `.logarithmic(base:domain:)`,
  `.timestamp(domain:)`, `.categorical(domain:)`), `.chartXAxis`/`.chartYAxis`
  (`AxisConfig`: `position` incl. `.trailing`/`.top`, `labelFormat` incl.
  `.timestampMonthYear`, `showsGrid`, `showsTicks`, `tickCount`,
  `explicitValues`, `axisLabel`), `.chartForegroundStyleScale([String: ChartColor])`,
  `.chartXDomain`/`.chartYDomain`, `.chartLegend(LegendConfig(position:))`,
  `.chartSelection(SelectionConfig?)`, `.chartXSelection(_:)`/`.chartYSelection(_:)`,
  `.chartInnerRadius`, `.chartAngularInset`, `.chartDonutCenter(_:)`,
  `.chartTooltips(_:)` (on by default), `.chartHeight`/`.chartAspectRatio`,
  `.chartID`, `.chartAccessibilityLabel`.
- **interactivity:** `Chart` mounts the resizable wasm capability region
  (`ChartIsland`, `schemaVersion == 2`) by default; client-local mark selection
  is on (`ChartConfig.enablesIslandSelection`), each mark carries
  `data-island-action="chart-select~<axis>~<category>"`, the selected mark gains
  `chart__mark--selected` and the axis-aware band `chart__selection` paints
  client-side with zero websocket frames. `.chartInteractive(false)` disables
  selection while keeping the resizable island; `.chartStatic()` renders only
  the figure; `.chartMarkHook(_:)` names marks for a gate. the chart artifact
  ships in `FrameworkIslands` (`designer/assets/islands/webui-chart.wasm.gz` +
  `manifest.json`) and is auto-folded into `webui-config.islandURLs` as the
  content-addressed `/__assets/webui-chart.<sha8>.wasm`; `WebUIServerConfig`
  serves it by default (`includeFrameworkIslands: true`).
- **width:** a chart is laid out for a design width (`height × aspectRatio`,
  default `320 × 2 = 640`), renders at that width, may compress to 92% of it —
  12px text still paints 11.04px — and pans below that, so labels never paint
  under 11px at any container width. a chart contributes no intrinsic width, so
  a container that sizes to its content needs a declared width or a grid track.
  `Documentation/CHARTS.md` → *responsive layout* has the recipe.
- **ticks and formats:** on a banded x axis the category labels thin by the
  measured label width, and `tickCount` is an upper bound on top of that — a
  requested count thins further (a larger stride), never bypasses the collision
  thinning (a smaller one). `labelFormat: .automatic` formats values above
  9,999 compactly (`10k`, `124.8k`, `100k`, `1.2M`) and keeps smaller values
  exact (`9999`, `2500`); the `.automatic` donut-centre total uses the same
  format so a large total fits the hole.
- **polar:** `.sector` marks (or `.radial`) → pie / donut / gauge; a per-mark
  `innerRadiusRatio > 0` (or `.chartInnerRadius`) → donut with a center total
  (`.automatic` compacts the total above 9,999).
- **a11y:** a `.chart__sr` data table mirrors the plotted values (one row per x
  datum, one column per series; sectors/radar/radial get their own headers), and
  bars, points, sectors, heatmap cells and radar vertices carry a `<title>`.

## WebUIBlocks

the standalone page scaffolds: one `Block` per shipped block page, composed from
the framework and design-system surface and rendered as its own document with
its own runtime boot. every block is a `View` with a `body`; a scaffold wires
no handler and therefore ships no `data-component-id`.

| Type | Members | Description |
|---|---|---|
| `Block` | `String` raw value, `CaseIterable`, `Sendable`; 8 cases: `dashboard`, `login`, `signup`, `sidebarDefault` (`sidebar-default`), `sidebarCollapsible` (`sidebar-collapsible`), `sidebarRail` (`sidebar-rail`), `sidebarInset` (`sidebar-inset`), `patterns`; `title: String`, `summary: String` | the shipped blocks; the raw value is the name the blocks server takes (`--block <name>`) |
| `BlockRoute` | `RoutePath`; `static let pattern = PathPattern("/blocks/:name")`, `block: Block`, `init(_ block: Block)`, `var href: String` (`/blocks/<rawValue>`) | the block library's typed route: the pattern the blocks server answers a block under, and the href a block links to |
| `WebUIBlocks` | `static var all: [Block]`, `page(for:dir:) -> String`, `document(for:dir:runtime:) -> WebUIDocument`, `body(for:) -> String`, `@ViewBuilder view(for:) -> some View`, `indexPage(dir:) -> String`, `indexDocument(dir:runtime:) -> WebUIDocument` | the entry points: `all` is every block in presentation order; `page`/`document` render one block's standalone page (each links the build-time pruned sheet for its `PageScope`, `blocks-<rawValue>`, with `checkClasses: true`); `body` is the page body without document chrome; `view` is the block itself; `indexPage`/`indexDocument` render the index card page (`PageScope.blocksIndex`) |

`document(for:dir:runtime:)` and `indexDocument(dir:runtime:)` fold a host's
`RuntimeConfig` into the emitted boot config; `page(for:)` and `indexPage()`
are the string answers of the same documents.

## WebUISignaturePad

the signature pad's capability module: the state machine, the stroke display
list and the region markup, foundation-free (it imports `WebUICanvas` and
`WebUIWire`), so the server-rendered fallback, the host test rig and the wasm
artifact run the same code. the `WebUISignatureIsland` product target is the
`InteractiveIsland` conformance the island plugin parses and audits
(`WebUISignatureIsland.wasm`).

| Type | Members | Description |
|---|---|---|
| `SignaturePad` | `Sendable` enum; `islandName = "signature"`, `handle: IslandHandle` (capabilities `[.graphics, .input]`, `resizes: true`), `width = 520`, `height = 128`, `exportRequestID: UInt32 = 1`; `initialState(from:) -> SignatureState`, `reduce(_:action:)`, `capture(_:request:ok:bytes:) -> Bool`, `region(_:width:) -> ViewNode`, `handle(_:state:host:)`, `render(_:host:)` | the pad's stateless state machine and region: `handle` is the one declaration a page mounts from (`RuntimeConfig(islands:)` and `IslandMount`), so no page spells the name or the `/__assets/…` path; `region` renders the canvas (`data-webui-gfx`), the Clear/Undo/PNG controls and, after a host reply, the exported png as base64 |
| `SignatureState` | `Sendable`, `Equatable`; `strokes: [CanvaStroke]`, `active: CanvaStroke?`, `label: String`, `exportRequested: Bool`, `export: [UInt8]?`; `init(label: String = "Signature")`, `strokeCount: Int` | one pad's state: the committed strokes, the stroke in progress, the label, and the armed host export |
| `SignatureAction` | `DecodableAction`; `static let family = "signature"`, cases `clear`, `undo`, `export`, `verb: String`, `parts: [ActionPart]`, `init?(parts:)`; `GfxAction` extension: `wireVerb` (`signature-clear` / `signature-undo` / `signature-export`) | the pad's command vocabulary: clear the sheet, take back the last stroke, or export the sheet as a png |
| `SignatureStyle` | `@StyleScope` enum with no members (`allStyles == []`, `writeStyles` appends nothing) | the pad's `Styles` witness; every rule its markup needs is a design-system sheet selector (`.sigpad`, `.sigpad__canvas`, `.sigpad__tools`), so the catalog is empty |

`capture(_:request:ok:bytes:)` spends the armed export request on any host
reply (`true` only for a successful non-empty png answer), so a second render
does not re-fire the capture and a failed export cannot leave the pad exporting
forever. `render(_:host:)` flushes the stroke frame first, arms the surface
export when requested, then flushes the same frame again, so the capture
replays the sheet on screen.

## WebUIIcon

Native svg iconography (inline `<svg>` + `stroke="currentColor"`). see
`Documentation/ICONS.md` for the full guide — catalog, tooling, security.

```swift,body
WebUIIcon(.search)                                   // aria-hidden by default
WebUIIcon(.download, size: .large, title: "Download") // role=img + aria-label
WebUIIcon(.star).iconSize(.extraLarge).foregroundStyle(.danger)
WebUIIconCustom(name: "custom", body: "<path d=\"M12 2l9 10-9 10-9-10z\"/>")
```

- **catalog:** `IconName` — a generated `CaseIterable` enum (618 glyphs from
  `designer/icons/icon-manifest.json`); a typo is a compile error. `IconName.named(_:)`
  (raw-name lookup) and `IconName(emoji:)` (legacy bridge).
- **sizes:** `IconSize` `.small/.medium/.large/.extraLarge` (em multiples) and
  `.slot` (sized by the container's icon-slot css).
- **color:** rides `currentColor` — recolor with `.foregroundStyle(_ token:)`.
- **custom:** `WebUIIconCustom` sanitizes caller-supplied geometry (strips
  `<script>`, `on*` handlers, `foreignObject`, `javascript:`/`data:` hrefs).

## WebUIServer

one-call serving of a no-webui page: http page routes, the framework asset
routes (stylesheet, engine, shell) with cache headers, host assets, `/ws`
upgrade, typed `Router` dispatch, ping/pong, read-idle reaping, and an
admission cap — replaces the NIO boilerplate reference hosts used to copy.

request bodies are bounded and typed: `BodyReader` enforces `maxBodyBytes` and
`maxMultipartParts`, `MultipartForm` carries the decoded text fields plus its
file parts, and `MultipartPart` is one part — the field it was uploaded under,
the client filename, the content type and the exact bytes. (`MultipartPart` was
named `UploadedFile` before 5.0; the name now belongs to
`WebUI.UploadedFile`, the upload *receipt* an `UploadZone` reports.)

```swift,illustrative="router excerpt — host handler defined by the caller"
let router = Router {
    Route.page("/") { _ in
        WebUIDocument(title: "demo") { VStack { Text("hello") } }
    }
    Route.post("/login") { request in handleLogin(request: request) }
}
let server = WebUIServer(
    router: router,
    config: WebUIServerConfig(port: 9090)
)
try await server.start()                       // serves until stop() / process exit
```

- the `Router` is a typed `Route` table (`Route.get`/`Route.post`/`Route.page`,
  `PathPattern` params). `Route.page` renders its view as a whole document
  inside the render context the server establishes — component ids, handler
  registration, and a fresh CSP nonce per request, with
  `HTTPRequest.renderToken` available to echo into the page so the websocket
  frames bind back to this render. re-rendering replaces registrations
  idempotently (stable ids or auto `c0..` order both work when the tree is
  deterministic).
- `Route.page<D: BufferRendering>` is generic and typed: its `content:` closure
  returns any `BufferRendering` value — a `View` *or* a whole document — in both a
  sync and an async form with the **same `content:` label**, so a trailing closure
  keeps working and the compiler disambiguates on the closure's async-ness.
  `PageResponder` is typed on `BufferRendering`. a page handler that answers
  rendered markup uses `HTTPResponse(_ markup:status:headers:cookies:)` (or
  `HTTPResponse(body: .html(markup))`) — `HTTPResponse.Body.html` carries **`UnsafeMarkup`**, so a bare
  `String` can no longer become a page.
- both `Route.page` overloads also carry `headers: [String: String] = [:]` and
  `cookies: @escaping @Sendable (HTTPRequest) -> [HTTPCookie] = { _ in [] }`: the
  responder answers `HTTPResponse(content(request).markup, headers:, cookies:)`, so
  a page sets its own headers and `Set-Cookie` values without hand-building an
  `HTTPResponse`. both default to empty — an existing call site answers the same
  bytes. `Route.page("/x", cookies: { _ in [cookie] }) { … }` is the whole door.
- `WebUIServerConfig` tunes host/port, the admission/session/handler caps, read-idle
  seconds, asset cache seconds, the page path (default `/`), `assets` — the
  host's own `[WebUIAsset]` (see below) — and `includeFrameworkIslands` (default
  **`true`**: the vended `FrameworkIslands` chart artifact is auto-served at its
  content-addressed hashed route and alias, behind `devIslandDirectory` and
  `assets`). two policy knobs matter on the websocket
  path: `requireRenderToken` defaults **`true`** (an `event`/`ping` whose render
  token is absent or unknown is answered with a `token` error frame and the socket
  closed), and `requireSessionAtUpgrade` defaults **`false`** (when `true`, a `/ws`
  upgrade that resolves no session is declined `403` before the `101`; an
  `AuthenticatedHostService` sets it `true` beside its authorizer).
  `refreshPolicy` defaults to `RegionPolicy.default`. `maxBodyBytes` defaults to
  **1 MiB** (and `maxMultipartParts` 64); `WebUIServerConfig.pi5_2GB(host:port:pagePath:themeSheet:assets:authorizer:socketObserver:renderTokenAuthorizer:)`
  is the documented 2 GB preset — 64 connections, 128 sessions, 128 KiB text/binary
  frames, a 256 KiB / 64-frame outbound ring, a 64 MiB room cache, and
  `maxBodyBytes == 256 KiB` (262,144; the streaming path is
  `ChunkedUploadConfig.pi5_2GB`).
- `WebUIServerConfig.onRenderFailure` turns a render throw into a 500 carrying the
  closure's page instead of a dropped connection (a Swift trap still never reaches it);
  `WebUIServerConfig.renderFailure(_:)` is the typed `BufferRendering` factory:
  `onRenderFailure: WebUIServerConfig.renderFailure { error in HTMLDocument(title: "Error") { Text("the page failed: \(error)") } }`
  materializes the error page through `BufferRendering.markup` once per failure and
  returns the same `@Sendable (any Error) -> String` the property holds.
- routes: page path + `/index.html`, `/__assets/css` and the content-addressed
  `/__assets/css.<sha256>` (immutable), `/__assets/theme.<sha256>`,
  `/ui/webui-kernel.js` (plus the zero-duplication `/ui/webui-engine.js` alias),
  `/ui/webui-anchor-fallback.js`, `/ui/webui-abi-surface.js`,
  `/ui/webui-abi-link.js`, `/ui/webui-worker.js`, `/ui/webui-dev-hud.js`,
  `/ui/webui-shell.js`, the client shard `/__assets/client.<tag>.js`, the island
  artifacts, then `config.assets`; 404/405 elsewhere.
  `Service-Worker-Allowed: /` + security headers on every response.
- the query string is stripped before routing, so `/__assets/css?v=9` and a
  query-bearing page url both resolve. `+` decodes to a space, `%XX` to its
  byte, and a malformed escape is preserved verbatim rather than dropped.
- the server is a `SessionPatchSink`: `broadcast(_ updates:)` pushes fragments to
  every connected page with no inbound event to answer, `broadcast(_ patches:)` and its labelled twin
  `broadcast(patches:)` materialize typed `FragmentPatch` values the same way,
  `broadcast(binary:)` pushes a WUI2 frame, `push(_:to:)`/`send(_:to:)` reach only the sockets bound
  to one `RenderSessionID`, and `refresh(session:)` re-renders that session's
  remembered page and fans the diff out (the producer's door to the same refresh
  `HandlerOutcome.refresh` performs). the engine applies an update by element
  id, so a page that does not render the id ignores it. `connectedPages` reports
  the live count. a socket whose render token the server rejects is already
  closed, so a push cannot reach a stale page from a former session.
- `WebUIServer` is an actor. `stop()` closes the listener and every live socket;
  the accept loop drains the connections already accepted and shuts the event
  loop group down itself, so a handler never schedules work on a stopped loop.

### the refresh contract

`HandlerOutcome.refresh` is one of a handler's answers, beside fragments, a
redirect, an in-place navigation and a failure: **re-render the page this event
was dispatched in and ship what moved.** it carries **no session** — the outcome
is applied to the dispatch session, so no value a handler returns can name
another page — and it is four typed pieces, not one:

```swift,illustrative="route-handler excerpt — host renderers and store omitted"
Route.render("/inbox") { request in          // the intent door
    switch request.intent {
    case .load:     return renderInbox(request, armScrollBottom: true)
    case .navigate: return renderInbox(request, pushHistory: true)
    case .refresh:  return renderInbox(request)   // no load-only side effects
    }
}
Button("Mark read", id: "mark-read", type: .button)
    .control(id: "inbox-mark-read") { event in
        store.commit { $0.markRead(event.string("id") ?? "") }
        return .refresh
    }
```

- **`RenderIntent`** — `.load` on an http page request, `.navigate` when the
  engine reported a client navigation, `.refresh` when a handler answered
  `.refresh`. it rides the `RenderRequest` a `Route.render` closure receives
  (`request` plus projections `method`, `path`, `query`, `params`, `principal`,
  `renderToken`). `Route.get`/`.post`/`.page` are unchanged, so a host that
  ignores intent compiles byte for byte.
- **session-scoped fan-out** — the re-render is diffed against *that session's*
  baseline and every socket currently bound to the session receives the result;
  a second session receives nothing. `broadcast(_:)` stays the host's
  push-everything door and is never used for an outcome.
- **the remembered page** — the server keeps `path` + `query` + `principal` per
  render session (set on every GET page render and every navigate), capped at
  `WebUIServerConfig.maxSessions` (evicted least-recently-used / oldest-first at
  the cap). a `.refresh` with no remembered page, or a re-render that throws,
  answers the session's sockets with an `error` frame (`code: "refresh"` /
  `"render"`) rather than silence. a re-render that reproduces the page byte
  for byte emits **no** frame.
- **the page region** — a whole-page answer patches the element carrying
  `.region(WebUIServer.pageRegion)` (the `@IDScope` target `ServerRegion.page`,
  whose id renders from the 8-byte token — a readable id is not a page region).
  a page that renders no page region, a `default`/non-html response, or a
  redirect body outside the router answers a logged full-page redirect fallback
  instead of a partial update. `.refresh` outside any changed region therefore
  replaces the body through the page region, or redirects.
- **`diffFrame` and the document attributes** — the diff runs under
  `WebUIServerConfig.refreshPolicy`, the `RegionPolicy` every server diff uses,
  *including* the baseline it compares against, so one session is never diffed
  under two regimes. a `<html lang dir>` change is carried as a leading
  `.document(lang:dir:)` frame before the update frame, but **only beside a
  non-empty region patch**: `diffFrame` returns `[]` when no region changed, so a
  render whose only delta is `<html lang|dir>` emits no frame at all. clearing a
  previously non-nil `lang`/`dir` (which the wire cannot express) degrades to a
  logged full-page redirect fallback.
- **`RegionPolicy`** — `public struct RegionPolicy: Sendable, Equatable` with
  `identity`, `coverage`, `escalation`, `excluded: Set<RegionID>` and
  `transition: Bool?`; `init(identity:coverage:escalation:excluded:transition:)`
  and `init(identity:coverage:escalation:excluding tokens: [IDToken], transition:)`;
  `excluding(_ targets: any DOMTarget...) -> RegionPolicy`. `.default` is
  `identity: .elementID`, `coverage: .coarse`, `escalation: .nearestTrackedAncestor`.
  `.elementID` keys a region by its DOM `id` — exactly what the engine resolves
  with `getElementById` — and a region is only an element whose `id` is a
  decodable `RegionID` token spelling; `.componentAttribute` keeps the routing
  id (`data-component-id`) identity. `.coarse` ships a changed region whole,
  children included; **opt in to `coverage: .finest`** to ship only the region
  whose own bytes moved (the child, not the parent that contains it). an
  appeared or vanished region escalates to `.nearestTrackedAncestor` (the
  nearest ancestor tracked in both renders, carrying the inserted subtree) or
  `.fullPage`. `excluded` names regions another writer owns so they never ship
  and never make an ancestor look changed — by typed token:

  ```swift
  WebUIServerConfig(refreshPolicy: RegionPolicy(
      coverage: .coarse,
      excluding: [IDToken(seed: "live-turn-text"), IDToken(seed: "live-turn-thinking")]
  ))
  ```
- **`.excludedFromDiff()`** — `public consuming func excludedFromDiff() -> ViewNode`
  on `View`/`ViewNode` emits `data-webui-diff="exclude"`; it is a render-time
  marker, not a `RegionPolicy` method. the snapshot scan reads the marker off a
  region's opening tag and unions those ids with the policy's own `excluded` set,
  so the marked subtree never ships and never moves an ancestor's own-bytes hash.
- **post-patch restoration is the engine's** — the update frame a refresh sends
  is an ordinary `update`, so the afterPatch funnel (`data-focus-return`,
  `data-scroll-key`, `data-preserve-open`, `data-dismiss`) restores the reader's
  state inside the replaced region. no server-side
  restoration code exists; `designer/behaviour-probe.mjs` proves focus, scroll
  and a typed field value survive a `.refresh` (the draft store is retired — the
  clean morph owns the field's value).

### the navigate answer

`HandlerOutcome.navigate(to:replace:)` (and `WSIncoming.navigate(url:token:)`,
which the engine sends after updating history) asks the server to re-render the
matched route **in place**: the server builds a GET request for the url's path
and query, stamps `RenderIntent.navigate` (with the socket's upgrade principal),
records it as the session's remembered page, re-renders through the page router
with `router.begin(session, preservingRegistrations: true)` and
`RenderContext.resuming(router, session:)`, and answers with
`diffFrame(after:session:url:)`. an html body patches only the changed regions
(or the page region on a full-page answer); a redirect body sends `.redirect`;
an unmatched or non-html route sends a full-page redirect to the url; a render
throw answers an `error` frame (`code: "render"`) and keeps the socket open.
`.navigate` therefore shares the refresh diff, baseline, and policy.

### host assets

`WebUIServerConfig.assets` is `[WebUIAsset]` — the unified value from
`WebUIWire` that a document and a server both name — and serves files the
framework does not ship (vendor css/js, woff2 fonts, app scripts) without
standing up a second http server:

```swift,illustrative="host asset example — asset bytes supplied by the host"
let config = WebUIServerConfig(
    port: 9090,
    assets: [
        WebUIAsset(path: "/ui/app.css", text: appCSS, contentType: "text/css; charset=utf-8", cacheSeconds: 3600),
        WebUIAsset(path: "/ui/font.woff2", bytes: fontBytes, contentType: "font/woff2", cacheSeconds: 31536000),
    ]
)
```

`WebUIAsset` carries `path`, `bytes`, `gzip`, `contentType`, `cacheSeconds`,
`immutable`, `stamp` (first 12 hex of the sha256 of `bytes`); `url` is
`path + "?v=<stamp>"` (what a document links) and `registration` is the bare
path with a year-long `immutable` cache and the variant attached (what the
server registers). `WebUIAsset(_ shipped: any WebUIShippedAsset.Type, path:)`
builds one from a generated conformance, recomputing the stamp from the body.
the framework routes are matched first, so a host asset can neither shadow nor
disable the stylesheet, the engine, or the shell. `cacheSeconds: nil` (the
default) emits `no-store`; `immutable: true` appends `, immutable`.

`gzip:` takes a **pre-compressed** variant of the same body, negotiated exactly
like the framework's own sheet and engine: a client whose `Accept-Encoding`
allows gzip gets those bytes with `Content-Encoding: gzip`, and `Vary:
Accept-Encoding` goes out whenever a variant exists — including on the plain
response, or a shared cache would hand it to a client that never asked. the
server compresses nothing at runtime, so a host builds both forms (`gzip -c`
in its own asset tooling) and passes both:

```swift,illustrative="asset example — host asset bytes and gzip variant supplied above"
WebUIAsset(path: "/ui/app.css", text: appCSS,
           contentType: "text/css; charset=utf-8",
           cacheSeconds: 31536000, gzip: appCSSGzip)
```

### chunked uploads

`ChunkedUploadStore` streams a file in 64 KiB slices instead of buffering it:

| Type | Members | Description |
|---|---|---|
| `ChunkedUploadConfig` | `chunkBytes`, `maxUploadBytes`, `maxSessions`, `idleSeconds`, `directory` | defaults 64 KiB / 512 MiB / 8 sessions / 900 s; `.pi5_2GB(directory:)` pins 64 KiB / 256 MiB / 4 / 900 s |
| `ChunkedUploadStore` | `open(name:total:digest:)`, `status(id:)`, `append(id:offset:chunk:)`, `complete(id:digest:)`, `discard(id:)`, `sweep()`, `stats()` | part files under `<directory>/parts/<id>.part`; an id is spent after a successful `complete` |
| `ChunkedUploadRoutes` | `routes(_:prefix:)` | `POST /__upload/init`, `GET`/`DELETE /__upload/:id`, `PATCH /__upload/:id`, `POST /__upload/:id/complete` |
| `ChunkedUploadReaper` | `init(store:interval:)`, `run()` | a `Service` that sweeps idle sessions (60 s tick by default) |
| `ChunkedUploadError` | `unknownSession`, `tooLarge`, `chunkTooLarge`, `badOffset`, `incomplete`, `digestMismatch`, … | maps to `404`/`413`/`409`/`503`/`500`; a digest mismatch answers the actual sha-256 |

the route's body limit is the store's chunk size, so an over-sized `PATCH` is
refused before it is read. authorization is the host's: the session id is
unguessable but is not an ACL.

### drop-zone uploads

`Route.dropZone` is the typed single-shot intake behind `WebUIDropZone` /
`UploadZone`: the engine's upload transport POSTs one raw file body to the
zone's `data-upload-to` route with `X-Upload-Name`, `X-Upload-Path`
(`into + "/" + name`) and `X-Render-Token`, and this route validates it,
streams the body into the root while hashing SHA-256, and answers the receipt
the engine's tray reads. a zone (or a bare `UploadZone`) may also carry
`headers: [String: String]` — the component emits `data-upload-headers="<json>"`
(sorted keys; nothing at all when empty) and the engine forwards each entry on
the single-shot `POST` and merges them into the chunked path's `init`/`complete`
header objects (`Documentation/BEHAVIOUR.md` owns the attribute contract).

| Type | Members | Description |
|---|---|---|
| `UploadPathRule` | `.relativeFilename`, `.under(prefix: String)` | the shape `X-Upload-Path` must take inside the root: one bare file name, or a relative path under `prefix/` (a leading/trailing slash on the prefix is tolerated) |
| `UploadPolicy` | `maxBytes` (default `8 << 20`), `allowedContentTypes: Set<String>` (default `[]` = any), `allowedMIMETypes: Set<MIMEType>` (typed twin; label required), `requireSameOrigin` (default `true`), `pathRule` (default `.relativeFilename`); `init(maxBytes:allowedContentTypes:requireSameOrigin:pathRule:)` (string door) and `init(maxBytes:allowedMIMETypes:requireSameOrigin:pathRule:)` (typed door) | the rules the route enforces before and while it writes. the typed door stores `Set(allowedMIMETypes.map(\.rawValue))` in `allowedContentTypes`, so `allowedMIMETypes: [.pdf, .png]` compiles and a misspelt type cannot silently 415 every upload at run time; its label is required so a bare `UploadPolicy()` stays unambiguous (the string door). the string door stays for a custom media type outside `MIMEType`. `maxBytes` is the `Route.upload` limit, so a declared `Content-Length` over it is refused before the body is read and a body that crosses it is cut at the boundary. `allows(contentType: String) -> Bool` admits a media type — parameters after the first `;` are dropped, the base is trimmed and lowercased, an empty allowlist admits every type and a non-empty one refuses an empty or media-type-less header — and `allows(_ mime: MIMEType) -> Bool` is its typed twin |
| `UploadReceipt` | `ok`, `path`, `name`, `bytes`, `sha256` (`Sendable, Codable, Equatable`) | the JSON answer a completed upload returns (`Content-Type: application/json`): the landed relative `path`, the file's basename `name`, the bytes the route counted and the hex SHA-256 of exactly those bytes |
| `Route.dropZone(_:into:policy:)` | `static func dropZone(_ pattern: PathPattern, into root: URL, policy: UploadPolicy = UploadPolicy()) -> Route` | a `POST` `Route.upload` route with `limit: policy.maxBytes` |

```swift,illustrative="drop-zone route — a host wires one policy and one root"
let policy = UploadPolicy(maxBytes: 8 << 20,
                          allowedMIMETypes: [.pdf, .png, .jpeg],
                          requireSameOrigin: true,
                          pathRule: .under(prefix: "compliance/"))
Route.dropZone(UploadPath.pattern, into: uploadsRoot, policy: policy)
```

validation order and answers:

- **origin** — with `requireSameOrigin`, `Origin` (or `Referer`) must name the
  same authority as `Host` (default ports normalised); otherwise `403`.
- **path** — `X-Upload-Path` (fallback `X-Upload-Name`) must be non-empty, with
  no `..`/`.`/empty segment, no leading `/`, no backslash and no NUL; a
  `.relativeFilename` policy refuses a directory part and `.under(prefix:)`
  refuses a path outside `prefix/`; otherwise `400`.
- **content type** — when the allowlist (`allowedContentTypes`, or the typed
  `allowedMIMETypes` door's raw values) is non-empty, the media type of
  `Content-Type` (parameters stripped, lowercased) must be in the set;
  otherwise `415`.
- **size** — a declared `Content-Length` over `maxBytes` is refused by the
  route's own limit (`413`, as a `UploadStreamError.overLimit` the server
  answers with `413`); the handler also counts the streamed bytes and refuses
  at the boundary with a `413`, never writing past `maxBytes`. the server's
  over-limit answer is `{"ok":false,"error":"File exceeds the <limit> byte limit."}`
  (`application/json; charset=utf-8`) when the request carries
  `Accept: application/json` or `X-Upload-Name` — every xhr from `upload.js`
  does — and the plain-text `413 — request body too large…` line for a raw
  http caller.
- **write** — the body streams into a `.part` file in the root while
  `SHA256Digest.Hasher` runs, is `fsync`ed and closed, then atomically moved to
  `<root>/<path>` (replacing an existing file of the same name). intermediate
  directories are created only for `.under(prefix:)`. any refusal removes the
  `.part` file.
- **answers** — `200` with the `UploadReceipt` JSON, or the refusal status with
  `{"ok":false,"error":"…"}` (`Cache-Control: no-store`).

### HTTP range

`HTTPByteRange.resolve(_:total:)` returns `.satisfiable(range)` or
`.unsatisfiable` from a `Range` header. the asset responder adds
`Accept-Ranges: bytes`, answers `206` with `Content-Range`, `416` for an
unsatisfiable range, and resolves against the compressed variant actually
selected. `AssetConditions` carries `range`, `ifRange` and `ifNoneMatch` read
off one request; an `If-Range` that names a different variant's ETag falls back
to the full representation.

### CSP capabilities

`ClientBoot.CSPCapability` builds one directive at a time instead of loosening
the global policy:

| case | directive |
|---|---|
| `.wasm` | no directive of its own — `HTMLDocument` selects the wasm base, adding `'wasm-unsafe-eval'` to `script-src` beside the render nonce |
| `.localMedia` | `media-src 'self' blob: data:` |
| `.workers` | `worker-src 'self' blob:` |
| `.sandboxedExtensions(origins:)` | `frame-src` naming exactly the normalized origins |

`HTMLDocument(contentSecurityPolicyExtras:)` / `WebUIDocument` merge the
directive into the effective policy per name; the render nonce is carried over,
and a host policy that names no `'nonce-…'` source suppresses the pre-paint
theme prelude rather than shipping a script the browser refuses.

### extension host

| Type | Members | Description |
|---|---|---|
| `ExtensionManifest` | `source`, `origin`, `capabilities`, `capabilityAttribute`, `cspCapability` | validates a frame source (`https`/`http`, no credentials/fragment), re-serializes the origin, and derives the `frame-src` grant |
| `ExtensionCapability` | `readDocument`, `writeSelection`, `notify` | the closed method vocabulary; anything else is refused and counted |
| `ExtensionHostView` | `init(manifest:height:)` | renders the `allow-scripts` iframe + `data-webui-extension`/`data-ext-*` mount point |

the runtime mints a `MessageChannel` port only after an opaque-origin
(`event.origin === "null"`) hello from the frame's own `contentWindow`, and only
for a hello naming the manifest's id. a frame with `allow-same-origin`, a tuple
origin, or an undeclared method never reaches the host. see
`Documentation/BEHAVIOUR.md` for the emitted attributes.

### hosting as a Service

`WebUIServerService` wraps the server for `swift-service-lifecycle`, so a
long-lived page server starts and stops inside a `ServiceGroup` instead of
owning its own process lifecycle:

```swift,illustrative="service-group excerpt — server and logger built above"
let group = ServiceGroup(
    services: [WebUIServerService(server: server)],
    logger: logger
)
try await group.run()
```

a bind failure propagates out of `run()`, so a server that cannot listen fails
startup rather than reporting itself ready.

### WebApp and `@WebSceneBuilder`

`WebApp` is a whole server as one value: a typed scene route table, the client
config every page carries, and one `ServiceGroup` that runs it.

```swift,illustrative="type-signature excerpt — WebApp protocol"
public protocol WebApp: Sendable {
    init()
    var configuration: WebUIServerConfig { get }            // default: WebUIServerConfig()
    var extraServices: [any Service] { get }                // default: []
    var maximumGracefulShutdownDuration: Duration { get }   // default: .seconds(5)
    func configure(server: WebUIServer) async               // default: {}
    @WebSceneBuilder var body: [WebSceneItem] { get }
}
```

- `@resultBuilder public enum WebSceneBuilder` builds `[WebSceneItem]` (the one
  scene builder; `@ViewBuilder` stays the only view builder).
- `WebSceneItem` cases: `.page(any RoutePath.Type, any WebPage.Type)` (a plain
  page whose `static func document(for:runtime:) throws -> any BufferRendering`
  answers a request), `.stateful(any RoutePath.Type, any SceneStatefulPage.Type,
  store: (any SceneStore)?, document: SceneDocument)` (one store + render loop
  per render session; `document` is `@Sendable (String, RuntimeConfig) -> String`),
  the node-preserving `.viewStateful(…, document: ViewSceneDocument)` (also
  spelled `.stateful(…, document: (ViewNode, RuntimeConfig) -> any BufferRendering)`),
  the rendered-body `.renderedStateful(…, document: RenderedSceneDocument)`
  (spelled `WebSceneItem.rendered(_:_:store:document:)` — a distinct base name,
  not a third `.stateful` overload, so an inline trailing closure resolves
  without ambiguity),
  `.island(any RoutePath.Type, any Island.Type, page: any WebPage.Type)`,
  `.post(any RoutePath.Type, handler)`, `.upload(any RoutePath.Type, handler)`,
  `.sse(any RoutePath.Type, handler)`, `.responder(HTTPMethod, any RoutePath.Type,
  any Responder)` and `.routes([Route])`; `.durable` mounts the four room services
  (`WALThreadPoolService`, `DiskWALStore`, `PresenceBeacon`, `RoomDirectory`) and
  the default `room` transport (`RoomIngress`), keyed by `WebApp.durableRoomID`
  (`"app"` unless overridden).
- `WebApp.run()` builds the plan (mints the `BuildStamp`, folds the render token,
  island capabilities and stamp into every page's `RuntimeConfig`, wires stateful
  scenes' observation to the server, calls `configure(server:)`), declares the
  app's services **before** the listener so the group's reverse stop takes the
  listener down first, and runs one `ServiceGroup` with
  `maximumGracefulShutdownDuration` as the finite escalation bound (precondition
  `> .zero`). `WebApp.main()` is `try await Self().run()`. cleanup lives at the
  end of the group's `run()` — there is no `shutdown()` on the type. a custom
  long-lived service with cleanup must register a graceful-shutdown handler
  through `withGracefulShutdownHandler`; a simple periodic task uses
  `PeriodicService`.
- **known gap:** automatic observation (a stateful-scene diff pushed on commit)
  covers the string-document `.stateful` and rendered-body `.renderedStateful`
  arms; the node-preserving `.viewStateful` arm has no `StatefulPageSession` in
  this release and is not auto-observed. the rendered-body arm hands its
  document the loop's body with the manifest the walk harvested
  (`RenderedBody(markup:manifest:)`), so a `WebUIDocument(rendered:)` document
  folds the styles, island grants and CSP source without re-trusting bytes.
  every stateful scene's document receives the body wrapped in
  `Div(id: WebUIServer.pageRegion)` (the string and rendered arms from the
  render loop, the node-preserving arm around its body node), so a whole-page
  refresh or a full-page scene patch is a page-region fragment rather than a
  reload; a scene's store is seeded with an anonymous `PageSeed(sessionKey:)`
  (the render token's session key, no identity or roles).

### PeriodicService

`public struct PeriodicService: Service, Sendable` runs a throwing body every
`interval`, graceful-shutdown-safe by construction (shutdown ends `run()` without
waiting out the group's `maximumGracefulShutdownDuration`; no task outlives
`run()`, there is no `shutdown()` method):

```swift,illustrative="type-signature excerpt — PeriodicService initializer"
public init(
    every interval: Duration,
    clock: any PeriodicClock = ContinuousPeriodicClock(),
    logger: Logger = Logger(label: "webui.periodic"),
    _ body: @escaping @Sendable () async throws -> Void
)
```

a precondition requires `interval > .zero`. `PeriodicClock` (`sleep(for:)`) is
injectable so a test drives the loop without real time; `ContinuousPeriodicClock`
is the wall clock (`Task.sleep`). the loop and a `gracefulShutdown()` sibling race
in one task group: `CancellationError` from either is a clean return, any other
error cancels and drains the sibling, then rethrows. final work belongs inside
`body` itself.

**dynamic cadence.** a second initializer asks for each cycle's interval:

```swift,illustrative="type-signature excerpt — PeriodicService dynamic initializer"
public init(
    clock: any PeriodicClock = ContinuousPeriodicClock(),
    logger: Logger = Logger(label: "webui.periodic"),
    interval next: @escaping @Sendable () async -> Duration,
    _ body: @escaping @Sendable () async throws -> Void
)
```

the loop sleeps exactly the `Duration` `next()` answers for that cycle (no elapsed
time gate, no fixed heartbeat). a non-positive answer is floored to
`.milliseconds(1)` so a zero cadence cannot spin the body; `interval` reads
`.zero` on this door because there is no fixed interval.

see `Sources/WebUIExample/main.swift` — the reference demos are `WebApp`s
(`BasicDemo` on :9090, `AuthDemo --auth` on :9091), with the pipeline entirely
inside `WebUIServer`.

## WebUIExample

the example executables wrap `WebApp`s: `WebUIExample` (basic demo, :9090) and
`WebUIExample --auth` (the auth demo, :9091). the framework routes
(`/__assets/css`, `/ui/webui-kernel.js`, `/ui/webui-engine.js`,
`/ui/webui-shell.js`, …) are served by `WebUIServer`, not by the demo.

**Ports:** 9090 (basic), 9091 (`--auth`), overridable positionally or
`--port N`.

## WebUIAuth

authentication + sessions foundation for WebUI backends. design rationale and
threat model live in `Documentation/AUTH_SESSIONS.md`.

### Identity model

| Type | Description |
|---|---|
| `Identity` | `{ id: String, roles: Set<String> }` — `Codable`, `Hashable`, `Sendable`. `id` is the backend's stable identifier; `roles` is the role set guards branch on |
| `Role` | well-known role strings: `Role.member` (`"member"`), `Role.admin` (`"admin"`) |
| `Credential` | `{ username: String, secret: [UInt8] }` — raw password bytes, single-use |

### Sessions

| Type | Description |
|---|---|
| `AuthenticatedSession` | `{ id: [UInt8], tokenHash: [UInt8], identityID: String, csrfSeed: [UInt8], createdAt, expiresAt, lastSeenAt }` — the raw token never reaches storage, only its SHA-256 `tokenHash`. `id` is 16 random bytes |
| `SessionToken.generate()` | 32 bytes from rawdog's `generateSecureRandomBytes` **only** — fails loudly on entropy failure, no PRNG fallback |
| `SessionToken.hash(_:)` | SHA-256 of a token — the only form a store may persist |

### Protocols

| Protocol | Job |
|---|---|
| `AuthSessionStore` | `create` / `find(tokenHash:)` / `touch` / `invalidate(id:)` / `invalidateAll(for:)` / `listSessions(for:)` / `purgeExpired(before:)` — `AuthStoreError` = `.duplicateSession`, `.notFound`, `.malformedRecord(String)`, `.capacityExceeded` |

### Stores

| Store | Notes |
|---|---|
| `InMemoryAuthSessionStore` | actor-backed test double + reference semantics: primary id map, tokenHash index, per-identity reverse index |
| *(your own)* | `AuthSessionStore` is the contract for persistent stores — the core ships no database dependency |

### Cookies

| Type | Description |
|---|---|
| `HTTPCookie` | `name`/`value`/`Attributes` (`expires`, `maxAge`, `domain`, `path`, `secure`, `httpOnly`, `sameSite`). `setCookieHeaderValue()` throws on violation of the `__Host-` rules (Secure required, no Domain, `Path=/`) |
| `HTTPCookie.SameSite` | `.lax` / `.strict` / `.none` |
| `CookieParser.requestCookies(_:)` | quote-aware request-cookie parse: `$`-attributes ignored, values trimmed and unquoted |

### Password verification

| Type | Description |
|---|---|
| `Argon2Parameters` | `timeCost` / `memoryCostKiB` / `parallelism`; `Argon2Parameters.interactive` (19 MiB, t=2, p=1 — OWASP interactive) and `Argon2Parameters.recommended` (64 MiB, t=3, p=4) |
| `PasswordRecord` | `{ salt, hash, parameters }` with PHC-shaped `encodedString()` / `init(encoded:)` round-trip |
| `PasswordVerifier.hash()` / `.verify()` / `.makeSalt()` | Argon2id built on rawdog `RAW_argon2`; verify = re-hash + `constantTimeEquals` |
| `PasswordVerifier.dummyRecord()` | same-cost hash for unknown users — equalizes "user exists" vs "unknown" timing |

### Context

| Type | Description |
|---|---|
| `AuthContext` | `@TaskLocal` carrying `(session, identity?)` — set around authenticated renders and around event dispatch; `hasRole(_:)` helper. mirrors `RenderContext` mechanics |

### Hardening controls

| Type | Description |
|---|---|
| `AsyncSemaphore` | async counting semaphore for expensive verifications (the Argon2 concurrency cap). `wait()` suspends, never blocks a thread; `signal()` releases. `Mutex` (Swift `Synchronization`) guarded; waiters resume outside the lock |
| `LoginThrottle` | fixed-window attempt limiter keyed by caller strings (`"ip:…"`, `"user:…"`). `record(_:now:)` returns whether the attempt is within the window budget; `reset(_:)` clears on success; `prune(before:)` bounds memory |
| `SingleUseTokenStore` | bounded, expiring set of reserved + consumed stateless tokens; makes pre-auth CSRF tokens single-use. `reserve(_:expiresAt:key:)` budgets unsubmitted issuance per key (`maxOutstandingPerKey`, default 5) so one issuer cannot stockpile tokens and flood the store past capacity; `consume(_:expiresAt:key:)` records the token (releasing the issuer's budget) and fails closed at capacity |

## Passkeys (in `WebUIAuth`)

passkey (WebAuthn) ceremonies — registration and assertion — against injected
stores and a P-256 verifier, plus the browser bridge and the two views that emit
it. architecture, wire shapes, the security table and the host recipe live in
`Documentation/PASSKEYS.md`.

an rp id is a registrable domain suffix of the page's host: use `localhost` for
a loopback host, never `127.0.0.1` (an ip literal is refused by the browser).

### Relying party

| Type | Description |
|---|---|
| `PasskeyRelyingParty` | `init(rpID:rpName:origin:credentials:challenges:verifier:userVerification:now:) throws` — validates the host pair at construction and is the only door a ceremony response is accepted through |
| `beginRegistration(for:identityID:budgetKey:binding:)` | mints a 32-byte challenge bound to `binding`, stores the pending registration, encodes the options |
| `finishRegistration(_:binding:)` | consumes the challenge, then type/origin/rpIdHash/flags/attestation checks, then stores the credential |
| `beginAuthentication(budgetKey:)` / `beginAuthentication(for:budgetKey:)` | discoverable or user-scoped assertion options |
| `finishAuthentication(_:)` | consumes, checks, verifies ES256 over the **stored** key, enforces the sign-count rule through a compare-and-set |
| `PasskeyRegistration` / `PasskeyAssertion` | the accepted results (`credential` + `attestationFormat`; `credentialID`/`identityID`/`userHandle`/`userVerified`/`backedUp`/`signCount`) |

### Value types and stores

| Type | Description |
|---|---|
| `PasskeyUser` | `{ id: [UInt8], name, displayName }` — `init(id:name:displayName:) throws`; `handle(for:)` derives the stable 16-byte handle |
| `PasskeyCredential` | the stored credential: id, identity, user handle, COSE key, sign count, transports, aaguid, backup flags, timestamps; `updating(signCount:lastUsedAt:)` returns the counter-moved value for a persistent store's compare-and-set |
| `PasskeyChallenge` / `PendingRegistration` | challenge value, ceremony, binding, expiry, pending user — `Codable` so a host store can persist it |
| `PasskeyCredentialStore` / `PasskeyChallengeStore` | the two seams; `recordAssertion` is a compare-and-set on the counter, `consume` is single-use |
| `InMemoryPasskeyCredentialStore` / `InMemoryPasskeyChallengeStore` | actor-backed references; the challenge store takes an injected `now` clock and budgets outstanding challenges per key |
| `PasskeySignatureVerifier` / `RawP256Verifier` | the verifier seam and its ES256 implementation over rawdog's `RAW_p256` |
| `PasskeyCeremonyKind` / `RegistrationCeremony` / `AuthenticationCeremony` | ceremony metadata (`webauthnType`, `mode`, `defaultLabel`, `optionsJSON`) |

### Wire types

| Type | Description |
|---|---|
| `RegistrationOptions` / `AuthenticationOptions` | `json` is the inner options object the bridge wraps as `{ publicKey }` |
| `RegistrationResponse` / `AssertionResponse` | parse the `PublicKeyCredential.toJSON()` shape; binary fields are unpadded base64url |
| `CredentialDescriptor` / `AuthenticatorTransport` | the transport vocabulary and the exclusion list |
| `PasskeyWireError` | typed refusals; none carries an attacker-controlled payload |

### Views

| Type | Description |
|---|---|
| `PasskeyButton<C: PasskeyCeremonyKind>` | single-root styled control: wraps the inert options block, the control, a `role="alert"` error paragraph and the bridge tag in one root. `init(_ label: String? = nil, ceremony:, endpoint:, csrfToken: String? = nil, class: ClassName? = nil, variant: PasskeyButtonVariant = .primary, testHook: (any TestHook)? = nil)`; the typed `csrf: PasskeyCSRF` door pairs the token with its scope (`PasskeyButtonVariant`: `.primary`/…, `PasskeyCSRF`) |
| `PasskeyAutofill<C: PasskeyCeremonyKind>` | the conditional-UI input (`autocomplete="username webauthn"`), one `<div class="passkey-autofill">` root around the inert options block, the control and the runtime script. `init(ceremony:, endpoint:, placeholder: String = "username", csrfToken: String? = nil, class: ClassName? = nil, testHook: (any TestHook)? = nil)` (bare door) and `init(ceremony:, endpoint:, placeholder:, label: String, csrf: PasskeyCSRF? = nil, class: ClassName? = nil, testHook: (any TestHook)? = nil)` (labelled door: a declaration-site `label`/`input` pair, `name="username"`, the error paragraph's token derived from the same id). the caller's `class` merges after `passkey-autofill`; `testHook` lands on the root as `data-testid`. the sheet styles `.passkey-autofill` as `display: contents` so the wrapper is layout-neutral |
| `PasskeyRuntime` | `scriptPath` (`/ui/passkeys.js`) and `scriptTag`; serve the generated `PasskeysJS` asset at that path |
| `PasskeyCeremonyMode` | `.register` / `.signin` — the `data-webui-passkey` value |

### Errors

`PasskeyConfigurationError` (construction), `PasskeyError` (ceremony refusals —
`challengeRejected`, `originMismatch`, `ceremonyTypeMismatch`,
`relyingPartyMismatch`, `userNotPresent`, `userVerificationRequired`,
`malformedAuthenticatorData`, `unsupportedAlgorithm`, `credentialNotFound`,
`userHandleMismatch`, `signCountRegression`, `credentialAlreadyRegistered`),
`P256VerificationError`, `PasskeyStoreError`.

## application state (in `WebUIServer`, hosted doors in `WebUIHost`)

the application-state layer. a page is a pure function of its state, a control
mutates that state, and the host re-renders — no handler authors a fragment.

| Type | Description |
|---|---|
| `Store<State>` | one page instance's committed state. `final class` over a `Mutex` (not an actor: render is synchronous and cannot `await`). `read()`, `mutate { }` (throwing) / `commit { }` (non-throwing), monotonic `revision`, `binding`, `observe(_:session:)` |
| `StateStore<State>` | the port: `read()` / `mutate(_:)` / `revision`. synchronous by contract |
| `StatefulPage` | `associatedtype State: Sendable`, `associatedtype Body: View`, `initialState()`, `initialState(for: PageSeed)` (defaults to `initialState()`; a page that seeds from the principal reads `seed.identityID` / `seed.roles`), `localization(for: State) -> WebUILocalization?` (defaults to nil; the loop reads the state it is about to render and installs the catalog **before** the body renders, so the first render already speaks the locale), `body(_ state: State) -> Body` **or** `body(_ state: Binding<State>) -> Body` (implement one; each default forwards to the other, and the render loop calls the binding door). `binding` / `stateBinding` read the pass's bound store; the body receives the only state it may see |
| `PageSeed` | who a page's store is seeded for, as auth-free strings: `sessionKey: SessionKey`, `identityID: String?`, `roles: Set<String>` (`init(sessionKey:identityID:roles:)`). `SessionPages.render` builds it from the request's principal (`PageSeed(from: AuthContext)` in `WebUIHost`, plus `seed.principal: PagePrincipal`); a `WebApp` stateful scene seeds with `PageSeed(sessionKey:)` — the token's session key, no identity |
| `PagePrincipal` | the view-facing principal (`identityID: String?`, `roles: Set<String>`, `init(identityID:roles:)`, `.anonymous`) — in `WebUI`, auth-free. `RenderContext.principal` carries it and `EnvironmentValues.principal` exposes it, so a body reads it with `@Environment(\.principal) var principal` |
| `StatefulPageSession<Page>` | the render loop (`init(_ page:store:maxRenderPasses: Int = 3, policy: RegionPolicy = .default)`). `render(in:)` and `patch(in:)` take a `RenderContext` and return the package `PageRender` / a public `PagePatch?`. `patch` renders, settles against the store's revision (`maxRenderPasses`, default 3), and diffs the region digest under `policy`. `patchWhenIdle(in:) async -> PagePatch?` is the waiting door: it parks on a Mutex-guarded waiter list (resumed when the in-flight pass releases its claim) instead of coalescing to nil — the scene observation's busy path uses it, with no `Task.yield()` retry loop and no exhausted-retry warning. every rendered body is wrapped in `Div(id: WebUIServer.pageRegion)` (the page's own wrapper is kept — one wrapper, never two), and the diff is derived from the body inside that wrapper, so the coarse default policy keeps its per-control granularity. it begins the router session itself — never wrap it in `EventRouter.begin`. `updatePage(_:)` swaps the page value the loop renders while keeping the session's `Store` (its state) and the `RenderBaseline` (its diff baseline) — a page rebuilt per request (a new value each render) drops into the existing loop instead of starting a fresh baseline |
| `PagePatch` | `html`, `revision`, `changedRegions: [RegionID]`, `fragments: [FragmentUpdate]`, `isFullPage`, `passes`. `html` is always the whole page at that revision; `fragments` is the per-control bytes that moved — one entry per `data-component-id` element whose bytes changed, and empty when the wire cannot express the change (a first render, a value outside every control, a control that appeared or vanished). the fragment verdict is `fragments.isEmpty`, not `isFullPage` |
| `SessionStores` | one `Store` per `(page, session)`. `resolve(for:initial:)` returns the store plus the idle sessions the insert reaped (callers end those router sessions); `markLive` / `markClosed` / `isLive`; eviction is idle-only, so a live page is never reaped. `idleGraceTicks` (default 15) is how many `reapIdle()` ticks a closed session survives before it is dropped, so a transient socket drop can reconnect; `0` restores immediate reaping. `sessions` returns keys sorted lexicographically by hash bytes (not insertion order) |
| `StateBinding<State>` | the typed door a render hands its controls: `revision` (the snapshot the render saw), `currentRevision` (the store's live revision, wired by `Store.binding`), `read` (the two-way half when a reader was handed over), `mutate(_:)` for an `inout` write and `mutate<R: Sendable>(_:) -> R` for a value-returning write (the result rides out through the same single commit door), `fieldBinding(_ keyPath:) -> Binding<Subject>?` (the instance-shaped projection onto one state field; getter reads the store, setter commits through `mutate(_:)`), and `AnyStateBinding` — a binding has no html door |
| `StateMutationTally` / `StateMutationScope` | the record a dispatch installs (`StateMutationScope.tally`, a `@TaskLocal`) so every `StateBinding.mutate` in that task reports the revision span it moved: `count`, `lastRevision`, `revisions` (`(from:to:)`), `record(from:to:)`. `WebUIServer` reads it after a handler answers `.unchanged`: a handler that **mutated** the store and still returned `.unchanged` earns a once-per-component warning — `handler for <id> mutated session state (rev X → Y) but returned .unchanged …` — and `.unchanged` still ships 0 frames |
| `StateRenderScope` | `@TaskLocal` binding the current render pass. `StatefulPage.binding` reads it; nil outside a state-bound render |
| `PageActions<State>` / `PageScope` (in `WebUIHost`) | the *hosted* door: `handler(_ mutation: (inout State) -> Void)` and `handler(_ mutation: (EventData, inout State) -> Void)` return an `OutcomeHandler` that commits and then renders the same session loop, so the answer to a click is the patch the mutation caused. `AnyPageActions` is the erased shape (`revision`); `PageScope.current` / `PageScope.actions(of:)` is the task-local the pass installs; `StatefulPage.actions` reads it, and it is nil outside a render the host drove — which is what lets a page that also renders standalone degrade visibly instead of shipping dead controls |
| `.onClick(binding)` `.onSubmit(binding)` `.onInput(binding)` `.onChange(binding)` `.on(_:binding)` | handler sugars: `(StateBinding<State>) -> Void`. the handler mutates and returns nothing. the markup is byte-identical to `.onClick(id:perform:)` / `.on(_:outcome:)` — only the handler body differs |
| `Mutation<State>` | a described mutation (`apply: (inout State) -> Void`), for a caller that passes intent instead of a closure |
| `StateObserver` / `PageSubscription` | `stateDidChange(revision:session:)` after a commit, and the subscription that turns it into at most one `PagePatch`, dropping out-of-order revisions. when the loop is busy (`loop.patch(in:)` returns `nil`) the subscription calls `onBusy?()` and returns: with `onBusy` `nil` that committed revision is **silently dropped** — supply `onBusy` to schedule a retry if no revision may go unshipped |
| `SessionPatchSink` | the producer-push seam (`push(_:to:)`, `send(_:to:)`) `WebUIServer` conforms to; every door no-ops on empty input, before `start()`, and when no socket is bound to the session |

## WebUIHost

the multi-tenant composition point: the one target that knows `WebUI`,
`WebUIServer` and `WebUIAuth` together. `WebUIServer` has no edge to
`WebUIAuth`, and that absent edge is the compile-time proof that identity is
not the transport's job.

### Ports

| Protocol | Job |
|---|---|
| `PrincipalResolver` | `principal(for: HTTPRequest) async throws -> AuthContext?`. absent / malformed / expired / revoked credentials are `nil`, never an error; only an undeterminable answer throws |
| `PageCatalog` | `responder(for:principal:)` (guarded) and `responder(for:)` (the anonymous door). the two `nil`s are deliberately not distinguished |
| `SessionRouterTable` | `router(for:renderToken:)` → `(router, liveToken, needsRefresh)?`; `bind(_:session:renderToken:)`; `drop(session:)` ends every router the session bound |
| `RevocationBus` | `track(_:session:)` / `untrack(_:)` / `revoke(session:)` over `ConnectionToken` (an id plus a close action, so the bus never names a transport) |
| `SessionRevocation` | `endSession(tokenHash:)` — the store half of logout, paired with the bus |
| `IdentityDirectory` | `identity(for:)` — the roles a session's `identityID` carries; `DictionaryIdentityDirectory` is the fixed table |
| `RequestAuthorizer` | (`WebUIServer`) `authorize(_ request: HTTPRequest) async -> SessionKey?`. the server asks it about the page route and about the `/ws` upgrade, and stamps the answer on `HTTPRequest.principal`. non-throwing by design: a resolver failure is "no session", never a dead socket. `HostAuthorizer` is the conformance over any `PrincipalResolver` |
| `SocketLifecycleObserver` | (`WebUIServer`) `socketOpened(session:)` / `socketClosed(session:)`, once at each end on every exit path, and never at all for a connection that failed to upgrade. `SessionLivenessObserver` is the conformance that keeps `SessionStores`' liveness table honest |

### Types

| Type | Description |
|---|---|
| `AuthenticatedHost` | `struct` façade over resolver + catalog + table + revocation + sessions + the per-session state layer (`pages`, and `stores` as its registry). a `Responder` (so it drops into a `Router` route); `dispatch(_:session:renderToken:) -> EventDispatch`; `store(for:initial:)`; `signOut(_:)` / `signOut(for:)`; `sessionCookie(token:maxAge:)`; `activeSessions: [SessionKey]` (the store registry's keys in its sorted order). `secureCookies` defaults `true`; the loopback demo opts out with `false` |
| `EventDispatch` | `outcome: HandlerOutcome` + `refreshedToken: RenderKey?`. `isRefused` is the `.fail(code: "token")` case — the transport closes the socket on it |
| `CookieSessionResolver` | `PrincipalResolver` + `SessionRevocation`: cookie (base64url, 32 bytes) → `SessionToken.hash` → store → `AuthContext`. also `sessionCookie(...)` / `clearingCookie(...)`. `principal(for:)` falls back to `HTTPRequest.principal` when the request presents no cookie of its name (a synthetic refresh carries the session key the server already authorized instead of a cookie) — a request that **does** present a cookie, valid or not, never falls back, so a stale cookie still fails closed |
| `AuthenticatedCatalog` | `[Page]` + `loginPath` + the table every render binds into + `unauthenticated: UnauthenticatedPolicy` (default `.redirect(to: loginPath)`) + `forbidden: ForbiddenPolicy` (default `.notFound`). matching is `PathPattern` specificity; an anonymous request for a known page gets the `unauthenticated` answer |
| `StaticCatalog` | exact-path table that ignores the principal — the public-page half |
| `Page` / `PageRequest` / `RenderedPage` | the declared/resolved split. `Page` is `Sendable` and holds no router, token or identity; `PageRequest.render(on:_:)` renders one pass under the right `RenderContext` and returns the `RenderedPage` the catalog binds |
| `RouterTable` | `final class` + `Mutex`. per session, `maxRendersPerSession` recent render tokens (default 8) each bound to the router its pass registered into, plus a bounded forward chain: an evicted token resolves to the token that replaced it and reports `needsRefresh` |
| `SocketRevocationBus` | `actor`: session → live connections; `revoke` drains the map before closing, so a re-entrant `untrack` finds nothing |
| `ConnectionToken` | `id` + `close: @Sendable () -> Void`; `next(close:)` draws a process-unique id |
| `SessionKey` / `RenderKey` | the two routing keys (in `WebUI`): a session's token hash and one render token |
| `SessionCookie` | `typealias` for `HTTPCookie` |
| `AuthenticatedHostService` | the whole product as a `Service`: the server, the host's four ports, the per-session state layer and an `IdleSessionReaper` in one `ServiceGroup`, started and stopped together. the primary init takes the ports and the composition knobs — `init(resolver:routers:revocation:sessions:stores:loginPath:cookieName:secureCookies:config:shutdownGrace:logger:extraRoutes:unauthenticated:forbidden:notFound:routes:)` — and builds the host, the catalog and the server: `routes` receives the `SessionPages` so a page value is never built before the store it renders is reachable; `extraRoutes: [Route]` ride alongside the page routes (after them, so a wildcard catch-all never shadows a declared page) — the door a host uses to serve its login form and logout route in the same table; `unauthenticated: UnauthenticatedPolicy?` (`nil` defaults to `.redirect(to: loginPath)`), `forbidden: ForbiddenPolicy` (default `.notFound`), and `notFound: (@Sendable (HTTPRequest, AuthContext?) async throws -> HTTPResponse)?` mounts a friendly-404 catch-all (`/*rest` and `/`, after the extra routes). the convenience init installs all four security seams unconditionally: `authorizer` (`HostAuthorizer`), `socketObserver` (`SessionLivenessObserver`), `renderTokenAuthorizer` (`HostRenderTokenAuthorizer`), and **`requireSessionAtUpgrade = true`** (an unauthenticated `/ws` upgrade is refused `403` before the `101`); `requireRenderToken` stays the config's value (default `true`). `init(host:server:config:shutdownGrace:logger:extras:)` hosts a composition assembled elsewhere and does not alter the seams. producer doors: `broadcast(_ patches:)`, `refresh(session:)`, and `refreshAllSessions()` — re-renders every live session's loop (`SessionPages.refreshAll()`) and pushes each session's diff to that session's own render sessions through `WebUIServer.push(_:to:)`, so no session's bytes reach another session's socket |
| `UnauthenticatedPolicy` | `.redirect(to: String)` (a `303` to a fixed destination), `.redirectPreservingNext(to: String)` (a `303` carrying a same-origin `?next=<path+query>` through `SameOriginPath.loginRedirect(loginPath:path:query:)`), `.custom(@Sendable (HTTPRequest) async throws -> HTTPResponse)` (the app answers). what an anonymous request to a known guarded path gets; the `AuthenticatedCatalog` default is `.redirect(to: loginPath)` |
| `ForbiddenPolicy` | `.notFound` (default — an authenticated principal the page's role guard refuses is not told the page exists) or `.respond(@Sendable (HTTPRequest, AuthContext) async throws -> HTTPResponse)` (the app's own 403 page) |
| `SameOriginPath` | `validate(_ raw: String) -> String?` (the safe same-origin path, or `nil`: one leading slash, no `//`, no backslash, no control byte) and `loginRedirect(loginPath:path:query:) -> String` (`loginPath` alone for an invalid or self-target, else `?next=<percent-encoded path+query>`). the same-origin `?next=` helpers `UnauthenticatedPolicy.redirectPreservingNext` and a login page share |
| `HostedDocument` | what a `DocumentBuilder` receives: `body: String` (the rendered page body, verbatim), `renderedBody: RenderedBody` (the typed door: the same bytes with `manifest`), `renderToken: RenderToken`, `manifest: DocumentManifest` (the styles, islands and framework markup the render walk harvested), `localized: WebUILocalization?` (the catalog the page named for the state it rendered — the builder runs under `RenderContext.$documentLocalized` with it, so a `WebUIDocument` that declares no locale still emits `<html lang dir>` from it; `plainDocument` also applies it with `.locale(...)`). a custom builder passes `doc.renderedBody` to `WebUIDocument(rendered:)` — or the manifest-safe `WebUIDocument(hosted:title:includeRuntime:)`, which keeps the manifest, the render token and `localized` — or re-emits `doc.manifest.compiledStyles.css` (and the manifest's islands) by hand; otherwise the page ships with its declared styles missing |
| `SessionPages` | the per-session render table: one `Store` per session (via `SessionStores`), one `HostedPage` (loop, and therefore the `RenderBaseline`) per session and page, and the `EventRouter` every pass registers into. `page(_:at:title:requiresRole:document:)` declares a page (`document: DocumentBuilder? = nil`, defaulting to `plainDocument(title:)`); `plainDocument(title:styleSharding:)` is the default document — a `WebUIDocument(rendered:)` that adds the `WebUIServer.pageRegion` wrapper only when the body carries none (the loop already wraps every stateful body, so a delivered page ships exactly one page region), folds the manifest and links the design-system sheet, no `Raw`; `styleSharding: StyleSharding = .full` is defaulted, so an existing caller's bytes do not move and `.automatic` opts the hosted page into the render-time pruned shard (registered per content address, linked alone); `render(_:for:document:)` seeds the store from the request's principal (`page.initialState(for: PageSeed(from: request.principal))`), sets the pass's `RenderContext.principal` so `@Environment(\.principal)` reads it, renders the session's own store, and binds the render token into the router table itself (`routers.bind(context.router, session: key, renderToken:)`) — `RouterTable.bind` is idempotent for the same triple, so a render is never unbound even when a caller bypasses `AuthenticatedCatalog`, and its controls are never silently dead; `store(for:initial:)` is the door a test or a background job reaches a session's state through. `refreshAll() async -> [(SessionKey, [FragmentUpdate])]` re-renders every live loop against its own store, router and baseline and answers the moved fragments per session (a session whose page did not move, or whose loop is busy, is absent). `DocumentBuilder` is `@Sendable (HostedDocument) -> String`; `SessionPageError` is `.stateTypeConflict` / `.renderBusy`. the server must be handed `events` (`WebUIServer.init(router:eventRouter:…)`), or a rendered page's controls are unreachable from its socket |
| `PasswordLoginCeremony` | the composed password sign-in ceremony (see `Documentation/AUTH_SESSIONS.md` § PasswordLoginCeremony): `Account(identityID:username:roles:record:)`, `Scope: String, CSRFScope` (`login`/`logout`), `init(accounts:verifier:store:resolver:host:csrfSecret:loginPath:logoutPath:sessionLifetime:)` (`loginPath` defaults `/login`, `logoutPath` `/logout`), `routes(login:)` → `[Route]` (`GET login`, `POST login`, `POST logout`), `logoutToken()` (the compatibility door, `try? … ?? ""`) and the static `logoutToken(secret: String, lifetime: TimeInterval) throws -> String` — the sign-out form token a page renderer mints before any ceremony exists, same scope and secret, no silent swallow. preserves consume-before-KDF, the dummy verify for an unknown username (at the strongest parameters any account declares, so an unknown user never costs less than a wrong password), the 60/min mint throttle (page loads AND failure tokens) and the 20/min per-account throttle, 429 + `Retry-After`, and the host's httpOnly cookie; each page load's token is reserved under its own per-render key, so unsubmitted forms never spend another visitor's outstanding budget |
| `IdleSessionReaper` / `LifecycleClock` | a `Service` that ticks `SessionStores.reapIdle()` (honouring `idleGraceTicks`) and drops each reaped session's routers. the interval is a dependency and the *sleeping* is one (`LifecycleClock`, production conformer `ContinuousLifecycleClock`), so a test drives the same loop with no real time. cleanup is the last thing `run()` does |

## Auth demo (`WebUIExample --auth`)

a login-gated interactive demo on :9091 (sign in with `admin` / `password`),
built on `WebUIHost` + `WebUIServer`. it is the framework's worked
case for **the composition**: an authenticated, multi-tenant, stateful app is a
`StatefulPage` per screen plus one `AuthenticatedHostService`, and the app owns
its login ceremony and nothing else. **710 lines**, down from 741 — and the 309
lines of hand-rolled NIO transport the 741 still carried are gone, along with
the hand-rolled cookie parsing and `Set-Cookie` writing. the app now builds one
composable `AuthenticatedHostService` with `extraRoutes:` for its ceremony
routes, an `unauthenticated: .redirectPreservingNext(to: "/login")` policy, and
a dashboard document built by `WebUIDocument(hosted:title:)`.

demonstrates: a runtime-free login page (native POST, synchronizer CSRF,
hardened CSP), single-use login CSRF tokens with a per-issuer outstanding
budget, per-account submit + global mint throttles, a global Argon2id
concurrency cap on a dedicated `NIOThreadPool`, `SessionToken` + in-memory store
+ cookie issuance, `CookieSessionResolver`, `AuthenticatedCatalog` with one
authenticated page, `SessionPages` (one `Store` and one render loop per session,
so two signed-in people patch independently), a `StatefulPage` dashboard whose
controls are mutations shipped as fragments — the counter's value lives *inside*
the `data-component-id` element, so a click ships that control's bytes and not
the page — `HostAuthorizer`, `SessionLivenessObserver` and
`HostRenderTokenAuthorizer` wired by the service, `AuthenticatedHost.signOut`
(sockets, handler table, page state, session record, cleared cookie),
`IdleSessionReaper` on its own clock, an accept-time connection gate
(`--max-connections`, answered `503` + `Retry-After` at capacity), and
`Cache-Control: no-store` + `nosniff` + `X-Frame-Options` on every response —
the last four all the server's, not the app's.

**Endpoints:**
- `GET /login` — static login page (no JS runtime); mints and reserves a CSRF token
- `POST /login` — urlencoded credentials + single-use CSRF → `303` + `Set-Cookie`;
  `429` under throttle
- `GET /` — authenticated dashboard, else `303` to `/login` (from the catalog)
- `POST /logout` — CSRF-protected; `AuthenticatedHost.signOut` drops the socket,
  the handler table and the store record, and clears the cookie (`GET` → 405)
- `GET /__assets/css*`, `/ui/webui-kernel.js` (alias `/ui/webui-engine.js`),
  `/ui/webui-shell.js` — the framework's routes, served by `WebUIServer`
- `WebSocket /ws` — a frame is admitted only under a live render token

**Port:** 9091

**Flags:** `--port`, `--argon2-workers` (kdf pool, default 2),
`--max-connections` (default 256).

**What the app still writes, and why.** `WebUIHost` ships the composed login
ceremony (`PasswordLoginCeremony`, whose `routes(login:)` returns the
`GET login` / `POST login` / `POST logout` routes) and the principal-aware seed
(`PageSeed(from: AuthContext)` / `StatefulPage.initialState(for:)`), with
`RenderContext.principal` carrying the identity to `@Environment(\.principal)`.
the demo keeps its own worked ceremony (password + passkey) as the composition
example and now rides it on the composable init: `extraRoutes:` carries its six
ceremony routes beside the host's page, and `WebUIDocument(hosted:title:)`
builds the dashboard (the init also hands the server `pages.events`, so the
page's controls dispatch on the socket the server opened). the seams it still
pays for by hand:

- **no transport peer on `HTTPRequest`.** the server stamps no remote address,
  so an app-level per-IP throttle is impossible without the client choosing its
  own key (the auth demo keys its submit throttle per account and its mint
  budget on a single process-wide bucket).
- **upgrade authorization is opt-in.** `WebUIServerConfig.requireSessionAtUpgrade`
  defaults off on a raw config (on via `AuthenticatedHostService`); `Origin` is
  still never compared to `Host`.

the framework's own gaps on this path are recorded in `ARCHITECTURE.md` ("what
these products do not yet carry").

## WebUIBuild

the host-side build library the asset toolkit is made of: deterministic gzip, the
generated-source emitter, and the manifest. host-only by construction — it may import
Foundation, and the client build never links it. `Documentation/ASSETS.md` is the full
article (the two recipes, the manifest reference, the measured constraints that fix the
shape); this is the surface map.

```swift,illustrative="build-tool excerpt — WebUIBuild is host-only tooling"
// a consumer's tool: one call between the render and the file
let receipt = try WebUIAssetBuilder.emit(
    shipped: sheet, typeName: "MySheet",
    options: .init(minify: true, prose: .check, contentType: "text/css; charset=utf-8"),
    to: output
)
// a target's manifest: every entry becomes a WebUIShippedAsset conformance
let receipts = try WebUIAssetBuilder.embed(
    manifest: try WebUIAssetManifest.load(from: manifestURL), to: generatedURL
)
```

- `gzip(_ data: Data) -> Data?`, `gzip(_ text: String) -> Data?` — deterministic
  `gzip -n -9 -c`; `nil` when the build host has no working `gzip`, in which case the caller
  ships the raw bytes. the payload round-trips through a temporary file, never a two-pipe
  dance (which deadlocks once output outgrows the pipe buffer).
- `WebUIAssetBuilder.emit(shipped:typeName:options:to:) -> Emitted` — one payload in, one
  `WebUIShippedAsset` conformance named `typeName` out. the payload rides base64: no escaping
  can silently change bytes, and a byte literal is slow for the type checker at asset sizes.
- `WebUIAssetBuilder.Options` — `minify: Bool` (the framework's own `minifyCSS`),
  `prose: ProsePolicy` (`.off` | `.check`, the guard over the payload *as it will ship*),
  `contentType: String` (required; also decides the prose grammar).
- `Emitted` — the build's receipt: `typeName`, `bytes`, `gzipBytes: Int?`, `stamp`. for a
  directory bag the stamp is a build record (the digest of the sorted name+bytes stream),
  not a url address.
- `WebUIAssetManifest.load(from:)` — validated loading of `Assets/webui-assets.json`
  (`WebUIAssetManifest.Entry.Kind`: `file` | `text` | `directory`; optional `ceilingBytes` /
  `ceilingGzipBytes` pins, enforced during `embed`). unknown keys, unknown kinds, missing
  required fields, non-utf-8 text payloads and missing paths fail naming the entry.
- `ProsePolicy`, `ProseFinding` (the public re-exposure of the package-level guard's
  findings: `line` + `text`), and `WebUIBuildError` (`invalidTypeName`, `proseWouldShip`,
  `malformedManifest`, `missingAsset`, `overCeiling` — every case's `description` names the
  entry a build should fix).
- the lean-symbol audit (`Sources/WebUIBuild/LeanSymbolAudit.swift`) — the table the
  `wasm-island` verb runs over an artifact's symbol listing after the cross-build:
  `LeanSymbolRule` (`name`, `module`, `prefix`, `tier: LeanSymbolTier` — `.enforced` |
  `.deferred(owner:)` — `note`, `prefixes`, `substrings`, `scope: LeanSymbolScope` —
  `.all` | `.unicodeFree` — `isFamily`, `owner`), `LeanSymbolHit` (`symbol`, `module`,
  `rule`), and `LeanSymbolAuditReport` (`product`, `defined`, `enforced`, `deferred`,
  `unicodeFree`, `passed`, `rules` — **26 rules**: 25 `.all` host-only rows plus the
  table-last `.unicodeFree` `unicode-table` row — `enforcedRules`, `deferredRules`,
  `audit(symbols:product:unicodeFree:)`, `audit(nmListing:product:unicodeFree:)`,
  `symbols(fromNMListing:)`, `messageLines()`, `text()`, `jsonString()`). the
  `unicodeFree: Bool = false` argument tells the audit whether the product opted into the
  unicode-free contract, so the `unicode-table` row is enforced there and skipped
  otherwise. build-tooling API, not author-facing: `Documentation/ISLANDS.md` §6 is the
  contract.
- the kernel freeze (`Sources/WebUIBuild/KernelFreeze.swift`) — the second size
  gate beside the budget: `Role` (15 cases), `Row`, `Aggregate`, `Manifest`
  (`schema`, `state`, `files`, `routes`, `aggregate`, minifier pins),
  `Verification`, `Failure` (30 cases), the pinned ceilings
  (`ceilingBytes`/`ceilingGzipBytes`/`ceilingBrotliBytes` and the installer
  overheads) and the operations `verify(root:)` / `verify(root:manifestAt:)` /
  `verify(manifestText:root:)`, `measure(root:)`, `emit(root:to:)`,
  `emitIfRequested(...)`, `parse(_:)`, `canonicalText(of:)`, `serialize(_:)`,
  `placeholder()`. `Documentation/KERNEL.md` is the re-measure/re-freeze ceremony.
- `JSMinify` — the javascript minifier (`version = "jsmin/1"`):
  `minify(_:)`, `minify(utf8:)`, `proseFindings(in:)`, `tokens(_:)` (and
  `JSToken`, `Failure`). its source hash is pinned in `KernelFreeze`; see
  `Documentation/KERNEL.md`.

### the toolkit's other halves

- `WebUIShippedAsset` (`WebUI`) — the protocol generated code conforms to:
  `contentType`, `stamp` (the first 12 hex of the sha256 of `body`), `body: [UInt8]`,
  `gzip: [UInt8]?`. foundation-free, because generated code must conform without linking a
  server, the view dsl or a runtime.
- `WebUIAsset` (`WebUIServer`) — one value owning bytes, content type, variant and cache
  policy: `url` is the bare path plus `?v=<12 hex>`, `registration` is the bare path with a
  year-long `immutable` cache and the variant attached. `WebUIAsset(_ shipped:path:)` takes a
  generated conformance. registering the *stamped* path answers 404 — pinned as a test.
- `WebUIAsset.immutable` (defaulted `false`) — appends `, immutable` to the host
  asset's cache policy.
- `ThemeSheet.gzip: [UInt8]?` (`WebUIDesignSystem`) — the catalog sheet's optional
  pre-compressed variant; its route now negotiates (`Content-Encoding` + `Vary`) like every
  other asset route, while the url stays `/__assets/theme.<sha256>`.
- `WebUIEmbedPlugin` — the build-tool plugin: `<target>/Assets/webui-assets.json` in, one
  generated file out, every referenced file declared as an input. attach it and
  `exclude: ["Assets"]` the target so swiftpm stops warning about files it does not compile.

## 14.2.0 additions

`WebUICalendar(onSelectDay:)`, `WebUIKanban.Card` selectable-card button semantics,
`WebUIAppShell.SidebarOrder` (`.contentFirst`), `WebUIStatCard(ariaLabel:)`,
`HostAuthorizer(allowedOrigins:guardedPath:)`, and public `SameOriginPath.percentEncode(_:)`.

## 15.1.0 additions

the additive minor after 15.0.0, in four slices:

- **wire/state** — `FieldScope` (UTF-8 byte-loop `matches(_:)`, literal prefix
  match, empty scope matches all) with `FieldValues.clear(scope:)`,
  `FieldValues[bool:]` (checkbox spellings, writes `"true"`/`"false"`) and
  `FieldValues[raw:]` for a `RawRepresentable where RawValue == String`;
  `RouteValue: RoutePath` (`init?(params:)`) with `match(path:)`
  (percent-decodes captures, rejects `.`/`..`, decoded `/`, `\` and NUL);
  `Button` builder-label and title inits with `outcome: OutcomeHandler`;
  `Input` `class:`/`ariaLabel:`/`style:` slots, `FormField<V> + Binding<V>` and
  `FieldID + Binding<String>` draft doors and `outcome:` doors; `TextArea`
  draft doors, stateless `FormField<V>` init and `outcome:` doors; `Select`
  `selection:` draft doors, `outcome:` doors and `noRestore()` preserving a
  settled control; `StateBinding.fieldBinding(_:) -> Binding<Subject>?`.
- **theme/styles** — `ThemeSheetCompression` (`.none` / `.minified` /
  `.lightDark`), `WebUITheme.stylesheet(scope:compression:)`, `compression:` on
  the `ThemeSheet` `DesignTheme` init and a `WebUITheme` value init;
  `Style.merged(with:)`, `Style.shrinkSafe`; `StyleDecl` factories `.order`,
  `.appearance`, `.gridColumn`, `.gridRow`, `.columns`, `.colorScheme` with
  vocabularies `AppearanceValue`, `ColorSchemeValue`, `GridLineValue`.
- **nav/toc** — `WebUISidebarSection<ItemID>` and grouped
  `WebUISidebar(sections:activeID:id:style:itemClass:onSelect:)` with
  `aria-current="page"` (and `itemClass:` on the flat init);
  `WebUIBottomNav.Landmark` (`.nav` / `.group`), `Item.href` (sanitized) and
  `aria-current="page"` on the active item; `WebUIEmptyState(linkAction:)`
  rendering a sanitized `<a class="button button--primary" href="…">`;
  `ScrollspyAnchor` (refines `AnchorScope`, adds `anchorLabel`),
  `WebUIToc(title:anchors:active:)` and `View.scrollSection(_:)`.
- **components** — `WebUICard` `headingLevel:` (real `<h2>`/`<h3>` with
  `card__title`) and `lead:` (`<p class="card__desc">`); `DisclosureGroup`
  `summaryClass:`/`contentClass:` and `.onToggle(_:)`; `TextEditor` `name`,
  `ariaLabel`, `class` and `autogrow` (`data-autogrow` + `rows` fallback);
  `WebUIStatCard` `selected:` (`aria-pressed` + accent ring), typed
  `trend: Trend?` (incl. `delta--flat`), single-`DOMTarget`/`ElementID` door
  and `WebUIStatStrip`; `FilterFacet` / `FacetFilterBar` (options,
  single/multi selection, `activeChips`); `WebUISectionList`.

## 15.2.0 additions

the additive minor after 15.1.0, in four slices:

- **wire/date** — `CalendarDate` (`Sources/WebUIWire/CalendarDate.swift`), the
  Foundation-free proleptic-gregorian civil date (`daysSinceEpoch` from
  1970-01-01; failable `init?(year:month:day:)`, `init?(isoString:)` strict
  `YYYY-MM-DD`, `init?(daysSinceEpoch:)`; `.epoch`, `year`/`month`/`day`,
  `weekday` (`0` = Sunday), `isLeapYear(_:)`, `daysInMonth(_:year:)`,
  `days(to:)`, `addingDays(_:)`, `isoString`, `Comparable`) — see the
  `CalendarDate` table under *the compile-time surface (WebUIWire)*.
  `WebUIExtrasData.swift` splits into `WebUICalendar.swift`, `WebUIGantt.swift`
  and `WebUIKanban.swift` with no API change.
- **calendar** — `WebUICalendar.MonthAnchor` (`firstDay`, `year`, `month`,
  `dayCount`, `isoString`, `date(_:)`, `contains(_:)`, `addingMonths(_:)`,
  `previous`/`next`, `dates`, `leadingBlankDays`), `Day.date: CalendarDate?`
  (`data-date`), the `(Day, Int)` `onSelectDay:` door and
  `WebUICalendar.init(anchor:month:weekdays:days:id:onChange:showNavigation:onNavigate:onSelectDay:)`;
  the `(Int, Day)` door and plain `init(month:…)` keep their bytes.
- **gantt** — `WebUIGantt.Range(start:end:)` (`days`, `dayCount`, `isoString`,
  `contains(_:)`, `clamped(_:)`, `percent(of:)`), date-bearing
  `WebUIGantt.Bar(_:start:end:state:)` (`dates`, `percents(in:)`,
  `plannedPace(on:)`), `WebUIGantt(rows:range:today:)`, `todayPercent`,
  `plannedPace(of:)` and the `gantt__today` marker row; the percent
  `Bar(_:start:span:state:)` init and bytes are preserved.
- **kanban** — `WebUIKanban.MoveIntent` (`cardID`, `fromColumnID`,
  `toColumnID`, `reason` defaulting to `"move-menu"`), `MoveHandler` and
  `WebUIKanban.onMove(_:)`, which renders a built-in keyboard Move menu per
  card (native `<details>` over the sheet's `menu`/`menu__panel`/`menu__item`/
  `button`/`button--ghost` classes, one wired entry per other column, 44 px
  targets, no new JS/CSS) while preserving `onReorder`.
