// the chart-mark hook door.
//
// a chart a gate addresses by mark ships `data-testid` beside a minted `i-…`
// id, mirroring the typed controls' test-hook door. a chart with no hook
// prefix keeps the legacy bytes exactly: the readable mark id, no test hook.

import Testing
import WebUIChart
import WebUIChartSpec
import WebUIWire

// MARK: - fixtures

/// the pinned mark prefix the smoke page supplies.
private enum ChartMarkHookSpelling: String, TestHook {
	case smokeChartMark = "smoke-chart-mark"
}

/// a typed root, so the structural door is exercised beside the string door.
@IDScope
private enum ChartMarkHookRoot {
	case smoke
}

// MARK: - ChartMarkHookTests

@Suite("ChartMarkHookTests")
struct ChartMarkHookTests {
	/// two months, two products: four marks, one per (month, product) pair.
	private static let marketData: [(month: String, product: String, sales: Double)] = [
		("Jan", "Atlas", 12), ("Jan", "Boreas", 8),
		("Feb", "Atlas", 20), ("Feb", "Boreas", 15),
	]

	/// every mark's readable label, in paint order.
	private static let markLabels = ["Jan-Atlas", "Jan-Boreas", "Feb-Atlas", "Feb-Boreas"]

	/// the smoke page's chart shape: the string-id door, unhooked.
	private static func plainChart() -> Chart {
		Chart(marketData) { d in
			.bar(x: .value("Month", d.month), y: .value("Sales", d.sales))
				.foregroundStyle(by: d.product)
		}
		.chartID("smoke-chart")
	}

	/// the same chart with the gate's mark prefix.
	private static func hookedChart() -> Chart {
		plainChart().chartMarkHook(ChartMarkHookSpelling.smokeChartMark)
	}

	// MARK: helpers

	/// the markup chunk that begins at the `<` opening `label`'s hooked mark.
	private func markTag(_ html: String, label: String) -> String? {
		let needle = "data-testid=\"smoke-chart-mark-\(label)\""
		return html.split(separator: "<").first { $0.contains(needle) }.map { "<" + $0 }
	}

	/// the value of one attribute on a single tag.
	private func attribute(_ name: String, of tag: String) -> String? {
		guard let open = tag.range(of: " \(name)=\"") else { return nil }
		let rest = tag[open.upperBound...]
		guard let close = rest.firstIndex(of: "\"") else { return nil }
		return String(rest[..<close])
	}

	// MARK: (a) the pinned spelling + (b) the minted id

	@Test func hookedMarkShipsItsTestIDBesideAMintedID() {
		let html = Self.hookedChart().chartStatic().markup.html
		let tag = markTag(html, label: "Jan-Atlas")
		#expect(tag?.contains("data-testid=\"smoke-chart-mark-Jan-Atlas\"") == true)

		let id = tag.flatMap { attribute("id", of: $0) }
		#expect(id?.hasPrefix("i-") == true)
		#expect(id?.count == 10)
		#expect(id?.dropFirst(2).allSatisfy { $0.isNumber || $0.isLowercase } == true)
		#expect(id != "smoke-chart-mark-Jan-Atlas")
		#expect(!html.contains(" id=\"smoke-chart-mark-Jan-Atlas\""))
	}

	// MARK: (c) the unhooked bytes are the legacy bytes

	@Test func unhookedRenderKeepsTheLegacyBytes() {
		let out = Chart([
			.bar(x: .value("Month", "Jan"), y: .value("Sales", 12)),
			.bar(x: .value("Month", "Feb"), y: .value("Sales", 20)),
		], id: "sales").chartStatic().markup.html
		#expect(out == Self.legacyUnhookedMarkup)
		#expect(!out.contains("data-testid"))
	}

	// MARK: (d) every mark of a multi-mark chart gets its own hook

	@Test func everyMarkOfAMultiMarkChartGetsItsOwnHook() {
		let html = Self.hookedChart().chartStatic().markup.html
		for label in Self.markLabels {
			#expect(html.contains("data-testid=\"smoke-chart-mark-\(label)\""))
		}

		let ids = Self.markLabels.compactMap { label in
			markTag(html, label: label).flatMap { attribute("id", of: $0) }
		}
		#expect(ids.count == Self.markLabels.count)
		#expect(Set(ids).count == ids.count)
		#expect(ids.allSatisfy { $0.hasPrefix("i-") && $0.count == 10 })
	}

	// MARK: the hook rides the island's client-local action

	@Test func hookedMarkCarriesItsHookAndTheIslandAction() {
		let html = Self.hookedChart().markup.html
		let tag = markTag(html, label: "Jan-Atlas")
		#expect(tag?.contains("data-testid=\"smoke-chart-mark-Jan-Atlas\"") == true)
		#expect(tag?.contains("data-island-action=\"chart-select~x~") == true, "the hooked mark lost its island action")
		#expect(!html.contains("data-component-id"), "the default chart registers no server-routed control")
	}

	// MARK: the typed-root door keeps its structural id and gains the hook

	@Test func typedRootMintsItsStructuralIDAndKeepsTheReadableHook() {
		let html = Chart(Self.marketData, root: ChartMarkHookRoot.smoke) { d in
			.bar(x: .value("Month", d.month), y: .value("Sales", d.sales))
				.foregroundStyle(by: d.product)
		}
		.chartStatic()
		.chartMarkHook(ChartMarkHookSpelling.smokeChartMark)
		.markup.html

		let tag = markTag(html, label: "Jan-Atlas")
		#expect(tag?.contains("data-testid=\"smoke-chart-mark-Jan-Atlas\"") == true)
		let id = tag.flatMap { attribute("id", of: $0) }
		#expect(id?.hasPrefix("i-") == true)
		#expect(id?.count == 10)
	}

	// MARK: the hook reaches the default island's fallback and its WUI1 frame

	@Test func hookedChartCarriesTheHookIntoTheIslandFrameAndTheFallback() throws {
		let html = Self.hookedChart().markup.html
		#expect(html.contains("data-webui-island=\"chart\""), "the chart mounts as the default island")
		for label in Self.markLabels {
			#expect(html.contains("data-testid=\"smoke-chart-mark-\(label)\""), "fallback mark \(label) lost its hook")
		}
		let args = try #require(IslandTests.decodedArgs(from: html))
		let mount: (payload: ChartSpec, width: Int?)? = IslandEnvelope.decodeMount(args)
		#expect(mount?.payload.config.markHook == ChartMarkHookSpelling.smokeChartMark.testID)
	}

	// MARK: - the pinned pre-change render

	/// the exact markup this two-bar chart shipped before the hook door
	/// existed; the unhooked path must still emit it byte for byte.
	private static let legacyUnhookedMarkup = #"<figure class="chart" id="sales" style="--chart-w:640px" role="img" aria-label="Chart with 2 marks"><div class="chart__plot"><svg class="chart__svg" viewBox="0 0 640 320" width="640" height="320" role="presentation"><line class="chart__grid" x1="44" y1="280" x2="624" y2="280"/><line class="chart__grid" x1="44" y1="215" x2="624" y2="215"/><line class="chart__grid" x1="44" y1="150" x2="624" y2="150"/><line class="chart__grid" x1="44" y1="85" x2="624" y2="85"/><line class="chart__grid" x1="44" y1="20" x2="624" y2="20"/><line class="chart__grid chart__grid--v" x1="177.24" y1="20" x2="177.24" y2="280"/><line class="chart__grid chart__grid--v" x1="490.76" y1="20" x2="490.76" y2="280"/><line class="chart__baseline" x1="44" y1="280" x2="624" y2="280"/><g><title>Sales: 12</title><rect class="chart__mark chart__c1 chart__bar" id="sales-mark-Jan" x="59.68" y="124" width="235.14" height="156" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="139.32" y="94" width="75.85" height="20" rx="4"/><text x="177.24" y="108" text-anchor="middle">Sales: 12</text></g></g><g><title>Sales: 20</title><rect class="chart__mark chart__c1 chart__bar" id="sales-mark-Feb" x="373.19" y="20" width="235.14" height="260" rx="0"/><g class="chart__tip" aria-hidden="true"><rect x="452.83" y="-10" width="75.85" height="20" rx="4"/><text x="490.76" y="4" text-anchor="middle">Sales: 20</text></g></g><text class="chart__axis-label chart__axis-label--x" x="177.24" y="296" text-anchor="middle">Jan</text><text class="chart__axis-label chart__axis-label--x" x="490.76" y="296" text-anchor="middle">Feb</text><text class="chart__axis-label" x="38" y="283" text-anchor="end">0</text><text class="chart__axis-label" x="38" y="218" text-anchor="end">5</text><text class="chart__axis-label" x="38" y="153" text-anchor="end">10</text><text class="chart__axis-label" x="38" y="88" text-anchor="end">15</text><text class="chart__axis-label" x="38" y="23" text-anchor="end">20</text></svg></div><table class="chart__sr" role="presentation"><caption>Chart data</caption><thead><tr><th scope="col">Category</th><th scope="col">Value</th></tr></thead><tbody><tr><th scope="row">Jan</th><td>12</td></tr><tr><th scope="row">Feb</th><td>20</td></tr></tbody></table></figure>"#
}
