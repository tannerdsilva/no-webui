import Testing
import WebUI
import WebUIDesignSystem

// the dogfooding pilot: `WebUIBadge` and `WebUIStat` render through the public
// element layer. these pins are the bytes the string path produced before the
// migration — they are the parity contract, so a change here is a byte change.

@Suite("design-system dogfood")
struct DesignSystemDogfoodTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	// MARK: - badge

	@Test("badge: no dot keeps the plain class list")
	func badgeNoDot() {
		let html = markup(WebUIBadge("New"))
		#expect(html == "<span class=\"badge badge--neutral badge--md\">New</span>", "got: \(html)")
	}

	@Test("badge: the dot span and its trailing space stay")
	func badgeDot() {
		let html = markup(WebUIBadge("Live", dot: true))
		#expect(html == "<span class=\"badge badge--neutral badge--md badge--dot\"><span class=\"badge__dot\"></span> Live</span>", "got: \(html)")
	}

	@Test("badge: tone variants")
	func badgeTones() {
		#expect(markup(WebUIBadge("a", tone: .neutral)) == "<span class=\"badge badge--neutral badge--md\">a</span>")
		#expect(markup(WebUIBadge("a", tone: .primary)) == "<span class=\"badge badge--primary badge--md\">a</span>")
		#expect(markup(WebUIBadge("a", tone: .success)) == "<span class=\"badge badge--success badge--md\">a</span>")
	}

	@Test("badge: size variants")
	func badgeSizes() {
		#expect(markup(WebUIBadge("a", size: .sm)) == "<span class=\"badge badge--neutral badge--sm\">a</span>")
		#expect(markup(WebUIBadge("a", size: .md)) == "<span class=\"badge badge--neutral badge--md\">a</span>")
		#expect(markup(WebUIBadge("a", size: .lg)) == "<span class=\"badge badge--neutral badge--lg\">a</span>")
		#expect(markup(WebUIBadge("a", size: .xl)) == "<span class=\"badge badge--neutral badge--xl\">a</span>")
	}

	@Test("badge: text is escaped")
	func badgeEscaping() {
		let html = markup(WebUIBadge("A&B <c> \"d\" 'e'"))
		#expect(html == "<span class=\"badge badge--neutral badge--md\">A&amp;B &lt;c&gt; &quot;d&quot; &#39;e&#39;</span>", "got: \(html)")
	}

	@Test("badge: dot composes with tone and size")
	func badgeDotToneSize() {
		let html = markup(WebUIBadge("Alert", tone: .danger, size: .xl, dot: true))
		#expect(html == "<span class=\"badge badge--danger badge--xl badge--dot\"><span class=\"badge__dot\"></span> Alert</span>", "got: \(html)")
	}

	// MARK: - stat

	private let arrowUp = "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\" aria-hidden=\"true\"><path d=\"M2 6.5L5 3.5l3 3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
	private let arrowDown = "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\" aria-hidden=\"true\"><path d=\"M2 3.5L5 6.5l3-3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"
	private let arrowFlat = "<svg class=\"stat__trend-arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\" aria-hidden=\"true\"><path d=\"M2 5h6\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg>"

	@Test("stat: label and value only")
	func statLabelValue() {
		let html = markup(WebUIStat(label: "Requests", value: "12.4M"))
		#expect(html == "<div class=\"stat\"><span class=\"stat__label\">Requests</span><span class=\"stat__value\">12.4M</span></div>", "got: \(html)")
	}

	@Test("stat: trend up")
	func statTrendUp() {
		let html = markup(WebUIStat(label: "Requests", value: "12.4M", trend: "+8.1%", trendDirection: .up))
		let expected = "<div class=\"stat\"><span class=\"stat__label\">Requests</span><span class=\"stat__value\">12.4M</span><span class=\"stat__row\"><span class=\"stat__trend stat__trend--up\">\(arrowUp)+8.1%</span></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: trend down")
	func statTrendDown() {
		let html = markup(WebUIStat(label: "Errors", value: "0.2%", trend: "-0.4%", trendDirection: .down))
		let expected = "<div class=\"stat\"><span class=\"stat__label\">Errors</span><span class=\"stat__value\">0.2%</span><span class=\"stat__row\"><span class=\"stat__trend stat__trend--down\">\(arrowDown)-0.4%</span></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: trend flat")
	func statTrendFlat() {
		let html = markup(WebUIStat(label: "Users", value: "1,024", trend: "0.0%", trendDirection: .flat))
		let expected = "<div class=\"stat\"><span class=\"stat__label\">Users</span><span class=\"stat__value\">1,024</span><span class=\"stat__row\"><span class=\"stat__trend stat__trend--flat\">\(arrowFlat)0.0%</span></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: trend with compare")
	func statTrendCompare() {
		let html = markup(WebUIStat(label: "p95 latency", value: "42ms", trend: "-3.2%", trendDirection: .up, compare: "faster"))
		let expected = "<div class=\"stat\"><span class=\"stat__label\">p95 latency</span><span class=\"stat__value\">42ms</span><span class=\"stat__row\"><span class=\"stat__trend stat__trend--up\">\(arrowUp)-3.2%</span><span class=\"stat__compare\">faster</span></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: compare only")
	func statCompareOnly() {
		let html = markup(WebUIStat(label: "L", value: "V", compare: "vs last week"))
		#expect(html == "<div class=\"stat\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span><span class=\"stat__compare\">vs last week</span></div>", "got: \(html)")
	}

	@Test("stat: trend without a direction falls back to compare")
	func statTrendWithoutDirection() {
		let html = markup(WebUIStat(label: "L", value: "V", trend: "+1%", compare: "vs last week"))
		#expect(html == "<div class=\"stat\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span><span class=\"stat__compare\">vs last week</span></div>", "got: \(html)")
	}

	@Test("stat: spark renders the polygon and polyline")
	func statSpark() {
		let html = markup(WebUIStat(label: "L", value: "V", spark: [1, 2, 3]))
		let expected = "<div class=\"stat\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span><span class=\"stat__spark\"><svg viewBox=\"0 0 100 32\" preserveAspectRatio=\"none\" aria-hidden=\"true\"><polygon class=\"stat__spark-area\" points=\"0.0,32.0 0.0,32.0 50.0,16.0 100.0,0.0 100,32 0,32\"/><polyline class=\"stat__spark-line\" points=\"0.0,32.0 50.0,16.0 100.0,0.0\"/></svg></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: a single spark point is omitted")
	func statSparkBelowTwoPoints() {
		let html = markup(WebUIStat(label: "L", value: "V", spark: [1]))
		#expect(html == "<div class=\"stat\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span></div>", "got: \(html)")
	}

	@Test("stat: trend, compare and spark together")
	func statFull() {
		let html = markup(WebUIStat(label: "Requests", value: "12.4M", size: .lg, trend: "+8.1%", trendDirection: .up, compare: "vs last week", spark: [0, 10, 5]))
		let expected = "<div class=\"stat stat--lg\"><span class=\"stat__label\">Requests</span><span class=\"stat__value\">12.4M</span><span class=\"stat__row\"><span class=\"stat__trend stat__trend--up\">\(arrowUp)+8.1%</span><span class=\"stat__compare\">vs last week</span></span><span class=\"stat__spark\"><svg viewBox=\"0 0 100 32\" preserveAspectRatio=\"none\" aria-hidden=\"true\"><polygon class=\"stat__spark-area\" points=\"0.0,32.0 0.0,32.0 50.0,0.0 100.0,16.0 100,32 0,32\"/><polyline class=\"stat__spark-line\" points=\"0.0,32.0 50.0,0.0 100.0,16.0\"/></svg></span></div>"
		#expect(html == expected, "got: \(html)")
	}

	@Test("stat: size class strings")
	func statSizes() {
		#expect(markup(WebUIStat(label: "L", value: "V", size: .sm)) == "<div class=\"stat stat--sm\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span></div>")
		#expect(markup(WebUIStat(label: "L", value: "V", size: .md)) == "<div class=\"stat\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span></div>")
		#expect(markup(WebUIStat(label: "L", value: "V", size: .lg)) == "<div class=\"stat stat--lg\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span></div>")
		#expect(markup(WebUIStat(label: "L", value: "V", size: .xl)) == "<div class=\"stat stat--xl\"><span class=\"stat__label\">L</span><span class=\"stat__value\">V</span></div>")
	}

	@Test("stat: label and value are escaped")
	func statEscaping() {
		let html = markup(WebUIStat(label: "A&B <c>", value: "\"x\" 'y'"))
		#expect(html == "<div class=\"stat\"><span class=\"stat__label\">A&amp;B &lt;c&gt;</span><span class=\"stat__value\">&quot;x&quot; &#39;y&#39;</span></div>", "got: \(html)")
	}
}
