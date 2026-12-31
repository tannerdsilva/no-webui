import WebUI

// MARK: WebUI Gantt
/// a timeline gantt view with task bars.
///
/// a bar is placed one of two ways. the percent door —
/// `Bar(_:start:span:state:)` — takes `start` and `span` as percent-of-track
/// `Int`s in `0…100`, emitted as `margin-left:<start>%;width:<span>%`, so a
/// bar scales with the track width at every viewport; out-of-range values
/// clamp at emission.
///
/// the date-bearing door — `Bar(_:start:end:state:)` — takes `CalendarDate`s
/// that the view's ``range`` resolves to the same `margin-left`/`width`
/// percents: the bar clips to the range (`start` is 0%, `end` is 100%) and a
/// bar reaching past an edge stops at it. with no ``range`` a date-bearing
/// bar has no track to place on and reads 0% wide.
///
/// a ``today`` date draws the sheet's `.gantt__today` marker at its clamped
/// track percent and gives each dated bar its planned pace — how much of the
/// bar's own span the plan expects complete by that day.
public struct WebUIGantt: View {
    /// a closed span of calendar days the timeline covers: `start` is the
    /// track's 0% edge and `end` its 100% edge.
    public struct Range: Sendable, Hashable, Comparable, CustomStringConvertible {
        /// the range's 0% edge.
        public let start: CalendarDate
        /// the range's 100% edge.
        public let end: CalendarDate

        /// the range from `start` through `end`; a reversed pair normalizes
        /// so `start <= end` always holds.
        public init(start: CalendarDate, end: CalendarDate) {
            if start <= end { self.start = start; self.end = end }
            else { self.start = end; self.end = start }
        }

        /// whole days from `start` to `end`: the percent denominator (`0`
        /// when both ends name the same day).
        public var days: Int { start.days(to: end) }

        /// how many calendar days the range covers, counting both ends.
        public var dayCount: Int { days + 1 }

        /// the strict `YYYY-MM-DD/YYYY-MM-DD` spelling.
        public var isoString: String { start.isoString + "/" + end.isoString }

        /// the `start/end` spelling — the range's printable form.
        public var description: String { isoString }

        /// whether `date` lies inside the range, both ends included.
        public func contains(_ date: CalendarDate) -> Bool { date >= start && date <= end }

        /// `date` pulled to the nearer end when it falls outside the range.
        public func clamped(_ date: CalendarDate) -> CalendarDate {
            if date < start { return start }
            if date > end { return end }
            return date
        }

        /// `date`'s position along the range as an `Int` percent in `0...100`:
        /// `start` reads 0 and `end` reads 100, a date outside the range
        /// clamps to the nearer edge, and interior positions floor. a one-day
        /// range (`start == end`) has no width: a date before it reads 0 and
        /// a date on or after it reads 100.
        public func percent(of date: CalendarDate) -> Int {
            let total = days
            guard total > 0 else { return date >= end ? 100 : 0 }
            return (start.days(to: clamped(date)) * 100) / total
        }

        /// chronological order: earlier `start` first, then the earlier end.
        public static func < (lhs: Range, rhs: Range) -> Bool {
            lhs.start == rhs.start ? lhs.end < rhs.end : lhs.start < rhs.start
        }
    }

    public struct Bar: Sendable {
        public let label: String
        public let start: Int
        public let span: Int
        public let state: GanttBarState?
        /// the calendar span a date-bearing bar covers, or nil when the bar
        /// is placed by percent (`start`/`span`).
        public let dates: Range?

        /// the percent-of-track door: `start` and `span` are `Int` percents
        /// in `0…100`, clamped at emission.
        public init(_ label: String, start: Int, span: Int, state: GanttBarState? = nil) {
            self.label = label; self.start = start; self.span = span; self.state = state; self.dates = nil
        }

        /// the date-bearing door: the bar covers `start` through `end` and is
        /// resolved against the view's ``WebUIGantt/range`` at emission. the
        /// percent fields read `0`; ``dates`` carries the span, normalized so
        /// its start never follows its end.
        public init(_ label: String, start: CalendarDate, end: CalendarDate, state: GanttBarState? = nil) {
            self.label = label; self.start = 0; self.span = 0; self.state = state
            self.dates = Range(start: start, end: end)
        }

        /// the bar's `(start, span)` percent pair for `range`, each clamped to
        /// `0...100`.
        ///
        /// a percent bar returns its own clamped fields. a date-bearing bar
        /// maps both ends through ``Range/percent(of:)``, clipping it to the
        /// range: a bar reaching past an edge stops at it, and one that
        /// overlaps nothing collapses to the edge it sits beyond. with no
        /// `range` a date-bearing bar has no track to place on and reads
        /// `(0, 0)`.
        public func percents(in range: Range?) -> (start: Int, span: Int) {
            let leading = min(100, max(0, start))
            let width = min(100, max(0, span))
            guard let dates else { return (leading, width) }
            guard let range else { return (0, 0) }
            guard range.days > 0 else {
                // a one-day track: a bar touching that day fills the track.
                let touches = dates.start <= range.end && dates.end >= range.start
                return touches ? (0, 100) : (0, 0)
            }
            let from = min(100, max(0, range.percent(of: dates.start)))
            let to = min(100, max(0, range.percent(of: dates.end)))
            return (from, max(0, to - from))
        }

        /// how much of this dated bar's own span the plan expects complete by
        /// `today`, as an `Int` percent in `0...100`: `0` before the bar
        /// starts, `100` once it ends, and the floored elapsed fraction in
        /// between. nil for a percent bar, which carries no dates. a one-day
        /// bar reads `0` before its day and `100` on or after it.
        public func plannedPace(on today: CalendarDate) -> Int? {
            guard let dates else { return nil }
            let total = dates.days
            guard total > 0 else { return today >= dates.end ? 100 : 0 }
            let elapsed = dates.start.days(to: today)
            if elapsed <= 0 { return 0 }
            if elapsed >= total { return 100 }
            return (elapsed * 100) / total
        }
    }

    public struct Row: Sendable { public let label: String; public let bars: [Bar]
        public init(_ label: String, bars: [Bar]) { self.label = label; self.bars = bars } }

    public let rows: [Row]
    /// the calendar span dated bars resolve against, or nil when every bar is
    /// placed by percent.
    public let range: Range?
    /// today's date: draws the sheet's `.gantt__today` marker at its clamped
    /// track percent and anchors ``plannedPace(of:)``.
    public let today: CalendarDate?

    public init(rows: [Row], range: Range? = nil, today: CalendarDate? = nil) {
        self.rows = rows; self.range = range; self.today = today
    }

    /// ``today``'s track percent in ``range``, clamped to `0...100`, or nil
    /// when either is absent — the planned pace of the whole timeline and the
    /// spot the today marker draws at.
    public var todayPercent: Int? {
        guard let range, let today else { return nil }
        return range.percent(of: today)
    }

    /// the planned pace of `bar` as of ``today``: how much of the bar's own
    /// span has elapsed, clamped to `0...100`, or nil when this view carries
    /// no ``today`` or the bar is percent-placed.
    public func plannedPace(of bar: Bar) -> Int? {
        guard let today else { return nil }
        return bar.plannedPace(on: today)
    }

    /// this component's own token for a shared bar state — the sheet ships these
    /// three fragments; `nil` is the unstyled bar the 1.x empty default rendered.
    private static func classFor(_ state: GanttBarState) -> SheetClass {
        switch state {
            case .active: return .ganttBarActive
            case .done: return .ganttBarDone
            case .warn: return .ganttBarWarn
        }
    }

    /// one inline `style` attribute in the compact `prop:value` form the
    /// percent bars have always emitted. keeping the `.custom(name: "style")`
    /// door to this single site holds the legacy-surface census at its one
    /// allowance for this file.
    private static func inlineStyle(_ value: String) -> ElementAttribute {
        .custom(name: "style", value: value)
    }

    public var body: some View {
        let todayPercent = self.todayPercent
        let range = self.range
        return Element(.div, [.sheetClass(SheetClass.gantt)]) {
            Element(.div, [.sheetClass(SheetClass.ganttHeader)]) {
                Element(.div, [.sheetClass(SheetClass.ganttLabelCol)]) {
                    Text(RenderContext.currentStrings.tasks)
                }
                Element(.div, [.sheetClass(SheetClass.ganttWeek)])
            }
            rows.map { row in
                Element(.div, [.sheetClass(SheetClass.ganttRow)]) {
                    Element(.div, [.sheetClass(SheetClass.ganttLabelCol), .sheetClass(SheetClass.ganttLabel)]) { Text(row.label) }
                    Element(.div, [.sheetClass(SheetClass.ganttTrack)]) {
                        row.bars.map { bar in
                            let stateClass = bar.state.map { Self.classFor($0).css } ?? ""
                            let placement = bar.percents(in: range)
                            return Element(.div, [
                                .class(ClassName(SheetClass.ganttBar.css + " " + stateClass)),
                                Self.inlineStyle("margin-left:\(placement.start)%;width:\(placement.span)%"),
                            ]) {
                                Element(.span, [.sheetClass(SheetClass.ganttBarLabel)]) { Text(bar.label) }
                            }
                        }
                        if let todayPercent {
                            Element(.div, [
                                .sheetClass(SheetClass.ganttToday),
                                .aria([.hidden(.yes)]),
                                Self.inlineStyle("left:\(todayPercent)%"),
                            ])
                        }
                    }
                }
            }
        }
    }
}
