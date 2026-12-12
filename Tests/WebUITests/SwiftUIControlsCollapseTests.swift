import Testing
import WebUI
import WebUIDesignSystem

// f3: the twenty promoted controls and the twins that collapsed into them.
//
// two proofs per control: it renders the design system's own class, and — for
// every twin that became a forwarder — the twin's bytes still equal the bytes
// its replacement emits. the parity tests are the regression fence: a control
// that drifts a space or an attribute order turns them red, and the fix is the
// control, never the test.

@Suite("SwiftUI controls collapse")
struct SwiftUIControlsCollapseTests {

	// MARK: - the twenty controls

	@Test("Stepper renders the sheet's stepper")
	func stepperRenders() {
		let html = Stepper(3, id: "qty").markup.html
		#expect(html.contains("class=\"stepper\""), "got: \(html)")
		#expect(html.contains("stepper__value\">3<"), "got: \(html)")
		#expect(html.contains("id=\"qty-dec\""), "got: \(html)")
		#expect(html.contains("id=\"qty-inc\""), "got: \(html)")
	}

	@Test("ProgressView renders the linear and circular families")
	func progressViewRenders() {
		let linear = ProgressView(value: 0.4, tone: .success, showLabel: true).markup.html
		#expect(linear.contains("class=\"progress progress--success progress--md\""), "got: \(linear)")
		#expect(linear.contains("progress__bar"), "got: \(linear)")
		let ring = ProgressView(value: 0.4, label: "40", size: .lg).progressViewStyle(.circular).markup.html
		#expect(ring.contains("class=\"ring ring--lg\""), "got: \(ring)")
		#expect(ring.contains("ring__track"), "got: \(ring)")
	}

	@Test("Gauge composes stat over progress")
	func gaugeRenders() {
		let html = Gauge("Disk", value: 0.25).markup.html
		#expect(html.contains("class=\"stat\""), "got: \(html)")
		#expect(html.contains("stat__label\">Disk<"), "got: \(html)")
		#expect(html.contains("class=\"progress progress--primary progress--md\""), "got: \(html)")
	}

	@Test("DatePicker renders the day grid")
	func datePickerRenders() {
		let html = DatePicker(month: "May", days: [.init(1), .init(2, selected: true)], id: "d").markup.html
		#expect(html.contains("<div class=\"date-picker\">"), "got: \(html)")
		#expect(html.contains("date-picker__month\">May<"), "got: \(html)")
		#expect(html.contains("date-picker__day--selected"), "got: \(html)")
	}

	@Test("ColorPicker renders the sheet's colour input")
	func colorPickerRenders() {
		let html = ColorPicker("Accent", value: "#ff0000").markup.html
		#expect(html.contains("type=\"color\""), "got: \(html)")
		#expect(html.contains("class=\"input color-picker\""), "got: \(html)")
	}

	@Test("TextEditor renders the sheet's textarea")
	func textEditorRenders() {
		let html = TextEditor("hello", placeholder: "notes", rows: 6).markup.html
		#expect(html.hasPrefix("<textarea class=\"textarea\""), "got: \(html)")
		#expect(html.contains("rows=\"6\""), "got: \(html)")
		#expect(html.contains(">hello</textarea>"), "got: \(html)")
	}

	@Test("List renders the sheet's list family")
	func listRenders() {
		let html = List<String>(items: [.init(id: "a", title: "Alpha"), .init(id: "b", title: "Beta")], selectedID: "b", id: "l").markup.html
		#expect(html.hasPrefix("<ul class=\"list\" id=\"l\""), "got: \(html)")
		#expect(html.contains("class=\"list__item list__item--selected\" id=\"b\""), "got: \(html)")
	}

	@Test("LazyVStack and LazyHStack render the sheet's stacks")
	func lazyStacksRender() {
		#expect(LazyVStack { Text("x") }.markup.html == "<div class=\"vstack\">x</div>")
		#expect(LazyHStack { Text("x") }.markup.html == "<div class=\"hstack\">x</div>")
	}

	@Test("LazyVGrid maps columns onto the sheet's grid counts")
	func lazyGridRenders() {
		#expect(LazyVGrid(columns: 3) { Text("x") }.markup.html == "<div class=\"grid grid--3\">x</div>")
		#expect(LazyVGrid(columns: 9) { Text("x") }.markup.html == "<div class=\"grid\">x</div>")
		#expect(LazyHGrid { Text("x") }.markup.html == "<div class=\"row\">x</div>")
	}

	@Test("NavigationStack renders the navbar")
	func navigationStackRenders() {
		let html = NavigationStack(brand: "Nexus", links: [.init("Home", href: "/", active: true)], sticky: true).markup.html
		#expect(html.hasPrefix("<nav class=\"navbar navbar--sticky\">"), "got: \(html)")
		#expect(html.contains("navbar__brand"), "got: \(html)")
		#expect(html.contains("navbar__link navbar__link--active"), "got: \(html)")
	}

	@Test("NavigationLink renders a bar link")
	func navigationLinkRenders() {
		let html = NavigationLink("Docs", destination: "/docs", active: true).markup.html
		#expect(html.contains("class=\"navbar__link navbar__link--active\""), "got: \(html)")
		#expect(html.contains("href=\"/docs\""), "got: \(html)")
	}

	@Test("TabView renders the sheet's tabs")
	func tabViewRenders() {
		let html = TabView<String>(tabs: [.init(id: "a", label: "A"), .init(id: "b", label: "B")], activeTab: "b").markup.html
		#expect(html.hasPrefix("<nav class=\"tabs\""), "got: \(html)")
		#expect(html.contains("tabs__tab tabs__tab--active"), "got: \(html)")
	}

	@Test("DisclosureGroup renders the sheet's disclosure")
	func disclosureGroupRenders() {
		let html = DisclosureGroup("More", isExpanded: true) { Text("body") }.markup.html
		#expect(html.contains("<details class=\"disclosure\" open"), "got: \(html)")
		#expect(html.contains("class=\"disclosure__summary\""), "got: \(html)")
		#expect(html.contains("class=\"disclosure__body\""), "got: \(html)")
	}

	@Test("LabeledContent renders the sheet's field row")
	func labeledContentRenders() {
		let html = LabeledContent(label: "Email", required: true, note: "bad", noteKind: .error) { Text("input") }.markup.html
		#expect(html.hasPrefix("<div class=\"field\">"), "got: \(html)")
		#expect(html.contains("class=\"field__label field__label--required\""), "got: \(html)")
		#expect(html.contains("class=\"field__hint field__hint--error\""), "got: \(html)")
	}

	@Test("ControlGroup renders the button group")
	func controlGroupRenders() {
		let html = ControlGroup { Text("x") }.markup.html
		#expect(html.contains("class=\"button-group\""), "got: \(html)")
		#expect(html.contains("role=\"group\""), "got: \(html)")
	}

	@Test("AsyncImage renders the sheet's loading pair")
	func asyncImageRenders() {
		let html = AsyncImage("https://example.test/a.png", alt: "a").markup.html
		#expect(html.contains("class=\"aspect aspect--16-9\""), "got: \(html)")
		#expect(html.contains("class=\"skeleton skeleton--rect\""), "got: \(html)")
	}

	@Test("VideoPlayer renders the sheet's skeleton surface")
	func videoPlayerRenders() {
		let html = VideoPlayer("https://example.test/a.mp4").markup.html
		#expect(html.contains("<video class=\"skeleton skeleton--rect\""), "got: \(html)")
		#expect(html.contains(" controls"), "got: \(html)")
	}

	@Test("ToolbarItem renders the bar's declared action slot")
	func toolbarItemRenders() {
		let html = ToolbarItem { Text("x") }.markup.html
		#expect(html.contains("class=\"navbar__actions\""), "got: \(html)")
	}

	// MARK: - the collapsed twins

	@Test("WebUIProgress forwards to ProgressView byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func progressTwinParity() {
		let twin = WebUIProgress(value: 0.62, tone: .warning, showLabel: true, size: .lg).markup.html
		let replacement = ProgressView(value: 0.62, tone: .warning, showLabel: true, size: .lg).markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUICircularProgress forwards to ProgressView byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func circularProgressTwinParity() {
		let twin = WebUICircularProgress(value: 0.3, label: "30", sublabel: "of 100", tone: .danger, size: .sm, ariaLabel: "load").markup.html
		let replacement = ProgressView(value: 0.3, label: "30", sublabel: "of 100", tone: .danger, size: .sm, ariaLabel: "load").markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIStepper forwards to Stepper byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func stepperTwinParity() {
		let twin = WebUIStepper(9, size: .lg, id: "q").markup.html
		let replacement = Stepper(9, size: .lg, id: "q").markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIDatePicker forwards to DatePicker byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func datePickerTwinParity() {
		let days: [WebUIDatePicker.Day] = [.init(1, muted: true), .init(2, selected: true, today: true), .init(3, inRange: true)]
		let twin = WebUIDatePicker(month: "June", days: days, id: "cal").markup.html
		let replacement = DatePicker(
			month: "June",
			days: [
				.init(1, muted: true),
				.init(2, selected: true, today: true),
				.init(3, inRange: true)
			],
			id: "cal"
		).markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIToggle forwards to Toggle's switch shape byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func toggleTwinParity() {
		let twin = WebUIToggle("Sync", checked: true, size: .sm, labelLeft: true, disabled: true, id: "s").markup.html
		let replacement = Toggle(
			id: "s-input",
			isOn: true,
			disabled: true,
			labelClass: ClassName("toggle toggle--sm toggle--label-left toggle--disabled"),
			trackClass: ClassName("toggle__track"),
			knobClass: ClassName("toggle__thumb"),
			inputClass: ClassName("toggle__input"),
			noRestore: false,
			caption: Element(.span, [.class(ClassName("toggle__label"))]) { Text("Sync") }.viewNode,
			captionLeading: true
		).markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIField forwards to LabeledContent byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func fieldTwinParity() {
		let twin = WebUIField(label: "Name", controlID: "n", required: true, note: "ok", noteKind: .success, count: "0 / 80", helper: "help") {
			Text("control")
		}.markup.html
		let replacement = LabeledContent(label: "Name", controlID: "n", required: true, note: "ok", noteKind: .success, count: "0 / 80", helper: "help") {
			Text("control")
		}.markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIButtonGroup forwards to ControlGroup byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func buttonGroupTwinParity() {
		let twin = WebUIButtonGroup { Text("a") }.markup.html
		let replacement = ControlGroup { Text("a") }.markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIDisclosure forwards to DisclosureGroup byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func disclosureTwinParity() {
		let twin = WebUIDisclosure("More", open: true, id: "d") { Text("body") }.markup.html
		let replacement = DisclosureGroup("More", isExpanded: true, id: "d") { Text("body") }.markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUIListView forwards to List byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func listViewTwinParity() {
		let items = [WebUIListItem<String>(id: "a", title: "Alpha", subtitle: "s", meta: "m"), WebUIListItem<String>(id: "b", title: "Beta")]
		let twin = WebUIListView<String>(items: items, selectedID: "a", id: "l").markup.html
		let replacement = List<String>(
			items: [.init(id: "a", title: "Alpha", subtitle: "s", meta: "m"), .init(id: "b", title: "Beta")],
			selectedID: "a",
			id: "l"
		).markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUINavbar forwards to NavigationStack byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func navbarTwinParity() {
		let twin = WebUINavbar(
			brand: "Nexus",
			links: [.init("Home", href: "/", active: true), .init("Docs", href: "/docs")],
			sticky: true,
			search: .init(placeholder: "Search", shortcut: "⌘K", id: "q"),
			mobileMenu: true,
			id: "nav"
		) {
			Text("action")
		}.markup.html
		let replacement = NavigationStack(
			brand: "Nexus",
			links: [.init("Home", href: "/", active: true), .init("Docs", href: "/docs")],
			sticky: true,
			search: .init(placeholder: "Search", shortcut: "⌘K", id: "q"),
			mobileMenu: true,
			id: "nav"
		) {
			Text("action")
		}.markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("WebUITabs forwards to TabView byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func tabsTwinParity() {
		let twin = WebUITabs(tabs: [TabItem(id: "a", label: "A"), TabItem(id: "b", label: "B")], activeTab: "a", id: "t").markup.html
		let replacement = TabView<String>(tabs: [.init(id: "a", label: "A"), .init(id: "b", label: "B")], activeTab: "a", id: "t").markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	@Test("Switch forwards to Toggle's headless switch door byte for byte")
	@available(*, deprecated, message: "byte-parity probe for a deprecated twin")
	func switchTwinParity() {
		let twin = Switch(
			id: "s",
			isOn: true,
			value: "on",
			ariaLabel: "sync",
			disabled: true,
			labelClass: ClassName("toggle"),
			trackClass: ClassName("toggle__track"),
			knobClass: ClassName("toggle__thumb"),
			inputClass: ClassName("toggle__input"),
			caption: Text("Sync").viewNode
		).markup.html
		let replacement = Toggle(
			id: "s",
			isOn: true,
			value: "on",
			ariaLabel: "sync",
			disabled: true,
			labelClass: ClassName("toggle"),
			trackClass: ClassName("toggle__track"),
			knobClass: ClassName("toggle__thumb"),
			inputClass: ClassName("toggle__input"),
			caption: Text("Sync").viewNode
		).markup.html
		#expect(twin == replacement, "twin: \(twin)\nreplacement: \(replacement)")
	}

	// MARK: - style modifiers

	@Test("buttonStyle contributes exactly its own class tokens")
	func buttonStyleTokens() {
		#expect(Div { Text("x") }.buttonStyle(.primary).markup.html == "<div class=\"button button--primary\">x</div>")
		#expect(Div { Text("x") }.buttonStyle(.plain).markup.html == "<div class=\"button\">x</div>")
	}

	@Test("pickerStyle contributes exactly its own class tokens")
	func pickerStyleTokens() {
		let html = Picker("Pick", selection: Box("a").binding) { PickerOption("A", value: "a") }
			.pickerStyle(.segmented).markup.html
		#expect(html.contains("class=\"field segmented\""), "got: \(html)")
	}

	@Test("progressViewStyle switches the renderer, not a stray class")
	func progressViewStyleTokens() {
		let circular = ProgressView(value: 0.5).progressViewStyle(.circular).markup.html
		#expect(circular.hasPrefix("<div class=\"ring\""), "got: \(circular)")
		#expect(!circular.contains("progress__bar"), "got: \(circular)")
		let linear = Div { Text("x") }.progressViewStyle(.circular).markup.html
		#expect(linear.contains("ring"), "got: \(linear)")
	}

	@Test("toggleStyle switches Toggle's shape")
	func toggleStyleShape() {
		let box = Toggle("Sync", isOn: Box(true).binding).markup.html
		#expect(box.contains("class=\"checkbox\""), "got: \(box)")
		let slider = Toggle("Sync", isOn: Box(true).binding).toggleStyle(.switch).markup.html
		#expect(slider.contains("class=\"toggle\""), "got: \(slider)")
		#expect(slider.contains("toggle__track"), "got: \(slider)")
		#expect(!slider.contains("checkbox__box"), "got: \(slider)")
	}

	@Test("labelStyle decides which halves render")
	func labelStyleShape() {
		let icon = Label("Save", systemImage: .accessibility).labelStyle(.iconOnly).markup.html
		#expect(icon.contains("<svg"), "got: \(icon)")
		#expect(!icon.contains("Save"), "got: \(icon)")
	}

	@Test("controlSize contributes exactly the family's size class")
	func controlSizeTokens() {
		#expect(Stepper(1).controlSize(.lg).markup.html.contains("class=\"stepper stepper--lg\""))
		#expect(ProgressView(value: 0.1).controlSize(.sm).markup.html.contains("class=\"progress progress--primary progress--sm\""))
	}
}
