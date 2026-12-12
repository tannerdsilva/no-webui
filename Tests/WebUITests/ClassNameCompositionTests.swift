import Testing
@testable import WebUI

// the conditional class list.
//
// `ClassName` is the only attribute that merges, so it is the only one a caller
// composes at the call site: a base list, plus a token that appears only when a
// condition holds. the slots are `ClassName?` so `ClassName.when` can drop one
// without the caller writing an `if` branch around the whole modifier.

/// a fixture vocabulary, the shape an app declares.
private enum CompositionClass: String, CSSClass {
	case row = "comp-row"
	case active = "comp-active"
}

@Suite("class name composition")
struct ClassNameCompositionTests {

	@Test("a conditional slot is dropped when its condition is false")
	func conditionalSlotDrops() {
		let on = true
		let off = false
		let composed = ClassName("base", .when(on, "on"), .when(off, "off"))
		#expect(composed.value == "base on")
	}

	@Test("a fully skipped list is the empty token")
	func fullySkippedIsEmpty() {
		let off = false
		#expect(ClassName(.when(off, "a"), .when(off, "b")).value.isEmpty)
		#expect(ClassName().value.isEmpty)
	}

	@Test("the String door still wins over the optional variadic")
	func stringDoorStillResolves() {
		// the compile probe: with `init(_ tokens: ClassName?...)` in scope, a
		// single literal must keep binding to `init(_ value: String)`. if it did
		// not, the literal would arrive as one optional slot and still read the
		// same here — so the pin is the whole framework's call sites compiling.
		let single = ClassName("solo")
		#expect(single.value == "solo")
		let typed: ClassName = "solo"
		#expect(typed == single)
	}

	@Test("a declared token is conditional through the CSSClass door")
	func declaredConditional() {
		let on = true
		let off = false
		#expect(ClassName.when(on, CompositionClass.row)?.value == "comp-row")
		#expect(ClassName.when(off, CompositionClass.row) == nil)
		#expect(ClassName("x", .when(on, CompositionClass.active)).value == "x comp-active")
	}

	@Test("the skipped list renders no class attribute")
	func skippedListRendersNothing() {
		let off = false
		// the composed list reaches the element through the typed attribute bag;
		// an all-skipped list contributes an empty bag, which is the view itself.
		let tokens = [ClassName.when(off, "a")].compactMap { $0 }
		let bare = Div { Text("x") }.markup.html
		let skipped = Div { Text("x") }.attributes(tokens.map { .class($0) }).markup.html
		#expect(skipped == bare)
		#expect(!skipped.contains("class="))
	}

	@Test("a conditional list keeps the tokens that survive")
	func conditionalListKeepsTokens() {
		let off = false
		let html = Div { Text("x") }
			.attributes([.class(ClassName("a", .when(off, "b"), "c"))])
			.markup.html
		#expect(html.contains("class=\"a c\""), "got: \(html)")
	}

	@Test("a conditional class honours its condition")
	func addClassConditional() {
		let html = Div(class: "own") { Text("x") }
			.attributes([.class(ClassName("on", .when(false, "off")))])
			.markup.html
		#expect(html.contains("class=\"own on\""), "got: \(html)")
		#expect(!html.contains("off"))
	}

	@Test("a conditional class merges into the content's own classes")
	func conditionalMerge() {
		let on = true
		let html = Div(class: "fixture-card") { Text("x") }
			.attributes([.class(ClassName(.when(on, CompositionClass.active)))])
			.markup.html
		#expect(html.contains("class=\"fixture-card comp-active\""), "got: \(html)")
	}
}
