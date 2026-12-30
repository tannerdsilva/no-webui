# WebUIChart — charting

server-rendered charts for the swiftui-for-web stack. two targets make up the
chart product:

- **`WebUIChartSpec`** — the chart itself: the value grammar (`ChartSpec`,
  `ChartMark`, `Plottable`), the scale and layout math, the pure
  `ChartSpec.resolve(widthOverride:) -> ResolvedChart` solver, the SVG emitter,
  the `WUI1` binary codec, and the `ChartIsland` capability island. it imports
  only `WebUIWire`, so it is Foundation-free and compiles into both a host build
  and an embedded wasm artifact. `WebUIChart` re-exports it (`@_exported import`),
  so `import WebUIChart` names the whole surface.
- **`WebUIChart`** — the host view: `Chart`, which adds what needs a live
  `EventRouter` (the `.onSelectMark` / `.onSelectMarkHit` handlers) and
  `.island()`. it is a facade — construction, configuration, and geometry all
  live in `WebUIChartSpec`.

a chart is a **declaration**, not a builder: `Chart` wraps one `ChartSpec` (an
array of `ChartMark`, one `ChartConfig`, an optional id, an optional accessible
name) and renders it as **inline SVG** inside a `<figure class="chart">` — no
canvas, no client-side charting library, no network fetch. the design goal is a
modern Swift Charts surface (typed marks, log/epoch scales, selection,
`foregroundStyle(by:)` series, axis label formats) with a first-class web
output format. everything the emitter writes goes through the same security
invariants as the rest of the framework: attribute/text escaping, sanitized ids,
no comments or scripts in the payload.

## the `Chart` view — five doors

every door produces the same value; pick the one that matches the data's shape.

```swift
struct Sale: Sendable { let month: String; let amount: Double }

let sales = [
	Sale(month: "jan", amount: 42),
	Sale(month: "feb", amount: 61),
]

// 1. marks-first: an explicit array (empty by default).
let empty = Chart()
let pie = Chart([
	.sector(angle: .value("share", 44), category: "ios"),
	.sector(angle: .value("share", 31), category: "android"),
])

// 2. one mark per element.
let bars = Chart(sales) { d in
	.bar(x: .value("month", d.month), y: .value("sales", d.amount))
}

// 3. several marks per element.
let layered = Chart(sales) { d in
	[
		.area(x: .value("month", d.month), y: .value("sales", d.amount)),
		.line(x: .value("month", d.month), y: .value("sales", d.amount)),
		.point(x: .value("month", d.month), y: .value("sales", d.amount)),
	]
}

// 4. layers: any number of mark arrays, concatenated in order.
let againstTarget = Chart(
	layers: sales.map { .line(x: .value("month", $0.month), y: .value("sales", $0.amount)) },
	[.rule(y: .value("target", 50))]
)

// 5. the spec door: wrap an already-declared chart.
let declared = Chart(ChartSpec([
	.bar(x: .value("month", "jan"), y: .value("sales", 42)),
], id: "jan"))
```

there is **no chart result builder**. `ChartMark` is not a `View`, and a
`[ChartMark]` array is the composition unit, so an array literal, a `map`, and a
`for` loop all compose the same way — and `Div` inside a chart, or a mark inside
a `VStack`, is a compile error rather than silently vanished markup. a chart
with no marks renders the designed empty state (`.chart--empty`), not a blank
box.

`Chart` conforms to `View` — and `View` refines `BufferRendering` — so the full
figure is its `markup` (an `UnsafeMarkup`, not a `String`). the 1.x spelling
`render() -> String` is **deprecated**; a caller that needs a string reads
`.markup.html`.

## marks — nine static factories

one `ChartMark` value type, a closed nine-case `ChartMarkPayload`, and one
static factory per geometry. **geometry options are factory parameters** — the
signature is the documentation, and an option a geometry does not have cannot be
spelled.

```swift
// bars: vertical from the baseline, vertical floating, horizontal floating.
let bars = [
	ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 42)),
	.bar(x: .value("month", "feb"), yStart: .value("low", 8), yEnd: .value("high", 21)),
	.bar(xStart: .value("from", 2), xEnd: .value("to", 9), y: .value("queue", "etl")),
	.line(x: .value("month", "jan"), y: .value("sales", 42), interpolation: .monotone,
		lineStyle: ChartLineStyle(width: 2, dash: [6, 4]), symbol: .circle, symbolSize: 4),
	.area(x: .value("month", "jan"), y: .value("sales", 42), stacking: .normalized,
		gradient: .fade(.c3)),
	.area(x: .value("month", "jan"), yStart: .value("low", 8), yEnd: .value("high", 21)),
	.point(x: .value("month", "jan"), y: .value("sales", 42), symbol: .diamond, size: 5),
	.rect(x: .value("hour", "09"), y: .value("day", "mon"), intensity: 0.7),
	.rect(xStart: .value("t0", 1), xEnd: .value("t1", 3), yStart: .value("v0", 2), yEnd: .value("v1", 6)),
	.rule(y: .value("target", 50)),
	.rule(y: .value("band", 12), xStart: .value("from", 0), xEnd: .value("to", 6)),
	.rule(x: .value("launch", "mar")),
	.rule(x: .value("cutover", 3), yStart: .value("low", 0), yEnd: .value("high", 9)),
	.sector(angle: .value("share", 44), category: "ios", innerRadiusRatio: 0.55, angularInset: 1.5),
	.radar([("speed", 8), ("reliability", 6), ("cost", 4)], series: "eu"),
	.radial(value: 72, of: 100, series: "cpu"),
]
```

| factory | geometry | notes |
|---|---|---|
| `.bar(x:y:width:stacking:cornerRadius:)` | vertical bar from the baseline | orientation is inferred: a categorical `y` with a numeric `x` is a horizontal bar |
| `.bar(x:yStart:yEnd:width:cornerRadius:)` | vertical floating bar | waterfall steps, iqr boxes, min–max spans; always unstacked |
| `.bar(xStart:xEnd:y:height:cornerRadius:)` | horizontal floating bar | a range on `x` against a band `y`; always unstacked |
| `.line(x:y:interpolation:lineStyle:symbol:symbolSize:)` | connected series line | six interpolations; an optional inline symbol per vertex |
| `.area(x:y:interpolation:stacking:gradient:symbol:symbolSize:)` | baseline-filled / stacked / normalized area | `gradient:` takes a typed `ChartGradient` |
| `.area(x:yStart:yEnd:interpolation:gradient:)` | ranged band | confidence/error band; always unstacked |
| `.point(x:y:symbol:size:)` | scatter point or sized bubble | six shapes plus `.none` |
| `.rect(x:y:intensity:cornerRadius:)` | band × band (or band × value) heatmap cell | `intensity` in `0…1` drives `fill-opacity` |
| `.rect(xStart:xEnd:yStart:yEnd:intensity:cornerRadius:)` | continuous 2D interval rectangle | data-space heatmap cell |
| `.rule(y:xStart:xEnd:lineStyle:)` | horizontal reference line, or a bounded segment | an error bar / whisker when both `x` bounds are given |
| `.rule(x:yStart:yEnd:lineStyle:)` | vertical reference line, or a bounded segment | a range rule when both `y` bounds are given |
| `.sector(angle:category:innerRadiusRatio:angularInset:)` | pie / donut sector | per-mark hole and gap win over the chart-level values |
| `.radar(_:series:)` | one closed polygon over labelled axes | `[(label, value)]` or `[RadarAxisValue]`; needs ≥ 3 axes |
| `.radial(value:of:series:)` | concentric gauge arc | a *stroked* ring: track + value arc + centered percentage; clamps over/under 100% |

every position is a `PlottableValue`: `.value("label", 42)` (number),
`.value("label", "Q1")` (category), `.epoch("label", 1_767_225_600)` (UTC epoch
seconds), or `.value("label", ChartEpoch(1_767_225_600))`. the three plottable
kinds — `.number(Double)`, `.timestamp(UInt64)`, `.category(String)` — are
statically disjoint, so a `UInt64` count cannot be read as a date by accident.
a consumer domain enum plots directly when its raw value is a `String`:

```swift
enum Quarter: String, ChartPlottable { case q1, q2, q3, q4 }

let quarterly = Chart([(Quarter.q1, 12.0), (Quarter.q2, 18.0)]) { d in
	.bar(x: .value("quarter", d.0), y: .value("units", d.1))
}
```

### universal mark metadata

these chain onto any mark, because they are about the mark's appearance rather
than its geometry:

```swift
let decorated = ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 42))
	.foregroundStyle(.c2)              // a typed ChartColor
	.foregroundStyle(by: "atlas")      // a series key: palette slot + legend
	.opacity(0.8)
	.annotation("launch", position: .top)
	.tooltip("january sales")
```

`.foregroundStyle(_:)` takes a `ChartColor` — never a free-form CSS string.
`.foregroundStyle(by:)` assigns the mark to a series, which is the grouping key
the legend, the foreground scale, and stacking all read. `.annotation(_:position:)`
adds an escaped `<text>` label; `.tooltip(_:)` overrides the hover text the mark
would otherwise derive from its value.

## one family per chart

a chart declaration paints as **one family**. when its marks mix families, the
resolver picks the highest-precedence family any mark carries — `radar > radial
> sector (the resolver's .polar family) > cartesian` — and drops every mark of
any other family from the geometry rather than painting it out of place. a
declaration with no marks renders the empty state.

the drop is observable, not silent: `ResolvedChart.droppedMarkCount` counts the
excluded marks (one unit per `ChartMark`, whatever its payload carries) and
`ResolvedChart.droppedFamilies` lists the distinct excluded families in
declaration order (empty when nothing was dropped). both fields, `ResolvedChart`
and the `ChartSpec.resolve(widthOverride:)` solver are **`package`** access
(diagnostics for the in-package emitter and tests, not consumer API).

## configuration — the twenty `ChartConfigurable` modifiers

configuration is one protocol, `ChartConfigurable`, with twenty `consuming`
modifiers defined once over `chartSpec`. `ChartSpec` and the host `Chart` both
conform, so the pure declaration and the view cannot drift apart in spelling,
argument order, or defaults.

```swift
struct Sale: Sendable { let month: String; let amount: Double }
let sales = [Sale(month: "jan", amount: 42), Sale(month: "feb", amount: 61)]

let configured = Chart(sales) { d in
	.bar(x: .value("month", d.month), y: .value("sales", d.amount))
}
.chartTitle("Quarterly sales")
.chartXScale(.categorical(domain: ["jan", "feb"]))
.chartYScale(.linear(domain: 0...80))
.chartXAxis(AxisConfig(labelFormat: .automatic, tickCount: 2))
.chartYAxis(AxisConfig(labelFormat: .numberCompact, axisLabel: "units"))
.chartForegroundStyleScale(["atlas": .c1, "boreas": .c2])
.chartXDomain(0...2)
.chartYDomain(0...80)
.chartLegend(LegendConfig(position: .bottom))
.chartSelection(SelectionConfig(axis: .x, value: .category("jan")))
.chartXSelection(.category("jan"))
.chartYSelection(.number(42))
.chartInnerRadius(0.55)
.chartAngularInset(1.5)
.chartDonutCenter(.custom(value: "1.2k", label: "total"))
.chartTooltips(false)
.chartHeight(320)
.chartAspectRatio(2)
.chartID("sales")
.chartAccessibilityLabel("Bar chart of quarterly sales")
```

| modifier | effect |
|---|---|
| `chartTitle(_ title: String)` | a title above the plot; empty renders none |
| `chartXScale(_:)` / `chartYScale(_:)` | pin the scale family (and optionally its domain) |
| `chartXAxis(_:)` / `chartYAxis(_:)` | position, label format, grid/ticks, tick count, explicit ticks, axis label |
| `chartForegroundStyleScale(_ mapping: [String: ChartColor])` | series name → color, consulted before the automatic palette |
| `chartXDomain(_:)` / `chartYDomain(_:)` | pin a numeric domain |
| `chartLegend(_ legend: LegendConfig)` | legend position (`.automatic`, `.top`, `.bottom`, `.leading`, `.trailing`, `.hidden`) |
| `chartSelection(_ selection: SelectionConfig?)` | the rendered selection, on either axis |
| `chartXSelection(_:)` / `chartYSelection(_:)` | the same, spelled per axis |
| `chartInnerRadius(_:)` / `chartAngularInset(_:)` | polar hole and sector gap (a per-mark value wins) |
| `chartDonutCenter(_:)` | the donut hole's content: `.automatic`, `.custom(value:label:)`, `.hidden`; `.automatic` formats totals above 9,999 compactly (`124.8k`, `10k`) and keeps smaller totals exact |
| `chartTooltips(_ enabled: Bool = true)` | hover tips; **on by default** |
| `chartHeight(_:)` / `chartAspectRatio(_:)` | the plot's design height (default 320) and viewbox ratio (default 2) |
| `chartID(_:)` | the stable id interactive routing references |
| `chartAccessibilityLabel(_:)` | the accessible name, overriding the inferred one |

## scales and axes

- **scale families** (`ChartScaleType`): `.automatic`, `.linear(domain:)`,
  `.logarithmic(base:domain:)` (base 10 by default), `.timestamp(domain:)` (UTC
  epoch seconds on a continuous axis, with civil-date labels), and
  `.categorical(domain:)` (band order, in encounter order by default). the bare
  spellings `.linear`, `.logarithmic`, `.timestamp`, `.categorical` infer the
  domain from the data.
- **axes** (`AxisConfig`): `position` is `.automatic`, `.leading`, `.trailing`,
  `.top`, `.bottom`; `labelFormat` is `.automatic`, `.integer`, `.decimal(n)`,
  `.percent`, `.currency("usd")`, `.numberCompact`, `.timestampShort`,
  `.timestampMonthYear`, `.timestampWeekday`, `.timestampHourMinute`, `.hidden`;
  `showsGrid` / `showsTicks` toggle the furniture; `axisLabel` names the axis;
  `tickCount` and `explicitValues` control the ticks; `AxisConfig.hidden` is an
  axis that contributes nothing.
- **ticks** are nice numbers (`1/2/5 × 10^k`) filtered to the domain, or the
  explicit values when given; on a narrow plot ticks thin rather than collide,
  and a requested `tickCount` on a banded x axis thins further (a larger stride)
  but never bypasses the label-width collision thinning (a smaller stride).
  `labelFormat: .automatic` compacts values above 9,999 (`10k`, `124.8k`,
  `1.2M`) and keeps smaller values exact (`9999`, `2500`).
- **stacking** (`MarkStackingMethod`) is per mark: `.stacked`, `.normalized`
  (each band rescaled to 100%), `.centered` (streamgraph), `.unstacked`.
- **bar width** (`MarkDimension`) is `.automatic` (fit the band less its gap),
  `.ratio(0…1)`, or `.fixed(viewbox units)`.

```swift
let logScale = Chart([(1.0, 8.0), (10.0, 240.0), (100.0, 1_800.0)]) { d in
	.point(x: .value("rps", d.0), y: .value("latency", d.1))
}
.chartXScale(.logarithmic(base: 10))
.chartYScale(.logarithmic)
.chartYAxis(AxisConfig(position: .trailing, labelFormat: .integer, showsGrid: false))

let epochs = Chart([(1_767_225_600 as UInt64, 42.0), (1_767_312_000, 61.0)]) { d in
	.line(x: .epoch("day", d.0), y: .value("signups", d.1))
}
.chartXScale(.timestamp)
.chartXAxis(AxisConfig(position: .top, labelFormat: .timestampMonthYear))
```

## selection and interactivity

charts are **server-rendered**; interactivity rides the existing websocket
event system. the preferred path is the typed `.onSelectMark` handler — the
chart wires each painted mark as its own routed component under a stable id
minted from the chart id and the mark's own identity (`{chartID}-mark-jan-atlas`
for a series bar, `{chartID}-mark-pt-atlas-3` for a point, `{chartID}-mark-2`
for a sector) and delivers the clicked category directly:

```swift
func salesFigure(selected: String?) -> Chart {
	let rows = [("jan", 42.0), ("feb", 61.0)]
	return Chart(rows) { d in
		.bar(x: .value("month", d.0), y: .value("sales", d.1))
			.foregroundStyle(by: "atlas")
	}
	.chartID("sales")
	.chartXSelection(selected.map { Plottable.category($0) })
	.onSelectMark { me, category in
		[me.replace(with: "<div>selected \(category)</div>")]
	}
}
```

`me` references the chart root (the `<figure>` carrying `chartID`), so the
handler patches the chart in place with zero id strings. re-rendered figures
re-emit the same stable mark ids, so the page-build registrations keep routing.

`.onSelectMarkHit` is the wider door: it hands over the mark's whole identity —
`ChartMarkHit(markID:wireSlot:category:series:value:)` — for a handler that
wants the numeric value or the series key as well:

```swift
let rows = [("jan", 42.0, "atlas"), ("feb", 61.0, "boreas")]

let detailed = Chart(rows) { d in
	.bar(x: .value("month", d.0), y: .value("sales", d.1))
		.foregroundStyle(by: d.2)
}
.chartID("sales")
.onSelectMarkHit { me, hit in
	let label = hit.series.map { "\($0) in \(hit.category)" } ?? hit.category
	return [me.replace(with: "<div>\(label)</div>")]
}
```

both spellings share one registration path and one set of mark ids: every
interactive mark family — bars, lines (inline symbols), areas, points, rects,
rules, sectors, radar vertices — routes a click.

the selection also has Swift-Charts-style convenience modifiers:
`.chartXSelection(_:)` / `.chartYSelection(_:)` (a `Plottable?`), and
`.chartSelection(SelectionConfig?)` when both axis and value travel together.
a cartesian selection draws a band or a line (a category selects its whole
band); a polar selection marks the sector.

notes:

- the anchor element that carries `data-component-id` must **not** be the
  element the fragment replaces (the patcher replaces the named element
  wholesale). patch the inner figure by its `.chartID` instead.
- the runtime's event delegation walks `parentNode` (not `parentElement`), so
  clicks landing on inner `<svg>` elements bubble to HTML containers.
- hover feedback is pure CSS (`.chart__mark:hover`); no client JS.

## islands — `.island(interactive:)`

`Chart` can also mount as a client-local capability island: the declaration
travels to the browser as a `WUI1` binary frame and `WebUIChartIsland.wasm`
re-lays the plot at every measured container width, with no server round trip.

```swift
let rows = [("jan", 42.0), ("feb", 61.0)]

// static mount: re-renders on resize, no click handling.
let resizable = Chart(rows) { d in
	.bar(x: .value("month", d.0), y: .value("sales", d.1))
}
.chartID("sales")
.island()

// interactive mount: a click toggles the mark's category inside the artifact.
let local = Chart(rows) { d in
	.bar(x: .value("month", d.0), y: .value("sales", d.1))
}
.chartID("sales")
.island(interactive: true)
```

- `.island()` returns `IslandView<ChartIsland>`; the server-rendered first paint
  is the same `ChartSpec` rendered at `width == nil`, so the fallback and the
  mounted region cannot drift.
- `interactive: true` sets `ChartConfig/enablesIslandSelection`: each mark
  carries `data-island-action="chart-select~<category>"`, the artifact's reducer
  toggles that category, and the region re-paints with zero websocket frames.
  an island mount ignores `.onSelectMark` — that handler is server transport.
- the mount is a `ResizeObserver`-driven re-render, not a scaled SVG: the solver
  runs again at the measured width, so labels keep their size instead of
  shrinking.
- the authoring contract for islands generally is `Documentation/ISLANDS.md`;
  the chart's contract is §"chart island" there.
- the shipped artifact is `WebUIChartIsland.wasm` at **649,305 bytes** stripped
  (248,111 gzip), pinned at 655,800 by `swift package plugin budget`. the chart
  island links the full `WebUIWire` DSL, which is why its pin is per-artifact
  rather than the default floor + allowance.

## theming

the design system owns all chart styling (see `DESIGN_SYSTEM.md → Charts`):

- `--color-chart-1 … --color-chart-8` — the categorical palette (remapped
  lighter in dark mode for contrast), reachable as `ChartColor.c1 … .c8`
  (`.slot(.c1)`) — and the semantic tokens (`--color-primary-500`,
  `--color-danger`, …) are reachable as `.primary`, `.success`, `.warning`,
  `.danger`, `.info`, `.text`, `.textMuted`, `.textFaint`, `.border`
  (`.token(.primary)`).
- `.chart__c1 … .chart__c8` — palette slots; a mark's class references the slot,
  and an explicit `ChartColor` wins via an inline `--chart-mark-color` variable;
- grid/baseline/axis/legend/annotation/donut-center/empty-state classes are all
  `.chart__*` (BEM), consuming `--color-*`, `--space-*`, `--font-*` tokens — no
  raw values in the chart css.

a color is a `ChartColor`, never a string: `.automatic` (the next palette slot),
`.slot(_:)`, or `.token(_:)`. an undefined CSS variable cannot be spelled, and a
gradient stop cannot carry markup.

angle convention: `0°` = 12 o'clock, clockwise (matches Swift Charts).

## responsive layout — text keeps its size, the plot pans

a chart is laid out for a **design width** (`height × aspectRatio`, default
`320 × 2 = 640`), and the renderer publishes it on the figure as `--chart-w`.
the stylesheet turns that into three rules:

- the figure renders at its design width, capped by its container
  (`max-width: 100%`);
- the plot may **compress to 92%** of that width — 12px text still paints at
  11.0px, the floor the design system's own smallest steps imply;
- below 92% the plot **pans** (`.chart__plot` is a horizontal scroll container)
  instead of shrinking its labels. text never paints below 11px, at any
  container width.

measured on the showcase across 320/390/480/768/1024/1440 in both themes: worst
painted text **11.04px**, **every chart fully visible from 390px up**, no page
overflow (`designer/chart-mobile-audit.mjs`, evidence in
`.smoke/chart-mobile-<date>/`). the gate asserts both halves — legibility *and*
the visible fraction — so a page that hides part of a plot behind a pan fails.

authoring notes:

- **fit beats pan: declare the width the placement can afford.** `chartHeight(150)`
  (× the default aspect 2) lays the plot out 300 units wide, which fits a
  phone-width card without panning. the showcase does exactly this — a
  `Grid(columns: .custom("repeat(auto-fit, minmax(min(100%, 344px), 1fr))"))`
  gallery of 300-unit plots, 1-up at 390px and 3-up at 1440px. the 640-unit
  default in a phone-width card *will* pan (a 228px card showed 39% of the plot);
- **a chart contributes no intrinsic width** — its plot owns its inline size, so
  a container sized to its content (a `flex-start` column, a content-sized grid
  track) will collapse to the width of its text. give chart containers a
  declared width or an explicit track;
- the design width is also the *display* width: a chart in a 900px card renders
  640 wide rather than scaling up, which keeps every chart's text at 12px across
  a page.

## area gradients

`.area(…, gradient: .fade(.c3))` emits a `<defs><linearGradient>` and points the
area path at it with `fill="url(#chart-grad-…)"`.

```swift
let faded = Chart([(1.0, 12.0), (2.0, 18.0), (3.0, 15.0)]) { d in
	.area(x: .value("week", d.0), y: .value("value", d.1), gradient: .fade(.c3))
}
```

- the id is derived from the gradient's own contents (FNV-1a over every stop's
  css expression and opacity), so it is **stable across renders** and
  **collision-free across charts** — two charts on one page never fight over a
  definition;
- stops are typed `ChartColor` values, so a gradient definition cannot carry a
  css expression the design system does not own;
- the flat `.chart__area` fill stays the default; a gradient area adds
  `.chart__area--fade` so the flat 16% opacity does not mute the fade.

## hover tips — on by default

every bar, heatmap cell, point, sector, and radar vertex carries a `<title>`
(native hover text, and what assistive technology reads) plus a sibling
`<g class="chart__tip">` (a `<rect>` + `<text>`, `aria-hidden="true"`) revealed
by `.chart__mark:hover + .chart__tip`: **no javascript, and hovering sends no
websocket frame**. lines, areas, rules and gauge arcs paint without a tip — their
values are in the `.chart__sr` table.

tooltips are **on by default** — the legacy renderer always emitted a hover tip,
and the responsive audit asserts tips stay inside the plot. `.chartTooltips(false)`
opts out of the `.chart__tip` group; a mark with an explicit `.tooltip(_:)` keeps
its text either way.

measured in the showcase at 1280px, both themes: opacity `1` on hover, tip text
**11 css px**, ~34px wide, positioned inside the svg, label correct (`-18` for
that datum).

- **hover-only**: the `.chart__tip` has no keyboard or touch equivalent; the
  `<title>` on every mark is the assistive-technology path;
- it reads correctly only when the chart renders near 1:1. the svg must carry
  *intrinsic* `width`/`height` attributes: with only a `viewBox`, a `width:100%`
  svg inside a flex container falls back to the 300×150 replaced-element
  default, which rendered every chart — and its axis labels — at ~0.47 scale
  (found and fixed in p5-t5);
- no collision handling: a tip near the plot edge can overflow the plot. the svg
  is `overflow: visible`, so it stays legible rather than clipped.

## a11y and payload hygiene

- every figure is `<figure role="img" aria-label="…">`; the accessible name is
  `.chartAccessibilityLabel(…)` when set, otherwise the chart's own
  `.chartTitle(…)`, otherwise `Chart with N marks` (`Chart` for the empty
  state) — a titled chart announces as its title, not as a mark count; labels,
  titles and mark ids are `htmlEscape`-ed; `chartID` values are sanitized
  (spaces stripped) before use in ids;
- a visually-hidden data table (`.chart__sr`, a `<caption>` plus `<thead>` /
  `<tbody>`) mirrors the plotted values so screen readers get the numbers, not
  just the shapes: cartesian marks share a row per x datum and a column per
  series; sectors get `Category · Value · Share`; radar gets `Axis · <series>`;
  radial gets `Series · Value · Percent`. a chart whose marks carry no plotted
  magnitude (an empty declaration, a lone horizontal rule) has no table;
- the output is deterministic (no random nonces inside the chart, gradient ids
  from a content hash) and comment-free — it ships in the page body like any
  other view.

## limits

- one series dimension (`.foregroundStyle(by:)`); multi-series grouping on the
  x-axis is not modeled (series stack/group within a category only);
- linear, logarithmic, timestamp, and categorical scales — but a log axis
  refuses non-positive values rather than inventing them, and timestamp ticks
  are civil-date formatted at a fixed set of granularities (`.timestampShort`,
  `.timestampMonthYear`, `.timestampWeekday`, `.timestampHourMinute`);
- the css-only hover tip is hover-only, and assumes an intrinsic-size svg (above);
- a container narrower than 92% of the design width pans the plot: a phone-first
  page should declare a smaller design width (`chartHeight`) rather than accept
  the pan (see *responsive layout* above);
- no client-side redraw without an island: every server-side state change
  re-renders the figure on the server (the same model as the interactive table);
  a mounted `ChartIsland` re-renders client-side instead, at measured width.
