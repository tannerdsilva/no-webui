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
			[.wire(Wire(ComponentID("c7"), on: .click)), .id("wired")],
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
			.wire(Wire(ComponentID("c7"), on: .click)),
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
		.styled(Style([.padding(.two)])),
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
	// budget: 4,000 attributes should cost about four times what 1,000 costs,
	// while a quadratic chain reads ~16x. each size is the minimum of three
	// passes, because one sample on a loaded box can read double.
	@Test("4,000 attribute additions on one node stay at depth one and scale linearly")
	func attributeChainScalesLinearly() {
		let baseline = Self.attributeChainSample(count: 1_000)
		let scaled = Self.attributeChainSample(count: 4_000)
		let ratio = scaled.best / baseline.best
		print("attribute chain — 1,000: \(baseline.runs)s, 4,000: \(scaled.runs)s, ratio \(ratio)x")
		#expect(ratio <= 6.0, "4,000 attributes cost \(ratio)x the 1,000-attribute chain (bound 6.0x)")

		let html = render(scaled.output)
		// depth one: one open tag, one close tag, no wrapper per modifier
		#expect(occurrences(of: "<div", in: html) == 1)
		#expect(occurrences(of: "</div>", in: html) == 1)
		#expect(html.hasPrefix("<div data-k0=\"v0\" data-k1=\"v1\""))
		// and every one of the 4,000 survived the appends
		#expect(occurrences(of: "data-k", in: html) == 4_000)
		#expect(html.contains("data-k3999=\"v3999\""))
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

	/// one scaling measurement: every pass's seconds, the best (minimum) of
	/// them, and what the last pass produced.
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
			let clock = ContinuousClock()
			let elapsed = clock.measure {
				for index in 0..<count {
					node = Self.settleOne(consume node, index)
				}
			}
			last = node
			samples.append(seconds(elapsed))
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
			let clock = ContinuousClock()
			let elapsed = clock.measure {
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
			last = buffer.bytes
			samples.append(seconds(elapsed))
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
		Style([.padding(.two)]),
		Style([.margin(.two)]),
	]

	/// six distinct styles a row can stack: six declarations, six tokens.
	private static let rowStyles: [Style] = [
		Style([.padding(.two)]),
		Style([.backgroundColor(.backgroundRaised)]),
		Style([.cornerRadius(.md)]),
		Style([.display(.flex)]),
		Style([.margin(.two)]),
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
			let clock = ContinuousClock()
			let elapsed = clock.measure {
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
			}
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			lastCSS = manifest?.compiledStyles.css ?? ""
			lastRules = manifest?.compiledStyles.ruleCount ?? 0
			samples.append(seconds(elapsed))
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
			let clock = ContinuousClock()
			let elapsed = clock.measure {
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
			lastHTML = String(decoding: buffer.bytes, as: UTF8.self)
			lastCSS = manifest?.compiledStyles.css ?? ""
			lastRules = manifest?.compiledStyles.ruleCount ?? 0
			samples.append(seconds(elapsed))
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

/// a duration as fractional seconds, from the clock's own components — no
/// `DispatchTime`, so the measurement never touches a queue.
private func seconds(_ duration: Duration) -> Double {
	let parts = duration.components
	return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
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
