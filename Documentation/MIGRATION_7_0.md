# Migrating to 7.0 — the unified chart engine

`7.0` replaces `WebUIChart`'s builder-and-wrapper chart grammar with one
value-driven engine shared by the server view and the WebAssembly capability
island. this guide is the consumer's checklist: every "before" block is the
6.x spelling and is labelled `// 6.x` (it does not compile against this tree —
that is the point), and every "after" block is the 7.0 spelling and compiles
against it.

this guide targets **release 7.0**. `master` carries the change; no `7.0.0` tag
exists at the time of writing, so treat the version as the release this guide
belongs to, not as a tag you can already resolve.

the shape of the change, in one line: **a chart is a value, not a builder.**
marks are `ChartMark` values built by static factories, geometry options are
factory parameters, a chart is `ChartSpec` (an array of marks plus one config),
and the same `ChartSpec` renders on the server *and* inside
`WebUIChartIsland.wasm`.

## at a glance

| 6.x | 7.0 |
|---|---|
| `Chart { ForEach(data) { BarMark(…) } }` | `Chart(data) { .bar(…) }` |
| nine `*Mark: View` structs | one `ChartMark` value, nine static factories |
| fluent `.stacking` / `.interpolation` / `.symbol` / `.areaGradient` / `.cornerRadius` / `.lineStyle` | factory parameters |
| `ChartColor.auto` / `.explicit("var(--…)")` | `.automatic` / `.slot(.c2)` / `.token(.danger)` |
| `chartLegend(position:showsLabels:)` | `chartLegend(LegendConfig(position:))` |
| `chartForegroundStyleScale(domain:range:)` | `chartForegroundStyleScale([String: ChartColor])` |
| `chartSelection(axis:value:)` | `chartSelection(SelectionConfig(axis:value:))` |
| `Plottable.date(Double)` (2001 reference) | `Plottable.timestamp(UInt64)` / `PlottableValue.epoch(_:_:)` |
| `ChartScaleType.date(domain:)` | `.timestamp(domain:)` |
| `ChartScaleType.normalized` | `MarkStackingMethod.normalized` on the marks |
| `WebUIBarChart` / `WebUILineChart` / `WebUIDonut` | `Chart` with `.bar` / `.line` / `.sector` |
| `Chart(marks, config:id:ariaLabel:)` | `Chart(marks, id:ariaLabel:)` + `.chart…` modifiers |
| — | `Chart.island(interactive:)` / `ChartIsland` |

## 1. constructing a chart

the builder door is gone. the data-shaped doors replace it, and none of them
takes a result builder:

```swift
// 6.x
Chart {
	ForEach(sales) { d in
		BarMark(x: .value("Month", d.month), y: .value("Sales", d.amount))
			.foregroundStyle(by: d.product)
	}
}
```

```swift
struct Sale: Sendable { let month: String; let amount: Double; let product: String }
let sales = [Sale(month: "jan", amount: 42, product: "atlas")]

Chart(sales) { d in
	.bar(x: .value("month", d.month), y: .value("sales", d.amount))
		.foregroundStyle(by: d.product)
}
```

the five doors, in the order you are likely to reach for them:

```swift
struct Sale: Sendable { let month: String; let amount: Double }

let sales = [Sale(month: "jan", amount: 42), Sale(month: "feb", amount: 61)]

let empty = Chart()
let marks = Chart([.sector(angle: .value("share", 44), category: "ios")])
let onePerElement = Chart(sales) { d in
	.bar(x: .value("month", d.month), y: .value("sales", d.amount))
}
let severalPerElement = Chart(sales) { d in
	[
		.area(x: .value("month", d.month), y: .value("sales", d.amount)),
		.line(x: .value("month", d.month), y: .value("sales", d.amount)),
		.point(x: .value("month", d.month), y: .value("sales", d.amount)),
	]
}
let layers = Chart(
	layers: sales.map { .line(x: .value("month", $0.month), y: .value("sales", $0.amount)) },
	[.rule(y: .value("target", 50))]
)
```

`Group` and nested `ForEach` were the builder's composition tools; the direct
replacements are a mark array per element (door 3), a variadic list of mark
arrays (door 4), or a `map` into an array (door 1). an array literal, a `map`,
and a `for` loop all compose without a builder's grammar.

`Chart(marks, config:id:ariaLabel:)` loses the `config:` parameter — `ChartConfig`
is a `ChartSpec` detail now, and the modifiers cover every field it carried:

```swift
// 6.x
Chart(marks, config: config, id: "sales", ariaLabel: "sales by month")
```

```swift
let marks = [ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 42))]
let chart = Chart(marks, id: "sales", ariaLabel: "sales by month")
	.chartTitle("sales")
	.chartYScale(.linear(domain: 0...80))
```

## 2. marks: types → static factories

| 6.x type | 7.0 factory | 7.0 gains |
|---|---|---|
| `BarMark(x:y:width:)` | `.bar(x:y:width:stacking:cornerRadius:)` | floating bars (`.bar(x:yStart:yEnd:)`, `.bar(xStart:xEnd:y:)`), stacking, radius |
| `LineMark(x:y:)` | `.line(x:y:interpolation:lineStyle:symbol:symbolSize:)` | inline symbols with a size |
| `AreaMark(x:y:)`, `AreaMark(x:yStart:yEnd:)` | `.area(x:y:interpolation:stacking:gradient:symbol:symbolSize:)`, `.area(x:yStart:yEnd:interpolation:gradient:)` | normalized/centered stacking, typed gradients |
| `PointMark(x:y:symbol:)` | `.point(x:y:symbol:size:)` | sized bubbles |
| `RectangleMark(xStart:xEnd:yStart:yEnd:value:)` | `.rect(xStart:xEnd:yStart:yEnd:intensity:cornerRadius:)`, `.rect(x:y:intensity:cornerRadius:)` | band × band and band × value heatmap cells |
| `RuleMark(y:)`, `RuleMark(x:)` | `.rule(y:xStart:xEnd:lineStyle:)`, `.rule(x:yStart:yEnd:lineStyle:)` | bounded segments (error bars / whiskers) and a line style |
| `SectorMark(angle:category:)` | `.sector(angle:category:innerRadiusRatio:angularInset:)` | a per-mark hole and gap |
| `RadarMark(_:series:)` | `.radar(_:series:)` | takes `[RadarAxisValue]` or `[(label:value:)]` |
| `RadialMark(value:of:series:)` | `.radial(value:of:series:)` | unchanged shape, still a stroked ring |

```swift
// 6.x
Chart {
	ForEach(weeks) { w in
		AreaMark(x: .value("Week", w.index), yStart: .value("Value", w.low), yEnd: .value("Value", w.high))
			.foregroundStyle(by: w.series)
		LineMark(x: .value("Week", w.index), y: .value("Value", w.value))
			.symbol(.circle)
			.interpolation(.monotone)
	}
}
```

```swift
struct Week: Sendable {
	let index: Double
	let value: Double
	let low: Double
	let high: Double
	let series: String
}
let weeks = [Week(index: 1, value: 12, low: 8, high: 18, series: "signups")]

Chart(weeks) { w in
	[
		.area(x: .value("week", w.index), yStart: .value("low", w.low), yEnd: .value("high", w.high))
			.foregroundStyle(by: w.series),
		.line(x: .value("week", w.index), y: .value("value", w.value),
			interpolation: .monotone, symbol: .circle),
	]
}
```

a `ChartMark` is **not** a `View`. the payoff is the failure mode: a mark inside
a `VStack`, or a `Div` inside a chart, is a compile error instead of markup that
silently vanishes.

## 3. geometry is a factory parameter, not a modifier

these were fluent and are now arguments — a geometry's legal options are its
factory's signature:

| 6.x modifier | 7.0 parameter | on |
|---|---|---|
| `.stacking(.normal)` | `stacking: .normalized` | `.bar`, `.area` |
| `.stacking(.unstacked)` / `.stacking(.centered)` | `stacking: .unstacked` / `.centered` | `.bar`, `.area` |
| `.interpolation(.catmullRom)` | `interpolation:` | `.line`, `.area` |
| `.symbol(.diamond)` | `symbol:` | `.line`, `.area`, `.point` |
| `.symbolPoint(true)` | — (an inline symbol *is* `symbol:`) | deleted |
| `.cornerRadius(6)` | `cornerRadius:` | `.bar`, `.rect` |
| `.lineStyle(ChartLineStyle(width: 2, dash: [6, 4]))` | `lineStyle:` | `.line`, `.rule` |
| `.areaGradient(.fade("var(--color-chart-3)"))` | `gradient: .fade(.c3)` | `.area` |
| `.foregroundStyle("var(--color-chart-2)")` | `.foregroundStyle(.c2)` | universal (stays fluent) |
| `.opacity(0.6)` | `.opacity(0.6)` | universal (stays fluent) |
| `.annotation("launch", position: .top)` | `.annotation(_:position:)` | universal (stays fluent) |
| `.tooltip("custom")` | `.tooltip(_:)` | universal (stays fluent) |
| `.foregroundStyle(by: "series")` | `.foregroundStyle(by:)` | universal (stays fluent) |

```swift
// 6.x
BarMark(x: .value("Month", "Jan"), y: .value("Sales", 42))
	.cornerRadius(6)
	.stacking(.normal)
```

```swift
ChartMark.bar(x: .value("month", "jan"), y: .value("sales", 42),
	stacking: .normalized, cornerRadius: 6)
```

## 4. colors are typed

`ChartColor` is no longer a string escape hatch. it is `.automatic`, a palette
slot, or a semantic token — so an undefined custom property cannot be spelled,
and a gradient stop cannot carry markup.

| 6.x | 7.0 |
|---|---|
| `ChartColor.auto` | `ChartColor.automatic` |
| `.explicit("var(--color-chart-2)")` | `.c2` or `.slot(.c2)` |
| `.explicit("var(--color-danger)")` | `.danger` or `.token(.danger)` |
| `.explicit("#6366f1")` | no literal hex — use a token or a slot |
| `.foregroundStyle("var(--color-chart-3)")` | `.foregroundStyle(.c3)` |

the eight slots are `.c1 … .c8` (`--color-chart-1 … --color-chart-8`); the named
tokens are `.primary`, `.success`, `.warning`, `.danger`, `.info`, `.text`,
`.textMuted`, `.textFaint`, `.border`. a chart that needs one of those colors
as a series mapping passes it through the foreground scale:

```swift
let rows = [("jan", 42.0, "direct"), ("feb", 61.0, "partner")]

Chart(rows) { d in
	.bar(x: .value("month", d.0), y: .value("sales", d.1))
		.foregroundStyle(by: d.2)
}
.chartForegroundStyleScale(["direct": .c1, "partner": .c3, "risk": .danger])
```

## 5. configuration signatures

every chart modifier is now defined once on `ChartConfigurable`, so `Chart` and
`ChartSpec` offer exactly the same twenty. four signatures changed:

```swift
// 6.x
chart.chartLegend(position: .bottom, showsLabels: true)
chart.chartForegroundStyleScale(domain: ["atlas", "boreas"], range: [.auto, .auto])
chart.chartSelection(axis: .x, value: .category("Jan"))
chart.chartXSelection(value: .category("Jan"))
```

```swift
let configured = Chart()
	.chartLegend(LegendConfig(position: .bottom))
	.chartForegroundStyleScale(["atlas": .c1, "boreas": .c2])
	.chartSelection(SelectionConfig(axis: .x, value: .category("jan")))
	.chartXSelection(.category("jan"))
```

- `showsLabels:` is gone. legend labels always show; hide the legend with
  `LegendConfig(position: .hidden)`.
- the scale mapping is a dictionary (`series name → ChartColor`), consulted
  before the automatic palette.
- `chartSelection` takes one `SelectionConfig` value (or `nil` to clear);
  `.chartXSelection(_:)` / `.chartYSelection(_:)` take a `Plottable?`.
- `AxisConfig` keeps `position`, `labelFormat`, `showsGrid`, `showsTicks`,
  `axisLabel`, `explicitValues`; it gains `tickCount`, and `AxisConfig.hidden`
  is a ready-made invisible axis. the date label formats are renamed —
  `.dateShort` → `.timestampShort`, `.dateMonthYear` → `.timestampMonthYear`,
  `.dateWeekday` → `.timestampWeekday` — and `.timestampHourMinute` is new.
- scales: `.date(domain:)` → `.timestamp(domain:)`; `.normalized` is no longer a
  scale case (stacking belongs to the marks). `.logarithmic(base:domain:)` is
  new.

```swift
// 6.x
chart
	.chartXScale(.date(domain: nil))
	.chartYScale(.normalized)
	.chartXAxis(AxisConfig(labelFormat: .dateMonthYear))
```

```swift
let scaled = Chart()
	.chartXScale(.timestamp)
	.chartXAxis(AxisConfig(position: .top, labelFormat: .timestampMonthYear))
	.chartYAxis(AxisConfig(labelFormat: .numberCompact, tickCount: 4))
```

`chartYScale(.logarithmic)` is new in 7.0 and applies to any positive-valued
series; a non-positive datum is dropped rather than drawn at an invented
position.

## 6. dates are UTC epoch seconds

6.x plotted a `Double` that meant *seconds since 2001-01-01* (Foundation's
reference date). 7.0 plots `UInt64` **Unix** epoch seconds behind a distinct
type, so a count and a date cannot be confused:

| 6.x | 7.0 |
|---|---|
| `Plottable.date(Double)` | `Plottable.timestamp(UInt64)` |
| `.value("Day", 760_000_000)` (2001 ref) | `.epoch("day", 1_767_225_600)` (Unix) |
| `ChartScaleType.date(domain:)` | `.timestamp(domain:)` |

```swift
// 6.x
LineMark(x: .value("Day", secondsSince2001), y: .value("Value", value))
```

```swift
let rows = [(1_767_225_600 as UInt64, 42.0), (1_767_312_000, 61.0)]

Chart(rows) { r in
	.line(x: .epoch("day", r.0), y: .value("value", r.1))
}
.chartXScale(.timestamp)
```

if your data still carries a 2001-reference `Double`, convert once at the
boundary — the offset is exactly `978_307_200` seconds:

```swift
func epochSeconds(fromReference seconds: Double) -> UInt64 {
	UInt64((seconds + 978_307_200).rounded())
}
```

`ChartEpoch` is the same unit as a value: `.epoch("day", ChartEpoch(1_767_225_600))`
and `.value("day", ChartEpoch(1_767_225_600))` both plot a timestamp.

## 7. the retired design-system micro-charts

`WebUIBarChart`, `WebUILineChart`, and `WebUIDonut` are
`@available(*, unavailable)` tombstones — the types still exist so the removal
is a named compile error with a replacement in the message, not an unknown-name
error. use `Chart`.

```swift
// 6.x
WebUIBarChart(series: [
	.init("q1", value: 42),
	.init("q2", value: 61),
])
```

```swift
Chart([("q1", 42.0), ("q2", 61.0)]) { d in
	.bar(x: .value("quarter", d.0), y: .value("sales", d.1))
}
```

`WebUIStat`'s sparkline and `WebUICircularProgress`'s ring are **not** retired:
they are inline KPI micro-chrome inside a stat or progress card, not standalone
statistical plots.

## 8. interactive marks: same door, wider coverage

`.onSelectMark { me, category in … }` keeps its signature. what changed is
coverage and identity:

- 6.x routed bars and sectors. 7.0 routes **every** mark family — bars, inline
  line symbols, areas, points, rects, rules, sectors, radar vertices — under a
  stable id minted from the chart id and the mark's own category/series/index.
- `.onSelectMarkHit` is new: it hands over the whole `ChartMarkHit`
  (`markID`, `wireSlot`, `category`, `series`, `value`).

```swift
let wired = Chart()
	.chartID("sales")
	.onSelectMark { me, category in
		[me.replace(with: "<div>\(category)</div>")]
	}
```

```swift
let detailed = Chart()
	.chartID("sales")
	.onSelectMarkHit { me, hit in
		let label = hit.series.map { "\($0) in \(hit.category)" } ?? hit.category
		return [me.replace(with: "<div>\(label)</div>")]
	}
```

the old container pattern (`.onClick(id:)` on a wrapper plus `event.data["targetId"]`
parsing) still compiles and still routes; it is not the preferred path, because
the mark ids it exposes are the chart's internal ones.

## 9. islands: the chart can run in the browser

7.0 adds a second rendering site. `.island()` mounts the chart as a resizable
capability region; `.island(interactive: true)` makes mark clicks client-local,
with no websocket frame. there is no 6.x equivalent to migrate — this is new
surface, and the only decision is whether a chart needs it.

```swift
let rows = [("jan", 42.0), ("feb", 61.0)]

let mounted = Chart(rows) { d in
	.bar(x: .value("month", d.0), y: .value("sales", d.1))
}
.chartID("sales")
.island(interactive: true)
```

the declaration travels as a `WUI1` binary frame; the artifact re-lays the plot
at every measured container width, and the server-rendered first paint is the
same spec at `width == nil`, so the fallback and the mount cannot drift. an
island mount ignores `.onSelectMark` — that handler is server transport.

## 10. what did not change

- `Chart` is still a `View`; `.markup` is still the materializer, and `.markup.html`
  the string door.
- an empty mark list still renders the designed `.chart--empty` state.
- the responsive width contract is unchanged: a chart lays out for
  `height × aspectRatio` (default `640`), publishes `--chart-w`, compresses to
  92%, then pans; text never paints below 11px (`Documentation/CHARTS.md`).
- the CSS vocabulary is unchanged — `.chart__*` classes, `--color-chart-1 … 8`,
  the palette slot classes, the `.chart__sr` table.
- `chartTitle`, `chartHeight`, `chartAspectRatio`, `chartID`,
  `chartAccessibilityLabel`, `chartXDomain`, `chartYDomain` keep their names and
  argument labels.
- tooltips are still on by default; `.chartTooltips(false)` opts out.

## 11. checklist

1. replace every `Chart { ForEach(…) { … } }` with `Chart(data) { .… }`, or
   `Chart(layers: …)` when the marks are not one-per-element.
2. replace every `*Mark(…)` type with its static factory, moving
   `.stacking` / `.interpolation` / `.symbol` / `.cornerRadius` / `.lineStyle` /
   `.areaGradient` into the factory call.
3. replace `ChartColor.auto` / `.explicit("var(--…)")` with `.automatic` /
   `.c2` / `.token(.danger)`; delete literal hex colors.
4. rewrite `chartLegend(position:)`, `chartForegroundStyleScale(domain:range:)`,
   `chartSelection(axis:value:)`, and the labelled `chartXSelection(value:)`
   spellings (section 5).
5. move any 2001-reference dates to Unix `UInt64` seconds and
   `.epoch(_:_:)`; switch `.date` scales and labels to `.timestamp`.
6. replace `WebUIBarChart` / `WebUILineChart` / `WebUIDonut` with `Chart`.
7. run `swift build`: every remaining 6.x spelling is now a compile error with
   the 7.0 spelling in its message, which is the rest of this checklist.
