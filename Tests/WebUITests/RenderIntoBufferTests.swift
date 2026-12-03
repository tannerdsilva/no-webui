import Testing
import WebUI
import WebUISharedCore

// the S1 contract for the render buffer (`.hermes/plans/2026-09-28_123131-render-buffer-v2.md` §3).
//
// two things are pinned here:
//
// 1. **the dispatch mechanism.** `render(into:)` and `decorate(_:into:)` must be
//    protocol *requirements*. as plain extension methods they resolve
//    statically, so every `any View` / generic call would silently run the
//    fallback and a migrated view's override would never execute — the whole
//    migration would measure zero and S2's stop/go gate would read that as a
//    dead end. the probes below fail if the requirement is ever "simplified"
//    into an extension method.
// 2. **byte-identity.** the migrated containers must produce exactly the bytes
//    the string path produced, including the literal newlines the old
//    multi-line literals carried.

@Suite("render into buffer")
struct RenderIntoBufferTests {

	// MARK: - dispatch probes
	//
	// `render(into:)` is the sole `View` requirement since the 2.0 flip, so a
	// view cannot conform without it — the compiler enforces that. what the
	// compiler does not enforce is that the requirement *dispatches*: as a plain
	// extension method it would resolve statically, every `any View` / generic
	// call would run the fallback, and a migration would measure zero. the probes
	// below fail if that ever happens.

	private struct BufferOverride: View {
		func render(into buffer: inout HTMLBuffer) { buffer.append("from buffer") }
	}

	private func renderGenerically<V: View>(_ view: V) -> String {
		var buffer = HTMLBuffer()
		view.render(into: &buffer)
		return buffer.finish()
	}

	private func renderExistentially(_ view: any View) -> String {
		var buffer = HTMLBuffer()
		view.render(into: &buffer)
		return buffer.finish()
	}

	@Test("a view's render(into:) override wins through a generic call")
	func dispatchThroughGeneric() {
		#expect(renderGenerically(BufferOverride()) == "from buffer")
	}

	@Test("a view's render(into:) override wins through an existential call")
	func dispatchThroughExistential() {
		#expect(renderExistentially(BufferOverride()) == "from buffer")
	}

	@Test("the deprecated render() materializes from render(into:)")
	func deprecatedRenderMaterializes() {
		// the deliberate 1.x spelling: this is the compatibility guarantee under
		// test, so the deprecation warning it raises is the signal, not noise.
		#expect(BufferOverride().render() == "from buffer")
		// and through a container's child loop
		#expect(Div { BufferOverride() }.markup.html == "<div>from buffer</div>")
	}

	@Test("a migrated view's render() is exactly the buffer roundtrip")
	func renderIsTheRoundtrip() {
		let view = Grid { Div { Text("x") } }
		var buffer = HTMLBuffer()
		view.render(into: &buffer)
		#expect(buffer.finish() == view.markup.html)
	}

	private struct ModifierOverride: ViewModifier {
		func apply(to html: String) -> String { "from string(\(html))" }
		func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
			buffer.append("from buffer")
		}
	}

	private func decorateGenerically<M: ViewModifier>(_ modifier: M, around content: Text) -> String {
		var buffer = HTMLBuffer()
		modifier.decorate(content, into: &buffer)
		return buffer.finish()
	}

	@Test("a modifier's decorate override wins through the derived string door")
	func modifierDispatchThroughDerivedDoor() {
		// the wrapper type is retired; `decorate` is still the one behaviour,
		// and the existential door must run it rather than the override's
		// `apply(to:)`.
		let modifier: any ViewModifier = ModifierOverride()
		#expect(modifier.apply(to: "<div>x</div>") == "from buffer")
	}

	@Test("a modifier's decorate override wins through a generic call")
	func modifierDispatchThroughGeneric() {
		#expect(decorateGenerically(ModifierOverride(), around: Text("x")) == "from buffer")
	}

	@Test("an unmigrated modifier applies to the content's string render")
	func modifierFallback() {
		// the S1 fallback re-parses the content's html; S2 replaces this path
		// for the migrated modifier set, and this pin flips with it
		#expect(Div { Text("x") }.padding(4).markup.html == "<div style=\"padding: 4px;\">x</div>")
	}

	// MARK: - container byte-identity

	@Test("div and span frame their own element")
	func divAndSpan() {
		#expect(Div { Text("in") }.markup.html == "<div>in</div>")
		#expect(Div(id: "d", class: "c") { Text("in") }.markup.html == "<div id=\"d\" class=\"c\">in</div>")
		#expect(Span(class: "s") { Text("x") }.markup.html == "<span class=\"s\">x</span>")
	}

	@Test("section, the list family, and ForEach frame like the string path")
	func sectionListsAndForEach() {
		#expect(Section(id: "s", class: "sec") { Text("x") }.markup.html == "<section id=\"s\" class=\"sec\">x</section>")
		#expect(UnorderedList { Text("a"); Text("b") }.markup.html == "<ul><li>a</li><li>b</li></ul>")
		#expect(OrderedList(class: "ol") { Text("a") }.markup.html == "<ol class=\"ol\"><li>a</li></ol>")
		#expect(ForEach([1, 2, 3]) { Text("\($0)") }.markup.html == "123")
	}

	@Test("the stacks keep the literal newlines the string path emitted")
	func stackNewlines() {
		#expect(VStack { Text("a"); Text("b") }.markup.html
			== "<div class=\"vstack align-flex-start\" style=\"gap:8px;\">\nab\n</div>")
		#expect(HStack { Text("a") }.markup.html
			== "<div class=\"hstack align-center\" style=\"gap:8px;\">\na\n</div>")
		#expect(ZStack { Text("z") }.markup.html
			== "<div class=\"zstack\" style=\"display:grid;place-items:center center;\">\nz\n</div>")
		#expect(Grid { Text("g") }.markup.html
			== "<div class=\"grid\" style=\"display:grid;grid-template-columns:repeat(2, 1fr);gap:16px;\">\ng\n</div>")
	}

	@Test("an empty stack keeps its literal newlines")
	func emptyStack() {
		#expect(VStack { }.markup.html == "<div class=\"vstack align-flex-start\" style=\"gap:8px;\">\n\n</div>")
	}

	@Test("nested containers share one buffer and keep their bytes")
	func nestedContainers() {
		let view = VStack { Div { Text("x") }; Span { Text("y") } }
		#expect(view.markup.html
			== "<div class=\"vstack align-flex-start\" style=\"gap:8px;\">\n<div>x</div><span>y</span>\n</div>")
	}

	@Test("a migrated view renders the same bytes on every call")
	func deterministic() {
		let view = VStack { Div(id: "i") { Text("x") } }
		#expect(view.markup.html == view.markup.html)
	}

	@Test("a contribution drains into the container's own element")
	func contributionDrainsIntoContainer() {
		var buffer = HTMLBuffer()
		buffer.addAttribute("class=\"c\"")
		Div { Text("x") }.render(into: &buffer)
		#expect(buffer.finish() == "<div class=\"c\">x</div>")
		#expect(!buffer.hasPendingAttributes)
	}

	@Test("a container reaches its children through any View")
	func containerDispatchesToChildren() {
		#expect(Div { BufferOverride() }.markup.html == "<div>from buffer</div>")
		#expect(VStack { BufferOverride() }.markup.html
			== "<div class=\"vstack align-flex-start\" style=\"gap:8px;\">\nfrom buffer\n</div>")
	}

	@Test("an element with no contribution keeps its own attribute text byte-for-byte")
	func verbatimBaseAttributes() {
		var buffer = HTMLBuffer()
		// a raw quote in attribute text can only arrive through unescaped
		// caller input (`GridColumns.custom` is the one such path). the old
		// string path concatenated it as-is; the buffer must not "fix" it
		// into different bytes. the merge round trip runs only when a
		// contribution exists.
		buffer.beginElement("div", " data-x=\"a\"b\"")
		buffer.endOpenTag()
		buffer.endElement()
		#expect(buffer.finish() == "<div data-x=\"a\"b\"></div>")
	}

	@Test("render(into:) appends into an existing buffer")
	func appendsIntoExistingBuffer() {
		var buffer = HTMLBuffer()
		buffer.append("<!-- pre -->")
		Grid { Text("g") }.render(into: &buffer)
		#expect(buffer.finish()
			== "<!-- pre --><div class=\"grid\" style=\"display:grid;grid-template-columns:repeat(2, 1fr);gap:16px;\">\ng\n</div>")
	}
}