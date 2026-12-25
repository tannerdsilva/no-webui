import Testing
import WebUI
import WebUIDesignSystem

// the S-B09 gantt unit change: `Bar.start` and `Bar.span` are percent-of-track
// (`Int` 0…100), emitted as `margin-left:<start>%;width:<span>%` so a bar scales
// with its track at every viewport.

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
}
