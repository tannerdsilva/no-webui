import Testing
import WebUI
import WebUIDesignSystem

// the S-B09 gantt unit change: `Bar.start` and `Bar.span` are percent-of-track
// (`Int` 0…100), emitted as `margin-left:<start>%;width:<span>%` so a bar scales
// with its track at every viewport.
//
// the date-bearing surface rides the same track: `Range(start:end:)` names the
// calendar span, `Bar(_:start:end:state:)` places a bar by dates (clipped to the
// range and clamped into `0...100`), and `today` draws the sheet's `.gantt__today`
// marker at its clamped percent while computing each dated bar's planned pace.

private func ganttDate(_ iso: String) throws -> CalendarDate {
	try #require(CalendarDate(isoString: iso))
}

@Suite("GanttPercentTests")
struct GanttPercentTests {

	@Test("bars emit percent margin-left and width, not scaled start and px span")
	func barsEmitPercentUnits() {
		let html = WebUIGantt(rows: [
			.init("Track", bars: [
				.init("A", start: 0, span: 25),
				.init("B", start: 25, span: 50, state: .active),
				.init("C", start: 75, span: 100, state: .done),
			]),
		]).markup.html
		#expect(html.contains("style=\"margin-left:0%;width:25%\""), "\(html)")
		#expect(html.contains("style=\"margin-left:25%;width:50%\""), "\(html)")
		#expect(html.contains("style=\"margin-left:75%;width:100%\""), "\(html)")
		#expect(!html.contains("px\""), "no px unit survives in a bar style: \(html)")
	}

	@Test("start is not multiplied by ten any more")
	func startIsNotDecimated() {
		let html = WebUIGantt(rows: [.init("Track", bars: [.init("B", start: 5, span: 10)])]).markup.html
		#expect(html.contains("style=\"margin-left:5%;width:10%\""), "\(html)")
		#expect(!html.contains("margin-left:50%"), "the old 10x start survived: \(html)")
	}

	@Test("state classes ride alongside the percent style")
	func stateClassWithPercentStyle() {
		let html = WebUIGantt(rows: [.init("Track", bars: [.init("W", start: 10, span: 20, state: .warn)])]).markup.html
		#expect(html.contains("class=\"gantt__bar gantt__bar--warn\" style=\"margin-left:10%;width:20%\""), "\(html)")
	}

	@Test("out-of-range start and span clamp to 0...100 at emission")
	func outOfRangeClamps() {
		let html = WebUIGantt(rows: [.init("Track", bars: [
			.init("Low", start: -20, span: -5),
			.init("High", start: 500, span: 250),
		])]).markup.html
		#expect(html.contains("style=\"margin-left:0%;width:0%\""), "\(html)")
		#expect(html.contains("style=\"margin-left:100%;width:100%\""), "\(html)")
		#expect(!html.contains("margin-left:500%"), "\(html)")
	}

	// MARK: - Range

	@Test("Range normalizes its ends and measures the span in days")
	func rangeEndsAndSpan() throws {
		let start = try ganttDate("2026-12-01")
		let end = try ganttDate("2026-12-11")
		let range = WebUIGantt.Range(start: start, end: end)
		#expect(range.start == start)
		#expect(range.end == end)
		#expect(range.days == 10)
		#expect(range.dayCount == 11)
		#expect(range.isoString == "2026-12-01/2026-12-11")
		#expect(range.description == "2026-12-01/2026-12-11")

		let reversed = WebUIGantt.Range(start: end, end: start)
		#expect(reversed == range)
		#expect(reversed.start == start)
		#expect(reversed.end == end)
		#expect(reversed.hashValue == range.hashValue)

		let shorter = WebUIGantt.Range(start: start, end: try ganttDate("2026-12-06"))
		let later = WebUIGantt.Range(start: try ganttDate("2026-12-02"), end: end)
		#expect(shorter < range)
		#expect(range < later)
		#expect(!(range < range))
	}

	@Test("Range membership and clamping hold both ends inclusive")
	func rangeMembershipAndClamping() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		#expect(range.contains(try ganttDate("2026-12-01")))
		#expect(range.contains(try ganttDate("2026-12-06")))
		#expect(range.contains(try ganttDate("2026-12-11")))
		#expect(!range.contains(try ganttDate("2026-11-30")))
		#expect(!range.contains(try ganttDate("2026-12-12")))

		#expect(range.clamped(try ganttDate("2026-11-30")) == range.start)
		#expect(range.clamped(try ganttDate("2026-12-12")) == range.end)
		#expect(range.clamped(try ganttDate("2026-12-06")).isoString == "2026-12-06")
	}

	@Test("Range percent reads 0 at start, 100 at end, and clamps outside dates")
	func rangePercent() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		#expect(range.percent(of: try ganttDate("2026-12-01")) == 0)
		#expect(range.percent(of: try ganttDate("2026-12-06")) == 50)
		#expect(range.percent(of: try ganttDate("2026-12-11")) == 100)
		#expect(range.percent(of: try ganttDate("2026-11-30")) == 0, "an earlier date clamps to start")
		#expect(range.percent(of: try ganttDate("2026-12-12")) == 100, "a later date clamps to end")
		#expect(range.percent(of: try ganttDate("2026-10-01")) == 0)

		// interior positions floor rather than round past an edge
		let third = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-04"))
		#expect(third.days == 3)
		#expect(third.percent(of: try ganttDate("2026-12-02")) == 33)
		#expect(third.percent(of: try ganttDate("2026-12-03")) == 66)
		#expect(third.percent(of: try ganttDate("2026-12-04")) == 100)
	}

	@Test("a one-day Range has no width: before reads 0 and on-or-after reads 100")
	func singleDayRange() throws {
		let day = try ganttDate("2026-12-06")
		let range = WebUIGantt.Range(start: day, end: day)
		#expect(range.days == 0)
		#expect(range.dayCount == 1)
		#expect(range.contains(day))
		#expect(!range.contains(try ganttDate("2026-12-05")))
		#expect(range.percent(of: try ganttDate("2026-12-05")) == 0)
		#expect(range.percent(of: day) == 100)
		#expect(range.percent(of: try ganttDate("2026-12-07")) == 100)
	}

	// MARK: - date-bearing Bar

	@Test("the date-bearing Bar carries its span and leaves the percent fields zero")
	func dateBearingBarFields() throws {
		let start = try ganttDate("2026-12-01")
		let end = try ganttDate("2026-12-06")
		let dated = WebUIGantt.Bar("D", start: start, end: end, state: .active)
		#expect(dated.label == "D")
		#expect(dated.state == .active)
		#expect(dated.start == 0)
		#expect(dated.span == 0)
		#expect(dated.dates?.start == start)
		#expect(dated.dates?.end == end)

		let percent = WebUIGantt.Bar("P", start: 10, span: 20)
		#expect(percent.dates == nil)
		#expect(percent.start == 10)
		#expect(percent.span == 20)

		// a reversed pair normalizes through Range
		let flipped = WebUIGantt.Bar("F", start: end, end: start)
		#expect(flipped.dates == dated.dates)
		#expect(flipped.dates?.start == start)
		#expect(flipped.dates?.end == end)
	}

	@Test("a date-bearing bar clips to the range and clamps into 0...100")
	func dateBearingBarClampsToRange() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))

		let leading = WebUIGantt.Bar("Lead", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-06")).percents(in: range)
		#expect(leading.start == 0)
		#expect(leading.span == 50)

		let trailing = WebUIGantt.Bar("Trail", start: try ganttDate("2026-12-06"), end: try ganttDate("2026-12-11")).percents(in: range)
		#expect(trailing.start == 50)
		#expect(trailing.span == 50)

		let full = WebUIGantt.Bar("Full", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11")).percents(in: range)
		#expect(full.start == 0)
		#expect(full.span == 100)

		// a bar reaching past both edges stops at them
		let overrun = WebUIGantt.Bar("Over", start: try ganttDate("2026-11-25"), end: try ganttDate("2026-12-20")).percents(in: range)
		#expect(overrun.start == 0)
		#expect(overrun.span == 100)

		// a bar starting before the range is clipped to the range's start
		let early = WebUIGantt.Bar("Early", start: try ganttDate("2026-11-25"), end: try ganttDate("2026-12-06")).percents(in: range)
		#expect(early.start == 0)
		#expect(early.span == 50)

		// a bar ending after the range is clipped to the range's end
		let late = WebUIGantt.Bar("Late", start: try ganttDate("2026-12-06"), end: try ganttDate("2026-12-20")).percents(in: range)
		#expect(late.start == 50)
		#expect(late.span == 50)

		// bars that touch no day of the range collapse at the edge they sit beyond
		let before = WebUIGantt.Bar("Before", start: try ganttDate("2026-11-01"), end: try ganttDate("2026-11-30")).percents(in: range)
		#expect(before.start == 0)
		#expect(before.span == 0)

		let after = WebUIGantt.Bar("After", start: try ganttDate("2026-12-12"), end: try ganttDate("2026-12-20")).percents(in: range)
		#expect(after.start == 100)
		#expect(after.span == 0)

		// a percent bar keeps its own clamped fields no matter the range
		let percent = WebUIGantt.Bar("Pct", start: 10, span: 20).percents(in: range)
		#expect(percent.start == 10)
		#expect(percent.span == 20)
		let clamped = WebUIGantt.Bar("Clamp", start: -5, span: 250).percents(in: range)
		#expect(clamped.start == 0)
		#expect(clamped.span == 100)

		// a date-bearing bar with no track range cannot be placed
		let unplaced = WebUIGantt.Bar("None", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-06")).percents(in: nil)
		#expect(unplaced.start == 0)
		#expect(unplaced.span == 0)

		// a one-day range is filled by a bar touching its day and empty otherwise
		let oneDay = WebUIGantt.Range(start: try ganttDate("2026-12-06"), end: try ganttDate("2026-12-06"))
		let touching = WebUIGantt.Bar("Touch", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-06")).percents(in: oneDay)
		#expect(touching.start == 0)
		#expect(touching.span == 100)
		let apart = WebUIGantt.Bar("Apart", start: try ganttDate("2026-12-07"), end: try ganttDate("2026-12-08")).percents(in: oneDay)
		#expect(apart.start == 0)
		#expect(apart.span == 0)
	}

	@Test("date-bearing bars render the resolved percent style and state class")
	func dateBearingBarBytes() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		let html = WebUIGantt(rows: [
			.init("Track", bars: [
				.init("D", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-06"), state: .done),
				.init("P", start: 10, span: 20, state: .warn),
			]),
		], range: range).markup.html
		#expect(html.contains("class=\"gantt__bar gantt__bar--done\" style=\"margin-left:0%;width:50%\""), "\(html)")
		#expect(html.contains("class=\"gantt__bar gantt__bar--warn\" style=\"margin-left:10%;width:20%\""), "\(html)")
		#expect(!html.contains("px\""), "no px unit survives in a bar style: \(html)")
	}

	@Test("a range without today does not move percent-bar bytes")
	func rangeDoesNotMovePercentBytes() throws {
		let rows: [WebUIGantt.Row] = [.init("Track", bars: [
			.init("A", start: 0, span: 25),
			.init("B", start: 25, span: 50, state: .active),
		])]
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		let plain = WebUIGantt(rows: rows).markup.html
		let ranged = WebUIGantt(rows: rows, range: range).markup.html
		#expect(plain == ranged)
		#expect(!ranged.contains("gantt__today"), "\(ranged)")
	}

	@Test("a date-bearing bar with no range renders a zero-width bar")
	func dateBearingBarWithoutRange() throws {
		let html = WebUIGantt(rows: [.init("Track", bars: [
			.init("D", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-06")),
		])]).markup.html
		#expect(html.contains("style=\"margin-left:0%;width:0%\""), "\(html)")
	}

	// MARK: - today and planned pace

	@Test("today clamps into the range and computes its track percent")
	func todayPercentClamps() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		let rows: [WebUIGantt.Row] = [.init("Track", bars: [.init("A", start: 0, span: 25)])]

		#expect(WebUIGantt(rows: rows).todayPercent == nil)
		#expect(WebUIGantt(rows: rows, range: range).todayPercent == nil)
		#expect(WebUIGantt(rows: rows, today: try ganttDate("2026-12-06")).todayPercent == nil)

		let midpoint = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-12-06"))
		#expect(midpoint.todayPercent == 50)
		let before = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-11-01"))
		#expect(before.todayPercent == 0)
		let after = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-12-31"))
		#expect(after.todayPercent == 100)
	}

	@Test("today draws the sheet's gantt__today marker at its clamped percent in every track")
	func todayMarkerRenders() throws {
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		let rows: [WebUIGantt.Row] = [
			.init("One", bars: [.init("A", start: 0, span: 25)]),
			.init("Two", bars: []),
		]
		let html = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-12-06")).markup.html
		let marker = "<div class=\"gantt__today\" aria-hidden=\"true\" style=\"left:50%\"></div>"
		#expect(html.contains(marker), "\(html)")
		#expect(html.components(separatedBy: marker).count - 1 == 2, "one marker per row track: \(html)")

		let beforeMarker = "<div class=\"gantt__today\" aria-hidden=\"true\" style=\"left:0%\"></div>"
		let before = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-11-01")).markup.html
		#expect(before.contains(beforeMarker), "\(before)")

		let afterMarker = "<div class=\"gantt__today\" aria-hidden=\"true\" style=\"left:100%\"></div>"
		let after = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-12-31")).markup.html
		#expect(after.contains(afterMarker), "\(after)")

		// no today, or no range, leaves the marker out entirely
		#expect(!WebUIGantt(rows: rows, range: range).markup.html.contains("gantt__today"))
		#expect(!WebUIGantt(rows: rows, today: try ganttDate("2026-12-06")).markup.html.contains("gantt__today"))
	}

	@Test("planned pace is the floored percent of a dated bar's own span elapsed by today")
	func plannedPace() throws {
		let bar = WebUIGantt.Bar("B", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		#expect(bar.plannedPace(on: try ganttDate("2026-11-30")) == 0, "before the bar starts")
		#expect(bar.plannedPace(on: try ganttDate("2026-12-01")) == 0)
		#expect(bar.plannedPace(on: try ganttDate("2026-12-06")) == 50)
		#expect(bar.plannedPace(on: try ganttDate("2026-12-11")) == 100)
		#expect(bar.plannedPace(on: try ganttDate("2026-12-20")) == 100, "after the bar ends")

		let third = WebUIGantt.Bar("T", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-04"))
		#expect(third.plannedPace(on: try ganttDate("2026-12-02")) == 33)

		let oneDay = WebUIGantt.Bar("O", start: try ganttDate("2026-12-06"), end: try ganttDate("2026-12-06"))
		#expect(oneDay.plannedPace(on: try ganttDate("2026-12-05")) == 0)
		#expect(oneDay.plannedPace(on: try ganttDate("2026-12-06")) == 100)
		#expect(oneDay.plannedPace(on: try ganttDate("2026-12-07")) == 100)

		#expect(WebUIGantt.Bar("P", start: 10, span: 20).plannedPace(on: try ganttDate("2026-12-06")) == nil)
	}

	@Test("the view's today anchors plannedPace(of:) for its bars")
	func viewPlannedPace() throws {
		let bar = WebUIGantt.Bar("B", start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))
		let rows: [WebUIGantt.Row] = [.init("Track", bars: [bar])]
		let range = WebUIGantt.Range(start: try ganttDate("2026-12-01"), end: try ganttDate("2026-12-11"))

		let gantt = WebUIGantt(rows: rows, range: range, today: try ganttDate("2026-12-06"))
		#expect(gantt.plannedPace(of: bar) == 50)
		#expect(gantt.plannedPace(of: .init("P", start: 10, span: 20)) == nil)
		#expect(WebUIGantt(rows: rows, range: range).plannedPace(of: bar) == nil)
	}
}
