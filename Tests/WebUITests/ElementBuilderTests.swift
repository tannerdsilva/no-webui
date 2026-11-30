import Testing
@testable import WebUI

// A2: the builder is flat.
//
// every expression in an `@ElementBuilder` block collapses to one `ViewNode`,
// so a heterogeneous `if`/`else` needs no branch wrapper, a loop needs no
// repetition wrapper, and an empty block is `.empty`. the type of the block is
// `ViewNode` in every case — that is what keeps a page's builder depth at one
// regardless of how many branches or children it holds.

@Suite("flat element builder")
struct ElementBuilderTests {

	// MARK: - fixtures

	/// one branch a container, the other a leaf: the shape that used to need
	/// `buildEither` to unify two unrelated view types.
	@ElementBuilder
	private func branch(_ flag: Bool) -> ViewNode {
		if flag {
			Div { Text("yes") }
		} else {
			Text("no")
		}
	}

	@ElementBuilder
	private func several() -> ViewNode {
		Text("a")
		Text("b")
		Text("c")
	}

	@ElementBuilder
	private func loop(_ count: Int) -> ViewNode {
		for index in 0..<count {
			Text("\(index)")
		}
	}

	@ElementBuilder
	private func optional(_ flag: Bool) -> ViewNode {
		if flag {
			Text("present")
		}
	}

	@ElementBuilder
	private func nothing() -> ViewNode {}

	// MARK: - the pins

	@Test("a heterogeneous if/else collapses to one node and renders the taken branch")
	func heterogeneousBranch() {
		#expect(type(of: branch(true)) == ViewNode.self)
		#expect(type(of: branch(false)) == ViewNode.self)
		#expect(branch(true).markup.html == "<div>yes</div>")
		#expect(branch(false).markup.html == "no")
	}

	@Test("several expressions are one node, in source order")
	func severalExpressions() {
		#expect(type(of: several()) == ViewNode.self)
		#expect(several().markup.html == "abc")
	}

	@Test("a loop is one node, one part per iteration")
	func loopExpressions() {
		#expect(type(of: loop(3)) == ViewNode.self)
		#expect(loop(0).isEmpty)
		#expect(loop(0).markup.html == "")
		#expect(loop(3).markup.html == "012")
	}

	@Test("an if with no else is the node or the empty node")
	func optionalExpression() {
		#expect(optional(true).markup.html == "present")
		#expect(optional(false).isEmpty)
	}

	@Test("an empty block is the empty node")
	func emptyBlock() {
		#expect(nothing().isEmpty)
		#expect(nothing().markup.html == "")
	}
}
