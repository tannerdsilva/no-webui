#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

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
			[.id("a-b"), .class(ClassName(ArenaClass.card))],
			[.class(ClassName(ArenaClass.card)), .class(ClassName(ArenaClass.cardWide)), .id("x")],
			[.style(.padding, "4px"), .style(.margin, "a&b<c>d\"e'f")],
			[.id("a&b<c>d\"e'f"), .title("t&<>\"'"), .aria([.label("close"), .hidden(.yes)])],
			[.wire(Wire(ComponentID(seed: "c7"), on: .click)), .id("wired")],
			[.href("javascript:alert(1)"), .class(ClassName(ArenaClass.kept)), .flag(.disabled)],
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
			.wire(Wire(ComponentID(seed: "c7"), on: .click)),
			.href("javascript:alert(1)"),
			.href(" vbscript:msgbox(1)"),
			.src("data:text/html,<script>"),
			// the audited escape hatch refuses a key the attribute grammar cannot
			// carry: escaping a value cannot stop a key from opening a second
			// attribute, so the pair is dropped rather than shipped.
			.unsafeCustom(name: "x onmouseover=alert(1)", value: "y"),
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
	/// ` key`) entry — every `ElementAttribute` case the direct door can spell,
	/// including the 10.0 typed doors (`styled`, `sheetClass`, `inputType`,
	/// `buttonType`, `unsafeCustom`). `.aria` and `.wire` contribute several
	/// pairs and a rejected url contributes none, so those take the merge path
	/// and are pinned by the two tests around this one.
	private static let singlePairAttributes: [ElementAttribute] = [
		.id("a-b"),
		.id("a&b<c>d\"e'f"),
		.class(ClassName(ArenaClass.card)),
		.class(ClassName(ArenaClass.cardWide)),
		.class(ClassName([ArenaClass.card, ArenaClass.cardWide])),
		.class(ClassName(ArenaClass.escaped)),
		.style(.padding, "4px"),
		.style(.padding, "a&b<c>d\"e'f"),
		// the typed doors 10.0 added: one plain pair each, same bytes as the
		// string spelling they replace.
		.styled(Style([.padding(2)])),
		.sheetClass(SheetClass.card),
		.inputType(.email),
		.buttonType(.submit),
		.unsafeCustom(name: "x-probe", value: "a&<>\"'"),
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

	// MARK: scaling

	// the latent O(M^2): `adding` used to build `attrs + attributes`, and the
	// arrays the case pattern bound were still owned by the node sitting in
	// `payload.nodes[index]`, so `+` copied the whole bag every time — a chain
	// of M modifiers copied M/2 attributes per step. the pin is a ratio, not a
	// budget: 16,000 attributes should cost about four times what 4,000 costs,
	// while a quadratic chain reads ~16x. each size is the minimum of three
	// passes, because one sample on a loaded box can read double. the passes
	// are timed in thread CPU seconds, not wall time, so descheduling under
	// parallel load does not move the ratio. the step is 4k->16k (not 1k->4k)
	// because the 1,000-attribute sample runs in under 2 ms and its run-to-run
	// spread alone carried the ratio from 3.2x to 6.0x.
	@Test("16,000 attribute additions on one node stay at depth one and scale linearly")
	func attributeChainScalesLinearly() {
		let baseline = Self.attributeChainSample(count: 4_000)
		let scaled = Self.attributeChainSample(count: 16_000)
		let ratio = scaled.best / baseline.best
		print("attribute chain — 4,000: \(baseline.runs)s, 16,000: \(scaled.runs)s, ratio \(ratio)x")
		// 8.0 is the geometric midpoint of linear (4x) and quadratic (16x),
		// the farthest a bound can sit from both; at 6.0 a contended full-suite
		// pass on the ~5 ms baseline still crossed the line once in ~8 runs.
		#expect(ratio <= 8.0, "16,000 attributes cost \(ratio)x the 4,000-attribute chain (bound 8.0x)")

		let html = render(scaled.output)
		// depth one: one open tag, one close tag, no wrapper per modifier
		#expect(occurrences(of: "<div", in: html) == 1)
		#expect(occurrences(of: "</div>", in: html) == 1)
		#expect(html.hasPrefix("<div data-k0=\"v0\" data-k1=\"v1\""))
		// and every one of the 16,000 survived the appends
		#expect(occurrences(of: "data-k", in: html) == 16_000)
		#expect(html.contains("data-k15999=\"v15999\""))
	}

	// the width story: a list of N siblings is one chunk of N nodes, so both
	// the splice in `group` and the render walk must stay linear in N. 50,000
	// rows against 10,000 is a 5x size step; the bound leaves room for
	// allocator and buffer-growth noise on a shared machine.
	@Test("50,000 sibling rows build and render in linear time")
	func siblingWidthScalesLinearly() {
		let baseline = Self.siblingWidthSample(rows: 10_000)
		let scaled = Self.siblingWidthSample(rows: 50_000)
		let ratio = scaled.best / baseline.best
		print("sibling width — 10,000: \(baseline.runs)s, 50,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 7.0, "50,000 rows cost \(ratio)x the 10,000-row list (bound 7.0x)")

		let html = String(decoding: scaled.output, as: UTF8.self)
		#expect(occurrences(of: "<li", in: html) == 50_000)
		#expect(occurrences(of: "</li>", in: html) == 50_000)
		#expect(html.hasPrefix("<li class=\"row\">row-0</li>"))
		#expect(html.hasSuffix("<li class=\"row\">row-49999</li>"))
	}

	// MARK: styled depth + harvest

	// the three transparent nodes are the typed-style surface's containers: a
	// `.styleScope` catalog, a `.styleContext` every hundred levels, elements in
	// between. 200,000 nodes is A1's depth story with styles on it — a walk that
	// recursed per context frame would overflow exactly where a recursive
	// renderer would, and the harvest must ride the same pass: a second walk
	// would double the depth cost as well as the bytes scanned.
	@Test("a 200,000-deep styled, scoped and context-bearing chain renders and harvests on one detached task")
	func styledDepthTwoHundredThousand() async {
		let depth = 200_000
		let measured = await Task.detached(priority: .userInitiated) { () -> (html: String, bytes: Int, rules: Int, css: String) in
			var node = ViewNode.text("depth-marker")
			for level in 0..<depth {
				if level % 100 == 0 {
					node = ViewNode.styleContext(
						InheritedStyleContext(controlSize: ControlSize.md.wireIndex),
						children: node
					)
				} else {
					node = ViewNode.element(tag: .div, children: node)
				}
			}
			node = ViewNode.styleScope(Self.depthStyles, children: node)
			var buffer = HTMLBuffer(capacity: 1 << 20)
			var manifest: DocumentManifest? = DocumentManifest()
			node.render(into: &buffer, harvesting: &manifest)
			let html = String(decoding: buffer.bytes, as: UTF8.self)
			let bytes = buffer.byteCount
			let rules = manifest?.compiledStyles.ruleCount ?? 0
			let css = manifest?.compiledStyles.css ?? ""
			// release the chain here, on the task that built it
			node = .empty
			return (html, bytes, rules, css)
		}.value

		// the transparent nodes write no bytes: one `<div>` per element level,
		// none for the 2,000 contexts and none for the scope.
		let contextCount = (depth + 99) / 100
		#expect(measured.html.contains("depth-marker"))
		#expect(measured.html.hasPrefix("<div>"))
		#expect(measured.html.hasSuffix("</div>"))
		#expect(occurrences(of: "<div>", in: measured.html) == depth - contextCount)
		#expect(occurrences(of: "</div>", in: measured.html) == depth - contextCount)
		#expect(measured.bytes > 2 * depth)

		// the harvest rode the same pass and compiled the scope's two styles.
		#expect(measured.rules == 2)
		#expect(measured.css.hasPrefix("@layer webui, webui.utilities, host;@layer host{"))
		#expect(occurrences(of: ".w-", in: measured.css) == 2)
	}

	// the depth ratio: 40,000 styled levels against 10,000 is a 4x size step, so
	// a linear walk reads ~4x and a per-level copy or a second pass reads far
	// more. each size is the minimum of three passes, because one sample on a
	// loaded box can read double.
	@Test("a styled chain's fused render and harvest scale linearly in depth")
	func styledDepthScalesLinearly() {
		let baseline = Self.styledDepthSample(depth: 10_000)
		let scaled = Self.styledDepthSample(depth: 40_000)
		let ratio = scaled.best / baseline.best
		print("styled depth — 10,000: \(baseline.runs)s, 40,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 6.0, "40,000 styled levels cost \(ratio)x the 10,000-level chain (bound 6.0x)")
		#expect(scaled.rules == 2)

		// and the shape survived: one element per level, no wrapper per context
		let contextCount = (40_000 + 99) / 100
		#expect(occurrences(of: "<div>", in: scaled.html) == 40_000 - contextCount)
	}

	// the width story with styles: every one of N rows carries six stacked
	// styles, and the sheet must hold six rules — not 6 × N. the dedupe is by
	// `Style.token`, so the 300,000 style records a 50,000-row body harvests
	// collapse to the six distinct classes it can address.
	@Test("50,000 rows carrying six stacked styles compile exactly six rules and scale linearly")
	func styledWidthCompilesSixRules() {
		let baseline = Self.styledWidthSample(rows: 10_000)
		let scaled = Self.styledWidthSample(rows: 50_000)
		let ratio = scaled.best / baseline.best
		print("styled width — 10,000: \(baseline.runs)s, 50,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 7.0, "50,000 styled rows cost \(ratio)x the 10,000-row list (bound 7.0x)")

		#expect(scaled.rules == 6)
		#expect(occurrences(of: ".w-", in: scaled.css) == 6)
		#expect(scaled.html.hasPrefix("<li class=\"row\">row-0</li>"))
		#expect(scaled.html.hasSuffix("<li class=\"row\">row-49999</li>"))
		#expect(occurrences(of: "<li", in: scaled.html) == 50_000)
	}

	// MARK: harvest facts

	// what the walk records besides styles: the island descriptors (instead of a
	// `data-webui-island="…"` regex over the body), the framework-markup flags
	// (instead of `body.contains("class=\"icon\")`), and the style-token byte
	// emitter (instead of a `String` per element). the plain door must render
	// the same bytes, which is what makes the manifest an observation rather
	// than a second rendering.
	@Test("the fused walk records islands and framework markup, and emits token bytes without a body scan")
	func harvestRecordsIslandsAndFrameworkMarkup() {
		let island = IslandDescriptor(name: "counter", capabilities: [.domOps])
		let body = ViewNode.element(
			tag: .div,
			attributes: [.class(ClassName([ArenaClass.card, ArenaClass.icon, ArenaClass.buttonPrimary, ArenaClass.hostOwn]))],
			children: ViewNode.group([
				ViewNode.islandMount(island, argsJSON: "{\"n\":1}", resize: true, children: .text("fallback")),
				ViewNode.islandMount(island, children: .text("second")),
			])
		)

		var buffer = HTMLBuffer()
		var manifest: DocumentManifest? = DocumentManifest()
		body.render(into: &buffer, harvesting: &manifest)
		guard let harvested = manifest else {
			Issue.record("the walk recorded no manifest")
			return
		}

		let html = String(decoding: buffer.bytes, as: UTF8.self)
		#expect(html == "<div class=\"card icon button--primary host-own\">fallbacksecond</div>")
		#expect(harvested.usesIcons)
		#expect(harvested.usesDesignSystem)

		// two mounts of one island are one descriptor: capabilities union, the
		// resize flag from the mount that asked for it.
		#expect(harvested.islands.count == 1)
		#expect(harvested.islands.first?.name == "counter")
		#expect(harvested.islands.first?.entryURL == "/__assets/webui-counter.wasm")
		#expect(harvested.islands.first?.capabilities.contains(.domOps) == true)
		#expect(harvested.islands.first?.resizes == true)

		// the outline is transparent about them too: one element, two texts.
		let outline = body.arenaOutline()
		#expect(outline.nodes.count == 3)
		#expect(outline.roots.count == 1)

		// the plain door renders exactly the same bytes with no manifest at all
		var plain = HTMLBuffer()
		body.render(into: &plain)
		#expect(plain.bytes == buffer.bytes)

		// a host's own class names grant neither flag
		var hostBuffer = HTMLBuffer()
		var hostManifest: DocumentManifest? = DocumentManifest()
		ViewNode.element(tag: .div, attributes: [.class(ClassName(ArenaClass.hostOwn))], children: .text("x"))
			.render(into: &hostBuffer, harvesting: &hostManifest)
		let hostRecord = hostManifest ?? DocumentManifest()
		#expect(!hostRecord.usesIcons)
		#expect(!hostRecord.usesDesignSystem)
		#expect(hostRecord.islands.isEmpty)

		// the token emitter writes the ten class bytes `cssClass` spells, with no
		// `String` built on the way
		var scratch: [UInt8] = []
		var tokenBuffer = HTMLBuffer()
		for style in Self.rowStyles { style.token.appendClassBytes(to: &tokenBuffer, scratch: &scratch) }
		#expect(String(decoding: tokenBuffer.bytes, as: UTF8.self) == Self.rowStyles.map(\.token.cssClass).joined())
		#expect(tokenBuffer.byteCount == Self.rowStyles.count * 10)
		// one StyleToken is 8 bytes: the class name is derived, never stored
		#expect(MemoryLayout<StyleToken>.size == 8)
	}

	// a `WebUIIcon` writes its own `<svg class="icon …">` into the buffer, so no
	// attribute bag carries the class and the walk never saw it: `usesIcons` —
	// the fact the "framework markup without stylesheet" diagnostic reads — was
	// false for every typed page whose only icon was the component. the icon
	// declares the mark its bytes carry; the bytes themselves do not move.
	@Test("a page whose only icon is WebUIIcon reports usesIcons")
	func webUIIconMarksTheManifest() {
		let document = WebUIDocument(
			body: WebUIIcon(.check).viewNode,
			title: "icon",
			includeRuntime: false,
			stylesheetURL: nil
		)

		#expect(document.harvestedManifest.usesIcons, "the icon's class was invisible to the walk")
		#expect(document.harvestedManifest.usesDesignSystem, "an icon is the framework's own component class")
		#expect(
			document.markup.html.contains("<svg class=\"icon icon--md\""),
			"the claim changed the bytes: \(document.markup.html)"
		)

		// a page with no icon still reports neither flag
		let plain = WebUIDocument(body: .text("x"), title: "plain", includeRuntime: false, stylesheetURL: nil)
		#expect(!plain.harvestedManifest.usesIcons)
		#expect(!plain.harvestedManifest.usesDesignSystem)
	}

	/// one scaling measurement: every pass's thread CPU seconds, the best
	/// (minimum) of them, and what the last pass produced.
	private struct Sample<Output> {
		let best: Double
		let runs: [Double]
		let output: Output
	}

	/// time `count` attribute additions on one element, `runs` times over.
	///
	/// each step hands the node on as `consuming` — the ownership transfer a
	/// modifier chain performs — so the arena can settle the addition into the
	/// chunk the previous step built. a plain `node = node.adding(...)` loop
	/// leaves the caller's own reference alive for the duration of the call, so
	/// the settle cannot prove the chunk is unshared and copies it instead; that
	/// shape is O(M^2) in every build and cannot pin anything.
	private static func attributeChainSample(count: Int, runs: Int = 3) -> Sample<ViewNode> {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var last = ViewNode.empty
		for _ in 0..<runs {
			var node = ViewNode.element(tag: .div, attributes: [], children: .text("leaf"))
			let t0 = threadCPUSeconds()
			for index in 0..<count {
				node = Self.settleOne(consume node, index)
			}
			let elapsed = threadCPUSeconds() - t0
			last = node
			samples.append(elapsed)
		}
		return Sample(best: samples.min() ?? .infinity, runs: samples, output: last)
	}

	/// one attribute addition, through a consuming parameter.
	private static func settleOne(_ node: consuming ViewNode, _ index: Int) -> ViewNode {
		node.adding(attributes: [.data(name: "k\(index)", value: "v\(index)")])
	}

	/// time building and rendering `rows` sibling list items, `runs` times over.
	private static func siblingWidthSample(rows: Int, runs: Int = 3) -> Sample<[UInt8]> {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var last: [UInt8] = []
		for _ in 0..<runs {
			var buffer = HTMLBuffer(capacity: 1 << 16)
			let t0 = threadCPUSeconds()
			do {
				var parts: [ViewNode] = []
				parts.reserveCapacity(rows)
				for index in 0..<rows {
					parts.append(ViewNode.element(
						tag: .li,
						attributes: [.class(ClassName(ArenaClass.row))],
						children: .text("row-\(index)")
					))
				}
				ViewNode.group(parts).render(into: &buffer)
			}
			let elapsed = threadCPUSeconds() - t0
			last = buffer.bytes
			samples.append(elapsed)
		}
		return Sample(best: samples.min() ?? .infinity, runs: samples, output: last)
	}

	// MARK: styled samples

	/// one styled measurement: the best pass, every pass, and what the last one
	/// rendered and compiled.
	private struct StyledSample {
		let best: Double
		let runs: [Double]
		let html: String
		let css: String
		let rules: Int
	}

	/// the two styles the depth chain's scope declares.
	private static let depthStyles: [Style] = [
		Style([.padding(2)]),
		Style([.margin(2)]),
	]

	/// six distinct styles a row can stack: six declarations, six tokens.
	private static let rowStyles: [Style] = [
		Style([.padding(2)]),
		Style([.backgroundColor(.backgroundRaised)]),
		Style([.cornerRadius(.md)]),
		Style([.display(.flex)]),
		Style([.margin(2)]),
		Style([.color(.text)]),
	]

	/// time a styled chain's build, fused render and harvest, `runs` times over.
	///
	/// the chain is the depth shape with the typed-style containers in it: a
	/// `.styleScope` at the root and a `.styleContext` every hundred levels. the
	/// release rides the measured block, so the teardown the arena owns is part
	/// of the cost the ratio covers.
	private static func styledDepthSample(depth: Int, runs: Int = 3) -> StyledSample {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var lastHTML = ""
		var lastCSS = ""
		var lastRules = 0
		for _ in 0..<runs {
			var buffer = HTMLBuffer(capacity: 1 << 18)
			var manifest: DocumentManifest? = DocumentManifest()
			let t0 = threadCPUSeconds()
			var chain = ViewNode.text("depth-marker")
			for level in 0..<depth {
				if level % 100 == 0 {
					chain = ViewNode.styleContext(
						InheritedStyleContext(controlSize: ControlSize.md.wireIndex),
						children: chain
					)
				} else {
					chain = ViewNode.element(tag: .div, children: chain)
				}
			}
			chain = ViewNode.styleScope(depthStyles, children: chain)
			chain.render(into: &buffer, harvesting: &manifest)
			chain = .empty
			let elapsed = threadCPUSeconds() - t0
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			lastCSS = manifest?.compiledStyles.css ?? ""
			lastRules = manifest?.compiledStyles.ruleCount ?? 0
			samples.append(elapsed)
		}
		return StyledSample(
			best: samples.min() ?? .infinity,
			runs: samples,
			html: lastHTML,
			css: lastCSS,
			rules: lastRules
		)
	}

	/// time building and rendering `rows` rows that each stack six styles, `runs`
	/// times over.
	private static func styledWidthSample(rows: Int, runs: Int = 3) -> StyledSample {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var lastHTML = ""
		var lastCSS = ""
		var lastRules = 0
		for _ in 0..<runs {
			var buffer = HTMLBuffer(capacity: 1 << 18)
			var manifest: DocumentManifest? = DocumentManifest()
			let t0 = threadCPUSeconds()
			do {
				var parts: [ViewNode] = []
				parts.reserveCapacity(rows)
				for index in 0..<rows {
					parts.append(ViewNode.styleScope(
						rowStyles,
						children: ViewNode.element(
							tag: .li,
							attributes: [.class(ClassName(ArenaClass.row))],
							children: .text("row-\(index)")
						)
					))
				}
				var list = ViewNode.group(parts)
				list.render(into: &buffer, harvesting: &manifest)
				list = .empty
			}
			let elapsed = threadCPUSeconds() - t0
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			lastCSS = manifest?.compiledStyles.css ?? ""
			lastRules = manifest?.compiledStyles.ruleCount ?? 0
			samples.append(elapsed)
		}
		return StyledSample(
			best: samples.min() ?? .infinity,
			runs: samples,
			html: lastHTML,
			css: lastCSS,
			rules: lastRules
		)
	}

	// MARK: layout

	@Test("a node is two words: the chunk reference and the stable id")
	func nodeLayout() {
		// measured, not assumed: if the stored properties grow, this reports the
		// real size instead of pinning a number that stopped being true.
		let size = MemoryLayout<ViewNode>.size
		print("ViewNode size: \(size) bytes")
		#expect(size == 24)
	}

	@Test("a node's token identity is the token its root bag carries")
	func nodeTokenIdentity() {
		let token = IDToken.root.child(99)
		#expect(ViewNode.element(tag: .div, attributes: [.idToken(token)]).stableToken == token)
		#expect(ViewNode.element(tag: .div, attributes: [.scopedID(ElementID())]).stableToken != nil)
		// a readable id derives from no hash, so it reports none
		#expect(ViewNode.element(tag: .div, attributes: [.id("readable")]).stableToken == nil)
		#expect(ViewNode.text("x").stableToken == nil)
		// the token rides the root element, so a settled node keeps it
		let settled = ViewNode.element(tag: .div, attributes: [.idToken(token)]).adding(attributes: [.title("t")])
		#expect(settled.stableToken == token)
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

	// MARK: structural identity

	// the scope path is what makes an identity structural. a declaration-site id
	// renders the declaration itself at the root — the bytes every page already
	// ships — and folds into the scope path everywhere else, so one component
	// used twice ships two id pairs, and a fragment re-rendered under the scope
	// it sat at addresses the elements the page rendered.

	@Test("a declaration-site id folds into the scope path, and its pair agrees")
	func scopedIDsResolveAgainstTheScope() {
		let label = ElementID()
		let field = ElementID()
		let component = Self.labelledField(label: label, field: field)

		// at the root the declaration renders itself: the bytes a page shipped
		// before a scope existed.
		let root = render(component)
		#expect(root.contains("id=\"\(label.domID)\""), "got: \(root)")
		#expect(root.contains("for=\"\(field.domID)\""), "got: \(root)")

		// inside a scope both ids are the declarations folded into that scope,
		// and the label still names the input.
		let scope = IDToken.root.child(7)
		let foldedLabel = scope.scoped(label).domID
		let foldedField = scope.scoped(field).domID
		let scoped = render(component.idScope(7))
		#expect(scoped == "<label id=\"\(foldedLabel)\" for=\"\(foldedField)\">name</label><input id=\"\(foldedField)\">", "got: \(scoped)")
		#expect(foldedLabel != foldedField, "two declarations in one scope are two ids")

		// a second scope is a second pair: the same component used twice cannot
		// collide with itself.
		let other = render(component.idScope(8))
		#expect(other != scoped)
		let ids = Self.attributeValues(of: "id", in: scoped) + Self.attributeValues(of: "id", in: other)
		#expect(ids.count == 4)
		#expect(Set(ids).count == 4, "two instances of one component collided: \(ids)")
	}

	@Test("scoped aria references fold with the ids they name")
	func scopedAriaResolvesAgainstTheScope() {
		let panel = ElementID()
		let node = ViewNode.group([
			ViewNode.element(tag: .button, attributes: [.aria([.controlsScoped(panel)])], children: .text("open")),
			ViewNode.element(tag: .div, attributes: [.scopedID(panel)], children: .text("panel")),
		])
		let scope = IDToken.root.child(4)
		let folded = scope.scoped(panel).domID
		let html = render(node.idScope(4))
		#expect(html.contains("aria-controls=\"\(folded)\""), "got: \(html)")
		#expect(html.contains("id=\"\(folded)\""), "got: \(html)")

		// the string doors and absolute token doors are untouched by a scope
		let absolute = IDToken.root.child(123)
		let mixed = render(
			ViewNode.element(tag: .div, attributes: [.idToken(absolute), .aria([.label("x")])], children: .empty)
				.idScope(4)
		)
		#expect(mixed == "<div id=\"\(absolute.domID)\" aria-label=\"x\"></div>", "got: \(mixed)")
	}

	// a branch is an identity: the element an `if` arm renders is not the element
	// the absent arm would have rendered, so each arm renders under its own salt
	// and the same arm re-renders to the same ids.
	@Test("conditional branches keep their own identities across renders")
	func conditionalBranchesKeepTheirIdentities() {
		let local = ElementID()

		@ViewBuilder func branched(_ on: Bool) -> ViewNode {
			if on {
				Element(.div, [.scopedID(local)]) { Text("on") }
			} else {
				Element(.span, [.scopedID(local)]) { Text("off") }
			}
		}

		@ViewBuilder func optional(_ on: Bool) -> ViewNode {
			if on {
				Element(.p, [.scopedID(local)]) { Text("present") }
			}
		}

		let first = render(branched(true).idScope(11))
		let again = render(branched(true).idScope(11))
		let second = render(branched(false).idScope(11))
		#expect(first == again, "the same arm must render the same id twice")
		#expect(first != second, "two arms of one declaration are two identities")
		#expect(!first.contains(local.domID), "the root's declaration leaked into a salted branch: \(first)")

		// an `if` with no `else` is a scope too: present renders, absent is empty
		#expect(render(optional(false).idScope(11)) == "")
		#expect(render(optional(true).idScope(11)) != render(optional(true)))
	}

	@Test("a fragment seeded at its scope re-renders the ids the page rendered")
	func seededRenderKeepsFragmentIds() {
		let local = ElementID()
		let fragment = Self.labelledField(label: local, field: ElementID())
		let page = render(fragment.idScope(21))

		var buffer = HTMLBuffer()
		fragment.render(into: &buffer, seedScope: IDToken.root.child(21))
		#expect(String(decoding: buffer.bytes, as: UTF8.self) == page)

		var wrong = HTMLBuffer()
		fragment.render(into: &wrong, seedScope: IDToken.root.child(22))
		#expect(String(decoding: wrong.bytes, as: UTF8.self) != page)
	}

	@Test("a scope adds no bytes and no id to a static subtree")
	func scopesLeaveStaticNodesAlone() {
		let staticPage = ViewNode.group([
			ViewNode.element(tag: .section, children: .group([
				ViewNode.element(tag: .h1, children: .text("title")),
				ViewNode.element(tag: .p, attributes: [.class(ClassName(ArenaClass.card))], children: .text("body")),
			])),
			ViewNode.styleScope(Self.rowStyles, children: .text("styled")),
		])
		let plain = render(staticPage)
		#expect(!plain.contains("id=\""), "a static subtree shipped an id: \(plain)")
		#expect(render(staticPage.idScope(5)) == plain, "a scope moved the bytes")
		#expect(plain.contains("id=") == false)
	}

	@Test("a scope is transparent to the outline and to payload collection")
	func scopesStayTransparentToTheOutline() {
		let node = ViewNode.group([
			ViewNode.element(tag: .div, children: .text("x")),
			ViewNode.payload(41),
		]).idScope(3)
		let outline = node.arenaOutline()
		#expect(outline.nodes.count == 2)
		#expect(outline.roots.count == 1)
		#expect(node.payloads(Int.self) == [41])
		#expect(render(node) == "<div>x</div>")
	}

	// the wiring end: a control inside a scope is named by where it sits, so two
	// renders of one subtree address the same handler and two instances of one
	// component cannot share an id. outside a scope the pass still mints `c0`,
	// which is the byte every page already ships.
	@Test("an unnamed control inside a scope mints a structural id and routes under it")
	func controlIDsAreStructuralInsideAScope() async {
		let router = EventRouter()
		let session = RenderSessionID("arena-structural-controls")
		let fired = Mutex(0)
		let controls = [
			ControlBinding(perform: { fired.withLock { $0 += 1 } }),
			ControlBinding(perform: { fired.withLock { $0 += 1 } }),
		]
		let node = ViewNode.group([
			ViewNode.element(tag: .button, attributes: [], controls: [controls[0]], children: .text("one")),
			ViewNode.element(tag: .button, attributes: [], controls: [controls[1]], children: .text("two")),
		])

		func renderIn(_ node: ViewNode) -> String {
			var buffer = HTMLBuffer()
			RenderContext.$current.withValue(RenderContext(router: router, session: session)) {
				node.render(into: &buffer)
			}
			return String(decoding: buffer.bytes, as: UTF8.self)
		}

		// the root keeps the pass counter: the 10.x bytes do not move.
		let rootHTML = renderIn(node)
		#expect(Self.attributeValues(of: "data-component-id", in: rootHTML) == [ComponentID(IDToken(rawHash: 0)).value, ComponentID(IDToken(rawHash: 1)).value], "got: \(rootHTML)")

		// inside a scope both are folded from the scope and their ordinal in it.
		let scope = IDToken.root.child(31)
		let scopedHTML = renderIn(node.idScope(31))
		let expected = [scope.child(0).domID, scope.child(1).domID]
		#expect(Self.attributeValues(of: "data-component-id", in: scopedHTML) == expected, "got: \(scopedHTML)")
		#expect(renderIn(node.idScope(31)) == scopedHTML, "a re-render minted different ids")

		// and the handler registered under the structural id answers for it.
		_ = await router.handle(EventData(component: ComponentID(scope.child(1)), event: .click), in: session)
		#expect(fired.withLock { $0 } == 1, "the structural id registered no handler")
	}

	// MARK: scoped scaling

	// the depth story with scopes on it: every other level is a scope, so the
	// walk pushes a restore frame per scope on the same O(1) stack the contexts
	// ride. a scope per level must not become a call per level.
	@Test("a 200,000-deep scoped chain builds, renders and tears down on one detached task")
	func scopedDepthTwoHundredThousand() async {
		let depth = 200_000
		let measured = await Task.detached(priority: .userInitiated) { () -> (html: String, bytes: Int) in
			var node = ViewNode.text("depth-marker")
			for level in 0..<depth {
				if level % 2 == 0 {
					node = node.idScope(UInt64(level))
				} else {
					node = ViewNode.element(tag: .div, children: node)
				}
			}
			var buffer = HTMLBuffer(capacity: 1 << 20)
			node.render(into: &buffer)
			let html = String(decoding: buffer.bytes, as: UTF8.self)
			let bytes = buffer.byteCount
			node = .empty
			return (html, bytes)
		}.value

		// a scope writes nothing: the bytes are the plain chain's.
		#expect(measured.html.hasPrefix("<div><div>"))
		#expect(measured.html.hasSuffix("</div></div>"))
		#expect(occurrences(of: "<div>", in: measured.html) == depth / 2)
		#expect(occurrences(of: "</div>", in: measured.html) == depth / 2)
		#expect(measured.html.contains("depth-marker"))
		#expect(measured.bytes > depth)
	}

	@Test("a scoped chain's render scales linearly in depth")
	func scopedDepthScalesLinearly() {
		let baseline = Self.scopedDepthSample(depth: 10_000)
		let scaled = Self.scopedDepthSample(depth: 40_000)
		let ratio = scaled.best / baseline.best
		print("scoped depth — 10,000: \(baseline.runs)s, 40,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 6.0, "40,000 scoped levels cost \(ratio)x the 10,000-level chain (bound 6.0x)")
		#expect(occurrences(of: "<div>", in: scaled.html) == 20_000)
	}

	@Test("50,000 scoped siblings build and render in linear time")
	func scopedWidthScalesLinearly() {
		let baseline = Self.scopedWidthSample(rows: 10_000)
		let scaled = Self.scopedWidthSample(rows: 50_000)
		let ratio = scaled.best / baseline.best
		print("scoped width — 10,000: \(baseline.runs)s, 50,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 7.0, "50,000 scoped rows cost \(ratio)x the 10,000-row list (bound 7.0x)")
		#expect(occurrences(of: "<li", in: scaled.html) == 50_000)
		#expect(scaled.html.hasPrefix("<li class=\"row\">row-0</li>"))
		#expect(scaled.html.hasSuffix("<li class=\"row\">row-49999</li>"))
	}

	// MARK: scoped fixtures

	/// one component declaration: a label naming a field's declaration-site id.
	private static func labelledField(label: ElementID, field: ElementID) -> ViewNode {
		ViewNode.group([
			ViewNode.element(
				tag: .label,
				attributes: [.scopedID(label), .scopedFor(field)],
				children: .text("name")
			),
			ViewNode.element(tag: .input, attributes: [.scopedID(field)]),
		])
	}

	/// every value an attribute carries, in document order.
	private static func attributeValues(of name: String, in html: String) -> [String] {
		let needle = Array(" \(name)=\"".utf8)
		let bytes = Array(html.utf8)
		guard !needle.isEmpty, bytes.count >= needle.count else { return [] }
		var values: [String] = []
		var index = 0
		while index <= bytes.count - needle.count {
			var matched = true
			for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
				matched = false
				break
			}
			guard matched else {
				index += 1
				continue
			}
			let start = index + needle.count
			var end = start
			while end < bytes.count, bytes[end] != UInt8(ascii: "\"") { end += 1 }
			values.append(String(decoding: bytes[start..<end], as: UTF8.self))
			index = end + 1
		}
		return values
	}

	/// one scoped-depth measurement: the best pass and what the last one rendered.
	private struct ScopeSample {
		let best: Double
		let runs: [Double]
		let html: String
	}

	/// time a chain in which every other level is an identity scope.
	private static func scopedDepthSample(depth: Int, runs: Int = 3) -> ScopeSample {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var lastHTML = ""
		for _ in 0..<runs {
			var buffer = HTMLBuffer(capacity: 1 << 18)
			let t0 = threadCPUSeconds()
			var chain = ViewNode.text("depth-marker")
			for level in 0..<depth {
				if level % 2 == 0 {
					chain = chain.idScope(UInt64(level))
				} else {
					chain = ViewNode.element(tag: .div, children: chain)
				}
			}
			chain.render(into: &buffer)
			chain = .empty
			let elapsed = threadCPUSeconds() - t0
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			samples.append(elapsed)
		}
		return ScopeSample(best: samples.min() ?? .infinity, runs: samples, html: lastHTML)
	}

	/// time building and rendering `rows` siblings, each under its own scope.
	private static func scopedWidthSample(rows: Int, runs: Int = 3) -> ScopeSample {
		var samples: [Double] = []
		samples.reserveCapacity(runs)
		var lastHTML = ""
		for _ in 0..<runs {
			var buffer = HTMLBuffer(capacity: 1 << 18)
			let t0 = threadCPUSeconds()
			do {
				var parts: [ViewNode] = []
				parts.reserveCapacity(rows)
				for index in 0..<rows {
					parts.append(ViewNode.element(
						tag: .li,
						attributes: [.class(ClassName(ArenaClass.row))],
						children: .text("row-\(index)")
					).idScope(key: index))
				}
				var list = ViewNode.group(parts)
				list.render(into: &buffer)
				list = .empty
			}
			let elapsed = threadCPUSeconds() - t0
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			samples.append(elapsed)
		}
		return ScopeSample(best: samples.min() ?? .infinity, runs: samples, html: lastHTML)
	}
}

// MARK: helpers

/// the fixture's own class vocabulary.
///
/// the element layer accepts a declared token (`CSSClass`), not a string
/// literal — that is the 10.0 spelling, and it is what a consumer is meant to
/// write. naming the tokens the parity bags and harvest fixtures use here keeps
/// this file free of the string-literal initializer, and keeps the fixture
/// independent of the generated `SheetClass` catalog (the bags assert
/// `ElementAttribute` bytes, not the sheet's contents).
private enum ArenaClass: String, CSSClass {
	case card
	case cardWide = "card--wide"
	case kept
	case escaped = "a&b<c>d\"e'f"
	case row
	case icon
	case buttonPrimary = "button--primary"
	case hostOwn = "host-own"
}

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

/// the CPU time, in seconds, the calling thread has consumed so far.
///
/// scaling passes are timed with this rather than a wall clock: a thread that
/// is descheduled under parallel load accrues no CPU time, so contention cannot
/// inflate the measured cost of a pass. the call must bracket synchronous work
/// on this one thread — a thread that `await`s charges the time it runs, not
/// the time it waits.
private func threadCPUSeconds() -> Double {
	var ts = timespec()
	guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts) == 0 else { return 0 }
	return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000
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
