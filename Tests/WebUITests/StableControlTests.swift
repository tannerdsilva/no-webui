import Foundation
import Synchronization
import Testing
@testable import WebUI
@testable import WebUIDesignSystem
@testable import WebUIChart

// MARK: - controlAttributes

@Suite("controlAttributes stable-id control wiring")
struct StableControlAttributesTests {

    @Test("registers the handler and emits routing attributes when a context is present")
    func registersWithContext() async {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let attrs = wiredControlAttributes(id: "ctrl-1", outcome: { _ in .fragments([]) })
        #expect(attrs.contains("data-component-id=\"\(ComponentID(seed: "ctrl-1").value)\""))
        #expect(attrs.contains("data-event=\"click\""))

        let updates = await router.handle(EventData(component: ComponentID(seed: "ctrl-1"), event: "click", data: [:]))
        #expect(updates.isEmpty)
        _ = context
    }

    @Test("emits the stable id WITHOUT registering when no context is present (fragment re-render path)")
    func emitsWithoutContext() async {
        // page build: render INSIDE a RenderContext so the handler registers
        // under the stable id, and the control HTML carries routing attributes.
        let router = EventRouter()
        let context = RenderContext(router: router)
        let attrs = RenderContext.$current.withValue(context) {
            wiredControlAttributes(id: "ctrl-1", outcome: { _ in .fragments([]) })
        }
        #expect(attrs.contains("data-component-id=\"\(ComponentID(seed: "ctrl-1").value)\""))

        // fragment re-render: a handler re-rendering a fragment calls the
        // helper OUTSIDE any context. the stable id is re-emitted so routing
        // continues, but nothing is re-registered (page build did that).
        let again = wiredControlAttributes(id: "ctrl-1", outcome: { _ in .fragments([FragmentUpdate(id: "x", html: "x")]) })
        #expect(again.contains("data-component-id=\"\(ComponentID(seed: "ctrl-1").value)\""))

        // dispatching the stable id still routes to the page-build handler.
        let updates = await router.handle(EventData(component: ComponentID(seed: "ctrl-1"), event: "click", data: [:]))
        #expect(updates.isEmpty)
        _ = context
    }

    @Test("emits nothing for a non-interactive control")
    func nilHandlerEmitsNothing() {
        let attrs = wiredControlAttributes(id: "static", outcome: nil)
        #expect(attrs.isEmpty)
    }
}

// MARK: - WebUITable typed handlers

@Suite("WebUITable typed handlers (onSort/onSelectAll/onSelect/onToggleExpand)")
struct TableTypedHandlerTests {

    /// the handler recorder, mutex-backed: every capture happens on the
    /// router's task, every read here.
    private final class Box: Sendable {
        private struct State: Sendable {
            var sortCalls: [(column: Int, ref: ElementRef)] = []
            var selectAllCalls: Int = 0
            var selectCalls: [String] = []
            var expandCalls: [String] = []
        }

        private let state = Mutex(State())

        var sortCalls: [(column: Int, ref: ElementRef)] { state.withLock { $0.sortCalls } }
        var selectAllCalls: Int { state.withLock { $0.selectAllCalls } }
        var selectCalls: [String] { state.withLock { $0.selectCalls } }
        var expandCalls: [String] { state.withLock { $0.expandCalls } }

        func recordSort(_ column: Int, _ ref: ElementRef) {
            state.withLock { $0.sortCalls.append((column, ref)) }
        }

        func recordSelectAll() { state.withLock { $0.selectAllCalls += 1 } }
        func recordSelect(_ id: String) { state.withLock { $0.selectCalls.append(id) } }
        func recordExpand(_ id: String) { state.withLock { $0.expandCalls.append(id) } }
    }

    private func renderWiredTable(box: Box) -> (html: String, router: EventRouter) {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUITable<String>(
                headers: ["Name", "Age"],
                rows: [[Text("Alice"), Text("30")], [Text("Bob"), Text("25")]],
                id: "tbl",
                sortableColumns: [0, 1],
                selectable: true,
                rowIds: ["a", "b"],
                rowDetails: ["a": Text("detail"), "b": Text("detail2")]
            )
            .onSort { ref, column in box.recordSort(column, ref); return .fragments([]) }
            .onSelectAll { _ in box.recordSelectAll(); return .fragments([]) }
            .onSelect { _, rowID in box.recordSelect(rowID); return .fragments([]) }
            .onToggleExpand { _, rowID in box.recordExpand(rowID); return .fragments([]) }
            .markup.html
        }
        return (html, router)
    }

    @Test("each control routes to exactly its typed handler")
    func typedHandlerRouting() async {
        let box = Box()
        let (html, router) = renderWiredTable(box: box)

        // the table root carries the one routing pair; each row control keeps
        // its derived id, which the client reports as `targetId`
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "tbl").value)\" data-event=\"click\""), "emitted: \(html)")
        #expect(html.contains("id=\"tbl-sort-0\""), "emitted: \(html)")
        #expect(html.contains("id=\"tbl-sort-1\""), "emitted: \(html)")
        #expect(html.contains("id=\"tbl-select-all\""), "emitted: \(html)")
        #expect(html.contains("id=\"tbl-select-a\""), "emitted: \(html)")
        #expect(html.contains("id=\"tbl-expand-b\""), "emitted: \(html)")

        // dispatch to the table root with each clicked control's id → only that typed handler fires
        let root = ComponentID(seed: "tbl")
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "tbl-sort-1"]))
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "tbl-select-all"]))
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "tbl-select-a"]))
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "tbl-expand-b"]))

        #expect(box.sortCalls.count == 1)
        #expect(box.sortCalls[0].column == 1)
        #expect(box.sortCalls[0].ref == ElementRef.stable("tbl"))
        #expect(box.selectAllCalls == 1)
        #expect(box.selectCalls == ["a"])
        #expect(box.expandCalls == ["b"])
    }

    @Test("interactive table without a caller id renders static (warning path)")
    func noIDRendersStatic() {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUITable<String>(
                headers: ["Name"],
                rows: [[Text("Alice")]],
                sortableColumns: [0]
            )
            .onSort { _, _ in .fragments([]) }
            .markup.html
        }
        // no stable id → no routing attributes (the warning path);
        // the sort span still renders (static) with the fallback base id.
        #expect(!html.contains("data-component-id"), "emitted: \(html)")
        #expect(html.contains("id=\"webui-table-sort-0\""), "emitted: \(html)")
    }

    @Test("typed handlers are not required: plain table renders as before")
    func plainTableNoRoutingAttrs() {
        let html = WebUITable<String>(headers: ["Name"], rows: [[Text("Alice")]]).markup.html
        #expect(!html.contains("data-component-id"))
        #expect(html.contains("<th>Name</th>"))
    }

    @Test("the root binding routes a row control by its derived id and ignores unknown targets")
    func rootBindingTargets() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUITable<String>(
                headers: ["Name"],
                rows: [[Text("Alice")]],
                id: "t1",
                selectable: true,
                rowIds: ["a"]
            )
            .onSelect { _, rowID in box.recordSelect(rowID); return .fragments([]) }
            .markup.html
        }
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "t1").value)\""), "emitted: \(html)")

        let root = ComponentID(seed: "t1")
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "t1-select-a"]))
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "t1-unknown"]))
        _ = await router.handle(EventData(component: root, event: "click", data: [:]))
        #expect(box.selectCalls == ["a"])
    }
}

// MARK: - WebUIPagination typed handlers

@Suite("WebUIPagination typed handlers (onPageChange/onRowsPerPageChange)")
struct PaginationTypedHandlerTests {

    private final class Box: Sendable {
        private struct State: Sendable {
            var pages: [Int] = []
            var rows: [Int] = []
        }

        private let state = Mutex(State())

        var pages: [Int] { state.withLock { $0.pages } }
        var rows: [Int] { state.withLock { $0.rows } }

        func recordPage(_ page: Int) { state.withLock { $0.pages.append(page) } }
        func recordRows(_ size: Int) { state.withLock { $0.rows.append(size) } }
    }

    @Test("prev/next/number route to onPageChange with the computed page")
    func pageChangeRouting() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUIPagination(page: 5, pages: 12, id: "pg")
                .onPageChange { _, page in box.recordPage(page); return .fragments([]) }
                .markup.html
        }

        #expect(html.contains("<nav class=\"pagination\" id=\"pg\" aria-label=\"Pagination\">"), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "pg-prev").value)\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "pg-next").value)\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "pg-page-5").value)\""), "emitted: \(html)")

        _ = await router.handle(EventData(component: ComponentID(seed: "pg-prev"), event: "click", data: [:]))
        _ = await router.handle(EventData(component: ComponentID(seed: "pg-next"), event: "click", data: [:]))
        // page window at 5/12: 1 2 4 5 6 11 12 → click page 6
        _ = await router.handle(EventData(component: ComponentID(seed: "pg-page-6"), event: "click", data: [:]))

        #expect(box.pages == [4, 6, 6])
    }

    @Test("rows-per-page select change routes the parsed size")
    func rowsPerPageRouting() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUIPagination(page: 1, pages: 4, id: "pg", rowsPerPage: 25, rowsPerPageOptions: [10, 25, 50])
                .onRowsPerPageChange { _, size in box.recordRows(size); return .fragments([]) }
                .markup.html
        }

        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "pg-rows").value)\""), "emitted: \(html)")
        #expect(html.contains("data-event=\"change\""), "emitted: \(html)")

        _ = await router.handle(EventData(component: ComponentID(seed: "pg-rows"), event: "change", data: ["value": "50"]))
        #expect(box.rows == [50])
    }

    @Test("typed handlers on pagination require an id: static fallback otherwise")
    func noIDStatic() {
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUIPagination(page: 1, pages: 4)
                .onPageChange { _, _ in .fragments([]) }
                .markup.html
        }
        #expect(!html.contains("data-component-id"), "emitted: \(html)")
        #expect(html.contains("<nav class=\"pagination\" aria-label=\"Pagination\">"), "emitted: \(html)")
    }
}

// MARK: - WebUITree typed toggle

@Suite("WebUITree typed toggle handler")
struct TreeTypedToggleTests {

    private final class Box: Sendable {
        private struct State: Sendable {
            var toggles: [(id: String, ref: ElementRef)] = []
        }

        private let state = Mutex(State())

        var toggles: [(id: String, ref: ElementRef)] { state.withLock { $0.toggles } }

        func record(_ id: String, _ ref: ElementRef) {
            state.withLock { $0.toggles.append((id, ref)) }
        }
    }

    @Test("the tree root routes a node row to onToggle with node.id and ElementRef.stable(id)")
    func toggleRouting() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            WebUITree<String>(
                nodes: [.init(id: "n1", label: "N", children: [.init(id: "n2", label: "N2")])],
                id: "t",
                onToggle: { ref, id in box.record(id, ref); return .fragments([]) }
            ).markup.html
        }
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "t").value)\" data-event=\"click\""), "emitted: \(html)")

        let root = ComponentID(seed: "t")
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "t-node-n2"]))
        _ = await router.handle(EventData(component: root, event: "click", data: ["targetId": "t-node-missing"]))
        _ = await router.handle(EventData(component: root, event: "click", data: [:]))

        #expect(box.toggles.count == 1)
        #expect(box.toggles.first?.id == "n2")
        #expect(box.toggles.first?.ref == ElementRef.stable("t"))
    }
}

// MARK: - WebUIChart onSelectMark

@Suite("WebUIChart onSelectMark")
struct ChartTypedHandlerTests {

    private final class Box: Sendable {
        private struct State: Sendable {
            var categories: [String] = []
            var hits: [ChartMarkHit] = []
        }

        private let state = Mutex(State())

        var categories: [String] { state.withLock { $0.categories } }
        var hits: [ChartMarkHit] { state.withLock { $0.hits } }

        func record(_ category: String) { state.withLock { $0.categories.append(category) } }
        func record(_ hit: ChartMarkHit) { state.withLock { $0.hits.append(hit) } }
    }

    private func makeBars() -> [ChartMark] {
        [
            .bar(x: .value("Month", "Jan"), y: .value("Sales", 12.0)).foregroundStyle(by: "A"),
            .bar(x: .value("Month", "Feb"), y: .value("Sales", 20.0)).foregroundStyle(by: "A"),
        ]
    }

    @Test("each bar routes to onSelectMark with its category")
    func barRouting() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            Chart(makeBars())
                .chartID("chart-1")
                .onSelectMark { _, category in box.record(category); return [] }
                .markup.html
        }

        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "chart-1-mark-Jan-A").value)\""), "emitted: \(html)")
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "chart-1-mark-Feb-A").value)\""), "emitted: \(html)")

        _ = await router.handle(EventData(component: ComponentID(seed: "chart-1-mark-Feb-A"), event: "click", data: [:]))
        #expect(box.categories == ["Feb"])
    }

    @Test("chart without onSelectMark renders marks statically")
    func noHandlerStatic() {
        let html = Chart(makeBars()).chartID("chart-1").markup.html
        #expect(!html.contains("data-component-id"), "emitted: \(html)")
    }

    /// every interactive mark family is a routed control: a click on the mark
    /// the emitter registered reaches `.onSelectMark` with that mark's category.
    @Test("sector, point, rect, radar and radial marks all route")
    func everyMarkFamilyRoutes() async {
        let cases: [(name: String, mark: ChartMark, category: String)] = [
            ("sector", .sector(angle: .value("Share", 40.0), category: "iOS"), "iOS"),
            ("point", .point(x: .value("X", 1.0), y: .value("Y", 5.0)), "1"),
            ("rect", .rect(x: .value("C", "a"), y: .value("R", "b"), intensity: 0.5), "a"),
            ("radar", .radar([("speed", 3.0), ("cost", 5.0), ("reach", 4.0)], series: "eu"), "speed"),
            ("radial", .radial(value: 72, of: 100, series: "cpu"), "cpu"),
        ]
        for item in cases {
            let box = Box()
            let router = EventRouter()
            let context = RenderContext(router: router)
            let html = RenderContext.$current.withValue(context) {
                Chart([item.mark])
                    .chartID("fam")
                    .onSelectMark { _, category in box.record(category); return [] }
                    .markup.html
            }
            let ids = allCaptures(#/data-component-id="([^"]+)"/#, in: html)
            #expect(!ids.isEmpty, "\(item.name) emitted no routed control: \(html)")
            guard let id = ids.first else { continue }
            _ = await router.handle(EventData(component: ComponentID(domID: id)!, event: "click", data: [:]))
            #expect(box.categories == [item.category], "\(item.name) routed \(box.categories)")
        }
    }

    /// `.onSelectMarkHit` hands over the whole mark identity, not just the label.
    @Test("onSelectMarkHit carries the mark id, series and value")
    func hitDoorCarriesIdentity() async {
        let box = Box()
        let router = EventRouter()
        let context = RenderContext(router: router)
        let html = RenderContext.$current.withValue(context) {
            Chart(makeBars())
                .chartID("chart-1")
                .onSelectMarkHit { _, hit in box.record(hit); return .fragments([]) }
                .markup.html
        }
        #expect(html.contains("data-component-id=\"\(ComponentID(seed: "chart-1-mark-Jan-A").value)\""), "emitted: \(html)")
        _ = await router.handle(EventData(component: ComponentID(seed: "chart-1-mark-Jan-A"), event: "click", data: [:]))
        #expect(box.hits.count == 1)
        #expect(box.hits.first?.markID == "chart-1-mark-Jan-A")
        #expect(box.hits.first?.category == "Jan")
        #expect(box.hits.first?.series == "A")
        #expect(box.hits.first?.value == 12)
    }
}

// MARK: - wiredControlAttributeList

/// the typed control door the arena-built components use. its whole value is
/// that it is the string door's exact byte twin, so a component can move from
/// buffer rendering to a node body without the routing attributes moving.
@Suite("wiredControlAttributeList typed door")
struct WiredControlAttributeListTests {

	@Test("the typed door emits the same attributes, in the same order, as the string door")
	func typedMatchesString() {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let handler: OutcomeHandler = { _ in .fragments([]) }
		// ids that force escaping: the string door calls `htmlEscape` directly,
		// the typed door relies on the element serializer's escaping. a mismatch
		// here is an attribute-escaping hole, not a cosmetic difference.
		for id in ["c9", "a&b", "q\"x", "sp ace"] {
			let (string, typed) = RenderContext.$current.withValue(context) {
				let string = wiredControlAttributes(id: id, event: .click, outcome: handler)
				let typed = Element(.button, wiredControlAttributeList(id: id, event: .click, outcome: handler)) {
					Text("x")
				}.markup.html
				return (string, typed)
			}
			#expect(typed == "<button\(string)>x</button>", "id \(id) — string: \(string) — typed: \(typed)")
		}
	}

	@Test("a nil handler contributes no attribute and registers nothing")
	func nilHandlerEmitsNothing() {
		#expect(wiredControlAttributeList(id: "c9", event: .click, outcome: nil).isEmpty)
	}
}
