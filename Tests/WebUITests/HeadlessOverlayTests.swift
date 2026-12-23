import Testing
import WebUI

// `Popover` and `Menu` are the two headless overlay roots: the element that
// carries the native popover contract and nothing else. zero css opinion — the
// caller names a class or none, renders its own trigger outside the root, and
// puts whatever it wants inside it.
//
// the panel is a native `popover`: the browser owns the top layer, light
// dismiss and Escape, and the server-open state is the bare `data-popover`
// marker the boot bridge maps onto `showPopover()` (`popover`) — a closed root
// carries `popover` alone and the browser hides it, an open one adds
// `data-popover`. no `data-open`, no dismiss marker.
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

	@Test("a closed popover is its native panel and nothing else")
	func popoverClosed() {
		let html = Popover(openSerial: nil) { Text("body") }.markup.html
		#expect(
			html == "<div popover>body</div>",
			"a closed layer emitted an open marker: \(html)"
		)
	}

	@Test("an open popover carries the server-open marker on its native panel")
	func popoverOpen() {
		let html = Popover(openSerial: 1) { Text("body") }.markup.html
		#expect(
			html == "<div popover data-popover>body</div>",
			"the open bytes moved: \(html)"
		)
	}

	@Test("class, id, the popover marker and focus return land in the documented order")
	func popoverFull() {
		let html = Popover(id: "p1", class: ClassName("pop"), openSerial: 2, focusReturn: "opener") {
			Text("body")
		}.markup.html
		#expect(
			html == "<div class=\"pop\" id=\"p1\" popover data-popover data-focus-return=\"opener\">body</div>",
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

	@Test("an open menu is a native popover panel ahead of the role")
	func menuOpen() {
		let html = Menu(openSerial: 3) { Text("body") }.markup.html
		#expect(
			html == "<div popover data-popover role=\"menu\" data-roving>body</div>",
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

	// the server-open marker belongs to an OPEN overlay, not to the static
	// container: a closed popover/menu must not ask the boot bridge to show it,
	// and no overlay emits the retired dismiss marker any more.

	@Test("only an open overlay carries the server-open marker")
	func serverOpenIsOpenState() {
		let closedPopover = Popover(openSerial: nil) { Text("body") }.markup.html
		let openPopover = Popover(openSerial: 1) { Text("body") }.markup.html
		let closedMenu = Menu { Text("body") }.markup.html
		let openMenu = Menu(openSerial: 1) { Text("body") }.markup.html
		#expect(!closedPopover.contains("data-popover"), "a closed popover is marked open: \(closedPopover)")
		#expect(openPopover.contains("data-popover"), "an open popover is not marked open: \(openPopover)")
		#expect(!closedMenu.contains("data-popover"), "a closed menu is marked open: \(closedMenu)")
		#expect(openMenu.contains("data-popover"), "an open menu is not marked open: \(openMenu)")
		for html in [closedPopover, openPopover, closedMenu, openMenu] {
			#expect(!html.contains("data-dismiss"), "a retired dismiss marker shipped: \(html)")
			#expect(!html.contains("data-open"), "a retired open marker shipped: \(html)")
		}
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

	@Test("a nil serial emits no server-open marker at all")
	func nilSerialOmitsServerOpenMarker() {
		let popover = Popover(openSerial: nil) { Text("body") }.markup.html
		let menu = Menu { Text("body") }.markup.html
		#expect(!popover.contains("data-popover"), "a closed popover shipped an open marker: \(popover)")
		#expect(!menu.contains("data-popover"), "a closed menu shipped an open marker: \(menu)")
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
		#expect(html.contains(" popover data-popover"), "the open menu root lost its native popover panel: \(html)")
		#expect(!html.contains("data-dismiss"), "the menu root kept a retired dismiss marker: \(html)")
	}
}
