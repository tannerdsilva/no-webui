import Testing
import WebUI
import WebUIDesignSystem

// S-B13: the WebUITable keyboard/aria contract.
//
// - the select-all state is the intersection of the selection with the rows
//   this render actually shows, never a bare count (GAP-10);
// - the sort header spans and the checkbox spans carry role + tabindex + the
//   frozen `data-key-activate` hook the kernel activates on Enter/Space (GAP-9);
// - an optional `label:` names the table through `aria-label`.

private func rendered(_ table: WebUITable<String>) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { table.markup.html }
}

private let threeRows: [[any View]] = [[Text("A")], [Text("B")], [Text("C")]]

/// the select-all `<span …>` opening tag, or "" when the table rendered none.
private func selectAllSpan(_ table: WebUITable<String>) -> String {
    let html = rendered(table)
    guard let idRange = html.range(of: "id=\"tbl-select-all\""),
          let start = html.range(of: "<span", options: .backwards, range: html.startIndex..<idRange.lowerBound),
          let end = html.range(of: ">", range: idRange.upperBound..<html.endIndex) else { return "" }
    return String(html[start.lowerBound..<end.upperBound])
}

private func selectable(_ selected: Set<String>, rowIds: [String] = ["a", "b", "c"],
                        rows: [[any View]] = threeRows) -> WebUITable<String> {
    WebUITable<String>(
        headers: ["Name"],
        rows: rows,
        id: "tbl",
        selectable: true,
        rowIds: rowIds,
        selectedRows: selected
    )
}

@Suite("table accessibility")
struct TableAccessibilityTests {

    // MARK: select-all state: intersection, not count

    @Test("select-all state is the intersection of selection and row ids")
    func selectAllIsAnIntersection() {
        #expect(selectAllSpan(selectable(["a", "b"])).contains("aria-checked=\"mixed\""))
        #expect(selectAllSpan(selectable(["a", "b", "c"])).contains("aria-checked=\"true\""))
        #expect(selectAllSpan(selectable([])).contains("aria-checked=\"false\""))
        #expect(selectAllSpan(selectable(["b"])).contains("aria-checked=\"mixed\""))
    }

    @Test("a selection carrying ids from another page still reads all-selected on this page")
    func foreignSelectionIdsDoNotBreakAllSelected() {
        // the GAP-10 case: four selected ids against three rendered rows used to
        // count as "4 != 3" and read mixed; the intersection is all three rows.
        #expect(selectAllSpan(selectable(["a", "b", "c", "other"])).contains("aria-checked=\"true\""))
        // a selection of only foreign ids intersects nothing, so it is unchecked
        // rather than mixed.
        #expect(selectAllSpan(selectable(["other"])).contains("aria-checked=\"false\""))
    }

    @Test("a table with no rows renders no select-all control and never reads all-selected")
    func noRowsIsNotAllSelected() {
        let html = rendered(selectable(["a", "b", "c"], rowIds: [], rows: []))
        #expect(!html.contains("tbl-select-all"))
        #expect(!html.contains("aria-checked"))
        #expect(!html.contains("aria-checked=\"mixed\""))
        // rowIds shorter than rows also drops the select column
        let short = rendered(selectable(["a"], rowIds: ["a"], rows: threeRows))
        #expect(!short.contains("tbl-select-all"))
    }

    // MARK: keyboard roles on the sort header spans

    @Test("sortable header spans are keyboard buttons with data-key-activate")
    func sortableSpansCarryKeyActivate() {
        let html = rendered(WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [[Text("A"), Text("1")]],
            id: "tbl",
            sortableColumns: [0, 1]
        ))
        #expect(html.contains("<span class=\"sort\" id=\"tbl-sort-0\" role=\"button\" tabindex=\"0\" data-key-activate>Name"))
        #expect(html.contains("<span class=\"sort\" id=\"tbl-sort-1\" role=\"button\" tabindex=\"0\" data-key-activate>Age"))
    }

    @Test("the active sort header span keeps its class and gains the same keyboard roles")
    func activeSortSpanCarriesKeyActivate() {
        let html = rendered(WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [[Text("A"), Text("1")]],
            id: "tbl",
            sortableColumns: [0, 1],
            sort: (column: 0, direction: .ascending)
        ))
        #expect(html.contains("aria-sort=\"ascending\""))
        #expect(html.contains("<span class=\"sort sort--active\" id=\"tbl-sort-0\" role=\"button\" tabindex=\"0\" data-key-activate>Name"))
        #expect(html.contains("<span class=\"sort\" id=\"tbl-sort-1\" role=\"button\" tabindex=\"0\" data-key-activate>Age"))
    }

    @Test("a non-sortable header stays a plain th with no activation hook")
    func plainHeaderHasNoKeyActivate() {
        let html = rendered(WebUITable<String>(headers: ["Name"], rows: [[Text("A")]], id: "tbl"))
        #expect(html.contains("<th>Name</th>"))
        #expect(!html.contains("data-key-activate"))
        #expect(!html.contains("role=\"button\""))
    }

    // MARK: keyboard roles on the checkbox spans

    @Test("select-all and row checkbox spans carry role, tabindex, aria-checked and data-key-activate")
    func checkboxSpansCarryKeyActivate() {
        let html = rendered(selectable(["a"]))
        #expect(selectAllSpan(selectable(["a"])) ==
            "<span class=\"table__select\" id=\"tbl-select-all\" role=\"checkbox\" aria-checked=\"mixed\" aria-label=\"Select all rows\" tabindex=\"0\" data-key-activate>")
        #expect(html.contains("<span class=\"table__select\" id=\"tbl-select-a\" role=\"checkbox\" aria-checked=\"true\" aria-label=\"Select row a\" tabindex=\"0\" data-key-activate></span>"))
        #expect(html.contains("<span class=\"table__select\" id=\"tbl-select-b\" role=\"checkbox\" aria-checked=\"false\" aria-label=\"Select row b\" tabindex=\"0\" data-key-activate></span>"))
    }

    @Test("the expand control stays a native button and carries no data-key-activate")
    func expandButtonIsNative() {
        let html = rendered(WebUITable<String>(
            headers: ["Name"],
            rows: [[Text("A")]],
            id: "tbl",
            rowIds: ["a"],
            rowDetails: ["a": Text("detail")]
        ))
        #expect(html.contains("<button type=\"button\" class=\"table__expand-btn\" id=\"tbl-expand-a\""))
        #expect(!html.contains("data-key-activate"))
    }

    // MARK: the table's own name

    @Test("label: names the table through aria-label and the default adds nothing")
    func labelNamesTheTable() {
        let unlabeled = rendered(WebUITable<String>(headers: ["Name"], rows: [[Text("A")]], id: "tbl"))
        #expect(!unlabeled.contains("aria-label"))
        #expect(unlabeled.contains("<table id=\"tbl\" class=\"table table--striped table--hoverable\">"))

        let labeled = rendered(WebUITable<String>(headers: ["Name"], rows: [[Text("A")]], id: "tbl", label: "Service health"))
        #expect(labeled.contains("<table id=\"tbl\" class=\"table table--striped table--hoverable\" aria-label=\"Service health\">"))

        let escaped = rendered(WebUITable<String>(headers: ["Name"], rows: [[Text("A")]], label: "A \"quoted\" <name>"))
        #expect(escaped.contains("aria-label=\"A &quot;quoted&quot; &lt;name&gt;\""))
    }

    // MARK: the audited bytes stay clean

    @Test("a wired selectable sortable table is a11y-clean and carries no caption-less finding")
    func wiredTableIsClean() {
        let table = WebUITable<String>(
            headers: ["Name", "Age"],
            rows: [[Text("A"), Text("1")], [Text("B"), Text("2")]],
            id: "tbl",
            sortableColumns: [0, 1],
            sort: (column: 0, direction: .descending),
            selectable: true,
            rowIds: ["a", "b"],
            selectedRows: ["a"],
            label: "Staff"
        )
        let findings = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
            A11yAudit.audit(table)
        }
        let report = findings.map { "[\($0.rule)] \($0.element) — \($0.message)" }.joined(separator: "\n")
        #expect(findings.isEmpty, "findings: \(report)")
    }
}
