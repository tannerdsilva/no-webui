# Migrating to 12.0 — the retirement release

12.0 is the retirement release: its headline is a removal. it deletes the
**88** declarations the `5.0`–`11.0` cycles carried as `@available(*, deprecated, …)`
and the three files that had no surviving half — and it landed the few doors
that make the removal survivable (§9 is the inverse index):

- `Sources/WebUI/Switch.swift` — `Switch`, replaced by `Toggle` + `.toggleStyle(.switch)`
- `Sources/WebUIDesignSystem/WebUIVirtualList.swift` — `WebUIVirtualList`, replaced by `LazyVStack` / `VirtualViewport`
- `Sources/WebUIDesignSystemMacros/StyledElementMacro.swift` — the `@StyledElement` macro (and its 19-test suite)

the measured shape at the cut:

| fact | value |
|---|---|
| library products | **14** |
| targets | **44** — 17 regular, 13 executable, 1 macro, 7 plugin, 6 test |
| retired declarations | **88** — `WebUIDesignSystem` 47, `WebUI` 29, `WebUIWire` 11, `WebUIServer` 1 |
| frozen surface | **11,059 symbols across 12 modules** — was 11,407 before the retirement (−348); the pre-12.0 pin was 11,333 |
| public `WebUI*` structs in `WebUIDesignSystem` | **96** |
| `DesignToken` cases / `:root` css custom properties | **174** |
| tests | **4,075 executed / 4,078 `@Test` declarations** across 6 test targets |
| shipped js | **7 files, 360,307 bytes** |
| showcase artifact | **176,238 bytes** (CLI `--generate`) |

the per-target arithmetic:

| target | declarations | where |
|---|---|---|
| `WebUIDesignSystem` | 47 | 43 deprecated declarations + 4 typed-door extensions |
| `WebUI` | 29 | 26 string style modifiers, `CSRFProtection.token(for: String)`, `HTMLDocument(body: UnsafeMarkup)`, `Switch` |
| `WebUIWire` | 11 | `DOMTarget` string token bridge, the 6 `DragDrop.swift` string doors, `ElementBuilder`, `FieldID.init(stringLiteral:)`, `RegionID.init(stringLiteral:)`, `Label(_:for: String?)` |
| `WebUIServer` | 1 | `ExtensionManifest.init?(id: String, …)` |
| **total** | **88** | |

## how to read this guide

every **before** block is the 11.0 spelling. it does **not** compile at 12.0 —
that is the point of the release, and the block is labelled as history. every
**after** block is a spelling HEAD ships: each one is reproduced from a single
typechecked file (see *how this guide was verified* at the end), and every
backticked symbol named as live was checked against `Sources/` before commit.

a symbol removed in this release is named here exactly once as the *before*
spelling, so a reader can search for the name the compiler rejected and land on
its replacement. a name in a *before* block is history, never a suggestion.

## 1. the `WebUI*` component twins → core controls

the design system's deprecated component declarations are gone — 47 of the 88,
counting the typed-door extensions that went with the types. the canonical
control lives in `WebUI` (or `WebUIWire`) and is styled with the design-system
modifiers `.buttonStyle(_:)`, `.controlSize(_:)`, `.toggleStyle(_:)`,
`.progressViewStyle(_:)` and the typed `SheetClass` vocabulary.

| retired (11.0) | canonical (12.0) |
|---|---|
| `WebUIButton` | `Button` + `.buttonStyle(_:)` + `.controlSize(_:)` |
| `WebUIInput` | `TextField` / `SecureField` (stateless or `Binding` door) |
| `WebUIAlert` | `Div` with the `alert` classes, or the `.alert(_:isPresented:actions:message:)` modifier |
| `WebUITabs` | `TabView` |
| `WebUIProgress` | `ProgressView` |
| `WebUIModal` | `Dialog` |
| `WebUICircularProgress` | `ProgressView` + `.progressViewStyle(.circular)` |
| `WebUINavbar` | `NavigationStack` |
| `WebUIButtonGroup` | `ControlGroup` |
| `WebUIDisclosure` | `DisclosureGroup` |
| `WebUICollapse` | `Details` with the `collapse` classes, or `DisclosureGroup` |
| `WebUIBottomSheet` | the `.sheet(isPresented:content:)` modifier |
| `WebUIDrawer` | `Drawer` |
| `WebUIPopover` | `Popover` |
| `WebUIMenu` | `MenuItem` / `Menu(items:target:onSelect:)` |
| `WebUIContextMenu` | `Menu(items:…)` inside `.contextMenu(menuItems:)` |
| `WebUISeparator` | `Divider`, or `Div` with the `divider` classes |
| `WebUISlider` | `Slider` |
| `WebUIToggle` | `Toggle` |
| `WebUIStepper` | `Stepper` |
| `WebUIField` | `LabeledContent` |
| `WebUIToggleGroup` | `Toggle` + `.toggleStyle(.button)` inside `ControlGroup` |
| `WebUIDatePicker` | `DatePicker` |
| `WebUIListView` | `List(items:selectedID:id:onSelect:)` |
| `WebUITabBar` | `TabView` + `.tabViewStyle(.windowStrip)` |
| `WebUIVirtualList` | `LazyVStack` (see §5) |

the typed-door extensions retire with their types: the `ElementID`/`DOMTarget`
convenience initializers on `WebUIButton`, `WebUIInput`, `WebUIAlert` and
`WebUIModal`, and `WebUITabs`'s fluent `onSelect(_:)`. the canonical doors take
`id: some DOMTarget` or `id: ElementID` directly (and `TabView` carries its own
`onSelect`, initializer or fluent).

a button:

```swift
// 11.0 — does not compile at 12.0
WebUIButton("Submit", appearance: .primary, size: .md)
```

```swift
// 12.0
Button("Submit", type: .button)
    .buttonStyle(.primary)
    .controlSize(.md)
```

a text input and a password field:

```swift
// 11.0 — does not compile at 12.0
WebUIInput(placeholder: "Your name", label: "Name", helpText: "As shown on your profile")
WebUIInput(placeholder: "Password", state: .error, type: .password)
```

```swift
// 12.0 — the stateless door (the value the page rendered from)
TextField("Your name", value: "Ada", id: "name")
SecureField("Password", value: "", id: "password", type: .password)

// 12.0 — the binding door
TextField("Your name", text: .constant("Ada"))
```

an alert — the panel is the caller's classes, or the presentation modifier:

```swift
// 11.0 — does not compile at 12.0
WebUIAlert(tone: .warning, message: "Disk space low")
```

```swift
// 12.0 — the panel
Div(class: ClassName("alert alert--warning")) {
    Text("Disk space low")
}

// 12.0 — the presentation modifier
Text("page").alert("Error", isPresented: .constant(true), actions: {
    Button("OK", type: .button)
}, message: {
    Text("Something broke")
})
```

tabs:

```swift
// 11.0 — does not compile at 12.0
WebUITabs(tabs: [TabItem(id: "general", label: "General")], activeTab: "general")
```

```swift
// 12.0
TabView(
    tabs: [.init(id: "general", label: "General"), .init(id: "settings", label: "Settings")],
    activeTab: "general",
    id: "demo-tabs"
)
```

progress, linear and circular:

```swift
// 11.0 — does not compile at 12.0
WebUIProgress(value: 0.75)
WebUICircularProgress(value: 0.4, label: "4 / 10")
```

```swift
// 12.0
ProgressView(value: 0.75)
ProgressView(value: 0.4, label: "4 / 10", indeterminate: false, ariaLabel: "Upload")
    .progressViewStyle(.circular)
```

a modal:

```swift
// 11.0 — does not compile at 12.0
WebUIModal(title: "Confirm") {
    Text("Are you sure?")
} footer: {
    Button("OK")
}
```

```swift
// 12.0 — the caller renders the title with the id the card names
Dialog(id: "confirm", titleID: "confirm-title") {
    Element(.h2, [.id("confirm-title")]) { Text("Confirm") }
    Text("Are you sure?")
}
```

a navbar and a button group:

```swift
// 11.0 — does not compile at 12.0
WebUINavbar(brand: "Nexus", links: [.init("Docs", href: "/docs", active: true)]) { … }
WebUIButtonGroup { … }
```

```swift
// 12.0
NavigationStack(
    brand: "Nexus",
    links: [.init("Docs", href: "/docs", active: true)],
    sticky: true
)

ControlGroup {
    Button("Day", type: .button).buttonStyle(.secondary)
    Button("Week", type: .button).buttonStyle(.secondary)
}
```

a disclosure and a routed collapse:

```swift
// 11.0 — does not compile at 12.0
WebUIDisclosure("Details", open: true, id: "details") { Text("Body") }
WebUICollapse("Header", open: true, id: "collapse") { Text("Body") }
```

```swift
// 12.0 — a native <details>/<summary>
DisclosureGroup("Details", isExpanded: true, id: "details") {
    Text("Body")
}

// 12.0 — the headless primitive with the sheet's collapse classes
Details(
    open: true,
    preserveOpen: true,
    attributes: [.class(ClassName("collapse"))],
    summary: { Text("Header") },
    content: { Text("Body") }
)
```

a bottom sheet — the presentation modifier over any view:

```swift
// 11.0 — does not compile at 12.0
WebUIBottomSheet(title: "Filters", position: .half) { … } footer: { … }
```

```swift
// 12.0
Text("page").sheet(isPresented: .constant(true)) {
    Text("Half sheet")
}
```

a drawer — the typed target is the whole spelling; `DrawerStyle` hands the
sheet's class words down:

```swift
// 11.0 — does not compile at 12.0
WebUIDrawer(title: "Menu", edge: .right, size: .md, id: "nav") { … } footer: { … }
```

```swift
// 12.0 — headless
Drawer(target: MintedDOMTarget("nav"), title: "Menu") {
    Text("Item")
}

// 12.0 — styled by the caller's vocabulary
Drawer(
    target: MintedDOMTarget("nav2"),
    style: DrawerStyle(panel: "drawer__panel", scrim: "drawer__scrim")
) {
    Text("Item")
}
```

a popover:

```swift
// 11.0 — does not compile at 12.0
WebUIPopover(title: "Options", text: "Pick one", side: .bottom) { … }
```

```swift
// 12.0
Popover(id: "menu", openSerial: 1) {
    Text("Panel")
}
```

a menu — `MenuItem` keeps the retired `WebUIMenu.Item` label order, so a
fold is a type rename plus `danger` → `destructive` and `dividerBefore` →
`separator`:

```swift
// 11.0 — does not compile at 12.0
WebUIMenu("Rename", shortcut: "⌘R", action: RowAction.rename)
WebUIMenu("Delete", danger: true, dividerBefore: true, action: RowAction.delete)
```

```swift
// 12.0
Menu(items: [
    MenuItem("Rename", shortcut: "⌘R", action: RowAction.rename),
    MenuItem("Delete", destructive: true, separator: true, action: RowAction.delete),
], target: MintedDOMTarget("row-1"), style: .menu)
```

a context menu — `Menu(items:…)` inside the modifier's panel:

```swift
// 11.0 — does not compile at 12.0
WebUIContextMenu(items: [.init("Open")], id: "card-menu")
```

```swift
// 12.0
Div { Text("Card") }.contextMenu {
    Menu(items: [MenuItem("Open", action: RowAction.rename)],
         target: MintedDOMTarget("card-menu"), style: .menu)
}
```

a separator:

```swift
// 11.0 — does not compile at 12.0
WebUISeparator(orientation: .horizontal)
```

```swift
// 12.0 — the plain rule
Divider()

// 12.0 — the labelled shape, from the sheet's divider classes
Div(class: ClassName("divider")) {
    Element(.span, [.class(ClassName("divider__label"))]) { Text("or") }
}
```

a slider, a toggle and a stepper — the stateless doors carry the form case:

```swift
// 11.0 — does not compile at 12.0
WebUISlider(40, min: 0, max: 100, showLabels: true, id: "volume")
WebUIToggle("Notify", checked: true, id: "notify")
WebUIStepper(3, id: "count")
```

```swift
// 12.0 — stateless (the value the page rendered from)
Slider(value: 40, in: 0...100, step: 5, id: "volume")
Toggle("Notify", isOn: .constant(true))
Stepper("Count", value: 3, in: 0...10, size: .md, id: "count")

// 12.0 — binding
Slider(value: .constant(40), in: 0...100, step: 5)
```

a field and a toggle group:

```swift
// 11.0 — does not compile at 12.0
WebUIField(label: "Email", controlID: "email", required: true, helper: "We never share it") { … }
WebUIToggleGroup("filters", "All", selected: true)
```

```swift
// 12.0
LabeledContent(label: "Email", controlID: "email", required: true, helper: "We never share it") {
    TextField("you@example.com", value: "", id: "email")
}

ControlGroup {
    Toggle("All", isOn: .constant(true)).toggleStyle(.button)
    Toggle("Web", isOn: .constant(false)).toggleStyle(.button)
}
```

a date picker and a list:

```swift
// 11.0 — does not compile at 12.0
WebUIDatePicker(month: "December 2026", days: [.init(1), .init(2, selected: true)], id: "cal")
WebUIListView(items: [WebUIListItem(id: "alpha", title: "Alpha")], selectedID: "alpha", id: "list")
```

```swift
// 12.0
DatePicker(month: "December 2026", days: [.init(1), .init(2, selected: true)], id: "cal")

List(
    items: [.init(id: "alpha", title: "Alpha"), .init(id: "beta", title: "Beta")],
    selectedID: "alpha",
    id: "list"
)
```

a window tab strip:

```swift
// 11.0 — does not compile at 12.0
WebUITabBar(tabs: [.init(id: "main", title: "main.swift", closable: true)], active: "main", id: "tabs")
```

```swift
// 12.0
TabView(
    tabs: [.init(id: "main", label: "main.swift", closable: true)],
    activeTab: "main",
    id: "tabs"
).tabViewStyle(.windowStrip)
```

### the nine slot conformances

`SlotBearing.swift` also lost nine conformances on the retired twins
(`WebUISlider: SizeBearing`, `WebUIButton: SizeBearing`, `WebUIAlert: ToneBearing`,
and six more). nothing is owed at a call site: the protocols
`ToneBearing`/`SizeBearing`/`ElevationBearing` survive, and every canonical
control that carries a slot names it in its own initializer (`tone:`,
`size:`). a generic constraint written over a twin's conformance must move to
the canonical control or to the caller's own wrapper — the twin is gone.

## 2. legacy string style modifiers → typed tokens, `.frame`, `Style`

26 modifiers left `WebUI.Modifiers.swift`. every one took a css string (or a
bare `Int`), which is exactly the surface the typed token vocabulary replaced:
a colour is a `ColorToken`, a spacing step is a `SpaceToken`, a radius is a
`RadiusToken`, a size is a `CSSLength`, and a whole rule is a `Style`.

| retired (11.0) | canonical (12.0) |
|---|---|
| `.backgroundColor(_ color: String)` | `.background(_ token: ColorToken)` |
| `.backgroundColor(_ token: ColorToken)` | `.background(_ token: ColorToken)` |
| `.foregroundColor(_ color: String)` | `.foregroundStyle(_ token: ColorToken)` |
| `.foregroundColor(_ token: ColorToken)` | `.foregroundStyle(_ token: ColorToken)` |
| `.font(size: Int, weight: String)` | `.font(_ style: TextStyle)` + `.fontWeight(_:)` |
| `.font(size: Int, weight: FontWeight)` | `.font(_ style: TextStyle)` + `.fontWeight(_:)` |
| `.padding(_ all: Int)` | `.padding(_ token: SpaceToken)` |
| `.padding(horizontal: Int, vertical: Int)` | `.padding(.horizontal, _:)` / `.padding(.vertical, _:)` |
| `.margin(_ all: Int)` / `.margin(_ space: SpaceToken)` | the stack's `spacing:` or `.padding(_:)` |
| `.margin(_ edge: Edge, _ space: SpaceToken)` | the stack's `spacing:` |
| `.margin(horizontal:vertical:)` / `.margin(_ axis: SpacingAxis, _:)` | the stack's `spacing:` |
| `.maxWidth(_ width: String)` / `.maxWidth(_ length: CSSLength)` | `.frame(maxWidth: CSSLength)` |
| `.minWidth(_ width: String)` / `.minWidth(_ length: CSSLength)` | `.frame(minWidth: CSSLength)` |
| `.minHeight(_ height: String)` / `.minHeight(_ length: CSSLength)` | `.frame(minHeight: CSSLength)` |
| `.display(_ display: String)` | a layout container: `VStack`, `HStack`, `Grid` |
| `.flex(_ flex: String)` | `.frame(...)` or `Spacer` |
| `.style(_ property: String, _ value: String)` | the typed style doors: `.styled(_:)`, `.frame`, `.background`, … |
| `.border(_ border: String)` | `.border(_ token: ColorToken, width: Int = 1)` |
| `.cornerRadius(_ radius: String)` | `.cornerRadius(_ token: RadiusToken)` |
| `.classes(_ names: ClassName?…)` | the style modifiers; a one-off token goes on `Element`/`Div`'s `class:` |
| `.addClass(_ name: ClassName, when:)` | the style modifiers; a conditional token is spelled at the call site |

```swift
// 11.0 — does not compile at 12.0
Text("Title").font(size: 32, weight: "bold")
Text("Muted").foregroundColor("#5b6b81")
Text("Boxed").backgroundColor("var(--color-bg-raised)")
Text("Padded").padding(16)
Text("Bordered").border("1px solid var(--color-border)")
Text("Rounded").cornerRadius("6px")
Text("Wide").maxWidth("100%")
Text("Row").display("flex")
```

```swift
// 12.0
Text("Title").font(.title)
Text("Muted").foregroundStyle(.textMuted)
Text("Boxed").background(.backgroundRaised)
Text("Padded").padding(.four)
Text("Bordered").border(.border, width: 1)
Text("Rounded").cornerRadius(.md)
Text("Wide").frame(maxWidth: .percent(100))
Text("Styled").styled(Style([.padding(.four)]))
```

`Style` and `StyleDecl` (in `WebUIWire`) are the replacement for a whole
hand-written declaration list: `StyleDecl` carries the typed factories
(`.background(_:)`, `.padding(_:)`, `.border(_:color:)`, `.cornerRadius(_:)`),
and `.styled(_:)` folds the rule onto the element as a harvested class.

## 3. `UnsafeMarkup` document bodies → `@ViewBuilder`

the two `init(title:body: UnsafeMarkup, …)` doors are gone from `HTMLDocument`
and `WebUIDocument`. the body is a `@ViewBuilder` closure, rendered through the
same arena as every other view — so a document's body is a node, not a string
that skipped the element layer.

```swift
// 11.0 — does not compile at 12.0
let page = WebUIDocument(
    title: "My App",
    body: VStack { Text("Hello") }.markup
)
```

```swift
// 12.0
let page = WebUIDocument(title: "My App") {
    VStack {
        Text("Hello")
    }
}
```

the same door exists on `HTMLDocument`:

```swift
let sheet = HTMLDocument(title: "My App") {
    VStack {
        Text("Hello")
    }
}
```

`WebUIDocument.body` is still the `UnsafeMarkup` materializer (the property,
not the initializer) — a caller that genuinely holds pre-rendered bytes wraps
them in `Raw(_:)` inside the builder.

## 4. `Switch` → `Toggle`

`Sources/WebUI/Switch.swift` is deleted. `Toggle` is the sole switch: the
headless initializer carries the same slots `Switch` did (`id:`, `isOn:`,
`value:`, `ariaLabel:`, `disabled:`, `labelClass:`, `trackClass:`,
`knobClass:`, `onChange:`) plus the input-class and caption doors, and
`.toggleStyle(.switch)` selects the sliding shape.

```swift
// 11.0 — does not compile at 12.0
Switch(id: "notify", isOn: true, ariaLabel: "Notify", onChange: { on in … })
```

```swift
// 12.0
Toggle(id: "notify", isOn: true, ariaLabel: "Notify")
    .toggleStyle(.switch)
```

the checkbox and pressed-button shapes are the same type with a different
style: `.toggleStyle(.checkbox)` (the default) and `.toggleStyle(.button)`.

## 5. `WebUIVirtualList` → `LazyVStack` / `VirtualViewport`

the component's file is deleted. the geometry it computed is
`VirtualViewport` (in `WebUIWire`) — the 1d/2d window arithmetic, the capped
scroll sizer and the layer transform — and the shipped non-virtualized list is
`LazyVStack`. the client's recycle binder still reads the `data-virtual-*`
attributes (`Documentation/BEHAVIOUR.md`), so a host that keeps a windowed
list emits them from its own markup and derives the window from
`VirtualViewport`.

```swift
// 11.0 — does not compile at 12.0
WebUIVirtualList(itemCount: 1_000_000, itemHeight: 28) { i in
    Text("row \(i)")
}
```

```swift
// 12.0 — the non-virtualized door
LazyVStack {
    ForEach(0..<100) { i in
        Text("row \(i)")
    }
}

// 12.0 — the geometry a windowed host renders from
let viewport = VirtualViewport(itemHeight: 28)
let window = viewport.window(offset: 0, extent: 480, count: 1_000_000)
let rows = window.range
```

## 6. `ElementBuilder` → `ViewBuilder`

`ElementBuilder` was a deprecated typealias for `ViewBuilder`; both the alias
and the old spelling are gone. the attribute is the same result builder, so the
migration is a mechanical rename — and a call site rarely names it at all,
because the attribute lives on the parameter.

```swift
// 11.0 — does not compile at 12.0
@ElementBuilder func rows() -> ViewNode {
    Text("row")
}
```

```swift
// 12.0
@ViewBuilder func rows() -> ViewNode {
    Text("row")
}
```

the builder itself is `@resultBuilder public enum ViewBuilder` in
`Sources/WebUIWire/ElementBuilder.swift` (the file kept its name; only the
alias left). a declaration that spelled the attribute by hand renames with it:
`@ElementBuilder content: () -> ViewNode` becomes `@ViewBuilder content: () -> ViewNode`.

## 7. the string doors → typed doors

12.0 closes the last places a string could name an element, a field, a region,
a drag board, a form scope or an extension.

### 7.1 the drag/drop string doors

`Sources/WebUIWire/DragDrop.swift`'s 6 string initializers

`DragSource(group: String)`, `DragSource.attribute`'s string door,
`DropTarget(group: String)`, its attribute door, `DropOrderInput(inputID: String)`
and its attribute door are gone. a board is a `DragGroup` (an enum case or
`DragGroupName`), so the group name is minted once and two boards cannot accept
each other's cards; the order input is named by its `DOMTarget` or `ElementID`.

```swift
// 11.0 — does not compile at 12.0
let source = DragSource(group: "todo")
let target = DropTarget(group: "todo")
let order = DropOrderInput(inputID: "board-order")
```

```swift
// 12.0
enum Board: String, DragGroup {
    case todo
}

let source = DragSource(group: Board.todo)
let target = DropTarget(group: Board.todo)
let order = DropOrderInput(target: MintedDOMTarget("board-order"))
```

### 7.2 `DOMTarget` — the raw-value token bridge

the `RawRepresentable` extension that derived `token` from a string raw value
is gone. the three typed doors replace it: a `@IDScope` enum, a
`MintedDOMTarget`, or an `ElementID`.

```swift
// 11.0 — does not compile at 12.0
enum Panel: String, DOMTarget {
    case settings = "panel-settings"
}
```

```swift
// 12.0 — one declaration, and the macro emits the token + conformance
@IDScope
enum Panel {
    case settings
    case profile
}

// or an ad-hoc target that is not an enum case
let minted = MintedDOMTarget("panel-settings")
let local = ElementID()
```

### 7.3 `FieldID` and `RegionID` — the literal witnesses

`FieldID.init(stringLiteral:)` and `RegionID.init(stringLiteral:)` (and the
`ExpressibleByStringLiteral` conformance that went with each) are gone. a
`FieldID` is spelled with its initializer; a `RegionID` takes a token, a
`DOMTarget`, or an explicit `rawValue:` when a caller truly holds a legacy
string.

```swift
// 11.0 — does not compile at 12.0
let field: FieldID = "cat-name"
let region: RegionID = "panel"
```

```swift
// 12.0
let field = FieldID("cat-name")
let region = RegionID(rawValue: "panel")            // a legacy string
let typedRegion = RegionID(MintedDOMTarget("panel")) // the typed door
```

### 7.4 `Label` — the string `for:` target

`Label(_:for: String?, class:)` is gone. `for:` takes a `DOMTarget`, an
`ElementID`, or a `FormField` — and a label with **no** target now has its own
door, `Label(_:class:)`, so `<label>text</label>` did not become unreachable
with the string initializer.

```swift
// 11.0 — does not compile at 12.0
Label("Name", for: "name-input")
```

```swift
// 12.0
Label("Name", for: MintedDOMTarget("name-input"))
Label("Caption")                              // no target, no class
Label("Caption", class: ClassName("muted"))   // no target, a class
```

`Label("Caption")` is the one call spelling that survives unchanged: it used to
resolve to the retired initializer's defaulted `for: nil`, and resolves today to
`Label(_:class:)`. only a call that *passed* a string target breaks.

### 7.5 `CSRFProtection` — the string form id

`CSRFProtection.token(for: String, secret:)` is gone. minting names the form by
its `CSRFScope`, so a raw id cannot drift from the scope a token is accepted
by; `validate(_:for:secret:)` has both the scope door and the surviving string
door (verification of an already-minted token is a different question).

```swift
// 11.0 — does not compile at 12.0
let token = try CSRFProtection.token(for: "login", secret: secret)
```

```swift
// 12.0
enum LoginForm: String, CSRFScope {
    case login
}

let token = try CSRFProtection.token(for: LoginForm.login, secret: secret)
let ok = CSRFProtection.validate(token, for: LoginForm.login, secret: secret)
```

### 7.6 `PageScope` — the string stylesheet scope

`DesignSystemAssets.stylesheetURL(for scope: String)` is gone. the scope is the
generated `PageScope` value, so a scope the build did not produce is a compile
error rather than a silent fallback to the full sheet.

```swift
// 11.0 — does not compile at 12.0
let url = DesignSystemAssets.stylesheetURL(for: "blocks-index")
```

```swift
// 12.0
let url = DesignSystemAssets.stylesheetURL(for: PageScope.blocksIndex)
```

### 7.7 `ExtensionManifest` — the raw-string id

`ExtensionManifest.init?(id: String, …)` is gone; the identity is an
`ExtensionID`, the same type the manifest reports back.

```swift
// 11.0 — does not compile at 12.0
let manifest = ExtensionManifest(
    id: "hello",
    title: "Hello",
    source: "/ext/hello.html",
    capabilities: [.readDocument]
)
```

```swift
// 12.0
let manifest = ExtensionManifest(
    extensionID: ExtensionID("hello"),
    title: "Hello",
    source: "/ext/hello.html",
    capabilities: [.readDocument]
)
```

## 8. the `@StyledElement` family

four declarations left `StructuredElement.swift`: `ClassAxis`, `@Axis`,
`@Part` and `@StyledElement`, plus the compiler plugin that implemented the
last three. the **`StyledElement` protocol survives** — it is the type a
hand-written structured element still conforms to — but the macro that
generated one is gone: a component is `Element`/`Div` with the typed class
surface, or a hand-written `View`.

```swift
// 11.0 — does not compile at 12.0
@StyledElement(.div, class: "card")
struct Card {
    @Part(.h3, class: "card__title") var title: String
    @Axis var tone: Tone
}
```

```swift
// 12.0
struct Card: View {
    var title: String
    var tone: Tone

    var body: some View {
        Element(.div, [.sheetClass(SheetClass.card)]) {
            Element(.h3, [.sheetClass(SheetClass.cardTitle)]) { Text(title) }
            Element(.span, [.class(ClassName("card--\(tone.rawValue)"))]) { EmptyView() }
        }
    }
}
```

`ClassAxis` — a protocol that only named a scoped class axis — is replaced by
`CSSClass` directly:

```swift
// 11.0 — does not compile at 12.0
enum LocalClass: String, ClassAxis { case demo }
```

```swift
// 12.0
enum LocalClass: String, CSSClass { case demo }
```

## 9. what replaced what: the doors that landed first

the retirement was preceded by the doors that make it survivable. this section
is the inverse index — the new spelling a folding call site moves *to*, with
the API each one carries.

### `Drawer` and `DrawerStyle`

`Drawer(target:title:class:style:onDismiss:content:footer:)` is the headless
drawer surface: the `dialog` role, the aria contract, the engine's dismiss and
toggle markers, and the header/content/footer blocks. it is zero-css on its
own; `DrawerStyle` names the seven class slots a sheet supplies (`panel`,
`header`, `title`, `close`, `content`, `footer`, `scrim`), and `.plain` (the
default) emits no class at all.

```swift
Drawer(target: MintedDOMTarget("nav"), title: "Menu", style: .plain) {
    Text("Item")
}
```

### `MenuItem` and `Menu(items:target:onSelect:)` (+ `MenuStyle`)

the data-driven menu door renders the same chrome the retired `WebUIMenu` did:
`MenuItem` carries the label, action, glyph/initials, shortcut, hint,
destructive/separator marks, sections and nested rows; `Menu(items:…)` renders
them, and `MenuStyle.menu` is the sheet's class vocabulary (`.plain` emits
none). the initializer labels keep the retired item's order, so a fold is a
rename.

```swift
Menu(items: [
    MenuItem("Rename", shortcut: "⌘R", action: RowAction.rename),
    MenuItem("Delete", destructive: true, separator: true, action: RowAction.delete),
], target: MintedDOMTarget("row-1"), style: .menu)
```

### stateless `TextField` / `SecureField` / `Slider`

each field type has three doors: a `Binding` door, a stateless string door
(the value the page rendered from, an optional id, the caller's `control`), and
a stateless `DOMTarget` door. `SecureField` defaults to `type: .password`.

```swift
TextField("Your name", value: "Ada", id: "name")
SecureField("Password", value: "", id: "password", type: .password)
Slider(value: 40, in: 0...100, step: 5, id: "volume")
```

### `Toggle.toggleStyle(.button)`

the pressed-button shape, with the sheet's chip vocabulary supplied by the
design system — `ControlGroup { Toggle(…).toggleStyle(.button) }` renders the
chips the retired `WebUIToggleGroup` drew.

```swift
ControlGroup {
    Toggle("All", isOn: .constant(true)).toggleStyle(.button)
    Toggle("Web", isOn: .constant(false)).toggleStyle(.button)
}
```

### `TabView.Tab.closable` and `TabViewStyle.windowStrip`

`TabView.Tab(id:label:closable:)` carries the close affordance, and
`.tabViewStyle(.windowStrip)` selects the window-chrome strip — the bytes the
retired `WebUITabBar` rendered. the content surface is the default and renders
the retired `WebUITabs` bytes.

```swift
TabView(
    tabs: [.init(id: "main", label: "main.swift", closable: true)],
    activeTab: "main",
    id: "tabs"
).tabViewStyle(.windowStrip)
```

### `Label(_:class:)`

the no-target label door (§7.4), added so deleting the string-target
initializer did not delete the bare `<label>` shape.

### `SheetClassText` (`WebUIWire`)

a `SheetClassToken` that carries a raw class string, for a type below
`WebUIDesignSystem` that must emit a sheet class it cannot name from the
generated `SheetClass` catalog (the core `Drawer` and `Menu` use it to hand a
`DrawerStyle`/`MenuStyle` slot through `.sheetClass`).

```swift
Element(.span, [.sheetClass(SheetClassText("modal__close"))]) {
    Text("×")
}
```

## 10. known debt: four orphan css classes

`button--md`, `input-wrapper`, `input__help` and `modal` are still declared by
`designer/assets/design-system.css` but **no rendered page emits them**: they
were the last classes of the emitters that retired here (the `WebUIInput` help
line, the `WebUIButton` `md` step, and the `WebUIModal` panel — `modal` is still
reachable from the `.sheet` modifier's overlay, but no shipped page renders
one). per the retirement procedure the css rules **stay in scope for a later
pruning pass** rather than being deleted in the same release — a sheet rule may
be a host's extension point, and a class deleted in the same commit as its
emitter has no window in which anyone can see it leave.
`Tests/WebUITests/orphan-class-baseline.txt` records all four (the ratchet fails
if the orphan list grows, and the tightness test fails if it rots), so the debt
is visible and bounded rather than silent. the pruning pass that removes them
updates the baseline in the same commit.

## 11. how this guide was verified

- every **after** block was compiled. the blocks were collected into scratch
  files and typechecked against this tree with the built modules
  (`swiftc -typecheck -I .build/debug …`, with the macro plugin loaded for the
  `@IDScope` door); the run is clean. a spelling that did not typecheck was
  changed until it did — the guide shows what compiles, not what reads well.
- every **before** block was checked against the pre-retirement tree: each
  declaration was read from the parent of the commit that deleted it
  (`4d99f80^`, `47882b3^`, `154495d^`), so a before block is the spelling the
  compiler actually rejected, not a plausible paraphrase.
- every backticked symbol named as live was grepped in `Sources/` (or in the
  generated pin list, for a build-time symbol such as `PageScope`). the counts
  in the table at the top are the measured ones, not the plan's.
