import Testing
import WebUI

// MARK: - the concrete buttonStyle(_ style: ButtonStyleToken) overload
//
// the opaque `some ButtonStyle` parameter cannot infer a ternary; the concrete
// overload names `ButtonStyleToken`, so `active ? .primary : .secondary`
// resolves and emits the chosen style's classes.

@Suite("button style token overload")
struct ButtonStyleTokenTests {

	private func primary() -> String {
		Button("Go") {}.buttonStyle(.primary).markup.html
	}

	private func secondary() -> String {
		Button("Go") {}.buttonStyle(.secondary).markup.html
	}

	private func chosenView(_ active: Bool) -> String {
		// the ternary infers against the concrete overload only
		Button("Go") {}.buttonStyle(active ? .primary : .secondary).markup.html
	}

	private func chosenNode(_ active: Bool) -> String {
		Div { Text("x") }.buttonStyle(active ? .primary : .secondary).markup.html
	}

	@Test("a ternary on the View door compiles and emits the chosen style's bytes")
	func ternaryInfersOnView() {
		#expect(chosenView(true) == primary())
		#expect(chosenView(false) == secondary())
		#expect(chosenView(true).contains("button--primary"))
		#expect(!chosenView(true).contains("button--secondary"))
		#expect(chosenView(false).contains("button--secondary"))
	}

	@Test("a ternary on the ViewNode door compiles and emits the chosen style's bytes")
	func ternaryInfersOnViewNode() {
		#expect(chosenNode(true).contains("button--primary"))
		#expect(!chosenNode(true).contains("button--secondary"))
		#expect(chosenNode(false).contains("button--secondary"))
	}

	@Test("a token passed directly still emits its control classes")
	func tokenDirectly() {
		let token: ButtonStyleToken = .ghost
		let html = Button("Go") {}.buttonStyle(token).markup.html
		#expect(html.contains("button--ghost"))
	}
}
