# Architecture

## Overview

The framework has five layers that connect to form a complete server-rendered
web UI with live DOM updates:

```
┌──────────────────────────── HTTP Server (your app) ────────────────────────────┐
│  ┌─────────────┐  ┌──────────────┐  ┌────────────────┐                       │
│  │ View Tree   │→ │ HTMLDocument │→ │ HTTP Response  │                       │
│  │ (structs)   │  │ (assembly)   │  │ (HTML string)  │                       │
│  └─────────────┘  └──────────────┘  └────────────────┘                       │
│                        │                                                     │
│  ┌─────────────┐  ┌──────────────┐  ┌────────────────┐                       │
│  │ EventRouter │← │ WebSocket    │← │ Client Event   │                       │
│  │ (dispatch)  │  │ (upgrade)    │  │ (JSON message) │                       │
│  └──────┬──────┘  └──────────────┘  └────────────────┘                       │
│         │                                                                     │
│  ┌──────▼──────┐  ── WS send → engine: optimistic + patch + scroll/focus      │
│  │ Fragment    │  capability islands (wasm) compose regions locally           │
│  │ Updates     │  service worker caches the shell (offline capability)        │
│  └─────────────┘                                                              │
└────────────────────────────────────────────────────────────────────────────────┘
```

the **client runtimes**: the
default is the framework-owned **engine** (served at `/ui/webui-engine.js` and
`/ui/webui-kernel.js`, the single kernel source `designer/assets/webui-kernel.js`
plus lazily loaded feature modules under `engine/features/`; the kernel is
~112 KiB served — the former flat `webui-engine.js` asset is deleted, and
`/ui/webui-engine.js` is a zero-duplication alias of the kernel) —
event capture on the `data-component-id` contract, `/ws` transport with
reconnect + optimistic prediction, sanitized fragment patching with
scroll/focus survival, keyboard/focus parity (incl. modal trap + return),
view transitions, and capability-island mounting. **wasm islands**
(pure-Swift logic compiled with the embedded sdk, ~kb-scale, e.g.
`WebUIValidateIsland`) are fetched lazily per declared capability and
compose regions with zero round trips. the **wasm monolith client**
(`WebUIClient` — a chamber-hosted boot plus a content-addressed ~55 mb module)
was deleted: it fetched and instantiated that module on every app-mode page for
work the ~112 KiB engine does, and it could not render server views. there is no
`ClientBoot(flavor:)`; the engine is the client runtime, and wasm survives only
as capability islands (Layer 5). the server stays authority for persistence,
auth, and render correctness (`FragmentUpdate` is the universal patch
envelope in both directions).

## what this framework is — and is not

the honest boundary, in one place (the README restates it for newcomers):

**is:** a server-authoritative swift web framework. the page is a swift
`View` tree rendered on the server; the shipped client is one kernel
(`webui-kernel.js`, served at `/ui/webui-engine.js`) plus its client feature
shards, which delegate DOM events back over `/ws` and patch the
fragments the server sends; real http on the wire (methods, a typed `Router`,
forms, uploads, streaming, status/headers/cookies); a typed design system
shipped as compiled-in css; and wasm capability islands for pure-swift
client-side logic.

**is not:** a client-side SPA framework. the engine core has no `fetch()`; the
only `fetch(` calls are in feature modules — the capability-island loader
(`islands.js`) and the upload transport (`upload.js`) — client state is
server-owned (the
client's store is a small optimistic mirror the authoritative `update`
replaces, and it rolls back on timeout), and process isolation for a trapping
handler is not offered: `ErrorBoundary` catches *failures*, never swift traps
(`STABILITY.md`, "what is not stable" item 8).

## Layer 1: View Tree

**Files:** `View.swift`, `RenderArena.swift`, `ControlBinding.swift`,
`ElementBuilder.swift`, `Primitives.swift`, `Layouts.swift`,
`ConcreteModifiers.swift`, `Modifiers.swift`, `Tag.swift`, `Element.swift`,
`ElementAttribute.swift`

Every UI is a tree of `View` conformers. Each view is one of two kinds: a
primitive renders its own bytes (`render(into:)`, inherited from
`BufferRendering`) and has no body; a composition returns `body`, and
`viewNode` is the requirement an opaque `some View` forwards. bytes go into a
shared `HTMLBuffer` (`WebUIWire/HTMLBuffer.swift`). Views are value types —
constructed, rendered, and discarded within a single request — and every block
between them is one flat `ViewNode`, not a generic wrapper per level.

### View Protocol

```swift
public protocol View: BufferRendering, Sendable {
    associatedtype Body: View = Never
    var body: Body { get }
    var viewNode: ViewNode { get }
    // plus the inherited `func render(into buffer: inout HTMLBuffer)`
}
```

a view render is pure: same inputs always produce the same HTML, no side
effects, no mutable state passed through the tree. the 1.x `render() -> String`
spelling was deleted: a primitive renders itself, a composition returns `body`,
and `viewNode` is the requirement an opaque `some View` forwards — there is no
extension default, so a 1.x view that implemented only the string form does
**not** compile against the 2.0 requirement. see
`Documentation/MIGRATION_2_0.md` (wave 2) for the flip and the shim.

### ViewModifier Protocol

```swift
public protocol ViewModifier: Sendable {
    /// the only requirement: write into the buffer the content renders through.
    func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer)
}
```

`apply(to html: String)` still exists as a **derived** extension, not a
requirement: it wraps finished html in `Raw` and decorates it, which settles the
attribute at the first element exactly as the old splice did. So a modifier has
one implementation and both doors are that behaviour — the property
`ModifierDecorateTests` asserts for every modifier, and `ModifierContractPinTests`
pins structurally. The inversion removed the old default `decorate`, which had
rendered every unmigrated modifier to a `String` and parsed it back.

Modifiers wrap rendered HTML with additional attributes or styles. A modifier
door returns a `ViewNode`: event and control doors settle a `ControlBinding`
directly on the node (no node added) with `ViewNode.adding`, and the
optimistic-click, `StateBinding` sugar, icon-size and behaviour doors decorate
through a `ViewModifier` and cost one `.rawRender` node each — one node per
modifier rather than one wrapper type per modifier, so a hundred chained
modifiers still leave the root at depth one.

### ViewBuilder

`@ViewBuilder` (in `ElementBuilder.swift`) is Swift's result-builder machinery, and it lets you compose
views declaratively:

```swift
VStack {
    Text("Hello")
    Button("Click")
}
```

the block's product is always one `ViewNode`, whatever the arity:

| block shape | builder call | node |
|---|---|---|
| one expression | `buildExpression` | that view's node (an `ArenaBackedView`'s own, or one `rawRender` bridge) |
| several expressions | `buildBlock(_ parts: ViewNode...)` | one group, siblings in source order |
| `if` without `else` | `buildOptional` | the node, or `.empty` |
| `if`/`else`, `switch` | `buildEither` | the branch's node |
| `for` loop | `buildArray` | one group, one part per iteration |
| `[any View]` expression | `buildExpression(_: [any View])` | one group, one part per element |

so a page's builder depth is one rather than one generic wrapper per
combinator. the one capability a node does not carry is arity: a block has no
`count`, no `enumerated`, no reverse walk. a node answers `isEmpty` — the
question a component actually asks — and a component that genuinely needs the
child set takes `[any View]` at its parameter, with `// erased: <reason>` beside
it. erasure is the caller's choice now, not a builder product.

### the flat render arena

`ViewNode` (`RenderArena.swift`) is the whole tree. it is **24 B in two stored
properties**: a reference to an `ArenaChunk` and the `stableID` an `Identified`
view asked to keep. a chunk is one lock-guarded `[ArenaNode]` with its root
sibling chain:

```swift
enum ArenaNode {                 // every index is an offset into the chunk
    case text(String, next: Int32)
    case trustedMarkup(String, source: TrustedSource, next: Int32)
    case payload(any Sendable, next: Int32)
    case rawRender(attrs: [ElementAttribute], controls: [ControlBinding],
                   site: RawRenderSite, next: Int32)
    case element(tag: Tag, void: Bool, attrs: [ElementAttribute],
                 controls: [ControlBinding],
                 firstChild: Int32, lastChild: Int32, next: Int32)
    case subArena(ArenaChunk, next: Int32)
    case styleScope([Style], firstChild: Int32, lastChild: Int32, next: Int32)
    case styleContext(InheritedStyleContext,
                      firstChild: Int32, lastChild: Int32, next: Int32)
    case idScope(salt: UInt64, firstChild: Int32, lastChild: Int32, next: Int32)
    case islandMount(IslandDescriptor, argsJSON: String, resize: Bool,
                     firstChild: Int32, lastChild: Int32, next: Int32)
}
```

the last four are **transparent**: they write no bytes and render their
children in order. they exist for the harvest. `styleScope` records a style
catalog the subtree declared, `islandMount` records an `IslandDescriptor`,
`idScope` opens an identity scope its children resolve against, and
`styleContext` carries the inherited control roles on the walk's O(1) stack (a
context pushed at depth one is the one a node 200,000 levels down reads). the
walk that renders also fills a `DocumentManifest` — styles deduped by
`StyleToken` in first-seen cascade order, the islands in mount order, and the
framework-class flags — so no later step re-reads the bytes it just wrote.

two rules carry the depth story:

- **splice small, link large.** a child chunk of at most `spliceThreshold` (16)
  nodes is copied into its parent with one index rebase; a larger child is
  linked as `.subArena` in O(1). so a short chain stays one array, and building
  a deep tree never copies a big subtree once per level (no O(D²)).
- **snapshot before anything runs.** `ArenaChunk.snapshot()` copies the payload
  out under one `Mutex` acquire and releases the lock before any node is
  iterated or any `rawRender` closure is invoked. a closure that renders its own
  node therefore cannot deadlock against the snapshot that reached it
  (`ArenaDepthTests.rawRenderReentrancy`).

`ViewNode.adding` is the settling door: it walks to the root element through
`.subArena` links, rewrites each chunk on the path and returns the new head — so
a derived node never mutates the bytes of the node it came from
(`ArenaDepthTests.cowReuseIsolation`). an element root takes the contribution
directly (depth stays one); a `.rawRender` root carries it around its closure; a
text/trusted/payload root is wrapped in a settling node that folds the
attributes into the first tag the content writes.

**render** (`ViewNode.renderChunk`) is one explicit frame stack — `.chain` to
continue a sibling chain, `.close` to emit an end tag — never a call per level.
so depth is bounded by memory, not by the thread's stack: a 200,000-deep chain
builds, renders and tears down on one 512 KB `Task.detached`
(`ArenaDepthTests.depthTwoHundredThousand`). **deinit** is iterative for the
same reason: `ArenaChunk` drains its `.subArena` links through a heap worklist,
emptying each chunk's nodes before its children are popped.

`ViewNode.tree(root:children:wrap:)` is the builder for a recursive *domain*
value: one heap frame per open level (the value, its children, the next child to
descend into, the nodes built so far), `children` asked once per value when its
frame is pushed, `wrap` called once per value after its children finish and
receiving them in `children` order. a 50,000-deep domain tree builds where a
50,000-deep render does (`ArenaDepthTests.domainTreeFiftyThousandDeep`).

`payload(_:)` / `payloads(_:)` are how a view whose product is data rather than
markup (a chart's marks) survives the flat builder: a payload node keeps the
value in the arena in render order, contributes no bytes, and an ancestor walks
the subtree for it. a payload inside a `.rawRender` closure is invisible to that
walk — the arena does not know what the closure holds.

the four structural promises — 24 B, depth 200,000, 50,000-deep `tree`, 100
modifiers at depth one — are pinned by `Tests/WebUITests/ArenaDepthTests.swift`,
in Debug and Release. the consumer-side migration is
`Documentation/MIGRATION_5_0.md`.

### Primitives

| View | HTML Output | Key Properties |
|---|---|---|
| `Text` | `<span>text</span>` | Escapes HTML entities |
| `Heading` | `<h1>…<h6>` | `HeadingLevel` = `.h1`…`.h6`, escaped |
| `Paragraph` | `<p>text</p>` | escaped |
| `Button` | `<button>label</button>` | `ButtonType` (`.submit`/`.button`/`.reset`), `disabled`, `name` |
| `Input` | `<input type="...">` | 22 html input types, `value`, `placeholder`, `required` |
| `TextArea` | `<textarea>value</textarea>` | `rows`, `placeholder` |
| `Select` | `<select><option>...</select>` | `SelectOption.value/label` |
| `Link` | `<a href="...">text</a>` | URL sanitization blocks javascript: |
| `Image` | `<img src="..." alt="...">` | URL sanitization, `loading` attribute |
| `Form` | `<form action="...">...</form>` | Optional CSRF token hidden field |
| `Raw` | raw HTML passthrough | No escaping — use with care |
| `Spacer` | `<div class="spacer">` | Flexible space in layouts |

### Element and the one attribute serializer

`Element`/`VoidElement` (`Sources/WebUIWire/Element.swift`) frame a typed
element; `Tag` (`Tag.swift`) is the validated name; `ElementAttribute`
(`ElementAttribute.swift`) is the typed attribute bag. the render path is one
chain, shared with the string primitives and the buffer's modifier
contributions:

```
ElementAttribute.parsed() -> [ParsedAttr] -> mergeAttributes(base:incoming:) -> serializeAttr -> String
```

- `parsed()` (`package`, `WebUIWire`) is the escaping door: every case hands
  `serializeAttr` an already-escaped value. `.aria([Aria])` and `.wire(Wire)`
  expand to multiple attributes by parsing text their own surfaces already
  escaped, so nothing double-escapes. `.href`/`.src` sanitize first; a rejected
  url returns no attribute.
- `ParsedAttr` (`package`, `WebUIWire/Attributes.swift`) is the shared
  model: `key`, `keyLower`, `value`, `hadValue`, `sourceQuote`. `value` is
  re-emitted verbatim, never re-escaped.
- `mergeAttributes` keeps the first position for every key; a duplicated
  `class` appends its names (deduped), a duplicated `style` appends its
  declarations, any other duplicate keeps its first value. an incoming
  non-class/style key replaces the base value in place; an incoming key the
  base does not have appends.
- `serializeAttr` is the only function that writes an attribute's text: it
  emits the leading space and the quote form, and never re-escapes.

`Element.render` folds its own bag (`incoming: []`), serializes, and calls
`beginElement(tag.rawValue, text)` + `endOpenTag()` + the children +
`endElement()`. `VoidElement.render` does the same through `voidElement(...)`,
which drains any pending contribution and writes the open tag only.
`HTMLBuffer.endOpenTag` re-emits a contribution-free base verbatim — the fast
path, no parse/merge/serialize round trip — and with a contribution it re-runs
the same chain over `parseAttributeString(base)` +
`parseAttributeString(incoming)`.

attribute order: the base bag order (the convenience door builds `id` then
`class`; the bag door keeps the caller's order), then modifier contributions
appended — `class`/`style` merging into their first occurrence.

the primitives render through the same layer: `Div`/`Span`, `Heading`,
`Paragraph`, `Label`, `Link`, `Button`, `TextArea`, `Select` use `Element`, and
`Input` uses `VoidElement`. `Link` keeps its unsafe-href fallback — a rejected
href renders the text alone, never an `<a>`.

### Layouts

| Layout | CSS Display | Behavior |
|---|---|---|
| `VStack` | `flex-direction: column` | Children stacked vertically |
| `HStack` | `flex-direction: row` | Children arranged horizontally |
| `ZStack` | `display: grid` + `place-items` | Children painted in order in one grid cell (`.zstack > *` overlap rule) |
| `Grid` | `display: grid` | CSS Grid with a `GridColumns` track template (`GridColumns.cssValue` inline) |
| `ScrollView` | `overflow: auto` | Scrollable container |

`VStack`/`HStack`/`Grid`/`ZStack` take `spacing` (and, where noted, alignment)
in their initializers; `padding`/`width`/`height` arrive as modifiers.
See `Documentation/LAYOUTS.md` for signatures and output.

### Modifiers

Modifiers are applied via extension methods on `View`:

| Method | Effect | HTML Output |
|---|---|---|
| `.font(_: TextStyle)` / `.font(_:weight:)` | Sets font size and weight | `class="w-…"` (+ a rule in `@layer host`) |
| `.foregroundStyle(_ token: ColorToken)` | Sets text color | `class="w-…"` (+ a rule in `@layer host`) |
| `.background(_ token: ColorToken)` | Sets background color | `class="w-…"` (+ a rule in `@layer host`) |
| `.padding(_ space: Space)` | Adds padding | `class="w-…"` (+ a rule in `@layer host`) |
| `.cornerRadius(_ token: RadiusToken)` | Rounds corners | `class="w-…"` (+ a rule in `@layer host`) |
| `.width(_:)` / `.height(_:)` | Sets dimensions | `style="width:100%;height:auto"` |
| `.class(_:)` | Adds CSS class | `class="my-class"` |
| `.id(_:)` | Sets HTML id | `id="my-id"` |
| `.onClick(id:perform:)` / `.onClick(id:outcome:)` | Registers click handler | `data-component-id="c0" data-event="click"` |
| `.onInput(id:perform:)` | Registers input handler | `data-component-id="c1" data-event="input"` |
| `.onSubmit(id:perform:)` | Registers submit handler | `data-component-id="c2" data-event="submit"` |

Event handler modifiers require a `RenderContext` (see Layer 2).

### compile-time styles (10.0, extended in 11.0)

a `Style` is the unit of page-authored css: `StyleDecl` declarations plus
`StyleRuleBranch` scopes, addressed by a `StyleToken` derived from a hash of its
own canonical bytes (`w-` + eight base36 digits). two styles built from the same
declarations are one class, so the compiler dedupes them by token: a body that
stacks the same six styles on 50,000 rows carries six rules.

three values hold the design together:

- `StyleScope` — a type's closed catalog (`static var allStyles: [Style]`). it is
  static because it is a compile-time fact: a branch the server did not take
  today still ships its rule, which is what a hydrated island needs.
- `StyleCompiler` — pure and synchronous; `compile(_:layer:)` dedupes, keeps
  first-seen order, and emits `CascadeLayer.orderStatement` plus one `@layer`
  block. an empty input yields `CompiledStyleSheet.empty` — no statement, no
  block, no bytes.
- `DocumentManifest` — what the render walk recorded. `HTMLDocument` compiles
  `manifest.styles` once, at the end of the walk, and emits the sheet as
  `manifest.compiledStyles`.

**the folding composition is a sibling, not a wrapper.** `.styled(_:)` writes the
class on the element and attaches the style's catalog as a *sibling* of that
element; `.styleScope(_:)` attaches a whole catalog the same way. the obvious
alternative — wrapping the content in a catalog node — is a defect: a catalog
at the node's root means the next attribute (`.class`, `.id`, a control binding)
settles by wrapping the content in a `.rawRender` node, and `renderRaw` does not
thread the harvest manifest into its closure, so the rule is never recorded and
the class ships with nothing behind it. as a sibling, the element keeps its own
root and later attributes settle in place. the catalog writes no bytes, so the
harvest is document-wide and order is irrelevant to the result.

a second `.styled` on the same element merges into the single branchless catalog
the first fold attached: declarations concatenate and the token re-mints, so a
chain is one rule. a style with branches never merges — its `:hover` or `@media`
scope would then apply to declarations the caller did not scope — and stacks a
second catalog instead (still correct css, two rules).

the branch model is the part 11.0 finished. a branch is a selector scope plus a
declaration list: the five plain cases (`.state`, `.child`, `.descendant`,
`.media`, `.container`) carry only the scope and re-emit the style's own
declarations, while `.scoped(_:declarations:)` carries its own list and is how a
media-only override ships a delta instead of restating the base rule.

```swift
static let pageNarrow = Style(
    [],
    branches: [.scoped(.media("(max-width: 720px)"), declarations: [
        .raw(.padding, "var(--space-6) var(--space-4) var(--space-8)"),
    ])]
)
```

three facts make that safe. a style whose base list is empty and whose branches
are `.scoped` still counts as one class rule in
`CompiledStyleSheet.ruleCount` — the count is `.<token>` rules, not branch rules —
and it emits no empty `.<token>{}` block, because the branch rules are the whole
declaration. the branch's declarations fold into its `canonicalText`, so two
overrides that differ only in a value mint different tokens; without that the
compiler would dedupe the second rule away. and the branch rule follows the base
rule inside `@layer host`, so the override wins at its width without the page
restating the desktop frame at every other width. `SmokeStyle.pageNarrow` is the
worked example: one element names both `page` and `pageNarrow`, and the ≤720px
gutter is live rather than declared-and-unused. at-rules (`@keyframes`,
`@font-face`) remain inexpressible in a `Style` and stay in the sheet or in
`rawStyles`.

`SelectorTarget` makes a branch's selector a value (`.any`, `.tag`, `.style`,
`.sheet`, `.attribute`), and `AttributeSelector` builds the `[attr…]` form.
`StyleDecl.rawIfValid(_:_:)` is the audited, failable declaration door: a
property that is not a css name, or a value carrying `{`, `}`, `;`, `/*` or
`</style`, returns `nil` rather than a rewritten declaration. `raw(_:_:)` traps
on the same input.

### the typed attribute bag and the harvest flags

`ElementAttribute` gained `.styled(Style)` and `.sheetClass(String)` beside the
string vocabulary. the walk's `harvestClasses` reads those cases directly: a
`.sheetClass` token *is* the design-system claim, so it sets
`DocumentManifest.usesDesignSystem` without a token census; a `.class` bag is
still tokenised and compared against `ControlClass` for an older caller. (this
had a real bug: the switch matched `.class` only, so the *preferred* typed door
silently dropped the flag; three wave-3 workers hit it independently, and the
fix is pinned by tests.) `.styled` does not set the flag — its `w-…` class is a
host rule, not a sheet class.

### typed identity in the arena (11.0)

an identity is one word. `IDToken` is the 8-byte `StyleHash` fnv-1a digest
itself — no storage beyond `hash: UInt64`, no spelling beyond `domID` — and every
typed identity in the framework resolves to one: a dom target, an island region,
a form field, an a11y key. a child is derived by folding the parent with a salt,
a loop slot or a static label, so a tree's identities are distinct because the
tree folded them, never because a process-wide counter handed them out. the same
fold runs on the host, in an embedded wasm island and in a test, which is what
lets a page's render and a fragment's re-render agree without exchanging a
string.

three types, three jobs, and the split is the design:

- `DOMTarget` is a **page-wide** identity: the id a fragment patch replaces, an
  aria attribute points at, a `#fragment` scrolls to. its `token` is the value
  and its `idToken` is the spelling (`i-` + eight base36 digits; 10.0 spelled the
  same token `id-`).
- `ElementID` is a **local pair** identity, minted from `#fileID`/`#line`/`#column`:
  a label and the control it names, an overlay and its title. two instances of a
  reused component must mint two ids, and the pair inside each instance must
  agree with itself and with no one else's.
- `AnchorTarget` is the **readable** exception: it conforms to `AnchorScope` and
  its `idToken` *is* the slug, because a url fragment has to be nameable without
  decoding. its `token` is still minted, under an anchor-only salt, so an anchor
  and a target seeded with the same text never collide.

the scope is what makes a reused component's ids stable. a whole-page render
starts at `IDToken.root`, and `IDToken.scoped(_:)` folds a declaration-site
`ElementID` into whatever scope the node renders under; at `root` it returns the
declaration itself, so `.id("literal")`, `.id(ElementID())` and a minted `c0`
keep the bytes they shipped before a scope existed. the result-builder branches
fold their own salts — `BranchSalt.optional`, `.first` and `.second`, each an
fnv-1a fold of its own name rather than a `Hasher` output, because a per-process
seed would renumber a page's ids between two runs of the same server — so the
element in an `if` arm and the element in its `else` arm are two identities even
when one declaration built both.

the two macros are the authoring door: `@IDScope` emits one inline
`IDToken(rawHash: 0x…)` arm per case plus the `DOMTarget` conformance, so its
`token` is a compile-time constant and a case added later is a compile error in
the expansion rather than a silently shared identity; `@AnchorScope` emits
`fragmentSlug` (camelCase to kebab-case, or an explicit raw value verbatim).
`IDToken.init(rawHash:)` is public because a compile-time macro and a consumer
building an identity from a constant need the zero-cost door, so both macros
expand in downstream packages.

the render walk's own minted ids (`c0`, `c1`, …) are unchanged and remain the
positional component ids Layer 2 describes. what changed is that a declaration
can now name an id, and a fragment re-render can be put back in the scope the
page minted it under: `ElementRef` carries the `token` it was minted from, and
`update(_:)` / `patch(_:)` walk the content under it, so the ids a patch ships are
the ids the page would have shipped. a ref with no token — `.stable("toast-1")`, a
component's own `dismissRootIdentifier`, a minted `e0` — seeds at `root` and
renders byte-identically to the unseeded path.

## Layer 2: Event Handling

**Files:** `EventHandling.swift`, `Observable.swift`

### EventRouter

The `EventRouter` connects server-side event handlers to client-side DOM events.

**Flow:**

1. During rendering, a control modifier settles a `ControlBinding` on the view's
   node (`ViewNode.adding(attributes:controls:)`). the render walk hands the
   node's controls to `controlRouting` (`ControlWiring.swift`), which resolves
   or mints a component ID (`c0`, `c1`, ... — the explicit `id:` wins, a scoped
   walk folds the element's structural ordinal, otherwise the pass mints one),
   registers the handler with the router through the task-local `RenderContext`,
   and emits the routing attributes.

2. The routing pair injects `data-component-id="c0" data-event="click"` into
   the HTML element.

3. The JS runtime's event delegation captures DOM events on elements with
   `data-component-id` and sends them as JSON over WebSocket.

4. The server receives the event, calls `EventRouter.dispatch(EventData, in:)`,
   which looks up the registered handler by component ID and executes it.

5. The handler returns a `HandlerOutcome` — `.fragments([FragmentUpdate])` for
   DOM patch instructions, `.refresh` to re-render the dispatch session's page,
   or `.redirect`/`.navigate`/`.state`/`.reload`/`.fail` — and the server maps
   it onto the wire frames. `EventRouter.handle` remains the fragment-only door
   for callers that only need `[FragmentUpdate]`.

**Lifecycle:** component ids are positional (`c0`, `c1`, ...) — assigned in
render order. the router therefore maps handler ids one-to-one to a rendered
page. render each page once with a dedicated router, or call `reset()` before
rendering a fresh page (see the "one router per render pass" rule in
`GETTING_STARTED.md`).

**in-place re-render preserves registrations.** `EventRouter.begin(_:preservingRegistrations:)`
resets a session's *mint counters* but keeps its *handler and fallback tables*.
the server uses that shape for the `navigate` answer
(`WebUIServer.answerNavigate`), which re-renders a live page's own region rather
than a fresh page. it has to: the `navigate` frame carries no render token, so it
routes to the session the socket is bound to (the shared `.default` for a
tokenless page), and a full reset there would drop every render-time control in
that session, server-wide, with nothing on the wire to say so (`dispatch` answers
a missing handler with an empty fragment list). the default (`false`) is the
original full reset, which is what makes a re-render idempotent for render-time
registrations. a fresh page instance (`WebUIServer.routePage`, a token-derived
session) still takes the full reset.

**the host table.** `register(_:for:)` with no session writes into the router's
**host table** — one table for the whole router, never a copy per session. it is
the boot-wiring shape (`init(router:eventRouter:…)`, `@HTMLComponent` registrars), and
dispatch resolves the exact id **in the session first, in the host second**, then
the action family the same way. a session registration therefore shadows a host
id, and a mixed page (boot-wired plus render-time controls) routes both
populations. `.default` remains a real render session for tokenless pages; it is
no longer the host's bucket. a server seals the table once
(`EventRouter.sealHostRegistrations()`, called by `WebUIServer.start()` after the
host's boot wiring and before the listener accepts a frame): a later host
registration is refused and logged at `.error`, never silently dropped. the
bound is `maxHandlers` on that one table, so N host handlers stay N however many
sessions the router holds.

the honest cost: after a `navigate` to a *different* route, the previous route's
handlers are no longer dropped. because the mint counters restart, the new render
mints `c0…cn` and overwrites those keys; any leftover keys above `n` name
components that are not in the DOM and can never be triggered, bounded by the
previous render's control count. a host that truly leaves a page can still call
`end(_:)`.

### RenderContext

`RenderContext` is a `@TaskLocal` value that flows through the view tree during
rendering. It provides component ID generation and handler registration.

```swift
var context = RenderContext(router: router)
let html = RenderContext.$current.withValue(context) {
    myView.markup.html
}
```

### the two render-time tiers (5.0)

5.0 wires interaction at render time, in two tiers. both end at the same
router; they differ in *who* owns the registration.

**tier 1 — a `ControlBinding` on the control itself.** `.onClick(id:perform:)`,
`.onClick(id:outcome:)`, `.onChange(id:perform:)`, `.onInput(id:perform:)`,
`.onSubmit(id:perform:)`, `.on(_:id:outcome:)`, `.control(id:on:perform:)` and
the controls' own closure slots (`Input(onChange:)`, `TextArea(onInput:)`,
`Select(onChange:)`, `Form(onSubmit:)`, `Button(action:)`) settle one
`ControlBinding` on the node the control renders. the binding's id is the
caller's `id:`, else the id the markup already ships (`ViewNode.stableID`),
else the render pass mints one **at render time** — nothing mints at
modifier-build time. the emitted pair is `data-component-id="…"
data-event="…"`, and the engine delivers that one event to the registered
handler. this tier replaces the deleted 1.x fragment-only event sugars: a
control is a `ControlBinding` on the node, and every handler answers a
`HandlerOutcome`.

**tier 2 — a container decodes `data-action`.** a child that carries a typed
`DecodableAction` emits `.action(_:)` — one attribute,
`data-action="family~verb~slots"` — and registers **nothing**. the click
bubbles to the container, whose `.onAction(A.self, id:on:outcome:)` is the one
place the frame is read. the wire contract (shipped by `C6`):

- the attribute value is `ActionKey.wireID`: a `family` (`[a-z0-9-]+`) and
  `~`-separated slots. slot 0 is the verb by convention; `~` is outside the
  base64url and literal alphabets, so an unescaped slot can never contain one.
- the engine resolves the **nearest ancestor** `[data-action]` inside the
  clicked component's boundary (walking up from `event.target`, stopping at the
  component element) and reports it as the `actionKey` string on the event
  payload — the child never becomes a routed component, so one container
  registration serves every descendant it renders.
- `ActionKey.init?(wireID:)` is the total inverse; `DecodableAction` derives
  the `Action` door (`init?(key:event:)`) from `init?(parts:)`. a frame that
  does not decode — malformed, empty, or another family's — answers
  `.fragments([])` and never reaches the handler.

### ObserverList

`ObserverList` is a thread-safe collection of `Observable` protocol conformers,
synchronized with the Swift `Synchronization` framework's `Mutex` (no
`NSLock`/Foundation in the lock layer). registration is identity-deduped;
rejections at the `maxObservers` cap log a warning instead of failing silently.
observers are retained strongly until removed. delivers to a snapshot taken
under the lock, so mutations from inside an `observe(_:)` callback take effect
on the next `emit`.

**what fires today.** the framework itself emits exactly three event kinds, all
from `EventRouter.handle`: `eventReceived`, `eventHandled`, and `debug`
(missing handler). the remaining cases — `viewRendered`, `fragmentSent`, the
`websocket*` triad, and `error` — are extension points: the framework owns no
transport (the WebSocket servers in the example targets drive NIO directly),
and a view render is a pure function by contract, so a render-timing emission
cannot live inside `render(into:)` without violating that invariant. adopters whose
transport/render layer emits these should route them through
`logger.emit(event, observers:)` so logging and notification stay on the single
funnel. use the stack for logging, metrics, or debugging.

## Layer 3: HTML Document Assembly

**Files:** `HTMLDocument.swift`, `WebUIDocument.swift`, `ClientBoot.swift`

### HTMLDocument

Assembles a complete HTML document from four parts:

| Part | Source | Description |
|---|---|---|
| `body` | Rendered view tree | The page content |
| `styles` | `CSSStylesheet` | Static CSS rules |
| `rawStyles` | `[String]` | Raw CSS strings (e.g., design system) |
| `scripts` | JS source | Inline JavaScript |

The document auto-generates:
- A **CSP** (Content-Security-Policy) with a unique nonce per document
- A **nonce** attribute on all inline `<script>` tags
- Default meta tags (charset, viewport)

the 10.0 assembly adds three things. a **typed body** (`@ViewBuilder body:`) is
rendered by one fused walk — `ViewNode.render(into:harvesting:)` — that writes the
bytes and fills a `DocumentManifest` (style catalogs, island mounts, framework
flags); the pre-rendered `body: UnsafeMarkup` initializer is gone — a caller
holding bytes wraps them as `Raw(.trusted(...))` in a typed body (or passes
`body: ViewNode`). a **typed head** is a `[HeadItem]` list
(`HeadItem` is `HeadContent.Node`) on a separate initializer whose `head:` has no
default, so it never makes `HTMLDocument(body:)` ambiguous. a **typed policy** is
`typedContentSecurityPolicy: ContentSecurityPolicy?`, the twin of the string
parameter and the slot that wins when both are set; `CascadeLayer` and the style
compiler are in Layer 1.

At render time the combined css (`styles` + `rawStyles`) is passed through
`minifyCSSBytes()` — a single-pass scanner that strips `/* */` comments, collapses
whitespace runs to one space, drops the whitespace around `{ } ; , > + ~` and around
a declaration's `:`, and strips the block-final `;`. the exceptions keep their token boundaries (a prelude's internal spacing collapses like any other whitespace, and the space before `{` drops):
strings, `url(…)`, `var(--x)`, custom-property values, the spaces `calc()`/`min()`/
`max()`/`clamp()` require around `+`/`-`, `!important`, attribute selectors, `@supports`
and `@keyframes` preludes, escapes and the `@layer` comma list — before the `<style>`
tag is emitted, so shipped pages carry no css comments and no redundant whitespace.

the design sheet is **layered**: `@layer webui, webui.utilities;` wraps the
framework's rules — components in `webui`, the layout primitives in
`webui.utilities` — so *unlayered* css (an app's own sheet, `rawStyles`, the theme
sheet) outranks the framework by cascade origin rather than by selector weight.
`CascadeLayerTests` scans the served bytes and fails if any rule escapes the
layers; the browser gate proves the consequence (a single-class consumer rule
beats a two-class framework rule).

A `RuntimeConfig?` parameter changes the boot config: when non-empty the page
emits a `<meta name="webui-config" content="{...}">` carrying only the set keys;
otherwise the meta carries `{}` and the engine auto-boots with its defaults.
the legacy inline `WebUIRuntime.init(...)` bootstrap was deleted with the
runtime it belonged to.

### WebUIDocument

Composes an `HTMLDocument` with the design system: the layered sheet
(`@layer webui, webui.utilities`, 176 `:root` tokens) plus the layout rules,
hoisted to `DesignSystemAssets.minifiedCss` and served content-addressed
(`/__assets/css.<sha256>`, linked by default). Use this for apps that want the
complete design system.

the sheet ships one authored dark pass: the working file carries the explicit
`[data-theme="dark"]` rules plus a stub `@media (prefers-color-scheme: dark)`
block whose single rule (`:root:not([data-theme="light"])` — the dark token
declarations and `color-scheme: dark`) is derived at build time by
`WebUIWire.expandDarkThemeRules`; the 56 component overrides are not mirrored
into the media block, so an `includeRuntime: false` page under OS dark gets the
dark tokens alone. `styleSharding` is a stored field defaulting to `.full`; the
fluent `.styleSharding(.automatic, declaring:)` prunes the sheet to the rendered
body's classes (plus the engine vocabulary, the flat runtime-state classes and
the keyed runtime families whose witness is declared) and links that
content-addressed shard alone (`DesignSystemAssets.Sheet`
carries `classes` and `fallbackURL`), memoised per declared class set — the
representative blocks dashboard is 40,372 raw against 255,665. a session whose
document linked a shard is guarded by `WebUIServer`: the first fragment that
names a class the shard cannot style that the full sheet can carries one
`<link rel="stylesheet" href="<Sheet.fallbackURL>" data-webui-shard-fallback>`
inside the fragment's root, once per session.

### ClientBoot

`ClientBoot` is the emitted client boot: it renders the `webui-config` meta and
the `<script src="/ui/webui-engine.js">` tag, and supplies the nonce-aware
default CSP (`csp(nonce:)`). `includeRuntime: false` suppresses both.

## Layer 4: WebSocket Protocol

**Files:** `WebSocketProtocol.swift`, `designer/assets/webui-kernel.js`, `designer/assets/engine/features/*.js`

### Message Types (Server → Client)

| Type | Payload | Effect |
|---|---|---|
| `update` | `{ fragments: [{id, html}], seq }` | Patch DOM elements |
| `redirect` | `{ url, replace }` | Navigate via `location.href` (or `location.replace` when `replace` is true) — blocks `javascript:`/`data:`/`vbscript:` |
| `state` | `{ path, value }` | Write the client state store at a dot path |
| `reload` | — | Full page reload |
| `error` | `{ code, message }` | Log a server error |
| `pong` | — | Keepalive acknowledgement (clears the pending reconnect timer) |

### Message Types (Client → Server)

| Type | Payload | Effect |
|---|---|---|
| `event` | `{ component, event, data }` | DOM event forwarded to handler |
| `ping` | — | Keepalive heartbeat |
| `navigate` | `{ url }` | Client-side navigation (popstate). answered by re-rendering the matched route into the socket's session as an in-place `update` patch of the page region; a path the router cannot answer is answered with a full-page `redirect`. the re-render PRESERVES registrations made outside a render pass — see "in-place re-render preserves registrations" in Layer 2 |

### producer-initiated refresh — `refresh(session:)`

a handler that returns `HandlerOutcome.refresh` re-renders the page the event was
dispatched in. the outcome carries **no session**, deliberately: the dispatch
session is the authority, so no value a handler returns can name another page.
a producer — a file that landed, a background job that finished, a store another
writer owns — has no event to answer, and `WebUIServer.refresh(session:)` is the
door it calls:

```swift
await server.refresh(session: renderSession)
```

it is the same pass, not a second one. the re-render routes through the same
`lastRender`/`diffFrame`/`fanOut` and the same
`router.begin(session, preservingRegistrations: true)` a handler refresh takes,
against the same per-session baseline — **there is no second baseline owner and
no second differ**, so the two doors cannot disagree about what a refresh means
(the bytes are diffed, and a re-render that reproduces the page sends nothing).

**the remembered render's principal wins.** the request carries
`remembered.principal`, exactly as the outcome path's does, so a producer refresh
re-renders the page as the identity that rendered it — never as nobody, and never
as whoever happens to be asking. a page rendered for one identity stays that
identity's page across a refresh.

**a session with no page answers its sockets.** an unknown session, or one whose
remembered page was evicted at `WebUIServerConfig.maxSessions`, gets the existing
`refresh` error frame (`{ code: "refresh", message: "this session has no page to
refresh" }`) on every socket bound to it — never silence, which a page cannot
tell from a refresh that changed nothing. binding is lazy: a socket that only
connects is not in the session index, so a refresh reaches a socket only after
that socket's first token-bearing frame (`ping`) bound it.

### JS Runtime Modules

The engine (`webui-kernel.js`) is organized around a set of factory functions
plus a `Router` helper and a `createMessageDispatcher` that routes incoming
WebSocket messages to the patcher, state store, and router. the core factories:

| Module | Lines | Responsibility |
|---|---|---|
| `createLogger` | ~15 | Configurable log levels (debug, info, warn, error, silent) |
| `createEventDelegator` | ~574 | Captures DOM events on `[data-component-id]` elements, coalesces input into a single trailing send (trailing + max-wait debounce), and forwards to the WebSocket |
| `createFragmentPatcher` | ~767 | Receives fragment updates and patches the DOM via `createContextualFragment()` + `replaceChild()`. Sanitizes HTML before insertion (strips `<script>`, event handlers, javascript: URLs). Preserves input value, checked state, selection, and keyboard focus across a patch. |
| `createStateStore` | ~72 | Key-value store with dot-path access, change subscriptions, and prototype-pollution protection |
| `createWSClient` | ~207 | WebSocket connection with exponential backoff + jitter reconnect, ping/pong keepalive (a pong clears the pending reconnect timer), message queue, and disconnect handling |

See `Documentation/KERNEL.md` for the engine's shipped roles, routes and freeze, and
Layer 5 for the capability-island contract; the engine's own source is
`designer/assets/webui-kernel.js` and `designer/assets/engine/features/*.js`.

## Layer 5: Capability Islands (wasm)

there is no wasm client mode.

the monolith client — `WebUIClient`, a chamber-hosted `designer/assets/webui-client.js`
booting a content-addressed ~55 mb module — was deleted. it fetched and
instantiated that module on every app-mode page for work a ~112 KiB runtime does,
and it could not render server views at all. the `webui-wasm` meta contract, the
`ClientBoot(flavor: .wasm, …)` spelling and the `clientMode: ClientBoot(wasmURL: …)`
argument went with it. `designer/assets/` ships the sheet, the kernel
(`webui-kernel.js`) and its feature shards (`engine/features/`, selected by
`client-features.txt`), the shell, the domain-agnostic surface shim
(`webui-abi-surface.js`), the link transport (`webui-abi-link.js`), the worker
(`webui-worker.js`), and the lazily fetched dev HUD (`webui-dev-hud.js`).

what remains is **islands**: a page declares a capability, and that island's
compiled artifact is fetched lazily when the capability first needs it. pure-Swift
logic (a capability target on `WebUIWire`, e.g. `WebUIValidateIsland`)
cross-compiles with the officially hosted swift 6.4 wasm sdk and is served as a
`.wasm` the engine mounts into a declared region. `plugin wasm-island` refuses to
ship an artifact whose graph, symbols, or exports leave that capability's shape.

| mode | rendering brain | event routing | ws |
|---|---|---|---|
| server (default) | NIO + `WebUI` | server `EventRouter` over ws | round trip per event |
| island | server renders; wasm owns one region | page's `EventRouter` for dom events; the island computes locally | only when the island asks |
| static | `includeRuntime: false` | none (warn-and-drop) | none |

building them is the `wasm-island` plugin verb:

```bash
swift package --disable-sandbox plugin wasm-island --all [--no-strip]
```

`--all` is the default and builds every `*Island` target. it cross-builds into
`.build/wasm-island-scratch/<sdk>` — an isolated root per sdk, because the plugin
invocation already holds the package `.build` lock and building into it would
deadlock — strips custom sections (name table + DWARF) unless `--no-strip` keeps
devtools stack traces, gzips each artifact, and writes one
`.build/wasm-islands/IslandsManifest.json` recording name, size, sha-256, gzip twin
and export set for every product. `WebUITool wasm` is the strip step's tool (invoked
through the plugin's own path, not a build plugin — there is no `WebUIWasmPlugin`).
`node designer/browser-smoke.mjs` is what verifies an island is genuinely
browser-hosted once its env imports are linked.

**the island surface:** a page declares an island with the `Island` protocol and the
`IslandView<I>` view, and declaring it is the whole wiring:

```swift
public protocol Island: Sendable {
    associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
    associatedtype Styles: StyleScope = EmptyStyleScope               // the island's closed rule catalog
    static var name: String { get }                                    // the capability grant
    static var resizes: Bool { get }                                   // the client re-render loop
    static var handle: IslandHandle { get }                            // the identity as a value
    static func body(_ input: Input, width: Int?) -> ViewNode
}
public struct IslandView<I>: View {   // mounts the region; static, typed and interactive overloads
    public init(_ type: I.Type, input: String) where I: Island, I.Input == String
}
```

`Island.name` is the capability grant — the engine fetches
`/__assets/webui-<name>.wasm` only for a name in the emitted `capabilities`
list. `body` is the same swift on both sides: it compiles (via the
`wasm-island` verb) into the island's `webui_render_region` export, and the
server calls it too for the region's first-render fallback, so an absent
artifact degrades to server-rendered markup (`data-webui-island-state=
"unmapped"`) and the page stays fully static. `IslandView` renders the engine's
mount point — `data-webui-island="<name>"`, `data-webui-island-resize="true"`
when `resizes`, plus an escaped `data-webui-args` envelope — and records an
`IslandDescriptor` in the document's `DocumentManifest`; `WebUIDocument` folds
every recorded name into the emitted `RuntimeConfig.capabilities`, merging with
any explicit `runtimeConfig:`/`clientMode:` list (deduplicated, caller order
preserved). a body with no islands leaves the emitted config byte-identical.
`Island.Styles` is read once per mount and wraps the mount node in a `styleScope`
catalog, so the host document ships every rule the hydrated artifact might
address.
`IslandDescriptor` (name, entry url, capabilities, resize flag) is the value the
mount records — the scan of rendered `data-webui-island` attributes is gone.

11.0 makes that identity one value instead of four fields read off a protocol:
`IslandHandle` carries the grant, the artifact url, the hostcall capabilities and
the resize flag, and `Island.handle` has a default derived from
`name`/`capabilities`/`resizes`, so a conformer that already declares those three
already has a handle. `IslandDescriptor(handle:)` records the same four fields,
which is what keeps a page's emitted grant and its mount from drifting apart.

the handle is also the *seed*. the engine keys a region by the id it minted
(`r1`, `r2`, …) and hands it to the artifact in the mount envelope;
`IslandHandle.componentID(region:)` folds the handle with that key under the
`island` domain salt, so a region's event identity is a property of the
declaration rather than of the moment it mounted — two mounts of one island are
two identities, a re-mount of one region is the same one, and no process-wide
counter is involved. `WebUIClientRuntime.TypedIslandEntry.install(_:handle:render:)`
and `installResizable(_:handle:render:)` are the entry points that take the
handle and hand the renderer its `ComponentID`; the plain `install(_:render:)`
doors stay for a renderer that names no ids.

`InteractiveIsland` is the same idea with a state machine: one `State` per
*region*, one `reduce` as the only mutation door, and `.islandAction(_:)` on a
control. the engine resolves the nearest `[data-island-action]` inside a mounted
region and calls the artifact's `webui_dispatch_event`, so the transition runs
client-side with no websocket frame and no server round trip. `body` still
serves the first paint (`initialState(from:)` at `width: nil`), which is what
makes the mounted region and the fallback interchangeable. a typed payload
(`@IslandPayload`) rides a versioned base64 frame in the same `data-webui-args`
attribute, so the engine never learns what a frame is. the authoring contract is
`Documentation/ISLANDS.md`.

the import-surface pin (a fixed `wasi_snapshot_preview1` + `env` function count,
once asserted by a `WasmIntegrityTests` suite) went with the chamber: it described
that module, not the islands. nothing in-tree asserts an island's import list today.

historical detail — `WASM_BOOTSTRAP.md` and
`WASM_IMPLEMENTATION_PLAN.md` under `Documentation/` were deleted with the
chamber; the
island machinery that remains is described in `Documentation/ISLANDS.md`.

## Layer 5.5: desktop delivery surfaces (8.0)

the desktop release adds five surfaces on top of the engine/island core. each is
a leaf or a server seam, not a second runtime:

| surface | where | what it does |
|---|---|---|
| GPU tier-2 | `WebUICanvas.WebGL2Encoder` + `designer/assets/webui-abi-surface.js` | encodes a GLES3-safe instanced stream against `GraphicsCapabilityProfile.videoCoreVII`; refuses a frame the profile cannot carry. Canvas 2D remains tier-1 and the text-capable path. the shim detects `WEBGL_debug_renderer_info` and falls back to Canvas 2D when it sees SwiftShader/llvmpipe, or when a `WEBGL_lose_context` handoff fires |
| media + uploads | `WebUIServer.ChunkedUpload*`, `HTTPByteRange`, `ClientBoot.CSPCapability` | 64 KiB resumable `PATCH` uploads with a server-verified digest; `206`/`416` range responses against the selected compressed variant; per-page `media-src`/`worker-src`/`frame-src` grants instead of a loosened global policy |
| delivery | `WebUIWire.CSSRulePruner`, `WebUIBuild.brotli`, `DesignSystemAssets.shards` | per-page pruned stylesheet shards with gzip + brotli twins; the server negotiates `br > gzip > identity` with a real `Accept-Encoding` parse and variant-specific ETags |
| extensions | `WebUIServer.Extensions` (`ExtensionManifest`, `ExtensionFrame`) | a `<iframe sandbox="allow-scripts">` hosted at a validated origin; a `MessageChannel` port is minted only after an opaque-origin hello from that frame's own `contentWindow`, and only methods in `ExtensionCapability` are routed |
| dev + a11y | `WebUIDevPlugin` `watch`/HUD, `WebUICanvas.CanvasA11yMirror`, `WebUIWorkspaces.*A11yMirror` | a lazily fetched HUD (only a page with `RuntimeConfig.devHUD == true` requests it); a non-visual mirror built from the same frame the renderer encoded, bounded to the visible window so a 1M-row sheet never materialises a 1M-node tree |

the rule for all five is the same as the rest of the framework: the decision is a
pure Swift value; the browser half is a thin adapter; no surface ships a second
protocol name or a second state store.

## Layer 6: application state and the multi-tenant host

two products sit above the layers above, and both exist because an app was
hand-rolling them:

```
WebUIHost ──▶ WebUIServer ──▶ WebUI ──▶ WebUIWire
    │
    ├────────▶ WebUIAuth ────▶ WebUI ──▶ WebUIWire
    │
    └────────▶ WebUIServer (rooms, state, sessions)
```

`WebUIServer` still has **no edge to `WebUIAuth`** — the absent arrow is the
compile-time proof that identity is not the transport's job. `WebUIHost` is the
only target that knows both, so it is the composition point, not a second server.
`WebUIState` was folded into `WebUIServer` in the 8.0 consolidation; the store
and session types are named below under their new module.

### application state (formerly `WebUIState`)

`Store<State>` is a `final class` over a `Mutex`, not an actor: render is
synchronous (`func render(into:)`, `View` is not `async`), so a store an actor
held could not be read from a body without `await`. mutation is the only write
door, it is serialized, and it bumps a monotonic `revision`.

| type | job |
|---|---|
| `Store<State>` | one page instance's committed state; `read()`, `mutate`/`commit`, `revision` |
| `StatefulPage` | `initialState()` + `body(_ state: State)` — the body receives the only state it may see, by value |
| `StatefulPageSession<Page>` | the render loop: `patch(in:)` renders, diffs the region digest and returns the bytes plus the regions that moved. it begins the router session itself, so a caller must not wrap it in `EventRouter.begin` |
| `SessionStores` | one store per `(page, session)`, bounded; eviction is **idle-only** — a live session is never reaped; a closed session survives `idleGraceTicks` reaper ticks (15 by default) before it is dropped so a reconnecting tab resumes |
| `PageSubscription` | a commit becomes at most one patch, in revision order |
| `.onClick(binding)` / `.onSubmit(binding)` | the handler mutates and returns nothing; it never authors html |

what a consumer writes:

```swift
struct Counter: StatefulPage {
    struct State: Sendable { var count = 0 }
    func initialState() -> State { State() }
    func body(_ state: State) -> some View {
        VStack {
            Text("count \(state.count)")
            Button("+1").onClick(binding) { store in store.mutate { $0.count += 1 } }
        }
    }
}
```

`binding` is non-nil only inside the loop: a page rendered by hand (`.markup`)
still registers an identical control and logs what is missing when it fires,
rather than silently mutating a store nobody observes.

**honest limits.** a mutation the body does not read produces no visible patch,
because the body is the only thing that renders. and the sugar passes the store,
not the event: a control whose mutation depends on the value it carries (an
input's text, a selected row's key) cannot use `.onClick(binding)`/`.onInput(binding)`
yet — it needs the `(event) -> [FragmentUpdate]` handler, or a future
`(StateBinding, EventData)` overload.

### WebUIHost — principal, catalog, table, revocation

four ports, each naming the rule it makes unrepresentable:

| port | rule |
|---|---|
| `PrincipalResolver` | "a page renders without anyone having decided who asked" — `CookieSessionResolver` is the cookie → token hash → store → principal join |
| `PageCatalog` | "one global page table serves every identity" — `AuthenticatedCatalog` needs a path **and** a principal; `StaticCatalog` is the public-page table |
| `SessionRouterTable` | "a frame minted by session A dispatches into session B's handlers" — `RouterTable` keys routers by `(session, render token)` and keeps a forward chain across LRU eviction, so an evicted page migrates in place instead of losing its handlers |
| `RevocationBus` | "a logged-out session keeps a live socket" — `SocketRevocationBus` closes every connection tracked under the session |

`AuthenticatedHost` is a `struct` façade over those four plus `SessionRevocation`
(the store half of logout) and `IdentityDirectory` (roles). it is a `Responder`,
so it drops into a `Router` route; `dispatch(_:session:renderToken:)` answers one
websocket event with `EventDispatch` (outcome + the token a refresh should hand
the page), and `signOut` tears a session down in the one order that has no window:
sockets, then the handler table, then the store record.

### what these products do not yet carry

named here because the example still pays for them, and a doc that omitted them
would be the rot this file is supposed to avoid:

- **the login ceremony ships; the route table is the service's.** `WebUIHost`
  resolves an existing session, revokes one, and ships the composed password
  ceremony as `PasswordLoginCeremony` (`routes(login:)` returns the
  `GET login` / `POST login` / `POST logout` routes, with csrf, throttle,
  password verification, session minting and cookie issuance).
  `AuthenticatedHostService`'s primary init takes `extraRoutes: [Route] = []`
  (next bullet), so the auth demo hands the ceremony routes to the service as
  `extraRoutes` (`Sources/WebUIExample/AuthDemo.swift:458`, its `ceremony`
  section at `// MARK: - ceremony`, :491) rather than assembling a host wrapper —
  one composed service owns the page route and the ceremony routes.
- **the service composes the route table, the dispatch table and the four
  seams.** the primary init builds the server's table from the declared `Page`s
  and appends `extraRoutes` **after** them (a wildcard catch-all never shadows a
  declared page), plus a `notFound` catch-all pair (`/*rest` and `/`) when one is
  supplied; `unauthenticated` (`UnauthenticatedPolicy?`) and `forbidden`
  (`ForbiddenPolicy`, default `.notFound`) shape the catalog's answers. the
  server is handed `SessionPages.events` — built from `config.maxHandlers` /
  `config.maxSessions` — so a rendered page's controls and its socket share one
  `EventRouter` by construction rather than by the caller remembering to pass
  it. the init also installs `HostAuthorizer` (a caller-supplied
  `config.authorizer` is kept), `SessionLivenessObserver`,
  `HostRenderTokenAuthorizer` and `requireSessionAtUpgrade = true`.
  `init(host:server:config:shutdownGrace:logger:extras:)` remains the seam for a
  composition assembled elsewhere (it is the only init that takes `extras:
  [any Service]`).
- **principal-aware initial state is opt-in per page.** `SessionPages.render`
  seeds a session's store from `StatefulPage.initialState(for: PageSeed(from:
  request.principal))` when a page overrides that witness (`PageSeed` carries
  `sessionKey`, `identityID` and `roles`); a page that keeps the zero-argument
  `initialState()` inherits the request-blind default, and an explicit
  `SessionPages.store(for:initial:)` seed still stands in for either.
- **no transport peer on `HTTPRequest`.** there is no remote-address field and
  the server does not stamp one, so an app-level per-IP throttle is impossible
  without the client choosing its own key. the auth demo therefore keys its
  submit throttle on the account and its mint budget on a single process-wide
  bucket — a real deployment behind a proxy wants the address, and the field
  does not exist.
- **upgrade-time authorization is opt-in; the origin allowlist is the host's.** `WebUIServerConfig.requireSessionAtUpgrade` (default off on a raw config, on via `AuthenticatedHostService`) asks `config.authorizer` at accept time and declines an unanswered upgrade with `403` before the `101`; the server itself never compares `Origin` to `Host` on `/ws`. the origin rule is a host composition: `HostAuthorizer(resolver:allowedOrigins:guardedPath:)` refuses a request on `guardedPath` (default `/ws`) whose `Origin` is absent or off the allowlist — compared after `HostAuthorizer.normalizeOrigin` (trimmed, lowercased, trailing slashes stripped) — and `allowedOrigins` defaults to nil, which disables the rule (the 14.1 behaviour). `AuthenticatedHostService` keeps a caller-supplied `config.authorizer` and otherwise installs a plain `HostAuthorizer(resolver:)`, so a deployment that wants the allowlist supplies its own authorizer (see "14.2.0 — host origin guard"). the `EventRouter` dispatch gate still holds: no frame drives a session without a live render token, so an anonymous socket can open and cannot act. two nearby origin doors are unrelated to the upgrade: `SameOriginPath` constrains a `?next=` redirect target to a same-origin path, and `UploadPolicy.requireSameOrigin` (default on) is the one place `Origin`/`Referer` is compared to `Host` — for uploads.
- **the render-token *refresh* has no transport.** `RouterTable` keeps a forward
  chain and `AuthenticatedHost.dispatch` reports `needsRefresh`, but the server
  dispatches through its own `EventRouter` and never consults the table, so no
  `token` frame reaches a socket. an evicted token keeps routing because its
  render session was never ended — the property holds, the migration notice does
  not.

## Security Architecture

| Threat | Mitigation |
|---|---|
| XSS via fragment injection | the fragment sanitizer parses each patch into a detached DOM subtree (target element as parse context), then strips `<script>` elements, `on*` event-handler attributes, and unsafe `href`/`src`/`action`/`formaction`/`xlink:href` values on the real nodes — the parser resolves character references and quoting, so entity-encoded (`jav&#x61;script:`, `java&Tab;script:`), unquoted, and space-less-handler payloads cannot reach the DOM. the client engine applies the same parse-and-strip to its own fragment writes, so a hostile fragment cannot ride in through a patch either |
| Prototype pollution | `State.set()` rejects keys `__proto__`, `constructor`, `prototype` |
| `javascript:` URLs | `sanitizeURL()` blocks `javascript:`, `data:`, `vbscript:` in Link, Image, Form, and the js Router — c0 controls and ascii whitespace are stripped before the scheme check, matching the browser's parser so padded/obfuscated schemes are caught |
| Attribute injection | `htmlEscape()` on every attribute key and value the framework emits — primitive `id`/`class`/`name`/`for`/`data-status`/`method` parameters included, not just modifiers |
| Accessibility-label injection | every `aria-*`/`role` emission escapes via `htmlEscape()`, including the chart empty-state figure — the one prior raw site, probe-verified fixed (2026-09) |
| SVG icon injection | `IconSanitizer.sanitize()` (applied to every `WebUIIconCustom` body) is a parse-and-reemit **allowlist** — only geometry elements (`path`/`line`/`circle`/`rect`/`polyline`/`polygon`/`ellipse`) and geometry/stroke/fill presentation attributes survive, self-closing and html-escaped; `script`, `foreignObject`, url-bearing attributes, and `on*` handlers are absent by construction, so whitespace- and entity-obfuscated `javascript:`/`data:` schemes cannot ride in (replaced a regex denylist 2026-09). icon `aria-label`/`class`/`data-icon` are `htmlEscape()`d, so a hostile title cannot break out of the attribute (see `Documentation/ICONS.md`) |
| CSP bypass | Auto-generated nonce per document, default CSP with `script-src 'nonce-...'` |
| CSP widening for media/workers/frames | `ClientBoot.CSPCapability` emits one directive per declared capability (`media-src`, `worker-src`, `frame-src`) instead of a global `unsafe-eval`-style loosening. an origin is normalized (scheme/host/port only, no credentials/fragment), a wildcard origin is dropped, and a token carrying a directive separator cannot smuggle a second directive |
| Cross-origin isolation | `WebUIServerConfig.crossOriginIsolation` / `HTMLDocument.crossOriginIsolation` add COOP `same-origin` + COEP `require-corp` + CORP `same-origin`. opt-in because `require-corp` constrains every subresource; the proxy must forward the trio untouched |
| Upload abuse | `ChunkedUploadStore` bounds the file (`maxUploadBytes`), the live sessions (`maxSessions`), the idle window, and each `PATCH` by the chunk size — the route refuses an over-sized chunk before reading it. the digest is verified at completion; a spent id answers `404` |
| Range abuse | `HTTPByteRange` resolves a suffix/open range against the actual entity length, refuses a multi-range or malformed header by serving the full representation (never a partial 200), and answers `416` with `Content-Range: bytes */total` |
| Sandboxed extension escape | `ExtensionHostView` renders `sandbox="allow-scripts"` only; the runtime refuses a container with `allow-same-origin`, a missing scripts grant, a tuple origin, a non-canonical source, or an id mismatch. a port is minted only after an opaque-origin (`event.origin === "null"`) hello from that frame's own `contentWindow`; capabilities are a closed enum, and an undeclared method is refused and counted (`data-ext-denied`) |
| Canvas a11y drift | `CanvasA11yMirror` is built from the same model/frame the renderer encoded, never from a DOM read, and is bounded to the visible window. the arithmetic gate asserts mirror nodes == frame cells/rows |
| CSRF | `CSRFProtection` enum with HMAC-SHA256 stateless tokens, optional `Form.csrfToken` parameter — secret/token minting throws on entropy or hmac failure (no prng fallback) and `validate` rejects on signing failure, never accepting an empty signature |
| Stack overflow via deeply nested json | `JSONValue.parse` caps container nesting at 128 (`JSONError.nestingTooDeep`); a nested-bracket frame inside NIO's 16 kb frame budget was probe-verified to segfault the process before the cap (2026-09) |
| Login-token exhaustion | `SingleUseTokenStore` budgets outstanding (reserved, unsubmitted) tokens per issuer key (`maxOutstandingPerKey`, default 5), and the auth demo throttles both the mint page (60/min) and submit attempts (20/min per account) — one caller cannot stockpile login tokens and flood the store past capacity. note: `HTTPRequest` carries no transport peer, so the mint bucket is process-wide rather than per-IP (see "what these products do not yet carry") |
| Passkey (webauthn) ceremony forgery | `WebUIAuth.PasskeyRelyingParty` is the only door a ceremony response is accepted through, in a fixed order. the challenge is consumed **before** any cryptographic check — 32 csprng bytes, single-use, ttl 300 s, bound to one ceremony kind and (for enrollment) to the session, so a captured response is worth exactly one attempt and a challenge minted for one session cannot be finished from another. `clientData.type` must be exactly `webauthn.create` / `webauthn.get`; the origin must equal the configured string byte for byte and `crossOrigin` must not be `true`; `authData.rpIdHash == sha256(rpID)`; the ES256 signature is verified against the **stored** cose key over `authData ‖ sha256(clientDataJSON)` — the wire never supplies a key — and an assertion `userHandle`, when present, must equal the stored one. the sign counter must strictly increase unless the credential is backup-eligible/backed-up or both counts are 0, and the store's compare-and-set must then win, so two racing assertions cannot both move it; a second registration of the same credential id is refused (`credentialAlreadyRegistered`). parsing is bounded end to end: 64 KiB response document, 64 KiB cbor with depth 16 and 256 items per container (non-minimal, indefinite, tagged and duplicate-key cbor refused), 8 KiB `clientDataJSON`. attestation `fmt`/`aaguid` are recorded but `attStmt` is never verified or trusted. the 13-invariant table with its named tests is `Documentation/PASSKEYS.md` §2 |
| Cross-session ws replay | pages mint a per-render token (`RuntimeConfig.renderToken`) that the runtime echoes with every `event`/`ping`; the server resolves each message against the render token it names and — under `WebUIServerConfig.requireRenderToken` — answers an unknown or missing token with an `error` frame (`code: "token"`) and closes the socket, so a stale page from another user's (or a former) session cannot drive the current session's router. `RouterTable` additionally keeps a per-session render window with a bounded forward chain, and `AuthenticatedHost.dispatch` reports `needsRefresh` when a token resolved through it; the server's own socket path dispatches through its `EventRouter` and does not consult that table, so no `token` refresh frame reaches a client yet (the gap is named under "what these products do not yet carry"). `requireRenderToken` defaults on (`WebUIServerConfig`); a host that must accept pre-token pages opts out explicitly with `requireRenderToken: false` |
| wasm compilation under a strict csp | island-capable pages carry `script-src 'self' 'wasm-unsafe-eval'` (still `'self'`, still no `'unsafe-inline'`); `'wasm-unsafe-eval'` only permits wasm compilation. it is scoped to a page that declares a Wasm capability (`WasmCSPScopingTests`, both directions); a page with no island gets `ClientBoot.defaultCSPNoWasm`, and an explicit host policy is left untouched |
| transmitted code | server→client updates carry data, never code: `WSOutgoing` has no script-message type, so a compromised or buggy server response cannot become executable in the page. the engine sanitizes every fragment it applies, so the patch path never bypasses the sanitizer either |
| Large-response truncation | http responses are written through the raw channel and the terminal write's promise is awaited before closing — the async channel writer does not await write promises, so a response larger than the socket send buffer silently lost its tail at close (probe-verified) |
| Data race | `Mutex` (Swift `Synchronization`) on all `EventRouter.State` and `ObserverList` mutations |
| Unbounded growth | Caps on `EventRouter.maxHandlers` (10K) and `ObserverList.maxObservers` (100) |
| Per-request render cost | `WebUIDocument` hoists the minified design sheet (layout rules + embedded css) to a startup constant and embeds it verbatim (`HTMLDocument.preMinifiedStyles`) instead of re-minifying ~314 kB working sheet (~253 kB minified) of css per request — probe-measured 11 ms → <0.01 ms in release. `/__assets/css` likewise serves the minified sheet (comment-free; the first law now holds on every endpoint) |
| Event-loop CPU isolation | Argon2id runs on a dedicated `NIOThreadPool` (`--argon2-workers`, default 2), never on a connection's event loop; event handlers are `@Sendable async` and can hop off-loop for heavy work |
| Memory ceiling on small hosts | `ConnectionGate` caps concurrent connections (`--max-connections`, default 256) with admission enforced in the child channel initializer — bare connect-only sockets count toward the cap, so a connect-flood cannot sidestep it — and a 120 s read-idle reaper guards plain http and websockets alike (the nio group is sized to `System.coreCount`) |

## verification ladder

no CI in this repo's gate story (the five-step sketch in `STABILITY.md` is the
headline subset); the full ladder is self-contained gates plus the byte pin, each
runnable by one human. **no gate in this table is known-red at this tree**: the two
failures an earlier revision carried are fixed — `browser-smoke` 100 passed / 0 failed
(16 artifact-absent skips: probes that read a prebuilt island `.wasm` skip until
`plugin wasm-island` has run) and `engine-contract-probe` 95 passed / 0 failed / 1 skip.
`designer/README.md` catalogues all 62 `designer/*.mjs` probes; the release ladder's
probe rung runs 14 of them.

| gate | run as | passes expected |
|---|---|---|
| build | `swift build --build-tests` | clean, 0 warnings in `Sources/` and `Plugins/` |
| test | `swift test` | 5,817 executed tests across 6 target runs under `WEBUI_STRICT_TESTS=1` (316 + 4,060 + 628 + 138 + 320 + 355), 0 failures, over the 6 test targets (`WebUITests` · `WebUIServerTests` · `WebUIAuthTests` · `WebUIWorkspaceTests` · `WebUIBuildTests` · `WebUIDesignSystemMacroTests`) — includes the frozen-surface gate, `PromisedSurfaceTests` and the showcase byte pin. 5,818 `@Test` lines (`grep -rc '@Test' Tests/`); one of those is a comment-line mention (`Tests/WebUIServerTests/CeremonyParityTests.swift:11`), not an executed case |
| smoke | `swift package --disable-sandbox plugin gate smoke` | 23/0 |
| fullstack smoke | `swift package --disable-sandbox plugin gate fullstack-smoke` | 24/0 |
| browser layout | `node designer/browser-smoke.mjs` | 100 passed / 0 failed, 16 artifact-absent skips (probes that read a prebuilt island `.wasm` skip when the artifact is absent) |
| blocks sweep | `node designer/blocks-sweep.mjs` | 107/0 |
| phase 1 desktop | `node designer/phase1-desktop-gate.mjs` | PASS (DOM/heap/pointer/keyboard/persistence) |
| phase 2 Canva | `node designer/phase2-canva-gate.mjs` | 26/0 |
| phase 3 multiplayer/offline | `node designer/phase3-multiplayer-offline-gate.mjs` | 46/0 |
| phase 4 sheets | `node designer/phase4-sheets-gate.mjs` | 31/0 |
| phase 5 editor | `node designer/phase5-editor-gate.mjs` | 45/0 |
| media pipeline | `node designer/media-pipeline-probe.mjs` | 71/0 |
| extension RPC | `node designer/extension-rpc-probe.mjs` | 68/0 |
| desktop a11y | `node designer/a11y-desktop-audit.mjs` | 46/0 |
| WebGL2 | `node designer/webgl2-probe.mjs` | 26/0 |
| budget | `swift package plugin budget [--build-root <dir>] [--strict]` | PASS — every surface, the whole-js aggregate (15 members + installer, 303,623 raw / 84,677 gz / 74,435 br ≤ 306,700 / 85,600 / 75,200), the sheet (255,665 raw / 38,368 gz / 30,717 br ≤ 258,300 / 38,800 / 31,100), the consumer-shard row (40,372 ≤ 40,800) and the page shards (blocks ≤ 39,100 / 7,800 / 6,900; showcase ≤ 99,900 / 16,600 / 14,200) under their pins; `gate release` passes `--build-root <scratch> --strict`, and `--strict` breaches on a missing or stale manifest. `--build-root` (or `WEBUI_BUDGET_BUILD_ROOT`) is the only scratch flag the plugin accepts — `--scratch-path` is swiftpm's own option and is refused as an unknown budget argument; a non-strict run prints a `note: STALE-NOT-CHECKED` / `N-A` line for every check it skipped |
| journal | `python3 .hermes/tools/validate-journal.py` | PASS |
| passkey smoke | `node designer/passkey-smoke.mjs` | 19/0 |
| showcase ws dispatch | `node designer/showcase-ws-smoke.mjs` | 9/0 |
| chart mobile audit | `node designer/chart-mobile-audit.mjs` | 77/0 |
| rtl audit | `node designer/rtl-audit.mjs` | 54/0 |
| acceptance demo | `node designer/acceptance-demo.mjs` | 8/0 |
| event deck probe | `node designer/event-deck-probe.mjs` | 33/33 browser · 32/32 socket · 35 other, 0 fail |
| a11y audit | `node designer/a11y-audit.mjs` | 26/0 |
| cascade probe | `node designer/cascade-probe.mjs` | 12/0 |
| theme default probe | `node designer/theme-default-probe.mjs` | 40/0 |
| engine theme default probe | `node designer/engine-theme-default-probe.mjs` | 5/0 |
| kernel freeze probe | `node designer/kernel-freeze-probe.mjs` | 52 checks — the served `/ui/webui-kernel.js` equals the recomputed minified kernel (116,505 B, sha `c226040bda87…`), the source is 158,209 B (sha `8bd474866763…`), the retired partial route answers 404, boots at 375/1280 on both engines |
| https default-socket probe | `node designer/https-default-ws-probe.mjs` | 13/0 — the default `webui-config` (no `wsUrl`) over `https://webui.test:<port>` opens a `wss://…/ws` upgrade the server answers 101, the engine connects with zero socket/mixed-content errors, and a throwing `new WebSocket` on an insecure `ws://` URL never aborts `init` |
| morph probe | `node designer/morph-probe.mjs` | 220 checks — the clean-morph matrix, controlKey ladder, focused live value + blur adopt, hostile sanitizer morph/replace |
| fragment restore probe | `node designer/fragment-restore-probe.mjs` | 308 checks — scroll + tabindex focus, form values/checked/caret, clean sibling adopt, `data-no-restore`, `data-focus-return`, native dialog/popover Escape, forced fallbacks |
| overlay positioning probe | `node designer/overlay-positioning-probe.mjs` | 243 checks — native anchor + forced fallback, 375/1280, both engines, the 3,381 B fallback loads once |
| behaviour probe | `node designer/behaviour-probe.mjs` | 194/0 |
| dialog probe | `node designer/dialog-probe.mjs` | 28/0 |
| keyboard-toast probe | `node designer/keyboard-toast-probe.mjs` | 88/0 |
| engine contract probe | `node designer/engine-contract-probe.mjs` | 95 passed / 0 failed / 1 skip |
| sanitizer probe | `node designer/sanitizer-probe.mjs` | 234/0 |
| runtime bounds probe | `node designer/runtime-bounds-probe.mjs` | 53/0 |
| dom apply scope probe | `node designer/dom-apply-scope-probe.mjs` | 66/0 |
| opfs trim probe | `node designer/opfs-trim-probe.mjs` | 236 checks — trim oldest-first, keepId once, `used <= BUDGET`, `*.bin.tmp` cleanup, rejected access handle → `{t:'error'}`, IDB cap/prune |
| bundle probe | `node designer/bundle-probe.mjs` | 66/0/0 (chromium + webkit) — one fetch/one instance, memory ceiling, local dispatch, missing-capability unmapped, trap recovery/quarantine |
| shell offline probe | `node designer/shell-offline-probe.mjs` | 30/0 (chromium + webkit) |
| engine shard smoke | `node designer/engine-shard-smoke.mjs` | PASS — core-only + 7 feature modules install from host |
| engine load smoke | `node designer/engine-load-smoke.mjs` | PASS — kernel source evaluates / init / destroy |
| **the byte pin** | `swift run WebUIShowcase --generate <tmp file>` | the pin is the in-process `WebUIDocument(title:body:includeRuntime:false)` render: exactly 172,736 bytes, asserted by `showcaseArtifactByteCountIsPinned` (`STABILITY.md`, "the showcase byte pin": the *count* is the enforced claim, never a hash of the raw bytes). the `showcase` verb's committed `designer/previews/showcase.html` is a distinct artifact (it adds `rawStyles`/`styleSheets`/`stylesheetURL`; 181,995 bytes at HEAD) — re-measure it separately with `wc -c`, never conflate the two |

two whole-JS folds are pinned, and both are green — they are not the same arithmetic.
**kernel-freeze** (`KernelFreeze`, `KernelFreezeTests`) folds the 15 role rows —
`kernel`, `anchor-fallback`, `surface`, `link`, `worker`, `shell`, `dev-hud`, the 7
feature shards (`feature-islands`, `feature-extensions`, `feature-upload`,
`feature-a11y-ext`, `feature-dnd`, `feature-selection`, `feature-split`) and
`passkeys` — plus the shard installer's 508 B (221 gz / 171 br): 302,791 served /
84,412 gzip / 74,199 brotli against ceilings 305,900 / 85,300 / 75,000. **budget**'s
whole-js fold (`WebUIBudgetPlugin`) measures the same 15 members inside their
`ClientAssets` envelopes plus the same 508 B installer: 303,623 / 84,677 / 74,435
against 306,700 / 85,600 / 75,200 — 832 B raw higher (265 gz / 236 br), which is the
seven feature-shard envelopes. the freeze owns the served/source hashes, the export
surfaces, the route table, the minifier hash and its own aggregate ceilings; the
budget owns the per-surface ceilings, the island artifacts and the page shards. both
gates run on every release.

`swift test` (the frozen surface + the byte pin) plus every gate above is run
end-to-end before a wave commits; the byte pin and the frozen surface can each
only move in a committing change that justifies them (`STABILITY.md`).

## 14.2.0 — host origin guard

`HostAuthorizer` takes an optional `/ws` origin allowlist and
`AuthenticatedHostService` keeps a caller-supplied `config.authorizer`, so a
consumer composes the guard instead of hand-rolling a host wrapper.
