# Stability Policy

the stability contract of the no-webui toolkit. read this before depending
on the package or publishing a release: it states what "stable" means, what
is pinned, and what is explicitly not.

## versioning

the package follows **semantic versioning** for its public API:

- **major (1.0 → 2.0)** — any breaking change to the consumer-facing surface
  (a public initializer, parameter, default, emitted markup contract, or
  runtime protocol change). consumers upgrading majors must expect migration.
- **minor (1.0 → 1.1)** — additive surface only: new components, new
  parameters with defaults, new modifiers, new tokens. existing call sites
  keep compiling and rendering identically.
- **patch (1.0.0 → 1.0.1)** — fixes that do not change the public contract.

the stability epoch begins at **1.0.0**. before that (`0.x`) the project is
in active design and the API is allowed to churn (it already has: the
`EventData.data` payload was widened from `[String: String]` to
`[String: JSONValue]` during the wasm migration; the doc that argued that change
has since been deleted, and `CHANGELOG.md` records it).

the canonical list of what may not change in a minor/patch is known as the
**frozen surface**.

## the frozen surface

the frozen surface is the consumer-facing API of the package's **fifteen**
`.library` products — `WebUI`, `WebUIDesignSystem`, `WebUIChart`, `WebUIAuth`,
`WebUIServer`, `WebUIHost`, `WebUIBuild`, `WebUIBlocks`, `WebUIWire`,
`WebUICanvas`, `WebUICanvaWorkspace`, `WebUIWorkspaces`, `WebUISync`,
`WebUIClientRuntime` and `WebUIChartSpec` — enforced over **thirteen pinned
modules**. the twelfth is `WebUIChartSpec`: an exported `.library` product
that `WebUIChart` re-exports, the unified chart engine — the value grammar, the
scale and layout math, the SVG emitter, the `WUI1` codec, and the
`ChartIsland` capability island — so its symbols are consumer-facing through
that re-export and pinned for the same reason as any product's. the thirteenth is
`WebUIClientRuntime`: the wasi harness an island artifact links, whose
host-visible bundle and feature types (`IslandBundle`, `BundleRegistry`,
`ClientFeature`, `IslandDispatchRequest`, …) are public surface and pinned with
the rest; its `#if os(WASI)` entry bodies contribute nothing to a host extraction.
two products sit **outside** the pin and are recorded here rather than left as a
silent zero: `WebUICanvaWorkspace` and `WebUIWorkspaces` (embedded-clean leaves
whose shape the workspace suites pin). the pin is
enforced by **two** mechanisms, and only what a mechanism demonstrably checks
is claimed here as checked:

**the generated pin list.** `Documentation/frozen-surface.symbols` is a
generated, member-level enumeration of the frozen surface: every declared
public init, method, property, subscript, enum case, typealias and macro in
the thirteen modules, emitted by the real toolchain tool
`swift-symbolgraph-extract` (there is no `swift package api` verb, despite the
earlier plan's claim — `swift package --help` has none, and the external
`swift-package-tool` binary enumerates top-level declarations only).
`Tests/WebUITests/FrozenSurfaceTests.swift` re-extracts the built products on
every `swift test` and **fails, naming each added and removed symbol**, when
the committed list and the fresh extraction diverge — so a public symbol
absent from the list fails the build, and so does a symbol in the list that
left the tree. the list is generated, not hand-maintained: intentionally
moving the surface means regenerating it (`FROZEN_SURFACE_EMIT=1 swift test
--filter FrozenSurfaceTests` rewrites the file in place) and committing the
regeneration in the same commit as the api change that forced it, justified.
re-measured 2026-12-29: **12,257 symbols across 13 modules** (a −285 step from the
wave's base pin). the 13.0 pin was 11,278; the step since is +979 symbol lines. the
13.0 string-free release
accounted for the move before it: the numeric `Space` and the
typed style vocabulary added 219 symbol lines (**11,059 → 11,278**) and the
retired spacing-token vocabulary and its members left the record. the 12.0
retirement accounted for the move before it: 88 deprecated declarations and three
deleted files removed 348 symbol lines (**11,407 → 11,059**); the pin before
the `12.0` program was **11,333** (the 11.0 closeout), `11,365` after the wave-0
core-API additions and `11,407` after the wave-1 fold. the chart program is the
earlier step on the same line: `WebUIChartSpec` 14 → 432, `WebUIChart` 301 → 20,
and the three retired micro-charts out of `WebUIDesignSystem`, measured
2026-12-05 against a 6,285-symbol pin; the 8.0 closeout re-measured 7,593 across
12 modules, and the 4.0 element layer 5,693 across 11. the generated header in
`frozen-surface.symbols` is the number to trust when this paragraph and the file
disagree — the file is regenerated, the prose is not.
compiler-synthesized members are excluded — a synthesized `==` is generated,
not a declared contract, and including it would make the list churn on every
equatable addition.

the typed-builder arc is the limit's clearest worked case, measured: `ForEach`
gained a `Content: View` parameter and swapped its result builder, and the
regeneration moved **31 added, 0 removed** lines — every one of them a *new*
public type (`ElementBuilder` — the builder's 5.0 name, `ViewBuilder` since the
12.0 rename — `TupleView`, `OptionalView`, `EitherView`,
`RepeatedView`, `ElementGroup`). the signature change itself moved nothing;
only `Tests/WebUITests/ForEachElementShapeTests.swift` (the compile-time pin on
the element's concrete type) sees it.

a stated limit of this pin: it is **name/label-keyed, not type-keyed**. a
parameter's type is part of the emitted signature label, but the canonicalization
keys each line by its name — W4 proved that changing a parameter *type* (`body:
String` → `body: UnsafeMarkup`) moves **zero** pin lines. the pin therefore cannot
detect the arc's own type tightening: it enumerates that a public symbol exists and
keeps its name, not that its parameter types are unchanged. a type change still
breaks a consumer at compile time, but the frozen-surface gate will not flag it —
that is exactly what the compile-time reference pins and the surface suites are
for.

**the compile-time reference pins.** `Tests/WebUITests/APISurfaceTests.swift`
(the W1-era suite, hand-maintained) references the primitives, layouts,
modifiers, event modifiers, design-system components, auth surface and
document assembly at compile time and asserts their render markers. it pins
**none** of the wave-2–5 surface — `StyleSheet`, `DesignTheme`,
`TokenOverrides`, `Island`, `ErrorBoundary`, `HTTPRequest`, `Router`,
`WebUIStrings`, `Aria`, `CascadeLayer`, `UnsafeMarkup` all have zero mentions
there (measured, not assumed). those are pinned by the generated list above
and by their own suites: `StyleSheetTests`, `ThemeProtocolTests`,
`IslandTests`, `ErrorBoundaryTests`, `RouterTests`, `LocalizationTests`,
`A11yTests`, `CascadeLayerTests`, the `authSurfacePins` in `APISurfaceTests`,
the `WebUIAuthTests` suites, `ChartTests` for the chart product, and the
wire/runtime contracts in `ClientABITests` + `IslandEnvelopeTests` +
`WireSeamTests` + `DeploymentIntegrityTests`.
where a type is constructed only by a demo page (`WebUIMenubar` in
`WebUISmokeTest`/`WebUIBlocks`, `ClientBoot` in `EngineBootTests`/
`CSPExtrasTests`, `DesignSystemAssets` in `ThemeSheetTests`), that pin catches
a signature break but not a marker break — a demo-page construction compiles
or it does not, and no marker is asserted there.

### the thirteen pinned modules

the record's modules — one section each in `frozen-surface.symbols`, and the
`FrozenSurface.modules` list `FrozenSurfaceTests` extracts and compares:

1. `WebUIWire` — the wire leaf (render protocol, render tree, primitives, element
   layer, modifier vocabulary, the island contract)
2. `WebUICanvas` — the 2d canvas leaf (D7)
3. `WebUISync` — the crdt engine and the collaborative undo manager (D10)
4. `WebUIChartSpec` — the chart grammar (the island payload reference)
5. `WebUI` — the core (document assembly, controls, theme doors, localization, errors)
6. `WebUIDesignSystem` — the design system (components, theming, tokens, document)
7. `WebUIAuth` — the authentication and session surface
8. `WebUIChart` — the declarative chart surface
9. `WebUIServer` — the server (config, routing, hosting, streaming, uploads)
10. `WebUIHost` — the host product (authenticated hosting and page catalog)
11. `WebUIBuild` — the host-side build library (assets, manifest, kernel freeze)
12. `WebUIBlocks` — the standalone page scaffolds
13. `WebUIClientRuntime` — the island runtime and app-bundle leaf

**the promised-surface manifest.** `Documentation/promised-surface.txt` writes the
semver promise down machine-readably: **247** bare top-level public type symbols, one
per line, grouped under a `# ---` heading per pinned module — so every one of the
thirteen modules is covered by at least one entry.
`Tests/WebUITests/PromisedSurfaceTests.swift` is the verifier: every entry must be a
symbol line of **exactly one** pinned module's section (a name absent from
`frozen-surface.symbols` is reported, and so is a name resolving to two modules), each
pinned module must be covered, entries must be unique, and the three checkers are
pinned non-vacuously over synthetic records. this is the machine half of "record
versus promise" below: the record is the census `FrozenSurfaceTests` enforces, the
promise is the exercised subset a release is bound to.

**the compile-time reference pins, per module.** the record's thirteen modules are
each referenced at compile time by a pin suite — a label or parameter-type change
stops the build even though the record is name/label-keyed:

| pin suite | modules it references |
|---|---|
| `Tests/WebUITests/APISurfaceTests.swift` | `WebUI`, `WebUIDesignSystem` (the W1-era suite) |
| `Tests/WebUITests/ExpandedAPISurfacePinTests.swift` | `WebUIWire`, `WebUIChartSpec`, `WebUIBlocks`, `WebUIClientRuntime` |
| `Tests/WebUIServerTests/HostAPISurfacePinTests.swift` | `WebUIHost`, plus `WebUIServer`'s `StorageError` |
| `Tests/WebUIWorkspaceTests/CanvasSyncAPISurfacePinTests.swift` | `WebUICanvas`, `WebUISync` |
| `Tests/WebUIAuthTests/COSEAndAuthCoverageTests.swift` | `WebUIAuth`'s cose vocabulary (`COSECurve`, `COSEKeyType`, `COSEAlgorithm`, `COSEKeyError`, `COSEPublicKey`) |
| `Tests/WebUITests/SignaturePadAndBlocksCoverageTests.swift` | `WebUIBlocks`' `Block`/`BlockRoute` (plus `WebUISignaturePad`) |
| `Tests/WebUITests/ModifierContractPinTests.swift` | the modifier contract's single decoration path |
| `Tests/WebUITests/ChartTests.swift` | `WebUIChart` (with `WebUIChartSpec`) |
| the `Tests/WebUIBuildTests` suites | `WebUIBuild` |

the frozen surface is:

- the render protocol: `BufferRendering` and its public `markup: UnsafeMarkup`
  materializer. `View`, `HTMLDocument`, `WebUIDocument` and `CSSStylesheet` all
  refine it, so `.markup` is the one public door to a rendered value, and
  `HTMLDocument.body`/`WebUIDocument.body` carry `UnsafeMarkup`.
- the flat render tree (5.0, LP1): `ViewNode` (24 B; `empty`, `isEmpty`,
  `stableID`, `payload(_:)`, `tree(root:children:wrap:)`, `payloads(_:)`),
  `ArenaBackedView`, `View.viewNode`, and `ControlBinding`. see
  `Documentation/MIGRATION_5_0.md` for the consumer-side shape.
- view primitives: `Text`, `Raw`, `Div`, `Span`, `Button`, `Input`,
  `TextArea`, `Image`, `Form`, `Label`, `Heading`, `Link`, `Paragraph`,
  `Section`, `Navigation`, `Header`, `Main`, `Footer`, `UnorderedList`,
  `OrderedList`, `ForEach`, `Spacer`, `EmptyView`, `ZStack`.
- the element layer: `Tag` (the struct, its 97 static tokens, `all`,
  `voidNames`, `contentElements`, `isVoid`, `isValidElementName`,
  `isCustomElementName`, `custom(_:)`), `ElementAttribute` (53 cases and
  `isValidAttributeName`), `TableScope`, `Element` (`tag`, `attributes`,
  `content`, both initializers) and `VoidElement` (`tag`, `attributes`, its
  initializer).
- layout: `VStack`, `HStack`, `ScrollView`, `Grid`, `LazyVStack`.
- view modifiers: `padding` (`Space`, and `Edge` + `Space`), `frame`,
  `font` (`TextStyle`), `fontWeight`, `fontFamily`, `textAlign`,
  `foregroundStyle` (`ColorToken`), `background` (`ColorToken`), `width`,
  `height` (`CSSLength`), `fill`, `stretch`, `styled` (`Style`), `style`
  (`CSSProperty` + `CSSLength`), `border` (`ColorToken`), `cornerRadius`
  (`RadiusToken`), `showIf`, `id`, `class`, `attribute`, the event modifiers
  (`.onClick`/`.onSubmit`/`.onInput`/`.onChange`/`onOptimisticClick` …), and the
  presentation modifiers (`.sheet`, `.alert`, `.popover`, `.contextMenu`).
- controls (the core doors the 12.0 fold made canonical): `Button`, `TextField`,
  `SecureField`, `Slider`, `Toggle`, `Stepper`, `ProgressView`, `TabView`,
  `Dialog`, `Drawer`, `Popover`, `Menu`/`MenuItem`, `DisclosureGroup`,
  `ControlGroup`, `NavigationStack`, `LabeledContent`, `List`, `DatePicker`,
  `Divider`, `Label`.
- components: `WebUIBadge`, `WebUIAvatar`,
  `WebUICard`, `WebUITree`, `WebUITable`, `WebUIEmptyState`,
  `WebUISkeleton`, `WebUIToast`, `WebUITimeline`, `WebUIBreadcrumb`,
  `WebUIStat`, `WebUIPagination`, `WebUIDescriptionList`, and the shell set
  (`WebUISidebar`, `WebUISegmentedControl`, `WebUISearchField`,
  `WebUIListItem`, `WebUIComposer`, `WebUIPanel`).
- components that joined the promise because a shipped page already renders
  them, so their shape is a de-facto contract whether or not it was declared
  one: `WebUISidebarItem` (named in `WebUISidebar`'s own signature),
  `WebUIMenubar`, `WebUIActivityFeed`,
  `WebUIAspectRatio`, `WebUIBanner`,
  `WebUIKbd`, `WebUIInputGroup`,
  `WebUIMarker`, `WebUIAttachment`, `WebUIItem`.
- document/assembly: `WebUIDocument` (title/body/`includeRuntime`/
  `runtimeConfig`/`contentSecurityPolicy`/`theme`/`rawStyles`/`clientMode`),
  `RuntimeConfig`, `ClientBoot` (the engine boot + `csp(nonce:)`),
  `DesignSystemAssets` (the content-addressed sheet url, hash and prewarm).
- the theming surface: `WebUITheme`, `ThemeMode`, `ThemePalette`, `ThemeScope`,
  `TokenAlias`, `WebUIThemeProvider`, `ThemeCatalog` / `ThemeEntry`, the `@Theme`
  macro, and the generated `DesignToken` vocabulary.
- the `WebUIAuth` surface: `SessionToken`, `CSRFProtection`,
  `PasswordVerifier` / `Argon2Parameters` / `PasswordRecord`, `LoginThrottle`,
  `SingleUseTokenStore`, `AsyncSemaphore`, `CookieParser` / `HTTPCookie`,
  `Identity` / `Role` / `AuthContext`, `AuthenticatedSession`, and the
  `AuthSessionStore` protocol.
- the assets: `designer/assets/design-system.css` tokens
  (`--space-*`, `--color-*`, `--font-size-*`, `--radius-*`, `--shadow-*`,
  `--z-*`, `--transition-*`) and the emitted class vocabulary
  (`.button`, `.card`, `.input`, … — no-prefix, and `br-` only as keyframe
  names), pinned by `DeploymentIntegrityTests` / `DesignTokenIntegrityTests`.
- the runtime contract: the delegated-event protocol (`data-component-id` /
  `data-event`), the websocket message shapes (`WSIncoming`/`WSOutgoing`),
  and the fragment patch semantics (`FragmentUpdate`, replace-by-id,
  optimistic rollback, input/scroll/focus restoration) — pinned by the
  client-runtime suites and the served-bytes gates (`smoke`'s asset-byte
  checks and the showcase byte-count pin).

### record versus promise

two different lists wear the word "frozen", and keeping them apart is what makes
the policy honest.

**the record.** `Documentation/frozen-surface.symbols` *records* every public
symbol of the thirteen pinned modules — proven or not, exercised or not. it is
a census, not a promise: a type nothing renders still contributes its lines, and
redesigning one is a regeneration, not a break. the gate enforces only that the
record and the tree agree, which is why a deliberate redesign inside the record
costs one `FROZEN_SURFACE_EMIT=1` run and argues with no gate.

**the promise.** the semver promise covers the exercised list in this document —
the bullets under "the frozen surface is:", the components a shipped page
renders, and the tables in "measured consumption". a release is bound to *that*
list. moving a name on it in a minor is a break even when the record regenerates
cleanly, and the pin cannot tell the difference: that is what the review rule in
"change discipline" and the surface suites are for.

**how a name moves.** a name enters the promise when something real exercises it
— a library target or a shipped page — not when it enters the record. the
converse is a one-way ratchet: a name may sit in the record for a release before
anyone promises it, and the unproven/long-tail tables below are exactly that
waiting room.

**the deprecations.** the **136** `@available(*, deprecated)` declarations
measured at the `5.0` closeout were carried — not deleted, not unavailable —
through the `5.0` cycle so a consumer could migrate screen-by-screen, and were
retired in `6.0.0` by slice **R8**: each became an `unavailable` tombstone whose
message named its replacement, and `Documentation/MIGRATION_6_0.md` is the
consumer's checklist. because `swift-symbolgraph-extract` excludes unavailable
declarations, the flip read as a *removal* in the record: the regenerated
delta (6,316 → 6,173 symbols, 143 lines) is the retirement's proof — 136
declarations produced 143 lines because two shared a name with a surviving
canonical symbol (so they lost no line) while `WebUICard.Variant` owned ten.

**the second retirement (12.0).** the tombstones a later cycle carried —
`88` declarations across `WebUIDesignSystem` (47), `WebUI` (29), `WebUIWire`
(11) and `WebUIServer` (1) — were **hard-deleted** in `12.0.0`, together with
`Sources/WebUI/Switch.swift`, `Sources/WebUIDesignSystem/WebUIVirtualList.swift`
and the `@StyledElement` macro's implementation file. this time there is no
compile-error shim: the name is gone, and `Documentation/MIGRATION_12_0.md` is
the consumer's upgrade path. the surface record moved `11,407 → 11,059`
(−348).

**the string-free release (13.0).** one type is deleted — the spacing token enum,
all twelve of its cases and its `cssVariable` — and the style vocabulary moved
from strings to a closed sum: `StyleDecl`'s factories keep their names but carry
typed values, `CSSRule`/`CSSKeyframes`/`CSSFontFace` take `[StyleDecl]`, and
`Space` replaced every token door. the pair spelling of a declaration survives as
a `@_disfavoredOverload` bridge on `CSSRule` and retires with the pair;
`Documentation/MIGRATION_13_0.md` is the consumer's upgrade path, and the
`px / 4` table in it is the one mechanical step a migrating call site needs. the
surface record moved `11,059 → 11,278` (+219).

**the hardening release (14.0).** the post-r2 remediation is additive: the frozen
surface moved `12,456 → 12,480` (+24 symbols — `HandlerOutcome.unchanged`,
`HTMLEvent.keymap`, `MediaQuery`, `LiteralDOMTarget`, `Select(ariaLabel:)`,
`LabeledField(class:)`, the lean `WebUIDocument(title:runtimeConfig:includeRuntime:body: ViewNode)`,
`WebUIServerConfig.renderFailure(_:)`, `WebUIServer.broadcast(patches:)`,
`UploadPolicy.allows(contentType:)` / `allows(_:)`, `UploadedFile.sha256`,
`PasswordLoginCeremony.logoutToken(secret:lifetime:)`,
`ElementAttribute.inlineStyle(_:_:)` / `inlineStyle(_:)` and
`EmbeddedStyleDecl.padding(_:)`), with no source-breaking change on top of
`hardening-r2` (tag `ddd0408e`). **the 14.0.0 release baseline (measured 2026-12-27):** `swift test` **5,602 tests**
across 6 target runs (5,604 `@Test` lines / 5,602 declarations) / 0 failures; frozen
surface **12,480 symbols across 13 modules**.
**the current baseline (measured 2026-12-31, strict, 16.0.0):** `swift test` under
`WEBUI_STRICT_TESTS=1` — **5,977 executed tests** across 6 target runs
(316 + 4,206 + 640 + 139 + 321 + 355) / 0 failures, **5,978 `@Test` lines** (one of
those is a comment-line mention at
`Tests/WebUIServerTests/CeremonyParityTests.swift:11`, not an executed case); frozen
surface **12,490 symbols across 13 modules**; `Documentation/promised-surface.txt`
carries **247** promised entries. `WEBUI_STRICT_TESTS=1` turns every availability
guard into "run the test" — a test that would otherwise return early with a skip note
fails loudly instead — which is what makes the count a count of executed tests rather
than of the host's optional artifacts.
`Documentation/MIGRATION_NEXT.md` is the guide; the 13.0 and 12.0 notes above stay
as history.

### the 4.0.0 surface

the element layer adds 128 symbols to the frozen surface and removes 2 — a net
gain of 126: `Tag` (the struct, its 97 static tokens,
`all`, `voidNames`, `contentElements`, `isVoid`, `isValidElementName`,
`isCustomElementName`, `custom(_:)`), `ElementAttribute` (37 cases plus
`isValidAttributeName`), `TableScope`, `Element` (`tag`, `attributes`,
`content`, both initializers) and `VoidElement` (`tag`, `attributes`, its
initializer). two `Element` members left the surface: `className` and `id` are
gone, replaced by `Element.attributes` — that is the one removal a consumer can
see. the count is **5,567 at `3.2.0`** and **5,693 at 4.0.0**; the regenerated
`Documentation/frozen-surface.symbols` is committed with the release.

**why a major.** `Tag` changing from an enum to a struct is a source break
where the type was wrong: a consumer that switched exhaustively over `Tag`, or
relied on `Tag(rawValue:)` returning nil for an unknown name, must migrate.
leading-dot inference and the static tokens (`Tag.div`) keep compiling, so the
break is narrow — but it is a break, and the rule above says a breaking change
to the consumer-facing surface is a major. the removal of `Element.className`
and `Element.id` in favour of `Element.attributes` is the second source break.
ABI stability is not promised: the package is source-distributed, so the
promise is source compatibility, and 4.0.0 is where the element layer's
source-compatible shape is fixed. the migration guide is
`Documentation/MIGRATION_4_0.md`.

**the 4.0.0 release baseline (measured 2026-11-22):** `swift test` 2,099 tests
across nine executables / 0 failures; frozen surface 5,693 symbols across 11
modules (+126 net over 3.2.0: +128 added, 2 removed — `Element.className` and
`Element.id`). the release gate (build, suite, budget, smoke, fullstack,
browser, bench) is recorded in the release commit body.

### measured consumption (re-measured 2026-10-10)

the frozen list in the two paragraphs above is the *shape* contract, and the
generated pin enforces it mechanically. this survey is the *usage* report — it
separates what is exercised from what merely exists, because the generated
list pins a name whether or not anything renders it. a survey of every
top-level `public` declaration in `Sources/` — non-comment mentions outside the
declaring file, partitioned by consumer class (library product target / demo
app / `Tests/`) — found three sets. re-measure before trusting the counts.

**exercised (the list above).** every decl in the frozen list is rendered by a
library target or a demo page. the 16 that had been outside it were measured
into it on 2026-10-08, with these mention counts in
`Sources/WebUIBlocks/ShowcasePage.swift`: `WebUIActivityFeed`
8 · `WebUIAspectRatio` 7 · `WebUIBanner` · `WebUIKbd` (6 each) ·
`WebUIInputGroup` 5 · `WebUIAttachment` · `WebUIItem` (4 each) · `WebUIMarker` 3.
six of the sixteen were the retired twins (`WebUIMenu`, `WebUICircularProgress`,
`WebUIToggleGroup`, `WebUISeparator`, `WebUINavbar`, `WebUIField`): their
showcase call sites folded onto `Menu(items:)`, `ProgressView`,
`Toggle.toggleStyle(.button)`, `Divider`, `NavigationStack` and
`LabeledContent` in the 12.0 retirement, so the promise now covers those
controls rather than the twins.
`WebUISidebarItem` and `WebUIMenubar` render in `WebUIBlocks` rather than the
showcase (`WebUIMenubar` also on the smoke page), and
`WebUISidebarItem` is named in the frozen `WebUISidebar`'s own signature — a
frozen type cannot honestly promise a shape while leaving its parameter type
free to change.

**shipped but unproven — review on first use.** no library target and no
demo page renders these; the `APISurfaceTests` pin is their only exerciser. they
are deliberately **outside** the frozen list: a shape nothing exercises has not
earned a promise, and binding a release to an unvalidated shape costs more than
it buys. treat any new use as a design review — the first real consumer is what
freezes them, and that is now a one-line edit to the list above. note that the
generated pin list *does* capture their current shape — it enumerates every
public symbol of the thirteen modules, proven or not — but that is a record, not a
promise: redesigning one in a minor means regenerating the list, and no gate
argues against it. the semver promise applies to the frozen list, not to the
record.

| name | why it is unproven |
|---|---|
| `WebUITooltip` | no non-test renderer |
| `WebUIReasoningBlock` · `WebUIToolStep` · `WebUITurnSummary` | the agent-turn trio ships with no page that renders it |

two further types stay **inside** the frozen list although nothing renders them
by name, because they are consumed *structurally* and their shape is
load-bearing: `EmptyView` (the `ViewBuilder` sentinel every empty branch
produces) and `Argon2Parameters` (the config type in the frozen
`PasswordVerifier`'s signature).

**the long tail — deliberately outside.** the design system ships **98** public
`WebUI*` structs (measured: `grep -rhoE '^public struct WebUI[A-Za-z]+'
Sources/WebUIDesignSystem/*.swift | sort -u | wc -l`). the frozen list above
names the ones a shipped page renders; the rest are the long tail, and the rule
is coverage: a type with a renderer is a contract, a type without one is a
draft, whichever file it lives in. membership of a file is not the criterion —
`WebUIMenubar` sits in the frozen list precisely because a shipped page renders
it.

outside the frozen surface (free to change in any release): example
apps (`WebUIExample`, `WebUIProbe`, `WebUIShowcase`), plugin verbs, docs, and
internal target layout.

## the showcase byte pin

the showcase artifact — the page `swift run WebUIShowcase --generate` writes —
is **181,995 bytes** at this epoch (regenerated at the post-r2 R3-PIN, `ce646c5c`;
`renderShowcase()` adds `rawStyles`, `styleSheets` and `stylesheetURL` on top of
the document). the in-process render the suite pins is **172,736 bytes**:
`Tests/WebUITests/ShowcaseWiringTests.swift` renders
`WebUIDocument(title:body:includeRuntime:false)` (without those three
arguments) in-process (`RenderContext.$current` snapshot) and
`showcaseArtifactByteCountIsPinned` asserts its byte count against the single
constant `showcaseBytePin` (in that file — the value lives in exactly one
place). before this gate existed the number lived only in the gitignored plan,
so nothing could ever fail on drift; now a drifted count fails `swift test`
with the measured and pinned values.

the gate asserts the byte **count**, never a hash of the raw bytes. the raw
bytes are not stable run-to-run: `JSONValue.serialize()` emits object keys by
direct `Dictionary` iteration and swift dictionary order is randomized per
process, so a raw-bytes hash would be flaky. the *count* is deterministic
(modulo a legitimate change), which is the machine-checkable claim; the *order*
of the bytes is not a stability contract. "byte-identical HTML for unchanged
source" is therefore only ever true in the weak sense — identical byte count
and identical markup under a stable process — never as a hash-verifiable
promise.

when does the pin legitimately move? a change that adds or removes bytes in
the rendered page (a new component on the showcase, a reworded default since
fixed, an attribute gained) moves it. the rule is the same one the generated
surface follows: update the single constant `showcaseBytePin` in the same
commit as the change, justify the move in the commit message, and re-measure
the new count from `swift run WebUIShowcase --generate` rather than guessing.
a move that *isn't* deliberate (an accidental reword, a byte added by a
component refactor) is a regression, not a pin to update. the gate proved
non-vacuous at landing: the corrupted-constant run fails with "showcase
artifact drifted: 168671 bytes, pinned 168672".

## migration notes for consumers of 0.x

- `EventData.data` is `[String: JSONValue]`, **not** `[String: String]`.
  a 0.x consumer reading `data["id"] as? String` must read
  `event.string("id")` (or `event.number(...)` for numbers). the wire bytes
  are unchanged — only the Swift-facing payload type moved.
- component interiors pad through their `__body` element (`.card__body`,
  `.panel__body`, `.list__body`, `.modal__body`): if a container ever renders
  content flush against its rounded box, wrap the children in the `__body`
  element instead of padding the container.

## deprecation

before a frozen-surface member may be removed, it must ship a deprecation
across **one full minor release**: a public `@available(*, deprecated, …)`
marking (or a docs note for markup contracts) plus a changelog entry naming
the replacement. removal lands in the next **major**.

the retirement this rule had been waiting for landed in `6.0.0` as slice `R8`:
the **136** declarations carried as deprecated are now
`@available(*, unavailable)` tombstones that keep their bodies and name their
replacement in the message.

### removals that were never functional (unreleased)

three chart symbols were removed outright rather than deprecated —
`ChartScrollAxes`, `.chartScrollableAxes(_:)`, `.chartXVisibleDomain(_:)` and
their `ChartConfig` storage. they shipped with **no reader anywhere**: no
renderer, no client runtime, no css rule, no docs entry. grep `Sources/` and
`designer/assets/` for `scrollAxes` / `visibleDomain` and nothing matches — the
only mentions left are this note and the changelog entry. every call was
therefore already a no-op, so the
consumer impact is a compile error on a call that did nothing; the replacement
for the intent is the plot's pan behaviour (`.chart__plot`) or a declared design
width (`.chartHeight` / `.chartAspectRatio`). this is a corrective, not a
deprecation cycle — say so here rather than silently breaking a promise.

## what is not stable (yet) — honest limits

these are real, documented constraints. depending on them as if they were
frozen surface is a mistake:

> **note (post-deletion):** the wasm monolith client (`WebUIClient`, the
> chamber + content-addressed artifact) has been deleted. the engine is the
> client runtime; wasm survives only as capability islands. (`WebUIClientRuntime`
> is now the foundation-free wasi *harness* an island links — the product name
> outlived the monolith it used to be.) where a numbered item below refers to
> the client boot, it is historical — it is kept because the *limits* it names
> are still worth knowing, not because the path exists.

1. **session caps are a deployment policy.** `WebUIAuth`'s `AuthSessionStore`
   holds every live session until expiry; hosts that cap per-identity
   sessions must do so at login (`listSessions` / `invalidateAll` — see
   `ASSEMBLY.md`).
2. **there is no wasm client runtime.** the monolith client was deleted; the
   engine (`webui-kernel.js`, served at `/ui/webui-kernel.js` and the
   `/ui/webui-engine.js` alias — the default client for server-rendered pages)
   is the only client
   runtime, and wasm survives as per-capability islands. `ClientBoot(flavor: .wasm, …)`
   does not exist — a page that used it does not compile, which is the honest
   failure mode rather than a silent downgrade. the engine carries the full
   browser-mode keyboard surface — tree Enter/Space, composer enter-to-send,
   modal Escape-to-dismiss — plus modal focus trapping and focus return, probed
   in `designer/browser-smoke.mjs`. the capability-island authoring contract —
   including the resizable (client-re-render) door — is `Documentation/ISLANDS.md`;
   `Island` and `IslandView` are frozen surface, with `resizes` as the
   client-re-render door and the `#island-width` smoke region as its live example.
   the interactive door — `InteractiveIsland` plus the `webui_dispatch_event`
   export the engine calls — is additive surface too, with
   `Documentation/ISLANDS.md` §3 as its contract and the `#island-counter` smoke
   region as the live example. the typed door — `@IslandPayload`,
   `IslandWriter`/`IslandReader`, `IslandEnvelope` in `WebUIWire` — is pinned
   as part of that module, and `WebUIChartSpec` pins the reference
   payload; `Documentation/ISLANDS.md` §4 is their contract and the `#island-chart`
   smoke region is the live example.
3. **modal focus management is engine-owned.** initial focus into a
   `Dialog` is still server-driven (the caller renders the modal open
   with the intended focus within its own markup); trapping and focus return
   are implemented and probed in
   `designer/browser-smoke.mjs` (Escape probe). the deleted wasm path kept
   none of this.
4. **`WebUIChart`'s pins live in `ChartTests`** and follow the same epoch, but
   charts are the youngest surface — treat them as the least battle-tested. the
   surface is the **value-driven** one: `ChartMark` static factories, typed
   `ChartColor`, `UInt64` epoch timestamps, the `resolve` solver, and
   `ChartIsland`; the 6.x chart types (`BarMark`, `LineMark`, `AreaMark`,
   `PointMark`, `RectangleMark`, `RuleMark`, `SectorMark`, `RadarMark`,
   `RadialMark`, `ChartMark: View`, `ChartIterableMark`) are gone, and
   `Documentation/MIGRATION_7_0.md` is the consumer's checklist. the
   width/label contract has a second pin outside the unit suite:
   `designer/chart-mobile-audit.mjs` (six viewports × two themes; painted text
   ≥ 11px *and* the visible fraction of every plot).
5. **the wasm size/distribution trajectory is closed.** the monolith it
   described (size diet, per-SKU distribution) was deleted, so nothing here is
   post-1.0 scope any more. its replacement — islands, built per capability by
   the `wasm-island` verb — is described in `Documentation/ISLANDS.md` and
   `Documentation/ARCHITECTURE.md` Layer 5.
6. **the deprecation rule is a process rule, not a machine rule.** there is
   no CI or lint that can verify "one full minor before removal"; it is
   enforced by review against this document and the changelog. the in-repo
   enforcement (tests, the generated surface, the showcase byte-count pin)
   guarantees the *current* epoch's surface, not the *transition* between
   epochs. what *is* mechanical now is the removal act itself: deleting a
   public symbol from one of the thirteen modules fails the frozen-surface gate
   until the list is regenerated in a committing change — the timing rule
   ("one full minor of deprecation first") is the part that stays
   review-enforced.
7. **the applet harness is pre-2.0.** the harness's design doc
   (`WASM_APPLET_HARNESS.md`) was deleted with the wasm-era docs; the target
   contract — applet regions, renderer registry, expanded import surface, v2
   message shapes — is described in `Documentation/ISLANDS.md`. the v1
   wire/ABI pinned by this 1.0.0 epoch remains
   authoritative until the 2.0 epoch cut — the harness lands as an island
   capability, so the engine path and its pins stay untouched.
8. **error boundaries catch failures, not traps.** `ErrorBoundary` and
   `WebUIServerConfig.onRenderFailure` catch *failures* — a handler that
   throws and a render that throws, both surfaced as ordinary swift errors
   through the typed router. they do not catch swift *traps* (`precondition`,
   a force unwrap, an out-of-bounds index): a trap terminates the process and
   **no layer of this framework can intercept it in-process** — catching one
   would require the process isolation that is explicitly out of scope
   (restarting the page in a child process). keeping the two apart is the
   point of the boundary; pretending a boundary contains a trap would be a
   false guarantee. handler and render failures degrade gracefully (fallback
   markup, a 500 with the host's error page); traps take the process down —
   that is the contract.
9. **numeric/date formatting is host-side (w4.5).** `WebUIStrings` is the
   framework's own rendered strings — labels, aria names, default
   placeholders, toolbar chrome — resolved through the render context
   (`RenderContext.localized`, see `Localization.swift`): a page sets
   strings/locale/direction once (on the context, or declared on
   `WebUIDocument`, whose `locale` feeds `<html lang>` and whose `direction`
   feeds `<html dir>`) and every component in the pass reads the same
   catalog. a host overrides any subset; everything it omits keeps the
   english default, and the english defaults are pinned by the showcase byte
   gate (`showcaseArtifactByteCountIsPinned`) — a reworded default is a
   regression, not a pin to update.
   anything *formatted* — dates, times, numbers, currencies, plurals,
   weekday/month names — is deliberately outside the catalog: the framework
   renders strings, formatting belongs to the host, and no formatter ships.
   initializer default strings (a field's placeholder, a rail's title) keep
   their declared value at the call site rather than being re-resolved per
   render; a host localizing one passes the catalog's value explicitly.

## the two public contracts

A release freezes two contracts, and both are gated:

1. **the Swift surface** — `Documentation/frozen-surface.symbols`, generated
   from the built modules by `swift-symbolgraph-extract` and enforced by
   `FrozenSurfaceTests`. A public-symbol change regenerates the file in the
   same commit (`FROZEN_SURFACE_EMIT=1 swift test --filter FrozenSurfaceTests`);
   semver applies — a minor may add, a patch may not move it.
2. **the JS vocabulary** — every `data-*` the client engine reads or writes,
   documented in `Documentation/BEHAVIOUR.md` and enforced by
   `BehaviourVocabularyTests`, which fails when the engine reads an
   undocumented attribute. The vocabulary is ONE contract even though it ships
   in several assets: the kernel (`designer/assets/webui-kernel.js`) carries the
   patch-survival core and the client feature shards carry the interaction
   consequences (loaded as `/__assets/client.<tag>.js`, with a documented
   zero-byte degrade for a retired row). The split is an implementation
   detail; a consumer names attributes, never assets.

   Every attribute a Swift value emits is an `AttributeRepresentable` with the
   attribute's exact `name`; that is what makes the vocabulary typed rather
   than stringly. The engine-written state attributes (`data-follow-state`,
   the island and upload state markers) are written by the client and have no
   Swift writer; `data-open` is written only by the frozen
   `webui-anchor-fallback.js` driver (fallback-only) and `data-editing` is
   server-rendered since WA-16; a few framework markers a host writes by hand
   (`data-no-restore`, `data-prevent-enter`) are
   documented without a type. Everything else — the dispatch keys and the
   parameter attributes read inside a binder — has a type in `WebUIWire`.

Both contracts move only in a minor tag. The behavior-layer program ships one
annotated, immutable minor per capability slice — `2.4.0` vocabulary, `2.5.0`
primitives, `2.6.0` engine dispatch, `2.7.0` component wiring, `2.8.0` host
table and seal, `2.9.0` refresh, `2.10.0` upload — and the
overlay-elimination program continues it: `2.11.0` upload wire (relative
destination, composed path, name template), `2.12.0` `@Wired` outcomes (the
macro has since been removed) and the
producer refresh door, `2.13.0` follow across deltas and reading keys,
`2.14.0` focus return by id and T26, `2.15.0` filter write-back, drawer open
state and dismiss arming, `2.16.0` the draft seed, `2.17.0` submit-on-enter
modes and the theme selected contract. `3.0.0` closes the program and adds the
one missing typed door, `DrawerToggle`. `3.1.0` is additive on top of the
closed program: `FilterList(token:)`'s prefix-gated form, `FocusInto`,
`FocusOnAppear`, and the draft-store clear that rides with
`data-clear-on-submit` — four behaviors a consumer's last hand-written client
lines needed, none of them a change to an existing emission. `3.1.1` is a patch
by intent, not by size: five contracts the consumer measured (a roving group
must skip kids it cannot render, `FocusInto` must not stamp a natively focusable
target, the token palette must answer Enter from the source field, a modal's
declared return must beat the pre-dialog memory, a refused copy must toast the
failure) — every one a defect in an existing emission, and no new public
surface. Nothing in either program ships in a patch. `3.2.0` lands the four requests a consumer's deferral program named: `WebUIServer.pageRegionID` public, `data-upload-active`, the head-less refresh fragment and the popover toggle. The `on.afterPatch`/`on.ready` seam is supported
through `2.10.0` and deprecated at `3.0.0`; `3.0.0` is also the
consumer-adoption close (the consumer's overlay file deleted). Consumer-side
deletions are the consumer's workstream, not a framework change.

**the 3.0.0 baseline (measured 2026-11-13):** `swift test` 1,950 tests across
nine executables / 0 failures; frozen surface 5,546 symbols across 11 modules;
`budget` PASS with engine 79,587 raw / 18,446 gz (pin 79,600 / 18,500),
extension 28,558 / 6,935 (pin 28,600 / 7,000), sheet 325,766 / 45,622 (pin
335,000 / 49,500), shell 1,514 / 539 (pin 1,700 / 650); `behaviour-probe` 128/128, `browser-smoke` 84/84, `smoke` 22/22 (27 interactive components — measured at 3.0.0; the smoke page carries 50 interactive components at this tree),
`fullstack-smoke` 24/24, `showcase-ws-smoke` 10/10, `fragment-restore-probe`
4/4. The byte-diff proof recorded at `2.7.0` (strip every `data-*` → fixture
byte-identical) has no committed pre-wiring capture to diff against at this
tree; the equivalent evidence at 3.0.0 is the vocabulary gate (every engine
attribute documented, every dispatch key in the register) plus the
`RenderSnapshotTests` golden.

**the 3.1.0 baseline (measured 2026-11-14):** `swift test` 1,956 tests across
nine executables / 0 failures; frozen surface 5,566 symbols across 11 modules
(+20: the two new behavior types and their attributes, and the
`FilterList`/`FilterListAttribute` `token` surface); `budget` PASS with engine
79,587 raw / 18,446 gz (pin 79,600 / 18,500 — unchanged), extension 31,027 /
7,362 (pin 31,100 / 7,400), sheet 325,766 / 45,622 (pin 335,000 / 49,500),
shell 1,514 / 539 (pin 1,700 / 650); `behaviour-probe` 149/149 on `/behaviour`
(128 at 3.0.0 + 21 rows for the four behaviors and the `<summary>` copy guard),
including the two boot pages (`?boot=appear`, `?boot=keep`) the focus binders'
boot half needs. The engine did not grow a byte in this release: the draft-store
fix lives in the extension, where `onDocSubmit` is.

**the 3.1.1 baseline (measured 2026-11-15):** `swift test` 1,956 tests across
nine executables / 0 failures; frozen surface **5,566 symbols across 11 modules
— unchanged**, because 3.1.1 moves no public API (its two Swift edits are doc
comments and test fixtures); `budget` PASS with engine 80,120 raw / 18,534 gz
(pin 80,200 / 18,600), extension 34,531 / 8,073 (pin 34,600 / 8,100), sheet
325,798 / 45,635 (pin 335,000 / 49,500), shell 1,514 / 539 (pin 1,700 / 650);
`behaviour-probe` 166/166 on `/behaviour` (+17 rows over 3.1.0: the collapsed
bucket, the natively focusable `FocusInto` target, the token form's keyboard
half, the modal declaration/fallback pair and the two copy failures). 3.1.1 is
the first release whose ceiling moved for the ENGINE as well as the extension:
`restoreModalFocus`'s precedence lives in `webui-engine.js`.

**the 3.2.0 baseline (measured 2026-11-15):** `swift test` 1,957 tests across
nine executables / 0 failures; frozen surface **5,567 symbols across 11 modules**
(+1: `WebUIServer.pageRegionID`, the release's only public-API change);
`budget` PASS with engine 80,120 raw / 18,534 gz (pin 80,200 / 18,600),
extension 38,627 / 8,939 (pin 38,700 / 9,000 — the extension's ceiling moved
3,219 raw / 683 gz for the drag-active and popover-toggle contracts), sheet
325,938 / 45,647 (pin 335,000 / 49,500), shell 1,514 / 539 (pin 1,700 / 650);
`behaviour-probe` 180/180 on `/behaviour` (+14 rows over 3.1.1: seven for the
upload drag state, two for the head-less refresh fragment, five for the popover
toggle, its suppression and the mutual-exclusion matrix).

## change discipline

- every public-surface change lands with (a) a test — in `APISurfaceTests`
  for the assembled W1-era surface, in the owning surface's suite otherwise —
  plus, for any change touching one of the thirteen pinned modules, a
  **regenerated** `Documentation/frozen-surface.symbols` (the gate names what
  regenerating restores), (b) `Documentation/DESIGN_SYSTEM.md` / `API.md`
  updates, (c) a `CHANGELOG.md` entry under `[unreleased]`, and where a
  component's look changes, (d) a browser check in **both** themes via the
  showcase/preview route.
- a change that moves the showcase's byte count updates the single
  `showcaseBytePin` constant **in the same commit**, justified there; a change
  that does not move it must not touch the constant.
- security fixes always land as patches **within** the current minor.
- no CI in this repo's gate story: the verification ladder is
  `swift build` → `swift test` (which includes the frozen-surface gate and the
  showcase byte pin) → `swift package --disable-sandbox plugin gate smoke`
  → `plugin gate fullstack-smoke` → `node designer/browser-smoke.mjs`,
  each self-contained and runnable by one human.
