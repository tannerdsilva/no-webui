import WebUI

// MARK: WebUI Gantt
/// a timeline gantt view with task bars.
///
/// `Bar.start` and `Bar.span` are percent-of-track: both are `Int` in `0…100`,
/// emitted as `margin-left:<start>%;width:<span>%`, so a bar scales with the
/// track width at every viewport; out-of-range values clamp at emission.
public struct WebUIGantt: View {
    public struct Bar: Sendable { public let label: String; public let start: Int; public let span: Int; public let state: GanttBarState?
        public init(_ label: String, start: Int, span: Int, state: GanttBarState? = nil) { self.label = label; self.start = start; self.span = span; self.state = state } }
    public struct Row: Sendable { public let label: String; public let bars: [Bar]
        public init(_ label: String, bars: [Bar]) { self.label = label; self.bars = bars } }
    public let rows: [Row]
    public init(rows: [Row]) { self.rows = rows }

    /// this component's own token for a shared bar state — the sheet ships these
    /// three fragments; `nil` is the unstyled bar the 1.x empty default rendered.
    private static func classFor(_ state: GanttBarState) -> SheetClass {
        switch state {
            case .active: return .ganttBarActive
            case .done: return .ganttBarDone
            case .warn: return .ganttBarWarn
        }
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.gantt)]) {
            Element(.div, [.sheetClass(SheetClass.ganttHeader)]) {
                Element(.div, [.sheetClass(SheetClass.ganttLabelCol)]) {
                    Text(RenderContext.currentStrings.tasks)
                }
                Element(.div, [.sheetClass(SheetClass.ganttWeek)])
            }
            rows.map { row in
                Element(.div, [.sheetClass(SheetClass.ganttRow)]) {
                    Element(.div, [.sheetClass(SheetClass.ganttLabelCol), .sheetClass(SheetClass.ganttLabel)]) { Text(row.label) }
                    Element(.div, [.sheetClass(SheetClass.ganttTrack)]) {
                        row.bars.map { bar in
                            let stateClass = bar.state.map { Self.classFor($0).css } ?? ""
                            return Element(.div, [
                                .class(ClassName(SheetClass.ganttBar.css + " " + stateClass)),
                                .custom(name: "style", value: "margin-left:\(min(100, max(0, bar.start)))%;width:\(min(100, max(0, bar.span)))%"),
                            ]) {
                                Element(.span, [.sheetClass(SheetClass.ganttBarLabel)]) { Text(bar.label) }
                            }
                        }
                    }
                }
            }
        }
    }
}
