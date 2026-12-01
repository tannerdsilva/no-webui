// MARK: - VStack
import WebUISharedCore

public struct VStack: ArenaBackedView {
    public let alignment: HorizontalAlignment
    public let spacing: Int
    public let content: ViewNode
    public init(
        alignment: HorizontalAlignment = .leading,
        spacing: Int = 8,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var viewNode: ViewNode {
        let alignClass = "align-\(alignment.cssValue)"
        // the gap rides the element inline, the shape `Grid` already uses. a
        // `.spacing-N` class would need a generated rule per value, and any
        // value outside that generated set would render a class nothing styles.
        //
        // the style pair goes through `.custom` rather than `.style` because
        // the typed door writes `key: value;` with a space after the colon and
        // these bytes have never carried one.
        return .element(
            tag: .div,
            attributes: [
                .class(ClassName("vstack \(alignClass)")),
                .custom(name: "style", value: "gap:\(spacing)px;"),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - HStack
public struct HStack: ArenaBackedView {
    public let alignment: VerticalAlignment
    public let spacing: Int
    public let content: ViewNode
    public init(
        alignment: VerticalAlignment = .center,
        spacing: Int = 8,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var viewNode: ViewNode {
        let alignClass = "align-\(alignment.cssValue)"
        return .element(
            tag: .div,
            attributes: [
                .class(ClassName("hstack \(alignClass)")),
                .custom(name: "style", value: "gap:\(spacing)px;"),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - ZStack
public struct ZStack: ArenaBackedView {
    public let alignment: HorizontalAlignment
    public let verticalAlignment: VerticalAlignment
    public let content: ViewNode
    public init(
        alignment: HorizontalAlignment = .center,
        verticalAlignment: VerticalAlignment = .center,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.alignment = alignment
        self.verticalAlignment = verticalAlignment
        self.content = content()
    }

    public var viewNode: ViewNode {
        let hAlign = alignment.cssValue
        let vAlign = verticalAlignment.cssValue
        return .element(
            tag: .div,
            attributes: [
                .class(ClassName("zstack")),
                .custom(name: "style", value: "display:grid;place-items:\(hAlign) \(vAlign);"),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Spacer
public struct Spacer: View {
    public let minSize: Int
    public init(minSize: Int = 0) {
        self.minSize = minSize
    }

    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("div", " class=\"spacer\" style=\"flex:1;min-width:\(minSize)px;min-height:\(minSize)px\"")
        buffer.endOpenTag()
        buffer.endElement()
    }
}

// MARK: - ScrollView
public struct ScrollView: ArenaBackedView {
    public let content: ViewNode
    public init(@ElementBuilder content: () -> ViewNode) {
        self.content = content()
    }

    public var viewNode: ViewNode {
        .element(
            tag: .div,
            attributes: [.class(ClassName("scrollview"))],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Grid Columns

// `.fixed(n)` is a count-based track template made grid-safe (minmax(0, 1fr)
// prevents min-content blowout), distinct from `.fraction(n)` which emits the
// legacy plain 1fr tracks. `.autoFill(n)`/`.autoFit(n)` treat n as the
// minimum track size in px — `repeat(auto-fill, minmax(npx, 1fr))` — because
// an auto-* repetition without a concrete min size is meaningless.
public enum GridColumns: Sendable {
    case fixed(Int)
    case fraction(Int)
    case minmax(String, String)
    case autoFill(Int)
    case autoFit(Int)
    case custom(String)

    public var cssValue: String {
        switch self {
        case .fixed(let n):     return "repeat(\(n), minmax(0, 1fr))"
        case .fraction(let n):  return "repeat(\(n), 1fr)"
        case .minmax(let a, let b): return "repeat(auto-fill, minmax(\(a), \(b)))"
        case .autoFill(let n):  return "repeat(auto-fill, minmax(\(n)px, 1fr))"
        case .autoFit(let n):   return "repeat(auto-fit, minmax(\(n)px, 1fr))"
        case .custom(let v):    return v
        }
    }
}

// MARK: - Grid
public struct Grid: ArenaBackedView {
    public let columns: GridColumns
    public let spacing: Int
    public let content: ViewNode
    public init(
        columns: GridColumns = .fraction(2),
        spacing: Int = 16,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.columns = columns
        self.spacing = spacing
        self.content = content()
    }

    public var viewNode: ViewNode {
        .element(
            tag: .div,
            attributes: [
                .class(ClassName("grid")),
                .custom(
                    name: "style",
                    value: "display:grid;grid-template-columns:\(columns.cssValue);gap:\(spacing)px;"
                ),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Section
public struct Section: ArenaBackedView {
    public let id: String?
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        id: String? = nil,
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.id = id
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.section, class: `class`, id: id) { content }.viewNode
    }
}

// MARK: - Navigation
public struct Navigation: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.nav, class: `class`) { content }.viewNode
    }
}

// MARK: - Header
public struct Header: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.header, class: `class`) { content }.viewNode
    }
}

// MARK: - Footer
public struct Footer: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.footer, class: `class`) { content }.viewNode
    }
}

// MARK: - Main
public struct Main: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.main, class: `class`) { content }.viewNode
    }
}

// MARK: - Aside
public struct Aside: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ElementBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.aside, class: `class`) { content }.viewNode
    }
}
