import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// one pinned-bytes assertion per F4c component: the markup the arena body now
// produces must equal the markup the raw-HTML renderer produced at 15550a1.

private let handler: EventHandler = { _ in [] }

/// the structural token a wave-3 component mints for one indexed child slot:
/// the root's 8-byte identity folded with the slot label and the loop index.
private func childToken(_ root: String, _ slot: StaticString, _ index: Int) -> String {
    MintedDOMTarget(root).token.child(slot).child(index).domID
}

/// the sheet's own identity — `WebUIDataSheet` takes no caller id, so the token
/// is folded from the domain its declaration names.
private let sheetRoot = IDToken.root.child("data-sheet").domID

/// one preview cell's structural id, in the sheet's own spelling.
private func sheetCell(_ row: Int, _ column: Int) -> String {
    IDToken.root.child("data-sheet").child("sheet.cell").child(row).child(column).domID
}

/// the board's `cards` input is minted by a declaration-site `ElementID` inside
/// `WebUIKanban.body`, so its 8-byte identity is the call site's: the pin names
/// the minted spelling, and moving that declaration re-mints it.
private let cardsInput = "i-2soa9eem"

/// the month grid: nav buttons, the weekday row, the day modifier ladder and the routed day ids
@Test("WebUICalendar keeps its pinned bytes")
func calendarBytes() {
    let html = WebUICalendar(month: "December & <2026>", days: [.init(1, muted: true), .init(2, selected: true, today: true, inRange: true, events: 2), .init(3, events: 5), .init(4)], id: "cal", onChange: handler).markup.html
    #expect(html == "<div class=\"calendar\" data-component-id=\"cal\" data-event=\"click\"><div class=\"calendar__header\"><div class=\"calendar__month\">December &amp; &lt;2026&gt;</div><div class=\"calendar__nav\"><button aria-label=\"Previous\">‹</button><button aria-label=\"Next\">›</button><button class=\"calendar__today\">Today</button></div></div><div class=\"calendar__grid\"><div class=\"calendar__weekday\">S</div><div class=\"calendar__weekday\">M</div><div class=\"calendar__weekday\">T</div><div class=\"calendar__weekday\">W</div><div class=\"calendar__weekday\">T</div><div class=\"calendar__weekday\">F</div><div class=\"calendar__weekday\">S</div><button class=\"calendar__day calendar__day--muted\" id=\"\(childToken("cal", "calendar.day", 0))\">1</button><button class=\"calendar__day calendar__day--selected calendar__day--today calendar__day--range calendar__day--event\" id=\"\(childToken("cal", "calendar.day", 1))\">2<span class=\"calendar__events\"><i class=\"calendar__event-dot\"></i><i class=\"calendar__event-dot\"></i></span></button><button class=\"calendar__day calendar__day--event\" id=\"\(childToken("cal", "calendar.day", 2))\">3<span class=\"calendar__events\"><i class=\"calendar__event-dot\"></i><i class=\"calendar__event-dot\"></i><i class=\"calendar__event-dot\"></i></span></button><button class=\"calendar__day\" id=\"\(childToken("cal", "calendar.day", 3))\">4</button></div></div>")
}

/// the deprecated forwarder, through the promoted DatePicker
@Test("WebUIDatePicker keeps its pinned bytes")
func datePickerBytes() {
    let html = WebUIDatePicker(month: "Jan", days: [.init(1, muted: true, disabled: true, selected: true, today: true, rangeStart: true, rangeEnd: true, inRange: true)], id: "dp", onChange: handler).markup.html
    #expect(html == "<div class=\"date-picker\" data-component-id=\"dp\" data-event=\"click\"><div class=\"date-picker__header\"><button class=\"date-picker__nav\" aria-label=\"Previous\">‹</button><div class=\"date-picker__month\">Jan</div><button class=\"date-picker__nav\" aria-label=\"Next\">›</button></div><div class=\"date-picker__grid\"><div class=\"date-picker__weekday\">S</div><div class=\"date-picker__weekday\">M</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">W</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">F</div><div class=\"date-picker__weekday\">S</div><button class=\"date-picker__day date-picker__day--muted date-picker__day--disabled date-picker__day--selected date-picker__day--today date-picker__day--range-start date-picker__day--range-end date-picker__day--in-range\" id=\"dp-day-0\" disabled>1</button></div></div>")
}

/// the search row and the selected/unselected entries
@Test("WebUITimeZonePicker keeps its pinned bytes")
func timeZonePickerBytes() {
    let html = WebUITimeZonePicker(entries: [.init("Oslo", offset: "+01:00", selected: true), .init("Lima", offset: "-05:00")], id: "tz", onSelect: handler).markup.html
    #expect(html == "<div class=\"tz-picker\" data-component-id=\"tz\" data-event=\"click\"><div class=\"tz-picker__search\"><input type=\"search\" placeholder=\"Find a timezone…\"></div><div class=\"tz-picker__list\"><div class=\"tz tz--selected\" id=\"\(childToken("tz", "time-zone-picker.entry", 0))\"><span class=\"tz__city\">Oslo</span><span class=\"tz__offset\">+01:00</span></div><div class=\"tz\" id=\"\(childToken("tz", "time-zone-picker.entry", 1))\"><span class=\"tz__city\">Lima</span><span class=\"tz__offset\">-05:00</span></div></div></div>")
}

/// the flag/name/code/offset row
@Test("WebUICountryPicker keeps its pinned bytes")
func countryPickerBytes() {
    let html = WebUICountryPicker(entries: [.init(flag: "🇳🇴", name: "Norway", code: "NO", offset: "+01:00")], id: "cp", onSelect: handler).markup.html
    #expect(html == "<div class=\"country-picker\" data-component-id=\"cp\" data-event=\"click\"><div class=\"country-picker__search\"><input type=\"search\" placeholder=\"Search countries…\"></div><div class=\"country-picker__list\"><div class=\"country-picker__row\" id=\"\(childToken("cp", "country-picker.row", 0))\"><span class=\"country-picker__flag\">🇳🇴</span><span class=\"country-picker__name\">Norway</span><span class=\"country-picker__code\">NO</span><span class=\"country-picker__offset\">+01:00</span></div></div></div>")
}

/// the bar ladder, the unstyled bar's trailing space and the inline margin/width style
@Test("WebUIGantt keeps its pinned bytes")
func ganttBytes() {
    let html = WebUIGantt(rows: [.init("Row & one", bars: [.init("A", start: 0, span: 3), .init("B", start: 2, span: 4, state: .active), .init("C", start: 1, span: 1, state: .done), .init("D", start: 5, span: 2, state: .warn)]), .init("Empty", bars: [])]).markup.html
    #expect(html == "<div class=\"gantt\"><div class=\"gantt__header\"><div class=\"gantt__label-col\">Tasks</div><div class=\"gantt__week\"></div></div><div class=\"gantt__row\"><div class=\"gantt__label-col gantt__label\">Row &amp; one</div><div class=\"gantt__track\"><div class=\"gantt__bar \" style=\"margin-left:0%;width:3px\"><span class=\"gantt__bar-label\">A</span></div><div class=\"gantt__bar gantt__bar--active\" style=\"margin-left:20%;width:4px\"><span class=\"gantt__bar-label\">B</span></div><div class=\"gantt__bar gantt__bar--done\" style=\"margin-left:10%;width:1px\"><span class=\"gantt__bar-label\">C</span></div><div class=\"gantt__bar gantt__bar--warn\" style=\"margin-left:50%;width:2px\"><span class=\"gantt__bar-label\">D</span></div></div></div><div class=\"gantt__row\"><div class=\"gantt__label-col gantt__label\">Empty</div><div class=\"gantt__track\"></div></div></div>")
}

/// data-reorder, the column/body/card ids, the drag trio and the two hidden inputs
@Test("WebUIKanban keeps its pinned bytes")
func kanbanBytes() {
    let html = WebUIKanban(columns: [.init("Todo", cards: [.init("C")])], id: "board", reorderInputID: "ord").markup.html
    #expect(html == "<div class=\"kanban\" id=\"board\" data-reorder=\"ord\"><div class=\"kanban__column\" id=\"\(childToken("board", "kanban.column", 0))\"><div class=\"kanban__header\">Todo<span class=\"kanban__count\">1</span></div><div class=\"kanban__body\" id=\"\(childToken("board", "kanban.body", 0))\" data-drag-source=\"\(DragGroupName("board").groupName)\" data-drop-target=\"\(DragGroupName("board").groupName)\" data-drop-input=\"\(cardsInput)\"><div class=\"kanban__card\" id=\"\(MintedDOMTarget("board").token.child("kanban.card").child(0).child(0).domID)\" draggable=\"true\">C</div></div></div></div><input id=\"ord\" type=\"hidden\" name=\"order\" value=\"\"><input id=\"\(cardsInput)\" type=\"hidden\" name=\"cards\" value=\"\">")
}

/// the formula bar, the row/column heads and the evaluated cell ladder
@Test("WebUIDataSheet keeps its pinned bytes")
func dataSheetBytes() {
    let html = WebUIDataSheet(cells: [.init("A1", "1", num: true), .init("B2", "=A1+1"), .init("C3", "hello", selected: true), .init("Z9", "9", num: true)]).markup.html
    #expect(html == "<div class=\"sheet\" id=\"\(sheetRoot)\"><div class=\"sheet__formula\"><span class=\"sheet__cellref\">C3</span><span class=\"sheet__fx\">fx</span><span class=\"sheet__formula-input\">hello</span></div><div class=\"sheet__grid\"><span class=\"sheet__corner\"></span><span class=\"sheet__colhead\">A</span><span class=\"sheet__colhead\">B</span><span class=\"sheet__colhead\">C</span><span class=\"sheet__colhead\">D</span><span class=\"sheet__rowhead\">1</span><div class=\"sheet__cell sheet__cell--num\" id=\"\(sheetCell(0, 0))\" data-ref=\"A1\">1</div><div class=\"sheet__cell\" id=\"\(sheetCell(0, 1))\" data-ref=\"B1\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(0, 2))\" data-ref=\"C1\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(0, 3))\" data-ref=\"D1\"></div><span class=\"sheet__rowhead\">2</span><div class=\"sheet__cell\" id=\"\(sheetCell(1, 0))\" data-ref=\"A2\"></div><div class=\"sheet__cell sheet__cell--num sheet__cell--formula\" id=\"\(sheetCell(1, 1))\" data-ref=\"B2\">2</div><div class=\"sheet__cell\" id=\"\(sheetCell(1, 2))\" data-ref=\"C2\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(1, 3))\" data-ref=\"D2\"></div><span class=\"sheet__rowhead\">3</span><div class=\"sheet__cell\" id=\"\(sheetCell(2, 0))\" data-ref=\"A3\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(2, 1))\" data-ref=\"B3\"></div><div class=\"sheet__cell sheet__cell--selected\" id=\"\(sheetCell(2, 2))\" data-ref=\"C3\">hello</div><div class=\"sheet__cell\" id=\"\(sheetCell(2, 3))\" data-ref=\"D3\"></div><span class=\"sheet__rowhead\">4</span><div class=\"sheet__cell\" id=\"\(sheetCell(3, 0))\" data-ref=\"A4\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(3, 1))\" data-ref=\"B4\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(3, 2))\" data-ref=\"C4\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(3, 3))\" data-ref=\"D4\"></div><span class=\"sheet__rowhead\">5</span><div class=\"sheet__cell\" id=\"\(sheetCell(4, 0))\" data-ref=\"A5\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(4, 1))\" data-ref=\"B5\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(4, 2))\" data-ref=\"C5\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(4, 3))\" data-ref=\"D5\"></div><span class=\"sheet__rowhead\">6</span><div class=\"sheet__cell\" id=\"\(sheetCell(5, 0))\" data-ref=\"A6\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(5, 1))\" data-ref=\"B6\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(5, 2))\" data-ref=\"C6\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(5, 3))\" data-ref=\"D6\"></div><span class=\"sheet__rowhead\">7</span><div class=\"sheet__cell\" id=\"\(sheetCell(6, 0))\" data-ref=\"A7\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(6, 1))\" data-ref=\"B7\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(6, 2))\" data-ref=\"C7\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(6, 3))\" data-ref=\"D7\"></div><span class=\"sheet__rowhead\">8</span><div class=\"sheet__cell\" id=\"\(sheetCell(7, 0))\" data-ref=\"A8\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(7, 1))\" data-ref=\"B8\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(7, 2))\" data-ref=\"C8\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(7, 3))\" data-ref=\"D8\"></div><span class=\"sheet__rowhead\">9</span><div class=\"sheet__cell\" id=\"\(sheetCell(8, 0))\" data-ref=\"A9\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(8, 1))\" data-ref=\"B9\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(8, 2))\" data-ref=\"C9\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(8, 3))\" data-ref=\"D9\"></div><span class=\"sheet__rowhead\">10</span><div class=\"sheet__cell\" id=\"\(sheetCell(9, 0))\" data-ref=\"A10\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(9, 1))\" data-ref=\"B10\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(9, 2))\" data-ref=\"C10\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(9, 3))\" data-ref=\"D10\"></div><span class=\"sheet__rowhead\">11</span><div class=\"sheet__cell\" id=\"\(sheetCell(10, 0))\" data-ref=\"A11\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(10, 1))\" data-ref=\"B11\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(10, 2))\" data-ref=\"C11\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(10, 3))\" data-ref=\"D11\"></div><span class=\"sheet__rowhead\">12</span><div class=\"sheet__cell\" id=\"\(sheetCell(11, 0))\" data-ref=\"A12\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(11, 1))\" data-ref=\"B12\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(11, 2))\" data-ref=\"C12\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(11, 3))\" data-ref=\"D12\"></div><span class=\"sheet__rowhead\">13</span><div class=\"sheet__cell\" id=\"\(sheetCell(12, 0))\" data-ref=\"A13\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(12, 1))\" data-ref=\"B13\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(12, 2))\" data-ref=\"C13\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(12, 3))\" data-ref=\"D13\"></div><span class=\"sheet__rowhead\">14</span><div class=\"sheet__cell\" id=\"\(sheetCell(13, 0))\" data-ref=\"A14\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(13, 1))\" data-ref=\"B14\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(13, 2))\" data-ref=\"C14\"></div><div class=\"sheet__cell\" id=\"\(sheetCell(13, 3))\" data-ref=\"D14\"></div></div></div>")
}

/// the recursive node/row/children tree
@Test("WebUIJsonTree keeps its pinned bytes")
func jsonTreeBytes() {
    let html = WebUIJsonTree(nodes: [.init("root", value: "", open: true, children: [.init("s", value: "text & more", type: .string), .init("n", value: "1.5", type: .number), .init("b", value: "true", type: .boolean), .init("z", value: "null", type: .null), .init("obj", value: "", open: false, children: [.init("inner", value: "v")])]), .init("leaf", value: "x")]).markup.html
    #expect(html == "<div class=\"json-tree\"><div class=\"json-tree__node json-tree__node--open\"><div class=\"json-tree__row\"><span class=\"json-tree__toggle\"></span><span class=\"json-tree__key\">root</span><span class=\"json-tree__punct\">: </span></div><div class=\"json-tree__children\"><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">s</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__str\">text &amp; more</span></div></div><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">n</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__num\">1.5</span></div></div><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">b</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__bool\">true</span></div></div><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">z</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__null\">null</span></div></div><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__toggle\"></span><span class=\"json-tree__key\">obj</span><span class=\"json-tree__punct\">: </span></div><div class=\"json-tree__children\"><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">inner</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__str\">v</span></div></div></div></div></div></div><div class=\"json-tree__node\"><div class=\"json-tree__row\"><span class=\"json-tree__key\">leaf</span><span class=\"json-tree__punct\">: </span><span class=\"json-tree__str\">x</span></div></div></div>")
}

/// the header stats and all four line kinds
@Test("WebUIDiff keeps its pinned bytes")
func diffBytes() {
    let html = WebUIDiff(file: "a<b>.swift", stats: "+1 −2", lines: [.init(.context, num: 1, text: "ctx"), .init(.added, num: 2, text: "add &"), .init(.removed, num: 3, text: "del"), .init(.header, num: 4, text: "@@")]).markup.html
    #expect(html == "<div class=\"diff\"><div class=\"diff__header\"><span class=\"diff__file\">a&lt;b&gt;.swift</span><span class=\"diff__stats\">+1 −2</span></div><div class=\"diff__line diff__line--ctx\"><span class=\"diff__lineno\">1</span><span class=\"diff__content\">ctx</span></div><div class=\"diff__line diff__line--add\"><span class=\"diff__lineno\">2</span><span class=\"diff__content\">add &amp;</span></div><div class=\"diff__line diff__line--del\"><span class=\"diff__lineno\">3</span><span class=\"diff__content\">del</span></div><div class=\"diff__line diff__line--hunk\"><span class=\"diff__lineno\">4</span><span class=\"diff__content\">@@</span></div></div>")
}

/// the title bar dots and all four line kinds plus the prompt row
@Test("WebUITerminal keeps its pinned bytes")
func terminalBytes() {
    let html = WebUITerminal(title: "sh & co", lines: [.init(.plain, text: "p"), .init(.ok, text: "ok"), .init(.warn, text: "warn"), .init(.error, text: "err")]).markup.html
    #expect(html == "<div class=\"terminal\"><div class=\"terminal__bar\"><span class=\"terminal__dot terminal__dot--r\"></span><span class=\"terminal__dot terminal__dot--y\"></span><span class=\"terminal__dot terminal__dot--g\"></span><span class=\"terminal__title\">sh &amp; co</span></div><div class=\"terminal__body\"><div class=\"terminal__line\">p</div><div class=\"terminal__line terminal__line--ok\">ok</div><div class=\"terminal__line terminal__line--warn\">warn</div><div class=\"terminal__line terminal__line--err\">err</div><div class=\"terminal__line\"><span class=\"terminal__prompt\">$ </span><span class=\"terminal__cmd\"></span></div></div></div>")
}

/// the language bar, the copy button's aria label and the escaped code
@Test("WebUICodeBlock keeps its pinned bytes")
func codeBlockBytes() {
    let html = WebUICodeBlock("let x = \"a & b\"", language: "swift").markup.html
    #expect(html == "<div class=\"codeblock\"><div class=\"codeblock__bar\"><span class=\"codeblock__lang\">swift</span><button class=\"code__copy\" aria-label=\"Copy\">copy</button></div><pre class=\"codeblock__code\"><code>let x = &quot;a &amp; b&quot;</code></pre></div>")
}

/// the accent modifier and the optional meta
@Test("WebUIMasonry keeps its pinned bytes")
func masonryBytes() {
    let html = WebUIMasonry(items: [.init("T & 1", meta: "m", accent: true), .init("T2")]).markup.html
    #expect(html == "<div class=\"masonry\"><div class=\"masonry__item masonry__item--accent\"><div class=\"masonry__title\">T &amp; 1</div><div class=\"masonry__meta\">m</div></div><div class=\"masonry__item\"><div class=\"masonry__title\">T2</div></div></div>")
}

/// the range input's attribute order, aria-valuenow and the fixed-point fill
@Test("WebUISlider keeps its pinned bytes")
func sliderBytes() {
    let html = WebUISlider(37.5, min: 0, max: 100, size: .lg, vertical: true, showLabels: true, minLabel: "lo", maxLabel: "hi", id: "sl", onChange: handler).markup.html
    #expect(html == "<div class=\"slider slider--lg slider--vertical\"><input type=\"range\" class=\"slider__input\" id=\"sl-input\" min=\"0.0\" max=\"100.0\" value=\"37.5\" aria-valuenow=\"37.5\" data-component-id=\"sl-input\" data-event=\"input\"><div class=\"slider__track\"><div class=\"slider__fill\" style=\"width:100.00%\"></div><span class=\"slider__thumb\" style=\"left:100.00%\"></span></div><div class=\"slider__ticks\"><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span><span class=\"slider__tick\"></span></div><div class=\"slider__labels\"><span>lo</span><span>hi</span></div></div>")
}

/// the deprecated forwarder, through the promoted Toggle
@Test("WebUIToggle keeps its pinned bytes")
func toggleBytes() {
    let html = WebUIToggle("L & <x>", checked: true, size: .lg, labelLeft: true, loading: true, disabled: true, id: "tg", onChange: handler).markup.html
    #expect(html == "<label class=\"toggle toggle--lg toggle--label-left toggle--loading toggle--disabled\"><span class=\"toggle__label\">L &amp; &lt;x&gt;</span><input type=\"checkbox\" class=\"toggle__input\" id=\"tg-input\" checked disabled data-component-id=\"tg-input\" data-event=\"change\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span></label>")
}

/// the deprecated forwarder, through the promoted Stepper
@Test("WebUIStepper keeps its pinned bytes")
func stepperBytes() {
    let html = WebUIStepper(4, size: .sm, id: "st", onChange: handler).markup.html
    #expect(html == "<div class=\"stepper stepper--sm\" data-component-id=\"st\" data-event=\"click\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" id=\"st-dec\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">4</span><button class=\"stepper__btn\" id=\"st-inc\" aria-label=\"Increase\">+</button></div>")
}

/// the 1.x renderer spelled `value="1""` — a stray quote after every value,
/// which is not valid html and not representable through a typed attribute.
/// the conversion fixes it; every other byte is unchanged (attribute order,
/// classes, ids, aria and the wired pair).
@Test("WebUIOtp keeps its pinned bytes")
func otpBytes() {
    let html = WebUIOTP(length: 4, value: [1, 2], size: .lg, error: true, id: "otp", onChange: handler).markup.html
    #expect(html == "<div class=\"otp otp--lg otp--error\" aria-label=\"One-time code\"><input class=\"otp__cell otp__cell--filled\" id=\"otp-cell-0\" type=\"text\" inputmode=\"numeric\" maxlength=\"1\" value=\"1\" aria-label=\"Digit 1\" data-component-id=\"otp-cell-0\" data-event=\"input\"><input class=\"otp__cell otp__cell--filled\" id=\"otp-cell-1\" type=\"text\" inputmode=\"numeric\" maxlength=\"1\" value=\"2\" aria-label=\"Digit 2\" data-component-id=\"otp-cell-1\" data-event=\"input\"><input class=\"otp__cell otp__cell--active\" id=\"otp-cell-2\" type=\"text\" inputmode=\"numeric\" maxlength=\"1\" value=\"\" aria-label=\"Digit 3\" data-component-id=\"otp-cell-2\" data-event=\"input\"><input class=\"otp__cell\" id=\"otp-cell-3\" type=\"text\" inputmode=\"numeric\" maxlength=\"1\" value=\"\" aria-label=\"Digit 4\" data-component-id=\"otp-cell-3\" data-event=\"input\"></div>")
}

/// the 121-cell QR block, the step strip, the digit row and the recovery list
@Test("WebUIMfa keeps its pinned bytes")
func mfaBytes() {
    let html = WebUIMFA(recoveryCodes: [.init("abc-123"), .init("def")]).markup.html
    #expect(html == "<div class=\"mfa\"><div class=\"mfa__qr\"><div class=\"qr\"><div class=\"qr__code\"><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span><span class=\"qr__cell\"></span></div></div></div><div class=\"mfa__steps\"><div class=\"mfa__step\"><span class=\"mfa__step-label\">Scan</span></div><div class=\"mfa__step mfa__step--current\"><span class=\"mfa__step-label\">Enter code</span></div><div class=\"mfa__step\"><span class=\"mfa__step-label\">Verify</span></div></div><div class=\"mfa__code\"><span class=\"mfa__digit\">•</span><span class=\"mfa__digit\">•</span><span class=\"mfa__digit\">·</span><span class=\"mfa__digit\">·</span><span class=\"mfa__digit\">·</span><span class=\"mfa__digit\">·</span></div><div class=\"mfa__recovery\"><div class=\"mfa__recovery-item\">abc-123</div><div class=\"mfa__recovery-item\">def</div></div></div>")
}

/// the chip strip, the +N overflow and the selected options
@Test("WebUIMultiSelect keeps its pinned bytes")
func multiSelectBytes() {
    let html = WebUIMultiSelect(options: [.init("A", selected: true), .init("B", selected: true), .init("C", selected: true)]).markup.html
    #expect(html == "<div class=\"multiselect\"><button class=\"multiselect__trigger\"><span class=\"chip chip--sm\">A</span><span class=\"chip chip--sm\">B</span><span class=\"chip chip--sm\">C</span><span class=\"multiselect__more\">+1</span><span class=\"multiselect__chevron\">▾</span></button><div class=\"multiselect__panel\"><div class=\"multiselect__search\"><input type=\"search\" placeholder=\"Filter…\"></div><div class=\"multiselect__option multiselect__option--selected\">A</div><div class=\"multiselect__option multiselect__option--selected\">B</div><div class=\"multiselect__option multiselect__option--selected\">C</div></div></div>")
}

/// the role=status root, the aria-hidden icon and the escaped text
@Test("WebUIValidation keeps its pinned bytes")
func validationBytes() {
    let html = WebUIValidation("msg & <x>", state: .error).markup.html
    #expect(html == "<div class=\"validation validation--error\" role=\"status\"><span class=\"validation__icon\" aria-hidden=\"true\">✗</span><span class=\"validation__text\">msg &amp; &lt;x&gt;</span></div>")
}

/// the deprecated wrapper, through the promoted UploadZone
@Test("WebUIDropZone keeps its pinned bytes")
func dropZoneBytes() {
    let html = WebUIDropZone("Drop & here", hint: "png", hover: true, destination: .folder(path: "docs"), route: "/up", id: "dz", nameTemplate: .init(template: "{name}-{seq}")).markup.html
    #expect(html == "<div class=\"dropzone dropzone--hover\" role=\"button\" tabindex=\"0\" data-upload-into=\"docs\" data-upload-name-template=\"{name}-{seq}\" data-upload-to=\"/up\" data-component-id=\"dz\" data-event=\"upload-complete\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop &amp; here</div><div class=\"file-drop__hint\">png</div><input type=\"file\" style=\"display:none\"></div>")
}

/// the canvas gfx attributes, the img role label and the two shim buttons
@Test("WebUISignature keeps its pinned bytes")
func signatureBytes() {
    let html = WebUISignature("Sign <here>").markup.html
    #expect(html == "<div class=\"sigpad\"><canvas class=\"sigpad__canvas\" data-webui-gfx=\"signature\" width=\"520\" height=\"128\" role=\"img\" aria-label=\"Sign &lt;here&gt;\"></canvas><div class=\"sigpad__tools\"><button class=\"button button--ghost button--sm\" type=\"button\" data-gfx-action=\"signature-clear\">Clear</button><button class=\"button button--ghost button--sm\" type=\"button\" data-gfx-action=\"signature-export\">Export PNG</button></div></div>")
}

/// the data-inline-edit behavior, the routed save button and the plain cancel
@Test("WebUIInlineEdit keeps its pinned bytes")
func inlineEditBytes() {
    let html = WebUIInlineEdit("v", state: .editing, error: true, id: "ie", onSave: handler).markup.html
    #expect(html == "<div class=\"inline-edit inline-edit--editing inline-edit--error\" id=\"ie\" data-inline-edit><div class=\"inline-edit__value\">v<span class=\"inline-edit__pencil\" aria-hidden=\"true\">✎</span></div><div class=\"inline-edit__editing\"><input class=\"inline-edit__input inline-edit__input--error\" value=\"v\"><div class=\"inline-edit__actions\"><button class=\"inline-edit__check\" type=\"button\" id=\"ie-save\" data-component-id=\"ie-save\" data-event=\"click\" aria-label=\"Save\">✓</button><button class=\"inline-edit__pencil\" type=\"button\" id=\"ie-cancel\" aria-label=\"Cancel\">✕</button></div></div></div>")
}

/// the prefix marker, the masked value and the aria label
@Test("WebUIMasked keeps its pinned bytes")
func maskedBytes() {
    let html = WebUIMasked("secret", prefix: "$", masked: true).markup.html
    #expect(html == "<div class=\"masked\"><span class=\"masked__prefix\">$</span><input type=\"text\" value=\"••••••\" aria-label=\"masked value\"><span class=\"masked__caret\" aria-hidden=\"true\"></span></div>")
}

/// the filled-star ladder, the img role label and the value tail
@Test("WebUIRating keeps its pinned bytes")
func ratingBytes() {
    let html = WebUIRating(3.5, max: 5, size: .lg, heart: true, showValue: true, id: "rt", onChange: handler).markup.html
    #expect(html == "<div class=\"rating rating--lg rating--heart rating--filled\" data-component-id=\"rt\" data-event=\"click\" role=\"img\" aria-label=\"3.5 of 5\"><span class=\"rating__star rating__star--filled\" id=\"rt-star-1\" aria-hidden=\"true\">♥</span><span class=\"rating__star rating__star--filled\" id=\"rt-star-2\" aria-hidden=\"true\">♥</span><span class=\"rating__star rating__star--filled\" id=\"rt-star-3\" aria-hidden=\"true\">♥</span><span class=\"rating__star\" id=\"rt-star-4\" aria-hidden=\"true\">♥</span><span class=\"rating__star\" id=\"rt-star-5\" aria-hidden=\"true\">♥</span><span class=\"rating__value\">3.5</span></div>")
}

/// the icon span, the label, the count and the routed remove button
@Test("WebUITag keeps its pinned bytes")
func tagBytes() {
    let html = WebUITag("T & <x>", appearance: .primary, removable: true, clickable: true, count: 3, icon: .star, id: "tag", onRemove: handler).markup.html
    #expect(html == "<span class=\"tag tag--primary tag--clickable\" data-component-id=\"tag\" data-event=\"click\"><span class=\"tag__icon\"><svg class=\"icon icon--sm\" viewBox=\"0 0 24 24\" width=\"0.75em\" height=\"0.75em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" aria-hidden=\"true\"><polygon points=\"12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2\"/></svg></span><span class=\"tag__label\">T &amp; &lt;x&gt;</span><span class=\"tag__count\">3</span><button class=\"tag__remove\" id=\"tag-remove\" aria-label=\"Remove T &amp; &lt;x&gt;\">×</button></span>")
}

/// the chip strip with routed remove buttons and the placeholder input
@Test("WebUIChipInput keeps its pinned bytes")
func chipInputBytes() {
    let html = WebUIChipInput(chips: ["a & b", "c"], placeholder: "add <x>", id: "ci", onChange: handler).markup.html
    #expect(html == "<div class=\"chip-input\" data-component-id=\"ci\" data-event=\"click\"><span class=\"chip chip--sm chip--primary\">a &amp; b<button class=\"chip__remove\" id=\"ci-chip-0\" aria-label=\"Remove\">×</button></span><span class=\"chip chip--sm chip--primary\">c<button class=\"chip__remove\" id=\"ci-chip-1\" aria-label=\"Remove\">×</button></span><input type=\"text\" placeholder=\"add &lt;x&gt;\"></div>")
}

/// the preview block, the brand icon and the two field rows
@Test("WebUICardInput keeps its pinned bytes")
func cardInputBytes() {
    let html = WebUICardInput(number: "4242", holder: "AB", brand: .visa).markup.html
    #expect(html == "<div class=\"card-input\"><div class=\"card-input__row\"><div class=\"card-input__preview\"><span class=\"card-input__chip\"></span><span class=\"card-input__number\">4242</span><span class=\"card-input__holder\">AB</span><span class=\"card-input__brand-icon card-input__brand-icon--visa\"></span></div></div><div class=\"card-input__row\"><div class=\"card-input__field\"><label>Card number</label><input class=\"input\" value=\"4242\"></div></div><div class=\"card-input__row\"><div class=\"card-input__field\"><label>Card holder</label><input class=\"input\" value=\"AB\"></div></div></div>")
}

/// the affix icon, prefix, input attribute order and the error suffix
@Test("WebUIInputGroup keeps its pinned bytes")
func inputGroupBytes() {
    let html = WebUIInputGroup(placeholder: "p & <x>", prefix: "$", icon: .star, suffix: "USD", type: .email, state: .error, name: "amt", id: "ig", value: "1 & 2", disabled: true, ariaLabel: "Amount").markup.html
    #expect(html == "<div class=\"input input--with-affix input--error\"><span class=\"input__affix input__affix--left\"><svg class=\"icon icon--sm\" viewBox=\"0 0 24 24\" width=\"0.75em\" height=\"0.75em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" aria-hidden=\"true\"><polygon points=\"12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2\"/></svg></span><span class=\"input__prefix\">$</span><input class=\"input__el\" type=\"email\" id=\"ig\" aria-label=\"Amount\" name=\"amt\" placeholder=\"p &amp; &lt;x&gt;\" value=\"1 &amp; 2\" aria-invalid=\"true\" disabled><span class=\"input__suffix input__suffix--error\">USD</span></div>")
}

/// the deprecated forwarder, through the promoted LabeledContent
@Test("WebUIField keeps its pinned bytes")
func fieldBytes() {
    let html = WebUIField(label: "L", controlID: "c", required: true, note: "n", noteKind: .error, count: "1 / 2", helper: "h", helperIsError: true, content: { Text("ctl") }).markup.html
    #expect(html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label field__label--required\" for=\"c\">L</label><span class=\"field__hint field__hint--error\">n</span><span class=\"field__count\">1 / 2</span></div>ctl<span class=\"field__helper field__helper--error\">h</span></div>")
}

/// the inline flex style, the group role, the routed root and aria-pressed
@Test("WebUIToggleGroup keeps its pinned bytes")
func toggleGroupBytes() {
    let html = WebUIToggleGroup(options: [.init("a", "A & <x>", selected: true), .init("b", "B")], id: "tgrp", onToggle: handler).markup.html
    #expect(html == "<div style=\"display: flex; flex-wrap: wrap; gap: var(--space-2)\" id=\"tgrp\" role=\"group\" data-component-id=\"tgrp\" data-event=\"click\"><button type=\"button\" class=\"chip chip--filter chip--filter-active\" id=\"tgrp-opt-0\" aria-pressed=\"true\">A &amp; &lt;x&gt;</button><button type=\"button\" class=\"chip chip--filter\" id=\"tgrp-opt-1\">B</button></div>")
}
