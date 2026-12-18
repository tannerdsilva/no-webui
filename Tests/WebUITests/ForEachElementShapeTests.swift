import Testing
@testable import WebUI
import WebUIWire

/// every quoted `data-component-id` value in `html`, in document order.
private func componentIDs(in html: String) -> [String] {
	let marker = "data-component-id=\""
	var values: [String] = []
	var rest = html[...]
	while let start = rest.range(of: marker) {
		let after = rest[start.upperBound...]
		guard let end = after.firstIndex(of: "\"") else { break }
		values.append(String(after[..<end]))
		rest = after[end...].dropFirst()
	}
	return values
}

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
		#expect(type(of: each) == ForEach.self)
		#expect(each.markup.html == "012")
	}

	@Test("a multi-view body yields one node, never an array")
	func multiViewBodyIsOneNode() {
		let each = ForEach(0..<1) { i in
			Text("a")
			Div { Text("\(i)") }
		}
		#expect(type(of: each) == ForEach.self)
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

	// MARK: - loop salt

	@Test("two unkeyed ForEach rows with identical content render distinct wire ids")
	func unkeyedForEachSaltsByIdentityIndex() {
		let option = SelectOption(value: "a", label: "A")
		let node = ForEach(0..<2) { _ in
			Select(options: [option], onChange: { _ in })
		}
		let html = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			node.markup.html
		}
		let first = IDToken.root.child(0).child(0).domID
		let second = IDToken.root.child(1).child(0).domID
		#expect(first != second)
		#expect(html.contains("data-component-id=\"\(first)\""), "row 0 (salt 0) id missing: \(html)")
		#expect(html.contains("data-component-id=\"\(second)\""), "row 1 (salt 1) id missing: \(html)")
	}

	@Test("buildArray over two identical nodes salts each part by its index")
	func buildArraySaltsByIdentityIndex() {
		let option = SelectOption(value: "a", label: "A")
		let row = Select(options: [option], onChange: { _ in }).viewNode
		let node = ViewBuilder.buildArray([row, row])
		let html = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			node.markup.html
		}
		let first = IDToken.root.child(0).child(0).domID
		let second = IDToken.root.child(1).child(0).domID
		#expect(first != second)
		#expect(html.contains("data-component-id=\"\(first)\""), "part 0 (salt 0) id missing: \(html)")
		#expect(html.contains("data-component-id=\"\(second)\""), "part 1 (salt 1) id missing: \(html)")
	}

	@Test("a keyed ForEach salts by the key alone, never a second index salt")
	func keyedForEachSaltsByKeyOnly() {
		let option = SelectOption(value: "a", label: "A")
		let key = "alpha"
		let keyed = ForEach(["alpha"], id: \.self) { _ in
			Select(options: [option], onChange: { _ in })
		}
		let html = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			keyed.markup.html
		}
		let row = Select(options: [option], onChange: { _ in })
		let expected = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			row.viewNode.idScope(key: key).markup.html
		}
		#expect(html == expected, "keyed row differs from content(element).idScope(key:): \(html) vs \(expected)")

		let doubleSalted = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			row.viewNode.idScope(UInt64(0)).idScope(key: key).markup.html
		}
		#expect(html != doubleSalted, "keyed row carries an index salt before the key scope: \(html)")
		let indexOnly = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			row.viewNode.idScope(UInt64(0)).markup.html
		}
		#expect(html != indexOnly, "keyed row ignored its key and used the index: \(html)")
	}

	@Test("a keyed ForEach keeps each row's id across re-renders and a reorder")
	func keyedForEachIDsAreStable() {
		let option = SelectOption(value: "a", label: "A")
		func ids(_ rows: [String], keyed: Bool = true) -> [String] {
			let html = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
				if keyed {
					ForEach(rows, id: \.self) { _ in
						Select(options: [option], onChange: { _ in })
					}.markup.html
				} else {
					ForEach(rows) { _ in
						Select(options: [option], onChange: { _ in })
					}.markup.html
				}
			}
			return componentIDs(in: html)
		}
		let forward = ids(["alpha", "beta", "gamma"])
		#expect(forward.count == 3)
		#expect(Set(forward).count == 3)
		#expect(ids(["alpha", "beta", "gamma"]) == forward, "a keyed re-render minted different ids")
		let reordered = ids(["gamma", "alpha", "beta"])
		#expect(reordered == [forward[2], forward[0], forward[1]], "keyed ids moved with their positions: \(reordered)")

		let unkeyed = ids(["a", "a", "a"], keyed: false)
		#expect(unkeyed.count == 3)
		#expect(Set(unkeyed).count == 3, "identical unkeyed rows collided: \(unkeyed)")
	}

	@Test("idScope(UInt64(0)) is a real scope distinct from the parent")
	func zeroSaltIsARealScope() {
		let option = SelectOption(value: "a", label: "A")
		let node = Select(options: [option], onChange: { _ in }).viewNode
		let scoped = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			node.idScope(UInt64(0)).markup.html
		}
		let expected = IDToken.root.child(UInt64(0)).child(0).domID
		#expect(IDToken.root.child(0) != IDToken.root, "a zero salt must fold into a distinct child")
		#expect(scoped.contains("data-component-id=\"\(expected)\""), "scope 0 did not fold: \(scoped)")

		let bare = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			node.markup.html
		}
		#expect(bare != scoped)
		#expect(!bare.contains("data-component-id=\"\(expected)\""), "the unscoped parent minted the zero scope's id: \(bare)")
	}

	@Test("a ViewBuilder if/else salts each arm and an optional arm salts its presence")
	func branchHelpersSaltTheirArms() {
		let option = SelectOption(value: "a", label: "A")
		@ViewBuilder func branched(_ on: Bool) -> ViewNode {
			if on {
				Select(options: [option], onChange: { _ in })
			} else {
				Select(options: [option], onChange: { _ in })
			}
		}
		@ViewBuilder func optional(_ on: Bool) -> ViewNode {
			if on {
				Select(options: [option], onChange: { _ in })
			}
		}
		func render(_ node: ViewNode) -> String {
			RenderContext.$current.withValue(RenderContext(router: EventRouter())) { node.markup.html }
		}
		let plain = render(Select(options: [option], onChange: { _ in }).viewNode.idScope(11))

		let first = render(branched(true).idScope(11))
		#expect(first == render(branched(true).idScope(11)), "the same arm rendered two ids")
		let second = render(branched(false).idScope(11))
		#expect(first != second, "the two arms of one if/else collided")
		#expect(first != plain, "the if arm was not salted apart from its parent")
		#expect(second != plain, "the else arm was not salted apart from its parent")

		let present = render(optional(true).idScope(11))
		#expect(present == render(optional(true).idScope(11)), "the optional arm rendered two ids")
		#expect(present != plain, "the optional arm was not salted apart from its parent")
		#expect(render(optional(false).idScope(11)) == "", "an absent optional rendered bytes")
	}

	@Test("a ForEach is a flat group of rows with no wrapper element")
	func forEachIsAFlatGroupOfRows() {
		let textOnly = ForEach(0..<3) { i in Text("\(i)") }.viewNode.arenaOutline()
		#expect(textOnly.roots.count == 3, "expected three flat roots, got \(textOnly.roots.count)")
		#expect(textOnly.roots.map { textOnly.nodes[$0].content } == [.text("0"), .text("1"), .text("2")])

		let mixed = ForEach(0..<2) { i in
			Text("a")
			Div { Text("\(i)") }
		}.viewNode.arenaOutline()
		#expect(mixed.roots.count == 4, "expected four flat roots, got \(mixed.roots.count)")
		#expect(
			mixed.roots.map { mixed.nodes[$0].content } == [
				.text("a"), .element(tag: "div", void: false),
				.text("a"), .element(tag: "div", void: false),
			]
		)

		let empty = ForEach([Int](), id: \.self) { i in Text("\(i)") }.viewNode.arenaOutline()
		#expect(empty.isEmpty)
	}
}
