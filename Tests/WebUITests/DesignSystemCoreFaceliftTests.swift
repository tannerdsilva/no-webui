import Testing
import WebUI
import WebUIDesignSystem

// F4a: every `WebUI*` component in `WebUIComponents*.swift` renders through
// `View.body` built from arena nodes. these tests pin each component's root
// class and, for the controls that route, the `data-component-id`/`data-event`
// pair the server dispatches on. the exact-markup pins are the byte contract
// the conversion preserved (measured against the renderers it replaced).

private func renderIn<R: View>(_ router: EventRouter = EventRouter(), _ build: () -> R) -> String {
    RenderContext.$current.withValue(RenderContext(router: router)) { build().markup.html }
}

@Suite("design system core facelift", .serialized)
struct DesignSystemCoreFaceliftTests {


    @Test("card: base surface, anatomy slots and the action bar")
    func card() {
        #expect(renderIn { WebUICard { Text("x") } } == "<div class=\"card card--elevated\"><div class=\"card__body\">x</div></div>")
        #expect(renderIn { WebUICard(elevation: nil, horizontal: true) { Text("x") } }.contains("class=\"card card--horizontal\""))
        #expect(renderIn { WebUICard(elevation: .flat, interactive: true, hover: true, compact: true, disabled: true, id: "c1") { Text("x") } }
            .contains("class=\"card card--flat card--interactive card--hover card--compact card--disabled\" id=\"c1\""))

        let full = renderIn {
            WebUICard(
                elevation: .elevated, eyebrow: "EYE", title: "Title", description: "Desc",
                headerIcon: .star, media: .image, mediaBadge: "3", text: "Text",
                footerMeta: "meta", actions: { Button("a") }, content: { Text("in") }
            )
        }
        #expect(full.contains("card__media"))
        #expect(full.contains("card__media-badge"))
        #expect(full.contains("card__header"))
        #expect(full.contains("card__eyebrow"))
        #expect(full.contains("card__title"))
        #expect(full.contains("card__icon"))
        #expect(full.contains("card__desc"))
        #expect(full.contains("card__text"))
        #expect(full.contains("card__footer"))
        #expect(full.contains("card__actions"))
    }

    @Test("badge: tone, size and dot")
    func badge() {
        #expect(renderIn { WebUIBadge("New") }.contains("class=\"badge badge--neutral badge--md\""))
        #expect(renderIn { WebUIBadge("New", tone: .success, size: .sm, dot: true) }
            .contains("class=\"badge badge--success badge--sm badge--dot\""))
    }

    @Test("tabs: TabView renders the routed selected tab")
    func tabs() {
        let plain = renderIn { TabView<String>(tabs: [TabView<String>.Tab(id: "a", label: "A")], activeTab: "a") }
        #expect(plain.contains("role=\"tablist\""))
        #expect(plain.contains("aria-selected=\"true\""))

        let wired = renderIn { TabView<String>(tabs: [TabView<String>.Tab(id: "a", label: "A")], activeTab: "a", id: "t1", onSelect: { _, _ in [] }) }
        #expect(wired.contains("id=\"t1-a\""))
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "t1-a").value)\""))
        #expect(wired.contains("data-event=\"click\""))
    }

    @Test("avatar: initials, image source and presence")
    func avatar() {
        let initials = renderIn { WebUIAvatar(initials: "JD", size: .md, status: .online) }
        #expect(initials.contains("class=\"avatar avatar--md\" data-status=\"online\""))
        #expect(initials.contains("avatar__initials"))
        #expect(initials.contains("avatar__status"))

        let image = renderIn { WebUIAvatar(initials: "JD", size: .lg, src: "/a.png") }
        #expect(image.contains("class=\"avatar avatar--lg\""))
        #expect(image.contains("<img class=\"avatar__img\" src=\"/a.png\" alt=\"JD\">"))
    }

    @Test("progress: ProgressView renders the labelled bar")
    func progress() {
        let progress = renderIn { ProgressView(value: 0.5, tone: .warning, showLabel: true, size: .md) }
        #expect(progress.contains("progress progress--warning"))
        #expect(progress.contains("aria-valuenow"))
    }

    @Test("skeleton: shape class, repeat count and aria-hidden")
    func skeleton() {
        #expect(renderIn { WebUISkeleton(shape: .card) } == "<div class=\"skeleton skeleton--card\" aria-hidden=\"true\"></div>")
        #expect(renderIn { WebUISkeleton(shape: .custom, count: 2) }.contains("class=\"skeleton \""))
        #expect(renderIn { WebUISkeleton(shape: .text, count: 0) } == "<div class=\"skeleton skeleton--text\" aria-hidden=\"true\"></div>")
        // the typed bag merges the two style contributions into one declaration
        // list where the string builder emitted a duplicate `style` attribute.
        #expect(renderIn { WebUISkeleton(width: "100%", height: "2rem") }
            .contains("style=\"width:100%; height:2rem\""))
    }

    @Test("toast: role alert, the close control's marker and the wired close button")
    func toast() {
        let plain = renderIn { WebUIToast(tone: .info, message: "saved", id: "t1", dismissible: true) }
        #expect(plain.contains("class=\"toast toast--info\" role=\"alert\" id=\"t1\""))
        #expect(plain.contains("toast__message"))
        #expect(plain.contains("class=\"toast__close\" data-dismiss"))

        let wired = renderIn { WebUIToast(message: "m", id: "t2").onDismiss { _, _ in [] } }
        #expect(wired.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""))
        #expect(wired.contains("data-event=\"click\""))
        #expect(wired.contains("&times;"))
    }

    @Test("table: plain geometry")
    func tablePlain() {
        #expect(renderIn { WebUITable<String>(headers: ["Name", "P95"], rows: [[Text("a"), Text("2")]], id: "tbl") } == "<table id=\"tbl\" class=\"table table--striped table--hoverable\"><thead><tr><th>Name</th><th>P95</th></tr></thead><tbody><tr><td>a</td><td>2</td></tr></tbody></table>")
        #expect(renderIn { WebUITable<String>(headers: ["A"], rows: [], emptyState: .init(icon: .search, title: "None", message: "Try")) }
            .contains("table__empty"))
        #expect(renderIn { WebUITable<String>(headers: ["A"], rows: [[Text("a")]], wrapped: true, id: "t") }
            .contains("<div class=\"table-wrap\"><table id=\"t\""))
        #expect(renderIn { WebUITable<String>(headers: ["A", "B"], rows: [[Text("a"), Text("b")]], alignments: [.center, .trailing]) }
            .contains("<td class=\"align-center\">a</td><td class=\"num\">b</td>"))
        #expect(renderIn { WebUITable<String>(headers: ["A"], rows: [[Text("a")]], id: "t", sortableColumns: [0], sort: (0, .descending)) }
            .contains("aria-sort=\"descending\""))
    }

    @Test("table: wired sort, select and expand controls")
    func tableWired() {
        let table = renderIn {
            WebUITable<String>(headers: ["A"], rows: [[Text("a")]], id: "t", sortableColumns: [0], selectable: true, rowIds: ["r1"], rowDetails: ["r1": Text("d")])
                .onSort { _, _ in .fragments([]) }
                .onSelectAll { _ in .fragments([]) }
                .onSelect { _, _ in .fragments([]) }
                .onToggleExpand { _, _ in .fragments([]) }
        }
        #expect(table == "<table id=\"t\" class=\"table table--striped table--hoverable\" data-component-id=\"\(ComponentID(seed: "t").value)\" data-event=\"click\"><thead><tr><th class=\"table__select-col align-center\" scope=\"col\"><span class=\"table__select\" id=\"t-select-all\" role=\"checkbox\" aria-checked=\"false\" aria-label=\"Select all rows\" tabindex=\"0\" data-key-activate></span></th><th class=\"table__expand-col\" aria-hidden=\"true\"></th><th class=\"sort-cell\"><span class=\"sort\" id=\"t-sort-0\" role=\"button\" tabindex=\"0\" data-key-activate>A<svg class=\"sort__arrow\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\" aria-hidden=\"true\"><path d=\"M2 6.5L5 3.5l3 3\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg></span></th></tr></thead><tbody><tr><td class=\"table__select-col align-center\"><span class=\"table__select\" id=\"t-select-r1\" role=\"checkbox\" aria-checked=\"false\" aria-label=\"Select row r1\" tabindex=\"0\" data-key-activate></span></td><td class=\"table__expand-col\"><button type=\"button\" class=\"table__expand-btn\" id=\"t-expand-r1\" aria-expanded=\"false\" aria-label=\"Expand row r1\"><svg class=\"table__expand-icon\" viewBox=\"0 0 10 10\" width=\"10\" height=\"10\" fill=\"none\" aria-hidden=\"true\"><path d=\"M3.5 2.5L6.5 5l-3 2.5\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"/></svg></button></td><td>a</td></tr></tbody></table>")
    }

    @Test("empty state: icon, copy and action button")
    func emptyState() {
        let bare = renderIn { WebUIEmptyState(title: "None", message: "Nothing") }
        #expect(bare.contains("class=\"empty-state\""))
        #expect(bare.contains("empty-state__icon fill-slot"))
        #expect(bare.contains("<h3 class=\"empty-state__title\">None</h3>"))
        #expect(bare.contains("<p class=\"empty-state__message\">Nothing</p>"))

        let action = renderIn { WebUIEmptyState(title: "None", message: "Nothing", action: ("Create", "new")) }
        #expect(action.contains("<button class=\"button button--primary\" id=\"new\">Create</button>"))
    }

    @Test("tooltip: container, bubble id and no anchor marker")
    func tooltip() {
        let tooltip = renderIn { WebUITooltip("hint", position: .left, id: "tip1") { Text("label") } }
        #expect(tooltip.contains("class=\"tooltip-container\" aria-describedby=\"tip1\""))
        #expect(tooltip.contains("class=\"tooltip tooltip--left\" id=\"tip1\" role=\"tooltip\""))
        #expect(!tooltip.contains("data-overlay-hover"))
        #expect(!tooltip.contains("data-anchor"))
        #expect(tooltip.contains("tooltip__arrow"))
        #expect(tooltip.contains("tooltip__text"))
    }

    @Test("stat: size, trend direction, compare and sparkline")
    func stat() {
        #expect(renderIn { WebUIStat(label: "L", value: "V") }.contains("class=\"stat\""))
        #expect(renderIn { WebUIStat(label: "L", value: "V", size: .lg) }.contains("class=\"stat stat--lg\""))
        let trend = renderIn { WebUIStat(label: "L", value: "V", trend: "4%", trendDirection: .down, compare: "vs last") }
        #expect(trend.contains("stat__trend stat__trend--down"))
        #expect(trend.contains("stat__trend-arrow"))
        #expect(trend.contains("stat__compare"))
        let spark = renderIn { WebUIStat(label: "L", value: "V", spark: [1, 2, 3, 4.5]) }
        #expect(spark.contains("stat__spark"))
        #expect(spark.contains("<polyline class=\"stat__spark-line\""))
    }

    @Test("pagination: page window, current marker and rows-per-page")
    func pagination() {
        #expect(renderIn { WebUIPagination(page: 2, pages: 5, id: "pg") } == "<nav class=\"pagination\" id=\"pg\" aria-label=\"Pagination\"><button class=\"pagination__btn\" id=\"pg-prev\" type=\"button\" aria-label=\"Previous page\">&#8249;</button><button class=\"pagination__btn\" id=\"pg-page-1\" type=\"button\">1</button><button class=\"pagination__btn pagination__btn--active\" id=\"pg-page-2\" type=\"button\" aria-current=\"page\">2</button><button class=\"pagination__btn\" id=\"pg-page-3\" type=\"button\">3</button><button class=\"pagination__btn\" id=\"pg-page-4\" type=\"button\">4</button><button class=\"pagination__btn\" id=\"pg-page-5\" type=\"button\">5</button><button class=\"pagination__btn\" id=\"pg-next\" type=\"button\" aria-label=\"Next page\">&#8250;</button></nav>")
        #expect(renderIn { WebUIPagination(page: 2, pages: 5) } == "<nav class=\"pagination\" aria-label=\"Pagination\"><button class=\"pagination__btn\" type=\"button\" aria-label=\"Previous page\">&#8249;</button><button class=\"pagination__btn\" type=\"button\">1</button><button class=\"pagination__btn pagination__btn--active\" type=\"button\" aria-current=\"page\">2</button><button class=\"pagination__btn\" type=\"button\">3</button><button class=\"pagination__btn\" type=\"button\">4</button><button class=\"pagination__btn\" type=\"button\">5</button><button class=\"pagination__btn\" type=\"button\" aria-label=\"Next page\">&#8250;</button></nav>")
        #expect(renderIn { WebUIPagination(page: 5, pages: 12, id: "pg") }.contains("pagination__ellipsis"))
        #expect(renderIn { WebUIPagination(page: 1, pages: 1, id: "pg") }.contains(" disabled"))

        let wired = renderIn {
            WebUIPagination(page: 2, pages: 5, id: "pg", rowsPerPage: 10)
                .onPageChange { _, _ in .fragments([]) }
                .onRowsPerPageChange { _, _ in .fragments([]) }
        }
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "pg-prev").value)\" data-event=\"click\""))
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "pg-page-2").value)\" data-event=\"click\""))
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "pg-next").value)\" data-event=\"click\""))
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "pg-rows").value)\" data-event=\"change\""))
        #expect(wired.contains("aria-current=\"page\""))
        #expect(wired.contains("<option value=\"10\" selected>10</option>"))
    }

    @Test("timeline: status classes and optional description")
    func timeline() {
        #expect(renderIn { WebUITimeline(events: [.init(time: "now", title: "Done", status: .completed)]) } == "<div class=\"timeline\"><div class=\"timeline__event timeline__event--completed\"><span class=\"timeline__dot\"></span><span class=\"timeline__time\">now</span><div class=\"timeline__title\">Done</div></div></div>")
        let horizontal = renderIn {
            WebUITimeline(events: [.init(time: "2", title: "b", desc: "d", status: .current)], orientation: .horizontal)
        }
        #expect(horizontal.contains("class=\"timeline timeline--horizontal\""))
        #expect(horizontal.contains("timeline__event timeline__event--current"))
        #expect(horizontal.contains("timeline__desc"))
    }

    @Test("tree: rows, expansion, selection and the rooted toggle pair")
    func tree() {
        #expect(renderIn { WebUITree<String>(nodes: [.init(id: "n1", label: "Node", icon: .fileText)], id: "tree") } == "<div class=\"tree\" role=\"tree\" id=\"tree\"><div class=\"tree__node\"><div class=\"tree__row\" id=\"tree-node-n1\" role=\"treeitem\" aria-level=\"1\"><span class=\"tree__caret tree__caret--leaf\"></span><span class=\"tree__icon fill-slot\"><svg class=\"icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" aria-hidden=\"true\"><path d=\"M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z\"/><polyline points=\"14 2 14 8 20 8\"/><line x1=\"16\" y1=\"13\" x2=\"8\" y2=\"13\"/><line x1=\"16\" y1=\"17\" x2=\"8\" y2=\"17\"/><polyline points=\"10 9 9 9 8 9\"/></svg></span><span class=\"tree__label\">Node</span></div></div></div>")

        let nested = renderIn {
            WebUITree<String>(nodes: [.init(id: "f", label: "f", icon: .folder, children: [.init(id: "i", label: "i")])], id: "t", expanded: ["f"], selected: "i")
        }
        #expect(nested.contains("tree__node tree__node--open"))
        #expect(nested.contains("tree__row tree__row--selected"))
        #expect(nested.contains("id=\"t-node-i\""))
        #expect(nested.contains("aria-expanded=\"true\""))

        let wired = renderIn { WebUITree<String>(nodes: [.init(id: "n1", label: "N")], id: "t", onToggle: { _, _ in .fragments([]) }) }
        #expect(wired.contains("class=\"tree tree--interactive\" role=\"tree\" id=\"t\""))
        #expect(wired.contains("data-component-id=\"\(ComponentID(seed: "t").value)\" data-event=\"click\""))
        #expect(wired.contains("tabindex=\"0\""))
    }

    @Test("breadcrumb: links, separators, current item and collapse")
    func breadcrumb() {
        #expect(renderIn { WebUIBreadcrumb(items: [.init("Home", href: "/")], current: .init("Pets")) } == "<nav class=\"breadcrumb\" aria-label=\"Breadcrumb\"><a class=\"breadcrumb__item\" href=\"/\">Home</a><span class=\"breadcrumb__separator\" aria-hidden=\"true\">›</span><span class=\"breadcrumb__item breadcrumb__item--current\" aria-current=\"page\">Pets</span></nav>")

        let collapsed = renderIn {
            WebUIBreadcrumb(
                items: [.init("A", href: "/a"), .init("B", href: "/b"), .init("C", href: "/c"), .init("D", href: "/d"), .init("E", href: "/e")],
                current: .init("F"), id: "bc"
            )
        }
        #expect(collapsed.contains("class=\"breadcrumb__ellipsis\" id=\"bc-ellipsis\""))
        #expect(collapsed.contains("id=\"bc-item-0\""))

        let blocked = renderIn { WebUIBreadcrumb(items: [.init("A", href: "javascript:alert(1)")], current: .init("B")) }
        #expect(!blocked.contains("href="))

        #expect(renderIn { WebUIBreadcrumb(items: [.init("Home", href: "/")], current: .init("Pets"), slash: true) }
            .contains("class=\"breadcrumb breadcrumb--slash\""))
    }

    @Test("description list: term/detail pairs")
    func descriptionList() {
        #expect(renderIn { WebUIDescriptionList([("Key", "Value")]) }
            == "<dl class=\"list--desc\"><dt>Key</dt><dd>Value</dd></dl>")
    }

    @Test("aspect ratio: ratio class and optional label")
    func aspectRatio() {
        #expect(renderIn { WebUIAspectRatio() }.contains("class=\"aspect aspect--16-9\""))
        #expect(renderIn { WebUIAspectRatio(.square, label: "1 / 1") }
            == "<div class=\"aspect aspect--1-1\"><span class=\"aspect__label\">1 / 1</span></div>")
    }

    @Test("circular progress: forwards to ProgressView")
    func circularProgress() {
        let ring = renderIn { ProgressView(value: 0.25, label: "25%", tone: .danger, size: .lg, ariaLabel: "disk").progressViewStyle(.circular) }
        #expect(ring.contains("ring"))
        #expect(ring.contains("aria-label=\"disk\""))
    }
}
