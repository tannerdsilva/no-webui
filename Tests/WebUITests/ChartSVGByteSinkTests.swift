// chart svg byte-sink parity.
//
// the emitter used to build its figure by string concatenation; it now streams
// the same tags, attributes and coordinates straight into an `HTMLBuffer`.
// these tests are the contract that made that move safe: the bytes below were
// captured from the concatenating emitter *before* the rewrite, and every door
// the emitter exposes must still produce them byte for byte.
//
// four doors per case, because a page can reach a chart four ways:
//
//   - `ChartSVGEmitter.render(_:wiring:)` — the arena node (one string, one pass),
//   - `ChartSVGEmitter.render(_:wiring:into:)` — the byte sink itself,
//   - `Chart(_:).markup` — the host view's `render(into:)`, which streams and
//     never materializes the figure,
//   - `Chart(_:).viewNode.markup` — the host view's arena node.
//
// a case that drifts names itself in the failure.

import Testing
import WebUI
import WebUIChartSpec
import WebUIWire
@testable import WebUIChart

// MARK: - fixtures

/// the mark prefix the hook cases ship, spelled once.
private enum ChartByteSinkHook: String, TestHook {
	case smokeChartMark = "smoke-chart-mark"
}

/// the typed root the structural case paints under.
///
/// the name is load-bearing: a `@IDScope` token is minted from the declaration,
/// so a root's spelling seeds every mark id it addresses. this is the exact
/// declaration the pinned bytes were captured under.
@IDScope
private enum CaptureRoot {
	case smoke
}

enum ChartByteFixtures {
	static func bar() -> ChartSpec {
		ChartSpec([
			.bar(x: .value("Month", "Jan"), y: .value("Sales", 12.0)).foregroundStyle(by: "Atlas"),
			.bar(x: .value("Month", "Jan"), y: .value("Sales", 8.0)).foregroundStyle(by: "Boreas"),
			.bar(x: .value("Month", "Feb"), y: .value("Sales", 20.0)).foregroundStyle(by: "Atlas"),
			.bar(x: .value("Month", "Feb"), y: .value("Sales", 15.0)).foregroundStyle(by: "Boreas"),
		], id: "bar-chart")
	}

	static func line() -> ChartSpec {
		ChartSpec([
			.line(x: .value("X", 0.0), y: .value("Y", 2.0), interpolation: .monotone, symbol: .circle),
			.line(x: .value("X", 1.0), y: .value("Y", 7.0), interpolation: .monotone, symbol: .circle),
			.line(x: .value("X", 2.0), y: .value("Y", 4.5), interpolation: .monotone, symbol: .circle),
			.line(x: .value("X", 3.0), y: .value("Y", 9.25), interpolation: .monotone, symbol: .circle),
		], id: "line-chart", ariaLabel: "a rising line")
			.chartTitle("Trend")
	}

	static func area() -> ChartSpec {
		ChartSpec([
			.area(x: .value("X", 0.0), y: .value("Y", 3.0), gradient: ChartGradient([ChartGradientStop(color: .success, opacity: 0.8), ChartGradientStop(color: .info, opacity: 0.2)])),
			.area(x: .value("X", 1.0), y: .value("Y", 6.0), gradient: ChartGradient([ChartGradientStop(color: .success, opacity: 0.8), ChartGradientStop(color: .info, opacity: 0.2)])),
			.area(x: .value("X", 2.0), y: .value("Y", 4.0), gradient: ChartGradient([ChartGradientStop(color: .success, opacity: 0.8), ChartGradientStop(color: .info, opacity: 0.2)])),
		], id: "area-chart")
	}

	static func scatter() -> ChartSpec {
		ChartSpec([
			.point(x: .value("X", 1.0), y: .value("Y", 2.0), symbol: .square),
			.point(x: .value("X", 2.0), y: .value("Y", 5.0), symbol: .triangle),
			.point(x: .value("X", 3.0), y: .value("Y", 3.0), symbol: .diamond),
			.point(x: .value("X", 4.0), y: .value("Y", 7.0), symbol: .cross),
			.point(x: .value("X", 5.0), y: .value("Y", 1.0), symbol: .asterisk),
		], id: "scatter-chart")
	}

	static func sector() -> ChartSpec {
		ChartSpec([
			.sector(angle: .value("Share", 40.0), category: "alpha"),
			.sector(angle: .value("Share", 25.0), category: "beta"),
			.sector(angle: .value("Share", 35.0), category: "gamma"),
		], id: "sector-chart")
	}

	static func donut() -> ChartSpec {
		ChartSpec([
			.sector(angle: .value("Share", 40.0), category: "alpha", innerRadiusRatio: 0.62),
			.sector(angle: .value("Share", 25.0), category: "beta", innerRadiusRatio: 0.62),
			.sector(angle: .value("Share", 35.0), category: "gamma", innerRadiusRatio: 0.62),
		], id: "donut-chart")
			.chartDonutCenter(.custom(value: "100%", label: "of target"))
	}

	static func radar() -> ChartSpec {
		ChartSpec([
			.radar([("speed", 8.0), ("cost", 4.0), ("reach", 6.5), ("ease", 5.0)], series: "probe"),
		], id: "radar-chart")
	}

	static func radial() -> ChartSpec {
		ChartSpec([
			.radial(value: 72, of: 100, series: "cpu"),
		], id: "radial-chart")
	}

	static func empty() -> ChartSpec {
		ChartSpec([], id: "empty-chart", ariaLabel: "nothing to plot")
	}

	static func heatmap() -> ChartSpec {
		ChartSpec([
			.rect(x: .value("Col", "a"), y: .value("Row", "r1"), intensity: 0.2),
			.rect(x: .value("Col", "b"), y: .value("Row", "r1"), intensity: 0.9),
			.rect(x: .value("Col", "a"), y: .value("Row", "r2"), intensity: 0.55),
			.rect(x: .value("Col", "b"), y: .value("Row", "r2"), intensity: 0.35),
		], id: "heatmap-chart")
	}

	static func ruled() -> ChartSpec {
		ChartSpec([
			.bar(x: .value("Month", "Jan"), y: .value("Sales", 12.0)),
			.bar(x: .value("Month", "Feb"), y: .value("Sales", 20.0)),
			.bar(x: .value("Month", "Mar"), y: .value("Sales", 16.0)),
			.rule(y: .value("Target", 15.0), lineStyle: ChartLineStyle(width: 2.5, dash: [4, 2])),
		], id: "ruled-chart")
			.chartXSelection(.category("Feb"))
			.chartLegend(LegendConfig(position: .leading))
	}

	static func mixed() -> ChartSpec {
		ChartSpec([
			.area(x: .value("X", 0.0), y: .value("Y", 2.0), gradient: ChartGradient([ChartGradientStop(color: .primary)])),
			.line(x: .value("X", 1.0), y: .value("Y", 5.0), interpolation: .catmullRom, lineStyle: ChartLineStyle(width: 1.5, dash: [6, 3])),
			.bar(x: .value("X", 2.0), y: .value("Y", 3.0), cornerRadius: 4),
			.point(x: .value("X", 3.0), y: .value("Y", 6.0), symbol: .triangle),
		], id: "mixed-chart")
			.chartTitle("Mixed <marks> & \"shapes\"")
	}

	/// every named fixture, in a fixed order.
	static func all() -> [(String, ChartSpec)] {
		[
			("bar", bar()),
			("line", line()),
			("area", area()),
			("scatter", scatter()),
			("sector", sector()),
			("donut", donut()),
			("radar", radar()),
			("radial", radial()),
			("empty", empty()),
			("heatmap", heatmap()),
			("ruled", ruled()),
			("mixed", mixed()),
		]
	}
}

// MARK: - the pinned bytes

/// every case's legacy output, captured from the pre-sink emitter.
enum ChartGoldenBytes {
	static let svg: [String: String] = [
		"bar": #"""
<figure class="chart" id="bar-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Jan-Atlas" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 8</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Jan-Boreas" x="59.68" y="20" width="235.14" height="104" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-10" width="69.2" height="20" rx="4"/><text x="177.24" y="4" text-anchor="middle">Sales: 8</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Feb-Atlas" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 15</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Feb-Boreas" x="373.19" y="20" width="235.14" height="0" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 15</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>Atlas</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>Boreas</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Atlas</th><th scope="col">Boreas</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td><td>8</td></tr><tr><th scope="row">Feb</th><td>20</td><td>15</td></tr></tbody></table></figure>
"""#,
		"line": #"""
<figure class="chart" id="line-chart" style="--chart-w:640px" role="img" aria-label="a rising line"><figcaption class="chart__title">Trend</figcaption><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="219.72" x2="624" y2="219.72"/><line class="chart__grid" x1="44" y1="159.44" x2="624" y2="159.44"/><line class="chart__grid" x1="44" y1="99.16" x2="624" y2="99.16"/><line class="chart__grid chart__grid--v" x1="44" y1="44" x2="44" y2="280"/><line class="chart__grid chart__grid--v" x1="237.33" y1="44" x2="237.33" y2="280"/><line class="chart__grid chart__grid--v" x1="430.67" y1="44" x2="430.67" y2="280"/><line class="chart__grid chart__grid--v" x1="624" y1="44" x2="624" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><path class="chart__mark chart__c1 chart__line" d="M44,280 C108.44,229.77 172.89,129.3 237.33,129.3 C301.78,129.3 366.22,204.65 430.67,204.65 C495.11,204.65 559.56,109.2 624,61.48" stroke-width="2"/><g class="chart__mark chart__c1 chart__point" id="line-chart-mark-line-s-0"><title>Y: 2</title><circle cx="44" cy="280" r="3.5"/></g><g class="chart__tip" aria-hidden="true"><rect x="22.7" y="250" width="42.6" height="20" rx="4"/><text x="44" y="264" text-anchor="middle">Y: 2</text></g><g class="chart__mark chart__c1 chart__point" id="line-chart-mark-line-s-1"><title>Y: 7</title><circle cx="237.33" cy="129.3" r="3.5"/></g><g class="chart__tip" aria-hidden="true"><rect x="216.03" y="99.3" width="42.6" height="20" rx="4"/><text x="237.33" y="113.3" text-anchor="middle">Y: 7</text></g><g class="chart__mark chart__c1 chart__point" id="line-chart-mark-line-s-2"><title>Y: 4.5</title><circle cx="430.67" cy="204.65" r="3.5"/></g><g class="chart__tip" aria-hidden="true"><rect x="402.72" y="174.65" width="55.9" height="20" rx="4"/><text x="430.67" y="188.65" text-anchor="middle">Y: 4.5</text></g><g class="chart__mark chart__c1 chart__point" id="line-chart-mark-line-s-3"><title>Y: 9.25</title><circle cx="624" cy="61.48" r="3.5"/></g><g class="chart__tip" aria-hidden="true"><rect x="592.73" y="31.48" width="62.55" height="20" rx="4"/><text x="624" y="45.48" text-anchor="middle">Y: 9.25</text></g><text class="chart__axis-label chart__axis-label--x" x="44" y="296" text-anchor="middle">0</text><text class="chart__axis-label chart__axis-label--x" x="237.33" y="296" text-anchor="middle">1</text><text class="chart__axis-label chart__axis-label--x" x="430.67" y="296" text-anchor="middle">2</text><text class="chart__axis-label chart__axis-label--x" x="624" y="296" text-anchor="middle">3</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">2</text><text class="chart__axis-label" x="38" y="222.72" text-anchor="end">4</text><text class="chart__axis-label" x="38" y="162.44" text-anchor="end">6</text><text class="chart__axis-label" x="38" y="102.16" text-anchor="end">8</text></svg></div><table class="chart__sr" role="presentation"><caption>Trend</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">0</th><td>2</td></tr><tr><th scope="row">1</th><td>7</td></tr><tr><th scope="row">2</th><td>4.5</td></tr><tr><th scope="row">3</th><td>9.25</td></tr></tbody></table></figure>
"""#,
		"area": #"""
<figure class="chart" id="area-chart" style="--chart-w:640px" role="img" aria-label="Chart with 1 mark"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><defs><linearGradient id="chart-grad-e66d5acf9a3982ac" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" style="stop-color:var(--color-success)" stop-opacity="0.8"/><stop offset="100%" style="stop-color:var(--color-info)" stop-opacity="0.2"/></linearGradient></defs><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="193.33" x2="624" y2="193.33"/><line class="chart__grid" x1="44" y1="106.67" x2="624" y2="106.67"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="44" y1="20" x2="44" y2="280"/><line class="chart__grid chart__grid--v" x1="189" y1="20" x2="189" y2="280"/><line class="chart__grid chart__grid--v" x1="334" y1="20" x2="334" y2="280"/><line class="chart__grid chart__grid--v" x1="479" y1="20" x2="479" y2="280"/><line class="chart__grid chart__grid--v" x1="624" y1="20" x2="624" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><path class="chart__mark chart__c1 chart__area chart__area--fade" d="M44,150 L334,20 L624,106.67 L624,280 L334,280 L44,280 Z" style="fill:url(#chart-grad-e66d5acf9a3982ac)"/><text class="chart__axis-label chart__axis-label--x" x="44" y="296" text-anchor="middle">0</text><text class="chart__axis-label chart__axis-label--x" x="189" y="296" text-anchor="middle">0.5</text><text class="chart__axis-label chart__axis-label--x" x="334" y="296" text-anchor="middle">1</text><text class="chart__axis-label chart__axis-label--x" x="479" y="296" text-anchor="middle">1.5</text><text class="chart__axis-label chart__axis-label--x" x="624" y="296" text-anchor="middle">2</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="196.33" text-anchor="end">2</text><text class="chart__axis-label" x="38" y="109.67" text-anchor="end">4</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">6</text></svg></div><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">0</th><td>3</td></tr><tr><th scope="row">1</th><td>6</td></tr><tr><th scope="row">2</th><td>4</td></tr></tbody></table></figure>
"""#,
		"scatter": #"""
<figure class="chart" id="scatter-chart" style="--chart-w:640px" role="img" aria-label="Chart with 5 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="239.88" x2="624" y2="239.88"/><line class="chart__grid" x1="44" y1="159.63" x2="624" y2="159.63"/><line class="chart__grid" x1="44" y1="79.38" x2="624" y2="79.38"/><line class="chart__grid chart__grid--v" x1="44" y1="20" x2="44" y2="280"/><line class="chart__grid chart__grid--v" x1="189" y1="20" x2="189" y2="280"/><line class="chart__grid chart__grid--v" x1="334" y1="20" x2="334" y2="280"/><line class="chart__grid chart__grid--v" x1="479" y1="20" x2="479" y2="280"/><line class="chart__grid chart__grid--v" x1="624" y1="20" x2="624" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g class="chart__mark chart__c1 chart__point" id="scatter-chart-mark-pt-s-0"><title>Y: 2</title><rect x="40.5" y="236.38" width="7" height="7" rx="0"/></g><g class="chart__tip" aria-hidden="true"><rect x="22.7" y="209.88" width="42.6" height="20" rx="4"/><text x="44" y="223.88" text-anchor="middle">Y: 2</text></g><g class="chart__mark chart__c1 chart__point" id="scatter-chart-mark-pt-s-1"><title>Y: 5</title><path d="M189,115.46 L185.5,121.53 L192.5,121.53 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="167.7" y="89.51" width="42.6" height="20" rx="4"/><text x="189" y="103.51" text-anchor="middle">Y: 5</text></g><g class="chart__mark chart__c1 chart__point" id="scatter-chart-mark-pt-s-2"><title>Y: 3</title><path d="M334,194.85 L338.9,199.75 L334,204.65 L329.1,199.75 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="312.7" y="169.75" width="42.6" height="20" rx="4"/><text x="334" y="183.75" text-anchor="middle">Y: 3</text></g><g class="chart__mark chart__c1 chart__point" id="scatter-chart-mark-pt-s-3"><title>Y: 7</title><path d="M475.5,35.76 L482.5,42.76 M475.5,42.76 L482.5,35.76"/></g><g class="chart__tip" aria-hidden="true"><rect x="457.7" y="9.26" width="42.6" height="20" rx="4"/><text x="479" y="23.26" text-anchor="middle">Y: 7</text></g><g class="chart__mark chart__c1 chart__point" id="scatter-chart-mark-pt-s-4"><title>Y: 1</title><path d="M620.5,280 L627.5,280 M624,276.5 L624,283.5 M621.55,277.55 L626.45,282.45 M621.55,282.45 L626.45,277.55"/></g><g class="chart__tip" aria-hidden="true"><rect x="602.7" y="250" width="42.6" height="20" rx="4"/><text x="624" y="264" text-anchor="middle">Y: 1</text></g><text class="chart__axis-label chart__axis-label--x" x="44" y="296" text-anchor="middle">1</text><text class="chart__axis-label chart__axis-label--x" x="189" y="296" text-anchor="middle">2</text><text class="chart__axis-label chart__axis-label--x" x="334" y="296" text-anchor="middle">3</text><text class="chart__axis-label chart__axis-label--x" x="479" y="296" text-anchor="middle">4</text><text class="chart__axis-label chart__axis-label--x" x="624" y="296" text-anchor="middle">5</text><text class="chart__axis-label" x="38" y="242.88" text-anchor="end">2</text><text class="chart__axis-label" x="38" y="162.63" text-anchor="end">4</text><text class="chart__axis-label" x="38" y="82.38" text-anchor="end">6</text></svg></div><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">1</th><td>2</td></tr><tr><th scope="row">2</th><td>5</td></tr><tr><th scope="row">3</th><td>3</td></tr><tr><th scope="row">4</th><td>7</td></tr><tr><th scope="row">5</th><td>1</td></tr></tbody></table></figure>
"""#,
		"sector": #"""
<figure class="chart chart--pie" id="sector-chart" style="--chart-w:640px" role="img" aria-label="Chart with 3 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><g class="chart__mark chart__c1 chart__sector" id="sector-chart-mark-0"><title>alpha: 40%</title><path d="M320,160 L320,12 A148,148 0 0 1 406.99,279.73 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="363.2" y="102.56" width="82.5" height="20" rx="4"/><text x="404.45" y="116.56" text-anchor="middle">alpha: 40%</text></g><g class="chart__mark chart__c2 chart__sector" id="sector-chart-mark-1"><title>beta: 25%</title><path d="M320,160 L406.99,279.73 A148,148 0 0 1 200.27,246.99 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="268.18" y="217.71" width="75.85" height="20" rx="4"/><text x="306.11" y="231.71" text-anchor="middle">beta: 25%</text></g><g class="chart__mark chart__c3 chart__sector" id="sector-chart-mark-2"><title>gamma: 35%</title><path d="M320,160 L200.27,246.99 A148,148 0 0 1 320,12 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="199.63" y="89.69" width="82.5" height="20" rx="4"/><text x="240.88" y="103.69" text-anchor="middle">gamma: 35%</text></g></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>alpha</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>beta</span><span class="chart__legend-item"><span class="chart__swatch chart__c3"></span>gamma</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th><th scope="col">Share</th></tr></thead><tbody><tr><th scope="row">alpha</th><td>40</td><td>40%</td></tr><tr><th scope="row">beta</th><td>25</td><td>25%</td></tr><tr><th scope="row">gamma</th><td>35</td><td>35%</td></tr></tbody></table></figure>
"""#,
		"donut": #"""
<figure class="chart chart--pie" id="donut-chart" style="--chart-w:640px" role="img" aria-label="Chart with 3 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><g class="chart__mark chart__c1 chart__sector" id="donut-chart-mark-0"><title>alpha: 40%</title><path d="M320,12 A148,148 0 0 1 406.99,279.73 L373.94,234.24 A91.76,91.76 0 0 0 320,68.24 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="392.76" y="92.96" width="82.5" height="20" rx="4"/><text x="434.01" y="106.96" text-anchor="middle">alpha: 40%</text></g><g class="chart__mark chart__c2 chart__sector" id="donut-chart-mark-1"><title>beta: 25%</title><path d="M406.99,279.73 A148,148 0 0 1 200.27,246.99 L245.76,213.94 A91.76,91.76 0 0 0 373.94,234.24 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="263.32" y="248.4" width="75.85" height="20" rx="4"/><text x="301.25" y="262.4" text-anchor="middle">beta: 25%</text></g><g class="chart__mark chart__c3 chart__sector" id="donut-chart-mark-2"><title>gamma: 35%</title><path d="M200.27,246.99 A148,148 0 0 1 320,12 L320,68.24 A91.76,91.76 0 0 0 245.76,213.94 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="171.94" y="75.58" width="82.5" height="20" rx="4"/><text x="213.19" y="89.58" text-anchor="middle">gamma: 35%</text></g></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>alpha</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>beta</span><span class="chart__legend-item"><span class="chart__swatch chart__c3"></span>gamma</span></figcaption><figcaption class="chart__donut-center"><span class="chart__donut-value">100%</span><span class="chart__donut-label">of target</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th><th scope="col">Share</th></tr></thead><tbody><tr><th scope="row">alpha</th><td>40</td><td>40%</td></tr><tr><th scope="row">beta</th><td>25</td><td>25%</td></tr><tr><th scope="row">gamma</th><td>35</td><td>35%</td></tr></tbody></table></figure>
"""#,
		"radar": #"""
<figure class="chart chart--radar" id="radar-chart" style="--chart-w:640px" role="img" aria-label="Chart with 5 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><path class="chart__grid-ring" d="M320,124.5 L355.5,160 L320,195.5 L284.5,160 Z"/><path class="chart__grid-ring" d="M320,89 L391,160 L320,231 L249,160 Z"/><path class="chart__grid-ring" d="M320,53.5 L426.5,160 L320,266.5 L213.5,160 Z"/><path class="chart__grid-ring" d="M320,18 L462,160 L320,302 L178,160 Z"/><line class="chart__grid-line" x1="320" y1="160" x2="320" y2="18"/><text class="chart__axis-label" x="320" y="9" text-anchor="middle">speed</text><line class="chart__grid-line" x1="320" y1="160" x2="462" y2="160"/><text class="chart__axis-label" x="474" y="163" text-anchor="start">cost</text><line class="chart__grid-line" x1="320" y1="160" x2="320" y2="302"/><text class="chart__axis-label" x="320" y="317" text-anchor="middle">reach</text><line class="chart__grid-line" x1="320" y1="160" x2="178" y2="160"/><text class="chart__axis-label" x="166" y="163" text-anchor="end">ease</text><path class="chart__mark chart__c1 chart__radar" d="M320,18 L391,160 L320,275.38 L231.25,160 Z"/><g class="chart__mark chart__c1 chart__radar-vertex" id="radar-chart-mark-vertex-probe-0"><title>speed: 8</title><circle cx="320" cy="18" r="3"/></g><g class="chart__tip" aria-hidden="true"><rect x="285.4" y="-12" width="69.2" height="20" rx="4"/><text x="320" y="2" text-anchor="middle">speed: 8</text></g><g class="chart__mark chart__c1 chart__radar-vertex" id="radar-chart-mark-vertex-probe-1"><title>cost: 4</title><circle cx="391" cy="160" r="3"/></g><g class="chart__tip" aria-hidden="true"><rect x="359.73" y="130" width="62.55" height="20" rx="4"/><text x="391" y="144" text-anchor="middle">cost: 4</text></g><g class="chart__mark chart__c1 chart__radar-vertex" id="radar-chart-mark-vertex-probe-2"><title>reach: 6.5</title><circle cx="320" cy="275.38" r="3"/></g><g class="chart__tip" aria-hidden="true"><rect x="278.75" y="245.38" width="82.5" height="20" rx="4"/><text x="320" y="259.38" text-anchor="middle">reach: 6.5</text></g><g class="chart__mark chart__c1 chart__radar-vertex" id="radar-chart-mark-vertex-probe-3"><title>ease: 5</title><circle cx="231.25" cy="160" r="3"/></g><g class="chart__tip" aria-hidden="true"><rect x="199.97" y="130" width="62.55" height="20" rx="4"/><text x="231.25" y="144" text-anchor="middle">ease: 5</text></g></svg></div><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Axis</th><th scope="col">probe</th></tr></thead><tbody><tr><th scope="row">speed</th><td>8</td></tr><tr><th scope="row">cost</th><td>4</td></tr><tr><th scope="row">reach</th><td>6.5</td></tr><tr><th scope="row">ease</th><td>5</td></tr></tbody></table></figure>
"""#,
		"radial": #"""
<figure class="chart chart--radial" id="radial-chart" style="--chart-w:640px" role="img" aria-label="Chart with 1 mark"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><circle class="chart__radial-track" cx="320" cy="160" r="142" fill="none" stroke-width="14"/><path class="chart__mark chart__c1 chart__radial" id="radial-chart-mark-radial-0" d="M320,18 A142,142 0 1 1 180.52,186.61" fill="none" stroke-width="14" stroke-linecap="round"/><text class="chart__radial-value" x="320" y="160" text-anchor="middle">72%</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>cpu</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Series</th><th scope="col">Value</th><th scope="col">Percent</th></tr></thead><tbody><tr><th scope="row">cpu</th><td>72</td><td>72%</td></tr></tbody></table></figure>
"""#,
		"empty": #"""
<figure class="chart chart--empty" id="empty-chart" role="img" aria-label="nothing to plot"><figcaption class="chart__empty"><span class="chart__empty-title">No data</span><span class="chart__empty-message">Add points to display a chart.</span></figcaption></figure>
"""#,
		"heatmap": #"""
<figure class="chart" id="heatmap-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="79.73" x2="624" y2="79.73"/><line class="chart__grid" x1="44" y1="220.27" x2="624" y2="220.27"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g class="chart__mark chart__c1 chart__rect" id="heatmap-chart-mark-rect-0"><title>Row: 0.2</title><rect x="59.68" y="27.03" width="235.14" height="105.41" rx="0" style="fill-opacity: 0.2"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-2.97" width="69.2" height="20" rx="4"/><text x="177.24" y="11.03" text-anchor="middle">Row: 0.2</text></g></g><g class="chart__mark chart__c1 chart__rect" id="heatmap-chart-mark-rect-1"><title>Row: 0.9</title><rect x="373.19" y="27.03" width="235.14" height="105.41" rx="0" style="fill-opacity: 0.9"/><g class="chart__tip" aria-hidden="true"><rect x="456.16" y="-2.97" width="69.2" height="20" rx="4"/><text x="490.76" y="11.03" text-anchor="middle">Row: 0.9</text></g></g><g class="chart__mark chart__c1 chart__rect" id="heatmap-chart-mark-rect-2"><title>Row: 0.55</title><rect x="59.68" y="167.57" width="235.14" height="105.41" rx="0" style="fill-opacity: 0.55"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="137.57" width="75.85" height="20" rx="4"/><text x="177.24" y="151.57" text-anchor="middle">Row: 0.55</text></g></g><g class="chart__mark chart__c1 chart__rect" id="heatmap-chart-mark-rect-3"><title>Row: 0.35</title><rect x="373.19" y="167.57" width="235.14" height="105.41" rx="0" style="fill-opacity: 0.35"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="137.57" width="75.85" height="20" rx="4"/><text x="490.76" y="151.57" text-anchor="middle">Row: 0.35</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">a</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">b</text><text class="chart__axis-label" x="38" y="82.73" text-anchor="end">r1</text><text class="chart__axis-label" x="38" y="223.27" text-anchor="end">r2</text></svg></div></figure>
"""#,
		"ruled": #"""
<figure class="chart" id="ruled-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="130.49" y1="20" x2="130.49" y2="280"/><line class="chart__grid chart__grid--v" x1="334" y1="20" x2="334" y2="280"/><line class="chart__grid chart__grid--v" x1="537.51" y1="20" x2="537.51" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="ruled-chart-mark-Jan" x="54.18" y="124" width="152.63" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="92.57" y="94" width="75.85" height="20" rx="4"/><text x="130.49" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar chart__mark--selected" id="ruled-chart-mark-Feb" x="257.68" y="20" width="152.63" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="296.07" y="-10" width="75.85" height="20" rx="4"/><text x="334" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 16</title><rect class="chart__mark chart__c1 chart__bar" id="ruled-chart-mark-Mar" x="461.19" y="72" width="152.63" height="208" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="499.58" y="42" width="75.85" height="20" rx="4"/><text x="537.51" y="56" text-anchor="middle">Sales: 16</text></g></g><line class="chart__mark chart__c1 chart__rule" id="ruled-chart-mark-rule-3" x1="44" y1="85" x2="624" y2="85" stroke-width="2.5" stroke-dasharray="4 2"/><text class="chart__axis-label chart__axis-label--x" x="130.49" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="334" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label chart__axis-label--x" x="537.51" y="296" text-anchor="middle">Mar</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text><line class="chart__selection" x1="334" y1="20" x2="334" y2="280"/></svg></div><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td></tr><tr><th scope="row">Feb</th><td>20</td></tr><tr><th scope="row">Mar</th><td>16</td></tr></tbody></table></figure>
"""#,
		"mixed": #"""
<figure class="chart" id="mixed-chart" style="--chart-w:640px" role="img" aria-label="Mixed &lt;marks&gt; &amp; &quot;shapes&quot;"><figcaption class="chart__title">Mixed &lt;marks&gt; &amp; &quot;shapes&quot;</figcaption><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><defs><linearGradient id="chart-grad-ff971182477fa784" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" style="stop-color:var(--color-primary-500)"/></linearGradient></defs><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="201.33" x2="624" y2="201.33"/><line class="chart__grid" x1="44" y1="122.67" x2="624" y2="122.67"/><line class="chart__grid" x1="44" y1="44" x2="624" y2="44"/><line class="chart__grid chart__grid--v" x1="44" y1="44" x2="44" y2="280"/><line class="chart__grid chart__grid--v" x1="237.33" y1="44" x2="237.33" y2="280"/><line class="chart__grid chart__grid--v" x1="430.67" y1="44" x2="430.67" y2="280"/><line class="chart__grid chart__grid--v" x1="624" y1="44" x2="624" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><path class="chart__mark chart__c1 chart__area chart__area--fade" d="M44,201.33 L44,280 Z" style="fill:url(#chart-grad-ff971182477fa784)"/><g><title>Y: 3</title><rect class="chart__mark chart__c1 chart__bar" id="mixed-chart-mark-2" x="418.67" y="162" width="24" height="118" rx="4"/><g class="chart__tip" aria-hidden="true"><rect x="409.37" y="132" width="42.6" height="20" rx="4"/><text x="430.67" y="146" text-anchor="middle">Y: 3</text></g></g><path class="chart__mark chart__c1 chart__line" d="M237.33,83.33" stroke-width="1.5" stroke-dasharray="6 3"/><g class="chart__mark chart__c1 chart__point" id="mixed-chart-mark-pt-s-3"><title>Y: 6</title><path d="M624,39.96 L620.5,46.02 L627.5,46.02 Z"/></g><g class="chart__tip" aria-hidden="true"><rect x="602.7" y="14" width="42.6" height="20" rx="4"/><text x="624" y="28" text-anchor="middle">Y: 6</text></g><text class="chart__axis-label chart__axis-label--x" x="44" y="296" text-anchor="middle">0</text><text class="chart__axis-label chart__axis-label--x" x="237.33" y="296" text-anchor="middle">1</text><text class="chart__axis-label chart__axis-label--x" x="430.67" y="296" text-anchor="middle">2</text><text class="chart__axis-label chart__axis-label--x" x="624" y="296" text-anchor="middle">3</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="204.33" text-anchor="end">2</text><text class="chart__axis-label" x="38" y="125.67" text-anchor="end">4</text><text class="chart__axis-label" x="38" y="47" text-anchor="end">6</text></svg></div><table class="chart__sr" role="presentation"><caption>Mixed &lt;marks&gt; &amp; &quot;shapes&quot;</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">0</th><td>2</td></tr><tr><th scope="row">1</th><td>5</td></tr><tr><th scope="row">2</th><td>3</td></tr><tr><th scope="row">3</th><td>6</td></tr></tbody></table></figure>
"""#,
		"island-bar": #"""
<figure class="chart" id="bar-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Jan-Atlas" data-island-action="chart-select~x~@SmFu" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 8</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Jan-Boreas" data-island-action="chart-select~x~@SmFu" x="59.68" y="20" width="235.14" height="104" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-10" width="69.2" height="20" rx="4"/><text x="177.24" y="4" text-anchor="middle">Sales: 8</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Feb-Atlas" data-island-action="chart-select~x~@RmVi" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 15</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Feb-Boreas" data-island-action="chart-select~x~@RmVi" x="373.19" y="20" width="235.14" height="0" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 15</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>Atlas</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>Boreas</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Atlas</th><th scope="col">Boreas</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td><td>8</td></tr><tr><th scope="row">Feb</th><td>20</td><td>15</td></tr></tbody></table></figure>
"""#,
		"routed-bar": #"""
<figure class="chart" id="bar-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Jan-Atlas" data-component-id="\#(ComponentID(seed: "bar-chart-mark-Jan-Atlas").value)" data-event="click" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 8</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Jan-Boreas" data-component-id="\#(ComponentID(seed: "bar-chart-mark-Jan-Boreas").value)" data-event="click" x="59.68" y="20" width="235.14" height="104" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-10" width="69.2" height="20" rx="4"/><text x="177.24" y="4" text-anchor="middle">Sales: 8</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="bar-chart-mark-Feb-Atlas" data-component-id="\#(ComponentID(seed: "bar-chart-mark-Feb-Atlas").value)" data-event="click" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 15</title><rect class="chart__mark chart__c2 chart__bar" id="bar-chart-mark-Feb-Boreas" data-component-id="\#(ComponentID(seed: "bar-chart-mark-Feb-Boreas").value)" data-event="click" x="373.19" y="20" width="235.14" height="0" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 15</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>Atlas</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>Boreas</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Atlas</th><th scope="col">Boreas</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td><td>8</td></tr><tr><th scope="row">Feb</th><td>20</td><td>15</td></tr></tbody></table></figure>
"""#,
		"hooked-bar": #"""
<figure class="chart" id="bar-chart" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="i-1a1hm8i6" data-testid="smoke-chart-mark-Jan-Atlas" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 8</title><rect class="chart__mark chart__c2 chart__bar" id="i-36tgx8qh" data-testid="smoke-chart-mark-Jan-Boreas" x="59.68" y="20" width="235.14" height="104" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-10" width="69.2" height="20" rx="4"/><text x="177.24" y="4" text-anchor="middle">Sales: 8</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="i-l5smrq36" data-testid="smoke-chart-mark-Feb-Atlas" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 15</title><rect class="chart__mark chart__c2 chart__bar" id="i-7gaur5b9" data-testid="smoke-chart-mark-Feb-Boreas" x="373.19" y="20" width="235.14" height="0" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 15</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>Atlas</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>Boreas</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Atlas</th><th scope="col">Boreas</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td><td>8</td></tr><tr><th scope="row">Feb</th><td>20</td><td>15</td></tr></tbody></table></figure>
"""#,
		"rooted-bar": #"""
<figure class="chart" id="i-no1cd2xn" style="--chart-w:640px" role="img" aria-label="Chart with 4 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="i-cpmfyso3" data-testid="smoke-chart-mark-Jan-Atlas" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 8</title><rect class="chart__mark chart__c2 chart__bar" id="i-q8w1kade" data-testid="smoke-chart-mark-Jan-Boreas" x="59.68" y="20" width="235.14" height="104" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="142.64" y="-10" width="69.2" height="20" rx="4"/><text x="177.24" y="4" text-anchor="middle">Sales: 8</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="i-bpxthopt" data-testid="smoke-chart-mark-Feb-Atlas" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><g><title>Sales: 15</title><rect class="chart__mark chart__c2 chart__bar" id="i-p97f36f4" data-testid="smoke-chart-mark-Feb-Boreas" x="373.19" y="20" width="235.14" height="0" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 15</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><figcaption class="chart__legend chart__legend--bottom"><span class="chart__legend-item"><span class="chart__swatch chart__c1"></span>Atlas</span><span class="chart__legend-item"><span class="chart__swatch chart__c2"></span>Boreas</span></figcaption><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Atlas</th><th scope="col">Boreas</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td><td>8</td></tr><tr><th scope="row">Feb</th><td>20</td><td>15</td></tr></tbody></table></figure>
"""#,
	]
}

// MARK: - ChartSVGByteSinkTests

@Suite("ChartSVGByteSinkTests")
struct ChartSVGByteSinkTests {
	/// the pinned bytes of one case.
	private func golden(_ name: String) -> String {
		ChartGoldenBytes.svg[name] ?? ""
	}

	/// every door for one declaration must reproduce the pinned bytes.
	private func assertParity(_ name: String, _ spec: ChartSpec) {
		let pinned = golden(name)
		#expect(!pinned.isEmpty, "\(name): no pinned bytes")
		let bytes = Array(pinned.utf8)

		let arena = ChartSVGEmitter.render(spec, wiring: StaticChartWiring()).markup.html
		#expect(arena == pinned, "\(name): the emitter's arena door drifted")

		var sink = HTMLBuffer()
		ChartSVGEmitter.render(spec, wiring: StaticChartWiring(), into: &sink)
		#expect(sink.bytes == bytes, "\(name): the byte sink drifted")

		#expect(Chart(spec).markup.html == pinned, "\(name): the host view drifted")
		#expect(Chart(spec).viewNode.markup.html == pinned, "\(name): the host arena node drifted")
	}

	@Test func barIsByteIdentical() {
		assertParity("bar", ChartByteFixtures.bar())
	}

	@Test func lineIsByteIdentical() {
		assertParity("line", ChartByteFixtures.line())
	}

	@Test func areaIsByteIdentical() {
		assertParity("area", ChartByteFixtures.area())
	}

	@Test func scatterIsByteIdentical() {
		assertParity("scatter", ChartByteFixtures.scatter())
	}

	@Test func sectorIsByteIdentical() {
		assertParity("sector", ChartByteFixtures.sector())
	}

	@Test func donutIsByteIdentical() {
		assertParity("donut", ChartByteFixtures.donut())
	}

	@Test func radarIsByteIdentical() {
		assertParity("radar", ChartByteFixtures.radar())
	}

	@Test func radialIsByteIdentical() {
		assertParity("radial", ChartByteFixtures.radial())
	}

	@Test func emptyIsByteIdentical() {
		assertParity("empty", ChartByteFixtures.empty())
	}

	@Test func heatmapIsByteIdentical() {
		assertParity("heatmap", ChartByteFixtures.heatmap())
	}

	@Test func ruledIsByteIdentical() {
		assertParity("ruled", ChartByteFixtures.ruled())
	}

	@Test func mixedIsByteIdentical() {
		assertParity("mixed", ChartByteFixtures.mixed())
	}

	// MARK: the transport doors

	@Test func islandWiringIsByteIdentical() {
		let pinned = golden("island-bar")
		let node = ChartSVGEmitter.render(ChartByteFixtures.bar(), wiring: IslandChartWiring()).markup.html
		#expect(node == pinned, "the island's arena door drifted")
		var sink = HTMLBuffer()
		ChartSVGEmitter.render(ChartByteFixtures.bar(), wiring: IslandChartWiring(), into: &sink)
		#expect(sink.bytes == Array(pinned.utf8), "the island's byte door drifted")
	}

	@Test func routedMarksAreByteIdentical() {
		let pinned = golden("routed-bar")
		let chart = Chart(ChartByteFixtures.bar()).onSelectMark { _, _ in [] }
		#expect(chart.markup.html == pinned, "the routed host view drifted")
		#expect(chart.viewNode.markup.html == pinned, "the routed arena node drifted")
	}

	@Test func hookedMarksAreByteIdentical() {
		let pinned = golden("hooked-bar")
		let chart = Chart(ChartByteFixtures.bar()).chartMarkHook(ChartByteSinkHook.smokeChartMark)
		#expect(chart.markup.html == pinned, "the hooked host view drifted")
		#expect(chart.viewNode.markup.html == pinned, "the hooked arena node drifted")
	}

	@Test func typedRootMarksAreByteIdentical() {
		let pinned = golden("rooted-bar")
		let chart = Chart(ChartByteFixtures.bar(), root: CaptureRoot.smoke)
			.chartMarkHook(ChartByteSinkHook.smokeChartMark)
		#expect(chart.markup.html == pinned, "the typed-root host view drifted")
		#expect(chart.viewNode.markup.html == pinned, "the typed-root arena node drifted")
	}

	// MARK: sink semantics

	/// the byte door writes where the caller says: bytes already in the buffer
	/// stay, and the figure lands between them — a sink, not a replacement.
	@Test func theSinkAppendsIntoTheCallersBuffer() {
		var sink = HTMLBuffer()
		sink.append("<main>")
		ChartSVGEmitter.render(ChartByteFixtures.radial(), markHook: nil, wiring: StaticChartWiring(), into: &sink)
		sink.append("</main>")
		let expected = "<main>" + golden("radial") + "</main>"
		#expect(sink.bytes == Array(expected.utf8), "the sink did not append in place")
	}

	/// two figures in one buffer are two figures' bytes, in order.
	@Test func twoFiguresShareOneBuffer() {
		var sink = HTMLBuffer()
		ChartSVGEmitter.render(ChartByteFixtures.empty(), wiring: StaticChartWiring(), into: &sink)
		ChartSVGEmitter.render(ChartByteFixtures.radial(), wiring: StaticChartWiring(), into: &sink)
		let expected = golden("empty") + golden("radial")
		#expect(sink.bytes == Array(expected.utf8), "two renders in one buffer drifted")
	}

	/// the pinned table covers every fixture plus the four transport cases; a
	/// new fixture without a pin fails here rather than passing silently.
	@Test func everyFixtureIsPinned() {
		let pinnedNames = Set(ChartGoldenBytes.svg.keys)
		for (name, _) in ChartByteFixtures.all() {
			#expect(pinnedNames.contains(name), "\(name) has no pinned bytes")
		}
		#expect(pinnedNames.count == ChartByteFixtures.all().count + 4, "the pin table's shape changed")
	}
}
