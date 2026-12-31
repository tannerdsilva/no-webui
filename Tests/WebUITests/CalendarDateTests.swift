import Foundation
import Testing
import WebUIWire

// MARK: - CalendarDate
//
// the wire leaf's proleptic-gregorian civil date: whole years/months/days with
// a `daysSinceEpoch` (unix epoch, 1970-01-01) anchor, an iso `YYYY-MM-DD`
// spelling and integer day arithmetic — no Foundation, no `Date`, no locale.
// the reference values below are the gregorian calendar's own facts:
// 1970-01-01 was a thursday (weekday 4, sunday = 0), and 2026-12-30 is day
// 20817, a wednesday (weekday 3).

@Suite("CalendarDateTests")
struct CalendarDateTests {

	// MARK: - leap years

	@Test("gregorian leap years accept feb 29 only on the 4/100/400 rule")
	func gregorianLeapYears() {
		// 2000 is divisible by 400: leap. 2024 is divisible by 4: leap.
		// 1900 is divisible by 100 but not 400: not leap. 2025 is not
		// divisible by 4: not leap.
		#expect(CalendarDate.isLeapYear(2000))
		#expect(CalendarDate.isLeapYear(2024))
		#expect(!CalendarDate.isLeapYear(1900))
		#expect(!CalendarDate.isLeapYear(2025))
		#expect(!CalendarDate.isLeapYear(2100))
		#expect(CalendarDate.isLeapYear(2400))

		#expect(CalendarDate(year: 2000, month: 2, day: 29) != nil)
		#expect(CalendarDate(year: 2024, month: 2, day: 29) != nil)
		#expect(CalendarDate(year: 1900, month: 2, day: 29) == nil)
		#expect(CalendarDate(year: 2025, month: 2, day: 29) == nil)
		#expect(CalendarDate.daysInMonth(2, year: 2000) == 29)
		#expect(CalendarDate.daysInMonth(2, year: 2024) == 29)
		#expect(CalendarDate.daysInMonth(2, year: 1900) == 28)
		#expect(CalendarDate.daysInMonth(2, year: 2025) == 28)
	}

	// MARK: - the epoch anchor

	@Test("1970-01-01 is day zero and a thursday")
	func epochAnchor() throws {
		let epoch = try #require(CalendarDate(year: 1970, month: 1, day: 1))
		#expect(epoch.daysSinceEpoch == 0)
		#expect(epoch.weekday == 4, "1970-01-01 was a thursday; sunday is 0")
		#expect(epoch.year == 1970)
		#expect(epoch.month == 1)
		#expect(epoch.day == 1)
		#expect(epoch.isoString == "1970-01-01")
		#expect(CalendarDate.epoch == epoch)
		#expect(CalendarDate.epoch.daysSinceEpoch == 0)
		let fromDays = try #require(CalendarDate(daysSinceEpoch: 0))
		#expect(fromDays == epoch)
	}

	@Test("2026-12-30 is day 20817 and a wednesday")
	func referenceDate() throws {
		let date = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		#expect(date.daysSinceEpoch == 20817)
		#expect(date.weekday == 3, "2026-12-30 was a wednesday; sunday is 0")
		#expect(date.year == 2026)
		#expect(date.month == 12)
		#expect(date.day == 30)
		#expect(date.isoString == "2026-12-30")
		let parsed = try #require(CalendarDate(isoString: "2026-12-30"))
		#expect(parsed == date)
		let fromDays = try #require(CalendarDate(daysSinceEpoch: 20817))
		#expect(fromDays == date)
	}

	@Test("weekdays advance by one a day and wrap on sunday")
	func weekdaySequence() throws {
		let start = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let expected = [3, 4, 5, 6, 0, 1, 2]
		for offset in 0..<expected.count {
			let day = try #require(start.addingDays(offset))
			#expect(day.weekday == expected[offset], "\(day.isoString): \(day.weekday)")
		}
		// the day before the epoch is 1969-12-31, a wednesday.
		let beforeEpoch = try #require(CalendarDate(daysSinceEpoch: -1))
		#expect(beforeEpoch.isoString == "1969-12-31")
		#expect(beforeEpoch.weekday == 3)
		#expect(beforeEpoch.daysSinceEpoch == -1)
		#expect(beforeEpoch.year == 1969)
		#expect(beforeEpoch.month == 12)
		#expect(beforeEpoch.day == 31)
	}

	// MARK: - day arithmetic

	@Test("days(to:) measures signed whole days between two dates")
	func daysBetween() throws {
		let from = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let to = try #require(CalendarDate(year: 2027, month: 1, day: 1))
		let epoch = CalendarDate.epoch
		#expect(from.days(to: from) == 0)
		#expect(from.days(to: to) == 2)
		#expect(to.days(to: from) == -2)
		#expect(epoch.days(to: from) == 20817)
		#expect(from.days(to: epoch) == -20817)
		#expect(from.days(to: to) == -to.days(to: from))
		#expect(from.days(to: to) == to.daysSinceEpoch - from.daysSinceEpoch)
	}

	@Test("addingDays(_:) moves a date and stays on the gregorian calendar")
	func addingDays() throws {
		let date = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let same = try #require(date.addingDays(0))
		#expect(same == date)
		let next = try #require(date.addingDays(1))
		#expect(next.isoString == "2026-12-31")
		let twoDays = try #require(date.addingDays(2))
		#expect(twoDays.isoString == "2027-01-01")
		let previous = try #require(date.addingDays(-1))
		#expect(previous.isoString == "2026-12-29")
		let fromEpoch = try #require(CalendarDate.epoch.addingDays(20817))
		#expect(fromEpoch == date)
		let advanced = try #require(date.addingDays(100))
		let back = try #require(advanced.addingDays(-100))
		#expect(back == date)

		// across february: leap years keep the 29th, 1900 does not.
		let leapEve = try #require(CalendarDate(year: 2024, month: 2, day: 28))
		let leapDay = try #require(leapEve.addingDays(1))
		#expect(leapDay.isoString == "2024-02-29")
		let march = try #require(leapEve.addingDays(2))
		#expect(march.isoString == "2024-03-01")
		let centuryEve = try #require(CalendarDate(year: 1900, month: 2, day: 28))
		let centuryMarch = try #require(centuryEve.addingDays(1))
		#expect(centuryMarch.isoString == "1900-03-01")
		let quadEve = try #require(CalendarDate(year: 2000, month: 2, day: 28))
		let quadLeap = try #require(quadEve.addingDays(1))
		#expect(quadLeap.isoString == "2000-02-29")
	}

	// MARK: - iso spelling

	@Test("isoString pads month and day to two digits and round-trips")
	func isoSpelling() throws {
		let padded = try #require(CalendarDate(year: 1970, month: 1, day: 5))
		#expect(padded.isoString == "1970-01-05")
		let small = try #require(CalendarDate(year: 99, month: 1, day: 1))
		#expect(small.isoString == "0099-01-01")
		let parsedSmall = try #require(CalendarDate(isoString: "0099-01-01"))
		#expect(parsedSmall == small)

		var cursor = try #require(CalendarDate(year: 2024, month: 2, day: 1))
		for _ in 0..<400 {
			let text = cursor.isoString
			#expect(text.count == 10, "\(text)")
			let parsed = try #require(CalendarDate(isoString: text), "parsing \(text)")
			#expect(parsed == cursor, "round-trip of \(text)")
			#expect(parsed.isoString == text)
			cursor = try #require(cursor.addingDays(1))
		}
	}

	// MARK: - rejection

	@Test("invalid calendar dates are rejected")
	func invalidDatesRejected() throws {
		// month bounds
		#expect(CalendarDate(year: 2026, month: 0, day: 1) == nil)
		#expect(CalendarDate(year: 2026, month: 13, day: 1) == nil)
		#expect(CalendarDate(year: 2026, month: -1, day: 1) == nil)
		// day bounds
		#expect(CalendarDate(year: 2026, month: 1, day: 0) == nil)
		#expect(CalendarDate(year: 2026, month: 1, day: 32) == nil)
		// day beyond the month's own length
		#expect(CalendarDate(year: 2026, month: 4, day: 31) == nil)
		#expect(CalendarDate(year: 2026, month: 6, day: 31) == nil)
		#expect(CalendarDate(year: 2026, month: 2, day: 30) == nil)
		#expect(CalendarDate(year: 2025, month: 2, day: 29) == nil)
		#expect(CalendarDate(year: 1900, month: 2, day: 29) == nil)
		// the supported year band
		#expect(CalendarDate(year: 10_000, month: 1, day: 1) == nil)
		#expect(CalendarDate(year: -1, month: 1, day: 1) == nil)
		// the band's edges are valid, and arithmetic stops at them.
		let last = try #require(CalendarDate(year: CalendarDate.maximumYear, month: 12, day: 31))
		#expect(last.daysSinceEpoch == 2_932_896)
		#expect(last.addingDays(1) == nil)
		let first = try #require(CalendarDate(year: CalendarDate.minimumYear, month: 1, day: 1))
		#expect(first.isoString == "0000-01-01")
		#expect(first.addingDays(-1) == nil)
		// day-count construction rejects counts outside the same band.
		let minDay = first.daysSinceEpoch
		let maxDay = last.daysSinceEpoch
		let minBuilt = try #require(CalendarDate(daysSinceEpoch: minDay))
		let maxBuilt = try #require(CalendarDate(daysSinceEpoch: maxDay))
		#expect(minBuilt == first)
		#expect(maxBuilt == last)
		#expect(CalendarDate(daysSinceEpoch: minDay - 1) == nil)
		#expect(CalendarDate(daysSinceEpoch: maxDay + 1) == nil)
		#expect(CalendarDate(daysSinceEpoch: Int.max) == nil)
		#expect(CalendarDate(daysSinceEpoch: Int.min) == nil)
		// arithmetic that would leave the band or overflow reports nil.
		#expect(CalendarDate.epoch.addingDays(Int.max) == nil)
		#expect(CalendarDate.epoch.addingDays(Int.min) == nil)
	}

	@Test("malformed iso strings are rejected")
	func invalidISOSpellingRejected() {
		let rejected = [
			"",
			"2026-12-30T00:00:00Z", // a full timestamp is not a date
			"2026-12-30 ",          // trailing whitespace
			" 2026-12-30",          // leading whitespace
			"2026-1-1",             // unpadded
			"2026/12/30",           // wrong separators
			"20261230",             // no separators
			"2026-12",              // truncated
			"2026-12-300",          // too long
			"2026-13-01",           // month 13
			"2026-00-01",           // month 0
			"2026-01-00",           // day 0
			"2026-02-29",           // 2026 is not leap
			"1900-02-29",           // 1900 is not leap
			"2026-04-31",           // april has 30 days
			"abcd-12-30",           // non-digit year
			"2026-1a-30",           // non-digit month
			"+026-12-30",           // sign is not part of the spelling
			"2026-12-3\u{FF10}",    // fullwidth digit
		]
		for text in rejected {
			#expect(CalendarDate(isoString: text) == nil, "\(text) should not parse")
		}
		#expect(CalendarDate(isoString: "2000-02-29") != nil)
		#expect(CalendarDate(isoString: "2024-02-29") != nil)
		#expect(CalendarDate(isoString: "1970-01-01") != nil)
	}

	// MARK: - ordering and identity

	@Test("dates order chronologically and compare equal across construction paths")
	func orderingAndEquality() throws {
		let epoch = CalendarDate.epoch
		let date = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let leapDay = try #require(CalendarDate(year: 2024, month: 2, day: 29))
		let march = try #require(CalendarDate(year: 2024, month: 3, day: 1))
		let nextDay = try #require(date.addingDays(1))

		#expect(epoch < date)
		#expect(leapDay < march)
		#expect(date < nextDay)
		#expect(!(date < date))
		#expect([date, epoch, march, leapDay].sorted() == [epoch, leapDay, march, date])
		#expect(Set([date, epoch, date]).count == 2)

		// one date has one identity, whichever door built it.
		let byParts = try #require(CalendarDate(year: 2026, month: 12, day: 30))
		let byISO = try #require(CalendarDate(isoString: "2026-12-30"))
		let byDays = try #require(CalendarDate(daysSinceEpoch: 20817))
		#expect(byParts == date)
		#expect(byISO == date)
		#expect(byDays == date)
		#expect(epoch != date)
		let shifted = try #require(date.addingDays(0))
		#expect(shifted.daysSinceEpoch == date.daysSinceEpoch)
	}

	// MARK: - foundation-free

	@Test("the CalendarDate source imports nothing and names no Foundation date type")
	func sourceIsFoundationFree() throws {
		// Tests/WebUITests/CalendarDateTests.swift -> repo root.
		let root = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
		let source = try String(
			contentsOf: root.appendingPathComponent("Sources/WebUIWire/CalendarDate.swift"),
			encoding: .utf8
		)
		for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
			let line = rawLine.trimmingCharacters(in: .whitespaces)
			if line.isEmpty || line.hasPrefix("//") { continue }
			let code = line.replacingOccurrences(of: "CalendarDate", with: "")
			#expect(!code.contains("Foundation"), "CalendarDate must stay Foundation-free: \(line)")
			#expect(!code.contains("import "), "CalendarDate must import no module: \(line)")
			#expect(!code.contains("Date"), "CalendarDate must not use Foundation's Date: \(line)")
		}
	}
}
