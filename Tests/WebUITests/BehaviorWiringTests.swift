import Testing
import WebUI
import WebUIDesignSystem

// slice S4's gate at the markup level: every component that advertises an
// interaction has to emit the typed attribute the engine reads, on the element
// that can honour it.
//
// these tests read emitted markup only — the same door `BehaviourVocabularyTests`
// reads — because that is what the client receives. a component that drops its
// attribute is a dead control, and a component that puts the attribute on the
// wrong element (the root instead of the panel, the panel instead of the list)
// is worse: it advertises an interaction it cannot deliver.
//
// the browser half is `designer/behaviour-probe.mjs`; this is the half that can
// fail before a browser is involved.

private func html(_ view: some View) -> String { view.markup.html }

/// the value of the first `name="…"` attribute in `html`.
///
/// the needle carries the leading space so `id` never matches the tail of
/// `data-component-id`.
private func attributeValue(_ name: String, in html: String) -> String? {
	let needle = " " + name + "=\""
	guard let start = html.range(of: needle) else { return nil }
	let tail = html[start.upperBound...]
	guard let end = tail.firstIndex(of: "\"") else { return nil }
	return String(tail[..<end])
}

@Suite("component behavior wiring")
struct BehaviorWiringTests {

	// MARK: - WebUIComboBox

	@Test("WebUIComboBox: the panel is a native popover with its chevron trigger, options are one tab stop")
	func comboWiring() {
		let out = html(WebUIComboBox(placeholder: "pick", options: [.init("one"), .init("two")]))
		#expect(out.contains("class=\"combo\"><div class=\"combo__input\">"), "the combo root and input wrapper: \(out)")
		#expect(out.contains("popover data-roving"), "the panel is a native popover roving group: \(out)")
		#expect(!out.contains("data-filter-list"), "the retired filter marker shipped: \(out)")
		#expect(!out.contains("data-open"), "the retired open marker shipped: \(out)")
		#expect(!out.contains("data-dismiss"), "the retired dismiss marker shipped: \(out)")
		#expect(out.contains("popovertarget=\"webui-combo-panel\""), "the chevron is the panel's native trigger: \(out)")
		#expect(out.components(separatedBy: "tabindex=\"-1\"").count == 3, "both options carry tabindex -1: \(out)")
	}

	// MARK: - FilterList and its write-back

	@Test("FilterList: the bare marker stays bare, a source is the value")
	func filterListSource() {
		let bare = html(Element(.div) { Text("x") }.behavior(FilterList()))
		#expect(bare.contains(" data-filter-list"), "the contained form still emits the bare marker: \(bare)")
		#expect(!bare.contains("data-filter-list=\"\""), "an empty source is never spelled `=\"\"`: \(bare)")
		let sourced = html(Element(.div) { Text("x") }.behavior(FilterList(source: "#composer")))
		#expect(sourced.contains(" data-filter-list=\"#composer\""), "the source is the attribute's value: \(sourced)")
	}

	@Test("the filter write-back is three behaviors and three attributes")
	func filterWriteBack() {
		let insert = html(Element(.div) { Text("x") }.behavior(FilterInsert(target: "fx-composer")))
		#expect(insert.contains(" data-filter-insert=\"fx-composer\""), "the insert names its target: \(insert)")
		let template = html(Element(.div) { Text("x") }.behavior(FilterTemplate(text: "{value} ")))
		#expect(template.contains(" data-filter-template=\"{value} \""), "the template is the attribute's value, escaped but verbatim: \(template)")
		let clear = html(Element(.div) { Text("x") }.behavior(FilterClear()))
		#expect(clear.contains(" data-filter-clear"), "clear is the bare marker: \(clear)")
		#expect(!clear.contains("data-filter-clear=\"\""), "presence has no value: \(clear)")
	}

	@Test("FilterList(source:token:) emits the gated value; no prefix keeps the 2.17.0 spelling")
	func filterListTokenWiring() {
		let plain = html(Element(.div) { Text("x") }.behavior(FilterList(source: "#composer")))
		#expect(plain.contains(" data-filter-list=\"#composer\""), "no prefix, no separator: \(plain)")
		#expect(!plain.contains("|"), "a legacy source never grows a separator: \(plain)")
		let gated = html(Element(.div) { Text("x") }.behavior(FilterList(source: "#composer", token: "/")))
		#expect(gated.contains(" data-filter-list=\"/|#composer\""), "the gated value is prefix|source: \(gated)")
		let contained = html(Element(.div) { Text("x") }.behavior(FilterList(token: "/")))
		#expect(contained.contains(" data-filter-list=\"/|\""), "the prefix alone still names the region's own input: \(contained)")
	}

	// MARK: - FocusInto and FocusOnAppear

	@Test("FocusInto names its target in the value and the region itself when empty")
	func focusIntoWiring() {
		let named = html(Element(.div) { Text("x") }.behavior(FocusInto(id: "confirm-field")))
		#expect(named.contains(" data-focus-into=\"confirm-field\""), "the region names the id it focuses: \(named)")
		let selfTarget = html(Element(.div) { Text("x") }.behavior(FocusInto()))
		#expect(selfTarget.contains(" data-focus-into>"), "an empty id is the region itself, spelled bare: \(selfTarget)")
		#expect(!selfTarget.contains("data-focus-into=\"\""), "the empty value is never spelled `=\"\"`: \(selfTarget)")
	}

	@Test("FocusOnAppear is a bare presence marker on the element that appears")
	func focusOnAppearWiring() {
		let out = html(Element(.div) { Text("x") }.behavior(FocusOnAppear()))
		#expect(out.contains(" data-focus-on-appear"), "the marker reaches the element: \(out)")
		#expect(!out.contains("data-focus-on-appear=\""), "presence has no value: \(out)")
	}

	// MARK: - WebUICommandPalette

	@Test("WebUICommandPalette: a native popover panel, the results rove, items are one tab stop")
	func commandPaletteWiring() {
		let out = html(WebUICommandPalette(commands: [.init("Open", group: "File"), .init("Close", group: "File")]))
		#expect(out.contains("class=\"command-palette\" popover data-popover"), "the palette carries the native popover panel: \(out)")
		#expect(!out.contains("data-dismiss"), "the retired dismiss marker shipped: \(out)")
		#expect(!out.contains("data-filter-list"), "the retired filter marker shipped: \(out)")
		#expect(!out.contains("data-filter-panel"), "the retired filter-panel marker shipped: \(out)")
		#expect(out.contains("class=\"command-palette__results\" data-roving"), "the results list is the roving group: \(out)")
		#expect(out.components(separatedBy: "class=\"command-palette__item\"").count - 1 == 2, "two items: \(out)")
		#expect(out.components(separatedBy: "tabindex=\"-1\"").count == 3, "both items carry tabindex -1: \(out)")
	}

	// MARK: - WebUIMessageScroller

	@Test("WebUIMessageScroller: the viewport follows and takes a key only when one is given")
	func messageScrollerWiring() {
		let plain = html(WebUIMessageScroller(content: [Text("line").viewNode]))
		#expect(plain.contains("data-follow=\"bottom\""), "the scroller follows by default: \(plain)")
		#expect(!plain.contains("data-scroll-key"), "no key, no per-key memory: \(plain)")
		let keyed = html(WebUIMessageScroller(scrollKey: "thread", content: [Text("line").viewNode]))
		#expect(keyed.contains("data-scroll-key=\"thread\""), "the key is emitted as given: \(keyed)")
	}

	// MARK: - WebUIToastStack / WebUIToast

	@Test("a toast's close control keeps its data-dismiss selector while the root is no layer")
	func toastWiring() {
		let out = html(WebUIToastStack { WebUIToast(tone: .info, message: "saved") })
		#expect(out.contains("class=\"toast toast--info\" role=\"alert\""), "the toast root is not a dismiss layer: \(out)")
		#expect(!out.contains("class=\"toast toast--info\" role=\"alert\" data-dismiss"), "the toast root kept a retired dismiss marker: \(out)")
		#expect(out.contains("class=\"toast__close\" data-dismiss"), "the close control lost its data-dismiss selector: \(out)")
		#expect(out.contains("toast__close"), "the close control survives: \(out)")
		#expect(out.contains("class=\"toast-stack toast-stack--top-trailing\""), "the stack is a fixed top-trailing stack: \(out)")
	}

	// MARK: - Drawer

	@Test("Drawer: a native modal dialog whose close control is a form method=dialog submit")
	func drawerWiring() {
		let out = html(Drawer(id: "filters", title: "Filters", style: .drawer) { Text("body") })
		#expect(out.hasPrefix("<dialog id=\"filters\" data-dialog data-dialog-close=\"filters-close\" aria-labelledby=\"filters-title\""), "the drawer root is not a native dialog: \(out)")
		#expect(out.contains("class=\"drawer__panel\" tabindex=\"-1\""), "the panel is the focus target: \(out)")
		#expect(out.contains("<form method=\"dialog\"><button type=\"submit\" class=\"drawer__close\" id=\"filters-close\" aria-label=\"Close\">×</button></form>"), "the close control is a form method=dialog submit: \(out)")
		#expect(!out.contains("data-dismiss"), "the retired dismiss marker shipped: \(out)")
	}

	// MARK: - WebUIKanban

	@Test("WebUIKanban: the board reorders into a hidden input derived from its id")
	func kanbanWiring() {
		let board = WebUIKanban(columns: [.init("Todo", cards: [.init("a")]), .init("Done", cards: [])], id: "tasks")
		let out = html(board)
		let columns = MintedDOMTarget("tasks").token
		let order = attributeValue("data-reorder", in: out) ?? ""
		#expect(order.hasPrefix("i-"), "the input is minted at the board's declaration site: \(out)")
		#expect(out.contains("class=\"kanban\" id=\"tasks\" data-reorder=\"\(order)\""), "the derived input id: \(out)")
		#expect(out.contains("<input id=\"\(order)\" type=\"hidden\" name=\"order\" value=\"\">"), "the hidden input is rendered: \(out)")
		#expect(out.contains("<div class=\"kanban__column\" id=\"\(columns.child("kanban.column").child(0).domID)\">"), "every column is an id-bearing reorder item: \(out)")
		#expect(out.contains("<div class=\"kanban__column\" id=\"\(columns.child("kanban.column").child(1).domID)\">"), "the second column is one too: \(out)")

		let explicit = html(WebUIKanban(columns: [.init("Todo", cards: [.init("a")])], id: "tasks", reorderInputID: "order-field"))
		#expect(explicit.contains("data-reorder=\"order-field\""), "an explicit input id wins: \(explicit)")
		#expect(explicit.contains("id=\"order-field\""), "the explicit input is rendered: \(explicit)")
		#expect(explicit.contains("id=\"\(columns.child("kanban.column").child(0).domID)\""), "column ids follow the board identity, not the input id: \(explicit)")

		let inert = html(WebUIKanban(columns: [.init("Todo", cards: [.init("a")])]))
		#expect(!inert.contains("data-reorder"), "no id and no input id is inert, not a dead promise: \(inert)")
		#expect(!inert.contains("type=\"hidden\""), "no hidden input either: \(inert)")
		#expect(!inert.contains("kanban__column\" id="), "and no column ids for a reorder that cannot happen: \(inert)")
	}

	// MARK: - WebUIInlineEdit

	@Test("WebUIInlineEdit: the server editing phase carries data-editing and the save form owns the handler")
	func inlineEditWiring() {
		let out = html(WebUIInlineEdit("title", state: .editing, id: "edit", onSave: { _ in .fragments([]) }))
		#expect(out.contains("class=\"inline-edit inline-edit--editing\" id=\"edit\" data-editing"), "the edit root carries the server's editing marker and its id: \(out)")
		#expect(!out.contains("data-inline-edit"), "the retired inline-edit marker shipped: \(out)")
		#expect(!out.contains("id=\"edit\" data-component-id"), "the root is not the save control: \(out)")
		#expect(out.contains("<form data-component-id=\"\(ComponentID(seed: "edit-save").value)\" data-event=\"submit\">"), "the editing form owns the submit handler: \(out)")
		#expect(out.contains("inline-edit__check\" type=\"submit\" id=\"edit-save\" aria-label=\"Save\""), "the check is the form's submit: \(out)")
		#expect(out.contains("inline-edit__pencil\" type=\"reset\" id=\"edit-cancel\""), "the cancel is a native reset: \(out)")
		#expect(out.contains("id=\"edit-input\" name=\"edit-input\" value=\"title\" data-focus-on-appear"), "the editing input carries its stable identity and the focus marker: \(out)")

		let idle = html(WebUIInlineEdit("title", state: .idle, id: "edit", onSave: { _ in .fragments([]) }))
		#expect(!idle.contains("data-editing"), "an idle edit shipped the editing marker: \(idle)")
		#expect(!idle.contains("<form"), "an idle edit shipped the editing form: \(idle)")
	}

	// MARK: - WebUIScrollTop

	@Test("WebUIScrollTop: the affordance scrolls to the document top unless given a target")
	func scrollTopWiring() {
		let top = html(WebUIScrollTop())
		#expect(top.contains(" data-scroll-to>"), "an empty value is the document top: \(top)")
		#expect(!top.contains("data-scroll-to=\"\""), "the bare spelling is canonical: \(top)")
		let targeted = html(WebUIScrollTop(scrollToID: "comments"))
		#expect(targeted.contains("data-scroll-to=\"comments\""), "a target id is honoured: \(targeted)")
	}

	// MARK: - DisclosureGroup

	@Test("DisclosureGroup: a native details whose open state survives a patch")
	func disclosureWiring() {
		let out = html(DisclosureGroup("More", isExpanded: true, id: "more") { Text("hidden") })
		#expect(out.hasPrefix("<details class=\"disclosure\" id=\"more\" data-preserve-open open>"), "the marker needs the id it memoises: \(out)")
		#expect(out.contains("<summary class=\"disclosure__summary\">More</summary>"), "the summary is the label: \(out)")
		#expect(out.contains("class=\"disclosure__body\""), "the body wrapper: \(out)")

		let closed = html(DisclosureGroup("More") { Text("hidden") })
		#expect(!closed.contains("data-preserve-open"), "no id, no promise of preservation: \(closed)")
		#expect(!closed.contains(" open>"), "closed by default: \(closed)")
	}

	// MARK: - DraftSeed

	@Test("DraftSeed: a server seed serializes beside the identity it seeds")
	func draftSeedWiring() throws {
		#expect(DraftSeedAttribute.name == "data-draft-value", "the name is the engine's read key: \(DraftSeedAttribute.name)")
		let rendered = DraftSeed(text: "server-a").serializedAttribute
		#expect(rendered == " data-draft-value=\"server-a\"", "the seed is the attribute's value: \(rendered)")

		let seeded = html(Input(id: "seed").behavior(DraftIdentity(key: "a")).behavior(DraftSeed(text: "server-a")))
		let start = try #require(seeded.range(of: "<input"), "no input tag in: \(seeded)")
		let end = try #require(seeded[start.upperBound...].firstIndex(of: ">"), "the input tag never closes: \(seeded)")
		let tag = seeded[start.lowerBound..<end]
		#expect(tag.contains("data-draft-id=\"a\""), "the identity is on the control: \(seeded)")
		#expect(tag.contains("data-draft-value=\"server-a\""), "the seed rides the same control: \(seeded)")
	}

	// MARK: - ReadingKeys

	@Test("ReadingKeys: a bare presence marker on the element that scrolls")
	func readingKeysWiring() {
		let attribute = ReadingKeys().serializedAttribute
		#expect(attribute == " data-reading-keys", "a presence marker is the bare spelling: \(attribute)")
		#expect(ReadingKeysAttribute.name == "data-reading-keys", "the name is the dispatch key: \(ReadingKeysAttribute.name)")

		let out = html(Element(.div) { Text("lines") }.behavior(ReadingKeys()))
		#expect(out.contains("data-reading-keys"), "the marker reaches the element: \(out)")
		#expect(!out.contains("data-reading-keys=\""), "and never carries a value: \(out)")
	}
}
