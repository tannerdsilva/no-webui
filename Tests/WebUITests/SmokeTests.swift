import Testing
import WebUI
import WebUIDesignSystem

// MARK: - HTML Structural Validation Helpers

/// count occurrences of a substring
func count(_ str: String, _ substr: String) -> Int {
    str.components(separatedBy: substr).count - 1
}

/// extract all tags from HTML
func extractTags(_ html: String) -> [String] {
    var tags: [String] = []
    var i = html.startIndex
    let rawTextTags: Set<String> = ["script", "style"]

    while i < html.endIndex {
        if html[i] == "<" {
            let rest = html[i...]
            guard let close = rest.firstIndex(of: ">") else { break }
            let tagContent = String(rest[..<close].dropFirst())

            // skip comments, doctype, processing instructions
            if tagContent.hasPrefix("!") || tagContent.hasPrefix("?") {
                i = html.index(after: close)
                continue
            }

            // determine if this is a closing tag
            let isClosing = tagContent.hasPrefix("/")
            // self-closing tags (<path/>, <polygon/>, <img/>, …) are
            // balanced by construction — never push them onto the stack.
            let isSelfClosing = tagContent.hasSuffix("/")
            let nameStart = isClosing ? tagContent.index(after: tagContent.startIndex) : tagContent.startIndex
            let tagName = String(tagContent[nameStart...]
                .prefix(while: { !$0.isWhitespace && $0 != "/" && $0 != ">" }))

            if !tagName.isEmpty, !isSelfClosing {
                tags.append(isClosing ? "/\(tagName)" : String(tagName))

                // if this is an opening raw-text tag (script, style),
                // skip ahead to the closing tag to avoid parsing
                // < and > characters inside the content
                if !isClosing && rawTextTags.contains(tagName.lowercased()) {
                    let afterOpen = html.index(after: close)
                    if let closeTagStart = html[afterOpen...].firstRange(of: "</\(tagName)") {
                        if let closeTagEnd = html[closeTagStart.upperBound...].firstIndex(of: ">") {
                            i = html.index(after: closeTagEnd)
                            tags.append("/\(tagName.lowercased())")
                            continue
                        }
                    }
                }
            }

            i = html.index(after: close)
            continue
        }
        i = html.index(after: i)
    }
    return tags
}

/// validate tag balance — every opening tag has a matching closing tag
func validateTagBalance(_ html: String, sourceLocation: SourceLocation = #_sourceLocation) -> Bool {
    let tags = extractTags(html)
    var stack: [String] = []
    var history: [String] = []
    let voidElements: Set<String> = ["br", "hr", "img", "input", "meta", "link", "area", "base", "col", "embed", "source", "track", "wbr"]

    for tag in tags {
        history.append(tag)
        if history.count > 12 {
            history.removeFirst()
        }
        if tag.hasPrefix("/") {
            let closeTag = String(tag.dropFirst())
            if stack.last == closeTag {
                stack.removeLast()
            } else {
                print("validateTagBalance: closing </\(closeTag)> does not match <\(stack.last ?? "nothing")> — recent tags: \(history)")
                return false
            }
        } else if !voidElements.contains(tag) {
            stack.append(tag)
        }
    }
    if !stack.isEmpty {
        print("validateTagBalance: unclosed at end: \(stack) — recent tags: \(history)")
    }
    return stack.isEmpty
}

/// check that all CSS class names in the HTML match the expected BEM pattern
func validateBEMClasses(_ html: String) -> [String] {
    var issues: [String] = []
    // find all class attributes using simple string scanning
    var searchRange = html.startIndex..<html.endIndex
    while let classStart = html[searchRange].firstRange(of: "class=\"") {
        let afterOpen = classStart.upperBound
        guard let classEnd = html[afterOpen...].firstIndex(of: "\"") else { break }
        let classes = html[afterOpen..<classEnd]
        for cls in classes.split(separator: " ") {
            let s = String(cls)
            // BEM classes should be lowercase with hyphens or double-hyphens/underscores
            if s.contains(" ") {
                issues.append("class contains space: '\(s)'")
            }
        }
        searchRange = classEnd..<html.endIndex
    }
    return issues
}

// MARK: - Core Component Builders
//
// the design system's retired twins each composed a few core doors. these
// builders spell those compositions once, so a smoke test names the same bytes
// every page names — and the structural assertions below run over core-rendered
// markup rather than a legacy wrapper.

/// one alert block: the sheet's `alert` panel, its tone class and the
/// `role="alert"` contract — `Div { }` with the alert classes, the door the
/// retired component named.
func alertBlock(_ tone: Tone, _ message: String, dismissible: Bool = false) -> some View {
    let toneClass: String
    switch tone {
    case .neutral: toneClass = SheetClass.alertNeutral.css
    case .primary, .secondary: toneClass = "alert--\(tone.rawValue)"
    case .info: toneClass = SheetClass.alertInfo.css
    case .success: toneClass = SheetClass.alertSuccess.css
    case .warning: toneClass = SheetClass.alertWarning.css
    case .danger: toneClass = SheetClass.alertDanger.css
    }
    let block = Div(class: ClassName(SheetClass.alert.css + " " + toneClass)) {
        Text(message)
        if dismissible {
            // the sheet's own close affordance; the dismissal route is the
            // page's business, and this block renders one statically.
            Button("×", class: ClassName("alert__close"), type: .button)
        }
    }
    return block.role(.alert)
}

/// one modal card: the sheet's `modal-overlay`/`modal` pair over the headless
/// `Dialog`, the header with its titled heading and close affordance, and the
/// body. the heading carries the `Dialog.Title` the content closure hands out,
/// so the card's `aria-labelledby` and the heading name one identity.
func modalCard(_ title: String, @ViewBuilder body: () -> some View) -> some View {
    Dialog(
        overlayClass: ClassName(SheetClass.modalOverlay.css),
        cardClass: ClassName(SheetClass.modal.css)
    ) { heading in
        Div(class: ClassName(SheetClass.modalHeader.css)) {
            Element(.h2, [.class(ClassName(SheetClass.modalTitle.css)), .id(heading)]) {
                Text(title)
            }
            Button("Close", class: ClassName(SheetClass.modalClose.css), type: .button)
        }
        Div(class: ClassName(SheetClass.modalBody.css)) {
            body()
        }
    }
}

/// the markup a view renders and the host layer its walk compiles: a folded
/// style is two halves — the class token on the element and the rule in the
/// sheet — and a smoke pass pins both.
func foldedPage(_ view: some View) -> (html: String, sheet: String) {
    let node = view.viewNode
    let document = WebUIDocument(body: node, title: "fold", includeRuntime: false, stylesheetURL: nil)
    return (node.markup.html, document.harvestedManifest.compiledStyles.css)
}

// MARK: - 1. Structural Integrity Tests

@Suite("Structural Integrity")
struct StructuralTests {

    @Test("simple text has no tags")
    func simpleText() {
        let html = Text("Hello").markup.html
        #expect(html == "Hello")
        #expect(validateTagBalance(html))
    }

    @Test("div with children has balanced tags")
    func divBalanced() {
        let html = Div(class: "test") {
            Text("A")
            Text("B")
        }.markup.html
        #expect(validateTagBalance(html))
        #expect(html.hasPrefix("<div"))
        #expect(html.hasSuffix("</div>"))
    }

    @Test("nested divs are properly balanced")
    func nestedDivs() {
        let html = Div(class: "outer") {
            Div(class: "inner") {
                Text("Deep")
            }
        }.markup.html
        #expect(validateTagBalance(html))
        // verify nesting order
        let outerOpen = html.range(of: "<div class=\"outer\">")!
        let innerOpen = html.range(of: "<div class=\"inner\">")!
        let innerClose = html.range(of: "</div>")!
        let outerClose = html.range(of: "</div>", options: .backwards)!
        #expect(outerOpen.lowerBound < innerOpen.lowerBound)
        #expect(innerOpen.lowerBound < innerClose.lowerBound)
        #expect(innerClose.lowerBound < outerClose.lowerBound)
    }

    @Test("complex view tree is balanced")
    func complexTree() {
        let html = Div(class: "page") {
            Header(class: "header") {
                Navigation(class: "nav") {
                    Link("Home", href: "/")
                    Link("About", href: "/about")
                }
            }
            Main(class: "content") {
                Section(id: "hero") {
                    Heading("Welcome", level: .h1)
                    Paragraph("This is a test.")
                }
                WebUICard(elevation: .elevated) {
                    WebUITable<String>(
                        headers: ["Col A", "Col B"],
                        rows: [[Text("1"), Text("2")], [Text("3"), Text("4")]]
                    )
                }
            }
            Footer(class: "footer") {
                Text("© 2026")
            }
        }.markup.html
        #expect(validateTagBalance(html))
    }

    @Test("button is self-contained")
    func buttonBalanced() {
        let html = Button("Click").buttonStyle(.primary).markup.html
        #expect(validateTagBalance(html))
        #expect(html.hasPrefix("<button"))
        #expect(html.hasSuffix("</button>"))
    }

    @Test("void elements are not closed")
    func voidElements() {
        let html = Input(id: "test", placeholder: "Enter").markup.html
        #expect(html.hasSuffix(">"))
        #expect(!html.hasSuffix("/>"))
        #expect(!html.contains("</input>"))
        #expect(validateTagBalance(html))
    }

    @Test("image is self-closing")
    func imageSelfClosing() {
        let html = Image(src: "test.png", alt: "Test").markup.html
        #expect(html.hasSuffix(">"))
        #expect(!html.contains("</img>"))
    }
}

// MARK: - 2. BEM Class Name Tests

@Suite("BEM Class Correctness")
struct BEMTests {

    @Test("button uses the sheet's BEM classes")
    func buttonBEM() {
        let html = Button("Submit").buttonStyle(.primary).controlSize(.lg).markup.html
        #expect(html.contains("class=\"button button--primary button--lg\""))
        #expect(validateBEMClasses(html).isEmpty)
    }

    @Test("every button style contributes its own appearance class")
    func buttonAllVariants() {
        let variants: [(className: String, html: String)] = [
            ("button--primary", Button("Test").buttonStyle(.primary).markup.html),
            ("button--secondary", Button("Test").buttonStyle(.secondary).markup.html),
            ("button--outline", Button("Test").buttonStyle(.outline).markup.html),
            ("button--ghost", Button("Test").buttonStyle(.ghost).markup.html),
            ("button--danger", Button("Test").buttonStyle(.danger).markup.html),
            ("button--success", Button("Test").buttonStyle(.success).markup.html),
            ("button--warning", Button("Test").buttonStyle(.warning).markup.html),
        ]
        for variant in variants {
            #expect(variant.html.contains(variant.className), "missing \(variant.className) in: \(variant.html)")
        }
    }

    @Test("WebUICard uses correct BEM classes")
    func cardBEM() {
        let html = WebUICard(elevation: .elevated) { Text("Content") }.markup.html
        #expect(html.contains("class=\"card card--elevated\""))
    }

    @Test("WebUIBadge uses correct BEM classes")
    func badgeBEM() {
        let html = WebUIBadge("New", tone: .success, size: .sm).markup.html
        #expect(html.contains("class=\"badge badge--success badge--sm\""))
    }

    @Test("alert block uses the sheet's BEM classes")
    func alertBEM() {
        let html = alertBlock(.warning, "Warning!").markup.html
        #expect(html.contains("class=\"alert alert--warning\""))
        #expect(html.contains("role=\"alert\""))
    }

    @Test("TabView uses the sheet's BEM classes")
    func tabsBEM() {
        let html = TabView(tabs: [TabView<String>.Tab(id: "a", label: "A"), TabView<String>.Tab(id: "b", label: "B")], activeTab: "a").markup.html
        #expect(html.contains("class=\"tabs\""))
        #expect(html.contains("class=\"tabs__tab tabs__tab--active\""))
        #expect(html.contains("aria-selected=\"true\""))
        #expect(html.contains("aria-selected=\"false\""))
    }

    @Test("WebUIAvatar uses correct BEM classes")
    func avatarBEM() {
        let html = WebUIAvatar(initials: "TS", size: .xl).markup.html
        #expect(html.contains("class=\"avatar avatar--xl\""))
        #expect(html.contains("class=\"avatar__initials\""))
    }

    @Test("ProgressView uses the sheet's BEM classes")
    func progressBEM() {
        let html = ProgressView(value: 0.75, tone: .success, showLabel: true).markup.html
        #expect(html.contains("class=\"progress progress--success progress--md\""))
        #expect(html.contains("class=\"progress__bar\""))
        #expect(html.contains("class=\"progress__label\""))
        #expect(html.contains("style=\"width: 75%\""))
        #expect(html.contains("role=\"progressbar\""))
    }

    @Test("WebUISkeleton uses correct BEM classes")
    func skeletonBEM() {
        let html = WebUISkeleton(shape: .card).markup.html
        #expect(html.contains("class=\"skeleton skeleton--card\""))
        #expect(html.contains("aria-hidden=\"true\""))
    }

    @Test("WebUIToast uses correct BEM classes")
    func toastBEM() {
        let html = WebUIToast(tone: .success, message: "Saved!").markup.html
        #expect(html.contains("class=\"toast toast--success\""))
        #expect(html.contains("class=\"toast__message\""))
        #expect(html.contains("class=\"toast__close\""))
        #expect(html.contains("role=\"alert\""))
    }

    @Test("dialog card uses the sheet's BEM classes")
    func modalBEM() {
        let html = modalCard("Dialog") { Text("Content") }.markup.html
        #expect(html.contains("class=\"modal-overlay\""))
        #expect(html.contains("class=\"modal\""))
        #expect(html.contains("class=\"modal__header\""))
        #expect(html.contains("class=\"modal__title\""))
        #expect(html.contains("class=\"modal__body\""))
        #expect(html.contains("class=\"modal__close\""))
        #expect(html.contains("role=\"dialog\""))
        #expect(html.contains("aria-modal=\"true\""))
    }

    @Test("WebUITable uses correct BEM classes")
    func tableBEM() {
        let html = WebUITable<String>(headers: ["A"], rows: [[Text("1")]], striped: true, hoverable: false, compact: true).markup.html
        #expect(html.contains("class=\"table table--striped table--compact\""))
        #expect(!html.contains("table--hoverable"))
    }

    @Test("WebUITable wrapped emits the table-wrap container")
    func tableWrapped() {
        let html = WebUITable<String>(headers: ["A"], rows: [[Text("1")]], wrapped: true).markup.html
        #expect(html.hasPrefix("<div class=\"table-wrap\"><table class=\"table table--striped table--hoverable\">"))
        #expect(html.hasSuffix("</table></div>"))
    }

    @Test("WebUITable responsive emits class and per-cell data-label")
    func tableResponsive() {
        let html = WebUITable<String>(headers: ["Name", "Age"], rows: [[Text("Alice"), Text("30")]], responsive: true).markup.html
        #expect(html.contains("table--responsive"))
        #expect(html.contains("<td data-label=\"Name\">Alice</td>"))
        #expect(html.contains("<td data-label=\"Age\">30</td>"))
    }

    @Test("WebUITable footer renders tfoot")
    func tableFooter() {
        let html = WebUITable<String>(
            headers: ["Item", "Qty"],
            rows: [[Text("Widget"), Text("2")]],
            footer: [Text("Total"), Text("2")]
        ).markup.html
        #expect(html.contains("<tfoot><tr><td>Total</td><td>2</td></tr></tfoot>"))
    }

    @Test("WebUITable alignment classes land on th and td")
    func tableAlignments() {
        let html = WebUITable<String>(
            headers: ["Name", "Status", "Qty"],
            rows: [[Text("A"), Text("ok"), Text("3")]],
            alignments: [.leading, .center, .trailing]
        ).markup.html
        #expect(html.contains("<th>Name</th>"))
        #expect(html.contains("<th class=\"align-center\">Status</th>"))
        #expect(html.contains("<th class=\"num\">Qty</th>"))
        #expect(html.contains("<td>A</td>"))
        #expect(html.contains("<td class=\"align-center\">ok</td>"))
        #expect(html.contains("<td class=\"num\">3</td>"))
    }

    @Test("WebUITable emptyState renders in-table empty row with colspan")
    func tableEmptyState() {
        let html = WebUITable<String>(
            headers: ["Name", "Age", "City"],
            rows: [],
            emptyState: WebUITable<String>.EmptyState(icon: .inbox, title: "No people", message: "Try a different filter.")
        ).markup.html
        #expect(html.contains("<td colspan=\"3\" class=\"table__empty\">"))
        #expect(html.contains("class=\"table__empty-icon fill-slot\">"))
        #expect(html.contains("<svg"))
        #expect(!html.contains("📭"))
        #expect(html.contains("<div class=\"table__empty-title\">No people</div>"))
        #expect(html.contains("<div class=\"table__empty-message\">Try a different filter.</div>"))
    }

    @Test("WebUITable emptyState content is escaped")
    func tableEmptyStateEscaped() {
        let html = WebUITable<String>(
            headers: ["A"],
            rows: [],
            emptyState: WebUITable<String>.EmptyState(icon: .search, title: "<b>Bold</b>", message: "<script>")
        ).markup.html
        #expect(html.contains("<div class=\"table__empty-title\">&lt;b&gt;Bold&lt;/b&gt;</div>"))
        #expect(html.contains("&lt;script&gt;"))
        #expect(!html.contains("<script>"))
    }

    @Test("WebUITable emptyState ignored when rows exist")
    func tableEmptyStateIgnoredWithRows() {
        let html = WebUITable<String>(
            headers: ["A"],
            rows: [[Text("1")]],
            emptyState: WebUITable<String>.EmptyState(title: "No data", message: "")
        ).markup.html
        #expect(!html.contains("table__empty"))
        #expect(html.contains("<td>1</td>"))
    }

    @Test("WebUITable sortable columns emit sort controls with stable ids")
    func tableSortableColumns() {
        let html = WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [[Text("A"), Text("1")], [Text("B"), Text("2")]],
            id: "staff",
            sortableColumns: [0, 1]
        ).markup.html
        #expect(html.contains("<table id=\"staff\""))
        #expect(html.contains("<span class=\"sort\" id=\"staff-sort-0\" role=\"button\" tabindex=\"0\" data-key-activate>Name"))
        #expect(html.contains("<span class=\"sort\" id=\"staff-sort-1\" role=\"button\" tabindex=\"0\" data-key-activate>Age"))
        #expect(html.contains("sort-cell"))
        #expect(html.contains("<svg class=\"sort__arrow\""))
        // inactive columns have no aria-sort
        #expect(!html.contains("aria-sort"))
    }

    @Test("WebUITable active sort emits aria-sort and active affordance")
    func tableActiveSort() {
        let html = WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [[Text("A"), Text("1")]],
            id: "staff",
            sortableColumns: [0, 1],
            sort: (column: 0, direction: .descending)
        ).markup.html
        #expect(html.contains("<th class=\"sort-cell\" aria-sort=\"descending\">"))
        #expect(html.contains("<span class=\"sort sort--active sort--desc\" id=\"staff-sort-0\" role=\"button\" tabindex=\"0\" data-key-activate>Name"))
        // inactive sortable column ("Age"): sort affordance but no aria-sort
        #expect(html.contains("<th class=\"sort-cell\"><span class=\"sort\" id=\"staff-sort-1\" role=\"button\" tabindex=\"0\" data-key-activate>Age"))
        // exactly one aria-sort on the page (the active column only)
        let ariaCount = html.components(separatedBy: "aria-sort").count - 1
        #expect(ariaCount == 1)
    }

    @Test("WebUITable selectable rows emit select controls and selected state")
    func tableSelectableRows() {
        let html = WebUITable<String>(
            headers: ["Name"],
            rows: [[Text("A")], [Text("B")]],
            id: "staff",
            selectable: true,
            rowIds: ["a", "b"],
            selectedRows: ["b"]
        ).markup.html
        // select-all: partially selected => mixed
        #expect(html.contains("<span class=\"table__select\" id=\"staff-select-all\" role=\"checkbox\" aria-checked=\"mixed\""))
        // per-row controls (server is source of truth for state)
        #expect(html.contains("id=\"staff-select-a\""))
        #expect(html.contains("id=\"staff-select-b\""))
        // selected row styling
        #expect(html.contains("<tr class=\"tr--selected\">"))
        // select column present in header + each row (3 cells)
        let selectColCount = html.components(separatedBy: "class=\"table__select-col").count - 1
        #expect(selectColCount == 3)
    }

    @Test("WebUITable selectable all-rows-selected select-all is checked")
    func tableSelectAllChecked() {
        let html = WebUITable<String>(
            headers: ["Name"],
            rows: [[Text("A")], [Text("B")]],
            id: "staff",
            selectable: true,
            rowIds: ["a", "b"],
            selectedRows: ["a", "b"]
        ).markup.html
        #expect(html.contains("id=\"staff-select-all\" role=\"checkbox\" aria-checked=\"true\""))
    }

    @Test("WebUITable expandable rows emit detail row and expanded state")
    func tableExpandableRows() {
        let html = WebUITable<String>(
            headers: ["Name"],
            rows: [[Text("A")], [Text("B")]],
            id: "staff",
            rowIds: ["a", "b"],
            expandedRows: ["a"],
            rowDetails: ["a": Text("details for a")]
        ).markup.html
        // expand button present on every data row; only detail-bearing rows
        // carry aria-expanded, the rest are disabled
        #expect(html.contains("id=\"staff-expand-a\" aria-expanded=\"true\""))
        #expect(html.contains("id=\"staff-expand-b\" aria-disabled=\"true\""))
        // only the expanded row has a detail row
        #expect(html.contains("<tr class=\"tr--expanded\">"))
        #expect(html.contains("<tr class=\"table__detail-row\"><td colspan=\"2\"><div class=\"table__detail\">details for a</div>"))
    }

    @Test("WebUITable empty state renders with colspan = header count")
    func tableEmptyStateColspan() {
        let html = WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [],
            emptyState: WebUITable<String>.EmptyState(title: "None", message: "Try adjusting your filters")
        ).markup.html
        // no rows => no select/expand columns; colspan spans the headers
        #expect(html.contains("<td colspan=\"2\" class=\"table__empty\">"))
        #expect(html.contains("table__empty-title"))
        #expect(html.contains("table__empty-message"))
    }

    @Test("onClick(id:) emits a stable data-component-id and routes events to the handler")
    func stableIdOnClick() async {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html: String = RenderContext.$current.withValue(context) {
            Div(class: "t") {
                Text("hi")
            }
            .on(.click, id: "stable-table") { event in
                #expect(event.string("targetId") == "inner")
                return .fragments([])
            }
            .markup.html
        }
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "stable-table").value)\""))
        #expect(html.contains("data-event=\"click\""))
        // exactly one handler registered, under the stable id
        #expect(router.handlerCount == 1)
        // routing by the stable id invokes that handler
        let updates = await router.handle(
            EventData(component: ComponentID(seed: "stable-table"), event: "click", data: ["targetId": "inner"])
        )
        #expect(updates.isEmpty)
    }

    @Test("onClick(id:) is byte-stable across re-renders on the same router")
    func stableIdOnClickByteStable() {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let a: String = RenderContext.$current.withValue(context) {
            Div(class: "t") { Text("hi") }.on(.click, id: "stable-table") { _ in .fragments([]) }.markup.html
        }
        let b: String = RenderContext.$current.withValue(context) {
            Div(class: "t") { Text("hi") }.on(.click, id: "stable-table") { _ in .fragments([]) }.markup.html
        }
        #expect(a == b)
        #expect(a.contains("data-component-id=\"\(ComponentID(seed: "stable-table").value)\""))
        // contrast: the auto-incremented modifier mints a NEW id each render
        let x: String = RenderContext.$current.withValue(context) {
            Div(class: "t") { Text("hi") }.on(.click) { _ in .fragments([]) }.markup.html
        }
        let y: String = RenderContext.$current.withValue(context) {
            Div(class: "t") { Text("hi") }.on(.click) { _ in .fragments([]) }.markup.html
        }
        #expect(x != y)
        #expect(x.contains("data-component-id="))
        #expect(y.contains("data-component-id="))
    }

    @Test("WebUIEmptyState uses correct BEM classes")
    func emptyStateBEM() {
        let html = WebUIEmptyState(icon: .inbox, title: "Empty", message: "Nothing here").markup.html
        #expect(html.contains("class=\"empty-state\""))
        #expect(html.contains("class=\"empty-state__icon fill-slot\""))
        #expect(html.contains("class=\"empty-state__title\""))
        #expect(html.contains("class=\"empty-state__message\""))
        #expect(html.contains("<svg"))
        #expect(!html.contains("📭"))
    }

    @Test("WebUITooltip uses correct BEM classes")
    func tooltipBEM() {
        let html = WebUITooltip("Info", position: .right) { Text("Hover") }.markup.html
        #expect(html.contains("class=\"tooltip-container\""))
        #expect(html.contains("class=\"tooltip tooltip--right\""))
        #expect(html.contains("class=\"tooltip__arrow\""))
        #expect(html.contains("class=\"tooltip__text\""))
        #expect(html.contains("role=\"tooltip\""))
    }

    @Test("no BEM class contains spaces")
    func noSpacesInClasses() {
        let views: [any View] = [
            Button("A"),
            WebUICard(elevation: .flat) { Text("") },
            WebUIBadge("B"),
            alertBlock(.info, "M"),
            TabView(tabs: [TabView<String>.Tab(id: "a", label: "A")], activeTab: "a"),
            WebUIAvatar(initials: "X"),
            ProgressView(value: 0.5),
            WebUISkeleton(),
            WebUIToast(tone: .info, message: "M"),
            modalCard("T") { Text("") },
            WebUITable<String>(headers: ["A"], rows: [[Text("1")]]),
            WebUIEmptyState(title: "T", message: "M"),
            WebUITooltip("T") { Text("") },
            WebUIStat(label: "L", value: "1"),
            WebUIPagination(page: 2, pages: 12),
            WebUITimeline(events: [WebUITimeline.Event(time: "12:00", title: "T")]),
            WebUITree<String>(nodes: [WebUITree<String>.Node(id: "a", label: "A")]),
            WebUIBreadcrumb(items: [WebUIBreadcrumb.Item("Home", href: "/")], current: WebUIBreadcrumb.Item("Here")),
            WebUIDescriptionList([("K", "V")]),
        ]
        for view in views {
            let html = view.markup.html
            let issues = validateBEMClasses(html)
            #expect(issues.isEmpty, "BEM issues in \(type(of: view)): \(issues)")
        }
    }
}

// MARK: - 3. HTML Attribute Correctness Tests

@Suite("HTML Attribute Correctness")
struct AttributeTests {

    @Test("all attributes are properly quoted")
    func attributesQuoted() {
        let html = Input(id: "test", placeholder: "hello", type: .text, attributes: [
            ("data-value", "some value"),
            ("aria-label", "test input"),
        ]).markup.html
        // every attribute value should be in double quotes
        #expect(html.contains("id=\"test\""))
        #expect(html.contains("placeholder=\"hello\""))
        #expect(html.contains("type=\"text\""))
        #expect(html.contains("data-value=\"some value\""))
        #expect(html.contains("aria-label=\"test input\""))
    }

    @Test("boolean attributes use minimized syntax")
    func booleanAttributes() {
        let html = Button("Disabled", disabled: true).markup.html
        #expect(html.contains(" disabled"))
        // should NOT be disabled="true" or disabled="disabled"
        #expect(!html.contains("disabled="))
    }

    @Test("aria attributes are correct")
    func ariaAttributes() {
        let modal = modalCard("Test") { Text("Content") }.markup.html
        #expect(modal.contains("role=\"dialog\""))
        #expect(modal.contains("aria-modal=\"true\""))

        let progress = ProgressView(value: 0.5).markup.html
        #expect(progress.contains("role=\"progressbar\""))
        #expect(progress.contains("aria-valuenow=\"50\""))
        #expect(progress.contains("aria-valuemin=\"0\""))
        #expect(progress.contains("aria-valuemax=\"100\""))

        let alert = alertBlock(.danger, "Error").markup.html
        #expect(alert.contains("role=\"alert\""))

        let skeleton = WebUISkeleton().markup.html
        #expect(skeleton.contains("aria-hidden=\"true\""))

        let banner = WebUIBanner(message: "Loading").markup.html
        #expect(banner.contains("role=\"status\""))

        let tabs = TabView(tabs: [TabView<String>.Tab(id: "a", label: "A")], activeTab: "a").markup.html
        #expect(tabs.contains("role=\"tablist\""))
        #expect(tabs.contains("role=\"tab\""))
    }

    @Test("loading state adds aria-busy")
    func loadingAria() {
        // the wire `Button` carries no loading slot: the sheet's loading state
        // is the `button--loading` class, the `aria-busy` contract and the
        // spinner span the label sits beside.
        let html = Button(
            class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css + " button--loading"),
            type: .button
        ) {
            Element(.span, [.class(ClassName(SheetClass.buttonSpinner.css))]) { EmptyView() }
            Element(.span, [.class(ClassName(SheetClass.buttonLabel.css))]) { Text("Save") }
        }
        .aria(.busy(.yes))
        .markup.html
        #expect(html.contains("aria-busy=\"true\""))
        #expect(html.contains("button--loading"))
        #expect(html.contains("button__spinner"))
    }

    @Test("data attributes pass through")
    func dataAttributes() {
        let html = Input(id: "test", attributes: [
            ("data-custom", "value"),
            ("data-id", "123"),
        ]).markup.html
        #expect(html.contains("data-custom=\"value\""))
        #expect(html.contains("data-id=\"123\""))
    }
}

// MARK: - 4. HTML Escaping & XSS Tests

@Suite("HTML Escaping & XSS Prevention")
struct EscapingTests {

    @Test("Text escapes HTML special characters")
    func textEscapesHTML() {
        let html = Text("<script>alert('xss')</script>").markup.html
        #expect(html == "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;")
        #expect(!html.contains("<script>"))
        #expect(!html.contains("</script>"))
    }

    @Test("Text escapes ampersands")
    func textEscapesAmpersand() {
        let html = Text("A & B").markup.html
        #expect(html == "A &amp; B")
    }

    @Test("Text escapes double quotes")
    func textEscapesQuotes() {
        let html = Text("Say \"hello\"").markup.html
        #expect(html == "Say &quot;hello&quot;")
    }

    @Test("Raw does not escape")
    func rawNoEscape() {
        let html = Raw(.trusted("<strong>Bold</strong>")).markup.html
        #expect(html == "<strong>Bold</strong>")
    }

    @Test("Button label is escaped")
    func buttonLabelEscaped() {
        let html = Button("<script>alert(1)</script>").markup.html
        #expect(html.contains("&lt;script&gt;"))
        #expect(!html.contains("<script>"))
    }

    @Test("Input placeholder is escaped")
    func inputPlaceholderEscaped() {
        let html = Input(placeholder: "\" onclick=\"alert(1)").markup.html
        #expect(html.contains("&quot;"))
        // the quote is escaped, so the attribute boundary is preserved
        #expect(!html.contains("placeholder=\"\""))
    }

    @Test("Link href is escaped")
    func linkHrefEscaped() {
        let html = Link("Click", href: "\" onclick=\"alert(1)").markup.html
        #expect(html.contains("&quot;"))
        #expect(!html.contains("href=\"\""))
    }

    @Test("Image src and alt are escaped")
    func imageAttrsEscaped() {
        let html = Image(src: "\" onerror=\"alert(1)", alt: "\" onerror=\"alert(1)").markup.html
        #expect(html.contains("&quot;"))
        #expect(!html.contains("src=\"\""))
        #expect(!html.contains("alt=\"\""))
    }

    @Test("Heading text is escaped")
    func headingEscaped() {
        let html = Heading("<script>", level: .h1).markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("Paragraph text is escaped")
    func paragraphEscaped() {
        let html = Paragraph("<b>not bold</b>").markup.html
        #expect(html.contains("&lt;b&gt;"))
        #expect(!html.contains("<b>"))
    }

    @Test("a styled button's label is escaped")
    func webuiButtonLabelEscaped() {
        let html = Button("<script>").buttonStyle(.primary).markup.html
        #expect(html.contains("&lt;script&gt;"))
        #expect(!html.contains("<script>"))
    }

    @Test("alert block message is escaped")
    func webuiAlertEscaped() {
        let html = alertBlock(.info, "<script>").markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("WebUIBadge text is escaped")
    func webuiBadgeEscaped() {
        let html = WebUIBadge("<script>").markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("WebUIEmptyState title and message are escaped")
    func webuiEmptyStateEscaped() {
        let html = WebUIEmptyState(title: "<title>", message: "<message>").markup.html
        #expect(html.contains("&lt;title&gt;"))
        #expect(html.contains("&lt;message&gt;"))
    }

    @Test("WebUIToast message is escaped")
    func webuiToastEscaped() {
        let html = WebUIToast(tone: .info, message: "<script>").markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("WebUITooltip text is escaped")
    func webuiTooltipEscaped() {
        let html = WebUITooltip("<script>") { Text("Hover") }.markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("dialog card heading is escaped")
    func webuiModalEscaped() {
        let html = modalCard("<script>") { Text("") }.markup.html
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("Table cell content is escaped")
    func tableCellEscaped() {
        let html = WebUITable<String>(headers: ["<h>"], rows: [[Text("<script>")]]).markup.html
        #expect(html.contains("&lt;h&gt;"))
        #expect(html.contains("&lt;script&gt;"))
    }

    @Test("htmlEscape utility handles all five characters")
    func htmlEscapeAll() {
        #expect(htmlEscape("&") == "&amp;")
        #expect(htmlEscape("<") == "&lt;")
        #expect(htmlEscape(">") == "&gt;")
        #expect(htmlEscape("\"") == "&quot;")
        #expect(htmlEscape("'") == "&#39;")
        #expect(htmlEscape("") == "")
        #expect(htmlEscape("safe") == "safe")
        #expect(htmlEscape("a&b<c>d\"e'f") == "a&amp;b&lt;c&gt;d&quot;e&#39;f")
    }
}

// MARK: - 5. Modifier Chain Tests

@Suite("Modifier Chain Correctness")
struct ModifierChainTests {

    @Test("single modifier folds one colour class onto a span")
    func singleModifier() {
        let style = Style([.color(.danger)])
        let page = foldedPage(Text("Hello").foregroundStyle(.danger))
        #expect(page.html == "<span class=\"\(style.token.cssClass)\">Hello</span>", "got: \(page.html)")
        #expect(!page.html.contains("style="), "an inline style survived: \(page.html)")
        #expect(page.sheet.contains(".\(style.token.cssClass){color:var(--color-danger);}"), "got: \(page.sheet)")
        #expect(validateTagBalance(page.html))
    }

    @Test("two modifiers stack into two single-member rules")
    func twoModifiers() {
        let color = Style([.color(.danger)])
        let background = Style([.backgroundColor(.info)])
        let page = foldedPage(
            Div { Text("Hello") }
                .foregroundStyle(.danger)
                .background(.info)
        )
        // the fold is gone: each modifier stands as its own `w-…` class with
        // its own single-member rule, both recorded in walk order.
        #expect(
            page.html == "<div class=\"\(color.token.cssClass) \(background.token.cssClass)\">Hello</div>",
            "got: \(page.html)"
        )
        #expect(page.sheet.contains(".\(color.token.cssClass){color:var(--color-danger);}"), "got: \(page.sheet)")
        #expect(
            page.sheet.contains(".\(background.token.cssClass){background-color:var(--color-info);}"),
            "got: \(page.sheet)"
        )
        #expect(validateTagBalance(page.html))
    }

    @Test("three style modifiers stack in declaration order")
    func threeStyleModifiers() {
        let padding = Style([.padding(2)])
        let radius = Style([.cornerRadius(.md)])
        let background = Style([.backgroundColor(.backgroundSubtle)])
        let page = foldedPage(
            Div { Text("Box") }
                .padding(2)
                .cornerRadius(.md)
                .background(.backgroundSubtle)
        )
        #expect(
            page.html == "<div class=\"\(padding.token.cssClass) \(radius.token.cssClass) \(background.token.cssClass)\">Box</div>",
            "got: \(page.html)"
        )
        #expect(page.sheet.contains(".\(padding.token.cssClass){padding:var(--space-2);}"), "got: \(page.sheet)")
        #expect(page.sheet.contains(".\(radius.token.cssClass){border-radius:var(--radius-md);}"), "got: \(page.sheet)")
        #expect(
            page.sheet.contains(".\(background.token.cssClass){background-color:var(--color-bg-subtle);}"),
            "got: \(page.sheet)"
        )
        #expect(validateTagBalance(page.html))
    }

    @Test("font modifier composes size and weight in one rule")
    func fontModifier() {
        let style = Style([.fontSize(.base), .fontWeight(.bold)])
        let page = foldedPage(Text("Hello").font(.body, weight: .bold))
        #expect(page.html == "<span class=\"\(style.token.cssClass)\">Hello</span>", "got: \(page.html)")
        #expect(
            page.sheet.contains(
                ".\(style.token.cssClass){font-size:var(--font-size-base);font-weight:var(--font-weight-bold);}"
            ),
            "got: \(page.sheet)"
        )
        #expect(validateTagBalance(page.html))
    }

    @Test("padding + colour + font chain")
    func multiModifierChain() {
        let padding = Style([.padding(3)])
        let color = Style([.color(.text)])
        let font = Style([.fontSize(.sm), .fontWeight(.medium)])
        let page = foldedPage(
            Div { Text("Styled") }
                .padding(3)
                .foregroundStyle(.text)
                .font(.subheadline, weight: .medium)
        )
        #expect(
            page.html == "<div class=\"\(padding.token.cssClass) \(color.token.cssClass) \(font.token.cssClass)\">Styled</div>",
            "got: \(page.html)"
        )
        for declaration in [
            "padding:var(--space-3);",
            "color:var(--color-text);",
            "font-size:var(--font-size-sm);",
            "font-weight:var(--font-weight-medium);",
        ] {
            #expect(page.sheet.contains(declaration), "missing \(declaration) in \(page.sheet)")
        }
        #expect(validateTagBalance(page.html))
    }

    @Test("id modifier adds attribute")
    func idModifier() {
        let html = Text("Hello").id("my-id").markup.html
        #expect(html.contains("id=\"my-id\""))
    }

    @Test("class modifier adds class attribute")
    func classModifier() {
        let html = Text("Hello").class("my-class").markup.html
        #expect(html.contains("class=\"my-class\""))
    }

    @Test("showIf(true) is no-op")
    func showIfTrue() {
        let html = Text("Visible").showIf(true).markup.html
        #expect(html == "Visible")
    }

    @Test("showIf(false) adds display:none")
    func showIfFalse() {
        let html = Text("Hidden").showIf(false).markup.html
        #expect(html.contains("display: none"))
    }

    @Test("width modifier")
    func widthModifier() {
        let html = Text("Wide").width(.percent(100)).markup.html
        #expect(html.contains("width: 100%"))
    }

    @Test("border modifier")
    func borderModifier() {
        let style = Style([.border(.hairline, color: .danger)])
        let page = foldedPage(Text("Boxed").border(.danger))
        #expect(page.html == "<span class=\"\(style.token.cssClass)\">Boxed</span>", "got: \(page.html)")
        #expect(
            page.sheet.contains(".\(style.token.cssClass){border:var(--border-width) solid var(--color-danger);}"),
            "got: \(page.sheet)"
        )
    }

    @Test("cornerRadius modifier")
    func cornerRadiusModifier() {
        let style = Style([.cornerRadius(.md)])
        let page = foldedPage(Text("Rounded").cornerRadius(.md))
        #expect(page.html == "<span class=\"\(style.token.cssClass)\">Rounded</span>", "got: \(page.html)")
        #expect(
            page.sheet.contains(".\(style.token.cssClass){border-radius:var(--radius-md);}"),
            "got: \(page.sheet)"
        )
    }

    @Test("fill() emits flex-grow, min-size floors, and cross-axis stretch")
    func fillModifier() {
        let html = Text("Fill").fill().markup.html
        #expect(html.contains("flex: 1 1 0%"))
        #expect(html.contains("min-width: 0"))
        #expect(html.contains("min-height: 0"))
        #expect(html.contains("align-self: stretch"))
    }

    @Test("stretch() emits cross-axis stretch without flex-grow")
    func stretchModifier() {
        let html = Text("Stretch").width(.px(220)).stretch().markup.html
        #expect(html.contains("align-self: stretch"))
        #expect(html.contains("min-width: 0"))
        #expect(!html.contains("flex: 1"))
        #expect(html.contains("width: 220px"))
    }

    @Test("a typed declaration emits its property and token value")
    func styleModifier() {
        let style = Style([.borderBottom(.hairline, color: .border)])
        let page = foldedPage(Text("Rule").styled(style))
        #expect(page.html == "<span class=\"\(style.token.cssClass)\">Rule</span>", "got: \(page.html)")
        #expect(
            page.sheet.contains(
                ".\(style.token.cssClass){border-bottom:var(--border-width) solid var(--color-border);}"
            ),
            "got: \(page.sheet)"
        )
    }
}

// MARK: - 6. Layout Structural Tests

@Suite("Layout Structure")
struct LayoutTests {

    @Test("VStack produces correct flexbox HTML")
    func vstackStructure() {
        let html = VStack(alignment: .center, spacing: 3) {
            Text("A")
            Text("B")
        }.markup.html
        // the gap is a typed rule now: the element names the step's token and
        // carries no inline `style=`.
        #expect(html.contains("<div class=\"vstack align-center \(Style([.gap(3)]).token.cssClass)\">"))
        #expect(html.contains("A"))
        #expect(html.contains("B"))
        #expect(html.hasSuffix("</div>"))
        #expect(validateTagBalance(html))
    }

    @Test("HStack produces correct flexbox HTML")
    func hstackStructure() {
        let html = HStack(alignment: .top, spacing: 2) {
            Text("Left")
            Spacer()
            Text("Right")
        }.markup.html
        #expect(html.contains("<div class=\"hstack align-flex-start \(Style([.gap(2)]).token.cssClass)\">"))
        #expect(html.contains("class=\"spacer\""))
        #expect(validateTagBalance(html))
    }

    @Test("ZStack produces CSS grid overlay")
    func zstackStructure() {
        let html = ZStack(alignment: .center, verticalAlignment: .center) {
            Text("Back")
            Text("Front")
        }.markup.html
        #expect(html.contains("style=\"display:grid;"))
        #expect(html.contains("place-items:center center"))
        #expect(validateTagBalance(html))
    }

    @Test("ScrollView wraps children")
    func scrollViewStructure() {
        let html = ScrollView {
            Text("Content")
        }.markup.html
        #expect(html.contains("<div class=\"scrollview\">"))
        #expect(html.hasSuffix("</div>"))
        #expect(validateTagBalance(html))
    }

    @Test("Grid produces CSS grid HTML")
    func gridStructure() {
        let html = Grid(columns: .custom("200px 1fr"), spacing: 16) {
            Text("Sidebar")
            Text("Main")
        }.markup.html
        #expect(html.contains("grid-template-columns:200px 1fr"))
        #expect(html.contains("gap:16px"))
        #expect(validateTagBalance(html))
    }

    @Test("semantic HTML5 elements render correctly")
    func semanticElements() {
        let html = Section(id: "main") {
            Header(class: "page-header") {
                Navigation(class: "nav") {
                    Text("Nav")
                }
            }
            Main(class: "content") {
                Aside(class: "sidebar") {
                    Text("Side")
                }
            }
            Footer(class: "page-footer") {
                Text("Footer")
            }
        }.markup.html
        #expect(html.contains("<section"))
        #expect(html.contains("<header"))
        #expect(html.contains("<nav"))
        #expect(html.contains("<main"))
        #expect(html.contains("<aside"))
        #expect(html.contains("<footer"))
        #expect(validateTagBalance(html))
    }

    @Test("list elements render correctly")
    func listElements() {
        let html = UnorderedList(class: "items") {
            Text("A")
            Text("B")
            Text("C")
        }.markup.html
        #expect(html.contains("<ul class=\"items\">"))
        #expect(html.contains("<li>A</li>"))
        #expect(html.contains("<li>B</li>"))
        #expect(html.contains("<li>C</li>"))
        #expect(html.hasSuffix("</ul>"))
        #expect(validateTagBalance(html))
    }

    @Test("ordered list renders correctly")
    func orderedList() {
        let html = OrderedList {
            Text("First")
            Text("Second")
        }.markup.html
        #expect(html.hasPrefix("<ol>"))
        #expect(html.hasSuffix("</ol>"))
        #expect(validateTagBalance(html))
    }
}

// MARK: - 7. Document Assembly Tests

@Suite("Document Assembly")
struct DocumentTests {

    @Test("HTMLDocument produces valid document structure")
    func validDocumentStructure() {
        let doc = HTMLDocument(
            title: "Test",
            body: { Paragraph("Hello") },
            styles: CSSStylesheet([CSSRule("p", [.custom(.custom("color"), .authored("red"))])]),
            scripts: "console.log('test');"
        )
        let html = doc.markup.html
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<html lang=\"en\">"))
        #expect(html.contains("<head>"))
        #expect(html.contains("<title>Test</title>"))
        #expect(html.contains("<meta charset=\"UTF-8\">"))
        #expect(html.contains("<meta name=\"viewport\""))
        #expect(html.contains("<style>"))
        #expect(html.contains("color: red;"))
        #expect(html.contains("</style>"))
        #expect(html.contains("<meta name=\"webui-config\""))
        #expect(html.contains("<script src=\"/ui/webui-engine.js\">"))
        #expect(!html.contains("console.log('test');"))
        #expect(html.contains("<body>"))
        #expect(html.contains("<p>Hello</p>"))
        #expect(html.contains("</body>"))
        #expect(html.contains("</html>"))
        #expect(validateTagBalance(html))
    }

    @Test("HTMLDocument dev mode excludes inline CSS/JS")
    func devModeStructure() {
        let doc = HTMLDocument(
            title: "Dev",
            body: { Paragraph("Dev") },
            styles: CSSStylesheet([CSSRule("p", [.custom(.custom("color"), .authored("red"))])]),
            scripts: "console.log('dev');",
            devMode: true
        )
        let html = doc.markup.html
        #expect(html.contains("<link rel=\"stylesheet\" href=\"/ui/styles.css\">"))
        #expect(html.contains("<script src=\"/ui/webui-engine.js\">"))
        #expect(!html.contains("<style>"))
        #expect(!html.contains("color: red;"))
        #expect(validateTagBalance(html))
    }

    @Test("HTMLDocument with custom head content")
    func customHead() {
        let doc = HTMLDocument(
            title: "Custom",
            body: { EmptyView() },
            head: "<meta name=\"theme-color\" content=\"#10b89f\">"
        )
        let html = doc.markup.html
        #expect(html.contains("<meta name=\"theme-color\" content=\"#10b89f\">"))
        #expect(validateTagBalance(html))
    }

    @Test("HTMLDocument with body attributes")
    func bodyAttributes() {
        let doc = HTMLDocument(
            title: "Styled",
            body: { EmptyView() },
            bodyAttributes: "class=\"dark\" data-theme=\"dark\""
        )
        let html = doc.markup.html
        #expect(html.contains("<body class=\"dark\" data-theme=\"dark\">"))
    }

    @Test("HTMLDocument title is escaped")
    func documentTitleEscaped() {
        let doc = HTMLDocument(title: "<script>", body: { EmptyView() })
        let html = doc.markup.html
        #expect(html.contains("<title>&lt;script&gt;</title>"))
    }

    @Test("HTMLDocument with empty styles and scripts")
    func emptyStylesAndScripts() {
        let doc = HTMLDocument(title: "Minimal", body: { Paragraph("Hi") }, includeRuntime: false)
        let html = doc.markup.html
        #expect(!html.contains("<style>"))
        #expect(!html.contains("<script"))
        #expect(!html.contains("webui-config"))
        #expect(!html.contains("webui-engine"))
        #expect(validateTagBalance(html))
    }

    @Test("HTMLDocument includes JS runtime by default")
    func includesRuntimeByDefault() {
        let doc = HTMLDocument(title: "Runtime", body: { Paragraph("Test") })
        let html = doc.markup.html
        #expect(html.contains("<meta name=\"webui-config\""))
        #expect(!html.contains("WebUIRuntime"))
        #expect(validateTagBalance(html))
    }
}

// MARK: - 8. CSS System Tests

@Suite("CSS System")
struct CSSSystemTests {

    @Test("CSSStylesheet renders multiple rules")
    func stylesheetMultipleRules() {
        let sheet = CSSStylesheet([
            CSSRule("body", [.margin(.zero), .padding(.zero)]),
            CSSRule("p", [.custom(.custom("color"), .authored("#333"))]),
        ])
        let css = sheet.markup.html
        #expect(css.contains("body {"))
        #expect(css.contains("margin: 0;"))
        #expect(css.contains("padding: 0;"))
        #expect(css.contains("p {"))
        #expect(css.contains("color: #333;"))
    }

    @Test("CSSMediaQuery wraps rules")
    func mediaQueryWraps() {
        let mq = CSSMediaQuery("prefers-color-scheme: dark", rules: [
            CSSRule(":root", [.custom(.custom("--bg"), .authored("#000"))]),
            CSSRule("body", [.custom(.custom("color"), .authored("#fff"))]),
        ])
        let css = mq.markup.html
        #expect(css.contains("@media (prefers-color-scheme: dark) {"))
        #expect(css.contains("--bg: #000;"))
        #expect(css.contains("color: #fff;"))
    }

    @Test("CSSKeyframes renders animation")
    func keyframesRenders() {
        let kf = CSSKeyframes("slideIn", [
            ("from", [.custom(.custom("transform"), .authored("translateX(-100%)")), .opacity(0)]),
            ("to", [.custom(.custom("transform"), .authored("translateX(0)")), .opacity(1)]),
        ])
        let css = kf.markup.html
        #expect(css.contains("@keyframes slideIn {"))
        #expect(css.contains("from {"))
        #expect(css.contains("transform: translateX(-100%);"))
        #expect(css.contains("to {"))
        #expect(css.contains("transform: translateX(0);"))
    }

    @Test("CSSFontFace renders")
    func fontFaceRenders() {
        let ff = CSSFontFace([
            .custom(.custom("font-family"), .authored("\"Custom Font\"")),
            .custom(.custom("src"), .authored("url('/fonts/custom.woff2')")),
        ])
        let css = ff.markup.html
        #expect(css.contains("@font-face {"))
        #expect(css.contains("font-family: \"Custom Font\";"))
        #expect(css.contains("src: url('/fonts/custom.woff2');"))
    }
}

// MARK: - 9. Design Token Tests

@Suite("Design Token Integrity")
struct TokenTests {

    @Test("all token categories are present in shipped css")
    func allTokenCategories() {
        let css = WebUIAssets.css
        // neutral palette
        #expect(css.contains("--color-neutral-50"))
        #expect(css.contains("--color-neutral-950"))
        // primary palette
        #expect(css.contains("--color-primary-50"))
        #expect(css.contains("--color-primary-950"))
        // semantic colors
        #expect(css.contains("--color-success"))
        #expect(css.contains("--color-warning"))
        #expect(css.contains("--color-danger"))
        #expect(css.contains("--color-info"))
        // surface
        #expect(css.contains("--color-bg"))
        #expect(css.contains("--color-text"))
        #expect(css.contains("--color-border"))
        // typography
        #expect(css.contains("--font-sans"))
        #expect(css.contains("--font-mono"))
        #expect(css.contains("--font-size-base"))
        #expect(css.contains("--font-weight-bold"))
        // spacing
        #expect(css.contains("--space-0"))
        #expect(css.contains("--space-24"))
        // borders
        #expect(css.contains("--radius-sm"))
        #expect(css.contains("--radius-full"))
        // shadows
        #expect(css.contains("--shadow-sm"))
        #expect(css.contains("--shadow-xl"))
        // motion
        #expect(css.contains("--transition-fast"))
        #expect(css.contains("--ease-out"))
        // z-index
        #expect(css.contains("--z-base"))
        #expect(css.contains("--z-modal"))
        #expect(css.contains("--z-toast"))
    }

    @Test("dark mode rules are present in shipped css (runtime theme contract)")
    func darkModePresent() {
        let css = WebUIAssets.css
        let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
        let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? ""
        #expect(css.contains(":root[data-theme=\"dark\"]"))
        #expect(cssTokenValue("color-bg", in: dark) == "#060910")
        #expect(cssTokenValue("color-text", in: dark) == "#e7ecf5")
    }

    @Test("dark mode swaps all surface colors")
    func darkModeSurfaceSwap() {
        let css = WebUIAssets.css
        let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
        let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
        #expect(cssTokenValue("color-bg", in: css) == "#f4f6f8")
        #expect(cssTokenValue("color-bg", in: dark) == "#060910")
    }

    @Test("token values are real nexus colors, not empty")
    func tokenValues() {
        let css = WebUIAssets.css
        #expect(css.contains("#6366f1"))
        #expect(css.contains("#10b981"))
        #expect(css.contains("#060910"))
    }
}

// MARK: - 10. Edge Case Tests

@Suite("Edge Cases")
struct EdgeCaseTests {

    @Test("EmptyView renders nothing")
    func emptyView() {
        #expect(EmptyView().markup.html == "")
    }

    @Test("an empty @ElementBuilder block renders nothing")
    func emptyElementBlockRendersNothing() {
        // the block's product is a tuple with no members: no array, no boxes.
        let html = Div { }.markup.html
        #expect(html == "<div></div>")
    }

    @Test("conditional view with false branch")
    func conditionalFalse() {
        let html = Div {
            if false {
                Text("Hidden")
            }
        }.markup.html
        #expect(html == "<div></div>")
        #expect(validateTagBalance(html))
    }

    @Test("conditional view with true branch")
    func conditionalTrue() {
        let html = Div {
            if true {
                Text("Visible")
            }
        }.markup.html
        #expect(html == "<div>Visible</div>")
    }

    @Test("if-else branches")
    func ifElse() {
        let condition = false
        let html = Div {
            if condition {
                Text("A")
            } else {
                Text("B")
            }
        }.markup.html
        #expect(html == "<div>B</div>")
    }

    @Test("for loop over views")
    func forLoop() {
        let items = ["A", "B", "C"]
        let html = Div {
            for item in items {
                Text(item)
            }
        }.markup.html
        #expect(html == "<div>ABC</div>")
    }

    @Test("Spacer with zero minSize")
    func spacerZero() {
        let html = Spacer().markup.html
        #expect(html.contains("flex:1"))
        #expect(html.contains("min-width:0px"))
    }

    @Test("a full-width button names the sheet's own class")
    func buttonFullWidth() {
        // the sheet declares `button--full` (width: 100%); the typed button
        // carries it through the class door, the same spelling the showcase
        // page uses for its full-width demo.
        let html = Button(
            "Full",
            class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css + " button--full"),
            type: .button
        ).markup.html
        #expect(html.contains("button--full"))
    }

    @Test("ProgressView clamps value to [0, 1]")
    func progressClamping() {
        let over = ProgressView(value: 1.5).markup.html
        #expect(over.contains("width: 100%"))
        let under = ProgressView(value: -0.5).markup.html
        #expect(under.contains("width: 0%"))
    }

    @Test("Heading level renders correct HTML tag")
    func headingLevelRendersCorrectTag() {
        let h1 = Heading("Title", level: .h1).markup.html
        #expect(h1.hasPrefix("<h1"))
        let h6 = Heading("Subtitle", level: .h6).markup.html
        #expect(h6.hasPrefix("<h6"))
    }

    @Test("Skeleton count is at least 1")
    func skeletonMinCount() {
        let html = WebUISkeleton(count: 0).markup.html
        // count occurrences of the full class attribute
        let count = html.components(separatedBy: "skeleton--text").count - 1
        #expect(count == 1)
    }

    @Test("Select renders options")
    func selectRenders() {
        let html = Select(
            id: "color",
            options: [SelectOption(value: "r", label: "Red"), SelectOption(value: "g", label: "Green"), SelectOption(value: "b", label: "Blue")],
            selected: "g"
        ).markup.html
        #expect(html.contains("<select id=\"color\">"))
        #expect(html.contains("<option value=\"r\">Red</option>"))
        #expect(html.contains("<option value=\"g\" selected>Green</option>"))
        #expect(html.contains("<option value=\"b\">Blue</option>"))
        #expect(html.hasSuffix("</select>"))
        #expect(validateTagBalance(html))
    }

    @Test("TextArea renders correctly")
    func textAreaRenders() {
        let html = TextArea(id: "bio", placeholder: "Tell us...", rows: 5).markup.html
        #expect(html.contains("<textarea id=\"bio\" rows=\"5\" placeholder=\"Tell us...\">"))
        #expect(html.hasSuffix("</textarea>"))
        #expect(validateTagBalance(html))
    }

    @Test("Label renders with for attribute")
    func labelRenders() {
        let html = Label("Name", for: FieldID(String("name-input"))).markup.html
        #expect(html == "<label for=\"name-input\">Name</label>")
    }
}

// MARK: - 11. Integration Smoke Tests

@Suite("Integration Smoke Tests")
struct IntegrationTests {

    @Test("complete page renders without structural errors")
    func completePage() {
        let body = Div(class: "app") {
            Header(class: "app-header") {
                Navigation(class: "app-nav") {
                    Link("Home", href: "/")
                    Link("Dashboard", href: "/dashboard")
                }
                Button("Profile").buttonStyle(.ghost).controlSize(.sm)
            }
            Main(class: "app-main") {
                Section(id: "welcome") {
                    Heading("Welcome back!", level: .h1)
                    Paragraph("Here's your overview for today.")
                }
                Grid(columns: .fraction(2), spacing: 20) {
                    WebUICard(elevation: .elevated) {
                        Heading("Stats", level: .h2)
                        ProgressView(value: 0.8, tone: .success, showLabel: true)
                        WebUIBadge("+12%", tone: .success)
                    }
                    WebUICard(elevation: .outlined) {
                        Heading("Recent Activity", level: .h2)
                        WebUITable<String>(
                            headers: ["Item", "Status"],
                            rows: [
                                [Text("Task 1"), Text("Done")],
                                [Text("Task 2"), Text("In Progress")],
                                [Text("Task 3"), Text("Pending")],
                            ],
                            compact: true
                        )
                    }
                }
                alertBlock(.info, "Your subscription renews in 7 days.", dismissible: true)
            }
            Footer(class: "app-footer") {
                Text("© 2026 WebUI UI")
            }
        }.markup.html

        #expect(validateTagBalance(body), "Page HTML has unbalanced tags")
        #expect(validateBEMClasses(body).isEmpty, "Page HTML has BEM class issues")

        // Verify key structural elements
        #expect(body.contains("<header"))
        #expect(body.contains("<nav"))
        #expect(body.contains("<main"))
        #expect(body.contains("<section"))
        #expect(body.contains("<footer"))

        // Verify components render
        #expect(body.contains("button--ghost"))
        #expect(body.contains("button--sm"))
        #expect(body.contains("card--elevated"))
        #expect(body.contains("card--outlined"))
        #expect(body.contains("badge--success"))
        #expect(body.contains("progress--success"))
        #expect(body.contains("table--compact"))
        #expect(body.contains("alert--info"))

        // Verify content
        #expect(body.contains("Welcome back!"))
        #expect(body.contains("Task 1"))
        #expect(body.contains("Done"))
        #expect(body.contains("Your subscription renews"))
    }

    @Test("full HTMLDocument with WebUI theme renders valid HTML")
    func fullDocumentWithTheme() {
        let body = Div(class: "app") {
            Button("Get Started").buttonStyle(.primary).controlSize(.lg)
            WebUICard(elevation: .elevated) {
                alertBlock(.success, "Everything is working!")
            }
        }

        let doc = HTMLDocument(
            title: "WebUI Smoke Test",
            body: { body },
            styles: CSSStylesheet([CSSRule(":root", [.custom(.custom("--color-primary-500"), .authored("#6366f1"))])]),
            scripts: "console.log('smoke test');",
            head: "<meta name=\"description\" content=\"Smoke test\">"
        )

        let html = doc.markup.html
        #expect(validateTagBalance(html), "Full document has unbalanced tags")
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<title>WebUI Smoke Test</title>"))
        #expect(html.contains("--color-primary-500"))
        #expect(html.contains("class=\"button button--primary button--lg\""))
        #expect(html.contains("class=\"card card--elevated\""))
        #expect(html.contains("class=\"alert alert--success\""))
        #expect(html.contains("<meta name=\"webui-config\""))
        #expect(html.contains("<meta name=\"description\""))
    }

    @Test("all design-system components can be rendered in a single document")
    func allComponentsTogether() {
        let html = Div(class: "all-components") {
            Button("Button")
            TextField("Input")
            WebUICard { Text("Card") }
            WebUIBadge("Badge")
            alertBlock(.info, "Alert")
            TabView(tabs: [TabView<String>.Tab(id: "a", label: "Tab A")], activeTab: "a")
            WebUIAvatar(initials: "TS")
            ProgressView(value: 0.5)
            WebUISkeleton()
            WebUIToast(tone: .info, message: "Toast")
            modalCard("Modal") { Text("Content") }
            WebUITable<String>(headers: ["H"], rows: [[Text("R")]])
            WebUIEmptyState(title: "Empty", message: "State")
            WebUITooltip("Tooltip") { Text("Hover") }
            WebUIStat(label: "Revenue", value: "$12k", trend: "+4.2%", trendDirection: .up, compare: "vs last week", spark: [1, 3, 2, 5, 4, 6])
            WebUIPagination(page: 5, pages: 12, id: "pg", rowsPerPage: 25)
            WebUITimeline(events: [
                WebUITimeline.Event(time: "12:00", title: "Shipped", status: .completed),
                WebUITimeline.Event(time: "12:30", title: "Deploying", desc: "canary 10%", status: .current),
                WebUITimeline.Event(time: "13:00", title: "Queued", status: .pending),
            ])
            WebUITree<String>(nodes: [
                WebUITree<String>.Node(id: "src", label: "src", icon: .folder, children: [
                    WebUITree<String>.Node(id: "main", label: "main.swift", icon: .fileText),
                    WebUITree<String>.Node(id: "ui", label: "ui", icon: .folder, children: [
                        WebUITree<String>.Node(id: "view", label: "view.swift", icon: .fileText),
                    ]),
                ]),
            ], id: "tree", expanded: ["src", "ui"], selected: "main")
            WebUIBreadcrumb(items: [
                WebUIBreadcrumb.Item("Home", href: "/"),
                WebUIBreadcrumb.Item("Projects", href: "/projects"),
                WebUIBreadcrumb.Item("Design", href: "/design"),
                WebUIBreadcrumb.Item("Components", href: "/components"),
                WebUIBreadcrumb.Item("Tables", href: "/tables"),
            ], current: WebUIBreadcrumb.Item("Interactive"))
            WebUIDescriptionList([("Status", "Active"), ("Region", "us-east-1"), ("Uptime", "99.98%")])
        }.markup.html

        #expect(validateTagBalance(html), "All components together has unbalanced tags")
        let issues = validateBEMClasses(html)
        #expect(issues.isEmpty, "BEM issues: \(issues)")
    }
}

// MARK: - 9. Companion Primitive Tests

@Suite("Companion Primitives (Stat, Pagination, Timeline, Tree, Breadcrumb, DescriptionList)")
struct CompanionPrimitiveTests {

    @Test("WebUIStat renders label, value, trend with arrow and sparkline")
    func statFull() {
        let html = WebUIStat(
            label: "Requests",
            value: "12.4M",
            size: .lg,
            trend: "+8.1%",
            trendDirection: .up,
            compare: "vs last week",
            spark: [3, 5, 4, 8, 7, 10, 12]
        ).markup.html
        #expect(html.contains("class=\"stat stat--lg\""))
        #expect(html.contains("<span class=\"stat__label\">Requests</span>"))
        #expect(html.contains("<span class=\"stat__value\">12.4M</span>"))
        #expect(html.contains("stat__trend--up"))
        #expect(html.contains("<svg class=\"stat__trend-arrow\""))
        #expect(html.contains("<span class=\"stat__compare\">vs last week</span>"))
        #expect(html.contains("stat__spark-line"))
        #expect(html.contains("stat__spark-area"))
        // down trend emits the downward arrow path
        let down = WebUIStat(label: "Errors", value: "0.2%", trend: "-1.3%", trendDirection: .down).markup.html
        #expect(down.contains("stat__trend--down"))
        #expect(validateTagBalance(html))
        #expect(validateTagBalance(down))
    }

    @Test("WebUIStat minimal (no trend/spark) renders just label+value")
    func statMinimal() {
        let html = WebUIStat(label: "Uptime", value: "99.99%").markup.html
        #expect(html.contains("class=\"stat\""))
        #expect(html.contains("<span class=\"stat__label\">Uptime</span>"))
        #expect(html.contains("<span class=\"stat__value\">99.99%</span>"))
        #expect(html.range(of: "stat__trend") == nil)
        #expect(html.range(of: "stat__spark") == nil)
        #expect(validateTagBalance(html))
    }

    @Test("WebUIPagination windowing with prev/next disabled at bounds")
    func paginationWindowing() {
        // page 1 => prev disabled
        let p1 = WebUIPagination(page: 1, pages: 12).markup.html
        #expect(p1.contains("aria-label=\"Previous page\" disabled"))
        #expect(p1.contains("pagination__btn--active"))
        #expect(p1.contains("pagination__ellipsis"))
        // page 12 => next disabled
        let p12 = WebUIPagination(page: 12, pages: 12).markup.html
        #expect(p12.contains("aria-label=\"Next page\" disabled"))
        #expect(p12.contains("id=\"page-12\"") || p12.contains("aria-current=\"page\""))
        // few pages => no ellipsis, all shown
        let small = WebUIPagination(page: 2, pages: 4).markup.html
        #expect(small.range(of: "pagination__ellipsis") == nil)
        #expect(small.contains(">1</button>"))
        #expect(small.contains(">4</button>"))
        #expect(validateTagBalance(p1))
        #expect(validateTagBalance(p12))
    }

    @Test("WebUIPagination rows-per-page meta renders a select with the chosen option selected")
    func paginationMeta() {
        let html = WebUIPagination(page: 3, pages: 8, id: "pg", rowsPerPage: 25, rowsPerPageOptions: [10, 25, 50]).markup.html
        #expect(html.contains("pagination__meta"))
        #expect(html.contains("id=\"pg-rows\""))
        #expect(html.contains("<option value=\"25\" selected>25</option>"))
        #expect(html.contains("<option value=\"10\">10</option>"))
        #expect(validateTagBalance(html))
    }

    @Test("WebUITimeline renders status modifiers and optional desc")
    func timeline() {
        let html = WebUITimeline(events: [
            WebUITimeline.Event(time: "12:00", title: "Shipped", status: .completed),
            WebUITimeline.Event(time: "12:30", title: "Deploying", desc: "canary 10%", status: .current),
            WebUITimeline.Event(time: "13:00", title: "Queued"),
        ]).markup.html
        #expect(html.contains("class=\"timeline\""))
        #expect(html.contains("timeline__event--completed"))
        #expect(html.contains("timeline__event--current"))
        #expect(html.contains("timeline__event\""))
        #expect(html.contains("<div class=\"timeline__desc\">canary 10%</div>"))
        #expect(html.contains("timeline__dot"))
        #expect(validateTagBalance(html))
        // horizontal orientation
        let h = WebUITimeline(events: [WebUITimeline.Event(time: "1", title: "A")], orientation: .horizontal).markup.html
        #expect(h.contains("timeline--horizontal"))
    }

    @Test("WebUITree renders nested nodes, open/closed, leaf caret, and selection")
    func tree() {
        let nodes = [
            WebUITree<String>.Node(id: "src", label: "src", icon: .folder, children: [
                WebUITree<String>.Node(id: "main", label: "main.swift", icon: .fileText),
                WebUITree<String>.Node(id: "ui", label: "ui", children: [
                    WebUITree<String>.Node(id: "view", label: "view.swift"),
                ]),
            ]),
        ]
        let html = WebUITree<String>(nodes: nodes, id: "t", expanded: ["src"], selected: "main").markup.html
        #expect(html.contains("class=\"tree\""))
        #expect(html.contains("tree__node tree__node--open"))
        #expect(html.contains("tree__node\""))
        #expect(html.contains("tree__caret--leaf"))
        #expect(html.contains("tree__row--selected"))
        #expect(html.contains("id=\"t-node-main\""))
        #expect(html.contains("tree__children"))
        // closed child (ui) still present in DOM, hidden via CSS
        #expect(html.contains("id=\"t-node-ui\""))
        // escaped label
        let bad = WebUITree<String>(nodes: [WebUITree<String>.Node(id: "x", label: "<i>bad</i>")]).markup.html
        #expect(bad.range(of: "<i>bad</i>") == nil)
        #expect(bad.contains("&lt;i&gt;bad&lt;/i&gt;"))
        #expect(validateTagBalance(html))
    }

    @Test("WebUITree interactive toggle emits routing markers")
    func treeInteractiveWiring() {
        let html = WebUITree<String>(
            nodes: [WebUITree<String>.Node(id: "a", label: "A", children: [WebUITree<String>.Node(id: "b", label: "B")])],
            id: "wt",
            onToggle: { _, _ in .fragments([]) }
        ).markup.html
        #expect(html.contains("tree tree--interactive"))
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "wt").value)\""))
        #expect(html.contains("data-event=\"click\""))
        #expect(html.contains("id=\"wt-node-a\""))
        #expect(validateTagBalance(html))
    }

    @Test("WebUIBreadcrumb collapses long trails and marks current")
    func breadcrumb() {
        let items = (1...6).map { WebUIBreadcrumb.Item("Step \($0)", href: "/s\($0)") }
        let html = WebUIBreadcrumb(items: items, current: WebUIBreadcrumb.Item("Final")).markup.html
        // 6 + current = 7 > maxItems(5) => collapse
        #expect(html.contains("breadcrumb__ellipsis"))
        #expect(html.contains("breadcrumb__item--current"))
        #expect(html.contains("aria-current=\"page\""))
        #expect(html.contains("href=\"/s1\""))
        #expect(validateTagBalance(html))
        // short trail => no collapse, AND the current segment still renders
        // (regression: the tail loop ran zero times when not collapsed, so the
        // current was dropped and the trail ended in a dangling separator)
        let short = WebUIBreadcrumb(
            items: [WebUIBreadcrumb.Item("Home", href: "/")],
            current: WebUIBreadcrumb.Item("Here")
        ).markup.html
        #expect(short.range(of: "breadcrumb__ellipsis") == nil)
        #expect(short.contains("class=\"breadcrumb\""))
        #expect(short.contains(">Here</span>"), "current segment missing: \(short)")
        #expect(short.contains("aria-current=\"page\""))
        #expect(validateTagBalance(short))
    }

    @Test("a breadcrumb with no parent items renders just the current segment")
    func breadcrumbBareCurrent() {
        let html = WebUIBreadcrumb(items: [], current: WebUIBreadcrumb.Item("Only")).markup.html
        #expect(html.contains(">Only</span>"), "current segment missing: \(html)")
        #expect(html.contains("breadcrumb__item--current"))
        // no parent items means nothing to separate
        #expect(!html.contains("breadcrumb__separator"))
        #expect(validateTagBalance(html))
    }

    @Test("WebUIBreadcrumb slash variant and javascript: href degrade to plain text")
    func breadcrumbSafety() {
        let slash = WebUIBreadcrumb(
            items: [WebUIBreadcrumb.Item("A", href: "/a")],
            current: WebUIBreadcrumb.Item("B"),
            slash: true
        ).markup.html
        #expect(slash.contains("breadcrumb--slash"))
        // javascript: href blocked => rendered as a span, not an anchor
        let js = WebUIBreadcrumb(
            items: [WebUIBreadcrumb.Item("Bad", href: "javascript:alert(1)")],
            current: WebUIBreadcrumb.Item("Ok")
        ).markup.html
        #expect(js.range(of: "href=\"javascript") == nil)
        #expect(js.contains("class=\"breadcrumb__item\">Bad</span>"))
    }

    @Test("WebUIDescriptionList renders dt/dd grid with escaping")
    func descriptionList() {
        let html = WebUIDescriptionList([
            ("Status", "Active"),
            ("Region", "us-east-1"),
            ("Note", "<b>bold</b> & safe"),
        ]).markup.html
        #expect(html.contains("<dl class=\"list--desc\">"))
        #expect(html.contains("<dt>Status</dt>"))
        #expect(html.contains("<dd>Active</dd>"))
        #expect(html.contains("&lt;b&gt;bold&lt;/b&gt; &amp; safe"))
        #expect(html.range(of: "<b>bold</b>") == nil)
        #expect(validateTagBalance(html))
    }
}
