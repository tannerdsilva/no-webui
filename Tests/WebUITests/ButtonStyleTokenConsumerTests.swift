import Testing
import WebUI

// the `WebUI` consumer contract for `ButtonStyleToken` and `.when(_:else:)`.
//
// this file imports `WebUI` alone — no `import WebUIWire` — so it proves the
// type, its statics and the `.when` door reach a consumer through the
// `@_exported import WebUIWire` in `WebUISharedCoreExport.swift`.
//
// three promises, pinned here:
//
// 1. `ButtonStyleToken` and its `.primary`/`.secondary` statics name the same
//    type from the consumer surface, and `.when` picks self or the fallback.
// 2. `.buttonStyle(.primary.when(_, else: .secondary))` type-checks at the
//    `some ButtonStyle` door and renders exactly the markup the chosen style's
//    own `.buttonStyle(...)` spelling renders.
// 3. the conditional token drives `buttonStyle` inside a `RenderContext`
//    render without trapping.

@Suite("button style token consumer")
struct ButtonStyleTokenConsumerTests {

	/// the class attribute value a token list spells.
	private func joinedClasses(_ tokens: [ControlClass]) -> String {
		tokens.map(\.cssClass).joined(separator: " ")
	}

	/// render a view through the framework's `RenderContext` door.
	private func render(_ view: some View) -> String {
		RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
	}

	// MARK: - the token is reachable from `import WebUI` alone

	@Test("a when-ternary on the consumer surface picks self or the fallback")
	func whenToken() {
		let on = ButtonStyleToken.primary.when(true, else: .secondary)
		let off = ButtonStyleToken.primary.when(false, else: .secondary)
		#expect(on == .primary)
		#expect(off == .secondary)
		#expect(on != off)
		#expect(on.controlClasses == [.button, .buttonPrimary])
		#expect(off.controlClasses == [.button, .buttonSecondary])
	}

	// MARK: - `.when` renders the chosen token's classes

	@Test("a conditional button style renders the chosen token's control classes")
	func conditionalRenderMatchesChosenStyle() {
		let onToken: ButtonStyleToken = .primary.when(true, else: .secondary)
		let offToken: ButtonStyleToken = .primary.when(false, else: .secondary)

		let primaryHTML = Button("Go") {}.buttonStyle(.primary).markup.html
		let secondaryHTML = Button("Go") {}.buttonStyle(.secondary).markup.html

		let onHTML = Button("Go") {}.buttonStyle(.primary.when(true, else: .secondary)).markup.html
		let offHTML = Button("Go") {}.buttonStyle(.primary.when(false, else: .secondary)).markup.html

		#expect(onHTML == primaryHTML)
		#expect(offHTML == secondaryHTML)
		#expect(onHTML.contains("class=\"\(joinedClasses(onToken.controlClasses))\""))
		#expect(offHTML.contains("class=\"\(joinedClasses(offToken.controlClasses))\""))
	}

	// MARK: - a `.when` token renders inside a `RenderContext`

	@Test("a conditional token drives buttonStyle in a RenderContext render without trapping")
	func conditionalTokenInRenderContext() {
		for condition in [true, false] {
			let token = ButtonStyleToken.primary.when(condition, else: .secondary)
			let html = render(Button("Go") {}.buttonStyle(.primary.when(condition, else: .secondary)))
			#expect(html.contains("class=\"\(joinedClasses(token.controlClasses))\""), "got: \(html)")
		}
		#expect(render(Button("Go") {}.buttonStyle(.primary.when(true, else: .secondary)))
			== render(Button("Go") {}.buttonStyle(.primary)))
		#expect(render(Button("Go") {}.buttonStyle(.primary.when(false, else: .secondary)))
			== render(Button("Go") {}.buttonStyle(.secondary)))
	}
}
