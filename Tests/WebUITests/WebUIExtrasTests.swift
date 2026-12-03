import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// MARK: - Navigation & chrome extras

@Test("WebUINavbar renders brand, links, and sticky marker")
func navbar() {
    let v = WebUINavbar(brand: "App", links: [.init("Home", href: "/", active: true)], sticky: true) { Text("a") }
    let h = v.markup.html
    #expect(h.contains("class=\"navbar navbar--sticky\""))
    #expect(h.contains("navbar__brand"))
    #expect(h.contains("navbar__link navbar__link--active"))
}

@Test("WebUIBottomNav renders items with icons and badge")
func bottomNav() {
    let v = WebUIBottomNav(items: [.init("Home", icon: .star, badge: "3", active: true)])
    #expect(v.markup.html.contains("class=\"bottom-nav\""))
    #expect(v.markup.html.contains("bottom-nav__item"))
}

@Test("WebUIFab renders with icon and label")
func fab() {
    let v = WebUIFab("Add", icon: .star, variant: .secondary, extended: true)
    let h = v.markup.html
    #expect(h.contains("fab fab--secondary fab--extended"))
    #expect(h.contains("fab__label"))
}

@Test("WebUISpeedDial wraps children in a dial stage")
func speedDial() {
    let v = WebUISpeedDial { WebUIFab("A", icon: .star) }
    #expect(v.markup.html.contains("class=\"fab-stage fab-stage--dial\""))
}

@Test("WebUIWizard renders steps and status")
func wizard() {
    let v = WebUIWizard(steps: [.init("One", desc: "d", status: .current), .init("Two", status: .completed)], vertical: true)
    let h = v.markup.html
    #expect(h.contains("class=\"wizard wizard--vertical\""))
    #expect(h.contains("wizard__step--current"))
    #expect(h.contains("wizard__step--completed"))
}

@Test("WebUITransfer renders dual list")
func transfer() {
    let v = WebUITransfer(title: "Members", options: [.init("A"), .init("B", selected: true, moved: true)])
    #expect(v.markup.html.contains("class=\"transfer\""))
    #expect(v.markup.html.contains("transfer__item--selected"))
}

@Test("WebUIButtonGroup joins buttons")
func buttonGroup() {
    let v = WebUIButtonGroup { WebUIButton("A"); WebUIButton("B") }
    #expect(v.markup.html.contains("class=\"button-group\""))
}

@Test("WebUISplitButton renders main + caret")
func splitButton() {
    let v = WebUISplitButton("Save")
    let h = v.markup.html
    #expect(h.contains("class=\"split-button\""))
    #expect(h.contains("button--caret"))
}

@Test("WebUIToc renders table of contents")
func toc() {
    let v = WebUIToc(entries: [.init("Intro", href: "#intro", active: true), .init("Details", href: "#d", depth: 1)])
    let h = v.markup.html
    #expect(h.contains("class=\"toc-rail\""))
    #expect(h.contains("toc-rail__item--active"))
}

// MARK: - Overlays & surfaces extras

@Test("WebUIAccordion renders items")
func accordion() {
    let v = WebUIAccordion(items: [.init("One", open: true) { Text("body") }], variant: .card)
    let h = v.markup.html
    #expect(h.contains("class=\"accordion accordion--card\""))
    #expect(h.contains("accordion__item--open"))
}

@Test("WebUICollapse renders header and content")
func collapse() {
    let v = WebUICollapse("Head", open: true) { Text("body") }
    #expect(v.markup.html.contains("class=\"collapse collapse--open\""))
}

@Test("WebUIActionSheet renders actions and cancel")
func actionSheet() {
    let v = WebUIActionSheet(title: "Actions", actions: [.init("Delete", destructive: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"action-sheet\""))
    #expect(h.contains("action-sheet__item--destructive"))
}

@Test("WebUIBottomSheet renders dialog")
func bottomSheet() {
    let v = WebUIBottomSheet(title: "Sheet", variant: .half) { Text("body") } footer: { WebUIButton("Done") }
    let h = v.markup.html
    #expect(h.contains("class=\"bottom-sheet bottom-sheet--half\""))
    #expect(h.contains("bottom-sheet__footer"))
}

@Test("WebUIDrawer renders edged surface")
func drawer() {
    let v = WebUIDrawer(title: "Drawer", edge: .right, size: .lg) { Text("body") }
    let h = v.markup.html
    #expect(h.contains("class=\"drawer drawer--right drawer--lg\""))
    #expect(h.contains("drawer__panel"))
}

@Test("WebUIPopover renders anchored popover")
func popover() {
    let v = WebUIPopover(title: "Info", text: "tip", side: .top)
    let h = v.markup.html
    #expect(h.contains("class=\"popover popover--top\""))
    #expect(h.contains("popover__arrow"))
}

@Test("WebUIHoverCard renders rich card")
func hoverCard() {
    let v = WebUIHoverCard(name: "Alice", handle: "@alice", bio: "hi", meta: [("Role", "Admin")], domain: "example.com")
    let h = v.markup.html
    #expect(h.contains("class=\"hovercard\""))
    #expect(h.contains("hovercard__bio"))
}

@Test("WebUILinkPreview renders url preview")
func linkPreview() {
    let v = WebUILinkPreview(url: "https://example.com", title: "Title", desc: "Desc")
    let h = v.markup.html
    #expect(h.contains("class=\"link-preview\""))
    #expect(h.contains("link-preview__domain"))
}

@Test("WebUILightbox renders viewer")
func lightbox() {
    let v = WebUILightbox(image: "/img.png", caption: "cap", count: "1/3")
    let h = v.markup.html
    #expect(h.contains("class=\"lightbox\""))
    #expect(h.contains("lightbox__caption"))
}

@Test("WebUIMenu renders items with shortcuts")
func menu() {
    let v = WebUIMenu(items: [.init("Copy", shortcut: "⌘C", icon: .copy, destructive: false)])
    let h = v.markup.html
    #expect(h.contains("class=\"menu\" role=\"menu\""))
    #expect(h.contains("menu__shortcut"))
}

@Test("WebUIContextMenu renders context menu")
func contextMenu() {
    let v = WebUIContextMenu(items: [.init("Open")])
    #expect(v.markup.html.contains("class=\"context-menu\""))
}

@Test("WebUIDropdown renders trigger + panel")
func dropdown() {
    let v = WebUIDropdown("Options") { Text("item") }
    let h = v.markup.html
    // the wrapper is layout only: no routing attributes live on it.
    #expect(h.hasPrefix("<div class=\"dropdown\">"))
    #expect(h.contains("<button class=\"dropdown__trigger\">Options<span class=\"dropdown__chevron\">▾</span></button>"))
    #expect(h.contains("<div class=\"dropdown__panel\">"))
    #expect(!h.contains("data-component-id"), "a dropdown with no id/onSelect routes nothing")
}

@Test("WebUIComboBox renders options panel")
func combo() {
    let v = WebUIComboBox(placeholder: "Search", options: [.init("One", selected: true)], emptyMessage: "none")
    let h = v.markup.html
    #expect(h.contains("class=\"combo\""))
    #expect(h.contains("combo__option--selected"))
}

@Test("WebUICommandPalette renders grouped commands")
func commandPalette() {
    let v = WebUICommandPalette(commands: [.init("New File", group: "File"), .init("New Folder", group: "File")], footer: "navigator")
    let h = v.markup.html
    #expect(h.contains("class=\"command-palette\""))
    #expect(h.contains("command-palette__group-label"))
}

// MARK: - Data & rich display extras

@Test("WebUICalendar renders month grid")
func calendar() {
    let v = WebUICalendar(month: "January", days: [.init(1, today: true), .init(2, selected: true, events: 2)])
    let h = v.markup.html
    #expect(h.contains("class=\"calendar\""))
    #expect(h.contains("calendar__day--today"))
    #expect(h.contains("calendar__event-dot"))
}

@Test("WebUIDatePicker renders day grid")
func datePicker() {
    let v = WebUIDatePicker(month: "Jan", days: [.init(1, today: true), .init(2, rangeStart: true), .init(3, inRange: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"date-picker\""))
    #expect(h.contains("date-picker__day--range-start"))
}

@Test("WebUITimeZonePicker renders list")
func tzPicker() {
    let v = WebUITimeZonePicker(entries: [.init("UTC", offset: "+0", selected: true)])
    #expect(v.markup.html.contains("class=\"tz-picker\""))
}

@Test("WebUICountryPicker renders rows")
func countryPicker() {
    let v = WebUICountryPicker(entries: [.init(flag: "US", name: "United States", code: "+1", offset: "EST")])
    let h = v.markup.html
    #expect(h.contains("class=\"country-picker\""))
    #expect(h.contains("country-picker__flag"))
}

@Test("WebUIGantt renders rows and bars")
func gantt() {
    let v = WebUIGantt(rows: [.init("Build", bars: [.init("compile", start: 0, span: 5, state: .done)])])
    let h = v.markup.html
    #expect(h.contains("class=\"gantt\""))
    #expect(h.contains("gantt__bar"))
}

@Test("WebUIKanban renders columns")
func kanban() {
    let v = WebUIKanban(columns: [.init("Todo", cards: [.init("Task", meta: "m", tags: ["ui", "urgent"], wip: true)])])
    let h = v.markup.html
    #expect(h.contains("class=\"kanban\""))
    #expect(h.contains("kanban__card--wip"))
}

@Test("WebUIDataSheet renders grid")
func dataSheet() {
    let v = WebUIDataSheet(cells: [.init("A1", "hello", num: true), .init("A2", "42", selected: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"sheet\""))
    #expect(h.contains("sheet__cell--selected"))
}

@Test("WebUIJsonTree renders nested nodes")
func jsonTree() {
    let v = WebUIJsonTree(nodes: [.init("user", value: "", type: .number, open: true, children: [.init("name", value: "a", type: .string)])])
    let h = v.markup.html
    #expect(h.contains("class=\"json-tree\""))
    #expect(h.contains("json-tree__children"))
}

@Test("WebUIDiff renders unified diff")
func diff() {
    let v = WebUIDiff(file: "a.swift", stats: "+2 −1", lines: [.init(.added, num: 1, text: "x"), .init(.removed, num: 2, text: "y"), .init(.header, num: 3, text: "@@")])
    let h = v.markup.html
    #expect(h.contains("class=\"diff\""))
    #expect(h.contains("diff__line--add"))
}

@Test("WebUITerminal renders shell window")
func terminal() {
    let v = WebUITerminal(title: "build", lines: [.init(.ok, text: "done"), .init(.error, text: "boom")])
    let h = v.markup.html
    #expect(h.contains("class=\"terminal\""))
    #expect(h.contains("terminal__line--err"))
}

@Test("WebUICodeBlock renders code")
func codeBlock() {
    let v = WebUICodeBlock("let x = 1", language: "swift")
    let h = v.markup.html
    #expect(h.contains("class=\"codeblock\""))
    #expect(h.contains("codeblock__lang"))
}

@Test("WebUIBarChart renders bars")
func barChart() {
    let v = WebUIBarChart(series: [.init("A", value: 3), .init("B", value: 8, accent: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"bar-chart\""))
    #expect(h.contains("bar-chart__bar--accent"))
}

@Test("WebUILineChart renders svg line")
func lineChart() {
    let v = WebUILineChart(points: [.init(0, 1), .init(1, 3), .init(2, 2)])
    let h = v.markup.html
    #expect(h.contains("class=\"line-chart\""))
    #expect(h.contains("line-chart__line"))
}

@Test("WebUIDonut renders with center value")
func donut() {
    let v = WebUIDonut(slices: [.init("iOS", value: 44, color: .c1)], centerValue: "10", centerLabel: "total")
    let h = v.markup.html
    #expect(h.contains("class=\"donut\""))
    #expect(h.contains("donut__center-value"))
}

@Test("WebUIMasonry renders items")
func masonry() {
    let v = WebUIMasonry(items: [.init("a", meta: "m", accent: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"masonry\""))
    #expect(h.contains("masonry__item--accent"))
}

@Test("WebUIMap renders pins")
func map() {
    let v = WebUIMap(pins: [.init("HQ", x: 40, y: 60, active: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"map\""))
    #expect(h.contains("map__pin--active"))
    #expect(h.contains("map__popup"))
}

@Test("WebUIQr renders matrix")
func qr() {
    let v = WebUIQr("hello", label: "scan")
    let h = v.markup.html
    #expect(h.contains("class=\"qr\""))
    #expect(h.contains("qr__cell"))
}

@Test("WebUIPayCard renders preview")
func payCard() {
    let v = WebUIPayCard(number: "4111 1111 1111 1111", holder: "J Doe", brand: .visa)
    let h = v.markup.html
    #expect(h.contains("class=\"paycard\""))
    #expect(h.contains("paycard__number"))
}

// MARK: - Forms & input extras

@Test("WebUISlider renders track, fill, thumb")
func slider() {
    let v = WebUISlider(50, min: 0, max: 100, size: .lg, showLabels: true)
    let h = v.markup.html
    #expect(h.contains("class=\"slider slider--lg\""))
    #expect(h.contains("slider__fill"))
    #expect(h.contains("slider__thumb"))
}

@Test("WebUIToggle renders switch")
func toggle() {
    let v = WebUIToggle("Enabled", checked: true, size: .lg)
    let h = v.markup.html
    #expect(h.contains("class=\"toggle toggle--lg\""))
    #expect(h.contains("toggle__track"))
    #expect(h.contains("checked"))
}

@Test("WebUIStepper renders +/− controls")
func stepper() {
    let v = WebUIStepper(3, size: .sm)
    let h = v.markup.html
    #expect(h.contains("class=\"stepper stepper--sm\""))
    #expect(h.contains("stepper__btn"))
}

@Test("WebUIOTP renders digit cells")
func otp() {
    let v = WebUIOTP(length: 6, value: [1, 2], error: true)
    let h = v.markup.html
    #expect(h.contains("class=\"otp otp--error\""))
    #expect(h.contains("otp__cell--filled"))
}

@Test("WebUIMFA renders qr and steps")
func mfa() {
    let v = WebUIMFA(recoveryCodes: [.init("AAAA-BBBB")])
    let h = v.markup.html
    #expect(h.contains("class=\"mfa\""))
    #expect(h.contains("mfa__recovery-item"))
}

@Test("WebUIRecurrence renders options and days")
func recurrence() {
    let v = WebUIRecurrence(options: [.init("Daily", active: true), .init("Weekly")])
    let h = v.markup.html
    #expect(h.contains("class=\"recurrence\""))
    #expect(h.contains("recurrence__chip--active"))
}

@Test("WebUIMultiSelect renders selected chips")
func multiSelect() {
    let v = WebUIMultiSelect(options: [.init("One", selected: true), .init("Two")], placeholder: "Pick")
    let h = v.markup.html
    #expect(h.contains("class=\"multiselect\""))
    #expect(h.contains("multiselect__trigger"))
    #expect(h.contains("multiselect__option--selected"))
}

@Test("WebUIValidation renders message")
func validation() {
    let v = WebUIValidation("too long", state: .warning)
    let h = v.markup.html
    #expect(h.contains("class=\"validation validation--warning\""))
    #expect(h.contains("validation__text"))
}

@Test("WebUIDropZone renders drop target")
func dropZone() {
    let v = WebUIDropZone("Drop files", hint: "or click", hover: true)
    let h = v.markup.html
    #expect(h.contains("class=\"dropzone dropzone--hover\""))
}

@Test("UploadDestination serializes the typed destination")
func uploadDestination() {
    #expect(UploadDestination.name == "data-upload-into")
    #expect(UploadDestination.attachments.value == "attachments")
    #expect(UploadDestination.folder(path: "docs/x").value == "docs/x")
    #expect(UploadDestination.attachments.serializedAttribute == " data-upload-into=\"attachments\"")
}

@Test("a folder destination is a relative directory, normalized at emission")
func uploadDestinationNormalizes() {
    // the wire value is a directory inside the host's store, never a scheme:
    // the engine prefixes it with nothing and composes `<dir>/<name>` itself.
    #expect(UploadDestination.folder(path: "docs/").value == "docs")
    #expect(UploadDestination.folder(path: "/docs").value == "docs")
    #expect(UploadDestination.folder(path: "./docs").value == "docs")
    #expect(UploadDestination.folder(path: "a//b").value == "a/b")
    #expect(UploadDestination.folder(path: "docs//x/./y/").value == "docs/x/y")
    // `..` is dropped, not resolved: `a/../b` loses the hop, it does not
    // climb out of `a` and back. the value is a behavior and never traps.
    #expect(UploadDestination.folder(path: "../etc").value == "etc")
    #expect(UploadDestination.folder(path: "a/../b").value == "a/b")
    #expect(UploadDestination.folder(path: "..").value == "")
    #expect(UploadDestination.folder(path: "").value == "")
}

@Test("UploadNameTemplate serializes the template")
func uploadNameTemplate() {
    #expect(UploadNameTemplate.name == "data-upload-name-template")
    #expect(UploadNameTemplate(template: "{name}-{seq}.{ext}").value == "{name}-{seq}.{ext}")
    #expect(
        UploadNameTemplate(template: "{name}-{seq}.{ext}").serializedAttribute
            == " data-upload-name-template=\"{name}-{seq}.{ext}\""
    )
}

@Test("WebUIDropZone emits the destination, the route and the event wiring")
func dropZoneContract() {
    let v = WebUIDropZone(
        "Drop files", hint: "or click", hover: true,
        destination: .folder(path: "docs"), route: "/upload/contract", id: "up-a"
    )
    let h = v.markup.html
    #expect(h.contains("data-upload-into=\"docs\""))
    #expect(!h.contains("folder:"))
    #expect(!h.contains("data-upload-name-template"))
    #expect(h.contains("data-upload-to=\"/upload/contract\""))
    #expect(h.contains("data-component-id=\"up-a\""))
    #expect(h.contains("data-event=\"upload-complete\""))
    #expect(h.contains("file-drop__title"))
    #expect(h.contains("type=\"file\""))
}

@Test("a drop zone without an id wires no event, and defaults to /upload")
func dropZoneDefaults() {
    let h = WebUIDropZone("Drop files").markup.html
    #expect(h.contains("data-upload-into=\"attachments\""))
    #expect(h.contains("data-upload-to=\"/upload\""))
    #expect(!h.contains("data-component-id"))
    #expect(!h.contains("data-event"))
}

@Test("a drop zone emits its name template only when one is set")
func dropZoneNameTemplate() {
    let plain = WebUIDropZone("Drop files").markup.html
    #expect(!plain.contains("data-upload-name-template"))
    let templated = WebUIDropZone(
        "Drop files", destination: .folder(path: "docs"),
        nameTemplate: UploadNameTemplate(template: "{name}-{seq}.{ext}")
    ).markup.html
    #expect(templated.contains("data-upload-into=\"docs\""))
    #expect(templated.contains("data-upload-name-template=\"{name}-{seq}.{ext}\""))
}

@Test("a folder path cannot break out of the destination attribute")
func uploadDestinationEscapes() {
    let h = WebUIDropZone("x", destination: .folder(path: "\" ondrop=\"alert(1)"), id: "u").markup.html
    #expect(!h.contains("ondrop=\"alert(1)\""))
    #expect(h.contains("data-upload-into=\"&quot; ondrop=&quot;alert(1)\""))
}

@Test("WebUISignature renders pad")
func signature() {
    let v = WebUISignature("Sign here")
    #expect(v.markup.html.contains("class=\"sigpad\""))
}

@Test("WebUIInlineEdit renders states")
func inlineEdit() {
    let v = WebUIInlineEdit("name", state: .editing, error: true)
    let h = v.markup.html
    #expect(h.contains("inline-edit--editing"))
    #expect(h.contains("inline-edit--error"))
    #expect(h.contains("inline-edit__input--error"))
}

@Test("WebUIMasked renders masked value")
func masked() {
    let v = WebUIMasked("1234", prefix: "$", masked: true)
    let h = v.markup.html
    #expect(h.contains("class=\"masked\""))
    #expect(h.contains("masked__prefix"))
}

@Test("WebUIRating renders stars")
func rating() {
    let v = WebUIRating(4, max: 5, showValue: true)
    let h = v.markup.html
    #expect(h.contains("class=\"rating rating--filled\""))
    #expect(h.contains("rating__star"))
    #expect(h.contains("rating__value"))
}

@Test("WebUITag renders variants")
func tag() {
    let v = WebUITag("beta", variant: .primary, removable: true, count: 3)
    let h = v.markup.html
    #expect(h.contains("class=\"tag tag--primary\""))
    #expect(h.contains("tag__remove"))
}

@Test("WebUIChipInput renders chips and input")
func chipInput() {
    let v = WebUIChipInput(chips: ["a", "b"], placeholder: "add")
    let h = v.markup.html
    #expect(h.contains("class=\"chip-input\""))
    #expect(h.contains("chip__remove"))
}

@Test("WebUICardInput renders card fields")
func cardInput() {
    let v = WebUICardInput(number: "4111", holder: "J", brand: .visa)
    let h = v.markup.html
    #expect(h.contains("class=\"card-input\""))
    #expect(h.contains("card-input__brand-icon--visa"))
}

// MARK: - Comms & social extras

@Test("WebUIMention renders inline mention")
func mention() {
    let v = WebUIMention(text: "alice")
    #expect(v.markup.html.contains("class=\"mention\""))
}

@Test("WebUIMention renders suggestion dropdown")
func mentionDropdown() {
    let v = WebUIMention(options: [.init("Alice", handle: "@alice", active: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"mention-dropdown\""))
    #expect(h.contains("mention-option--active"))
}

@Test("WebUIReactions renders emoji counts")
func reactions() {
    let v = WebUIReactions(reactions: [.init("👍", count: 3, active: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"reactions\""))
    #expect(h.contains("reactions__emoji--active"))
}

@Test("WebUITypingIndicator renders dots")
func typing() {
    let v = WebUITypingIndicator(inline: true)
    #expect(v.markup.html.contains("class=\"typing typing--inline\""))
}

@Test("WebUINotification renders notification")
func notification() {
    let v = WebUINotification(title: "Hi", text: "msg", time: "1m", read: false, icon: nil)
    let h = v.markup.html
    #expect(h.contains("class=\"notification\""))
    #expect(h.contains("notification__unread"))
}

@Test("WebUIToastStack wraps toasts")
func toastStack() {
    let v = WebUIToastStack { WebUIToast(variant: .success, message: "saved") }
    #expect(v.markup.html.contains("class=\"toast-stack\""))
}

@Test("WebUIBell renders badge")
func bell() {
    let v = WebUIBell(count: 3)
    let h = v.markup.html
    #expect(h.contains("class=\"bell\""))
    #expect(h.contains("bell__badge"))
}

// MARK: - Feedback & state extras

@Test("WebUIStatCard renders metric")
func statCard() {
    let v = WebUIStatCard("Requests", value: "12M", delta: "+8%", trend: "up", accent: true)
    let h = v.markup.html
    #expect(h.contains("class=\"stat-card stat-card--accent\""))
    #expect(h.contains("stat-card__delta"))
}

@Test("WebUIDelta renders trend")
func delta() {
    let v = WebUIDelta("+1%", direction: .down)
    #expect(v.markup.html.contains("class=\"delta delta--down\""))
}

@Test("WebUICelebrate renders celebration")
func celebrate() {
    let v = WebUICelebrate(emoji: "🎉", title: "Done", text: "nice")
    let h = v.markup.html
    #expect(h.contains("class=\"celebrate\""))
    #expect(h.contains("celebrate__emoji"))
}

@Test("WebUIConfetti renders burst")
func confetti() {
    let v = WebUIConfetti()
    #expect(v.markup.html.contains("class=\"confetti confetti--round\""))
}

@Test("WebUICountdown renders units")
func countdown() {
    let v = WebUICountdown(label: "Launch", units: [.init(5, label: "m"), .init(3, label: "s")], urgent: true)
    let h = v.markup.html
    #expect(h.contains("class=\"countdown countdown--urgent\""))
    #expect(h.contains("countdown__unit"))
}

@Test("WebUICookieConsent renders banner")
func cookieConsent() {
    let v = WebUICookieConsent(title: "Cookies", text: "we use cookies") { WebUIButton("Accept") }
    let h = v.markup.html
    #expect(h.contains("class=\"cookie-consent\""))
    #expect(h.contains("cookie-consent__actions"))
}

@Test("WebUIPullRefresh renders indicator")
func pullRefresh() {
    let v = WebUIPullRefresh(state: .active, text: "refreshing")
    #expect(v.markup.html.contains("class=\"pull-refresh pull-refresh--active\""))
}

@Test("WebUISkeletonCard renders placeholder")
func skeletonCard() {
    let v = WebUISkeletonCard(withMedia: true)
    #expect(v.markup.html.contains("class=\"skeleton-card\""))
}

@Test("WebUIAppletCard renders tile")
func appletCard() {
    let v = WebUIAppletCard(title: "instances", value: "8")
    let h = v.markup.html
    #expect(h.contains("class=\"applet-card\""))
    #expect(h.contains("applet-card__value"))
}

@Test("WebUIAvatarStack renders overlapping avatars")
func avatarStack() {
    let v = WebUIAvatarStack(initials: ["TS", "JD"], more: 2)
    let h = v.markup.html
    #expect(h.contains("class=\"avatar-stack\""))
    #expect(h.contains("avatar--more"))
}

@Test("WebUIBadgeStatus renders status")
func badgeStatus() {
    let v = WebUIBadgeStatus("online", status: .busy)
    #expect(v.markup.html.contains("class=\"badge-status\""))
}

@Test("WebUIBadgeCount renders icon count")
func badgeCount() {
    let v = WebUIBadgeCount(count: 5, icon: .bell)
    let h = v.markup.html
    #expect(h.contains("class=\"badge-count\""))
    #expect(h.contains("badge-count__num"))
}

@Test("WebUIRadioGroup renders options")
func radioGroup() {
    let v = WebUIRadioGroup(options: [.init("A", value: "a"), .init("B", value: "b")], selected: "a", inline: true)
    let h = v.markup.html
    #expect(h.contains("class=\"radio-group radio-group--inline\""))
    #expect(h.contains("checked"))
}

@Test("WebUICheckboxGroup renders options")
func checkboxGroup() {
    let v = WebUICheckboxGroup(options: [.init("A", checked: true), .init("B", checked: false)])
    let h = v.markup.html
    #expect(h.contains("class=\"checkbox-group\""))
    #expect(h.contains("checkbox__box"))
    #expect(h.contains("checked"))
}

// MARK: - Self-wiring (controlAttributes) tests

@Test("WebUIAccordion self-wires item headers when given id + onToggle")
func accordionSelfWires() {
    let v = WebUIAccordion(items: [.init("One", open: true) { Text("body") }, .init("Two") { Text("b") }],
                           id: "acc", onToggle: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"acc\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"acc-item-0\""))
    #expect(h.contains("id=\"acc-item-1\""))
}

@Test("WebUIToggle self-wires its checkbox with change event")
func toggleSelfWires() {
    let v = WebUIToggle("x", id: "t", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"t-input\""))
    #expect(h.contains("data-event=\"change\""))
    #expect(h.contains("id=\"t-input\""))
}

@Test("WebUIStepper self-wires +/− buttons")
func stepperSelfWires() {
    let v = WebUIStepper(3, id: "s", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"s\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"s-dec\""))
    #expect(h.contains("id=\"s-inc\""))
}

@Test("WebUIDrawer self-wires its close button")
func drawerSelfWires() {
    let v = WebUIDrawer(title: "t", id: "d", onDismiss: { _ in [] }) { Text("body") }
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"d\""))
    #expect(h.contains("id=\"d-close\""))
}

@Test("WebUIMenu self-wires each item")
func menuSelfWires() {
    let v = WebUIMenu(items: [.init("A"), .init("B")], id: "m", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"m\""))
    #expect(h.contains("id=\"m-item-0\""))
    #expect(h.contains("id=\"m-item-1\""))
}

@Test("WebUISlider self-wires its range input")
func sliderSelfWires() {
    let v = WebUISlider(50, id: "sl", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"sl-input\""))
    #expect(h.contains("data-event=\"input\""))
}

// MARK: - Curated-set self-wiring tests (subagent-wired components)

@Test("WebUIBottomNav self-wires items")
func bottomNavSelfWires() {
    let v = WebUIBottomNav(items: [.init("A", icon: .star), .init("B", icon: .star)], id: "bn", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"bn\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"bn-item-0\""))
    #expect(h.contains("id=\"bn-item-1\""))
}

@Test("WebUIFab self-wires on tap")
func fabSelfWires() {
    let v = WebUIFab("Add", icon: .star, id: "f", onTap: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"f\""))
    #expect(h.contains("data-event=\"click\""))
}

@Test("WebUISplitButton self-wires main + caret")
func splitButtonSelfWires() {
    let v = WebUISplitButton("Save", id: "sb", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"sb\""))
    #expect(h.contains("id=\"sb-main\""))
    #expect(h.contains("id=\"sb-caret\""))
}

@Test("WebUIActionSheet self-wires actions + cancel")
func actionSheetSelfWires() {
    let v = WebUIActionSheet(actions: [.init("A"), .init("B", destructive: true)], id: "as", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"as\""))
    #expect(h.contains("id=\"as-item-0\""))
    #expect(h.contains("id=\"as-cancel\""))
}

@Test("WebUIBottomSheet self-wires its close button")
func bottomSheetSelfWires() {
    let v = WebUIBottomSheet(title: "t", id: "bs", onDismiss: { _ in [] }) { Text("body") }
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"bs\""))
    #expect(h.contains("id=\"bs-close\""))
}

@Test("WebUIDropdown self-wires its trigger as the boundary")
func dropdownSelfWires() {
    let v = WebUIDropdown("Options", id: "dd", onSelect: { _ in [] }) { Text("x") }
    let h = v.markup.html
    // the id the engine dispatches to is the id the caller keyed on: the
    // button carries it, the wrapper does not, and no `-trigger` exists.
    #expect(h.contains("<button class=\"dropdown__trigger\" id=\"dd\" data-component-id=\"dd\" data-event=\"click\">"))
    #expect(!h.contains("-trigger"), "the trigger id must be the component id, not a suffixed one")
    #expect(h.hasPrefix("<div class=\"dropdown\">"), "the wrapper must stay free of routing attributes")
}

@Test("WebUILightbox self-wires nav buttons")
func lightboxSelfWires() {
    let v = WebUILightbox(image: "/i.png", id: "lb", onNavigate: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"lb\""))
    #expect(h.contains("id=\"lb-prev\""))
    #expect(h.contains("id=\"lb-next\""))
    #expect(h.contains("id=\"lb-close\""))
}

@Test("WebUIContextMenu self-wires via inner menu")
func contextMenuSelfWires() {
    let v = WebUIContextMenu(items: [.init("A")], id: "cm", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"cm\""))
    #expect(h.contains("id=\"cm-item-0\""))
}

@Test("WebUICalendar self-wires days")
func calendarSelfWires() {
    let v = WebUICalendar(month: "Jan", days: [.init(1), .init(2)], id: "cal", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"cal\""))
    #expect(h.contains("id=\"cal-day-0\""))
    #expect(h.contains("id=\"cal-day-1\""))
}

@Test("WebUIDatePicker self-wires days")
func datePickerSelfWires() {
    let v = WebUIDatePicker(month: "Jan", days: [.init(1)], id: "dp", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"dp\""))
    #expect(h.contains("id=\"dp-day-0\""))
}

@Test("WebUITimeZonePicker self-wires entries")
func tzSelfWires() {
    let v = WebUITimeZonePicker(entries: [.init("UTC", offset: "+0")], id: "tz", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"tz\""))
    #expect(h.contains("id=\"tz-tz-0\""))
}

@Test("WebUICountryPicker self-wires rows")
func countrySelfWires() {
    let v = WebUICountryPicker(entries: [.init(flag: "US", name: "USA", code: "+1", offset: "EST")], id: "c", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"c\""))
    #expect(h.contains("id=\"c-row-0\""))
}

@Test("WebUIMultiSelect self-wires options")
func multiSelectSelfWires() {
    let v = WebUIMultiSelect(options: [.init("A"), .init("B")], id: "ms", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"ms\""))
    #expect(h.contains("id=\"ms-opt-0\""))
    #expect(h.contains("id=\"ms-opt-1\""))
}

@Test("WebUIOTP self-wires cell inputs")
func otpSelfWires() {
    let v = WebUIOTP(length: 4, id: "otp", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"otp-cell-0\""))
    #expect(h.contains("id=\"otp-cell-0\""))
}

@Test("WebUIRating self-wires stars")
func ratingSelfWires() {
    let v = WebUIRating(4, id: "r", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"r\""))
    #expect(h.contains("id=\"r-star-1\""))
}

@Test("WebUIInlineEdit self-wires save")
func inlineEditSelfWires() {
    let v = WebUIInlineEdit("n", state: .editing, id: "ie", onSave: { _ in [] })
    let h = v.markup.html
    // the save control owns the handler (clicking the root or the cancel
    // pencil must not save); the root keeps its id and the inline-edit marker.
    #expect(h.contains("data-component-id=\"ie-save\""))
    #expect(h.contains("id=\"ie-save\""))
    #expect(!h.contains("data-component-id=\"ie\""))
}

@Test("WebUIRecurrence self-wires chips and days")
func recurrenceSelfWires() {
    let v = WebUIRecurrence(options: [.init("Daily", active: true)], id: "rec", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"rec\""))
    #expect(h.contains("id=\"rec-chip-0\""))
    #expect(h.contains("id=\"rec-day-0\""))
}

@Test("WebUIChipInput self-wires remove buttons")
func chipInputSelfWires() {
    let v = WebUIChipInput(chips: ["a", "b"], id: "ci", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"ci\""))
    #expect(h.contains("id=\"ci-chip-0\""))
}

@Test("WebUITag self-wires its remove button")
func tagSelfWires() {
    let v = WebUITag("beta", removable: true, id: "tg", onRemove: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"tg\""))
    #expect(h.contains("id=\"tg-remove\""))
}

@Test("WebUIReactions self-wires emoji")
func reactionsSelfWires() {
    let v = WebUIReactions(reactions: [.init("👍", count: 1)], id: "rx", onChange: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"rx\""))
    #expect(h.contains("id=\"rx-r-0\""))
}

@Test("WebUINotification self-wires on tap")
func notificationSelfWires() {
    let v = WebUINotification(text: "n", id: "nt", onTap: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"nt\""))
}

@Test("WebUIBell self-wires on tap")
func bellSelfWires() {
    let v = WebUIBell(count: 1, id: "b", onTap: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"b\""))
}

@Test("WebUIMention self-wires options")
func mentionSelfWires() {
    let v = WebUIMention(options: [.init("Alice", handle: "@a")], id: "mn", onSelect: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"mn\""))
    #expect(h.contains("id=\"mn-option-0\""))
}

@Test("WebUICookieConsent self-wires")
func cookieConsentSelfWires() {
    let v = WebUICookieConsent(text: "c", id: "cc", onSelect: { _ in [] }) { WebUIButton("Accept") }
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"cc\""))
}

@Test("WebUIPullRefresh self-wires on refresh")
func pullRefreshSelfWires() {
    let v = WebUIPullRefresh(state: .active, id: "pr", onRefresh: { _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"pr\""))
}

// MARK: - Dropdown contract: caller-owned trigger, server-owned open state

/// a stand-in for a caller-rendered control: markup with its own id, routing
/// attribute, aria, and classes. the component must not touch a byte of it.
private struct CallerControl: View {
    let html: String
    func render(into buffer: inout HTMLBuffer) { buffer.append(html) }
}

@Test("WebUIDropdown opens from server state alone")
func dropdownOpenState() {
    let closed = WebUIDropdown("Options", id: "dd") { Text("x") }.markup.html
    #expect(closed.hasPrefix("<div class=\"dropdown\">"))
    #expect(!closed.contains("dropdown--open"))
    #expect(!closed.contains("aria-expanded"), "a closed dropdown ships no expanded state")

    let open = WebUIDropdown("Options", id: "dd", isOpen: true) { Text("x") }.markup.html
    #expect(open.hasPrefix("<div class=\"dropdown dropdown--open\">"))
    #expect(open.contains("aria-expanded=\"true\""))
}

@Test("WebUIDropdown renders a caller trigger verbatim")
func dropdownCallerTrigger() {
    let caller = "<button class=\"button button--ghost\" id=\"acct\" data-component-id=\"acct\" data-event=\"click\" type=\"button\" aria-haspopup=\"menu\" aria-expanded=\"false\"><span class=\"avatar avatar--sm\">TS</span><span class=\"button__label\">tanner</span></button>"
    let v = WebUIDropdown(isOpen: true,
                          trigger: { CallerControl(html: caller) },
                          panel: { Text("Sign out") })
    let h = v.markup.html
    #expect(h.contains(caller), "the caller's own id, handle, and aria must survive byte for byte")
    #expect(h.components(separatedBy: "<button").count - 1 == 1, "the caller's button must not be wrapped in another")
    #expect(!h.contains("dropdown__chevron"), "no chevron may be injected into a caller trigger")
    #expect(h.hasPrefix("<div class=\"dropdown dropdown--open\">"), "the wrapper is layout only")
}

@Test("WebUIDropdown injects nothing into a caller trigger given id + onSelect")
func dropdownCallerTriggerWithoutInjection() {
    let caller = "<span id=\"acct\" data-component-id=\"acct\" role=\"button\" aria-expanded=\"true\">tanner</span>"
    let h = WebUIDropdown(id: "acct", onSelect: { _ in [] },
                          trigger: { CallerControl(html: caller) },
                          panel: { Text("x") }).markup.html
    #expect(h.contains(caller))
    #expect(!h.contains("data-event"), "this form emits no routing attributes; the caller's own stand")
    #expect(h.components(separatedBy: "data-component-id=\"acct\"").count - 1 == 1,
            "the component must not repeat the caller's handle")
}

@Test("the sheet styles the dropdown panel and keeps it closed until open")
func dropdownPanelIsStyled() {
    // the component is inert without these two rules: its panel would render
    // inline, unstyled and permanently visible — the pre-change behaviour.
    let css = DesignSystemAssets.minifiedCss
    let base = css.range(of: ".dropdown__panel {").map { css[$0.upperBound...].prefix { $0 != "}" } }
    #expect(base != nil, "`.dropdown__panel` has no rule in the served sheet")
    #expect(base?.contains("display: none") == true, "the panel must not paint while closed")
    #expect(base?.contains("position: absolute") == true, "the panel floats under the trigger")
    #expect(base?.contains("min-width: 11rem") == true)
    #expect(base?.contains("z-index: var(--z-dropdown)") == true)
    #expect(css.contains(".dropdown--open .dropdown__panel { display: block; }"),
            "the open state must be the only thing that paints the panel")
}
