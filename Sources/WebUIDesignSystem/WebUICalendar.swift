import WebUI

// MARK: WebUI Calendar
/// a month grid calendar with selectable/today/event days.
public struct WebUICalendar: View {
    /// the header navigation a wired calendar dispatches to `onNavigate`.
    public enum CalendarNav: String, Sendable, Equatable, CaseIterable {
        case previous, next, today
    }
    public struct Day: Sendable {
        public let num: Int
        public let muted: Bool
        public let selected: Bool
        public let today: Bool
        public let inRange: Bool
        public let events: Int
        public init(_ num: Int, muted: Bool = false, selected: Bool = false, today: Bool = false,
                    inRange: Bool = false, events: Int = 0) {
            self.num = num; self.muted = muted; self.selected = selected; self.today = today
            self.inRange = inRange; self.events = events
        }
    }
    /// the wired day-selection callback; each day button hands `onSelectDay`
    /// its index in `days` and its ``Day``. nil leaves every day cell inert.
    public let onSelectDay: (@Sendable (Int, Day) async throws -> HandlerOutcome)?
    public let month: String
    public let weekdays: [String]
    public let days: [Day]
    /// stable component id — the routing anchor; also seeds the day ids.
    public let id: String?
    public let onChange: OutcomeHandler?
    /// whether the header renders the previous/next/today nav buttons.
    public let showNavigation: Bool
    /// the wired header navigation; each pressed button hands `onNavigate` its
    /// own ``CalendarNav`` case.
    public let onNavigate: (@Sendable (CalendarNav) async throws -> HandlerOutcome)?
    public init(month: String, weekdays: [String] = ["S", "M", "T", "W", "T", "F", "S"], days: [Day],
                id: String? = nil, onChange: OutcomeHandler? = nil,
                showNavigation: Bool = true,
                onNavigate: (@Sendable (CalendarNav) async throws -> HandlerOutcome)? = nil,
                onSelectDay: (@Sendable (Int, Day) async throws -> HandlerOutcome)? = nil) {
        self.month = month; self.weekdays = weekdays; self.days = days
        self.id = id; self.onChange = onChange
        self.showNavigation = showNavigation; self.onNavigate = onNavigate
        self.onSelectDay = onSelectDay
    }

    public var body: some View {
        let identity = DataIdentity(id, domain: "calendar")
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.calendar)]
        if let id {
            attributes += wiredControlAttributeList(id: id, event: .click, outcome: onChange)
        } else {
            attributes.append(.idToken(identity.token))
        }
        return Element(.div, attributes) {
            Element(.div, [.sheetClass(SheetClass.calendarHeader)]) {
                Element(.div, [.sheetClass(SheetClass.calendarMonth)]) { Text(month) }
                if showNavigation {
                    Element(.div, [.sheetClass(SheetClass.calendarNav)]) {
                        Element(.button, navAttributes(
                            base: [.aria([.label(RenderContext.currentStrings.previous)])],
                            slot: "previous", nav: .previous, identity: identity
                        )) { Text("‹") }
                        Element(.button, navAttributes(
                            base: [.aria([.label(RenderContext.currentStrings.next)])],
                            slot: "next", nav: .next, identity: identity
                        )) { Text("›") }
                        Element(.button, navAttributes(
                            base: [.sheetClass(SheetClass.calendarToday)],
                            slot: "today", nav: .today, identity: identity
                        )) {
                            Text(RenderContext.currentStrings.today)
                        }
                    }
                }
            }
            Element(.div, [.sheetClass(SheetClass.calendarGrid)]) {
                weekdays.map { weekday in Element(.div, [.sheetClass(SheetClass.calendarWeekday)]) { Text(weekday) } }
                days.enumerated().map { dayNode($0.element, index: $0.offset, identity: identity) }
            }
        }
    }

    /// one header nav button: the inert default attributes, plus its own
    /// routing pair (a child token of the calendar identity) when the calendar
    /// was given a navigate handler.
    private func navAttributes(
        base: [ElementAttribute],
        slot: StaticString,
        nav: CalendarNav,
        identity: DataIdentity
    ) -> [ElementAttribute] {
        guard let onNavigate else { return base }
        let token = identity.token.child("calendar.nav").child(slot)
        let outcome: OutcomeHandler = { _ in try await onNavigate(nav) }
        // a wired nav button is a plain button, never a submit: the whole grid
        // sits inside no form today, but a nav that submits one would reload
        // the page instead of dispatching.
        return [.type("button")] + base + wiredControlAttributeList(token: token, event: .click, outcome: outcome)
    }

    /// one day cell: the modifier classes in the order the sheet appends them,
    /// then the day's structural id, then the number and its event dots.
    private func dayNode(_ day: Day, index: Int, identity: DataIdentity) -> ViewNode {
        var classes = SheetClass.calendarDay.css
        if day.muted { classes += " " + SheetClass.calendarDayMuted.css }
        if day.selected { classes += " " + SheetClass.calendarDaySelected.css }
        if day.today { classes += " " + SheetClass.calendarDayToday.css }
        if day.inRange { classes += " " + SheetClass.calendarDayRange.css }
        if day.events > 0 { classes += " " + SheetClass.calendarDayEvent.css }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        attributes.append(.idToken(identity.token.child("calendar.day").child(index)))
        if let onSelectDay {
            let dayToken = identity.token.child("calendar.day").child(index)
            attributes.append(.type("button"))
            attributes.append(.aria([.pressed(day.selected ? .yes : .no)]))
            if day.today { attributes.append(.aria([.current(.date)])) }
            // every day — muted ones included — carries its own routing pair:
            // a tap on an adjacent-month cell jumps there and selects that day,
            // so no tap anywhere in the grid is dead.
            attributes += wiredControlAttributeList(
                token: dayToken,
                event: .click,
                outcome: { _ in try await onSelectDay(index, day) }
            )
        }
        return Element(.button, attributes) {
            Text(String(day.num))
            if day.events > 0 {
                Element(.span, [.sheetClass(SheetClass.calendarEvents)]) {
                    (0..<Swift.min(day.events, 3)).map { _ in
                        Element(.i, [.sheetClass(SheetClass.calendarEventDot)])
                    }
                }
            }
        }.viewNode
    }
}
