import Testing
import WebUI
import WebUIDesignSystem

// composition parity: every styled overlay/control component now composes over
// its headless primitive (`Dialog`, `DrawerScrim`, `Menu`, `Popover`, `Switch`,
// `UploadZone`), and these are the exact bytes each one shipped BEFORE the
// composition landed. every expectation is a whole document, so a reordered
// attribute, a stray class or an extra wrapper is a failure rather than a
// detail. the wired cases run inside one `RenderContext` and in the order the
// pre-change capture rendered them, because the minted ids (`c0`, `e0`, ...)
// are the pass's counter.

/// the root id a wired, id-less modal minted.
///
/// `Dismissible.makeDismissal` mints a *structural* identity (the token's
/// `i-…` spelling), not the `e0` counter these byte pins used to spell, so the
/// expected bytes below take the id from the render and pin everything else.
private func modalRootID(in html: String) -> String {
	guard let range = html.range(of: "class=\"modal-overlay\" id=\"") else { return "" }
	return String(html[range.upperBound...].prefix { $0 != "\"" })
}

@Suite("overlay composition parity")
struct OverlayCompositionParityTests {

	@Test("WebUIModal composes over Dialog with unchanged bytes")
	func modal() {

		#expect(WebUIModal(title: "Confirm") { Text("body") }.markup.html == "<div class=\"modal-overlay\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"-title\">Confirm</h2><button class=\"modal__close\" data-dismiss aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div></div></div>", "modal.bare bytes moved")
		#expect(WebUIModal(title: "Confirm", id: "m1") { Text("body") }.markup.html == "<div class=\"modal-overlay\" id=\"m1\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"m1-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"m1-title\">Confirm</h2><button class=\"modal__close\" data-dismiss aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div></div></div>", "modal.id bytes moved")
		#expect(WebUIModal(title: "Confirm") { Text("body") } footer: { Text("actions") }.markup.html == "<div class=\"modal-overlay\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"-title\">Confirm</h2><button class=\"modal__close\" data-dismiss aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div><div class=\"modal__footer\">actions</div></div></div>", "modal.footer bytes moved")
		#expect(WebUIModal(title: "Confirm", id: "m1") { Text("body") } footer: { Text("actions") }.markup.html == "<div class=\"modal-overlay\" id=\"m1\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"m1-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"m1-title\">Confirm</h2><button class=\"modal__close\" data-dismiss aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div><div class=\"modal__footer\">actions</div></div></div>", "modal.id.footer bytes moved")
		#expect(WebUIModal(title: "<script>", id: "m\" onfocus=\"alert(1)") { Text("<b>&") }.markup.html == "<div class=\"modal-overlay\" id=\"m&quot; onfocus=&quot;alert(1)\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"m&amp;quot; onfocus=&amp;quot;alert(1)-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"m&quot; onfocus=&quot;alert(1)-title\">&lt;script&gt;</h2><button class=\"modal__close\" data-dismiss aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">&lt;b&gt;&amp;</div></div></div>", "hostile modal bytes moved")
	}

	@Test("WebUIModal keeps the dismissal id precedence and the minted pair order")
	func modalWired() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			(
				WebUIModal(title: "Confirm", id: "m1") { Text("body") }
					.onDismiss { me, _ in [me.remove()] }.markup.html,
				WebUIModal(title: "Confirm") { Text("body") }
					.onDismiss { me, _ in [me.remove()] }.markup.html
			)
		}

		#expect(html.0 == "<div class=\"modal-overlay\" id=\"m1\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"m1-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"m1-title\">Confirm</h2><button class=\"modal__close\" data-dismiss data-component-id=\"c0\" data-event=\"click\" aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div></div></div>", "modal.wired.id bytes moved")
		let minted = modalRootID(in: html.1)
		#expect(minted.hasPrefix("i-"), "the id-less modal root is a token, got \(minted)")
		#expect(html.1 == "<div class=\"modal-overlay\" id=\"\(minted)\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"-title\">Confirm</h2><button class=\"modal__close\" data-dismiss data-component-id=\"c1\" data-event=\"click\" aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">body</div></div></div>", "modal.wired.noid bytes moved")
	}

	@Test("WebUIDrawer composes its scrim over DrawerScrim with unchanged bytes")
	func drawer() {

		#expect(WebUIDrawer { Text("body") }.markup.html == "<div class=\"drawer drawer--right\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__panel\" data-dismiss><div class=\"drawer__content\">body</div></div></div>", "drawer.bare bytes moved")
		#expect(WebUIDrawer(title: "Filters") { Text("body") }.markup.html == "<div class=\"drawer drawer--right\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__panel\" data-dismiss><div class=\"drawer__header\"><div class=\"drawer__title\">Filters</div><button class=\"drawer__close\" data-dismiss aria-label=\"Close\">×</button></div><div class=\"drawer__content\">body</div></div></div>", "drawer.title bytes moved")
		#expect(WebUIDrawer(id: "d1") { Text("body") }.markup.html == "<div class=\"drawer drawer--right\" id=\"d1\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d1\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__content\">body</div></div></div>", "drawer.id bytes moved")
		#expect(WebUIDrawer(title: "Filters", id: "d1") { Text("body") }.markup.html == "<div class=\"drawer drawer--right\" id=\"d1\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d1\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\">Filters</div><button class=\"drawer__close\" id=\"d1-close\" data-dismiss data-drawer-toggle=\"d1\" aria-label=\"Close\">×</button></div><div class=\"drawer__content\">body</div></div></div>", "drawer.title.id bytes moved")
		#expect(WebUIDrawer(title: "Filters", id: "d1") { Text("body") } footer: { Text("actions") }.markup.html == "<div class=\"drawer drawer--right\" id=\"d1\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d1\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\">Filters</div><button class=\"drawer__close\" id=\"d1-close\" data-dismiss data-drawer-toggle=\"d1\" aria-label=\"Close\">×</button></div><div class=\"drawer__content\">body</div><div class=\"drawer__footer\">actions</div></div></div>", "drawer.title.id.footer bytes moved")
		#expect(WebUIDrawer(title: "Filters", edge: .left, size: .sm, id: "d1") { Text("body") }.markup.html == "<div class=\"drawer drawer--left drawer--sm\" id=\"d1\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d1\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\">Filters</div><button class=\"drawer__close\" id=\"d1-close\" data-dismiss data-drawer-toggle=\"d1\" aria-label=\"Close\">×</button></div><div class=\"drawer__content\">body</div></div></div>", "drawer.edge.size bytes moved")
		#expect(WebUIDrawer(title: "<t>", id: "d\" onload=\"x") { Text("&") }.markup.html == "<div class=\"drawer drawer--right\" id=\"d&quot; onload=&quot;x\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d&quot; onload=&quot;x\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\">&lt;t&gt;</div><button class=\"drawer__close\" id=\"d&quot; onload=&quot;x-close\" data-dismiss data-drawer-toggle=\"d&quot; onload=&quot;x\" aria-label=\"Close\">×</button></div><div class=\"drawer__content\">&amp;</div></div></div>", "h.drawer bytes moved")
	}

	@Test("WebUIDrawer keeps the wired root pair before the role")
	func drawerWired() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			WebUIDrawer(title: "Filters", id: "d1", onDismiss: { _ in [] }) { Text("body") }.markup.html
		}

		#expect(html == "<div class=\"drawer drawer--right\" id=\"d1\" data-component-id=\"d1\" data-event=\"click\" role=\"dialog\" aria-modal=\"true\"><div class=\"drawer__scrim\" data-drawer-toggle=\"d1\"></div><div class=\"drawer__panel\" data-dismiss tabindex=\"-1\"><div class=\"drawer__header\"><div class=\"drawer__title\">Filters</div><button class=\"drawer__close\" id=\"d1-close\" data-dismiss data-drawer-toggle=\"d1\" aria-label=\"Close\">×</button></div><div class=\"drawer__content\">body</div></div></div>", "drawer.wired.id bytes moved")
	}

	@Test("WebUIMenu composes over Menu with unchanged bytes")
	func menu() {

		#expect(WebUIMenu<String>(items: [WebUIMenu<String>.Item("Only")]).markup.html == "<div class=\"menu\" role=\"menu\"><button class=\"menu__item\" role=\"menuitem\"><span class=\"menu__label\">Only</span></button></div>", "menu.one bytes moved")
		#expect(WebUIMenu<String>(items: [WebUIMenu<String>.Item("Only")], panel: true).markup.html == "<div class=\"menu menu__panel\" role=\"menu\"><button class=\"menu__item\" role=\"menuitem\"><span class=\"menu__label\">Only</span></button></div>", "menu.panel bytes moved")
		#expect(WebUIMenu<String>(items: [WebUIMenu<String>.Item("Only")], header: "Actions", search: "Find").markup.html == "<div class=\"menu\" role=\"menu\"><div class=\"menu__header\">Actions</div><div class=\"menu__search\"><input type=\"search\" placeholder=\"Find\" aria-label=\"Find\"></div><button class=\"menu__item\" role=\"menuitem\"><span class=\"menu__label\">Only</span></button></div>", "menu.header.search bytes moved")
		#expect(WebUIMenu<String>(items: [
			WebUIMenu<String>.Item("One", active: true),
			WebUIMenu<String>.Item("Two", hint: "Ctrl 2", submenu: true, dividerBefore: true),
			WebUIMenu<String>.Item("Three", avatar: "DA", section: "Group"),
			WebUIMenu<String>.Item("Four", disabled: true, danger: true),
			WebUIMenu<String>.Item("Five", shortcut: "⌘C", icon: .copy),
		]).markup.html == "<div class=\"menu\" role=\"menu\"><button class=\"menu__item menu__item--active\" role=\"menuitem\"><span class=\"menu__label\">One</span></button><div class=\"menu__divider\"></div><button class=\"menu__item menu__item--has-sub\" role=\"menuitem\"><span class=\"menu__label\">Two</span><span class=\"menu__hint\">Ctrl 2</span></button><span class=\"menu__section\">Group</span><button class=\"menu__item\" role=\"menuitem\"><span class=\"menu__avatar\"><span class=\"avatar avatar--initials avatar--sm\">DA</span></span><span class=\"menu__label\">Three</span></button><button class=\"menu__item menu__item--danger\" role=\"menuitem\" disabled><span class=\"menu__label\">Four</span></button><button class=\"menu__item\" role=\"menuitem\"><span class=\"menu__icon\"><svg class=\"icon icon--sm\" viewBox=\"0 0 24 24\" width=\"0.75em\" height=\"0.75em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" aria-hidden=\"true\"><rect x=\"9\" y=\"9\" width=\"13\" height=\"13\" rx=\"2\" ry=\"2\"/><path d=\"M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1\"/></svg></span><span class=\"menu__label\">Five</span><span class=\"menu__shortcut\">⌘C</span></button></div>", "menu.full bytes moved")
		#expect(WebUIMenu<String>(items: [WebUIMenu<String>.Item("Only")], id: "cm").markup.html == "<div class=\"menu\" id=\"cm\" role=\"menu\"><button class=\"menu__item\" id=\"cm-item-0\" role=\"menuitem\"><span class=\"menu__label\">Only</span></button></div>", "menu.id bytes moved")
		#expect(WebUIMenu<String>(items: [
			WebUIMenu<String>.Item("<One>", shortcut: "&\""),
			WebUIMenu<String>.Item("Two", hint: "\"", section: "<s>"),
		], id: "c\"m", header: "<h>", search: "\"", panel: true).markup.html == "<div class=\"menu menu__panel\" id=\"c&quot;m\" role=\"menu\"><div class=\"menu__header\">&lt;h&gt;</div><div class=\"menu__search\"><input type=\"search\" placeholder=\"&quot;\" aria-label=\"&quot;\"></div><button class=\"menu__item\" id=\"c&quot;m-item-0\" role=\"menuitem\"><span class=\"menu__label\">&lt;One&gt;</span><span class=\"menu__shortcut\">&amp;&quot;</span></button><span class=\"menu__section\">&lt;s&gt;</span><button class=\"menu__item\" id=\"c&quot;m-item-1\" role=\"menuitem\"><span class=\"menu__label\">Two</span><span class=\"menu__hint\">&quot;</span></button></div>", "h.menu bytes moved")
	}

	@Test("WebUIMenu keeps its routing pair ahead of the menu role")
	func menuWired() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			(
				WebUIMenu<String>(items: [WebUIMenu<String>.Item("Only")], id: "cm", onSelect: { _ in [] }).markup.html,
				WebUIMenu<String>(items: [WebUIMenu<String>.Item("x")], id: "c\"m", onSelect: { _ in [] }).markup.html
			)
		}

		#expect(html.0 == "<div class=\"menu\" id=\"cm\" data-component-id=\"cm\" data-event=\"click\" role=\"menu\"><button class=\"menu__item\" id=\"cm-item-0\" role=\"menuitem\"><span class=\"menu__label\">Only</span></button></div>", "menu.wired.id bytes moved")
		#expect(html.1 == "<div class=\"menu\" id=\"c&quot;m\" data-component-id=\"c&quot;m\" data-event=\"click\" role=\"menu\"><button class=\"menu__item\" id=\"c&quot;m-item-0\" role=\"menuitem\"><span class=\"menu__label\">x</span></button></div>", "hostile menu wired bytes moved")
	}

	@Test("WebUIPopover composes over a closed Popover with unchanged bytes")
	func popover() {

		#expect(WebUIPopover(title: "Info", text: "tip").markup.html == "<div class=\"popover popover--bottom\"><span class=\"popover__arrow\"></span><div class=\"popover__title\">Info</div><div class=\"popover__text\">tip</div></div>", "popover.text bytes moved")
		#expect(WebUIPopover(title: "Info", text: "tip") { Text("act") }.markup.html == "<div class=\"popover popover--bottom\"><span class=\"popover__arrow\"></span><div class=\"popover__title\">Info</div><div class=\"popover__text\">tip</div><div class=\"popover__actions\">act</div></div>", "popover.content bytes moved")
		#expect(WebUIPopover(side: .top) { Text("act") }.markup.html == "<div class=\"popover popover--top\"><span class=\"popover__arrow\"></span><div class=\"popover__actions\">act</div></div>", "popover.content.only bytes moved")
		#expect(WebUIPopover(title: "Info", side: .left).markup.html == "<div class=\"popover popover--left\"><span class=\"popover__arrow\"></span><div class=\"popover__title\">Info</div></div>", "popover.title.only bytes moved")
		#expect(WebUIPopover().markup.html == "<div class=\"popover popover--bottom\"><span class=\"popover__arrow\"></span></div>", "popover.empty bytes moved")
		#expect(WebUIPopover(title: "<t>", text: "&\"").markup.html == "<div class=\"popover popover--bottom\"><span class=\"popover__arrow\"></span><div class=\"popover__title\">&lt;t&gt;</div><div class=\"popover__text\">&amp;&quot;</div></div>", "h.popover bytes moved")
	}

	@Test("WebUIToggle composes over Switch with unchanged bytes")
	func toggle() {

		#expect(WebUIToggle("Enabled").markup.html == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">Enabled</span></label>", "toggle.bare bytes moved")
		#expect(WebUIToggle("Enabled", checked: true, size: .lg).markup.html == "<label class=\"toggle toggle--lg\"><input type=\"checkbox\" class=\"toggle__input\" checked><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">Enabled</span></label>", "toggle.checked bytes moved")
		#expect(WebUIToggle("Enabled", labelLeft: true).markup.html == "<label class=\"toggle toggle--label-left\"><span class=\"toggle__label\">Enabled</span><input type=\"checkbox\" class=\"toggle__input\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span></label>", "toggle.labelLeft bytes moved")
		#expect(WebUIToggle("Enabled", loading: true, disabled: true).markup.html == "<label class=\"toggle toggle--loading toggle--disabled\"><input type=\"checkbox\" class=\"toggle__input\" disabled><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">Enabled</span></label>", "toggle.flags bytes moved")
		#expect(WebUIToggle("Enabled", id: "tg").markup.html == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\" id=\"tg-input\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">Enabled</span></label>", "toggle.id bytes moved")
		#expect(WebUIToggle().markup.html == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span></label>", "toggle.noLabel bytes moved")
		#expect(WebUIToggle("<l>", checked: true, id: "t\"g").markup.html == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\" id=\"t&quot;g-input\" checked><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">&lt;l&gt;</span></label>", "h.toggle bytes moved")
	}

	@Test("WebUIToggle keeps the derived input id on the routing pair")
	func toggleWired() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			(
				WebUIToggle("Enabled", id: "tg", onChange: { _ in [] }).markup.html,
				WebUIToggle("l", id: "t\"g", onChange: { _ in [] }).markup.html
			)
		}

		#expect(html.0 == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\" id=\"tg-input\" data-component-id=\"tg-input\" data-event=\"change\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">Enabled</span></label>", "toggle.wired.id bytes moved")
		#expect(html.1 == "<label class=\"toggle\"><input type=\"checkbox\" class=\"toggle__input\" id=\"t&quot;g-input\" data-component-id=\"t&quot;g-input\" data-event=\"change\"><span class=\"toggle__track\"><span class=\"toggle__thumb\"></span></span><span class=\"toggle__label\">l</span></label>", "hostile toggle wired bytes moved")
	}

	@Test("WebUIDropZone composes over UploadZone with unchanged bytes")
	func dropzone() {

		#expect(WebUIDropZone("Drop files").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.bare bytes moved")
		#expect(WebUIDropZone("Drop files", hint: "or click", hover: true).markup.html == "<div class=\"dropzone dropzone--hover\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><div class=\"file-drop__hint\">or click</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.hint.hover bytes moved")
		#expect(WebUIDropZone("Drop files", id: "dz").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\" data-component-id=\"dz\" data-event=\"upload-complete\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.id bytes moved")
		#expect(WebUIDropZone("Drop files", nameTemplate: UploadNameTemplate(template: "{name}-{date}")).markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-name-template=\"{name}-{date}\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.template bytes moved")
		#expect(WebUIDropZone("Drop files", destination: .folder(path: "a/b")).markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"a/b\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.folder bytes moved")
		#expect(WebUIDropZone("<d>", hint: "&\"").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">&lt;d&gt;</div><div class=\"file-drop__hint\">&amp;&quot;</div><input type=\"file\" style=\"display:none\"></div>", "h.dropzone bytes moved")
		#expect(WebUIDropZone("d", route: "/u\"p").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/u&quot;p\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">d</div><input type=\"file\" style=\"display:none\"></div>", "h.dropzone.route bytes moved")
	}

	@Test("a wired dismissal mints around a footer and keeps the legacy marker")
	func modalWiredHostile() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			WebUIModal(title: "T") { Text("b") } footer: { Text("f") }
				.onDismiss { me, _ in [me.remove()] }.markup.html
		}

		let minted = modalRootID(in: html)
		#expect(minted.hasPrefix("i-"), "the id-less modal root is a token, got \(minted)")
		#expect(html == "<div class=\"modal-overlay\" id=\"\(minted)\"><div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"-title\"><div class=\"modal__header\"><h2 class=\"modal__title\" id=\"-title\">T</h2><button class=\"modal__close\" data-dismiss data-component-id=\"c0\" data-event=\"click\" aria-label=\"Close\">&times;</button></div><div class=\"modal__body\">b</div><div class=\"modal__footer\">f</div></div></div>", "hostile modal wired footer bytes moved")
	}

}
