import Testing
import WebUI
import WebUIDesignSystem

// f4e: the twenty promoted swiftui controls, byte-pinned.
//
// every literal below was measured against the raw-HTML renderer at `839f1c5`,
// before the bodies moved to arena nodes. attribute order, text whitespace, class
// token order and every `data-*`/`aria-*` pair are the contract, so a red
// expectation means the control drifted: fix the control, never the literal.

private let handler: OutcomeHandler = { _ in .fragments([]) }
private let tabHandler: @Sendable (ElementRef, String) async -> [FragmentUpdate] = { _, _ in [] }

/// the wired routing pair, the localized group label, the derived button ids and the size ladder
@Test("Stepper keeps its pinned bytes")
func bridgeStepperBytes() {
	#expect(Stepper(3).markup.html == "<div class=\"stepper\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">3</span><button class=\"stepper__btn\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper(0, onChange: handler).markup.html == "<div class=\"stepper\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">0</span><button class=\"stepper__btn\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper(4, size: .sm, id: "st", onChange: handler).markup.html == "<div class=\"stepper stepper--sm\" data-component-id=\"\(ComponentID(seed: "st").value)\" data-event=\"click\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" id=\"st-dec\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">4</span><button class=\"stepper__btn\" id=\"st-inc\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper(7, size: .xl, id: "a&\"b", onChange: handler).markup.html == "<div class=\"stepper stepper--xl\" data-component-id=\"\(ComponentID(seed: "a&\"b").value)\" data-event=\"click\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" id=\"a&amp;&quot;b-dec\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">7</span><button class=\"stepper__btn\" id=\"a&amp;&quot;b-inc\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper(12, size: .lg, id: "q").markup.html == "<div class=\"stepper stepper--lg\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" id=\"q-dec\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">12</span><button class=\"stepper__btn\" id=\"q-inc\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper("Qty & <1>", value: 12, in: 0...99, size: .lg, id: "q", onChange: handler).markup.html == "<div class=\"stepper stepper--lg\" data-component-id=\"\(ComponentID(seed: "q").value)\" data-event=\"click\" role=\"group\" aria-label=\"Qty &amp; &lt;1&gt;\"><button class=\"stepper__btn\" id=\"q-dec\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">12</span><button class=\"stepper__btn\" id=\"q-inc\" aria-label=\"Increase\">+</button></div>")
	#expect(Stepper(9).controlSize(.lg).markup.html == "<div class=\"stepper stepper--lg\" role=\"group\" aria-label=\"Stepper\"><button class=\"stepper__btn\" aria-label=\"Decrease\">−</button><span class=\"stepper__value\">9</span><button class=\"stepper__btn\" aria-label=\"Increase\">+</button></div>")
}

/// the linear bar's tone/size classes and inline width alongside the ring's class ladder,
/// aria ladder and fixed-point offset — both shapes in one body
@Test("ProgressView keeps its pinned bytes")
func bridgeProgressViewBytes() {
	#expect(ProgressView(value: 0.4, tone: .success, showLabel: true).markup.html == "<div class=\"progress progress--success progress--md\" role=\"progressbar\" aria-valuenow=\"40\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 40%\"><span class=\"progress__label\">40%</span></div></div>")
	#expect(ProgressView(value: 0.62, tone: .warning, showLabel: true, size: .lg).markup.html == "<div class=\"progress progress--warning progress--lg\" role=\"progressbar\" aria-valuenow=\"62\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 62%\"><span class=\"progress__label\">62%</span></div></div>")
	#expect(ProgressView(value: 0).markup.html == "<div class=\"progress progress--primary progress--md\" role=\"progressbar\" aria-valuenow=\"0\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 0%\"></div></div>")
	#expect(ProgressView(value: 0.375, tone: .danger, showLabel: true).controlSize(.xl).markup.html == "<div class=\"progress progress--danger progress--xl\" role=\"progressbar\" aria-valuenow=\"37\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 37%\"><span class=\"progress__label\">37%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .neutral, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--neutral progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .primary, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--primary progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .secondary, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--secondary progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .info, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--info progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .warning, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--warning progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 0.25, tone: .danger, showLabel: true, size: .sm).markup.html == "<div class=\"progress progress--danger progress--sm\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"><span class=\"progress__label\">25%</span></div></div>")
	#expect(ProgressView(value: 1, tone: .primary, showLabel: true, size: .md).markup.html == "<div class=\"progress progress--primary progress--md\" role=\"progressbar\" aria-valuenow=\"100\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 100%\"><span class=\"progress__label\">100%</span></div></div>")
	#expect(ProgressView(value: 0.5, tone: .primary, showLabel: true, size: .lg).markup.html == "<div class=\"progress progress--primary progress--lg\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"><span class=\"progress__label\">50%</span></div></div>")
	#expect(ProgressView(value: 0.5, tone: .primary, showLabel: true, size: .xl).markup.html == "<div class=\"progress progress--primary progress--xl\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"><span class=\"progress__label\">50%</span></div></div>")
	#expect(ProgressView(value: 0.4, label: "40", size: .lg).progressViewStyle(.circular).markup.html == "<div class=\"ring ring--lg\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"40\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"60.0\"/></svg><span class=\"ring__label\">40</span></div>")
	#expect(ProgressView(value: 0.42, sublabel: "x", ariaLabel: "Disk").progressViewStyle(.circular).markup.html == "<div class=\"ring\" role=\"progressbar\" aria-label=\"Disk\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"42\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"58.0\"/></svg><span class=\"ring__label\"><span class=\"ring__label-sub\">x</span></span></div>")
	#expect(ProgressView(value: 0.5, label: "", sublabel: "").progressViewStyle(.circular).markup.html == "<div class=\"ring\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg><span class=\"ring__label\"><span class=\"ring__label-sub\"></span></span></div>")
	#expect(ProgressView(value: 0.5, label: "L", sublabel: "S", tone: .info, size: .xl, ariaLabel: "A & B").progressViewStyle(.circular).markup.html == "<div class=\"ring ring--xl ring--info\" role=\"progressbar\" aria-label=\"A &amp; B\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg><span class=\"ring__label\">L<span class=\"ring__label-sub\">S</span></span></div>")
	#expect(ProgressView(value: 0.5, label: "5", indeterminate: true, ariaLabel: "Busy").markup.html == "<div class=\"ring ring--indeterminate\" role=\"progressbar\" aria-label=\"Busy\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\"/></svg><span class=\"ring__label\">5</span></div>")
	#expect(ProgressView(value: 0.333, label: "33").progressViewStyle(.circular).markup.html == "<div class=\"ring\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"33\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"66.7\"/></svg><span class=\"ring__label\">33</span></div>")
	#expect(ProgressView(value: 0.5).progressViewStyle(.circular).markup.html == "<div class=\"ring\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg></div>")
	#expect(ProgressView(value: 0.5, tone: .neutral, size: .lg).progressViewStyle(.circular).markup.html == "<div class=\"ring ring--lg ring--neutral\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg></div>")
	#expect(ProgressView(value: 0.5, tone: .secondary, size: .sm).progressViewStyle(.circular).markup.html == "<div class=\"ring ring--sm ring--secondary\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg></div>")
	#expect(ProgressView(value: 0.5, tone: .success, size: .lg).progressViewStyle(.circular).controlSize(.xl).markup.html == "<div class=\"ring ring--xl ring--success\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"50\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"50.0\"/></svg></div>")
	#expect(ProgressView(value: 0).progressViewStyle(.linear).markup.html == "<div class=\"progress progress--primary progress--md\" role=\"progressbar\" aria-valuenow=\"0\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 0%\"></div></div>")
	#expect(ProgressView(value: 0.75, label: "7", tone: .danger, size: .md).progressViewStyle(.circular).markup.html == "<div class=\"ring ring--danger\" role=\"progressbar\" aria-label=\"progress\" aria-valuemin=\"0\" aria-valuemax=\"100\" aria-valuenow=\"75\"><svg viewBox=\"0 0 36 36\" aria-hidden=\"true\"><circle class=\"ring__track\" cx=\"18\" cy=\"18\" r=\"15.915\"/><circle class=\"ring__fill\" cx=\"18\" cy=\"18\" r=\"15.915\" stroke-dasharray=\"100\" stroke-dashoffset=\"25.0\"/></svg><span class=\"ring__label\">7</span></div>")
}

/// the stat label/value row over the tone-classed progress bar and its aria triple
@Test("Gauge keeps its pinned bytes")
func bridgeGaugeBytes() {
	#expect(Gauge("Disk", value: 0.25).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">Disk</span><span class=\"stat__value\">25%</span></div><div class=\"progress progress--primary progress--md\" role=\"progressbar\" aria-valuenow=\"25\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 25%\"></div></div></div>")
	#expect(Gauge("Disk & co", value: 0.8, tone: .danger, display: "8 / 10").markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">Disk &amp; co</span><span class=\"stat__value\">8 / 10</span></div><div class=\"progress progress--danger progress--md\" role=\"progressbar\" aria-valuenow=\"80\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 80%\"></div></div></div>")
	#expect(Gauge("T", value: 0, tone: .neutral).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">0%</span></div><div class=\"progress progress--neutral progress--md\" role=\"progressbar\" aria-valuenow=\"0\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 0%\"></div></div></div>")
	#expect(Gauge("T", value: 1, tone: .secondary).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">100%</span></div><div class=\"progress progress--secondary progress--md\" role=\"progressbar\" aria-valuenow=\"100\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 100%\"></div></div></div>")
	#expect(Gauge("T", value: 0.5, tone: .info).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">50%</span></div><div class=\"progress progress--info progress--md\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"></div></div></div>")
	#expect(Gauge("T", value: 0.5, tone: .success).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">50%</span></div><div class=\"progress progress--success progress--md\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"></div></div></div>")
	#expect(Gauge("T", value: 0.5, tone: .warning).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">50%</span></div><div class=\"progress progress--warning progress--md\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"></div></div></div>")
	#expect(Gauge("T", value: 0.5, tone: .primary).markup.html == "<div class=\"stat\"><div class=\"stat__row\"><span class=\"stat__label\">T</span><span class=\"stat__value\">50%</span></div><div class=\"progress progress--primary progress--md\" role=\"progressbar\" aria-valuenow=\"50\" aria-valuemin=\"0\" aria-valuemax=\"100\"><div class=\"progress__bar\" style=\"width: 50%\"></div></div></div>")
}

/// the nav pair's labels, the weekday row, the day modifier ladder, the derived day ids and the disabled flag
@Test("DatePicker keeps its pinned bytes")
func bridgeDatePickerBytes() {
	#expect(DatePicker(month: "May", days: [.init(1), .init(2, selected: true)], id: "d").markup.html == "<div class=\"date-picker\"><div class=\"date-picker__header\"><button class=\"date-picker__nav\" aria-label=\"Previous\">‹</button><div class=\"date-picker__month\">May</div><button class=\"date-picker__nav\" aria-label=\"Next\">›</button></div><div class=\"date-picker__grid\"><div class=\"date-picker__weekday\">S</div><div class=\"date-picker__weekday\">M</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">W</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">F</div><div class=\"date-picker__weekday\">S</div><button class=\"date-picker__day\" id=\"d-day-0\">1</button><button class=\"date-picker__day date-picker__day--selected\" id=\"d-day-1\">2</button></div></div>")
	#expect(DatePicker(month: "May & <x>", weekdays: ["Mo", "Tu"], days: [.init(1, muted: true, disabled: true, selected: true, today: true, rangeStart: true, rangeEnd: true, inRange: true)], id: "dp", onChange: handler).markup.html == "<div class=\"date-picker\" data-component-id=\"\(ComponentID(seed: "dp").value)\" data-event=\"click\"><div class=\"date-picker__header\"><button class=\"date-picker__nav\" aria-label=\"Previous\">‹</button><div class=\"date-picker__month\">May &amp; &lt;x&gt;</div><button class=\"date-picker__nav\" aria-label=\"Next\">›</button></div><div class=\"date-picker__grid\"><div class=\"date-picker__weekday\">Mo</div><div class=\"date-picker__weekday\">Tu</div><button class=\"date-picker__day date-picker__day--muted date-picker__day--disabled date-picker__day--selected date-picker__day--today date-picker__day--range-start date-picker__day--range-end date-picker__day--in-range\" id=\"dp-day-0\" disabled>1</button></div></div>")
	#expect(DatePicker(month: "M", days: []).markup.html == "<div class=\"date-picker\"><div class=\"date-picker__header\"><button class=\"date-picker__nav\" aria-label=\"Previous\">‹</button><div class=\"date-picker__month\">M</div><button class=\"date-picker__nav\" aria-label=\"Next\">›</button></div><div class=\"date-picker__grid\"><div class=\"date-picker__weekday\">S</div><div class=\"date-picker__weekday\">M</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">W</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">F</div><div class=\"date-picker__weekday\">S</div></div></div>")
	#expect(DatePicker(month: "M", days: [.init(3)], id: "a&\"b", onChange: handler).markup.html == "<div class=\"date-picker\" data-component-id=\"\(ComponentID(seed: "a&\"b").value)\" data-event=\"click\"><div class=\"date-picker__header\"><button class=\"date-picker__nav\" aria-label=\"Previous\">‹</button><div class=\"date-picker__month\">M</div><button class=\"date-picker__nav\" aria-label=\"Next\">›</button></div><div class=\"date-picker__grid\"><div class=\"date-picker__weekday\">S</div><div class=\"date-picker__weekday\">M</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">W</div><div class=\"date-picker__weekday\">T</div><div class=\"date-picker__weekday\">F</div><div class=\"date-picker__weekday\">S</div><button class=\"date-picker__day\" id=\"a&amp;&quot;b-day-0\">3</button></div></div>")
}

/// the typed color input's attribute order (type, class, id, value, aria, routing pair)
@Test("ColorPicker keeps its pinned bytes")
func bridgeColorPickerBytes() {
	#expect(ColorPicker("Accent", value: "#ff0000").markup.html == "<input type=\"color\" class=\"input color-picker\" value=\"#ff0000\" aria-label=\"Accent\">")
	#expect(ColorPicker("Accent & \"x\"", value: "#00ff00", id: "c", onChange: handler).markup.html == "<input type=\"color\" class=\"input color-picker\" id=\"c\" value=\"#00ff00\" aria-label=\"Accent &amp; &quot;x&quot;\" data-component-id=\"\(ComponentID(seed: "c").value)\" data-event=\"input\">")
	#expect(ColorPicker("T", value: "#000", onChange: handler).markup.html == "<input type=\"color\" class=\"input color-picker\" value=\"#000\" aria-label=\"T\">")
	#expect(ColorPicker("T", value: "#fff", id: "i\"d").markup.html == "<input type=\"color\" class=\"input color-picker\" id=\"i&quot;d\" value=\"#fff\" aria-label=\"T\">")
}

/// the textarea's rows/placeholder order, the escaped value and the clamped row count
@Test("TextEditor keeps its pinned bytes")
func bridgeTextEditorBytes() {
	#expect(TextEditor("hello", placeholder: "notes", rows: 6).markup.html == "<textarea class=\"textarea\" rows=\"6\" placeholder=\"notes\">hello</textarea>")
	#expect(TextEditor("").markup.html == "<textarea class=\"textarea\" rows=\"4\"></textarea>")
	#expect(TextEditor("a<b>&\"", placeholder: "p&<>", rows: 9, id: "i\"d", onChange: handler).markup.html == "<textarea class=\"textarea\" id=\"i&quot;d\" rows=\"9\" placeholder=\"p&amp;&lt;&gt;\" data-component-id=\"\(ComponentID(seed: "i\"d").value)\" data-event=\"input\">a&lt;b&gt;&amp;&quot;</textarea>")
	#expect(TextEditor("x", rows: 0).markup.html == "<textarea class=\"textarea\" rows=\"1\">x</textarea>")
}

/// the list root's id-then-routing order, the selected row class, the icon slot and title/sub/meta order
@Test("List keeps its pinned bytes")
func bridgeListBytes() {
	#expect(List<String>(items: [.init(id: "a", title: "Alpha"), .init(id: "b", title: "Beta")], selectedID: "b", id: "l").markup.html == "<ul class=\"list\" id=\"l\"><li class=\"list__item\" id=\"a\"><span class=\"list__body\"><span class=\"list__title\">Alpha</span></span></li><li class=\"list__item list__item--selected\" id=\"b\"><span class=\"list__body\"><span class=\"list__title\">Beta</span></span></li></ul>")
	#expect(List<String>(items: [.init(id: "x", title: "T & <1>", subtitle: "S", meta: "M", icon: .check)], id: "l2", onSelect: handler).markup.html == "<ul class=\"list\" id=\"l2\" data-component-id=\"\(ComponentID(seed: "l2").value)\" data-event=\"click\"><li class=\"list__item\" id=\"x\"><span class=\"list__icon fill-slot\"><svg class=\"icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" aria-hidden=\"true\"><polyline points=\"20 6 9 17 4 12\"/></svg></span><span class=\"list__body\"><span class=\"list__title\">T &amp; &lt;1&gt;</span><span class=\"list__sub\">S</span></span><span class=\"list__meta\">M</span></li></ul>")
	#expect(List<String>(items: [], id: "e").markup.html == "<ul class=\"list\" id=\"e\"></ul>")
	#expect(List<String>(items: [.init(id: "i\"d", title: "t")], id: "l&3").markup.html == "<ul class=\"list\" id=\"l&amp;3\"><li class=\"list__item\" id=\"i&quot;d\"><span class=\"list__body\"><span class=\"list__title\">t</span></span></li></ul>")
}

/// the vstack wrapper around one and two children
@Test("LazyVStack keeps its pinned bytes")
func bridgeLazyVStackBytes() {
	#expect(LazyVStack { Text("x") }.markup.html == "<div class=\"vstack\">x</div>")
	#expect(LazyVStack { Text("a"); Text("b & <c>") }.markup.html == "<div class=\"vstack\">ab &amp; &lt;c&gt;</div>")
}

/// the hstack wrapper around bare text and around a nested div
@Test("LazyHStack keeps its pinned bytes")
func bridgeLazyHStackBytes() {
	#expect(LazyHStack { Text("x") }.markup.html == "<div class=\"hstack\">x</div>")
	#expect(LazyHStack { Div { Text("y") } }.markup.html == "<div class=\"hstack\"><div>y</div></div>")
}

/// the grid class ladder for columns 1, 2, 3, 4 and 9
@Test("LazyVGrid keeps its pinned bytes")
func bridgeLazyVGridBytes() {
	#expect(LazyVGrid(columns: 3) { Text("x") }.markup.html == "<div class=\"grid grid--3\">x</div>")
	#expect(LazyVGrid { Text("x") }.markup.html == "<div class=\"grid grid--2\">x</div>")
	#expect(LazyVGrid(columns: 4) { Text("x") }.markup.html == "<div class=\"grid grid--4\">x</div>")
	#expect(LazyVGrid(columns: 1) { Text("x") }.markup.html == "<div class=\"grid\">x</div>")
	#expect(LazyVGrid(columns: 9) { Text("x") }.markup.html == "<div class=\"grid\">x</div>")
}

/// the row wrapper around one and two children
@Test("LazyHGrid keeps its pinned bytes")
func bridgeLazyHGridBytes() {
	#expect(LazyHGrid { Text("x") }.markup.html == "<div class=\"row\">x</div>")
	#expect(LazyHGrid { Text("a"); Text("b") }.markup.html == "<div class=\"row\">ab</div>")
}

/// the whole bar: brand, search slot, link ids, the action wrapper, the hamburger, the sticky class and the content door
@Test("NavigationStack keeps its pinned bytes")
func bridgeNavigationStackBytes() {
	#expect(NavigationStack(brand: "Nexus", links: [.init("Home", href: "/", active: true)], sticky: true).markup.html == "<nav class=\"navbar navbar--sticky\"><a class=\"navbar__brand\" href=\"/\"><span class=\"navbar__brand-mark\"></span>Nexus</a><div class=\"navbar__links\"><a class=\"navbar__link navbar__link--active\" href=\"/\">Home</a></div></nav>")
	#expect(NavigationStack(brand: "N & <x>", links: [.init("A", href: "/a"), .init("B", href: "/b?q=1", active: true)], sticky: false, search: .init(placeholder: "Find & go", shortcut: "Ctrl K", id: "s"), mobileMenu: true, mobileMenuLabel: "Menu & more", id: "nav", onNavigate: handler) { Text("act") }.markup.html == "<nav class=\"navbar\" data-component-id=\"\(ComponentID(seed: "nav").value)\" data-event=\"click\"><a class=\"navbar__brand\" href=\"/\"><span class=\"navbar__brand-mark\"></span>N &amp; &lt;x&gt;</a><label class=\"navbar__search\" role=\"search\"><input type=\"search\" id=\"s\" placeholder=\"Find &amp; go\" aria-label=\"Find &amp; go\"><kbd>Ctrl K</kbd></label><div class=\"navbar__links\"><a class=\"navbar__link\" id=\"nav-link-0\" href=\"/a\">A</a><a class=\"navbar__link navbar__link--active\" id=\"nav-link-1\" href=\"/b?q=1\">B</a></div><div class=\"navbar__actions\">act</div><button class=\"navbar__hamburger\" type=\"button\" aria-label=\"Menu &amp; more\"><span></span><span></span><span></span></button></nav>")
	#expect(NavigationStack(sticky: true) { Text("x") }.markup.html == "<nav class=\"navbar navbar--sticky\">x</nav>")
	#expect(NavigationStack().markup.html == "<nav class=\"navbar\"></nav>")
	#expect(NavigationStack(brand: "B").markup.html == "<nav class=\"navbar\"><a class=\"navbar__brand\" href=\"/\"><span class=\"navbar__brand-mark\"></span>B</a></nav>")
	#expect(NavigationStack(search: .init(), mobileMenu: true).markup.html == "<nav class=\"navbar\"><label class=\"navbar__search\" role=\"search\"><input type=\"search\" placeholder=\"Search\" aria-label=\"Search\"></label><button class=\"navbar__hamburger\" type=\"button\" aria-label=\"Menu\"><span></span><span></span><span></span></button></nav>")
	#expect(NavigationStack(links: [.init("A", href: "/a")], id: "n", onNavigate: handler).markup.html == "<nav class=\"navbar\" data-component-id=\"\(ComponentID(seed: "n").value)\" data-event=\"click\"><div class=\"navbar__links\"><a class=\"navbar__link\" id=\"n-link-0\" href=\"/a\">A</a></div></nav>")
}

/// the active class ladder, the optional id, the href and the aria-current pair
@Test("NavigationLink keeps its pinned bytes")
func bridgeNavigationLinkBytes() {
	#expect(NavigationLink("Docs", destination: "/docs", active: true).markup.html == "<a class=\"navbar__link navbar__link--active\" href=\"/docs\" aria-current=\"page\">Docs</a>")
	#expect(NavigationLink("Docs", destination: "/docs").markup.html == "<a class=\"navbar__link\" href=\"/docs\">Docs</a>")
	#expect(NavigationLink("D & <x>", destination: "/d?a=1&b=2", active: true, id: "n\"1").markup.html == "<a class=\"navbar__link navbar__link--active\" id=\"n&quot;1\" href=\"/d?a=1&amp;b=2\" aria-current=\"page\">D &amp; &lt;x&gt;</a>")
}

/// the tablist role, the per-tab role/selected aria pair, data-tab, the derived id and the wired routing pair
@Test("TabView keeps its pinned bytes")
func bridgeTabViewBytes() {
	#expect(TabView<String>(tabs: [.init(id: "a", label: "A"), .init(id: "b", label: "B")], activeTab: "b").markup.html == "<nav class=\"tabs\" role=\"tablist\"><button class=\"tabs__tab\" role=\"tab\" aria-selected=\"false\" data-tab=\"a\">A</button><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"b\">B</button></nav>")
	#expect(TabView<String>(tabs: [.init(id: "a", label: "A"), .init(id: "b", label: "B & <x>")], activeTab: "a", id: "t", onSelect: tabHandler).markup.html == "<nav class=\"tabs\" id=\"t\" role=\"tablist\"><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"a\" id=\"t-a\" data-component-id=\"\(ComponentID(seed: "t-a").value)\" data-event=\"click\">A</button><button class=\"tabs__tab\" role=\"tab\" aria-selected=\"false\" data-tab=\"b\" id=\"t-b\" data-component-id=\"\(ComponentID(seed: "t-b").value)\" data-event=\"click\">B &amp; &lt;x&gt;</button></nav>")
	#expect(TabView<String>(tabs: [.init(id: "a", label: "A")], activeTab: "z", id: "t").markup.html == "<nav class=\"tabs\" id=\"t\" role=\"tablist\"><button class=\"tabs__tab\" role=\"tab\" aria-selected=\"false\" data-tab=\"a\" id=\"t-a\">A</button></nav>")
	#expect(TabView<String>(tabs: [.init(id: "a", label: "A")], activeTab: "a", onSelect: tabHandler).markup.html == "<nav class=\"tabs\" role=\"tablist\"><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"a\">A</button></nav>")
	#expect(TabView<String>(tabs: [.init(id: "x&\"", label: "L")], activeTab: "x&\"", id: "i&d", onSelect: tabHandler).markup.html == "<nav class=\"tabs\" id=\"i&amp;d\" role=\"tablist\"><button class=\"tabs__tab tabs__tab--active\" role=\"tab\" aria-selected=\"true\" data-tab=\"x&amp;&quot;\" id=\"i&amp;d-x&amp;&quot;\" data-component-id=\"\(ComponentID(seed: "i&d-x&\"").value)\" data-event=\"click\">L</button></nav>")
}

/// the details/summary/body trio and the data-preserve-open behavior
@Test("DisclosureGroup keeps its pinned bytes")
func bridgeDisclosureGroupBytes() {
	#expect(DisclosureGroup("More", isExpanded: true) { Text("body") }.markup.html == "<details class=\"disclosure\" open><summary class=\"disclosure__summary\">More</summary><div class=\"disclosure__body\">body</div></details>")
	#expect(DisclosureGroup("More", id: "d") { Text("body") }.markup.html == "<details class=\"disclosure\" id=\"d\" data-preserve-open><summary class=\"disclosure__summary\">More</summary><div class=\"disclosure__body\">body</div></details>")
	#expect(DisclosureGroup("M & <x>") { Text("b & <y>") }.markup.html == "<details class=\"disclosure\"><summary class=\"disclosure__summary\">M &amp; &lt;x&gt;</summary><div class=\"disclosure__body\">b &amp; &lt;y&gt;</div></details>")
	#expect(DisclosureGroup("M", isExpanded: true, id: "d&\"") { Text("b") }.markup.html == "<details class=\"disclosure\" id=\"d&amp;&quot;\" data-preserve-open open><summary class=\"disclosure__summary\">M</summary><div class=\"disclosure__body\">b</div></details>")
}

/// the field row's label/note/count order, the for= association, the helper tint and the row's presence rule
@Test("LabeledContent keeps its pinned bytes")
func bridgeLabeledContentBytes() {
	#expect(LabeledContent(label: "Email") { Text("input") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label\">Email</label></div>input</div>")
	#expect(LabeledContent(label: "Email", controlID: "e", required: true, note: "bad", noteKind: .error, count: "0 / 8", helper: "h", helperIsError: true) { Text("input") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label field__label--required\" for=\"e\">Email</label><span class=\"field__hint field__hint--error\">bad</span><span class=\"field__count\">0 / 8</span></div>input<span class=\"field__helper field__helper--error\">h</span></div>")
	#expect(LabeledContent(note: "n") { Text("i") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><span class=\"field__hint\">n</span></div>i</div>")
	#expect(LabeledContent(count: "3 / 9") { Text("i") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><span class=\"field__count\">3 / 9</span></div>i</div>")
	#expect(LabeledContent(helper: "h") { Text("i") }.markup.html == "<div class=\"field\">i<span class=\"field__helper\">h</span></div>")
	#expect(LabeledContent(label: "L", note: "OK", noteKind: .success) { Text("i") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label\">L</label><span class=\"field__hint field__hint--success\">OK</span></div>i</div>")
	#expect(LabeledContent(label: "L & <x>", controlID: "c\"1", note: "n & <y>", count: "c & d", helper: "h & <z>") { Text("i") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label\" for=\"c&quot;1\">L &amp; &lt;x&gt;</label><span class=\"field__hint\">n &amp; &lt;y&gt;</span><span class=\"field__count\">c &amp; d</span></div>i<span class=\"field__helper\">h &amp; &lt;z&gt;</span></div>")
	#expect(LabeledContent(label: "L", required: true, helperIsError: true) { Text("i") }.markup.html == "<div class=\"field\"><div class=\"field__row\"><label class=\"field__label field__label--required\">L</label></div>i</div>")
}

/// the button-group class with the group role around one and two children
@Test("ControlGroup keeps its pinned bytes")
func bridgeControlGroupBytes() {
	#expect(ControlGroup { Text("x") }.markup.html == "<div class=\"button-group\" role=\"group\">x</div>")
	#expect(ControlGroup { Text("a"); Text("b") }.markup.html == "<div class=\"button-group\" role=\"group\">ab</div>")
}

/// the aspect frame and the skeleton img's src/alt/loading order
@Test("AsyncImage keeps its pinned bytes")
func bridgeAsyncImageBytes() {
	#expect(AsyncImage("https://example.test/a.png", alt: "a").markup.html == "<div class=\"aspect aspect--16-9\"><img class=\"skeleton skeleton--rect\" src=\"https://example.test/a.png\" alt=\"a\" loading=\"lazy\"></div>")
	#expect(AsyncImage("/a.png", aspect: .square).markup.html == "<div class=\"aspect aspect--1-1\"><img class=\"skeleton skeleton--rect\" src=\"/a.png\" alt=\"\" loading=\"lazy\"></div>")
	#expect(AsyncImage("/a.png", alt: "x & \"y\"", aspect: .standard).markup.html == "<div class=\"aspect aspect--4-3\"><img class=\"skeleton skeleton--rect\" src=\"/a.png\" alt=\"x &amp; &quot;y&quot;\" loading=\"lazy\"></div>")
}

/// the aspect frame, the skeleton video's src and the optional bare controls flag
@Test("VideoPlayer keeps its pinned bytes")
func bridgeVideoPlayerBytes() {
	#expect(VideoPlayer("https://example.test/a.mp4").markup.html == "<div class=\"aspect aspect--16-9\"><video class=\"skeleton skeleton--rect\" src=\"https://example.test/a.mp4\" controls></video></div>")
	#expect(VideoPlayer("/a.mp4", controls: false, aspect: .square).markup.html == "<div class=\"aspect aspect--1-1\"><video class=\"skeleton skeleton--rect\" src=\"/a.mp4\"></video></div>")
	#expect(VideoPlayer("/a.mp4", aspect: .standard).markup.html == "<div class=\"aspect aspect--4-3\"><video class=\"skeleton skeleton--rect\" src=\"/a.mp4\" controls></video></div>")
}

/// the navbar__actions wrapper with the group role, placement ignored
@Test("ToolbarItem keeps its pinned bytes")
func bridgeToolbarItemBytes() {
	#expect(ToolbarItem { Text("x") }.markup.html == "<div class=\"navbar__actions\" role=\"group\">x</div>")
	#expect(ToolbarItem(placement: .leading) { Text("a"); Text("b") }.markup.html == "<div class=\"navbar__actions\" role=\"group\">ab</div>")
}
