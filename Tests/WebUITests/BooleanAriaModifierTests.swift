import Testing
@testable import WebUI

// the boolean and aria shorthands.
//
// each shorthand is a *spelling* of an existing emitter — `flag(_:when:)` for the
// presence attributes, `aria(_:)` for the valued ones. these tests pin byte
// parity rather than the attribute text alone: a shorthand that grew its own
// emitter would drift the served bytes, which is the failure this family exists
// to make impossible.

@Suite("boolean and aria shorthands")
struct BooleanAriaModifierTests {

	@Test("every boolean shorthand emits the same bytes as flag(_:when:)")
	func booleanParity() {
		let bare = Div { Text("x") }
		let pairs: [(ViewNode, ViewNode)] = [
			(bare.disabled(), bare.flag(.disabled)),
			(bare.hidden(), bare.flag(.hidden)),
			(bare.readonly(), bare.flag(.readonly)),
			(bare.required(), bare.flag(.required)),
			(bare.checked(), bare.flag(.checked)),
			(bare.open(), bare.flag(.open)),
		]
		for (shorthand, flag) in pairs {
			#expect(shorthand.markup.html == flag.markup.html, "got: \(shorthand.markup.html)")
		}
	}

	@Test("a presence attribute is bare, never empty-valued")
	func presenceIsBare() {
		let html = Div { Text("x") }.disabled().markup.html
		#expect(html.contains(" disabled"), "got: \(html)")
		#expect(!html.contains("disabled=\"\""), "got: \(html)")
	}

	@Test("a false condition leaves the view untouched")
	func falseConditionIsNoOp() {
		let bare = Div { Text("x") }.markup.html
		#expect(Div { Text("x") }.disabled(false).markup.html == bare)
		#expect(Div { Text("x") }.hidden(false).markup.html == bare)
		#expect(Div { Text("x") }.checked(false).markup.html == bare)
	}

	@Test("the six shorthands are distinct attributes")
	func distinctAttributes() {
		#expect(Div { Text("x") }.disabled().markup.html.contains(" disabled"))
		#expect(Div { Text("x") }.hidden().markup.html.contains(" hidden"))
		#expect(Div { Text("x") }.readonly().markup.html.contains(" readonly"))
		#expect(Div { Text("x") }.required().markup.html.contains(" required"))
		#expect(Div { Text("x") }.checked().markup.html.contains(" checked"))
		#expect(Div { Text("x") }.open().markup.html.contains(" open"))
	}

	@Test("the aria sugars emit the same bytes as aria(_:)")
	func ariaParity() {
		let bare = Div { Text("x") }
		#expect(bare.ariaHidden().markup.html == bare.aria(.hidden(.yes)).markup.html)
		#expect(bare.ariaHidden(false).markup.html == bare.aria(.hidden(.no)).markup.html)
		#expect(bare.ariaExpanded(true).markup.html == bare.aria(.expanded(.yes)).markup.html)
		#expect(bare.ariaExpanded(false).markup.html == bare.aria(.expanded(.no)).markup.html)
		#expect(bare.ariaCurrent(.page).markup.html == bare.aria(.current(.page)).markup.html)
	}

	@Test("aria-hidden is always valued, unlike the bare hidden attribute")
	func ariaHiddenIsValued() {
		let on = Div { Text("x") }.ariaHidden().markup.html
		let off = Div { Text("x") }.ariaHidden(false).markup.html
		#expect(on.contains("aria-hidden=\"true\""), "got: \(on)")
		#expect(off.contains("aria-hidden=\"false\""), "got: \(off)")
		// the presence attribute and the aria attribute are different things
		#expect(!on.contains(" hidden"))
	}

	@Test("ariaCurrent honours its condition")
	func ariaCurrentConditional() {
		let bare = Div { Text("x") }.markup.html
		#expect(Div { Text("x") }.ariaCurrent(.page, when: false).markup.html == bare)
		#expect(Div { Text("x") }.ariaCurrent(.step).markup.html.contains("aria-current=\"step\""))
	}
}
