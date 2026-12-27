# the behaviour vocabulary

The client engine applies consequences by reading `data-*` attributes. Every
attribute exists because a typed Swift value (`Behavior` or a generated
`ClientAttribute`) serialized to it — never because someone typed the attribute
by hand. This document is the contract between the two halves: the engine reads
exactly these names, and `Tests/WebUITests/BehaviourVocabularyTests.swift` fails
when the engine tree reads an attribute this document does not name, or when the
document omits a canonical token `designer/assets/client-features.txt` declares.

Two rules make the contract hold:

1. **typed values, not strings.** a component emits a behavior through
   `.behavior(_:)`, which derives the attribute from the Swift value. hand
   written `data-*` literals are forbidden (a string renderer may splice a
   behavior's `attributeText`, which is still the typed value). the generated
   `ClientAttribute` door (`View.client(_:value:when:)`) is the same typed path
   for an attribute that has no behavior binder.
2. **regions are component ids.** a behavior addresses the element it is
   attached to, or an element identified by `data-component-id`; it never
   picks an arbitrary CSS selector. the one exception was `FilterList`'s
   `source` (which named the field that carries the query as a selector or a
   bare id) — the filter shard retired in WA-15 and the server behaviour owns
   the query, the write-back and the panel's open state.

```swift,body
let transcript = VStack(spacing: 0) {
    Text("latest message")
}.behavior(ScrollFollow(mode: .bottom))
```

Islands are behavior-free (§19.1): markup inside `[data-webui-island]` is
render-only, and the engine does not run behavior consequences there. A
behavior attribute inside an island region is inert at boot and after a patch
alike. Local interaction inside a region is `[data-island-action]` instead —
the artifact's own reducer, not a behavior.

## the shipped client: the kernel, feature shards, `client-features.txt`

The client runtime is the engine: one script, `/ui/webui-engine.js`, the single
kernel source `designer/assets/webui-kernel.js` — the eight core sections below
joined with a newline in this order (WA-20 joined the former partials into the
one file; the bytes `WebUIAssets.kernel` embeds — plus the feature shards):

- boot/config — boot defaults, the `window.WebUIEngineHost` surface,
  the `init` wiring, the lazy shim loader, the status-element mirrors, the
  native `<dialog>` bridge (`showModal()` promotion on boot and after a patch,
  the close/cancel event mapping and the opener focus return), the native
  popover boot sync (the `data-popover` server-state marker mapped onto
  `showPopover()`/`hidePopover()` on boot and after a patch), the anchor
  capability check (css anchor positioning + native popover →
  `data-webui-anchor-mode="css"`, else `"js"`, recorded on the document root)
  and the anchor bridge (the css branch mints `anchor-name: --webui-a<n>` on
  the resolved anchor and `position-anchor` on the panel; the js branch
  lazy-loads `/ui/webui-anchor-fallback.js` the first time a `[data-anchor]`
  panel is present)
- theme — the pre-paint theme/scheme applier (`data-theme-mode`
  preference to resolved `data-theme`) and `data-theme-choice` press
  reconciliation
- ws transport — the websocket client: send funnel, queues, budget,
  reconnect, ping/pong
- event delegator — the document-level event delegation, the keymap
  matcher hook and `sendFrame`/`sendNavigate`
- fragment patcher — fragment validation, ops, view transitions,
  optimistic rollback, the sanitizer and the wrapper-id post-condition, plus
  the clean attribute/value-aware morph and its control-state restore
- router/state — the router, link interception, the state store, the
  incoming-message dispatcher and the `data-bind-*` binders
- a11y core — `keymapMatch`, platform detection and the shared
  `instance` slot (the hand-rolled `.modal-overlay` focus trap retired in
  WA-10 with the native `<dialog>` owning the trap, the inert background and
  the Escape/cancel path; the hand-rolled dismiss stack — layer list,
  `data-dismiss` registry, Escape/outside-click close and the `data-open`
  `MutationObserver` — retired in WA-11 with the native `popover` owning light
  dismiss, Escape and the top layer)
- core behaviors — the twelve core binders (`data-follow`,
  `data-reading-keys`, `data-scroll-key`, `data-scroll-to`,
  `data-preserve-open`, `data-dialog`, `data-key-activate`,
  `data-submit-on-enter`, `data-toast-expire`, `data-focus-on-appear`,
  `data-reorder`, `data-drag-source`) and the capture/restore hooks (including
  the `data-focus-return` opener memory). the
  kanban-reorder subset of the `dnd` shard (a deferred live shard) lives here now:
  `data-reorder` reorders a board's id-bearing children and writes the hidden
  `order` input (column ids), `data-drag-source`/`data-drop-target`/
  `data-drop-input` drag a card across columns and write the hidden `cards`
  input (`{"<body-id>": ["<card-id>", …]}`), and when the board root carries a
  wired `reorder` event (`data-component-id` + `data-event="reorder"`) each
  drop sends it with `{ order: [...], cards: {…} }`

the `a11y-ext`, `dnd`, `selection` and `split` shards are **deferred** live
shards (`client-features.txt` annotates all four `# deferred:`): they ship
their fragment, and the wasm `dom_apply` contract is to own their behaviour
(WA-17/WA-18 blocked — the shards still own it in this release). The
interaction consequences live in the seven live feature modules under
`designer/assets/engine/features/`: `a11y-ext.js` (feature name `a11yExt`),
`dnd.js`, `extensions.js`, `islands.js`,
`selection.js`, `split.js`, `upload.js`. The `anchor.js` shard was
deleted in WA-12: the anchor path is the native css anchor positioning rules in
`designer/assets/design-system.css` plus the frozen
`designer/assets/webui-anchor-fallback.js` driver (a root asset served at
`/ui/webui-anchor-fallback.js`, never a client feature fragment — the `anchor`
row in `client-features.txt` keeps its bit and ships zero bytes). The `filter.js`
and `table.js` shards were deleted in WA-15: the table sort/filter and the
filter-panel (combo/palette) consequences are the typed server behaviour in
`Sources/WebUIServer/TableFilterBehaviour.swift` — `TableBehaviour` (sort state
+ query), `FilterPanel` (token gate, template write-back, highlight, open
state) and `BehaviourPatch` (the fragment answer) — and their `filter`/`table`
rows keep their bits and ship zero bytes too. These types are **public**: a
consumer imports `WebUIServer` and names them directly. The `forms.js` shard was
deleted in WA-16: clear-on-submit, the inline-edit phases, the autogrow rows
fallback and the native drawer invoker are the typed server behaviour in
`Sources/WebUIServer/FormsBehaviour.swift` (`FormSubmission`,
`InlineEditBehaviour`, `AutogrowContract`, `DrawerToggleInvoker`,
`DrawerBehaviour`, `SubmitGate`), and the `forms` row keeps its bit and ships
zero bytes. These types are public too. Each module
carries one leading `// attrs:` line naming the tokens it reads; the build strips that line
and wraps the body verbatim in
`window.WebUIEngineExtModules["<name>"] = function(host){ … }`. The wrapper
receives the closed host surface (`host.behavior(name, fn)`, `host.on`,
`host.toast(message, tone)`, `host.copyText`, `host.num`, `host.liveEngine`,
`host.registerApi`, …).

### client features in a bundle — channel 16 and `.ops` v1-only

A `ClientFeature` (`Documentation/ISLANDS.md` §12.6) is the bundle member that runs
wasm-side behaviour with no region. The engine delivers **one** feature event in
this release: channel `16` (`FeatureChannel.domAction`), a document `click` or
`input` on a `[data-island-action]` control inside a mounted
`[data-webui-island]` region of a bundle that also has a mounted island member.
Pointer, key, double-click, drag and selection-change events are never delivered
to a feature; `dom_measure` and `dom_focus` are stubs that answer `0`; the
`webui_frame` tick fires once at mount (further ticks call
`WebUICore.requestFrame()`); and the host sink has no localStorage, selection
read, create-element, toast or send-event door.

A feature's answer may carry `dom_apply` ops, and `.ops` is **version-1 only**:
opcodes 1–11 (`replace`, `append`, `text`, `morph`, `setAttr`, `removeAttr`,
`setStyle`, `toggleClass`, `setProp`, `reorder`, `remove`). Version 2 adds
`focus` / `scroll` / `dispatch` (12–14): the Swift codec encodes them only when
asked explicitly (`DOMApply.encode(_:version: .v2)`), and the engine's JS decoder
refuses a v2 frame and opcodes 12–14 as malformed, so a v2 opcode answered
through `.ops` applies nothing. `dom_apply` target resolution is scoped to the
calling module's mounted regions (see "the binary `dom_apply` applier" below).
because no selection-create, pointer or key event reaches a feature, the four
deferred shards (`a11y-ext`, `dnd`, `selection`, `split`) still own the behaviour
they describe and keep shipping their fragments.

### table + filter-panel behaviour — server-side (WA-15)

A table and a filter panel are server state transitions now, not client DOM
writes. The page holds the state, a wired control sends an event, and the
handler answers a fragment patch of the region whose controls keep their stable
ids (the clean morph's control key — so the focused filter field survives the
patch with its caret):

- **table sort** — a wired `th` click (`data-component-id` + `data-event`). The
  server toggles `TableSortState`: a column that is already `ascending` flips to
  `descending`, every other click selects `ascending`. Cells compare
  numerically when both read as numbers (commas and whitespace stripped, like
  `host.num`), otherwise case-insensitively by utf-8 byte order; ties keep their
  incoming order. The active header renders `aria-sort="ascending|descending"`,
  the others none. The typed door is `WebUITable(headers:rows:id:sortableColumns:sort:)`
  with the `.onSort { _, column in … }` modifier (`sort:` is
  `(column: Int, direction: WebUITable<Row>.SortDirection)?`; the handler gets
  the column, the page owns the toggle). `TableBehaviour` is public: hold one in
  the page store and call `sortClick(column:)` / `filter(_:)`.
- **table filter** — a wired `input` (`EventData.value`). The query keeps the
  rows whose cell text contains it case-insensitively; the server renders only
  the matching rows (`TableBehaviour.isHidden(rowCells:)` answers the kept-in-
  place variant for a page that renders `hidden` rows instead).
- **filter panel (combo / palette)** — the source field is a wired control. The
  whole-value form queries the whole field; the token form (`prefix` `/`, the
  old `prefix|source` spelling) scopes the query to the last whitespace-
  delimited token of the field, gated on the prefix. A selection writes the
  `{value}` template back (the item's trimmed text, every occurrence), stripping
  the run of non-whitespace before the caret when the region clears the query or
  uses a token prefix; `ArrowDown`/`ArrowUp` step the highlight over the visible
  rows (wrapping, first visible when nothing is lit) and `Enter` selects the
  highlighted row. The panel's open state is server state rendered as the native
  popover's `data-popover` server-open marker on a `popover` panel (the boot
  bridge calls `showPopover()`/`hidePopover()`).
- **the combo component** — `WebUIComboBox`'s panel is a native popover: the
  chevron is its trigger (`popovertarget`), the browser owns light dismiss,
  Escape and the top layer, `WebUIComboBox`'s root wires `click` + `input` when
  it has an identity (`data-events="click,input"`) and its field and panel
  carry stable ids (`<root>-input`, `<root>-panel`). There is no `data-open`.
- **the wire carries the value, not a selection offset** — an `input` event
  carries `{value}` and a `keydown` carries `{key}`; a server-side insert
  therefore lands at the end of the value it received. `FilterPanel.insertion`
  honours an explicit caret for a handler that has one.

The retired `TableEnhance`/`FilterList`/`FilterInsert`/`FilterTemplate`/
`FilterClear` behaviours stay in `WebUIWire` for source compatibility and still
serialize their attributes, but no component emits them and no client JS binds
them: the attributes are inert in the shipped bytes.

### forms behaviour — server-side / native (WA-16)

The `forms.js` shard is deleted (its `forms` row keeps its bit and ships zero
bytes). Its four consequences are typed in
`Sources/WebUIServer/FormsBehaviour.swift` (public: import `WebUIServer` and name
them directly) and native markup:

- **clear-on-submit** — `FormSubmission` (the marked field names, the values,
  a per-submit `generation`). A successful submit resets the marked fields
  server-side: `submit(_:)` records the incoming values, clears the marked ones
  and answers `{field: ""}`; `reset()` is the native reset equivalent. The
  cleared control renders under `renderedID(_:field:)` — an id that carries the
  generation — because the clean morph keeps a focused control's live value
  when its control key matches (WA-13), so a fresh key is what lets the server's
  empty value land on a focused field; it also carries `data-focus-on-appear`
  (`refocuses(_:)`) so the patch hands focus back to it.
  `WebUIComposer(clearOnSubmit:)` is the typed door: no `data-clear-on-submit`
  marker ships, and its submit wrapper answers a patch that re-renders the
  composer form under a fresh box identity with the focus marker.
- **inline-edit** — `InlineEditBehaviour` (`idle` → `editing` → `saved`/`idle`)
  with `beginEdit()`, `commit(_:)` (a whitespace-only draft is rejected with
  `error`, any other is trimmed and recorded) and `cancel()`. The editing root
  renders `data-editing` from the server (`editingMarker`) — the client toggle
  is gone; the editing input renders `draft` under the stable identity
  `<root>-input` (`inputID(root:)`) and carries `data-focus-on-appear`
  (`focusesInput`), so the idle → editing patch lands focus in it.
  `WebUIInlineEdit` renders the editing block as a `<form>` whose submit
  carries the input's named value to `onSave` (a click payload names no value),
  with the check as the form's submit and the cancel as a native
  `<button type="reset">`.
- **autogrow** — the native css hook: `textarea[data-autogrow] { field-sizing:
  content }` in `designer/assets/design-system.css` grows the field where the
  browser supports it. `AutogrowContract.rows(for:minimum:maximum:)` is the server
  `rows` fallback from the value's line count (`lineCount(_:)`) for a browser
  that does not. No client JS reads `data-autogrow`.
- **drawer toggle** — `DrawerToggleInvoker` spells the native invoker pair
  (`commandfor`/`command="show-modal"`) and `DrawerBehaviour` holds the server's
  open state (`open()`/`close()`/`toggle()`, `openMarker` = `"open"` for a
  server-open dialog the WA-10 bridge promotes with `showModal()`).
  `DrawerToggleButton` emits the invoker pair (`aria-controls`/`aria-expanded`
  unchanged); `DrawerScrim` ships no marker. The WA-10 dialog bridge leaves a
  command-managed dialog closed until invoked, falls back to `showModal()` where
  invoker commands are absent, and a server-set `open` still promotes. The
  `data-open` flip and the `MutationObserver` are gone.
- **submit-on-enter** — the hook stays in `designer/assets/webui-kernel.js` (one binder);
  the submit frame it fires for an Enter another control already handled is
  swallowed server-side by `SubmitGate` (`consume()`, `submit()`, `input()`).

The retired `DrawerToggle`/`InlineEdit`/`Autogrow`/`ClearOnSubmit` behaviours
stay in `WebUIWire` for source compatibility and still serialize their
attributes, but no component emits them and no client JS binds them.

### anchor positioning — the capability rule and the support matrix (WA-12)

a floating layer declares its placement as `data-anchor="<side> <align> <offset>
<flip> <padding>"` (and optionally `data-anchor-to="<anchor-id>"`) on a native
`popover` panel. at boot the kernel checks the capability —
`CSS.supports('anchor-name: --webui-anchor')` and a native `showPopover` — and
records the answer once on the document root as
`data-webui-anchor-mode="css"` or `"js"`:

- **css branch (`css`)** — the anchor bridge names the resolved anchor
  (`anchor-name: --webui-a<n>`, or the shared `--webui-anchor` name + `anchor-scope`
  when the anchor is the invoking trigger), points the panel at it
  (`position-anchor`), and records `data-webui-anchor-mode="css"` +
  `data-webui-layer="popover"` on the panel while it is open. the sheet's
  `@supports (anchor-name: --webui-anchor)` block derives `position-area` from
  the side/align prefix (`leading`/`trailing` under `:dir(rtl)`), the gap from
  the offset (`--webui-anchor-gap`) and `position-try-fallbacks` from `flip`.
  the fallback asset is never requested.
- **js branch (`js`)** — the bridge lazy-loads `/ui/webui-anchor-fallback.js`
  (the first time a `[data-anchor]` panel is present) and hands it the panels;
  `window.WebUIAnchorFallback` places with fixed left/top geometry, flips on
  overflow, clamps inside the collision padding and re-places on scroll/resize.
  its `attach`/`place`/`open`/`close`/`refresh` API is the frozen surface, and
  the panel records `data-webui-anchor-mode="js"`.

| engine | `anchor-name` / `position-anchor` / `position-area` / `position-try-fallbacks` | resolver |
|---|---|---|
| chromium 151 | yes | native css (probe: `designer/overlay-positioning-probe.mjs` native branch) |
| webkit 26.5 | yes | native css (probe: native branch) |
| safari 17/18 | no | frozen `webui-anchor-fallback.js` (probe: forced-fallback branch on chromium + webkit — the automated gate) |

the safari 17 device smoke remains an open risk (no hardware in the run
environment): the forced-fallback branch stubs `CSS.supports` false before boot
and proves the js placement path on both engines. the fallback is automatic — no
markup change — and the native css path is not claimed as the only anchor
resolver (risk r1).

four notes on the native layers. two server-open `auto` popovers light-dismiss
each other — the native default, so a panel that must stay open beside another
names `popover="manual"`. `Menu(items:placement:)` emits `data-anchor` even with
no `openSerial`, so the attribute lands on a plain `div` (inert in the bridge's
css mode) — a placed menu needs `openSerial`, because the open panel is the
native popover. two placed dropdowns with no id share the fallback panel id
`webui-dropdown-panel`; give each one an id. and focus return on close is the
browser's: chromium returns focus to the `commandfor` invoker or the popover
trigger, while webkit 26.5 closes the layer and leaves focus on `body`
(measured).

`designer/assets/client-features.txt` is the single source of truth for the
feature vocabulary. Its grammar is `feature: token token …` (indented
continuation lines belong to the row above; `#` starts a comment). At this tree
it declares twelve rows — `core`, `islands`, `extensions`, `upload`, `anchor`,
`dnd`, `split`, `filter`, `selection`, `table`, `forms`, `a11yExt` — owning 140
unique attribute tokens. A row's position is its bit in `ClientFeatures`
(`UInt16` OptionSet): the order is the wire, so a feature is never reordered or
removed (a retired feature keeps its bit and its module becomes empty). A token
the file omits answers `.core`, and because `.core` is always unioned an unknown
attribute never pulls bytes. Two generated leaf files are committed from the
same file (`WebUITool assets --features-input … --features-output …
--client-attributes-output …`, freshness pinned by
`ClientFeaturesCodegenTests`): `Sources/WebUIWire/ClientFeatures+Generated.swift`
(`ClientFeatures` bits and `ClientFeatureTable.byAttribute`) and
`Sources/WebUIWire/ClientAttribute+Generated.swift` (one `ClientAttribute`
static per token, carrying `name` and `feature`). `AttributeRepresentable`
declares `static var clientFeature: ClientFeatures { get }` with no protocol
default, so every behavior attribute states its own owning feature.

A page resolves its feature set in `HTMLDocument` through
`ClientAssets.resolved(manifest:declared:bodyMarkup:)`: the union of the render
walk's harvested `DocumentManifest.features`, an explicitly declared
`ClientFeatures` (`clientFeatures:` on `HTMLDocument`),
`.islands` whenever the manifest mounted an island, every `data-*` token found
in the body markup (mapped through `ClientFeatureTable.byAttribute`), and
`.core`. The result selects one content-addressed shard:

- `ClientAssets.shard(for:)` unions `.core`, walks `ClientFeatures.orderedNames`
  in bit order skipping `core`, concatenates the selected feature fragments
  (`a11yExt` reads the `a11y-ext` fragment) and appends the installer
  (`window.WebUIEngineExt = { install: function(){ var host = window.WebUIEngineHost; … } }`).
  The tag is the first 8 lowercase hex of SHA-256 over the shard `js`. `[]` and
  `.core` assemble the empty shard (`js == ""`), which is never registered and
  never emitted.
- `ClientBoot.headMarkup(features:)` emits, only when the set carries a bit
  above `.core`: `<script src="/__assets/client.<tag>.js" data-webui-client></script>`
  **first**, then the `webui-config` meta (or an empty `{}` meta), then
  `<script src="/ui/webui-engine.js"></script>`. The shard must execute before
  the engine: the engine's auto-boot reads the meta while its own script
  executes and `init` installs `window.WebUIEngineExt.install()` (after
  `window.WebUIEngineHost` exists) and marks the extension settled either way
  (`extState = 2`), so a `.core`-only page with no shard behaves identically
  minus the feature modules.
- the server answers `/__assets/client.<tag>.js` from the in-process
  `ClientAssets` cache with `Cache-Control: public, max-age=31536000, immutable`;
  an unknown tag is a 404 — there is no fallback shard.

`/ui/webui-engine-ext.js` is deleted (WA-05): the build embeds no second
dispatch table and the route answers 404. The shard is the delivery path.

Other client assets are lazy and named by the page's config: the surface shim
`/ui/webui-abi-surface.js` loads when `capabilities` contains `input` or the
document carries a `canvas[data-webui-gfx]`; `/ui/webui-abi-link.js` loads for
`sync` or `storage`; `/ui/webui-worker.js` is the one lazy worker; the offline
`/ui/webui-shell.js` service worker registers for `offline`; and
`RuntimeConfig.devHUD == true` fetches `/ui/webui-dev-hud.js`.

## the shipped sheet: one authored dark pass and the css minifier

The stylesheet a client receives is `designer/assets/design-system.css` minified
by `minifyCSS`: a single-pass byte scanner that strips `/* */` comments,
collapses every whitespace run to one space, drops the whitespace the grammar
makes insignificant (around `{ } ; , > + ~`, before `)` / after `(`, after a
declaration's `:` inside a declaration block only, and around `!` of
`!important`), and strips a block-final `;`. a dropped comment is a token
separator in css: when the bytes either side could re-tokenize as one unit
(`red/**/blue`, `10/**/px`, `screen/**/and`, `1/**/2`, `u/**/rl(`, `#ff/**/0000`,
`div/**/p`) the scan leaves a single space in its place; two sides that cannot
fuse (`.a/**/.b`) get nothing. quoted strings, unquoted `url(…)`, a
custom property's value token spacing (`--foo: 1px 2px`), the spaces `calc()` /
`min()` / `max()` / `clamp()` require around `+` / `-`, `var(--x)`, attribute
selectors, `@supports` and `@keyframes` preludes, escapes and the `@layer` comma
list keep their token boundaries (a prelude's internal spacing collapses). a page's inline `<style>` is written through the same
grammar, so the two passes cannot drift.

Dark is authored once, in the explicit `[data-theme="dark"]` rules: the
`:root[data-theme="dark"]` token block and every component override re-keyed
under `[data-theme="dark"]`. a page that ships the runtime resolves its theme in
the pre-paint prelude (`data-theme-mode` preference → resolved `data-theme`), so
those rules are the whole dark pass. the working file's
`@media (prefers-color-scheme: dark)` block is a stub: the build fills its one
`:root:not([data-theme="light"])` rule with the dark token declarations plus
`color-scheme: dark`, derived from the authored token block. the 56 media
component mirrors do not ship. consequence for a **no-JS** page
(`includeRuntime: false`) under OS dark: the dark tokens apply, so every
token-driven colour is dark-correct, while a component whose dark tweak is a
non-token value keeps its base declaration. a rule added inside the media block
is not derived and ships as written.

The server guards a page that linked a pruned shard (`.styleSharding(.automatic)`):
every server-side fragment destined for that session is checked against the
linked shard's class set (class attributes via `HTMLClassValidator`, plus the
classes a class op applies without markup — `setAttr(name: "class", value:)` and
`toggleClass(name:)`). the shard's used-class set is the page's declared classes
(plus whatever `.styleSharding(_:declaring:)` named for a fragment branch) ∪ the
engine vocabulary ∪ the flat runtime-state classes ∪ the keyed runtime families
whose witness the page declared. the flat table is `tr--selected`,
`tr--expanded`, the `empty-state` family (`empty-state`, `__icon`, `__title`,
`__message`), `fill-slot`, `icon`, the `typing` family (`typing`,
`typing--inline`, `typing__dot`), the `validation` family (`validation`,
`--success`, `--warning`, `--error`, `__icon`, `__text`), the accordion
appearances (`accordion--card`, `accordion--ghost`) and the whole `inline-edit`
cycle; the keyed families are `table`/`table__row` → the table's row state,
detail, expand/select siblings, literal prop variants and empty-row classes,
`avatar-stack` → the overlapping avatar roster, and every other resting stem
(`button`, `badge`, `chart`, `stat`, `wizard`, `card`, `ring`, `tree`,
`date-picker`, `tag`, …) → its literal-emitted variant/state classes, paid only
when that witness is declared. the prune is class-exact (no BEM stem closure), so
a shard keeps exactly the rules those classes name — `.card` used keeps the
`.card` rules and the card literal family, `.card__title` only when declared. a
table's selection/expansion, the zero-row and pushed empty state, an initially
empty avatar stack, a typing indicator, a validation verdict, a button
`--success`, a badge tone/dot, a chart empty/area/line mark, a stat sparkline and
the inline-edit cycle are styled by the shard itself and never reach the guard. the
first fragment that names a class the shard cannot style but the full sheet can
carries the full-sheet fallback `<link rel="stylesheet" href="<full url>"
data-webui-shard-fallback>` once per session — as the first child of the
fragment's root, so the region root an in-place patch addresses keeps its id — while
a covered fragment, an unknown class, and a full-sheet page add nothing, and a
fresh document render (a reload) arms the guard again. A miss that arrives on a
class op (which carries no html) adds a link-only `.append` companion fragment to
the same frame instead. The kernel's fragment apply path — `replaceElement`,
`appendChildFragment`, `morphElement` and `islandMorphInto`, which cover every
`patch` and `dom_apply` op — hoists any `link[data-webui-shard-fallback]` out of
the sanitized fragment into `document.head` (once: a same-href head link is not
duplicated), so the link lives in the head rather than in the patched region:
a later patch to that region cannot strip it, the full sheet stays loaded for
the session, and the guard's one link is never lost to the next frame. A
tokenless render (no render token minted) records no guard state at all: its
events route in the shared default session, so it is not guarded. The kernel's
fragment sanitizer admits exactly that `<link>` shape — a `link` element whose
`rel` is `stylesheet` and whose `href` is the content-addressed same-origin
`/__assets/css.<64 lowercase hex>` — so the browser fetches the full sheet from
the guard's link; every other `<link>` (any other `rel`, an external /
protocol-relative / `data:` / `javascript:` url, another path, a query or
fragment suffix, or a missing `rel`/`href`) is still stripped from fragment html.
The guard's `<head>` scan reads the document the way the browser does: `rel` is a
whitespace-separated token list containing `stylesheet`, attribute names match
ascii case-insensitively, values may be quoted or unquoted, and the scan stops
at `</head>`, `<body>` or `</html>` — comments, raw-text elements (`script`,
`style`, `textarea`, `title`) and `<template>` content carry no link.

## attributes the engine reads today

| attribute | read by the engine as | emitted by |
|---|---|---|
| `data-component-id` | the event-routing identity: dispatch resolves the nearest id-bearing ancestor on the composed path (at most 20 nodes; a labelled form control falls back to a label carrying the id), and a patch addresses the element by it | the event modifiers (`.on(_:id:outcome:)`, `.control(id:on:perform:)`, `.onClick(id:outcome:)`, …), `Wire`/`ControlBinding`, `.wire(_:)` |
| `data-event` | the single declared event name a component accepts; the runtime delivers only that event | the same modifiers and `Wire` |
| `data-events` | the multi-event declared set (`a,b,c`, raw values, no spaces, first-occurrence order). when present it is the declared set and the dispatched `event` is the browser's `event.type`; `data-event` still carries the first event | `.on([HTMLEvent], …)`, `Wire(_:on: [HTMLEvent])` or any wiring with more than one event |
| `data-optimistic` | the render-time prediction payload applied in the click's own turn (`fragmentPatcher.patch(pred, null, true)`) | `.onOptimisticClick(predict:perform:)` |
| `data-prevent-enter` | `"false"` opts a form control out of enter-to-submit (both the delegator's `Enter` default and `data-submit-on-enter`); a `textarea` or contenteditable target is exempt by default | generated `ClientAttribute.preventEnter` (no behavior binder) |
| `data-no-restore` | opts a control out of fragment value/checked/caret restoration | form primitives; the typed door is `NoRestore` via `.noRestore(_:)` |
| `data-action` | the typed action identity of a descendant control (`family~verb~slots`); the engine reports the nearest `[data-action]` strictly below the component as `actionKey` on the event payload so a container handler decodes it | `.action(_:)` on a `DecodableAction`; read by `.onAction(_:id:on:)` |
| `data-drop-passthrough` | for `dragover`/`drop` only: when the nearest wired ancestor does not accept the event, the delegator continues up the composed path to the nearest wired ancestor that both accepts it and carries this attribute. without the attribute the nearest wired ancestor is used unchanged | `DropPassthrough` via `.behavior(_:)` or `.dropPassthrough()` |
| `data-dismiss` | the dismiss affordance marker the components emit. the hand-rolled dismiss stack is retired (WA-11: no layer list, no Escape/outside-click ordering and no `data-open` observer in the engine) and the components that used to emit the marker moved to the native primitives (WA-11b): `Popover`/`Menu`/`CommandPalette` are native `popover` panels, `Drawer` is a `<dialog data-dialog>`, and the banner/attachment close controls are wired click controls. the one remaining emitter is the toast's close control: `data-toast-expire` with no declared close event fires the toast's own `button[data-dismiss]`/`a[data-dismiss]`/`[role=button][data-dismiss]` control (or the toast element itself) and removes the toast. a layer's close is the browser's (`popover` light dismiss/Escape, `<dialog>` cancel/close); the `DismissStack` behaviour (`Sources/WebUIWire/BehaviorPrimitives.swift`) and the `.dismissible()` modifier stay in the wire vocabulary for a caller that wires its own layer, and a `data-dismiss` element outside a toast is inert | `WebUIToast` close control (`dismissMarker`); the retired components name no marker |
| `data-dialog` | the native `<dialog>` bridge marker, owned by the kernel's boot-config block (the `BEHAVIORS['data-dialog']` registration delegates to it). on boot and after every patch the bridge sweeps each `<dialog data-dialog>` and calls `showModal()` when it is not already modal: a server-open `<dialog data-dialog open>` presence has its `open` attribute promoted instead of being left non-modal, and a `data-dialog` dialog with no `open` opens as a modal; the opener (the active element at promotion) is recorded and restored on close. the browser owns Escape (`cancel`), the focus trap, the inert background and `::backdrop` — there is no hand-rolled keydown trap and no inline style; the scroll lock is CSS (`body:has(dialog[open])`). a click whose target is the dialog itself (the `::backdrop` scrim) closes it; a `close` (Escape/cancel, a `form method="dialog"` submit or the scrim close) dispatches the dialog's declared component event once with `targetId` from `data-dialog-close` — one event for both `cancel` and `close`, no `closedby` dependency — then focus returns to the recorded opener. **forced fallback:** when `showModal` is missing the bridge degrades — the dialog keeps/gets the `open` attribute and renders non-modal with no focus trap | `WebUILightbox(modal: true)` and `Drawer` via `.behavior(name: "data-dialog", value: "")` |
| `data-dialog-close` | the id the native dialog's `close` event reports as `data.targetId` — the dialog's close control, so an app can tell a close apart from prev/next | `WebUILightbox(modal: true)` with an identity (`<id>-close`) |
| `data-popover` | the native popover boot-sync marker, owned by the kernel's boot-config block (`NativePrimitiveHook.popoverSync`). the panel itself carries the native `popover` attribute (bare `auto`, or `manual`); a bare `data-popover` on the panel marks it server-open, and a non-empty `data-popover="<panel-id>"` on any element (the trigger) names the paired panel it mirrors. on boot and after every patch the bridge sweeps the document's `[popover]` panels: a server-open panel that is not already `:popover-open` gets `showPopover()`, and a panel the bridge opened whose marker is now gone gets `hidePopover()`. the browser owns light dismiss, Escape, the top layer and the trigger's `popovertarget`/`popovertargetaction` — no `data-open`, no observer and no inline style; the bridge never closes a popover it did not open. **forced fallback:** when `showPopover`/`hidePopover` are missing the bridge does nothing — no crash, the `data-popover` marker is left in the markup for CSS | native `popover` panels (`<div popover data-popover>`, e.g. `Popover`, an open `Menu`, `WebUICommandPalette`, the `.popover(isPresented:)` modifier's panel) with a `<button popovertarget="<panel-id>">` trigger; the typed door is `NativePrimitiveAttributes.popover(_:)` / `.popoverSync(target:)` |
| `data-key-activate` | enter/space activation for a non-native control: a `keydown` of `Enter` or `Space` (ignoring IME composition, and a key the page already handled) calls `preventDefault()` and synthesizes the element's click, so the event delegator dispatches the root component's declared event with the element's own id as `data.targetId`. native `button`/`input`/`a` elements are skipped — they already activate natively | `WebUICommandPalette` rows via `.behavior(name: "data-key-activate", value: "")` (the same hook serves `WebUITable` sort headers and checkboxes) |
| `data-toast-expire` | the toast's time-to-live in milliseconds; a missing, zero or negative value arms no timer. on expiry the engine dispatches the toast's wired close event (the declared `data-component-id` + `data-event` pair, with the toast root's id as `data.targetId` when it has one) or else fires its `data-dismiss` control, then removes the toast from the DOM | `WebUIToast(expiresAfter:)` via `.behavior(name: "data-toast-expire", value: "<ms>")` |
| `data-filter-panel` | **retired (WA-15):** the results panel a `data-filter-list` resolution read. the filter shard is deleted and the server behaviour owns the filtering; the attribute survives as vocabulary in `client-features.txt` and no component emits it, no client JS reads it | the retired `WebUICommandPalette` emitter (removed in WA-15) |
| `data-theme` | the resolved theme the page roots at (`light` or `dark`); the pre-paint prelude writes the server default and the kernel's theme block resolves the active mode | `WebUIDocument` prelude, the kernel's theme block, theme switcher |
| `data-theme-mode` | the theme preference (`light`, `dark` or `system`) the kernel's theme block keeps on `<html>` beside the resolved `data-theme`; it reads it at boot (falling back to the server-rendered `data-theme`) and writes it on every apply | engine (written on `documentElement`) |
| `data-theme-choice` | a theme picker's mode; the engine reconciles `aria-pressed` and applies the choice | `ThemeChoice` behavior / generated `ClientAttribute.themeChoice` |
| `data-scheme` | the colour scheme the page roots at | the pre-paint prelude (`HTMLDocument`), the kernel's theme block |
| `data-scheme-choice` | a scheme picker's mode; the engine reads it beside the theme choice and reconciles `aria-pressed` | generated `ClientAttribute.schemeChoice`; engine read |
| `data-webui-key` | keyed reconciliation: the engine remembers a node's state by this key across patches (ids match first in a morph, `data-webui-key` next) | `.webuiKey(_:)` |
| `data-webui-transition` | `"off"` on the region or an ancestor applies a patch synchronously, bypassing the view-transition wrapper | fragment patches / host policy; generated `ClientAttribute.webuiTransition` |
| `data-webui-shard-fallback` | marks the server's full-sheet fallback `<link>`: the kernel's sanitizer admits a `<link>` element only when `rel` is `stylesheet` and `href` matches `/^\/__assets\/css\.[0-9a-f]{64}$/` (the content-addressed same-origin sheet url), keeping this attribute with it; every other `<link>` (any other `rel`, an external / protocol-relative / `data:` / `javascript:` url, another path, a query or fragment suffix, or a missing `rel`/`href`) is refused. the kernel's apply path hoists the marked link out of the fragment into `document.head` (once per href) so a later region patch cannot strip it | `WebUIServer` (`ShardGuard`, once per session on a fragment class miss; first child of the fragment root, or a link-only `.append` companion for a class op) |
| `data-webui-island` | mounts a wasm capability island by name | `IslandView<I>` for an `Island` or `InteractiveIsland` |
| `data-webui-island-resize` | `"true"` marks a resizable island (the engine re-renders at the measured container width) | `IslandView<I>` for a conformer whose `resizes` is `true` |
| `data-webui-island-state` | the mount state the engine writes back (`mounted`, `unmapped`, …) | engine (written) |
| `data-webui-island-memory` | the bytes the host committed to an island's linear memory after instantiate and after each frame — observability only, never read back | engine (written) |
| `data-webui-gfx` | a canvas surface the surface shim binds; `"webgl2"` selects the WebGL2 backend, anything else the canvas2d backend. a `canvas[data-webui-gfx]` in the document is what lazy-loads `/ui/webui-abi-surface.js` for a page | `WebUISignature`, `CanvaWorkspace` (engine/shim read) |
| `data-gfx-island` | the island name whose wasm module paints a `data-webui-gfx` canvas; the surface shim reads it first on a `data-webui-gfx` canvas and falls back to the ancestor `[data-webui-island]` region's name when it is absent | `SheetsLite`, `DocsLite`, `CanvaWorkspace` (shim read) |
| `data-gfx-events` | a declarative marker (value `host`) emitted on a canvas that reads the client ABI's unified host channels; no shipped shim branches on it today — the surface shim always sends the unified channels | `CanvaWorkspace` |
| `data-sheet-status` | the sheet product's status line (rendered `ready` by `SheetsLite`); no shipped asset writes it at this tree | `SheetsLite` |
| `data-webui-pump-drained` | how many continuations `webui_pump()` has drained for a capability kernel — observability only | engine (written) |
| `data-webui-args` | the island's mount payload: `{"input": …}` for a string island, the base64 `{"frame": …}` for a typed one | `IslandView<I>` |
| `data-island-input` | the element id of the island region an input belongs to: an `input` on it writes `args.value` into that region's `data-webui-args` and re-renders the region locally | island input binding |
| `data-island-action` | the local action a control fires: `webui_dispatch_event` reduces that region's state and patches only it, with no websocket frame | `.islandAction(_:)` on a `DecodableAction` inside an island region |
| `data-webui-state` | the connection state the engine mirrors onto `[data-webui-status]` chips (`connected` or `reconnecting`) | engine (written) |
| `data-webui-status` | the connection-status chip mount point | `WebUIShell` (engine writes `data-webui-state` on it) |
| `data-perf-tier` | the client tier the engine decided at boot: `constrained` when `navigator.deviceMemory <= 2` or `navigator.hardwareConcurrency <= 4`, else `full` (engine-written on `<html>` before the body parses; exposed as `WebUIEngine.perfTier`) | engine (written) |
| `data-split-pane` | marks a split view's root; the binder reads the orientation, constraints, default ratio and storage key from the same element | `WebUISplitView` |
| `data-split-orientation` | `horizontal` / `vertical` | `WebUISplitView` |
| `data-split-ratio` | the leading pane's current ratio, in percent (the server renders the initial value; the engine rewrites it on drag/keyboard) | `WebUISplitView` (initial), engine (written) |
| `data-split-default` | the ratio a double-click resets to, in percent | `WebUISplitView` |
| `data-split-min` / `data-split-max` | the ratio constraints, in percent | `WebUISplitView` |
| `data-split-storage` | the `localStorage` key suffix the ratio persists under (`webui-split:<key>`) | `WebUISplitView` |
| `data-split-grip` | the focusable sash separator that owns pointer drag and keyboard resize | `WebUISplitView` |
| `data-split-collapse` | `leading` / `trailing`: the sash's collapse toggle for that pane | `WebUISplitView` |
| `data-split-collapsed` | presence while a pane is collapsed (engine-written; the value names the pane) | engine (written) |
| `data-split-dragging` | presence while the sash is being dragged (engine-written) | engine (written) |
| `data-virtual-list` | declared to `.a11yExt`; marks a virtualized list's scroller. **shipped-state note:** at this tree `features/a11y-ext.js` binds no `data-virtual-*` behavior — the recycling binder exists only in the deleted flat `webui-engine-ext.js`, which is no longer served, so these attributes are inert in the shipped shard (source drift reported) | the host's virtualized list (geometry from `VirtualViewport`; `LazyVStack` is the shipped non-virtualized list) |
| `data-virtual-count` | the list's total row count | the host's virtualized list |
| `data-virtual-item-height` | the uniform row height in px | the host's virtualized list |
| `data-virtual-overscan` | how many rows the window keeps on each side of the visible range | the host's virtualized list |
| `data-virtual-page-height` | the scroll sizer's css height ceiling (15,000,000 px), the point past which the layer is translated instead of the scrollbar | the host's virtualized list (`VirtualViewport.defaultPageHeight`) |
| `data-virtual-format` | the row-label template (`{i}` one-based row, `{n}` total) the binder re-applies to a recycled row | the host's virtualized list |
| `data-virtual-sizer` | the capped-height element the scrollbar addresses; the binder keeps its height at min(content, page) | the host's virtualized list |
| `data-virtual-window` | the inner layer the binder translates so the window the scrollbar names is the window on screen | the host's virtualized list |
| `data-virtual-row` | one recycled row shell; the binder reuses slots rather than creating rows on scroll | the host's virtualized list (initial window), engine (recycled) |
| `data-virtual-index` | the zero-based row a shell currently renders (engine-rewritten on reuse) | the host's virtualized list (initial), engine (written) |
| `data-virtual-label` | the row-content element whose text the binder renumbers from `data-virtual-format` | the host's virtualized list |
| `data-webui-extension` | marks a sandboxed extension host; the runtime wires an iframe only when its sandbox allows scripts and carries none of `allow-same-origin`, top navigation, popups or modals, and mints a `MessageChannel` port only after an opaque-origin hello from that frame | `ExtensionHostView` |
| `data-ext-id` | the extension's slug: the hello must name it, and the two page sinks are keyed by it | `ExtensionHostView` |
| `data-ext-capabilities` | the grant list, space separated — `readDocument`, `writeSelection`, `notify`. a method outside the list, or outside the closed vocabulary, is refused and counted | `ExtensionHostView` (from `ExtensionManifest`) |
| `data-ext-state` | the connection state the runtime writes: `idle`, `connected` or `refused` | engine (written) |
| `data-ext-refused` | why the runtime refused to wire the container: `same-origin`, `no-scripts`, `over-granted`, `bad-src`, `bad-id`, `no-frame` | engine (written) |
| `data-ext-denied` | how many undeclared rpc calls this extension has made | engine (written) |
| `data-webui-extension-output` | the page-declared sink `writeSelection` writes into: text by `textContent`, markup through `WebUIEngine.sanitize` | page author |
| `data-webui-extension-status` | the page-declared status line `notify` writes into (text only) | page author |
| `data-doc-meta` | document-product metadata marker; `DocsLite` emits it with `data-doc-status`, `data-doc-canvas`, `data-doc-peer`, `data-doc-room` and `data-doc-hint`; no shipped JS reads the `data-doc-*` family now that the editor shim is gone (`webui-abi-surface.js` is the one surface asset) | `DocsLite` |
| `data-doc-canvas` / `data-doc-peer` / `data-doc-room` | the editor product's canvas marker, peer id and collaboration room | `DocsLite` |
| `data-doc-status` / `data-doc-hint` | the editor product's status and hint lines (rendered initial values) | `DocsLite` |
| `data-tone` | the toast's tone, when the host's `toast(message, tone)` door is given one; removed when no tone is passed. no shipped behavior passes a tone today (copy and extension toast calls use the one-argument form) | engine (written on `[data-webui-toast]`) |

## the canonical behavior vocabulary

These are the names the behavior layer introduces (S2/S3). They are normative:
the engine reads exactly these spellings, and `AttributeRepresentable.name` is
where each is declared. No aliases — two names for one consequence is a dead
control.

| behavior | attribute(s) | value |
|---|---|---|
| `ScrollFollow` | `data-follow` | `bottom` (stick while at the bottom, release on upward movement) or `off` (the binder returns immediately; the value states a policy, it is not an absence). the region may be laid out `flex-direction: column-reverse` — see "`data-follow` geometry and state" below |
| `ScrollFollow` (state) | `data-follow-state` | `away` while the reader is detached — the state that shows the jump control (engine-written). set by the scroll listener and by the after-patch pass: distance from the reading edge `<= 24px` removes the attribute, more sets it. the memo is captured before every fragment batch and re-applied after it (including append and text batches), so a patch keeps a detached reader detached and a following reader at the reading edge; first bind evaluates the mount position |
| `ScrollKey` | `data-scroll-key` | a per-region key whose scroll position survives a patch |
| `ReadingKeys` | `data-reading-keys` | presence on a focusable (`tabindex="0"`) scrolling region: `ArrowUp`/`PageUp` scroll it by 40px / one client height, `Home`/`End` go to the top/the bottom, and `Escape` returns to the live tail only while no native popover is open (`:popover-open`; the browser owns the popover's own Escape). deliberately not a plural of `data-scroll-key` — that name remembers an offset across a patch, this one moves the offset from the keyboard |
| `SelectionQuote` | `data-selection-quote` | `<component-id>\|<label>` on a region a reader may quote from: a non-collapsed selection wholly inside it (and not inside an input, textarea or `[contenteditable="true"]`) raises the engine's floating pill (its text is `label`), and activating the pill sends `{payload: <selected text>}` to `component`. the label must not contain `\|` (a value with no `\|` uses `Reply with Section`). one pill serves the page (a reader has one selection); it hides on scroll, resize, collapse, or a selection that leaves the region |
| `ScrollTo` | `data-scroll-to` | the element id to scroll to, with the 1.4 s flash contract; an empty value scrolls the document to the top |
| `ScrollTo` (flash) | `data-scroll-flash` | presence while the scroll-to target flashes (engine-written, removed after 1400 ms) |
| `DraftIdentity` | `data-draft-id` | the draft key a control's unsubmitted value was remembered under (`sessionStorage` key `webui-draft:<identity>`). **retired binder (WA-13):** the draft store and the `webui-draft:` key are deleted and the draft binder is gone; the attributes are inert in the shipped bytes — no client JS reads `data-draft-id` or `data-draft-value`. the behaviour and its attribute stay in `WebUIWire` for source compatibility (frozen vocabulary) and `.draft(id:seed:)` still serializes them. the clean morph (`designer/assets/webui-kernel.js`) owns form-state preservation: focused keeps / dirty+server-changed adopts / dirty+server-same keeps / clean adopts; `.noRestore()` is the opt-out |
| `DraftSeed` | `data-draft-value` | the server-rendered draft text that seeded the field when the identity changed. **retired binder (WA-13):** read only inside the deleted draft binder — no client JS reads it now, so the attribute is inert in the shipped bytes; the symbol and its attribute stay in `WebUIWire` for source compatibility. a changed server `value` on the control is what the clean morph adopts for an unfocused control |
| `FocusReturn` | `data-focus-return` | the id to return focus to after a patch (empty = the element itself). activation — a click, or `Enter`/`Space` — on an element carrying the attribute records the id it names, keyed by the element's own id, and the record is only strings, so it survives the element's removal; after a patch, an element that carried the attribute and no longer resolves hands focus to the id it named (the "closed by a server round-trip" path, not Escape). covers `button` as well as `[tabindex]`: a focused button replaced by its own region patch is restored by id like any non-input that carries one. the `.modal-overlay` pre-dialog opener memory is retired with the hand-rolled modal trap (WA-10): a native `<dialog>` returns focus through the bridge's own opener record, so a dialog close control needs no id of its own for that path |
| `FocusInto` | `data-focus-into` | the id to focus inside a region a patch has just inserted or replaced (empty = the region itself). the binder takes focus only while the live one is vacant (`body`/null) or sits **outside** the region — a field the reader is already using inside it is never yanked. a target with **no intrinsic focusability** (`div`, `section`, the region itself) gets `tabindex="-1"`, the same door `data-skip-to` uses, so naming a `div` is not a dead promise; a target that is focusable on its own — `a[href]`, `button`, `input`, `select`, `textarea`, `[tabindex]` — is focused and stamped with **nothing**, because `-1` would take it out of the tab order it already belongs to. runs in the bind pass (boot, and after every patch that inserts or replaces the region); the `data-focus-return` restore runs after that pass, so a focus-return declaration wins when both would fire |
| `FocusOnAppear` | `data-focus-on-appear` | presence; focus the element and put the caret at the end when it appears — on boot when it is already rendered, and after a patch that inserts or replaces it (a command palette's input, a new-chat composer, a form fragment). the binder is core (`designer/assets/webui-kernel.js`): focus is taken unless the element (or something inside it) already holds it, an open `<dialog>` owns the live focus (a modal is never pulled off its own field), or the live focus sits in an editable field outside the element (`input`/`textarea`/`select`/contenteditable — a reader mid-field is never interrupted by a re-render). `preventScroll` keeps a boot-time bind from moving the document. precedence: `data-focus-into` wins when both sit on the same element, and `data-focus-return` wins over both (it restores after the bind pass). **inside a native popover** the bind pass runs while the panel is still hidden (a hidden field cannot take focus), so the WA-16 popover bridge runs the pass again right after `showPopover()` for the panel's first `[data-focus-on-appear]` control — this is what lands focus on the `CommandPalette` input when the palette opens; the same no-yank guard applies (an editing field that owns focus keeps it) |
| `DismissStack` | `data-dismiss` | presence marks a dismiss affordance. the engine's dismiss stack is retired (WA-11): there is no layer list, no Escape/outside-click ordering, no `data-dismiss` registry and no `data-open` `MutationObserver` — a native `popover` owns light dismiss, Escape and the top layer, and a native `<dialog>` owns cancel/close. the components that used to emit the marker moved to those primitives (WA-11b: `Popover`/`Menu`/`CommandPalette` are `popover` panels, `Drawer` is a `<dialog data-dialog>`, banners/attachments close through wired click controls); the marker still names the toast's close control, which `data-toast-expire` fires on expiry when the toast declares no close event, and elsewhere it is inert. the `DismissStack` behaviour and `.dismissible(layer:focusReturn:)` stay in `WebUIWire` for a caller that wires its own layer |
| layer open state | `data-open` | presence while a client-owned panel is open. the combo panel no longer uses it (WA-15: `.combo__panel` is a native popover whose open state is `:popover-open`, opened by the chevron's `popovertarget`, closed by Escape/light dismiss — the filter shard that flipped `data-open` is deleted). the one remaining writer is the frozen `webui-anchor-fallback.js` driver (a non-popover anchored layer); the core engine and the deleted `forms.js` drawer flip no longer touch it (WA-16). the drawer's open state is the native `<dialog>` (`[open]`/`:modal`, the invoker's `command="show-modal"` or the WA-10 bridge's `showModal()`). not a dispatch key |
| `AnchorPlacement` | `data-anchor` | `<side> <align> <offset> <flip> <padding>` — the declared placement of a floating layer. `side` is `top`/`bottom`/`left`/`right` or the logical `leading`/`trailing` (resolved under the layer's direction), `align` is `start`/`center`/`end`, `offset` is the gap in css pixels, `flip` is `flip`/`none` (whether the side may change on overflow; the layer always shifts inside `padding`), and `padding` is the viewport collision padding. **the native css path** (`designer/assets/design-system.css`, behind `@supports (anchor-name: --webui-anchor)` and the panel's `data-webui-anchor-mode="css"`): the kernel bridge sets `anchor-name: --webui-a<n>` on the resolved anchor and `position-anchor` on the layer (a layer whose anchor is its invoking trigger uses the shared `--webui-anchor` name that `anchor-scope` keeps inside the layer's parent); the sheet's `position-area` derives from the side/align prefix (`leading`/`trailing` under `:dir(rtl)`), the gap from the offset (`--webui-anchor-gap`) and `position-try-fallbacks: flip-block, flip-inline, flip-block flip-inline` from `flip` (`none` sets `position-try-fallbacks: none`). **the fallback path** (WA-12): `window.WebUIAnchorFallback` in the frozen `/ui/webui-anchor-fallback.js` (≤ 3.4 KB minified) parses the same declaration and places the layer with `position: fixed` left/top geometry, flipping on overflow and clamping inside `padding`, re-placing on scroll/resize (rAF) |
| anchor target | `data-anchor-to` | the id of the element a placed layer resolves against. absent, the layer resolves against its popover invoker (`[popovertarget="<panel-id>"]`); a non-popover layer passes its anchor to `WebUIAnchorFallback.open(panel, anchor)` |
| `OverlayTrigger` | `data-overlay-trigger` | the id of the placed layer a trigger toggles. **retired binder (WA-12):** the client click toggle lived in the deleted `anchor.js` shard; the marker survives as vocabulary (a placed `WebUIDropdown` still emits it) but no client JS binds it — open the layer with native `popovertarget` or `showPopover()` |
| `OverlayHover` | `data-overlay-hover` | the id of the placed layer a hover group shows on hover/focus. **retired binder (WA-12):** the hover group and its grace window lived in the deleted `anchor.js` shard; the marker survives as vocabulary and no client JS binds it |
| `OverlayContext` | `data-overlay-context` | the id of the placed layer a right click opens at the pointer. **retired binder (WA-12):** the context-menu binder lived in the deleted `anchor.js` shard; the layer still carries `data-anchor` for its policy, and `WebUIAnchorFallback.open(panel, anchor)` places it |
| overlay open class | `data-overlay-open-class` | space-separated class tokens toggled on the layer's parent while the layer is open. **retired binder (WA-12):** the toggle lived in the deleted `anchor.js` shard; the marker survives as vocabulary and no client JS writes or clears it |
| cascade link | `data-submenu-for` | the item id a nested menu panel belongs to. **retired binder (WA-12):** the hover/`ArrowRight` cascade and the safe triangle lived in the deleted `anchor.js` shard; the marker survives as vocabulary and no client JS binds it (menu keyboard ownership moves to the wasm bundle) |
| overlay active item | `data-active` | presence on the item a menu's `aria-activedescendant` names. **retired binder (WA-12):** the typeahead/arrow walk that wrote it lived in the deleted `anchor.js` shard |
| overlay strategy | `data-webui-anchor-mode` | `css`, `js` or `cursor` — which resolver placed the layer. **written twice (WA-12):** the document root carries `css` or `js` from the kernel's capability check (`CSS.supports('anchor-name: --webui-anchor')` + native `showPopover` → `css`, else `js`), and an anchored panel carries `css` (the kernel bridge) or `js` (the fallback) while it is placed; the attribute is absent on a closed panel. a probe reads it to prove the supported path did not silently fall back |
| overlay layer | `data-webui-layer` | `popover` or `positioned` — how the layer was promoted (engine-written while open). `popover` means the native `popover` Top-Layer path (the browser's `popover="auto"` invoker or the fallback's `popover="manual"` promotion); `positioned` is the explicit fixed-position fallback when `showPopover()` is absent |
| `SplitPane` | `data-split-pane` | the root a sash divides, with its geometry declared on the same element: `data-split-orientation` (`horizontal`/`vertical`), `data-split-ratio` (the leading pane's percent), `data-split-default` (double-click reset), `data-split-min`/`data-split-max`, and `data-split-storage` (persist under `webui-split:<key>`). `data-split-grip` is the focusable separator: pointer drag with capture, arrows move it 16 px, `Home`/`End` go to the constraints, a double-click resets, and `data-split-collapse` (`leading`/`trailing`) toggles `data-split-collapsed` and restores the prior ratio. `data-split-ratio`/`data-split-collapsed`/`data-split-dragging` are engine-written |
| `VirtualList` | `data-virtual-list` | a virtualized list's scroller, with `data-virtual-count`, `data-virtual-item-height`, `data-virtual-overscan` and `data-virtual-page-height` on the same element. the sizer is capped at the page height and the `data-virtual-window` layer is translated so the scrollbar remains a continuous map of the whole list; only the visible rows plus overscan exist, in `data-virtual-row` shells the binder recycles (updating `data-virtual-index`, `aria-posinset`/`aria-setsize`, and any `data-virtual-label` from `data-virtual-format`) rather than recreating. **shipped-state note:** at this tree the binder lives only in the deleted flat `webui-engine-ext.js`; `features/a11y-ext.js` does not register it, so the consequences above are not live in the shipped shard (`WebUIVirtualList` was removed in `12.0`; the window arithmetic is `VirtualViewport`, and `LazyVStack` is the shipped non-virtualized list) |
| `DrawerToggle` | `data-drawer-toggle` | the id of the drawer root a control addressed. **retired binder (WA-16):** the legacy client toggle that flipped `data-open` on `#<id>` (and its `MutationObserver` focus restore) lived in the deleted `forms.js` shard. the behaviour and its attribute stay in `WebUIWire` for source compatibility; the attribute is inert in the shipped bytes. `DrawerToggleButton` is a native invoker now: `commandfor="<drawer-id>"` names the drawer's `<dialog data-dialog>` and `command="show-modal"` opens it modally (the WA-10 dialog bridge leaves a command-managed dialog closed until invoked, falls back to `showModal()` where invoker commands are absent, and the browser owns Escape and the backdrop; focus return on close is the browser's and differs by engine — chromium returns focus to the `commandfor` invoker, webkit 26.5 leaves focus on `body`, measured). `DrawerScrim` ships no marker — a modal drawer's backdrop is the browser's `::backdrop`. the server side is `DrawerToggleInvoker`/`DrawerBehaviour` (`Sources/WebUIServer/FormsBehaviour.swift`) |
| `Reorder` | `data-reorder` | the hidden input id the engine writes the new order into: the value is the comma-joined ids of the board's id-bearing direct children, followed by a `change` event. a board whose root also carries a wired `reorder` event (`data-component-id` + `data-event="reorder"`) additionally sends that event with `{ order: [column ids], cards: {"<body-id>": [card ids]} }` on every drop. core binder (`designer/assets/webui-kernel.js`) |
| `Clipboard` | `data-copy` | text to copy (empty = the element's own text). a copy control inside a `<summary>` takes the activation: the click copies and does **not** toggle the disclosure — the binder's `preventDefault()` is what keeps the two consequences apart. **the toast reports what happened:** `Copied` only when the write landed — `navigator.clipboard.writeText` resolved, or, on a host with no Clipboard API, the legacy `execCommand('copy')` returned true. a rejected `writeText` toasts `Copy failed` and is **not** retried through the legacy path (a refusal is an answer, not a fallback trigger), and a host where neither path works toasts `Copy failed` too. **multi-mime:** when the element also carries `data-copy-rich`, the binder writes one `ClipboardItem` carrying `text/plain` (the `data-copy` value) plus the richer type; a host without `ClipboardItem`, or one that rejects the type, falls back to `writeText` (and then to `execCommand`), so the plain half always lands |
| `Clipboard` (rich) | `data-copy-rich` | the second representation, `<mime>\|<payload>` — `text/html\|<b>hi</b>`, `text/markdown\|# hi`. the prefix must match `text/*`; a value whose prefix is not a mime is a `text/html` payload verbatim, so a caller with only html need not spell the prefix. read inside the copy binder — not its own dispatch key |
| `DragSource` | `data-drag-source` | the group whose id-bearing direct children are draggable. a `dragstart` on such a child records the drag (`application/x-webui-drag` plus `text/plain` = the child id) and marks it `data-dragging`. the child needs an id — an id-less child is not a drag item. core binder (`designer/assets/webui-kernel.js`) |
| `DropTarget` | `data-drop-target` | the group this container accepts. while a drag from the same group is over it, the engine prevents the default (so the drop fires), marks the target `data-drop-active`, and paints one fixed-position drop line (`.webui-drop-line`) at the insertion point between id-bearing children. a drop moves the dragged child to that point; a target naming another group is ignored. on a board root carrying `data-reorder`, the drop also writes both hidden inputs and sends the wired `reorder` event with `{ order, cards }`. core binder (`designer/assets/webui-kernel.js`) |
| `DropTarget` (order) | `data-drop-input` | the hidden input a drop writes the group's arrangement into: one json object, `{"<container-id>": ["<child-id>", …]}` keyed by every id-bearing container in the same group, followed by a `change` event — the same wire `Reorder` uses. read inside the drop binder — not its own dispatch key. absent, the drop still moves the card locally |
| drag state | `data-dragging` | presence on the child being dragged (engine-written; removed on drop or dragend) |
| drop state | `data-drop-active` | presence on the target the drag is over (engine-written; removed on leave, drop or dragend) |
| `TableEnhance` | `data-table-enhance` | `sort`, `filter`, or `sort filter`. **retired binder (WA-15):** the table shard is deleted; the sort and the row filter are the server behaviour in `Sources/WebUIServer/TableFilterBehaviour.swift` (`TableBehaviour`, wired `th` click + wired `input`). the behaviour and its attribute stay in `WebUIWire` for source compatibility; the attribute is inert in the shipped bytes — emitted by the retired `table.js` shard (deleted in WA-15) |
| `TableEnhance` (filter) | `data-table-filter` | the filter input inside the enhanced region. **retired binder (WA-15):** the filter field is a wired server input now (`data-component-id` + `data-event="input"`); no client JS reads the marker — emitted by the retired `table.js` shard |
| `FilterList` | `data-filter-list` | the filter region the deleted shard bound: presence (the region's own `input`) or the field that carries the query, with the optional `prefix\|source` token form (the query was the last whitespace-delimited token before the caret, gated on the prefix, `data-open` on the panel while gated, `data-highlight` + `aria-activedescendant` for the keyboard highlight, `ArrowDown`/`ArrowUp` stepping the visible rows and `Enter` selecting the highlighted row). **retired binder (WA-15):** the filter shard is deleted and the server behaviour owns every one of those consequences (`FilterPanel`: `split`, `token`, `gated`, `query`, `visible`, `step`, `select`, `openMarker`). the behaviour and its attribute stay in `WebUIWire` for source compatibility; the attribute is inert in the shipped bytes — emitted by the retired `filter.js` shard (deleted in WA-15) |
| `FilterInsert` | `data-filter-insert` | the id of the field a selected item is written into. **retired binder (WA-15):** read inside the deleted filter shard; the server write-back is `FilterPanel.select(item:labels:)` — emitted by the retired `filter.js` shard |
| `FilterTemplate` | `data-filter-template` | the text an inserted selection takes; `{value}` is the item's trimmed text, every occurrence replaced. **retired binder (WA-15):** read inside the deleted filter shard; the server template is `FilterPanel.template` (`FilterPanel.insertion(item:in:caret:)`) — emitted by the retired `filter.js` shard |
| `FilterClear` | `data-filter-clear` | presence: before the insert, the run of non-whitespace before the caret is stripped. **retired binder (WA-15):** read inside the deleted filter shard; the server flag is `FilterPanel.clearsQuery` — emitted by the retired `filter.js` shard |
| keyboard highlight | `data-highlight` | presence on the one highlighted row of a filter panel's item list, with `aria-activedescendant` on the source field naming it. **server-rendered since WA-15:** the filter shard that wrote it is deleted; the page renders the attribute on the highlighted item from `FilterPanel.highlight`, and the sheet keys the highlight row on it. no client JS reads or writes it — the page's filter-panel render (`FilterPanel.highlight`) |
| `SkipTarget` | `data-skip-to` | the id a skip link moves focus to |
| `TickingLabel` | `data-reltime` | ms epoch; the relative-time ladder paints the label |
| `TickingLabel` (elapsed) | `data-started` + `data-elapsed` | ms epoch + presence; the elapsed clock paints `floor(s/60):SS` |
| `Disclosure` | `data-preserve-open` | presence marks a `<details>` whose `open` state survives a patch |
| `InlineEdit` | `data-inline-edit` | presence; local edit entry. **retired binder (WA-16):** the click-to-edit toggle, the `data-editing` write, the Escape/button/submit clear and the save-button value capture lived in the deleted `forms.js` shard. the behaviour and its attribute stay in `WebUIWire` for source compatibility; the attribute is inert in the shipped bytes. the cycle is server phases now (`Sources/WebUIServer/FormsBehaviour.swift`: `InlineEditBehaviour` `beginEdit` → `commit(_:)` → `cancel()`): the page wires the value-display click (an edit event), the editing block is a `<form>` whose submit carries the input's named value to `onSave` (`event.string(<input name>)`, the `WebUIInlineEdit` `onSave` door), and the cancel control is a native `<button type="reset">` that discards the draft with no round trip |
| `InlineEdit` (mode) | `data-editing` | presence on the inline-edit root while the server phase is editing (`InlineEditBehaviour.editingMarker`). **server-rendered since WA-16:** the client toggle is deleted with `forms.js`; no client JS reads or writes it. the sheet keys the editing chrome on it (`.inline-edit[data-editing]` beside `.inline-edit--editing`, `designer/assets/design-system.css`). the editing input carries `data-focus-on-appear`, so the idle → editing patch lands focus in it |
| `Clipboard` (toast) | `data-webui-toast` | the engine-owned toast element a copy consequence mounts (engine-written) |
| `Roving` | `data-roving` | presence; one tab stop for the group, arrow keys move it. **the group counts only kids a reader can reach:** a kid that is not rendered — `display:none`, `visibility:hidden`, zero client rects, or inside a collapsed `<details>` (`content-visibility:hidden`, measured with `checkVisibility` where the engine has it) — is skipped by both the tab stop and the arrow walk, so collapsing the bucket that holds the active row leaves the group reachable. the skipped kids still carry an explicit `tabindex="-1"`, so re-opening the bucket cannot add a second tab stop. a group with **nothing** rendered (a combo panel before its first open is `display:none`) keeps the full set: the mount-time tab stop has to exist before the panel is shown |
| `Scrollspy` | `data-scrollspy` | presence; the container whose sections the nav highlights |
| `ThemeChoice` | `data-theme-choice` | the chosen mode. **`aria-pressed` is the theme-selected contract:** exactly one button of the toggle carries `aria-pressed="true"`, it tracks `<html data-theme>`, and the engine reconciles it on boot and on every press. hosts key their sheets on `[aria-pressed="true"]` (or the root `data-theme`), never on a server-only class. no-JS/first-paint limitation: the server renders all three `false` and the boot press corrects it |
| form semantics | `data-autogrow`, `data-clear-on-submit` | presence. **server/native since WA-16** (the `forms.js` shard is deleted; the contracts are `Sources/WebUIServer/FormsBehaviour.swift`): `data-autogrow` is the css hook — `textarea[data-autogrow] { field-sizing: content }` in `designer/assets/design-system.css` grows the field where the browser supports `field-sizing`, and `AutogrowContract.rows(for:minimum:maximum:)` is the server `rows` fallback from the value's line count. `data-clear-on-submit` is retired from the emitters and reads no client JS: a successful submit clears the marked fields server-side (`FormSubmission.submit(_:)` answers the cleared values), the cleared control renders under a per-submit identity (`renderedID(_:field:)` — a fresh clean-morph control key, so the server's empty value lands on a focused control) and carries `data-focus-on-appear` (`refocuses(_:)`) so focus returns to it. `WebUIComposer(clearOnSubmit:)` is the typed door: its submit wrapper answers a patch re-rendering the composer with a fresh box identity and the focus marker |
| form semantics (enter) | `data-submit-on-enter` | the three-value vocabulary: bare (the `SubmitOnEnter()` default, `legacy`) — `Enter` without `Shift` submits a single-line control and a `textarea` stays exempt; `plain` — `Enter` submits and `Shift+Enter` inserts a newline; `meta` — `Meta`/`Ctrl`+`Enter` submits and plain `Enter` inserts a newline. **the one attribute where value and presence do different jobs:** bare is the legacy rule every existing page already has, and a textarea opts in by value, never by presence. an IME composition (`isComposing`, or `keyCode === 229`) never submits in any mode, and `data-prevent-enter="false"` opts out in every mode. the binder is core (`designer/assets/webui-kernel.js`, `SubmitOnEnter`); the retired `forms` shard no longer registers one, and `WebUIComposer(submitOnEnter:)` is the typed door that ships it on a composer's textarea |
| form semantics (number) | `data-clamp` | `min,max` — the accepted numeric range |
| upload destination | `data-upload-into` | the typed destination as a **relative directory**: `attachments` or `docs/x` (no scheme). the engine composes `<directory>/<name>` into `X-Upload-Path`, and the route's `200 {path}` answer is authoritative |
| upload name template | `data-upload-name-template` | optional filename template the engine resolves before composing the path: `{name}`, `{ext}`, `{ts}`, `{seq}`; unknown tokens stay literal. read inside the upload binder — not its own dispatch key |
| upload route | `data-upload-to` | the route the engine posts the body to (`/upload` by default for the single-`POST` path, `/__upload` for the chunked path) |
| upload (chunked) | `data-upload-chunk` | the slice size in bytes for the resumable transport: presence switches the zone from one `POST` to `init` (`POST <base>/init`), `PATCH <base>/<id>` and `complete` (`POST <base>/<id>/complete`) against `data-upload-to` (a declared value below 1024 or unparseable falls back to the default 65536; above 1048576 clamps to 1048576). the server's `init` answer carries the session id, the offset it already has and the chunk size to use; a failed chunk is attempted up to three times with backoff and then re-`init`s, continuing from the offset the server reports. at completion the client hashes the file (SHA-256) and sends `X-Upload-SHA256`; the `complete` answer's `sha256` is authoritative. read inside the upload binder — not its own dispatch key |
| upload (chunk state) | `data-webui-upload-id`, `data-webui-upload-sha256`, `data-webui-upload-paused` | a chunked tray row's session id, the server-verified digest it completed with, and the pause mark (`""` while paused, `"false"` after resume). the pause control flips the mark and holds the next slice in the in-memory loop; `Resume` releases it at the offset already received |
| upload picker opt-out | `data-no-upload-pick` | presence on a subtree inside a zone: a click there never opens the file picker — for controls that live inside a container zone |
| upload (drag state) | `data-upload-active` | presence on the zone while a drag is over it (engine-written, empty value). cleared on `dragleave` only when the pointer truly exits — a leave whose related target is still inside the zone keeps the mark, so crossing the zone's own children never flickers; cleared on `drop` and on a document-level `dragend` (a real `dragend` fires on the drag SOURCE, so the zone never hears it directly). `dragover` stays prevented either way: the affordance is additive, and the sheet styles it with `[data-upload-active]` |
| upload (tray) | `data-webui-upload-tray` | the tray the transport mounts and owns (engine-written) |
| file save | `data-webui-save` | **probe-only at this tree:** the upload shard does not register this behavior; `Sources/WebUIProbe/ProbeAssets.swift` ships `data-webui-save`/`data-webui-open` beside the media probe page as its `probe-media` module (token declared under `upload` in `client-features.txt`). where that module runs: presence on a control that saves a served resource; `data-save-from` names the url (an `href` is the fallback), `data-save-name` the suggested filename; the File System Access picker opens first and the fetch is written through `createWritable`; a host without the picker (or a refused one) falls back to an `<a download>` click; `data-save-state` records `saved`, `fallback`, `cancelled` (written) |
| file open | `data-webui-open` | **probe-only at this tree** (same `probe-media` module): presence on a control that opens a file into a drop zone; `data-open-into` names the zone (a selector; absent, the nearest `[data-upload-into]` ancestor); the picked `File` goes to `window.WebUIEngine.upload.file(zone, file)` when the upload shard registered it, else the zone's own `<input type=file>` is clicked; `data-open-state` records `opened`, `fallback`, `cancelled`, `unavailable` (written) |
| upload (state) | `data-webui-upload-state` | a tray row's state: `uploading`, `done`, `error`, `cancelled` (engine-written) |
| `BindText` | `data-bind-text` | the client-state path whose value becomes the element's text content. bound once at bind time with the current value, then on every write to exactly that path — a `state` frame or a write through the engine's state store (`stateStore.set`) updates the node in place, with no fragment patch and no re-render. the path is dotted (`user.name`) and read through the store's prototype-denying lookup, so `__proto__`/`constructor`/`prototype` resolve to nothing |
| `BindAttr` | `data-bind-attr` | `attribute:path` — the attribute the binder writes from that state path. an empty state value removes the attribute (no stale `title=""`). several pairs may ride one attribute, comma-separated (`title:user.name,aria-label:user.label`), because an element carries only one `data-bind-attr`. the binder refuses `on*` names, `srcdoc`, the `object` `data` attribute, unsafe `href`/`src`/`action`/`formaction`/`xlink:href` urls and inline-style `url(javascript\|vbscript)` values — a state value never writes them |
| `BindStyle` | `data-bind-style` | `property:path` — one inline-style property (`color`, `--meter-fill`) written from that state path; an empty value removes the property, so the element's own stylesheet rule is in charge again. comma-separated pairs allowed |
| `BindClass` | `data-bind-class` | `class:path` — a truthy state adds the class token, a falsy one removes it. `false`, `0`, `""` and the strings `"false"`/`"0"` are falsy, because a `state` frame carries strings and `"false"` must not read as a set class. comma-separated pairs allowed |

### `data-follow` geometry and state

`data-follow` carries a policy, not a geometry: the two Swift values are
`bottom` (default) and `off`. `off` makes the binder return before attaching
anything. For every other value the binder reads the element's computed
`flex-direction`:

- normal flow: distance from the reading edge is
  `scrollHeight - scrollTop - clientHeight`; scrolling to the bottom sets
  `scrollTop = scrollHeight`.
- `column-reverse`: the visual bottom is `scrollTop === 0`, so distance is
  `-scrollTop`; scrolling to the bottom sets `scrollTop = 0`.

both the follow memo and the restore use the same direction-aware predicate, so
the two axes agree. the threshold is 24px: within it the region follows (the
scroll listener removes `data-follow-state`), beyond it the region is detached
(`data-follow-state="away"` is set). Before each fragment batch the engine
records, per element id, whether the element was within 24px; after the batch
`syncFollow` re-applies that memo to every `[data-follow]` with an id outside a
`[data-webui-island]` — at the edge it scrolls to the new reading edge and clears
the state, detached it sets `data-follow-state="away"`. On first bind, an
element with an id records the mount position and snaps to the reading edge if
it is already within 24px; a patch then keeps the recorded policy. an element
with **no id** still gets the scroll listener (state tracks the reader's
position) but has no memo entry, so it is never auto-scrolled by `syncFollow`.

## modified clicks

a click on a wired component is delivered whatever modifiers it carries — the
engine attaches `shiftKey`/`ctrlKey`/`altKey`/`metaKey` (only when pressed) to
the click payload, so a container handler can implement shift-range selection
and cmd/ctrl multi-select on the same `data-event="click"` declaration. the one
place the browser keeps the default is a native `<a href>`: cmd/ctrl opens a new
tab and shift a new window, so a cmd/ctrl/shift click on a real link bails out before
`preventDefault()`. a link with `download`, a `#` fragment or `target="_blank"`
keeps its own bailout as before; a modified click on any other element —
button, div, id-less anchor — is dispatched.

## the declarative keymap

a page declares its shortcuts as typed values in `RuntimeConfig(keymap:)`
(`Keymap`/`KeyBinding`/`KeyChord`/`Mod` in `WebUIWire`); the boot meta carries
them as one compact table and the engine matches a keydown **synchronously**, in
the same task, calling `preventDefault()` before any frame is queued.
`Keymap.resolved(for:)` resolves `primary` and drops a duplicate chord (first
binding wins, input order preserved), `Keymap.match` walks the resolved rows,
and `Keymap.encodedJSON()` emits the declared bindings as one compact array of
objects —
`key` or `code`, `mods` (omitted when empty, wire names `shift`/`control`/
`option`/`command`/`primary`), `action`, `component`, and `"ignoresEditable":true`
only for an opt-in binding. a match sends a `keymap` event frame —
`{action, key, code, ctrlKey, shiftKey, altKey, metaKey, repeat, isComposing}` —
to the binding's component through `sendFrame`, where `.on(.custom("keymap"),
id:)` receives it.

`Mod.primary` is the platform-relative accelerator: command on macOS, control
elsewhere. the table carries `primary` unresolved and the engine resolves it
from the page's `platform` hint (`"macos"`/`"other"`; the engine's
`platformIsMac` also accepts `mac`, `darwin`, `macintel`), falling back to the
browser's own platform, so one page serves both conventions. matching is an
**exact** modifier set — a chord with shift does not fire on a press without it —
and a chord on a `code` matches `event.code` exactly while a chord on a `key`
compares single characters case-insensitively and named keys exactly; the first
binding in table order that matches wins.

**the editable-target guard:** a chord does not fire while the focused target is
editable. the engine treats `INPUT`, `TEXTAREA`, `SELECT`, an element whose
`isContentEditable` is true, and any target inside a `[contenteditable]` element
as editable; a binding with `ignoresEditable == true` opts in to firing there
(`KeyBinding(..., ignoresEditable: Bool = false)` — default `false` declines, so
a "send" chord opts in with `true`; the wire carries the flag only when true, so
the default table bytes are unchanged). the Swift matcher
`Keymap.match(key:code:mods:isComposing:platform:editable:)` applies the same
rule: `editable && !binding.ignoresEditable` skips the row.

a keydown that is part of an IME composition (`isComposing`, or the legacy
`keyCode === 229`) never matches and is never dispatched — a composition key is
input for the IME, not a shortcut or an app keystroke. a keydown whose default is
already prevented (`event.defaultPrevented`) does not match, and a keydown
inside `[data-webui-island]` never matches either: an island owns its own keys.

## the single `sendFrame` funnel

every client-to-server JSON frame that reports an interaction passes through one
funnel, `sendFrame(componentId, eventType, eventData)` in the kernel source
`designer/assets/webui-kernel.js` (the event delegator section). it builds
`{type: "event", component: componentId, event: eventType, data: eventData}`,
adds `token: config.renderToken` when the page has a render token, and calls the
injected transport `send` (`wsClient.sendMessage`). the call sites are the
direct event dispatch, the keymap match, the debounced `input` flush, the
throttled `wheel`/`scroll`/`timeupdate` flush, the inline-edit save (through the
delegator's exported `sendEvent`, which is `sendFrame`), the upload-complete dispatch
(single-POST and chunked, also through `sendEvent`), and the selection-quote pill; no
module builds an `event` frame literal of its own. `sendNavigate(url,
replace)` builds the one other client frame —
`{type: "navigate", url, replace, token?}` — and is wired as the router's
transport for `navigate`, link interception and `popstate`.

The transport (the kernel's ws-transport block, `designer/assets/webui-kernel.js`) is the single outbound path for all JSON
frames:

- **budget:** when `maxFrameBytes` is set, an oversized JSON frame or binary
  frame is refused with `webui:frame-too-large` and not sent (the binary path
  also refuses a header that is not 16 bytes with `webui:binary-refused`).
- **queue and reconnect:** a frame sent while the socket is not open is queued
  (JSON and binary queues each cap at `maxQueueSize`, default 1000, dropping the
  oldest); queuing triggers `connect()`. on open the JSON queue flushes first,
  then the binary queue; `hello` is sent with `buildStamp` when the page carries
  one; reconnect attempts reset. a close schedules an exponential backoff
  `min(1000 * 2^attempt, wsMaxReconnectDelay)` (default cap 30 s) multiplied by
  a 0.5–1.5 jitter; `connect()` is idempotent while open or connecting.
- **ping/pong:** every `wsPingInterval` (default 30 s) the client sends
  `{type: "ping", token?}`; a missing pong within `wsPongTimeout` (default 60 s)
  closes the socket and schedules a reconnect.
- **render-token echo:** the token copied onto every `event`, `navigate` and
  `ping` frame is `config.renderToken` (seeded from the boot meta and updated by
  an incoming `{type: "token", token}` message). `hello` carries `buildStamp`
  only.
- **binary:** `wsClient.sendBinary(header, payload)` (exposed as
  `window.ws_send_binary`) prepends a 16-byte header and rides the same queue,
  budget and reconnect rules.
- **incoming frames:** the dispatcher handles `update` (fragment patch, then
  the after-patch hooks including the native `<dialog>` sweep), `navigate`, `redirect`, `state` (one state-store path),
  `reload`, `error`, `pong`, `token`, and re-emits any other message type on
  `document` as a `CustomEvent` named for its type; `upgrade` flushes the queues
  and reloads. input events debounce per `componentId:fieldKey` for
  `debounceInputMs` (default 300 ms) with a `debounceMaxWaitMs` ceiling (default
  1000 ms); a form submit flushes pending inputs for that form/component before
  the submit frame; `wheel`/`scroll`/`timeupdate` coalesce to one frame per
  animation frame; a click applies `data-optimistic` (`fragmentPatcher.patch`
  optimistic with a 5000 ms rollback settle) before its frame is sent.

## fragment patches: the sanitizer, the wrapper id, the ops

an `update` message carries `{fragments, seq?}`; `fragmentPatcher.patch` drops a
duplicate or out-of-order `seq` (must be greater than the last seen), coalesces
queued `replace`/`morph`/`text` ops per id, and flushes. view transitions wrap
a batch only when `document.startViewTransition` exists, reduced motion is not
requested, every op is `replace`/`morph`/`remove`, no fragment sets
`transition: false`, and no target sits inside a
`[data-webui-transition="off"]` ancestor. the ops are `replace` (default),
`append` (insert one child, optionally before an anchor id inside the container;
an append whose first node is an element whose id already exists in the document
is skipped),
`text`, `morph` (reconcile the subtree in place: children match by `id` first,
then `data-webui-key`, then tag/position; the root and its `id`/`data-component-id`
are preserved), `setAttr`, `removeAttr`, `setStyle`, `toggleClass`, `setProp`,
`reorder` (LIS-minimal child moves) and `remove`. an invalid fragment is logged
and skipped; an op that throws is isolated so the rest of the batch still
applies.

**the sanitizer is a denylist over a parsed detached subtree, not an element
allowlist.** `sanitizeFragment(html, el)` parses `html` with
`Range.createContextualFragment` anchored on the target element (so the browser
builds a detached fragment in that element's context), collects every element in
it — including the contents of `<template>` elements, recursively — and then
applies one shared element/attribute policy (the helpers `tagRefused`,
`attrNameRefused`, `attrValueRefused` in the kernel):

- **removes, with the whole subtree**: `script` in any namespace and any case
  (`localName`, so an `<svg><script>` or `<math><script>` is caught too),
  `style` (so an injected stylesheet — an html `<style>` or an `<svg><style>`,
  with or without `@import` — cannot apply document-wide css; the only `<style>`
  the framework emits is the page-level one `HTMLDocument` writes, outside the
  sanitizer), `iframe`, `object`, `embed`, `base`, `meta` and `link`. the element
  guard tests the denylist's own keys (`Object.prototype.hasOwnProperty.call`),
  so a custom element named `constructor` or `__proto__` is not over-refused;
- **removes the attribute**: any name matching `/^on/i`, `srcdoc`, `ping` (the
  beacon attribute), and the `data` attribute on an `object` element;
- **for `href`, `src`, `action`, `formaction`, `xlink:href`, `poster`,
  `background` and `dynsrc`**: sets the value to `""` when it is not a safe url;
  for `srcset` every candidate's url is checked (comma-separated candidates,
  each trimmed of html ASCII whitespace — tab, LF, FF, CR and space — and the
  url is the candidate up to its first ASCII whitespace; a candidate with no
  url token is refused rather than skipped) and the attribute is blanked when
  any candidate is unsafe. a url is unsafe when, after stripping control characters
  (`U+0000`–`U+001F`, `U+007F`) and trimming spaces, it matches
  `/^(javascript|data|vbscript):/i`;
- **for inline `style`**: removes the attribute when its value matches
  `url(javascript:…)` or `url(vbscript:…)` (the same check `setStyle` uses).

any other element or attribute survives — that is the denylist's consequence and
why server markup must still be authored from typed views. the surgical ops and
the state-binding doors reuse the same guards: `setAttr` refuses `on*` names,
`srcdoc`, `ping`, `object data` and unsafe url/style values (warn, no write);
`setStyle` refuses a value containing `url(javascript:…)`/`url(vbscript:…)`;
`setProp` accepts only the allow-list (`value`, `checked`, `disabled`, `readOnly`,
`selected`, `hidden`, `open`, `textContent`, `scrollTop`, `scrollLeft`,
`indeterminate`, `muted`, `volume`, `currentTime`); `toggleClass` refuses a
whitespace class; `reorder` skips ids that are not children of the target;
`applyBinding 'attr'` (the `data-bind-attr` writer) refuses the same attribute
names and url/style values before `setAttribute` — a state value can never
install an `onclick`, a `srcdoc` or a `javascript:` href; and `applyBinding
'style'` (the `data-bind-style` writer) refuses a value matching `STYLE_URL` and
removes the property instead of writing it. the hostile corpus is
exercised in a real browser by `designer/sanitizer-probe.mjs` (chromium +
webkit) and pinned in `SanitizerPolicyTests`.

**the binary `dom_apply` applier** (`fragmentPatcher.binary` /
`islandDomApply`) decodes version-1 frames only: opcodes 1–11 (`replace`,
`append`, `text`, `morph`, `setAttr`, `removeAttr`, `setStyle`, `toggleClass`,
`setProp`, `reorder`, `remove`). version 2 adds `focus`/`scroll`/`dispatch`
(12–14); the Swift codec encodes them when asked (`DOMApply.encode(_:version:)`
defaults to `.v1`), but the engine does not decode a v2 frame — a documented
deferral: a v2 frame handed to the engine is refused as malformed and applies
nothing — the JS decoder refuses version 2 and therefore opcodes 12–14
(`focus`, `scroll`, `dispatch`). for the opcodes it does decode the JS decoder
enforces the same caps as the Swift codec: 1024 ops, 256
**utf-8 bytes** per id (not UTF-16 chars), 1 MiB per frame (inside the decoder,
not only at the island memory door), strict utf-8 (no U+FFFD substitution), a
`toggleClass` force byte of 0/1/2 only, and no trailing bytes. the `dispatch`
event-name grammar is the Swift codec's (it is the side that encodes and
decodes opcode 14); no JS dispatch decode exists to enforce it. attribute names
(`setAttr`/`removeAttr`) and style names
(`setStyle`) must match the codec grammar (`[-A-Za-z_:][A-Za-z0-9_.:-]*` and
`[A-Za-z_-][A-Za-z0-9_-]*` with a letter or `_`); the Swift encoder/decoder and
the JS decoder refuse empty or invalid names as malformed, and every op applies
under a per-op try/catch so one refused op never aborts the batch or skips the
after-patch hooks. the `webui_core.dom_apply` host door also scopes target
resolution to the calling module's mounted `[data-webui-island]` regions (only
regions whose `data-webui-island-state` is `mounted` enter the scope): an id
outside those regions (the page wrapper, another region, `body`,
`documentElement`) is refused, a nested `[data-webui-island]` region that is not
in the scope — its root and every descendant, whichever module it names — is
refused, and remove/replace/morph of the region root itself is refused; a
non-destructive op on the region root (the smoke feature's `setAttr` on its
region) still applies.

**bounded island memory:** the host and the artifact share one 64 MiB ceiling
(`ISLAND_MEMORY_CEILING` / `MemoryAllocator.maxBytes` / wasm-ld
`--max-memory=67108864`, 1024 pages declared in every artifact's memory
section). the `/ws` transport and the link shim refuse an inbound binary frame
over 1 MiB (the server's own inbound cap stays 128 KiB); `islandLinkSink` caps
channel 9 (network frames) at 1 MiB and the local channels 10 (log replay) / 11
(blob reply) / 12 (worker reply) at `ISLAND_MEMORY_CEILING`, so a local reply
above 1 MiB still delivers. `islandLinkSink` and `deliverBinaryToKernels`
check the payload and `islandOverCeiling` before and after `webui_alloc`, and
`islandBudgetExceeded` kills the module on a breach.

**shipped js comments:** the classic-script html-like comments (Annex B) — `<!--`
anywhere a token can start and `-->` at the start of a line (first line
included) — are line comments to the browser, the minifier and the prose guard
alike: `JSMinify` strips them, and `ProseGuard` reports them on the source and on
the minified output. both tools treat every javascript line terminator as a line
end — `\n`, `\r`, the `\r\n` pair, U+2028 and U+2029 — so a `-->` after any of
them opens a comment and the two line counters agree. a comment inside a template
`${ … }` hole is copied verbatim by the minifier (the hole is a nested expression
the emitter does not rewrite) and fails the prose guard on both sides, so it
cannot ship. a `/` after a keyword that cannot end an expression (`return`,
`typeof`, `case`, `throw`, `delete`, `void`, `new`, `in`, `else`, `do`, `yield`,
`await`, `instanceof`) is read as a regex literal by the prose guard, so
`return /<!--/;` is a pattern, not prose. a member access ends an expression: a
keyword-named property (`obj.return`, `obj?.in`, `obj . return`) is not a
preceder, so a `/` after it is division and a `<!--` there is reported.
contextual `of` is in neither list — the minifier lexes it as an identifier
(division after it), so the pair agrees and `for (x of /<!--/)` is reported
rather than silently passing the minifier. a `\` line continuation inside a
string or template still counts its line, so later findings keep their real
line number. a leading hashbang line (`#!…`) is skipped by the minifier like a comment
(node accepts it; no shipped payload carries one) and is ordinary code to the
prose guard.

**the wrapper-id post-condition:** a `replace` re-parses the fragment and
re-stamps the target id. if the replacement root's `id` differs from the target
id, `replaceElement` sets `id` on the replacement root and logs one warning per
id ("replacement for #id lacked id=… — re-stamped id on the replacement root");
a region id is never silently lost. a replacement that drops the previous
element's `data-component-id` logs one warning per anchor naming the lost routing
anchor. an empty replacement removes the element. an optimistic `replace`/`morph`
snapshots the element's outerHTML first and rolls it back after
`optimisticSettleMs` when no confirming frame arrives.

## fragment re-renders and `RenderContext`

`RenderContext` is the environment one render pass runs under: the `router`
(`EventRouter`), a `session` (`RenderSessionID`, default `.default`), the
localized environment components read, and the innermost error-boundary record.
it is a `@TaskLocal` (`RenderContext.current`). `RenderContext.resuming(_:session:)`
builds the context used for an event dispatch or a fragment render: it installs
the render environment and resumes the router's stored localized catalog for
that session, so a component re-rendered from a handler speaks the locale the
page rendered in. `WebUIServer` installs it with
`RenderContext.$current.withValue(...)` around every page render, every
`navigate` re-render, every `refresh` re-render and every `event` dispatch.

id minting is per session:

- a render pass is begun with `router.begin(session)` or `begin(session,
  preservingRegistrations:)`; a new page route uses `beginStrict(session)`
  (refusing a newcomer with a 503 at the session cap rather than evicting a live
  page). `begin` resets the session's mint counters so a re-render mints the
  same `i-<8 base36>` ids (one counter per session, starting at 0) and
  registration is the same idempotent dictionary write;
  `preservingRegistrations: true` (the `navigate` and `refresh` re-renders)
  keeps the session's handler and fallback tables and resets only the counters
  and LRU clock, so hand-wired registrations survive.
- `context.nextComponentID()` mints through the router's per-session counter
  (the counter value wrapped in an `IDToken`, spelled `i-<8 base36>`);
  `nextElementID()` is the parallel element-id counter. under an `@IDScope` an unnamed binding mints
  `scope.child(ordinal)` instead — the element's structural position, so two
  renders of one subtree address the same components and two instances cannot
  collide.
- an explicit id is a property of the control: its `data-component-id`/
  `data-event` pair ships on **every** render, inside a pass or not, and its
  page-build registration persists in the router — which is what lets a
  fragment re-rendered from inside a handler keep routing to the handler it was
  built with. inside a pass the handler registers under that id; outside one the
  pair still ships and `warnUnregisteredControl(_:element:)` names the id once.
  an unnamed binding outside a pass has nothing to mint or register with: it
  emits nothing and logs one warning. a duplicate component id in one pass, or
  two bindings on one element, warns once (only the last/first routes, as the
  warning says).

## server delivery: diffs, document attributes, `PageSubscription`

the server's re-render answers are shaped by the client's frame contract:

- a re-render that reproduces the page byte for byte sends no frame. for a
  non-full-page diff `diffFrame` returns `[]` when no tracked region changed —
  including a render whose **only** delta is `<html lang>`/`<html dir>`: the
  document-attribute change alone emits no `.document` frame because there is no
  update frame to accompany it. when at least one region changed and the
  document attributes also changed, the frames are `[.document(lang:dir:), .update(...)]`,
  document first. clearing a previously set `lang` or `dir` cannot be expressed
  on the wire and escalates to a full-page fallback. a full-page change answers
  with a full page or a soft patch of the page region when the page carries one
  (`WebUIServer.pageRegion`).
- `PageSubscription` turns a store commit into at most one patch: it drops a
  revision that is not newer than the last pushed one (out-of-order), calls
  `loop.patch(in: context)` on the render context it was built with, and pushes
  the resulting `PagePatch`. when the loop is busy (`patch` returns nil because
  another render is in flight) it calls `onBusy` so the caller can schedule a
  retry — the in-flight pass re-reads the revision before committing, so the
  busy notification itself needs no patch. **`onBusy` defaults to `nil`: a
  subscription constructed without one has no retry door and the busy revision
  is dropped silently.** pass `onBusy` when a committed revision must never be
  lost. `connect(for:)` returns `false` (nothing observed) when the store is at
  its observer cap; the caller decides what to answer.

## client-state bindings are not fragment patches

the four `data-bind-*` behaviors read the client state store, not the fragment
wire. a `state` frame (`WSOutgoing.state`) writes one path; every node bound to
that path updates in place. a fragment patch that inserts or replaces a bound
node re-establishes its binding in the same bind pass every other behavior
runs in, so a streamed row and a boot-time row behave alike. the `'attr'`
binding routes through the sanitizer's shared attribute guards (see the
fragment sanitizer above): `onclick`, `srcdoc`, `ping`, `javascript:` hrefs and
style urls from a state frame are refused before `setAttribute`, and the
`'style'` binding refuses a value matching the shared `STYLE_URL` check (it
removes the property instead of writing it). inside an island
region they are inert, like every other behavior (§19.1).

## engine-owned surfaces (not behavior vocabulary)

some surfaces write DOM and state but are deliberately **not** behavior keys — a
page never hand-writes them, and `.behavior(_:)` has no case for them:

- **`RuntimeConfig.devHUD`** — when a page sets it to `true`, the engine lazily
  fetches `/ui/webui-dev-hud.js` and mounts one overlay with frame timings, wasm
  memory, island/worker state and the last wasm trap's symbolized stack. the
  default (`nil`/`false`) ships no element, no timer and no request; the engine's
  only cost at boot is one comparison. `dev watch` serves that asset while it
  rebuilds.
  the HUD also listens for `dev-reload` on `document`: a `dev watch` rebuild
  posts `/__webui/dev-reload` (loopback + `X-WebUI-Dev: 1`, a dev-only server
  route) and the server broadcasts `{"type":"dev-reload"}` to every socket, so a
  connected page reloads itself with no second socket in the page. the message
  reaches the DOM through the dispatcher's last arm: **a message type the engine
  does not consume is re-emitted on `document` as a `CustomEvent` named for its
  type** — the HUD's one listener is `dev-reload`, and a production page (no HUD
  fetched) simply never subscribes.
- **canvas a11y mirrors** — the surface shim (`/ui/webui-abi-surface.js`)
  reconciles a non-visual tree inside a region's `[data-webui-a11y]` element
  (`.webui-a11y-mirror` with `data-webui-a11y="<role>"`) from the same frame the
  renderer painted; `CanvasA11yMirror` serializes that tree on the server. the
  mirror is bounded to the visible window: a 1M-row sheet mirrors only the rows
  the frame carries, not the sheet's model. `aria-activedescendant` tracks the
  active grid cell (`data-a11y-key` / `data-a11y-active`); document mirrors
  expose `role="document"` with heading/paragraph/list/code blocks. neither
  surface changes the behavior vocabulary or its dispatch set.

## the migration seam

Two engine hooks are the only client seam a consumer may use while adopting
the vocabulary, and both are temporary:

- `WebUIEngine.on.afterPatch(fn)` — called after a fragment patch applies.
- `WebUIEngine.on.ready(fn)` — called once the page is live, after the boot
  pass has settled (the feature shard's `install()` has run at init when a
  shard was linked, and the initial `apply(document)` has run), so a behavior
  never races the first patch.

They are supported through `2.10.0`, deprecated at `3.0.0`, and removed later.
App code must not register on them: they exist for migration and for framework
debugging, and a consumer still relying on one at `3.0.0` has a **capability
request** — a ledger row and a slice — not a supported seam.

## changing the vocabulary

1. add the behavior as a Swift type whose `AttributeRepresentable.name` is the
   attribute and whose `clientFeature` is its owning feature, and emit it through
   `.behavior(_:)`; add the token to `designer/assets/client-features.txt` when
   it is a new token, and regenerate the committed leaf tables with
   `swift run WebUITool assets --features-input designer/assets/client-features.txt …`;
2. add the row here;
3. the gate reads the canonical set from `designer/assets/client-features.txt`
   and the engine's attribute set from `designer/assets/webui-kernel.js` and
   `designer/assets/engine/features/*.js`, and compares both directions with
   this document; `BehaviorPrimitivesTests` also asserts every typed behavior
   attribute name appears here;
4. run `swift test --filter BehaviourVocabularyTests`; a new dispatch key also
   needs its binder registered so the engine-tree dispatch table stays in step;
5. ship it in a minor tag and name the attribute in the release note.

A new engine behavior with no row here is a bug, not a feature.
