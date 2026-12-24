# High-level shell components — building a no-webui "powered app"

Session 2026-09-19: built a 4-column app shell (nav rail, two side panels, a
main content column) entirely from NEW high-level no-webui components — no
host-side raw `Div`/`Button`/class strings. The goal: no-webui should enable
"as complex and sophisticated web ui as possible, with as little swift code as
possible", and a host app should lean on it maximally.

## The components (the library side)

`Sources/WebUIDesignSystem/WebUIShell.swift` and `WebUIAppShell.swift` (link
and `import WebUIDesignSystem`; `WebUI` does not re-export it), with CSS for each in
`designer/assets/design-system.css`:

| component | purpose | key params |
|---|---|---|
| `WebUIAppShell` | page-level landmark frame | `brand`, `navigation: @ViewBuilder`, `header: @ViewBuilder` (defaulted; tagline / theme toggle / locale switch, inside `<header>` before the nav), `footer: @ViewBuilder` (defaulted, renders only when non-empty), `content: @ViewBuilder` (trailing); emits `<a class="skip-link" href="#main">`, `<header>`, `<nav aria-label="Primary">` only when non-empty, `<main id="main" tabindex="-1">`, `<footer>` |
| `WebUISidebar<ItemID>` | nav rail or full sidebar | `items:[WebUISidebarItem]` (`id`, `label`, `icon`, `badge`, `href`), `activeID`, `id`, `style:.full/.rail`, `header`, `onSelect: OutcomeHandler?`; item `href` → renders `<a>`, otherwise a `<div>` with `renderedID(item.id)` |
| `WebUISegmentedControl<ItemID>` | single-select tabs w/ counts | `items:[WebUISegmentedItem]` (`id`, `label`, `count`), `selectedID`, `id`, `size:WebUISegmentedControlSize?` (`.sm/.md/.lg`), `onSelect: OutcomeHandler?` |
| `WebUISearchField` | labelled search input | `placeholder`, `id`, `value`, `ariaLabel`, `onInput: OutcomeHandler?`; typed doors take `target: DOMTarget` |
| `List<ItemID>` (`List.Item` rows) | selectable rows | `items` (`id`, `title`, `subtitle`, `meta`, `icon`), `selectedID`, `id`, `onSelect: OutcomeHandler?` |
| `WebUIComposer` | docked composer | `placeholder`, `inputID`, `id`, `disabled` (default `false`), `ariaLabel`, `onSubmit: OutcomeHandler?`, `onAttach: OutcomeHandler?`, `clearOnSubmit` (default `false`), `submitOnEnter: SubmitOnEnterMode?` (`.plain` = Enter sends / Shift+Enter newlines, `.meta` = Meta/Ctrl+Enter, `.legacy` = bare hook), `hint` |
| `WebUIPanel` | titled side panel | `title` (a non-empty title becomes the `<section>`'s `aria-label`), `subtitle`, `id`, `edge:.leading/.trailing/.none`, `actions:[ViewNode]`, `content` |
| `WebUIThemeToggle` | system/light/dark switch | no params; engine-driven `[data-theme-choice]`, labels resolve from `WebUIStrings` (`theme`, `themeSystem`, `themeLight`, `themeDark`) through `RenderContext.currentStrings` |
| `WebUIEngineStatus` | live connection chip | no params; two states (`connected` / `reconnecting`), engine drives `data-webui-status` |

```swift,body
let tabs = WebUISegmentedControl(
    items: [
        WebUISegmentedItem(id: "chat", label: "Chat", count: 3),
        WebUISegmentedItem(id: "files", label: "Files"),
    ],
    selectedID: "chat",
    id: "shell-tabs",
    size: .md
)
```

Other shell pieces in `Sources/WebUI/` and the design system:

- `Drawer(target:title:class:style:onDismiss:content:footer:)` (`Sources/WebUI/Drawer.swift`) —
  the headless dialog surface; `DrawerStyle.plain` emits no classes, and
  `DrawerStyle.drawer` (in `WebUIDesignSystem`) lands the sheet's slots.
- `Dismissible` (`Sources/WebUI/Dismissible.swift`) — a view that renders a
  close/remove affordance; conformers `WebUIToast`, `WebUIBanner` and
  `WebUIAttachment` take `.onDismiss { me, _ in [me.remove()] }`. with no
  handler wired every dismissible's close is still a wired click control; only
  the toast keeps the static `data-dismiss` marker (the `data-toast-expire`
  fallback fires its `button[data-dismiss]`), every other `dismissMarker` is
  empty — no `data-dismiss` attribute.
- `WebUISheetTable` (`WebUIDesignSystem`, over `WebUIWorkspaces.SheetSession`) —
  the server-rendered interactive sheet-grid component; see
  `references/interactive-table-recipe.md` for its cell-region contract.

Compose with `TabView`/`WebUITree`/`Button`/`WebUIBadge`/`WebUIEmptyState` and
`ProgressView(value: 0.4).progressViewStyle(.circular)` for the rest. Layout
stacks (`HStack`/`VStack`/`ScrollView`) are fine in the host; raw `Div`/`Button`
are not.

## The app shell frame (`WebUIAppShell`) + the 4-column composition

`WebUIAppShell` (`Sources/WebUIDesignSystem/WebUIAppShell.swift`) is the
page-level landmark frame: a skip link, a `<header class="app-shell__header">`
(brand + optional `header:` slot + a `<nav class="app-shell__nav" aria-label="…">`
only when `navigation` renders something), a `<main id="main" tabindex="-1">`
and an optional `<footer>`. it emits the landmarks and the skip link for you —
no hand-written `header`/`nav`/`main`/`footer` markup, and the `main` id comes
from the typed anchor door (never `.id("main")`).

```swift,body
let shell = WebUIAppShell("Acme", navigation: {
    Link("Home", href: "/")
    Link("Docs", href: "/docs")
}, header: {
    WebUIThemeToggle()
}, footer: {
    Text("Acme Labs")
}) {
    VStack(spacing: 3) {
        Heading("Runbooks", level: .h1)
        Text("hello")
    }
}
```

put the 4-column composition inside `content:`

```text
WebUIAppShell("Acme", navigation: { /* nav links */ }) {
    HStack(spacing: 0) {
        WebUISidebar(items: railItems, activeID: active, id: "nav-rail", style: .rail).stretch() // ~72px
        WebUIPanel(title: "Chat", subtitle: count, edge: .leading) { search + segmented + list }
            .frame(width: .px(280)).stretch()
        VStack(spacing: 0) {
            ScrollView { threadBubbles }.id("chat-thread").fill().frame(maxWidth: .percent(100))
            WebUIComposer(placeholder: "Message", inputID: inputID, id: "chat-bar",
                          onSubmit: submit, clearOnSubmit: true, submitOnEnter: .plain).padding(3)
        }.fill()
        WebUIPanel(title: "Workspace", subtitle: n, edge: .trailing) { TabView + WebUITree }
            .frame(width: .px(320)).stretch()
    }
    .fill()
}
```

Give a shell root `.fill()` so it takes the remaining space and owns its scroll
regions; the sizing doors come from `Sources/WebUI/Modifiers.swift`:

- **the workspace split.** `WebUISplitView(presentation: .workspace)` is the
  borderless fill split (`.split-view--workspace`: no border, no radius,
  `flex: 1 1 0` + `height: 100%`, transparent background; the horizontal split
  stacks below 48rem) — use it for a resizable workspace region instead of
  hand-writing fill overrides on two panels. `.split-view__pane--leading` is
  ratio-sized (`flex: 0 0 calc(var(--split-ratio) * 1%)`), the trailing pane
  takes the rest, and the sash is the engine's `data-split-pane` binder
  (pointer drag, arrow-key resize, double-click reset, `localStorage`
  persistence under `webui-split:<storageKey>`; `collapsible:` adds one toggle).
- `.fill()` — grow on the main axis, shrink below content size, stretch across
  the cross axis, and drop the `min-width`/`min-height` floors
  (`flex: 1 1 0%` + `align-self: stretch`).
- `.stretch()` — the fixed-size counterpart: `align-self: stretch` without
  growing, keeping `min-width`/`min-height: 0` (a 220px sidebar that still spans
  the row's full height).
- `.frame(width:height:minWidth:maxWidth:…)` takes typed `CSSLength` values
  (`.px(280)`, `.percent(100)`, `.rem(…)`); there is no `.width("280px")`
  string modifier, and `.maxWidth("100%")` is not a door.

## Interaction contract (what makes the round-trip work)

- **Container handler + bare-item ids.** Each of the sidebar/list/segmented
  self-wires ONE handler on its container through the package door
  `wiredControlAttributeList(id:event:outcome:)`: the root carries the routing
  pair (`data-component-id` / `data-event`), the handler is registered under the
  caller's `id`, and every row gets a DOM `id` from `renderedID(item.id)` (the
  **bare item id**, not `<listid>-item-…`) plus the sheet's
  `.sidebar__item > * { pointer-events: none }` so `event.target` = the row.
  The handler dispatches on `event.targetID` (`event.string("targetId")`, the
  clicked element's `id`). A hand-rolled container uses the public modifier
  doors instead: `.on(.click, id: outcome:)` / `.onClick(id:outcome:)` /
  `.control(id:on:perform:)` (`Sources/WebUI/Modifiers.swift`,
  `ConcreteModifiers.swift`). This keeps the target id clean and avoids
  per-row handlers.
- **`replaceElement` consumes the patched node.** Any re-rendered region must
  re-carry its routing anchor. So a fragment-targeted element must be the
  component's own root or a persistent wrapper. `WebUI`'s control wiring
  (`Sources/WebUI/ControlWiring.swift`, `controlRouting`) ships the routing pair
  for an explicit id on every render — inside a handler's fragment render
  included — and an unnamed binding mints through the render pass (`c0`, `c1`,
  … outside an `@IDScope`). The page-build registration persists in the router,
  so routing survives re-renders.
- **Composer fragment.** `WebUIComposer`'s `<form>` gets both `id="<id>"` (so
  `FragmentUpdate(id:"chat-bar")` can address it) and the routing pair
  (`wiredControlAttributeList(id:event: .submit, outcome: onSubmit)`). The
  textarea carries `name="message"`; the submit handler is an `OutcomeHandler`
  and reads `event.string("message")`. Pass `clearOnSubmit: true` to put
  `data-clear-on-submit` on the textarea (a form descendant, never the root):
  the clear is **server-owned** now (the `forms.js` shard is deleted) — keep a
  `FormSubmission(clearOnSubmit: ["message"])` in the page state, call
  `submit(...)` on the submit, render the cleared control under
  `renderedID(_:field:)` (a fresh id per generation is a fresh clean-morph
  control key, so the empty value lands even while focused) and stamp
  `data-focus-on-appear` when `refocuses(_:)` is true.
- **Fresh input id per composer render.** With `inputID: nil` the composer
  mints a fresh id per render (`mintedRenderToken()`), so the runtime's
  input-state preservation can't restore a sent message into the cleared box.
  Pass an explicit `inputID` only when the box must keep identity across
  renders.

## Escaping check (bites every generated-HTML component)

After writing a `render(into:)` body (or a component `body`) that concatenates
HTML, confirm the served page has no literal source fragments:
```bash
curl -s http://127.0.0.1:PORT/ | grep -c htmlEscape        # want 0 (besides JS source)
grep -n 'htmlEscape(manifest' Sources/WebUIServer/Extensions/ExtensionManifest.swift | head | od -c
```
A doubled backslash (`\\(htmlEscape…` / `\\"`) emits literal text. `write_file`
does NOT double backslashes (`od -c` proves single `\`), so double backslashes
indicate the authored content. Prefer multiline `"""` strings to avoid `\"`.

## Verification recipe (host app)

1. `cd ~/workspace/no-webui && swift build` (re-embeds `design-system.css` via
   `WebUIBuildPlugin`) then `swift package plugin showcase
   --allow-writing-to-package-directory` if you changed the showcase.
2. `cd <your-app> && swift build` (the path dependency picks up the new
   components + CSS).
3. Serve auth-disabled on two fresh ports that don't collide with any running
   instance: `<your-app> serve --port 8198 --web-port 8199`.
4. Verify in a browser under a **dark** color-scheme (assert the body
   background is `rgb(6,9,16)` before screenshotting) — dark mode is automatic.
5. Confirm the search-field computed `padding-left` is `36px` (2.25rem) — if
   it's `12px` the reset `:not()` chain is clobbering it (add `:not(.search-field__input)`).
6. Confirmed the render token is baked into the served page's `webui-config`
   meta (`{"renderToken":"…"}`).

## Composer round-trip — VERIFIED WORKING (2026-09-19)

The interactive submit round-trip works end-to-end against a live host
gateway. Earlier "403 / gateway gate" and "composer broken" observations were
**artifacts of browser instrumentation, not a real defect**: a raw-shell
`curl -H "Upgrade: websocket"` probe 403s at the upgrade gate (`/ws`), and
overriding `window.WebSocket` in the browser (to capture `send`) corrupts the
runtime's socket state, so the runtime stops transmitting (no server dispatch,
sockets close with code 1006). Both are test-harness confounds.

The faithfully-working path (verified in a CLEAN, uninstrumented browser
context):
1. `config.renderToken` is baked into the `webui-config` meta
   (`{"renderToken":"…"}`) and read by the engine at boot.
2. The runtime connects to `/ws`, socket reaches readyState OPEN, and
   `wsClient.isConnected()` is true. `handleEvent` processes the form `submit`
   (it `preventDefault`s).
3. Submitting sends `{"type":"event","component":"chat-bar","event":"submit",
   "data":{"message":"…"},"token":"<renderToken>"}`; the server resolves the
   render token to the render session that minted it and runs the registered
   handler. The thread appends the user message + "thinking…" status and the
   composer clears.

Verified clean-context result: `sent` carries the tokenized submit, thread =
`"you\n<msg>\nthinking…"`, composer value `""`.

Pitfall for future tests: never inject a `WebSocket`-crafting init script into
the MCP page to "observe" sends — it breaks the runtime. Create a fresh
`browser.newContext()` page (no init script) and drive it directly, or assert
on DOM effects (thread content, composer cleared) rather than intercepted
frames.

## Showcase demo section

The shell demos live in `Sources/WebUIBlocks/ShowcasePage.swift` (the
`ShowcasePage` view): a `section(.shell)` block with one `demoCard(...)` per
component. Regenerate with `swift package plugin showcase
--allow-writing-to-package-directory` (or `--output <path>`).
