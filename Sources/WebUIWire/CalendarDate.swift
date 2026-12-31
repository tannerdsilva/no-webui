// MARK: - CalendarDate
//
// the wire leaf's proleptic-gregorian civil date: whole years/months/days
// anchored to `daysSinceEpoch` (1970-01-01 = 0), with integer-only
// days-from-civil / civil-from-days arithmetic (howard hinnant's pair) and a
// strict `YYYY-MM-DD` iso spelling.
//
// this file is Foundation-free and embedded-clean on purpose: it is part of
// the wire leaf, so a wasm island and the server derive the same date from the
// same integers — no Foundation import, no platform date type, no locale, no
// time zone.
//
// the representable band is years 0000 through 9999: every date in the band
// spells as a ten-character `YYYY-MM-DD` and parses back unchanged, and the day
// counts (±2.9 million) stay far inside a 32-bit `Int`, which is what a wasm32
// target ships.

// MARK: - CalendarDate

/// a proleptic-gregorian calendar date, stored as its day count since the unix
/// epoch and viewed through its civil parts, weekday and iso spelling.
///
/// the stored value is `daysSinceEpoch` — one integer — so equality, hashing
/// and ordering are the day count's own, and every constructor converges on it:
/// `CalendarDate(year:month:day:)`, `CalendarDate(isoString:)` and
/// `CalendarDate(daysSinceEpoch:)` agree on one date's identity.
public struct CalendarDate: Sendable, Hashable, Comparable, CustomStringConvertible {

	/// the smallest year a ``CalendarDate`` can hold.
	public static let minimumYear = 0

	/// the largest year a ``CalendarDate`` can hold.
	public static let maximumYear = 9999

	/// whole days since 1970-01-01 (the unix epoch is day zero).
	///
	/// this is the stored value: the civil properties, the weekday and the iso
	/// spelling all derive from it, so a date is exactly one integer wide.
	public let daysSinceEpoch: Int

	/// the unix epoch, 1970-01-01 — a thursday (``weekday`` 4).
	public static let epoch = CalendarDate(uncheckedDays: 0)

	/// the lowest day count the band admits (0000-01-01).
	private static let minimumDay = CalendarDate.daysFromCivil(CalendarDate.minimumYear, 1, 1)

	/// the highest day count the band admits (9999-12-31).
	private static let maximumDay = CalendarDate.daysFromCivil(CalendarDate.maximumYear, 12, 31)

	// MARK: - construction

	/// a date from its gregorian parts, or nil when the parts name no day.
	///
	/// rejects a year outside ``minimumYear``...``maximumYear``, a month outside
	/// 1...12, and a day outside the month's own length: `2025-02-29` and
	/// `1900-02-29` are nil, `2000-02-29` and `2024-02-29` are not.
	public init?(year: Int, month: Int, day: Int) {
		guard year >= Self.minimumYear, year <= Self.maximumYear else { return nil }
		guard month >= 1, month <= 12 else { return nil }
		let limit = Self.daysInMonth(month, year: year)
		guard day >= 1, day <= limit else { return nil }
		self.init(uncheckedDays: Self.daysFromCivil(year, month, day))
	}

	/// a date from whole days since 1970-01-01, or nil when the day count lands
	/// outside the supported year band.
	public init?(daysSinceEpoch days: Int) {
		guard days >= Self.minimumDay, days <= Self.maximumDay else { return nil }
		self.init(uncheckedDays: days)
	}

	/// a date from a strict `YYYY-MM-DD` iso spelling, or nil for anything else.
	///
	/// exactly ten ascii scalars: four digits, `-`, two digits, `-`, two digits.
	/// a timestamp, an unpadded field, surrounding whitespace or a non-ascii
	/// digit is rejected rather than coerced, and the parts still pass through
	/// ``init(year:month:day:)`` so `2026-02-29` is nil.
	public init?(isoString text: String) {
		let bytes = Array(text.utf8)
		guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
		guard let year = Self.asciiNumber(bytes, at: 0, length: 4),
			let month = Self.asciiNumber(bytes, at: 5, length: 2),
			let day = Self.asciiNumber(bytes, at: 8, length: 2) else { return nil }
		self.init(year: year, month: month, day: day)
	}

	/// the stored-value door: the caller guarantees a day count inside the band,
	/// so the civil math cannot leave its safe range.
	private init(uncheckedDays days: Int) {
		self.daysSinceEpoch = days
	}

	// MARK: - civil view

	/// the proleptic-gregorian year.
	public var year: Int { civil.year }

	/// the month, 1...12.
	public var month: Int { civil.month }

	/// the day of the month, starting at 1.
	public var day: Int { civil.day }

	/// the civil parts of the stored day count.
	private var civil: (year: Int, month: Int, day: Int) {
		Self.civilFromDays(daysSinceEpoch)
	}

	/// the day of the week, `0` = sunday through `6` = saturday.
	///
	/// 1970-01-01 was a thursday (4), so a day count's weekday is
	/// `(days + 4) mod 7`; the `+ 11` before the modulo keeps a negative day
	/// count non-negative too (`-1` → wednesday, 3).
	public var weekday: Int {
		((daysSinceEpoch % 7) + 11) % 7
	}

	// MARK: - calendar rules

	/// whether `year` is a gregorian leap year: divisible by 4, except centuries
	/// not divisible by 400 — 2000 and 2024 are, 1900 and 2025 are not.
	public static func isLeapYear(_ year: Int) -> Bool {
		year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
	}

	/// how many days the month has in the given gregorian year, or 0 when the
	/// month is not 1...12.
	public static func daysInMonth(_ month: Int, year: Int) -> Int {
		switch month {
			case 1, 3, 5, 7, 8, 10, 12: return 31
			case 4, 6, 9, 11: return 30
			case 2: return isLeapYear(year) ? 29 : 28
			default: return 0
		}
	}

	// MARK: - day arithmetic

	/// the signed whole days from this date to `other` (negative when `other` is
	/// earlier, zero when the dates are the same).
	public func days(to other: CalendarDate) -> Int {
		other.daysSinceEpoch - daysSinceEpoch
	}

	/// this date moved by `days` days, or nil when the result leaves the
	/// supported year band or the addition would overflow.
	public func addingDays(_ days: Int) -> CalendarDate? {
		let (sum, overflow) = daysSinceEpoch.addingReportingOverflow(days)
		guard !overflow else { return nil }
		return CalendarDate(daysSinceEpoch: sum)
	}

	// MARK: - iso spelling

	/// the date as a strict `YYYY-MM-DD` iso string: a four-digit zero-padded
	/// year, a two-digit month and a two-digit day, ascii only.
	public var isoString: String {
		let parts = civil
		return Self.four(parts.year) + "-" + Self.two(parts.month) + "-" + Self.two(parts.day)
	}

	/// the iso spelling — a date's printable form.
	public var description: String { isoString }

	/// chronological order: earlier day count first.
	public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
		lhs.daysSinceEpoch < rhs.daysSinceEpoch
	}

	// MARK: - helpers

	/// `length` ascii decimal digits read from `bytes` at `start`, or nil when
	/// any byte in the span is not `0`...`9`.
	private static func asciiNumber(_ bytes: [UInt8], at start: Int, length: Int) -> Int? {
		var value = 0
		for offset in 0..<length {
			let byte = bytes[start + offset]
			guard byte >= 48, byte <= 57 else { return nil }
			value = value * 10 + Int(byte - 48)
		}
		return value
	}

	/// a two-digit field: `0`-padded below ten.
	private static func two(_ value: Int) -> String {
		value < 10 ? "0" + String(value) : String(value)
	}

	/// a four-digit year field: `0`-padded below a thousand.
	private static func four(_ value: Int) -> String {
		var text = String(value)
		while text.count < 4 { text = "0" + text }
		return text
	}

	// MARK: - civil math

	/// civil (year, month, day) → whole days since 1970-01-01.
	///
	/// howard hinnant's `days_from_civil`: exact for the proleptic gregorian
	/// calendar, with the era floored (not truncated toward zero) so years
	/// before the epoch land on the right side of zero.
	private static func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int {
		let shiftedYear = month <= 2 ? year - 1 : year
		let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
		let yearOfEra = shiftedYear - era * 400
		let monthPrime = month > 2 ? month - 3 : month + 9
		let dayOfYear = (153 * monthPrime + 2) / 5 + day - 1
		let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
		return era * 146_097 + dayOfEra - 719_468
	}

	/// whole days since 1970-01-01 → civil (year, month, day).
	///
	/// howard hinnant's `civil_from_days`, the inverse of
	/// ``daysFromCivil(_:_:_:)``; the stored day count is always inside the
	/// supported band, so the intermediate values stay inside a 32-bit `Int`.
	private static func civilFromDays(_ days: Int) -> (year: Int, month: Int, day: Int) {
		let shifted = days + 719_468
		let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
		let dayOfEra = shifted - era * 146_097
		let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
		let year = yearOfEra + era * 400
		let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
		let monthPrime = (5 * dayOfYear + 2) / 153
		let day = dayOfYear - (153 * monthPrime + 2) / 5 + 1
		let month = monthPrime < 10 ? monthPrime + 3 : monthPrime - 9
		return (month <= 2 ? year + 1 : year, month, day)
	}
}
