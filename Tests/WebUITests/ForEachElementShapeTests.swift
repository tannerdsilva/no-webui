import Testing
@testable import WebUI

/// `ForEach`'s element is one concrete value, not `[any View]`.
///
/// since A2 that value is the builder's product, `ViewNode`: the element is one
/// node per row, never an array and never a per-row wrapper. the pins stay
/// compile-time — an element that reverted to an array stops type-checking
/// here — so the regression surfaces as a build error rather than a silent
/// existential box.
@Suite("ForEach element shape")
struct ForEachElementShapeTests {
	@Test("the element is the builder's product for the body")
	func elementIsConcrete() {
		let each = ForEach(0..<3) { i in Text("\(i)") }
		// a single-view body yields one node — no array, no per-row wrapper
		#expect(type(of: each) == ForEach<Range<Int>, ViewNode>.self)
		#expect(each.markup.html == "012")
	}

	@Test("a multi-view body yields one node, never an array")
	func multiViewBodyIsOneNode() {
		let each = ForEach(0..<1) { i in
			Text("a")
			Div { Text("\(i)") }
		}
		#expect(type(of: each) == ForEach<Range<Int>, ViewNode>.self)
	}

	@Test("an if/else body composes without an array")
	func conditionalBody() {
		let on = true
		let html = ForEach(0..<2) { i in
			if on { Text("a") } else { Text("b") }
			Text("\(i)")
		}.markup.html
		#expect(html == "a0a1")
	}

	@Test("a for loop inside a body stays homogeneous")
	func loopBody() {
		let html = ForEach(0..<2) { i in
			for j in 0..<2 { Text("\(i)\(j)") }
		}.markup.html
		#expect(html == "00011011")
	}

	@Test("a multi-view body keeps its bytes")
	func multiViewBody() {
		let html = ForEach(0..<2) { i in
			Text("a")
			Div { Text("\(i)") }
		}.markup.html
		#expect(html == "a<div>0</div>a<div>1</div>")
	}

	@Test("an optional body counts no children")
	func optionalAbsentBody() {
		let show = false
		let html = ForEach(0..<2) { _ in
			if show { Text("x") }
			Text("y")
		}.markup.html
		#expect(html == "yy")
	}
}
