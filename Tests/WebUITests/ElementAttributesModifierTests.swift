import Testing
import WebUICore

// `.attributes(_:)` settles a whole typed bag onto the view's root element in
// one `adding` pass: one chunk rewrite, no wrapper around an element subject,
// and the bag's entries in the caller's order.
//
// the one rule that is not just an append: `mergeAttributes` keeps the FIRST
// occurrence of a duplicate key, so a root that already names an id keeps it —
// and `stableID` must name that same id. a batch `.id` shadowed by the root's
// own id may not become the stable identity. the reverse holds for an
// unidentified root: the batch's first id is both emitted and stable.
//
// prove-it-fails: dropping the restored id from the wrapper leaves test (c)
// with `stableID == "second"` while the tag ships `id="first"`; skipping the
// empty-bag guard wraps an empty batch in a needless copy.

@Suite("element attributes modifier")
struct ElementAttributesModifierTests {

	// MARK: - the bag lands on one tag

	@Test("a batch appends every entry to the root tag in the bag's order")
	func batchAppendsInOrder() {
		let html = Element(.div) { Text("ok") }
			.attributes([.title("t"), .data(name: "x", value: "1")])
			.markup
			.html
		#expect(
			html == "<div title=\"t\" data-x=\"1\">ok</div>",
			"the batch did not land on the root tag in order: \(html)"
		)
	}

	@Test("the batch appends no wrapper: one opening and one closing div")
	func depthStaysOne() {
		let html = Element(.div) { Text("x") }.attributes([.title("t")]).markup.html
		#expect(occurrences(of: "<div", in: html) == 1, "the batch opened a second tag: \(html)")
		#expect(occurrences(of: "</div>", in: html) == 1, "the batch closed a second tag: \(html)")
	}

	// MARK: - stable id

	@Test("an id in the batch is emitted and becomes the stable id")
	func batchIDIsEmittedAndStable() {
		let node = Element(.div) { Text("x") }.attributes([.id("x")])
		#expect(node.markup.html == "<div id=\"x\">x</div>", "the batch id is missing: \(node.markup.html)")
		#expect(node.stableID == "x", "the batch id did not become the stable id: \(String(describing: node.stableID))")
	}

	@Test("a root id shadows a batch id, and the stable id names the id that ships")
	func rootIDShadowsTheBatchID() {
		let node = Element(.div, [.id("first")]) { Text("x") }.attributes([.id("second")])
		#expect(node.markup.html == "<div id=\"first\">x</div>", "the batch id replaced the root id: \(node.markup.html)")
		#expect(node.stableID == "first", "the stable id names a shadowed entry: \(String(describing: node.stableID))")
	}

	@Test("the first id in the batch is the one that ships and stays stable")
	func firstBatchIDWins() {
		let node = Element(.div) { Text("x") }.attributes([.id("first"), .title("t"), .id("second")])
		#expect(
			node.markup.html == "<div id=\"first\" title=\"t\">x</div>",
			"the batch ids did not fold first-wins: \(node.markup.html)"
		)
		#expect(node.stableID == "first", "the stable id names a shadowed entry: \(String(describing: node.stableID))")
	}

	// MARK: - the empty bag

	@Test("an empty batch is the undecorated node")
	func emptyBatchIsTheUndecoratedNode() {
		let plain = Element(.div, [.id("p")]) { Text("x") }
		let decorated = plain.attributes([])
		#expect(decorated.markup.html == plain.markup.html, "the empty batch moved the bytes")
		#expect(decorated.stableID == plain.viewNode.stableID, "the empty batch moved the stable id")

		let identified = Element(.div) { Text("x") }.id("y")
		let untouched = identified.attributes([])
		#expect(untouched.markup.html == identified.markup.html, "the empty batch moved an identified node's bytes")
		#expect(untouched.stableID == "y", "the empty batch dropped a stable id")
	}

	// MARK: - the merge rules

	@Test("a batch class appends to the root's class list")
	func batchClassAppends() {
		let html = Element(.div, [.class(ClassName("a"))]) { Text("x") }
			.attributes([.class(ClassName("b"))])
			.markup
			.html
		#expect(html.contains("class=\"a b\""), "the batch class did not append: \(html)")
	}

	@Test("a batch style appends its declaration to the root's style")
	func batchStyleAppends() {
		let html = Element(.div, [.style(.color, "red")]) { Text("x") }
			.attributes([.style(.padding, "4px")])
			.markup
			.html
		#expect(html.contains("style=\"color: red; padding: 4px;\""), "the batch style did not append: \(html)")
	}

	// MARK: - copy on write

	@Test("the batch copies before it writes: the source node keeps its bytes")
	func theBatchDoesNotMutateTheSource() {
		let base = Element(.div) { Text("x") }
		let decorated = base.attributes([.title("t")])
		#expect(base.markup.html == "<div>x</div>", "the source node changed: \(base.markup.html)")
		#expect(decorated.markup.html == "<div title=\"t\">x</div>", "the derived node lost the batch: \(decorated.markup.html)")
	}

	// MARK: - content with no element

	@Test("a batch on text wraps once in a span carrying the attributes")
	func textRootWrapsOnce() {
		let html = Text("x").attributes([.title("t")]).markup.html
		#expect(html == "<span title=\"t\">x</span>", "the text root did not settle into one span: \(html)")
	}
}

private func occurrences(of needle: String, in haystack: String) -> Int {
	haystack.components(separatedBy: needle).count - 1
}
