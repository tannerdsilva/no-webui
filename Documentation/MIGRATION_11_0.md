# Migrating from 10.x to 11.0

11.0 is the identity release. every string that named something — a dom id, a
label reference, an island grant, a room, a session, an upload, a client storage
key, a drag board, a page scope — becomes a typed value whose rendered spelling
is derived, not chosen. the same release closes the `StyleDecl` factory set,
gives the canvas the dom's colour vocabulary, de-collides four type names that
had begun to shadow each other across modules, and makes a fragment re-render
land in the same identity scope the page rendered under.

most of it is additive: a 10.x page compiles and its served bytes do not move
until it takes a new door. the two exceptions are the dom-target id spelling — the
prefix *and* the digits moved, `id-h7xtx83y` became `i-2osqbuby` (§2.3) — and the
`@IDScope` limit (§3.3); read those before adopting the macros.

this guide is the consumer contract. the framework's own measured evidence is in
`Documentation/ARCHITECTURE.md` and `Documentation/DESIGN_SYSTEM.md`; the 10.0
compile-time surface it builds on is `Documentation/MIGRATION_10_0.md`.

## 1. the short version

| area | 10.x | 11.0 |
|---|---|---|
| a dom target's identity | `idToken: String` (`id-` + 8 base36 of the whole hash) | `token: IDToken` plus `idToken` (`i-` + 8 base36 of the low 41 bits), §2.2 — both halves of the spelling move, §2.3 |
| a label/control pair id | a `FieldID` string spelled twice | one `ElementID()`, `.elementID(_:)` and `.for(_:)`, §2.1 |
| an id an enum case names | a `String` raw value on a `DOMTarget` | `@IDScope` over the cases, or the same raw value, §3 |
| an in-page anchor | `AnchorTarget("slug")` only | `AnchorScope` + `@AnchorScope`; `AnchorTarget` conforms, §2.4 |
| a form field's id | `name=` also served as `id=` | `name=` is the readable `wireName`, `id=`/`for=` are the minted token, §5.1 |
| an internal field | `name: "…"` visible in the markup | `FormField<Value>.obfuscated(_:)`, §5.2 |
| a gate selector | a readable id, or a substring of one | `testHook(_:)` / `TestHook` beside the opaque id, §5.4 |
| a file upload's field | `MultipartForm.file("avatar")` | the typed subscript `form[field]` as well, §5.5 |
| a canvas colour | a hardcoded light-only `RGBA8` | `SurfacePalette(appearance:)`, `ColorToken.rgba(for:)`, §6 |
| a declaration a style needs | `StyleDecl.raw(_:_:)` or inline css | 15 more typed factories; 64 in total, §7 |
| `WebUIInput`, `TextAlignment`, `Emphasis` | those names | `WebUIHostInput`, `CanvasTextAlignment`, `ToneEmphasis`; `AnchorTarget` → `SelectionAnchor`, §8 |
| a table/tab/tree/menu id | `String` | a `Hashable & Sendable` generic, §9 |
| a fragment re-render's ids | re-minted from the fragment's own root | seeded at the element's token, §10.2 |
| an island's event identity | a constant, or a per-mount counter | `IslandHandle.componentID(region:)`, §11 |

no new import is needed for the wire vocabulary: `WebUI` re-exports `WebUIWire`,
so `IDToken`, `ElementID`, `DOMTarget`, `AnchorScope`, `AnchorTarget`,
`FormField`, `TestHook`, `SurfacePalette`, `IslandHandle`, `RoomID`, `RoomScope`,
`StorageKey` and `DragGroup` are named by `import WebUI` alone. the exceptions
are the server-side identities (`SubjectID` in `WebUIAuth`; `UploadSessionID`,
`ExtensionID`, `SSEEventID` in `WebUIServer`), the generated `PageScope` in
`WebUIDesignSystem`, and `CSRFScope` in `WebUI`.

## 2. identity: one 8-byte token

### 2.1 `IDToken` and `ElementID`

`IDToken` is the whole identity vocabulary in one word: a `UInt64` that *is* an
fnv-1a digest, with no storage beyond the hash and no spelling beyond `domID`.

```swift
public struct IDToken: Sendable, Hashable {
    public let hash: UInt64
    package init(rawHash: UInt64)                 // the arena's and the macro's door
    public func child(_ salt: UInt64) -> IDToken
    public func child(_ slot: Int) -> IDToken
    public func child(_ label: StaticString) -> IDToken
    public var domID: String                       // "i-" + 8 base36 digits
}
```

a child is derived by folding the parent's hash with a salt, a loop slot or a
static label, which is why no process-wide counter appears anywhere in the
vocabulary: a tree's identities are distinct because the tree folded them, not
because a global integer handed them out.

`ElementID` is the second half, and the distinction is load-bearing:

- **`DOMTarget`** is a *page-wide* identity: the id a fragment patch replaces, an
  aria attribute points at, a `#fragment` scrolls to.
- **`ElementID`** is a *local pair* identity: a label and the control it names, an
  overlay and its title. it is minted from the declaration site's `#fileID`,
  `#line` and `#column`, so a component rendered twice mints two ids and the pair
  inside each render still agrees with itself.

```swift
public struct ElementID: Sendable, Hashable {
    public let token: IDToken
    public init(file: StaticString = #fileID, line: UInt = #line, column: UInt = #column)
    public var domID: String
}
```

the doors:

```swift
LabeledField("Email") { field in
    Input(type: .email).elementID(field)
}
```

`.elementID(_:)` is on `View` and on `ViewNode`. the bag spelling is
`.id(ElementID())` — resolved through `ElementAttribute.scopedID`. a `for=`
reference is `.for(_:)`: `ElementAttribute.for(_ local: ElementID)` and
`ElementAttribute.for(_ target: some DOMTarget)`, plus
`ElementAttribute.for(_ field: FormField<Value>)`.

### 2.2 `DOMTarget` is now a token

`DOMTarget` used to be a string. it is now the 8-byte value plus the spelling
derived from it:

```swift
public protocol DOMTarget: Sendable, Hashable {
    var token: IDToken { get }
    var idToken: String { get }        // default: token.domID
}
```

the `idToken` requirement exists so a generic `some DOMTarget` dispatches to the
conforming type's *own* spelling: `AnchorTarget` renders its readable slug,
every other conformer inherits `token.domID`. a `String`-raw enum still gets a
witness for free — the `RawRepresentable` extension mints `token` from the raw
value — so a 10.x declaration keeps compiling:

```swift
enum PageRegion: String, DOMTarget {
    case panel = "panel"
}
```

`MintedDOMTarget(_:)` is unchanged: a target minted from a non-enum seed (a
route segment, a key read from data), hashed and never rendered.

### 2.3 the bytes moved: `i-`, not `id-`

**this is the one id spelling that changed, and it changed completely.** a 10.0
`DOMTarget` spelled its id as eight base36 digits of the *whole* 64-bit hash,
prefixed `id-`. 11.0 spells `IDToken.domID` as the low **41 bits** of the same
hash, prefixed `i-` — one spelling for every typed token, the same `writeBase36`
the style class (`w-…`) and the custom property (`--v-…`) already used. so both
halves move: `enum PageRegion: String, DOMTarget { case panel }` rendered
`id-h7xtx83y` at 10.0 and renders `i-2osqbuby` at 11.0.

the hash input did not change — fnv-1a over the seed's utf8 bytes, closed by the
`0xff` terminator — and neither did `StyleToken`'s class spelling. re-pin every
selector, snapshot and expected byte that names a dom target's id, and expect a
different suffix rather than a renamed prefix.

`writeBytes(into:)` and `appendIDBytes(to:scratch:)` are the zero-allocation
emitters the render walk uses, so a page with U identities allocates no class or
id strings per element.

### 2.4 `AnchorScope` and the readable fragment

a dom target's id is deliberately opaque, so a `#fragment` a human types is a
separate opt-in:

```swift
public protocol AnchorScope: Sendable, Hashable {
    var fragmentSlug: String { get }    // without the leading "#"
}
```

`AnchorTarget` conforms to both protocols, which is exactly its job:

```swift
public struct AnchorTarget: DOMTarget, AnchorScope {
    public init(_ fragmentSlug: String)
    public let fragmentSlug: String
    public var idToken: String { fragmentSlug }   // the slug, verbatim
    public var token: IDToken                     // minted under an anchor-only salt
}
```

the anchor token is domain-separated from a minted target's token, so an anchor
`#faq` and a target seeded `"faq"` never share a hash even though they share a
spelling intent.

`AnchorTarget` is also the one place two unrelated ideas meet by name: the
**link fragment** target lives in `WebUIWire`, and the **text-selection** anchor
in `WebUIWorkspaces` is `SelectionAnchor` (§8). they are different types in
different modules and never meet in one scope — but the 10.x `AnchorTarget` in
`WebUIWorkspaces` is the one that was renamed, so a call site that meant the
selection anchor now says `SelectionAnchor`.

the door takes the protocol, not the concrete type, so a hand-written scope works
beside the generated one:

```swift
Div { … }.anchor(AnchorTarget("faq"))     // or any `some AnchorScope`
```

## 3. the two identity macros

### 3.1 `@IDScope`

a plain enum becomes a compile-time dom-id scope. the author writes the cases;
the macro writes the witness and the conformance:

```swift
@IDScope
public enum PageRegion {
    case hero
    case footer
}
```

every case folds to a 64-bit fnv-1a constant over `"<lexicalTypeChain>.<caseName>"`,
so `token` is one `switch` of inline `IDToken(rawHash: 0x…)` arms: no string, no
reflection, no allocation on the host or in an embedded island. two enums that
both declare `case panel` mint different tokens because the type chain is part of
the seed. no `default` arm is emitted, so a case added later is a compile error
in the expansion rather than a silently shared identity.

the macro is declared in `WebUIWire` (`IDScopeMacro.swift`) for the same reason
`@IslandPayload` is: an island imports the shared layer only, and a macro
declared in the host design-system module would be unreachable from exactly the
code that needs it. the implementation is
`WebUIDesignSystemMacros.IDScopeMacro` — a member role that emits `token` and an
extension role that attaches `DOMTarget`. the host writes neither.

### 3.2 `@AnchorScope`

the readable sibling, and the only opt-in for a human-typed fragment:

```swift
@AnchorScope
public enum Section {
    case typography
    case dataNav          // "data-nav"
}
```

the member role emits `fragmentSlug`, one arm per case, mapping camelCase to
kebab-case (`dataNav` → `"data-nav"`) unless the case declares an explicit
`String` raw value, which is rendered verbatim. an invalid raw value is a
`Diagnostic`, not a `fatalError` — a macro never traps.

### 3.3 the limit that matters: the package-only init

**`@IDScope` is public, but its expansion only compiles inside this package.**

the member role emits `IDToken(rawHash: 0x…)` for each case, and
`IDToken.init(rawHash:)` is `package`-scoped on purpose (§2.1): a structural
token is derived by the arena or spelled by a compile-time macro, never chosen by
a call site. `package` access reaches every target of *this* package and nothing
downstream, so a consumer package that writes `@IDScope` on its own enum gets

```
initializer 'init(rawHash:)' is inaccessible due to 'package' protection
```

at the expansion, not at the attribute. there is no flag that widens it and no
`public` twin of the init; making one public would hand every caller the ability
to choose an identity, which is the thing the vocabulary exists to prevent.

what a consumer does instead, today:

```swift
// in a downstream package — the raw-value door, not the macro
public enum PageRegion: String, DOMTarget {
    case hero = "hero"
    case footer = "footer"
}
```

that mints the same `i-<8 base36>` spelling from the same hasher; it only loses
the compile-time constant and the exhaustive-switch guarantee the macro emits.

`@AnchorScope` carries **no** such limit: its expansion is a `switch` of string
literals and a protocol conformance, so a downstream package can apply it.

## 4. the rest of the identifier roster

the 10.x surface typed the ids the render path names. 11.0 types the ones the
*seam* names — the grant, the room, the subject, the session, the upload, the
extension, the event, the client's own storage. every one is a value, and every
one keeps its wire form, so adopting a type never moves a byte.

| type | module | member | minted? | what it names |
|---|---|---|---|---|
| `IslandHandle` | `WebUIWire` | `name`, `assetURL`, `capabilities`, `resizes`, `isGrantable` | `assetURL` defaults to `/__assets/webui-<name>.wasm` | one capability island's identity, §11 |
| `RoomID` | `WebUIWire` | `rawValue`, `isEmpty`; `init(_:)`, `init(namespace:name:)` | no — opaque, `"canva"` or `"canva:main"` | one collaboration room's scope |
| `RoomScope` | `WebUIWire` | `static var namespace: String`, `var roomName: String`, `roomID` | `roomID` is `<namespace>:<name>` | the compile-time room vocabulary a workspace conforms to |
| `SubjectID` | `WebUIAuth` | `rawValue`; `init(_:)` | no — the backend's own spelling | one authenticated principal |
| `UploadSessionID` | `WebUIServer` | `value`; `init(_:)` | no — 16 random bytes, hex, unguessable by construction | one resumable upload session |
| `ExtensionID` | `WebUIServer` | `value`; `init(_:)` | no — a validated slug, `[a-z0-9][a-z0-9._-]{0,63}` | one page's extension manifest |
| `SSEEventID` | `WebUIServer` | `value`; `init(_:)` | no — the `id:` line verbatim | one server-sent event, echoed as `Last-Event-ID` |
| `CSRFScope` | `WebUI` | `scopeName`; raw-value default | no — `scopeName` *is* the wire identity | the form action a csrf token is bound to |
| `StorageKey` | `WebUIWire` | `storageName`; `StorageKeyName` concrete | yes — `sk-` + 8 base36 | a name a client stores local state under |
| `DragGroup` | `WebUIWire` | `groupName`; `DragGroupName` concrete | yes — `dg-` + 8 base36 | the board a draggable element belongs to |
| `PageScope` | `WebUIDesignSystem` | `name`; one static member per shipped page | generated from `designer/assets/page-scopes.txt` | which sheet shard a page links |

three of these deserve a note:

- **`RoomScope` is the namespace, `RoomID` is the value.** a workspace names its
  rooms once —
  `enum CanvaRoom: RoomScope { static let namespace = "canva"; case main; var roomName: String { "main" } }`
  — and every door that takes a `RoomID` accepts `CanvaRoom.main.roomID`. two
  workspaces that both keep a `main` room cannot collide, because the namespace is
  part of the spelling.
- **`StorageKey` and `DragGroup` share one mint.** `Base36Mint.name(seed:prefix:)`
  is one fold with two prefixes, and it is idempotent: an already-minted name is
  returned unchanged, so a key that round-trips through its own spelling does not
  mint twice. that is what lets a page and an embedded island derive the same
  `sk-…` or `dg-…` from the same seed without a handshake — and neither the
  server nor a second surface can silently pick the same key for a different
  meaning.
- **`CSRFScope` deliberately does not conform `String`.** the `token(for: String, …)`
  and `validate(_:for: String, …)` doors stay for a caller that has not moved, but
  a raw string is never silently accepted where a typed scope was meant. adopting
  a scope does not move a byte: a token minted for `.login` carries the payload
  `"login"` carries, and each door accepts the other's token.

## 5. forms: the hybrid field

### 5.1 `FormField` mints a token as well as a name

a `FormField` now carries **two** identities, and the split is the design:

```swift
public struct FormField<Value: FormFieldValue>: Sendable, Hashable, DOMTarget {
    public let wireName: String          // the readable `name=` the browser posts
    public let token: IDToken            // the obfuscated `id=` / `for=` pair
    public init(_ name: StaticString, file: StaticString = #fileID, line: UInt = #line)
    public init(wireName: String, file: StaticString = #fileID, line: UInt = #line)
    public var inputKind: InputKind
    public func decode(_ raw: String) -> Value?
    public func decode(_ values: FormValues) -> Value?
}
```

`name=` stays readable because it is the one spelling a password manager and a
browser's autofill heuristics read. `id=` / `for=` are the token, folded from
`(#fileID, #line, wireName)` under the form-field domain salt. two forms that both
declare `"email"` in different files therefore render distinct dom ids and post
the same `name="email"` — a duplicate-id defect and an autofill regression are no
longer the same trade.

`Label(_:for:)` and `Input(field:)` name the same declaration, so the pair cannot
disagree; `FormField.decode(_:)` and the `FormValues[field]` subscript
(`WebUIServer`) run the same decode.

### 5.2 `.obfuscated`

a field the framework itself composes has no autofill heuristic to serve and no
reason to expose its meaning in the markup. the wire name is obfuscated too:

```swift
public static func obfuscated(
    _ key: StaticString,
    file: StaticString = #fileID,
    line: UInt = #line
) -> FormField<Value>
```

the readable `key` never reaches the wire: `wireName` becomes `f-` plus eight
base36 digits folded from `(key, file, line)`. the dom-id token folds the same
`(file, line)` and that obfuscated wire name under the same form-field salt, so
`id`, `for` and `name` are all three deterministic and all three unreadable.

this is a **static factory, not a view modifier** — there is no `.obfuscated` on
`View`. adopt it at the declaration:

```swift
enum SessionField {
    static let patchKey = FormField<String>.obfuscated("patch-key")
}
```

### 5.3 `LabeledField`

the pair, minted once, so the caller spells no id at all:

```swift
public struct LabeledField: ArenaBackedView {
    public init(
        _ label: String,
        labelClass: ClassName? = nil,
        file: StaticString = #fileID,
        line: UInt = #line,
        column: UInt = #column,
        @ViewBuilder content: (ElementID) -> ViewNode
    )

    public init<Value: FormFieldValue>(
        _ label: String,
        field: FormField<Value>,
        labelClass: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    )
}
```

the first initializer mints one `ElementID` and hands it to `content`; the second
takes the field's own declaration-site identity, so `LabeledField(_:field:)` and
`Input(field)` write the same id without either naming it.

### 5.4 `TestHook`

an opaque id has one intentional exception. a gate needs a selector that does not
move when the token does, so an element a smoke or browser gate must address
carries `data-testid` beside its id:

```swift
public protocol TestHook: Sendable, Hashable {
    var testID: String { get }
}

extension TestHook where Self: RawRepresentable, RawValue == String {
    public var testID: String { rawValue }
}
```

a string raw-value enum is its own hook. the doors are `TestHook.testID`,
`ElementAttribute.testHook(_ hook: some TestHook)` and `.testHook(_:)` on `View`
and `ViewNode`. the id beside it stays opaque — the hook is a *second* attribute,
never a readable id.

### 5.5 the multipart door landed

`MultipartForm[FormField<UploadedFile>]` was deferred at 10.0 and is spellable
now:

```swift
public subscript(_ field: FormField<UploadedFile>) -> MultipartPart?
public func files(_ field: FormField<UploadedFile>) -> [MultipartPart]
```

it works because `UploadedFile` conforms to `FormFieldValue` (its posted text is
the chosen file's name). the string doors `MultipartForm.file(_:)` and `.files(_:)`
stay and are what the typed subscript forwards to, so nothing moved on the wire.

```swift
func upload(_ form: MultipartForm) {
    guard let avatar = form[ProfileField.avatar] else { return }
    _ = avatar.filename
}
```

## 6. the surface palette

10.x had two colour vocabularies: the sheet's `--color-*` properties, which the
dom read, and a hardcoded light-only `RGBA8` literal per canvas renderer. a dark
page therefore drew a light canvas. 11.0 resolves the *same* `ColorToken` cases
the dom styles are written against into the bytes a canvas frame carries:

```swift
public enum ThemeAppearance: String, CaseIterable, Sendable, Hashable {
    case light, dark
    public var themeAttribute: String?    // nil for light — the sheet spells it `:root`
    public var isDark: Bool
}

extension ColorToken {
    public func rgba(for appearance: ThemeAppearance) -> RGBA8
}

public struct SurfacePalette: Sendable, Hashable {
    public let appearance: ThemeAppearance
    public let background, backgroundRaised, backgroundInset: RGBA8
    public let border, borderStrong: RGBA8
    public let text, textMuted: RGBA8
    public let accent: RGBA8
    public init(appearance: ThemeAppearance)
    public func color(_ token: ColorToken) -> RGBA8
    public func translucent(_ token: ColorToken, alpha: UInt8) -> RGBA8
}
```

the palette is eight `RGBA8`s and the appearance they were resolved for — no
references, no heap — so a renderer takes it by value and a frame's colours are a
parameter rather than eight global statics:

```swift
let palette = SurfacePalette(appearance: .dark)
context.fillRect(RectF(x: 0, y: 0, width: w, height: h), color: palette.backgroundRaised)
```

the values are **transcribed** from the sheet, not computed at runtime: an
embedded island has no css parser and no `getComputedStyle`, and the 11.0
decision was zero added javascript bytes.
`SurfacePaletteParityTests` parses `designer/assets/design-system.css` and pins
the two together, so a token that moves in the sheet and not in the palette fails
the build's test gate instead of drifting silently. both branches of
`ColorToken.rgba(for:)` are exhaustive over the vocabulary, so a new `ColorToken`
case cannot be added without naming its dark value — the compiler refuses before
the parity test ever runs.

## 7. `StyleDecl`'s factories closed

the factory set is the closed vocabulary of declarations a `Style` can carry, and
11.0 finished it: 15 factories landed, so the file now declares **66**
`static func`s — **64 typed factories** across 56 distinct names (eight of the 64
are overloads) plus the two audited doors `set(_:_:)` and `raw(_:_:)`.

the new ones:

| factory | vocabulary |
|---|---|
| `.background(_ color: ColorToken)` | `ColorToken` |
| `.gap(_ space: SpaceToken)` | `SpaceToken` |
| `.padding(vertical: SpaceToken, horizontal: SpaceToken)` | `SpaceToken` |
| `.marginInlineStart(_:)` / `.marginInlineEnd(_:)` | `SpaceToken` |
| `.flexDirection(_:)` / `.flexWrap(_:)` | `FlexDirectionValue`, `FlexWrapValue` |
| `.borderTop(_:color:)` / `.borderBottom(_:color:)` / `.borderInlineStart(_:color:)` | `BorderWidth`, `ColorToken` |
| `.cursor(_:)` | `CursorValue` |
| `.touchAction(_:)` | `TouchActionValue` |
| `.outline(_:)` | `OutlineValue` (`.none`, `.solid(BorderWidth, ColorToken)`) |
| `.lineHeight(_ value: Double)` | a unitless multiplier |
| `.whiteSpace(_:)` | `WhiteSpaceValue` |

the point of closing the set is the `raw(_:_:)` audit: a declaration that has a
typed factory no longer needs the failable string door, so a page's styles can be
written without a single unchecked value. `raw` stays — it is still the door for
a property the vocabulary does not name — and it still returns `nil` rather than a
sanitised declaration when the property is not a css name or the value carries
`{`, `}`, `;`, `/*` or `</style`.

a style may also carry **per-branch declarations** now, which 10.0 could not
express:

```swift
public enum StyleRuleBranch: Sendable, Hashable {
    case state(StyleState)
    case child(SelectorTarget)
    case descendant(SelectorTarget)
    case media(String)
    case container(String)
    indirect case scoped(_ scope: StyleRuleBranch, declarations: [StyleDecl])
}
```

every other branch re-emits the style's own declaration list under its selector,
so a `.media` branch could only restate what already applies at every width.
`.scoped` scopes a *declaration list* instead: the base rule ships the style's
declarations and the branch ships only the delta.

```swift
static let pageNarrow = Style(
    [],
    branches: [.scoped(.media("(max-width: 720px)"), declarations: [
        .raw(.padding, "var(--space-6) var(--space-4) var(--space-8)"),
    ])]
)
```

three consequences worth knowing:

- a style with no base declarations and only `.scoped` branches still counts as
  one rule (`CompiledStyleSheet.ruleCount` counts `.<token>` class rules, not
  branch rules), and it emits no empty `.<token>{}` block — the branch rules are
  the whole declaration.
- the declarations fold into the branch's `canonicalText`, so two overrides that
  differ only in a value mint different tokens. without that, the compiler would
  dedupe the second rule away.
- the branch rule follows the base rule in `@layer host`, so an override wins at
  its width without restating the desktop frame at every other width. the smoke
  page's `SmokeStyle.pageNarrow` is the worked example: one element names both
  `page` and `pageNarrow`, and nothing is declared that no element addresses.

at-rules (`@keyframes`, `@font-face`) are still not expressible in a `Style`;
they stay in the sheet or in `rawStyles`.

## 8. the four renames

four names had begun to shadow a type in another module. each rename is a
de-collision, not a redesign, and each is a plain search-and-replace:

| 10.x | 11.0 | module | why |
|---|---|---|---|
| `WebUIInput` | `WebUIHostInput` | `WebUIWire` | the `webui_input` host-call facade shadowed `WebUIInput`, the design system's input component; the enum is the import set, not a control |
| `TextAlignment` | `CanvasTextAlignment` | `WebUICanvas` | `WebUI.TextAlignment` is the dom-side value (it also carries `justify`); a file importing both modules had to qualify every use |
| `AnchorTarget` | `SelectionAnchor` | `WebUIWorkspaces` | the name moved to `WebUIWire`'s link-fragment target (§2.4); this one marks a range inside a document selection |
| `Emphasis` | `ToneEmphasis` | `WebUIDesignSystem` | `WebUIWire` already declares `Emphasis`, the `<em>` primitive; this one is the weight axis of a tone (`solid`, `outline`, `ghost`, `link`) |

`AnchorTarget` is the only one where the *name* survives in a different module
with a different meaning. a 10.x call site that imported `WebUIWorkspaces` and
said `AnchorTarget` now means `SelectionAnchor`; a call site that wants a
`#fragment` says `WebUIWire.AnchorTarget` and passes a slug.

## 9. generic composite components

the components 10.0 deferred onto a later sweep are generic now:

```swift
public struct WebUITable<RowID: Hashable & Sendable>: View
public struct WebUITree<ID: Hashable & Sendable>: View
public struct WebUIMenu<ActionID: Hashable & Sendable>: View
public struct WebUITabBar<ID: Hashable & Sendable>: View
public struct TabView<ID: Hashable & Sendable>: View
```

a row id, a node id, an action id and a tab id are the caller's own type, so a
table keyed by an application enum cannot be handed a `String` that happens to
spell the same thing. `event.targetID.split(separator: "-")` in the smoke page
and the showcase is gone with it: the menu's action is the caller's type, not a
fragment of a component id.

`WebUITable.rows` (`[[any View]]`), `.footer` (`[any View]?`) and
`WebUICarousel.slides` (`[any View]`) still erase: a row list and a slide list are
runtime-heterogeneous data a caller assembles from a model, with no builder block
to describe the shape. `WebUIPanel.actions`, `WebUIItem.actions` and
`WebUIMessageScroller.children` were converted to `ViewNode` in 11.0, and
`WebUIMessageScroller` keeps an erased initializer as the compatibility door for a
caller that still holds `[any View]`.

## 10. structural identity in the arena

### 10.1 `IDToken.root` and `scoped(_:)`

a whole-page render starts at `IDToken.root`, and a declaration-site id folds
into whatever scope the node renders under:

```swift
extension IDToken {
    public static let root: IDToken
    public func scoped(_ local: ElementID) -> IDToken
}
```

`root` folds nothing, so `.id("literal")`, `.id(ElementID())` and a minted `c0`
all keep the bytes they shipped before a scope existed. only a subtree that asked
for a scope resolves against one, and the fold is the whole point: a label and the
input it names fold into the same scope, and two instances of that component fold
into different scopes, so each instance's pair agrees with itself and with no
other instance's.

the salts are deterministic by construction — `BranchSalt.optional`, `.first` and
`.second` are fnv-1a folds of their own names (`ScopeSalt.fold`), not `Hasher`
output, because a per-process seed would renumber a page's ids between two runs of
the same server. an `if` arm and its `else` arm are two identities even when one
declaration built both.

the bag cases that ride a scope are `ElementAttribute.scopedID`,
`.scopedFor` and `.scopedBehavior`; every other case is absolute and resolves
without the walk's scope at all.

### 10.2 `ElementRef` seeding

`ElementRef` now carries the identity it was minted from, and that is what makes a
fragment re-render byte-identical to the region it replaces:

```swift
public struct ElementRef: Sendable, Hashable {
    public let token: IDToken?
    public init(token: IDToken)
    public static func stable(_ id: String) -> ElementRef
    public static func target(_ target: some DOMTarget) -> ElementRef
}
```

a fragment is walked on its own, so every declaration-site id inside it would
otherwise resolve against whatever scope that walk started at rather than the one
the page rendered it under. seeding the walk at `token` puts the fragment back in
its element's scope. a ref with no token seeds at `.root` — byte-identical to the
unseeded render.

`token` is `nil` on purpose for a readable id (`.stable("toast-1")`, a
component's own `dismissRootIdentifier`, a minted `e0`): nothing about that
spelling came from a token, so there is no identity to seed with. `target(_:)`
is the door that replaces a string id at the two ends of one identity — the render
and the patch — and it carries the target's token along.

## 11. island seeding on the client

an island's identity is a value now, and both ends read it from the same place:

```swift
public struct IslandHandle: Sendable, Hashable {
    public let name: String
    public let assetURL: String
    public let capabilities: ClientCapabilities
    public let resizes: Bool
    public init(name: String, assetURL: String? = nil,
                capabilities: ClientCapabilities = [], resizes: Bool = false)
    public static func assetURL(for name: String) -> String   // /__assets/webui-<name>.wasm
    public var isGrantable: Bool
    public func componentToken(region key: String = "") -> IDToken
    public func componentID(region key: String = "") -> ComponentID
}
```

`Island` and `InteractiveIsland` both require `static var handle: IslandHandle`,
with a default derived from `name`, `capabilities` and `resizes` — so a conformer
that already declares those three has a handle and a page can carry the identity
without naming the island type. a conformer that serves its artifact from a
different path, or whose grant is wider than its body implies, declares the handle
instead. `IslandDescriptor(handle:)` records the same four fields, so a page's
grant and its mount cannot drift.

on the client, `IslandHandle.componentID(region:)` is the seed: the engine keys a
region by the id it minted (`r1`, `r2`, …) and hands it to the artifact in the
mount envelope, so folding the handle with that key makes the identity a property
of the declaration — two mounts of one island are two identities, a re-mount of
one region is the same one, and no process-wide counter is involved.

`WebUIClientRuntime` exposes the seeded door beside the plain one:

```swift
TypedIslandEntry.install(_:handle:render:)            // (payload, ComponentID) -> String
TypedIslandEntry.installResizable(_:handle:render:)    // (payload, width, ComponentID) -> String
```

a renderer that writes its own markup takes the handle and seeds the ids of the
tree it emits instead of inventing a constant. the plain `install(_:render:)`
doors stay for a renderer that names no ids. the same key seeds the reducer that
`webui_dispatch_event` later runs, so the first paint and every later event agree
on one identity.

both seeded entry points are declared under `#if os(WASI)`, the conditional every
island artifact already builds under — a host build has no `webui_render_region`
export to install. `IslandEntry.run` itself exists everywhere and is a no-op on a
host, which is what lets a product's `main` be one unconditional line.

## 12. what is still deferred

these are **not** in the shipped surface. a 10.x spelling is still the correct
one wherever one exists:

- **`@IDScope` in a downstream package** (§3.3). the macro is public; the init it
  expands to is not. use the `String`-raw-value conformance until the init has a
  public door.
- **`[any View]` on three surfaces.** `WebUITable.rows`, `WebUITable.footer` and
  `WebUICarousel.slides` still erase. `WebUIMessageScroller.children` narrowed to
  `[ViewNode]` with an erased compatibility initializer, and `WebUIPanel.actions`
  / `WebUIItem.actions` are `ViewNode` now — the erasure that remains is the
  runtime-heterogeneous case, not the swept one.
- **at-rules in a `Style`** (`@keyframes`, `@font-face`). a `Style` carries
  declarations and selector scopes, not a rule block. keep them in the sheet or in
  `rawStyles`.
- **a readable id for a non-anchor target.** `DOMTarget.idToken` is opaque by
  construction; `AnchorScope` is the only readable door. a gate's answer is
  `TestHook`, not a readable id.
- **`MultipartForm` text fields through a typed subscript.** the file subscript
  landed (§5.5); `form.values[field]` is still the door for a text field in a
  multipart body.

## 13. migration checklist

1. re-pin every selector, snapshot and expected byte that names a dom target's id.
   the spelling moved from `id-` + 8 base36 digits of the whole hash to `i-` + 8
   digits of the low 41 bits, so the suffix changes too (§2.3).
2. replace paired `FieldID` strings with one `ElementID()` and
   `.elementID(_:)`/`.for(_:)`, or with `LabeledField` (§2.1, §5.3).
3. move a `String`-raw `DOMTarget` enum onto `@IDScope` **only inside this
   package**; a downstream package keeps the raw-value conformance (§3.3).
4. give a `#fragment` a `@AnchorScope` enum or an `AnchorTarget`; keep its slug
   human-readable and its token opaque (§2.4).
5. read a form field through `FormField`, `Input(field:)`, `Label(_:for:)` and
   `field.decode(values)`; use `.obfuscated` for a framework-composed field and
   `testHook` for the one selector a gate needs (§5).
6. take `SurfacePalette(appearance:)` in a canvas renderer and delete its literal
   `RGBA8` colours (§6).
7. replace `StyleDecl.raw(_:_:)` with a typed factory wherever one exists, and
   move a media-only override onto `.scoped(_:declarations:)` (§7).
8. apply the four renames: `WebUIHostInput`, `CanvasTextAlignment`,
   `SelectionAnchor`, `ToneEmphasis` (§8).
9. give the five id-keyed components their caller's id type, and delete the
   `targetID.split(separator: "-")` that stood in for it (§9).
10. keep a fragment re-render inside its element's identity: take the `ElementRef`
    the framework mints rather than fabricating an id (§10.2).
11. name an island through `IslandHandle`, and take the seeded
    `TypedIslandEntry.install(_:handle:render:)` door when the region writes its
    own ids (§11).
12. run the browser gate. ids are pinned byte-for-byte, and an opaque id that
    changed prefix or folded under a different scope is a silent patch failure no
    compiler sees.
