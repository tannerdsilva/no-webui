import Synchronization
import Testing
import WebUI

// `Toggle`'s headless door is the switch: a `<label>` wrapping a checkbox,
// then a track span wrapping a knob span, and nothing else. zero css opinion —
// the caller names the three classes (or none) and styles the shape the
// structure already describes. that door selects the switch renderer itself,
// so `.toggleStyle(.switch)` would only re-select the shape already drawing.
//
// `data-no-restore` is always emitted. the engine's restore pass would
// otherwise put the pre-patch checked state back over the state the server
// round-trip just delivered, so the marker is the reason the switch survives a
// patch at all.
//
// the emit order inside the input is the contract a class-based switch layers
// on: `type` first, then `id`, `checked`, `disabled`, `value`, `aria-label`,
// `data-no-restore`, and the arena appends the routing pair last. every
// expectation compares whole documents: a reordered attribute, a stray class,
// or a missing span is a failure rather than a detail.

@Suite("headless switch")
struct HeadlessSwitchTests {

	// MARK: - rendered bytes

	@Test("the default switch is the label, the checkbox and the two bare spans")
	func defaultBytes() {
		let html = Toggle(isOn: false).markup.html
		#expect(
			html == "<label><input type=\"checkbox\" data-no-restore><span><span></span></span></label>",
			"the default bytes moved: \(html)"
		)
	}

	@Test("every option lands in the documented order")
	func allOptionsBytes() {
		let html = Toggle(
			id: "s1",
			isOn: true,
			value: "on",
			ariaLabel: "Notify",
			disabled: true,
			labelClass: ClassName("l"),
			trackClass: ClassName("t"),
			knobClass: ClassName("k")
		).markup.html
		#expect(
			html == "<label class=\"l\"><input type=\"checkbox\" id=\"s1\" checked disabled value=\"on\" aria-label=\"Notify\" data-no-restore><span class=\"t\"><span class=\"k\"></span></span></label>",
			"the layered bytes moved: \(html)"
		)
	}

	// MARK: - presence flags

	@Test("isOn false emits no checked attribute")
	func offOmitsChecked() {
		let html = Toggle(isOn: false).markup.html
		#expect(!html.contains("checked"), "the off switch shipped a checked flag: \(html)")
	}

	@Test("isOn true emits the bare checked flag")
	func onEmitsChecked() {
		let html = Toggle(isOn: true).markup.html
		#expect(
			html == "<label><input type=\"checkbox\" checked data-no-restore><span><span></span></span></label>",
			"the checked flag moved: \(html)"
		)
	}

	@Test("every switch carries data-no-restore, wired or not")
	func noRestoreAlwaysShips() {
		let plain = Toggle(isOn: true).markup.html
		let wired = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			Toggle(id: "s1", isOn: true, onChange: { _ in }).markup.html
		}
		#expect(plain.contains("data-no-restore>"), "the restore opt-out went missing: \(plain)")
		#expect(wired.contains("data-no-restore "), "the restore opt-out vanished under wiring: \(wired)")
	}

	@Test("value only ships when the caller passes one")
	func valueIsOptional() {
		let bare = Toggle(isOn: false).markup.html
		let valued = Toggle(isOn: false, value: "on").markup.html
		#expect(!bare.contains("value="), "a nil value shipped an attribute: \(bare)")
		#expect(valued.contains("value=\"on\""), "the value went missing: \(valued)")
	}

	// MARK: - zero css opinion

	@Test("the default emits no class attribute anywhere")
	func noDefaultClasses() {
		let html = Toggle(isOn: true).markup.html
		#expect(!html.contains("class="), "a class attribute shipped on the default: \(html)")
	}

	@Test("each class lands on its own element and nowhere else")
	func classesStayOnTheirElements() {
		let html = Toggle(
			isOn: false,
			labelClass: ClassName("switch"),
			trackClass: ClassName("switch__track"),
			knobClass: ClassName("switch__knob")
		).markup.html
		#expect(
			html == "<label class=\"switch\"><input type=\"checkbox\" data-no-restore><span class=\"switch__track\"><span class=\"switch__knob\"></span></span></label>",
			"the three classes did not settle on their own elements: \(html)"
		)
	}

	// MARK: - the typed change binding

	@Test("onChange with an id registers one handler and wires the input last")
	func onChangeWiresTheInput() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			Toggle(id: "s1", isOn: true, onChange: { _ in }).markup.html
		}
		#expect(router.handlerCount == 1, "the switch registered \(router.handlerCount) handlers")
		#expect(
			html == "<label><input type=\"checkbox\" id=\"s1\" checked data-no-restore data-component-id=\"\(ComponentID(seed: "s1").value)\" data-event=\"change\"><span><span></span></span></label>",
			"the wired bytes moved: \(html)"
		)
	}

	@Test("onChange nil mints nothing and registers nothing")
	func nilHandlerIsSilent() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			Toggle(id: "s1", isOn: true).markup.html
		}
		#expect(router.handlerCount == 0, "a static switch registered \(router.handlerCount) handlers")
		#expect(!html.contains("data-component-id"), "a static switch shipped a routing id: \(html)")
		#expect(html == "<label><input type=\"checkbox\" id=\"s1\" checked data-no-restore><span><span></span></span></label>", "got: \(html)")
	}

	@Test("the handler reads the change payload's checked bool, never its value string")
	func handlerReadsChecked() async {
		let router = EventRouter()
		let received = Mutex<[Bool]>([])
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			Toggle(id: "s1", isOn: true, value: "on", onChange: { isOn in
				received.withLock { $0.append(isOn) }
			}).markup.html
		}
		#expect(html.contains("data-event=\"change\""), "the input did not declare its change event: \(html)")

		_ = await router.dispatch(
			EventData(
				component: ComponentID(seed: "s1"),
				event: .change,
				data: ["checked": .bool(false), "value": .string("on")]
			)
		)
		#expect(received.withLock { $0 } == [false], "the handler read \(received.withLock { $0 }) instead of the checked payload")
	}

	// MARK: - escaping

	@Test("a hostile aria label escapes through the aria door")
	func hostileAriaLabelEscapes() {
		let html = Toggle(isOn: false, ariaLabel: "Notify \"now\" & <later>").markup.html
		#expect(
			html == "<label><input type=\"checkbox\" aria-label=\"Notify &quot;now&quot; &amp; &lt;later&gt;\" data-no-restore><span><span></span></span></label>",
			"the aria label did not escape: \(html)"
		)
		#expect(!html.contains("<later>"), "raw markup escaped the aria door: \(html)")
	}
}
