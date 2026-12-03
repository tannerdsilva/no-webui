import Testing
import WebUI

// `IslandTestHarness` is the host-side parity door: an island's body and its
// reducer are ordinary Swift, so a test can assert the bytes the engine would
// patch and the transition a click would cause without building wasm. the
// conformers here are local to this file on purpose — the harness is about the
// shape of the two calls, not about any particular fixture.

private enum HarnessProbeIsland: Island {
	static let name = "harness-probe"
	static var resizes: Bool { true }

	static func body(_ input: String, width: Int?) -> ViewNode {
		let measured = width.map(String.init) ?? "nil"
		return Element(
			.div,
			[
				.class(ClassName("probe")),
				.data(name: "probe-width", value: measured),
			]
		) {
			Span(class: "probe__msg") { Text(input) }
		}.viewNode
	}
}

private enum HarnessPulse: DecodableAction {
	static let family = "harness-pulse"

	case bump

	var parts: [ActionPart] { [ActionPart("bump")] }

	init?(parts: [ActionPart]) {
		guard parts.count == 1, parts[0].decoded == "bump" else { return nil }
		self = .bump
	}
}

private enum HarnessPulseIsland: InteractiveIsland {
	static let name = "harness-pulse"
	static let resizes = false

	static func initialState(from input: String) -> Int {
		Int(input) ?? 0
	}

	static func reduce(_ state: inout Int, action: HarnessPulse) {
		switch action {
		case .bump: state += 1
		}
	}

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Div(class: "pulse") {
			Text("pulse \(state)")
		}.viewNode
	}
}

@Suite("island test harness")
struct IslandTestHarnessTests {
	@Test("a static island renders its body at the given width")
	func staticIslandRendersAtWidth() {
		let markup = IslandTestHarness.markup(HarnessProbeIsland.self, input: "hi", width: 774)
		#expect(markup == "<div class=\"probe\" data-probe-width=\"774\"><span class=\"probe__msg\">hi</span></div>")
	}

	@Test("a nil width is the server's first paint, and text is escaped")
	func staticIslandEscapesText() {
		let markup = IslandTestHarness.markup(HarnessProbeIsland.self, input: "<x>")
		#expect(markup.contains("data-probe-width=\"nil\""))
		#expect(markup.contains("&lt;x&gt;"))
		#expect(!markup.contains("<x>"))
	}

	@Test("an interactive island's first paint is seeded from its mount input")
	func interactiveFirstPaintSeedsState() {
		#expect(
			IslandTestHarness.markup(HarnessPulseIsland.self, input: "3")
				== "<div class=\"pulse\">pulse 3</div>"
		)
	}

	@Test("the reducer steps initial state -> reduce x n -> body")
	func reducerStepsTheWholeLoop() {
		let outcome = IslandTestHarness.reduce(HarnessPulseIsland.self, input: "1", .bump, .bump)
		#expect(outcome.state == 3)
		#expect(outcome.markup == "<div class=\"pulse\">pulse 3</div>")
	}

	@Test("an unreadable input seeds the default state, not a crash")
	func unreadableInputSeedsDefault() {
		let outcome = IslandTestHarness.reduce(HarnessPulseIsland.self, input: "not a number", .bump)
		#expect(outcome.state == 1)
	}

	@Test("one step mutates a state a test already holds")
	func stepMutatesInPlace() {
		var state = HarnessPulseIsland.initialState(from: "9")
		IslandTestHarness.step(HarnessPulseIsland.self, state: &state, .bump)
		#expect(state == 10)
	}
}
