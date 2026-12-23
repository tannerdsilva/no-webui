import Testing
import WebUI

// `DrawerToggleButton` and `DrawerScrim` are the two controls every drawer
// needs and nothing else. zero css opinion — the caller names a class (or
// none) and styles the shape the structure already describes.
//
// the toggle is a native invoker (WA-16): `commandfor="<drawerID>"` names the
// drawer's `<dialog data-dialog>` and `command="show-modal"` opens it modally.
// the WA-10 dialog bridge leaves a command-managed dialog closed until it is
// invoked, opens it through the browser's invoker command (or `showModal()`
// where invoker commands are absent), and the browser owns Escape, the
// backdrop and the focus return to the invoker. the scrim no longer carries a
// toggle marker: a modal drawer's backdrop is the browser's `::backdrop`.
//
// `aria-expanded` and `aria-hidden` are always emitted. `expanded: false` is
// the byte `aria-expanded="false"`, never an absent attribute: absence reads
// as "unknown", which is a different statement from "collapsed".
//
// the emit order is the contract a class-based drawer layers on: the button is
// `type`, `id`, `class`, `commandfor`, `command`, `aria-expanded`,
// `aria-label`; the scrim is `id`, `class`, `aria-hidden`. every byte
// expectation compares whole documents: a reordered attribute, a stray class,
// or a lost `type="button"` is a failure rather than a detail.

@Suite("headless drawer")
struct HeadlessDrawerTests {

	// MARK: - rendered bytes

	@Test("the default toggle is a type=button carrying the drawer invoker and the collapsed state")
	func toggleDefaultBytes() {
		let html = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open menu").markup.html
		#expect(
			html == "<button type=\"button\" commandfor=\"nav\" command=\"show-modal\" aria-expanded=\"false\" aria-label=\"Open menu\">Menu</button>",
			"the toggle bytes moved: \(html)"
		)
	}

	@Test("every toggle option lands in the documented order")
	func toggleAllOptionsBytes() {
		let html = DrawerToggleButton(
			"Menu",
			id: "b1",
			target: "nav",
			ariaLabel: "Open menu",
			expanded: true,
			class: .init("t")
		).markup.html
		#expect(
			html == "<button type=\"button\" id=\"b1\" class=\"t\" commandfor=\"nav\" command=\"show-modal\" aria-expanded=\"true\" aria-label=\"Open menu\">Menu</button>",
			"the layered toggle bytes moved: \(html)"
		)
	}

	@Test("the default scrim is one empty div carrying the hidden state and no toggle marker")
	func scrimDefaultBytes() {
		let html = DrawerScrim(target: "nav").markup.html
		#expect(
			html == "<div aria-hidden=\"true\"></div>",
			"the scrim bytes moved: \(html)"
		)
		#expect(!html.contains("data-drawer-toggle"), "the retired marker shipped: \(html)")
	}

	@Test("every scrim option lands in the documented order")
	func scrimAllOptionsBytes() {
		let html = DrawerScrim(id: "sc", target: "nav", class: .init("s")).markup.html
		#expect(
			html == "<div id=\"sc\" class=\"s\" aria-hidden=\"true\"></div>",
			"the layered scrim bytes moved: \(html)"
		)
	}

	// MARK: - always-present state

	@Test("expanded false ships aria-expanded=false instead of omitting the attribute")
	func expandedIsAlwaysPresent() {
		let collapsed = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open menu", expanded: false).markup.html
		let expanded = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open menu", expanded: true).markup.html
		#expect(collapsed.contains("aria-expanded=\"false\""), "the collapsed state went missing: \(collapsed)")
		#expect(expanded.contains("aria-expanded=\"true\""), "the expanded state went missing: \(expanded)")
		#expect(!collapsed.contains("aria-expanded=\"\""), "the state shipped empty: \(collapsed)")
	}

	@Test("the scrim always ships aria-hidden=true")
	func scrimIsAlwaysHidden() {
		let plain = DrawerScrim(target: "nav").markup.html
		let layered = DrawerScrim(id: "sc", target: "nav", class: .init("s")).markup.html
		#expect(plain.contains("aria-hidden=\"true\""), "the hidden state went missing: \(plain)")
		#expect(layered.contains("aria-hidden=\"true\""), "the hidden state went missing: \(layered)")
	}

	// MARK: - zero css opinion

	@Test("neither default control ships a class attribute")
	func noDefaultClasses() {
		let toggle = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open menu").markup.html
		let scrim = DrawerScrim(target: "nav").markup.html
		#expect(!toggle.contains("class="), "a class attribute shipped on the default toggle: \(toggle)")
		#expect(!scrim.contains("class="), "a class attribute shipped on the default scrim: \(scrim)")
	}

	// MARK: - escaping

	@Test("a hostile aria label escapes through the aria door")
	func hostileAriaLabelEscapes() {
		let html = DrawerToggleButton("Menu", target: "nav", ariaLabel: "Open \"menu\" & <now>").markup.html
		#expect(
			html == "<button type=\"button\" commandfor=\"nav\" command=\"show-modal\" aria-expanded=\"false\" aria-label=\"Open &quot;menu&quot; &amp; &lt;now&gt;\">Menu</button>",
			"the aria label did not escape: \(html)"
		)
		#expect(!html.contains("<now>"), "raw markup escaped the aria door: \(html)")
	}

	@Test("the label text escapes at the buffer door and stays inert")
	func labelTextEscapes() {
		let html = DrawerToggleButton("<b>Menu</b>", target: "nav", ariaLabel: "Open menu").markup.html
		#expect(
			html == "<button type=\"button\" commandfor=\"nav\" command=\"show-modal\" aria-expanded=\"false\" aria-label=\"Open menu\">&lt;b&gt;Menu&lt;/b&gt;</button>",
			"the label text did not escape: \(html)"
		)
		#expect(!html.contains("<b>"), "raw markup escaped the label door: \(html)")
	}
}
