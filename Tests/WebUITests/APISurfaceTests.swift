import Testing
import Foundation
import WebUI
import WebUIDesignSystem
import WebUIAuth
import WebUIBuild
import WebUIServer
import WebUIChart

// MARK: - Public API surface pins
//
// this suite is the enforcement arm of `Documentation/STABILITY.md`: every
// consumer-facing initializer is referenced here at compile time, and every
// component's render contract (class / role / escaping markers) is asserted.
// if a public API member changes shape or a component stops emitting its
// documented markup, this suite fails to compile or to pass — the "years of
// stability" promise is checked in-repo, not merely promised.
//
// (the `WebUIChart` product is pinned by its own `ChartTests`.)

/// the csrf scopes this surface pin exercises: named once so the caret below
/// reads as the typed door rather than a raw form id.
private enum APISurfaceForm: String, CSRFScope {
	case login
	case logout
}

private func rendered(_ view: some View) -> String {
	view.markup.html
}

/// the markup a view renders and the host layer its walk compiles, so a folded
/// style is pinned twice: the class on the element, and the rule in the sheet.
private func renderedPage(_ view: some View) -> (html: String, sheet: String) {
	let node = view.viewNode
	let page = WebUIDocument(body: node, title: "surface", includeRuntime: false, stylesheetURL: nil)
	return (node.markup.html, page.harvestedManifest.compiledStyles.css)
}

// MARK: - the asset toolkit

// the public surface `Documentation/ASSETS.md` documents, referenced here at compile time
// and asserted where it can drift: the protocol's stamp convention, the pairing value's url
// and registration, and the emitter's receipt.

@Test("the asset toolkit's public surface pins its contract")
func assetToolkitSurfacePins() throws {
	// WebUIShippedAsset (WebUI): the shape generated code conforms to.
	struct Pinned: WebUIShippedAsset {
		static let contentType = "text/css; charset=utf-8"
		static let stamp = "dc8a9766bbab"
		static let body: [UInt8] = Array(":root { --probe: 1 }\n".utf8)
		static let gzip: [UInt8]? = nil
	}

	// WebUIAsset (WebUIWire): url and registration from one value.
	let shipped = WebUIAsset(Pinned.self, path: "/ui/pinned.css")
	#expect(shipped.url == "/ui/pinned.css?v=dc8a9766bbab")
	#expect(shipped.registration.path == "/ui/pinned.css")
	#expect(shipped.registration.immutable)
	#expect(shipped.registration.cacheSeconds == 31536000)
	let fromText = WebUIAsset(path: "/ui/pinned.css", text: ":root { --probe: 1 }\n", contentType: "text/css; charset=utf-8")
	#expect(fromText.url == shipped.url, "the same bytes and path are the same address")

	// WebUIBuild: the build-side surface a consumer's tool calls.
	let dir = FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-surface-\(UUID().uuidString)")
	try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
	defer { try? FileManager.default.removeItem(at: dir) }
	let receipt = try WebUIAssetBuilder.emit(
		shipped: ":root { --probe: 1 }\n",
		typeName: "PinnedAsset",
		options: .init(minify: false, prose: .off, contentType: "text/css; charset=utf-8"),
		to: dir.appendingPathComponent("PinnedAsset.swift")
	)
	#expect(receipt.typeName == "PinnedAsset")
	#expect(receipt.bytes == 21)
	#expect(receipt.stamp == Pinned.stamp, "the emitter's address agrees with the protocol's convention")
	#expect(receipt.stamp == String(SHA256.hex(Pinned.body).prefix(12)))
	#expect((receipt.gzipBytes ?? 0) > 0)

	_ = gzip(Data("probe".utf8)) as Data?
	_ = gzip("probe") as Data?
	#expect(ProsePolicy.off != ProsePolicy.check)
	#expect(WebUIBuildError.invalidTypeName("Not A Name").description.contains("Not A Name"))
	_ = Emitted.self
	_ = WebUIAssetManifest.self
}

// MARK: - Core primitives

@Test("primitive views pin their markup contracts")
func primitiveSurfacePins() {
	#expect(rendered(Text("<b>x</b>")) == "&lt;b&gt;x&lt;/b&gt;")
	#expect(rendered(Raw(.trusted("<b>x</b>"))) == "<b>x</b>")
	let div = rendered(Div(id: "d", class: "c") { Text("in") })
	#expect(div.contains("<div id=\"d\" class=\"c\">"))
	#expect(div.contains("in"))
	#expect(div.contains("</div>"))
	let span = rendered(Span(class: "s") { Text("x") })
	#expect(span.contains("<span class=\"s\">"))
	let button = rendered(Button("Go", id: "go", class: "btn", type: .button, disabled: true))
	#expect(button.contains("<button id=\"go\" class=\"btn\" type=\"button\" disabled>"))
	let input = rendered(Input(id: "i", name: "n", placeholder: "ph", type: .email, required: true))
	#expect(input.contains("id=\"i\""))
	#expect(input.contains("type=\"email\""))
	#expect(input.contains("required"))
	let textarea = rendered(TextArea(id: "t", name: "ta", placeholder: "p", rows: 4))
	#expect(textarea.contains("<textarea"))
	#expect(textarea.contains("rows=\"4\""))
	let img = rendered(Image(src: "/p.png", alt: "pic", loading: .lazy))
	#expect(img.contains("src=\"/p.png\""))
	#expect(img.contains("alt=\"pic\""))
	#expect(img.contains("loading=\"lazy\""))
	let form = rendered(Form(action: "/go", method: "post", csrfToken: "tok") { Text("x") })
	#expect(form.contains("action=\"/go\""))
	#expect(form.contains("method=\"post\""))
	#expect(form.contains("name=\"_csrf\""))
	let label = rendered(Label("Name", for: FieldID(String("nm"))))
	#expect(label.contains("for=\"nm\""))
	let heading = rendered(Heading("Hi", level: .h2))
	#expect(heading.contains("<h2>"))
	let link = rendered(Link("Docs", href: "/docs", target: .blank))
	#expect(link.contains("href=\"/docs\""))
	let paragraph = rendered(Paragraph("text"))
	#expect(paragraph.contains("<p>text</p>"))
	#expect(rendered(EmptyView()) == "")
}

@Test("layout primitives pin their container classes")
func layoutSurfacePins() {
	let v = rendered(VStack(alignment: .center, spacing: 1) { Text("a") })
	#expect(v.contains("vstack"))
	// the gap is the numeric step's rule, addressed by its own token: the
	// element carries the class and no inline `style=` at all.
	#expect(v.contains(Style([.gap(1)]).token.cssClass), "got: \(v)")
	#expect(!v.contains("gap:"), "an inline gap survived: \(v)")
	#expect(v.contains("align-center"))
	let h = rendered(HStack(alignment: .top, spacing: 2) { Text("b") })
	#expect(h.contains("hstack"))
	let scroll = rendered(ScrollView { Text("c") })
	#expect(scroll.contains("scrollview"))
	let grid = rendered(Grid(columns: .autoFit(220), spacing: 12) { Text("g") })
	#expect(grid.contains("grid"))
	let spacer = rendered(Spacer(minSize: 0))
	#expect(spacer.contains("spacer"))
	let list = rendered(UnorderedList { Text("li") })
	#expect(list.contains("<ul"))
	let ordered = rendered(OrderedList { Text("li") })
	#expect(ordered.contains("<ol"))
	let section = rendered(Section(class: "sec") { Text("s") })
	#expect(section.contains("<section"))
	let nav = rendered(Navigation { Text("n") })
	#expect(nav.contains("<nav"))
	let header = rendered(Header { Text("h") })
	#expect(header.contains("<header"))
	let main = rendered(Main { Text("m") })
	#expect(main.contains("<main"))
	let footer = rendered(Footer { Text("f") })
	#expect(footer.contains("<footer"))
}

@Test("modifier surface pins token values and layout helpers")
func modifierSurfacePins() {
	let paddingStyle = Style([.padding(4)])
	let padded = renderedPage(Text("x").padding(4))
	#expect(padded.html == "<span class=\"\(paddingStyle.token.cssClass)\">x</span>", "got: \(padded.html)")
	#expect(
		padded.sheet.contains(".\(paddingStyle.token.cssClass){padding:var(--space-4);}"),
		"got: \(padded.sheet)"
	)
	// the step door reaches further than the sheet's own scale: `12` is a sheet
	// step and `7` is not, and both compile a rule the same way.
	let twelveStyle = Style([.padding(12)])
	let twelve = renderedPage(Text("x").padding(12))
	#expect(twelve.html == "<span class=\"\(twelveStyle.token.cssClass)\">x</span>", "got: \(twelve.html)")
	#expect(twelve.sheet.contains(".\(twelveStyle.token.cssClass){padding:var(--space-12);}"), "got: \(twelve.sheet)")
	// an all-round margin is a declared style now: the stack's spacing: or a
	// `.styled(_:)` rule, never a view modifier.
	let marginStyle = Style([.margin(8)])
	let margin = renderedPage(Text("x").styled(marginStyle))
	#expect(margin.html == "<span class=\"\(marginStyle.token.cssClass)\">x</span>", "got: \(margin.html)")
	#expect(margin.sheet.contains(".\(marginStyle.token.cssClass){margin:var(--space-8);}"), "got: \(margin.sheet)")
	let family = rendered(Text("x").fontFamily("var(--font-mono)"))
	#expect(family.contains("font-family: var(--font-mono)"))
	let minWidth = rendered(Text("x").frame(minWidth: .custom("0")))
	#expect(minWidth.contains("min-width: 0"), "got: \(minWidth)")
	let height = rendered(Text("x").height(.custom("100vh")))
	#expect(height.contains("height: 100vh"), "got: \(height)")
	let bounded = rendered(Text("x").frame(width: .percent(100), maxWidth: .custom("24rem")))
	#expect(bounded.contains("max-width: 24rem"), "got: \(bounded)")
	#expect(bounded.contains("width: 100%"), "got: \(bounded)")
	// the token doors compile a harvested rule each: the class on the element,
	// the declaration in the sheet.
	let radiusStyle = Style([.cornerRadius(.xl)])
	let radius = renderedPage(Text("x").cornerRadius(.xl))
	#expect(radius.html == "<span class=\"\(radiusStyle.token.cssClass)\">x</span>", "got: \(radius.html)")
	#expect(radius.sheet.contains(".\(radiusStyle.token.cssClass){border-radius:var(--radius-xl);}"), "got: \(radius.sheet)")
	let raisedStyle = Style([.backgroundColor(.backgroundRaised)])
	let raised = renderedPage(Text("x").background(.backgroundRaised))
	#expect(raised.sheet.contains(".\(raisedStyle.token.cssClass){background-color:var(--color-bg-raised);}"), "got: \(raised.sheet)")
	let inkStyle = Style([.color(.text)])
	let ink = renderedPage(Text("x").foregroundStyle(.text))
	#expect(ink.sheet.contains(".\(inkStyle.token.cssClass){color:var(--color-text);}"), "got: \(ink.sheet)")
	// several declarations on one element fold into ONE rule and one class
	let stackedStyle = Style([.cornerRadius(.xl), .backgroundColor(.backgroundRaised), .color(.text)])
	let stacked = renderedPage(Text("x").styled(stackedStyle))
	#expect(stacked.html == "<span class=\"\(stackedStyle.token.cssClass)\">x</span>", "got: \(stacked.html)")
	#expect(
		stacked.sheet.contains(".\(stackedStyle.token.cssClass){border-radius:var(--radius-xl);background-color:var(--color-bg-raised);color:var(--color-text);}"),
		"got: \(stacked.sheet)"
	)
	let filled = rendered(Text("x").fill())
	#expect(filled.contains("flex: 1 1 0%"))
	let stretched = rendered(Text("x").stretch())
	#expect(stretched.contains("align-self: stretch"))
	let hidden = rendered(Text("x").showIf(false))
	#expect(hidden.contains("display: none"))
	let shown = rendered(Text("x").showIf(true))
	#expect(!shown.contains("display: none"))
}

@Test("every event modifier renders its routed attribute")
func eventModifierSurfacePins() {
	// controlAttributes is the routing seam; the modifiers below must compile
	// against the documented shape even where their render path is inert
	// outside a live session.
	let handler: OutcomeHandler = { _ in .fragments([]) }
	_ = Text("x").on(.click, outcome: handler)
	_ = Text("x").on(.submit, outcome: handler)
	_ = Text("x").on(.input, outcome: handler)
	_ = Text("x").on(.change, outcome: handler)
	_ = Text("x").on(.focus, outcome: handler)
	_ = Text("x").on(.blur, outcome: handler)
	_ = Text("x").on(.keydown, outcome: handler)
	_ = Text("x").on(.keyup, outcome: handler)
	_ = Text("x").on(.keypress, outcome: handler)
	_ = Text("x").on(.mousedown, outcome: handler)
	_ = Text("x").on(.mouseup, outcome: handler)
	_ = Text("x").on(.mouseover, outcome: handler)
	_ = Text("x").on(.mouseout, outcome: handler)
	_ = Text("x").on(.focusin, outcome: handler)
	_ = Text("x").on(.focusout, outcome: handler)
	_ = Text("x").onOptimisticClick(predict: { [] }, perform: handler)
	let attrs = wiredControlAttributes(id: "evt-click", event: .click, outcome: handler)
	let injected = injectAttributes(into: Text("x").markup.html, attrs)
	#expect(injected.contains("data-component-id=\"\(ComponentID(seed: "evt-click").value)\""))
	#expect(injected.contains("data-event=\"click\""))
}

// MARK: - Design system components

@Test("every design-system component pins its class/role contract")
func componentSurfacePins() {
	// the canonical button: appearance and size come from the style and size
	// modifiers, and the element is the caller's title, not a wrapper span.
	let button = rendered(Button("Save", id: "b1", disabled: true).buttonStyle(.primary).controlSize(.sm))
	#expect(button.contains("button button--primary button--sm"))
	#expect(button.contains("id=\"b1\""))
	#expect(button.contains("disabled"))

	// a validated field is the composition: the field's own class list carries
	// the state, and the label/help anatomy is `LabeledContent`'s.
	let input = rendered(LabeledContent(label: "Pass", controlID: "i1", helper: "hint", helperIsError: true) {
	TextField("p", value: "", id: "i1", type: .password, class: ClassName(SheetClass.input.css + " " + SheetClass.inputError.css))
	})
	#expect(input.contains("input--error"))
	#expect(input.contains("field__label"))
	#expect(input.contains("field__helper field__helper--error"))
	#expect(input.contains("type=\"password\""))
	#expect(input.contains("for=\"i1\""))

	let badge = rendered(WebUIBadge("New", tone: .success, size: .sm, dot: true))
	#expect(badge.contains("badge badge--success badge--sm badge--dot"))

	let avatar = rendered(WebUIAvatar(initials: "JD", size: .md, src: nil, status: .online))
	#expect(avatar.contains("avatar avatar--md"))
	#expect(avatar.contains("avatar__status"))
	#expect(avatar.contains("data-status=\"online\""))

	let card = rendered(WebUICard(elevation: .elevated, id: "c1") { Text("in") })
	#expect(card.contains("card card--elevated"))
	#expect(card.contains("card__body"))

	let tabs = rendered(TabView(tabs: [TabView<String>.Tab(id: "a", label: "A"), TabView<String>.Tab(id: "b", label: "B")], activeTab: "a"))
	#expect(tabs.contains("role=\"tablist\""))
	#expect(tabs.contains("aria-selected=\"true\""))

	// wired tabs: each tab carries a derived routing id (stable control id +
	// DOM id) so a server handler can switch on `me`/tabID.
	let tabsWired = rendered(TabView(
		tabs: [TabView<String>.Tab(id: "a", label: "A")], activeTab: "a", id: "t1",
		onSelect: { _, _ in [] }
	))
	#expect(tabsWired.contains("id=\"t1-a\""))
	#expect(tabsWired.contains("data-component-id=\"\(ComponentID(seed: "t1-a").value)\""))
	#expect(tabsWired.contains("data-event=\"click\""))

	// the alert is a presentation modifier over the page, not a component: its
	// panel and title are the sheet's, and the tone word is the caller's class.
	let alert = rendered(
		Text("page").alert("Error", isPresented: .constant(true)) {
			Button("OK")
		} message: {
			Text("boom")
		}
	)
	#expect(alert.contains("class=\"alert\""))
	#expect(alert.contains("role=\"alert\""))
	#expect(alert.contains("alert__title"))
	#expect(alert.contains("boom"))

	let progress = rendered(ProgressView(value: 0.5, tone: .warning, showLabel: true, size: .md))
	#expect(progress.contains("progress progress--warning"))
	#expect(progress.contains("aria-valuenow"))

	let skeleton = rendered(WebUISkeleton(shape: .card, count: 2))
	#expect(skeleton.contains("skeleton skeleton--card"))
	#expect(skeleton.contains("aria-hidden=\"true\""))

	let toast = rendered(WebUIToast(tone: .info, message: "saved", id: "t1", dismissible: false))
	#expect(toast.contains("toast toast--info"))
	#expect(toast.contains("toast__message"))

	// the dialog surface: the overlay root wraps the card, which owns the role
	// and the modal flag. a footer slot is not part of this door (see R19).
	let modal = rendered(Dialog(titleID: "m1-title", overlayClass: ClassName("modal-overlay"), cardClass: ClassName("modal")) {
		Text("sure?")
	})
	#expect(modal.contains("role=\"dialog\""))
	#expect(modal.contains("aria-modal=\"true\""))
	#expect(modal.contains("modal-overlay"))
	#expect(modal.contains("class=\"modal\""))

	let icon = rendered(WebUIIcon(.bot, size: .small, title: "bot"))
	#expect(icon.contains("role=\"img\""))
	#expect(icon.contains("aria-label=\"bot\""))

	let customIcon = rendered(WebUIIconCustom(name: "x", body: "<path d=\"M0 0h1\"/>"))
	#expect(customIcon.contains("data-icon=\"x\""))

	let emptyState = rendered(WebUIEmptyState(icon: .inbox, title: "Empty", message: "Nothing", action: nil))
	#expect(emptyState.contains("empty-state"))
	#expect(emptyState.contains("Empty"))

// p1 reachable-API sweep: components whose css shipped before their api did.
	// the plain rule is core's Divider. the labelled, glyph, vertical and strong
	// shapes had no canonical door — the caller spells the sheet's divider
	// classes — so those pins retire with the component (see R19).
	let separator = rendered(Divider())
	#expect(separator.contains("<hr class=\"divider\" role=\"separator\">"))

	let kbd = rendered(WebUIKbd("K"))
	#expect(kbd.contains("<kbd class=\"kbd\">K</kbd>"))
	let combo = rendered(WebUIKbd(["Ctrl", "K"]))
	#expect(combo.contains("kbd-combo"))
	#expect(combo.contains("<kbd class=\"kbd\">Ctrl</kbd><kbd class=\"kbd\">K</kbd>"))
	let sizedKbd = rendered(WebUIKbd(["Ctrl", "K"], size: .sm, separator: "+"))
	#expect(sizedKbd.contains("kbd kbd--sm"))
	#expect(sizedKbd.contains("kbd-sep"))
	let largeKbd = rendered(WebUIKbd("Esc", size: .lg))
	#expect(largeKbd.contains("kbd--lg"))

	let aspect = rendered(WebUIAspectRatio(.square, label: "1 / 1"))
	#expect(aspect.contains("aspect aspect--1-1"))
	#expect(aspect.contains("aspect__label"))
	#expect(rendered(WebUIAspectRatio(.wide)).contains("aspect--21-9"))
	#expect(rendered(WebUIAspectRatio(.standard)).contains("aspect--16-9"))
	#expect(rendered(WebUIAspectRatio(.photo)).contains("aspect--4-3"))
	#expect(rendered(WebUIAspectRatio(.portrait)).contains("aspect--3x4"))
	#expect(rendered(WebUIAspectRatio(.tall)).contains("aspect--9x16"))

	// the ring is the progress view's circular style: the same geometry, the
	// same label pair, and the style modifier is what selects it.
	let ring = rendered(ProgressView(value: 0.25, label: "25", sublabel: "%", ariaLabel: "Used"))
	#expect(ring.contains("role=\"progressbar\""))
	#expect(ring.contains("aria-valuenow=\"25\""))
	#expect(ring.contains("stroke-dashoffset=\"75.0\""))
	#expect(ring.contains("ring__track"))
	#expect(ring.contains("ring__fill"))
	#expect(ring.contains("ring__label"))
	#expect(ring.contains("ring__label-sub"))
	let smallRing = rendered(ProgressView(value: 0.5, tone: .success, size: .sm).progressViewStyle(.circular))
	#expect(smallRing.contains("ring ring--sm ring--success"))
	#expect(rendered(ProgressView(value: 0.5, tone: .warning, size: .lg).progressViewStyle(.circular)).contains("ring--lg"))
	#expect(rendered(ProgressView(value: 0.5, tone: .danger).progressViewStyle(.circular)).contains("ring--danger"))
	let busyRing = rendered(ProgressView(value: 0, indeterminate: true))
	#expect(busyRing.contains("ring--indeterminate"))
	#expect(!busyRing.contains("aria-valuenow"))
	let clampedRing = rendered(ProgressView(value: 5))
	#expect(clampedRing.contains("aria-valuenow=\"100\""))

	let group = rendered(WebUIInputGroup(placeholder: "0.00", prefix: "$", icon: .dollarSign, suffix: "USD", type: .number, name: "amt"))
	#expect(group.contains("input input--with-affix"))
	#expect(group.contains("input__affix input__affix--left"))
	#expect(group.contains("input__prefix"))
	#expect(group.contains("input__suffix"))
	#expect(group.contains("input__el"))
	#expect(group.contains("name=\"amt\""))
	let errorGroup = rendered(WebUIInputGroup(placeholder: "x", suffix: "bad", state: .error))
	#expect(errorGroup.contains("input--error"))
	#expect(errorGroup.contains("input__suffix input__suffix--error"))
	#expect(errorGroup.contains("aria-invalid=\"true\""))

	let banner = rendered(WebUIBanner(tone: .warning, title: "Heads up", message: "Watch out", dismissible: true, id: "bn"))
	#expect(banner.contains("banner banner--warning"))
	#expect(banner.contains("role=\"status\""))
	#expect(banner.contains("banner__icon"))
	#expect(banner.contains("banner__title"))
	#expect(banner.contains("banner__text"))
	#expect(banner.contains("banner__close"))
	#expect(!banner.contains("data-dismiss"), "the retired dismiss marker shipped: \(banner)")
	#expect(rendered(WebUIBanner(tone: .success, message: "x")).contains("banner--success"))
	#expect(rendered(WebUIBanner(tone: .danger, message: "x")).contains("banner--error"))
	#expect(rendered(WebUIBanner(tone: .info, message: "x")).contains("banner--info"))

	let feed = rendered(WebUIActivityFeed([
		WebUIActivityFeed.Group("Today", items: [
			WebUIActivityFeed.Item(icon: .checkCircle, text: "Shipped", time: "2h"),
		]),
	]))
	#expect(feed.contains("activity"))
	#expect(feed.contains("activity__group"))
	#expect(feed.contains("activity__item"))
	#expect(feed.contains("activity__icon"))
	#expect(feed.contains("activity__text"))
	#expect(feed.contains("activity__time"))
	let unsafeFeed = rendered(WebUIActivityFeed([
		WebUIActivityFeed.Group("<b>today</b>", items: [
			WebUIActivityFeed.Item(icon: .bell, text: "<script>x</script>", time: "<1m"),
		]),
	]))
	#expect(unsafeFeed.contains("&lt;script&gt;x&lt;/script&gt;"))
	#expect(unsafeFeed.contains("&lt;1m"))
// p2 chat set: the sheet's chat family plus the scroller/marker/attachment.
	let scroller = rendered(WebUIMessageScroller(height: "18rem", id: "sc", ariaLabel: "Thread", content: [
		Text("first").viewNode,
		Text("second").viewNode
	]))
	#expect(scroller.contains("scroll-area scroll-area--reverse scroll-area--fade-y"))
	#expect(scroller.contains("role=\"log\""))
	#expect(scroller.contains("aria-live=\"polite\""))
	#expect(scroller.contains("tabindex=\"0\""))
	#expect(scroller.contains("height: 18rem; max-height: 18rem"))
	// bottom-anchored layout: children emit in reverse dom order
	let firstAt = scroller.range(of: "first")!
	let secondAt = scroller.range(of: "second")!
	#expect(secondAt.lowerBound < firstAt.lowerBound)
	#expect(!rendered(WebUIMessageScroller(fade: false, content: [Text("x").viewNode])).contains("scroll-area--fade-y"))

	let marker = rendered(WebUIMarker("Today"))
	#expect(marker.contains("class=\"marker\""))
	#expect(marker.contains("role=\"separator\""))
	#expect(marker.contains("marker__rule"))
	#expect(marker.contains("marker__label"))
	#expect(rendered(WebUIMarker("Pinned", icon: .clock, sticky: true)).contains("marker--sticky"))
	#expect(rendered(WebUIMarker("Pinned", icon: .clock)).contains("marker__glyph"))
	#expect(!rendered(WebUIMarker("Bare", spread: false)).contains("marker__rule"))
	#expect(rendered(WebUIMarker("<b>x</b>")).contains("&lt;b&gt;x&lt;/b&gt;"))

	let attachment = rendered(WebUIAttachment(name: "notes.md", meta: "12 KB", removable: true, id: "att"))
	#expect(attachment.contains("class=\"attachment\""))
	#expect(attachment.contains("attachment__icon"))
	#expect(attachment.contains("attachment__name"))
	#expect(attachment.contains("attachment__meta"))
	#expect(attachment.contains("attachment__remove"))
	#expect(!attachment.contains("data-dismiss"), "the retired dismiss marker shipped: \(attachment)")
	#expect(attachment.contains("id=\"att\""))
	#expect(rendered(WebUIAttachment(name: "x", meta: "y", state: .loading)).contains("attachment--uploading"))
	#expect(rendered(WebUIAttachment(name: "x", state: .failed)).contains("attachment--error"))
	#expect(rendered(WebUIAttachment(name: "<script>x</script>")).contains("&lt;script&gt;"))

	let bubble = rendered(WebUIChatBubble("hi there", side: .sent, time: "09:41", receipt: .read))
	#expect(bubble.contains("chat__bubble chat__bubble--sent"))
	#expect(bubble.contains("chat__time"))
	#expect(bubble.contains("chat__receipt chat__receipt--read"))
	#expect(bubble.contains("aria-label=\"Read\""))
	#expect(rendered(WebUIChatBubble("x", side: .received)).contains("chat__bubble--received"))
	let reacted = rendered(WebUIChatBubble("x", reactions: [WebUIChatBubble.Reaction(label: "up", count: 2, active: true)]))
	#expect(reacted.contains("chat__reactions"))
	#expect(reacted.contains("chat__reaction chat__reaction--active"))
	#expect(rendered(WebUIChatBubble("line1\nline2")).contains("line1<br>line2"))
	#expect(rendered(WebUIChatBubble("<b>x</b>")).contains("&lt;b&gt;x&lt;/b&gt;"))
	// a received bubble never shows an outgoing receipt
	#expect(!rendered(WebUIChatBubble("x", side: .received, receipt: .read)).contains("chat__receipt"))

	let thread = rendered(WebUIMessage(name: "Dana", text: "green", time: "09:12"))
	#expect(thread.contains("class=\"chat__thread\""))
	#expect(thread.contains("chat__meta"))
	#expect(thread.contains("class=\"chat__bubble\""))
	let ownThread = rendered(WebUIMessage(name: "You", text: "ok", own: true))
	#expect(ownThread.contains("chat__thread chat__thread--own"))
	#expect(ownThread.contains("chat__bubble chat__bubble--own"))
// p3 composition primitives: card anatomy, field, item, toggle group, scroll top.
	let tap: OutcomeHandler = { _ in .fragments([]) }
	let anatomy = rendered(WebUICard(
		elevation: .outlined,
		eyebrow: "eyebrow",
		title: "title",
		description: "desc",
		headerIcon: .activity,
		media: .image,
		mediaBadge: "badge",
		text: "text",
		footerMeta: "meta",
		actions: { Button("Go").buttonStyle(.primary) }
	) {
		Text("body")
	})
	#expect(anatomy.contains("card card--outlined"))
	#expect(anatomy.contains("card__media"))
	#expect(anatomy.contains("card__media-badge"))
	#expect(anatomy.contains("card__header"))
	#expect(anatomy.contains("card__eyebrow"))
	#expect(anatomy.contains("card__title"))
	#expect(anatomy.contains("card__icon"))
	#expect(anatomy.contains("card__desc"))
	#expect(anatomy.contains("card__text"))
	#expect(anatomy.contains("card__footer"))
	#expect(anatomy.contains("card__meta"))
	#expect(anatomy.contains("card__actions"))
	// a bare card keeps the old markup: no anatomy slots, just card + body
	let bare = rendered(WebUICard { Text("x") })
	#expect(bare.contains("card card--elevated"))
	#expect(bare.contains("card__body"))
	#expect(!bare.contains("card__header"))
	#expect(!bare.contains("card__actions"))
	#expect(rendered(WebUICard(elevation: nil, horizontal: true) { Text("x") }).contains("card card--horizontal"))
	#expect(rendered(WebUICard(elevation: nil, hover: true) { Text("x") }).contains("card--hover"))
	#expect(rendered(WebUICard(elevation: nil, compact: true) { Text("x") }).contains("card--compact"))
	#expect(rendered(WebUICard(elevation: nil, disabled: true) { Text("x") }).contains("card--disabled"))

	let field = rendered(LabeledContent(
		label: "Name",
		controlID: "nm",
		required: true,
		note: "taken",
		noteKind: .error,
		count: "3 / 20",
		helper: "Shown on your profile"
	) {
		TextField("Name", value: "", id: "nm")
	})
	#expect(field.contains("class=\"field\""))
	#expect(field.contains("field__row"))
	#expect(field.contains("field__label field__label--required"))
	#expect(field.contains("for=\"nm\""))
	#expect(field.contains("field__hint field__hint--error"))
	#expect(field.contains("field__count"))
	#expect(field.contains("field__helper"))
	#expect(rendered(LabeledContent(label: "x", helper: "bad", helperIsError: true) { Text("y") }).contains("field__helper field__helper--error"))
	#expect(rendered(LabeledContent(label: "x", note: "ok", noteKind: .success) { Text("y") }).contains("field__hint--success"))
	#expect(rendered(LabeledContent(label: "<b>x</b>") { Text("y") }).contains("&lt;b&gt;x&lt;/b&gt;"))

	let row = rendered(WebUIItem(
		title: "web-01",
		subtitle: "us-east-1",
		meta: "42 ms",
		icon: .server,
		selected: true,
		id: "row-1",
		actions: [Button("Open").buttonStyle(.ghost).controlSize(.sm)]
	))
	#expect(row.contains("list__item list__item--selected"))
	#expect(row.contains("list__icon"))
	#expect(row.contains("list__title"))
	#expect(row.contains("list__sub"))
	#expect(row.contains("list__meta"))
	#expect(row.contains("list__actions"))
	#expect(row.contains("list__action"))
	#expect(row.contains("id=\"row-1\""))
	#expect(!rendered(WebUIItem(title: "bare")).contains("list__actions"))

	// a chip row is the composition: the group row, and one pressed-button
	// toggle per option. the group has no derived per-option ids (see R19).
	let chips = rendered(ControlGroup {
		Toggle("All", isOn: .constant(true)).toggleStyle(.button)
		Toggle("Web", isOn: .constant(false)).toggleStyle(.button)
	})
	#expect(chips.contains("button-group"))
	#expect(chips.contains("chip chip--filter chip--filter-active"))
	#expect(chips.contains("chip chip--filter\""))
	#expect(chips.contains("aria-pressed=\"true\""))
	#expect(chips.contains("role=\"group\""))
	#expect(chips.contains("flex-wrap: wrap"))

	let top = rendered(WebUIScrollTop(progress: 0.4, id: "to-top", onTap: tap))
	#expect(top.contains("scroll-top scroll-top--ring"))
	#expect(top.contains("scroll-top__ring"))
	#expect(top.contains("ring__track"))
	#expect(top.contains("ring__fill"))
	#expect(top.contains("stroke-dashoffset=\"60.0\""))
	#expect(top.contains("scroll-top__icon"))
	#expect(top.contains("aria-label=\"Back to top\""))
	#expect(top.contains("data-component-id=\"\(ComponentID(seed: "to-top").value)\""))
	let plainTop = rendered(WebUIScrollTop())
	#expect(!plainTop.contains("scroll-top--ring"))
	#expect(plainTop.contains("scroll-top__icon"))
// p3b nav chrome: navigation stack search + hamburger, menu sections and item states.
	let nav = rendered(NavigationStack(
		brand: "Acme",
		links: [NavigationStack.Link("A", href: "#")],
		search: NavigationStack.Search(placeholder: "Find", shortcut: "Ctrl K", id: "ns"),
		mobileMenu: true
	) {
		Button("Go")
	})
	#expect(nav.contains("navbar__search"))
	#expect(nav.contains("<kbd>Ctrl K</kbd>"))
	#expect(nav.contains("id=\"ns\""))
	#expect(nav.contains("navbar__hamburger"))
	#expect(nav.contains("aria-label=\"Menu\""))
	#expect(!rendered(NavigationStack { Text("x") }).contains("navbar__hamburger"))
	#expect(!rendered(NavigationStack { Text("x") }).contains("navbar__search"))
	#expect(rendered(NavigationStack(search: NavigationStack.Search(id: "s")) { Text("x") }).contains("role=\"search\""))

	// the item-driven menu carries the sheet's whole chrome through `MenuStyle`:
	// the words arrive as values, so `.menu` is the design system's spelling.
	let menu = rendered(Menu(
		items: [
			MenuItem<String>("One", active: true),
			MenuItem<String>("Two", hint: "Ctrl 2", submenu: true, separator: true),
			MenuItem<String>("Three", avatar: "DA", section: "Group"),
			MenuItem<String>("Four", destructive: true),
		],
		id: "mn",
		header: "Heading",
		search: "Find",
		panel: true,
		style: .menu
	))
	#expect(menu.contains("menu menu__panel"))
	#expect(menu.contains("menu__header"))
	#expect(menu.contains("menu__search"))
	#expect(menu.contains("menu__section"))
	#expect(menu.contains("menu__divider"))
	#expect(menu.contains("menu__item--active"))
	#expect(menu.contains("menu__item--has-sub"))
	#expect(menu.contains("menu__item--danger"))
	#expect(menu.contains("menu__avatar"))
    #expect(menu.contains("avatar avatar--initials avatar--sm"))
	#expect(menu.contains("menu__hint"))
	let plainMenu = rendered(Menu(items: [MenuItem<String>("Only")], style: .menu))
	#expect(!plainMenu.contains("menu__panel"))
	#expect(!plainMenu.contains("menu__header"))
	#expect(plainMenu.contains("menu__item"))
    // a menu with an id must carry it as a dom id, or the root cannot be a
    // fragment-patch target (the runtime looks the id up in the document)
    #expect(rendered(Menu(items: [MenuItem<String>("x")], id: "cm", style: .menu)).contains("id=\"cm\""))
}

@Test("composite components pin their surface")
func compositeSurfacePins() {
	let table = rendered(WebUITable<String>(headers: ["Name", "P95"], rows: [[Text("a"), Text("2")]], id: "tbl"))
	#expect(table.contains("table"))
	#expect(table.contains("th"))
	#expect(table.contains("<td"))

	let tree = rendered(WebUITree<String>(nodes: [WebUITree<String>.Node(id: "n1", label: "Node", icon: .fileText)], id: "tree"))
	#expect(tree.contains("role=\"tree\""))
	#expect(tree.contains("n1"))

	let listView = rendered(List<String>(items: [List<String>.Item(id: "l1", title: "Title", subtitle: "sub", icon: .users)], selectedID: "l1", id: "list"))
	#expect(listView.contains("list"))

	// the row model of the retired list view is not itself deprecated, so its
	// shape stays pinned at compile time until the component that owns it goes
	// (see R19).
	let legacyRow: WebUIListItem<String> = WebUIListItem(id: "l1", title: "Title", subtitle: "sub")
	#expect(legacyRow.title == "Title")

	let segmented = rendered(WebUISegmentedControl<String>(items: [WebUISegmentedItem<String>(id: "s1", label: "One", count: 3)], selectedID: "s1", id: "seg"))
	#expect(segmented.contains("segmented"))

	let sidebar = rendered(WebUISidebar<String>(items: [WebUISidebarItem<String>(id: "home", label: "Home", icon: .settings, href: "/")], activeID: "home", id: "rail", style: .rail))
	#expect(sidebar.contains("sidebar"))
	#expect(sidebar.contains("href=\"/\""))

	let panel = rendered(WebUIPanel(title: "Chat", subtitle: "2", edge: .leading) { Text("x") })
	#expect(panel.contains("panel"))
	#expect(panel.contains("panel__body"))

	let search = rendered(WebUISearchField(placeholder: "Filter…", id: "search"))
	#expect(search.contains("search-field"))

	let composer = rendered(WebUIComposer(placeholder: "Message…", inputID: "in-0", id: "bar", hint: "Enter to send"))
	#expect(composer.contains("composer"))
	#expect(composer.contains("name=\"message\""))

	let descList = rendered(WebUIDescriptionList([("Key", "Value")]))
	#expect(descList.contains("list--desc"))

	let stat = rendered(WebUIStat(label: "p95", value: "120ms", trend: "-8%", trendDirection: .down))
	#expect(stat.contains("stat"))

	let pagination = rendered(WebUIPagination(page: 2, pages: 5, id: "pg"))
	#expect(pagination.contains("pagination"))

	let timeline = rendered(WebUITimeline(events: [WebUITimeline.Event(time: "now", title: "Done", status: .completed)], orientation: .vertical))
	#expect(timeline.contains("timeline"))

	let breadcrumb = rendered(WebUIBreadcrumb(items: [WebUIBreadcrumb.Item("Home", href: "/")], current: WebUIBreadcrumb.Item("Pets")))
	#expect(breadcrumb.contains("breadcrumb"))

	let tooltip = rendered(WebUITooltip("hint", position: .top) { Text("label") })
	#expect(tooltip.contains("tooltip"))

	let turnReasoning = rendered(WebUIReasoningBlock("think"))
	#expect(turnReasoning.contains("turn-reasoning"))
	let turnTool = rendered(WebUIToolStep(name: "read_file", arguments: "p:t", result: "ok", isError: false, meta: " · 1s"))
	#expect(turnTool.contains("turn-tool"))
	#expect(turnTool.contains("turn-tool__name"))
	let turnSummary = rendered(WebUITurnSummary("1 tool"))
	#expect(turnSummary.contains("turn-summary"))
}

// MARK: - Document assembly

@Test("the webuiauth public surface compiles against its documented shapes")
func authSurfacePins() throws {
	// signature carets: deleting or renaming any member below fails the build.
	let record = PasswordRecord(
		salt: try PasswordVerifier.makeSalt(),
		hash: [UInt8]("pw".utf8),
		parameters: .interactive
	)
	_ = try PasswordRecord(encoded: record.encodedString())
	let store: any AuthSessionStore = InMemoryAuthSessionStore()
	let throttle = LoginThrottle(windowSeconds: 60, maxAttempts: 5)
	let tokenStore = SingleUseTokenStore()
	let semaphore = AsyncSemaphore(permits: 1)
	let identity = Identity(id: "u", roles: [Role.member])
	let session = AuthenticatedSession(
		id: [1], tokenHash: [2], identityID: "u", csrfSeed: [3],
		createdAt: Date(), expiresAt: Date(), lastSeenAt: Date()
	)
	let context = AuthContext(session: session, identity: identity)
	_ = context
	_ = session.isExpired()

	// behavioral carets on the security-critical members.
	let csrf = try CSRFProtection.generateSecret()
	let signed = try CSRFProtection.token(for: APISurfaceForm.login, secret: csrf)
	#expect(CSRFProtection.validate(signed, for: APISurfaceForm.login, secret: csrf))
	#expect(!CSRFProtection.validate(signed, for: APISurfaceForm.logout, secret: csrf))

	let token = try SessionToken.generate()
	#expect(try SessionToken.hash(token).count == 32)

	let cookie = try HTTPCookie(
		name: "a", value: "b",
		attributes: .init(maxAge: 60, path: "/", httpOnly: true, sameSite: .lax)
	).setCookieHeaderValue()
	#expect(cookie.hasPrefix("a=b"))
	#expect(CookieParser.requestCookies("a=b; c=d") == ["a": "b", "c": "d"])

	#expect(throttle.record("ip:1"))
	_ = tokenStore
	_ = semaphore
	_ = store
}

@Test("document assembly pins csp nonce, runtime config, and theming")
func documentSurfacePins() {
	let doc = WebUIDocument(
		title: "T",
		body: { Text("hi") },
		runtimeConfig: RuntimeConfig(renderToken: "rt-1")
	).markup.html
	#expect(doc.contains("<title>T</title>"))
	#expect(doc.contains("<meta name=\"webui-config\""))
	#expect(doc.contains("renderToken"))

	let themed = WebUIDocument(body: { Text("x") }, theme: WebUITheme(defaultMode: .dark)).markup.html
	#expect(themed.contains("color-scheme: dark"))
}

// MARK: - Runtime config surface

@Test("runtime config accepts the full documented shape")
func runtimeConfigSurfacePins() {
	let config = RuntimeConfig(
		wsUrl: "/ws",
		wsReconnect: true,
		wsMaxReconnectDelayMs: 8000,
		wsPingIntervalMs: 30000,
		wsPongTimeoutMs: 10000,
		maxQueueSize: 100,
		debounceInputMs: 200,
		debounceMaxWaitMs: 1000,
		optimisticSettleMs: 5000,
		logLevel: "warn",
		renderToken: "tok"
	)
	_ = config
}

// MARK: - render path additions (the render-buffer arc)

@Test("the render path's additions are additive and byte-identical")
func renderBufferAdditionsPin() {
	// `HTMLBuffer` is a public *type* while every member stays `package`; the
	// test target is inside the package, so both routes are exercised here.
	// the pin is compile-time for the signatures and byte-level for the
	// contract — and it is why these additions ride a minor.
	let view: any View = Div { Text("x") }
	var buffer = HTMLBuffer()
	view.render(into: &buffer)
	#expect(buffer.finish() == "<div>x</div>")

	var styled = HTMLBuffer()
	// the token door compiles a harvested class, so the byte pin is the class
	// the style's own hash names — the same bytes `.markup.html` produces.
	let paddedStyle = Style([.padding(2)])
	Text("y").padding(2).render(into: &styled)
	#expect(styled.finish() == "<span class=\"\(paddedStyle.token.cssClass)\">y</span>", "got: \(styled.finish())")

	// the requirement is what dispatches: a conformer's render(into:) runs, and
	// since the 2.0 flip it is the only way to conform at all
	struct BufferOnly: View {
		func render(into buffer: inout HTMLBuffer) { buffer.append("s") }
	}
	var fallback = HTMLBuffer()
	BufferOnly().render(into: &fallback)
	#expect(fallback.finish() == "s")

	// the requirement is what dispatches: a conformer's decorate(_:into:) runs,
	// and since the modifier flip it is the only way to conform at all — the
	// string door is derived from it
	struct ModifierOnly: ViewModifier {
		func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
			buffer.append("<b>")
			content.render(into: &buffer)
			buffer.append("</b>")
		}
	}
	var wrapped = HTMLBuffer()
	ComposedModifier(first: NoopModifier(), second: ModifierOnly()).decorate(Text("z"), into: &wrapped)
	#expect(wrapped.finish() == "<b>z</b>")
}

// MARK: - the host chart surface (WebUIChart)

/// the smoke-gate spelling for the mark hook door.
private enum ChartSurfaceHook: String, TestHook {
	case surface = "surface-chart-mark"
}

/// the host `Chart` surface: island-by-default (resizable region, WUI1 v2
/// frame, client-local per-mark selection) with the two explicit opt-outs —
/// `.chartStatic()` (the bare figure) and `.chartInteractive(false)` (the
/// island with static marks) — and the `.chartMarkHook(_:)` gate door.
@Test("the host Chart surface pins the island default and its opt-outs")
func hostChartSurfacePins() {
	let chart: Chart = Chart([("Jan", 5.0), ("Feb", 9.0)]) { d in
		.bar(x: .value("M", d.0), y: .value("V", d.1))
			.foregroundStyle(by: "s")
	}
	.chartID("sales")

	// the default: the resizable, interactive chart island.
	let island = chart.markup.html
	#expect(island.contains("data-webui-island=\"chart\""))
	#expect(island.contains("data-webui-island-resize=\"true\""))
	#expect(island.contains("data-webui-args='{&quot;frame&quot;:&quot;V1VJ"))
	#expect(island.contains("data-island-action=\"chart-select~x~@SmFu\""))
	#expect(!island.contains("data-component-id"))

	// `.chartStatic()`: the bare figure, no region and no per-mark action.
	let figure = chart.chartStatic().markup.html
	#expect(figure.hasPrefix("<figure class=\"chart\" id=\"sales\""))
	#expect(!figure.contains("data-webui-island"))
	#expect(!figure.contains("data-island-action"))
	#expect(figure.contains("<svg"))

	// `.chartInteractive(false)`: the island stays, the per-mark actions go.
	let calm = chart.chartInteractive(false).markup.html
	#expect(calm.contains("data-webui-island=\"chart\""))
	#expect(calm.contains("data-webui-island-resize=\"true\""))
	#expect(!calm.contains("data-island-action"))

	// `.chartMarkHook(_:)`: the hook rides the fallback marks and the frame.
	let hooked = chart.chartMarkHook(ChartSurfaceHook.surface).markup.html
	#expect(hooked.contains("data-testid=\"surface-chart-mark-Jan-s\""))
}

// MARK: - variadic content shapes (design D)
//
// every pin below is compile-time first: the annotation (`WebUICard`, no
// generic arguments) and the typed reads (`let _: ViewNode = card.children`)
// only type-check if the component stores its content as a `ViewNode` — a
// component that regained a generic parameter, or regressed to `[any View]`,
// stops compiling here. that is the point, because the shape is the contract.
// the runtime half proves the node renders what the erased array rendered.

@Test("every converted component stores ViewNode")
func componentContentShapesPin() {
	// ── two stored nodes: content first, then the optional one ────────────
	let card: WebUICard = WebUICard(title: "t") { Text("in") }
	let _: ViewNode = card.children
	let _: ViewNode = card.actions
	#expect(card.actions.isEmpty)
	#expect(!card.hasActions)
	#expect(card.markup.html.contains("<div class=\"card__body\">"))
	#expect(!card.markup.html.contains("card__actions"))

	let cardWithActions: WebUICard = WebUICard(title: "t", actions: { Button("a") }) { Text("in") }
	let _: ViewNode = cardWithActions.actions
	#expect(cardWithActions.hasActions)
	#expect(cardWithActions.markup.html.contains("<div class=\"card__actions\"><button"))

	let cardTuple: WebUICard = WebUICard { Text("a"); Text("b") }
	#expect(cardTuple.markup.html.contains("ab"))

	// the dialog's card is the node: role, modal flag, and the labelledby pair
	// the typed door derives. the door has no footer slot, so the twin's
	// footer pins retire rather than turn into an absence guard (see R19).
	let dialog: Dialog = Dialog(id: "dlg", titleID: "dlg-title") { Text("b") }
	#expect(dialog.markup.html.contains("role=\"dialog\""))
	#expect(dialog.markup.html.contains("aria-labelledby=\"dlg-title\""))

	// the sheet is a presentation modifier: the overlay is in the document
	// exactly when the state says so.
	let sheet = Text("page").sheet(isPresented: .constant(false)) { Text("b") }
	#expect(!sheet.markup.html.contains("modal-overlay"))
	let sheetShown = Text("page").sheet(isPresented: .constant(true)) { Text("b") }
	#expect(sheetShown.markup.html.contains("modal-overlay"))

	// the drawer's footer block is emitted only when the footer yields content
	let drawer: Drawer = Drawer(id: "dr", style: .drawer) { Text("b") }
	#expect(!drawer.markup.html.contains("drawer__footer"))
	let drawerFooter: Drawer = Drawer(id: "dr", style: .drawer, content: { Text("b") }, footer: { Text("f").viewNode })
	#expect(drawerFooter.markup.html.contains("drawer__footer"))

	// ── one stored node ────────────────────────────────────────────────────
	let tooltip: WebUITooltip = WebUITooltip("t") { Text("c") }
	let _: ViewNode = tooltip.children
	#expect(tooltip.markup.html.contains("tooltip__text"))

	let field: LabeledContent = LabeledContent(label: "l") { Text("c") }
	#expect(field.markup.html.contains("field__label"))

	let buttonGroup: ControlGroup = ControlGroup { Text("a") }
	#expect(buttonGroup.markup.html.contains("button-group"))

	let collapse: DisclosureGroup = DisclosureGroup("h") { Text("a") }
	#expect(collapse.markup.html.contains("disclosure__body"))

	let popover: Popover = Popover(id: "po", openSerial: 1) { Text("a") }
	#expect(popover.markup.html.contains(" popover data-popover"))
	let popoverClosed: Popover = Popover(id: "po", openSerial: nil) { Text("a") }
	#expect(!popoverClosed.markup.html.contains("data-popover"))
	#expect(!popoverClosed.markup.html.contains("data-open"))

	let hoverCard: WebUIHoverCard = WebUIHoverCard(name: "n", handle: "h") { Text("a") }
	#expect(hoverCard.hasContent)

	let panel: WebUIPanel = WebUIPanel(title: "p") { Text("a") }
	#expect(panel.markup.html.contains("panel__body"))

	let toastStack: WebUIToastStack = WebUIToastStack { Text("a") }
	#expect(toastStack.markup.html.contains("toast-stack"))

	// ── an optional action list, and the branch it drives ──────────────────
	let navbar: NavigationStack = NavigationStack(brand: "b")
	#expect(!navbar.hasActions)
	let navbarActions: NavigationStack = NavigationStack(brand: "b") { Button("a") }
	#expect(navbarActions.hasActions)

	// ── two stored nodes on one component, plus the label-only form ────────
	let dropdown: WebUIDropdown = WebUIDropdown("M") { Text("p") }
	#expect(!dropdown.hasTriggerViews)
	let dropdownViews: WebUIDropdown = WebUIDropdown(trigger: { Button("t") }, panel: { Text("p") })
	#expect(dropdownViews.hasTriggerViews)

	// ── media: the tracks block is typed, not an array ────────────────────
	let video: Video = Video(src: "v") { Source(src: "s", type: "video/mp4") }
	#expect(video.markup.html.contains("<source"))
	let audio: Audio = Audio(src: "a") { Source(src: "s", type: "audio/mpeg") }
	#expect(audio.markup.html.contains("<source"))
	let picture: Picture = Picture { Source(src: "s", type: "image/webp") }
	#expect(picture.markup.html.contains("<source"))

	// ── non-generic types with a generic init ─────────────────────────────
	let item: WebUIAccordion.Item = WebUIAccordion.Item("t") { Text("a") }
	#expect(item.children == "a")
	let chart: Chart = Chart([("Jan", 5.0)]) { d in
		.bar(x: .value("M", d.0), y: .value("V", d.1))
	}
	#expect(chart.markup.html.contains("<svg"))
}

@Test("the erased survivors take an array, and say so at the parameter")
func erasedContentSurvivorsPin() {
	// these are non-generic on purpose. a typed block has no per-child walk
	// (`WebUIItem` wraps each action) and no reverse walk (`WebUIMessageScroller`
	// renders children back to front), so both take the one documented door.
	let item: WebUIItem = WebUIItem(title: "x", actions: [Button("a").viewNode])
	#expect(item.markup.html.contains("list__action"))
	let scroller: WebUIMessageScroller = WebUIMessageScroller(content: [Text("a").viewNode, Text("b").viewNode])
	#expect(scroller.markup.html.contains("scroll-area--reverse"))
	let table: WebUITable<String> = WebUITable<String>(headers: ["h"], rows: [[Text("c")]])
	#expect(table.markup.html.contains("<table"))
}

@Test("an empty block takes the same branch an omitted one does")
func emptyBlockArityPin() {
	// `isEmpty` reads the built node once at init, so a block that yields
	// nothing takes the branch an omitted block took over the erased array —
	// `[any View]` was empty for exactly these products.
	let falseIf: WebUICard = WebUICard(actions: { if false { Button("a") } }) { Text("x") }
	#expect(!falseIf.hasActions)
	#expect(!falseIf.markup.html.contains("card__actions"))

	let emptyLoop: WebUICard = WebUICard(actions: { for _ in [String]() { Button("a") } }) { Text("x") }
	#expect(!emptyLoop.hasActions)
	#expect(!emptyLoop.markup.html.contains("card__actions"))

	// a `ForEach` is one view, but its node is its elements' group: an empty
	// collection yields `.empty`, exactly like the empty loop above. the two
	// spellings of "nothing" take the same branch and render the same bytes —
	// 5.0 retired the presence marker that used to keep this one wrapper alive.
	let emptyForEach: WebUICard = WebUICard(actions: {
		ForEach([String]()) { name in Button(name) }
	}) { Text("x") }
	#expect(!emptyForEach.hasActions)
	#expect(!emptyForEach.markup.html.contains("card__actions"))
	#expect(emptyForEach.markup.html == emptyLoop.markup.html)
}
