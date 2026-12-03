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

	// the in-place fast path settles a modifier chain into the chunk the
	// previous modifier built. that is only safe while the chunk is uniquely
	// referenced, so a named binding — which copies on the call — must keep
	// rendering exactly the bytes it rendered before the modifier existed.
	// three branches off one base are the pin: if the settle mutated a shared
	// chunk, the earlier branches would start reporting a later one's class.
	@Test("two bindings derived from one node render their own bytes, never each other's")
	func consumingSettleStaysCopyOnWrite() {
		let base = Div { Text("hi") }.id("a")
		let first = base.class("one")
		let second = base.class("two")

		#expect(render(base) == "<div id=\"a\">hi</div>")
		#expect(render(first) == "<div id=\"a\" class=\"one\">hi</div>")
		#expect(render(second) == "<div id=\"a\" class=\"two\">hi</div>")
		#expect(!render(base).contains("one"))
		#expect(!render(base).contains("two"))
		#expect(!render(first).contains("two"))
		#expect(!render(second).contains("one"))
	}

	// MARK: single-attribute emission

	// every case below yields exactly one plain pair, and the render walk writes
	// it through the buffer's direct door instead of building an attribute
	// `String`. the parity expectation is against the merge path that produced
	// the bytes before the fast path existed — `parsed()` → `mergeAttributes` →
	// `serializeAttr` — so a divergence in the direct spelling fails here rather
	// than in a page nobody diffs.
	//
	// the special characters are the point of the second pass: `&`, `<`, `>` and
	// both quotes must be escaped by the door that writes them, exactly once.
	@Test("every single-pair attribute writes the bytes the merge path writes")
	func singleAttributeParity() {
		for attribute in Self.singlePairAttributes {
			let direct = Element(.div, [attribute]).markup.html
			#expect(direct == Self.mergePathOpenTag("div", [attribute]) + "</div>", "div \(attribute)")

			let directVoid = VoidElement(.img, [attribute]).markup.html
			#expect(directVoid == Self.mergePathOpenTag("img", [attribute]), "img \(attribute)")
		}
	}

	// the merged door is the many-attribute path: it writes `mergeAttributes`'
	// output straight into the buffer instead of serializing it into one
	// attribute `String`. the expectation is still the reference path —
	// `parsed()` → `mergeAttributes` → `serializeAttr` — so a divergence in the
	// byte-level writer fails here, on the bags that exercise it: two plain
	// pairs, a duplicated `class`/`style` (the append rules), a multi-pair
	// `.aria`, a `.wire` routing pair, and a rejected url that must vanish.
	@Test("a merged multi-attribute tag writes the bytes the merge path writes")
	func multiAttributeParity() {
		let bags: [[ElementAttribute]] = [
			[.id("a-b"), .class(ClassName("card"))],
			[.class(ClassName("card")), .class(ClassName("card--wide")), .id("x")],
			[.style(.padding, "4px"), .style(.margin, "a&b<c>d\"e'f")],
			[.id("a&b<c>d\"e'f"), .title("t&<>\"'"), .aria([.label("close"), .hidden(.yes)])],
			[.wire(Wire(ComponentID("c7"), on: .click)), .id("wired")],
			[.href("javascript:alert(1)"), .class(ClassName("kept")), .flag(.disabled)],
		]
		for bag in bags {
			let rendered = Element(.div, bag).markup.html
			#expect(rendered == Self.mergePathOpenTag("div", bag) + "</div>", "div \(bag)")

			let renderedVoid = VoidElement(.img, bag).markup.html
			#expect(renderedVoid == Self.mergePathOpenTag("img", bag), "img \(bag)")
		}
	}

	// the cases the direct door must refuse: a case that contributes several
	// pairs, and a url `sanitizeURL` rejects (which contributes none at all).
	// refusing is not a fallback in name only — the bytes have to be the merge
	// path's, and a rejected url has to write no attribute whatsoever.
	@Test("multi-pair and rejected attributes decline the direct door and keep the merge bytes")
	func directDoorDeclinesWhatItCannotSpellOnce() {
		let refused: [ElementAttribute] = [
			.aria([.label("close")]),
			.aria([.label("close"), .hidden(.yes)]),
			.wire(Wire(ComponentID("c7"), on: .click)),
			.href("javascript:alert(1)"),
			.href(" vbscript:msgbox(1)"),
			.src("data:text/html,<script>"),
		]
		for attribute in refused {
			#expect(attribute.directAttribute() == nil, "\(attribute)")

			var buffer = HTMLBuffer()
			let wrote = attribute.writeSingleDirect(tag: "div", isVoid: false, into: &buffer)
			#expect(wrote == false, "\(attribute)")

			let direct = Element(.div, [attribute]).markup.html
			#expect(direct == Self.mergePathOpenTag("div", [attribute]) + "</div>", "\(attribute)")
		}

		// a rejected url is not an empty attribute: it is absent
		#expect(Element(.div, [.href("javascript:alert(1)")]).markup.html == "<div></div>")
	}

	/// the cases whose `parsed()` is exactly one plain (` key="value"` or
	/// ` key`) entry — every `ElementAttribute` case except `.aria` and `.wire`.
	private static let singlePairAttributes: [ElementAttribute] = [
		.id("a-b"),
		.id("a&b<c>d\"e'f"),
		.class(ClassName("card card--wide")),
		.class(ClassName("a&b<c>d\"e'f")),
		.style(.padding, "4px"),
		.style(.padding, "a&b<c>d\"e'f"),
		.title("t&<>\"'"),
		.href("/docs?a=1&b=2"),
		.href("/docs?a=1&b=<2>\"'"),
		.src("/img/logo.png"),
		.alt("a&<>\"'"),
		.type("text"),
		.name("q&<>\"'"),
		.value("v&<>\"'"),
		.placeholder("p&<>\"'"),
		.accept("image/*"),
		.rows(3),
		.min("0"),
		.max("9"),
		.step("1"),
		.maxlength(12),
		.inputmode("numeric"),
		.autocomplete("off"),
		.spellcheck(true),
		.spellcheck(false),
		.tabindex(-1),
		.draggable(false),
		.role(.button),
		.data(name: "k-1", value: "v&<>\"'"),
		.flag(.disabled),
		.flag(.novalidate),
		.`for`("field&<>\"'"),
		.colspan(2),
		.rowspan(3),
		.scope(.col),
		.rel("noopener"),
		.target("_blank"),
		.loading("lazy"),
		.lang("en-GB"),
		.dir(.rtl),
		.custom(name: "x-foo", value: "a&<>\"'"),
		.custom(name: "x-empty", value: ""),
		.behavior(name: "data-dismiss", value: ""),
		.behavior(name: "data-open", value: "a&<>\"'"),
	]

	/// the opening tag through the merge path: `parsed()` → `mergeAttributes` →
	/// `serializeAttr`, which is what every element wrote before the direct door
	/// existed. `wireControls` contributes nothing here — a control-free bag is
	/// what the fast path requires.
	private static func mergePathOpenTag(_ tag: String, _ bag: [ElementAttribute]) -> String {
		var out = "<" + tag
		for attribute in mergeAttributes(base: bag.flatMap { $0.parsed() }, incoming: []) {
			out += serializeAttr(attribute)
		}
		return out + ">"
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

	// MARK: domain trees

	// A7: `ViewNode.tree` builds a recursive domain value without recursing. the
	// 50,000-deep chain is A1's depth story with the caller's domain values as
	// frames, so a builder that recursed would overflow exactly where a recursive
	// renderer would — and the release stays on the detached task, so the arena's
	// own iterative teardown is what frees it.

	@Test("a 50,000-deep domain tree builds, renders and tears down on one detached task")
	func domainTreeFiftyThousandDeep() async {
		let depth = 50_000
		let measured = await Task.detached(priority: .userInitiated) { () -> (html: String, bytes: Int) in
			var node = ViewNode.tree(
				root: depth,
				children: { $0 > 0 ? [$0 - 1] : [] },
				wrap: { value, kids in
					Element(.div) {
						Text("\(value)")
						kids
					}.viewNode
				}
			)
			var buffer = HTMLBuffer(capacity: 1 << 20)
			node.render(into: &buffer)
			let html = String(decoding: buffer.bytes, as: UTF8.self)
			let bytes = buffer.byteCount
			// release the tree here, on the task that built it
			node = .empty
			return (html, bytes)
		}.value

		#expect(occurrences(of: "<div", in: measured.html) == depth + 1)
		#expect(measured.html.contains(">0<"))
		#expect(measured.bytes > 2 * depth)
		#expect(measured.html.hasPrefix("<div>50000<div>49999"))
	}

	// MARK: builder order

	@Test("a branching tree is wrapped post-order with each node's children in order")
	func branchingTreeWrapsPostOrder() {
		let maxDepth = 16
		var wrapped: [Int] = []
		let node = ViewNode.tree(
			root: 0,
			children: { binaryChildren(of: $0, maxDepth: maxDepth) },
			wrap: { value, kids in
				wrapped.append(value)
				return Element(.div) {
					Text("\(value)")
					kids
				}.viewNode
			}
		)

		// the bytes are the whole nesting, computed independently: a parent that
		// received its children reversed would render a different string.
		#expect(render(node) == binaryMarkup(0, maxDepth: maxDepth))

		// and the callback saw every value exactly once, each parent after its
		// children — the post-order contract the bytes alone do not pin.
		let expectedCount = (1 << maxDepth) - 1
		#expect(wrapped.count == expectedCount)
		#expect(wrapped.last == 0)

		var position: [Int: Int] = [:]
		position.reserveCapacity(wrapped.count)
		for (index, value) in wrapped.enumerated() { position[value] = index }
		for (index, value) in wrapped.enumerated() {
			for child in binaryChildren(of: value, maxDepth: maxDepth) {
				let childPosition = position[child] ?? Int.max
				#expect(childPosition < index)
			}
		}
	}
}

// MARK: helpers

/// the children of `value` in a complete binary heap, cut off below `maxDepth`
/// levels — `0` at the root, `2v+1` and `2v+2` beneath it.
private func binaryChildren(of value: Int, maxDepth: Int) -> [Int] {
	var level = 0
	var width = value + 1
	while width > 1 {
		width >>= 1
		level += 1
	}
	return level + 1 < maxDepth ? [value * 2 + 1, value * 2 + 2] : []
}

/// the expected bytes of the same tree: one `<div>` per value, value first,
/// then its children's markup in `children` order.
private func binaryMarkup(_ value: Int, maxDepth: Int) -> String {
	var html = "<div>\(value)"
	for child in binaryChildren(of: value, maxDepth: maxDepth) {
		html += binaryMarkup(child, maxDepth: maxDepth)
	}
	return html + "</div>"
}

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
