# Interactive, server-re-rendered components in no-webui

Recipe for components whose region is **re-rendered by the server** in
response to a user event (sort, select, expand, filter). Verified against
`WebUITable` and the smoke page at 70052d3. Complements the SKILL.md
*Interactivity (Swift handlers, server round-trips)* section — that one is the
condensed contract, this is the worked detail.

## The two surfaces, and which one proves interactivity

- **`showcase.html` is STATIC.** `Sources/WebUIShowcase/ShowcaseGenerate.swift`
  renders `ShowcasePage(state: ShowcaseState())` under a throwaway
  `RenderContext(router: EventRouter())` with `includeRuntime: false` — no
  engine script, no config meta, no `/ws` backend. Anything "interactive"
  shown in that artifact is a *markup reference only* (it looks right, does
  not round-trip). A live showcase runs through `WebUIShowcase --serve`
  (`WebSceneItem.stateful` + `WebApp`), default :9092. Still vision-verify the
  static artifact in both themes.
- **The live proof surface is the smoke page** (`Sources/WebUISmokeTest/`,
  `SmokePage.swift` + `main.swift`): a real NIO HTTP + `/ws` server, a
  `WebApp` with `@WebSceneBuilder`, `SmokeState` and `OutcomeHandler` closures.
  Prove interactivity here, via `swift package --disable-sandbox plugin gate
  fullstack-smoke` (raw-WS node driver, spawns a FRESH server per run) or
  `swift package --disable-sandbox plugin dev serve` (manual play — note state
  accumulates across your WS probes on a long-lived server; a second select-all
  click may toggle *off*).

## The five load-bearing facts

1. **`replaceElement` CONSUMES the patched node.**
   the kernel's (`webui-kernel.js`) fragment patcher does `replaceChild(fragment, el)` — the
   element you patch is destroyed and swapped. So any node re-rendered by the
   server must re-carry its routing anchor, and the anchor must live on a
   *persistent wrapper* that is NOT the patch target — or the patched node must
   be the component's own root that re-emits its binding on re-render (which is
   how `WebUITable` patches with `me.update(...)` / `me.replace(with: ...)`).
2. **Use the stable-ID door.** An unnamed binding (`RenderContext` absent)
   mints an id through the render pass (`c0`, `c1`, …), which only stays valid
   if the element is never patched. For re-rendered regions use an id-carrying
   door (`Sources/WebUI/Modifiers.swift`, `Sources/WebUI/ConcreteModifiers.swift`):
   `.on(_:id:outcome:)`, `.onClick(id:outcome:)`, `.control(id:on:perform:)` or
   `Element(_:control:)` / a `ControlBinding`.

   ```swift
   .on(.click, id: "interactive-table") { event in
       // mutate state, then answer .refresh or .fragments([…])
       let target = event.targetID ?? ""
       guard target.hasPrefix("interactive-table-") else { return .refresh }
       return .refresh
   }
   ```

   It registers the handler under a **caller-chosen** `ComponentID(seed: id)`
   and emits `data-component-id="interactive-table" data-event="click"` — the
   exact pair the engine's event delegation keys on, so routing works
   identically to the minted id, but it survives re-render. The handler type is
   `OutcomeHandler` (`@Sendable (EventData) async throws -> HandlerOutcome`),
   with cases `.fragments([FragmentUpdate])`, `.refresh`, `.navigate(to:replace:)`,
   `.redirect(to:replace:)`, `.reload`, `.state(path:value:)`, `.response(_:)`,
   `.fail(code:message:fallback:)` (`Sources/WebUIWire/HandlerOutcome.swift`).
   The `.onClick(id:perform:)` door wraps a zero-arg/`RefreshAction` body in
   `.refresh`.

   `WebUITable<RowID>` goes further: its fluent typed handlers
   (`onSort`, `onSelectAll`, `onSelect`, `onToggleExpand`) self-wire the
   derived controls under readable ids from the table's `id`
   (`{id}-sort-{col}`, `{id}-select-all`, `{id}-select-{row}`, `{id}-expand-{row}`)
   and hand the handler `(me: ElementRef, col: Int | row: RowID)` with an
   `OutcomeHandler` answer:

   ```swift
   WebUITable<SmokeRow>(
       headers: ["Service", "Region", "p95"],
       rows: rows,
       id: "interactive-table",
       sortableColumns: [0, 1, 2],
       sort: (col.index, asc ? .ascending : .descending),
       selectable: true,
       rowIds: sorted.map { $0.id },
       selectedRows: selected,
       expandedRows: expanded,
       rowDetails: details
   )
   .onSort { me, column in
       var next = state
       next.sortColumn = column              // MUTATE FIRST (fact 5)
       state = next
       return .fragments([me.replace(with: tableHTML(state))])
   }
   .onSelect { me, rowID in … return .fragments([me.update(table(state))]) }
   ```

   `WebUISheetTable` (`Sources/WebUIDesignSystem/WebUISheetTable.swift`) is the
   sheet-grid twin: `WebUISheetTable(id:session:rows:columns:selected:label:)`
   over a `WebUIWorkspaces.SheetSession`, with
   `.onSelect { me, address in … }` (`SheetCellSelectHandler =
   @Sendable (ElementRef, CellAddress) async throws -> HandlerOutcome`). It is a
   typed `role="grid"` with `aria-rowindex` on the rows and `role="gridcell"` +
   `aria-selected` on the cells (`label:` adds the grid's `aria-label`). A
   static render ships one root region and no per-cell ids; when `onSelect` is
   wired every `<td>` is its own token region
   (`IDToken(seed: id).child("cell").child(row).child(column)`, plus
   `data-ref`) and the handler decodes `event.targetID` through the render-time
   `[String: CellAddress]` map — a selection move patches the two moved cells
   (~205 B on a 14×6 sheet) instead of the whole table.

3. **Single container handler, dispatch on `targetId`.** `WebUITable` puts ONE
   `data-component-id` on the `<table>` (`wrapped: true` adds an outer
   `.table-wrap` div that carries no routing pair) and dispatches the clicked
   element's `id`
   (`event.targetID`, from `event.data["targetId"]`) to `onSort`/`onSelectAll`/
   `onSelect`/`onToggleExpand`. Its sortable header spans and checkbox spans
   carry `data-key-activate` (Enter/Space takes the click path), the select-all
   `aria-checked` is the **intersection** of `selectedRows` with `rowIds`
   (`true` / `false` / `mixed`; empty `rowIds` reads `false`), and `label:` puts
   an `aria-label` on the `<table>`. Don't give every row/column its own
   handler.
   For a hand-rolled container, give interactive targets stable ids and switch
   on the suffix:

   ```swift
   .on(.click, id: "interactive-table") { event in
       let target = event.targetID ?? ""
       let p = "interactive-table-"
       guard target.hasPrefix(p) else { return .refresh }
       // MUTATE FIRST (see fact 5), then render the patch from post-state
       switch target.dropFirst(p.count) { … }
   }
   ```

   `pointer-events: none` on any glyph SVG (sort arrow, chevron) so the
   click resolves to the labeled control carrying the id, not the `<svg>`.

4. **Server is source of truth.** Click payloads carry NO form state — the
   runtime does not echo `checked` back. So selection/expansion/sort state
   MUST live server-side (`SmokeState`, a `Store`-backed `ShowcaseState`, or
   equivalent) and be re-emitted by the render on every re-render:
   `tr--selected`, `tr--expanded`, `aria-sort`, `aria-checked` (including
   `mixed` for partial select-all), `aria-expanded`. The CSS state rules must
   also win the cascade over the stripe/hover rules (`.table tbody
   tr.tr--selected` carries the raised specificity — see
   `references/pitfalls-and-debugging.md`).
   Verify the state visually with a **computed-style re-measure** on the live
   element, not just a WS-frame assertion.

5. **Mutate state BEFORE rendering the patch.** The handler runs with the
   state as it was at event time. If you render the patch from pre-mutation
   state, every update lags exactly one click (an off-by-one). The bug
   looked like "my sort/expand never applies." Pattern:

   ```swift
   var next = state                     // mutate a copy (or the store binding)
   next.apply(target)                   // MUTATE
   return .fragments([me.replace(with: tableHTML(next))])
   ```

```swift,body
struct RecipeRow: Hashable, Sendable {
    let id: String
    let service: String
    let region: String
    let p95: String
}
let recipeRows = [
    RecipeRow(id: "api", service: "API", region: "us-east", p95: "42ms"),
]
let recipeTable = WebUITable<String>(
    headers: ["Service", "Region", "p95"],
    rows: recipeRows.map { row -> [any View] in
        [Text(row.service), Text(row.region), Text(row.p95)]
    },
    id: "interactive-table",
    sortableColumns: [0, 1, 2],
    selectable: true,
    rowIds: recipeRows.map { $0.id }
)
```

## The server-side table + filter behaviour (14.0 hardening)

the old `table.js` / `filter.js` shards are deleted; the sort/filter semantics
and the filter-panel (combo/palette) state are now **server values** in
`WebUIServer` (`Sources/WebUIServer/TableFilterBehaviour.swift`), all public:

- **`TableBehaviour`** — one table's server state: `sort: TableSortState?` and
  `query: String`; `sortClick(column:)` (one header click → the next sort state,
  ascending/descending toggle), `filter(_:)`, `ariaSort(column:)`,
  `isHidden(rowCells:)`, `order(rowCells:)` (visible rows in incoming order,
  sorted by the active column), and the `orderedRows(_:cells:)` /
  `renderedCells(_:)` helpers.
- **`TableSort` / `TableSortState` / `TableSortDirection`** — the numeric-aware
  cell compare (case-insensitive text fallback), the active column + direction,
  and the `aria-sort` value string.
- **`TableFilter`** — the case-insensitive substring match and the row-text join.
- **`FilterPanel`** — the combo/palette panel state: `prefix`/`template`/
  `clearsQuery`, `value`/`caret`/`highlight`/`isOpen`, the `prefix|source` token
  gate (`split(_:)`, `token`, `gated`, `query`, `resolvedCaret`),
  `visible(labels:)`, `input(_:labels:)`, `step(_:labels:)`,
  `select(item:labels:)`, `insertion(item:in:caret:)`,
  `firstVisible(_:keeping:)`, `syncOpen()`, `dismiss()`.
- **`BehaviourPatch`** — the patch door over the one fragment path (`replace`
  overloads for a String id and a typed `DOMTarget`).

the pattern: the handler mutates the store (a `TableBehaviour` / `FilterPanel`
value), then answers a fragment patch rendered from the post-state; the patched
region's controls carry stable ids so the clean morph keeps the focused filter
field's caret. `WebUITable` still hands you the typed `.onSort { me, column in
… }` / `.onSelectAll` / `.onSelect` / `.onToggleExpand` doors above — the
behaviour value is what the rows are sorted and filtered with.

## Gate bookkeeping when you touch the smoke page

- **`Plugins/WebUIGatePlugin/WebUIGatePlugin.swift` pins the EXACT
  interactive count** (`interactiveCount == 50`, asserted by `==`). Adding
  or removing a `data-component-id` on the smoke page REQUIRES updating
  that number or the `gate smoke` rung fails. The 50 are 22 routed components
  (3 counter controls + 2 progress controls + 1 echo input + 1 column menu +
  1 table root binding (the table dispatches its sort/select/expand controls
  through the root) + 6 chart bars + 1 upload form + 1 island re-render button +
  3 glove calendar header nav buttons + 1 tappable stat card + 1 glove reset
  control + 1 header-bearing drop zone) plus 28 wired calendar day buttons
  (4 weeks × 7) = 50. Count it off the
  served page rather than trusting this paragraph:
  `curl -s http://127.0.0.1:9123/ | grep -o 'data-component-id=' | wc -l`.
- **`AGENTS.md`** has a pitfall note "smoke pins the interactive count" that
  spells out the expected count — keep it in sync with the plugin.
- **`designer/fullstack-smoke.mjs`** addresses the table root by its pinned
  test hook and dispatches derived controls' dom ids as `targetId`; it does not
  pin the count, so the strict `==` pin in `gate smoke` is the one that bites.

## Quick verification ladder for an interactive change

1. `swift build` (asset plugin re-embeds CSS; confirm a new/changed selector
   actually made it into the generated `Assets+Generated.swift` by `grep`).
2. `swift test` (new unit tests for the emitted markup/ids; parallel is the
   default — no serial flag).
3. `swift package --disable-sandbox plugin gate fullstack-smoke` — raw-WS
   round-trips on a FRESH server; the strongest proof the server logic +
   stable-id routing work.
4. `swift package --disable-sandbox plugin gate smoke` — page signatures + the
   pinned interactive count + served bytes == source.
5. `node designer/browser-smoke.mjs` — real DOM invariants + screenshots.
6. Vision pass on the SMOKE PAGE in BOTH themes (it's the live surface): a
   fresh context with the color scheme set per theme, and read the computed
   `background-color` immediately before each full-page shot (a full-page shot
   right after switching the scheme can capture the stale theme).

## Known pitfalls that bit during this work (see `references/pitfalls-and-debugging.md` for
the one-liners)

- Missing leading dot on a BEM modifier (`tr--selected` vs `.tr--selected`)
  = a type selector that silently matches nothing; build + tests pass, the
  state never styles. Check computed style on the live element.
- A reset/base rule with many `:not(…)` chains out-specifies component
  classes — exclude the component classes from the base rule and verify
  computed styles on raw AND classed controls.
- Swift labeled-arg order = declaration order; long design-system inits fail
  with "argument X must precede argument Y" — read the init first.
- No nested string literals inside a ternary inside an interpolation
  (`"<tr\(c.isEmpty ? "" : " class=…")>"` breaks the parser) — hoist the
  attribute fragment into a `let`.
- Smoke-page shell (gutter, card padding/rhythm) is page-scoped through the
  page's own `@StyleScope` catalog (`SmokeStyle` in `SmokePage.swift`), NOT in
  `design-system.css` — the `.smoke*` classes live there.
