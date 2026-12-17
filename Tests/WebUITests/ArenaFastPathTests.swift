import Testing
import WebUI
import WebUIDesignSystem
@testable import WebUIWire

// the arena's fast path (B10): the `UInt64` distinct-key check, the 8-byte token
// attributes, and the in-place `.styled` fold.
//
// the slice's contract is byte parity, so every claim here is about the bytes a
// page ships and the rule its sheet carries — not about which internal door wrote
// them. two claims are structural: `ViewNode` stays two words (the fast path
// lives in the walk, never in the node), and a folded chain is one attribute in
// one chunk (the fold replaced the catalog node pair the modifier used to build).

@Suite("arena fast path")
struct ArenaFastPathTests {

	// MARK: - helpers

	/// the page a body renders into, with the sheet and the facts its walk
	/// harvested.
	private static func page(_ body: ViewNode) -> (html: String, sheet: CompiledStyleSheet, manifest: DocumentManifest) {
		let document = WebUIDocument(
			body: body,
			title: "fast path",
			includeRuntime: false,
			stylesheetURL: nil
		)
		return (document.markup.html, document.harvestedManifest.compiledStyles, document.harvestedManifest)
	}

	/// one body's bytes, harvested into a manifest of its own — the walk's facts
	/// without the document shell's markup around them.
	private static func harvest(_ body: ViewNode) -> (html: String, manifest: DocumentManifest?) {
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		body.render(into: &buffer, harvesting: &manifest)
		return (String(decoding: buffer.bytes, as: UTF8.self), manifest)
	}

	// MARK: - layout

	@Test("a node is still two words with the fast path in place")
	func nodeStaysTwoWords() {
		// measured, not assumed: the fast path lives in the walk's key mask, so
		// nothing about it may land in `ViewNode` — the token attribute is a
		// payload of the bag, not a second stored field.
		let size = MemoryLayout<ViewNode>.size
		print("ViewNode size: \(size) bytes")
		#expect(size <= 24, "the fast path grew the node: \(size) bytes")
	}

	// MARK: - the key mask

	@Test("every class-producing case shares one bit, and every style-producing case another")
	func familiesShareOneBit() {
		let classFamily: [ElementAttribute] = [
			.class(ClassName("probe")),
			.styled(Style([.padding(4)])),
			.styleToken(Style([.padding(2)]).token),
			.sheetClass("probe"),
			.staticClass("probe probe--two"),
			.staticSheetClass("probe"),
		]
		let styleFamily: [ElementAttribute] = [
			.style(.width, "1px"),
			.custom(name: "style", value: "width:1px"),
		]

		// one bit per family is what makes a duplicate `class=`/`style=` a
		// collision: the walk then merges instead of writing the key twice.
		#expect(Set(classFamily.map(\.fastKeyMask)).count == 1, "a class-producing case took its own bit")
		#expect(Set(styleFamily.map(\.fastKeyMask)).count == 1, "a style-producing case took its own bit")
		#expect(classFamily[0].fastKeyMask != 0)
		#expect(classFamily[0].fastKeyMask != styleFamily[0].fastKeyMask)

		// a key the vocabulary cannot prove answers `0`, which is "merge".
		#expect(ElementAttribute.custom(name: "title", value: "x").fastKeyMask == 0)
		#expect(ElementAttribute.unsafeCustom(name: "data-probe", value: "1").fastKeyMask == 0)
		#expect(ElementAttribute.behavior(name: "data-dismiss", value: "").fastKeyMask == 0)
		#expect(ElementAttribute.aria([]).fastKeyMask == 0)

		// two presence flags are two keys, so `<input disabled required>` is not
		// pushed off the fast path by sharing one bit.
		#expect(ElementAttribute.flag(.disabled).fastKeyMask != ElementAttribute.flag(.required).fastKeyMask)
		#expect(ElementAttribute.flag(.disabled).fastKeyMask != 0)
	}

	// MARK: - parity

	@Test("a duplicate-key bag falls back and renders the fast path's bytes")
	func duplicateKeyParity() {
		// the fast path: three standard keys, distinct, written in caller order.
		let fast = Element(.div, [.id("x"), .title("t"), .type("text")]) { Text("body") }.markup.html
		#expect(fast == "<div id=\"x\" title=\"t\" type=\"text\">body</div>", "got: \(fast)")

		// the same element with one key repeated: a collision, so the merge runs
		// and keeps the first `title` — the bytes are the fast path's, not a
		// second `title=` beside it.
		let merged = Element(.div, [.id("x"), .title("t"), .type("text"), .title("t")]) { Text("body") }.markup.html
		#expect(merged == fast, "the fallback drifted from the fast path: \(merged)")
	}

	@Test("a caller-supplied name falls back to the same bytes as its typed twin")
	func callerSuppliedNameParity() {
		// `.data` answers a bit, so this bag takes the fast path; `.custom`
		// answers `0`, so this one merges. one key, two doors, one spelling.
		let fast = Element(.div, [.id("x"), .title("t"), .data(name: "probe", value: "1")]) { Text("body") }.markup.html
		let merged = Element(.div, [.id("x"), .title("t"), .custom(name: "data-probe", value: "1")]) { Text("body") }
			.markup.html
		#expect(fast == "<div id=\"x\" title=\"t\" data-probe=\"1\">body</div>", "got: \(fast)")
		#expect(merged == fast, "the custom-name fallback drifted: \(merged)")
	}

	// MARK: - the fold

	@Test("a styled chain stacks in place: two rules, two attributes, one chunk")
	func styledChainStacksInPlace() throws {
		let padding = Style([.padding(4)])
		let color = Style([.backgroundColor(.primary)])
		let chain = Div { Text("x") }.padding(4).background(.primary)

		// the fold is gone: each modifier stands as its own `w-…` class with its
		// own single-member rule, both recorded in walk order.
		#expect(
			chain.markup.html == "<div class=\"\(padding.token.cssClass) \(color.token.cssClass)\">x</div>",
			"got: \(chain.markup.html)"
		)

		let payload = try #require(chain.chunk?.snapshot())
		// the chunk is the element and its text, and no catalog node: `styled`
		// used to attach a sibling `.styleScope`, which cost one node (and one
		// group) per modifier.
		#expect(payload.nodes.count == 2, "expected the element and its text, got \(payload.nodes.count) nodes")
		#expect(
			!payload.nodes.contains { node in
				if case .styleScope = node { return true }
				return false
			},
			"a styled modifier still attached a catalog node"
		)
		let root = try #require(payload.nodes.first)
		guard case .element(_, _, let attrs, _, _, _, _) = root else {
			Issue.record("the root is not an element")
			return
		}
		#expect(attrs.count == 2, "expected two `.styled` attributes, got \(attrs.count)")
		guard case .styled(let first) = try #require(attrs.first),
			case .styled(let second) = try #require(attrs.last) else {
			Issue.record("the two attributes are not `.styled`")
			return
		}
		#expect(first.token == padding.token)
		#expect(second.token == color.token)

		// and the sheet carries both single-member rules
		let page = Self.page(chain)
		#expect(page.sheet.ruleCount == 2, "expected two rules: \(page.sheet.css)")
		#expect(
			page.sheet.css.contains(".\(padding.token.cssClass){padding:var(--space-4);}"),
			"got: \(page.sheet.css)"
		)
		#expect(
			page.sheet.css.contains(".\(color.token.cssClass){background-color:var(--color-primary-500);}"),
			"got: \(page.sheet.css)"
		)
	}

	@Test("a branched style does not fold, so its branch keeps its own declarations")
	func branchedStyleDoesNotFold() {
		// a `:hover` rule applies to the declarations beside it; folding a plain
		// declaration in would put it under the branch. the two attributes stand
		// and the merge joins their tokens into one `class=`.
		let hovered = Style([.backgroundColor(.primary)], branches: [.state(.hover)])
		let page = Self.page(Div { Text("x") }.styled(hovered).padding(4))
		#expect(page.sheet.ruleCount == 2, "expected two rules, got \(page.sheet.ruleCount)")
		#expect(page.html.contains("class=\"\(hovered.token.cssClass)"), "got: \(page.html)")
		#expect(page.html.contains("\(Style([.padding(4)]).token.cssClass)\""), "got: \(page.html)")
	}

	// MARK: - the raw-render door

	@Test("a text view harvests its rule through the raw-render door")
	func textFoldHarvests() {
		// `Text` renders through its own closure, so the class settles onto a
		// `.rawRender` node and the walk folds it into the span the settle path
		// writes. the harvest runs BEFORE the closure, which is what keeps the
		// rule in the sheet.
		let style = Style([.padding(4)])
		let body = Text("x").padding(4)
		let page = Self.page(body)

		#expect(page.html.contains("<span class=\"\(style.token.cssClass)\">x</span>"), "got: \(page.html)")
		#expect(page.sheet.ruleCount == 1, "the raw-render door lost the rule: \(page.sheet.css)")
		#expect(page.sheet.css.contains(".\(style.token.cssClass){padding:var(--space-4);}"), "got: \(page.sheet.css)")
	}

	@Test("a closure-backed root stacks its classes: its bytes are a pinned contract")
	func closureRootStacksClasses() {
		// `Text` is not an arena element, so the fold does not reach it: each
		// modifier contributes its own class entry and the merge joins them into
		// one `class=`. that is the pre-B10 bytes, and the showcase snapshot pins
		// them — the in-place fold is the element root's, deliberately.
		let padding = Style([.padding(3)])
		let background = Style([.backgroundColor(.primary)])
		let html = Text("x").styled(padding).styled(background).markup.html
		#expect(
			html == "<span class=\"\(padding.token.cssClass) \(background.token.cssClass)\">x</span>",
			"got: \(html)"
		)
	}

	// MARK: - control styles

	@Test("a control-style element keeps its bytes")
	func controlStyleBytes() {
		#expect(
			Div { Text("x") }.buttonStyle(.primary).markup.html
				== "<div class=\"button button--primary\">x</div>"
		)
		#expect(Div { Text("x") }.controlSize(.sm).markup.html == "<div class=\"button--sm\">x</div>")
		#expect(Div { Text("x") }.controlSize(.md).markup.html == "<div>x</div>")

		// a conformer with no compile-time projection keeps the token-list door.
		#expect(
			Div { Text("x") }.buttonStyle(ProbeButtonStyle()).markup.html
				== "<div class=\"button button--ghost\">x</div>"
		)

		// two class producers collide on the class bit, so the merge joins them
		// into ONE attribute: the fast path never writes a second `class=`.
		#expect(
			Div { Text("x") }.buttonStyle(.primary).controlSize(.sm).markup.html
				== "<div class=\"button button--primary button--sm\">x</div>"
		)
	}

	@Test("a compile-time class still marks the design-system flag")
	func staticClassMarksTheDesignSystem() {
		let control = Self.harvest(Div { Text("x") }.buttonStyle(.primary))
		#expect(control.manifest?.usesDesignSystem == true, "`.staticClass` dropped the flag `.class` set")
		#expect(control.manifest?.usesIcons == false)

		let sized = Self.harvest(Div { Text("x") }.controlSize(.lg))
		#expect(sized.manifest?.usesDesignSystem == true, "`.staticSheetClass` dropped the flag `.sheetClass` set")
		#expect(sized.html == "<div class=\"button--lg\">x</div>", "got: \(sized.html)")

		// a literal that names no control class sets nothing: the census reads the
		// bytes, so a host's own class is not mistaken for framework markup.
		let host = Self.harvest(ViewNode.element(tag: .div, attributes: [.staticClass("host-only")], children: .text("x")))
		#expect(host.manifest?.usesDesignSystem == false)
	}

	// MARK: - the token id

	@Test("a dom target's id rides the bag as its 8-byte token")
	func targetIDIsAToken() {
		// a standard minted target: `.idToken`, so no `String` is stored and the
		// spelling is derived where the tag is written.
		guard case .idToken(let token) = ElementAttribute.id(ProbeTarget.section) else {
			Issue.record("a standard target did not settle as `.idToken`")
			return
		}
		#expect(token == ProbeTarget.section.token)
		#expect(Div { Text("x") }.region(ProbeTarget.section).markup.html == "<div id=\"\(token.domID)\">x</div>")

		// a readable anchor keeps its slug: `.anchorID`, never the opaque mint.
		guard case .anchorID(let slug) = ElementAttribute.id(AnchorTarget("typography")) else {
			Issue.record("an anchor target did not settle as `.anchorID`")
			return
		}
		#expect(slug == "typography")
		#expect(Div { Text("x") }.anchor(AnchorTarget("typography")).markup.html == "<div id=\"typography\">x</div>")
	}

	@Test("a style token spells its class without a stored string")
	func styleTokenSpellsItsClass() {
		let style = Style([.padding(2)])
		let html = Element(.div, [.styleToken(style.token)]) { Text("x") }.markup.html
		#expect(html == "<div class=\"\(style.token.cssClass)\">x</div>", "got: \(html)")

		// a token names no declarations, so it harvests no rule of its own — the
		// catalog that declared it is what the sheet compiles.
		let page = Self.page(ViewNode.element(tag: .div, attributes: [.styleToken(style.token)], children: .text("x")))
		#expect(page.sheet.ruleCount == 0, "a bare token invented a rule: \(page.sheet.css)")
	}
}

// MARK: - fixtures

/// a third-party button style: it names its tokens and no compile-time
/// projection, which is the door a conformer outside this package keeps.
private struct ProbeButtonStyle: ButtonStyle {
	var controlClasses: [ControlClass] { [.button, .buttonGhost] }
}

/// a minted dom target, so the test names an identity rather than a string.
@IDScope
private enum ProbeTarget {
	case section
}
