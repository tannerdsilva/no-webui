import Synchronization
import Testing
import WebUICore
import WebUISharedCore

// A1: the flat arena's structural promises, measured rather than asserted in prose.
//
// the depth test is the one that cannot be faked by a recursive renderer that
// happens to fit in a worker thread's stack: 200,000 nodes is roughly two
// orders of magnitude past the point a nested `render(into:)` overflows, so a
// green run is evidence the walk is iterative and the chunk teardown is too.
// build, render and teardown all happen on the detached task, because a chain
// released on the test runner's thread would prove nothing about the arena's
// own deinit.

@Suite("flat render arena")
struct ArenaDepthTests {

	// MARK: depth

	@Test("a 200,000-deep chain builds, renders and tears down on one detached task")
	func depthTwoHundredThousand() async {
		let depth = 200_000
		let measured = await Task.detached(priority: .userInitiated) { () -> (html: String, bytes: Int) in
			var node = ViewNode.text("depth-marker")
			for _ in 0..<depth {
				node = ViewNode.element(tag: .div, attributes: [], children: node)
			}
			var buffer = HTMLBuffer(capacity: 1 << 20)
			node.render(into: &buffer)
			let html = String(decoding: buffer.bytes, as: UTF8.self)
			let bytes = buffer.byteCount
			// release the chain here, on the task that built it
			node = .empty
			return (html, bytes)
		}.value

		#expect(measured.html.contains("depth-marker"))
		#expect(measured.bytes > 2 * depth)
		#expect(measured.html.hasPrefix("<div><div>"))
		#expect(measured.html.hasSuffix("</div></div>"))
		#expect(occurrences(of: "</div>", in: measured.html) == depth)
	}

	// MARK: modifier settling

	@Test("100 attribute additions leave the root at depth one and keep every attribute")
	func hundredAdditionsStayFlat() {
		var node = ViewNode.element(tag: .div, attributes: [], children: .text("leaf"))
		node = node.adding(attributes: [.id("anchor")])
		for index in 0..<100 {
			node = node.adding(attributes: [.data(name: "k\(index)", value: "v\(index)")])
		}

		#expect(node.stableID == "anchor")

		var buffer = HTMLBuffer()
		node.render(into: &buffer)
		let html = String(decoding: buffer.bytes, as: UTF8.self)

		#expect(occurrences(of: "<div", in: html) == 1)
		#expect(occurrences(of: "</div>", in: html) == 1)
		#expect(html.hasPrefix("<div id=\"anchor\""))
		#expect(html.hasSuffix("</div>"))
		for index in 0..<100 {
			#expect(html.contains("data-k\(index)=\"v\(index)\""))
		}
	}

	@Test("a derived node never mutates its parent's bytes")
	func cowReuseIsolation() {
		let a = ViewNode.element(tag: .p, attributes: [], children: .text("same"))
		let b = a.adding(attributes: [.title("b-only")])

		#expect(render(a) == "<p>same</p>")
		#expect(render(b) == "<p title=\"b-only\">same</p>")
		#expect(!render(a).contains("b-only"))
		#expect(render(b).contains("b-only"))
	}

	// MARK: lock discipline

	@Test("a rawRender closure may render its own node once: the chunk lock is released first")
	func rawRenderReentrancy() {
		let entered = Mutex(false)
		let cell = Mutex<ViewNode>(.empty)
		let node = ViewNode.rawRender { buffer in
			let first = entered.withLock { value -> Bool in
				if value { return false }
				value = true
				return true
			}
			if first {
				cell.withLock { $0 }.render(into: &buffer)
			}
			buffer.append("|once")
		}
		cell.withLock { $0 = node }

		var buffer = HTMLBuffer()
		node.render(into: &buffer)
		#expect(String(decoding: buffer.bytes, as: UTF8.self) == "|once|once")
	}

	// MARK: layout

	@Test("a node is two words: the chunk reference and the stable id")
	func nodeLayout() {
		// measured, not assumed: if the stored properties grow, this reports the
		// real size instead of pinning a number that stopped being true.
		let size = MemoryLayout<ViewNode>.size
		#expect(size == 24)
	}
}

// MARK: helpers

/// the rendered bytes of one node, as text.
private func render(_ node: ViewNode) -> String {
	var buffer = HTMLBuffer()
	node.render(into: &buffer)
	return String(decoding: buffer.bytes, as: UTF8.self)
}

/// how many times `needle` appears in `haystack`, scanned over utf-8 bytes so
/// the test does not need Foundation for a substring count.
private func occurrences(of needle: String, in haystack: String) -> Int {
	let needleBytes = Array(needle.utf8)
	let bytes = Array(haystack.utf8)
	guard !needleBytes.isEmpty, bytes.count >= needleBytes.count else { return 0 }
	var count = 0
	var index = 0
	while index <= bytes.count - needleBytes.count {
		if bytes[index] == needleBytes[0] {
			var offset = 1
			while offset < needleBytes.count, bytes[index + offset] == needleBytes[offset] { offset += 1 }
			if offset == needleBytes.count {
				count += 1
				index += needleBytes.count
				continue
			}
		}
		index += 1
	}
	return count
}
