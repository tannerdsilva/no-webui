// MARK: - VStack

/// a vertical stack: children in one column, aligned and spaced by the layout tokens.
public struct VStack: ArenaBackedView {
    public let alignment: HorizontalAlignment
    public let spacing: Int
    public let content: ViewNode
    public init(
        alignment: HorizontalAlignment = .leading,
        spacing: Int = 8,
        @ViewBuilder content: () -> ViewNode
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
/// a horizontal row: children side by side, aligned and spaced by the layout tokens.
public struct HStack: ArenaBackedView {
    public let alignment: VerticalAlignment
    public let spacing: Int
    public let content: ViewNode
    public init(
        alignment: VerticalAlignment = .center,
        spacing: Int = 8,
        @ViewBuilder content: () -> ViewNode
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
/// children layered in one grid cell, aligned on both axes — the framework's overlay primitive.
public struct ZStack: ArenaBackedView {
    public let alignment: HorizontalAlignment
    public let verticalAlignment: VerticalAlignment
    public let content: ViewNode
    public init(
        alignment: HorizontalAlignment = .center,
        verticalAlignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> ViewNode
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
/// flexible empty space that pushes its siblings apart, with an optional minimum size.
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
/// a scrolling region around its content, so a long child list scrolls instead of growing the page.
public struct ScrollView: ArenaBackedView {
    public let content: ViewNode
    public init(@ViewBuilder content: () -> ViewNode) {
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
/// the column tracks of a `Grid`, from a fixed count to an auto-fitting band.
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
/// a two-axis layout: children placed into a column track list at a uniform gap.
public struct Grid: ArenaBackedView {
    public let columns: GridColumns
    public let spacing: Int
    public let content: ViewNode
    public init(
        columns: GridColumns = .fraction(2),
        spacing: Int = 16,
        @ViewBuilder content: () -> ViewNode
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
/// a `<section>` region — an id, a class and the content it groups.
public struct Section: ArenaBackedView {
    public let id: String?
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        id: String? = nil,
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.id = id
        self.class = `class`
        self.content = content()
    }

	/// a section named by a dom target — the region a patch replaces.
	public init(
		id: some DOMTarget,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.idToken, class: `class`, content: content)
	}

	/// a section named by a declaration-site element id.
	public init(
		id: ElementID,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.domID, class: `class`, content: content)
	}

    public var viewNode: ViewNode {
        Element(.section, class: `class`, id: id) { content }.viewNode
    }
}

// MARK: - Navigation
/// a `<nav>` landmark for a page's navigation links.
public struct Navigation: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.nav, class: `class`) { content }.viewNode
    }
}

// MARK: - Header
/// a `<header>` landmark for the content that introduces a page or a region.
public struct Header: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.header, class: `class`) { content }.viewNode
    }
}

// MARK: - Footer
/// a `<footer>` landmark for the content that closes a page or a region.
public struct Footer: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.footer, class: `class`) { content }.viewNode
    }
}

// MARK: - Main
/// the `<main>` landmark — a page's one primary content region.
public struct Main: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.main, class: `class`) { content }.viewNode
    }
}

// MARK: - Aside
/// an `<aside>` landmark for content set beside the main flow.
public struct Aside: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.aside, class: `class`) { content }.viewNode
    }
}
