# Migrating to 6.0 — the 1.x–4.x surface is retired

6.0.0 does not add an API. it removes one: every declaration the `4.0`–`5.0`
cycle carried as `@available(*, deprecated, …)` is now an `@available(*,
unavailable, …)` tombstone. the spelling still exists in the module, so the
compiler names the replacement at the call site instead of reporting a missing
member — but no call site can use one.

this guide is the consumer-side migration: the old spelling, the canonical one,
and one before/after per family. the reference contract is `Documentation/API.md`;
the reasoning behind each rename is in `Documentation/DESIGN_NOTES.md`.

## why 6.0.0

the deprecations were carried through the 5.0 cycle on purpose. `5.0.0` changed
the render model (the flat arena), and a consumer that also had to rename every
slot in the same release would have been migrating two things at once with no
green state between them. so the old spellings stayed available — and noisy —
through `5.0`.

the owner has cut the next release at **6.0.0**, and the gate that kept them
(the `arc-agent` adoption pinned at `4.0.0`) is closed: there is no `5.0.0` tag
to break, because `R1`–`R7` ship inside `6.0.0`. the shims are therefore removed
in one step rather than in two.

a consumer coming from **4.0.0** migrates directly to the canonical spellings
below — there is no separate 5.0 pass to make. anything in this file that a
`5.0` consumer had already changed is a no-op; anything it had not is now a
compile error with a rename or a message attached.

## how the retirement reads

```
error: 'small' has been renamed to 'sm'
note: 'small' has been explicitly marked unavailable here

error: 'init(_:variant:size:disabled:id:fullWidth:loading:onTap:)' is unavailable:
       use appearance: — the members are the button's one appearance axis
```

two kinds of tombstone, one for each way a declaration was deprecated:

| tombstone | what the compiler says | when this guide gives you one rule |
|---|---|---|
| `@available(*, unavailable, renamed: "…")` | `has been renamed to` | the declaration was a pure alias or a renamed parameter |
| `@available(*, unavailable, message: "…")` | `is unavailable: <message>` | the replacement is a different shape, not a different name |

the bodies of the tombstones are preserved and still typecheck — a consumer
should never read a tombstone's body as an alternative API.

## view modifiers and `String` dimensions

`width`/`height` took a raw css string. the string cannot be checked, and
`width("10%")` beside `width("10px")` is a typo the compiler read as a decision.

| old | new | before → after |
|---|---|---|
| `.width(_ width: String)` | `.width(_ length: CSSLength)` | `.width("100%")` → `.width(.percent(100))` |
| `.height(_ height: String)` | `.height(_ length: CSSLength)` | `.height("100vh")` → `.height(.custom("100vh"))` |

`CSSLength` covers the common cases — `.zero`, `.auto`, `.px(Int)`,
`.pxDouble(Double)`, `.percent(Double)`, `.rem(Double)`, `.em(Double)`,
`.var(CSSVariable)` — and `.custom(String)` is the door for everything else
(`calc()`, `clamp()`, a shorthand).

```swift
// before
Text("panel").width("24rem").height("100%")
// after
Text("panel").width(.rem(24)).height(.percent(100))
```

## the 1.x event handlers

two families retired together: the 46 `View.onX(perform:)` sugar methods plus
`on(_:perform:)`, and the id-carrying `View.onClick(id:perform:)`. all of them
took an `EventHandler`.

an `EventHandler` is `@Sendable (EventData) async -> [FragmentUpdate]`. it
survives — it is what `.control(id:on:fragments:)` takes. what is gone is the
one-call sugar that minted an id for it.

| old | new | before → after |
|---|---|---|
| `.onClick(perform:)` | `.control(id:on:fragments:)`, or `.onClick(id:perform:)` for a body that only refreshes | `.onClick { _ in [update] }` → `.control(id: "save", on: .click, fragments: { _ in [update] })` |
| `.on(_:perform:)` | `.control(id:on:fragments:)` with the event you name | `.on(.submit, perform: h)` → `.control(id: "f", on: .submit, fragments: h)` |
| `.onChange(perform:)` / `.onInput(perform:)` | `.onChange(id:perform:)` / `.onInput(id:perform:)`, whose body receives the control's value | `.onInput { h($0) }` → `.onInput(id: "q") { value in … }` |
| `.onSubmit(perform:)` | `.control(id:on:fragments:)` | `.onSubmit(perform: h)` → `.control(id: "f", on: .submit, fragments: h)` |
| the other 40 `.onX(perform:)` | the same `.control(id:on:fragments:)` shape | `.onKeyDown(perform: h)` → `.control(id: "k", on: .keydown, fragments: h)` |

the three doors that replace the whole family:

```swift
// 1. a body that changes state and re-renders — no event payload
Button("Save").onClick(id: "save") { try await store.commit() }

// 2. a body that answers with its own outcome — fragments, a redirect, a reload, a failure
Div { … }.onClick(id: "row-7", outcome: { event in .fragments([…]) })

// 3. a body in the old EventHandler shape, under an explicit id
Div { … }.control(id: "row-7", on: .click, fragments: { event in […] })
```

`.onAction(_:id:on:perform:)` is the fourth door and the one a container
usually wants: it registers once and decodes the child's `data-action` payload,
so one handler serves every descendant.

## `@Wired` / `@WireGroup`

both macros are retired. the generated registrar was one `router.register`
call per annotated handler; the same registration is now written where the
handler door is, at render time.

| old | new | before → after |
|---|---|---|
| `@WireGroup("chat")` + `@Wired("cb-save", events: [.submit])` | `.onClick(id:outcome:)` / `.control(id:on:fragments:)` on the view, or `router.register(outcome:for:)` on the host table | `@Wired("cb-save", events: [.submit]) func save(…)` → `Button("Save").onClick(id: "cb-save", outcome: { _ in .refresh })` |

```swift
// before: the macro generated the registrar
@WireGroup("chat")
struct ChatWiring {
    @Wired("cb-save", events: [.submit])
    func save(_ event: EventData) async -> HandlerOutcome { .refresh }
}
ChatWiring().wireGroup_chat(router)

// after: the same registration, written at the door
let router = EventRouter()
router.register(outcome: { _ in .refresh }, for: ComponentID("cb-save"))
```

## `attributeText`

the public string form of a behavior's attribute. an attribute belongs in an
element's typed bag now, so the string is no longer part of the surface.

| old | new | before → after |
|---|---|---|
| `AttributeRepresentable.attributeText` | `ElementAttribute.behavior(_:)`, `View.behavior(_:)`, `View.attributes(_:)`, or the flat modifiers (`.dismissible()`, `.scrollFollow()`, …) | `" data-dismiss"` spliced by hand → `Element(.div, [.behavior(DismissStack())])` |
| `Behavior.attributeText` | the same | `behavior.attributeText` → `.behavior(behavior)` in the attribute bag |

## `controlAttributes(...) -> String`

the string door that returned ` data-component-id="…" data-event="…"` and
registered the handler as a side effect of rendering a string. the typed doors
carry the same binding without a string.

| old | new | before → after |
|---|---|---|
| `controlAttributes(id:event:handler:)` | `Element(_:control:)`, `View.wire(_:)`, or `.control(id:on:fragments:)` | `"<div\(controlAttributes(id: "x", handler: h))>"` → `Element(.div, control: ControlBinding(id: ComponentID("x"), outcome: …))` |
| `controlAttributes(id:event:outcome:)` | the same, with `ControlBinding(id:event:outcome:)` | — |

in-package call sites use `wiredControlAttributes`; it is `package`, not public,
so a host cannot reach it.

## design-system `variant:` → `tone:` / `appearance:` / `shape:` / `position:` / `elevation:`

the fused `Variant` label is the largest rename in the release: 13 components
each spelled one label for axes that were not the same thing. the label now
names the axis.

| component | old | new | before → after |
|---|---|---|---|
| `WebUIButton`, `WebUITag`, `WebUIAccordion` | `variant:` | `appearance:` | `WebUIButton("Save", variant: .primary)` → `WebUIButton("Save", appearance: .primary)` |
| `WebUIBadge`, `WebUIAlert`, `WebUIProgress`, `WebUIToast`, `WebUIChip`, `WebUIBanner`, `WebUIFab` | `variant:` | `tone:` | `WebUIAlert(variant: .danger, message: "m")` → `WebUIAlert(tone: .danger, message: "m")` |
| `WebUISkeleton` | `variant:` | `shape:` | `WebUISkeleton(variant: .card)` → `WebUISkeleton(shape: .card)` |
| `WebUIBottomSheet` | `variant:` | `position:` | `WebUIBottomSheet(variant: .half) { … }` → `WebUIBottomSheet(position: .half) { … }` |
| `WebUICard` | `variant:` (a fused enum of 3 elevations + 5 flags) | `elevation:` plus the typed flags | `WebUICard(variant: .elevated)` → `WebUICard(elevation: .elevated)`; `WebUICard(variant: .compact)` → `WebUICard(elevation: nil, compact: true)` |

`WebUICard` is the one real split, not a rename: the fused enum could hold
exactly one class, so a flag case rendered the base surface with no elevation.
`elevation: nil` is the spelling that reproduces those bytes, and the flags now
compose with an elevation instead of excluding it.

## enum renames

six value vocabularies renamed their cases to the shared vocabulary's words, and
the per-component nested enums became typealiases to it. the typealiases are
retired too.

| old | new | before → after |
|---|---|---|
| `StepStatus.plain` | `StepStatus.pending` | `status: .plain` → `status: .pending` |
| `ControlSize.small` / `.medium` / `.large` | `.sm` / `.md` / `.lg` | `size: .small` → `size: .sm` |
| `ValidationState.normal` | `ValidationState.none` | `state: .normal` → `state: .none` |
| `LoadState.active` / `.uploading` | `.loading` | `state: .uploading` → `state: .loading` |
| `LoadState.error` | `.failed` | `state: .error` → `state: .failed` |
| `WebUIMenu.Item(destructive:)` | `WebUIMenu.Item(danger:)` | `.init("Delete", destructive: true)` → `.init("Delete", danger: true)` |
| `WebUIMenu.Item.destructive` (property) | `.danger` | `item.destructive` → `item.danger` |

the emitted css classes did **not** move with the case names — `.loading` still
renders `attachment--uploading`, `.failed` still renders `attachment--error`,
`Banner.tone == .danger` still renders `banner--error`. a class built from a
case name was never the contract; the class the sheet defines is.

## the nested type names

each component that carried its own nested `Size` / `State` / `Status` /
`Variant` / `Edge` / `Side` / `Kind` / `Direction` / `Orientation` / `Trend` /
`Brand` now names the shared type, and the nested name is a retired alias.

| old | new |
|---|---|
| `WebUIButton.Size`, `WebUIKbd.Size`, `WebUICircularProgress.Size`, … (15 components) | `ControlSize` |
| `WebUIButton.Variant`, `WebUITag.Variant`, `WebUIAccordion.Variant` | each component's own enum, renamed: `WebUIButton.Appearance`, `WebUITag.Appearance`, `WebUIAccordion.Appearance` |
| `WebUIBadge.Variant`, `WebUIAlert.Variant`, `WebUIToast.Variant`, `WebUIChip.Variant`, `WebUIBanner.Variant`, `WebUIFab.Variant` | `Tone` |
| `WebUISkeleton.Variant` | `SkeletonShape` |
| `WebUIBottomSheet.Variant` | `SlidePosition` |
| `WebUIInput.State`, `WebUIValidation.State` | `ValidationState` |
| `WebUIInlineEdit.State` | `EditState` |
| `WebUIAttachment.State`, `WebUIPullRefresh.State` | `LoadState` |
| `WebUIWizard.Status`, `WebUITimeline.Status` | `StepStatus` |
| `WebUIBadgeStatus.Status` | `Presence` |
| `WebUIDrawer.Edge` | `DrawerEdge` |
| `WebUIPanel.Edge` | `PanelEdge` |
| `WebUIPopover.Side` | `Placement` |
| `WebUIChatBubble.Side` | `WebUIChatBubble.BubbleSide` |
| `WebUINotification.Kind` | `Tone` |
| `WebUIDelta.Direction` | `Trend` |
| `WebUISeparator.Orientation`, `WebUITimeline.Orientation` | `Axis` |
| `WebUICardInput.Brand`, `WebUIPayCard.Brand` | `Brand` |
| `WebUIStat.Trend`, `WebUICircularProgress.Tone` | `Trend`, `Tone` |

`WebUICard.Variant` is the one with no replacement type: the enum itself was the
fused axis, and it is gone rather than aliased.

## `Raw(String)`

`Raw` takes trusted markup only. a `String` is not trusted, so the string
initializer is retired and the trust is spelled at the call site.

| old | new | before → after |
|---|---|---|
| `Raw(_ content: String)` | `Raw(_ markup: UnsafeMarkup)` | `Raw("<b>x</b>")` → `Raw(.trusted("<b>x</b>"))` |
| `Raw.content` | `Raw.markup.html` | `raw.content` → `raw.markup.html` |

`Raw(.trusted(…))` is the door a framework takes responsibility for; a host with
its own HTML builder should prefer `UnsafeMarkup.trusted(_:)` once, at the
boundary, rather than at every view.

## `Size`

`WebUIExtrasForm`/`WebUIExtrasNavOverlay`/`WebUIComponents` each declared their
own `Size` and their raw values were the component's css class — so the same
word meant a different class in every component. the type is `ControlSize`.

| old | new | before → after |
|---|---|---|
| `Type.Size` (15 components) | `ControlSize` | `let s: WebUIButton.Size = .lg` → `let s: ControlSize = .lg` |
| `size: .small` / `.medium` / `.large` | `size: .sm` / `.md` / `.lg` | `WebUIKbd("K", size: .large)` → `WebUIKbd("K", size: .lg)` |

## `HTTPCookie`

`HTTPCookie` and `CookieParser` moved from `WebUIAuth` to `WebUISharedCore` so
the server can set a cookie it can parse without depending on `WebUIAuth`. the
re-export aliases are retired; qualify the type.

| old | new | before → after |
|---|---|---|
| `WebUIAuth.HTTPCookie` (unqualified `HTTPCookie` in a `WebUIAuth`-importing file) | `WebUISharedCore.HTTPCookie` | `HTTPCookie(name:value:attributes:)` → `WebUISharedCore.HTTPCookie(name:value:attributes:)` |
| `WebUIAuth.CookieParser` | `WebUISharedCore.CookieParser` | `CookieParser.requestCookies(h)` → `WebUISharedCore.CookieParser.requestCookies(h)` |

```swift
import WebUISharedCore
// before
let header = try HTTPCookie(name: "a", value: "b").setCookieHeaderValue()
// after
let header = try WebUISharedCore.HTTPCookie(name: "a", value: "b").setCookieHeaderValue()
```

## server inits

the two render-closure initializers are retired. a server takes a `Router`, so
the page is one route (or many) and `config.pagePath` stops being the only
addressable path.

| old | new | before → after |
|---|---|---|
| `WebUIServer(render:router:config:logger:)` | `WebUIServer(router:config:logger:)` (mints its own event router) or `WebUIServer(router:eventRouter:config:logger:)` | `WebUIServer(render: page, router: r, config: c)` → `WebUIServer(router: Router { Route(method: .get, pattern: "/", responder: pageRoute) }, eventRouter: r, config: c)` |
| `WebUIServer(requestRender:router:config:logger:)` | the same, with a request-aware responder | `WebUIServer(requestRender: r, …)` → `WebUIServer(router: Router { Route(method: .get, pattern: "/", responder: r) }, …)` |

the retired inits built a single-route table on `config.pagePath` **plus** an
`/index.html` alias. a migration that needs those two paths spells them:

```swift
let router = Router {
    Route(method: .get, pattern: PathPattern(config.pagePath), responder: page)
    if config.pagePath != "/index.html" {
        Route(method: .get, pattern: PathPattern("/index.html"), responder: page)
    }
}
let server = WebUIServer(router: router, config: config)
```

## `View.render()`

the 1.x string spelling of the materializer.

| old | new | before → after |
|---|---|---|
| `view.render() -> String` | `view.markup.html` (`markup` is an `UnsafeMarkup`) | `let html = card.render()` → `let html = card.markup.html` |

`render(into:)` is unchanged and is still the sole `View` requirement.

## what did not change

- **`View`.** `render(into buffer: inout HTMLBuffer)` is still the one
  requirement; `markup` is still the materializer.
- **`ViewModifier`.** `decorate(_:into:)` is still the one requirement;
  `apply(to:)` is still derived from it.
- **the rendered bytes.** every rename in this guide is a spelling change. the
  classes, roles, attributes and escaping a canonical call renders are the ones
  the 1.x spelling rendered — the suite pins them, and the frozen surface's
  removal delta is the only surface that moved.
- **the shipped assets.** no css or js rule changed with the retirement.
