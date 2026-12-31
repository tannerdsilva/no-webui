import Testing
import Synchronization
import WebUI
import WebUIDesignSystem

// the CalendarDate-backed calendar surface: MonthAnchor folds a year and
// month through the wire leaf's civil date, Day carries the date its cell
// stands for, and the date-carrying onSelectDay door hands that Day (with its
// date) and its grid index to the handler while the original index-first
// initializer keeps its bytes and dispatch order.

@Suite("CalendarDateAndGridTests")
struct CalendarDateAndGridTests {

	// MARK: - MonthAnchor

	@Test("MonthAnchor anchors to the first day of its month from parts or a date")
	func monthAnchorFirstDay() throws {
		let anchor = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		#expect(anchor.year == 2026)
		#expect(anchor.month == 12)
		#expect(anchor.firstDay.isoString == "2026-12-01")
		#expect(anchor.isoString == "2026-12")
		#expect(anchor.description == "2026-12")

		let midMonth = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let fromDate = try #require(WebUICalendar.MonthAnchor(date: midMonth))
		#expect(fromDate == anchor)
		#expect(fromDate.firstDay.isoString == "2026-12-01")
		#expect(fromDate.hashValue == anchor.hashValue)
	}

	@Test("MonthAnchor rejects months and years outside the calendar band")
	func monthAnchorRejectsInvalidParts() {
		#expect(WebUICalendar.MonthAnchor(year: 2026, month: 0) == nil)
		#expect(WebUICalendar.MonthAnchor(year: 2026, month: 13) == nil)
		#expect(WebUICalendar.MonthAnchor(year: -1, month: 12) == nil)
		#expect(WebUICalendar.MonthAnchor(year: 10_000, month: 1) == nil)
		#expect(WebUICalendar.MonthAnchor(year: 0, month: 1) != nil)
		#expect(WebUICalendar.MonthAnchor(year: 9999, month: 12) != nil)
	}

	@Test("MonthAnchor dayCount follows the gregorian month lengths")
	func monthAnchorDayCount() throws {
		let leapFeb = try #require(WebUICalendar.MonthAnchor(year: 2024, month: 2))
		let commonFeb = try #require(WebUICalendar.MonthAnchor(year: 2025, month: 2))
		let centuryFeb = try #require(WebUICalendar.MonthAnchor(year: 1900, month: 2))
		let quadFeb = try #require(WebUICalendar.MonthAnchor(year: 2000, month: 2))
		let april = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 4))
		let december = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		#expect(leapFeb.dayCount == 29)
		#expect(commonFeb.dayCount == 28)
		#expect(centuryFeb.dayCount == 28)
		#expect(quadFeb.dayCount == 29)
		#expect(april.dayCount == 30)
		#expect(december.dayCount == 31)
	}

	@Test("MonthAnchor dates, membership and leading blanks resolve through CalendarDate")
	func monthAnchorDates() throws {
		let anchor = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		let dates = anchor.dates
		#expect(dates.count == 31)
		#expect(dates.first?.isoString == "2026-12-01")
		#expect(dates.last?.isoString == "2026-12-31")
		#expect(anchor.date(25)?.isoString == "2026-12-25")
		#expect(anchor.date(0) == nil)
		#expect(anchor.date(32) == nil)

		let inside = try #require(CalendarDate(isoString: "2026-12-31"))
		let nextMonth = try #require(CalendarDate(isoString: "2027-01-01"))
		#expect(anchor.contains(inside))
		#expect(!anchor.contains(nextMonth))

		// 2026-12-01 was a tuesday (sunday = 0), so two blanks lead a
		// sunday-first grid.
		#expect(anchor.firstDay.weekday == 2)
		#expect(anchor.leadingBlankDays == 2)
	}

	@Test("MonthAnchor month arithmetic crosses year boundaries and stops at the band")
	func monthAnchorArithmetic() throws {
		let december = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		let januaryNext = try #require(december.next)
		#expect(januaryNext.isoString == "2027-01")
		#expect(januaryNext.next?.isoString == "2027-02")
		#expect(december.previous?.isoString == "2026-11")
		#expect(december.addingMonths(0) == december)
		#expect(december.addingMonths(14)?.isoString == "2028-02")
		#expect(december.addingMonths(-12)?.isoString == "2025-12")

		let january = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 1))
		#expect(january.previous?.isoString == "2025-12")

		// the representable band ends on both sides
		let first = try #require(WebUICalendar.MonthAnchor(year: 0, month: 1))
		#expect(first.previous == nil)
		#expect(first.addingMonths(-1) == nil)
		let last = try #require(WebUICalendar.MonthAnchor(year: 9999, month: 12))
		#expect(last.next == nil)
		#expect(last.addingMonths(1) == nil)

		#expect(december < januaryNext)
		#expect(december.addingMonths(1) == januaryNext)
	}

	// MARK: - Day.date

	@Test("Day carries an optional CalendarDate without changing its defaults")
	func dayCarriesDate() throws {
		let plain = WebUICalendar.Day(27, today: true)
		#expect(plain.date == nil)
		#expect(plain.num == 27)
		#expect(plain.today)

		let date = try #require(CalendarDate(year: 2026, month: 12, day: 27))
		let dated = WebUICalendar.Day(27, today: true, date: date)
		#expect(dated.date == date)
		#expect(dated.num == 27)
		#expect(dated.today)
		#expect(!dated.muted)
		#expect(!dated.selected)
		#expect(!dated.inRange)
		#expect(dated.events == 0)
	}

	@Test("a dated day cell renders data-date and an undated cell does not")
	func datedDayCellBytes() throws {
		let date = try #require(CalendarDate(year: 2026, month: 12, day: 27))
		let html = WebUICalendar(month: "December 2026", days: [
			.init(27, today: true, date: date),
			.init(28),
		]).markup.html
		#expect(html.contains("data-date=\"2026-12-27\""), "got: \(html)")
		#expect(!html.contains("data-date=\"2026-12-28\""), "got: \(html)")
		#expect(html.contains("calendar__day calendar__day--today"), "got: \(html)")

		let undated = WebUICalendar(month: "A", days: [.init(1)]).markup.html
		#expect(!undated.contains("data-date"), "got: \(undated)")
	}

	// MARK: - the date-carrying initializer

	@Test("the anchor initializer renders the same bytes as the month-string initializer")
	func anchorInitPreservesBytes() throws {
		let anchor = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		let date = try #require(anchor.date(1))
		let days = [WebUICalendar.Day(1, date: date), WebUICalendar.Day(2)]
		let legacy = WebUICalendar(month: anchor.isoString, days: days, id: "cal").markup.html
		let anchored = WebUICalendar(anchor: anchor, days: days, id: "cal").markup.html
		#expect(anchored == legacy)

		let titled = WebUICalendar(anchor: anchor, month: "December 2026", days: days, id: "cal").markup.html
		#expect(titled.contains("calendar__month\">December 2026"), "got: \(titled)")
	}

	@Test("an anchored calendar without onSelectDay leaves its day cells inert")
	func anchoredCalendarInertDays() throws {
		let anchor = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		let html = WebUICalendar(anchor: anchor, days: [.init(1), .init(2, muted: true)]).markup.html
		#expect(!html.contains("type=\"button\""), "got: \(html)")
		#expect(!html.contains("aria-pressed"), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
	}

	@Test("date-carrying onSelectDay dispatches each Day with its date and index")
	func datedOnSelectDayDispatchesDate() async throws {
		let anchor = try #require(WebUICalendar.MonthAnchor(year: 2026, month: 12))
		let first = try #require(anchor.date(1))
		let second = try #require(anchor.date(2))
		let router = EventRouter()
		let seen = Mutex<[(String, Int, Int, Bool)]>([])
		let calendar = WebUICalendar(
			anchor: anchor,
			month: "December 2026",
			days: [
				.init(1, today: true, date: first),
				.init(2, muted: true, selected: true, date: second),
				.init(3),
			],
			id: "cal",
			onSelectDay: { day, index in
				seen.withLock { $0.append((day.date?.isoString ?? "nil", day.num, index, day.muted)) }
				return .refresh
			}
		)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { calendar.markup.html }
		#expect(router.handlerCount == 3, "got: \(html)")
		#expect(html.contains("type=\"button\" aria-pressed=\"false\" aria-current=\"date\""), "got: \(html)")
		#expect(html.contains("aria-pressed=\"true\""), "got: \(html)")
		#expect(html.contains("data-date=\"2026-12-01\""), "got: \(html)")
		#expect(html.contains("data-date=\"2026-12-02\""), "got: \(html)")

		let base = MintedDOMTarget("cal").token
		for index in 0..<3 {
			let token = base.child("calendar.day").child(index)
			_ = await router.dispatch(EventData(component: ComponentID(token), event: .click, data: [:]))
		}
		#expect(seen.withLock { $0.map { "\($0.0):\($0.1):\($0.2):\($0.3)" } } == [
			"2026-12-01:1:0:false",
			"2026-12-02:2:1:true",
			"nil:3:2:false",
		])
	}

	@Test("the index-first onSelectDay initializer still dispatches index and day")
	func legacyOnSelectDayStillDispatches() async {
		let router = EventRouter()
		let seen = Mutex<[(Int, Int, Bool)]>([])
		let calendar = WebUICalendar(
			month: "December",
			days: [.init(1), .init(2, muted: true)],
			id: "cal",
			onSelectDay: { index, day in
				seen.withLock { $0.append((index, day.num, day.muted)) }
				return .refresh
			}
		)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { calendar.markup.html }
		#expect(router.handlerCount == 2, "got: \(html)")
		#expect(!html.contains("data-date"), "got: \(html)")

		let base = MintedDOMTarget("cal").token
		for index in 0..<2 {
			let token = base.child("calendar.day").child(index)
			_ = await router.dispatch(EventData(component: ComponentID(token), event: .click, data: [:]))
		}
		#expect(seen.withLock { $0.map { "\($0.0):\($0.1):\($0.2)" } } == ["0:1:false", "1:2:true"])
	}
}
