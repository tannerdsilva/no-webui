# the behaviour vocabulary

The client engine applies consequences by reading `data-*` attributes. Every
attribute exists because a typed Swift value (`Behavior`) serialized to it —
never because someone typed the attribute by hand. This document is the
contract between the two halves: the engine reads exactly these names, and
`Tests/WebUITests/BehaviourVocabularyTests.swift` fails when the engine reads
an attribute this document does not name.

Two rules make the contract hold:

1. **typed values, not strings.** a component emits a behavior through
   `.behavior(_:)`, which derives the attribute from the Swift value. hand
   written `data-*` literals are forbidden (a string renderer may splice a
   behavior's `attributeText`, which is still the typed value).
2. **regions are component ids.** a behavior addresses the element it is
   attached to, or an element identified by `data-component-id`; it never
   picks an arbitrary CSS selector. the one exception is `FilterList`'s
   `source`, which names the field that carries the query and may be a
   selector or a bare id — a composer textarea a palette filters is a
   plain form control, not a component. the write-back's `data-filter-insert`
   target is always a bare id.

Islands are behavior-free (§19.1): markup inside `[data-webui-island]` is
render-only, and the engine does not run behavior consequences there. A
behavior attribute inside an island region is inert at boot and after a patch
alike. Local interaction inside a region is `[data-island-action]` instead —
the artifact's own reducer, not a behavior.

## two assets, one vocabulary

The runtime ships as two files. `webui-engine.js` carries the patch-survival
consequences — scroll follow, scroll memory, scroll-to, draft identity, focus
return, the dismiss stack, disclosure state, the theme choice — and applies them
before the first paint. `webui-engine-ext.js` carries the interaction
consequences and is fetched once at boot into the same dispatch table. The split
is an implementation detail: the names, the consequences and the readiness
contract are identical across the two, and `on.ready` fires only after the
extension settles (loaded or failed), so no behavior races the first patch. A
page whose extension request fails keeps the core consequences, warns once, and
stays functional — it never sees a second protocol or a second name.

## attributes the engine reads today

| attribute | read by the engine as | emitted by |
|---|---|---|
| `data-component-id` | the event-routing identity: dispatch resolves the nearest id-bearing ancestor, and a patch addresses the element by it | `.onClick`/`.onInput`/… modifiers, `controlAttributes(id:event:handler:)`, `.wire(…)` |
| `data-event` | the declared event name a component accepts; the runtime delivers only that event | the same modifiers |
| `data-optimistic` | the render-time prediction payload applied in the click's own turn | `.onOptimisticClick(predict:perform:)` |
| `data-prevent-enter` | `"false"` opts a form control out of enter-to-submit | form primitives |
| `data-no-restore` | opts a control out of fragment value/checked/caret restoration | form primitives; the typed door is `NoRestore` via `.noRestore(_:)` |
| `data-action` | the typed action identity of a descendant control (`family~verb~slots`); the engine reports it as `actionKey` on the event payload so a container handler decodes it | `.action(_:)` on a `DecodableAction`; read by `.onAction(_:id:on:)` |
| `data-dismiss` | the dismiss affordance a layer closes through (Escape and outside-click ordering); an open-stateful layer is armed only while its `data-open` holder is open | `Dismissible` and overlay components |
| `data-theme` | the theme the page roots at; the pre-paint prelude and the engine both write it | `WebUIDocument` prelude, theme switcher |
| `data-theme-choice` | a theme picker's mode; the engine reconciles `aria-pressed` and applies the choice | `WebUIShell`, theme picker components |
| `data-scheme` | the colour scheme the page roots at | the pre-paint prelude |
| `data-scheme-choice` | a scheme picker's mode (legacy spelling kept live) | `WebUIShell`, scheme pickers |
| `data-webui-key` | keyed reconciliation: the engine remembers a node's state by this key across patches | `.webuiKey(_:)` |
| `data-webui-transition` | `"off"` applies a patch synchronously, bypassing the view-transition wrapper | fragment patches / host policy |
| `data-webui-island` | mounts a wasm capability island by name | `IslandView<I>` (`Island`/`InteractiveIsland`) |
| `data-webui-island-resize` | `"true"` marks a resizable island | `IslandView<I>` for a conformer whose `resizes` is `true` |
| `data-webui-island-state` | the mount state the engine writes back (`mounted`, `unmapped`, …) | engine (written) |
| `data-webui-island-memory` | the bytes the host committed to an island's linear memory after instantiate and after each frame — observability only, never read back | engine (written) |
| `data-webui-gfx` | a canvas surface the graphics shim binds (`signature`, or an island canvas); its presence is what lazy-loads `webui-abi-gfx.js` for a page | `WebUISignature`; `CanvaWorkspace` |
| `data-gfx-island` | the island name whose wasm module paints a `data-webui-gfx` canvas when the canvas is not a descendant of its region; the clipboard bridge uses it to find the sheet door (`webui_sheet_call`) | `SheetsLite` (engine read) |
| `data-sheet-status` | the status line the sheet clipboard bridge writes (`copied n rows`, `pasted`, `clipboard denied`) after a Meta+C/Meta+V over a canvas whose island exports the sheet door | engine (written) |
| `data-gfx-events` | opts a `data-webui-gfx` canvas into the client ABI's unified host events (`pointer`/`wheel`/`resize`/`action` channels); a canvas without it keeps the legacy 28-byte `CanvaInputFrame` | `CanvaWorkspace` (engine read) |
| `data-webui-editor` | marks an editor surface (the island name is the value); its presence is what lazy-loads `webui-abi-editor.js` for a page. the shim binds a hidden `textarea` inside it as the IME proxy, draws the caret and selection on the `data-doc-overlay` canvas from the island's model geometry, and batches the minted `DocStep`s to the room | `DocsLite` (engine read) |
| `data-doc-canvas` | the canvas an editor island paints its document into (the document display list) | `DocsLite` |
| `data-doc-overlay` | the canvas the editor shim paints the caret, the selection and remote carets on — model geometry, never a DOM measurement | `DocsLite` (shim painted) |
| `data-doc-proxy` | the hidden `textarea` the browser composes into; the shim commits it once, at `compositionend` | `DocsLite` (shim read) |
| `data-doc-room` / `data-doc-peer` | the editor's collaboration room and the tab's peer id | `DocsLite` |
| `data-doc-caret` / `data-doc-words` / `data-doc-digest` / `data-doc-meta` / `data-doc-remote` | the editor's status line: caret `block:offset`, word count, the first eight hex digits of the canonical document digest, block/character counts and the remote-peer count (shim written) | engine (written by the editor shim) |
| `data-webui-pump-drained` | how many continuations `webui_pump()` has drained for a capability kernel — observability only | engine (written) |
| `data-webui-args` | the island's mount payload: `{"input": …}` for a string island, the base64 `{"frame": …}` for a typed one | `IslandView<I>` |
| `data-island-input` | binds an input to an island region for local re-render | island input binding |
| `data-island-action` | the local action a control fires: `webui_dispatch_event` reduces that region's state and patches only it, with no websocket frame | `.islandAction(_:)` on an `InteractiveIsland` |
| `data-webui-state` | the client-state value the engine writes for a bound element | engine (written) |
| `data-webui-status` | the connection-status chip mount point | engine (written) |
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
| `data-virtual-list` | marks a virtualized list's scroller; the binder reads the row geometry/count from the same element and paints the visible window. the geometry is `VirtualViewport`'s (the window arithmetic in `WebUIWire`); `LazyVStack` is the shipped non-virtualized list | the host's virtualized list (derived from `VirtualViewport`) |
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
| `data-webui-extension` | marks a sandboxed extension host; the runtime wires an iframe only when its rendered sandbox is exactly `allow-scripts` (no `allow-same-origin`, no top navigation, no popups) and mints a `MessageChannel` port only after an opaque-origin hello from that frame | `ExtensionHostView` |
| `data-ext-id` | the extension's slug: the hello must name it, and the two page sinks are keyed by it | `ExtensionHostView` |
| `data-ext-capabilities` | the grant list, space separated — `readDocument`, `writeSelection`, `notify`. a method outside the list, or outside the closed vocabulary, is refused and counted | `ExtensionHostView` (from `ExtensionManifest`) |
| `data-ext-state` | the connection state the runtime writes: `idle`, `connected` or `refused` | engine (written) |
| `data-ext-refused` | why the runtime refused to wire the container: `same-origin`, `no-scripts`, `over-granted`, `bad-src`, `bad-id`, `no-frame` | engine (written) |
| `data-ext-denied` | how many undeclared rpc calls this extension has made | engine (written) |
| `data-webui-extension-output` | the page-declared sink `writeSelection` writes into: text by `textContent`, markup through `WebUIEngine.sanitize` | page author |
| `data-webui-extension-status` | the page-declared status line `notify` writes into (text only) | page author |

## the canonical behavior vocabulary

These are the names the behavior layer introduces (S2/S3). They are normative:
the engine reads exactly these spellings, and `AttributeRepresentable.name` is
where each is declared. No aliases — two names for one consequence is a dead
control.

| behavior | attribute(s) | value |
|---|---|---|
| `ScrollFollow` | `data-follow` | `bottom` (stick while at the bottom, release on upward movement) or `off` |
| `ScrollFollow` (state) | `data-follow-state` | `away` while the reader is detached — the state that shows the jump control (engine-written). evaluated on every patch kind, including appended and streamed-text batches; first bind evaluates the mount position |
| `ScrollKey` | `data-scroll-key` | a per-region key whose scroll position survives a patch |
| `ReadingKeys` | `data-reading-keys` | presence on a focusable (`tabindex="0"`) scrolling region: `ArrowUp`/`PageUp` scroll it, `Home`/`End` go to the top/the bottom, and `Escape` returns to the live tail only while no layer is open. deliberately not a plural of `data-scroll-key` — that name remembers an offset across a patch, this one moves the offset from the keyboard |
| `SelectionQuote` | `data-selection-quote` | `<component-id>|<label>` on a region a reader may quote from: a non-collapsed selection wholly inside it raises the engine's floating pill (its text is `label`), and activating the pill sends `{payload: <selected text>}` to `component`. the label must not contain `|`. one pill serves the page (a reader has one selection); it hides on scroll, resize, collapse, or a selection that leaves the region |
| `ScrollTo` | `data-scroll-to` | the element id to scroll to, with the 1.4 s flash contract; an empty value scrolls the document to the top |
| `ScrollTo` (flash) | `data-scroll-flash` | presence while the scroll-to target flashes (engine-written, removed after 1400 ms) |
| `DraftIdentity` | `data-draft-id` | the draft key a control's unsubmitted value is remembered under. **pairing:** the same control may also carry `data-draft-value`, the server-rendered text (`DraftSeed`). on a patch that changes the identity the seed wins — it replaces the field's value and rewrites the store under the new key — because the reader's unsubmitted text belonged to the old draft. on a patch that keeps the identity the reader's keystrokes and the store are left alone, and an empty field still restores from the store. **clear on submit:** a control carrying both `data-clear-on-submit` and this attribute has its store entry (`webui-draft:<identity>`) removed when the form submits, so the replacing patch that answers the submit cannot refill the field from the store — the control and the store are cleared together |
| `DraftSeed` | `data-draft-value` | the server-rendered draft text that seeds the field when the identity changes (see the pairing above). read inside the draft binder — not its own dispatch key. an empty seed clears the field on an identity change, and a seed with no identity on the control is inert: the engine iterates `[data-draft-id]` only |
| `FocusReturn` | `data-focus-return` | the id to return focus to after a patch (empty = the element itself). activation — a click, or `Enter`/`Space` — on an element carrying the attribute records the id it names, keyed by the element's own id, and the record is only strings, so it survives the element's removal; after a patch, an element that carried the attribute and no longer resolves hands focus to the id it named (the "closed by a server round-trip" path, not Escape). covers `button` as well as `[tabindex]`: a focused button replaced by its own region patch is restored by id like any non-input that carries one. **inside a `.modal-overlay` the declaration on the close control wins over the engine's pre-dialog memory** (the control that held focus before the dialog): after the dialog goes, focus goes to the declared id **while that id still resolves**, and the memory is the fallback when it does not. the declaration is read when focus enters the overlay, so a close control needs no id of its own for this to work |
| `FocusInto` | `data-focus-into` | the id to focus inside a region a patch has just inserted or replaced (empty = the region itself). the binder takes focus only while the live one is vacant (`body`/null) or sits **outside** the region — a field the reader is already using inside it is never yanked. a target with **no intrinsic focusability** (`div`, `section`, the region itself) gets `tabindex="-1"`, the same door `data-skip-to` uses, so naming a `div` is not a dead promise; a target that is focusable on its own — `a[href]`, `button`, `input`, `select`, `textarea`, `[tabindex]` — is focused and stamped with **nothing**, because `-1` would take it out of the tab order it already belongs to. runs in the bind pass (boot, and after every patch that inserts or replaces the region); the `data-focus-return` restore runs after that pass, so a focus-return declaration wins when both would fire |
| `FocusOnAppear` | `data-focus-on-appear` | presence; focus the element and put the caret at the end when it appears — on boot when it is already rendered, and after a patch that inserts or replaces it (a new-chat composer, a form fragment). the guard is stricter than `data-focus-into`'s and deliberately narrower: focus is taken only when **nothing** holds it (`body`/null), so a reader mid-field is never interrupted by a re-render. `preventScroll` keeps a boot-time bind from moving the document. precedence: `data-focus-into` wins when both sit on the same element, and `data-focus-return` wins over both (it restores after the bind pass) |
| `DismissStack` | `data-dismiss` | presence marks a layer; the engine orders Escape and outside-click. **arming:** when the element's open state lives on itself (`data-open`) or on a drawer root that names it (the ancestor whose id a `data-drawer-toggle` in that ancestor's subtree names — a `.drawer` and its `.drawer__panel`), it is a layer only while the holder carries `data-open`: it registers when the holder opens and unregisters when it closes, through one `MutationObserver` on `data-open`. without any holder (a toast, a permanently visible dismissible) the bind-time registration is unchanged, so Escape and outside-click behave exactly as before |
| layer open state | `data-open` | presence while a client-owned panel is open (engine-written). CSS keys on `[data-open]` — never on a class — and the attribute's absence is the closed state. `.combo__panel` is hidden unless it carries the attribute: the field's focus opens it, typing keeps it open, and a selection, `Escape` or an outside click closes it. `.drawer` is the same state one level up: below 860px the root is off-canvas unless it carries the attribute, and the drawer's scrim, its close control and any host `data-drawer-toggle` flip it without a round-trip. not a dispatch key: the binders write it, `closeLayer` clears it |
| `AnchorPlacement` | `data-anchor` | `<side> <align> <offset> <flip> <padding>` — the declared placement the extension resolves against the viewport at open time and on scroll/resize. `side` is `top`/`bottom`/`left`/`right` or the logical `leading`/`trailing` (resolved under the anchor's direction), `align` is `start`/`center`/`end`, `offset` is the gap in css pixels, `flip` is `flip`/`none` (whether the side may change on overflow; the layer always shifts inside `padding`), and `padding` is the viewport collision padding. the CSS path uses `anchor-name`/`position-anchor`/`position-area` with `flip-block`/`flip-inline` try-fallbacks; the JS fallback resolves the same declaration when anchor positioning is unavailable |
| anchor target | `data-anchor-to` | the id of the element a placed layer resolves against. absent, the engine uses the trigger that opened it (a cursor-anchored layer uses the pointer instead) |
| `OverlayTrigger` | `data-overlay-trigger` | the id of the placed layer a click toggles. the toggle is client-side: the click's frame dispatch is suppressed, so a `data-component-id` on the same element never hears it. an empty value resolves the layer as the trigger's next `data-anchor` sibling, which is the id-less dropdown's shape. the binder also owns `aria-haspopup`, `aria-controls` and `aria-expanded` on the trigger |
| `OverlayHover` | `data-overlay-hover` | the id of the placed layer a hover group shows on hover/focus and hides on leave/blur. travel between the trigger and the panel does not dismiss it — one grace window covers both halves of the group |
| `OverlayContext` | `data-overlay-context` | the id of the placed layer a right click opens at the pointer. the layer carries `data-anchor` for its side/offset/flip policy; the pointer replaces the element anchor |
| overlay open class | `data-overlay-open-class` | space-separated class tokens the engine toggles on the layer's parent while the layer is open — the shape a component whose paint keys on a wrapper class (`.dropdown--open`) needs without a css change |
| cascade link | `data-submenu-for` | the item id a nested menu panel belongs to. the panel is the item's next sibling; hovering or `ArrowRight` opens it, `ArrowLeft` closes it, and the safe triangle keeps it open while the pointer travels diagonally toward it. read inside the cascade binder — not its own dispatch key |
| overlay active item | `data-active` | presence on the item the menu's `aria-activedescendant` names (engine-written; cleared when the layer closes). the typeahead and arrow walk write it |
| overlay strategy | `data-webui-anchor-mode` | `css`, `js` or `cursor` — which resolver placed the layer (engine-written). a probe reads it to prove the supported path did not silently fall back |
| overlay layer | `data-webui-layer` | `popover` or `positioned` — how the layer was promoted (engine-written). `popover` means the native `popover="manual"` Top-Layer path; `positioned` is the explicit fixed-position fallback |
| `SplitPane` | `data-split-pane` | the root a sash divides, with its geometry declared on the same element: `data-split-orientation` (`horizontal`/`vertical`), `data-split-ratio` (the leading pane's percent), `data-split-default` (double-click reset), `data-split-min`/`data-split-max`, and `data-split-storage` (persist under `webui-split:<key>`). `data-split-grip` is the focusable separator: pointer drag with capture, arrows move it 16 px, `Home`/`End` go to the constraints, a double-click resets, and `data-split-collapse` (`leading`/`trailing`) toggles `data-split-collapsed` and restores the prior ratio. `data-split-ratio`/`data-split-collapsed`/`data-split-dragging` are engine-written |
| `VirtualList` | `data-virtual-list` | a virtualized list's scroller, with `data-virtual-count`, `data-virtual-item-height`, `data-virtual-overscan` and `data-virtual-page-height` on the same element. the sizer is capped at the page height and the `data-virtual-window` layer is translated so the scrollbar remains a continuous map of the whole list; only the visible rows plus overscan exist, in `data-virtual-row` shells the binder recycles (updating `data-virtual-index`, `aria-posinset`/`aria-setsize`, and any `data-virtual-label` from `data-virtual-format`) rather than recreating. `WebUIVirtualList` (the component that used to emit this shape) was removed in `12.0`; the window arithmetic is `VirtualViewport`, and `LazyVStack` is the shipped non-virtualized list |
| `DrawerToggle` | `data-drawer-toggle` | the id of the drawer root a control opens and closes. a click flips `data-open` on `#<id>` with no round-trip: opening moves focus into `.drawer__panel` (its first focusable, else the panel itself through `tabindex="-1"`), and closing returns focus to the toggle that opened the drawer. `preventDefault()` always, so an anchor toggle never navigates; at 861px and wider the control is inert and the drawer keeps its static rail form. the drawer's own scrim and close control carry the attribute too |
| `Reorder` | `data-reorder` | the hidden input id the engine writes the new order into |
| `Clipboard` | `data-copy` | text to copy (empty = the element's own text). a copy control inside a `<summary>` takes the activation: the click copies and does **not** toggle the disclosure — the binder's `preventDefault()` is what keeps the two consequences apart. **the toast reports what happened:** `Copied` only when the write landed — `navigator.clipboard.writeText` resolved, or, on a host with no Clipboard API, the legacy `execCommand('copy')` returned true. a rejected `writeText` toasts `Copy failed` and is **not** retried through the legacy path (a refusal is an answer, not a fallback trigger), and a host where neither path works toasts `Copy failed` too. **multi-mime:** when the element also carries `data-copy-rich`, the binder writes one `ClipboardItem` carrying `text/plain` (the `data-copy` value) plus the richer type; a host without `ClipboardItem`, or one that rejects the type, falls back to `writeText` (and then to `execCommand`), so the plain half always lands |
| `Clipboard` (rich) | `data-copy-rich` | the second representation, `<mime>\|<payload>` — `text/html\|<b>hi</b>`, `text/markdown\|# hi`. the prefix must match `text/*`; a value whose prefix is not a mime is a `text/html` payload verbatim, so a caller with only html need not spell the prefix. read inside the copy binder — not its own dispatch key |
| `DragSource` | `data-drag-source` | the group whose id-bearing direct children are draggable. a `dragstart` on such a child records the drag (`application/x-webui-drag` plus `text/plain` = the child id) and marks it `data-dragging`. the child needs an id — an id-less child is not a drag item |
| `DropTarget` | `data-drop-target` | the group this container accepts. while a drag from the same group is over it, the engine prevents the default (so the drop fires), marks the target `data-drop-active`, paints one fixed-position drop line (`.webui-drop-line`) at the insertion point between id-bearing children, and auto-scrolls the nearest scrollable ancestor while the pointer sits within 28px of the container's top/bottom edge. a drop moves the dragged child to that point; a target naming another group is ignored |
| `DropTarget` (order) | `data-drop-input` | the hidden input a drop writes the group's arrangement into: one json object, `{"<container-id>": ["<child-id>", …]}`, followed by a `change` event — the same wire `Reorder` uses. read inside the drop binder — not its own dispatch key. absent, the drop still moves the card locally |
| drag state | `data-dragging` | presence on the child being dragged (engine-written; removed on drop or dragend) |
| drop state | `data-drop-active` | presence on the target the drag is over (engine-written; removed on leave, drop or dragend) |
| `TableEnhance` | `data-table-enhance` | `sort`, `filter`, or `sort filter` |
| `TableEnhance` (filter) | `data-table-filter` | the filter input inside the enhanced region (engine-read) |
| `FilterList` | `data-filter-list` | presence (the region's own `input`) or the field that carries the query — a selector or a bare id, for a field outside the region. the items `[role=option]` / `[role=menuitem]` / `.command-palette__item` inside the region are filtered by case-insensitive substring, hiding non-matches. a source that does not resolve is inert. **token form:** the value is `prefix\|source` when the region declares a token prefix (`FilterList(source:token:)`, e.g. `/\|#composer`; a prefix with no source is `/\|`, so the two parts are never ambiguous). the query is then the last whitespace-delimited token **before the field's caret** with the prefix stripped, the panel carries `data-open` only while that token starts with the prefix, and a selection replaces that whole token — prefix included — with the template's output. an empty/whitespace token, or one without the prefix, closes the panel and leaves every item visible. a value with no `\|` is the whole-field form above, byte-identical to 2.17.0. **the keyboard half:** the gated form is a menu driven from the field — while the panel is `data-open` and a row is highlighted, `Enter` inside the source field selects that row and never reaches the form (a composer that submits on `Enter` inserts the command instead of sending the half-typed one), and `ArrowDown`/`ArrowUp` move the highlight over the **visible** rows only. the highlight is `data-highlight` on the one lit row plus `aria-activedescendant` on the field naming it; it is established on the first visible row when the panel opens or the query changes, cleared when the panel closes or a row is selected, and never written for the whole-field form |
| `FilterInsert` | `data-filter-insert` | the id of the field a selected item is written into. read inside the filter binder — not its own dispatch key |
| `FilterTemplate` | `data-filter-template` | the text an inserted selection takes; `{value}` is the item's trimmed text, every occurrence replaced. **pairing:** a template with no insert is inert, an insert with no template is inert — the three filter write-back attributes are one consequence |
| `FilterClear` | `data-filter-clear` | presence: before the insert, the engine strips the run of non-whitespace immediately before the destination's caret — the token the reader was typing — and inserts at that point. `selectionStart`/`selectionEnd` place the insert; a field without selection support appends |
| `SkipTarget` | `data-skip-to` | the id a skip link moves focus to |
| `TickingLabel` | `data-reltime` | ms epoch; the relative-time ladder paints the label |
| `TickingLabel` (elapsed) | `data-started` + `data-elapsed` | ms epoch + presence; the elapsed clock paints `floor(s/60):SS` |
| `Disclosure` | `data-preserve-open` | presence marks a `<details>` whose `open` state survives a patch |
| `InlineEdit` | `data-inline-edit` | presence; local edit entry (no round-trip), save through the server |
| `InlineEdit` (mode) | `data-editing` | presence while the control is in local edit mode (engine-written) |
| `Clipboard` (toast) | `data-webui-toast` | the engine-owned toast element a copy consequence mounts (engine-written) |
| `Roving` | `data-roving` | presence; one tab stop for the group, arrow keys move it. **the group counts only kids a reader can reach:** a kid that is not rendered — `display:none`, `visibility:hidden`, zero client rects, or inside a collapsed `<details>` (`content-visibility:hidden`, measured with `checkVisibility` where the engine has it) — is skipped by both the tab stop and the arrow walk, so collapsing the bucket that holds the active row leaves the group reachable. the skipped kids still carry an explicit `tabindex="-1"`, so re-opening the bucket cannot add a second tab stop. a group with **nothing** rendered (a combo panel before its first open is `display:none`) keeps the full set: the mount-time tab stop has to exist before the panel is shown |
| `Scrollspy` | `data-scrollspy` | presence; the container whose sections the nav highlights |
| `ThemeChoice` | `data-theme-choice` | the chosen mode. **`aria-pressed` is the theme-selected contract:** exactly one button of the toggle carries `aria-pressed="true"`, it tracks `<html data-theme>`, and the engine reconciles it on boot and on every press. hosts key their sheets on `[aria-pressed="true"]` (or the root `data-theme`), never on a server-only class. no-JS/first-paint limitation: the server renders all three `false` and the boot press corrects it |
| form semantics | `data-autogrow`, `data-clear-on-submit` | presence; autogrow, clear on submit |
| form semantics (enter) | `data-submit-on-enter` | the three-value vocabulary: bare (the `SubmitOnEnter()` default, `legacy`) — `Enter` without `Shift` submits a single-line control and a `textarea` stays exempt; `plain` — `Enter` submits and `Shift+Enter` inserts a newline; `meta` — `Meta`/`Ctrl`+`Enter` submits and plain `Enter` inserts a newline. **the one attribute where value and presence do different jobs:** bare is the legacy rule every existing page already has, and a textarea opts in by value, never by presence. an IME composition (`isComposing`, or `keyCode === 229`) never submits in any mode, and `data-prevent-enter="false"` opts out in every mode |
| form semantics (number) | `data-clamp` | `min,max` — the accepted numeric range |
| upload destination | `data-upload-into` | the typed destination as a **relative directory**: `attachments` or `docs/x` (no scheme). the engine composes `<directory>/<name>` into `X-Upload-Path`, and the route's `200 {path}` answer is authoritative |
| upload name template | `data-upload-name-template` | optional filename template the engine resolves before composing the path: `{name}`, `{ext}`, `{ts}`, `{seq}`; unknown tokens stay literal. read inside the upload binder — not its own dispatch key |
| upload route | `data-upload-to` | the route the engine posts the body to (`/upload` by default) |
| upload (chunked) | `data-upload-chunk` | the slice size in bytes for the resumable transport: presence switches the zone from one `POST` to `init`/`PATCH`/`complete` against `data-upload-to` (clamped to `[1024, 1048576]`, default 65536). a chunk is the unit a killed connection costs — the client re-`init`s and continues from the offset the server kept, and the file's digest is sent at completion. read inside the upload binder — not its own dispatch key |
| upload (chunk state) | `data-webui-upload-id`, `data-webui-upload-sha256`, `data-webui-upload-paused` | a chunked tray row's session id, the server-verified digest it completed with, and the presence-of-pause mark (engine-written). the pause control flips `data-webui-upload-paused` and stops the next slice; `Resume` continues from the store's offset |
| upload picker opt-out | `data-no-upload-pick` | presence on a subtree inside a zone: a click there never opens the file picker — for controls that live inside a container zone |
| upload (drag state) | `data-upload-active` | presence on the zone while a drag is over it (engine-written, empty value). cleared on `dragleave` only when the pointer truly exits — a leave whose related target is still inside the zone keeps the mark, so crossing the zone's own children never flickers; cleared on `drop` and on a document-level `dragend` (a real `dragend` fires on the drag SOURCE, so the zone never hears it directly). `dragover` stays prevented either way: the affordance is additive, and the sheet styles it with `[data-upload-active]` |
| upload (tray) | `data-webui-upload-tray` | the tray the transport mounts and owns (engine-written) |
| file save | `data-webui-save` | presence on a control that saves a served resource. `data-save-from` names the url (an `href` is the fallback), `data-save-name` the suggested filename. the File System Access picker opens first and the fetch is written through `createWritable`, so a multi-MB asset never exists as one array; a host without the picker (or a refused one) falls back to an `<a download>` click. `data-save-state` records what happened: `saved`, `fallback`, `cancelled` (engine-written) |
| file open | `data-webui-open` | presence on a control that opens a file into a drop zone. `data-open-into` names the zone (a selector; absent, the nearest `[data-upload-into]` ancestor). the picker's `File` goes straight to the zone's uploader — including the chunked one — so a desktop open and a drag-drop share one transport; a host without the picker clicks the zone's `<input type=file>`. `data-open-state` records `opened`, `fallback`, `cancelled`, `unavailable` (engine-written) |
| upload (state) | `data-webui-upload-state` | a tray row's state: `uploading`, `done`, `error`, `cancelled` (engine-written) |
| `BindText` | `data-bind-text` | the client-state path whose value becomes the element's text content. bound once at bind time with the current value, then on every write to exactly that path — a `state` frame or any host `State.set` updates the node in place, with no fragment patch and no re-render. the path is dotted (`user.name`) and read through the store's prototype-denying lookup, so `__proto__`/`constructor`/`prototype` resolve to nothing |
| `BindAttr` | `data-bind-attr` | `attribute:path` — the attribute the binder writes from that state path. an empty state value removes the attribute (no stale `title=""`). several pairs may ride one attribute, comma-separated (`title:user.name,aria-label:user.label`), because an element carries only one `data-bind-attr` |
| `BindStyle` | `data-bind-style` | `property:path` — one inline-style property (`color`, `--meter-fill`) written from that state path; an empty value removes the property, so the element's own stylesheet rule is in charge again. comma-separated pairs allowed |
| `BindClass` | `data-bind-class` | `class:path` — a truthy state adds the class token, a falsy one removes it. `false`, `0`, `""` and the strings `"false"`/`"0"` are falsy, because a `state` frame carries strings and `"false"` must not read as a set class. comma-separated pairs allowed |

## modified clicks

a click on a wired component is delivered whatever modifiers it carries — the
engine attaches `shiftKey`/`ctrlKey`/`altKey`/`metaKey` (only when pressed) to
the click payload, so a container handler can implement shift-range selection
and cmd/ctrl multi-select on the same `data-event="click"` declaration. the one
place the browser keeps the default is a native `<a href>`: cmd/ctrl opens a new
tab and shift a new window, so a modified click on a real link bails out before
`preventDefault()`. a link with `download`, a `#` fragment or `target="_blank"`
keeps its own bailout as before; a modified click on any other element —
button, div, id-less anchor — is dispatched.

## the declarative keymap

a page declares its shortcuts as typed values in `RuntimeConfig(keymap:)`
(`Keymap`/`KeyChord`/`Mod` in `WebUIWire`); the boot meta carries them as one
compact table and the engine matches a keydown **synchronously**, in the same
task, calling `preventDefault()` before any frame is queued. a match sends a
`keymap` event frame — `{action, key, code, shiftKey, …, repeat, isComposing}` —
to the binding's component, where `.on(.custom("keymap"), id:)` receives it.

`Mod.primary` is the platform-relative accelerator: command on macOS, control
elsewhere. the table carries `primary` unresolved and the engine resolves it
from the page's `platform` hint (`"macos"`/`"other"`), falling back to the
browser's own platform, so one page serves both conventions. matching is an
**exact** modifier set — a chord with shift does not fire on a press without it.
a keydown that is part of an IME composition (`isComposing`, or the legacy
`keyCode === 229`) never matches and is never dispatched — a composition key is
input for the IME, not a shortcut or an app keystroke — and a keydown inside
`[data-webui-island]` never matches either: an island owns its own keys.

the upload rows' transport — the headers, the route's json shape, the tray's
DOM and class contract — is `Documentation/UPLOAD.md`.

## client-state bindings are not fragment patches

the four `data-bind-*` behaviors read the client state store, not the fragment
wire. a `state` frame (`WSOutgoing.state`) writes one path; every node bound to
that path updates in place. a fragment patch that inserts or replaces a bound
node re-establishes its binding in the same bind pass every other behavior
runs in, so a streamed row and a boot-time row behave alike. inside an island
region they are inert, like every other behavior (§19.1).

## engine-owned surfaces (not behavior vocabulary)

two Phase 6 surfaces write DOM and state but are deliberately **not** behavior
keys — a page never hand-writes them, and `.behavior(_:)` has no case for them:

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
- **canvas a11y mirrors** — `CanvasA11yMirror` serializes a non-visual tree
  (`.webui-a11y-mirror` with `data-webui-a11y="<role>"`), and the graphics shim
  reconciles it from the same frame the renderer painted. the mirror is bounded
  to the visible window: a 1M-row sheet mirrors only the rows the frame carries,
  not the sheet's model. `aria-activedescendant` tracks the active grid cell;
  document mirrors expose `role="document"` with heading/paragraph/list/code
  blocks. neither surface changes the behavior vocabulary or its dispatch set.

## the migration seam

Two engine hooks are the only client seam a consumer may use while adopting
the vocabulary, and both are temporary:

- `WebUIEngine.on.afterPatch(fn)` — called after a fragment patch applies.
- `WebUIEngine.on.ready(fn)` — called once the page is live; with the split
  engine it fires after the extension asset settles (loaded or failed), so a
  behavior never races the first patch.

They are supported through `2.10.0`, deprecated at `3.0.0`, and removed later.
App code must not register on them: they exist for migration and for framework
debugging, and a consumer still relying on one at `3.0.0` has a **capability
request** — a ledger row and a slice — not a supported seam.

## changing the vocabulary

1. add the behavior as a Swift type whose `AttributeRepresentable.name` is the
   attribute, and emit it through `.behavior(_:)`;
2. add the row here;
3. add the name to `BehaviourVocabularyTests.canonical` — the gate pins this
   document against that set. add it to the suite's `dispatched` set **only**
   when the attribute is its own `BEHAVIORS[...]` key: the gate also asserts
   the engine's dispatch keys equal `dispatched`, so a parameter attribute read
   inside another binder (`data-upload-name-template` is read by the upload
   binder) would make that assertion red;
4. run `swift test --filter BehaviourVocabularyTests` — the gate compares the
   engine's attribute set with this document in both directions;
5. ship it in a minor tag and name the attribute in the release note.

A new engine behavior with no row here is a bug, not a feature.
