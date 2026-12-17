import Testing
import WebUI

// `Popover` and `Menu` are the two headless overlay roots: the element that
// carries the engine's open/dismiss contract and nothing else. zero css
// opinion — the caller names a class or none, renders its own trigger outside
// the root, and puts whatever it wants inside it.
//
// `data-open` carries the serial rather than a bare marker: the engine gates
// dismissal on presence and watches the attribute, so a changed value re-fires
// the open pass on a re-open while a repeat of the same value does not. the
// serial is the caller's re-open signal.
//
// the emit order is the contract a class-based overlay layers on, so every
// expectation compares whole documents: a reordered attribute, a stray class,
// or a wrapper element is a failure rather than a detail.

/// the action family the `.onAction` container test decodes. the type is this
/// file's own — `Menu` must work as a container for any `DecodableAction`.
private enum OverlayAction: DecodableAction {
	case pin(String)

	static let family = "overlay"

	var parts: [ActionPart] {
		switch self {
		case .pin(let session):
			return [ActionPart("pin"), ActionPart(session)]
		}
	}

	init?(parts: [ActionPart]) {
		guard parts.count == 2, parts[0].decoded == "pin", let session = parts[1].decoded else { return nil }
		self = .pin(session)
	}
}

@Suite("headless overlays")
struct HeadlessOverlayTests {

	// MARK: - popover bytes

	@Test("a closed popover is its children and nothing else")
	func popoverClosed() {
		let html = Popover(openSerial: nil) { Text("body") }.markup.html
		#expect(
			html == "<div>body</div>",
			"a closed layer emitted a marker: \(html)"
		)
	}

	@Test("an open popover carries the serial before the dismiss marker")
	func popoverOpen() {
		let html = Popover(openSerial: 1) { Text("body") }.markup.html
		#expect(
			html == "<div data-open=\"1\" data-dismiss>body</div>",
			"the open bytes moved: \(html)"
		)
	}

	@Test("class, id, serial and focus return land in the documented order")
	func popoverFull() {
		let html = Popover(id: "p1", class: ClassName("pop"), openSerial: 2, focusReturn: "opener") {
			Text("body")
		}.markup.html
		#expect(
			html == "<div class=\"pop\" id=\"p1\" data-open=\"2\" data-focus-return=\"opener\" data-dismiss>body</div>",
			"the layered bytes moved: \(html)"
		)
	}

	// MARK: - menu bytes

	@Test("a bare menu is the role and the roving marker")
	func menuBare() {
		let html = Menu { Text("body") }.markup.html
		#expect(
			html == "<div role=\"menu\" data-roving>body</div>",
			"the bare bytes moved: \(html)"
		)
	}

	@Test("an open menu keeps the serial ahead of the role")
	func menuOpen() {
		let html = Menu(openSerial: 3) { Text("body") }.markup.html
		#expect(
			html == "<div data-open=\"3\" role=\"menu\" data-roving data-dismiss>body</div>",
			"the open bytes moved: \(html)"
		)
	}

	@Test("roving: false drops the marker and nothing else")
	func menuWithoutRoving() {
		let html = Menu(roving: false) { Text("body") }.markup.html
		#expect(
			html == "<div role=\"menu\">body</div>",
			"the non-roving bytes moved: \(html)"
		)
	}

	// the dismiss marker belongs to an OPEN layer, not to the root: a closed
	// popover/menu must not register as a dismiss surface, must not close on a
	// click inside itself, and must not answer an ancestor layer's dismiss.

	@Test("only an open layer carries the dismiss marker")
	func dismissIsOpenState() {
		let closedPopover = Popover(openSerial: nil) { Text("body") }.markup.html
		let openPopover = Popover(openSerial: 1) { Text("body") }.markup.html
		let closedMenu = Menu { Text("body") }.markup.html
		let openMenu = Menu(openSerial: 1) { Text("body") }.markup.html
		#expect(!closedPopover.contains("data-dismiss"), "a closed popover is a dismiss surface: \(closedPopover)")
		#expect(openPopover.contains("data-dismiss"), "an open popover is not dismissible: \(openPopover)")
		#expect(!closedMenu.contains("data-dismiss"), "a closed menu is a dismiss surface: \(closedMenu)")
		#expect(openMenu.contains("data-dismiss"), "an open menu is not dismissible: \(openMenu)")
	}

	// MARK: - zero css opinion

	@Test("neither default emits a class attribute")
	func defaultsHaveNoClass() {
		let popover = Popover(openSerial: nil) { Text("body") }.markup.html
		let menu = Menu { Text("body") }.markup.html
		#expect(!popover.contains("class="), "a class attribute shipped on the popover: \(popover)")
		#expect(!menu.contains("class="), "a class attribute shipped on the menu: \(menu)")
	}

	// MARK: - absence is not an empty value

	@Test("a nil serial emits no data-open at all")
	func nilSerialOmitsDataOpen() {
		let popover = Popover(openSerial: nil) { Text("body") }.markup.html
		let menu = Menu { Text("body") }.markup.html
		#expect(!popover.contains("data-open"), "a closed popover shipped an open marker: \(popover)")
		#expect(!menu.contains("data-open"), "a closed menu shipped an open marker: \(menu)")
	}

	@Test("a nil focus return emits no marker")
	func nilFocusReturnOmitsMarker() {
		let html = Popover(openSerial: 1) { Text("body") }.markup.html
		#expect(!html.contains("data-focus-return"), "a focus marker shipped without an id: \(html)")
	}

	// MARK: - the typed action container

	// `Menu` is only half a menu without dispatch: the items a caller renders
	// inside it carry `data-action` and register nothing, so the root has to be
	// able to run `.onAction`. that door mints a `data-component-id` on the
	// root and registers exactly one handler.

	@Test("Menu is an .onAction container: the root routes and one handler registers")
	func menuAsActionContainer() async {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			Menu(id: "actions", openSerial: 4) { Text("body") }
				.onAction(OverlayAction.self) { _ in }
				.markup.html
		}
		#expect(router.handlerCount == 1, "the container registered \(router.handlerCount) handlers")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "actions").value)\""), "the menu root did not route: \(html)")
		#expect(html.contains("data-event=\"click\""), "the container did not declare its event: \(html)")
		#expect(html.contains("role=\"menu\""), "the menu root lost its role: \(html)")
		#expect(html.contains("data-dismiss"), "the menu root lost its dismiss marker: \(html)")
	}
}
