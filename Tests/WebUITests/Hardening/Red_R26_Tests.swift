import Synchronization
import Testing
import WebUI

// hard red reproducer for `checkbox-value-vs-checked`.
//
// the engine's `extractEventData` sends `{value: target.value, checked: target.checked}`
// for a checkbox change (`designer/assets/webui-engine.js:706-710`), so an
// unchecked checkbox arrives as `value: "on", checked: false` (an `<input
// type="checkbox">` with no value attribute has the value string `on`).
//
// at `bb63333` `Toggle`'s checkbox shape (`Sources/WebUI/SwiftUIControls.swift:600-604`)
// ignores `checked` and parses the `value` string instead:
//
//     isOn.wrappedValue = (next == "true" || next == "on" || next == "1")
//
// so `value: "on"` reads as checked: a round-trip that unchecks the box writes
// `true` back, drops the checked flag, and the re-render still emits `checked`.
// the switch shape already reads `event.checked` (`:563`, `:642`). C1 §3.9
// (the checkbox shape reads `EventData.checked`, Wave 2 W2-I18) makes these
// green.

private final class R26ToggleBox: Sendable {
	private let storage: Mutex<Bool>

	init(_ initial: Bool) {
		self.storage = Mutex(initial)
	}

	var value: Bool {
		get { storage.withLock { $0 } }
		set { storage.withLock { $0 = newValue } }
	}

	var binding: Binding<Bool> {
		Binding(get: { self.value }, set: { self.value = $0 })
	}
}

@Suite("HardeningRedR26Tests")
struct HardeningRedR26Tests {

	/// render `view` inside a pass against `context`'s router.
	private func render(_ view: some View, in context: RenderContext) -> String {
		RenderContext.$current.withValue(context) { view.markup.html }
	}

	/// a fresh pass with its own router and session, so minted ids restart at `c0`.
	private func pass(_ name: String) -> RenderContext {
		RenderContext(router: EventRouter(), session: RenderSessionID(name))
	}

	// the component id the rendered markup carries (the minted `i-…` token).
	private func componentID(in html: String) -> ComponentID? {
		guard let range = html.range(of: "data-component-id=\"") else { return nil }
		let rest = html[range.upperBound...]
		guard let end = rest.firstIndex(of: "\"") else { return nil }
		return ComponentID(domID: String(rest[..<end]))
	}

	// the engine's payload for an unchecked box: `checked: false` beside the
	// checkbox's `on` value string. the round-trip must write `isOn = false`.
	@Test("a checkbox change with checked: false takes the toggle off")
	func uncheckedRoundTripWritesFalse() async throws {
		let router = EventRouter()
		let session = RenderSessionID("r26-toggle-off")
		let on = R26ToggleBox(true)
		let html = render(Toggle("Dark", isOn: on.binding), in: RenderContext(router: router, session: session))
		#expect(html.contains(" checked"), "precondition: the toggle renders checked, got: \(html)")
		let id = try #require(componentID(in: html), "the rendered toggle carries no minted component id: \(html)")

		_ = await router.handle(
			EventData(component: id, event: .change, data: ["value": .string("on"), "checked": .bool(false)]),
			in: session
		)
		#expect(
			on.value == false,
			"a checkbox change carrying checked: false must take the toggle off; the value string `on` is not the state (isOn = \(on.value))"
		)

		// the round-trip re-renders from the binding: an unchecked box must not
		// emit `checked`.
		let after = render(Toggle("Dark", isOn: on.binding), in: pass("r26-toggle-off-after"))
		#expect(!after.contains(" checked"), "re-rendering after an unchecked change still emits checked: \(after)")
	}

	// the same defect when the checkbox carries a custom value string: the
	// `checked` flag is the state, not the value.
	@Test("a checkbox change carrying checked: true is checked whatever the value string says")
	func checkedWinsOverCustomValue() async throws {
		let router = EventRouter()
		let session = RenderSessionID("r26-toggle-on")
		let on = R26ToggleBox(false)
		let html = render(Toggle("Dark", isOn: on.binding), in: RenderContext(router: router, session: session))
		let id = try #require(componentID(in: html), "the rendered toggle carries no minted component id: \(html)")

		_ = await router.handle(
			EventData(component: id, event: .change, data: ["value": .string("yes"), "checked": .bool(true)]),
			in: session
		)
		#expect(on.value, "a checkbox change carrying checked: true must take the toggle on")
	}
}
