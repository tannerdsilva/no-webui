import Testing
import Foundation
import Synchronization
import WebUI
@testable import WebUIDesignSystem

// MARK: - Navigation & chrome extras

@Test("NavigationStack renders brand, links, and sticky marker")
func navbar() {
    let v = NavigationStack(brand: "App", links: [.init("Home", href: "/", active: true)], sticky: true) { Text("a") }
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
    let v = WebUIFab("Add", icon: .star, tone: .secondary, extended: true)
    let h = v.markup.html
    #expect(h.contains("fab fab--secondary fab--extended"))
    #expect(h.contains("fab__label"))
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

@Test("ControlGroup joins buttons")
func buttonGroup() {
    let v = ControlGroup { Button("A"); Button("B") }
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
    let v = WebUIAccordion(items: [.init("One", open: true) { Text("body") }], appearance: .card)
    let h = v.markup.html
    #expect(h.contains("class=\"accordion accordion--card\""))
    #expect(h.contains("accordion__item--open"))
}

@Test("WebUIActionSheet renders actions and cancel")
func actionSheet() {
    let v = WebUIActionSheet(title: "Actions", actions: [.init("Delete", destructive: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"action-sheet\""))
    #expect(h.contains("action-sheet__item--destructive"))
}

@Test("WebUIHoverCard renders rich card")
func hoverCard() {
    let v = WebUIHoverCard(name: "Alice", handle: "@alice", bio: "hi", meta: [("Role", "Admin")], domain: "example.com")
    let h = v.markup.html
    #expect(h.contains("class=\"hovercard\""))
    #expect(h.contains("hovercard__bio"))
}

@Test("WebUILightbox renders viewer")
func lightbox() {
    let v = WebUILightbox(image: "/img.png", caption: "cap", count: "1/3")
    let h = v.markup.html
    #expect(h.contains("class=\"lightbox\""))
    #expect(h.contains("lightbox__caption"))
}

@Test("Menu renders items with shortcuts")
func menu() {
    let v = Menu(items: [MenuItem<String>("Copy", shortcut: "⌘C", icon: .copy)], style: .menu)
    let h = v.markup.html
    #expect(h.contains("class=\"menu\" role=\"menu\""))
    #expect(h.contains("menu__shortcut"))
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

@Test("DatePicker renders day grid")
func datePicker() {
    let v = DatePicker(month: "Jan", days: [.init(1, today: true), .init(2, rangeStart: true), .init(3, inRange: true)])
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

@Test("WebUIDataSheet evaluates its formulas through the grid engine")
func dataSheetFormulas() {
    let v = WebUIDataSheet(cells: [
        .init("A1", "2", num: true),
        .init("B1", "3", num: true),
        .init("C1", "=A1*B1"),
        .init("C2", "=SUM(A1:B1)", selected: true),
    ])
    let h = v.markup.html
    // the formula cells render the engine's values, not the source text
    #expect(h.contains(">6</div>"))
    #expect(h.contains(">5</div>"))
    #expect(h.contains("sheet__cell--formula"))
    // the formula bar shows the active cell's source
    #expect(h.contains("=SUM(A1:B1)"))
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

@Test("WebUIMasonry renders items")
func masonry() {
    let v = WebUIMasonry(items: [.init("a", meta: "m", accent: true)])
    let h = v.markup.html
    #expect(h.contains("class=\"masonry\""))
    #expect(h.contains("masonry__item--accent"))
}

// MARK: - Forms & input extras

@Test("Stepper renders +/− controls")
func stepper() {
    let v = Stepper(3, size: .sm)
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
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "up-a").value)\""))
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

@Test("WebUISignature renders a real stroke surface")
func signature() {
    let v = WebUISignature("Sign here")
    let h = v.markup.html
    #expect(h.contains("class=\"sigpad\""))
    // d8: the empty div became a canvas the graphics shim binds.
    #expect(h.contains("<canvas"))
    #expect(h.contains("data-webui-gfx=\"signature\""))
    #expect(h.contains("data-gfx-action=\"signature-clear\""))
    #expect(h.contains("data-gfx-action=\"signature-export\""))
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
    let v = WebUITag("beta", appearance: .primary, removable: true, count: 3)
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
    let v = WebUIToastStack { WebUIToast(tone: .success, message: "saved") }
    #expect(v.markup.html.contains("class=\"toast-stack toast-stack--top-trailing\""))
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

@Test("WebUIStatCard announces an explicit ariaLabel on the interactive door")
func statCardAriaLabel() {
    let h = WebUIStatCard("Requests", value: "500", id: "kpi", onTap: { _ in .refresh }, ariaLabel: "Requests: 500").markup.html
    #expect(h.hasPrefix("<button type=\"button\" class=\"stat-card\" aria-label=\"Requests: 500\" data-component-id=\""), "got: \(h)")
}

@Test("WebUIStatCard without ariaLabel keeps its content-derived name")
func statCardNoAriaLabel() {
    let h = WebUIStatCard("Requests", value: "500", id: "kpi", onTap: { _ in .refresh }).markup.html
    #expect(h.hasPrefix("<button type=\"button\" class=\"stat-card\" data-component-id=\""), "got: \(h)")
    #expect(!h.contains("aria-label"), "got: \(h)")
}

@Test("WebUIStatCard inert render ignores ariaLabel because there is no control to name")
func statCardInertAriaLabel() {
    let h = WebUIStatCard("Requests", value: "500", ariaLabel: "Requests: 500").markup.html
    #expect(h.hasPrefix("<div class=\"stat-card\">"), "got: \(h)")
    #expect(!h.contains("aria-label"), "got: \(h)")
}

@Test("WebUIDelta renders trend")
func delta() {
    let v = WebUIDelta("+1%", direction: .down)
    #expect(v.markup.html.contains("class=\"delta delta--down\""))
}

@Test("WebUISkeletonCard renders placeholder")
func skeletonCard() {
    let v = WebUISkeletonCard(withMedia: true)
    #expect(v.markup.html.contains("class=\"skeleton-card\""))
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
                           id: "acc", onToggle: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "acc").value)\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"acc-item-0\""))
    #expect(h.contains("id=\"acc-item-1\""))
}

@Test("Stepper self-wires +/− buttons")
func stepperSelfWires() {
    let v = Stepper(3, id: "s", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "s").value)\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"s-dec\""))
    #expect(h.contains("id=\"s-inc\""))
}

@Test("Menu self-wires each item")
func menuSelfWires() {
    let v = Menu(items: [MenuItem<String>("A"), MenuItem<String>("B")], id: "m", style: .menu, onSelect: { _, _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "m").value)\""))
    #expect(h.contains("id=\"m-item-0\""))
    #expect(h.contains("id=\"m-item-1\""))
}

// MARK: - Curated-set self-wiring tests (subagent-wired components)

@Test("WebUIBottomNav self-wires items")
func bottomNavSelfWires() {
    let v = WebUIBottomNav(items: [.init("A", icon: .star), .init("B", icon: .star)], id: "bn", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "bn").value)\""))
    #expect(h.contains("data-event=\"click\""))
    #expect(h.contains("id=\"bn-item-0\""))
    #expect(h.contains("id=\"bn-item-1\""))
}

@Test("WebUIFab self-wires on tap")
func fabSelfWires() {
    let v = WebUIFab("Add", icon: .star, id: "f", onTap: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "f").value)\""))
    #expect(h.contains("data-event=\"click\""))
}

@Test("WebUISplitButton self-wires main + caret")
func splitButtonSelfWires() {
    let v = WebUISplitButton("Save", id: "sb", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "sb").value)\""))
    #expect(h.contains("id=\"sb-main\""))
    #expect(h.contains("id=\"sb-caret\""))
}

@Test("WebUIActionSheet self-wires actions + cancel")
func actionSheetSelfWires() {
    let v = WebUIActionSheet(actions: [.init("A"), .init("B", destructive: true)], id: "as", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "as").value)\""))
    #expect(h.contains("id=\"as-item-0\""))
    #expect(h.contains("id=\"as-cancel\""))
}

@Test("WebUIDropdown self-wires its trigger as the boundary")
func dropdownSelfWires() {
    let v = WebUIDropdown("Options", id: "dd", onSelect: { _ in .fragments([]) }) { Text("x") }
    let h = v.markup.html
    // the id the engine dispatches to is the id the caller keyed on: the
    // button carries it, the wrapper does not, and no `-trigger` exists.
    #expect(h.contains("<button class=\"dropdown__trigger\" id=\"dd\" data-component-id=\"\(ComponentID(seed: "dd").value)\" data-event=\"click\">"))
    #expect(!h.contains("-trigger"), "the trigger id must be the component id, not a suffixed one")
    #expect(h.hasPrefix("<div class=\"dropdown\">"), "the wrapper must stay free of routing attributes")
}

@Test("WebUILightbox self-wires nav buttons")
func lightboxSelfWires() {
    let v = WebUILightbox(image: "/i.png", id: "lb", onNavigate: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "lb").value)\""))
    #expect(h.contains("id=\"lb-prev\""))
    #expect(h.contains("id=\"lb-next\""))
    #expect(h.contains("id=\"lb-close\""))
}

@Test("a context menu's inner Menu self-wires each item")
func contextMenuSelfWires() {
    let v = Menu(items: [MenuItem<String>("A")], id: "cm", style: .menu, onSelect: { _, _ in [] })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "cm").value)\""))
    #expect(h.contains("id=\"cm-item-0\""))
}

@Test("WebUICalendar self-wires days")
func calendarSelfWires() {
    let v = WebUICalendar(month: "Jan", days: [.init(1), .init(2)], id: "cal", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    let days = (0..<2).map { MintedDOMTarget("cal").token.child("calendar.day").child($0).domID }
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "cal").value)\""))
    #expect(h.contains("id=\"\(days[0])\""))
    #expect(h.contains("id=\"\(days[1])\""))
}

@Test("DatePicker self-wires days")
func datePickerSelfWires() {
    let v = DatePicker(month: "Jan", days: [.init(1)], id: "dp", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "dp").value)\""))
    #expect(h.contains("id=\"dp-day-0\""))
}

@Test("WebUITimeZonePicker self-wires entries")
func tzSelfWires() {
    let v = WebUITimeZonePicker(entries: [.init("UTC", offset: "+0")], id: "tz", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    let entry = MintedDOMTarget("tz").token.child("time-zone-picker.entry").child(0).domID
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "tz").value)\""))
    #expect(h.contains("id=\"\(entry)\""))
}

@Test("WebUICountryPicker self-wires rows")
func countrySelfWires() {
    let v = WebUICountryPicker(entries: [.init(flag: "US", name: "USA", code: "+1", offset: "EST")], id: "c", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    let row = MintedDOMTarget("c").token.child("country-picker.row").child(0).domID
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "c").value)\""))
    #expect(h.contains("id=\"\(row)\""))
}

@Test("WebUIMultiSelect self-wires options")
func multiSelectSelfWires() {
    let v = WebUIMultiSelect(options: [.init("A"), .init("B")], id: "ms", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "ms").value)\""))
    #expect(h.contains("id=\"ms-opt-0\""))
    #expect(h.contains("id=\"ms-opt-1\""))
}

@Test("WebUIOTP self-wires cell inputs")
func otpSelfWires() {
    let v = WebUIOTP(length: 4, id: "otp", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "otp-cell-0").value)\""))
    #expect(h.contains("id=\"otp-cell-0\""))
}

@Test("WebUIRating self-wires stars")
func ratingSelfWires() {
    let v = WebUIRating(4, id: "r", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "r").value)\""))
    #expect(h.contains("id=\"r-star-1\""))
}

@Test("WebUIInlineEdit self-wires save")
func inlineEditSelfWires() {
    let v = WebUIInlineEdit("n", state: .editing, id: "ie", onSave: { _ in .fragments([]) })
    let h = v.markup.html
    // the save control owns the handler (clicking the root or the cancel
    // pencil must not save); the root keeps its id and the inline-edit marker.
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "ie-save").value)\""))
    #expect(h.contains("id=\"ie-save\""))
    #expect(!h.contains("data-component-id=\"\(ComponentID(seed: "ie").value)\""))
}

@Test("WebUIChipInput self-wires remove buttons")
func chipInputSelfWires() {
    let v = WebUIChipInput(chips: ["a", "b"], id: "ci", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "ci").value)\""))
    #expect(h.contains("id=\"ci-chip-0\""))
}

@Test("WebUITag self-wires its remove button")
func tagSelfWires() {
    let v = WebUITag("beta", removable: true, id: "tg", onRemove: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "tg").value)\""))
    #expect(h.contains("id=\"tg-remove\""))
}

@Test("WebUIReactions self-wires emoji")
func reactionsSelfWires() {
    let v = WebUIReactions(reactions: [.init("👍", count: 1)], id: "rx", onChange: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "rx").value)\""))
    #expect(h.contains("id=\"rx-r-0\""))
}

@Test("WebUINotification self-wires on tap")
func notificationSelfWires() {
    let v = WebUINotification(text: "n", id: "nt", onTap: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "nt").value)\""))
}

@Test("WebUIBell self-wires on tap")
func bellSelfWires() {
    let v = WebUIBell(count: 1, id: "b", onTap: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "b").value)\""))
}

@Test("WebUIMention self-wires options")
func mentionSelfWires() {
    let v = WebUIMention(options: [.init("Alice", handle: "@a")], id: "mn", onSelect: { _ in .fragments([]) })
    let h = v.markup.html
    #expect(h.contains("data-component-id=\"\(ComponentID(seed: "mn").value)\""))
    #expect(h.contains("id=\"mn-option-0\""))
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
    let caller = "<button class=\"button button--ghost\" id=\"acct\" data-component-id=\"\(ComponentID(seed: "acct").value)\" data-event=\"click\" type=\"button\" aria-haspopup=\"menu\" aria-expanded=\"false\"><span class=\"avatar avatar--sm\">TS</span><span class=\"button__label\">tanner</span></button>"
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
    let caller = "<span id=\"acct\" data-component-id=\"\(ComponentID(seed: "acct").value)\" role=\"button\" aria-expanded=\"true\">tanner</span>"
    let h = WebUIDropdown(id: "acct", onSelect: { _ in .fragments([]) },
                          trigger: { CallerControl(html: caller) },
                          panel: { Text("x") }).markup.html
    #expect(h.contains(caller))
    #expect(!h.contains("data-event"), "this form emits no routing attributes; the caller's own stand")
    #expect(h.components(separatedBy: "data-component-id=\"\(ComponentID(seed: "acct").value)\"").count - 1 == 1,
            "the component must not repeat the caller's handle")
}

@Test("the sheet styles the dropdown panel and keeps it closed until open")
func dropdownPanelIsStyled() {
    // the component is inert without these two rules: its panel would render
    // inline, unstyled and permanently visible — the pre-change behaviour.
    let css = DesignSystemAssets.minifiedCss
    let base = css.range(of: ".dropdown__panel{").map { css[$0.upperBound...].prefix { $0 != "}" } }
    #expect(base != nil, "`.dropdown__panel` has no rule in the served sheet")
    #expect(base?.contains("display:none") == true, "the panel must not paint while closed")
    #expect(base?.contains("position:absolute") == true, "the panel floats under the trigger")
    #expect(base?.contains("min-width:11rem") == true)
    #expect(base?.contains("z-index:var(--z-dropdown)") == true)
    #expect(css.contains(".dropdown--open .dropdown__panel{display:block}"),
            "the open state must be the only thing that paints the panel")
}

// MARK: - Outcome-handler doors (ExtrasIdentity.wiring, DropZone, InlineEdit)

@Test("ExtrasIdentity.wiring emits the readable seed for a readable root and the token for a token root")
func extrasIdentityWiringOutcomeDoor() async {
    let handler: OutcomeHandler = { _ in .fragments([]) }
    let router = EventRouter()
    let token = ElementID().token
    let html = RenderContext.$current.withValue(RenderContext(router: router)) {
        (
            readable: Element(.button, ExtrasIdentity.readable("r").wiring(.click, handler)) { Text("x") }.markup.html,
            token: Element(.button, ExtrasIdentity.token(token).wiring(.click, handler)) { Text("x") }.markup.html,
            multi: Element(.button, ExtrasIdentity.readable("m").wiring([.click, .change], handler)) { Text("x") }.markup.html,
            bare: Element(.button, ExtrasIdentity.readable("b").wiring(.click, nil)) { Text("x") }.markup.html
        )
    }
    #expect(html.readable.contains("data-component-id=\"\(ComponentID(seed: "r").value)\" data-event=\"click\""), "got: \(html.readable)")
    #expect(html.token.contains("data-component-id=\"\(ComponentID(token).value)\" data-event=\"click\""), "got: \(html.token)")
    #expect(html.multi.contains("data-component-id=\"\(ComponentID(seed: "m").value)\" data-event=\"click\" data-events=\"click,change\""), "got: \(html.multi)")
    #expect(!html.bare.contains("data-component-id"), "a nil handler wires nothing: \(html.bare)")
    #expect(router.handlerCount == 3, "one registration per wired identity, none for the nil handler")
}

@Test("WebUIInlineEdit's onSave receives the value the save click carried")
func inlineEditOnSaveValue() async {
    let router = EventRouter()
    let seen = Mutex<[String]>([])
    let html = RenderContext.$current.withValue(RenderContext(router: router)) {
        WebUIInlineEdit("v", state: .editing, id: "ie2", onSave: { value in
            seen.withLock { $0.append(value) }
            return .refresh
        }).markup.html
    }
    let save = ComponentID(seed: "ie2-save")
    #expect(html.contains("data-component-id=\"\(save.value)\""), "got: \(html)")
    _ = await router.dispatch(EventData(component: save, event: .click, data: ["value": .string("edited")]))
    _ = await router.dispatch(EventData(component: save, event: .click))
    #expect(seen.withLock { $0 } == ["edited", ""], "a missing value reads as the empty string")
}

@Test("WebUIDropZone with onComplete wires the upload-complete outcome")
func dropZoneOnCompleteOutcome() async throws {
    let router = EventRouter()
    let seen = Mutex<String?>(nil)
    let html = RenderContext.$current.withValue(RenderContext(router: router)) {
        WebUIDropZone("Drop files", id: "dz2", onComplete: { event in
            seen.withLock { $0 = event.string("name") }
            return .refresh
        }).markup.html
    }
    // the outcome binding carries the zone's routing pair; read the id it emitted.
    let prefix = "data-component-id=\""
    let start = try #require(html.range(of: prefix))
    let tail = html[start.upperBound...]
    let id = String(tail[..<tail.firstIndex(of: "\"")!])
    #expect(html.contains("data-event=\"upload-complete\""), "got: \(html)")
    let zone = ComponentID(domID: id)!
    #expect(zone.value == id)
    let outcome = await router.dispatch(EventData(
        component: zone,
        event: .custom("upload-complete"),
        data: ["name": .string("a.txt"), "path": .string("docs/a.txt"), "bytes": .string("12")]
    ))
    #expect(seen.withLock { $0 } == "a.txt")
    if case .refresh = outcome {} else { Issue.record("expected .refresh, got \(outcome)") }
}

@Test("a drop zone without onComplete keeps its declared upload-complete routing and registers no handler")
func dropZoneDeclaredRoutingWithoutHandler() {
    let router = EventRouter()
    let html = RenderContext.$current.withValue(RenderContext(router: router)) {
        WebUIDropZone("Drop files", id: "dz3").markup.html
    }
    #expect(html.contains("data-component-id=\"\(ComponentID(seed: "dz3").value)\" data-event=\"upload-complete\""), "got: \(html)")
    #expect(router.handlerCount == 0, "declared routing is pure data, not a registration")
}
