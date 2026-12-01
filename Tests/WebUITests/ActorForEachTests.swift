import Testing
@testable import WebUI

// `ForEach` assembles on the caller's isolation: the builder closure is
// non-escaping, so a loop inside an `actor` may read actor-isolated state.
// this file is the regression proof — the actor case below did not compile
// against the escaping `@Sendable` signature.

/// a row the actor hands to `ForEach`; it carries no isolation of its own.
private struct ForEachActorRow: Sendable {
	let label: String
	let highlighted: Bool
}

/// an actor whose rows, emphasis, and row builder are all isolated.
private actor ForEachActorStore {
	let rows: [ForEachActorRow]
	private let emphasis: String

	init(rows: [ForEachActorRow], emphasis: String) {
		self.rows = rows
		self.emphasis = emphasis
	}

	/// actor-isolated: reads `self.emphasis` while `ForEach` runs the closure.
	func row(_ item: ForEachActorRow) -> ViewNode {
		Div { Text(item.highlighted ? emphasis : item.label) }.viewNode
	}

	/// the regression: the closure calls an isolated method on `self`, which an
	/// escaping `@Sendable` closure could not do.
	func list() -> ForEach {
		ForEach(self.rows) { self.row($0) }
	}
}

/// `ForEach` over `ViewNode`: any sequence, a non-escaping body, one flat node.
@Suite("ForEach on ViewNode")
struct ActorForEachTests {
	@Test("an actor builds rows from its own isolated state")
	func actorBuildsRows() async {
		let store = ForEachActorStore(
			rows: [
				ForEachActorRow(label: "a", highlighted: false),
				ForEachActorRow(label: "b", highlighted: true),
			],
			emphasis: "B"
		)
		let node = await store.list()
		#expect(node.markup.html == "<div>a</div><div>B</div>")
	}

	@Test("a body may branch into different element types")
	func heterogeneousBodies() {
		let html = ForEach([true, false, true]) { flag in
			if flag {
				Div { Text("on") }
			} else {
				Text("off")
			}
		}.markup.html
		#expect(html == "<div>on</div>off<div>on</div>")
	}

	@Test("an enumerated sequence renders in order")
	func enumeratedInput() {
		let html = ForEach(["a", "b"].enumerated()) { pair in
			Text("\(pair.offset):\(pair.element);")
		}.markup.html
		#expect(html == "0:a;1:b;")
	}

	@Test("a dictionary renders its own entries")
	func dictionaryInput() {
		let single = ["k": "v"]
		let html = ForEach(single) { pair in
			Text("\(pair.key)=\(pair.value)")
		}.markup.html
		#expect(html == "k=v")
	}

	@Test("an array slice renders only its own elements")
	func arraySliceInput() {
		let slice = ["a", "b", "c", "d"][1..<3]
		#expect(ForEach(slice) { Text($0) }.markup.html == "bc")
	}

	@Test("an empty sequence is the empty block")
	func emptySequenceIsEmptyBlock() {
		let emptyLoop = Group {
			for _ in [String]() { Text("x") }
		}
		let emptyEach = ForEach([String]()) { Text($0) }
		#expect(emptyEach.markup.html == emptyLoop.markup.html)
		#expect(emptyEach.viewNode.isEmpty == emptyLoop.viewNode.isEmpty)
		#expect(emptyEach.viewNode.isEmpty)
	}

	@Test("the view is its node: one 24-byte node, nothing else")
	func layoutIsOneNode() {
		#expect(MemoryLayout<ViewNode>.size == 24)
		#expect(MemoryLayout<ForEach>.size == 24)
	}

	@Test("a string loop keeps the bytes the generic form produced")
	func stringBytes() {
		#expect(ForEach(["A", "B", "C"]) { Text($0) }.markup.html == "ABC")
	}
}
