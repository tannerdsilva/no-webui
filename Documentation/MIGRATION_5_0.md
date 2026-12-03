# Migrating to 5.0 — the flat render arena (LP1)

5.0.0 replaces the generic view tree with one flat arena. every block builds a
`ViewNode`, every modifier returns a `ViewNode`, and the containers that used to
be generic on their content are concrete. this guide is the consumer-side
migration — the shape a codebase like `ArcWebUI` has to change — and the
boundary of what this release does **not** yet change.

the reference contract is `Documentation/API.md` → **ViewNode and the flat
arena**; the mechanism is `Documentation/ARCHITECTURE.md` → **the flat render
arena**.

## what changed

| change | before (4.x) | after (5.0 LP1) | what it breaks |
|---|---|---|---|
| the builder's product | `TupleView` / `OptionalView` / `EitherView` / `RepeatedView` / `ErasedViews` | one `ViewNode` | storing, naming or matching a builder product; a type annotation that spells one |
| modifiers | returned `ModifiedView<Content, M>` | return `ViewNode` | a type annotation on a modifier chain, or a property typed `ModifiedView<…>` |
| `ViewModifier` erasure | `AnyViewModifier` | deleted; `decorate` is the one door, `apply(to:)` is derived | naming `AnyViewModifier` |
| containers | `Element<Content>`, `Div<Content>`, `VStack<Content>`, `WebUICard<Content>`, … | one concrete type per container, content is `ViewNode` | `Element<Text>`, `WebUICard<Views>` and every other generic specialization |
| `ForEach`'s content | `Content: View` | any `Sequence` + a non-escaping `(S.Element) -> ViewNode`; one flat node, non-generic (LP5) | a `ForEach<Data, Content>` annotation, and a `@Sendable` body that read actor-isolated state |
| `@StyledElement` / `@HTMLComponent` | emitted generic storage | storage is `ViewNode`; a leftover `<Content: View>` is a diagnosed error | a host that still declares a child-view generic |
| an empty `ForEach([])` | kept a presence node, `hasActions == true` | `.empty`, `hasActions == false` | a component that branched on `hasActions` for an empty loop |
| `.attribute(_:_:)` | free-form name, passed through to the serializer | routed through `.custom`, so the attribute-name grammar is enforced | an attribute name outside `[a-zA-Z_:][-a-zA-Z0-9_:.]*` |
| the server's multipart part | `WebUIServer.UploadedFile` | `WebUIServer.MultipartPart` — the name `UploadedFile` now belongs to the headless upload *receipt* in `WebUICore` | naming the server type, or importing both modules and relying on the bare name (it was ambiguous) |
| capability islands | `Island` / `ResizableIsland` / `TypedIsland` / `TypedResizableIsland`, each with its own `*Region` view | `Island` / `InteractiveIsland`, one mount view `IslandView<I>`, one entry `IslandEntry.run` | naming any of the four old protocols or four old region views — they are removed, not deprecated (`Documentation/ISLANDS.md`, and **capability islands** below) |

`View` itself is **unchanged**: `render(into:)` is still the sole requirement,
inherited from `BufferRendering`. a view that implements only `render(into:)`
compiles and renders exactly as before — it is bridged into the arena once, not
once per level. what changed is the *tree the framework builds between* views.

## the six steps

### 1. delete the builder products from your types

the block's type is `ViewNode` now, so a stored builder product has no
replacement type to name. store `ViewNode` instead:

```swift
// before
struct Panel<Content: View>: View {
    let content: Content
    func render(into buffer: inout HTMLBuffer) { content.render(into: &buffer) }
}

// after
struct Panel: View {
    let content: ViewNode
    func render(into buffer: inout HTMLBuffer) { content.render(into: &buffer) }
}
```

`TupleView<(Header, Body, Footer)>` becomes `ViewNode`; `EitherView<A, B>` and
`OptionalView<A>` become `ViewNode` too (`.empty` is the absent case). a stored
`ErasedViews(list)` becomes `list` — `[any View]` is still a legal expression in
a block, and `@ElementBuilder` maps it to one group of nodes.

### 2. keep your own `render(into:)`, or hand over a node

`View` did not change, so a custom view needs no edit:

```swift
struct Stamp: View {
    let text: String
    func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("span", " class=\"stamp\"")
        buffer.endOpenTag()
        buffer.appendEscaped(text)
        buffer.endElement()
    }
}
```

it enters the arena as **one** `rawRender` node — the closure that calls your
`render(into:)` — and the arena wraps it once regardless of how deep the page
is. a container that wants to skip that bridge (and that already builds its
children as nodes) conforms to `ArenaBackedView` and returns its subtree:

```swift
struct Panel: ArenaBackedView {
    let content: ViewNode
    var viewNode: ViewNode { Element(.div, [.class("panel")]) { content }.viewNode }
}
```

`ArenaBackedView` refines `View` and supplies `render(into:)` from the node, so
a conformer writes only `var viewNode: ViewNode`. `View.viewNode` is the general
door the builder takes for every expression: an arena-backed value hands over
its node, anything else is bridged once.

### 3. let modifiers return `ViewNode`

every modifier door on `View` returns `ViewNode`, so a chain is a value, not a
type:

```swift
// before: a nested ModifiedView<…> type, one wrapper per modifier
// after:  ViewNode
let title = Text("Hello").font(size: 20).padding(.four)
```

an explicit annotation of the old wrapper type is the only thing that breaks;
`let title = …` and `some View` are unaffected. a `ViewModifier` you wrote
yourself keeps its `decorate`, and a chain of them costs one node per modifier
rather than one wrapper type per modifier (the arena records a `.rawRender` node
for each render-time door). 42 pure-attribute doors settle their contribution
onto the node's first element with `ViewNode.adding`, so `padding` + `font` +
`class` on one element stay one element at depth one.

`ControlBinding` is the new public value a render-time door carries: the
component id (or `nil` for an auto-minted one), the event, and the handler. it
records the binding on the node; nothing in this release mints or wires it yet.

### 4. drop the child-view generic from container annotations

`Element`, the 14 primitive containers, the 11 layouts, `ErrorBoundary`, media's
`Video`/`Audio`/`Picture`, and all 17 `WebUIDesignSystemCore` containers are
non-generic on `ViewNode`. a declaration or annotation that specialized them
loses its argument list:

```swift
// before
let cell: Element<VStack<Text>> = Element(.td) { VStack { Text("x") } }
// after
let cell: Element = Element(.td) { VStack { Text("x") } }
```

call sites that construct them are unchanged — `Div { Text("x") }` never named
a generic parameter. `ShowcasePage.section` is likewise non-generic:

```swift
func section(_ title: String, _ id: String,
             @ElementBuilder content: () -> ViewNode) -> ViewNode
```

`ForEach` is non-generic now, and its body is a non-escaping `(S.Element) -> ViewNode`
over any `Sequence` — so a loop over `enumerated()`, a `Dictionary`, or an
`ArraySlice` needs no adapter, and a body may call actor-isolated state:

```swift
// 5.0 — any Sequence, non-escaping body, one flat node, actor-safe
public struct ForEach: ArenaBackedView {
    public init<S: Sequence>(_ data: S, @ElementBuilder content: (S.Element) -> ViewNode)
}
```

the 4.x spelling was `ForEach<Data: RandomAccessCollection & Sendable, Content: View>`
with an `@escaping @Sendable` body, which could not capture actor state and needed
`ForEach1`-shaped adapters in a consumer. construction call sites are unchanged
(`ForEach(items) { row($0) }`); only a type annotation naming the generic
parameters moves, and it becomes `ForEach.self`.

### 5. drop `<Content: View>` from macro hosts

`@StyledElement` and `@HTMLComponent` store `ViewNode`. the host loses its
child-view generic and, with it, any `where Content == EmptyView` clause:

```swift
// before
@StyledElement(.div, class: .setRow)
struct SetRow<Content: WebUI.View> {
    enum Stack: String, ClassAxis { case regular = "set-row-stack" }
    @Axis var stack: Stack? = nil
}

// after
@StyledElement(.div, class: .setRow)
struct SetRow {
    enum Stack: String, ClassAxis { case regular = "set-row-stack" }
    @Axis var stack: Stack? = nil
}
```

a `@StyledElement` host writes no `var body` and no `: View`: the macro attaches
the `StyledElement` conformance and the protocol extension supplies the one
`render(into:)` every element shares.

`@StyledElement` emits `let content: ViewNode` plus two inits — the builder door
(`@ElementBuilder content: () -> ViewNode`) and the no-closure spelling, which
assigns `.empty` directly. `@HTMLComponent` emits `private let <case>: ViewNode`
per `.builder` case and `@ElementBuilder <case>: () -> ViewNode` on the init;
a case the init does not build is `.empty`, with no phantom generic to pin.

a leftover `<Content: View>` / `<Views: View>` is diagnosed at the parameter
clause:

> `@StyledElement` no longer takes a child-view generic: `content` is stored as
> `ViewNode`, so remove the generic parameter clause

with the fix-it **remove the generic parameter clause and any `where` clause**.
both roles return `[]` after diagnosing, so the real message is not crowded out
by a follow-on conformance error.

### 6. re-check the arity questions

a `ViewNode` answers `isEmpty` and nothing else. a component that used the
builder's tuple to count children, reverse them, or wrap each one has to say so
at its parameter:

```swift
// the one question a node answers
if !content.isEmpty { Element(.div, [.class("body")]) { content } }

// per-child or reverse order: an explicit array, with its reason at the parameter
init(content: [any View])   // erased: each child renders in its own span
```

the erased parameters that survive in the design system are unchanged and each
carries `// erased: <reason>` at its declaration: `WebUITable.rows` /
`WebUITable.footer`, `WebUIMessageScroller.content`, `WebUICarousel.slides`,
`WebUIPanel.actions`, `WebUIItem.actions`. a `has*` property is now
`!node.isEmpty`, decided once at init (it used to be `blockIsEmpty(_:)` over a
tuple).

## capability islands — four protocols and four views removed

5.0 collapses the island surface to **one protocol and one mount view**, ratified as a
break in `5.0.0` rather than a deprecation, because the unified protocol takes the name
the old one held: two protocols cannot share one name in one module. zero external
conformers existed (`arc-agent` has no island usage), and the four in-package conformers
were migrated in the same release. **there are no `@available` stubs** — the old
spellings do not compile, which is the honest failure mode.

### the four removed protocols

| 4.x protocol | one-line replacement |
|---|---|
| `Island` (string-returning) | `Island` — same name, new shape: `body(_ input: Input, width: Int?) -> ViewNode` instead of `render(_ input: String) -> String`. `Input` defaults to `String`, and the default is the same `{"input": …}` envelope the 4.x string island shipped |
| `ResizableIsland` (refined `Island`) | the `resizes` property on `Island` (`static var resizes: Bool { true }`). one protocol with a defaulted flag instead of a refinement, so a conformer cannot disagree with itself |
| `TypedIsland` | `Island` with `typealias Input = MyPayload` — the payload type is the associated type, not a separate protocol |
| `TypedResizableIsland` | `Island` with `typealias Input = MyPayload` **and** `resizes = true` |

### the four removed region views

| 4.x view | one-line replacement |
|---|---|
| `IslandRegion<I>` | `IslandView(I.self, input: "text")` |
| `ResizableIslandRegion<I>` | `IslandView(I.self, input: "text")` — the resize flag comes from `I.resizes` |
| `TypedIslandRegion<I>` | `IslandView(I.self, input: myPayload)` |
| `TypedResizableIslandRegion<I>` | `IslandView(I.self, input: myPayload)` — again, `I.resizes` |

the mount view's initializers are resolved at compile time, so the four call shapes are
one spelling and the payload type picks the envelope.

### the entry, in one call

`TypedIslandEntry.install` / `TypedIslandEntry.installResizable` are gone. every product's
`main` is one line, whatever the island is:

```swift
IslandEntry.run(MyIsland.self)          // static, typed, and interactive alike
```

`run` resolves on the conformance: `Island` installs the renderer, `InteractiveIsland`
installs the renderer **and** the local dispatch (`webui_dispatch_event`), and a host
build compiles the whole call to a no-op — so no `#if os(WASI)` at the call site.

### the new doors

| 5.0 surface | replaces |
|---|---|
| `InteractiveIsland` (`initialState`/`reduce`/`body` + `.islandAction(_:)`) | nothing — 4.x had no client-side state door (render-only, or raw JS) |
| `@IslandPayload` | ~65 hand-rolled lines of `UnsafeMutableRawPointer`/`storeBytes`/`loadUnaligned` per typed payload |
| `WebUIMarkup` (the shared leaf) | hand-built `"<div …>\(htmlEscape(…))"` strings in a capability module |
| `plugin wasm-island --all` + `WebUIIslandAssets` | per-product CLI, a manual file read, and an unhashed url |

the authoring contract for all of it is `Documentation/ISLANDS.md`.

## the guarantees

| promise | measured by |
|---|---|
| a `ViewNode` is **24 B** | `ArenaDepthTests.nodeLayout` (`MemoryLayout<ViewNode>.size == 24`) |
| **200,000-deep** build, render and teardown on one 512 KB `Task.detached` | `ArenaDepthTests.depthTwoHundredThousand` — a loop builds the chain, `render` walks it, the arena's `deinit` frees it |
| 100 chained attribute additions leave the root at **depth one** | `ArenaDepthTests.hundredAdditionsStayFlat` |
| **50,000-deep** domain tree through `ViewNode.tree` | `ArenaDepthTests.domainTreeFiftyThousandDeep` |

`ViewNode.tree(root:children:wrap:)` is the door for a recursive domain value —
a comment thread, a file tree, a nested category list:

```swift
let node = ViewNode.tree(
    root: post,
    children: { $0.replies },
    wrap: { post, replies in
        Element(.article) {
            Text(post.body)
            replies
        }.viewNode
    }
)
```

`children` is called once per value when its frame is pushed, and `wrap` once
per value after its children have finished, receiving them in `children` order
(post-order). the walk keeps one frame per open level on the heap, so a 50,000
deep domain builds wherever a 50,000-deep render does. the closures are
synchronous and non-escaping; `T` carries no concurrency requirement.

`ViewNode.payload(_:)` and `payloads(_:)` are the door for a view whose product
is *data* rather than markup (a chart's marks): a payload node occupies its
place in render order, contributes no bytes, and is read back by an ancestor.

## behaviour changes to re-baseline

**an empty `ForEach` is `.empty`.** at 4.x an empty `ForEach([])` kept a
presence node so `hasActions` stayed `true`; it now renders the same 70 bytes as
an empty `for` loop and reports `hasActions == false`. a component that branched
on presence for an empty loop changes one branch — `APISurfaceTests.emptyBlockArityPin`
pins the new parity.

**`.attribute(k, v)` enforces the attribute-name grammar.** it routes through
`.custom`, so the name must match `[a-zA-Z_:][-a-zA-Z0-9_:.]*`; an invalid name
traps at the door instead of reaching the serializer. valid attribute names
render byte-identically.

## what 5.0 LP1 does **not** change yet

these are deliberately still in place at this release; do not migrate around
them, and do not read this guide as their removal notice. LP1's guide was
written before the rest of the program landed, so the LP2/LP3/LP5 entries below
were amended in place as each one shipped.

- **LP2** — **landed in 5.0.0.** controls carry render-time closures now.
  `.onClick(id:perform:)` / `.onClick(id:outcome:)` / `.onChange` / `.onInput` /
  `.onSubmit` / `.on(_:id:outcome:)` settle one `ControlBinding` on the view's
  own element, inherit `ViewNode.stableID` when `id:` is omitted, and default to
  a `.refresh` re-render. `Button` is one non-generic `ArenaBackedView` with a
  `ViewNode` label (`String` or `@ElementBuilder`), an optional `action:`, and a
  `routing:` id; `Input`/`TextArea`/`Select`/`Form` take one typed closure each
  (`onChange:`/`onInput:`/`onChange:`/`onSubmit:`) and are arena-backed, so a
  tag still carries the one routing pair it always did. `FormValues` moved to
  `WebUICore` and gained the `FieldID` door plus `EventData.formValues`.
  `DecodableAction` + `.action(_:)` emit `data-action="<wireID>"` on a
  descendant, and `.onAction(_:id:on:)` decodes the engine's `actionKey` at the
  container that owns the handler. the 1.x `EventHandler` overloads and
  `controlAttributes(...) -> String` are **deprecated in 5.0.0, removed in
  6.0.0**; `@Wired`/`@WireGroup` likewise.
- **LP3** — **landed in 5.0.0.** behaviour attributes have a typed
  `ElementAttribute` spelling now: `.behavior(name:value:)`, built by
  `.behavior(_:)` (a `Behavior`) or `.attribute(_:)` (any
  `AttributeRepresentable`), so `behavior(_:)` is no longer a render-time
  wrapper. `Element`/`VoidElement` take a `control:` binding, the flat
  `ViewNode` modifiers (`.dismissible()`, `.focusReturn()`, `.scrollFollow()`,
  `.draft()`, `.submitOnEnter()`, `.uploadZone()`, …) append their attribute at
  depth one, and `.attributes(_:)` settles a whole bag in one pass. the public
  `attributeText` string form is **deprecated in 5.0.0, removed in 6.0.0**:
  move a splice onto `.behavior(_:)` / `.attribute(_:)` / a flat modifier, which
  emit the same bytes.
- **LP5** — **landed in 5.0.0.** `ForEach` is non-generic (`public struct ForEach:
  ArenaBackedView`, any `Sequence`, non-escaping body, one flat arena chunk,
  actor-safe). `ClassName` composes: `ClassName(_ tokens: ClassName?...)`,
  `ClassName.when(_:_:)`, `.classes(_:)`, `.addClass(_:when:)`. booleans and aria
  have direct shorthands (`.disabled`, `.hidden`, `.readonly`, `.required`,
  `.checked`, `.open`, `.ariaHidden`, `.ariaExpanded`, `.ariaCurrent(_:when:)`).
  `CSSLength` types the style door (`.width`/`.height`/`.margin`/`.padding`/
  `.style`). the `String` `width`/`height` doors are **deprecated in 5.0.0,
  removed in 6.0.0** — see the note below.
- **LP6** — **landed in 5.0.0.** capability islands are one protocol, one mount view
  and a one-line entry: `Island`, `IslandView`, `IslandEntry.run`, with
  `InteractiveIsland` for client-side state and `@IslandPayload` for typed payloads.
  the 4.x quartet is **removed, not deprecated** — see **capability islands** below.

the deprecation shims remain and keep compiling, each carrying its marker
(deprecated in 5.0.0, removed in 6.0.0): `@Wired`/`@WireGroup`,
`attributeText`, the `controlAttributes(...) -> String` overloads, the 1.x
`EventHandler` overloads (`(EventData) async -> [FragmentUpdate]`) including
`.onClick(id:perform:)`, and the `String` `width`/`height` doors. the framework's
own call sites moved to in-package doors in the same release, so a consumer sees
the warning and the framework itself does not.

the `String` `width`/`height` doors are deprecated, **not deleted**: every call
site still compiles and renders the same bytes until 6.0.0. the typed
`CSSLength` overload is the replacement, and the framework's own 22 call sites
moved in the same release — `.width("100%")` → `.width(.percent(100))`,
`.width("300px")` → `.width(.px(300))`, `.height("100vh")` →
`.height(.custom("100vh"))`, and a runtime string keeps its bytes through
`.width(.custom(someString))`. `maxWidth` / `minWidth` / `minHeight` still take
`String`; nothing replaces them yet.

## before and after, in one table

| site | 4.x | 5.0 LP1 |
|---|---|---|
| a stored builder product | `let content: TupleView<(Text, Div)>` | `let content: ViewNode` |
| a content-generic container | `struct Box<Content: View>: View { let content: Content }` | `struct Box: View { let content: ViewNode }` |
| an arena-backed container | — | `struct Box: ArenaBackedView { let content: ViewNode; var viewNode: ViewNode { … } }` |
| a modifier chain's type | `ModifiedView<Content, M>` | `ViewNode` |
| an element annotation | `Element<Text>` | `Element` |
| a design-system annotation | `WebUICard<VStack<Text>>` | `WebUICard` |
| a macro host | `@HTMLComponent(…) struct Row<Views: View>: View` | `@HTMLComponent(…) struct Row: View` |
| a macro host's init pin | `init() where Views == EmptyView` | `init()` (assigns `.empty`) |
| an erased list | `ErasedViews(list)` | `list` (`[any View]` in a block) |
| an arity branch | `blockIsEmpty(content)` at init | `!content.isEmpty` at init |
| a recursive domain | a hand-written recursive builder | `ViewNode.tree(root:children:wrap:)` |

## how to verify a migration

1. `swift build` — a leftover generic specialization of a framework container,
   or a leftover `<Content: View>` in a macro host, fails here (the macro case
   with a diagnostic and a fix-it).
2. `swift test` — byte pins are the arbiter: the arena renders the repo's pages
   byte-identically to 4.x (the showcase pin is 169,659 B, unchanged), with the
   behaviour changes above as the only intended deltas — plus one edge case
   recorded at A5: a `WebUIDropdown` given an explicitly empty trigger block now
   falls back to the component's own empty button instead of rendering nothing.
3. `swift run -c release WebUIBench` — the two rows the release was measured on
   (see the A8 commit body for the before/after table).

`AGENTS.md` is deliberately out of scope for this sweep: it still describes the
4.x typed-tuple builder where it describes the builder at all. the authoritative
prose is this file plus `API.md` and `ARCHITECTURE.md`.
